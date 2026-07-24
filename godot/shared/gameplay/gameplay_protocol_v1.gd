extends RefCounted

## Strict JSON-only wire contract for discrete authoritative gameplay.

const CityMapRules = preload("res://shared/domain/city_map_rules.gd")
const GameplayCatalog = preload("res://shared/gameplay/gameplay_catalog.gd")

const VERSION := 1
const MAX_PACKET_BYTES := 1_024
const MAX_SERVER_PACKET_BYTES := 65_536
const MAX_INTEGER := 2_147_483_647
const MAX_SHOP_COUNT := 200
const INVENTORY_CAPACITY := 16
const MAX_VIEW_MOBS := 512
const MAX_VIEW_NPCS := 512
const MAX_VIEW_DROPS := 512

const SELECT_TARGET := "select_target"
const ATTACK := "attack"
const PICKUP_DROP := "pickup_drop"
const USE_ITEM := "use_item"
const EQUIP_ITEM := "equip_item"
const UNEQUIP_ITEM := "unequip_item"
const SHOP_BUY := "shop_buy"
const SHOP_SELL := "shop_sell"
const QUEST_INTERACT := "quest_interact"
const TRAVEL := "travel"
const DISTRIBUTE_STAT := "distribute_stat"
const USE_SKILL := "use_skill"
const GAMEPLAY_COMMAND_RESPONSE := "gameplay_command_response"
const GAMEPLAY_SNAPSHOT := "gameplay_snapshot"

const CODE_OK := "OK"
const CODE_PACKET_TOO_LARGE := "PACKET_TOO_LARGE"
const CODE_INVALID_ENCODING := "INVALID_ENCODING"
const CODE_MALFORMED_PACKET := "MALFORMED_PACKET"
const CODE_UNSUPPORTED_VERSION := "UNSUPPORTED_VERSION"
const CODE_UNSUPPORTED_TYPE := "UNSUPPORTED_TYPE"
const CODE_INVALID_FIELDS := "INVALID_FIELDS"
const CODE_INVALID_CHARACTER := "INVALID_CHARACTER"
const CODE_INVALID_SEQUENCE := "INVALID_SEQUENCE"

const COMMON_FIELDS := ["protocol_version", "type", "request_id", "character_id", "sequence"]
# Máximo de golpes de combo reportables por el cliente (SetComboType con libros llega
# a 8 motions NAME_COMBO_ATTACK_1..8, ActorInstanceMotion.cpp isLock). El índice
# visual solo dirige EN QUÉ golpe caen empuje/derribo; el daño lo tira el servidor.
const MAX_COMBO_INDEX := 8
const FIELDS_BY_TYPE := {
	SELECT_TARGET: COMMON_FIELDS + ["target_entity_id"],
	# combo_index es OPCIONAL (0 = no reportado): índice del golpe de combo VISUAL
	# del cliente, acotado; el servidor lo usa para alinear empuje/derribo con el
	# golpe que se ve (en 0.4.1 el combo lo dirige el cliente, ActorInstanceBattle).
	ATTACK: COMMON_FIELDS,
	PICKUP_DROP: COMMON_FIELDS + ["drop_entity_id"],
	USE_ITEM: COMMON_FIELDS + ["inventory_slot"],
	EQUIP_ITEM: COMMON_FIELDS + ["inventory_slot"],
	UNEQUIP_ITEM: COMMON_FIELDS + ["equipment_slot"],
	SHOP_BUY: COMMON_FIELDS + ["npc_entity_id", "item_vnum", "count"],
	SHOP_SELL: COMMON_FIELDS + ["npc_entity_id", "inventory_slot", "count"],
	QUEST_INTERACT: COMMON_FIELDS + ["npc_entity_id"],
	TRAVEL: COMMON_FIELDS + ["destination_map_id"],
	DISTRIBUTE_STAT: COMMON_FIELDS + ["stat_name"],
	USE_SKILL: COMMON_FIELDS + ["skill_vnum", "target_entity_id"],
}
const COMMAND_RESPONSE_FIELDS := [
	"protocol_version", "type", "request_id", "command_type", "character_id", "sequence",
	"tick", "ok", "code",
]
const SNAPSHOT_FIELDS := [
	"protocol_version", "type", "sequence", "tick", "map_id", "character_id",
	"local_state", "mobs", "npcs", "drops",
]
const LOCAL_STATE_FIELDS := [
	"character_id", "class_id", "empire_id", "map_id", "position_x", "position_y",
	"level", "experience", "experience_for_next_level", "strength", "vitality",
	"dexterity", "intelligence", "stat_points", "max_hp", "hp", "max_sp", "sp",
	"gold", "is_dead",
	"respawn_at_tick", "last_gameplay_sequence", "next_gameplay_sequence",
	"next_attack_tick", "inventory", "equipment", "quest_flags",
]
const ITEM_FIELDS := ["instance_id", "vnum", "count"]
const EQUIPMENT_FIELDS := ["weapon", "body"]
const QUEST_FIELDS := [
	"main_quest_lv1.stage", "main_quest_lv1.wild_dogs", "main_quest_lv1.completed",
	"main_quest_lv2.stage", "main_quest_lv2.wolves", "main_quest_lv2.completed",
]
# Definición por-misión: campos (stage/kills/completed) y kills requeridos. El
# validador aplica la misma semántica generalizada de la lv1 a cada misión.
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
const MOB_FIELDS := ["entity_id", "vnum", "position_x", "position_y", "hp", "max_hp", "alive"]
const NPC_FIELDS := ["entity_id", "vnum", "position_x", "position_y", "role"]
const DROP_FIELDS := [
	"entity_id", "kind", "vnum", "count", "amount",
	"position_x", "position_y", "pickup_allowed",
]
const CITY_MAP_IDS := [1, 3, 21, 23, 41, 43]


static func make_command(
	type_name: String,
	character_id: int,
	sequence: int,
	additional_fields: Dictionary = {},
	request_id: int = 0
) -> Dictionary:
	var command := {
		"protocol_version": VERSION,
		"type": type_name,
		"request_id": sequence if request_id == 0 else request_id,
		"character_id": character_id,
		"sequence": sequence,
	}
	for key in additional_fields:
		if key not in ["protocol_version", "type", "request_id", "character_id", "sequence"]:
			command[key] = additional_fields[key]
	return command


static func decode_client_packet(payload: PackedByteArray) -> Dictionary:
	if payload.size() > MAX_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)
	var parsed := _parse_json_dictionary(payload)
	if not parsed.ok:
		return parsed
	return validate_command(parsed.value)


static func encode_command(command: Dictionary) -> Dictionary:
	var validation := validate_command(command)
	if not validation.ok:
		return validation
	return _encode(validation.value, MAX_PACKET_BYTES)


static func validate_command(command: Variant) -> Dictionary:
	if typeof(command) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	if not command.has("protocol_version"):
		return _failure(CODE_INVALID_FIELDS)
	var version_result := _bounded_integer(command.protocol_version, VERSION, VERSION)
	if not version_result.ok:
		return _failure(CODE_UNSUPPORTED_VERSION)
	if not command.has("type") or typeof(command.type) != TYPE_STRING:
		return _failure(CODE_INVALID_FIELDS)
	var type_name: String = command.type
	if not FIELDS_BY_TYPE.has(type_name):
		return _failure(CODE_UNSUPPORTED_TYPE)
	var expected_fields: Array = FIELDS_BY_TYPE[type_name]
	# ATTACK admite dos campos opcionales: combo_index (golpe visual del combo) y
	# target_entity_id (la víctima del golpe, como el dwVID del TPacketCGAttack
	# original — packet.h:576, input_main.cpp:1402-1407; 0 = golpe al aire).
	if type_name == ATTACK:
		if command.has("combo_index"):
			expected_fields = expected_fields + ["combo_index"]
		if command.has("target_entity_id"):
			expected_fields = expected_fields + ["target_entity_id"]
	if not _has_exact_fields(command, expected_fields):
		return _failure(CODE_INVALID_FIELDS)
	var request_result := _bounded_integer(command.request_id, 1, MAX_INTEGER)
	var character_result := _bounded_integer(command.character_id, 1, MAX_INTEGER)
	var sequence_result := _bounded_integer(command.sequence, 1, MAX_INTEGER)
	if not request_result.ok:
		return _failure(CODE_INVALID_FIELDS)
	if not character_result.ok:
		return _failure(CODE_INVALID_CHARACTER)
	if not sequence_result.ok:
		return _failure(CODE_INVALID_SEQUENCE)

	var normalized := {
		"protocol_version": VERSION,
		"type": type_name,
		"request_id": request_result.value,
		"character_id": character_result.value,
		"sequence": sequence_result.value,
	}
	match type_name:
		SELECT_TARGET:
			return _with_positive_entity(command, normalized, "target_entity_id")
		PICKUP_DROP:
			return _with_positive_entity(command, normalized, "drop_entity_id")
		USE_ITEM, EQUIP_ITEM:
			var slot_result := _bounded_integer(command.inventory_slot, 0, INVENTORY_CAPACITY - 1)
			if not slot_result.ok:
				return _failure(CODE_INVALID_FIELDS)
			normalized["inventory_slot"] = slot_result.value
		UNEQUIP_ITEM:
			if typeof(command.equipment_slot) != TYPE_STRING or command.equipment_slot not in EQUIPMENT_FIELDS:
				return _failure(CODE_INVALID_FIELDS)
			normalized["equipment_slot"] = command.equipment_slot
		SHOP_BUY:
			var npc_result := _bounded_integer(command.npc_entity_id, 1, MAX_INTEGER)
			var item_result := _bounded_integer(command.item_vnum, 1, MAX_INTEGER)
			var count_result := _bounded_integer(command.count, 1, MAX_SHOP_COUNT)
			if not npc_result.ok or not item_result.ok or not count_result.ok:
				return _failure(CODE_INVALID_FIELDS)
			normalized["npc_entity_id"] = npc_result.value
			normalized["item_vnum"] = item_result.value
			normalized["count"] = count_result.value
		SHOP_SELL:
			var sell_npc_result := _bounded_integer(command.npc_entity_id, 1, MAX_INTEGER)
			var sell_slot_result := _bounded_integer(command.inventory_slot, 0, 15)
			var sell_count_result := _bounded_integer(command.count, 1, MAX_SHOP_COUNT)
			if not sell_npc_result.ok or not sell_slot_result.ok or not sell_count_result.ok:
				return _failure(CODE_INVALID_FIELDS)
			normalized["npc_entity_id"] = sell_npc_result.value
			normalized["inventory_slot"] = sell_slot_result.value
			normalized["count"] = sell_count_result.value
		QUEST_INTERACT:
			return _with_positive_entity(command, normalized, "npc_entity_id")
		TRAVEL:
			var map_result := _bounded_integer(command.destination_map_id, 1, MAX_INTEGER)
			if not map_result.ok or map_result.value not in CITY_MAP_IDS:
				return _failure(CODE_INVALID_FIELDS)
			normalized["destination_map_id"] = map_result.value
		DISTRIBUTE_STAT:
			if (
				typeof(command.stat_name) != TYPE_STRING
				or command.stat_name not in ["strength", "vitality", "dexterity", "intelligence"]
			):
				return _failure(CODE_INVALID_FIELDS)
			normalized["stat_name"] = command.stat_name
		USE_SKILL:
			var skill_result := _bounded_integer(command.skill_vnum, 1, MAX_INTEGER)
			var skill_target_result := _bounded_integer(command.target_entity_id, 1, MAX_INTEGER)
			if not skill_result.ok or not skill_target_result.ok:
				return _failure(CODE_INVALID_FIELDS)
			normalized["skill_vnum"] = skill_result.value
			normalized["target_entity_id"] = skill_target_result.value
		ATTACK:
			var combo_result := _bounded_integer(command.get("combo_index", 0), 0, MAX_COMBO_INDEX)
			var victim_result := _bounded_integer(command.get("target_entity_id", 0), 0, MAX_INTEGER)
			if not combo_result.ok or not victim_result.ok:
				return _failure(CODE_INVALID_FIELDS)
			normalized["combo_index"] = combo_result.value
			normalized["target_entity_id"] = victim_result.value
	return _success(normalized)


static func make_command_response(
	request_id: int,
	command_type: String,
	character_id: int,
	sequence: int,
	tick: int,
	ok: bool,
	code: String
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": GAMEPLAY_COMMAND_RESPONSE,
		"request_id": request_id,
		"command_type": command_type,
		"character_id": character_id,
		"sequence": sequence,
		"tick": tick,
		"ok": ok,
		"code": code,
	}


static func validate_command_response(packet: Variant) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY or not _has_exact_fields(packet, COMMAND_RESPONSE_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	if not _valid_version_and_type(packet, GAMEPLAY_COMMAND_RESPONSE):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.command_type) != TYPE_STRING or not FIELDS_BY_TYPE.has(packet.command_type):
		return _failure(CODE_INVALID_FIELDS)
	var request_result := _bounded_integer(packet.request_id, 1, MAX_INTEGER)
	var character_result := _bounded_integer(packet.character_id, 1, MAX_INTEGER)
	var sequence_result := _bounded_integer(packet.sequence, 1, MAX_INTEGER)
	var tick_result := _bounded_integer(packet.tick, 0, MAX_INTEGER)
	if not request_result.ok or not character_result.ok or not sequence_result.ok or not tick_result.ok:
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.ok) != TYPE_BOOL or not _is_valid_code(packet.code):
		return _failure(CODE_INVALID_FIELDS)
	if (packet.ok and packet.code != CODE_OK) or (not packet.ok and packet.code == CODE_OK):
		return _failure(CODE_INVALID_FIELDS)
	return _success({
		"protocol_version": VERSION,
		"type": GAMEPLAY_COMMAND_RESPONSE,
		"request_id": request_result.value,
		"command_type": packet.command_type,
		"character_id": character_result.value,
		"sequence": sequence_result.value,
		"tick": tick_result.value,
		"ok": packet.ok,
		"code": packet.code,
	})


static func make_gameplay_snapshot(sequence: int, character_id: int, view: Dictionary) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": GAMEPLAY_SNAPSHOT,
		"sequence": sequence,
		"tick": int(view.get("tick", 0)),
		"map_id": int(view.get("map_id", 0)),
		"character_id": character_id,
		"local_state": view.get("local_state", {}),
		"mobs": view.get("mobs", []),
		"npcs": view.get("npcs", []),
		"drops": view.get("drops", []),
	}


static func validate_gameplay_snapshot(packet: Variant) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY or not _has_exact_fields(packet, SNAPSHOT_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	if not _valid_version_and_type(packet, GAMEPLAY_SNAPSHOT):
		return _failure(CODE_INVALID_FIELDS)
	var sequence_result := _bounded_integer(packet.sequence, 1, MAX_INTEGER)
	var tick_result := _bounded_integer(packet.tick, 0, MAX_INTEGER)
	var map_result := _bounded_integer(packet.map_id, 1, MAX_INTEGER)
	var character_result := _bounded_integer(packet.character_id, 1, MAX_INTEGER)
	if (
		not sequence_result.ok or not tick_result.ok or not map_result.ok
		or map_result.value not in CITY_MAP_IDS or not character_result.ok
	):
		return _failure(CODE_INVALID_FIELDS)
	var local_result := validate_local_state(packet.local_state)
	if not local_result.ok:
		return local_result
	if (
		local_result.value.character_id != character_result.value
		or local_result.value.map_id != map_result.value
	):
		return _failure(CODE_INVALID_FIELDS)
	var mobs_result := _validate_entity_array(packet.mobs, MAX_VIEW_MOBS, "mob")
	var npcs_result := _validate_entity_array(packet.npcs, MAX_VIEW_NPCS, "npc")
	var drops_result := _validate_entity_array(packet.drops, MAX_VIEW_DROPS, "drop")
	if not mobs_result.ok:
		return mobs_result
	if not npcs_result.ok:
		return npcs_result
	if not drops_result.ok:
		return drops_result
	var entity_ids := {}
	for collection in [mobs_result.value, npcs_result.value, drops_result.value]:
		for entity in collection:
			if entity_ids.has(entity.entity_id):
				return _failure(CODE_INVALID_FIELDS)
			entity_ids[entity.entity_id] = true
	var normalized := {
		"protocol_version": VERSION,
		"type": GAMEPLAY_SNAPSHOT,
		"sequence": sequence_result.value,
		"tick": tick_result.value,
		"map_id": map_result.value,
		"character_id": character_result.value,
		"local_state": local_result.value,
		"mobs": mobs_result.value,
		"npcs": npcs_result.value,
		"drops": drops_result.value,
	}
	var encoded := _encode(normalized, MAX_SERVER_PACKET_BYTES)
	return _success(normalized) if encoded.ok else encoded


static func validate_local_state(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, LOCAL_STATE_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var integers := {
		"character_id": [1, MAX_INTEGER], "empire_id": [1, 3], "map_id": [1, MAX_INTEGER],
		"position_x": [-MAX_INTEGER, MAX_INTEGER], "position_y": [-MAX_INTEGER, MAX_INTEGER],
		"level": [1, 120], "experience": [0, MAX_INTEGER],
		"experience_for_next_level": [0, MAX_INTEGER],
		"strength": [1, 999], "vitality": [1, 999],
		"dexterity": [1, 999], "intelligence": [1, 999], "stat_points": [0, MAX_INTEGER],
		"max_hp": [1, 10_000_000], "max_sp": [0, 10_000_000], "gold": [0, MAX_INTEGER],
		"respawn_at_tick": [0, MAX_INTEGER], "last_gameplay_sequence": [0, MAX_INTEGER],
		"next_gameplay_sequence": [0, MAX_INTEGER], "next_attack_tick": [0, MAX_INTEGER],
	}
	var normalized := {}
	for field in integers:
		var bounds: Array = integers[field]
		var result := _bounded_integer(value[field], bounds[0], bounds[1])
		if not result.ok:
			return _failure(CODE_INVALID_FIELDS)
		normalized[field] = result.value
	if normalized.map_id not in CITY_MAP_IDS:
		return _failure(CODE_INVALID_FIELDS)
	if (
		not GameplayCatalog.MAP_PAIR_BY_EMPIRE.has(normalized.empire_id)
		or normalized.map_id not in GameplayCatalog.MAP_PAIR_BY_EMPIRE[normalized.empire_id]
		or not CityMapRules.contains(
			normalized.map_id,
			Vector2i(normalized.position_x, normalized.position_y)
		)
	):
		return _failure(CODE_INVALID_FIELDS)
	var expected_next: int = (
		normalized.last_gameplay_sequence + 1
		if normalized.last_gameplay_sequence < MAX_INTEGER
		else 0
	)
	if normalized.next_gameplay_sequence != expected_next:
		return _failure(CODE_INVALID_FIELDS)
	var hp_result := _bounded_integer(value.hp, 0, normalized.max_hp)
	if not hp_result.ok or typeof(value.is_dead) != TYPE_BOOL:
		return _failure(CODE_INVALID_FIELDS)
	var sp_result := _bounded_integer(value.sp, 0, normalized.max_sp)
	if not sp_result.ok:
		return _failure(CODE_INVALID_FIELDS)
	normalized["sp"] = sp_result.value
	if value.is_dead != (hp_result.value == 0):
		return _failure(CODE_INVALID_FIELDS)
	if value.is_dead != (normalized.respawn_at_tick > 0):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(value.class_id) != TYPE_STRING or value.class_id not in GameplayCatalog.SUPPORTED_CLASSES:
		return _failure(CODE_INVALID_FIELDS)
	var inventory_result := _validate_inventory(value.inventory)
	var equipment_result := _validate_equipment(value.equipment)
	var quest_result := _validate_quest_flags(value.quest_flags)
	if not inventory_result.ok:
		return inventory_result
	if not equipment_result.ok:
		return equipment_result
	if not quest_result.ok:
		return quest_result
	var item_ids := {}
	for entry in inventory_result.value:
		if entry != null:
			if item_ids.has(entry.instance_id):
				return _failure(CODE_INVALID_FIELDS)
			item_ids[entry.instance_id] = true
	for slot_name in EQUIPMENT_FIELDS:
		var entry: Variant = equipment_result.value[slot_name]
		if entry != null:
			if item_ids.has(entry.instance_id):
				return _failure(CODE_INVALID_FIELDS)
			item_ids[entry.instance_id] = true
	normalized["class_id"] = value.class_id
	normalized["hp"] = hp_result.value
	normalized["is_dead"] = value.is_dead
	normalized["inventory"] = inventory_result.value
	normalized["equipment"] = equipment_result.value
	normalized["quest_flags"] = quest_result.value
	return _success(normalized)


static func encode_server_packet(packet: Dictionary) -> Dictionary:
	var validation: Dictionary
	match packet.get("type", ""):
		GAMEPLAY_COMMAND_RESPONSE:
			validation = validate_command_response(packet)
		GAMEPLAY_SNAPSHOT:
			validation = validate_gameplay_snapshot(packet)
		_:
			return _failure(CODE_UNSUPPORTED_TYPE)
	if not validation.ok:
		return validation
	return _encode(validation.value, MAX_SERVER_PACKET_BYTES)


static func decode_server_packet(payload: PackedByteArray) -> Dictionary:
	if payload.size() > MAX_SERVER_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)
	var parsed := _parse_json_dictionary(payload)
	if not parsed.ok:
		return parsed
	match parsed.value.get("type", ""):
		GAMEPLAY_COMMAND_RESPONSE:
			return validate_command_response(parsed.value)
		GAMEPLAY_SNAPSHOT:
			return validate_gameplay_snapshot(parsed.value)
		_:
			return _failure(CODE_UNSUPPORTED_TYPE)


static func _validate_inventory(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() != INVENTORY_CAPACITY:
		return _failure(CODE_INVALID_FIELDS)
	var normalized: Array = []
	for entry in value:
		if entry == null:
			normalized.append(null)
			continue
		var item_result := _validate_item(entry)
		if not item_result.ok:
			return item_result
		normalized.append(item_result.value)
	return _success(normalized)


static func _validate_equipment(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, EQUIPMENT_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var normalized := {}
	for slot_name in EQUIPMENT_FIELDS:
		if value[slot_name] == null:
			normalized[slot_name] = null
			continue
		var item_result := _validate_item(value[slot_name], slot_name)
		if not item_result.ok or item_result.value.count != 1:
			return _failure(CODE_INVALID_FIELDS)
		normalized[slot_name] = item_result.value
	return _success(normalized)


static func _validate_item(value: Variant, required_equipment_slot: String = "") -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, ITEM_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var instance_result := _bounded_integer(value.instance_id, 1, MAX_INTEGER)
	var vnum_result := _bounded_integer(value.vnum, 1, MAX_INTEGER)
	var definition := GameplayCatalog.item(int(value.vnum)) if _bounded_integer(value.vnum, 1, MAX_INTEGER).ok else {}
	if definition.is_empty():
		return _failure(CODE_INVALID_FIELDS)
	var count_result := _bounded_integer(value.count, 1, int(definition.max_stack))
	if not instance_result.ok or not vnum_result.ok or not count_result.ok:
		return _failure(CODE_INVALID_FIELDS)
	if (
		not required_equipment_slot.is_empty()
		and String(definition.get("equipment_slot", "")) != required_equipment_slot
	):
		return _failure(CODE_INVALID_FIELDS)
	return _success({
		"instance_id": instance_result.value, "vnum": vnum_result.value, "count": count_result.value,
	})


static func _validate_quest_flags(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, QUEST_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var normalized := {}
	for quest: Dictionary in QUEST_DEFS:
		var single := _validate_single_quest(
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
# required y completed. Con required == 1 (lv1) es idéntico al contrato previo.
static func _validate_single_quest(
	stage_value: Variant,
	kills_value: Variant,
	completed_value: Variant,
	required: int
) -> Dictionary:
	var stage_result := _bounded_integer(stage_value, 0, 2)
	var kills_result := _bounded_integer(kills_value, 0, required)
	if not stage_result.ok or not kills_result.ok or typeof(completed_value) != TYPE_BOOL:
		return _failure(CODE_INVALID_FIELDS)
	var stage: int = stage_result.value
	var kills: int = kills_result.value
	var completed: bool = completed_value
	if completed != (stage == 2):
		return _failure(CODE_INVALID_FIELDS)
	if stage == 0 and kills != 0:
		return _failure(CODE_INVALID_FIELDS)
	if stage == 1 and kills >= required:
		return _failure(CODE_INVALID_FIELDS)
	if stage == 2 and kills != required:
		return _failure(CODE_INVALID_FIELDS)
	return _success({"stage": stage, "kills": kills, "completed": completed})


static func _validate_entity_array(value: Variant, maximum: int, entity_kind: String) -> Dictionary:
	if typeof(value) != TYPE_ARRAY or value.size() > maximum:
		return _failure(CODE_INVALID_FIELDS)
	var normalized: Array[Dictionary] = []
	var ids := {}
	for entry in value:
		var result: Dictionary
		match entity_kind:
			"mob":
				result = _validate_mob(entry)
			"npc":
				result = _validate_npc(entry)
			"drop":
				result = _validate_drop(entry)
			_:
				return _failure(CODE_INVALID_FIELDS)
		if not result.ok or ids.has(result.value.entity_id):
			return _failure(CODE_INVALID_FIELDS)
		ids[result.value.entity_id] = true
		normalized.append(result.value)
	return _success(normalized)


static func _validate_mob(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, MOB_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var normalized := _normalize_entity_position(value)
	if normalized.is_empty():
		return _failure(CODE_INVALID_FIELDS)
	var hp_result := _bounded_integer(value.hp, 0, MAX_INTEGER)
	var max_hp_result := _bounded_integer(value.max_hp, 1, MAX_INTEGER)
	if not hp_result.ok or not max_hp_result.ok or hp_result.value > max_hp_result.value:
		return _failure(CODE_INVALID_FIELDS)
	if typeof(value.alive) != TYPE_BOOL or value.alive != (hp_result.value > 0):
		return _failure(CODE_INVALID_FIELDS)
	normalized["hp"] = hp_result.value
	normalized["max_hp"] = max_hp_result.value
	normalized["alive"] = value.alive
	return _success(normalized)


static func _validate_npc(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, NPC_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var normalized := _normalize_entity_position(value)
	if (
		normalized.is_empty()
		or typeof(value.role) != TYPE_STRING
		or value.role not in ["shop", "intro_quest", "service"]
	):
		return _failure(CODE_INVALID_FIELDS)
	normalized["role"] = value.role
	return _success(normalized)


static func _validate_drop(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, DROP_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	var kind := String(value.kind)
	if kind != "item" and kind != "gold":
		return _failure(CODE_INVALID_FIELDS)
	var entity_result := _bounded_integer(value.entity_id, 1, MAX_INTEGER)
	var x_result := _bounded_integer(value.position_x, -MAX_INTEGER, MAX_INTEGER)
	var y_result := _bounded_integer(value.position_y, -MAX_INTEGER, MAX_INTEGER)
	var count_result := _bounded_integer(value.count, 1, MAX_SHOP_COUNT)
	var amount_result := _bounded_integer(value.amount, 0, MAX_INTEGER)
	# El oro no referencia un ítem (vnum=0, amount>0); el ítem sí (vnum>=1, amount=0).
	var vnum_result := _bounded_integer(value.vnum, 0 if kind == "gold" else 1, MAX_INTEGER)
	if (
		not entity_result.ok or not x_result.ok or not y_result.ok
		or not count_result.ok or not amount_result.ok or not vnum_result.ok
		or typeof(value.pickup_allowed) != TYPE_BOOL
		or (kind == "gold" and amount_result.value <= 0)
	):
		return _failure(CODE_INVALID_FIELDS)
	return _success({
		"entity_id": entity_result.value,
		"kind": kind,
		"vnum": vnum_result.value,
		"count": count_result.value,
		"amount": amount_result.value,
		"position_x": x_result.value,
		"position_y": y_result.value,
		"pickup_allowed": value.pickup_allowed,
	})


static func _normalize_entity_position(value: Dictionary) -> Dictionary:
	var entity_result := _bounded_integer(value.entity_id, 1, MAX_INTEGER)
	var vnum_result := _bounded_integer(value.vnum, 1, MAX_INTEGER)
	var x_result := _bounded_integer(value.position_x, -MAX_INTEGER, MAX_INTEGER)
	var y_result := _bounded_integer(value.position_y, -MAX_INTEGER, MAX_INTEGER)
	if not entity_result.ok or not vnum_result.ok or not x_result.ok or not y_result.ok:
		return {}
	return {
		"entity_id": entity_result.value, "vnum": vnum_result.value,
		"position_x": x_result.value, "position_y": y_result.value,
	}


static func _with_positive_entity(command: Dictionary, normalized: Dictionary, field: String) -> Dictionary:
	var result := _bounded_integer(command[field], 1, MAX_INTEGER)
	if not result.ok:
		return _failure(CODE_INVALID_FIELDS)
	normalized[field] = result.value
	return _success(normalized)


static func _valid_version_and_type(packet: Dictionary, expected_type: String) -> bool:
	return (
		_bounded_integer(packet.protocol_version, VERSION, VERSION).ok
		and typeof(packet.type) == TYPE_STRING and packet.type == expected_type
	)


static func _is_valid_code(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING or value.is_empty() or value.length() > 64:
		return false
	for index in range(value.length()):
		var codepoint: int = value.unicode_at(index)
		if not ((codepoint >= 65 and codepoint <= 90) or codepoint == 95 or (codepoint >= 48 and codepoint <= 57)):
			return false
	return true


static func _parse_json_dictionary(payload: PackedByteArray) -> Dictionary:
	var text := payload.get_string_from_utf8()
	if text.to_utf8_buffer() != payload:
		return _failure(CODE_INVALID_ENCODING)
	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	return _success(parser.data)


static func _encode(packet: Dictionary, max_bytes: int) -> Dictionary:
	var payload := JSON.stringify(packet, "", false).to_utf8_buffer()
	if payload.size() > max_bytes:
		return _failure(CODE_PACKET_TOO_LARGE)
	return _success(payload)


static func _bounded_integer(value: Variant, minimum: int, maximum: int) -> Dictionary:
	var normalized: int
	if typeof(value) == TYPE_INT:
		normalized = value
	elif typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value):
		normalized = int(value)
	else:
		return _failure(CODE_INVALID_FIELDS)
	if normalized < minimum or normalized > maximum:
		return _failure(CODE_INVALID_FIELDS)
	return _success(normalized)


static func _has_exact_fields(command: Dictionary, fields: Array) -> bool:
	if command.size() != fields.size():
		return false
	for field in fields:
		if not command.has(field):
			return false
	return true


static func _success(value: Variant = null) -> Dictionary:
	return {"ok": true, "code": CODE_OK, "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
