class_name CharacterWindow
extends LegacyWindow

## Ficha del héroe (estilo Metin2): cabecera de clase/nivel, barra de EXP, barras
## de HP/SP, reparto de los 4 stats (ST/HT/DX/IQ), paperdoll simple de equipo
## (arma y cuerpo) y oro. Es una ventana modular sobre LegacyWindow: se construye
## una sola vez en _init() y `render(state)` sólo actualiza los widgets ya
## creados (idempotente y fail-closed). No hace red: sólo emite señales de acción
## que el HUD reenvía al transporte.
##
## Conexión esperada en el HUD:
##   window.distribute_stat.connect(func(n): distribute_stat_requested.emit(n))
##   window.unequip_item.connect(func(s): unequip_item_requested.emit(s))

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# El usuario pide subir un stat. `stat_name` es SIEMPRE el nombre canónico:
# "strength" | "vitality" | "dexterity" | "intelligence".
signal distribute_stat(stat_name: String)

# El usuario pide desequipar un slot. `equipment_slot` es "weapon" | "body".
signal unequip_item(equipment_slot: String)

# Filas de stats: etiqueta corta visible (ST/HT/DX/IQ) y nombre canónico del
# campo en OnlineClientState. El orden fija la disposición vertical.
const STAT_ROWS := [
	{"code": "ST", "name": "strength"},
	{"code": "HT", "name": "vitality"},
	{"code": "DX", "name": "dexterity"},
	{"code": "IQ", "name": "intelligence"},
]

# Slots del paperdoll: etiqueta visible y clave canónica del slot de equipo.
const EQUIPMENT_ROWS := [
	{"label": "Arma", "slot": GameplayCatalog.EQUIPMENT_WEAPON},
	{"label": "Cuerpo", "slot": GameplayCatalog.EQUIPMENT_BODY},
]

const _PLACEHOLDER := "—"

var _level_label: Label
var _exp_bar: ProgressBar
var _exp_text: Label
var _hp_bar: ProgressBar
var _hp_text: Label
var _sp_bar: ProgressBar
var _sp_text: Label
var _points_label: Label
var _gold_label: Label
# Diccionarios indexados por nombre canónico de stat.
var _stat_value_labels: Dictionary = {}
var _stat_buttons: Dictionary = {}
# Diccionarios indexados por clave de slot de equipo.
var _equip_name_labels: Dictionary = {}
var _equip_remove_buttons: Dictionary = {}


func _init() -> void:
	super("PERSONAJE", Vector2(320.0, 460.0))
	_build_header()
	content_root.add_child(_separator())
	_build_experience()
	_build_vitals()
	content_root.add_child(_separator())
	_build_stats()
	content_root.add_child(_separator())
	_build_equipment()
	content_root.add_child(_separator())
	_build_gold()


# --- Construcción de la vista (una sola vez) --------------------------------

func _build_header() -> void:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var class_label := Label.new()
	class_label.text = "Guerrero"
	class_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	class_label.add_theme_color_override("font_color", Color(0.94, 0.88, 0.66))
	row.add_child(class_label)

	_level_label = Label.new()
	_level_label.text = "Nivel 1"
	_level_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(_level_label)

	content_root.add_child(row)


func _build_experience() -> void:
	_exp_bar = _make_bar(Color(0.85, 0.72, 0.20))
	content_root.add_child(_exp_bar)
	_exp_text = _make_caption("EXP: 0 / 0")
	content_root.add_child(_exp_text)


func _build_vitals() -> void:
	content_root.add_child(_make_caption("PV"))
	_hp_bar = _make_bar(Color(0.78, 0.16, 0.16))
	content_root.add_child(_hp_bar)
	_hp_text = _make_caption("0 / 0")
	content_root.add_child(_hp_text)

	content_root.add_child(_make_caption("PE"))
	_sp_bar = _make_bar(Color(0.20, 0.42, 0.82))
	content_root.add_child(_sp_bar)
	_sp_text = _make_caption("0 / 0")
	content_root.add_child(_sp_text)


func _build_stats() -> void:
	_points_label = Label.new()
	_points_label.text = "Puntos disponibles: 0"
	content_root.add_child(_points_label)

	for row: Dictionary in STAT_ROWS:
		var stat_name: String = row.name
		var line := HBoxContainer.new()
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		var code_label := Label.new()
		code_label.text = row.code
		code_label.custom_minimum_size = Vector2(32.0, 0.0)
		line.add_child(code_label)

		var value_label := Label.new()
		value_label.text = "0"
		value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(value_label)
		_stat_value_labels[stat_name] = value_label

		var plus_button := Button.new()
		plus_button.text = "+"
		plus_button.focus_mode = Control.FOCUS_NONE
		plus_button.custom_minimum_size = Vector2(28.0, 22.0)
		# Nombre canónico fijado por bind: el "+" nunca envía otra cosa.
		plus_button.pressed.connect(_on_distribute_pressed.bind(stat_name))
		line.add_child(plus_button)
		_stat_buttons[stat_name] = plus_button

		content_root.add_child(line)


func _build_equipment() -> void:
	content_root.add_child(_make_caption("Equipo"))
	for row: Dictionary in EQUIPMENT_ROWS:
		var slot: String = row.slot
		var line := HBoxContainer.new()
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		var slot_label := Label.new()
		slot_label.text = "%s:" % row.label
		slot_label.custom_minimum_size = Vector2(56.0, 0.0)
		line.add_child(slot_label)

		var name_label := Label.new()
		name_label.text = _PLACEHOLDER
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		_equip_name_labels[slot] = name_label

		var remove_button := Button.new()
		remove_button.text = "Quitar"
		remove_button.focus_mode = Control.FOCUS_NONE
		remove_button.visible = false
		# Clave de slot fijada por bind: "Quitar" nunca envía otro slot.
		remove_button.pressed.connect(_on_unequip_pressed.bind(slot))
		line.add_child(remove_button)
		_equip_remove_buttons[slot] = remove_button

		content_root.add_child(line)


func _build_gold() -> void:
	_gold_label = Label.new()
	_gold_label.text = "Oro: 0"
	_gold_label.add_theme_color_override("font_color", Color(0.92, 0.82, 0.36))
	content_root.add_child(_gold_label)


# --- Actualización de la vista ----------------------------------------------

func render(state) -> void:
	# Fail-closed: sin un estado válido no tocamos ningún widget.
	if not (state is OnlineClientState):
		return

	_level_label.text = "Nivel %d" % state.level

	# EXP: si no hay siguiente nivel (experience_for_next_level<=0) mostramos MÁX.
	if state.experience_for_next_level <= 0:
		_exp_bar.max_value = 1.0
		_exp_bar.value = 1.0
		_exp_text.text = "EXP: MÁX"
	else:
		_exp_bar.max_value = state.experience_for_next_level
		_exp_bar.value = clampi(state.experience, 0, state.experience_for_next_level)
		_exp_text.text = "EXP: %d / %d" % [state.experience, state.experience_for_next_level]

	# PV (rojo) y PE (azul): el denominador nunca es 0 para la barra.
	_hp_bar.max_value = maxi(1, state.max_hp)
	_hp_bar.value = clampi(state.hp, 0, int(_hp_bar.max_value))
	_hp_text.text = "%d / %d" % [state.hp, state.max_hp]

	_sp_bar.max_value = maxi(1, state.max_sp)
	_sp_bar.value = clampi(state.sp, 0, int(_sp_bar.max_value))
	_sp_text.text = "%d / %d" % [state.sp, state.max_sp]

	# Stats y reparto: los "+" sólo se habilitan si quedan puntos.
	_points_label.text = "Puntos disponibles: %d" % state.stat_points
	var can_distribute: bool = state.stat_points > 0
	for row: Dictionary in STAT_ROWS:
		var stat_name: String = row.name
		var value := int(state.get(stat_name))
		(_stat_value_labels[stat_name] as Label).text = str(value)
		(_stat_buttons[stat_name] as Button).disabled = not can_distribute

	# Paperdoll: nombre del item equipado o "—"; "Quitar" sólo con item.
	for row: Dictionary in EQUIPMENT_ROWS:
		var slot: String = row.slot
		_render_equipment_slot(slot, state.equipment.get(slot, null))

	_gold_label.text = "Oro: %d" % state.gold


func _render_equipment_slot(slot: String, entry: Variant) -> void:
	var name_label := _equip_name_labels[slot] as Label
	var remove_button := _equip_remove_buttons[slot] as Button
	if typeof(entry) != TYPE_DICTIONARY:
		name_label.text = _PLACEHOLDER
		remove_button.visible = false
		return
	var definition := GameplayCatalog.item(int(entry.get("vnum", 0)))
	var display_name := str(definition.get("display_name_es", ""))
	# Fail-closed: un item sin metadatos válidos se muestra como slot vacío.
	if display_name.is_empty():
		name_label.text = _PLACEHOLDER
		remove_button.visible = false
		return
	name_label.text = display_name
	remove_button.visible = true


# --- Handlers ----------------------------------------------------------------

func _on_distribute_pressed(stat_name: String) -> void:
	distribute_stat.emit(stat_name)


func _on_unequip_pressed(equipment_slot: String) -> void:
	unequip_item.emit(equipment_slot)


# --- Accesores (para el HUD y los tests) ------------------------------------

func get_exp_bar() -> ProgressBar:
	return _exp_bar


func get_hp_bar() -> ProgressBar:
	return _hp_bar


func get_sp_bar() -> ProgressBar:
	return _sp_bar


func get_stat_button(stat_name: String) -> Button:
	return _stat_buttons.get(stat_name, null)


func get_equipment_name_label(equipment_slot: String) -> Label:
	return _equip_name_labels.get(equipment_slot, null)


func get_equipment_remove_button(equipment_slot: String) -> Button:
	return _equip_remove_buttons.get(equipment_slot, null)


# --- Helpers de construcción -------------------------------------------------

func _make_bar(fill_color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0.0, 18.0)
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = 0.0
	bar.add_theme_stylebox_override("fill", _bar_fill_style(fill_color))
	return bar


func _bar_fill_style(fill_color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill_color
	style.set_corner_radius_all(2)
	return style


func _make_caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", Color(0.78, 0.76, 0.70))
	return label


func _separator() -> HSeparator:
	return HSeparator.new()
