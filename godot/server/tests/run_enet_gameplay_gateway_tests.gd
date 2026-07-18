extends SceneTree

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const JsonFileAccountRepository = preload(
	"res://server/persistence/json_file_account_repository.gd"
)
const JsonFileCharacterAggregateRepository = preload(
	"res://server/persistence/json_file_character_aggregate_repository.gd"
)
const AuthoritativeGameCoordinator = preload(
	"res://server/gameplay/authoritative_game_coordinator.gd"
)
const EnetGameServer = preload("res://server/network/enet_game_server.gd")
const EnetGameClient = preload("res://client/network/enet_game_client.gd")

const NETWORK_TIMEOUT_FRAMES := 900
const PUMP_DELTA := 0.05


class ToggleSaveRepository:
	extends RefCounted

	var delegate
	var fail_saves := false
	var save_attempts := 0

	func _init(delegate_value) -> void:
		delegate = delegate_value

	func load_character(character_id: int, current_tick: int = -1) -> Dictionary:
		return delegate.load_character(character_id, current_tick)

	func save_character(movement, gameplay, saved_tick: int) -> Dictionary:
		save_attempts += 1
		if fail_saves:
			return {"ok": false, "code": "INJECTED_SAVE_FAILURE"}
		return delegate.save_character(movement, gameplay, saved_tick)

	func delete_character(character_id: int) -> Dictionary:
		return delegate.delete_character(character_id)


var _checks := 0
var _failures: Array[String] = []
var _test_root := ""
var _server
var _clients: Array = []


func _init() -> void:
	_test_root = "/tmp/metin2-godot-enet-gameplay-%d" % OS.get_process_id()
	call_deferred("_run")


func _run() -> void:
	_cleanup_directory(_test_root)
	_check_equal(DirAccess.make_dir_recursive_absolute(_test_root), OK, "create gateway test root")
	_test_protocol_routing_and_bounds()
	await _test_coordinator_gateway_over_real_enet()
	for client in _clients:
		client.close()
	if _server != null and _server.running:
		_server.stop()
	_cleanup_directory(_test_root)
	if _failures.is_empty():
		print("METIN2_ENET_GAMEPLAY_GATEWAY_TESTS_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("ENET_GAMEPLAY_GATEWAY_TEST_FAILURE: %s" % failure)
	print(
		"METIN2_ENET_GAMEPLAY_GATEWAY_TESTS_FAILED checks=%d failures=%d"
		% [_checks, _failures.size()]
	)
	quit(1)


func _test_protocol_routing_and_bounds() -> void:
	var attack := GameplayProtocolV1.make_command(
		GameplayProtocolV1.ATTACK,
		7,
		9,
		{"request_id": 777},
	)
	_check_equal(attack.request_id, 9, "additional gameplay fields cannot overwrite request_id")
	var explicit := GameplayProtocolV1.make_command(
		GameplayProtocolV1.ATTACK, 7, 9, {}, 42
	)
	_check_equal(explicit.request_id, 42, "explicit correlation parameter is preserved")
	var encoding := SessionProtocolV1.encode_client_packet(explicit)
	_check(encoding.ok, "strict SessionProtocol routes a gameplay command")
	_check(
		SessionProtocolV1.decode_client_packet(encoding.value).ok,
		"gameplay JSON survives the shared byte boundary",
	)
	var oversized: PackedByteArray = encoding.value.duplicate()
	oversized.resize(GameplayProtocolV1.MAX_PACKET_BYTES + 1)
	for index in range(encoding.value.size(), oversized.size()):
		oversized[index] = 32
	_check_equal(
		SessionProtocolV1.decode_client_packet(oversized).code,
		SessionProtocolV1.CODE_PACKET_TOO_LARGE,
		"gameplay raw bytes keep their 1024-byte ceiling",
	)
	var response := GameplayProtocolV1.make_command_response(
		42, GameplayProtocolV1.ATTACK, 7, 9, 3, true, "OK"
	)
	_check(SessionProtocolV1.validate_server_packet(response).ok, "bounded gameplay ACK validates")
	response.private_state = {"gold": 999}
	_check_equal(
		SessionProtocolV1.validate_server_packet(response).code,
		GameplayProtocolV1.CODE_INVALID_FIELDS,
		"gameplay ACK cannot leak an extra private-state field",
	)
	var unicode_chat := "á".repeat(SessionProtocolV1.MAX_CHAT_CHARACTERS)
	_check(
		SessionProtocolV1.validate_client_packet(
			SessionProtocolV1.make_chat_send(1, "s-valid", unicode_chat)
		).ok,
		"chat accepts 240 bounded Unicode characters",
	)
	_check_equal(
		SessionProtocolV1.validate_client_packet(
			SessionProtocolV1.make_chat_send(1, "s-valid", unicode_chat + "a")
		).code,
		SessionProtocolV1.CODE_INVALID_FIELDS,
		"chat rejects character 241",
	)


func _test_coordinator_gateway_over_real_enet() -> void:
	var account_path := _test_root.path_join("accounts.json")
	var aggregate_path := _test_root.path_join("aggregates")
	var accounts := JsonFileAccountRepository.new(account_path)
	_check_equal(accounts.initialize(), OK, "coordinator account repository initializes")
	_check(accounts.seed_test_accounts([
		{"username": "alpha_gate", "password": "alpha-gate-pass"},
		{"username": "beta_gate", "password": "beta-gate-pass"},
		{"username": "gamma_gate", "password": "gamma-gate-pass"},
	]).ok, "gateway accounts seed explicitly")
	var aggregate_delegate := JsonFileCharacterAggregateRepository.new(aggregate_path)
	_check_equal(aggregate_delegate.initialize(), OK, "aggregate repository initializes")
	var aggregate_repository := ToggleSaveRepository.new(aggregate_delegate)
	var coordinator := AuthoritativeGameCoordinator.new(aggregate_repository)
	_server = EnetGameServer.new(coordinator, accounts)
	var port := 32_000 + (OS.get_process_id() % 20_000)
	_check_equal(_server.start(port, "127.0.0.1"), OK, "two-argument coordinator gateway binds")

	var alpha := EnetGameClient.new()
	var beta := EnetGameClient.new()
	var gamma := EnetGameClient.new()
	_clients = [alpha, beta, gamma]
	for fixture in [
		{"client": alpha, "label": "alpha"},
		{"client": beta, "label": "beta"},
		{"client": gamma, "label": "gamma"},
	]:
		_check_equal(
			fixture.client.connect_to_server("127.0.0.1", port),
			OK,
			"%s ENet peer starts" % fixture.label,
		)
	_check(await _wait_for_clients_connected(_clients), "three real peers connect")

	var alpha_login := await _login(alpha, "alpha_gate", "alpha-gate-pass")
	var beta_login := await _login(beta, "beta_gate", "beta-gate-pass")
	var gamma_login := await _login(gamma, "gamma_gate", "gamma-gate-pass")
	_check(alpha_login.get("ok", false), "alpha authenticates")
	_check(beta_login.get("ok", false), "beta authenticates")
	_check(gamma_login.get("ok", false), "gamma authenticates")

	var alpha_create_send: Dictionary = alpha.send_character_create("AlphaGate", "warrior", 1)
	_check(alpha_create_send.ok, "alpha create sends")
	var alpha_created := await _wait_for_packet(alpha, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check(alpha_created.get("ok", false), "alpha aggregate is created")
	var replay_packet := SessionProtocolV1.make_character_create_request(
		alpha_create_send.request_id,
		alpha.session_id,
		"AlphaGate",
		"warrior",
		1,
	)
	var replay_encoding := SessionProtocolV1.encode_client_packet(replay_packet)
	_check(replay_encoding.ok, "identical create replay encodes")
	_check_equal(alpha.send_raw(replay_encoding.value), OK, "identical create replay sends")
	var replay_response := await _wait_for_packet(alpha, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check_equal(replay_response, alpha_created, "identical request_id and payload replay cached response")
	var conflict_packet := SessionProtocolV1.make_character_create_request(
		alpha_create_send.request_id,
		alpha.session_id,
		"AlphaOther",
		"warrior",
		1,
	)
	var conflict_encoding := SessionProtocolV1.encode_client_packet(conflict_packet)
	_check(conflict_encoding.ok, "conflicting replay fixture encodes")
	_check_equal(alpha.send_raw(conflict_encoding.value), OK, "conflicting replay sends")
	var conflict := await _wait_for_packet(alpha, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check_equal(conflict.get("code", ""), "REQUEST_ID_CONFLICT", "request_id payload conflict is explicit")

	var beta_created := await _create(beta, "BetaGate", 1)
	var gamma_created := await _create(gamma, "GammaGate", 2)
	var alpha_id := int(alpha_created.character.character_id)
	var beta_id := int(beta_created.get("character", {}).get("character_id", 0))
	var gamma_id := int(gamma_created.get("character", {}).get("character_id", 0))
	_check(alpha_id > 0 and beta_id > 0 and gamma_id > 0, "three distinct aggregate IDs exist")
	_check(alpha_id != beta_id and alpha_id != gamma_id and beta_id != gamma_id, "aggregate IDs are unique")

	var alpha_selected := await _select(alpha, alpha_id)
	var beta_selected := await _select(beta, beta_id)
	var gamma_selected := await _select(gamma, gamma_id)
	_check(alpha_selected.get("ok", false), "alpha selects through coordinator")
	_check(beta_selected.get("ok", false), "beta selects through coordinator")
	_check(gamma_selected.get("ok", false), "gamma selects through coordinator")
	_check_equal(alpha_selected.next_gameplay_sequence, 1, "selection seeds gameplay sequence")
	_check_equal(alpha_selected.gameplay_state.character_id, alpha_id, "selection carries only alpha private state")
	_check_equal(gamma_selected.map_id, 21, "different-empire peer starts on another map")

	var alpha_movement := await _wait_for_world_snapshot(alpha, 2)
	var gamma_movement := await _wait_for_world_snapshot(gamma, 1)
	_check(_snapshot_has_character(alpha_movement, alpha_id), "same-map snapshot contains local alpha")
	_check(_snapshot_has_character(alpha_movement, beta_id), "same-map snapshot contains beta")
	_check(not _snapshot_has_character(alpha_movement, gamma_id), "movement snapshot excludes other map")
	_check(_snapshot_has_character(gamma_movement, gamma_id), "different-map snapshot contains gamma")
	_check(not _snapshot_has_character(gamma_movement, alpha_id), "different-map snapshot excludes alpha")
	var alpha_gameplay := await _wait_for_packet(alpha, GameplayProtocolV1.GAMEPLAY_SNAPSHOT)
	var beta_gameplay := await _wait_for_packet(beta, GameplayProtocolV1.GAMEPLAY_SNAPSHOT)
	_check(not alpha_gameplay.is_empty(), "alpha receives bounded gameplay snapshot")
	_check_equal(alpha_gameplay.get("character_id", 0), alpha_id, "alpha snapshot owns alpha local state")
	_check_equal(beta_gameplay.get("character_id", 0), beta_id, "beta snapshot owns beta local state")
	_check(not beta_gameplay.has("players"), "gameplay view never embeds other players' private state")

	var chat_send: Dictionary = alpha.send_chat("hola mapa uno")
	_check(chat_send.ok, "chat request sends reliably")
	var alpha_chat := await _wait_for_packet(alpha, SessionProtocolV1.CHAT_EVENT)
	var beta_chat := await _wait_for_packet(beta, SessionProtocolV1.CHAT_EVENT)
	_check_equal(alpha_chat.get("request_id", 0), chat_send.request_id, "sender chat event correlates request")
	_check_equal(beta_chat.get("sender_character_id", 0), alpha_id, "same-map peer receives sender identity")
	await _pump_frames(8)
	_check(gamma.take_packet(SessionProtocolV1.CHAT_EVENT).is_empty(), "chat never crosses maps")

	var hostile_fixtures := [
		{"type": GameplayProtocolV1.ATTACK, "fields": {}},
		{"type": GameplayProtocolV1.PICKUP_DROP, "fields": {"drop_entity_id": 1}},
		{"type": GameplayProtocolV1.SHOP_BUY, "fields": {"npc_entity_id": 1, "item_vnum": 27001, "count": 1}},
		{"type": GameplayProtocolV1.TRAVEL, "fields": {"destination_map_id": 3}},
	]
	for index in range(hostile_fixtures.size()):
		var fixture: Dictionary = hostile_fixtures[index]
		var hostile := GameplayProtocolV1.make_command(
			fixture.type, alpha_id, 1, fixture.fields, 1000 + index
		)
		var hostile_encoding := SessionProtocolV1.encode_client_packet(hostile)
		_check(hostile_encoding.ok, "cross-owner %s fixture is strictly valid" % fixture.type)
		_check_equal(beta.send_raw(hostile_encoding.value), OK, "cross-owner %s reaches gateway" % fixture.type)
		var denied := await _wait_for_packet(beta, GameplayProtocolV1.GAMEPLAY_COMMAND_RESPONSE)
		_check_equal(denied.get("request_id", 0), 1000 + index, "denial preserves request correlation")
		_check_equal(denied.get("code", ""), "CHARACTER_PEER_MISMATCH", "cross-owner %s is denied" % fixture.type)
	_check_equal(
		coordinator.gameplay_world.players[alpha_id].last_gameplay_sequence,
		0,
		"cross-owner attack/pickup/buy/travel never mutate alpha",
	)

	var travel_command := GameplayProtocolV1.make_command(
		GameplayProtocolV1.TRAVEL, alpha_id, 1, {"destination_map_id": 3}
	)
	var travel_send: Dictionary = alpha.send_gameplay(travel_command)
	_check(travel_send.ok, "owner sends discrete travel")
	var travel_response := await _wait_for_packet(alpha, GameplayProtocolV1.GAMEPLAY_COMMAND_RESPONSE)
	_check(travel_response.get("ok", false), "authoritative travel succeeds")
	_check_equal(travel_response.get("request_id", 0), travel_send.request_id, "gameplay ACK correlates request_id")
	_check_equal(travel_response.get("sequence", 0), 1, "gameplay ACK carries consumed sequence")
	_check(travel_response.get("tick", -1) >= 0, "gameplay ACK carries authoritative tick")
	var travelled_snapshot := await _wait_for_gameplay_map(alpha, 3)
	_check_equal(travelled_snapshot.get("local_state", {}).get("next_gameplay_sequence", 0), 2, "snapshot advances gameplay producer")
	var alpha_alone := await _wait_for_world_snapshot(alpha, 1)
	var beta_alone := await _wait_for_world_snapshot(beta, 1)
	_check(not _snapshot_has_character(alpha_alone, beta_id), "travel removes beta from alpha movement visibility")
	_check(not _snapshot_has_character(beta_alone, alpha_id), "travel removes alpha from beta movement visibility")
	var travel_chat_send: Dictionary = alpha.send_chat("solo ciudad dos")
	var travel_chat := await _wait_for_packet(alpha, SessionProtocolV1.CHAT_EVENT)
	_check_equal(travel_chat.get("request_id", 0), travel_chat_send.request_id, "post-travel sender gets own chat")
	await _pump_frames(8)
	_check(beta.take_packet(SessionProtocolV1.CHAT_EVENT).is_empty(), "post-travel chat is isolated from old map")

	_test_snapshot_ordering_and_reliable_capacity(
		coordinator, alpha_id, travelled_snapshot
	)

	alpha.drain_packets()
	var replacement := EnetGameClient.new()
	_clients.append(replacement)
	_check_equal(replacement.connect_to_server("127.0.0.1", port), OK, "replacement peer starts")
	_check(await _wait_for_clients_connected([replacement]), "replacement peer connects")
	_check((await _login(replacement, "alpha_gate", "alpha-gate-pass")).get("ok", false), "replacement authenticates")
	var rebound := await _select(replacement, alpha_id)
	_check(rebound.get("ok", false), "replacement rebinds live character")
	_check_equal(rebound.get("next_gameplay_sequence", 0), 2, "rebind restores next gameplay sequence")
	_check_equal(coordinator.player_count(), 3, "rebind creates no live clone")
	alpha.drain_packets()
	var stale_chat_send: Dictionary = alpha.send_chat("peer antiguo")
	_check(stale_chat_send.ok, "old peer can still submit bytes locally")
	var stale_chat_error := await _wait_for_packet(alpha, SessionProtocolV1.COMMAND_ERROR)
	_check_equal(stale_chat_error.get("request_id", 0), stale_chat_send.request_id, "revoked chat error correlates")
	_check_equal(stale_chat_error.get("code", ""), "CHARACTER_NOT_SELECTED", "revoked peer chat is denied")
	var stale_travel := GameplayProtocolV1.make_command(
		GameplayProtocolV1.TRAVEL, alpha_id, 2, {"destination_map_id": 1}
	)
	var stale_gameplay_send: Dictionary = alpha.send_gameplay(stale_travel)
	_check(stale_gameplay_send.ok, "old peer sends a syntactically valid mutation")
	var stale_gameplay_error := await _wait_for_packet(alpha, GameplayProtocolV1.GAMEPLAY_COMMAND_RESPONSE)
	_check_equal(stale_gameplay_error.get("code", ""), "CHARACTER_PEER_MISMATCH", "revoked peer cannot mutate")
	alpha.take_packet(MovementProtocolV1.WORLD_SNAPSHOT)
	alpha.take_packet(GameplayProtocolV1.GAMEPLAY_SNAPSHOT)
	await _pump_frames(12)
	_check(alpha.take_packet(MovementProtocolV1.WORLD_SNAPSHOT).is_empty(), "revoked peer receives no movement snapshot")
	_check(alpha.take_packet(GameplayProtocolV1.GAMEPLAY_SNAPSHOT).is_empty(), "revoked peer receives no private snapshot")
	_check(not (await _wait_for_packet(replacement, GameplayProtocolV1.GAMEPLAY_SNAPSHOT)).is_empty(), "replacement receives private snapshots")

	coordinator.gameplay_world.players[alpha_id].last_gameplay_sequence = GameplayProtocolV1.MAX_INTEGER
	var exhausted := EnetGameClient.new()
	_clients.append(exhausted)
	_check_equal(exhausted.connect_to_server("127.0.0.1", port), OK, "exhaustion peer starts")
	_check(await _wait_for_clients_connected([exhausted]), "exhaustion peer connects")
	_check((await _login(exhausted, "alpha_gate", "alpha-gate-pass")).get("ok", false), "exhaustion peer authenticates")
	var exhausted_select := await _select(exhausted, alpha_id)
	_check(exhausted_select.get("ok", false), "selection still succeeds at MAX gameplay sequence")
	_check_equal(exhausted_select.get("next_gameplay_sequence", -1), 0, "MAX gameplay sequence canonicalizes next to zero")
	var exhausted_command := GameplayProtocolV1.make_command(
		GameplayProtocolV1.ATTACK, alpha_id, GameplayProtocolV1.MAX_INTEGER
	)
	_check_equal(
		exhausted.send_gameplay(exhausted_command).code,
		"GAMEPLAY_SEQUENCE_EXHAUSTED",
		"client fails discrete gameplay locally after sequence exhaustion",
	)
	_check(exhausted.send_move(1000, 0).ok, "movement remains available after gameplay exhaustion")
	var exhaustion_chat_send: Dictionary = exhausted.send_chat("chat sigue vivo")
	_check(exhaustion_chat_send.ok, "chat remains available after gameplay exhaustion")
	var exhaustion_chat := await _wait_for_packet(exhausted, SessionProtocolV1.CHAT_EVENT)
	_check_equal(exhaustion_chat.get("request_id", 0), exhaustion_chat_send.request_id, "exhausted player chat still correlates")
	var exhausted_snapshot := await _wait_for_packet(exhausted, GameplayProtocolV1.GAMEPLAY_SNAPSHOT)
	_check_equal(exhausted_snapshot.get("local_state", {}).get("next_gameplay_sequence", -1), 0, "exhausted gameplay snapshot remains valid")

	aggregate_repository.fail_saves = true
	_server._autosave_accumulator_seconds = EnetGameServer.AUTOSAVE_INTERVAL_SECONDS
	_server.pump(0.0)
	var failed_metrics: Dictionary = _server.autosave_metrics()
	_check_equal(failed_metrics.attempts, 1, "autosave runs at 30-second deadline")
	_check_equal(failed_metrics.failures, 1, "autosave failure is counted")
	_check(failed_metrics.retrying, "autosave failure schedules bounded retry")
	aggregate_repository.fail_saves = false
	_server._autosave_accumulator_seconds = EnetGameServer.AUTOSAVE_RETRY_SECONDS
	_server.pump(0.0)
	var recovered_metrics: Dictionary = _server.autosave_metrics()
	_check_equal(recovered_metrics.attempts, 2, "autosave retries after five seconds")
	_check_equal(recovered_metrics.successes, 1, "autosave retry success is counted")
	_check_equal(recovered_metrics.last_code, "OK", "autosave recovery updates last status")

	for client in _clients:
		client.close()
	await _pump_frames(4)
	_check(_server.stop().ok, "coordinator gateway shutdown persists and closes cleanly")


func _test_snapshot_ordering_and_reliable_capacity(
	coordinator,
	character_id: int,
	travelled_snapshot: Dictionary
) -> void:
	var ordering := EnetGameClient.new()
	ordering.selected_character_id = character_id
	ordering.next_gameplay_sequence = 2
	var fresh := travelled_snapshot.duplicate(true)
	fresh.sequence = 100
	fresh.tick = 100
	var stale := fresh.duplicate(true)
	stale.sequence = 99
	stale.tick = 99
	stale.local_state.last_gameplay_sequence = 0
	stale.local_state.next_gameplay_sequence = 1
	_check(SessionProtocolV1.validate_server_packet(fresh).ok, "fresh ordering fixture validates")
	_check(SessionProtocolV1.validate_server_packet(stale).ok, "stale ordering fixture validates")
	if ordering._store_packet(fresh):
		ordering._apply_session_state(fresh)
	if ordering._store_packet(stale):
		ordering._apply_session_state(stale)
	_check_equal(ordering.next_gameplay_sequence, 2, "older unreliable snapshot cannot roll producer back")
	_check_equal(ordering.take_packet(GameplayProtocolV1.GAMEPLAY_SNAPSHOT).tick, 100, "latest snapshot wins coalescing")
	var late_response := GameplayProtocolV1.make_command_response(
		77, GameplayProtocolV1.TRAVEL, character_id, 1, 90, true, "OK"
	)
	ordering._store_packet(late_response)
	ordering._apply_session_state(late_response)
	_check_equal(ordering.next_gameplay_sequence, 2, "late reliable ACK has no state to roll back")

	var bounded := EnetGameClient.new()
	for request_id in range(1, EnetGameClient.MAX_RELIABLE_INBOX_PACKETS + 1):
		bounded._store_packet(SessionProtocolV1.make_command_error(request_id, "FLOOD"))
	bounded.selected_character_id = character_id
	var view_result: Dictionary = coordinator.build_gameplay_view_for(character_id)
	var snapshot := GameplayProtocolV1.make_gameplay_snapshot(1, character_id, view_result.value)
	_check(SessionProtocolV1.validate_server_packet(snapshot).ok, "capacity snapshot fixture validates")
	_check(bounded._store_packet(snapshot), "lossy snapshot coalesces beside full reliable queue")
	_check_equal(
		bounded.inbox_size(),
		EnetGameClient.MAX_RELIABLE_INBOX_PACKETS + 1,
		"bounded inbox keeps 256 reliable responses plus latest snapshot",
	)
	_check_equal(bounded.dropped_inbox_packets, 0, "snapshot arrival never evicts reliable responses")
	var reliable_count := 0
	for _index in range(EnetGameClient.MAX_RELIABLE_INBOX_PACKETS):
		if bounded.take_next_packet().get("type", "") == SessionProtocolV1.COMMAND_ERROR:
			reliable_count += 1
	_check_equal(reliable_count, EnetGameClient.MAX_RELIABLE_INBOX_PACKETS, "all reliable flood responses survive")
	_check_equal(bounded.take_next_packet().get("type", ""), GameplayProtocolV1.GAMEPLAY_SNAPSHOT, "coalesced snapshot drains last")


func _login(client, username: String, password: String) -> Dictionary:
	var sent: Dictionary = client.send_login(username, password)
	_check(sent.ok, "%s login sends" % username)
	return await _wait_for_packet(client, SessionProtocolV1.LOGIN_RESPONSE)


func _create(client, display_name: String, kingdom: int) -> Dictionary:
	var sent: Dictionary = client.send_character_create(display_name, "warrior", kingdom)
	_check(sent.ok, "%s create sends" % display_name)
	var response := await _wait_for_packet(client, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check(response.get("ok", false), "%s aggregate creates" % display_name)
	return response


func _select(client, character_id: int) -> Dictionary:
	var sent: Dictionary = client.send_character_select(character_id)
	_check(sent.ok, "character %d select sends" % character_id)
	return await _wait_for_packet(client, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)


func _wait_for_clients_connected(clients: Array) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network()
		var all_connected := true
		for client in clients:
			if not client.connected:
				all_connected = false
		if all_connected:
			return true
		await process_frame
	return false


func _wait_for_packet(client, packet_type: String) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network()
		var packet: Dictionary = client.take_packet(packet_type)
		if not packet.is_empty():
			return packet
		await process_frame
	return {}


func _wait_for_world_snapshot(client, player_count: int) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network()
		var packet: Dictionary = client.take_packet(MovementProtocolV1.WORLD_SNAPSHOT)
		if not packet.is_empty() and packet.players.size() == player_count:
			return packet
		await process_frame
	return {}


func _wait_for_gameplay_map(client, map_id: int) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network()
		var packet: Dictionary = client.take_packet(GameplayProtocolV1.GAMEPLAY_SNAPSHOT)
		if not packet.is_empty() and int(packet.map_id) == map_id:
			return packet
		await process_frame
	return {}


func _pump_frames(count: int) -> void:
	for _index in range(count):
		_pump_network()
		await process_frame


func _pump_network() -> void:
	if _server != null and _server.running:
		_server.pump(PUMP_DELTA)
	for client in _clients:
		client.pump()


static func _snapshot_has_character(snapshot: Dictionary, character_id: int) -> bool:
	for player in snapshot.get("players", []):
		if int(player.character_id) == character_id:
			return true
	return false


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)


func _check_equal(actual: Variant, expected: Variant, message: String) -> void:
	_checks += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _cleanup_directory(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var directory := DirAccess.open(path)
	if directory == null:
		return
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if directory.current_is_dir():
				_cleanup_directory(child)
			else:
				DirAccess.remove_absolute(child)
		entry = directory.get_next()
	directory.list_dir_end()
	DirAccess.remove_absolute(path)
