class_name LegacyWorldTaskbar
extends Control

## Taskbar canónica (locale/es/ui/taskbar.py a 1280×720): barra en y=683 con
## medidores HP/SP/ST, puntos de EXP, quickslots, iconos de ratón y los botones de
## chat/personaje/inventario/comunidad/sistema. Extraído 1:1 de `online_hud.gd`.
## No orquesta ventanas: sólo emite señales que el HUD reenvía.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Marcador del dato de arrastre inventario→quickslot. Debe coincidir con el que
# emite inventory_window.gd (DraggableSlotButton._get_drag_data), fuente del gesto
# canónico "arrastrar un ítem del inventario a un hueco" (uitaskbar.py:829-852
# AddQuickSlot / SelectEmptyQuickSlot).
const QUICKSLOT_DRAG_KIND := "quickslot_assignment"
# Ocho huecos locales del cinturón: dos grid_table de 4 (taskbar.py:354-409,
# quick_slot_1 start_index 0 + quick_slot_2 start_index 4).
const QUICKSLOT_COUNT := 8
const QUICKSLOT_FONT_COLOR := Color(0.95, 0.92, 0.80)

signal chat_toggle_requested
signal character_window_requested
signal inventory_window_requested
signal system_window_requested
signal quest_toggle_requested
signal skill_toggle_requested
# El jugador usó un quickslot (clic en el hueco o tecla numérica): el HUD lo
# reenvía como use_item sobre el slot de inventario resuelto. Mismo canal que la
# ventana de inventario; fail-closed si el ítem ya no está.
signal use_item_requested(slot: int)

var _kit: LegacyUiKit
var _hp_gauge: TextureProgressBar
var _sp_gauge: TextureProgressBar
var _st_gauge: TextureProgressBar
var _exp_points: Array[TextureRect] = []
# Cinturón de quickslots: celdas interactivas (8), la referencia estable asignada a
# cada hueco (instance_id + vnum) y una copia del último inventario renderizado para
# resolver el slot actual del ítem en cada uso.
var _quickslot_cells: Array[Button] = []
var _quickslot_refs: Array = []
var _current_inventory: Array = []
var _is_dead := false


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
	# quickslot_board canónico (taskbar.py:329-459): x=554, dos grupos de 4 huecos
	# (quick_slot_1 con start_index 0, quick_slot_2 con start_index 4) y columna de
	# paginación en x=826. Los huecos son ahora celdas interactivas: aceptan el ítem
	# arrastrado del inventario y lo usan al pulsarlas.
	_quickslot_refs.resize(QUICKSLOT_COUNT)
	_quickslot_refs.fill(null)
	_quickslot_cells.clear()
	for slot_index in 4:
		_add_quickslot_cell(
			slot_index,
			Vector2(554.0 + 32.0 * slot_index, 3.0),
			"taskbar_key_%d" % (slot_index + 1),
		)
	for group_index in 4:
		_add_quickslot_cell(
			group_index + 4,
			Vector2(696.0 + 32.0 * group_index, 3.0),
			"taskbar_key_f%d" % (group_index + 1),
		)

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


func _add_quickslot_cell(index: int, cell_position: Vector2, key_asset: String) -> void:
	var cell := QuickslotCell.new()
	cell.index = index
	cell.on_assign = Callable(self, "assign_quickslot")
	cell.flat = true
	cell.focus_mode = Control.FOCUS_NONE
	cell.position = cell_position
	cell.custom_minimum_size = Vector2(32.0, 32.0)
	cell.size = Vector2(32.0, 32.0)

	var base := TextureRect.new()
	base.name = "Background"
	base.texture = _kit.texture("taskbar_slot_base")
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(base)

	# Glifo de la tecla (1..4 / f1..f4): placeholder del hueco vacío en el cliente
	# original. Se oculta cuando el hueco tiene un ítem asignado y presente.
	var key_icon := TextureRect.new()
	key_icon.name = "KeyGlyph"
	key_icon.texture = _kit.texture(key_asset)
	key_icon.position = Vector2(3.0, 3.0)
	key_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(key_icon)

	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.visible = false
	cell.add_child(icon)

	var label := Label.new()
	label.name = "Content"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", QUICKSLOT_FONT_COLOR)
	cell.add_child(label)

	# Pulsar el hueco usa el ítem asignado (uitaskbar.py:863-866
	# UnselectItemQuickSlot -> RequestUseLocalQuickSlot).
	cell.pressed.connect(use_quickslot.bind(index))
	add_child(cell)
	_quickslot_cells.append(cell)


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
	# El cinturón resuelve el slot del ítem asignado desde el inventario vivo, así que
	# cachea el inventario y el estado de muerte antes de repintar los huecos.
	_is_dead = bool(state.is_dead)
	_current_inventory = state.inventory if typeof(state.inventory) == TYPE_ARRAY else []
	_repaint_quickslots()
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


# --- Quickslots (cinturón) ---------------------------------------------------

# Asigna un ítem al hueco `index`. `assignment` es el dato de arrastre del
# inventario ({instance_id, vnum}); se guarda una referencia ESTABLE por
# instance_id (uitaskbar.py:829-844 AddQuickSlot -> RequestAddLocalQuickSlot con
# el slot de inventario; aquí la referencia sigue al propio ítem al reordenarse).
# Fail-closed: sólo se admiten consumibles (paridad con
# item.CanAddToQuickSlotItem, uitaskbar.py:820-825 canAddQuickSlot).
func assign_quickslot(index: int, assignment: Dictionary) -> void:
	if index < 0 or index >= _quickslot_refs.size():
		return
	var vnum := int(assignment.get("vnum", 0))
	var instance_id := int(assignment.get("instance_id", 0))
	if instance_id <= 0:
		return
	var definition := GameplayCatalog.item(vnum)
	if str(definition.get("kind", "")) != "consumable":
		return
	_quickslot_refs[index] = {"instance_id": instance_id, "vnum": vnum}
	_repaint_quickslot_cell(index)


# Usa el ítem asignado al hueco `index`: resuelve su slot actual en el inventario y
# emite use_item sobre él. Fail-closed si el personaje está muerto, el índice está
# fuera de rango, el hueco está vacío o el ítem ya no está en el inventario
# (uitaskbar.py:863-866 / game.py:501-508 RequestUseLocalQuickSlot).
func use_quickslot(index: int) -> void:
	if _is_dead:
		return
	var slot := _resolve_quickslot_slot(index)
	if slot < 0:
		return
	use_item_requested.emit(slot)


# Slot actual (índice de inventario) del ítem asignado al hueco, o -1 si el hueco
# está vacío o el ítem ya no está. La referencia se sigue por instance_id, así que
# resiste el reordenamiento del inventario.
func _resolve_quickslot_slot(index: int) -> int:
	if index < 0 or index >= _quickslot_refs.size():
		return -1
	var ref: Variant = _quickslot_refs[index]
	if typeof(ref) != TYPE_DICTIONARY:
		return -1
	var instance_id := int(ref.get("instance_id", 0))
	if instance_id <= 0:
		return -1
	for slot in range(_current_inventory.size()):
		var entry: Variant = _current_inventory[slot]
		if typeof(entry) == TYPE_DICTIONARY and int(entry.get("instance_id", 0)) == instance_id:
			return slot
	return -1


func _repaint_quickslots() -> void:
	for index in range(_quickslot_cells.size()):
		_repaint_quickslot_cell(index)


func _repaint_quickslot_cell(index: int) -> void:
	if index < 0 or index >= _quickslot_cells.size():
		return
	var cell := _quickslot_cells[index]
	var slot := _resolve_quickslot_slot(index)
	if slot < 0:
		_clear_quickslot_item(cell)
		return
	var item: Variant = _current_inventory[slot]
	var vnum := int(item.get("vnum", 0))
	var count := int(item.get("count", 1))
	var definition := GameplayCatalog.item(vnum)
	var display_name := str(definition.get("display_name_es", ""))
	if display_name.is_empty():
		display_name = "vnum %d" % vnum
	_paint_quickslot_item(cell, vnum, display_name, count)


# Pinta el ítem asignado en el hueco: icono real (item_icon_<vnum>) si existe, o la
# inicial del nombre + la cantidad como respaldo (mismo criterio que la ventana de
# inventario). Oculta el glifo de la tecla mientras hay ítem.
func _paint_quickslot_item(cell: Button, vnum: int, display_name: String, count: int) -> void:
	var key_glyph := cell.get_node("KeyGlyph") as TextureRect
	var icon := cell.get_node("Icon") as TextureRect
	var label := cell.get_node("Content") as Label
	key_glyph.visible = false
	var icon_texture := _kit.texture("item_icon_%d" % vnum)
	if icon_texture != null:
		icon.texture = icon_texture
		icon.visible = true
		label.text = str(count) if count > 1 else ""
	else:
		icon.visible = false
		icon.texture = null
		var initial := display_name.strip_edges().substr(0, 1).to_upper()
		if initial.is_empty():
			initial = "?"
		label.text = "%s\n%d" % [initial, count] if count > 1 else initial
	cell.tooltip_text = "%s x%d" % [display_name, count] if count > 1 else display_name


func _clear_quickslot_item(cell: Button) -> void:
	(cell.get_node("KeyGlyph") as TextureRect).visible = true
	var icon := cell.get_node("Icon") as TextureRect
	icon.visible = false
	icon.texture = null
	(cell.get_node("Content") as Label).text = ""
	cell.tooltip_text = ""


# Celda de quickslot: Button que además acepta el ítem arrastrado desde el
# inventario (destino del drag-and-drop nativo de Godot). Un clic sin arrastre
# dispara `pressed` (usar); un arrastre soltado encima llama `_drop_data` (asignar).
class QuickslotCell extends Button:
	var index := 0
	var on_assign := Callable()

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and str(data.get("kind", "")) == "quickslot_assignment"

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		if on_assign.is_valid() and data is Dictionary:
			on_assign.call(index, data)
