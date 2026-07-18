class_name InventoryWindow
extends LegacyWindow

## Ventana modular de INVENTARIO del HUD de mundo. Extiende LegacyWindow (barra de
## título arrastrable + botón cerrar + content_root) y pinta el inventario del
## personaje como una REJILLA de 16 celdas cuadradas (4x4), muestra el oro (yang)
## y emite señales de acción cuando el jugador pulsa una celda con item.
##
## No hace red: solo emite `use_item(slot)` / `equip_item(slot)`. El HUD reconecta
## esas señales a sus propias peticiones autoritativas. `slot` es el índice de la
## celda en la rejilla, que coincide con el índice del item en `state.inventory`
## (misma convención que usa el HUD para sus botones de inventario).

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# El slot es el índice 0..15 de la celda pulsada dentro de la rejilla.
signal use_item(slot: int)
signal equip_item(slot: int)

const SLOT_COUNT := 16
const GRID_COLUMNS := 4
const CELL_SIZE := Vector2(60.0, 60.0)

# Celdas de la rejilla (Buttons), una por slot. Se crean una sola vez en _init()
# y render() solo actualiza su contenido: así render() es idempotente.
var _cells: Array[Button] = []
# Copia del inventario del último render(). El handler de pulsación la consulta
# para decidir qué señal emitir; evita reconectar señales en cada render.
var _current_inventory: Array = []
# Mientras el personaje está muerto no se permite usar/equipar (paridad HUD).
var _is_dead := false

var _gold_label: Label


func _init() -> void:
	super("INVENTARIO", Vector2(300.0, 430.0))
	_build_ui()


func _build_ui() -> void:
	# Oro (yang) en la cabecera de la ventana.
	_gold_label = Label.new()
	_gold_label.name = "GoldLabel"
	_gold_label.add_theme_color_override("font_color", Color(0.96, 0.82, 0.32))
	_gold_label.text = "Yang: 0"
	content_root.add_child(_gold_label)

	# Rejilla 4x4 de celdas cuadradas.
	var grid := GridContainer.new()
	grid.name = "InventoryGrid"
	grid.columns = GRID_COLUMNS
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	content_root.add_child(grid)

	for slot in range(SLOT_COUNT):
		var cell := Button.new()
		cell.name = "Slot%02d" % slot
		cell.custom_minimum_size = CELL_SIZE
		cell.focus_mode = Control.FOCUS_NONE
		cell.clip_text = true
		cell.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cell.add_theme_font_size_override("font_size", 11)
		# La conexión se hace una sola vez; el handler consulta el estado actual.
		cell.pressed.connect(_on_cell_pressed.bind(slot))
		grid.add_child(cell)
		_cells.append(cell)


# Pinta la ventana desde el estado del cliente. Idempotente y fail-closed: si
# `state.inventory` no tiene 16 elementos, las celdas sobrantes quedan vacías y
# no se produce ningún crash.
func render(state: RefCounted) -> void:
	_gold_label.text = "Yang: %d" % int(state.gold)
	_is_dead = bool(state.is_dead)

	var inventory: Array = state.inventory if typeof(state.inventory) == TYPE_ARRAY else []
	_current_inventory = inventory

	for slot in range(SLOT_COUNT):
		var cell := _cells[slot]
		var item_variant: Variant = inventory[slot] if slot < inventory.size() else null
		if item_variant == null or typeof(item_variant) != TYPE_DICTIONARY:
			_clear_cell(cell)
			continue
		_paint_cell(cell, item_variant)


func _clear_cell(cell: Button) -> void:
	cell.text = ""
	cell.tooltip_text = ""
	cell.disabled = true


func _paint_cell(cell: Button, item: Dictionary) -> void:
	var vnum := int(item.get("vnum", 0))
	var count := int(item.get("count", 1))
	var definition := GameplayCatalog.item(vnum)
	# Fail-closed: un vnum sin metadatos en el catálogo se muestra pero no es
	# usable ni equipable.
	var display_name := (
		str(definition.display_name_es)
		if definition.has("display_name_es")
		else "vnum %d" % vnum
	)
	var stackable := bool(definition.get("stackable", false))

	var short_name := _short_name(display_name)
	if stackable:
		cell.text = "%s\nx%d" % [short_name, count]
		cell.tooltip_text = "%s x%d" % [display_name, count]
	else:
		cell.text = short_name
		cell.tooltip_text = display_name
	# Solo interactiva si el item es accionable y el personaje está vivo.
	cell.disabled = _is_dead or not _is_actionable(definition)


# Un item es USABLE si su kind es "consumable" y EQUIPABLE si es "equipment"
# (según GameplayCatalog). Cualquier otro kind o un vnum desconocido no es
# accionable.
func _is_usable(definition: Dictionary) -> bool:
	return str(definition.get("kind", "")) == "consumable"


func _is_equippable(definition: Dictionary) -> bool:
	return str(definition.get("kind", "")) == "equipment"


func _is_actionable(definition: Dictionary) -> bool:
	return _is_usable(definition) or _is_equippable(definition)


func _short_name(display_name: String) -> String:
	var first := display_name.split(" ", false)[0] if not display_name.is_empty() else ""
	if first.length() > 9:
		return first.substr(0, 8) + "…"
	return first


func _on_cell_pressed(slot: int) -> void:
	# Fail-closed: nada que hacer si el personaje está muerto o el slot está fuera
	# de rango / vacío.
	if _is_dead:
		return
	if slot < 0 or slot >= _current_inventory.size():
		return
	var item_variant: Variant = _current_inventory[slot]
	if item_variant == null or typeof(item_variant) != TYPE_DICTIONARY:
		return
	var definition := GameplayCatalog.item(int(item_variant.get("vnum", 0)))
	# Usable tiene prioridad sobre equipable (un item pertenece a un único kind).
	if _is_usable(definition):
		use_item.emit(slot)
	elif _is_equippable(definition):
		equip_item.emit(slot)
