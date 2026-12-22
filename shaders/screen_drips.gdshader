// Water running down the camera after surfacing: a thin wet film that clears from the top, big beads
// sliding down in stop-and-go jumps and leaving narrow trails, and a few small static droplets.
// Canvas-item overlay: it samples the already rendered 3D frame for real refraction, so no
// extra 3D passes are needed and portal cameras never see it.
shader_type canvas_item;
render_mode blend_mix;

#include "res://shaders/noise.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float wetness : hint_range(0.0, 1.0) = 0.0; // 1 just after surfacing -> 0 dry
uniform float since : hint_range(0.0, 60.0) = 0.0;  // seconds since surfacing (drives sliding)
uniform float aspect = 1.7778;
uniform float refract_strength = 0.9;

// One layer of sliding drops. Returns (mask, refraction.x, refraction.y, trail mask).
vec4 drip_layer(vec2 a, float t, float cw, float seed, float amount) {
	float col = floor(a.x / cw);
	float cx = fract(a.x / cw) - 0.5;
	float r1 = hash21(vec2(col, seed));
	float r2 = hash21(vec2(col, seed + 17.0));
	float r3 = hash21(vec2(col, seed + 41.0));
	if (r1 > amount) {
		return vec4(0.0);
	}
	float speed = mix(0.05, 0.13, r2);
	float phase = t * speed + r3 * 4.0;
	float s = fract(phase);
	// Stop-and-go: slow start, quick slide, hesitate again.
	s = mix(s, s * s * (3.0 - 2.0 * s), 0.75);
	float y = s * 1.25 - 0.1; // top (0) to just past the bottom (1)
	// Beads only start after a short delay so the film clears first.
	float born = smoothstep(0.0, 0.6, t - r1 * 3.0);
	float wob = sin(a.y * 24.0 + r3 * 6.28) * 0.0025;
	float dx = (r2 - 0.5) * 0.5 * cw + wob;
	vec2 p = vec2(cx * cw - dx, a.y - y);
	float rad = mix(0.010, 0.020, r3);
	// Slightly elongated drop (taller than wide).
	float d = length(vec2(p.x * 1.15, p.y * 0.8));
	float drop = 1.0 - smoothstep(rad * 0.7, rad, d);
	// Trail left above the bead.
	float up = -p.y; // positive above the bead
	float tw = 0.0026 + 0.0012 * r1;
	float trail = (1.0 - smoothstep(tw * 0.5, tw, abs(p.x))) * step(0.0, up)
		* (1.0 - smoothstep(0.05, 0.32, up)) * 0.55;
	// Lens-like offset: inside the bead the image is flipped/magnified.
	vec2 refr = -p / max(rad, 0.0001) * drop;
	return vec4(drop * born, refr.x * born, refr.y * born, trail * born);
}

void fragment() {
	vec2 uv = UV;
	vec2 a = vec2(uv.x * aspect, uv.y);
	float w = wetness;

	// Film: clears from the top downward while it runs off.
	float clear_y = since * 0.11;
	float film = clamp((uv.y - clear_y) / 0.18, 0.0, 1.0) * w * w;
	float film_n = vnoise2(a * 7.0 + vec2(0.0, since * 0.15));
	film *= 0.65 + 0.35 * film_n;

	vec4 L1 = drip_layer(a, since, 0.115, 3.0, 0.55 * w + 0.1);
	vec4 L2 = drip_layer(a + vec2(0.06, 0.0), since * 0.8 + 5.0, 0.07, 11.0, 0.45 * w);

	// Static beads that slowly shrink as the water evaporates.
	vec2 sg = a * 22.0;
	vec2 sid = floor(sg);
	vec2 sf = fract(sg) - 0.5;
	float sr = hash21(sid + 71.0);
	vec2 so = (hash22(sid + 5.0) - 0.5) * 0.5;
	float sd = length(sf - so) / 22.0;
	float srad = mix(0.004, 0.011, sr) * smoothstep(0.0, 0.8, w - sr * 0.7);
	float sdrop = (1.0 - smoothstep(srad * 0.7, max(srad, 0.0001), sd)) * step(sr, 0.35 + 0.4 * w);
	vec2 sref = -(sf - so) / 22.0 / max(srad, 0.0001) * sdrop;

	float mask = clamp(max(max(L1.x, L2.x), sdrop), 0.0, 1.0);
	float trail = clamp(max(L1.w, L2.w), 0.0, 1.0);
	vec2 refr = L1.yz + L2.yz + sref;

	// Refracted, slightly blurred picture inside beads; a blurred sheet for the film and trails.
	vec2 suv = SCREEN_UV + refr * refract_strength * 0.05 * vec2(1.0 / aspect, 1.0) * 6.0;
	vec3 sharp_c = textureLod(screen_tex, suv, 0.8).rgb;
	vec3 soft_c = textureLod(screen_tex, SCREEN_UV + vec2(0.0, film_n * 0.004), 3.0).rgb;
	vec3 col = mix(soft_c, sharp_c, mask);

	// Shading: dark rim at the bead's lower edge, bright specular on the upper edge.
	float rim = clamp(length(refr), 0.0, 1.0);
	float spec = smoothstep(0.55, 1.0, -refr.y + refr.x * 0.4) * mask;
	col *= 1.0 - 0.28 * rim * mask;
	col += vec3(0.8, 0.9, 1.0) * spec * 0.35;
	col += vec3(0.55, 0.7, 0.9) * trail * 0.05;

	float alpha = clamp(max(mask * 0.97, max(trail * 0.5, film * 0.8)), 0.0, 1.0);
	COLOR = vec4(col, alpha);
}
