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
# - en modo VENTA la rejilla vuelca el INVENTARIO del jugador: los ítems que la tienda
#   recompra (shop_price >= 0) se habilitan y al pulsarlos emiten sell_item con el
#   inventory_slot REAL (el empaquetado hace que la celda N no sea el slot N); un ítem
#   no recomprado o una celda vacía no emiten, y sin NPC tienda/muerto tampoco.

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

	# --- Modo VENTA ---------------------------------------------------------
	# Captura de la señal de venta.
	var sells: Array[Array] = []
	window.sell_item.connect(
		func(npc_entity_id: int, inventory_slot: int, count: int) -> void:
			sells.append([npc_entity_id, inventory_slot, count])
	)

	# Inventario de prueba: poción vendible en el slot 0, espada vendible en el slot 2
	# (el slot 1 vacío para probar el empaquetado), y un ítem que la tienda NO recompra
	# en el slot 3. Vender no exige oro, así que dejamos el oro a 0.
	var non_sellable_vnum := 999999
	var sell_state := OnlineClientState.new()
	sell_state.gold = 0
	sell_state.selected_entity = {
		"kind": "npc",
		"entity_id": SHOP_NPC_ENTITY_ID,
		"vnum": GameplayCatalog.NPC_GENERAL_STORE,
		"role": "shop",
	}
	sell_state.inventory[0] = {"vnum": potion_vnum, "count": 3, "name": "Poción Roja (P)", "slot": 0}
	sell_state.inventory[2] = {"vnum": sword_vnum, "count": 1, "name": "Espada +0", "slot": 2}
	sell_state.inventory[3] = {"vnum": non_sellable_vnum, "count": 1, "name": "Chatarra", "slot": 3}

	# Conmutar a VENTA (app.SELL) re-pinta la rejilla con el inventario.
	window._sell_button.button_pressed = true
	window.render(sell_state)

	# 10) La rejilla de VENTA empaqueta el inventario: la poción (slot 0) cae en la celda
	# 0 y la espada (slot 2) en la celda 1, saltándose el slot 1 vacío.
	var potion_cell_index := window.cell_index_for_inventory_slot(0)
	var sword_cell_index := window.cell_index_for_inventory_slot(2)
	var junk_cell_index := window.cell_index_for_inventory_slot(3)
	_check(potion_cell_index == 0, "en VENTA la poción del slot 0 ocupa la primera celda")
	_check(sword_cell_index == 1, "en VENTA la espada del slot 2 se empaqueta en la celda 1")
	_check(junk_cell_index == 2, "en VENTA el ítem no recomprado ocupa una celda")

	var sell_potion_cell: Button = window._slots[potion_cell_index]
	var sell_sword_cell: Button = window._slots[sword_cell_index]
	var junk_cell: Button = window._slots[junk_cell_index]

	# 11) Los ítems que la tienda recompra están habilitados; el que no, deshabilitado.
	_check(not sell_potion_cell.disabled, "la poción vendible está habilitada con NPC tienda")
	_check(not sell_sword_cell.disabled, "la espada vendible está habilitada con NPC tienda")
	_check(junk_cell.disabled, "el ítem que la tienda no recompra queda deshabilitado")
	_check(window._slots[10].disabled, "las celdas sin ítem quedan deshabilitadas en VENTA")

	# 12) El tooltip de venta muestra la mitad del precio de compra (32/2 = 16).
	_check(
		sell_potion_cell.tooltip_text.contains("16"),
		"el tooltip de venta muestra la recompra (mitad de 32 = 16)",
	)

	# 13) Pulsar la poción vendible emite sell_item(900, 0, 1).
	sell_potion_cell.pressed.emit()
	_check(sells.size() == 1, "pulsar la poción vendible emite una venta")
	if sells.size() == 1:
		_check(sells[0][0] == SHOP_NPC_ENTITY_ID, "la venta apunta al entity_id del NPC (900)")
		_check(sells[0][1] == 0, "la venta usa el inventory_slot de la poción (0)")
		_check(sells[0][2] == 1, "la venta pide cantidad 1")

	# 14) Pulsar la espada empaquetada emite el slot REAL de inventario (2), no la celda (1).
	sell_sword_cell.pressed.emit()
	_check(sells.size() == 2, "pulsar la espada vendible emite otra venta")
	if sells.size() == 2:
		_check(sells[1][1] == 2, "la venta usa el inventory_slot real (2), no el índice de celda (1)")

	# 15) Un ítem que la tienda no recompra no emite venta (fail-closed).
	junk_cell.pressed.emit()
	_check(sells.size() == 2, "un ítem no recomprado no emite venta")

	# 16) Una celda vacía no emite venta (fail-closed).
	window._slots[10].pressed.emit()
	_check(sells.size() == 2, "una celda vacía no emite venta")

	# 17) Sin NPC tienda no se vende aunque el inventario tenga ítems vendibles.
	var no_shop_sell_state := OnlineClientState.new()
	no_shop_sell_state.inventory[0] = {"vnum": potion_vnum, "count": 3, "name": "Poción Roja (P)", "slot": 0}
	window.render(no_shop_sell_state)
	_check(window._slots[0].disabled, "sin NPC tienda la celda de venta queda deshabilitada")
	window._slots[0].pressed.emit()
	_check(sells.size() == 2, "sin NPC tienda pulsar no emite venta")

	# 18) Personaje muerto no vende aunque haya NPC tienda e inventario vendible.
	var dead_sell_state := OnlineClientState.new()
	dead_sell_state.is_dead = true
	dead_sell_state.selected_entity = {
		"kind": "npc",
		"entity_id": SHOP_NPC_ENTITY_ID,
		"vnum": GameplayCatalog.NPC_GENERAL_STORE,
		"role": "shop",
	}
	dead_sell_state.inventory[0] = {"vnum": potion_vnum, "count": 3, "name": "Poción Roja (P)", "slot": 0}
	window.render(dead_sell_state)
	_check(window._slots[0].disabled, "muerto la celda de venta queda deshabilitada")
	window._slots[0].pressed.emit()
	_check(sells.size() == 2, "muerto pulsar no emite venta")

	# 19) Volver a COMPRA re-pinta la oferta y no genera compras ni ventas espurias.
	window._buy_button.button_pressed = true
	window.render(state)
	_check(window.slot_index_for_vnum(potion_vnum) == 0, "volver a COMPRA re-pinta la oferta")
	_check(not window._slots[0].disabled, "volver a COMPRA rehabilita la compra de la poción")
	window._slots[0].pressed.emit()
	_check(purchases.size() == 2, "volver a COMPRA vuelve a emitir compras")
	_check(sells.size() == 2, "alternar de VENTA a COMPRA no emitió ventas espurias")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
