extends Node

const MovementIntentState = preload("res://client/controls/movement_intent_state.gd")

## Adaptador Input -> intención. No mueve nodos ni decide si una orden es válida en servidor.

signal movement_intent_generated(intent: RefCounted)
## Click izquierdo sobre un mob: mover-y-atacar (mousemodule.py). El root la
## conecta a request_select_target(entity_id) + request_attack().
signal target_attack_requested(entity_id: int)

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
	# Durante el ataque el original ignora las teclas de dirección por completo
	# (triple guarda isLock: PythonPlayerInputKeyboard.cpp:67-70,
	# PythonPlayerInput.cpp:457-459, InstanceBaseMovement.cpp:293-305) y lanzar el
	# golpe cancela el click-móvil (NEW_Attack: EndWalking, InstanceBaseBattle.cpp:
	# 355-372). El eje se anula ANTES de emitir la intención: el servidor recibe
	# stop, y como el muestreo es por frame (igual que el reenvío del original,
	# PythonPlayerInputMouse.cpp:382-386), la tecla mantenida reanuda el movimiento
	# sola en cuanto la motion termina.
	if _presentation_attacking():
		if intent_state.mode == MovementIntentState.Mode.CLICK_TARGET:
			cancel_current_intent(&"attack_lock")
			return
		raw_axis = Vector2.ZERO
	var intent: Variant = intent_state.sample_keyboard(raw_axis, camera.global_basis)
	_emit_intent(intent)


# ¿El avatar local está reproduciendo una motion de ataque? (isLock del original)
func _presentation_attacking() -> bool:
	return (
		presentation_anchor != null
		and is_instance_valid(presentation_anchor)
		and presentation_anchor.has_method("is_attacking")
		and bool(presentation_anchor.call("is_attacking"))
	)


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	var button := event as InputEventMouseButton
	if not button.pressed:
		return
	# Izquierdo: seleccionar entidad o mover al suelo. El botón derecho queda
	# reservado a la cámara (orbitar), como en Metin2.
	if button.button_index == MOUSE_BUTTON_LEFT:
		_select_or_move(button.position)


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
	if hit.is_empty():
		return
	var selectable := hit.get("selectable") as Node
	if selectable != null:
		# El raycast ya aplicó la selección. Si el objetivo es un mob atacable,
		# derivamos además el ataque; el resto (NPC, drop, otros jugadores) solo
		# se selecciona, como reserva la fuente original.
		_maybe_request_target_attack(selectable)
		return
	if hit.has("position"):
		request_click_move(hit["position"] as Vector3)


func _maybe_request_target_attack(selectable: Node) -> void:
	# Heurística mob-vs-NPC por metadatos publicados en el presentador de mundo
	# (world_entity_presenter.configure: set_meta("kind"/"entity_id")). Solo los
	# mobs son atacables por click izquierdo. Fail-closed: sin meta "kind" == "mob"
	# o sin entity_id > 0 no se emite ataque (otros jugadores/NPC/drops quedan
	# solo seleccionados). Los mobs muertos no tienen colisión, así que un impacto
	# de rayo implica un mob vivo.
	if not is_instance_valid(selectable):
		return
	if not selectable.has_meta("kind") or str(selectable.get_meta("kind")) != "mob":
		return
	if not selectable.has_meta("entity_id"):
		return
	var entity_id := int(selectable.get_meta("entity_id"))
	if entity_id <= 0:
		return
	target_attack_requested.emit(entity_id)


func _on_preview_target_reached(sequence_id: int) -> void:
	_emit_intent(intent_state.notify_click_preview_arrived(sequence_id))


func _emit_intent(intent: Variant) -> void:
	if intent == null:
		return
	movement_intent_generated.emit(intent as RefCounted)


func _ensure_default_input_actions() -> void:
	# WASD + flechas de dirección, como el cliente original (game.py bindea ambas).
	_ensure_key_action(&"move_forward", [KEY_W, KEY_UP])
	_ensure_key_action(&"move_backward", [KEY_S, KEY_DOWN])
	_ensure_key_action(&"move_left", [KEY_A, KEY_LEFT])
	_ensure_key_action(&"move_right", [KEY_D, KEY_RIGHT])


static func _ensure_key_action(action: StringName, physical_keycodes: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	if not InputMap.action_get_events(action).is_empty():
		return
	for physical_keycode: Key in physical_keycodes:
		var key_event := InputEventKey.new()
		key_event.physical_keycode = physical_keycode
		InputMap.action_add_event(action, key_event)
