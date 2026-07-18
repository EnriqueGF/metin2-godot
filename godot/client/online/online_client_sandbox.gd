extends Node

const OnlineClientRoot = preload("res://client/online/online_client_root.gd")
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
	var sunlight := DirectionalLight3D.new()
	sunlight.rotation_degrees = Vector3(-52.0, -28.0, 0.0)
	sunlight.light_energy = 1.25
	sunlight.shadow_enabled = true
	add_child(sunlight)
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.10, 0.16, 0.24)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.62, 0.72, 0.86)
	environment.ambient_light_energy = 0.65
	world_environment.environment = environment
	add_child(world_environment)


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
