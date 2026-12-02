shader_type canvas_item;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;

uniform float blur_radius : hint_range(0.0, 12.0) = 5.5;
uniform vec4 tint_color : source_color = vec4(0.08, 0.09, 0.12, 0.52);
uniform vec4 border_color : source_color = vec4(1.0, 1.0, 1.0, 0.28);
uniform vec4 highlight_color : source_color = vec4(1.0, 1.0, 1.0, 0.14);
uniform float corner_radius_px : hint_range(0.0, 80.0) = 28.0;
uniform float border_width_px : hint_range(0.0, 6.0) = 1.5;
uniform vec2 rect_size_px = vec2(400.0, 200.0);

float sd_rounded_box(vec2 p, vec2 half_size, float r) {
	vec2 q = abs(p) - half_size + vec2(r);
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 size = max(rect_size_px, vec2(2.0));
	vec2 half_size = size * 0.5;
	vec2 pos = (UV - 0.5) * size;
	float r = min(corner_radius_px, min(half_size.x, half_size.y));

	float d = sd_rounded_box(pos, half_size, r);
	float aa = 1.2;
	float mask = 1.0 - smoothstep(-aa, aa, d);
	if (mask <= 0.001) {
		discard;
	}

	// Dual-ring Gaussian-weighted backdrop blur
	vec2 px = SCREEN_PIXEL_SIZE * blur_radius;
	vec3 col = texture(screen_texture, SCREEN_UV).rgb * 0.20;
	col += texture(screen_texture, SCREEN_UV + vec2(px.x, 0.0)).rgb * 0.10;
	col += texture(screen_texture, SCREEN_UV - vec2(px.x, 0.0)).rgb * 0.10;
	col += texture(screen_texture, SCREEN_UV + vec2(0.0, px.y)).rgb * 0.10;
	col += texture(screen_texture, SCREEN_UV - vec2(0.0, px.y)).rgb * 0.10;
	col += texture(screen_texture, SCREEN_UV + vec2(px.x, px.y) * 0.72).rgb * 0.075;
	col += texture(screen_texture, SCREEN_UV + vec2(-px.x, px.y) * 0.72).rgb * 0.075;
	col += texture(screen_texture, SCREEN_UV + vec2(px.x, -px.y) * 0.72).rgb * 0.075;
	col += texture(screen_texture, SCREEN_UV + vec2(-px.x, -px.y) * 0.72).rgb * 0.075;
	// Outer ring for smooth frosted scatter
	vec2 px2 = px * 1.9;
	col += texture(screen_texture, SCREEN_UV + vec2(px2.x, px2.y) * 0.5).rgb * 0.025;
	col += texture(screen_texture, SCREEN_UV + vec2(-px2.x, px2.y) * 0.5).rgb * 0.025;
	col += texture(screen_texture, SCREEN_UV + vec2(px2.x, -px2.y) * 0.5).rgb * 0.025;
	col += texture(screen_texture, SCREEN_UV + vec2(-px2.x, -px2.y) * 0.5).rgb * 0.025;

	// Frosted glass tint + subtle top-to-bottom specular sheen
	vec3 glass = mix(col, tint_color.rgb, tint_color.a);
	float sheen = smoothstep(0.65, 0.0, UV.y) * highlight_color.a;
	glass += highlight_color.rgb * sheen;

	// Crisp translucent glass border (brighter at top edge)
	float border_mask = (1.0 - smoothstep(0.0, aa, abs(d + border_width_px * 0.5) - border_width_px * 0.5));
	float top_catch = mix(0.65, 1.35, clamp(1.0 - UV.y * 1.3, 0.0, 1.0));
	glass = mix(glass, border_color.rgb * top_catch, border_mask * border_color.a);

	COLOR = vec4(glass, mask * COLOR.a);
}
