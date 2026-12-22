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
const MAIN_LAYER := 2 ## render layer 2: what the player's camera sees of the portal (surface + halo)
## Render layers 5 and 6: the "nested" surface only the portal cameras see (one per portal), so the
## player's camera can use the newest feed while the portal cameras use the previous frame's.
const NESTED_BITS := [16, 32]
## Render layer 8: the player's own body. Hidden from the player's camera (first person), but visible
## in portal views and water reflections.
const PLAYER_BIT := 128
const WATER_BIT := 64 ## render layer 7: the water surface the player's camera sees
const PORTAL_WATER_BIT := 256 ## render layer 9: a copy of the water that only portal cameras draw
const UNDERWATER_SHADER := preload("res://shaders/underwater_post.gdshader")

## Cull mask for cameras that are not portal cameras: everything except the nested surfaces.
static func world_cull_mask() -> int:
	return 0xFFFFF & ~(int(NESTED_BITS[0]) | int(NESTED_BITS[1]) | PLAYER_BIT | PORTAL_WATER_BIT)


## Environment for cameras that render into a texture which is later drawn by the main camera
## (portal feeds, water reflections). The main camera tonemaps and applies glow/colour grading to
## the final image, so the feed must stay linear: with the full environment the picture would be
## tonemapped twice (a darker, more contrasty portal that doesn't match the world around it).
## `light` additionally drops the expensive screen-space and volumetric effects.
static func feed_environment(src: Environment, light: bool) -> Environment:
	var e := src.duplicate() as Environment
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.tonemap_exposure = 1.0
	e.glow_enabled = false
	e.adjustment_enabled = false
	e.ssao_enabled = false # screen-space AO has no depth history in these off-axis views
	if light:
		e.sdfgi_enabled = false
		e.ssr_enabled = false
		e.ssil_enabled = false
		e.volumetric_fog_enabled = false
	return e


var linked: Portal
var host: PhysicsBody3D # the body this portal is mounted on (collision is relaxed near it)
var active := false
var prev_local := Vector3.ZERO
var has_prev := false
var viewport_scale := 0.75
var res_scale := 1.0 ## quality preset multiplier on the feed resolution
var rim_color := Color.WHITE

var viewport: SubViewport ## the viewport written this frame (the newest finished feed)
var cam: Camera3D
var vps: Array[SubViewport] = []
var cams: Array[Camera3D] = []
var uw_quads: Array[MeshInstance3D] = []
var water_y := -0.6 ## set by main.gd
var recursive := false ## portals visible inside portals (needs a second feed buffer)
var nested_bit := 16
var _write := 0
var _env: Environment
var _tex_main: Texture2D
var _tex_nested: Texture2D
var surface: MeshInstance3D
var surface_n: MeshInstance3D # same quad for portal cameras: samples the previous frame's feed
var mat_n: ShaderMaterial
var halo: MeshInstance3D
var mat: ShaderMaterial
var halo_mat: ShaderMaterial
var open_tween: Tween
var light: OmniLight3D # the portal glows: tinted light spilling onto the wall, floor and player
var open_v := 0.0


func setup(shader: Shader, halo_shader: Shader, p_rim: Color, lite_env: Environment, p_index := 0) -> void:
	rim_color = p_rim
	nested_bit = NESTED_BITS[p_index % 2]
	_env = lite_env
	_add_view()
	viewport = vps[0]
	cam = cams[0]

	surface = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = SIZE
	surface.mesh = quad
	surface.layers = MAIN_LAYER
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mat = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("portal_tex", viewport.get_texture())
	mat.set_shader_parameter("rim_color", rim_color)
	mat.set_shader_parameter("open_amount", 0.0)
	surface.material_override = mat
	add_child(surface)

	# Duplicate of the surface for the portal cameras only (recursive portals).
	surface_n = MeshInstance3D.new()
	surface_n.mesh = quad
	surface_n.layers = nested_bit
	surface_n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mat_n = ShaderMaterial.new()
	mat_n.shader = shader
	mat_n.set_shader_parameter("portal_tex", viewport.get_texture())
	mat_n.set_shader_parameter("rim_color", rim_color)
	mat_n.set_shader_parameter("open_amount", 0.0)
	surface_n.material_override = mat_n
	surface_n.visible = false
	add_child(surface_n)

	halo = MeshInstance3D.new()
	var hq := QuadMesh.new()
	hq.size = SIZE * HALO_SCALE
	halo.mesh = hq
	halo.layers = MAIN_LAYER | nested_bit # visible to the player and, when recursive, to the portal cameras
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


func _add_view() -> void:
	var vp := SubViewport.new()
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.size = Vector2i(960, 540) if vps.is_empty() else vps[0].size
	vp.msaa_3d = Viewport.MSAA_2X if vps.is_empty() else vps[0].msaa_3d # thin wall ribs alias badly at 0.5-0.75x
	vp.positional_shadow_atlas_size = 1024 # smaller shadow atlas per portal view
	vp.use_debanding = false
	add_child(vp)
	var c := Camera3D.new()
	c.cull_mask = 1 | PLAYER_BIT | PORTAL_WATER_BIT | nested_bit # world, player body, portal-side water, own nested layer
	if _env != null:
		c.environment = _env
	vp.add_child(c)
	c.current = true
	vps.append(vp)
	cams.append(c)

	# Underwater look for when this portal's camera is below the water (the player's own post quad
	# lives on a layer portal cameras never draw): same shader, one material and quad per camera.
	var um := ShaderMaterial.new()
	um.shader = UNDERWATER_SHADER
	um.set_shader_parameter("water_y", water_y)
	var uq := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2.0, 2.0)
	uq.mesh = qm
	uq.material_override = um
	uq.extra_cull_margin = 16384.0
	uq.layers = nested_bit # only this portal's cameras (the player's camera culls nested bits)
	uq.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	uq.visible = false
	c.add_child(uq)
	uw_quads.append(uq)


## Recursive portals: portal cameras also draw this portal's own surface (a portal seen from the other
## side of the pair), fed by the previous frame's image, so portals show portals inside portals.
## Costs a second feed buffer per portal, so the low quality preset turns it off.
func set_recursive(on: bool) -> void:
	if on == recursive:
		return
	recursive = on
	if on and vps.size() < 2:
		_add_view()
	for c in cams:
		c.cull_mask = 1 | PLAYER_BIT | PORTAL_WATER_BIT | nested_bit
	surface_n.visible = on
	if not on:
		_write = 0
		viewport = vps[0]
		cam = cams[0]
		mat.set_shader_parameter("portal_tex", vps[0].get_texture())
		for i in range(1, vps.size()):
			vps[i].render_target_update_mode = SubViewport.UPDATE_DISABLED


func set_msaa(m: Viewport.MSAA) -> void:
	for vp in vps:
		vp.msaa_3d = m


func _set_open(v: float) -> void:
	open_v = v
	_update_light()
	mat.set_shader_parameter("open_amount", v)
	mat_n.set_shader_parameter("open_amount", v)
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
	var lk := 1.0 if (active and linked_on) else 0.0
	mat.set_shader_parameter("linked_active", lk)
	mat_n.set_shader_parameter("linked_active", lk)
	if not (active and linked_on) or not _is_visible_to(main_cam):
		for vp in vps:
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return

	# The viewer's eye in THIS portal's local space (+Z = out of the portal, towards the viewer).
	var eye := global_transform.affine_inverse() * main_cam.global_position
	if eye.z <= 0.005:
		for vp in vps:
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return

	# Resolution follows the portal's projected size on screen (quantised to avoid re-allocating
	# the viewport every frame); the image is the portal opening itself, so its aspect is fixed.
	var win := get_tree().root.get_visible_rect().size
	var dist := maxf(global_position.distance_to(main_cam.global_position), 0.1)
	var half_tan := tan(deg_to_rad(main_cam.fov) * 0.5)
	var px_h := win.y * SIZE.y / (2.0 * dist * half_tan)
	var h := clampi(int(ceil(px_h * res_scale / 64.0)) * 64, 128, 1024)
	var target := Vector2i(int(round(h * SIZE.x / SIZE.y)), h)
	for vp in vps:
		if vp.size != target:
			vp.size = target

	# Ping-pong: render into one buffer while the portal cameras read the other (last frame's feed).
	# The player's camera sees the buffer being written, so its view has no extra latency.
	var prev := _write
	if recursive:
		_write = 1 - _write
	viewport = vps[_write]
	cam = cams[_write]
	for i in vps.size():
		vps[i].render_target_update_mode = \
			SubViewport.UPDATE_ALWAYS if i == _write else SubViewport.UPDATE_DISABLED
	mat.set_shader_parameter("portal_tex", viewport.get_texture())
	if recursive:
		mat_n.set_shader_parameter("portal_tex", vps[prev].get_texture())

	# Off-axis ("window") projection: the camera sits at the mirrored eye, axis-aligned with the
	# exit portal, and its frustum is skewed to pass exactly through the opening. The near plane
	# is the exit portal's own plane, so everything behind it (the wall the portal is mounted
	# on, ribs, bolts, a pillar...) is clipped exactly, from any viewing angle.
	var exit_t := linked.global_transform
	cam.global_transform = Transform3D(exit_t.basis * FLIP, exit_t * (FLIP * eye))
	var near := maxf(eye.z, 0.02)
	var k := near / eye.z
	cam.set_frustum(SIZE.y * k, Vector2(-eye.x, -eye.y) * k, near, main_cam.far)
	_update_underwater()


func _update_underwater() -> void:
	var uq := uw_quads[_write]
	var depth := water_y - cam.global_position.y
	uq.visible = depth > 0.0
	if uq.visible:
		var um := uq.material_override as ShaderMaterial
		um.set_shader_parameter("water_y", water_y)
		um.set_shader_parameter("depth_below", depth)
		um.set_shader_parameter("strength", clampf(depth * 8.0, 0.0, 1.0))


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
