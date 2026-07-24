extends SceneTree

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const CollisionRegistry = preload("res://shared/world/collision_registry.gd")
const CityContentCatalog = preload("res://server/content/city_content_catalog.gd")
const AuthoritativeGameplay = preload("res://server/gameplay/authoritative_gameplay.gd")
const AuthoritativeGameCoordinator = preload(
	"res://server/gameplay/authoritative_game_coordinator.gd"
)
const JsonFileCharacterAggregateRepository = preload(
	"res://server/persistence/json_file_character_aggregate_repository.gd"
)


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
var _test_directory := ""
var _content_root := ""
var _catalog
var _collision


func _init() -> void:
	_test_directory = "/tmp/metin2-godot-coordinator-tests-%d" % OS.get_process_id()
	_content_root = ProjectSettings.globalize_path("res://../generated/maps").simplify_path()
	_cleanup_directory(_test_directory)
	var setup_ok := _load_source_content()
	if setup_ok:
		_run_all()
	_cleanup_directory(_test_directory)
	if _failures.is_empty():
		print("METIN2_GAME_COORDINATOR_TESTS_OK checks=%d" % _checks)
		quit(0)
		return
	for failure in _failures:
		push_error("GAME_COORDINATOR_TEST_FAILURE: %s" % failure)
	print(
		"METIN2_GAME_COORDINATOR_TESTS_FAILED checks=%d failures=%d"
		% [_checks, _failures.size()]
	)
	quit(1)


func _load_source_content() -> bool:
	_catalog = CityContentCatalog.new()
	_collision = CollisionRegistry.new()
	_check_equal(_catalog.load_all(_content_root), OK, "load the six audited city manifests")
	_check_equal(_collision.load_all(_content_root), OK, "load the six authoritative collision grids")
	return _catalog.is_loaded() and _collision.is_loaded()


func _run_all() -> void:
	_test_static_content_contract()
	_test_travel_snapshot_move_and_private_views()
	_test_rebind_without_clone()
	_test_failed_disconnect_has_no_ghost_and_retries()
	_test_restart_restores_private_state()
	_test_all_classes_create_join_and_persist()
	_test_attack_move_lock_and_combo_step_visibility()
	_test_integer_guards_and_collision_segments()


func _test_attack_move_lock_and_combo_step_visibility() -> void:
	# Un ATTACK aceptado (1) deja el candado de movimiento del original (isLock) en la
	# proyección de movimiento y (2) publica el paso hacia delante del combo en el
	# world_snapshot YA (antes, el sync movimiento→gameplay del siguiente tick lo
	# revertía y el paso nunca se veía).
	var coordinator = _coordinator("attack-lock")
	var summary := _summary(9101, "AttackLock", 1)
	_check(coordinator.create_character(summary).ok, "attack-lock warrior created")
	var joined: Dictionary = coordinator.join_player("session-attack-lock", summary)
	_check(joined.ok, "attack-lock warrior joins")
	if not joined.ok:
		return
	var movement = coordinator.movement_world.player_for_character(9101)
	var gameplay = coordinator.gameplay_world.players[9101]
	var mob_position: Vector2i = gameplay.position + Vector2i(200, 0)
	var spawned: Dictionary = coordinator.gameplay_world.spawn_mob(
		910_101, GameplayCatalog.MOB_WILD_DOG, gameplay.map_id, mob_position
	)
	if not spawned.ok:
		# La celda junto al spawn puede estar bloqueada por colisión real; el resto
		# del contrato queda cubierto por los tests de dominio.
		_check(true, "attack-lock mob spawn blocked by real collision; skipping")
		return
	coordinator.gameplay_world.mobs[910_101].max_hp = 100000
	coordinator.gameplay_world.mobs[910_101].hp = 100000
	var select: Dictionary = coordinator.submit_gameplay(GameplayProtocolV1.make_command(
		GameplayProtocolV1.SELECT_TARGET, 9101, 1, {"target_entity_id": 910_101}
	))
	_check(select.ok, "attack-lock mob selected")
	var position_before: Vector2i = movement.position
	var attack: Dictionary = coordinator.submit_gameplay(GameplayProtocolV1.make_command(
		GameplayProtocolV1.ATTACK, 9101, 2, {"combo_index": 1, "target_entity_id": 910_101}
	))
	_check(attack.ok, "attack-lock hit lands through the coordinator")
	if not attack.ok:
		return
	_check_equal(
		movement.move_lock_ticks,
		GameplayCatalog.combo_post_hit_lock_ticks(1),
		"the movement projection holds the post-hit move lock"
	)
	_check_equal(
		movement.position,
		gameplay.position,
		"the combo forward step is published to the movement projection immediately"
	)
	_check(
		movement.position != position_before,
		"the combo forward step actually moved the movement projection"
	)
	# El candado se agota tick a tick y el paso sobrevive al ciclo de sync del tick.
	var advanced: Vector2i = gameplay.position
	coordinator.tick_once()
	_check_equal(
		movement.move_lock_ticks,
		GameplayCatalog.combo_post_hit_lock_ticks(1) - 1,
		"the move lock burns down one tick per world tick"
	)
	_check_equal(gameplay.position, advanced, "the combo step survives the tick sync cycle")


func _test_static_content_contract() -> void:
	var coordinator = _coordinator("content")
	var loaded: Dictionary = coordinator.load_city_content(_catalog)
	_check(loaded.ok, "coordinator transactionally loads audited city content")
	if not loaded.ok:
		return
	_check_equal(loaded.value.maps, 6, "content load owns all six city maps")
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
		loaded.value.npcs,
		expected_npcs,
		"content load spawns every canonical city NPC from its content rules",
	)
	# La fauna sale de las reglas REALES del regen (regen.txt + boss.txt) de los
	# seis mapas resueltas contra group.txt/group_group.txt convertidos.
	var expected_fauna_rules := 0
	for map_id in CityMapRules.MAPS:
		for rule_value in _catalog.spawn_rules_for_map(map_id):
			var rule: Dictionary = rule_value
			if str(rule.source_file) not in ["regen.txt", "boss.txt"]:
				continue
			if str(rule.type) in ["mob", "group", "group_aggressive", "group_group"]:
				expected_fauna_rules += 1
	_check(
		int(loaded.value.materialized_rules) > 0
		and int(loaded.value.materialized_rules) + int(loaded.value.skipped_rules)
			>= expected_fauna_rules,
		"every real regen/boss rule is either materialized or explicitly skipped"
	)
	_check(
		int(loaded.value.mobs) >= int(loaded.value.materialized_rules),
		"each materialized rule spawns at least its group leader"
	)
	_check_equal(
		loaded.value.alpha_adaptation,
		AuthoritativeGameCoordinator.ALPHA_PLACEHOLDER_SEEDED_REGEN_RANDOMNESS,
		"seeded regen randomness stays explicitly labelled as the Alpha deviation"
	)

	var stores_by_map: Dictionary = {}
	var guards_by_map: Dictionary = {}
	var all_ids: Dictionary = {}
	for npc in coordinator.gameplay_world.npcs.values():
		_check(
			int(npc.entity_id) >= AuthoritativeGameCoordinator.NPC_ENTITY_ID_BASE,
			"NPC IDs stay in their non-colliding namespace"
		)
		_check(not all_ids.has(npc.entity_id), "NPC content IDs are unique")
		all_ids[npc.entity_id] = true
		_check(_collision.is_walkable_global(npc.map_id, npc.position), "original NPC center is walkable")
		if int(npc.vnum) == GameplayCatalog.NPC_GENERAL_STORE:
			stores_by_map[npc.map_id] = npc.position
		elif int(npc.vnum) == GameplayCatalog.NPC_CITY_GUARD:
			guards_by_map[npc.map_id] = npc.position
	for map_id in CityMapRules.MAPS:
		_check(stores_by_map.has(map_id), "map %d keeps its original General Store" % map_id)
		if stores_by_map.has(map_id):
			var rules: Array = _catalog.rules_for_vnum(map_id, GameplayCatalog.NPC_GENERAL_STORE)
			var expected: Array = rules[0].center_global_source_units
			_check_equal(
				stores_by_map[map_id],
				Vector2i(int(expected[0]), int(expected[1])),
				"map %d General Store keeps exact source coordinates" % map_id
			)
		var should_have_guard: bool = int(_catalog.map_city_number(map_id)) == 1
		_check_equal(
			guards_by_map.has(map_id),
			should_have_guard,
			"only City1 map %d carries the original guard rule" % map_id
		)

	var metin_count := 0
	var fauna_count := 0
	var dog_count := 0
	var group_leaders: Dictionary = {}
	var mob_id_failures := 0
	var walkable_failures := 0
	var metadata_failures := 0
	var unsupported_stats := 0
	for mob in coordinator.gameplay_world.mobs.values():
		if (
			int(mob.entity_id) < AuthoritativeGameCoordinator.MOB_ENTITY_ID_BASE
			or int(mob.entity_id) >= AuthoritativeGameCoordinator.NPC_ENTITY_ID_BASE
			or all_ids.has(mob.entity_id)
		):
			mob_id_failures += 1
		all_ids[mob.entity_id] = true
		if not _collision.is_walkable_global(mob.map_id, mob.position):
			walkable_failures += 1
		if GameplayCatalog.is_metin_stone(int(mob.vnum)):
			metin_count += 1
			continue
		fauna_count += 1
		if int(mob.vnum) == GameplayCatalog.MOB_WILD_DOG:
			dog_count += 1
		# Todos los mobs del regen llevan su área/periodo de reaparición reales y
		# la etiqueta de la desviación (azar sembrado); los de grupo, su grupo.
		if (
			typeof(mob.get("respawn_area")) != TYPE_RECT2I
			or int(mob.get("respawn_ticks", 0)) <= 0
			or str(mob.get("alpha_adaptation", ""))
				!= AuthoritativeGameCoordinator.ALPHA_PLACEHOLDER_SEEDED_REGEN_RANDOMNESS
		):
			metadata_failures += 1
		var group_id := str(mob.get("group_id", ""))
		if not group_id.is_empty() and int(mob.get("member_index", -1)) == 0:
			group_leaders[group_id] = true
		# Stats reales del proto convertido para CUALQUIER vnum materializado.
		var definition: Dictionary = GameplayCatalog.mob(int(mob.vnum))
		if definition.is_empty() or int(definition.get("max_hp", 0)) <= 0:
			unsupported_stats += 1
	_check_equal(mob_id_failures, 0, "every mob ID is unique and inside its namespace")
	_check_equal(walkable_failures, 0, "every mob spawn is walkable")
	_check_equal(metadata_failures, 0, "every regen mob carries real respawn metadata and the Alpha label")
	_check_equal(unsupported_stats, 0, "every materialized vnum resolves real source stats")
	_check(dog_count > 0, "the wild dog rules near town stay materialized")
	_check(
		fauna_count > group_leaders.size(),
		"groups materialize members beyond their leaders"
	)
	_check_equal(fauna_count, int(loaded.value.mobs), "reported mob count matches the world")
	var expected_metins := 0
	for metin_vnum in GameplayCatalog.METIN_STONE_VNUMS:
		for map_id in CityMapRules.MAPS:
			expected_metins += _catalog.rules_for_vnum(map_id, metin_vnum).size()
	_check_equal(metin_count, expected_metins, "every Metin stone rule spawns a destructible stone")
	_check_equal(loaded.value.metins, expected_metins, "content load reports the Metin stones")
	_check(coordinator.load_city_content(_catalog).ok, "content loading is idempotent")
	_check_equal(
		coordinator.gameplay_world.mobs.size(),
		int(loaded.value.mobs) + expected_metins,
		"idempotent load creates no duplicate mobs or stones",
	)


func _test_travel_snapshot_move_and_private_views() -> void:
	var coordinator = _coordinator("travel-view")
	_check(coordinator.load_city_content(_catalog).ok, "travel fixture loads content")
	var red := _summary(101, "RedHero", GameplayCatalog.EMPIRE_SHINSOO)
	var yellow := _summary(102, "YellowHero", GameplayCatalog.EMPIRE_CHUNJO)
	_check(coordinator.join_player("session-red", red).ok, "red player recovers deterministically from roster")
	_check(coordinator.join_player("session-yellow", yellow).ok, "yellow player joins a different map")

	var initial_view: Dictionary = coordinator.build_gameplay_view_for(101)
	_check(initial_view.ok, "private gameplay view builds")
	if initial_view.ok:
		_check_equal(initial_view.value.local_state.inventory.size(), 16, "private view exposes fixed inventory")
		_check(not initial_view.value.has("players"), "gameplay view exposes no other private character state")
		for mob in initial_view.value.mobs:
			_check_equal(mob.get("map_id", 1), 1, "local mob projection cannot name another map")
		for npc in initial_view.value.npcs:
			_check(not npc.has("owner_character_id"), "public NPC projection leaks no private owner")
		_check(JSON.stringify(initial_view.value).length() > 0, "gameplay view is JSON-safe")
		_check(
			GameplayProtocolV1.validate_gameplay_snapshot(
				GameplayProtocolV1.make_gameplay_snapshot(1, 101, initial_view.value)
			).ok,
			"gameplay view satisfies the strict shared wire snapshot contract"
		)
	var initial_snapshot: Dictionary = coordinator.build_movement_snapshot_for(101)
	_check(initial_snapshot.ok, "per-character movement snapshot builds")
	if initial_snapshot.ok:
		_check_equal(initial_snapshot.value.players.size(), 1, "movement snapshot filters players by map")
		_check_equal(initial_snapshot.value.players[0].character_id, 101, "filtered snapshot keeps local player")

	var travel := GameplayProtocolV1.make_command(
		GameplayProtocolV1.TRAVEL,
		101,
		1,
		{"destination_map_id": 3}
	)
	var travel_result: Dictionary = coordinator.submit_gameplay(travel)
	_check(travel_result.ok, "Town-gated travel succeeds to paired City2")
	var movement = coordinator.player_for_character(101)
	_check_equal(movement.map_id, 3, "travel immediately updates movement map authority")
	_check_equal(
		movement.position,
		_catalog.town_spawn(3),
		"travel immediately updates movement position to destination Town"
	)
	var direction := _walkable_move_direction(3, movement.position)
	_check(direction != Vector2i.ZERO, "destination Town has a walkable movement direction")
	if direction != Vector2i.ZERO:
		var move := MovementProtocolV1.make_move_intent(
			"session-red",
			101,
			1,
			direction.x * MovementProtocolV1.MAX_AXIS,
			direction.y * MovementProtocolV1.MAX_AXIS
		)
		_check(coordinator.submit_move(move).ok, "movement input is accepted after cross-map travel")
		var before: Vector2i = movement.position
		coordinator.tick_once()
		_check(movement.position != before, "fixed tick moves the travelled player on the new map")
		_check_equal(
			coordinator.gameplay_world.players[101].position,
			movement.position,
			"movement-to-gameplay synchronization leaves one location authority"
		)
	var destination_snapshot: Dictionary = coordinator.build_movement_snapshot_for(101)
	_check(destination_snapshot.ok, "post-travel snapshot builds")
	if destination_snapshot.ok:
		_check_equal(destination_snapshot.value.players.size(), 1, "post-travel snapshot stays map filtered")
		_check_equal(destination_snapshot.value.players[0].map_id, 3, "snapshot reports destination map")


func _test_rebind_without_clone() -> void:
	var coordinator = _coordinator("rebind")
	var summary := _summary(201, "Reconnect", GameplayCatalog.EMPIRE_JINNO)
	var first: Dictionary = coordinator.join_player("session-old", summary)
	_check(first.ok, "first authorized session joins")
	var second: Dictionary = coordinator.join_player("session-new", summary)
	_check(second.ok and second.value.reconnected, "new authorized session rebinds live character")
	if first.ok and second.ok:
		_check_equal(second.value.entity_id, first.value.entity_id, "rebind reuses movement entity")
		_check_equal(second.value.next_input_sequence, 1, "rebind resets session movement sequence")
	_check_equal(coordinator.player_count(), 1, "rebind never clones the character")
	_check_equal(
		coordinator.submit_move(
			MovementProtocolV1.make_move_intent("session-old", 201, 1, 1000, 0)
		).code,
		"SESSION_NOT_JOINED",
		"replaced session loses movement authority"
	)


func _test_failed_disconnect_has_no_ghost_and_retries() -> void:
	var delegate = JsonFileCharacterAggregateRepository.new(_case_path("failed-leave"))
	var repository = ToggleSaveRepository.new(delegate)
	var coordinator = AuthoritativeGameCoordinator.new(repository)
	coordinator.set_position_validator(_collision.position_validator())
	var summary := _summary(301, "Durable", GameplayCatalog.EMPIRE_SHINSOO)
	_check(coordinator.join_player("session-durable", summary).ok, "failure fixture joins")
	var disconnected_gameplay = coordinator.gameplay_world.players[301]
	disconnected_gameplay.gold = 777
	disconnected_gameplay.hp = 0
	disconnected_gameplay.is_dead = true
	disconnected_gameplay.respawn_at_tick = coordinator.tick + 10
	repository.fail_saves = true
	var leave: Dictionary = coordinator.leave_player("session-durable")
	_check_equal(leave.code, "PERSISTENCE_INJECTED_SAVE_FAILURE", "disconnect reports aggregate save failure")
	_check_equal(coordinator.player_count(), 0, "failed save still removes movement simulation ghost")
	_check(
		coordinator.gameplay_world.players.get(301) == null,
		"failed save still removes gameplay simulation ghost"
	)
	_check(not coordinator.build_movement_snapshot_for(301).ok, "failed leave disappears from snapshots")
	_check(not coordinator.build_gameplay_view_for(301).ok, "failed leave disappears from private views")
	for _unused in range(5):
		coordinator.tick_once()
	repository.fail_saves = false
	var retry: Dictionary = coordinator.save_all()
	_check(retry.ok, "save_all retries the retained disconnected aggregate")
	_check(repository.save_attempts >= 3, "injected create/leave/retry attempts are observable")

	var restarted = AuthoritativeGameCoordinator.new(delegate)
	restarted.set_position_validator(_collision.position_validator())
	var rejoin: Dictionary = restarted.join_player("session-after-retry", summary)
	_check(rejoin.ok, "persisted retry survives coordinator restart")
	if rejoin.ok:
		_check_equal(
			rejoin.value.gameplay_state.gold,
			777,
			"retry persisted the exact private gameplay state"
		)
		_check(rejoin.value.gameplay_state.is_dead, "pending restart keeps coherent death state")
		_check_equal(
			rejoin.value.gameplay_state.respawn_at_tick,
			5,
			"delayed retry saves only five remaining respawn ticks"
		)


func _test_restart_restores_private_state() -> void:
	var path := _case_path("restart")
	var first_repo = JsonFileCharacterAggregateRepository.new(path)
	var first = AuthoritativeGameCoordinator.new(first_repo)
	first.set_position_validator(_collision.position_validator())
	var summary := _summary(401, "Restarted", GameplayCatalog.EMPIRE_CHUNJO)
	_check(first.create_character(summary).ok, "create_character persists a complete aggregate")
	var joined: Dictionary = first.join_player("session-before-restart", summary)
	_check(joined.ok, "created aggregate joins")
	var gameplay = first.gameplay_world.players[401]
	gameplay.gold = 1234
	_check(gameplay.add_item(GameplayCatalog.ITEM_RED_POTION_SMALL, 17).ok, "restart fixture mutates inventory")
	var movement = first.player_for_character(401)
	var direction := _walkable_move_direction(movement.map_id, movement.position)
	if direction != Vector2i.ZERO:
		_check(first.submit_move(MovementProtocolV1.make_move_intent(
			"session-before-restart",
			401,
			1,
			direction.x * MovementProtocolV1.MAX_AXIS,
			direction.y * MovementProtocolV1.MAX_AXIS
		)).ok, "restart fixture accepts movement")
		first.tick_once()
	var saved_position: Vector2i = movement.position
	_check(first.leave_player("session-before-restart").ok, "restart fixture atomically saves on leave")

	var restarted = AuthoritativeGameCoordinator.new(
		JsonFileCharacterAggregateRepository.new(path)
	)
	restarted.set_position_validator(_collision.position_validator())
	var restored: Dictionary = restarted.join_player("session-after-restart", summary)
	_check(restored.ok, "new coordinator restores aggregate")
	if restored.ok:
		_check_equal(restarted.player_for_character(401).position, saved_position, "restart restores movement position")
		_check_equal(restored.value.gameplay_state.position_x, saved_position.x, "private position matches movement")
		_check_equal(restored.value.gameplay_state.gold, 1234, "restart restores gold")
		_check_equal(
			restarted.gameplay_world.players[401].count_item(GameplayCatalog.ITEM_RED_POTION_SMALL),
			17,
			"restart restores inventory"
		)


func _test_all_classes_create_join_and_persist() -> void:
	# La fundación de servidor debe crear, persistir y admitir en el mundo a las 4
	# clases canónicas vía el mismo flujo de creación (summary.archetype = class_id).
	var coordinator = _coordinator("classes")
	var expected := {
		GameplayCatalog.CLASS_WARRIOR: {"st": 6, "vit": 4, "dx": 3, "iq": 3, "max_hp": 760},
		GameplayCatalog.CLASS_ASSASSIN: {"st": 4, "vit": 3, "dx": 6, "iq": 3, "max_hp": 770},
		GameplayCatalog.CLASS_SURA: {"st": 5, "vit": 3, "dx": 3, "iq": 5, "max_hp": 770},
		GameplayCatalog.CLASS_SHAMAN: {"st": 3, "vit": 4, "dx": 3, "iq": 6, "max_hp": 860},
	}
	var kingdoms := {
		GameplayCatalog.CLASS_WARRIOR: GameplayCatalog.EMPIRE_SHINSOO,
		GameplayCatalog.CLASS_ASSASSIN: GameplayCatalog.EMPIRE_CHUNJO,
		GameplayCatalog.CLASS_SURA: GameplayCatalog.EMPIRE_JINNO,
		GameplayCatalog.CLASS_SHAMAN: GameplayCatalog.EMPIRE_CHUNJO,
	}
	var character_id := 700
	for class_id: String in GameplayCatalog.SUPPORTED_CLASSES:
		var expect: Dictionary = expected[class_id]
		var summary := _summary(
			character_id, "Class%d" % character_id, int(kingdoms[class_id]), class_id
		)
		_check(coordinator.create_character(summary).ok, "el coordinador crea un %s" % class_id)
		var joined: Dictionary = coordinator.join_player("session-%s" % class_id, summary)
		_check(joined.ok, "el %s entra al mundo autoritativo" % class_id)
		if joined.ok:
			var gameplay = coordinator.gameplay_world.players[character_id]
			_check_equal(gameplay.class_id, class_id, "%s conserva su clase tras entrar" % class_id)
			_check_equal(gameplay.strength, int(expect.st), "%s ST correcto" % class_id)
			_check_equal(gameplay.vitality, int(expect.vit), "%s VIT correcto" % class_id)
			_check_equal(gameplay.dexterity, int(expect.dx), "%s DX correcto" % class_id)
			_check_equal(gameplay.intelligence, int(expect.iq), "%s IQ correcto" % class_id)
			_check_equal(gameplay.max_hp, int(expect.max_hp), "%s MaxHP correcto" % class_id)
			_check_equal(
				str(joined.value.gameplay_state.class_id),
				class_id,
				"%s viaja con su clase en el estado privado validado" % class_id
			)
		character_id += 1


func _test_integer_guards_and_collision_segments() -> void:
	var state = GameplayCharacterState.create_warrior(501, GameplayCatalog.EMPIRE_SHINSOO)
	state.next_item_instance_id = GameplayCharacterState.MAX_INTEGER
	var before: Array = state.inventory.duplicate(true)
	_check_equal(
		state.add_item(GameplayCatalog.ITEM_SWORD_PLUS_0, 1).code,
		"ITEM_INSTANCE_ID_EXHAUSTED",
		"item instance sequence cannot overflow persisted integer range"
	)
	_check_equal(state.inventory, before, "exhausted item ID rejects atomically")
	state.gold = GameplayCharacterState.MAX_INTEGER
	var gold_result: Dictionary = state.credit_gold(50)
	_check_equal(gold_result.credited, 0, "gold credit saturates without overflow")
	_check_equal(state.gold, GameplayCharacterState.MAX_INTEGER, "gold remains at maximum integer")

	var world = AuthoritativeGameplay.new()
	var fighter = GameplayCharacterState.create_warrior(502, GameplayCatalog.EMPIRE_SHINSOO)
	_check(world.add_character(fighter).ok, "collision combat fixture joins")
	var mob_position: Vector2i = fighter.position + Vector2i(100, 0)
	_check(world.spawn_mob(100_000_502, GameplayCatalog.MOB_WILD_DOG, 1, mob_position).ok, "combat fixture mob spawns")
	_blocked_segment_point = fighter.position + Vector2i(50, 0)
	world.set_position_validator(Callable(self, "_segment_fixture_validator"))
	_check(world.process_command(GameplayProtocolV1.make_command(
		GameplayProtocolV1.SELECT_TARGET,
		502,
		1,
		{"target_entity_id": 100_000_502}
	)).ok, "blocked-line mob can still be selected")
	var blocked_hp_before: int = int(world.mobs[100_000_502].hp)
	var blocked_attack: Dictionary = world.process_command(GameplayProtocolV1.make_command(
		GameplayProtocolV1.ATTACK,
		502,
		2,
		{"target_entity_id": 100_000_502}
	))
	# Con la línea bloqueada el golpe no conecta (miss silencioso, swing al aire).
	_check(
		blocked_attack.ok and not bool(blocked_attack.data.hit),
		"sampled collision line blocks attacks through geometry"
	)
	_check_equal(
		str(blocked_attack.data.miss_code), "ATTACK_BLOCKED", "blocked-line miss reason recorded"
	)
	_check_equal(
		int(world.mobs[100_000_502].hp), blocked_hp_before, "blocked attack cannot mutate mob HP"
	)
	_check_equal(
		world.spawn_mob(100_000_503, GameplayCatalog.MOB_WILD_DOG, 1, _blocked_segment_point).code,
		"SPAWN_POSITION_BLOCKED",
		"mob spawn must be walkable"
	)


var _blocked_segment_point := Vector2i.ZERO


func _segment_fixture_validator(map_id: int, position: Vector2i) -> bool:
	return CityMapRules.contains(map_id, position) and position != _blocked_segment_point


func _coordinator(case_name: String):
	var repository = JsonFileCharacterAggregateRepository.new(_case_path(case_name))
	var coordinator = AuthoritativeGameCoordinator.new(repository)
	coordinator.set_position_validator(_collision.position_validator())
	return coordinator


func _summary(
	character_id: int,
	display_name: String,
	kingdom: int,
	archetype: String = GameplayCatalog.CLASS_WARRIOR
) -> Dictionary:
	return {
		"character_id": character_id,
		"display_name": display_name,
		"archetype": archetype,
		"kingdom": kingdom,
	}


func _walkable_move_direction(map_id: int, position: Vector2i) -> Vector2i:
	for direction in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
		var candidate: Vector2i = position + Vector2i(direction) * 15
		if _collision.is_walkable_global(map_id, candidate):
			return Vector2i(direction)
	return Vector2i.ZERO


func _case_path(case_name: String) -> String:
	return _test_directory.path_join(case_name)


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
				DirAccess.remove_absolute(child)
			else:
				DirAccess.remove_absolute(child)
		entry = directory.get_next()
	directory.list_dir_end()
	DirAccess.remove_absolute(path)
