extends RefCounted

## Persistence port for one atomic character aggregate. Movement and gameplay
## must always be loaded and saved together so neither side can be observed at
## a different map, position, or character identity.


func initialize() -> int:
	return ERR_UNAVAILABLE


func load_character(_character_id: int, _current_gameplay_tick: int = -1) -> Dictionary:
	return {
		"ok": false,
		"code": "NOT_IMPLEMENTED",
		"found": false,
		"movement": null,
		"gameplay": null,
		"saved_gameplay_tick": 0,
	}


func save_character(
	_movement_state: Variant,
	_gameplay_state: Variant,
	_saved_gameplay_tick: Variant
) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED"}


func delete_character(_character_id: int) -> Dictionary:
	return {"ok": false, "code": "NOT_IMPLEMENTED", "found": false}
