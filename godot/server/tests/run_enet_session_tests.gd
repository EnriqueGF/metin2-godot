extends SceneTree

const GameplayProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const JsonFileCharacterRepository = preload("res://server/persistence/json_file_character_repository.gd")
const JsonFileAccountRepository = preload("res://server/persistence/json_file_account_repository.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const EnetGameServer = preload("res://server/network/enet_game_server.gd")
const EnetGameClient = preload("res://client/network/enet_game_client.gd")

const NETWORK_TIMEOUT_FRAMES := 1_200
const PUMP_DELTA := 0.01

var _checks := 0
var _failures: Array[String] = []
var _test_root := ""
var _server: RefCounted
var _clients: Array[RefCounted] = []


func _init() -> void:
	_test_root = "/tmp/metin2-godot-enet-tests-%d" % OS.get_process_id()
	call_deferred("_run")


func _run() -> void:
	_cleanup_directory(_test_root)
	_check_equal(DirAccess.make_dir_recursive_absolute(_test_root), OK, "create isolated network test root")
	_test_protocol_contract()
	await _test_account_repository_and_real_enet()
	if _server != null:
		_server.stop()
	for client in _clients:
		client.close()
	_cleanup_directory(_test_root)
	if _failures.is_empty():
		print("METIN2_ENET_SESSION_TESTS_OK checks=%d" % _checks)
		quit(0)
	else:
		for failure in _failures:
			push_error("ENET_SESSION_TEST_FAILURE: %s" % failure)
		print("METIN2_ENET_SESSION_TESTS_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
		quit(1)


func _test_protocol_contract() -> void:
	var login := SessionProtocolV1.make_login_request(1, "alpha_test", "alpha-pass-01")
	var encoding := SessionProtocolV1.encode_client_packet(login)
	_check(encoding.ok, "bounded login request encodes")
	var decoding := SessionProtocolV1.decode_client_packet(encoding.value)
	_check(decoding.ok, "bounded login request crosses strict byte decoder")
	_check_equal(decoding.value.type, SessionProtocolV1.LOGIN_REQUEST, "login type survives normalization")
	var extra := login.duplicate(true)
	extra.debug_admin = true
	_check_equal(
		SessionProtocolV1.validate_client_packet(extra).code,
		SessionProtocolV1.CODE_INVALID_FIELDS,
		"unknown login field is rejected"
	)
	# "ninja" no es ninguna de las 4 clases canónicas: sigue validando que el borde
	# del protocolo rechaza clases desconocidas (sura/asesino/chamán ya son válidas).
	var invalid_class := SessionProtocolV1.make_character_create_request(
		2, "s-valid", "HeroOne", "ninja", 1
	)
	_check_equal(
		SessionProtocolV1.validate_client_packet(invalid_class).code,
		SessionProtocolV1.CODE_INVALID_FIELDS,
		"unsupported class is rejected at protocol boundary"
	)
	var oversized := PackedByteArray()
	oversized.resize(SessionProtocolV1.MAX_CLIENT_PACKET_BYTES + 1)
	oversized.fill(32)
	_check_equal(
		SessionProtocolV1.decode_client_packet(oversized).code,
		SessionProtocolV1.CODE_PACKET_TOO_LARGE,
		"oversized session packet is rejected before JSON parsing"
	)
	var login_response := SessionProtocolV1.make_login_response(1, true, "OK", "s-valid", 1)
	_check(SessionProtocolV1.validate_server_packet(login_response).ok, "strict login response validates")
	login_response.privileges = ["admin"]
	_check_equal(
		SessionProtocolV1.validate_server_packet(login_response).code,
		SessionProtocolV1.CODE_INVALID_FIELDS,
		"client rejects unknown response field"
	)


func _test_account_repository_and_real_enet() -> void:
	var account_path := _test_root.path_join("accounts.json")
	var character_path := _test_root.path_join("characters")
	var accounts := JsonFileAccountRepository.new(account_path)
	_check_equal(accounts.initialize(), OK, "account repository initializes")
	var seed_result := accounts.seed_test_accounts([
		{"username": "alpha_test", "password": "alpha-pass-01"},
		{"username": "beta_test", "password": "beta-pass-02"},
	])
	_check(seed_result.ok, "test accounts are explicitly seeded")
	_check(accounts.seed_test_accounts([
		{"username": "alpha_test", "password": "alpha-pass-01"},
		{"username": "beta_test", "password": "beta-pass-02"},
	]).ok, "explicit account seeding is idempotent")
	_check(FileAccess.file_exists(account_path), "explicit seed atomically creates account database")
	var account_text := FileAccess.get_file_as_string(account_path)
	_check(not account_text.contains("alpha-pass-01"), "account database never stores plaintext test password")
	var reloaded_accounts := JsonFileAccountRepository.new(account_path)
	_check_equal(reloaded_accounts.initialize(), OK, "account database reloads with strict schema")
	_check(reloaded_accounts.authenticate("alpha_test", "alpha-pass-01").ok, "seeded credential authenticates after reload")
	_check_equal(
		reloaded_accounts.authenticate("alpha_test", "wrong-pass-00").code,
		"INVALID_CREDENTIALS",
		"wrong password returns generic credential failure"
	)

	var characters := JsonFileCharacterRepository.new(character_path)
	_check_equal(characters.initialize(), OK, "character repository initializes")
	var world := AuthoritativeWorld.new(characters)
	_server = EnetGameServer.new(world, reloaded_accounts, characters)
	var port := 24_000 + (OS.get_process_id() % 20_000)
	_check_equal(_server.start(port, "127.0.0.1"), OK, "ENet server binds loopback")

	var alpha := EnetGameClient.new()
	var beta := EnetGameClient.new()
	_clients = [alpha, beta]
	_check_equal(alpha.connect_to_server("127.0.0.1", port), OK, "first real ENet client starts")
	_check_equal(beta.connect_to_server("127.0.0.1", port), OK, "second real ENet client starts")
	_check(await _wait_for_clients_connected([alpha, beta]), "two real ENet clients connect")

	_check(alpha.send_login("alpha_test", "alpha-pass-01").ok, "first client sends login bytes")
	var alpha_login := await _wait_for_packet(alpha, SessionProtocolV1.LOGIN_RESPONSE)
	_check(alpha_login.get("ok", false), "first client login succeeds")
	_check(beta.send_login("beta_test", "beta-pass-02").ok, "second client sends login bytes")
	var beta_login := await _wait_for_packet(beta, SessionProtocolV1.LOGIN_RESPONSE)
	_check(beta_login.get("ok", false), "second client login succeeds")
	_check(alpha_login.session_id != beta_login.session_id, "server issues distinct opaque sessions")

	_check(alpha.send_character_list().ok, "empty roster request sends")
	var alpha_empty_list := await _wait_for_packet(alpha, SessionProtocolV1.CHARACTER_LIST_RESPONSE)
	_check(alpha_empty_list.get("ok", false) and alpha_empty_list.characters.is_empty(), "new account starts with empty roster")
	_check(alpha.send_character_create("AlphaHero", SessionProtocolV1.ARCHETYPE_WARRIOR, 1).ok, "first Warrior creation sends")
	var alpha_created := await _wait_for_packet(alpha, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check(alpha_created.get("ok", false), "first Warrior is created")
	_check_equal(alpha_created.character.archetype, "warrior", "created class is Warrior")
	_check(beta.send_character_create("BetaHero", SessionProtocolV1.ARCHETYPE_WARRIOR, 1).ok, "second Warrior creation sends")
	var beta_created := await _wait_for_packet(beta, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check(beta_created.get("ok", false), "second Warrior is created")
	_check(alpha_created.character.character_id != beta_created.character.character_id, "characters receive distinct IDs")
	var disk_accounts := JsonFileAccountRepository.new(account_path)
	_check_equal(disk_accounts.initialize(), OK, "created rosters reload from atomic account file")
	var disk_alpha_auth := disk_accounts.authenticate("alpha_test", "alpha-pass-01")
	var disk_alpha_roster := disk_accounts.list_characters(disk_alpha_auth.account_id)
	_check(disk_alpha_roster.ok and disk_alpha_roster.characters.size() == 1, "created roster survives adapter re-instantiation")

	var alpha_character_id := int(alpha_created.character.character_id)
	var beta_character_id := int(beta_created.character.character_id)
	_check(beta.send_character_select(alpha_character_id).ok, "foreign character selection request sends")
	var foreign_selection := await _wait_for_packet(beta, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	_check_equal(foreign_selection.get("code", ""), "CHARACTER_NOT_OWNED", "account cannot select another account's character")
	_check(alpha.send_character_select(alpha_character_id).ok, "first character selection sends")
	var alpha_selected := await _wait_for_packet(alpha, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	_check(alpha_selected.get("ok", false), "first character enters authoritative world")
	_check(beta.send_character_select(beta_character_id).ok, "second character selection sends")
	var beta_selected := await _wait_for_packet(beta, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	_check(beta_selected.get("ok", false), "second character enters authoritative world")
	_check_equal(world.player_count(), 2, "authoritative world contains two players")
	_check_equal(beta_selected.map_id, 1, "same-kingdom test peer starts on the shared map")
	var spoofed_move := GameplayProtocolV1.make_move_intent(
		alpha_login.session_id, alpha_character_id, alpha.next_input_sequence, 1000, 0
	)
	var spoofed_encoding := SessionProtocolV1.encode_client_packet(spoofed_move)
	_check(spoofed_encoding.ok, "peer-spoof movement fixture is well formed")
	_check_equal(beta.send_raw(spoofed_encoding.value), OK, "foreign peer sends valid-but-unauthorized bytes")
	var spoof_error := await _wait_for_packet(beta, SessionProtocolV1.COMMAND_ERROR)
	_check_equal(spoof_error.get("code", ""), "SESSION_PEER_MISMATCH", "session token is bound to its ENet peer")

	var shared_snapshot := await _wait_for_snapshot_players(beta, 2)
	_check(not shared_snapshot.is_empty(), "second client receives snapshot containing both players")
	_check_equal(_character_occurrences(shared_snapshot, alpha_character_id), 1, "remote player appears exactly once")
	var initial_position: Vector2i = world.player_for_character(alpha_character_id).position
	var movement_sequence := alpha.next_input_sequence
	_check(alpha.send_move(1000, 0).ok, "selected client sends existing move_intent")
	var moved_snapshot := await _wait_for_character_ack(beta, alpha_character_id, movement_sequence)
	_check(not moved_snapshot.is_empty(), "other client observes acknowledged authoritative movement")
	var moved_position: Vector2i = world.player_for_character(alpha_character_id).position
	_check(moved_position.x > initial_position.x, "server, not client, advances authoritative position")

	# Disconnect, persist, then reconnect over a new real ENet peer.
	alpha.close()
	_check(await _wait_for_world_count(world, 1), "disconnect removes and persists first live entity")
	var persisted := characters.load_character(alpha_character_id)
	_check(persisted.ok and persisted.found, "disconnect writes character state")
	_check_equal(persisted.state.position, moved_position, "disconnect persistence keeps moved position")

	var alpha_reconnected := EnetGameClient.new()
	_clients.append(alpha_reconnected)
	_check_equal(alpha_reconnected.connect_to_server("127.0.0.1", port), OK, "replacement ENet client starts")
	_check(await _wait_for_clients_connected([alpha_reconnected]), "replacement ENet client connects")
	_check(alpha_reconnected.send_login("alpha_test", "alpha-pass-01").ok, "replacement client logs in")
	var reconnect_login := await _wait_for_packet(alpha_reconnected, SessionProtocolV1.LOGIN_RESPONSE)
	_check(reconnect_login.get("ok", false), "replacement login succeeds")
	_check(alpha_reconnected.send_character_list().ok, "replacement requests persisted roster")
	var reconnect_list := await _wait_for_packet(alpha_reconnected, SessionProtocolV1.CHARACTER_LIST_RESPONSE)
	_check(reconnect_list.get("ok", false), "persisted roster returns after reconnect")
	_check_equal(reconnect_list.characters.size(), 1, "reconnect roster has no duplicate")
	_check_equal(reconnect_list.characters[0].character_id, alpha_character_id, "reconnect restores same character ID")
	_check(alpha_reconnected.send_character_select(alpha_character_id).ok, "replacement selects persisted character")
	var reconnect_selected := await _wait_for_packet(alpha_reconnected, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	_check(reconnect_selected.get("ok", false), "replacement re-enters world")
	_check_equal(world.player_count(), 2, "reconnect restores two players without ghost")
	_check_equal(world.player_for_character(alpha_character_id).position, moved_position, "reconnect restores authoritative position")
	var reconnect_snapshot := await _wait_for_snapshot_players(beta, 2)
	_check_equal(_character_occurrences(reconnect_snapshot, alpha_character_id), 1, "reconnected player appears once in network snapshot")

	# The raw transport rejects an oversized packet and returns a validated error.
	var oversized := PackedByteArray()
	oversized.resize(SessionProtocolV1.MAX_CLIENT_PACKET_BYTES + 1)
	oversized.fill(32)
	_check_equal(alpha_reconnected.send_raw(oversized), OK, "raw ENet boundary receives hostile oversized fixture")
	var command_error := await _wait_for_packet(alpha_reconnected, SessionProtocolV1.COMMAND_ERROR)
	_check_equal(command_error.get("code", ""), "PACKET_TOO_LARGE", "server rejects hostile bytes before deserialization")
	_check(_server.rejected_packets >= 1, "transport records rejected packet")

	alpha_reconnected.close()
	beta.close()
	_check(await _wait_for_world_count(world, 0), "final disconnects leave no live clone")
	_check(_server.stop().ok, "ENet server stops cleanly")


func _wait_for_clients_connected(clients: Array) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(clients)
		var all_connected := true
		for client in clients:
			if not client.connected:
				all_connected = false
		if all_connected:
			return true
		await process_frame
	return false


func _wait_for_packet(client: RefCounted, packet_type: String) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(_clients)
		var packet: Dictionary = client.take_packet(packet_type)
		if not packet.is_empty():
			return packet
		await process_frame
	return {}


func _wait_for_snapshot_players(client: RefCounted, count: int) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(_clients)
		var packet: Dictionary = client.take_packet(GameplayProtocolV1.WORLD_SNAPSHOT)
		if not packet.is_empty() and packet.players.size() == count:
			return packet
		await process_frame
	return {}


func _wait_for_character_ack(client: RefCounted, character_id: int, sequence: int) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(_clients)
		var packet: Dictionary = client.take_packet(GameplayProtocolV1.WORLD_SNAPSHOT)
		for player in packet.get("players", []):
			if int(player.character_id) == character_id and int(player.ack_sequence) >= sequence:
				return packet
		await process_frame
	return {}


func _wait_for_world_count(world: RefCounted, expected_count: int) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(_clients)
		if world.player_count() == expected_count:
			return true
		await process_frame
	return false


func _pump_network(clients: Array) -> void:
	if _server != null and _server.running:
		_server.pump(PUMP_DELTA)
	for client in clients:
		client.pump()


static func _character_occurrences(snapshot: Dictionary, character_id: int) -> int:
	var count := 0
	for player in snapshot.get("players", []):
		if int(player.character_id) == character_id:
			count += 1
	return count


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
