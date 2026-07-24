extends CharacterBody3D

const MovementIntent = preload("res://client/controls/movement_intent.gd")
const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")

## Predicción visual local del avatar. El servidor podrá corregirla con
## apply_authoritative_snapshot(); global_position nunca se publica como verdad.

signal preview_target_reached(sequence_id: int)
signal authoritative_snapshot_applied(
	acknowledged_sequence: int,
	error_distance: float,
	hard_snap: bool
)
## Reenvía el frame de impacto del actor (ahí conecta el golpe: sonido + comando).
signal attack_hit_frame(has_weapon: bool)

# Debe coincidir con la velocidad autoritativa del servidor
# (AuthoritativeWorld.DEFAULT_MOVE_SPEED_UNITS_PER_SECOND / 100 = 4.4 m/s, la
# velocidad de carrera canónica del guerrero del run.msa). Si no coincide, la
# predicción se adelanta y el servidor tira del avatar hacia atrás (rubber-band).
# A esta velocidad la animación de correr ya casa con el suelo (sin foot-sliding).
@export var preview_speed := 4.4
@export var target_acceptance_radius := 0.12
@export var hard_snap_distance := 4.0
@export var reconciliation_rate := 9.0
# Reconciliación más blanda mientras dura el golpe: el residuo típico es pequeño
# (la predicción de la root-motion ya recorre el paso del combo) pero si el
# servidor acorta el paso junto al mob (COMBO_ADVANCE_MIN_GAP) la corrección
# vuelve hacia atrás, y a la tasa normal se ve como un tirón.
@export var attack_reconciliation_rate := 4.0

# Velocidad de giro canónica del cliente original (grados/s).
const MAX_TURN_SPEED_DEGREES := 1200.0
const FINE_TURN_SPEED_DEGREES := 500.0

# Clase canónica del personaje local (warrior/assassin/sura/shaman). Determina el
# modelo de cuerpo base del actor. El registro de avatares la fija antes de añadir
# el presentador al árbol, así que _ready() construye ya el cuerpo de la clase.
var class_id := "warrior"
var last_authoritative_position := Vector3.ZERO
var last_acknowledged_sequence := 0
var _active_kind: int = MovementIntent.Kind.STOP
var _active_sequence := 0
var _direction := Vector3.ZERO
var _preview_target := Vector3.ZERO
var _correction_remaining := Vector3.ZERO
var _selection_ring: MeshInstance3D
var _actor: Node3D
var _target_yaw := 0.0
var _has_target_yaw := false


func _ready() -> void:
	add_to_group(&"client_selectable")
	if get_child_count() == 0:
		_build_explicit_placeholder()
	last_authoritative_position = global_position


func submit_local_intent(intent: RefCounted) -> bool:
	if intent == null or not intent.has_method("is_valid") or not intent.call("is_valid"):
		return false
	if intent.sequence_id < _active_sequence:
		return false
	_active_sequence = intent.sequence_id
	_active_kind = intent.kind
	match _active_kind:
		MovementIntent.Kind.DIRECTIONAL:
			_direction = intent.direction
		MovementIntent.Kind.MOVE_TO:
			_preview_target = intent.presentation_target
			_direction = Vector3.ZERO
		_:
			_direction = Vector3.ZERO
			velocity = Vector3.ZERO
	return true


func apply_authoritative_snapshot(
	authoritative_position: Vector3,
	acknowledged_sequence: int
) -> bool:
	if not authoritative_position.is_finite():
		return false
	if acknowledged_sequence < last_acknowledged_sequence:
		return false
	last_acknowledged_sequence = acknowledged_sequence
	last_authoritative_position = authoritative_position
	var error_vector := authoritative_position - global_position
	var error_distance := error_vector.length()
	var hard_snap := error_distance >= hard_snap_distance
	if hard_snap:
		global_position = authoritative_position
		_correction_remaining = Vector3.ZERO
	else:
		_correction_remaining = error_vector
	authoritative_snapshot_applied.emit(
		acknowledged_sequence,
		error_distance,
		hard_snap
	)
	return true


func set_client_selected(is_selected: bool) -> void:
	if _selection_ring != null:
		_selection_ring.visible = is_selected


func get_active_kind() -> int:
	return _active_kind


func get_active_sequence() -> int:
	return _active_sequence


func get_reconciliation_remaining() -> Vector3:
	return _correction_remaining


func _physics_process(delta: float) -> void:
	var safe_delta := minf(maxf(delta, 0.0), 0.1)
	_apply_reconciliation(safe_delta)
	# Al atacar, el original BLOQUEA el movimiento por completo: las motions de
	# ataque son isLock (ActorInstanceMotion.cpp:472-548) y CanMove() es false
	# mientras duran (ActorInstanceBattle.cpp:70-79) — ni se camina ni se rota por
	# input. El único desplazamiento es la root-motion del golpe: se PREDICE aquí
	# repartida a lo largo de la motion (|Accumulation.Y| / duración, hacia el
	# frente), como __AccumulationMovement la aplica frame a frame en el original
	# (ActorInstance.cpp:460-486). El servidor aplica el mismo paso en el hit-frame
	# y la reconciliación de arriba solo corrige el residuo (sin tirones). Al
	# terminar la motion, la tecla mantenida reanuda el movimiento sola.
	if is_attacking():
		velocity = _attack_root_motion_velocity()
		if velocity != Vector3.ZERO:
			move_and_slide()
	else:
		match _active_kind:
			MovementIntent.Kind.DIRECTIONAL:
				_move_directional(safe_delta)
			MovementIntent.Kind.MOVE_TO:
				_move_to_preview_target(safe_delta)
			_:
				velocity = Vector3.ZERO
	_update_facing(safe_delta)
	_update_motion_animation()


# El servidor manda la orientación cuando el avatar está quieto; durante el
# movimiento manda la predicción local. Una sola autoridad evita el conflicto
# que hacía dar tirones a la rotación.
func set_authoritative_yaw(yaw_radians: float) -> void:
	if not is_finite(yaw_radians):
		return
	# Durante el golpe manda la dirección de ataque (face_attack_target), no el yaw
	# de servidor (que solo cambia al moverse y pelearía con el encaramiento al mob).
	if is_attacking():
		return
	if _active_kind == MovementIntent.Kind.STOP:
		_aim_yaw(yaw_radians)


func _aim_yaw(yaw_radians: float) -> void:
	_target_yaw = yaw_radians
	if not _has_target_yaw:
		_has_target_yaw = true
		rotation.y = yaw_radians


# Giro a velocidad angular CONSTANTE hacia la dirección de avance, como el
# cliente original (InstanceBase.cpp:17 c_fDefaultRotationSpeed=1200°/s; giro
# fino = 1200*5/12 = 500°/s cuando el error < 45°). El personaje avanza mientras
# gira y nunca hace strafe. Esto quita la sensación "trabada" del lerp blando.
func _update_facing(delta: float) -> void:
	if not _has_target_yaw:
		return
	var diff := wrapf(_target_yaw - rotation.y, -PI, PI)
	if is_zero_approx(diff):
		rotation.y = _target_yaw
		return
	var turn_speed := deg_to_rad(
		MAX_TURN_SPEED_DEGREES if absf(diff) > deg_to_rad(45.0)
		else FINE_TURN_SPEED_DEGREES
	)
	var step := turn_speed * maxf(delta, 0.0)
	if step >= absf(diff):
		rotation.y = _target_yaw
	else:
		rotation.y = wrapf(rotation.y + signf(diff) * step, -PI, PI)


## Devuelve true si se lanzó un golpe NUEVO (para que el root reproduzca el sonido
## 1× y envíe el comando). false si el actor ignoró la pulsación (mitad de golpe /
## fuera de la ventana de combo), evitando el spam.
func current_combo_index() -> int:
	if _actor != null and _actor.has_method("current_combo_index"):
		return int(_actor.call("current_combo_index"))
	return 0


func play_attack(has_weapon: bool = false) -> bool:
	if _actor != null and _actor.has_method("play_attack"):
		return bool(_actor.call("play_attack", has_weapon))
	return false


func is_attacking() -> bool:
	return _actor != null and _actor.has_method("is_attacking") and bool(_actor.call("is_attacking"))


func set_equipped_weapon(vnum: int) -> void:
	if _actor != null and _actor.has_method("set_weapon"):
		_actor.call("set_weapon", vnum)


func set_equipped_armor(vnum: int) -> void:
	if _actor != null and _actor.has_method("set_body_armor"):
		_actor.call("set_body_armor", vnum)


# Fija la clase del avatar y, si el actor ya existe, intercambia su cuerpo base al
# modelo de la clase. Normalmente el registro fija class_id antes de _ready(), pero
# este setter cubre un cambio de clase posterior sin reconstruir el presentador.
func set_class_id(new_class_id: String) -> void:
	class_id = new_class_id
	if _actor != null and _actor.has_method("set_class_model"):
		_actor.call("set_class_model", new_class_id)


func _update_motion_animation() -> void:
	if _actor == null or not _actor.has_method("play_motion"):
		return
	# No pisar la animación de ataque mientras dura.
	if _actor.has_method("is_attacking") and bool(_actor.call("is_attacking")):
		return
	# Fiel al original: andar vs correr es un toggle de servidor (WALKMODE), no un
	# umbral de velocidad, y por defecto se CORRE (ActorInstance.cpp:544). El port
	# no implementa el modo andar todavía, así que moverse = correr; quieto = wait.
	var planar_speed := Vector3(velocity.x, 0.0, velocity.z).length()
	if planar_speed > 0.3:
		_actor.call("play_motion", "general_run")
	else:
		_actor.call("play_motion", "general_wait")


func _apply_reconciliation(delta: float) -> void:
	if _correction_remaining.length_squared() <= 0.000001:
		_correction_remaining = Vector3.ZERO
		return
	var rate := attack_reconciliation_rate if is_attacking() else reconciliation_rate
	var weight := 1.0 - exp(-rate * delta)
	var correction_step := _correction_remaining * weight
	global_position += correction_step
	_correction_remaining -= correction_step


# Velocidad de la root-motion del golpe en curso, hacia el frente del personaje
# (-Z tras el ajuste de base). El actor la calcula del .msa (paso del combo
# repartido hasta su hit-frame): el mismo paso que el servidor aplica en el
# impacto, predicho aquí para que la reconciliación no tenga que corregir nada.
func _attack_root_motion_velocity() -> Vector3:
	if _actor == null or not _actor.has_method("attack_root_motion_speed"):
		return Vector3.ZERO
	var speed := float(_actor.call("attack_root_motion_speed"))
	if speed <= 0.0:
		return Vector3.ZERO
	var forward := Vector3(-sin(rotation.y), 0.0, -cos(rotation.y))
	return forward * speed


## Encara al personaje hacia una posición del mundo (p. ej. el mob auto-fijado al
## lanzar el golpe): en el original el atacante encara la dirección del ataque
## (NEW_Attack(fDirRot) -> BlendRotation). Gira suave con _update_facing.
func face_attack_target(world_position: Vector3) -> void:
	var to_target := Vector3(
		world_position.x - global_position.x, 0.0, world_position.z - global_position.z
	)
	if to_target.length_squared() < 0.0001:
		return
	_aim_yaw(atan2(-to_target.x, -to_target.z))


func _move_directional(_delta: float) -> void:
	velocity = MovementIntent.normalized_planar(_direction) * preview_speed
	_face_velocity()
	move_and_slide()


func _move_to_preview_target(delta: float) -> void:
	var offset := _preview_target - global_position
	offset.y = 0.0
	var distance := offset.length()
	if distance <= target_acceptance_radius:
		velocity = Vector3.ZERO
		var completed_sequence := _active_sequence
		_active_kind = MovementIntent.Kind.STOP
		preview_target_reached.emit(completed_sequence)
		return
	var direction := offset / distance
	var frame_speed := preview_speed
	if delta > 0.0:
		frame_speed = minf(frame_speed, distance / delta)
	velocity = direction * frame_speed
	_face_velocity()
	move_and_slide()


func _face_velocity() -> void:
	var planar_velocity := Vector3(velocity.x, 0.0, velocity.z)
	if planar_velocity.length_squared() > 0.0001:
		# Godot mira a -Z; el modelo tiene su frente en -Z tras el ajuste de
		# base de Granny. atan2(-x, -z) reproduce el antiguo look_at pero como
		# yaw objetivo que _update_facing interpola de forma suave.
		_aim_yaw(atan2(-velocity.x, -velocity.z))


func _build_explicit_placeholder() -> void:
	var collision := CollisionShape3D.new()
	var capsule_shape := CapsuleShape3D.new()
	capsule_shape.radius = 0.42
	capsule_shape.height = 1.75
	collision.shape = capsule_shape
	collision.position = Vector3.UP * 0.875
	add_child(collision)

	# Construye el cuerpo de la clase del personaje. Se fija el modelo ANTES de
	# entrar al árbol para que el _ready() del actor levante directamente el GLB de
	# la clase (evita construir el guerrero y descartarlo con un swap).
	var actor := WarriorActor.new()
	actor.name = "WarriorActor"
	actor.set_class_model(class_id)
	add_child(actor)
	_actor = actor
	# Reenvía el frame de impacto del actor para que el root reproduzca el sonido y
	# resuelva el golpe (auto-target + comando) en el momento en que conecta el arma.
	actor.attack_hit_frame.connect(func(has_weapon: bool) -> void: attack_hit_frame.emit(has_weapon))

	_selection_ring = MeshInstance3D.new()
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.52
	ring_mesh.outer_radius = 0.62
	var ring_material := StandardMaterial3D.new()
	ring_material.albedo_color = Color(1.0, 0.86, 0.12)
	ring_material.emission_enabled = true
	ring_material.emission = Color(0.35, 0.22, 0.01)
	ring_mesh.material = ring_material
	_selection_ring.mesh = ring_mesh
	_selection_ring.position = Vector3.UP * 0.05
	_selection_ring.visible = false
	add_child(_selection_ring)
