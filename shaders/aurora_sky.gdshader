// Clear polar night: moon, dense stars, a faint Milky Way band and animated aurora borealis
// curtains with vertical rays. Colours run green (low, sharp edge) -> teal -> violet/crimson (high).
shader_type sky;

#include "res://shaders/noise.gdshaderinc"

uniform vec3 zenith_color : source_color = vec3(0.002, 0.005, 0.020);
uniform vec3 horizon_color : source_color = vec3(0.020, 0.050, 0.120);
uniform vec3 ground_color : source_color = vec3(0.012, 0.020, 0.036);
uniform vec3 aurora_low : source_color = vec3(0.10, 1.00, 0.40);
uniform vec3 aurora_mid : source_color = vec3(0.10, 0.75, 0.80);
uniform vec3 aurora_high : source_color = vec3(0.70, 0.18, 0.85);
uniform vec3 aurora_top : source_color = vec3(0.90, 0.12, 0.30);
uniform float aurora_intensity = 3.2;
uniform float aurora_speed = 0.05;
uniform float star_brightness = 1.3;
uniform vec3 moon_dir = vec3(0.42, 0.62, 0.66);
uniform vec3 moon_color : source_color = vec3(0.80, 0.88, 1.00);
uniform float moon_size = 0.030;
// The same sky feeds ambient light and reflections (radiance cubemap). Full-strength aurora there
// tints everything green/purple, and the real moon is already a directional light, so both are
// damped in that pass; the visible sky is unchanged.
uniform float lighting_aurora_factor : hint_range(0.0, 1.0) = 0.12;
uniform float lighting_moon_factor : hint_range(0.0, 1.0) = 0.05;

vec3 aurora(vec3 dir, float t) {
	vec3 col = vec3(0.0);
	if (dir.y < 0.01) {
		return col;
	}
	const int LAYERS = 20;
	for (int i = 0; i < LAYERS; i++) {
		float fi = float(i) / float(LAYERS);
		// Intersect the view ray with a stack of virtual planes (one per altitude slice).
		float h = (0.6 + fi * 1.0) / (dir.y + 0.15);
		vec2 q = dir.xz * h;
		// Curtain centre line meanders slowly; the second term folds it into pleats.
		float u = q.x * 0.22 + sin(q.y * 0.16 + t * 3.0) * 0.9 + sin(q.y * 0.43 - t * 5.0) * 0.25;
		vec2 w = vec2(u, q.y * 0.07 + t);
		float ribbon = 0.6 * vnoise2(w) + 0.4 * vnoise2(w * 2.1 + 5.0);
		float curtain = smoothstep(0.40, 0.64, ribbon);
		// Vertical rays: fine streaks along the curtain direction that shimmer over time.
		float rays = 0.55 + 0.45 * vnoise2(vec2(u * 16.0, t * 9.0 + fi * 3.0));
		// Bright, sharp lower edge and a long soft fade upwards.
		float edge = smoothstep(0.34, 0.56, ribbon) * (1.0 - smoothstep(0.62, 0.95, ribbon) * 0.5);
		vec3 c = mix(aurora_low, aurora_mid, smoothstep(0.0, 0.35, fi));
		c = mix(c, aurora_high, smoothstep(0.35, 0.75, fi));
		c = mix(c, aurora_top, smoothstep(0.75, 1.0, fi) * 0.6);
		col += c * (curtain * rays * 0.7 + edge * 0.5) * (1.0 - fi * 0.65) * (5.5 / float(LAYERS));
	}
	// Slow brightness pulsing across the sky.
	float pulse = 0.8 + 0.2 * sin(t * 6.0 + dir.x * 3.0);
	return col * pulse * smoothstep(0.0, 0.10, dir.y);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = clamp(dir.y, -1.0, 1.0);
	vec3 md = normalize(moon_dir);

	// Night gradient: deep indigo overhead, a cold glow where the fjord meets the sky.
	vec3 base = mix(horizon_color, zenith_color, pow(clamp(up, 0.0, 1.0), 0.45));
	base = mix(base, ground_color, 1.0 - smoothstep(-0.15, 0.0, up));

	float above = smoothstep(0.0, 0.25, up);

	// Moon: soft-edged disc, subtle maria, inner and outer halo, and sky brightening around it.
	float mdot = dot(dir, md);
	float md_ang = acos(clamp(mdot, -1.0, 1.0));
	float disc = 1.0 - smoothstep(moon_size * 0.92, moon_size, md_ang);
	vec3 mt = dir * 40.0;
	float maria = 0.75 + 0.25 * vnoise3(mt - md * 40.0);
	float halo = exp(-md_ang * 14.0) * 0.30 + exp(-md_ang * 4.0) * 0.07;
	vec3 moon = moon_color * (disc * maria * 6.0 + halo);
	float cloud_dim = 1.0 - disc; // keep stars from showing through the disc
	float moon_lit = AT_CUBEMAP_PASS ? lighting_moon_factor : 1.0;
	moon *= smoothstep(-0.05, 0.05, up) * moon_lit;

	// Stars: two density layers, colour-tinted, twinkling; faded near the moon and horizon.
	vec3 sp = dir * 230.0;
	float s = hash31(floor(sp));
	float star = smoothstep(0.9965, 1.0, s);
	float twinkle = 0.7 + 0.3 * sin(TIME * 3.0 + s * 60.0);
	vec3 tint = mix(vec3(1.0, 0.82, 0.65), vec3(0.70, 0.82, 1.0), hash31(floor(sp) + 7.0));
	vec3 stars = tint * star * twinkle * star_brightness * 2.0;
	vec3 sp2 = dir * 90.0;
	float s2 = hash31(floor(sp2) + 3.0);
	stars += vec3(1.0, 0.97, 0.92) * smoothstep(0.9985, 1.0, s2) * star_brightness * 3.0;
	stars *= above * cloud_dim * (1.0 - clamp(halo * 3.0, 0.0, 0.9));

	// Milky Way: a tilted band of noisy dust and unresolved stars.
	vec3 band_n = normalize(vec3(0.35, 0.25, -0.9));
	float band = exp(-pow(dot(dir, band_n) * 4.5, 2.0));
	float dust = fbm2(vec2(atan(dir.z, dir.x) * 3.0, dir.y * 4.0));
	vec3 milky = vec3(0.35, 0.42, 0.62) * band * (0.25 + dust * 0.9) * 0.10 * above;

	float lit = AT_CUBEMAP_PASS ? lighting_aurora_factor : 1.0;
	vec3 au = aurora(dir, TIME * aurora_speed) * aurora_intensity * lit;

	// Faint aurora wash on the horizon so the glow reads as bouncing off the fjord.
	vec3 wash = aurora_low * 0.12 * exp(-abs(up) * 7.0) * aurora_intensity * lit;

	// Aurora outshines the faintest stars behind it.
	float au_l = clamp(dot(au, vec3(0.33)), 0.0, 1.0);
	COLOR = base + moon + (stars + milky) * (1.0 - au_l * 0.7) + au * 1.3 + wash;
}
