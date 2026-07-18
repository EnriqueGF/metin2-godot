class_name WarriorActor
extends Node3D

## Actor 3D del Guerrero canónico (warrior_novice.gr2 convertido a GLB skinned).
## Reutilizable en select/create, jugador local, jugadores remotos y, cuando
## corresponda, NPC/mobs humanoides. Si el GLB no está generado, el fallo es
## explícito y visible; nunca un fallback silencioso.

const MODEL_RELATIVE_PATH := "res://../generated/gr2-spike/warrior-character/portable/model.glb"
const LOOPING_MOTIONS: Array[String] = [
	"intro_wait",
	"intro_not_selected",
	"general_wait",
	"general_walk",
	"general_run",
]

static var _cached_model: Dictionary = {}

var status: Dictionary = {}
var _player: AnimationPlayer
var _current_motion := ""


static func load_model() -> Dictionary:
	if not _cached_model.is_empty():
		return _cached_model
	var absolute_path := ProjectSettings.globalize_path(MODEL_RELATIVE_PATH).simplify_path()
	if not FileAccess.file_exists(absolute_path):
		_cached_model = {
			"ok": false,
			"code": "WARRIOR_GLB_MISSING",
			"detail": absolute_path,
		}
		return _cached_model
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var load_error := document.append_from_file(absolute_path, state)
	if load_error != OK:
		_cached_model = {
			"ok": false,
			"code": "WARRIOR_GLB_INVALID",
			"detail": "%s error=%d" % [absolute_path, load_error],
		}
		return _cached_model
	var scene := document.generate_scene(state)
	if scene == null:
		_cached_model = {
			"ok": false,
			"code": "WARRIOR_GLB_EMPTY_SCENE",
			"detail": absolute_path,
		}
		return _cached_model
	_own_recursive(scene, scene)
	var packed := PackedScene.new()
	var pack_error := packed.pack(scene)
	scene.free()
	if pack_error != OK:
		_cached_model = {
			"ok": false,
			"code": "WARRIOR_GLB_PACK_FAILED",
			"detail": "%s error=%d" % [absolute_path, pack_error],
		}
		return _cached_model
	_cached_model = {"ok": true, "scene": packed, "detail": absolute_path}
	return _cached_model


static func _own_recursive(node: Node, owner_node: Node) -> void:
	for child: Node in node.get_children():
		child.owner = owner_node
		_own_recursive(child, owner_node)


func _ready() -> void:
	status = load_model()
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
	add_child(placement)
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
	play_motion("general_wait")


func play_motion(motion: String) -> bool:
	if _player == null or not _player.has_animation(motion):
		return false
	if _current_motion == motion and _player.is_playing():
		return true
	_current_motion = motion
	_player.play(motion)
	return true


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
		"WARRIOR GLB AUSENTE\n%s\n%s"
		% [str(status.get("code", "")), str(status.get("detail", ""))]
	)
	label.font_size = 24
	label.outline_size = 5
	label.position = Vector3.UP * 2.2
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
