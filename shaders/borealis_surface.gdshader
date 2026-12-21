// Brutalist concrete with world-space snow accumulation and procedural frost.
// Fully procedural so the demo needs no texture files; swap the albedo/normal/roughness
// terms for your 4K PBR maps in production and keep the snow + frost layers on top.
shader_type spatial;
render_mode specular_schlick_ggx;

#include "res://shaders/noise.gdshaderinc"

uniform vec3 concrete_tint : source_color = vec3(0.40, 0.41, 0.42);
uniform vec3 snow_color : source_color = vec3(0.88, 0.93, 1.0);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float frost_amount : hint_range(0.0, 1.0) = 0.0;
uniform float wetness : hint_range(0.0, 1.0) = 0.35;
uniform float bump_strength = 0.6;
uniform float texture_scale = 1.0;

// Flooded pit: everything below caustic_level inside caustic_rect (minX, minZ, maxX, maxZ) is underwater.
uniform float caustic_strength : hint_range(0.0, 1.0) = 0.0;
uniform float caustic_level = -0.6;
uniform vec4 caustic_rect = vec4(-5.05, -5.05, 5.05, 5.05);
uniform vec3 caustic_color : source_color = vec3(0.55, 0.95, 1.0);

varying vec3 wpos;
varying vec3 wnorm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float conc_h(vec3 p) {
	return vnoise3(p * 3.0) * 0.6 + vnoise3(p * 7.0) * 0.3 + vnoise3(p * 14.0) * 0.35;
}

// Tileable animated water caustics (layered warped-sine interference).
float caustic_pattern(vec2 uv, float t) {
	vec2 p = mod(uv * 6.28318, 6.28318) - 250.0;
	vec2 i = p;
	float c = 1.0;
	const float inten = 0.005;
	for (int n = 0; n < 4; n++) {
		float tt = t * (1.0 - (3.5 / float(n + 1)));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
	}
	c /= 4.0;
	c = 1.17 - pow(c, 1.4);
	return pow(abs(c), 8.0);
}

void fragment() {
	vec3 p = wpos * texture_scale;

	// ---- Concrete bump from a 3D height field ----
	vec3 wn = normalize(wnorm);

	// ---- Submerged part of the flooded pit: caustics + darker, wetter look ----
	float under_mask = 0.0;
	float caus = 0.0;
	if (wpos.y < caustic_level
			&& wpos.x > caustic_rect.x && wpos.x < caustic_rect.z
			&& wpos.z > caustic_rect.y && wpos.z < caustic_rect.w) {
		under_mask = 1.0;
		if (caustic_strength > 0.001) {
			vec2 cp = wpos.xz;
			cp += (vec2(vnoise2(cp * 1.5 + TIME * 0.2), vnoise2(cp * 1.5 + 7.7 - TIME * 0.2)) - 0.5) * 0.35;
			float depth_m = caustic_level - wpos.y;
			float face = 0.35 + 0.65 * max(wn.y, 0.0);
			caus = caustic_pattern(cp * 0.28, TIME * 0.5) * face * exp(-depth_m * 0.35) * caustic_strength;
		}
	}
	vec3 nw = wn;
	if (length(VERTEX) < 25.0) { // bump detail only when close to the camera
		float h0 = conc_h(p);
		float e = 0.01;
		vec3 grad = vec3(
			conc_h(p + vec3(e, 0.0, 0.0)) - h0,
			conc_h(p + vec3(0.0, e, 0.0)) - h0,
			conc_h(p + vec3(0.0, 0.0, e)) - h0) / e;
		nw = normalize(wn - bump_strength * 0.05 * (grad - dot(grad, wn) * wn));
	}

	// ---- Concrete albedo: mottling + vertical water streaks ----
	vec3 base = concrete_tint * (0.70 + 0.60 * fbm3_lite(p * 2.0));
	float streak = fbm2_lite(vec2((p.x + p.z) * 2.5, p.y * 0.35));
	base *= mix(1.0, 0.55, smoothstep(0.55, 0.80, streak));
	float pits = 0.0;
	if (length(VERTEX) < 12.0) {
		pits = 1.0 - smoothstep(0.0, 0.12, voronoi(p.xz * 9.0 + p.y * 5.0).x);
	}
	base *= 1.0 - pits * 0.25;

	float wet_mask = wetness * smoothstep(0.3, 0.7, fbm3_lite(p * 0.8));
	float rough = mix(0.88, 0.25, wet_mask);
	base *= mix(1.0, 0.7, wet_mask);

	// ---- Snow: accumulates on upward faces, clings to rough spots on walls ----
	float up = dot(nw, vec3(0.0, 1.0, 0.0));
	float sn = fbm3_lite(p * 2.5);
	float snow = snow_amount * smoothstep(0.35, 0.75, up + (sn - 0.5) * 0.6 + snow_amount * 0.35) * (1.0 - under_mask);
	nw = normalize(mix(nw, wn, snow * 0.8));

	vec3 albedo = mix(base, snow_color, snow);
	rough = mix(rough, 0.65, snow);

	// Fine ice glints on snow
	float glint = step(0.985, hash31(floor(wpos * 180.0))) * snow;

	// ---- Frost: crystalline layer on every surface, triplanar by dominant axis ----
	vec2 fuv = p.xy;
	if (abs(wn.y) > 0.7) {
		fuv = p.xz;
	} else if (abs(wn.x) > 0.7) {
		fuv = p.zy;
	}
	float fcover = 0.0;
	float crystal = 0.0;
	float cell_spark = 0.0;
	if (frost_amount > 0.01 && under_mask < 0.5) { // skipped while there is no frost / underwater
		fcover = frost_amount * smoothstep(0.30, 0.85, fbm2_lite(fuv * 1.7 + 4.0) + (frost_amount - 0.5) * 0.5);
		vec2 vc = voronoi(fuv * 22.0);
		crystal = 1.0 - smoothstep(0.0, 0.10, vc.y - vc.x);
		cell_spark = step(0.9, hash21(floor(fuv * 22.0))) * fcover;
	}
	albedo = mix(albedo, vec3(0.80, 0.90, 0.97), fcover * 0.65);
	rough = mix(rough, 0.35, fcover * 0.7);

	albedo *= mix(1.0, 0.6, under_mask);
	rough = mix(rough, 0.2, under_mask * 0.6);

	ALBEDO = albedo;
	ROUGHNESS = rough;
	SPECULAR = mix(0.4, 0.6, max(snow, fcover));
	METALLIC = 0.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	EMISSION = vec3(0.85, 0.95, 1.0) * (glint * 1.2 + crystal * fcover * 0.12 + cell_spark * 0.6) + caustic_color * caus * 1.6;
}
