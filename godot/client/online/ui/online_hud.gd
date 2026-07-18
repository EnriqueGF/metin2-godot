class_name OnlineAlphaHud
extends CanvasLayer

const OnlineClientState = preload("res://client/online/online_client_state.gd")

signal login_requested(username: String, password: String)
signal refresh_characters_requested
signal create_warrior_requested(display_name: String)
signal select_character_requested(character_id: int)
signal chat_requested(message: String)
signal use_item_requested(slot: int)
signal equip_item_requested(slot: int)
signal shop_buy_requested(item_id: int)
signal quest_accept_requested(quest_id: String)
signal travel_requested(destination_map_id: int)

var _login_panel: Control
var _character_panel: Control
var _world_panel: Control
var _username: LineEdit
var _password: LineEdit
var _character_name: LineEdit
var _character_options: OptionButton
var _hp_label: Label
var _map_label: Label
var _gold_label: Label
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _inventory_rows: VBoxContainer
var _equipment_label: Label
var _shop_label: Label
var _quest_label: Label
var _quest_button: Button
var _travel_button: Button
var _error_label: Label
var _travel_destination_map_id := 0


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
	elif state.phase == OnlineClientState.Phase.WORLD:
		_render_world(state)


func _build_ui() -> void:
	var full := Control.new()
	full.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(full)

	_error_label = Label.new()
	_error_label.position = Vector2(18.0, 8.0)
	_error_label.modulate = Color(1.0, 0.42, 0.35)
	full.add_child(_error_label)

	_login_panel = _panel_at(full, Vector2(390.0, 150.0), Vector2(500.0, 330.0))
	var login_box := VBoxContainer.new()
	_login_panel.add_child(login_box)
	_add_title(login_box, "METIN2 GODOT · ALPHA 0.1")
	var contract := Label.new()
	contract.text = "Cliente online · estado confirmado por servidor"
	contract.modulate = Color(0.72, 0.86, 1.0)
	login_box.add_child(contract)
	_username = LineEdit.new()
	_username.placeholder_text = "Usuario"
	_username.text = "test"
	login_box.add_child(_username)
	_password = LineEdit.new()
	_password.placeholder_text = "Contraseña"
	_password.secret = true
	_password.text = "test"
	login_box.add_child(_password)
	var login_button := Button.new()
	login_button.text = "Entrar"
	login_button.pressed.connect(_on_login_pressed)
	login_box.add_child(login_button)

	_character_panel = _panel_at(full, Vector2(355.0, 115.0), Vector2(570.0, 440.0))
	var character_box := VBoxContainer.new()
	_character_panel.add_child(character_box)
	_add_title(character_box, "PERSONAJES")
	_character_options = OptionButton.new()
	character_box.add_child(_character_options)
	var select_button := Button.new()
	select_button.text = "Entrar con personaje seleccionado"
	select_button.pressed.connect(_on_select_pressed)
	character_box.add_child(select_button)
	var separator := HSeparator.new()
	character_box.add_child(separator)
	_character_name = LineEdit.new()
	_character_name.placeholder_text = "Nombre del nuevo Warrior"
	character_box.add_child(_character_name)
	var create_button := Button.new()
	create_button.text = "Crear Warrior"
	create_button.pressed.connect(_on_create_pressed)
	character_box.add_child(create_button)
	var refresh_button := Button.new()
	refresh_button.text = "Actualizar lista"
	refresh_button.pressed.connect(func() -> void: refresh_characters_requested.emit())
	character_box.add_child(refresh_button)

	_world_panel = Control.new()
	_world_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	full.add_child(_world_panel)
	_build_world_hud()


func _build_world_hud() -> void:
	var status_panel := PanelContainer.new()
	status_panel.position = Vector2(18.0, 35.0)
	status_panel.custom_minimum_size = Vector2(360.0, 92.0)
	_world_panel.add_child(status_panel)
	var status := VBoxContainer.new()
	status_panel.add_child(status)
	_hp_label = Label.new()
	_map_label = Label.new()
	_gold_label = Label.new()
	status.add_child(_hp_label)
	status.add_child(_map_label)
	status.add_child(_gold_label)

	var chat_panel := PanelContainer.new()
	chat_panel.position = Vector2(18.0, 455.0)
	chat_panel.custom_minimum_size = Vector2(520.0, 245.0)
	_world_panel.add_child(chat_panel)
	var chat_box := VBoxContainer.new()
	chat_panel.add_child(chat_box)
	_add_title(chat_box, "CHAT")
	_chat_log = RichTextLabel.new()
	_chat_log.custom_minimum_size = Vector2(490.0, 130.0)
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
	gameplay_panel.position = Vector2(830.0, 35.0)
	gameplay_panel.custom_minimum_size = Vector2(430.0, 650.0)
	_world_panel.add_child(gameplay_panel)
	var gameplay := VBoxContainer.new()
	gameplay_panel.add_child(gameplay)
	_add_title(gameplay, "INVENTARIO")
	_inventory_rows = VBoxContainer.new()
	gameplay.add_child(_inventory_rows)
	_add_title(gameplay, "EQUIPO")
	_equipment_label = Label.new()
	_equipment_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gameplay.add_child(_equipment_label)
	_add_title(gameplay, "TIENDA NPC")
	_shop_label = Label.new()
	_shop_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gameplay.add_child(_shop_label)
	var buy_button := Button.new()
	buy_button.text = "Comprar poción (50 yang)"
	buy_button.pressed.connect(func() -> void: shop_buy_requested.emit(27001))
	gameplay.add_child(buy_button)
	_add_title(gameplay, "MISIÓN INTRODUCTORIA")
	_quest_label = Label.new()
	_quest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gameplay.add_child(_quest_label)
	_quest_button = Button.new()
	_quest_button.text = "Aceptar misión"
	_quest_button.pressed.connect(
		func() -> void: quest_accept_requested.emit("intro_city_guard")
	)
	gameplay.add_child(_quest_button)
	_add_title(gameplay, "VIAJE")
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
			"%s · Warrior" % str(character.display_name)
		)
		var index := _character_options.item_count - 1
		_character_options.set_item_metadata(index, int(character.character_id))
		if int(character.character_id) == previous_id:
			_character_options.select(index)
	if _character_options.item_count == 0:
		_character_options.add_item("Sin personajes: crea un Warrior")
		_character_options.set_item_disabled(0, true)


func _render_world(state: RefCounted) -> void:
	_hp_label.text = "HP %d / %d" % [state.hp, state.max_hp]
	_map_label.text = "Mapa autoritativo: %d" % state.active_map_id
	_gold_label.text = "Yang: %d" % state.gold
	var chat_lines: PackedStringArray = []
	for entry: Dictionary in state.chat_entries:
		chat_lines.append("%s: %s" % [entry.sender, entry.message])
	_chat_log.text = "\n".join(chat_lines)

	_clear_container(_inventory_rows)
	for item: Dictionary in state.inventory:
		var row := HBoxContainer.new()
		var label := Label.new()
		label.text = "[%d] %s x%d" % [
			int(item.slot), str(item.name), int(item.get("quantity", 1))
		]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		if bool(item.get("usable", false)):
			var use_button := Button.new()
			use_button.text = "Usar"
			use_button.pressed.connect(_emit_use_item.bind(int(item.slot)))
			row.add_child(use_button)
		if bool(item.get("equippable", false)):
			var equip_button := Button.new()
			equip_button.text = "Equipar"
			equip_button.pressed.connect(_emit_equip_item.bind(int(item.slot)))
			row.add_child(equip_button)
		_inventory_rows.add_child(row)
	_equipment_label.text = (
		"Arma: —" if state.equipment.is_empty()
		else "Arma: %s" % str(state.equipment.get("weapon", {}).get("name", "—"))
	)
	_shop_label.text = str(state.shop.get("npc_name", "Tienda no disponible"))
	_quest_label.text = "%s · %s" % [
		str(state.quest.get("title", "Sin misión")),
		str(state.quest.get("status", "—")),
	]
	_quest_button.disabled = str(state.quest.get("status", "")) != "available"
	_travel_destination_map_id = _paired_city(state.active_map_id)
	_travel_button.text = "Viajar a mapa %d" % _travel_destination_map_id
	_travel_button.disabled = _travel_destination_map_id == 0


func _on_login_pressed() -> void:
	login_requested.emit(_username.text.strip_edges(), _password.text)


func _on_create_pressed() -> void:
	var display_name := _character_name.text.strip_edges()
	if not display_name.is_empty():
		create_warrior_requested.emit(display_name)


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


func _on_travel_pressed() -> void:
	if _travel_destination_map_id != 0:
		travel_requested.emit(_travel_destination_map_id)


func _emit_use_item(slot: int) -> void:
	use_item_requested.emit(slot)


func _emit_equip_item(slot: int) -> void:
	equip_item_requested.emit(slot)


func _panel_at(parent: Control, position: Vector2, minimum_size: Vector2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.position = position
	panel.custom_minimum_size = minimum_size
	parent.add_child(panel)
	return panel


func _add_title(container: Container, text: String) -> void:
	var title := Label.new()
	title.text = text
	title.add_theme_font_size_override("font_size", 18)
	container.add_child(title)


func _clear_container(container: Container) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()


func _paired_city(map_id: int) -> int:
	return int({1: 3, 3: 1, 21: 23, 23: 21, 41: 43, 43: 41}.get(map_id, 0))
