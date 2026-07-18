extends Node3D

const CORE_SIDE := 129
const CELLS_PER_TILE := 128
const SPLAT_SHADER := preload("res://client/terrain/terrain_splat.gdshader")

var manifest: Dictionary = {}
var loaded_tiles := 0
var splat_layers_active := false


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

	var splat_material: Material = null
	if build_mesh:
		var splat_result := _build_splat_material(
			map_root, map_width_meters, map_height_meters
		)
		if int(splat_result.get("error", OK)) != OK:
			return int(splat_result["error"])
		splat_material = splat_result.get("material")
		splat_layers_active = splat_material != null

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
				splat_material,
			)
			add_child(tile_mesh)
		loaded_tiles += 1

	var water_strips := 0
	if build_mesh:
		water_strips = _build_water(map_root)

	var seams: Dictionary = heightfield.get("seams", {})
	print(
		"METIN2_TERRAIN_OK map=%s tiles=%d mesh=%s splat=%s water=%d seam_differences=%d"
		% [
			map_name,
			loaded_tiles,
			build_mesh,
			splat_layers_active,
			water_strips,
			int(seams.get("mismatch_samples", 0)),
		]
	)
	return OK


func _build_water(map_root: String) -> int:
	var water_path := map_root.path_join("water.json")
	var water_file := FileAccess.open(water_path, FileAccess.READ)
	if water_file == null:
		push_warning("METIN2_WATER_MISSING root=%s" % map_root)
		return 0
	var parsed: Variant = JSON.parse_string(water_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("water.json inválido: %s" % water_path)
		return 0
	var document: Dictionary = parsed
	if str(document.get("schema", "")) != "metin2.city_water":
		push_error("schema de agua no soportado: %s" % water_path)
		return 0
	var strips: Array = document.get("strips", [])
	if strips.is_empty():
		return 0

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for strip_variant: Variant in strips:
		var strip: Dictionary = strip_variant
		var x0 := float(strip.get("x0", 0.0))
		var x1 := float(strip.get("x1", 0.0))
		var z_near := float(strip.get("z_near", 0.0))
		var z_far := float(strip.get("z_far", 0.0))
		var height := float(strip.get("height", 0.0))
		var base := vertices.size()
		vertices.append(Vector3(x0, height, z_near))
		vertices.append(Vector3(x1, height, z_near))
		vertices.append(Vector3(x1, height, z_far))
		vertices.append(Vector3(x0, height, z_far))
		for _corner in 4:
			normals.append(Vector3.UP)
		uvs.append(Vector2(x0 * 0.25, z_near * 0.25))
		uvs.append(Vector2(x1 * 0.25, z_near * 0.25))
		uvs.append(Vector2(x1 * 0.25, z_far * 0.25))
		uvs.append(Vector2(x0 * 0.25, z_far * 0.25))
		indices.append_array(PackedInt32Array([
			base, base + 2, base + 1, base, base + 3, base + 2,
		]))

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.16, 0.34, 0.48, 0.62)
	material.metallic = 0.25
	material.roughness = 0.08
	material.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	mesh.surface_set_material(0, material)
	var instance := MeshInstance3D.new()
	instance.name = "Water"
	instance.mesh = mesh
	add_child(instance)
	return strips.size()


func _build_splat_material(
	map_root: String,
	map_width_meters: float,
	map_height_meters: float,
) -> Dictionary:
	var layers_path := map_root.path_join("terrain_layers/terrain_layers.json")
	var layers_file := FileAccess.open(layers_path, FileAccess.READ)
	if layers_file == null:
		# Sustituto visible y registrado: terreno plano verde hasta que
		# prepare_alpha_content genere las capas.
		push_warning(
			"METIN2_TERRAIN_LAYERS_MISSING root=%s; usando terreno plano" % map_root
		)
		return {"error": OK, "material": null}
	var parsed: Variant = JSON.parse_string(layers_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("terrain_layers.json inválido: %s" % layers_path)
		return {"error": ERR_PARSE_ERROR}
	var layers: Dictionary = parsed
	if str(layers.get("schema", "")) != "metin2.city_terrain_layers":
		push_error("schema de terrain_layers no soportado: %s" % layers_path)
		return {"error": ERR_INVALID_DATA}
	var layers_root := map_root.path_join("terrain_layers")

	var indices_record: Dictionary = layers.get("tile_indices", {})
	var indices_image := _load_verified_image(
		layers_root, indices_record, "tile_indices"
	)
	if indices_image == null:
		return {"error": ERR_FILE_CORRUPT}
	var shadow_record: Dictionary = layers.get("shadowmap", {})
	var shadow_image := _load_verified_image(layers_root, shadow_record, "shadowmap")
	if shadow_image == null:
		return {"error": ERR_FILE_CORRUPT}

	var textureset: Dictionary = layers.get("textureset", {})
	var texture_records: Array = textureset.get("textures", [])
	if texture_records.is_empty():
		push_error("terrain_layers sin texturas: %s" % layers_path)
		return {"error": ERR_INVALID_DATA}
	var images: Array[Image] = []
	var scales := PackedFloat32Array()
	scales.resize(33)
	scales.fill(1.0)
	var reference_size := Vector2i.ZERO
	for record_variant: Variant in texture_records:
		var record: Dictionary = record_variant
		var image := _load_verified_image(layers_root, record, "texture")
		if image == null:
			return {"error": ERR_FILE_CORRUPT}
		image.convert(Image.FORMAT_RGB8)
		if reference_size == Vector2i.ZERO:
			reference_size = image.get_size()
		elif image.get_size() != reference_size:
			image.resize(
				reference_size.x, reference_size.y, Image.INTERPOLATE_LANCZOS
			)
		image.generate_mipmaps()
		images.append(image)
		var texture_index := int(record.get("index", 0))
		if texture_index >= 1 and texture_index < scales.size():
			scales[texture_index] = maxf(0.05, float(record.get("u_scale", 1.0)))

	var texture_array := Texture2DArray.new()
	var array_error := texture_array.create_from_images(images)
	if array_error != OK:
		push_error("No se pudo crear el array de texturas de terreno: %d" % array_error)
		return {"error": array_error}

	var material := ShaderMaterial.new()
	material.shader = SPLAT_SHADER
	material.set_shader_parameter("albedo_textures", texture_array)
	material.set_shader_parameter(
		"tile_indices", ImageTexture.create_from_image(indices_image)
	)
	material.set_shader_parameter(
		"shadow_map", ImageTexture.create_from_image(shadow_image)
	)
	material.set_shader_parameter(
		"map_size_meters", Vector2(map_width_meters, map_height_meters)
	)
	material.set_shader_parameter("texture_count", texture_records.size())
	material.set_shader_parameter("uv_scales", scales)
	return {"error": OK, "material": material}


func _load_verified_image(
	layers_root: String, record: Dictionary, label: String
) -> Image:
	var relative := str(record.get("path", record.get("output", "")))
	if relative.is_empty():
		push_error("terrain_layers: entrada %s sin ruta" % label)
		return null
	var absolute := layers_root.path_join(relative)
	var expected_hash := str(record.get("sha256", record.get("output_sha256", "")))
	if expected_hash.is_empty() or FileAccess.get_sha256(absolute) != expected_hash:
		push_error("terrain_layers: hash inválido para %s (%s)" % [label, absolute])
		return null
	var image := Image.new()
	if image.load(absolute) != OK:
		push_error("terrain_layers: imagen ilegible para %s (%s)" % [label, absolute])
		return null
	return image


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
	splat_material: Material = null,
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

	if splat_material != null:
		array_mesh.surface_set_material(0, splat_material)
	else:
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.29, 0.43, 0.20)
		material.roughness = 0.95
		array_mesh.surface_set_material(0, material)

	var instance := MeshInstance3D.new()
	instance.name = "Terrain_%s" % tile_name
	instance.mesh = array_mesh
	return instance
