extends RefCounted

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")

const MAX_PACKETS_PER_PUMP := 256
const MAX_RELIABLE_INBOX_PACKETS := 256
const MAX_LATEST_SNAPSHOTS := 2
const MAX_INBOX_PACKETS := MAX_RELIABLE_INBOX_PACKETS + MAX_LATEST_SNAPSHOTS
const CHANNEL_COUNT := 2
const RELIABLE_CHANNEL := 0
const SERVER_PEER_ID := 1

var peer: ENetMultiplayerPeer
var connected := false
var connection_failed := false
var server_disconnected := false
var rejected_packets := 0
var dropped_inbox_packets := 0

var session_id := ""
var account_id := 0
var selected_character_id := 0
var next_input_sequence := 0
var next_gameplay_sequence := 0

var _request_id := 0
var _inbox: Array[Dictionary] = []
var _latest_snapshots: Dictionary = {}
var _latest_snapshot_order: Array[String] = []
var _snapshot_versions: Dictionary = {}


func connect_to_server(host: String, port: int) -> int:
	if peer != null or host.is_empty() or port < 1 or port > 65_535:
		return ERR_ALREADY_IN_USE if peer != null else ERR_INVALID_PARAMETER
	peer = ENetMultiplayerPeer.new()
	var create_error := peer.create_client(host, port, CHANNEL_COUNT)
	if create_error != OK:
		peer = null
		connection_failed = true
		_clear_session_state()
		return create_error
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	peer.transfer_channel = RELIABLE_CHANNEL
	connected = false
	connection_failed = false
	server_disconnected = false
	return OK


func pump() -> void:
	if peer == null:
		return
	peer.poll()
	var was_connected := connected
	var status := peer.get_connection_status()
	if status == MultiplayerPeer.CONNECTION_CONNECTED:
		connected = true
	elif status == MultiplayerPeer.CONNECTION_DISCONNECTED:
		if was_connected:
			server_disconnected = true
		else:
			connection_failed = true
		connected = false
		_clear_session_state()
	var processed := 0
	while peer.get_available_packet_count() > 0 and processed < MAX_PACKETS_PER_PUMP:
		var payload := peer.get_packet()
		processed += 1
		var decoding := SessionProtocolV1.decode_server_packet(payload)
		if not decoding.ok:
			rejected_packets += 1
			continue
		var packet: Dictionary = decoding.value
		if _store_packet(packet):
			_apply_session_state(packet)


func send_login(username: String, password: String) -> Dictionary:
	return _send(SessionProtocolV1.make_login_request(_next_request_id(), username, password))


func send_character_list() -> Dictionary:
	return _send(SessionProtocolV1.make_character_list_request(
		_next_request_id(), session_id
	))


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
	var packet := MovementProtocolV1.make_move_intent(
		session_id, selected_character_id, sequence, axis_x, axis_y
	)
	var result := _send(packet)
	if result.ok:
		next_input_sequence = (
			0 if sequence >= MovementProtocolV1.MAX_SEQUENCE else sequence + 1
		)
	return result


func send_gameplay(command: Dictionary) -> Dictionary:
	if selected_character_id < 1:
		return {"ok": false, "code": "CHARACTER_NOT_SELECTED", "request_id": 0}
	if next_gameplay_sequence == 0:
		return {"ok": false, "code": "GAMEPLAY_SEQUENCE_EXHAUSTED", "request_id": 0}
	if (
		int(command.get("character_id", 0)) != selected_character_id
		or int(command.get("sequence", 0)) != next_gameplay_sequence
	):
		return {"ok": false, "code": "GAMEPLAY_SEQUENCE_MISMATCH", "request_id": 0}
	var packet := command.duplicate(true)
	var request_id := _next_request_id()
	# Correlation belongs to this transport. Callers cannot smuggle a duplicate
	# or overwrite another pending request through additional command fields.
	packet.request_id = request_id
	var validation := GameplayProtocolV1.validate_command(packet)
	if not validation.ok:
		return {"ok": false, "code": validation.code, "request_id": request_id}
	var result := _send(validation.value)
	if result.ok:
		next_gameplay_sequence = (
			0
			if int(packet.sequence) >= GameplayProtocolV1.MAX_INTEGER
			else int(packet.sequence) + 1
		)
	return result


func send_chat(message: String) -> Dictionary:
	return _send(SessionProtocolV1.make_chat_send(
		_next_request_id(), session_id, message
	))


func send_raw(payload: PackedByteArray) -> int:
	if not connected or peer == null:
		return ERR_UNCONFIGURED
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	peer.transfer_channel = RELIABLE_CHANNEL
	peer.set_target_peer(SERVER_PEER_ID)
	return peer.put_packet(payload)


func take_packet(packet_type: String) -> Dictionary:
	if _latest_snapshots.has(packet_type):
		var packet: Dictionary = _latest_snapshots[packet_type]
		_latest_snapshots.erase(packet_type)
		_latest_snapshot_order.erase(packet_type)
		return packet
	for index in range(_inbox.size()):
		if _inbox[index].type == packet_type:
			var packet: Dictionary = _inbox[index]
			_inbox.remove_at(index)
			return packet
	return {}


func take_next_packet() -> Dictionary:
	if not _inbox.is_empty():
		return _inbox.pop_front()
	if _latest_snapshot_order.is_empty():
		return {}
	var packet_type: String = _latest_snapshot_order.pop_front()
	var packet: Dictionary = _latest_snapshots.get(packet_type, {})
	_latest_snapshots.erase(packet_type)
	return packet


func drain_packets(limit: int = MAX_INBOX_PACKETS) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var bounded_limit := clampi(limit, 0, MAX_INBOX_PACKETS)
	while result.size() < bounded_limit:
		var packet := take_next_packet()
		if packet.is_empty():
			break
		result.append(packet)
	return result


func inbox_size() -> int:
	return _inbox.size() + _latest_snapshots.size()


func close() -> void:
	if peer != null:
		peer.close()
	peer = null
	connected = false
	_clear_session_state()


func _send(packet: Dictionary) -> Dictionary:
	if not connected or peer == null:
		return {
			"ok": false,
			"code": "NOT_CONNECTED",
			"request_id": int(packet.get("request_id", 0)),
		}
	var encoding := SessionProtocolV1.encode_client_packet(packet)
	if not encoding.ok:
		return {
			"ok": false,
			"code": encoding.code,
			"request_id": int(packet.get("request_id", 0)),
		}
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	peer.transfer_channel = RELIABLE_CHANNEL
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
				_clear_selection_state()
		SessionProtocolV1.CHARACTER_SELECT_RESPONSE:
			if packet.ok:
				selected_character_id = packet.character_id
				next_input_sequence = packet.next_input_sequence
				next_gameplay_sequence = packet.next_gameplay_sequence
				_clear_snapshot_inbox()
		GameplayProtocolV1.GAMEPLAY_SNAPSHOT:
			if int(packet.character_id) != selected_character_id:
				return
			var next_sequence := int(packet.local_state.next_gameplay_sequence)
			if next_gameplay_sequence == 0 or next_sequence == 0:
				next_gameplay_sequence = 0
			else:
				next_gameplay_sequence = maxi(next_gameplay_sequence, next_sequence)


func _store_packet(packet: Dictionary) -> bool:
	var packet_type := str(packet.type)
	if packet_type in [MovementProtocolV1.WORLD_SNAPSHOT, GameplayProtocolV1.GAMEPLAY_SNAPSHOT]:
		if not _is_newer_snapshot(packet_type, packet):
			rejected_packets += 1
			return false
		_snapshot_versions[packet_type] = {
			"tick": int(packet.tick),
			"sequence": int(packet.sequence),
		}
		if not _latest_snapshots.has(packet_type):
			if _latest_snapshots.size() >= MAX_LATEST_SNAPSHOTS:
				rejected_packets += 1
				return false
			_latest_snapshot_order.append(packet_type)
		_latest_snapshots[packet_type] = packet
		return true
	if _inbox.size() >= MAX_RELIABLE_INBOX_PACKETS:
		# A reliable arrival may evict the oldest reliable packet. Snapshots never
		# do: lossy traffic cannot destroy a login/select/gameplay response.
		_inbox.pop_front()
		dropped_inbox_packets += 1
	_inbox.append(packet)
	return true


func _is_newer_snapshot(packet_type: String, packet: Dictionary) -> bool:
	if packet_type == GameplayProtocolV1.GAMEPLAY_SNAPSHOT:
		if selected_character_id < 1 or int(packet.character_id) != selected_character_id:
			return false
	if not _snapshot_versions.has(packet_type):
		return true
	var previous: Dictionary = _snapshot_versions[packet_type]
	var tick := int(packet.tick)
	var sequence := int(packet.sequence)
	return tick > int(previous.tick) or (
		tick == int(previous.tick) and sequence > int(previous.sequence)
	)


func _clear_session_state() -> void:
	session_id = ""
	account_id = 0
	_request_id = 0
	_clear_selection_state()
	_inbox.clear()


func _clear_selection_state() -> void:
	selected_character_id = 0
	next_input_sequence = 0
	next_gameplay_sequence = 0
	_clear_snapshot_inbox()


func _clear_snapshot_inbox() -> void:
	_latest_snapshots.clear()
	_latest_snapshot_order.clear()
	_snapshot_versions.clear()


func _next_request_id() -> int:
	_request_id = (
		1 if _request_id >= SessionProtocolV1.MAX_REQUEST_ID else _request_id + 1
	)
	return _request_id
