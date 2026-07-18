class_name ShopWindow
extends LegacyWindow

## Ventana modular de TIENDA GENERAL del HUD de mundo. Extiende LegacyWindow (barra
## de título arrastrable + botón cerrar + content_root) y pinta la oferta del NPC
## tienda: una fila por item comprable (nombre, precio en yang y botón "Comprar"),
## el oro del jugador en la cabecera y una sección de VENTA que hoy es un
## placeholder honesto (el servidor aún no soporta vender).
##
## No hace red: solo emite `buy_item(npc_entity_id, item_vnum, count)`. El HUD
## reconecta esa señal a su petición autoritativa `shop_buy_requested` ->
## `request_shop_buy` -> comando BUY_ITEM. La ventana nunca depende del HUD.
##
## La compra se dirige SIEMPRE contra el NPC tienda seleccionado en
## `state.selected_entity` (role "shop"); sin ese NPC no hay a quién comprar y los
## botones quedan deshabilitados (fail-closed).

const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

# Compra contra el NPC tienda: (entity_id del NPC, vnum del item, cantidad).
signal buy_item(npc_entity_id: int, item_vnum: int, count: int)

# La Alpha solo compra de una en una (el servidor valida stock y precio).
const BUY_COUNT := 1

# Orden de presentación de la oferta de la Tienda General. Los precios NO se
# hardcodean aquí: se leen del catálogo (GameplayCatalog.shop_price) para que la
# ventana y el servidor compartan la misma fuente de verdad.
const OFFER_ORDER := [
	GameplayCatalog.ITEM_RED_POTION_SMALL,
	GameplayCatalog.ITEM_SWORD_PLUS_0,
]

# Filas de la oferta, una por vnum comprable. Se crean una sola vez en _init() y
# render() solo actualiza su contenido y el estado disabled: así render() es
# idempotente. Estructura por vnum: {"button": Button, "price": int}.
var _rows: Dictionary = {}

# Estado del último render(), consultado por el handler de compra para ser
# fail-closed sin recalcular nada.
var _npc_entity_id := 0
var _player_gold := 0
var _is_dead := false

var _gold_label: Label
var _npc_status_label: Label


func _init() -> void:
	super("TIENDA GENERAL", Vector2(320.0, 380.0))
	_build_ui()


func _build_ui() -> void:
	# Cabecera: oro (yang) del jugador y estado del NPC tienda seleccionado.
	_gold_label = Label.new()
	_gold_label.name = "GoldLabel"
	_gold_label.add_theme_color_override("font_color", Color(0.96, 0.82, 0.32))
	_gold_label.text = "Yang: 0"
	content_root.add_child(_gold_label)

	_npc_status_label = Label.new()
	_npc_status_label.name = "NpcStatusLabel"
	_npc_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_npc_status_label.add_theme_font_size_override("font_size", 11)
	content_root.add_child(_npc_status_label)

	_add_section_title("COMPRAR")

	# Una fila por item comprable: nombre, precio y botón "Comprar".
	var offers := VBoxContainer.new()
	offers.name = "OfferList"
	offers.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	offers.add_theme_constant_override("separation", 4)
	content_root.add_child(offers)

	for vnum: int in OFFER_ORDER:
		_build_offer_row(offers, vnum)

	# Sección VENTA: placeholder honesto. El servidor aún no soporta vender, así
	# que NO se inventa un comando ni un botón funcional falso.
	_add_section_title("VENDER")
	var sell_label := Label.new()
	sell_label.name = "SellPlaceholderLabel"
	sell_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sell_label.add_theme_font_size_override("font_size", 11)
	sell_label.add_theme_color_override("font_color", Color(0.72, 0.72, 0.66))
	sell_label.text = "Venta al NPC: próximamente (el servidor aún no soporta vender)."
	content_root.add_child(sell_label)


func _build_offer_row(parent: VBoxContainer, vnum: int) -> void:
	var price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, vnum)
	var definition := GameplayCatalog.item(vnum)
	# Fail-closed: sin metadatos en el catálogo la fila no se pinta.
	if price < 0 or not definition.has("display_name_es"):
		return

	var row := HBoxContainer.new()
	row.name = "Offer%d" % vnum
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)

	var name_label := Label.new()
	name_label.name = "Name"
	name_label.text = str(definition.display_name_es)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)

	var price_label := Label.new()
	price_label.name = "Price"
	price_label.text = "%d yang" % price
	price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price_label.add_theme_color_override("font_color", Color(0.96, 0.82, 0.32))
	row.add_child(price_label)

	var buy_button := Button.new()
	buy_button.name = "Buy"
	buy_button.text = "Comprar"
	buy_button.focus_mode = Control.FOCUS_NONE
	buy_button.custom_minimum_size = Vector2(72.0, 0.0)
	# La conexión se hace una sola vez; el handler consulta el estado actual.
	buy_button.pressed.connect(_on_buy_pressed.bind(vnum))
	row.add_child(buy_button)

	_rows[vnum] = {"button": buy_button, "price": price}


func _add_section_title(text: String) -> void:
	var title := Label.new()
	title.text = text
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(0.86, 0.78, 0.5))
	content_root.add_child(title)


# Pinta la ventana desde el estado del cliente. Idempotente y fail-closed:
# habilita "Comprar" solo si hay un NPC tienda seleccionado, el jugador está vivo
# y tiene oro suficiente para ese item.
func render(state: RefCounted) -> void:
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

	_gold_label.text = "Yang: %d" % _player_gold
	_npc_status_label.text = (
		"Tienda General seleccionada. El servidor valida distancia, precio y stock."
		if _npc_entity_id != 0
		else "Selecciona una Tienda General para comprar."
	)

	for vnum: int in _rows:
		var row: Dictionary = _rows[vnum]
		var button: Button = row.button
		var price := int(row.price)
		button.disabled = (
			_npc_entity_id == 0
			or _is_dead
			or _player_gold < price
		)


func _on_buy_pressed(vnum: int) -> void:
	# Fail-closed: sin NPC tienda o con el personaje muerto no se compra.
	if _npc_entity_id == 0 or _is_dead:
		return
	if not _rows.has(vnum):
		return
	# Doble comprobación de oro: el estado pudo cambiar desde el último render().
	if _player_gold < int(_rows[vnum].price):
		return
	buy_item.emit(_npc_entity_id, vnum, BUY_COUNT)
