extends SceneTree
# Verifica el contrato de la VENTANA DE MENSAJERO / lista de amigos (MessengerWindow sobre
# LegacyBoard con el catálogo de assets legacy real). Todas las cotas salen de la fuente
# canónica client-0.4.1/bin/pack (+ EterPythonLib/PythonWindow.cpp para los align):
# - el board mide 170x300 (uiscript/uiscript/messengerwindow.py:27-28),
# - la lista arranca en y=40 con filas de 20px (root/uimessenger.py:315/467) y hay dos
#   grupos canónicos abiertos (Amigos/Gremio, __AddGroup uimessenger.py:471-480), cada uno
#   con un item "Lista vacía" debajo (uimessenger.py:614-617) => 4 filas,
# - cada item va en x=20 (grupo, stepWidth 0) con el icono en (0,0) y el texto en (20,2),
# - la barra de scroll (align-right x=27) queda en left=170-27=143, y=40, 15x100,
# - los cuatro botones (AddFriend/Whisper/Remove/Guild) van en y=30 vertical-bottom
#   (top=300-30=270) con horizontal-center y paso 40 desde -60 (messengerwindow.py:3-4),
#   cada uno 21x18 e INERTE (deshabilitado, sin backend de mensajería),
# - show/hide funcionan y render() con un OnlineClientState real no rompe y es idempotente.

const MessengerWindow = preload("res://client/online/ui/windows/messenger_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_MESSENGER_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("MESSENGER_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_MESSENGER_WINDOW_TEST_FAILED checks=%d failures=%d" % [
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
	var window := MessengerWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Geometría canónica del board (messengerwindow.py:27-28: 170x300).
	_check(window.size == Vector2(170.0, 300.0), "la ventana usa el board de mensajero 170x300")

	# 2) Lista: dos grupos canónicos (Amigos/Gremio) + un "Lista vacía" por grupo = 4 filas.
	_check(window.group_row_count() == 2, "hay 2 grupos canónicos (Amigos/Gremio, __AddGroup)")
	_check(window.list_row_count() == 4, "la lista tiene 4 filas (2 grupos abiertos + 2 vacías)")

	# 3) Cotas de la lista: primera fila en (20,40), paso 20; icono de grupo 15x15 en (0,0).
	var group0: Control = window._group_rows[0]
	_check(group0.position == Vector2(20.0, 40.0), "el primer grupo arranca en (20,40) = START_POSITION")
	var group1: Control = window._group_rows[1]
	_check(group1.position == Vector2(20.0, 80.0), "el segundo grupo va en (20,80) = 2 filas de 20px")
	var icon := group0.get_node("OpenIcon") as ColorRect
	_check(icon != null and icon.position == Vector2.ZERO, "el icono open/close va en (0,0) del item")
	_check(icon != null and icon.size == Vector2(15.0, 15.0), "el icono de grupo mide 15x15")
	# Las filas "vacías" intercaladas (índices 1 y 3): en (20,60) y (20,100).
	_check(
		window._list_rows[1].position == Vector2(20.0, 60.0),
		"la fila 'Lista vacía' del grupo 1 va en (20,60)",
	)
	_check(
		window._list_rows[3].position == Vector2(20.0, 100.0),
		"la fila 'Lista vacía' del grupo 2 va en (20,100)",
	)

	# 4) Barra de scroll: align-right x=27 -> left=170-27=143, y=40, 15x100.
	_check(window._scrollbar.position == Vector2(143.0, 40.0), "la barra de scroll va en (143,40) (align-right x=27)")
	_check(window._scrollbar.size == Vector2(15.0, 100.0), "la barra de scroll mide 15x100")

	# 5) Cuatro botones inferiores INERTES, en sus cotas canónicas (top=270, paso 40).
	_check(window.button_count() == 4, "hay 4 botones (AddFriend/Whisper/Remove/Guild)")
	var btn0: Button = window._buttons[0]
	_check(
		btn0.position == Vector2(14.5, 270.0),
		"el primer botón va en (14.5,270): center left=85-10.5-60, bottom top=300-30",
	)
	_check(btn0.size == Vector2(21.0, 18.0), "cada botón mide 21x18")
	_check(
		window._buttons[3].position == Vector2(134.5, 270.0),
		"el cuarto botón va en (134.5,270): paso 40 desde -60 (=>+60)",
	)
	var all_disabled := true
	for button: Button in window._buttons:
		if not button.disabled:
			all_disabled = false
			break
	_check(all_disabled, "los 4 botones van inertes (deshabilitados) sin backend de mensajería")

	# 6) show/hide: la ventana arranca oculta (LegacyBoard) y responde al toggle.
	_check(not window.visible, "la ventana arranca oculta")
	window.show_window()
	_check(window.visible, "show_window muestra la ventana")
	window.hide_window()
	_check(not window.visible, "hide_window oculta la ventana")

	# 7) render() con un OnlineClientState real no rompe y es idempotente.
	var state := OnlineClientState.new()
	window.render(state)
	window.render(state)
	_check(window.list_row_count() == 4, "render idempotente: siguen las 4 filas")
	# render() fail-closed: un estado nulo no debe romper ni pintar nada.
	window.render(null)
	_check(window.list_row_count() == 4, "render(null) es inocuo (fail-closed)")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
