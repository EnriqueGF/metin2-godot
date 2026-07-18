class_name Metin2CityContentCatalog
extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

const SCHEMA := "metin2.city_server_content"
const SCHEMA_VERSION := 1
const MAX_MANIFEST_BYTES := 2_000_000
const MAX_RULES_PER_MAP := 2_000
const SOURCE_UNITS_PER_METER := 100
const REGEN_FILES := ["npc.txt", "regen.txt", "stone.txt", "boss.txt"]
const TYPE_BY_RAW := {
	"m": "mob",
	"g": "group",
	"ga": "group_aggressive",
	"e": "exception",
	"r": "group_group",
	"s": "anywhere",
}
const TRAVEL_PAIRS := {1: 3, 3: 1, 21: 23, 23: 21, 41: 43, 43: 41}
const TOP_FIELDS := [
	"schema",
	"schema_version",
	"tool",
	"source",
	"coordinates",
	"town",
	"summary",
	"unique_vnums",
	"spawn_rules",
]
const BASE_RULE_FIELDS := [
	"id",
	"source_file",
	"source_line",
	"raw_type",
	"type",
	"center_local_source_units",
	"center_global_source_units",
	"center_godot_xz_meters",
	"bounds_local_source_units",
	"half_extent_meters",
	"z_section",
]
const REGULAR_RULE_FIELDS := [
	"id",
	"source_file",
	"source_line",
	"raw_type",
	"type",
	"center_local_source_units",
	"center_global_source_units",
	"center_godot_xz_meters",
	"bounds_local_source_units",
	"half_extent_meters",
	"z_section",
	"direction",
	"regen_time_raw",
	"regen_seconds",
	"percent_legacy_ignored",
	"max_count",
	"vnum",
	"aggressive",
]

var _content_by_map_id: Dictionary = {}
var _rules_by_map_and_vnum: Dictionary = {}


func load_all(content_root: String) -> int:
	var pending_content: Dictionary = {}
	var pending_indexes: Dictionary = {}
	var map_ids: Array = CityMapRules.MAPS.keys()
	map_ids.sort()
	for map_id in map_ids:
		var map_rule: Dictionary = CityMapRules.MAPS[map_id]
		var map_name := str(map_rule["name"])
		var path := content_root.path_join(map_name).path_join("server_content_manifest.json")
		var result := _load_manifest(path, map_id, map_name)
		if not result.ok:
			_content_by_map_id.clear()
			_rules_by_map_and_vnum.clear()
			return result.error
		pending_content[map_id] = result.manifest
		pending_indexes[map_id] = _index_rules_by_vnum(result.manifest["spawn_rules"])
	_content_by_map_id = pending_content
	_rules_by_map_and_vnum = pending_indexes
	print(
		"METIN2_CITY_CONTENT_OK maps=%d rules=%d"
		% [_content_by_map_id.size(), total_spawn_rule_count()]
	)
	return OK


func is_loaded() -> bool:
	return _content_by_map_id.size() == CityMapRules.MAPS.size()


func loaded_map_count() -> int:
	return _content_by_map_id.size()


func total_spawn_rule_count() -> int:
	var total := 0
	for manifest in _content_by_map_id.values():
		total += int(manifest["summary"]["spawn_rules"])
	return total


func town_spawn(map_id: int, empire_name: String = "") -> Vector2i:
	if not _content_by_map_id.has(map_id):
		return Vector2i.ZERO
	var town: Dictionary = _content_by_map_id[map_id]["town"]
	var record: Dictionary = town["general"]
	if not empire_name.is_empty() and town["by_empire"].has(empire_name):
		record = town["by_empire"][empire_name]
	var values: Array = record["global_source_units"]
	return Vector2i(int(values[0]), int(values[1]))


func spawn_rules_for_map(map_id: int, include_exceptions: bool = false) -> Array:
	if not _content_by_map_id.has(map_id):
		return []
	var result: Array = []
	for rule in _content_by_map_id[map_id]["spawn_rules"]:
		if include_exceptions or str(rule["type"]) != "exception":
			result.append(rule)
	return result


func rules_for_vnum(map_id: int, vnum: int) -> Array:
	if not _rules_by_map_and_vnum.has(map_id):
		return []
	return _rules_by_map_and_vnum[map_id].get(vnum, []).duplicate()


func paired_city_map(map_id: int) -> int:
	return int(TRAVEL_PAIRS.get(map_id, 0))


func map_empire(map_id: int) -> String:
	if not _content_by_map_id.has(map_id):
		return ""
	return str(_content_by_map_id[map_id]["source"]["city_map"]["empire"])


func map_city_number(map_id: int) -> int:
	if not _content_by_map_id.has(map_id):
		return 0
	return int(_content_by_map_id[map_id]["source"]["city_map"]["city"])


func _load_manifest(path: String, map_id: int, map_name: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("Cannot open city content manifest: %s" % path)
		return _load_failure(FileAccess.get_open_error())
	var length := file.get_length()
	if length <= 0 or length > MAX_MANIFEST_BYTES:
		push_error("City content manifest has invalid size: %s (%d bytes)" % [path, length])
		return _load_failure(ERR_FILE_CORRUPT)
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		push_error("Invalid city content JSON: %s" % path)
		return _load_failure(ERR_PARSE_ERROR)
	var manifest: Dictionary = parser.data
	var validation_error := _validate_manifest(manifest, map_id, map_name)
	if validation_error != OK:
		push_error("Invalid city content contract for map %d: %s" % [map_id, path])
		return _load_failure(validation_error)
	return {"ok": true, "error": OK, "manifest": manifest}


func _validate_manifest(manifest: Dictionary, map_id: int, map_name: String) -> int:
	if (
		not _has_exact_fields(manifest, TOP_FIELDS)
		or str(manifest.get("schema", "")) != SCHEMA
		or not _is_integer(manifest.get("schema_version"))
		or int(manifest["schema_version"]) != SCHEMA_VERSION
		or str(manifest.get("tool", "")) != "convert_city_server_content.py"
	):
		push_error("City content top-level schema mismatch")
		return ERR_INVALID_DATA
	for field in ["source", "coordinates", "town", "summary"]:
		if typeof(manifest[field]) != TYPE_DICTIONARY:
			return ERR_INVALID_DATA
	if typeof(manifest["unique_vnums"]) != TYPE_ARRAY or typeof(manifest["spawn_rules"]) != TYPE_ARRAY:
		return ERR_INVALID_DATA
	if manifest["spawn_rules"].size() > MAX_RULES_PER_MAP:
		return ERR_INVALID_DATA

	var source: Dictionary = manifest["source"]
	var city_map = source.get("city_map")
	if typeof(city_map) != TYPE_DICTIONARY:
		return ERR_INVALID_DATA
	if (
		int(city_map.get("server_id", -1)) != map_id
		or str(city_map.get("map_name", "")) != map_name
		or int(city_map.get("city", 0)) not in [1, 2]
		or str(city_map.get("empire", "")) not in ["Shinsoo", "Chunjo", "Jinno"]
	):
		push_error("City content identity mismatch for map %d" % map_id)
		return ERR_INVALID_DATA
	var regen_sources = source.get("regen_sources")
	if typeof(regen_sources) != TYPE_ARRAY or regen_sources.size() != REGEN_FILES.size():
		push_error("City content regen source list mismatch for map %d" % map_id)
		return ERR_INVALID_DATA
	var source_counts: Dictionary = {}
	for record in regen_sources:
		if typeof(record) != TYPE_DICTIONARY:
			return ERR_INVALID_DATA
		var source_file := str(record.get("path", ""))
		var source_hash := str(record.get("sha256", ""))
		if (
			source_file not in REGEN_FILES
			or source_counts.has(source_file)
			or not _is_integer(record.get("entries"))
			or int(record["entries"]) < 0
			or not _is_hex_hash(source_hash)
		):
			return ERR_INVALID_DATA
		source_counts[source_file] = int(record["entries"])

	var coordinates: Dictionary = manifest["coordinates"]
	var bounds := CityMapRules.bounds_for(map_id)
	var base = coordinates.get("base_position_source_units")
	var map_meters = coordinates.get("map_size_meters")
	if (
		not _valid_pair(base)
		or not _valid_pair(map_meters)
		or Vector2i(int(base[0]), int(base[1])) != bounds.position
		or Vector2i(int(map_meters[0]), int(map_meters[1])) * SOURCE_UNITS_PER_METER != bounds.size
		or int(coordinates.get("regen_coordinate_unit_meters", 0)) != 1
	):
		push_error("City content coordinate mismatch for map %d" % map_id)
		return ERR_INVALID_DATA
	if _validate_town(manifest["town"], map_id, bounds) != OK:
		push_error("City content Town mismatch for map %d" % map_id)
		return ERR_INVALID_DATA

	var ids: Dictionary = {}
	var computed_counts: Dictionary = {}
	var computed_vnums: Dictionary = {}
	for rule_index in range(manifest["spawn_rules"].size()):
		var rule = manifest["spawn_rules"][rule_index]
		if _validate_rule(rule, map_id, bounds, ids) != OK:
			push_error(
				"City content rule mismatch for map %d index=%d id=%s"
				% [map_id, rule_index, rule.get("id", "") if typeof(rule) == TYPE_DICTIONARY else ""]
			)
			return ERR_INVALID_DATA
		var rule_type := str(rule["type"])
		computed_counts[rule_type] = int(computed_counts.get(rule_type, 0)) + 1
		if rule.has("vnum"):
			computed_vnums[int(rule["vnum"])] = true
	var declared_vnums: Array = []
	for value in manifest["unique_vnums"]:
		if not _is_integer(value) or int(value) <= 0:
			return ERR_INVALID_DATA
		declared_vnums.append(int(value))
	var expected_vnums: Array = computed_vnums.keys()
	expected_vnums.sort()
	if declared_vnums != expected_vnums:
		push_error("City content vnum index mismatch for map %d" % map_id)
		return ERR_INVALID_DATA

	var summary: Dictionary = manifest["summary"]
	if (
		int(summary.get("spawn_rules", -1)) != manifest["spawn_rules"].size()
		or int(summary.get("unique_vnums", -1)) != expected_vnums.size()
		or not _count_dict_matches(summary.get("spawn_rules_by_type"), computed_counts)
		or not _count_dict_matches(summary.get("spawn_rules_by_file"), source_counts)
	):
		push_error(
			"City content summary mismatch map=%d declared=%s computed_types=%s computed_files=%s"
			% [map_id, summary, computed_counts, source_counts]
		)
		return ERR_INVALID_DATA
	return OK


func _validate_town(town: Dictionary, map_id: int, bounds: Rect2i) -> int:
	if not town.has("general") or not town.has("by_empire"):
		return ERR_INVALID_DATA
	if typeof(town["general"]) != TYPE_DICTIONARY or typeof(town["by_empire"]) != TYPE_DICTIONARY:
		return ERR_INVALID_DATA
	var records: Array = [town["general"]]
	records.append_array(town["by_empire"].values())
	for record in records:
		if typeof(record) != TYPE_DICTIONARY:
			return ERR_INVALID_DATA
		var local = record.get("local_source_units")
		var global = record.get("global_source_units")
		var godot_xz = record.get("godot_xz_meters")
		if not _valid_pair(local) or not _valid_pair(global) or not _valid_number_pair(godot_xz):
			return ERR_INVALID_DATA
		var local_position := Vector2i(int(local[0]), int(local[1]))
		var global_position := Vector2i(int(global[0]), int(global[1]))
		if global_position != bounds.position + local_position or not bounds.has_point(global_position):
			return ERR_INVALID_DATA
		var expected_godot := Vector2(
			float(local_position.x) / SOURCE_UNITS_PER_METER - float(bounds.size.x) / SOURCE_UNITS_PER_METER * 0.5,
			float(bounds.size.y) / SOURCE_UNITS_PER_METER * 0.5 - float(local_position.y) / SOURCE_UNITS_PER_METER
		)
		if not Vector2(float(godot_xz[0]), float(godot_xz[1])).is_equal_approx(expected_godot):
			return ERR_INVALID_DATA
	var general_values: Array = town["general"]["global_source_units"]
	if Vector2i(int(general_values[0]), int(general_values[1])) != CityMapRules.default_spawn(map_id):
		return ERR_INVALID_DATA
	return OK


func _validate_rule(rule: Variant, map_id: int, bounds: Rect2i, ids: Dictionary) -> int:
	if typeof(rule) != TYPE_DICTIONARY:
		return ERR_INVALID_DATA
	var raw_type := str(rule.get("raw_type", ""))
	var expected_fields: Array = BASE_RULE_FIELDS if raw_type == "e" else REGULAR_RULE_FIELDS
	if not _has_exact_fields(rule, expected_fields) or not TYPE_BY_RAW.has(raw_type):
		return ERR_INVALID_DATA
	if str(rule["type"]) != TYPE_BY_RAW[raw_type]:
		return ERR_INVALID_DATA
	var rule_id := str(rule["id"])
	if ids.has(rule_id) or not rule_id.begins_with("%d:" % map_id):
		return ERR_INVALID_DATA
	ids[rule_id] = true
	if str(rule["source_file"]) not in REGEN_FILES or not _is_positive_integer(rule["source_line"]):
		return ERR_INVALID_DATA
	for pair_field in ["center_local_source_units", "center_global_source_units"]:
		if not _valid_pair(rule[pair_field]):
			return ERR_INVALID_DATA
	if not _valid_number_pair(rule["center_godot_xz_meters"]):
		return ERR_INVALID_DATA
	var local_values: Array = rule["center_local_source_units"]
	var global_values: Array = rule["center_global_source_units"]
	var local := Vector2i(int(local_values[0]), int(local_values[1]))
	var global := Vector2i(int(global_values[0]), int(global_values[1]))
	if global != bounds.position + local or not bounds.has_point(global):
		return ERR_INVALID_DATA
	if typeof(rule["bounds_local_source_units"]) != TYPE_ARRAY or rule["bounds_local_source_units"].size() != 4:
		return ERR_INVALID_DATA
	for value in rule["bounds_local_source_units"]:
		if not _is_integer(value):
			return ERR_INVALID_DATA
	if not _valid_pair(rule["half_extent_meters"]) or not _is_nonnegative_integer(rule["z_section"]):
		return ERR_INVALID_DATA
	if raw_type == "e":
		return OK
	if (
		not _is_nonnegative_integer(rule["direction"])
		or not _is_nonnegative_integer(rule["regen_seconds"])
		or not _is_nonnegative_integer(rule["percent_legacy_ignored"])
		or not _is_nonnegative_integer(rule["max_count"])
		or not _is_positive_integer(rule["vnum"])
		or typeof(rule["regen_time_raw"]) != TYPE_STRING
		or typeof(rule["aggressive"]) != TYPE_BOOL
	):
		return ERR_INVALID_DATA
	return OK


static func _index_rules_by_vnum(rules: Array) -> Dictionary:
	var result: Dictionary = {}
	for rule in rules:
		if not rule.has("vnum"):
			continue
		var vnum := int(rule["vnum"])
		if not result.has(vnum):
			result[vnum] = []
		result[vnum].append(rule)
	return result


static func _has_exact_fields(data: Dictionary, fields: Array) -> bool:
	if data.size() != fields.size():
		return false
	for field in fields:
		if not data.has(field):
			return false
	return true


static func _valid_pair(value: Variant) -> bool:
	return (
		typeof(value) == TYPE_ARRAY
		and value.size() == 2
		and _is_integer(value[0])
		and _is_integer(value[1])
	)


static func _valid_number_pair(value: Variant) -> bool:
	return (
		typeof(value) == TYPE_ARRAY
		and value.size() == 2
		and _is_finite_number(value[0])
		and _is_finite_number(value[1])
	)


static func _is_positive_integer(value: Variant) -> bool:
	return _is_integer(value) and int(value) > 0


static func _is_nonnegative_integer(value: Variant) -> bool:
	return _is_integer(value) and int(value) >= 0


static func _is_integer(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or (typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value))


static func _is_finite_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


static func _is_hex_hash(value: String) -> bool:
	if value.length() != 64:
		return false
	for index in range(value.length()):
		var code := value.unicode_at(index)
		if not (code >= 48 and code <= 57) and not (code >= 97 and code <= 102):
			return false
	return true


static func _count_dict_matches(declared: Variant, expected: Dictionary) -> bool:
	if typeof(declared) != TYPE_DICTIONARY or declared.size() != expected.size():
		return false
	for key in expected:
		if (
			not declared.has(key)
			or not _is_nonnegative_integer(declared[key])
			or int(declared[key]) != int(expected[key])
		):
			return false
	return true


static func _load_failure(error: int) -> Dictionary:
	return {"ok": false, "error": error, "manifest": {}}
