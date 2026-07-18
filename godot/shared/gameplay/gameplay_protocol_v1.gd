extends RefCounted

## Strict JSON-safe command contract for authoritative Alpha 0.1 gameplay.
## Movement remains in shared/protocol/protocol_v1.gd; this contract owns only
## discrete gameplay mutations.

const VERSION := 1
const MAX_PACKET_BYTES := 1024
const MAX_INTEGER := 2_147_483_647
const MAX_SHOP_COUNT := 200

const SELECT_TARGET := "select_target"
const ATTACK := "attack"
const PICKUP_DROP := "pickup_drop"
const USE_ITEM := "use_item"
const EQUIP_ITEM := "equip_item"
const UNEQUIP_ITEM := "unequip_item"
const SHOP_BUY := "shop_buy"
const QUEST_INTERACT := "quest_interact"
const TRAVEL := "travel"

const CODE_OK := "OK"
const CODE_PACKET_TOO_LARGE := "PACKET_TOO_LARGE"
const CODE_INVALID_ENCODING := "INVALID_ENCODING"
const CODE_MALFORMED_PACKET := "MALFORMED_PACKET"
const CODE_UNSUPPORTED_VERSION := "UNSUPPORTED_VERSION"
const CODE_UNSUPPORTED_TYPE := "UNSUPPORTED_TYPE"
const CODE_INVALID_FIELDS := "INVALID_FIELDS"
const CODE_INVALID_CHARACTER := "INVALID_CHARACTER"
const CODE_INVALID_SEQUENCE := "INVALID_SEQUENCE"

const COMMON_FIELDS := ["protocol_version", "type", "character_id", "sequence"]
const FIELDS_BY_TYPE := {
	SELECT_TARGET: COMMON_FIELDS + ["target_entity_id"],
	ATTACK: COMMON_FIELDS,
	PICKUP_DROP: COMMON_FIELDS + ["drop_entity_id"],
	USE_ITEM: COMMON_FIELDS + ["inventory_slot"],
	EQUIP_ITEM: COMMON_FIELDS + ["inventory_slot"],
	UNEQUIP_ITEM: COMMON_FIELDS + ["equipment_slot"],
	SHOP_BUY: COMMON_FIELDS + ["npc_entity_id", "item_vnum", "count"],
	QUEST_INTERACT: COMMON_FIELDS + ["npc_entity_id"],
	TRAVEL: COMMON_FIELDS + ["destination_map_id"],
}


static func make_command(
	type_name: String,
	character_id: int,
	sequence: int,
	additional_fields: Dictionary = {}
) -> Dictionary:
	var command := {
		"protocol_version": VERSION,
		"type": type_name,
		"character_id": character_id,
		"sequence": sequence,
	}
	for key in additional_fields:
		command[key] = additional_fields[key]
	return command


static func decode_client_packet(payload: PackedByteArray) -> Dictionary:
	if payload.size() > MAX_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)
	var text := payload.get_string_from_utf8()
	if text.to_utf8_buffer() != payload:
		return _failure(CODE_INVALID_ENCODING)
	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	return validate_command(parser.data)


static func encode_command(command: Dictionary) -> Dictionary:
	var validation := validate_command(command)
	if not validation.ok:
		return validation
	var payload := JSON.stringify(validation.value, "", false).to_utf8_buffer()
	if payload.size() > MAX_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)
	return _success(payload)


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
	if not _has_exact_fields(command, FIELDS_BY_TYPE[type_name]):
		return _failure(CODE_INVALID_FIELDS)
	var character_result := _bounded_integer(command.character_id, 1, MAX_INTEGER)
	if not character_result.ok:
		return _failure(CODE_INVALID_CHARACTER)
	var sequence_result := _bounded_integer(command.sequence, 1, MAX_INTEGER)
	if not sequence_result.ok:
		return _failure(CODE_INVALID_SEQUENCE)

	var normalized := {
		"protocol_version": VERSION,
		"type": type_name,
		"character_id": character_result.value,
		"sequence": sequence_result.value,
	}
	match type_name:
		SELECT_TARGET:
			return _with_positive_entity(command, normalized, "target_entity_id")
		PICKUP_DROP:
			return _with_positive_entity(command, normalized, "drop_entity_id")
		USE_ITEM, EQUIP_ITEM:
			var slot_result := _bounded_integer(command.inventory_slot, 0, 15)
			if not slot_result.ok:
				return _failure(CODE_INVALID_FIELDS)
			normalized["inventory_slot"] = slot_result.value
		UNEQUIP_ITEM:
			if typeof(command.equipment_slot) != TYPE_STRING or command.equipment_slot not in ["weapon", "body"]:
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
		QUEST_INTERACT:
			return _with_positive_entity(command, normalized, "npc_entity_id")
		TRAVEL:
			var map_result := _bounded_integer(command.destination_map_id, 1, MAX_INTEGER)
			if not map_result.ok or map_result.value not in [1, 3, 21, 23, 41, 43]:
				return _failure(CODE_INVALID_FIELDS)
			normalized["destination_map_id"] = map_result.value
		ATTACK:
			pass
	return _success(normalized)


static func _with_positive_entity(command: Dictionary, normalized: Dictionary, field: String) -> Dictionary:
	var result := _bounded_integer(command[field], 1, MAX_INTEGER)
	if not result.ok:
		return _failure(CODE_INVALID_FIELDS)
	normalized[field] = result.value
	return _success(normalized)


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
