# Forma's settings pages, the same for every list of settings the core gives: Batocera's system
# settings, emulator options. A setting is a Dictionary from the core:
#   key, label, description, kind ("choice", "number" or "text"), choices [{ value, label }],
#   min, max, step (a number's), value (null: the default applies), and where it is filed:
#   section (system settings) or group (emulator options); applies: "now", "restart", "reboot".
# The page asks `load` for the settings each time it draws, and `save(key, value)` sets one
# (value null: back to the default) and answers "" or why it could not.
class_name SettingsPages
extends RefCounted

var _menu: Menu
var _keyboard: Keyboard
var _load: Callable
var _save: Callable
var _default_label: String


func _init(menu: Menu, keyboard: Keyboard, load: Callable, save: Callable,
		default_label := "Batocera's default") -> void:
	_menu = menu
	_keyboard = keyboard
	_load = load
	_save = save
	_default_label = default_label


## The page's rows: each setting with its value, under its section's heading.
func rows() -> Array:
	var all = _load.call()
	if not all is Array or all.is_empty():
		return [{ "label": "Nothing to set here", "detail": "These settings are only on Batocera" }]
	var out := []
	var section := ""
	for s: Dictionary in all:
		var filed = s.get("section", s.get("group"))
		var here: String = filed if filed is String else ""
		var row := { "label": s.label, "detail": _detail(s), "run": _open.bind(s.key) }
		if here != section:
			row["heading"] = here
			section = here
		out.append(row)
	return out


func _find(key: String) -> Dictionary:
	var all = _load.call()
	for s: Dictionary in (all if all is Array else []):
		if s.key == key:
			return s
	return {}


func _detail(s: Dictionary) -> String:
	var value := _value_label(s)
	var about = s.get("description")
	return value + (" · " + about if about is String and about != "" else "")


func _value_label(s: Dictionary) -> String:
	var value = s.get("value")
	if value == null:
		return _default_label
	for c: Dictionary in s.get("choices", []):
		if c.value == value:
			return c.label
	return String(value)


## A setting's own page: its choices, the current one marked; a text is typed instead.
func _open(key: String) -> void:
	var s := _find(key)
	if s.is_empty():
		return
	if s.kind == "text":
		var typed = await _keyboard.ask(s.label, s.value if s.value is String else "")
		if typed is String:
			_apply(s, typed if typed.strip_edges() != "" else null, false)
		return
	_menu.push(s.label, _choice_rows(s))


func _choices(s: Dictionary) -> Array:
	if s.kind != "number":
		return s.get("choices", [])
	var out := []
	var low: float = s.get("min", 0) if s.get("min") != null else 0.0
	var high: float = s.get("max", 100) if s.get("max") != null else 100.0
	var step: float = s.get("step", 1) if s.get("step") != null and s.step > 0 else 1.0
	var v := low
	while v <= high + 0.0001 and out.size() < 200:
		var text := str(int(v)) if is_equal_approx(v, roundf(v)) else str(v)
		out.append({ "value": text, "label": text })
		v += step
	return out


func _choice_rows(s: Dictionary) -> Array:
	var rows := [{ "label": ("● " if s.value == null else "") + _default_label,
		"detail": s.get("description", "") if s.get("description") is String else "",
		"run": func() -> void: _apply(s, null, true) }]
	for c: Dictionary in _choices(s):
		var on: bool = s.value != null and String(s.value) == String(c.value)
		rows.append({ "label": ("● " if on else "") + c.label,
			"run": func() -> void: _apply(s, c.value, true) })
	return rows


func _apply(s: Dictionary, value, from_choices: bool) -> void:
	var error: String = _save.call(s.key, value)
	if error != "":
		_menu.notify("Could not set it: %s" % error)
		return
	if from_choices:
		_menu.back()
	_menu.refresh(rows())
	match s.get("applies", "now"):
		"restart":
			_menu.notify("%s: from the next time Forma starts" % s.label)
		"reboot":
			_menu.notify("%s: after the console restarts" % s.label)
		_:
			_menu.notify("%s: %s" % [s.label, _value_label(_find(s.key))])
