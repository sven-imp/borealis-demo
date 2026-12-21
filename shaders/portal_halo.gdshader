// Additive glow ring behind a portal. Put it on a QuadMesh scaled `quad_scale` times larger
// than the portal surface, sitting just in front of the wall behind it.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add;

#include "res://shaders/noise.gdshaderinc"

uniform vec3 glow_color : source_color = vec3(0.10, 0.55, 1.00);
uniform float intensity : hint_range(0.0, 6.0) = 2.0;
uniform float open_amount : hint_range(0.0, 1.0) = 1.0;
uniform float quad_scale = 1.6;

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	if (r > 1.0) {
		discard;
	}
	float portal_r = 1.0 / quad_scale; // where the portal ellipse edge sits in this quad
	float edge = r - portal_r * open_amount;
	float flick = 0.75 + 0.5 * fbm2(c * 4.0 + vec2(TIME * 1.5, -TIME));
	float glow = exp(-max(edge, 0.0) * 16.0) * flick;
	glow *= 1.0 - smoothstep(0.55, 0.95, r); // reach exactly zero well inside the quad border
	ALBEDO = glow_color * glow * intensity * open_amount;
}
