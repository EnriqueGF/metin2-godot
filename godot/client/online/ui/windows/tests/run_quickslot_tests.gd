extends SceneTree
# Verifica el contrato del CINTURÓN de quickslots del taskbar (LegacyWorldTaskbar),
# reconstruido desde el cliente 0.4.1:
# - la barra expone 8 huecos interactivos (taskbar.py:354-409, quick_slot_1 con
#   start_index 0 + quick_slot_2 con start_index 4),
# - asignar un consumible (dato de arrastre {instance_id,vnum}, gesto canónico de
#   uitaskbar.py:829-852 AddQuickSlot) pinta el hueco con el ítem (inicial/cantidad +
#   tooltip) y oculta el glifo de la tecla,
# - usar el hueco por índice emite use_item con el slot de inventario que contiene el
#   ítem, siguiendo la referencia ESTABLE por instance_id aunque el ítem cambie de
#   slot (uitaskbar.py:863-866 -> game.py:501-508 RequestUseLocalQuickSlot),
# - fail-closed: ítem ausente, hueco vacío, ítem no consumible, personaje muerto o
#   índice fuera de rango NO emiten,
# - extremo EMISOR: la celda del inventario sólo ofrece el dato de arrastre para
#   consumibles (inventory_window.gd DraggableSlotButton).

const LegacyWorldTaskbar = preload("res://client/online/ui/world/world_taskbar.gd")
const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")
const InventoryWindow = preload("res://client/online/ui/windows/inventory_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _initialize() -> void:
	# El taskbar construye su UI en _ready; se difiere el cuerpo para que add_child
	# dispare _ready con el árbol ya activo (mismo patrón que run_online_client_tests).
	call_deferred("_run_tests")


func _run_tests() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_QUICKSLOT_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("QUICKSLOT_TEST_FAILURE: %s" % failure)
	print("METIN2_QUICKSLOT_TEST_FAILED checks=%d failures=%d" % [
		_checks, _failures.size(),
	])
	quit(1)


func _run() -> void:
	var catalog := Catalog.load_catalog(Catalog.default_root())
	if not bool(catalog.ok):
		_failures.append("catálogo UI no carga: %s" % str(catalog.get("code", "")))
		return

	var kit := LegacyUiKit.new(catalog.textures)
	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var taskbar := LegacyWorldTaskbar.new(kit)
	layer.add_child(taskbar)

	var potion_vnum := GameplayCatalog.ITEM_RED_POTION_SMALL
	var sword_vnum := GameplayCatalog.ITEM_SWORD_PLUS_0

	# Captura de use_item emitido por el cinturón.
	var used: Array[int] = []
	taskbar.use_item_requested.connect(func(slot: int) -> void: used.append(slot))

	# Estado: poción (consumible, apilable) en el slot 0 y espada (equipo) en el 1.
	var state := OnlineClientState.new()
	state.inventory[0] = {"instance_id": 1, "vnum": potion_vnum, "count": 3}
	state.inventory[1] = {"instance_id": 2, "vnum": sword_vnum, "count": 1}
	taskbar.render(state)

	# 1) La barra expone 8 huecos.
	_check(taskbar._quickslot_cells.size() == 8, "el cinturón expone 8 huecos")

	var cell0 = taskbar._quickslot_cells[0]
	var cell0_content := cell0.get_node("Content") as Label
	var cell0_key := cell0.get_node("KeyGlyph") as TextureRect
	var cell0_icon := cell0.get_node("Icon") as TextureRect

	# 2) Hueco vacío: muestra el glifo de la tecla, sin ítem.
	_check(cell0_key.visible, "hueco vacío muestra el glifo de la tecla")
	_check(cell0_content.text.is_empty(), "hueco vacío no muestra ítem")

	# 3) Contrato del dato de arrastre: _can_drop_data acepta el marcador y rechaza lo
	# ajeno (extremo receptor del drag-and-drop nativo).
	var payload := {"kind": "quickslot_assignment", "instance_id": 1, "vnum": potion_vnum}
	_check(cell0._can_drop_data(Vector2.ZERO, payload), "el hueco acepta el dato de arrastre de un ítem")
	_check(not cell0._can_drop_data(Vector2.ZERO, {"kind": "otro"}), "el hueco rechaza datos ajenos")

	# 4) Asignar el consumible (por la misma vía que el drop) pinta el hueco.
	cell0._drop_data(Vector2.ZERO, payload)
	_check(not cell0_key.visible, "asignar un ítem oculta el glifo de la tecla")
	_check(
		cell0_content.text.contains("P") or cell0_icon.visible,
		"el hueco pinta el ítem (icono o inicial)"
	)
	_check(cell0_content.text.contains("3"), "el hueco pinta la cantidad apilada")
	_check(cell0.tooltip_text.contains("Poción"), "el tooltip del hueco muestra el nombre del ítem")

	# 5) Usar el hueco emite use_item sobre el slot que contiene el ítem (0).
	taskbar.use_quickslot(0)
	_check(used.size() == 1 and used[0] == 0, "usar el hueco emite use_item(0)")

	# 6) Referencia ESTABLE: si el ítem se mueve de slot, el hueco lo sigue por
	# instance_id, no por posición.
	state.inventory[0] = null
	state.inventory[5] = {"instance_id": 1, "vnum": potion_vnum, "count": 2}
	taskbar.render(state)
	taskbar.use_quickslot(0)
	_check(used.size() == 2 and used[1] == 5, "el hueco sigue el ítem al slot 5 (referencia estable)")
	_check(cell0_content.text.contains("2"), "el hueco repinta la cantidad tras moverse el ítem")

	# 7) No-consumible: no se puede asignar (fail-closed, paridad con
	# canAddQuickSlot/CanAddToQuickSlotItem).
	taskbar.assign_quickslot(1, {"instance_id": 2, "vnum": sword_vnum})
	_check(taskbar._quickslot_refs[1] == null, "un ítem no consumible no se asigna a un quickslot")
	taskbar.use_quickslot(1)
	_check(used.size() == 2, "un hueco sin asignación no emite use_item")

	# 8) Ítem ausente: fail-closed en pintura y en uso.
	state.inventory[5] = null
	taskbar.render(state)
	_check(cell0_key.visible, "si el ítem desaparece el hueco vuelve a mostrar el glifo")
	_check(cell0_content.text.is_empty(), "si el ítem desaparece el hueco se vacía")
	taskbar.use_quickslot(0)
	_check(used.size() == 2, "usar un hueco cuyo ítem ya no está no emite (fail-closed)")

	# 9) Índice fuera de rango: sin emisión ni crash.
	taskbar.use_quickslot(8)
	taskbar.use_quickslot(-1)
	_check(used.size() == 2, "un índice fuera de rango no emite")

	# 10) Personaje muerto: aunque el ítem esté presente, no se usa.
	var dead_state := OnlineClientState.new()
	dead_state.inventory[0] = {"instance_id": 1, "vnum": potion_vnum, "count": 3}
	taskbar.render(dead_state)
	_check(not cell0_key.visible, "el hueco vuelve a pintar el ítem cuando reaparece (mismo instance_id)")
	dead_state.is_dead = true
	taskbar.render(dead_state)
	taskbar.use_quickslot(0)
	_check(used.size() == 2, "muerto no se usa el quickslot (fail-closed)")

	# 11) Extremo EMISOR: la celda del inventario ofrece el dato de arrastre sólo para
	# consumibles (inventory_window.gd DraggableSlotButton).
	var inv := InventoryWindow.new(catalog.textures)
	layer.add_child(inv)
	var inv_state := OnlineClientState.new()
	inv_state.inventory[0] = {"instance_id": 7, "vnum": potion_vnum, "count": 5}
	inv_state.inventory[1] = {"instance_id": 8, "vnum": sword_vnum, "count": 1}
	inv.render(inv_state)
	var potion_inv_cell = inv._item_cells[0]
	var sword_inv_cell = inv._item_cells[1]
	_check(
		str(potion_inv_cell.drag_payload.get("kind", "")) == "quickslot_assignment",
		"la celda de un consumible ofrece el dato de arrastre",
	)
	_check(
		int(potion_inv_cell.drag_payload.get("instance_id", 0)) == 7,
		"el dato de arrastre lleva el instance_id del ítem",
	)
	_check(
		int(potion_inv_cell.drag_payload.get("vnum", 0)) == potion_vnum,
		"el dato de arrastre lleva el vnum del ítem",
	)
	_check(
		sword_inv_cell.drag_payload.is_empty(),
		"la celda de un equipo no ofrece dato de arrastre",
	)

	inv.free()
	taskbar.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
