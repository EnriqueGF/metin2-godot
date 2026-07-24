extends SceneTree

# Verificación headless temporal para GLB skinned de personaje/mob.
# Carga el GLB con GLTFDocument, genera la escena y reporta mallas, huesos
# (nombres incluidos) y animaciones. Emite una línea marcador con JSON.

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		fail("uso: godot --headless --path godot --script res://tools/verify_character_glb.gd -- modelo.glb", 64)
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

	var report := {
		"meshes": [],
		"bone_count": 0,
		"bone_names": [],
		"animations": [],
	}
	walk(scene, report)
	scene.free()

	if int(report["bone_count"]) <= 0:
		fail("GLB sin esqueleto", 65)
		return
	if report["meshes"].is_empty():
		fail("GLB sin mallas", 65)
		return

	print("METIN2_CHAR_VERIFY_OK %s" % JSON.stringify(report))
	quit(0)


func walk(node: Node, report: Dictionary) -> void:
	if node is Skeleton3D:
		var skel := node as Skeleton3D
		# El esqueleto autoritativo es el de más huesos (evita nodos auxiliares).
		if skel.get_bone_count() > int(report["bone_count"]):
			report["bone_count"] = skel.get_bone_count()
			var names: Array = []
			for i in skel.get_bone_count():
				names.append(skel.get_bone_name(i))
			report["bone_names"] = names
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var mesh: Mesh = mi.mesh
			var verts := 0
			for s in mesh.get_surface_count():
				var arrays: Array = mesh.surface_get_arrays(s)
				if arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] != null:
					verts += arrays[Mesh.ARRAY_VERTEX].size()
			report["meshes"].append({
				"name": mi.name,
				"surfaces": mesh.get_surface_count(),
				"vertices": verts,
			})
	if node is AnimationPlayer:
		var ap := node as AnimationPlayer
		for a in ap.get_animation_list():
			report["animations"].append(a)
	for child: Node in node.get_children():
		walk(child, report)


func fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
