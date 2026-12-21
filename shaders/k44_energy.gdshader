// Energy flowing through the K-44 capacitor rod and emitter disc.
// Uses mesh-local position so it works on any part that has this material.
// The rod runs along local Z (Blender +Y becomes Godot -Z on import).
shader_type spatial;
render_mode unshaded;

#include "res://shaders/noise.gdshaderinc"

uniform vec3 tint : source_color = vec3(0.10, 0.55, 1.00);
uniform float intensity : hint_range(0.0, 6.0) = 2.5;
uniform float charge : hint_range(0.0, 1.0) = 0.4;
uniform float flow_speed = 1.6;

varying vec3 lp;

void vertex() {
	lp = VERTEX;
}

void fragment() {
	float f = fbm3(vec3(lp.x * 60.0, lp.y * 60.0, lp.z * 30.0 - TIME * flow_speed));
	float pulse = 0.75 + 0.25 * sin(TIME * 6.0 + lp.z * 40.0);
	vec3 col = tint * (0.4 + 1.6 * f) * intensity * (0.5 + charge) * pulse;
	col += vec3(1.0) * smoothstep(0.7, 1.0, f) * charge * 1.5; // white-hot filaments
	ALBEDO = col;
}
