class_name InventoryWindow
extends LegacyBoard

## Ventana de INVENTARIO recompuesta 1:1 desde el cliente original
## (uiscript/uiscript/inventorywindow.py, layout auditado). Extiende LegacyBoard,
## que aporta el marco 9-slice canónico, la barra de título arrastrable y el botón
## de cierre; esta clase coloca DENTRO de `content` los mismos widgets del script
## legacy usando sus coordenadas exactas:
##   - Equipment_Base (paperdoll) en (10,33) con 11 celdas de equipo,
##   - pestañas de equipo (I/II) y de inventario (I/II),
##   - la rejilla ItemSlot de 5x9 = 45 celdas por página (2 páginas → 90 slots),
##   - el Money_Slot (icono + oro) al pie.
##
## No hace red: sólo emite señales de acción que el HUD reenvía al transporte.
## `slot` es el índice ABSOLUTO del item dentro de `state.inventory`
## (página*45 + celda), misma convención que usa el HUD.
##
## Conexión esperada en el HUD:
##   var w := InventoryWindow.new(hud._ui_textures)
##   w.use_item.connect(func(s): use_item_requested.emit(s))
##   w.equip_item.connect(func(s): equip_item_requested.emit(s))
##   w.unequip_item.connect(func(k): unequip_item_requested.emit(k))

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# El usuario pulsa una celda de inventario con un item usable/equipable.
signal use_item(slot: int)
signal equip_item(slot: int)
# El usuario pulsa un slot de equipo ocupado. `equipment_slot` es "weapon"|"body".
signal unequip_item(equipment_slot: String)

# Tamaño canónico de la ventana (inventorywindow.py: width=176, height=565).
const BOARD_SIZE := Vector2(176.0, 565.0)

# Rejilla ItemSlot: 5 columnas x 9 filas por página, paso 32x32; 2 páginas
# (INVENTORY_PAGE_COUNT) → 90 slots (INVENTORY_MAX_NUM).
const ITEM_GRID_COLUMNS := 5
const ITEM_GRID_ROWS := 9
const ITEM_CELLS_PER_PAGE := ITEM_GRID_COLUMNS * ITEM_GRID_ROWS  # 45
const ITEM_PAGES := 2
const ITEM_GRID_ORIGIN := Vector2(8.0, 246.0)  # inventorywindow.py: ItemSlot x/y
const CELL_STEP := 32.0
const SLOT_SIZE := Vector2(32.0, 32.0)

# Paperdoll Equipment_Base: imagen en (10,33) 156x188. El SlotWindow interno
# arranca en (+3,+3) y cada slot lleva sus coords RELATIVAS a ese origen, tal cual
# el script legacy (los slots de 32x32 no declaran width/height explícitos).
const EQUIPMENT_BASE_POS := Vector2(10.0, 33.0)
const EQUIPMENT_BASE_SIZE := Vector2(156.0, 188.0)
const EQUIPMENT_SLOT_ORIGIN := Vector2(3.0, 3.0)
const EQUIPMENT_SLOT_LAYOUT := [
	{"key": "weapon", "x": 3.0, "y": 3.0, "w": 32.0, "h": 96.0},
	{"key": "body", "x": 39.0, "y": 37.0, "w": 32.0, "h": 64.0},
	{"key": "head", "x": 39.0, "y": 2.0, "w": 32.0, "h": 32.0},
	{"key": "foots", "x": 39.0, "y": 145.0, "w": 32.0, "h": 32.0},
	{"key": "wrist", "x": 75.0, "y": 67.0, "w": 32.0, "h": 32.0},
	{"key": "neck", "x": 114.0, "y": 84.0, "w": 32.0, "h": 32.0},
	{"key": "ear", "x": 114.0, "y": 52.0, "w": 32.0, "h": 32.0},
	{"key": "unique1", "x": 2.0, "y": 113.0, "w": 32.0, "h": 32.0},
	{"key": "unique2", "x": 75.0, "y": 113.0, "w": 32.0, "h": 32.0},
	{"key": "arrow", "x": 114.0, "y": 1.0, "w": 32.0, "h": 32.0},
	{"key": "shield", "x": 75.0, "y": 35.0, "w": 32.0, "h": 32.0},
]
# El port sólo modela dos slots equipables; el resto son celdas vacías (paridad
# visual con el paperdoll original, sin lógica).
const EQUIPMENT_INTERACTIVE := ["weapon", "body"]

const FONT_COLOR := Color(0.95, 0.92, 0.80)
const GOLD_COLOR := Color(0.96, 0.82, 0.32)

# Celdas de inventario de la rejilla visible (45), creadas una sola vez en _init.
var _item_cells: Array[Button] = []
# Celdas de equipo indexadas por clave de slot ("weapon","body",…).
var _equipment_cells: Dictionary = {}
# Pestañas de página de inventario (para tests/depuración).
var _inventory_tabs: Array[Button] = []
var _gold_label: Label

# Copia del último estado renderizado: los handlers de pulsación la consultan sin
# reconectar señales en cada render (render idempotente).
var _current_inventory: Array = []
var _current_equipment: Dictionary = {}
var _current_page := 0
var _is_dead := false


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "INVENTARIO")
	_build_equipment_panel()
	_build_equipment_tabs()
	_build_inventory_tabs()
	_build_item_grid()
	_build_money_slot()


# --- Construcción de la vista (una sola vez) --------------------------------

func _build_equipment_panel() -> void:
	# Contenedor del paperdoll en (10,33). IGNORE para no bloquear el arrastre de
	# la ventana; sus celdas hijas siguen siendo pulsables.
	var panel := Control.new()
	panel.name = "Equipment_Base"
	panel.position = EQUIPMENT_BASE_POS
	panel.size = EQUIPMENT_BASE_SIZE
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(panel)

	var base := _texture("inventory_equipment_base")
	if base != null:
		var image := TextureRect.new()
		image.name = "Image"
		image.texture = base
		image.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(image)

	for layout: Dictionary in EQUIPMENT_SLOT_LAYOUT:
		var key: String = layout.key
		var cell := _make_slot_cell(Vector2(float(layout.w), float(layout.h)))
		cell.name = "Equip_%s" % key
		# Posición dentro del paperdoll = origen del SlotWindow (+3,+3) + slot.
		cell.position = EQUIPMENT_SLOT_ORIGIN + Vector2(float(layout.x), float(layout.y))
		if key in EQUIPMENT_INTERACTIVE:
			cell.pressed.connect(_on_equipment_slot_pressed.bind(key))
		else:
			# Celdas de equipo no modeladas en el port: inertes.
			cell.disabled = true
		panel.add_child(cell)
		_equipment_cells[key] = cell


func _build_equipment_tabs() -> void:
	# Equipment_Tab_01/02 en (86,161)/(118,161), assets inventory_tab_small_*.
	# En el port sólo hay un set de equipo, así que son inertes (paridad visual).
	var group := ButtonGroup.new()
	var positions := [Vector2(86.0, 161.0), Vector2(118.0, 161.0)]
	for index: int in range(2):
		var tab := _make_radio_tab(
			"inventory_tab_small_01", "inventory_tab_small_03",
			_roman(index), Vector2(32.0, 19.0), group, index == 0
		)
		tab.name = "Equipment_Tab_%02d" % (index + 1)
		tab.position = positions[index]
		content.add_child(tab)


func _build_inventory_tabs() -> void:
	# Inventory_Tab_01/02 en (10,224)/(88,224), assets inventory_tab_large_*.
	# Cambian de página de la rejilla ItemSlot.
	var group := ButtonGroup.new()
	var positions := [Vector2(10.0, 224.0), Vector2(88.0, 224.0)]
	for page: int in range(ITEM_PAGES):
		var tab := _make_radio_tab(
			"inventory_tab_large_01", "inventory_tab_large_03",
			_roman(page), Vector2(78.0, 19.0), group, page == 0
		)
		tab.name = "Inventory_Tab_%02d" % (page + 1)
		tab.position = positions[page]
		tab.toggled.connect(func(pressed: bool) -> void:
			if pressed:
				_on_inventory_tab_pressed(page)
		)
		content.add_child(tab)
		_inventory_tabs.append(tab)


func _build_item_grid() -> void:
	# ItemSlot en (8,246): 45 celdas 32x32, paso 32.
	for row: int in range(ITEM_GRID_ROWS):
		for col: int in range(ITEM_GRID_COLUMNS):
			var cell_index := row * ITEM_GRID_COLUMNS + col
			var cell := _make_slot_cell(SLOT_SIZE)
			cell.name = "ItemSlot%02d" % cell_index
			cell.position = ITEM_GRID_ORIGIN + Vector2(col * CELL_STEP, row * CELL_STEP)
			cell.pressed.connect(_on_item_cell_pressed.bind(cell_index))
			content.add_child(cell)
			_item_cells.append(cell)


func _build_money_slot() -> void:
	# Money_Slot al pie de la ventana (icono + texto de oro a la derecha).
	var row_y := BOARD_SIZE.y - 28.0
	var icon_tex := _texture("inventory_money_icon")
	if icon_tex != null:
		var icon := TextureRect.new()
		icon.name = "Money_Icon"
		icon.texture = icon_tex
		icon.position = Vector2(10.0, row_y)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(icon)

	_gold_label = Label.new()
	_gold_label.name = "Money_Label"
	_gold_label.position = Vector2(30.0, row_y - 2.0)
	_gold_label.size = Vector2(BOARD_SIZE.x - 40.0, 20.0)
	_gold_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_gold_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gold_label.add_theme_color_override("font_color", GOLD_COLOR)
	_gold_label.text = "0"
	content.add_child(_gold_label)


# Celda de slot (inventario o equipo): Button plano y pulsable con el marco
# `taskbar_slot_base` de fondo, un icono opcional y un Label de texto. Los hijos
# ignoran el ratón para que la pulsación llegue siempre al Button.
func _make_slot_cell(cell_size: Vector2) -> Button:
	var cell := DraggableSlotButton.new()
	cell.flat = true
	cell.focus_mode = Control.FOCUS_NONE
	cell.custom_minimum_size = cell_size
	cell.size = cell_size

	var bg := _texture("taskbar_slot_base")
	if bg != null:
		var bg_rect := TextureRect.new()
		bg_rect.name = "Background"
		bg_rect.texture = bg
		# Los slots altos (arma 32x96, cuerpo 32x64) tilean la celda base 32x32.
		bg_rect.stretch_mode = TextureRect.STRETCH_TILE
		bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(bg_rect)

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
	label.add_theme_color_override("font_color", FONT_COLOR)
	cell.add_child(label)
	return cell


# Pestaña radio con imagen legacy (estado normal / seleccionado) y etiqueta.
func _make_radio_tab(
	normal_id: String, selected_id: String, text: String,
	tab_size: Vector2, group: ButtonGroup, selected: bool
) -> Button:
	var tab := Button.new()
	tab.flat = true
	tab.toggle_mode = true
	tab.focus_mode = Control.FOCUS_NONE
	tab.custom_minimum_size = tab_size
	tab.size = tab_size
	tab.button_group = group

	var bg := TextureRect.new()
	bg.name = "Bg"
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tab.add_child(bg)

	var label := Label.new()
	label.name = "Content"
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", FONT_COLOR)
	tab.add_child(label)

	var normal_tex := _texture(normal_id)
	var selected_tex := _texture(selected_id)
	var refresh := func() -> void:
		bg.texture = selected_tex if tab.button_pressed else normal_tex
	tab.toggled.connect(func(_pressed: bool) -> void: refresh.call())
	tab.button_pressed = selected
	refresh.call()
	return tab


# --- Render -----------------------------------------------------------------

# Pinta la ventana desde el estado del cliente. Idempotente y fail-closed: si el
# estado no es válido no se toca nada; si `inventory` no tiene 90 (o 16) elementos
# las celdas sobrantes quedan vacías sin crashear.
func render(state) -> void:
	if not (state is OnlineClientState):
		return

	_is_dead = bool(state.is_dead)
	_current_inventory = state.inventory if typeof(state.inventory) == TYPE_ARRAY else []
	_current_equipment = state.equipment if typeof(state.equipment) == TYPE_DICTIONARY else {}

	_repaint_item_cells()

	_render_equipment_slot("weapon", _current_equipment.get("weapon", null))
	_render_equipment_slot("body", _current_equipment.get("body", null))

	_gold_label.text = str(int(state.gold))


func _repaint_item_cells() -> void:
	for cell_index: int in range(ITEM_CELLS_PER_PAGE):
		var slot := _current_page * ITEM_CELLS_PER_PAGE + cell_index
		var item: Variant = (
			_current_inventory[slot]
			if slot >= 0 and slot < _current_inventory.size()
			else null
		)
		_render_item_cell(cell_index, item)


func _render_item_cell(cell_index: int, item: Variant) -> void:
	var cell := _item_cells[cell_index]
	if typeof(item) != TYPE_DICTIONARY:
		_clear_cell(cell)
		cell.disabled = true
		return

	var vnum := int(item.get("vnum", 0))
	var count := int(item.get("count", 1))
	var definition := GameplayCatalog.item(vnum)
	var display_name := _display_name(definition, vnum)
	var stackable := bool(definition.get("stackable", false))

	_paint_cell(cell, vnum, display_name, count if stackable else 0)
	# Sólo interactiva si el item es accionable y el personaje está vivo.
	cell.disabled = _is_dead or not _is_actionable(definition)
	# Los consumibles se pueden arrastrar a un quickslot del taskbar (uitaskbar.py:
	# 820-825 canAddQuickSlot / item.CanAddToQuickSlotItem). El dato de arrastre lleva
	# una referencia estable al ítem (instance_id) para seguirlo al reordenarse el
	# inventario. El resto de celdas no se arrastran (payload vacío).
	var instance_id := int(item.get("instance_id", 0))
	if _is_usable(definition) and instance_id > 0:
		(cell as DraggableSlotButton).drag_payload = {
			"kind": "quickslot_assignment",
			"instance_id": instance_id,
			"vnum": vnum,
		}
	else:
		(cell as DraggableSlotButton).drag_payload = {}


func _render_equipment_slot(slot_name: String, entry: Variant) -> void:
	var cell := _equipment_cells.get(slot_name, null) as Button
	if cell == null:
		return
	if typeof(entry) != TYPE_DICTIONARY:
		_clear_cell(cell)
		return
	var vnum := int(entry.get("vnum", 0))
	var definition := GameplayCatalog.item(vnum)
	_paint_cell(cell, vnum, _display_name(definition, vnum), 0)


# Pinta el contenido de una celda: icono si hay textura de item, si no un Label
# con la inicial del nombre (+ cantidad si `count`>0). El tooltip lleva el nombre
# completo. `count`==0 → no apilable / sin cantidad visible.
func _paint_cell(cell: Button, vnum: int, display_name: String, count: int) -> void:
	var icon := cell.get_node("Icon") as TextureRect
	var label := cell.get_node("Content") as Label
	var icon_texture := _item_icon_texture(vnum)
	if icon_texture != null:
		icon.texture = icon_texture
		icon.visible = true
		label.text = str(count) if count > 1 else ""
	else:
		icon.visible = false
		icon.texture = null
		var initial := _name_initial(display_name)
		label.text = "%s\n%d" % [initial, count] if count > 1 else initial
	cell.tooltip_text = "%s x%d" % [display_name, count] if count > 0 else display_name


func _clear_cell(cell: Button) -> void:
	var icon := cell.get_node("Icon") as TextureRect
	var label := cell.get_node("Content") as Label
	icon.visible = false
	icon.texture = null
	label.text = ""
	cell.tooltip_text = ""
	if cell is DraggableSlotButton:
		(cell as DraggableSlotButton).drag_payload = {}


# --- Handlers ----------------------------------------------------------------

func _on_item_cell_pressed(cell_index: int) -> void:
	# Fail-closed: nada si el personaje está muerto o el slot está vacío/fuera de
	# rango.
	if _is_dead:
		return
	var slot := _current_page * ITEM_CELLS_PER_PAGE + cell_index
	if slot < 0 or slot >= _current_inventory.size():
		return
	var item: Variant = _current_inventory[slot]
	if typeof(item) != TYPE_DICTIONARY:
		return
	var definition := GameplayCatalog.item(int(item.get("vnum", 0)))
	# Usable tiene prioridad (un item pertenece a un único kind).
	if _is_usable(definition):
		use_item.emit(slot)
	elif _is_equippable(definition):
		equip_item.emit(slot)


func _on_equipment_slot_pressed(slot_name: String) -> void:
	if _is_dead:
		return
	if typeof(_current_equipment.get(slot_name, null)) != TYPE_DICTIONARY:
		return
	unequip_item.emit(slot_name)


func _on_inventory_tab_pressed(page: int) -> void:
	var clamped := clampi(page, 0, ITEM_PAGES - 1)
	if clamped == _current_page:
		return
	_current_page = clamped
	_repaint_item_cells()


# --- Helpers -----------------------------------------------------------------

func _is_usable(definition: Dictionary) -> bool:
	return str(definition.get("kind", "")) == "consumable"


func _is_equippable(definition: Dictionary) -> bool:
	return str(definition.get("kind", "")) == "equipment"


func _is_actionable(definition: Dictionary) -> bool:
	return _is_usable(definition) or _is_equippable(definition)


func _display_name(definition: Dictionary, vnum: int) -> String:
	var name_es := str(definition.get("display_name_es", ""))
	return name_es if not name_es.is_empty() else "vnum %d" % vnum


func _name_initial(display_name: String) -> String:
	var trimmed := display_name.strip_edges()
	return trimmed.substr(0, 1).to_upper() if not trimmed.is_empty() else "?"


func _roman(index: int) -> String:
	return "II" if index == 1 else "I"


# Punto de extensión: cuando el pack de iconos exista, se resolverán aquí. Sin
# textura → las celdas caen al Label con la inicial del nombre.
func _item_icon_texture(vnum: int) -> Texture2D:
	return _texture("item_icon_%d" % vnum)


# Celda de slot arrastrable. Reproduce el gesto canónico de arrastrar un ítem del
# inventario a un quickslot del taskbar (game.py:1236-1258 OnMouseLeftButtonUp con
# el objeto adjunto + uitaskbar.py:829-852 AddQuickSlot). `drag_payload` sólo se
# rellena para los consumibles; vacío => la celda no inicia arrastre. Un clic sin
# movimiento sigue disparando `pressed` (usar/equipar), como hasta ahora.
class DraggableSlotButton extends Button:
	var drag_payload: Dictionary = {}

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if drag_payload.is_empty():
			return null
		var preview := Control.new()
		preview.size = Vector2(32.0, 32.0)
		var icon := get_node_or_null("Icon") as TextureRect
		var content := get_node_or_null("Content") as Label
		if icon != null and icon.visible and icon.texture != null:
			var icon_preview := TextureRect.new()
			icon_preview.texture = icon.texture
			icon_preview.size = Vector2(32.0, 32.0)
			icon_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
			preview.add_child(icon_preview)
		elif content != null:
			var label_preview := Label.new()
			label_preview.text = content.text
			label_preview.size = Vector2(32.0, 32.0)
			label_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			label_preview.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			label_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
			preview.add_child(label_preview)
		set_drag_preview(preview)
		return drag_payload.duplicate()
