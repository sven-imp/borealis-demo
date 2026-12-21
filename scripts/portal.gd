class_name Portal
extends Node3D
## One end of a Phase Anchor pair. Owns a SubViewport + Camera3D that renders the view
## from the linked portal; portal.gdshader paints that feed onto this surface, and
## portal_halo.gdshader adds an additive glow ring behind it.

static var FLIP := Basis(Vector3.UP, PI)
const SIZE := Vector2(1.2, 2.2)
const HALO_SCALE := 1.6
const MAX_RENDER_DISTANCE := 40.0
const LIGHT_ENERGY := 2.6
const LIGHT_RANGE := 7.5

var linked: Portal
var host: PhysicsBody3D # the body this portal is mounted on (collision is relaxed near it)
var active := false
var prev_local := Vector3.ZERO
var has_prev := false
var viewport_scale := 0.75
var res_scale := 1.0 ## quality preset multiplier on the feed resolution
var rim_color := Color.WHITE

var viewport: SubViewport
var cam: Camera3D
var surface: MeshInstance3D
var halo: MeshInstance3D
var mat: ShaderMaterial
var halo_mat: ShaderMaterial
var open_tween: Tween
var light: OmniLight3D # the portal glows: tinted light spilling onto the wall, floor and player
var open_v := 0.0


func setup(shader: Shader, halo_shader: Shader, p_rim: Color, lite_env: Environment) -> void:
	rim_color = p_rim
	viewport = SubViewport.new()
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.size = Vector2i(960, 540)
	viewport.msaa_3d = Viewport.MSAA_2X # thin wall ribs alias badly at 0.5-0.75x resolution
	viewport.positional_shadow_atlas_size = 1024 # smaller shadow atlas per portal view
	viewport.use_debanding = false
	add_child(viewport)

	cam = Camera3D.new()
	cam.cull_mask = 1 # layer 1 only: portal surfaces live on layer 2 -> no recursion
	if lite_env != null:
		cam.environment = lite_env
	viewport.add_child(cam)
	cam.current = true

	surface = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = SIZE
	surface.mesh = quad
	surface.layers = 2
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mat = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("portal_tex", viewport.get_texture())
	mat.set_shader_parameter("rim_color", rim_color)
	mat.set_shader_parameter("open_amount", 0.0)
	surface.material_override = mat
	add_child(surface)

	halo = MeshInstance3D.new()
	var hq := QuadMesh.new()
	hq.size = SIZE * HALO_SCALE
	halo.mesh = hq
	halo.layers = 2
	halo.position.z = -0.012 # just in front of the wall, behind the surface
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo_mat = ShaderMaterial.new()
	halo_mat.shader = halo_shader
	halo_mat.set_shader_parameter("glow_color", rim_color)
	halo_mat.set_shader_parameter("quad_scale", HALO_SCALE)
	halo_mat.set_shader_parameter("open_amount", 0.0)
	halo.material_override = halo_mat
	add_child(halo)

	light = OmniLight3D.new()
	light.light_color = rim_color
	light.omni_range = LIGHT_RANGE
	light.omni_attenuation = 1.7
	light.light_specular = 0.6
	light.shadow_enabled = false # no shadow maps: cheap enough for two always-on lights
	light.distance_fade_enabled = true
	light.distance_fade_begin = 22.0
	light.distance_fade_length = 10.0
	light.light_energy = 0.0
	light.position = Vector3(0.0, 0.0, 0.55) # just in front of the opening, lights the wall around it
	add_child(light)
	visible = false


func _set_open(v: float) -> void:
	open_v = v
	_update_light()
	mat.set_shader_parameter("open_amount", v)
	halo_mat.set_shader_parameter("open_amount", v)


func _update_light() -> void:
	# brighter once the pair is linked, with a faint energy flicker
	var linked_on := linked != null and linked.active
	var flick := 1.0 + 0.07 * sin(Time.get_ticks_msec() * 0.011) * sin(Time.get_ticks_msec() * 0.0037)
	light.light_energy = LIGHT_ENERGY * maxf(open_v, 0.0) * (1.0 if linked_on else 0.55) * flick


func place(t: Transform3D, p_host: PhysicsBody3D) -> void:
	global_transform = t
	host = p_host
	active = true
	visible = true
	has_prev = false
	# Dissolve open with a little overshoot.
	if open_tween != null and open_tween.is_valid():
		open_tween.kill()
	_set_open(0.0)
	open_tween = create_tween()
	open_tween.tween_method(_set_open, 0.0, 1.0, 0.5) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func clear() -> void:
	active = false
	visible = false
	open_v = 0.0
	light.light_energy = 0.0
	has_prev = false
	host = null
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func update_view(main_cam: Camera3D) -> void:
	_update_light()
	var linked_on := linked != null and linked.active
	mat.set_shader_parameter("linked_active", 1.0 if (active and linked_on) else 0.0)
	if not (active and linked_on) or not _is_visible_to(main_cam):
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return

	# The viewer's eye in THIS portal's local space (+Z = out of the portal, towards the viewer).
	var eye := global_transform.affine_inverse() * main_cam.global_position
	if eye.z <= 0.005:
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return

	# Resolution follows the portal's projected size on screen (quantised to avoid re-allocating
	# the viewport every frame); the image is the portal opening itself, so its aspect is fixed.
	var win := get_tree().root.get_visible_rect().size
	var dist := maxf(global_position.distance_to(main_cam.global_position), 0.1)
	var half_tan := tan(deg_to_rad(main_cam.fov) * 0.5)
	var px_h := win.y * SIZE.y / (2.0 * dist * half_tan)
	var h := clampi(int(ceil(px_h * res_scale / 64.0)) * 64, 128, 1024)
	var target := Vector2i(int(round(h * SIZE.x / SIZE.y)), h)
	if viewport.size != target:
		viewport.size = target
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS

	# Off-axis ("window") projection: the camera sits at the mirrored eye, axis-aligned with the
	# exit portal, and its frustum is skewed to pass exactly through the opening. The near plane
	# is the exit portal's own plane, so everything behind it (the wall the portal is mounted
	# on, ribs, bolts, a pillar...) is clipped exactly, from any viewing angle.
	var exit_t := linked.global_transform
	cam.global_transform = Transform3D(exit_t.basis * FLIP, exit_t * (FLIP * eye))
	var near := maxf(eye.z, 0.02)
	var k := near / eye.z
	cam.set_frustum(SIZE.y * k, Vector2(-eye.x, -eye.y) * k, near, main_cam.far)


func _is_visible_to(main_cam: Camera3D) -> bool:
	var to_cam := main_cam.global_position - global_position
	if to_cam.length() > MAX_RENDER_DISTANCE:
		return false
	if to_cam.dot(global_transform.basis.z) <= 0.0:
		return false # seen from behind
	for o: Vector3 in [Vector3.ZERO, Vector3(0.5, 0.9, 0.0), Vector3(-0.5, 0.9, 0.0),
			Vector3(0.5, -0.9, 0.0), Vector3(-0.5, -0.9, 0.0)]:
		if main_cam.is_position_in_frustum(global_transform * o):
			return true
	return false
