class_name RemoteAvatarPresenter
extends Node3D

var entity_id := 0
var character_id := 0
var last_snapshot_sequence := 0
var interpolation_rate := 12.0
var _target_position := Vector3.ZERO
var _target_yaw := 0.0
var _has_target := false


func _ready() -> void:
	add_to_group(&"client_selectable")
	_build_explicit_placeholder()


func configure(new_entity_id: int, new_character_id: int) -> void:
	entity_id = new_entity_id
	character_id = new_character_id
	name = "RemoteAvatar_%d" % entity_id


func apply_authoritative_snapshot(
	position: Vector3,
	yaw_radians: float,
	snapshot_sequence: int,
	teleport := false
) -> bool:
	if not position.is_finite() or not is_finite(yaw_radians):
		return false
	if snapshot_sequence <= last_snapshot_sequence:
		return false
	last_snapshot_sequence = snapshot_sequence
	_target_position = position
	_target_yaw = yaw_radians
	if not _has_target or teleport:
		global_position = _target_position
		rotation.y = _target_yaw
	_has_target = true
	return true


func _process(delta: float) -> void:
	if not _has_target:
		return
	var weight := 1.0 - exp(-interpolation_rate * clampf(delta, 0.0, 0.1))
	global_position = global_position.lerp(_target_position, weight)
	rotation.y = lerp_angle(rotation.y, _target_yaw, weight)


func _build_explicit_placeholder() -> void:
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.42
	capsule.height = 1.75
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.92, 0.31, 0.50)
	material.emission_enabled = true
	material.emission = Color(0.18, 0.02, 0.05)
	capsule.material = material
	body.mesh = capsule
	body.position = Vector3.UP * 0.875
	body.set_meta("migration_placeholder", true)
	add_child(body)

	var label := Label3D.new()
	label.text = "JUGADOR REMOTO\nPLACEHOLDER"
	label.font_size = 26
	label.outline_size = 5
	label.position = Vector3.UP * 2.15
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
