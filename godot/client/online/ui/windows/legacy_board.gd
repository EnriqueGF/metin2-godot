class_name LegacyBoard
extends Control

## Recreación del marco de ventana del cliente original (root/ui.py: Window +
## Board). El Board se compone como un 9-slice a partir de las piezas canónicas
## board_base / board_corner_* / board_line_* (recortadas de ui/pattern/board_*),
## no de un StyleBox inventado. La ventana es arrastrable ("movable","float") y
## opcionalmente lleva barra de título con botón de cierre (close_button_*).
##
## Las ventanas concretas (inventario, personaje…) extienden esta clase, llaman
## super(textures, Vector2(w, h), title) en su _init y colocan sus widgets dentro
## de `content` usando las coordenadas EXACTAS del uiscript original.

signal closed

const TITLE_BAR_HEIGHT := 20.0

var content: Control
var textures: Dictionary = {}

var _title_label: Label
var _dragging := false
var _drag_offset := Vector2.ZERO


func _init(ui_textures: Dictionary, board_size: Vector2, title := "") -> void:
	textures = ui_textures
	custom_minimum_size = board_size
	size = board_size
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP

	_build_board(board_size)
	if not title.is_empty():
		_build_title_bar(board_size, title)

	content = Control.new()
	content.name = "Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(content)


# 9-slice canónico: base tileada al fondo, líneas tileadas en los bordes entre
# esquinas, y las 4 esquinas a su tamaño nativo.
func _build_board(board_size: Vector2) -> void:
	var base := _texture("board_base")
	if base != null:
		var fill := TextureRect.new()
		fill.name = "BoardBase"
		fill.texture = base
		fill.stretch_mode = TextureRect.STRETCH_TILE
		fill.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(fill)

	var corner_lt := _texture("board_corner_lefttop")
	var corner_rt := _texture("board_corner_righttop")
	var corner_lb := _texture("board_corner_leftbottom")
	var corner_rb := _texture("board_corner_rightbottom")
	var line_top := _texture("board_line_top")
	var line_bottom := _texture("board_line_bottom")
	var line_left := _texture("board_line_left")
	var line_right := _texture("board_line_right")

	var corner_size := Vector2(16.0, 16.0)
	if corner_lt != null:
		corner_size = corner_lt.get_size()

	# Líneas de borde (tileadas) entre las esquinas.
	if line_top != null:
		_add_edge(line_top, Vector2(corner_size.x, 0.0),
			Vector2(board_size.x - corner_size.x * 2.0, line_top.get_size().y))
	if line_bottom != null:
		_add_edge(line_bottom, Vector2(corner_size.x, board_size.y - line_bottom.get_size().y),
			Vector2(board_size.x - corner_size.x * 2.0, line_bottom.get_size().y))
	if line_left != null:
		_add_edge(line_left, Vector2(0.0, corner_size.y),
			Vector2(line_left.get_size().x, board_size.y - corner_size.y * 2.0))
	if line_right != null:
		_add_edge(line_right, Vector2(board_size.x - line_right.get_size().x, corner_size.y),
			Vector2(line_right.get_size().x, board_size.y - corner_size.y * 2.0))

	# Esquinas a tamaño nativo.
	_add_corner(corner_lt, Vector2.ZERO)
	_add_corner(corner_rt, Vector2(board_size.x - corner_size.x, 0.0))
	_add_corner(corner_lb, Vector2(0.0, board_size.y - corner_size.y))
	_add_corner(corner_rb, board_size - corner_size)


func _add_edge(texture: Texture2D, at: Vector2, rect_size: Vector2) -> void:
	var edge := TextureRect.new()
	edge.texture = texture
	edge.stretch_mode = TextureRect.STRETCH_TILE
	edge.position = at
	edge.size = rect_size
	edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(edge)


func _add_corner(texture: Texture2D, at: Vector2) -> void:
	if texture == null:
		return
	var corner := TextureRect.new()
	corner.texture = texture
	corner.position = at
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(corner)


func _build_title_bar(board_size: Vector2, title: String) -> void:
	var bar := Control.new()
	bar.name = "TitleBar"
	bar.position = Vector2(8.0, 7.0)
	bar.size = Vector2(board_size.x - 16.0, TITLE_BAR_HEIGHT)
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.gui_input.connect(_on_title_input)
	add_child(bar)

	_title_label = Label.new()
	_title_label.text = title
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.add_theme_color_override("font_color", Color(0.94, 0.86, 0.55))
	bar.add_child(_title_label)

	var close := _texture_button("close_button")
	if close != null:
		close.position = Vector2(board_size.x - 20.0, 6.0)
		close.pressed.connect(hide_window)
		add_child(close)


func set_board_title(new_title: String) -> void:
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


# Las ventanas concretas sobreescriben render() para volcar el estado.
func render(_state: RefCounted) -> void:
	pass


func _texture(asset_id: String) -> Texture2D:
	return textures.get(asset_id) as Texture2D


# Crea un botón con las tres variantes _01/_02/_03 (normal/over/down) si están.
func _texture_button(base_id: String) -> TextureButton:
	var normal := _texture("%s_01" % base_id)
	if normal == null:
		return null
	var button := TextureButton.new()
	button.texture_normal = normal
	var hover := _texture("%s_02" % base_id)
	if hover != null:
		button.texture_hover = hover
	var pressed := _texture("%s_03" % base_id)
	if pressed != null:
		button.texture_pressed = pressed
	return button


func _on_title_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging:
			move_to_front()
			_drag_offset = get_global_mouse_position() - global_position
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var target := get_global_mouse_position() - _drag_offset
		var viewport := Vector2(get_viewport_rect().size)
		target.x = clampf(target.x, 0.0, maxf(0.0, viewport.x - size.x))
		target.y = clampf(target.y, 0.0, maxf(0.0, viewport.y - size.y))
		global_position = target
		accept_event()
