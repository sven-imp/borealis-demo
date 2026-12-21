class_name GameSettings
extends RefCounted
## Player settings, saved to user://settings.cfg. main.gd applies them (see _apply_setting);
## menu_ui.gd edits them.

const PATH := "user://settings.cfg"

static var data := {
	"master_volume": 0.8, # 0..1
	"mouse_sens": 1.0, # multiplier on the base sensitivity
	"fov": 75.0,
	"viewmodel_anim": 1.0, # strength of weapon sway / bob / landing kick
	"quality": 2, # 0 low, 1 medium, 2 high
	"auto_res": true, # dynamic 3D resolution
	"fullscreen": false,
	"vsync": false,
	"bunnyhop": true, # Source-style air strafing, hold Space to keep hopping
	"show_hud": true,
	"skip_intro": false,
}


static func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	for k: String in data.keys():
		var def: Variant = data[k]
		var v: Variant = cfg.get_value("settings", k, def)
		# only accept a value of the same kind as the default (ignores a hand-edited / stale file)
		if typeof(v) == typeof(def) or (typeof(def) == TYPE_FLOAT and typeof(v) == TYPE_INT):
			data[k] = v


static func save_settings() -> void:
	var cfg := ConfigFile.new()
	for k: String in data.keys():
		cfg.set_value("settings", k, data[k])
	cfg.save(PATH)


static func set_value(key: String, value: Variant) -> void:
	data[key] = value
	save_settings()
