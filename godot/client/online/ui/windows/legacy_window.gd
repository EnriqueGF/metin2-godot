class_name LegacyWindow
extends PanelContainer

## Ventana arrastrable y cerrable reutilizable del HUD de mundo. Es la base del
## sistema modular de ventanas (inventario, personaje, skills, tienda, opciones):
## cada ventana concreta extiende esta clase y rellena `content_root`, expone un
## `render(state)` y emite señales de acción. Así cada ventana vive en su propio
## fichero y se puede desarrollar de forma independiente (sin tocar el HUD).
##
## Contrato para las ventanas concretas:
##   - extends LegacyWindow
##   - en _init(): super("Título", Vector2(ancho, alto)) y construir su UI dentro
##     de content_root.
##   - func render(state) -> void: actualizar la vista desde el estado del cliente.
##   - declarar señales para las acciones del usuario (p.ej. use_item(slot)).
## El HUD instancia la ventana, la conecta a un botón de la taskbar y le pasa el
## estado en cada render; la ventana nunca depende del HUD.

signal closed

const TITLE_BAR_HEIGHT := 26.0

var content_root: VBoxContainer

var _title_label: Label
var _dragging := false
var _drag_offset := Vector2.ZERO


func _init(window_title: String = "", window_size := Vector2(320.0, 240.0)) -> void:
	custom_minimum_size = window_size
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", _panel_style())

	var column := VBoxContainer.new()
	column.name = "WindowColumn"
	column.add_theme_constant_override("separation", 0)
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(column)

	column.add_child(_build_title_bar(window_title))

	var body := MarginContainer.new()
	body.name = "WindowBody"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("margin_left", 10)
	body.add_theme_constant_override("margin_right", 10)
	body.add_theme_constant_override("margin_top", 8)
	body.add_theme_constant_override("margin_bottom", 10)
	column.add_child(body)

	content_root = VBoxContainer.new()
	content_root.name = "Content"
	content_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_root.add_theme_constant_override("separation", 6)
	body.add_child(content_root)


func _build_title_bar(window_title: String) -> Control:
	var bar := Panel.new()
	bar.name = "TitleBar"
	bar.custom_minimum_size = Vector2(0.0, TITLE_BAR_HEIGHT)
	bar.add_theme_stylebox_override("panel", _title_style())
	bar.gui_input.connect(_on_title_bar_input)

	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 8.0
	row.offset_right = -4.0
	row.add_theme_constant_override("separation", 4)
	bar.add_child(row)

	_title_label = Label.new()
	_title_label.text = window_title
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.add_theme_color_override("font_color", Color(0.94, 0.88, 0.66))
	row.add_child(_title_label)

	var close_button := Button.new()
	close_button.name = "CloseButton"
	close_button.text = "X"
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.custom_minimum_size = Vector2(22.0, 20.0)
	close_button.pressed.connect(hide_window)
	row.add_child(close_button)
	return bar


func set_window_title(new_title: String) -> void:
	if _title_label != null:
		_title_label.text = new_title


func show_window() -> void:
	visible = true
	move_to_front()


func hide_window() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func toggle_window() -> void:
	if visible:
		hide_window()
	else:
		show_window()


# Las ventanas concretas sobreescriben render() para actualizar su vista.
func render(_state: RefCounted) -> void:
	pass


func _on_title_bar_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging:
			move_to_front()
			_drag_offset = get_global_mouse_position() - global_position
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var target := get_global_mouse_position() - _drag_offset
		global_position = _clamp_to_viewport(target)
		accept_event()


func _clamp_to_viewport(target: Vector2) -> Vector2:
	var viewport_size := Vector2(get_viewport_rect().size)
	var max_x := maxf(0.0, viewport_size.x - size.x)
	var max_y := maxf(0.0, viewport_size.y - size.y)
	return Vector2(clampf(target.x, 0.0, max_x), clampf(target.y, 0.0, max_y))


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.11, 0.96)
	style.border_color = Color(0.35, 0.30, 0.18)
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	style.content_margin_left = 0.0
	style.content_margin_right = 0.0
	style.content_margin_top = 0.0
	style.content_margin_bottom = 0.0
	return style


func _title_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.16, 0.13, 0.08, 1.0)
	style.border_color = Color(0.35, 0.30, 0.18)
	style.border_width_bottom = 2
	style.corner_radius_top_left = 3
	style.corner_radius_top_right = 3
	return style
