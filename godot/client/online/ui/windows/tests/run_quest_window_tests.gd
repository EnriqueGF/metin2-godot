extends SceneTree
# Verifica el contrato de la VENTANA DE MISIONES (QuestWindow sobre LegacyBoard con el
# catálogo de assets legacy real):
# - la ventana usa el board de misión canónico 350x300 (uiscript/uiscript/questdialog.py
#   :26-27) y expone la lista de misiones, el detalle (título + objetivos) y el contador,
# - render() alimentado SÓLO de state.quest_flags:
#     · stage 0 -> lista vacía y placeholder "Sin misiones activas",
#     · stage 1 -> misión "Caza de perros salvajes" con el objetivo y el contador REAL
#       X/N (N = GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS),
#     · stage 2 / completed -> misión marcada como completada,
# - el contador refleja el valor real de perros cazados (X) frente a la constante (N),
# - render() es idempotente (volver a stage 0 vacía la vista).

const QuestWindow = preload("res://client/online/ui/windows/quest_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_QUEST_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("QUEST_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_QUEST_WINDOW_TEST_FAILED checks=%d failures=%d" % [
		_checks, _failures.size(),
	])
	quit(1)


func _run() -> void:
	var catalog := Catalog.load_catalog(Catalog.default_root())
	if not bool(catalog.ok):
		_failures.append("catálogo UI no carga: %s" % str(catalog.get("code", "")))
		return

	var required := GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS

	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := QuestWindow.new(catalog.textures)
	layer.add_child(window)

	# 1) Geometría canónica del board de misión (questdialog.py:26-27).
	_check(window.size == Vector2(350.0, 300.0), "la ventana usa el board de misión 350x300")
	_check(window._quest_entries.size() == 4, "la lista expone un pool de 4 entradas")
	var first_entry: Button = window._quest_entries[0]
	_check(first_entry.position == Vector2(12.0, 54.0), "la primera entrada arranca en (12,54)")
	_check(first_entry.size == Vector2(326.0, 22.0), "cada entrada mide 326x22")
	_check(window._quest_entries[1].position == Vector2(12.0, 78.0), "el paso vertical de la lista es 24")
	_check(window._empty_label != null, "existe el placeholder de lista vacía")
	_check(window._objective_label != null, "existe la línea de objetivo con el contador")

	# 2) Stage 0: sin misiones activas.
	var s0 := OnlineClientState.new()
	s0.quest_flags["main_quest_lv1.stage"] = 0
	s0.quest_flags["main_quest_lv1.wild_dogs"] = 0
	s0.quest_flags["main_quest_lv1.completed"] = false
	window.render(s0)
	_check(window.active_quest_count() == 0, "stage 0 no lista misiones")
	_check(window._empty_label.visible, "stage 0 muestra el placeholder de lista vacía")
	_check(
		window._empty_label.text.to_lower().contains("sin misiones activas"),
		"stage 0 dice 'Sin misiones activas'",
	)
	_check(not window._quest_entries[0].visible, "stage 0 oculta las entradas de la lista")
	_check(window._objective_label.text.is_empty(), "stage 0 no pinta objetivo")
	_check(window._detail_title.text.is_empty(), "stage 0 no pinta título de detalle")

	# 3) Stage 1: misión activa con el contador real X/N (X=0, N=required).
	var s1 := OnlineClientState.new()
	s1.quest_flags["main_quest_lv1.stage"] = 1
	s1.quest_flags["main_quest_lv1.wild_dogs"] = 0
	s1.quest_flags["main_quest_lv1.completed"] = false
	window.render(s1)
	_check(window.active_quest_count() == 1, "stage 1 lista una misión")
	_check(not window._empty_label.visible, "stage 1 oculta el placeholder")
	_check(window._quest_entries[0].visible, "stage 1 muestra la entrada de la misión")
	var entry_label: Label = window._quest_entries[0].get_node("Content")
	_check(
		entry_label.text.contains("Caza de perros salvajes"),
		"la entrada de la lista muestra 'Caza de perros salvajes'",
	)
	_check(
		window._detail_title.text.contains("Caza de perros salvajes"),
		"el detalle titula 'Caza de perros salvajes'",
	)
	_check(
		window._objective_label.text.contains("Derrota perros salvajes"),
		"el objetivo describe 'Derrota perros salvajes'",
	)
	_check(
		window._objective_label.text.contains("0/%d" % required),
		"el contador muestra 0/%d (X/N real)" % required,
	)
	_check(
		window._status_label.text.to_lower().contains("en curso"),
		"stage 1 marca la misión 'En curso'",
	)

	# 4) El contador refleja el valor real de perros: X pasa a required.
	var s1b := OnlineClientState.new()
	s1b.quest_flags["main_quest_lv1.stage"] = 1
	s1b.quest_flags["main_quest_lv1.wild_dogs"] = required
	s1b.quest_flags["main_quest_lv1.completed"] = false
	window.render(s1b)
	_check(
		window._objective_label.text.contains("%d/%d" % [required, required]),
		"el contador sigue el progreso real (%d/%d)" % [required, required],
	)
	_check(
		window._status_label.text.to_lower().contains("en curso"),
		"con la marca completed=false sigue 'En curso' aunque X==N",
	)

	# 5) Stage 2 / completed: misión completada.
	var s2 := OnlineClientState.new()
	s2.quest_flags["main_quest_lv1.stage"] = 2
	s2.quest_flags["main_quest_lv1.wild_dogs"] = required
	s2.quest_flags["main_quest_lv1.completed"] = true
	window.render(s2)
	_check(window.active_quest_count() == 1, "stage 2 sigue listando la misión")
	_check(
		window._status_label.text.to_lower().contains("completada"),
		"stage 2/completed marca la misión 'Completada'",
	)
	_check(
		window._objective_label.text.contains("%d/%d" % [required, required]),
		"stage 2 muestra el contador al máximo (%d/%d)" % [required, required],
	)

	# 6) La marca completed sola (sin stage 2) también completa la misión.
	var s_done := OnlineClientState.new()
	s_done.quest_flags["main_quest_lv1.stage"] = 1
	s_done.quest_flags["main_quest_lv1.wild_dogs"] = required
	s_done.quest_flags["main_quest_lv1.completed"] = true
	window.render(s_done)
	_check(
		window._status_label.text.to_lower().contains("completada"),
		"completed=true completa la misión aunque stage siga en 1",
	)

	# 6b) Misión encadenada lv2: con la lv1 completada y la lv2 activa, se listan las
	# DOS misiones y la lv2 muestra su objetivo "Derrota lobos: X/M".
	var wolves_required := GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES
	var s_lv2 := OnlineClientState.new()
	s_lv2.quest_flags["main_quest_lv1.stage"] = 2
	s_lv2.quest_flags["main_quest_lv1.wild_dogs"] = required
	s_lv2.quest_flags["main_quest_lv1.completed"] = true
	s_lv2.quest_flags["main_quest_lv2.stage"] = 1
	s_lv2.quest_flags["main_quest_lv2.wolves"] = 1
	s_lv2.quest_flags["main_quest_lv2.completed"] = false
	window.render(s_lv2)
	_check(window.active_quest_count() == 2, "lv1 completada + lv2 activa listan dos misiones")
	var lv2_entry_label: Label = window._quest_entries[1].get_node("Content")
	_check(
		lv2_entry_label.text.contains("Caza de lobos"),
		"la segunda entrada de la lista muestra 'Caza de lobos'",
	)
	# Selecciona la lv2 para inspeccionar su detalle/objetivo.
	window._on_entry_pressed(1)
	_check(
		window._detail_title.text.contains("Caza de lobos"),
		"el detalle de la lv2 titula 'Caza de lobos'",
	)
	_check(
		window._objective_label.text.contains("Derrota lobos: 1/%d" % wolves_required),
		"el objetivo de la lv2 muestra 'Derrota lobos: 1/%d'" % wolves_required,
	)
	_check(
		window._status_label.text.to_lower().contains("en curso"),
		"la lv2 en progreso está 'En curso'",
	)

	# 6c) lv2 completada: contador al máximo y estado 'Completada'.
	var s_lv2_done := OnlineClientState.new()
	s_lv2_done.quest_flags["main_quest_lv1.stage"] = 2
	s_lv2_done.quest_flags["main_quest_lv1.wild_dogs"] = required
	s_lv2_done.quest_flags["main_quest_lv1.completed"] = true
	s_lv2_done.quest_flags["main_quest_lv2.stage"] = 2
	s_lv2_done.quest_flags["main_quest_lv2.wolves"] = wolves_required
	s_lv2_done.quest_flags["main_quest_lv2.completed"] = true
	window.render(s_lv2_done)
	_check(window.active_quest_count() == 2, "lv2 completada sigue listando ambas misiones")
	window._on_entry_pressed(1)
	_check(
		window._objective_label.text.contains("%d/%d" % [wolves_required, wolves_required]),
		"la lv2 completada muestra el contador al máximo",
	)
	_check(
		window._status_label.text.to_lower().contains("completada"),
		"la lv2 completada marca 'Completada'",
	)

	# 7) render() idempotente: volver a stage 0 vacía la vista.
	window.render(s0)
	_check(window.active_quest_count() == 0, "render idempotente: volver a stage 0 vacía la lista")
	_check(window._empty_label.visible, "render idempotente: reaparece el placeholder")
	_check(window._objective_label.text.is_empty(), "render idempotente: se limpia el objetivo")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
