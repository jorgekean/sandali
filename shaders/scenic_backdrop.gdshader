shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

// Background mode: 1 = Grass, 2 = Mountain, 3 = Beach, 4 = Rain/Dim
uniform int bg_mode = 1;
// Set true when the phone is physically held upside down so the scenic photo stays upright in the real world.
uniform bool flip_180 = false;
uniform sampler2D tex_grass : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D tex_mountain : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D tex_beach : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D tex_rain : source_color, filter_linear_mipmap, repeat_disable;

uniform float glass_blur_amount : hint_range(0.0, 0.02) = 0.0024;
uniform float glass_brightness : hint_range(0.3, 1.2) = 0.88;
uniform float outside_brightness : hint_range(0.3, 1.2) = 0.98;

// Vessel silhouette constants matching hourglass_geometry.gd (projected from z = -0.56 to z = 0)
uniform float vessel_half_height = 0.89;
uniform float vessel_bulb_radius = 0.505;
uniform float vessel_neck_radius = 0.092;
uniform float proj_to_glass = 0.7956; // cam_z / (cam_z - backdrop_z) = 2.18 / 2.74

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float vessel_outer_radius(float y) {
	float t = clamp(abs(y) / vessel_half_height, 0.0, 1.0);
	float u = min(t / 0.56, 1.0);
	float s = pow(sin(u * 1.5707963), 1.65);
	return vessel_neck_radius + (vessel_bulb_radius - vessel_neck_radius) * s;
}

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

vec3 sample_photo(vec2 uv) {
	vec2 c = clamp(uv, vec2(0.002), vec2(0.998));
	if (bg_mode == 1) {
		return texture(tex_grass, c).rgb;
	} else if (bg_mode == 2) {
		return texture(tex_mountain, c).rgb;
	} else if (bg_mode == 3) {
		return texture(tex_beach, c).rgb;
	}
	return texture(tex_rain, c).rgb;
}

void fragment() {
	vec2 uv = flip_180 ? (vec2(1.0) - SCREEN_UV) : SCREEN_UV;

	// Sharp outside the pinched glass waist; subtle optical softening inside the glass.
	vec2 gpos = v_world_pos.xy * proj_to_glass;
	float r_out = vessel_outer_radius(gpos.y);
	float inside_glass = 1.0 - smoothstep(r_out - 0.014, r_out + 0.014, abs(gpos.x));

	vec3 sharp = sample_photo(uv);
	vec3 col = sharp;

	if (inside_glass > 0.005) {
		vec2 o = vec2(glass_blur_amount, glass_blur_amount * 0.5625);
		vec3 blurred = sharp * 0.28;
		blurred += sample_photo(uv + vec2(o.x, 0.0)) * 0.12;
		blurred += sample_photo(uv - vec2(o.x, 0.0)) * 0.12;
		blurred += sample_photo(uv + vec2(0.0, o.y)) * 0.12;
		blurred += sample_photo(uv - vec2(0.0, o.y)) * 0.12;
		blurred += sample_photo(uv + vec2(o.x, o.y) * 0.75) * 0.06;
		blurred += sample_photo(uv + vec2(-o.x, o.y) * 0.75) * 0.06;
		blurred += sample_photo(uv + vec2(o.x, -o.y) * 0.75) * 0.06;
		blurred += sample_photo(uv + vec2(-o.x, -o.y) * 0.75) * 0.06;
		col = mix(sharp, blurred, inside_glass);
	}

	// Subtle animated rain streaks layered over the real rainy photo in Rain mode.
	if (bg_mode == 4) {
		float t = TIME;
		vec2 r_uv = vec2(uv.x * 42.0 + uv.y * 4.0, uv.y * 10.0 - t * 2.8);
		float cell = hash21(floor(r_uv));
		vec2 f = fract(r_uv);
		float streak = smoothstep(0.14, 0.0, abs(f.x - 0.5)) * smoothstep(0.0, 0.4, f.y) * smoothstep(1.0, 0.55, f.y);
		streak *= step(0.80, cell);
		col += vec3(0.45, 0.58, 0.74) * streak * 0.14;
	}

	float lum = mix(outside_brightness, glass_brightness, inside_glass);
	ALBEDO = col * lum;
}
