extends "res://server/persistence/account_repository.gd"

const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")

const STORAGE_VERSION := 1
const MAX_DATABASE_BYTES := 262_144
const DATABASE_FIELDS := ["storage_version", "next_account_id", "next_character_id", "accounts"]
const ACCOUNT_FIELDS := [
	"account_id", "username", "password_salt", "password_hash", "characters",
]
const SEED_FIELDS := ["username", "password"]
const HEX_HASH_BYTES := 64
const SALT_BYTES := 16

var database_path: String
var absolute_database_path: String
var _database: Dictionary = {}
var _initialized := false


func _init(path: String = "user://metin2-server/accounts.json") -> void:
	database_path = path
	absolute_database_path = ProjectSettings.globalize_path(path).simplify_path()


func initialize() -> int:
	if absolute_database_path.is_empty():
		return ERR_INVALID_PARAMETER
	var parent := absolute_database_path.get_base_dir()
	var directory_error := DirAccess.make_dir_recursive_absolute(parent)
	if directory_error != OK:
		return directory_error
	if FileAccess.file_exists(absolute_database_path):
		var load_result := _load_database()
		if not load_result.ok:
			return ERR_FILE_CORRUPT
		_database = load_result.database
	else:
		_database = {
			"storage_version": STORAGE_VERSION,
			"next_account_id": 1,
			"next_character_id": 1,
			"accounts": [],
		}
	_initialized = true
	return OK


func seed_test_accounts(accounts: Array) -> Dictionary:
	var ready := _ensure_initialized()
	if ready != OK:
		return _failure("INITIALIZE_FAILED")
	if accounts.is_empty() or accounts.size() > 16:
		return _failure("INVALID_SEED_SET")
	for specification in accounts:
		if typeof(specification) != TYPE_DICTIONARY or not _has_exact_fields(specification, SEED_FIELDS):
			return _failure("INVALID_SEED_ACCOUNT")
		if not SessionProtocolV1.is_valid_username(specification.username):
			return _failure("INVALID_SEED_USERNAME")
		if not SessionProtocolV1.is_valid_password(specification.password):
			return _failure("INVALID_SEED_PASSWORD")
	var database_before_seed: Dictionary = _database.duplicate(true)
	var changed := false
	for specification in accounts:
		var existing := _account_for_username(specification.username)
		if not existing.is_empty():
			if not _verify_password(specification.password, existing.password_salt, existing.password_hash):
				_database = database_before_seed
				return _failure("SEED_ACCOUNT_CONFLICT")
			continue
		var salt := Crypto.new().generate_random_bytes(SALT_BYTES).hex_encode()
		var account := {
			"account_id": int(_database.next_account_id),
			"username": specification.username,
			"password_salt": salt,
			"password_hash": _password_hash(salt, specification.password),
			"characters": [],
		}
		_database.accounts.append(account)
		_database.next_account_id = int(_database.next_account_id) + 1
		changed = true
	if changed:
		var write_result := _write_database()
		if not write_result.ok:
			_database = database_before_seed
			return write_result
	return {"ok": true, "code": "OK", "seeded": accounts.size()}


func authenticate(username: String, password: String) -> Dictionary:
	if _ensure_initialized() != OK:
		return {"ok": false, "code": "INITIALIZE_FAILED", "account_id": 0}
	if not SessionProtocolV1.is_valid_username(username) or not SessionProtocolV1.is_valid_password(password):
		return {"ok": false, "code": "INVALID_CREDENTIALS", "account_id": 0}
	var account := _account_for_username(username)
	if account.is_empty() or not _verify_password(password, account.password_salt, account.password_hash):
		return {"ok": false, "code": "INVALID_CREDENTIALS", "account_id": 0}
	return {"ok": true, "code": "OK", "account_id": int(account.account_id)}


func list_characters(account_id: int) -> Dictionary:
	if _ensure_initialized() != OK:
		return {"ok": false, "code": "INITIALIZE_FAILED", "characters": []}
	var account := _account_for_id(account_id)
	if account.is_empty():
		return {"ok": false, "code": "ACCOUNT_NOT_FOUND", "characters": []}
	return {"ok": true, "code": "OK", "characters": account.characters.duplicate(true)}


func create_character(
	account_id: int,
	display_name: String,
	archetype: String,
	kingdom: int
) -> Dictionary:
	if _ensure_initialized() != OK:
		return {"ok": false, "code": "INITIALIZE_FAILED", "character": {}}
	if not SessionProtocolV1.is_valid_display_name(display_name):
		return {"ok": false, "code": "INVALID_DISPLAY_NAME", "character": {}}
	if archetype not in SessionProtocolV1.SUPPORTED_ARCHETYPES:
		return {"ok": false, "code": "UNSUPPORTED_ARCHETYPE", "character": {}}
	if kingdom not in SessionProtocolV1.SUPPORTED_KINGDOMS:
		return {"ok": false, "code": "INVALID_KINGDOM", "character": {}}
	var account := _account_for_id(account_id)
	if account.is_empty():
		return {"ok": false, "code": "ACCOUNT_NOT_FOUND", "character": {}}
	if account.characters.size() >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT:
		return {"ok": false, "code": "ROSTER_FULL", "character": {}}
	for candidate in _database.accounts:
		for existing_character in candidate.characters:
			if String(existing_character.display_name).to_lower() == display_name.to_lower():
				return {"ok": false, "code": "DISPLAY_NAME_TAKEN", "character": {}}
	var character_id := int(_database.next_character_id)
	if character_id < 1 or character_id > SessionProtocolV1.MAX_REQUEST_ID:
		return {"ok": false, "code": "CHARACTER_ID_EXHAUSTED", "character": {}}
	var character := {
		"character_id": character_id,
		"display_name": display_name,
		"archetype": archetype,
		"kingdom": kingdom,
	}
	account.characters.append(character)
	_database.next_character_id = character_id + 1
	var write_result := _write_database()
	if not write_result.ok:
		account.characters.pop_back()
		_database.next_character_id = character_id
		return {"ok": false, "code": write_result.code, "character": {}}
	return {"ok": true, "code": "OK", "character": character.duplicate(true)}


func delete_character(account_id: int, character_id: int) -> Dictionary:
	if _ensure_initialized() != OK:
		return _failure("INITIALIZE_FAILED")
	var account := _account_for_id(account_id)
	if account.is_empty():
		return _failure("ACCOUNT_NOT_FOUND")
	for index in range(account.characters.size()):
		if int(account.characters[index].character_id) != character_id:
			continue
		var removed: Dictionary = account.characters[index]
		account.characters.remove_at(index)
		var write_result := _write_database()
		if not write_result.ok:
			account.characters.insert(index, removed)
			return write_result
		return {"ok": true, "code": "OK"}
	return _failure("CHARACTER_NOT_FOUND")


func owns_character(account_id: int, character_id: int) -> bool:
	if _ensure_initialized() != OK:
		return false
	var account := _account_for_id(account_id)
	if account.is_empty():
		return false
	for character in account.characters:
		if int(character.character_id) == character_id:
			return true
	return false


func database_file_path() -> String:
	return absolute_database_path


func _load_database() -> Dictionary:
	var file := FileAccess.open(absolute_database_path, FileAccess.READ)
	if file == null:
		return {"ok": false, "code": "READ_OPEN_FAILED", "database": {}}
	if file.get_length() > MAX_DATABASE_BYTES:
		file.close()
		return {"ok": false, "code": "DATABASE_TOO_LARGE", "database": {}}
	var text := file.get_as_text()
	var read_error := file.get_error()
	file.close()
	if read_error != OK:
		return {"ok": false, "code": "READ_FAILED", "database": {}}
	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return {"ok": false, "code": "INVALID_JSON", "database": {}}
	return _validate_database(parser.data)


func _validate_database(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, DATABASE_FIELDS):
		return {"ok": false, "code": "INVALID_DATABASE", "database": {}}
	if not _integer(value.storage_version, STORAGE_VERSION, STORAGE_VERSION):
		return {"ok": false, "code": "UNSUPPORTED_STORAGE_VERSION", "database": {}}
	if not _integer(value.next_account_id, 1, SessionProtocolV1.MAX_REQUEST_ID):
		return {"ok": false, "code": "INVALID_NEXT_ACCOUNT_ID", "database": {}}
	if not _integer(value.next_character_id, 1, SessionProtocolV1.MAX_REQUEST_ID):
		return {"ok": false, "code": "INVALID_NEXT_CHARACTER_ID", "database": {}}
	if typeof(value.accounts) != TYPE_ARRAY or value.accounts.size() > 10_000:
		return {"ok": false, "code": "INVALID_ACCOUNTS", "database": {}}
	var accounts: Array[Dictionary] = []
	var usernames := {}
	var account_ids := {}
	var character_ids := {}
	var display_names := {}
	for raw_account in value.accounts:
		var validation := _validate_account(raw_account)
		if not validation.ok:
			return {"ok": false, "code": validation.code, "database": {}}
		var account: Dictionary = validation.account
		var folded_username := String(account.username).to_lower()
		if usernames.has(folded_username) or account_ids.has(account.account_id):
			return {"ok": false, "code": "DUPLICATE_ACCOUNT", "database": {}}
		usernames[folded_username] = true
		account_ids[account.account_id] = true
		for character in account.characters:
			var folded_name := String(character.display_name).to_lower()
			if character_ids.has(character.character_id) or display_names.has(folded_name):
				return {"ok": false, "code": "DUPLICATE_CHARACTER", "database": {}}
			character_ids[character.character_id] = true
			display_names[folded_name] = true
		accounts.append(account)
	var normalized := {
		"storage_version": STORAGE_VERSION,
		"next_account_id": int(value.next_account_id),
		"next_character_id": int(value.next_character_id),
		"accounts": accounts,
	}
	return {"ok": true, "code": "OK", "database": normalized}


func _validate_account(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, ACCOUNT_FIELDS):
		return {"ok": false, "code": "INVALID_ACCOUNT", "account": {}}
	if not _integer(value.account_id, 1, SessionProtocolV1.MAX_REQUEST_ID):
		return {"ok": false, "code": "INVALID_ACCOUNT_ID", "account": {}}
	if not SessionProtocolV1.is_valid_username(value.username):
		return {"ok": false, "code": "INVALID_USERNAME", "account": {}}
	if not _valid_hex(value.password_salt, SALT_BYTES * 2):
		return {"ok": false, "code": "INVALID_PASSWORD_SALT", "account": {}}
	if not _valid_hex(value.password_hash, HEX_HASH_BYTES):
		return {"ok": false, "code": "INVALID_PASSWORD_HASH", "account": {}}
	if typeof(value.characters) != TYPE_ARRAY or value.characters.size() > SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT:
		return {"ok": false, "code": "INVALID_ROSTER", "account": {}}
	var characters: Array[Dictionary] = []
	for raw_character in value.characters:
		var result := SessionProtocolV1.validate_character_summary(raw_character)
		if not result.ok:
			return {"ok": false, "code": "INVALID_CHARACTER", "account": {}}
		characters.append(result.value)
	return {
		"ok": true,
		"code": "OK",
		"account": {
			"account_id": int(value.account_id),
			"username": value.username,
			"password_salt": value.password_salt,
			"password_hash": value.password_hash,
			"characters": characters,
		},
	}


func _write_database() -> Dictionary:
	var validation := _validate_database(_database)
	if not validation.ok:
		return _failure(validation.code)
	var payload := (JSON.stringify(validation.database, "", true, false) + "\n").to_utf8_buffer()
	if payload.size() > MAX_DATABASE_BYTES:
		return _failure("DATABASE_TOO_LARGE")
	var temporary_path := "%s.%d.tmp" % [absolute_database_path, OS.get_process_id()]
	var file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if file == null:
		return _failure("WRITE_OPEN_FAILED")
	file.store_buffer(payload)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(temporary_path)
		return _failure("WRITE_FAILED")
	var rename_error := DirAccess.rename_absolute(temporary_path, absolute_database_path)
	if rename_error != OK:
		DirAccess.remove_absolute(temporary_path)
		return _failure("ATOMIC_RENAME_FAILED")
	_database = validation.database
	return {"ok": true, "code": "OK"}


func _account_for_username(username: String) -> Dictionary:
	var folded := username.to_lower()
	for account in _database.accounts:
		if String(account.username).to_lower() == folded:
			return account
	return {}


func _account_for_id(account_id: int) -> Dictionary:
	for account in _database.accounts:
		if int(account.account_id) == account_id:
			return account
	return {}


func _ensure_initialized() -> int:
	return OK if _initialized else initialize()


static func _password_hash(salt: String, password: String) -> String:
	var context := HashingContext.new()
	if context.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if context.update((salt + ":" + password).to_utf8_buffer()) != OK:
		return ""
	return context.finish().hex_encode()


static func _verify_password(password: String, salt: String, expected_hash: String) -> bool:
	var actual := _password_hash(salt, password)
	if actual.length() != expected_hash.length():
		return false
	var difference := 0
	for index in range(actual.length()):
		difference |= actual.unicode_at(index) ^ expected_hash.unicode_at(index)
	return difference == 0


static func _valid_hex(value: Variant, expected_size: int) -> bool:
	if typeof(value) != TYPE_STRING or value.length() != expected_size:
		return false
	for index in range(String(value).length()):
		var codepoint: int = String(value).unicode_at(index)
		if not ((codepoint >= 48 and codepoint <= 57) or (codepoint >= 97 and codepoint <= 102)):
			return false
	return true


static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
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


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code}
