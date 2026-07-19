class_name LegacyCharacterIntro
extends Control

## Pantalla de personaje canónica (introselect.py + introcreate.py): fondo, escenario
## 3D del Guerrero, tablero con cabecera (clase, reino, bandera), controles de
## selección (parámetros/stats, Empezar/Crear/Actualizar, flechas) y controles de
## creación (descripción, stats, nombre, reino, Crear/Cancelar, feedback). Extraído
## 1:1 de `online_hud.gd`.
##
## Expone los controles que el HUD y las pruebas de flujo real necesitan
## (`character_name`, `kingdom_options`, `create_button`, `select_button`,
## `character_feedback_label`); emite create/select/refresh.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Nombres localizados de las 4 clases jugables (Guerrero/Asesino/Sura/Chamán). El
# orden de GameplayCatalog.SUPPORTED_CLASSES fija el orden de los slots de clase,
# igual que el JobInitialPoints/JOB_* del cliente original (introCreate.py).
const CLASS_NAMES_ES := {
	GameplayCatalog.CLASS_WARRIOR: "Guerrero",
	GameplayCatalog.CLASS_ASSASSIN: "Asesino",
	GameplayCatalog.CLASS_SURA: "Sura",
	GameplayCatalog.CLASS_SHAMAN: "Chamán",
}
# Descripción de cada clase en el panel de creación (equivale al texto de ayuda que
# introCreate.py muestra bajo el modelo al cambiar de shape/job).
const CLASS_DESCRIPTIONS_ES := {
	GameplayCatalog.CLASS_WARRIOR: (
		"GUERRERO\n\nEspecialista en combate cuerpo a cuerpo. "
		+ "Gran fuerza, resistencia y manejo de espada."
	),
	GameplayCatalog.CLASS_ASSASSIN: (
		"ASESINO\n\nÁgil y letal. Domina la daga y el arco; "
		+ "basa su ataque en la destreza."
	),
	GameplayCatalog.CLASS_SURA: (
		"SURA\n\nGuerrero oscuro que combina espada y magia negra. "
		+ "Fuerza y poder mental a partes iguales."
	),
	GameplayCatalog.CLASS_SHAMAN: (
		"CHAMÁN\n\nSanador y apoyo del grupo. Usa campanas y abanicos; "
		+ "sobresale en inteligencia."
	),
}

enum CharacterScreenMode {
	UNSET,
	SELECT,
	CREATE,
}

signal refresh_characters_requested
signal create_character_requested(display_name: String, kingdom: int, class_id: String)
signal select_character_requested(character_id: int)

var character_name: LineEdit
var kingdom_options: OptionButton
var create_button: Button
var select_button: Button
var character_feedback_label: Label

var _kit: LegacyUiKit
var _character_options: OptionButton
var _character_select_controls: Control
var _character_create_controls: Control
var _character_class_label: TextureRect
var _character_display_name: Label
var _character_empire_name: Label
var _character_flag: TextureRect
var _intro_warrior: WarriorActor
var _class_selector: Control
var _class_buttons: Dictionary = {}
var _create_description: Label
var _create_stats_container: Control
# Clase seleccionada en el formulario de creación (por defecto, Guerrero: mantiene
# idéntico el flujo previo cuando el jugador no cambia de clase).
var _selected_class_id := GameplayCatalog.CLASS_WARRIOR
# class_id por character_id del roster, para mostrar el modelo de la clase de cada
# personaje en el preview de selección.
var _roster_class_by_id: Dictionary = {}
var _create_pending := false
var _last_character_count := -1
var _create_feedback_override := ""
var _create_feedback_is_error := false
var _character_screen_mode := CharacterScreenMode.UNSET


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "CharacterIntro"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _process(delta: float) -> void:
	# Preview del personaje girando en select/create, como en el cliente real.
	if _intro_warrior != null and visible:
		_intro_warrior.rotation.y = wrapf(
			_intro_warrior.rotation.y + delta * deg_to_rad(24.0), -PI, PI
		)


func _build() -> void:
	_kit.add_intro_background(self, "select_background")
	_build_character_stage(self)

	var board := Control.new()
	board.name = "CharacterBoard"
	board.anchor_left = 65.0 / 800.0
	board.anchor_right = 65.0 / 800.0
	board.anchor_top = 220.0 / 600.0
	board.anchor_bottom = 220.0 / 600.0
	board.offset_right = 208.0
	board.offset_bottom = 323.0
	add_child(board)

	var board_background := Panel.new()
	board_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board_background.add_theme_stylebox_override("panel", LegacyUiKit.thinboard_style())
	board.add_child(board_background)

	_character_class_label = TextureRect.new()
	_character_class_label.name = "WarriorLabel"
	_character_class_label.position = Vector2(-27.0, -149.0)
	_character_class_label.size = Vector2(256.0, 146.0)
	_character_class_label.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_character_class_label.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_character_class_label.texture = _kit.texture("warrior_label")
	_character_class_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(_character_class_label)

	_character_flag = TextureRect.new()
	_character_flag.name = "EmpireFlag"
	_character_flag.position = Vector2(21.0, 12.0)
	_character_flag.size = Vector2(64.0, 40.0)
	_character_flag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_character_flag.stretch_mode = TextureRect.STRETCH_SCALE
	_character_flag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(_character_flag)

	_character_empire_name = LegacyUiKit.intro_value_label(board, Vector2(100.0, 12.0), Vector2(91.0, 17.0))
	_character_empire_name.name = "EmpireName"
	var guild := LegacyUiKit.intro_value_label(board, Vector2(100.0, 33.0), Vector2(91.0, 17.0))
	guild.name = "GuildName"
	guild.text = "Sin gremio"

	_character_options = OptionButton.new()
	_character_options.name = "CharacterRosterModel"
	_character_options.visible = false
	board.add_child(_character_options)

	_build_character_select_controls(board)
	_build_character_create_controls(board)
	_build_class_selector(self)
	_update_character_mode_visibility()
	_update_character_create_form()


func _build_character_stage(parent: Control) -> void:
	# Escenario 3D del Guerrero canónico en el centro de select/create, como
	# en el cliente real. El fallo de carga del GLB es visible dentro del
	# propio actor; nunca un fondo vacío silencioso.
	var container := SubViewportContainer.new()
	container.name = "WarriorStage"
	container.stretch = true
	container.position = Vector2(410.0, 40.0)
	container.size = Vector2(460.0, 640.0)
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(container)
	var viewport := SubViewport.new()
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.size = Vector2i(460, 640)
	container.add_child(viewport)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42.0, -26.0, 0.0)
	light.light_energy = 1.35
	viewport.add_child(light)
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.74, 0.76, 0.84)
	environment.ambient_light_energy = 0.85
	world_environment.environment = environment
	viewport.add_child(world_environment)

	_intro_warrior = WarriorActor.new()
	_intro_warrior.name = "IntroWarrior"
	# El modelo mira a -Z (convención del mundo); el preview lo gira ~180° para
	# encarar la cámara (situada en +Z), como en la pantalla de creación real.
	_intro_warrior.rotation_degrees = Vector3(0.0, 197.0, 0.0)
	viewport.add_child(_intro_warrior)
	# En reposo el preview reproduce la animación de ESPERA (WAIT), igual que el
	# cliente real: introselect.py:369 MakeCharacter -> chr.SetLoopMotion(
	# chr.MOTION_INTRO_WAIT) e introcreate.py:346. La animación de selección
	# (intro_selected) NUNCA es el estado de reposo; solo se dispara una vez al
	# confirmar el personaje (ver _on_select_pressed / introselect.py:416-418).
	_intro_warrior.play_motion("intro_wait")

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 1.16, 3.1)
	camera.fov = 36.0
	viewport.add_child(camera)
	camera.look_at(Vector3(0.0, 0.98, 0.0), Vector3.UP)
	camera.current = true


func _build_character_select_controls(board: Control) -> void:
	_character_select_controls = Control.new()
	_character_select_controls.name = "SelectControls"
	_character_select_controls.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.add_child(_character_select_controls)

	_character_display_name = LegacyUiKit.intro_parameter_row(
		_character_select_controls, "Nombre", 63.0, ""
	)
	LegacyUiKit.intro_parameter_row(_character_select_controls, "Nivel", 89.0, "1")
	LegacyUiKit.intro_parameter_row(_character_select_controls, "Tiempo", 115.0, "0 min")
	LegacyUiKit.intro_stat_row(_character_select_controls, "HP", 141.0, 4, Color("c56969"))
	LegacyUiKit.intro_stat_row(_character_select_controls, "INT", 167.0, 3, Color("c568a4"))
	LegacyUiKit.intro_stat_row(_character_select_controls, "STR", 193.0, 6, Color("9068c5"))
	LegacyUiKit.intro_stat_row(_character_select_controls, "DEX", 219.0, 3, Color("6893c5"))

	select_button = _kit.legacy_button("xlarge", "Empezar")
	select_button.name = "StartCharacterButton"
	select_button.position = Vector2(14.0, 249.0)
	select_button.pressed.connect(_on_select_pressed)
	_character_select_controls.add_child(select_button)

	var open_create := _kit.legacy_button("large", "Crear")
	open_create.name = "OpenCreateButton"
	open_create.position = Vector2(14.0, 284.0)
	open_create.pressed.connect(_on_open_create_pressed)
	_character_select_controls.add_child(open_create)
	var refresh := _kit.legacy_button("large", "Actualizar")
	refresh.name = "RefreshCharactersButton"
	refresh.position = Vector2(105.0, 284.0)
	refresh.pressed.connect(func() -> void: refresh_characters_requested.emit())
	_character_select_controls.add_child(refresh)

	# Flechas de rotación de slot, ancladas a las mismas fracciones de pantalla
	# que el original (selectcharacterwindow.py:557-577):
	# left_button  x = SCREEN_WIDTH*450/800 = 0.5625, y = SCREEN_HEIGHT*505/600.
	# right_button x = SCREEN_WIDTH*580/800 = 0.725.
	var left := _kit.legacy_button("xlarge", "◀")
	left.name = "PreviousCharacterButton"
	left.anchor_left = 450.0 / 800.0
	left.anchor_right = 450.0 / 800.0
	left.anchor_top = 505.0 / 600.0
	left.anchor_bottom = 505.0 / 600.0
	left.offset_right = 180.0
	left.offset_bottom = 25.0
	left.pressed.connect(_cycle_character.bind(-1))
	add_child(left)
	var right := _kit.legacy_button("xlarge", "▶")
	right.name = "NextCharacterButton"
	right.anchor_left = 580.0 / 800.0
	right.anchor_right = 580.0 / 800.0
	right.anchor_top = 505.0 / 600.0
	right.anchor_bottom = 505.0 / 600.0
	right.offset_right = 180.0
	right.offset_bottom = 25.0
	right.pressed.connect(_cycle_character.bind(1))
	add_child(right)


func _build_character_create_controls(board: Control) -> void:
	_character_create_controls = Control.new()
	_character_create_controls.name = "CreateControls"
	_character_create_controls.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.add_child(_character_create_controls)

	var description_panel := Panel.new()
	description_panel.position = Vector2(8.0, 10.0)
	description_panel.size = Vector2(189.0, 122.0)
	description_panel.clip_contents = true
	var description_style := StyleBoxFlat.new()
	description_style.bg_color = Color(0.04, 0.04, 0.04, 0.78)
	description_style.border_width_left = 1
	description_style.border_width_top = 1
	description_style.border_width_right = 1
	description_style.border_width_bottom = 1
	description_style.border_color = Color("aaa6a1")
	description_panel.add_theme_stylebox_override("panel", description_style)
	_character_create_controls.add_child(description_panel)
	_create_description = Label.new()
	_create_description.name = "ClassDescription"
	_create_description.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_create_description.offset_left = 8.0
	_create_description.offset_top = 8.0
	_create_description.offset_right = -8.0
	_create_description.offset_bottom = -8.0
	_create_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_create_description.add_theme_font_size_override("font_size", 12)
	_create_description.text = String(CLASS_DESCRIPTIONS_ES[_selected_class_id])
	description_panel.add_child(_create_description)

	# Barras de stats base de la clase (VIT/INT/STR/DEX de JobInitialPoints). Viven
	# en su propio contenedor para repoblarse al cambiar de clase seleccionada.
	_create_stats_container = Control.new()
	_create_stats_container.name = "CreateStats"
	_create_stats_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_create_stats_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_character_create_controls.add_child(_create_stats_container)
	_populate_create_stats(_selected_class_id)

	var name_label := Label.new()
	name_label.position = Vector2(15.0, 218.0)
	name_label.text = "Nombre"
	_character_create_controls.add_child(name_label)
	character_name = LineEdit.new()
	character_name.name = "CharacterNameInput"
	character_name.position = Vector2(65.0, 216.0)
	character_name.size = Vector2(125.0, 20.0)
	character_name.max_length = 12
	character_name.text_changed.connect(_on_character_name_changed)
	_character_create_controls.add_child(character_name)

	var kingdom_label := Label.new()
	kingdom_label.position = Vector2(15.0, 247.0)
	kingdom_label.text = "Reino"
	_character_create_controls.add_child(kingdom_label)
	kingdom_options = OptionButton.new()
	kingdom_options.name = "KingdomOptions"
	kingdom_options.position = Vector2(65.0, 242.0)
	kingdom_options.size = Vector2(125.0, 24.0)
	for kingdom: int in [1, 2, 3]:
		kingdom_options.add_item(LegacyUiKit.empire_name(kingdom), kingdom)
	kingdom_options.select(0)
	kingdom_options.item_selected.connect(_on_kingdom_selected)
	_character_create_controls.add_child(kingdom_options)

	create_button = _kit.legacy_button("large", "Crear")
	create_button.name = "CreateCharacterButton"
	create_button.position = Vector2(11.0, 294.0)
	create_button.pressed.connect(_on_create_pressed)
	_character_create_controls.add_child(create_button)
	var cancel := _kit.legacy_button("large", "Cancelar")
	cancel.name = "CancelCreateButton"
	cancel.position = Vector2(109.0, 294.0)
	cancel.pressed.connect(_on_cancel_create_pressed)
	_character_create_controls.add_child(cancel)

	character_feedback_label = Label.new()
	character_feedback_label.name = "CharacterCreateFeedback"
	character_feedback_label.position = Vector2(0.0, 330.0)
	character_feedback_label.size = Vector2(260.0, 58.0)
	character_feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_character_create_controls.add_child(character_feedback_label)


# Selector de clase de la pantalla de creación: cuatro slots (Guerrero/Asesino/
# Sura/Chamán) centrados bajo el modelo 3D, fieles a la selección de shape/job de
# introCreate.py (el original elige la clase con slots/flechas junto al personaje).
# Sólo visible en modo creación. Al elegir una clase actualiza el modelo del
# preview, la descripción, las barras de stats y el class_id que se emite al crear.
func _build_class_selector(parent: Control) -> void:
	_class_selector = Control.new()
	_class_selector.name = "ClassSelector"
	_class_selector.anchor_left = 400.0 / 800.0
	_class_selector.anchor_right = 400.0 / 800.0
	_class_selector.anchor_top = 468.0 / 600.0
	_class_selector.anchor_bottom = 468.0 / 600.0
	parent.add_child(_class_selector)
	var index := 0
	for class_id: String in GameplayCatalog.SUPPORTED_CLASSES:
		var button := _kit.legacy_button("large", String(CLASS_NAMES_ES[class_id]))
		button.name = "ClassButton_%s" % class_id
		# Sin foco de teclado: evita que Intro/Espacio activen un slot enfocado.
		button.focus_mode = Control.FOCUS_NONE
		# Cuatro botones "large" (88px) centrados con paso de 92px: -186, -94, -2, 90.
		button.position = Vector2(-186.0 + index * 92.0, 0.0)
		button.pressed.connect(_on_class_selected.bind(class_id))
		_class_selector.add_child(button)
		_class_buttons[class_id] = button
		index += 1
	_update_class_selection_visuals()


# Repuebla las barras de stats base con los puntos iniciales de la clase
# (constants.cpp JobInitialPoints, vía GameplayCatalog.class_base_stats). La fila
# "HP" muestra la vitalidad (HT), como el tablero de creación original.
func _populate_create_stats(class_id: String) -> void:
	if _create_stats_container == null:
		return
	for child: Node in _create_stats_container.get_children():
		child.free()
	var stats: Dictionary = GameplayCatalog.class_base_stats(class_id)
	if stats.is_empty():
		stats = GameplayCatalog.class_base_stats(GameplayCatalog.CLASS_WARRIOR)
	LegacyUiKit.intro_create_stat(
		_create_stats_container, "HP", 138.0, int(stats.get("vitality", 0)), Color("c56969")
	)
	LegacyUiKit.intro_create_stat(
		_create_stats_container, "INT", 157.0, int(stats.get("intelligence", 0)), Color("c568a4")
	)
	LegacyUiKit.intro_create_stat(
		_create_stats_container, "STR", 176.0, int(stats.get("strength", 0)), Color("9068c5")
	)
	LegacyUiKit.intro_create_stat(
		_create_stats_container, "DEX", 195.0, int(stats.get("dexterity", 0)), Color("6893c5")
	)


func _on_class_selected(class_id: String) -> void:
	if _selected_class_id == class_id:
		return
	_selected_class_id = class_id
	if not _create_pending:
		_create_feedback_override = ""
	_update_class_selection_visuals()
	_apply_class_to_preview(class_id)
	if _create_description != null:
		_create_description.text = String(CLASS_DESCRIPTIONS_ES[class_id])
	_populate_create_stats(class_id)
	_update_character_create_form()


# El slot de la clase elegida queda deshabilitado (aspecto "activo/pulsado"); los
# demás quedan clicables.
func _update_class_selection_visuals() -> void:
	for class_id: String in _class_buttons:
		var button := _class_buttons[class_id] as Button
		if button != null:
			button.disabled = (class_id == _selected_class_id)


# Cambia el modelo del preview 3D al cuerpo de la clase indicada, conservando la
# animación de espera (intro_wait). Fail-closed si el actor aún no existe.
func _apply_class_to_preview(class_id: String) -> void:
	if _intro_warrior == null:
		return
	if _intro_warrior.has_method("set_class_model"):
		_intro_warrior.set_class_model(class_id)
	_intro_warrior.play_motion("intro_wait")


## Clase seleccionada en el formulario de creación (usada por las pruebas de flujo).
func selected_class_id() -> String:
	return _selected_class_id


## Selección de clase programática (paridad con un clic en el slot). La usan las
## pruebas de flujo real para crear personajes de clases no-guerreras.
func select_class(class_id: String) -> void:
	if not _class_buttons.has(class_id):
		return
	_on_class_selected(class_id)


# Reinicio al salir de la lista de personajes (login/mundo): equivale a la rama
# `else` del render del HUD original.
func reset() -> void:
	_create_pending = false
	_last_character_count = -1
	_create_feedback_override = ""
	_create_feedback_is_error = false
	_character_screen_mode = CharacterScreenMode.UNSET
	# El formulario de creación vuelve al Guerrero por defecto (flujo idéntico al
	# previo cuando no se cambia de clase).
	_selected_class_id = GameplayCatalog.CLASS_WARRIOR
	_update_class_selection_visuals()
	if _create_description != null:
		_create_description.text = String(CLASS_DESCRIPTIONS_ES[_selected_class_id])
	_populate_create_stats(_selected_class_id)
	_update_character_create_form()


func render_characters(characters: Array) -> void:
	var previous_id := 0
	if _character_options.selected >= 0 and _character_options.item_count > 0:
		var previous_metadata: Variant = _character_options.get_item_metadata(
			_character_options.selected
		)
		if typeof(previous_metadata) in [TYPE_INT, TYPE_FLOAT]:
			previous_id = int(previous_metadata)
	_character_options.clear()
	_roster_class_by_id.clear()
	for character_variant: Variant in characters:
		var character: Dictionary = character_variant
		var character_class := str(character.get("class_id", GameplayCatalog.CLASS_WARRIOR))
		_roster_class_by_id[int(character.character_id)] = character_class
		_character_options.add_item(
			"%s · %s · Reino %d" % [
				str(character.display_name),
				String(CLASS_NAMES_ES.get(character_class, "Guerrero")),
				int(character.kingdom),
			]
		)
		var index := _character_options.item_count - 1
		_character_options.set_item_metadata(index, int(character.character_id))
		if int(character.character_id) == previous_id:
			_character_options.select(index)
	if _character_options.item_count > 0 and _character_options.selected < 0:
		_character_options.select(0)
	if _character_screen_mode == CharacterScreenMode.UNSET:
		_character_screen_mode = (
			CharacterScreenMode.CREATE
			if characters.is_empty()
			else CharacterScreenMode.SELECT
		)
	elif characters.is_empty():
		_character_screen_mode = CharacterScreenMode.CREATE
	_update_selected_character_details()
	_update_character_mode_visibility()


func render_create_state(characters: Array, last_error: String) -> void:
	var character_count := characters.size()
	if _last_character_count < 0:
		_last_character_count = character_count
	elif _create_pending:
		if character_count > _last_character_count:
			_create_pending = false
			character_name.clear()
			_character_screen_mode = CharacterScreenMode.SELECT
			_set_character_create_feedback(
				"Personaje creado y añadido al roster.",
				false,
			)
		elif not last_error.is_empty():
			_create_pending = false
			_set_character_create_feedback(
				"No se pudo crear: %s" % last_error,
				true,
			)
	_last_character_count = character_count
	_update_character_create_form()
	_update_character_mode_visibility()


func _update_character_create_form() -> void:
	if create_button == null or character_feedback_label == null:
		return
	var display_name := character_name.text.strip_edges()
	var valid_name := SessionProtocolV1.is_valid_display_name(display_name)
	var kingdom_selected := kingdom_options.selected >= 0
	var roster_full := (
		_last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT
	)
	create_button.disabled = (
		_create_pending or roster_full or not valid_name or not kingdom_selected
	)
	character_name.editable = not _create_pending and not roster_full
	kingdom_options.disabled = _create_pending or roster_full
	if not _create_feedback_override.is_empty():
		character_feedback_label.text = _create_feedback_override
		character_feedback_label.modulate = (
			Color(1.0, 0.42, 0.35)
			if _create_feedback_is_error
			else Color(0.55, 1.0, 0.55)
		)
	elif _create_pending:
		character_feedback_label.text = "Creando… esperando confirmación del servidor."
		character_feedback_label.modulate = Color(0.72, 0.86, 1.0)
	elif roster_full:
		character_feedback_label.text = "La cuenta ya tiene el máximo de 4 personajes."
		character_feedback_label.modulate = Color(0.84, 0.84, 0.72)
	elif display_name.is_empty():
		character_feedback_label.text = (
			"Escribe un nombre de 2–12 caracteres ASCII "
			+ "(letras, números o _)."
		)
		character_feedback_label.modulate = Color(0.84, 0.84, 0.72)
	elif not valid_name:
		character_feedback_label.text = (
			"Nombre inválido: usa 2–12 caracteres ASCII, "
			+ "solo letras, números o _."
		)
		character_feedback_label.modulate = Color(1.0, 0.42, 0.35)
	elif kingdom_selected:
		character_feedback_label.text = "Listo para crear en Reino %d." % (
			kingdom_options.get_item_id(kingdom_options.selected)
		)
		character_feedback_label.modulate = Color(0.55, 1.0, 0.55)


func _set_character_create_feedback(message: String, is_error: bool) -> void:
	_create_feedback_override = message
	_create_feedback_is_error = is_error


func _update_character_mode_visibility() -> void:
	if _character_select_controls == null or _character_create_controls == null:
		return
	var selecting := _character_screen_mode == CharacterScreenMode.SELECT
	_character_select_controls.visible = selecting
	_character_create_controls.visible = not selecting
	# Tanto la lista (select) como la creación reposan en la animación de espera
	# (MOTION_INTRO_WAIT): introselect.py:369 y introcreate.py:346. El bug previo
	# forzaba intro_selected en la lista, así que el personaje aparecía siempre
	# con la pose de "elegido" en reposo. intro_selected solo se reproduce una
	# vez al pulsar Empezar (introselect.py:416-418, StartGame ->
	# chr.PushOnceMotion(chr.MOTION_INTRO_SELECTED, 0.1)); ver _on_select_pressed.
	if _intro_warrior != null:
		_intro_warrior.play_motion("intro_wait")
	_character_class_label.visible = true
	# Sólo el banner del Guerrero está extraído (warrior_label); la clase se
	# comunica por el selector, la descripción, el modelo 3D y la línea del roster.
	_character_class_label.texture = _kit.texture("warrior_label")
	# El selector de clase sólo aparece en creación (las flechas de slot, en select).
	if _class_selector != null:
		_class_selector.visible = not selecting
	for node_name: String in ["PreviousCharacterButton", "NextCharacterButton"]:
		var arrow := get_node_or_null(node_name) as Control
		if arrow != null:
			arrow.visible = selecting
	if selecting:
		_update_selected_character_details()
	else:
		_update_character_header(
			kingdom_options.get_item_id(kingdom_options.selected)
			if kingdom_options != null and kingdom_options.selected >= 0
			else 1,
			"Nuevo personaje",
		)
		# El preview muestra el modelo de la clase que se está creando.
		_apply_class_to_preview(_selected_class_id)


func _update_selected_character_details() -> void:
	if (
		_character_options == null
		or _character_options.item_count == 0
		or _character_options.selected < 0
	):
		_update_character_header(1, "Sin personaje")
		if select_button != null:
			select_button.disabled = true
		return
	var selected_index := _character_options.selected
	var metadata: Variant = _character_options.get_item_metadata(selected_index)
	var selected_id := int(metadata) if typeof(metadata) in [TYPE_INT, TYPE_FLOAT] else 0
	var selected_character: Dictionary = {}
	# El texto del OptionButton es solo el modelo interno; la cabecera visible
	# se deriva del roster ya normalizado por OnlineClientState.
	var roster_text := _character_options.get_item_text(selected_index)
	var components := roster_text.split(" · ", false)
	var display_name := components[0] if not components.is_empty() else "Guerrero"
	var kingdom := 1
	if components.size() >= 3:
		var raw_kingdom := components[2].trim_prefix("Reino ")
		if raw_kingdom.is_valid_int():
			kingdom = raw_kingdom.to_int()
	selected_character = {
		"character_id": selected_id,
		"display_name": display_name,
		"kingdom": kingdom,
	}
	_update_character_header(
		int(selected_character.kingdom), str(selected_character.display_name)
	)
	# El preview muestra el modelo de la clase del personaje resaltado en el roster.
	_apply_class_to_preview(
		str(_roster_class_by_id.get(selected_id, GameplayCatalog.CLASS_WARRIOR))
	)
	if select_button != null:
		select_button.disabled = selected_id <= 0


func _update_character_header(kingdom: int, display_name: String) -> void:
	if _character_display_name != null:
		_character_display_name.text = display_name
	if _character_empire_name != null:
		_character_empire_name.text = LegacyUiKit.empire_name(kingdom)
	if _character_flag != null:
		_character_flag.texture = _kit.texture({
			1: "empire_flag_a",
			2: "empire_flag_b",
			3: "empire_flag_c",
		}.get(kingdom, "empire_flag_a"))


func _cycle_character(direction: int) -> void:
	if _character_options == null or _character_options.item_count < 2:
		return
	var next_index := posmod(
		_character_options.selected + direction,
		_character_options.item_count,
	)
	_character_options.select(next_index)
	_update_selected_character_details()


func _on_create_pressed() -> void:
	var display_name := character_name.text.strip_edges()
	if _create_pending:
		return
	if _last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT:
		_set_character_create_feedback(
			"No se puede crear: la cuenta ya tiene 4 personajes.",
			true,
		)
		_update_character_create_form()
		return
	if not SessionProtocolV1.is_valid_display_name(display_name):
		_set_character_create_feedback(
			"Nombre inválido: usa 2–12 caracteres ASCII, "
			+ "solo letras, números o _.",
			true,
		)
		_update_character_create_form()
		return
	if kingdom_options.selected < 0:
		_set_character_create_feedback("Selecciona un reino antes de crear.", true)
		_update_character_create_form()
		return
	_create_feedback_override = ""
	_create_pending = true
	_update_character_create_form()
	create_character_requested.emit(
		display_name,
		kingdom_options.get_item_id(kingdom_options.selected),
		_selected_class_id,
	)


func _on_character_name_changed(_new_text: String) -> void:
	if not _create_pending:
		_create_feedback_override = ""
	_update_character_create_form()


func _on_kingdom_selected(_index: int) -> void:
	if not _create_pending:
		_create_feedback_override = ""
	if kingdom_options.selected >= 0:
		_update_character_header(
			kingdom_options.get_item_id(kingdom_options.selected),
			"Nuevo personaje",
		)
	_update_character_create_form()


func _on_open_create_pressed() -> void:
	if _last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT:
		_set_character_create_feedback(
			"No se puede crear: la cuenta ya tiene 4 personajes.",
			true,
		)
		return
	_character_screen_mode = CharacterScreenMode.CREATE
	_create_feedback_override = ""
	_update_character_mode_visibility()
	_update_character_create_form()
	character_name.grab_focus()


func _on_cancel_create_pressed() -> void:
	if _create_pending:
		return
	if _last_character_count > 0:
		_character_screen_mode = CharacterScreenMode.SELECT
		_update_character_mode_visibility()
	else:
		_set_character_create_feedback(
			"La cuenta no tiene personajes; crea un Guerrero para continuar.",
			true,
		)
		_update_character_create_form()


func _on_select_pressed() -> void:
	if _character_options.selected < 0 or _character_options.item_count == 0:
		return
	if _character_options.is_item_disabled(_character_options.selected):
		return
	# Confirmar equivale a StartGame: el hueco elegido reproduce UNA vez la
	# animación de selección (introselect.py:416-418,
	# chr.PushOnceMotion(chr.MOTION_INTRO_SELECTED, 0.1)). intro_selected no está
	# en LOOPING_MOTIONS, así que se reproduce una sola vez (LOOP_NONE).
	if _intro_warrior != null:
		_intro_warrior.play_motion("intro_selected")
	select_character_requested.emit(
		int(_character_options.get_item_metadata(_character_options.selected))
	)


## Animación en curso en el preview 3D. Reposo = "intro_wait" (WAIT); solo pasa
## a "intro_selected" tras pulsar Empezar. Usado por las pruebas de flujo real.
func preview_motion() -> String:
	if _intro_warrior == null:
		return ""
	return _intro_warrior.current_motion()
