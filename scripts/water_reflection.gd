class_name WaterReflection
extends Node
## Planar reflection of the flooded pit.
## A camera mirrored below the water plane looks straight up through the pit's rectangle with an
## off-axis ("window") frustum, the same trick portal.gd uses. The near plane is the water plane
## itself, so everything below the surface is clipped exactly and the image maps 1:1 onto the water
## in world XZ (water_ice.gdshader samples it, distorted by the wave normal and Fresnel-weighted).
## It only renders while the water is on screen and the camera is above it.

var main_cam: Camera3D
var water_mat: ShaderMaterial
var water_y := -0.6
var rect := Rect2(-5.0, -5.0, 10.0, 10.0)

var viewport: SubViewport
var cam: Camera3D
var enabled := true
var _amount_sent := -1.0


func setup(p_cam: Camera3D, p_mat: ShaderMaterial, p_water_y: float, p_rect: Rect2, env: Environment) -> void:
	main_cam = p_cam
	water_mat = p_mat
	water_y = p_water_y
	rect = p_rect

	viewport = SubViewport.new()
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var side := 640
	viewport.size = Vector2i(side, maxi(int(round(side * rect.size.y / rect.size.x)), 64))
	viewport.msaa_3d = Viewport.MSAA_2X # smooths the mirrored edges (columns, rim)
	viewport.positional_shadow_atlas_size = 1024
	viewport.use_debanding = false
	add_child(viewport)

	cam = Camera3D.new()
	# World + portals + the player's body; never the water itself (or the nested portal surfaces).
	cam.cull_mask = 1 | 2 | Portal.PLAYER_BIT
	cam.environment = env
	viewport.add_child(cam)
	cam.current = true

	water_mat.set_shader_parameter("reflect_tex", viewport.get_texture())
	water_mat.set_shader_parameter("reflect_rect",
		Vector4(rect.position.x, rect.position.y, rect.end.x, rect.end.y))
	_send_amount(0.0)


## Quality presets: 0 = off (the water falls back to sky reflections), 1 = 512 px, 2 = 768 px.
func set_quality(q: int) -> void:
	enabled = q >= 1
	var side: int = [256, 512, 768][clampi(q, 0, 2)]
	var target := Vector2i(side, maxi(int(round(side * rect.size.y / rect.size.x)), 64))
	if viewport.size != target:
		viewport.size = target


func _send_amount(v: float) -> void:
	if not is_equal_approx(v, _amount_sent):
		_amount_sent = v
		water_mat.set_shader_parameter("reflect_amount", v)


func _process(_delta: float) -> void:
	if main_cam == null or not enabled or not _water_on_screen():
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_send_amount(0.0)
		return
	var eye := main_cam.global_position
	var d := eye.y - water_y
	var centre := rect.get_center()
	# Camera mirrored below the plane, looking straight up (+Y); image right = +X, image up = +Z.
	cam.global_transform = Transform3D(
		Basis(Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0)),
		Vector3(eye.x, water_y - d, eye.z))
	var near := d # the near plane is the water plane: clips everything below the surface
	var lateral := Vector2(eye.x - centre.x, eye.z - centre.y)
	cam.set_frustum(rect.size.y, -lateral, near, 250.0)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_send_amount(1.0)


func _water_on_screen() -> bool:
	if main_cam.global_position.y < water_y + 0.05:
		return false # underwater: the underside path of the shader doesn't use the mirror
	for ix in 5:
		for iz in 5:
			var p := Vector3(rect.position.x + rect.size.x * float(ix) / 4.0, water_y,
				rect.position.y + rect.size.y * float(iz) / 4.0)
			if main_cam.is_position_in_frustum(p):
				return true
	return false
