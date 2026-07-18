extends SceneTree

const CollisionGrid = preload("res://shared/world/collision_grid.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")


func _init() -> void:
	var options := _parse_options(OS.get_cmdline_user_args())
	var content_root := str(options.get("collision-content-root", ""))
	if content_root.is_empty():
		push_error("Expected --collision-content-root=<path>")
		quit(2)
		return

	var registry = CollisionRegistry.new()
	var error: int = registry.load_all(content_root)
	if error != OK:
		quit(error)
		return
	if not registry.is_loaded() or registry.loaded_map_count() != 6:
		push_error("Collision registry did not load all six maps")
		quit(3)
		return
	var validator: Callable = registry.position_validator()
	if not validator.is_valid():
		push_error("Collision registry did not expose a valid position Callable")
		quit(3)
		return
	if validator.call(999, Vector2i.ZERO):
		push_error("Unknown map was considered walkable")
		quit(3)
		return

	for map_id in CollisionRegistry.REQUIRED_MAP_IDS:
		if not _validate_map(registry, validator, map_id):
			quit(3)
			return
	print("METIN2_COLLISION_REGISTRY_QUERY_OK maps=6 fail_closed=true")
	quit(0)


func _validate_map(registry, validator: Callable, map_id: int) -> bool:
	var grid = registry.grid_for_map(map_id)
	if grid == null:
		push_error("Registry has no grid for map %d" % map_id)
		return false
	var bounds := CityMapRules.bounds_for(map_id)
	var canonical_spawn := CityMapRules.default_spawn(map_id)
	if (
		validator.call(map_id, bounds.position - Vector2i.ONE)
		or validator.call(map_id, bounds.end)
	):
		push_error("Map %d did not fail closed outside its global bounds" % map_id)
		return false
	if not validator.call(map_id, canonical_spawn):
		push_error("Map %d canonical Town spawn is not walkable: %s" % [map_id, canonical_spawn])
		return false
	if (
		registry.flags_at_global(map_id, bounds.position)
		!= grid.flags_at_cell(0, 0)
		or registry.flags_at_global(map_id, bounds.end - Vector2i.ONE)
		!= grid.flags_at_cell(grid.width - 1, grid.height - 1)
	):
		push_error("Map %d global boundary translation is off by one" % map_id)
		return false

	var walkable_cell := Vector2i(-1, -1)
	var blocked_cell := Vector2i(-1, -1)
	for cell_y in range(grid.height):
		for cell_x in range(grid.width):
			if walkable_cell.x < 0 and grid.is_walkable_cell(cell_x, cell_y):
				walkable_cell = Vector2i(cell_x, cell_y)
			if blocked_cell.x < 0 and grid.is_blocked_cell(cell_x, cell_y):
				blocked_cell = Vector2i(cell_x, cell_y)
			if walkable_cell.x >= 0 and blocked_cell.x >= 0:
				break
		if walkable_cell.x >= 0 and blocked_cell.x >= 0:
			break
	if walkable_cell.x < 0 or blocked_cell.x < 0:
		push_error("Map %d lacks a walkable or blocked fixture cell" % map_id)
		return false

	var walkable_global := _cell_center_global(grid, bounds, walkable_cell)
	var blocked_global := _cell_center_global(grid, bounds, blocked_cell)
	if not validator.call(map_id, walkable_global):
		push_error("Map %d local/global walkable translation failed" % map_id)
		return false
	if validator.call(map_id, blocked_global):
		push_error("Map %d local/global blocked translation failed" % map_id)
		return false
	if (
		registry.flags_at_global(map_id, walkable_global)
		!= grid.flags_at_cell(walkable_cell.x, walkable_cell.y)
		or registry.flags_at_global(map_id, blocked_global)
		!= grid.flags_at_cell(blocked_cell.x, blocked_cell.y)
	):
		push_error("Map %d global flag lookup differs from local grid" % map_id)
		return false
	print(
		"METIN2_COLLISION_MAP_QUERY_OK map_id=%d walkable_cell=%s blocked_cell=%s"
		% [map_id, walkable_cell, blocked_cell]
	)
	return true


func _cell_center_global(grid, bounds: Rect2i, cell: Vector2i) -> Vector2i:
	var half_cell: int = grid.cell_size_source_units / 2
	return (
		bounds.position
		+ cell * grid.cell_size_source_units
		+ Vector2i(half_cell, half_cell)
	)


func _parse_options(arguments: PackedStringArray) -> Dictionary:
	var result := {}
	for argument in arguments:
		if not argument.begins_with("--") or not "=" in argument:
			continue
		var separator := argument.find("=")
		result[argument.substr(2, separator - 2)] = argument.substr(separator + 1)
	return result
