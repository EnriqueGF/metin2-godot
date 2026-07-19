extends SceneTree
# Verifica el contrato de CharacterWindow recompuesta 1:1 (pestaña STATUS del
# characterwindow.py original): la ventana mide 253×361; nivel, experiencia,
# PV/PE y los cuatro stats reflejan el estado; ATT/DEF coinciden con las fórmulas
# canónicas del GameplayCatalog; con puntos disponibles los "+" están habilitados
# y pulsar el "+" de STR emite distribute_stat("strength") con el nombre canónico;
# sin puntos los "+" quedan deshabilitados.
#
# Carga el catálogo real de texturas heredadas (mismo que consume el HUD) para
# instanciar la ventana tal como lo hará online_hud.gd: CharacterWindow.new(cat.textures).

const CharacterWindow = preload("res://client/online/ui/windows/character_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const LegacyUiAssetCatalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_CHARACTER_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("CHARACTER_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_CHARACTER_WINDOW_TEST_FAILED checks=%d failures=%d" % [
		_checks, _failures.size()
	])
	quit(1)


func _run() -> void:
	var catalog := LegacyUiAssetCatalog.load_catalog(LegacyUiAssetCatalog.default_root())
	_check(bool(catalog.get("ok", false)),
		"real UI catalog loads (code=%s)" % str(catalog.get("code", "")))
	var textures: Dictionary = catalog.get("textures", {})

	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := CharacterWindow.new(textures)
	layer.add_child(window)

	var state := _make_state()
	window.render(state)

	# Tamaño canónico de la ventana.
	_check(window.size == Vector2(253.0, 361.0), "window is 253x361")

	# Cabecera: nivel, exp actual y exp restante (for_next - actual).
	_check(window.get_level_value_label().text == "5", "level value == 5")
	_check(window.get_cur_exp_value_label().text == "120", "current exp value == 120")
	_check(window.get_rest_exp_value_label().text == "180", "rest exp value == 300-120")

	# PV/PE como ratio.
	_check(window.get_hp_value_label().text == "500/760", "HEL shows hp/max_hp")
	_check(window.get_sp_value_label().text == "100/260", "SP shows sp/max_sp")

	# Stats: HTH=vitality, INT=intelligence, STR=strength, DEX=dexterity.
	_check(window.get_stat_value_label("vitality").text == "7", "HTH value == vitality (7)")
	_check(window.get_stat_value_label("intelligence").text == "3", "INT value == intelligence (3)")
	_check(window.get_stat_value_label("strength").text == "10", "STR value == strength (10)")
	_check(window.get_stat_value_label("dexterity").text == "4", "DEX value == dexterity (4)")

	# Puntos disponibles.
	_check(window.get_points_value_label().text == "3", "available stat points == 3")

	# ATT/DEF calculados con las fórmulas canónicas del catálogo.
	var expected_att := GameplayCatalog.warrior_att_grade(5, 10)
	var expected_def := GameplayCatalog.player_def_grade(5, 7)
	_check(window.get_att_value_label().text == str(expected_att),
		"ATT matches warrior_att_grade (%d)" % expected_att)
	_check(window.get_def_value_label().text == str(expected_def),
		"DEF matches player_def_grade (%d)" % expected_def)

	# Con stat_points>0 los "+" están habilitados.
	_check(not window.get_stat_button("strength").disabled, "STR + enabled with points")
	_check(not window.get_stat_button("vitality").disabled, "HTH + enabled with points")
	_check(not window.get_stat_button("intelligence").disabled, "INT + enabled with points")
	_check(not window.get_stat_button("dexterity").disabled, "DEX + enabled with points")

	# Pulsar cada "+" emite distribute_stat con el nombre canónico correspondiente.
	var distributed: Array[String] = []
	window.distribute_stat.connect(func(stat_name: String) -> void: distributed.append(stat_name))
	window.get_stat_button("strength").pressed.emit()
	_check(distributed == ["strength"],
		"pressing STR + emits distribute_stat(\"strength\")")
	window.get_stat_button("vitality").pressed.emit()
	window.get_stat_button("intelligence").pressed.emit()
	window.get_stat_button("dexterity").pressed.emit()
	_check(distributed == ["strength", "vitality", "intelligence", "dexterity"],
		"each + emits its canonical stat name")

	# Con stat_points==0 los "+" quedan deshabilitados.
	state.stat_points = 0
	window.render(state)
	_check(window.get_stat_button("strength").disabled, "STR + disabled without points")
	_check(window.get_stat_button("intelligence").disabled, "INT + disabled without points")
	_check(window.get_points_value_label().text == "0", "available stat points == 0")

	# Slots de nombre: nombre de clase + gremio placeholder ("—", sin gremios aún).
	_check(window.get_character_name_label().text == "Guerrero", "character name slot == Guerrero")
	_check(window.get_guild_name_label().text == "—", "guild name slot placeholder == —")

	# Sección Status_Extent: velocidades con la base canónica 100 (MOV/ASPD/CSPD).
	_check(window.get_mov_value_label() != null, "MOV value label present")
	_check(window.get_mov_value_label().text == "100", "MOV base speed == 100")
	_check(window.get_aspd_value_label().text == "100", "ASPD base speed == 100")
	_check(window.get_cspd_value_label().text == "100", "CSPD base speed == 100")

	# Status_Extent: magia/evasión sin fórmula en el catálogo → placeholder 0.
	_check(window.get_matt_value_label() != null, "MATT value label present")
	_check(window.get_matt_value_label().text == "0", "MATT placeholder == 0")
	_check(window.get_mdef_value_label().text == "0", "MDEF placeholder == 0")
	_check(window.get_er_value_label().text == "0", "ER placeholder == 0")

	# render() es idempotente: no altera los derivados placeholder ni el gremio.
	window.render(state)
	_check(window.get_mov_value_label().text == "100", "MOV stays 100 after re-render")
	_check(window.get_guild_name_label().text == "—", "guild name stays — after re-render")

	window.free()
	layer.free()


func _make_state() -> OnlineClientState:
	var state := OnlineClientState.new()
	state.level = 5
	state.experience = 120
	state.experience_for_next_level = 300
	state.hp = 500
	state.max_hp = 760
	state.sp = 100
	state.max_sp = 260
	state.strength = 10
	state.vitality = 7
	state.dexterity = 4
	state.intelligence = 3
	state.stat_points = 3
	state.gold = 12345
	return state


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
