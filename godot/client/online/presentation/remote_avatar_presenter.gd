class_name RemoteAvatarPresenter
extends Node3D
const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")

# Nombres localizados de las 4 clases jugables para la etiqueta flotante del
# remoto. Fail-closed a "Guerrero" para cualquier clase no listada.
const CLASS_NAMES_ES := {
	"warrior": "Guerrero",
	"assassin": "Asesino",
	"sura": "Sura",
	"shaman": "Chamán",
}

var entity_id := 0
var character_id := 0
# Clase canónica del remoto; gobierna el modelo de cuerpo del actor. Fail-closed a
# "warrior" hasta que configure() reciba la clase del world_snapshot.
var class_id := "warrior"
var last_snapshot_sequence := 0
var interpolation_rate := 12.0
var _target_position := Vector3.ZERO
var _target_yaw := 0.0
var _has_target := false
var _actor: Node3D


func _ready() -> void:
	add_to_group(&"client_selectable")
	_build_explicit_placeholder()


func configure(
	new_entity_id: int,
	new_character_id: int,
	new_class_id := "warrior"
) -> void:
	entity_id = new_entity_id
	character_id = new_character_id
	class_id = new_class_id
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
	var previous_position := global_position
	global_position = global_position.lerp(_target_position, weight)
	rotation.y = lerp_angle(rotation.y, _target_yaw, weight)
	if _actor != null and _actor.has_method("play_motion") and delta > 0.0:
		var planar_speed := (
			Vector3(
				global_position.x - previous_position.x,
				0.0,
				global_position.z - previous_position.z,
			).length()
			/ delta
		)
		# Fiel al original: por defecto se corre (no hay modo andar en el port).
		# Moverse = correr; quieto = wait.
		if planar_speed > 0.3:
			_actor.call("play_motion", "general_run")
		else:
			_actor.call("play_motion", "general_wait")


func _build_explicit_placeholder() -> void:
	_actor = WarriorActor.new()
	_actor.name = "WarriorActor"
	# Igual que el avatar local: fija el modelo de clase ANTES de entrar al árbol
	# para que el _ready() del actor construya el cuerpo de la clase del remoto.
	_actor.set_class_model(class_id)
	add_child(_actor)

	var label := Label3D.new()
	label.text = String(CLASS_NAMES_ES.get(class_id, "Guerrero"))
	label.font_size = 22
	label.outline_size = 5
	label.position = Vector3.UP * 2.15
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
