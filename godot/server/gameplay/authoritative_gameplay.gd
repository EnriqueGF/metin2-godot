extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayCharacterState = preload("res://shared/gameplay/gameplay_character_state.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")

## Deterministic server-side gameplay domain. Transport must authenticate the
## peer before dispatching a validated character command to this object.

const MAX_ACTIVE_DROPS := 2048
const MAX_CONSUMED_DROP_TOMBSTONES := 4096
const MAX_EVENT_LOG := 512
const MAX_DROP_ENTITY_ID := 99_999_999
const COLLISION_LINE_SAMPLE_STEP_UNITS := 25
const MAX_COLLISION_LINE_SAMPLES := 256
# Semilla fija del RNG de combate. El servidor sigue siendo reproducible entre
# ejecuciones: las tiradas de daño varían por golpe pero la secuencia es idéntica
# porque los comandos y los ticks de mob se procesan en orden determinista. Nunca
# usar randi() global sin sembrar (rompería soak/e2e deterministas). "MELEE".
const COMBAT_RNG_SEED := 0x4D454C4545
# Semilla del RNG de botín ("GOLD"), independiente del de combate.
const DROP_RNG_SEED := 0x474F4C44
# Semilla del RNG de reapariciones ("REGEN"): posiciones aleatorias del respawn
# (SpawnMobRange elige celda al azar en el rect del regen). Independiente para no
# perturbar las secuencias deterministas de daño y botín.
const RESPAWN_RNG_SEED := 0x524547454E
# Alpha-only rule: travel is a server action available near the canonical Town
# point, not a client-controlled teleport from anywhere in the map.
const ALPHA_PLACEHOLDER_TRAVEL_TOWN_RADIUS := 1500

var tick: int = 0
var players: Dictionary = {}
var mobs: Dictionary = {}
var npcs: Dictionary = {}
var drops: Dictionary = {}
var consumed_drop_ids: Dictionary = {}
var selected_targets: Dictionary = {}
# Último tick en que cada personaje dio o recibió daño; la regeneración natural
# solo actúa tras estar fuera de combate durante el intervalo.
var _last_combat_tick: Dictionary = {}
# Cooldown de habilidades por personaje/skill: {character_id: {skill_vnum: next_tick}}.
# Vive SOLO en el servidor: no forma parte del gameplay_snapshot ni del contrato de
# estado persistido. El cliente conoce el cooldown por la respuesta de USE_SKILL.
var _skill_cooldowns: Dictionary = {}
# Estado del combo de espada por personaje: {character_id: {index, last_tick}}. Cuenta
# los golpes encadenados para derribar en el 3º (COMBO_KNOCKDOWN_HIT). Vive SOLO en el
# servidor. Se reinicia si pasa COMBO_RESET_TICKS sin atacar.
var _combo_state: Dictionary = {}
# Encaramiento del personaje (décimas de grado, convención source) reportado por la
# proyección de movimiento vía set_character_facing (seam de confianza, nunca comando
# de cliente). Dirige el paso hacia delante del golpe AL AIRE: en el original la
# root-motion del ataque desplaza SIEMPRE hacia m_fAdvancingRotation, haya o no
# enemigo (__AccumulationMovement, ActorInstance.cpp:460-486).
var _facing_tenths: Dictionary = {}
# Afecciones de combate por personaje (NormalAttackAffect): {character_id:
# {stun_until, slow_until, poison_until, next_poison_tick}}. Solo en servidor.
var _player_affects: Dictionary = {}
# Rango de entity_id reservado para los mobs invocados por las oleadas de piedra.
var _next_wave_entity_id: int = 900_000_000
# Índice de mobs por mapa (ids en orden determinista) para no recorrer el mundo
# entero en cada tick/snapshot. Se marca sucio al insertar y se ordena al usarlo.
var _mob_ids_by_map: Dictionary = {}
var _mob_order_dirty: Dictionary = {}
var events: Array[Dictionary] = []
var position_validator: Callable
# Consulta de ZONA SEGURA (ATTR_BANPK): true si la posición está en zona sin combate
# (plaza del pueblo). Ahí se prohíbe el daño (battle_is_attackable, battle.cpp:67-77).
# Por defecto "nunca zona segura" para los tests sin datos de colisión.
var safe_zone_query: Callable
var town_spawns: Dictionary = {}

var _next_drop_entity_id: int = 1_000_000
var _consumed_drop_order: Array[int] = []
var _rng := RandomNumberGenerator.new()
# RNG dedicado a los botines (cantidad de oro). Separado del de combate para que
# soltar oro no desplace la secuencia determinista de las tiradas de daño.
var _drop_rng := RandomNumberGenerator.new()
# RNG dedicado a las posiciones de reaparición (celda aleatoria del rect de regen).
var _respawn_rng := RandomNumberGenerator.new()


func _init() -> void:
	position_validator = Callable(CityMapRules, "contains")
	safe_zone_query = Callable(self, "_never_safe_zone")
	for map_id in CityMapRules.MAPS:
		town_spawns[map_id] = CityMapRules.default_spawn(map_id)
	# Semilla fija: reproducibilidad determinista de las tiradas de combate.
	_rng.seed = COMBAT_RNG_SEED
	_drop_rng.seed = DROP_RNG_SEED
	_respawn_rng.seed = RESPAWN_RNG_SEED


func set_position_validator(validator: Callable) -> void:
	position_validator = validator if validator.is_valid() else Callable(CityMapRules, "contains")


func set_safe_zone_query(query: Callable) -> void:
	safe_zone_query = query if query.is_valid() else Callable(self, "_never_safe_zone")


func _never_safe_zone(_map_id: int, _position: Vector2i) -> bool:
	return false


# ¿Está prohibido el combate por zona segura? true si el atacante O la víctima están
# en una celda ATTR_BANPK (plaza del pueblo). Espeja battle_is_attackable (battle.cpp:67).
func _combat_forbidden_by_safe_zone(map_id: int, attacker_pos: Vector2i, victim_pos: Vector2i) -> bool:
	return bool(safe_zone_query.call(map_id, attacker_pos)) or bool(safe_zone_query.call(map_id, victim_pos))


func set_town_spawns(values: Dictionary) -> Dictionary:
	var normalized: Dictionary = {}
	for map_id in CityMapRules.MAPS:
		if not values.has(map_id) or typeof(values[map_id]) != TYPE_VECTOR2I:
			return _failure("INVALID_TOWN_SPAWNS")
		var position: Vector2i = values[map_id]
		if not CityMapRules.contains(map_id, position) or not position_validator.call(map_id, position):
			return _failure("INVALID_TOWN_SPAWN")
		normalized[map_id] = position
	town_spawns = normalized
	return _success({"maps": normalized.size()})


func add_character(state) -> Dictionary:
	if state == null or typeof(state) != TYPE_OBJECT or state.get_script() != GameplayCharacterState:
		return _failure("INVALID_CHARACTER_STATE")
	var validation: Dictionary = state.normalize_in_place()
	if not validation.ok:
		return _failure(validation.code)
	if players.has(state.character_id):
		return _failure("CHARACTER_ALREADY_PRESENT")
	players[state.character_id] = state
	selected_targets[state.character_id] = 0
	return _success({"character_id": state.character_id})


func remove_character(character_id: int) -> Dictionary:
	if not players.has(character_id):
		return _failure("CHARACTER_NOT_FOUND")
	players.erase(character_id)
	selected_targets.erase(character_id)
	_skill_cooldowns.erase(character_id)
	_combo_state.erase(character_id)
	_facing_tenths.erase(character_id)
	_player_affects.erase(character_id)
	for mob in mobs.values():
		if mob.target_character_id == character_id:
			mob.target_character_id = 0
	return _success({"character_id": character_id})


func spawn_mob(entity_id: int, vnum: int, map_id: int, position: Vector2i) -> Dictionary:
	if entity_id < 1 or _entity_id_in_use(entity_id):
		return _failure("ENTITY_ID_IN_USE")
	if not GameplayCatalog.is_supported_mob(vnum):
		return _failure("UNSUPPORTED_MOB")
	if not CityMapRules.contains(map_id, position):
		return _failure("INVALID_SPAWN_POSITION")
	if not position_validator.call(map_id, position):
		return _failure("SPAWN_POSITION_BLOCKED")
	var definition := GameplayCatalog.mob(vnum)
	mobs[entity_id] = {
		"entity_id": entity_id,
		"vnum": vnum,
		"map_id": map_id,
		"position": position,
		"spawn_position": position,
		"hp": int(definition.max_hp),
		"max_hp": int(definition.max_hp),
		"alive": true,
		"target_character_id": 0,
		"next_attack_tick": 0,
		# Tick hasta el que el mob queda derribado por el combo (0 = de pie).
		"knockdown_until_tick": 0,
		# Velocidad de ataque del mob (POINT_ATT_SPEED): fija su cadencia de golpe.
		"attack_speed": int(definition.get("attack_speed", GameplayCatalog.DEFAULT_ATTACK_SPEED)),
		# Parámetros de AI por mob desde su proto (mob_proto.txt).
		"attack_range": int(definition.get("source_attack_range", 175)),
		"aggressive_sight": int(definition.get("source_aggressive_sight", 0)),
		"aggressive": bool(definition.get("aggressive", false)),
		"aggressive_hp_pct": int(definition.get("aggressive_hp_pct", 0)),
		"no_move": bool(definition.get("no_move", false)) or GameplayCatalog.is_metin_stone(vnum),
		"move_speed": int(definition.get("move_speed", 100)),
		"respawn_at_tick": 0,
		# Fin del cadáver visible (dead_event 10 s); pasado, el cuerpo desaparece y
		# el mob queda OCULTO hasta reaparecer.
		"corpse_until_tick": 0,
		# Nº de umbrales de HP de oleada ya disparados (solo piedras Metin).
		"wave_count_triggered": 0,
	}
	if not _mob_ids_by_map.has(map_id):
		_mob_ids_by_map[map_id] = []
	_mob_ids_by_map[map_id].append(entity_id)
	_mob_order_dirty[map_id] = true
	return _success({"entity_id": entity_id})


func spawn_npc(entity_id: int, vnum: int, map_id: int, position: Vector2i) -> Dictionary:
	if entity_id < 1 or _entity_id_in_use(entity_id):
		return _failure("ENTITY_ID_IN_USE")
	if GameplayCatalog.npc(vnum).is_empty():
		return _failure("UNSUPPORTED_NPC")
	if not CityMapRules.contains(map_id, position):
		return _failure("INVALID_SPAWN_POSITION")
	npcs[entity_id] = {
		"entity_id": entity_id,
		"vnum": vnum,
		"map_id": map_id,
		"position": position,
	}
	return _success({"entity_id": entity_id})


## Seam de confianza (nunca comando de cliente): la proyección de movimiento reporta
## el encaramiento actual del personaje para dirigir el paso del golpe al aire.
func set_character_facing(character_id: int, rotation_tenths: int) -> void:
	if players.has(character_id):
		_facing_tenths[character_id] = clampi(rotation_tenths, 0, 3599)


func set_character_position_from_movement(
	character_id: int,
	map_id: int,
	position: Vector2i
) -> Dictionary:
	## Trusted integration seam for AuthoritativeWorld; never expose as a client
	## command. The gameplay module still validates empire and map bounds.
	if not players.has(character_id):
		return _failure("CHARACTER_NOT_FOUND")
	var state = players[character_id]
	if state.is_dead:
		return _failure("PLAYER_DEAD")
	if map_id != state.map_id:
		return _failure("MOVEMENT_MAP_MISMATCH")
	if not CityMapRules.contains(map_id, position):
		return _failure("POSITION_OUTSIDE_MAP")
	if not position_validator.call(map_id, position):
		return _failure("POSITION_BLOCKED")
	state.map_id = map_id
	state.position = position
	return _success({"map_id": map_id, "position": position})


func process_command(command: Variant) -> Dictionary:
	var validation := GameplayProtocolV1.validate_command(command)
	if not validation.ok:
		return _failure(validation.code)
	var normalized: Dictionary = validation.value
	var character_id: int = normalized.character_id
	if not players.has(character_id):
		return _failure("CHARACTER_NOT_FOUND", normalized.sequence)
	var state = players[character_id]
	if normalized.sequence <= state.last_gameplay_sequence:
		return _failure("REPLAY_REJECTED", normalized.sequence)
	if normalized.sequence != state.last_gameplay_sequence + 1:
		return _failure("OUT_OF_ORDER_SEQUENCE", normalized.sequence)

	# A structurally valid, correctly ordered command consumes its sequence even
	# when domain preconditions fail. Retrying must use the next sequence and can
	# never repeat an earlier mutation.
	state.last_gameplay_sequence = normalized.sequence
	match normalized.type:
		GameplayProtocolV1.SELECT_TARGET:
			return _select_target(state, normalized)
		GameplayProtocolV1.ATTACK:
			return _attack(state, normalized)
		GameplayProtocolV1.PICKUP_DROP:
			return _pickup_drop(state, normalized)
		GameplayProtocolV1.USE_ITEM:
			return _use_item(state, normalized)
		GameplayProtocolV1.EQUIP_ITEM:
			return _equip_item(state, normalized)
		GameplayProtocolV1.UNEQUIP_ITEM:
			return _unequip_item(state, normalized)
		GameplayProtocolV1.SHOP_BUY:
			return _shop_buy(state, normalized)
		GameplayProtocolV1.SHOP_SELL:
			return _shop_sell(state, normalized)
		GameplayProtocolV1.QUEST_INTERACT:
			return _quest_interact(state, normalized)
		GameplayProtocolV1.TRAVEL:
			return _travel(state, normalized)
		GameplayProtocolV1.DISTRIBUTE_STAT:
			return _distribute_stat(state, normalized)
		GameplayProtocolV1.USE_SKILL:
			return _use_skill(state, normalized)
	return _failure("UNSUPPORTED_TYPE", normalized.sequence)


func _distribute_stat(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("CHARACTER_IS_DEAD", command.sequence)
	var result: Dictionary = state.distribute_stat(str(command.stat_name))
	if not result.ok:
		return _failure(result.code, command.sequence)
	_record_event("stat_distributed", {
		"character_id": state.character_id,
		"stat": str(command.stat_name),
		"remaining_points": state.stat_points,
	})
	return _success({"sequence": command.sequence}, command.sequence)


func advance_ticks(count: int = 1) -> void:
	if count < 1:
		return
	for _unused in range(count):
		tick += 1
		_process_player_respawns()
		_process_player_regen()
		_process_player_affects()
		_process_drop_despawns()
		_process_mob_tick()


# Afecciones del golpe del mob al jugador (NormalAttackAffect, battle.cpp:603-618):
# cada ENCHANT_* del proto es una probabilidad % independiente por golpe.
func _roll_attack_affects(mob_vnum: int, target) -> void:
	var definition := GameplayCatalog.mob(mob_vnum)
	var affects: Dictionary = _player_affects.get(target.character_id, {})
	var stun_pct := int(definition.get("stun_pct", 0))
	if stun_pct > 0 and _rng.randi_range(1, 100) <= stun_pct:
		affects.stun_until = tick + GameplayCatalog.STUN_TICKS
		_record_event("player_stunned", {"character_id": target.character_id})
	var slow_pct := int(definition.get("slow_pct", 0))
	if slow_pct > 0 and _rng.randi_range(1, 100) <= slow_pct:
		affects.slow_until = tick + GameplayCatalog.SLOW_TICKS
		_record_event("player_slowed", {"character_id": target.character_id})
	var poison_pct := int(definition.get("poison_pct", 0))
	if (
		poison_pct > 0
		and tick >= int(affects.get("poison_until", 0))
		and _rng.randi_range(1, 100) <= poison_pct
	):
		affects.poison_until = tick + GameplayCatalog.POISON_TICKS
		affects.next_poison_tick = tick + GameplayCatalog.POISON_TICK_INTERVAL_TICKS
		_record_event("player_poisoned", {"character_id": target.character_id})
	if not affects.is_empty():
		_player_affects[target.character_id] = affects


# Tick del veneno (poison_event, char_resist.cpp:44-79): 5% del MaxHP del PC
# cada 3 s mientras dura la afección (31 s ≈ 10 ticks).
func _process_player_affects() -> void:
	var character_ids := _player_affects.keys()
	character_ids.sort()
	for character_id in character_ids:
		var affects: Dictionary = _player_affects[character_id]
		var state = players.get(character_id)
		if state == null or state.is_dead:
			continue
		if tick < int(affects.get("poison_until", 0)) and tick >= int(affects.get("next_poison_tick", 0)):
			affects.next_poison_tick = tick + GameplayCatalog.POISON_TICK_INTERVAL_TICKS
			var poison_damage: int = maxi(
				1, int(state.max_hp) * GameplayCatalog.POISON_DAMAGE_PER_MILLE / 1000
			)
			_damage_player(state, poison_damage, 0)


## ¿El personaje está aturdido? (AFF_STUN: no se mueve ni ataca mientras dura.)
func is_player_stunned(character_id: int) -> bool:
	return tick < int(_player_affects.get(character_id, {}).get("stun_until", 0))


## Ticks de aturdimiento restantes y % de velocidad (SLOW: MOV_SPEED −30) para
## que el coordinador los proyecte al movement world. Seam de confianza.
func movement_impairment_for(character_id: int) -> Dictionary:
	var affects: Dictionary = _player_affects.get(character_id, {})
	return {
		"stun_ticks_left": maxi(0, int(affects.get("stun_until", 0)) - tick),
		"speed_percent": (
			100 + GameplayCatalog.SLOW_MOV_SPEED_DELTA
			if tick < int(affects.get("slow_until", 0))
			else 100
		),
	}


# Retira del suelo los drops caducados (item_destroy_event de 300 s, item.h:132).
func _process_drop_despawns() -> void:
	var expired: Array = []
	for drop_id in drops:
		if tick >= int(drops[drop_id].get("despawn_at_tick", GameplayCharacterState.MAX_INTEGER)):
			expired.append(drop_id)
	for drop_id in expired:
		drops.erase(drop_id)
		_remember_consumed_drop(int(drop_id))


func character_persisted_dict(character_id: int) -> Dictionary:
	if not players.has(character_id):
		return {}
	return players[character_id].to_persisted_dict()


func build_view_for(character_id: int) -> Dictionary:
	if not players.has(character_id):
		return _failure("CHARACTER_NOT_FOUND")
	var local = players[character_id]
	var public_mobs: Array[Dictionary] = []
	# Solo lo VISIBLE viaja en el snapshot: entidades a VIEW_RANGE(+bonus) del
	# jugador (config.cpp:103-104), como el área de visión por sectree original.
	var view_range := GameplayCatalog.VIEW_RANGE + GameplayCatalog.VIEW_BONUS_RANGE
	var mob_ids := _sorted_mob_ids_for_map(local.map_id)
	for entity_id in mob_ids:
		var mob: Dictionary = mobs.get(entity_id, {})
		if mob.is_empty():
			continue
		# Muerto Y con el cadáver ya expirado: la entidad está destruida a efectos
		# visibles (M2_DESTROY_CHARACTER); no viaja en el snapshot hasta reaparecer.
		if not bool(mob.alive) and tick >= int(mob.get("corpse_until_tick", 0)):
			continue
		if not _within_range(local.position, mob.position, view_range):
			continue
		public_mobs.append({
			"entity_id": int(mob.entity_id),
			"vnum": int(mob.vnum),
			"position_x": int(mob.position.x),
			"position_y": int(mob.position.y),
			"hp": int(mob.hp),
			"max_hp": int(mob.max_hp),
			"alive": bool(mob.alive),
		})
	var public_npcs: Array[Dictionary] = []
	var npc_ids := npcs.keys()
	npc_ids.sort()
	for entity_id in npc_ids:
		var npc: Dictionary = npcs[entity_id]
		if int(npc.map_id) != local.map_id:
			continue
		if not _within_range(local.position, npc.position, view_range):
			continue
		public_npcs.append({
			"entity_id": int(npc.entity_id),
			"vnum": int(npc.vnum),
			"position_x": int(npc.position.x),
			"position_y": int(npc.position.y),
			"role": str(GameplayCatalog.npc(int(npc.vnum)).get("role", "")),
		})
	var public_drops: Array[Dictionary] = []
	var drop_ids := drops.keys()
	drop_ids.sort()
	for entity_id in drop_ids:
		var drop: Dictionary = drops[entity_id]
		if int(drop.map_id) != local.map_id:
			continue
		if not _within_range(local.position, drop.position, view_range):
			continue
		public_drops.append({
			"entity_id": int(drop.entity_id),
			"kind": String(drop.get("kind", "item")),
			"vnum": int(drop.vnum),
			"count": int(drop.count),
			"amount": int(drop.get("amount", 0)),
			"position_x": int(drop.position.x),
			"position_y": int(drop.position.y),
			"pickup_allowed": (
				tick >= int(drop.owner_until_tick)
				or int(drop.owner_character_id) == character_id
			),
		})
	return _success({
		"tick": tick,
		"map_id": local.map_id,
		"local_state": local.to_client_dict(),
		"mobs": public_mobs,
		"npcs": public_npcs,
		"drops": public_drops,
	})


func _select_target(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var entity_id: int = command.target_entity_id
	if not mobs.has(entity_id):
		return _failure("TARGET_NOT_FOUND", command.sequence)
	var mob: Dictionary = mobs[entity_id]
	if not mob.alive:
		return _failure("TARGET_NOT_ALIVE", command.sequence)
	if mob.map_id != state.map_id:
		return _failure("TARGET_ON_OTHER_MAP", command.sequence)
	if not _within_range(state.position, mob.position, GameplayCatalog.ALPHA_PLACEHOLDER_TARGET_RANGE):
		return _failure("TARGET_OUT_OF_RANGE", command.sequence)
	selected_targets[state.character_id] = entity_id
	return _success({"target_entity_id": entity_id}, command.sequence)


func _attack(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	# Aturdido: el ataque se ignora en silencio (battle_is_attackable
	# `if (ch->IsStun() || ch->IsDead()) return false`, battle.cpp:80-82).
	if is_player_stunned(state.character_id):
		return _success({
			"hit": false, "miss_code": "ATTACKER_STUNNED", "target_entity_id": 0,
			"damage": 0, "target_hp": 0, "killed": false, "combo_index": 0,
			"knocked_back": false, "drop_entity_id": 0, "move_lock_ticks": 0,
		}, command.sequence)
	if tick < state.next_attack_tick:
		return _failure("ATTACK_COOLDOWN", command.sequence)

	# Índice del combo de espada (1..N): sube si el golpe encadena dentro de la
	# ventana, se reinicia si no. El último golpe (COMBO_KNOCKDOWN_HIT) derriba al mob.
	var combo_index := _advance_combo(state.character_id)
	# Si el cliente reporta el índice de combo VISUAL, MANDA él: así el empuje/derribo
	# caen exactamente en el golpe que ve el jugador (el finisher), sin desfase por
	# latencia o cadencia. Acotado a [1, hits] para no fiarnos ciegamente del cliente.
	var client_combo := int(command.get("combo_index", 0))
	if client_combo >= 1:
		combo_index = clampi(client_combo, 1, GameplayCatalog.COMBO_DEFAULT_HITS)
		_combo_state[state.character_id] = {"index": combo_index, "last_tick": tick}
	# El SWING siempre ocurre (el comando llega en el hit-frame de una motion que el
	# cliente ya reprodujo): consume cadencia y devuelve el candado de movimiento que
	# resta de motion tras el impacto (isLock del original). Cadencia derivada de la
	# velocidad de ataque (base 100 => 5 ticks); escalará sola con POINT_ATT_SPEED.
	state.next_attack_tick = mini(
		GameplayCharacterState.MAX_INTEGER,
		tick + GameplayCatalog.player_attack_interval_ticks(GameplayCatalog.DEFAULT_ATTACK_SPEED)
	)
	var move_lock_ticks := GameplayCatalog.combo_post_hit_lock_ticks(combo_index)

	# La VÍCTIMA viene EN el comando, como el dwVID del TPacketCGAttack original
	# (packet.h:576; input_main.cpp:1402-1407 Find(dwVID)) — la SELECCIÓN de UI
	# (CG_TARGET) no dirige el combate, solo la barra de vida. El golpe solo
	# CONECTA con una víctima válida: viva, mismo mapa, a rango melé, línea
	# despejada y fuera de zona segura. Si no, es un swing AL AIRE: sin daño y sin
	# código de error, como battle_is_attackable que ignora el golpe en silencio
	# (battle.cpp:60-64 IsDead => false, :116-117 => BATTLE_NONE sin respuesta).
	var target_id := int(command.get("target_entity_id", 0))
	var miss_code := ""
	if target_id == 0 or not mobs.has(target_id):
		miss_code = "NO_TARGET"
	else:
		var candidate: Dictionary = mobs[target_id]
		if not candidate.alive:
			miss_code = "TARGET_NOT_ALIVE"
		elif candidate.map_id != state.map_id:
			miss_code = "TARGET_ON_OTHER_MAP"
		# Distancia melé canónica: max(300, wAttackRange*1.15) del mob víctima
		# (battle_melee_attack, battle.cpp:123-147).
		elif not _within_range(
			state.position,
			candidate.position,
			GameplayCatalog.melee_attack_max_distance(int(candidate.get("attack_range", 0)))
		):
			miss_code = "ATTACK_OUT_OF_RANGE"
		elif not _segment_is_walkable(state.map_id, state.position, candidate.position):
			miss_code = "ATTACK_BLOCKED"
		# Zona segura (plaza): el golpe no puede conectar si el jugador o el mob
		# están en ATTR_BANPK (battle_is_attackable, battle.cpp:67-77).
		elif _combat_forbidden_by_safe_zone(state.map_id, state.position, candidate.position):
			miss_code = "ATTACK_IN_SAFE_ZONE"
	if not miss_code.is_empty():
		# Swing al aire: el paso hacia delante de la motion se aplica igual, hacia el
		# encaramiento actual (la root-motion del original no depende del objetivo).
		_advance_player_air_swing(state, combo_index)
		return _success({
			"hit": false,
			"miss_code": miss_code,
			"target_entity_id": 0,
			"damage": 0,
			"target_hp": 0,
			"killed": false,
			"combo_index": combo_index,
			"knocked_back": false,
			"drop_entity_id": 0,
			"move_lock_ticks": move_lock_ticks,
		}, command.sequence)

	var mob: Dictionary = mobs[target_id]
	# Paso hacia delante del combo (Accumulation del .msa): el personaje avanza hacia
	# el objetivo con cada golpe, sin atravesarlo. Es el desplazamiento fiel del combo.
	_advance_player_with_combo(state, mob, combo_index)
	var damage: int = _roll_player_melee_damage(state, mob)
	mob.hp = maxi(0, int(mob.hp) - damage)
	# Recibir daño fija al atacante como víctima del mob (aggro por daño,
	# CHARACTER::Damage → UpdateAggrPoint → SetVictim, char_battle.cpp:2227-2231):
	# así los mobs PASIVOS (sin AI_FLAG AGGR) responden al ser golpeados.
	if int(mob.get("target_character_id", 0)) == 0:
		mob.target_character_id = state.character_id
	# Empuje del combo: CADA golpe empuja al mob una distancia ∝ ExternalForce de su
	# motion (8/5/5/17). El 4º (GREAT) es el gran empuje + DERRIBO. Solo si sobrevive
	# al golpe (si muere, se procesa su muerte normal). Reinicia el combo tras el
	# finisher. `knocked_back` = true solo en el golpe que derriba (el finisher).
	var knocked_back := false
	if mob.hp > 0:
		_apply_combo_push(state, mob, combo_index)
		if combo_index >= GameplayCatalog.COMBO_KNOCKDOWN_HIT:
			knocked_back = true
			_combo_state[state.character_id].index = 0
	mobs[target_id] = mob
	_last_combat_tick[state.character_id] = tick
	_record_event("player_attack", {
		"character_id": state.character_id,
		"target_entity_id": target_id,
		"damage": damage,
		"combo_index": combo_index,
		"knocked_back": knocked_back,
	})
	# Piedra Metin: al cruzar umbrales de HP invoca oleadas de mobs.
	if mob.hp > 0 and GameplayCatalog.is_metin_stone(int(mob.vnum)):
		_maybe_spawn_metin_waves(mob)
	var drop_entity_id := 0
	if mob.hp == 0:
		drop_entity_id = _kill_mob(mob, state.character_id)
	return _success({
		"hit": true,
		"miss_code": "",
		"target_entity_id": target_id,
		"damage": damage,
		"target_hp": int(mob.hp),
		"killed": mob.hp == 0,
		"combo_index": combo_index,
		"knocked_back": knocked_back,
		"drop_entity_id": drop_entity_id,
		"move_lock_ticks": move_lock_ticks,
	}, command.sequence)


# Avanza el contador de combo del personaje y devuelve el índice del golpe actual
# (1 = primer golpe). Encadena si el golpe llega dentro de COMBO_RESET_TICKS del
# anterior; si no, reinicia a 1. Espeja el ComboIndexVector del cliente original.
func _advance_combo(character_id: int) -> int:
	var combo: Dictionary = _combo_state.get(character_id, {"index": 0, "last_tick": -1_000_000})
	if tick - int(combo.last_tick) <= GameplayCatalog.COMBO_RESET_TICKS:
		combo.index = int(combo.index) + 1
	else:
		combo.index = 1
	combo.last_tick = tick
	_combo_state[character_id] = combo
	return int(combo.index)


# Avance del combo: mueve al jugador hacia el objetivo el paso (Accumulation) del
# golpe actual, sin acercarse más que COMBO_ADVANCE_MIN_GAP (para no atravesar al
# mob) y respetando la colisión. Es el desplazamiento fiel del combo del original.
func _advance_player_with_combo(state, mob: Dictionary, combo_index: int) -> void:
	var advance := GameplayCatalog.combo_forward_advance(combo_index)
	if advance <= 0:
		return
	var mob_pos: Vector2i = mob.position
	var hero_pos: Vector2i = state.position
	var to_mob := Vector2(float(mob_pos.x - hero_pos.x), float(mob_pos.y - hero_pos.y))
	var dist := to_mob.length()
	if dist <= float(GameplayCatalog.COMBO_ADVANCE_MIN_GAP):
		return
	var step := minf(float(advance), dist - float(GameplayCatalog.COMBO_ADVANCE_MIN_GAP))
	var direction := to_mob / dist
	var destination := hero_pos + Vector2i(
		int(round(direction.x * step)), int(round(direction.y * step))
	)
	state.position = _walkable_step_toward(
		state.map_id, hero_pos, destination, int(ceil(step))
	)


# Paso hacia delante del golpe AL AIRE: sin víctima válida, el personaje avanza el
# |Accumulation.Y| de la motion hacia su encaramiento actual. En el original la
# root-motion del ataque desplaza SIEMPRE hacia m_fAdvancingRotation, haya o no
# enemigo (__AccumulationMovement no comprueba objetivo, ActorInstance.cpp:460-486).
func _advance_player_air_swing(state, combo_index: int) -> void:
	var advance := GameplayCatalog.combo_forward_advance(combo_index)
	if advance <= 0:
		return
	var facing := deg_to_rad(float(int(_facing_tenths.get(state.character_id, 0))) / 10.0)
	var direction := Vector2(cos(facing), sin(facing))
	var destination: Vector2i = state.position + Vector2i(
		int(round(direction.x * advance)), int(round(direction.y * advance))
	)
	state.position = _walkable_step_toward(state.map_id, state.position, destination, advance)


# Empuje del golpe de combo: desplaza al mob una distancia ∝ ExternalForce de la
# motion (combo_push_distance) alejándolo del jugador (parándose ante colisión). Solo
# el golpe finisher (GREAT, COMBO_KNOCKDOWN_HIT) lo DERRIBA además (knockdown_until_tick):
# el mob queda en el suelo (no se mueve ni ataca) mientras dura su animación de
# vuelo+levantarse. En 0.4.1 el empuje lo hacía el cliente; lo hacemos autoritativo con
# el mismo resultado observable.
func _apply_combo_push(state, mob: Dictionary, combo_index: int) -> void:
	# Las piedras Metin (y en el original edificios/puertas/NPC/razas gigantes) NO se
	# empujan (__CanPushDestActor, ActorInstanceBattle.cpp:555).
	if GameplayCatalog.is_metin_stone(int(mob.vnum)):
		return
	var push := GameplayCatalog.combo_push_distance(combo_index)
	if push <= 0:
		return
	var mob_pos: Vector2i = mob.position
	var hero_pos: Vector2i = state.position
	var away := Vector2(float(mob_pos.x - hero_pos.x), float(mob_pos.y - hero_pos.y))
	if away.length() < 0.001:
		away = Vector2(1.0, 0.0)
	away = away.normalized()
	var destination := mob_pos + Vector2i(
		int(round(away.x * push)), int(round(away.y * push))
	)
	mob.position = _walkable_step_toward(mob.map_id, mob_pos, destination, push)
	# Derribo solo en el finisher (GREAT).
	if combo_index >= GameplayCatalog.COMBO_KNOCKDOWN_HIT:
		mob.knockdown_until_tick = mini(
			GameplayCharacterState.MAX_INTEGER, tick + GameplayCatalog.KNOCKDOWN_TICKS
		)


# Habilidad activa de ataque: consume SP, respeta cooldown por personaje/skill y
# hace daño escalado sobre la misma ruta melee/muerte que el ataque normal (drops,
# oleadas de piedra, EXP y misiones). El objetivo llega en el propio comando
# (target_entity_id); se valida vivo, mismo mapa, en rango y con línea despejada,
# igual que _attack. El cooldown vive solo en el servidor (_skill_cooldowns), no en
# el snapshot; se expone al cliente en la respuesta.
func _use_skill(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var skill := GameplayCatalog.skill(int(command.skill_vnum))
	if skill.is_empty():
		return _failure("UNKNOWN_SKILL", command.sequence)
	if String(skill.class_id) != String(state.class_id):
		return _failure("SKILL_WRONG_CLASS", command.sequence)
	var target_id: int = command.target_entity_id
	if not mobs.has(target_id):
		return _failure("TARGET_NOT_FOUND", command.sequence)
	var mob: Dictionary = mobs[target_id]
	if not mob.alive:
		return _failure("TARGET_NOT_ALIVE", command.sequence)
	if mob.map_id != state.map_id:
		return _failure("TARGET_ON_OTHER_MAP", command.sequence)
	if not _within_range(
		state.position,
		mob.position,
		GameplayCatalog.melee_attack_max_distance(int(mob.get("attack_range", 0)))
	):
		return _failure("SKILL_OUT_OF_RANGE", command.sequence)
	if not _segment_is_walkable(state.map_id, state.position, mob.position):
		return _failure("SKILL_BLOCKED", command.sequence)
	var sp_cost := int(skill.sp_cost)
	if state.sp < sp_cost:
		return _failure("NOT_ENOUGH_SP", command.sequence)
	var cooldowns: Dictionary = _skill_cooldowns.get(state.character_id, {})
	if tick < int(cooldowns.get(int(skill.vnum), 0)):
		return _failure("SKILL_ON_COOLDOWN", command.sequence)

	# Todas las precondiciones pasan: solo ahora se tira el daño para NO perturbar el
	# RNG de combate en comandos rechazados. Misma tirada melee que el ataque normal;
	# la habilidad la escala por power_percent/100 (división entera, determinista).
	var base_damage := _roll_player_melee_damage(state, mob)
	var damage := base_damage * int(skill.power_percent) / 100
	state.sp -= sp_cost
	var next_skill_tick := mini(GameplayCharacterState.MAX_INTEGER, tick + int(skill.cooldown_ticks))
	cooldowns[int(skill.vnum)] = next_skill_tick
	_skill_cooldowns[state.character_id] = cooldowns
	mob.hp = maxi(0, int(mob.hp) - damage)
	mobs[target_id] = mob
	_last_combat_tick[state.character_id] = tick
	_record_event("skill_used", {
		"character_id": state.character_id,
		"skill_vnum": int(skill.vnum),
		"target_entity_id": target_id,
		"damage": damage,
		"sp_cost": sp_cost,
		"sp": state.sp,
	})
	# Piedra Metin: la habilidad también dispara sus oleadas al cruzar umbrales.
	if mob.hp > 0 and GameplayCatalog.is_metin_stone(int(mob.vnum)):
		_maybe_spawn_metin_waves(mob)
	var drop_entity_id := 0
	if mob.hp == 0:
		drop_entity_id = _kill_mob(mob, state.character_id)
	return _success({
		"skill_vnum": int(skill.vnum),
		"target_entity_id": target_id,
		"damage": damage,
		"target_hp": int(mob.hp),
		"killed": mob.hp == 0,
		"drop_entity_id": drop_entity_id,
		"sp": state.sp,
		"sp_cost": sp_cost,
		"cooldown_ticks": int(skill.cooldown_ticks),
		"next_skill_tick": next_skill_tick,
	}, command.sequence)


func _pickup_drop(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var drop_id: int = command.drop_entity_id
	if not drops.has(drop_id):
		if consumed_drop_ids.has(drop_id):
			return _failure("DROP_ALREADY_CONSUMED", command.sequence)
		return _failure("DROP_NOT_FOUND", command.sequence)
	var drop: Dictionary = drops[drop_id]
	if drop.map_id != state.map_id:
		return _failure("DROP_ON_OTHER_MAP", command.sequence)
	if (
		tick < int(drop.owner_until_tick)
		and int(drop.owner_character_id) != state.character_id
	):
		return _failure("DROP_NOT_OWNED", command.sequence)
	if not _within_range(state.position, drop.position, GameplayCatalog.ALPHA_PLACEHOLDER_INTERACTION_RANGE):
		return _failure("PICKUP_OUT_OF_RANGE", command.sequence)
	if not _segment_is_walkable(state.map_id, state.position, drop.position):
		return _failure("PICKUP_BLOCKED", command.sequence)
	if String(drop.get("kind", "item")) == "gold":
		return _pickup_gold_drop(state, drop_id, drop, command.sequence)
	var preflight: Dictionary = state.item_add_preflight(drop.vnum, drop.count)
	if not preflight.ok:
		return _failure(preflight.code, command.sequence)
	var add_result: Dictionary = state.add_item(drop.vnum, drop.count)
	if not add_result.ok:
		return _failure(add_result.code, command.sequence)
	drops.erase(drop_id)
	_remember_consumed_drop(drop_id)
	_record_event("drop_picked_up", {
		"character_id": state.character_id,
		"drop_entity_id": drop_id,
		"vnum": drop.vnum,
		"count": drop.count,
	})
	return _success({
		"drop_entity_id": drop_id,
		"vnum": drop.vnum,
		"count": drop.count,
		"inventory_slot": add_result.slot,
	}, command.sequence)


# Recoger una pila de oro: acredita yang directamente (no ocupa inventario).
func _pickup_gold_drop(state, drop_id: int, drop: Dictionary, sequence: int) -> Dictionary:
	var amount := int(drop.get("amount", 0))
	var credit: Dictionary = state.credit_gold(amount)
	drops.erase(drop_id)
	_remember_consumed_drop(drop_id)
	_record_event("gold_picked_up", {
		"character_id": state.character_id,
		"drop_entity_id": drop_id,
		"amount": int(credit.credited),
		"gold": state.gold,
	})
	return _success({
		"drop_entity_id": drop_id,
		"kind": "gold",
		"amount": int(credit.credited),
		"gold": state.gold,
	}, sequence)


func _use_item(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var slot: int = command.inventory_slot
	var entry: Variant = state.item_at(slot)
	if entry == null:
		return _failure("EMPTY_INVENTORY_SLOT", command.sequence)
	var definition := GameplayCatalog.item(int(entry.vnum))
	if definition.get("kind", "") != "consumable":
		return _failure("ITEM_NOT_USABLE", command.sequence)
	# Efecto genérico de USE_POTION (char_item.cpp): VALUE0 cura HP, VALUE1 SP.
	# El catálogo expone esos valores como heal_hp/heal_sp. Un consumible sin
	# efecto conocido se rechaza fail-closed hasta que se migre.
	var heal_hp: int = int(definition.get("heal_hp", 0))
	var heal_sp: int = int(definition.get("heal_sp", 0))
	if heal_hp <= 0 and heal_sp <= 0:
		return _failure("ITEM_NOT_IMPLEMENTED", command.sequence)
	# Fail-closed como en el original: una poción sólo se consume si tiene algo
	# que restaurar. Una de HP puro no se gasta con la vida llena; una de SP puro
	# no se gasta con el maná lleno.
	if heal_hp > 0 and heal_sp <= 0 and state.hp >= state.max_hp:
		return _failure("HP_ALREADY_FULL", command.sequence)
	if heal_sp > 0 and heal_hp <= 0 and state.sp >= state.max_sp:
		return _failure("SP_ALREADY_FULL", command.sequence)
	var hp_before: int = state.hp
	var sp_before: int = state.sp
	if heal_hp > 0:
		state.hp = mini(state.max_hp, state.hp + heal_hp)
	if heal_sp > 0:
		state.sp = mini(state.max_sp, state.sp + heal_sp)
	state.consume_one(slot)
	_record_event("item_used", {
		"character_id": state.character_id,
		"vnum": entry.vnum,
		"healed": state.hp - hp_before,
		"restored_sp": state.sp - sp_before,
	})
	return _success({
		"vnum": entry.vnum,
		"healed": state.hp - hp_before,
		"restored_sp": state.sp - sp_before,
		"hp": state.hp,
		"sp": state.sp,
	}, command.sequence)


func _equip_item(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var slot: int = command.inventory_slot
	var entry: Variant = state.item_at(slot)
	if entry == null:
		return _failure("EMPTY_INVENTORY_SLOT", command.sequence)
	var definition := GameplayCatalog.item(int(entry.vnum))
	if definition.get("kind", "") != "equipment":
		return _failure("ITEM_NOT_EQUIPPABLE", command.sequence)
	var equipment_slot: String = definition.equipment_slot
	var result: Dictionary = state.move_inventory_item_to_equipment(slot, equipment_slot)
	if not result.ok:
		return _failure(result.code, command.sequence)
	_record_event("item_equipped", {
		"character_id": state.character_id,
		"vnum": entry.vnum,
		"equipment_slot": equipment_slot,
	})
	return _success({
		"vnum": entry.vnum,
		"equipment_slot": equipment_slot,
	}, command.sequence)


func _unequip_item(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var equipment_slot: String = command.equipment_slot
	var entry: Variant = state.equipment.get(equipment_slot)
	if entry == null:
		return _failure("EMPTY_EQUIPMENT_SLOT", command.sequence)
	var result: Dictionary = state.move_equipment_to_inventory(equipment_slot)
	if not result.ok:
		return _failure(result.code, command.sequence)
	_record_event("item_unequipped", {
		"character_id": state.character_id,
		"vnum": entry.vnum,
		"equipment_slot": equipment_slot,
	})
	return _success({
		"vnum": entry.vnum,
		"inventory_slot": result.slot,
	}, command.sequence)


func _shop_buy(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var npc_id: int = command.npc_entity_id
	if not npcs.has(npc_id):
		return _failure("NPC_NOT_FOUND", command.sequence)
	var npc: Dictionary = npcs[npc_id]
	if npc.map_id != state.map_id:
		return _failure("NPC_ON_OTHER_MAP", command.sequence)
	if not _within_range(state.position, npc.position, GameplayCatalog.ALPHA_PLACEHOLDER_INTERACTION_RANGE):
		return _failure("SHOP_OUT_OF_RANGE", command.sequence)
	if not _segment_is_walkable(state.map_id, state.position, npc.position):
		return _failure("SHOP_BLOCKED", command.sequence)
	var unit_price := GameplayCatalog.shop_price(int(npc.vnum), command.item_vnum)
	if unit_price < 0:
		return _failure("ITEM_NOT_SOLD", command.sequence)
	var total_price := unit_price * int(command.count)
	if state.gold < total_price:
		return _failure("NOT_ENOUGH_GOLD", command.sequence)
	var preflight: Dictionary = state.item_add_preflight(command.item_vnum, command.count)
	if not preflight.ok:
		return _failure(preflight.code, command.sequence)
	var add_result: Dictionary = state.add_item(command.item_vnum, command.count)
	if not add_result.ok:
		return _failure(add_result.code, command.sequence)
	state.gold -= total_price
	_record_event("shop_purchase", {
		"character_id": state.character_id,
		"npc_entity_id": npc_id,
		"vnum": command.item_vnum,
		"count": command.count,
		"gold": total_price,
	})
	return _success({
		"vnum": command.item_vnum,
		"count": command.count,
		"gold_spent": total_price,
		"gold": state.gold,
		"inventory_slot": add_result.slot,
	}, command.sequence)


# Vender ítems del inventario al mismo NPC de tienda. El precio de venta es la
# mitad del de compra (los comercios recompran con descuento, char_item.cpp
# SellItem usa el valor del ítem); solo se recompra lo que la tienda ofrece.
func _shop_sell(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var npc_id: int = command.npc_entity_id
	if not npcs.has(npc_id):
		return _failure("NPC_NOT_FOUND", command.sequence)
	var npc: Dictionary = npcs[npc_id]
	if npc.map_id != state.map_id:
		return _failure("NPC_ON_OTHER_MAP", command.sequence)
	if not _within_range(state.position, npc.position, GameplayCatalog.ALPHA_PLACEHOLDER_INTERACTION_RANGE):
		return _failure("SHOP_OUT_OF_RANGE", command.sequence)
	if not _segment_is_walkable(state.map_id, state.position, npc.position):
		return _failure("SHOP_BLOCKED", command.sequence)
	var slot: int = command.inventory_slot
	var entry: Variant = state.item_at(slot)
	if entry == null:
		return _failure("EMPTY_INVENTORY_SLOT", command.sequence)
	var count: int = command.count
	if int(entry.count) < count:
		return _failure("NOT_ENOUGH_ITEMS", command.sequence)
	var buy_price := GameplayCatalog.shop_price(int(npc.vnum), int(entry.vnum))
	if buy_price < 0:
		return _failure("ITEM_NOT_SOLD", command.sequence)
	var unit_price := maxi(1, buy_price / 2)
	var vnum := int(entry.vnum)
	var total_gain := unit_price * count
	for _index in range(count):
		if not state.consume_one(slot):
			return _failure("EMPTY_INVENTORY_SLOT", command.sequence)
	var credit: Dictionary = state.credit_gold(total_gain)
	_record_event("shop_sale", {
		"character_id": state.character_id,
		"npc_entity_id": npc_id,
		"vnum": vnum,
		"count": count,
		"gold": int(credit.credited),
	})
	return _success({
		"vnum": vnum,
		"count": count,
		"gold_gained": int(credit.credited),
		"gold": state.gold,
		"inventory_slot": slot,
	}, command.sequence)


func _quest_interact(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var npc_id: int = command.npc_entity_id
	if not npcs.has(npc_id):
		return _failure("NPC_NOT_FOUND", command.sequence)
	var npc: Dictionary = npcs[npc_id]
	if int(npc.vnum) != GameplayCatalog.NPC_CITY_GUARD:
		return _failure("NPC_HAS_NO_INTRO_QUEST", command.sequence)
	if npc.map_id != state.map_id:
		return _failure("NPC_ON_OTHER_MAP", command.sequence)
	if not _within_range(state.position, npc.position, GameplayCatalog.ALPHA_PLACEHOLDER_INTERACTION_RANGE):
		return _failure("QUEST_OUT_OF_RANGE", command.sequence)
	if not _segment_is_walkable(state.map_id, state.position, npc.position):
		return _failure("QUEST_BLOCKED", command.sequence)
	var lv1_stage := int(state.quest_flags["main_quest_lv1.stage"])
	# lv1 aún no completada: mantiene el flujo original (inicia o rechaza la lv1).
	if lv1_stage < 2:
		if lv1_stage == 1:
			return _failure("QUEST_ALREADY_ACTIVE", command.sequence)
		state.quest_flags["main_quest_lv1.stage"] = 1
		_record_event("quest_started", {
			"character_id": state.character_id,
			"quest": "main_quest_lv1",
		})
		return _success({
			"quest": "main_quest_lv1",
			"stage": 1,
			"objective_mob_vnum": GameplayCatalog.MOB_WILD_DOG,
		}, command.sequence)
	# lv1 completada: el Guardián encadena la lv2 (cazar Lobos). Se inicia la primera
	# vez que se habla con él tras la lv1; si ya está activa o completada, se rechaza.
	var lv2_stage := int(state.quest_flags["main_quest_lv2.stage"])
	if lv2_stage == 2:
		return _failure("QUEST_ALREADY_COMPLETED", command.sequence)
	if lv2_stage == 1:
		return _failure("QUEST_ALREADY_ACTIVE", command.sequence)
	state.quest_flags["main_quest_lv2.stage"] = 1
	_record_event("quest_started", {
		"character_id": state.character_id,
		"quest": "main_quest_lv2",
	})
	return _success({
		"quest": "main_quest_lv2",
		"stage": 1,
		"objective_mob_vnum": GameplayCatalog.MOB_WOLF,
	}, command.sequence)


func _travel(state, command: Dictionary) -> Dictionary:
	if state.is_dead:
		return _failure("PLAYER_DEAD", command.sequence)
	var destination: int = command.destination_map_id
	if not GameplayCatalog.can_travel(state.empire_id, state.map_id, destination):
		return _failure("TRAVEL_NOT_ALLOWED", command.sequence)
	var origin: int = state.map_id
	var origin_town: Vector2i = town_spawns.get(origin, CityMapRules.default_spawn(origin))
	if not _within_range(state.position, origin_town, ALPHA_PLACEHOLDER_TRAVEL_TOWN_RADIUS):
		return _failure("TRAVEL_TOO_FAR_FROM_TOWN", command.sequence)
	var destination_town: Vector2i = town_spawns.get(
		destination,
		CityMapRules.default_spawn(destination)
	)
	if not position_validator.call(destination, destination_town):
		return _failure("TRAVEL_DESTINATION_BLOCKED", command.sequence)
	state.map_id = destination
	state.position = destination_town
	selected_targets[state.character_id] = 0
	_record_event("player_travel", {
		"character_id": state.character_id,
		"origin_map_id": origin,
		"destination_map_id": destination,
	})
	return _success({
		"origin_map_id": origin,
		"destination_map_id": destination,
		"position_x": state.position.x,
		"position_y": state.position.y,
	}, command.sequence)


func _kill_mob(mob: Dictionary, killer_character_id: int) -> int:
	mob.alive = false
	mob.hp = 0
	mob.target_character_id = 0
	# El cadáver deja de ser objetivo válido: limpia la selección de quien lo apuntara
	# para que el cliente no siga "atacando" el cuerpo (el servidor ya lo rechaza, pero
	# el swing se lanzaba igual). Un mob muerto NO se puede seleccionar ni atacar.
	for cid: Variant in selected_targets.keys():
		if int(selected_targets[cid]) == int(mob.entity_id):
			selected_targets[cid] = 0
	# Ciclo canónico de la muerte (char_battle.cpp:1438-1460 + regen.cpp): cadáver
	# visible 10 s (dead_event) → la entidad se destruye (--regen->count) → el
	# regen_event repone al de regen_seconds. El respawn corre DESPUÉS del cadáver.
	mob.corpse_until_tick = mini(
		GameplayCharacterState.MAX_INTEGER, tick + GameplayCatalog.MOB_CORPSE_TICKS
	)
	var respawn_delay := int(mob.get(
		"respawn_ticks", GameplayCatalog.ALPHA_PLACEHOLDER_MOB_RESPAWN_TICKS
	))
	mob.respawn_at_tick = mini(
		GameplayCharacterState.MAX_INTEGER, int(mob.corpse_until_tick) + respawn_delay
	)
	mobs[mob.entity_id] = mob
	var drop_id := _spawn_drop(mob, killer_character_id)
	var gold_drop_id := _spawn_gold_drop(mob, killer_character_id)
	_record_event("mob_killed", {
		"entity_id": mob.entity_id,
		"vnum": mob.vnum,
		"killer_character_id": killer_character_id,
		"drop_entity_id": drop_id,
		"gold_drop_entity_id": gold_drop_id,
	})
	var killer = players.get(killer_character_id)
	if killer != null:
		var definition := GameplayCatalog.mob(int(mob.vnum))
		var exp_reward := int(definition.get("exp_reward", 0))
		if exp_reward > 0:
			# GiveExp (char_battle.cpp:2256-2363): la EXP del proto se ajusta por el
			# delta de nivel (CALCULATE_VALUE_LVDELTA, aiPercentByDeltaLev) y se capa
			# a 1/10 de la EXP del nivel actual por muerte (:2353). En el alpha el
			# único atacante se lleva el 100% (el reparto por daño es trivial en solo).
			exp_reward = exp_reward * GameplayCatalog.percent_by_delta_level(
				int(killer.level), int(definition.get("level", 0))
			) / 100
			exp_reward = mini(exp_reward, GameplayCatalog.exp_for_level(int(killer.level)) / 10)
		if exp_reward > 0:
			var progress: Dictionary = killer.grant_experience(exp_reward)
			_record_event("experience_gained", {
				"character_id": killer_character_id,
				"amount": exp_reward,
				"levels_gained": int(progress.get("levels_gained", 0)),
				"new_level": killer.level,
			})
	if (
		killer != null
		and int(mob.vnum) == GameplayCatalog.MOB_WILD_DOG
		and int(killer.quest_flags["main_quest_lv1.stage"]) == 1
	):
		killer.quest_flags["main_quest_lv1.stage"] = 2
		killer.quest_flags["main_quest_lv1.wild_dogs"] = GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS
		killer.quest_flags["main_quest_lv1.completed"] = true
		var gold_result: Dictionary = killer.credit_gold(
			GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REWARD_GOLD
		)
		_record_event("quest_completed", {
			"character_id": killer_character_id,
			"quest": "main_quest_lv1",
			"gold_credited": gold_result.credited,
		})
	# main_quest_lv2: con la misión activa, cada Lobo (vnum 102) muerto incrementa el
	# contador; al alcanzar M se completa con recompensa de oro y EXP. Determinista y
	# fail-closed: sólo progresa si la lv2 está en curso (stage 1).
	if (
		killer != null
		and int(mob.vnum) == GameplayCatalog.MOB_WOLF
		and int(killer.quest_flags["main_quest_lv2.stage"]) == 1
	):
		var required: int = GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES
		var wolves := int(killer.quest_flags["main_quest_lv2.wolves"]) + 1
		if wolves >= required:
			killer.quest_flags["main_quest_lv2.stage"] = 2
			killer.quest_flags["main_quest_lv2.wolves"] = required
			killer.quest_flags["main_quest_lv2.completed"] = true
			var lv2_gold: Dictionary = killer.credit_gold(
				GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REWARD_GOLD
			)
			var lv2_exp: Dictionary = killer.grant_experience(
				GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REWARD_EXP
			)
			_record_event("quest_completed", {
				"character_id": killer_character_id,
				"quest": "main_quest_lv2",
				"gold_credited": lv2_gold.credited,
				"exp_credited": GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REWARD_EXP,
				"levels_gained": int(lv2_exp.get("levels_gained", 0)),
			})
		else:
			killer.quest_flags["main_quest_lv2.wolves"] = wolves
			_record_event("quest_progress", {
				"character_id": killer_character_id,
				"quest": "main_quest_lv2",
				"wolves": wolves,
				"required": required,
			})
	return drop_id


func _register_drop(
	map_id: int,
	position: Vector2i,
	owner_character_id: int,
	payload: Dictionary
) -> int:
	if drops.size() >= MAX_ACTIVE_DROPS:
		var oldest_ids := drops.keys()
		oldest_ids.sort()
		var evicted_id: int = oldest_ids[0]
		drops.erase(evicted_id)
		_remember_consumed_drop(evicted_id)
	while (
		_next_drop_entity_id <= MAX_DROP_ENTITY_ID
		and _entity_id_in_use(_next_drop_entity_id)
	):
		_next_drop_entity_id += 1
	if _next_drop_entity_id > MAX_DROP_ENTITY_ID:
		return 0
	var drop_id := _next_drop_entity_id
	_next_drop_entity_id += 1
	var drop := {
		"entity_id": drop_id,
		"map_id": map_id,
		"position": position,
		"owner_character_id": owner_character_id,
		"owner_until_tick": mini(
			GameplayCharacterState.MAX_INTEGER,
			tick + GameplayCatalog.DROP_OWNERSHIP_TICKS
		),
		# El drop desaparece del suelo a los 300 s (item_destroy_event).
		"despawn_at_tick": mini(
			GameplayCharacterState.MAX_INTEGER,
			tick + GameplayCatalog.DROP_DESPAWN_TICKS
		),
	}
	drop.merge(payload, true)
	drops[drop_id] = drop
	return drop_id


func _spawn_drop(mob: Dictionary, owner_character_id: int) -> int:
	var definition := GameplayCatalog.mob(int(mob.vnum))
	var drop_vnum := int(definition.get("drop_vnum", 0))
	# DROP_ITEM=0 en el proto => sin ítem (solo yang). Fail-closed además a los
	# ítems que el catálogo soporta: un ítem aún no portado no se materializa.
	if drop_vnum <= 0 or not GameplayCatalog.is_supported_item(drop_vnum):
		return 0
	return _register_drop(int(mob.map_id), mob.position, owner_character_id, {
		"kind": "item",
		"vnum": drop_vnum,
		"count": 1,
		"amount": 0,
	})


# Oro al morir el mob (RewardGold, char_battle.cpp:501-682): cae con probabilidad
# = iGoldPercent del RANGO del mob modulada por el delta de nivel; el monto es
# Random(gold_min, gold_max) y con >= 3 de oro se parte en Random(1,3) pilas
# dispersas ±(7*20) unidades alrededor del cadáver.
func _spawn_gold_drop(mob: Dictionary, owner_character_id: int) -> int:
	var definition := GameplayCatalog.mob(int(mob.vnum))
	var gold_max := int(definition.get("gold_max", 0))
	if gold_max <= 0:
		return 0
	var killer = players.get(owner_character_id)
	var killer_level := int(killer.level) if killer != null else 1
	var percent := GameplayCatalog.gold_drop_percent(
		str(definition.get("rank", "PAWN")), killer_level, int(definition.get("level", 0))
	)
	if _drop_rng.randi_range(1, 100) > percent:
		return 0
	var gold_min := maxi(1, int(definition.get("gold_min", 0)))
	var amount := _drop_rng.randi_range(mini(gold_min, gold_max), gold_max)
	var split_count := 1
	if amount >= 3:
		split_count = _drop_rng.randi_range(1, 3)
	var first_pile_id := 0
	for _pile in range(split_count):
		var scatter := Vector2i(
			_drop_rng.randi_range(-7, 7) * 20, _drop_rng.randi_range(-7, 7) * 20
		)
		var pile_id := _register_drop(
			int(mob.map_id), mob.position + scatter, owner_character_id, {
				"kind": "gold",
				"vnum": 0,
				"count": 1,
				"amount": amount / split_count,
			}
		)
		if first_pile_id == 0:
			first_pile_id = pile_id
	return first_pile_id


func _process_player_respawns() -> void:
	var character_ids := players.keys()
	character_ids.sort()
	for character_id in character_ids:
		var state = players[character_id]
		if not state.is_dead or tick < state.respawn_at_tick:
			continue
		state.is_dead = false
		state.hp = state.max_hp
		state.sp = state.max_sp
		var spawn: Vector2i = town_spawns.get(state.map_id, CityMapRules.default_spawn(state.map_id))
		if not position_validator.call(state.map_id, spawn):
			continue
		state.position = spawn
		state.respawn_at_tick = 0
		selected_targets[character_id] = 0
		_record_event("player_respawned", {
			"character_id": character_id,
			"map_id": state.map_id,
		})


# Regeneración natural fuera de combate (char.cpp recovery_event, cada 3 s).
# Alpha: recupera si está vivo y por debajo del máximo; el gating fino por
# combate/veneno/movimiento del original queda pendiente.
func _process_player_regen() -> void:
	if tick % GameplayCatalog.NATURAL_REGEN_INTERVAL_TICKS != 0:
		return
	var character_ids := players.keys()
	character_ids.sort()
	for character_id in character_ids:
		var state = players[character_id]
		if state.is_dead:
			continue
		# Fuera de combate: sin daño dado ni recibido en el último intervalo.
		var last_combat: int = int(_last_combat_tick.get(character_id, -1_000_000))
		if tick - last_combat < GameplayCatalog.NATURAL_REGEN_INTERVAL_TICKS:
			continue
		var changed := false
		if state.hp < state.max_hp:
			var hp_gain: int = (
				GameplayCatalog.NATURAL_HP_REGEN_FLAT
				+ state.max_hp * GameplayCatalog.NATURAL_HP_REGEN_PERCENT / 100
			)
			state.hp = mini(state.max_hp, state.hp + hp_gain)
			changed = true
		if state.sp < state.max_sp:
			var sp_gain: int = (
				GameplayCatalog.NATURAL_SP_REGEN_FLAT
				+ state.max_sp * GameplayCatalog.NATURAL_SP_REGEN_PERCENT / 100
			)
			state.sp = mini(state.max_sp, state.sp + sp_gain)
			changed = true
		if changed:
			_record_event("player_regen", {
				"character_id": character_id,
				"hp": state.hp,
				"sp": state.sp,
			})


# Invoca las oleadas de la piedra Metin que correspondan a su HP actual
# (char_state.cpp __StateIdle_Stone): cada umbral cruzado hacia abajo dispara
# una oleada, una sola vez.
func _maybe_spawn_metin_waves(stone: Dictionary) -> void:
	var max_hp := maxi(1, int(stone.max_hp))
	var hp_percent := int(stone.hp) * 100 / max_hp
	var should_have := 0
	for threshold in GameplayCatalog.METIN_WAVE_HP_THRESHOLDS:
		if hp_percent <= int(threshold):
			should_have += 1
	while int(stone.wave_count_triggered) < should_have:
		_spawn_metin_wave(stone)
		stone.wave_count_triggered = int(stone.wave_count_triggered) + 1


# Spawnea un grupo de mobs repartidos alrededor de la piedra. spawn_mob valida
# mapa/colisión; los puntos no válidos se omiten.
func _spawn_metin_wave(stone: Dictionary) -> void:
	var center: Vector2i = stone.position
	var map_id := int(stone.map_id)
	var count := GameplayCatalog.METIN_WAVE_MOB_COUNT
	for wave_index in range(count):
		var angle := TAU * float(wave_index) / float(count)
		var offset := Vector2i(
			roundi(cos(angle) * GameplayCatalog.METIN_WAVE_SPAWN_RADIUS),
			roundi(sin(angle) * GameplayCatalog.METIN_WAVE_SPAWN_RADIUS)
		)
		var entity_id := _next_wave_entity_id
		_next_wave_entity_id += 1
		if spawn_mob(entity_id, GameplayCatalog.MOB_WILD_DOG, map_id, center + offset).ok:
			# Los invocados por piedra no llevan regen (el original los spawnea sin
			# LPREGEN): mueren, su cadáver expira y desaparecen definitivamente.
			mobs[entity_id]["no_respawn"] = true


func _process_mob_tick() -> void:
	# Jugadores VIVOS por mapa: puerta de actividad (los mobs lejos de todo
	# jugador no actúan, como la activación por sectree del original).
	var players_by_map: Dictionary = {}
	var character_ids := players.keys()
	character_ids.sort()
	for character_id in character_ids:
		var state = players[character_id]
		if state.is_dead:
			continue
		if not players_by_map.has(state.map_id):
			players_by_map[state.map_id] = []
		players_by_map[state.map_id].append(state)
	var activity_range := GameplayCatalog.VIEW_RANGE + GameplayCatalog.VIEW_BONUS_RANGE
	var map_ids := _mob_ids_by_map.keys()
	map_ids.sort()
	for map_id in map_ids:
		var map_players: Array = players_by_map.get(map_id, [])
		var stale: Array = []
		for mob_id in _sorted_mob_ids_for_map(int(map_id)):
			var mob: Dictionary = mobs.get(mob_id, {})
			if mob.is_empty():
				stale.append(mob_id)
				continue
			if not mob.alive:
				# Cadáver visible (dead_event 10 s): sigue en el mundo pero no actúa.
				if tick < int(mob.get("corpse_until_tick", 0)):
					continue
				# Invocados de oleada de piedra: no llevan regen en el original; al
				# expirar el cadáver la entidad desaparece para siempre.
				if bool(mob.get("no_respawn", false)):
					mobs.erase(mob_id)
					stale.append(mob_id)
					continue
				# Oculto: reaparece cuando vence su temporizador de regen (y, si es
				# de grupo, cuando el grupo entero puede reaparecer junto).
				if tick >= int(mob.respawn_at_tick):
					_try_respawn_mob(mob)
				continue

			# Recuperación de HP del mob (recovery_event, char.cpp:2306-2440): tras
			# recibir daño recupera max(1, MaxHP*bRegenPercent/100) cada bRegenCycle
			# segundos hasta llenarse. Corre aunque no haya jugadores cerca.
			if int(mob.hp) < int(mob.max_hp):
				if tick >= int(mob.get("next_hp_regen_tick", 0)):
					if int(mob.get("next_hp_regen_tick", 0)) > 0:
						var definition := GameplayCatalog.mob(int(mob.vnum))
						var regen_percent := int(definition.get("regen_percent", 0))
						mob.hp = mini(
							int(mob.max_hp),
							int(mob.hp) + maxi(1, int(mob.max_hp) * regen_percent / 100)
						)
					mob.next_hp_regen_tick = tick + maxi(1, int(GameplayCatalog.mob(
						int(mob.vnum)
					).get("regen_cycle", 1))) * 1000 / GameplayCatalog.MS_PER_TICK
			else:
				mob.next_hp_regen_tick = 0

			# El abandono de la víctima (>= 4000 u, char_state.cpp:1032-1045) se
			# evalúa SIEMPRE, incluso con el mob inactivo: un mob congelado lejos
			# no puede retener a su víctima para siempre (persecución infinita).
			if int(mob.target_character_id) != 0 and _valid_mob_target(mob, int(mob.target_character_id)) == null:
				mob.target_character_id = 0
			if map_players.is_empty():
				continue
			# Puerta de actividad: solo actúa con algún jugador a rango de visión.
			var active := false
			for state in map_players:
				if _within_range(mob.position, state.position, activity_range):
					active = true
					break
			if not active:
				continue

			# Derribo por el último golpe del combo: el mob queda en el suelo y no
			# actúa (ni se mueve ni ataca) hasta que pasa el aturdimiento.
			if tick < int(mob.get("knockdown_until_tick", 0)):
				continue

			var target = _valid_mob_target(mob, int(mob.target_character_id))
			if target == null:
				mob.target_character_id = 0
				# Solo los mobs con AI_FLAG AGGR buscan víctima a la vista, en su
				# wAggressiveSight (char_state.cpp:658-664, :944-947 FindVictim).
				# Los pasivos adquieren víctima al ser dañados (char_battle.cpp:2227).
				if bool(mob.get("aggressive", false)):
					target = _nearest_aggro_target(mob)
					if target != null:
						mob.target_character_id = target.character_id
			var move_step := GameplayCatalog.mob_move_units_per_tick(int(mob.get("move_speed", 100)))
			if target == null:
				# ALPHA_PLACEHOLDER_RETURN_TO_SPAWN: el original hace wander aleatorio
				# al perder la víctima; el port acotado vuelve a su punto de regen.
				if not bool(mob.get("no_move", false)):
					mob.position = _walkable_step_toward(
						mob.map_id, mob.position, mob.spawn_position, move_step
					)
				continue

			if not _within_range(
				mob.position,
				target.position,
				# El mob golpea a wAttackRange*1.15 del proto (char_state.cpp:1047).
				int(float(int(mob.get("attack_range", 175))) * GameplayCatalog.MOB_ATTACK_RANGE_FACTOR)
			):
				if not bool(mob.get("no_move", false)):
					mob.position = _mob_step_toward(
						mob.map_id, mob.position, target.position, move_step
					)
			elif tick >= int(mob.next_attack_tick) and int(GameplayCatalog.mob(int(mob.vnum)).get("damage_max", 0)) > 0:
				# Zona segura (plaza): el mob no puede dañar al jugador si él o el
				# jugador están en ATTR_BANPK. El mob puede seguir acercándose.
				if (
					_segment_is_walkable(mob.map_id, mob.position, target.position)
					and not _combat_forbidden_by_safe_zone(mob.map_id, mob.position, target.position)
				):
					# Cadencia canónica: CalculateDuration(ATT_SPEED, 2000) ≈ 2000 ms
					# (40 ticks a velocidad 100).
					mob.next_attack_tick = mini(
						GameplayCharacterState.MAX_INTEGER,
						tick + GameplayCatalog.mob_attack_interval_ticks(int(mob.attack_speed))
					)
					var mob_damage := _roll_mob_melee_damage(int(mob.vnum), target)
					_damage_player(target, mob_damage, int(mob.entity_id))
					_roll_attack_affects(int(mob.vnum), target)
		for mob_id in stale:
			_mob_ids_by_map[map_id].erase(mob_id)


# Ids de mob del mapa en orden determinista (el índice se ordena bajo demanda).
func _sorted_mob_ids_for_map(map_id: int) -> Array:
	if not _mob_ids_by_map.has(map_id):
		return []
	if bool(_mob_order_dirty.get(map_id, false)):
		_mob_ids_by_map[map_id].sort()
		_mob_order_dirty[map_id] = false
	return _mob_ids_by_map[map_id]


# Reaparición canónica: el regen original crea un mob NUEVO en una celda ALEATORIA
# del rect de su regla (SpawnMobRange, 16 intentos, char_manager.cpp:440-474) cuando
# el regen_event repone max_count tras destruirse el cadáver (regen.cpp:325-383;
# --regen->count en CHARACTER::Destroy, char.cpp:385-396). El port reutiliza el
# entity_id (mundo acotado) pero replica lo observable: el cuerpo desaparece al
# expirar el cadáver y el mob REAPARECE con HP lleno en otra celda de su área.
func _try_respawn_mob(mob: Dictionary) -> void:
	var group_id := str(mob.get("group_id", ""))
	if group_id.is_empty():
		_respawn_mob_at(mob, _random_respawn_position(mob))
		return
	# Grupo (SpawnGroup): reaparece ENTERO y junto — líder en celda aleatoria del
	# rect, miembros ±300-500 alrededor (char_manager.cpp:561-632). Coordina el
	# líder (member_index 0); espera a que ningún miembro siga vivo o en cadáver.
	# ALPHA_PLACEHOLDER_GROUP_RESPAWN_AFTER_WIPE: el original repone el grupo al
	# destruirse el LÍDER aunque queden miembros vivos (los ids crecen sin límite);
	# el port acotado espera al wipe del trío para reutilizar sus ids.
	if int(mob.get("member_index", 0)) != 0:
		return
	var member_ids := _group_member_ids(group_id)
	for member_id in member_ids:
		var member: Dictionary = mobs.get(member_id, {})
		if member.is_empty():
			continue
		if bool(member.alive) or tick < int(member.respawn_at_tick):
			return
	var anchor := _random_respawn_position(mob)
	_respawn_mob_at(mob, anchor)
	for member_id in member_ids:
		if member_id == int(mob.entity_id):
			continue
		var member: Dictionary = mobs.get(member_id, {})
		if member.is_empty():
			continue
		anchor = _random_member_position(int(member.map_id), anchor)
		_respawn_mob_at(member, anchor)


# Cache de miembros por grupo (los grupos son estáticos tras el load del mundo;
# los invocados de oleada no llevan grupo). Se construye entera en el primer uso.
var _group_members_cache: Dictionary = {}


func _group_member_ids(group_id: String) -> Array:
	if _group_members_cache.is_empty():
		for entity_id in mobs:
			var member_group := str(mobs[entity_id].get("group_id", ""))
			if member_group.is_empty():
				continue
			if not _group_members_cache.has(member_group):
				_group_members_cache[member_group] = []
			_group_members_cache[member_group].append(int(entity_id))
		for cached_group in _group_members_cache:
			_group_members_cache[cached_group].sort()
	return _group_members_cache.get(group_id, [])


## Reconstruye los índices tras inyectar el diccionario de mobs completo (el
## coordinador reemplaza `mobs` al cargar el contenido del mundo).
func rebuild_mob_index() -> void:
	_mob_ids_by_map.clear()
	_mob_order_dirty.clear()
	_group_members_cache.clear()
	for entity_id in mobs:
		var map_id := int(mobs[entity_id].map_id)
		if not _mob_ids_by_map.has(map_id):
			_mob_ids_by_map[map_id] = []
		_mob_ids_by_map[map_id].append(int(entity_id))
		_mob_order_dirty[map_id] = true


func _respawn_mob_at(mob: Dictionary, position: Vector2i) -> void:
	mob.alive = true
	mob.hp = mob.max_hp
	mob.position = position
	# El punto de regen del mob NUEVO es donde brota: leash y retorno se anclan ahí.
	mob.spawn_position = position
	mob.target_character_id = 0
	mob.next_attack_tick = tick
	mob.respawn_at_tick = 0
	mob.corpse_until_tick = 0
	mob.knockdown_until_tick = 0
	_record_event("mob_respawned", {"entity_id": int(mob.entity_id)})


# Celda aleatoria del área de regen del mob (16 intentos sobre colisión, como
# SpawnMobRange); sin área o sin celda válida, cae a su último punto de spawn.
func _random_respawn_position(mob: Dictionary) -> Vector2i:
	var area: Variant = mob.get("respawn_area")
	var fallback: Vector2i = mob.spawn_position
	if typeof(area) != TYPE_RECT2I:
		return fallback
	var rect: Rect2i = area
	var map_id := int(mob.map_id)
	for _attempt in range(GameplayCatalog.SPAWN_RANGE_RETRIES):
		var candidate := Vector2i(
			_respawn_rng.randi_range(rect.position.x, rect.end.x),
			_respawn_rng.randi_range(rect.position.y, rect.end.y)
		)
		if CityMapRules.contains(map_id, candidate) and position_validator.call(map_id, candidate):
			return candidate
	return fallback


# Punto de un miembro del grupo: caja re-anclada ±Random(300,500) alrededor del
# anterior y celda aleatoria dentro (SpawnGroup, char_manager.cpp:604-607).
func _random_member_position(map_id: int, anchor: Vector2i) -> Vector2i:
	for _attempt in range(GameplayCatalog.SPAWN_RANGE_RETRIES):
		var min_x := anchor.x - _respawn_rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var max_x := anchor.x + _respawn_rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var min_y := anchor.y - _respawn_rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var max_y := anchor.y + _respawn_rng.randi_range(
			GameplayCatalog.GROUP_MEMBER_OFFSET_MIN, GameplayCatalog.GROUP_MEMBER_OFFSET_MAX
		)
		var candidate := Vector2i(
			_respawn_rng.randi_range(min_x, max_x),
			_respawn_rng.randi_range(min_y, max_y)
		)
		if CityMapRules.contains(map_id, candidate) and position_validator.call(map_id, candidate):
			return candidate
	return anchor


func _valid_mob_target(mob: Dictionary, character_id: int):
	if character_id == 0 or not players.has(character_id):
		return null
	var state = players[character_id]
	if state.is_dead or state.map_id != mob.map_id:
		return null
	# Abandono canónico: si la víctima queda a >= 4000 unidades, el mob la suelta
	# ("Give up because the target is far away", char_state.cpp:1032-1045).
	if not _within_range(mob.position, state.position, GameplayCatalog.MOB_GIVE_UP_DISTANCE):
		return null
	return state


# Víctima a la vista para mobs AGRESIVOS (FindVictim): el jugador vivo más
# cercano dentro del wAggressiveSight del PROPIO mob (char_state.cpp:658-664).
func _nearest_aggro_target(mob: Dictionary):
	var best = null
	var best_distance := 9_223_372_036_854_775_807
	var sight := int(mob.get("aggressive_sight", 0))
	if sight <= 0:
		return null
	var character_ids := players.keys()
	character_ids.sort()
	for character_id in character_ids:
		var state = players[character_id]
		if state.is_dead or state.map_id != mob.map_id:
			continue
		var distance := _distance_squared(mob.position, state.position)
		if distance > sight * sight:
			continue
		if distance < best_distance:
			best = state
			best_distance = distance
	return best


func _roll_player_melee_damage(state, mob: Dictionary) -> int:
	# Golpe normal jugador -> mob con la fórmula canónica. El arma equipada aporta
	# rango de daño y refino; sin arma, golpe a puño débil. El att grade se calcula
	# por clase (guerrero/sura=2*ST; asesino/chamán con su rama de iStatAtk).
	var att_grade := GameplayCatalog.att_grade(
		str(state.class_id),
		int(state.level),
		int(state.strength),
		int(state.dexterity),
		int(state.intelligence)
	)
	var definition := GameplayCatalog.mob(int(mob.vnum))
	var rating := GameplayCatalog.attack_rating(
		int(state.dexterity),
		int(state.level),
		int(definition.get("dx", 0))
	)
	var def_grade := GameplayCatalog.mob_def_grade(
		int(definition.get("level", 0)),
		int(definition.get("ht", 0)),
		int(definition.get("base_def", 0))
	)
	var weapon_min: int = GameplayCatalog.ALPHA_PLACEHOLDER_FIST_DAMAGE_MIN
	var weapon_max: int = GameplayCatalog.ALPHA_PLACEHOLDER_FIST_DAMAGE_MAX
	var weapon_refine := 0
	var weapon: Variant = state.equipment[GameplayCatalog.EQUIPMENT_WEAPON]
	if weapon != null:
		var item_definition := GameplayCatalog.item(int(weapon.vnum))
		weapon_min = int(item_definition.get("damage_min", weapon_min))
		weapon_max = int(item_definition.get("damage_max", weapon_max))
		# value5 (refino); la espada +0 no lo trae, así que queda en 0.
		weapon_refine = int(item_definition.get("refine", 0))
	# Se tiran ambos dados siempre (incluida la tirada baja del clamp) para que la
	# secuencia del RNG sea independiente de la rama tomada -> reproducible.
	var weapon_roll := _rng.randi_range(weapon_min, weapon_max)
	var low_roll := _rng.randi_range(1, 5)
	return GameplayCatalog.compute_melee_damage(
		att_grade,
		int(state.level),
		weapon_roll,
		weapon_refine,
		rating,
		def_grade,
		low_roll
	)


func _roll_mob_melee_damage(mob_vnum: int, target) -> int:
	# Golpe normal mob -> jugador con la fórmula canónica. weapon_roll = daño del
	# mob (Random(dmg_min, dmg_max)); refino = 0.
	var definition := GameplayCatalog.mob(mob_vnum)
	var mob_level := int(definition.get("level", 0))
	var att_grade := GameplayCatalog.mob_att_grade(mob_level, int(definition.get("st", 0)))
	var rating := GameplayCatalog.attack_rating(
		int(definition.get("dx", 0)),
		mob_level,
		int(target.dexterity)
	)
	var def_grade := GameplayCatalog.player_def_grade(int(target.level), int(target.vitality))
	var weapon_roll := _rng.randi_range(
		int(definition.get("damage_min", 0)),
		int(definition.get("damage_max", 0))
	)
	var low_roll := _rng.randi_range(1, 5)
	var damage := GameplayCatalog.compute_melee_damage(
		att_grade,
		mob_level,
		weapon_roll,
		0,
		rating,
		def_grade,
		low_roll
	)
	# Crítico del mob (ENCHANT_CRITICAL de mob_proto): el jugador no tiene resistencia
	# al crítico en el alpha (sin items). Solo se tira el dado si el mob puede critear,
	# así el resto de mobs conservan su secuencia de RNG. En crítico el daño se dobla.
	var crit_chance := GameplayCatalog.melee_critical_chance(int(definition.get("critical_pct", 0)))
	if crit_chance > 0 and _rng.randi_range(1, 100) <= crit_chance:
		damage *= 2
	return damage


func _damage_player(state, damage: int, mob_entity_id: int) -> void:
	if state.is_dead:
		return
	state.hp = maxi(0, state.hp - damage)
	_last_combat_tick[state.character_id] = tick
	_record_event("mob_attack", {
		"mob_entity_id": mob_entity_id,
		"character_id": state.character_id,
		"damage": damage,
	})
	if state.hp > 0:
		return
	state.is_dead = true
	state.respawn_at_tick = mini(
		GameplayCharacterState.MAX_INTEGER,
		tick + GameplayCatalog.ALPHA_PLACEHOLDER_PLAYER_RESPAWN_TICKS
	)
	selected_targets[state.character_id] = 0
	# Penalización de EXP al morir (char_battle.cpp DeathPenalty): se pierde un
	# porcentaje (por nivel) de la EXP necesaria para el siguiente nivel. No
	# baja de 0 ni de-nivela en el alpha.
	var exp_loss: int = (
		GameplayCatalog.exp_for_level(state.level)
		* GameplayCatalog.exp_loss_percent(state.level) / 100
	)
	exp_loss = mini(exp_loss, int(state.experience))
	state.experience -= exp_loss
	_record_event("player_died", {
		"character_id": state.character_id,
		"mob_entity_id": mob_entity_id,
		"exp_lost": exp_loss,
	})


func _step_toward(origin: Vector2i, destination: Vector2i, maximum_step: int) -> Vector2i:
	var offset := Vector2(destination - origin)
	var distance := offset.length()
	if distance <= float(maximum_step) or distance == 0.0:
		return destination
	var movement := offset / distance * float(maximum_step)
	return origin + Vector2i(roundi(movement.x), roundi(movement.y))


func _walkable_step_toward(
	map_id: int,
	origin: Vector2i,
	destination: Vector2i,
	maximum_step: int
) -> Vector2i:
	var candidate := _step_toward(origin, destination, maximum_step)
	if _segment_is_walkable(map_id, origin, candidate):
		return candidate
	# Deterministic axis fallbacks let a mob slide along a wall without cutting a
	# blocked diagonal corner. Remaining blocked means the authoritative choice
	# is to stay put for this tick.
	for fallback in [
		Vector2i(candidate.x, origin.y),
		Vector2i(origin.x, candidate.y),
	]:
		if fallback != origin and _segment_is_walkable(map_id, origin, fallback):
			return fallback
	return origin


# Paso de un mob que, además de respetar la colisión, NO entra en la zona segura
# (plaza): si el siguiente paso caería en una celda ATTR_BANPK, el mob se queda en el
# borde. Así los animales no invaden el pueblo (aunque persigan al jugador hasta ahí).
func _mob_step_toward(map_id: int, origin: Vector2i, destination: Vector2i, maximum_step: int) -> Vector2i:
	var candidate := _walkable_step_toward(map_id, origin, destination, maximum_step)
	if candidate != origin and bool(safe_zone_query.call(map_id, candidate)):
		return origin
	return candidate


func _segment_is_walkable(map_id: int, origin: Vector2i, destination: Vector2i) -> bool:
	if not CityMapRules.contains(map_id, origin) or not CityMapRules.contains(map_id, destination):
		return false
	var distance := Vector2(destination - origin).length()
	var samples := maxi(1, ceili(distance / float(COLLISION_LINE_SAMPLE_STEP_UNITS)))
	if samples > MAX_COLLISION_LINE_SAMPLES:
		return false
	for sample_index in range(samples + 1):
		var weight := float(sample_index) / float(samples)
		var point_float := Vector2(origin).lerp(Vector2(destination), weight)
		var point := Vector2i(roundi(point_float.x), roundi(point_float.y))
		if not position_validator.call(map_id, point):
			return false
	return true


func _within_range(a: Vector2i, b: Vector2i, maximum_distance: int) -> bool:
	return _distance_squared(a, b) <= maximum_distance * maximum_distance


func _distance_squared(a: Vector2i, b: Vector2i) -> int:
	var delta := a - b
	return delta.x * delta.x + delta.y * delta.y


func _entity_id_in_use(entity_id: int) -> bool:
	return mobs.has(entity_id) or npcs.has(entity_id) or drops.has(entity_id)


func _remember_consumed_drop(drop_id: int) -> void:
	if consumed_drop_ids.has(drop_id):
		return
	consumed_drop_ids[drop_id] = true
	_consumed_drop_order.append(drop_id)
	if _consumed_drop_order.size() > MAX_CONSUMED_DROP_TOMBSTONES:
		var expired_id: int = _consumed_drop_order.pop_front()
		consumed_drop_ids.erase(expired_id)


func _record_event(type_name: String, data: Dictionary) -> void:
	var event := data.duplicate(true)
	event["type"] = type_name
	event["tick"] = tick
	events.append(event)
	if events.size() > MAX_EVENT_LOG:
		events.pop_front()


func _success(data: Variant = null, sequence: int = 0) -> Dictionary:
	return {
		"ok": true,
		"code": "OK",
		"data": data,
		"sequence": sequence,
		"tick": tick,
	}


func _failure(code: String, sequence: int = 0) -> Dictionary:
	return {
		"ok": false,
		"code": code,
		"data": null,
		"sequence": sequence,
		"tick": tick,
	}
