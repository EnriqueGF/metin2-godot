extends SceneTree
# Verifica el contrato de CharacterWindow (ficha del héroe): las barras de EXP,
# PV y PE reflejan el estado; los "+" de stats se habilitan sólo con puntos
# disponibles y pulsar el "+" de fuerza emite distribute_stat("strength"); sin
# puntos los "+" quedan deshabilitados; el slot de arma muestra el nombre del
# item equipado y "Quitar" emite unequip_item("weapon").

const CharacterWindow = preload("res://client/online/ui/windows/character_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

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
	print("METIN2_CHARACTER_WINDOW_TEST_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(1)


func _run() -> void:
	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := CharacterWindow.new()
	layer.add_child(window)

	var state := _make_state()
	window.render(state)

	# Barras reflejando el estado.
	_check(is_equal_approx(window.get_exp_bar().max_value, 300.0), "exp bar max reflects experience_for_next_level")
	_check(is_equal_approx(window.get_exp_bar().value, 120.0), "exp bar value reflects experience")
	_check(is_equal_approx(window.get_hp_bar().max_value, 760.0), "hp bar max reflects max_hp")
	_check(is_equal_approx(window.get_hp_bar().value, 500.0), "hp bar value reflects hp")
	_check(is_equal_approx(window.get_sp_bar().max_value, 260.0), "sp bar max reflects max_sp")
	_check(is_equal_approx(window.get_sp_bar().value, 100.0), "sp bar value reflects sp")

	# Con stat_points>0 los "+" están habilitados.
	_check(not window.get_stat_button("strength").disabled, "strength + is enabled with points")
	_check(not window.get_stat_button("vitality").disabled, "vitality + is enabled with points")
	_check(not window.get_stat_button("dexterity").disabled, "dexterity + is enabled with points")
	_check(not window.get_stat_button("intelligence").disabled, "intelligence + is enabled with points")

	# Pulsar el "+" de fuerza emite distribute_stat("strength").
	var distributed: Array[String] = []
	window.distribute_stat.connect(func(stat_name: String) -> void: distributed.append(stat_name))
	window.get_stat_button("strength").pressed.emit()
	_check(distributed == ["strength"], "pressing strength + emits distribute_stat(\"strength\")")

	# Con stat_points==0 los "+" quedan deshabilitados.
	state.stat_points = 0
	window.render(state)
	_check(window.get_stat_button("strength").disabled, "strength + is disabled without points")
	_check(window.get_stat_button("intelligence").disabled, "intelligence + is disabled without points")

	# El slot de arma muestra el nombre del item y "Quitar" emite unequip_item.
	var expected_name := str(GameplayCatalog.item(GameplayCatalog.ITEM_SWORD_PLUS_0).display_name_es)
	_check(window.get_equipment_name_label("weapon").text == expected_name, "weapon slot shows the equipped item name")
	_check(window.get_equipment_remove_button("weapon").visible, "weapon slot exposes a Quitar action")
	_check(window.get_equipment_name_label("body").text == "—", "empty body slot shows the placeholder")

	var unequipped: Array[String] = []
	window.unequip_item.connect(func(slot: String) -> void: unequipped.append(slot))
	window.get_equipment_remove_button("weapon").pressed.emit()
	_check(unequipped == ["weapon"], "pressing Quitar emits unequip_item(\"weapon\")")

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
	state.equipment = {
		"weapon": {"instance_id": 1, "vnum": GameplayCatalog.ITEM_SWORD_PLUS_0, "count": 1},
		"body": null,
	}
	return state


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
