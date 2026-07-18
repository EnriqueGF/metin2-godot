extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		fail(
			"uso: godot --headless --path godot --script res://tools/inspect_glb.gd -- modelo.glb",
			64,
		)
		return
	var input_path := ProjectSettings.globalize_path(args[0]).simplify_path()
	if not FileAccess.file_exists(input_path):
		fail("GLB inexistente: %s" % input_path, 66)
		return

	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(input_path, state)
	if error != OK:
		fail("GLTFDocument no pudo leer %s: error %d" % [input_path, error], 65)
		return
	var scene := document.generate_scene(state)
	if scene == null:
		fail("GLB leído sin escena", 65)
		return

	var stats := {
		"indices": 0,
		"material_surfaces": 0,
		"mesh_instances": 0,
		"scene_nodes": 0,
		"surfaces": 0,
		"triangles": 0,
		"vertices": 0,
		"_bounds": AABB(),
		"_has_bounds": false,
	}
	accumulate_scene(scene, Transform3D.IDENTITY, stats)
	scene.free()
	if int(stats["mesh_instances"]) <= 0 or int(stats["triangles"]) <= 0:
		fail("GLB sin geometría triangular", 65)
		return
	if int(stats["material_surfaces"]) != int(stats["surfaces"]):
		fail("GLB contiene superficies sin material", 65)
		return

	var bounds: AABB = stats["_bounds"]
	stats.erase("_bounds")
	stats.erase("_has_bounds")
	stats["aabb"] = {
		"position": [bounds.position.x, bounds.position.y, bounds.position.z],
		"size": [bounds.size.x, bounds.size.y, bounds.size.z],
	}
	print("METIN2_GLB_INSPECT_OK %s" % JSON.stringify(stats))
	quit(0)


func accumulate_scene(
	node: Node,
	parent_transform: Transform3D,
	stats: Dictionary,
) -> void:
	stats["scene_nodes"] += 1
	var accumulated := parent_transform
	if node is Node3D:
		accumulated *= (node as Node3D).transform
	if node is MeshInstance3D:
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh != null:
			stats["mesh_instances"] += 1
			var mesh: Mesh = mesh_instance.mesh
			expand_bounds(mesh.get_aabb(), accumulated, stats)
			for surface_index in mesh.get_surface_count():
				stats["surfaces"] += 1
				if mesh.surface_get_material(surface_index) != null:
					stats["material_surfaces"] += 1
				var arrays: Array = mesh.surface_get_arrays(surface_index)
				if arrays.size() <= Mesh.ARRAY_INDEX:
					continue
				var vertices: Variant = arrays[Mesh.ARRAY_VERTEX]
				var indices: Variant = arrays[Mesh.ARRAY_INDEX]
				var vertex_count: int = vertices.size() if vertices != null else 0
				var index_count: int = indices.size() if indices != null else 0
				stats["vertices"] += vertex_count
				stats["indices"] += index_count
				stats["triangles"] += (
					int(index_count / 3) if index_count > 0 else int(vertex_count / 3)
				)
	for child: Node in node.get_children():
		accumulate_scene(child, accumulated, stats)


func expand_bounds(local_bounds: AABB, transform: Transform3D, stats: Dictionary) -> void:
	for corner_index in 8:
		var point := transform * (
			local_bounds.position
			+ Vector3(
				local_bounds.size.x if corner_index & 1 else 0.0,
				local_bounds.size.y if corner_index & 2 else 0.0,
				local_bounds.size.z if corner_index & 4 else 0.0,
			)
		)
		if not bool(stats["_has_bounds"]):
			stats["_bounds"] = AABB(point, Vector3.ZERO)
			stats["_has_bounds"] = true
		else:
			var bounds: AABB = stats["_bounds"]
			stats["_bounds"] = bounds.expand(point)


func fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
