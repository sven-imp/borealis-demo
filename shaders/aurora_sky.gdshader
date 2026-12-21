// Polar-night sky with animated aurora borealis curtains and stars.
shader_type sky;

#include "res://shaders/noise.gdshaderinc"

uniform vec3 zenith_color : source_color = vec3(0.004, 0.010, 0.030);
uniform vec3 horizon_color : source_color = vec3(0.050, 0.100, 0.220);
uniform vec3 ground_color : source_color = vec3(0.020, 0.030, 0.050);
uniform vec3 aurora_low : source_color = vec3(0.10, 1.00, 0.45);
uniform vec3 aurora_high : source_color = vec3(0.65, 0.20, 0.90);
uniform float aurora_intensity = 1.2;
uniform float aurora_speed = 0.04;
uniform float star_brightness = 1.2;
// The same sky feeds ambient light and reflections (radiance cubemap). Full-strength aurora there
// tints everything green/purple, so it is damped in that pass; the visible sky is unchanged.
uniform float lighting_aurora_factor : hint_range(0.0, 1.0) = 0.12;

vec3 aurora(vec3 dir, float t) {
	vec3 col = vec3(0.0);
	if (dir.y < 0.01) {
		return col;
	}
	const int LAYERS = 18;
	for (int i = 0; i < LAYERS; i++) {
		float fi = float(i) / float(LAYERS);
		// Intersect the view ray with a stack of virtual planes.
		float h = (0.6 + fi * 0.9) / (dir.y + 0.15);
		vec2 q = dir.xz * h;
		vec2 w = vec2(q.x * 0.25 + sin(q.y * 0.18 + t * 3.0) * 0.8, q.y * 0.08 + t);
		float ribbon = 0.6 * vnoise2(w) + 0.4 * vnoise2(w * 2.1 + 5.0);
		float curtain = smoothstep(0.50, 0.72, ribbon);
		vec3 c = mix(aurora_low, aurora_high, smoothstep(0.5, 1.0, fi));
		col += c * curtain * (1.0 - fi * 0.7) * (3.2 / float(LAYERS));
	}
	return col * smoothstep(0.0, 0.25, dir.y);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = clamp(dir.y, -1.0, 1.0);

	vec3 base = mix(horizon_color, zenith_color, pow(clamp(up, 0.0, 1.0), 0.45));
	base = mix(base, ground_color, 1.0 - smoothstep(-0.15, 0.0, up));

	// Stars
	vec3 sp = dir * 230.0;
	float s = hash31(floor(sp));
	float star = smoothstep(0.9965, 1.0, s) * smoothstep(0.02, 0.3, up);
	float twinkle = 0.7 + 0.3 * sin(TIME * 3.0 + s * 60.0);
	vec3 stars = vec3(0.85, 0.92, 1.0) * star * twinkle * star_brightness * 2.0;

	float lit = AT_CUBEMAP_PASS ? lighting_aurora_factor : 1.0;
	vec3 au = aurora(dir, TIME * aurora_speed) * aurora_intensity * lit;

	// Faint aurora wash on the horizon so the glow reads as bouncing off the fjord.
	vec3 wash = aurora_low * 0.04 * exp(-abs(up) * 7.0) * aurora_intensity * lit;

	COLOR = base + stars + au + wash;
}
