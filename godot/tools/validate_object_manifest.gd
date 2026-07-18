extends SceneTree

const WorldObjectLoader = preload("res://client/world/world_object_loader.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3:
		fail(
			"uso: godot --headless --path godot --script "
			+ "res://tools/validate_object_manifest.gd -- CONTENT_ROOT MAP [--build-visuals]",
			64,
		)
		return
	var build_visuals := args.size() == 3 and args[2] == "--build-visuals"
	if args.size() == 3 and not build_visuals:
		fail("tercer argumento desconocido: %s" % args[2], 64)
		return
	var content_root := ProjectSettings.globalize_path(args[0]).simplify_path()
	var map_name := args[1]
	var loader := WorldObjectLoader.new()
	root.add_child(loader)
	var error := loader.load_map(content_root, map_name, build_visuals)
	if error != OK:
		fail("object manifest validation failed with error %d" % error, 65)
		return
	print(
		"METIN2_OBJECT_MANIFEST_OK map=%s instances=%d real=%d placeholders=%d visuals=%s"
		% [
			map_name,
			loader.total_instance_count,
			loader.real_visual_count,
			loader.placeholder_count,
			build_visuals,
		]
	)
	quit(0)


func fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
