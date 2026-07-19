extends SceneTree

const ServerRuntime = preload("res://server/server_runtime.gd")
const EnetGameClient = preload("res://client/network/enet_game_client.gd")
const EnetOnlineTransportAdapter = preload(
	"res://client/online/transport/enet_online_transport_adapter.gd"
)
const OnlineClientRoot = preload("res://client/online/online_client_root.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")

const TIMEOUT_SECONDS := 4.0
const POLL_SECONDS := 0.01

var assertions := 0
var failures := 0
var commands: Array[Dictionary] = []
var responses: Array[Dictionary] = []
var rejections: Array[Dictionary] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var server := ServerRuntime.new()
	root.add_child(server)
	_assert(server.start() == OK, "real gateway starts")
	if failures > 0:
		_finish(server, null)
		return

	var wire_client := EnetGameClient.new()
	var adapter := EnetOnlineTransportAdapter.new(wire_client)
	var arguments := OS.get_cmdline_user_args()
	var host := _argument_value(arguments, "--server-host=")
	if host.is_empty():
		host = "127.0.0.1"
	var port := int(_argument_value(arguments, "--server-port="))
	_assert(port > 0, "test receives an explicit server port")
	_assert(adapter.connect_to_server(host, port) == OK, "real client socket starts")

	var client := OnlineClientRoot.new()
	client.configure(adapter, "", false, false, false)
	root.add_child(client)
	client.command_submitted.connect(
		func(request_id: int, command: String) -> void:
			commands.append({"request_id": request_id, "command": command})
	)
	adapter.response_received.connect(
		func(request_id: int, command: String, response: Dictionary) -> void:
			responses.append({
				"request_id": request_id,
				"command": command,
				"response": response.duplicate(true),
			})
	)
	client.response_rejected.connect(
		func(command: String, code: String) -> void:
			rejections.append({"command": command, "code": code})
	)

	await _wait_until(func() -> bool: return wire_client.connected)
	_assert(wire_client.connected, "real ENet peer connects")
	var login_button := _find_button(client.hud, "Conectar")
	_assert(login_button != null, "real login button exists")
	if login_button != null:
		login_button.pressed.emit()
	await _wait_until(
		func() -> bool:
			return (
				client.state.phase == OnlineClientState.Phase.CHARACTER_LIST
				or not client.state.last_error.is_empty()
			)
	)
	_assert(
		client.state.phase == OnlineClientState.Phase.CHARACTER_LIST,
		"login and automatic roster reach character UI",
	)
	_assert(client.state.last_error.is_empty(), "login/roster have no reducer error")
	await _capture_if_requested(
		arguments,
		"--capture-create-screen=",
		"create_screen",
	)

	var create_button: Button = client.hud._create_button
	_assert(create_button != null, "real create button exists")
	_assert(
		client.hud._kingdom_options.get_item_id(
			client.hud._kingdom_options.selected
		) == 1,
		"character form defaults explicitly to kingdom 1",
	)
	_assert(
		create_button != null and create_button.disabled,
		"blank character name disables create button",
	)
	_assert(
		"Escribe un nombre" in client.hud._character_feedback_label.text,
		"blank form explains the required name beside the button",
	)
	var command_count_before_blank_click := commands.size()
	if create_button != null:
		# Emitimos la señal directamente para cubrir también la guarda del
		# handler; un clic real no atraviesa un Button deshabilitado.
		create_button.pressed.emit()
	_assert(
		commands.size() == command_count_before_blank_click,
		"blank create attempt never submits a network command",
	)
	_assert(
		"Nombre inválido" in client.hud._character_feedback_label.text,
		"blank create attempt produces visible local feedback",
	)

	# Selección de clase no-guerrera en el selector de creación. El class_id elegido
	# debe cruzar la UI, el HUD y el cable hasta el roster autoritativo.
	var intro: Node = client.hud._character_intro
	intro.select_class("sura")
	_assert(
		intro.selected_class_id() == "sura",
		"class selector picks the requested non-warrior class",
	)

	client.hud._character_name.text = "UiFlowHero"
	client.hud._character_name.text_changed.emit("UiFlowHero")
	client.hud._kingdom_options.select(1)
	client.hud._kingdom_options.item_selected.emit(1)
	_assert(
		create_button != null and not create_button.disabled,
		"valid character form enables create button",
	)
	if create_button != null:
		create_button.pressed.emit()
	_assert(
		create_button != null and create_button.disabled,
		"submitted create remains disabled while pending",
	)
	_assert(
		"esperando confirmación" in client.hud._character_feedback_label.text,
		"submitted create exposes its pending state",
	)
	await _wait_until(
		func() -> bool:
			return (
				client.state.characters.size() == 1
				or not client.state.last_error.is_empty()
			)
	)
	_assert(_command_seen("create_character"), "create button submits create_character")
	_assert(
		client.state.characters.size() == 1,
		"real create response enters roster",
	)
	_assert(
		client.state.characters.size() == 1
		and str(client.state.characters[0].class_id) == "sura",
		"non-warrior class crosses UI and wire into the roster",
	)
	_assert(client.state.last_error.is_empty(), "create has no hidden reducer/server error")
	_assert(
		"creado" in client.hud._character_feedback_label.text.to_lower(),
		"successful create is confirmed beside the form",
	)
	# En reposo, la pantalla de selección reproduce la animación de espera
	# (WAIT), no la de selección: introselect.py:369 SetLoopMotion(
	# MOTION_INTRO_WAIT). Regresión: antes salía siempre en intro_selected.
	_assert(
		client.hud._character_intro.preview_motion() == "intro_wait",
		"character preview rests on the WAIT motion, not the selected pose",
	)
	await _capture_if_requested(
		arguments,
		"--capture-select-screen=",
		"select_screen",
	)
	if client.state.characters.size() == 1:
		_assert(
			int(client.state.characters[0].kingdom) == 2,
			"selected kingdom crosses UI and wire",
		)

	var select_button: Button = client.hud._select_button
	_assert(select_button != null, "real select button exists")
	if select_button != null:
		select_button.pressed.emit()
	# Al confirmar (StartGame), el preview dispara la animación de selección una
	# sola vez: introselect.py:416-418 PushOnceMotion(MOTION_INTRO_SELECTED).
	_assert(
		client.hud._character_intro.preview_motion() == "intro_selected",
		"pressing Start plays the selected motion once",
	)
	await _wait_until(
		func() -> bool:
			return (
				client.state.phase == OnlineClientState.Phase.WORLD
				or not client.state.last_error.is_empty()
			)
	)
	_assert(_command_seen("select_character"), "select button submits select_character")
	_assert(client.state.phase == OnlineClientState.Phase.WORLD, "real select enters world")
	_assert(client.state.selected_character_id > 0, "selected character is bound")
	_assert(client.state.active_map_id == 21, "kingdom 2 starts in its canonical city")
	# El avatar local del mundo se construye con el modelo de la clase seleccionada.
	_assert(
		client.avatar_registry.local_class_id == "sura",
		"world avatar registry receives the selected class",
	)
	# El presentador del avatar local nace con el primer world_snapshot (canal de
	# presentación); esperamos a que el servidor lo emita en su tick.
	await _wait_until(
		func() -> bool: return client.avatar_registry.local_avatar != null
	)
	var local_avatar: Node = client.avatar_registry.local_avatar
	_assert(local_avatar != null, "local avatar exists in world")
	if local_avatar != null:
		var actor: Node = local_avatar.get_node_or_null("WarriorActor")
		_assert(
			actor != null and str(actor.character_id) == "sura_m",
			"local avatar body is built from the sura class model",
		)
	await _capture_if_requested(
		arguments,
		"--capture-world-screen=",
		"world_screen",
	)

	print(
		"METIN2_REAL_UI_FLOW assertions=%d failures=%d commands=%s responses=%s rejections=%s"
		% [assertions, failures, commands, responses, rejections]
	)
	_finish(server, adapter)


func _wait_until(predicate: Callable) -> void:
	var elapsed := 0.0
	while elapsed < TIMEOUT_SECONDS and not bool(predicate.call()):
		await create_timer(POLL_SECONDS).timeout
		elapsed += POLL_SECONDS


func _capture_if_requested(
	arguments: PackedStringArray,
	prefix: String,
	label: String,
) -> void:
	var requested_path := _argument_value(arguments, prefix)
	if requested_path.is_empty():
		return
	var absolute_path := ProjectSettings.globalize_path(requested_path).simplify_path()
	var directory_error := DirAccess.make_dir_recursive_absolute(
		absolute_path.get_base_dir()
	)
	_assert(directory_error == OK, "%s capture directory is writable" % label)
	if directory_error != OK:
		return
	# En modo --script no siempre se emite frame_post_draw; dos frames del
	# SceneTree garantizan que layout y render hayan recibido la fase actual.
	await process_frame
	await process_frame
	var capture_error := root.get_viewport().get_texture().get_image().save_png(
		absolute_path
	)
	_assert(capture_error == OK, "%s screenshot is written" % label)
	if capture_error == OK:
		print("METIN2_REAL_UI_CAPTURE label=%s path=%s" % [label, absolute_path])


func _command_seen(command: String) -> bool:
	for record: Dictionary in commands:
		if str(record.command) == command:
			return true
	return false


func _find_button(start: Node, button_text: String) -> Button:
	if start is Button and (start as Button).text == button_text:
		return start as Button
	for child: Node in start.get_children():
		var result := _find_button(child, button_text)
		if result != null:
			return result
	return null


func _finish(server: Node, adapter: RefCounted) -> void:
	if adapter != null:
		adapter.close()
	if server != null:
		server.stop()
	quit(0 if failures == 0 else 1)


func _assert(condition: bool, message: String) -> void:
	assertions += 1
	if condition:
		return
	failures += 1
	push_error("REAL_UI_FLOW_ASSERTION_FAILED: %s" % message)


static func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument: String in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""
