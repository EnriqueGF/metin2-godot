extends SceneTree

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const CitySourceTransform = preload(
	"res://client/online/world/source_transform.gd"
)
const CityContentLoader = preload(
	"res://client/online/world/city_content_loader.gd"
)
const OnlineClientState = preload("res://client/online/online_client_state.gd")
const OnlineCommands = preload("res://client/online/online_commands.gd")
const OnlineAvatarRegistry = preload(
	"res://client/online/presentation/avatar_registry.gd"
)
const WarriorActor = preload("res://client/online/presentation/warrior_actor.gd")
const OnlineClientRoot = preload("res://client/online/online_client_root.gd")
const MockOnlineClientTransport = preload(
	"res://client/online/transport/mock_online_transport.gd"
)
const SnapshotContract = preload(
	"res://client/online/gameplay_snapshot_contract.gd"
)
const EnetOnlineTransportAdapter = preload(
	"res://client/online/transport/enet_online_transport_adapter.gd"
)
const FakeEnetGameClient = preload(
	"res://client/online/tests/fake_enet_game_client.gd"
)
const OnlineWorldEntityRegistry = preload(
	"res://client/online/presentation/world_entity_registry.gd"
)
const SelectionRaycast = preload("res://client/controls/selection_raycast.gd")
const LegacyCursorManager = preload(
	"res://client/online/ui/legacy_cursor_manager.gd"
)

var _assertion_count := 0
var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run_tests")


func _run_tests() -> void:
	_test_source_transform_all_cities()
	_test_rotation_and_direction_contract()
	_test_reducer_rejects_unconfirmed_or_malformed_state()
	_test_gameplay_snapshot_contract_and_catalog_translation()
	_test_enet_adapter_login_roster_create_and_select()
	_test_enet_adapter_gameplay_chat_sequences_and_backpressure()
	_test_snapshot_registry_local_remote_and_map_change()
	_test_remote_avatar_builds_class_model()
	_test_gameplay_entity_reconciliation_and_selection_metadata()
	await _test_combined_city_loader_all_six()
	await _test_root_mock_flow_and_hud_commands()
	_test_mock_creates_and_selects_all_classes()
	_test_cross_channel_map_order_and_guidance()
	_test_sandbox_scene_instantiates()
	_test_cursor_manager_orbit_selection()
	if _failures.is_empty():
		print("METIN2_ONLINE_CLIENT_TEST_OK assertions=%d" % _assertion_count)
		quit(0)
		return
	for failure: String in _failures:
		push_error(failure)
	quit(1)


func _test_source_transform_all_cities() -> void:
	for map_id_variant: Variant in ProtocolV1.CITY_MAP_IDS:
		var map_id := int(map_id_variant)
		var bounds := CityMapRules.bounds_for(map_id)
		var center_source := Vector2i(
			bounds.position.x + bounds.size.x / 2,
			bounds.position.y + bounds.size.y / 2,
		)
		_assert_vector3_approx(
			CitySourceTransform.source_global_to_godot(map_id, center_source),
			Vector3.ZERO,
			"map %d center maps to Godot origin" % map_id,
		)
		var samples := [
			CityMapRules.default_spawn(map_id),
			bounds.position,
			bounds.end - Vector2i.ONE,
			center_source + Vector2i(1234, -5678),
		]
		for sample: Vector2i in samples:
			var godot_position := CitySourceTransform.source_global_to_godot(
				map_id, sample, 12.5
			)
			_assert_true(godot_position.is_finite(), "map %d transform is finite" % map_id)
			_assert_equal(
				CitySourceTransform.godot_to_source_global(map_id, godot_position),
				sample,
				"map %d source/Godot round-trip is exact" % map_id,
			)
		_assert_equal(
			CitySourceTransform.map_name_for(map_id),
			str(CityMapRules.MAPS[map_id].name),
			"map %d resolves canonical content name" % map_id,
		)
	_assert_true(
		not CitySourceTransform.source_global_to_godot(999, Vector2i.ZERO).is_finite(),
		"unsupported map never aliases a valid coordinate",
	)


func _test_rotation_and_direction_contract() -> void:
	var rotation_cases := {
		0: -PI * 0.5,
		900: 0.0,
		1800: PI * 0.5,
		2700: -PI,
	}
	for rotation_variant: Variant in rotation_cases.keys():
		var rotation := int(rotation_variant)
		var yaw := CitySourceTransform.rotation_tenths_to_godot_yaw(rotation)
		_assert_approx_angle(
			yaw,
			float(rotation_cases[rotation]),
			"source rotation %d maps to expected Godot yaw" % rotation,
		)
		_assert_equal(
			CitySourceTransform.godot_yaw_to_rotation_tenths(yaw),
			rotation,
			"rotation %d round-trips" % rotation,
		)
	_assert_vector3_approx(
		CitySourceTransform.source_direction_to_godot(Vector2(1.0, 0.0)),
		Vector3.RIGHT,
		"positive source X is positive Godot X",
	)
	_assert_vector3_approx(
		CitySourceTransform.source_direction_to_godot(Vector2(0.0, 1.0)),
		Vector3.FORWARD,
		"positive source Y is negative Godot Z",
	)
	_assert_vector2_approx(
		CitySourceTransform.godot_direction_to_source(Vector3.FORWARD),
		Vector2(0.0, 1.0),
		"Godot forward returns positive source Y",
	)


func _test_reducer_rejects_unconfirmed_or_malformed_state() -> void:
	var state := OnlineClientState.new()
	_assert_true(
		not state.apply_transport_response(
			OnlineCommands.LOGIN,
			{"ok": true, "session_id": "contains spaces", "characters": []},
		),
		"login reducer rejects malformed session",
	)
	_assert_equal(state.phase, OnlineClientState.Phase.LOGIN, "failed login keeps login phase")
	_assert_true(
		state.apply_transport_response(
			OnlineCommands.LOGIN,
			{
				"ok": true,
				"session_id": "session-valid",
				"account_id": 1,
				"characters": [],
			},
		),
		"confirmed login advances reducer",
	)
	_assert_equal(
		state.phase,
		OnlineClientState.Phase.CHARACTER_LIST,
		"login enters character list",
	)
	_assert_true(
		not state.apply_transport_response(
			OnlineCommands.CREATE_CHARACTER,
			{
				"ok": true,
				"character": {
					"character_id": 7,
					"display_name": "NinjaNoPermitido",
					"class_id": "ninja",
					"kingdom": 1,
				},
			},
		),
		"Alpha reducer accepts only Warrior creation",
	)
	_assert_equal(state.characters.size(), 0, "rejected character is not inserted")
	_assert_true(
		state.apply_transport_response(
			OnlineCommands.CREATE_CHARACTER,
			{
				"ok": true,
				"character": {
					"character_id": 8,
					"display_name": "GuerreroValido",
					"class_id": "warrior",
					"kingdom": 3,
				},
			},
		),
		"confirmed Warrior is inserted",
	)
	_assert_true(
		not state.apply_transport_response(
			OnlineCommands.SELECT_CHARACTER,
			{"ok": true, "character_id": 8, "map_id": 1},
		),
		"malformed world state rejects character selection atomically",
	)
	_assert_equal(
		state.phase,
		OnlineClientState.Phase.CHARACTER_LIST,
		"rejected selection does not enter world",
	)
	_assert_equal(state.selected_character_id, 0, "rejected selection does not choose character")
	var selected_result := SnapshotContract.normalize_local_state(
		_raw_local_state(8, 3, 41), 41
	)
	_assert_true(
		selected_result.ok,
		"selection fixture passes strict local-state contract",
	)
	_assert_true(
		state.apply_transport_response(
			OnlineCommands.SELECT_CHARACTER,
			{
				"ok": true,
				"character_id": 8,
				"map_id": 41,
				"next_input_sequence": 17,
				"next_gameplay_sequence": 1,
				"gameplay_state": selected_result.value,
			},
		),
		"selection consumes gameplay state and both sequence producers",
	)
	_assert_equal(state.next_input_sequence, 17, "selection records next movement sequence")
	_assert_equal(state.next_gameplay_sequence, 1, "selection records gameplay sequence")
	_assert_equal(state.empire_id, 3, "selection preserves kingdom as empire")
	_assert_true(
		state.apply_transport_response(
			OnlineCommands.SEND_CHAT,
			{"ok": true, "code": "OK"},
		),
		"chat ACK is accepted without inventing a visible entry",
	)
	_assert_equal(state.chat_entries.size(), 0, "chat ACK alone does not mutate log")
	_assert_true(
		state.apply_chat_event({
			"sender_character_id": 8,
			"sender": "GuerreroValido",
			"map_id": 41,
			"message": "confirmado por evento",
		}),
		"chat_event is the only visible chat mutation",
	)
	_assert_equal(state.chat_entries.size(), 1, "confirmed chat event reaches log")


func _test_gameplay_snapshot_contract_and_catalog_translation() -> void:
	var raw := _raw_gameplay_snapshot(1, 10, 77, 1, 1, 0)
	var result := SnapshotContract.normalize_snapshot(raw)
	_assert_true(result.ok, "strict gameplay snapshot accepts authoritative fixture")
	if not result.ok:
		return
	var snapshot: Dictionary = result.value
	_assert_equal(snapshot.local_state.inventory.size(), 16, "inventory remains exactly 16 slots")
	_assert_equal(
		str(snapshot.local_state.inventory[0].name),
		"Poción Roja (P)",
		"item vnum is translated through GameplayCatalog",
	)
	_assert_true(snapshot.local_state.inventory[0].usable, "potion catalog marks use affordance")
	_assert_true(snapshot.local_state.inventory[1].equippable, "sword catalog marks equip affordance")
	_assert_equal(str(snapshot.mobs[0].name), "Perro Salvaje", "mob vnum gets canonical name")
	_assert_equal(str(snapshot.npcs[0].name), "Tienda General", "shop vnum gets canonical name")
	_assert_equal(str(snapshot.npcs[1].name), "Guardián de la Ciudad", "guard name is canonical")
	_assert_equal(str(snapshot.drops[0].name), "Poción Roja (P)", "drop vnum gets item name")
	_assert_equal(
		GameplayCatalog.shop_price(9003, 27001),
		32,
		"Alpha catalog/shop contract keeps potion price at 32",
	)
	var extra_field := raw.duplicate(true)
	extra_field["client_guess"] = true
	_assert_true(
		not SnapshotContract.normalize_snapshot(extra_field).ok,
		"strict snapshot rejects uncontracted fields",
	)
	var unknown_item := raw.duplicate(true)
	unknown_item.local_state.inventory[0].vnum = 999999
	_assert_true(
		not SnapshotContract.normalize_snapshot(unknown_item).ok,
		"snapshot never invents display state for unknown item vnum",
	)
	var malformed_count := raw.duplicate(true)
	malformed_count.local_state.inventory[0].count = 201
	_assert_true(
		not SnapshotContract.normalize_snapshot(malformed_count).ok,
		"catalog stack bound is enforced at client trust boundary",
	)


func _test_enet_adapter_login_roster_create_and_select() -> void:
	var fake := FakeEnetGameClient.new()
	var adapter := EnetOnlineTransportAdapter.new(fake)
	var responses: Array[Dictionary] = []
	adapter.response_received.connect(
		func(request_id: int, command: String, response: Dictionary) -> void:
			responses.append({
				"request_id": request_id,
				"command": command,
				"response": response,
			})
	)
	_assert_equal(adapter.connect_to_server("127.0.0.1", 13000), OK, "adapter wraps ENet connect")
	var login_request := adapter.submit_request(OnlineCommands.LOGIN, {
		"username": "alpha_test", "password": "alpha-pass-01",
	})
	var login_call: Dictionary = fake.last_call("login")
	_assert_equal(str(login_call.username), "alpha_test", "adapter forwards real Alpha username")
	_assert_equal(str(login_call.password), "alpha-pass-01", "adapter forwards real Alpha password")
	fake.queue_packet({
		"protocol_version": 1,
		"type": "login_response",
		"request_id": int(login_call.request_id),
		"ok": true,
		"code": "OK",
		"session_id": "session-real-alpha",
		"account_id": 9,
	})
	adapter.pump()
	_assert_equal(responses.size(), 0, "login waits for roster before reducer emission")
	var list_call: Dictionary = fake.last_call("list")
	_assert_true(not list_call.is_empty(), "successful login automatically requests roster")
	fake.queue_packet({
		"protocol_version": 1,
		"type": "character_list_response",
		"request_id": int(list_call.request_id),
		"ok": true,
		"code": "OK",
		"characters": [{
			"character_id": 77,
			"display_name": "Ares",
			"archetype": "warrior",
			"kingdom": 2,
		}],
	})
	adapter.pump()
	_assert_equal(responses.size(), 1, "combined login+roster emits once")
	_assert_equal(int(responses[0].request_id), login_request, "combined result keeps UI request id")
	_assert_equal(str(responses[0].command), OnlineCommands.LOGIN, "combined result remains login command")
	_assert_equal(str(responses[0].response.session_id), "session-real-alpha", "session is preserved")
	_assert_equal(str(responses[0].response.characters[0].class_id), "warrior", "archetype canonicalizes to class_id")
	_assert_equal(int(responses[0].response.characters[0].kingdom), 2, "roster preserves kingdom")

	var create_request := adapter.submit_request(OnlineCommands.CREATE_CHARACTER, {
		"display_name": "Hera", "class_id": "warrior", "kingdom": 3,
	})
	var create_call: Dictionary = fake.last_call("create")
	_assert_equal(int(create_call.kingdom), 3, "character create forwards selected kingdom")
	fake.queue_packet({
		"protocol_version": 1,
		"type": "character_create_response",
		"request_id": int(create_call.request_id),
		"ok": true,
		"code": "OK",
		"character": {
			"character_id": 78,
			"display_name": "Hera",
			"archetype": "warrior",
			"kingdom": 3,
		},
	})
	adapter.pump()
	_assert_equal(int(responses[-1].request_id), create_request, "create response correlates outer request")
	_assert_equal(int(responses[-1].response.character.kingdom), 3, "create response preserves kingdom")

	var select_request := adapter.submit_request(
		OnlineCommands.SELECT_CHARACTER, {"character_id": 77}
	)
	var select_call: Dictionary = fake.last_call("select")
	var local_state := _raw_local_state(77, 2, 21)
	fake.queue_packet(_select_response_packet(
		int(select_call.request_id), 77, 21, 31, local_state
	))
	adapter.pump()
	_assert_equal(int(responses[-1].request_id), select_request, "select response correlates request")
	_assert_equal(int(responses[-1].response.next_input_sequence), 31, "select exposes input sequence")
	_assert_equal(int(responses[-1].response.next_gameplay_sequence), 1, "select exposes gameplay sequence")
	_assert_equal(adapter.selected_character_id, 77, "adapter binds selected character")
	_assert_equal(adapter.next_gameplay_sequence, 1, "adapter resets gameplay producer")


func _test_enet_adapter_gameplay_chat_sequences_and_backpressure() -> void:
	var fake := FakeEnetGameClient.new()
	var adapter := EnetOnlineTransportAdapter.new(fake)
	var responses: Array[Dictionary] = []
	var chat_events: Array[Dictionary] = []
	var gameplay_snapshots: Array[Dictionary] = []
	adapter.response_received.connect(
		func(request_id: int, command: String, response: Dictionary) -> void:
			responses.append({"request_id": request_id, "command": command, "response": response})
	)
	adapter.chat_event_received.connect(
		func(event: Dictionary) -> void: chat_events.append(event)
	)
	adapter.gameplay_snapshot_received.connect(
		func(snapshot: Dictionary) -> void: gameplay_snapshots.append(snapshot)
	)
	_assert_true(adapter.synchronize_gameplay_sequence(77, 5, true), "test selection seeds sequence")
	var use_request := adapter.submit_request(OnlineCommands.USE_ITEM, {"slot": 2})
	var gameplay_call: Dictionary = fake.last_call("gameplay")
	var wire_command: Dictionary = gameplay_call.command
	_assert_equal(str(wire_command.type), "use_item", "online command translates to gameplay protocol type")
	_assert_equal(int(wire_command.inventory_slot), 2, "inventory slot translates exactly")
	_assert_equal(int(wire_command.sequence), 5, "gameplay producer starts at selected sequence")
	_assert_equal(adapter.next_gameplay_sequence, 6, "successful send reserves next gameplay sequence")
	fake.queue_packet(_gameplay_response_packet(
		int(gameplay_call.request_id), "use_item", 77, 5, 20, true, "OK"
	))
	adapter.pump()
	_assert_equal(int(responses[-1].request_id), use_request, "gameplay response maps sequence/request")
	_assert_equal(int(responses[-1].response.tick), 20, "gameplay ACK preserves server tick")

	var raw_snapshot := _raw_gameplay_snapshot(1, 20, 77, 1, 1, 5)
	fake.queue_packet(raw_snapshot)
	adapter.pump()
	_assert_equal(gameplay_snapshots.size(), 1, "strict gameplay snapshot gets its own signal")
	_assert_equal(str(gameplay_snapshots[0].mobs[0].name), "Perro Salvaje", "adapter emits catalog view")
	_assert_equal(adapter.next_gameplay_sequence, 6, "snapshot synchronizes gameplay producer")
	fake.queue_packet(raw_snapshot)
	adapter.pump()
	_assert_equal(gameplay_snapshots.size(), 1, "stale gameplay snapshot is rejected before emission")

	var chat_request := adapter.submit_request(OnlineCommands.SEND_CHAT, {"message": "hola"})
	var chat_call: Dictionary = fake.last_call("chat")
	fake.queue_packet({
		"protocol_version": 1,
		"type": "chat_event",
		"request_id": int(chat_call.request_id),
		"sender_character_id": 77,
		"sender_name": "Ares",
		"map_id": 1,
		"message": "hola",
	})
	adapter.pump()
	_assert_equal(chat_events.size(), 1, "strict chat_event gets its own signal")
	_assert_equal(str(chat_events[0].sender), "Ares", "chat sender is canonicalized for HUD")
	_assert_equal(int(responses[-1].request_id), chat_request, "own chat event ACKs pending send")

	adapter.synchronize_gameplay_sequence(77, 2_147_483_647, true)
	adapter.submit_request(OnlineCommands.ATTACK, {})
	_assert_equal(
		int(fake.last_call("gameplay").command.sequence),
		2_147_483_647,
		"maximum gameplay sequence can be sent once",
	)
	_assert_equal(adapter.next_gameplay_sequence, 0, "MAX_INT send enters terminal sequence state")
	adapter.submit_request(OnlineCommands.ATTACK, {})
	_assert_equal(
		str(responses[-1].response.code),
		"GAMEPLAY_SEQUENCE_EXHAUSTED",
		"terminal sequence blocks only discrete gameplay with explicit feedback",
	)
	var pre_terminal := _raw_gameplay_snapshot(2, 21, 77, 1, 1, 2_147_483_646)
	fake.queue_packet(pre_terminal)
	adapter.pump()
	_assert_equal(adapter.next_gameplay_sequence, 0, "older authoritative next cannot rewind terminal producer")
	var terminal := _raw_gameplay_snapshot(3, 22, 77, 1, 1, 2_147_483_647)
	fake.queue_packet(terminal)
	adapter.pump()
	_assert_equal(adapter.next_gameplay_sequence, 0, "terminal snapshot remains observable")

	var pressure_fake := FakeEnetGameClient.new()
	var pressure := EnetOnlineTransportAdapter.new(pressure_fake)
	var pressure_responses: Array[Dictionary] = []
	pressure.response_received.connect(
		func(request_id: int, command: String, response: Dictionary) -> void:
			pressure_responses.append({"request_id": request_id, "command": command, "response": response})
	)
	pressure.synchronize_gameplay_sequence(88, 1, true)
	for _index in range(EnetOnlineTransportAdapter.MAX_PENDING_REQUESTS):
		pressure.submit_request(OnlineCommands.ATTACK, {})
	_assert_equal(
		pressure.pending_requests.size(),
		EnetOnlineTransportAdapter.MAX_PENDING_REQUESTS,
		"pending request map is hard bounded",
	)
	pressure._next_request_id = 1
	var pressure_request := pressure.submit_request(OnlineCommands.ATTACK, {})
	_assert_true(pressure_request != 1, "wrapped outer request id skips an occupied id")
	_assert_equal(
		str(pressure_responses[-1].response.code),
		"TOO_MANY_PENDING_REQUESTS",
		"backpressure rejects request 257 without growing maps",
	)
	_assert_equal(
		pressure.pending_requests.size(),
		EnetOnlineTransportAdapter.MAX_PENDING_REQUESTS,
		"backpressure leaves bounded pending state unchanged",
	)


func _test_snapshot_registry_local_remote_and_map_change() -> void:
	var registry := OnlineAvatarRegistry.new()
	root.add_child(registry)
	_assert_true(registry.configure_local_character(101), "registry accepts local character")
	var local_spawn := CityMapRules.default_spawn(1)
	var snapshot_one := _snapshot(1, [
		_player(501, 101, 1, local_spawn, 900, 0),
		_player(777, 202, 1, local_spawn + Vector2i(500, 1000), 1800, 0),
	])
	var first: Dictionary = registry.apply_world_snapshot(snapshot_one)
	_assert_true(first.ok, "valid snapshot is applied")
	_assert_equal(registry.active_map_id, 1, "local snapshot selects City1")
	_assert_equal(registry.remote_avatars.size(), 1, "second player is registered")
	_assert_true(registry.local_avatar != null, "local avatar presenter is created")
	_assert_vector3_approx(
		registry.local_avatar.global_position,
		CitySourceTransform.source_global_to_godot(1, local_spawn),
		"local avatar is reconciled to authoritative source position",
	)
	_assert_true(
		not registry.apply_world_snapshot(snapshot_one).ok,
		"stale snapshot cannot rewind presentation",
	)

	var moved := local_spawn + Vector2i(100, 200)
	var second: Dictionary = registry.apply_world_snapshot(_snapshot(2, [
		_player(501, 101, 1, moved, 1000, 1),
		_player(777, 202, 1, local_spawn + Vector2i(700, 1000), 1900, 0),
	]))
	_assert_true(second.ok, "newer movement snapshot is applied")
	_assert_equal(
		registry.local_avatar.last_acknowledged_sequence,
		1,
		"local reconciliation records server ack",
	)

	var city_two_spawn := CityMapRules.default_spawn(3)
	var travel: Dictionary = registry.apply_world_snapshot(_snapshot(3, [
		_player(501, 101, 3, city_two_spawn, 2700, 2),
		_player(777, 202, 1, local_spawn, 0, 0),
	]))
	_assert_true(travel.ok, "authoritative map transition is applied")
	_assert_equal(registry.active_map_id, 3, "registry changes to City2")
	_assert_equal(registry.remote_avatars.size(), 0, "remote player from old map is removed")
	_assert_vector3_approx(
		registry.local_avatar.global_position,
		CitySourceTransform.source_global_to_godot(3, city_two_spawn),
		"map transition recenters local avatar in new City",
	)
	registry.free()


func _test_remote_avatar_builds_class_model() -> void:
	# Un world_snapshot con un remoto NO guerrero debe construir su presentador con el
	# modelo de cuerpo de esa clase (igual que el avatar local), no con el guerrero por
	# defecto. El local es guerrero; el remoto (777) es Sura.
	var registry := OnlineAvatarRegistry.new()
	root.add_child(registry)
	_assert_true(registry.configure_local_character(101), "registry accepts local warrior")
	var local_spawn := CityMapRules.default_spawn(1)
	var applied: Dictionary = registry.apply_world_snapshot(_snapshot(1, [
		_player(501, 101, 1, local_spawn, 900, 0, GameplayCatalog.CLASS_WARRIOR),
		_player(777, 202, 1, local_spawn + Vector2i(500, 1000), 1800, 0, GameplayCatalog.CLASS_SURA),
	]))
	_assert_true(applied.ok, "snapshot with a Sura remote is applied")
	_assert_equal(registry.remote_avatars.size(), 1, "the Sura remote is registered")
	var remote: Node3D = registry.remote_avatars.get(777)
	_assert_true(remote != null, "the remote presenter exists for entity 777")
	if remote != null:
		_assert_equal(remote.class_id, GameplayCatalog.CLASS_SURA, "remote records its Sura class")
		_assert_equal(
			remote._actor.character_id,
			WarriorActor.class_model_for(GameplayCatalog.CLASS_SURA),
			"remote builds the Sura body model, not the default warrior",
		)
	registry.free()


func _test_gameplay_entity_reconciliation_and_selection_metadata() -> void:
	var registry := OnlineWorldEntityRegistry.new()
	registry.set_height_resolver(
		func(_map_id: int, _source_position: Vector2i) -> float: return 12.5
	)
	root.add_child(registry)
	var first_result := SnapshotContract.normalize_snapshot(
		_raw_gameplay_snapshot(1, 10, 77, 1, 1, 0)
	)
	_assert_true(first_result.ok, "entity fixture passes snapshot trust boundary")
	var applied: Dictionary = registry.apply_gameplay_snapshot(first_result.value)
	_assert_true(applied.ok, "entity registry applies validated snapshot")
	_assert_equal(registry.entity_count(), 4, "mob, two NPCs and drop are reconciled")
	var mob: Node3D = registry.presenter_for("mob", 101001)
	var shop: Node3D = registry.presenter_for("npc", 9003001)
	var guard: Node3D = registry.presenter_for("npc", 20354001)
	var drop: Node3D = registry.presenter_for("drop", 1000001)
	for candidate: Node3D in [mob, shop, guard, drop]:
		_assert_true(candidate != null, "catalog entity gets visible placeholder presenter")
		_assert_true(candidate.is_in_group(&"client_selectable"), "placeholder is client selectable")
		_assert_true(int(candidate.get_meta("entity_id")) > 0, "placeholder carries entity_id metadata")
		_assert_true(str(candidate.get_meta("kind")) in ["mob", "npc", "drop"], "placeholder carries kind metadata")
		_assert_approx(
			candidate.global_position.y,
			12.5,
			"entity presenter uses migrated height source",
		)
	var mob_collider := mob.get_node("SelectionBody/SelectionShape") as Node
	_assert_equal(
		SelectionRaycast.find_selectable(mob_collider),
		mob,
		"selection raycast climbs collider to gameplay presenter",
	)
	_assert_equal(str(registry.selection_record(shop).role), "shop", "shop selection preserves role")
	_assert_equal(int(registry.selection_record(drop).vnum), 27001, "drop selection preserves vnum")

	var second_raw := _raw_gameplay_snapshot(2, 11, 77, 1, 1, 0)
	second_raw.drops = []
	second_raw.mobs[0].hp = 0
	second_raw.mobs[0].alive = false
	var second := SnapshotContract.normalize_snapshot(second_raw)
	_assert_true(second.ok, "dead mob/removal fixture remains valid")
	_assert_true(registry.apply_gameplay_snapshot(second.value).ok, "new entity snapshot reconciles")
	_assert_equal(registry.entity_count(), 3, "missing drop presenter is removed")
	_assert_true(registry.presenter_for("drop", 1000001) == null, "removed drop cannot remain selectable")
	_assert_equal(
		int(registry.presenter_for("mob", 101001).record.hp),
		0,
		"existing mob presenter receives authoritative death state",
	)
	_assert_true(
		not registry.apply_gameplay_snapshot(second.value).ok,
		"presentation registry also rejects stale sequence",
	)
	var sequence := 3
	for map_id_variant: Variant in ProtocolV1.CITY_MAP_IDS:
		var map_id := int(map_id_variant)
		var empire_id := 1 if map_id < 20 else (2 if map_id < 40 else 3)
		var map_snapshot := SnapshotContract.normalize_snapshot(
			_raw_gameplay_snapshot(sequence, sequence + 20, 77, empire_id, map_id, 0)
		)
		_assert_true(map_snapshot.ok, "map %d entity snapshot validates" % map_id)
		_assert_true(
			registry.apply_gameplay_snapshot(map_snapshot.value).ok,
			"map %d entity placeholders reconcile" % map_id,
		)
		var map_mob: Node3D = registry.presenter_for("mob", 101000 + map_id)
		var source_position := Vector2i(
			int(map_snapshot.value.mobs[0].position_x),
			int(map_snapshot.value.mobs[0].position_y),
		)
		_assert_vector3_approx(
			map_mob.global_position,
			CitySourceTransform.source_global_to_godot(map_id, source_position, 12.5),
			"map %d entity position uses source orientation and height" % map_id,
		)
		_assert_true(
			"Perro Salvaje" in str(map_mob.get_node("EntityLabel").text),
			"map %d mob placeholder stays visibly labeled" % map_id,
		)
		sequence += 1
	registry.free()


func _test_combined_city_loader_all_six() -> void:
	var content_root := ProjectSettings.globalize_path("res://../generated/maps")
	var loader := CityContentLoader.new()
	root.add_child(loader)
	for map_id_variant: Variant in ProtocolV1.CITY_MAP_IDS:
		var map_id := int(map_id_variant)
		var error: int = loader.load_city(content_root, map_id, false, false)
		_assert_equal(error, OK, "combined terrain/object loader accepts map %d" % map_id)
		_assert_equal(loader.active_map_id, map_id, "loader activates map %d" % map_id)
		_assert_true(loader.terrain.loaded_tiles > 0, "map %d terrain tiles were verified" % map_id)
		_assert_true(loader.objects.placeholder_count > 0, "map %d objects were verified" % map_id)
		var sampled_height: float = loader.height_sampler.call(
			"sample_source_global", CityMapRules.default_spawn(map_id)
		)
		_assert_true(
			is_finite(sampled_height) and sampled_height > 0.0,
			"map %d provides presentation terrain height" % map_id,
		)
		_assert_true(loader.terrain_collision != null, "map %d builds one terrain collider" % map_id)
		_assert_true(
			loader.terrain_collision.height_shape is HeightMapShape3D,
			"map %d terrain collider uses HeightMapShape3D" % map_id,
		)
		_assert_equal(
			loader.terrain_collision.height_shape.map_width,
			loader.height_sampler.width,
			"map %d collision width matches R16" % map_id,
		)
		_assert_equal(
			loader.terrain_collision.height_shape.map_depth,
			loader.height_sampler.height,
			"map %d collision depth matches R16" % map_id,
		)
		_assert_true(
			bool(loader.terrain_collision.get_meta("presentation_only")),
			"map %d collision is explicitly non-authoritative presentation" % map_id,
		)
		await physics_frame
		var godot_spawn := CitySourceTransform.source_global_to_godot(
			map_id, CityMapRules.default_spawn(map_id), sampled_height
		)
		var query := PhysicsRayQueryParameters3D.create(
			godot_spawn + Vector3.UP * 500.0,
			godot_spawn + Vector3.DOWN * 500.0,
		)
		var hit := root.get_world_3d().direct_space_state.intersect_ray(query)
		_assert_equal(
			hit.get("collider"),
			loader.terrain_collision,
			"map %d click-to-move ray hits migrated terrain" % map_id,
		)
	loader.free()


func _test_root_mock_flow_and_hud_commands() -> void:
	var mock := MockOnlineClientTransport.new()
	var client := OnlineClientRoot.new()
	client.configure(
		mock,
		ProjectSettings.globalize_path("res://../generated/maps"),
		true,
		false,
		false,
	)
	root.add_child(client)
	_assert_equal(client.hud._username.text, "alpha_test", "real Alpha username is visible")
	_assert_equal(client.hud._password.text, "alpha-pass-01", "real Alpha password is prefilled")
	client.hud.login_requested.emit("alpha_test", "alpha-pass-01")
	_assert_equal(
		client.state.phase,
		OnlineClientState.Phase.CHARACTER_LIST,
		"HUD login signal reaches transport and reducer",
	)
	client.hud.create_character_requested.emit("Ares", 1, "warrior")
	_assert_equal(client.state.characters.size(), 1, "HUD creates one confirmed Warrior")
	_assert_equal(int(client.state.characters[0].kingdom), 1, "HUD creation preserves kingdom")
	var character_id := int(client.state.characters[0].character_id)
	client.hud.select_character_requested.emit(character_id)
	_assert_equal(client.state.phase, OnlineClientState.Phase.WORLD, "HUD selection enters world")
	_assert_equal(client.city_loader.active_map_id, 1, "selection loads composed City1 content")
	_assert_true(
		client.avatar_registry.local_avatar.global_position.y > 0.0,
		"online avatar uses converted terrain height for presentation",
	)
	_assert_equal(client.avatar_registry.remote_avatars.size(), 1, "mock snapshot presents second player")
	_assert_true(client._local_input != null, "online root reuses local controls")
	_assert_equal(
		client._local_input.intent_state.next_sequence_id_for_test(),
		client.state.next_input_sequence,
		"selection resets movement producer to expected server sequence",
	)
	_assert_equal(client.entity_registry.entity_count(), 4, "gameplay snapshot presents map entities")
	client.hud.chat_requested.emit("Hola desde Alpha")
	_assert_equal(client.state.chat_entries.size(), 1, "confirmed HUD chat reaches log")
	client.hud.use_item_requested.emit(0)
	_assert_equal(
		int(client.state.inventory[0].count),
		2,
		"authoritative item snapshot updates inventory",
	)
	client.hud.equip_item_requested.emit(1)
	_assert_equal(
		str(client.state.equipment.weapon.name),
		"Espada +0",
		"catalog-translated equipment arrives by snapshot",
	)
	client.hud.unequip_item_requested.emit("weapon")
	_assert_true(client.state.equipment.weapon == null, "unequip returns item through snapshot")

	var shop: Node3D = client.entity_registry.presenter_for("npc", 9003001)
	client._on_selection_changed(null, shop)
	_assert_equal(str(client.state.selected_entity.role), "shop", "click shop selects NPC")
	var gold_before: int = client.state.gold
	client.hud.shop_buy_requested.emit(9003001, 27001, 1)
	_assert_equal(client.state.gold, gold_before - 32, "NPC purchase uses catalog price 32")

	var guard: Node3D = client.entity_registry.presenter_for("npc", 20354001)
	client._on_selection_changed(shop, guard)
	client.hud.quest_accept_requested.emit(20354001)
	_assert_equal(
		int(client.state.quest_flags["main_quest_lv1.stage"]),
		1,
		"guard interaction starts authoritative intro quest",
	)
	var mob: Node3D = client.entity_registry.presenter_for("mob", 101001)
	client._on_selection_changed(guard, mob)
	_assert_equal(str(client.state.selected_entity.kind), "mob", "click mob selects target")
	var mob_hp_before: int = int(client.state.visible_mobs[0].hp)
	client.hud.attack_requested.emit()
	# El comando ATTACK ya no sale al lanzar el swing: se resuelve en el HIT-FRAME
	# real de la motion (como el CG_ATTACK de OnHit del original), así que hay que
	# dejar correr frames hasta que el golpe conecta y el snapshot refleja el daño.
	var hit_frames_waited := 0
	while int(client.state.visible_mobs[0].hp) >= mob_hp_before and hit_frames_waited < 300:
		await process_frame
		hit_frames_waited += 1
	_assert_true(
		int(client.state.visible_mobs[0].hp) < mob_hp_before,
		"HUD attack reaches authoritative command and snapshot",
	)
	var potion_count_before: int = int(client.state.inventory[0].count)
	var drop: Node3D = client.entity_registry.presenter_for("drop", 1000001)
	client._on_selection_changed(mob, drop)
	_assert_true(
		client.entity_registry.presenter_for("drop", 1000001) == null,
		"click drop sends pickup and removes consumed presenter",
	)
	_assert_equal(
		int(client.state.inventory[0].count),
		potion_count_before + 1,
		"pickup appears in authoritative snapshot inventory",
	)
	client.hud.travel_requested.emit(3)
	_assert_equal(client.state.active_map_id, 3, "confirmed travel reaches City2")
	_assert_equal(client.city_loader.active_map_id, 3, "travel loads composed City2 content")
	_assert_equal(client.avatar_registry.active_map_id, 3, "travel snapshot changes presentation map")
	_assert_equal(client.avatar_registry.remote_avatars.size(), 0, "old-map player disappears after travel")
	client.free()


func _test_mock_creates_and_selects_all_classes() -> void:
	# El doble de transporte debe seguir siendo coherente con el contrato de las 4
	# clases: crear y seleccionar cualquiera de ellas produce un estado local válido
	# con sus stats. El guerrero (flujo por defecto) queda idéntico.
	var expected := {
		GameplayCatalog.CLASS_WARRIOR: {"st": 6, "vit": 4, "dx": 3, "iq": 3, "max_hp": 760, "max_sp": 260},
		GameplayCatalog.CLASS_ASSASSIN: {"st": 4, "vit": 3, "dx": 6, "iq": 3, "max_hp": 770, "max_sp": 260},
		GameplayCatalog.CLASS_SURA: {"st": 5, "vit": 3, "dx": 3, "iq": 5, "max_hp": 770, "max_sp": 300},
		GameplayCatalog.CLASS_SHAMAN: {"st": 3, "vit": 4, "dx": 3, "iq": 6, "max_hp": 860, "max_sp": 320},
	}
	for class_id: String in GameplayCatalog.SUPPORTED_CLASSES:
		var expect: Dictionary = expected[class_id]
		var mock := MockOnlineClientTransport.new()
		var responses: Array[Dictionary] = []
		mock.response_received.connect(
			func(request_id: int, command: String, response: Dictionary) -> void:
				responses.append(
					{"request_id": request_id, "command": command, "response": response}
				)
		)
		mock.submit_request(
			OnlineCommands.LOGIN, {"username": "alpha_test", "password": "alpha-pass-01"}
		)
		mock.submit_request(OnlineCommands.CREATE_CHARACTER, {
			"display_name": "Hero_%s" % class_id, "class_id": class_id, "kingdom": 1,
		})
		var created: Dictionary = responses[-1].response
		_assert_true(bool(created.get("ok", false)), "el mock crea un %s" % class_id)
		_assert_equal(
			str(created.character.class_id), class_id, "el mock conserva la clase creada (%s)" % class_id
		)
		mock.submit_request(
			OnlineCommands.SELECT_CHARACTER, {"character_id": int(created.character.character_id)}
		)
		var selected: Dictionary = responses[-1].response
		_assert_true(bool(selected.get("ok", false)), "el mock selecciona un %s" % class_id)
		var local: Dictionary = selected.gameplay_state
		_assert_equal(str(local.class_id), class_id, "el estado local del mock lleva la clase %s" % class_id)
		_assert_equal(int(local.strength), int(expect.st), "%s ST en estado local del mock" % class_id)
		_assert_equal(int(local.vitality), int(expect.vit), "%s VIT en estado local del mock" % class_id)
		_assert_equal(int(local.dexterity), int(expect.dx), "%s DX en estado local del mock" % class_id)
		_assert_equal(int(local.intelligence), int(expect.iq), "%s IQ en estado local del mock" % class_id)
		_assert_equal(int(local.max_hp), int(expect.max_hp), "%s MaxHP en estado local del mock" % class_id)
		_assert_equal(int(local.max_sp), int(expect.max_sp), "%s MaxSP en estado local del mock" % class_id)


func _test_cross_channel_map_order_and_guidance() -> void:
	var mock := MockOnlineClientTransport.new()
	var client := OnlineClientRoot.new()
	client.configure(mock, "", false, false, false)
	root.add_child(client)
	client.request_login("alpha_test", "alpha-pass-01")
	client.request_create_character("Canal", 1, "warrior")
	var character_id := int(client.state.characters[0].character_id)
	client.request_select_character(character_id)
	var guide: String = client.hud._nearest_entity_guide(
		client.state.visible_npcs,
		GameplayCatalog.NPC_CITY_GUARD,
		client.state,
		"Guardián",
	)
	_assert_true("Guardián más cercano" in guide, "HUD always exposes nearest quest NPC")
	_assert_true("Δsource" in guide and "(" in guide, "guide has direction delta and coordinates")
	var shop_guide: String = client.hud._nearest_entity_guide(
		client.state.visible_npcs,
		GameplayCatalog.NPC_GENERAL_STORE,
		client.state,
		"Tienda",
	)
	_assert_true("Tienda más cercana" in shop_guide, "HUD exposes shop guide before selection")
	client.request_travel(3)
	_assert_equal(client.state.active_map_id, 3, "gameplay snapshot commits private map 3")
	var old_channel_spawn := CityMapRules.default_spawn(1)
	client._on_transport_snapshot(_snapshot(999, [
		_player(501, character_id, 1, old_channel_spawn, 900, 0),
	]))
	_assert_equal(
		client.state.active_map_id,
		3,
		"presentation world snapshot cannot roll back private gameplay map",
	)
	_assert_equal(client.avatar_registry.active_map_id, 1, "world channel still reconciles avatar")
	var death_raw := _raw_gameplay_snapshot(100, 100, character_id, 1, 3, 1)
	death_raw.local_state.hp = 0
	death_raw.local_state.is_dead = true
	death_raw.local_state.respawn_at_tick = 130
	var death_snapshot := SnapshotContract.normalize_snapshot(death_raw)
	_assert_true(death_snapshot.ok, "death snapshot validates")
	client._on_transport_gameplay_snapshot(death_snapshot.value)
	_assert_true(client.state.is_dead, "death state is applied only from snapshot")
	_assert_true("HAS MUERTO" in client.hud._death_label.text, "HUD gives visible death feedback")
	_assert_true("30 ticks" in client.hud._death_label.text, "HUD estimates respawn from server ticks")
	var respawn_raw := _raw_gameplay_snapshot(101, 130, character_id, 1, 3, 1)
	var respawn_snapshot := SnapshotContract.normalize_snapshot(respawn_raw)
	client._on_transport_gameplay_snapshot(respawn_snapshot.value)
	_assert_true(not client.state.is_dead, "newer snapshot applies authoritative respawn")
	_assert_true("Vivo" in client.hud._death_label.text, "HUD confirms respawn feedback")
	client.free()


func _test_sandbox_scene_instantiates() -> void:
	var packed := load("res://client/online/online_client_sandbox.tscn") as PackedScene
	_assert_true(packed != null, "online sandbox scene resource loads")
	if packed == null:
		return
	var sandbox := packed.instantiate()
	root.add_child(sandbox)
	_assert_true(
		sandbox.get_node_or_null("OnlineClientRoot") != null,
		"online sandbox instantiates the injectable client root",
	)
	sandbox.free()


func _test_cursor_manager_orbit_selection() -> void:
	# Lógica pura: el estado de arrastre elige el cursor.
	_assert_equal(
		LegacyCursorManager.cursor_id_for_state(false),
		"cursor_normal",
		"sin arrastre el cursor es el puntero normal",
	)
	_assert_equal(
		LegacyCursorManager.cursor_id_for_state(true),
		"cursor_camera",
		"al orbitar el cursor es el icono de giro",
	)

	# Fail-closed: sin texturas de cursor no se aplica nada (no crashea).
	var bare := LegacyCursorManager.new()
	root.add_child(bare)
	bare.apply_default_cursor()
	bare.set_orbiting(true)
	_assert_equal(
		bare.get_active_cursor_id(),
		"",
		"sin assets de cursor el gestor no toca el cursor del sistema",
	)
	_assert_equal(bare.apply_count, 0, "sin assets no hay aplicaciones de cursor")
	bare.free()

	# Con texturas inyectadas: máquina de estados y anti-parpadeo.
	var manager := LegacyCursorManager.new()
	root.add_child(manager)
	manager.set_cursor_textures(
		_solid_texture(Color.WHITE),
		_solid_texture(Color.BLACK),
	)
	manager.apply_default_cursor()
	_assert_equal(
		manager.get_active_cursor_id(),
		"cursor_normal",
		"el arranque aplica el puntero por defecto",
	)
	_assert_equal(manager.apply_count, 1, "el puntero por defecto se aplica una vez")
	manager.set_orbiting(true)
	_assert_equal(
		manager.get_active_cursor_id(),
		"cursor_camera",
		"el arrastre con botón derecho conmuta al cursor de giro",
	)
	_assert_equal(manager.apply_count, 2, "el giro se aplica una vez")
	manager.set_orbiting(true)
	_assert_equal(
		manager.apply_count,
		2,
		"un arrastre continuado no reaplica el cursor (sin parpadeos)",
	)
	manager.set_orbiting(false)
	_assert_equal(
		manager.get_active_cursor_id(),
		"cursor_normal",
		"al soltar vuelve el puntero normal",
	)
	_assert_equal(manager.apply_count, 3, "soltar reaplica el puntero una vez")
	manager.free()


func _solid_texture(color: Color) -> ImageTexture:
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _raw_local_state(
	character_id: int,
	empire_id: int,
	map_id: int,
	last_sequence: int = 0
) -> Dictionary:
	var spawn := CityMapRules.default_spawn(map_id)
	var inventory: Array = []
	inventory.resize(16)
	inventory.fill(null)
	inventory[0] = {"instance_id": 1, "vnum": 27001, "count": 3}
	inventory[1] = {"instance_id": 2, "vnum": 10, "count": 1}
	return {
		"character_id": character_id,
		"class_id": "warrior",
		"empire_id": empire_id,
		"map_id": map_id,
		"position_x": spawn.x,
		"position_y": spawn.y,
		"level": 1,
		"experience": 0,
		"experience_for_next_level": GameplayCatalog.exp_for_level(1),
		"strength": GameplayCatalog.WARRIOR_STRENGTH,
		"vitality": GameplayCatalog.WARRIOR_VITALITY,
		"dexterity": GameplayCatalog.WARRIOR_DEXTERITY,
		"intelligence": GameplayCatalog.WARRIOR_INTELLIGENCE,
		"stat_points": 0,
		"max_hp": GameplayCatalog.warrior_max_hp(),
		"hp": GameplayCatalog.warrior_max_hp(),
		"max_sp": GameplayCatalog.max_sp_for(1, GameplayCatalog.WARRIOR_INTELLIGENCE),
		"sp": GameplayCatalog.max_sp_for(1, GameplayCatalog.WARRIOR_INTELLIGENCE),
		"gold": GameplayCatalog.ALPHA_PLACEHOLDER_STARTING_GOLD,
		"is_dead": false,
		"respawn_at_tick": 0,
		"last_gameplay_sequence": last_sequence,
		"next_gameplay_sequence": (
			last_sequence + 1 if last_sequence < 2_147_483_647 else 0
		),
		"next_attack_tick": 0,
		"inventory": inventory,
		"equipment": {"weapon": null, "body": null},
		"quest_flags": {
			"main_quest_lv1.stage": 0,
			"main_quest_lv1.wild_dogs": 0,
			"main_quest_lv1.completed": false,
			"main_quest_lv2.stage": 0,
			"main_quest_lv2.wolves": 0,
			"main_quest_lv2.completed": false,
		},
	}


func _raw_gameplay_snapshot(
	sequence: int,
	tick: int,
	character_id: int,
	empire_id: int,
	map_id: int,
	last_gameplay_sequence: int
) -> Dictionary:
	var spawn := CityMapRules.default_spawn(map_id)
	return {
		"protocol_version": 1,
		"type": "gameplay_snapshot",
		"sequence": sequence,
		"tick": tick,
		"map_id": map_id,
		"character_id": character_id,
		"local_state": _raw_local_state(
			character_id, empire_id, map_id, last_gameplay_sequence
		),
		"mobs": [{
			"entity_id": 101000 + map_id,
			"vnum": 101,
			"position_x": spawn.x + 400,
			"position_y": spawn.y + 250,
			"hp": GameplayCatalog.WILD_DOG_MAX_HP,
			"max_hp": GameplayCatalog.WILD_DOG_MAX_HP,
			"alive": true,
		}],
		"npcs": [
			{
				"entity_id": 9003000 + map_id,
				"vnum": 9003,
				"position_x": spawn.x + 200,
				"position_y": spawn.y,
				"role": "shop",
			},
			{
				"entity_id": 20354000 + map_id,
				"vnum": 20354,
				"position_x": spawn.x - 250,
				"position_y": spawn.y + 100,
				"role": "intro_quest",
			},
		],
		"drops": [{
			"entity_id": 1000000 + map_id,
			"kind": "item",
			"vnum": 27001,
			"count": 1,
			"amount": 0,
			"position_x": spawn.x + 100,
			"position_y": spawn.y - 150,
			"pickup_allowed": true,
		}],
	}


func _select_response_packet(
	request_id: int,
	character_id: int,
	map_id: int,
	next_input_sequence: int,
	gameplay_state: Dictionary
) -> Dictionary:
	return {
		"protocol_version": 1,
		"type": "character_select_response",
		"request_id": request_id,
		"ok": true,
		"code": "OK",
		"entity_id": 501,
		"character_id": character_id,
		"map_id": map_id,
		"position_x": int(gameplay_state.position_x),
		"position_y": int(gameplay_state.position_y),
		"next_input_sequence": next_input_sequence,
		"reconnected": false,
		"next_gameplay_sequence": int(gameplay_state.next_gameplay_sequence),
		"gameplay_state": gameplay_state,
	}


func _gameplay_response_packet(
	request_id: int,
	command_type: String,
	character_id: int,
	sequence: int,
	tick: int,
	ok: bool,
	code: String
) -> Dictionary:
	return {
		"protocol_version": 1,
		"type": "gameplay_command_response",
		"request_id": request_id,
		"command_type": command_type,
		"character_id": character_id,
		"sequence": sequence,
		"tick": tick,
		"ok": ok,
		"code": code,
	}


func _snapshot(sequence: int, players: Array[Dictionary]) -> Dictionary:
	return {
		"protocol_version": ProtocolV1.VERSION,
		"type": ProtocolV1.WORLD_SNAPSHOT,
		"tick": sequence,
		"sequence": sequence,
		"players": players,
	}


func _player(
	entity_id: int,
	character_id: int,
	map_id: int,
	position: Vector2i,
	rotation_tenths: int,
	ack_sequence: int,
	class_id: String = "warrior"
) -> Dictionary:
	return {
		"entity_id": entity_id,
		"character_id": character_id,
		"class_id": class_id,
		"map_id": map_id,
		"position_x": position.x,
		"position_y": position.y,
		"rotation_tenths": rotation_tenths,
		"ack_sequence": ack_sequence,
	}


func _assert_true(value: bool, message: String) -> void:
	_assertion_count += 1
	if not value:
		_failures.append(message)


func _assert_equal(actual: Variant, expected: Variant, message: String) -> void:
	_assertion_count += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _assert_vector3_approx(actual: Vector3, expected: Vector3, message: String) -> void:
	_assertion_count += 1
	if not actual.is_equal_approx(expected):
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _assert_vector2_approx(actual: Vector2, expected: Vector2, message: String) -> void:
	_assertion_count += 1
	if not actual.is_equal_approx(expected):
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _assert_approx(actual: float, expected: float, message: String) -> void:
	_assertion_count += 1
	if not is_equal_approx(actual, expected):
		_failures.append("%s (actual=%f expected=%f)" % [message, actual, expected])


func _assert_approx_angle(actual: float, expected: float, message: String) -> void:
	_assertion_count += 1
	if absf(angle_difference(actual, expected)) > 0.00001:
		_failures.append("%s (actual=%f expected=%f)" % [message, actual, expected])
