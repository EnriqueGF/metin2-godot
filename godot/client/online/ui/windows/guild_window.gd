class_name GuildWindow
extends LegacyBoard

## Ventana de GREMIO recompuesta 1:1 desde el cliente original, con sus SEIS páginas
## conmutables por pestañas. Extiende LegacyBoard (marco 9-slice de root/ui.py, barra de
## título arrastrable y botón de cierre), igual que quest/skill/exchange/safebox/messenger/
## party. Recreación FIEL del LAYOUT en estado INERTE: el sistema de gremios AÚN NO EXISTE
## (no hay módulo `guild`, ni `net.GetGuildID`, ni paquetes de gremio), así que ningún dato
## real se puebla y todos los botones van deshabilitados. NO se inventan gremios, miembros,
## rangos ni habilidades de clientes posteriores.
##
## PROVENANCE (todas las cotas de client-0.4.1/bin/pack):
##   - Board: uiscript/uiscript/guildwindow.py:6-27 -> "GuildWindow" 376x356, estilo
##     ("movable","float"), hijo "Board" de tipo "board_with_titlebar" que cubre todo el marco
##     (0,0 376x356) con title uiScriptLocale.GUILD_NAME ("Gremio", locale_es .../locale_game
##     GUILD_NAME). LegacyBoard aporta ese marco con barra de título y botón de cierre.
##   - TabControl: guildwindow.py:33-180 -> "window" en (0,328) 376x37 con SEIS tabs
##     (Tab_01..Tab_06, imágenes tab_N.sub que ocupan toda la tira 376x37, una por estado
##     seleccionado) y SEIS radio_button (Tab_Button_01..06) en (6,5)53x27 / (61,5)67x27 /
##     (130,5)60x27 / (192,5)60x27 / (254,5)60x27 / (316,5)55x27. Los tab_N.sub son assets de
##     locale (LOCALE_PATH+"tab_N.sub", locale_xx/ui/guild/guild.dds) que NO están en el
##     manifest; aquí cada pestaña se dibuja como un botón-región anotado a su cota canónica.
##   - Mapa pestaña->página (root/uiguild.py:890-905 tabButtonDict / 881-888 pageName):
##       Tab_Button_01 -> GUILD_INFO  (guildwindow_guildinfopage[_eu].py)  "Información de Gremio"
##       Tab_Button_02 -> BOARD       (guildwindow_boardpage.py)           "Pizarra"
##       Tab_Button_03 -> MEMBER      (guildwindow_memberpage.py)          "Miembros del Gremio"
##       Tab_Button_04 -> BASE_INFO   (guildwindow_baseinfopage.py)        "Información Básica"
##       Tab_Button_05 -> SKILL       (guildwindow_guildskillpage.py)      "Habilidades del Gremio"
##       Tab_Button_06 -> GRADE       (guildwindow_gradepage.py)           "Administración Derechos"
##   - Página por defecto: uiguild.py:957 SelectPage("GUILD_INFO"). Al conmutar, SelectPage
##     (uiguild.py:1422-1441) muestra sólo la página elegida y fija el título del board con el
##     nombre de la página: aquí `_select_page` replica esa conmutación + el retítulo.
##   - Tab BASE_INFO DESHABILITADA en el original (uiguild.py:950
##     self.tabButtonDict["BASE_INFO"].Disable()); la tab SKILL sólo se deshabilita si
##     DISABLE_GUILD_SKILL, que en este pack es False (uiguild.py:24), así que SKILL va activa.
##   - Todas las páginas comparten marco interior x=8, y=30, 360x298 (cada *page.py:8-14).
##
## PROVENANCE por página (elementos principales; el detalle en cada _build_*_page):
##   - GUILD_INFO: se recrea la variante EUROPEA (guildwindow_guildinfopage_eu.py), que es la
##     que carga un cliente español (uiguild.py:851-859, IsEUROPE()); añade la fila "Yang"
##     (GuildMoney) respecto a la base. Columna de info con 8 filas etiqueta+valor + botón
##     Invertir, título de símbolo con su recuadro + 2 botones de subida, y bloque de gremio
##     enemigo con 6 ranuras + 6 botones Cancelar + botón Declarar Guerra.
##   - BOARD (guildwindow_boardpage.py): cabeceras Nombre/Mensaje, botón refrescar, línea de
##     comentario (editline) + botón enviar. La lista de comentarios se construye dinámicamente
##     en root/uiguild.py (no en el uiscript): aquí queda vacía (inerte).
##   - MEMBER (guildwindow_memberpage.py): barra de scroll + 6 cabeceras; las filas de miembro
##     se crean dinámicamente en root/uiguild.py con MEMBER_LINE_COUNT=13 (uiguild.py:712,1096):
##     aquí se dibujan 13 filas-ranura inertes en su cota canónica (y=28+i*20).
##   - BASE_INFO (guildwindow_baseinfopage.py): pestaña DESHABILITADA en el original; se recrea
##     su marco (nombre base, 2 barras de recursos/construcción con 6 ranuras) por completitud.
##   - SKILL (guildwindow_guildskillpage.py): 3 rejillas (Pasivo 9, Activo 9, Estado 9x2=18) +
##     medidor de Poder del Dios Dragón + botón Recobrar Poder.
##   - GRADE (guildwindow_gradepage.py): 6 cabeceras; las 15 filas de rango se crean
##     dinámicamente en root/uiguild.py (xrange(15), uiguild.py:1280, y=22+i*18): aquí se dibujan
##     15 filas-ranura inertes (nº + nombre + 4 permisos) en su cota canónica.
##
## Assets ausentes del manifest legacy (tab_N.sub, Slot_Base, gauge, Refresh/Send buttons,
## Parameter_Slot_04...): se dibujan como marcos/indicadores (ColorRect/Label/Button) a su
## tamaño canónico y en estado inerte, igual que messenger_window.gd / party_window.gd. El
## marco (board) y el botón de cierre sí usan las piezas del catálogo vía LegacyBoard.

const OnlineClientState = preload("res://client/online/online_client_state.gd")

# Board de la ventana (guildwindow.py:13-14: GuildWindow 376x356).
const BOARD_SIZE := Vector2(376.0, 356.0)
# Título base del board (guildwindow.py:28: GUILD_NAME). SelectPage lo sobrescribe con el
# nombre de la página activa (uiguild.py:1440); aquí se hace lo mismo al arrancar.
const WINDOW_TITLE := "Gremio"

# Marco interior común a todas las páginas (cada *page.py:8-14: x=8, y=30, 360x298).
const PAGE_ORIGIN := Vector2(8.0, 30.0)
const PAGE_SIZE := Vector2(360.0, 298.0)

# TabControl (guildwindow.py:36-42: window en (0,328) 376x37).
const TAB_CONTROL_POS := Vector2(0.0, 328.0)
const TAB_CONTROL_SIZE := Vector2(376.0, 37.0)

# Pestañas en ORDEN canónico (guildwindow.py:119-178 Tab_Button_01..06 + uiguild.py:890-905
# el mapeo a páginas y uiguild.py:881-888 los títulos). `pos`/`size` son las cotas del
# radio_button relativas al TabControl; `enabled` recoge que BASE_INFO va deshabilitada
# (uiguild.py:950). `caption` es una etiqueta corta legible (los tab_N.sub, con el texto
# rasterizado, no están en el manifest); el título completo va en el board y en el tooltip.
const TAB_DEFS := [
	{
		"key": "GUILD_INFO", "title": "Información de Gremio", "caption": "Info",
		"pos": Vector2(6.0, 5.0), "size": Vector2(53.0, 27.0), "enabled": true,
	},
	{
		"key": "BOARD", "title": "Pizarra", "caption": "Pizarra",
		"pos": Vector2(61.0, 5.0), "size": Vector2(67.0, 27.0), "enabled": true,
	},
	{
		"key": "MEMBER", "title": "Miembros del Gremio", "caption": "Miemb.",
		"pos": Vector2(130.0, 5.0), "size": Vector2(60.0, 27.0), "enabled": true,
	},
	{
		"key": "BASE_INFO", "title": "Información Básica", "caption": "Base",
		"pos": Vector2(192.0, 5.0), "size": Vector2(60.0, 27.0), "enabled": false,
	},
	{
		"key": "SKILL", "title": "Habilidades del Gremio", "caption": "Habil.",
		"pos": Vector2(254.0, 5.0), "size": Vector2(60.0, 27.0), "enabled": true,
	},
	{
		"key": "GRADE", "title": "Administración Derechos", "caption": "Rangos",
		"pos": Vector2(316.0, 5.0), "size": Vector2(55.0, 27.0), "enabled": true,
	},
]
const DEFAULT_PAGE := "GUILD_INFO"  # uiguild.py:957

# Cotas canónicas de filas dinámicas (se crean en root/uiguild.py, no en el uiscript).
const MEMBER_LINE_COUNT := 13       # uiguild.py:712
const MEMBER_ROW_START_Y := 28.0    # uiguild.py:1096 (yPos = 28 + i*20)
const MEMBER_ROW_STEP := 20.0       # uiguild.py:1094 (lineStep = 20)
const GRADE_LINE_COUNT := 15        # uiguild.py:1280 (xrange(15))
const GRADE_ROW_START_Y := 22.0     # uiguild.py:1282 (yPos = 22 + i*18)
const GRADE_ROW_STEP := 18.0        # uiguild.py:1275 (lineStep = 18)

# Rejillas de la página SKILL (guildwindow_guildskillpage.py:60-153): 9 / 9 / 9x2.
const SKILL_PASSIVE_COUNT := 9
const SKILL_ACTIVE_COUNT := 9
const SKILL_AFFECT_COUNT := 18
const SKILL_CELL_STEP := 32.0       # x_step/y_step = 32

const ENEMY_GUILD_SLOT_COUNT := 6   # guildinfopage_eu.py:255-320 (EnemyGuildSlot1..6)

# Paleta (misma convención inerte que messenger_window.gd / party_window.gd).
const _TEXT := Color(0.95, 0.92, 0.80)
const _CAPTION := Color(0.94, 0.88, 0.66)
const _DIM := Color(0.70, 0.66, 0.58)
const _FRAME := Color(0.40, 0.37, 0.33, 0.85)
const _FILL := Color(0.10, 0.09, 0.08, 0.60)
const _BAR := Color(0.42, 0.37, 0.26, 0.75)
const _CELL := Color(0.14, 0.12, 0.10, 0.70)
const _TAB_ACTIVE := Color(0.30, 0.26, 0.18, 0.95)

# Estado del sistema de gremios: INERTE (aún no existe backend de gremio).
const GUILD_SYSTEM_AVAILABLE := false

# Páginas y pestañas creadas una sola vez en _init.
var _pages: Dictionary = {}         # key -> Control (marco de la página)
var _tab_buttons: Dictionary = {}   # key -> Button (región de pestaña)
var _page_titles: Dictionary = {}   # key -> String (nombre para el título del board)
var _active_page := ""
# Botones inertes (todos deshabilitados) y colecciones para tests/accesores.
var _buttons: Array[Button] = []
var _member_rows: Array[Control] = []
var _grade_rows: Array[Control] = []
var _enemy_slots: Array[Control] = []
var _skill_passive_cells: Array[Control] = []
var _skill_active_cells: Array[Control] = []
var _skill_affect_cells: Array[Control] = []


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, WINDOW_TITLE)
	for tab_def: Dictionary in TAB_DEFS:
		var key: String = tab_def.key
		_page_titles[key] = tab_def.title
		var page := _make_page(key)
		_pages[key] = page
	_build_guild_info_page(_pages["GUILD_INFO"])
	_build_board_page(_pages["BOARD"])
	_build_member_page(_pages["MEMBER"])
	_build_base_info_page(_pages["BASE_INFO"])
	_build_skill_page(_pages["SKILL"])
	_build_grade_page(_pages["GRADE"])
	_build_tab_control()
	# Página inicial (uiguild.py:957): muestra GUILD_INFO y retitula el board.
	_select_page(DEFAULT_PAGE)


# --- Infraestructura de páginas/pestañas ------------------------------------

func _make_page(key: String) -> Control:
	var page := Control.new()
	page.name = "Page_%s" % key
	page.position = PAGE_ORIGIN
	page.size = PAGE_SIZE
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.visible = false
	content.add_child(page)
	return page


# Tira de pestañas: los tab_N.sub (texto rasterizado) no están en el manifest, así que cada
# pestaña se dibuja como un botón-región anotado en su cota canónica (guildwindow.py:119-178).
# BASE_INFO va deshabilitada (uiguild.py:950). Al pulsar una pestaña activa se conmuta la página.
func _build_tab_control() -> void:
	var strip := ColorRect.new()
	strip.name = "TabControl"
	strip.position = TAB_CONTROL_POS
	strip.size = TAB_CONTROL_SIZE
	strip.color = _FILL
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(strip)

	for tab_def: Dictionary in TAB_DEFS:
		var key: String = tab_def.key
		var button := Button.new()
		button.name = "Tab_Button_%s" % key
		button.flat = true
		button.focus_mode = Control.FOCUS_NONE
		button.position = TAB_CONTROL_POS + Vector2(tab_def.pos)
		button.size = Vector2(tab_def.size)
		button.custom_minimum_size = Vector2(tab_def.size)
		button.text = str(tab_def.caption)
		button.tooltip_text = str(tab_def.title)
		button.add_theme_font_size_override("font_size", 9)
		button.add_theme_color_override("font_color", _CAPTION)

		var frame := ColorRect.new()
		frame.name = "Frame"
		frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		frame.color = _FRAME
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.show_behind_parent = true
		button.add_child(frame)

		if bool(tab_def.enabled):
			button.pressed.connect(_select_page.bind(key))
		else:
			# BASE_INFO deshabilitada en el original (uiguild.py:950): no conmuta.
			button.disabled = true
		content.add_child(button)
		_tab_buttons[key] = button


# Conmuta la página visible y retitula el board, como SelectPage (uiguild.py:1422-1441).
func _select_page(key: String) -> void:
	if not _pages.has(key):
		return
	_active_page = key
	for page_key: String in _pages:
		(_pages[page_key] as Control).visible = page_key == key
	# Resalte de la pestaña activa (equivalente al tab_N.sub mostrado en SelectPage).
	for tab_key: String in _tab_buttons:
		var tab_frame := (_tab_buttons[tab_key] as Button).get_node("Frame") as ColorRect
		if tab_frame != null:
			tab_frame.color = _TAB_ACTIVE if tab_key == key else _FRAME
	set_board_title(str(_page_titles.get(key, WINDOW_TITLE)))


# --- Página GUILD_INFO (guildwindow_guildinfopage_eu.py) --------------------

# Se recrea la variante europea (la que carga un cliente español, uiguild.py:851-859). Las
# filas de info son hijas de la barra "Guild_Info_Title_Bar" (5,10): etiqueta en bar+(3,Y),
# valor en etiqueta+(70,-2) [avg en +(108,-2)]. Aquí se aplanan a coord absoluta de página.
func _build_guild_info_page(page: Control) -> void:
	var info_bar := Vector2(5.0, 10.0)
	_add_bar(page, info_bar, 167.0, "Información del Gremio")  # GUILD_INFO
	# 8 filas etiqueta + ranura de valor (guildinfopage_eu.py:26-177).
	var info_rows := [
		{"y": 31.0, "label": "Nombre Gremio", "vx": 70.0, "size": Vector2(90.0, 18.0), "value": "-"},      # GuildName
		{"y": 57.0, "label": "Líder", "vx": 70.0, "size": Vector2(90.0, 18.0), "value": "-"},              # GuildMaster
		{"y": 93.0, "label": "Nivel del Gremio", "vx": 70.0, "size": Vector2(45.0, 17.0), "value": "0"},   # GuildLevel (slotbar 45x17)
		{"y": 119.0, "label": "Experiencia", "vx": 70.0, "size": Vector2(90.0, 18.0), "value": "0"},       # CurrentExperience
		{"y": 145.0, "label": "Exp. Necesaria", "vx": 70.0, "size": Vector2(90.0, 18.0), "value": "0"},    # LastExperience
		{"y": 171.0, "label": "Nº de miembros", "vx": 70.0, "size": Vector2(90.0, 18.0), "value": "0 / 0"},# GuildMemberCount
		{"y": 197.0, "label": "Nivel Medio", "vx": 108.0, "size": Vector2(52.0, 18.0), "value": "0"},      # GuildMemberLevelAverage (small)
		{"y": 233.0, "label": "Yang", "vx": 70.0, "size": Vector2(90.0, 18.0), "value": "0"},              # GuildMoney (EU)
	]
	for row: Dictionary in info_rows:
		var label_pos := info_bar + Vector2(3.0, row.y)
		_add_label(page, label_pos, str(row.label), _CAPTION)
		var slot_pos := label_pos + Vector2(row.vx, -2.0)
		_add_value_slot(page, slot_pos, Vector2(row.size), str(row.value))
	# OfferButton (guildinfopage_eu.py:181-191) en (127,100): "Invertir".
	_add_button(page, Vector2(127.0, 100.0), Vector2(61.0, 18.0), "Invertir")

	# Barra "Símbolo del Gremio" (188,10) + recuadro de marca + 2 botones de subida.
	var mark_bar := Vector2(188.0, 10.0)
	_add_bar(page, mark_bar, 167.0, "Símbolo del Gremio")  # GUILD_MARK
	_add_value_slot(page, mark_bar + Vector2(5.0, 24.0), Vector2(49.0, 37.0), "")  # LargeGuildMarkSlot
	_add_button(page, Vector2(260.0, 33.0), Vector2(61.0, 18.0), "Subir Símbolo")   # UploadGuildMarkButton
	_add_button(page, Vector2(260.0, 56.0), Vector2(61.0, 18.0), "Subir Bandera")   # UploadGuildSymbolButton

	# Barra "Gremio Enemigo" (188,85) + 6 ranuras + 6 botones Cancelar.
	var enemy_bar := Vector2(188.0, 85.0)
	_add_bar(page, enemy_bar, 167.0, "Gremio Enemigo")  # GUILD_INFO_ENEMY_GUILD
	for i in ENEMY_GUILD_SLOT_COUNT:
		var slot_pos := enemy_bar + Vector2(4.0, 27.0 + 26.0 * i)  # EnemyGuildSlotN
		var slot := _add_value_slot(page, slot_pos, Vector2(113.0, 18.0), "Ninguno")
		_enemy_slots.append(slot)
		_add_button(page, Vector2(310.0, 111.0 + 26.0 * i), Vector2(45.0, 18.0), "Cancelar")  # EnemyGuildCancelN
	# DeclareWarButton (guildinfopage_eu.py:388-397) en (265,264).
	_add_button(page, Vector2(265.0, 264.0), Vector2(90.0, 18.0), "Declarar Guerra")


# --- Página BOARD (guildwindow_boardpage.py) --------------------------------

func _build_board_page(page: Control) -> void:
	_add_label(page, Vector2(42.0, 8.0), "Nombre", _CAPTION)     # IndexID (boardpage.py:19)
	_add_label(page, Vector2(212.0, 8.0), "Mensaje", _CAPTION)   # IndexMessages (boardpage.py:23)
	_add_button(page, Vector2(337.0, 5.0), Vector2(16.0, 16.0), "F5")   # RefreshButton (boardpage.py:28)
	_add_button(page, Vector2(337.0, 273.0), Vector2(16.0, 16.0), ">")  # PostCommentButton (boardpage.py:40)
	# CommentSlot (boardpage.py:51-72): slotbar (15,272) 315x18 con editline dentro. Inerte.
	_add_value_slot(page, Vector2(15.0, 272.0), Vector2(315.0, 18.0), "")
	# La lista de comentarios se construye dinámicamente en root/uiguild.py: aquí queda vacía.


# --- Página MEMBER (guildwindow_memberpage.py) ------------------------------

# El uiscript sólo define la barra de scroll y las 6 cabeceras; las 13 filas de miembro se
# crean dinámicamente en root/uiguild.py (MEMBER_LINE_COUNT=13). Aquí se dibujan 13 filas-
# ranura inertes en su cota canónica (y=28+i*20) con las 6 columnas de las cabeceras.
func _build_member_page(page: Control) -> void:
	# ScrollBar (memberpage.py:15-23) en (341,20), pista vertical 15x270.
	var scroll := ColorRect.new()
	scroll.name = "ScrollBar"
	scroll.position = Vector2(341.0, 20.0)
	scroll.size = Vector2(15.0, 270.0)
	scroll.color = _FILL
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.tooltip_text = "Barra de scroll (inerte: sin miembros)"
	page.add_child(scroll)
	# 6 cabeceras (memberpage.py:26-43).
	_add_label(page, Vector2(43.0, 8.0), "Nombre", _CAPTION)
	_add_label(page, Vector2(119.0, 8.0), "Rango", _CAPTION)
	_add_label(page, Vector2(177.0, 8.0), "Clase", _CAPTION)
	_add_label(page, Vector2(217.0, 8.0), "Nivel", _CAPTION)
	_add_label(page, Vector2(251.0, 8.0), "Invertido", _CAPTION)
	_add_label(page, Vector2(304.0, 8.0), "Líder", _CAPTION)
	# Columnas de fila (uiguild.py __MakeMemberPage, rama por defecto), alineadas con cabeceras.
	var columns := [
		Vector2(10.0, 90.0), Vector2(101.0, 56.0), Vector2(170.0, 38.0),
		Vector2(210.0, 38.0), Vector2(250.0, 52.0), Vector2(300.0, 16.0),
	]
	for i in MEMBER_LINE_COUNT:
		var row := Control.new()
		row.name = "MemberRow_%d" % i
		row.position = Vector2(0.0, MEMBER_ROW_START_Y + MEMBER_ROW_STEP * i)
		row.size = Vector2(PAGE_SIZE.x, 18.0)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		page.add_child(row)
		for col: Vector2 in columns:
			_add_cell(row, Vector2(col.x, 0.0), Vector2(col.y, 18.0))
		_member_rows.append(row)


# --- Página BASE_INFO (guildwindow_baseinfopage.py) -------------------------

# Pestaña DESHABILITADA en el original (uiguild.py:950); se recrea su marco por completitud.
func _build_base_info_page(page: Control) -> void:
	_add_label(page, Vector2(90.0, 10.0), "Nombre Base", _CAPTION)  # BaseName (baseinfopage.py:19)
	_add_value_slot(page, Vector2(180.0, 3.0), Vector2(105.0, 24.0), "-")  # BaseNameSlot (baseinfopage.py:26)
	# Barra "Información de los Recursos" (baseinfopage.py:49-54) + 6 ranuras (5+31*i, y=70).
	var res_bar := Vector2(0.0, 32.0)
	_add_bar(page, res_bar, 337.0, "Información de los Recursos")  # GUILD_RESOURCE_INFO
	var res_names := ["Piedra", "Metal", "Agua", "Cristal", "Mineral", "Gema"]
	for i in 6:
		# ResourceSlotN: x = 5 + 31*i, y = 38 relativo a la barra (baseinfopage.py:68-113).
		_add_value_slot(page, res_bar + Vector2(5.0 + 31.0 * i, 38.0), Vector2(27.0, 18.0), "0")
		_add_label(page, res_bar + Vector2(5.0 + 31.0 * i, 22.0), str(res_names[i]), _DIM, 8)
	# Cesta de recursos (baseinfopage.py:116-127): bar (195,21) 142x39 relativo a la barra.
	_add_cell(page, res_bar + Vector2(195.0, 21.0), Vector2(142.0, 39.0))
	# Barra "Información de Construcciones" (baseinfopage.py:133-138) en y=95.
	var build_bar := Vector2(0.0, 95.0)
	_add_bar(page, build_bar, 337.0, "Información de Construcciones y Coste")  # GUILD_BUILDING_INFO
	_add_label(page, build_bar + Vector2(16.0, 20.0), "Nombre de Construcción", _DIM, 9)
	_add_label(page, build_bar + Vector2(89.0, 20.0), "Clasificación", _DIM, 9)
	_add_label(page, build_bar + Vector2(303.0, 20.0), "Operar", _DIM, 9)
	# RefreshButton (baseinfopage.py:178-187) en (337,5).
	_add_button(page, Vector2(337.0, 5.0), Vector2(16.0, 16.0), "F5")


# --- Página SKILL (guildwindow_guildskillpage.py) ---------------------------

# ADD_HEIGHT=17 (skillpage.py:3). Tres rejillas 32x32 (Pasivo 9, Activo 9, Estado 9x2) +
# medidor de Poder del Dios Dragón + botón Recobrar Poder.
func _build_skill_page(page: Control) -> void:
	var add_height := 17.0
	# Pasivo: barra (0, 3+ADD) + rejilla 9x1 en (36, 6+23+ADD).
	_add_bar(page, Vector2(0.0, 3.0 + add_height), 320.0, "Pasivo")  # GUILD_SKILL_PASSIVE
	_fill_grid(page, Vector2(36.0, 6.0 + 23.0 + add_height), 9, 1, _skill_passive_cells)
	# Activo: barra (0, 70+ADD) + rejilla 9x1 en (36, 73+23+ADD).
	_add_bar(page, Vector2(0.0, 70.0 + add_height), 320.0, "Activo")  # GUILD_SKILL_ACTIVE
	_fill_grid(page, Vector2(36.0, 73.0 + 23.0 + add_height), 9, 1, _skill_active_cells)
	# Estado (Affect): barra (0, 137+ADD) + rejilla 9x2 en (36, 137+30+ADD).
	_add_bar(page, Vector2(0.0, 137.0 + add_height), 320.0, "Habilidades del Gremio")  # GUILD_SKILL_STATE
	_fill_grid(page, Vector2(36.0, 137.0 + 30.0 + add_height), 9, 2, _skill_affect_cells)
	# Poder del Dios Dragón (skillpage.py:157-221).
	_add_label(page, Vector2(20.0, 243.0 + add_height + 5.0), "Energía", _CAPTION)  # GUILD_SKILL_POWER
	_add_cell(page, Vector2(65.0, 243.0 + add_height + 5.0), Vector2(180.0, 16.0))  # gauge (inerte)
	_add_value_slot(page, Vector2(255.0, 241.0 + add_height - 4.0), Vector2(90.0, 18.0), "0 / 0")
	_add_button(page, Vector2(257.0, 241.0 + add_height + 17.0), Vector2(90.0, 18.0), "Recobrar Poder")


# --- Página GRADE (guildwindow_gradepage.py) --------------------------------

# El uiscript sólo define las 6 cabeceras; las 15 filas de rango se crean dinámicamente en
# root/uiguild.py (xrange(15), y=22+i*18). Aquí se dibujan 15 filas-ranura inertes con nº +
# nombre + 4 permisos, en sus columnas canónicas (uiguild.py __MakeGradePage, rama por defecto).
func _build_grade_page(page: Control) -> void:
	_add_label(page, Vector2(21.0, 5.0), "Nr.", _CAPTION)           # GradeNumber (gradepage.py:16)
	_add_label(page, Vector2(76.0, 5.0), "Rango", _CAPTION)         # GradeName (gradepage.py:20)
	_add_label(page, Vector2(126.0, 5.0), "Invitar", _CAPTION, 9)   # InviteAuthority (gradepage.py:24)
	_add_label(page, Vector2(183.0, 5.0), "Expulsar", _CAPTION, 9)  # DriveOutAuthority (gradepage.py:28)
	_add_label(page, Vector2(240.0, 5.0), "Escribir", _CAPTION, 9)  # NoticeAuthority (gradepage.py:32)
	_add_label(page, Vector2(297.0, 5.0), "Habilidades", _CAPTION, 9)  # SkillAuthority (gradepage.py:36)
	for i in GRADE_LINE_COUNT:
		var row := Control.new()
		row.name = "GradeRow_%d" % i
		row.position = Vector2(0.0, GRADE_ROW_START_Y + GRADE_ROW_STEP * i)
		row.size = Vector2(PAGE_SIZE.x, 16.0)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		page.add_child(row)
		# Número (x=14), nombre editable (x=58) y 4 casillas de permiso (x=124/181/238/295).
		var number := _add_value_slot(row, Vector2(14.0, 0.0), Vector2(20.0, 15.0), str(i + 1))
		number.add_theme_font_size_override("font_size", 9)
		_add_cell(row, Vector2(58.0, 0.0), Vector2(60.0, 15.0))  # GradeName (EditableTextSlot)
		for cx: float in [124.0, 181.0, 238.0, 295.0]:
			_add_cell(row, Vector2(cx, 1.0), Vector2(13.0, 13.0))  # CheckBox de permiso
		_grade_rows.append(row)


# --- Render -----------------------------------------------------------------

# Fail-closed e INERTE: el sistema de gremios no existe, así que no hay datos que volcar.
# render() cumple el contrato del HUD (paridad con las otras ventanas) y es idempotente.
func render(state: RefCounted) -> void:
	var client_state := state as OnlineClientState
	if client_state == null:
		return
	# Sin backend de gremio: nada que pintar. Cuando exista se poblarán aquí las páginas
	# (RefreshGuild*Page del original) sin mover geometría.


# --- Helpers de construcción -------------------------------------------------

# Barra de sección (stand-in del "horizontalbar" del original): título + línea fina.
func _add_bar(parent: Control, pos: Vector2, width: float, title: String) -> void:
	if not title.is_empty():
		_add_label(parent, pos + Vector2(8.0, 1.0), title, _CAPTION)
	var line := ColorRect.new()
	line.position = pos + Vector2(0.0, 18.0)
	line.size = Vector2(width, 1.0)
	line.color = _BAR
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(line)


func _add_label(parent: Control, pos: Vector2, text: String, color: Color, font_size := 11) -> Label:
	var label := Label.new()
	label.position = pos
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


# Ranura de valor (fondo + valor centrado). El asset (Parameter_Slot_*) no se asume presente:
# se dibuja un marco anotado a su cota canónica. Devuelve la Label del valor.
func _add_value_slot(parent: Control, pos: Vector2, slot_size: Vector2, value: String) -> Label:
	var frame := ColorRect.new()
	frame.position = pos
	frame.size = slot_size
	frame.color = _FILL
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(frame)

	var label := Label.new()
	label.position = pos
	label.size = slot_size
	label.text = value
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", _TEXT)
	parent.add_child(label)
	return label


# Celda/recuadro inerte (ranura de rejilla, casilla, cesta...). Devuelve el ColorRect.
func _add_cell(parent: Control, pos: Vector2, cell_size: Vector2) -> ColorRect:
	var cell := ColorRect.new()
	cell.position = pos
	cell.size = cell_size
	cell.color = _CELL
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(cell)
	return cell


# Rellena una rejilla de celdas 32x32 (Slot_Base) y las acumula en `out_cells`.
func _fill_grid(parent: Control, origin: Vector2, x_count: int, y_count: int, out_cells: Array[Control]) -> void:
	for gy in y_count:
		for gx in x_count:
			var cell := _add_cell(
				parent,
				origin + Vector2(SKILL_CELL_STEP * gx, SKILL_CELL_STEP * gy),
				Vector2(31.0, 31.0),
			)
			out_cells.append(cell)


# Botón inerte (deshabilitado, marco anotado + leyenda). El sistema de gremios no existe.
func _add_button(parent: Control, pos: Vector2, button_size: Vector2, caption: String) -> Button:
	var button := Button.new()
	button.position = pos
	button.size = button_size
	button.custom_minimum_size = button_size
	button.text = caption
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = true
	button.tooltip_text = "%s (inerte: el sistema de gremios aún no existe)" % caption
	button.add_theme_font_size_override("font_size", 9)
	button.add_theme_color_override("font_color", _TEXT)

	var frame := ColorRect.new()
	frame.name = "Frame"
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.color = _FRAME
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.show_behind_parent = true
	button.add_child(frame)

	parent.add_child(button)
	_buttons.append(button)
	return button


# --- Accesores (para el HUD y los tests) ------------------------------------

func page_count() -> int:
	return _pages.size()


func tab_count() -> int:
	return _tab_buttons.size()


func active_page_key() -> String:
	return _active_page


func select_page(key: String) -> void:
	_select_page(key)


func is_tab_enabled(key: String) -> bool:
	var button := _tab_buttons.get(key, null) as Button
	return button != null and not button.disabled


func page_visible(key: String) -> bool:
	var page := _pages.get(key, null) as Control
	return page != null and page.visible


func member_row_count() -> int:
	return _member_rows.size()


func grade_row_count() -> int:
	return _grade_rows.size()


func enemy_guild_slot_count() -> int:
	return _enemy_slots.size()


func skill_slot_count() -> int:
	return _skill_passive_cells.size() + _skill_active_cells.size() + _skill_affect_cells.size()


func skill_passive_count() -> int:
	return _skill_passive_cells.size()


func skill_active_count() -> int:
	return _skill_active_cells.size()


func skill_affect_count() -> int:
	return _skill_affect_cells.size()


func button_count() -> int:
	return _buttons.size()
