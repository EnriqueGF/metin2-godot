class_name OnlineClientTransport
extends RefCounted

## Interfaz inyectable compartida por ENet y el doble explícito del sandbox.
## Ningún transporte decide estado de juego: solo correlaciona y valida wire.

signal response_received(request_id: int, command: String, response: Dictionary)
signal snapshot_received(snapshot: Dictionary)
signal gameplay_snapshot_received(snapshot: Dictionary)
signal chat_event_received(event: Dictionary)
signal disconnected(reason: String)


func submit_request(_command: String, _payload: Dictionary) -> int:
	push_error("OnlineClientTransport.submit_request must be implemented")
	return -1


func pump() -> void:
	pass


func close() -> void:
	disconnected.emit("transport_closed")
