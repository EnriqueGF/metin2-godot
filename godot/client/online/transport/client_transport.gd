class_name OnlineClientTransport
extends RefCounted

## Interfaz inyectable. Una implementación ENet futura debe conservar estas
## señales; este módulo no abre sockets ni decide estado autoritativo.

signal response_received(request_id: int, command: String, response: Dictionary)
signal snapshot_received(snapshot: Dictionary)
signal disconnected(reason: String)


func submit_request(_command: String, _payload: Dictionary) -> int:
	push_error("OnlineClientTransport.submit_request must be implemented")
	return -1


func close() -> void:
	disconnected.emit("transport_closed")
