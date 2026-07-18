class_name CityContentLoader
extends Node3D

const CitySourceTransform = preload("res://client/online/world/source_transform.gd")
const CityHeightSampler = preload("res://client/online/world/city_height_sampler.gd")
const PresentationTerrainCollider = preload(
	"res://client/online/world/presentation_terrain_collider.gd"
)
const TerrainMapLoader = preload("res://client/terrain/terrain_map_loader.gd")
const WorldObjectLoader = preload("res://client/world/world_object_loader.gd")

signal city_loaded(map_id: int, map_name: String, object_placeholders: int)
signal city_load_failed(map_id: int, error: int)

var active_map_id := 0
var content_root := ""
var terrain: Node3D
var objects: Node3D
var height_sampler: RefCounted
var terrain_collision: StaticBody3D


func load_city(
	new_content_root: String,
	map_id: int,
	build_terrain_mesh := true,
	build_object_visuals := true
) -> int:
	var map_name := CitySourceTransform.map_name_for(map_id)
	if map_name.is_empty():
		city_load_failed.emit(map_id, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	clear_city()
	content_root = new_content_root

	terrain = TerrainMapLoader.new()
	terrain.name = "Terrain_%s" % map_name
	add_child(terrain)
	var terrain_error: int = terrain.load_map(content_root, map_name, build_terrain_mesh)
	if terrain_error != OK:
		clear_city()
		city_load_failed.emit(map_id, terrain_error)
		return terrain_error
	height_sampler = CityHeightSampler.new()
	var sampler_error: int = height_sampler.load_map(content_root, map_id)
	if sampler_error != OK:
		clear_city()
		city_load_failed.emit(map_id, sampler_error)
		return sampler_error
	terrain_collision = PresentationTerrainCollider.new()
	terrain_collision.name = "PresentationTerrainCollision"
	add_child(terrain_collision)
	var collision_error: int = terrain_collision.call(
		"build_from_sampler", height_sampler
	)
	if collision_error != OK:
		clear_city()
		city_load_failed.emit(map_id, collision_error)
		return collision_error

	objects = WorldObjectLoader.new()
	objects.name = "Objects_%s" % map_name
	add_child(objects)
	var object_error: int = objects.load_map(content_root, map_name, build_object_visuals)
	if object_error != OK:
		clear_city()
		city_load_failed.emit(map_id, object_error)
		return object_error

	active_map_id = map_id
	set_meta("source_map_id", map_id)
	set_meta("source_map_name", map_name)
	set_meta("object_rendering", "explicit_migration_placeholders")
	city_loaded.emit(map_id, map_name, int(objects.placeholder_count))
	return OK


func clear_city() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.free()
	terrain = null
	objects = null
	height_sampler = null
	terrain_collision = null
	active_map_id = 0
