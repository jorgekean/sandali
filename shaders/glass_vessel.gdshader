shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;

uniform vec3 glass_tint : source_color = vec3(0.93, 0.97, 1.0);
uniform vec3 edge_tint : source_color = vec3(0.76, 0.86, 0.92);
uniform float ior : hint_range(1.0, 2.0) = 1.52;
uniform float refraction_strength : hint_range(0.0, 0.08) = 0.028;
uniform float dispersion : hint_range(0.0, 0.015) = 0.004;
uniform float bevel_opacity : hint_range(0.0, 1.0) = 0.62;
uniform float specular_boost : hint_range(0.0, 2.5) = 1.25;
uniform vec2 tilt_offset = vec2(0.0, 0.0);

varying float v_edge_x;
varying float v_wall_ratio;
varying vec3 v_world_pos;

void vertex() {
	v_edge_x = abs(UV.x);      // 0 at screen center, 1 at curved side bevel
	v_wall_ratio = UV.y;       // thick blown-glass ratio (highest around pinched neck)
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 n_view = normalize(NORMAL);
	float ndotv = clamp(abs(dot(n_view, VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 3.2);

	// Thickness mask: strong at curved left/right screen bevels and central pinched neck
	float side_bevel = smoothstep(0.68, 0.99, v_edge_x);
	float neck_pinch = smoothstep(0.08, 0.46, v_wall_ratio) * exp(-v_world_pos.y * v_world_pos.y * 5.0);
	float thickness = clamp(max(side_bevel * 0.95, neck_pinch * 1.15), 0.0, 1.0);

	// Screen-space refraction with subtle chromatic dispersion at thick glass regions
	float refract_scale = refraction_strength * (ior - 1.0) * (0.22 + 1.35 * thickness + 0.65 * fresnel);
	vec2 ref_offset = n_view.xy * refract_scale;
	vec2 disp_offset = ref_offset * (dispersion * 45.0 * (0.3 + thickness));

	vec2 uv_r = clamp(SCREEN_UV - ref_offset - disp_offset, vec2(0.001), vec2(0.999));
	vec2 uv_g = clamp(SCREEN_UV - ref_offset, vec2(0.001), vec2(0.999));
	vec2 uv_b = clamp(SCREEN_UV - ref_offset + disp_offset, vec2(0.001), vec2(0.999));

	vec3 refracted = vec3(
		texture(screen_texture, uv_r).r,
		texture(screen_texture, uv_g).g,
		texture(screen_texture, uv_b).b
	);

	// Subtle internal absorption tint in thick glass walls & neck
	vec3 absorbed = mix(refracted * glass_tint, refracted * edge_tint, thickness * 0.55);

	// Crisp studio softbox reflections along curved side bevels and neck curvature
	vec3 light_a = normalize(vec3(-0.62 + tilt_offset.x * 0.3, 0.52, 0.58));
	vec3 light_b = normalize(vec3(0.68 - tilt_offset.x * 0.25, -0.18, 0.71));
	vec3 h_a = normalize(light_a + VIEW);
	vec3 h_b = normalize(light_b + VIEW);
	float spec_a = pow(max(dot(n_view, h_a), 0.0), 140.0) * 1.35;
	float spec_b = pow(max(dot(n_view, h_b), 0.0), 90.0) * 0.75;
	// Vertical studio strip highlight hugging the curved glass bevel
	float strip_hl = smoothstep(0.82, 0.95, v_edge_x) * smoothstep(0.995, 0.93, v_edge_x) * (0.35 + 0.65 * fresnel);

	vec3 reflection_col = mix(edge_tint, vec3(1.0), 0.72) * ((spec_a + spec_b) * specular_boost + strip_hl * 0.65 + fresnel * 0.32);

	// Center of front pane stays crystal clear; bevels & neck show thick glass optics
	float visibility = clamp(fresnel * 0.78 + thickness * bevel_opacity + (spec_a + spec_b) * 0.55, 0.04, 0.96);

	ALBEDO = absorbed;
	EMISSION = reflection_col * (0.45 + 0.55 * thickness);
	ROUGHNESS = 0.03;
	METALLIC = 0.0;
	SPECULAR = 0.95;
	ALPHA = visibility;
}
