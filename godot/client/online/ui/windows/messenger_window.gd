class_name MessengerWindow
extends LegacyBoard

## Ventana de MENSAJERO / lista de amigos recompuesta 1:1 desde el cliente original.
## Extiende LegacyBoard (marco 9-slice de root/ui.py, barra de título arrastrable y
## botón de cierre), igual que inventory_window.gd / skill_window.gd / exchange_window.gd;
## esta clase coloca DENTRO de `content` los mismos widgets del script legacy usando sus
## coordenadas EXACTAS.
##
## PROVENANCE (todas las cotas de client-0.4.1/bin/pack):
##   - board: uiscript/uiscript/messengerwindow.py:6-30 -> MessengerWindow 170x300,
##     estilo ("movable","float"), hijo "board" de tipo "board_with_titlebar" que cubre
##     todo el marco (0,0 170x300) con title uiScriptLocale.MESSENGER_TITLE (= "Friends"
##     en locale_en/locale/en/locale_interface.txt:198; aquí "Amigos"). LegacyBoard aporta
##     ese marco con barra de título y botón de cierre.
##   - barra de scroll: messengerwindow.py:32-40 -> ScrollBar type "scrollbar" en (27,40)
##     size=100 con horizontal_align "right". El motor coloca los align-right con
##     left = parentWidth - x (EterPythonLib/PythonWindow.cpp:283-284), luego 170-27 = 143.
##     Ancho de la barra 15 (public/scrollbar_middle_button_01.sub = 15x32).
##   - lista de contactos: root/uimessenger.py -> MessengerWindow.START_POSITION = 40
##     (uimessenger.py:315), filas de 20px (__LocateMember: yPos += 20, uimessenger.py:467),
##     cada item en x = 20 + GetStepWidth() (uimessenger.py:463). El header de grupo tiene
##     stepWidth 0 (MessengerItem.GetStepWidth, uimessenger.py:64-65) y el miembro 15
##     (MessengerMemberItem.GetStepWidth, uimessenger.py:132-133). El icono va en (0,0) del
##     item y el texto en (20,2) (uimessenger.py:32-33). Iconos:
##       open/close de grupo  15x15 (messenger_list_open/close.sub, uimessenger.py:170-171),
##       online/offline miembro 15x16 (messenger_list_online/offline.sub, uimessenger.py:122-123).
##   - grupos por defecto: __AddGroup (uimessenger.py:471-480) crea SIEMPRE dos grupos
##     abiertos: FRIEND (MESSENGER_FRIEND, "Amigos") y GUILD (MESSENGER_GUILD, "Gremio").
##     El grupo Familia (lover) es dinámico (OnAddLover) y aquí no existe. Un grupo abierto
##     y vacío muestra un item MESSENGER_EMPTY_LIST ("Lista vacía", uimessenger.py:614-617).
##   - botones inferiores: messengerwindow.py:3-4/42-109 -> BUTTON_START_X_POS=-60,
##     BUTTON_X_STEP=40; los cuatro botones (AddFriend/Whisper/Remove/Guild) van en y=30 con
##     horizontal_align "center" y vertical_align "bottom". El motor coloca vertical-bottom
##     con top = parentHeight - y (PythonWindow.cpp:233-234) => 300-30 = 270, y horizontal-
##     center con left = parentWidth/2 - width/2 + x (PythonWindow.cpp:286-287). Cada botón
##     mide 21x18 (messenger_*_01.sub en Windows.dds).
##
## Tamaños de asset (recortes .sub del original, verificados en Windows.dds):
##   messenger_add_friend/whisper/delete/guild_01.sub 21x18, messenger_list_online/offline.sub
##   15x16, messenger_list_open/close.sub 15x15, scrollbar_middle_button_01.sub 15x32.
##
## ESTADO INERTE / nota de fidelidad honesta:
## El sistema de mensajería/amigos AÚN NO EXISTE (no hay módulo `messenger`, ni paquetes
## SendMessengerAdd*/whisper). Esta ventana es una recreación FIEL del LAYOUT, no
## funcionalidad social: reproduce el marco, la barra de scroll, la lista con los dos
## grupos canónicos (Amigos/Gremio) abiertos y vacíos, y los cuatro botones, todo en estado
## inerte (sin contactos, botones deshabilitados). NO inventa amigos ni miembros de gremio.
## Cuando existan los sistemas de mensajería y gremio se poblará aquí la lista sin mover
## geometría (OnRefreshList/__LocateMember del original).
##
## Assets ausentes del manifest legacy (messenger_*.sub, messenger_list_*.sub y la barra de
## scroll no se publican hoy): se dibujan como marcos/indicadores anotados con ColorRect a su
## tamaño canónico, igual que los separadores de skill_window.gd / exchange_window.gd. El
## marco (board) y el botón de cierre sí usan las piezas del catálogo vía LegacyBoard.

const OnlineClientState = preload("res://client/online/online_client_state.gd")

# Board de la ventana (messengerwindow.py:27-28: MessengerWindow 170x300).
const BOARD_SIZE := Vector2(170.0, 300.0)

# Barra de scroll (messengerwindow.py:32-40): en (27,40) size=100 align-right ->
# left = 170-27 = 143 (PythonWindow.cpp:283-284). Ancho 15 (scrollbar_middle_button_01.sub).
const SCROLLBAR_POS := Vector2(143.0, 40.0)
const SCROLLBAR_SIZE := Vector2(15.0, 100.0)

# Lista de contactos (uimessenger.py:315/463/467): primera fila en y=40, filas de 20px,
# item en x = 20 + stepWidth (grupo 0, miembro 15).
const LIST_START_Y := 40.0
const ROW_HEIGHT := 20.0
const ROW_X := 20.0
const MEMBER_STEP := 15.0
# Icono en (0,0) del item, texto en (20,2) (uimessenger.py:32-33).
const ICON_OFFSET := Vector2(0.0, 0.0)
const TEXT_OFFSET := Vector2(20.0, 2.0)
# Iconos canónicos (Windows.dds): open/close 15x15, online/offline 15x16.
const GROUP_ICON_SIZE := Vector2(15.0, 15.0)
const MEMBER_ICON_SIZE := Vector2(15.0, 16.0)

# Botones inferiores (messengerwindow.py:3-4): step 40 desde -60; y=30 vertical-bottom ->
# top = 300-30 = 270; cada botón 21x18.
const BUTTON_START_X := -60.0
const BUTTON_X_STEP := 40.0
const BUTTON_Y_FROM_BOTTOM := 30.0
const BUTTON_SIZE := Vector2(21.0, 18.0)
# Tooltips canónicos (locale_en/locale/en/locale_interface.txt:194-200), en español.
const BUTTON_DEFS := [
	{"name": "AddFriendButton", "tip": "Añadir amigo", "caption": "+"},
	{"name": "WhisperButton", "tip": "Susurrar", "caption": "W"},
	{"name": "RemoveButton", "tip": "Eliminar amigo", "caption": "-"},
	{"name": "GuildButton", "tip": "Abrir ventana de gremio", "caption": "G"},
]

# Lista canónica en el estado por defecto (uimessenger.py:471-480/599-617): dos grupos
# abiertos (Amigos/Gremio), cada uno vacío -> un item MESSENGER_EMPTY_LIST debajo.
const FRIEND_GROUP_LABEL := "Amigos"   # localeInfo.MESSENGER_FRIEND
const GUILD_GROUP_LABEL := "Gremio"    # localeInfo.MESSENGER_GUILD
const EMPTY_LIST_LABEL := "Lista vacía"  # localeInfo.MESSENGER_EMPTY_LIST

const _FONT_COLOR := Color(0.95, 0.92, 0.80)
const _CAPTION_COLOR := Color(0.94, 0.88, 0.66)
const _DIM_COLOR := Color(0.70, 0.66, 0.58)
const _FRAME_COLOR := Color(0.40, 0.37, 0.33, 0.85)
const _FRAME_FILL := Color(0.10, 0.09, 0.08, 0.60)
const _ICON_COLOR := Color(0.55, 0.66, 0.42, 0.90)  # indicador de grupo "abierto"

# Widgets creados una sola vez en _init (inertes: sin backend de mensajería).
var _group_rows: Array[Control] = []
var _list_rows: Array[Control] = []
var _buttons: Array[Button] = []
var _scrollbar: Control


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "Amigos")  # uiScriptLocale.MESSENGER_TITLE = "Friends"
	_build_scrollbar()
	_build_list()
	_build_buttons()


# --- Construcción de la vista (una sola vez) --------------------------------

# Barra de scroll (ScrollBar). El asset no está en el manifest: se dibuja como una pista
# vertical anotada a su cota canónica (15x100 en (143,40)). Inerte (sin lista que
# desplazar); en el original sólo aparece cuando la lista excede la página.
func _build_scrollbar() -> void:
	var track := ColorRect.new()
	track.name = "ScrollBar"
	track.position = SCROLLBAR_POS
	track.size = SCROLLBAR_SIZE
	track.color = _FRAME_FILL
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.tooltip_text = "Barra de scroll (inerte: la lista de contactos está vacía)"
	content.add_child(track)
	_scrollbar = track


# Lista de contactos en el estado por defecto del cliente: los dos grupos canónicos
# (Amigos/Gremio) abiertos, cada uno con un item "Lista vacía" debajo. Reproduce el orden
# y las cotas de OnRefreshList/__LocateMember (uimessenger.py:599-617/442-469).
func _build_list() -> void:
	var row_index := 0
	for group_def: Dictionary in [
		{"label": FRIEND_GROUP_LABEL, "name": "FriendGroup"},
		{"label": GUILD_GROUP_LABEL, "name": "GuildGroup"},
	]:
		var group := _make_group_row(str(group_def.name), str(group_def.label), row_index)
		content.add_child(group)
		_group_rows.append(group)
		_list_rows.append(group)
		row_index += 1
		# Grupo abierto y vacío -> item MESSENGER_EMPTY_LIST (uimessenger.py:614-617).
		var empty := _make_empty_row("%sEmpty" % str(group_def.name), row_index)
		content.add_child(empty)
		_list_rows.append(empty)
		row_index += 1


# Fila de cabecera de grupo: icono open/close (15x15) en el borde izquierdo + nombre.
# stepWidth 0 -> x = 20 (uimessenger.py:64-65/463).
func _make_group_row(row_name: String, label: String, row_index: int) -> Control:
	var row := Control.new()
	row.name = row_name
	row.position = Vector2(ROW_X, LIST_START_Y + float(row_index) * ROW_HEIGHT)
	row.size = Vector2(BOARD_SIZE.x - ROW_X * 2.0, ROW_HEIGHT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# Indicador de grupo abierto (messenger_list_open.sub, ausente del manifest): anotado.
	var icon := ColorRect.new()
	icon.name = "OpenIcon"
	icon.position = ICON_OFFSET
	icon.size = GROUP_ICON_SIZE
	icon.color = _ICON_COLOR
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.tooltip_text = "Grupo abierto"
	row.add_child(icon)

	var text := Label.new()
	text.name = "Name"
	text.text = label
	text.position = TEXT_OFFSET
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_font_size_override("font_size", 12)
	text.add_theme_color_override("font_color", _CAPTION_COLOR)
	row.add_child(text)
	return row


# Fila "Lista vacía": un MessengerItem base (sin icono cargado), sólo el texto en (20,2).
func _make_empty_row(row_name: String, row_index: int) -> Control:
	var row := Control.new()
	row.name = row_name
	row.position = Vector2(ROW_X, LIST_START_Y + float(row_index) * ROW_HEIGHT)
	row.size = Vector2(BOARD_SIZE.x - ROW_X * 2.0, ROW_HEIGHT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var text := Label.new()
	text.name = "Name"
	text.text = EMPTY_LIST_LABEL
	text.position = TEXT_OFFSET
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_font_size_override("font_size", 11)
	text.add_theme_color_override("font_color", _DIM_COLOR)
	row.add_child(text)
	return row


# Cuatro botones inferiores (AddFriend/Whisper/Remove/Guild). Los assets messenger_*.sub no
# están en el manifest: cada botón se dibuja como un marco anotado a su tamaño canónico
# (21x18) con una letra guía. Todos INERTES (deshabilitados) sin backend de mensajería;
# en el original Whisper/Remove arrancan deshabilitados hasta seleccionar un contacto
# (uimessenger.py:379-380) y AddFriend/Guild están habilitados (aquí también inertes).
func _build_buttons() -> void:
	var top := BOARD_SIZE.y - BUTTON_Y_FROM_BOTTOM
	for index: int in range(BUTTON_DEFS.size()):
		var def: Dictionary = BUTTON_DEFS[index]
		var offset := BUTTON_START_X + BUTTON_X_STEP * float(index)
		var left := BOARD_SIZE.x / 2.0 - BUTTON_SIZE.x / 2.0 + offset
		var button := Button.new()
		button.name = str(def.name)
		button.flat = true
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = BUTTON_SIZE
		button.size = BUTTON_SIZE
		button.position = Vector2(left, top)
		button.text = str(def.caption)
		button.tooltip_text = "%s (inerte hasta que exista el sistema de mensajería)" % str(def.tip)
		button.add_theme_font_size_override("font_size", 10)
		button.add_theme_color_override("font_color", _FONT_COLOR)

		var frame := ColorRect.new()
		frame.name = "Frame"
		frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		frame.color = _FRAME_COLOR
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.show_behind_parent = true
		button.add_child(frame)

		# Inerte: sin sistema de mensajería/gremio ninguno de los cuatro actúa.
		button.disabled = true
		content.add_child(button)
		_buttons.append(button)


# --- Render -----------------------------------------------------------------

# Fail-closed: sólo valida el estado. La mensajería no está implementada, así que la lista
# queda con los dos grupos vacíos; render() existe para el contrato del HUD (paridad con las
# otras ventanas) y para no romper cuando el mundo refresca la UI. Idempotente.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return
	# Sin backend de mensajería: nada que pintar. Cuando exista se poblarán aquí las filas
	# de contactos bajo cada grupo (OnRefreshList del original), sin mover geometría.


# --- Accesores (para el HUD y los tests) ------------------------------------

func group_row_count() -> int:
	return _group_rows.size()


func list_row_count() -> int:
	return _list_rows.size()


func button_count() -> int:
	return _buttons.size()
