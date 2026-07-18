extends Node

## Picking cliente por rayo. Seleccionar no concede autoridad sobre la entidad.

signal selection_changed(previous: Node3D, current: Node3D)

@export_flags_3d_physics var collision_mask := 0xFFFFFFFF
@export var ray_length := 2000.0

var camera: Camera3D
var selected: Node3D
var excluded_objects: Array[CollisionObject3D] = []


func raycast(screen_position: Vector2) -> Dictionary:
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		return {}
	var origin := camera.project_ray_origin(screen_position)
	var ray_direction := camera.project_ray_normal(screen_position)
	var query := PhysicsRayQueryParameters3D.create(
		origin,
		origin + ray_direction * ray_length,
		collision_mask
	)
	query.collide_with_areas = true
	query.collide_with_bodies = true
	var exclusions: Array[RID] = []
	for collision_object in excluded_objects:
		if collision_object != null and is_instance_valid(collision_object):
			exclusions.append(collision_object.get_rid())
	query.exclude = exclusions
	return camera.get_world_3d().direct_space_state.intersect_ray(query)


func select_from_screen(screen_position: Vector2) -> Dictionary:
	var hit := raycast(screen_position)
	var selectable := find_selectable(hit.get("collider") as Node)
	set_selected(selectable)
	hit["selectable"] = selectable
	return hit


func set_selected(new_selection: Node3D) -> void:
	if new_selection == selected:
		return
	var previous := selected
	if previous != null and is_instance_valid(previous) and previous.has_method("set_client_selected"):
		previous.call("set_client_selected", false)
	selected = new_selection
	if selected != null and selected.has_method("set_client_selected"):
		selected.call("set_client_selected", true)
	selection_changed.emit(previous, selected)


func clear_selection() -> void:
	set_selected(null)


static func find_selectable(start: Node) -> Node3D:
	var current := start
	while current != null:
		if current is Node3D and current.is_in_group(&"client_selectable"):
			return current as Node3D
		current = current.get_parent()
	return null
