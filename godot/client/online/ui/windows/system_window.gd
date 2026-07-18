class_name SystemWindow
extends LegacyWindow

## Ventana de SISTEMA / OPCIONES (menú estilo ESC de Metin2). Reúne las acciones
## de meta-juego que no son de combate: viajar a la ciudad emparejada, ajustar el
## volumen de música y efectos, consultar los controles reales y volver a la
## selección de personaje.
##
## Como toda ventana concreta, extiende LegacyWindow, construye su UI dentro de
## `content_root` y solo EMITE señales: nunca toca el AudioManager, el transporte
## ni la lógica del HUD. El HUD reconecta cada señal a su destino:
##   - travel(destination_map_id)  -> HUD.travel_requested / transporte de viaje
##   - set_music_volume(percent)   -> volumen del reproductor BGM del AudioManager
##   - set_sfx_volume(percent)     -> volumen de los reproductores de efectos
##   - return_to_select()          -> el HUD decide (volver a selección de personaje)

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Acciones del usuario. Firmas fijas: el HUD las conecta por nombre.
signal travel(destination_map_id: int)
signal set_music_volume(percent: int)
signal set_sfx_volume(percent: int)
signal return_to_select

# Nombres de ciudad en español por id de mapa. El par siempre es
# [Ciudad Nivel 1, Ciudad Nivel 2] dentro del mismo reino
# (ver GameplayCatalog.MAP_PAIR_BY_EMPIRE).
const CITY_DISPLAY_NAMES := {
	1: "Ciudad Shinsoo (Nivel 1)",
	3: "Ciudad Shinsoo (Nivel 2)",
	21: "Ciudad Chunjo (Nivel 1)",
	23: "Ciudad Chunjo (Nivel 2)",
	41: "Ciudad Jinno (Nivel 1)",
	43: "Ciudad Jinno (Nivel 2)",
}

# Texto de ayuda transcrito de los controles reales del cliente:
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

var _travel_label: Label
var _travel_button: Button
var _travel_destination_map_id := 0
var _music_slider: HSlider
var _sfx_slider: HSlider
var _help_label: Label
var _exit_button: Button


func _init() -> void:
	super("SISTEMA", Vector2(320.0, 400.0))
	_build_travel_section()
	_build_audio_section()
	_build_help_section()
	_build_exit_section()
	# Estado inicial fail-closed: sin estado renderizado aún no hay destino.
	_apply_travel_destination(0)


# --- Construcción de secciones -------------------------------------------------

func _build_travel_section() -> void:
	_add_section_header("VIAJE")
	_travel_label = Label.new()
	_travel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_travel_label.add_theme_font_size_override("font_size", 12)
	content_root.add_child(_travel_label)

	_travel_button = Button.new()
	_travel_button.name = "TravelButton"
	_travel_button.pressed.connect(_on_travel_pressed)
	content_root.add_child(_travel_button)


func _build_audio_section() -> void:
	_add_section_header("AUDIO")
	_music_slider = _build_volume_row("Música", _on_music_volume_changed)
	_sfx_slider = _build_volume_row("Efectos", _on_sfx_volume_changed)


func _build_volume_row(caption: String, handler: Callable) -> HSlider:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	content_root.add_child(row)

	var label := Label.new()
	label.text = caption
	label.custom_minimum_size = Vector2(64.0, 0.0)
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Fijamos el valor inicial ANTES de conectar para no emitir en el arranque.
	slider.value = 100.0
	slider.value_changed.connect(handler)
	row.add_child(slider)
	return slider


func _build_help_section() -> void:
	_add_section_header("AYUDA / CONTROLES")
	_help_label = Label.new()
	_help_label.name = "HelpLabel"
	_help_label.text = HELP_TEXT
	_help_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_help_label.add_theme_font_size_override("font_size", 12)
	content_root.add_child(_help_label)


func _build_exit_section() -> void:
	_add_section_header("SALIR")
	_exit_button = Button.new()
	_exit_button.name = "ReturnToSelectButton"
	_exit_button.text = "Volver a selección de personaje"
	_exit_button.pressed.connect(_on_return_to_select_pressed)
	content_root.add_child(_exit_button)


func _add_section_header(title: String) -> void:
	# Separador entre secciones (salvo antes de la primera).
	if content_root.get_child_count() > 0:
		content_root.add_child(HSeparator.new())
	var header := Label.new()
	header.text = title
	header.add_theme_color_override("font_color", Color(0.94, 0.88, 0.66))
	content_root.add_child(header)


# --- Render --------------------------------------------------------------------

# Idempotente y fail-closed: recalcula el destino de viaje desde el estado. Sin
# estado válido, deja el viaje deshabilitado. No toca los sliders de audio (su
# valor lo posee la ventana, no el estado del servidor).
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		_apply_travel_destination(0)
		return
	_apply_travel_destination(_paired_city(client_state.active_map_id))


# Actualiza etiqueta, texto y disponibilidad del botón según el mapa destino.
# destination_map_id == 0 significa "sin par válido" -> botón deshabilitado.
func _apply_travel_destination(destination_map_id: int) -> void:
	_travel_destination_map_id = destination_map_id
	if destination_map_id == 0:
		_travel_label.text = "No hay ciudad de destino para el mapa actual."
		_travel_button.text = "Viajar (no disponible)"
		_travel_button.disabled = true
		return
	var city_name := str(CITY_DISPLAY_NAMES.get(destination_map_id, "Ciudad desconocida"))
	_travel_label.text = "Destino emparejado: %s · mapa %d." % [city_name, destination_map_id]
	_travel_button.text = "Viajar a %s" % city_name
	_travel_button.disabled = false


# Calcula la ciudad emparejada del mismo reino a partir de
# GameplayCatalog.MAP_PAIR_BY_EMPIRE: busca el par que contiene el mapa actual y
# devuelve el otro id. Devuelve 0 si el mapa no pertenece a ningún par.
func _paired_city(map_id: int) -> int:
	for pair: Array in GameplayCatalog.MAP_PAIR_BY_EMPIRE.values():
		if map_id in pair:
			for candidate: int in pair:
				if candidate != map_id:
					return candidate
	return 0


# --- Manejadores de señales ----------------------------------------------------

func _on_travel_pressed() -> void:
	# Fail-closed: nunca emitimos un destino inválido.
	if _travel_destination_map_id == 0:
		return
	travel.emit(_travel_destination_map_id)


func _on_music_volume_changed(value: float) -> void:
	set_music_volume.emit(int(roundf(value)))


func _on_sfx_volume_changed(value: float) -> void:
	set_sfx_volume.emit(int(roundf(value)))


func _on_return_to_select_pressed() -> void:
	return_to_select.emit()
