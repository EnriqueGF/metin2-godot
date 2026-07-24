class_name EnetOnlineTransportAdapter
extends "res://client/online/transport/client_transport.gd"

const EnetGameClient = preload("res://client/network/enet_game_client.gd")
const OnlineCommands = preload("res://client/online/online_commands.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const SnapshotContract = preload(
	"res://client/online/gameplay_snapshot_contract.gd"
)

const MAX_PACKETS_PER_PUMP := 512
const MAX_PENDING_REQUESTS := 256
const MAX_REQUEST_ID := 2_147_483_647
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

## El cliente ENet es inyectable para poder probar toda la correlación sin red.
var client: RefCounted
var pending_requests: Dictionary = {}
var pending_gameplay_sequences: Dictionary = {}
var selected_character_id := 0
var next_gameplay_sequence := 0
var rejected_packets := 0
var last_gameplay_snapshot_sequence := 0
var last_gameplay_snapshot_tick := -1

var _next_request_id := 1
var _disconnect_reported := false


func _init(client_override: RefCounted = null) -> void:
	client = client_override if client_override != null else EnetGameClient.new()


func connect_to_server(host: String, port: int) -> int:
	if client == null or not client.has_method("connect_to_server"):
		return ERR_UNAVAILABLE
	_disconnect_reported = false
	return int(client.call("connect_to_server", host, port))


func pump() -> void:
	if client == null:
		return
	if client.has_method("pump"):
		client.call("pump")
	var processed := 0
	while processed < MAX_PACKETS_PER_PUMP:
		var packet := _take_next_packet()
		if packet.is_empty():
			break
		processed += 1
		_dispatch_packet(packet)
	if not _disconnect_reported and (
		_bool_property("server_disconnected") or _bool_property("connection_failed")
	):
		_disconnect_reported = true
		disconnected.emit(
			"server_disconnected" if _bool_property("server_disconnected")
			else "connection_failed"
		)


func submit_request(command: String, payload: Dictionary) -> int:
	var request_id := _take_request_id()
	if command not in OnlineCommands.ALL:
		_emit_submission_failure(request_id, command, "UNSUPPORTED_COMMAND")
		return request_id
	if command != OnlineCommands.MOVE_INTENT and pending_requests.size() >= MAX_PENDING_REQUESTS:
		_emit_submission_failure(request_id, command, "TOO_MANY_PENDING_REQUESTS")
		return request_id
	if command in GAMEPLAY_COMMANDS:
		_submit_gameplay(request_id, command, payload)
		return request_id
	match command:
		OnlineCommands.LOGIN:
			_submit_wire_call(request_id, command, "send_login", [
				str(payload.get("username", "")), str(payload.get("password", "")),
			], "login")
		OnlineCommands.LIST_CHARACTERS:
			_submit_wire_call(request_id, command, "send_character_list", [], "list")
		OnlineCommands.CREATE_CHARACTER:
			_submit_wire_call(request_id, command, "send_character_create", [
				str(payload.get("display_name", "")),
				str(payload.get("class_id", "warrior")),
				int(payload.get("kingdom", 0)),
			], "create")
		OnlineCommands.SELECT_CHARACTER:
			_submit_wire_call(request_id, command, "send_character_select", [
				int(payload.get("character_id", 0)),
			], "select")
		OnlineCommands.SEND_CHAT:
			_submit_wire_call(request_id, command, "send_chat", [
				str(payload.get("message", "")),
			], "chat")
		OnlineCommands.MOVE_INTENT:
			_submit_move(request_id, command, payload)
		_:
			_emit_submission_failure(request_id, command, "UNSUPPORTED_COMMAND")
	return request_id


func synchronize_gameplay_sequence(
	character_id: int,
	next_sequence: int,
	force_reset := false
) -> bool:
	if character_id <= 0 or next_sequence < 0:
		return false
	if force_reset or character_id != selected_character_id:
		pending_gameplay_sequences.clear()
		_clear_pending_gameplay_requests()
		selected_character_id = character_id
		next_gameplay_sequence = next_sequence
		return true
	if next_gameplay_sequence == 0 or next_sequence == 0:
		# Cero es el estado terminal tras consumir MAX_INT y nunca se rebobina.
		next_gameplay_sequence = 0
		return true
	# A snapshot anterior a una orden en vuelo no puede rebobinar el productor.
	next_gameplay_sequence = maxi(next_gameplay_sequence, next_sequence)
	return true


func close() -> void:
	pending_requests.clear()
	pending_gameplay_sequences.clear()
	selected_character_id = 0
	next_gameplay_sequence = 0
	last_gameplay_snapshot_sequence = 0
	last_gameplay_snapshot_tick = -1
	if client != null and client.has_method("close"):
		client.call("close")
	disconnected.emit("transport_closed")


func _submit_wire_call(
	request_id: int,
	command: String,
	method: String,
	arguments: Array,
	stage: String,
	context: Dictionary = {}
) -> void:
	if client == null or not client.has_method(method):
		_emit_submission_failure(request_id, command, "TRANSPORT_METHOD_UNAVAILABLE")
		return
	var send_result: Variant = client.callv(method, arguments)
	var accepted := _accepted_send(send_result)
	if not accepted.ok:
		_emit_submission_failure(request_id, command, accepted.code)
		return
	var wire_request_id := int(accepted.request_id)
	pending_requests[wire_request_id] = {
		"request_id": request_id,
		"command": command,
		"stage": stage,
		"context": context.duplicate(true),
	}


func _submit_move(request_id: int, command: String, payload: Dictionary) -> void:
	if client == null or not client.has_method("send_move"):
		_emit_submission_failure(request_id, command, "TRANSPORT_METHOD_UNAVAILABLE")
		return
	var send_result: Variant = client.call(
		"send_move", int(payload.get("axis_x", 0)), int(payload.get("axis_y", 0))
	)
	var accepted := _accepted_send(send_result, false)
	if not accepted.ok:
		_emit_submission_failure(request_id, command, accepted.code)
		return
	# Movimiento se confirma por ack de world_snapshot, no por una respuesta RPC.
	response_received.emit(request_id, command, {"ok": true, "code": "QUEUED"})


func _submit_gameplay(request_id: int, command: String, payload: Dictionary) -> void:
	if selected_character_id <= 0:
		_emit_submission_failure(request_id, command, "CHARACTER_NOT_SELECTED")
		return
	if next_gameplay_sequence <= 0:
		_emit_submission_failure(request_id, command, "GAMEPLAY_SEQUENCE_EXHAUSTED")
		return
	if client == null or not client.has_method("send_gameplay"):
		_emit_submission_failure(request_id, command, "TRANSPORT_METHOD_UNAVAILABLE")
		return
	var protocol_type := _protocol_type_for(command)
	var fields_result := _gameplay_fields(command, payload)
	if not fields_result.ok:
		_emit_submission_failure(request_id, command, fields_result.code)
		return
	var sequence := next_gameplay_sequence
	var gameplay_command := GameplayProtocolV1.make_command(
		protocol_type,
		selected_character_id,
		sequence,
		fields_result.value,
	)
	var validation := GameplayProtocolV1.validate_command(gameplay_command)
	if not validation.ok:
		_emit_submission_failure(request_id, command, validation.code)
		return
	var send_result: Variant = client.call("send_gameplay", validation.value)
	var accepted := _accepted_send(send_result)
	if not accepted.ok:
		_emit_submission_failure(request_id, command, accepted.code)
		return
	var wire_request_id := int(accepted.request_id)
	next_gameplay_sequence = 0 if sequence >= MAX_REQUEST_ID else sequence + 1
	pending_requests[wire_request_id] = {
		"request_id": request_id,
		"command": command,
		"stage": "gameplay",
		"sequence": sequence,
		"protocol_type": protocol_type,
	}
	pending_gameplay_sequences[sequence] = wire_request_id


func _dispatch_packet(packet: Dictionary) -> void:
	var packet_type := str(packet.get("type", ""))
	match packet_type:
		"world_snapshot":
			snapshot_received.emit(packet)
		"gameplay_snapshot":
			_handle_gameplay_snapshot(packet)
		"gameplay_command_response":
			_handle_gameplay_response(packet)
		"chat_event":
			_handle_chat_event(packet)
		"command_error":
			_handle_correlated_response(packet)
		"login_response", "character_list_response", "character_create_response", \
		"character_select_response", "chat_response":
			_handle_correlated_response(packet)
		_:
			rejected_packets += 1


func _handle_correlated_response(packet: Dictionary) -> void:
	var wire_request_id := int(packet.get("request_id", 0))
	if wire_request_id <= 0 or not pending_requests.has(wire_request_id):
		rejected_packets += 1
		return
	var pending: Dictionary = pending_requests[wire_request_id]
	pending_requests.erase(wire_request_id)
	var request_id := int(pending.request_id)
	var command := str(pending.command)
	if str(pending.get("stage", "")) == "gameplay":
		pending_gameplay_sequences.erase(int(pending.get("sequence", 0)))
	if not _valid_response_header(packet):
		response_received.emit(request_id, command, {
			"ok": false, "code": "MALFORMED_WIRE_RESPONSE",
		})
		return
	if not bool(packet.ok):
		response_received.emit(request_id, command, {
			"ok": false, "code": str(packet.code),
		})
		return
	match str(pending.stage):
		"login":
			_continue_login_with_roster(request_id, command, packet)
		"login_list", "list":
			var roster_result := _normalize_roster(packet.get("characters", null))
			if not roster_result.ok:
				response_received.emit(request_id, command, {
					"ok": false, "code": roster_result.code,
				})
				return
			var response := {"ok": true, "code": "OK", "characters": roster_result.value}
			if str(pending.stage) == "login_list":
				var context: Dictionary = pending.context
				response["session_id"] = str(context.get("session_id", ""))
				response["account_id"] = int(context.get("account_id", 0))
			response_received.emit(request_id, command, response)
		"create":
			var character_result := _normalize_character(packet.get("character", null))
			response_received.emit(
				request_id,
				command,
				{"ok": true, "code": "OK", "character": character_result.value}
				if character_result.ok
				else {"ok": false, "code": character_result.code},
			)
		"select":
			_handle_select_response(request_id, command, packet)
		"chat":
			response_received.emit(request_id, command, {"ok": true, "code": "OK"})
		_:
			response_received.emit(request_id, command, {"ok": true, "code": "OK"})


func _continue_login_with_roster(
	request_id: int,
	command: String,
	packet: Dictionary
) -> void:
	var session_id := str(packet.get("session_id", ""))
	var account_id := int(packet.get("account_id", 0))
	if session_id.is_empty() or account_id <= 0:
		response_received.emit(request_id, command, {
			"ok": false, "code": "INVALID_LOGIN_RESPONSE",
		})
		return
	_submit_wire_call(
		request_id,
		command,
		"send_character_list",
		[],
		"login_list",
		{"session_id": session_id, "account_id": account_id},
	)


func _handle_select_response(
	request_id: int,
	command: String,
	packet: Dictionary
) -> void:
	var character_id := int(packet.get("character_id", 0))
	var map_id := int(packet.get("map_id", 0))
	var next_input_sequence := int(packet.get("next_input_sequence", 0))
	var next_sequence := int(packet.get("next_gameplay_sequence", 0))
	var state_result := SnapshotContract.normalize_local_state(
		packet.get("gameplay_state", null), map_id
	)
	if (
		character_id <= 0
		or next_input_sequence <= 0
		or next_sequence < 0
		or not state_result.ok
		or int(state_result.value.character_id) != character_id
		or int(state_result.value.next_gameplay_sequence) != next_sequence
	):
		response_received.emit(request_id, command, {
			"ok": false,
			"code": state_result.code if not state_result.ok else "INVALID_SELECTION_RESPONSE",
		})
		return
	synchronize_gameplay_sequence(character_id, next_sequence, true)
	last_gameplay_snapshot_sequence = 0
	last_gameplay_snapshot_tick = -1
	response_received.emit(request_id, command, {
		"ok": true,
		"code": "OK",
		"entity_id": int(packet.get("entity_id", 0)),
		"character_id": character_id,
		"map_id": map_id,
		"position_x": int(packet.get("position_x", 0)),
		"position_y": int(packet.get("position_y", 0)),
		"next_input_sequence": next_input_sequence,
		"next_gameplay_sequence": next_sequence,
		"reconnected": bool(packet.get("reconnected", false)),
		"gameplay_state": state_result.value,
	})


func _handle_gameplay_response(packet: Dictionary) -> void:
	var sequence := int(packet.get("sequence", 0))
	var wire_request_id := int(packet.get("request_id", 0))
	if (
		sequence <= 0
		or not pending_gameplay_sequences.has(sequence)
		or int(pending_gameplay_sequences[sequence]) != wire_request_id
		or not pending_requests.has(wire_request_id)
	):
		rejected_packets += 1
		return
	var pending: Dictionary = pending_requests[wire_request_id]
	if not _valid_gameplay_response(packet, pending):
		rejected_packets += 1
		return
	pending_gameplay_sequences.erase(sequence)
	pending_requests.erase(wire_request_id)
	response_received.emit(
		int(pending.request_id),
		str(pending.command),
		{
			"ok": bool(packet.ok),
			"code": str(packet.code),
			"sequence": sequence,
			"tick": int(packet.tick),
			"command_type": str(packet.command_type),
		},
	)


func _handle_gameplay_snapshot(packet: Dictionary) -> void:
	var result := SnapshotContract.normalize_snapshot(packet)
	if not result.ok:
		rejected_packets += 1
		return
	var snapshot: Dictionary = result.value
	if int(snapshot.character_id) != selected_character_id:
		rejected_packets += 1
		return
	if (
		int(snapshot.sequence) <= last_gameplay_snapshot_sequence
		or int(snapshot.tick) < last_gameplay_snapshot_tick
	):
		rejected_packets += 1
		return
	last_gameplay_snapshot_sequence = int(snapshot.sequence)
	last_gameplay_snapshot_tick = int(snapshot.tick)
	synchronize_gameplay_sequence(
		int(snapshot.character_id),
		int(snapshot.local_state.next_gameplay_sequence),
	)
	gameplay_snapshot_received.emit(snapshot)


func _handle_chat_event(packet: Dictionary) -> void:
	var fields := [
		"protocol_version", "type", "request_id", "sender_character_id",
		"sender_name", "map_id", "message",
	]
	if not _has_exact_fields(packet, fields):
		rejected_packets += 1
		return
	var sender_character_id := int(packet.sender_character_id)
	var map_id := int(packet.map_id)
	var message := str(packet.message)
	var sender_name := str(packet.sender_name)
	if (
		int(packet.protocol_version) != 1
		or packet.type != "chat_event"
		or int(packet.request_id) <= 0
		or sender_character_id <= 0
		or map_id not in [1, 3, 21, 23, 41, 43]
		or sender_name.is_empty()
		or sender_name.to_utf8_buffer().size() > 24
		or message.is_empty()
		or message.to_utf8_buffer().size() > 240
	):
		rejected_packets += 1
		return
	var wire_request_id := int(packet.request_id)
	if pending_requests.has(wire_request_id):
		var pending: Dictionary = pending_requests[wire_request_id]
		if (
			str(pending.get("stage", "")) == "chat"
			and sender_character_id == selected_character_id
		):
			pending_requests.erase(wire_request_id)
			response_received.emit(
				int(pending.request_id),
				str(pending.command),
				{"ok": true, "code": "OK"},
			)
	chat_event_received.emit({
		"request_id": int(packet.request_id),
		"sender_character_id": sender_character_id,
		"sender": sender_name,
		"map_id": map_id,
		"message": message,
	})


func _valid_gameplay_response(packet: Dictionary, pending: Dictionary) -> bool:
	var wire_result := GameplayProtocolV1.validate_command_response(packet)
	if not wire_result.ok:
		return false
	packet = wire_result.value
	return (
		int(packet.character_id) == selected_character_id
		and int(packet.sequence) == int(pending.sequence)
		and str(packet.command_type) == str(pending.protocol_type)
		and int(packet.tick) >= 0
	)


func _valid_response_header(packet: Dictionary) -> bool:
	return (
		int(packet.get("protocol_version", 0)) == 1
		and typeof(packet.get("ok", null)) == TYPE_BOOL
		and typeof(packet.get("code", null)) == TYPE_STRING
		and not str(packet.code).is_empty()
	)


func _normalize_roster(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() > 4:
		return {"ok": false, "code": "INVALID_CHARACTER_LIST", "value": []}
	var normalized: Array[Dictionary] = []
	var character_ids: Dictionary = {}
	for character_variant: Variant in value:
		var result := _normalize_character(character_variant)
		if not result.ok or character_ids.has(int(result.value.get("character_id", 0))):
			return {"ok": false, "code": "INVALID_CHARACTER_LIST", "value": []}
		character_ids[int(result.value.character_id)] = true
		normalized.append(result.value)
	return {"ok": true, "code": "OK", "value": normalized}


func _normalize_character(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return {"ok": false, "code": "INVALID_CHARACTER", "value": {}}
	var character_id := int(value.get("character_id", 0))
	var display_name := str(value.get("display_name", ""))
	var class_id := str(value.get("archetype", value.get("class_id", "")))
	var kingdom := int(value.get("kingdom", 0))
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


func _gameplay_fields(command: String, payload: Dictionary) -> Dictionary:
	match command:
		OnlineCommands.SELECT_TARGET:
			return _success_fields({"target_entity_id": int(payload.get("target_entity_id", 0))})
		OnlineCommands.ATTACK:
			# combo_index: golpe visual del combo (empuje/derribo en el golpe que se
			# ve). target_entity_id: la VÍCTIMA del swing (dwVID del CG_ATTACK
			# original); 0 = golpe al aire. La selección de UI nunca viaja aquí.
			return _success_fields({
				"combo_index": int(payload.get("combo_index", 0)),
				"target_entity_id": int(payload.get("target_entity_id", 0)),
			})
		OnlineCommands.PICKUP_DROP:
			return _success_fields({"drop_entity_id": int(payload.get("drop_entity_id", 0))})
		OnlineCommands.USE_ITEM, OnlineCommands.EQUIP_ITEM:
			return _success_fields({"inventory_slot": int(payload.get("slot", -1))})
		OnlineCommands.UNEQUIP_ITEM:
			return _success_fields({"equipment_slot": str(payload.get("equipment_slot", ""))})
		OnlineCommands.BUY_ITEM:
			return _success_fields({
				"npc_entity_id": int(payload.get("npc_entity_id", 0)),
				"item_vnum": int(payload.get("item_vnum", payload.get("item_id", 0))),
				"count": int(payload.get("count", 1)),
			})
		OnlineCommands.SELL_ITEM:
			return _success_fields({
				"npc_entity_id": int(payload.get("npc_entity_id", 0)),
				"inventory_slot": int(payload.get("inventory_slot", -1)),
				"count": int(payload.get("count", 1)),
			})
		OnlineCommands.USE_SKILL:
			return _success_fields({
				"skill_vnum": int(payload.get("skill_vnum", 0)),
				"target_entity_id": int(payload.get("target_entity_id", 0)),
			})
		OnlineCommands.ACCEPT_QUEST:
			return _success_fields({"npc_entity_id": int(payload.get("npc_entity_id", 0))})
		OnlineCommands.TRAVEL:
			return _success_fields({"destination_map_id": int(payload.get("destination_map_id", 0))})
	return {"ok": false, "code": "UNSUPPORTED_GAMEPLAY_COMMAND", "value": {}}


func _protocol_type_for(command: String) -> String:
	return str({
		OnlineCommands.SELECT_TARGET: GameplayProtocolV1.SELECT_TARGET,
		OnlineCommands.ATTACK: GameplayProtocolV1.ATTACK,
		OnlineCommands.PICKUP_DROP: GameplayProtocolV1.PICKUP_DROP,
		OnlineCommands.USE_ITEM: GameplayProtocolV1.USE_ITEM,
		OnlineCommands.EQUIP_ITEM: GameplayProtocolV1.EQUIP_ITEM,
		OnlineCommands.UNEQUIP_ITEM: GameplayProtocolV1.UNEQUIP_ITEM,
		OnlineCommands.BUY_ITEM: GameplayProtocolV1.SHOP_BUY,
		OnlineCommands.SELL_ITEM: GameplayProtocolV1.SHOP_SELL,
		OnlineCommands.USE_SKILL: GameplayProtocolV1.USE_SKILL,
		OnlineCommands.ACCEPT_QUEST: GameplayProtocolV1.QUEST_INTERACT,
		OnlineCommands.TRAVEL: GameplayProtocolV1.TRAVEL,
	}.get(command, ""))


func _accepted_send(value: Variant, require_request_id := true) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return {"ok": false, "code": "INVALID_TRANSPORT_RESULT", "request_id": 0}
	if not bool(value.get("ok", false)):
		return {
			"ok": false,
			"code": str(value.get("code", "SEND_FAILED")),
			"request_id": 0,
		}
	var request_id := int(value.get("request_id", 0))
	if require_request_id and request_id <= 0:
		return {"ok": false, "code": "INVALID_WIRE_REQUEST_ID", "request_id": 0}
	if require_request_id and pending_requests.has(request_id):
		return {"ok": false, "code": "DUPLICATE_WIRE_REQUEST_ID", "request_id": 0}
	return {"ok": true, "code": "OK", "request_id": request_id}


func _take_next_packet() -> Dictionary:
	if client.has_method("take_next_packet"):
		var packet: Variant = client.call("take_next_packet")
		return packet if typeof(packet) == TYPE_DICTIONARY else {}
	return {}


func _take_request_id() -> int:
	for _attempt in range(MAX_PENDING_REQUESTS + 1):
		var request_id := _next_request_id
		_next_request_id = 1 if _next_request_id >= MAX_REQUEST_ID else _next_request_id + 1
		if not _outer_request_id_in_use(request_id):
			return request_id
	# El límite de pendientes garantiza que esta rama solo puede alcanzarse si
	# el estado interno fue corrompido; cero nunca es un request_id válido.
	return 0


func _outer_request_id_in_use(request_id: int) -> bool:
	for pending: Dictionary in pending_requests.values():
		if int(pending.get("request_id", 0)) == request_id:
			return true
	return false


func _emit_submission_failure(request_id: int, command: String, code: String) -> void:
	response_received.emit(request_id, command, {
		"ok": false,
		"code": code if not code.is_empty() else "SEND_FAILED",
	})


func _clear_pending_gameplay_requests() -> void:
	for request_variant: Variant in pending_requests.keys():
		var request_id := int(request_variant)
		if str(pending_requests[request_id].get("stage", "")) == "gameplay":
			pending_requests.erase(request_id)


func _bool_property(property_name: String) -> bool:
	if client == null:
		return false
	for descriptor: Dictionary in client.get_property_list():
		if str(descriptor.get("name", "")) == property_name:
			return bool(client.get(property_name))
	return false


func _has_exact_fields(value: Dictionary, fields: Array) -> bool:
	if value.size() != fields.size():
		return false
	for field: Variant in fields:
		if not value.has(field):
			return false
	return true


func _success_fields(value: Dictionary) -> Dictionary:
	return {"ok": true, "code": "OK", "value": value}
