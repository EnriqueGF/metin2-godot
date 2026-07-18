extends SceneTree
# Renderiza un WarriorActor a PNG para verificar el modelo (pelo, arma) sin
# necesidad de servidor. Uso:
#   godot --path godot --rendering-driver opengl3 \
#     --script tools/capture_warrior_preview.gd -- --out=/ruta.png [--weapon=10] [--motion=general_wait]

const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")


func _init() -> void:
	var out_path := _arg("--out=", "/tmp/warrior-preview.png")
	var weapon_vnum := int(_arg("--weapon=", "0"))
	var motion := _arg("--motion=", "general_wait")

	var window := get_root()
	window.size = Vector2i(512, 720)

	var world := Node3D.new()
	window.add_child(world)

	var env := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.10, 0.10, 0.13)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.74, 0.76, 0.84)
	environment.ambient_light_energy = 0.9
	env.environment = environment
	world.add_child(env)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42.0, -26.0, 0.0)
	light.light_energy = 1.35
	world.add_child(light)

	var actor = WarriorActor.new()
	world.add_child(actor)

	var camera := Camera3D.new()
	camera.fov = 36.0
	world.add_child(camera)
	camera.current = true
	await process_frame
	camera.look_at_from_position(
		Vector3(0.0, 1.16, 3.1), Vector3(0.0, 0.98, 0.0), Vector3.UP
	)
	await process_frame
	if actor.has_method("play_motion"):
		actor.call("play_motion", motion)
	if weapon_vnum != 0 and actor.has_method("set_weapon"):
		actor.call("set_weapon", weapon_vnum)
	for _i in range(8):
		await process_frame

	var image := window.get_texture().get_image()
	var err := image.save_png(out_path)
	print("WARRIOR_PREVIEW out=%s weapon=%d motion=%s err=%d meshes_ok=%s" % [
		out_path, weapon_vnum, motion, err, str(bool(actor.status.get("ok", false)))])
	quit(0)


func _arg(prefix: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback
