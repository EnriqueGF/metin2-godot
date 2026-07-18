extends SceneTree

const CollisionGrid = preload("res://shared/world/collision_grid.gd")


func _init() -> void:
	var options := _parse_options(OS.get_cmdline_user_args())
	var content_root := str(options.get("collision-content-root", ""))
	var map_name := str(options.get("collision-map", ""))
	if content_root.is_empty() or map_name.is_empty():
		push_error(
			"Expected --collision-content-root=<path> and --collision-map=<name>"
		)
		quit(2)
		return

	var grid = CollisionGrid.new()
	var error: int = grid.load_map(content_root, map_name)
	if error != OK:
		quit(error)
		return
	if grid.flags_at_cell(-1, 0) != CollisionGrid.INVALID_FLAGS:
		push_error("Out-of-bounds collision query did not fail closed")
		quit(3)
		return
	if grid.is_walkable_cell(-1, 0):
		push_error("Out-of-bounds collision query was considered walkable")
		quit(3)
		return

	var center_flags: int = grid.flags_at_godot_position(Vector3.ZERO)
	if center_flags == CollisionGrid.INVALID_FLAGS:
		push_error("Centered Godot coordinate did not map into the collision grid")
		quit(3)
		return
	print(
		(
			"METIN2_COLLISION_QUERY_OK map=%s center_flags=%d walkable=%s "
			+ "block=%s water=%s banpk=%s"
		)
		% [
			map_name,
			center_flags,
			grid.is_walkable_at_godot_position(Vector3.ZERO),
			grid.is_blocked_at_godot_position(Vector3.ZERO),
			grid.is_water_at_godot_position(Vector3.ZERO),
			grid.is_banpk_at_godot_position(Vector3.ZERO),
		]
	)
	quit(0)


func _parse_options(arguments: PackedStringArray) -> Dictionary:
	var result := {}
	for argument in arguments:
		if not argument.begins_with("--") or not "=" in argument:
			continue
		var separator := argument.find("=")
		result[argument.substr(2, separator - 2)] = argument.substr(separator + 1)
	return result
