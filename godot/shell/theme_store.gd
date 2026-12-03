# The themes there are (#341): Plain, built in, and the theme add-ons installed (Start →
# Add-ons), each a Godot pack in its add-on's folder. The one in use is Forma's setting
# `ui.theme`; the quality level `ui.quality` (auto by default: the box's model decides).
class_name ThemeStore
extends RefCounted

const BUILT_IN := "plain"
const THEME_SETTING := "ui.theme"
const QUALITY_SETTING := "ui.quality"
const QUALITIES := ["light", "normal", "full"]

## Packs tried, by file: whether each mounted. Godot cannot take one back out until Forma
## restarts.
static var _mounted := {}


## Every theme: `{ id, name, version, author, description, main, built_in, file }`, Plain
## first, then each theme add-on turned on. One whose pack holds no readable theme.json is left
## out (and said in the log).
static func themes() -> Array:
	var out := [_read(BUILT_IN, "", true)]
	var installed = Core.theme_addons()
	for addon: Dictionary in installed if installed is Array else []:
		if not addon.enabled or addon.id == BUILT_IN:
			continue
		var path: String = addon.pack
		if not _mounted.has(path):
			# Never over Forma's own files: a pack only adds. One that is not a pack is said
			# once, and passed by after.
			_mounted[path] = ProjectSettings.load_resource_pack(path, false)
			if not _mounted[path]:
				push_warning("forma: theme %s: not a Godot pack" % addon.id)
		if not _mounted[path]:
			continue
		var theme := _read(addon.id, path, false)
		if theme.is_empty():
			push_warning("forma: theme %s: no res://themes/%s/theme.json" % [addon.id, addon.id])
			continue
		# The add-on says who it is; theme.json what to run.
		for key in ["name", "version", "author", "description"]:
			if addon.get(key) is String and addon[key] != "" and not (key == "version" and addon[key] == "0.0.0"):
				theme[key] = addon[key]
		out.append(theme)
	return out


static func _read(id: String, file: String, built_in: bool) -> Dictionary:
	var meta = JSON.parse_string(FileAccess.get_file_as_string("res://themes/%s/theme.json" % id))
	if not meta is Dictionary or not meta.get("main") is String:
		return {}
	meta.id = id
	meta.built_in = built_in
	meta.file = file
	return meta


## The theme to use: the setting's, when it is there; else Plain.
static func chosen() -> Dictionary:
	var want = Core.setting(THEME_SETTING)
	var all := themes()
	for theme: Dictionary in all:
		if theme.id == want:
			return theme
	return all[0]


## A new instance of `theme`'s main script or scene; null, said in the log, when it is not a
## FormaTheme.
static func instance(theme: Dictionary) -> FormaTheme:
	var main: String = theme.main
	var made: Object = null
	var loaded = load(main)
	if loaded is PackedScene:
		made = loaded.instantiate()
	elif loaded is GDScript:
		made = loaded.new()
	if made is FormaTheme:
		return made
	push_error("forma: theme %s: %s is not a FormaTheme" % [theme.id, main])
	if made is Node:
		made.free()
	return null


## Takes an installed theme's add-on off the box. Its pack stays mounted until Forma restarts,
## but it is no longer listed. Answers "" or why not.
static func remove(theme: Dictionary) -> String:
	if theme.built_in:
		return "Plain is built in"
	var done = await Core.task(Core.addon_remove(theme.id))
	return done.error if done is Dictionary and done.has("error") else ""


## The quality level to draw at: the setting's, or for `auto` the box's: a Pi 4 (or older)
## draws light, a Pi 5 normal, anything else (a PC) full.
static func quality() -> String:
	var level = Core.setting(QUALITY_SETTING)
	return level if level in QUALITIES else auto_quality()


static func auto_quality() -> String:
	var model := FileAccess.get_file_as_string("/proc/device-tree/model")
	if model.contains("Raspberry Pi 5"):
		return "normal"
	if model.contains("Raspberry Pi"):
		return "light"
	return "full"
