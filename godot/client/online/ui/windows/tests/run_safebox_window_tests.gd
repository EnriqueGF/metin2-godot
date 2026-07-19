extends SceneTree
# Verifica el contrato de la VENTANA DE ALMACÉN (SafeboxWindow sobre LegacyBoard con el
# catálogo de assets legacy real). Las cotas salen de la fuente canónica
# client-0.4.1/bin/pack: uiscript/uiscript/safeboxwindow.py + root/uisafebox.py +
# PythonSafeBox.h:
# - el board de una página completa mide 176 x (130 + 32*9) = 176x418 (uisafebox.py:363-365),
# - la rejilla wndItem arranca en (8,35) (uisafebox.py:246) con 5x9 = 45 celdas 32x32
#   (SAFEBOX_SLOT_X_COUNT=5, SAFEBOX_SLOT_Y_COUNT=9, PythonSafeBox.h:8-9; ArrangeSlot
#   uisafebox.py:359),
# - el paso de la rejilla es 32 (celda [0,1] a +32 en x, celda [1,0] a +32 en y),
# - hay 3 pestañas de página (máximo canónico, uisafebox.py:354) centradas: la I en x=10,
#   la II en x=62 y la III en x=114 (paso 52, align center sobre 176), arriba en y=333
#   (= 418 - 85, vertical align bottom, uisafebox.py:327),
# - la pestaña I va seleccionada e inerte (sin backend de almacén),
# - los slots van VACÍOS (sin sistema de almacén): el Icon de cada celda está oculto y NO
#   se inventan ítems guardados,
# - render() alimentado con un OnlineClientState real no rompe y es idempotente.

const SafeboxWindow = preload("res://client/online/ui/windows/safebox_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_SAFEBOX_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("SAFEBOX_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_SAFEBOX_WINDOW_TEST_FAILED checks=%d failures=%d" % [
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
	var window := SafeboxWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Geometría canónica del board de una página (uisafebox.py:363-365: 176x418).
	_check(window.size == Vector2(176.0, 418.0), "la ventana usa el board de una página 176x418")

	# 2) Rejilla del almacén: 45 celdas 5x9 32x32 en (8,35) (PythonSafeBox.h:8-9; uisafebox.py:246,359).
	_check(window.item_slot_count() == 45, "hay 45 celdas de almacén (5x9 = SAFEBOX_PAGE_SIZE)")
	var slot0: Control = window._item_slots[0]
	_check(slot0.position == Vector2(8.0, 35.0), "el primer slot arranca en (8,35) = wndItem.SetPosition")
	_check(slot0.size == Vector2(32.0, 32.0), "cada celda de almacén mide 32x32")
	_check(
		window._item_slots[1].position == Vector2(40.0, 35.0),
		"el paso horizontal de la rejilla es 32 (celda [0,1] en 8+32)",
	)
	_check(
		window._item_slots[5].position == Vector2(8.0, 67.0),
		"el paso vertical de la rejilla es 32 (celda [1,0] en 35+32)",
	)

	# 3) Pestañas de página (máximo canónico 3), centradas y ancladas al fondo.
	_check(window.page_tab_count() == 3, "hay 3 pestañas de página (máximo min(3,...), uisafebox.py:354)")
	_check(
		window._page_tabs[0].position == Vector2(10.0, 333.0),
		"la pestaña I arranca en (10,333) = center(176,52) + pos(-52), y = 418-85",
	)
	_check(
		window._page_tabs[1].position == Vector2(62.0, 333.0),
		"la pestaña II en x=62 (paso 52)",
	)
	_check(
		window._page_tabs[2].position == Vector2(114.0, 333.0),
		"la pestaña III en x=114 (paso 52)",
	)
	_check(window._page_tabs[0].button_pressed, "la pestaña I va seleccionada (Down)")

	# 4) Botones inferiores: Cerrar cierra (acción de UI) y Cambiar contraseña va inerte.
	_check(window._exit_button != null, "existe el botón Cerrar")
	_check(window._change_password_button != null, "existe el botón Cambiar contraseña")
	_check(
		window._change_password_button.disabled,
		"Cambiar contraseña va inerte (deshabilitado) sin backend de almacén",
	)
	# Cerrar oculta la ventana (acción de pura UI, faithful sin backend).
	window.show_window()
	_check(window.visible, "show_window muestra la ventana")
	window._exit_button.pressed.emit()
	_check(not window.visible, "el botón Cerrar oculta la ventana")

	# 5) Slots VACÍOS hasta el sistema de almacén: sin iconos inventados.
	var empty_icons := true
	for cell: Control in window._item_slots:
		var icon := cell.get_node("Icon") as TextureRect
		if icon == null or icon.visible or icon.texture != null:
			empty_icons = false
			break
	_check(empty_icons, "todas las celdas van vacías (Icon oculto, sin textura)")

	# 6) render() con un OnlineClientState real no rompe y es idempotente.
	var state := OnlineClientState.new()
	window.render(state)
	window.render(state)
	_check(window.item_slot_count() == 45, "render idempotente: siguen las 45 celdas")
	# render() fail-closed: un estado nulo no debe romper ni pintar nada.
	window.render(null)
	_check(window.item_slot_count() == 45, "render(null) es inocuo (fail-closed)")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
