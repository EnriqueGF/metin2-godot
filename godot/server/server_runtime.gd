extends Node

const JsonFileCharacterRepository = preload("res://server/persistence/json_file_character_repository.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")

const SNAPSHOT_RATE_HZ := 10
const SNAPSHOT_TICK_INTERVAL := AuthoritativeWorld.TICK_RATE_HZ / SNAPSHOT_RATE_HZ
const MAX_CATCH_UP_TICKS := 5
const AUTOSAVE_INTERVAL_SECONDS := 30.0

signal snapshot_ready(snapshot: Dictionary)

var repository: RefCounted
var world: RefCounted
var collision_registry: RefCounted
var _accumulator_seconds: float = 0.0
var _autosave_accumulator_seconds: float = 0.0
var _running := false
var _stopped := false


func _init() -> void:
	name = "ServerRuntime"
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_physics_process(false)


func start() -> int:
	var data_directory := _argument_value(OS.get_cmdline_user_args(), "--server-data-dir=")
	if data_directory.is_empty():
		data_directory = "user://metin2-server/characters"
	repository = JsonFileCharacterRepository.new(data_directory)
	var repository_error: int = repository.initialize()
	if repository_error != OK:
		push_error("Cannot initialize server persistence at %s: %d" % [data_directory, repository_error])
		return repository_error
	var collision_content_root := _argument_value(
		OS.get_cmdline_user_args(),
		"--collision-content-root="
	)
	if collision_content_root.is_empty():
		collision_content_root = ProjectSettings.globalize_path(
			"res://../generated/maps"
		).simplify_path()
	collision_registry = CollisionRegistry.new()
	var collision_error: int = collision_registry.load_all(collision_content_root)
	if collision_error != OK:
		push_error(
			"Cannot initialize authoritative collision at %s: %d"
			% [collision_content_root, collision_error]
		)
		return collision_error
	world = AuthoritativeWorld.new(repository)
	world.set_position_validator(collision_registry.position_validator())
	_running = true
	_stopped = false
	_autosave_accumulator_seconds = 0.0
	set_physics_process(true)
	print(
		(
			"METIN2_RUNTIME role=server headless=%s tick_hz=%d snapshot_hz=%d "
			+ "persistence=%s collision=%s"
		)
		% [
			DisplayServer.get_name() == "headless",
			AuthoritativeWorld.TICK_RATE_HZ,
			SNAPSHOT_RATE_HZ,
			ProjectSettings.globalize_path(data_directory),
			collision_content_root,
		]
	)
	return OK


func stop() -> int:
	if _stopped:
		return OK
	_stopped = true
	_running = false
	set_physics_process(false)
	if world == null:
		return OK
	var save_result: Dictionary = world.save_all()
	if not save_result.ok:
		push_error("Server shutdown persistence failed: %s" % save_result.code)
		return ERR_CANT_CREATE
	return OK


func _physics_process(delta: float) -> void:
	if not _running:
		return
	_accumulator_seconds += delta
	var completed_ticks := 0
	while (
		_accumulator_seconds + 0.000_000_1 >= AuthoritativeWorld.FIXED_DELTA_SECONDS
		and completed_ticks < MAX_CATCH_UP_TICKS
	):
		_accumulator_seconds -= AuthoritativeWorld.FIXED_DELTA_SECONDS
		world.tick_once()
		completed_ticks += 1
		if world.tick % SNAPSHOT_TICK_INTERVAL == 0:
			var snapshot_result: Dictionary = world.build_snapshot()
			if snapshot_result.ok:
				snapshot_ready.emit(snapshot_result.value)
			else:
				push_error("Snapshot invariant failed at tick %d" % world.tick)
	if completed_ticks == MAX_CATCH_UP_TICKS and _accumulator_seconds >= AuthoritativeWorld.FIXED_DELTA_SECONDS:
		# Bound the catch-up queue so an overloaded process cannot spiral forever.
		# The dropped wall-clock duration is observable and will become a metric in
		# the network milestone.
		push_warning("Server tick backlog exceeded %d ticks; clamping backlog" % MAX_CATCH_UP_TICKS)
		_accumulator_seconds = fmod(_accumulator_seconds, AuthoritativeWorld.FIXED_DELTA_SECONDS)
	_autosave_accumulator_seconds += maxf(delta, 0.0)
	if _autosave_accumulator_seconds >= AUTOSAVE_INTERVAL_SECONDS:
		_autosave_accumulator_seconds = fmod(
			_autosave_accumulator_seconds,
			AUTOSAVE_INTERVAL_SECONDS
		)
		var autosave_result: Dictionary = world.save_all()
		if not autosave_result.ok:
			push_error("Server autosave failed: %s" % autosave_result.code)


func _exit_tree() -> void:
	stop()


static func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""
