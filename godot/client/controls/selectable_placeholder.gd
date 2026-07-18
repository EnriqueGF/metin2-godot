extends StaticBody3D

@export var display_name := "Objetivo provisional"
@export var body_color := Color(0.95, 0.48, 0.18)

var _selection_ring: MeshInstance3D


func _ready() -> void:
	add_to_group(&"client_selectable")
	_build_visual()


func set_client_selected(is_selected: bool) -> void:
	if _selection_ring != null:
		_selection_ring.visible = is_selected


func _build_visual() -> void:
	var collision := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.5
	shape.height = 1.6
	collision.shape = shape
	collision.position = Vector3.UP * 0.8
	add_child(collision)

	var body := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.6
	var material := StandardMaterial3D.new()
	material.albedo_color = body_color
	mesh.material = material
	body.mesh = mesh
	body.position = Vector3.UP * 0.8
	add_child(body)

	_selection_ring = MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.62
	ring.outer_radius = 0.74
	var ring_material := StandardMaterial3D.new()
	ring_material.albedo_color = Color(1.0, 0.9, 0.1)
	ring_material.emission_enabled = true
	ring_material.emission = Color(0.35, 0.25, 0.02)
	ring.material = ring_material
	_selection_ring.mesh = ring
	_selection_ring.position = Vector3.UP * 0.04
	_selection_ring.visible = false
	add_child(_selection_ring)

	var label := Label3D.new()
	label.text = display_name
	label.font_size = 26
	label.outline_size = 6
	label.position = Vector3.UP * 2.0
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
