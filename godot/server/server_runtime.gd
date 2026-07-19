extends Node

const JsonFileCharacterRepository = preload(
	"res://server/persistence/json_file_character_repository.gd"
)
const JsonFileCharacterAggregateRepository = preload(
	"res://server/persistence/json_file_character_aggregate_repository.gd"
)
const JsonFileAccountRepository = preload(
	"res://server/persistence/json_file_account_repository.gd"
)
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const AuthoritativeGameCoordinator = preload(
	"res://server/gameplay/authoritative_game_coordinator.gd"
)
const EnetGameServer = preload("res://server/network/enet_game_server.gd")
const CityContentCatalog = preload("res://server/content/city_content_catalog.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")

const SNAPSHOT_RATE_HZ := 10
const SNAPSHOT_TICK_INTERVAL := AuthoritativeWorld.TICK_RATE_HZ / SNAPSHOT_RATE_HZ
const MAX_CATCH_UP_TICKS := 5
const AUTOSAVE_INTERVAL_SECONDS := 30.0
const DEFAULT_NETWORK_BIND := "127.0.0.1"
const DEFAULT_NETWORK_PORT := 13_000
const DEFAULT_NETWORK_DATA_ROOT := "user://metin2-server"
const SEEDED_ACCOUNTS := [
	{"username": "alpha_test", "password": "alpha-pass-01"},
	{"username": "beta_test", "password": "beta-pass-02"},
]

signal snapshot_ready(snapshot: Dictionary)

# Offline foundation mode dependencies.
var repository: RefCounted
var world: RefCounted

# Explicit --server-network composition dependencies. These remain public so
# startup integration tests can assert that the real adapters were composed.
var account_repository: RefCounted
var aggregate_repository: RefCounted
var coordinator: RefCounted
var city_catalog: RefCounted
var gateway: RefCounted

var collision_registry: RefCounted
var _accumulator_seconds: float = 0.0
var _autosave_accumulator_seconds: float = 0.0
var _running := false
var _stopped := false
var _network_mode := false


func _init() -> void:
	name = "ServerRuntime"
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_physics_process(false)


func start() -> int:
	var arguments := OS.get_cmdline_user_args()
	if arguments.has("--server-network"):
		return _start_network(arguments)
	return _start_offline(arguments)


func stop() -> int:
	if _stopped:
		return OK
	_stopped = true
	_running = false
	set_physics_process(false)
	if _network_mode:
		if gateway == null:
			return OK
		var stop_result: Dictionary = gateway.stop()
		if not stop_result.ok:
			push_error("Network server shutdown failed: %s" % stop_result.code)
			return ERR_CANT_CREATE
		print("METIN2_NETWORK_SERVER_STOP code=OK")
		return OK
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
	if _network_mode:
		# The gateway is the sole owner of coordinator tick, snapshots and autosave.
		gateway.pump(delta)
		return
	_tick_offline_world(delta)


func _exit_tree() -> void:
	stop()


func _start_network(arguments: PackedStringArray) -> int:
	var port_result := _port_argument(arguments, "--server-port=", DEFAULT_NETWORK_PORT)
	if not port_result.ok:
		push_error("Invalid --server-port; expected an integer from 1 to 65535")
		return ERR_INVALID_PARAMETER
	var bind_address := _argument_value(arguments, "--server-bind=")
	if bind_address.is_empty():
		bind_address = DEFAULT_NETWORK_BIND
	var data_root := _argument_value(arguments, "--server-data-root=")
	if data_root.is_empty():
		# In explicit network mode the legacy directory flag is unambiguous and is
		# accepted as a compatibility alias for the aggregate data root.
		data_root = _argument_value(arguments, "--server-data-dir=")
	if data_root.is_empty():
		data_root = DEFAULT_NETWORK_DATA_ROOT
	var content_root := _server_content_root(arguments)

	account_repository = JsonFileAccountRepository.new(data_root.path_join("accounts.json"))
	var account_error: int = account_repository.initialize()
	if account_error != OK:
		push_error("Cannot initialize account persistence at %s: %d" % [data_root, account_error])
		return account_error
	var seed_result: Dictionary = account_repository.seed_test_accounts(SEEDED_ACCOUNTS)
	if not seed_result.ok:
		push_error("Cannot seed Alpha accounts: %s" % seed_result.code)
		return ERR_INVALID_DATA

	aggregate_repository = JsonFileCharacterAggregateRepository.new(
		data_root.path_join("character-aggregates")
	)
	var aggregate_error: int = aggregate_repository.initialize()
	if aggregate_error != OK:
		push_error(
			"Cannot initialize aggregate persistence at %s: %d"
			% [data_root, aggregate_error]
		)
		return aggregate_error

	var content_error := _load_authoritative_content(content_root)
	if content_error != OK:
		return content_error
	coordinator = AuthoritativeGameCoordinator.new(aggregate_repository)
	coordinator.set_position_validator(collision_registry.position_validator())
	# Zona segura (plaza): sin daño donde la celda es ATTR_BANPK.
	coordinator.set_safe_zone_query(collision_registry.safe_zone_query())
	var gameplay_content_result: Dictionary = coordinator.load_city_content(city_catalog)
	if not gameplay_content_result.ok:
		push_error("Cannot compose authoritative gameplay content: %s" % gameplay_content_result.code)
		return ERR_INVALID_DATA

	# New coordinator mode intentionally takes two dependencies. A third
	# character repository belongs only to the legacy compatibility constructor.
	gateway = EnetGameServer.new(coordinator, account_repository)
	var start_error: int = gateway.start(int(port_result.value), bind_address)
	if start_error != OK:
		push_error(
			"Cannot bind Alpha server at %s:%d: %d"
			% [bind_address, int(port_result.value), start_error]
		)
		gateway = null
		return start_error

	_network_mode = true
	_running = true
	_stopped = false
	set_physics_process(true)
	print(
		(
			"METIN2_NETWORK_SERVER_READY bind=%s port=%d data=%s content=%s "
			+ "accounts=alpha_test,beta_test maps=%d mobs=%d npcs=%d"
		)
		% [
			bind_address,
			int(port_result.value),
			ProjectSettings.globalize_path(data_root).simplify_path(),
			content_root,
			int(gameplay_content_result.value.maps),
			int(gameplay_content_result.value.mobs),
			int(gameplay_content_result.value.npcs),
		]
	)
	return OK


func _start_offline(arguments: PackedStringArray) -> int:
	var data_directory := _argument_value(arguments, "--server-data-dir=")
	if data_directory.is_empty():
		data_directory = "user://metin2-server/characters"
	repository = JsonFileCharacterRepository.new(data_directory)
	var repository_error: int = repository.initialize()
	if repository_error != OK:
		push_error("Cannot initialize server persistence at %s: %d" % [data_directory, repository_error])
		return repository_error
	var collision_content_root := _argument_value(arguments, "--collision-content-root=")
	if collision_content_root.is_empty():
		collision_content_root = _default_content_root()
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
	_network_mode = false
	_running = true
	_stopped = false
	_accumulator_seconds = 0.0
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


func _load_authoritative_content(content_root: String) -> int:
	collision_registry = CollisionRegistry.new()
	var collision_error: int = collision_registry.load_all(content_root)
	if collision_error != OK:
		push_error("Cannot load authoritative collision at %s: %d" % [content_root, collision_error])
		return collision_error
	city_catalog = CityContentCatalog.new()
	var catalog_error: int = city_catalog.load_all(content_root)
	if catalog_error != OK:
		push_error("Cannot load city server content at %s: %d" % [content_root, catalog_error])
		return catalog_error
	return OK


func _tick_offline_world(delta: float) -> void:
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
		_accumulator_seconds = fmod(_accumulator_seconds, AuthoritativeWorld.FIXED_DELTA_SECONDS)
		push_warning("Server tick backlog exceeded %d ticks; clamping backlog" % MAX_CATCH_UP_TICKS)
	_autosave_accumulator_seconds += maxf(delta, 0.0)
	if _autosave_accumulator_seconds >= AUTOSAVE_INTERVAL_SECONDS:
		_autosave_accumulator_seconds = fmod(
			_autosave_accumulator_seconds,
			AUTOSAVE_INTERVAL_SECONDS
		)
		var autosave_result: Dictionary = world.save_all()
		if not autosave_result.ok:
			push_error("Server autosave failed: %s" % autosave_result.code)


func _server_content_root(arguments: PackedStringArray) -> String:
	var content_root := _argument_value(arguments, "--content-root=")
	if content_root.is_empty():
		content_root = _argument_value(arguments, "--collision-content-root=")
	return _default_content_root() if content_root.is_empty() else content_root


static func _default_content_root() -> String:
	return ProjectSettings.globalize_path("res://../generated/maps").simplify_path()


static func _argument_value(arguments: PackedStringArray, prefix: String) -> String:
	for argument in arguments:
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""


static func _port_argument(
	arguments: PackedStringArray,
	prefix: String,
	default_value: int,
) -> Dictionary:
	var raw := _argument_value(arguments, prefix)
	if raw.is_empty():
		return {"ok": true, "value": default_value}
	if not raw.is_valid_int():
		return {"ok": false, "value": 0}
	var value := raw.to_int()
	return {"ok": value >= 1 and value <= 65_535, "value": value}
