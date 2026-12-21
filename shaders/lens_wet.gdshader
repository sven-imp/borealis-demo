// Water droplets on the camera lens after surfacing. Same screen-pinned quad approach as
// underwater_post.gdshader, but alpha-blended and self-shaded (no screen-texture read: that texture
// is a copy taken before the transparent pass, so sampling it would paint over the water surface).
// `wet` (1 -> 0) is how many drops are left; they shrink and slide down a little as they dry.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, fog_disabled;

#include "res://shaders/noise.gdshaderinc"

uniform float wet : hint_range(0.0, 1.0) = 1.0;
uniform float aspect = 1.78;
uniform float drop_time = 0.0; // seconds since surfacing (drives the slide)

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

// One layer of drops on a grid. Returns rgb = shading, a = coverage.
vec4 drops(vec2 uv, float scale, float seed, float slide) {
	vec2 g = vec2(uv.x * aspect, uv.y) * scale;
	vec2 cell = floor(g);
	vec2 f = fract(g) - 0.5;
	vec2 r = hash22(cell + seed);
	float alive = step(hash21(cell + seed * 3.1), wet);              // fewer drops as it dries
	float size = mix(0.12, 0.34, r.x) * mix(0.5, 1.0, wet);
	vec2 c = (r - 0.5) * (0.7 - 2.0 * size);
	c.y += min(drop_time * slide * 0.1 * (0.4 + r.y), 0.14);         // slides down a little as it dries
	vec2 d = (f - c) * vec2(1.0, 0.8);                               // slightly teardrop
	float dist = length(d);
	float mask = (1.0 - smoothstep(size * 0.7, size, dist)) * alive;
	// dome normal, light from the upper left
	vec2 nxy = d / max(size, 0.01);
	float nz = sqrt(max(1.0 - dot(nxy, nxy), 0.0));
	vec3 n = normalize(vec3(nxy.x, -nxy.y, nz + 0.001));
	float spec = pow(max(dot(n, normalize(vec3(-0.5, 0.6, 0.65))), 0.0), 28.0);
	float edge = 1.0 - nz;
	// lens-like drop: dark rim, a little sky-coloured glow on the lower edge, hard highlight
	vec3 col = vec3(0.04, 0.07, 0.09) * (0.4 + edge) + vec3(0.45, 0.62, 0.7) * pow(max(-n.y, 0.0), 2.0) * 0.35;
	col += vec3(1.0) * spec;
	float a = mask * (0.18 + 0.5 * edge) + spec * mask * 0.9;
	return vec4(col, clamp(a, 0.0, 1.0));
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec4 a = drops(uv, 9.0, 1.7, 0.35);
	vec4 b = drops(uv + 0.37, 17.0, 4.3, 0.22);
	// composite the two layers (b under a)
	vec3 col = mix(b.rgb, a.rgb, a.a);
	float alpha = a.a + b.a * (1.0 - a.a);
	// a faint film of water over the whole lens right after surfacing
	float film = wet * wet * 0.06 * (0.6 + 0.4 * vnoise2(uv * 6.0 + drop_time * 0.2));
	col = mix(vec3(0.55, 0.7, 0.75), col, clamp(alpha * 4.0, 0.0, 1.0));
	ALBEDO = col;
	ALPHA = clamp(alpha + film, 0.0, 1.0);
}
