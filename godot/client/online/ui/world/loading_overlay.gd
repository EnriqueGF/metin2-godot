class_name LegacyLoadingOverlay
extends Control

## Overlay de carga canónico (introloading.py): GageBoard con marco animado de 24
## frames y el medidor empty/full que se llena hacia el 90% mientras dura la carga
## síncrona y se completa al ocultarse. Extraído 1:1 de `online_hud.gd`.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")

var _kit: LegacyUiKit
var _frame_rect: TextureRect
var _gauge_full: Control
var _frames: Array[Texture2D] = []
var _gauge_full_width := 0.0
var _frame_index := 0
var _frame_timer := 0.0
var _elapsed := 0.0


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "LoadingOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 90
	visible = false
	_build()


func _build() -> void:
	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.03, 0.03, 0.06, 1.0)
	add_child(backdrop)

	# Gauge canónico de introloading.py: GageBoard en (SCREEN_W/2-200,
	# SCREEN_H*500/600) = (440,600) a 1280×720, con el marco animado de 24
	# frames (loading_frame_00..23) y el gauge empty/full en (70,25).
	_frames.clear()
	for frame_index in range(24):
		var frame := _kit.texture("loading_frame_%02d" % frame_index)
		if frame != null:
			_frames.append(frame)

	var gage_board := Control.new()
	gage_board.name = "GageBoard"
	gage_board.position = Vector2(440.0, 600.0)
	gage_board.size = Vector2(400.0, 80.0)
	gage_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(gage_board)

	if not _frames.is_empty():
		_frame_rect = TextureRect.new()
		_frame_rect.name = "BackGage"
		_frame_rect.texture = _frames[0]
		_frame_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gage_board.add_child(_frame_rect)

	var gauge_empty := _kit.texture("loading_gauge_empty")
	if gauge_empty != null:
		var empty_rect := TextureRect.new()
		empty_rect.name = "EmptyGauge"
		empty_rect.texture = gauge_empty
		empty_rect.position = Vector2(70.0, 25.0)
		empty_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gage_board.add_child(empty_rect)
		_gauge_full_width = gauge_empty.get_size().x

	var gauge_full := _kit.texture("loading_gauge_full")
	if gauge_full != null:
		# La barra llena se recorta al porcentaje via clip_contents del contenedor.
		_gauge_full = Control.new()
		_gauge_full.name = "FullGaugeClip"
		_gauge_full.position = Vector2(70.0, 25.0)
		_gauge_full.size = Vector2(0.0, gauge_full.get_size().y)
		_gauge_full.clip_contents = true
		_gauge_full.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gage_board.add_child(_gauge_full)
		var full_rect := TextureRect.new()
		full_rect.texture = gauge_full
		full_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_gauge_full.add_child(full_rect)
		if _gauge_full_width <= 0.0:
			_gauge_full_width = gauge_full.get_size().x


func _process(delta: float) -> void:
	if not visible:
		return
	# El gauge llena hacia el 90% mientras dura la carga (síncrona) y se completa
	# al ocultarse; el marco de 24 frames anima en bucle como en introloading.py.
	_elapsed += delta
	var percent := 0.9 * (1.0 - exp(-_elapsed * 1.5))
	if _gauge_full != null:
		_gauge_full.size.x = _gauge_full_width * percent
	if not _frames.is_empty() and _frame_rect != null:
		_frame_timer += delta
		if _frame_timer >= 0.05:
			_frame_timer = 0.0
			_frame_index = (_frame_index + 1) % _frames.size()
			_frame_rect.texture = _frames[_frame_index]


func show_loading() -> void:
	_elapsed = 0.0
	_frame_index = 0
	_frame_timer = 0.0
	if _gauge_full != null:
		_gauge_full.size.x = 0.0
	visible = true


func hide_loading() -> void:
	if _gauge_full != null:
		_gauge_full.size.x = _gauge_full_width
	visible = false
