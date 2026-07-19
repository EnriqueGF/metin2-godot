class_name PartyWindow
extends Control

## Ventana / HUD de GRUPO recompuesto 1:1 desde el cliente original.
##
## PROVENANCE / nota de fidelidad honesta:
## El cliente 0.4.1 NO trae una ventana de grupo con marco propio: no existe
## `uiscript/partywindow.py`. El ÚNICO layout de grupo definido en uiscript es el BOARD DE
## MIEMBRO `uiscript/uiscript/partymemberinfoboard.py` (106x36, SIN marco 9-slice ni barra
## de título ni botón de cierre). El "PartyWindow" real (root/uiparty.py:555-744) es una
## `ui.Window` SIN marco, un contenedor del HUD que APILA una copia de ese board de miembro
## por cada integrante del grupo (más un botón de menú y un popup PartyMenu). Por eso esta
## clase NO extiende LegacyBoard (no hay board que recrear): recrea el board de miembro
## canónico y lo apila como hace el HUD, documentando la ausencia de ventana dedicada
## (mismo criterio honesto que skill_window.gd con la página de skills).
##
## Cotas EXACTAS (client-0.4.1/bin/pack + server-0.4.1):
##   - contenedor: root/uiparty.py:560 -> PartyWindow.SetPosition(10, 52) (posición canónica
##     en pantalla; la fija world_windows.gd). Sin marco: es una ui.Window frameless.
##   - board de miembro: partymemberinfoboard.py:11-13 -> 106x36 (BOARD_WIDTH=106 fuera de
##     JAPAN, uiparty.py:12-15). Se apilan a paso 38 = height+2
##     (__ArrangePartyMemberInfoBoard: SetPosition(0, count*(GetHeight()+2)), uiparty.py:704).
##   - nº de boards: PARTY_MAX_MEMBER = 8 (server-0.4.1/src/game/src/party.h:11); un grupo
##     lleno son 8 miembros. Aquí se recrea la CAPACIDAD canónica (8 boards inertes), igual
##     que exchange_window recrea sus 12 celdas y safebox sus 45 aunque no haya backend.
##   - botón de estado: partymemberinfoboard.py:17-27 -> StateButton en (0,0),
##     party_state_normal_01.sub = 22x36 (Windows.dds).
##   - barra de nombre: partymemberinfoboard.py:29-52 -> NameSlot "bar" en (22,0) 84x17,
##     color 0x99000000 (negro semitransparente), con NamePrint text en (3,2) =
##     uiScriptLocale.PARTY_MEMBER_INFO_NAME.
##   - gauge de vida: partymemberinfoboard.py:54-63 -> Gauge en (22,17) width=84 color "red".
##     La altura la deriva el motor del asset del gauge (~7px, entre la barra de nombre y la
##     fila de afecciones); no la declara el uiscript.
##   - fila de afecciones: partymemberinfoboard.py:65-145 -> 9 iconos "image" en y=24, paso
##     12, cada uno party_affect_*.sub = 12x12 (Windows.dds). Orden e (x) exactos de la lista
##     partyAffectImageList (uiparty.py:104-112): Experience(22), Attacker(34), Defender(46),
##     Buffer(34), SkillMaster(46), TimeBonus(58), RegenBonus(70), IncreaseArea150(82),
##     IncreaseArea200(94). Attacker/Buffer y Defender/SkillMaster comparten x (son estados
##     mutuamente excluyentes que el motor muestra de uno en uno).
##
## ESTADO INERTE / nota de fidelidad honesta:
## El sistema de grupo AÚN NO EXISTE (no hay módulo `party`, ni paquetes SendParty*, ni
## `player.GetPartyMember*`). Esta clase es una recreación FIEL del LAYOUT, no funcionalidad
## de grupo: reproduce los 8 boards de miembro con su botón de estado, barra de nombre, gauge
## de vida y fila de 9 afecciones, todo en estado inerte (nombres vacíos "—", vida sin dato,
## afecciones ocultas, botón de estado deshabilitado). NO inventa integrantes ni sus estados.
## Cuando exista el backend de grupo se poblará aquí sin mover geometría (UpdatePartyMemberInfo
## del original). El HUD de grupo es un panel FIJO (no arrastrable), fiel a la ui.Window
## original; por eso, a diferencia de las ventanas sobre LegacyBoard, no lleva barra de
## título arrastrable ni botón de cierre: su visibilidad la controla el toggle del HUD.
##
## Assets ausentes del manifest legacy (party_state_*.sub, party_affect_*.sub): se dibujan
## como marcos/indicadores anotados con ColorRect a su tamaño canónico, igual que en
## exchange_window.gd / skill_window.gd.

const OnlineClientState = preload("res://client/online/online_client_state.gd")

signal closed

# Board de miembro (partymemberinfoboard.py:11-13).
const BOARD_SIZE := Vector2(106.0, 36.0)
# Apilado a paso height+2 (uiparty.py:704).
const BOARD_STEP := BOARD_SIZE.y + 2.0
# PARTY_MAX_MEMBER = 8 (server-0.4.1/src/game/src/party.h:11).
const MAX_MEMBERS := 8

# Botón de estado (partymemberinfoboard.py:17-27): (0,0), party_state_normal_01.sub 22x36.
const STATE_BUTTON_POS := Vector2(0.0, 0.0)
const STATE_BUTTON_SIZE := Vector2(22.0, 36.0)

# Barra de nombre (partymemberinfoboard.py:29-52): NameSlot (22,0) 84x17, color 0x99000000.
const NAME_BAR_POS := Vector2(22.0, 0.0)
const NAME_BAR_SIZE := Vector2(84.0, 17.0)
const NAME_TEXT_OFFSET := Vector2(3.0, 2.0)  # NamePrint dentro de la barra.

# Gauge de vida (partymemberinfoboard.py:54-63): (22,17) width=84, "red". Altura ~7 (motor).
const GAUGE_POS := Vector2(22.0, 17.0)
const GAUGE_SIZE := Vector2(84.0, 7.0)

# Fila de afecciones (partymemberinfoboard.py:65-145): 9 iconos 12x12 en y=24, paso 12.
const AFFECT_Y := 24.0
const AFFECT_SIZE := Vector2(12.0, 12.0)
# Orden e (x) EXACTOS de partyAffectImageList (uiparty.py:104-112 / partymemberinfoboard.py).
const AFFECT_DEFS := [
	{"name": "Experience", "x": 22.0},
	{"name": "Attacker", "x": 34.0},
	{"name": "Defender", "x": 46.0},
	{"name": "Buffer", "x": 34.0},
	{"name": "SkillMaster", "x": 46.0},
	{"name": "TimeBonus", "x": 58.0},
	{"name": "RegenBonus", "x": 70.0},
	{"name": "IncreaseArea150", "x": 82.0},
	{"name": "IncreaseArea200", "x": 94.0},
]

# Placeholder inerte de nombre: sin backend de grupo no hay integrante (uiparty.py:617 usa
# PARTY_MEMBER_OFFLINE al no tener nombre). Se muestra "—" para señalar la ranura vacía.
const EMPTY_NAME := "—"

const _NAME_COLOR := Color(0.76, 0.76, 0.76)  # UNLINK_COLOR (uiparty.py:20): miembro sin vid.
const _NAME_BAR_COLOR := Color(0.0, 0.0, 0.0, 0.6)  # 0x99000000.
const _FRAME_COLOR := Color(0.40, 0.37, 0.33, 0.85)
const _GAUGE_FRAME := Color(0.45, 0.14, 0.12, 0.90)  # gauge "red" (vacío, sin dato de vida).
const _AFFECT_COLOR := Color(0.55, 0.52, 0.40, 0.90)

var textures: Dictionary = {}
# Boards de miembro creados una sola vez en _init (inertes: sin sistema de grupo).
var _member_boards: Array[Control] = []


func _init(ui_textures: Dictionary) -> void:
	textures = ui_textures
	custom_minimum_size = Vector2(BOARD_SIZE.x, BOARD_STEP * float(MAX_MEMBERS))
	size = custom_minimum_size
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for index: int in range(MAX_MEMBERS):
		var board := _make_member_board(index)
		add_child(board)
		_member_boards.append(board)


# --- Construcción de la vista (una sola vez) --------------------------------

# Un board de miembro (partymemberinfoboard.py) apilado en su posición canónica
# (y = index * 38). Todos los widgets van INERTES: botón de estado deshabilitado, nombre
# vacío, gauge sin dato y afecciones ocultas.
func _make_member_board(index: int) -> Control:
	var board := Control.new()
	board.name = "PartyMemberBoard%d" % index
	board.position = Vector2(0.0, float(index) * BOARD_STEP)
	board.custom_minimum_size = BOARD_SIZE
	board.size = BOARD_SIZE
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE

	_build_state_button(board)
	_build_name_bar(board)
	_build_gauge(board)
	_build_affects(board)
	return board


# Botón de estado (StateButton, party_state_normal_01.sub 22x36). Asset ausente del manifest:
# marco anotado a su cota canónica. Inerte (deshabilitado): sin grupo no hay estado que fijar.
func _build_state_button(board: Control) -> void:
	var button := Button.new()
	button.name = "StateButton"
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.position = STATE_BUTTON_POS
	button.custom_minimum_size = STATE_BUTTON_SIZE
	button.size = STATE_BUTTON_SIZE
	button.tooltip_text = "Estado del miembro (inerte hasta que exista el sistema de grupo)"

	var frame := ColorRect.new()
	frame.name = "Frame"
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.color = _FRAME_COLOR
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.show_behind_parent = true
	button.add_child(frame)

	button.disabled = true
	board.add_child(button)


# Barra de nombre (NameSlot 84x17, negro semitransparente) con el texto del integrante.
func _build_name_bar(board: Control) -> void:
	var bar := ColorRect.new()
	bar.name = "NameSlot"
	bar.position = NAME_BAR_POS
	bar.size = NAME_BAR_SIZE
	bar.color = _NAME_BAR_COLOR
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var text := Label.new()
	text.name = "NamePrint"
	text.text = EMPTY_NAME  # Inerte: ranura de miembro vacía, sin integrante.
	text.position = NAME_TEXT_OFFSET
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_font_size_override("font_size", 11)
	text.add_theme_color_override("font_color", _NAME_COLOR)
	bar.add_child(text)
	board.add_child(bar)


# Gauge de vida (84 wide, "red"). Asset ausente del manifest: marco anotado rojo a su cota
# canónica, VACÍO (sin dato de vida: no hay sistema de grupo). El motor lo llena con
# SetPercentage; aquí queda al 0%.
func _build_gauge(board: Control) -> void:
	var gauge := ColorRect.new()
	gauge.name = "Gauge"
	gauge.position = GAUGE_POS
	gauge.size = GAUGE_SIZE
	gauge.color = _GAUGE_FRAME
	gauge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gauge.tooltip_text = "Vida del miembro (sin dato: inerte)"
	board.add_child(gauge)


# Fila de 9 afecciones (party_affect_*.sub 12x12). Assets ausentes del manifest: indicadores
# anotados a su cota canónica, OCULTOS (visible=false), igual que en el original hasta que
# el integrante recibe una afección (SetAffect, uiparty.py:291-301).
func _build_affects(board: Control) -> void:
	for def: Dictionary in AFFECT_DEFS:
		var icon := ColorRect.new()
		icon.name = "Affect_%s" % str(def.name)
		icon.position = Vector2(float(def.x), AFFECT_Y)
		icon.size = AFFECT_SIZE
		icon.color = _AFFECT_COLOR
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# Inerte: sin sistema de grupo no hay afecciones que mostrar.
		icon.visible = false
		board.add_child(icon)


# --- Ciclo de vida (paridad con LegacyBoard, sin marco propio) --------------

func show_window() -> void:
	visible = true
	move_to_front()


func hide_window() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func toggle_window() -> void:
	if visible:
		hide_window()
	else:
		show_window()


# --- Render -----------------------------------------------------------------

# Fail-closed: sólo valida el estado. El grupo no está implementado, así que los boards
# permanecen inertes; render() existe para el contrato del HUD (paridad con las otras
# ventanas) y para no romper cuando el mundo refresca la UI. Idempotente.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return
	# Sin backend de grupo: nada que pintar. Cuando exista se poblarán aquí los boards
	# (nombre, vida, estado y afecciones) sin mover geometría.


# --- Accesores (para el HUD y los tests) ------------------------------------

func member_board_count() -> int:
	return _member_boards.size()


func member_board(index: int) -> Control:
	if index < 0 or index >= _member_boards.size():
		return null
	return _member_boards[index]


# Nº de iconos de afección por board (9 canónicos), leído del primer board.
func affect_icon_count() -> int:
	if _member_boards.is_empty():
		return 0
	var count := 0
	for child: Node in _member_boards[0].get_children():
		if child is ColorRect and str(child.name).begins_with("Affect_"):
			count += 1
	return count
