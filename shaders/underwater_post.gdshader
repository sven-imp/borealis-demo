// Fullscreen underwater look. Put this on a 2x2 QuadMesh that is a child of the camera
// (the vertex stage pins it to the screen). Shows only while the camera is below the surface.
//   - per-channel absorption (red dies first, blue-green survives) + depth fog
//   - murk: distant objects blur (mip bias by distance)
//   - screen wobble from the surface waves
//   - volumetric light shafts: a short ray-march that picks up caustic-like noise under the surface
//   - darker the deeper you are, plus a soft vignette
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, fog_disabled;

#include "res://shaders/noise.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;

uniform float strength : hint_range(0.0, 1.0) = 1.0;
uniform float water_y = -0.6;
uniform float depth_below = 0.5; // how far the camera is under the surface (metres)

uniform vec3 shallow_color : source_color = vec3(0.08, 0.38, 0.45);
uniform vec3 deep_color : source_color = vec3(0.004, 0.03, 0.06);
uniform vec3 absorption = vec3(0.55, 0.16, 0.09); // per metre, for R, G, B
uniform float fog_density : hint_range(0.0, 0.5) = 0.10;
uniform float murk_blur : hint_range(0.0, 0.4) = 0.12;
uniform float wobble : hint_range(0.0, 0.03) = 0.004;
uniform vec3 shaft_color : source_color = vec3(0.45, 0.85, 0.95);
uniform float shaft_intensity : hint_range(0.0, 3.0) = 0.9;
uniform float vignette : hint_range(0.0, 1.0) = 0.45;
uniform float dispersion : hint_range(0.0, 0.02) = 0.004;        // colour fringing toward the screen edges
uniform float snow_amount : hint_range(0.0, 2.0) = 1.0;          // suspended particles ("marine snow")
uniform vec3 light_dir = vec3(0.42, 0.62, 0.66);                 // towards the moon (matches main.gd)
uniform float scatter_intensity : hint_range(0.0, 2.0) = 0.7;    // glow when looking toward the light above

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0); // full screen, at the near plane
}

void fragment() {
	// ---- Wobble ----
	vec2 uv = SCREEN_UV;
	vec2 w = vec2(sin(uv.y * 22.0 + TIME * 1.7) + sin(uv.y * 9.0 - TIME * 1.1),
			cos(uv.x * 18.0 + TIME * 1.4) + cos(uv.x * 7.0 + TIME * 0.9)) * 0.5;
	w += vec2(vnoise2(uv * 6.0 + TIME * 0.3), vnoise2(uv * 6.0 + 9.1 - TIME * 0.3)) - 0.5;
	uv = clamp(uv + w * wobble * strength, vec2(0.001), vec2(0.999));

	// ---- Distance of this pixel from the camera ----
	float d = textureLod(depth_tex, uv, 0.0).x;
	float dist = 80.0; // sky / nothing behind
	if (d > 0.00001) {
		vec4 vp4 = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, d, 1.0);
		dist = min(length(vp4.xyz / vp4.w), 80.0);
	}

	// World-space view ray for this pixel (independent of depth)
	vec4 rp = INV_PROJECTION_MATRIX * vec4(uv * 2.0 - 1.0, 0.5, 1.0);
	vec3 ray_w = normalize((INV_VIEW_MATRIX * vec4(normalize(rp.xyz / rp.w), 0.0)).xyz);

	// ---- Absorption, murk and fog ----
	float lod = clamp(dist * murk_blur, 0.0, 3.0) * strength;
	// Slight chromatic dispersion: red/blue sampled at opposite offsets, growing toward the edges.
	vec2 cdir = (uv - 0.5);
	vec2 coff = cdir * dispersion * (0.4 + dot(cdir, cdir) * 3.0) * strength;
	vec3 scene = vec3(textureLod(screen_tex, uv + coff, lod).r,
			textureLod(screen_tex, uv, lod).g,
			textureLod(screen_tex, uv - coff, lod).b);
	vec3 col = scene * exp(-absorption * dist);
	float dfac = clamp(depth_below / 4.0, 0.0, 1.0);
	vec3 fog_col = mix(shallow_color, deep_color, dfac);
	col = mix(col, fog_col, 1.0 - exp(-dist * fog_density));
	col *= mix(1.0, 0.55, dfac);

	// ---- Light shafts (short ray-march from the camera to this pixel) ----
	const int STEPS = 10;
	vec3 ro = CAMERA_POSITION_WORLD;
	float march_len = min(dist, 24.0);
	float jitter = hash21(FRAGCOORD.xy + fract(TIME) * 10.0);
	float acc = 0.0;
	for (int i = 0; i < STEPS; i++) {
		float s = (float(i) + jitter) / float(STEPS) * march_len;
		vec3 p = ro + ray_w * s;
		float below = water_y - p.y;
		if (below > 0.0) {
			float shaft = vnoise2(p.xz * 0.45 + vec2(TIME * 0.05, 0.0));
			shaft = smoothstep(0.35, 0.8, shaft + 0.35 * vnoise2(p.xz * 1.3 - TIME * 0.08));
			acc += shaft * exp(-below * 0.35);
		}
	}
	acc *= march_len / float(STEPS) * 0.08;
	col += shaft_color * acc * shaft_intensity;

	// ---- Forward scattering: the water glows where you look up toward the moon ----
	float toward = pow(clamp(dot(ray_w, normalize(light_dir)), 0.0, 1.0), 5.0);
	col += shaft_color * toward * scatter_intensity * exp(-depth_below * 0.35) * 0.35 * strength;

	// ---- Suspended particles: three parallax layers, hidden behind nearer geometry, brighter in shafts ----
	vec3 flakes = vec3(0.0);
	for (int l = 0; l < 3; l++) {
		float fl = float(l);
		float zl = 1.2 + fl * 2.6;             // layer distance from the camera (m)
		float cells = 26.0 + fl * 22.0;
		vec2 puv = SCREEN_UV * vec2(cells * (VIEWPORT_SIZE.x / VIEWPORT_SIZE.y), cells);
		// Particles drift slowly upward and sway, and shift with the camera yaw for parallax.
		puv += vec2(sin(TIME * 0.3 + fl * 2.0) * 0.4 + ray_w.x * 40.0 / zl, -TIME * (0.25 + 0.1 * fl) + ray_w.y * 30.0 / zl);
		vec2 cid = floor(puv);
		vec2 cf = fract(puv) - 0.5;
		vec2 off = (hash22(cid + fl * 31.0) - 0.5) * 0.6;
		float rnd = hash21(cid + 7.0 * fl);
		float rad = mix(0.03, 0.09, rnd) * (1.0 - fl * 0.2);
		float dd = length(cf - off);
		float f = (1.0 - smoothstep(rad * 0.4, rad, dd)) * step(0.55, rnd);
		f *= step(zl, dist) * (0.4 + 0.6 * sin(TIME * (1.0 + rnd * 2.0) + rnd * 20.0) * 0.5 + 0.3);
		f *= exp(-zl * fog_density * 2.5);
		flakes += mix(shallow_color * 2.0, shaft_color, 0.5) * f * (0.5 + 0.9 * clamp(acc * 6.0, 0.0, 1.0));
	}
	col += flakes * snow_amount * 0.55 * strength * mix(1.0, 0.45, dfac);

	// ---- Vignette ----
	vec2 vc = SCREEN_UV * 2.0 - 1.0;
	col *= 1.0 - vignette * dot(vc, vc) * 0.5;

	ALBEDO = mix(textureLod(screen_tex, SCREEN_UV, 0.0).rgb, col, strength);
	ALPHA = 1.0; // forces the transparent pass so the screen texture is available
}
