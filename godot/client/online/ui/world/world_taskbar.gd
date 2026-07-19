class_name LegacyWorldTaskbar
extends Control

## Taskbar canónica (locale/es/ui/taskbar.py a 1280×720): barra en y=683 con
## medidores HP/SP/ST, puntos de EXP, quickslots, iconos de ratón y los botones de
## chat/personaje/inventario/comunidad/sistema. Extraído 1:1 de `online_hud.gd`.
## No orquesta ventanas: sólo emite señales que el HUD reenvía.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")

signal chat_toggle_requested
signal character_window_requested
signal inventory_window_requested
signal system_window_requested
signal quest_toggle_requested
signal skill_toggle_requested

var _kit: LegacyUiKit
var _hp_gauge: TextureProgressBar
var _sp_gauge: TextureProgressBar
var _st_gauge: TextureProgressBar
var _exp_points: Array[TextureRect] = []


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "TaskBar"
	position = Vector2(0.0, 683.0)
	size = Vector2(1280.0, 37.0)
	_build()


func _build() -> void:
	var base := TextureRect.new()
	base.name = "BaseBoard"
	base.texture = _kit.texture("taskbar_base")
	base.stretch_mode = TextureRect.STRETCH_TILE
	base.position = Vector2(263.0, 0.0)
	base.size = Vector2(1280.0 - 263.0, 37.0)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(base)

	var gauge_board := TextureRect.new()
	gauge_board.name = "GaugeBoard"
	gauge_board.texture = _kit.texture("taskbar_gauge")
	gauge_board.position = Vector2(0.0, -10.0)
	gauge_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(gauge_board)
	_hp_gauge = _taskbar_fill("taskbar_hp_fill", Vector2(59.0, 14.0), gauge_board)
	_sp_gauge = _taskbar_fill("taskbar_sp_fill", Vector2(59.0, 24.0), gauge_board)
	_st_gauge = _taskbar_fill("taskbar_st_fill", Vector2(59.0, 38.0), gauge_board)

	var exp_board := TextureRect.new()
	exp_board.name = "ExpBoard"
	exp_board.texture = _kit.texture("taskbar_exp_gauge")
	exp_board.position = Vector2(158.0, 0.0)
	exp_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(exp_board)
	_exp_points.clear()
	for point_index in 4:
		var point := TextureRect.new()
		point.texture = _kit.texture("taskbar_exp_point")
		point.position = Vector2(5.0 + 25.0 * point_index, 9.0)
		point.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# La Alpha aún no modela EXP; los puntos permanecen ocultos en vez de
		# fingir una barra llena.
		point.visible = false
		exp_board.add_child(point)
		_exp_points.append(point)

	for mouse_x: float in [512.0, 845.0]:
		var mouse_icon := TextureRect.new()
		mouse_icon.texture = _kit.texture("taskbar_mouse_01")
		mouse_icon.position = Vector2(mouse_x, 3.0)
		mouse_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(mouse_icon)

	_build_quickslots()

	var chat_toggle := _kit.taskbar_texture_button("chat", Vector2(494.0, 1.0))
	chat_toggle.tooltip_text = "Chat"
	chat_toggle.pressed.connect(func() -> void: chat_toggle_requested.emit())
	add_child(chat_toggle)

	var window_buttons: Array = [
		["character", 1136.0, "Personaje", func() -> void: character_window_requested.emit()],
		["inventory", 1170.0, "Inventario", func() -> void: inventory_window_requested.emit()],
		["community", 1204.0, "Comunidad (no disponible en Alpha)", Callable()],
		["system", 1238.0, "Sistema y viaje", func() -> void: system_window_requested.emit()],
	]
	for entry: Array in window_buttons:
		var button := _kit.taskbar_texture_button(str(entry[0]), Vector2(float(entry[1]), 3.0))
		button.tooltip_text = str(entry[2])
		var handler: Callable = entry[3]
		if handler.is_null():
			button.disabled = true
		else:
			button.pressed.connect(handler)
		add_child(button)

	_add_quest_button()
	_add_skill_button()


# Botón de la ventana de habilidades. Como el diario, el taskbar de 0.4.1
# (locale/es/ui/taskbar.py) no trae un asset `taskbar_skill_*`, así que se reconstruye
# con la celda canónica `taskbar_slot_base` (32x32) y una etiqueta "K" (la tecla
# canónica de skills en el cliente original). Se coloca un paso (34 px) a la izquierda
# del botón de misiones. La ventana muestra la rejilla de slots del guerrero, VACÍA
# hasta que exista el sistema de skills (#10).
func _add_skill_button() -> void:
	var button := Button.new()
	button.name = "SkillButton"
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.position = Vector2(1068.0, 3.0)
	button.custom_minimum_size = Vector2(32.0, 32.0)
	button.size = Vector2(32.0, 32.0)
	button.tooltip_text = "Habilidades (K)"

	var base := TextureRect.new()
	base.name = "Base"
	base.texture = _kit.texture("taskbar_slot_base")
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(base)

	var glyph := Label.new()
	glyph.name = "Glyph"
	glyph.text = "K"
	glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.add_theme_font_size_override("font_size", 14)
	glyph.add_theme_color_override("font_color", Color(0.94, 0.88, 0.66))
	button.add_child(glyph)

	button.pressed.connect(func() -> void: skill_toggle_requested.emit())
	add_child(button)


# Botón del diario de misiones. El taskbar de 0.4.1 (locale/es/ui/taskbar.py) sólo trae
# Character/Inventory/Community/System, así que no hay asset `taskbar_quest_*`; se
# reconstruye con la celda canónica `taskbar_slot_base` (32x32, la misma pieza de los
# quickslots) y una etiqueta "Q" (la tecla canónica del diario en el cliente original).
# Se sitúa un paso (34 px) a la izquierda del cluster de botones de ventana.
func _add_quest_button() -> void:
	var button := Button.new()
	button.name = "QuestButton"
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.position = Vector2(1102.0, 3.0)
	button.custom_minimum_size = Vector2(32.0, 32.0)
	button.size = Vector2(32.0, 32.0)
	button.tooltip_text = "Misiones (Q)"

	var base := TextureRect.new()
	base.name = "Base"
	base.texture = _kit.texture("taskbar_slot_base")
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(base)

	var glyph := Label.new()
	glyph.name = "Glyph"
	glyph.text = "Q"
	glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.add_theme_font_size_override("font_size", 14)
	glyph.add_theme_color_override("font_color", Color(0.94, 0.88, 0.66))
	button.add_child(glyph)

	button.pressed.connect(func() -> void: quest_toggle_requested.emit())
	add_child(button)


func _build_quickslots() -> void:
	# quickslot_board canónico: x=554, dos grupos de 4 huecos y columna de
	# paginación en x=826.
	for slot_index in 4:
		_add_quickslot_cell(Vector2(554.0 + 32.0 * slot_index, 3.0), "taskbar_key_%d" % (slot_index + 1))
	for slot_index in 4:
		_add_quickslot_cell(Vector2(696.0 + 32.0 * slot_index, 3.0), "taskbar_key_f%d" % (slot_index + 1))

	var page_board := TextureRect.new()
	page_board.texture = _kit.texture("taskbar_quick_board")
	page_board.position = Vector2(827.0, 15.0)
	page_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(page_board)
	var page_up := _kit.taskbar_texture_button("quick_up", Vector2(827.0, 9.0))
	page_up.tooltip_text = "Página rápida anterior (decorativo en Alpha)"
	add_child(page_up)
	var page_down := _kit.taskbar_texture_button("quick_down", Vector2(827.0, 24.0))
	page_down.tooltip_text = "Página rápida siguiente (decorativo en Alpha)"
	add_child(page_down)


func _add_quickslot_cell(cell_position: Vector2, key_asset: String) -> void:
	var cell := TextureRect.new()
	cell.texture = _kit.texture("taskbar_slot_base")
	cell.position = cell_position
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(cell)
	var key_icon := TextureRect.new()
	key_icon.texture = _kit.texture(key_asset)
	key_icon.position = Vector2(3.0, 3.0)
	key_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(key_icon)


func _taskbar_fill(
	asset_id: String, fill_position: Vector2, parent: Control
) -> TextureProgressBar:
	var bar := TextureProgressBar.new()
	bar.texture_progress = _kit.texture(asset_id)
	bar.position = fill_position
	bar.fill_mode = TextureProgressBar.FILL_LEFT_TO_RIGHT
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 100.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(bar)
	return bar


func render(state: RefCounted) -> void:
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
