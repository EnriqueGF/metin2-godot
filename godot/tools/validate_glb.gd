extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		fail("uso: godot --headless --path godot --script res://tools/validate_glb.gd -- /ruta/modelo.glb", 64)
		return

	var input_path := ProjectSettings.globalize_path(args[0])
	if not FileAccess.file_exists(input_path):
		fail("GLB inexistente: %s" % input_path, 66)
		return

	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(input_path, state)
	if error != OK:
		fail("GLTFDocument no pudo leer %s (error %d)" % [input_path, error], 65)
		return

	var scene := document.generate_scene(state)
	if scene == null:
		fail("GLTFDocument leyó el fichero pero no generó una escena", 65)
		return

	var stats := {
		"path": input_path,
		"scene_nodes": 0,
		"mesh_instances": 0,
		"surfaces": 0,
		"vertices": 0,
		"indices": 0,
		"triangles": 0,
		"material_surfaces": 0,
	}
	accumulate_scene_stats(scene, stats)
	scene.free()

	if stats["mesh_instances"] == 0 or stats["surfaces"] == 0:
		fail("GLB importado sin mallas o superficies: %s" % JSON.stringify(stats), 65)
		return
	if stats["vertices"] == 0 or stats["triangles"] == 0:
		fail("GLB importado sin geometría triangular: %s" % JSON.stringify(stats), 65)
		return

	print("METIN2_GLB_OK %s" % JSON.stringify(stats))
	quit(0)


func accumulate_scene_stats(root: Node, stats: Dictionary) -> void:
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		stats["scene_nodes"] += 1
		for child: Node in node.get_children():
			pending.push_back(child)

		if not node is MeshInstance3D:
			continue
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue

		stats["mesh_instances"] += 1
		var mesh: Mesh = mesh_instance.mesh
		for surface_index in mesh.get_surface_count():
			stats["surfaces"] += 1
			var arrays: Array = mesh.surface_get_arrays(surface_index)
			if arrays.size() <= Mesh.ARRAY_INDEX:
				continue
			var vertices: Variant = arrays[Mesh.ARRAY_VERTEX]
			var indices: Variant = arrays[Mesh.ARRAY_INDEX]
			var vertex_count: int = vertices.size() if vertices != null else 0
			var index_count: int = indices.size() if indices != null else 0
			stats["vertices"] += vertex_count
			stats["indices"] += index_count
			stats["triangles"] += int(index_count / 3) if index_count > 0 else int(vertex_count / 3)
			if mesh.surface_get_material(surface_index) != null:
				stats["material_surfaces"] += 1


func fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
