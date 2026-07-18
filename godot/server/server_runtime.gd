extends Node


func _init() -> void:
	name = "ServerRuntime"


func start() -> int:
	print("METIN2_RUNTIME role=server headless=%s" % [DisplayServer.get_name() == "headless"])
	return OK
