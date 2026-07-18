class_name MockOnlineClientTransport
extends "res://client/online/transport/client_transport.gd"

const OnlineCommands = preload("res://client/online/online_commands.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")

## Doble determinista para tests/sandbox. No es servidor ni prueba gameplay:
## únicamente confirma que UI, reducer y presentación respetan la frontera.

var _next_request_id := 1
var _next_character_id := 101
var _snapshot_sequence := 0
var _authenticated := false
var _session_id := "mock-session-alpha01"
var _characters: Array[Dictionary] = []
var _selected_character_id := 0
var _active_map_id := 1
var _position := CityMapRules.default_spawn(1)
var _gold := 250
var _hp := 100
var _max_hp := 100
var _inventory: Array[Dictionary] = [
	{
		"slot": 0,
		"item_id": 27001,
		"name": "Poción roja (placeholder de datos)",
		"quantity": 3,
		"usable": true,
		"equippable": false,
	},
	{
		"slot": 1,
		"item_id": 10,
		"name": "Espada (placeholder de datos)",
		"quantity": 1,
		"usable": false,
		"equippable": true,
	},
]
var _equipment: Dictionary = {}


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
		OnlineCommands.USE_ITEM:
			_use_item(request_id, command, payload)
		OnlineCommands.EQUIP_ITEM:
			_equip_item(request_id, command, payload)
		OnlineCommands.BUY_ITEM:
			_buy_item(request_id, command, payload)
		OnlineCommands.ACCEPT_QUEST:
			_accept_quest(request_id, command, payload)
		OnlineCommands.TRAVEL:
			_travel(request_id, command, payload)
		OnlineCommands.MOVE_INTENT:
			_move_intent(request_id, command, payload)
	return request_id


func emit_snapshot_for_test(players: Array[Dictionary]) -> void:
	_snapshot_sequence += 1
	var snapshot := {
		"protocol_version": ProtocolV1.VERSION,
		"type": ProtocolV1.WORLD_SNAPSHOT,
		"tick": _snapshot_sequence,
		"sequence": _snapshot_sequence,
		"players": players,
	}
	snapshot_received.emit(snapshot)


func _login(request_id: int, command: String, payload: Dictionary) -> void:
	if str(payload.get("username", "")) != "test" or str(payload.get("password", "")) != "test":
		_respond(request_id, command, _failure("INVALID_CREDENTIALS"))
		return
	_authenticated = true
	_respond(request_id, command, {
		"ok": true,
		"session_id": _session_id,
		"characters": _copy_characters(),
	})


func _create_character(request_id: int, command: String, payload: Dictionary) -> void:
	var display_name := str(payload.get("display_name", "")).strip_edges()
	if str(payload.get("class_id", "")) != "warrior":
		_respond(request_id, command, _failure("UNSUPPORTED_CHARACTER_CLASS"))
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
		"class_id": "warrior",
	}
	_next_character_id += 1
	_characters.append(character)
	_respond(request_id, command, {"ok": true, "character": character.duplicate(true)})


func _select_character(request_id: int, command: String, payload: Dictionary) -> void:
	var character_id := int(payload.get("character_id", 0))
	if not _has_character(character_id):
		_respond(request_id, command, _failure("UNKNOWN_CHARACTER"))
		return
	_selected_character_id = character_id
	_active_map_id = 1
	_position = CityMapRules.default_spawn(_active_map_id)
	_respond(request_id, command, {
		"ok": true,
		"character_id": _selected_character_id,
		"map_id": _active_map_id,
		"hp": _hp,
		"max_hp": _max_hp,
		"gold": _gold,
		"inventory": _inventory.duplicate(true),
		"equipment": _equipment.duplicate(true),
		"shop": _shop_state(),
		"quest": _quest_state("available"),
	})
	_emit_current_snapshot()


func _send_chat(request_id: int, command: String, payload: Dictionary) -> void:
	var message := str(payload.get("message", "")).strip_edges()
	if message.is_empty() or message.length() > 240:
		_respond(request_id, command, _failure("INVALID_CHAT_MESSAGE"))
		return
	_respond(request_id, command, {
		"ok": true,
		"entry": {"sender": _selected_name(), "message": message},
	})


func _use_item(request_id: int, command: String, payload: Dictionary) -> void:
	var slot := int(payload.get("slot", -1))
	var index := _inventory_index(slot)
	if index < 0 or not bool(_inventory[index].get("usable", false)):
		_respond(request_id, command, _failure("ITEM_NOT_USABLE"))
		return
	_hp = mini(_max_hp, _hp + 25)
	_inventory[index].quantity = int(_inventory[index].quantity) - 1
	if int(_inventory[index].quantity) <= 0:
		_inventory.remove_at(index)
	_respond_inventory(request_id, command)


func _equip_item(request_id: int, command: String, payload: Dictionary) -> void:
	var slot := int(payload.get("slot", -1))
	var index := _inventory_index(slot)
	if index < 0 or not bool(_inventory[index].get("equippable", false)):
		_respond(request_id, command, _failure("ITEM_NOT_EQUIPPABLE"))
		return
	_equipment.weapon = _inventory[index].duplicate(true)
	_inventory.remove_at(index)
	_respond_inventory(request_id, command)


func _buy_item(request_id: int, command: String, payload: Dictionary) -> void:
	if int(payload.get("item_id", 0)) != 27001 or _gold < 50:
		_respond(request_id, command, _failure("PURCHASE_REJECTED"))
		return
	_gold -= 50
	var next_slot := 0
	for item: Dictionary in _inventory:
		next_slot = maxi(next_slot, int(item.slot) + 1)
	_inventory.append({
		"slot": next_slot,
		"item_id": 27001,
		"name": "Poción roja (placeholder de datos)",
		"quantity": 1,
		"usable": true,
		"equippable": false,
	})
	_respond_inventory(request_id, command)


func _accept_quest(request_id: int, command: String, payload: Dictionary) -> void:
	if str(payload.get("quest_id", "")) != "intro_city_guard":
		_respond(request_id, command, _failure("UNKNOWN_QUEST"))
		return
	_respond(request_id, command, {"ok": true, "quest": _quest_state("active")})


func _travel(request_id: int, command: String, payload: Dictionary) -> void:
	var destination_map_id := int(payload.get("destination_map_id", 0))
	var permitted := {
		1: 3, 3: 1,
		21: 23, 23: 21,
		41: 43, 43: 41,
	}
	if int(permitted.get(_active_map_id, 0)) != destination_map_id:
		_respond(request_id, command, _failure("TRAVEL_NOT_ALLOWED"))
		return
	_active_map_id = destination_map_id
	_position = CityMapRules.default_spawn(_active_map_id)
	_respond(request_id, command, {"ok": true, "map_id": _active_map_id})
	_emit_current_snapshot()


func _move_intent(request_id: int, command: String, payload: Dictionary) -> void:
	var validation := ProtocolV1.validate_move_intent(payload)
	if not validation.ok:
		_respond(request_id, command, _failure(validation.code))
		return
	# Este doble no integra movimiento. Solo confirma que el paquete cruzó la
	# misma validación estricta que usará el transporte real.
	_respond(request_id, command, {"ok": true})


func _emit_current_snapshot() -> void:
	_snapshot_sequence += 1
	var players: Array[Dictionary] = [{
		"entity_id": 501,
		"character_id": _selected_character_id,
		"map_id": _active_map_id,
		"position_x": _position.x,
		"position_y": _position.y,
		"rotation_tenths": 900,
		"ack_sequence": 0,
	}]
	if _active_map_id == 1:
		players.append({
			"entity_id": 9001,
			"character_id": 9001,
			"map_id": 1,
			"position_x": _position.x + 500,
			"position_y": _position.y + 500,
			"rotation_tenths": 2250,
			"ack_sequence": 0,
		})
	snapshot_received.emit({
		"protocol_version": ProtocolV1.VERSION,
		"type": ProtocolV1.WORLD_SNAPSHOT,
		"tick": _snapshot_sequence,
		"sequence": _snapshot_sequence,
		"players": players,
	})


func _respond_inventory(request_id: int, command: String) -> void:
	_respond(request_id, command, {
		"ok": true,
		"hp": _hp,
		"max_hp": _max_hp,
		"gold": _gold,
		"inventory": _inventory.duplicate(true),
		"equipment": _equipment.duplicate(true),
	})


func _respond(request_id: int, command: String, response: Dictionary) -> void:
	response_received.emit(request_id, command, response)


func _copy_characters() -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for character: Dictionary in _characters:
		copy.append(character.duplicate(true))
	return copy


func _has_character(character_id: int) -> bool:
	for character: Dictionary in _characters:
		if int(character.character_id) == character_id:
			return true
	return false


func _selected_name() -> String:
	for character: Dictionary in _characters:
		if int(character.character_id) == _selected_character_id:
			return str(character.display_name)
	return "Unknown"


func _inventory_index(slot: int) -> int:
	for index in range(_inventory.size()):
		if int(_inventory[index].slot) == slot:
			return index
	return -1


func _shop_state() -> Dictionary:
	return {
		"npc_name": "Mercader (placeholder)",
		"items": [{"item_id": 27001, "name": "Poción roja", "price": 50}],
	}


func _quest_state(status: String) -> Dictionary:
	return {
		"quest_id": "intro_city_guard",
		"title": "Primer encargo",
		"status": status,
		"description": "Habla con el guardia de la ciudad.",
	}


func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code}
