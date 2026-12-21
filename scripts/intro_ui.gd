class_name IntroUI
extends CanvasLayer
## The opening sequence: aurora fades in over the polar night, the facility name appears, the title
## resolves, and Fröken Svea (the facility AI) welcomes you. Any key or click skips it.

signal finished
signal cue(sfx_name: String) ## asks main.gd to play a sound (the chime when Svea starts speaking)

const AURORA_SHADER := preload("res://shaders/intro_aurora.gdshader")

const LOCATION := "ANLÄGGNING 44  ·  NORRBOTTEN, SWEDEN"
const TITLE := "B O R E A L I S"
const SUBTITLE := "PHASE ANCHOR TESTING FACILITY"
const SVEA := "Good evening, and welcome to Facility 44.\nThe pit is flooded, the snow is deep, and Fröken Svea regrets any inconvenience. Please mind the water."

var _aurora_mat := ShaderMaterial.new()
var _location: Label
var _title: Label
var _subtitle: Label
var _svea: Label
var _hint: Label
var _black: ColorRect
var _tweens: Array[Tween] = []
var _done := false


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_aurora_mat.shader = AURORA_SHADER
	_aurora_mat.set_shader_parameter("intensity", 0.0)
	bg.material = _aurora_mat
	root.add_child(bg)

	# Facility name, high up
	_location = _label(LOCATION, 18, Color(0.62, 0.78, 0.9))
	_location.anchor_top = 0.2
	_location.anchor_bottom = 0.3
	root.add_child(_location)

	# Title block, centred
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(box)
	_title = _label(TITLE, 104, Color(0.95, 0.99, 1.0))
	_title.add_theme_color_override("font_shadow_color", Color(0.1, 0.9, 0.7, 0.55))
	_title.add_theme_constant_override("shadow_offset_x", 0)
	_title.add_theme_constant_override("shadow_offset_y", 0)
	_title.add_theme_constant_override("shadow_outline_size", 18)
	_title.resized.connect(func() -> void: _title.pivot_offset = _title.size * 0.5)
	box.add_child(_title)
	_subtitle = _label(SUBTITLE, 20, Color(0.35, 0.95, 0.8))
	box.add_child(_subtitle)

	# Svea's welcome, lower third, typed out
	_svea = _label(SVEA, 24, Color(0.88, 0.94, 1.0))
	_svea.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_svea.anchor_left = 0.2
	_svea.anchor_right = 0.8
	_svea.anchor_top = 0.72
	_svea.anchor_bottom = 0.92
	_svea.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_svea.visible_ratio = 0.0
	root.add_child(_svea)

	_hint = _label("PRESS ANY KEY TO SKIP", 13, Color(0.7, 0.8, 0.9, 0.5))
	_hint.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hint.anchor_left = 0.6
	_hint.anchor_right = 0.98
	_hint.anchor_top = 0.94
	_hint.anchor_bottom = 0.98
	root.add_child(_hint)

	_black = ColorRect.new()
	_black.set_anchors_preset(Control.PRESET_FULL_RECT)
	_black.color = Color.BLACK
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_black.modulate.a = 1.0 # starts black, fades up into the aurora
	root.add_child(_black)

	for n: CanvasItem in [_location, _title, _subtitle, _svea]:
		n.modulate.a = 0.0

	_play()


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.anchor_right = 1.0
	return l


func _tween() -> Tween:
	var t := create_tween()
	_tweens.append(t)
	return t


func _fade(n: CanvasItem, to: float, dur: float, delay := 0.0) -> void:
	var t := _tween()
	t.tween_interval(delay)
	t.tween_property(n, "modulate:a", to, dur)


func _play() -> void:
	# up from black into the aurora
	_fade(_black, 0.0, 1.4)
	var ta := _tween()
	ta.tween_property(_aurora_mat, "shader_parameter/intensity", 1.0, 3.6)

	# location line
	_fade(_location, 1.0, 0.9, 0.9)
	_fade(_location, 0.0, 0.7, 3.4)

	# title resolves: fades in while settling from slightly large
	_fade(_title, 1.0, 1.8, 3.6)
	_title.scale = Vector2(1.08, 1.08)
	var ts := _tween()
	ts.tween_interval(3.6)
	ts.tween_property(_title, "scale", Vector2.ONE, 2.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_fade(_subtitle, 1.0, 1.0, 5.2)

	# Svea speaks
	var tv := _tween()
	tv.tween_interval(7.0)
	tv.tween_callback(func() -> void:
		cue.emit("svea_chime")
		_svea.modulate.a = 1.0)
	tv.tween_property(_svea, "visible_ratio", 1.0, 4.6)

	# out
	var te := _tween()
	te.tween_interval(12.6)
	te.tween_property(_black, "modulate:a", 1.0, 1.2)
	te.tween_callback(_finish)


func _input(event: InputEvent) -> void:
	if _done:
		return
	if (event is InputEventKey and event.pressed and not event.echo) \
			or (event is InputEventMouseButton and event.pressed):
		get_viewport().set_input_as_handled()
		_finish()


func _finish() -> void:
	if _done:
		return
	_done = true
	for t in _tweens:
		if t.is_valid():
			t.kill()
	finished.emit()
	queue_free()
