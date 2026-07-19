extends SceneTree

const MovementIntent = preload("res://client/controls/movement_intent.gd")
const MovementIntentState = preload("res://client/controls/movement_intent_state.gd")
const MovementWireAdapter = preload("res://client/controls/movement_wire_adapter.gd")
const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const LocalAvatarPresenter = preload("res://client/controls/local_avatar_presenter.gd")
const LocalPlayerInput = preload("res://client/controls/local_player_input.gd")
const SelectionRaycast = preload("res://client/controls/selection_raycast.gd")
const ThirdPersonCamera = preload("res://client/controls/third_person_camera.gd")

var _assertion_count := 0
var _failures: Array[String] = []


## Doble de selection_raycast: devuelve un hit predefinido sin física real, igual
## que hace el raycast auténtico al inyectar la clave "selectable" en el hit.
class _StubSelectionRaycast extends Node:
	var next_hit: Dictionary = {}
	var last_screen_position := Vector2.ZERO

	func select_from_screen(screen_position: Vector2) -> Dictionary:
		last_screen_position = screen_position
		return next_hit.duplicate(true)


func _initialize() -> void:
	call_deferred("_run_tests")


func _run_tests() -> void:
	_test_axis_normalization_and_camera_basis()
	_test_click_limit_and_intent_transitions()
	_test_wire_adapter_contract()
	_test_camera_limits()
	_test_camera_orbit_cursor_signals()
	_test_input_adapter_emits_without_moving_anchor()
	_test_left_click_targets_mob_but_not_ground()
	_test_selection_ancestor_resolution()
	_test_authoritative_reconciliation_entrypoint()
	if _failures.is_empty():
		print("METIN2_CLIENT_CONTROLS_TEST_OK assertions=%d" % _assertion_count)
		quit(0)
		return
	for failure in _failures:
		push_error(failure)
	quit(1)


func _test_axis_normalization_and_camera_basis() -> void:
	var normalized := MovementIntentState.normalized_input_axis(Vector2(1.0, 1.0))
	_assert_approx(normalized.length(), 1.0, "diagonal keyboard input is normalized")
	_assert_equal(
		MovementIntentState.normalized_input_axis(Vector2.ZERO),
		Vector2.ZERO,
		"zero keyboard input remains zero"
	)
	var direction := MovementIntentState.camera_relative_direction(
		normalized,
		Basis.IDENTITY
	)
	_assert_approx(direction.length(), 1.0, "camera-relative direction is normalized")
	_assert_vector3_approx(
		direction,
		Vector3(1.0, 0.0, -1.0).normalized(),
		"identity camera maps forward to negative Z"
	)
	_assert_approx(direction.y, 0.0, "movement intent is planar")


func _test_click_limit_and_intent_transitions() -> void:
	var state := MovementIntentState.new()
	state.max_click_preview_distance = 10.0
	_assert_equal(
		state.sample_keyboard(Vector2.ZERO, Basis.IDENTITY),
		null,
		"idle zero input emits no redundant stop"
	)

	var click: RefCounted = state.begin_click(Vector3.ZERO, Vector3(30.0, 2.0, 0.0))
	_assert_equal(click.kind, MovementIntent.Kind.MOVE_TO, "click enters MOVE_TO")
	_assert_equal(state.mode, MovementIntentState.Mode.CLICK_TARGET, "state enters click mode")
	_assert_true(click.presentation_target_was_clamped, "far click marks preview clamping")
	_assert_vector3_approx(
		click.requested_target,
		Vector3(30.0, 2.0, 0.0),
		"requested target remains available for local steering diagnostics"
	)
	_assert_vector3_approx(
		click.presentation_target,
		Vector3(10.0, 2.0, 0.0),
		"only the presentation target is range-limited"
	)

	var directional: RefCounted = state.sample_keyboard(Vector2(0.0, 1.0), Basis.IDENTITY)
	_assert_equal(directional.kind, MovementIntent.Kind.DIRECTIONAL, "WASD overrides click mode")
	_assert_equal(state.mode, MovementIntentState.Mode.DIRECTIONAL, "state enters directional mode")
	_assert_true(directional.sequence_id > click.sequence_id, "intent sequence is monotonic")
	_assert_equal(
		state.notify_click_preview_arrived(click.sequence_id),
		null,
		"arrival from superseded click is ignored"
	)

	var stop: RefCounted = state.sample_keyboard(Vector2.ZERO, Basis.IDENTITY)
	_assert_equal(stop.kind, MovementIntent.Kind.STOP, "keyboard release emits one stop transition")
	_assert_equal(state.mode, MovementIntentState.Mode.IDLE, "stop returns state to idle")
	_assert_equal(
		state.sample_keyboard(Vector2.ZERO, Basis.IDENTITY),
		null,
		"continued idle emits no stop flood"
	)

	var second_click: RefCounted = state.begin_click(Vector3.ZERO, Vector3(2.0, 0.0, 0.0))
	var arrival: RefCounted = state.notify_click_preview_arrived(second_click.sequence_id)
	_assert_equal(arrival.kind, MovementIntent.Kind.STOP, "matching click arrival emits stop")
	_assert_equal(arrival.source, &"click_preview_arrived", "arrival stop records its source")
	_assert_true(state.reset_sequence(17), "authorized session can install its declared next sequence")
	var reset_intent: RefCounted = state.sample_keyboard(Vector2(0.0, 1.0), Basis.IDENTITY)
	_assert_equal(reset_intent.sequence_id, 17, "post-reconnect input starts at the server-declared sequence")


func _test_wire_adapter_contract() -> void:
	var directional := MovementIntent.directional(7, Vector3(1.0, 0.0, -1.0))
	var directional_result := MovementWireAdapter.encode_move_intent(
		directional,
		"session-wire",
		101
	)
	_assert_true(directional_result.ok, "directional intent converts to protocol v1")
	_assert_equal(directional_result.packet.axis_x, 707, "Godot X quantizes to source X")
	_assert_equal(directional_result.packet.axis_y, 707, "negative Godot Z maps to positive source Y")
	_assert_true(
		ProtocolV1.validate_move_intent(directional_result.packet).ok,
		"wire adapter emits an exact protocol packet"
	)
	_assert_true(
		not directional_result.packet.has("requested_target"),
		"client click positions never appear on the wire"
	)

	var click := MovementIntent.move_to(
		8,
		Vector3(10.0, 0.0, 5.0),
		Vector3(10.0, 0.0, -15.0),
		Vector3(10.0, 0.0, -15.0),
		false
	)
	var click_result := MovementWireAdapter.encode_move_intent(click, "session-wire", 101)
	_assert_true(click_result.ok, "click intent converts to provisional directional steering")
	_assert_equal(click_result.packet.axis_x, 0, "click steering preserves zero source X")
	_assert_equal(click_result.packet.axis_y, 1000, "click steering uses source-axis orientation")

	var stop := MovementIntent.stop(9)
	var stop_result := MovementWireAdapter.encode_move_intent(stop, "session-wire", 101)
	_assert_equal(
		Vector2i(stop_result.packet.axis_x, stop_result.packet.axis_y),
		Vector2i.ZERO,
		"stop intent produces a zero-axis command"
	)
	_assert_true(
		not MovementWireAdapter.encode_move_intent(stop, "bad session", 101).ok,
		"wire validation rejects an invalid session identifier"
	)


func _test_camera_limits() -> void:
	_assert_approx(
		ThirdPersonCamera.clamp_distance(-100.0, 2.5, 16.0),
		2.5,
		"zoom clamps to minimum"
	)
	_assert_approx(
		ThirdPersonCamera.clamp_distance(100.0, 2.5, 16.0),
		16.0,
		"zoom clamps to maximum"
	)
	_assert_approx(
		ThirdPersonCamera.clamp_distance(7.0, 16.0, 2.5),
		7.0,
		"zoom limits tolerate reversed configuration"
	)
	_assert_approx(
		ThirdPersonCamera.clamp_pitch(-PI, 0.1, 1.2),
		0.1,
		"orbit pitch cannot cross the floor"
	)
	_assert_approx(
		ThirdPersonCamera.clamp_pitch(PI, 0.1, 1.2),
		1.2,
		"orbit pitch cannot cross the ceiling"
	)


func _test_camera_orbit_cursor_signals() -> void:
	var camera := ThirdPersonCamera.new()
	root.add_child(camera)
	# Arrays por referencia: los enteros se capturan por valor en los lambdas.
	var started := [0]
	var ended := [0]
	camera.orbit_started.connect(func() -> void: started[0] += 1)
	camera.orbit_ended.connect(func() -> void: ended[0] += 1)

	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_RIGHT
	press.pressed = true
	camera._unhandled_input(press)
	_assert_equal(started[0], 1, "right button press starts orbit once")
	camera._unhandled_input(press)
	_assert_equal(started[0], 1, "redundant right press does not re-emit orbit start")
	_assert_equal(ended[0], 0, "orbit stays active while right button is held")

	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_RIGHT
	release.pressed = false
	camera._unhandled_input(release)
	_assert_equal(ended[0], 1, "right button release ends orbit once")
	camera._unhandled_input(release)
	_assert_equal(ended[0], 1, "redundant release does not re-emit orbit end")

	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	camera._unhandled_input(wheel)
	_assert_equal(started[0], 1, "wheel zoom never toggles the orbit cursor")
	camera.free()


func _test_input_adapter_emits_without_moving_anchor() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	var anchor := Node3D.new()
	root.add_child(anchor)
	var input_adapter := LocalPlayerInput.new()
	root.add_child(input_adapter)
	input_adapter.configure(camera, anchor, null)
	var captured: Array[RefCounted] = []
	input_adapter.movement_intent_generated.connect(
		func(intent: RefCounted) -> void: captured.append(intent)
	)

	Input.action_press(&"move_forward", 1.0)
	input_adapter._physics_process(1.0 / 60.0)
	Input.action_release(&"move_forward")
	input_adapter._physics_process(1.0 / 60.0)
	_assert_equal(captured.size(), 2, "WASD press/release emits direction then stop")
	_assert_equal(captured[0].kind, MovementIntent.Kind.DIRECTIONAL, "WASD emits directional intent")
	_assert_equal(captured[1].kind, MovementIntent.Kind.STOP, "WASD release emits stop intent")
	_assert_vector3_approx(anchor.position, Vector3.ZERO, "input adapter never moves presentation anchor")

	input_adapter.request_click_move(Vector3(100.0, 0.0, 0.0))
	_assert_equal(captured.size(), 3, "click-to-move emits one intent")
	_assert_equal(captured[2].kind, MovementIntent.Kind.MOVE_TO, "click emits MOVE_TO")
	_assert_true(captured[2].presentation_target_was_clamped, "click preview obeys local safety limit")
	_assert_vector3_approx(anchor.position, Vector3.ZERO, "click adapter still does not move anchor")

	input_adapter.free()
	anchor.free()
	camera.free()


func _test_left_click_targets_mob_but_not_ground() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	var anchor := Node3D.new()
	root.add_child(anchor)
	var stub := _StubSelectionRaycast.new()
	root.add_child(stub)
	var input_adapter := LocalPlayerInput.new()
	root.add_child(input_adapter)
	input_adapter.configure(camera, anchor, stub)

	var attacks: Array[int] = []
	input_adapter.target_attack_requested.connect(
		func(entity_id: int) -> void: attacks.append(entity_id)
	)
	var intents: Array[RefCounted] = []
	input_adapter.movement_intent_generated.connect(
		func(intent: RefCounted) -> void: intents.append(intent)
	)

	# Mob seleccionable: el presentador publica kind/entity_id en meta. El click
	# izquierdo selecciona (vía raycast) y además solicita el ataque al objetivo.
	var mob := _make_selectable("mob", 4242)
	stub.next_hit = {"selectable": mob, "position": Vector3(3.0, 0.0, 0.0)}
	input_adapter._select_or_move(Vector2(120.0, 80.0))
	_assert_equal(attacks.size(), 1, "left click on a mob requests exactly one attack")
	_assert_equal(attacks[0], 4242, "attack targets the selected mob entity_id")
	_assert_true(intents.is_empty(), "selecting a mob never emits movement")

	# NPC seleccionable: mismo camino de selección pero SIN ataque (heurística
	# mob-vs-NPC por meta "kind").
	var npc := _make_selectable("npc", 9001)
	stub.next_hit = {"selectable": npc, "position": Vector3(1.0, 0.0, 0.0)}
	input_adapter._select_or_move(Vector2(64.0, 64.0))
	_assert_equal(attacks.size(), 1, "selecting an NPC does not request an attack")
	_assert_true(intents.is_empty(), "selecting an NPC never emits movement")

	# Click en el suelo (sin selectable): movimiento, jamás ataque.
	stub.next_hit = {"selectable": null, "position": Vector3(50.0, 0.0, 0.0)}
	input_adapter._select_or_move(Vector2(5.0, 5.0))
	_assert_equal(attacks.size(), 1, "a ground click never requests an attack")
	_assert_equal(intents.size(), 1, "a ground click emits exactly one movement intent")
	_assert_equal(intents[0].kind, MovementIntent.Kind.MOVE_TO, "a ground click emits MOVE_TO")

	mob.free()
	npc.free()
	input_adapter.free()
	stub.free()
	anchor.free()
	camera.free()


func _make_selectable(kind: String, entity_id: int) -> Node3D:
	# Emula los metadatos que world_entity_presenter.configure publica en un mob/NPC.
	var selectable := Node3D.new()
	root.add_child(selectable)
	selectable.add_to_group(&"client_selectable")
	selectable.set_meta("kind", kind)
	selectable.set_meta("entity_id", entity_id)
	return selectable


func _test_selection_ancestor_resolution() -> void:
	var selectable := Node3D.new()
	selectable.name = "SelectableTestRoot"
	root.add_child(selectable)
	selectable.add_to_group(&"client_selectable")
	var nested_collision := Node3D.new()
	selectable.add_child(nested_collision)
	_assert_equal(
		SelectionRaycast.find_selectable(nested_collision),
		selectable,
		"selection walks from collider child to selectable owner"
	)
	selectable.free()


func _test_authoritative_reconciliation_entrypoint() -> void:
	var presenter := LocalAvatarPresenter.new()
	root.add_child(presenter)
	presenter.global_position = Vector3.ZERO
	presenter.hard_snap_distance = 4.0
	_assert_true(
		presenter.apply_authoritative_snapshot(Vector3(10.0, 0.0, 0.0), 5),
		"new authoritative snapshot is accepted"
	)
	_assert_vector3_approx(
		presenter.global_position,
		Vector3(10.0, 0.0, 0.0),
		"large server error hard-snaps presentation"
	)
	_assert_true(
		not presenter.apply_authoritative_snapshot(Vector3.ZERO, 4),
		"stale authoritative snapshot is rejected"
	)
	_assert_vector3_approx(
		presenter.global_position,
		Vector3(10.0, 0.0, 0.0),
		"stale snapshot cannot rewind presentation"
	)
	_assert_true(
		presenter.apply_authoritative_snapshot(Vector3(11.0, 0.0, 0.0), 6),
		"new small correction is accepted"
	)
	_assert_vector3_approx(
		presenter.get_reconciliation_remaining(),
		Vector3(1.0, 0.0, 0.0),
		"small error is queued for smooth presentation reconciliation"
	)
	var direction_intent: RefCounted = MovementIntent.directional(7, Vector3(2.0, 0.0, 0.0))
	_assert_true(presenter.submit_local_intent(direction_intent), "valid local intent is previewed")
	_assert_equal(
		presenter.get_active_kind(),
		MovementIntent.Kind.DIRECTIONAL,
		"preview state records intent without claiming authority"
	)
	presenter.free()


func _assert_true(value: bool, message: String) -> void:
	_assertion_count += 1
	if not value:
		_failures.append(message)


func _assert_equal(actual: Variant, expected: Variant, message: String) -> void:
	_assertion_count += 1
	if actual != expected:
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])


func _assert_approx(actual: float, expected: float, message: String) -> void:
	_assertion_count += 1
	if not is_equal_approx(actual, expected):
		_failures.append("%s (actual=%f expected=%f)" % [message, actual, expected])


func _assert_vector3_approx(actual: Vector3, expected: Vector3, message: String) -> void:
	_assertion_count += 1
	if not actual.is_equal_approx(expected):
		_failures.append("%s (actual=%s expected=%s)" % [message, actual, expected])
