class_name QuestWindow
extends LegacyBoard

## Ventana de MISIONES (diario de misiones) recompuesta sobre el marco canónico del
## cliente original. Extiende LegacyBoard, que aporta el 9-slice de root/ui.py, la
## barra de título arrastrable y el botón de cierre, igual que inventory_window.gd y
## shop_window.gd; esta clase coloca DENTRO de `content` la lista de misiones, el área
## de detalle (título + objetivos) y el contador X/N.
##
## PROVENANCE / nota de fidelidad honesta:
## El cliente 0.4.1 NO trae un diario de misiones persistente: no existe
## `uiscript/questwindow.py`, y `root/interfacemodule.py` y `root/game.py` no contienen
## ninguna referencia a "Quest". La única UI de misiones del cliente es el diálogo
## cinemático `root/uiquest.py` (clase QuestDialog) sobre el board de
## `uiscript/uiscript/questdialog.py`. Por eso el marco y las cotas se reconstruyen a
## partir de la ÚNICA fuente canónica de misión disponible:
##   - board de misión: uiscript/uiscript/questdialog.py:16-27 -> "board" thinboard de
##     350x300 centrado dentro de una ventana de 800x450 (questdialog.py:10-11).
##     Aquí se usa ese 350x300 como tamaño del board.
##   - marco 9-slice: root/ui.py (vía LegacyBoard), como el resto de ventanas fieles.
##   - carga/bind del board: root/uiquest.py:317-327 (LoadScriptFile + GetChild('board')
##     + SetCenterPosition).
## La lista/objetivos/contador replican la estructura clásica del diario (título de la
## misión, líneas de objetivo y su contador) que en versiones posteriores vive en
## questwindow.py; aquí se alimentan EXCLUSIVAMENTE de `state.quest_flags`.
##
## No hace red ni emite acciones: es una vista de sólo lectura del progreso. Aceptar la
## misión sigue ocurriendo al interactuar con el Guardián (fuera de esta ventana). El
## HUD sólo la alterna (toggle_quest) y la refresca con render(state).

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Tamaño del board de misión (questdialog.py:26-27: board thinboard 350x300).
const BOARD_SIZE := Vector2(350.0, 300.0)

# Lista de misiones: hasta 4 entradas visibles (la Alpha usa una sola,
# main_quest_lv1). Origen y paso replican una columna de botones de diario.
const LIST_ORIGIN := Vector2(12.0, 54.0)
const LIST_ENTRY_SIZE := Vector2(326.0, 22.0)
const LIST_STEP := 24.0
const LIST_MAX_ENTRIES := 4

const _FONT_COLOR := Color(0.95, 0.92, 0.80)
const _CAPTION_COLOR := Color(0.94, 0.88, 0.66)
const _OBJECTIVE_COLOR := Color(0.86, 0.90, 0.62)
const _DONE_COLOR := Color(0.55, 0.90, 0.55)
const _SELECTED_COLOR := Color(1.0, 0.95, 0.70)
const _HINT_COLOR := Color(0.78, 0.76, 0.70)

# Botones de la lista (creados una sola vez en _init; render() sólo actualiza).
var _quest_entries: Array[Button] = []
# Placeholder mostrado cuando no hay misiones activas (stage 0).
var _empty_label: Label
# Área de detalle: título de la misión, cabecera de objetivos, línea de objetivo con
# el contador X/N y estado.
var _detail_title: Label
var _objectives_header: Label
var _objective_label: Label
var _status_label: Label

# Misiones activas del último render(): cada entrada es un Dictionary con
# {list_title, detail_title, objective, status, completed}. Los handlers de selección
# la consultan sin reconstruir señales (render idempotente).
var _active_quests: Array[Dictionary] = []
var _selected_quest_index := 0


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "DIARIO DE MISIONES")
	_build_list_header()
	_build_quest_list()
	_build_empty_label()
	_build_separator()
	_build_detail_section()
	_clear_detail()


# --- Construcción de la vista (una sola vez) --------------------------------

func _build_list_header() -> void:
	var header := Label.new()
	header.name = "ListHeader"
	header.text = "Misiones activas"
	header.position = Vector2(14.0, 32.0)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_theme_font_size_override("font_size", 12)
	header.add_theme_color_override("font_color", _CAPTION_COLOR)
	content.add_child(header)


# Columna de entradas de la lista (botones planos seleccionables). Ocultas por
# defecto; render() muestra y rellena las activas.
func _build_quest_list() -> void:
	for index: int in range(LIST_MAX_ENTRIES):
		var entry := Button.new()
		entry.name = "QuestEntry%02d" % index
		entry.flat = true
		entry.focus_mode = Control.FOCUS_NONE
		entry.position = LIST_ORIGIN + Vector2(0.0, LIST_STEP * index)
		entry.custom_minimum_size = LIST_ENTRY_SIZE
		entry.size = LIST_ENTRY_SIZE
		entry.visible = false

		var label := Label.new()
		label.name = "Content"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.offset_left = 6.0
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", _FONT_COLOR)
		entry.add_child(label)

		entry.pressed.connect(_on_entry_pressed.bind(index))
		content.add_child(entry)
		_quest_entries.append(entry)


func _build_empty_label() -> void:
	_empty_label = Label.new()
	_empty_label.name = "EmptyLabel"
	_empty_label.position = Vector2(18.0, 58.0)
	_empty_label.size = Vector2(BOARD_SIZE.x - 36.0, 44.0)
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty_label.add_theme_font_size_override("font_size", 12)
	_empty_label.add_theme_color_override("font_color", _HINT_COLOR)
	_empty_label.text = "Sin misiones activas.\nHabla con el Guardia de la Ciudad para empezar."
	content.add_child(_empty_label)


# Separador entre la lista y el detalle (línea fina; el manifest no expone un asset
# de línea interior, así que se usa un ColorRect anotado).
func _build_separator() -> void:
	var line := ColorRect.new()
	line.name = "Separator"
	line.position = Vector2(12.0, 158.0)
	line.size = Vector2(BOARD_SIZE.x - 24.0, 1.0)
	line.color = Color(0.40, 0.37, 0.33, 0.85)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(line)


func _build_detail_section() -> void:
	_detail_title = Label.new()
	_detail_title.name = "DetailTitle"
	_detail_title.position = Vector2(14.0, 168.0)
	_detail_title.size = Vector2(BOARD_SIZE.x - 28.0, 22.0)
	_detail_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail_title.add_theme_font_size_override("font_size", 14)
	_detail_title.add_theme_color_override("font_color", _SELECTED_COLOR)
	content.add_child(_detail_title)

	_objectives_header = Label.new()
	_objectives_header.name = "ObjectivesHeader"
	_objectives_header.position = Vector2(14.0, 196.0)
	_objectives_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_objectives_header.add_theme_font_size_override("font_size", 12)
	_objectives_header.add_theme_color_override("font_color", _CAPTION_COLOR)
	content.add_child(_objectives_header)

	_objective_label = Label.new()
	_objective_label.name = "ObjectiveLabel"
	_objective_label.position = Vector2(24.0, 218.0)
	_objective_label.size = Vector2(BOARD_SIZE.x - 48.0, 22.0)
	_objective_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_objective_label.add_theme_font_size_override("font_size", 12)
	_objective_label.add_theme_color_override("font_color", _OBJECTIVE_COLOR)
	content.add_child(_objective_label)

	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.position = Vector2(14.0, 252.0)
	_status_label.size = Vector2(BOARD_SIZE.x - 28.0, 22.0)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", _FONT_COLOR)
	content.add_child(_status_label)


# --- Render -----------------------------------------------------------------

# Pinta la ventana desde el estado del cliente. Idempotente y fail-closed: si el estado
# no es válido no se toca nada. Alimenta la lista y el detalle EXCLUSIVAMENTE de
# state.quest_flags; el contador usa el valor real de perros y la constante de sólo
# lectura GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return

	_active_quests = _collect_quests(client_state.quest_flags)

	# Selección dentro de rango (fail-closed: sin misiones, índice 0 inerte).
	if _selected_quest_index >= _active_quests.size():
		_selected_quest_index = 0

	_repaint_list()
	_repaint_detail()


# Construye la lista de misiones activas desde quest_flags. La Alpha encadena dos
# misiones (main_quest_lv1 -> main_quest_lv2): para cada una, stage 0 (no iniciada)
# la oculta; stage 1 (activa) la lista con el contador real X/N; stage 2 o completed
# la marca como completada. La lv2 sólo aparece tras aceptarla (su stage >= 1), es
# decir, después de completar la lv1 y volver a hablar con el Guardián.
func _collect_quests(quest_flags: Dictionary) -> Array[Dictionary]:
	var quests: Array[Dictionary] = []
	var lv1 := _collect_quest_entry(
		quest_flags,
		"main_quest_lv1.stage",
		"main_quest_lv1.wild_dogs",
		"main_quest_lv1.completed",
		"Caza de perros salvajes",
		"Derrota perros salvajes",
		GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS
	)
	if not lv1.is_empty():
		quests.append(lv1)
	var lv2 := _collect_quest_entry(
		quest_flags,
		"main_quest_lv2.stage",
		"main_quest_lv2.wolves",
		"main_quest_lv2.completed",
		"Caza de lobos",
		"Derrota lobos",
		GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES
	)
	if not lv2.is_empty():
		quests.append(lv2)
	return quests


# Proyecta UNA misión de quest_flags a una entrada de la lista/detalle. Devuelve un
# Dictionary vacío si la misión no está iniciada (stage 0). Idéntica estructura para
# la lv1 y la lv2; sólo cambian los flags, el título y el verbo del objetivo.
func _collect_quest_entry(
	quest_flags: Dictionary,
	stage_key: String,
	kills_key: String,
	completed_key: String,
	title: String,
	objective_verb: String,
	required: int
) -> Dictionary:
	var stage := int(quest_flags.get(stage_key, 0))
	if stage < 1:
		return {}
	var kills := int(quest_flags.get(kills_key, 0))
	var completed := bool(quest_flags.get(completed_key, false)) or stage >= 2
	return {
		"list_title": title,
		"detail_title": title,
		"objective": "%s: %d/%d" % [objective_verb, kills, required],
		"status": "Completada" if completed else "En curso",
		"completed": completed,
	}


func _repaint_list() -> void:
	var count := _active_quests.size()
	_empty_label.visible = count == 0
	for index: int in range(LIST_MAX_ENTRIES):
		var entry := _quest_entries[index]
		if index >= count:
			entry.visible = false
			continue
		var quest := _active_quests[index]
		var label := entry.get_node("Content") as Label
		label.text = str(quest.get("list_title", ""))
		var selected := index == _selected_quest_index
		var color := _SELECTED_COLOR if selected else (
			_DONE_COLOR if bool(quest.get("completed", false)) else _FONT_COLOR
		)
		label.add_theme_color_override("font_color", color)
		entry.visible = true


func _repaint_detail() -> void:
	if _selected_quest_index < 0 or _selected_quest_index >= _active_quests.size():
		_clear_detail()
		return
	var quest := _active_quests[_selected_quest_index]
	_detail_title.text = str(quest.get("detail_title", ""))
	_objectives_header.text = "Objetivos:"
	_objective_label.text = str(quest.get("objective", ""))
	var completed := bool(quest.get("completed", false))
	_objective_label.add_theme_color_override(
		"font_color", _DONE_COLOR if completed else _OBJECTIVE_COLOR
	)
	_status_label.text = "Estado: %s" % str(quest.get("status", ""))
	_status_label.add_theme_color_override(
		"font_color", _DONE_COLOR if completed else _FONT_COLOR
	)


# Detalle vacío (stage 0): sin misión seleccionada, sólo la pista de la lista.
func _clear_detail() -> void:
	_detail_title.text = ""
	_objectives_header.text = ""
	_objective_label.text = ""
	_status_label.text = ""


# --- Handlers ----------------------------------------------------------------

func _on_entry_pressed(index: int) -> void:
	if index < 0 or index >= _active_quests.size():
		return
	_selected_quest_index = index
	_repaint_list()
	_repaint_detail()


# --- Accesores (para el HUD y los tests) ------------------------------------

func active_quest_count() -> int:
	return _active_quests.size()
