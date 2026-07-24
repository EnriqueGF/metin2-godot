class_name OnlineWorldEntityPresenter
extends Node3D

const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Personajes canónicos ya extraídos por vnum; el resto conserva el
# placeholder geométrico explícito. Los mobs de campo (lobo 102, jabalí 108,
# oso 110, tigre 114) ya tienen su GLB extraído en
# generated/gr2-spike/<folder>-character/portable/model.glb, así que se mapean a
# su malla canónica igual que el Perro Salvaje (stray_dog).
const CHARACTER_BY_VNUM := {
	101: "stray_dog",
	102: "wolf",
	108: "wild_boar",
	110: "bear",
	114: "tiger",
	9001: "arms",
	9002: "defence",
	9003: "goods",
	9005: "hotel_grandfa",
	9006: "hotel_grandma",
	20001: "alchemist",
	20002: "auntie",
	20009: "oldster",
	20016: "blacksmith",
	20354: "guard_leader",
}

## Se emite cuando un mob pierde HP entre snapshots (para el sonido de daño).
signal took_damage(vnum: int)
## Se emite cuando el mob pasa de vivo a muerto entre snapshots: ese es el momento
## de la muerte visible (el cadáver permanece 10 s más antes de retirarse).
signal died(vnum: int)

var entity_kind := ""
var entity_id := 0
var vnum := 0
var record: Dictionary = {}

var _mesh: MeshInstance3D
var _label: Label3D
var _body: StaticBody3D
var _material: StandardMaterial3D
var _base_color := Color.WHITE
var _selected := false
var _actor: Node3D
var _actor_character := ""
var _target_position := Vector3.ZERO
var _has_smooth_target := false
# Temblor de impacto (Shake(100) del original): fin del temblor en ms y semilla de
# desplazamiento aleatorio aplicado al actor visual durante 100 ms tras cada golpe.
var _shake_ends_at_ms := 0
# Empuje en curso (knockback): el desplazamiento grande de un mob VIVO se anima
# con ease-out de 2 s, como el blend del TEMP_Push/SetLastPosition original
# (PhysicsObject.cpp:110-117, fBlendingTime = 2.0 s), no con el lerp normal.
var _push_tween: Tween
# Tumbado tras el derribo (sin motion de levantarse): la locomoción no pisa la
# pose hasta que expira (≈ los 43 ticks del knockdown autoritativo).
var _lying_until_ms := 0
# Destino del deslizamiento en curso (para no reiniciar el tween por snapshot).
var _push_destination := Vector3.INF
# Último instante en que el OBJETIVO autoritativo se movió: es la señal estable de
# locomoción (la distancia al objetivo oscila con el lerp entre snapshots y hacía
# parpadear run/wait, reiniciando la motion sin parar).
var _target_moved_ms := 0


func configure(new_record: Dictionary) -> bool:
	var new_kind := str(new_record.get("kind", ""))
	var new_entity_id := int(new_record.get("entity_id", 0))
	if new_kind not in ["mob", "npc", "drop"] or new_entity_id <= 0:
		return false
	if _mesh == null:
		_build_placeholder(new_kind)
	elif new_kind != entity_kind:
		return false
	entity_kind = new_kind
	entity_id = new_entity_id
	vnum = int(new_record.get("vnum", 0))
	record = new_record.duplicate(true)
	name = "%s_%d" % [entity_kind.capitalize(), entity_id]
	add_to_group(&"client_selectable")
	set_meta("kind", entity_kind)
	set_meta("entity_id", entity_id)
	set_meta("vnum", vnum)
	_maybe_attach_actor()
	_update_label_and_color()
	return true


func _maybe_attach_actor() -> void:
	var target_character := str(CHARACTER_BY_VNUM.get(vnum, ""))
	if target_character.is_empty():
		target_character = GameplayCatalog.patrol_model_for(vnum)
	if target_character.is_empty() and GameplayCatalog.is_metin_stone(vnum):
		target_character = "metinstone"
	if target_character.is_empty() and entity_kind == "mob":
		# FOLDER del mob_proto: cualquier vnum cuya carpeta de modelo ya esté
		# extraída resuelve su GLB (los lobos 103-107 comparten "wolf", etc.).
		# Sin GLB en disco se conserva el placeholder explícito.
		var folder := str(GameplayCatalog.mob(vnum).get("model_folder", ""))
		if not folder.is_empty() and FileAccess.file_exists(WarriorActor.model_path_for(folder)):
			target_character = folder
	if target_character.is_empty() or _actor_character == target_character:
		return
	if _actor != null:
		_actor.queue_free()
	_actor = WarriorActor.new()
	_actor.set("character_id", target_character)
	_actor.name = "CharacterActor"
	add_child(_actor)
	_actor_character = target_character
	if _mesh != null:
		_mesh.visible = false


func apply_authoritative_record(new_record: Dictionary, position: Vector3) -> bool:
	if (
		int(new_record.get("entity_id", 0)) != entity_id
		or str(new_record.get("kind", "")) != entity_kind
		or not position.is_finite()
	):
		return false
	# Daño flotante: si un mob pierde HP entre snapshots, muestra el número que
	# sube y se desvanece sobre él (como el CTextTail de daño del cliente original)
	# y avisa para reproducir su gruñido de daño (monster/<mob>/damage_*.wav).
	if entity_kind == "mob":
		var lost_hp := int(record.get("hp", 0)) - int(new_record.get("hp", 0))
		if lost_hp > 0:
			_spawn_damage_number(lost_hp)
			_spawn_hit_effect()
			_shake_on_hit()
			took_damage.emit(vnum)
		if bool(record.get("alive", false)) and not bool(new_record.get("alive", false)):
			died.emit(vnum)
	record = new_record.duplicate(true)
	if _actor != null and _has_smooth_target:
		# Desplazamiento GRANDE de un mob vivo = empuje/derribo: se anima con el
		# ease-out canónico de 2 s y al aterrizar suena el golpe contra el suelo.
		var sliding := _push_tween != null and _push_tween.is_valid() and _push_tween.is_running()
		if (
			entity_kind == "mob"
			and bool(record.get("alive", false))
			and is_inside_tree()
			and (position - global_position).length() > 2.0
			and (not sliding or (position - _push_destination).length() > 0.5)
		):
			_start_push_slide(position)
		elif (position - _target_position).length() > 0.05:
			# El servidor ha desplazado al mob: locomoción activa.
			_target_moved_ms = Time.get_ticks_msec()
		_target_position = position
	else:
		global_position = position
		_target_position = position
		_has_smooth_target = _actor != null
	set_meta("vnum", int(record.get("vnum", 0)))
	_update_label_and_color()
	return true


func _spawn_damage_number(amount: int) -> void:
	# Requiere estar en el árbol para crear el Tween; en tests sin escena se omite.
	if not is_inside_tree():
		return
	var damage_label := Label3D.new()
	damage_label.name = "DamageNumber"
	damage_label.text = "-%d" % amount
	damage_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	damage_label.no_depth_test = true
	damage_label.font_size = 40
	damage_label.outline_size = 8
	damage_label.modulate = Color(1.0, 0.86, 0.2)
	damage_label.outline_modulate = Color(0.12, 0.03, 0.0)
	var rise_from := 2.4
	damage_label.position = Vector3(0.0, rise_from, 0.0)
	add_child(damage_label)
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(damage_label, "position:y", rise_from + 1.3, 0.85)
	tween.tween_property(damage_label, "modulate:a", 0.0, 0.85)
	tween.chain().tween_callback(damage_label.queue_free)


# Chispa de impacto al conectar un golpe: un breve estallido de partículas
# emisivas a la altura del pecho, aproximación Alpha del EFFECT_HIT del cliente
# original (cuyos .mse aún no están portados). Se autolibera al terminar.
func _spawn_hit_effect() -> void:
	if not is_inside_tree():
		return
	var sparks := CPUParticles3D.new()
	sparks.name = "HitSpark"
	sparks.position = Vector3(0.0, 1.0, 0.0)
	sparks.one_shot = true
	sparks.explosiveness = 1.0
	sparks.amount = 14
	sparks.lifetime = 0.28
	sparks.direction = Vector3.UP
	sparks.spread = 180.0
	sparks.initial_velocity_min = 1.5
	sparks.initial_velocity_max = 3.5
	sparks.gravity = Vector3(0.0, -6.0, 0.0)
	sparks.scale_amount_min = 0.05
	sparks.scale_amount_max = 0.11
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	# Brillo amarillo-dorado del EFFECT_HIT del original (aditivo).
	var glow := Color(1.0, 0.86, 0.32)
	mat.albedo_color = glow
	mat.emission_enabled = true
	mat.emission = glow
	mat.emission_energy_multiplier = 6.0
	mesh.material = mat
	sparks.mesh = mesh
	add_child(sparks)
	sparks.emitting = true
	# Destello central: un breve estallido de luz amarilla que se expande y desvanece
	# (el "brillo" de impacto del Metin original), además de las chispas.
	_spawn_hit_flash(glow)
	var life := sparks.lifetime + 0.15
	var tween := create_tween()
	tween.tween_interval(life)
	tween.tween_callback(sparks.queue_free)


# Destello aditivo de impacto: una esfera amarilla brillante que se expande y se
# apaga en ~0.14 s. Es el golpe de luz ("brillo") que acompaña al hit en el original.
func _spawn_hit_flash(glow: Color) -> void:
	var flash := MeshInstance3D.new()
	flash.name = "HitFlash"
	flash.position = Vector3(0.0, 1.0, 0.0)
	var sphere := SphereMesh.new()
	sphere.radius = 0.28
	sphere.height = 0.56
	flash.mesh = sphere
	var fmat := StandardMaterial3D.new()
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fmat.albedo_color = Color(glow.r, glow.g, glow.b, 0.9)
	fmat.emission_enabled = true
	fmat.emission = glow
	fmat.emission_energy_multiplier = 8.0
	flash.material_override = fmat
	add_child(flash)
	flash.scale = Vector3.ONE * 0.4
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(flash, "scale", Vector3.ONE * 1.5, 0.14)
	tween.tween_property(fmat, "albedo_color:a", 0.0, 0.14)
	tween.chain().tween_callback(flash.queue_free)


## Se emite cuando el mob empujado toca el suelo (fin del deslizamiento), para el
## sonido de caída.
signal knocked_down(vnum: int)


# Desliza el mob empujado hasta su destino con ease-out de 2.0 s (el blend del
# empuje original: CEaseOutInterpolation, PhysicsObject.cpp:110-117 + MapUtil.cpp
# :259-276). Mientras dura, el lerp normal de _process queda suspendido.
func _start_push_slide(destination: Vector3) -> void:
	_push_destination = destination
	if _push_tween != null and _push_tween.is_valid():
		_push_tween.kill()
	# Derribo visible: FRONT_KNOCKDOWN del motlist (motion_32 en la extracción
	# masiva; RaceMotionData 32.msa) con fallback a general_dead (los GLB del
	# spike solo traen el set general: el mob cae "muerto" y se levanta después).
	_play_first_motion(["motion_32", "general_damage_flying", "general_dead"])
	_push_tween = create_tween()
	_push_tween.tween_property(self, "global_position", destination, 2.0) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_push_tween.tween_callback(func() -> void:
		# FRONT_STANDUP (motion_33 / 33.msa) si el GLB lo trae; si no, el mob se
		# queda tumbado lo que dura el derribo autoritativo (KNOCKDOWN_TICKS) y la
		# locomoción lo "levanta" al volver a moverse.
		if not _try_first_motion(["motion_33", "general_stand_up"]):
			_lying_until_ms = Time.get_ticks_msec() + 2150
		knocked_down.emit(vnum)
	)


# Reproduce la primera motion disponible de la lista (los GLB de mob no siempre
# traen el set completo de derribo extraído).
func _play_first_motion(motions: Array) -> void:
	_try_first_motion(motions)


func _try_first_motion(motions: Array) -> bool:
	if _actor == null or not _actor.has_method("play_motion"):
		return false
	for motion in motions:
		if bool(_actor.call("play_motion", str(motion))):
			return true
	return false


# Temblor de impacto: arranca 100 ms de sacudida del actor visual, como el Shake(100)
# del cliente original (ActorInstanceBattle.cpp:721) en cada golpe recibido.
func _shake_on_hit() -> void:
	_shake_ends_at_ms = Time.get_ticks_msec() + 100


# Aplica el desplazamiento aleatorio del temblor al actor visual (±10 u source ≈
# ±0.1 m) mientras dura; al terminar, lo devuelve a su origen local.
func _apply_hit_shake() -> void:
	if _actor == null:
		return
	if Time.get_ticks_msec() < _shake_ends_at_ms:
		_actor.position = Vector3(
			randf_range(-0.1, 0.1), randf_range(-0.1, 0.1), randf_range(-0.1, 0.1)
		)
	elif _actor.position != Vector3.ZERO:
		_actor.position = Vector3.ZERO


func _process(delta: float) -> void:
	_apply_hit_shake()
	if not _has_smooth_target or _actor == null:
		return
	# Con un empuje en curso, el tween ease-out manda sobre el lerp normal.
	if _push_tween != null and _push_tween.is_valid() and _push_tween.is_running():
		return
	var weight := 1.0 - exp(-10.0 * clampf(delta, 0.0, 0.1))
	var previous := global_position
	global_position = global_position.lerp(_target_position, weight)
	var alive := entity_kind != "mob" or bool(record.get("alive", false))
	if not alive:
		_try_first_motion(["general_dead", "20_1"])
		return
	# No pisar la animación de ataque del mob mientras dura (la gatea el WarriorActor
	# con is_attacking); al terminar el golpe se reanuda la locomoción normal.
	if _actor.has_method("is_attacking") and bool(_actor.call("is_attacking")):
		return
	# Derribado: mientras dura el tumbado no se pisa la pose con la locomoción.
	if Time.get_ticks_msec() < _lying_until_ms:
		return
	# Locomoción activa mientras el objetivo autoritativo siga moviéndose (con
	# 250 ms de histéresis sobre la cadencia de snapshots de 50 ms): estable, sin
	# parpadeo run/wait aunque el lerp converja entre snapshots.
	if Time.get_ticks_msec() - _target_moved_ms < 250:
		var planar := Vector3(
			global_position.x - previous.x, 0.0, global_position.z - previous.z
		)
		if planar.length_squared() > 0.000001:
			# Convención de facing de los avatares (atan2(-x,-z)).
			rotation.y = atan2(-planar.x, -planar.z)
		if _actor.has_method("play_motion"):
			# Los mobs corren a ~300 u/s (proto MOVE_SPEED): desplazarse es correr;
			# fallback a walk si el GLB no trae run.
			if not bool(_actor.call("play_motion", "general_run")):
				_actor.call("play_motion", "general_walk")
	elif _actor.has_method("play_motion"):
		_actor.call("play_motion", "general_wait")


## Reproduce la animación de ataque del mob (general_attack). La dispara el root
## cuando el jugador recibe daño de este mob (inferido por su caída de HP, ya que los
## eventos de gameplay no viajan por el cable; solo snapshots). El WarriorActor gatea
## is_attacking mientras dura, así la locomoción no la pisa.
func play_attack_animation(face_world_position: Vector3 = Vector3.INF) -> void:
	# Orientar al mob HACIA el jugador antes de golpear (en el original el atacante
	# encara a su objetivo). Sin esto atacaba con el facing que traía (de espaldas).
	if face_world_position.is_finite():
		var to_player := Vector3(
			face_world_position.x - global_position.x,
			0.0,
			face_world_position.z - global_position.z,
		)
		if to_player.length() > 0.001:
			rotation.y = atan2(-to_player.x, -to_player.z)
	if _actor != null and _actor.has_method("play_attack"):
		_actor.call("play_attack", false)


func set_client_selected(value: bool) -> void:
	_selected = value
	_apply_color()
	_label.outline_modulate = Color(1.0, 0.85, 0.15) if value else Color.BLACK
	_label.outline_size = 10 if value else 5


func selection_record() -> Dictionary:
	return record.duplicate(true)


func _build_placeholder(kind: String) -> void:
	_mesh = MeshInstance3D.new()
	_mesh.name = "PlaceholderMesh"
	_material = StandardMaterial3D.new()
	_material.roughness = 0.82
	_mesh.material_override = _material
	add_child(_mesh)

	_body = StaticBody3D.new()
	_body.name = "SelectionBody"
	add_child(_body)
	var collision := CollisionShape3D.new()
	collision.name = "SelectionShape"
	_body.add_child(collision)

	_label = Label3D.new()
	_label.name = "EntityLabel"
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.font_size = 34
	_label.outline_size = 5
	_label.modulate = Color.WHITE
	add_child(_label)

	match kind:
		"mob":
			var capsule_mesh := CapsuleMesh.new()
			capsule_mesh.radius = 0.55
			capsule_mesh.height = 1.8
			_mesh.mesh = capsule_mesh
			_mesh.position.y = 0.9
			var capsule_shape := CapsuleShape3D.new()
			capsule_shape.radius = 0.62
			capsule_shape.height = 1.9
			collision.shape = capsule_shape
			collision.position.y = 0.95
			_label.position.y = 2.15
			_base_color = Color(0.76, 0.19, 0.13)
		"npc":
			var cylinder_mesh := CylinderMesh.new()
			cylinder_mesh.top_radius = 0.48
			cylinder_mesh.bottom_radius = 0.62
			cylinder_mesh.height = 1.9
			_mesh.mesh = cylinder_mesh
			_mesh.position.y = 0.95
			var cylinder_shape := CylinderShape3D.new()
			cylinder_shape.radius = 0.66
			cylinder_shape.height = 2.0
			collision.shape = cylinder_shape
			collision.position.y = 1.0
			_label.position.y = 2.25
			_base_color = Color(0.15, 0.48, 0.86)
		"drop":
			var sphere_mesh := SphereMesh.new()
			sphere_mesh.radius = 0.3
			sphere_mesh.height = 0.6
			_mesh.mesh = sphere_mesh
			_mesh.position.y = 0.32
			var sphere_shape := SphereShape3D.new()
			sphere_shape.radius = 0.38
			collision.shape = sphere_shape
			collision.position.y = 0.38
			_label.position.y = 0.95
			_base_color = Color(1.0, 0.72, 0.08)
	_apply_color()


func _update_label_and_color() -> void:
	var display_name := str(record.get("name", ""))
	if display_name.is_empty() and entity_kind == "mob":
		# Nombre real del proto convertido (overlay del catálogo); si los datos
		# generados no están, el vnum queda visible (fail-visible).
		display_name = str(GameplayCatalog.mob(vnum).get("display_name_es", ""))
	if display_name.is_empty():
		display_name = "vnum %d" % vnum
	match entity_kind:
		"mob":
			_label.text = "%s · HP %d/%d" % [
				display_name,
				int(record.get("hp", 0)),
				int(record.get("max_hp", 0)),
			]
			_base_color = (
				Color(0.76, 0.19, 0.13)
				if bool(record.get("alive", false))
				else Color(0.32, 0.32, 0.32)
			)
			_body.collision_layer = 1 if bool(record.get("alive", false)) else 0
		"npc":
			_label.text = "%s · %s" % [display_name, str(record.get("role", "npc"))]
			_base_color = (
				Color(0.16, 0.66, 0.38)
				if str(record.get("role", "")) == "shop"
				else Color(0.15, 0.48, 0.86)
			)
		"drop":
			var reserved := (
				"" if bool(record.get("pickup_allowed", false)) else " · reservado"
			)
			if str(record.get("drop_kind", "item")) == "gold":
				# Pila de yang: cantidad + tono dorado y forma de montón de monedas
				# (placeholder explícito: el modelo de dinero del pack no está
				# extraído aún; la esfera genérica "no parecía nada").
				_label.text = "%d Yang%s" % [int(record.get("amount", 0)), reserved]
				_base_color = Color(0.93, 0.78, 0.20)
				_apply_gold_pile_visual()
			else:
				_label.text = "%s x%d%s" % [
					display_name,
					int(record.get("count", 1)),
					reserved,
				]
	# La locomoción/pose NO se toca aquí: este refresco corre en cada snapshot
	# (20 Hz) y pisaba la carrera y la caída con general_wait. Vive en _process.
	_apply_color()


# Montoncito de monedas doradas: 3 cilindros planos apilados con brillo metálico.
var _gold_visual_applied := false


func _apply_gold_pile_visual() -> void:
	if _gold_visual_applied or _mesh == null:
		return
	_gold_visual_applied = true
	_mesh.visible = false
	var gold_material := StandardMaterial3D.new()
	gold_material.albedo_color = Color(0.95, 0.8, 0.22)
	gold_material.metallic = 0.85
	gold_material.roughness = 0.25
	gold_material.emission_enabled = true
	gold_material.emission = Color(0.35, 0.26, 0.04)
	for coin_index in range(3):
		var coin := MeshInstance3D.new()
		coin.name = "GoldCoin%d" % coin_index
		var disc := CylinderMesh.new()
		disc.top_radius = 0.22 - 0.04 * coin_index
		disc.bottom_radius = 0.24 - 0.04 * coin_index
		disc.height = 0.07
		disc.material = gold_material
		coin.mesh = disc
		coin.position = Vector3(
			0.03 * (coin_index % 2), 0.05 + 0.07 * coin_index, -0.02 * coin_index
		)
		add_child(coin)


func _apply_color() -> void:
	if _material == null:
		return
	_material.albedo_color = _base_color.lightened(0.3) if _selected else _base_color
	_material.emission_enabled = _selected
	_material.emission = Color(1.0, 0.72, 0.12) if _selected else Color.BLACK
	_material.emission_energy_multiplier = 0.55 if _selected else 0.0
