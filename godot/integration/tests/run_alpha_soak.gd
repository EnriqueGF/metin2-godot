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
const CityContentCatalog = preload("res://server/content/city_content_catalog.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")

const DEFAULT_SOAK_SECONDS := 1_800.0
const NETWORK_TIMEOUT_FRAMES := 1_500
const NETWORK_WAIT_DELTA := 0.01
const LOOP_SLEEP_SECONDS := 0.01
const MOVE_INTERVAL_SECONDS := 0.20
const CHAT_INTERVAL_SECONDS := 0.75
const MAX_SNAPSHOT_GAP_MSEC := 2_000
const TEST_ACCOUNTS := [
	{"username": "alpha_test", "password": "alpha-pass-01"},
	{"username": "beta_test", "password": "beta-pass-02"},
]

var _checks := 0
var _failures: Array[String] = []
var _test_root := ""
var _content_root := ""
var _soak_seconds := DEFAULT_SOAK_SECONDS
var _port := 0

var _accounts
var _aggregates
var _collision
var _catalog
var _coordinator
var _server
var _clients: Array = []
var _character_ids: Array[int] = []

var _moves_sent := 0
var _chats_sent := 0
var _chat_events_seen := 0
var _movement_snapshots_seen := 0
var _gameplay_snapshots_seen := 0
var _reconnects := 0
var _command_errors := 0
var _max_inbox_size := 0
var _client_rejections := 0
var _client_drops := 0
var _last_movement_snapshot_msec: Dictionary = {}
var _last_gameplay_snapshot_msec: Dictionary = {}
var _max_movement_snapshot_gap_msec := 0
var _max_gameplay_snapshot_gap_msec := 0


func _init() -> void:
	_test_root = "/tmp/metin2-alpha-soak-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	_content_root = _argument_value("--content-root=")
	if _content_root.is_empty():
		_content_root = ProjectSettings.globalize_path("res://../generated/maps").simplify_path()
	var duration_text := _argument_value("--soak-seconds=")
	if not duration_text.is_empty():
		_soak_seconds = duration_text.to_float() if duration_text.is_valid_float() else 0.0
	call_deferred("_run")


func _run() -> void:
	_check(_soak_seconds >= 1.0, "--soak-seconds must be at least 1")
	_cleanup_directory(_test_root)
	_check_equal(DirAccess.make_dir_recursive_absolute(_test_root), OK, "soak data root is created")
	if not _compose_server():
		_finish()
		return

	var alpha = EnetGameClient.new()
	var beta = EnetGameClient.new()
	_clients = [alpha, beta]
	for client in _clients:
		_check_equal(
			client.connect_to_server("127.0.0.1", _port),
			OK,
			"real soak client starts",
		)
	if not await _wait_clients_connected(_clients):
		_fail("two real soak clients connect")
		_finish()
		return
	if not await _login(alpha, "alpha_test", "alpha-pass-01"):
		_finish()
		return
	if not await _login(beta, "beta_test", "beta-pass-02"):
		_finish()
		return
	var alpha_id := await _create_and_select(alpha, "SoakAlpha")
	var beta_id := await _create_and_select(beta, "SoakBeta")
	if alpha_id == 0 or beta_id == 0:
		_finish()
		return
	_character_ids = [alpha_id, beta_id]
	_check(alpha_id != beta_id, "soak characters have distinct IDs")

	var forced_autosave: Dictionary = _server._attempt_autosave()
	_check(forced_autosave.ok, "short-smoke path exercises production autosave")

	var start_msec := Time.get_ticks_msec()
	var previous_msec := start_msec
	var next_move := 0.0
	var next_chat := 0.0
	var reconnect_interval := minf(60.0, maxf(0.5, _soak_seconds / 3.0))
	var next_reconnect := reconnect_interval
	var reconnect_index := 0
	var move_phase := 0
	var chat_serial := 0

	while _elapsed_seconds(start_msec) < _soak_seconds and _failures.is_empty():
		var now_msec := Time.get_ticks_msec()
		var delta := clampf(float(now_msec - previous_msec) / 1000.0, 0.0001, 0.05)
		previous_msec = now_msec
		_pump_network(delta)
		var elapsed := _elapsed_seconds(start_msec)

		if elapsed >= next_move:
			var axes := [
				Vector2i(1000, 0),
				Vector2i(0, 1000),
				Vector2i(-1000, 0),
				Vector2i(0, -1000),
			]
			for client in _clients:
				var axis: Vector2i = axes[move_phase % axes.size()]
				var send_result: Dictionary = client.send_move(axis.x, axis.y)
				if send_result.ok:
					_moves_sent += 1
				else:
					_fail("soak move send failed: %s" % send_result.code)
			move_phase += 1
			next_move += MOVE_INTERVAL_SECONDS

		if elapsed >= next_chat:
			var sender_index := chat_serial % _clients.size()
			var message := "soak-%06d" % chat_serial
			var chat_result: Dictionary = _clients[sender_index].send_chat(message)
			if chat_result.ok:
				_chats_sent += 1
			else:
				_fail("soak chat send failed: %s" % chat_result.code)
			chat_serial += 1
			next_chat += CHAT_INTERVAL_SECONDS

		for client_index in range(_clients.size()):
			var client = _clients[client_index]
			_max_inbox_size = maxi(_max_inbox_size, int(client.inbox_size()))
			if client.inbox_size() > EnetGameClient.MAX_INBOX_PACKETS:
				_fail("client inbox exceeded hard bound")
			_consume_packets(client, client_index)
		_check_live_invariants()

		if (
			elapsed >= next_reconnect
			and elapsed + 0.20 < _soak_seconds
			and _failures.is_empty()
		):
			if not await _reconnect_client(reconnect_index):
				_fail("periodic reconnect failed for slot %d" % reconnect_index)
				break
			reconnect_index = 1 - reconnect_index
			next_reconnect += reconnect_interval

		await create_timer(LOOP_SLEEP_SECONDS).timeout

	# Stop movement over the real protocol and let the ACK/state settle before
	# capturing the values that disconnect persistence must reproduce.
	for client in _clients:
		var stop_result: Dictionary = client.send_move(0, 0)
		_check(stop_result.ok, "final soak stop intent sends")
	await _pump_for_frames(12)
	for client_index in range(_clients.size()):
		_consume_packets(_clients[client_index], client_index)
	_check_snapshot_delivery_gaps()
	var expected_positions: Dictionary = {}
	for character_id in _character_ids:
		var movement = _coordinator.player_for_character(character_id)
		expected_positions[character_id] = movement.position if movement != null else Vector2i.ZERO

	var final_autosave: Dictionary = _server._attempt_autosave()
	_check(final_autosave.ok, "final production autosave succeeds")
	for client in _clients:
		_client_rejections += int(client.rejected_packets)
		_client_drops += int(client.dropped_inbox_packets)
		client.close()
	_check(await _wait_world_count(0), "final soak disconnect removes all live players")

	for character_id in _character_ids:
		var loaded: Dictionary = _aggregates.load_character(character_id, _coordinator.tick)
		_check(loaded.ok and loaded.found, "soak aggregate %d reloads" % character_id)
		if loaded.ok and loaded.found:
			_check_equal(
				loaded.movement.position,
				expected_positions[character_id],
				"soak movement position persists for %d" % character_id,
			)
			_check_equal(
				loaded.gameplay.position,
				expected_positions[character_id],
				"soak gameplay position persists for %d" % character_id,
			)
			_check(_item_ids_unique(loaded.gameplay), "soak aggregate has no duplicated item IDs")

	var metrics: Dictionary = _server.autosave_metrics()
	_check(_moves_sent > 0, "soak sent movement continuously")
	_check(_chats_sent > 0 and _chat_events_seen > 0, "soak exchanged map chat")
	_check(_movement_snapshots_seen > 0, "soak observed movement snapshots")
	_check(_gameplay_snapshots_seen > 0, "soak observed gameplay snapshots")
	_check(
		_max_movement_snapshot_gap_msec <= MAX_SNAPSHOT_GAP_MSEC,
		"movement snapshot gap remains within two seconds",
	)
	_check(
		_max_gameplay_snapshot_gap_msec <= MAX_SNAPSHOT_GAP_MSEC,
		"gameplay snapshot gap remains within two seconds",
	)
	_check(_reconnects >= 1, "soak completed at least one periodic reconnect")
	_check(int(metrics.successes) >= 2, "soak completed forced/final autosaves")
	_check_equal(int(metrics.failures), 0, "soak autosave has no failures")
	_check_equal(_server.disconnect_persistence_failures, 0, "soak disconnect persistence has no failures")
	_check_equal(_server.rejected_packets, 0, "soak server rejects no valid packet")
	_check_equal(_server.dropped_ticks, 0, "soak tick driver drops no simulation ticks")
	_check_equal(_command_errors, 0, "soak receives no command errors")
	_check_equal(_client_rejections, 0, "soak clients reject no valid packets")
	_check_equal(_client_drops, 0, "bounded inbox never needs to evict reliable packets")
	_check(_max_inbox_size <= EnetGameClient.MAX_INBOX_PACKETS, "maximum inbox remains bounded")
	_finish()


func _compose_server() -> bool:
	_accounts = JsonFileAccountRepository.new(_test_root.path_join("accounts.json"))
	_check_equal(_accounts.initialize(), OK, "soak account repository initializes")
	_check(_accounts.seed_test_accounts(TEST_ACCOUNTS).ok, "soak accounts seed")
	_aggregates = JsonFileCharacterAggregateRepository.new(
		_test_root.path_join("character-aggregates")
	)
	_check_equal(_aggregates.initialize(), OK, "soak aggregate repository initializes")
	_collision = CollisionRegistry.new()
	_check_equal(_collision.load_all(_content_root), OK, "soak loads six real collision maps")
	_catalog = CityContentCatalog.new()
	_check_equal(_catalog.load_all(_content_root), OK, "soak loads six real city manifests")
	if not _failures.is_empty():
		return false
	_coordinator = AuthoritativeGameCoordinator.new(_aggregates)
	_coordinator.set_position_validator(_collision.position_validator())
	var content_result: Dictionary = _coordinator.load_city_content(_catalog)
	_check(content_result.ok, "soak composes real city gameplay content")
	if content_result.ok:
		_check_equal(int(content_result.value.mobs), 117, "soak world starts with 117 real rules")
		_check_equal(
			int(content_result.value.npcs),
			_expected_npc_count(),
			"soak world starts with every canonical city NPC",
		)
	if not content_result.ok:
		return false
	_server = EnetGameServer.new(_coordinator, _accounts)
	var first_port := 30_000 + (OS.get_process_id() % 20_000)
	for offset in range(24):
		if _server.start(first_port + offset, "127.0.0.1") == OK:
			_port = first_port + offset
			return true
	_fail("soak production gateway cannot bind loopback")
	return false


func _login(client, username: String, password: String) -> bool:
	var sent: Dictionary = client.send_login(username, password)
	_check(sent.ok, "%s soak login sends" % username)
	var response := await _wait_packet(client, SessionProtocolV1.LOGIN_RESPONSE)
	var ok: bool = not response.is_empty() and response.get("ok", false)
	_check(ok, "%s soak login succeeds" % username)
	return ok


func _create_and_select(client, display_name: String) -> int:
	var sent: Dictionary = client.send_character_create(
		display_name,
		SessionProtocolV1.ARCHETYPE_WARRIOR,
		1,
	)
	_check(sent.ok, "%s soak create sends" % display_name)
	var created := await _wait_packet(client, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	if created.is_empty() or not created.get("ok", false):
		_fail("%s soak character creates" % display_name)
		return 0
	var character_id := int(created.character.character_id)
	_check(client.send_character_select(character_id).ok, "%s soak select sends" % display_name)
	var selected := await _wait_packet(client, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	if selected.is_empty() or not selected.get("ok", false):
		_fail("%s soak character selects" % display_name)
		return 0
	return character_id


func _reconnect_client(client_index: int) -> bool:
	var old_client = _clients[client_index]
	_client_rejections += int(old_client.rejected_packets)
	_client_drops += int(old_client.dropped_inbox_packets)
	old_client.close()
	if not await _wait_world_count(1):
		return false

	var replacement = EnetGameClient.new()
	_clients[client_index] = replacement
	if replacement.connect_to_server("127.0.0.1", _port) != OK:
		return false
	if not await _wait_clients_connected([replacement]):
		return false
	var username := "alpha_test" if client_index == 0 else "beta_test"
	var password := "alpha-pass-01" if client_index == 0 else "beta-pass-02"
	if not await _login(replacement, username, password):
		return false
	if not replacement.send_character_list().ok:
		return false
	var roster := await _wait_packet(replacement, SessionProtocolV1.CHARACTER_LIST_RESPONSE)
	if roster.is_empty() or not roster.get("ok", false) or roster.characters.size() != 1:
		return false
	if int(roster.characters[0].character_id) != _character_ids[client_index]:
		return false
	if not replacement.send_character_select(_character_ids[client_index]).ok:
		return false
	var selected := await _wait_packet(replacement, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	if selected.is_empty() or not selected.get("ok", false):
		return false
	if not await _wait_world_count(2):
		return false
	_reconnects += 1
	return true


func _consume_packets(client, client_index: int) -> void:
	for packet in client.drain_packets(EnetGameClient.MAX_INBOX_PACKETS):
		match str(packet.get("type", "")):
			MovementProtocolV1.WORLD_SNAPSHOT:
				_movement_snapshots_seen += 1
				_record_snapshot_gap(_last_movement_snapshot_msec, client_index, true)
				_validate_movement_snapshot(packet)
			GameplayProtocolV1.GAMEPLAY_SNAPSHOT:
				_gameplay_snapshots_seen += 1
				_record_snapshot_gap(_last_gameplay_snapshot_msec, client_index, false)
				_validate_gameplay_snapshot(packet)
			SessionProtocolV1.CHAT_EVENT:
				_chat_events_seen += 1
			SessionProtocolV1.COMMAND_ERROR:
				_command_errors += 1


func _record_snapshot_gap(last_seen: Dictionary, client_index: int, movement: bool) -> void:
	var now_msec := Time.get_ticks_msec()
	var previous_msec := int(last_seen.get(client_index, 0))
	if previous_msec > 0:
		var gap_msec := now_msec - previous_msec
		if movement:
			_max_movement_snapshot_gap_msec = maxi(
				_max_movement_snapshot_gap_msec,
				gap_msec,
			)
		else:
			_max_gameplay_snapshot_gap_msec = maxi(
				_max_gameplay_snapshot_gap_msec,
				gap_msec,
			)
	last_seen[client_index] = now_msec


func _check_snapshot_delivery_gaps() -> void:
	var now_msec := Time.get_ticks_msec()
	for client_index in range(_clients.size()):
		var movement_seen := int(_last_movement_snapshot_msec.get(client_index, 0))
		var gameplay_seen := int(_last_gameplay_snapshot_msec.get(client_index, 0))
		_check(movement_seen > 0, "client %d observed movement snapshots" % client_index)
		_check(gameplay_seen > 0, "client %d observed gameplay snapshots" % client_index)
		if movement_seen > 0:
			_max_movement_snapshot_gap_msec = maxi(
				_max_movement_snapshot_gap_msec,
				now_msec - movement_seen,
			)
		if gameplay_seen > 0:
			_max_gameplay_snapshot_gap_msec = maxi(
				_max_gameplay_snapshot_gap_msec,
				now_msec - gameplay_seen,
			)


func _validate_movement_snapshot(packet: Dictionary) -> void:
	var character_ids := {}
	var entity_ids := {}
	for player in packet.players:
		var character_id := int(player.character_id)
		var entity_id := int(player.entity_id)
		if character_ids.has(character_id) or entity_ids.has(entity_id):
			_fail("movement snapshot contains a clone")
			return
		character_ids[character_id] = true
		entity_ids[entity_id] = true
		if int(player.map_id) != 1:
			_fail("soak movement snapshot leaks another map")
			return
	if packet.players.size() > 2:
		_fail("movement snapshot exceeds two soak players")


func _validate_gameplay_snapshot(packet: Dictionary) -> void:
	if int(packet.character_id) not in _character_ids or int(packet.map_id) != 1:
		_fail("gameplay snapshot has wrong private identity/map")
		return
	var ids := {}
	for collection_name in ["mobs", "npcs", "drops"]:
		for entity in packet[collection_name]:
			var entity_id := int(entity.entity_id)
			if ids.has(entity_id):
				_fail("gameplay snapshot duplicates entity ID")
				return
			ids[entity_id] = true
	if not _state_item_ids_unique(packet.local_state):
		_fail("gameplay snapshot duplicates item instance ID")


func _check_live_invariants() -> void:
	if _coordinator.player_count() != 2:
		_fail("steady-state soak world does not contain exactly two players")
		return
	var live_ids: Array = _coordinator.movement_world.character_ids()
	if live_ids.size() != 2 or live_ids[0] == live_ids[1]:
		_fail("steady-state soak world contains a character clone")
	if _server.session_service.selected_peer_records().size() != 2:
		_fail("steady-state session selection count differs from two")
	if _coordinator.gameplay_world.mobs.size() != 117 + _expected_metin_count():
		_fail("static mob population changed unexpectedly during soak")
	if _coordinator.gameplay_world.npcs.size() != _expected_npc_count():
		_fail("static NPC population changed unexpectedly during soak")


func _expected_npc_count() -> int:
	var total := 0
	var vnums: Array = [
		GameplayCatalog.NPC_GENERAL_STORE, GameplayCatalog.NPC_CITY_GUARD,
	]
	vnums.append_array(GameplayCatalog.CITY_SERVICE_NPC_VNUMS)
	vnums.append_array(GameplayCatalog.CITY_PATROL_NPC_VNUMS)
	for vnum in vnums:
		for map_id in CityMapRules.MAPS:
			total += _catalog.rules_for_vnum(map_id, vnum).size()
	return total


func _expected_metin_count() -> int:
	var total := 0
	for vnum in GameplayCatalog.METIN_STONE_VNUMS:
		for map_id in CityMapRules.MAPS:
			total += _catalog.rules_for_vnum(map_id, vnum).size()
	return total


func _wait_clients_connected(clients: Array) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(NETWORK_WAIT_DELTA)
		var all_connected := true
		for client in clients:
			if not client.connected:
				all_connected = false
		if all_connected:
			return true
		await process_frame
	return false


func _wait_packet(client, packet_type: String) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(NETWORK_WAIT_DELTA)
		var packet: Dictionary = client.take_packet(packet_type)
		if not packet.is_empty():
			return packet
		await process_frame
	return {}


func _wait_world_count(expected: int) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(NETWORK_WAIT_DELTA)
		if _coordinator.player_count() == expected:
			return true
		await process_frame
	return false


func _pump_for_frames(count: int) -> void:
	for _frame in range(count):
		_pump_network(NETWORK_WAIT_DELTA)
		await process_frame


func _pump_network(delta: float) -> void:
	if _server != null and _server.running:
		_server.pump(delta)
	for client in _clients:
		if client != null:
			client.pump()


func _state_item_ids_unique(state: Dictionary) -> bool:
	var ids := {}
	for entry in state.inventory:
		if entry == null:
			continue
		if ids.has(int(entry.instance_id)):
			return false
		ids[int(entry.instance_id)] = true
	for slot_name in ["weapon", "body"]:
		var entry: Variant = state.equipment[slot_name]
		if entry == null:
			continue
		if ids.has(int(entry.instance_id)):
			return false
		ids[int(entry.instance_id)] = true
	return true


func _item_ids_unique(gameplay) -> bool:
	return _state_item_ids_unique(gameplay.to_client_dict())


func _elapsed_seconds(start_msec: int) -> float:
	return float(Time.get_ticks_msec() - start_msec) / 1000.0


func _finish() -> void:
	for client in _clients:
		if client != null:
			client.close()
	var metrics: Dictionary = _server.autosave_metrics() if _server != null else {}
	if _server != null and _server.running:
		var stop_result: Dictionary = _server.stop()
		_check(stop_result.ok, "soak gateway stops cleanly")
	_cleanup_directory(_test_root)
	if _failures.is_empty():
		print(
			(
				"METIN2_ALPHA_SOAK_OK seconds=%.3f moves=%d chats=%d chat_events=%d "
				+ "movement_snapshots=%d gameplay_snapshots=%d reconnects=%d "
				+ "autosaves=%s max_inbox=%d max_movement_gap_ms=%d "
				+ "max_gameplay_gap_ms=%d"
			)
			% [
				_soak_seconds,
				_moves_sent,
				_chats_sent,
				_chat_events_seen,
				_movement_snapshots_seen,
				_gameplay_snapshots_seen,
				_reconnects,
				metrics.get("successes", 0),
				_max_inbox_size,
				_max_movement_snapshot_gap_msec,
				_max_gameplay_snapshot_gap_msec,
			]
		)
		quit(0)
		return
	for failure in _failures:
		push_error("ALPHA_SOAK_FAILURE: %s" % failure)
	print(
		"METIN2_ALPHA_SOAK_FAILED seconds=%.3f checks=%d failures=%d"
		% [_soak_seconds, _checks, _failures.size()]
	)
	quit(1)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)


func _check_equal(actual: Variant, expected: Variant, message: String) -> void:
	_checks += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _fail(message: String) -> void:
	_checks += 1
	_failures.append(message)


func _argument_value(prefix: String) -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix).strip_edges()
	return ""


func _cleanup_directory(path: String) -> void:
	if path.is_empty() or not path.begins_with("/tmp/metin2-alpha-soak-"):
		return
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
