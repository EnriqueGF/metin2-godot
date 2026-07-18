class_name WorldObjectLoader
extends Node3D

const SCHEMA_VERSION := 1
const RUNTIME_INDEX_SCHEMA := "metin2.city_runtime_asset_index"
const RUNTIME_INDEX_SCHEMA_VERSION := 1
const RUNTIME_TRANSFORM_POLICY := "raw_granny_rigid_v1"
const SOURCE_UNITS_PER_METER := 100.0

var manifest: Dictionary = {}
var placeholder_count := 0
var real_visual_count := 0
var loaded_asset_count := 0
var mapped_asset_count := 0
var total_instance_count := 0
var runtime_index_present := false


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

	var index_path := content_root.get_base_dir().path_join("city-assets/index.json")
	if not FileAccess.file_exists(index_path):
		return load_manifest_data(parsed, map_name, build_visuals)
	var index_source := FileAccess.open(index_path, FileAccess.READ)
	if index_source == null:
		push_error("Cannot open City runtime asset index: %s" % index_path)
		return FileAccess.get_open_error()
	var parsed_index: Variant = JSON.parse_string(index_source.get_as_text())
	if typeof(parsed_index) != TYPE_DICTIONARY:
		push_error("Invalid City runtime asset index JSON: %s" % index_path)
		return ERR_PARSE_ERROR
	return load_manifest_data(
		parsed,
		map_name,
		build_visuals,
		parsed_index,
		index_path.get_base_dir(),
		FileAccess.get_sha256(manifest_path).to_lower(),
	)


func load_manifest_data(
	data: Dictionary,
	expected_map_name: String,
	build_visuals: bool,
	runtime_index: Variant = null,
	runtime_index_base_path := "",
	runtime_manifest_sha256 := "",
) -> int:
	clear_loaded_objects()
	var validation_error := validate_manifest(data, expected_map_name)
	if validation_error != OK:
		return validation_error

	var assets_by_resource: Dictionary = {}
	var has_runtime_index := typeof(runtime_index) != TYPE_NIL
	if has_runtime_index:
		if typeof(runtime_index) != TYPE_DICTIONARY:
			push_error("City runtime asset index root must be a dictionary")
			return ERR_INVALID_DATA
		var index_result := _validate_runtime_index(
			runtime_index,
			expected_map_name,
			runtime_manifest_sha256,
			data["instances"].size(),
		)
		if int(index_result["error"]) != OK:
			return int(index_result["error"])
		assets_by_resource = index_result["assets_by_resource"]

	var partition := _partition_instances(
		data,
		assets_by_resource,
		runtime_index_base_path,
	)
	if int(partition["error"]) != OK:
		return int(partition["error"])

	manifest = data
	runtime_index_present = has_runtime_index
	total_instance_count = data["instances"].size()
	placeholder_count = partition["placeholders"].size()
	real_visual_count = total_instance_count - placeholder_count
	mapped_asset_count = partition["runtime_groups"].size()
	if build_visuals:
		var build_error := _build_runtime_assets(partition["runtime_groups"])
		if build_error != OK:
			clear_loaded_objects()
			return build_error
		_build_explicit_placeholders(partition["placeholders"])
	print(
		(
			"METIN2_OBJECTS_OK map=%s instances=%d real=%d placeholders=%d "
			+ "mapped_assets=%d loaded_assets=%d visuals=%s"
		)
		% [
			expected_map_name,
			total_instance_count,
			real_visual_count,
			placeholder_count,
			mapped_asset_count,
			loaded_asset_count,
			build_visuals,
		]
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
	if typeof(data["source"]) != TYPE_DICTIONARY or typeof(data["summary"]) != TYPE_DICTIONARY:
		push_error("Object manifest source/summary must be dictionaries")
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
		var crc_result := _uint32_value(entry.get("crc"))
		if int(crc_result["error"]) != OK:
			push_error("Object catalog contains an invalid CRC")
			return ERR_INVALID_DATA
		var crc: int = crc_result["value"]
		if catalog_crcs.has(crc):
			push_error("Object catalog contains duplicate CRC %d" % crc)
			return ERR_INVALID_DATA
		var selected_resource: Variant = entry.get("selected_resource")
		if typeof(selected_resource) != TYPE_NIL and typeof(selected_resource) != TYPE_STRING:
			push_error("Object catalog CRC %d has an invalid selected resource" % crc)
			return ERR_INVALID_DATA
		catalog_crcs[crc] = true

	var seen_ids: Dictionary = {}
	for instance_variant: Variant in data["instances"]:
		if typeof(instance_variant) != TYPE_DICTIONARY:
			push_error("Object manifest contains a non-dictionary instance")
			return ERR_INVALID_DATA
		var instance: Dictionary = instance_variant
		var stable_id := str(instance.get("id", ""))
		var crc_result := _uint32_value(instance.get("crc"))
		if int(crc_result["error"]) != OK:
			push_error("Object instance %s has an invalid CRC" % stable_id)
			return ERR_INVALID_DATA
		var crc: int = crc_result["value"]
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
		var rotations: Array = instance.get(
			"source_rotation_yaw_pitch_roll_degrees", []
		)
		if rotations.size() != 3:
			push_error("Object instance %s has an invalid rotation" % stable_id)
			return ERR_INVALID_DATA
		for component: Variant in rotations:
			if not is_finite(float(component)):
				push_error("Object instance %s has a non-finite rotation" % stable_id)
				return ERR_INVALID_DATA
		seen_ids[stable_id] = true
	return OK


func clear_loaded_objects() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.free()
	manifest = {}
	placeholder_count = 0
	real_visual_count = 0
	loaded_asset_count = 0
	mapped_asset_count = 0
	total_instance_count = 0
	runtime_index_present = false


func _validate_runtime_index(
	index: Dictionary,
	expected_map_name: String,
	expected_manifest_sha256: String,
	expected_instance_count: int,
) -> Dictionary:
	if str(index.get("schema", "")) != RUNTIME_INDEX_SCHEMA:
		push_error("Unsupported City runtime asset index schema")
		return {"error": ERR_INVALID_DATA}
	if int(index.get("schema_version", 0)) != RUNTIME_INDEX_SCHEMA_VERSION:
		push_error("Unsupported City runtime asset index schema version")
		return {"error": ERR_INVALID_DATA}
	if typeof(index.get("coordinate_policy")) != TYPE_DICTIONARY:
		push_error("City runtime asset index coordinate policy must be a dictionary")
		return {"error": ERR_INVALID_DATA}
	var policy: Dictionary = index["coordinate_policy"]
	if str(policy.get("id", "")) != RUNTIME_TRANSFORM_POLICY:
		push_error("Unsupported City runtime asset transform policy")
		return {"error": ERR_INVALID_DATA}
	if int(policy.get("source_units_per_meter", 0)) != int(SOURCE_UNITS_PER_METER):
		push_error("City runtime asset index has an unsupported unit scale")
		return {"error": ERR_INVALID_DATA}
	if typeof(index.get("assets")) != TYPE_ARRAY:
		push_error("City runtime asset index assets must be an array")
		return {"error": ERR_INVALID_DATA}
	var assets: Array = index["assets"]
	if typeof(index.get("summary")) != TYPE_DICTIONARY:
		push_error("City runtime asset index summary must be a dictionary")
		return {"error": ERR_INVALID_DATA}
	var summary: Dictionary = index["summary"]
	if int(summary.get("assets", -1)) != assets.size():
		push_error("City runtime asset index asset summary mismatch")
		return {"error": ERR_INVALID_DATA}
	if typeof(index.get("source_manifests")) != TYPE_ARRAY:
		push_error("City runtime asset index has no source manifest integrity records")
		return {"error": ERR_INVALID_DATA}
	var source_manifests: Array = index["source_manifests"]
	if source_manifests.is_empty():
		push_error("City runtime asset index source manifest list is empty")
		return {"error": ERR_INVALID_DATA}
	var seen_maps: Dictionary = {}
	var source_instance_total := 0
	var expected_source_found := false
	for source_variant: Variant in source_manifests:
		if typeof(source_variant) != TYPE_DICTIONARY:
			push_error("City runtime asset index has an invalid source manifest record")
			return {"error": ERR_INVALID_DATA}
		var source_record: Dictionary = source_variant
		var source_map := str(source_record.get("map_name", ""))
		var source_hash := str(source_record.get("sha256", "")).to_lower()
		var source_instances := int(source_record.get("instances", -1))
		if (
			source_map.is_empty()
			or seen_maps.has(source_map)
			or not _is_sha256(source_hash)
			or source_instances < 0
		):
			push_error("City runtime asset index source manifest record is invalid")
			return {"error": ERR_INVALID_DATA}
		seen_maps[source_map] = true
		source_instance_total += source_instances
		if source_map == expected_map_name:
			expected_source_found = true
			if source_instances != expected_instance_count:
				push_error("City runtime asset index is stale for %s" % expected_map_name)
				return {"error": ERR_INVALID_DATA}
			if (
				not expected_manifest_sha256.is_empty()
				and source_hash != expected_manifest_sha256.to_lower()
			):
				push_error("City runtime asset index manifest hash is stale for %s" % expected_map_name)
				return {"error": ERR_FILE_CORRUPT}
	if not expected_source_found:
		push_error("City runtime asset index does not cover %s" % expected_map_name)
		return {"error": ERR_INVALID_DATA}
	if (
		int(summary.get("maps", -1)) != seen_maps.size()
		or int(summary.get("object_instances", -1)) != source_instance_total
	):
		push_error("City runtime asset index source manifest summary mismatch")
		return {"error": ERR_INVALID_DATA}

	var assets_by_resource: Dictionary = {}
	var ids: Dictionary = {}
	var crc_resources: Dictionary = {}
	for asset_variant: Variant in assets:
		if typeof(asset_variant) != TYPE_DICTIONARY:
			push_error("City runtime asset index contains a non-dictionary asset")
			return {"error": ERR_INVALID_DATA}
		var asset: Dictionary = asset_variant
		var asset_id := str(asset.get("id", ""))
		var resource := str(asset.get("resource", ""))
		if asset_id.is_empty() or ids.has(asset_id):
			push_error("City runtime asset index contains an empty or duplicate asset ID")
			return {"error": ERR_INVALID_DATA}
		if resource.is_empty() or resource != _normalize_resource(resource):
			push_error("City runtime asset index contains a non-canonical resource")
			return {"error": ERR_INVALID_DATA}
		if assets_by_resource.has(resource):
			push_error("City runtime asset index contains a duplicate resource")
			return {"error": ERR_INVALID_DATA}
		if typeof(asset.get("crcs")) != TYPE_ARRAY or asset["crcs"].is_empty():
			push_error("City runtime asset %s has no CRCs" % asset_id)
			return {"error": ERR_INVALID_DATA}
		var asset_crcs: Dictionary = {}
		for crc_variant: Variant in asset["crcs"]:
			var crc_result := _uint32_value(crc_variant)
			if int(crc_result["error"]) != OK:
				push_error("City runtime asset %s has an invalid CRC" % asset_id)
				return {"error": ERR_INVALID_DATA}
			var crc: int = crc_result["value"]
			if asset_crcs.has(crc) or crc_resources.has(crc):
				push_error("City runtime asset index contains a duplicate CRC %d" % crc)
				return {"error": ERR_INVALID_DATA}
			asset_crcs[crc] = true
			crc_resources[crc] = resource
		ids[asset_id] = true
		assets_by_resource[resource] = asset
	return {"error": OK, "assets_by_resource": assets_by_resource}


func _partition_instances(
	data: Dictionary,
	assets_by_resource: Dictionary,
	index_base_path: String,
) -> Dictionary:
	var resolved_by_crc: Dictionary = {}
	var validated_by_resource: Dictionary = {}
	for catalog_variant: Variant in data["catalog"]:
		var catalog_entry: Dictionary = catalog_variant
		var crc := int(catalog_entry["crc"])
		var resource := _normalize_resource(str(catalog_entry.get("selected_resource", "")))
		if resource.is_empty() or not assets_by_resource.has(resource):
			continue
		var asset: Dictionary = assets_by_resource[resource]
		if not _asset_has_crc(asset, crc):
			push_error(
				"Mapped City resource %s does not authorize catalog CRC %d" % [resource, crc]
			)
			return {"error": ERR_INVALID_DATA}
		if not validated_by_resource.has(resource):
			var asset_result := _validate_runtime_asset(asset, index_base_path)
			if int(asset_result["error"]) != OK:
				return {"error": int(asset_result["error"])}
			validated_by_resource[resource] = asset_result["asset"]
		resolved_by_crc[crc] = validated_by_resource[resource]

	var placeholders: Array = []
	var runtime_groups: Dictionary = {}
	for instance_variant: Variant in data["instances"]:
		var instance: Dictionary = instance_variant
		var crc := int(instance["crc"])
		if not resolved_by_crc.has(crc):
			placeholders.append(instance)
			continue
		var asset: Dictionary = resolved_by_crc[crc]
		var resource := str(asset["resource"])
		if not runtime_groups.has(resource):
			runtime_groups[resource] = {"asset": asset, "instances": []}
		var group: Dictionary = runtime_groups[resource]
		var group_instances: Array = group["instances"]
		group_instances.append(instance)
		group["instances"] = group_instances
		runtime_groups[resource] = group
	return {
		"error": OK,
		"placeholders": placeholders,
		"runtime_groups": runtime_groups,
	}


func _validate_runtime_asset(asset: Dictionary, index_base_path: String) -> Dictionary:
	var asset_id := str(asset.get("id", ""))
	if index_base_path.is_empty():
		push_error("Mapped City runtime asset %s has no index base path" % asset_id)
		return {"error": ERR_INVALID_DATA}
	var glb_result := _resolve_index_asset_path(
		index_base_path,
		str(asset.get("glb_path", "")),
		"GLB",
		asset_id,
	)
	if int(glb_result["error"]) != OK:
		return glb_result
	var metadata_result := _resolve_index_asset_path(
		index_base_path,
		str(asset.get("metadata_path", "")),
		"metadata",
		asset_id,
	)
	if int(metadata_result["error"]) != OK:
		return metadata_result

	var glb_path := str(glb_result["path"])
	var metadata_path := str(metadata_result["path"])
	var glb_hash := str(asset.get("glb_sha256", "")).to_lower()
	var metadata_hash := str(asset.get("metadata_sha256", "")).to_lower()
	if not _is_sha256(glb_hash) or FileAccess.get_sha256(glb_path).to_lower() != glb_hash:
		push_error("Mapped City runtime asset %s has an invalid GLB hash" % asset_id)
		return {"error": ERR_FILE_CORRUPT}
	if (
		not _is_sha256(metadata_hash)
		or FileAccess.get_sha256(metadata_path).to_lower() != metadata_hash
	):
		push_error("Mapped City runtime asset %s has an invalid metadata hash" % asset_id)
		return {"error": ERR_FILE_CORRUPT}

	if typeof(asset.get("model")) != TYPE_DICTIONARY:
		push_error("Mapped City runtime asset %s has an invalid model" % asset_id)
		return {"error": ERR_INVALID_DATA}
	var model: Dictionary = asset["model"]
	var transform_result := _initial_placement_transform(model.get("initial_placement", {}))
	if int(transform_result["error"]) != OK:
		push_error("Mapped City runtime asset %s has an invalid initial placement" % asset_id)
		return {"error": ERR_INVALID_DATA}
	var validated := asset.duplicate(true)
	validated["_glb_absolute_path"] = glb_path
	validated["_initial_transform"] = transform_result["transform"]
	return {"error": OK, "asset": validated}


func _resolve_index_asset_path(
	index_base_path: String,
	raw_path: String,
	kind: String,
	asset_id: String,
) -> Dictionary:
	if raw_path.is_empty() or raw_path.is_absolute_path() or raw_path.contains("://"):
		push_error("Mapped City runtime asset %s has an invalid %s path" % [asset_id, kind])
		return {"error": ERR_INVALID_DATA}
	var base_path := ProjectSettings.globalize_path(index_base_path).simplify_path()
	var generated_root := base_path.get_base_dir()
	var resolved := base_path.path_join(raw_path).simplify_path()
	if resolved != generated_root and not resolved.begins_with(generated_root + "/"):
		push_error("Mapped City runtime asset %s escapes generated/ via %s" % [asset_id, kind])
		return {"error": ERR_INVALID_DATA}
	if not FileAccess.file_exists(resolved):
		push_error("Mapped City runtime asset %s is missing %s: %s" % [asset_id, kind, resolved])
		return {"error": ERR_FILE_NOT_FOUND}
	return {"error": OK, "path": resolved}


func _initial_placement_transform(placement_variant: Variant) -> Dictionary:
	if typeof(placement_variant) != TYPE_DICTIONARY:
		return {"error": ERR_INVALID_DATA}
	var placement: Dictionary = placement_variant
	var flags_result := _uint32_value(placement.get("flags"))
	if int(flags_result["error"]) != OK:
		return {"error": ERR_INVALID_DATA}
	var flags: int = flags_result["value"]
	if flags & ~7:
		return {"error": ERR_INVALID_DATA}
	var position_result := _finite_vector(placement.get("position"), 3)
	var orientation_result := _finite_vector(placement.get("orientation"), 4)
	if int(position_result["error"]) != OK or int(orientation_result["error"]) != OK:
		return {"error": ERR_INVALID_DATA}
	if not _is_identity_scale_shear(placement.get("scale_shear")):
		return {"error": ERR_INVALID_DATA}

	var basis := Basis.IDENTITY
	var orientation: Array = orientation_result["values"]
	if flags & 2:
		var quaternion := Quaternion(
			float(orientation[0]),
			float(orientation[1]),
			float(orientation[2]),
			float(orientation[3]),
		)
		if quaternion.length_squared() <= 0.000000000001:
			return {"error": ERR_INVALID_DATA}
		basis = Basis(quaternion.normalized())
	var origin := Vector3.ZERO
	var position: Array = position_result["values"]
	if flags & 1:
		origin = Vector3(float(position[0]), float(position[1]), float(position[2]))
	return {"error": OK, "transform": Transform3D(basis, origin)}


func _build_runtime_assets(runtime_groups: Dictionary) -> int:
	var resources: Array = runtime_groups.keys()
	resources.sort()
	for resource_variant: Variant in resources:
		var resource := str(resource_variant)
		var group: Dictionary = runtime_groups[resource]
		var asset: Dictionary = group["asset"]
		var instances: Array = group["instances"]
		var parts_result := _load_glb_mesh_parts(str(asset["_glb_absolute_path"]))
		if int(parts_result["error"]) != OK:
			push_error("Mapped City runtime asset %s could not be loaded" % asset["id"])
			return int(parts_result["error"])
		loaded_asset_count += 1
		var parts: Array = parts_result["parts"]
		for part_index in parts.size():
			var part: Dictionary = parts[part_index]
			var multi_mesh := MultiMesh.new()
			multi_mesh.transform_format = MultiMesh.TRANSFORM_3D
			multi_mesh.mesh = part["mesh"]
			multi_mesh.instance_count = instances.size()
			for instance_index in instances.size():
				var instance: Dictionary = instances[instance_index]
				var transform := _compose_runtime_transform(
					instance,
					asset["_initial_transform"],
					part["transform"],
				)
				multi_mesh.set_instance_transform(instance_index, transform)

			var visible_group := MultiMeshInstance3D.new()
			visible_group.name = "ASSET_%s_%02d_%d" % [asset["id"], part_index, instances.size()]
			visible_group.set_meta("runtime_asset", true)
			visible_group.set_meta("selected_resource", resource)
			visible_group.set_meta("glb_sha256", asset["glb_sha256"])
			visible_group.set_meta("transform_policy", RUNTIME_TRANSFORM_POLICY)
			visible_group.multimesh = multi_mesh
			add_child(visible_group)
	return OK


func _load_glb_mesh_parts(path: String) -> Dictionary:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(path, state)
	if error != OK:
		push_error("Cannot import mapped City GLB %s: %d" % [path, error])
		return {"error": error}
	var scene := document.generate_scene(state)
	if scene == null:
		push_error("Mapped City GLB did not generate a scene: %s" % path)
		return {"error": ERR_PARSE_ERROR}
	var parts: Array = []
	_collect_mesh_parts(scene, Transform3D.IDENTITY, parts)
	scene.free()
	if parts.is_empty():
		push_error("Mapped City GLB contains no mesh instances: %s" % path)
		return {"error": ERR_INVALID_DATA}
	return {"error": OK, "parts": parts}


func _collect_mesh_parts(node: Node, parent_transform: Transform3D, parts: Array) -> void:
	var accumulated := parent_transform
	if node is Node3D:
		accumulated *= (node as Node3D).transform
	if node is MeshInstance3D:
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh != null:
			parts.append({"mesh": mesh_instance.mesh, "transform": accumulated})
	for child: Node in node.get_children():
		_collect_mesh_parts(child, accumulated, parts)


func _instance_area_transform(instance: Dictionary) -> Transform3D:
	var source_position: Array = instance["godot_position_meters"]
	var rotations: Array = instance["source_rotation_yaw_pitch_roll_degrees"]
	return Transform3D(
		Basis(Vector3.UP, deg_to_rad(float(rotations[2]))),
		Vector3(
			float(source_position[0]),
			float(source_position[1]),
			float(source_position[2]),
		),
	)


func _compose_runtime_transform(
	instance: Dictionary,
	initial_placement: Transform3D,
	glb_local: Transform3D,
) -> Transform3D:
	return (
		_instance_area_transform(instance)
		* _raw_granny_to_godot_transform()
		* initial_placement
		* glb_local
	)


func _raw_granny_to_godot_transform() -> Transform3D:
	# Granny is Z-up, +Y-forward and uses 100 source units per metre.
	# Raw (x, y, z) therefore becomes Godot (x, z, -y), then metres.
	var basis := Basis(
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 1.0, 0.0),
	)
	basis = basis.scaled(Vector3.ONE / SOURCE_UNITS_PER_METER)
	return Transform3D(basis, Vector3.ZERO)


func _asset_has_crc(asset: Dictionary, expected_crc: int) -> bool:
	for crc_variant: Variant in asset.get("crcs", []):
		var result := _uint32_value(crc_variant)
		if int(result["error"]) == OK and int(result["value"]) == expected_crc:
			return true
	return false


func _uint32_value(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return {"error": ERR_INVALID_DATA}
	var numeric := float(value)
	if not is_finite(numeric) or numeric < 0.0 or numeric > 4294967295.0:
		return {"error": ERR_INVALID_DATA}
	if numeric != floor(numeric):
		return {"error": ERR_INVALID_DATA}
	return {"error": OK, "value": int(numeric)}


func _finite_vector(value: Variant, expected_size: int) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() != expected_size:
		return {"error": ERR_INVALID_DATA}
	var values: Array = value
	for component: Variant in values:
		if (typeof(component) != TYPE_INT and typeof(component) != TYPE_FLOAT) or not is_finite(
			float(component)
		):
			return {"error": ERR_INVALID_DATA}
	return {"error": OK, "values": values}


func _is_identity_scale_shear(value: Variant) -> bool:
	if typeof(value) != TYPE_ARRAY or value.size() != 3:
		return false
	var matrix: Array = value
	for row_index in 3:
		var row_result := _finite_vector(matrix[row_index], 3)
		if int(row_result["error"]) != OK:
			return false
		var row: Array = row_result["values"]
		for column_index in 3:
			var expected := 1.0 if row_index == column_index else 0.0
			if not is_equal_approx(float(row[column_index]), expected):
				return false
	return true


func _is_sha256(value: String) -> bool:
	if value.length() != 64:
		return false
	for character in value:
		if not str(character).to_lower() in "0123456789abcdef":
			return false
	return true


func _normalize_resource(value: String) -> String:
	var normalized := value.strip_edges().replace("\\", "/").to_lower()
	while normalized.contains("//"):
		normalized = normalized.replace("//", "/")
	var parts: PackedStringArray = []
	for part: String in normalized.split("/", false):
		if part == "." or part.is_empty():
			continue
		if part == "..":
			return ""
		parts.append(part)
	return "/".join(parts)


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
		if property_type.to_lower() == "effect":
			_add_effect_substitutes(type_instances)
			continue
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
		if property_type.to_lower() == "tree":
			_add_tree_canopy_group(property_type, type_instances)


func _add_effect_substitutes(type_instances: Array) -> void:
	# Sustitutos registrados de los efectos MSE: fuego, puertas de viaje y
	# hojas al viento como partículas GPU. La paridad exacta de partículas MSE
	# sigue siendo deuda; esto elimina las esferas rosas conservando el
	# significado de cada efecto.
	var crc_resource: Dictionary = {}
	for entry_variant: Variant in manifest.get("catalog", []):
		if typeof(entry_variant) == TYPE_DICTIONARY:
			var entry: Dictionary = entry_variant
			crc_resource[int(entry.get("crc", -1))] = str(
				entry.get("selected_resource", "")
			)
	for instance_variant: Variant in type_instances:
		var instance: Dictionary = instance_variant
		var source_position: Array = instance["godot_position_meters"]
		var origin := Vector3(
			float(source_position[0]),
			float(source_position[1]),
			float(source_position[2]),
		)
		var resource := str(crc_resource.get(int(instance.get("crc", -1)), ""))
		var effect := Node3D.new()
		effect.name = "TEMP_effect_%s" % str(instance.get("id", "fx"))
		effect.set_meta("migration_placeholder", true)
		effect.set_meta("mse_resource", resource)
		effect.position = origin
		add_child(effect)
		var basename := resource.get_file().to_lower()
		if basename.contains("warpgate"):
			_build_warp_effect(effect)
		elif basename.contains("fire") or basename.contains("charcoal") \
				or basename.contains("campfire"):
			_build_fire_effect(effect)
		elif basename.contains("fall"):
			_build_falling_leaves_effect(effect)
		else:
			_build_fire_effect(effect)


func _particle_quad(size: float, color: Color) -> QuadMesh:
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	material.vertex_color_use_as_albedo = true
	material.albedo_color = color
	quad.material = material
	return quad


func _build_fire_effect(parent: Node3D) -> void:
	var particles := GPUParticles3D.new()
	particles.amount = 24
	particles.lifetime = 0.9
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 8.0
	process.initial_velocity_min = 0.8
	process.initial_velocity_max = 1.6
	process.gravity = Vector3(0.0, 0.6, 0.0)
	process.scale_min = 0.5
	process.scale_max = 1.1
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.14
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([
		Color(1.0, 0.85, 0.35, 0.9),
		Color(1.0, 0.4, 0.08, 0.7),
		Color(0.4, 0.08, 0.02, 0.0),
	])
	ramp.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	var ramp_texture := GradientTexture1D.new()
	ramp_texture.gradient = ramp
	process.color_ramp = ramp_texture
	particles.process_material = process
	particles.draw_pass_1 = _particle_quad(0.34, Color.WHITE)
	parent.add_child(particles)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.6, 0.25)
	light.light_energy = 1.5
	light.omni_range = 7.0
	light.position = Vector3(0.0, 0.7, 0.0)
	parent.add_child(light)


func _build_warp_effect(parent: Node3D) -> void:
	var particles := GPUParticles3D.new()
	particles.amount = 48
	particles.lifetime = 1.8
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.0, 1.0, 0.0)
	process.spread = 4.0
	process.initial_velocity_min = 0.5
	process.initial_velocity_max = 1.0
	process.gravity = Vector3.ZERO
	process.tangential_accel_min = 2.4
	process.tangential_accel_max = 3.2
	process.scale_min = 0.5
	process.scale_max = 0.9
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	process.emission_ring_axis = Vector3(0.0, 1.0, 0.0)
	process.emission_ring_radius = 1.2
	process.emission_ring_inner_radius = 0.9
	process.emission_ring_height = 0.2
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([
		Color(0.45, 0.75, 1.0, 0.85),
		Color(0.25, 0.45, 1.0, 0.55),
		Color(0.1, 0.15, 0.6, 0.0),
	])
	ramp.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	var ramp_texture := GradientTexture1D.new()
	ramp_texture.gradient = ramp
	process.color_ramp = ramp_texture
	particles.process_material = process
	particles.draw_pass_1 = _particle_quad(0.3, Color.WHITE)
	parent.add_child(particles)
	var light := OmniLight3D.new()
	light.light_color = Color(0.45, 0.65, 1.0)
	light.light_energy = 1.2
	light.omni_range = 6.0
	light.position = Vector3(0.0, 1.2, 0.0)
	parent.add_child(light)


func _build_falling_leaves_effect(parent: Node3D) -> void:
	var particles := GPUParticles3D.new()
	particles.amount = 14
	particles.lifetime = 6.0
	particles.position = Vector3(0.0, 4.0, 0.0)
	var process := ParticleProcessMaterial.new()
	process.direction = Vector3(0.2, -1.0, 0.1)
	process.spread = 25.0
	process.initial_velocity_min = 0.2
	process.initial_velocity_max = 0.5
	process.gravity = Vector3(0.0, -0.35, 0.0)
	process.scale_min = 0.4
	process.scale_max = 0.7
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(2.5, 0.2, 2.5)
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([
		Color(0.55, 0.5, 0.2, 0.9),
		Color(0.45, 0.35, 0.12, 0.0),
	])
	ramp.offsets = PackedFloat32Array([0.0, 1.0])
	var ramp_texture := GradientTexture1D.new()
	ramp_texture.gradient = ramp
	process.color_ramp = ramp_texture
	particles.process_material = process
	particles.draw_pass_1 = _particle_quad(0.16, Color.WHITE)
	parent.add_child(particles)


func _add_tree_canopy_group(property_type: String, type_instances: Array) -> void:
	# Sustituto registrado de vegetación SPT: tronco + copa hasta que exista
	# un pipeline SpeedTree real. Sigue siendo un placeholder explícito.
	var canopy_mesh := SphereMesh.new()
	canopy_mesh.radius = 1.7
	canopy_mesh.height = 3.1
	var canopy_material := StandardMaterial3D.new()
	canopy_material.vertex_color_use_as_albedo = true
	canopy_material.roughness = 1.0
	canopy_mesh.material = canopy_material
	var multi_mesh := MultiMesh.new()
	multi_mesh.transform_format = MultiMesh.TRANSFORM_3D
	multi_mesh.use_colors = true
	multi_mesh.mesh = canopy_mesh
	multi_mesh.instance_count = type_instances.size()
	for index in range(type_instances.size()):
		var item: Dictionary = type_instances[index]
		var source_position: Array = item["godot_position_meters"]
		var crc := int(item.get("crc", 0))
		var scale := 0.8 + 0.4 * float(crc % 11) / 10.0
		var transform := Transform3D(
			Basis.IDENTITY.scaled(Vector3.ONE * scale),
			Vector3(
				float(source_position[0]),
				float(source_position[1]) + 2.2 + 1.4 * scale,
				float(source_position[2]),
			)
		)
		multi_mesh.set_instance_transform(index, transform)
		var green_shift := 0.05 * float(crc % 7) / 6.0
		multi_mesh.set_instance_color(
			index, Color(0.15 + green_shift, 0.40 - green_shift * 0.5, 0.13, 1.0)
		)
	var canopy_group := MultiMeshInstance3D.new()
	canopy_group.name = "TEMP_%s_canopy_%d" % [property_type, type_instances.size()]
	canopy_group.set_meta("migration_placeholder", true)
	canopy_group.multimesh = multi_mesh
	add_child(canopy_group)


func _placeholder_mesh(property_type: String) -> Mesh:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	match property_type.to_lower():
		"tree":
			var tree := CylinderMesh.new()
			tree.top_radius = 0.14
			tree.bottom_radius = 0.30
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
			return 2.6
		"effect":
			return 1.6
		_:
			return 4.0


func _placeholder_color(property_type: String) -> Color:
	match property_type.to_lower():
		"tree":
			return Color(0.40, 0.29, 0.18, 1.0)
		"effect":
			return Color(1.0, 0.25, 0.85, 1.0)
		_:
			return Color(1.0, 0.55, 0.15, 1.0)
