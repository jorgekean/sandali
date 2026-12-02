shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Multi-tone sand palette (driven by theme selector)
uniform vec3 color_amber : source_color = vec3(0.84, 0.62, 0.34);
uniform vec3 color_quartz : source_color = vec3(0.95, 0.85, 0.66);
uniform vec3 color_ochre : source_color = vec3(0.66, 0.43, 0.21);
uniform vec3 scatter_tint : source_color = vec3(0.98, 0.72, 0.38);
uniform vec3 sparkle_color : source_color = vec3(1.0, 0.96, 0.86);

uniform float grain_scale : hint_range(60.0, 420.0) = 210.0;
uniform float micro_grain_scale : hint_range(200.0, 900.0) = 480.0;
uniform float normal_strength : hint_range(0.0, 1.5) = 0.55;
uniform float sparkle_intensity : hint_range(0.0, 4.0) = 1.65;
uniform float sparkle_threshold : hint_range(0.85, 0.999) = 0.962;
uniform float glass_ao_strength : hint_range(0.0, 1.0) = 0.48;
uniform float roughness_base : hint_range(0.4, 1.0) = 0.86;
uniform vec3 light_dir_world = vec3(-0.45, 0.72, 0.53);
uniform vec2 tilt_offset = vec2(0.0, 0.0);

varying vec3 v_local_pos;
varying vec3 v_world_normal;
varying vec4 v_color;

// Fast, high-frequency 3D hashes for procedural granular texture & facet normals
float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

vec3 hash33(vec3 p) {
	p = vec3(
		dot(p, vec3(127.1, 311.7, 74.7)),
		dot(p, vec3(269.5, 183.3, 246.1)),
		dot(p, vec3(113.5, 271.9, 124.6))
	);
	return fract(sin(p) * 43758.5453123);
}

// Smooth value noise for gentle dune-like tone banding
float value_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));
	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	return mix(mix(nx00, nx10, f.y), mix(nx01, nx11, f.y), f.z);
}

// Cellular grain height + cell ID
vec2 grain_cell(vec3 p) {
	vec3 ip = floor(p);
	vec3 fp = fract(p);
	float min_d = 8.0;
	float cell_id = 0.0;
	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				vec3 nb = vec3(float(x), float(y), float(z));
				vec3 rnd = hash33(ip + nb);
				vec3 diff = nb + rnd - fp;
				float d = dot(diff, diff);
				if (d < min_d) {
					min_d = d;
					cell_id = rnd.x;
				}
			}
		}
	}
	return vec2(sqrt(min_d), cell_id);
}

void vertex() {
	v_local_pos = VERTEX;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_color = COLOR;
}

void fragment() {
	// 1. Multi-scale granular pattern in object space
	vec3 p_coarse = v_local_pos * grain_scale;
	vec2 g1 = grain_cell(p_coarse);
	float grain_h = 1.0 - clamp(g1.x * 1.15, 0.0, 1.0);
	float grain_id = g1.y;

	// High-frequency micro-grains for fine texture & quartz facets
	vec3 p_micro = floor(v_local_pos * micro_grain_scale);
	vec3 micro_rnd = hash33(p_micro);

	// 2. Subtle strata / tone variation + per-grain amber/quartz/ochre mix
	float strata = value_noise(v_local_pos * vec3(7.0, 18.0, 7.0));
	vec3 sand_col = mix(color_ochre, color_amber, smoothstep(0.18, 0.78, strata * 0.65 + grain_id * 0.45));
	// Occasional bright quartz grains
	float quartz_mask = smoothstep(0.76, 0.96, grain_id * 0.7 + micro_rnd.x * 0.3);
	sand_col = mix(sand_col, color_quartz, quartz_mask * 0.72);
	// Micro-crevice darkening between individual grains
	sand_col *= mix(0.84, 1.06, grain_h);

	// 3. Procedural normal perturbation from grain gradient (view space)
	vec3 dpdx = dFdx(v_local_pos);
	vec3 dpdy = dFdy(v_local_pos);
	float dhdx = dFdx(grain_h);
	float dhdy = dFdy(grain_h);
	vec3 surf_grad = normalize(cross(dpdx, dpdy) + vec3(1e-6));
	vec3 bump = (dpdx * dhdx + dpdy * dhdy) * (normal_strength * 28.0);
	vec3 micro_n = (micro_rnd - 0.5) * (normal_strength * 0.35);
	vec3 perturbed_world = normalize(v_world_normal - bump + micro_n);
	NORMAL = normalize((VIEW_MATRIX * vec4(perturbed_world, 0.0)).xyz);

	// 4. Front-glass contact ambient occlusion & subsurface light-scattering
	float front_contact = v_color.r;       // 1.0 on front glass face, 0.0 on open top surface
	float ridge_prox = v_color.g;          // 1.0 near free-surface ridge
	float wall_dist = UV.x;                // 0.0 at left/right glass wall, 1.0 at center
	float depth_below = UV.y;              // distance below free surface

	// Soft contact shadow where sand presses tightly into curved glass edges & deep base
	float edge_ao = smoothstep(0.0, 0.24, wall_dist);
	float depth_ao = mix(1.0, 0.78, clamp(depth_below * 1.4, 0.0, 1.0));
	float contact_shadow = mix(1.0, (0.68 + 0.32 * edge_ao) * depth_ao, front_contact * glass_ao_strength);

	// Subtle warm scattering glow along the thin sunlit ridge where light penetrates sand
	float ridge_glow = ridge_prox * (0.45 + 0.55 * (1.0 - front_contact)) * 0.16;
	sand_col = sand_col * contact_shadow + scatter_tint * ridge_glow;

	// 5. Dynamic micro-specular sparkle (glints shift as the phone tilts)
	vec3 world_view = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	vec3 l_dir = normalize(light_dir_world + vec3(tilt_offset.x * 0.55, tilt_offset.y * 0.35, 0.0));
	vec3 half_vec = normalize(l_dir + world_view);
	// Random crystal facet normal per micro-grain
	vec3 facet_n = normalize(v_world_normal + (micro_rnd - 0.5) * 1.45);
	float glint = pow(max(dot(facet_n, half_vec), 0.0), 42.0);
	float sparkle = smoothstep(sparkle_threshold, 1.0, glint) * step(0.42, micro_rnd.y);
	// Slightly stronger glints on the open 3D free surface & sunlit upper grains
	float sparkle_weight = mix(0.65, 1.25, ridge_prox) * (0.6 + 0.4 * edge_ao);

	ALBEDO = sand_col;
	ROUGHNESS = clamp(roughness_base - quartz_mask * 0.28, 0.25, 0.98);
	SPECULAR = 0.42 + quartz_mask * 0.35;
	EMISSION = sparkle_color * (sparkle * sparkle_intensity * sparkle_weight);
}
