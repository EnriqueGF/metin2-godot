extends SceneTree

const ServerRuntime = preload("res://server/server_runtime.gd")
const ClientRuntime = preload("res://client/client_runtime.gd")

const CONNECTION_TIMEOUT_SECONDS := 3.0
const DISCONNECTION_TIMEOUT_SECONDS := 1.0
const POLL_INTERVAL_SECONDS := 0.01

var assertions := 0
var failures := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_argument_parsing()
	_test_single_tick_and_pump_owners()

	var server := ServerRuntime.new()
	root.add_child(server)
	_assert(server.start() == OK, "network server composition starts")
	if failures > 0:
		_finish(server, null)
		return
	_assert(server.gateway != null and server.gateway.running, "ENet gateway is running")
	_assert(server.coordinator != null, "aggregate coordinator is composed")
	_assert(server.collision_registry.loaded_map_count() == 6, "six collision maps loaded")
	_assert(server.city_catalog.loaded_map_count() == 6, "six server content maps loaded")
	var alpha_auth: Dictionary = server.account_repository.authenticate(
		"alpha_test", "alpha-pass-01"
	)
	var beta_auth: Dictionary = server.account_repository.authenticate(
		"beta_test", "beta-pass-02"
	)
	_assert(alpha_auth.ok and beta_auth.ok, "both deterministic Alpha accounts authenticate")

	var client := ClientRuntime.new()
	root.add_child(client)
	_assert(client.start() == OK, "online client composition starts")
	if failures == 0:
		await _wait_until(
			Callable(self, "_connection_established").bind(server, client),
			CONNECTION_TIMEOUT_SECONDS,
		)
		_assert(client.online_game_client.connected, "real ENet client reaches server")
		_assert(
			server.gateway.session_service.connected_peer_count() == 1,
			"gateway owns one connected peer",
		)
		_assert(
			client.online_root != null and client.online_root.transport == client.online_transport,
			"OnlineClientRoot owns the configured adapter",
		)
		var tick_before: int = int(server.coordinator.tick)
		await create_timer(0.12).timeout
		_assert(int(server.coordinator.tick) > tick_before, "gateway advances coordinator tick")

	_assert(client.stop() == OK, "online client closes safely")
	await _wait_until(Callable(self, "_server_has_no_peers").bind(server), DISCONNECTION_TIMEOUT_SECONDS)
	_assert(
		server.gateway.session_service.connected_peer_count() == 0,
		"closed client is detached from gateway",
	)
	_finish(server, client)


func _test_argument_parsing() -> void:
	var empty := PackedStringArray()
	var good := PackedStringArray(["--server-port=13001"])
	var zero := PackedStringArray(["--server-port=0"])
	var text_port := PackedStringArray(["--server-port=abc"])
	_assert(
		ServerRuntime._port_argument(empty, "--server-port=", 13_000).value == 13_000,
		"server port defaults to 13000",
	)
	_assert(
		ClientRuntime._port_argument(empty, "--server-port=", 13_000).value == 13_000,
		"client port defaults to 13000",
	)
	_assert(ServerRuntime._port_argument(good, "--server-port=", 1).ok, "valid port accepted")
	_assert(not ServerRuntime._port_argument(zero, "--server-port=", 1).ok, "zero port rejected")
	_assert(not ClientRuntime._port_argument(text_port, "--server-port=", 1).ok, "text port rejected")
	_assert(ServerRuntime.DEFAULT_NETWORK_BIND == "127.0.0.1", "server defaults to loopback")
	_assert(ClientRuntime.DEFAULT_SERVER_HOST == "127.0.0.1", "client defaults to loopback")


func _test_single_tick_and_pump_owners() -> void:
	var server_source := _read_source("res://server/server_runtime.gd")
	var client_source := _read_source("res://client/client_runtime.gd")
	var online_root_source := _read_source("res://client/online/online_client_root.gd")
	_assert(server_source.count("gateway.pump(delta)") == 1, "runtime pumps gateway once")
	_assert(server_source.count("coordinator.tick_once") == 0, "runtime never ticks coordinator")
	_assert(server_source.count("coordinator.save_all") == 0, "runtime never autosaves coordinator")
	_assert(
		client_source.count("transport.call(\"pump\")") == 0,
		"client runtime does not double-pump adapter",
	)
	_assert(
		online_root_source.count("transport.call(\"pump\")") == 1,
		"OnlineClientRoot pumps adapter exactly once per process callback",
	)


func _connection_established(server: Node, client: Node) -> bool:
	return (
		client.online_game_client != null
		and client.online_game_client.connected
		and server.gateway != null
		and server.gateway.session_service.connected_peer_count() == 1
	)


func _server_has_no_peers(server: Node) -> bool:
	return (
		server.gateway != null
		and server.gateway.session_service.connected_peer_count() == 0
	)


func _wait_until(predicate: Callable, timeout_seconds: float) -> void:
	var elapsed := 0.0
	while elapsed < timeout_seconds and not bool(predicate.call()):
		await create_timer(POLL_INTERVAL_SECONDS).timeout
		elapsed += POLL_INTERVAL_SECONDS


func _finish(server: Node, client: Node) -> void:
	if client != null:
		client.stop()
	if server != null:
		_assert(server.stop() == OK, "network server closes safely")
	print("RUNTIME_COMPOSITION assertions=%d failures=%d" % [assertions, failures])
	quit(0 if failures == 0 else 1)


func _read_source(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_assert(false, "source is readable: %s" % path)
		return ""
	return file.get_as_text()


func _assert(condition: bool, message: String) -> void:
	assertions += 1
	if condition:
		return
	failures += 1
	push_error("RUNTIME_COMPOSITION_ASSERTION_FAILED: %s" % message)
