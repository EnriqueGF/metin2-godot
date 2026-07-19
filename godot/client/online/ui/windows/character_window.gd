class_name CharacterWindow
extends LegacyBoard

## Ventana de PERSONAJE recompuesta 1:1 desde la source original
## (uiscript/uiscript/characterwindow.py, pestaña "Character_Page" / STATUS).
##
## Extiende LegacyBoard: el marco 9-slice canónico + la barra de título
## arrastrable + el botón de cierre los aporta la base; esta clase sólo construye
## el contenido de la pestaña STATUS dentro de `content`, con las coordenadas y los
## asset ids EXACTOS auditados del characterwindow.py original. `render(state)` sólo
## refresca el texto de los widgets ya creados (idempotente y fail-closed). No hace
## red: sólo emite señales de acción que el HUD reenvía al transporte.
##
## PROVENANCE de coordenadas: en characterwindow.py el contenido de la pestaña
## STATUS ("Character_Page") anida sus widgets dentro de sub-ventanas posicionadas
## (Status_Header en (3,31), Status_Standard en (3,100), Status_Extent en (3,221)).
## Aquí colocamos cada widget en su posición ABSOLUTA dentro de la página =
## origen_de_la_sección + coordenada_del_widget, para reproducir el layout real sin
## superponer secciones. Los orígenes de sección viven en las constantes *_ORIGIN.
##
## Conexión esperada en el HUD (online_hud.gd):
##   var w := CharacterWindow.new(hud._ui_textures)
##   w.distribute_stat.connect(func(n): distribute_stat_requested.emit(n))
##   w.unequip_item.connect(func(s): unequip_item_requested.emit(s))

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Tamaño canónico de la ventana (characterwindow.py: Board "width"/"height").
const BOARD_SIZE := Vector2(253.0, 361.0)

# Orígenes canónicos de cada sub-ventana de "Character_Page" (characterwindow.py).
# Cada widget se coloca en ORIGEN + su coordenada relativa dentro de la sección.
const HEADER_ORIGIN := Vector2(3.0, 31.0)     # "Status_Header"  x=3, y=31
const STANDARD_ORIGIN := Vector2(3.0, 100.0)  # "Status_Standard" x=3, y=100
const EXTENT_ORIGIN := Vector2(3.0, 221.0)    # "Status_Extent"  x=3, y=221

# El usuario pide subir un stat. `stat_name` es SIEMPRE el nombre canónico del
# campo en OnlineClientState: "strength" | "vitality" | "dexterity" | "intelligence".
signal distribute_stat(stat_name: String)

# API de compatibilidad: el paperdoll de equipo vive en la ventana de inventario,
# no aquí, así que esta señal existe para que el HUD pueda conectarla pero esta
# ventana no la emite. `equipment_slot` sería "weapon" | "body".
@warning_ignore("unused_signal")
signal unequip_item(equipment_slot: String)

# Filas de stats de la columna izquierda, en el ORDEN canónico del
# characterwindow.py (de arriba a abajo): HTH/INT/STR/DEX. `code` es la etiqueta
# corta del panel; `name` es el campo canónico en OnlineClientState y el valor que
# viaja en distribute_stat cuando se pulsa su "+".
const STAT_ROWS := [
	{"code": "HTH", "name": "vitality"},
	{"code": "INT", "name": "intelligence"},
	{"code": "STR", "name": "strength"},
	{"code": "DEX", "name": "dexterity"},
]

# Filas de la columna derecha (parameter_slot_03). HEL/SP son ratios del estado;
# ATT/DEF se calculan con las fórmulas canónicas del GameplayCatalog.
const RIGHT_HEL := 0
const RIGHT_SP := 1
const RIGHT_ATT := 2
const RIGHT_DEF := 3

const _VALUE_COLOR := Color(0.96, 0.90, 0.66)
const _SLOT_TEXT_COLOR := Color(0.86, 0.82, 0.70)
# Color del separador de sección (horizontalbar). En el original la barra es una
# textura de línea (ui/pattern) que NO está en el catálogo de assets heredados;
# se dibuja aquí como una línea fina como stand-in fiel del "horizontalbar".
const _BAR_COLOR := Color(0.42, 0.37, 0.26, 0.65)

# Valores placeholder de la sección Status_Extent (ver _build_extent). El port aún
# no modela velocidades ni magia, así que MOV/ASPD/CSPD muestran el 100 base
# canónico y MATT/MDEF/ER un 0 explícito (no hay fórmula mágica en el catálogo).
const _EXTENT_SPEED_BASE := "100"
const _EXTENT_MAGIC_PLACEHOLDER := "0"

# Widgets refrescables (se crean una sola vez en _init, se actualizan en render).
var _level_value: Label
var _cur_exp_value: Label
var _rest_exp_value: Label
var _points_value: Label
# Indexados por nombre canónico de stat.
var _stat_value_labels: Dictionary = {}
var _stat_plus_buttons: Dictionary = {}
var _stat_minus_buttons: Dictionary = {}
# Columna derecha, indexada por RIGHT_*.
var _right_values: Array[Label] = []
# Slots de nombre.
var _character_name_value: Label
var _guild_name_value: Label
# Sección Status_Extent (stats derivados). Placeholder por ahora (ver _build_extent).
var _mov_value: Label
var _aspd_value: Label
var _cspd_value: Label
var _matt_value: Label
var _mdef_value: Label
var _er_value: Label

# Pestañas: sólo STATUS es funcional; el resto son placeholder por ahora.
var _status_page: Control
var _tab_strip: TextureRect
var _active_tab := 0


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "PERSONAJE")
	_status_page = Control.new()
	_status_page.name = "Character_Page"
	_status_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_status_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_status_page)

	_build_face()
	_build_header()
	_build_name_slots()
	_build_standard_bar()
	_build_left_stats()
	_build_right_column()
	_build_points_label()
	_build_extent()
	_build_tab_control()


# --- Construcción de la vista (una sola vez) --------------------------------

# Retrato del héroe: Face_Slot (marco box_face 53×53) en (7,7) y, encajado dentro,
# Face_Image (retrato de guerrero 43×43) en (11,11). coords de characterwindow.py.
func _build_face() -> void:
	_add_image("character_box_face", Vector2(7.0, 7.0))
	_add_image("character_face_warrior", Vector2(11.0, 11.0))


# Cabecera: etiquetas pre-renderizadas (imagen localizada) + su valor superpuesto,
# ancladas bajo el retrato. Dentro de "Status_Header" (3,31): Status_Lv (9,30),
# Status_CurExp (53,30), Status_RestExp (150,30) → absolutas HEADER_ORIGIN+coord.
# coords de characterwindow.py. El valor se dibuja en la mitad inferior de la
# etiqueta (las etiquetas son PNG de texto transparente de 42px: título arriba,
# valor abajo).
func _build_header() -> void:
	_level_value = _add_captioned_value(
		"character_label_level", HEADER_ORIGIN + Vector2(9.0, 30.0), Vector2(37.0, 42.0)
	)
	_cur_exp_value = _add_captioned_value(
		"character_label_cur_exp", HEADER_ORIGIN + Vector2(53.0, 30.0), Vector2(90.0, 42.0)
	)
	_rest_exp_value = _add_captioned_value(
		"character_label_last_exp", HEADER_ORIGIN + Vector2(150.0, 30.0), Vector2(90.0, 42.0)
	)


# Slots de nombre, a la derecha del retrato (fondo parameter_slot_03 90×18):
# Guild_Name_Slot en (60,34) y Character_Name_Slot en (153,34). coords de
# characterwindow.py (hijos directos de Character_Page). El original oculta el slot
# de gremio y recentra el de nombre cuando no hay gremio; el port aún no tiene
# gremios, así que mostramos "—" y mantenemos ambos slots en su posición canónica.
func _build_name_slots() -> void:
	var slot_size := Vector2(90.0, 18.0)

	var guild_pos := Vector2(60.0, 34.0)
	_add_slot_bg("parameter_slot_03", guild_pos, slot_size)
	_guild_name_value = _centered_label(guild_pos, slot_size, _SLOT_TEXT_COLOR)
	# Placeholder: el port no modela gremios todavía → guión largo canónico.
	_guild_name_value.text = "—"

	var name_pos := Vector2(153.0, 34.0)
	_add_slot_bg("parameter_slot_03", name_pos, slot_size)
	_character_name_value = _centered_label(name_pos, slot_size, _SLOT_TEXT_COLOR)
	_character_name_value.text = "Guerrero"


# Cabecera de "Status_Standard": barra separadora Character_Bar_01 (12,8, width 223)
# + etiqueta STD Character_Bar_01_Text (label_std) en (13,9). coords relativas a
# Status_Standard (3,100) → absolutas STANDARD_ORIGIN+coord (characterwindow.py).
func _build_standard_bar() -> void:
	_add_separator(STANDARD_ORIGIN + Vector2(12.0, 8.0), 223.0)
	_add_image("character_label_std", STANDARD_ORIGIN + Vector2(13.0, 9.0))


# Columna izquierda de stats: en Status_Standard, cada fila HTH/INT/STR/DEX en
# (50, 32+23·i) con fondo parameter_slot_00 (39×18) + valor centrado + botón "+"
# (btn_plus) a la derecha en (91, 35+23·i) + botón "−" (btn_minus) al extremo
# izquierdo en (9, 35+23·i). Absolutas = STANDARD_ORIGIN + coord. Orden HTH/INT/
# STR/DEX. coords de characterwindow.py.
func _build_left_stats() -> void:
	var slot_size := Vector2(39.0, 18.0)
	for i in STAT_ROWS.size():
		var row: Dictionary = STAT_ROWS[i]
		var stat_name: String = row.name
		var slot_pos := STANDARD_ORIGIN + Vector2(50.0, 32.0 + 23.0 * i)

		_add_slot_bg("parameter_slot_00", slot_pos, slot_size)
		var value_label := _centered_label(slot_pos, slot_size, _VALUE_COLOR)
		value_label.text = "0"
		_stat_value_labels[stat_name] = value_label

		# "−": a la izquierda del todo, en (9, 35+23·i). Sin señal de reducción en
		# la API actual (no hay reparto pendiente), pero visible 1:1 y se habilita
		# junto al "+" según los puntos disponibles.
		var minus := _arrow_button(
			"character_btn_minus", STANDARD_ORIGIN + Vector2(9.0, 35.0 + 23.0 * i)
		)
		_stat_minus_buttons[stat_name] = minus

		# "+": a la derecha del slot. Emite el nombre canónico fijado por bind;
		# nunca envía otro stat.
		var plus := _arrow_button(
			"character_btn_plus", STANDARD_ORIGIN + Vector2(91.0, 35.0 + 23.0 * i)
		)
		plus.pressed.connect(_on_distribute_pressed.bind(stat_name))
		_stat_plus_buttons[stat_name] = plus


# Columna derecha de Status_Standard, en (145, 32+23·i): fondo parameter_slot_03
# (90×18) + valor. i0=HEL (hp/max_hp), i1=SP (sp/max_sp), i2=ATT (warrior_att_grade),
# i3=DEF (player_def_grade). Absolutas = STANDARD_ORIGIN + coord. coords de
# characterwindow.py.
func _build_right_column() -> void:
	var slot_size := Vector2(90.0, 18.0)
	_right_values.clear()
	for i in 4:
		var pos := STANDARD_ORIGIN + Vector2(145.0, 32.0 + 23.0 * i)
		_add_slot_bg("parameter_slot_03", pos, slot_size)
		var value_label := _centered_label(pos, slot_size, _VALUE_COLOR)
		value_label.text = "0"
		_right_values.append(value_label)


# Status_Plus_Label en (150,11) dentro de Status_Standard: etiqueta
# character_label_uppt (75×14) + valor = puntos disponibles. Absoluta =
# STANDARD_ORIGIN + coord (characterwindow.py).
func _build_points_label() -> void:
	var pos := STANDARD_ORIGIN + Vector2(150.0, 11.0)
	var caption_size := Vector2(75.0, 14.0)
	_add_image("character_label_uppt", pos)
	# Valor al extremo derecho de la etiqueta ("Puntos:" a la izquierda del PNG).
	_points_value = Label.new()
	_points_value.name = "Status_Plus_Value"
	_points_value.position = pos
	_points_value.size = caption_size
	_points_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_points_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_points_value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_points_value.add_theme_color_override("font_color", _VALUE_COLOR)
	_points_value.text = "0"
	_status_page.add_child(_points_value)


# Sección Status_Extent en (3,221): stats derivados. Barra separadora
# Status_Extent_Bar (12,6, width 223) + etiqueta EXT Status_Extent_Label (label_ext)
# en (13,8). Columna izquierda (66, 33+23·i): MOV/ASPD/CSPD (MOVING/ATT/CASTING
# speed). Columna derecha (183, 33+23·i): MATT/MDEF/ER (magic att / magic def /
# evade rate). Fondo de cada slot: parameter_slot_01 (MIDDLE_VALUE_FILE, 52×18).
# Absolutas = EXTENT_ORIGIN + coord. coords/etiquetas de characterwindow.py;
# mapeo de valores de root/uicharacter.py RefreshStatus.
#
# VALORES: el port aún no modela estos derivados. MOV/ASPD/CSPD se muestran con su
# base canónica 100 (el original los almacena como porcentaje entero y los pinta
# como número pelado, p. ej. "100"). MATT/MDEF/ER son PLACEHOLDER "0": no existe
# fórmula de magia/evasión en gameplay_catalog.gd (sólo warrior_att_grade y
# player_def_grade, físicas), así que se muestra un 0 explícito hasta migrarlas.
func _build_extent() -> void:
	_add_separator(EXTENT_ORIGIN + Vector2(12.0, 6.0), 223.0)
	_add_image("character_label_ext", EXTENT_ORIGIN + Vector2(13.0, 8.0))

	var slot_size := Vector2(52.0, 18.0)

	# Columna izquierda (velocidades). Base canónica 100 (%).
	_mov_value = _extent_slot(EXTENT_ORIGIN + Vector2(66.0, 33.0), slot_size)
	_mov_value.text = _EXTENT_SPEED_BASE
	_aspd_value = _extent_slot(EXTENT_ORIGIN + Vector2(66.0, 33.0 + 23.0), slot_size)
	_aspd_value.text = _EXTENT_SPEED_BASE
	_cspd_value = _extent_slot(EXTENT_ORIGIN + Vector2(66.0, 33.0 + 23.0 * 2.0), slot_size)
	_cspd_value.text = _EXTENT_SPEED_BASE

	# Columna derecha (magia/evasión). Placeholder 0 (sin fórmula en el catálogo).
	_matt_value = _extent_slot(EXTENT_ORIGIN + Vector2(183.0, 33.0), slot_size)
	_matt_value.text = _EXTENT_MAGIC_PLACEHOLDER
	_mdef_value = _extent_slot(EXTENT_ORIGIN + Vector2(183.0, 33.0 + 23.0), slot_size)
	_mdef_value.text = _EXTENT_MAGIC_PLACEHOLDER
	_er_value = _extent_slot(EXTENT_ORIGIN + Vector2(183.0, 33.0 + 23.0 * 2.0), slot_size)
	_er_value.text = _EXTENT_MAGIC_PLACEHOLDER


# TabControl en (0,328), 250×31: 4 pestañas (character_tab_1..4) con radios. Sólo
# STATUS es funcional; SKILL/ACTION/QUEST son placeholder (cambian la tira
# resaltada pero aún no muestran página). coords de characterwindow.py.
func _build_tab_control() -> void:
	_tab_strip = TextureRect.new()
	_tab_strip.name = "TabControl"
	_tab_strip.position = Vector2(0.0, 328.0)
	_tab_strip.texture = _texture("character_tab_1")
	_tab_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(_tab_strip)

	# 4 regiones-radio invisibles repartidas sobre la tira (253/4 ≈ 63 px).
	for i in 4:
		var radio := Button.new()
		radio.name = "Tab_%d" % (i + 1)
		radio.flat = true
		radio.focus_mode = Control.FOCUS_NONE
		radio.position = Vector2(1.0 + 63.0 * i, 328.0)
		radio.size = Vector2(62.0, 31.0)
		radio.modulate = Color(1.0, 1.0, 1.0, 0.0)
		radio.pressed.connect(_on_tab_pressed.bind(i))
		content.add_child(radio)


# --- Actualización de la vista ----------------------------------------------

func render(state: RefCounted) -> void:
	# Fail-closed: sin un estado válido no tocamos ningún widget.
	if not (state is OnlineClientState):
		return

	var level := int(state.level)
	_level_value.text = str(level)

	# EXP: actual y restante para el siguiente nivel (nunca negativa).
	_cur_exp_value.text = str(int(state.experience))
	var rest := maxi(0, int(state.experience_for_next_level) - int(state.experience))
	_rest_exp_value.text = str(rest)

	# Stats de la izquierda.
	for row: Dictionary in STAT_ROWS:
		var stat_name: String = row.name
		(_stat_value_labels[stat_name] as Label).text = str(int(state.get(stat_name)))

	# Puntos disponibles: habilitan "+"/"−" sólo si quedan > 0.
	var points := int(state.stat_points)
	_points_value.text = str(points)
	var can_distribute := points > 0
	for stat_name: String in _stat_plus_buttons:
		(_stat_plus_buttons[stat_name] as BaseButton).disabled = not can_distribute
		(_stat_minus_buttons[stat_name] as BaseButton).disabled = not can_distribute

	# Columna derecha: HEL/SP como ratio; ATT/DEF con las fórmulas canónicas.
	_right_values[RIGHT_HEL].text = "%d/%d" % [int(state.hp), int(state.max_hp)]
	_right_values[RIGHT_SP].text = "%d/%d" % [int(state.sp), int(state.max_sp)]
	_right_values[RIGHT_ATT].text = str(
		GameplayCatalog.warrior_att_grade(level, int(state.strength))
	)
	_right_values[RIGHT_DEF].text = str(
		GameplayCatalog.player_def_grade(level, int(state.vitality))
	)

	# Sección Status_Extent: MOV/ASPD/CSPD (base 100) y MATT/MDEF/ER (placeholder 0)
	# no dependen aún del estado, así que se fijan en construcción y no se tocan
	# aquí (render sigue siendo idempotente).


# --- Handlers ----------------------------------------------------------------

func _on_distribute_pressed(stat_name: String) -> void:
	distribute_stat.emit(stat_name)


func _on_tab_pressed(index: int) -> void:
	_active_tab = index
	var strip := _texture("character_tab_%d" % (index + 1))
	if strip != null:
		_tab_strip.texture = strip
	# Placeholder: sólo STATUS (índice 0) muestra su página por ahora.
	_status_page.visible = index == 0


# --- Accesores (para el HUD y los tests) ------------------------------------

func get_stat_button(stat_name: String) -> BaseButton:
	return _stat_plus_buttons.get(stat_name, null)


func get_stat_value_label(stat_name: String) -> Label:
	return _stat_value_labels.get(stat_name, null)


func get_level_value_label() -> Label:
	return _level_value


func get_cur_exp_value_label() -> Label:
	return _cur_exp_value


func get_rest_exp_value_label() -> Label:
	return _rest_exp_value


func get_points_value_label() -> Label:
	return _points_value


func get_hp_value_label() -> Label:
	return _right_values[RIGHT_HEL]


func get_sp_value_label() -> Label:
	return _right_values[RIGHT_SP]


func get_att_value_label() -> Label:
	return _right_values[RIGHT_ATT]


func get_def_value_label() -> Label:
	return _right_values[RIGHT_DEF]


func get_character_name_label() -> Label:
	return _character_name_value


func get_guild_name_label() -> Label:
	return _guild_name_value


func get_mov_value_label() -> Label:
	return _mov_value


func get_aspd_value_label() -> Label:
	return _aspd_value


func get_cspd_value_label() -> Label:
	return _cspd_value


func get_matt_value_label() -> Label:
	return _matt_value


func get_mdef_value_label() -> Label:
	return _mdef_value


func get_er_value_label() -> Label:
	return _er_value


# --- Helpers de construcción -------------------------------------------------

# Estampa una textura a su tamaño nativo en `pos` dentro de la página STATUS.
func _add_image(asset_id: String, pos: Vector2) -> void:
	var texture := _texture(asset_id)
	if texture == null:
		return
	var rect := TextureRect.new()
	rect.texture = texture
	rect.position = pos
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_page.add_child(rect)


# Fondo de slot (parameter_slot_*) tileado/estirado al tamaño canónico del slot.
func _add_slot_bg(asset_id: String, pos: Vector2, slot_size: Vector2) -> void:
	var texture := _texture(asset_id)
	if texture == null:
		return
	var rect := TextureRect.new()
	rect.texture = texture
	rect.position = pos
	rect.size = slot_size
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_page.add_child(rect)


# Separador de sección (stand-in del "horizontalbar" del original, sin textura en
# el catálogo): línea fina de `width` px de ancho en `pos`.
func _add_separator(pos: Vector2, width: float) -> void:
	var line := ColorRect.new()
	line.color = _BAR_COLOR
	line.position = pos
	line.size = Vector2(width, 1.0)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_page.add_child(line)


# Slot de la sección Status_Extent: fondo parameter_slot_01 + valor centrado.
# Devuelve la Label del valor.
func _extent_slot(pos: Vector2, slot_size: Vector2) -> Label:
	_add_slot_bg("parameter_slot_01", pos, slot_size)
	var value_label := _centered_label(pos, slot_size, _VALUE_COLOR)
	value_label.text = "0"
	return value_label


# Etiqueta pre-renderizada (imagen) + valor superpuesto en su mitad inferior.
# Devuelve la Label del valor para que render() la refresque.
func _add_captioned_value(asset_id: String, pos: Vector2, caption_size: Vector2) -> Label:
	_add_image(asset_id, pos)
	var value := Label.new()
	value.position = Vector2(pos.x, pos.y + caption_size.y * 0.5)
	value.size = Vector2(caption_size.x, caption_size.y * 0.5)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value.add_theme_color_override("font_color", _VALUE_COLOR)
	value.text = "0"
	_status_page.add_child(value)
	return value


# Label centrada (H y V) sobre un rectángulo dado.
func _centered_label(pos: Vector2, rect_size: Vector2, color: Color) -> Label:
	var label := Label.new()
	label.position = pos
	label.size = rect_size
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", color)
	_status_page.add_child(label)
	return label


# Botón de flecha con las variantes _up/_over/_down (character_btn_plus/minus).
# Si las texturas no están, cae a un Button textual 13×13 para no romper el layout.
func _arrow_button(base_id: String, pos: Vector2) -> BaseButton:
	var up := _texture("%s_up" % base_id)
	if up == null:
		var fallback := Button.new()
		fallback.text = "+" if base_id.ends_with("plus") else "−"
		fallback.focus_mode = Control.FOCUS_NONE
		fallback.position = pos
		fallback.custom_minimum_size = Vector2(13.0, 13.0)
		fallback.size = Vector2(13.0, 13.0)
		_status_page.add_child(fallback)
		return fallback
	var button := TextureButton.new()
	button.texture_normal = up
	var over := _texture("%s_over" % base_id)
	if over != null:
		button.texture_hover = over
	var down := _texture("%s_down" % base_id)
	if down != null:
		button.texture_pressed = down
	button.focus_mode = Control.FOCUS_NONE
	button.position = pos
	_status_page.add_child(button)
	return button
