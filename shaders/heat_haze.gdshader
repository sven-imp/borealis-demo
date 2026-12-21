// Heat-haze / steam column for geothermal vents. Put it on a vertical QuadMesh
// (the demo uses two crossed quads). Distorts the scene behind it and adds soft steam.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

#include "res://shaders/noise.gdshaderinc"

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float distortion : hint_range(0.0, 0.1) = 0.03;
uniform float speed = 0.8;
uniform float steam_amount : hint_range(0.0, 1.0) = 0.6;
uniform vec3 steam_color : source_color = vec3(0.85, 0.90, 0.95);

void fragment() {
	float rise = 1.0 - UV.y; // 0 at the vent, 1 at the top of the quad
	vec2 q = vec2(UV.x * 3.0, UV.y * 5.0 + TIME * speed);
	float n = fbm2(q);
	float n2 = fbm2(q * 2.1 + 7.0 - vec2(TIME * 0.3, 0.0));

	float edge_x = 1.0 - abs(UV.x * 2.0 - 1.0);
	float mask = smoothstep(0.0, 0.5, edge_x)
		* (1.0 - smoothstep(0.55, 1.0, rise))
		* smoothstep(0.0, 0.05, rise);

	vec2 off = (vec2(n, n2) - 0.5) * distortion * mask;
	vec3 scene = textureLod(screen_tex, SCREEN_UV + off, 0.0).rgb;

	float steam = smoothstep(0.45, 0.80, n * 0.6 + n2 * 0.5) * steam_amount * mask;
	ALBEDO = mix(scene, steam_color, steam);
	ALPHA = clamp(mask, 0.0, 1.0);
}
