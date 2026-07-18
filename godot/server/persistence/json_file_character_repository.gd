extends "res://server/persistence/character_repository.gd"

const PlayerState = preload("res://shared/domain/player_state.gd")

const STORAGE_VERSION := 1
const MAX_RECORD_BYTES := 65_536
const RECORD_FIELDS := ["storage_version", "character"]

var root_path: String
var absolute_root_path: String


func _init(path: String = "user://metin2-server/characters") -> void:
	root_path = path
	absolute_root_path = ProjectSettings.globalize_path(path).simplify_path()


func initialize() -> int:
	if absolute_root_path.is_empty():
		return ERR_INVALID_PARAMETER
	return DirAccess.make_dir_recursive_absolute(absolute_root_path)


func load_character(character_id: int) -> Dictionary:
	if character_id < 1 or character_id > PlayerState.MAX_CHARACTER_ID:
		return _load_failure("INVALID_CHARACTER_ID")
	var path := _character_path(character_id)
	if not FileAccess.file_exists(path):
		return {"ok": true, "code": "NOT_FOUND", "found": false, "state": null}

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
	if not _has_exact_fields(record, RECORD_FIELDS):
		return _load_failure("INVALID_RECORD")
	if not _is_integer(record.storage_version) or int(record.storage_version) != STORAGE_VERSION:
		return _load_failure("UNSUPPORTED_STORAGE_VERSION")

	var state_result := PlayerState.from_persisted_dict(record.character)
	if not state_result.ok:
		return _load_failure(state_result.code)
	if state_result.state.character_id != character_id:
		return _load_failure("CHARACTER_ID_MISMATCH")
	return {"ok": true, "code": "OK", "found": true, "state": state_result.state}


func save_character(state: RefCounted) -> Dictionary:
	if state == null or not state.has_method("to_persisted_dict") or state.get("character_id") == null:
		return {"ok": false, "code": "INVALID_CHARACTER_STATE"}
	if state.character_id < 1 or state.character_id > PlayerState.MAX_CHARACTER_ID:
		return {"ok": false, "code": "INVALID_CHARACTER_ID"}
	var initialize_error := initialize()
	if initialize_error != OK:
		return {"ok": false, "code": "CREATE_DIRECTORY_FAILED", "error": initialize_error}

	var record := {
		"storage_version": STORAGE_VERSION,
		"character": state.to_persisted_dict(),
	}
	var validation := PlayerState.from_persisted_dict(record.character)
	if not validation.ok:
		return {"ok": false, "code": validation.code}
	var payload := (JSON.stringify(record, "", true, false) + "\n").to_utf8_buffer()
	if payload.size() > MAX_RECORD_BYTES:
		return {"ok": false, "code": "RECORD_TOO_LARGE"}

	var final_path := _character_path(state.character_id)
	var temporary_path := "%s.%d.tmp" % [final_path, OS.get_process_id()]
	var file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "code": "WRITE_OPEN_FAILED"}
	file.store_buffer(payload)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(temporary_path)
		return {"ok": false, "code": "WRITE_FAILED", "error": write_error}

	# Same-directory rename is atomic for concurrent readers/process failure on
	# the Linux Alpha target. FileAccess does not expose directory fsync, so this
	# does not claim durability against a sudden power loss; that debt is explicit.
	# We do not fall back to delete-then-rename, which would create a missing-file
	# window even during normal operation.
	var rename_error := DirAccess.rename_absolute(temporary_path, final_path)
	if rename_error != OK:
		DirAccess.remove_absolute(temporary_path)
		return {"ok": false, "code": "ATOMIC_RENAME_FAILED", "error": rename_error}
	return {"ok": true, "code": "OK"}


func character_file_path(character_id: int) -> String:
	return _character_path(character_id)


func _character_path(character_id: int) -> String:
	return absolute_root_path.path_join("character_%d.json" % character_id)


static func _is_integer(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or (typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value))


static func _has_exact_fields(data: Dictionary, fields: Array) -> bool:
	if data.size() != fields.size():
		return false
	for field in fields:
		if not data.has(field):
			return false
	return true


static func _load_failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "found": false, "state": null}
