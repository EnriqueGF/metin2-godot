class_name WarriorActor
extends Node3D

## Actor 3D de personajes canónicos convertidos a GLB skinned (Guerrero,
## NPC y mobs extraídos con el pipeline de personajes). Reutilizable en
## select/create, jugadores, NPC y mobs. Si el GLB no está generado, el fallo
## es explícito y visible; nunca un fallback silencioso.

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

## Se emite cuando la motion de ataque en curso alcanza su FRAME DE IMPACTO real
## (AttackingStartTime / MotionEventData del .msa), no al lanzar el golpe. El root lo
## usa para reproducir el sonido de golpe sincronizado con el impacto — como el
## SoundEventProcess del cliente original, que dispara el sonido en el frame exacto.
signal attack_hit_frame(has_weapon: bool)

const DEFAULT_CHARACTER := "warrior_m"
# Mapa de clase canónica -> nombre del modelo GLB de cuerpo base. Las cuatro clases
# jugables tienen su cuerpo extraído en generated/gr2-spike/<modelo>-character
# (verificado: cada uno trae el set general_* y las animaciones intro_*). Vive en el
# actor (cliente) y NO en el gameplay_catalog compartido: el servidor autoritativo
# no depende del modelo visible. Provenance de los nombres: PC_JOB del cliente
# original (JOB_WARRIOR->warrior, JOB_ASSASSIN->assassin, JOB_SURA->sura,
# JOB_SHAMAN->shaman; el sufijo _m es el shape masculino de introCreate.py).
# "warrior" resuelve a DEFAULT_CHARACTER (warrior_m -> warrior-character), que es
# el mismo GLB y mantiene el pelo overlay del guerrero.
const CLASS_BODY_MODELS := {
	"warrior": DEFAULT_CHARACTER,
	"assassin": "assassin_m",
	"sura": "sura_m",
	"shaman": "shaman_m",
}
# Modelo de pelo del guerrero (GLB skinned aparte, malla anclada a Bip01 Head).
# Se superpone al cuerpo y se anima en sincronía con él.
const HAIR_CHARACTER := "warrior-hair"
const LOOPING_MOTIONS: Array[String] = [
	"intro_wait",
	"intro_not_selected",
	"general_wait",
	"general_walk",
	"general_run",
	# Pose de locomoción con espada de una mano (onehand_sword/{wait,walk,run}):
	# cuando el arma está equipada, el personaje adopta la postura de arma.
	"sword_wait",
	"sword_walk",
	"sword_run",
]
# Golpe desarmado (puñetazo) del set general.
const GENERAL_ATTACK_MOTION := "general_attack"
# Cadena de combo de espada de una mano EN ORDEN, como el ComboIndexVector del
# cliente original (onehand_sword/combo_01,02,03 => NAME_COMBO_ATTACK_1..3). Por
# defecto son 3 golpes (la habilidad Combo sube el número con libros hasta 7). El
# último golpe derriba y desplaza al mob (knockback), resuelto en el servidor.
const SWORD_COMBO_MOTIONS: Array[String] = [
	"sword_combo_1",
	"sword_combo_2",
	"sword_combo_3",
	"sword_combo_4",
]
# Fallback si el GLB aún no trae los combos: los ataques normales de espada
# (onehand_sword/attack{,_1,_2}). Si tampoco existen, play_attack cae al puñetazo.
const SWORD_ATTACK_MOTIONS: Array[String] = [
	"sword_attack",
	"sword_attack_1",
	"sword_attack_2",
]
# Remapeo de la locomoción general a la postura de espada cuando hay arma equipada.
const SWORD_STANCE_MOTIONS := {
	"general_wait": "sword_wait",
	"general_walk": "sword_walk",
	"general_run": "sword_run",
}
# Fracción de la motion a partir de la cual se admite encadenar el siguiente golpe.
# Valor REAL por motion = DirectInputTime / MotionDuration del .msa canónico
# (onehand_sword/combo_0*.msa, Group ComboInputData). Antes de esta fracción, pulsar
# de nuevo NO relanza la motion (elimina el spam de sonido/animación).
#   combo_01: 0.5333/1.0000 = 0.533   combo_02: 0.5432/0.9333 = 0.582
#   combo_03: 0.4185/1.0667 = 0.392   combo_04: 1.0577/1.2667 = 0.835 (finisher)
const COMBO_INPUT_RATIO_BY_MOTION := {
	"sword_combo_1": 0.533,
	"sword_combo_2": 0.582,
	"sword_combo_3": 0.392,
	"sword_combo_4": 0.835,
}
# Fracción por defecto para las motions sin ComboInputData propio (ataques sueltos,
# puño): la del primer combo de espada.
const COMBO_INPUT_RATIO := 0.533
# Fracción de la motion en la que CONECTA el golpe (frame de impacto). Valor REAL =
# AttackingStartTime/MotionDuration del .msa (combo_04 lo lleva en MotionEventData
# Event01: 0.659/1.267). Ahí suena el golpe y se resuelve el daño/empuje, como el
# SoundEventProcess/colisión del cliente original — NO al lanzar el swing.
#   combo_01: 0.192/1.000=0.192  combo_02: 0.215/0.933=0.231
#   combo_03: 0.181/1.067=0.169  combo_04: 0.659/1.267=0.521 (mucho más tardío)
const HIT_FRAME_RATIO_BY_MOTION := {
	"sword_combo_1": 0.192,
	"sword_combo_2": 0.231,
	"sword_combo_3": 0.169,
	"sword_combo_4": 0.521,
}
const HIT_FRAME_RATIO_DEFAULT := 0.20
# Blend (cross-fade) entre golpes de combo (fBlendTime=0.1 del cliente original).
const ATTACK_COMBO_BLEND := 0.1
# Velocidad de reproducción de las motions de golpe = fSpeedRatio del SetAttackSpeed
# canónico: `CInstanceBase::SetAttackSpeed(uAtkSpd/100.0f)` (InstanceBaseMovement.cpp:11).
# A velocidad de ataque BASE (uAtkSpd=100, todas las clases en el alpha) el ratio es
# 1.0 → la motion va a su velocidad natural, NO acelerada. Escalará solo cuando existan
# items/afecciones de POINT_ATT_SPEED (ratio = att_speed/100). El ritmo del combo lo
# marca entonces el DirectInputTime real por motion, no un multiplicador inventado.
const ATTACK_PLAYBACK_SPEED := 1.0
# Estela del arma: vida (CWeaponTrace m_fLifeTime=0.18) y largo de hoja aprox.
const WEAPON_TRACE_LIFETIME := 0.18
const WEAPON_TRACE_TIP_OFFSET := 0.85

static var _cached_models: Dictionary = {}

var character_id := DEFAULT_CHARACTER
var status: Dictionary = {}
var _player: AnimationPlayer
var _current_motion := ""
var _attacking := false
# Nombre del golpe en curso; is_attacking() se libera cuando ESTE termina.
var _attack_motion := ""
# ¿Ya se ha emitido attack_hit_frame para el golpe en curso? (una vez por swing)
var _hit_frame_fired := false
# Índice del golpe de combo en curso (0=primero). Avanza al encadenar dentro de
# la ventana de combo y se reinicia al volver a reposo (como m_dwcurComboIndex del
# cliente original, ActorInstanceBattle.cpp).
var _combo_index := 0
var _hair_player: AnimationPlayer
var _skeleton: Skeleton3D
var _weapon_attachment: Node3D
# Estela del arma (aprox del CWeaponTrace original, vida 0.18 s): mientras dura el
# golpe se muestrea la posición del arma y se dibuja un ribbon fundente aditivo.
var _weapon_trace: MeshInstance3D
var _weapon_trace_mesh: ImmediateMesh
var _trace_samples: Array = []
var _equipped_weapon_vnum := 0
# Nodo de base/escala Granny que contiene el cuerpo, el pelo, el esqueleto y el
# arma. Al cambiar de armadura se libera entero y se reconstruye con el nuevo
# modelo. _current_body_path cachea la ruta del GLB de cuerpo cargado.
var _placement: Node3D
var _current_body_path := ""
var _equipped_armor_vnum := 0


## Nombre del modelo GLB de cuerpo base para una clase jugable. Fail-closed al
## cuerpo del guerrero (DEFAULT_CHARACTER) si la clase es desconocida; los
## llamadores validan la clase antes con GameplayCatalog.SUPPORTED_CLASSES.
static func class_model_for(class_id: String) -> String:
	return String(CLASS_BODY_MODELS.get(class_id, DEFAULT_CHARACTER))


static func model_path_for(target_character: String) -> String:
	var directory := (
		"warrior-character"
		if target_character == DEFAULT_CHARACTER
		else "%s-character" % target_character
	)
	return ProjectSettings.globalize_path(
		"res://../generated/gr2-spike/%s/portable/model.glb" % directory
	).simplify_path()


static func load_model(target_character: String = DEFAULT_CHARACTER) -> Dictionary:
	if _cached_models.has(target_character):
		return _cached_models[target_character]
	var absolute_path := model_path_for(target_character)
	var result: Dictionary
	if not FileAccess.file_exists(absolute_path):
		result = {
			"ok": false,
			"code": "CHARACTER_GLB_MISSING",
			"detail": absolute_path,
		}
	else:
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		var load_error := document.append_from_file(absolute_path, state)
		if load_error != OK:
			result = {
				"ok": false,
				"code": "CHARACTER_GLB_INVALID",
				"detail": "%s error=%d" % [absolute_path, load_error],
			}
		else:
			var scene := document.generate_scene(state)
			if scene == null:
				result = {
					"ok": false,
					"code": "CHARACTER_GLB_EMPTY_SCENE",
					"detail": absolute_path,
				}
			else:
				_own_recursive(scene, scene)
				var packed := PackedScene.new()
				var pack_error := packed.pack(scene)
				scene.free()
				if pack_error != OK:
					result = {
						"ok": false,
						"code": "CHARACTER_GLB_PACK_FAILED",
						"detail": "%s error=%d" % [absolute_path, pack_error],
					}
				else:
					result = {"ok": true, "scene": packed, "detail": absolute_path}
	# Solo se cachean las cargas CON ÉXITO: un fallo (GLB ausente/ilegible) no se
	# memoriza, así un modelo que aparezca más tarde carga en el siguiente intento
	# sin reiniciar el cliente (evita que el placeholder magenta se quede pegado).
	if bool(result.get("ok", false)):
		_cached_models[target_character] = result
	return result


static func _own_recursive(node: Node, owner_node: Node) -> void:
	for child: Node in node.get_children():
		child.owner = owner_node
		_own_recursive(child, owner_node)


func _ready() -> void:
	_build_body(character_id)


# Construye (o reconstruye) el modelo de cuerpo bajo un nodo de placement propio.
# Reutilizado por _ready() y por el intercambio de armadura: toda la maquinaria de
# base Granny, esqueleto, animaciones y pelo vive aquí para no duplicarla.
func _build_body(model_name: String) -> void:
	status = load_model(model_name)
	if not bool(status.get("ok", false)):
		_build_explicit_failure()
		return
	# Granny: 100 unidades por metro, Z-up, +Y hacia delante. Godot: Y-up,
	# -Z hacia delante. raw (x, y, z) -> godot (x, z, -y).
	var placement := Node3D.new()
	placement.name = "LegacyBasisPlacement"
	placement.basis = Basis(
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 1.0, 0.0)
	)
	placement.scale = Vector3.ONE * 0.01
	# El modelo Granny queda mirando a +Z tras el ajuste de base, pero el mundo
	# (servidor y predicción del cliente) usa la convención de frente -Z. Giramos
	# el modelo 180° para alinearlo: así el avatar mira hacia su dirección de
	# avance en vez de ir de espaldas. El preview compensa este giro.
	placement.basis = Basis(Vector3.UP, PI) * placement.basis
	add_child(placement)
	_placement = placement
	_current_body_path = model_path_for(model_name)
	var instance: Node = (status.scene as PackedScene).instantiate()
	placement.add_child(instance)
	_player = _find_animation_player(instance)
	if _player == null:
		status = {"ok": false, "code": "WARRIOR_GLB_NO_ANIMATIONS", "detail": ""}
		_build_explicit_failure()
		return
	for animation_name in _player.get_animation_list():
		var animation := _player.get_animation(animation_name)
		animation.loop_mode = (
			Animation.LOOP_LINEAR
			if LOOPING_MOTIONS.has(String(animation_name))
			else Animation.LOOP_NONE
		)
	if not _player.animation_finished.is_connected(_on_animation_finished):
		_player.animation_finished.connect(_on_animation_finished)
	_skeleton = _find_skeleton(instance)
	# El pelo del guerrero es un overlay aparte anclado al mismo esqueleto: se
	# re-adjunta con cada cuerpo (base o armadura), que comparten esqueleto.
	if character_id == DEFAULT_CHARACTER:
		_attach_hair(placement)
	play_motion("general_wait")


## Fija el modelo de cuerpo base a la clase del personaje. En Metin2 cada clase
## tiene su propio cuerpo; el pelo overlay sigue siendo exclusivo del guerrero
## (character_id == DEFAULT_CHARACTER). Si el actor aún no está en el árbol
## (_placement == null) sólo memoriza el modelo y _ready() lo construye; si ya
## está construido, intercambia el cuerpo conservando arma y locomoción.
func set_class_model(class_id: String) -> void:
	var model := class_model_for(class_id)
	if model == character_id and _placement != null:
		return
	character_id = model
	if _placement != null:
		_swap_body(model)


## Cambia el modelo de cuerpo visible según la armadura de cuerpo equipada. En
## Metin2 la armadura de cuerpo ES el cuerpo del personaje, así que equiparla o
## desequiparla recarga el modelo. La armadura sobre-escribe el cuerpo SOLO para el
## guerrero: los sets extraídos (warrior_nahan/saja/cheongrin) son cuerpos de
## guerrero; las demás clases conservan su cuerpo de clase (su set se abordará
## cuando se extraiga). Fail-closed: vnum 0/desconocido vuelve al cuerpo de la clase
## (character_id). Cachea por ruta de GLB: no recarga si no cambia.
func set_body_armor(vnum: int) -> void:
	_equipped_armor_vnum = vnum
	var model := character_id
	if character_id == DEFAULT_CHARACTER:
		var armor_model := GameplayCatalog.armor_model_for(vnum)
		if not armor_model.is_empty():
			model = armor_model
	if model_path_for(model) == _current_body_path and _placement != null:
		return
	_swap_body(model)


# Reconstruye el cuerpo con otro modelo reutilizando _build_body y re-adjuntando
# el arma equipada y la locomoción en curso tras el intercambio. El pelo lo
# re-adjunta _build_body. El esqueleto y el arma viven bajo el placement, así que
# se liberan con él y hay que volver a anclar el arma al esqueleto nuevo.
func _swap_body(model_name: String) -> void:
	var previous_weapon := _equipped_weapon_vnum
	var previous_motion := _current_motion
	if _placement != null:
		remove_child(_placement)
		_placement.queue_free()
	_placement = null
	_player = null
	_hair_player = null
	_skeleton = null
	_weapon_attachment = null
	_current_motion = ""
	_attacking = false
	_attack_motion = ""
	_equipped_weapon_vnum = 0
	_build_body(model_name)
	if previous_weapon != 0:
		set_weapon(previous_weapon)
	if not previous_motion.is_empty():
		play_motion(previous_motion)


# Superpone el modelo de pelo del guerrero bajo el mismo nodo de placement y
# guarda su AnimationPlayer para animarlo en sincronía con el cuerpo. El pelo
# es opcional: si su GLB no está generado, el guerrero simplemente sale sin él.
func _attach_hair(placement: Node3D) -> void:
	var hair_status := load_model(HAIR_CHARACTER)
	if not bool(hair_status.get("ok", false)):
		return
	var hair_instance: Node = (hair_status.scene as PackedScene).instantiate()
	placement.add_child(hair_instance)
	_hair_player = _find_animation_player(hair_instance)
	if _hair_player == null:
		return
	for animation_name in _hair_player.get_animation_list():
		var animation := _hair_player.get_animation(animation_name)
		animation.loop_mode = (
			Animation.LOOP_LINEAR
			if LOOPING_MOTIONS.has(String(animation_name))
			else Animation.LOOP_NONE
		)


## Tiempo de fundido entre movimientos para que idle/andar/correr/atacar
## no salten de golpe (segundos).
const MOTION_BLEND_SECONDS := 0.18


func play_motion(motion: String) -> bool:
	if _player == null:
		return false
	# Postura de espada: si hay arma equipada, la locomoción general se sirve como
	# la de espada (sword_wait/walk/run) cuando su clip existe en el GLB.
	var actual := _stance_motion(motion)
	if not _player.has_animation(actual):
		return false
	if _current_motion == actual:
		if _player.is_playing():
			return true
		# Motion no-loop ya terminada (p.ej. general_dead): el cadáver se queda
		# CONGELADO en su último frame, no se relanza en bucle.
		if not LOOPING_MOTIONS.has(actual):
			return true
	_current_motion = actual
	_player.play(actual, MOTION_BLEND_SECONDS)
	if _hair_player != null and _hair_player.has_animation(actual):
		_hair_player.play(actual, MOTION_BLEND_SECONDS)
	return true


## Lanza un golpe SOLO cuando procede (máquina de combo con pacing), como el
## InputComboAttackCommand del cliente original. Devuelve true si se ha lanzado un
## golpe NUEVO (para que el llamador reproduzca el sonido 1× y envíe el comando).
## - En reposo: primer golpe del combo.
## - Atacando dentro de la ventana de combo (>= COMBO_INPUT_RATIO de la motion):
##   encadena el siguiente golpe.
## - Atacando antes de la ventana: se ignora (return false) → sin spam de sonido
##   ni de animación al pulsar Espacio repetidamente.
func play_attack(has_weapon: bool = false) -> bool:
	if _player == null:
		return false
	var combo := _attack_combo(has_weapon)
	if combo.is_empty():
		return false
	if _attacking:
		if not _in_combo_window():
			return false
		_combo_index = (_combo_index + 1) % combo.size()
	else:
		_combo_index = 0
	var motion: String = combo[_combo_index]
	_attacking = true
	_attack_motion = motion
	_current_motion = motion
	_hit_frame_fired = false
	_player.play(motion, ATTACK_COMBO_BLEND, ATTACK_PLAYBACK_SPEED)
	if _hair_player != null and _hair_player.has_animation(motion):
		_hair_player.play(motion, ATTACK_COMBO_BLEND, ATTACK_PLAYBACK_SPEED)
	return true


# Cadena de motions de golpe según el arma: con arma, el COMBO de espada en orden
# (onehand_sword/combo_01..03); si el GLB aún no los trae, los ataques normales de
# espada (attack{,_1,_2}); sin arma o sin ninguno, el puñetazo. La elección por
# presencia de clip es el equivalente Alpha al motion-mode del original (aún no
# modelamos two-hand/daga/arco). Vacío si no hay ninguna.
func _attack_combo(has_weapon: bool) -> Array[String]:
	if has_weapon:
		var combo := _present_motions(SWORD_COMBO_MOTIONS)
		if not combo.is_empty():
			return combo
		var attacks := _present_motions(SWORD_ATTACK_MOTIONS)
		if not attacks.is_empty():
			return attacks
	var out: Array[String] = []
	if _player.has_animation(GENERAL_ATTACK_MOTION):
		out.append(GENERAL_ATTACK_MOTION)
	return out


# Filtra una lista de nombres de motion a las que existen en el GLB, en orden.
func _present_motions(motions: Array[String]) -> Array[String]:
	var out: Array[String] = []
	for motion in motions:
		if _player.has_animation(motion):
			out.append(motion)
	return out


# Postura de locomoción según el arma: con espada equipada y su clip de postura
# presente, la locomoción general (wait/walk/run) se sirve como la de espada.
func _stance_motion(motion: String) -> String:
	if _equipped_weapon_vnum != 0 and SWORD_STANCE_MOTIONS.has(motion):
		var sworded: String = SWORD_STANCE_MOTIONS[motion]
		if _player != null and _player.has_animation(sworded):
			return sworded
	return motion


# ¿La motion de ataque en curso ha alcanzado su ventana de encadenado de combo?
# La fracción es la real del .msa (DirectInputTime/Duration) por motion; antes de
# ella, un nuevo golpe se ignora (no relanza la motion).
func _in_combo_window() -> bool:
	if _player == null or _current_motion != _attack_motion:
		return true
	var length := _player.current_animation_length
	if length <= 0.0:
		return true
	var ratio: float = COMBO_INPUT_RATIO_BY_MOTION.get(_attack_motion, COMBO_INPUT_RATIO)
	return _player.current_animation_position / length >= ratio


func is_attacking() -> bool:
	return _attacking


## Velocidad (m/s) de la root-motion del golpe en curso, para la predicción local.
## El paso del combo (|Accumulation.Y| del .msa, cm) se reparte en el tramo hasta
## el HIT-FRAME (la embestida del swing va delante del impacto): así la predicción
## llega al impacto con el paso completo, justo cuando el servidor aplica el suyo,
## y la reconciliación no tiene residuo que corregir (sin tirones). 0 tras el hit
## o si no se está atacando.
func attack_root_motion_speed() -> float:
	if not _attacking or _hit_frame_fired or _player == null:
		return 0.0
	if _current_motion != _attack_motion:
		return 0.0
	var length := _player.current_animation_length
	if length <= 0.0:
		return 0.0
	var ratio: float = HIT_FRAME_RATIO_BY_MOTION.get(_attack_motion, HIT_FRAME_RATIO_DEFAULT)
	var window := length * ratio
	if window <= 0.0:
		return 0.0
	var advance_meters := float(GameplayCatalog.combo_forward_advance(_combo_index + 1)) / 100.0
	return advance_meters / window


## Índice 1-based del golpe de combo en curso (1..N). El servidor lo usa para que el
## empuje/derribo autoritativos caigan EXACTAMENTE en el golpe que se ve (sobre todo
## el finisher que empuja fuerte y derriba). 0 si no está atacando.
func current_combo_index() -> int:
	if not _attacking:
		return 0
	return _combo_index + 1


func _on_animation_finished(animation_name: StringName) -> void:
	# Solo la ÚLTIMA motion del combo llega aquí con su nombre == _attack_motion (si
	# se encadenó otro golpe, _attack_motion ya es el nuevo). Al terminar sin
	# encadenar, se vuelve a reposo y se reinicia el índice de combo.
	if String(animation_name) == _attack_motion:
		_attacking = false
		_attack_motion = ""
		_combo_index = 0


func current_motion() -> String:
	return _current_motion


func has_motion(motion: String) -> bool:
	return _player != null and _player.has_animation(motion)


func _find_animation_player(root: Node) -> AnimationPlayer:
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node is AnimationPlayer:
			return node as AnimationPlayer
		for child: Node in node.get_children():
			pending.push_back(child)
	return null


func _find_skeleton(root: Node) -> Skeleton3D:
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node is Skeleton3D:
			return node as Skeleton3D
		for child: Node in node.get_children():
			pending.push_back(child)
	return null


func _process(delta: float) -> void:
	_update_weapon_trace(delta)
	_check_hit_frame()


# Emite attack_hit_frame UNA vez cuando la motion de ataque en curso alcanza su frame
# de impacto real (AttackingStartTime/Duration del .msa). Ahí conecta el golpe: suena y
# se resuelve el daño/empuje, como la colisión del cliente original (NO al lanzar el
# swing). Escala solo: la posición de la animación ya va a la velocidad de reproducción.
func _check_hit_frame() -> void:
	if not _attacking or _hit_frame_fired or _player == null:
		return
	if _current_motion != _attack_motion:
		return
	var length := _player.current_animation_length
	if length <= 0.0:
		return
	var ratio: float = HIT_FRAME_RATIO_BY_MOTION.get(_attack_motion, HIT_FRAME_RATIO_DEFAULT)
	if _player.current_animation_position / length >= ratio:
		_hit_frame_fired = true
		var has_weapon := _attack_motion in SWORD_COMBO_MOTIONS or _attack_motion in SWORD_ATTACK_MOTIONS
		attack_hit_frame.emit(has_weapon)


func _ensure_weapon_trace() -> void:
	if _weapon_trace != null and is_instance_valid(_weapon_trace):
		return
	_weapon_trace_mesh = ImmediateMesh.new()
	_weapon_trace = MeshInstance3D.new()
	_weapon_trace.name = "WeaponTrace"
	_weapon_trace.top_level = true  # las muestras están en espacio mundo
	_weapon_trace.mesh = _weapon_trace_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	_weapon_trace.material_override = mat
	add_child(_weapon_trace)


# Estela del arma: mientras se ataca con arma, muestrea (mano, punta de hoja) cada
# frame; envejece y poda a WEAPON_TRACE_LIFETIME y reconstruye un ribbon fundente.
func _update_weapon_trace(delta: float) -> void:
	if _attacking and _weapon_attachment != null and is_instance_valid(_weapon_attachment):
		_ensure_weapon_trace()
		var xf := _weapon_attachment.global_transform
		_trace_samples.append({
			"root": xf.origin,
			"tip": xf.origin + xf.basis.y.normalized() * WEAPON_TRACE_TIP_OFFSET,
			"age": 0.0,
		})
	for sample in _trace_samples:
		sample.age += delta
	while not _trace_samples.is_empty() and float(_trace_samples[0].age) > WEAPON_TRACE_LIFETIME:
		_trace_samples.pop_front()
	if _weapon_trace_mesh == null:
		return
	_weapon_trace_mesh.clear_surfaces()
	if _trace_samples.size() < 2:
		return
	_weapon_trace_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(_trace_samples.size() - 1):
		var a: Dictionary = _trace_samples[i]
		var b: Dictionary = _trace_samples[i + 1]
		var ca := _trace_color(float(a.age))
		var cb := _trace_color(float(b.age))
		_add_trace_vertex(a.root, ca)
		_add_trace_vertex(a.tip, ca)
		_add_trace_vertex(b.tip, cb)
		_add_trace_vertex(a.root, ca)
		_add_trace_vertex(b.tip, cb)
		_add_trace_vertex(b.root, cb)
	_weapon_trace_mesh.surface_end()


func _trace_color(age: float) -> Color:
	# Color y fundido canónicos del CWeaponTrace (WeaponTrace.cpp:229-235): cian claro
	# RGB(0.3, 0.8, 1.0) y alpha con caída CUADRÁTICA de la punta a la cola.
	var ttt := clampf(age / WEAPON_TRACE_LIFETIME, 0.0, 1.0)
	var alpha := clampf((1.0 - ttt) * (1.0 - ttt) / 2.5 - 0.1, 0.0, 1.0)
	return Color(0.3, 0.8, 1.0, alpha)


func _add_trace_vertex(pos: Vector3, col: Color) -> void:
	_weapon_trace_mesh.surface_set_color(col)
	_weapon_trace_mesh.surface_add_vertex(pos)


# Modelos rígidos de arma por vnum (bajo generated/, extraídos del pack). El
# arma se ancla al hueso equip_right_hand del esqueleto del cuerpo; hereda el
# ajuste de base y escala de Granny del placement, así que el tamaño encaja.
const WEAPON_MODELS := {
	10: "sword-00010-batch/portable/sword_00010/model.glb",
}
# Ajuste local del arma respecto al hueso de la mano (InitialPlacement canónico
# del GR2 del item, en unidades Granny). La orientación se afina visualmente.
const WEAPON_GRIP_OFFSET := Vector3(-2.0, -2.3, 3.399)
const WEAPON_GRIP_EULER_DEGREES := Vector3(0.0, 0.0, 0.0)


## Muestra el arma equipada anclada a la mano derecha; vnum==0 la oculta.
func set_weapon(vnum: int) -> void:
	if vnum == _equipped_weapon_vnum and _weapon_attachment != null:
		return
	_equipped_weapon_vnum = vnum
	if _weapon_attachment != null:
		_weapon_attachment.queue_free()
		_weapon_attachment = null
	if vnum == 0 or not WEAPON_MODELS.has(vnum) or _skeleton == null:
		return
	if _skeleton.find_bone("equip_right_hand") < 0:
		return
	var scene := _load_weapon_scene(String(WEAPON_MODELS[vnum]))
	if scene == null:
		return
	var attachment := BoneAttachment3D.new()
	attachment.name = "WeaponAttachment"
	attachment.bone_name = "equip_right_hand"
	_skeleton.add_child(attachment)
	var weapon_instance: Node3D = scene.instantiate()
	weapon_instance.transform = Transform3D(
		Basis.from_euler(
			Vector3(
				deg_to_rad(WEAPON_GRIP_EULER_DEGREES.x),
				deg_to_rad(WEAPON_GRIP_EULER_DEGREES.y),
				deg_to_rad(WEAPON_GRIP_EULER_DEGREES.z)
			)
		),
		WEAPON_GRIP_OFFSET
	)
	attachment.add_child(weapon_instance)
	_weapon_attachment = attachment


static func _load_weapon_scene(relative: String) -> PackedScene:
	var absolute := ProjectSettings.globalize_path(
		"res://../generated/gr2-spike/%s" % relative
	).simplify_path()
	if not FileAccess.file_exists(absolute):
		return null
	var document := GLTFDocument.new()
	var gltf_state := GLTFState.new()
	if document.append_from_file(absolute, gltf_state) != OK:
		return null
	var scene := document.generate_scene(gltf_state)
	if scene == null:
		return null
	_own_recursive(scene, scene)
	var packed := PackedScene.new()
	if packed.pack(scene) != OK:
		scene.free()
		return null
	scene.free()
	return packed


func _build_explicit_failure() -> void:
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.42
	capsule.height = 1.75
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.0, 0.85)
	material.emission_enabled = true
	material.emission = Color(0.45, 0.0, 0.36)
	capsule.material = material
	body.mesh = capsule
	body.position = Vector3.UP * 0.875
	body.set_meta("migration_placeholder", true)
	add_child(body)
	var label := Label3D.new()
	label.text = (
		"GLB DE PERSONAJE AUSENTE (%s)\n%s\n%s"
		% [
			character_id,
			str(status.get("code", "")),
			str(status.get("detail", "")),
		]
	)
	label.font_size = 24
	label.outline_size = 5
	label.position = Vector3.UP * 2.2
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
