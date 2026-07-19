extends SceneTree
# Verifica el contrato del HUD DE GRUPO (PartyWindow: boards de miembro apilados, con el
# catálogo de assets legacy real). Todas las cotas salen de la fuente canónica
# client-0.4.1/bin/pack (+ server-0.4.1 para el máximo de miembros):
# - el cliente 0.4.1 NO tiene ventana de grupo con marco: el único layout es el board de
#   miembro uiscript/uiscript/partymemberinfoboard.py (106x36, frameless); el PartyWindow
#   (root/uiparty.py) apila uno por integrante -> aquí se recrea la CAPACIDAD canónica,
# - PARTY_MAX_MEMBER = 8 (server-0.4.1/src/game/src/party.h:11) => 8 boards,
# - los boards se apilan a paso 38 = height+2 (uiparty.py:704),
# - cada board: StateButton (0,0) 22x36 inerte, NameSlot (22,0) 84x17, Gauge (22,17) w=84,
#   y 9 afecciones 12x12 en y=24 (partymemberinfoboard.py),
# - las afecciones van ocultas (inerte, sin sistema de grupo) y el board no es un LegacyBoard,
# - show/hide funcionan y render() con un OnlineClientState real no rompe y es idempotente.

const PartyWindow = preload("res://client/online/ui/windows/party_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_PARTY_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("PARTY_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_PARTY_WINDOW_TEST_FAILED checks=%d failures=%d" % [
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
	var window := PartyWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Nº de boards = PARTY_MAX_MEMBER = 8 (party.h:11), apilados a paso 38.
	_check(window.member_board_count() == 8, "hay 8 boards de miembro (PARTY_MAX_MEMBER)")
	var board0: Control = window.member_board(0)
	var board1: Control = window.member_board(1)
	_check(board0.position == Vector2.ZERO, "el primer board va en (0,0)")
	_check(board1.position == Vector2(0.0, 38.0), "el segundo board va en (0,38) = height+2")
	_check(window.member_board(2).position == Vector2(0.0, 76.0), "el tercer board va en (0,76) = 2*38")

	# 2) Geometría del board de miembro (partymemberinfoboard.py:11-13: 106x36).
	_check(board0.size == Vector2(106.0, 36.0), "cada board de miembro mide 106x36")

	# 3) Botón de estado (0,0) 22x36 inerte.
	var state_button := board0.get_node("StateButton") as Button
	_check(state_button != null, "existe el botón de estado del miembro")
	_check(state_button != null and state_button.position == Vector2.ZERO, "el botón de estado va en (0,0)")
	_check(state_button != null and state_button.size == Vector2(22.0, 36.0), "el botón de estado mide 22x36")
	_check(state_button != null and state_button.disabled, "el botón de estado va inerte (deshabilitado)")

	# 4) Barra de nombre (22,0) 84x17 con NamePrint.
	var name_bar := board0.get_node("NameSlot") as ColorRect
	_check(name_bar != null, "existe la barra de nombre (NameSlot)")
	_check(name_bar != null and name_bar.position == Vector2(22.0, 0.0), "la barra de nombre va en (22,0)")
	_check(name_bar != null and name_bar.size == Vector2(84.0, 17.0), "la barra de nombre mide 84x17")
	_check(name_bar != null and name_bar.get_node("NamePrint") is Label, "la barra de nombre lleva NamePrint")

	# 5) Gauge de vida (22,17) width=84.
	var gauge := board0.get_node("Gauge") as ColorRect
	_check(gauge != null, "existe el gauge de vida")
	_check(gauge != null and gauge.position == Vector2(22.0, 17.0), "el gauge de vida va en (22,17)")
	_check(gauge != null and gauge.size.x == 84.0, "el gauge de vida mide 84 de ancho")

	# 6) Nueve afecciones 12x12 en y=24, ocultas (inerte). Cotas de un par de ellas.
	_check(window.affect_icon_count() == 9, "hay 9 iconos de afección por board")
	var affect_exp := board0.get_node("Affect_Experience") as ColorRect
	_check(affect_exp != null and affect_exp.position == Vector2(22.0, 24.0), "Experience va en (22,24)")
	_check(affect_exp != null and affect_exp.size == Vector2(12.0, 12.0), "cada afección mide 12x12")
	var affect_area := board0.get_node("Affect_IncreaseArea200") as ColorRect
	_check(affect_area != null and affect_area.position == Vector2(94.0, 24.0), "IncreaseArea200 va en (94,24)")
	var all_hidden := true
	for child: Node in board0.get_children():
		if child is ColorRect and str(child.name).begins_with("Affect_") and (child as ColorRect).visible:
			all_hidden = false
			break
	_check(all_hidden, "todas las afecciones van ocultas (inerte, sin sistema de grupo)")

	# 7) show/hide: arranca oculto y responde al toggle (sin marco propio de LegacyBoard).
	_check(not window.visible, "el HUD de grupo arranca oculto")
	window.toggle_window()
	_check(window.visible, "toggle_window muestra el HUD de grupo")
	window.toggle_window()
	_check(not window.visible, "toggle_window vuelve a ocultarlo")

	# 8) render() con un OnlineClientState real no rompe y es idempotente.
	var state := OnlineClientState.new()
	window.render(state)
	window.render(state)
	_check(window.member_board_count() == 8, "render idempotente: siguen los 8 boards")
	# render() fail-closed: un estado nulo no debe romper ni pintar nada.
	window.render(null)
	_check(window.member_board_count() == 8, "render(null) es inocuo (fail-closed)")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
