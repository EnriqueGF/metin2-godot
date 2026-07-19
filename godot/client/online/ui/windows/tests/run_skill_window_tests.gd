extends SceneTree
# Verifica el contrato de la VENTANA DE HABILIDADES (SkillWindow sobre LegacyBoard con el
# catálogo de assets legacy real). 0.4.1 no trae una ventana de skills independiente: el
# layout canónico es la página Skill_Page de uiscript/uiscript/characterwindow.py, y de
# ahí salen TODAS las cotas comprobadas aquí:
# - la ventana usa el board de la ventana de personaje 253x361 (characterwindow.py:21-35),
# - la rejilla de skills activas tiene 24 celdas 32x32 con sus (x,y) canónicos
#   (Skill_Active_Slot, characterwindow.py:605-651): la primera (índice 1) en (17,66) =
#   PAGE_ORIGIN(0,24) + ACTIVE_SLOT_ORIGIN(16,38) + (1,4),
# - la rejilla de apoyo tiene 12 celdas 32x32 (Skill_ETC_Slot grid_table 6x2,
#   characterwindow.py:654-667) con paso (37,36) = step(32) + blank(5,4)
#   (PythonGridSlotWindow.cpp:289): primera celda (índice 101) en (18,245),
# - hay 2 botones de grupo del guerrero (Group1/Group2, characterwindow.py:530-557),
# - los slots NACEN vacíos (sin icono inventado: el Icon de cada celda está oculto);
#   render() con la clase seleccionada puebla los PRIMEROS N slots activos con las N
#   habilidades activas de esa clase (hoy 2: slot 0 = 1ª, slot 1 = 2ª) — nombre + tooltip
#   y clic -> skill_activated.emit(vnum); el resto de slots siguen inertes,
# - render() alimentado con un OnlineClientState real no rompe y es idempotente.

const SkillWindow = preload("res://client/online/ui/windows/skill_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_SKILL_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("SKILL_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_SKILL_WINDOW_TEST_FAILED checks=%d failures=%d" % [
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
	var window := SkillWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Geometría canónica del board (characterwindow.py:21-35: 253x361).
	_check(window.size == Vector2(253.0, 361.0), "la ventana usa el board de personaje 253x361")

	# 2) Rejilla de skills activas: 24 celdas 32x32 (characterwindow.py:605-651).
	_check(window.active_slot_count() == 24, "hay 24 slots de skill activa (Skill_Active_Slot)")
	var first_active: Control = window._active_slots[0]
	_check(
		first_active.position == Vector2(17.0, 66.0),
		"el primer slot activo (índice 1) arranca en (17,66) = página(0,24)+origen(16,38)+(1,4)",
	)
	_check(first_active.size == Vector2(32.0, 32.0), "cada celda de skill mide 32x32")
	_check(first_active.name == "SkillActiveSlot1", "el primer slot conserva su índice canónico (1)")
	# Segundo bloque (índice 2) desplazado a la columna derecha (x=113).
	var right_block: Control = window._active_slots[12]
	_check(
		right_block.position == Vector2(129.0, 66.0),
		"el bloque derecho (índice 2) arranca en (129,66) = ...+(113,4)",
	)

	# 3) Rejilla de apoyo: 12 celdas 6x2 con paso (37,36) (characterwindow.py:654-667).
	_check(window.support_slot_count() == 12, "hay 12 slots de skill de apoyo (Skill_ETC_Slot 6x2)")
	var first_support: Control = window._support_slots[0]
	_check(
		first_support.position == Vector2(18.0, 245.0),
		"el primer slot de apoyo (índice 101) arranca en (18,245) = página(0,24)+origen(18,221)",
	)
	_check(
		window._support_slots[1].position == Vector2(55.0, 245.0),
		"el paso horizontal de apoyo es 37 (step 32 + blank 5)",
	)
	_check(
		window._support_slots[6].position == Vector2(18.0, 281.0),
		"el paso vertical de apoyo es 36 (step 32 + blank 4)",
	)
	_check(first_support.name == "SkillSupportSlot101", "el primer slot de apoyo usa start_index 101")

	# 4) Botones de grupo del guerrero (Group1/Group2, characterwindow.py:530-557).
	_check(window.group_button_count() == 2, "hay 2 botones de grupo del guerrero (Group1/Group2)")

	# 5) Slots VACÍOS hasta el sistema de skills (#10): sin iconos inventados.
	var empty_icons := true
	for cell: Control in window._active_slots:
		var icon := cell.get_node("Icon") as TextureRect
		if icon == null or icon.visible or icon.texture != null:
			empty_icons = false
			break
	_check(empty_icons, "todos los slots activos van vacíos (Icon oculto, sin textura)")

	# 6) render() con un OnlineClientState real no rompe y es idempotente.
	var state := OnlineClientState.new()
	window.render(state)
	window.render(state)
	_check(window.active_slot_count() == 24, "render idempotente: siguen las 24 celdas activas")
	_check(window.support_slot_count() == 12, "render idempotente: siguen las 12 celdas de apoyo")
	# render() fail-closed: un estado nulo no debe romper ni pintar nada.
	window.render(null)
	_check(window.active_slot_count() == 24, "render(null) es inocuo (fail-closed)")

	# 7) Con un guerrero seleccionado, render() puebla los 2 primeros slots activos con
	# las 2 habilidades activas del guerrero (slot 0 = 1ª, slot 1 = 2ª) por orden de vnum.
	var warrior_state := OnlineClientState.new()
	warrior_state.characters = [{"character_id": 1, "class_id": GameplayCatalog.CLASS_WARRIOR}]
	warrior_state.selected_character_id = 1
	var warrior_skills := GameplayCatalog.class_active_skills(GameplayCatalog.CLASS_WARRIOR)
	_check(warrior_skills.size() == 2, "el catálogo expone 2 skills activas del guerrero")
	# Idempotente: dos renders no duplican conexiones ni emisiones.
	window.render(warrior_state)
	window.render(warrior_state)
	var slot0: Control = window._active_slots[0]
	var slot1: Control = window._active_slots[1]
	var name0: String = String(warrior_skills[0].display_name_es)
	var name1: String = String(warrior_skills[1].display_name_es)
	_check(
		slot0.tooltip_text == name0,
		"el slot 0 muestra la 1ª habilidad del guerrero (%s)" % name0,
	)
	_check(
		slot1.tooltip_text == name1,
		"el slot 1 muestra la 2ª habilidad del guerrero (%s)" % name1,
	)
	_check(
		(slot0.get_node("SkillInitial") as Label).text == name0.substr(0, 1).to_upper(),
		"el slot 0 marca la inicial de la 1ª habilidad",
	)
	_check(
		(slot1.get_node("SkillInitial") as Label).text == name1.substr(0, 1).to_upper(),
		"el slot 1 marca la inicial de la 2ª habilidad",
	)
	_check(
		slot0.mouse_filter == Control.MOUSE_FILTER_STOP
		and slot1.mouse_filter == Control.MOUSE_FILTER_STOP,
		"los slots con habilidad son pulsables (mouse STOP)",
	)
	# El 3er slot activo (sin 3ª habilidad) queda inerte.
	var slot2: Control = window._active_slots[2]
	_check(
		slot2.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"el 3er slot activo sigue inerte (sin 3ª habilidad)",
	)

	# 8) Clic izquierdo en cada slot poblado emite skill_activated con el vnum correcto.
	var emitted: Array[int] = []
	window.skill_activated.connect(func(vnum: int) -> void: emitted.append(vnum))
	slot0.gui_input.emit(_left_click())
	slot1.gui_input.emit(_left_click())
	_check(
		emitted == [int(warrior_skills[0].vnum), int(warrior_skills[1].vnum)],
		"cada slot emite el vnum de SU habilidad (1ª y 2ª) sin duplicar por doble render",
	)

	window.free()
	layer.free()


# Un evento de clic izquierdo pulsado, para simular la activación de un slot.
func _left_click() -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	return event


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
