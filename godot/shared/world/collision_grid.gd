class_name Metin2CollisionGrid
extends RefCounted

## Lector estricto del contrato generado por convert_city_attributes.py.
##
## Conserva el raster uint32 como bytes y decodifica solo la celda consultada.
## Las coordenadas de fuente son locales al mapa; la variante Godot aplica el
## mismo centrado e inversión de Z que terrain_map_loader.gd.

const SCHEMA := "metin2.city_collision"
const SCHEMA_VERSION := 1
const ENCODING := "uint32_le_row_major"
const INVALID_FLAGS := -1

const FLAG_BLOCK := 1 << 0
const FLAG_WATER := 1 << 1
const FLAG_BANPK := 1 << 2
const FLAG_OBJECT := 1 << 7
const WALKABLE_CLEAR_MASK := FLAG_BLOCK | FLAG_OBJECT

var manifest: Dictionary = {}
var width := 0
var height := 0
var cell_size_source_units := 0
var cell_size_meters := 0.0
var map_size_meters := Vector2.ZERO

var _cells := PackedByteArray()


func load_map(content_root: String, map_name: String) -> int:
	_reset()
	var map_root := content_root.path_join(map_name)
	var manifest_path := map_root.path_join("collision_manifest.json")
	var manifest_file := FileAccess.open(manifest_path, FileAccess.READ)
	if manifest_file == null:
		push_error("Cannot open collision manifest: %s" % manifest_path)
		return FileAccess.get_open_error()

	var parsed = JSON.parse_string(manifest_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid collision manifest JSON: %s" % manifest_path)
		return ERR_PARSE_ERROR
	var data: Dictionary = parsed
	var validation_error := _validate_manifest(data, map_name)
	if validation_error != OK:
		return validation_error

	var coordinates: Dictionary = data["coordinates"]
	var server_coordinates: Dictionary = coordinates["server_grid"]
	var size_values: Array = coordinates["map_size_meters"]
	var outputs: Dictionary = data["grid_outputs"]
	var grid: Dictionary = outputs["server_authoritative"]
	width = int(grid["width"])
	height = int(grid["height"])
	cell_size_source_units = int(server_coordinates["cell_size_source_units"])
	cell_size_meters = float(server_coordinates["cell_size_meters"])
	map_size_meters = Vector2(float(size_values[0]), float(size_values[1]))

	var relative_grid_path := str(grid["path"])
	var grid_path := map_root.path_join(relative_grid_path)
	var grid_file := FileAccess.open(grid_path, FileAccess.READ)
	if grid_file == null:
		push_error("Cannot open collision grid: %s" % grid_path)
		_reset()
		return FileAccess.get_open_error()
	var expected_bytes := width * height * 4
	if grid_file.get_length() != expected_bytes:
		push_error(
			"Unexpected collision grid size for %s: %d, expected %d"
			% [grid_path, grid_file.get_length(), expected_bytes]
		)
		_reset()
		return ERR_FILE_CORRUPT
	_cells = grid_file.get_buffer(expected_bytes)
	var expected_hash := str(grid["sha256"])
	var hashing := HashingContext.new()
	if (
		hashing.start(HashingContext.HASH_SHA256) != OK
		or hashing.update(_cells) != OK
		or hashing.finish().hex_encode() != expected_hash
	):
		push_error("Collision grid checksum mismatch: %s" % grid_path)
		_reset()
		return ERR_FILE_CORRUPT

	manifest = data
	print(
		"METIN2_COLLISION_OK map=%s cells=%dx%d cell_m=%.3f sha256=%s"
		% [map_name, width, height, cell_size_meters, expected_hash]
	)
	return OK


func is_loaded() -> bool:
	return not _cells.is_empty() and width > 0 and height > 0


func flags_at_cell(cell_x: int, cell_y: int) -> int:
	if cell_x < 0 or cell_y < 0 or cell_x >= width or cell_y >= height:
		return INVALID_FLAGS
	var byte_index := (cell_y * width + cell_x) * 4
	return (
		int(_cells[byte_index])
		| (int(_cells[byte_index + 1]) << 8)
		| (int(_cells[byte_index + 2]) << 16)
		| (int(_cells[byte_index + 3]) << 24)
	)


func flags_at_source_meters(source_x_meters: float, source_y_meters: float) -> int:
	if cell_size_meters <= 0.0:
		return INVALID_FLAGS
	var cell_x := int(floor(source_x_meters / cell_size_meters))
	var cell_y := int(floor(source_y_meters / cell_size_meters))
	return flags_at_cell(cell_x, cell_y)


func flags_at_godot_position(position: Vector3) -> int:
	var source_x_meters := position.x + map_size_meters.x * 0.5
	var source_y_meters := map_size_meters.y * 0.5 - position.z
	return flags_at_source_meters(source_x_meters, source_y_meters)


func is_blocked_cell(cell_x: int, cell_y: int) -> bool:
	return _has_flag(flags_at_cell(cell_x, cell_y), FLAG_BLOCK)


func is_water_cell(cell_x: int, cell_y: int) -> bool:
	return _has_flag(flags_at_cell(cell_x, cell_y), FLAG_WATER)


func is_banpk_cell(cell_x: int, cell_y: int) -> bool:
	return _has_flag(flags_at_cell(cell_x, cell_y), FLAG_BANPK)


func is_walkable_cell(cell_x: int, cell_y: int) -> bool:
	var flags := flags_at_cell(cell_x, cell_y)
	return flags != INVALID_FLAGS and (flags & WALKABLE_CLEAR_MASK) == 0


func is_blocked_at_godot_position(position: Vector3) -> bool:
	return _has_flag(flags_at_godot_position(position), FLAG_BLOCK)


func is_water_at_godot_position(position: Vector3) -> bool:
	return _has_flag(flags_at_godot_position(position), FLAG_WATER)


func is_banpk_at_godot_position(position: Vector3) -> bool:
	return _has_flag(flags_at_godot_position(position), FLAG_BANPK)


func is_walkable_at_godot_position(position: Vector3) -> bool:
	var flags := flags_at_godot_position(position)
	return flags != INVALID_FLAGS and (flags & WALKABLE_CLEAR_MASK) == 0


func _has_flag(flags: int, flag: int) -> bool:
	return flags != INVALID_FLAGS and (flags & flag) != 0


func _validate_manifest(data: Dictionary, expected_map_name: String) -> int:
	if str(data.get("schema", "")) != SCHEMA:
		push_error("Unsupported collision manifest schema")
		return ERR_INVALID_DATA
	if int(data.get("schema_version", 0)) != SCHEMA_VERSION:
		push_error("Unsupported collision manifest schema version")
		return ERR_INVALID_DATA
	for required_key in [
		"source",
		"coordinates",
		"query_semantics",
		"grid_outputs",
		"comparison",
	]:
		if not data.has(required_key) or typeof(data[required_key]) != TYPE_DICTIONARY:
			push_error("Collision manifest is missing %s" % required_key)
			return ERR_INVALID_DATA

	var source: Dictionary = data["source"]
	var city_map = source.get("city_map", {})
	if typeof(city_map) != TYPE_DICTIONARY:
		push_error("Collision manifest has invalid city_map metadata")
		return ERR_INVALID_DATA
	if str(city_map.get("map_name", "")) != expected_map_name:
		push_error("Collision manifest map name does not match %s" % expected_map_name)
		return ERR_INVALID_DATA

	var comparison: Dictionary = data["comparison"]
	if not bool(comparison.get("strict_pass", false)):
		push_error("Collision manifest did not pass client/server parity")
		return ERR_INVALID_DATA

	var coordinates: Dictionary = data["coordinates"]
	var size_values = coordinates.get("map_size_meters", [])
	var server_coordinates = coordinates.get("server_grid", {})
	var source_units_per_meter := int(coordinates.get("source_units_per_meter", 0))
	if (
		typeof(size_values) != TYPE_ARRAY
		or size_values.size() != 2
		or typeof(server_coordinates) != TYPE_DICTIONARY
		or source_units_per_meter <= 0
		or int(server_coordinates.get("cell_size_source_units", 0)) <= 0
		or float(server_coordinates.get("cell_size_meters", 0.0)) <= 0.0
	):
		push_error("Collision manifest has invalid coordinate metadata")
		return ERR_INVALID_DATA

	var semantics: Dictionary = data["query_semantics"]
	var flags = semantics.get("flags", {})
	if typeof(flags) != TYPE_DICTIONARY:
		push_error("Collision manifest has invalid flag metadata")
		return ERR_INVALID_DATA
	if (
		int(flags.get("block", -1)) != FLAG_BLOCK
		or int(flags.get("water", -1)) != FLAG_WATER
		or int(flags.get("banpk", -1)) != FLAG_BANPK
		or int(flags.get("object", -1)) != FLAG_OBJECT
		or int(semantics.get("walkable_clear_mask", -1)) != WALKABLE_CLEAR_MASK
	):
		push_error("Collision manifest flag contract differs from runtime")
		return ERR_INVALID_DATA

	var outputs: Dictionary = data["grid_outputs"]
	var grid = outputs.get("server_authoritative", {})
	if typeof(grid) != TYPE_DICTIONARY:
		push_error("Collision manifest is missing the authoritative server grid")
		return ERR_INVALID_DATA
	var grid_width := int(grid.get("width", 0))
	var grid_height := int(grid.get("height", 0))
	var expected_bytes := grid_width * grid_height * 4
	var grid_path := str(grid.get("path", ""))
	if (
		str(grid.get("encoding", "")) != ENCODING
		or grid_width <= 0
		or grid_height <= 0
		or int(grid.get("cell_count", 0)) != grid_width * grid_height
		or int(grid.get("bytes", 0)) != expected_bytes
		or str(grid.get("sha256", "")).length() != 64
		or grid_path.is_empty()
		or grid_path.is_absolute_path()
		or ".." in grid_path.split("/")
	):
		push_error("Collision manifest has an invalid authoritative grid")
		return ERR_INVALID_DATA

	var cell_meters := float(server_coordinates["cell_size_meters"])
	var cell_source_units := int(server_coordinates["cell_size_source_units"])
	if (
		not is_equal_approx(
			float(cell_source_units) / float(source_units_per_meter),
			cell_meters
		)
		or
		not is_equal_approx(grid_width * cell_meters, float(size_values[0]))
		or not is_equal_approx(grid_height * cell_meters, float(size_values[1]))
	):
		push_error("Collision grid dimensions do not cover the declared map size")
		return ERR_INVALID_DATA
	return OK


func _reset() -> void:
	manifest = {}
	width = 0
	height = 0
	cell_size_source_units = 0
	cell_size_meters = 0.0
	map_size_meters = Vector2.ZERO
	_cells = PackedByteArray()
