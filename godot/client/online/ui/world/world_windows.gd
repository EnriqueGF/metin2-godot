class_name LegacyWorldWindows
extends Control

## Orquestador de las ventanas del mundo. Contiene los paneles fijos heredados
## (personaje/inventario/tienda/sistema, ocultos pero aún dirigidos por el estado)
## y, sobre todo, instancia y coordina las cuatro ventanas fieles sobre LegacyBoard
## (InventoryWindow/CharacterWindow/ShopWindow/SystemWindow): las crea, alterna,
## refresca con `render(state)` y reenvía sus señales. Extraído 1:1 de
## `online_hud.gd`.

const LegacyUiKit = preload("res://client/online/ui/legacy_ui_kit.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const InventoryWindow = preload("res://client/online/ui/windows/inventory_window.gd")
const CharacterWindow = preload("res://client/online/ui/windows/character_window.gd")
const ShopWindow = preload("res://client/online/ui/windows/shop_window.gd")
const SystemWindow = preload("res://client/online/ui/windows/system_window.gd")
const QuestWindow = preload("res://client/online/ui/windows/quest_window.gd")
const SkillWindow = preload("res://client/online/ui/windows/skill_window.gd")
const ExchangeWindow = preload("res://client/online/ui/windows/exchange_window.gd")
const SafeboxWindow = preload("res://client/online/ui/windows/safebox_window.gd")
const MessengerWindow = preload("res://client/online/ui/windows/messenger_window.gd")
const PartyWindow = preload("res://client/online/ui/windows/party_window.gd")
const GuildWindow = preload("res://client/online/ui/windows/guild_window.gd")

signal use_item_requested(slot: int)
signal equip_item_requested(slot: int)
signal unequip_item_requested(equipment_slot: String)
signal shop_buy_requested(npc_entity_id: int, item_vnum: int, count: int)
signal shop_sell_requested(npc_entity_id: int, inventory_slot: int, count: int)
signal quest_accept_requested(npc_entity_id: int)
signal travel_requested(destination_map_id: int)
signal distribute_stat_requested(stat_name: String)
signal skill_activated(skill_vnum: int)
signal return_to_select_requested
signal attack_requested
signal pickup_requested

var _kit: LegacyUiKit
var _hp_label: Label
var _gold_label: Label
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
var _character_window: Control
var _inventory_window: Control
var _shop_window: Control
var _system_window: Control
var _inventory_modal: InventoryWindow
var _character_modal: CharacterWindow
var _shop_modal: ShopWindow
var _system_modal: SystemWindow
var _quest_modal: QuestWindow
var _skill_modal: SkillWindow
var _exchange_modal: ExchangeWindow
var _safebox_modal: SafeboxWindow
var _messenger_modal: MessengerWindow
var _party_modal: PartyWindow
var _guild_modal: GuildWindow
var _travel_destination_map_id := 0
var _selected_npc_entity_id := 0


func _init(kit: LegacyUiKit) -> void:
	_kit = kit


func _ready() -> void:
	name = "WorldWindows"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func _build() -> void:
	_character_window = _hud_window("CharacterWindow", Vector2(18.0, 60.0), Vector2(430.0, 0.0))
	var character_box := _window_content(_character_window)
	LegacyUiKit.add_title(character_box, "PERSONAJE")
	_hp_label = Label.new()
	_gold_label = Label.new()
	character_box.add_child(_hp_label)
	character_box.add_child(_gold_label)
	var action_row := HBoxContainer.new()
	character_box.add_child(action_row)
	_attack_button = Button.new()
	_attack_button.text = "Atacar [Espacio]"
	_attack_button.pressed.connect(func() -> void: attack_requested.emit())
	action_row.add_child(_attack_button)
	_pickup_button = Button.new()
	_pickup_button.text = "Recoger seleccionado"
	_pickup_button.pressed.connect(func() -> void: pickup_requested.emit())
	action_row.add_child(_pickup_button)
	LegacyUiKit.add_title(character_box, "EQUIPO")
	_equipment_rows = VBoxContainer.new()
	character_box.add_child(_equipment_rows)
	LegacyUiKit.add_title(character_box, "MISIÓN · GUARDIÁN 20354")
	_quest_label = Label.new()
	_quest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	character_box.add_child(_quest_label)
	_quest_button = Button.new()
	_quest_button.text = "Interactuar con guardián seleccionado"
	_quest_button.pressed.connect(_on_quest_pressed)
	character_box.add_child(_quest_button)

	_inventory_window = _hud_window("InventoryWindow", Vector2(860.0, 60.0), Vector2(340.0, 0.0))
	var inventory_box := _window_content(_inventory_window)
	LegacyUiKit.add_title(inventory_box, "INVENTARIO · 16 SLOTS")
	var inventory_scroll := ScrollContainer.new()
	inventory_scroll.custom_minimum_size = Vector2(320.0, 260.0)
	inventory_box.add_child(inventory_scroll)
	_inventory_rows = VBoxContainer.new()
	_inventory_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inventory_scroll.add_child(_inventory_rows)

	_shop_window = _hud_window("ShopWindow", Vector2(470.0, 140.0), Vector2(360.0, 0.0))
	var shop_box := _window_content(_shop_window)
	LegacyUiKit.add_title(shop_box, "TIENDA GENERAL")
	_shop_label = Label.new()
	_shop_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	shop_box.add_child(_shop_label)
	var buy_row := HBoxContainer.new()
	shop_box.add_child(buy_row)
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

	_system_window = _hud_window("SystemWindow", Vector2(470.0, 420.0), Vector2(360.0, 0.0))
	var system_box := _window_content(_system_window)
	LegacyUiKit.add_title(system_box, "VIAJE ENTRE CIUDADES")
	_travel_label = Label.new()
	_travel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	system_box.add_child(_travel_label)
	_travel_button = Button.new()
	_travel_button.pressed.connect(_on_travel_pressed)
	system_box.add_child(_travel_button)

	_build_modular_windows()


# Ventanas del mundo recreadas 1:1 desde uiscript sobre LegacyBoard (marco
# 9-slice de root/ui.py). Sustituyen los paneles fijos anteriores.
func _build_modular_windows() -> void:
	# Ventanas fieles recreadas desde uiscript (LegacyBoard); posición canónica.
	_inventory_modal = InventoryWindow.new(_kit.textures)
	# Pegado al borde derecho de la pantalla (1280 - 176), altura canónica.
	_inventory_modal.position = Vector2(1104.0, 118.0)
	add_child(_inventory_modal)
	_inventory_modal.use_item.connect(
		func(slot: int) -> void: use_item_requested.emit(slot)
	)
	_inventory_modal.equip_item.connect(
		func(slot: int) -> void: equip_item_requested.emit(slot)
	)
	_inventory_modal.unequip_item.connect(
		func(equipment_slot: String) -> void: unequip_item_requested.emit(equipment_slot)
	)

	_character_modal = CharacterWindow.new(_kit.textures)
	_character_modal.position = Vector2(24.0, 161.0)
	add_child(_character_modal)
	_character_modal.distribute_stat.connect(
		func(stat_name: String) -> void: distribute_stat_requested.emit(stat_name)
	)
	_character_modal.unequip_item.connect(
		func(equipment_slot: String) -> void: unequip_item_requested.emit(equipment_slot)
	)

	_shop_modal = ShopWindow.new(_kit.textures)
	_shop_modal.position = Vector2(480.0, 150.0)
	add_child(_shop_modal)
	_shop_modal.buy_item.connect(
		func(npc: int, vnum: int, count: int) -> void:
			shop_buy_requested.emit(npc, vnum, count)
	)
	_shop_modal.sell_item.connect(
		func(npc: int, inventory_slot: int, count: int) -> void:
			shop_sell_requested.emit(npc, inventory_slot, count)
	)

	_system_modal = SystemWindow.new(_kit.textures)
	_system_modal.position = Vector2(480.0, 300.0)
	add_child(_system_modal)
	_system_modal.travel.connect(
		func(destination_map_id: int) -> void: travel_requested.emit(destination_map_id)
	)
	_system_modal.set_music_volume.connect(_on_music_volume_changed)
	_system_modal.set_sfx_volume.connect(_on_sfx_volume_changed)
	_system_modal.return_to_select.connect(
		func() -> void: return_to_select_requested.emit()
	)

	# Diario de misiones (sólo lectura): sin señales de acción, sólo se alterna y
	# se refresca con render(state). Aceptar la misión sigue siendo interacción con
	# el Guardián. Posición canónica libre, sin solapar inventario (1104) ni tienda.
	_quest_modal = QuestWindow.new(_kit.textures)
	_quest_modal.position = Vector2(690.0, 120.0)
	add_child(_quest_modal)

	# Ventana de habilidades (rejilla de slots del guerrero, VACÍA hasta que exista el
	# sistema de skills, #10): sólo se alterna y se refresca con render(state); no emite
	# acciones. Posición canónica de la ventana de personaje que la hospeda en 0.4.1
	# (characterwindow.py:18-19: x=24, y centrada), sin solapar personaje ni tienda.
	_skill_modal = SkillWindow.new(_kit.textures)
	_skill_modal.position = Vector2(300.0, 118.0)
	_skill_modal.skill_activated.connect(
		func(skill_vnum: int) -> void: skill_activated.emit(skill_vnum)
	)
	add_child(_skill_modal)

	# Ventana de intercambio entre jugadores (dos rejillas de 12 celdas, VACÍAS hasta
	# que exista el backend de comercio): sólo se alterna y se refresca con
	# render(state); no emite acciones. Recreada 1:1 de exchangedialog.py (282x167).
	# Posición canónica libre, centrada, sin solapar personaje (24) ni inventario (1104).
	_exchange_modal = ExchangeWindow.new(_kit.textures)
	_exchange_modal.position = Vector2(500.0, 250.0)
	add_child(_exchange_modal)

	# Ventana de almacén (rejilla paginada de 45 celdas por página, VACÍA hasta que
	# exista el backend de almacén): sólo se alterna y se refresca con render(state); no
	# emite acciones. Recreada 1:1 de safeboxwindow.py + uisafebox.py (176x418). Posición
	# canónica cercana a la del original (safeboxwindow.py:6-7: x=100, y=20).
	_safebox_modal = SafeboxWindow.new(_kit.textures)
	_safebox_modal.position = Vector2(140.0, 90.0)
	add_child(_safebox_modal)

	# Ventana de mensajero / lista de amigos (dos grupos canónicos Amigos/Gremio VACÍOS
	# hasta que exista el sistema de mensajería): sólo se alterna y se refresca con
	# render(state); no emite acciones. Recreada 1:1 de messengerwindow.py (170x300). La
	# posición canónica del original es (SCREEN_WIDTH-200, SCREEN_HEIGHT-450); se desplaza a
	# la derecha sin solapar el inventario (1104).
	_messenger_modal = MessengerWindow.new(_kit.textures)
	_messenger_modal.position = Vector2(920.0, 120.0)
	add_child(_messenger_modal)

	# HUD de grupo (8 boards de miembro canónicos VACÍOS hasta que exista el sistema de
	# grupo): sólo se alterna y se refresca con render(state); no emite acciones. Recreado
	# 1:1 de partymemberinfoboard.py apilado como root/uiparty.py. Posición canónica del
	# PartyWindow original (uiparty.py:560: x=10, y=52).
	_party_modal = PartyWindow.new(_kit.textures)
	_party_modal.position = Vector2(10.0, 52.0)
	add_child(_party_modal)

	# Ventana de gremio (6 páginas conmutables por pestañas, TODAS inertes hasta que exista
	# el sistema de gremios): sólo se alterna y se refresca con render(state); no emite
	# acciones. Recreada 1:1 de guildwindow.py + guildwindow_*page.py (376x356). Posición
	# canónica libre, centrada, sin solapar personaje (24) ni inventario (1104).
	_guild_modal = GuildWindow.new(_kit.textures)
	_guild_modal.position = Vector2(452.0, 100.0)
	add_child(_guild_modal)


func _on_music_volume_changed(percent: int) -> void:
	_set_bus_volume("Music", percent)


func _on_sfx_volume_changed(percent: int) -> void:
	_set_bus_volume("SFX", percent)


# Ajusta el volumen de un bus de audio por nombre; si el proyecto no define ese
# bus, cae al bus maestro para no fallar en silencio.
func _set_bus_volume(bus_name: String, percent: int) -> void:
	var bus_index := AudioServer.get_bus_index(bus_name)
	if bus_index < 0:
		bus_index = 0
	var linear := clampf(float(percent) / 100.0, 0.0, 1.0)
	AudioServer.set_bus_mute(bus_index, linear <= 0.0)
	if linear > 0.0:
		AudioServer.set_bus_volume_db(bus_index, linear_to_db(linear))


func _hud_window(
	window_name: String, window_position: Vector2, minimum_size: Vector2
) -> PanelContainer:
	var window := PanelContainer.new()
	window.name = window_name
	window.position = window_position
	window.custom_minimum_size = minimum_size
	window.visible = false
	add_child(window)
	return window


func _window_content(window: PanelContainer) -> VBoxContainer:
	var content := VBoxContainer.new()
	window.add_child(content)
	return content


# Atajos de teclado y botones de la taskbar: alternan las ventanas fieles.
func toggle_character() -> void:
	if _character_modal != null:
		_character_modal.toggle_window()


func toggle_inventory() -> void:
	if _inventory_modal != null:
		_inventory_modal.toggle_window()


func toggle_system() -> void:
	if _system_modal != null:
		_system_modal.toggle_window()


func toggle_quest() -> void:
	if _quest_modal != null:
		_quest_modal.toggle_window()


func toggle_skill() -> void:
	if _skill_modal != null:
		_skill_modal.toggle_window()


func toggle_exchange() -> void:
	if _exchange_modal != null:
		_exchange_modal.toggle_window()


func toggle_safebox() -> void:
	if _safebox_modal != null:
		_safebox_modal.toggle_window()


func toggle_messenger() -> void:
	if _messenger_modal != null:
		_messenger_modal.toggle_window()


func toggle_party() -> void:
	if _party_modal != null:
		_party_modal.toggle_window()


func toggle_guild() -> void:
	if _guild_modal != null:
		_guild_modal.toggle_window()


func render(state: RefCounted) -> void:
	_hp_label.text = "HP %d / %d · Nivel %d" % [state.hp, state.max_hp, state.level]
	_gold_label.text = "Yang: %d" % state.gold

	LegacyUiKit.clear_container(_inventory_rows)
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

	LegacyUiKit.clear_container(_equipment_rows)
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
	) + "\n" + LegacyUiKit.nearest_entity_guide(
		state.visible_npcs, GameplayCatalog.NPC_GENERAL_STORE, state, "Tienda"
	)
	_buy_potion_button.disabled = not shop_selected or state.is_dead
	_buy_sword_button.disabled = not shop_selected or state.is_dead
	# Ventanas modulares: se refrescan siempre con el estado actual; la tienda
	# se abre al seleccionar su NPC y se cierra al perder la selección, como en
	# el cliente real.
	if _inventory_modal != null:
		_inventory_modal.render(state)
	if _character_modal != null:
		_character_modal.render(state)
	if _system_modal != null:
		_system_modal.render(state)
	if _shop_modal != null:
		_shop_modal.render(state)
		if shop_selected and not _shop_modal.visible:
			_shop_modal.show_window()
		elif not shop_selected and _shop_modal.visible:
			_shop_modal.hide_window()
	# El diario de misiones se refresca siempre con el progreso actual; su
	# visibilidad la controla el jugador desde el botón de la taskbar (toggle_quest).
	if _quest_modal != null:
		_quest_modal.render(state)
	# La ventana de habilidades se refresca con el estado (slots vacíos hasta #10); su
	# visibilidad la controla el jugador desde el botón de la taskbar (toggle_skill).
	if _skill_modal != null:
		_skill_modal.render(state)
	# Intercambio y almacén: recreaciones fieles del layout, INERTES hasta que existan
	# sus backends; se refrescan con el estado (no pintan nada) y su visibilidad la
	# controla el jugador desde el toggle correspondiente.
	if _exchange_modal != null:
		_exchange_modal.render(state)
	if _safebox_modal != null:
		_safebox_modal.render(state)
	# Mensajero y grupo: recreaciones fieles del layout, INERTES hasta que existan sus
	# sistemas de mensajería/grupo; se refrescan con el estado (no pintan nada) y su
	# visibilidad la controla el jugador desde el toggle correspondiente.
	if _messenger_modal != null:
		_messenger_modal.render(state)
	if _party_modal != null:
		_party_modal.render(state)
	# Gremio: recreación fiel del layout (6 páginas), INERTE hasta que exista el sistema de
	# gremios; se refresca con el estado (no pinta nada) y su visibilidad la controla el
	# jugador desde el toggle correspondiente.
	if _guild_modal != null:
		_guild_modal.render(state)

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
	) + "\n" + LegacyUiKit.nearest_entity_guide(
		state.visible_npcs, GameplayCatalog.NPC_CITY_GUARD, state, "Guardián"
	) + "\n" + LegacyUiKit.nearest_entity_guide(
		state.visible_mobs, GameplayCatalog.MOB_WILD_DOG, state, "Perro vivo", true
	)
	var guard_selected := (
		str(selected.get("kind", "")) == "npc"
		and int(selected.get("vnum", 0)) == GameplayCatalog.NPC_CITY_GUARD
	)
	_quest_button.disabled = not guard_selected or state.is_dead

	_travel_destination_map_id = LegacyUiKit.paired_city(state.active_map_id)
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
