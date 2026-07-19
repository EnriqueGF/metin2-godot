class_name SkillWindow
extends LegacyBoard

## Ventana de HABILIDADES recompuesta sobre el marco canónico del cliente original.
## Extiende LegacyBoard (marco 9-slice de root/ui.py, barra de título arrastrable y
## botón de cierre), igual que inventory_window.gd / character_window.gd /
## quest_window.gd; esta clase coloca DENTRO de `content` la rejilla de slots de
## habilidad del guerrero con su layout canónico.
##
## PROVENANCE / nota de fidelidad honesta:
## El cliente 0.4.1 NO trae una ventana de habilidades independiente: no existe
## `uiscript/skillwindow.py` ni `root/uiskill.py`. En esta versión la UI de skills es
## la PÁGINA "Skill_Page" DENTRO de la ventana de personaje
## (`uiscript/uiscript/characterwindow.py`), una de las cuatro pestañas del board
## (Status / Skill / Emotion / Quest). Por eso el marco y TODAS las cotas se
## reconstruyen a partir de esa única fuente canónica:
##   - board de la ventana: characterwindow.py:18-35 -> CharacterWindow 253x361, con
##     un board "attach" del mismo tamaño. La página de skills vive dentro de él.
##   - barra de título: characterwindow.py:40-55 -> Skill_TitleBar en (8,7) w=238,
##     texto uiScriptLocale.CHARACTER_SKILL (aquí "HABILIDADES").
##   - página de skills: characterwindow.py:501-670 -> Skill_Page en (0,24) 250x304.
##   - sección Activas: Skill_Active_Title_Bar (characterwindow.py:516) con los dos
##     botones de grupo del guerrero Skill_Group_Button_1/2 (characterwindow.py:530-557)
##     y el marcador de puntos de habilidad (characterwindow.py:520-526).
##   - rejilla de skills activas: Skill_Active_Slot (characterwindow.py:605-651) ->
##     24 celdas 32x32 en dos bloques 3x4 con sus índices e (x,y) EXACTOS.
##   - sección Apoyo: Skill_ETC_Title_Bar (characterwindow.py:576) + puntos
##     (characterwindow.py:593-599).
##   - rejilla de apoyo: Skill_ETC_Slot grid_table (characterwindow.py:654-667) ->
##     6x2 = 12 celdas 32x32. La geometría del grid_table sigue la fórmula del motor
##     (src/EterPythonLib/PythonGridSlotWindow.cpp:289): pos = i*(step+blank), tamaño
##     de celda = step; con x_blank=5 / y_blank=4 => paso (37, 36).
##
## Diferencias documentadas frente a la fuente (honestidad de provenance):
##   - Es una ventana DEDICADA, así que se omite la tira de pestañas inferior
##     (TabControl en characterwindow.py:90-193): esas pestañas cambian de PÁGINA de la
##     ventana de personaje (Status/Skill/Emotion/Quest), no pertenecen a una ventana
##     de skills aislada. Se conserva el board 253x361 completo por fidelidad.
##   - La estructura de pestañas Activas/Pasivas/Caballo que traen clientes POSTERIORES
##     NO existe en 0.4.1: aquí la página sólo tiene la sección "Activas" (con los
##     subgrupos Group1/Group2 del guerrero) y la sección "Apoyo".
##
## SLOTS VACÍOS: las habilidades aún NO están implementadas en el servidor (#10). Esta
## ventana es una recreación FIEL del LAYOUT, no funcionalidad de skills: reproduce el
## marco y los slots vacíos del guerrero con su celda base canónica (taskbar_slot_base
## = Slot_Base.sub) y NO inventa iconos de skill. Las celdas son inertes hasta que
## exista el sistema de habilidades; entonces se poblarán aquí sin mover geometría.

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

## Se emite al pulsar el slot de la habilidad activa de la clase (se lanza sobre
## el objetivo seleccionado; el HUD reenvía a request_use_skill).
signal skill_activated(skill_vnum: int)

# Board de la ventana de personaje que hospeda la página de skills
# (characterwindow.py:21-22 / 34-35: CharacterWindow 253x361).
const BOARD_SIZE := Vector2(253.0, 361.0)

# Origen de Skill_Page dentro del board (characterwindow.py:506-507: x=0, y=24). Todas
# las cotas de la página son RELATIVAS a este origen; aquí se suman para colocarlas
# dentro de `content` (que cubre el board completo).
const PAGE_ORIGIN := Vector2(0.0, 24.0)

# Sección "Activas": Skill_Active_Title_Bar (characterwindow.py:516: x=15, y=17, w=223).
const ACTIVE_BAR_POS := Vector2(15.0, 17.0)
const BAR_WIDTH := 223.0
# Botones de grupo del guerrero, hijos de la barra (characterwindow.py:533-534 / 548-549:
# x=5 y x=50, y=2). El ancho no lo declara el uiscript (lo fija skill_tab_button_*.sub);
# se deriva de la separación de 45px entre Group1 y Group2.
const GROUP_BUTTON_POS := [Vector2(5.0, 2.0), Vector2(50.0, 2.0)]
const GROUP_BUTTON_SIZE := Vector2(44.0, 18.0)
# Marcador de puntos de habilidad, hijo de la barra (characterwindow.py:520-521: image
# label_uppt en x=145, y=3; valor en x=62 dentro de la etiqueta).
const SKILL_POINT_POS := Vector2(145.0, 3.0)

# Skill_Board decorativo (characterwindow.py:602: image skill_board.sub en x=13, y=38).
# Textura opcional del catálogo: character_skill_board.
const SKILL_BOARD_POS := Vector2(13.0, 38.0)

# Rejilla de skills activas: Skill_Active_Slot (characterwindow.py:609-610: x=0+16,
# y=0+15+23=38). Celdas 32x32. Posiciones RELATIVAS a este origen, con sus índices
# canónicos (dos bloques 3x4: guerrero Group1 a la izquierda, Group2 a la derecha).
const ACTIVE_SLOT_ORIGIN := Vector2(16.0, 38.0)
const ACTIVE_SLOTS := [
	{"index": 1, "x": 1.0, "y": 4.0}, {"index": 21, "x": 38.0, "y": 4.0}, {"index": 41, "x": 75.0, "y": 4.0},
	{"index": 3, "x": 1.0, "y": 40.0}, {"index": 23, "x": 38.0, "y": 40.0}, {"index": 43, "x": 75.0, "y": 40.0},
	{"index": 5, "x": 1.0, "y": 76.0}, {"index": 25, "x": 38.0, "y": 76.0}, {"index": 45, "x": 75.0, "y": 76.0},
	{"index": 7, "x": 1.0, "y": 112.0}, {"index": 27, "x": 38.0, "y": 112.0}, {"index": 47, "x": 75.0, "y": 112.0},
	{"index": 2, "x": 113.0, "y": 4.0}, {"index": 22, "x": 150.0, "y": 4.0}, {"index": 42, "x": 187.0, "y": 4.0},
	{"index": 4, "x": 113.0, "y": 40.0}, {"index": 24, "x": 150.0, "y": 40.0}, {"index": 44, "x": 187.0, "y": 40.0},
	{"index": 6, "x": 113.0, "y": 76.0}, {"index": 26, "x": 150.0, "y": 76.0}, {"index": 46, "x": 187.0, "y": 76.0},
	{"index": 8, "x": 113.0, "y": 112.0}, {"index": 28, "x": 150.0, "y": 112.0}, {"index": 48, "x": 187.0, "y": 112.0},
]

# Sección "Apoyo": Skill_ETC_Title_Bar (characterwindow.py:576: x=15, y=200, w=223).
const SUPPORT_BAR_POS := Vector2(15.0, 200.0)

# Rejilla de apoyo: Skill_ETC_Slot grid_table (characterwindow.py:654-667: x=18, y=221,
# start_index=101, x_count=6, y_count=2, x_step=32, y_step=32, x_blank=5, y_blank=4).
const ETC_SLOT_ORIGIN := Vector2(18.0, 221.0)
const ETC_START_INDEX := 101
const ETC_COLUMNS := 6
const ETC_ROWS := 2
const ETC_STEP := Vector2(32.0, 32.0)
const ETC_BLANK := Vector2(5.0, 4.0)

const SLOT_SIZE := Vector2(32.0, 32.0)

const _CAPTION_COLOR := Color(0.94, 0.88, 0.66)
const _BAR_COLOR := Color(0.40, 0.37, 0.33, 0.85)
const _POINT_COLOR := Color(0.96, 0.82, 0.32)
const _GROUP_TEXT_COLOR := Color(0.95, 0.92, 0.80)

# Celdas de skill creadas una sola vez en _init (inertes: sin sistema de skills, #10).
var _active_slots: Array[Control] = []
var _support_slots: Array[Control] = []
# vnum de la habilidad activa mostrada en cada slot activo, por índice de slot
# (0 = primera, 1 = segunda, ...). 0 significa "slot sin habilidad". Se rellena en
# render() con GameplayCatalog.class_active_skills(class_id) en orden por vnum.
var _active_skill_vnums: Array[int] = []
var _group_buttons: Array[Button] = []


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "HABILIDADES")
	_build_skill_board()
	_build_active_section()
	_build_active_slots()
	_build_support_section()
	_build_support_slots()


# --- Construcción de la vista (una sola vez) --------------------------------

# Skill_Board decorativo detrás de la rejilla activa. Sólo se dibuja si el catálogo trae
# la textura opcional (character_skill_board); si no, las celdas base ya delimitan la
# rejilla y no se inventa un fondo.
func _build_skill_board() -> void:
	var board_tex := _texture("character_skill_board")
	if board_tex == null:
		return
	var board := TextureRect.new()
	board.name = "SkillBoard"
	board.texture = board_tex
	board.position = PAGE_ORIGIN + SKILL_BOARD_POS
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(board)


func _build_active_section() -> void:
	_build_section_bar("ActiveBar", ACTIVE_BAR_POS, "Activas")
	_build_skill_point_label("ActiveSkillPoint", ACTIVE_BAR_POS)

	# Botones de grupo del guerrero (radio): Group1 / Group2. Inertes por paridad
	# visual (sin datos de skill). characterwindow.py:530-557.
	var group := ButtonGroup.new()
	for index: int in range(GROUP_BUTTON_POS.size()):
		var button := Button.new()
		button.name = "SkillGroupButton%d" % (index + 1)
		button.flat = true
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.button_group = group
		button.text = "G%d" % (index + 1)
		button.tooltip_text = "Grupo de habilidades %d del guerrero" % (index + 1)
		button.custom_minimum_size = GROUP_BUTTON_SIZE
		button.size = GROUP_BUTTON_SIZE
		button.position = PAGE_ORIGIN + ACTIVE_BAR_POS + GROUP_BUTTON_POS[index]
		button.add_theme_font_size_override("font_size", 10)
		button.add_theme_color_override("font_color", _GROUP_TEXT_COLOR)
		# Sin sistema de skills (#10): el grupo activo por defecto es Group1; los
		# botones no cambian ninguna rejilla todavía.
		button.disabled = true
		button.button_pressed = index == 0
		content.add_child(button)
		_group_buttons.append(button)


func _build_active_slots() -> void:
	for slot: Dictionary in ACTIVE_SLOTS:
		var cell := _make_slot_cell()
		cell.name = "SkillActiveSlot%d" % int(slot.index)
		cell.position = PAGE_ORIGIN + ACTIVE_SLOT_ORIGIN + Vector2(float(slot.x), float(slot.y))
		content.add_child(cell)
		_active_slots.append(cell)


func _build_support_section() -> void:
	_build_section_bar("SupportBar", SUPPORT_BAR_POS, "Apoyo")
	_build_skill_point_label("SupportSkillPoint", SUPPORT_BAR_POS)


func _build_support_slots() -> void:
	# grid_table 6x2: pos = i*(step+blank), celda = step (PythonGridSlotWindow.cpp:289).
	var spacing := ETC_STEP + ETC_BLANK
	for row: int in range(ETC_ROWS):
		for col: int in range(ETC_COLUMNS):
			var slot_index := ETC_START_INDEX + row * ETC_COLUMNS + col
			var cell := _make_slot_cell()
			cell.name = "SkillSupportSlot%d" % slot_index
			cell.position = (
				PAGE_ORIGIN + ETC_SLOT_ORIGIN
				+ Vector2(float(col) * spacing.x, float(row) * spacing.y)
			)
			content.add_child(cell)
			_support_slots.append(cell)


# Barra horizontal de sección (horizontalbar del uiscript). El manifest no expone un
# asset de línea, así que se recrea con un ColorRect anotado + etiqueta, igual que el
# separador de quest_window.gd.
func _build_section_bar(bar_name: String, bar_pos: Vector2, caption: String) -> void:
	var line := ColorRect.new()
	line.name = bar_name
	line.position = PAGE_ORIGIN + bar_pos + Vector2(0.0, 14.0)
	line.size = Vector2(BAR_WIDTH, 1.0)
	line.color = _BAR_COLOR
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(line)

	var label := Label.new()
	label.name = "%sLabel" % bar_name
	label.text = caption
	label.position = PAGE_ORIGIN + bar_pos + Vector2(7.0, -1.0)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", _CAPTION_COLOR)
	content.add_child(label)


# Marcador de puntos de habilidad (label_uppt del uiscript). Sin sistema de skills (#10)
# muestra 0; se mantiene en su posición canónica para paridad visual.
func _build_skill_point_label(point_name: String, bar_pos: Vector2) -> void:
	var label := Label.new()
	label.name = point_name
	label.text = "PA 0"
	label.position = PAGE_ORIGIN + bar_pos + SKILL_POINT_POS
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", _POINT_COLOR)
	label.tooltip_text = "Puntos de habilidad disponibles"
	content.add_child(label)


# Celda base de skill: la misma pieza canónica que usan los quickslots y el inventario
# (taskbar_slot_base = Slot_Base.sub, 32x32). Inerte (mouse IGNORE) para no bloquear el
# arrastre de la ventana; lleva un Icon oculto donde el futuro sistema de skills (#10)
# colocará el icono real, sin mover geometría.
func _make_slot_cell() -> Control:
	var cell := Control.new()
	cell.custom_minimum_size = SLOT_SIZE
	cell.size = SLOT_SIZE
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var bg := _texture("taskbar_slot_base")
	if bg != null:
		var bg_rect := TextureRect.new()
		bg_rect.name = "Background"
		bg_rect.texture = bg
		bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(bg_rect)

	var icon := TextureRect.new()
	icon.name = "Icon"
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Vacío hasta que exista el sistema de skills (#10): NO se inventan iconos.
	icon.visible = false
	cell.add_child(icon)
	return cell


# --- Render -----------------------------------------------------------------

# Fail-closed: sólo valida el estado. Las skills no están implementadas (#10), así que
# los slots permanecen vacíos; render() existe para el contrato del HUD (paridad con las
# otras ventanas) y para no romper cuando el mundo refresca la UII. Idempotente.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return
	# Alpha: cada clase tiene N habilidades activas (#10 en curso; hoy 2). Se muestran
	# en los primeros N slots activos con su nombre (slot 0 = primera, slot 1 = segunda,
	# ...); al pulsar una se lanza sobre el objetivo seleccionado. El resto de slots
	# siguen inertes hasta el árbol de skills completo. Idempotente.
	if _active_slots.is_empty():
		return
	var class_id := String(client_state.selected_character().get("class_id", ""))
	var skills := GameplayCatalog.class_active_skills(class_id)
	_active_skill_vnums.resize(_active_slots.size())
	_active_skill_vnums.fill(0)
	for slot_index in range(_active_slots.size()):
		if slot_index < skills.size():
			var skill: Dictionary = skills[slot_index]
			_active_skill_vnums[slot_index] = int(skill.vnum)
			_paint_active_skill_cell(
				_active_slots[slot_index], slot_index, String(skill.get("display_name_es", ""))
			)
		else:
			_paint_active_skill_cell(_active_slots[slot_index], slot_index, "")


# Pinta (o limpia) la celda de una habilidad activa: la inicial del nombre como
# marcador (sin icono inventado) y la hace pulsable para emitir skill_activated con
# el vnum del slot. `slot_index` se enlaza a la conexión gui_input para resolver el
# vnum vigente en _active_skill_vnums al pulsar (soporta que render() lo actualice).
func _paint_active_skill_cell(cell: Control, slot_index: int, skill_name: String) -> void:
	var label := cell.get_node_or_null("SkillInitial") as Label
	if label == null:
		label = Label.new()
		label.name = "SkillInitial"
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_color_override("font_color", Color(0.86, 0.78, 0.44))
		cell.add_child(label)
	if skill_name.is_empty():
		label.text = ""
		cell.tooltip_text = ""
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return
	label.text = skill_name.substr(0, 1).to_upper()
	cell.tooltip_text = skill_name
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	# slot_index es constante para una celda dada entre renders, así que se enlaza el
	# gui_input una sola vez (guardado por meta); el vnum vigente se resuelve al pulsar.
	if not cell.has_meta("skill_click_bound"):
		cell.set_meta("skill_click_bound", true)
		cell.gui_input.connect(_on_active_skill_input.bind(slot_index))


func _on_active_skill_input(event: InputEvent, slot_index: int) -> void:
	if not (
		event is InputEventMouseButton
		and event.pressed
		and event.button_index == MOUSE_BUTTON_LEFT
	):
		return
	if slot_index < 0 or slot_index >= _active_skill_vnums.size():
		return
	var vnum := _active_skill_vnums[slot_index]
	if vnum > 0:
		skill_activated.emit(vnum)


# --- Accesores (para el HUD y los tests) ------------------------------------

func active_slot_count() -> int:
	return _active_slots.size()


func support_slot_count() -> int:
	return _support_slots.size()


func group_button_count() -> int:
	return _group_buttons.size()
