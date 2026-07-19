class_name LegacyWorldMinimap
extends Control

## Minimapa canónico (uiscript/minimap.py): ventana 136×137 anclada arriba a la
## derecha con radar, marco 9-slice, botones de zoom/atlas/cerrar y la etiqueta de
## mapa. Extraído 1:1 de `online_hud.gd`.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")

var _kit: LegacyUiKit
var _radar: Control
var _open_button: TextureButton
var _widgets: Array[Control] = []
var _map_label: Label


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "MiniMap"
	position = Vector2(1144.0, 0.0)
	size = Vector2(136.0, 137.0)
	_build()


func _build() -> void:
	_radar = LegacyMiniMapRadar.new()
	_radar.name = "Radar"
	_radar.position = Vector2(4.0, 5.0)
	add_child(_radar)

	var frame := TextureRect.new()
	frame.name = "Frame"
	frame.texture = _kit.texture("minimap_frame")
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(frame)

	var atlas_button := _kit.minimap_texture_button("atlas", Vector2(12.0, 12.0))
	atlas_button.tooltip_text = "Atlas (no disponible en Alpha)"
	atlas_button.disabled = true
	add_child(atlas_button)
	var scale_up := _kit.minimap_texture_button("scale_up", Vector2(101.0, 116.0))
	scale_up.tooltip_text = "Acercar minimapa"
	scale_up.pressed.connect(func() -> void: _radar.call("adjust_zoom", 1.5))
	add_child(scale_up)
	var scale_down := _kit.minimap_texture_button("scale_down", Vector2(115.0, 103.0))
	scale_down.tooltip_text = "Alejar minimapa"
	scale_down.pressed.connect(func() -> void: _radar.call("adjust_zoom", 1.0 / 1.5))
	add_child(scale_down)
	var close_button := _kit.minimap_texture_button("close", Vector2(111.0, 6.0))
	close_button.tooltip_text = "Ocultar minimapa"
	close_button.pressed.connect(_on_close_pressed)
	add_child(close_button)
	_widgets.assign([
		_radar, frame, atlas_button, scale_up, scale_down, close_button,
	])

	_open_button = TextureButton.new()
	_open_button.texture_normal = _kit.texture("minimap_open")
	_open_button.position = Vector2(104.0, 0.0)
	_open_button.tooltip_text = "Mostrar minimapa"
	_open_button.visible = false
	_open_button.pressed.connect(_on_open_pressed)
	add_child(_open_button)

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
	add_child(_map_label)


func render(state: RefCounted) -> void:
	_map_label.text = "Mapa %d · Reino %d · (%d, %d) · tick %d" % [
		state.active_map_id, state.empire_id, state.position_x, state.position_y,
		state.last_gameplay_server_tick,
	]
	if _radar != null:
		_radar.call("render", state)


# Atajo de teclado M: alterna abrir/cerrar el minimapa como en el cliente real.
func toggle() -> void:
	if _open_button == null:
		return
	if _open_button.visible:
		_on_open_pressed()
	else:
		_on_close_pressed()


func _on_close_pressed() -> void:
	for widget: Control in _widgets:
		widget.visible = false
	_open_button.visible = true


func _on_open_pressed() -> void:
	for widget: Control in _widgets:
		widget.visible = true
	_open_button.visible = false
