extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

const SCHEMA_VERSION := 1
const MAX_CHARACTER_ID := 2_147_483_647
const MAX_DISPLAY_NAME_BYTES := 24
const PERSISTED_FIELDS := [
	"schema_version",
	"character_id",
	"display_name",
	"map_id",
	"position_x",
	"position_y",
	"rotation_tenths",
]

var entity_id: int = 0
var character_id: int = 0
var display_name: String = ""
var map_id: int = CityMapRules.DEFAULT_MAP_ID
var position: Vector2i = Vector2i.ZERO
var rotation_tenths: int = 0

# Clase canónica del personaje (warrior/assassin/sura/shaman). La proyección de
# movimiento no persiste la clase (la posee el agregado de gameplay); el
# coordinador la inyecta desde el estado autoritativo de gameplay/el summary para
# que el world_snapshot pueda transportar el modelo de clase de cada jugador.
# Fail-closed a "warrior" si nadie la fija (p. ej. la ruta de repositorio directa).
var class_id: String = "warrior"

# Session-scoped authoritative state. These values are intentionally not
# persisted, so a new authorized session starts its sequence space at one.
var session_id: String = ""
var last_input_sequence: int = 0
var move_axis: Vector2 = Vector2.ZERO
var movement_remainder: Vector2 = Vector2.ZERO
# Candado de movimiento del ataque (ticks restantes): mientras sea > 0 el axis
# recibido no se integra. Espeja el isLock de las motions de ataque del cliente
# original (ActorInstanceMotion.cpp:472-548, CanMove ActorInstanceBattle.cpp:70-79):
# el input de dirección se ignora por completo hasta terminar la motion. Vive solo
# en sesión (no se persiste); lo fija el coordinador al conectar un golpe.
var move_lock_ticks: int = 0
# % de velocidad de locomoción (100 = normal). El SLOW canónico del golpe baja
# POINT_MOV_SPEED −30 → 70% durante 20 s (NormalAttackAffect, battle.cpp:615).
var speed_percent: int = 100


static func create_default(character_id_value: int):
	var state = new()
	state.character_id = character_id_value
	state.display_name = "Character%d" % character_id_value
	state.map_id = CityMapRules.DEFAULT_MAP_ID
	state.position = CityMapRules.default_spawn(state.map_id)
	return state


static func from_persisted_dict(data: Variant) -> Dictionary:
	if typeof(data) != TYPE_DICTIONARY or not _has_exact_fields(data, PERSISTED_FIELDS):
		return _failure("INVALID_CHARACTER_RECORD")
	if not _is_integer_in_range(data.schema_version, SCHEMA_VERSION, SCHEMA_VERSION):
		return _failure("UNSUPPORTED_CHARACTER_SCHEMA")
	if not _is_integer_in_range(data.character_id, 1, MAX_CHARACTER_ID):
		return _failure("INVALID_CHARACTER_ID")
	if typeof(data.display_name) != TYPE_STRING or not _valid_display_name(data.display_name):
		return _failure("INVALID_DISPLAY_NAME")
	if not _is_integer_in_range(data.map_id, 1, MAX_CHARACTER_ID):
		return _failure("INVALID_MAP")
	var normalized_map_id := int(data.map_id)
	if not CityMapRules.is_supported(normalized_map_id):
		return _failure("INVALID_MAP")
	if not _is_integer_in_range(data.position_x, -MAX_CHARACTER_ID, MAX_CHARACTER_ID):
		return _failure("INVALID_POSITION")
	if not _is_integer_in_range(data.position_y, -MAX_CHARACTER_ID, MAX_CHARACTER_ID):
		return _failure("INVALID_POSITION")
	var normalized_position := Vector2i(int(data.position_x), int(data.position_y))
	if not CityMapRules.contains(normalized_map_id, normalized_position):
		return _failure("POSITION_OUTSIDE_MAP")
	if not _is_integer_in_range(data.rotation_tenths, 0, 3599):
		return _failure("INVALID_ROTATION")

	var state = new()
	state.character_id = int(data.character_id)
	state.display_name = data.display_name
	state.map_id = normalized_map_id
	state.position = normalized_position
	state.rotation_tenths = int(data.rotation_tenths)
	return {"ok": true, "code": "OK", "state": state}


func to_persisted_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"character_id": character_id,
		"display_name": display_name,
		"map_id": map_id,
		"position_x": position.x,
		"position_y": position.y,
		"rotation_tenths": rotation_tenths,
	}


func reset_session(new_session_id: String) -> void:
	session_id = new_session_id
	last_input_sequence = 0
	move_axis = Vector2.ZERO
	movement_remainder = Vector2.ZERO
	move_lock_ticks = 0


static func _valid_display_name(value: String) -> bool:
	var byte_length := value.to_utf8_buffer().size()
	return byte_length >= 1 and byte_length <= MAX_DISPLAY_NAME_BYTES and not value.contains("\n") and not value.contains("\r")


static func _is_integer_in_range(value: Variant, minimum: int, maximum: int) -> bool:
	if typeof(value) == TYPE_INT:
		return value >= minimum and value <= maximum
	if typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value):
		return value >= minimum and value <= maximum
	return false


static func _has_exact_fields(data: Dictionary, fields: Array) -> bool:
	if data.size() != fields.size():
		return false
	for field in fields:
		if not data.has(field):
			return false
	return true


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "state": null}
