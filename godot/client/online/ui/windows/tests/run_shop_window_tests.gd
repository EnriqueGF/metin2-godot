extends SceneTree
# Verifica el contrato de la ventana de TIENDA recompuesta 1:1 (ShopWindow sobre
# LegacyBoard con el catálogo de assets legacy real):
# - la ventana mide 184x328 y expone la rejilla ItemSlot de 40 celdas (5x8) en
#   (12,34) con paso 32, y los botones Comprar/Vender de 61x21 en (21,295)/(104,295),
#   con las coords EXACTAS de uiscript/uiscript/shopdialog.py,
# - render() llena los primeros slots con la oferta (poción 27001, espada 10) y su
#   precio en yang aparece en el tooltip (como el SetShopItem del uishop original),
# - pulsar el slot de la poción en modo COMPRA emite buy_item(entity_id_del_NPC, 27001, 1),
# - con oro insuficiente o sin NPC tienda seleccionado las celdas se deshabilitan,
# - en modo VENTA pulsar una celda no emite (el servidor aún no soporta vender).

const ShopWindow = preload("res://client/online/ui/windows/shop_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

const SHOP_NPC_ENTITY_ID := 900

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_SHOP_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("SHOP_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_SHOP_WINDOW_TEST_FAILED checks=%d failures=%d" % [
		_checks, _failures.size(),
	])
	quit(1)


func _run() -> void:
	var catalog := Catalog.load_catalog(Catalog.default_root())
	if not bool(catalog.ok):
		_failures.append("catálogo UI no carga: %s" % str(catalog.get("code", "")))
		return

	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := ShopWindow.new(catalog.textures)
	layer.add_child(window)

	# Precios canónicos de la Tienda General (fuente de verdad: GameplayCatalog).
	var potion_vnum := GameplayCatalog.ITEM_RED_POTION_SMALL
	var sword_vnum := GameplayCatalog.ITEM_SWORD_PLUS_0
	var potion_price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, potion_vnum)
	var sword_price := GameplayCatalog.shop_price(GameplayCatalog.NPC_GENERAL_STORE, sword_vnum)
	_check(potion_price == 32, "el catálogo cobra 32 yang por la poción 27001")
	_check(sword_price == 100, "el catálogo cobra 100 yang por la espada 10")

	# 1) Geometría canónica de shopdialog.py.
	_check(window.size == Vector2(184.0, 328.0), "la ventana mide 184x328 (shopdialog.py)")
	_check(window._slots.size() == 40, "la rejilla ItemSlot expone 40 celdas (5x8)")
	var first_slot: Button = window._slots[0]
	_check(first_slot.position == Vector2(12.0, 34.0), "el primer slot arranca en (12,34)")
	_check(first_slot.size == Vector2(32.0, 32.0), "cada slot mide 32x32")
	# Segundo slot de la fila 0 -> paso 32 en x.
	_check(window._slots[1].position == Vector2(44.0, 34.0), "el paso horizontal de la rejilla es 32")
	# Primera celda de la fila 1 -> paso 32 en y.
	_check(window._slots[5].position == Vector2(12.0, 66.0), "el paso vertical de la rejilla es 32")
	_check(window._buy_button.position == Vector2(21.0, 295.0), "BuyButton en (21,295)")
	_check(window._buy_button.size == Vector2(61.0, 21.0), "BuyButton mide 61x21")
	_check(window._sell_button.position == Vector2(104.0, 295.0), "SellButton en (104,295)")

	# Estado de prueba: oro suficiente y un NPC Tienda General seleccionado.
	var state := OnlineClientState.new()
	state.gold = 500
	state.selected_entity = {
		"kind": "npc",
		"entity_id": SHOP_NPC_ENTITY_ID,
		"vnum": GameplayCatalog.NPC_GENERAL_STORE,
		"role": "shop",
	}

	# Captura de la señal de compra.
	var purchases: Array[Array] = []
	window.buy_item.connect(
		func(npc_entity_id: int, item_vnum: int, count: int) -> void:
			purchases.append([npc_entity_id, item_vnum, count])
	)

	window.render(state)

	# 2) La oferta llena los primeros slots con la poción y la espada.
	var potion_slot_index := window.slot_index_for_vnum(potion_vnum)
	var sword_slot_index := window.slot_index_for_vnum(sword_vnum)
	_check(potion_slot_index == 0, "la poción 27001 ocupa el primer slot")
	_check(sword_slot_index == 1, "la espada 10 ocupa el segundo slot")

	# 3) Cada slot ocupado lleva el precio en yang en su tooltip.
	var potion_slot: Button = window._slots[potion_slot_index]
	var sword_slot: Button = window._slots[sword_slot_index]
	_check(potion_slot.tooltip_text.contains("Poción"), "el tooltip de la poción muestra su nombre")
	_check(potion_slot.tooltip_text.contains("32"), "el tooltip de la poción muestra el precio 32")
	_check(sword_slot.tooltip_text.contains("Espada"), "el tooltip de la espada muestra su nombre")
	_check(sword_slot.tooltip_text.contains("100"), "el tooltip de la espada muestra el precio 100")

	# 4) Con NPC tienda y oro suficiente, las celdas ocupadas están habilitadas y las
	# vacías deshabilitadas.
	_check(not potion_slot.disabled, "slot de la poción habilitado con oro y NPC")
	_check(not sword_slot.disabled, "slot de la espada habilitado con oro y NPC")
	_check(window._slots[39].disabled, "los slots vacíos quedan deshabilitados")

	# 5) Pulsar el slot de la poción en modo COMPRA emite buy_item(900, 27001, 1).
	potion_slot.pressed.emit()
	_check(purchases.size() == 1, "pulsar el slot de la poción emite una compra")
	if purchases.size() == 1:
		_check(purchases[0][0] == SHOP_NPC_ENTITY_ID, "la compra apunta al entity_id del NPC (900)")
		_check(purchases[0][1] == potion_vnum, "la compra usa el vnum de la poción (27001)")
		_check(purchases[0][2] == 1, "la compra pide cantidad 1")

	# 6) En modo VENTA pulsar una celda no compra (el servidor no soporta vender).
	window._sell_button.button_pressed = true
	potion_slot.pressed.emit()
	_check(purchases.size() == 1, "en modo VENTA pulsar el slot no emite compra")
	window._buy_button.button_pressed = true

	# 7) Oro insuficiente: con menos yang que el item más barato, la celda se
	# deshabilita y no emite (fail-closed).
	var poor_state := OnlineClientState.new()
	poor_state.gold = potion_price - 1
	poor_state.selected_entity = {
		"kind": "npc",
		"entity_id": SHOP_NPC_ENTITY_ID,
		"vnum": GameplayCatalog.NPC_GENERAL_STORE,
		"role": "shop",
	}
	window.render(poor_state)
	_check(potion_slot.disabled, "sin oro suficiente el slot de la poción queda deshabilitado")
	_check(sword_slot.disabled, "sin oro suficiente el slot de la espada queda deshabilitado")
	potion_slot.pressed.emit()
	_check(purchases.size() == 1, "sin oro suficiente pulsar el slot no emite")

	# 8) Sin NPC tienda seleccionado: las celdas se deshabilitan aunque sobre oro.
	var no_npc_state := OnlineClientState.new()
	no_npc_state.gold = 10000
	window.render(no_npc_state)
	_check(potion_slot.disabled, "sin NPC tienda el slot de la poción queda deshabilitado")
	_check(sword_slot.disabled, "sin NPC tienda el slot de la espada queda deshabilitado")
	potion_slot.pressed.emit()
	_check(purchases.size() == 1, "sin NPC tienda pulsar el slot no emite")

	# 9) render() es idempotente: volver al estado válido rehabilita la compra.
	window.render(state)
	_check(not potion_slot.disabled, "render idempotente rehabilita el slot con NPC y oro")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
