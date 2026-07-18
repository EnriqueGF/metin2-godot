class_name PresentationTerrainCollider
extends StaticBody3D

var map_id := 0
var sample_width := 0
var sample_depth := 0
var cell_size_meters := 0.0
var shape_node: CollisionShape3D
var height_shape: HeightMapShape3D


func build_from_sampler(sampler: RefCounted) -> int:
	clear_shape()
	if sampler == null:
		return ERR_INVALID_PARAMETER
	map_id = int(sampler.get("map_id"))
	sample_width = int(sampler.get("width"))
	sample_depth = int(sampler.get("height"))
	cell_size_meters = float(sampler.get("cell_source_units")) / 100.0
	var sample_to_meters := float(sampler.get("sample_to_meters"))
	var source_samples: PackedInt32Array = sampler.get("samples")
	if (
		map_id <= 0
		or sample_width <= 1
		or sample_depth <= 1
		or cell_size_meters <= 0.0
		or sample_to_meters <= 0.0
		or source_samples.size() != sample_width * sample_depth
	):
		clear_shape()
		return ERR_INVALID_DATA

	var heights := PackedFloat32Array()
	heights.resize(source_samples.size())
	# HeightMapShape avanza sus filas hacia +Z. La migración conserva +Y de
	# source como -Z de Godot, por lo que las filas R16 se invierten una vez.
	for godot_z in range(sample_depth):
		var source_y := sample_depth - 1 - godot_z
		for source_x in range(sample_width):
			heights[godot_z * sample_width + source_x] = (
				float(source_samples[source_y * sample_width + source_x])
				* sample_to_meters
			)

	height_shape = HeightMapShape3D.new()
	height_shape.map_width = sample_width
	height_shape.map_depth = sample_depth
	height_shape.map_data = heights
	shape_node = CollisionShape3D.new()
	shape_node.name = "PresentationHeightMapShape"
	shape_node.shape = height_shape
	shape_node.scale = Vector3(cell_size_meters, 1.0, cell_size_meters)
	add_child(shape_node)
	name = "PresentationTerrainCollision_%d" % map_id
	collision_layer = 1
	collision_mask = 0
	set_meta("map_id", map_id)
	set_meta("presentation_only", true)
	set_meta("authoritative", false)
	set_meta("source_orientation", "+source_y_to-negative_godot_z")
	return OK


func clear_shape() -> void:
	if shape_node != null:
		remove_child(shape_node)
		shape_node.free()
	shape_node = null
	height_shape = null
	map_id = 0
	sample_width = 0
	sample_depth = 0
	cell_size_meters = 0.0
