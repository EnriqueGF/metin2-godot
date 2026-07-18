extends RefCounted

const MovementIntent = preload("res://client/controls/movement_intent.gd")

## Estado de entrada local. Solo produce intenciones; nunca escribe la posición del avatar.

enum Mode {
	IDLE,
	DIRECTIONAL,
	CLICK_TARGET,
}

const AXIS_EPSILON_SQUARED := 0.0001

var mode: Mode = Mode.IDLE
var max_click_preview_distance := 40.0
var active_click_sequence := 0
var _next_sequence_id := 1


func sample_keyboard(raw_axis: Vector2, camera_basis: Basis) -> Variant:
	var normalized_axis := normalized_input_axis(raw_axis)
	if normalized_axis.length_squared() > AXIS_EPSILON_SQUARED:
		mode = Mode.DIRECTIONAL
		active_click_sequence = 0
		return MovementIntent.directional(
			_take_sequence(),
			camera_relative_direction(normalized_axis, camera_basis)
		)

	if mode == Mode.DIRECTIONAL:
		mode = Mode.IDLE
		return MovementIntent.stop(_take_sequence(), &"keyboard_release")
	return null


func begin_click(origin: Vector3, requested_target: Vector3) -> RefCounted:
	var preview_target := clamp_preview_target(
		origin,
		requested_target,
		max_click_preview_distance
	)
	var was_clamped := not preview_target.is_equal_approx(requested_target)
	var sequence := _take_sequence()
	mode = Mode.CLICK_TARGET
	active_click_sequence = sequence
	return MovementIntent.move_to(
		sequence,
		origin,
		requested_target,
		preview_target,
		was_clamped
	)


func notify_click_preview_arrived(sequence_id: int) -> Variant:
	if mode != Mode.CLICK_TARGET or sequence_id != active_click_sequence:
		return null
	mode = Mode.IDLE
	active_click_sequence = 0
	return MovementIntent.stop(_take_sequence(), &"click_preview_arrived")


func cancel(source: StringName = &"cancel") -> Variant:
	if mode == Mode.IDLE:
		return null
	mode = Mode.IDLE
	active_click_sequence = 0
	return MovementIntent.stop(_take_sequence(), source)


func next_sequence_id_for_test() -> int:
	return _next_sequence_id


func reset_sequence(next_sequence_id: int = 1) -> bool:
	if next_sequence_id <= 0:
		return false
	mode = Mode.IDLE
	active_click_sequence = 0
	_next_sequence_id = next_sequence_id
	return true


func _take_sequence() -> int:
	var sequence := _next_sequence_id
	_next_sequence_id += 1
	return sequence


static func normalized_input_axis(raw_axis: Vector2) -> Vector2:
	if not raw_axis.is_finite() or raw_axis.length_squared() <= AXIS_EPSILON_SQUARED:
		return Vector2.ZERO
	return raw_axis.limit_length(1.0)


static func camera_relative_direction(input_axis: Vector2, camera_basis: Basis) -> Vector3:
	var camera_right := Vector3(camera_basis.x.x, 0.0, camera_basis.x.z)
	var camera_forward := Vector3(-camera_basis.z.x, 0.0, -camera_basis.z.z)
	if camera_right.length_squared() <= AXIS_EPSILON_SQUARED:
		camera_right = Vector3.RIGHT
	else:
		camera_right = camera_right.normalized()
	if camera_forward.length_squared() <= AXIS_EPSILON_SQUARED:
		camera_forward = Vector3.FORWARD
	else:
		camera_forward = camera_forward.normalized()
	return MovementIntent.normalized_planar(
		camera_right * input_axis.x + camera_forward * input_axis.y
	)


static func clamp_preview_target(origin: Vector3, target: Vector3, maximum_distance: float) -> Vector3:
	if maximum_distance <= 0.0:
		return origin
	var offset := target - origin
	var planar_offset := Vector3(offset.x, 0.0, offset.z)
	if planar_offset.length() <= maximum_distance:
		return target
	var limited := planar_offset.normalized() * maximum_distance
	return Vector3(origin.x + limited.x, target.y, origin.z + limited.z)
