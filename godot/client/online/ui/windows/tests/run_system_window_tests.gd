extends SceneTree
# Verifica el contrato de la ventana de SISTEMA recompuesta (SystemWindow sobre
# LegacyBoard con el catálogo de assets legacy real):
# - la ventana mide 200x258 y la columna de botones XLarge_Button (180x25) arranca
#   en (10,17) con los y canónicos de uiscript/uiscript/systemdialog.py,
# - los sliders de audio están en (110,50) y (110,75) (systemoptiondialog.py) y
#   emiten set_sfx_volume / set_music_volume,
# - la sección VIAJE ("Reiniciar en el pueblo") apunta al mapa emparejado y emite
#   travel(dest); sin par válido se deshabilita (fail-closed),
# - el botón "Volver a selección" (change_button) emite return_to_select,
# - la ayuda describe girar la cámara con el botón derecho.

const SystemWindow = preload("res://client/online/ui/windows/system_window.gd")
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const Catalog = preload("res://client/online/ui/legacy_ui_asset_catalog.gd")

var _checks := 0
var _failures: Array[String] = []


func _init() -> void:
	_run()
	if _failures.is_empty():
		print("METIN2_SYSTEM_WINDOW_TEST_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("SYSTEM_WINDOW_TEST_FAILURE: %s" % failure)
	print("METIN2_SYSTEM_WINDOW_TEST_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
	quit(1)


func _run() -> void:
	var catalog := Catalog.load_catalog(Catalog.default_root())
	if not bool(catalog.ok):
		_failures.append("catálogo UI no carga: %s" % str(catalog.get("code", "")))
		return

	var layer := CanvasLayer.new()
	get_root().add_child(layer)
	var window := SystemWindow.new(catalog.textures)
	layer.add_child(window)

	_check(not window.visible, "la ventana arranca oculta")
	_check(window.content != null, "expone content (LegacyBoard)")

	# 1) Geometría canónica de systemdialog.py.
	_check(window.size == Vector2(200.0, 258.0), "la ventana mide 200x258 (systemdialog.py)")
	_check(window._travel_button.position == Vector2(10.0, 87.0), "el botón de viaje ocupa el slot canónico (10,87)")
	_check(window._travel_button.size == Vector2(180.0, 25.0), "los botones XLarge miden 180x25")
	_check(window._return_button.position == Vector2(10.0, 117.0), "change_button en (10,117)")
	_check(window._exit_button.position == Vector2(10.0, 177.0), "exit_button en (10,177)")
	_check(window._exit_button.disabled, "exit_button es un placeholder honesto (deshabilitado)")
	# Sliders de audio en sus coords canónicas de systemoptiondialog.py.
	_check(window._sfx_slider.position == Vector2(110.0, 50.0), "sound_volume_controller en (110,50)")
	_check(window._music_slider.position == Vector2(110.0, 75.0), "music_volume_controller en (110,75)")

	# Estado en City1 (Shinsoo, id 1); el destino emparejado debe ser City2 (id 3).
	var state := OnlineClientState.new()
	state.active_map_id = 1
	window.render(state)

	var travel_ids: Array[int] = []
	window.travel.connect(func(destination_map_id: int) -> void: travel_ids.append(destination_map_id))

	_check(window._travel_destination_map_id == 3, "City1 (1) empareja con City2 (3)")
	_check(not window._travel_button.disabled, "el botón de viaje está habilitado con par válido")
	window._travel_button.pressed.emit()
	_check(travel_ids == [3], "pulsar viajar emite travel(3)")

	# Re-render en City2 (id 3): el destino pasa a City1 (id 1). Idempotencia.
	state.active_map_id = 3
	window.render(state)
	window.render(state)
	_check(window._travel_destination_map_id == 1, "City2 (3) empareja con City1 (1) tras re-render")
	travel_ids.clear()
	window._travel_button.pressed.emit()
	_check(travel_ids == [1], "pulsar viajar tras re-render emite travel(1)")

	# Mapa sin par (0): botón deshabilitado y no emite (fail-closed).
	state.active_map_id = 0
	window.render(state)
	_check(window._travel_destination_map_id == 0, "mapa sin par -> destino 0")
	_check(window._travel_button.disabled, "sin par válido el botón se deshabilita")
	travel_ids.clear()
	window._travel_button.pressed.emit()
	_check(travel_ids.is_empty(), "sin par válido pulsar no emite travel")

	# Audio: mover cada slider emite el porcentaje entero correspondiente. En Godot
	# 4.7 Range suprime value_changed en asignaciones antes del primer frame; se
	# reproduce el gesto del usuario fijando el valor y emitiendo value_changed.
	var music_values: Array[int] = []
	var sfx_values: Array[int] = []
	window.set_music_volume.connect(func(percent: int) -> void: music_values.append(percent))
	window.set_sfx_volume.connect(func(percent: int) -> void: sfx_values.append(percent))
	window._music_slider.value = 40.0
	window._music_slider.value_changed.emit(window._music_slider.value)
	_check(music_values == [40], "mover el slider de música emite set_music_volume(40)")
	window._sfx_slider.value = 25.0
	window._sfx_slider.value_changed.emit(window._sfx_slider.value)
	_check(sfx_values == [25], "mover el slider de efectos emite set_sfx_volume(25)")

	# Volver a selección: el change_button emite return_to_select.
	var return_count := [0]
	window.return_to_select.connect(func() -> void: return_count[0] += 1)
	window._return_button.pressed.emit()
	_check(return_count[0] == 1, "el botón 'Volver a selección' emite return_to_select una vez")

	# Ayuda: describe girar la cámara con el botón derecho.
	var help := window._help_label.text
	_check(help.contains("botón derecho") and help.contains("girar la cámara"),
		"la ayuda explica girar la cámara con el botón derecho")

	window.free()
	layer.free()


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
