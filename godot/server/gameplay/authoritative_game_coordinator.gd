extends RefCounted

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const SessionProtocolV1 = preload("res://shared/protocol/session_protocol_v1.gd")
const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const PlayerState = preload("res://shared/domain/player_state.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")
const AuthoritativeWorld = preload("res://server/world/authoritative_world.gd")
const AuthoritativeGameplay = preload("res://server/gameplay/authoritative_gameplay.gd")

## Composition root for the movement and gameplay projections of one character
## aggregate. Transport/auth remain outside; persistence always sees both
## projections in one atomic operation.

const TICK_RATE_HZ := AuthoritativeWorld.TICK_RATE_HZ
const FIXED_DELTA_SECONDS := AuthoritativeWorld.FIXED_DELTA_SECONDS

const PLAYER_ENTITY_ID_MAX := 999_999
const DROP_ENTITY_ID_MIN := 1_000_000
const DROP_ENTITY_ID_MAX := 99_999_999
const MOB_ENTITY_ID_BASE := 100_000_000
const NPC_ENTITY_ID_BASE := 200_000_000
const STATIC_MAP_ID_STRIDE := 100_000
const STATIC_FILE_RANK_STRIDE := 10_000
const STATIC_SOURCE_LINE_STRIDE := 10
# Techo de seguridad: la fauna completa 1:1 de los seis mapas (regen + boss +
# piedras + NPC) ronda las ~12k entidades; el límite acota memoria ante datos
# corruptos sin estrangular el contenido real.
const MAX_STATIC_CONTENT_ENTITIES := 32_768
const COLLISION_CELL_SIZE_SOURCE_UNITS := 50

# La fauna se materializa 1:1 desde las reglas reales del regen (regen.txt +
# boss.txt) resueltas contra group.txt/group_group.txt convertidos
# (generated/gameplay/mob-groups.json). La ÚNICA desviación es que el azar del
# original (elección de grupo del group_group y celdas de spawn, Random::get en
# caliente) se sustituye por un RNG SEMBRADO por regla: mismo mundo reproducible
# en cada arranque. Los golpes de azar del RESPAWN sí usan el RNG vivo del
# dominio (_respawn_rng).
const ALPHA_PLACEHOLDER_SEEDED_REGEN_RANDOMNESS := "seeded_regen_randomness"

var tick: int = 0
var aggregate_repository
var movement_world
var gameplay_world
var position_validator: Callable

var _town_spawns: Dictionary = {}
var _pending_aggregates: Dictionary = {}
var _content_loaded := false
var _content_result: Dictionary = {}


func _init(repository_value) -> void:
	aggregate_repository = repository_value
	movement_world = AuthoritativeWorld.new()
	gameplay_world = AuthoritativeGameplay.new()
	position_validator = Callable(CityMapRules, "contains")
	for map_id in CityMapRules.MAPS:
		_town_spawns[map_id] = CityMapRules.default_spawn(map_id)


func set_position_validator(validator: Callable) -> void:
	position_validator = validator if validator.is_valid() else Callable(CityMapRules, "contains")
	movement_world.set_position_validator(position_validator)
	gameplay_world.set_position_validator(position_validator)


# Consulta de zona segura (ATTR_BANPK) para prohibir el daño en la plaza; solo el
# gameplay world (el combate) la necesita.
func set_safe_zone_query(query: Callable) -> void:
	gameplay_world.set_safe_zone_query(query)


func load_city_content(catalog) -> Dictionary:
	if _content_loaded:
		return _success(_content_result.duplicate(true))
	if (
		catalog == null
		or not catalog.has_method("is_loaded")
		or not catalog.has_method("town_spawn")
		or not catalog.has_method("rules_for_vnum")
		or not catalog.has_method("map_city_number")
		or not catalog.is_loaded()
	):
		return _failure("CONTENT_CATALOG_NOT_LOADED")
	if not gameplay_world.players.is_empty() or not gameplay_world.mobs.is_empty() or not gameplay_world.npcs.is_empty():
		return _failure("CONTENT_LOAD_REQUIRES_EMPTY_WORLD")
	# La fauna se resuelve contra los datos generados de la source (mob-proto +
	# group/group_group convertidos). Sin ellos no hay mundo canónico: fail-visible.
	var generated_result := GameplayCatalog.ensure_generated_data_loaded()
	if not generated_result.ok:
		return _failure("GENERATED_GAMEPLAY_DATA_%s" % generated_result.code)

	var prepared_towns: Dictionary = {}
	var prepared_npcs: Array[Dictionary] = []
	var prepared_mobs: Array[Dictionary] = []
	var prepared_metins: Array[Dictionary] = []
	var used_entity_ids: Dictionary = {}
	var adjusted_spawns := 0
	var materialized_rules := 0
	var skipped_rules := 0
	var map_ids: Array = CityMapRules.MAPS.keys()
	map_ids.sort()
	for map_id_value in map_ids:
		var map_id := int(map_id_value)
		var town: Vector2i = catalog.town_spawn(map_id)
		if (
			town == Vector2i.ZERO
			or not CityMapRules.contains(map_id, town)
			or not position_validator.call(map_id, town)
		):
			return _failure("INVALID_CONTENT_TOWN")
		prepared_towns[map_id] = town

		var scenario_npc_vnums: Array = [
			GameplayCatalog.NPC_GENERAL_STORE, GameplayCatalog.NPC_CITY_GUARD,
		]
		scenario_npc_vnums.append_array(GameplayCatalog.CITY_SERVICE_NPC_VNUMS)
		scenario_npc_vnums.append_array(GameplayCatalog.CITY_PATROL_NPC_VNUMS)
		for npc_vnum in scenario_npc_vnums:
			var npc_rules: Array = catalog.rules_for_vnum(map_id, npc_vnum)
			for rule_value in npc_rules:
				var npc_result := _prepare_npc_rule(map_id, npc_vnum, rule_value)
				if not npc_result.ok:
					return _failure(npc_result.code)
				var prepared: Dictionary = npc_result.value
				if used_entity_ids.has(prepared.entity_id):
					return _failure("CONTENT_ENTITY_ID_COLLISION")
				used_entity_ids[prepared.entity_id] = true
				prepared_npcs.append(prepared)

		for metin_vnum in GameplayCatalog.METIN_STONE_VNUMS:
			for metin_rule_value in catalog.rules_for_vnum(map_id, metin_vnum):
				var metin_result := _prepare_metin_rule(map_id, metin_vnum, metin_rule_value)
				if not metin_result.ok:
					return _failure(metin_result.code)
				var prepared_metin: Dictionary = metin_result.value
				if used_entity_ids.has(prepared_metin.entity_id):
					return _failure("CONTENT_ENTITY_ID_COLLISION")
				used_entity_ids[prepared_metin.entity_id] = true
				prepared_metins.append(prepared_metin)

		# Fauna 1:1 desde las reglas reales del regen del mapa (regen.txt + boss.txt)
		# resueltas contra group.txt/group_group.txt convertidos.
		var fauna_result := _prepare_map_fauna(map_id, catalog)
		if not fauna_result.ok:
			return _failure(fauna_result.code)
		materialized_rules += int(fauna_result.value.rules)
		skipped_rules += int(fauna_result.value.skipped)
		for prepared_value in fauna_result.value.records:
			var prepared: Dictionary = prepared_value
			if used_entity_ids.has(prepared.entity_id):
				return _failure("CONTENT_ENTITY_ID_COLLISION")
			used_entity_ids[prepared.entity_id] = true
			prepared_mobs.append(prepared)
			if prepared.adjusted:
				adjusted_spawns += 1

	var expected_npc_count := 0
	var counted_npc_vnums: Array = [
		GameplayCatalog.NPC_GENERAL_STORE, GameplayCatalog.NPC_CITY_GUARD,
	]
	counted_npc_vnums.append_array(GameplayCatalog.CITY_SERVICE_NPC_VNUMS)
	counted_npc_vnums.append_array(GameplayCatalog.CITY_PATROL_NPC_VNUMS)
	for counted_vnum in counted_npc_vnums:
		for counted_map_value in map_ids:
			expected_npc_count += catalog.rules_for_vnum(
				int(counted_map_value), counted_vnum
			).size()
	if prepared_npcs.size() != expected_npc_count:
		return _failure("UNEXPECTED_ALPHA_NPC_COUNT")
	if prepared_mobs.is_empty() or materialized_rules == 0:
		return _failure("NO_REGEN_RULES_MATERIALIZED")
	var expected_metin_count := 0
	for metin_vnum in GameplayCatalog.METIN_STONE_VNUMS:
		for counted_map_value in map_ids:
			expected_metin_count += catalog.rules_for_vnum(
				int(counted_map_value), metin_vnum
			).size()
	if prepared_metins.size() != expected_metin_count:
		return _failure("UNEXPECTED_ALPHA_METIN_STONE_COUNT")
	if (
		prepared_npcs.size() + prepared_mobs.size() + prepared_metins.size()
		> MAX_STATIC_CONTENT_ENTITIES
	):
		return _failure("STATIC_CONTENT_LIMIT_EXCEEDED")

	prepared_npcs.sort_custom(_sort_prepared_entity)
	prepared_mobs.sort_custom(_sort_prepared_entity)
	prepared_metins.sort_custom(_sort_prepared_entity)
	var staged = AuthoritativeGameplay.new()
	staged.set_position_validator(position_validator)
	var towns_result: Dictionary = staged.set_town_spawns(prepared_towns)
	if not towns_result.ok:
		return _failure(towns_result.code)
	for record in prepared_npcs:
		var spawn_result: Dictionary = staged.spawn_npc(
			record.entity_id,
			record.vnum,
			record.map_id,
			record.position
		)
		if not spawn_result.ok:
			return _failure("CONTENT_%s" % spawn_result.code)
		staged.npcs[record.entity_id]["source_rule_id"] = record.source_rule_id
	for record in prepared_mobs:
		var spawn_result: Dictionary = staged.spawn_mob(
			record.entity_id,
			record.vnum,
			record.map_id,
			record.position
		)
		if not spawn_result.ok:
			return _failure("CONTENT_%s" % spawn_result.code)
		staged.mobs[record.entity_id]["source_rule_id"] = record.source_rule_id
		staged.mobs[record.entity_id]["source_position"] = record.source_position
		# Metadatos de regen: área y periodo reales de la regla (reaparición en celda
		# aleatoria del rect) + identidad de grupo (el grupo reaparece junto).
		staged.mobs[record.entity_id]["respawn_area"] = record.respawn_area
		staged.mobs[record.entity_id]["respawn_ticks"] = record.respawn_ticks
		staged.mobs[record.entity_id]["group_id"] = record.group_id
		staged.mobs[record.entity_id]["member_index"] = record.member_index
		staged.mobs[record.entity_id]["alpha_adaptation"] = (
			ALPHA_PLACEHOLDER_SEEDED_REGEN_RANDOMNESS
		)
	for record in prepared_metins:
		var spawn_result: Dictionary = staged.spawn_mob(
			record.entity_id,
			record.vnum,
			record.map_id,
			record.position
		)
		if not spawn_result.ok:
			return _failure("CONTENT_%s" % spawn_result.code)
		staged.mobs[record.entity_id]["source_rule_id"] = record.source_rule_id
		staged.mobs[record.entity_id]["source_position"] = record.source_position
		staged.mobs[record.entity_id]["respawn_area"] = record.respawn_area
		staged.mobs[record.entity_id]["respawn_ticks"] = record.respawn_ticks

	var live_towns_result: Dictionary = gameplay_world.set_town_spawns(prepared_towns)
	if not live_towns_result.ok:
		return _failure(live_towns_result.code)
	gameplay_world.npcs = staged.npcs
	gameplay_world.mobs = staged.mobs
	gameplay_world.rebuild_mob_index()
	_town_spawns = prepared_towns
	_content_loaded = true
	_content_result = {
		"maps": prepared_towns.size(),
		"npcs": prepared_npcs.size(),
		"mobs": prepared_mobs.size(),
		"metins": prepared_metins.size(),
		"materialized_rules": materialized_rules,
		"skipped_rules": skipped_rules,
		"adjusted_spawns": adjusted_spawns,
		"alpha_adaptation": ALPHA_PLACEHOLDER_SEEDED_REGEN_RANDOMNESS,
	}
	return _success(_content_result.duplicate(true))


func create_character(summary: Variant) -> Dictionary:
	var summary_result := SessionProtocolV1.validate_character_summary(summary)
	if not summary_result.ok:
		return _failure(summary_result.code)
	if not _repository_is_available():
		return _failure("PERSISTENCE_UNAVAILABLE")
	var normalized: Dictionary = summary_result.value
	var character_id: int = normalized.character_id
	if player_for_character(character_id) != null or _pending_aggregates.has(character_id):
		return _failure("CHARACTER_ALREADY_EXISTS")
	var load_result: Dictionary = aggregate_repository.load_character(character_id, tick)
	if not load_result.ok:
		return _failure("PERSISTENCE_%s" % load_result.code)
	if load_result.found:
		return _failure("CHARACTER_ALREADY_EXISTS")
	var states_result := _states_from_summary(normalized)
	if not states_result.ok:
		return states_result
	var states: Dictionary = states_result.value
	var save_result: Dictionary = aggregate_repository.save_character(
		states.movement,
		states.gameplay,
		tick
	)
	if not save_result.ok:
		return _failure("PERSISTENCE_%s" % save_result.code)
	return _success({
		"character_id": character_id,
		"map_id": states.movement.map_id,
		"position_x": states.movement.position.x,
		"position_y": states.movement.position.y,
		"gameplay_state": states.gameplay.to_client_dict(),
	})


func join_player(session_id: String, summary: Variant) -> Dictionary:
	var summary_result := SessionProtocolV1.validate_character_summary(summary)
	if not summary_result.ok:
		return _failure(summary_result.code)
	var normalized: Dictionary = summary_result.value
	var character_id: int = normalized.character_id
	var live_movement = movement_world.player_for_character(character_id)
	var live_gameplay = gameplay_world.players.get(character_id)
	if live_movement != null or live_gameplay != null:
		if live_movement == null or live_gameplay == null:
			return _failure("AGGREGATE_LIVE_STATE_MISMATCH")
		var identity_result := _validate_summary_identity(normalized, live_movement, live_gameplay)
		if not identity_result.ok:
			return identity_result
		# La clase autoritativa vive en el agregado de gameplay; la reponemos en la
		# proyección de movimiento para que el world_snapshot lleve el modelo de clase.
		live_movement.class_id = live_gameplay.class_id
		var rebind_result: Dictionary = movement_world.join_preloaded_player(
			session_id,
			live_movement
		)
		if not rebind_result.ok:
			return rebind_result
		return _join_success(rebind_result.value, live_movement, live_gameplay, false)

	var movement = null
	var gameplay = null
	var from_pending := _pending_aggregates.has(character_id)
	if from_pending:
		var pending: Dictionary = _pending_aggregates[character_id]
		movement = pending.movement
		gameplay = pending.gameplay
		_normalize_expired_timers(movement, gameplay)
		pending.saved_gameplay_tick = tick
		# Reconnect is itself a retry opportunity. Failure does not discard the
		# only authoritative in-memory aggregate; the live save_all path retries.
		if _repository_is_available():
			aggregate_repository.save_character(movement, gameplay, tick)
	else:
		if not _repository_is_available():
			return _failure("PERSISTENCE_UNAVAILABLE")
		var load_result: Dictionary = aggregate_repository.load_character(character_id, tick)
		if not load_result.ok:
			return _failure("PERSISTENCE_%s" % load_result.code)
		if load_result.found:
			movement = load_result.movement
			gameplay = load_result.gameplay
			_normalize_expired_timers(movement, gameplay)
		else:
			var states_result := _states_from_summary(normalized)
			if not states_result.ok:
				return states_result
			movement = states_result.value.movement
			gameplay = states_result.value.gameplay
			var recovery_save: Dictionary = aggregate_repository.save_character(
				movement,
				gameplay,
				tick
			)
			if not recovery_save.ok:
				return _failure("PERSISTENCE_%s" % recovery_save.code)

	var identity_result := _validate_summary_identity(normalized, movement, gameplay)
	if not identity_result.ok:
		return identity_result
	var walkable_result := _recover_blocked_location(movement, gameplay)
	if not walkable_result.ok:
		return walkable_result
	var gameplay_add: Dictionary = gameplay_world.add_character(gameplay)
	if not gameplay_add.ok:
		return _failure(gameplay_add.code)
	# La clase la posee el agregado de gameplay (persistido); la reponemos en la
	# proyección de movimiento (que no la persiste) para que el world_snapshot
	# lleve el modelo de clase de cada jugador. Fail-closed al "warrior" por defecto.
	movement.class_id = gameplay.class_id
	var movement_add: Dictionary = movement_world.join_preloaded_player(session_id, movement)
	if not movement_add.ok:
		gameplay_world.remove_character(character_id)
		return movement_add
	if from_pending:
		_pending_aggregates.erase(character_id)
	return _join_success(movement_add.value, movement, gameplay, from_pending)


func leave_player(session_id: String) -> Dictionary:
	var movement = movement_world.player_for_session(session_id)
	if movement == null:
		return _failure("SESSION_NOT_JOINED")
	var character_id: int = movement.character_id
	var gameplay = gameplay_world.players.get(character_id)
	if gameplay == null:
		movement_world.detach_player_without_persistence(session_id)
		return _failure("AGGREGATE_LIVE_STATE_MISMATCH")
	var sync_result := _sync_movement_to_gameplay(character_id)
	var save_result := {
		"ok": false,
		"code": sync_result.code if not sync_result.ok and not gameplay.is_dead else "PERSISTENCE_UNAVAILABLE",
	}
	if (sync_result.ok or gameplay.is_dead) and _repository_is_available():
		save_result = aggregate_repository.save_character(movement, gameplay, tick)
	var detach_result: Dictionary = movement_world.detach_player_without_persistence(session_id)
	gameplay_world.remove_character(character_id)
	if not save_result.ok:
		_pending_aggregates[character_id] = {
			"movement": movement,
			"gameplay": gameplay,
			"saved_gameplay_tick": tick,
		}
		return _failure("PERSISTENCE_%s" % save_result.code, {
			"entity_id": detach_result.value.entity_id if detach_result.ok else 0,
			"character_id": character_id,
		})
	_pending_aggregates.erase(character_id)
	return _success({
		"entity_id": detach_result.value.entity_id,
		"character_id": character_id,
	})


func submit_move(packet: Variant) -> Dictionary:
	var validation := MovementProtocolV1.validate_move_intent(packet)
	if not validation.ok:
		return _failure(validation.code)
	var command: Dictionary = validation.value
	var movement = movement_world.player_for_session(command.session_id)
	if movement == null:
		return _failure("SESSION_NOT_JOINED")
	var gameplay = gameplay_world.players.get(movement.character_id)
	if gameplay == null:
		return _failure("AGGREGATE_LIVE_STATE_MISMATCH")
	if gameplay.is_dead:
		return _failure("PLAYER_DEAD")
	return movement_world.submit_move(command)


func submit_gameplay(command: Variant) -> Dictionary:
	var validation := GameplayProtocolV1.validate_command(command)
	if not validation.ok:
		return _failure(validation.code)
	var normalized: Dictionary = validation.value
	var character_id: int = normalized.character_id
	var movement = movement_world.player_for_character(character_id)
	if movement == null:
		return _failure("CHARACTER_NOT_JOINED")
	var gameplay = gameplay_world.players.get(character_id)
	if gameplay == null:
		return _failure("AGGREGATE_LIVE_STATE_MISMATCH")
	var old_map_id: int = gameplay.map_id
	var old_position: Vector2i = gameplay.position
	# El encaramiento actual dirige el paso hacia delante del golpe al aire (la
	# root-motion del ataque del original avanza hacia donde se mira, con o sin
	# objetivo). Seam de confianza; nunca viaja en el comando del cliente.
	gameplay_world.set_character_facing(character_id, movement.rotation_tenths)
	var result: Dictionary = gameplay_world.process_command(normalized)
	if result.ok and normalized.type == GameplayProtocolV1.ATTACK:
		# Candado de movimiento del swing (isLock del original): lo que resta de
		# motion tras el hit-frame no se puede mover, ni con cliente modificado.
		movement.move_lock_ticks = maxi(
			movement.move_lock_ticks, int(result.data.get("move_lock_ticks", 0))
		)
		# Publica YA el paso del combo en la proyección de movimiento. Sin esto, el
		# sync movimiento→gameplay del siguiente tick revertía el avance y el paso
		# hacia delante del golpe no se veía nunca en el world_snapshot.
		movement_world.sync_character_location(
			character_id,
			gameplay.map_id,
			gameplay.position,
			gameplay.is_dead
		)
	if result.ok and normalized.type == GameplayProtocolV1.TRAVEL:
		var sync_result: Dictionary = movement_world.sync_character_location(
			character_id,
			gameplay.map_id,
			gameplay.position,
			gameplay.is_dead
		)
		if not sync_result.ok:
			gameplay.map_id = old_map_id
			gameplay.position = old_position
			return _failure("LOCATION_SYNC_FAILED")
	return result


func tick_once() -> void:
	# This tick is monotonic and owns gameplay timers/persistence. The movement
	# world's protocol tick may wrap independently for wire compatibility.
	tick += 1
	movement_world.tick_once()
	var character_ids: Array = movement_world.character_ids()
	for character_id_value in character_ids:
		var character_id := int(character_id_value)
		var gameplay = gameplay_world.players.get(character_id)
		if gameplay == null or gameplay.is_dead:
			continue
		_sync_movement_to_gameplay(character_id)
	gameplay_world.advance_ticks(1)
	for character_id_value in character_ids:
		var character_id := int(character_id_value)
		var gameplay = gameplay_world.players.get(character_id)
		if gameplay == null:
			continue
		# Afecciones → proyección de movimiento: STUN congela (candado) y SLOW
		# reduce la velocidad al 70% (POINT_MOV_SPEED −30) mientras dura.
		var movement = movement_world.player_for_character(character_id)
		if movement != null:
			var impairment: Dictionary = gameplay_world.movement_impairment_for(character_id)
			movement.move_lock_ticks = maxi(
				movement.move_lock_ticks, int(impairment.stun_ticks_left)
			)
			movement.speed_percent = int(impairment.speed_percent)
		movement_world.sync_character_location(
			character_id,
			gameplay.map_id,
			gameplay.position,
			gameplay.is_dead
		)


func build_movement_snapshot_for(character_id: int) -> Dictionary:
	return movement_world.build_snapshot_for_character(character_id)


func build_gameplay_view_for(character_id: int) -> Dictionary:
	var result: Dictionary = gameplay_world.build_view_for(character_id)
	if not result.ok:
		return _failure(result.code)
	return _success(result.data)


func save_all() -> Dictionary:
	var failures: Array[Dictionary] = []
	var saved := 0
	var character_ids: Array = movement_world.character_ids()
	for character_id_value in character_ids:
		var character_id := int(character_id_value)
		var movement = movement_world.player_for_character(character_id)
		var gameplay = gameplay_world.players.get(character_id)
		if movement == null or gameplay == null:
			failures.append({"character_id": character_id, "code": "LIVE_STATE_MISMATCH"})
			continue
		var sync_result := _sync_movement_to_gameplay(character_id)
		if not sync_result.ok and not gameplay.is_dead:
			failures.append({"character_id": character_id, "code": sync_result.code})
			continue
		var result := {"ok": false, "code": "PERSISTENCE_UNAVAILABLE"}
		if _repository_is_available():
			result = aggregate_repository.save_character(movement, gameplay, tick)
		if result.ok:
			saved += 1
		else:
			failures.append({"character_id": character_id, "code": result.code})

	var pending_ids: Array = _pending_aggregates.keys()
	pending_ids.sort()
	for character_id_value in pending_ids:
		var character_id := int(character_id_value)
		var pending: Dictionary = _pending_aggregates[character_id]
		_normalize_expired_timers(pending.movement, pending.gameplay)
		pending.saved_gameplay_tick = tick
		var result := {"ok": false, "code": "PERSISTENCE_UNAVAILABLE"}
		if _repository_is_available():
			result = aggregate_repository.save_character(
				pending.movement,
				pending.gameplay,
				tick
			)
		if result.ok:
			_pending_aggregates.erase(character_id)
			saved += 1
		else:
			failures.append({"character_id": character_id, "code": result.code})
	if not failures.is_empty():
		return {"ok": false, "code": "PERSISTENCE_FAILURES", "value": failures}
	return _success({"saved": saved})


func player_count() -> int:
	return movement_world.player_count()


func player_for_character(character_id: int):
	return movement_world.player_for_character(character_id)


func player_for_session(session_id: String):
	return movement_world.player_for_session(session_id)


func _states_from_summary(summary: Dictionary) -> Dictionary:
	var archetype := str(summary.archetype)
	if archetype not in GameplayCatalog.SUPPORTED_CLASSES:
		return _failure("UNSUPPORTED_ARCHETYPE")
	var map_id := GameplayCatalog.city1_for_empire(int(summary.kingdom))
	if map_id == 0:
		return _failure("INVALID_KINGDOM")
	var spawn: Vector2i = _town_spawns.get(map_id, CityMapRules.default_spawn(map_id))
	if not position_validator.call(map_id, spawn):
		return _failure("NO_WALKABLE_CHARACTER_SPAWN")
	var movement = PlayerState.create_default(int(summary.character_id))
	movement.display_name = str(summary.display_name)
	movement.map_id = map_id
	movement.position = spawn
	# El archetype validado del summary ES el class_id; la proyección de movimiento
	# lo lleva para que el world_snapshot transporte el modelo de clase del jugador.
	movement.class_id = archetype
	# El archetype del summary ES el class_id: fluye validado hasta el estado.
	var gameplay = GameplayCharacterState.create_character(
		int(summary.character_id),
		int(summary.kingdom),
		archetype
	)
	if gameplay == null:
		return _failure("INVALID_GAMEPLAY_CHARACTER")
	gameplay.map_id = map_id
	gameplay.position = spawn
	return _success({"movement": movement, "gameplay": gameplay})


func _validate_summary_identity(summary: Dictionary, movement, gameplay) -> Dictionary:
	if (
		movement.character_id != int(summary.character_id)
		or gameplay.character_id != int(summary.character_id)
		or movement.display_name != str(summary.display_name)
		or gameplay.class_id != str(summary.archetype)
		or gameplay.empire_id != int(summary.kingdom)
	):
		return _failure("CHARACTER_SUMMARY_MISMATCH")
	return _success()


func _recover_blocked_location(movement, gameplay) -> Dictionary:
	if movement.map_id != gameplay.map_id or movement.position != gameplay.position:
		return _failure("CROSS_STATE_LOCATION_MISMATCH")
	if position_validator.call(movement.map_id, movement.position):
		return _success({"recovered": false})
	var spawn: Vector2i = _town_spawns.get(
		movement.map_id,
		CityMapRules.default_spawn(movement.map_id)
	)
	if not position_validator.call(movement.map_id, spawn):
		return _failure("NO_WALKABLE_CHARACTER_SPAWN")
	movement.position = spawn
	gameplay.position = spawn
	return _success({"recovered": true})


func _normalize_expired_timers(movement, gameplay) -> void:
	if gameplay.is_dead and gameplay.respawn_at_tick <= tick:
		gameplay.is_dead = false
		gameplay.hp = gameplay.max_hp
		gameplay.respawn_at_tick = 0
		var spawn: Vector2i = _town_spawns.get(
			gameplay.map_id,
			CityMapRules.default_spawn(gameplay.map_id)
		)
		gameplay.position = spawn
		movement.map_id = gameplay.map_id
		movement.position = spawn
	if gameplay.next_attack_tick > 0 and gameplay.next_attack_tick <= tick:
		gameplay.next_attack_tick = 0


func _sync_movement_to_gameplay(character_id: int) -> Dictionary:
	var movement = movement_world.player_for_character(character_id)
	var gameplay = gameplay_world.players.get(character_id)
	if movement == null or gameplay == null:
		return _failure("AGGREGATE_LIVE_STATE_MISMATCH")
	return gameplay_world.set_character_position_from_movement(
		character_id,
		movement.map_id,
		movement.position
	)


func _join_success(
	movement_join: Dictionary,
	movement,
	gameplay,
	force_reconnected: bool
) -> Dictionary:
	var next_gameplay_sequence: int = (
		gameplay.last_gameplay_sequence + 1
		if gameplay.last_gameplay_sequence < GameplayCharacterState.MAX_INTEGER
		else 0
	)
	return _success({
		"entity_id": int(movement_join.entity_id),
		"character_id": int(movement.character_id),
		"map_id": int(movement.map_id),
		"position_x": int(movement.position.x),
		"position_y": int(movement.position.y),
		"next_input_sequence": int(movement_join.next_input_sequence),
		"next_gameplay_sequence": next_gameplay_sequence,
		"reconnected": bool(movement_join.reconnected) or force_reconnected,
		"gameplay_state": gameplay.to_client_dict(),
	})


func _prepare_npc_rule(map_id: int, vnum: int, rule_value: Variant) -> Dictionary:
	if typeof(rule_value) != TYPE_DICTIONARY:
		return _failure("INVALID_NPC_CONTENT_RULE")
	var rule: Dictionary = rule_value
	if (
		str(rule.get("source_file", "")) != "npc.txt"
		or str(rule.get("raw_type", "")) != "m"
		or str(rule.get("type", "")) != "mob"
		or int(rule.get("vnum", 0)) != vnum
		or int(rule.get("max_count", 0)) != 1
	):
		return _failure("INVALID_NPC_CONTENT_RULE")
	var position_result := _rule_center(rule)
	if not position_result.ok:
		return position_result
	var position: Vector2i = position_result.value
	if not CityMapRules.contains(map_id, position) or not position_validator.call(map_id, position):
		return _failure("NPC_CONTENT_POSITION_BLOCKED")
	var id_result := _static_entity_id(NPC_ENTITY_ID_BASE, map_id, rule)
	if not id_result.ok:
		return id_result
	return _success({
		"entity_id": id_result.value,
		"vnum": vnum,
		"map_id": map_id,
		"position": position,
		"source_rule_id": str(rule.get("id", "")),
	})


# Materializa TODA la fauna de un mapa desde sus reglas reales de regen
# (regen.txt + boss.txt), resolviendo grupos y group_groups contra los datos
# convertidos de la source. Devuelve {records, rules, skipped}.
#   - 'm'  -> SpawnMobRange de un mob suelto (regen.cpp:361-366).
#   - 'g'/'ga' -> SpawnGroup del grupo (regen.cpp:368-371).
#   - 'r'  -> SpawnGroupGroup: elige grupo al azar ponderado (GetMember,
#            mob_manager.cpp:228-236) y cae en SpawnGroup (char_manager.cpp:546).
#   - 's' (anywhere) -> SpawnMobRandomPosition: pendiente, se cuenta como skipped.
# Un grupo cuyo LÍDER no está en los datos no se materializa (SpawnGroup falla
# solo si falla el líder; un miembro desconocido se omite y el resto brota,
# char_manager.cpp:594-599). npc.txt va por la ruta curada y stone.txt por la de
# piedras Metin.
func _prepare_map_fauna(map_id: int, catalog) -> Dictionary:
	var records: Array[Dictionary] = []
	var rules_done := 0
	var skipped := 0
	for rule_value in catalog.spawn_rules_for_map(map_id):
		var rule: Dictionary = rule_value
		var source_file := str(rule.get("source_file", ""))
		if source_file != "regen.txt" and source_file != "boss.txt":
			continue
		var rule_type := str(rule.get("type", ""))
		if rule_type == "anywhere":
			skipped += 1
			continue
		if rule_type not in ["mob", "group", "group_aggressive", "group_group"]:
			continue
		# Verificado contra la source: todas las reglas r/g/m de los seis mapas
		# llevan max_count=1; un valor mayor desbordaría el bloque de ids por línea.
		if int(rule.get("max_count", 0)) != 1:
			return _failure("UNSUPPORTED_RULE_MAX_COUNT")
		var rule_result := _materialize_rule(map_id, rule, rule_type)
		if not rule_result.ok:
			return rule_result
		if rule_result.value.is_empty():
			skipped += 1
			continue
		rules_done += 1
		records.append_array(rule_result.value)
	return _success({"records": records, "rules": rules_done, "skipped": skipped})


# Records de spawn de UNA regla (líder + miembros). Vacío si la regla no puede
# materializarse con los datos disponibles (grupo/vnum ausente: el original loguea
# NOT_EXIST_GROUP_VNUM y no spawnea; aquí se cuenta como skipped).
func _materialize_rule(map_id: int, rule: Dictionary, rule_type: String) -> Dictionary:
	var group_id := "%d:%s" % [map_id, str(rule.get("id", ""))]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(group_id)
	var vnums: Array[int] = []
	match rule_type:
		"mob":
			vnums = [int(rule.get("vnum", 0))]
		"group", "group_aggressive":
			vnums = _group_member_vnums(int(rule.get("vnum", 0)))
		"group_group":
			var chosen_group := GameplayCatalog.mob_group_group_choice(
				int(rule.get("vnum", 0)), rng.randi()
			)
			vnums = _group_member_vnums(chosen_group)
	# SpawnGroup falla solo si falla el LÍDER (char_manager.cpp:594-599): sin
	# líder resoluble, la regla no brota. Miembros desconocidos se omiten.
	if vnums.is_empty() or not GameplayCatalog.is_supported_mob(vnums[0]):
		return _success([] as Array[Dictionary])
	var id_result := _static_entity_id(MOB_ENTITY_ID_BASE, map_id, rule)
	if not id_result.ok:
		return id_result
	var area_result := _rule_respawn_area(map_id, rule)
	if not area_result.ok:
		return area_result
	if vnums.size() > STATIC_SOURCE_LINE_STRIDE - 1:
		return _failure("GROUP_EXCEEDS_RULE_ID_SPACE")
	var respawn_ticks := _rule_respawn_ticks(rule)
	var center_result := _rule_center(rule)
	if not center_result.ok:
		return center_result
	var source_position: Vector2i = center_result.value
	var leader_result := _seeded_rule_position(map_id, rule, area_result.value, rng)
	# Área sin ninguna celda caminable: SpawnMobRange devuelve NULL y el original
	# sigue sin spawnear (reintenta en el siguiente regen_event) — skip, no error.
	if not leader_result.ok:
		return _success([] as Array[Dictionary])
	# "Ajustado" = los 16 intentos aleatorios fallaron y el líder cayó al escaneo
	# determinista del área (no una celda aleatoria canónica).
	var leader_adjusted := bool(leader_result.get("fallback", false))
	# Los mobs sueltos ('m') reaparecen individualmente; los grupos, juntos.
	var record_group_id := "" if rule_type == "mob" else group_id
	var prepared: Array[Dictionary] = []
	var anchor: Vector2i = leader_result.value
	for member_index in range(vnums.size()):
		var vnum := int(vnums[member_index])
		if member_index > 0:
			if not GameplayCatalog.is_supported_mob(vnum):
				continue
			var member_position := _deterministic_member_position(map_id, rule, anchor, rng)
			# Miembro sin celda: se omite y el resto del grupo brota, como el
			# `continue` de SpawnGroup ante un SpawnMobRange fallido (:594-599).
			if not member_position.ok:
				continue
			anchor = member_position.value
		prepared.append({
			"entity_id": int(id_result.value) + prepared.size(),
			"vnum": vnum,
			"map_id": map_id,
			"position": anchor,
			# El centro de la regla es dato del LÍDER; los miembros son derivados.
			"source_position": source_position if member_index == 0 else anchor,
			"adjusted": member_index == 0 and leader_adjusted,
			"source_rule_id": str(rule.get("id", "")),
			"group_id": record_group_id,
			"member_index": member_index,
			"respawn_area": area_result.value,
			"respawn_ticks": respawn_ticks,
		})
	return _success(prepared)


# Líder + miembros de un grupo del group.txt convertido (orden canónico). Vacío
# si el grupo no existe en los datos.
func _group_member_vnums(group_vnum: int) -> Array[int]:
	var group := GameplayCatalog.mob_group(group_vnum)
	if group.is_empty() or int(group.get("leader", 0)) <= 0:
		return []
	var out: Array[int] = [int(group.leader)]
	for member: Variant in group.get("members", []):
		out.append(int(member))
	return out


# Celda del LÍDER: aleatoria (sembrada) dentro del rect de la regla con 16
# reintentos sobre colisión (SpawnMobRange, char_manager.cpp:451-474); si ninguna
# vale, cae al escaneo determinista del área (celda válida más cercana al centro).
func _seeded_rule_position(
	map_id: int,
	rule: Dictionary,
	area: Rect2i,
	rng: RandomNumberGenerator
) -> Dictionary:
	for _attempt in range(GameplayCatalog.SPAWN_RANGE_RETRIES):
		var candidate := Vector2i(
			rng.randi_range(area.position.x, area.end.x),
			rng.randi_range(area.position.y, area.end.y)
		)
		if (
			CityMapRules.contains(map_id, candidate)
			and position_validator.call(map_id, candidate)
		):
			return _success(candidate)
	var center_result := _rule_center(rule)
	if not center_result.ok:
		return center_result
	var fallback := _walkable_position_for_area_rule(map_id, rule, center_result.value)
	if fallback.ok:
		fallback = _success(fallback.value)
		fallback["fallback"] = true
	return fallback


# Celda de un miembro del grupo en el spawn inicial: caja ±Random(300,500) en
# torno al ancla (verbatim SpawnGroup) con 16 reintentos sobre colisión; si no
# hay celda, cae al escaneo determinista del área de la regla.
func _deterministic_member_position(
	map_id: int,
	rule: Dictionary,
	anchor: Vector2i,
	rng: RandomNumberGenerator
) -> Dictionary:
	for _attempt in range(GameplayCatalog.SPAWN_RANGE_RETRIES):
		var min_x := anchor.x - rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var max_x := anchor.x + rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var min_y := anchor.y - rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var max_y := anchor.y + rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var candidate := Vector2i(
			rng.randi_range(min_x, max_x), rng.randi_range(min_y, max_y)
		)
		if (
			CityMapRules.contains(map_id, candidate)
			and position_validator.call(map_id, candidate)
		):
			return _success(candidate)
	return _walkable_position_for_area_rule(map_id, rule, anchor)


# Rect GLOBAL (unidades source) del área de regen de una regla: sus
# bounds_local_source_units desplazados al origen del mapa.
func _rule_respawn_area(map_id: int, rule: Dictionary) -> Dictionary:
	var bounds_value: Variant = rule.get("bounds_local_source_units")
	if typeof(bounds_value) != TYPE_ARRAY or bounds_value.size() != 4:
		return _failure("INVALID_CONTENT_RULE_BOUNDS")
	var origin := CityMapRules.bounds_for(map_id).position
	var minimum := origin + Vector2i(int(bounds_value[0]), int(bounds_value[1]))
	var maximum := origin + Vector2i(int(bounds_value[2]), int(bounds_value[3]))
	if minimum.x > maximum.x or minimum.y > maximum.y:
		return _failure("INVALID_CONTENT_RULE_BOUNDS")
	return _success(Rect2i(minimum, maximum - minimum))


# Periodo de reaparición de la regla en ticks (regen_seconds reales del regen.txt;
# el regen_event del original repone cada regen->time segundos, regen.cpp:588-601).
func _rule_respawn_ticks(rule: Dictionary) -> int:
	var seconds := int(rule.get("regen_seconds", 0))
	if seconds <= 0:
		return GameplayCatalog.ALPHA_PLACEHOLDER_MOB_RESPAWN_TICKS
	return maxi(1, seconds * 1000 / GameplayCatalog.MS_PER_TICK)


func _prepare_metin_rule(map_id: int, vnum: int, rule_value: Variant) -> Dictionary:
	if typeof(rule_value) != TYPE_DICTIONARY:
		return _failure("INVALID_METIN_CONTENT_RULE")
	var rule: Dictionary = rule_value
	if (
		str(rule.get("source_file", "")) != "stone.txt"
		or str(rule.get("raw_type", "")) != "m"
		or str(rule.get("type", "")) != "mob"
		or int(rule.get("vnum", 0)) != vnum
		or int(rule.get("max_count", 0)) != 1
	):
		return _failure("INVALID_METIN_CONTENT_RULE")
	var center_result := _rule_center(rule)
	if not center_result.ok:
		return center_result
	var source_position: Vector2i = center_result.value
	var position_result := _walkable_position_for_area_rule(map_id, rule, source_position)
	if not position_result.ok:
		return position_result
	var id_result := _static_entity_id(MOB_ENTITY_ID_BASE, map_id, rule)
	if not id_result.ok:
		return id_result
	var area_result := _rule_respawn_area(map_id, rule)
	if not area_result.ok:
		return area_result
	return _success({
		"entity_id": id_result.value,
		"vnum": vnum,
		"map_id": map_id,
		"position": position_result.value,
		"source_position": source_position,
		"adjusted": position_result.value != source_position,
		"source_rule_id": str(rule.get("id", "")),
		"respawn_area": area_result.value,
		"respawn_ticks": _rule_respawn_ticks(rule),
	})


func _walkable_position_for_area_rule(
	map_id: int,
	rule: Dictionary,
	center: Vector2i
) -> Dictionary:
	if position_validator.call(map_id, center):
		return _success(center)
	var bounds_value = rule.get("bounds_local_source_units")
	if typeof(bounds_value) != TYPE_ARRAY or bounds_value.size() != 4:
		return _failure("INVALID_CONTENT_RULE_BOUNDS")
	var map_bounds := CityMapRules.bounds_for(map_id)
	var local_min := Vector2i(int(bounds_value[0]), int(bounds_value[1]))
	var local_max := Vector2i(int(bounds_value[2]), int(bounds_value[3]))
	if local_min.x > local_max.x or local_min.y > local_max.y:
		return _failure("INVALID_CONTENT_RULE_BOUNDS")
	var global_min := map_bounds.position + local_min
	var global_max := map_bounds.position + local_max
	var first_x := _first_cell_center_at_or_after(map_bounds.position.x, global_min.x)
	var first_y := _first_cell_center_at_or_after(map_bounds.position.y, global_min.y)
	var best := Vector2i.ZERO
	var best_distance := 9_223_372_036_854_775_807
	for y in range(first_y, global_max.y + 1, COLLISION_CELL_SIZE_SOURCE_UNITS):
		for x in range(first_x, global_max.x + 1, COLLISION_CELL_SIZE_SOURCE_UNITS):
			var candidate := Vector2i(x, y)
			if not position_validator.call(map_id, candidate):
				continue
			var distance := _distance_squared(candidate, center)
			if (
				distance < best_distance
				or (
					distance == best_distance
					and (best == Vector2i.ZERO or candidate.y < best.y or (candidate.y == best.y and candidate.x < best.x))
				)
			):
				best = candidate
				best_distance = distance
	if best == Vector2i.ZERO:
		return _failure("NO_WALKABLE_CONTENT_SPAWN")
	return _success(best)


func _static_entity_id(base: int, map_id: int, rule: Dictionary) -> Dictionary:
	var source_file := str(rule.get("source_file", ""))
	var file_rank_by_name := {"npc.txt": 0, "regen.txt": 1, "stone.txt": 2, "boss.txt": 3}
	if not file_rank_by_name.has(source_file):
		return _failure("INVALID_CONTENT_SOURCE_FILE")
	var source_line := int(rule.get("source_line", 0))
	if source_line < 1 or source_line > 999:
		return _failure("INVALID_CONTENT_SOURCE_LINE")
	var entity_id: int = (
		base
		+ map_id * STATIC_MAP_ID_STRIDE
		+ int(file_rank_by_name[source_file]) * STATIC_FILE_RANK_STRIDE
		+ source_line * STATIC_SOURCE_LINE_STRIDE
	)
	if entity_id < 1 or entity_id > GameplayCharacterState.MAX_INTEGER:
		return _failure("CONTENT_ENTITY_ID_OUT_OF_RANGE")
	return _success(entity_id)


func _rule_center(rule: Dictionary) -> Dictionary:
	var values = rule.get("center_global_source_units")
	if typeof(values) != TYPE_ARRAY or values.size() != 2:
		return _failure("INVALID_CONTENT_RULE_POSITION")
	return _success(Vector2i(int(values[0]), int(values[1])))


func _repository_is_available() -> bool:
	return (
		aggregate_repository != null
		and aggregate_repository.has_method("load_character")
		and aggregate_repository.has_method("save_character")
	)


static func _first_cell_center_at_or_after(map_origin: int, minimum: int) -> int:
	var relative := minimum - map_origin
	var cell_index := floori(float(relative) / float(COLLISION_CELL_SIZE_SOURCE_UNITS))
	var center := map_origin + cell_index * COLLISION_CELL_SIZE_SOURCE_UNITS + COLLISION_CELL_SIZE_SOURCE_UNITS / 2
	if center < minimum:
		center += COLLISION_CELL_SIZE_SOURCE_UNITS
	return center


static func _distance_squared(a: Vector2i, b: Vector2i) -> int:
	var delta := a - b
	return delta.x * delta.x + delta.y * delta.y


static func _sort_prepared_entity(a: Dictionary, b: Dictionary) -> bool:
	return int(a.entity_id) < int(b.entity_id)


static func _success(value: Variant = null) -> Dictionary:
	return {"ok": true, "code": "OK", "value": value}


static func _failure(code: String, value: Variant = null) -> Dictionary:
	return {"ok": false, "code": code, "value": value}
