extends Node3D

const CORE_SIDE := 129
const CELLS_PER_TILE := 128

var manifest: Dictionary = {}
var loaded_tiles := 0


func load_map(content_root: String, map_name: String, build_mesh: bool) -> int:
	var map_root := content_root.path_join(map_name)
	var manifest_path := map_root.path_join("terrain_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.READ)
	if manifest_file == null:
		push_error("Cannot open terrain manifest: %s" % manifest_path)
		return FileAccess.get_open_error()

	var parsed = JSON.parse_string(manifest_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid terrain manifest JSON: %s" % manifest_path)
		return ERR_PARSE_ERROR
	manifest = parsed

	var validation_error := _validate_manifest(manifest, map_name)
	if validation_error != OK:
		return validation_error

	var coordinates: Dictionary = manifest["coordinates"]
	var heightfield: Dictionary = manifest["heightfield"]
	var map_size_meters: Array = coordinates["map_size_meters"]
	var cell_size_meters := float(coordinates["cell_size_meters"])
	var sample_to_meters := float(coordinates["sample_to_meters"])
	var map_width_meters := float(map_size_meters[0])
	var map_height_meters := float(map_size_meters[1])
	var atlas_path := map_root.path_join(str(heightfield.get("path", "")))
	var atlas_result := _read_r16(
		atlas_path,
		int(heightfield.get("width", 0)),
		int(heightfield.get("height", 0)),
		str(heightfield.get("sha256", "")),
	)
	if atlas_result["error"] != OK:
		return atlas_result["error"]

	for tile_variant in manifest["tiles"]:
		if typeof(tile_variant) != TYPE_DICTIONARY:
			push_error("Invalid tile entry in %s" % manifest_path)
			return ERR_INVALID_DATA
		var tile: Dictionary = tile_variant
		var converted: Dictionary = tile.get("converted", {})
		var tile_path := map_root.path_join(str(converted.get("path", "")))
		var expected_hash := str(converted.get("sha256", ""))
		var samples_result := _read_r16(
			tile_path,
			int(converted.get("width", 0)),
			int(converted.get("height", 0)),
			expected_hash,
		)
		if samples_result["error"] != OK:
			return samples_result["error"]
		if build_mesh:
			var tile_mesh := _build_tile_mesh(
				str(tile["tile"]),
				atlas_result["samples"],
				int(heightfield["width"]),
				int(heightfield["height"]),
				cell_size_meters,
				sample_to_meters,
				map_width_meters,
				map_height_meters,
			)
			add_child(tile_mesh)
		loaded_tiles += 1

	var seams: Dictionary = heightfield.get("seams", {})
	print(
		"METIN2_TERRAIN_OK map=%s tiles=%d mesh=%s seam_differences=%d"
		% [
			map_name,
			loaded_tiles,
			build_mesh,
			int(seams.get("mismatch_samples", 0)),
		]
	)
	return OK


func _validate_manifest(data: Dictionary, expected_map_name: String) -> int:
	if int(data.get("schema_version", 0)) != 1:
		push_error("Unsupported terrain manifest schema")
		return ERR_INVALID_DATA
	if not data.has("source") or not data.has("coordinates"):
		push_error("Terrain manifest is missing source or coordinates")
		return ERR_INVALID_DATA
	if not data.has("heightfield") or not data.has("tiles"):
		push_error("Terrain manifest is missing heightfield or tiles")
		return ERR_INVALID_DATA

	var source: Dictionary = data["source"]
	var city_map: Dictionary = source.get("city_map", {})
	if str(city_map.get("map_name", "")) != expected_map_name:
		push_error("Terrain manifest map name does not match %s" % expected_map_name)
		return ERR_INVALID_DATA
	var map_size: Array = data["coordinates"].get("map_size_tiles", [])
	if map_size.size() != 2:
		push_error("Terrain manifest has invalid map_size_tiles")
		return ERR_INVALID_DATA
	var expected_tiles := int(map_size[0]) * int(map_size[1])
	if data["tiles"].size() != expected_tiles:
		push_error(
			"Terrain manifest expected %d tiles, found %d"
			% [expected_tiles, data["tiles"].size()]
		)
		return ERR_INVALID_DATA
	return OK


func _read_r16(
	path: String,
	width: int,
	height: int,
	expected_hash: String,
) -> Dictionary:
	if width <= 0 or height <= 0:
		push_error("Invalid R16 dimensions for %s: %dx%d" % [path, width, height])
		return {"error": ERR_INVALID_DATA}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Cannot open R16 tile: %s" % path)
		return {"error": FileAccess.get_open_error()}
	var bytes := file.get_buffer(file.get_length())
	var expected_bytes := width * height * 2
	if bytes.size() != expected_bytes:
		push_error(
			"Unexpected R16 size for %s: %d, expected %d"
			% [path, bytes.size(), expected_bytes]
		)
		return {"error": ERR_FILE_CORRUPT}
	if not expected_hash.is_empty() and FileAccess.get_sha256(path) != expected_hash:
		push_error("R16 checksum mismatch: %s" % path)
		return {"error": ERR_FILE_CORRUPT}

	var samples := PackedInt32Array()
	samples.resize(width * height)
	for index in range(samples.size()):
		var byte_index := index * 2
		samples[index] = int(bytes[byte_index]) | (int(bytes[byte_index + 1]) << 8)
	return {"error": OK, "samples": samples}


func _build_tile_mesh(
	tile_name: String,
	atlas_samples: PackedInt32Array,
	atlas_width: int,
	atlas_height: int,
	cell_size_meters: float,
	sample_to_meters: float,
	map_width_meters: float,
	map_height_meters: float,
) -> MeshInstance3D:
	var tile_x := int(tile_name.substr(0, 3))
	var tile_y := int(tile_name.substr(3, 3))
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	vertices.resize(CORE_SIDE * CORE_SIDE)
	normals.resize(CORE_SIDE * CORE_SIDE)
	uvs.resize(CORE_SIDE * CORE_SIDE)

	for local_y in range(CORE_SIDE):
		for local_x in range(CORE_SIDE):
			var index := local_y * CORE_SIDE + local_x
			var source_x := tile_x * CELLS_PER_TILE + local_x
			var source_y := tile_y * CELLS_PER_TILE + local_y
			var atlas_index := source_y * atlas_width + source_x
			var world_x := source_x * cell_size_meters - map_width_meters * 0.5
			var world_z := -(source_y * cell_size_meters - map_height_meters * 0.5)
			vertices[index] = Vector3(
				world_x,
				atlas_samples[atlas_index] * sample_to_meters,
				world_z,
			)
			uvs[index] = Vector2(
				float(local_x) / CELLS_PER_TILE,
				float(local_y) / CELLS_PER_TILE,
			)

			var left_x := maxi(source_x - 1, 0)
			var right_x := mini(source_x + 1, atlas_width - 1)
			var previous_source_y := maxi(source_y - 1, 0)
			var next_source_y := mini(source_y + 1, atlas_height - 1)
			var left := atlas_samples[source_y * atlas_width + left_x]
			var right := atlas_samples[source_y * atlas_width + right_x]
			var previous_y := atlas_samples[previous_source_y * atlas_width + source_x]
			var next_y := atlas_samples[next_source_y * atlas_width + source_x]
			normals[index] = Vector3(
				(left - right) * sample_to_meters,
				2.0 * cell_size_meters,
				(next_y - previous_y) * sample_to_meters,
			).normalized()

	var indices := PackedInt32Array()
	indices.resize(CELLS_PER_TILE * CELLS_PER_TILE * 6)
	var write_index := 0
	for local_y in range(CELLS_PER_TILE):
		for local_x in range(CELLS_PER_TILE):
			var top_left := local_y * CORE_SIDE + local_x
			var top_right := top_left + 1
			var bottom_left := top_left + CORE_SIDE
			var bottom_right := bottom_left + 1
			indices[write_index] = top_left
			indices[write_index + 1] = bottom_left
			indices[write_index + 2] = top_right
			indices[write_index + 3] = top_right
			indices[write_index + 4] = bottom_left
			indices[write_index + 5] = bottom_right
			write_index += 6

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var array_mesh := ArrayMesh.new()
	array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.29, 0.43, 0.20)
	material.roughness = 0.95
	array_mesh.surface_set_material(0, material)

	var instance := MeshInstance3D.new()
	instance.name = "Terrain_%s" % tile_name
	instance.mesh = array_mesh
	return instance
