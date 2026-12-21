class_name WaterFX
extends Node
## Everything that reacts to the player touching water:
##  - ripples on the surface (splash rings, swim strokes, treading water, ambient drips),
##    fed to water_ice.gdshader as an array of expanding ring waves
##  - droplets on the camera lens after surfacing (lens_wet.gdshader)
##  - sounds: splash in/out, strokes, bubbles, underwater ambience with a low-pass on the master
##    bus, a 3D lapping loop at the pit and random 3D drips
## The sounds are synthesised by tools/make_water_audio.py into res://audio/ (see also game_audio.gd).

const LENS_SHADER := preload("res://shaders/lens_wet.gdshader")
const MAX_RIPPLES := 24
const POST_LAYER := 8 # same render layer as the underwater post quad: portal cameras skip it

var player: Player
var water_mat: ShaderMaterial
var water_y := -0.6
var pit_rect := Rect2(-5.0, -5.0, 10.0, 10.0)
var freeze := 0.0 ## set by main.gd each frame (0 liquid .. 1 solid ice)

var _ripples := PackedVector4Array()
var _ripple_i := 0
var _ripples_dirty := true
var _clock := 0.0

var _stroke_t := 0.0
var _tread_t := 1.0
var _drip_t := 2.0

var _lens_mat := ShaderMaterial.new()
var _lens_quad: MeshInstance3D
var _wet := 0.0
var _wet_time := 0.0
var _drain_left := 0
var _drain_t := 0.0

var _was_under := false
var _uw_t := 0.0 ## 0..1 how "underwater" the audio is
var _lowpass: AudioEffectLowPassFilter
var _lowpass_idx := -1

var _sfx := {}
var _pool: Array[AudioStreamPlayer] = []
var _pool_i := 0
var _loop_under: AudioStreamPlayer
var _loop_lap: AudioStreamPlayer3D
var _drips: Array[AudioStreamPlayer3D] = []
var _drip_i := 0
var _rng := RandomNumberGenerator.new()


func setup(p_player: Player, p_water_mat: ShaderMaterial, p_water_y: float, p_rect: Rect2) -> void:
	player = p_player
	water_mat = p_water_mat
	water_y = p_water_y
	pit_rect = p_rect
	_rng.randomize()

	_ripples.resize(MAX_RIPPLES)
	water_mat.set_shader_parameter("ripples", _ripples)

	_build_lens()
	_build_audio()
	player.splashed.connect(_on_splashed)


# --------------------------------------------------------------------------- ripples

func add_ripple(pos: Vector3, amp: float, delay := 0.0) -> void:
	_ripples[_ripple_i] = Vector4(pos.x, pos.z, _clock + delay, amp)
	_ripple_i = (_ripple_i + 1) % MAX_RIPPLES
	_ripples_dirty = true


# --------------------------------------------------------------------------- lens

func _build_lens() -> void:
	_lens_mat.shader = LENS_SHADER
	_lens_quad = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2.0, 2.0)
	_lens_quad.mesh = qm
	_lens_quad.material_override = _lens_mat
	_lens_quad.extra_cull_margin = 16384.0
	_lens_quad.layers = POST_LAYER
	_lens_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lens_quad.visible = false
	player.camera.add_child(_lens_quad)


# --------------------------------------------------------------------------- audio

func _load_sfx(sfx_name: String, loop := false) -> void:
	var st := AudioLib.load_sfx(sfx_name, loop)
	if st != null:
		_sfx[sfx_name] = st


func _build_audio() -> void:
	for n in ["splash_big", "splash_small", "swim_stroke", "drip", "bubbles"]:
		_load_sfx(n)
	_load_sfx("underwater_loop", true)
	_load_sfx("lap_loop", true)

	# Everything the player hears goes through a low-pass on the master bus while submerged.
	_lowpass = AudioEffectLowPassFilter.new()
	_lowpass.cutoff_hz = 20500.0
	AudioServer.add_bus_effect(0, _lowpass)
	_lowpass_idx = AudioServer.get_bus_effect_count(0) - 1
	AudioServer.set_bus_effect_enabled(0, _lowpass_idx, false)

	for i in 6:
		var ap := AudioStreamPlayer.new()
		add_child(ap)
		_pool.append(ap)

	_loop_under = AudioStreamPlayer.new()
	_loop_under.stream = _sfx.get("underwater_loop")
	_loop_under.volume_db = -80.0
	add_child(_loop_under)
	if _loop_under.stream != null:
		_loop_under.play()

	_loop_lap = AudioStreamPlayer3D.new()
	_loop_lap.stream = _sfx.get("lap_loop")
	_loop_lap.unit_size = 5.0
	_loop_lap.max_distance = 40.0
	_loop_lap.volume_db = -9.0
	_loop_lap.position = Vector3(pit_rect.get_center().x, water_y, pit_rect.get_center().y)
	add_child(_loop_lap)
	if _loop_lap.stream != null:
		_loop_lap.play()

	for i in 3:
		var d := AudioStreamPlayer3D.new()
		d.unit_size = 4.0
		d.max_distance = 30.0
		add_child(d)
		_drips.append(d)


func _play(sfx_name: String, vol_db := 0.0, pitch := 1.0) -> void:
	var s: AudioStream = _sfx.get(sfx_name)
	if s == null or _pool.is_empty():
		return
	var ap := _pool[_pool_i]
	_pool_i = (_pool_i + 1) % _pool.size()
	ap.stream = s
	ap.volume_db = vol_db
	ap.pitch_scale = pitch * _rng.randf_range(0.94, 1.06)
	ap.play()


func _play_drip(pos: Vector3, vol_db: float) -> void:
	var s: AudioStream = _sfx.get("drip")
	if s == null:
		return
	var d := _drips[_drip_i]
	_drip_i = (_drip_i + 1) % _drips.size()
	d.stream = s
	d.global_position = pos
	d.volume_db = vol_db
	d.pitch_scale = _rng.randf_range(0.8, 1.25)
	d.play()


# --------------------------------------------------------------------------- events

func _on_splashed(pos: Vector3, strength: float) -> void:
	if freeze > 0.9:
		return
	if player.in_water: # entering
		add_ripple(pos, 0.07 + 0.13 * strength)
		add_ripple(pos, 0.04 + 0.06 * strength, 0.14)
		_play("splash_big", lerpf(-12.0, 0.0, strength), lerpf(1.15, 0.85, strength))
	else: # climbing out
		add_ripple(pos, 0.05)
		_play("splash_small", -5.0, 0.95)


func _process(delta: float) -> void:
	if player == null:
		return
	_clock += delta
	water_mat.set_shader_parameter("ripple_now", _clock)
	if _ripples_dirty:
		water_mat.set_shader_parameter("ripples", _ripples)
		_ripples_dirty = false

	var liquid := player.water_active and freeze < 0.9
	_update_swimming(delta, liquid)
	_update_ambient(delta, liquid)
	_update_lens(delta)
	_update_audio_mix(delta)


func _update_swimming(delta: float, liquid: bool) -> void:
	if not (player.in_water and liquid):
		_stroke_t = 0.0
		return
	var pos := player.global_position
	var speed := Vector2(player.velocity.x, player.velocity.z).length() + absf(player.velocity.y) * 0.5
	# only the part of the body at the surface disturbs it; deep down the surface stays calm
	var depth := maxf(water_y - player.camera.global_position.y, 0.0)
	var near := clampf(1.0 - depth / 1.5, 0.0, 1.0)

	if speed > 0.8:
		_stroke_t -= delta
		if _stroke_t <= 0.0:
			_stroke_t = clampf(1.1 - speed * 0.16, 0.4, 1.1)
			var under := player.head_under
			_play("swim_stroke", lerpf(-12.0, -4.0, clampf(speed / 4.5, 0.0, 1.0)) - (5.0 if under else 0.0),
				(0.82 if under else 1.0) * lerpf(0.9, 1.15, clampf(speed / 4.5, 0.0, 1.0)))
			if near > 0.05:
				add_ripple(Vector3(pos.x, water_y, pos.z), (0.018 + 0.012 * speed) * near)
	else:
		# treading water
		_stroke_t = 0.0
		_tread_t -= delta
		if _tread_t <= 0.0:
			_tread_t = 1.5
			if near > 0.05:
				add_ripple(Vector3(pos.x, water_y, pos.z), 0.010 * near)
				_play("swim_stroke", -24.0, 1.25)


func _update_ambient(delta: float, liquid: bool) -> void:
	# random drips from the ceiling pipes
	_drip_t -= delta
	if _drip_t <= 0.0:
		_drip_t = _rng.randf_range(1.8, 5.0)
		if liquid:
			var inset := pit_rect.grow(-0.6)
			var p := Vector3(_rng.randf_range(inset.position.x, inset.end.x), water_y,
					_rng.randf_range(inset.position.y, inset.end.y))
			add_ripple(p, 0.022)
			_play_drip(p, -14.0)
	# the lapping loop quietens as the pit freezes, and is muffled by the underwater low-pass
	_loop_lap.volume_db = lerpf(-9.0, -50.0, freeze)


func _update_lens(delta: float) -> void:
	var under := player.head_under
	if under:
		_wet = 1.0
		_wet_time = 0.0
		_drain_left = 0
	elif _was_under: # just surfaced: drops everywhere, runoff dripping off the player
		_drain_left = 5
		_drain_t = 0.25
		_play("splash_small", -9.0, 1.1)
	if _wet > 0.0 and not under:
		_wet_time += delta
		_wet = maxf(_wet - delta / 9.0, 0.0)
		if _drain_left > 0:
			_drain_t -= delta
			if _drain_t <= 0.0:
				_drain_t = _rng.randf_range(0.25, 0.7) * (1.0 + float(5 - _drain_left) * 0.3)
				var pos := player.global_position
				_play_drip(Vector3(pos.x, maxf(player.global_position.y, water_y), pos.z),
					-10.0 - 2.5 * float(5 - _drain_left))
				_drain_left -= 1
	# lens drops only show above water (the underwater post covers the view below it)
	_lens_quad.visible = _wet > 0.01 and not under
	if _lens_quad.visible:
		var vs := get_viewport().get_visible_rect().size
		_lens_mat.set_shader_parameter("wet", _wet)
		_lens_mat.set_shader_parameter("drop_time", _wet_time)
		_lens_mat.set_shader_parameter("aspect", vs.x / maxf(vs.y, 1.0))
	if under and not _was_under:
		_play("bubbles", -6.0)
	_was_under = under


func _update_audio_mix(delta: float) -> void:
	_uw_t = move_toward(_uw_t, 1.0 if player.head_under else 0.0, delta * 6.0)
	var on := _uw_t > 0.01
	if AudioServer.is_bus_effect_enabled(0, _lowpass_idx) != on:
		AudioServer.set_bus_effect_enabled(0, _lowpass_idx, on)
	if on:
		_lowpass.cutoff_hz = lerpf(20000.0, 650.0, _uw_t)
	_loop_under.volume_db = lerpf(-80.0, -7.0 - 12.0 * freeze, _uw_t * _uw_t)
	if _loop_under.stream != null and not _loop_under.playing and _uw_t > 0.01:
		_loop_under.play()
