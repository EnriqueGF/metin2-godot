class_name OnlineClientState
extends RefCounted

const OnlineCommands = preload("res://client/online/online_commands.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

signal changed(reason: String)

enum Phase {
	LOGIN,
	CHARACTER_LIST,
	WORLD,
}

const GAMEPLAY_COMMANDS := [
	OnlineCommands.SELECT_TARGET,
	OnlineCommands.ATTACK,
	OnlineCommands.PICKUP_DROP,
	OnlineCommands.USE_ITEM,
	OnlineCommands.EQUIP_ITEM,
	OnlineCommands.UNEQUIP_ITEM,
	OnlineCommands.BUY_ITEM,
	OnlineCommands.SELL_ITEM,
	OnlineCommands.USE_SKILL,
	OnlineCommands.ACCEPT_QUEST,
	OnlineCommands.TRAVEL,
]

var phase: Phase = Phase.LOGIN
var session_id := ""
var account_id := 0
var characters: Array[Dictionary] = []
var selected_character_id := 0
var active_map_id := 0
var empire_id := 0
var position_x := 0
var position_y := 0
var level := 1
var experience := 0
var experience_for_next_level := 0
var strength := 0
var vitality := 0
var dexterity := 0
var intelligence := 0
var stat_points := 0
var hp := 0
var max_hp := 1
var sp := 0
var max_sp := 0
var gold := 0
var is_dead := false
var respawn_at_tick := 0
var next_attack_tick := 0
var next_input_sequence := 0
var next_gameplay_sequence := 0
var last_gameplay_sequence := 0
var last_gameplay_snapshot_sequence := 0
var last_gameplay_server_tick := -1
var chat_entries: Array[Dictionary] = []
var inventory: Array = []
var equipment: Dictionary = {"weapon": null, "body": null}
var quest_flags: Dictionary = {
	"main_quest_lv1.stage": 0,
	"main_quest_lv1.wild_dogs": 0,
	"main_quest_lv1.completed": false,
	"main_quest_lv2.stage": 0,
	"main_quest_lv2.wolves": 0,
	"main_quest_lv2.completed": false,
}
var visible_mobs: Array[Dictionary] = []
var visible_npcs: Array[Dictionary] = []
var visible_drops: Array[Dictionary] = []
var selected_entity: Dictionary = {}
var last_action_feedback: Dictionary = {}
var last_error := ""


func _init() -> void:
	inventory.resize(16)
	inventory.fill(null)


func apply_transport_response(command: String, response: Dictionary) -> bool:
	if not response.has("ok") or typeof(response.ok) != TYPE_BOOL:
		return _reject("MALFORMED_RESPONSE")
	if not response.ok:
		if command in GAMEPLAY_COMMANDS:
			last_action_feedback = {
				"command": command,
				"ok": false,
				"code": str(response.get("code", "REQUEST_REJECTED")),
				"sequence": int(response.get("sequence", 0)),
				"tick": int(response.get("tick", -1)),
			}
		return _reject(str(response.get("code", "REQUEST_REJECTED")))
	var accepted := false
	match command:
		OnlineCommands.LOGIN:
			accepted = _apply_login(response)
		OnlineCommands.LIST_CHARACTERS:
			accepted = _apply_character_list(response)
		OnlineCommands.CREATE_CHARACTER:
			accepted = _apply_created_character(response)
		OnlineCommands.SELECT_CHARACTER:
			accepted = _apply_selected_character(response)
		OnlineCommands.SEND_CHAT, OnlineCommands.MOVE_INTENT:
			accepted = phase == Phase.WORLD or command == OnlineCommands.MOVE_INTENT
		OnlineCommands.SELECT_TARGET, OnlineCommands.ATTACK, \
		OnlineCommands.PICKUP_DROP, OnlineCommands.USE_ITEM, \
		OnlineCommands.EQUIP_ITEM, OnlineCommands.UNEQUIP_ITEM, \
		OnlineCommands.BUY_ITEM, OnlineCommands.SELL_ITEM, \
		OnlineCommands.USE_SKILL, \
		OnlineCommands.ACCEPT_QUEST, OnlineCommands.TRAVEL:
			accepted = _apply_gameplay_ack(command, response)
		_:
			return _reject("UNSUPPORTED_RESPONSE")
	if not accepted:
		return false
	last_error = ""
	changed.emit(command)
	return true


func apply_gameplay_snapshot(snapshot: Dictionary) -> bool:
	if phase != Phase.WORLD:
		return _reject("GAMEPLAY_SNAPSHOT_OUTSIDE_WORLD")
	for field: String in [
		"type", "sequence", "tick", "map_id", "character_id", "local_state",
		"mobs", "npcs", "drops",
	]:
		if not snapshot.has(field):
			return _reject("MALFORMED_GAMEPLAY_SNAPSHOT")
	if snapshot.type != "gameplay_snapshot" or typeof(snapshot.local_state) != TYPE_DICTIONARY:
		return _reject("MALFORMED_GAMEPLAY_SNAPSHOT")
	var sequence := int(snapshot.sequence)
	var tick := int(snapshot.tick)
	if sequence <= last_gameplay_snapshot_sequence or tick < last_gameplay_server_tick:
		return _reject("STALE_GAMEPLAY_SNAPSHOT")
	if int(snapshot.character_id) != selected_character_id:
		return _reject("GAMEPLAY_SNAPSHOT_CHARACTER_MISMATCH")
	var local_state: Dictionary = snapshot.local_state
	if (
		int(local_state.get("character_id", 0)) != selected_character_id
		or int(local_state.get("map_id", 0)) != int(snapshot.map_id)
		or not _valid_normalized_local_state(local_state)
	):
		return _reject("INVALID_LOCAL_GAMEPLAY_STATE")
	_commit_local_gameplay_state(local_state)
	visible_mobs.assign(snapshot.mobs)
	visible_npcs.assign(snapshot.npcs)
	visible_drops.assign(snapshot.drops)
	last_gameplay_snapshot_sequence = sequence
	last_gameplay_server_tick = tick
	_refresh_selected_entity(snapshot)
	last_error = ""
	changed.emit("gameplay_snapshot")
	return true


func apply_chat_event(event: Dictionary) -> bool:
	if phase != Phase.WORLD:
		return _reject("CHAT_EVENT_OUTSIDE_WORLD")
	if (
		int(event.get("sender_character_id", 0)) <= 0
		or int(event.get("map_id", 0)) != active_map_id
		or str(event.get("sender", "")).is_empty()
		or str(event.get("message", "")).is_empty()
	):
		return _reject("INVALID_CHAT_EVENT")
	chat_entries.append({
		"sender_character_id": int(event.sender_character_id),
		"sender": str(event.sender),
		"message": str(event.message),
	})
	while chat_entries.size() > 100:
		chat_entries.pop_front()
	last_error = ""
	changed.emit("chat_event")
	return true


func apply_authoritative_map(map_id: int) -> bool:
	if not CityMapRules.is_supported(map_id):
		return _reject("INVALID_AUTHORITATIVE_MAP")
	active_map_id = map_id
	last_error = ""
	changed.emit("authoritative_world_snapshot")
	return true


func select_presentation_entity(record: Dictionary) -> void:
	selected_entity = record.duplicate(true)
	changed.emit("selected_entity")


func clear_presentation_selection() -> void:
	if selected_entity.is_empty():
		return
	selected_entity.clear()
	changed.emit("selected_entity")


func reset(reason := "disconnected") -> void:
	phase = Phase.LOGIN
	session_id = ""
	account_id = 0
	characters.clear()
	selected_character_id = 0
	active_map_id = 0
	empire_id = 0
	position_x = 0
	position_y = 0
	level = 1
	strength = 0
	vitality = 0
	hp = 0
	max_hp = 1
	gold = 0
	is_dead = false
	respawn_at_tick = 0
	next_attack_tick = 0
	next_input_sequence = 0
	next_gameplay_sequence = 0
	last_gameplay_sequence = 0
	last_gameplay_snapshot_sequence = 0
	last_gameplay_server_tick = -1
	chat_entries.clear()
	inventory.resize(16)
	inventory.fill(null)
	equipment = {"weapon": null, "body": null}
	quest_flags = {
		"main_quest_lv1.stage": 0,
		"main_quest_lv1.wild_dogs": 0,
		"main_quest_lv1.completed": false,
		"main_quest_lv2.stage": 0,
		"main_quest_lv2.wolves": 0,
		"main_quest_lv2.completed": false,
	}
	visible_mobs.clear()
	visible_npcs.clear()
	visible_drops.clear()
	selected_entity.clear()
	last_action_feedback.clear()
	last_error = reason
	changed.emit(reason)


func selected_character() -> Dictionary:
	for character: Dictionary in characters:
		if int(character.character_id) == selected_character_id:
			return character
	return {}


func local_source_position() -> Vector2i:
	return Vector2i(position_x, position_y)


func _apply_login(response: Dictionary) -> bool:
	var candidate_session := str(response.get("session_id", ""))
	if not ProtocolV1.is_valid_session_id(candidate_session):
		return _reject("INVALID_SESSION_RESPONSE")
	var normalized := _normalized_characters(response.get("characters", null))
	if not normalized.ok:
		return _reject(normalized.code)
	session_id = candidate_session
	account_id = int(response.get("account_id", 0))
	characters.assign(normalized.value)
	phase = Phase.CHARACTER_LIST
	return true


func _apply_character_list(response: Dictionary) -> bool:
	if phase == Phase.LOGIN:
		return _reject("NOT_AUTHENTICATED")
	var normalized := _normalized_characters(response.get("characters", null))
	if not normalized.ok:
		return _reject(normalized.code)
	characters.assign(normalized.value)
	return true


func _apply_created_character(response: Dictionary) -> bool:
	if phase != Phase.CHARACTER_LIST:
		return _reject("INVALID_PHASE")
	var normalized := _normalized_character(response.get("character", null))
	if not normalized.ok:
		return _reject(normalized.code)
	for existing: Dictionary in characters:
		if int(existing.character_id) == int(normalized.value.character_id):
			return _reject("DUPLICATE_CHARACTER")
	characters.append(normalized.value)
	return true


func _apply_selected_character(response: Dictionary) -> bool:
	if phase != Phase.CHARACTER_LIST:
		return _reject("INVALID_PHASE")
	var character_id := int(response.get("character_id", 0))
	var map_id := int(response.get("map_id", 0))
	var input_sequence := int(response.get("next_input_sequence", 0))
	var gameplay_sequence := int(response.get("next_gameplay_sequence", -1))
	var local_state: Variant = response.get("gameplay_state", null)
	if (
		character_id <= 0
		or not CityMapRules.is_supported(map_id)
		or input_sequence <= 0
		or gameplay_sequence < 0
		or typeof(local_state) != TYPE_DICTIONARY
		or not _valid_normalized_local_state(local_state)
		or int(local_state.character_id) != character_id
		or int(local_state.map_id) != map_id
		or int(local_state.next_gameplay_sequence) != gameplay_sequence
	):
		return _reject("INVALID_SELECTION_RESPONSE")
	var found := false
	for character: Dictionary in characters:
		if int(character.character_id) == character_id:
			found = true
			break
	if not found:
		return _reject("UNKNOWN_SELECTED_CHARACTER")
	selected_character_id = character_id
	next_input_sequence = input_sequence
	next_gameplay_sequence = gameplay_sequence
	phase = Phase.WORLD
	_commit_local_gameplay_state(local_state)
	return true


func _apply_gameplay_ack(command: String, response: Dictionary) -> bool:
	if phase != Phase.WORLD:
		return _reject("INVALID_PHASE")
	last_action_feedback = {
		"command": command,
		"ok": true,
		"code": str(response.get("code", "OK")),
		"sequence": int(response.get("sequence", 0)),
		"tick": int(response.get("tick", -1)),
	}
	return true


func _commit_local_gameplay_state(local_state: Dictionary) -> void:
	empire_id = int(local_state.empire_id)
	active_map_id = int(local_state.map_id)
	position_x = int(local_state.position_x)
	position_y = int(local_state.position_y)
	level = int(local_state.level)
	experience = int(local_state.get("experience", 0))
	experience_for_next_level = int(local_state.get("experience_for_next_level", 0))
	strength = int(local_state.strength)
	vitality = int(local_state.vitality)
	dexterity = int(local_state.get("dexterity", 0))
	intelligence = int(local_state.get("intelligence", 0))
	stat_points = int(local_state.get("stat_points", 0))
	max_hp = int(local_state.max_hp)
	hp = int(local_state.hp)
	max_sp = int(local_state.get("max_sp", 0))
	sp = int(local_state.get("sp", 0))
	gold = int(local_state.gold)
	is_dead = bool(local_state.is_dead)
	respawn_at_tick = int(local_state.respawn_at_tick)
	last_gameplay_sequence = int(local_state.last_gameplay_sequence)
	next_gameplay_sequence = int(local_state.next_gameplay_sequence)
	next_attack_tick = int(local_state.next_attack_tick)
	inventory = local_state.inventory.duplicate(true)
	equipment = local_state.equipment.duplicate(true)
	quest_flags = local_state.quest_flags.duplicate(true)


func _valid_normalized_local_state(value: Dictionary) -> bool:
	if (
		int(value.get("character_id", 0)) <= 0
		or str(value.get("class_id", "")) not in GameplayCatalog.SUPPORTED_CLASSES
		or int(value.get("empire_id", 0)) not in [1, 2, 3]
		or not CityMapRules.is_supported(int(value.get("map_id", 0)))
		or typeof(value.get("inventory", null)) != TYPE_ARRAY
		or value.inventory.size() != 16
		or typeof(value.get("equipment", null)) != TYPE_DICTIONARY
		or typeof(value.get("quest_flags", null)) != TYPE_DICTIONARY
		or typeof(value.get("is_dead", null)) != TYPE_BOOL
	):
		return false
	var candidate_hp := int(value.get("hp", -1))
	var candidate_max_hp := int(value.get("max_hp", 0))
	if candidate_hp < 0 or candidate_max_hp <= 0 or candidate_hp > candidate_max_hp:
		return false
	if bool(value.is_dead) != (candidate_hp == 0):
		return false
	var last_sequence := int(value.get("last_gameplay_sequence", -1))
	var next_sequence := int(value.get("next_gameplay_sequence", -1))
	return (
		last_sequence >= 0
		and next_sequence == (
			last_sequence + 1 if last_sequence < 2_147_483_647 else 0
		)
	)


func _refresh_selected_entity(snapshot: Dictionary) -> void:
	if selected_entity.is_empty():
		return
	var selected_id := int(selected_entity.get("entity_id", 0))
	var selected_kind := str(selected_entity.get("kind", ""))
	var key: String = str({"mob": "mobs", "npc": "npcs", "drop": "drops"}.get(
		selected_kind, ""
	))
	if key.is_empty():
		selected_entity.clear()
		return
	for record: Dictionary in snapshot[key]:
		if int(record.entity_id) == selected_id:
			selected_entity = record.duplicate(true)
			return
	selected_entity.clear()


func _normalized_characters(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() > 4:
		return {"ok": false, "code": "INVALID_CHARACTER_LIST", "value": []}
	var normalized: Array[Dictionary] = []
	var ids: Dictionary = {}
	for item: Variant in value:
		var result := _normalized_character(item)
		if not result.ok or ids.has(int(result.value.get("character_id", 0))):
			return {"ok": false, "code": "INVALID_CHARACTER_LIST", "value": []}
		ids[int(result.value.character_id)] = true
		normalized.append(result.value)
	return {"ok": true, "code": "OK", "value": normalized}


func _normalized_character(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return {"ok": false, "code": "INVALID_CHARACTER", "value": {}}
	var character: Dictionary = value
	var character_id := int(character.get("character_id", 0))
	var display_name := str(character.get("display_name", ""))
	var class_id := str(character.get("class_id", ""))
	var kingdom := int(character.get("kingdom", 0))
	if (
		character_id <= 0
		or display_name.is_empty()
		or display_name.to_utf8_buffer().size() > 24
		or class_id not in GameplayCatalog.SUPPORTED_CLASSES
		or kingdom not in [1, 2, 3]
	):
		return {"ok": false, "code": "INVALID_CHARACTER", "value": {}}
	return {
		"ok": true,
		"code": "OK",
		"value": {
			"character_id": character_id,
			"display_name": display_name,
			"class_id": class_id,
			"kingdom": kingdom,
		},
	}


func _reject(code: String) -> bool:
	last_error = code
	changed.emit("rejected")
	return false
