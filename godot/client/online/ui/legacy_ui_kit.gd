class_name LegacyUiKit
extends RefCounted

## Fábrica compartida de widgets de la UI legacy (online_hud + componentes).
## Reúne los constructores auxiliares que antes vivían dentro del monolito
## `online_hud.gd` para que cada componente (login, intro, taskbar, minimapa,
## chat, ventanas) los reutilice sin duplicar código y sin cambiar el aspecto.
##
## Los métodos de instancia necesitan el catálogo de texturas (`textures`); los
## puramente geométricos/estilísticos son `static`.

var textures: Dictionary = {}


func _init(ui_textures: Dictionary = {}) -> void:
	textures = ui_textures


func texture(asset_id: String) -> Texture2D:
	return textures.get(asset_id) as Texture2D


func legacy_button(size_name: String, text: String) -> Button:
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
		var button_texture := texture("button_%s_%s" % [size_name, suffix])
		if button_texture == null:
			continue
		var style := StyleBoxTexture.new()
		style.texture = button_texture
		button.add_theme_stylebox_override(state, style)
	var normal_style: StyleBox = button.get_theme_stylebox("normal")
	button.add_theme_stylebox_override("disabled", normal_style)
	button.add_theme_color_override("font_disabled_color", Color(0.52, 0.52, 0.52))
	return button


func taskbar_texture_button(group: String, button_position: Vector2) -> TextureButton:
	var button := TextureButton.new()
	button.position = button_position
	# Sin foco de teclado: si no, un botón enfocado se activaría con Espacio (que
	# solo debe atacar) o Intro, abriendo ventanas sin querer.
	button.focus_mode = Control.FOCUS_NONE
	button.texture_normal = texture("taskbar_%s_01" % group)
	button.texture_hover = texture("taskbar_%s_02" % group)
	button.texture_pressed = texture("taskbar_%s_03" % group)
	return button


func minimap_texture_button(group: String, button_position: Vector2) -> TextureButton:
	var button := TextureButton.new()
	button.position = button_position
	button.focus_mode = Control.FOCUS_NONE
	button.texture_normal = texture("minimap_%s_default" % group)
	button.texture_hover = texture("minimap_%s_over" % group)
	button.texture_pressed = texture("minimap_%s_down" % group)
	return button


func add_intro_background(parent: Control, asset_id: String) -> void:
	var fallback := ColorRect.new()
	fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fallback.color = Color(0.025, 0.02, 0.02)
	fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(fallback)
	var background_texture := texture(asset_id)
	if background_texture == null:
		return
	var background := TextureRect.new()
	background.name = asset_id.to_pascal_case()
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.stretch_mode = TextureRect.STRETCH_SCALE
	background.texture = background_texture
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(background)


static func thinboard_style() -> StyleBoxFlat:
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


static func make_line_edit_transparent(line_edit: LineEdit) -> void:
	var empty := StyleBoxEmpty.new()
	line_edit.add_theme_stylebox_override("normal", empty)
	line_edit.add_theme_stylebox_override("focus", empty)
	line_edit.add_theme_font_size_override("font_size", 12)
	line_edit.caret_blink = true


static func intro_value_label(parent: Control, value_position: Vector2, value_size: Vector2) -> Label:
	var slot := Panel.new()
	slot.position = value_position
	slot.size = value_size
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


static func intro_parameter_row(parent: Control, title: String, y: float, value: String) -> Label:
	var title_label := Label.new()
	title_label.position = Vector2(17.0, y)
	title_label.text = title
	parent.add_child(title_label)
	var value_label := intro_value_label(parent, Vector2(60.0, y - 2.0), Vector2(130.0, 17.0))
	value_label.text = value
	return value_label


static func intro_stat_row(parent: Control, title: String, y: float, value: int, color: Color) -> void:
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
	var value_label := intro_value_label(parent, Vector2(151.0, y - 2.0), Vector2(39.0, 17.0))
	value_label.text = str(value)


static func intro_create_stat(parent: Control, title: String, y: float, value: int, color: Color) -> void:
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
	var value_label := intro_value_label(parent, Vector2(169.0, y - 2.0), Vector2(24.0, 17.0))
	value_label.text = str(value)


static func overlay_label(
	parent: Control, label_position: Vector2, label_size: Vector2, font_size: int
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
	parent.add_child(label)
	return label


static func add_title(container: Container, text: String) -> void:
	var title := Label.new()
	title.text = text
	title.add_theme_font_size_override("font_size", 17)
	container.add_child(title)


static func clear_container(container: Container) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()


static func empire_name(kingdom: int) -> String:
	return str({1: "Shinsoo", 2: "Chunjo", 3: "Jinno"}.get(kingdom, "Shinsoo"))


static func paired_city(map_id: int) -> int:
	return int({1: 3, 3: 1, 21: 23, 23: 21, 41: 43, 43: 41}.get(map_id, 0))


static func feedback_text(feedback: Dictionary) -> String:
	if feedback.is_empty():
		return "Acción: —"
	return "Acción %s · %s · seq %d · tick %d" % [
		str(feedback.get("command", "")),
		str(feedback.get("code", "")),
		int(feedback.get("sequence", 0)),
		int(feedback.get("tick", -1)),
	]


static func nearest_entity_guide(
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
