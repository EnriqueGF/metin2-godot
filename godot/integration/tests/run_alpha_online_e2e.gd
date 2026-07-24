extends SceneTree

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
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

const NETWORK_TIMEOUT_FRAMES := 1_500
const PUMP_DELTA_SECONDS := 0.01
const FIXED_DELTA_SECONDS := 0.05
const TEST_ACCOUNTS := [
	{"username": "alpha_test", "password": "alpha-pass-01"},
	{"username": "beta_test", "password": "beta-pass-02"},
]

var _checks := 0
var _failures: Array[String] = []
var _test_root := ""
var _content_root := ""
var _port := 0

var _accounts
var _aggregates
var _collision
var _catalog
var _coordinator
var _server
var _clients: Array = []


func _init() -> void:
	_test_root = "/tmp/metin2-alpha-online-e2e-%d-%d" % [
		OS.get_process_id(),
		Time.get_ticks_usec(),
	]
	_content_root = _argument_value("--content-root=")
	if _content_root.is_empty():
		_content_root = ProjectSettings.globalize_path("res://../generated/maps").simplify_path()
	call_deferred("_run")


func _run() -> void:
	_cleanup_directory(_test_root)
	_check_equal(
		DirAccess.make_dir_recursive_absolute(_test_root),
		OK,
		"isolated E2E data root is created",
	)
	if not _compose_fresh_server():
		_finish()
		return

	var alpha = EnetGameClient.new()
	var beta = EnetGameClient.new()
	_clients = [alpha, beta]
	if not await _connect_clients([alpha, beta]):
		_finish()
		return
	if not await _login_client(alpha, "alpha_test", "alpha-pass-01"):
		_finish()
		return
	if not await _login_client(beta, "beta_test", "beta-pass-02"):
		_finish()
		return

	var alpha_character := await _create_character(alpha, "AlphaHero", 1)
	var beta_character := await _create_character(beta, "BetaHero", 1)
	if alpha_character.is_empty() or beta_character.is_empty():
		_finish()
		return
	var alpha_id := int(alpha_character.character_id)
	var beta_id := int(beta_character.character_id)
	_check(alpha_id != beta_id, "wire-created characters have distinct IDs")

	if not await _select_character(alpha, alpha_id):
		_finish()
		return
	if not await _select_character(beta, beta_id):
		_finish()
		return
	if not await _verify_two_player_wire(alpha, beta, alpha_id, beta_id):
		_finish()
		return
	if not await _exercise_alpha_gameplay(alpha, alpha_id):
		_finish()
		return
	if not await _exercise_death_and_respawn(beta, beta_id):
		_finish()
		return
	if not await _exercise_travel_matrix(alpha, beta, alpha_id, beta_id):
		_finish()
		return

	# Return to the mutated kingdom-one character, then make the final persisted
	# position originate from a real movement packet rather than a fixture seam.
	if not await _select_character(alpha, alpha_id):
		_finish()
		return
	var moved := await _move_to_walkable_neighbor(alpha, alpha_id)
	_check(moved, "final position changes through real move_intent packets")
	var final_snapshot := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_is_character").bind(alpha_id),
	)
	if final_snapshot.is_empty():
		_fail("final private gameplay snapshot arrives")
		_finish()
		return
	var expected_state: Dictionary = final_snapshot.local_state.duplicate(true)
	_check(_item_ids_are_unique(expected_state), "live private state has unique item instance IDs")
	_check(
		int(expected_state.quest_flags["main_quest_lv1.stage"]) == 2,
		"intro quest remains completed before persistence checks",
	)
	_check(expected_state.equipment.weapon != null, "equipped sword remains in private state")

	alpha.close()
	beta.close()
	_check(await _wait_for_world_count(0), "disconnect detaches both players without ghosts")
	var disk_result: Dictionary = _aggregates.load_character(alpha_id, _coordinator.tick)
	_check(disk_result.ok and disk_result.found, "disconnect atomically persists aggregate")
	if disk_result.ok and disk_result.found:
		_check_state_matches_objects(expected_state, disk_result.movement, disk_result.gameplay, "disconnect")
	_check_equal(_aggregate_file_count(), 4, "one aggregate exists per wire-created character")

	# Reconnect against the still-running server first.
	var alpha_reconnected = EnetGameClient.new()
	_clients = [alpha_reconnected]
	_check_equal(
		alpha_reconnected.connect_to_server("127.0.0.1", _port),
		OK,
		"replacement ENet peer starts",
	)
	if not await _wait_clients_connected([alpha_reconnected]):
		_fail("replacement ENet peer connects")
		_finish()
		return
	if not await _login_client(alpha_reconnected, "alpha_test", "alpha-pass-01"):
		_finish()
		return
	var reconnect_roster := await _request_roster(alpha_reconnected)
	_check_equal(reconnect_roster.size(), 3, "reconnect roster has no duplicate characters")
	_check(_roster_ids_are_unique(reconnect_roster), "reconnect roster IDs are unique")
	if not await _select_character(alpha_reconnected, alpha_id):
		_finish()
		return
	var reconnect_snapshot := await _wait_gameplay_snapshot(
		alpha_reconnected,
		Callable(self, "_snapshot_is_character").bind(alpha_id),
	)
	_check(not reconnect_snapshot.is_empty(), "reconnect receives private gameplay state")
	if not reconnect_snapshot.is_empty():
		_check_client_state_equal(expected_state, reconnect_snapshot.local_state, "reconnect")
	_check_equal(_coordinator.player_count(), 1, "reconnect creates one live entity, not a clone")
	alpha_reconnected.close()
	_check(await _wait_for_world_count(0), "replacement disconnect leaves no live clone")

	var first_stop: Dictionary = _server.stop()
	_check(first_stop.ok, "first production gateway stops and saves cleanly")
	_release_server_composition()
	await process_frame

	# Cold composition from the exact same account/aggregate directory.
	if not _compose_fresh_server(_port + 1):
		_finish()
		return
	var after_restart = EnetGameClient.new()
	_clients = [after_restart]
	_check_equal(
		after_restart.connect_to_server("127.0.0.1", _port),
		OK,
		"post-restart ENet peer starts",
	)
	if not await _wait_clients_connected([after_restart]):
		_fail("post-restart ENet peer connects")
		_finish()
		return
	if not await _login_client(after_restart, "alpha_test", "alpha-pass-01"):
		_finish()
		return
	var restart_roster := await _request_roster(after_restart)
	_check_equal(restart_roster.size(), 3, "cold restart roster retains exactly three Alpha characters")
	_check(_roster_ids_are_unique(restart_roster), "cold restart roster IDs remain unique")
	if not await _select_character(after_restart, alpha_id):
		_finish()
		return
	var restart_snapshot := await _wait_gameplay_snapshot(
		after_restart,
		Callable(self, "_snapshot_is_character").bind(alpha_id),
	)
	_check(not restart_snapshot.is_empty(), "cold restart returns gameplay snapshot")
	if not restart_snapshot.is_empty():
		_check_client_state_equal(expected_state, restart_snapshot.local_state, "cold restart")
		_check(_item_ids_are_unique(restart_snapshot.local_state), "cold restart has no duplicated items")
		_check_equal(restart_snapshot.drops.size(), 0, "consumed drop does not reappear after restart")
		_check_static_view_ids_unique(restart_snapshot)
	var restart_movement := await _wait_movement_snapshot(
		after_restart,
		Callable(self, "_movement_has_exact_characters").bind([alpha_id]),
	)
	_check(not restart_movement.is_empty(), "cold restart movement snapshot has one player")
	_check_equal(_coordinator.player_count(), 1, "cold restart has exactly one live aggregate")

	after_restart.close()
	_check(await _wait_for_world_count(0), "final disconnect leaves the restarted world empty")
	_finish()


func _compose_fresh_server(preferred_port: int = 0) -> bool:
	_accounts = JsonFileAccountRepository.new(_test_root.path_join("accounts.json"))
	_check_equal(_accounts.initialize(), OK, "account repository initializes")
	var seed: Dictionary = _accounts.seed_test_accounts(TEST_ACCOUNTS)
	_check(seed.ok, "Alpha/Beta credentials seed idempotently")

	_aggregates = JsonFileCharacterAggregateRepository.new(
		_test_root.path_join("character-aggregates")
	)
	_check_equal(_aggregates.initialize(), OK, "aggregate repository initializes")

	_collision = CollisionRegistry.new()
	_check_equal(_collision.load_all(_content_root), OK, "six real collision maps load")
	_catalog = CityContentCatalog.new()
	_check_equal(_catalog.load_all(_content_root), OK, "six real city-content manifests load")
	if not _failures.is_empty():
		return false

	_coordinator = AuthoritativeGameCoordinator.new(_aggregates)
	_coordinator.set_position_validator(_collision.position_validator())
	var content_result: Dictionary = _coordinator.load_city_content(_catalog)
	_check(content_result.ok, "coordinator accepts audited city content")
	if content_result.ok:
		_check_equal(int(content_result.value.maps), 6, "all six cities are authoritative")
		_check(
			int(content_result.value.mobs) > 0
			and int(content_result.value.materialized_rules) > 0,
			"the real regen rules materialize the canonical fauna"
		)
		var expected_npcs := 0
		var scenario_npc_vnums: Array = [
			GameplayCatalog.NPC_GENERAL_STORE, GameplayCatalog.NPC_CITY_GUARD,
		]
		scenario_npc_vnums.append_array(GameplayCatalog.CITY_SERVICE_NPC_VNUMS)
		scenario_npc_vnums.append_array(GameplayCatalog.CITY_PATROL_NPC_VNUMS)
		for npc_vnum in scenario_npc_vnums:
			for map_id in CityMapRules.MAPS:
				expected_npcs += _catalog.rules_for_vnum(map_id, npc_vnum).size()
		_check_equal(
			int(content_result.value.npcs),
			expected_npcs,
			"every canonical city NPC rule is live",
		)
	if not content_result.ok:
		return false

	_server = EnetGameServer.new(_coordinator, _accounts)
	var first_port := preferred_port if preferred_port > 0 else 26_000 + (OS.get_process_id() % 20_000)
	var started := false
	for offset in range(24):
		var candidate := first_port + offset
		if candidate > 65_535:
			break
		if _server.start(candidate, "127.0.0.1") == OK:
			_port = candidate
			started = true
			break
	_check(started, "production ENet gateway binds loopback")
	return started


func _connect_clients(clients: Array) -> bool:
	for client in clients:
		_check_equal(
			client.connect_to_server("127.0.0.1", _port),
			OK,
			"real ENet client starts",
		)
	if not _failures.is_empty():
		return false
	var connected := await _wait_clients_connected(clients)
	_check(connected, "two real ENet clients connect")
	return connected


func _login_client(client, username: String, password: String) -> bool:
	var send_result: Dictionary = client.send_login(username, password)
	_check(send_result.ok, "%s login request crosses ENet" % username)
	var packet := await _wait_packet(client, SessionProtocolV1.LOGIN_RESPONSE)
	_check(not packet.is_empty() and packet.get("ok", false), "%s authenticates over wire" % username)
	return not packet.is_empty() and packet.get("ok", false)


func _create_character(client, display_name: String, kingdom: int) -> Dictionary:
	var send_result: Dictionary = client.send_character_create(
		display_name,
		SessionProtocolV1.ARCHETYPE_WARRIOR,
		kingdom,
	)
	_check(send_result.ok, "%s creation request crosses ENet" % display_name)
	var packet := await _wait_packet(client, SessionProtocolV1.CHARACTER_CREATE_RESPONSE)
	_check(
		not packet.is_empty() and packet.get("ok", false),
		"%s Warrior is created by production session service" % display_name,
	)
	return packet.get("character", {}) if not packet.is_empty() and packet.get("ok", false) else {}


func _select_character(client, character_id: int) -> bool:
	var send_result: Dictionary = client.send_character_select(character_id)
	_check(send_result.ok, "character %d selection crosses ENet" % character_id)
	var packet := await _wait_packet(client, SessionProtocolV1.CHARACTER_SELECT_RESPONSE)
	var ok: bool = not packet.is_empty() and packet.get("ok", false)
	_check(ok, "character %d joins authoritative aggregate" % character_id)
	if ok:
		_check_equal(int(packet.character_id), character_id, "selection response keeps character identity")
		_check(int(packet.next_gameplay_sequence) > 0, "selection provides gameplay sequence")
	return ok


func _request_roster(client) -> Array:
	var send_result: Dictionary = client.send_character_list()
	_check(send_result.ok, "roster request crosses ENet")
	var packet := await _wait_packet(client, SessionProtocolV1.CHARACTER_LIST_RESPONSE)
	_check(not packet.is_empty() and packet.get("ok", false), "roster response succeeds")
	return packet.get("characters", []) if not packet.is_empty() else []


func _verify_two_player_wire(alpha, beta, alpha_id: int, beta_id: int) -> bool:
	var expected_ids := [alpha_id, beta_id]
	var movement := await _wait_movement_snapshot(
		beta,
		Callable(self, "_movement_has_exact_characters").bind(expected_ids),
	)
	if movement.is_empty():
		_fail("same-map movement snapshot contains both clients")
		return false
	_check_equal(_character_occurrences(movement, alpha_id), 1, "remote Alpha appears exactly once")
	_check_equal(_character_occurrences(movement, beta_id), 1, "local Beta appears exactly once")
	for player in movement.players:
		_check_equal(int(player.map_id), 1, "shared movement snapshot is map-scoped")

	var gameplay := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_is_character").bind(alpha_id),
	)
	if gameplay.is_empty():
		_fail("same-map gameplay snapshot arrives")
		return false
	_check_equal(int(gameplay.map_id), 1, "gameplay view is scoped to City1")
	# El snapshot solo transporta lo VISIBLE (VIEW_RANGE+bonus, config.cpp:103-104):
	# un subconjunto del mapa, nunca entidades de otro mapa.
	var alpha_state = _coordinator.gameplay_world.players[alpha_id]
	var view_limit := GameplayCatalog.VIEW_RANGE + GameplayCatalog.VIEW_BONUS_RANGE
	var visible_mob_mismatches := 0
	for viewed_mob in gameplay.mobs:
		var world_mob: Dictionary = _coordinator.gameplay_world.mobs.get(int(viewed_mob.entity_id), {})
		if world_mob.is_empty() or int(world_mob.map_id) != 1:
			visible_mob_mismatches += 1
			continue
		var offset: Vector2i = world_mob.position - alpha_state.position
		if offset.x * offset.x + offset.y * offset.y > view_limit * view_limit:
			visible_mob_mismatches += 1
	_check_equal(visible_mob_mismatches, 0, "view exposes only map-one mobs inside view range")
	_check(gameplay.mobs.size() > 0, "the fauna around town is visible")
	_check(gameplay.npcs.size() > 0, "the town NPCs in range are visible")
	_check_static_view_ids_unique(gameplay)

	var chat_text := "hola-alpha-e2e"
	_check(alpha.send_chat(chat_text).ok, "chat packet crosses real ENet")
	var alpha_chat := await _wait_packet(alpha, SessionProtocolV1.CHAT_EVENT)
	var beta_chat := await _wait_packet(beta, SessionProtocolV1.CHAT_EVENT)
	_check(not alpha_chat.is_empty() and alpha_chat.message == chat_text, "sender receives map chat")
	_check(not beta_chat.is_empty() and beta_chat.message == chat_text, "same-map peer receives chat")

	var start_position: Vector2i = _coordinator.player_for_character(alpha_id).position
	var axis := _walkable_axis(1, start_position, 6)
	_check(axis != Vector2i.ZERO, "fixture finds a walkable movement direction")
	if axis == Vector2i.ZERO:
		return false
	var movement_sequence := int(alpha.next_input_sequence)
	_check(alpha.send_move(axis.x, axis.y).ok, "move_intent crosses real ENet")
	await _pump_ticks(4)
	_check(alpha.send_move(0, 0).ok, "stop move_intent crosses real ENet")
	var moved_snapshot := await _wait_movement_snapshot(
		beta,
		Callable(self, "_movement_acknowledges").bind(alpha_id, movement_sequence),
	)
	_check(not moved_snapshot.is_empty(), "other peer observes authoritative movement ACK")
	var final_position: Vector2i = _coordinator.player_for_character(alpha_id).position
	_check(final_position != start_position, "server integrates movement instead of client teleport")
	return not moved_snapshot.is_empty()


func _exercise_alpha_gameplay(alpha, alpha_id: int) -> bool:
	var guard := _find_entity(_coordinator.gameplay_world.npcs, 1, GameplayCatalog.NPC_CITY_GUARD)
	var shop := _find_entity(_coordinator.gameplay_world.npcs, 1, GameplayCatalog.NPC_GENERAL_STORE)
	var mob := _find_alive_mob(1)
	_check(not guard.is_empty(), "real map-one guard is available")
	_check(not shop.is_empty(), "real map-one shop is available")
	_check(not mob.is_empty(), "real adapted map-one Wild Dog is available")
	if guard.is_empty() or shop.is_empty() or mob.is_empty():
		return false

	_check(_fixture_place_live(alpha_id, guard.position), "fixture places aggregate by the real guard")
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.QUEST_INTERACT,
		{"npc_entity_id": int(guard.entity_id)},
	):
		return false
	var quest_started := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_quest_stage").bind(1),
	)
	_check(not quest_started.is_empty(), "quest mutation is visible only after wire snapshot")

	# El personaje entra al mundo con la espada inicial YA equipada (create_character),
	# como el arranque armado del cliente original. Para reejercitar la compra +
	# equipado desde una mano libre, primero se desequipa esa espada de arranque.
	var starter_armed := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_weapon_equipped"),
	)
	_check(not starter_armed.is_empty(), "character enters the world with the starter sword equipped")
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.UNEQUIP_ITEM,
		{"equipment_slot": GameplayCatalog.EQUIPMENT_WEAPON},
	):
		return false
	var starter_unequipped := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_weapon_unequipped"),
	)
	_check(not starter_unequipped.is_empty(), "starter sword can be unequipped to a free hand")

	_check(_fixture_place_live(alpha_id, shop.position), "fixture places aggregate by the real shop")
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.SHOP_BUY,
		{
			"npc_entity_id": int(shop.entity_id),
			"item_vnum": GameplayCatalog.ITEM_SWORD_PLUS_0,
			"count": 1,
		},
	):
		return false
	var sword_bought := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_has_inventory_vnum").bind(GameplayCatalog.ITEM_SWORD_PLUS_0),
	)
	if sword_bought.is_empty():
		_fail("shop purchase appears in private snapshot")
		return false
	var sword_slot := _inventory_slot_for_vnum(
		sword_bought.local_state.inventory,
		GameplayCatalog.ITEM_SWORD_PLUS_0,
	)
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.EQUIP_ITEM,
		{"inventory_slot": sword_slot},
	):
		return false
	var equipped := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_weapon_equipped"),
	)
	_check(not equipped.is_empty(), "equip mutation appears in private snapshot")

	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.SHOP_BUY,
		{
			"npc_entity_id": int(shop.entity_id),
			"item_vnum": GameplayCatalog.ITEM_RED_POTION_SMALL,
			"count": 1,
		},
	):
		return false
	var potion_bought := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_has_inventory_vnum").bind(GameplayCatalog.ITEM_RED_POTION_SMALL),
	)
	_check(not potion_bought.is_empty(), "shop potion appears in private snapshot")

	_check(_fixture_place_live(alpha_id, mob.position), "fixture places aggregate by a real Wild Dog")
	# El perro es PASIVO (sin AI_FLAG AGGR): el fixture fija la víctima como haría
	# el aggro por daño (char_battle.cpp:2227) para que la AI real golpee.
	var damaging_mob: Dictionary = _coordinator.gameplay_world.mobs[int(mob.entity_id)]
	damaging_mob.target_character_id = alpha_id
	damaging_mob.next_attack_tick = _coordinator.gameplay_world.tick
	# Let the real mob AI supply damage so use_item has a legitimate precondition.
	var damaged := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_player_is_damaged"),
		120,
	)
	_check(not damaged.is_empty(), "real mob AI damages player before potion use")
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.SELECT_TARGET,
		{"target_entity_id": int(mob.entity_id)},
	):
		return false

	var target_hp := int(mob.hp)
	var mob_pos: Vector2i = mob.position
	var killed_snapshot: Dictionary = {}
	for _attack_index in range(8):
		# Cada golpe del combo EMPUJA al mob; en el juego real el avance del combo acerca
		# al jugador. Aquí se recoloca al jugador junto al mob (empujado) antes de cada
		# golpe para que siga en rango melé (300).
		_fixture_place_live(alpha_id, mob_pos)
		# La víctima viaja EN el comando (dwVID del CG_ATTACK); la selección es UI.
		if not await _gameplay_ok(alpha, GameplayProtocolV1.ATTACK, {"target_entity_id": int(mob.entity_id)}):
			return false
		var attack_snapshot := await _wait_gameplay_snapshot(
			alpha,
			Callable(self, "_snapshot_mob_hp_below").bind(int(mob.entity_id), target_hp),
		)
		if attack_snapshot.is_empty():
			_fail("attack damage appears in gameplay snapshot")
			return false
		var public_mob := _snapshot_entity(attack_snapshot.mobs, int(mob.entity_id))
		target_hp = int(public_mob.hp)
		mob_pos = Vector2i(int(public_mob.position_x), int(public_mob.position_y))
		if not public_mob.alive:
			killed_snapshot = attack_snapshot
			break
		await _pump_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_ATTACK_COOLDOWN_TICKS)
	_check(not killed_snapshot.is_empty(), "wire attacks kill the authoritative Wild Dog")
	if killed_snapshot.is_empty():
		return false
	_check(not killed_snapshot.drops.is_empty(), "mob death produces authoritative drop")
	_check_equal(
		int(killed_snapshot.local_state.quest_flags["main_quest_lv1.stage"]),
		2,
		"Wild Dog kill completes intro quest",
	)
	var drop: Dictionary = killed_snapshot.drops[0]
	var potion_count_before := _inventory_count(
		killed_snapshot.local_state.inventory,
		GameplayCatalog.ITEM_RED_POTION_SMALL,
	)
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.PICKUP_DROP,
		{"drop_entity_id": int(drop.entity_id)},
	):
		return false
	var picked_up := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_pickup_applied").bind(int(drop.entity_id), potion_count_before + 1),
	)
	_check(not picked_up.is_empty(), "pickup mutation appears in private snapshot")
	if picked_up.is_empty():
		return false
	var potion_slot := _inventory_slot_for_vnum(
		picked_up.local_state.inventory,
		GameplayCatalog.ITEM_RED_POTION_SMALL,
	)
	var hp_before := int(picked_up.local_state.hp)
	var count_before_use := _inventory_count(
		picked_up.local_state.inventory,
		GameplayCatalog.ITEM_RED_POTION_SMALL,
	)
	if not await _gameplay_ok(
		alpha,
		GameplayProtocolV1.USE_ITEM,
		{"inventory_slot": potion_slot},
	):
		return false
	var used := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_potion_used").bind(hp_before, count_before_use - 1),
	)
	_check(not used.is_empty(), "use_item heals and consumes exactly one potion over wire")
	return not used.is_empty()


func _exercise_death_and_respawn(beta, beta_id: int) -> bool:
	var mob := _find_alive_mob(1)
	if mob.is_empty():
		await _pump_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_MOB_RESPAWN_TICKS + 1)
		mob = _find_alive_mob(1)
	_check(not mob.is_empty(), "controlled death fixture finds a live real mob")
	if mob.is_empty():
		return false
	_check(_fixture_place_live(beta_id, mob.position), "death fixture places Beta by real mob")
	var beta_state = _coordinator.gameplay_world.players[beta_id]
	beta_state.hp = GameplayCatalog.WILD_DOG_DAMAGE_MIN
	var live_mob: Dictionary = _coordinator.gameplay_world.mobs[int(mob.entity_id)]
	live_mob.target_character_id = beta_id
	live_mob.next_attack_tick = _coordinator.gameplay_world.tick
	_coordinator.gameplay_world.mobs[int(mob.entity_id)] = live_mob
	var dead := await _wait_gameplay_snapshot(
		beta,
		Callable(self, "_snapshot_player_dead"),
		120,
	)
	_check(not dead.is_empty(), "real mob tick produces death state over wire")
	if dead.is_empty():
		return false
	_check(int(dead.local_state.respawn_at_tick) > int(dead.tick), "death snapshot carries future respawn tick")
	await _pump_ticks(GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_RESPAWN_TICKS + 2)
	var respawned := await _wait_gameplay_snapshot(
		beta,
		Callable(self, "_snapshot_player_respawned"),
	)
	_check(not respawned.is_empty(), "authoritative timer respawns Beta over wire")
	if not respawned.is_empty():
		var town: Vector2i = _catalog.town_spawn(1)
		_check_equal(
			Vector2i(respawned.local_state.position_x, respawned.local_state.position_y),
			town,
			"respawn returns to canonical Town",
		)
	return not respawned.is_empty()


func _exercise_travel_matrix(alpha, beta, alpha_id: int, beta_id: int) -> bool:
	_check(_fixture_place_live(alpha_id, _catalog.town_spawn(1)), "travel fixture returns Alpha to Town")
	if not await _travel_round_trip(alpha, 1, 3):
		return false

	# Prove map scoping while Alpha is temporarily in City2 and Beta remains City1.
	if not await _gameplay_ok(alpha, GameplayProtocolV1.TRAVEL, {"destination_map_id": 3}):
		return false
	var alpha_city2 := await _wait_gameplay_snapshot(
		alpha,
		Callable(self, "_snapshot_map_is").bind(3),
	)
	_check(not alpha_city2.is_empty(), "Alpha receives City2-scoped gameplay snapshot")
	var alpha_only := await _wait_movement_snapshot(
		alpha,
		Callable(self, "_movement_has_exact_characters").bind([alpha_id]),
	)
	var beta_only := await _wait_movement_snapshot(
		beta,
		Callable(self, "_movement_has_exact_characters").bind([beta_id]),
	)
	_check(not alpha_only.is_empty() and not beta_only.is_empty(), "cross-map snapshots hide remote players")
	var isolated_message := "solo-city2"
	_check(alpha.send_chat(isolated_message).ok, "cross-map chat fixture sends")
	var alpha_event := await _wait_packet(alpha, SessionProtocolV1.CHAT_EVENT)
	_check(not alpha_event.is_empty() and alpha_event.message == isolated_message, "City2 sender gets local chat")
	await _pump_frames(20)
	var leaked_event: Dictionary = beta.take_packet(SessionProtocolV1.CHAT_EVENT)
	_check(leaked_event.is_empty(), "chat never leaks across maps")
	if not await _gameplay_ok(alpha, GameplayProtocolV1.TRAVEL, {"destination_map_id": 1}):
		return false
	var returned := await _wait_gameplay_snapshot(alpha, Callable(self, "_snapshot_map_is").bind(1))
	_check(not returned.is_empty(), "Alpha returns from City2 through wire travel")

	var chunjo := await _create_character(alpha, "ChunjoHero", 2)
	var jinno := await _create_character(alpha, "JinnoHero", 3)
	if chunjo.is_empty() or jinno.is_empty():
		return false
	if not await _select_character(alpha, int(chunjo.character_id)):
		return false
	if not await _travel_round_trip(alpha, 21, 23):
		return false
	if not await _select_character(alpha, int(jinno.character_id)):
		return false
	if not await _travel_round_trip(alpha, 41, 43):
		return false
	return true


func _travel_round_trip(client, city1: int, city2: int) -> bool:
	var initial := await _wait_gameplay_snapshot(client, Callable(self, "_snapshot_map_is").bind(city1))
	_check(not initial.is_empty(), "travel starts in map %d" % city1)
	if initial.is_empty():
		return false
	if not await _gameplay_ok(client, GameplayProtocolV1.TRAVEL, {"destination_map_id": city2}):
		return false
	var outbound := await _wait_gameplay_snapshot(client, Callable(self, "_snapshot_map_is").bind(city2))
	_check(not outbound.is_empty(), "wire travel reaches map %d" % city2)
	if outbound.is_empty():
		return false
	if not await _gameplay_ok(client, GameplayProtocolV1.TRAVEL, {"destination_map_id": city1}):
		return false
	var inbound := await _wait_gameplay_snapshot(client, Callable(self, "_snapshot_map_is").bind(city1))
	_check(not inbound.is_empty(), "wire travel returns to map %d" % city1)
	return not inbound.is_empty()


func _gameplay_ok(client, command_type: String, fields: Dictionary) -> bool:
	var sequence := int(client.next_gameplay_sequence)
	var command := GameplayProtocolV1.make_command(
		command_type,
		int(client.selected_character_id),
		sequence,
		fields,
	)
	var send_result: Dictionary = client.send_gameplay(command)
	_check(send_result.ok, "%s command crosses ENet" % command_type)
	if not send_result.ok:
		return false
	var response := await _wait_packet(client, GameplayProtocolV1.GAMEPLAY_COMMAND_RESPONSE)
	var correlated := (
		not response.is_empty()
		and int(response.get("request_id", 0)) == int(send_result.request_id)
		and int(response.get("sequence", 0)) == sequence
		and str(response.get("command_type", "")) == command_type
	)
	_check(correlated, "%s ACK is correlated" % command_type)
	_check(correlated and response.get("ok", false), "%s mutation is accepted" % command_type)
	return correlated and response.get("ok", false)


func _move_to_walkable_neighbor(client, character_id: int) -> bool:
	var movement = _coordinator.player_for_character(character_id)
	var origin: Vector2i = movement.position
	var axis := _walkable_axis(movement.map_id, origin, 6)
	if axis == Vector2i.ZERO:
		return false
	if not client.send_move(axis.x, axis.y).ok:
		return false
	await _pump_ticks(5)
	var stop_sequence := int(client.next_input_sequence)
	if not client.send_move(0, 0).ok:
		return false
	var snapshot := await _wait_movement_snapshot(
		client,
		Callable(self, "_movement_acknowledges").bind(character_id, stop_sequence),
	)
	return not snapshot.is_empty() and _coordinator.player_for_character(character_id).position != origin


func _fixture_place_live(character_id: int, position: Vector2i) -> bool:
	var movement = _coordinator.player_for_character(character_id)
	var gameplay = _coordinator.gameplay_world.players.get(character_id)
	if movement == null or gameplay == null:
		return false
	if movement.map_id != gameplay.map_id or not _collision.is_walkable_global(movement.map_id, position):
		return false
	movement.position = position
	movement.move_axis = Vector2.ZERO
	movement.movement_remainder = Vector2.ZERO
	gameplay.position = position
	return true


func _find_entity(collection: Dictionary, map_id: int, vnum: int) -> Dictionary:
	var ids: Array = collection.keys()
	ids.sort()
	for entity_id in ids:
		var entity: Dictionary = collection[entity_id]
		if int(entity.map_id) == map_id and int(entity.vnum) == vnum:
			return entity
	return {}


func _find_alive_mob(map_id: int) -> Dictionary:
	var ids: Array = _coordinator.gameplay_world.mobs.keys()
	ids.sort()
	for entity_id in ids:
		var mob: Dictionary = _coordinator.gameplay_world.mobs[entity_id]
		if int(mob.map_id) == map_id and mob.alive:
			return mob
	return {}


func _walkable_axis(map_id: int, origin: Vector2i, tick_count: int) -> Vector2i:
	for axis in [Vector2i(1000, 0), Vector2i(-1000, 0), Vector2i(0, 1000), Vector2i(0, -1000)]:
		var valid := true
		for tick_index in range(1, tick_count + 1):
			var candidate := origin + Vector2i(
				axis.x / 1000 * 15 * tick_index,
				axis.y / 1000 * 15 * tick_index,
			)
			if not _collision.is_walkable_global(map_id, candidate):
				valid = false
				break
		if valid:
			return axis
	return Vector2i.ZERO


func _wait_clients_connected(clients: Array) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(PUMP_DELTA_SECONDS)
		var all_connected := true
		for client in clients:
			if not client.connected:
				all_connected = false
		if all_connected:
			return true
		await process_frame
	return false


func _wait_packet(client, packet_type: String, max_frames: int = NETWORK_TIMEOUT_FRAMES) -> Dictionary:
	for _frame in range(max_frames):
		_pump_network(PUMP_DELTA_SECONDS)
		var packet: Dictionary = client.take_packet(packet_type)
		if not packet.is_empty():
			return packet
		await process_frame
	return {}


func _wait_gameplay_snapshot(
	client,
	predicate: Callable,
	max_frames: int = NETWORK_TIMEOUT_FRAMES,
) -> Dictionary:
	for _frame in range(max_frames):
		_pump_network(PUMP_DELTA_SECONDS)
		var packet: Dictionary = client.take_packet(GameplayProtocolV1.GAMEPLAY_SNAPSHOT)
		if not packet.is_empty() and (not predicate.is_valid() or predicate.call(packet)):
			return packet
		await process_frame
	return {}


func _wait_movement_snapshot(client, predicate: Callable) -> Dictionary:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(PUMP_DELTA_SECONDS)
		var packet: Dictionary = client.take_packet(MovementProtocolV1.WORLD_SNAPSHOT)
		if not packet.is_empty() and predicate.call(packet):
			return packet
		await process_frame
	return {}


func _wait_for_world_count(expected_count: int) -> bool:
	for _frame in range(NETWORK_TIMEOUT_FRAMES):
		_pump_network(PUMP_DELTA_SECONDS)
		if _coordinator.player_count() == expected_count:
			return true
		await process_frame
	return false


func _pump_ticks(count: int) -> void:
	for _tick_index in range(count):
		_pump_network(FIXED_DELTA_SECONDS)
		await process_frame


func _pump_frames(count: int) -> void:
	for _frame in range(count):
		_pump_network(PUMP_DELTA_SECONDS)
		await process_frame


func _pump_network(delta_seconds: float) -> void:
	if _server != null and _server.running:
		_server.pump(delta_seconds)
	for client in _clients:
		if client != null:
			client.pump()


func _snapshot_is_character(packet: Dictionary, character_id: int) -> bool:
	return int(packet.character_id) == character_id


func _snapshot_map_is(packet: Dictionary, map_id: int) -> bool:
	return int(packet.map_id) == map_id and int(packet.local_state.map_id) == map_id


func _snapshot_quest_stage(packet: Dictionary, stage: int) -> bool:
	return int(packet.local_state.quest_flags["main_quest_lv1.stage"]) == stage


func _snapshot_has_inventory_vnum(packet: Dictionary, vnum: int) -> bool:
	return _inventory_slot_for_vnum(packet.local_state.inventory, vnum) >= 0


func _snapshot_weapon_equipped(packet: Dictionary) -> bool:
	var weapon: Variant = packet.local_state.equipment.weapon
	return weapon != null and int(weapon.vnum) == GameplayCatalog.ITEM_SWORD_PLUS_0


func _snapshot_weapon_unequipped(packet: Dictionary) -> bool:
	return packet.local_state.equipment.weapon == null


func _snapshot_player_is_damaged(packet: Dictionary) -> bool:
	return int(packet.local_state.hp) > 0 and int(packet.local_state.hp) < int(packet.local_state.max_hp)


func _snapshot_player_dead(packet: Dictionary) -> bool:
	return packet.local_state.is_dead and int(packet.local_state.hp) == 0


func _snapshot_player_respawned(packet: Dictionary) -> bool:
	return (
		not packet.local_state.is_dead
		and int(packet.local_state.hp) == int(packet.local_state.max_hp)
		and int(packet.local_state.respawn_at_tick) == 0
	)


func _snapshot_mob_hp_below(packet: Dictionary, entity_id: int, previous_hp: int) -> bool:
	var mob := _snapshot_entity(packet.mobs, entity_id)
	return not mob.is_empty() and int(mob.hp) < previous_hp


func _snapshot_pickup_applied(packet: Dictionary, drop_id: int, expected_count: int) -> bool:
	return (
		_snapshot_entity(packet.drops, drop_id).is_empty()
		and _inventory_count(packet.local_state.inventory, GameplayCatalog.ITEM_RED_POTION_SMALL) == expected_count
	)


func _snapshot_potion_used(packet: Dictionary, hp_before: int, expected_count: int) -> bool:
	return (
		int(packet.local_state.hp) > hp_before
		and _inventory_count(packet.local_state.inventory, GameplayCatalog.ITEM_RED_POTION_SMALL) == expected_count
	)


func _movement_has_exact_characters(packet: Dictionary, expected_ids: Array) -> bool:
	if packet.players.size() != expected_ids.size():
		return false
	for character_id in expected_ids:
		if _character_occurrences(packet, int(character_id)) != 1:
			return false
	return true


func _movement_acknowledges(packet: Dictionary, character_id: int, sequence: int) -> bool:
	for player in packet.players:
		if int(player.character_id) == character_id and int(player.ack_sequence) >= sequence:
			return true
	return false


func _snapshot_entity(values: Array, entity_id: int) -> Dictionary:
	for value in values:
		if int(value.entity_id) == entity_id:
			return value
	return {}


func _inventory_slot_for_vnum(inventory: Array, vnum: int) -> int:
	for slot_index in range(inventory.size()):
		var entry: Variant = inventory[slot_index]
		if entry != null and int(entry.vnum) == vnum:
			return slot_index
	return -1


func _inventory_count(inventory: Array, vnum: int) -> int:
	var count := 0
	for entry in inventory:
		if entry != null and int(entry.vnum) == vnum:
			count += int(entry.count)
	return count


func _character_occurrences(snapshot: Dictionary, character_id: int) -> int:
	var count := 0
	for player in snapshot.get("players", []):
		if int(player.character_id) == character_id:
			count += 1
	return count


func _entity_count_for_map(collection: Dictionary, map_id: int) -> int:
	var count := 0
	for entity in collection.values():
		if int(entity.map_id) == map_id:
			count += 1
	return count


func _item_ids_are_unique(state: Dictionary) -> bool:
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


func _roster_ids_are_unique(roster: Array) -> bool:
	var ids := {}
	for character in roster:
		var character_id := int(character.character_id)
		if ids.has(character_id):
			return false
		ids[character_id] = true
	return true


func _check_static_view_ids_unique(snapshot: Dictionary) -> void:
	var ids := {}
	for collection_name in ["mobs", "npcs", "drops"]:
		for entity in snapshot[collection_name]:
			var entity_id := int(entity.entity_id)
			_check(not ids.has(entity_id), "view entity ID %d is unique" % entity_id)
			ids[entity_id] = true


func _check_state_matches_objects(
	expected: Dictionary,
	movement,
	gameplay,
	label: String,
) -> void:
	_check_equal(movement.map_id, int(expected.map_id), "%s persists movement map" % label)
	_check_equal(movement.position.x, int(expected.position_x), "%s persists movement X" % label)
	_check_equal(movement.position.y, int(expected.position_y), "%s persists movement Y" % label)
	_check_equal(gameplay.map_id, int(expected.map_id), "%s persists gameplay map" % label)
	_check_equal(gameplay.position.x, int(expected.position_x), "%s persists gameplay X" % label)
	_check_equal(gameplay.position.y, int(expected.position_y), "%s persists gameplay Y" % label)
	_check_equal(gameplay.inventory, expected.inventory, "%s persists inventory" % label)
	_check_equal(gameplay.equipment, expected.equipment, "%s persists equipment" % label)
	_check_equal(gameplay.gold, int(expected.gold), "%s persists gold" % label)
	_check_equal(gameplay.quest_flags, expected.quest_flags, "%s persists quest flags" % label)


func _check_client_state_equal(expected: Dictionary, actual: Dictionary, label: String) -> void:
	for field in ["map_id", "position_x", "position_y", "gold"]:
		_check_equal(actual[field], expected[field], "%s preserves %s" % [label, field])
	_check_equal(actual.inventory, expected.inventory, "%s preserves inventory" % label)
	_check_equal(actual.equipment, expected.equipment, "%s preserves equipment" % label)
	_check_equal(actual.quest_flags, expected.quest_flags, "%s preserves quest flags" % label)


func _aggregate_file_count() -> int:
	var directory := DirAccess.open(_test_root.path_join("character-aggregates"))
	if directory == null:
		return 0
	var count := 0
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if not directory.current_is_dir() and entry.begins_with("character_") and entry.ends_with(".json"):
			count += 1
		entry = directory.get_next()
	directory.list_dir_end()
	return count


func _release_server_composition() -> void:
	_server = null
	_coordinator = null
	_collision = null
	_catalog = null
	_aggregates = null
	_accounts = null
	_clients.clear()


func _finish() -> void:
	for client in _clients:
		if client != null:
			client.close()
	if _server != null and _server.running:
		var stop_result: Dictionary = _server.stop()
		_check(stop_result.ok, "final production gateway stop succeeds")
	var metrics: Dictionary = _server.autosave_metrics() if _server != null else {}
	if _server != null:
		_check_equal(_server.disconnect_persistence_failures, 0, "no disconnect persistence failures")
		_check_equal(_server.rejected_packets, 0, "production gateway rejects no valid E2E packet")
	_cleanup_directory(_test_root)
	if _failures.is_empty():
		var metin_total := 0
		for mob in _coordinator.gameplay_world.mobs.values():
			if GameplayCatalog.is_metin_stone(int(mob.vnum)):
				metin_total += 1
		print(
			"METIN2_ALPHA_ONLINE_E2E_OK checks=%d maps=6 mobs=%d metins=%d npcs=%d autosaves=%s"
			% [
				_checks,
				int(_coordinator.gameplay_world.mobs.size()) - metin_total,
				metin_total,
				int(_coordinator.gameplay_world.npcs.size()),
				metrics.get("successes", 0),
			]
		)
		quit(0)
		return
	for failure in _failures:
		push_error("ALPHA_ONLINE_E2E_FAILURE: %s" % failure)
	print("METIN2_ALPHA_ONLINE_E2E_FAILED checks=%d failures=%d" % [_checks, _failures.size()])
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
	if path.is_empty() or not path.begins_with("/tmp/metin2-alpha-online-e2e-"):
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
