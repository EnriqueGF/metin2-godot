extends RefCounted

const GameplayProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const PlayerState = preload("res://shared/domain/player_state.gd")

const MAX_CONNECTED_PEERS := 128

var account_repository: RefCounted
var character_repository: RefCounted
var world: RefCounted

var _peers: Dictionary = {}
var _issued_sessions: Dictionary = {}


func _init(
	account_repository_value: RefCounted,
	character_repository_value: RefCounted,
	world_value: RefCounted
) -> void:
	account_repository = account_repository_value
	character_repository = character_repository_value
	world = world_value


func connect_peer(peer_id: int) -> Dictionary:
	if peer_id < 1:
		return _failure("INVALID_PEER")
	if _peers.has(peer_id):
		return _success()
	if _peers.size() >= MAX_CONNECTED_PEERS:
		return _failure("SESSION_CAPACITY_REACHED")
	_peers[peer_id] = {
		"account_id": 0,
		"session_id": "",
		"selected_character_id": 0,
	}
	return _success()


func disconnect_peer(peer_id: int) -> Dictionary:
	if not _peers.has(peer_id):
		return _success()
	var state: Dictionary = _peers[peer_id]
	var leave_result := _leave_if_still_authoritative(state)
	if not state.session_id.is_empty():
		_issued_sessions.erase(state.session_id)
	_peers.erase(peer_id)
	if not leave_result.ok:
		return leave_result
	return _success()


func handle_packet(peer_id: int, packet: Dictionary) -> Array[Dictionary]:
	if not _peers.has(peer_id):
		var connect_result := connect_peer(peer_id)
		if not connect_result.ok:
			return [SessionProtocolV1.make_command_error(0, connect_result.code)]
	match packet.type:
		SessionProtocolV1.LOGIN_REQUEST:
			return [_handle_login(peer_id, packet)]
		SessionProtocolV1.CHARACTER_LIST_REQUEST:
			return [_handle_list(peer_id, packet)]
		SessionProtocolV1.CHARACTER_CREATE_REQUEST:
			return [_handle_create(peer_id, packet)]
		SessionProtocolV1.CHARACTER_SELECT_REQUEST:
			return [_handle_select(peer_id, packet)]
		GameplayProtocolV1.MOVE_INTENT:
			var movement_error := _handle_move(peer_id, packet)
			return [] if movement_error.is_empty() else [SessionProtocolV1.make_command_error(0, movement_error)]
		_:
			return [SessionProtocolV1.make_command_error(0, "UNSUPPORTED_TYPE")]


func selected_peer_ids() -> Array[int]:
	var result: Array[int] = []
	for peer_id in _peers:
		if int(_peers[peer_id].selected_character_id) > 0:
			result.append(int(peer_id))
	result.sort()
	return result


func connected_peer_ids() -> Array[int]:
	var result: Array[int] = []
	for peer_id in _peers:
		result.append(int(peer_id))
	result.sort()
	return result


func connected_peer_count() -> int:
	return _peers.size()


func session_for_peer(peer_id: int) -> String:
	if not _peers.has(peer_id):
		return ""
	return _peers[peer_id].session_id


func selected_character_for_peer(peer_id: int) -> int:
	if not _peers.has(peer_id):
		return 0
	return int(_peers[peer_id].selected_character_id)


func _handle_login(peer_id: int, packet: Dictionary) -> Dictionary:
	var authentication: Dictionary = account_repository.authenticate(packet.username, packet.password)
	if not authentication.ok:
		return SessionProtocolV1.make_login_response(
			packet.request_id, false, "INVALID_CREDENTIALS"
		)
	var state: Dictionary = _peers[peer_id]
	var leave_result := _leave_if_still_authoritative(state)
	if not leave_result.ok:
		return SessionProtocolV1.make_login_response(
			packet.request_id, false, "CHARACTER_SAVE_FAILED"
		)
	if not state.session_id.is_empty():
		_issued_sessions.erase(state.session_id)
	var session_id := _new_session_id()
	if session_id.is_empty():
		return SessionProtocolV1.make_login_response(
			packet.request_id, false, "SESSION_ID_EXHAUSTED"
		)
	state.account_id = int(authentication.account_id)
	state.session_id = session_id
	state.selected_character_id = 0
	_issued_sessions[session_id] = peer_id
	return SessionProtocolV1.make_login_response(
		packet.request_id, true, "OK", session_id, state.account_id
	)


func _handle_list(peer_id: int, packet: Dictionary) -> Dictionary:
	var authorization := _authorize(peer_id, packet.session_id)
	if not authorization.ok:
		return SessionProtocolV1.make_list_response(packet.request_id, false, authorization.code)
	var result: Dictionary = account_repository.list_characters(authorization.account_id)
	if not result.ok:
		return SessionProtocolV1.make_list_response(packet.request_id, false, result.code)
	return SessionProtocolV1.make_list_response(packet.request_id, true, "OK", result.characters)


func _handle_create(peer_id: int, packet: Dictionary) -> Dictionary:
	var authorization := _authorize(peer_id, packet.session_id)
	if not authorization.ok:
		return SessionProtocolV1.make_create_response(packet.request_id, false, authorization.code)
	var create_result: Dictionary = account_repository.create_character(
		authorization.account_id,
		packet.display_name,
		packet.archetype,
		packet.kingdom
	)
	if not create_result.ok:
		return SessionProtocolV1.make_create_response(packet.request_id, false, create_result.code)

	var character: Dictionary = create_result.character
	var player = PlayerState.create_default(character.character_id)
	player.display_name = character.display_name
	player.map_id = _city_one_for_kingdom(character.kingdom)
	player.position = CityMapRules.default_spawn(player.map_id)
	var save_result: Dictionary = character_repository.save_character(player)
	if not save_result.ok:
		var rollback: Dictionary = account_repository.delete_character(
			authorization.account_id, character.character_id
		)
		var code := "CHARACTER_PERSISTENCE_FAILED" if rollback.ok else "CHARACTER_ROLLBACK_FAILED"
		return SessionProtocolV1.make_create_response(packet.request_id, false, code)
	return SessionProtocolV1.make_create_response(packet.request_id, true, "OK", character)


func _handle_select(peer_id: int, packet: Dictionary) -> Dictionary:
	var authorization := _authorize(peer_id, packet.session_id)
	if not authorization.ok:
		return SessionProtocolV1.make_select_response(packet.request_id, false, authorization.code)
	if not account_repository.owns_character(authorization.account_id, packet.character_id):
		return SessionProtocolV1.make_select_response(packet.request_id, false, "CHARACTER_NOT_OWNED")
	var peer_state: Dictionary = _peers[peer_id]
	if (
		int(peer_state.selected_character_id) > 0
		and int(peer_state.selected_character_id) != int(packet.character_id)
	):
		var leave_result := _leave_if_still_authoritative(peer_state)
		if not leave_result.ok:
			return SessionProtocolV1.make_select_response(
				packet.request_id, false, "CHARACTER_SAVE_FAILED"
			)
	var join_result: Dictionary = world.join_player(packet.session_id, packet.character_id)
	if not join_result.ok:
		return SessionProtocolV1.make_select_response(packet.request_id, false, join_result.code)
	peer_state.selected_character_id = int(packet.character_id)
	# A newly authorized peer may claim a character while an older connection is
	# still alive. AuthoritativeWorld reuses the entity; this clears the old
	# transport's selection so it receives no snapshots and can send no commands.
	for other_peer_id in _peers:
		if int(other_peer_id) == peer_id:
			continue
		var other: Dictionary = _peers[other_peer_id]
		if int(other.selected_character_id) == int(packet.character_id):
			other.selected_character_id = 0
	var player = world.player_for_character(packet.character_id)
	var selection := {
		"entity_id": join_result.value.entity_id,
		"character_id": packet.character_id,
		"map_id": player.map_id,
		"position_x": player.position.x,
		"position_y": player.position.y,
		"next_input_sequence": join_result.value.next_input_sequence,
		"reconnected": join_result.value.reconnected,
	}
	return SessionProtocolV1.make_select_response(packet.request_id, true, "OK", selection)


func _handle_move(peer_id: int, packet: Dictionary) -> String:
	if not _peers.has(peer_id):
		return "PEER_NOT_CONNECTED"
	var state: Dictionary = _peers[peer_id]
	if int(state.account_id) < 1 or state.session_id != packet.session_id:
		return "SESSION_PEER_MISMATCH"
	if int(state.selected_character_id) < 1 or int(state.selected_character_id) != int(packet.character_id):
		return "CHARACTER_PEER_MISMATCH"
	var result: Dictionary = world.submit_move(packet)
	return "" if result.ok else result.code


func _authorize(peer_id: int, session_id: String) -> Dictionary:
	if not _peers.has(peer_id):
		return _failure("PEER_NOT_CONNECTED")
	var state: Dictionary = _peers[peer_id]
	if int(state.account_id) < 1 or state.session_id != session_id:
		return _failure("SESSION_PEER_MISMATCH")
	return {"ok": true, "code": "OK", "account_id": int(state.account_id)}


func _leave_if_still_authoritative(state: Dictionary) -> Dictionary:
	if int(state.selected_character_id) < 1 or state.session_id.is_empty():
		state.selected_character_id = 0
		return _success()
	# A replacement session may already own this character. Never let the old
	# peer's eventual disconnect remove the replacement entity.
	if world.player_for_session(state.session_id) == null:
		state.selected_character_id = 0
		return _success()
	var leave_result: Dictionary = world.leave_player(state.session_id)
	state.selected_character_id = 0
	return leave_result


func _new_session_id() -> String:
	for _attempt in range(8):
		var candidate := "s-%s" % Crypto.new().generate_random_bytes(24).hex_encode()
		if not _issued_sessions.has(candidate):
			return candidate
	return ""


static func _city_one_for_kingdom(kingdom: int) -> int:
	match kingdom:
		1:
			return 1
		2:
			return 21
		3:
			return 41
		_:
			return 1


static func _success(value: Variant = null) -> Dictionary:
	return {"ok": true, "code": "OK", "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
