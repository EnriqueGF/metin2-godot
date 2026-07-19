class_name LegacyWorldChat
extends Control

## Chat del mundo (uichat.py): log transparente de 600 px sobre el mundo, sin panel
## opaco, más la fila de entrada con botón de envío. Extraído 1:1 de `online_hud.gd`.
## Es un contenedor transparente al ratón que reproduce las posiciones absolutas
## originales de los widgets (que antes colgaban directos de WorldInterface).

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")

signal chat_requested(message: String)

var _kit: LegacyUiKit
var _log: RichTextLabel
var _input: LineEdit
var _input_row: Control


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "Chat"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func _build() -> void:
	_log = RichTextLabel.new()
	_log.name = "ChatLog"
	_log.position = Vector2(10.0, 497.0)
	_log.size = Vector2(600.0, 160.0)
	_log.bbcode_enabled = false
	_log.scroll_following = true
	_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_log.add_theme_color_override("default_color", Color(0.96, 0.96, 0.92))
	_log.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	_log.add_theme_constant_override("shadow_offset_x", 1)
	_log.add_theme_constant_override("shadow_offset_y", 1)
	add_child(_log)

	_input_row = Control.new()
	_input_row.name = "ChatInputRow"
	_input_row.position = Vector2(10.0, 660.0)
	_input_row.size = Vector2(600.0, 20.0)
	add_child(_input_row)
	_input = LineEdit.new()
	_input.size = Vector2(560.0, 20.0)
	_input.placeholder_text = "Mensaje del mapa"
	_input.add_theme_font_size_override("font_size", 11)
	_input.text_submitted.connect(func(_text: String) -> void: _on_send_pressed())
	_input_row.add_child(_input)
	var send_button := _kit.taskbar_texture_button("send_chat", Vector2(566.0, 1.0))
	send_button.tooltip_text = "Enviar"
	send_button.pressed.connect(_on_send_pressed)
	_input_row.add_child(send_button)


func render(state: RefCounted) -> void:
	var chat_lines: PackedStringArray = []
	for entry: Dictionary in state.chat_entries:
		chat_lines.append("%s: %s" % [entry.sender, entry.message])
	_log.text = "\n".join(chat_lines)


# Botón de chat de la taskbar: alterna la fila de entrada y le da foco al abrirse.
func toggle() -> void:
	_input_row.visible = not _input_row.visible
	if _input_row.visible:
		_input.grab_focus()


func is_input_visible() -> bool:
	return _input_row != null and _input_row.visible


func _on_send_pressed() -> void:
	var message := _input.text.strip_edges()
	if message.is_empty():
		return
	chat_requested.emit(message)
	_input.clear()
