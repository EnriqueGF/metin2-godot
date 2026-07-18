extends SceneTree

const INDEX_SCHEMA := "metin2.city_runtime_asset_index"
const WorldObjectLoader = preload("res://client/world/world_object_loader.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 1 or args.size() > 2:
		fail(
			"uso: godot --headless --path godot --script "
			+ "res://tools/validate_city_runtime_assets.gd -- CONTENT_ROOT [--build-visuals]",
			64,
		)
		return
	var build_visuals := args.size() == 2 and args[1] == "--build-visuals"
	if args.size() == 2 and not build_visuals:
		fail("segundo argumento desconocido: %s" % args[1], 64)
		return

	var content_root := ProjectSettings.globalize_path(args[0]).simplify_path()
	var index_path := content_root.get_base_dir().path_join("city-assets/index.json")
	var index_source := FileAccess.open(index_path, FileAccess.READ)
	if index_source == null:
		fail("índice City inexistente: %s" % index_path, 66)
		return
	var parsed: Variant = JSON.parse_string(index_source.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		fail("índice City no es JSON válido", 65)
		return
	var index: Dictionary = parsed
	if str(index.get("schema", "")) != INDEX_SCHEMA:
		fail("schema de índice City no soportado", 65)
		return
	var summary: Dictionary = index.get("summary", {})
	var expected_by_map: Dictionary = summary.get("mapped_placements_by_map", {})
	if expected_by_map.is_empty():
		fail("el índice City no declara mapas", 65)
		return

	var source_counts: Dictionary = {}
	var source_manifests: Array = index.get("source_manifests", [])
	for source_variant: Variant in source_manifests:
		if typeof(source_variant) != TYPE_DICTIONARY:
			fail("entrada source_manifests inválida", 65)
			return
		var source: Dictionary = source_variant
		var map_name := str(source.get("map_name", ""))
		if map_name.is_empty() or source_counts.has(map_name):
			fail("mapa fuente vacío o duplicado", 65)
			return
		source_counts[map_name] = int(source.get("instances", -1))
	if source_counts.size() != expected_by_map.size():
		fail("conteo de mapas fuente no coincide con el resumen", 65)
		return

	var map_names: Array = expected_by_map.keys()
	map_names.sort()
	var loader := WorldObjectLoader.new()
	root.add_child(loader)
	var total_instances := 0
	var total_real := 0
	var total_placeholders := 0
	for map_variant: Variant in map_names:
		var map_name := str(map_variant)
		if not source_counts.has(map_name):
			fail("el resumen referencia un mapa sin manifiesto: %s" % map_name, 65)
			return
		var error := loader.load_map(content_root, map_name, build_visuals)
		if error != OK:
			fail("falló el puente runtime para %s: error %d" % [map_name, error], 65)
			return
		if loader.total_instance_count != int(source_counts[map_name]):
			fail("conteo total inesperado para %s" % map_name, 65)
			return
		if loader.real_visual_count != int(expected_by_map[map_name]):
			fail("conteo convertido inesperado para %s" % map_name, 65)
			return
		if loader.real_visual_count + loader.placeholder_count != loader.total_instance_count:
			fail("partición real/placeholder incompleta para %s" % map_name, 65)
			return
		total_instances += loader.total_instance_count
		total_real += loader.real_visual_count
		total_placeholders += loader.placeholder_count

	if total_instances != int(summary.get("object_instances", -1)):
		fail("conteo City total no coincide con el índice", 65)
		return
	if total_real != int(summary.get("mapped_placements", -1)):
		fail("conteo City convertido no coincide con el índice", 65)
		return
	if total_placeholders != int(summary.get("placeholder_placements", -1)):
		fail("conteo City placeholder no coincide con el índice", 65)
		return

	print(
		(
			"METIN2_CITY_RUNTIME_ASSETS_OK maps=%d instances=%d real=%d "
			+ "placeholders=%d visuals=%s"
		)
		% [map_names.size(), total_instances, total_real, total_placeholders, build_visuals]
	)
	quit(0)


func fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
