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
uniform float aurora_intensity = 1.8;
uniform float aurora_speed = 0.06;
uniform float star_brightness = 1.3;
uniform vec3 moon_dir = vec3(0.42, 0.62, 0.66);
uniform vec3 moon_color : source_color = vec3(0.80, 0.88, 1.00);
uniform float moon_size = 0.030;
// The same sky feeds ambient light and reflections (radiance cubemap). Full-strength aurora there
// tints everything green/purple, and the real moon is already a directional light, so both are
// damped in that pass; the visible sky is unchanged.
uniform float lighting_aurora_factor : hint_range(0.0, 1.0) = 0.06;
uniform float lighting_moon_factor : hint_range(0.0, 1.0) = 0.05;

// One curtain: a wavy sheet standing on a meandering line. Returns its density at ground position p.
// Density = profile across the sheet * bright patches along it * fine vertical rays.
float curtain_density(vec2 p, float t, float seed, out float across) {
	// Centre line wanders slowly and folds into pleats (two scales of sine + noise).
	float centre = sin(p.y * 0.30 + seed + t * 2.0) * 1.3 + sin(p.y * 0.83 - t * 3.5 + seed * 2.0) * 0.38
		+ (vnoise2(vec2(p.y * 0.4 + seed, t * 1.5)) - 0.5) * 1.4;
	float d = p.x - centre;
	across = d;
	// Thin sheet seen edge-on is bright; the profile is a little lopsided so one edge is sharper.
	float prof = exp(-d * d * (d > 0.0 ? 2.6 : 5.5));
	// Slowly drifting bright patches along the arc.
	float patch = smoothstep(0.25, 0.75, vnoise2(vec2(p.y * 0.35 + seed * 3.0, t * 2.5)));
	// Fine rays parallel to the magnetic field (vertical): high-frequency along the sheet.
	float r = vnoise2(vec2(p.y * 6.0 + d * 1.5, t * 7.0 + seed)) * 0.65
		+ vnoise2(vec2(p.y * 17.0 - d * 2.0, t * 11.0 + seed * 5.0)) * 0.35;
	float rays = 0.25 + 0.75 * smoothstep(0.25, 0.85, r);
	return prof * (0.2 + 0.8 * patch) * rays;
}

vec3 aurora(vec3 dir, float t, float jitter) {
	vec3 col = vec3(0.0);
	if (dir.y < 0.015) {
		return col;
	}
	const int N = 26;
	float inv_y = 1.0 / (dir.y + 0.06);
	for (int i = 0; i < N; i++) {
		// Altitude slice through the emission layer (fi: 0 = lower edge, 1 = top).
		float fi = (float(i) + jitter) / float(N);
		float h = mix(1.0, 3.4, fi);
		// Ground-plane position of the view ray at that altitude. Vertical rays line up on the same
		// (x, z), which makes them converge toward the zenith exactly like real auroral rays.
		vec2 p = dir.xz * inv_y * h * 0.55;
		float a1;
		float a2;
		float dens = curtain_density(p, t, 1.3, a1);
		// Second, fainter curtain on a different heading and offset.
		vec2 p2 = vec2(p.x * 0.55 + p.y * 0.83, -p.x * 0.83 + p.y * 0.55) + vec2(3.2, 0.0);
		dens += 0.6 * curtain_density(p2, t * 0.8, 7.7, a2);
		// Vertical profile: a thin bright lower edge, then a long exponential decay upward.
		float vert = smoothstep(0.0, 0.05, fi) * exp(-fi * 3.2);
		// Colour by altitude: magenta fringe at the bottom edge, strong green (557 nm), teal, then a
		// dim red/violet at the top (630 nm / N2+ high up).
		vec3 c = mix(aurora_high, aurora_low, smoothstep(0.0, 0.10, fi));
		c = mix(c, aurora_mid, smoothstep(0.30, 0.65, fi) * 0.7);
		c = mix(c, aurora_top, smoothstep(0.55, 1.0, fi) * 0.85);
		col += c * dens * vert * (1.0 + 2.0 * exp(-fi * 14.0));
	}
	col *= 6.0 / float(N);
	// Overall slow breathing, and fade toward the horizon (thicker air, further away).
	float pulse = 0.85 + 0.15 * sin(t * 5.0 + dir.x * 2.0);
	return col * pulse * smoothstep(0.0, 0.16, dir.y);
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
	float jit = hash21(floor(EYEDIR.xz * 900.0 + EYEDIR.y * 311.0));
	vec3 au = aurora(dir, TIME * aurora_speed, jit) * aurora_intensity * lit;
	if (AT_CUBEMAP_PASS) {
		// Ambient/reflection light only gets a faint cool teal from the aurora: the magenta and
		// crimson parts tinted the snow and walls pink.
		au = vec3(0.25, 0.70, 0.80) * dot(au, vec3(0.33));
	}

	// Faint aurora wash on the horizon so the glow reads as bouncing off the fjord.
	vec3 wash = aurora_low * 0.12 * exp(-abs(up) * 7.0) * aurora_intensity * lit;

	// Aurora outshines the faintest stars behind it.
	float au_l = clamp(dot(au, vec3(0.33)), 0.0, 1.0);
	COLOR = base + moon + (stars + milky) * (1.0 - au_l * 0.7) + au + wash;
}
