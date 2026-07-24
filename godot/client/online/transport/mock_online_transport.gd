class_name MockOnlineClientTransport
extends "res://client/online/transport/client_transport.gd"

const OnlineCommands = preload("res://client/online/online_commands.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const SnapshotContract = preload(
	"res://client/online/gameplay_snapshot_contract.gd"
)

## Doble explícito para UI/tests. No se usa como fallback del transporte ENet y
## jamás pretende implementar las reglas del servidor autoritativo.

var _next_request_id := 1
var _next_character_id := 101
var _world_snapshot_sequence := 0
var _gameplay_snapshot_sequence := 0
var _server_tick := 0
var _authenticated := false
var _session_id := "mock-session-alpha01"
var _characters: Array[Dictionary] = []
var _selected_character_id := 0
var _selected_kingdom := 1
# Clase del personaje seleccionado. Por defecto guerrero (flujo por defecto del
# doble); al seleccionar otra clase, el estado local deriva sus stats de la clase.
var _selected_class := GameplayCatalog.CLASS_WARRIOR
var _active_map_id := 1
var _position := CityMapRules.default_spawn(1)
var _gold := GameplayCatalog.ALPHA_PLACEHOLDER_STARTING_GOLD
var _hp := GameplayCatalog.warrior_max_hp()
var _max_hp := GameplayCatalog.warrior_max_hp()
var _last_gameplay_sequence := 0
var _next_item_instance_id := 3
var _selected_target := 0
var _inventory: Array = []
var _equipment: Dictionary = {"weapon": null, "body": null}
var _quest_flags := {
	"main_quest_lv1.stage": 0,
	"main_quest_lv1.wild_dogs": 0,
	"main_quest_lv1.completed": false,
	"main_quest_lv2.stage": 0,
	"main_quest_lv2.wolves": 0,
	"main_quest_lv2.completed": false,
}
var _mob_hp := GameplayCatalog.WILD_DOG_MAX_HP
var _drop_visible := true


func _init() -> void:
	_inventory.resize(16)
	_inventory.fill(null)
	_inventory[0] = {"instance_id": 1, "vnum": 27001, "count": 3}
	_inventory[1] = {"instance_id": 2, "vnum": 10, "count": 1}


func submit_request(command: String, payload: Dictionary) -> int:
	var request_id := _next_request_id
	_next_request_id += 1
	if command not in OnlineCommands.ALL:
		_respond(request_id, command, _failure("UNSUPPORTED_COMMAND"))
		return request_id
	if command != OnlineCommands.LOGIN and not _authenticated:
		_respond(request_id, command, _failure("NOT_AUTHENTICATED"))
		return request_id

	match command:
		OnlineCommands.LOGIN:
			_login(request_id, command, payload)
		OnlineCommands.LIST_CHARACTERS:
			_respond(request_id, command, {"ok": true, "characters": _copy_characters()})
		OnlineCommands.CREATE_CHARACTER:
			_create_character(request_id, command, payload)
		OnlineCommands.SELECT_CHARACTER:
			_select_character(request_id, command, payload)
		OnlineCommands.SEND_CHAT:
			_send_chat(request_id, command, payload)
		OnlineCommands.MOVE_INTENT:
			_move_intent(request_id, command, payload)
		OnlineCommands.SELECT_TARGET, OnlineCommands.ATTACK, \
		OnlineCommands.PICKUP_DROP, OnlineCommands.USE_ITEM, \
		OnlineCommands.EQUIP_ITEM, OnlineCommands.UNEQUIP_ITEM, \
		OnlineCommands.BUY_ITEM, OnlineCommands.ACCEPT_QUEST, OnlineCommands.TRAVEL:
			_gameplay(request_id, command, payload)
	return request_id


func emit_snapshot_for_test(players: Array[Dictionary]) -> void:
	_world_snapshot_sequence += 1
	snapshot_received.emit({
		"protocol_version": ProtocolV1.VERSION,
		"type": ProtocolV1.WORLD_SNAPSHOT,
		"tick": _world_snapshot_sequence,
		"sequence": _world_snapshot_sequence,
		"players": players,
	})


func emit_gameplay_snapshot_for_test() -> void:
	_emit_gameplay_snapshot()


func _login(request_id: int, command: String, payload: Dictionary) -> void:
	if (
		str(payload.get("username", "")) != "alpha_test"
		or str(payload.get("password", "")) != "alpha-pass-01"
	):
		_respond(request_id, command, _failure("INVALID_CREDENTIALS"))
		return
	_authenticated = true
	_respond(request_id, command, {
		"ok": true,
		"session_id": _session_id,
		"account_id": 1,
		"characters": _copy_characters(),
	})


func _create_character(request_id: int, command: String, payload: Dictionary) -> void:
	var display_name := str(payload.get("display_name", "")).strip_edges()
	var kingdom := int(payload.get("kingdom", 0))
	var class_id := str(payload.get("class_id", ""))
	if class_id not in GameplayCatalog.SUPPORTED_CLASSES:
		_respond(request_id, command, _failure("UNSUPPORTED_CHARACTER_CLASS"))
		return
	if kingdom not in [1, 2, 3]:
		_respond(request_id, command, _failure("INVALID_KINGDOM"))
		return
	if display_name.is_empty() or display_name.to_utf8_buffer().size() > 24:
		_respond(request_id, command, _failure("INVALID_DISPLAY_NAME"))
		return
	for character: Dictionary in _characters:
		if str(character.display_name).to_lower() == display_name.to_lower():
			_respond(request_id, command, _failure("DISPLAY_NAME_TAKEN"))
			return
	var character := {
		"character_id": _next_character_id,
		"display_name": display_name,
		"class_id": class_id,
		"kingdom": kingdom,
	}
	_next_character_id += 1
	_characters.append(character)
	_respond(request_id, command, {"ok": true, "character": character.duplicate(true)})


func _select_character(request_id: int, command: String, payload: Dictionary) -> void:
	var character_id := int(payload.get("character_id", 0))
	var character := _character(character_id)
	if character.is_empty():
		_respond(request_id, command, _failure("UNKNOWN_CHARACTER"))
		return
	_selected_character_id = character_id
	_selected_kingdom = int(character.kingdom)
	# La clase seleccionada fija los stats base y el MaxHP del estado local. El
	# guerrero conserva 760 HP (idéntico al valor por defecto del doble).
	_selected_class = str(character.class_id)
	var base := GameplayCatalog.class_base_stats(_selected_class)
	_max_hp = GameplayCatalog.max_hp_for(_selected_class, 1, int(base.vitality))
	_hp = _max_hp
	_active_map_id = GameplayCatalog.city1_for_empire(_selected_kingdom)
	_position = CityMapRules.default_spawn(_active_map_id)
	var state_result := SnapshotContract.normalize_local_state(
		_local_state(), _active_map_id
	)
	if not state_result.ok:
		_respond(request_id, command, _failure(state_result.code))
		return
	_respond(request_id, command, {
		"ok": true,
		"entity_id": 501,
		"character_id": _selected_character_id,
		"map_id": _active_map_id,
		"position_x": _position.x,
		"position_y": _position.y,
		"next_input_sequence": 1,
		"next_gameplay_sequence": _last_gameplay_sequence + 1,
		"reconnected": false,
		"gameplay_state": state_result.value,
	})
	_emit_current_world_snapshot()
	_emit_gameplay_snapshot()


func _send_chat(request_id: int, command: String, payload: Dictionary) -> void:
	var message := str(payload.get("message", "")).strip_edges()
	if message.is_empty() or message.to_utf8_buffer().size() > 240:
		_respond(request_id, command, _failure("INVALID_CHAT_MESSAGE"))
		return
	_respond(request_id, command, {"ok": true, "code": "OK"})
	chat_event_received.emit({
		"request_id": request_id,
		"sender_character_id": _selected_character_id,
		"sender": _selected_name(),
		"map_id": _active_map_id,
		"message": message,
	})


func _gameplay(
	request_id: int,
	command: String,
	payload: Dictionary
) -> void:
	if _selected_character_id <= 0:
		_respond(request_id, command, _failure("CHARACTER_NOT_SELECTED"))
		return
	_last_gameplay_sequence += 1
	_server_tick += 1
	var result := _apply_mock_action(command, payload)
	_respond(request_id, command, {
		"ok": bool(result.ok),
		"code": str(result.code),
		"sequence": _last_gameplay_sequence,
		"tick": _server_tick,
	})
	_emit_gameplay_snapshot()
	if command == OnlineCommands.TRAVEL and result.ok:
		_emit_current_world_snapshot()


func _apply_mock_action(command: String, payload: Dictionary) -> Dictionary:
	match command:
		OnlineCommands.SELECT_TARGET:
			if int(payload.get("target_entity_id", 0)) != _mob_entity_id():
				return _failure("TARGET_NOT_FOUND")
			_selected_target = _mob_entity_id()
		OnlineCommands.ATTACK:
			# La víctima viaja EN el comando (como el dwVID del CG_ATTACK); la
			# selección es solo UI y no dirige el golpe.
			if int(payload.get("target_entity_id", 0)) != _mob_entity_id() or _mob_hp <= 0:
				return _failure("NO_TARGET")
			_mob_hp = maxi(0, _mob_hp - 30)
		OnlineCommands.PICKUP_DROP:
			if not _drop_visible or int(payload.get("drop_entity_id", 0)) != _drop_entity_id():
				return _failure("DROP_NOT_FOUND")
			_drop_visible = false
			_add_potion(1)
		OnlineCommands.USE_ITEM:
			var slot := int(payload.get("slot", -1))
			if slot < 0 or slot >= 16 or _inventory[slot] == null or int(_inventory[slot].vnum) != 27001:
				return _failure("ITEM_NOT_USABLE")
			_hp = mini(_max_hp, _hp + GameplayCatalog.RED_POTION_HEAL_HP)
			_inventory[slot].count = int(_inventory[slot].count) - 1
			if int(_inventory[slot].count) <= 0:
				_inventory[slot] = null
		OnlineCommands.EQUIP_ITEM:
			var slot := int(payload.get("slot", -1))
			if slot < 0 or slot >= 16 or _inventory[slot] == null or int(_inventory[slot].vnum) != 10:
				return _failure("ITEM_NOT_EQUIPPABLE")
			_equipment.weapon = _inventory[slot]
			_inventory[slot] = null
		OnlineCommands.UNEQUIP_ITEM:
			var equipment_slot := str(payload.get("equipment_slot", ""))
			if equipment_slot not in ["weapon", "body"] or _equipment[equipment_slot] == null:
				return _failure("EQUIPMENT_SLOT_EMPTY")
			var free_slot := _first_free_slot()
			if free_slot < 0:
				return _failure("INVENTORY_FULL")
			_inventory[free_slot] = _equipment[equipment_slot]
			_equipment[equipment_slot] = null
		OnlineCommands.BUY_ITEM:
			if int(payload.get("npc_entity_id", 0)) != _shop_entity_id():
				return _failure("SHOP_NOT_FOUND")
			var vnum := int(payload.get("item_vnum", 0))
			var count := int(payload.get("count", 1))
			var price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, vnum)
			if price < 0 or count <= 0 or _gold < price * count:
				return _failure("PURCHASE_REJECTED")
			if vnum == GameplayCatalog.ITEM_RED_POTION_SMALL:
				if not _add_potion(count):
					return _failure("INVENTORY_FULL")
			else:
				if not _add_non_stackable(vnum, count):
					return _failure("INVENTORY_FULL")
			_gold -= price * count
		OnlineCommands.ACCEPT_QUEST:
			if int(payload.get("npc_entity_id", 0)) != _guard_entity_id():
				return _failure("QUEST_NPC_NOT_FOUND")
			# Cadena de misiones: inicia la lv1 al primer contacto y, una vez completada
			# la lv1, la lv2 al volver a hablar con el Guardián (mismo NPC).
			if int(_quest_flags["main_quest_lv1.stage"]) == 0:
				_quest_flags["main_quest_lv1.stage"] = 1
			elif (
				int(_quest_flags["main_quest_lv1.stage"]) == 2
				and int(_quest_flags["main_quest_lv2.stage"]) == 0
			):
				_quest_flags["main_quest_lv2.stage"] = 1
		OnlineCommands.TRAVEL:
			var destination := int(payload.get("destination_map_id", 0))
			if not GameplayCatalog.can_travel(_selected_kingdom, _active_map_id, destination):
				return _failure("TRAVEL_NOT_ALLOWED")
			_active_map_id = destination
			_position = CityMapRules.default_spawn(destination)
			_selected_target = 0
	return {"ok": true, "code": "OK"}


func _move_intent(request_id: int, command: String, payload: Dictionary) -> void:
	var validation := ProtocolV1.validate_move_intent(payload)
	_respond(
		request_id,
		command,
		{"ok": validation.ok, "code": str(validation.code)},
	)


func _emit_current_world_snapshot() -> void:
	_world_snapshot_sequence += 1
	var players: Array[Dictionary] = [{
		"entity_id": 501,
		"character_id": _selected_character_id,
		"class_id": _selected_class,
		"map_id": _active_map_id,
		"position_x": _position.x,
		"position_y": _position.y,
		"rotation_tenths": 900,
		"ack_sequence": 0,
	}]
	if _active_map_id == 1:
		# Remoto de clase distinta al guerrero: prueba que el world_snapshot
		# transporta la clase y que el presentador construye su modelo (Sura).
		players.append({
			"entity_id": 9001,
			"character_id": 9001,
			"class_id": GameplayCatalog.CLASS_SURA,
			"map_id": 1,
			"position_x": _position.x + 500,
			"position_y": _position.y + 500,
			"rotation_tenths": 2250,
			"ack_sequence": 0,
		})
	snapshot_received.emit({
		"protocol_version": ProtocolV1.VERSION,
		"type": ProtocolV1.WORLD_SNAPSHOT,
		"tick": _world_snapshot_sequence,
		"sequence": _world_snapshot_sequence,
		"players": players,
	})


func _emit_gameplay_snapshot() -> void:
	_gameplay_snapshot_sequence += 1
	_server_tick += 1
	var raw := {
		"protocol_version": 1,
		"type": "gameplay_snapshot",
		"sequence": _gameplay_snapshot_sequence,
		"tick": _server_tick,
		"map_id": _active_map_id,
		"character_id": _selected_character_id,
		"local_state": _local_state(),
		"mobs": _mobs(),
		"npcs": _npcs(),
		"drops": _drops(),
	}
	var result := SnapshotContract.normalize_snapshot(raw)
	if not result.ok:
		push_error("Mock gameplay snapshot invalid: %s" % result.code)
		return
	gameplay_snapshot_received.emit(result.value)


func _local_state() -> Dictionary:
	# Stats base derivados de la clase seleccionada. El guerrero produce exactamente
	# los mismos valores que antes (6/4/3/3, SP=260), preservando el flujo por defecto.
	var base := GameplayCatalog.class_base_stats(_selected_class)
	var base_intelligence := int(base.intelligence)
	return {
		"character_id": _selected_character_id,
		"class_id": _selected_class,
		"empire_id": _selected_kingdom,
		"map_id": _active_map_id,
		"position_x": _position.x,
		"position_y": _position.y,
		"level": 1,
		"experience": 0,
		"experience_for_next_level": GameplayCatalog.exp_for_level(1),
		"strength": int(base.strength),
		"vitality": int(base.vitality),
		"dexterity": int(base.dexterity),
		"intelligence": base_intelligence,
		"stat_points": 0,
		"max_hp": _max_hp,
		"hp": _hp,
		"max_sp": GameplayCatalog.max_sp_for(1, base_intelligence),
		"sp": GameplayCatalog.max_sp_for(1, base_intelligence),
		"gold": _gold,
		"is_dead": _hp == 0,
		"respawn_at_tick": 0 if _hp > 0 else _server_tick + 30,
		"last_gameplay_sequence": _last_gameplay_sequence,
		"next_gameplay_sequence": _last_gameplay_sequence + 1,
		"next_attack_tick": 0,
		"inventory": _inventory.duplicate(true),
		"equipment": _equipment.duplicate(true),
		"quest_flags": _quest_flags.duplicate(true),
	}


func _mobs() -> Array[Dictionary]:
	var spawn := CityMapRules.default_spawn(_active_map_id)
	return [{
		"entity_id": _mob_entity_id(),
		"vnum": GameplayCatalog.MOB_WILD_DOG,
		# A rango melé del spawn: el ATTACK real resuelve su víctima por cercanía
		# en el hit-frame (dwVID en el paquete), así que el doble debe dejar al
		# perro alcanzable desde la posición inicial del jugador.
		"position_x": spawn.x + 200,
		"position_y": spawn.y + 100,
		"hp": _mob_hp,
		"max_hp": GameplayCatalog.WILD_DOG_MAX_HP,
		"alive": _mob_hp > 0,
	}]


func _npcs() -> Array[Dictionary]:
	var spawn := CityMapRules.default_spawn(_active_map_id)
	return [
		{
			"entity_id": _shop_entity_id(),
			"vnum": GameplayCatalog.NPC_GENERAL_STORE,
			"position_x": spawn.x + 200,
			"position_y": spawn.y,
			"role": "shop",
		},
		{
			"entity_id": _guard_entity_id(),
			"vnum": GameplayCatalog.NPC_CITY_GUARD,
			"position_x": spawn.x - 250,
			"position_y": spawn.y + 100,
			"role": "intro_quest",
		},
	]


func _drops() -> Array[Dictionary]:
	if not _drop_visible:
		return []
	var spawn := CityMapRules.default_spawn(_active_map_id)
	return [{
		"entity_id": _drop_entity_id(),
		"kind": "item",
		"vnum": GameplayCatalog.ITEM_RED_POTION_SMALL,
		"count": 1,
		"amount": 0,
		"position_x": spawn.x + 100,
		"position_y": spawn.y - 150,
		"pickup_allowed": true,
	}]


func _add_potion(count: int) -> bool:
	for slot in range(16):
		if _inventory[slot] != null and int(_inventory[slot].vnum) == 27001:
			if int(_inventory[slot].count) + count <= 200:
				_inventory[slot].count = int(_inventory[slot].count) + count
				return true
	var slot := _first_free_slot()
	if slot < 0:
		return false
	_inventory[slot] = {
		"instance_id": _take_item_instance_id(), "vnum": 27001, "count": count,
	}
	return true


func _add_non_stackable(vnum: int, count: int) -> bool:
	var free_slots: Array[int] = []
	for slot in range(16):
		if _inventory[slot] == null:
			free_slots.append(slot)
	if free_slots.size() < count:
		return false
	for index in range(count):
		_inventory[free_slots[index]] = {
			"instance_id": _take_item_instance_id(), "vnum": vnum, "count": 1,
		}
	return true


func _take_item_instance_id() -> int:
	var value := _next_item_instance_id
	_next_item_instance_id += 1
	return value


func _first_free_slot() -> int:
	for slot in range(16):
		if _inventory[slot] == null:
			return slot
	return -1


func _respond(request_id: int, command: String, response: Dictionary) -> void:
	response_received.emit(request_id, command, response)


func _copy_characters() -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for character: Dictionary in _characters:
		copy.append(character.duplicate(true))
	return copy


func _character(character_id: int) -> Dictionary:
	for character: Dictionary in _characters:
		if int(character.character_id) == character_id:
			return character
	return {}


func _selected_name() -> String:
	return str(_character(_selected_character_id).get("display_name", "Unknown"))


func _mob_entity_id() -> int:
	return 101_000 + _active_map_id


func _shop_entity_id() -> int:
	return 9_003_000 + _active_map_id


func _guard_entity_id() -> int:
	return 20_354_000 + _active_map_id


func _drop_entity_id() -> int:
	return 1_000_000 + _active_map_id


func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code}
