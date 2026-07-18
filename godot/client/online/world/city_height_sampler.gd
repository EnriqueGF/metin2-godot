class_name CityHeightSampler
extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const CitySourceTransform = preload("res://client/online/world/source_transform.gd")

var map_id := 0
var width := 0
var height := 0
var cell_source_units := 0.0
var sample_to_meters := 0.0
var samples := PackedInt32Array()


func load_map(content_root: String, new_map_id: int) -> int:
	clear()
	var map_name := CitySourceTransform.map_name_for(new_map_id)
	if map_name.is_empty():
		return ERR_INVALID_PARAMETER
	var map_root := content_root.path_join(map_name)
	var manifest_path := map_root.path_join("terrain_manifest.json")
	var source := FileAccess.open(manifest_path, FileAccess.READ)
	if source == null:
		return FileAccess.get_open_error()
	var parsed: Variant = JSON.parse_string(source.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return ERR_PARSE_ERROR
	var manifest: Dictionary = parsed
	var source_map: Dictionary = manifest.get("source", {}).get("city_map", {})
	if str(source_map.get("map_name", "")) != map_name:
		return ERR_INVALID_DATA
	var coordinates: Dictionary = manifest.get("coordinates", {})
	var heightfield: Dictionary = manifest.get("heightfield", {})
	width = int(heightfield.get("width", 0))
	height = int(heightfield.get("height", 0))
	cell_source_units = float(coordinates.get("cell_size_meters", 0.0)) * 100.0
	sample_to_meters = float(coordinates.get("sample_to_meters", 0.0))
	if width <= 1 or height <= 1 or cell_source_units <= 0.0 or sample_to_meters <= 0.0:
		clear()
		return ERR_INVALID_DATA
	var atlas_path := map_root.path_join(str(heightfield.get("path", "")))
	var atlas := FileAccess.open(atlas_path, FileAccess.READ)
	if atlas == null:
		clear()
		return FileAccess.get_open_error()
	var bytes := atlas.get_buffer(atlas.get_length())
	if bytes.size() != width * height * 2:
		clear()
		return ERR_FILE_CORRUPT
	var expected_hash := str(heightfield.get("sha256", ""))
	if not expected_hash.is_empty() and FileAccess.get_sha256(atlas_path) != expected_hash:
		clear()
		return ERR_FILE_CORRUPT
	samples.resize(width * height)
	for index in range(samples.size()):
		var byte_index := index * 2
		samples[index] = int(bytes[byte_index]) | (int(bytes[byte_index + 1]) << 8)
	map_id = new_map_id
	return OK


func sample_source_global(source_position: Vector2i) -> float:
	if map_id == 0 or samples.is_empty() or not CityMapRules.contains(map_id, source_position):
		return NAN
	var bounds := CityMapRules.bounds_for(map_id)
	var grid_x := float(source_position.x - bounds.position.x) / cell_source_units
	var grid_y := float(source_position.y - bounds.position.y) / cell_source_units
	grid_x = clampf(grid_x, 0.0, float(width - 1))
	grid_y = clampf(grid_y, 0.0, float(height - 1))
	var x0 := floori(grid_x)
	var y0 := floori(grid_y)
	var x1 := mini(x0 + 1, width - 1)
	var y1 := mini(y0 + 1, height - 1)
	var x_weight := grid_x - float(x0)
	var y_weight := grid_y - float(y0)
	var top := lerpf(float(_sample(x0, y0)), float(_sample(x1, y0)), x_weight)
	var bottom := lerpf(float(_sample(x0, y1)), float(_sample(x1, y1)), x_weight)
	return lerpf(top, bottom, y_weight) * sample_to_meters


func clear() -> void:
	map_id = 0
	width = 0
	height = 0
	cell_source_units = 0.0
	sample_to_meters = 0.0
	samples = PackedInt32Array()


func _sample(x: int, y: int) -> int:
	return samples[y * width + x]
