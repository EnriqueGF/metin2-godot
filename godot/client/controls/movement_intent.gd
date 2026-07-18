extends RefCounted

## Mensaje local de entrada. No representa una posición aceptada por el servidor.

enum Kind {
	STOP,
	DIRECTIONAL,
	MOVE_TO,
}

const DIRECTION_EPSILON_SQUARED := 0.000001

var sequence_id: int = 0
var kind: Kind = Kind.STOP
var direction := Vector3.ZERO
var requested_origin := Vector3.ZERO
var requested_target := Vector3.ZERO
var presentation_target := Vector3.ZERO
var presentation_target_was_clamped := false
var source: StringName = &"unknown"
var client_timestamp_usec: int = 0


func _init(new_sequence_id: int = 0, new_kind: Kind = Kind.STOP) -> void:
	sequence_id = new_sequence_id
	kind = new_kind
	client_timestamp_usec = Time.get_ticks_usec()


static func stop(new_sequence_id: int, new_source: StringName = &"transition") -> RefCounted:
	var intent := new(new_sequence_id, Kind.STOP)
	intent.source = new_source
	return intent


static func directional(
	new_sequence_id: int,
	new_direction: Vector3,
	new_source: StringName = &"keyboard"
) -> RefCounted:
	var intent := new(new_sequence_id, Kind.DIRECTIONAL)
	intent.direction = normalized_planar(new_direction)
	intent.source = new_source
	return intent


static func move_to(
	new_sequence_id: int,
	new_requested_origin: Vector3,
	new_requested_target: Vector3,
	new_presentation_target: Vector3,
	was_clamped: bool
) -> RefCounted:
	var intent := new(new_sequence_id, Kind.MOVE_TO)
	intent.requested_origin = new_requested_origin
	intent.requested_target = new_requested_target
	intent.presentation_target = new_presentation_target
	intent.presentation_target_was_clamped = was_clamped
	intent.source = &"click_to_move"
	return intent


func is_valid() -> bool:
	if sequence_id <= 0:
		return false
	if kind == Kind.DIRECTIONAL:
		return direction.is_finite() and direction.length_squared() > DIRECTION_EPSILON_SQUARED
	if kind == Kind.MOVE_TO:
		return (
			requested_origin.is_finite()
			and requested_target.is_finite()
			and presentation_target.is_finite()
		)
	return kind == Kind.STOP


func kind_name() -> String:
	match kind:
		Kind.DIRECTIONAL:
			return "directional"
		Kind.MOVE_TO:
			return "move_to"
		_:
			return "stop"


static func normalized_planar(value: Vector3) -> Vector3:
	var planar := Vector3(value.x, 0.0, value.z)
	if not planar.is_finite() or planar.length_squared() <= DIRECTION_EPSILON_SQUARED:
		return Vector3.ZERO
	return planar.normalized()
