extends RefCounted

## Wire contract for the first authoritative gameplay protocol.
##
## Transport code must call decode_client_packet() with the original bytes. This
## file deliberately accepts JSON primitives only: no Variant/Object decoding is
## allowed at the trust boundary.

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

const VERSION := 1
const MOVE_INTENT := "move_intent"
const WORLD_SNAPSHOT := "world_snapshot"

const MAX_CLIENT_PACKET_BYTES := 512
const MAX_SNAPSHOT_PACKET_BYTES := 65_536
const MAX_SESSION_ID_BYTES := 64
const MAX_AXIS := 1000
const MAX_SEQUENCE := 2_147_483_647
const MAX_SEQUENCE_ADVANCE := 120
const MAX_SNAPSHOT_PLAYERS := 256
const MAX_COORDINATE := 2_147_483_647
const CITY_MAP_IDS := [1, 3, 21, 23, 41, 43]

const CODE_OK := "OK"
const CODE_INVALID_ENCODING := "INVALID_ENCODING"
const CODE_PACKET_TOO_LARGE := "PACKET_TOO_LARGE"
const CODE_MALFORMED_PACKET := "MALFORMED_PACKET"
const CODE_UNSUPPORTED_VERSION := "UNSUPPORTED_VERSION"
const CODE_UNSUPPORTED_TYPE := "UNSUPPORTED_TYPE"
const CODE_INVALID_FIELDS := "INVALID_FIELDS"
const CODE_INVALID_SESSION := "INVALID_SESSION"
const CODE_INVALID_CHARACTER := "INVALID_CHARACTER"
const CODE_INVALID_SEQUENCE := "INVALID_SEQUENCE"
const CODE_INVALID_AXIS := "INVALID_AXIS"
const CODE_INVALID_SNAPSHOT := "INVALID_SNAPSHOT"

const MOVE_FIELDS := [
	"protocol_version",
	"type",
	"session_id",
	"character_id",
	"sequence",
	"axis_x",
	"axis_y",
]

const SNAPSHOT_FIELDS := [
	"protocol_version",
	"type",
	"tick",
	"sequence",
	"players",
]

const SNAPSHOT_PLAYER_FIELDS := [
	"entity_id",
	"character_id",
	"class_id",
	"map_id",
	"position_x",
	"position_y",
	"rotation_tenths",
	"ack_sequence",
]

# rotation_tenths uses source-map XY: 0 points to +source X and positive angles
# turn toward +source Y. A Godot client maps source Y to negative world Z.


static func make_move_intent(
	session_id: String,
	character_id: int,
	sequence: int,
	axis_x: int,
	axis_y: int
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": MOVE_INTENT,
		"session_id": session_id,
		"character_id": character_id,
		"sequence": sequence,
		"axis_x": axis_x,
		"axis_y": axis_y,
	}


static func decode_client_packet(payload: PackedByteArray) -> Dictionary:
	if payload.size() > MAX_CLIENT_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)

	var text := payload.get_string_from_utf8()
	if text.to_utf8_buffer() != payload:
		return _failure(CODE_INVALID_ENCODING)

	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	return validate_client_packet(parser.data)


static func encode_packet(packet: Dictionary, max_bytes: int) -> Dictionary:
	var payload := JSON.stringify(packet, "", false).to_utf8_buffer()
	if payload.size() > max_bytes:
		return _failure(CODE_PACKET_TOO_LARGE)
	return _success(payload)


static func validate_client_packet(packet: Variant) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	if not packet.has("protocol_version"):
		return _failure(CODE_INVALID_FIELDS)

	var version_result := _bounded_integer(packet["protocol_version"], 0, MAX_SEQUENCE)
	if not version_result.ok or version_result.value != VERSION:
		return _failure(CODE_UNSUPPORTED_VERSION)
	if not packet.has("type") or typeof(packet["type"]) != TYPE_STRING:
		return _failure(CODE_INVALID_FIELDS)
	if packet["type"] != MOVE_INTENT:
		return _failure(CODE_UNSUPPORTED_TYPE)
	return validate_move_intent(packet)


static func validate_move_intent(packet: Variant) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY or not _has_exact_fields(packet, MOVE_FIELDS):
		return _failure(CODE_INVALID_FIELDS)

	var version_result := _bounded_integer(packet["protocol_version"], VERSION, VERSION)
	if not version_result.ok:
		return _failure(CODE_UNSUPPORTED_VERSION)
	if typeof(packet["type"]) != TYPE_STRING or packet["type"] != MOVE_INTENT:
		return _failure(CODE_UNSUPPORTED_TYPE)
	if typeof(packet["session_id"]) != TYPE_STRING or not is_valid_session_id(packet["session_id"]):
		return _failure(CODE_INVALID_SESSION)

	var character_result := _bounded_integer(packet["character_id"], 1, MAX_SEQUENCE)
	if not character_result.ok:
		return _failure(CODE_INVALID_CHARACTER)
	var sequence_result := _bounded_integer(packet["sequence"], 1, MAX_SEQUENCE)
	if not sequence_result.ok:
		return _failure(CODE_INVALID_SEQUENCE)
	var axis_x_result := _bounded_integer(packet["axis_x"], -MAX_AXIS, MAX_AXIS)
	var axis_y_result := _bounded_integer(packet["axis_y"], -MAX_AXIS, MAX_AXIS)
	if not axis_x_result.ok or not axis_y_result.ok:
		return _failure(CODE_INVALID_AXIS)

	return _success({
		"protocol_version": VERSION,
		"type": MOVE_INTENT,
		"session_id": packet["session_id"],
		"character_id": character_result.value,
		"sequence": sequence_result.value,
		"axis_x": axis_x_result.value,
		"axis_y": axis_y_result.value,
	})


static func validate_snapshot(snapshot: Variant) -> Dictionary:
	if typeof(snapshot) != TYPE_DICTIONARY or not _has_exact_fields(snapshot, SNAPSHOT_FIELDS):
		return _failure(CODE_INVALID_SNAPSHOT)
	var version_result := _bounded_integer(snapshot["protocol_version"], VERSION, VERSION)
	var tick_result := _bounded_integer(snapshot["tick"], 0, MAX_SEQUENCE)
	var sequence_result := _bounded_integer(snapshot["sequence"], 1, MAX_SEQUENCE)
	if not version_result.ok or not tick_result.ok or not sequence_result.ok:
		return _failure(CODE_INVALID_SNAPSHOT)
	if typeof(snapshot["type"]) != TYPE_STRING or snapshot["type"] != WORLD_SNAPSHOT:
		return _failure(CODE_INVALID_SNAPSHOT)
	if typeof(snapshot["players"]) != TYPE_ARRAY or snapshot["players"].size() > MAX_SNAPSHOT_PLAYERS:
		return _failure(CODE_INVALID_SNAPSHOT)

	var normalized_players: Array[Dictionary] = []
	for player in snapshot["players"]:
		var player_result := _validate_snapshot_player(player)
		if not player_result.ok:
			return _failure(CODE_INVALID_SNAPSHOT)
		normalized_players.append(player_result.value)

	var normalized := {
		"protocol_version": VERSION,
		"type": WORLD_SNAPSHOT,
		"tick": tick_result.value,
		"sequence": sequence_result.value,
		"players": normalized_players,
	}
	var encoded := encode_packet(normalized, MAX_SNAPSHOT_PACKET_BYTES)
	if not encoded.ok:
		return _failure(CODE_INVALID_SNAPSHOT)
	return _success(normalized)


static func is_valid_session_id(value: String) -> bool:
	var byte_length := value.to_utf8_buffer().size()
	if byte_length < 1 or byte_length > MAX_SESSION_ID_BYTES:
		return false
	for index in range(value.length()):
		var codepoint := value.unicode_at(index)
		var is_alpha := (codepoint >= 65 and codepoint <= 90) or (codepoint >= 97 and codepoint <= 122)
		var is_digit := codepoint >= 48 and codepoint <= 57
		if not is_alpha and not is_digit and codepoint not in [45, 46, 95]:
			return false
	return true


static func _validate_snapshot_player(player: Variant) -> Dictionary:
	if typeof(player) != TYPE_DICTIONARY or not _has_exact_fields(player, SNAPSHOT_PLAYER_FIELDS):
		return _failure(CODE_INVALID_SNAPSHOT)
	# class_id transporta la clase canónica del jugador para que los remotos
	# muestren el modelo de su clase; se valida contra el catálogo compartido en
	# el límite de confianza (nunca un modelo/clase arbitrario en el mundo).
	if (
		typeof(player["class_id"]) != TYPE_STRING
		or player["class_id"] not in GameplayCatalog.SUPPORTED_CLASSES
	):
		return _failure(CODE_INVALID_SNAPSHOT)
	var entity_result := _bounded_integer(player["entity_id"], 1, MAX_SEQUENCE)
	var character_result := _bounded_integer(player["character_id"], 1, MAX_SEQUENCE)
	var map_result := _bounded_integer(player["map_id"], 1, MAX_SEQUENCE)
	var x_result := _bounded_integer(player["position_x"], -MAX_COORDINATE, MAX_COORDINATE)
	var y_result := _bounded_integer(player["position_y"], -MAX_COORDINATE, MAX_COORDINATE)
	var rotation_result := _bounded_integer(player["rotation_tenths"], 0, 3599)
	var ack_result := _bounded_integer(player["ack_sequence"], 0, MAX_SEQUENCE)
	if (
		not entity_result.ok
		or not character_result.ok
		or not map_result.ok
		or map_result.value not in CITY_MAP_IDS
		or not x_result.ok
		or not y_result.ok
		or not rotation_result.ok
		or not ack_result.ok
	):
		return _failure(CODE_INVALID_SNAPSHOT)
	return _success({
		"entity_id": entity_result.value,
		"character_id": character_result.value,
		"class_id": player["class_id"],
		"map_id": map_result.value,
		"position_x": x_result.value,
		"position_y": y_result.value,
		"rotation_tenths": rotation_result.value,
		"ack_sequence": ack_result.value,
	})


static func _bounded_integer(value: Variant, minimum: int, maximum: int) -> Dictionary:
	var normalized: int
	if typeof(value) == TYPE_INT:
		normalized = value
	elif typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value):
		normalized = int(value)
	else:
		return _failure(CODE_INVALID_FIELDS)
	if normalized < minimum or normalized > maximum:
		return _failure(CODE_INVALID_FIELDS)
	return _success(normalized)


static func _has_exact_fields(packet: Dictionary, fields: Array) -> bool:
	if packet.size() != fields.size():
		return false
	for field in fields:
		if not packet.has(field):
			return false
	return true


static func _success(value: Variant = null) -> Dictionary:
	return {"ok": true, "code": CODE_OK, "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
