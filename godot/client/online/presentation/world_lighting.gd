extends RefCounted

## Iluminación estándar del mundo online: sol cálido con sombras en 4 splits,
## cielo procedural, ambiente desde el cielo, niebla de distancia y tonemap
## filmic. Un solo builder para el runtime real y los sandboxes (antes cada uno
## duplicaba un fondo plano sin cielo). Todo soportado por gl_compatibility.


static func add_to(parent: Node) -> Dictionary:
	var sunlight := DirectionalLight3D.new()
	sunlight.name = "Sun"
	sunlight.rotation_degrees = Vector3(-48.0, -30.0, 0.0)
	sunlight.light_energy = 1.35
	sunlight.light_color = Color(1.0, 0.96, 0.88)
	sunlight.shadow_enabled = true
	sunlight.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sunlight.directional_shadow_max_distance = 180.0
	sunlight.shadow_blur = 1.6
	sunlight.directional_shadow_split_1 = 0.06
	sunlight.directional_shadow_split_2 = 0.18
	sunlight.directional_shadow_split_3 = 0.45
	parent.add_child(sunlight)

	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.23, 0.42, 0.72)
	sky_material.sky_horizon_color = Color(0.74, 0.82, 0.92)
	sky_material.ground_bottom_color = Color(0.22, 0.24, 0.22)
	sky_material.ground_horizon_color = Color(0.70, 0.76, 0.82)
	sky_material.sun_angle_max = 28.0
	sky_material.sun_curve = 0.12
	var sky := Sky.new()
	sky.sky_material = sky_material
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = 0.85
	environment.ambient_light_sky_contribution = 0.9
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 6.0
	# Niebla de distancia sutil en el tono del horizonte (profundidad tipo Metin2).
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.72, 0.79, 0.88)
	environment.fog_density = 0.0035
	environment.fog_sky_affect = 0.12
	world_environment.environment = environment
	parent.add_child(world_environment)
	return {"sunlight": sunlight, "environment": environment}
