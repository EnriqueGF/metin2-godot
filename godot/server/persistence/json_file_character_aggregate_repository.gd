extends "res://server/persistence/aggregate_character_repository.gd"

const PlayerState = preload("res://shared/domain/player_state.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")

## One aggregate is one bounded, exact-schema JSON record. The same-directory
## temporary write plus flush and rename prevents readers from observing only
## movement or only gameplay after a process failure on the Linux Alpha target.

const STORAGE_VERSION := 1
const MAX_RECORD_BYTES := 262_144
const RECORD_FIELDS := [
	"storage_version",
	"movement",
	"gameplay",
	"saved_gameplay_tick",
]
const NO_REBASE_TICK := -1

var root_path: String
var absolute_root_path: String


func _init(path: String = "user://metin2-server/character-aggregates") -> void:
	root_path = path
	absolute_root_path = ProjectSettings.globalize_path(path).simplify_path()


func initialize() -> int:
	if absolute_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	return DirAccess.make_dir_recursive_absolute(absolute_root_path)


func load_character(character_id: int, current_gameplay_tick: int = NO_REBASE_TICK) -> Dictionary:
	if not _integer_in_range(character_id, 1, PlayerState.MAX_CHARACTER_ID):
		return _load_failure("INVALID_CHARACTER_ID")
	if (
		current_gameplay_tick != NO_REBASE_TICK
		and not _integer_in_range(current_gameplay_tick, 0, GameplayCharacterState.MAX_INTEGER)
	):
		return _load_failure("INVALID_CURRENT_GAMEPLAY_TICK")

	var path := _character_path(character_id)
	if not FileAccess.file_exists(path):
		return _not_found()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _load_failure("READ_OPEN_FAILED")
	if file.get_length() > MAX_RECORD_BYTES:
		file.close()
		return _load_failure("RECORD_TOO_LARGE")
	var text := file.get_as_text()
	var read_error := file.get_error()
	file.close()
	if read_error != OK:
		return _load_failure("READ_FAILED")

	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _load_failure("INVALID_JSON")
	var record: Dictionary = parser.data
	var record_result := _validate_record(record, character_id)
	if not record_result.ok:
		return _load_failure(record_result.code)

	var movement = record_result.movement
	var gameplay = record_result.gameplay
	var saved_gameplay_tick: int = record_result.saved_gameplay_tick
	if current_gameplay_tick != NO_REBASE_TICK:
		var rebase_result := _rebase_gameplay_timers(
			gameplay,
			saved_gameplay_tick,
			current_gameplay_tick
		)
		if not rebase_result.ok:
			return _load_failure(rebase_result.code)
		gameplay = rebase_result.gameplay

	return {
		"ok": true,
		"code": "OK",
		"found": true,
		"movement": movement,
		"gameplay": gameplay,
		"saved_gameplay_tick": saved_gameplay_tick,
	}


func save_character(
	movement_state: Variant,
	gameplay_state: Variant,
	saved_gameplay_tick: Variant
) -> Dictionary:
	if not _integer_in_range(saved_gameplay_tick, 0, GameplayCharacterState.MAX_INTEGER):
		return _save_failure("INVALID_SAVED_GAMEPLAY_TICK")
	var state_result := _validate_state_objects(movement_state, gameplay_state)
	if not state_result.ok:
		return _save_failure(state_result.code)

	var record := {
		"storage_version": STORAGE_VERSION,
		"movement": state_result.movement.to_persisted_dict(),
		"gameplay": state_result.gameplay.to_persisted_dict(),
		"saved_gameplay_tick": int(saved_gameplay_tick),
	}
	var record_result := _validate_record(record, state_result.movement.character_id)
	if not record_result.ok:
		return _save_failure(record_result.code)
	var payload := (JSON.stringify(record, "", true, false) + "\n").to_utf8_buffer()
	if payload.size() > MAX_RECORD_BYTES:
		return _save_failure("RECORD_TOO_LARGE")
	var initialize_error := initialize()
	if initialize_error != OK:
		return {"ok": false, "code": "CREATE_DIRECTORY_FAILED", "error": initialize_error}

	var final_path := _character_path(state_result.movement.character_id)
	var temporary_path := "%s.%d.tmp" % [final_path, OS.get_process_id()]
	var file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if file == null:
		return _save_failure("WRITE_OPEN_FAILED")
	file.store_buffer(payload)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(temporary_path)
		return {"ok": false, "code": "WRITE_FAILED", "error": write_error}

	# There is deliberately no delete-then-rename fallback: that would create a
	# window where an otherwise valid aggregate disappears from concurrent loads.
	var rename_error := DirAccess.rename_absolute(temporary_path, final_path)
	if rename_error != OK:
		DirAccess.remove_absolute(temporary_path)
		return {"ok": false, "code": "ATOMIC_RENAME_FAILED", "error": rename_error}
	return {"ok": true, "code": "OK"}


func delete_character(character_id: int) -> Dictionary:
	if not _integer_in_range(character_id, 1, PlayerState.MAX_CHARACTER_ID):
		return {"ok": false, "code": "INVALID_CHARACTER_ID", "found": false}
	var path := _character_path(character_id)
	if not FileAccess.file_exists(path):
		return {"ok": true, "code": "NOT_FOUND", "found": false}
	var remove_error := DirAccess.remove_absolute(path)
	if remove_error != OK:
		return {"ok": false, "code": "DELETE_FAILED", "found": true, "error": remove_error}
	return {"ok": true, "code": "OK", "found": true}


func character_file_path(character_id: int) -> String:
	return _character_path(character_id)


func _character_path(character_id: int) -> String:
	return absolute_root_path.path_join("character_%d.json" % character_id)


static func _validate_record(record: Dictionary, expected_character_id: int) -> Dictionary:
	if not _has_exact_fields(record, RECORD_FIELDS):
		return _validation_failure("INVALID_AGGREGATE_RECORD")
	if not _integer_in_range(record.storage_version, STORAGE_VERSION, STORAGE_VERSION):
		return _validation_failure("UNSUPPORTED_STORAGE_VERSION")
	if not _integer_in_range(
		record.saved_gameplay_tick,
		0,
		GameplayCharacterState.MAX_INTEGER
	):
		return _validation_failure("INVALID_SAVED_GAMEPLAY_TICK")

	var movement_result := PlayerState.from_persisted_dict(record.movement)
	if not movement_result.ok:
		return _validation_failure(movement_result.code)
	var gameplay_result := GameplayCharacterState.from_persisted_dict(record.gameplay)
	if not gameplay_result.ok:
		return _validation_failure(gameplay_result.code)
	var cross_result := _validate_cross_state(movement_result.state, gameplay_result.value)
	if not cross_result.ok:
		return cross_result
	if movement_result.state.character_id != expected_character_id:
		return _validation_failure("CHARACTER_ID_MISMATCH")
	return {
		"ok": true,
		"code": "OK",
		"movement": movement_result.state,
		"gameplay": gameplay_result.value,
		"saved_gameplay_tick": int(record.saved_gameplay_tick),
	}


static func _validate_state_objects(movement_state: Variant, gameplay_state: Variant) -> Dictionary:
	if (
		typeof(movement_state) != TYPE_OBJECT
		or movement_state == null
		or not movement_state.has_method("to_persisted_dict")
	):
		return _validation_failure("INVALID_MOVEMENT_STATE")
	if (
		typeof(gameplay_state) != TYPE_OBJECT
		or gameplay_state == null
		or not gameplay_state.has_method("to_persisted_dict")
	):
		return _validation_failure("INVALID_GAMEPLAY_STATE")
	var movement_result := PlayerState.from_persisted_dict(movement_state.to_persisted_dict())
	if not movement_result.ok:
		return _validation_failure(movement_result.code)
	var gameplay_result := GameplayCharacterState.from_persisted_dict(
		gameplay_state.to_persisted_dict()
	)
	if not gameplay_result.ok:
		return _validation_failure(gameplay_result.code)
	var cross_result := _validate_cross_state(movement_result.state, gameplay_result.value)
	if not cross_result.ok:
		return cross_result
	return {
		"ok": true,
		"code": "OK",
		"movement": movement_result.state,
		"gameplay": gameplay_result.value,
	}


static func _validate_cross_state(movement, gameplay) -> Dictionary:
	if movement.character_id != gameplay.character_id:
		return _validation_failure("CROSS_STATE_CHARACTER_ID_MISMATCH")
	if movement.map_id != gameplay.map_id:
		return _validation_failure("CROSS_STATE_MAP_MISMATCH")
	if movement.position != gameplay.position:
		return _validation_failure("CROSS_STATE_POSITION_MISMATCH")
	return {"ok": true, "code": "OK"}


static func _rebase_gameplay_timers(
	gameplay,
	saved_gameplay_tick: int,
	current_gameplay_tick: int
) -> Dictionary:
	var record: Dictionary = gameplay.to_persisted_dict()
	for field in ["respawn_at_tick", "next_attack_tick"]:
		var original_tick := int(record[field])
		if original_tick == 0:
			continue
		var remaining_ticks := maxi(0, original_tick - saved_gameplay_tick)
		if remaining_ticks > GameplayCharacterState.MAX_INTEGER - current_gameplay_tick:
			return _validation_failure("GAMEPLAY_TICK_OVERFLOW")
		var rebased_tick := current_gameplay_tick + remaining_ticks
		# A non-zero respawn timer also carries the persisted dead-state invariant.
		# At cold-start tick zero, one means "due on the first simulated tick".
		if field == "respawn_at_tick":
			rebased_tick = maxi(1, rebased_tick)
		record[field] = rebased_tick
	var validation := GameplayCharacterState.from_persisted_dict(record)
	if not validation.ok:
		return _validation_failure(validation.code)
	return {"ok": true, "code": "OK", "gameplay": validation.value}


static func _integer_in_range(value: Variant, minimum: int, maximum: int) -> bool:
	if typeof(value) == TYPE_INT:
		return value >= minimum and value <= maximum
	if typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value):
		return value >= minimum and value <= maximum
	return false


static func _has_exact_fields(value: Dictionary, fields: Array) -> bool:
	if value.size() != fields.size():
		return false
	for field in fields:
		if not value.has(field):
			return false
	return true


static func _not_found() -> Dictionary:
	return {
		"ok": true,
		"code": "NOT_FOUND",
		"found": false,
		"movement": null,
		"gameplay": null,
		"saved_gameplay_tick": 0,
	}


static func _load_failure(code: String) -> Dictionary:
	return {
		"ok": false,
		"code": code,
		"found": false,
		"movement": null,
		"gameplay": null,
		"saved_gameplay_tick": 0,
	}


static func _save_failure(code: String) -> Dictionary:
	return {"ok": false, "code": code}


static func _validation_failure(code: String) -> Dictionary:
	return {"ok": false, "code": code}
