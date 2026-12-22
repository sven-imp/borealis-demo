// Water on the camera lens after surfacing (v2).
// - A thin wet film that is blurred, slightly wavy and clears from the top in an uneven front
// - Large beads that grow, slide down in pause-and-go steps, shrink as they lose water, and leave
//   a thin refracting trail that fades behind them
// - Small static droplets that shrink away as the lens dries
// Every effect fades continuously (no hard on/off thresholds), so nothing pops in or out.
// Canvas-item overlay: it refracts the already rendered 3D frame, so it costs two texture reads.
shader_type canvas_item;
render_mode blend_mix;

#include "res://shaders/noise.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float wetness : hint_range(0.0, 1.0) = 0.0; // 1 just after surfacing -> 0 dry
uniform float since : hint_range(0.0, 60.0) = 0.0;  // seconds since surfacing
uniform float aspect = 1.7778;
uniform float refract_strength : hint_range(0.0, 2.0) = 1.0;

struct Drop {
	float body;   // 0..1 bead coverage
	float trail;  // 0..1 trail coverage
	vec2 lens;    // lens-space position inside the bead (-1..1)
};

// One column-based layer of sliding beads.
Drop drip_layer(vec2 a, float t, float cw, float seed, float amount) {
	Drop o = Drop(0.0, 0.0, vec2(0.0));
	float col = floor(a.x / cw);
	float cx = (fract(a.x / cw) - 0.5) * cw; // metres-ish (screen-height units) from column centre
	float r1 = hash21(vec2(col, seed));
	float r2 = hash21(vec2(col, seed + 17.0));
	float r3 = hash21(vec2(col, seed + 41.0));
	float r4 = hash21(vec2(col, seed + 73.0));
	// Soft per-column presence: wetter lens -> more columns active, and each fades in/out smoothly.
	float present = smoothstep(0.0, 0.12, amount - r1);
	if (present <= 0.0) {
		return o;
	}
	float speed = mix(0.035, 0.09, r2);
	float phase = t * speed + r3 * 3.0;
	float cyc = fract(phase);
	// Pause-and-go: the drop advances in a few steps and rests between them.
	float steps = mix(3.0, 6.0, r4);
	float k = cyc * steps;
	float s = (floor(k) + smoothstep(0.0, 0.35, fract(k))) / steps;
	float y = s * 1.2 - 0.08;
	// Lifetime envelope: grows at the start, thins out at the end of its run.
	float grow = smoothstep(0.0, 0.06, cyc);
	float fade = 1.0 - smoothstep(0.8, 1.0, cyc);
	float life = grow * fade * present;

	float wob = sin(a.y * 21.0 + r3 * 6.2832) * 0.0016 + sin(a.y * 9.0 + r2 * 6.2832) * 0.0018;
	float dx = (r2 - 0.5) * cw * 0.4 + wob;
	vec2 p = vec2(cx - dx, a.y - y);

	float rad = mix(0.009, 0.018, r3) * mix(0.6, 1.0, fade) * mix(0.4, 1.0, grow);
	// Teardrop: rounder at the bottom, pulled into a point above.
	float up = -p.y;
	float squeeze = 1.0 + 0.9 * smoothstep(0.0, rad * 2.2, up) * step(0.0, up);
	float d = length(vec2(p.x * squeeze, p.y * 0.85));
	o.body = (1.0 - smoothstep(rad * 0.82, rad, d)) * life;
	o.lens = vec2(p.x, p.y * 0.85) / max(rad, 0.0001);

	// Trail: grows from where the drop started, narrow, fading with distance and with the drop's life.
	float travelled = max(y + 0.08, 0.0) + 0.01;
	float tw = (0.0018 + 0.0012 * r1) * (1.0 + 0.4 * sin(a.y * 33.0 + r1 * 20.0));
	float along = smoothstep(0.0, rad * 1.2, up) * (1.0 - smoothstep(0.08, 0.34, up))
		* (1.0 - smoothstep(travelled * 0.9, travelled, up));
	o.trail = (1.0 - smoothstep(tw * 0.4, tw, abs(p.x))) * along * life * 0.8;
	return o;
}

void fragment() {
	vec2 uv = UV;
	vec2 a = vec2(uv.x * aspect, uv.y);
	float w = wetness;

	// Film: uneven clearing front, noisy edge, blurred and slightly wobbling.
	float front = since * 0.1 + (vnoise2(vec2(a.x * 3.5, 1.7)) - 0.5) * 0.22;
	float film = smoothstep(0.0, 0.22, uv.y - front) * smoothstep(0.0, 0.6, w);
	float film_n = vnoise2(a * 6.0 + vec2(0.0, since * 0.12));
	film *= 0.7 + 0.3 * film_n;

	Drop L1 = drip_layer(a, since, 0.105, 3.0, 0.8 * w + 0.05);
	Drop L2 = drip_layer(a + vec2(0.047, 0.0), since * 0.85 + 5.0, 0.064, 11.0, 0.6 * w);

	// Static beads: always smoothly sized, never switched on/off.
	vec2 sg = a * 20.0;
	vec2 sid = floor(sg);
	vec2 sf = fract(sg) - 0.5;
	float sr = hash21(sid + 71.0);
	vec2 so = (hash22(sid + 5.0) - 0.5) * 0.4;
	float sd = length(sf - so) / 20.0;
	float dry = smoothstep(0.0, 0.7, w - sr * 0.6); // bigger ones last longer
	float srad = mix(0.0035, 0.010, sr) * dry;
	float sbody = 1.0 - smoothstep(srad * 0.8, max(srad, 0.00005), sd);
	sbody *= step(0.00005, srad);
	sbody *= smoothstep(0.15, 0.35, 1.0 - sr * 0.8); // only part of the cells carry a bead
	vec2 slens = (sf - so) / 20.0 / max(srad, 0.0001);

	// Combine: the biggest-coverage bead decides the lens; trails add a faint wet streak.
	float body = max(max(L1.body, L2.body), sbody);
	vec2 lens = L1.body >= L2.body ? L1.lens : L2.lens;
	lens = max(L1.body, L2.body) >= sbody ? lens : slens;
	float trail = max(L1.trail, L2.trail);

	// Refraction: a bead is a tiny lens that flips the image (offset opposite to the position in
	// the bead, strongest at the edge); trails and film only blur and shift slightly.
	float ll = clamp(length(lens), 0.0, 1.0);
	vec2 bead_off = -lens * (0.35 + 0.65 * ll) * 0.035 * refract_strength * vec2(1.0 / aspect, 1.0);
	vec2 film_off = vec2(film_n - 0.5, vnoise2(a * 6.0 + 9.0) - 0.5) * 0.006 * film;
	vec3 inside = textureLod(screen_tex, SCREEN_UV + bead_off, 0.6).rgb;
	vec3 sheet = textureLod(screen_tex, SCREEN_UV + film_off, 2.6).rgb;
	vec3 streak = textureLod(screen_tex, SCREEN_UV + vec2(film_off.x * 2.0, 0.0), 1.2).rgb;

	// Shade the bead: dark fresnel rim, brightened focus inside, specular glint up-left.
	float rim = smoothstep(0.55, 1.0, ll);
	vec3 bead = inside * (1.0 + 0.25 * (1.0 - ll)) * (1.0 - 0.35 * rim);
	float glint = smoothstep(0.82, 1.0, 1.0 - length(lens - vec2(-0.38, -0.42)) * 2.2);
	bead += vec3(0.85, 0.93, 1.0) * glint * 0.55;
	bead += vec3(0.5, 0.65, 0.9) * rim * 0.04; // faint sky-coloured rim light

	vec3 col = sheet;
	col = mix(col, streak, clamp(trail * 1.4, 0.0, 1.0));
	col = mix(col, bead, body);

	float alpha = max(film * 0.75, max(trail * 0.55, body * 0.96));
	COLOR = vec4(col, clamp(alpha, 0.0, 1.0));
}
