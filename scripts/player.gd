class_name Player
extends CharacterBody3D
## First-person controller: walk / sprint / jump, smooth crouch with dynamic capsule
## resizing (Jolt), and a smooth optical zoom (FOV transition).

@export var walk_speed := 5.0
@export var sprint_speed := 8.0
@export var crouch_speed := 2.5
@export var jump_velocity := 5.0
@export var mouse_sensitivity := 0.0022
@export var normal_fov := 75.0
@export var zoom_fov := 22.0

const STAND_H := 1.8
const CROUCH_H := 1.0
const RADIUS := 0.35
const SWIM_SPEED := 3.2
# Bunnyhopping (Source-style movement). Friction is skipped on the frame you jump, and the air
# wish-speed cap is tiny, so turning while strafing in the air keeps adding speed.
const GROUND_FRICTION := 6.0
const GROUND_ACCEL := 10.0
const AIR_ACCEL := 14.0
const AIR_CAP := 1.0
const MAX_HOP_SPEED := 20.0

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var head: Node3D
var camera: Camera3D
var shape: CapsuleShape3D
var col: CollisionShape3D
var spawn_point := Vector3(0, 0.1, 6.0)
var pitch := 0.0
var crouch_t := 0.0
var zoom_t := 0.0

## Emitted when the body enters or leaves the water (pos is on the surface, strength 0..1).
signal splashed(pos: Vector3, strength: float)
## Esc pressed while playing: main.gd opens the pause menu.
signal pause_requested

# Water volume (set by main.gd): a rectangle in XZ with its surface at water_y.
var water_y := -0.6
var water_rect := Rect2(-5.0, -5.0, 10.0, 10.0)
var water_active := true ## false while the water is frozen solid
var in_water := false
var controls_enabled := true ## false in the menus: no look, no movement input
var bunnyhop := true ## Source-style air control + hold Space to keep hopping (setting)
var speed_fov := 0.0 ## extra FOV from speed, smoothed
var sprinting := false ## true while sprinting on the move (read by the viewmodel animation)
var look_delta := Vector2.ZERO ## mouse movement since the viewmodel last consumed it (for weapon sway)
var head_under := false
var submersion := 0.0


func _ready() -> void:
	spawn_point = global_position
	safe_margin = 0.002
	shape = CapsuleShape3D.new()
	shape.radius = RADIUS
	shape.height = STAND_H
	col = CollisionShape3D.new()
	col.shape = shape
	col.position.y = STAND_H * 0.5
	add_child(col)

	head = Node3D.new()
	head.position.y = STAND_H - 0.2
	add_child(head)

	camera = Camera3D.new()
	camera.fov = normal_fov
	camera.near = 0.01
	camera.far = 400.0
	head.add_child(camera)
	camera.current = true


func _key(k: Key) -> bool:
	return controls_enabled and Input.is_physical_key_pressed(k)


func _unhandled_input(event: InputEvent) -> void:
	if not controls_enabled:
		return
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		pause_requested.emit()
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sens := mouse_sensitivity * (camera.fov / normal_fov) # finer aim while zoomed
		look_delta += event.relative
		rotate_y(-event.relative.x * sens)
		pitch = clampf(pitch - event.relative.y * sens, deg_to_rad(-89.0), deg_to_rad(89.0))
		head.rotation.x = pitch


func set_look(direction: Vector3) -> void:
	rotation.y = atan2(-direction.x, -direction.z)
	pitch = asin(clampf(direction.y, -1.0, 1.0))
	head.rotation.x = pitch


func _can_stand() -> bool:
	var from := global_position + Vector3.UP * (CROUCH_H + 0.05)
	var to := global_position + Vector3.UP * (STAND_H + 0.05)
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, [get_rid()])
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _physics_process(delta: float) -> void:
	var want_crouch := _key(KEY_CTRL) or _key(KEY_C)
	if not want_crouch and crouch_t > 0.0 and not _can_stand():
		want_crouch = true
	crouch_t = move_toward(crouch_t, 1.0 if want_crouch else 0.0, delta * 7.0)
	var h := lerpf(STAND_H, CROUCH_H, smoothstep(0.0, 1.0, crouch_t))
	shape.height = h
	col.position.y = h * 0.5
	head.position.y = h - 0.2

	var want_zoom := _key(KEY_Z)
	zoom_t = move_toward(zoom_t, 1.0 if want_zoom else 0.0, delta * 6.0)
	var hs := Vector2(velocity.x, velocity.z).length()
	speed_fov = lerpf(speed_fov, clampf((hs - sprint_speed) * 0.7, 0.0, 6.0) if bunnyhop else 0.0, clampf(delta * 4.0, 0.0, 1.0))
	camera.fov = lerpf(normal_fov + speed_fov, zoom_fov, smoothstep(0.0, 1.0, zoom_t))

	_failsafe()
	_update_water()
	if in_water:
		_swim(delta)
		return

	var jumped := false
	if not is_on_floor():
		velocity.y -= gravity * delta
	elif _key(KEY_SPACE) and crouch_t < 0.3:
		velocity.y = jump_velocity # holding Space re-jumps the instant you land (auto-hop)
		jumped = true

	var ix := float(_key(KEY_D)) - float(_key(KEY_A))
	var iz := float(_key(KEY_S)) - float(_key(KEY_W))
	var dir := (global_transform.basis * Vector3(ix, 0.0, iz)).normalized()

	var speed := walk_speed
	if crouch_t > 0.5:
		speed = crouch_speed
	elif _key(KEY_SHIFT):
		speed = sprint_speed
	sprinting = speed == sprint_speed and dir != Vector3.ZERO

	if bunnyhop:
		_move_source(dir, speed, delta, jumped)
	else:
		var accel := 40.0 if is_on_floor() else 8.0
		velocity.x = move_toward(velocity.x, dir.x * speed, accel * delta)
		velocity.z = move_toward(velocity.z, dir.z * speed, accel * delta)
	move_and_slide()


## Source-style ground / air movement. `jumped` skips friction on the hop frame so speed carries
## from one hop to the next; in the air the wish-speed cap means only the strafe component adds speed.
func _move_source(dir: Vector3, max_speed: float, delta: float, jumped: bool) -> void:
	var grounded := is_on_floor() and not jumped
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	if grounded:
		var sp := hv.length()
		if sp > 0.01:
			var drop := maxf(sp, 2.0) * GROUND_FRICTION * delta
			hv *= maxf(sp - drop, 0.0) / sp
	if dir != Vector3.ZERO:
		var wish := max_speed if grounded else minf(max_speed, AIR_CAP)
		var add := wish - hv.dot(dir)
		if add > 0.0:
			var accel := GROUND_ACCEL if grounded else AIR_ACCEL
			hv += dir * minf(accel * max_speed * delta, add)
	if hv.length() > MAX_HOP_SPEED:
		hv = hv.normalized() * MAX_HOP_SPEED
	velocity.x = hv.x
	velocity.z = hv.z


## Last line of defence against ever ending up outside the level (tunnelling, a portal
## closing while you are inside a wall...): clamp speed and respawn if out of bounds.
func _failsafe() -> void:
	velocity = velocity.limit_length(35.0) # fast enough to fall hard, slow enough never to tunnel
	var p := global_position
	if absf(p.x) > 11.7 or absf(p.z) > 11.7 or p.y < -4.0 or p.y > 8.0:
		global_position = spawn_point
		velocity = Vector3.ZERO


func _update_water() -> void:
	var p := global_position
	var inside := water_active and water_rect.has_point(Vector2(p.x, p.z))
	submersion = clampf((water_y - p.y) / STAND_H, 0.0, 1.0) if inside else 0.0
	var was := in_water
	in_water = submersion > 0.4
	head_under = inside and camera.global_position.y < water_y
	if in_water and not was:
		splashed.emit(Vector3(p.x, water_y, p.z), clampf(absf(velocity.y) / 8.0, 0.15, 1.0))
	elif was and not in_water:
		splashed.emit(Vector3(p.x, water_y, p.z), 0.25)


## Swimming: W/A/S/D move (along the view direction while the head is under), Space up,
## Ctrl/C down, Shift faster. Idle = tread water at the surface. Pushing against a ledge
## with Space (head above water) hops you out.
func _swim(delta: float) -> void:
	var ix := float(_key(KEY_D)) - float(_key(KEY_A))
	var iz := float(_key(KEY_S)) - float(_key(KEY_W))
	var vert := float(_key(KEY_SPACE)) \
		- float(_key(KEY_CTRL) or _key(KEY_C))
	var src := camera.global_transform.basis if head_under else global_transform.basis
	var wish := src * Vector3(ix, 0.0, iz) + Vector3.UP * vert
	if wish.length() > 1.0:
		wish = wish.normalized()
	var speed := SWIM_SPEED * (1.5 if _key(KEY_SHIFT) else 1.0)
	var target := wish * speed
	if wish.length_squared() < 0.0004:
		var float_feet_y := water_y - (STAND_H - 0.55) # eyes end up just above the surface
		if global_position.y > float_feet_y - 1.2:
			target.y = clampf((float_feet_y - global_position.y) * 2.0, -1.0, 1.0)
		else:
			target.y = -0.5 # nothing holding you up: sink slowly
	velocity = velocity.lerp(target, 1.0 - exp(-4.0 * delta))
	if is_on_wall() and not head_under and _key(KEY_SPACE):
		velocity.y = maxf(velocity.y, 7.5)
	move_and_slide()
