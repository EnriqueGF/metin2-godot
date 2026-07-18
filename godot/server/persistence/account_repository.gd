extends RefCounted

## Port for authentication and account-owned character rosters.


func initialize() -> int:
	return ERR_UNAVAILABLE


func seed_test_accounts(_accounts: Array) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED"}


func authenticate(_username: String, _password: String) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED", "account_id": 0}


func list_characters(_account_id: int) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED", "characters": []}


func create_character(
	_account_id: int,
	_display_name: String,
	_archetype: String,
	_kingdom: int
) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED", "character": {}}


func delete_character(_account_id: int, _character_id: int) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED"}


func owns_character(_account_id: int, _character_id: int) -> bool:
	return false
