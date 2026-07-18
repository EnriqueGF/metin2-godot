class_name OnlineClientRoot
extends Node

const OnlineCommands = preload("res://client/online/online_commands.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const OnlineAlphaHud = preload("res://client/online/ui/online_hud.gd")
const OnlineAvatarRegistry = preload(
	"res://client/online/presentation/avatar_registry.gd"
)
const CityContentLoader = preload(
	"res://client/online/world/city_content_loader.gd"
)
const ThirdPersonCamera = preload("res://client/controls/third_person_camera.gd")
const SelectionRaycast = preload("res://client/controls/selection_raycast.gd")
const LocalPlayerInput = preload("res://client/controls/local_player_input.gd")
const MovementWireAdapter = preload("res://client/controls/movement_wire_adapter.gd")

signal command_submitted(request_id: int, command: String)
signal response_rejected(command: String, code: String)
signal snapshot_rejected(code: String)
signal content_load_finished(map_id: int, error: int)

var state: RefCounted = OnlineClientState.new()
var transport: RefCounted
var content_root := ""
var auto_load_city_content := true
var build_terrain_mesh := true
var build_object_visuals := true
var last_content_load_error := OK

var world_root: Node3D
var city_loader: Node3D
var avatar_registry: Node3D
var hud: CanvasLayer
var _camera_rig: Node3D
var _selection: Node
var _local_input: Node
var _is_built := false


func configure(
	new_transport: RefCounted,
	new_content_root: String,
	load_city_content := true,
	create_terrain_mesh := true,
	create_object_visuals := true
) -> void:
	content_root = new_content_root
	auto_load_city_content = load_city_content
	build_terrain_mesh = create_terrain_mesh
	build_object_visuals = create_object_visuals
	set_transport(new_transport)


func _ready() -> void:
	_build_once()
	if transport != null:
		_connect_transport()


func set_transport(new_transport: RefCounted) -> void:
	_disconnect_transport()
	transport = new_transport
	if is_inside_tree() and transport != null:
		_connect_transport()


func request_login(username: String, password: String) -> int:
	return _submit(OnlineCommands.LOGIN, {"username": username, "password": password})


func request_character_list() -> int:
	return _submit(OnlineCommands.LIST_CHARACTERS, {})


func request_create_warrior(display_name: String) -> int:
	return _submit(OnlineCommands.CREATE_CHARACTER, {
		"display_name": display_name,
		"class_id": "warrior",
	})


func request_select_character(character_id: int) -> int:
	return _submit(OnlineCommands.SELECT_CHARACTER, {"character_id": character_id})


func request_chat(message: String) -> int:
	return _submit(OnlineCommands.SEND_CHAT, {"message": message})


func request_use_item(slot: int) -> int:
	return _submit(OnlineCommands.USE_ITEM, {"slot": slot})


func request_equip_item(slot: int) -> int:
	return _submit(OnlineCommands.EQUIP_ITEM, {"slot": slot})


func request_shop_buy(item_id: int) -> int:
	return _submit(OnlineCommands.BUY_ITEM, {"item_id": item_id})


func request_accept_quest(quest_id: String) -> int:
	return _submit(OnlineCommands.ACCEPT_QUEST, {"quest_id": quest_id})


func request_travel(destination_map_id: int) -> int:
	return _submit(OnlineCommands.TRAVEL, {"destination_map_id": destination_map_id})


func load_current_city() -> int:
	if state.active_map_id == 0 or content_root.is_empty():
		return ERR_UNCONFIGURED
	last_content_load_error = city_loader.call(
		"load_city",
		content_root,
		state.active_map_id,
		build_terrain_mesh,
		build_object_visuals,
	)
	content_load_finished.emit(state.active_map_id, last_content_load_error)
	return last_content_load_error


func _build_once() -> void:
	if _is_built:
		return
	_is_built = true
	world_root = Node3D.new()
	world_root.name = "OnlineWorld"
	add_child(world_root)
	city_loader = CityContentLoader.new()
	city_loader.name = "CityContent"
	world_root.add_child(city_loader)
	avatar_registry = OnlineAvatarRegistry.new()
	avatar_registry.name = "AvatarRegistry"
	avatar_registry.call("set_height_resolver", Callable(self, "_resolve_presentation_height"))
	avatar_registry.map_changed.connect(_on_avatar_map_changed)
	avatar_registry.local_avatar_available.connect(_on_local_avatar_available)
	world_root.add_child(avatar_registry)
	hud = OnlineAlphaHud.new()
	hud.name = "OnlineHud"
	add_child(hud)
	_connect_hud()
	state.changed.connect(_on_state_changed)
	hud.call("render", state)


func _connect_hud() -> void:
	hud.login_requested.connect(request_login)
	hud.refresh_characters_requested.connect(request_character_list)
	hud.create_warrior_requested.connect(request_create_warrior)
	hud.select_character_requested.connect(request_select_character)
	hud.chat_requested.connect(request_chat)
	hud.use_item_requested.connect(request_use_item)
	hud.equip_item_requested.connect(request_equip_item)
	hud.shop_buy_requested.connect(request_shop_buy)
	hud.quest_accept_requested.connect(request_accept_quest)
	hud.travel_requested.connect(request_travel)


func _connect_transport() -> void:
	var response_callable := Callable(self, "_on_transport_response")
	var snapshot_callable := Callable(self, "_on_transport_snapshot")
	var disconnect_callable := Callable(self, "_on_transport_disconnected")
	if not transport.response_received.is_connected(response_callable):
		transport.response_received.connect(response_callable)
	if not transport.snapshot_received.is_connected(snapshot_callable):
		transport.snapshot_received.connect(snapshot_callable)
	if not transport.disconnected.is_connected(disconnect_callable):
		transport.disconnected.connect(disconnect_callable)


func _disconnect_transport() -> void:
	if transport == null:
		return
	var response_callable := Callable(self, "_on_transport_response")
	var snapshot_callable := Callable(self, "_on_transport_snapshot")
	var disconnect_callable := Callable(self, "_on_transport_disconnected")
	if transport.response_received.is_connected(response_callable):
		transport.response_received.disconnect(response_callable)
	if transport.snapshot_received.is_connected(snapshot_callable):
		transport.snapshot_received.disconnect(snapshot_callable)
	if transport.disconnected.is_connected(disconnect_callable):
		transport.disconnected.disconnect(disconnect_callable)


func _submit(command: String, payload: Dictionary) -> int:
	if transport == null or not transport.has_method("submit_request"):
		response_rejected.emit(command, "TRANSPORT_NOT_CONFIGURED")
		return -1
	var request_id: int = transport.call("submit_request", command, payload)
	if request_id < 0:
		response_rejected.emit(command, "TRANSPORT_REJECTED_SUBMISSION")
		return request_id
	command_submitted.emit(request_id, command)
	return request_id


func _on_transport_response(
	_request_id: int,
	command: String,
	response: Dictionary
) -> void:
	if not state.apply_transport_response(command, response):
		response_rejected.emit(command, state.last_error)
		return
	if command == OnlineCommands.SELECT_CHARACTER:
		avatar_registry.call("configure_local_character", state.selected_character_id)


func _on_transport_snapshot(snapshot: Dictionary) -> void:
	var result: Dictionary = avatar_registry.call("apply_world_snapshot", snapshot)
	if not result.ok:
		snapshot_rejected.emit(str(result.code))
		return
	state.apply_authoritative_map(int(result.map_id))


func _on_transport_disconnected(reason: String) -> void:
	state.reset(reason)
	avatar_registry.call("clear_avatars")
	_remove_controls()


func _on_state_changed(_reason: String) -> void:
	hud.call("render", state)


func _on_avatar_map_changed(_previous_map_id: int, map_id: int) -> void:
	if auto_load_city_content and not content_root.is_empty():
		last_content_load_error = city_loader.call(
			"load_city",
			content_root,
			map_id,
			build_terrain_mesh,
			build_object_visuals,
		)
		content_load_finished.emit(map_id, last_content_load_error)


func _resolve_presentation_height(map_id: int, source_position: Vector2i) -> float:
	if city_loader == null or city_loader.active_map_id != map_id:
		return 0.0
	if city_loader.height_sampler == null:
		return 0.0
	var sampled: float = city_loader.height_sampler.call("sample_source_global", source_position)
	return sampled if is_finite(sampled) else 0.0


func _on_local_avatar_available(avatar: CharacterBody3D) -> void:
	_remove_controls()
	_camera_rig = ThirdPersonCamera.new()
	_camera_rig.name = "OnlineThirdPersonCamera"
	world_root.add_child(_camera_rig)
	_camera_rig.call("set_target", avatar)
	_selection = SelectionRaycast.new()
	_selection.name = "OnlineSelectionRaycast"
	_selection.camera = _camera_rig.call("get_camera")
	_selection.excluded_objects.append(avatar)
	world_root.add_child(_selection)
	_local_input = LocalPlayerInput.new()
	_local_input.name = "OnlineLocalInput"
	world_root.add_child(_local_input)
	_local_input.call(
		"configure",
		_camera_rig.call("get_camera"),
		avatar,
		_selection,
	)
	_local_input.movement_intent_generated.connect(_on_movement_intent)


func _on_movement_intent(intent: RefCounted) -> void:
	var avatar: CharacterBody3D = avatar_registry.local_avatar
	if avatar == null or not avatar.call("submit_local_intent", intent):
		return
	var encoded := MovementWireAdapter.encode_move_intent(
		intent,
		state.session_id,
		state.selected_character_id,
	)
	if not encoded.ok:
		response_rejected.emit(OnlineCommands.MOVE_INTENT, encoded.code)
		return
	_submit(OnlineCommands.MOVE_INTENT, encoded.packet)


func _remove_controls() -> void:
	for node: Node in [_local_input, _selection, _camera_rig]:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_local_input = null
	_selection = null
	_camera_rig = null
