extends SceneTree

const PlayerState = preload("res://shared/domain/player_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")
const JsonFileCharacterAggregateRepository = preload(
	"res://server/persistence/json_file_character_aggregate_repository.gd"
)

const CHARACTER_ID := 901
const SAVED_TICK := 1_000
const TARGET_TICK := 200

var _checks := 0
var _failures: Array[String] = []
var _test_directory := ""


func _init() -> void:
	_test_directory = "/tmp/metin2-godot-aggregate-repository-tests-%d" % OS.get_process_id()
	_cleanup_directory(_test_directory)
	_run_all()
	_cleanup_directory(_test_directory)
	if _failures.is_empty():
		print("METIN2_AGGREGATE_REPOSITORY_TESTS_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("AGGREGATE_REPOSITORY_TEST_FAILURE: %s" % failure)
	print(
		"METIN2_AGGREGATE_REPOSITORY_TESTS_FAILED checks=%d failures=%d"
		% [_checks, _failures.size()]
	)
	quit(1)


func _run_all() -> void:
	_check_equal(
		DirAccess.make_dir_recursive_absolute(_test_directory),
		OK,
		"create isolated aggregate directory"
	)
	_test_round_trip_and_exact_record()
	_test_invalid_cross_state_is_not_written()
	_test_timer_rebase_and_restart()
	_test_delete_survives_restart()


func _test_round_trip_and_exact_record() -> void:
	var repository = JsonFileCharacterAggregateRepository.new(_test_directory)
	_check_equal(repository.initialize(), OK, "aggregate repository initializes")
	var states := _make_states()
	var save_result := repository.save_character(states.movement, states.gameplay, SAVED_TICK)
	_check(save_result.ok, "movement and gameplay save as one aggregate")
	_check(FileAccess.file_exists(repository.character_file_path(CHARACTER_ID)), "one final file exists")
	_check_equal(_temporary_file_count(), 0, "atomic save leaves no temporary file")

	var file := FileAccess.open(repository.character_file_path(CHARACTER_ID), FileAccess.READ)
	var parser := JSON.new()
	_check(file != null, "aggregate record opens")
	if file != null:
		_check_equal(parser.parse(file.get_as_text()), OK, "aggregate record is JSON")
		file.close()
	if typeof(parser.data) == TYPE_DICTIONARY:
		var fields: Array = parser.data.keys()
		fields.sort()
		_check_equal(
			fields,
			["gameplay", "movement", "saved_gameplay_tick", "storage_version"],
			"aggregate uses the exact versioned top-level schema"
		)

	var loaded := repository.load_character(CHARACTER_ID)
	_check(loaded.ok and loaded.found, "saved aggregate loads")
	if loaded.ok and loaded.found:
		_check_equal(loaded.saved_gameplay_tick, SAVED_TICK, "saved gameplay tick round-trips")
		_check_equal(loaded.movement.character_id, CHARACTER_ID, "movement identity round-trips")
		_check_equal(loaded.gameplay.character_id, CHARACTER_ID, "gameplay identity round-trips")
		_check_equal(loaded.movement.map_id, loaded.gameplay.map_id, "loaded maps remain synchronized")
		_check_equal(loaded.movement.position, loaded.gameplay.position, "loaded positions remain synchronized")
		_check_equal(loaded.gameplay.gold, 4321, "gameplay fields survive aggregate round-trip")
		_check_equal(loaded.gameplay.respawn_at_tick, SAVED_TICK + 5, "load without target preserves timer")
		_check_equal(loaded.gameplay.next_attack_tick, SAVED_TICK + 12, "cooldown preserves absolute saved tick")


func _test_invalid_cross_state_is_not_written() -> void:
	var repository = JsonFileCharacterAggregateRepository.new(_test_directory)
	var valid_before := repository.load_character(CHARACTER_ID)
	_check(valid_before.ok and valid_before.found, "valid record exists before rejected save")
	var mismatched := _make_states()
	mismatched.gameplay.position += Vector2i(1, 0)
	var rejected := repository.save_character(mismatched.movement, mismatched.gameplay, SAVED_TICK)
	_check_equal(rejected.code, "CROSS_STATE_POSITION_MISMATCH", "cross-state position mismatch is rejected")
	var after_rejection := repository.load_character(CHARACTER_ID)
	_check(after_rejection.ok and after_rejection.found, "rejected aggregate does not remove valid record")
	if after_rejection.ok and after_rejection.found:
		_check_equal(after_rejection.gameplay.gold, 4321, "rejected aggregate cannot overwrite valid record")

	var wrong_identity := _make_states()
	wrong_identity.gameplay.character_id = CHARACTER_ID + 1
	_check_equal(
		repository.save_character(wrong_identity.movement, wrong_identity.gameplay, SAVED_TICK).code,
		"CROSS_STATE_CHARACTER_ID_MISMATCH",
		"cross-state character mismatch is rejected"
	)

	var record_file := FileAccess.open(repository.character_file_path(CHARACTER_ID), FileAccess.READ)
	var parser := JSON.new()
	_check(record_file != null, "valid record opens for corrupt-load fixture")
	if record_file != null:
		_check_equal(parser.parse(record_file.get_as_text()), OK, "corrupt-load fixture parses")
		record_file.close()
	if typeof(parser.data) == TYPE_DICTIONARY:
		parser.data.gameplay.position_x += 1
		var corrupt_file := FileAccess.open(
			repository.character_file_path(CHARACTER_ID),
			FileAccess.WRITE
		)
		_check(corrupt_file != null, "corrupt-load fixture writes")
		if corrupt_file != null:
			corrupt_file.store_string(JSON.stringify(parser.data) + "\n")
			corrupt_file.close()
		_check_equal(
			repository.load_character(CHARACTER_ID).code,
			"CROSS_STATE_POSITION_MISMATCH",
			"cross-state mismatch is rejected again at the load trust boundary"
		)
	var restored := _make_states()
	_check(
		repository.save_character(restored.movement, restored.gameplay, SAVED_TICK).ok,
		"valid aggregate restores after corrupt-load fixture"
	)


func _test_timer_rebase_and_restart() -> void:
	var restarted = JsonFileCharacterAggregateRepository.new(_test_directory)
	_check_equal(restarted.initialize(), OK, "restarted repository initializes")
	var loaded := restarted.load_character(CHARACTER_ID, TARGET_TICK)
	_check(loaded.ok and loaded.found, "restarted repository loads aggregate with timer rebase")
	if loaded.ok and loaded.found:
		_check_equal(loaded.gameplay.respawn_at_tick, TARGET_TICK + 5, "respawn keeps five remaining ticks")
		_check_equal(loaded.gameplay.next_attack_tick, TARGET_TICK + 12, "attack keeps twelve remaining ticks")
		_check_equal(loaded.saved_gameplay_tick, SAVED_TICK, "rebase reports original save tick")

	var expired_states := _make_states()
	expired_states.gameplay.respawn_at_tick = SAVED_TICK - 1
	expired_states.gameplay.next_attack_tick = SAVED_TICK - 1
	_check(
		restarted.save_character(
			expired_states.movement,
			expired_states.gameplay,
			SAVED_TICK
		).ok,
		"expired timers save"
	)
	var expired_at_cold_start := restarted.load_character(CHARACTER_ID, 0)
	_check(expired_at_cold_start.ok, "expired timers rebase at cold-start tick zero")
	if expired_at_cold_start.ok:
		_check_equal(expired_at_cold_start.gameplay.respawn_at_tick, 1, "expired death is due on first cold-start tick")
		_check_equal(expired_at_cold_start.gameplay.next_attack_tick, 0, "expired cooldown is immediately available")

	# Restore the main fixture for the delete/restart test.
	var states := _make_states()
	_check(restarted.save_character(states.movement, states.gameplay, SAVED_TICK).ok, "round-trip fixture restores")


func _test_delete_survives_restart() -> void:
	var repository = JsonFileCharacterAggregateRepository.new(_test_directory)
	var deletion := repository.delete_character(CHARACTER_ID)
	_check(deletion.ok and deletion.found, "delete reports an existing aggregate")
	_check(not FileAccess.file_exists(repository.character_file_path(CHARACTER_ID)), "delete removes final file")
	var restarted = JsonFileCharacterAggregateRepository.new(_test_directory)
	var loaded := restarted.load_character(CHARACTER_ID)
	_check(loaded.ok and not loaded.found, "deleted aggregate stays absent after restart")
	_check_equal(loaded.code, "NOT_FOUND", "absent aggregate has explicit result code")
	var repeated := restarted.delete_character(CHARACTER_ID)
	_check(repeated.ok and not repeated.found, "repeated delete is idempotent")
	_check_equal(repeated.code, "NOT_FOUND", "idempotent delete reports absence")


func _make_states() -> Dictionary:
	var movement = PlayerState.create_default(CHARACTER_ID)
	var gameplay = GameplayCharacterState.create_warrior(
		CHARACTER_ID,
		GameplayCatalog.EMPIRE_SHINSOO
	)
	movement.map_id = gameplay.map_id
	movement.position = gameplay.position + Vector2i(25, 25)
	gameplay.position = movement.position
	gameplay.gold = 4321
	gameplay.hp = 0
	gameplay.is_dead = true
	gameplay.respawn_at_tick = SAVED_TICK + 5
	gameplay.next_attack_tick = SAVED_TICK + 12
	return {"movement": movement, "gameplay": gameplay}


func _temporary_file_count() -> int:
	var directory := DirAccess.open(_test_directory)
	if directory == null:
		return -1
	var count := 0
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if entry.ends_with(".tmp"):
			count += 1
		entry = directory.get_next()
	directory.list_dir_end()
	return count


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
