extends SceneTree
# Verifica el contrato de la VENTANA DE GREMIO (GuildWindow sobre LegacyBoard con el catálogo
# de assets legacy real). Todas las cotas salen de la fuente canónica client-0.4.1/bin/pack:
# - el board mide 376x356 (uiscript/uiscript/guildwindow.py:13-14),
# - hay 6 páginas/pestañas (guildwindow.py:119-178 Tab_Button_01..06; mapeo a página en
#   root/uiguild.py:890-905) con la BASE_INFO deshabilitada (uiguild.py:950),
# - la página inicial es GUILD_INFO y el board se retitula con el nombre de la página activa
#   (uiguild.py:957 + SelectPage uiguild.py:1440),
# - la página MEMBER lleva 13 filas de miembro (MEMBER_LINE_COUNT, uiguild.py:712),
# - la página GRADE lleva 15 filas de rango (xrange(15), uiguild.py:1280),
# - la página SKILL lleva 3 rejillas 9 / 9 / 9x2 = 36 slots (guildwindow_guildskillpage.py),
# - la página GUILD_INFO (variante EU) lleva 6 ranuras de gremio enemigo (guildinfopage_eu.py),
# - todos los botones van INERTES (deshabilitados: no existe el sistema de gremios),
# - conmutar de pestaña muestra la página elegida y cambia el título del board,
# - show/hide funcionan y render() con un OnlineClientState real no rompe y es idempotente.

const GuildWindow = preload("res://client/online/ui/windows/guild_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_GUILD_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("GUILD_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_GUILD_WINDOW_TEST_FAILED checks=%d failures=%d" % [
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
	var window := GuildWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Geometría canónica del board (guildwindow.py:13-14: 376x356).
	_check(window.size == Vector2(376.0, 356.0), "la ventana usa el board de gremio 376x356")

	# 2) 6 páginas y 6 pestañas (guildwindow.py:119-178 / uiguild.py:890-905).
	_check(window.page_count() == 6, "hay 6 páginas de gremio")
	_check(window.tab_count() == 6, "hay 6 pestañas de gremio")

	# 3) Página inicial GUILD_INFO (uiguild.py:957) y título del board retitulado.
	_check(window.active_page_key() == "GUILD_INFO", "la página inicial es GUILD_INFO")
	_check(window.page_visible("GUILD_INFO"), "la página GUILD_INFO arranca visible")
	_check(
		window._title_label.text == "Información de Gremio",
		"el board se titula con el nombre de la página activa (Información de Gremio)",
	)

	# 4) BASE_INFO deshabilitada (uiguild.py:950); el resto de pestañas activas.
	_check(not window.is_tab_enabled("BASE_INFO"), "la pestaña BASE_INFO va deshabilitada")
	for enabled_key in ["GUILD_INFO", "BOARD", "MEMBER", "SKILL", "GRADE"]:
		_check(window.is_tab_enabled(enabled_key), "la pestaña %s va habilitada" % enabled_key)

	# 5) Recuentos canónicos por página.
	_check(window.member_row_count() == 13, "la página MEMBER lleva 13 filas (MEMBER_LINE_COUNT)")
	_check(window.grade_row_count() == 15, "la página GRADE lleva 15 filas de rango (xrange(15))")
	_check(window.skill_passive_count() == 9, "la rejilla Pasivo lleva 9 slots")
	_check(window.skill_active_count() == 9, "la rejilla Activo lleva 9 slots")
	_check(window.skill_affect_count() == 18, "la rejilla Estado lleva 9x2=18 slots")
	_check(window.skill_slot_count() == 36, "la página SKILL suma 36 slots (9+9+18)")
	_check(window.enemy_guild_slot_count() == 6, "la página GUILD_INFO lleva 6 ranuras de gremio enemigo")

	# 6) Conmutación de página: al seleccionar GRADE se muestra su marco, se oculta el previo
	#    y el board se retitula (SelectPage, uiguild.py:1422-1440).
	window.select_page("GRADE")
	_check(window.active_page_key() == "GRADE", "select_page conmuta a GRADE")
	_check(window.page_visible("GRADE"), "la página GRADE queda visible tras conmutar")
	_check(not window.page_visible("GUILD_INFO"), "la página GUILD_INFO queda oculta tras conmutar")
	_check(
		window._title_label.text == "Administración Derechos",
		"el board se retitula al conmutar de pestaña (Administración Derechos)",
	)
	# Volver a la página inicial para el resto de comprobaciones.
	window.select_page("GUILD_INFO")
	_check(window.page_visible("GUILD_INFO"), "select_page vuelve a GUILD_INFO")

	# 7) Todos los botones van INERTES (deshabilitados) sin backend de gremio.
	_check(window.button_count() > 0, "hay botones canónicos en las páginas")
	var all_disabled := true
	for button: Button in window._buttons:
		if not button.disabled:
			all_disabled = false
			break
	_check(all_disabled, "todos los botones van inertes (deshabilitados)")
	_check(not GuildWindow.GUILD_SYSTEM_AVAILABLE, "el sistema de gremios se declara inerte")

	# 8) show/hide: la ventana arranca oculta (LegacyBoard) y responde al toggle.
	_check(not window.visible, "la ventana arranca oculta")
	window.show_window()
	_check(window.visible, "show_window muestra la ventana")
	window.hide_window()
	_check(not window.visible, "hide_window oculta la ventana")

	# 9) render() con un OnlineClientState real no rompe y es idempotente.
	var state := OnlineClientState.new()
	window.render(state)
	window.render(state)
	_check(window.member_row_count() == 13, "render idempotente: siguen las 13 filas de miembro")
	# render() fail-closed: un estado nulo no debe romper ni pintar nada.
	window.render(null)
	_check(window.grade_row_count() == 15, "render(null) es inocuo (fail-closed)")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
