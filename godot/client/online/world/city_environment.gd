class_name CityEnvironment
extends RefCounted

## Aplica el entorno canónico por mapa (.msenv convertido por
## convert_city_terrain_layers.py) a los nodos de entorno existentes:
## luz direccional, ambiente, niebla y cielo con horizonte de niebla.

const SOURCE_UNITS_PER_METER := 100.0


static func load_data(content_root: String, map_name: String) -> Dictionary:
	var path := content_root.path_join(map_name).path_join(
		"terrain_layers/terrain_layers.json"
	)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var environment_record: Dictionary = parsed.get("environment", {})
	var data: Variant = environment_record.get("data", {})
	return data if typeof(data) == TYPE_DICTIONARY else {}


static func apply(
	environment: Environment,
	sunlight: DirectionalLight3D,
	data: Dictionary,
) -> bool:
	if environment == null or data.is_empty():
		return false
	var fog: Dictionary = data.get("Fog", {})
	var fog_color := _color(fog.get("Color"), Color(0.85, 0.90, 1.0))
	if _enabled(fog.get("Enable")):
		environment.fog_enabled = true
		environment.fog_mode = Environment.FOG_MODE_DEPTH
		environment.fog_depth_begin = _meters(fog.get("NearDistance"), 50.0)
		environment.fog_depth_end = _meters(fog.get("FarDistance"), 200.0)
		environment.fog_light_color = fog_color
		environment.fog_sun_scatter = 0.08

	var material: Dictionary = data.get("Material", {})
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = _color(
		material.get("Ambient"), Color(0.6, 0.6, 0.62)
	)
	environment.ambient_light_energy = 0.9

	environment.background_mode = Environment.BG_SKY
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_horizon_color = fog_color
	sky_material.ground_horizon_color = fog_color
	sky_material.sky_top_color = _sky_top_color(data, fog_color)
	sky_material.ground_bottom_color = fog_color.darkened(0.35)
	var sky := Sky.new()
	sky.sky_material = sky_material
	environment.sky = sky

	if sunlight != null:
		var light: Dictionary = data.get("DirectionalLight", {})
		var direction_raw: Variant = light.get("Direction")
		if typeof(direction_raw) == TYPE_ARRAY and direction_raw.size() == 3:
			# Dirección fuente (x, y, z) con Z-up → Godot (x, z, -y). El vector
			# canónico apunta desde la luz hacia la escena.
			var godot_direction := Vector3(
				float(direction_raw[0]),
				float(direction_raw[2]),
				-float(direction_raw[1]),
			)
			if godot_direction.length_squared() > 0.0001:
				godot_direction = godot_direction.normalized()
				if absf(godot_direction.y) > 0.999:
					godot_direction.x = 0.001
				sunlight.basis = Basis.looking_at(godot_direction, Vector3.UP)
		var background: Dictionary = light.get("Background", {})
		sunlight.light_color = _color(
			background.get("Diffuse"), Color(1.0, 0.97, 0.97)
		)
	return true


static func _sky_top_color(data: Dictionary, fallback: Color) -> Color:
	# Cénit canónico: primera banda de List Gradient del SkyBox (.msenv).
	var skybox: Dictionary = data.get("SkyBox", {})
	var gradient: Variant = skybox.get("Gradient", [])
	if typeof(gradient) == TYPE_ARRAY and gradient.size() >= 1:
		var top_row: Variant = gradient[0]
		if typeof(top_row) == TYPE_ARRAY and top_row.size() >= 3:
			return Color(
				float(top_row[0]), float(top_row[1]), float(top_row[2])
			)
	return Color(
		clampf(fallback.r * 0.45, 0.0, 1.0),
		clampf(fallback.g * 0.62, 0.0, 1.0),
		clampf(minf(fallback.b * 1.05, 1.0), 0.0, 1.0)
	)


static func _color(value: Variant, fallback: Color) -> Color:
	if typeof(value) == TYPE_ARRAY and value.size() >= 3:
		return Color(float(value[0]), float(value[1]), float(value[2]))
	return fallback


static func _meters(value: Variant, fallback: float) -> float:
	if typeof(value) == TYPE_ARRAY and value.size() >= 1:
		return maxf(1.0, float(value[0]) / SOURCE_UNITS_PER_METER)
	return fallback


static func _enabled(value: Variant) -> bool:
	return typeof(value) == TYPE_ARRAY and value.size() >= 1 and float(value[0]) > 0.5
