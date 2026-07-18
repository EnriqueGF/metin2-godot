extends RefCounted

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const SessionService = preload("res://server/session/session_service.gd")

const DEFAULT_PORT := 13_000
const MAX_CLIENTS := 64
const CHANNEL_COUNT := 2
const RELIABLE_CHANNEL := 0
const SNAPSHOT_CHANNEL := 1
const MAX_PACKETS_PER_PUMP := 256
const MAX_CATCH_UP_TICKS := 5
const SNAPSHOT_INTERVAL_TICKS := 2
const AUTOSAVE_INTERVAL_SECONDS := 30.0
const AUTOSAVE_RETRY_SECONDS := 5.0

var world: RefCounted
var session_service: RefCounted
var peer: ENetMultiplayerPeer

var running := false
var received_packets := 0
var rejected_packets := 0
var sent_packets := 0
var dropped_ticks := 0
var disconnect_persistence_failures := 0
var autosave_attempts := 0
var autosave_successes := 0
var autosave_failures := 0
var last_autosave_code := "NOT_RUN"

var _tick_accumulator := 0.0
var _autosave_accumulator_seconds := 0.0
var _autosave_due_seconds := AUTOSAVE_INTERVAL_SECONDS
var _gameplay_snapshot_sequences: Dictionary = {}


## The two-argument form is the production coordinator composition. The third
## argument only preserves the pre-coordinator foundation harness.
func _init(
	world_value: RefCounted,
	account_repository: RefCounted,
	legacy_character_repository: RefCounted = null
) -> void:
	world = world_value
	session_service = (
		SessionService.new(account_repository, world)
		if legacy_character_repository == null
		else SessionService.new(account_repository, legacy_character_repository, world)
	)


func start(port: int = DEFAULT_PORT, bind_address: String = "127.0.0.1") -> int:
	if running or port < 1 or port > 65_535:
		return ERR_ALREADY_IN_USE if running else ERR_INVALID_PARAMETER
	peer = ENetMultiplayerPeer.new()
	peer.set_bind_ip(bind_address)
	var create_error := peer.create_server(port, MAX_CLIENTS, CHANNEL_COUNT)
	if create_error != OK:
		peer = null
		return create_error
	peer.peer_connected.connect(_on_peer_connected)
	peer.peer_disconnected.connect(_on_peer_disconnected)
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	peer.transfer_channel = RELIABLE_CHANNEL
	running = true
	_tick_accumulator = 0.0
	_autosave_accumulator_seconds = 0.0
	_autosave_due_seconds = AUTOSAVE_INTERVAL_SECONDS
	return OK


func pump(delta_seconds: float) -> void:
	if not running or peer == null:
		return
	peer.poll()
	var processed := 0
	while peer.get_available_packet_count() > 0 and processed < MAX_PACKETS_PER_PUMP:
		var source_peer_id := peer.get_packet_peer()
		var payload := peer.get_packet()
		processed += 1
		received_packets += 1
		var decoding := SessionProtocolV1.decode_client_packet(payload)
		if not decoding.ok:
			rejected_packets += 1
			_send_packet(
				source_peer_id,
				SessionProtocolV1.make_command_error(0, decoding.code),
				MultiplayerPeer.TRANSFER_MODE_RELIABLE,
				RELIABLE_CHANNEL
			)
			continue
		var responses: Array = session_service.handle_packet(source_peer_id, decoding.value)
		for response in responses:
			_send_packet(
				source_peer_id,
				response,
				MultiplayerPeer.TRANSFER_MODE_RELIABLE,
				RELIABLE_CHANNEL
			)
		_drain_outbound_events()

	var bounded_delta := maxf(delta_seconds, 0.0)
	_tick_accumulator += bounded_delta
	var ticks_this_pump := 0
	while (
		_tick_accumulator >= AuthoritativeWorld.FIXED_DELTA_SECONDS
		and ticks_this_pump < MAX_CATCH_UP_TICKS
	):
		_tick_accumulator -= AuthoritativeWorld.FIXED_DELTA_SECONDS
		world.tick_once()
		ticks_this_pump += 1
		if _wire_tick() % SNAPSHOT_INTERVAL_TICKS == 0:
			_send_peer_scoped_snapshots()
	if _tick_accumulator >= AuthoritativeWorld.FIXED_DELTA_SECONDS:
		var discarded := floori(_tick_accumulator / AuthoritativeWorld.FIXED_DELTA_SECONDS)
		dropped_ticks += discarded
		_tick_accumulator = fmod(_tick_accumulator, AuthoritativeWorld.FIXED_DELTA_SECONDS)

	_autosave_accumulator_seconds += bounded_delta
	if _autosave_accumulator_seconds >= _autosave_due_seconds:
		_autosave_accumulator_seconds = 0.0
		_attempt_autosave()


func stop() -> Dictionary:
	if not running:
		return {"ok": true, "code": "OK"}
	var failures: Array[Dictionary] = []
	for peer_id in session_service.connected_peer_ids():
		var result: Dictionary = session_service.disconnect_peer(peer_id)
		if not result.ok:
			disconnect_persistence_failures += 1
			failures.append({"peer_id": peer_id, "code": result.code})
	var final_save := _save_all()
	if not final_save.ok:
		failures.append({"peer_id": 0, "code": final_save.code})
	if peer != null:
		peer.close()
	peer = null
	running = false
	_gameplay_snapshot_sequences.clear()
	if not failures.is_empty():
		return {"ok": false, "code": "DISCONNECT_PERSISTENCE_FAILURES", "failures": failures}
	return {"ok": true, "code": "OK"}


func autosave_metrics() -> Dictionary:
	return {
		"attempts": autosave_attempts,
		"successes": autosave_successes,
		"failures": autosave_failures,
		"last_code": last_autosave_code,
		"retrying": _autosave_due_seconds == AUTOSAVE_RETRY_SECONDS,
	}


func _send_peer_scoped_snapshots() -> void:
	for record in session_service.selected_peer_records():
		var peer_id := int(record.peer_id)
		var character_id := int(record.character_id)
		var movement_result: Dictionary = (
			world.build_movement_snapshot_for(character_id)
			if session_service.coordinator_mode
			else world.build_snapshot_for_character(character_id)
		)
		if movement_result.ok:
			_send_packet(
				peer_id,
				movement_result.value,
				MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED,
				SNAPSHOT_CHANNEL
			)
		else:
			rejected_packets += 1
		if not session_service.coordinator_mode:
			continue
		var view_result: Dictionary = world.build_gameplay_view_for(character_id)
		if not view_result.ok:
			rejected_packets += 1
			continue
		var view: Dictionary = view_result.value.duplicate(true)
		view.tick = clampi(int(view.get("tick", 0)), 0, GameplayProtocolV1.MAX_INTEGER)
		var gameplay_packet := GameplayProtocolV1.make_gameplay_snapshot(
			_next_gameplay_snapshot_sequence(peer_id), character_id, view
		)
		_send_packet(
			peer_id,
			gameplay_packet,
			MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED,
			SNAPSHOT_CHANNEL
		)


func _drain_outbound_events() -> void:
	for event in session_service.drain_outbound_events():
		for target_peer_id in event.peer_ids:
			_send_packet(
				int(target_peer_id),
				event.packet,
				MultiplayerPeer.TRANSFER_MODE_RELIABLE,
				RELIABLE_CHANNEL
			)


func _send_packet(
	target_peer_id: int,
	packet: Dictionary,
	transfer_mode: int,
	channel: int
) -> void:
	if peer == null or target_peer_id < 2:
		return
	var encoding := SessionProtocolV1.encode_server_packet(packet)
	if not encoding.ok:
		rejected_packets += 1
		return
	peer.transfer_mode = transfer_mode
	peer.transfer_channel = channel
	peer.set_target_peer(target_peer_id)
	var wire := SessionProtocolV1.compress_wire_payload(encoding.value)
	if peer.put_packet(wire) == OK:
		sent_packets += 1
	else:
		rejected_packets += 1


func _attempt_autosave() -> Dictionary:
	autosave_attempts += 1
	var result := _save_all()
	last_autosave_code = str(result.code)
	if result.ok:
		autosave_successes += 1
		_autosave_due_seconds = AUTOSAVE_INTERVAL_SECONDS
	else:
		autosave_failures += 1
		_autosave_due_seconds = AUTOSAVE_RETRY_SECONDS
	return result


func _save_all() -> Dictionary:
	if world == null or not world.has_method("save_all"):
		return {"ok": false, "code": "PERSISTENCE_UNAVAILABLE"}
	return world.save_all()


func _next_gameplay_snapshot_sequence(peer_id: int) -> int:
	var previous := int(_gameplay_snapshot_sequences.get(peer_id, 0))
	var next := 1 if previous >= GameplayProtocolV1.MAX_INTEGER else previous + 1
	_gameplay_snapshot_sequences[peer_id] = next
	return next


func _wire_tick() -> int:
	return clampi(int(world.get("tick")), 0, GameplayProtocolV1.MAX_INTEGER)


func _on_peer_connected(peer_id: int) -> void:
	var result: Dictionary = session_service.connect_peer(peer_id)
	if not result.ok:
		peer.disconnect_peer(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	_gameplay_snapshot_sequences.erase(peer_id)
	var result: Dictionary = session_service.disconnect_peer(peer_id)
	if not result.ok:
		disconnect_persistence_failures += 1
		push_error("ENet peer %d disconnect persistence failed: %s" % [peer_id, result.code])
