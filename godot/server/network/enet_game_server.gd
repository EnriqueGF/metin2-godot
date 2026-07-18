extends RefCounted

const GameplayProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const SessionService = preload("res://server/session/session_service.gd")

const DEFAULT_PORT := 13_000
const MAX_CLIENTS := 64
const MAX_PACKETS_PER_PUMP := 256
const MAX_CATCH_UP_TICKS := 5
const SNAPSHOT_INTERVAL_TICKS := 2

var world: RefCounted
var session_service: RefCounted
var peer: ENetMultiplayerPeer

var running := false
var received_packets := 0
var rejected_packets := 0
var sent_packets := 0
var dropped_ticks := 0
var disconnect_persistence_failures := 0

var _tick_accumulator := 0.0


func _init(
	world_value: RefCounted,
	account_repository: RefCounted,
	character_repository: RefCounted
) -> void:
	world = world_value
	session_service = SessionService.new(account_repository, character_repository, world)


func start(port: int = DEFAULT_PORT, bind_address: String = "127.0.0.1") -> int:
	if running or port < 1 or port > 65_535:
		return ERR_ALREADY_IN_USE if running else ERR_INVALID_PARAMETER
	peer = ENetMultiplayerPeer.new()
	peer.set_bind_ip(bind_address)
	var create_error := peer.create_server(port, MAX_CLIENTS, 1)
	if create_error != OK:
		peer = null
		return create_error
	peer.peer_connected.connect(_on_peer_connected)
	peer.peer_disconnected.connect(_on_peer_disconnected)
	peer.transfer_mode = MultiplayerPeer.TRANSFER_MODE_RELIABLE
	peer.transfer_channel = 0
	running = true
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
			_send_packet(source_peer_id, SessionProtocolV1.make_command_error(0, decoding.code))
			continue
		var responses: Array = session_service.handle_packet(source_peer_id, decoding.value)
		for response in responses:
			_send_packet(source_peer_id, response)

	_tick_accumulator += maxf(delta_seconds, 0.0)
	var ticks_this_pump := 0
	while (
		_tick_accumulator >= AuthoritativeWorld.FIXED_DELTA_SECONDS
		and ticks_this_pump < MAX_CATCH_UP_TICKS
	):
		_tick_accumulator -= AuthoritativeWorld.FIXED_DELTA_SECONDS
		world.tick_once()
		ticks_this_pump += 1
		if world.tick % SNAPSHOT_INTERVAL_TICKS == 0:
			_broadcast_snapshot()
	if _tick_accumulator >= AuthoritativeWorld.FIXED_DELTA_SECONDS:
		var discarded := floori(_tick_accumulator / AuthoritativeWorld.FIXED_DELTA_SECONDS)
		dropped_ticks += discarded
		_tick_accumulator = fmod(_tick_accumulator, AuthoritativeWorld.FIXED_DELTA_SECONDS)


func stop() -> Dictionary:
	if not running:
		return {"ok": true, "code": "OK"}
	var failures: Array[Dictionary] = []
	for peer_id in session_service.connected_peer_ids():
		var result: Dictionary = session_service.disconnect_peer(peer_id)
		if not result.ok:
			disconnect_persistence_failures += 1
			failures.append({"peer_id": peer_id, "code": result.code})
	if peer != null:
		peer.close()
	peer = null
	running = false
	if not failures.is_empty():
		return {"ok": false, "code": "DISCONNECT_PERSISTENCE_FAILURES", "failures": failures}
	return {"ok": true, "code": "OK"}


func _broadcast_snapshot() -> void:
	var snapshot_result: Dictionary = world.build_snapshot()
	if not snapshot_result.ok:
		rejected_packets += 1
		return
	for peer_id in session_service.selected_peer_ids():
		_send_packet(peer_id, snapshot_result.value)


func _send_packet(target_peer_id: int, packet: Dictionary) -> void:
	if peer == null or target_peer_id < 2:
		return
	var encoding := SessionProtocolV1.encode_server_packet(packet)
	if not encoding.ok:
		rejected_packets += 1
		return
	peer.set_target_peer(target_peer_id)
	if peer.put_packet(encoding.value) == OK:
		sent_packets += 1
	else:
		rejected_packets += 1


func _on_peer_connected(peer_id: int) -> void:
	var result: Dictionary = session_service.connect_peer(peer_id)
	if not result.ok:
		peer.disconnect_peer(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	var result: Dictionary = session_service.disconnect_peer(peer_id)
	if not result.ok:
		disconnect_persistence_failures += 1
		push_error("ENet peer %d disconnect persistence failed: %s" % [peer_id, result.code])
