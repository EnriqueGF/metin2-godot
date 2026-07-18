extends Node

const TerrainMapLoader = preload("res://client/terrain/terrain_map_loader.gd")
const CityContentLoader = preload("res://client/online/world/city_content_loader.gd")
const CityEnvironment = preload("res://client/online/world/city_environment.gd")
const ClientControlsSandbox = preload("res://client/controls/client_controls_sandbox.gd")
const EnetGameClient = preload("res://client/network/enet_game_client.gd")
const EnetOnlineTransportAdapter = preload(
	"res://client/online/transport/enet_online_transport_adapter.gd"
)
const OnlineClientRoot = preload("res://client/online/online_client_root.gd")

const DEFAULT_SERVER_HOST := "127.0.0.1"
const DEFAULT_SERVER_PORT := 13_000

var model_bounds := AABB()
var has_model_bounds := false
var _viewer_environment: Environment
var _viewer_sunlight: DirectionalLight3D
var online_game_client: RefCounted
var online_transport: RefCounted
var online_root: Node
var _stopped := false


func _init() -> void:
	name = "ClientRuntime"


func start() -> int:
	print("METIN2_RUNTIME role=client")
	var arguments := OS.get_cmdline_user_args()
	var terrain_map := _argument_value(arguments, "--terrain-map=")
	var city_map := _argument_value(arguments, "--city-map=")
	var model_glb := _argument_value(arguments, "--model-glb=")
	var controls_sandbox := arguments.has("--client-controls-sandbox")
	var online_client := arguments.has("--online-client")
	var viewer_mode_count := int(not terrain_map.is_empty()) + int(not model_glb.is_empty())
	viewer_mode_count += int(not city_map.is_empty())
	viewer_mode_count += int(controls_sandbox) + int(online_client)
	if viewer_mode_count > 1:
		push_error(
			(
				"--terrain-map, --city-map, --model-glb, --client-controls-sandbox and "
				+ "--online-client are mutually exclusive"
			)
		)
		return ERR_INVALID_PARAMETER
	if online_client:
		return _start_online(arguments)
	if not city_map.is_empty():
		return _start_city_viewer(arguments, city_map)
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


func stop() -> int:
	if _stopped:
		return OK
	_stopped = true
	if online_transport != null and online_transport.has_method("close"):
		online_transport.call("close")
	print("METIN2_ONLINE_CLIENT_STOP code=OK" if online_transport != null else "METIN2_CLIENT_STOP code=OK")
	return OK


func _exit_tree() -> void:
	stop()


static func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""


func _start_online(arguments: PackedStringArray) -> int:
	var host := _argument_value(arguments, "--server-host=")
	if host.is_empty():
		host = DEFAULT_SERVER_HOST
	var port_result := _port_argument(arguments, "--server-port=", DEFAULT_SERVER_PORT)
	if not port_result.ok:
		push_error("Invalid --server-port; expected an integer from 1 to 65535")
		return ERR_INVALID_PARAMETER
	var content_root := _argument_value(arguments, "--content-root=")
	if content_root.is_empty():
		content_root = ProjectSettings.globalize_path("res://../generated/maps").simplify_path()

	online_game_client = EnetGameClient.new()
	online_transport = EnetOnlineTransportAdapter.new(online_game_client)
	var connection_error: int = online_transport.connect_to_server(host, int(port_result.value))
	if connection_error != OK:
		push_error(
			"Cannot start Alpha client connection to %s:%d: %d"
			% [host, int(port_result.value), connection_error]
		)
		online_transport = null
		online_game_client = null
		return connection_error

	online_root = OnlineClientRoot.new()
	online_root.name = "OnlineClientRoot"
	online_root.configure(online_transport, content_root, true, true, true)
	add_child(online_root)
	_add_online_environment()
	online_root.connect(
		"content_load_finished",
		func(map_id: int, error: int) -> void:
			if error != OK:
				return
			var canonical := CityEnvironment.load_data(
				content_root, CitySourceTransform.map_name_for(map_id)
			)
			if CityEnvironment.apply(_viewer_environment, _viewer_sunlight, canonical):
				print("METIN2_CITY_ENVIRONMENT_OK map_id=%d" % map_id)
	)
	_stopped = false
	print(
		"METIN2_ONLINE_CLIENT_READY host=%s port=%d content=%s transport_pump=online_root"
		% [host, int(port_result.value), content_root]
	)
	return OK


func _start_city_viewer(arguments: PackedStringArray, city_map: String) -> int:
	if not city_map.is_valid_int():
		push_error("--city-map expects a numeric map id (1, 3, 21, 23, 41, 43)")
		return ERR_INVALID_PARAMETER
	var map_id := city_map.to_int()
	var content_root := _argument_value(arguments, "--content-root=")
	if content_root.is_empty():
		content_root = ProjectSettings.globalize_path("res://../generated/maps").simplify_path()

	var city := CityContentLoader.new()
	city.name = "CityViewer"
	add_child(city)
	var error: int = city.load_city(content_root, map_id, true, true)
	if error != OK:
		push_error("City viewer failed to load map %d: %d" % [map_id, error])
		return error

	var center_height := 0.0
	if city.height_sampler != null:
		var center_source := CitySourceTransform.map_center_source(map_id)
		var sampled: Variant = city.height_sampler.call(
			"sample_source_global", Vector2i(int(center_source.x), int(center_source.y))
		)
		if typeof(sampled) == TYPE_FLOAT and is_finite(float(sampled)):
			center_height = float(sampled)
	var view_position := _vector3_argument(
		arguments, "--view-pos=", Vector3(0.0, center_height + 120.0, 160.0)
	)
	var view_target := _vector3_argument(
		arguments, "--view-target=", Vector3(0.0, center_height, 0.0)
	)
	_add_viewer_environment()
	var canonical := CityEnvironment.load_data(
		content_root, CitySourceTransform.map_name_for(map_id)
	)
	if CityEnvironment.apply(_viewer_environment, _viewer_sunlight, canonical):
		print("METIN2_CITY_ENVIRONMENT_OK map_id=%d" % map_id)
	var camera := _find_first_camera()
	if camera != null:
		camera.position = view_position
		camera.look_at(view_target, Vector3.UP)
	print(
		"METIN2_CITY_VIEWER_OK map_id=%d real=%d placeholders=%d"
		% [map_id, int(city.objects.real_visual_count), int(city.objects.placeholder_count)]
	)
	return OK


func _find_first_camera() -> Camera3D:
	for child: Node in get_children():
		if child is Camera3D:
			return child as Camera3D
	return null


static func _vector3_argument(
	arguments: PackedStringArray,
	prefix: String,
	default_value: Vector3,
) -> Vector3:
	var raw := _argument_value(arguments, prefix)
	if raw.is_empty():
		return default_value
	var parts := raw.split(",", false)
	if parts.size() != 3:
		return default_value
	for part in parts:
		if not part.strip_edges().is_valid_float():
			return default_value
	return Vector3(
		parts[0].strip_edges().to_float(),
		parts[1].strip_edges().to_float(),
		parts[2].strip_edges().to_float()
	)


func _add_online_environment() -> void:
	# Camera and controls are attached by OnlineClientRoot after character select.
	var sunlight := DirectionalLight3D.new()
	sunlight.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sunlight.light_energy = 1.25
	sunlight.shadow_enabled = true
	add_child(sunlight)
	_viewer_sunlight = sunlight
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.10, 0.16, 0.24)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.62, 0.72, 0.86)
	environment.ambient_light_energy = 0.65
	world_environment.environment = environment
	add_child(world_environment)
	_viewer_environment = environment


static func _port_argument(
	arguments: PackedStringArray,
	prefix: String,
	default_value: int,
) -> Dictionary:
	var raw := _argument_value(arguments, prefix)
	if raw.is_empty():
		return {"ok": true, "value": default_value}
	if not raw.is_valid_int():
		return {"ok": false, "value": 0}
	var value := raw.to_int()
	return {"ok": value >= 1 and value <= 65_535, "value": value}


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
	var animation_name := _argument_value(OS.get_cmdline_user_args(), "--model-anim=")
	if not animation_name.is_empty():
		var player := _find_animation_player(scene)
		if player == null:
			push_error("Model has no AnimationPlayer for --model-anim")
			return ERR_INVALID_DATA
		if not player.has_animation(animation_name):
			push_error(
				"Model lacks animation %s; available: %s"
				% [animation_name, ", ".join(player.get_animation_list())]
			)
			return ERR_INVALID_DATA
		var seek_raw := _argument_value(OS.get_cmdline_user_args(), "--model-anim-time=")
		var seek_time := seek_raw.to_float() if seek_raw.is_valid_float() else 0.0
		player.play(animation_name)
		player.seek(seek_time, true)
		print(
			"METIN2_MODEL_ANIM_OK name=%s time=%f animations=%s"
			% [animation_name, seek_time, ",".join(player.get_animation_list())]
		)
	model_bounds = _compute_scene_bounds(scene)
	has_model_bounds = model_bounds.size.length_squared() > 0.0
	print(
		"METIN2_MODEL_OK path=%s units_per_meter=100 basis=x,z,-y aabb=%s" %
		[absolute_path, model_bounds]
	)
	return OK


func _find_animation_player(root: Node) -> AnimationPlayer:
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node is AnimationPlayer:
			return node as AnimationPlayer
		for child: Node in node.get_children():
			pending.push_back(child)
	return null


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
	_viewer_sunlight = light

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
	_viewer_environment = environment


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
