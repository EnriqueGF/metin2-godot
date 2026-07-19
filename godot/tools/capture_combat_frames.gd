extends SceneTree
# Renderiza a PNG la postura de espada y cada golpe del combo (mid-swing) del
# WarriorActor, más un frame con la estela del arma activa. Evidencia visual de que
# el combate usa los espadazos reales (no el puño). Uso:
#   godot --path godot --rendering-driver opengl3 \
#     --script tools/capture_combat_frames.gd -- --dir=/ruta/salida [--character=warrior]

const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")


func _init() -> void:
	var out_dir := _arg("--dir=", "/tmp/combat-frames")
	var character := _arg("--character=", "warrior")
	DirAccess.make_dir_recursive_absolute(out_dir)

	var window := get_root()
	window.size = Vector2i(512, 720)

	var world := Node3D.new()
	window.add_child(world)

	var env := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.08, 0.09, 0.12)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.74, 0.76, 0.84)
	environment.ambient_light_energy = 0.95
	env.environment = environment
	world.add_child(env)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42.0, -26.0, 0.0)
	light.light_energy = 1.4
	world.add_child(light)

	var actor = WarriorActor.new()
	actor.set("character_id", WarriorActor.class_model_for(character))
	world.add_child(actor)

	var camera := Camera3D.new()
	camera.fov = 40.0
	world.add_child(camera)
	camera.current = true
	await process_frame
	camera.look_at_from_position(
		Vector3(1.7, 1.25, 2.7), Vector3(0.0, 1.0, 0.0), Vector3.UP
	)
	await process_frame
	# Espada equipada: postura y combo de espada.
	actor.call("set_weapon", GameplayCatalog.ITEM_SWORD_PLUS_0)
	for _i in range(6):
		await process_frame

	var results: Array[String] = []
	# 1) Postura de espada (sword_wait).
	results.append(await _capture_motion(actor, window, "sword_wait", 0.4, "%s/00_sword_stance.png" % out_dir))
	# 2) Cada golpe del combo a mitad del swing.
	var combos := ["sword_combo_1", "sword_combo_2", "sword_combo_3", "sword_combo_4"]
	var idx := 1
	for motion in combos:
		results.append(await _capture_motion(actor, window, motion, 0.45, "%s/%02d_%s.png" % [out_dir, idx, motion]))
		idx += 1
	# 3) Estela del arma (CWeaponTrace): se lanza un golpe REAL (play_attack) y se dejan
	# correr frames para que _process muestree la hoja y dibuje el ribbon fundente.
	results.append(await _capture_trace(actor, window, "%s/05_weapon_trace.png" % out_dir))
	# 4) Puño (sin arma) para contraste.
	actor.call("set_weapon", 0)
	for _i in range(4):
		await process_frame
	results.append(await _capture_motion(actor, window, "general_attack", 0.45, "%s/06_fist_for_contrast.png" % out_dir))

	for r in results:
		print(r)
	print("COMBAT_FRAMES_DONE dir=%s meshes_ok=%s" % [out_dir, str(bool(actor.status.get("ok", false)))])
	quit(0)


# Reproduce una motion, la sitúa en la fracción `pos` de su duración y captura.
func _capture_motion(actor, window, motion: String, pos: float, out_path: String) -> String:
	var player: AnimationPlayer = actor._player
	if player == null or not player.has_animation(motion):
		return "MISS motion=%s (no está en el GLB)" % motion
	player.play(motion)
	var length := player.get_animation(motion).length
	player.seek(length * pos, true)
	# Fuerza la aplicación de la pose al esqueleto y deja asentar el render.
	for _i in range(3):
		await process_frame
	var image: Image = window.get_texture().get_image()
	var err: int = image.save_png(out_path)
	return "FRAME motion=%-16s len=%.3f out=%s err=%d" % [motion, length, out_path, err]


# Lanza un golpe real y captura a mitad del swing, con la estela del arma acumulada.
func _capture_trace(actor, window, out_path: String) -> String:
	actor.call("set_weapon", GameplayCatalog.ITEM_SWORD_PLUS_0)
	for _i in range(4):
		await process_frame
	if not bool(actor.call("play_attack", true)):
		return "MISS trace (play_attack devolvió false)"
	# Deja correr el swing para que _update_weapon_trace muestree la hoja frame a frame.
	var samples := 0
	for _i in range(12):
		await process_frame
		samples = int(actor._trace_samples.size())
	var image: Image = window.get_texture().get_image()
	var err: int = image.save_png(out_path)
	return "TRACE samples=%d out=%s err=%d" % [samples, out_path, err]


func _arg(prefix: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback
