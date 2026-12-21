class_name GameAudio
extends Node
## Game-wide sound: footsteps (concrete / snow), jump and landing, K-44 shots, portal open / close /
## hum / traversal / link chime, bolt impacts, ice freezing and thawing, snow gusts, plant ambience
## (room tone, wind, turbine, steam vent) and random structural creaks and clanks.
## Water sounds live in water_fx.gd. All sounds are synthesised by tools/make_game_audio.py.

const NAMES := [
	"portal_fire_a", "portal_fire_b", "portal_open", "portal_close", "portal_clear", "portal_traverse",
	"bolt_impact", "k44_whine", "svea_chime", "jump", "land_concrete", "land_snow",
	"step_concrete_1", "step_concrete_2", "step_concrete_3", "step_snow_1", "step_snow_2", "step_snow_3",
	"metal_creak_1", "metal_creak_2", "pipe_clank", "ice_crack_1", "ice_crack_2", "ice_crack_3",
	"ice_freeze", "ice_thaw", "gust",
]

var player: Player
var snow := 0.45 ## set by main.gd
var freeze := 0.0 ## set by main.gd

var _sfx := {}
var _pool: Array[AudioStreamPlayer] = []
var _pool_i := 0
var _pool3d: Array[AudioStreamPlayer3D] = []
var _pool3d_i := 0
var _room: AudioStreamPlayer
var _wind: AudioStreamPlayer
var _turbine: AudioStreamPlayer3D
var _steam: AudioStreamPlayer3D
var _vent: Node3D
var _hums := {}
var _rng := RandomNumberGenerator.new()

var _step_accum := 0.0
var _was_floor := false
var _fall_vy := 0.0
var _creak_t := 12.0
var _crack_t := 0.0
var _last_step := 0


func setup(p_player: Player, turbine_pos: Vector3, vent: Node3D, vent_pos: Vector3) -> void:
	player = p_player
	_vent = vent
	_rng.randomize()
	for n in NAMES:
		var s := AudioLib.load_sfx(n)
		if s != null:
			_sfx[n] = s
	for i in 8:
		var ap := AudioStreamPlayer.new()
		add_child(ap)
		_pool.append(ap)
		var a3 := AudioStreamPlayer3D.new()
		a3.unit_size = 6.0
		a3.max_distance = 70.0
		add_child(a3)
		_pool3d.append(a3)

	_room = _loop2d("room_tone", -19.0)
	_wind = _loop2d("wind_loop", -26.0)
	_turbine = _loop3d("turbine_hum", turbine_pos, -12.0, 5.0, 40.0)
	_steam = _loop3d("steam_hiss", vent_pos, -14.0, 3.5, 30.0)


func _loop2d(sfx_name: String, vol: float) -> AudioStreamPlayer:
	var ap := AudioStreamPlayer.new()
	ap.stream = AudioLib.load_sfx(sfx_name, true)
	ap.volume_db = vol
	add_child(ap)
	if ap.stream != null:
		ap.play()
	return ap


func _loop3d(sfx_name: String, pos: Vector3, vol: float, unit: float, max_d: float) -> AudioStreamPlayer3D:
	var ap := AudioStreamPlayer3D.new()
	ap.stream = AudioLib.load_sfx(sfx_name, true)
	ap.unit_size = unit
	ap.max_distance = max_d
	ap.volume_db = vol
	ap.position = pos
	add_child(ap)
	if ap.stream != null:
		ap.play()
	return ap


func _play(sfx_name: String, vol := 0.0, pitch := 1.0) -> void:
	var s: AudioStream = _sfx.get(sfx_name)
	if s == null:
		return
	var ap := _pool[_pool_i]
	_pool_i = (_pool_i + 1) % _pool.size()
	ap.stream = s
	ap.volume_db = vol
	ap.pitch_scale = pitch * _rng.randf_range(0.95, 1.05)
	ap.play()


func _play3d(sfx_name: String, pos: Vector3, vol := 0.0, pitch := 1.0) -> void:
	var s: AudioStream = _sfx.get(sfx_name)
	if s == null:
		return
	var ap := _pool3d[_pool3d_i]
	_pool3d_i = (_pool3d_i + 1) % _pool3d.size()
	ap.stream = s
	ap.global_position = pos
	ap.volume_db = vol
	ap.pitch_scale = pitch * _rng.randf_range(0.95, 1.05)
	ap.play()


# --------------------------------------------------------------------------- events (called by main.gd)

## Plays a sound for the UI / intro (not positional).
func play_ui(sfx_name: String, vol := -6.0) -> void:
	_play(sfx_name, vol)


func fire(is_a: bool) -> void:
	_play("portal_fire_a" if is_a else "portal_fire_b", -4.0)
	_play("k44_whine", -11.0, _rng.randf_range(0.95, 1.1))


func portal_placed(p: Portal, linked: bool) -> void:
	_play3d("portal_open", p.global_position, -2.0, 1.0 if p.rim_color.b > p.rim_color.r else 0.88)
	var h: AudioStreamPlayer3D = _hums.get(p)
	if h == null:
		h = AudioStreamPlayer3D.new()
		h.stream = AudioLib.load_sfx("portal_hum", true)
		h.unit_size = 3.0
		h.max_distance = 25.0
		h.volume_db = -13.0
		h.pitch_scale = 1.0 if p.rim_color.b > p.rim_color.r else 0.84 # orange sits lower than blue
		add_child(h)
		_hums[p] = h
	h.global_position = p.global_position
	if h.stream != null and not h.playing:
		h.play()
	if linked:
		get_tree().create_timer(0.35).timeout.connect(_play.bind("svea_chime", -9.0, 1.0))


func portals_cleared() -> void:
	for h: AudioStreamPlayer3D in _hums.values():
		h.stop()
	_play("portal_clear", -4.0)


func traversed() -> void:
	_play("portal_traverse", -3.0)


func impact(pos: Vector3) -> void:
	_play3d("bolt_impact", pos, -4.0)


func freeze_toggled(freezing: bool) -> void:
	_play("ice_freeze" if freezing else "ice_thaw", -6.0)


func gust() -> void:
	_play("gust", -8.0)


# --------------------------------------------------------------------------- footsteps, jump, landing

func _physics_process(delta: float) -> void:
	if player == null:
		return
	var on_floor := player.is_on_floor() and not player.in_water
	var v := player.velocity
	var hs := Vector2(v.x, v.z).length()
	var snowy := snow > 0.3
	if on_floor:
		if not _was_floor and _fall_vy < -2.5:
			var s := clampf(-_fall_vy / 10.0, 0.2, 1.0)
			_play("land_snow" if snowy else "land_concrete", lerpf(-14.0, -2.0, s))
			_step_accum = 0.0
		if hs > 0.6:
			var crouching := player.crouch_t > 0.5
			var stride := 1.25 if crouching else (2.4 if hs > player.walk_speed + 0.8 else 1.75)
			_step_accum += hs * delta
			if _step_accum >= stride:
				_step_accum -= stride
				_footstep(hs, crouching, snowy)
		else:
			_step_accum = minf(_step_accum, 0.5)
	else:
		_fall_vy = v.y
		if _was_floor and v.y > 2.0 and not player.in_water:
			_play("jump", -7.0)
	_was_floor = on_floor


func _footstep(hs: float, crouching: bool, snowy: bool) -> void:
	var i := _rng.randi_range(1, 3)
	if i == _last_step: # never the same variant twice in a row
		i = i % 3 + 1
	_last_step = i
	var vol := -10.0 + clampf(hs / 6.0, 0.0, 1.0) * 7.0 - (8.0 if crouching else 0.0)
	_play(("step_snow_%d" if snowy else "step_concrete_%d") % i, vol, _rng.randf_range(0.92, 1.08))


# --------------------------------------------------------------------------- ambience

func _process(delta: float) -> void:
	if player == null:
		return
	# wind scales with how snowy it is
	_wind.volume_db = lerpf(-40.0, -17.0, clampf(snow, 0.0, 1.0))
	# turbine slows and fades as the pit freezes over
	_turbine.pitch_scale = lerpf(0.55, 1.0, 1.0 - freeze)
	_turbine.volume_db = lerpf(-12.0, -60.0, smoothstep(0.3, 0.95, freeze))
	# steam follows the H toggle
	var steam_target := -14.0 if _vent != null and _vent.visible else -80.0
	_steam.volume_db = move_toward(_steam.volume_db, steam_target, delta * 60.0)

	# ice cracks while the surface is freezing / thawing
	if freeze > 0.06 and freeze < 0.94:
		_crack_t -= delta
		if _crack_t <= 0.0:
			_crack_t = _rng.randf_range(0.25, 1.1)
			var p := Vector3(_rng.randf_range(-4.5, 4.5), -0.6, _rng.randf_range(-4.5, 4.5))
			_play3d("ice_crack_%d" % _rng.randi_range(1, 3), p, _rng.randf_range(-13.0, -6.0), _rng.randf_range(0.9, 1.2))

	# distant structure noises
	_creak_t -= delta
	if _creak_t <= 0.0:
		_creak_t = _rng.randf_range(14.0, 35.0)
		var a := _rng.randf() * TAU
		var pos := Vector3(cos(a) * 10.5, _rng.randf_range(2.0, 5.0), sin(a) * 10.5)
		var pick := _rng.randi_range(0, 2)
		_play3d(["metal_creak_1", "metal_creak_2", "pipe_clank"][pick], pos, -9.0, _rng.randf_range(0.85, 1.1))
