class_name PlayerBody
extends Node3D
## The player's own body (models/player_body.glb, built by tools/build_player.py).
## It lives on render layer 8, which the player's camera does not draw (first person), but portal
## cameras and the water reflection camera do: step in front of a portal or look into the pit and
## you see yourself. Animated procedurally: walk/run swing, head pitch follows the camera,
## crouch squash, and a face-down swimming pose.

const MODEL := preload("res://models/player_body.glb")
const HIP_Y := 0.92

var player: Player
var pivot: Node3D ## rotates the whole body about the hips (swim pose)
var root: Node3D
var head: Node3D
var arm_l: Node3D
var arm_r: Node3D
var leg_l: Node3D
var leg_r: Node3D
var _phase := 0.0
var _swing := 0.0
var _tilt := 0.0


func setup(p_player: Player) -> void:
	player = p_player
	pivot = Node3D.new()
	pivot.position.y = HIP_Y
	add_child(pivot)
	root = MODEL.instantiate() as Node3D
	root.position.y = -HIP_Y
	pivot.add_child(root)
	_set_layers(root)
	head = root.find_child("Head", true, false) as Node3D
	arm_l = root.find_child("ArmL", true, false) as Node3D
	arm_r = root.find_child("ArmR", true, false) as Node3D
	leg_l = root.find_child("LegL", true, false) as Node3D
	leg_r = root.find_child("LegR", true, false) as Node3D


func _set_layers(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		mi.layers = Portal.PLAYER_BIT
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children():
		_set_layers(c)


func _process(delta: float) -> void:
	if player == null or head == null:
		return
	var hs := Vector2(player.velocity.x, player.velocity.z).length()
	var swimming := player.in_water
	var on_ground := player.is_on_floor() and not swimming

	# Stride: phase advances with speed; swing amplitude saturates around a run.
	var want_swing := clampf(hs / 5.0, 0.0, 1.0) * (0.75 if on_ground else 0.35)
	_swing = lerpf(_swing, want_swing, clampf(delta * 10.0, 0.0, 1.0))
	_phase += hs * delta * (1.9 if swimming else 2.4)
	var s := sin(_phase)
	var s2 := sin(_phase + PI)
	leg_l.rotation.x = s * _swing
	leg_r.rotation.x = s2 * _swing
	arm_l.rotation.x = s2 * _swing * 0.8
	arm_r.rotation.x = s * _swing * 0.4 - 0.45 # right arm stays forward, holding the tool
	arm_l.rotation.x = clampf(arm_l.rotation.x, -1.0, 1.0)

	# Head follows the camera pitch.
	head.rotation.x = player.pitch

	# Crouch: squash towards the crouch height; swimming: tilt face-down about the hips.
	var crouch := smoothstep(0.0, 1.0, player.crouch_t)
	var c := lerpf(1.0, 0.62, crouch)
	root.scale.y = c
	pivot.position.y = HIP_Y * c # feet stay on the floor
	root.position.y = -HIP_Y * c
	_tilt = lerpf(_tilt, -1.05 if swimming else 0.0, clampf(delta * 5.0, 0.0, 1.0))
	pivot.rotation.x = _tilt
	if swimming:
		leg_l.rotation.x = sin(_phase * 1.6 + Time.get_ticks_msec() * 0.004) * 0.35
		leg_r.rotation.x = -leg_l.rotation.x
