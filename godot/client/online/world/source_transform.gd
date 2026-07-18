class_name CitySourceTransform
extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

const SOURCE_UNITS_PER_METER := 100.0
const FULL_ROTATION_TENTHS := 3600


static func source_global_to_godot(
	map_id: int,
	position: Vector2i,
	height_meters: float = 0.0
) -> Vector3:
	if not CityMapRules.is_supported(map_id) or not is_finite(height_meters):
		return Vector3(INF, INF, INF)
	var center := map_center_source(map_id)
	return Vector3(
		(float(position.x) - center.x) / SOURCE_UNITS_PER_METER,
		height_meters,
		-(float(position.y) - center.y) / SOURCE_UNITS_PER_METER,
	)


static func godot_to_source_global(map_id: int, position: Vector3) -> Vector2i:
	if not CityMapRules.is_supported(map_id) or not position.is_finite():
		return Vector2i(-1, -1)
	var center := map_center_source(map_id)
	return Vector2i(
		roundi(center.x + position.x * SOURCE_UNITS_PER_METER),
		roundi(center.y - position.z * SOURCE_UNITS_PER_METER),
	)


static func map_center_source(map_id: int) -> Vector2:
	if not CityMapRules.is_supported(map_id):
		return Vector2(INF, INF)
	var bounds := CityMapRules.bounds_for(map_id)
	return Vector2(
		float(bounds.position.x) + float(bounds.size.x) * 0.5,
		float(bounds.position.y) + float(bounds.size.y) * 0.5,
	)


static func source_direction_to_godot(source_direction: Vector2) -> Vector3:
	if not source_direction.is_finite() or source_direction.length_squared() <= 0.000001:
		return Vector3.ZERO
	var normalized := source_direction.normalized()
	return Vector3(normalized.x, 0.0, -normalized.y)


static func godot_direction_to_source(godot_direction: Vector3) -> Vector2:
	if not godot_direction.is_finite():
		return Vector2.ZERO
	var planar := Vector2(godot_direction.x, -godot_direction.z)
	if planar.length_squared() <= 0.000001:
		return Vector2.ZERO
	return planar.normalized()


static func rotation_tenths_to_godot_yaw(rotation_tenths: int) -> float:
	var normalized := posmod(rotation_tenths, FULL_ROTATION_TENTHS)
	var source_radians := deg_to_rad(float(normalized) / 10.0)
	return wrapf(source_radians - PI * 0.5, -PI, PI)


static func godot_yaw_to_rotation_tenths(godot_yaw: float) -> int:
	if not is_finite(godot_yaw):
		return -1
	var source_degrees := rad_to_deg(godot_yaw + PI * 0.5)
	return posmod(roundi(source_degrees * 10.0), FULL_ROTATION_TENTHS)


static func map_name_for(map_id: int) -> String:
	if not CityMapRules.is_supported(map_id):
		return ""
	return str(CityMapRules.MAPS[map_id].name)
