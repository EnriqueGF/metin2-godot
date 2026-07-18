shader_type spatial;
render_mode cull_back;

// Splat canónico Metin2: tile_indices trae el índice de textura por texel de
// 1 m (0 = vacío/eraser, 1..N = textureset, >N = vacío). El color final mezcla
// bilinealmente los 4 texels vecinos y multiplica el shadowmap horneado.

uniform sampler2DArray albedo_textures : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tile_indices : filter_nearest, repeat_disable;
uniform sampler2D shadow_map : source_color, filter_linear, repeat_disable;
uniform vec2 map_size_meters = vec2(1024.0, 1280.0);
uniform int texture_count = 0;
uniform float uv_scales[33];
uniform float shadow_strength = 1.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec3 layer_color(int layer_index, vec2 source_pos) {
	if (layer_index <= 0 || layer_index > texture_count) {
		return vec3(0.16, 0.20, 0.12);
	}
	float scale_meters = max(uv_scales[layer_index], 0.0001);
	vec2 uv = source_pos / scale_meters;
	return texture(albedo_textures, vec3(uv, float(layer_index - 1))).rgb;
}

void fragment() {
	// Texel splat: x fuente = world_x + w/2 ; y fuente = h/2 - world_z.
	vec2 source_pos = vec2(
		world_pos.x + map_size_meters.x * 0.5,
		map_size_meters.y * 0.5 - world_pos.z
	);
	vec2 shifted = source_pos - 0.5;
	vec2 base = floor(shifted);
	vec2 blend = fract(shifted);
	vec3 color = vec3(0.0);
	for (int offset_y = 0; offset_y < 2; offset_y++) {
		for (int offset_x = 0; offset_x < 2; offset_x++) {
			vec2 texel = clamp(
				base + vec2(float(offset_x), float(offset_y)),
				vec2(0.0),
				map_size_meters - 1.0
			);
			int layer_index = int(
				texelFetch(tile_indices, ivec2(texel), 0).r * 255.0 + 0.5
			);
			float weight = (offset_x == 0 ? 1.0 - blend.x : blend.x)
				* (offset_y == 0 ? 1.0 - blend.y : blend.y);
			color += weight * layer_color(layer_index, source_pos);
		}
	}
	vec3 shadow = texture(shadow_map, source_pos / map_size_meters).rgb;
	ALBEDO = color * mix(vec3(1.0), shadow, shadow_strength);
	ROUGHNESS = 0.95;
	METALLIC = 0.0;
}
