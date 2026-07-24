extends Node

const OnlineClientRoot = preload("res://client/online/online_client_root.gd")
const WorldLighting = preload("res://client/online/presentation/world_lighting.gd")
const MockOnlineClientTransport = preload(
	"res://client/online/transport/mock_online_transport.gd"
)


func _ready() -> void:
	_build_environment()
	var client := OnlineClientRoot.new()
	client.name = "OnlineClientRoot"
	client.configure(
		MockOnlineClientTransport.new(),
		ProjectSettings.globalize_path("res://../generated/maps"),
		true,
		true,
		true,
	)
	add_child(client)
	_build_mock_notice()
	print(
		"METIN2_ONLINE_SANDBOX_READY transport=explicit_mock " +
		"credentials=alpha_test/alpha-pass-01 assets=converted_or_explicit_placeholder"
	)


func _build_environment() -> void:
	# Iluminación estándar compartida (sol+cielo+niebla+tonemap): WorldLighting.
	WorldLighting.add_to(self)


func _build_mock_notice() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var notice := Label.new()
	notice.position = Vector2(18.0, 694.0)
	notice.text = (
		"SANDBOX DE INTEGRACIÓN · transporte mock explícito; " +
		"el ejecutable normal usa ENet; este doble no acredita servidor/persistencia"
	)
	notice.modulate = Color(1.0, 0.76, 0.30)
	layer.add_child(notice)
