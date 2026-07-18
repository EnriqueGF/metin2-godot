extends SceneTree
# Verifica el contrato de la ventana de TIENDA (ShopWindow):
# - se instancia sobre CanvasLayer y expone una fila por item comprable,
# - render() muestra el oro y los items con su precio (yang),
# - pulsar "Comprar" en la poción emite buy_item(entity_id_del_NPC, vnum, 1),
# - con oro insuficiente o sin NPC tienda seleccionado los botones se deshabilitan,
# - la sección de VENTA es un placeholder honesto (sin botón funcional falso).

const ShopWindow = preload("res://client/online/ui/windows/shop_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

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
	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := ShopWindow.new()
	layer.add_child(window)

	# Precios canónicos de la Tienda General (fuente de verdad: GameplayCatalog).
	var potion_vnum := GameplayCatalog.ITEM_RED_POTION_SMALL
	var sword_vnum := GameplayCatalog.ITEM_SWORD_PLUS_0
	var potion_price := GameplayCatalog.shop_price(
		GameplayCatalog.NPC_GENERAL_STORE, potion_vnum
	)
	var sword_price := GameplayCatalog.shop_price(
		GameplayCatalog.NPC_GENERAL_STORE, sword_vnum
	)
	_check(potion_price == 32, "el catálogo cobra 32 yang por la poción 27001")
	_check(sword_price == 100, "el catálogo cobra 100 yang por la espada 10")

	# Estado de prueba: oro suficiente y un NPC Tienda General seleccionado
	# (entity_id 900, role "shop"), como en un snapshot real.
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

	# 1) Existe una fila comprable por cada item de la oferta.
	_check(window._rows.has(potion_vnum), "la oferta incluye la poción 27001")
	_check(window._rows.has(sword_vnum), "la oferta incluye la espada 10")
	_check(window._rows.size() == 2, "la oferta expone exactamente 2 items")

	# 2) Cada fila muestra nombre y precio (yang).
	var potion_row: HBoxContainer = window.get_node("WindowColumn/WindowBody/Content/OfferList/Offer%d" % potion_vnum)
	var potion_name: Label = potion_row.get_node("Name")
	var potion_price_label: Label = potion_row.get_node("Price")
	_check(potion_name.text.contains("Poción"), "la fila de la poción muestra su nombre")
	_check(potion_price_label.text.contains("32"), "la fila de la poción muestra el precio 32")

	var sword_row: HBoxContainer = window.get_node("WindowColumn/WindowBody/Content/OfferList/Offer%d" % sword_vnum)
	var sword_name: Label = sword_row.get_node("Name")
	var sword_price_label: Label = sword_row.get_node("Price")
	_check(sword_name.text.contains("Espada"), "la fila de la espada muestra su nombre")
	_check(sword_price_label.text.contains("100"), "la fila de la espada muestra el precio 100")

	# 3) El oro (yang) se muestra en la cabecera.
	_check(window._gold_label.text.contains("500"), "la cabecera muestra el oro del jugador")

	# 4) Con NPC tienda y oro suficiente, los botones "Comprar" están habilitados.
	var potion_button: Button = window._rows[potion_vnum].button
	var sword_button: Button = window._rows[sword_vnum].button
	_check(not potion_button.disabled, "Comprar poción habilitado con oro y NPC")
	_check(not sword_button.disabled, "Comprar espada habilitado con oro y NPC")

	# 5) Pulsar "Comprar" en la poción emite buy_item(900, 27001, 1).
	potion_button.pressed.emit()
	_check(purchases.size() == 1, "pulsar Comprar emite una compra")
	if purchases.size() == 1:
		_check(purchases[0][0] == SHOP_NPC_ENTITY_ID, "la compra apunta al entity_id del NPC (900)")
		_check(purchases[0][1] == potion_vnum, "la compra usa el vnum de la poción (27001)")
		_check(purchases[0][2] == 1, "la compra pide cantidad 1")

	# 6) La sección de VENTA es un placeholder honesto (sin botón funcional).
	var sell_label: Label = window.get_node("WindowColumn/WindowBody/Content/SellPlaceholderLabel")
	_check(sell_label.text.contains("próximamente"), "la sección de venta es un placeholder honesto")

	# 7) Oro insuficiente: con menos yang que el item más barato, "Comprar" se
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
	_check(potion_button.disabled, "sin oro suficiente Comprar poción queda deshabilitado")
	_check(sword_button.disabled, "sin oro suficiente Comprar espada queda deshabilitado")
	potion_button.pressed.emit()
	_check(purchases.size() == 1, "sin oro suficiente pulsar Comprar no emite")

	# 8) Sin NPC tienda seleccionado: los botones se deshabilitan aunque sobre oro.
	var no_npc_state := OnlineClientState.new()
	no_npc_state.gold = 10000
	window.render(no_npc_state)
	_check(potion_button.disabled, "sin NPC tienda Comprar poción queda deshabilitado")
	_check(sword_button.disabled, "sin NPC tienda Comprar espada queda deshabilitado")
	potion_button.pressed.emit()
	_check(purchases.size() == 1, "sin NPC tienda pulsar Comprar no emite")

	# 9) render() es idempotente: volver al estado válido rehabilita la compra.
	window.render(state)
	_check(not potion_button.disabled, "render idempotente rehabilita Comprar con NPC y oro")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
