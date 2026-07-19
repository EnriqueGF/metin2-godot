class_name ExchangeWindow
extends LegacyBoard

## Ventana de INTERCAMBIO (comercio entre jugadores) recompuesta 1:1 desde el
## cliente original. Extiende LegacyBoard (marco 9-slice de root/ui.py, barra de
## título arrastrable y botón de cierre), igual que inventory_window.gd /
## character_window.gd / skill_window.gd; esta clase coloca DENTRO de `content` los
## mismos widgets del script legacy usando sus coordenadas EXACTAS.
##
## PROVENANCE (todas las cotas de client-0.4.1/bin/pack):
##   - board: uiscript/uiscript/exchangedialog.py:5-27 -> ExchangeDialog 282x167,
##     estilo ("movable","float").
##   - barra de título: exchangedialog.py:32-46 -> TitleBar en (8,8) w=266 color gray,
##     TitleName centrado en (133,3) = uiScriptLocale.EXCHANGE_TITLE (formateado con el
##     nombre del otro jugador en root/uiexchange.py:84). LegacyBoard aporta la barra.
##   - divisor central: exchangedialog.py:50-57 -> Middle_Bar image middlebar.sub (4x129,
##     etc/ymir work/ui/game/windows/middlebar.sub) en (139,31).
##   - lado propio "Owner" (YO, a la DERECHA): exchangedialog.py:61-69 -> window (144,33)
##     130x130. Rejilla Owner_Slot grid_table 4x3 (exchangedialog.py:77-89) en (0,0) paso
##     32/32 = 12 celdas slot_base.sub. Owner_Money button (0,102) parameter_slot_02.sub
##     con Owner_Money_Value (59,2) alineado a la derecha (exchangedialog.py:92-117).
##     Owner_Accept_Light (62,101) accept_button_off/on (exchangedialog.py:119-129).
##     Owner_Accept_Button toggle (85,101) small_button (exchangedialog.py:130-142).
##   - lado ajeno "Target" (EL OTRO, a la IZQUIERDA): exchangedialog.py:147-155 -> window
##     (10,33) 130x130. Target_Slot grid_table 4x3 (exchangedialog.py:159-176). Target_Money
##     image (0,102) parameter_slot_02.sub + Target_Money_Value (59,2) derecha
##     (exchangedialog.py:177-200). Target_Accept_Light (62,101) (exchangedialog.py:201-211).
##     El lado ajeno NO lleva botón Aceptar (sólo tú aceptas tu oferta).
##   - nº de celdas por lado: PythonExchange.h:13 EXCHANGE_ITEM_MAX_NUM = 12 (= 4x3), el
##     mismo que recorre root/uiexchange.py:154 (RefreshOwnerSlot) / :163 (RefreshTargetSlot).
##
## Tamaños de asset (recortes .sub del original, verificados):
##   slot_base.sub 32x32, parameter_slot_02.sub 61x18, accept_button_off.sub 20x20,
##   small_button_01.sub 43x21, middlebar.sub 4x129.
##
## ESTADO INERTE / nota de fidelidad honesta:
## El sistema de intercambio entre jugadores AÚN NO EXISTE (no hay módulo `exchange`,
## ni paquetes SendExchange*). Esta ventana es una recreación FIEL del LAYOUT, no
## funcionalidad de trueque: reproduce el marco, las dos rejillas de 12 celdas, los
## campos de yang y las luces/botón de aceptar en sus cotas canónicas, todo en estado
## inerte (celdas vacías, yang 0, luces apagadas, botón deshabilitado). NO inventa
## ofertas ni al otro jugador. Cuando exista el backend de intercambio se poblará aquí
## sin mover geometría (RefreshOwnerSlot/RefreshTargetSlot del original).
##
## Assets ausentes del manifest legacy (parameter_slot_02.sub, accept_button_*.sub y
## middlebar.sub no se publican hoy): se dibujan como marcos/indicadores anotados con
## ColorRect a su tamaño canónico, igual que los separadores de quest_window.gd /
## skill_window.gd; el botón Aceptar sí usa las piezas small_button del catálogo.

const OnlineClientState = preload("res://client/online/online_client_state.gd")

# Board de la ventana (exchangedialog.py:26-27: ExchangeDialog 282x167).
const BOARD_SIZE := Vector2(282.0, 167.0)

# Divisor central Middle_Bar (exchangedialog.py:54-57): middlebar.sub 4x129 en (139,31).
const MIDDLE_BAR_POS := Vector2(139.0, 31.0)
const MIDDLE_BAR_SIZE := Vector2(4.0, 129.0)

# Origen de cada lado (window del uiscript). YO a la DERECHA, el OTRO a la IZQUIERDA.
const OWNER_ORIGIN := Vector2(144.0, 33.0)   # exchangedialog.py:65-66
const TARGET_ORIGIN := Vector2(10.0, 33.0)   # exchangedialog.py:151-152
const SIDE_SIZE := Vector2(130.0, 130.0)     # exchangedialog.py:68-69 / 154-155

# Rejilla de oferta: grid_table 4x3 en (0,0) paso 32/32 (exchangedialog.py:82-87 / 168-173).
const GRID_COLUMNS := 4
const GRID_ROWS := 3
# EXCHANGE_ITEM_MAX_NUM = 12 (PythonExchange.h:13), lo que recorre uiexchange.py:154/163.
const GRID_CELLS := GRID_COLUMNS * GRID_ROWS  # 12
const GRID_ORIGIN := Vector2(0.0, 0.0)
const CELL_STEP := 32.0
const SLOT_SIZE := Vector2(32.0, 32.0)

# Campo de yang: parameter_slot_02.sub (61x18) en (0,102); valor (59,2) a la derecha
# (exchangedialog.py:95-115 Owner / :181-197 Target).
const MONEY_POS := Vector2(0.0, 102.0)
const MONEY_SIZE := Vector2(61.0, 18.0)
const MONEY_VALUE_POS := Vector2(59.0, 2.0)

# Luz de "Aceptar": accept_button_off.sub (20x20) en (62,101) (exchangedialog.py:123-124 / 205-206).
const ACCEPT_LIGHT_POS := Vector2(62.0, 101.0)
const ACCEPT_LIGHT_SIZE := Vector2(20.0, 20.0)

# Botón "Aceptar" (sólo lado propio): small_button (43x21) en (85,101) (exchangedialog.py:134-135).
const ACCEPT_BUTTON_POS := Vector2(85.0, 101.0)
const ACCEPT_BUTTON_SIZE := Vector2(43.0, 21.0)

const _FONT_COLOR := Color(0.95, 0.92, 0.80)
const _GOLD_COLOR := Color(0.96, 0.82, 0.32)
const _FRAME_COLOR := Color(0.40, 0.37, 0.33, 0.85)
const _FRAME_FILL := Color(0.10, 0.09, 0.08, 0.60)
const _LIGHT_OFF_COLOR := Color(0.28, 0.26, 0.22, 0.90)
const _CAPTION_COLOR := Color(0.94, 0.88, 0.66)

# Celdas creadas una sola vez en _init (inertes: sin backend de intercambio).
var _owner_slots: Array[Control] = []
var _target_slots: Array[Control] = []
var _owner_money_label: Label
var _target_money_label: Label
var _accept_button: Button


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "INTERCAMBIO")
	_build_middle_bar()
	# Lado propio (YO), derecha: rejilla + yang + luz + botón Aceptar.
	_owner_slots = _build_side_grid(OWNER_ORIGIN, "Owner")
	_owner_money_label = _build_money_field(OWNER_ORIGIN, "Owner")
	_build_accept_light(OWNER_ORIGIN, "Owner")
	_build_accept_button(OWNER_ORIGIN)
	# Lado ajeno (EL OTRO), izquierda: rejilla + yang + luz (sin botón Aceptar).
	_target_slots = _build_side_grid(TARGET_ORIGIN, "Target")
	_target_money_label = _build_money_field(TARGET_ORIGIN, "Target")
	_build_accept_light(TARGET_ORIGIN, "Target")


# --- Construcción de la vista (una sola vez) --------------------------------

# Divisor central (middlebar.sub). No está en el manifest legacy: se dibuja como una
# barra fina anotada a su tamaño canónico (4x129), igual que los separadores de las
# otras ventanas fieles.
func _build_middle_bar() -> void:
	var bar := ColorRect.new()
	bar.name = "MiddleBar"
	bar.position = MIDDLE_BAR_POS
	bar.size = MIDDLE_BAR_SIZE
	bar.color = _FRAME_COLOR
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(bar)


# Rejilla de oferta de un lado: 12 celdas 32x32 en 4x3, paso 32. Origen relativo al
# window del lado (Owner/Target). Devuelve las celdas en orden de índice canónico
# (fila*4 + columna), el mismo con el que uiexchange.py llama a SetItemSlot(i, ...).
func _build_side_grid(origin: Vector2, side: String) -> Array[Control]:
	var cells: Array[Control] = []
	for row: int in range(GRID_ROWS):
		for col: int in range(GRID_COLUMNS):
			var index := row * GRID_COLUMNS + col
			var cell := _make_slot_cell()
			cell.name = "%s_Slot%02d" % [side, index]
			cell.position = (
				origin + GRID_ORIGIN + Vector2(float(col) * CELL_STEP, float(row) * CELL_STEP)
			)
			content.add_child(cell)
			cells.append(cell)
	return cells


# Campo de yang de un lado (parameter_slot_02.sub 61x18) con el valor a la derecha.
# El asset no está en el manifest: marco anotado (ColorRect) a su tamaño canónico.
func _build_money_field(origin: Vector2, side: String) -> Label:
	var frame := ColorRect.new()
	frame.name = "%s_Money" % side
	frame.position = origin + MONEY_POS
	frame.size = MONEY_SIZE
	frame.color = _FRAME_FILL
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(frame)

	var border := ColorRect.new()
	border.name = "Border"
	border.position = Vector2.ZERO
	border.size = MONEY_SIZE
	border.color = Color(0, 0, 0, 0)
	border.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(border)

	var value := Label.new()
	value.name = "Value"
	# Valor alineado a la derecha; el ancho llega hasta MONEY_VALUE_POS.x (59) como en
	# el uiscript (text_horizontal_align "right" con x=59 dentro del marco de 61).
	value.position = Vector2(2.0, MONEY_VALUE_POS.y - 1.0)
	value.size = Vector2(MONEY_VALUE_POS.x - 2.0, MONEY_SIZE.y)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value.add_theme_font_size_override("font_size", 11)
	value.add_theme_color_override("font_color", _GOLD_COLOR)
	value.text = "0"  # Inerte: sin backend de intercambio, la oferta de yang es 0.
	frame.add_child(value)
	return value


# Luz de "Aceptar" (accept_button_off/on). Sin backend permanece apagada ("off"). El
# asset no está en el manifest: indicador cuadrado anotado (20x20) a su cota canónica.
func _build_accept_light(origin: Vector2, side: String) -> void:
	var light := ColorRect.new()
	light.name = "%s_AcceptLight" % side
	light.position = origin + ACCEPT_LIGHT_POS
	light.size = ACCEPT_LIGHT_SIZE
	light.color = _LIGHT_OFF_COLOR
	light.mouse_filter = Control.MOUSE_FILTER_IGNORE
	light.tooltip_text = "Luz de confirmación (apagada: nadie ha aceptado)"
	content.add_child(light)


# Botón "Aceptar" del lado propio (small_button + texto EXCHANGE_ACCEPT). Deshabilitado
# hasta que exista el backend de intercambio: aquí no envía SendExchangeAcceptPacket.
func _build_accept_button(origin: Vector2) -> void:
	var button := Button.new()
	button.name = "Owner_AcceptButton"
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = ACCEPT_BUTTON_SIZE
	button.size = ACCEPT_BUTTON_SIZE
	button.position = origin + ACCEPT_BUTTON_POS
	button.text = "Aceptar"
	button.tooltip_text = "Aceptar el intercambio (inerte hasta que exista el sistema de comercio)"
	button.add_theme_font_size_override("font_size", 10)
	button.add_theme_color_override("font_color", _FONT_COLOR)

	var bg := _texture("button_small_01")
	if bg != null:
		var bg_rect := TextureRect.new()
		bg_rect.name = "Bg"
		bg_rect.texture = bg
		bg_rect.stretch_mode = TextureRect.STRETCH_SCALE
		bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg_rect.show_behind_parent = true
		button.add_child(bg_rect)

	# Inerte: sin sistema de comercio no hay a quién aceptar la oferta.
	button.disabled = true
	content.add_child(button)
	_accept_button = button


# Celda base de oferta: la misma pieza canónica que usan inventario/skills/quickslots
# (taskbar_slot_base = slot_base.sub, 32x32). Inerte (mouse IGNORE) para no bloquear el
# arrastre de la ventana; lleva un Icon oculto donde el futuro backend de intercambio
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
	# Vacío hasta que exista el sistema de comercio: NO se inventan ítems ofertados.
	icon.visible = false
	cell.add_child(icon)
	return cell


# --- Render -----------------------------------------------------------------

# Fail-closed: sólo valida el estado. El intercambio no está implementado, así que
# las dos rejillas quedan vacías, el yang a 0 y las luces apagadas; render() existe
# para el contrato del HUD (paridad con las otras ventanas) y para no romper cuando el
# mundo refresca la UI. Idempotente.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return
	# Sin backend de intercambio: nada que pintar. Cuando exista se poblarán aquí las
	# celdas de _owner_slots / _target_slots y los campos de yang.


# --- Accesores (para el HUD y los tests) ------------------------------------

func owner_slot_count() -> int:
	return _owner_slots.size()


func target_slot_count() -> int:
	return _target_slots.size()
