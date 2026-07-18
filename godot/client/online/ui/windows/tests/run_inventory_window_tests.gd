extends SceneTree
# Verifica el contrato de la ventana de INVENTARIO recompuesta 1:1 (InventoryWindow
# sobre LegacyBoard con el catálogo de assets legacy real):
# - la ventana mide 176x565 y expone la rejilla ItemSlot de 45 celdas por página,
# - render() pinta el item en su celda (inicial del nombre + cantidad, tooltip),
# - el oro se muestra en el Money_Slot,
# - pulsar una celda usable emite use_item(slot) y una equipable equip_item(slot),
# - pulsar un slot de equipo ocupado emite unequip_item(clave),
# - render() con inventario vacío es fail-closed (no crashea) e idempotente,
# - un inventario de tamaño incorrecto no crashea.

const InventoryWindow = preload("res://client/online/ui/windows/inventory_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_INVENTORY_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("INVENTORY_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_INVENTORY_WINDOW_TEST_FAILED checks=%d failures=%d" % [
		_checks, _failures.size(),
	])
	quit(1)


func _run() -> void:
	var catalog := Catalog.load_catalog(Catalog.default_root())
	if not bool(catalog.ok):
		_failures.append("catálogo UI no carga: %s" % str(catalog.get("code", "")))
		return

	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := InventoryWindow.new(catalog.textures)
	layer.add_child(window)

	# Estado de prueba: poción roja (consumible, apilable) en el slot 0, espada
	# (equipo) en el slot 1, espada equipada en el arma, y 1234 de oro.
	var state := OnlineClientState.new()
	state.gold = 1234
	state.inventory[0] = {"instance_id": 1, "vnum": 27001, "count": 3}
	state.inventory[1] = {"instance_id": 2, "vnum": 10, "count": 1}
	state.equipment = {"weapon": {"instance_id": 2, "vnum": 10}, "body": null}

	# Captura de señales emitidas.
	var used: Array[int] = []
	var equipped: Array[int] = []
	var unequipped: Array[String] = []
	window.use_item.connect(func(slot: int) -> void: used.append(slot))
	window.equip_item.connect(func(slot: int) -> void: equipped.append(slot))
	window.unequip_item.connect(func(key: String) -> void: unequipped.append(key))

	window.render(state)

	# 1) La ventana conserva el tamaño canónico y la rejilla de 45 celdas.
	_check(window.size == Vector2(176.0, 565.0), "la ventana mide 176x565")
	_check(window._item_cells.size() == 45, "la rejilla ItemSlot expone 45 celdas por página")

	# 2) La celda con item apilable pinta la inicial y la cantidad, con tooltip.
	var potion_cell: Button = window._item_cells[0]
	var potion_label := potion_cell.get_node("Content") as Label
	var potion_icon := potion_cell.get_node("Icon") as TextureRect
	# El item se representa con su icono real si existe (item_icon_<vnum>), o con
	# la inicial del nombre como respaldo.
	_check(
		potion_icon.visible or not potion_label.text.is_empty(),
		"la celda con item muestra icono o inicial"
	)
	_check(potion_label.text.contains("3"), "la celda apilable muestra la cantidad")
	_check(
		potion_cell.tooltip_text.contains("Poción Roja (P)"),
		"el tooltip muestra el nombre completo del consumible"
	)
	_check(potion_cell.tooltip_text.contains("x3"), "el tooltip muestra la cantidad")
	_check(not potion_cell.disabled, "la celda usable está habilitada con el personaje vivo")

	# 3) La celda con item equipable muestra su inicial y tooltip.
	var sword_cell: Button = window._item_cells[1]
	var sword_label := sword_cell.get_node("Content") as Label
	var sword_icon := sword_cell.get_node("Icon") as TextureRect
	_check(
		sword_icon.visible or sword_label.text.contains("E"),
		"la celda equipable muestra icono o inicial (Espada)"
	)
	_check(
		sword_cell.tooltip_text.contains("Espada +0"),
		"el tooltip muestra el nombre completo del equipo"
	)

	# 4) El oro se muestra en el Money_Slot.
	_check(window._gold_label.text.contains("1234"), "la ventana muestra el oro")

	# 5) El paperdoll pinta el arma equipada.
	var weapon_slot: Button = window._equipment_cells["weapon"]
	_check(
		(weapon_slot.get_node("Icon") as TextureRect).visible
		or not (weapon_slot.get_node("Content") as Label).text.is_empty(),
		"el slot de arma pinta el item equipado (icono o inicial)"
	)

	# 6) Pulsar la celda usable emite use_item(0) y nada más.
	potion_cell.pressed.emit()
	_check(used.size() == 1 and used[0] == 0, "pulsar la celda usable emite use_item(0)")
	_check(equipped.is_empty(), "una celda usable no emite equip_item")

	# 7) Pulsar la celda equipable emite equip_item(1).
	sword_cell.pressed.emit()
	_check(equipped.size() == 1 and equipped[0] == 1, "pulsar la celda equipable emite equip_item(1)")
	_check(used.size() == 1, "una celda equipable no emite use_item")

	# 8) Pulsar el slot de arma equipado emite unequip_item("weapon").
	weapon_slot.pressed.emit()
	_check(
		unequipped.size() == 1 and unequipped[0] == "weapon",
		"pulsar el arma equipada emite unequip_item(weapon)"
	)

	# 9) Pulsar una celda vacía no emite nada (fail-closed).
	window._item_cells[5].pressed.emit()
	_check(
		used.size() == 1 and equipped.size() == 1 and unequipped.size() == 1,
		"pulsar una celda vacía no emite señales"
	)

	# 10) render() con inventario vacío no crashea y limpia las celdas.
	var empty_state := OnlineClientState.new()
	empty_state.gold = 0
	window.render(empty_state)
	_check(
		(window._item_cells[0].get_node("Content") as Label).text.is_empty(),
		"render vacío limpia las celdas"
	)
	_check(window._item_cells[0].disabled, "las celdas vacías quedan deshabilitadas")
	_check(window._gold_label.text.contains("0"), "render vacío actualiza el oro")

	# 11) Pulsar tras el render vacío tampoco emite (el estado se refrescó).
	window._item_cells[0].pressed.emit()
	_check(
		used.size() == 1 and equipped.size() == 1,
		"pulsar tras vaciar el inventario no emite señales"
	)

	# 12) Fail-closed extra: un inventario de tamaño incorrecto no crashea.
	var short_state := OnlineClientState.new()
	short_state.inventory = [{"instance_id": 9, "vnum": 27001, "count": 1}]
	window.render(short_state)
	_check(
		(window._item_cells[0].get_node("Icon") as TextureRect).visible
		or not (window._item_cells[0].get_node("Content") as Label).text.is_empty(),
		"render tolera inventario más corto que la página"
	)
	_check(
		(window._item_cells[44].get_node("Content") as Label).text.is_empty(),
		"las celdas sin dato quedan vacías"
	)

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
