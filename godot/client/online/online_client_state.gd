class_name OnlineClientState
extends RefCounted

const OnlineCommands = preload("res://client/online/online_commands.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

signal changed(reason: String)

enum Phase {
	LOGIN,
	CHARACTER_LIST,
	WORLD,
}

var phase: Phase = Phase.LOGIN
var session_id := ""
var characters: Array[Dictionary] = []
var selected_character_id := 0
var active_map_id := 0
var hp := 100
var max_hp := 100
var gold := 0
var chat_entries: Array[Dictionary] = []
var inventory: Array[Dictionary] = []
var equipment: Dictionary = {}
var shop: Dictionary = {}
var quest: Dictionary = {}
var last_error := ""


func apply_transport_response(command: String, response: Dictionary) -> bool:
	if not response.has("ok") or typeof(response.ok) != TYPE_BOOL:
		return _reject("MALFORMED_RESPONSE")
	if not response.ok:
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
		OnlineCommands.SEND_CHAT:
			accepted = _apply_chat(response)
		OnlineCommands.USE_ITEM, OnlineCommands.EQUIP_ITEM, OnlineCommands.BUY_ITEM:
			accepted = _apply_inventory_state(response)
		OnlineCommands.ACCEPT_QUEST:
			accepted = _apply_quest(response)
		OnlineCommands.TRAVEL:
			accepted = _apply_travel(response)
		OnlineCommands.MOVE_INTENT:
			accepted = true
		_:
			return _reject("UNSUPPORTED_RESPONSE")
	if not accepted:
		return false
	last_error = ""
	changed.emit(command)
	return true


func apply_authoritative_map(map_id: int) -> bool:
	if not CityMapRules.is_supported(map_id):
		return _reject("INVALID_AUTHORITATIVE_MAP")
	active_map_id = map_id
	last_error = ""
	changed.emit("authoritative_snapshot")
	return true


func reset(reason := "disconnected") -> void:
	phase = Phase.LOGIN
	session_id = ""
	characters.clear()
	selected_character_id = 0
	active_map_id = 0
	hp = 100
	max_hp = 100
	gold = 0
	chat_entries.clear()
	inventory.clear()
	equipment.clear()
	shop.clear()
	quest.clear()
	last_error = reason
	changed.emit(reason)


func selected_character() -> Dictionary:
	for character: Dictionary in characters:
		if int(character.character_id) == selected_character_id:
			return character
	return {}


func _apply_login(response: Dictionary) -> bool:
	var candidate_session := str(response.get("session_id", ""))
	if not ProtocolV1.is_valid_session_id(candidate_session):
		return _reject("INVALID_SESSION_RESPONSE")
	var normalized := _normalized_characters(response.get("characters", null))
	if not normalized.ok:
		return _reject(normalized.code)
	session_id = candidate_session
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
	if character_id <= 0 or not CityMapRules.is_supported(map_id):
		return _reject("INVALID_SELECTION_RESPONSE")
	var found := false
	for character: Dictionary in characters:
		if int(character.character_id) == character_id:
			found = true
			break
	if not found:
		return _reject("UNKNOWN_SELECTED_CHARACTER")
	var world_state := _world_state_candidate(response)
	if not world_state.ok:
		return _reject(world_state.code)
	selected_character_id = character_id
	active_map_id = map_id
	phase = Phase.WORLD
	_commit_world_state(world_state)
	return true


func _apply_chat(response: Dictionary) -> bool:
	if phase != Phase.WORLD:
		return _reject("INVALID_PHASE")
	var entry: Variant = response.get("entry", null)
	if typeof(entry) != TYPE_DICTIONARY:
		return _reject("INVALID_CHAT_RESPONSE")
	var message := str(entry.get("message", ""))
	var sender := str(entry.get("sender", ""))
	if message.is_empty() or message.length() > 240 or sender.is_empty():
		return _reject("INVALID_CHAT_RESPONSE")
	chat_entries.append({"sender": sender, "message": message})
	while chat_entries.size() > 100:
		chat_entries.pop_front()
	return true


func _apply_inventory_state(response: Dictionary) -> bool:
	if phase != Phase.WORLD:
		return _reject("INVALID_PHASE")
	if not response.has("inventory") or not response.has("equipment") or not response.has("gold"):
		return _reject("INVALID_INVENTORY_RESPONSE")
	var world_state := _world_state_candidate(response)
	if not world_state.ok:
		return _reject("INVALID_INVENTORY_RESPONSE")
	_commit_world_state(world_state)
	return true


func _apply_quest(response: Dictionary) -> bool:
	if phase != Phase.WORLD or typeof(response.get("quest", null)) != TYPE_DICTIONARY:
		return _reject("INVALID_QUEST_RESPONSE")
	var candidate: Dictionary = response.quest
	if str(candidate.get("quest_id", "")).is_empty() or str(candidate.get("status", "")).is_empty():
		return _reject("INVALID_QUEST_RESPONSE")
	quest = candidate.duplicate(true)
	return true


func _apply_travel(response: Dictionary) -> bool:
	if phase != Phase.WORLD:
		return _reject("INVALID_PHASE")
	var map_id := int(response.get("map_id", 0))
	if not CityMapRules.is_supported(map_id):
		return _reject("INVALID_TRAVEL_RESPONSE")
	active_map_id = map_id
	return true


func _world_state_candidate(response: Dictionary) -> Dictionary:
	var candidate := {
		"ok": false,
		"code": "INVALID_WORLD_STATE",
		"hp": hp,
		"max_hp": max_hp,
		"gold": gold,
		"inventory": inventory.duplicate(true),
		"equipment": equipment.duplicate(true),
		"shop": shop.duplicate(true),
		"quest": quest.duplicate(true),
	}
	for integer_field: String in ["hp", "max_hp", "gold"]:
		if response.has(integer_field):
			if not _is_integer(response[integer_field]):
				return candidate
			candidate[integer_field] = int(response[integer_field])
	if int(candidate.hp) < 0 or int(candidate.max_hp) <= 0 or int(candidate.hp) > int(candidate.max_hp):
		return candidate
	if int(candidate.gold) < 0:
		return candidate
	if response.has("inventory") or response.has("equipment"):
		if not response.has("inventory") or not response.has("equipment"):
			return candidate
		var normalized_inventory := _normalized_inventory(response.inventory)
		if not normalized_inventory.ok or typeof(response.equipment) != TYPE_DICTIONARY:
			return candidate
		candidate.inventory = normalized_inventory.value
		candidate.equipment = response.equipment.duplicate(true)
	if response.has("shop"):
		if typeof(response.shop) != TYPE_DICTIONARY:
			return candidate
		candidate.shop = response.shop.duplicate(true)
	if response.has("quest"):
		if typeof(response.quest) != TYPE_DICTIONARY:
			return candidate
		candidate.quest = response.quest.duplicate(true)
	candidate.ok = true
	candidate.code = "OK"
	return candidate


func _commit_world_state(candidate: Dictionary) -> void:
	hp = int(candidate.hp)
	max_hp = int(candidate.max_hp)
	gold = int(candidate.gold)
	inventory.assign(candidate.inventory)
	equipment = candidate.equipment
	shop = candidate.shop
	quest = candidate.quest


func _normalized_inventory(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() > 180:
		return {"ok": false, "value": []}
	var normalized: Array[Dictionary] = []
	var occupied_slots: Dictionary = {}
	for item_variant: Variant in value:
		if typeof(item_variant) != TYPE_DICTIONARY:
			return {"ok": false, "value": []}
		var item: Dictionary = item_variant
		if not _is_integer(item.get("slot", null)):
			return {"ok": false, "value": []}
		var slot := int(item.slot)
		if slot < 0 or occupied_slots.has(slot) or str(item.get("name", "")).is_empty():
			return {"ok": false, "value": []}
		occupied_slots[slot] = true
		normalized.append(item.duplicate(true))
	return {"ok": true, "value": normalized}


func _is_integer(value: Variant) -> bool:
	return (
		typeof(value) == TYPE_INT
		or (typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value))
	)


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
	if character_id <= 0 or display_name.is_empty() or display_name.to_utf8_buffer().size() > 24:
		return {"ok": false, "code": "INVALID_CHARACTER", "value": {}}
	if class_id != "warrior":
		return {"ok": false, "code": "UNSUPPORTED_CHARACTER_CLASS", "value": {}}
	return {
		"ok": true,
		"code": "OK",
		"value": {
			"character_id": character_id,
			"display_name": display_name,
			"class_id": class_id,
		},
	}


func _reject(code: String) -> bool:
	last_error = code
	changed.emit("error")
	return false
