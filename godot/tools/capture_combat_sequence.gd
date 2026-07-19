extends SceneTree
# Renderiza el combo de espada EN MOVIMIENTO: simula mantener la tecla de ataque
# (play_attack cada frame, que solo encadena en su ventana de combo) y captura una
# secuencia de frames. Sirve para montar un GIF animado del combo encadenándose con
# su estela. Uso:
#   godot --path godot --rendering-driver opengl3 \
#     --script tools/capture_combat_sequence.gd -- --dir=/salida [--frames=18] [--stride=3]

const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")


func _init() -> void:
	var out_dir := _arg("--dir=", "/tmp/combat-seq")
	var want := int(_arg("--frames=", "18"))
	var stride := int(_arg("--stride=", "3"))
	DirAccess.make_dir_recursive_absolute(out_dir)

	var window := get_root()
	window.size = Vector2i(420, 560)

	var world := Node3D.new()
	window.add_child(world)

	var env := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.09, 0.10, 0.13)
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
	world.add_child(actor)

	var camera := Camera3D.new()
	camera.fov = 42.0
	world.add_child(camera)
	camera.current = true
	await process_frame
	camera.look_at_from_position(
		Vector3(1.85, 1.2, 2.6), Vector3(0.0, 1.0, 0.0), Vector3.UP
	)
	await process_frame
	actor.call("set_weapon", GameplayCatalog.ITEM_SWORD_PLUS_0)
	for _i in range(6):
		await process_frame

	var captured := 0
	var frame := 0
	var swings := 0
	# Simula MANTENER la tecla: play_attack cada frame; solo relanza dentro de la
	# ventana de combo (el resto de llamadas se ignoran, como el gateo real).
	while captured < want and frame < want * stride + 40:
		if bool(actor.call("play_attack", true)):
			swings += 1
		await process_frame
		frame += 1
		if frame % stride == 0:
			var image: Image = window.get_texture().get_image()
			var err := image.save_png("%s/seq_%03d.png" % [out_dir, captured])
			if err == OK:
				captured += 1

	print("COMBAT_SEQ_DONE dir=%s captured=%d swings=%d meshes_ok=%s" % [
		out_dir, captured, swings, str(bool(actor.status.get("ok", false)))])
	quit(0)


func _arg(prefix: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback
