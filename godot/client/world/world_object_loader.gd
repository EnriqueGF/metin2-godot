class_name WorldObjectLoader
extends Node3D

const SCHEMA_VERSION := 1

var manifest: Dictionary = {}
var placeholder_count := 0


func load_map(content_root: String, map_name: String, build_visuals := true) -> int:
	var manifest_path := content_root.path_join(map_name).path_join("objects_manifest.json")
	var source := FileAccess.open(manifest_path, FileAccess.READ)
	if source == null:
		push_error("Cannot open object manifest: %s" % manifest_path)
		return FileAccess.get_open_error()
	var parsed: Variant = JSON.parse_string(source.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid object manifest JSON: %s" % manifest_path)
		return ERR_PARSE_ERROR
	return load_manifest_data(parsed, map_name, build_visuals)


func load_manifest_data(data: Dictionary, expected_map_name: String, build_visuals: bool) -> int:
	clear_loaded_objects()
	var validation_error := validate_manifest(data, expected_map_name)
	if validation_error != OK:
		return validation_error
	manifest = data
	placeholder_count = data["instances"].size()
	if build_visuals:
		_build_explicit_placeholders(data["instances"])
	print(
		"METIN2_OBJECTS_OK map=%s instances=%d placeholders=%d visuals=%s"
		% [expected_map_name, data["instances"].size(), placeholder_count, build_visuals]
	)
	return OK


func validate_manifest(data: Dictionary, expected_map_name: String) -> int:
	if int(data.get("schema_version", 0)) != SCHEMA_VERSION:
		push_error("Unsupported object manifest schema")
		return ERR_INVALID_DATA
	if not data.has("source") or not data.has("summary"):
		push_error("Object manifest is missing source or summary")
		return ERR_INVALID_DATA
	if not data.has("catalog") or not data.has("instances"):
		push_error("Object manifest is missing catalog or instances")
		return ERR_INVALID_DATA
	if typeof(data["catalog"]) != TYPE_ARRAY or typeof(data["instances"]) != TYPE_ARRAY:
		push_error("Object manifest catalog/instances must be arrays")
		return ERR_INVALID_DATA

	var source: Dictionary = data["source"]
	var city_map: Dictionary = source.get("city_map", {})
	if str(city_map.get("map_name", "")) != expected_map_name:
		push_error("Object manifest map name does not match %s" % expected_map_name)
		return ERR_INVALID_DATA
	var summary: Dictionary = data["summary"]
	if int(summary.get("instances", -1)) != data["instances"].size():
		push_error("Object manifest summary count does not match instances")
		return ERR_INVALID_DATA

	var catalog_crcs: Dictionary = {}
	for entry_variant: Variant in data["catalog"]:
		if typeof(entry_variant) != TYPE_DICTIONARY:
			push_error("Object catalog contains a non-dictionary entry")
			return ERR_INVALID_DATA
		var entry: Dictionary = entry_variant
		var crc := int(entry.get("crc", -1))
		if crc < 0 or catalog_crcs.has(crc):
			push_error("Object catalog contains invalid or duplicate CRC %d" % crc)
			return ERR_INVALID_DATA
		catalog_crcs[crc] = true

	var seen_ids: Dictionary = {}
	for instance_variant: Variant in data["instances"]:
		if typeof(instance_variant) != TYPE_DICTIONARY:
			push_error("Object manifest contains a non-dictionary instance")
			return ERR_INVALID_DATA
		var instance: Dictionary = instance_variant
		var stable_id := str(instance.get("id", ""))
		var crc := int(instance.get("crc", -1))
		var position: Array = instance.get("godot_position_meters", [])
		if stable_id.is_empty() or seen_ids.has(stable_id):
			push_error("Object manifest contains an empty or duplicate stable ID")
			return ERR_INVALID_DATA
		if not catalog_crcs.has(crc):
			push_error("Object instance %s references absent CRC %d" % [stable_id, crc])
			return ERR_INVALID_DATA
		if position.size() != 3:
			push_error("Object instance %s has an invalid position" % stable_id)
			return ERR_INVALID_DATA
		for component: Variant in position:
			if not is_finite(float(component)):
				push_error("Object instance %s has a non-finite position" % stable_id)
				return ERR_INVALID_DATA
		seen_ids[stable_id] = true
	return OK


func clear_loaded_objects() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.free()
	manifest = {}
	placeholder_count = 0


func _build_explicit_placeholders(instances: Array) -> void:
	var grouped: Dictionary = {}
	for instance_variant: Variant in instances:
		var instance: Dictionary = instance_variant
		var property_type := str(instance.get("property_type", "Unknown"))
		if not grouped.has(property_type):
			grouped[property_type] = []
		grouped[property_type].append(instance)

	var types: Array = grouped.keys()
	types.sort()
	for property_type_variant: Variant in types:
		var property_type := str(property_type_variant)
		var type_instances: Array = grouped[property_type]
		var multi_mesh := MultiMesh.new()
		multi_mesh.transform_format = MultiMesh.TRANSFORM_3D
		multi_mesh.use_colors = true
		multi_mesh.mesh = _placeholder_mesh(property_type)
		multi_mesh.instance_count = type_instances.size()
		var vertical_offset := _placeholder_height(property_type) * 0.5

		for index in range(type_instances.size()):
			var item: Dictionary = type_instances[index]
			var source_position: Array = item["godot_position_meters"]
			var rotations: Array = item.get(
				"source_rotation_yaw_pitch_roll_degrees", [0.0, 0.0, 0.0]
			)
			var heading := float(rotations[2]) if rotations.size() == 3 else 0.0
			var transform := Transform3D(
				Basis(Vector3.UP, deg_to_rad(heading)),
				Vector3(
					float(source_position[0]),
					float(source_position[1]) + vertical_offset,
					float(source_position[2]),
				)
			)
			multi_mesh.set_instance_transform(index, transform)
			multi_mesh.set_instance_color(index, _placeholder_color(property_type))

		var visible_group := MultiMeshInstance3D.new()
		visible_group.name = "TEMP_%s_%d" % [property_type, type_instances.size()]
		visible_group.set_meta("migration_placeholder", true)
		visible_group.set_meta(
			"rotation_note",
			"Raw source roll is used as provisional Godot yaw pending golden comparison",
		)
		visible_group.multimesh = multi_mesh
		add_child(visible_group)


func _placeholder_mesh(property_type: String) -> Mesh:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	match property_type.to_lower():
		"tree":
			var tree := CylinderMesh.new()
			tree.top_radius = 0.35
			tree.bottom_radius = 0.65
			tree.height = _placeholder_height(property_type)
			tree.material = material
			return tree
		"effect":
			var effect := SphereMesh.new()
			effect.radius = 0.8
			effect.height = _placeholder_height(property_type)
			effect.material = material
			return effect
		_:
			var building := BoxMesh.new()
			building.size = Vector3(4.0, _placeholder_height(property_type), 4.0)
			building.material = material
			return building


func _placeholder_height(property_type: String) -> float:
	match property_type.to_lower():
		"tree":
			return 5.0
		"effect":
			return 1.6
		_:
			return 4.0


func _placeholder_color(property_type: String) -> Color:
	match property_type.to_lower():
		"tree":
			return Color(0.20, 0.95, 0.80, 1.0)
		"effect":
			return Color(1.0, 0.25, 0.85, 1.0)
		_:
			return Color(1.0, 0.55, 0.15, 1.0)
