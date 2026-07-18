extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		fail("uso: godot --headless --path godot --script res://tools/repack_glb.gd -- entrada.glb salida.glb", 64)
		return

	var input_path := ProjectSettings.globalize_path(args[0])
	var output_path := ProjectSettings.globalize_path(args[1])
	if not FileAccess.file_exists(input_path):
		fail("GLB de entrada inexistente: %s" % input_path, 66)
		return

	var import_document := GLTFDocument.new()
	var import_state := GLTFState.new()
	var error := import_document.append_from_file(input_path, import_state)
	if error != OK:
		fail("no se pudo importar %s (error %d)" % [input_path, error], 65)
		return

	var scene := import_document.generate_scene(import_state)
	if scene == null:
		fail("la entrada no generó una escena", 65)
		return

	var export_document := GLTFDocument.new()
	var export_state := GLTFState.new()
	error = export_document.append_from_scene(scene, export_state)
	if error == OK:
		error = export_document.write_to_filesystem(export_state, output_path)
	scene.free()
	if error != OK:
		fail("no se pudo escribir %s (error %d)" % [output_path, error], 73)
		return

	print("METIN2_GLB_REPACK_OK input=%s output=%s" % [input_path, output_path])
	quit(0)


func fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
