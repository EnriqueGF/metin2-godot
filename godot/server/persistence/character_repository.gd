extends RefCounted

## Persistence port used by authoritative gameplay. Production adapters (for
## example MariaDB) implement this contract without leaking queries into world
## simulation.


func initialize() -> int:
	return ERR_UNAVAILABLE


func load_character(_character_id: int) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED", "found": false, "state": null}


func save_character(_state: RefCounted) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED"}
