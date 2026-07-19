class_name OnlineGameplaySnapshotContract
extends RefCounted

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")
const GameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")

const VERSION := 1
const MAX_INTEGER := 2_147_483_647
const MAX_VISIBLE_ENTITIES_PER_KIND := GameplayProtocolV1.MAX_VIEW_MOBS
const SNAPSHOT_FIELDS := [
	"protocol_version", "type", "sequence", "tick", "map_id", "character_id",
	"local_state", "mobs", "npcs", "drops",
]
const LOCAL_STATE_FIELDS := [
	"character_id", "class_id", "empire_id", "map_id", "position_x",
	"position_y", "level", "experience", "experience_for_next_level",
	"strength", "vitality", "dexterity", "intelligence", "stat_points",
	"max_hp", "hp", "max_sp", "sp",
	"gold", "is_dead", "respawn_at_tick", "last_gameplay_sequence",
	"next_gameplay_sequence", "next_attack_tick", "inventory", "equipment",
	"quest_flags",
]
const ITEM_FIELDS := ["instance_id", "vnum", "count"]
const MOB_FIELDS := [
	"entity_id", "vnum", "position_x", "position_y", "hp", "max_hp", "alive",
]
const NPC_FIELDS := ["entity_id", "vnum", "position_x", "position_y", "role"]
const DROP_FIELDS := [
	"entity_id", "kind", "vnum", "count", "amount",
	"position_x", "position_y", "pickup_allowed",
]
const QUEST_FIELDS := [
	"main_quest_lv1.stage",
	"main_quest_lv1.wild_dogs",
	"main_quest_lv1.completed",
	"main_quest_lv2.stage",
	"main_quest_lv2.wolves",
	"main_quest_lv2.completed",
]
# Definición por-misión: (stage, kills, completed, kills requeridos). El helper
# valida cada misión con la misma semántica generalizada de la lv1.
const QUEST_DEFS := [
	{
		"stage": "main_quest_lv1.stage",
		"kills": "main_quest_lv1.wild_dogs",
		"completed": "main_quest_lv1.completed",
		"required": GameplayCatalog.ALPHA_PLACEHOLDER_INTRO_REQUIRED_WILD_DOGS,
	},
	{
		"stage": "main_quest_lv2.stage",
		"kills": "main_quest_lv2.wolves",
		"completed": "main_quest_lv2.completed",
		"required": GameplayCatalog.ALPHA_PLACEHOLDER_QUEST2_REQUIRED_WOLVES,
	},
]


static func normalize_snapshot(packet: Variant) -> Dictionary:
	var wire_result := GameplayProtocolV1.validate_gameplay_snapshot(packet)
	if not wire_result.ok:
		return _failure("INVALID_GAMEPLAY_SNAPSHOT_WIRE")
	packet = wire_result.value
	if typeof(packet) != TYPE_DICTIONARY or not _has_exact_fields(packet, SNAPSHOT_FIELDS):
		return _failure("INVALID_GAMEPLAY_SNAPSHOT_FIELDS")
	if not _integer_in_range(packet.protocol_version, VERSION, VERSION):
		return _failure("UNSUPPORTED_GAMEPLAY_SNAPSHOT_VERSION")
	if typeof(packet.type) != TYPE_STRING or packet.type != "gameplay_snapshot":
		return _failure("INVALID_GAMEPLAY_SNAPSHOT_TYPE")
	if (
		not _integer_in_range(packet.sequence, 1, MAX_INTEGER)
		or not _integer_in_range(packet.tick, 0, MAX_INTEGER)
	):
		return _failure("INVALID_GAMEPLAY_SNAPSHOT_TICK")
	if (
		not _integer_in_range(packet.map_id, 1, MAX_INTEGER)
		or not _integer_in_range(packet.character_id, 1, MAX_INTEGER)
	):
		return _failure("INVALID_GAMEPLAY_SNAPSHOT_MAP")
	var map_id := int(packet.map_id)
	if not CityMapRules.is_supported(map_id):
		return _failure("INVALID_GAMEPLAY_SNAPSHOT_MAP")
	var local_result := normalize_local_state(packet.local_state, map_id)
	if not local_result.ok:
		return local_result
	if int(local_result.value.character_id) != int(packet.character_id):
		return _failure("GAMEPLAY_SNAPSHOT_CHARACTER_MISMATCH")
	var used_entity_ids: Dictionary = {}
	var mobs_result := _normalize_entities(packet.mobs, map_id, "mob", used_entity_ids)
	if not mobs_result.ok:
		return mobs_result
	var npcs_result := _normalize_entities(packet.npcs, map_id, "npc", used_entity_ids)
	if not npcs_result.ok:
		return npcs_result
	var drops_result := _normalize_entities(packet.drops, map_id, "drop", used_entity_ids)
	if not drops_result.ok:
		return drops_result
	return _success({
		"protocol_version": VERSION,
		"type": "gameplay_snapshot",
		"sequence": int(packet.sequence),
		"tick": int(packet.tick),
		"map_id": map_id,
		"character_id": int(packet.character_id),
		"local_state": local_result.value,
		"mobs": mobs_result.value,
		"npcs": npcs_result.value,
		"drops": drops_result.value,
	})


static func normalize_local_state(value: Variant, expected_map_id: int = 0) -> Dictionary:
	var wire_result := GameplayProtocolV1.validate_local_state(value)
	if not wire_result.ok:
		return _failure("INVALID_LOCAL_GAMEPLAY_STATE_WIRE")
	value = wire_result.value
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, LOCAL_STATE_FIELDS):
		return _failure("INVALID_LOCAL_GAMEPLAY_STATE_FIELDS")
	for positive_field: String in [
		"character_id", "map_id", "level", "strength", "vitality",
		"dexterity", "intelligence", "max_hp",
	]:
		if not _integer_in_range(value[positive_field], 1, MAX_INTEGER):
			return _failure("INVALID_LOCAL_GAMEPLAY_STATE")
	for non_negative_field: String in [
		"hp", "experience", "experience_for_next_level", "stat_points",
		"max_sp", "sp", "gold", "respawn_at_tick", "last_gameplay_sequence",
		"next_gameplay_sequence", "next_attack_tick",
	]:
		if not _integer_in_range(value[non_negative_field], 0, MAX_INTEGER):
			return _failure("INVALID_LOCAL_GAMEPLAY_STATE")
	for position_field: String in ["position_x", "position_y"]:
		if not _integer_in_range(value[position_field], -MAX_INTEGER, MAX_INTEGER):
			return _failure("INVALID_LOCAL_GAMEPLAY_POSITION")
	if typeof(value.class_id) != TYPE_STRING or value.class_id not in GameplayCatalog.SUPPORTED_CLASSES:
		return _failure("UNSUPPORTED_LOCAL_GAMEPLAY_CLASS")
	if not _integer_in_range(value.empire_id, 1, 3):
		return _failure("INVALID_LOCAL_GAMEPLAY_EMPIRE")
	var empire_id := int(value.empire_id)
	var map_id := int(value.map_id)
	if (
		not GameplayCatalog.MAP_PAIR_BY_EMPIRE.has(empire_id)
		or map_id not in GameplayCatalog.MAP_PAIR_BY_EMPIRE[empire_id]
		or (expected_map_id != 0 and map_id != expected_map_id)
	):
		return _failure("LOCAL_GAMEPLAY_MAP_MISMATCH")
	var position := Vector2i(int(value.position_x), int(value.position_y))
	if not CityMapRules.contains(map_id, position):
		return _failure("LOCAL_GAMEPLAY_POSITION_OUTSIDE_MAP")
	var hp := int(value.hp)
	var max_hp := int(value.max_hp)
	if hp > max_hp or typeof(value.is_dead) != TYPE_BOOL or bool(value.is_dead) != (hp == 0):
		return _failure("INVALID_LOCAL_GAMEPLAY_HP")
	if int(value.sp) > int(value.max_sp):
		return _failure("INVALID_LOCAL_GAMEPLAY_SP")
	var respawn_tick := int(value.respawn_at_tick)
	if bool(value.is_dead) != (respawn_tick > 0):
		return _failure("INVALID_LOCAL_GAMEPLAY_RESPAWN")
	var last_sequence := int(value.last_gameplay_sequence)
	var expected_next := last_sequence + 1 if last_sequence < MAX_INTEGER else 0
	if int(value.next_gameplay_sequence) != expected_next:
		return _failure("INVALID_LOCAL_GAMEPLAY_SEQUENCE")

	var inventory_result := _normalize_inventory(value.inventory)
	if not inventory_result.ok:
		return inventory_result
	var equipment_result := _normalize_equipment(value.equipment)
	if not equipment_result.ok:
		return equipment_result
	var instance_ids: Dictionary = {}
	for item: Variant in inventory_result.value:
		if item != null:
			if instance_ids.has(int(item.instance_id)):
				return _failure("DUPLICATE_ITEM_INSTANCE")
			instance_ids[int(item.instance_id)] = true
	for slot_name: String in GameplayCatalog.EQUIPMENT_SLOTS:
		var equipped: Variant = equipment_result.value[slot_name]
		if equipped != null:
			if instance_ids.has(int(equipped.instance_id)):
				return _failure("DUPLICATE_ITEM_INSTANCE")
			instance_ids[int(equipped.instance_id)] = true
	var quest_result := _normalize_quest_flags(value.quest_flags)
	if not quest_result.ok:
		return quest_result

	return _success({
		"character_id": int(value.character_id),
		"class_id": value.class_id,
		"empire_id": empire_id,
		"map_id": map_id,
		"position_x": position.x,
		"position_y": position.y,
		"level": int(value.level),
		"experience": int(value.experience),
		"experience_for_next_level": int(value.experience_for_next_level),
		"strength": int(value.strength),
		"vitality": int(value.vitality),
		"dexterity": int(value.dexterity),
		"intelligence": int(value.intelligence),
		"stat_points": int(value.stat_points),
		"max_hp": max_hp,
		"hp": hp,
		"max_sp": int(value.max_sp),
		"sp": int(value.sp),
		"gold": int(value.gold),
		"is_dead": bool(value.is_dead),
		"respawn_at_tick": respawn_tick,
		"last_gameplay_sequence": last_sequence,
		"next_gameplay_sequence": int(value.next_gameplay_sequence),
		"next_attack_tick": int(value.next_attack_tick),
		"inventory": inventory_result.value,
		"equipment": equipment_result.value,
		"quest_flags": quest_result.value,
	})


static func _normalize_inventory(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() != 16:
		return _failure("INVALID_GAMEPLAY_INVENTORY")
	var normalized: Array = []
	normalized.resize(16)
	for slot in range(16):
		if value[slot] == null:
			normalized[slot] = null
			continue
		var item_result := _normalize_item(value[slot])
		if not item_result.ok:
			return item_result
		var item: Dictionary = item_result.value
		item["slot"] = slot
		normalized[slot] = item
	return _success(normalized)


static func _normalize_equipment(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(
		value, GameplayCatalog.EQUIPMENT_SLOTS
	):
		return _failure("INVALID_GAMEPLAY_EQUIPMENT")
	var normalized := {}
	for slot_name: String in GameplayCatalog.EQUIPMENT_SLOTS:
		if value[slot_name] == null:
			normalized[slot_name] = null
			continue
		var item_result := _normalize_item(value[slot_name], slot_name)
		if not item_result.ok:
			return item_result
		normalized[slot_name] = item_result.value
	return _success(normalized)


static func _normalize_item(value: Variant, required_equipment_slot := "") -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, ITEM_FIELDS):
		return _failure("INVALID_GAMEPLAY_ITEM")
	if (
		not _integer_in_range(value.instance_id, 1, MAX_INTEGER)
		or not _integer_in_range(value.vnum, 1, MAX_INTEGER)
		or not _integer_in_range(value.count, 1, MAX_INTEGER)
	):
		return _failure("INVALID_GAMEPLAY_ITEM")
	var vnum := int(value.vnum)
	var definition := GameplayCatalog.item(vnum)
	if definition.is_empty():
		return _failure("UNSUPPORTED_GAMEPLAY_ITEM")
	var max_stack := int(definition.get("max_stack", 1))
	if int(value.count) > max_stack:
		return _failure("INVALID_GAMEPLAY_ITEM_COUNT")
	if (
		not required_equipment_slot.is_empty()
		and str(definition.get("equipment_slot", "")) != required_equipment_slot
	):
		return _failure("ITEM_IN_WRONG_EQUIPMENT_SLOT")
	return _success({
		"instance_id": int(value.instance_id),
		"vnum": vnum,
		"count": int(value.count),
		"name": str(definition.display_name_es),
		"kind": str(definition.kind),
		"usable": str(definition.kind) == "consumable",
		"equippable": str(definition.kind) == "equipment",
		"equipment_slot": str(definition.get("equipment_slot", "")),
	})


static func _normalize_quest_flags(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, QUEST_FIELDS):
		return _failure("INVALID_GAMEPLAY_QUEST_FLAGS")
	var normalized := {}
	for quest: Dictionary in QUEST_DEFS:
		var single := _normalize_single_quest(
			value[quest.stage],
			value[quest.kills],
			value[quest.completed],
			int(quest.required)
		)
		if not single.ok:
			return single
		normalized[quest.stage] = single.value.stage
		normalized[quest.kills] = single.value.kills
		normalized[quest.completed] = single.value.completed
	return _success(normalized)


# Valida UNA misión encadenada con la semántica generalizada de la lv1:
# stage 0 -> kills 0; stage 1 -> kills en [0, required-1]; stage 2 -> kills ==
# required. Con required == 1 (lv1) reproduce el contrato previo exacto.
static func _normalize_single_quest(
	stage_value: Variant,
	kills_value: Variant,
	completed_value: Variant,
	required: int
) -> Dictionary:
	if (
		not _integer_in_range(stage_value, 0, 2)
		or not _integer_in_range(kills_value, 0, required)
		or typeof(completed_value) != TYPE_BOOL
	):
		return _failure("INVALID_GAMEPLAY_QUEST_FLAGS")
	var stage := int(stage_value)
	var kills := int(kills_value)
	var completed := bool(completed_value)
	if (
		completed != (stage == 2)
		or (stage == 0 and kills != 0)
		or (stage == 1 and kills >= required)
		or (stage == 2 and kills != required)
	):
		return _failure("INCONSISTENT_GAMEPLAY_QUEST_FLAGS")
	return _success({"stage": stage, "kills": kills, "completed": completed})


static func _normalize_entities(
	value: Variant,
	map_id: int,
	kind: String,
	used_entity_ids: Dictionary
) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() > MAX_VISIBLE_ENTITIES_PER_KIND:
		return _failure("INVALID_GAMEPLAY_ENTITIES")
	var normalized: Array[Dictionary] = []
	for record_variant: Variant in value:
		var record_result := _normalize_entity(record_variant, map_id, kind)
		if not record_result.ok:
			return record_result
		var record: Dictionary = record_result.value
		if used_entity_ids.has(int(record.entity_id)):
			return _failure("DUPLICATE_GAMEPLAY_ENTITY")
		used_entity_ids[int(record.entity_id)] = true
		normalized.append(record)
	return _success(normalized)


static func _normalize_entity(value: Variant, map_id: int, kind: String) -> Dictionary:
	var expected_fields: Array
	match kind:
		"mob": expected_fields = MOB_FIELDS
		"npc": expected_fields = NPC_FIELDS
		"drop": expected_fields = DROP_FIELDS
		_: return _failure("UNSUPPORTED_GAMEPLAY_ENTITY_KIND")
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, expected_fields):
		return _failure("INVALID_GAMEPLAY_ENTITY_FIELDS")
	if not _integer_in_range(value.entity_id, 1, MAX_INTEGER):
		return _failure("INVALID_GAMEPLAY_ENTITY")
	# El vnum se valida por tipo de entidad: los mobs/npcs/ítems exigen vnum>=1;
	# las pilas de oro no referencian ningún ítem (vnum=0).
	if kind != "drop" and not _integer_in_range(value.vnum, 1, MAX_INTEGER):
		return _failure("INVALID_GAMEPLAY_ENTITY")
	for field: String in ["position_x", "position_y"]:
		if not _integer_in_range(value[field], -MAX_INTEGER, MAX_INTEGER):
			return _failure("INVALID_GAMEPLAY_ENTITY_POSITION")
	var position := Vector2i(int(value.position_x), int(value.position_y))
	if not CityMapRules.contains(map_id, position):
		return _failure("GAMEPLAY_ENTITY_OUTSIDE_MAP")
	var entity_id := int(value.entity_id)
	var vnum := int(value.vnum)
	if kind == "mob":
		var mob_definition := GameplayCatalog.mob(vnum)
		if mob_definition.is_empty():
			return _failure("UNSUPPORTED_GAMEPLAY_MOB")
		if (
			not _integer_in_range(value.max_hp, 1, MAX_INTEGER)
			or not _integer_in_range(value.hp, 0, int(value.max_hp))
			or typeof(value.alive) != TYPE_BOOL
			or bool(value.alive) != (int(value.hp) > 0)
		):
			return _failure("INVALID_GAMEPLAY_MOB_STATE")
		return _success({
			"kind": kind,
			"entity_id": entity_id,
			"vnum": vnum,
			"name": str(mob_definition.display_name_es),
			"position_x": position.x,
			"position_y": position.y,
			"hp": int(value.hp),
			"max_hp": int(value.max_hp),
			"alive": bool(value.alive),
		})
	if kind == "npc":
		var npc_definition := GameplayCatalog.npc(vnum)
		if (
			npc_definition.is_empty()
			or typeof(value.role) != TYPE_STRING
			or value.role != npc_definition.role
		):
			return _failure("INVALID_GAMEPLAY_NPC")
		return _success({
			"kind": kind,
			"entity_id": entity_id,
			"vnum": vnum,
			"name": str(npc_definition.display_name_es),
			"position_x": position.x,
			"position_y": position.y,
			"role": str(value.role),
		})
	var drop_kind := String(value.kind)
	if (
		(drop_kind != "item" and drop_kind != "gold")
		or not _integer_in_range(value.count, 1, MAX_INTEGER)
		or not _integer_in_range(value.amount, 0, MAX_INTEGER)
		or typeof(value.pickup_allowed) != TYPE_BOOL
	):
		return _failure("INVALID_GAMEPLAY_DROP")
	if drop_kind == "gold":
		# Pila de yang: no referencia ítem (vnum=0) y su cantidad es positiva.
		if vnum != 0 or int(value.amount) <= 0:
			return _failure("INVALID_GAMEPLAY_DROP")
		return _success({
			"kind": kind,
			"drop_kind": "gold",
			"entity_id": entity_id,
			"vnum": 0,
			"amount": int(value.amount),
			"name": "Yang",
			"item_kind": "gold",
			"count": int(value.count),
			"position_x": position.x,
			"position_y": position.y,
			"pickup_allowed": bool(value.pickup_allowed),
		})
	var item_definition := GameplayCatalog.item(vnum)
	if item_definition.is_empty():
		return _failure("INVALID_GAMEPLAY_DROP")
	return _success({
		"kind": kind,
		"drop_kind": "item",
		"entity_id": entity_id,
		"vnum": vnum,
		"amount": 0,
		"name": str(item_definition.display_name_es),
		"item_kind": str(item_definition.kind),
		"count": int(value.count),
		"position_x": position.x,
		"position_y": position.y,
		"pickup_allowed": bool(value.pickup_allowed),
	})


static func _integer_in_range(value: Variant, minimum: int, maximum: int) -> bool:
	if typeof(value) == TYPE_INT:
		return value >= minimum and value <= maximum
	return (
		typeof(value) == TYPE_FLOAT
		and is_finite(value)
		and value == floor(value)
		and value >= minimum
		and value <= maximum
	)


static func _has_exact_fields(value: Dictionary, fields: Array) -> bool:
	if value.size() != fields.size():
		return false
	for field: Variant in fields:
		if not value.has(field):
			return false
	return true


static func _success(value: Variant) -> Dictionary:
	return {"ok": true, "code": "OK", "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
