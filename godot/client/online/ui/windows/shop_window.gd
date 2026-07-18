class_name ShopWindow
extends LegacyBoard

## Ventana de TIENDA recompuesta 1:1 desde el cliente original
## (uiscript/uiscript/shopdialog.py + root/uishop.py). Extiende LegacyBoard, que
## aporta el marco 9-slice canónico, la barra de título arrastrable y el botón de
## cierre (el titleBar.SetCloseEvent -> Close del uishop original); esta clase
## coloca DENTRO de `content` los widgets del shopdialog.py con sus coordenadas
## EXACTAS:
##   - la rejilla ItemSlot de 5x8 = 40 celdas de 32x32 en (12,34), paso 32,
##   - el BuyButton (21,295) y el SellButton (104,295) de 61x21 (middle_button_*),
## que en el uishop original conmutan el cursor de compra/venta (app.BUY/app.SELL).
##
## No hace red: sólo emite `buy_item(npc_entity_id, item_vnum, count)`. El HUD
## reconecta esa señal a su petición autoritativa (shop_buy_requested ->
## request_shop_buy -> comando BUY_ITEM). La compra se dirige SIEMPRE contra el NPC
## tienda seleccionado en `state.selected_entity` (role "shop"); sin ese NPC no hay
## a quién comprar y las celdas quedan deshabilitadas (fail-closed).
##
## La oferta (potion 27001, espada 10) llena los primeros slots como hace
## shop.GetItemID en el original; los precios NO se hardcodean, se leen del catálogo
## (GameplayCatalog.shop_price) para compartir fuente de verdad con el servidor.
##
## Conexión esperada en el HUD (online_hud.gd):
##   _shop_modal = ShopWindow.new(_ui_textures)
##   _shop_modal.buy_item.connect(func(npc, vnum, count): shop_buy_requested.emit(npc, vnum, count))

const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Tamaño canónico (coords de uiscript/uiscript/shopdialog.py: width=184, height=328).
const BOARD_SIZE := Vector2(184.0, 328.0)

# ItemSlot grid_table (coords de shopdialog.py): x=12, y=34, x_count=5, y_count=8,
# x_step=32, y_step=32, image Slot_Base.sub -> taskbar_slot_base (misma pieza de 32x32).
const GRID_ORIGIN := Vector2(12.0, 34.0)
const GRID_COLUMNS := 5
const GRID_ROWS := 8
const CELL_STEP := 32.0
const SLOT_SIZE := Vector2(32.0, 32.0)
const SLOT_COUNT := GRID_COLUMNS * GRID_ROWS  # 40

# BuyButton (21,295) / SellButton (104,295), 61x21, middle_button_01/02/03.
# coords de shopdialog.py.
const BUY_BUTTON_POS := Vector2(21.0, 295.0)
const SELL_BUTTON_POS := Vector2(104.0, 295.0)
const ACTION_BUTTON_SIZE := Vector2(61.0, 21.0)

# Compra contra el NPC tienda: (entity_id del NPC, vnum del item, cantidad).
signal buy_item(npc_entity_id: int, item_vnum: int, count: int)

# La Alpha compra de una en una (el servidor valida stock y precio).
const BUY_COUNT := 1

# Oferta de la Tienda General en orden de slot (uishop la vuelca con shop.GetItemID).
# Los precios se leen del catálogo, no se hardcodean.
const OFFER_ORDER := [
	GameplayCatalog.ITEM_RED_POTION_SMALL,
	GameplayCatalog.ITEM_SWORD_PLUS_0,
]

# Cursor de compra/venta del uishop original (app.BUY / app.SELL). Por defecto BUY.
enum Mode { BUY, SELL }

const _FONT_COLOR := Color(0.95, 0.92, 0.80)
const _GOLD_COLOR := Color(0.96, 0.82, 0.32)

# Celdas de la rejilla (40), creadas una sola vez en _init; render() sólo actualiza.
var _slots: Array[Button] = []
# vnum comprable por índice de slot (0 = vacío).
var _slot_vnums: Array[int] = []
var _buy_button: Button
var _sell_button: Button
var _mode := Mode.BUY

# Estado del último render(): el handler de compra lo consulta para ser fail-closed.
var _npc_entity_id := 0
var _player_gold := 0
var _is_dead := false


func _init(ui_textures: Dictionary) -> void:
	super(ui_textures, BOARD_SIZE, "Tienda")  # SHOP_TITLE
	_build_item_grid()
	_build_action_buttons()


# --- Construcción de la vista (una sola vez) --------------------------------

# Rejilla ItemSlot de 5x8 en (12,34), paso 32 (coords de shopdialog.py).
func _build_item_grid() -> void:
	_slots.clear()
	_slot_vnums.clear()
	for row: int in range(GRID_ROWS):
		for col: int in range(GRID_COLUMNS):
			var index := row * GRID_COLUMNS + col
			var cell := _make_slot_cell()
			cell.name = "ShopSlot%02d" % index
			cell.position = GRID_ORIGIN + Vector2(col * CELL_STEP, row * CELL_STEP)
			cell.pressed.connect(_on_slot_pressed.bind(index))
			content.add_child(cell)
			_slots.append(cell)
			_slot_vnums.append(0)


# BuyButton/SellButton: dos toggle_button en grupo de radio (uishop conmuta el
# cursor entre app.BUY y app.SELL). BUY activo por defecto.
func _build_action_buttons() -> void:
	var group := ButtonGroup.new()

	_buy_button = _make_action_button("Comprar", BUY_BUTTON_POS, group)  # SHOP_BUY
	_buy_button.name = "BuyButton"
	_buy_button.toggled.connect(func(pressed: bool) -> void:
		if pressed:
			_mode = Mode.BUY
	)

	_sell_button = _make_action_button("Vender", SELL_BUTTON_POS, group)  # SHOP_SELL
	_sell_button.name = "SellButton"
	_sell_button.toggled.connect(func(pressed: bool) -> void:
		if pressed:
			_mode = Mode.SELL
	)

	# Fijamos BUY antes de nada: comprar es la única acción real (el servidor aún no
	# soporta vender, así que en modo VENTA pulsar una celda es un no-op honesto).
	_buy_button.button_pressed = true
	_mode = Mode.BUY


# Celda de slot 32x32: Button plano y pulsable con el marco taskbar_slot_base de
# fondo (Slot_Base.sub del original), un icono opcional y un Label de texto. Los
# hijos ignoran el ratón para que la pulsación llegue siempre al Button.
func _make_slot_cell() -> Button:
	var cell := Button.new()
	cell.flat = true
	cell.focus_mode = Control.FOCUS_NONE
	cell.custom_minimum_size = SLOT_SIZE
	cell.size = SLOT_SIZE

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
	icon.visible = false
	cell.add_child(icon)

	var label := Label.new()
	label.name = "Content"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", _FONT_COLOR)
	cell.add_child(label)
	return cell


# Botón toggle 61x21 con imagen legacy middle_button_01/02/03 (normal/over/down).
func _make_action_button(text: String, pos: Vector2, group: ButtonGroup) -> Button:
	var button := Button.new()
	button.flat = true
	button.toggle_mode = true
	button.focus_mode = Control.FOCUS_NONE
	button.button_group = group
	button.position = pos
	button.custom_minimum_size = ACTION_BUTTON_SIZE
	button.size = ACTION_BUTTON_SIZE

	var normal := _texture("button_middle_01")
	var over := _texture("button_middle_02")
	var down := _texture("button_middle_03")

	var bg := TextureRect.new()
	bg.name = "Bg"
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.texture = normal
	button.add_child(bg)

	var label := Label.new()
	label.name = "Content"
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", _FONT_COLOR)
	button.add_child(label)

	# El botón pulsado (down) refleja el modo activo; over al pasar el ratón.
	var refresh := func() -> void:
		bg.texture = down if button.button_pressed else normal
	button.toggled.connect(func(_pressed: bool) -> void: refresh.call())
	if over != null:
		button.mouse_entered.connect(func() -> void:
			if not button.button_pressed:
				bg.texture = over
		)
		button.mouse_exited.connect(func() -> void: refresh.call())
	content.add_child(button)
	return button


# --- Render -----------------------------------------------------------------

# Pinta la ventana desde el estado del cliente. Idempotente y fail-closed: habilita
# una celda sólo si hay un NPC tienda seleccionado, el jugador está vivo y tiene oro
# suficiente para ese item.
func render(state: RefCounted) -> void:
	if not (state is OnlineClientState):
		return

	_player_gold = int(state.gold)
	_is_dead = bool(state.is_dead)

	var selected: Dictionary = (
		state.selected_entity if typeof(state.selected_entity) == TYPE_DICTIONARY else {}
	)
	# El NPC tienda se identifica por su role "shop" (Tienda General 9003).
	var shop_selected := (
		str(selected.get("kind", "")) == "npc"
		and str(selected.get("role", "")) == "shop"
	)
	_npc_entity_id = int(selected.get("entity_id", 0)) if shop_selected else 0

	_repaint_slots()


func _repaint_slots() -> void:
	for index: int in range(SLOT_COUNT):
		var cell := _slots[index]
		var vnum := int(OFFER_ORDER[index]) if index < OFFER_ORDER.size() else 0
		if vnum == 0:
			_slot_vnums[index] = 0
			_clear_cell(cell)
			cell.disabled = true
			continue

		var price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, vnum)
		var definition := GameplayCatalog.item(vnum)
		# Fail-closed: sin precio o sin metadatos, la celda queda vacía.
		if price < 0 or not definition.has("display_name_es"):
			_slot_vnums[index] = 0
			_clear_cell(cell)
			cell.disabled = true
			continue

		_slot_vnums[index] = vnum
		_paint_cell(cell, str(definition.display_name_es), price)
		cell.disabled = (
			_npc_entity_id == 0
			or _is_dead
			or _player_gold < price
		)


# Sin icono de item (el pack aún no lo trae) la celda cae a la inicial del nombre;
# el precio en yang viaja en el tooltip, como el SetShopItem del cliente original.
func _paint_cell(cell: Button, display_name: String, price: int) -> void:
	var label := cell.get_node("Content") as Label
	var initial := display_name.strip_edges().substr(0, 1).to_upper()
	label.text = initial if not initial.is_empty() else "?"
	label.add_theme_color_override("font_color", _GOLD_COLOR)
	cell.tooltip_text = "%s\n%d yang" % [display_name, price]


func _clear_cell(cell: Button) -> void:
	var label := cell.get_node("Content") as Label
	label.text = ""
	cell.tooltip_text = ""


# --- Handlers ----------------------------------------------------------------

func _on_slot_pressed(index: int) -> void:
	# En modo VENTA no hacemos nada: el servidor aún no soporta vender (honesto).
	if _mode != Mode.BUY:
		return
	# Fail-closed: sin NPC tienda o con el personaje muerto no se compra.
	if _npc_entity_id == 0 or _is_dead:
		return
	var vnum := _slot_vnums[index]
	if vnum == 0:
		return
	var price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, vnum)
	# Doble comprobación de oro: el estado pudo cambiar desde el último render().
	if price < 0 or _player_gold < price:
		return
	buy_item.emit(_npc_entity_id, vnum, BUY_COUNT)


# --- Accesores (para el HUD y los tests) ------------------------------------

# Índice del slot que muestra un vnum concreto (-1 si no está en la oferta).
func slot_index_for_vnum(vnum: int) -> int:
	return _slot_vnums.find(vnum)
