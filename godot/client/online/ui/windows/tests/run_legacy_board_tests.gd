extends SceneTree
# Verifica la base de ventana fiel LegacyBoard: compone el 9-slice canónico
# desde los assets legacy, expone content, arranca oculta y arrastra/cierra.

const LegacyBoard = preload("res://client/online/ui/windows/legacy_board.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	var catalog := Catalog.load_catalog(Catalog.default_root())
	if not bool(catalog.ok):
		push_error("LEGACY_BOARD_TEST catálogo UI no carga: %s" % str(catalog.get("code", "")))
		quit(1)
		return
	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var board := LegacyBoard.new(catalog.textures, Vector2(176.0, 565.0), "INVENTARIO")
	layer.add_child(board)

	_check(not board.visible, "board starts hidden")
	_check(board.content != null, "board exposes a content area")
	_check(board.size == Vector2(176.0, 565.0), "board keeps the canonical size")
	var texture_pieces := 0
	for child in board.get_children():
		if child is TextureRect:
			texture_pieces += 1
	_check(texture_pieces >= 9, "board composes the 9-slice pieces (base + 4 corners + 4 lines)")
	_check(board.get_node_or_null("TitleBar") != null, "board has a draggable title bar")

	var closed_count := [0]
	board.closed.connect(func() -> void: closed_count[0] += 1)
	board.show_window()
	_check(board.visible, "show_window makes it visible")
	board.hide_window()
	_check(not board.visible and closed_count[0] == 1, "hide_window hides and emits closed once")

	board.free()
	layer.free()

	if _failures.is_empty():
		print("METIN2_LEGACY_BOARD_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("LEGACY_BOARD_TEST_FAILURE: %s" % failure)
	print("METIN2_LEGACY_BOARD_TEST_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(1)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
