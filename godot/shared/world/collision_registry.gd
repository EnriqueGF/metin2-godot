class_name Metin2CollisionRegistry
extends RefCounted

## Registro de los seis grids y puente entre coordenadas globales Metin2 y
## coordenadas locales de raster. Todos los fallos se tratan como no caminables.

const CollisionGrid = preload("res://shared/world/collision_grid.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

const REQUIRED_MAP_IDS := [1, 3, 21, 23, 41, 43]
const EXPECTED_CELL_SOURCE_UNITS := 50

var _grids_by_map_id: Dictionary = {}


func load_all(content_root: String) -> int:
	_grids_by_map_id.clear()
	var pending: Dictionary = {}
	for map_id in REQUIRED_MAP_IDS:
		if not CityMapRules.MAPS.has(map_id):
			push_error("CityMapRules is missing required map id %d" % map_id)
			return ERR_INVALID_DATA
		var map_rule: Dictionary = CityMapRules.MAPS[map_id]
		var map_name := str(map_rule.get("name", ""))
		var grid = CollisionGrid.new()
		var error: int = grid.load_map(content_root, map_name)
		if error != OK:
			_grids_by_map_id.clear()
			return error
		var metadata_error := _validate_map_metadata(map_id, grid)
		if metadata_error != OK:
			_grids_by_map_id.clear()
			return metadata_error
		pending[map_id] = grid
	_grids_by_map_id = pending
	print(
		"METIN2_COLLISION_REGISTRY_OK maps=%d ids=%s"
		% [_grids_by_map_id.size(), REQUIRED_MAP_IDS]
	)
	return OK


func is_loaded() -> bool:
	return _grids_by_map_id.size() == REQUIRED_MAP_IDS.size()


func loaded_map_count() -> int:
	return _grids_by_map_id.size()


func position_validator() -> Callable:
	return Callable(self, "is_walkable_global")


# Consulta de ZONA SEGURA (ATTR_BANPK): true si la celda es zona sin combate (plaza
# del pueblo). El servidor la usa para prohibir el daño ahí (como battle_is_attackable).
func safe_zone_query() -> Callable:
	return Callable(self, "is_banpk_global")


func grid_for_map(map_id: int):
	return _grids_by_map_id.get(map_id)


func flags_at_global(map_id: int, position_source_units: Vector2i) -> int:
	if not _grids_by_map_id.has(map_id):
		return CollisionGrid.INVALID_FLAGS
	var bounds := CityMapRules.bounds_for(map_id)
	if not bounds.has_point(position_source_units):
		return CollisionGrid.INVALID_FLAGS
	var grid = _grids_by_map_id[map_id]
	var local := position_source_units - bounds.position
	var cell_x := floori(
		float(local.x) / float(grid.cell_size_source_units)
	)
	var cell_y := floori(
		float(local.y) / float(grid.cell_size_source_units)
	)
	return grid.flags_at_cell(cell_x, cell_y)


func is_walkable_global(map_id: int, position_source_units: Vector2i) -> bool:
	var flags := flags_at_global(map_id, position_source_units)
	return (
		flags != CollisionGrid.INVALID_FLAGS
		and (flags & CollisionGrid.WALKABLE_CLEAR_MASK) == 0
	)


func is_blocked_global(map_id: int, position_source_units: Vector2i) -> bool:
	return _has_flag_global(map_id, position_source_units, CollisionGrid.FLAG_BLOCK)


func is_water_global(map_id: int, position_source_units: Vector2i) -> bool:
	return _has_flag_global(map_id, position_source_units, CollisionGrid.FLAG_WATER)


func is_banpk_global(map_id: int, position_source_units: Vector2i) -> bool:
	return _has_flag_global(map_id, position_source_units, CollisionGrid.FLAG_BANPK)


func _has_flag_global(
	map_id: int,
	position_source_units: Vector2i,
	flag: int,
) -> bool:
	var flags := flags_at_global(map_id, position_source_units)
	return flags != CollisionGrid.INVALID_FLAGS and (flags & flag) != 0


func _validate_map_metadata(map_id: int, grid) -> int:
	var source: Dictionary = grid.manifest["source"]
	var city_map: Dictionary = source["city_map"]
	var coordinates: Dictionary = grid.manifest["coordinates"]
	var base_values: Array = coordinates["base_position_source_units"]
	var map_values: Array = coordinates["map_size_source_units"]
	var rule: Dictionary = CityMapRules.MAPS[map_id]
	var bounds := CityMapRules.bounds_for(map_id)
	if (
		int(city_map.get("server_id", -1)) != map_id
		or str(city_map.get("map_name", "")) != str(rule["name"])
		or base_values.size() != 2
		or Vector2i(int(base_values[0]), int(base_values[1])) != bounds.position
		or map_values.size() != 2
		or Vector2i(int(map_values[0]), int(map_values[1])) != bounds.size
		or grid.cell_size_source_units != EXPECTED_CELL_SOURCE_UNITS
		or grid.width * grid.cell_size_source_units != bounds.size.x
		or grid.height * grid.cell_size_source_units != bounds.size.y
	):
		push_error("Collision metadata does not match CityMapRules for map %d" % map_id)
		return ERR_INVALID_DATA
	return OK
