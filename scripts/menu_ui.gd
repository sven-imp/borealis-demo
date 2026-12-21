class_name MenuUI
extends CanvasLayer
## Main menu (over a slow orbit of the level) and in-game pause menu, both with the settings panel.
## Pure UI: main.gd listens to the signals and applies the settings (see _apply_setting there).

signal play_pressed
signal resume_pressed
signal main_menu_pressed
signal quit_pressed
signal setting_changed(key: String, value: Variant)

enum Mode { MAIN, PAUSE }

const ACCENT := Color(0.35, 0.95, 0.80)

var mode := Mode.MAIN
var _root: Control
var _dim: ColorRect
var _side: TextureRect
var _column: MarginContainer
var _buttons: VBoxContainer
var _subtitle: Label
var _settings_center: CenterContainer
var _settings_list: VBoxContainer
var _footer: Label
var _in_settings := false


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS # keeps working while the game is paused
	visible = false
	_build()


func open(m: Mode) -> void:
	mode = m
	visible = true
	_dim.visible = m == Mode.PAUSE
	_side.visible = m == Mode.MAIN
	_subtitle.text = "PAUSED" if m == Mode.PAUSE else "PHASE ANCHOR TESTING FACILITY"
	_footer.visible = m == Mode.MAIN
	_show_settings(false)


func close() -> void:
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		if _in_settings:
			_show_settings(false)
		elif mode == Mode.PAUSE:
			resume_pressed.emit()


# --------------------------------------------------------------------------- construction

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = _make_theme()
	add_child(_root)

	_dim = ColorRect.new()
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.color = Color(0.0, 0.02, 0.05, 0.62)
	_root.add_child(_dim)

	# dark gradient on the left so the menu reads against the level behind it
	_side = TextureRect.new()
	_side.set_anchors_preset(Control.PRESET_FULL_RECT)
	_side.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_side.stretch_mode = TextureRect.STRETCH_SCALE
	_side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var g := Gradient.new()
	g.set_color(0, Color(0.0, 0.02, 0.04, 0.9))
	g.set_color(1, Color(0.0, 0.02, 0.04, 0.0))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_LINEAR
	gt.fill_from = Vector2(0.0, 0.0)
	gt.fill_to = Vector2(0.75, 0.0)
	gt.width = 256
	gt.height = 4
	_side.texture = gt
	_root.add_child(_side)

	_column = MarginContainer.new()
	_column.set_anchors_preset(Control.PRESET_FULL_RECT)
	_column.add_theme_constant_override("margin_left", 90)
	_column.add_theme_constant_override("margin_top", 40)
	_column.add_theme_constant_override("margin_bottom", 40)
	_root.add_child(_column)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.custom_minimum_size.x = 380
	col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_theme_constant_override("separation", 6)
	_column.add_child(col)

	var title := Label.new()
	title.text = "BOREALIS"
	title.add_theme_font_size_override("font_size", 76)
	title.add_theme_color_override("font_color", Color(0.94, 0.99, 1.0))
	title.add_theme_color_override("font_shadow_color", Color(0.1, 0.9, 0.7, 0.45))
	title.add_theme_constant_override("shadow_outline_size", 14)
	col.add_child(title)

	_subtitle = Label.new()
	_subtitle.add_theme_font_size_override("font_size", 16)
	_subtitle.add_theme_color_override("font_color", ACCENT)
	col.add_child(_subtitle)

	var gap := Control.new()
	gap.custom_minimum_size.y = 34
	col.add_child(gap)

	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 4)
	col.add_child(_buttons)

	_settings_center = CenterContainer.new()
	_settings_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_center.visible = false
	_root.add_child(_settings_center)
	_build_settings_panel()

	_footer = Label.new()
	_footer.text = "WASD move   Shift sprint   Space jump (hold to bunnyhop)   LMB / RMB portals   V inspect   F freeze   G snow   H steam   Esc menu"
	_footer.add_theme_font_size_override("font_size", 13)
	_footer.add_theme_color_override("font_color", Color(0.7, 0.8, 0.9, 0.6))
	_footer.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_footer.offset_left = 90
	_footer.offset_top = -36
	_footer.offset_bottom = -12
	_root.add_child(_footer)

	_refresh_buttons()


func _make_theme() -> Theme:
	var th := Theme.new()
	th.default_font_size = 18
	th.set_color("font_color", "Label", Color(0.86, 0.93, 0.98))

	var btn_font := Color(0.84, 0.92, 0.97)
	th.set_font_size("font_size", "Button", 22)
	th.set_color("font_color", "Button", btn_font)
	th.set_color("font_hover_color", "Button", Color.WHITE)
	th.set_color("font_pressed_color", "Button", ACCENT)
	th.set_color("font_focus_color", "Button", Color.WHITE)
	th.set_stylebox("normal", "Button", _btn_box(Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.0)))
	th.set_stylebox("hover", "Button", _btn_box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.14), ACCENT))
	th.set_stylebox("pressed", "Button", _btn_box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.28), ACCENT))
	th.set_stylebox("focus", "Button", _btn_box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.14), ACCENT))

	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.03, 0.06, 0.10, 0.95)
	panel.border_color = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.35)
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(10)
	panel.set_content_margin_all(28)
	th.set_stylebox("panel", "PanelContainer", panel)
	return th


func _btn_box(bg: Color, border: Color) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = bg
	b.border_color = border
	b.border_width_left = 4
	b.set_corner_radius_all(3)
	b.content_margin_left = 18
	b.content_margin_right = 14
	b.content_margin_top = 8
	b.content_margin_bottom = 8
	return b


func _make_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(320, 46)
	b.pressed.connect(cb)
	return b


func _refresh_buttons() -> void:
	for c in _buttons.get_children():
		c.queue_free()
	if mode == Mode.MAIN:
		_buttons.add_child(_make_button("Play", func() -> void: play_pressed.emit()))
	else:
		_buttons.add_child(_make_button("Resume", func() -> void: resume_pressed.emit()))
	_buttons.add_child(_make_button("Settings", func() -> void: _show_settings(true)))
	if mode == Mode.PAUSE:
		_buttons.add_child(_make_button("Main menu", func() -> void: main_menu_pressed.emit()))
	_buttons.add_child(_make_button("Quit", func() -> void: quit_pressed.emit()))


# --------------------------------------------------------------------------- settings panel

func _build_settings_panel() -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(720, 0)
	_settings_center.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)

	var head := Label.new()
	head.text = "SETTINGS"
	head.add_theme_font_size_override("font_size", 30)
	head.add_theme_color_override("font_color", ACCENT)
	v.add_child(head)
	v.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 420)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	_settings_list = VBoxContainer.new()
	_settings_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_settings_list)

	v.add_child(HSeparator.new())
	v.add_child(_make_button("Back", func() -> void: _show_settings(false)))


func _show_settings(on: bool) -> void:
	_in_settings = on
	_column.visible = not on
	_settings_center.visible = on
	if on:
		_fill_settings()
	else:
		_refresh_buttons()
		var first := _buttons.get_child(0) as Button
		if first != null and visible:
			first.grab_focus.call_deferred()


## Rebuilt each time it opens, so it always shows the current values (F1 / F2 change them too).
func _fill_settings() -> void:
	for c in _settings_list.get_children():
		c.queue_free()
	_add_section("Audio")
	_add_slider("master_volume", "Master volume", 0.0, 1.0, 0.01, "%d%%", 100.0)
	_add_section("Controls")
	_add_slider("mouse_sens", "Mouse sensitivity", 0.2, 3.0, 0.05, "%.2fx", 1.0)
	_add_slider("fov", "Field of view", 60.0, 110.0, 1.0, "%d°", 1.0)
	_add_check("bunnyhop", "Bunnyhopping (hold Space to hop)")
	_add_slider("viewmodel_anim", "Viewmodel animation", 0.0, 1.5, 0.05, "%d%%", 100.0)
	_add_section("Graphics")
	_add_option("quality", "Quality preset", ["Low", "Medium", "High"])
	_add_check("auto_res", "Dynamic resolution")
	_add_check("fullscreen", "Fullscreen")
	_add_check("vsync", "VSync")
	_add_section("Interface")
	_add_check("show_hud", "Show HUD (fps and controls)")
	_add_check("skip_intro", "Skip intro on startup")


func _commit(key: String, value: Variant) -> void:
	GameSettings.set_value(key, value)
	setting_changed.emit(key, value)


func _add_section(text: String) -> void:
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.8))
	_settings_list.add_child(l)


func _row(label_text: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	var l := Label.new()
	l.text = label_text
	l.custom_minimum_size.x = 270
	h.add_child(l)
	_settings_list.add_child(h)
	return h


func _add_slider(key: String, label_text: String, lo: float, hi: float, step: float, fmt: String, mult: float) -> void:
	var h := _row(label_text)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = float(GameSettings.data[key])
	s.custom_minimum_size = Vector2(260, 24)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(s)
	var v := Label.new()
	v.custom_minimum_size.x = 80
	v.text = fmt % (s.value * mult)
	h.add_child(v)
	s.value_changed.connect(func(x: float) -> void:
		v.text = fmt % (x * mult)
		_commit(key, x))


func _add_check(key: String, label_text: String) -> void:
	var h := _row(label_text)
	var c := CheckButton.new()
	c.button_pressed = bool(GameSettings.data[key])
	c.toggled.connect(func(on: bool) -> void: _commit(key, on))
	h.add_child(c)


func _add_option(key: String, label_text: String, items: Array) -> void:
	var h := _row(label_text)
	var o := OptionButton.new()
	for it: String in items:
		o.add_item(it)
	o.selected = int(GameSettings.data[key])
	o.custom_minimum_size.x = 200
	o.item_selected.connect(func(i: int) -> void: _commit(key, i))
	h.add_child(o)
