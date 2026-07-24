class_name OnlineClientRoot
extends Node

const OnlineCommands = preload("res://client/online/online_commands.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const OnlineAlphaHud = preload("res://client/online/ui/online_hud.gd")
const OnlineAvatarRegistry = preload(
	"res://client/online/presentation/avatar_registry.gd"
)
const OnlineWorldEntityRegistry = preload(
	"res://client/online/presentation/world_entity_registry.gd"
)
const CityContentLoader = preload(
	"res://client/online/world/city_content_loader.gd"
)
const OnlineAudioManager = preload(
	"res://client/online/audio/online_audio_manager.gd"
)
const ThirdPersonCamera = preload("res://client/controls/third_person_camera.gd")
const SelectionRaycast = preload("res://client/controls/selection_raycast.gd")
const LocalPlayerInput = preload("res://client/controls/local_player_input.gd")
const MovementWireAdapter = preload("res://client/controls/movement_wire_adapter.gd")
const LegacyCursorManager = preload("res://client/online/ui/legacy_cursor_manager.gd")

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
var entity_registry: Node3D
var hud: CanvasLayer
var _auto_flow_name := ""
var _auto_flow_username := ""
var _auto_flow_password := ""
var _auto_flow_step := ""
var _auto_flow_attempts := 0
var _camera_rig: Node3D
var _selection: Node
var _local_input: Node
var _audio_manager: OnlineAudioManager
var _cursor_manager: LegacyCursorManager
var _is_built := false
var _world_entered := false
# Estado local previo para disparar sonidos por diferencia de snapshot
# (subida de nivel, daño y muerte del jugador, ganancia de yang).
var _audio_prev_level := 0
var _audio_prev_hp := 0
var _audio_prev_gold := 0
var _audio_prev_is_dead := false
var _audio_state_primed := false
# Presentación de combate del mob: HP del jugador en el snapshot previo. Cuando baja,
# el mob vivo más cercano acaba de golpear y se anima su ataque (general_attack).
var _combat_prev_hp := 0
var _combat_presentation_primed := false
# ¿El swing en curso debe resolver un comando ATTACK en su hit-frame? Solo los
# lanzados por request_attack; los swings visuales de habilidad ya envían USE_SKILL.
var _swing_resolves_attack := false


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
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--auto-flow="):
			# --auto-flow=Nombre[:usuario:contraseña]
			var parts := argument.trim_prefix("--auto-flow=").strip_edges().split(":")
			_auto_flow_name = parts[0]
			if parts.size() >= 3:
				_auto_flow_username = parts[1]
				_auto_flow_password = parts[2]
	set_transport(new_transport)


func _ready() -> void:
	_build_once()
	if transport != null:
		_connect_transport()
	set_process(true)
	if not _auto_flow_name.is_empty():
		_schedule_auto_flow_retry()


func _schedule_auto_flow_retry() -> void:
	if _auto_flow_attempts >= 10 or _auto_flow_step == "world":
		return
	_auto_flow_attempts += 1
	get_tree().create_timer(1.0).timeout.connect(
		func() -> void:
			if state.phase == OnlineClientState.Phase.LOGIN:
				_auto_flow_step = ""
			_advance_auto_flow()
			_schedule_auto_flow_retry()
	)


func _process(_delta: float) -> void:
	if transport != null and transport.has_method("pump"):
		transport.call("pump")
	_poll_held_attack()


# Ataque sostenido: en Metin2 MANTENER la tecla de ataque encadena el combo
# (combo_01 -> combo_02 -> combo_03...), no hace falta pulsar por golpe. Se sondea
# la tecla cada frame; request_attack -> play_attack ya gatea por la ventana de combo
# (devuelve false fuera de ella), así que sondear siempre es seguro y no spamea: solo
# lanza un golpe nuevo cuando la motion en curso alcanza su ventana de encadenado.
func _poll_held_attack() -> void:
	if state.phase != OnlineClientState.Phase.WORLD:
		return
	# No atacar mientras se escribe en un campo de texto (chat).
	var focus: Control = get_viewport().gui_get_focus_owner()
	if focus != null and (focus is LineEdit or focus is TextEdit):
		return
	if Input.is_physical_key_pressed(KEY_SPACE):
		request_attack()


func set_transport(new_transport: RefCounted) -> void:
	_disconnect_transport()
	transport = new_transport
	if is_inside_tree() and transport != null:
		_connect_transport()


func request_login(username: String, password: String) -> int:
	return _submit(OnlineCommands.LOGIN, {"username": username, "password": password})


func request_character_list() -> int:
	return _submit(OnlineCommands.LIST_CHARACTERS, {})


func request_create_character(
	display_name: String, kingdom: int = 1, class_id: String = "warrior"
) -> int:
	return _submit(OnlineCommands.CREATE_CHARACTER, {
		"display_name": display_name,
		"class_id": class_id,
		"kingdom": kingdom,
	})


func request_select_character(character_id: int) -> int:
	return _submit(OnlineCommands.SELECT_CHARACTER, {"character_id": character_id})


func request_chat(message: String) -> int:
	return _submit(OnlineCommands.SEND_CHAT, {"message": message})


func request_select_target(target_entity_id: int) -> int:
	return _submit(OnlineCommands.SELECT_TARGET, {
		"target_entity_id": target_entity_id,
	})


func request_attack() -> int:
	# Lanza el swing (gateado por la ventana de combo del actor). El COMANDO no se
	# envía aquí: se difiere al FRAME DE IMPACTO real de la motion (attack_hit_frame),
	# como el original — el CG_ATTACK sale de OnHit cuando la colisión del hit-frame
	# conecta (PythonPlayerEventHandler.cpp:168), NO al lanzar el swing. Así el daño,
	# el empuje y el derribo del servidor caen cuando el arma impacta visualmente
	# (antes el finisher empujaba al mob ~0.66 s antes de que la espada llegara).
	# Fuera de la ventana de combo, play_attack devuelve false => sin spam.
	var local_avatar: Variant = avatar_registry.get("local_avatar")
	if local_avatar == null or not local_avatar.has_method("play_attack"):
		return _submit(OnlineCommands.ATTACK, {})
	var has_weapon := typeof(state.equipment.get("weapon", null)) == TYPE_DICTIONARY
	if not bool(local_avatar.call("play_attack", has_weapon)):
		return -1
	_swing_resolves_attack = true
	# Encarar al objetivo que hay delante al LANZAR el golpe, como NEW_Attack(fDirRot)
	# del original: así la root-motion predicha avanza hacia el mob (la misma dirección
	# del paso autoritativo) y la reconciliación no tiene que corregir de lado.
	var target_id := _pick_attack_target()
	if target_id > 0 and local_avatar.has_method("face_attack_target") and entity_registry != null:
		var presenter: Variant = entity_registry.call("presenter_for", "mob", target_id)
		if presenter != null and is_instance_valid(presenter):
			local_avatar.call("face_attack_target", (presenter as Node3D).global_position)
	return 0


# Frame de impacto del swing: aquí conecta el golpe. Suena (1×) sincronizado con
# el impacto (whoosh + clash) y, si el swing era un ataque normal, SE RESUELVE
# ahora: el comando ATTACK viaja con la VÍCTIMA que la colisión del swing tiene
# delante (como el CG_ATTACK con dwVID del original, resuelto por el hit-frame —
# nunca por la selección de UI, que es solo visual) más el índice de combo. Sin
# víctima delante, viaja target 0: swing al aire (sin daño) con su paso de motion.
func _on_attack_hit_frame(has_weapon: bool) -> void:
	if _audio_manager != null:
		_audio_manager.play_attack(has_weapon)
	if not _swing_resolves_attack:
		return
	_swing_resolves_attack = false
	# Índice de combo VISUAL (1..N) del golpe que acaba de impactar: el servidor lo
	# usa para que el empuje/derribo caigan en el golpe que se ve (el finisher).
	var combo_index := 0
	var local_avatar: Variant = avatar_registry.get("local_avatar")
	if local_avatar != null and local_avatar.has_method("current_combo_index"):
		combo_index = int(local_avatar.call("current_combo_index"))
	_submit(OnlineCommands.ATTACK, {
		"combo_index": combo_index,
		"target_entity_id": _pick_attack_target(),
	})


# Mob VIVO más cercano en rango melé del jugador (a lo que tiene delante). 0 si ninguno.
func _pick_attack_target() -> int:
	if entity_registry == null:
		return 0
	var presenter: Variant = entity_registry.call(
		"nearest_alive_mob", state.position_x, state.position_y
	)
	if presenter == null or not is_instance_valid(presenter):
		return 0
	var record: Dictionary = presenter.call("selection_record")
	var dx: int = int(record.get("position_x", 0)) - int(state.position_x)
	var dy: int = int(record.get("position_y", 0)) - int(state.position_y)
	# Alcance base del melé (battle.cpp:127); el servidor amplía por el rango del mob.
	var reach: int = GameplayCatalog.PLAYER_MELEE_BASE_DISTANCE
	if dx * dx + dy * dy > reach * reach:
		return 0
	return int(presenter.get("entity_id"))


func request_pickup_drop(drop_entity_id: int) -> int:
	return _submit(OnlineCommands.PICKUP_DROP, {"drop_entity_id": drop_entity_id})


func _on_target_attack_requested(target_entity_id: int) -> void:
	# Click izquierdo sobre un mob: fijar objetivo autoritativo y atacar.
	request_select_target(target_entity_id)
	request_attack()


# Recoge el objeto del suelo visible más cercano al jugador. El servidor valida
# distancia y propiedad del drop.
func _pickup_nearest_drop() -> void:
	var best_id := 0
	var best_distance := INF
	for drop_variant: Variant in state.visible_drops:
		var drop: Dictionary = drop_variant
		var dx := float(int(drop.get("position_x", 0)) - state.position_x)
		var dy := float(int(drop.get("position_y", 0)) - state.position_y)
		var distance := dx * dx + dy * dy
		if distance < best_distance:
			best_distance = distance
			best_id = int(drop.get("entity_id", 0))
	if best_id != 0:
		request_pickup_drop(best_id)


func request_use_item(slot: int) -> int:
	return _submit(OnlineCommands.USE_ITEM, {"slot": slot})


func request_equip_item(slot: int) -> int:
	return _submit(OnlineCommands.EQUIP_ITEM, {"slot": slot})


func request_unequip_item(equipment_slot: String) -> int:
	return _submit(OnlineCommands.UNEQUIP_ITEM, {
		"equipment_slot": equipment_slot,
	})


func request_shop_buy(npc_entity_id: int, item_vnum: int, count: int = 1) -> int:
	return _submit(OnlineCommands.BUY_ITEM, {
		"npc_entity_id": npc_entity_id,
		"item_vnum": item_vnum,
		"count": count,
	})


func request_shop_sell(npc_entity_id: int, inventory_slot: int, count: int = 1) -> int:
	return _submit(OnlineCommands.SELL_ITEM, {
		"npc_entity_id": npc_entity_id,
		"inventory_slot": inventory_slot,
		"count": count,
	})


func request_use_skill(skill_vnum: int, target_entity_id: int) -> int:
	# Retroalimentación visual: se reutiliza el swing de ataque como animación de
	# la habilidad (las motions específicas de skill aún no están extraídas).
	var local_avatar: Variant = avatar_registry.get("local_avatar")
	if local_avatar != null and local_avatar.has_method("play_attack"):
		var has_weapon := typeof(state.equipment.get("weapon", null)) == TYPE_DICTIONARY
		local_avatar.call("play_attack", has_weapon)
	# El swing de habilidad es solo visual: su hit-frame no debe reenviar un ATTACK
	# (el daño lo resuelve USE_SKILL), aunque pise un swing normal pendiente.
	_swing_resolves_attack = false
	return _submit(OnlineCommands.USE_SKILL, {
		"skill_vnum": skill_vnum,
		"target_entity_id": target_entity_id,
	})


# Lanza la habilidad activa Nº `skill_index` de la clase del jugador (0 = primera,
# 1 = segunda, ...) sobre el mob seleccionado. Devuelve -1 (sin enviar) si la clase no
# tiene esa habilidad o no hay objetivo válido. El servidor revalida clase/SP/cooldown.
func request_use_active_skill(skill_index: int = 0) -> int:
	var class_id := str(state.selected_character().get("class_id", ""))
	var skills := GameplayCatalog.class_active_skills(class_id)
	var target_id := int(state.selected_entity.get("entity_id", 0))
	if skill_index < 0 or skill_index >= skills.size() or target_id <= 0:
		return -1
	return request_use_skill(int(skills[skill_index].vnum), target_id)


# Clic en la habilidad de la ventana de skills: la lanza sobre el mob seleccionado.
func _on_skill_activated(skill_vnum: int) -> void:
	var target_id := int(state.selected_entity.get("entity_id", 0))
	if skill_vnum > 0 and target_id > 0:
		request_use_skill(skill_vnum, target_id)


func request_accept_quest(npc_entity_id: int) -> int:
	return _submit(OnlineCommands.ACCEPT_QUEST, {
		"npc_entity_id": npc_entity_id,
	})


func request_travel(destination_map_id: int) -> int:
	return _submit(OnlineCommands.TRAVEL, {"destination_map_id": destination_map_id})


func request_distribute_stat(stat_name: String) -> int:
	return _submit(OnlineCommands.DISTRIBUTE_STAT, {"stat_name": stat_name})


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
	# Overlay de datos generados (mob-proto/grupos convertidos de la source): da
	# nombres y stats reales a toda la fauna. Best-effort en cliente: sin el
	# fichero, los mobs no mapeados muestran su vnum (fail-visible, no crash).
	GameplayCatalog.ensure_generated_data_loaded()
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
	entity_registry = OnlineWorldEntityRegistry.new()
	entity_registry.name = "GameplayEntityRegistry"
	entity_registry.call("set_height_resolver", Callable(self, "_resolve_presentation_height"))
	entity_registry.map_changed.connect(_on_gameplay_map_changed)
	entity_registry.entity_removed.connect(_on_gameplay_entity_removed)
	world_root.add_child(entity_registry)
	# Audio canónico del alpha: BGM por mapa + efectos, sin tocar el HUD.
	_audio_manager = OnlineAudioManager.new()
	_audio_manager.name = "OnlineAudio"
	add_child(_audio_manager)
	content_load_finished.connect(_on_audio_content_load_finished)
	content_load_finished.connect(_on_content_load_finished_ui)
	command_submitted.connect(_on_audio_command_submitted)
	entity_registry.mob_died.connect(_on_audio_mob_died)
	entity_registry.mob_knocked_down.connect(_on_audio_mob_knocked_down)
	entity_registry.mob_damaged.connect(_on_audio_mob_damaged)
	hud = OnlineAlphaHud.new()
	hud.name = "OnlineHud"
	add_child(hud)
	_connect_hud()
	state.changed.connect(_on_state_changed)
	hud.call("render", state)
	# Cursor de Metin2 como cursor por defecto del juego. Fail-closed: si el
	# asset de cursor no está preparado, no se toca el cursor del sistema.
	_cursor_manager = LegacyCursorManager.new()
	_cursor_manager.name = "OnlineCursorManager"
	add_child(_cursor_manager)
	_cursor_manager.load_from_catalog()
	_cursor_manager.apply_default_cursor()


func _connect_hud() -> void:
	hud.login_requested.connect(request_login)
	hud.refresh_characters_requested.connect(request_character_list)
	hud.create_character_requested.connect(request_create_character)
	hud.select_character_requested.connect(request_select_character)
	hud.chat_requested.connect(request_chat)
	hud.use_item_requested.connect(request_use_item)
	hud.equip_item_requested.connect(request_equip_item)
	hud.unequip_item_requested.connect(request_unequip_item)
	hud.shop_buy_requested.connect(request_shop_buy)
	hud.shop_sell_requested.connect(request_shop_sell)
	hud.skill_activated.connect(_on_skill_activated)
	hud.quest_accept_requested.connect(request_accept_quest)
	hud.travel_requested.connect(request_travel)
	hud.distribute_stat_requested.connect(request_distribute_stat)
	hud.return_to_select_requested.connect(_on_return_to_select_requested)
	hud.attack_requested.connect(request_attack)
	hud.pickup_requested.connect(_on_hud_pickup_requested)


func _connect_transport() -> void:
	var response_callable := Callable(self, "_on_transport_response")
	var snapshot_callable := Callable(self, "_on_transport_snapshot")
	var gameplay_snapshot_callable := Callable(self, "_on_transport_gameplay_snapshot")
	var chat_event_callable := Callable(self, "_on_transport_chat_event")
	var disconnect_callable := Callable(self, "_on_transport_disconnected")
	if not transport.response_received.is_connected(response_callable):
		transport.response_received.connect(response_callable)
	if not transport.snapshot_received.is_connected(snapshot_callable):
		transport.snapshot_received.connect(snapshot_callable)
	if not transport.gameplay_snapshot_received.is_connected(gameplay_snapshot_callable):
		transport.gameplay_snapshot_received.connect(gameplay_snapshot_callable)
	if not transport.chat_event_received.is_connected(chat_event_callable):
		transport.chat_event_received.connect(chat_event_callable)
	if not transport.disconnected.is_connected(disconnect_callable):
		transport.disconnected.connect(disconnect_callable)


func _disconnect_transport() -> void:
	if transport == null:
		return
	var response_callable := Callable(self, "_on_transport_response")
	var snapshot_callable := Callable(self, "_on_transport_snapshot")
	var gameplay_snapshot_callable := Callable(self, "_on_transport_gameplay_snapshot")
	var chat_event_callable := Callable(self, "_on_transport_chat_event")
	var disconnect_callable := Callable(self, "_on_transport_disconnected")
	if transport.response_received.is_connected(response_callable):
		transport.response_received.disconnect(response_callable)
	if transport.snapshot_received.is_connected(snapshot_callable):
		transport.snapshot_received.disconnect(snapshot_callable)
	if transport.gameplay_snapshot_received.is_connected(gameplay_snapshot_callable):
		transport.gameplay_snapshot_received.disconnect(gameplay_snapshot_callable)
	if transport.chat_event_received.is_connected(chat_event_callable):
		transport.chat_event_received.disconnect(chat_event_callable)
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
		# La clase del personaje seleccionado gobierna el modelo de cuerpo del avatar
		# local. Viene del roster ya normalizado (OnlineClientState), que valida
		# class_id contra GameplayCatalog.SUPPORTED_CLASSES.
		var selected_character: Dictionary = state.selected_character()
		var class_id := str(selected_character.get("class_id", "warrior"))
		avatar_registry.call(
			"configure_local_character", state.selected_character_id, class_id
		)
		_reset_input_sequence()


func _on_transport_snapshot(snapshot: Dictionary) -> void:
	var result: Dictionary = avatar_registry.call("apply_world_snapshot", snapshot)
	if not result.ok:
		snapshot_rejected.emit(str(result.code))
	# El mapa de world_snapshot solo gobierna presentación/reconciliación de
	# avatares. El estado privado (incluido map_id) viene de select/snapshot
	# gameplay y nunca se mezcla entre canales.


func _on_transport_gameplay_snapshot(snapshot: Dictionary) -> void:
	if not state.apply_gameplay_snapshot(snapshot):
		snapshot_rejected.emit(state.last_error)
		return
	var result: Dictionary = entity_registry.call("apply_gameplay_snapshot", snapshot)
	if not result.ok:
		snapshot_rejected.emit(str(result.code))
		return
	_sync_local_avatar_equipment()
	_react_combat_presentation()
	if transport != null and transport.has_method("synchronize_gameplay_sequence"):
		transport.call(
			"synchronize_gameplay_sequence",
			state.selected_character_id,
			state.next_gameplay_sequence,
		)


func _on_transport_chat_event(event: Dictionary) -> void:
	if not state.apply_chat_event(event):
		response_rejected.emit(OnlineCommands.SEND_CHAT, state.last_error)


func _on_transport_disconnected(reason: String) -> void:
	state.reset(reason)
	avatar_registry.call("clear_avatars")
	entity_registry.call("reset")
	_remove_controls()


func _on_state_changed(_reason: String) -> void:
	hud.call("render", state)
	_react_state_audio()
	_update_loading_overlay()
	_advance_auto_flow()


# Traduce cambios del estado local autoritativo a sonidos canónicos: sube de
# nivel, recibe daño, muere o gana yang. El primer snapshot solo ceba los
# valores previos (sin sonar), para no disparar al entrar al mundo.
func _react_state_audio() -> void:
	if _audio_manager == null or state.phase != OnlineClientState.Phase.WORLD:
		return
	if not _audio_state_primed:
		_audio_state_primed = true
	else:
		if state.level > _audio_prev_level:
			_audio_manager.play_levelup()
		if state.is_dead and not _audio_prev_is_dead:
			_audio_manager.play_player_dead()
		elif state.hp < _audio_prev_hp and not state.is_dead:
			_audio_manager.play_player_damage()
		if state.gold > _audio_prev_gold:
			_audio_manager.play_pick_money()
	_audio_prev_level = state.level
	_audio_prev_hp = state.hp
	_audio_prev_gold = state.gold
	_audio_prev_is_dead = state.is_dead


# Cuando el HP del jugador baja entre snapshots, el mob vivo más cercano acaba de
# golpearle: se reproduce su animación de ataque (general_attack). Es la señal fiel
# disponible sin evento de red (los eventos de gameplay no viajan por el cable; solo
# snapshots), análoga a cómo el daño recibido por el mob se infiere por su HP. Se
# llama tras actualizar el registro de entidades para usar posiciones frescas.
func _react_combat_presentation() -> void:
	if state.phase != OnlineClientState.Phase.WORLD:
		_combat_presentation_primed = false
		return
	if not _combat_presentation_primed:
		_combat_presentation_primed = true
		_combat_prev_hp = state.hp
		return
	if state.hp < _combat_prev_hp and not state.is_dead and entity_registry != null:
		var attacker: Variant = entity_registry.call(
			"nearest_alive_mob", state.position_x, state.position_y
		)
		if attacker != null and attacker.has_method("play_attack_animation"):
			# Pasar la posición mundial del jugador para que el mob lo encare al golpear.
			var player_world: Vector3 = Vector3.INF
			var local_avatar: Variant = avatar_registry.get("local_avatar")
			if local_avatar != null and local_avatar is Node3D:
				player_world = (local_avatar as Node3D).global_position
			attacker.call("play_attack_animation", player_world)
		# Daño flotante sobre el PROPIO jugador: el original también lo muestra
		# (GC_DAMAGE_INFO con dwVID=víctima → AddDamageEffect(bSelf),
		# PythonNetworkStreamPhaseGame.cpp:2344-2363).
		_spawn_self_damage_number(_combat_prev_hp - state.hp)
	_combat_prev_hp = state.hp


func _update_loading_overlay() -> void:
	# Muestra la pantalla de carga al entrar al mundo (la ciudad se carga de
	# forma síncrona al llegar el primer snapshot) y la esconde al salir.
	var in_world: bool = state.phase == OnlineClientState.Phase.WORLD
	if in_world and not _world_entered:
		_world_entered = true
		hud.call("show_loading", "")
	elif not in_world and _world_entered:
		_world_entered = false
		# Al salir del mundo se re-ceba el diff de audio y de combate para no
		# disparar sonidos/animaciones al reentrar.
		_audio_state_primed = false
		_combat_presentation_primed = false
		hud.call("hide_loading")


func _on_content_load_finished_ui(_map_id: int, _error: int) -> void:
	hud.call("hide_loading")


func _advance_auto_flow() -> void:
	# Flujo opcional de pruebas manuales/capturas: --auto-flow=Nombre hace
	# login con las credenciales precargadas, crea el Guerrero si no existe y
	# entra al mundo. Sin el flag no cambia nada.
	if _auto_flow_name.is_empty():
		return
	match state.phase:
		OnlineClientState.Phase.LOGIN:
			if _auto_flow_step == "":
				_auto_flow_step = "login"
				var username := _auto_flow_username
				var password := _auto_flow_password
				if username.is_empty() and hud.get("_username") != null:
					username = str(hud.get("_username").text)
				if password.is_empty() and hud.get("_password") != null:
					password = str(hud.get("_password").text)
				request_login(username, password)
		OnlineClientState.Phase.CHARACTER_LIST:
			if _auto_flow_step == "login" or _auto_flow_step == "create":
				if state.characters.is_empty():
					if _auto_flow_step != "create":
						_auto_flow_step = "create"
						request_create_character(_auto_flow_name, 2, "warrior")
				else:
					_auto_flow_step = "select"
					request_select_character(
						int(state.characters[0].character_id)
					)
		OnlineClientState.Phase.WORLD:
			_auto_flow_step = "world"


func _on_avatar_map_changed(_previous_map_id: int, map_id: int) -> void:
	_load_city_for_presentation(map_id)


func _on_gameplay_map_changed(_previous_map_id: int, map_id: int) -> void:
	_load_city_for_presentation(map_id)


func _load_city_for_presentation(map_id: int) -> void:
	if (
		auto_load_city_content
		and not content_root.is_empty()
		and city_loader.active_map_id != map_id
	):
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


func _on_return_to_select_requested() -> void:
	# Deja el mundo y vuelve a la pantalla de acceso; la persistencia de
	# reconexión permite volver a entrar con el mismo personaje.
	if transport != null and transport.has_method("disconnect_from_server"):
		transport.call("disconnect_from_server")
	_on_transport_disconnected("Has salido a la pantalla de acceso")


func _sync_local_avatar_equipment() -> void:
	var local_avatar: Variant = avatar_registry.get("local_avatar")
	if local_avatar == null:
		return
	if local_avatar.has_method("set_equipped_weapon"):
		var weapon: Variant = state.equipment.get("weapon", null)
		var weapon_vnum := 0
		if typeof(weapon) == TYPE_DICTIONARY and weapon.has("vnum"):
			weapon_vnum = int(weapon.vnum)
		local_avatar.call("set_equipped_weapon", weapon_vnum)
	# La armadura de cuerpo cambia el modelo visible del personaje (en Metin2 la
	# armadura ES el cuerpo). vnum 0/desconocido => cuerpo base del guerrero.
	if local_avatar.has_method("set_equipped_armor"):
		var body: Variant = state.equipment.get("body", null)
		var body_vnum := 0
		if typeof(body) == TYPE_DICTIONARY and body.has("vnum"):
			body_vnum = int(body.vnum)
		local_avatar.call("set_equipped_armor", body_vnum)


func _on_local_avatar_available(avatar: CharacterBody3D) -> void:
	# Red de seguridad: si el mundo ya estaba cargado (reconexión al mismo
	# mapa) no llega content_load_finished, así que ocultamos aquí también.
	hud.call("hide_loading")
	_sync_local_avatar_equipment()
	# El golpe se resuelve (sonido + auto-target + comando) en el frame de impacto del
	# swing, no al pulsar: se escucha el frame de impacto reenviado por el avatar.
	if avatar.has_signal("attack_hit_frame") and not avatar.attack_hit_frame.is_connected(_on_attack_hit_frame):
		avatar.attack_hit_frame.connect(_on_attack_hit_frame)
	_remove_controls()
	_camera_rig = ThirdPersonCamera.new()
	_camera_rig.name = "OnlineThirdPersonCamera"
	world_root.add_child(_camera_rig)
	_camera_rig.call("set_target", avatar)
	# El arrastre con botón derecho para orbitar conmuta el cursor de giro.
	if _cursor_manager != null:
		_camera_rig.connect("orbit_started", Callable(self, "_on_camera_orbit_started"))
		_camera_rig.connect("orbit_ended", Callable(self, "_on_camera_orbit_ended"))
	_selection = SelectionRaycast.new()
	_selection.name = "OnlineSelectionRaycast"
	_selection.camera = _camera_rig.call("get_camera")
	_selection.excluded_objects.append(avatar)
	world_root.add_child(_selection)
	_selection.selection_changed.connect(_on_selection_changed)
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
	# Click izquierdo sobre un mob: seleccionarlo y atacarlo, como en el original.
	if _local_input.has_signal("target_attack_requested"):
		_local_input.target_attack_requested.connect(_on_target_attack_requested)
	# Los pasos se apagan cuando el avatar alcanza el destino previsualizado.
	if avatar.has_signal("preview_target_reached"):
		var footsteps_stop := Callable(self, "_on_audio_preview_target_reached")
		if not avatar.is_connected("preview_target_reached", footsteps_stop):
			avatar.connect("preview_target_reached", footsteps_stop)
	_reset_input_sequence()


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
	if _audio_manager != null:
		# Kind.STOP == 0: cualquier intención de movimiento real activa pasos.
		_audio_manager.play_footsteps(int(intent.get("kind")) != 0)


func _on_selection_changed(_previous: Node3D, current: Node3D) -> void:
	var record: Dictionary = entity_registry.call("selection_record", current)
	if record.is_empty():
		state.clear_presentation_selection()
		return
	state.select_presentation_entity(record)
	match str(record.get("kind", "")):
		"mob":
			if bool(record.get("alive", false)):
				request_select_target(int(record.entity_id))
		"drop":
			request_pickup_drop(int(record.entity_id))


func _on_hud_pickup_requested() -> void:
	if str(state.selected_entity.get("kind", "")) == "drop":
		request_pickup_drop(int(state.selected_entity.entity_id))


func _on_gameplay_entity_removed(kind: String, entity_id: int, _vnum: int) -> void:
	if (
		str(state.selected_entity.get("kind", "")) == kind
		and int(state.selected_entity.get("entity_id", 0)) == entity_id
	):
		state.clear_presentation_selection()
		if _selection != null:
			_selection.call("clear_selection")


func _on_audio_content_load_finished(map_id: int, error: int) -> void:
	if error == OK and _audio_manager != null:
		_audio_manager.play_bgm(map_id)


func _on_audio_command_submitted(_request_id: int, command: String) -> void:
	if _audio_manager == null:
		return
	if command == OnlineCommands.USE_SKILL:
		# La habilidad reutiliza el swing/sonido de ataque (motion propia por extraer).
		# El ATTACK normal ya reproduce su sonido en request_attack (gateado por swing),
		# así que NO se dispara aquí para evitar el doble sonido / spam.
		var has_weapon := typeof(state.equipment.get("weapon", null)) == TYPE_DICTIONARY
		_audio_manager.play_attack(has_weapon)
	elif command == OnlineCommands.USE_ITEM:
		# Los consumibles del alpha son pociones: sonido canónico de beber.
		_audio_manager.play_eat_potion()
	elif command != OnlineCommands.MOVE_INTENT:
		# Todos los comandos restantes nacen de acciones de UI: clic canónico.
		_audio_manager.play_ui_click()


# Número flotante de daño recibido sobre el avatar local (rojizo, como el
# original distingue el daño propio). Sube y se desvanece igual que el de los mobs.
func _spawn_self_damage_number(amount: int) -> void:
	if amount <= 0:
		return
	var local_avatar: Variant = avatar_registry.get("local_avatar")
	if local_avatar == null or not (local_avatar is Node3D) or not is_inside_tree():
		return
	var damage_label := Label3D.new()
	damage_label.name = "SelfDamageNumber"
	damage_label.text = "-%d" % amount
	damage_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	damage_label.no_depth_test = true
	damage_label.font_size = 40
	damage_label.outline_size = 8
	damage_label.modulate = Color(1.0, 0.25, 0.2)
	damage_label.outline_modulate = Color(0.15, 0.0, 0.0)
	var rise_from := 2.4
	damage_label.position = Vector3(0.0, rise_from, 0.0)
	(local_avatar as Node3D).add_child(damage_label)
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(damage_label, "position:y", rise_from + 1.3, 0.85)
	tween.tween_property(damage_label, "modulate:a", 0.0, 0.85)
	tween.chain().tween_callback(damage_label.queue_free)


# El mob empujado aterriza: suena su quejido de golpe (aprox del evento de sonido
# de la motion DAMAGE_FLYING; el .mss de caída aún no está portado).
func _on_audio_mob_knocked_down(vnum: int) -> void:
	if _audio_manager != null:
		_audio_manager.play_mob_damage(vnum)


func _on_audio_mob_died(vnum: int) -> void:
	# Muerte visible del mob (vivo→muerto en el snapshot): sonido de muerte
	# específico (monster/<mob>/dead_*.wav), con fallback genérico. La RETIRADA del
	# presentador ya no suena: ocurre al expirar el cadáver (10 s), no al morir.
	if _audio_manager != null:
		_audio_manager.play_mob_dead(vnum)


func _on_audio_mob_damaged(vnum: int) -> void:
	# Un mob pierde HP en el snapshot: gruñido de daño específico (damage_*.wav).
	if _audio_manager != null:
		_audio_manager.play_mob_damage(vnum)


func _on_audio_preview_target_reached(_sequence_id: int) -> void:
	if _audio_manager != null:
		_audio_manager.play_footsteps(false)


func _reset_input_sequence() -> void:
	if _local_input == null or state.next_input_sequence <= 0:
		return
	_local_input.intent_state.call("reset_sequence", state.next_input_sequence)


func _unhandled_input(event: InputEvent) -> void:
	if not (
		state.phase == OnlineClientState.Phase.WORLD
		and event is InputEventKey
		and event.pressed
		and not event.echo
	):
		return
	# _unhandled_input no se dispara si un campo de texto (chat) consume la tecla,
	# así que escribir en el chat no abre ventanas.
	if event.physical_keycode == KEY_SPACE:
		request_attack()
		get_viewport().set_input_as_handled()
	elif event.physical_keycode == KEY_R:
		# Lanza la PRIMERA habilidad activa de la clase sobre el objetivo seleccionado.
		# Atajo Alpha: el cliente 0.4.1 usa habilidades por quickslot/ventana de
		# skills (aún por cablear); 'R' es una comodidad temporal para el alpha.
		request_use_active_skill(0)
		get_viewport().set_input_as_handled()
	elif event.physical_keycode == KEY_T:
		# Lanza la SEGUNDA habilidad activa de la clase sobre el objetivo seleccionado.
		# Misma comodidad Alpha que 'R' (habilidades por quickslot/ventana aún por
		# cablear); 'T' queda junto a 'R' para la segunda habilidad de cada clase.
		request_use_active_skill(1)
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_ESCAPE:
		# ESC abre/cierra el menú de sistema (menú de escape), como en Metin2.
		hud.call("toggle_system_menu")
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_I:
		hud.call("toggle_inventory")
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_C:
		hud.call("toggle_character")
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_M:
		hud.call("toggle_minimap")
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_Q:
		# Q abre el diario de misiones (tecla canónica del QuestWindow).
		hud.call("toggle_quest")
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_K:
		# K abre la ventana de habilidades (Skill_Page del characterwindow original).
		hud.call("toggle_skill")
		get_viewport().set_input_as_handled()
	elif event.keycode >= KEY_1 and event.keycode <= KEY_9:
		# Teclas 1..9: usar el quickslot del cinturón (game.py:321-329 DIK_1..DIK_9 ->
		# __PressNumKey -> pressNumber == __PressQuickSlot -> RequestUseLocalQuickSlot).
		# El cinturón tiene 8 huecos: la tecla 9 queda fail-closed en el taskbar.
		hud.call("use_quickslot", event.keycode - KEY_1)
		get_viewport().set_input_as_handled()
	elif event.keycode >= KEY_F1 and event.keycode <= KEY_F4:
		# F1..F4: segundo grupo de quickslots (game.py:330-333 DIK_F1..F4 ->
		# __PressQuickSlot(4..7)).
		hud.call("use_quickslot", 4 + (event.keycode - KEY_F1))
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_Z or event.keycode == KEY_QUOTELEFT:
		# Recoger el objeto del suelo más cercano (game.py Z / ` -> PickUpItem).
		_pickup_nearest_drop()
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
		# Enter abre y enfoca el chat (game.py: Enter escribe, Enter envía). Una vez
		# enfocado, la tecla la consume el LineEdit y no vuelve aquí.
		hud.call("toggle_chat")
		get_viewport().set_input_as_handled()


func _on_camera_orbit_started() -> void:
	if _cursor_manager != null:
		_cursor_manager.set_orbiting(true)


func _on_camera_orbit_ended() -> void:
	if _cursor_manager != null:
		_cursor_manager.set_orbiting(false)


func _remove_controls() -> void:
	# Al retirar la cámara (salida al select/desconexión) el gesto de giro no
	# recibirá su evento de soltar, así que devolvemos el cursor al puntero.
	if _cursor_manager != null:
		_cursor_manager.set_orbiting(false)
	for node: Node in [_local_input, _selection, _camera_rig]:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_local_input = null
	_selection = null
	_camera_rig = null
