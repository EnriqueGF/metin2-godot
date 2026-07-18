extends Node

const MovementIntentState = preload("res://client/controls/movement_intent_state.gd")

## Adaptador Input -> intención. No mueve nodos ni decide si una orden es válida en servidor.

signal movement_intent_generated(intent: RefCounted)

var camera: Camera3D
var presentation_anchor: Node3D
var selection_raycast: Node
var intent_state := MovementIntentState.new()


func _ready() -> void:
	_ensure_default_input_actions()


func _physics_process(_delta: float) -> void:
	if camera == null or not is_instance_valid(camera):
		return
	var raw_axis := Vector2(
		Input.get_axis(&"move_left", &"move_right"),
		Input.get_axis(&"move_backward", &"move_forward")
	)
	var intent: Variant = intent_state.sample_keyboard(raw_axis, camera.global_basis)
	_emit_intent(intent)


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	var button := event as InputEventMouseButton
	if not button.pressed:
		return
	if button.button_index == MOUSE_BUTTON_LEFT:
		_select_or_move(button.position)
	elif button.button_index == MOUSE_BUTTON_RIGHT:
		_move_to_raycast_hit(button.position)


func configure(
	new_camera: Camera3D,
	new_presentation_anchor: Node3D,
	new_selection_raycast: Node
) -> void:
	camera = new_camera
	presentation_anchor = new_presentation_anchor
	selection_raycast = new_selection_raycast
	if presentation_anchor != null and presentation_anchor.has_signal("preview_target_reached"):
		var callback := Callable(self, "_on_preview_target_reached")
		if not presentation_anchor.is_connected("preview_target_reached", callback):
			presentation_anchor.connect("preview_target_reached", callback)


func request_click_move(requested_target: Vector3) -> void:
	if presentation_anchor == null or not is_instance_valid(presentation_anchor):
		return
	var intent := intent_state.begin_click(
		presentation_anchor.global_position,
		requested_target
	)
	_emit_intent(intent)


func cancel_current_intent(source: StringName = &"cancel") -> void:
	_emit_intent(intent_state.cancel(source))


func _select_or_move(screen_position: Vector2) -> void:
	if selection_raycast == null:
		return
	var hit: Dictionary = selection_raycast.call("select_from_screen", screen_position)
	if hit.is_empty() or hit.get("selectable") != null:
		return
	if hit.has("position"):
		request_click_move(hit["position"] as Vector3)


func _move_to_raycast_hit(screen_position: Vector2) -> void:
	if selection_raycast == null:
		return
	var hit: Dictionary = selection_raycast.call("raycast", screen_position)
	if hit.has("position"):
		request_click_move(hit["position"] as Vector3)


func _on_preview_target_reached(sequence_id: int) -> void:
	_emit_intent(intent_state.notify_click_preview_arrived(sequence_id))


func _emit_intent(intent: Variant) -> void:
	if intent == null:
		return
	movement_intent_generated.emit(intent as RefCounted)


func _ensure_default_input_actions() -> void:
	_ensure_key_action(&"move_forward", KEY_W)
	_ensure_key_action(&"move_backward", KEY_S)
	_ensure_key_action(&"move_left", KEY_A)
	_ensure_key_action(&"move_right", KEY_D)


static func _ensure_key_action(action: StringName, physical_keycode: Key) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	if not InputMap.action_get_events(action).is_empty():
		return
	var key_event := InputEventKey.new()
	key_event.physical_keycode = physical_keycode
	InputMap.action_add_event(action, key_event)
