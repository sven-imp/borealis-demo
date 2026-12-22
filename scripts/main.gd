extends Node3D
## BOREALIS shader demo: builds the whole test chamber at runtime so the scene file stays tiny.
##
## Controls: WASD move | Shift sprint | Ctrl/C crouch | Space jump | hold Z optical zoom
##           LMB / RMB place portal A / B | F freeze-thaw the flooded turbine pit
##           G cycle snow level | H toggle steam vent | R clear portals | Esc free mouse

const SURFACE_SHADER := preload("res://shaders/borealis_surface.gdshader")
const WATER_SHADER := preload("res://shaders/water_ice.gdshader")
const SKY_SHADER := preload("res://shaders/aurora_sky.gdshader")
const HAZE_SHADER := preload("res://shaders/heat_haze.gdshader")
const PORTAL_SHADER := preload("res://shaders/portal.gdshader")
const PORTAL_HALO_SHADER := preload("res://shaders/portal_halo.gdshader")
const K44_ENERGY_SHADER := preload("res://shaders/k44_energy.gdshader")
const VIEWMODEL_LAYER := 4 ## render layer 3: only the viewmodel camera sees it
const RES_MIN := 0.6
const UNDERWATER_SHADER := preload("res://shaders/underwater_post.gdshader")
const WATER_Y := -0.6 ## surface height of the flooded pit
const POST_LAYER := 8 ## render layer 4: the underwater post quad (portal cameras never see it)
const MODEL_DIR := "res://models/"

@export var portal_lite_environment := true ## portal cameras skip SDFGI/SSR/volumetric fog (big perf win)

var surface_mat := ShaderMaterial.new()
var water_mat := ShaderMaterial.new()
var water_fx: WaterFX
var audio: GameAudio
var env: Environment
var player: Player
var water_refl: WaterReflection
var body: PlayerBody
var feed_env: Environment # linear environment shared by portal feeds and water reflections
var portal_a: Portal
var portal_b: Portal
var turbine: Node3D
var ice_body: StaticBody3D
var haze_root: Node3D
var snow_particles: GPUParticles3D
var hud_label: Label

# K-44 viewmodel
var energy_mat := ShaderMaterial.new()
var tool_node: Node3D
var tool_rest := Vector3(0.16, -0.14, -0.27)
var coil_ring: Node3D
var needle: Node3D
var trigger_node: Node3D
var muzzle: Node3D
var muzzle_light: OmniLight3D
var lamp_a_mat: StandardMaterial3D
var lamp_b_mat: StandardMaterial3D
var recoil := 0.0
# viewmodel animation state (see _animate_viewmodel)
const VM_INSPECT_TIME := 3.0
var vm_phase := 0.0 ## walk-cycle phase, advances with distance travelled
var vm_sway := Vector2.ZERO ## weapon lag behind mouse look
var vm_land := 0.0 ## landing / jump spring (positive = tool dips)
var vm_land_vel := 0.0
var vm_draw := 0.0 ## 0 -> 1 while the tool is raised at start
var vm_inspect := -1.0 ## seconds into the inspect animation, -1 = idle
var vm_sprint := 0.0
var vm_swim := 0.0
var vm_was_floor := true
var vm_fall_vy := 0.0
var vm_shot := 0.0 ## random -1..1 per shot: which way the tool twists
var spin_boost := 0.0
var gauge := 0.2
var retract := 0.0 ## 0..~0.6: how far the gun is pulled back / lowered to avoid clipping
var retract_target := 0.0

# performance
var auto_res := true
var res_scale := 1.0
var res_time := 0.0
var res_frames := 0
var res_good_windows := 0
var hud_timer := 0.0

# underwater
var moon_light: DirectionalLight3D
var lamps: Array[OmniLight3D] = []
enum GameState { INTRO, MENU, PLAYING, PAUSED }
var state := GameState.INTRO
var menu_ui: MenuUI
var intro_ui: IntroUI
var menu_cam: Camera3D
var menu_time := 0.0
var hud_layer: CanvasLayer
var vm_anim_scale := 1.0 ## "Viewmodel animation" setting
var quality := 2 ## 0 low, 1 medium, 2 high (default); F2 cycles
const QUALITY_NAMES := ["low", "medium", "high"]
var uw_mat := ShaderMaterial.new()
var uw_quad: MeshInstance3D
var uw_motes: GPUParticles3D
var uw_strength := 0.0
var was_under := false

var freeze := 0.0
var freeze_target := 0.0
var snow := 0.45
var snow_levels := [0.0, 0.45, 1.0]
var snow_index := 1


func _ready() -> void:
	surface_mat.shader = SURFACE_SHADER
	surface_mat.set_shader_parameter("snow_amount", snow)
	water_mat.shader = WATER_SHADER
	_build_environment()
	_build_level()
	_build_player()
	_build_underwater()
	_build_snow()
	_build_portals()
	audio = GameAudio.new()
	add_child(audio)
	audio.setup(player, turbine.global_position, haze_root, haze_root.global_position)
	_build_hud()
	_build_menus()
	GameSettings.load_settings()
	for k: String in GameSettings.data.keys():
		_apply_setting(k, GameSettings.data[k])
	player.pause_requested.connect(func() -> void:
		if state == GameState.PLAYING:
			_set_state(GameState.PAUSED))
	_set_state(GameState.MENU if GameSettings.data["skip_intro"] else GameState.INTRO)


# --------------------------------------------------------------------------- menus, intro, settings

func _build_menus() -> void:
	menu_cam = Camera3D.new()
	menu_cam.cull_mask = Portal.world_cull_mask()
	menu_cam.fov = 62.0
	menu_cam.near = 0.05
	menu_cam.far = 400.0
	add_child(menu_cam)

	menu_ui = MenuUI.new()
	add_child(menu_ui)
	menu_ui.play_pressed.connect(func() -> void:
		vm_draw = 0.0 # raise the tool into view
		vm_inspect = -1.0
		_set_state(GameState.PLAYING))
	menu_ui.resume_pressed.connect(func() -> void: _set_state(GameState.PLAYING))
	menu_ui.main_menu_pressed.connect(func() -> void: _set_state(GameState.MENU))
	menu_ui.quit_pressed.connect(func() -> void: get_tree().quit())
	menu_ui.setting_changed.connect(_apply_setting)


func _set_state(s: GameState) -> void:
	state = s
	var in_game := s == GameState.PLAYING or s == GameState.PAUSED
	player.controls_enabled = s == GameState.PLAYING
	get_tree().paused = s == GameState.PAUSED
	if tool_node != null:
		tool_node.visible = in_game
	if hud_layer != null:
		hud_layer.visible = s == GameState.PLAYING and bool(GameSettings.data["show_hud"])
	if in_game:
		player.camera.make_current()
	else:
		menu_cam.make_current()
	match s:
		GameState.INTRO:
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
			menu_ui.close()
			intro_ui = IntroUI.new()
			add_child(intro_ui)
			intro_ui.cue.connect(func(n: String) -> void: audio.play_ui(n))
			intro_ui.finished.connect(func() -> void: _set_state(GameState.MENU))
		GameState.MENU:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			menu_ui.open(MenuUI.Mode.MAIN)
		GameState.PLAYING:
			menu_ui.close()
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		GameState.PAUSED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			menu_ui.open(MenuUI.Mode.PAUSE)


## Slow orbit of the flooded pit behind the main menu.
func _update_menu_camera(delta: float) -> void:
	menu_time += delta
	var a := menu_time * 0.07 + 0.6
	menu_cam.global_position = Vector3(cos(a) * 9.0, 2.7 + sin(menu_time * 0.13) * 0.5, sin(a) * 9.0)
	menu_cam.look_at(Vector3(0.0, 0.2, 0.0), Vector3.UP)


func _apply_setting(key: String, value: Variant) -> void:
	match key:
		"master_volume":
			AudioServer.set_bus_volume_db(0, linear_to_db(maxf(float(value), 0.0001)))
		"mouse_sens":
			player.mouse_sensitivity = 0.0022 * float(value)
		"fov":
			player.normal_fov = float(value)
		"viewmodel_anim":
			vm_anim_scale = float(value)
		"quality":
			quality = clampi(int(value), 0, 2)
			_apply_quality()
		"auto_res":
			auto_res = bool(value)
			if not auto_res:
				res_scale = 1.0
				_apply_res_scale()
		"fullscreen":
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if bool(value)
				else DisplayServer.WINDOW_MODE_WINDOWED)
		"vsync":
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(value)
				else DisplayServer.VSYNC_DISABLED)
		"bunnyhop":
			player.bunnyhop = bool(value)
		"show_hud":
			if hud_layer != null:
				hud_layer.visible = state == GameState.PLAYING and bool(value)


# --------------------------------------------------------------------------- environment

func _build_environment() -> void:
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = SKY_SHADER
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_REALTIME

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55 # night: dim ambient from the dark sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.95

	env.ssr_enabled = true
	env.ssr_max_steps = 64
	env.ssao_enabled = true
	env.ssao_radius = 1.5
	env.ssao_intensity = 2.0
	env.ssil_enabled = true
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true

	env.fog_enabled = true
	env.fog_light_color = Color(0.05, 0.08, 0.17)
	env.fog_density = 0.003
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.025
	env.volumetric_fog_albedo = Color(0.35, 0.45, 0.70)
	env.volumetric_fog_length = 60.0
	env.volumetric_fog_anisotropy = 0.4

	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.05
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.05
	env.adjustment_contrast = 1.05

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# Cold polar moonlight
	var moon := DirectionalLight3D.new()
	moon_light = moon
	moon.rotation_degrees = Vector3(-38.0, 35.0, 0.0)
	sky_mat.set_shader_parameter("moon_dir", moon.transform.basis.z) # direction towards the moon
	moon.light_color = Color(0.45, 0.58, 1.0)
	moon.light_energy = 0.45
	moon.light_volumetric_fog_energy = 1.5
	moon.shadow_enabled = true
	moon.directional_shadow_max_distance = 45.0
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	add_child(moon)

	# Warm tungsten work-lights on the pillars
	for i in 4:
		var sx := -1.0 if i % 2 == 0 else 1.0
		var sz := -1.0 if i < 2 else 1.0
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(8.0 * sx - 0.9 * sx, 3.6, 8.0 * sz - 0.9 * sz)
		lamp.light_color = Color(1.0, 0.62, 0.30)
		lamp.light_energy = 8.0
		lamp.omni_range = 14.0
		lamp.light_volumetric_fog_energy = 2.0
		lamp.shadow_enabled = i < 2
		lamp.omni_shadow_mode = OmniLight3D.SHADOW_DUAL_PARABOLOID # 2 shadow passes instead of 6
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 30.0
		lamp.distance_fade_length = 10.0
		add_child(lamp)
		lamps.append(lamp)
		var bulb := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.35, 0.12, 0.35)
		bulb.mesh = bm
		var bulb_mat := StandardMaterial3D.new()
		bulb_mat.albedo_color = Color(1.0, 0.7, 0.4)
		bulb_mat.emission_enabled = true
		bulb_mat.emission = Color(1.0, 0.6, 0.25)
		bulb_mat.emission_energy_multiplier = 6.0
		bulb.material_override = bulb_mat
		bulb.position = lamp.position + Vector3(0.0, 0.2, 0.0)
		bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(bulb)


# --------------------------------------------------------------------------- level

func _static_box(pos: Vector3, size: Vector3, mat: Material, visible_mesh := true) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	if visible_mesh:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = size
		mi.mesh = bm
		mi.material_override = mat
		body.add_child(mi)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	body.add_child(cs)
	add_child(body)
	return body


## Invisible collider for a prop (box, or cylinder when radius > 0), optionally rotated about Y.
func _prop_collider(pos: Vector3, size: Vector3, rot_y_deg := 0.0, radius := 0.0) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation_degrees.y = rot_y_deg
	var cs := CollisionShape3D.new()
	if radius > 0.0:
		var cyl := CylinderShape3D.new()
		cyl.radius = radius
		cyl.height = size.y
		cs.shape = cyl
	else:
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
	body.add_child(cs)
	add_child(body)


func _apply_materials(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				var m := mi.mesh.surface_get_material(i)
				if m != null and m.resource_name == "M_Concrete":
					mi.set_surface_override_material(i, surface_mat)
	for c in node.get_children():
		_apply_materials(c)


## Loads a Blender-exported .glb; falls back to a box if the model has not been imported yet.
func _instance_model(file: String, pos: Vector3, rot_y_deg := 0.0, fallback_size := Vector3.ONE) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = rot_y_deg
	add_child(root)
	var path := MODEL_DIR + file
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene != null:
			var inst := scene.instantiate()
			root.add_child(inst)
			_apply_materials(inst)
			return root
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = fallback_size
	mi.mesh = bm
	mi.position.y = fallback_size.y * 0.5
	mi.material_override = surface_mat
	root.add_child(mi)
	return root


## All 48 board-formed wall panels as ONE MultiMesh draw (instead of 48 separate meshes,
## each of which is also re-drawn in every shadow cascade).
func _build_wall_panels() -> void:
	var xforms: Array[Transform3D] = []
	for row in 2:
		var y := 3.0 * row
		for i in 6:
			var u := -10.0 + 4.0 * i
			xforms.append(Transform3D(Basis(Vector3.UP, 0.0), Vector3(u, y, -12.0)))
			xforms.append(Transform3D(Basis(Vector3.UP, PI), Vector3(u, y, 12.0)))
			xforms.append(Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-12.0, y, u)))
			xforms.append(Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(12.0, y, u)))
	var mesh := _find_model_mesh("concrete_wall_panel.glb")
	if mesh == null: # model not imported yet: plain boxes
		var bm := BoxMesh.new()
		bm.size = Vector3(4, 3, 0.5)
		for t in xforms:
			var mi := MeshInstance3D.new()
			mi.mesh = bm
			mi.material_override = surface_mat
			mi.transform = t * Transform3D(Basis(), Vector3(0, 1.5, 0))
			add_child(mi)
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	add_child(mmi)


func _find_model_mesh(file: String) -> Mesh:
	var path := MODEL_DIR + file
	if not ResourceLoader.exists(path):
		return null
	var scene := load(path) as PackedScene
	if scene == null:
		return null
	var inst := scene.instantiate()
	var found: Mesh = null
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			found = mi.mesh
			break
	inst.free()
	if found is ArrayMesh:
		for i in found.get_surface_count():
			var m := found.surface_get_material(i)
			if m != null and m.resource_name == "M_Concrete":
				(found as ArrayMesh).surface_set_material(i, surface_mat)
	return found


func _build_level() -> void:
	# Floor ring around a 10 x 10 flooded pit (slab tops at y = 0, pit floor at y = -2.5)
	_static_box(Vector3(0, -1.5, -8.5), Vector3(24, 3, 7), surface_mat)
	_static_box(Vector3(0, -1.5, 8.5), Vector3(24, 3, 7), surface_mat)
	_static_box(Vector3(-8.5, -1.5, 0), Vector3(7, 3, 10), surface_mat)
	_static_box(Vector3(8.5, -1.5, 0), Vector3(7, 3, 10), surface_mat)
	_static_box(Vector3(0, -2.75, 0), Vector3(10, 0.5, 10), surface_mat)

	# Perimeter walls: invisible colliders + Blender-built board-formed panels (2 rows)
	_static_box(Vector3(0, 3, -12), Vector3(24.5, 6, 0.5), surface_mat, false)
	_static_box(Vector3(0, 3, 12), Vector3(24.5, 6, 0.5), surface_mat, false)
	_static_box(Vector3(-12, 3, 0), Vector3(0.5, 6, 24.5), surface_mat, false)
	_static_box(Vector3(12, 3, 0), Vector3(0.5, 6, 24.5), surface_mat, false)
	_build_wall_panels()

	# Pillars (with simple box colliders)
	for i in 4:
		var sx := -1.0 if i % 2 == 0 else 1.0
		var sz := -1.0 if i < 2 else 1.0
		var pp := Vector3(8.0 * sx, 0.0, 8.0 * sz)
		_instance_model("concrete_pillar.glb", pp, 0.0, Vector3(1.1, 4, 1.1))
		_static_box(pp + Vector3(0, 2.0, 0), Vector3(1.1, 4.0, 1.1), surface_mat, false)

	# Hero props
	_instance_model("sluice_gate.glb", Vector3(0, 0, -11.4), 0.0, Vector3(4.8, 6, 0.8))
	_instance_model("copper_panel.glb", Vector3(-4, 0, 11.85), 180.0, Vector3(2, 3, 0.12))
	_instance_model("copper_panel.glb", Vector3(4, 0, 11.85), 180.0, Vector3(2, 3, 0.12))
	_instance_model("heliostat.glb", Vector3(7.5, 0, -8.5), 215.0, Vector3(1.6, 2.6, 0.7))
	turbine = _instance_model("turbine_rotor.glb", Vector3(2.0, -2.45, 1.5), 0.0, Vector3(2.5, 3.3, 2.5))

	# Colliders for every prop so nothing can be walked through (sizes match the Blender models)
	_prop_collider(Vector3(0, 3.05, -11.4), Vector3(4.8, 6.1, 0.8))
	_prop_collider(Vector3(-4, 1.5, 11.85), Vector3(2.0, 3.0, 0.18), 180.0)
	_prop_collider(Vector3(4, 1.5, 11.85), Vector3(2.0, 3.0, 0.18), 180.0)
	_prop_collider(Vector3(7.5, 0.35, -8.5), Vector3(1.6, 3.1, 0.7), 215.0)
	_prop_collider(Vector3(2.0, -1.075, 1.5), Vector3(2.2, 3.85, 2.2), 0.0, 1.1)

	# The flooded pit: tessellated plane running water_ice.gdshader
	var water := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(10, 10)
	pm.subdivide_width = 128
	pm.subdivide_depth = 128
	water.mesh = pm
	water.material_override = water_mat
	water.layers = Portal.WATER_BIT # the player's camera only: not its own reflection, not portal cameras
	water.set_instance_shader_parameter("reflect_gate", 1.0)
	water.position = Vector3(0, -0.6, 0)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)
	# Copy for the portal cameras: same mesh, same material (ripples, freeze...), but no planar
	# reflection, because that image is made for the player's eye and would be wrong from a portal.
	var water_p := MeshInstance3D.new()
	water_p.mesh = pm
	water_p.material_override = water_mat
	water_p.layers = Portal.PORTAL_WATER_BIT
	water_p.position = water.position
	water_p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water_p.set_instance_shader_parameter("reflect_gate", 0.0)
	add_child(water_p)

	# Walkable ice: collision only switches on once the surface has fully frozen
	ice_body = _static_box(Vector3(0, -0.7, 0), Vector3(10, 0.2, 10), surface_mat, false)
	ice_body.collision_layer = 0

	# Geothermal vent with a steam / heat-haze column (two crossed quads)
	_static_box(Vector3(-8, -0.05, 4), Vector3(1.6, 0.1, 1.6), surface_mat)
	haze_root = Node3D.new()
	haze_root.position = Vector3(-8, 2.0, 4)
	add_child(haze_root)
	var haze_mat := ShaderMaterial.new()
	haze_mat.shader = HAZE_SHADER
	for a in 2:
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(2.2, 4.0)
		q.mesh = qm
		q.material_override = haze_mat
		q.rotation_degrees.y = 90.0 * a
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		haze_root.add_child(q)


# --------------------------------------------------------------------------- player / snow / hud

func _build_player() -> void:
	player = Player.new()
	player.position = Vector3(0, 0.05, 9.5)
	add_child(player)
	player.camera.cull_mask = Portal.world_cull_mask() # not the portal-camera-only nested surfaces
	body = PlayerBody.new()
	player.add_child(body)
	body.setup(player)
	_build_viewmodel()


## K-44 "Länk" viewmodel parented to the camera, with animated parts found by node name.
func _build_viewmodel() -> void:
	# The gun is rendered by the main camera in the real world, so it gets exactly the same
	# lighting (SDFGI, SSAO, fog, grading). It sits on its own layer so portal cameras skip it,
	# and clipping is avoided by retracting it (see _update_viewmodel_retract).
	energy_mat.shader = K44_ENERGY_SHADER
	energy_mat.set_shader_parameter("tint", Color(0.10, 0.55, 1.0))
	var path := MODEL_DIR + "k44_link_tool.glb"
	if not ResourceLoader.exists(path):
		return
	var scene := load(path) as PackedScene
	if scene == null:
		return
	tool_node = scene.instantiate() as Node3D
	tool_node.scale = Vector3.ONE * 0.6
	tool_node.position = tool_rest
	player.camera.add_child(tool_node)

	for g in tool_node.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi.layers = VIEWMODEL_LAYER
	for m in tool_node.find_children("*", "MeshInstance3D", true, false):
		_apply_tool_materials(m as MeshInstance3D)

	coil_ring = tool_node.find_child("CoilRing", true, false) as Node3D
	needle = tool_node.find_child("Needle", true, false) as Node3D
	trigger_node = tool_node.find_child("Trigger", true, false) as Node3D
	muzzle = tool_node.find_child("Muzzle", true, false) as Node3D
	if muzzle != null:
		muzzle_light = OmniLight3D.new()
		muzzle_light.light_energy = 0.0
		muzzle_light.omni_range = 5.0
		muzzle_light.shadow_enabled = false
		muzzle.add_child(muzzle_light)


func _apply_tool_materials(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		var m := mi.mesh.surface_get_material(i)
		if m == null:
			continue
		match m.resource_name:
			"M_Energy":
				mi.set_surface_override_material(i, energy_mat)
			"M_K44_LampBlue":
				if mi.name == "LampA":
					lamp_a_mat = m.duplicate() as StandardMaterial3D
					mi.set_surface_override_material(i, lamp_a_mat)
			"M_K44_LampOrange":
				if mi.name == "LampB":
					lamp_b_mat = m.duplicate() as StandardMaterial3D
					mi.set_surface_override_material(i, lamp_b_mat)


func _fire_effects(p: Portal, hit_pos: Vector3) -> void:
	audio.fire(p == portal_a)
	vm_shot = randf_range(-1.0, 1.0)
	vm_inspect = -1.0
	recoil = 1.0
	spin_boost = 30.0
	energy_mat.set_shader_parameter("tint", p.rim_color)
	var from := muzzle.global_position if muzzle != null else player.camera.global_position
	var hot := Color(p.rim_color.r * 3.0, p.rim_color.g * 3.0, p.rim_color.b * 3.0)

	# Energy bolt travelling to the impact point
	var bolt := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.05
	sm.height = 0.1
	bolt.mesh = sm
	var bm := StandardMaterial3D.new()
	bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.albedo_color = hot
	bolt.material_override = bm
	bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var trail := OmniLight3D.new()
	trail.light_color = p.rim_color
	trail.omni_range = 6.0
	trail.light_energy = 3.0
	bolt.add_child(trail)
	add_child(bolt)
	bolt.global_position = from
	var dur := clampf(from.distance_to(hit_pos) / 60.0, 0.05, 0.4)
	var tw := create_tween()
	tw.tween_property(bolt, "global_position", hit_pos, dur)
	tw.tween_callback(bolt.queue_free)
	tw.tween_callback(_impact_flash.bind(hit_pos, p.rim_color))

	# Muzzle flash
	if muzzle_light != null:
		muzzle_light.light_color = p.rim_color
		muzzle_light.light_energy = 6.0
		create_tween().tween_property(muzzle_light, "light_energy", 0.0, 0.25)


func _impact_flash(pos: Vector3, color: Color) -> void:
	audio.impact(pos)
	var l := OmniLight3D.new()
	l.light_color = color
	l.omni_range = 7.0
	l.light_energy = 6.0
	add_child(l)
	l.global_position = pos
	var tw := create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.4)
	tw.tween_callback(l.queue_free)


func _animate_viewmodel(delta: float) -> void:
	if tool_node == null:
		return
	recoil = move_toward(recoil, 0.0, delta * 5.0)
	spin_boost = move_toward(spin_boost, 0.0, delta * 25.0)
	retract = lerpf(retract, retract_target, clampf(delta * 14.0, 0.0, 1.0))
	var t := Time.get_ticks_msec() * 0.001
	var vel := player.velocity
	var speed := Vector2(vel.x, vel.z).length()
	var on_floor := player.is_on_floor() and not player.in_water

	# Draw: the tool is raised into view when the game starts, with the coil spinning up
	vm_draw = minf(vm_draw + delta / 0.8, 1.0)
	var ds := pow(1.0 - vm_draw, 3.0)
	spin_boost = maxf(spin_boost, 14.0 * ds)

	# State blends
	var moving := speed > 0.5 and on_floor
	vm_sprint = lerpf(vm_sprint, 1.0 if (player.sprinting and moving and retract < 0.3) else 0.0,
		clampf(delta * 8.0, 0.0, 1.0))
	vm_swim = lerpf(vm_swim, 1.0 if player.in_water else 0.0, clampf(delta * 4.0, 0.0, 1.0))
	var walk := clampf(speed / 8.0, 0.0, 1.0) if on_floor else 0.0
	if on_floor:
		vm_phase += speed * delta * 1.15 # bob follows distance travelled, so it never slides

	# Jump and landing: a damped spring that the tool dips on
	if on_floor:
		if not vm_was_floor and vm_fall_vy < -2.0:
			vm_land_vel += clampf(-vm_fall_vy / 10.0, 0.2, 1.0) * 5.0 * vm_anim_scale
	else:
		vm_fall_vy = vel.y
		if vm_was_floor and vel.y > 2.0:
			vm_land_vel -= 1.8
	vm_was_floor = on_floor
	vm_land_vel += (-120.0 * vm_land - 11.0 * vm_land_vel) * delta
	vm_land += vm_land_vel * delta

	# Sway: mouse movement kicks the tool the other way, then it settles
	vm_sway = (vm_sway + player.look_delta * 0.0016 * vm_anim_scale).limit_length(0.07)
	player.look_delta = Vector2.ZERO
	vm_sway *= exp(-delta * 7.0)

	# Inspect (V): the tool turns to show its side while the coil spins; any action cancels it
	var k := 0.0
	if vm_inspect >= 0.0:
		vm_inspect += delta
		if vm_inspect >= VM_INSPECT_TIME or vm_sprint > 0.3 or recoil > 0.4 or vm_swim > 0.3 or retract > 0.3:
			vm_inspect = -1.0
		else:
			k = smoothstep(0.0, 0.45, vm_inspect) * (1.0 - smoothstep(VM_INSPECT_TIME - 0.5, VM_INSPECT_TIME, vm_inspect))
			spin_boost = maxf(spin_boost, 6.0 * k)

	var pos := Vector3.ZERO
	var rot := Vector3.ZERO
	# draw-in
	pos += Vector3(0.10, -0.32, 0.12) * ds
	rot += Vector3(-0.9, 0.5, 0.35) * ds
	# breathing
	pos.y += sin(t * 1.6) * 0.0015 * (1.0 - vm_swim)
	rot.z += sin(t * 1.1) * 0.004
	# walk bob (stronger when sprinting, mostly gone in water)
	var amp := walk * (1.0 + 0.6 * vm_sprint) * (1.0 - 0.7 * vm_swim) * vm_anim_scale
	pos.x += sin(vm_phase) * 0.006 * amp
	pos.y += (0.002 - absf(sin(vm_phase)) * 0.008) * amp
	rot.z += sin(vm_phase) * 0.022 * amp
	rot.y += sin(vm_phase) * 0.014 * amp
	rot.x += sin(vm_phase * 2.0) * 0.008 * amp
	# sprint pose: tool lowered and angled across the body
	pos += Vector3(0.05, -0.06, 0.05) * vm_sprint
	rot += Vector3(-0.32, 0.5, 0.22) * vm_sprint
	# mouse-look sway
	rot.y += vm_sway.x * 0.9
	rot.x += vm_sway.y * 0.9
	pos.x -= vm_sway.x * 0.35
	pos.y += vm_sway.y * 0.35
	# jump / landing spring
	pos.y -= vm_land * 0.045
	pos.z += vm_land * 0.01
	rot.x -= vm_land * 0.22
	# crouch
	pos.y -= player.crouch_t * 0.012
	# swimming: sinks a little and drifts with the stroke
	pos += Vector3(0.0, -0.03 + sin(t * 1.8) * 0.006, 0.02) * vm_swim
	rot.z += sin(t * 1.2) * 0.05 * vm_swim
	# firing kick: back, up and a random twist
	pos += Vector3(0.0, 0.012, 0.07) * recoil
	rot.x += 0.09 * recoil
	rot.z += vm_shot * 0.07 * recoil
	rot.y += vm_shot * 0.025 * recoil
	# inspect
	if k > 0.0:
		pos += Vector3(-0.11, 0.05, 0.09) * k
		rot += Vector3(0.22 * k, k * (-0.55 + 0.95 * sin(vm_inspect * 2.2)), k * 0.45 * sin(vm_inspect * 2.9))
	# wall retract (see _update_viewmodel_retract)
	pos += Vector3(0.0, -retract * 0.15, retract * 1.0)
	rot.x -= retract * 1.5

	tool_node.position = tool_rest + pos
	tool_node.rotation = rot

	if coil_ring != null:
		coil_ring.rotate_z(delta * (1.2 + spin_boost))
	if trigger_node != null:
		trigger_node.rotation.x = -recoil * 0.4
	var count := int(portal_a.active) + int(portal_b.active)
	var target := 0.2 + 0.3 * count + 0.25 * recoil
	gauge = lerpf(gauge, target, clampf(delta * 6.0, 0.0, 1.0))
	if needle != null:
		needle.rotation.x = -lerpf(-1.9, 1.9, clampf(gauge, 0.0, 1.0))
	energy_mat.set_shader_parameter("charge", 0.35 + 0.65 * recoil)
	if lamp_a_mat != null:
		lamp_a_mat.emission_energy_multiplier = 5.0 if portal_a.active else 0.4
	if lamp_b_mat != null:
		lamp_b_mat.emission_energy_multiplier = 5.0 if portal_b.active else 0.4


func _build_snow() -> void:
	snow_particles = GPUParticles3D.new()
	snow_particles.amount = 8000
	snow_particles.lifetime = 9.0
	snow_particles.fixed_fps = 30
	snow_particles.visibility_aabb = AABB(Vector3(-30, -20, -30), Vector3(60, 40, 60))
	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(18, 0.5, 18)
	pmat.direction = Vector3(0.15, -1.0, 0.05)
	pmat.spread = 12.0
	pmat.initial_velocity_min = 1.0
	pmat.initial_velocity_max = 2.0
	pmat.gravity = Vector3(0.4, -0.3, 0.1)
	pmat.scale_min = 0.6
	pmat.scale_max = 1.4
	snow_particles.process_material = pmat
	var qm := QuadMesh.new()
	qm.size = Vector2(0.04, 0.04)
	var flake := StandardMaterial3D.new()
	flake.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flake.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flake.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	flake.albedo_color = Color(1, 1, 1, 0.8)
	qm.material = flake
	snow_particles.draw_pass_1 = qm
	snow_particles.position = Vector3(0, 12, 0)
	add_child(snow_particles)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 2
	hud_layer = layer
	add_child(layer)
	hud_label = Label.new()
	hud_label.position = Vector2(14, 10)
	hud_label.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0))
	hud_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	hud_label.add_theme_constant_override("shadow_offset_x", 1)
	hud_label.add_theme_constant_override("shadow_offset_y", 1)
	layer.add_child(hud_label)
	# Crosshair drawn from rects (no font glyph needed)
	var cross := Control.new()
	cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layer.add_child(cross)
	for r: Rect2 in [Rect2(-1, -1, 2, 2), Rect2(-1, -9, 2, 5), Rect2(-1, 4, 2, 5),
			Rect2(-9, -1, 5, 2), Rect2(4, -1, 5, 2)]:
		var cr := ColorRect.new()
		cr.position = r.position
		cr.size = r.size
		cr.color = Color(1, 1, 1, 0.85)
		cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cross.add_child(cr)


# --------------------------------------------------------------------------- portals

func _build_portals() -> void:
	var lite := Portal.feed_environment(env, portal_lite_environment)
	feed_env = lite
	portal_a = Portal.new()
	portal_b = Portal.new()
	add_child(portal_a)
	add_child(portal_b)
	portal_a.water_y = WATER_Y
	portal_b.water_y = WATER_Y
	portal_a.setup(PORTAL_SHADER, PORTAL_HALO_SHADER, Color(0.10, 0.55, 1.0), lite, 0)
	portal_b.setup(PORTAL_SHADER, PORTAL_HALO_SHADER, Color(1.0, 0.45, 0.10), lite, 1)
	water_refl = WaterReflection.new()
	add_child(water_refl)
	water_refl.setup(player.camera, water_mat, WATER_Y, Rect2(-5.0, -5.0, 10.0, 10.0), lite)
	portal_a.linked = portal_b
	portal_b.linked = portal_a


func _fire(p: Portal) -> void:
	var cam := player.camera
	var from := cam.global_position
	var to := from - cam.global_transform.basis.z * 60.0
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, [player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var n: Vector3 = hit.normal
	# Wall panels have 2 cm board ribs and 6 cm form-tie bolts on their face; the portal has to
	# sit clear of them (the halo sits 1.2 cm behind the surface, so 8 cm leaves it clear too).
	var pos: Vector3 = hit.position + n * 0.08
	var up := Vector3.UP
	if absf(n.y) > 0.9:
		up = -cam.global_transform.basis.z
		up.y = 0.0
		up = up.normalized() if up.length() > 0.01 else Vector3.FORWARD
	else:
		pos.y = maxf(pos.y, 1.15)
	var basis := Basis.looking_at(-n, up)
	p.place(Transform3D(basis, pos), hit.collider as PhysicsBody3D)
	audio.portal_placed(p, portal_a.active and portal_b.active)
	_fire_effects(p, hit.position)


func _handle_portal_travel() -> void:
	if not (portal_a.active and portal_b.active):
		_release_hosts()
		return
	var body_pos := player.global_position + Vector3(0, 0.9, 0)
	var need := {}
	for p: Portal in [portal_a, portal_b]:
		var local: Vector3 = p.global_transform.affine_inverse() * body_pos
		if absf(local.x) < 0.75 and absf(local.y) < 1.2 and absf(local.z) < 1.1 and p.host != null:
			need[p.host] = true
		var crossing := p.has_prev and p.prev_local.z > 0.0 and local.z <= 0.0 \
			and absf(local.x) < Portal.SIZE.x * 0.5 and absf(local.y) < Portal.SIZE.y * 0.5
		if crossing:
			_apply_hosts(need)
			_teleport(p, p.linked)
			return
		p.prev_local = local
		p.has_prev = true
	_apply_hosts(need)


func _apply_hosts(need: Dictionary) -> void:
	for p: Portal in [portal_a, portal_b]:
		if p.host != null and is_instance_valid(p.host):
			if need.has(p.host):
				player.add_collision_exception_with(p.host)
			else:
				player.remove_collision_exception_with(p.host)


func _release_hosts() -> void:
	_apply_hosts({})


func _teleport(src: Portal, dst: Portal) -> void:
	var t := dst.global_transform * Transform3D(Portal.FLIP, Vector3.ZERO) * src.global_transform.affine_inverse()
	var fwd: Vector3 = t.basis * (-player.camera.global_transform.basis.z)
	var rot := dst.global_transform.basis * Portal.FLIP * src.global_transform.basis.inverse()
	var new_pos: Vector3 = t * player.global_position
	new_pos += dst.global_transform.basis.z * 0.15
	audio.traversed()
	player.velocity = rot * player.velocity
	player.global_position = new_pos
	player.set_look(fwd.normalized())
	dst.prev_local = dst.global_transform.affine_inverse() * (new_pos + Vector3(0, 0.9, 0))
	dst.has_prev = true


# --------------------------------------------------------------------------- loop

func _unhandled_input(event: InputEvent) -> void:
	if state != GameState.PLAYING:
		return
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_fire(portal_a)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_fire(portal_b)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_V:
				if vm_inspect < 0.0:
					vm_inspect = 0.0
			KEY_F:
				freeze_target = 0.0 if freeze_target > 0.5 else 1.0
				audio.freeze_toggled(freeze_target > 0.5)
			KEY_G:
				snow_index = (snow_index + 1) % snow_levels.size()
				audio.gust()
			KEY_H:
				haze_root.visible = not haze_root.visible
			KEY_R:
				if portal_a.active or portal_b.active:
					audio.portals_cleared()
				portal_a.clear()
				portal_b.clear()
			KEY_F2:
				quality = (quality + 2) % 3 # high -> medium -> low -> high
				GameSettings.set_value("quality", quality)
				_apply_quality()
			KEY_F1:
				auto_res = not auto_res
				GameSettings.set_value("auto_res", auto_res)
				if not auto_res:
					res_scale = 1.0
					_apply_res_scale()


func _physics_process(_delta: float) -> void:
	_handle_portal_travel()
	_update_viewmodel_retract()


## Casts a few rays in front of the camera; if a surface is closer than the muzzle, the gun is
## lowered and pulled back by just enough to stay out of it (like most FPS viewmodels).
func _update_viewmodel_retract() -> void:
	if tool_node == null or player == null:
		return
	const TIP_DEPTH := 0.58 # how far in front of the camera the muzzle reaches at rest
	var t := player.camera.global_transform
	var fwd := -t.basis.z
	var space := get_world_3d().direct_space_state
	var nearest := TIP_DEPTH + 0.2
	for d: Vector3 in [fwd, fwd + t.basis.x * 0.35, fwd - t.basis.x * 0.15,
			fwd - t.basis.y * 0.3, fwd + t.basis.y * 0.2]:
		var dir := d.normalized()
		var q := PhysicsRayQueryParameters3D.create(t.origin, t.origin + dir * (TIP_DEPTH + 0.2), 1, [player.get_rid()])
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			nearest = minf(nearest, t.origin.distance_to(hit.position) * dir.dot(fwd))
	retract_target = clampf(TIP_DEPTH - nearest + 0.03, 0.0, 0.6)


func _process(delta: float) -> void:
	if state == GameState.MENU or state == GameState.INTRO:
		_update_menu_camera(delta)
	freeze = move_toward(freeze, freeze_target, delta * 0.18)
	# Ice only turns solid when nobody is swimming in the pit (otherwise it would crush the player).
	var ice_solid := freeze > 0.92 and not player.in_water
	player.water_active = not ice_solid
	snow = move_toward(snow, snow_levels[snow_index], delta * 0.1)
	water_mat.set_shader_parameter("freeze", freeze)
	water_fx.freeze = freeze
	audio.freeze = freeze
	audio.snow = snow
	surface_mat.set_shader_parameter("snow_amount", snow)
	surface_mat.set_shader_parameter("frost_amount", maxf(freeze, snow * 0.6))
	surface_mat.set_shader_parameter("caustic_strength", lerpf(1.0, 0.15, freeze)) # ice blocks most of the light
	ice_body.collision_layer = 1 if ice_solid else 0

	if turbine != null:
		turbine.rotate_y(delta * 0.9 * (1.0 - smoothstep(0.3, 0.9, freeze)))

	snow_particles.emitting = snow > 0.02
	snow_particles.amount_ratio = clampf(snow, 0.02, 1.0) * [0.35, 0.65, 1.0][quality]
	snow_particles.global_position = Vector3(player.global_position.x, 12.0, player.global_position.z)

	portal_a.update_view(player.camera)
	portal_b.update_view(player.camera)
	_animate_viewmodel(delta)

	_update_underwater(delta)
	_update_auto_resolution(delta)
	hud_timer += delta
	if hud_timer >= 0.25:
		hud_timer = 0.0
		_update_hud()


## Quality presets for weaker GPUs. High is the full look; medium drops the heaviest GI/reflection
## passes; low also drops fog, most shadows and halves portal-feed resolution.
func _apply_quality() -> void:
	var q := quality
	env.sdfgi_enabled = q >= 2
	env.ssr_enabled = q >= 2
	env.ssil_enabled = q >= 2
	env.ssao_enabled = q >= 1
	env.volumetric_fog_enabled = q >= 1
	for i in lamps.size():
		lamps[i].shadow_enabled = (i < 2 and q >= 2) or (i < 1 and q == 1)
	moon_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if q == 0 \
		else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	moon_light.directional_shadow_max_distance = 45.0 if q >= 1 else 28.0
	for p: Portal in [portal_a, portal_b]:
		p.res_scale = [0.5, 0.75, 1.0][q]
		p.set_msaa(Viewport.MSAA_2X if q >= 2 else Viewport.MSAA_DISABLED)
		p.set_recursive(q >= 1)
	water_refl.set_quality(q)


func _update_hud() -> void:
	var auto_txt := " (auto)" if auto_res else ""
	hud_label.text = "BOREALIS shader demo  |  %d fps  |  3D res %d%%%s  |  quality %s  |  speed %.1f m/s\n" \
		% [Engine.get_frames_per_second(), int(res_scale * 100.0), auto_txt, QUALITY_NAMES[quality],
			Vector2(player.velocity.x, player.velocity.z).length()] \
		+ "WASD move  Shift sprint  Ctrl/C crouch  Space jump / swim up  Ctrl swim down  hold Z zoom\n" \
		+ "LMB/RMB portal A/B  R clear   F freeze pit (%d%%)   G snow (%d%%)   H steam   V inspect   F1 auto-res   F2 quality   Esc menu" \
		% [int(freeze * 100.0), int(snow * 100.0)]


## Dynamic 3D resolution (FSR upscale): drops quickly when under ~52 fps, creeps back up after
## ~3 s of headroom. The gun and HUD render at native resolution regardless.
func _update_auto_resolution(delta: float) -> void:
	if not auto_res:
		return
	res_time += delta
	res_frames += 1
	if res_time < 0.5:
		return
	var fps := float(res_frames) / res_time
	res_time = 0.0
	res_frames = 0
	if fps < 52.0 and res_scale > RES_MIN:
		res_scale = maxf(RES_MIN, res_scale - 0.1)
		res_good_windows = 0
		_apply_res_scale()
	elif fps >= 57.0 and res_scale < 1.0:
		res_good_windows += 1
		if res_good_windows >= 6:
			res_scale = minf(1.0, res_scale + 0.05)
			res_good_windows = 0
			_apply_res_scale()
	else:
		res_good_windows = 0


func _apply_res_scale() -> void:
	var vp := get_viewport()
	if res_scale < 0.999:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = res_scale


# --------------------------------------------------------------------------- underwater

func _build_underwater() -> void:
	player.water_y = WATER_Y
	water_fx = WaterFX.new()
	add_child(water_fx)
	water_fx.setup(player, water_mat, WATER_Y, Rect2(-5.0, -5.0, 10.0, 10.0))
	water_mat.set_shader_parameter("moon_dir", moon_light.transform.basis.z) # direction towards the moon
	surface_mat.set_shader_parameter("caustic_level", WATER_Y)

	# Fullscreen post effect: a quad parented to the camera whose vertex shader pins it to the screen.
	uw_mat.shader = UNDERWATER_SHADER
	uw_mat.set_shader_parameter("water_y", WATER_Y)
	uw_quad = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2.0, 2.0)
	uw_quad.mesh = qm
	uw_quad.material_override = uw_mat
	uw_quad.extra_cull_margin = 16384.0 # never frustum-culled
	uw_quad.layers = POST_LAYER
	uw_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	uw_quad.visible = false
	player.camera.add_child(uw_quad)

	# Suspended particles ("marine snow") around the camera while submerged.
	uw_motes = GPUParticles3D.new()
	uw_motes.amount = 450
	uw_motes.lifetime = 9.0
	uw_motes.preprocess = 6.0
	uw_motes.local_coords = false
	uw_motes.visibility_aabb = AABB(Vector3(-12, -8, -12), Vector3(24, 16, 24))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7, 4, 7)
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.02
	pm.initial_velocity_max = 0.12
	pm.gravity = Vector3(0.0, 0.015, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.5
	uw_motes.process_material = pm
	uw_motes.draw_pass_1 = _particle_quad(0.025, Color(0.7, 0.95, 1.0, 0.5))
	uw_motes.visible = false
	add_child(uw_motes)


func _particle_quad(size: float, color: Color) -> QuadMesh:
	var qm := QuadMesh.new()
	qm.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_color = color
	qm.material = m
	return qm


func _update_underwater(delta: float) -> void:
	var under := player.head_under
	if under != was_under:
		was_under = under
		env.volumetric_fog_enabled = not under # the post shader does the fog/shafts down there
		uw_motes.visible = under
		if under:
			uw_motes.restart()
	uw_strength = move_toward(uw_strength, 1.0 if under else 0.0, delta * 7.0)
	uw_quad.visible = uw_strength > 0.001
	if uw_quad.visible:
		uw_mat.set_shader_parameter("strength", uw_strength)
		uw_mat.set_shader_parameter("depth_below", maxf(WATER_Y - player.camera.global_position.y, 0.0))
	uw_motes.global_position = player.camera.global_position


func _burst(pos: Vector3, grav: Vector3, v_min: float, v_max: float, count: int, size: float, color: Color, life: float) -> void:
	var ps := GPUParticles3D.new()
	ps.one_shot = true
	ps.explosiveness = 1.0
	ps.amount = count
	ps.lifetime = life
	ps.visibility_aabb = AABB(Vector3(-10, -10, -10), Vector3(20, 20, 20))
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3.UP
	pm.spread = 55.0
	pm.initial_velocity_min = v_min
	pm.initial_velocity_max = v_max
	pm.gravity = grav
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	ps.process_material = pm
	ps.draw_pass_1 = _particle_quad(size, color)
	ps.emitting = true
	add_child(ps)
	ps.global_position = pos
	get_tree().create_timer(life + 0.5).timeout.connect(ps.queue_free)
