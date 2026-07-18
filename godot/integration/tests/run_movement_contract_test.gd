extends SceneTree

const MovementIntent = preload("res://client/controls/movement_intent.gd")
const MovementWireAdapter = preload("res://client/controls/movement_wire_adapter.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const PlayerState = preload("res://shared/domain/player_state.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")
const JsonFileCharacterRepository = preload("res://server/persistence/json_file_character_repository.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")

var _checks := 0
var _failures: Array[String] = []
var _test_directory := ""


func _init() -> void:
	var content_root := _argument_value(
		OS.get_cmdline_user_args(),
		"--collision-content-root="
	)
	if content_root.is_empty():
		push_error("Expected --collision-content-root=<generated/maps>")
		quit(2)
		return
	_test_directory = "/tmp/metin2-godot-movement-contract-%d" % OS.get_process_id()
	_cleanup_directory(_test_directory)
	_run(content_root)
	_cleanup_directory(_test_directory)
	if _failures.is_empty():
		print("METIN2_MOVEMENT_CONTRACT_OK checks=%d maps=6" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("MOVEMENT_CONTRACT_FAILURE: %s" % failure)
	quit(1)


func _run(content_root: String) -> void:
	var registry = CollisionRegistry.new()
	_check_equal(registry.load_all(content_root), OK, "load six authoritative collision grids")
	if not registry.is_loaded():
		return
	var repository := JsonFileCharacterRepository.new(_test_directory)
	_check_equal(repository.initialize(), OK, "initialize isolated persistence")
	var map_ids: Array = CityMapRules.MAPS.keys()
	map_ids.sort()
	for index in range(map_ids.size()):
		var map_id: int = map_ids[index]
		var state = PlayerState.create_default(1001 + index)
		state.map_id = map_id
		state.position = CityMapRules.default_spawn(map_id)
		_check(registry.is_walkable_global(map_id, state.position), "Town spawn is walkable for map %d" % map_id)
		_check(repository.save_character(state).ok, "persist fixture for map %d" % map_id)

	var world := AuthoritativeWorld.new(repository)
	world.set_position_validator(registry.position_validator())
	for index in range(map_ids.size()):
		var join := world.join_player("session-map-%d" % (index + 1), 1001 + index)
		_check(join.ok, "join character in map %d" % map_ids[index])
		if join.ok:
			_check_equal(join.value.next_input_sequence, 1, "join declares sequence for map %d" % map_ids[index])
	_check_equal(world.player_count(), 6, "all six city fixtures coexist")

	var first_state = world.player_for_character(1001)
	var start_position: Vector2i = first_state.position
	var local_intent := MovementIntent.directional(1, Vector3.RIGHT)
	var wire := MovementWireAdapter.encode_move_intent(local_intent, "session-map-1", 1001)
	_check(wire.ok, "client intent crosses strict wire adapter")
	if wire.ok:
		_check(world.submit_move(wire.packet).ok, "server accepts adapted movement intent")
		world.tick_once()
		_check_equal(
			first_state.position,
			start_position + Vector2i(AuthoritativeWorld.MOVE_UNITS_PER_TICK, 0),
			"authoritative collision-backed tick moves expected distance"
		)
	var stop_wire := MovementWireAdapter.encode_move_intent(
		MovementIntent.stop(2),
		"session-map-1",
		1001
	)
	_check(stop_wire.ok and world.submit_move(stop_wire.packet).ok, "adapted stop reaches server")
	var stopped_position: Vector2i = first_state.position
	world.tick_once()
	_check_equal(first_state.position, stopped_position, "stop prevents authoritative drift")
	var snapshot := world.build_snapshot()
	_check(snapshot.ok and ProtocolV1.validate_snapshot(snapshot.value).ok, "shared snapshot validates end to end")
	if snapshot.ok:
		_check_equal(snapshot.value.players.size(), 6, "snapshot exposes the six joined fixtures")
		_check_equal(snapshot.value.players[0].ack_sequence, 2, "snapshot acknowledges adapted client input")

	for index in range(map_ids.size()):
		_check(world.leave_player("session-map-%d" % (index + 1)).ok, "persist leave for map %d" % map_ids[index])
	var reloaded_world := AuthoritativeWorld.new(JsonFileCharacterRepository.new(_test_directory))
	reloaded_world.set_position_validator(registry.position_validator())
	var reconnect := reloaded_world.join_player("session-reloaded", 1001)
	_check(reconnect.ok, "reconnect reloads collision-valid character")
	if reconnect.ok:
		_check_equal(reloaded_world.player_for_character(1001).position, stopped_position, "reconnect restores authoritative position")
		_check_equal(reconnect.value.next_input_sequence, 1, "reconnect declares fresh sequence space")
		_check_equal(reloaded_world.player_count(), 1, "reconnect creates no duplicate entity")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)


func _check_equal(actual: Variant, expected: Variant, message: String) -> void:
	_checks += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


static func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""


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
