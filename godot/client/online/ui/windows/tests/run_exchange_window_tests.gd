extends SceneTree
# Verifica el contrato de la VENTANA DE INTERCAMBIO (ExchangeWindow sobre LegacyBoard con
# el catálogo de assets legacy real). Todas las cotas salen de la fuente canónica
# client-0.4.1/bin/pack/uiscript/uiscript/exchangedialog.py (+ PythonExchange.h):
# - el board mide 282x167 (exchangedialog.py:26-27),
# - cada lado tiene una rejilla 4x3 = 12 celdas 32x32 (grid_table exchangedialog.py:82-87 /
#   168-173) = EXCHANGE_ITEM_MAX_NUM (PythonExchange.h:13),
# - el lado propio "Owner" (YO) va a la DERECHA en (144,33) y el ajeno "Target" a la
#   IZQUIERDA en (10,33) (exchangedialog.py:65-66 / 151-152),
# - el paso de la rejilla es 32 (celda [0,1] a +32 en x, celda [1,0] a +32 en y),
# - existe el botón "Aceptar" (sólo del lado propio) y va inerte/deshabilitado,
# - los slots van VACÍOS (sin backend de intercambio): el Icon de cada celda está oculto
#   y NO se inventan ítems ofertados,
# - render() alimentado con un OnlineClientState real no rompe y es idempotente.

const ExchangeWindow = preload("res://client/online/ui/windows/exchange_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_EXCHANGE_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("EXCHANGE_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_EXCHANGE_WINDOW_TEST_FAILED checks=%d failures=%d" % [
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
	var window := ExchangeWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Geometría canónica del board (exchangedialog.py:26-27: 282x167).
	_check(window.size == Vector2(282.0, 167.0), "la ventana usa el board de intercambio 282x167")

	# 2) Rejilla del lado propio (Owner, YO): 12 celdas 32x32 (exchangedialog.py:82-87).
	_check(window.owner_slot_count() == 12, "el lado propio tiene 12 celdas (4x3 = EXCHANGE_ITEM_MAX_NUM)")
	var owner0: Control = window._owner_slots[0]
	_check(owner0.position == Vector2(144.0, 33.0), "el primer slot propio arranca en (144,33) = Owner window")
	_check(owner0.size == Vector2(32.0, 32.0), "cada celda de intercambio mide 32x32")
	_check(
		window._owner_slots[1].position == Vector2(176.0, 33.0),
		"el paso horizontal de la rejilla es 32 (celda [0,1] en 144+32)",
	)
	_check(
		window._owner_slots[4].position == Vector2(144.0, 65.0),
		"el paso vertical de la rejilla es 32 (celda [1,0] en 33+32)",
	)

	# 3) Rejilla del lado ajeno (Target, EL OTRO): 12 celdas en (10,33) (exchangedialog.py:159-173).
	_check(window.target_slot_count() == 12, "el lado ajeno tiene 12 celdas (4x3)")
	var target0: Control = window._target_slots[0]
	_check(target0.position == Vector2(10.0, 33.0), "el primer slot ajeno arranca en (10,33) = Target window")

	# 4) Botón "Aceptar" (sólo lado propio) presente e inerte (sin backend de comercio).
	_check(window._accept_button != null, "existe el botón Aceptar del lado propio")
	_check(window._accept_button.disabled, "el botón Aceptar va inerte (deshabilitado) sin backend")

	# 5) Slots VACÍOS hasta el backend de intercambio: sin iconos inventados.
	var empty_icons := true
	for cell: Control in (window._owner_slots + window._target_slots):
		var icon := cell.get_node("Icon") as TextureRect
		if icon == null or icon.visible or icon.texture != null:
			empty_icons = false
			break
	_check(empty_icons, "todas las celdas van vacías (Icon oculto, sin textura)")

	# 6) render() con un OnlineClientState real no rompe y es idempotente.
	var state := OnlineClientState.new()
	window.render(state)
	window.render(state)
	_check(window.owner_slot_count() == 12, "render idempotente: siguen las 12 celdas propias")
	_check(window.target_slot_count() == 12, "render idempotente: siguen las 12 celdas ajenas")
	# render() fail-closed: un estado nulo no debe romper ni pintar nada.
	window.render(null)
	_check(window.owner_slot_count() == 12, "render(null) es inocuo (fail-closed)")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
