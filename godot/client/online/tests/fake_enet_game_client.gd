class_name FakeEnetGameClient
extends RefCounted

var connected := true
var connection_failed := false
var server_disconnected := false
var session_id := ""
var selected_character_id := 0
var next_input_sequence := 0
var sent_calls: Array[Dictionary] = []
var inbox: Array[Dictionary] = []
var _next_wire_request_id := 1


func connect_to_server(host: String, port: int) -> int:
	sent_calls.append({"method": "connect", "host": host, "port": port})
	return OK if not host.is_empty() and port > 0 else ERR_INVALID_PARAMETER


func pump() -> void:
	pass


func send_login(username: String, password: String) -> Dictionary:
	return _record_request("login", {"username": username, "password": password})


func send_character_list() -> Dictionary:
	return _record_request("list", {})


func send_character_create(
	display_name: String,
	archetype: String,
	kingdom: int
) -> Dictionary:
	return _record_request("create", {
		"display_name": display_name,
		"archetype": archetype,
		"kingdom": kingdom,
	})


func send_character_select(character_id: int) -> Dictionary:
	return _record_request("select", {"character_id": character_id})


func send_move(axis_x: int, axis_y: int) -> Dictionary:
	sent_calls.append({"method": "move", "axis_x": axis_x, "axis_y": axis_y})
	return {"ok": true, "code": "OK", "request_id": 0}


func send_gameplay(command: Dictionary) -> Dictionary:
	var result := _record_request("gameplay", {"command": command.duplicate(true)})
	var index := sent_calls.size() - 1
	sent_calls[index]["command"]["request_id"] = int(result.request_id)
	return result


func send_chat(message: String) -> Dictionary:
	return _record_request("chat", {"message": message})


func take_next_packet() -> Dictionary:
	if inbox.is_empty():
		return {}
	return inbox.pop_front()


func queue_packet(packet: Dictionary) -> void:
	inbox.append(packet.duplicate(true))


func close() -> void:
	connected = false


func last_call(method: String = "") -> Dictionary:
	for index in range(sent_calls.size() - 1, -1, -1):
		if method.is_empty() or str(sent_calls[index].method) == method:
			return sent_calls[index]
	return {}


func _record_request(method: String, fields: Dictionary) -> Dictionary:
	var request_id := _next_wire_request_id
	_next_wire_request_id += 1
	var call := {"method": method, "request_id": request_id}
	for field: Variant in fields:
		call[field] = fields[field]
	sent_calls.append(call)
	return {"ok": true, "code": "OK", "request_id": request_id}
