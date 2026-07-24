extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

## Versioned, persistence-ready gameplay state. This is intentionally nested
## independently from PlayerState until the persistence adapter is integrated.

const SCHEMA_VERSION := 2
const INVENTORY_CAPACITY := 16
const MAX_INTEGER := 2_147_483_647
const PERSISTED_FIELDS := [
	"schema_version",
	"character_id",
	"class_id",
	"empire_id",
	"map_id",
	"position_x",
	"position_y",
	"level",
	"experience",
	"strength",
	"vitality",
	"dexterity",
	"intelligence",
	"stat_points",
	"max_hp",
	"hp",
	"max_sp",
	"sp",
	"gold",
	"is_dead",
	"respawn_at_tick",
	"last_gameplay_sequence",
	"next_attack_tick",
	"next_item_instance_id",
	"inventory",
	"equipment",
	"quest_flags",
]
const ITEM_FIELDS := ["instance_id", "vnum", "count"]
const EQUIPMENT_FIELDS := [
	GameplayCatalog.EQUIPMENT_WEAPON,
	GameplayCatalog.EQUIPMENT_BODY,
]
const QUEST_FLAG_FIELDS := [
	"main_quest_lv1.stage",
	"main_quest_lv1.wild_dogs",
	"main_quest_lv1.completed",
	"main_quest_lv2.stage",
	"main_quest_lv2.wolves",
	"main_quest_lv2.completed",
]

var character_id: int = 0
var class_id: String = GameplayCatalog.CLASS_WARRIOR
var empire_id: int = GameplayCatalog.EMPIRE_SHINSOO
var map_id: int = 1
var position: Vector2i = Vector2i.ZERO
var level: int = 1
var experience: int = 0
var strength: int = GameplayCatalog.WARRIOR_STRENGTH
var vitality: int = GameplayCatalog.WARRIOR_VITALITY
var dexterity: int = GameplayCatalog.WARRIOR_DEXTERITY
var intelligence: int = GameplayCatalog.WARRIOR_INTELLIGENCE
var stat_points: int = 0
var max_hp: int = GameplayCatalog.max_hp_for(
	GameplayCatalog.CLASS_WARRIOR, 1, GameplayCatalog.WARRIOR_VITALITY
)
var hp: int = max_hp
var max_sp: int = GameplayCatalog.max_sp_for(1, GameplayCatalog.WARRIOR_INTELLIGENCE)
var sp: int = max_sp
var gold: int = GameplayCatalog.ALPHA_PLACEHOLDER_STARTING_GOLD
var is_dead: bool = false
var respawn_at_tick: int = 0
var last_gameplay_sequence: int = 0
var next_attack_tick: int = 0
var next_item_instance_id: int = 1
var inventory: Array = []
var equipment: Dictionary = {
	GameplayCatalog.EQUIPMENT_WEAPON: null,
	GameplayCatalog.EQUIPMENT_BODY: null,
}
var quest_flags: Dictionary = {
	"main_quest_lv1.stage": 0,
	"main_quest_lv1.wild_dogs": 0,
	"main_quest_lv1.completed": false,
	"main_quest_lv2.stage": 0,
	"main_quest_lv2.wolves": 0,
	"main_quest_lv2.completed": false,
}


# Fábrica genérica para las 4 clases canónicas. Los puntos base salen de
# constants.cpp JobInitialPoints (GameplayCatalog.CLASS_BASE_STATS). El guerrero
# se construye con valores idénticos a la implementación previa (regresión
# byte-idéntica: mismos stats, HP/SP y secuencia de instance_id del inventario).
static func create_character(
	character_id_value: int,
	empire_id_value: int,
	class_id_value: String
):
	if character_id_value < 1 or empire_id_value not in GameplayCatalog.MAP_PAIR_BY_EMPIRE:
		return null
	if class_id_value not in GameplayCatalog.SUPPORTED_CLASSES:
		return null
	var base := GameplayCatalog.class_base_stats(class_id_value)
	if base.is_empty():
		return null
	var state = new()
	state.character_id = character_id_value
	state.class_id = class_id_value
	state.empire_id = empire_id_value
	state.map_id = GameplayCatalog.city1_for_empire(empire_id_value)
	state.position = CityMapRules.default_spawn(state.map_id)
	state.strength = int(base.strength)
	state.vitality = int(base.vitality)
	state.dexterity = int(base.dexterity)
	state.intelligence = int(base.intelligence)
	state.max_hp = GameplayCatalog.max_hp_for(class_id_value, 1, state.vitality)
	state.hp = state.max_hp
	state.max_sp = GameplayCatalog.max_sp_for(1, state.intelligence)
	state.sp = state.max_sp
	state.inventory.resize(INVENTORY_CAPACITY)
	state.inventory.fill(null)
	# El personaje nuevo empieza con la espada de grado inicial (vnum 10,
	# "chogeup"/초급), como el arranque del cliente original: "una pequeña espada".
	# En Alpha es el único arma inicial del catálogo; se concede a las 4 clases.
	# Arranca YA EQUIPADA (no en el inventario) para que el ataque muestre el combo
	# de espada desde el primer golpe en vez del puño — el jugador empieza armado.
	state.equipment[GameplayCatalog.EQUIPMENT_WEAPON] = {
		"instance_id": state.next_item_instance_id,
		"vnum": GameplayCatalog.ITEM_SWORD_PLUS_0,
		"count": 1,
	}
	state.next_item_instance_id += 1
	return state


# Compatibilidad: crea un guerrero. Delegado en create_character para no duplicar
# la lógica; el resultado es idéntico al de la implementación previa.
static func create_warrior(character_id_value: int, empire_id_value: int):
	return create_character(character_id_value, empire_id_value, GameplayCatalog.CLASS_WARRIOR)


# Migra registros persistidos de esquemas antiguos al esquema actual.
# Los personajes v1 (sin EXP/DX/IQ/puntos/SP) se actualizan rellenando los
# campos nuevos con los valores base del Warrior; el resto se conserva intacto.
# Fail-closed: si el registro no es un v1 reconocible, se devuelve sin tocar y
# la validación posterior decidirá si es válido.
static func _migrate_persisted(data: Variant) -> Variant:
	if typeof(data) != TYPE_DICTIONARY:
		return data
	var migrated: Dictionary = data
	# v1 -> v2: rellena EXP/DX/IQ/puntos/SP en saves previos a la progresión.
	if int(migrated.get("schema_version", 0)) == 1 and not (
		migrated.has("experience") or migrated.has("dexterity")
	):
		migrated = migrated.duplicate(true)
		var level := 1
		if _integer_in_range(migrated.get("level", 1), 1, 120):
			level = int(migrated.get("level", 1))
		migrated["experience"] = 0
		migrated["dexterity"] = GameplayCatalog.WARRIOR_DEXTERITY
		migrated["intelligence"] = GameplayCatalog.WARRIOR_INTELLIGENCE
		migrated["stat_points"] = 0
		var migrated_max_sp := GameplayCatalog.max_sp_for(
			level, GameplayCatalog.WARRIOR_INTELLIGENCE
		)
		migrated["max_sp"] = migrated_max_sp
		migrated["sp"] = migrated_max_sp
		migrated["schema_version"] = SCHEMA_VERSION
	# Backfill de la misión encadenada main_quest_lv2: los saves que sólo traen los
	# flags de la lv1 reciben los campos lv2 nuevos con defaults (0/0/false), igual
	# que se hizo con los campos de progresión. Independiente del schema_version
	# porque la lv2 se añadió de forma aditiva sobre el mismo esquema.
	migrated = _backfill_quest_lv2(migrated)
	return migrated


# Rellena los flags de main_quest_lv2 en un save que sólo tiene la lv1. Fail-closed:
# sólo actúa si quest_flags es un Dictionary con la lv1 y sin la lv2; cualquier otra
# forma se deja intacta para que la validación posterior la rechace.
static func _backfill_quest_lv2(data: Dictionary) -> Dictionary:
	var flags: Variant = data.get("quest_flags", null)
	if typeof(flags) != TYPE_DICTIONARY:
		return data
	if not flags.has("main_quest_lv1.stage") or flags.has("main_quest_lv2.stage"):
		return data
	var migrated: Dictionary = data.duplicate(true)
	migrated["quest_flags"]["main_quest_lv2.stage"] = 0
	migrated["quest_flags"]["main_quest_lv2.wolves"] = 0
	migrated["quest_flags"]["main_quest_lv2.completed"] = false
	return migrated


static func from_persisted_dict(data: Variant) -> Dictionary:
	data = _migrate_persisted(data)
	if typeof(data) != TYPE_DICTIONARY or not _has_exact_fields(data, PERSISTED_FIELDS):
		return _failure("INVALID_GAMEPLAY_RECORD")
	if not _integer_in_range(data.schema_version, SCHEMA_VERSION, SCHEMA_VERSION):
		return _failure("UNSUPPORTED_GAMEPLAY_SCHEMA")
	if not _integer_in_range(data.character_id, 1, MAX_INTEGER):
		return _failure("INVALID_CHARACTER_ID")
	if typeof(data.class_id) != TYPE_STRING or data.class_id not in GameplayCatalog.SUPPORTED_CLASSES:
		return _failure("UNSUPPORTED_CLASS")
	if not _integer_in_range(data.empire_id, 1, 3):
		return _failure("INVALID_EMPIRE")
	if not _integer_in_range(data.map_id, 1, MAX_INTEGER):
		return _failure("INVALID_MAP")
	var normalized_empire := int(data.empire_id)
	var normalized_map := int(data.map_id)
	if not GameplayCatalog.MAP_PAIR_BY_EMPIRE.has(normalized_empire):
		return _failure("INVALID_EMPIRE")
	if normalized_map not in GameplayCatalog.MAP_PAIR_BY_EMPIRE[normalized_empire]:
		return _failure("MAP_OUTSIDE_EMPIRE")
	if not _integer_in_range(data.position_x, -MAX_INTEGER, MAX_INTEGER):
		return _failure("INVALID_POSITION")
	if not _integer_in_range(data.position_y, -MAX_INTEGER, MAX_INTEGER):
		return _failure("INVALID_POSITION")
	var normalized_position := Vector2i(int(data.position_x), int(data.position_y))
	if not CityMapRules.contains(normalized_map, normalized_position):
		return _failure("POSITION_OUTSIDE_MAP")
	if not _integer_in_range(data.level, 1, 120):
		return _failure("INVALID_LEVEL")
	if not _integer_in_range(data.experience, 0, MAX_INTEGER):
		return _failure("INVALID_EXPERIENCE")
	if not _integer_in_range(data.strength, 1, 999):
		return _failure("INVALID_STATS")
	if not _integer_in_range(data.vitality, 1, 999):
		return _failure("INVALID_STATS")
	if not _integer_in_range(data.dexterity, 1, 999):
		return _failure("INVALID_STATS")
	if not _integer_in_range(data.intelligence, 1, 999):
		return _failure("INVALID_STATS")
	if not _integer_in_range(data.stat_points, 0, MAX_INTEGER):
		return _failure("INVALID_STAT_POINTS")
	if not _integer_in_range(data.max_hp, 1, 10_000_000):
		return _failure("INVALID_HP")
	var normalized_max_hp := int(data.max_hp)
	if not _integer_in_range(data.hp, 0, normalized_max_hp):
		return _failure("INVALID_HP")
	if not _integer_in_range(data.max_sp, 0, 10_000_000):
		return _failure("INVALID_SP")
	var normalized_max_sp := int(data.max_sp)
	if not _integer_in_range(data.sp, 0, normalized_max_sp):
		return _failure("INVALID_SP")
	if not _integer_in_range(data.gold, 0, MAX_INTEGER):
		return _failure("INVALID_GOLD")
	if typeof(data.is_dead) != TYPE_BOOL:
		return _failure("INVALID_DEATH_STATE")
	var normalized_hp := int(data.hp)
	var normalized_is_dead: bool = data.is_dead
	if normalized_is_dead != (normalized_hp == 0):
		return _failure("INVALID_DEATH_STATE")
	if not _integer_in_range(data.respawn_at_tick, 0, MAX_INTEGER):
		return _failure("INVALID_RESPAWN_TICK")
	var normalized_respawn_tick := int(data.respawn_at_tick)
	if normalized_is_dead != (normalized_respawn_tick > 0):
		return _failure("INVALID_RESPAWN_TICK")
	if not _integer_in_range(data.last_gameplay_sequence, 0, MAX_INTEGER):
		return _failure("INVALID_GAMEPLAY_SEQUENCE")
	if not _integer_in_range(data.next_attack_tick, 0, MAX_INTEGER):
		return _failure("INVALID_ATTACK_TICK")
	if not _integer_in_range(data.next_item_instance_id, 1, MAX_INTEGER):
		return _failure("INVALID_ITEM_SEQUENCE")

	var inventory_result := _validate_inventory(data.inventory)
	if not inventory_result.ok:
		return inventory_result
	var equipment_result := _validate_equipment(data.equipment)
	if not equipment_result.ok:
		return equipment_result
	var flags_result := _validate_quest_flags(data.quest_flags)
	if not flags_result.ok:
		return flags_result

	var seen_instances := {}
	var greatest_instance := 0
	for entry in inventory_result.value:
		if entry == null:
			continue
		if seen_instances.has(entry.instance_id):
			return _failure("DUPLICATE_ITEM_INSTANCE")
		seen_instances[entry.instance_id] = true
		greatest_instance = maxi(greatest_instance, int(entry.instance_id))
	for slot_name in EQUIPMENT_FIELDS:
		var entry: Variant = equipment_result.value[slot_name]
		if entry == null:
			continue
		if seen_instances.has(entry.instance_id):
			return _failure("DUPLICATE_ITEM_INSTANCE")
		seen_instances[entry.instance_id] = true
		greatest_instance = maxi(greatest_instance, int(entry.instance_id))
	if int(data.next_item_instance_id) <= greatest_instance:
		return _failure("INVALID_ITEM_SEQUENCE")

	var state = new()
	state.character_id = int(data.character_id)
	state.class_id = data.class_id
	state.empire_id = normalized_empire
	state.map_id = normalized_map
	state.position = normalized_position
	state.level = int(data.level)
	state.experience = int(data.experience)
	state.strength = int(data.strength)
	state.vitality = int(data.vitality)
	state.dexterity = int(data.dexterity)
	state.intelligence = int(data.intelligence)
	state.stat_points = int(data.stat_points)
	state.max_hp = normalized_max_hp
	state.hp = normalized_hp
	state.max_sp = normalized_max_sp
	state.sp = int(data.sp)
	state.gold = int(data.gold)
	state.is_dead = normalized_is_dead
	state.respawn_at_tick = normalized_respawn_tick
	state.last_gameplay_sequence = int(data.last_gameplay_sequence)
	state.next_attack_tick = int(data.next_attack_tick)
	state.next_item_instance_id = int(data.next_item_instance_id)
	state.inventory = inventory_result.value
	state.equipment = equipment_result.value
	state.quest_flags = flags_result.value
	return _success(state)


func to_persisted_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"character_id": character_id,
		"class_id": class_id,
		"empire_id": empire_id,
		"map_id": map_id,
		"position_x": position.x,
		"position_y": position.y,
		"level": level,
		"experience": experience,
		"strength": strength,
		"vitality": vitality,
		"dexterity": dexterity,
		"intelligence": intelligence,
		"stat_points": stat_points,
		"max_hp": max_hp,
		"hp": hp,
		"max_sp": max_sp,
		"sp": sp,
		"gold": gold,
		"is_dead": is_dead,
		"respawn_at_tick": respawn_at_tick,
		"last_gameplay_sequence": last_gameplay_sequence,
		"next_attack_tick": next_attack_tick,
		"next_item_instance_id": next_item_instance_id,
		"inventory": inventory.duplicate(true),
		"equipment": equipment.duplicate(true),
		"quest_flags": quest_flags.duplicate(true),
	}


func to_client_dict() -> Dictionary:
	## Explicit JSON-safe private projection. Runtime-only RefCounted/Vector2i
	## values never cross the transport boundary.
	return {
		"character_id": character_id,
		"class_id": class_id,
		"empire_id": empire_id,
		"map_id": map_id,
		"position_x": position.x,
		"position_y": position.y,
		"level": level,
		"experience": experience,
		"experience_for_next_level": GameplayCatalog.exp_for_level(level),
		"strength": strength,
		"vitality": vitality,
		"dexterity": dexterity,
		"intelligence": intelligence,
		"stat_points": stat_points,
		"max_hp": max_hp,
		"hp": hp,
		"max_sp": max_sp,
		"sp": sp,
		"gold": gold,
		"is_dead": is_dead,
		"respawn_at_tick": respawn_at_tick,
		"last_gameplay_sequence": last_gameplay_sequence,
		"next_gameplay_sequence": (
			last_gameplay_sequence + 1 if last_gameplay_sequence < MAX_INTEGER else 0
		),
		"next_attack_tick": next_attack_tick,
		"inventory": inventory.duplicate(true),
		"equipment": equipment.duplicate(true),
		"quest_flags": quest_flags.duplicate(true),
	}


func normalize_in_place() -> Dictionary:
	var result := from_persisted_dict(to_persisted_dict())
	if not result.ok:
		return result
	var normalized = result.value
	character_id = normalized.character_id
	class_id = normalized.class_id
	empire_id = normalized.empire_id
	map_id = normalized.map_id
	position = normalized.position
	level = normalized.level
	strength = normalized.strength
	vitality = normalized.vitality
	max_hp = normalized.max_hp
	hp = normalized.hp
	gold = normalized.gold
	is_dead = normalized.is_dead
	respawn_at_tick = normalized.respawn_at_tick
	last_gameplay_sequence = normalized.last_gameplay_sequence
	next_attack_tick = normalized.next_attack_tick
	next_item_instance_id = normalized.next_item_instance_id
	inventory = normalized.inventory
	equipment = normalized.equipment
	quest_flags = normalized.quest_flags
	experience = normalized.experience
	dexterity = normalized.dexterity
	intelligence = normalized.intelligence
	stat_points = normalized.stat_points
	max_sp = normalized.max_sp
	sp = normalized.sp
	return _success(self)


func grant_experience(amount: int) -> Dictionary:
	# Concede EXP y aplica todas las subidas de nivel que correspondan. Cada
	# nivel da STAT_POINTS_PER_LEVEL puntos repartibles (hasta el cap) y sube
	# HP/SP máximos; la barra sobrante se conserva. Fuente: char.cpp PointChange.
	if amount <= 0 or is_dead:
		return {"levels_gained": 0, "stat_points_gained": 0}
	var levels_gained := 0
	var stat_points_gained := 0
	experience += amount
	while level < GameplayCatalog.MAX_PLAYER_LEVEL:
		var needed := GameplayCatalog.exp_for_level(level)
		if needed <= 0 or experience < needed:
			break
		experience -= needed
		level += 1
		levels_gained += 1
		if level < GameplayCatalog.STAT_POINT_LEVEL_CAP:
			stat_points += GameplayCatalog.STAT_POINTS_PER_LEVEL
			stat_points_gained += GameplayCatalog.STAT_POINTS_PER_LEVEL
	if level >= GameplayCatalog.MAX_PLAYER_LEVEL:
		# En el nivel máximo la barra deja de acumular.
		experience = 0
	if levels_gained > 0:
		_recompute_derived_max()
		# El original rellena HP/SP al subir de nivel.
		hp = max_hp
		sp = max_sp
	return {"levels_gained": levels_gained, "stat_points_gained": stat_points_gained}


func distribute_stat(stat_name: String) -> Dictionary:
	# Gasta un punto repartible en un stat primario, respetando el tope MAX_STAT.
	if stat_points <= 0:
		return _failure("NO_STAT_POINTS")
	match stat_name:
		"strength":
			if strength >= GameplayCatalog.MAX_STAT:
				return _failure("STAT_AT_CAP")
			strength += 1
		"vitality":
			if vitality >= GameplayCatalog.MAX_STAT:
				return _failure("STAT_AT_CAP")
			vitality += 1
		"dexterity":
			if dexterity >= GameplayCatalog.MAX_STAT:
				return _failure("STAT_AT_CAP")
			dexterity += 1
		"intelligence":
			if intelligence >= GameplayCatalog.MAX_STAT:
				return _failure("STAT_AT_CAP")
			intelligence += 1
		_:
			return _failure("INVALID_STAT")
	stat_points -= 1
	_recompute_derived_max()
	return _success({"stat": stat_name})


func _recompute_derived_max() -> void:
	# Recalcula HP/SP máximos desde vitalidad/inteligencia y nivel, conservando
	# la fracción de HP/SP actual bajo el nuevo máximo.
	var new_max_hp := GameplayCatalog.max_hp_for(class_id, level, vitality, character_id)
	var new_max_sp := GameplayCatalog.max_sp_for(level, intelligence, character_id, class_id)
	max_hp = new_max_hp
	max_sp = new_max_sp
	hp = mini(hp, max_hp)
	sp = mini(sp, max_sp)


func can_add_item(vnum: int, count: int) -> bool:
	return item_add_preflight(vnum, count).ok


func item_add_preflight(vnum: int, count: int) -> Dictionary:
	if not GameplayCatalog.is_supported_item(vnum) or count < 1:
		return {"ok": false, "code": "INVALID_ITEM", "new_instances": 0}
	var definition := GameplayCatalog.item(vnum)
	var remaining := count
	if definition.stackable:
		for entry in inventory:
			if entry != null and entry.vnum == vnum:
				remaining -= int(definition.max_stack) - int(entry.count)
				if remaining <= 0:
					return {"ok": true, "code": "OK", "new_instances": 0}
	var free_slots := 0
	for entry in inventory:
		if entry == null:
			free_slots += 1
	var per_slot := int(definition.max_stack) if definition.stackable else 1
	if free_slots * per_slot < remaining:
		return {"ok": false, "code": "INVENTORY_FULL", "new_instances": 0}
	var required_instances: int = ceili(float(remaining) / float(per_slot))
	# `next_item_instance_id` itself is persisted and must remain in range after
	# allocating the final ID, so MAX_INTEGER cannot be consumed as an item ID.
	if required_instances > MAX_INTEGER - next_item_instance_id:
		return {
			"ok": false,
			"code": "ITEM_INSTANCE_ID_EXHAUSTED",
			"new_instances": required_instances,
		}
	return {"ok": true, "code": "OK", "new_instances": required_instances}


func add_item(vnum: int, count: int) -> Dictionary:
	var preflight := item_add_preflight(vnum, count)
	if not preflight.ok:
		return {"ok": false, "code": preflight.code, "slot": -1}
	var definition := GameplayCatalog.item(vnum)
	var remaining := count
	var first_slot := -1
	if definition.stackable:
		for slot_index in range(inventory.size()):
			var entry: Variant = inventory[slot_index]
			if entry == null or entry.vnum != vnum or entry.count >= definition.max_stack:
				continue
			var added := mini(remaining, int(definition.max_stack) - int(entry.count))
			entry.count += added
			remaining -= added
			first_slot = slot_index if first_slot < 0 else first_slot
			if remaining == 0:
				return {"ok": true, "code": "OK", "slot": first_slot}
	while remaining > 0:
		var empty_slot := first_empty_slot()
		var stack_count := mini(remaining, int(definition.max_stack))
		inventory[empty_slot] = {
			"instance_id": next_item_instance_id,
			"vnum": vnum,
			"count": stack_count,
		}
		next_item_instance_id += 1
		first_slot = empty_slot if first_slot < 0 else first_slot
		remaining -= stack_count
	return {"ok": true, "code": "OK", "slot": first_slot}


func credit_gold(amount: int) -> Dictionary:
	if amount < 0:
		return {"ok": false, "code": "INVALID_GOLD_AMOUNT", "credited": 0}
	var credited := mini(amount, MAX_INTEGER - gold)
	gold += credited
	return {
		"ok": true,
		"code": "OK" if credited == amount else "GOLD_CAPPED",
		"credited": credited,
	}


func first_empty_slot() -> int:
	for slot_index in range(inventory.size()):
		if inventory[slot_index] == null:
			return slot_index
	return -1


func item_at(slot_index: int) -> Variant:
	if slot_index < 0 or slot_index >= inventory.size():
		return null
	return inventory[slot_index]


func consume_one(slot_index: int) -> bool:
	var entry: Variant = item_at(slot_index)
	if entry == null:
		return false
	entry.count -= 1
	if entry.count <= 0:
		inventory[slot_index] = null
	return true


func move_inventory_item_to_equipment(slot_index: int, equipment_slot: String) -> Dictionary:
	var entry: Variant = item_at(slot_index)
	if entry == null:
		return {"ok": false, "code": "EMPTY_INVENTORY_SLOT"}
	if equipment_slot not in EQUIPMENT_FIELDS:
		return {"ok": false, "code": "INVALID_EQUIPMENT_SLOT"}
	if equipment[equipment_slot] != null:
		return {"ok": false, "code": "EQUIPMENT_SLOT_OCCUPIED"}
	var definition := GameplayCatalog.item(int(entry.vnum))
	if definition.get("kind", "") != "equipment" or definition.get("equipment_slot", "") != equipment_slot:
		return {"ok": false, "code": "ITEM_IN_WRONG_EQUIPMENT_SLOT"}
	if entry.count != 1:
		return {"ok": false, "code": "INVALID_EQUIPMENT_COUNT"}
	equipment[equipment_slot] = entry
	inventory[slot_index] = null
	return {"ok": true, "code": "OK"}


func move_equipment_to_inventory(equipment_slot: String) -> Dictionary:
	if equipment_slot not in EQUIPMENT_FIELDS:
		return {"ok": false, "code": "INVALID_EQUIPMENT_SLOT"}
	var entry: Variant = equipment[equipment_slot]
	if entry == null:
		return {"ok": false, "code": "EMPTY_EQUIPMENT_SLOT"}
	var empty_slot := first_empty_slot()
	if empty_slot < 0:
		return {"ok": false, "code": "INVENTORY_FULL"}
	inventory[empty_slot] = entry
	equipment[equipment_slot] = null
	return {"ok": true, "code": "OK", "slot": empty_slot}


func count_item(vnum: int) -> int:
	var total := 0
	for entry in inventory:
		if entry != null and entry.vnum == vnum:
			total += int(entry.count)
	return total


static func _validate_inventory(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() != INVENTORY_CAPACITY:
		return _failure("INVALID_INVENTORY")
	var normalized: Array = []
	for entry in value:
		if entry == null:
			normalized.append(null)
			continue
		var item_result := _validate_item_entry(entry)
		if not item_result.ok:
			return item_result
		normalized.append(item_result.value)
	return _success(normalized)


static func _validate_equipment(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, EQUIPMENT_FIELDS):
		return _failure("INVALID_EQUIPMENT")
	var normalized := {}
	for slot_name in EQUIPMENT_FIELDS:
		var entry: Variant = value[slot_name]
		if entry == null:
			normalized[slot_name] = null
			continue
		var item_result := _validate_item_entry(entry)
		if not item_result.ok:
			return item_result
		var definition := GameplayCatalog.item(item_result.value.vnum)
		if definition.equipment_slot != slot_name or item_result.value.count != 1:
			return _failure("ITEM_IN_WRONG_EQUIPMENT_SLOT")
		normalized[slot_name] = item_result.value
	return _success(normalized)


static func _validate_item_entry(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, ITEM_FIELDS):
		return _failure("INVALID_ITEM_ENTRY")
	if not _integer_in_range(value.instance_id, 1, MAX_INTEGER):
		return _failure("INVALID_ITEM_INSTANCE")
	if not _integer_in_range(value.vnum, 1, MAX_INTEGER):
		return _failure("INVALID_ITEM_VNUM")
	var vnum := int(value.vnum)
	if not GameplayCatalog.is_supported_item(vnum):
		return _failure("UNSUPPORTED_ITEM_VNUM")
	var definition := GameplayCatalog.item(vnum)
	if not _integer_in_range(value.count, 1, int(definition.max_stack)):
		return _failure("INVALID_ITEM_COUNT")
	return _success({
		"instance_id": int(value.instance_id),
		"vnum": vnum,
		"count": int(value.count),
	})


static func _validate_quest_flags(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, QUEST_FLAG_FIELDS):
		return _failure("INVALID_QUEST_FLAGS")
	var lv1 := _validate_single_quest(
		value["main_quest_lv1.stage"],
		value["main_quest_lv1.wild_dogs"],
		value["main_quest_lv1.completed"],
		GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS
	)
	if not lv1.ok:
		return lv1
	var lv2 := _validate_single_quest(
		value["main_quest_lv2.stage"],
		value["main_quest_lv2.wolves"],
		value["main_quest_lv2.completed"],
		GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES
	)
	if not lv2.ok:
		return lv2
	return _success({
		"main_quest_lv1.stage": lv1.value.stage,
		"main_quest_lv1.wild_dogs": lv1.value.kills,
		"main_quest_lv1.completed": lv1.value.completed,
		"main_quest_lv2.stage": lv2.value.stage,
		"main_quest_lv2.wolves": lv2.value.kills,
		"main_quest_lv2.completed": lv2.value.completed,
	})


# Valida la coherencia de UNA misión encadenada (stage/kills/completed). Generaliza
# la semántica exacta de la lv1 a un número arbitrario de kills requeridos:
# - stage 0 (no iniciada): kills == 0, completed == false;
# - stage 1 (activa): kills en [0, required-1], completed == false;
# - stage 2 (completada): kills == required, completed == true.
# Para la lv1 (required == 1) el rango activo [0, 0] reproduce byte a byte el
# contrato previo (el contador saltaba de 0 a required al completar).
static func _validate_single_quest(
	stage_value: Variant,
	kills_value: Variant,
	completed_value: Variant,
	required: int
) -> Dictionary:
	if not _integer_in_range(stage_value, 0, 2):
		return _failure("INVALID_QUEST_FLAGS")
	if not _integer_in_range(kills_value, 0, required):
		return _failure("INVALID_QUEST_FLAGS")
	if typeof(completed_value) != TYPE_BOOL:
		return _failure("INVALID_QUEST_FLAGS")
	var stage := int(stage_value)
	var kills := int(kills_value)
	var completed: bool = completed_value
	if completed != (stage == 2):
		return _failure("INCONSISTENT_QUEST_FLAGS")
	if stage == 2:
		if kills != required:
			return _failure("INCONSISTENT_QUEST_FLAGS")
	elif stage == 1:
		if kills >= required:
			return _failure("INCONSISTENT_QUEST_FLAGS")
	elif kills != 0:
		return _failure("INCONSISTENT_QUEST_FLAGS")
	return _success({"stage": stage, "kills": kills, "completed": completed})


static func _integer_in_range(value: Variant, minimum: int, maximum: int) -> bool:
	if typeof(value) == TYPE_INT:
		return value >= minimum and value <= maximum
	if typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value):
		return value >= minimum and value <= maximum
	return false


static func _has_exact_fields(value: Dictionary, fields: Array) -> bool:
	if value.size() != fields.size():
		return false
	for field in fields:
		if not value.has(field):
			return false
	return true


static func _success(value: Variant) -> Dictionary:
	return {"ok": true, "code": "OK", "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
