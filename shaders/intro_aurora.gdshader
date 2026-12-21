// Full-screen aurora backdrop for the intro sequence (canvas_item). `intensity` fades it in.
shader_type canvas_item;

uniform float intensity : hint_range(0.0, 1.0) = 1.0;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
			mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + 11.7;
		a *= 0.5;
	}
	return s;
}

void fragment() {
	vec2 uv = UV;
	float t = TIME;
	vec3 sky = mix(vec3(0.004, 0.008, 0.02), vec3(0.02, 0.05, 0.10), smoothstep(0.0, 1.0, uv.y));

	// stars
	vec2 sg = floor(uv * vec2(160.0, 90.0));
	float star = step(0.9965, hash(sg)) * (0.5 + 0.5 * sin(t * 2.0 + hash(sg + 3.0) * 20.0));
	sky += vec3(0.8, 0.9, 1.0) * star * (1.0 - smoothstep(0.2, 0.75, uv.y)) * 0.8;

	// curtain: a wavy band whose brightness is broken into vertical rays
	float warp = fbm(vec2(uv.x * 2.2, t * 0.05)) * 1.6;
	float bandc = 0.34 + 0.10 * sin(uv.x * 3.1 + t * 0.12) + 0.08 * warp;
	float band = exp(-pow((uv.y - bandc) * 3.4, 2.0));
	band *= 0.4 + 0.6 * smoothstep(0.0, 0.5, uv.y); // fades out towards the horizon at the bottom of the band
	float rays = 0.45 + 0.55 * vnoise(vec2(uv.x * 55.0 + warp * 9.0, t * 0.25));
	float pulse = 0.75 + 0.25 * sin(t * 0.35 + uv.x * 2.0);
	vec3 green = vec3(0.12, 1.0, 0.52);
	vec3 violet = vec3(0.50, 0.30, 1.0);
	vec3 teal = vec3(0.10, 0.80, 0.90);
	float h = clamp((uv.y - bandc) * 3.0 + 0.5 + 0.3 * vnoise(vec2(uv.x * 4.0, t * 0.1)), 0.0, 1.0);
	vec3 aur = mix(violet, mix(green, teal, 0.3), smoothstep(0.0, 0.7, 1.0 - h));
	vec3 col = sky + aur * band * rays * pulse * intensity * 0.95;

	// soft vignette
	float v = 1.0 - smoothstep(0.35, 1.15, length((uv - 0.5) * vec2(1.2, 1.0)));
	COLOR = vec4(col * mix(0.55, 1.0, v), 1.0);
}
