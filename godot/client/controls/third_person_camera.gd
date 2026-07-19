extends Node3D

## Cámara de presentación local estilo Metin2: arrastrar con el botón derecho
## (o el central) para orbitar y rueda para acercar/alejar.

## Se emiten al empezar/terminar el arrastre con el botón derecho (el gesto de
## giro de Metin2) para que el gestor de cursor conmute al icono de giro. La
## de-duplicación en `_set_orbiting` evita reemitir en cada evento.
signal orbit_started
signal orbit_ended

# Valores por defecto canónicos del cliente original (game.py:70-72):
# cameraDistance=1550 (15.5 m), cameraPitch=27°, cameraRotation=0°.
@export var distance := 15.5
@export var minimum_distance := 2.5
@export var maximum_distance := 25.0
@export var yaw_radians := deg_to_rad(0.0)
@export var pitch_radians := deg_to_rad(27.0)
@export var minimum_pitch_radians := deg_to_rad(8.0)
@export var maximum_pitch_radians := deg_to_rad(72.0)
@export var focus_height := 1.25
@export var orbit_radians_per_pixel := 0.006
@export var zoom_step := 0.85
@export var follow_smoothing := 18.0

var target: Node3D
var _camera: Camera3D
var _smoothed_focus := Vector3.ZERO
var _has_smoothed_focus := false
var _orbiting := false


func _ready() -> void:
	_camera = get_node_or_null("Camera3D") as Camera3D
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = "Camera3D"
		add_child(_camera)
	_camera.current = true
	_camera.near = 0.08
	_camera.far = 2500.0
	distance = clamp_distance(distance, minimum_distance, maximum_distance)
	pitch_radians = clamp_pitch(
		pitch_radians,
		minimum_pitch_radians,
		maximum_pitch_radians
	)
	_update_camera(1.0)


func _process(delta: float) -> void:
	_update_camera(delta)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		# Botón derecho (como en Metin2) o central para orbitar.
		var orbit_mask := MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE
		if motion.button_mask & orbit_mask:
			orbit_by_pixels(motion.relative)
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		# El botón derecho es el gesto de giro de Metin2: avisa al gestor de
		# cursor al pulsar y al soltar para conmutar el icono de giro.
		if button.button_index == MOUSE_BUTTON_RIGHT:
			_set_orbiting(button.pressed)
			return
		if not button.pressed:
			return
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by_steps(-1.0)
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by_steps(1.0)


func _set_orbiting(active: bool) -> void:
	if active == _orbiting:
		return
	_orbiting = active
	if active:
		orbit_started.emit()
	else:
		orbit_ended.emit()


func set_target(new_target: Node3D) -> void:
	target = new_target
	_has_smoothed_focus = false
	_update_camera(1.0)


func get_camera() -> Camera3D:
	return _camera


func orbit_by_pixels(relative_motion: Vector2) -> void:
	yaw_radians = wrapf(
		yaw_radians - relative_motion.x * orbit_radians_per_pixel,
		-PI,
		PI
	)
	pitch_radians = clamp_pitch(
		pitch_radians - relative_motion.y * orbit_radians_per_pixel,
		minimum_pitch_radians,
		maximum_pitch_radians
	)


func zoom_by_steps(steps: float) -> void:
	distance = clamp_distance(
		distance + steps * zoom_step,
		minimum_distance,
		maximum_distance
	)


func _update_camera(delta: float) -> void:
	if _camera == null:
		return
	var desired_focus := global_position + Vector3.UP * focus_height
	if target != null and is_instance_valid(target):
		desired_focus = target.global_position + Vector3.UP * focus_height
	if not _has_smoothed_focus:
		_smoothed_focus = desired_focus
		_has_smoothed_focus = true
	else:
		var weight := 1.0 - exp(-follow_smoothing * maxf(delta, 0.0))
		_smoothed_focus = _smoothed_focus.lerp(desired_focus, weight)

	var horizontal_radius := cos(pitch_radians) * distance
	var offset := Vector3(
		sin(yaw_radians) * horizontal_radius,
		sin(pitch_radians) * distance,
		cos(yaw_radians) * horizontal_radius
	)
	_camera.global_position = _smoothed_focus + offset
	_camera.look_at(_smoothed_focus, Vector3.UP)


static func clamp_distance(value: float, minimum: float, maximum: float) -> float:
	var lower := minf(minimum, maximum)
	var upper := maxf(minimum, maximum)
	return clampf(value, lower, upper)

static func clamp_pitch(value: float, minimum: float, maximum: float) -> float:
	var lower := minf(minimum, maximum)
	var upper := maxf(minimum, maximum)
	return clampf(value, lower, upper)
