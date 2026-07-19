class_name OnlineAlphaHud
extends CanvasLayer

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const LegacyUiAssetCatalog = preload(
	"res://client/online/ui/legacy_ui_asset_catalog.gd"
)
const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const InventoryWindow = preload("res://client/online/ui/windows/inventory_window.gd")
const CharacterWindow = preload("res://client/online/ui/windows/character_window.gd")
const ShopWindow = preload("res://client/online/ui/windows/shop_window.gd")
const SystemWindow = preload("res://client/online/ui/windows/system_window.gd")

enum CharacterScreenMode {
	UNSET,
	SELECT,
	CREATE,
}

signal login_requested(username: String, password: String)
signal refresh_characters_requested
signal create_warrior_requested(display_name: String, kingdom: int)
signal select_character_requested(character_id: int)
signal chat_requested(message: String)
signal attack_requested
signal pickup_requested
signal use_item_requested(slot: int)
signal equip_item_requested(slot: int)
signal unequip_item_requested(equipment_slot: String)
signal shop_buy_requested(npc_entity_id: int, item_vnum: int, count: int)
signal quest_accept_requested(npc_entity_id: int)
signal travel_requested(destination_map_id: int)
signal distribute_stat_requested(stat_name: String)
signal return_to_select_requested

var _login_panel: Control
var _character_panel: Control
var _world_panel: Control
var _server_board: Control
var _ui_textures: Dictionary = {}
var _ui_asset_error := ""
var _username: LineEdit
var _password: LineEdit
var _character_name: LineEdit
var _kingdom_options: OptionButton
var _character_options: OptionButton
var _create_button: Button
var _select_button: Button
var _character_select_controls: Control
var _character_create_controls: Control
var _character_class_label: TextureRect
var _character_display_name: Label
var _character_empire_name: Label
var _character_flag: TextureRect
var _character_feedback_label: Label
var _hp_label: Label
var _map_label: Label
var _gold_label: Label
var _death_label: Label
var _selection_label: Label
var _feedback_label: Label
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _inventory_rows: VBoxContainer
var _equipment_rows: VBoxContainer
var _shop_label: Label
var _quest_label: Label
var _quest_button: Button
var _attack_button: Button
var _pickup_button: Button
var _buy_sword_button: Button
var _buy_potion_button: Button
var _travel_label: Label
var _travel_button: Button
var _error_label: Label
var _loading_overlay: Control
var _loading_frame_rect: TextureRect
var _loading_gauge_full: Control
var _loading_frames: Array[Texture2D] = []
var _loading_gauge_full_width := 0.0
var _loading_frame_index := 0
var _loading_frame_timer := 0.0
var _loading_elapsed := 0.0
var _intro_warrior: Node3D
var _vkey_focus_target: LineEdit
var _vkey_char_buttons: Array[TextureButton] = []
var _vkey_char_labels: Array[Label] = []
var _vkey_lowers := ""
var _vkey_uppers := ""
var _vkey_symbols := ""
var _vkey_mode := "lower"
var _minimap_radar: Control
var _minimap_open_button: TextureButton
var _minimap_widgets: Array[Control] = []
var _hp_gauge: TextureProgressBar
var _sp_gauge: TextureProgressBar
var _st_gauge: TextureProgressBar
var _exp_points: Array[TextureRect] = []
var _character_window: Control
var _inventory_window: Control
var _shop_window: Control
var _system_window: Control
var _inventory_modal: InventoryWindow
var _character_modal: CharacterWindow
var _shop_modal: ShopWindow
var _system_modal: SystemWindow
var _chat_input_row: Control
var _travel_destination_map_id := 0
var _selected_npc_entity_id := 0
var _create_pending := false
var _last_character_count := -1
var _create_feedback_override := ""
var _create_feedback_is_error := false
var _character_screen_mode := CharacterScreenMode.UNSET


func _ready() -> void:
	_build_ui()


func render(state: RefCounted) -> void:
	if _login_panel == null:
		return
	_login_panel.visible = state.phase == OnlineClientState.Phase.LOGIN
	_character_panel.visible = state.phase == OnlineClientState.Phase.CHARACTER_LIST
	_world_panel.visible = state.phase == OnlineClientState.Phase.WORLD
	_error_label.text = "" if state.last_error.is_empty() else "Servidor: %s" % state.last_error
	if state.phase == OnlineClientState.Phase.CHARACTER_LIST:
		_render_characters(state.characters)
		_render_character_create_state(state.characters, state.last_error)
	elif state.phase == OnlineClientState.Phase.WORLD:
		_render_world(state)
	else:
		_create_pending = false
		_last_character_count = -1
		_create_feedback_override = ""
		_create_feedback_is_error = false
		_character_screen_mode = CharacterScreenMode.UNSET
		_update_character_create_form()


func _build_ui() -> void:
	var full := Control.new()
	full.name = "LegacyInterface"
	full.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Transparente al ratón: los eventos sobre zonas vacías caen a
	# _unhandled_input (cámara/selección del mundo). Los hijos interactivos
	# (login, botones, ventanas) siguen capturando lo suyo con su propio filtro.
	full.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(full)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Tahoma", "DejaVu Sans"])
	full.add_theme_font_override("font", font)
	full.add_theme_font_size_override("font_size", 12)

	var catalog_result := LegacyUiAssetCatalog.load_catalog(
		LegacyUiAssetCatalog.default_root()
	)
	if bool(catalog_result.ok):
		_ui_textures = catalog_result.textures
	else:
		_ui_asset_error = "%s · %s" % [
			str(catalog_result.code), str(catalog_result.detail),
		]

	_build_login_intro(full)
	_build_character_intro(full)

	_world_panel = Control.new()
	_world_panel.name = "WorldInterface"
	_world_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Igual que el contenedor raíz: transparente al ratón para que el clic
	# izquierdo (mover/seleccionar) y el arrastre con botón derecho (orbitar la
	# cámara) lleguen a _unhandled_input en vez de comérselos el panel.
	_world_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	full.add_child(_world_panel)
	_build_world_hud()

	_build_loading_overlay(full)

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
	full.add_child(_error_label)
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
		full.add_child(asset_error)


func _build_loading_overlay(parent: Control) -> void:
	_loading_overlay = Control.new()
	_loading_overlay.name = "LoadingOverlay"
	_loading_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_loading_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_loading_overlay.z_index = 90
	_loading_overlay.visible = false
	parent.add_child(_loading_overlay)

	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.03, 0.03, 0.06, 1.0)
	_loading_overlay.add_child(backdrop)

	# Gauge canónico de introloading.py: GageBoard en (SCREEN_W/2-200,
	# SCREEN_H*500/600) = (440,600) a 1280×720, con el marco animado de 24
	# frames (loading_frame_00..23) y el gauge empty/full en (70,25).
	_loading_frames.clear()
	for frame_index in range(24):
		var frame := _texture("loading_frame_%02d" % frame_index)
		if frame != null:
			_loading_frames.append(frame)

	var gage_board := Control.new()
	gage_board.name = "GageBoard"
	gage_board.position = Vector2(440.0, 600.0)
	gage_board.size = Vector2(400.0, 80.0)
	gage_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_overlay.add_child(gage_board)

	if not _loading_frames.is_empty():
		_loading_frame_rect = TextureRect.new()
		_loading_frame_rect.name = "BackGage"
		_loading_frame_rect.texture = _loading_frames[0]
		_loading_frame_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gage_board.add_child(_loading_frame_rect)

	var gauge_empty := _texture("loading_gauge_empty")
	if gauge_empty != null:
		var empty_rect := TextureRect.new()
		empty_rect.name = "EmptyGauge"
		empty_rect.texture = gauge_empty
		empty_rect.position = Vector2(70.0, 25.0)
		empty_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gage_board.add_child(empty_rect)
		_loading_gauge_full_width = gauge_empty.get_size().x

	var gauge_full := _texture("loading_gauge_full")
	if gauge_full != null:
		# La barra llena se recorta al porcentaje via clip_contents del contenedor.
		_loading_gauge_full = Control.new()
		_loading_gauge_full.name = "FullGaugeClip"
		_loading_gauge_full.position = Vector2(70.0, 25.0)
		_loading_gauge_full.size = Vector2(0.0, gauge_full.get_size().y)
		_loading_gauge_full.clip_contents = true
		_loading_gauge_full.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gage_board.add_child(_loading_gauge_full)
		var full_rect := TextureRect.new()
		full_rect.texture = gauge_full
		full_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_loading_gauge_full.add_child(full_rect)
		if _loading_gauge_full_width <= 0.0:
			_loading_gauge_full_width = gauge_full.get_size().x


func _process(delta: float) -> void:
	# Preview del personaje girando en select/create, como en el cliente real.
	if (
		_intro_warrior != null
		and _character_panel != null
		and _character_panel.visible
	):
		_intro_warrior.rotation.y = wrapf(
			_intro_warrior.rotation.y + delta * deg_to_rad(24.0), -PI, PI
		)
	if _loading_overlay == null or not _loading_overlay.visible:
		return
	# El gauge llena hacia el 90% mientras dura la carga (síncrona) y se completa
	# al ocultarse; el marco de 24 frames anima en bucle como en introloading.py.
	_loading_elapsed += delta
	var percent := 0.9 * (1.0 - exp(-_loading_elapsed * 1.5))
	if _loading_gauge_full != null:
		_loading_gauge_full.size.x = _loading_gauge_full_width * percent
	if not _loading_frames.is_empty() and _loading_frame_rect != null:
		_loading_frame_timer += delta
		if _loading_frame_timer >= 0.05:
			_loading_frame_timer = 0.0
			_loading_frame_index = (_loading_frame_index + 1) % _loading_frames.size()
			_loading_frame_rect.texture = _loading_frames[_loading_frame_index]


func show_loading(_city_label: String) -> void:
	if _loading_overlay == null:
		return
	_loading_elapsed = 0.0
	_loading_frame_index = 0
	_loading_frame_timer = 0.0
	if _loading_gauge_full != null:
		_loading_gauge_full.size.x = 0.0
	_loading_overlay.visible = true


func hide_loading() -> void:
	if _loading_overlay == null:
		return
	if _loading_gauge_full != null:
		_loading_gauge_full.size.x = _loading_gauge_full_width
	_loading_overlay.visible = false


func _build_login_intro(parent: Control) -> void:
	_login_panel = Control.new()
	_login_panel.name = "LoginIntro"
	_login_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(_login_panel)
	_add_intro_background(_login_panel, "login_background")

	var server_bar := Panel.new()
	server_bar.name = "SelectedServer"
	server_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	server_bar.offset_left = -104.0
	server_bar.offset_top = -445.0
	server_bar.offset_right = 104.0
	server_bar.offset_bottom = -415.0
	server_bar.add_theme_stylebox_override("panel", _thinboard_style())
	_login_panel.add_child(server_bar)
	var server_label := Label.new()
	server_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	server_label.offset_left = 15.0
	server_label.offset_right = -58.0
	server_label.text = "Alpha LAN · CH 1"
	server_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	server_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	server_label.modulate = Color(0.86, 0.86, 0.86)
	server_bar.add_child(server_label)
	var change_server := _legacy_button("small", "Cambiar")
	change_server.name = "ChangeServerButton"
	change_server.position = Vector2(150.0, 4.0)
	change_server.pressed.connect(func() -> void: _server_board.visible = true)
	server_bar.add_child(change_server)

	var board := TextureRect.new()
	board.name = "LoginBoard"
	board.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	board.offset_left = -104.0
	board.offset_top = -410.0
	board.offset_right = 104.0
	board.offset_bottom = -313.0
	board.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	board.stretch_mode = TextureRect.STRETCH_SCALE
	board.texture = _texture("login_board")
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_login_panel.add_child(board)

	_username = LineEdit.new()
	_username.name = "ID_EditLine"
	_username.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_username.offset_left = -27.0
	_username.offset_top = -394.0
	_username.offset_right = 93.0
	_username.offset_bottom = -376.0
	_username.max_length = 16
	_username.text = "alpha_test"
	_username.add_theme_color_override("font_color", Color.WHITE)
	_username.text_submitted.connect(func(_value: String) -> void: _password.grab_focus())
	_make_line_edit_transparent(_username)
	_login_panel.add_child(_username)

	_password = LineEdit.new()
	_password.name = "Password_EditLine"
	_password.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_password.offset_left = -27.0
	_password.offset_top = -367.0
	_password.offset_right = 93.0
	_password.offset_bottom = -349.0
	_password.max_length = 16
	_password.secret = true
	_password.text = "alpha-pass-01"
	_password.add_theme_color_override("font_color", Color.WHITE)
	_password.text_submitted.connect(func(_value: String) -> void: _on_login_pressed())
	_make_line_edit_transparent(_password)
	_login_panel.add_child(_password)

	var login_button := _legacy_button("large", "Conectar")
	login_button.name = "LoginButton"
	login_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	login_button.offset_left = -89.0
	login_button.offset_top = -345.0
	login_button.offset_right = -1.0
	login_button.offset_bottom = -324.0
	login_button.pressed.connect(_on_login_pressed)
	_login_panel.add_child(login_button)

	_vkey_focus_target = _username
	_username.focus_entered.connect(func() -> void: _vkey_focus_target = _username)
	_password.focus_entered.connect(func() -> void: _vkey_focus_target = _password)
	_build_virtual_keyboard()

	var exit_button := _legacy_button("large", "Salir")
	exit_button.name = "LoginExitButton"
	exit_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	exit_button.offset_left = 1.0
	exit_button.offset_top = -345.0
	exit_button.offset_right = 89.0
	exit_button.offset_bottom = -324.0
	exit_button.pressed.connect(func() -> void: get_tree().quit(0))
	_login_panel.add_child(exit_button)
	_build_server_board()


func _build_server_board() -> void:
	_server_board = Panel.new()
	_server_board.name = "ServerBoard"
	_server_board.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_server_board.offset_left = -187.5
	_server_board.offset_top = -472.0
	_server_board.offset_right = 187.5
	_server_board.offset_bottom = -72.0
	_server_board.add_theme_stylebox_override("panel", _thinboard_style())
	_server_board.visible = false
	_server_board.z_index = 20
	_login_panel.add_child(_server_board)
	var title := Label.new()
	title.position = Vector2(10.0, 12.0)
	title.size = Vector2(355.0, 20.0)
	title.text = "Elegir servidor"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_server_board.add_child(title)

	var servers := ItemList.new()
	servers.name = "ServerList"
	servers.position = Vector2(10.0, 40.0)
	servers.size = Vector2(232.0, 351.0)
	servers.add_item("Alpha LAN privado")
	servers.select(0)
	_server_board.add_child(servers)
	var channels := ItemList.new()
	channels.name = "ChannelList"
	channels.position = Vector2(255.0, 40.0)
	channels.size = Vector2(109.0, 300.0)
	channels.add_item("CH 1")
	channels.select(0)
	_server_board.add_child(channels)
	var accept := _legacy_button("large", "Aceptar")
	accept.name = "AcceptServerButton"
	accept.position = Vector2(267.0, 351.0)
	accept.pressed.connect(func() -> void: _server_board.visible = false)
	_server_board.add_child(accept)
	var close := _legacy_button("large", "Salir")
	close.name = "CloseServerButton"
	close.position = Vector2(267.0, 373.0)
	close.pressed.connect(func() -> void: _server_board.visible = false)
	_server_board.add_child(close)


func _build_character_intro(parent: Control) -> void:
	_character_panel = Control.new()
	_character_panel.name = "CharacterIntro"
	_character_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(_character_panel)
	_add_intro_background(_character_panel, "select_background")
	_build_character_stage(_character_panel)

	var board := Control.new()
	board.name = "CharacterBoard"
	board.anchor_left = 65.0 / 800.0
	board.anchor_right = 65.0 / 800.0
	board.anchor_top = 220.0 / 600.0
	board.anchor_bottom = 220.0 / 600.0
	board.offset_right = 208.0
	board.offset_bottom = 323.0
	_character_panel.add_child(board)

	var board_background := Panel.new()
	board_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board_background.add_theme_stylebox_override("panel", _thinboard_style())
	board.add_child(board_background)

	_character_class_label = TextureRect.new()
	_character_class_label.name = "WarriorLabel"
	_character_class_label.position = Vector2(-27.0, -149.0)
	_character_class_label.size = Vector2(256.0, 146.0)
	_character_class_label.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_character_class_label.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_character_class_label.texture = _texture("warrior_label")
	_character_class_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(_character_class_label)

	_character_flag = TextureRect.new()
	_character_flag.name = "EmpireFlag"
	_character_flag.position = Vector2(21.0, 12.0)
	_character_flag.size = Vector2(64.0, 40.0)
	_character_flag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_character_flag.stretch_mode = TextureRect.STRETCH_SCALE
	_character_flag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(_character_flag)

	_character_empire_name = _intro_value_label(board, Vector2(100.0, 12.0), Vector2(91.0, 17.0))
	_character_empire_name.name = "EmpireName"
	var guild := _intro_value_label(board, Vector2(100.0, 33.0), Vector2(91.0, 17.0))
	guild.name = "GuildName"
	guild.text = "Sin gremio"

	_character_options = OptionButton.new()
	_character_options.name = "CharacterRosterModel"
	_character_options.visible = false
	board.add_child(_character_options)

	_build_character_select_controls(board)
	_build_character_create_controls(board)
	_update_character_mode_visibility()
	_update_character_create_form()


func _build_character_select_controls(board: Control) -> void:
	_character_select_controls = Control.new()
	_character_select_controls.name = "SelectControls"
	_character_select_controls.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.add_child(_character_select_controls)

	_character_display_name = _intro_parameter_row(
		_character_select_controls, "Nombre", 63.0, ""
	)
	_intro_parameter_row(_character_select_controls, "Nivel", 89.0, "1")
	_intro_parameter_row(_character_select_controls, "Tiempo", 115.0, "0 min")
	_intro_stat_row(_character_select_controls, "HP", 141.0, 4, Color("c56969"))
	_intro_stat_row(_character_select_controls, "INT", 167.0, 3, Color("c568a4"))
	_intro_stat_row(_character_select_controls, "STR", 193.0, 6, Color("9068c5"))
	_intro_stat_row(_character_select_controls, "DEX", 219.0, 3, Color("6893c5"))

	_select_button = _legacy_button("xlarge", "Empezar")
	_select_button.name = "StartCharacterButton"
	_select_button.position = Vector2(14.0, 249.0)
	_select_button.pressed.connect(_on_select_pressed)
	_character_select_controls.add_child(_select_button)

	var open_create := _legacy_button("large", "Crear")
	open_create.name = "OpenCreateButton"
	open_create.position = Vector2(14.0, 284.0)
	open_create.pressed.connect(_on_open_create_pressed)
	_character_select_controls.add_child(open_create)
	var refresh := _legacy_button("large", "Actualizar")
	refresh.name = "RefreshCharactersButton"
	refresh.position = Vector2(105.0, 284.0)
	refresh.pressed.connect(func() -> void: refresh_characters_requested.emit())
	_character_select_controls.add_child(refresh)

	var left := _legacy_button("xlarge", "◀")
	left.name = "PreviousCharacterButton"
	left.anchor_left = 0.48
	left.anchor_right = 0.48
	left.anchor_top = 0.84167
	left.anchor_bottom = 0.84167
	left.offset_right = 180.0
	left.offset_bottom = 25.0
	left.pressed.connect(_cycle_character.bind(-1))
	_character_panel.add_child(left)
	var right := _legacy_button("xlarge", "▶")
	right.name = "NextCharacterButton"
	right.anchor_left = 0.6975
	right.anchor_right = 0.6975
	right.anchor_top = 0.84167
	right.anchor_bottom = 0.84167
	right.offset_right = 180.0
	right.offset_bottom = 25.0
	right.pressed.connect(_cycle_character.bind(1))
	_character_panel.add_child(right)


func _build_character_create_controls(board: Control) -> void:
	_character_create_controls = Control.new()
	_character_create_controls.name = "CreateControls"
	_character_create_controls.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.add_child(_character_create_controls)

	var description_panel := Panel.new()
	description_panel.position = Vector2(8.0, 10.0)
	description_panel.size = Vector2(189.0, 122.0)
	description_panel.clip_contents = true
	var description_style := StyleBoxFlat.new()
	description_style.bg_color = Color(0.04, 0.04, 0.04, 0.78)
	description_style.border_width_left = 1
	description_style.border_width_top = 1
	description_style.border_width_right = 1
	description_style.border_width_bottom = 1
	description_style.border_color = Color("aaa6a1")
	description_panel.add_theme_stylebox_override("panel", description_style)
	_character_create_controls.add_child(description_panel)
	var description := Label.new()
	description.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	description.offset_left = 8.0
	description.offset_top = 8.0
	description.offset_right = -8.0
	description.offset_bottom = -8.0
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.add_theme_font_size_override("font_size", 12)
	description.text = (
		"GUERRERO\n\nEspecialista en combate cuerpo a cuerpo. "
		+ "Gran fuerza, resistencia y manejo de espada."
	)
	description_panel.add_child(description)

	_intro_create_stat(_character_create_controls, "HP", 138.0, 4, Color("c56969"))
	_intro_create_stat(_character_create_controls, "INT", 157.0, 3, Color("c568a4"))
	_intro_create_stat(_character_create_controls, "STR", 176.0, 6, Color("9068c5"))
	_intro_create_stat(_character_create_controls, "DEX", 195.0, 3, Color("6893c5"))

	var name_label := Label.new()
	name_label.position = Vector2(15.0, 218.0)
	name_label.text = "Nombre"
	_character_create_controls.add_child(name_label)
	_character_name = LineEdit.new()
	_character_name.name = "CharacterNameInput"
	_character_name.position = Vector2(65.0, 216.0)
	_character_name.size = Vector2(125.0, 20.0)
	_character_name.max_length = 12
	_character_name.text_changed.connect(_on_character_name_changed)
	_character_create_controls.add_child(_character_name)

	var kingdom_label := Label.new()
	kingdom_label.position = Vector2(15.0, 247.0)
	kingdom_label.text = "Reino"
	_character_create_controls.add_child(kingdom_label)
	_kingdom_options = OptionButton.new()
	_kingdom_options.name = "KingdomOptions"
	_kingdom_options.position = Vector2(65.0, 242.0)
	_kingdom_options.size = Vector2(125.0, 24.0)
	for kingdom: int in [1, 2, 3]:
		_kingdom_options.add_item(_empire_name(kingdom), kingdom)
	_kingdom_options.select(0)
	_kingdom_options.item_selected.connect(_on_kingdom_selected)
	_character_create_controls.add_child(_kingdom_options)

	_create_button = _legacy_button("large", "Crear")
	_create_button.name = "CreateCharacterButton"
	_create_button.position = Vector2(11.0, 294.0)
	_create_button.pressed.connect(_on_create_pressed)
	_character_create_controls.add_child(_create_button)
	var cancel := _legacy_button("large", "Cancelar")
	cancel.name = "CancelCreateButton"
	cancel.position = Vector2(109.0, 294.0)
	cancel.pressed.connect(_on_cancel_create_pressed)
	_character_create_controls.add_child(cancel)

	_character_feedback_label = Label.new()
	_character_feedback_label.name = "CharacterCreateFeedback"
	_character_feedback_label.position = Vector2(0.0, 330.0)
	_character_feedback_label.size = Vector2(260.0, 58.0)
	_character_feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_character_create_controls.add_child(_character_feedback_label)


func _add_intro_background(parent: Control, asset_id: String) -> void:
	var fallback := ColorRect.new()
	fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fallback.color = Color(0.025, 0.02, 0.02)
	fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(fallback)
	var texture := _texture(asset_id)
	if texture == null:
		return
	var background := TextureRect.new()
	background.name = asset_id.to_pascal_case()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.stretch_mode = TextureRect.STRETCH_SCALE
	background.texture = texture
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(background)


func _legacy_button(size_name: String, text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.size = {
		"small": Vector2(43.0, 21.0),
		"middle": Vector2(61.0, 21.0),
		"large": Vector2(88.0, 21.0),
		"xlarge": Vector2(180.0, 25.0),
	}.get(size_name, Vector2(88.0, 21.0))
	button.add_theme_font_size_override("font_size", 11)
	for state: String in ["normal", "hover", "pressed"]:
		var suffix: String = {"normal": "01", "hover": "02", "pressed": "03"}[state]
		var texture := _texture("button_%s_%s" % [size_name, suffix])
		if texture == null:
			continue
		var style := StyleBoxTexture.new()
		style.texture = texture
		button.add_theme_stylebox_override(state, style)
	var normal_style: StyleBox = button.get_theme_stylebox("normal")
	button.add_theme_stylebox_override("disabled", normal_style)
	button.add_theme_color_override("font_disabled_color", Color(0.52, 0.52, 0.52))
	return button


func _build_virtual_keyboard() -> void:
	# Teclado virtual canónico del locale español (loginwindow.py + intrologin
	# .py): 46 teclas de carácter barajadas por sesión, shift y modo símbolos.
	var layout_path := ProjectSettings.globalize_path(
		"res://../config/virtual-keyboard-layout.v1.json"
	).simplify_path()
	var layout_file := FileAccess.open(layout_path, FileAccess.READ)
	if layout_file == null:
		push_error("Layout del teclado virtual ausente: %s" % layout_path)
		return
	var parsed: Variant = JSON.parse_string(layout_file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Layout del teclado virtual inválido")
		return
	var keys: Array = parsed.get("keys", [])
	if keys.is_empty():
		return

	# Cadenas canónicas de localeInfo (1252 es); el barajado replica el
	# anti-keylogger del cliente original.
	var canonical_uppers := "{1234567890}?QWERTYUIOP|+ASDFGHJKL:~\"ZXCVBNM<>"
	var canonical_lowers := "[1234567890]/qwertyuiop\\=asdfghjkl;`'zxcvbnm.,"
	var symbols := "!@#$%^&*()_+|{}:\"<>?~"
	var numbers := "1234567890-=\\[];',./`"
	var order := range(canonical_uppers.length())
	order.shuffle()
	_vkey_uppers = ""
	_vkey_lowers = ""
	for index: int in order:
		_vkey_uppers += canonical_uppers[index]
		_vkey_lowers += canonical_lowers[index]
	_vkey_symbols = symbols + numbers

	var keyboard := Panel.new()
	keyboard.name = "VirtualKeyboard"
	keyboard.anchor_left = 0.5
	keyboard.anchor_right = 0.5
	keyboard.anchor_top = 1.0
	keyboard.anchor_bottom = 1.0
	keyboard.offset_left = -282.0
	keyboard.offset_right = 282.0
	keyboard.offset_top = -300.0
	keyboard.offset_bottom = -46.0
	keyboard.add_theme_stylebox_override("panel", _thinboard_style())
	_login_panel.add_child(keyboard)

	_vkey_char_buttons.clear()
	_vkey_char_labels.clear()
	var character_index := 0
	for key_variant: Variant in keys:
		var key: Dictionary = key_variant
		var image := str(key.get("image", "key_normal")).trim_prefix("key_")
		var button := TextureButton.new()
		button.name = str(key.get("name", "key"))
		button.position = Vector2(float(key.get("x", 0)), float(key.get("y", 0)))
		button.texture_normal = _texture("vkey_%s_01" % image)
		button.texture_hover = _texture("vkey_%s_02" % image)
		button.texture_pressed = _texture("vkey_%s_03" % image)
		keyboard.add_child(button)
		match str(key.get("name", "")):
			"key_space":
				button.pressed.connect(_vkey_insert.bind(" "))
			"key_backspace":
				button.pressed.connect(_on_vkey_backspace)
			"key_enter":
				button.pressed.connect(_on_login_pressed)
			"key_shift":
				button.toggle_mode = true
				button.toggled.connect(
					func(active: bool) -> void:
						_vkey_mode = "upper" if active else "lower"
						_refresh_vkey_labels()
				)
			"key_at":
				button.toggle_mode = true
				button.toggled.connect(
					func(active: bool) -> void:
						_vkey_mode = "symbol" if active else "lower"
						_refresh_vkey_labels()
				)
			_:
				var slot := character_index
				character_index += 1
				var label := Label.new()
				label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
				label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				label.add_theme_font_size_override("font_size", 11)
				label.mouse_filter = Control.MOUSE_FILTER_IGNORE
				button.add_child(label)
				button.pressed.connect(_on_vkey_character.bind(slot))
				_vkey_char_buttons.append(button)
				_vkey_char_labels.append(label)
	_refresh_vkey_labels()


func _vkey_active_map() -> String:
	match _vkey_mode:
		"upper":
			return _vkey_uppers
		"symbol":
			return _vkey_symbols
		_:
			return _vkey_lowers


func _refresh_vkey_labels() -> void:
	var map := _vkey_active_map()
	for slot in range(_vkey_char_labels.size()):
		_vkey_char_labels[slot].text = map[slot] if slot < map.length() else ""
		_vkey_char_buttons[slot].disabled = slot >= map.length()


func _on_vkey_character(slot: int) -> void:
	var map := _vkey_active_map()
	if slot < map.length():
		_vkey_insert(map[slot])


func _vkey_insert(character: String) -> void:
	var target := _vkey_focus_target if _vkey_focus_target != null else _username
	if target == null or target.text.length() >= target.max_length:
		return
	target.text += character
	target.caret_column = target.text.length()


func _on_vkey_backspace() -> void:
	var target := _vkey_focus_target if _vkey_focus_target != null else _username
	if target == null or target.text.is_empty():
		return
	target.text = target.text.substr(0, target.text.length() - 1)
	target.caret_column = target.text.length()


func _thinboard_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 0.51)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.32, 0.30, 0.28, 0.95)
	style.corner_radius_top_left = 3
	style.corner_radius_top_right = 3
	style.corner_radius_bottom_left = 3
	style.corner_radius_bottom_right = 3
	return style


func _make_line_edit_transparent(line_edit: LineEdit) -> void:
	var empty := StyleBoxEmpty.new()
	line_edit.add_theme_stylebox_override("normal", empty)
	line_edit.add_theme_stylebox_override("focus", empty)
	line_edit.add_theme_font_size_override("font_size", 12)
	line_edit.caret_blink = true


func _intro_value_label(parent: Control, position: Vector2, size: Vector2) -> Label:
	var slot := Panel.new()
	slot.position = position
	slot.size = size
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.02, 0.02, 0.68)
	style.border_width_left = 1
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.27, 0.25, 0.23)
	slot.add_theme_stylebox_override("panel", style)
	parent.add_child(slot)
	var label := Label.new()
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 10)
	slot.add_child(label)
	return label


func _intro_parameter_row(parent: Control, title: String, y: float, value: String) -> Label:
	var title_label := Label.new()
	title_label.position = Vector2(17.0, y)
	title_label.text = title
	parent.add_child(title_label)
	var value_label := _intro_value_label(parent, Vector2(60.0, y - 2.0), Vector2(130.0, 17.0))
	value_label.text = value
	return value_label


func _intro_stat_row(
	parent: Control,
	title: String,
	y: float,
	value: int,
	color: Color
) -> void:
	var title_label := Label.new()
	title_label.position = Vector2(17.0, y)
	title_label.text = title
	parent.add_child(title_label)
	var gauge := ProgressBar.new()
	gauge.position = Vector2(47.0, y + 4.0)
	gauge.size = Vector2(100.0, 8.0)
	gauge.max_value = 90.0
	gauge.value = float(value * 10)
	gauge.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	gauge.add_theme_stylebox_override("fill", fill)
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.03, 0.03, 0.03, 0.9)
	gauge.add_theme_stylebox_override("background", background)
	parent.add_child(gauge)
	var value_label := _intro_value_label(parent, Vector2(151.0, y - 2.0), Vector2(39.0, 17.0))
	value_label.text = str(value)


func _intro_create_stat(
	parent: Control,
	title: String,
	y: float,
	value: int,
	color: Color
) -> void:
	var title_label := Label.new()
	title_label.position = Vector2(15.0, y)
	title_label.text = title
	parent.add_child(title_label)
	var gauge := ProgressBar.new()
	gauge.position = Vector2(45.0, y + 4.0)
	gauge.size = Vector2(120.0, 8.0)
	gauge.max_value = 16.0
	gauge.value = float(value)
	gauge.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	gauge.add_theme_stylebox_override("fill", fill)
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.03, 0.03, 0.03, 0.9)
	gauge.add_theme_stylebox_override("background", background)
	parent.add_child(gauge)
	var value_label := _intro_value_label(parent, Vector2(169.0, y - 2.0), Vector2(24.0, 17.0))
	value_label.text = str(value)


func _texture(asset_id: String) -> Texture2D:
	return _ui_textures.get(asset_id) as Texture2D


func _build_world_hud() -> void:
	_build_world_overlay_labels()
	_build_world_taskbar()
	_build_world_minimap()
	_build_world_chat()
	_build_world_windows()


func _build_world_overlay_labels() -> void:
	# Mensajes de estado sobre el mundo, sin paneles opacos: el aspecto inicial
	# debe ser el cliente real (taskbar, minimapa y chat transparentes).
	_death_label = _overlay_label(Vector2(340.0, 96.0), Vector2(600.0, 24.0), 15)
	_selection_label = _overlay_label(Vector2(240.0, 8.0), Vector2(800.0, 22.0), 12)
	_feedback_label = _overlay_label(Vector2(240.0, 30.0), Vector2(800.0, 22.0), 11)


func _overlay_label(
	label_position: Vector2, label_size: Vector2, font_size: int
) -> Label:
	var label := Label.new()
	label.position = label_position
	label.size = label_size
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_world_panel.add_child(label)
	return label


func _build_world_taskbar() -> void:
	# Layout auditado de locale/es/ui/taskbar.py a 1280×720: barra en y=683,
	# gauge board en (0,673), EXP en (158,683), base tileada desde x=263.
	var taskbar := Control.new()
	taskbar.name = "TaskBar"
	taskbar.position = Vector2(0.0, 683.0)
	taskbar.size = Vector2(1280.0, 37.0)
	_world_panel.add_child(taskbar)

	var base := TextureRect.new()
	base.name = "BaseBoard"
	base.texture = _texture("taskbar_base")
	base.stretch_mode = TextureRect.STRETCH_TILE
	base.position = Vector2(263.0, 0.0)
	base.size = Vector2(1280.0 - 263.0, 37.0)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	taskbar.add_child(base)

	var gauge_board := TextureRect.new()
	gauge_board.name = "GaugeBoard"
	gauge_board.texture = _texture("taskbar_gauge")
	gauge_board.position = Vector2(0.0, -10.0)
	gauge_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	taskbar.add_child(gauge_board)
	_hp_gauge = _taskbar_fill("taskbar_hp_fill", Vector2(59.0, 14.0), gauge_board)
	_sp_gauge = _taskbar_fill("taskbar_sp_fill", Vector2(59.0, 24.0), gauge_board)
	_st_gauge = _taskbar_fill("taskbar_st_fill", Vector2(59.0, 38.0), gauge_board)

	var exp_board := TextureRect.new()
	exp_board.name = "ExpBoard"
	exp_board.texture = _texture("taskbar_exp_gauge")
	exp_board.position = Vector2(158.0, 0.0)
	exp_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	taskbar.add_child(exp_board)
	_exp_points.clear()
	for point_index in 4:
		var point := TextureRect.new()
		point.texture = _texture("taskbar_exp_point")
		point.position = Vector2(5.0 + 25.0 * point_index, 9.0)
		point.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# La Alpha aún no modela EXP; los puntos permanecen ocultos en vez de
		# fingir una barra llena.
		point.visible = false
		exp_board.add_child(point)
		_exp_points.append(point)

	for mouse_x: float in [512.0, 845.0]:
		var mouse_icon := TextureRect.new()
		mouse_icon.texture = _texture("taskbar_mouse_01")
		mouse_icon.position = Vector2(mouse_x, 3.0)
		mouse_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		taskbar.add_child(mouse_icon)

	_build_world_quickslots(taskbar)

	var chat_toggle := _taskbar_texture_button("chat", Vector2(494.0, 1.0))
	chat_toggle.tooltip_text = "Chat"
	chat_toggle.pressed.connect(_on_chat_toggle_pressed)
	taskbar.add_child(chat_toggle)

	var window_buttons: Array = [
		["character", 1136.0, "Personaje", _on_character_window_pressed],
		["inventory", 1170.0, "Inventario", _on_inventory_window_pressed],
		["community", 1204.0, "Comunidad (no disponible en Alpha)", Callable()],
		["system", 1238.0, "Sistema y viaje", _on_system_window_pressed],
	]
	for entry: Array in window_buttons:
		var button := _taskbar_texture_button(str(entry[0]), Vector2(float(entry[1]), 3.0))
		button.tooltip_text = str(entry[2])
		var handler: Callable = entry[3]
		if handler.is_null():
			button.disabled = true
		else:
			button.pressed.connect(handler)
		taskbar.add_child(button)


func _build_world_quickslots(taskbar: Control) -> void:
	# quickslot_board canónico: x=554, dos grupos de 4 huecos y columna de
	# paginación en x=826.
	for slot_index in 4:
		_add_quickslot_cell(taskbar, Vector2(554.0 + 32.0 * slot_index, 3.0), "taskbar_key_%d" % (slot_index + 1))
	for slot_index in 4:
		_add_quickslot_cell(taskbar, Vector2(696.0 + 32.0 * slot_index, 3.0), "taskbar_key_f%d" % (slot_index + 1))

	var page_board := TextureRect.new()
	page_board.texture = _texture("taskbar_quick_board")
	page_board.position = Vector2(827.0, 15.0)
	page_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	taskbar.add_child(page_board)
	var page_up := _taskbar_texture_button("quick_up", Vector2(827.0, 9.0))
	page_up.tooltip_text = "Página rápida anterior (decorativo en Alpha)"
	taskbar.add_child(page_up)
	var page_down := _taskbar_texture_button("quick_down", Vector2(827.0, 24.0))
	page_down.tooltip_text = "Página rápida siguiente (decorativo en Alpha)"
	taskbar.add_child(page_down)


func _add_quickslot_cell(taskbar: Control, cell_position: Vector2, key_asset: String) -> void:
	var cell := TextureRect.new()
	cell.texture = _texture("taskbar_slot_base")
	cell.position = cell_position
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	taskbar.add_child(cell)
	var key_icon := TextureRect.new()
	key_icon.texture = _texture(key_asset)
	key_icon.position = Vector2(3.0, 3.0)
	key_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(key_icon)


func _taskbar_fill(
	asset_id: String, fill_position: Vector2, parent: Control
) -> TextureProgressBar:
	var bar := TextureProgressBar.new()
	bar.texture_progress = _texture(asset_id)
	bar.position = fill_position
	bar.fill_mode = TextureProgressBar.FILL_LEFT_TO_RIGHT
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 100.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(bar)
	return bar


func _taskbar_texture_button(group: String, button_position: Vector2) -> TextureButton:
	var button := TextureButton.new()
	button.position = button_position
	# Sin foco de teclado: si no, un botón enfocado se activaría con Espacio (que
	# solo debe atacar) o Intro, abriendo ventanas sin querer.
	button.focus_mode = Control.FOCUS_NONE
	button.texture_normal = _texture("taskbar_%s_01" % group)
	button.texture_hover = _texture("taskbar_%s_02" % group)
	button.texture_pressed = _texture("taskbar_%s_03" % group)
	return button


func _minimap_texture_button(group: String, button_position: Vector2) -> TextureButton:
	var button := TextureButton.new()
	button.position = button_position
	button.focus_mode = Control.FOCUS_NONE
	button.texture_normal = _texture("minimap_%s_default" % group)
	button.texture_hover = _texture("minimap_%s_over" % group)
	button.texture_pressed = _texture("minimap_%s_down" % group)
	return button


func _build_world_minimap() -> void:
	# uiscript/minimap.py: ventana 136×137 anclada al borde derecho superior.
	var minimap := Control.new()
	minimap.name = "MiniMap"
	minimap.position = Vector2(1144.0, 0.0)
	minimap.size = Vector2(136.0, 137.0)
	_world_panel.add_child(minimap)

	_minimap_radar = LegacyMiniMapRadar.new()
	_minimap_radar.name = "Radar"
	_minimap_radar.position = Vector2(4.0, 5.0)
	minimap.add_child(_minimap_radar)

	var frame := TextureRect.new()
	frame.name = "Frame"
	frame.texture = _texture("minimap_frame")
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap.add_child(frame)

	var atlas_button := _minimap_texture_button("atlas", Vector2(12.0, 12.0))
	atlas_button.tooltip_text = "Atlas (no disponible en Alpha)"
	atlas_button.disabled = true
	minimap.add_child(atlas_button)
	var scale_up := _minimap_texture_button("scale_up", Vector2(101.0, 116.0))
	scale_up.tooltip_text = "Acercar minimapa"
	scale_up.pressed.connect(func() -> void: _minimap_radar.call("adjust_zoom", 1.5))
	minimap.add_child(scale_up)
	var scale_down := _minimap_texture_button("scale_down", Vector2(115.0, 103.0))
	scale_down.tooltip_text = "Alejar minimapa"
	scale_down.pressed.connect(func() -> void: _minimap_radar.call("adjust_zoom", 1.0 / 1.5))
	minimap.add_child(scale_down)
	var close_button := _minimap_texture_button("close", Vector2(111.0, 6.0))
	close_button.tooltip_text = "Ocultar minimapa"
	close_button.pressed.connect(_on_minimap_close_pressed)
	minimap.add_child(close_button)
	_minimap_widgets.assign([
		_minimap_radar, frame, atlas_button, scale_up, scale_down, close_button,
	])

	_minimap_open_button = TextureButton.new()
	_minimap_open_button.texture_normal = _texture("minimap_open")
	_minimap_open_button.position = Vector2(104.0, 0.0)
	_minimap_open_button.tooltip_text = "Mostrar minimapa"
	_minimap_open_button.visible = false
	_minimap_open_button.pressed.connect(_on_minimap_open_pressed)
	minimap.add_child(_minimap_open_button)

	_map_label = Label.new()
	_map_label.position = Vector2(0.0, 140.0)
	_map_label.size = Vector2(136.0, 40.0)
	_map_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_map_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_label.add_theme_font_size_override("font_size", 9)
	_map_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	_map_label.add_theme_constant_override("shadow_offset_x", 1)
	_map_label.add_theme_constant_override("shadow_offset_y", 1)
	_map_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap.add_child(_map_label)


func _build_world_chat() -> void:
	# uichat.py: log transparente de 600 px sobre el mundo, sin panel opaco.
	_chat_log = RichTextLabel.new()
	_chat_log.name = "ChatLog"
	_chat_log.position = Vector2(10.0, 497.0)
	_chat_log.size = Vector2(600.0, 160.0)
	_chat_log.bbcode_enabled = false
	_chat_log.scroll_following = true
	_chat_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chat_log.add_theme_color_override("default_color", Color(0.96, 0.96, 0.92))
	_chat_log.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	_chat_log.add_theme_constant_override("shadow_offset_x", 1)
	_chat_log.add_theme_constant_override("shadow_offset_y", 1)
	_world_panel.add_child(_chat_log)

	_chat_input_row = Control.new()
	_chat_input_row.name = "ChatInputRow"
	_chat_input_row.position = Vector2(10.0, 660.0)
	_chat_input_row.size = Vector2(600.0, 20.0)
	_world_panel.add_child(_chat_input_row)
	_chat_input = LineEdit.new()
	_chat_input.size = Vector2(560.0, 20.0)
	_chat_input.placeholder_text = "Mensaje del mapa"
	_chat_input.add_theme_font_size_override("font_size", 11)
	_chat_input.text_submitted.connect(func(_text: String) -> void: _on_chat_pressed())
	_chat_input_row.add_child(_chat_input)
	var send_button := _taskbar_texture_button("send_chat", Vector2(566.0, 1.0))
	send_button.tooltip_text = "Enviar"
	send_button.pressed.connect(_on_chat_pressed)
	_chat_input_row.add_child(send_button)


func _build_world_windows() -> void:
	_character_window = _hud_window("CharacterWindow", Vector2(18.0, 60.0), Vector2(430.0, 0.0))
	var character_box := _window_content(_character_window)
	_add_title(character_box, "PERSONAJE")
	_hp_label = Label.new()
	_gold_label = Label.new()
	character_box.add_child(_hp_label)
	character_box.add_child(_gold_label)
	var action_row := HBoxContainer.new()
	character_box.add_child(action_row)
	_attack_button = Button.new()
	_attack_button.text = "Atacar [Espacio]"
	_attack_button.pressed.connect(func() -> void: attack_requested.emit())
	action_row.add_child(_attack_button)
	_pickup_button = Button.new()
	_pickup_button.text = "Recoger seleccionado"
	_pickup_button.pressed.connect(func() -> void: pickup_requested.emit())
	action_row.add_child(_pickup_button)
	_add_title(character_box, "EQUIPO")
	_equipment_rows = VBoxContainer.new()
	character_box.add_child(_equipment_rows)
	_add_title(character_box, "MISIÓN · GUARDIÁN 20354")
	_quest_label = Label.new()
	_quest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	character_box.add_child(_quest_label)
	_quest_button = Button.new()
	_quest_button.text = "Interactuar con guardián seleccionado"
	_quest_button.pressed.connect(_on_quest_pressed)
	character_box.add_child(_quest_button)

	_inventory_window = _hud_window("InventoryWindow", Vector2(860.0, 60.0), Vector2(340.0, 0.0))
	var inventory_box := _window_content(_inventory_window)
	_add_title(inventory_box, "INVENTARIO · 16 SLOTS")
	var inventory_scroll := ScrollContainer.new()
	inventory_scroll.custom_minimum_size = Vector2(320.0, 260.0)
	inventory_box.add_child(inventory_scroll)
	_inventory_rows = VBoxContainer.new()
	_inventory_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inventory_scroll.add_child(_inventory_rows)

	_shop_window = _hud_window("ShopWindow", Vector2(470.0, 140.0), Vector2(360.0, 0.0))
	var shop_box := _window_content(_shop_window)
	_add_title(shop_box, "TIENDA GENERAL")
	_shop_label = Label.new()
	_shop_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	shop_box.add_child(_shop_label)
	var buy_row := HBoxContainer.new()
	shop_box.add_child(buy_row)
	_buy_potion_button = Button.new()
	_buy_potion_button.text = "Poción 27001 · 32 yang"
	_buy_potion_button.pressed.connect(
		_emit_shop_buy.bind(GameplayCatalog.ITEM_RED_POTION_SMALL)
	)
	buy_row.add_child(_buy_potion_button)
	_buy_sword_button = Button.new()
	_buy_sword_button.text = "Espada 10 · 100 yang"
	_buy_sword_button.pressed.connect(
		_emit_shop_buy.bind(GameplayCatalog.ITEM_SWORD_PLUS_0)
	)
	buy_row.add_child(_buy_sword_button)

	_system_window = _hud_window("SystemWindow", Vector2(470.0, 420.0), Vector2(360.0, 0.0))
	var system_box := _window_content(_system_window)
	_add_title(system_box, "VIAJE ENTRE CIUDADES")
	_travel_label = Label.new()
	_travel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	system_box.add_child(_travel_label)
	_travel_button = Button.new()
	_travel_button.pressed.connect(_on_travel_pressed)
	system_box.add_child(_travel_button)

	_build_modular_windows()


# Ventanas del mundo recreadas 1:1 desde uiscript sobre LegacyBoard (marco
# 9-slice de root/ui.py). Sustituyen los paneles fijos anteriores.
func _build_modular_windows() -> void:
	# Ventanas fieles recreadas desde uiscript (LegacyBoard); posición canónica.
	_inventory_modal = InventoryWindow.new(_ui_textures)
	# Pegado al borde derecho de la pantalla (1280 - 176), altura canónica.
	_inventory_modal.position = Vector2(1104.0, 118.0)
	_world_panel.add_child(_inventory_modal)
	_inventory_modal.use_item.connect(
		func(slot: int) -> void: use_item_requested.emit(slot)
	)
	_inventory_modal.equip_item.connect(
		func(slot: int) -> void: equip_item_requested.emit(slot)
	)
	_inventory_modal.unequip_item.connect(
		func(equipment_slot: String) -> void: unequip_item_requested.emit(equipment_slot)
	)

	_character_modal = CharacterWindow.new(_ui_textures)
	_character_modal.position = Vector2(24.0, 161.0)
	_world_panel.add_child(_character_modal)
	_character_modal.distribute_stat.connect(
		func(stat_name: String) -> void: distribute_stat_requested.emit(stat_name)
	)
	_character_modal.unequip_item.connect(
		func(equipment_slot: String) -> void: unequip_item_requested.emit(equipment_slot)
	)

	_shop_modal = ShopWindow.new(_ui_textures)
	_shop_modal.position = Vector2(480.0, 150.0)
	_world_panel.add_child(_shop_modal)
	_shop_modal.buy_item.connect(
		func(npc: int, vnum: int, count: int) -> void:
			shop_buy_requested.emit(npc, vnum, count)
	)

	_system_modal = SystemWindow.new(_ui_textures)
	_system_modal.position = Vector2(480.0, 300.0)
	_world_panel.add_child(_system_modal)
	_system_modal.travel.connect(
		func(destination_map_id: int) -> void: travel_requested.emit(destination_map_id)
	)
	_system_modal.set_music_volume.connect(_on_music_volume_changed)
	_system_modal.set_sfx_volume.connect(_on_sfx_volume_changed)
	_system_modal.return_to_select.connect(
		func() -> void: return_to_select_requested.emit()
	)


func _on_music_volume_changed(percent: int) -> void:
	_set_bus_volume("Music", percent)


func _on_sfx_volume_changed(percent: int) -> void:
	_set_bus_volume("SFX", percent)


# Ajusta el volumen de un bus de audio por nombre; si el proyecto no define ese
# bus, cae al bus maestro para no fallar en silencio.
func _set_bus_volume(bus_name: String, percent: int) -> void:
	var bus_index := AudioServer.get_bus_index(bus_name)
	if bus_index < 0:
		bus_index = 0
	var linear := clampf(float(percent) / 100.0, 0.0, 1.0)
	AudioServer.set_bus_mute(bus_index, linear <= 0.0)
	if linear > 0.0:
		AudioServer.set_bus_volume_db(bus_index, linear_to_db(linear))


func _hud_window(
	window_name: String, window_position: Vector2, minimum_size: Vector2
) -> PanelContainer:
	var window := PanelContainer.new()
	window.name = window_name
	window.position = window_position
	window.custom_minimum_size = minimum_size
	window.visible = false
	_world_panel.add_child(window)
	return window


func _window_content(window: PanelContainer) -> VBoxContainer:
	var content := VBoxContainer.new()
	window.add_child(content)
	return content


func _on_chat_toggle_pressed() -> void:
	_chat_input_row.visible = not _chat_input_row.visible
	if _chat_input_row.visible:
		_chat_input.grab_focus()


func _on_character_window_pressed() -> void:
	_character_modal.toggle_window()


func _on_inventory_window_pressed() -> void:
	_inventory_modal.toggle_window()


func _on_system_window_pressed() -> void:
	_system_modal.toggle_window()


# Menú de escape (tecla ESC), como en el cliente original.
func toggle_system_menu() -> void:
	if _system_modal != null:
		_system_modal.toggle_window()


# Atajos de teclado canónicos: I = inventario, C = personaje, M = mapa.
func toggle_inventory() -> void:
	if _inventory_modal != null:
		_inventory_modal.toggle_window()


func toggle_character() -> void:
	if _character_modal != null:
		_character_modal.toggle_window()


func toggle_minimap() -> void:
	if _minimap_open_button == null:
		return
	if _minimap_open_button.visible:
		_on_minimap_open_pressed()
	else:
		_on_minimap_close_pressed()


func _on_minimap_close_pressed() -> void:
	for widget: Control in _minimap_widgets:
		widget.visible = false
	_minimap_open_button.visible = true


func _on_minimap_open_pressed() -> void:
	for widget: Control in _minimap_widgets:
		widget.visible = true
	_minimap_open_button.visible = false


func _render_characters(characters: Array) -> void:
	var previous_id := 0
	if _character_options.selected >= 0 and _character_options.item_count > 0:
		var previous_metadata: Variant = _character_options.get_item_metadata(
			_character_options.selected
		)
		if typeof(previous_metadata) in [TYPE_INT, TYPE_FLOAT]:
			previous_id = int(previous_metadata)
	_character_options.clear()
	for character_variant: Variant in characters:
		var character: Dictionary = character_variant
		_character_options.add_item(
			"%s · Warrior · Reino %d" % [
				str(character.display_name), int(character.kingdom),
			]
		)
		var index := _character_options.item_count - 1
		_character_options.set_item_metadata(index, int(character.character_id))
		if int(character.character_id) == previous_id:
			_character_options.select(index)
	if _character_options.item_count > 0 and _character_options.selected < 0:
		_character_options.select(0)
	if _character_screen_mode == CharacterScreenMode.UNSET:
		_character_screen_mode = (
			CharacterScreenMode.CREATE
			if characters.is_empty()
			else CharacterScreenMode.SELECT
		)
	elif characters.is_empty():
		_character_screen_mode = CharacterScreenMode.CREATE
	_update_selected_character_details()
	_update_character_mode_visibility()


func _render_character_create_state(characters: Array, last_error: String) -> void:
	var character_count := characters.size()
	if _last_character_count < 0:
		_last_character_count = character_count
	elif _create_pending:
		if character_count > _last_character_count:
			_create_pending = false
			_character_name.clear()
			_character_screen_mode = CharacterScreenMode.SELECT
			_set_character_create_feedback(
				"Personaje creado y añadido al roster.",
				false,
			)
		elif not last_error.is_empty():
			_create_pending = false
			_set_character_create_feedback(
				"No se pudo crear: %s" % last_error,
				true,
			)
	_last_character_count = character_count
	_update_character_create_form()
	_update_character_mode_visibility()


func _update_character_create_form() -> void:
	if _create_button == null or _character_feedback_label == null:
		return
	var display_name := _character_name.text.strip_edges()
	var valid_name := SessionProtocolV1.is_valid_display_name(display_name)
	var kingdom_selected := _kingdom_options.selected >= 0
	var roster_full := (
		_last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT
	)
	_create_button.disabled = (
		_create_pending or roster_full or not valid_name or not kingdom_selected
	)
	_character_name.editable = not _create_pending and not roster_full
	_kingdom_options.disabled = _create_pending or roster_full
	if not _create_feedback_override.is_empty():
		_character_feedback_label.text = _create_feedback_override
		_character_feedback_label.modulate = (
			Color(1.0, 0.42, 0.35)
			if _create_feedback_is_error
			else Color(0.55, 1.0, 0.55)
		)
	elif _create_pending:
		_character_feedback_label.text = "Creando… esperando confirmación del servidor."
		_character_feedback_label.modulate = Color(0.72, 0.86, 1.0)
	elif roster_full:
		_character_feedback_label.text = "La cuenta ya tiene el máximo de 4 personajes."
		_character_feedback_label.modulate = Color(0.84, 0.84, 0.72)
	elif display_name.is_empty():
		_character_feedback_label.text = (
			"Escribe un nombre de 2–12 caracteres ASCII "
			+ "(letras, números o _)."
		)
		_character_feedback_label.modulate = Color(0.84, 0.84, 0.72)
	elif not valid_name:
		_character_feedback_label.text = (
			"Nombre inválido: usa 2–12 caracteres ASCII, "
			+ "solo letras, números o _."
		)
		_character_feedback_label.modulate = Color(1.0, 0.42, 0.35)
	elif kingdom_selected:
		_character_feedback_label.text = "Listo para crear en Reino %d." % (
			_kingdom_options.get_item_id(_kingdom_options.selected)
		)
		_character_feedback_label.modulate = Color(0.55, 1.0, 0.55)


func _set_character_create_feedback(message: String, is_error: bool) -> void:
	_create_feedback_override = message
	_create_feedback_is_error = is_error


func _build_character_stage(parent: Control) -> void:
	# Escenario 3D del Guerrero canónico en el centro de select/create, como
	# en el cliente real. El fallo de carga del GLB es visible dentro del
	# propio actor; nunca un fondo vacío silencioso.
	var container := SubViewportContainer.new()
	container.name = "WarriorStage"
	container.stretch = true
	container.position = Vector2(410.0, 40.0)
	container.size = Vector2(460.0, 640.0)
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(container)
	var viewport := SubViewport.new()
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.size = Vector2i(460, 640)
	container.add_child(viewport)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42.0, -26.0, 0.0)
	light.light_energy = 1.35
	viewport.add_child(light)
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.74, 0.76, 0.84)
	environment.ambient_light_energy = 0.85
	world_environment.environment = environment
	viewport.add_child(world_environment)

	_intro_warrior = WarriorActor.new()
	_intro_warrior.name = "IntroWarrior"
	# El modelo mira a -Z (convención del mundo); el preview lo gira ~180° para
	# encarar la cámara (situada en +Z), como en la pantalla de creación real.
	_intro_warrior.rotation_degrees = Vector3(0.0, 197.0, 0.0)
	viewport.add_child(_intro_warrior)
	# Pose pasiva de "no seleccionado" al navegar; el original solo usa
	# intro_selected en el hueco realmente seleccionado (introselect.py).
	if _intro_warrior.has_method("play_motion"):
		_intro_warrior.call("play_motion", "intro_not_selected")

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 1.16, 3.1)
	camera.fov = 36.0
	viewport.add_child(camera)
	camera.look_at(Vector3(0.0, 0.98, 0.0), Vector3.UP)
	camera.current = true


func _update_character_mode_visibility() -> void:
	if _character_select_controls == null or _character_create_controls == null:
		return
	var selecting := _character_screen_mode == CharacterScreenMode.SELECT
	_character_select_controls.visible = selecting
	_character_create_controls.visible = not selecting
	if _intro_warrior != null and _intro_warrior.has_method("play_motion"):
		_intro_warrior.call(
			"play_motion", "intro_selected" if selecting else "intro_wait"
		)
	_character_class_label.visible = true
	_character_class_label.texture = _texture("warrior_label")
	for node_name: String in ["PreviousCharacterButton", "NextCharacterButton"]:
		var arrow := _character_panel.get_node_or_null(node_name) as Control
		if arrow != null:
			arrow.visible = selecting
	if selecting:
		_update_selected_character_details()
	else:
		_update_character_header(
			_kingdom_options.get_item_id(_kingdom_options.selected)
			if _kingdom_options != null and _kingdom_options.selected >= 0
			else 1,
			"Nuevo personaje",
		)


func _update_selected_character_details() -> void:
	if (
		_character_options == null
		or _character_options.item_count == 0
		or _character_options.selected < 0
	):
		_update_character_header(1, "Sin personaje")
		if _select_button != null:
			_select_button.disabled = true
		return
	var selected_index := _character_options.selected
	var metadata: Variant = _character_options.get_item_metadata(selected_index)
	var selected_id := int(metadata) if typeof(metadata) in [TYPE_INT, TYPE_FLOAT] else 0
	var selected_character: Dictionary = {}
	# El texto del OptionButton es solo el modelo interno; la cabecera visible
	# se deriva del roster ya normalizado por OnlineClientState.
	var roster_text := _character_options.get_item_text(selected_index)
	var components := roster_text.split(" · ", false)
	var display_name := components[0] if not components.is_empty() else "Guerrero"
	var kingdom := 1
	if components.size() >= 3:
		var raw_kingdom := components[2].trim_prefix("Reino ")
		if raw_kingdom.is_valid_int():
			kingdom = raw_kingdom.to_int()
	selected_character = {
		"character_id": selected_id,
		"display_name": display_name,
		"kingdom": kingdom,
	}
	_update_character_header(
		int(selected_character.kingdom), str(selected_character.display_name)
	)
	if _select_button != null:
		_select_button.disabled = selected_id <= 0


func _update_character_header(kingdom: int, display_name: String) -> void:
	if _character_display_name != null:
		_character_display_name.text = display_name
	if _character_empire_name != null:
		_character_empire_name.text = _empire_name(kingdom)
	if _character_flag != null:
		_character_flag.texture = _texture({
			1: "empire_flag_a",
			2: "empire_flag_b",
			3: "empire_flag_c",
		}.get(kingdom, "empire_flag_a"))


func _cycle_character(direction: int) -> void:
	if _character_options == null or _character_options.item_count < 2:
		return
	var next_index := posmod(
		_character_options.selected + direction,
		_character_options.item_count,
	)
	_character_options.select(next_index)
	_update_selected_character_details()


func _empire_name(kingdom: int) -> String:
	return str({1: "Shinsoo", 2: "Chunjo", 3: "Jinno"}.get(kingdom, "Shinsoo"))


func _render_world(state: RefCounted) -> void:
	_hp_label.text = "HP %d / %d · Nivel %d" % [state.hp, state.max_hp, state.level]
	_map_label.text = "Mapa %d · Reino %d · (%d, %d) · tick %d" % [
		state.active_map_id, state.empire_id, state.position_x, state.position_y,
		state.last_gameplay_server_tick,
	]
	_gold_label.text = "Yang: %d" % state.gold
	if _hp_gauge != null:
		_hp_gauge.max_value = maxf(1.0, float(state.max_hp))
		_hp_gauge.value = clampf(float(state.hp), 0.0, float(_hp_gauge.max_value))
	if _sp_gauge != null:
		_sp_gauge.max_value = maxf(1.0, float(state.max_sp))
		_sp_gauge.value = clampf(float(state.sp), 0.0, float(_sp_gauge.max_value))
	if _st_gauge != null:
		# El port no modela stamina todavía; el medidor se muestra lleno.
		_st_gauge.max_value = 1.0
		_st_gauge.value = 1.0
	# Puntos de EXP de la taskbar (4 segmentos de 25%), según el progreso al
	# siguiente nivel: experience / experience_for_next_level.
	if not _exp_points.is_empty():
		var exp_needed := maxi(1, int(state.experience_for_next_level))
		var exp_fraction := clampf(float(state.experience) / float(exp_needed), 0.0, 1.0)
		for point_index in range(_exp_points.size()):
			var lit := exp_fraction > float(point_index) / float(_exp_points.size())
			_exp_points[point_index].modulate = (
				Color(1.0, 1.0, 1.0, 1.0) if lit else Color(1.0, 1.0, 1.0, 0.25)
			)
	if _minimap_radar != null:
		_minimap_radar.call("render", state)
	if state.is_dead:
		_death_label.text = "HAS MUERTO · respawn autoritativo en ~%d ticks" % maxi(
			0, state.respawn_at_tick - state.last_gameplay_server_tick
		)
		_death_label.modulate = Color(1.0, 0.3, 0.25)
	else:
		_death_label.text = "Vivo · ataque disponible desde tick %d" % state.next_attack_tick
		_death_label.modulate = Color(0.55, 1.0, 0.55)
	_render_selection(state)
	_feedback_label.text = _feedback_text(state.last_action_feedback)

	var chat_lines: PackedStringArray = []
	for entry: Dictionary in state.chat_entries:
		chat_lines.append("%s: %s" % [entry.sender, entry.message])
	_chat_log.text = "\n".join(chat_lines)

	_clear_container(_inventory_rows)
	var occupied := 0
	for slot in range(state.inventory.size()):
		var item_variant: Variant = state.inventory[slot]
		if item_variant == null:
			continue
		occupied += 1
		var item: Dictionary = item_variant
		var row := HBoxContainer.new()
		var label := Label.new()
		label.text = "[%02d] %s (vnum %d) x%d" % [
			slot, str(item.name), int(item.vnum), int(item.count),
		]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		if bool(item.get("usable", false)):
			var use_button := Button.new()
			use_button.text = "Usar"
			use_button.disabled = state.is_dead
			use_button.pressed.connect(_emit_use_item.bind(slot))
			row.add_child(use_button)
		if bool(item.get("equippable", false)):
			var equip_button := Button.new()
			equip_button.text = "Equipar"
			equip_button.disabled = state.is_dead
			equip_button.pressed.connect(_emit_equip_item.bind(slot))
			row.add_child(equip_button)
		_inventory_rows.add_child(row)
	if occupied == 0:
		var empty_label := Label.new()
		empty_label.text = "Inventario vacío (0/16)"
		_inventory_rows.add_child(empty_label)

	_clear_container(_equipment_rows)
	for equipment_slot: String in GameplayCatalog.EQUIPMENT_SLOTS:
		var equipped: Variant = state.equipment.get(equipment_slot, null)
		var row := HBoxContainer.new()
		var label := Label.new()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text = "%s: %s" % [
			equipment_slot.capitalize(),
			"—" if equipped == null else str(equipped.name),
		]
		row.add_child(label)
		if equipped != null:
			var unequip_button := Button.new()
			unequip_button.text = "Desequipar"
			unequip_button.disabled = state.is_dead
			unequip_button.pressed.connect(
				_emit_unequip_item.bind(equipment_slot)
			)
			row.add_child(unequip_button)
		_equipment_rows.add_child(row)

	var selected: Dictionary = state.selected_entity
	var shop_selected := (
		str(selected.get("kind", "")) == "npc"
		and int(selected.get("vnum", 0)) == GameplayCatalog.NPC_GENERAL_STORE
	)
	_selected_npc_entity_id = (
		int(selected.get("entity_id", 0))
		if str(selected.get("kind", "")) == "npc"
		else 0
	)
	_shop_label.text = (
		"Tienda General seleccionada. El servidor valida distancia, precio y stock Alpha."
		if shop_selected
		else "Haz clic en la Tienda General. Precios de catálogo: poción 32, espada 100."
	) + "\n" + _nearest_entity_guide(
		state.visible_npcs, GameplayCatalog.NPC_GENERAL_STORE, state, "Tienda"
	)
	_buy_potion_button.disabled = not shop_selected or state.is_dead
	_buy_sword_button.disabled = not shop_selected or state.is_dead
	# Ventanas modulares: se refrescan siempre con el estado actual; la tienda
	# se abre al seleccionar su NPC y se cierra al perder la selección, como en
	# el cliente real.
	if _inventory_modal != null:
		_inventory_modal.render(state)
	if _character_modal != null:
		_character_modal.render(state)
	if _system_modal != null:
		_system_modal.render(state)
	if _shop_modal != null:
		_shop_modal.render(state)
		if shop_selected and not _shop_modal.visible:
			_shop_modal.show_window()
		elif not shop_selected and _shop_modal.visible:
			_shop_modal.hide_window()

	var quest_stage := int(state.quest_flags.get("main_quest_lv1.stage", 0))
	var wild_dogs := int(state.quest_flags.get("main_quest_lv1.wild_dogs", 0))
	var completed := bool(state.quest_flags.get("main_quest_lv1.completed", false))
	_quest_label.text = (
		"Stage %d · Perros %d/%d · %s. Busca el marcador 'Guardián de la Ciudad'."
		% [
			quest_stage,
			wild_dogs,
			GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS,
			"completada" if completed else "en curso/no iniciada",
		]
	) + "\n" + _nearest_entity_guide(
		state.visible_npcs, GameplayCatalog.NPC_CITY_GUARD, state, "Guardián"
	) + "\n" + _nearest_entity_guide(
		state.visible_mobs, GameplayCatalog.MOB_WILD_DOG, state, "Perro vivo", true
	)
	var guard_selected := (
		str(selected.get("kind", "")) == "npc"
		and int(selected.get("vnum", 0)) == GameplayCatalog.NPC_CITY_GUARD
	)
	_quest_button.disabled = not guard_selected or state.is_dead

	_travel_destination_map_id = _paired_city(state.active_map_id)
	var town := CityMapRules.default_spawn(state.active_map_id)
	var town_distance := Vector2(
		float(state.position_x - town.x), float(state.position_y - town.y)
	).length() / 100.0
	_travel_label.text = (
		"Debes estar cerca de Town: (%d, %d), ahora a %.1f m. La proximidad la decide el servidor."
		% [town.x, town.y, town_distance]
	)
	_travel_button.text = "Solicitar viaje a mapa %d" % _travel_destination_map_id
	_travel_button.disabled = _travel_destination_map_id == 0 or state.is_dead
	_attack_button.disabled = state.is_dead or str(selected.get("kind", "")) != "mob"
	_pickup_button.disabled = state.is_dead or str(selected.get("kind", "")) != "drop"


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


func _feedback_text(feedback: Dictionary) -> String:
	if feedback.is_empty():
		return "Acción: —"
	return "Acción %s · %s · seq %d · tick %d" % [
		str(feedback.get("command", "")),
		str(feedback.get("code", "")),
		int(feedback.get("sequence", 0)),
		int(feedback.get("tick", -1)),
	]


func _nearest_entity_guide(
	records: Array,
	vnum: int,
	state: RefCounted,
	label: String,
	require_alive := false
) -> String:
	var nearest: Dictionary = {}
	var nearest_distance_squared: float = INF
	for record_variant: Variant in records:
		var record: Dictionary = record_variant
		if int(record.get("vnum", 0)) != vnum:
			continue
		if require_alive and not bool(record.get("alive", false)):
			continue
		var dx: int = int(record.get("position_x", 0)) - int(state.position_x)
		var dy: int = int(record.get("position_y", 0)) - int(state.position_y)
		var distance_squared: float = float(dx * dx + dy * dy)
		if distance_squared < nearest_distance_squared:
			nearest_distance_squared = distance_squared
			nearest = record
	if nearest.is_empty():
		return "%s: no visible en este snapshot." % label
	var dx: int = int(nearest.position_x) - int(state.position_x)
	var dy: int = int(nearest.position_y) - int(state.position_y)
	var proximity := "más cercana" if label == "Tienda" else "más cercano"
	return "%s %s: %.1f m · Δsource (%+d, %+d) · (%d, %d)" % [
		label,
		proximity,
		sqrt(nearest_distance_squared) / 100.0,
		dx,
		dy,
		int(nearest.position_x),
		int(nearest.position_y),
	]


func _on_login_pressed() -> void:
	login_requested.emit(_username.text.strip_edges(), _password.text)


func _on_create_pressed() -> void:
	var display_name := _character_name.text.strip_edges()
	if _create_pending:
		return
	if _last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT:
		_set_character_create_feedback(
			"No se puede crear: la cuenta ya tiene 4 personajes.",
			true,
		)
		_update_character_create_form()
		return
	if not SessionProtocolV1.is_valid_display_name(display_name):
		_set_character_create_feedback(
			"Nombre inválido: usa 2–12 caracteres ASCII, "
			+ "solo letras, números o _.",
			true,
		)
		_update_character_create_form()
		return
	if _kingdom_options.selected < 0:
		_set_character_create_feedback("Selecciona un reino antes de crear.", true)
		_update_character_create_form()
		return
	_create_feedback_override = ""
	_create_pending = true
	_update_character_create_form()
	create_warrior_requested.emit(
		display_name,
		_kingdom_options.get_item_id(_kingdom_options.selected),
	)


func _on_character_name_changed(_new_text: String) -> void:
	if not _create_pending:
		_create_feedback_override = ""
	_update_character_create_form()


func _on_kingdom_selected(_index: int) -> void:
	if not _create_pending:
		_create_feedback_override = ""
	if _kingdom_options.selected >= 0:
		_update_character_header(
			_kingdom_options.get_item_id(_kingdom_options.selected),
			"Nuevo personaje",
		)
	_update_character_create_form()


func _on_open_create_pressed() -> void:
	if _last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT:
		_set_character_create_feedback(
			"No se puede crear: la cuenta ya tiene 4 personajes.",
			true,
		)
		return
	_character_screen_mode = CharacterScreenMode.CREATE
	_create_feedback_override = ""
	_update_character_mode_visibility()
	_update_character_create_form()
	_character_name.grab_focus()


func _on_cancel_create_pressed() -> void:
	if _create_pending:
		return
	if _last_character_count > 0:
		_character_screen_mode = CharacterScreenMode.SELECT
		_update_character_mode_visibility()
	else:
		_set_character_create_feedback(
			"La cuenta no tiene personajes; crea un Guerrero para continuar.",
			true,
		)
		_update_character_create_form()


func _on_select_pressed() -> void:
	if _character_options.selected < 0 or _character_options.item_count == 0:
		return
	if _character_options.is_item_disabled(_character_options.selected):
		return
	select_character_requested.emit(
		int(_character_options.get_item_metadata(_character_options.selected))
	)


func _on_chat_pressed() -> void:
	var message := _chat_input.text.strip_edges()
	if message.is_empty():
		return
	chat_requested.emit(message)
	_chat_input.clear()


func _on_quest_pressed() -> void:
	if _selected_npc_entity_id != 0:
		quest_accept_requested.emit(_selected_npc_entity_id)


func _on_travel_pressed() -> void:
	if _travel_destination_map_id != 0:
		travel_requested.emit(_travel_destination_map_id)


func _emit_shop_buy(item_vnum: int) -> void:
	if _selected_npc_entity_id != 0:
		shop_buy_requested.emit(_selected_npc_entity_id, item_vnum, 1)


func _emit_use_item(slot: int) -> void:
	use_item_requested.emit(slot)


func _emit_equip_item(slot: int) -> void:
	equip_item_requested.emit(slot)


func _emit_unequip_item(equipment_slot: String) -> void:
	unequip_item_requested.emit(equipment_slot)


func _panel_at(parent: Control, position: Vector2, minimum_size: Vector2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.position = position
	panel.custom_minimum_size = minimum_size
	parent.add_child(panel)
	return panel


func _add_title(container: Container, text: String) -> void:
	var title := Label.new()
	title.text = text
	title.add_theme_font_size_override("font_size", 17)
	container.add_child(title)


func _clear_container(container: Container) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()


func _paired_city(map_id: int) -> int:
	return int({1: 3, 3: 1, 21: 23, 23: 21, 41: 43, 43: 41}.get(map_id, 0))
