class_name LegacyLoginScreen
extends Control

## Pantalla de login canónica (loginwindow.py + intrologin.py): fondo, barra de
## servidor, tablero con ID/Password, botones Conectar/Salir, el tablero de
## servidores y el teclado virtual anti-keylogger de 46 teclas barajadas por
## sesión. Extraído 1:1 de `online_hud.gd`.
##
## Expone `username`/`password` (los LineEdit) para que el HUD y las pruebas de
## flujo real sigan accediendo a ellos; emite `login_requested` al pulsar Conectar.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")

signal login_requested(username: String, password: String)

var username: LineEdit
var password: LineEdit

var _kit: LegacyUiKit
var _server_board: Control
var _vkey_focus_target: LineEdit
var _vkey_char_buttons: Array[TextureButton] = []
var _vkey_char_labels: Array[Label] = []
var _vkey_lowers := ""
var _vkey_uppers := ""
var _vkey_symbols := ""
var _vkey_mode := "lower"


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "LoginIntro"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	_kit.add_intro_background(self, "login_background")

	var server_bar := Panel.new()
	server_bar.name = "SelectedServer"
	server_bar.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	server_bar.offset_left = -104.0
	server_bar.offset_top = -445.0
	server_bar.offset_right = 104.0
	server_bar.offset_bottom = -415.0
	server_bar.add_theme_stylebox_override("panel", LegacyUiKit.thinboard_style())
	add_child(server_bar)
	var server_label := Label.new()
	server_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	server_label.offset_left = 15.0
	server_label.offset_right = -58.0
	server_label.text = "Alpha LAN · CH 1"
	server_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	server_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	server_label.modulate = Color(0.86, 0.86, 0.86)
	server_bar.add_child(server_label)
	var change_server := _kit.legacy_button("small", "Cambiar")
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
	board.texture = _kit.texture("login_board")
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(board)

	username = LineEdit.new()
	username.name = "ID_EditLine"
	username.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	username.offset_left = -27.0
	username.offset_top = -394.0
	username.offset_right = 93.0
	username.offset_bottom = -376.0
	username.max_length = 16
	username.text = "alpha_test"
	username.add_theme_color_override("font_color", Color.WHITE)
	username.text_submitted.connect(func(_value: String) -> void: password.grab_focus())
	LegacyUiKit.make_line_edit_transparent(username)
	add_child(username)

	password = LineEdit.new()
	password.name = "Password_EditLine"
	password.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	password.offset_left = -27.0
	password.offset_top = -367.0
	password.offset_right = 93.0
	password.offset_bottom = -349.0
	password.max_length = 16
	password.secret = true
	password.text = "alpha-pass-01"
	password.add_theme_color_override("font_color", Color.WHITE)
	password.text_submitted.connect(func(_value: String) -> void: _on_login_pressed())
	LegacyUiKit.make_line_edit_transparent(password)
	add_child(password)

	var login_button := _kit.legacy_button("large", "Conectar")
	login_button.name = "LoginButton"
	login_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	login_button.offset_left = -89.0
	login_button.offset_top = -345.0
	login_button.offset_right = -1.0
	login_button.offset_bottom = -324.0
	login_button.pressed.connect(_on_login_pressed)
	add_child(login_button)

	_vkey_focus_target = username
	username.focus_entered.connect(func() -> void: _vkey_focus_target = username)
	password.focus_entered.connect(func() -> void: _vkey_focus_target = password)
	_build_virtual_keyboard()

	var exit_button := _kit.legacy_button("large", "Salir")
	exit_button.name = "LoginExitButton"
	exit_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	exit_button.offset_left = 1.0
	exit_button.offset_top = -345.0
	exit_button.offset_right = 89.0
	exit_button.offset_bottom = -324.0
	exit_button.pressed.connect(func() -> void: get_tree().quit(0))
	add_child(exit_button)
	_build_server_board()


func _build_server_board() -> void:
	_server_board = Panel.new()
	_server_board.name = "ServerBoard"
	_server_board.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_server_board.offset_left = -187.5
	_server_board.offset_top = -472.0
	_server_board.offset_right = 187.5
	_server_board.offset_bottom = -72.0
	_server_board.add_theme_stylebox_override("panel", LegacyUiKit.thinboard_style())
	_server_board.visible = false
	_server_board.z_index = 20
	add_child(_server_board)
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
	var accept := _kit.legacy_button("large", "Aceptar")
	accept.name = "AcceptServerButton"
	accept.position = Vector2(267.0, 351.0)
	accept.pressed.connect(func() -> void: _server_board.visible = false)
	_server_board.add_child(accept)
	var close := _kit.legacy_button("large", "Salir")
	close.name = "CloseServerButton"
	close.position = Vector2(267.0, 373.0)
	close.pressed.connect(func() -> void: _server_board.visible = false)
	_server_board.add_child(close)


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
	keyboard.add_theme_stylebox_override("panel", LegacyUiKit.thinboard_style())
	add_child(keyboard)

	_vkey_char_buttons.clear()
	_vkey_char_labels.clear()
	var character_index := 0
	for key_variant: Variant in keys:
		var key: Dictionary = key_variant
		var image := str(key.get("image", "key_normal")).trim_prefix("key_")
		var button := TextureButton.new()
		button.name = str(key.get("name", "key"))
		button.position = Vector2(float(key.get("x", 0)), float(key.get("y", 0)))
		button.texture_normal = _kit.texture("vkey_%s_01" % image)
		button.texture_hover = _kit.texture("vkey_%s_02" % image)
		button.texture_pressed = _kit.texture("vkey_%s_03" % image)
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
	var target := _vkey_focus_target if _vkey_focus_target != null else username
	if target == null or target.text.length() >= target.max_length:
		return
	target.text += character
	target.caret_column = target.text.length()


func _on_vkey_backspace() -> void:
	var target := _vkey_focus_target if _vkey_focus_target != null else username
	if target == null or target.text.is_empty():
		return
	target.text = target.text.substr(0, target.text.length() - 1)
	target.caret_column = target.text.length()


func _on_login_pressed() -> void:
	login_requested.emit(username.text.strip_edges(), password.text)
