// Borealis liquid shader: dark industrial water -> cracked ice (driven by `freeze`).
// Blends the murky, high-contrast look of HL2 water with CS2-style depth absorption,
// screen-space refraction and shoreline foam. `freeze` spreads as a noisy frost front.
shader_type spatial;
render_mode depth_draw_always, cull_disabled, specular_schlick_ggx;

#include "res://shaders/noise.gdshaderinc"

uniform float freeze : hint_range(0.0, 1.0) = 0.0;

uniform vec3 shallow_color : source_color = vec3(0.10, 0.22, 0.24);
uniform vec3 deep_color : source_color = vec3(0.005, 0.02, 0.035);
uniform vec3 ice_color : source_color = vec3(0.72, 0.88, 0.96);
uniform float absorption : hint_range(0.05, 4.0) = 0.7;
uniform float refraction_strength : hint_range(0.0, 0.2) = 0.05;

uniform float wave_speed = 0.5;
uniform float wave_scale = 0.45;
uniform float wave_height = 0.06;
uniform float normal_strength = 0.35;
uniform float foam_width = 0.4;
uniform float frost_front_scale = 0.35;
uniform float floor_y = -2.5; // top of the pit floor, used when the depth texture can not be trusted

// Seen from below: Snell's window (a bright cone of the world above) ringed by total internal reflection.
uniform vec3 window_deep : source_color = vec3(0.02, 0.06, 0.13);
uniform float window_boost = 1.6;
uniform vec3 moon_dir = vec3(0.4, 0.7, 0.5);

// Interaction ripples, fed by main.gd: xy = centre (world xz), z = start time, w = amplitude (0 = unused).
uniform vec4 ripples[24];
uniform int ripple_count = 0; // slots in use; 0 while the water is calm = loops skipped entirely
uniform float ripple_now = 0.0;
uniform float ripple_speed = 1.9;
uniform float ripple_normal = 0.8;

// Planar reflection (water_reflection.gd): a mirrored camera looking up through the pit's rectangle, so
// the image maps 1:1 onto the water surface in world XZ. reflect_amount = 0 turns it off.
uniform sampler2D reflect_tex : source_color, filter_linear, repeat_disable;
uniform vec4 reflect_rect = vec4(-5.0, -5.0, 5.0, 5.0); // xmin, zmin, xmax, zmax
uniform float reflect_amount : hint_range(0.0, 1.0) = 0.0;
// Per mesh instance: 1 on the player's water mesh, 0 on the copy that portal cameras draw (the mirror
// image is made for the player's eye, so it would be wrong from a portal camera's point of view).
instance uniform float reflect_gate : hint_range(0.0, 1.0) = 1.0;
uniform float reflect_distort : hint_range(0.0, 0.2) = 0.018;
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;

varying vec3 world_pos;

float wave_h(vec2 p, float t) {
	float h = fbm2_lite(p * wave_scale + vec2(t, t * 0.6));
	h += 0.5 * fbm2_lite(p * wave_scale * 2.7 - vec2(t * 1.3, -t));
	return h;
}

// Sum of damped, expanding ring waves (splashes, strokes, drips). Returns the height and writes
// d(height)/d(xz) to `grad`, so the fragment stage gets exact normals from a single pass.
float ripple_field(vec2 p, out vec2 grad) {
	float h = 0.0;
	grad = vec2(0.0);
	for (int i = 0; i < 24; i++) {
		if (i >= ripple_count) {
			break;
		}
		vec4 r = ripples[i];
		float age = ripple_now - r.z;
		if (r.w > 0.0 && age > 0.0 && age < 6.0) {
			vec2 dv = p - r.xy;
			float d = length(dv);
			float x = d - age * ripple_speed;
			float fade = r.w * exp(-age * 0.9) / (1.0 + d * 1.6);
			float g = exp(-x * x * 5.0);
			float ph = x * 13.0;
			h += fade * g * sin(ph);
			float dh = fade * g * (13.0 * cos(ph) - 10.0 * x * sin(ph));
			grad += dh * dv / max(d, 0.001);
		}
	}
	return h;
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = wave_h(wp.xz, TIME * wave_speed);
	vec2 rgv;
	float rv = ripple_field(wp.xz, rgv); // metres
	VERTEX.y += ((h - 0.6) * wave_height + rv) * (1.0 - freeze);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Built-ins like INV_PROJECTION_MATRIX are not visible inside custom functions, so pass it in.
float linear_depth_at(vec2 uv, mat4 inv_proj) {
	float d = textureLod(depth_tex, uv, 0.0).r;
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, d, 1.0);
	v.xyz /= v.w;
	return -v.z;
}

void fragment() {
	float t = TIME * wave_speed;
	vec2 p = world_pos.xz;

	// ---- Wave normal (finite differences of the height field) ----
	float e = 0.05;
	float h0 = wave_h(p, t);
	float hx = wave_h(p + vec2(e, 0.0), t);
	float hz = wave_h(p + vec2(0.0, e), t);
	float k = normal_strength * (1.0 - freeze * 0.9);
	vec3 n_water = vec3(-(hx - h0) / e * k, 1.0, -(hz - h0) / e * k);
	vec2 rg;
	float rh = ripple_field(p, rg);
	n_water.xz -= rg * ripple_normal * (1.0 - freeze);
	n_water = normalize(n_water);

	// ---- Frost front: noisy threshold that sweeps across the surface ----
	// Skipped entirely while the water is liquid (uniform branch, coherent on the GPU).
	float ice = 0.0;
	float front_glow = 0.0;
	float crack = 0.0;
	vec3 n_ice = vec3(0.0, 1.0, 0.0);
	if (freeze > 0.001) {
		float front_noise = fbm2(p * frost_front_scale + 3.7);
		float thr = freeze * 1.25 - 0.12;
		ice = smoothstep(front_noise - 0.06, front_noise + 0.06, thr);
		front_glow = 1.0 - smoothstep(0.0, 0.07, abs(thr - front_noise));
		front_glow *= step(freeze, 0.999);

		// Ice detail: voronoi cracks + micro bumps
		vec2 vc = voronoi(p * 0.9);
		crack = 1.0 - smoothstep(0.0, 0.035, vc.y - vc.x);
		float f0 = fbm2_lite(p * 6.0);
		float fx = fbm2_lite(p * 6.0 + vec2(0.04, 0.0));
		float fz = fbm2_lite(p * 6.0 + vec2(0.0, 0.04));
		n_ice = normalize(vec3(-(fx - f0) * 6.0, 1.0, -(fz - f0) * 6.0));
	}

	vec3 nw = normalize(mix(n_water, n_ice, ice));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);

	// ---- Underside of the surface (camera below the water) ----
	if (!FRONT_FACING) {
		vec3 V = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz); // surface -> camera, world space
		vec3 N = -nw;                                               // facing the viewer (downwards)
		float c = dot(V, N);
		vec3 R = refract(-V, N, 1.33);                              // zero vector past the critical angle
		float window = smoothstep(0.60, 0.72, c);                   // critical angle is about 48.6 degrees
		vec3 Rn = R / max(length(R), 0.001);
		vec2 sp = Rn.xz / max(Rn.y, 0.15);
		float au = smoothstep(0.40, 0.80, fbm2_lite(sp * 0.7 + vec2(TIME * 0.02, 0.0)));
		vec3 sky = mix(window_deep, vec3(0.10, 0.85, 0.50), au * 0.75) * window_boost;
		sky += vec3(0.7, 0.85, 1.0) * pow(max(dot(Rn, normalize(moon_dir)), 0.0), 150.0) * 8.0;
		vec3 tir = mix(vec3(0.01, 0.05, 0.07), shallow_color * 0.8, 0.5 * fbm2_lite(world_pos.xz * 0.6 + TIME * 0.1));
		vec3 under_col = mix(tir, sky, window);
		under_col = mix(under_col, ice_color * (0.25 + 0.5 * fbm2_lite(world_pos.xz * 2.0)), ice);
		ALBEDO = vec3(0.0);
		EMISSION = under_col;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
		NORMAL = normalize((VIEW_MATRIX * vec4(N, 0.0)).xyz);
	} else {

	// ---- Depth-based absorption ----
	float scene_z = linear_depth_at(SCREEN_UV, INV_PROJECTION_MATRIX);
	float thick_depth = max(scene_z + VERTEX.z, 0.0);
	// Geometric estimate: distance through a pool of known depth along the view ray. If the depth
	// texture is empty/wrong (every pixel reads "zero thickness" = a sheet of white foam, or "infinitely
	// deep" = black) this keeps the water looking like water; where the depth is valid the smaller wins.
	vec3 Vw = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
	float thick_geo = min(max(world_pos.y - floor_y, 0.0) / max(abs(Vw.y), 0.15), 8.0);
	float thick = thick_depth < 0.001 ? thick_geo : min(thick_depth, thick_geo);

	// ---- Screen-space refraction (rejects samples in front of the surface) ----
	float refr_amt = refraction_strength * clamp(thick, 0.0, 1.0) * (1.0 - 0.7 * ice);
	vec2 ruv = clamp(SCREEN_UV + NORMAL.xy * refr_amt, vec2(0.001), vec2(0.999));
	if (linear_depth_at(ruv, INV_PROJECTION_MATRIX) < -VERTEX.z) {
		ruv = SCREEN_UV;
	}
	vec3 refr = textureLod(screen_tex, ruv, 0.0).rgb;

	// ---- Liquid colour ----
	float transmit = exp(-thick * absorption);
	vec3 wcol = mix(deep_color, shallow_color, transmit);

	float fn = fbm2_lite(p * 3.0 + vec2(t * 2.0, -t));
	float foam = (1.0 - smoothstep(0.0, foam_width, thick)) * smoothstep(0.35, 0.75, fn + 0.15);
	foam *= (1.0 - ice);
	// fresh splashes leave a bubbly crest on the ring
	foam = max(foam, clamp(abs(rh) * 9.0 - 0.2, 0.0, 1.0) * smoothstep(0.3, 0.7, fn + 0.25) * (1.0 - ice));

	vec3 water_albedo = mix(wcol * (1.0 - transmit), vec3(0.82, 0.9, 0.92), foam * 0.9);
	vec3 water_emit = refr * transmit * 0.85 * (1.0 - foam);

	// ---- Ice colour (see-through in the shallows, milky where thick) ----
	float ice_t = exp(-thick * 1.2) * 0.55;
	vec3 ice_albedo = ice_color * (0.35 + 0.35 * fbm2_lite(p * 2.0));
	vec3 ice_emit = refr * ice_color * ice_t + vec3(0.75, 0.95, 1.0) * crack * 0.55;

	// ---- Planar reflection, weighted by Fresnel (grazing angles mirror, looking down sees through) ----
	vec3 refl = vec3(0.0);
	float refl_w = 0.0;
	float reflect_on = reflect_amount * reflect_gate;
	if (reflect_on > 0.001) {
		vec2 rsize = reflect_rect.zw - reflect_rect.xy;
		vec2 ruv2 = (world_pos.xz - reflect_rect.xy) / rsize;
		ruv2.y = 1.0 - ruv2.y; // image "up" is +Z
		ruv2 += nw.xz * reflect_distort * (1.0 - 0.6 * ice);
		vec2 edge = smoothstep(vec2(0.0), vec2(0.04), ruv2) * (1.0 - smoothstep(vec2(0.96), vec2(1.0), ruv2));
		refl = textureLod(reflect_tex, clamp(ruv2, vec2(0.002), vec2(0.998)), mix(1.0, 2.5, ice)).rgb; // a little blur hides the low resolution and ripple aliasing
		float fres = 0.05 + 0.95 * pow(1.0 - clamp(dot(nw, Vw), 0.0, 1.0), 4.0); // stylised: night water mirrors even head-on
		refl_w = clamp(fres * 1.3, 0.0, 0.85) * edge.x * edge.y * reflect_on * (1.0 - foam) * (1.0 - 0.5 * ice);
	}

	ALBEDO = mix(water_albedo, ice_albedo, ice) * (1.0 - refl_w);
	EMISSION = mix(water_emit, ice_emit, ice) * (1.0 - refl_w) + vec3(0.6, 0.85, 1.0) * front_glow * 0.5 + refl * refl_w;
	ROUGHNESS = mix(0.03, 0.10, ice) + foam * 0.5;
	SPECULAR = mix(0.55, 0.12, reflect_on * (1.0 - ice)); // the mirror image already contains the sky
	METALLIC = 0.0;
	}
}
