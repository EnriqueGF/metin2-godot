extends SceneTree

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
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
const OnlineClientRoot = preload("res://client/online/online_client_root.gd")
const MockOnlineClientTransport = preload(
	"res://client/online/transport/mock_online_transport.gd"
)

var _assertion_count := 0
var _failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run_tests")


func _run_tests() -> void:
	_test_source_transform_all_cities()
	_test_rotation_and_direction_contract()
	_test_reducer_rejects_unconfirmed_or_malformed_state()
	_test_snapshot_registry_local_remote_and_map_change()
	_test_combined_city_loader_all_six()
	_test_root_mock_flow_and_hud_commands()
	_test_sandbox_scene_instantiates()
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
			{"ok": true, "session_id": "session-valid", "characters": []},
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
				},
			},
		),
		"confirmed Warrior is inserted",
	)
	_assert_true(
		not state.apply_transport_response(
			OnlineCommands.SELECT_CHARACTER,
			{
				"ok": true,
				"character_id": 8,
				"map_id": 1,
				"hp": 200,
				"max_hp": 100,
			},
		),
		"malformed world state rejects character selection atomically",
	)
	_assert_equal(
		state.phase,
		OnlineClientState.Phase.CHARACTER_LIST,
		"rejected selection does not enter world",
	)
	_assert_equal(state.selected_character_id, 0, "rejected selection does not choose character")
	_assert_true(
		not state.apply_transport_response(
			OnlineCommands.SEND_CHAT,
			{"ok": true, "entry": {"sender": "x", "message": "unconfirmed phase"}},
		),
		"world HUD state cannot mutate before selection",
	)
	_assert_equal(state.chat_entries.size(), 0, "rejected chat does not mutate log")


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
	client.hud.login_requested.emit("test", "test")
	_assert_equal(
		client.state.phase,
		OnlineClientState.Phase.CHARACTER_LIST,
		"HUD login signal reaches transport and reducer",
	)
	client.hud.create_warrior_requested.emit("Ares")
	_assert_equal(client.state.characters.size(), 1, "HUD creates one confirmed Warrior")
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
	client.hud.chat_requested.emit("Hola desde Alpha")
	_assert_equal(client.state.chat_entries.size(), 1, "confirmed HUD chat reaches log")
	client.hud.use_item_requested.emit(0)
	_assert_equal(
		int(client.state.inventory[0].quantity),
		2,
		"confirmed item use updates inventory",
	)
	client.hud.equip_item_requested.emit(1)
	_assert_equal(
		str(client.state.equipment.weapon.name),
		"Espada (placeholder de datos)",
		"confirmed equip updates equipment",
	)
	var gold_before: int = client.state.gold
	client.hud.shop_buy_requested.emit(27001)
	_assert_equal(client.state.gold, gold_before - 50, "confirmed NPC purchase spends gold")
	client.hud.quest_accept_requested.emit("intro_city_guard")
	_assert_equal(str(client.state.quest.status), "active", "confirmed intro quest becomes active")
	client.hud.travel_requested.emit(3)
	_assert_equal(client.state.active_map_id, 3, "confirmed travel reaches City2")
	_assert_equal(client.city_loader.active_map_id, 3, "travel loads composed City2 content")
	_assert_equal(client.avatar_registry.active_map_id, 3, "travel snapshot changes presentation map")
	_assert_equal(client.avatar_registry.remote_avatars.size(), 0, "old-map player disappears after travel")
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
	ack_sequence: int
) -> Dictionary:
	return {
		"entity_id": entity_id,
		"character_id": character_id,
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


func _assert_approx_angle(actual: float, expected: float, message: String) -> void:
	_assertion_count += 1
	if absf(angle_difference(actual, expected)) > 0.00001:
		_failures.append("%s (actual=%f expected=%f)" % [message, actual, expected])
