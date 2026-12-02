shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

// No source_color here: we convert sRGB -> linear AFTER YCbCr/RGB decoding
// so luma (Y) and chroma (CbCr) stay in matching gamma space.
uniform sampler2D tex_y : filter_linear, repeat_disable;
uniform sampler2D tex_cbcr : filter_linear, repeat_disable;
uniform bool is_ycbcr = false;
uniform bool mirror_x = false;
uniform bool mirror_y = false;
uniform vec2 feed_x = vec2(1.0, 0.0);
uniform vec2 feed_y = vec2(0.0, 1.0);
uniform vec2 feed_origin = vec2(0.0, 0.0);
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform float glass_blur_amount : hint_range(0.0, 0.025) = 0.0045;
uniform float glass_brightness : hint_range(0.2, 1.2) = 0.82;
uniform float outside_brightness : hint_range(0.2, 1.2) = 0.96;

// Vessel silhouette constants matching hourglass_geometry.gd (projected from z = -0.55 to z = 0)
uniform float vessel_half_height = 0.89;
uniform float vessel_bulb_radius = 0.505;
uniform float vessel_neck_radius = 0.092;
uniform float proj_to_glass = 0.79853; // cam_z / (cam_z - backdrop_z) = 2.18 / 2.73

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

vec3 sample_cam_srgb(vec2 uv) {
	vec2 c = clamp(uv, vec2(0.002), vec2(0.998));
	if (!is_ycbcr) {
		return texture(tex_y, c).rgb;
	}
	// ITU-R BT.601 full-range YCbCr -> sRGB (Apple AVFoundation bi-planar 420f)
	float y = texture(tex_y, c).r;
	vec2 cbcr = texture(tex_cbcr, c).rg - vec2(0.5);
	float r = y + 1.402 * cbcr.y;
	float g = y - 0.344136 * cbcr.x - 0.714136 * cbcr.y;
	float b = y + 1.772 * cbcr.x;
	return clamp(vec3(r, g, b), vec3(0.0), vec3(1.0));
}

void fragment() {
	// Use SCREEN_UV directly so the camera feed maps 1:1 to the physical screen edges.
	vec2 uv = SCREEN_UV;
	if (mirror_x) {
		uv.x = 1.0 - uv.x;
	}
	if (mirror_y) {
		uv.y = 1.0 - uv.y;
	}
	// Apply ONLY the normalized 2x2 orientation of feed_transform around the texture center (0.5, 0.5)
	// so 90-degree iOS rotations never push UVs negative and clamp to a smeared 1-pixel edge!
	vec2 centered = (uv - 0.5) * uv_scale;
	vec2 fx = length(feed_x) > 0.001 ? normalize(feed_x) : vec2(1.0, 0.0);
	vec2 fy = length(feed_y) > 0.001 ? normalize(feed_y) : vec2(0.0, 1.0);
	uv = fx * centered.x + fy * centered.y + 0.5;

	// Determine whether this screen ray passes through the glass vessel or open air outside the pinch.
	vec2 gpos = v_world_pos.xy * proj_to_glass;
	float r_out = vessel_outer_radius(gpos.y);
	float inside_glass = 1.0 - smoothstep(r_out - 0.014, r_out + 0.014, abs(gpos.x));

	vec3 sharp_srgb = sample_cam_srgb(uv);
	vec3 col_srgb = sharp_srgb;

	// Apply subtle optical softening ONLY inside the glass vessel; keep outside open air razor-sharp.
	if (inside_glass > 0.005) {
		vec2 o = vec2(glass_blur_amount, glass_blur_amount * 0.5625);
		vec3 blurred = sharp_srgb * 0.24;
		blurred += sample_cam_srgb(uv + vec2(o.x, 0.0)) * 0.11;
		blurred += sample_cam_srgb(uv - vec2(o.x, 0.0)) * 0.11;
		blurred += sample_cam_srgb(uv + vec2(0.0, o.y)) * 0.11;
		blurred += sample_cam_srgb(uv - vec2(0.0, o.y)) * 0.11;
		blurred += sample_cam_srgb(uv + vec2(o.x, o.y) * 0.75) * 0.08;
		blurred += sample_cam_srgb(uv + vec2(-o.x, o.y) * 0.75) * 0.08;
		blurred += sample_cam_srgb(uv + vec2(o.x, -o.y) * 0.75) * 0.08;
		blurred += sample_cam_srgb(uv + vec2(-o.x, -o.y) * 0.75) * 0.08;
		col_srgb = mix(sharp_srgb, blurred, inside_glass);
	}

	// Convert sRGB camera image -> linear for Godot 3D shading pipeline.
	vec3 col_lin = pow(max(col_srgb, vec3(0.0)), vec3(2.2));
	float lum = mix(outside_brightness, glass_brightness, inside_glass);
	ALBEDO = col_lin * lum;
}
