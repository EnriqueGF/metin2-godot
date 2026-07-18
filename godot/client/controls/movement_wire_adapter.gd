extends RefCounted

const MovementIntent = preload("res://client/controls/movement_intent.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")

## Convierte una intención local en el único comando de movimiento admitido por
## el protocolo. Ninguna posición del cliente cruza el límite de confianza.


static func encode_move_intent(
	intent: RefCounted,
	session_id: String,
	character_id: int
) -> Dictionary:
	if intent == null or not intent.has_method("is_valid") or not intent.call("is_valid"):
		return _failure("INVALID_LOCAL_INTENT")

	var direction := Vector3.ZERO
	match intent.kind:
		MovementIntent.Kind.STOP:
			direction = Vector3.ZERO
		MovementIntent.Kind.DIRECTIONAL:
			direction = intent.direction
		MovementIntent.Kind.MOVE_TO:
			# Click-to-move is provisional client-side steering. The target itself is
			# deliberately discarded instead of being trusted by the server.
			direction = intent.requested_target - intent.requested_origin
		_:
			return _failure("UNSUPPORTED_LOCAL_INTENT")

	var quantized := quantize_godot_direction(direction)
	var packet := ProtocolV1.make_move_intent(
		session_id,
		character_id,
		intent.sequence_id,
		quantized.x,
		quantized.y
	)
	var validation := ProtocolV1.validate_move_intent(packet)
	if not validation.ok:
		return _failure(validation.code)
	return {"ok": true, "code": ProtocolV1.CODE_OK, "packet": validation.value}


static func quantize_godot_direction(direction: Vector3) -> Vector2i:
	var normalized := MovementIntent.normalized_planar(direction)
	if normalized == Vector3.ZERO:
		return Vector2i.ZERO
	# Terrain and collision use source_y = half_height - godot_z.
	return Vector2i(
		clampi(roundi(normalized.x * ProtocolV1.MAX_AXIS), -ProtocolV1.MAX_AXIS, ProtocolV1.MAX_AXIS),
		clampi(roundi(-normalized.z * ProtocolV1.MAX_AXIS), -ProtocolV1.MAX_AXIS, ProtocolV1.MAX_AXIS)
	)


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "packet": {}}
