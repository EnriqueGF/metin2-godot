extends SceneTree

const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const PlayerState = preload("res://shared/domain/player_state.gd")
const JsonFileCharacterRepository = preload("res://server/persistence/json_file_character_repository.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const ServerRuntime = preload("res://server/server_runtime.gd")

var _checks := 0
var _failures: Array[String] = []
var _test_directory := ""
var _runtime_snapshots: Array[Dictionary] = []


func _init() -> void:
	_test_directory = "/tmp/metin2-godot-server-tests-%d" % OS.get_process_id()
	var exit_code := _run_all()
	_cleanup_directory(_test_directory)
	if exit_code == 0:
		print("METIN2_SERVER_TESTS_OK checks=%d" % _checks)
	else:
		for failure in _failures:
			push_error("SERVER_TEST_FAILURE: %s" % failure)
		print("METIN2_SERVER_TESTS_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(exit_code)


func _run_all() -> int:
	_cleanup_directory(_test_directory)
	_check_equal(DirAccess.make_dir_recursive_absolute(_test_directory), OK, "create isolated persistence directory")
	_test_protocol_limits()
	_test_fixed_tick_driver()
	_test_authoritative_movement_and_sequences()
	_test_blocked_persisted_position_recovers_to_town()
	return 0 if _failures.is_empty() else 1


func _test_protocol_limits() -> void:
	var command := ProtocolV1.make_move_intent("session-A_1", 101, 1, 1000, -250)
	var validation := ProtocolV1.validate_move_intent(command)
	_check(validation.ok, "valid move intent is accepted")
	_check_equal(validation.value.axis_x, 1000, "valid intent preserves quantized axis")

	var encoded := ProtocolV1.encode_packet(command, ProtocolV1.MAX_CLIENT_PACKET_BYTES)
	_check(encoded.ok, "valid move intent fits wire byte limit")
	var decoded := ProtocolV1.decode_client_packet(encoded.value)
	_check(decoded.ok, "encoded move intent decodes through trust boundary")
	_check_equal(decoded.value.sequence, 1, "JSON integral sequence is normalized")

	var with_extra_field := command.duplicate(true)
	with_extra_field["client_position"] = [1, 2]
	_check_equal(
		ProtocolV1.validate_move_intent(with_extra_field).code,
		ProtocolV1.CODE_INVALID_FIELDS,
		"unknown move fields are rejected"
	)
	var invalid_axis := ProtocolV1.make_move_intent("session-A_1", 101, 2, 1001, 0)
	_check_equal(
		ProtocolV1.validate_move_intent(invalid_axis).code,
		ProtocolV1.CODE_INVALID_AXIS,
		"axis outside quantized range is rejected"
	)
	var oversized := PackedByteArray()
	oversized.resize(ProtocolV1.MAX_CLIENT_PACKET_BYTES + 1)
	oversized.fill(32)
	_check_equal(
		ProtocolV1.decode_client_packet(oversized).code,
		ProtocolV1.CODE_PACKET_TOO_LARGE,
		"oversized client packet is rejected before parsing"
	)
	_check(
		not ProtocolV1.is_valid_session_id("session with spaces"),
		"session identifiers use an ASCII allowlist"
	)


func _test_fixed_tick_driver() -> void:
	var repository := JsonFileCharacterRepository.new(_test_directory)
	var runtime := ServerRuntime.new()
	runtime.repository = repository
	runtime.world = AuthoritativeWorld.new(repository)
	runtime._running = true
	runtime._stopped = false
	_runtime_snapshots.clear()
	runtime.snapshot_ready.connect(_on_runtime_snapshot)

	runtime._physics_process(AuthoritativeWorld.FIXED_DELTA_SECONDS - 0.001)
	_check_equal(runtime.world.tick, 0, "runtime waits for a complete fixed interval")
	runtime._physics_process(0.001)
	_check_equal(runtime.world.tick, 1, "runtime advances exactly one complete fixed interval")
	runtime._physics_process(AuthoritativeWorld.FIXED_DELTA_SECONDS)
	_check_equal(runtime.world.tick, 2, "runtime advances second fixed tick deterministically")
	_check_equal(_runtime_snapshots.size(), 1, "runtime publishes snapshot at configured cadence")
	_check(ProtocolV1.validate_snapshot(_runtime_snapshots[0]).ok, "runtime signal carries validated snapshot")
	_check(runtime.world.join_player("session-autosave", 303).ok, "autosave fixture joins runtime world")
	runtime._autosave_accumulator_seconds = ServerRuntime.AUTOSAVE_INTERVAL_SECONDS
	runtime._physics_process(0.0)
	_check(
		FileAccess.file_exists(repository.character_file_path(303)),
		"runtime autosaves connected characters at bounded cadence"
	)
	_check_equal(runtime.stop(), OK, "runtime shuts down cleanly")
	runtime.free()


func _test_authoritative_movement_and_sequences() -> void:
	var repository := JsonFileCharacterRepository.new(_test_directory)
	_check_equal(repository.initialize(), OK, "file repository initializes")
	var world := AuthoritativeWorld.new(repository)

	var join := world.join_player("session-a", 101)
	_check(join.ok, "player joins authoritative world")
	_check_equal(join.value.next_input_sequence, 1, "join declares the first accepted input sequence")
	_check_equal(world.player_count(), 1, "join creates one player")
	var state = world.player_for_character(101)
	var spawn := CityMapRules.default_spawn(1)
	_check_equal(state.position, spawn, "new character starts at canonical map center")

	var move := ProtocolV1.make_move_intent("session-a", 101, 1, 1000, 0)
	_check(world.submit_move(move).ok, "valid movement command is accepted")
	world.tick_once()
	_check_equal(
		state.position,
		spawn + Vector2i(AuthoritativeWorld.MOVE_UNITS_PER_TICK, 0),
		"fixed authoritative tick integrates expected source units"
	)

	var stop := ProtocolV1.make_move_intent("session-a", 101, 2, 0, 0)
	_check(world.submit_move(stop).ok, "zero axis command stops movement")
	var stopped_position: Vector2i = state.position
	world.tick_once()
	_check_equal(state.position, stopped_position, "stopped player does not drift")

	var invalid_axis := ProtocolV1.make_move_intent("session-a", 101, 3, 1001, 0)
	_check_equal(world.submit_move(invalid_axis).code, ProtocolV1.CODE_INVALID_AXIS, "invalid movement is rejected")
	world.tick_once()
	_check_equal(state.position, stopped_position, "invalid movement cannot change authoritative position")
	_check_equal(state.last_input_sequence, 2, "invalid movement does not consume sequence")

	var accepted_sequence_three := ProtocolV1.make_move_intent("session-a", 101, 3, 1000, 0)
	_check(world.submit_move(accepted_sequence_three).ok, "sequence remains usable after rejected packet")
	var duplicate_with_opposite_axis := ProtocolV1.make_move_intent("session-a", 101, 3, -1000, 0)
	_check_equal(
		world.submit_move(duplicate_with_opposite_axis).code,
		"DUPLICATE_SEQUENCE",
		"duplicate movement sequence is rejected"
	)
	world.tick_once()
	_check_equal(
		state.position,
		stopped_position + Vector2i(AuthoritativeWorld.MOVE_UNITS_PER_TICK, 0),
		"duplicate packet cannot replace the accepted intent"
	)
	_check_equal(
		world.submit_move(ProtocolV1.make_move_intent("session-a", 101, 2, -1000, 0)).code,
		"STALE_SEQUENCE",
		"stale movement sequence is rejected"
	)
	_check_equal(
		world.submit_move(
			ProtocolV1.make_move_intent(
				"session-a",
				101,
				3 + ProtocolV1.MAX_SEQUENCE_ADVANCE + 1,
				1000,
				0
			)
		).code,
		"SEQUENCE_GAP_TOO_LARGE",
		"sequence jump is bounded"
	)
	var position_before_block: Vector2i = state.position
	_check(
		world.submit_move(ProtocolV1.make_move_intent("session-a", 101, 4, 0, 0)).ok,
		"sequence four stops before collision-policy test"
	)
	world.tick_once()
	world.set_position_validator(Callable(self, "_reject_all_positions"))
	_check(
		world.submit_move(ProtocolV1.make_move_intent("session-a", 101, 5, 1000, 0)).ok,
		"well-formed intent reaches movement policy"
	)
	world.tick_once()
	_check_equal(state.position, position_before_block, "position policy blocks authoritative movement")
	world.set_position_validator(Callable())

	var snapshot_result := world.build_snapshot()
	_check(snapshot_result.ok, "world builds a protocol-valid snapshot")
	_check(ProtocolV1.validate_snapshot(snapshot_result.value).ok, "snapshot passes shared validator")
	_check_equal(snapshot_result.value.players.size(), 1, "snapshot contains one authoritative player")
	_check_equal(snapshot_result.value.players[0].ack_sequence, 5, "snapshot acknowledges last accepted input")

	var persisted_position: Vector2i = state.position
	var leave := world.leave_player("session-a")
	_check(leave.ok, "disconnect persists before removing player")
	_check_equal(world.player_count(), 0, "disconnect removes live player")
	_check(FileAccess.file_exists(repository.character_file_path(101)), "character record exists after disconnect")

	var load_result := repository.load_character(101)
	_check(load_result.ok and load_result.found, "atomic record reloads")
	_check_equal(load_result.state.position, persisted_position, "position survives persistence round trip")

	var reloaded_world := AuthoritativeWorld.new(JsonFileCharacterRepository.new(_test_directory))
	var reconnect := reloaded_world.join_player("session-b", 101)
	_check(reconnect.ok, "character reconnects from repository")
	_check_equal(reloaded_world.player_for_character(101).position, persisted_position, "reconnect restores position")
	var original_entity_id: int = reconnect.value.entity_id
	var raced_reconnect := reloaded_world.join_player("session-c", 101)
	_check(raced_reconnect.ok and raced_reconnect.value.reconnected, "new authorized session rebinds online character")
	_check_equal(raced_reconnect.value.next_input_sequence, 1, "new session explicitly resets its sequence space")
	_check_equal(raced_reconnect.value.entity_id, original_entity_id, "reconnect reuses entity instead of cloning")
	_check_equal(reloaded_world.player_count(), 1, "reconnect race leaves exactly one live player")
	_check_equal(
		reloaded_world.submit_move(ProtocolV1.make_move_intent("session-b", 101, 1, 1000, 0)).code,
		"SESSION_NOT_JOINED",
		"replaced session loses authority"
	)
	_check(
		reloaded_world.submit_move(ProtocolV1.make_move_intent("session-c", 101, 1, 0, 1000)).ok,
		"replacement session starts a fresh bounded sequence space"
	)
	_check(reloaded_world.leave_player("session-c").ok, "reconnected character persists on final leave")
	_check_equal(reloaded_world.player_count(), 0, "final leave has no ghost player")


func _test_blocked_persisted_position_recovers_to_town() -> void:
	var repository := JsonFileCharacterRepository.new(_test_directory)
	var state = PlayerState.create_default(202)
	state.position = CityMapRules.bounds_for(1).position
	_check(repository.save_character(state).ok, "blocked-position fixture persists inside map bounds")
	var world := AuthoritativeWorld.new(repository)
	world.set_position_validator(Callable(self, "_accept_only_canonical_spawn"))
	var join := world.join_player("session-recovery", 202)
	_check(join.ok, "blocked persisted position can still join")
	_check(join.value.position_recovered, "join reports collision-based position recovery")
	_check_equal(
		world.player_for_character(202).position,
		CityMapRules.default_spawn(1),
		"blocked persisted position recovers to canonical Town spawn"
	)
	_check(world.leave_player("session-recovery").ok, "recovered position is persisted")


func _reject_all_positions(_map_id: int, _position: Vector2i) -> bool:
	return false


func _accept_only_canonical_spawn(map_id: int, position: Vector2i) -> bool:
	return position == CityMapRules.default_spawn(map_id)


func _on_runtime_snapshot(snapshot: Dictionary) -> void:
	_runtime_snapshots.append(snapshot)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)


func _check_equal(actual: Variant, expected: Variant, message: String) -> void:
	_checks += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _cleanup_directory(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var directory := DirAccess.open(path)
	if directory == null:
		return
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if directory.current_is_dir():
				_cleanup_directory(child)
			else:
				DirAccess.remove_absolute(child)
		entry = directory.get_next()
	directory.list_dir_end()
	DirAccess.remove_absolute(path)
