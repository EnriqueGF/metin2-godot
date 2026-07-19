extends RefCounted

## Strict JSON session/roster protocol layered beside gameplay ProtocolV1.
##
## Only JSON primitives cross the ENet trust boundary. Every packet has an
## exact field set, explicit version, bounded byte length and bounded values.

const MovementProtocolV1 = preload("res://shared/protocol/protocol_v1.gd")
const DiscreteGameplayProtocolV1 = preload("res://shared/gameplay/gameplay_protocol_v1.gd")

const VERSION := 1

const LOGIN_REQUEST := "login_request"
const LOGIN_RESPONSE := "login_response"
const CHARACTER_LIST_REQUEST := "character_list_request"
const CHARACTER_LIST_RESPONSE := "character_list_response"
const CHARACTER_CREATE_REQUEST := "character_create_request"
const CHARACTER_CREATE_RESPONSE := "character_create_response"
const CHARACTER_SELECT_REQUEST := "character_select_request"
const CHARACTER_SELECT_RESPONSE := "character_select_response"
const CHAT_SEND := "chat_send"
const CHAT_EVENT := "chat_event"
const COMMAND_ERROR := "command_error"

const MAX_CLIENT_PACKET_BYTES := 2_048
const MAX_SERVER_PACKET_BYTES := MovementProtocolV1.MAX_SNAPSHOT_PACKET_BYTES

# Sobre comprimido de transporte: los snapshots JSON superan el MTU (1.392 B),
# así que por encima del umbral se envían como "M2GZ" + tamaño original u32 LE
# + gzip. La descompresión valida el tamaño declarado antes de inflar.
const WIRE_GZIP_HEADER_BYTES := 8
const WIRE_COMPRESS_THRESHOLD_BYTES := 1_200


static func _wire_magic() -> PackedByteArray:
	return PackedByteArray([0x4D, 0x32, 0x47, 0x5A])
const MAX_REQUEST_ID := MovementProtocolV1.MAX_SEQUENCE
const MAX_USERNAME_BYTES := 32
const MIN_USERNAME_BYTES := 3
const MAX_PASSWORD_BYTES := 128
const MIN_PASSWORD_BYTES := 8
const MAX_DISPLAY_NAME_BYTES := 24
const MIN_DISPLAY_NAME_BYTES := 2
const MAX_CODE_BYTES := 64
const MAX_CHARACTERS_PER_ACCOUNT := 4
const MAX_CHAT_CHARACTERS := 240
const MAX_CHAT_MESSAGE_BYTES := 960

const ARCHETYPE_WARRIOR := "warrior"
const ARCHETYPE_ASSASSIN := "assassin"
const ARCHETYPE_SURA := "sura"
const ARCHETYPE_SHAMAN := "shaman"
# El "archetype" del wire de creación es el class_id de las 4 clases canónicas. El
# guerrero permanece primero para no alterar defaults ni orden dependiente.
const SUPPORTED_ARCHETYPES := [
	ARCHETYPE_WARRIOR, ARCHETYPE_ASSASSIN, ARCHETYPE_SURA, ARCHETYPE_SHAMAN,
]
const SUPPORTED_KINGDOMS := [1, 2, 3]

const CODE_OK := "OK"
const CODE_INVALID_ENCODING := "INVALID_ENCODING"
const CODE_PACKET_TOO_LARGE := "PACKET_TOO_LARGE"
const CODE_MALFORMED_PACKET := "MALFORMED_PACKET"
const CODE_UNSUPPORTED_VERSION := "UNSUPPORTED_VERSION"
const CODE_UNSUPPORTED_TYPE := "UNSUPPORTED_TYPE"
const CODE_INVALID_FIELDS := "INVALID_FIELDS"

const LOGIN_REQUEST_FIELDS := ["protocol_version", "type", "request_id", "username", "password"]
const LIST_REQUEST_FIELDS := ["protocol_version", "type", "request_id", "session_id"]
const CREATE_REQUEST_FIELDS := [
	"protocol_version", "type", "request_id", "session_id", "display_name", "archetype", "kingdom",
]
const SELECT_REQUEST_FIELDS := [
	"protocol_version", "type", "request_id", "session_id", "character_id",
]
const CHAT_SEND_FIELDS := ["protocol_version", "type", "request_id", "session_id", "message"]
const LOGIN_RESPONSE_FIELDS := [
	"protocol_version", "type", "request_id", "ok", "code", "session_id", "account_id",
]
const LIST_RESPONSE_FIELDS := [
	"protocol_version", "type", "request_id", "ok", "code", "characters",
]
const CREATE_RESPONSE_FIELDS := [
	"protocol_version", "type", "request_id", "ok", "code", "character",
]
const SELECT_RESPONSE_FIELDS := [
	"protocol_version", "type", "request_id", "ok", "code", "entity_id", "character_id",
	"map_id", "position_x", "position_y", "next_input_sequence", "next_gameplay_sequence",
	"reconnected", "gameplay_state",
]
const CHAT_EVENT_FIELDS := [
	"protocol_version", "type", "request_id", "sender_character_id", "sender_name", "map_id", "message",
]
const ERROR_RESPONSE_FIELDS := ["protocol_version", "type", "request_id", "ok", "code"]
const CHARACTER_FIELDS := ["character_id", "display_name", "archetype", "kingdom"]


static func make_login_request(request_id: int, username: String, password: String) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": LOGIN_REQUEST,
		"request_id": request_id,
		"username": username,
		"password": password,
	}


static func make_character_list_request(request_id: int, session_id: String) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHARACTER_LIST_REQUEST,
		"request_id": request_id,
		"session_id": session_id,
	}


static func make_character_create_request(
	request_id: int,
	session_id: String,
	display_name: String,
	archetype: String,
	kingdom: int
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHARACTER_CREATE_REQUEST,
		"request_id": request_id,
		"session_id": session_id,
		"display_name": display_name,
		"archetype": archetype,
		"kingdom": kingdom,
	}


static func make_character_select_request(
	request_id: int,
	session_id: String,
	character_id: int
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHARACTER_SELECT_REQUEST,
		"request_id": request_id,
		"session_id": session_id,
		"character_id": character_id,
	}


static func make_chat_send(request_id: int, session_id: String, message: String) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHAT_SEND,
		"request_id": request_id,
		"session_id": session_id,
		"message": message,
	}


static func decode_client_packet(payload: PackedByteArray) -> Dictionary:
	if payload.size() > MAX_CLIENT_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)
	var parsed := _parse_json_dictionary(payload)
	if not parsed.ok:
		return parsed
	var packet: Dictionary = parsed.value
	if not packet.has("type") or typeof(packet.type) != TYPE_STRING:
		return _failure(CODE_INVALID_FIELDS)
	if packet.type == MovementProtocolV1.MOVE_INTENT:
		if payload.size() > MovementProtocolV1.MAX_CLIENT_PACKET_BYTES:
			return _failure(CODE_PACKET_TOO_LARGE)
		return MovementProtocolV1.validate_move_intent(packet)
	if DiscreteGameplayProtocolV1.FIELDS_BY_TYPE.has(packet.type):
		if payload.size() > DiscreteGameplayProtocolV1.MAX_PACKET_BYTES:
			return _failure(CODE_PACKET_TOO_LARGE)
		return DiscreteGameplayProtocolV1.validate_command(packet)
	return validate_client_packet(packet)


static func validate_client_packet(packet: Variant) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	if not packet.has("protocol_version") or not packet.has("type"):
		return _failure(CODE_INVALID_FIELDS)
	if not _is_integer_in_range(packet.protocol_version, VERSION, VERSION):
		return _failure(CODE_UNSUPPORTED_VERSION)
	if typeof(packet.type) != TYPE_STRING:
		return _failure(CODE_INVALID_FIELDS)
	match packet.type:
		LOGIN_REQUEST:
			return _validate_login_request(packet)
		CHARACTER_LIST_REQUEST:
			return _validate_list_request(packet)
		CHARACTER_CREATE_REQUEST:
			return _validate_create_request(packet)
		CHARACTER_SELECT_REQUEST:
			return _validate_select_request(packet)
		CHAT_SEND:
			return _validate_chat_send(packet)
		MovementProtocolV1.MOVE_INTENT:
			return MovementProtocolV1.validate_move_intent(packet)
		DiscreteGameplayProtocolV1.SELECT_TARGET, DiscreteGameplayProtocolV1.ATTACK, DiscreteGameplayProtocolV1.PICKUP_DROP, DiscreteGameplayProtocolV1.USE_ITEM, DiscreteGameplayProtocolV1.EQUIP_ITEM, DiscreteGameplayProtocolV1.UNEQUIP_ITEM, DiscreteGameplayProtocolV1.SHOP_BUY, DiscreteGameplayProtocolV1.QUEST_INTERACT, DiscreteGameplayProtocolV1.TRAVEL:
			return DiscreteGameplayProtocolV1.validate_command(packet)
		_:
			return _failure(CODE_UNSUPPORTED_TYPE)


static func validate_server_packet(packet: Variant) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY:
		return _failure(CODE_MALFORMED_PACKET)
	if not packet.has("protocol_version") or not packet.has("type"):
		return _failure(CODE_INVALID_FIELDS)
	if not _is_integer_in_range(packet.protocol_version, VERSION, VERSION):
		return _failure(CODE_UNSUPPORTED_VERSION)
	if typeof(packet.type) != TYPE_STRING:
		return _failure(CODE_INVALID_FIELDS)
	match packet.type:
		LOGIN_RESPONSE:
			return _validate_login_response(packet)
		CHARACTER_LIST_RESPONSE:
			return _validate_list_response(packet)
		CHARACTER_CREATE_RESPONSE:
			return _validate_create_response(packet)
		CHARACTER_SELECT_RESPONSE:
			return _validate_select_response(packet)
		CHAT_EVENT:
			return _validate_chat_event(packet)
		COMMAND_ERROR:
			return _validate_error_response(packet)
		MovementProtocolV1.WORLD_SNAPSHOT:
			return MovementProtocolV1.validate_snapshot(packet)
		DiscreteGameplayProtocolV1.GAMEPLAY_COMMAND_RESPONSE:
			return DiscreteGameplayProtocolV1.validate_command_response(packet)
		DiscreteGameplayProtocolV1.GAMEPLAY_SNAPSHOT:
			return DiscreteGameplayProtocolV1.validate_gameplay_snapshot(packet)
		_:
			return _failure(CODE_UNSUPPORTED_TYPE)


static func decode_server_packet(payload: PackedByteArray) -> Dictionary:
	if (
		payload.size() >= WIRE_GZIP_HEADER_BYTES
		and payload.slice(0, 4) == _wire_magic()
	):
		var declared := payload.decode_u32(4)
		if declared <= 0 or declared > MAX_SERVER_PACKET_BYTES:
			return _failure(CODE_PACKET_TOO_LARGE)
		var inflated := payload.slice(WIRE_GZIP_HEADER_BYTES).decompress(
			declared, FileAccess.COMPRESSION_GZIP
		)
		if inflated.size() != declared:
			return _failure(CODE_MALFORMED_PACKET)
		payload = inflated
	if payload.size() > MAX_SERVER_PACKET_BYTES:
		return _failure(CODE_PACKET_TOO_LARGE)
	var parsed := _parse_json_dictionary(payload)
	if not parsed.ok:
		return parsed
	return validate_server_packet(parsed.value)


static func compress_wire_payload(payload: PackedByteArray) -> PackedByteArray:
	if payload.size() <= WIRE_COMPRESS_THRESHOLD_BYTES:
		return payload
	var compressed := payload.compress(FileAccess.COMPRESSION_GZIP)
	if (
		compressed.is_empty()
		or compressed.size() + WIRE_GZIP_HEADER_BYTES >= payload.size()
	):
		return payload
	var wire := _wire_magic()
	wire.resize(WIRE_GZIP_HEADER_BYTES)
	wire.encode_u32(4, payload.size())
	wire.append_array(compressed)
	return wire


static func encode_client_packet(packet: Dictionary) -> Dictionary:
	var validation := validate_client_packet(packet)
	if not validation.ok:
		return validation
	var byte_limit := (
		MovementProtocolV1.MAX_CLIENT_PACKET_BYTES
		if packet.type == MovementProtocolV1.MOVE_INTENT
		else DiscreteGameplayProtocolV1.MAX_PACKET_BYTES
		if DiscreteGameplayProtocolV1.FIELDS_BY_TYPE.has(packet.type)
		else MAX_CLIENT_PACKET_BYTES
	)
	return _encode(validation.value, byte_limit)


static func encode_server_packet(packet: Dictionary) -> Dictionary:
	var validation := validate_server_packet(packet)
	if not validation.ok:
		return validation
	return _encode(validation.value, MAX_SERVER_PACKET_BYTES)


static func make_login_response(
	request_id: int,
	ok: bool,
	code: String,
	session_id: String = "",
	account_id: int = 0
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": LOGIN_RESPONSE,
		"request_id": request_id,
		"ok": ok,
		"code": code,
		"session_id": session_id,
		"account_id": account_id,
	}


static func make_list_response(
	request_id: int,
	ok: bool,
	code: String,
	characters: Array = []
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHARACTER_LIST_RESPONSE,
		"request_id": request_id,
		"ok": ok,
		"code": code,
		"characters": characters,
	}


static func make_create_response(
	request_id: int,
	ok: bool,
	code: String,
	character: Dictionary = {}
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHARACTER_CREATE_RESPONSE,
		"request_id": request_id,
		"ok": ok,
		"code": code,
		"character": character,
	}


static func make_select_response(
	request_id: int,
	ok: bool,
	code: String,
	selection: Dictionary = {}
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHARACTER_SELECT_RESPONSE,
		"request_id": request_id,
		"ok": ok,
		"code": code,
		"entity_id": int(selection.get("entity_id", 0)),
		"character_id": int(selection.get("character_id", 0)),
		"map_id": int(selection.get("map_id", 0)),
		"position_x": int(selection.get("position_x", 0)),
		"position_y": int(selection.get("position_y", 0)),
		"next_input_sequence": int(selection.get("next_input_sequence", 0)),
		"next_gameplay_sequence": int(selection.get("next_gameplay_sequence", 0)),
		"reconnected": bool(selection.get("reconnected", false)),
		"gameplay_state": selection.get("gameplay_state", {}).duplicate(true),
	}


static func make_chat_event(
	request_id: int,
	sender_character_id: int,
	sender_name: String,
	map_id: int,
	message: String
) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": CHAT_EVENT,
		"request_id": request_id,
		"sender_character_id": sender_character_id,
		"sender_name": sender_name,
		"map_id": map_id,
		"message": message,
	}


static func make_command_error(request_id: int, code: String) -> Dictionary:
	return {
		"protocol_version": VERSION,
		"type": COMMAND_ERROR,
		"request_id": request_id,
		"ok": false,
		"code": code,
	}


static func validate_character_summary(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY or not _has_exact_fields(value, CHARACTER_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	if not _is_integer_in_range(value.character_id, 1, MovementProtocolV1.MAX_SEQUENCE):
		return _failure(CODE_INVALID_FIELDS)
	if not is_valid_display_name(value.display_name):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(value.archetype) != TYPE_STRING or value.archetype not in SUPPORTED_ARCHETYPES:
		return _failure(CODE_INVALID_FIELDS)
	if not _is_integer_in_range(value.kingdom, 1, 3) or int(value.kingdom) not in SUPPORTED_KINGDOMS:
		return _failure(CODE_INVALID_FIELDS)
	return _success({
		"character_id": int(value.character_id),
		"display_name": value.display_name,
		"archetype": value.archetype,
		"kingdom": int(value.kingdom),
	})


static func is_valid_username(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var size: int = String(value).to_utf8_buffer().size()
	if size < MIN_USERNAME_BYTES or size > MAX_USERNAME_BYTES:
		return false
	for index in range(String(value).length()):
		var codepoint: int = String(value).unicode_at(index)
		var alpha: bool = (codepoint >= 65 and codepoint <= 90) or (codepoint >= 97 and codepoint <= 122)
		var digit: bool = codepoint >= 48 and codepoint <= 57
		if not alpha and not digit and codepoint not in [45, 95]:
			return false
	return true


static func is_valid_password(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var size: int = String(value).to_utf8_buffer().size()
	if size < MIN_PASSWORD_BYTES or size > MAX_PASSWORD_BYTES:
		return false
	for index in range(String(value).length()):
		if String(value).unicode_at(index) in [0, 10, 13]:
			return false
	return true


static func is_valid_display_name(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var size: int = String(value).to_utf8_buffer().size()
	if size < MIN_DISPLAY_NAME_BYTES or size > MAX_DISPLAY_NAME_BYTES:
		return false
	for index in range(String(value).length()):
		var codepoint: int = String(value).unicode_at(index)
		var alpha: bool = (codepoint >= 65 and codepoint <= 90) or (codepoint >= 97 and codepoint <= 122)
		var digit: bool = codepoint >= 48 and codepoint <= 57
		if not alpha and not digit and codepoint != 95:
			return false
	return true


static func is_valid_chat_message(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var message: String = value
	var byte_size := message.to_utf8_buffer().size()
	if (
		message.is_empty() or message.length() > MAX_CHAT_CHARACTERS
		or byte_size < 1 or byte_size > MAX_CHAT_MESSAGE_BYTES
		or message.strip_edges().is_empty()
	):
		return false
	for index in range(message.length()):
		var codepoint := message.unicode_at(index)
		if codepoint in [0, 10, 13] or codepoint < 32 or codepoint == 127:
			return false
	return true


static func is_valid_code(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var size: int = String(value).to_utf8_buffer().size()
	if size < 1 or size > MAX_CODE_BYTES:
		return false
	for index in range(String(value).length()):
		var codepoint: int = String(value).unicode_at(index)
		if not ((codepoint >= 65 and codepoint <= 90) or codepoint == 95 or (codepoint >= 48 and codepoint <= 57)):
			return false
	return true


static func _validate_login_request(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, LOGIN_REQUEST_FIELDS) or not _valid_request_header(packet, LOGIN_REQUEST):
		return _failure(CODE_INVALID_FIELDS)
	if not is_valid_username(packet.username) or not is_valid_password(packet.password):
		return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _validate_list_request(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, LIST_REQUEST_FIELDS) or not _valid_request_header(packet, CHARACTER_LIST_REQUEST):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.session_id) != TYPE_STRING or not MovementProtocolV1.is_valid_session_id(packet.session_id):
		return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _validate_create_request(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, CREATE_REQUEST_FIELDS) or not _valid_request_header(packet, CHARACTER_CREATE_REQUEST):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.session_id) != TYPE_STRING or not MovementProtocolV1.is_valid_session_id(packet.session_id):
		return _failure(CODE_INVALID_FIELDS)
	if not is_valid_display_name(packet.display_name):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.archetype) != TYPE_STRING or packet.archetype not in SUPPORTED_ARCHETYPES:
		return _failure(CODE_INVALID_FIELDS)
	if not _is_integer_in_range(packet.kingdom, 1, 3) or int(packet.kingdom) not in SUPPORTED_KINGDOMS:
		return _failure(CODE_INVALID_FIELDS)
	var normalized := packet.duplicate(true)
	normalized.kingdom = int(packet.kingdom)
	return _success(normalized)


static func _validate_select_request(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, SELECT_REQUEST_FIELDS) or not _valid_request_header(packet, CHARACTER_SELECT_REQUEST):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.session_id) != TYPE_STRING or not MovementProtocolV1.is_valid_session_id(packet.session_id):
		return _failure(CODE_INVALID_FIELDS)
	if not _is_integer_in_range(packet.character_id, 1, MovementProtocolV1.MAX_SEQUENCE):
		return _failure(CODE_INVALID_FIELDS)
	var normalized := packet.duplicate(true)
	normalized.character_id = int(packet.character_id)
	return _success(normalized)


static func _validate_chat_send(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, CHAT_SEND_FIELDS) or not _valid_request_header(packet, CHAT_SEND):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.session_id) != TYPE_STRING or not MovementProtocolV1.is_valid_session_id(packet.session_id):
		return _failure(CODE_INVALID_FIELDS)
	if not is_valid_chat_message(packet.message):
		return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _validate_login_response(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, LOGIN_RESPONSE_FIELDS) or not _valid_response_header(packet, LOGIN_RESPONSE):
		return _failure(CODE_INVALID_FIELDS)
	if packet.ok:
		if not MovementProtocolV1.is_valid_session_id(packet.session_id):
			return _failure(CODE_INVALID_FIELDS)
		if not _is_integer_in_range(packet.account_id, 1, MovementProtocolV1.MAX_SEQUENCE):
			return _failure(CODE_INVALID_FIELDS)
	else:
		if packet.session_id != "" or not _is_integer_in_range(packet.account_id, 0, 0):
			return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _validate_list_response(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, LIST_RESPONSE_FIELDS) or not _valid_response_header(packet, CHARACTER_LIST_RESPONSE):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.characters) != TYPE_ARRAY or packet.characters.size() > MAX_CHARACTERS_PER_ACCOUNT:
		return _failure(CODE_INVALID_FIELDS)
	if not packet.ok and not packet.characters.is_empty():
		return _failure(CODE_INVALID_FIELDS)
	var normalized: Array[Dictionary] = []
	for character in packet.characters:
		var result := validate_character_summary(character)
		if not result.ok:
			return result
		normalized.append(result.value)
	var copy := packet.duplicate(true)
	copy.characters = normalized
	return _success(copy)


static func _validate_create_response(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, CREATE_RESPONSE_FIELDS) or not _valid_response_header(packet, CHARACTER_CREATE_RESPONSE):
		return _failure(CODE_INVALID_FIELDS)
	if packet.ok:
		var result := validate_character_summary(packet.character)
		if not result.ok:
			return result
	else:
		if typeof(packet.character) != TYPE_DICTIONARY or not packet.character.is_empty():
			return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _validate_select_response(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, SELECT_RESPONSE_FIELDS) or not _valid_response_header(packet, CHARACTER_SELECT_RESPONSE):
		return _failure(CODE_INVALID_FIELDS)
	if typeof(packet.reconnected) != TYPE_BOOL:
		return _failure(CODE_INVALID_FIELDS)
	if packet.ok:
		for field in ["entity_id", "character_id", "map_id", "next_input_sequence"]:
			if not _is_integer_in_range(packet[field], 1, MovementProtocolV1.MAX_SEQUENCE):
				return _failure(CODE_INVALID_FIELDS)
		if not _is_integer_in_range(packet.next_gameplay_sequence, 0, MovementProtocolV1.MAX_SEQUENCE):
			return _failure(CODE_INVALID_FIELDS)
		if int(packet.map_id) not in MovementProtocolV1.CITY_MAP_IDS:
			return _failure(CODE_INVALID_FIELDS)
		for field in ["position_x", "position_y"]:
			if not _is_integer_in_range(packet[field], -MovementProtocolV1.MAX_COORDINATE, MovementProtocolV1.MAX_COORDINATE):
				return _failure(CODE_INVALID_FIELDS)
		var gameplay_result := DiscreteGameplayProtocolV1.validate_local_state(packet.gameplay_state)
		if not gameplay_result.ok:
			return gameplay_result
		if (
			gameplay_result.value.character_id != int(packet.character_id)
			or gameplay_result.value.map_id != int(packet.map_id)
			or gameplay_result.value.next_gameplay_sequence != int(packet.next_gameplay_sequence)
		):
			return _failure(CODE_INVALID_FIELDS)
		var normalized := packet.duplicate(true)
		normalized.gameplay_state = gameplay_result.value
		return _success(normalized)
	else:
		for field in ["entity_id", "character_id", "map_id", "position_x", "position_y", "next_input_sequence", "next_gameplay_sequence"]:
			if not _is_integer_in_range(packet[field], 0, 0):
				return _failure(CODE_INVALID_FIELDS)
		if packet.reconnected or typeof(packet.gameplay_state) != TYPE_DICTIONARY or not packet.gameplay_state.is_empty():
			return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _validate_chat_event(packet: Dictionary) -> Dictionary:
	if typeof(packet) != TYPE_DICTIONARY or not _has_exact_fields(packet, CHAT_EVENT_FIELDS):
		return _failure(CODE_INVALID_FIELDS)
	if (
		not _is_integer_in_range(packet.protocol_version, VERSION, VERSION)
		or typeof(packet.type) != TYPE_STRING or packet.type != CHAT_EVENT
		or not _is_integer_in_range(packet.request_id, 1, MAX_REQUEST_ID)
		or not _is_integer_in_range(packet.sender_character_id, 1, MAX_REQUEST_ID)
		or not is_valid_display_name(packet.sender_name)
		or not _is_integer_in_range(packet.map_id, 1, MAX_REQUEST_ID)
		or int(packet.map_id) not in MovementProtocolV1.CITY_MAP_IDS
		or not is_valid_chat_message(packet.message)
	):
		return _failure(CODE_INVALID_FIELDS)
	return _success({
		"protocol_version": VERSION,
		"type": CHAT_EVENT,
		"request_id": int(packet.request_id),
		"sender_character_id": int(packet.sender_character_id),
		"sender_name": packet.sender_name,
		"map_id": int(packet.map_id),
		"message": packet.message,
	})


static func _validate_error_response(packet: Dictionary) -> Dictionary:
	if not _has_exact_fields(packet, ERROR_RESPONSE_FIELDS) or not _valid_response_header(packet, COMMAND_ERROR):
		return _failure(CODE_INVALID_FIELDS)
	if packet.ok:
		return _failure(CODE_INVALID_FIELDS)
	return _success(packet.duplicate(true))


static func _valid_request_header(packet: Dictionary, expected_type: String) -> bool:
	return (
		_is_integer_in_range(packet.protocol_version, VERSION, VERSION)
		and typeof(packet.type) == TYPE_STRING
		and packet.type == expected_type
		and _is_integer_in_range(packet.request_id, 1, MAX_REQUEST_ID)
	)


static func _valid_response_header(packet: Dictionary, expected_type: String) -> bool:
	return (
		_is_integer_in_range(packet.protocol_version, VERSION, VERSION)
		and typeof(packet.type) == TYPE_STRING
		and packet.type == expected_type
		and _is_integer_in_range(packet.request_id, 0, MAX_REQUEST_ID)
		and typeof(packet.ok) == TYPE_BOOL
		and is_valid_code(packet.code)
		and ((packet.ok and packet.code == CODE_OK) or (not packet.ok and packet.code != CODE_OK))
	)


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


static func _is_integer_in_range(value: Variant, minimum: int, maximum: int) -> bool:
	if typeof(value) == TYPE_INT:
		return value >= minimum and value <= maximum
	if typeof(value) == TYPE_FLOAT and is_finite(value) and value == floor(value):
		return value >= minimum and value <= maximum
	return false


static func _has_exact_fields(packet: Dictionary, fields: Array) -> bool:
	if packet.size() != fields.size():
		return false
	for field in fields:
		if not packet.has(field):
			return false
	return true


static func _success(value: Variant = null) -> Dictionary:
	return {"ok": true, "code": CODE_OK, "value": value}


static func _failure(code: String) -> Dictionary:
	return {"ok": false, "code": code, "value": null}
