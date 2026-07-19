extends RefCounted

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const PlayerState = preload("res://shared/domain/player_state.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")

const MAX_CONNECTED_PEERS := 128
const MAX_CREATE_LEDGER_ENTRIES := 64

var account_repository
var character_repository
var world
var coordinator_mode := false

var _peers: Dictionary = {}
var _issued_sessions: Dictionary = {}
var _outbound_events: Array[Dictionary] = []


func _init(account_repository_value, dependency_value, legacy_world_value = null) -> void:
	account_repository = account_repository_value
	if legacy_world_value == null:
		character_repository = null
		world = dependency_value
	else:
		character_repository = dependency_value
		world = legacy_world_value
	coordinator_mode = world != null and world.has_method("submit_gameplay")


func connect_peer(peer_id: int) -> Dictionary:
	if peer_id < 1:
		return _failure("INVALID_PEER")
	if _peers.has(peer_id):
		return _success()
	if _peers.size() >= MAX_CONNECTED_PEERS:
		return _failure("SESSION_CAPACITY_REACHED")
	_peers[peer_id] = _new_peer_record()
	return _success()


func disconnect_peer(peer_id: int) -> Dictionary:
	if not _peers.has(peer_id):
		return _success()
	var state: Dictionary = _peers[peer_id]
	var leave_result := _leave_if_still_authoritative(state)
	if not state.session_id.is_empty():
		_issued_sessions.erase(state.session_id)
	_peers.erase(peer_id)
	return leave_result if not leave_result.ok else _success()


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
		SessionProtocolV1.CHAT_SEND:
			var chat_error := _handle_chat(peer_id, packet)
			return [] if chat_error.is_empty() else [
				SessionProtocolV1.make_command_error(packet.request_id, chat_error),
			]
		MovementProtocolV1.MOVE_INTENT:
			var movement_error := _handle_move(peer_id, packet)
			return [] if movement_error.is_empty() else [SessionProtocolV1.make_command_error(0, movement_error)]
		_:
			if GameplayProtocolV1.FIELDS_BY_TYPE.has(packet.type):
				return [_handle_gameplay(peer_id, packet)]
			return [SessionProtocolV1.make_command_error(0, "UNSUPPORTED_TYPE")]


func drain_outbound_events() -> Array[Dictionary]:
	var events := _outbound_events
	_outbound_events = []
	return events


func selected_peer_records() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for peer_id in _peers:
		var state: Dictionary = _peers[peer_id]
		if not _is_active_selection(state):
			continue
		var player = world.player_for_session(state.session_id)
		records.append({
			"peer_id": int(peer_id),
			"character_id": int(state.selected_character_id),
			"map_id": int(player.map_id),
		})
	records.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.peer_id < b.peer_id)
	return records


func selected_peer_ids() -> Array[int]:
	var result: Array[int] = []
	for record in selected_peer_records():
		result.append(record.peer_id)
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
	if not _peers.has(peer_id) or not _is_active_selection(_peers[peer_id]):
		return 0
	return int(_peers[peer_id].selected_character_id)


func _handle_login(peer_id: int, packet: Dictionary) -> Dictionary:
	var authentication: Dictionary = account_repository.authenticate(packet.username, packet.password)
	if not authentication.ok:
		return SessionProtocolV1.make_login_response(packet.request_id, false, "INVALID_CREDENTIALS")
	var state: Dictionary = _peers[peer_id]
	var leave_result := _leave_if_still_authoritative(state)
	if not leave_result.ok:
		return SessionProtocolV1.make_login_response(packet.request_id, false, "CHARACTER_SAVE_FAILED")
	if not state.session_id.is_empty():
		_issued_sessions.erase(state.session_id)
	var session_id := _new_session_id()
	if session_id.is_empty():
		return SessionProtocolV1.make_login_response(packet.request_id, false, "SESSION_ID_EXHAUSTED")
	state.account_id = int(authentication.account_id)
	state.session_id = session_id
	state.selected_character_id = 0
	state.selected_summary = {}
	state.create_ledger = {}
	state.create_ledger_order = []
	_issued_sessions[session_id] = peer_id
	return SessionProtocolV1.make_login_response(packet.request_id, true, "OK", session_id, state.account_id)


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
	var replay := _create_replay_result(peer_id, packet)
	if replay.handled:
		return replay.response
	var create_result: Dictionary = account_repository.create_character(
		authorization.account_id, packet.display_name, packet.archetype, packet.kingdom
	)
	var response: Dictionary
	if not create_result.ok:
		response = SessionProtocolV1.make_create_response(packet.request_id, false, create_result.code)
		_remember_create_result(peer_id, packet, response)
		return response

	var character: Dictionary = create_result.character
	var persistence_result: Dictionary
	if coordinator_mode:
		persistence_result = world.create_character(character)
	else:
		persistence_result = _create_legacy_character(character)
	if not persistence_result.ok:
		var rollback: Dictionary = account_repository.delete_character(
			authorization.account_id, character.character_id
		)
		var code: String = str(persistence_result.code) if rollback.ok else "CHARACTER_ROLLBACK_FAILED"
		response = SessionProtocolV1.make_create_response(packet.request_id, false, code)
	else:
		response = SessionProtocolV1.make_create_response(packet.request_id, true, "OK", character)
	_remember_create_result(peer_id, packet, response)
	return response


func _handle_select(peer_id: int, packet: Dictionary) -> Dictionary:
	var authorization := _authorize(peer_id, packet.session_id)
	if not authorization.ok:
		return SessionProtocolV1.make_select_response(packet.request_id, false, authorization.code)
	var summary_result := _character_summary(authorization.account_id, packet.character_id)
	if not summary_result.ok:
		return SessionProtocolV1.make_select_response(packet.request_id, false, summary_result.code)
	var summary: Dictionary = summary_result.value
	var peer_state: Dictionary = _peers[peer_id]
	if (
		int(peer_state.selected_character_id) > 0
		and int(peer_state.selected_character_id) != int(packet.character_id)
	):
		var leave_result := _leave_if_still_authoritative(peer_state)
		if not leave_result.ok:
			return SessionProtocolV1.make_select_response(packet.request_id, false, "CHARACTER_SAVE_FAILED")
	var join_result: Dictionary = (
		world.join_player(packet.session_id, summary)
		if coordinator_mode
		else world.join_player(packet.session_id, packet.character_id)
	)
	if not join_result.ok:
		return SessionProtocolV1.make_select_response(packet.request_id, false, join_result.code)
	var selection: Dictionary = join_result.value.duplicate(true)
	if not coordinator_mode:
		selection = _legacy_selection(join_result.value, summary)
	peer_state.selected_character_id = int(packet.character_id)
	peer_state.selected_summary = summary.duplicate(true)
	# Revocation happens synchronously after coordinator rebind. The displaced
	# peer cannot mutate, chat or receive another snapshot.
	for other_peer_id in _peers:
		if int(other_peer_id) == peer_id:
			continue
		var other: Dictionary = _peers[other_peer_id]
		if int(other.selected_character_id) == int(packet.character_id):
			other.selected_character_id = 0
			other.selected_summary = {}
	return SessionProtocolV1.make_select_response(packet.request_id, true, "OK", selection)


func _handle_move(peer_id: int, packet: Dictionary) -> String:
	if not _peers.has(peer_id):
		return "PEER_NOT_CONNECTED"
	var state: Dictionary = _peers[peer_id]
	if int(state.account_id) < 1 or state.session_id != packet.session_id:
		return "SESSION_PEER_MISMATCH"
	if not _is_active_selection(state) or int(state.selected_character_id) != int(packet.character_id):
		return "CHARACTER_PEER_MISMATCH"
	var result: Dictionary = world.submit_move(packet)
	return "" if result.ok else result.code


func _handle_gameplay(peer_id: int, packet: Dictionary) -> Dictionary:
	var code := "OK"
	var ok := false
	if not _peers.has(peer_id):
		code = "PEER_NOT_CONNECTED"
	else:
		var state: Dictionary = _peers[peer_id]
		if not _is_active_selection(state) or int(state.selected_character_id) != int(packet.character_id):
			code = "CHARACTER_PEER_MISMATCH"
		elif not coordinator_mode:
			code = "GAMEPLAY_UNAVAILABLE"
		else:
			var result: Dictionary = world.submit_gameplay(packet)
			ok = result.ok
			code = result.code
	return GameplayProtocolV1.make_command_response(
		packet.request_id, packet.type, packet.character_id, packet.sequence,
		_wire_tick(), ok, code
	)


func _handle_chat(peer_id: int, packet: Dictionary) -> String:
	if not _peers.has(peer_id):
		return "PEER_NOT_CONNECTED"
	var state: Dictionary = _peers[peer_id]
	if int(state.account_id) < 1 or state.session_id != packet.session_id:
		return "SESSION_PEER_MISMATCH"
	if not _is_active_selection(state):
		return "CHARACTER_NOT_SELECTED"
	var player = world.player_for_session(state.session_id)
	if player == null or state.selected_summary.is_empty():
		return "CHARACTER_NOT_SELECTED"
	var map_id := int(player.map_id)
	var event := SessionProtocolV1.make_chat_event(
		packet.request_id,
		int(state.selected_character_id),
		String(state.selected_summary.display_name),
		map_id,
		packet.message
	)
	var recipients: Array[int] = []
	for record in selected_peer_records():
		if int(record.map_id) == map_id:
			recipients.append(int(record.peer_id))
	if not recipients.is_empty():
		_outbound_events.append({"peer_ids": recipients, "packet": event})
	return ""


func _authorize(peer_id: int, session_id: String) -> Dictionary:
	if not _peers.has(peer_id):
		return _failure("PEER_NOT_CONNECTED")
	var state: Dictionary = _peers[peer_id]
	if int(state.account_id) < 1 or state.session_id != session_id:
		return _failure("SESSION_PEER_MISMATCH")
	return {"ok": true, "code": "OK", "account_id": int(state.account_id)}


func _leave_if_still_authoritative(state: Dictionary) -> Dictionary:
	if int(state.selected_character_id) < 1 or state.session_id.is_empty():
		_clear_selection(state)
		return _success()
	if world.player_for_session(state.session_id) == null:
		_clear_selection(state)
		return _success()
	var leave_result: Dictionary = world.leave_player(state.session_id)
	_clear_selection(state)
	return leave_result


func _is_active_selection(state: Dictionary) -> bool:
	if int(state.selected_character_id) < 1 or state.session_id.is_empty():
		return false
	var player = world.player_for_session(state.session_id)
	return player != null and int(player.character_id) == int(state.selected_character_id)


func _character_summary(account_id: int, character_id: int) -> Dictionary:
	var roster: Dictionary = account_repository.list_characters(account_id)
	if not roster.ok:
		return _failure(roster.code)
	for summary in roster.characters:
		if int(summary.character_id) == character_id:
			return _success(summary.duplicate(true))
	return _failure("CHARACTER_NOT_OWNED")


func _create_legacy_character(character: Dictionary) -> Dictionary:
	if character_repository == null:
		return _failure("CHARACTER_PERSISTENCE_FAILED")
	var player = PlayerState.create_default(character.character_id)
	player.display_name = character.display_name
	player.map_id = _city_one_for_kingdom(character.kingdom)
	player.position = CityMapRules.default_spawn(player.map_id)
	var result: Dictionary = character_repository.save_character(player)
	return _success() if result.ok else _failure("CHARACTER_PERSISTENCE_FAILED")


func _legacy_selection(join_value: Dictionary, summary: Dictionary) -> Dictionary:
	var player = world.player_for_character(summary.character_id)
	# El archetype del roster ES el class_id: la clase creada se conserva al entrar.
	var gameplay = GameplayCharacterState.create_character(
		int(summary.character_id), int(summary.kingdom), str(summary.archetype)
	)
	gameplay.map_id = player.map_id
	gameplay.position = player.position
	return {
		"entity_id": join_value.entity_id,
		"character_id": summary.character_id,
		"map_id": player.map_id,
		"position_x": player.position.x,
		"position_y": player.position.y,
		"next_input_sequence": join_value.next_input_sequence,
		"next_gameplay_sequence": 1,
		"reconnected": join_value.reconnected,
		"gameplay_state": gameplay.to_client_dict(),
	}


func _create_replay_result(peer_id: int, packet: Dictionary) -> Dictionary:
	var state: Dictionary = _peers[peer_id]
	var request_id := int(packet.request_id)
	if not state.create_ledger.has(request_id):
		return {"handled": false, "response": {}}
	var entry: Dictionary = state.create_ledger[request_id]
	if entry.fingerprint != _create_fingerprint(packet):
		return {
			"handled": true,
			"response": SessionProtocolV1.make_create_response(
				request_id, false, "REQUEST_ID_CONFLICT"
			),
		}
	return {"handled": true, "response": entry.response.duplicate(true)}


func _remember_create_result(peer_id: int, packet: Dictionary, response: Dictionary) -> void:
	var state: Dictionary = _peers[peer_id]
	var request_id := int(packet.request_id)
	state.create_ledger[request_id] = {
		"fingerprint": _create_fingerprint(packet),
		"response": response.duplicate(true),
	}
	state.create_ledger_order.append(request_id)
	if state.create_ledger_order.size() > MAX_CREATE_LEDGER_ENTRIES:
		var expired_request_id: int = state.create_ledger_order.pop_front()
		state.create_ledger.erase(expired_request_id)


static func _create_fingerprint(packet: Dictionary) -> String:
	return JSON.stringify([packet.display_name, packet.archetype, int(packet.kingdom)], "", false)


func _wire_tick() -> int:
	return clampi(int(world.get("tick")), 0, GameplayProtocolV1.MAX_INTEGER)


func _new_session_id() -> String:
	for _attempt in range(8):
		var candidate := "s-%s" % Crypto.new().generate_random_bytes(24).hex_encode()
		if not _issued_sessions.has(candidate):
			return candidate
	return ""


static func _new_peer_record() -> Dictionary:
	return {
		"account_id": 0,
		"session_id": "",
		"selected_character_id": 0,
		"selected_summary": {},
		"create_ledger": {},
		"create_ledger_order": [],
	}


static func _clear_selection(state: Dictionary) -> void:
	state.selected_character_id = 0
	state.selected_summary = {}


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
