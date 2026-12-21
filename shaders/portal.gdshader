// K-44 Phase Anchor surface (v2).
// - Elliptical aperture with a noisy dissolve edge that "opens" (open_amount 0 -> 1)
// - Live feed from the linked portal (off-axis camera, sampled in quad UV) with radial ripple refraction + chromatic aberration
// - Swirling energy fill when the other portal is not placed yet (linked_active = 0)
// - Hot animated rim with streaks and sparks (values > 1 so glow/bloom picks them up)
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_always;

#include "res://shaders/noise.gdshaderinc"

uniform sampler2D portal_tex : source_color, filter_linear;
uniform vec3 rim_color : source_color = vec3(0.10, 0.55, 1.00);
uniform float rim_width : hint_range(0.02, 0.4) = 0.14;
uniform float open_amount : hint_range(0.0, 1.0) = 1.0;
uniform float linked_active : hint_range(0.0, 1.0) = 1.0;
uniform float ripple_strength : hint_range(0.0, 0.1) = 0.02;
uniform float aberration : hint_range(0.0, 0.03) = 0.004;
uniform float energy_intensity : hint_range(0.5, 4.0) = 1.8;

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	float ang = atan(c.y, c.x);

	// Dissolving, wobbling boundary: wide wobble while opening, subtle once open.
	float n_edge = fbm2(c * 2.5 + vec2(TIME * 0.4, -TIME * 0.3));
	float wob = (n_edge - 0.5) * mix(0.45, 0.06, open_amount);
	float rr = r + wob;
	float limit = open_amount * 1.04;
	if (rr > limit) {
		discard;
	}
	float edge_dist = limit - rr;
	float rim = 1.0 - smoothstep(0.0, rim_width, edge_dist);
	float hot = 1.0 - smoothstep(0.0, rim_width * 0.3, edge_dist);

	// Radial ripples travelling toward the centre; stronger near the rim.
	vec2 dir = c / max(r, 0.0001);
	float rip = sin(r * 18.0 - TIME * 5.0) * (1.0 - r);
	vec2 off = dir * rip * ripple_strength * (0.03 + rim * 1.5); // calm in the middle, lively at the rim
	vec2 suv = UV + off; // the feed is the portal opening itself (off-axis camera), so it maps 1:1 onto the quad

	// Chromatic aberration grows toward the rim.
	vec2 ab = dir * aberration * (0.2 + rim * 2.5);
	vec3 view;
	view.r = texture(portal_tex, suv + ab).r;
	view.g = texture(portal_tex, suv).g;
	view.b = texture(portal_tex, suv - ab).b;

	// Swirling energy used as the "unlinked" fill.
	float a = (1.0 - r) * 3.0 + TIME * 0.8;
	mat2 rot = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	vec2 rc = rot * c;
	float energy = fbm2(rc * 3.0 + vec2(TIME * 0.2, 0.0));
	vec3 fill = mix(rim_color * 0.12, rim_color * 2.2, energy);
	fill += rim_color * (1.0 - smoothstep(0.0, 0.55, r)) * 0.8; // bright core

	vec3 inner = mix(fill, view, linked_active);
	inner = mix(inner, inner * (rim_color * 1.6 + 0.4), rim * 0.4);

	// Rim: streaks (integer multiplier keeps the atan seam invisible) + sparks.
	float streak = pow(max(0.0, sin(ang * 8.0 + TIME * 3.0 - r * 6.0)), 3.0);
	vec3 rim_col = rim_color * energy_intensity * (0.8 + 0.7 * streak);
	float spark = smoothstep(0.80, 0.95, fbm2(c * 14.0 + vec2(TIME * 2.0, TIME)));
	rim_col += vec3(1.0, 0.95, 0.85) * spark * 1.5;

	vec3 col = mix(inner, rim_col, rim);
	col += vec3(1.0) * hot * 0.9 + rim_color * hot * 1.2;

	ALBEDO = col;
}
