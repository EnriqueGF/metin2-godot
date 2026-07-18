extends SceneTree
# Verifica el contrato de la base modular de ventanas del HUD (LegacyWindow):
# arranca oculta, muestra/oculta con señal, alterna, retitula y se arrastra
# desde la barra de título quedando dentro del viewport.

const LegacyWindow = preload("res://client/online/ui/windows/legacy_window.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_UI_WINDOWS_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("UI_WINDOWS_TEST_FAILURE: %s" % failure)
	print("METIN2_UI_WINDOWS_TEST_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(1)


func _run() -> void:
	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := LegacyWindow.new("INVENTARIO", Vector2(320.0, 240.0))
	layer.add_child(window)

	_check(not window.visible, "window starts hidden")
	_check(window.content_root != null, "window exposes a content root")

	var closed_count := [0]
	window.closed.connect(func() -> void: closed_count[0] += 1)

	window.show_window()
	_check(window.visible, "show_window makes it visible")
	window.hide_window()
	_check(not window.visible, "hide_window hides it")
	_check(closed_count[0] == 1, "hide_window emits closed once")

	window.toggle_window()
	_check(window.visible, "toggle shows a hidden window")
	window.toggle_window()
	_check(not window.visible, "toggle hides a visible window")

	window.set_window_title("PERSONAJE")
	var title_bar := window.get_node("WindowColumn/TitleBar")
	_check(title_bar != null, "window has a draggable title bar")
	var label := title_bar.get_node("HBoxContainer/Label") if title_bar.has_node("HBoxContainer/Label") else null
	# El label es el primer hijo del HBox; validamos por búsqueda robusta.
	_check(_find_title_text(window) == "PERSONAJE", "set_window_title updates the caption")

	# Arrastre: mantener pulsado en la barra y mover el ratón reubica la ventana
	# clamped al viewport. Comprobamos el helper de clamp de forma determinista.
	window.size = Vector2(320.0, 240.0)
	var clamped: Vector2 = window._clamp_to_viewport(Vector2(-500.0, -500.0))
	_check(clamped.x >= 0.0 and clamped.y >= 0.0, "drag clamps above/left into the viewport")
	var huge: Vector2 = window._clamp_to_viewport(Vector2(99999.0, 99999.0))
	var viewport_size := Vector2(window.get_viewport_rect().size)
	_check(
		huge.x <= maxf(0.0, viewport_size.x - window.size.x) + 0.5,
		"drag clamps right edge into the viewport"
	)

	window.free()
	layer.free()


func _find_title_text(window: Node) -> String:
	for label in _labels_in(window):
		if label.text == "PERSONAJE" or label.text == "INVENTARIO":
			return label.text
	return ""


func _labels_in(node: Node) -> Array:
	var found: Array = []
	for child in node.get_children():
		if child is Label:
			found.append(child)
		found.append_array(_labels_in(child))
	return found


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
