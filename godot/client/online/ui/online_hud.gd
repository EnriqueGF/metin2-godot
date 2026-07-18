class_name OnlineAlphaHud
extends CanvasLayer

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")

signal login_requested(username: String, password: String)
signal refresh_characters_requested
signal create_warrior_requested(display_name: String, kingdom: int)
signal select_character_requested(character_id: int)
signal chat_requested(message: String)
signal attack_requested
signal pickup_requested
signal use_item_requested(slot: int)
signal equip_item_requested(slot: int)
signal unequip_item_requested(equipment_slot: String)
signal shop_buy_requested(npc_entity_id: int, item_vnum: int, count: int)
signal quest_accept_requested(npc_entity_id: int)
signal travel_requested(destination_map_id: int)

var _login_panel: Control
var _character_panel: Control
var _world_panel: Control
var _username: LineEdit
var _password: LineEdit
var _character_name: LineEdit
var _kingdom_options: OptionButton
var _character_options: OptionButton
var _create_button: Button
var _character_feedback_label: Label
var _hp_label: Label
var _map_label: Label
var _gold_label: Label
var _death_label: Label
var _selection_label: Label
var _feedback_label: Label
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _inventory_rows: VBoxContainer
var _equipment_rows: VBoxContainer
var _shop_label: Label
var _quest_label: Label
var _quest_button: Button
var _attack_button: Button
var _pickup_button: Button
var _buy_sword_button: Button
var _buy_potion_button: Button
var _travel_label: Label
var _travel_button: Button
var _error_label: Label
var _travel_destination_map_id := 0
var _selected_npc_entity_id := 0
var _create_pending := false
var _last_character_count := -1
var _create_feedback_override := ""
var _create_feedback_is_error := false


func _ready() -> void:
	_build_ui()


func render(state: RefCounted) -> void:
	if _login_panel == null:
		return
	_login_panel.visible = state.phase == OnlineClientState.Phase.LOGIN
	_character_panel.visible = state.phase == OnlineClientState.Phase.CHARACTER_LIST
	_world_panel.visible = state.phase == OnlineClientState.Phase.WORLD
	_error_label.text = "" if state.last_error.is_empty() else "Servidor: %s" % state.last_error
	if state.phase == OnlineClientState.Phase.CHARACTER_LIST:
		_render_characters(state.characters)
		_render_character_create_state(state.characters, state.last_error)
	elif state.phase == OnlineClientState.Phase.WORLD:
		_render_world(state)
	else:
		_create_pending = false
		_last_character_count = -1
		_create_feedback_override = ""
		_create_feedback_is_error = false
		_update_character_create_form()


func _build_ui() -> void:
	var full := Control.new()
	full.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(full)

	_error_label = Label.new()
	_error_label.position = Vector2(18.0, 8.0)
	_error_label.modulate = Color(1.0, 0.42, 0.35)
	full.add_child(_error_label)

	_login_panel = _panel_at(full, Vector2(390.0, 150.0), Vector2(500.0, 350.0))
	var login_box := VBoxContainer.new()
	_login_panel.add_child(login_box)
	_add_title(login_box, "METIN2 GODOT · ALPHA 0.1 ONLINE")
	var contract := Label.new()
	contract.text = "Estado autoritativo · cuenta real de prueba visible"
	contract.modulate = Color(0.72, 0.86, 1.0)
	login_box.add_child(contract)
	_username = LineEdit.new()
	_username.placeholder_text = "Usuario"
	_username.text = "alpha_test"
	login_box.add_child(_username)
	_password = LineEdit.new()
	_password.placeholder_text = "Contraseña"
	_password.secret = true
	_password.text = "alpha-pass-01"
	login_box.add_child(_password)
	var credentials := Label.new()
	credentials.text = "Credenciales Alpha: alpha_test / alpha-pass-01"
	credentials.modulate = Color(0.84, 0.84, 0.72)
	login_box.add_child(credentials)
	var login_button := Button.new()
	login_button.text = "Entrar"
	login_button.pressed.connect(_on_login_pressed)
	login_box.add_child(login_button)

	_character_panel = _panel_at(full, Vector2(355.0, 100.0), Vector2(570.0, 485.0))
	var character_box := VBoxContainer.new()
	_character_panel.add_child(character_box)
	_add_title(character_box, "PERSONAJES")
	_character_options = OptionButton.new()
	character_box.add_child(_character_options)
	var select_button := Button.new()
	select_button.text = "Entrar con personaje seleccionado"
	select_button.pressed.connect(_on_select_pressed)
	character_box.add_child(select_button)
	character_box.add_child(HSeparator.new())
	_character_name = LineEdit.new()
	_character_name.placeholder_text = "Nombre del nuevo Warrior"
	_character_name.text_changed.connect(_on_character_name_changed)
	character_box.add_child(_character_name)
	_kingdom_options = OptionButton.new()
	for kingdom in [1, 2, 3]:
		_kingdom_options.add_item("Reino %d" % kingdom, kingdom)
	_kingdom_options.select(0)
	_kingdom_options.item_selected.connect(_on_kingdom_selected)
	character_box.add_child(_kingdom_options)
	_create_button = Button.new()
	_create_button.text = "Crear Warrior en reino seleccionado"
	_create_button.pressed.connect(_on_create_pressed)
	character_box.add_child(_create_button)
	_character_feedback_label = Label.new()
	_character_feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_character_feedback_label.custom_minimum_size = Vector2(530.0, 42.0)
	character_box.add_child(_character_feedback_label)
	var refresh_button := Button.new()
	refresh_button.text = "Actualizar lista"
	refresh_button.pressed.connect(func() -> void: refresh_characters_requested.emit())
	character_box.add_child(refresh_button)
	_update_character_create_form()

	_world_panel = Control.new()
	_world_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	full.add_child(_world_panel)
	_build_world_hud()


func _build_world_hud() -> void:
	var status_panel := PanelContainer.new()
	status_panel.position = Vector2(18.0, 35.0)
	status_panel.custom_minimum_size = Vector2(520.0, 190.0)
	_world_panel.add_child(status_panel)
	var status := VBoxContainer.new()
	status_panel.add_child(status)
	_hp_label = Label.new()
	_map_label = Label.new()
	_gold_label = Label.new()
	_death_label = Label.new()
	_selection_label = Label.new()
	_selection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feedback_label = Label.new()
	_feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.add_child(_hp_label)
	status.add_child(_map_label)
	status.add_child(_gold_label)
	status.add_child(_death_label)
	status.add_child(_selection_label)
	status.add_child(_feedback_label)

	var action_row := HBoxContainer.new()
	status.add_child(action_row)
	_attack_button = Button.new()
	_attack_button.text = "Atacar [Espacio]"
	_attack_button.pressed.connect(func() -> void: attack_requested.emit())
	action_row.add_child(_attack_button)
	_pickup_button = Button.new()
	_pickup_button.text = "Recoger seleccionado"
	_pickup_button.pressed.connect(func() -> void: pickup_requested.emit())
	action_row.add_child(_pickup_button)

	var chat_panel := PanelContainer.new()
	chat_panel.position = Vector2(18.0, 445.0)
	chat_panel.custom_minimum_size = Vector2(520.0, 255.0)
	_world_panel.add_child(chat_panel)
	var chat_box := VBoxContainer.new()
	chat_panel.add_child(chat_box)
	_add_title(chat_box, "CHAT DEL MAPA")
	_chat_log = RichTextLabel.new()
	_chat_log.custom_minimum_size = Vector2(490.0, 140.0)
	_chat_log.bbcode_enabled = false
	chat_box.add_child(_chat_log)
	var chat_row := HBoxContainer.new()
	chat_box.add_child(chat_row)
	_chat_input = LineEdit.new()
	_chat_input.custom_minimum_size = Vector2(390.0, 0.0)
	_chat_input.placeholder_text = "Mensaje"
	_chat_input.text_submitted.connect(func(_text: String) -> void: _on_chat_pressed())
	chat_row.add_child(_chat_input)
	var chat_button := Button.new()
	chat_button.text = "Enviar"
	chat_button.pressed.connect(_on_chat_pressed)
	chat_row.add_child(chat_button)

	var gameplay_panel := PanelContainer.new()
	gameplay_panel.position = Vector2(735.0, 35.0)
	gameplay_panel.custom_minimum_size = Vector2(525.0, 665.0)
	_world_panel.add_child(gameplay_panel)
	var gameplay := VBoxContainer.new()
	gameplay_panel.add_child(gameplay)
	_add_title(gameplay, "INVENTARIO · 16 SLOTS AUTORITATIVOS")
	var inventory_scroll := ScrollContainer.new()
	inventory_scroll.custom_minimum_size = Vector2(490.0, 175.0)
	gameplay.add_child(inventory_scroll)
	_inventory_rows = VBoxContainer.new()
	_inventory_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inventory_scroll.add_child(_inventory_rows)
	_add_title(gameplay, "EQUIPO")
	_equipment_rows = VBoxContainer.new()
	gameplay.add_child(_equipment_rows)
	_add_title(gameplay, "TIENDA GENERAL · SELECCIONA NPC 9003")
	_shop_label = Label.new()
	_shop_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gameplay.add_child(_shop_label)
	var buy_row := HBoxContainer.new()
	gameplay.add_child(buy_row)
	_buy_potion_button = Button.new()
	_buy_potion_button.text = "Poción 27001 · 32 yang"
	_buy_potion_button.pressed.connect(
		_emit_shop_buy.bind(GameplayCatalog.ITEM_RED_POTION_SMALL)
	)
	buy_row.add_child(_buy_potion_button)
	_buy_sword_button = Button.new()
	_buy_sword_button.text = "Espada 10 · 100 yang"
	_buy_sword_button.pressed.connect(
		_emit_shop_buy.bind(GameplayCatalog.ITEM_SWORD_PLUS_0)
	)
	buy_row.add_child(_buy_sword_button)
	_add_title(gameplay, "MISIÓN · ENCUENTRA AL GUARDIÁN 20354")
	_quest_label = Label.new()
	_quest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gameplay.add_child(_quest_label)
	_quest_button = Button.new()
	_quest_button.text = "Interactuar con guardián seleccionado"
	_quest_button.pressed.connect(_on_quest_pressed)
	gameplay.add_child(_quest_button)
	_add_title(gameplay, "VIAJE ENTRE CIUDADES")
	_travel_label = Label.new()
	_travel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gameplay.add_child(_travel_label)
	_travel_button = Button.new()
	_travel_button.pressed.connect(_on_travel_pressed)
	gameplay.add_child(_travel_button)


func _render_characters(characters: Array) -> void:
	var previous_id := 0
	if _character_options.selected >= 0 and _character_options.item_count > 0:
		var previous_metadata: Variant = _character_options.get_item_metadata(
			_character_options.selected
		)
		if typeof(previous_metadata) in [TYPE_INT, TYPE_FLOAT]:
			previous_id = int(previous_metadata)
	_character_options.clear()
	for character_variant: Variant in characters:
		var character: Dictionary = character_variant
		_character_options.add_item(
			"%s · Warrior · Reino %d" % [
				str(character.display_name), int(character.kingdom),
			]
		)
		var index := _character_options.item_count - 1
		_character_options.set_item_metadata(index, int(character.character_id))
		if int(character.character_id) == previous_id:
			_character_options.select(index)
	if _character_options.item_count == 0:
		_character_options.add_item("Sin personajes: crea un Warrior")
		_character_options.set_item_disabled(0, true)


func _render_character_create_state(characters: Array, last_error: String) -> void:
	var character_count := characters.size()
	if _last_character_count < 0:
		_last_character_count = character_count
	elif _create_pending:
		if character_count > _last_character_count:
			_create_pending = false
			_character_name.clear()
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


func _update_character_create_form() -> void:
	if _create_button == null or _character_feedback_label == null:
		return
	var display_name := _character_name.text.strip_edges()
	var valid_name := SessionProtocolV1.is_valid_display_name(display_name)
	var kingdom_selected := _kingdom_options.selected >= 0
	var roster_full := (
		_last_character_count >= SessionProtocolV1.MAX_CHARACTERS_PER_ACCOUNT
	)
	_create_button.disabled = (
		_create_pending or roster_full or not valid_name or not kingdom_selected
	)
	_character_name.editable = not _create_pending and not roster_full
	_kingdom_options.disabled = _create_pending or roster_full
	if not _create_feedback_override.is_empty():
		_character_feedback_label.text = _create_feedback_override
		_character_feedback_label.modulate = (
			Color(1.0, 0.42, 0.35)
			if _create_feedback_is_error
			else Color(0.55, 1.0, 0.55)
		)
	elif _create_pending:
		_character_feedback_label.text = "Creando… esperando confirmación del servidor."
		_character_feedback_label.modulate = Color(0.72, 0.86, 1.0)
	elif roster_full:
		_character_feedback_label.text = "La cuenta ya tiene el máximo de 4 personajes."
		_character_feedback_label.modulate = Color(0.84, 0.84, 0.72)
	elif display_name.is_empty():
		_character_feedback_label.text = (
			"Escribe un nombre de 2–24 caracteres ASCII "
			+ "(letras, números o _)."
		)
		_character_feedback_label.modulate = Color(0.84, 0.84, 0.72)
	elif not valid_name:
		_character_feedback_label.text = (
			"Nombre inválido: usa 2–24 caracteres ASCII, "
			+ "solo letras, números o _."
		)
		_character_feedback_label.modulate = Color(1.0, 0.42, 0.35)
	elif kingdom_selected:
		_character_feedback_label.text = "Listo para crear en Reino %d." % (
			_kingdom_options.get_item_id(_kingdom_options.selected)
		)
		_character_feedback_label.modulate = Color(0.55, 1.0, 0.55)


func _set_character_create_feedback(message: String, is_error: bool) -> void:
	_create_feedback_override = message
	_create_feedback_is_error = is_error


func _render_world(state: RefCounted) -> void:
	_hp_label.text = "HP %d / %d · Nivel %d" % [state.hp, state.max_hp, state.level]
	_map_label.text = "Mapa %d · Reino %d · source (%d, %d) · tick %d" % [
		state.active_map_id, state.empire_id, state.position_x, state.position_y,
		state.last_gameplay_server_tick,
	]
	_gold_label.text = "Yang: %d" % state.gold
	if state.is_dead:
		_death_label.text = "HAS MUERTO · respawn autoritativo en ~%d ticks" % maxi(
			0, state.respawn_at_tick - state.last_gameplay_server_tick
		)
		_death_label.modulate = Color(1.0, 0.3, 0.25)
	else:
		_death_label.text = "Vivo · ataque disponible desde tick %d" % state.next_attack_tick
		_death_label.modulate = Color(0.55, 1.0, 0.55)
	_render_selection(state)
	_feedback_label.text = _feedback_text(state.last_action_feedback)

	var chat_lines: PackedStringArray = []
	for entry: Dictionary in state.chat_entries:
		chat_lines.append("%s: %s" % [entry.sender, entry.message])
	_chat_log.text = "\n".join(chat_lines)

	_clear_container(_inventory_rows)
	var occupied := 0
	for slot in range(state.inventory.size()):
		var item_variant: Variant = state.inventory[slot]
		if item_variant == null:
			continue
		occupied += 1
		var item: Dictionary = item_variant
		var row := HBoxContainer.new()
		var label := Label.new()
		label.text = "[%02d] %s (vnum %d) x%d" % [
			slot, str(item.name), int(item.vnum), int(item.count),
		]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		if bool(item.get("usable", false)):
			var use_button := Button.new()
			use_button.text = "Usar"
			use_button.disabled = state.is_dead
			use_button.pressed.connect(_emit_use_item.bind(slot))
			row.add_child(use_button)
		if bool(item.get("equippable", false)):
			var equip_button := Button.new()
			equip_button.text = "Equipar"
			equip_button.disabled = state.is_dead
			equip_button.pressed.connect(_emit_equip_item.bind(slot))
			row.add_child(equip_button)
		_inventory_rows.add_child(row)
	if occupied == 0:
		var empty_label := Label.new()
		empty_label.text = "Inventario vacío (0/16)"
		_inventory_rows.add_child(empty_label)

	_clear_container(_equipment_rows)
	for equipment_slot: String in GameplayCatalog.EQUIPMENT_SLOTS:
		var equipped: Variant = state.equipment.get(equipment_slot, null)
		var row := HBoxContainer.new()
		var label := Label.new()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text = "%s: %s" % [
			equipment_slot.capitalize(),
			"—" if equipped == null else str(equipped.name),
		]
		row.add_child(label)
		if equipped != null:
			var unequip_button := Button.new()
			unequip_button.text = "Desequipar"
			unequip_button.disabled = state.is_dead
			unequip_button.pressed.connect(
				_emit_unequip_item.bind(equipment_slot)
			)
			row.add_child(unequip_button)
		_equipment_rows.add_child(row)

	var selected: Dictionary = state.selected_entity
	var shop_selected := (
		str(selected.get("kind", "")) == "npc"
		and int(selected.get("vnum", 0)) == GameplayCatalog.NPC_GENERAL_STORE
	)
	_selected_npc_entity_id = (
		int(selected.get("entity_id", 0))
		if str(selected.get("kind", "")) == "npc"
		else 0
	)
	_shop_label.text = (
		"Tienda General seleccionada. El servidor valida distancia, precio y stock Alpha."
		if shop_selected
		else "Haz clic en la Tienda General. Precios de catálogo: poción 32, espada 100."
	) + "\n" + _nearest_entity_guide(
		state.visible_npcs, GameplayCatalog.NPC_GENERAL_STORE, state, "Tienda"
	)
	_buy_potion_button.disabled = not shop_selected or state.is_dead
	_buy_sword_button.disabled = not shop_selected or state.is_dead

	var quest_stage := int(state.quest_flags.get("main_quest_lv1.stage", 0))
	var wild_dogs := int(state.quest_flags.get("main_quest_lv1.wild_dogs", 0))
	var completed := bool(state.quest_flags.get("main_quest_lv1.completed", false))
	_quest_label.text = (
		"Stage %d · Perros %d/%d · %s. Busca el marcador 'Guardián de la Ciudad'."
		% [
			quest_stage,
			wild_dogs,
			GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS,
			"completada" if completed else "en curso/no iniciada",
		]
	) + "\n" + _nearest_entity_guide(
		state.visible_npcs, GameplayCatalog.NPC_CITY_GUARD, state, "Guardián"
	) + "\n" + _nearest_entity_guide(
		state.visible_mobs, GameplayCatalog.MOB_WILD_DOG, state, "Perro vivo", true
	)
	var guard_selected := (
		str(selected.get("kind", "")) == "npc"
		and int(selected.get("vnum", 0)) == GameplayCatalog.NPC_CITY_GUARD
	)
	_quest_button.disabled = not guard_selected or state.is_dead

	_travel_destination_map_id = _paired_city(state.active_map_id)
	var town := CityMapRules.default_spawn(state.active_map_id)
	var town_distance := Vector2(
		float(state.position_x - town.x), float(state.position_y - town.y)
	).length() / 100.0
	_travel_label.text = (
		"Debes estar cerca de Town: (%d, %d), ahora a %.1f m. La proximidad la decide el servidor."
		% [town.x, town.y, town_distance]
	)
	_travel_button.text = "Solicitar viaje a mapa %d" % _travel_destination_map_id
	_travel_button.disabled = _travel_destination_map_id == 0 or state.is_dead
	_attack_button.disabled = state.is_dead or str(selected.get("kind", "")) != "mob"
	_pickup_button.disabled = state.is_dead or str(selected.get("kind", "")) != "drop"


func _render_selection(state: RefCounted) -> void:
	var selected: Dictionary = state.selected_entity
	if selected.is_empty():
		_selection_label.text = (
			"Objetivo: ninguno · clic mob=seleccionar, clic drop=recoger, clic NPC=interactuar"
		)
		return
	var dx: int = int(selected.get("position_x", 0)) - int(state.position_x)
	var dy: int = int(selected.get("position_y", 0)) - int(state.position_y)
	var distance: float = Vector2(float(dx), float(dy)).length() / 100.0
	_selection_label.text = "Objetivo: %s [%s #%d] · %.1f m · Δsource (%+d, %+d) · coords (%d, %d)" % [
		str(selected.get("name", "entidad")),
		str(selected.get("kind", "")),
		int(selected.get("entity_id", 0)),
		distance,
		dx,
		dy,
		int(selected.get("position_x", 0)),
		int(selected.get("position_y", 0)),
	]


func _feedback_text(feedback: Dictionary) -> String:
	if feedback.is_empty():
		return "Acción: —"
	return "Acción %s · %s · seq %d · tick %d" % [
		str(feedback.get("command", "")),
		str(feedback.get("code", "")),
		int(feedback.get("sequence", 0)),
		int(feedback.get("tick", -1)),
	]


func _nearest_entity_guide(
	records: Array,
	vnum: int,
	state: RefCounted,
	label: String,
	require_alive := false
) -> String:
	var nearest: Dictionary = {}
	var nearest_distance_squared: float = INF
	for record_variant: Variant in records:
		var record: Dictionary = record_variant
		if int(record.get("vnum", 0)) != vnum:
			continue
		if require_alive and not bool(record.get("alive", false)):
			continue
		var dx: int = int(record.get("position_x", 0)) - int(state.position_x)
		var dy: int = int(record.get("position_y", 0)) - int(state.position_y)
		var distance_squared: float = float(dx * dx + dy * dy)
		if distance_squared < nearest_distance_squared:
			nearest_distance_squared = distance_squared
			nearest = record
	if nearest.is_empty():
		return "%s: no visible en este snapshot." % label
	var dx: int = int(nearest.position_x) - int(state.position_x)
	var dy: int = int(nearest.position_y) - int(state.position_y)
	var proximity := "más cercana" if label == "Tienda" else "más cercano"
	return "%s %s: %.1f m · Δsource (%+d, %+d) · (%d, %d)" % [
		label,
		proximity,
		sqrt(nearest_distance_squared) / 100.0,
		dx,
		dy,
		int(nearest.position_x),
		int(nearest.position_y),
	]


func _on_login_pressed() -> void:
	login_requested.emit(_username.text.strip_edges(), _password.text)


func _on_create_pressed() -> void:
	var display_name := _character_name.text.strip_edges()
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
			"Nombre inválido: usa 2–24 caracteres ASCII, "
			+ "solo letras, números o _.",
			true,
		)
		_update_character_create_form()
		return
	if _kingdom_options.selected < 0:
		_set_character_create_feedback("Selecciona un reino antes de crear.", true)
		_update_character_create_form()
		return
	_create_feedback_override = ""
	_create_pending = true
	_update_character_create_form()
	create_warrior_requested.emit(
		display_name,
		_kingdom_options.get_item_id(_kingdom_options.selected),
	)


func _on_character_name_changed(_new_text: String) -> void:
	if not _create_pending:
		_create_feedback_override = ""
	_update_character_create_form()


func _on_kingdom_selected(_index: int) -> void:
	if not _create_pending:
		_create_feedback_override = ""
	_update_character_create_form()


func _on_select_pressed() -> void:
	if _character_options.selected < 0 or _character_options.item_count == 0:
		return
	if _character_options.is_item_disabled(_character_options.selected):
		return
	select_character_requested.emit(
		int(_character_options.get_item_metadata(_character_options.selected))
	)


func _on_chat_pressed() -> void:
	var message := _chat_input.text.strip_edges()
	if message.is_empty():
		return
	chat_requested.emit(message)
	_chat_input.clear()


func _on_quest_pressed() -> void:
	if _selected_npc_entity_id != 0:
		quest_accept_requested.emit(_selected_npc_entity_id)


func _on_travel_pressed() -> void:
	if _travel_destination_map_id != 0:
		travel_requested.emit(_travel_destination_map_id)


func _emit_shop_buy(item_vnum: int) -> void:
	if _selected_npc_entity_id != 0:
		shop_buy_requested.emit(_selected_npc_entity_id, item_vnum, 1)


func _emit_use_item(slot: int) -> void:
	use_item_requested.emit(slot)


func _emit_equip_item(slot: int) -> void:
	equip_item_requested.emit(slot)


func _emit_unequip_item(equipment_slot: String) -> void:
	unequip_item_requested.emit(equipment_slot)


func _panel_at(parent: Control, position: Vector2, minimum_size: Vector2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.position = position
	panel.custom_minimum_size = minimum_size
	parent.add_child(panel)
	return panel


func _add_title(container: Container, text: String) -> void:
	var title := Label.new()
	title.text = text
	title.add_theme_font_size_override("font_size", 17)
	container.add_child(title)


func _clear_container(container: Container) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()


func _paired_city(map_id: int) -> int:
	return int({1: 3, 3: 1, 21: 23, 23: 21, 41: 43, 43: 41}.get(map_id, 0))
