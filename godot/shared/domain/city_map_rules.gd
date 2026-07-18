extends RefCounted

## Canonical integer bounds reconstructed from each City map's setting.txt.
## A sector is 128 cells * 200 source units = 25,600 source units.

const SECTOR_SIZE := 25_600
const DEFAULT_MAP_ID := 1

# Spawn is Town.txt's canonical General position, not the geometric center.
const MAPS := {
	1: {"name": "metin2_map_a1", "base_x": 409_600, "base_y": 896_000, "sectors_x": 4, "sectors_y": 5, "spawn_x": 469_300, "spawn_y": 964_200},
	3: {"name": "metin2_map_a3", "base_x": 307_200, "base_y": 819_200, "sectors_x": 4, "sectors_y": 4, "spawn_x": 363_000, "spawn_y": 875_200},
	21: {"name": "metin2_map_b1", "base_x": 0, "base_y": 102_400, "sectors_x": 4, "sectors_y": 5, "spawn_x": 55_700, "spawn_y": 157_900},
	23: {"name": "metin2_map_b3", "base_x": 102_400, "base_y": 204_800, "sectors_x": 4, "sectors_y": 4, "spawn_x": 137_800, "spawn_y": 234_600},
	41: {"name": "metin2_map_c1", "base_x": 921_600, "base_y": 204_800, "sectors_x": 4, "sectors_y": 5, "spawn_x": 969_600, "spawn_y": 278_400},
	43: {"name": "metin2_map_c3", "base_x": 819_200, "base_y": 204_800, "sectors_x": 4, "sectors_y": 4, "spawn_x": 877_400, "spawn_y": 253_700},
}


static func is_supported(map_id: int) -> bool:
	return MAPS.has(map_id)


static func bounds_for(map_id: int) -> Rect2i:
	if not MAPS.has(map_id):
		return Rect2i()
	var map: Dictionary = MAPS[map_id]
	return Rect2i(
		int(map.base_x),
		int(map.base_y),
		int(map.sectors_x) * SECTOR_SIZE,
		int(map.sectors_y) * SECTOR_SIZE
	)


static func contains(map_id: int, position: Vector2i) -> bool:
	return is_supported(map_id) and bounds_for(map_id).has_point(position)


static func default_spawn(map_id: int = DEFAULT_MAP_ID) -> Vector2i:
	if not MAPS.has(map_id):
		return Vector2i.ZERO
	var map: Dictionary = MAPS[map_id]
	return Vector2i(int(map.spawn_x), int(map.spawn_y))
