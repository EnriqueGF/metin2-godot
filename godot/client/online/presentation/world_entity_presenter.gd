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
	record = new_record.duplicate(true)
	if _actor != null and _has_smooth_target:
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
	# Color canónico del EFFECT_HIT (blow_1_low.mse): naranja cálido aditivo.
	mat.albedo_color = Color(1.0, 0.517647, 0.286275)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.517647, 0.286275)
	mat.emission_energy_multiplier = 3.0
	mesh.material = mat
	sparks.mesh = mesh
	add_child(sparks)
	sparks.emitting = true
	var life := sparks.lifetime + 0.15
	var tween := create_tween()
	tween.tween_interval(life)
	tween.tween_callback(sparks.queue_free)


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
	var weight := 1.0 - exp(-10.0 * clampf(delta, 0.0, 0.1))
	var previous := global_position
	global_position = global_position.lerp(_target_position, weight)
	var alive := entity_kind != "mob" or bool(record.get("alive", false))
	if not alive:
		return
	# No pisar la animación de ataque del mob mientras dura (la gatea el WarriorActor
	# con is_attacking); al terminar el golpe se reanuda la locomoción normal.
	if _actor.has_method("is_attacking") and bool(_actor.call("is_attacking")):
		return
	var planar := Vector3(
		global_position.x - previous.x, 0.0, global_position.z - previous.z
	)
	if delta > 0.0 and planar.length() / delta > 0.2:
		look_at(global_position + planar, Vector3.UP)
		if _actor.has_method("play_motion"):
			_actor.call(
				"play_motion",
				"general_run" if planar.length() / delta > 3.5 else "general_walk",
			)
	elif _actor.has_method("play_motion"):
		_actor.call("play_motion", "general_wait")


## Reproduce la animación de ataque del mob (general_attack). La dispara el root
## cuando el jugador recibe daño de este mob (inferido por su caída de HP, ya que los
## eventos de gameplay no viajan por el cable; solo snapshots). El WarriorActor gatea
## is_attacking mientras dura, así la locomoción no la pisa.
func play_attack_animation() -> void:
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
	var display_name := str(record.get("name", "vnum %d" % vnum))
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
				# Pila de yang: cantidad + tono dorado.
				_label.text = "%d Yang%s" % [int(record.get("amount", 0)), reserved]
				_base_color = Color(0.93, 0.78, 0.20)
			else:
				_label.text = "%s x%d%s" % [
					display_name,
					int(record.get("count", 1)),
					reserved,
				]
	if _actor != null and _actor.has_method("play_motion"):
		if entity_kind == "mob" and not bool(record.get("alive", false)):
			_actor.call("play_motion", "general_dead")
		elif not (_actor.has_method("is_attacking") and bool(_actor.call("is_attacking"))):
			# Reposo salvo mientras dura la animación de ataque del mob.
			_actor.call("play_motion", "general_wait")
	_apply_color()


func _apply_color() -> void:
	if _material == null:
		return
	_material.albedo_color = _base_color.lightened(0.3) if _selected else _base_color
	_material.emission_enabled = _selected
	_material.emission = Color(1.0, 0.72, 0.12) if _selected else Color.BLACK
	_material.emission_energy_multiplier = 0.55 if _selected else 0.0
