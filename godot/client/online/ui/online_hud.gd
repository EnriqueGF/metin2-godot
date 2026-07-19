class_name OnlineAlphaHud
extends CanvasLayer

## Coordinador delgado de la UI online. Ya no construye la UI: compone los
## componentes fieles (login, intro de personaje, taskbar, minimapa, chat, overlay
## de carga y el orquestador de ventanas) como nodos hijos y reenvía sus señales
## conservando la API pública que consume `online_client_root.gd`.
##
## Para no romper las pruebas que acceden a internos del HUD, delega hacia sus
## componentes unas pocas referencias (`_username`, `_password`, `_create_button`,
## `_kingdom_options`, `_character_name`, `_character_feedback_label`,
## `_select_button`, `_death_label`) y el ayudante `_nearest_entity_guide`.

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const LegacyUiAssetCatalog = preload(
	"res://client/online/ui/legacy_ui_asset_catalog.gd"
)
const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")
const LegacyLoginScreen = preload("res://client/online/ui/intro/login_screen.gd")
const LegacyCharacterIntro = preload("res://client/online/ui/intro/character_intro.gd")
const LegacyLoadingOverlay = preload("res://client/online/ui/world/loading_overlay.gd")
const LegacyWorldTaskbar = preload("res://client/online/ui/world/world_taskbar.gd")
const LegacyWorldMinimap = preload("res://client/online/ui/world/world_minimap.gd")
const LegacyWorldChat = preload("res://client/online/ui/world/world_chat.gd")
const LegacyWorldWindows = preload("res://client/online/ui/world/world_windows.gd")

signal login_requested(username: String, password: String)
signal refresh_characters_requested
signal create_character_requested(display_name: String, kingdom: int, class_id: String)
signal select_character_requested(character_id: int)
signal chat_requested(message: String)
signal attack_requested
signal pickup_requested
signal use_item_requested(slot: int)
signal equip_item_requested(slot: int)
signal unequip_item_requested(equipment_slot: String)
signal shop_buy_requested(npc_entity_id: int, item_vnum: int, count: int)
signal shop_sell_requested(npc_entity_id: int, inventory_slot: int, count: int)
signal skill_activated(skill_vnum: int)
signal quest_accept_requested(npc_entity_id: int)
signal travel_requested(destination_map_id: int)
signal distribute_stat_requested(stat_name: String)
signal return_to_select_requested

var _ui_kit: LegacyUiKit
var _ui_textures: Dictionary = {}
var _ui_asset_error := ""
var _full: Control
var _login_screen: LegacyLoginScreen
var _character_intro: LegacyCharacterIntro
var _world_panel: Control
var _loading_overlay: LegacyLoadingOverlay
var _taskbar: LegacyWorldTaskbar
var _minimap: LegacyWorldMinimap
var _chat: LegacyWorldChat
var _windows: LegacyWorldWindows
var _death_label: Label
var _selection_label: Label
var _feedback_label: Label
var _error_label: Label

# Referencias delegadas a componentes: preservan el acceso de root/tests a
# `hud._username`, `hud._password` y a los controles del formulario de personaje.
var _username: LineEdit
var _password: LineEdit
var _character_name: LineEdit
var _kingdom_options: OptionButton
var _create_button: Button
var _select_button: Button
var _character_feedback_label: Label


func _ready() -> void:
	_build_ui()


func render(state: RefCounted) -> void:
	if _login_screen == null:
		return
	_login_screen.visible = state.phase == OnlineClientState.Phase.LOGIN
	_character_intro.visible = state.phase == OnlineClientState.Phase.CHARACTER_LIST
	_world_panel.visible = state.phase == OnlineClientState.Phase.WORLD
	_error_label.text = "" if state.last_error.is_empty() else "Servidor: %s" % state.last_error
	if state.phase == OnlineClientState.Phase.CHARACTER_LIST:
		_character_intro.render_characters(state.characters)
		_character_intro.render_create_state(state.characters, state.last_error)
	elif state.phase == OnlineClientState.Phase.WORLD:
		_render_world(state)
	else:
		_character_intro.reset()


func _build_ui() -> void:
	_full = Control.new()
	_full.name = "LegacyInterface"
	_full.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Transparente al ratón: los eventos sobre zonas vacías caen a
	# _unhandled_input (cámara/selección del mundo). Los hijos interactivos
	# (login, botones, ventanas) siguen capturando lo suyo con su propio filtro.
	_full.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_full)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Tahoma", "DejaVu Sans"])
	_full.add_theme_font_override("font", font)
	_full.add_theme_font_size_override("font_size", 12)

	var catalog_result := LegacyUiAssetCatalog.load_catalog(
		LegacyUiAssetCatalog.default_root()
	)
	if bool(catalog_result.ok):
		_ui_textures = catalog_result.textures
	else:
		_ui_asset_error = "%s · %s" % [
			str(catalog_result.code), str(catalog_result.detail),
		]
	_ui_kit = LegacyUiKit.new(_ui_textures)

	_login_screen = LegacyLoginScreen.new(_ui_kit)
	_full.add_child(_login_screen)
	_username = _login_screen.username
	_password = _login_screen.password
	_login_screen.login_requested.connect(
		func(username: String, password: String) -> void:
			login_requested.emit(username, password)
	)

	_character_intro = LegacyCharacterIntro.new(_ui_kit)
	_full.add_child(_character_intro)
	_character_name = _character_intro.character_name
	_kingdom_options = _character_intro.kingdom_options
	_create_button = _character_intro.create_button
	_select_button = _character_intro.select_button
	_character_feedback_label = _character_intro.character_feedback_label
	_character_intro.refresh_characters_requested.connect(
		func() -> void: refresh_characters_requested.emit()
	)
	_character_intro.create_character_requested.connect(
		func(display_name: String, kingdom: int, class_id: String) -> void:
			create_character_requested.emit(display_name, kingdom, class_id)
	)
	_character_intro.select_character_requested.connect(
		func(character_id: int) -> void: select_character_requested.emit(character_id)
	)

	_world_panel = Control.new()
	_world_panel.name = "WorldInterface"
	_world_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Igual que el contenedor raíz: transparente al ratón para que el clic
	# izquierdo (mover/seleccionar) y el arrastre con botón derecho (orbitar la
	# cámara) lleguen a _unhandled_input en vez de comérselos el panel.
	_world_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_full.add_child(_world_panel)
	_build_world_hud()

	_loading_overlay = LegacyLoadingOverlay.new(_ui_kit)
	_full.add_child(_loading_overlay)

	_error_label = Label.new()
	_error_label.name = "AuthoritativeError"
	_error_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_error_label.offset_left = -300.0
	_error_label.offset_top = 8.0
	_error_label.offset_right = 300.0
	_error_label.offset_bottom = 36.0
	_error_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_error_label.modulate = Color(1.0, 0.42, 0.35)
	_error_label.z_index = 100
	_full.add_child(_error_label)
	if not _ui_asset_error.is_empty():
		var asset_error := Label.new()
		asset_error.name = "ExplicitLegacyAssetError"
		asset_error.set_anchors_preset(Control.PRESET_CENTER_TOP)
		asset_error.offset_left = -510.0
		asset_error.offset_top = 40.0
		asset_error.offset_right = 510.0
		asset_error.offset_bottom = 82.0
		asset_error.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		asset_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		asset_error.text = (
			"ASSETS UI ORIGINALES NO PREPARADOS · %s · "
			+ "ejecuta scripts/prepare_alpha_content.sh"
		) % _ui_asset_error
		asset_error.modulate = Color(1.0, 0.35, 0.25)
		asset_error.z_index = 100
		_full.add_child(asset_error)


func _build_world_hud() -> void:
	_build_world_overlay_labels()

	_taskbar = LegacyWorldTaskbar.new(_ui_kit)
	_world_panel.add_child(_taskbar)
	_taskbar.chat_toggle_requested.connect(_on_chat_toggle_requested)
	_taskbar.character_window_requested.connect(_on_character_window_requested)
	_taskbar.inventory_window_requested.connect(_on_inventory_window_requested)
	_taskbar.system_window_requested.connect(_on_system_window_requested)
	_taskbar.quest_toggle_requested.connect(_on_quest_toggle_requested)
	_taskbar.skill_toggle_requested.connect(_on_skill_toggle_requested)
	# Usar un quickslot del cinturón reenvía use_item sobre el slot resuelto (mismo
	# canal que la ventana de inventario).
	_taskbar.use_item_requested.connect(
		func(slot: int) -> void: use_item_requested.emit(slot)
	)

	_minimap = LegacyWorldMinimap.new(_ui_kit)
	_world_panel.add_child(_minimap)

	_chat = LegacyWorldChat.new(_ui_kit)
	_world_panel.add_child(_chat)
	_chat.chat_requested.connect(
		func(message: String) -> void: chat_requested.emit(message)
	)

	_windows = LegacyWorldWindows.new(_ui_kit)
	_world_panel.add_child(_windows)
	_windows.use_item_requested.connect(
		func(slot: int) -> void: use_item_requested.emit(slot)
	)
	_windows.equip_item_requested.connect(
		func(slot: int) -> void: equip_item_requested.emit(slot)
	)
	_windows.unequip_item_requested.connect(
		func(equipment_slot: String) -> void: unequip_item_requested.emit(equipment_slot)
	)
	_windows.shop_buy_requested.connect(
		func(npc: int, vnum: int, count: int) -> void:
			shop_buy_requested.emit(npc, vnum, count)
	)
	_windows.shop_sell_requested.connect(
		func(npc: int, inventory_slot: int, count: int) -> void:
			shop_sell_requested.emit(npc, inventory_slot, count)
	)
	_windows.skill_activated.connect(
		func(skill_vnum: int) -> void: skill_activated.emit(skill_vnum)
	)
	_windows.quest_accept_requested.connect(
		func(npc: int) -> void: quest_accept_requested.emit(npc)
	)
	_windows.travel_requested.connect(
		func(destination_map_id: int) -> void: travel_requested.emit(destination_map_id)
	)
	_windows.distribute_stat_requested.connect(
		func(stat_name: String) -> void: distribute_stat_requested.emit(stat_name)
	)
	_windows.return_to_select_requested.connect(
		func() -> void: return_to_select_requested.emit()
	)
	_windows.attack_requested.connect(func() -> void: attack_requested.emit())
	_windows.pickup_requested.connect(func() -> void: pickup_requested.emit())


func _build_world_overlay_labels() -> void:
	# Mensajes de estado sobre el mundo, sin paneles opacos: el aspecto inicial
	# debe ser el cliente real (taskbar, minimapa y chat transparentes).
	_death_label = LegacyUiKit.overlay_label(_world_panel, Vector2(340.0, 96.0), Vector2(600.0, 24.0), 15)
	_selection_label = LegacyUiKit.overlay_label(_world_panel, Vector2(240.0, 8.0), Vector2(800.0, 22.0), 12)
	_feedback_label = LegacyUiKit.overlay_label(_world_panel, Vector2(240.0, 30.0), Vector2(800.0, 22.0), 11)


func _render_world(state: RefCounted) -> void:
	_taskbar.render(state)
	_minimap.render(state)
	_chat.render(state)
	_windows.render(state)
	if state.is_dead:
		_death_label.text = "HAS MUERTO · respawn autoritativo en ~%d ticks" % maxi(
			0, state.respawn_at_tick - state.last_gameplay_server_tick
		)
		_death_label.modulate = Color(1.0, 0.3, 0.25)
	else:
		_death_label.text = "Vivo · ataque disponible desde tick %d" % state.next_attack_tick
		_death_label.modulate = Color(0.55, 1.0, 0.55)
	_render_selection(state)
	_feedback_label.text = LegacyUiKit.feedback_text(state.last_action_feedback)


func _render_selection(state: RefCounted) -> void:
	var selected: Dictionary = state.selected_entity
	if selected.is_empty():
		_selection_label.text = (
			"Objetivo: ninguno · clic mob=seleccionar, clic drop=recoger, clic NPC=interactuar"
		)
		return
	var dx: int = int(selected.get("position_x", 0)) - int(state.position_x)
	var dy: int = int(selected.get("position_y", 0)) - int(state.position_y)
	var distance: float = Vector2(float(dx), float(dy)).length() / 100.0
	_selection_label.text = "Objetivo: %s [%s #%d] · %.1f m · Δsource (%+d, %+d) · coords (%d, %d)" % [
		str(selected.get("name", "entidad")),
		str(selected.get("kind", "")),
		int(selected.get("entity_id", 0)),
		distance,
		dx,
		dy,
		int(selected.get("position_x", 0)),
		int(selected.get("position_y", 0)),
	]


# Delegado fino para las pruebas que llaman `hud._nearest_entity_guide(...)`.
func _nearest_entity_guide(
	records: Array,
	vnum: int,
	state: RefCounted,
	label: String,
	require_alive := false
) -> String:
	return LegacyUiKit.nearest_entity_guide(records, vnum, state, label, require_alive)


func _on_chat_toggle_requested() -> void:
	if _chat != null:
		_chat.toggle()


func _on_character_window_requested() -> void:
	if _windows != null:
		_windows.toggle_character()


func _on_inventory_window_requested() -> void:
	if _windows != null:
		_windows.toggle_inventory()


func _on_system_window_requested() -> void:
	if _windows != null:
		_windows.toggle_system()


func _on_quest_toggle_requested() -> void:
	if _windows != null:
		_windows.toggle_quest()


func _on_skill_toggle_requested() -> void:
	if _windows != null:
		_windows.toggle_skill()


func show_loading(_city_label: String) -> void:
	if _loading_overlay != null:
		_loading_overlay.show_loading()


func hide_loading() -> void:
	if _loading_overlay != null:
		_loading_overlay.hide_loading()


# Menú de escape (tecla ESC), como en el cliente original.
func toggle_system_menu() -> void:
	if _windows != null:
		_windows.toggle_system()


# Atajos de teclado canónicos: I = inventario, C = personaje, M = mapa.
func toggle_inventory() -> void:
	if _windows != null:
		_windows.toggle_inventory()


func toggle_character() -> void:
	if _windows != null:
		_windows.toggle_character()


# Diario de misiones (tecla canónica Q en el cliente original). El HUD sólo expone el
# toggle; el keybind lo decide el root, fuera de esta pieza.
func toggle_quest() -> void:
	if _windows != null:
		_windows.toggle_quest()


# Ventana de habilidades (tecla canónica K en el cliente original). El HUD sólo expone el
# toggle; el keybind lo decide el root, fuera de esta pieza. La rejilla del guerrero va
# vacía hasta que exista el sistema de skills (#10).
func toggle_skill() -> void:
	if _windows != null:
		_windows.toggle_skill()


# Ventana de intercambio entre jugadores. El HUD sólo expone el toggle; el keybind lo
# decide el root, fuera de esta pieza. Las dos rejillas de oferta van vacías (estado
# inerte) hasta que exista el backend de comercio.
func toggle_exchange() -> void:
	if _windows != null:
		_windows.toggle_exchange()


# Ventana de almacén (safebox). El HUD sólo expone el toggle; el keybind lo decide el
# root, fuera de esta pieza. La rejilla paginada va vacía (estado inerte) hasta que
# exista el backend de almacén.
func toggle_safebox() -> void:
	if _windows != null:
		_windows.toggle_safebox()


# Ventana de mensajero / lista de amigos. El HUD sólo expone el toggle; el keybind lo decide
# el root, fuera de esta pieza. Los dos grupos (Amigos/Gremio) van vacíos (estado inerte)
# hasta que exista el sistema de mensajería.
func toggle_messenger() -> void:
	if _windows != null:
		_windows.toggle_messenger()


# HUD de grupo (boards de miembro). El HUD sólo expone el toggle; el keybind lo decide el
# root, fuera de esta pieza. Los boards van vacíos (estado inerte) hasta que exista el
# sistema de grupo.
func toggle_party() -> void:
	if _windows != null:
		_windows.toggle_party()


# Ventana de gremio. El HUD sólo expone el toggle; el keybind lo decide el root, fuera de
# esta pieza. Las 6 páginas van inertes (estado inerte) hasta que exista el sistema de gremios.
func toggle_guild() -> void:
	if _windows != null:
		_windows.toggle_guild()


func toggle_minimap() -> void:
	if _minimap != null:
		_minimap.toggle()


# Usa el quickslot `index` del cinturón (teclas numéricas del root, o clic en el
# hueco). El taskbar resuelve el slot de inventario y emite use_item; fail-closed si
# el ítem ya no está. El keybind numérico vive en online_client_root.gd.
func use_quickslot(index: int) -> void:
	if _taskbar != null:
		_taskbar.use_quickslot(index)


# Enter abre/enfoca la línea de chat (como en el cliente original: Enter escribe,
# Enter envía). Devuelve true si el chat quedó visible y con foco.
func toggle_chat() -> bool:
	if _chat == null:
		return false
	_chat.toggle()
	return _chat.is_input_visible() if _chat.has_method("is_input_visible") else false
