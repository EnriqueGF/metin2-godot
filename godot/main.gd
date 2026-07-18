extends Node

const RuntimeRole = preload("res://shared/runtime_role.gd")
const ClientRuntime = preload("res://client/client_runtime.gd")
const ServerRuntime = preload("res://server/server_runtime.gd")

var active_role: String = ""
var active_runtime: Node


func _ready() -> void:
	var user_args := OS.get_cmdline_user_args()
	active_role = RuntimeRole.detect(user_args, DisplayServer.get_name())
	if active_role.is_empty():
		push_error("Invalid runtime role. Use --role=client or --role=server.")
		get_tree().quit(64)
		return

	active_runtime = _create_runtime(active_role)
	add_child(active_runtime)
	var start_error: int = active_runtime.start()
	if start_error != OK:
		push_error("Runtime %s failed to start with error %d." % [active_role, start_error])
		get_tree().quit(66)
		return
	call_deferred("_verify_boot", user_args)


func _create_runtime(role: String) -> Node:
	if role == RuntimeRole.SERVER:
		return ServerRuntime.new()
	return ClientRuntime.new()


func _verify_boot(user_args: PackedStringArray) -> void:
	var expected_role := _argument_value(user_args, "--expect-role=").to_lower()
	if not expected_role.is_empty() and expected_role != active_role:
		push_error("Expected role %s, got %s." % [expected_role, active_role])
		get_tree().quit(65)
		return

	var capture_path := _argument_value(user_args, "--capture=")
	if not capture_path.is_empty():
		var delay_raw := _argument_value(user_args, "--capture-delay=")
		if delay_raw.is_valid_float() and delay_raw.to_float() > 0.0:
			await get_tree().create_timer(delay_raw.to_float()).timeout
		await RenderingServer.frame_post_draw
		var absolute_capture_path := capture_path
		if not capture_path.is_absolute_path():
			absolute_capture_path = capture_path.simplify_path()
		var directory_error := DirAccess.make_dir_recursive_absolute(
			absolute_capture_path.get_base_dir()
		)
		if directory_error != OK:
			push_error("Cannot create capture directory: %s" % absolute_capture_path)
			get_tree().quit(67)
			return
		var viewport_image := get_viewport().get_texture().get_image()
		var capture_error := viewport_image.save_png(absolute_capture_path)
		if capture_error != OK:
			push_error("Cannot save capture %s: %d" % [absolute_capture_path, capture_error])
			get_tree().quit(67)
			return
		print("METIN2_CAPTURE_OK path=%s" % absolute_capture_path)

	if user_args.has("--smoke-test"):
		print("METIN2_SMOKE_OK role=%s runtime=%s" % [active_role, active_runtime.name])
		get_tree().quit(0)


func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""
