extends Node

const TerrainMapLoader = preload("res://client/terrain/terrain_map_loader.gd")
const ClientControlsSandbox = preload("res://client/controls/client_controls_sandbox.gd")

var model_bounds := AABB()
var has_model_bounds := false


func _init() -> void:
	name = "ClientRuntime"


func start() -> int:
	print("METIN2_RUNTIME role=client")
	var arguments := OS.get_cmdline_user_args()
	var terrain_map := _argument_value(arguments, "--terrain-map=")
	var model_glb := _argument_value(arguments, "--model-glb=")
	var controls_sandbox := arguments.has("--client-controls-sandbox")
	var viewer_mode_count := int(not terrain_map.is_empty()) + int(not model_glb.is_empty())
	viewer_mode_count += int(controls_sandbox)
	if viewer_mode_count > 1:
		push_error(
			"--terrain-map, --model-glb and --client-controls-sandbox are mutually exclusive"
		)
		return ERR_INVALID_PARAMETER
	if controls_sandbox:
		var sandbox := ClientControlsSandbox.new()
		add_child(sandbox)
		return OK
	if not model_glb.is_empty():
		var model_error := _load_model_glb(model_glb)
		if model_error == OK:
			_add_model_viewer_environment()
		return model_error
	if terrain_map.is_empty():
		return OK

	var content_root := _argument_value(arguments, "--content-root=")
	if content_root.is_empty():
		content_root = ProjectSettings.globalize_path("res://../generated/maps").simplify_path()
	var validate_only := arguments.has("--terrain-validate-only")
	var terrain := TerrainMapLoader.new()
	terrain.name = "TerrainMap"
	add_child(terrain)
	var error := terrain.load_map(content_root, terrain_map, not validate_only)
	if error != OK:
		return error
	if not validate_only:
		_add_viewer_environment()
	return OK


func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""


func _load_model_glb(model_path: String) -> int:
	var absolute_path := ProjectSettings.globalize_path(model_path).simplify_path()
	if not FileAccess.file_exists(absolute_path):
		push_error("Model GLB does not exist: %s" % absolute_path)
		return ERR_FILE_NOT_FOUND

	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(absolute_path, state)
	if error != OK:
		push_error("Cannot import model GLB %s: %d" % [absolute_path, error])
		return error
	var scene := document.generate_scene(state)
	if scene == null:
		push_error("GLB imported but did not generate a scene: %s" % absolute_path)
		return ERR_PARSE_ERROR

	# Granny reports 100 source units per metre and a Z-up, +Y-forward basis.
	# Godot is Y-up and +Z-back, so raw (x, y, z) becomes (x, z, -y).
	var placement := Node3D.new()
	placement.name = "LegacyBasisPlacement"
	placement.basis = Basis(
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 1.0, 0.0)
	)
	placement.scale = Vector3.ONE * 0.01
	add_child(placement)
	placement.add_child(scene)
	model_bounds = _compute_scene_bounds(scene)
	has_model_bounds = model_bounds.size.length_squared() > 0.0
	print(
		"METIN2_MODEL_OK path=%s units_per_meter=100 basis=x,z,-y aabb=%s" %
		[absolute_path, model_bounds]
	)
	return OK


func _compute_scene_bounds(root: Node) -> AABB:
	var bounds := AABB()
	var has_point := false
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		for child: Node in node.get_children():
			pending.push_back(child)
		if not node is MeshInstance3D:
			continue
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		var local_bounds := mesh_instance.get_aabb()
		for corner_index in 8:
			var local_corner := local_bounds.position + Vector3(
				local_bounds.size.x if corner_index & 1 else 0.0,
				local_bounds.size.y if corner_index & 2 else 0.0,
				local_bounds.size.z if corner_index & 4 else 0.0
			)
			var world_corner := mesh_instance.global_transform * local_corner
			if not has_point:
				bounds = AABB(world_corner, Vector3.ZERO)
				has_point = true
			else:
				bounds = bounds.expand(world_corner)
	return bounds


func _add_viewer_environment() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	light.shadow_enabled = true
	add_child(light)

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 650.0, 650.0)
	camera.far = 5000.0
	camera.current = true
	add_child(camera)
	camera.look_at(Vector3.ZERO, Vector3.UP)

	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.46, 0.63, 0.82)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.78, 0.82, 0.90)
	environment.ambient_light_energy = 0.65
	world_environment.environment = environment
	add_child(world_environment)


func _add_model_viewer_environment() -> void:
	var center := model_bounds.get_center() if has_model_bounds else Vector3(0.0, 0.6, 0.0)
	var maximum_dimension := 1.25
	if has_model_bounds:
		maximum_dimension = maxf(model_bounds.size.x, maxf(model_bounds.size.y, model_bounds.size.z))
	maximum_dimension = maxf(maximum_dimension, 0.5)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
	light.light_energy = 1.4
	light.shadow_enabled = true
	add_child(light)

	var camera := Camera3D.new()
	var view_direction := Vector3(1.0, 0.65, 1.0).normalized()
	camera.position = center + view_direction * maximum_dimension * 1.65
	camera.fov = 42.0
	camera.near = maxf(0.02, maximum_dimension / 1000.0)
	camera.far = maxf(50.0, maximum_dimension * 10.0)
	camera.current = true
	add_child(camera)
	camera.look_at(center, Vector3.UP)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	var ground_size := maxf(6.0, maxf(model_bounds.size.x, model_bounds.size.z) * 2.5)
	plane.size = Vector2(ground_size, ground_size)
	var ground_material := StandardMaterial3D.new()
	ground_material.albedo_color = Color(0.24, 0.28, 0.23)
	ground_material.roughness = 1.0
	plane.material = ground_material
	ground.mesh = plane
	ground.position = Vector3(
		center.x,
		model_bounds.position.y - 0.02 if has_model_bounds else -0.02,
		center.z
	)
	add_child(ground)

	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.18, 0.24, 0.32)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.72, 0.78, 0.88)
	environment.ambient_light_energy = 0.7
	world_environment.environment = environment
	add_child(world_environment)
