class_name SystemWindow
extends LegacyBoard

## Ventana de SISTEMA (menú estilo ESC) recompuesta desde el cliente original
## (uiscript/uiscript/systemdialog.py + root/uisystem.py) y su diálogo de opciones
## (uiscript/uiscript/systemoptiondialog.py + root/uisystemoption.py). Extiende
## LegacyBoard y construye TODO en `content` con las coordenadas y assets canónicos.
##
## Estructura (systemdialog.py: board 200x258, botones XLarge_Button de 180x25 en
## x=10 con sus y canónicos). Como en el original cada botón abre un subdiálogo, el
## puerto usa tres "páginas" mutuamente excluyentes dentro del mismo board:
##   - MENÚ (por defecto): columna de botones XLarge_Button.
##       · y=17  help_button          (SYSTEM_HELP)        -> página AYUDA
##       · y=57  system_option_button (SYSTEMOPTION_TITLE) -> página OPCIONES (audio)
##       · y=87  [slot game_option]   reutilizado          -> "Reiniciar en el pueblo" (travel)
##       · y=117 change_button        (SYSTEM_CHANGE)      -> return_to_select (net.ExitGame)
##       · y=177 exit_button          (SYSTEM_EXIT)        -> placeholder honesto (el puerto
##                                                            no cierra la app desde el HUD)
##       · y=217 cancel_button        (CANCEL)             -> cerrar (self.Close)
##   - OPCIONES: filas de audio de systemoptiondialog.py (sound_volume_controller en
##       (110,50), music_volume_controller en (110,75)); emiten set_sfx/music_volume.
##   - AYUDA: los controles reales del puerto.
##
## Notas de procedencia:
##   - El slot canónico game_option_button (y=87) se reutiliza para la acción de
##     puerto "Reiniciar en el pueblo" -> travel(ciudad par); el puerto no modela
##     opciones de juego (uiGameOption) ni logout de red, así que ese slot canónico
##     acoge la única acción de reubicación que el puerto sí tiene.
##   - systemdialog.py es un "thinboard" sin titlebar (style "float"); el manifest
##     no expone assets de thinboard ni de sliderbar, así que se usa el board 9-slice
##     de LegacyBoard y un HSlider de Godot (sustituciones anotadas).
##
## No hace red: sólo EMITE señales que el HUD reconecta:
##   travel(destination_map_id)  set_music_volume(percent)  set_sfx_volume(percent)
##   return_to_select

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Tamaño canónico (coords de uiscript/uiscript/systemdialog.py: width=200, height=258).
const BOARD_SIZE := Vector2(200.0, 258.0)

# Botones XLarge_Button (180x25) en x=10, y canónicos de systemdialog.py.
const BUTTON_X := 10.0
const BUTTON_SIZE := Vector2(180.0, 25.0)

# Acciones del usuario. Firmas fijas: el HUD las conecta por nombre.
signal travel(destination_map_id: int)
signal set_music_volume(percent: int)
signal set_sfx_volume(percent: int)
signal return_to_select

# Nombres de ciudad por id de mapa. El par siempre es [Nivel 1, Nivel 2] dentro del
# mismo reino (GameplayCatalog.MAP_PAIR_BY_EMPIRE).
const CITY_DISPLAY_NAMES := {
	1: "Ciudad Shinsoo (Nivel 1)",
	3: "Ciudad Shinsoo (Nivel 2)",
	21: "Ciudad Chunjo (Nivel 1)",
	23: "Ciudad Chunjo (Nivel 2)",
	41: "Ciudad Jinno (Nivel 1)",
	43: "Ciudad Jinno (Nivel 2)",
}

# Ayuda transcrita de los controles reales del cliente:
#   - godot/client/controls/local_player_input.gd (WASD, clic izquierdo)
#   - godot/client/controls/third_person_camera.gd (arrastre derecho, rueda)
#   - godot/client/online/online_client_root.gd (Espacio para atacar)
const HELP_TEXT := """Controles del juego:

- Mover: teclas W, A, S y D.
- Clic izquierdo: seleccionar un objetivo o mover al suelo.
- Arrastrar el botón derecho del ratón: girar la cámara.
- Rueda del ratón: acercar o alejar la cámara (zoom).
- Espacio: atacar al objetivo seleccionado.
- Clic izquierdo sobre un objeto del suelo: recogerlo."""

const _FONT_COLOR := Color(0.95, 0.92, 0.80)
const _CAPTION_COLOR := Color(0.94, 0.88, 0.66)

# Páginas (una visible a la vez).
var _menu_page: Control
var _options_page: Control
var _help_page: Control

# Widgets refrescables / observados por el HUD y los tests.
var _travel_button: Button
var _travel_destination_map_id := 0
var _music_slider: HSlider
var _sfx_slider: HSlider
var _help_label: Label
var _return_button: Button
var _exit_button: Button


func _init(ui_textures: Dictionary) -> void:
	# systemdialog.py es un thinboard sin titlebar (style "float", no "movable"): sus
	# botones arrancan en y=17, así que NO añadimos barra de título (evita solaparla).
	super(ui_textures, BOARD_SIZE, "")

	_menu_page = _add_page("MenuPage")
	_options_page = _add_page("OptionsPage")
	_help_page = _add_page("HelpPage")

	_build_menu()
	_build_options_page()
	_build_help_page()

	_show_page(_menu_page)
	# Estado inicial fail-closed: sin estado renderizado aún no hay destino.
	_apply_travel_destination(0)


# --- Construcción de la vista (una sola vez) --------------------------------

func _add_page(page_name: String) -> Control:
	var page := Control.new()
	page.name = page_name
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(page)
	return page


# Columna de botones XLarge_Button en sus y canónicos de systemdialog.py.
func _build_menu() -> void:
	# help_button (SYSTEM_HELP) en y=17.
	var help_button := _make_menu_button("Ayuda", 17.0, _menu_page)
	help_button.name = "help_button"
	help_button.pressed.connect(func() -> void: _show_page(_help_page))

	# system_option_button (SYSTEMOPTION_TITLE) en y=57.
	var option_button := _make_menu_button("Opciones de audio", 57.0, _menu_page)
	option_button.name = "system_option_button"
	option_button.pressed.connect(func() -> void: _show_page(_options_page))

	# Slot canónico game_option_button (y=87) reutilizado: "Reiniciar en el pueblo".
	_travel_button = _make_menu_button("Reiniciar en el pueblo", 87.0, _menu_page)
	_travel_button.name = "travel_button"
	_travel_button.pressed.connect(_on_travel_pressed)

	# change_button (SYSTEM_CHANGE) en y=117: net.ExitGame -> selección de personaje.
	_return_button = _make_menu_button("Volver a selección", 117.0, _menu_page)
	_return_button.name = "change_button"
	_return_button.pressed.connect(_on_return_pressed)

	# exit_button (SYSTEM_EXIT) en y=177: placeholder honesto (el puerto no cierra la
	# aplicación desde el HUD), deshabilitado y con tooltip, como el patrón del repo.
	_exit_button = _make_menu_button("Salir del juego", 177.0, _menu_page)
	_exit_button.name = "exit_button"
	_exit_button.disabled = true
	_exit_button.tooltip_text = "No disponible en la Alpha."

	# cancel_button (CANCEL) en y=217: cierra la ventana (self.Close del uisystem).
	var cancel_button := _make_menu_button("Cancelar", 217.0, _menu_page)
	cancel_button.name = "cancel_button"
	cancel_button.pressed.connect(hide_window)


# Página OPCIONES: filas de audio de systemoptiondialog.py.
func _build_options_page() -> void:
	# sound_name (30,50) + sound_volume_controller (110,50) -> efectos.
	_add_caption("Sonido", Vector2(30.0, 50.0), _options_page)
	_sfx_slider = _add_volume_slider(Vector2(110.0, 50.0), _on_sfx_volume_changed)
	_sfx_slider.name = "sound_volume_controller"

	# music_name (30,75) + music_volume_controller (110,75) -> música.
	_add_caption("Música", Vector2(30.0, 75.0), _options_page)
	_music_slider = _add_volume_slider(Vector2(110.0, 75.0), _on_music_volume_changed)
	_music_slider.name = "music_volume_controller"

	# Volver al menú (el original cierra el subdiálogo con su titlebar).
	var back := _make_menu_button("Volver", 120.0, _options_page)
	back.name = "options_back_button"
	back.pressed.connect(func() -> void: _show_page(_menu_page))


# Página AYUDA: los controles reales + volver.
func _build_help_page() -> void:
	_help_label = Label.new()
	_help_label.name = "HelpLabel"
	_help_label.text = HELP_TEXT
	_help_label.position = Vector2(12.0, 10.0)
	_help_label.size = Vector2(BOARD_SIZE.x - 24.0, 190.0)
	_help_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_help_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help_label.add_theme_font_size_override("font_size", 11)
	_help_label.add_theme_color_override("font_color", _FONT_COLOR)
	_help_page.add_child(_help_label)

	var back := _make_menu_button("Volver", 217.0, _help_page)
	back.name = "help_back_button"
	back.pressed.connect(func() -> void: _show_page(_menu_page))


# Botón XLarge_Button (180x25) en (10,y) con imagen legacy y etiqueta centrada.
func _make_menu_button(text: String, y: float, parent: Control) -> Button:
	var button := Button.new()
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.position = Vector2(BUTTON_X, y)
	button.custom_minimum_size = BUTTON_SIZE
	button.size = BUTTON_SIZE

	var normal := _texture("button_xlarge_01")
	var over := _texture("button_xlarge_02")
	var down := _texture("button_xlarge_03")

	var bg := TextureRect.new()
	bg.name = "Bg"
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.texture = normal
	button.add_child(bg)

	var label := Label.new()
	label.name = "Content"
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", _FONT_COLOR)
	button.add_child(label)

	if over != null:
		button.mouse_entered.connect(func() -> void:
			if not button.disabled:
				bg.texture = over
		)
		button.mouse_exited.connect(func() -> void: bg.texture = normal)
	if down != null:
		button.button_down.connect(func() -> void: bg.texture = down)
		button.button_up.connect(func() -> void: bg.texture = normal)

	parent.add_child(button)
	return button


func _add_caption(text: String, pos: Vector2, parent: Control) -> void:
	var label := Label.new()
	label.text = text
	label.position = pos
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", _CAPTION_COLOR)
	parent.add_child(label)


# Sliderbar (0..100). El manifest no trae assets de sliderbar, así que usamos un
# HSlider de Godot (sustitución anotada). Fijamos el valor ANTES de conectar para no
# emitir en el arranque.
func _add_volume_slider(pos: Vector2, handler: Callable) -> HSlider:
	var slider := HSlider.new()
	slider.position = pos
	slider.size = Vector2(72.0, 18.0)
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.value = 100.0
	slider.value_changed.connect(handler)
	_options_page.add_child(slider)
	return slider


func _show_page(page: Control) -> void:
	_menu_page.visible = page == _menu_page
	_options_page.visible = page == _options_page
	_help_page.visible = page == _help_page


# --- Render -----------------------------------------------------------------

# Idempotente y fail-closed: recalcula el destino de viaje desde el estado. Sin
# estado válido, deja el viaje deshabilitado. No toca los sliders (su valor lo posee
# la ventana, no el estado del servidor).
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		_apply_travel_destination(0)
		return
	_apply_travel_destination(_paired_city(int(client_state.active_map_id)))


# Actualiza etiqueta y disponibilidad del botón de viaje según el mapa destino.
# destination_map_id == 0 -> "sin par válido" -> botón deshabilitado (fail-closed).
func _apply_travel_destination(destination_map_id: int) -> void:
	_travel_destination_map_id = destination_map_id
	var label := _travel_button.get_node("Content") as Label
	if destination_map_id == 0:
		label.text = "Reiniciar (no disponible)"
		_travel_button.disabled = true
		_travel_button.tooltip_text = "No hay ciudad de destino para el mapa actual."
		return
	var city_name := str(CITY_DISPLAY_NAMES.get(destination_map_id, "Ciudad desconocida"))
	label.text = "Reiniciar: %s" % city_name
	_travel_button.disabled = false
	_travel_button.tooltip_text = "Reiniciar en %s (mapa %d)." % [city_name, destination_map_id]


# Ciudad emparejada del mismo reino (GameplayCatalog.MAP_PAIR_BY_EMPIRE): busca el
# par que contiene el mapa actual y devuelve el otro id. 0 si no está en ningún par.
func _paired_city(map_id: int) -> int:
	for pair: Array in GameplayCatalog.MAP_PAIR_BY_EMPIRE.values():
		if map_id in pair:
			for candidate: int in pair:
				if candidate != map_id:
					return candidate
	return 0


# --- Handlers ----------------------------------------------------------------

func _on_travel_pressed() -> void:
	# Fail-closed: nunca emitimos un destino inválido.
	if _travel_destination_map_id == 0:
		return
	travel.emit(_travel_destination_map_id)


func _on_music_volume_changed(value: float) -> void:
	set_music_volume.emit(int(roundf(value)))


func _on_sfx_volume_changed(value: float) -> void:
	set_sfx_volume.emit(int(roundf(value)))


func _on_return_pressed() -> void:
	return_to_select.emit()
