extends RefCounted

const ProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const PlayerState = preload("res://shared/domain/player_state.gd")

# Velocidad de carrera canónica del guerrero, derivada del root motion de su
# animación: bin/pack/.../pc/warrior/general/run.msa → Accumulation 300 unidades
# en MotionDuration 0.666667 s = 450 u/s = 4.5 m/s. A 20 Hz eso serían 22.5
# u/tick (fraccionario); usamos 440 u/s = 22 u/tick exacto (~4.4 m/s, <2% del
# canónico, imperceptible) para casar la animación de correr con el suelo y
# evitar el foot-sliding, manteniendo aritmética entera por tick.
const TICK_RATE_HZ := 20
const FIXED_DELTA_SECONDS := 1.0 / TICK_RATE_HZ
const DEFAULT_MOVE_SPEED_UNITS_PER_SECOND := 440
const MOVE_UNITS_PER_TICK := float(DEFAULT_MOVE_SPEED_UNITS_PER_SECOND) / TICK_RATE_HZ
const MAX_PLAYERS := 128
const MAX_PLAYER_ENTITY_ID := 999_999

var tick: int = 0
var repository: RefCounted
var position_validator: Callable

var _next_entity_id: int = 1
var _snapshot_sequence: int = 0
var _players_by_entity: Dictionary = {}
var _entity_by_session: Dictionary = {}
var _entity_by_character: Dictionary = {}


func _init(character_repository: RefCounted = null) -> void:
	repository = character_repository
	position_validator = Callable(CityMapRules, "contains")


func set_position_validator(validator: Callable) -> void:
	position_validator = validator if validator.is_valid() else Callable(CityMapRules, "contains")


func join_player(session_id: String, character_id: int) -> Dictionary:
	if not ProtocolV1.is_valid_session_id(session_id):
		return _failure("INVALID_SESSION")
	if character_id < 1 or character_id > ProtocolV1.MAX_SEQUENCE:
		return _failure("INVALID_CHARACTER")

	if _entity_by_session.has(session_id):
		var bound_entity_id: int = _entity_by_session[session_id]
		var bound_state = _players_by_entity[bound_entity_id]
		if bound_state.character_id != character_id:
			return _failure("SESSION_ALREADY_BOUND")
		return _success({
			"entity_id": bound_entity_id,
			"reconnected": false,
			"already_joined": true,
			"next_input_sequence": bound_state.last_input_sequence + 1,
			"position_recovered": false,
		})

	# Auth is expected to authorize this call. A newer authorized transport for
	# an online character replaces only the session binding and reuses the entity;
	# this prevents reconnect races from cloning the player in the zone.
	if _entity_by_character.has(character_id):
		var existing_entity_id: int = _entity_by_character[character_id]
		var existing_state = _players_by_entity[existing_entity_id]
		_entity_by_session.erase(existing_state.session_id)
		existing_state.reset_session(session_id)
		_entity_by_session[session_id] = existing_entity_id
		return _success({
			"entity_id": existing_entity_id,
			"reconnected": true,
			"already_joined": false,
			"next_input_sequence": 1,
			"position_recovered": false,
		})

	if _players_by_entity.size() >= MAX_PLAYERS:
		return _failure("WORLD_FULL")
	if repository == null:
		return _failure("PERSISTENCE_UNAVAILABLE")
	var load_result: Dictionary = repository.load_character(character_id)
	if not load_result.ok:
		return _failure("PERSISTENCE_%s" % load_result.code)
	var state = load_result.state if load_result.found else PlayerState.create_default(character_id)
	if state.character_id != character_id:
		return _failure("PERSISTENCE_CHARACTER_MISMATCH")
	return _attach_new_state(session_id, state, load_result.found)


func join_preloaded_player(session_id: String, state: RefCounted) -> Dictionary:
	## Aggregate integration seam. The caller owns persistence; this method only
	## validates and attaches the movement projection to the live simulation.
	if not ProtocolV1.is_valid_session_id(session_id):
		return _failure("INVALID_SESSION")
	if state == null or not state.has_method("to_persisted_dict"):
		return _failure("INVALID_CHARACTER_STATE")
	var normalized_result := PlayerState.from_persisted_dict(state.to_persisted_dict())
	if not normalized_result.ok:
		return _failure(normalized_result.code)
	var normalized_state = normalized_result.state
	# La clase no se persiste en la proyección de movimiento, así que la
	# normalización la pierde: la reponemos desde el estado entrante (que el
	# coordinador ya fijó). Fail-closed al "warrior" por defecto si no viene.
	var incoming_class: Variant = state.get("class_id")
	if typeof(incoming_class) == TYPE_STRING and not incoming_class.is_empty():
		normalized_state.class_id = incoming_class
	var character_id: int = normalized_state.character_id

	if _entity_by_session.has(session_id):
		var bound_entity_id: int = _entity_by_session[session_id]
		var bound_state = _players_by_entity[bound_entity_id]
		if bound_state.character_id != character_id:
			return _failure("SESSION_ALREADY_BOUND")
		return _success({
			"entity_id": bound_entity_id,
			"reconnected": false,
			"already_joined": true,
			"next_input_sequence": bound_state.last_input_sequence + 1,
			"position_recovered": false,
		})
	if _entity_by_character.has(character_id):
		var existing_entity_id: int = _entity_by_character[character_id]
		var existing_state = _players_by_entity[existing_entity_id]
		_entity_by_session.erase(existing_state.session_id)
		existing_state.reset_session(session_id)
		_entity_by_session[session_id] = existing_entity_id
		return _success({
			"entity_id": existing_entity_id,
			"reconnected": true,
			"already_joined": false,
			"next_input_sequence": 1,
			"position_recovered": false,
		})
	if _players_by_entity.size() >= MAX_PLAYERS:
		return _failure("WORLD_FULL")
	return _attach_new_state(session_id, normalized_state, true)


func leave_player(session_id: String) -> Dictionary:
	if not _entity_by_session.has(session_id):
		return _failure("SESSION_NOT_JOINED")
	var entity_id: int = _entity_by_session[session_id]
	var state = _players_by_entity[entity_id]
	if repository == null:
		return _failure("PERSISTENCE_UNAVAILABLE")
	var save_result: Dictionary = repository.save_character(state)
	if not save_result.ok:
		return _failure("PERSISTENCE_%s" % save_result.code)

	_detach_entity(entity_id, state)
	return _success({"entity_id": entity_id, "character_id": state.character_id})


func detach_player_without_persistence(session_id: String) -> Dictionary:
	## Aggregate integration seam. Persistence is deliberately handled by the
	## coordinator so movement and gameplay are written as one transaction.
	if not _entity_by_session.has(session_id):
		return _failure("SESSION_NOT_JOINED")
	var entity_id: int = _entity_by_session[session_id]
	var state = _players_by_entity[entity_id]
	_detach_entity(entity_id, state)
	return _success({
		"entity_id": entity_id,
		"character_id": state.character_id,
		"state": state,
	})


func submit_move(packet: Variant) -> Dictionary:
	var validation := ProtocolV1.validate_move_intent(packet)
	if not validation.ok:
		return _failure(validation.code)
	var command: Dictionary = validation.value
	if not _entity_by_session.has(command.session_id):
		return _failure("SESSION_NOT_JOINED")
	var entity_id: int = _entity_by_session[command.session_id]
	var state = _players_by_entity[entity_id]
	if state.character_id != command.character_id:
		return _failure("CHARACTER_SESSION_MISMATCH")
	if command.sequence == state.last_input_sequence:
		return _failure("DUPLICATE_SEQUENCE")
	if command.sequence < state.last_input_sequence:
		return _failure("STALE_SEQUENCE")
	if command.sequence > state.last_input_sequence + ProtocolV1.MAX_SEQUENCE_ADVANCE:
		return _failure("SEQUENCE_GAP_TOO_LARGE")

	var axis := Vector2(command.axis_x, command.axis_y) / float(ProtocolV1.MAX_AXIS)
	if axis.length_squared() > 1.0:
		axis = axis.normalized()
	state.move_axis = axis
	state.last_input_sequence = command.sequence
	return _success({"entity_id": entity_id, "ack_sequence": command.sequence})


func tick_once() -> void:
	if tick < ProtocolV1.MAX_SEQUENCE:
		tick += 1
	else:
		tick = 0
	var entity_ids: Array = _players_by_entity.keys()
	entity_ids.sort()
	for entity_id in entity_ids:
		_integrate_player(_players_by_entity[entity_id])


func build_snapshot() -> Dictionary:
	return _build_snapshot_for_map(0)


func build_snapshot_for_character(character_id: int) -> Dictionary:
	if not _entity_by_character.has(character_id):
		return _failure("CHARACTER_NOT_FOUND")
	var state = _players_by_entity[_entity_by_character[character_id]]
	return _build_snapshot_for_map(state.map_id)


func _build_snapshot_for_map(map_id: int) -> Dictionary:
	_snapshot_sequence = 1 if _snapshot_sequence >= ProtocolV1.MAX_SEQUENCE else _snapshot_sequence + 1
	var players: Array[Dictionary] = []
	var entity_ids: Array = _players_by_entity.keys()
	entity_ids.sort()
	for entity_id in entity_ids:
		var state = _players_by_entity[entity_id]
		if map_id > 0 and state.map_id != map_id:
			continue
		players.append({
			"entity_id": state.entity_id,
			"character_id": state.character_id,
			# Clase canónica del jugador para que los remotos rendericen su clase.
			# Fail-closed a "warrior" (valor por defecto de PlayerState) cuando la
			# ruta de entrada no la fija; el coordinador la inyecta desde el estado
			# autoritativo de gameplay/el summary.
			"class_id": state.class_id,
			"map_id": state.map_id,
			"position_x": state.position.x,
			"position_y": state.position.y,
			"rotation_tenths": state.rotation_tenths,
			"ack_sequence": state.last_input_sequence,
		})
	var snapshot := {
		"protocol_version": ProtocolV1.VERSION,
		"type": ProtocolV1.WORLD_SNAPSHOT,
		"tick": tick,
		"sequence": _snapshot_sequence,
		"players": players,
	}
	var validation := ProtocolV1.validate_snapshot(snapshot)
	if not validation.ok:
		return _failure("SNAPSHOT_INVARIANT_FAILED")
	return _success(validation.value)


func save_all() -> Dictionary:
	var failures: Array[Dictionary] = []
	var entity_ids: Array = _players_by_entity.keys()
	entity_ids.sort()
	for entity_id in entity_ids:
		var state = _players_by_entity[entity_id]
		var result: Dictionary = repository.save_character(state)
		if not result.ok:
			failures.append({"character_id": state.character_id, "code": result.code})
	if not failures.is_empty():
		return {"ok": false, "code": "PERSISTENCE_FAILURES", "value": failures}
	return _success({"saved": entity_ids.size()})


func player_count() -> int:
	return _players_by_entity.size()


func player_for_character(character_id: int):
	if not _entity_by_character.has(character_id):
		return null
	return _players_by_entity[_entity_by_character[character_id]]


func player_for_session(session_id: String):
	if not _entity_by_session.has(session_id):
		return null
	return _players_by_entity[_entity_by_session[session_id]]


func character_ids() -> Array:
	var result: Array = _entity_by_character.keys()
	result.sort()
	return result


func sync_character_location(
	character_id: int,
	map_id: int,
	position: Vector2i,
	is_dead: bool = false
) -> Dictionary:
	## Trusted aggregate seam used after travel, death and respawn. A map change
	## always cancels the old movement intent so it cannot continue on arrival.
	var state = player_for_character(character_id)
	if state == null:
		return _failure("CHARACTER_NOT_FOUND")
	if not CityMapRules.contains(map_id, position):
		return _failure("POSITION_OUTSIDE_MAP")
	if not position_validator.call(map_id, position):
		return _failure("POSITION_BLOCKED")
	var map_changed: bool = state.map_id != map_id
	state.map_id = map_id
	state.position = position
	if map_changed or is_dead:
		state.move_axis = Vector2.ZERO
		state.movement_remainder = Vector2.ZERO
	return _success({"map_id": map_id, "position": position})


func _integrate_player(state: RefCounted) -> void:
	# Candado de movimiento del ataque (isLock del original): mientras dura, el axis
	# recibido se ignora por completo (no se integra). El axis en sí se conserva, así
	# la tecla mantenida reanuda el movimiento sola al expirar el candado, como el
	# reenvío por frame del cliente original (PythonPlayerInputMouse.cpp:382-386).
	if state.move_lock_ticks > 0:
		state.move_lock_ticks -= 1
		state.movement_remainder = Vector2.ZERO
		return
	if state.move_axis.is_zero_approx():
		state.movement_remainder = Vector2.ZERO
		return
	var exact_step: Vector2 = (
		state.move_axis * MOVE_UNITS_PER_TICK * (float(state.speed_percent) / 100.0)
		+ state.movement_remainder
	)
	var integer_step := Vector2i(roundi(exact_step.x), roundi(exact_step.y))
	state.movement_remainder = exact_step - Vector2(integer_step)
	if integer_step == Vector2i.ZERO:
		return

	var bounds := CityMapRules.bounds_for(state.map_id)
	var maximum := bounds.end - Vector2i.ONE
	var candidate := Vector2i(
		clampi(state.position.x + integer_step.x, bounds.position.x, maximum.x),
		clampi(state.position.y + integer_step.y, bounds.position.y, maximum.y)
	)
	if not position_validator.call(state.map_id, candidate):
		state.movement_remainder = Vector2.ZERO
		return
	state.position = candidate
	var degrees := fposmod(rad_to_deg(atan2(state.move_axis.y, state.move_axis.x)), 360.0)
	state.rotation_tenths = clampi(roundi(degrees * 10.0), 0, 3599)


func _allocate_entity_id() -> int:
	if _next_entity_id > MAX_PLAYER_ENTITY_ID:
		return 0
	var allocated := _next_entity_id
	_next_entity_id += 1
	return allocated


func _attach_new_state(session_id: String, state: RefCounted, recovered_if_changed: bool) -> Dictionary:
	var original_position: Vector2i = state.position
	if not position_validator.call(state.map_id, state.position):
		var safe_spawn := CityMapRules.default_spawn(state.map_id)
		if not position_validator.call(state.map_id, safe_spawn):
			return _failure("NO_WALKABLE_CHARACTER_SPAWN")
		state.position = safe_spawn
	var entity_id := _allocate_entity_id()
	if entity_id == 0:
		return _failure("ENTITY_ID_EXHAUSTED")
	state.entity_id = entity_id
	state.reset_session(session_id)
	_players_by_entity[entity_id] = state
	_entity_by_session[session_id] = entity_id
	_entity_by_character[state.character_id] = entity_id
	return _success({
		"entity_id": entity_id,
		"reconnected": false,
		"already_joined": false,
		"next_input_sequence": 1,
		"position_recovered": recovered_if_changed and state.position != original_position,
	})


func _detach_entity(entity_id: int, state: RefCounted) -> void:
	_entity_by_session.erase(state.session_id)
	_entity_by_character.erase(state.character_id)
	_players_by_entity.erase(entity_id)
	state.reset_session("")


static func _success(value: Variant = null) -> Dictionary:
	return {"ok": true, "code": "OK", "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
