extends SceneTree
# Verifica el contrato de la ventana de INVENTARIO (InventoryWindow):
# - rejilla de 16 celdas sobre CanvasLayer,
# - render() pinta nombre/cantidad de los items desde GameplayCatalog,
# - pulsar una celda usable emite use_item(slot) y una equipable equip_item(slot),
# - render() con inventario vacío es fail-closed (no crashea) e idempotente.

const InventoryWindow = preload("res://client/online/ui/windows/inventory_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")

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
	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := InventoryWindow.new()
	layer.add_child(window)

	# Estado de prueba: poción roja (consumible, apilable) en el slot 0 y espada
	# (equipo) en el slot 1. El resto de slots vacíos.
	var state := OnlineClientState.new()
	state.gold = 1234
	state.inventory[0] = {"instance_id": 1, "vnum": 27001, "count": 3}
	state.inventory[1] = {"instance_id": 2, "vnum": 10, "count": 1}

	# Captura de señales emitidas.
	var used: Array[int] = []
	var equipped: Array[int] = []
	window.use_item.connect(func(slot: int) -> void: used.append(slot))
	window.equip_item.connect(func(slot: int) -> void: equipped.append(slot))

	window.render(state)

	# 1) Existen exactamente 16 celdas.
	_check(window._cells.size() == 16, "la rejilla expone 16 celdas")

	# 2) La celda con item apilable muestra nombre y cantidad.
	var potion_cell: Button = window._cells[0]
	_check(not potion_cell.text.is_empty(), "la celda con item tiene texto")
	_check(potion_cell.text.contains("x3"), "la celda apilable muestra la cantidad x3")
	_check(
		potion_cell.tooltip_text.contains("Poción Roja (P)"),
		"el tooltip muestra el nombre completo del consumible"
	)
	_check(potion_cell.tooltip_text.contains("x3"), "el tooltip muestra la cantidad")
	_check(not potion_cell.disabled, "la celda usable está habilitada con el personaje vivo")

	# 3) La celda con item equipable muestra su nombre.
	var sword_cell: Button = window._cells[1]
	_check(sword_cell.text.contains("Espada"), "la celda equipable muestra el nombre")
	_check(
		sword_cell.tooltip_text.contains("Espada +0"),
		"el tooltip muestra el nombre completo del equipo"
	)

	# 4) El oro (yang) se muestra en la ventana.
	_check(window._gold_label.text.contains("1234"), "la ventana muestra el oro")

	# 5) Pulsar la celda usable emite use_item con el slot correcto.
	potion_cell.pressed.emit()
	_check(used.size() == 1 and used[0] == 0, "pulsar la celda usable emite use_item(0)")
	_check(equipped.is_empty(), "una celda usable no emite equip_item")

	# 6) Pulsar la celda equipable emite equip_item con el slot correcto.
	sword_cell.pressed.emit()
	_check(equipped.size() == 1 and equipped[0] == 1, "pulsar la celda equipable emite equip_item(1)")
	_check(used.size() == 1, "una celda equipable no emite use_item")

	# 7) Pulsar una celda vacía no emite nada (fail-closed).
	window._cells[5].pressed.emit()
	_check(
		used.size() == 1 and equipped.size() == 1,
		"pulsar una celda vacía no emite señales"
	)

	# 8) render() con inventario vacío no crashea y limpia las celdas (idempotente).
	var empty_state := OnlineClientState.new()
	empty_state.gold = 0
	window.render(empty_state)
	_check(window._cells[0].text.is_empty(), "render vacío limpia las celdas")
	_check(window._cells[0].disabled, "las celdas vacías quedan deshabilitadas")
	_check(window._gold_label.text.contains("0"), "render vacío actualiza el oro")

	# 9) Pulsar tras el render vacío tampoco emite (el estado se refrescó).
	window._cells[0].pressed.emit()
	_check(
		used.size() == 1 and equipped.size() == 1,
		"pulsar tras vaciar el inventario no emite señales"
	)

	# 10) Fail-closed extra: un inventario de tamaño incorrecto no crashea.
	var short_state := OnlineClientState.new()
	short_state.inventory = [{"instance_id": 9, "vnum": 27001, "count": 1}]
	window.render(short_state)
	_check(not window._cells[0].text.is_empty(), "render tolera inventario más corto de 16")
	_check(window._cells[15].text.is_empty(), "las celdas sin dato quedan vacías")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
