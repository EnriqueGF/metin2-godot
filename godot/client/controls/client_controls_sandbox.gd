extends Node3D

const MovementIntent = preload("res://client/controls/movement_intent.gd")
const LocalAvatarPresenter = preload("res://client/controls/local_avatar_presenter.gd")
const LocalPlayerInput = preload("res://client/controls/local_player_input.gd")
const SelectionRaycast = preload("res://client/controls/selection_raycast.gd")
const SelectablePlaceholder = preload("res://client/controls/selectable_placeholder.gd")
const ThirdPersonCamera = preload("res://client/controls/third_person_camera.gd")

var _avatar: CharacterBody3D
var _selection: Node
var _intent_label: Label
var _selection_label: Label
var _click_marker: MeshInstance3D


func _ready() -> void:
	name = "ClientControlsSandbox"
	_build_environment()
	_build_ground()
	_build_selectable_fixture()
	_build_click_marker()
	_build_controls()
	_build_overlay()
	print(
		"METIN2_CLIENT_CONTROLS_READY authority=server_contract_not_connected " +
		"presentation=local_prediction placeholder=explicit"
	)


func _build_controls() -> void:
	_avatar = LocalAvatarPresenter.new()
	_avatar.name = "LocalAvatarPresentation"
	_avatar.position = Vector3(0.0, 0.02, 0.0)
	_avatar.collision_layer = 2
	_avatar.collision_mask = 1
	add_child(_avatar)

	var camera_rig := ThirdPersonCamera.new()
	camera_rig.name = "ThirdPersonCameraRig"
	add_child(camera_rig)
	camera_rig.set_target(_avatar)

	_selection = SelectionRaycast.new()
	_selection.name = "SelectionRaycast"
	_selection.camera = camera_rig.get_camera()
	_selection.excluded_objects.append(_avatar)
	_selection.selection_changed.connect(_on_selection_changed)
	add_child(_selection)

	var local_input := LocalPlayerInput.new()
	local_input.name = "LocalPlayerInput"
	add_child(local_input)
	local_input.configure(camera_rig.get_camera(), _avatar, _selection)
	local_input.movement_intent_generated.connect(_on_movement_intent_generated)


func _build_ground() -> void:
	var ground := StaticBody3D.new()
	ground.name = "ProvisionalGround"
	ground.collision_layer = 1
	ground.collision_mask = 0
	add_child(ground)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(64.0, 0.2, 64.0)
	collision.shape = shape
	collision.position = Vector3(0.0, -0.1, 0.0)
	ground.add_child(collision)

	var ground_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(64.0, 64.0)
	plane.subdivide_width = 16
	plane.subdivide_depth = 16
	var ground_material := StandardMaterial3D.new()
	ground_material.albedo_color = Color(0.18, 0.29, 0.22)
	ground_material.roughness = 1.0
	plane.material = ground_material
	ground_mesh.mesh = plane
	ground.add_child(ground_mesh)


func _build_selectable_fixture() -> void:
	var selectable := SelectablePlaceholder.new()
	selectable.name = "SelectableFixture"
	selectable.display_name = "OBJETIVO RAYCAST"
	selectable.position = Vector3(5.0, 0.02, -4.0)
	selectable.collision_layer = 2
	selectable.collision_mask = 0
	add_child(selectable)


func _build_click_marker() -> void:
	_click_marker = MeshInstance3D.new()
	_click_marker.name = "ClickPreviewMarker"
	var ring := TorusMesh.new()
	ring.inner_radius = 0.28
	ring.outer_radius = 0.38
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.15, 0.9, 1.0)
	material.emission_enabled = true
	material.emission = Color(0.02, 0.35, 0.45)
	ring.material = material
	_click_marker.mesh = ring
	_click_marker.position = Vector3(0.0, 0.04, 0.0)
	_click_marker.visible = false
	add_child(_click_marker)


func _build_environment() -> void:
	var sunlight := DirectionalLight3D.new()
	sunlight.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sunlight.light_energy = 1.25
	sunlight.shadow_enabled = true
	add_child(sunlight)

	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.12, 0.18, 0.27)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.66, 0.76, 0.9)
	environment.ambient_light_energy = 0.65
	world_environment.environment = environment
	add_child(world_environment)


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(18.0, 18.0)
	panel.custom_minimum_size = Vector2(470.0, 0.0)
	layer.add_child(panel)
	var labels := VBoxContainer.new()
	panel.add_child(labels)

	var title := Label.new()
	title.text = "ALPHA 0.1 · SANDBOX DE CONTROL LOCAL"
	title.add_theme_font_size_override("font_size", 20)
	labels.add_child(title)

	var authority := Label.new()
	authority.text = "PROVISIONAL: predicción visual; servidor autoritativo aún no conectado."
	authority.modulate = Color(1.0, 0.72, 0.34)
	labels.add_child(authority)

	var help := Label.new()
	help.text = (
		"WASD: intención direccional  ·  Clic izq: seleccionar o mover\n" +
		"Clic der: mover a punto  ·  MMB arrastrar: orbitar  ·  Rueda: zoom"
	)
	labels.add_child(help)

	_intent_label = Label.new()
	_intent_label.text = "Intención: idle"
	labels.add_child(_intent_label)
	_selection_label = Label.new()
	_selection_label.text = "Selección: ninguna"
	labels.add_child(_selection_label)


func _on_movement_intent_generated(intent: RefCounted) -> void:
	_avatar.call("submit_local_intent", intent)
	_intent_label.text = "Intención #%d: %s" % [intent.sequence_id, intent.call("kind_name")]
	if intent.kind == MovementIntent.Kind.MOVE_TO:
		_click_marker.position = intent.presentation_target + Vector3.UP * 0.04
		_click_marker.visible = true
	elif intent.kind == MovementIntent.Kind.STOP:
		_click_marker.visible = false


func _on_selection_changed(_previous: Node3D, current: Node3D) -> void:
	_selection_label.text = (
		"Selección: ninguna" if current == null else "Selección: %s" % current.name
	)
