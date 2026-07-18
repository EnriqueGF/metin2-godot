extends RefCounted

const GameplayProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")

const MAX_PACKETS_PER_PUMP := 256
const SERVER_PEER_ID := 1

var peer: ENetMultiplayerPeer
var connected := false
var connection_failed := false
var server_disconnected := false
var rejected_packets := 0

var session_id := ""
var account_id := 0
var selected_character_id := 0
var next_input_sequence := 0

var _request_id := 0
var _inbox: Array[Dictionary] = []


func connect_to_server(host: String, port: int) -> int:
	if peer != null or host.is_empty() or port < 1 or port > 65_535:
		return ERR_ALREADY_IN_USE if peer != null else ERR_INVALID_PARAMETER
	peer = ENetMultiplayerPeer.new()
	var create_error := peer.create_client(host, port, 1)
	if create_error != OK:
		peer = null
		connection_failed = true
		return create_error
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	peer.transfer_channel = 0
	connected = false
	connection_failed = false
	server_disconnected = false
	return OK


func pump() -> void:
	if peer == null:
		return
	peer.poll()
	var status := peer.get_connection_status()
	if status == MultiplayerPeer.CONNECTION_CONNECTED:
		connected = true
	elif status == MultiplayerPeer.CONNECTION_DISCONNECTED:
		if connected:
			server_disconnected = true
		else:
			connection_failed = true
		connected = false
	var processed := 0
	while peer.get_available_packet_count() > 0 and processed < MAX_PACKETS_PER_PUMP:
		var payload := peer.get_packet()
		processed += 1
		var decoding := SessionProtocolV1.decode_server_packet(payload)
		if not decoding.ok:
			rejected_packets += 1
			continue
		var packet: Dictionary = decoding.value
		_apply_session_state(packet)
		_inbox.append(packet)


func send_login(username: String, password: String) -> Dictionary:
	return _send(SessionProtocolV1.make_login_request(_next_request_id(), username, password))


func send_character_list() -> Dictionary:
	return _send(SessionProtocolV1.make_character_list_request(_next_request_id(), session_id))


func send_character_create(
	display_name: String,
	archetype: String = SessionProtocolV1.ARCHETYPE_WARRIOR,
	kingdom: int = 1
) -> Dictionary:
	return _send(SessionProtocolV1.make_character_create_request(
		_next_request_id(), session_id, display_name, archetype, kingdom
	))


func send_character_select(character_id: int) -> Dictionary:
	return _send(SessionProtocolV1.make_character_select_request(
		_next_request_id(), session_id, character_id
	))


func send_move(axis_x: int, axis_y: int) -> Dictionary:
	if selected_character_id < 1 or next_input_sequence < 1:
		return {"ok": false, "code": "CHARACTER_NOT_SELECTED", "request_id": 0}
	var sequence := next_input_sequence
	var packet := GameplayProtocolV1.make_move_intent(
		session_id, selected_character_id, sequence, axis_x, axis_y
	)
	var result := _send(packet)
	if result.ok:
		next_input_sequence += 1
	return result


func send_raw(payload: PackedByteArray) -> int:
	if not connected or peer == null:
		return ERR_UNCONFIGURED
	peer.set_target_peer(SERVER_PEER_ID)
	return peer.put_packet(payload)


func take_packet(packet_type: String) -> Dictionary:
	for index in range(_inbox.size()):
		if _inbox[index].type == packet_type:
			var packet: Dictionary = _inbox[index]
			_inbox.remove_at(index)
			return packet
	return {}


func inbox_size() -> int:
	return _inbox.size()


func close() -> void:
	if peer != null:
		peer.close()
	peer = null
	connected = false


func _send(packet: Dictionary) -> Dictionary:
	if not connected or peer == null:
		return {"ok": false, "code": "NOT_CONNECTED", "request_id": int(packet.get("request_id", 0))}
	var encoding := SessionProtocolV1.encode_client_packet(packet)
	if not encoding.ok:
		return {"ok": false, "code": encoding.code, "request_id": int(packet.get("request_id", 0))}
	peer.set_target_peer(SERVER_PEER_ID)
	var error := peer.put_packet(encoding.value)
	return {
		"ok": error == OK,
		"code": "OK" if error == OK else "SEND_FAILED",
		"request_id": int(packet.get("request_id", 0)),
	}


func _apply_session_state(packet: Dictionary) -> void:
	match packet.type:
		SessionProtocolV1.LOGIN_RESPONSE:
			if packet.ok:
				session_id = packet.session_id
				account_id = packet.account_id
				selected_character_id = 0
				next_input_sequence = 0
		SessionProtocolV1.CHARACTER_SELECT_RESPONSE:
			if packet.ok:
				selected_character_id = packet.character_id
				next_input_sequence = packet.next_input_sequence


func _next_request_id() -> int:
	_request_id = 1 if _request_id >= SessionProtocolV1.MAX_REQUEST_ID else _request_id + 1
	return _request_id
