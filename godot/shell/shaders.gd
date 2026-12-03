# How games look at one level of the emulator options, as the current Forma has it: the shader,
# one choice (none, Forma's koko-aio from one of its presets, or one of Batocera's own sets).
# With koko-aio's, its essential settings below it, and every other by section. Global sets it
# for every game; a system or a game says otherwise for itself. Used by the next launch.
class_name ShaderRows
extends RefCounted

## Where an inherited value comes from, said briefly.
const FROM := { "global": "global", "system": "system", "preset": "preset", "shader": "koko-aio" }

var _menu: Menu
var _keyboard: Keyboard
var _system: String
var _game_id: int
## Draws the options page again (after the shader changed, its rows change).
var _redraw: Callable


func _init(menu: Menu, keyboard: Keyboard, system: String, game_id: int, redraw: Callable) -> void:
	_menu = menu
	_keyboard = keyboard
	_system = system
	_game_id = game_id
	_redraw = redraw


func page() -> Variant:
	return Core.shaders(_system, _game_id)


## The note for Batocera's Bezel option where koko-aio draws its own.
func bezel_note(o: Dictionary) -> String:
	if o.key != "bezel":
		return ""
	var s = page()
	return "Off · koko-aio draws the bezel" if s is Dictionary and s.get("drawsBezel", false) else ""


static func _switch(p: Dictionary) -> bool:
	return p.min == 0 and p.max == 1 and p.step == 1


## `0.450000` as `0.45`, to as many decimals as its step has.
static func shown(value: float, step: float) -> String:
	var decimals := mini(4, str(step).get_slice(".", 1).length() if "." in str(step) else 0)
	return str(snappedf(value, pow(10, -decimals))) if decimals > 0 else str(int(roundf(value)))


static func _value_text(p: Dictionary, value: float) -> String:
	return ("On" if value >= 0.5 else "Off") if _switch(p) else shown(value, p.step)


static func _param_detail(p: Dictionary) -> String:
	if p.value != null:
		return _value_text(p, p.value)
	return "Default · %s (%s)" % [_value_text(p, p.inherited.value), FROM.get(p.inherited.from, p.inherited.from)]


func _choice_label(s: Dictionary, value: String) -> String:
	for c: Dictionary in s.shader.choices:
		if c.value == value:
			return c.label
	if value == "default":
		return "Batocera default"
	return "CRT · " + value.get_file().replace("-", " ").replace("_", " ")


func rows() -> Array:
	var s = page()
	if not s is Dictionary:
		return []
	if not s.available:
		return [{ "heading": "Shader", "label": "Shader", "detail": "koko-aio is not installed (Batocera 41 and later ship it)" }]
	var shader: Dictionary = s.shader
	var global := _system == "" and _game_id < 0
	var now: String = shader.value if shader.value is String else shader.inherited.value
	var out := [{ "heading": "Shader", "label": "Shader",
		"detail": _choice_label(s, shader.value) if shader.value is String \
			else "Default · %s (%s)" % [_choice_label(s, shader.inherited.value), FROM.get(shader.inherited.from, shader.inherited.from)],
		"run": func() -> void: _menu.push("Shader", _choice_rows(s, global)) }]
	if not now.begins_with("crt:"):
		return out
	var params := {}
	for section: Dictionary in s.sections:
		for p: Dictionary in section.params:
			params[p.key] = p
	for key: String in s.essentials:
		if params.has(key):
			out.append(_param_row(params[key]))
	var set_here := params.values().filter(func(p: Dictionary) -> bool: return p.value != null).size()
	out.append({ "label": "All settings…", "detail": "%d settings in %d sections%s" % [params.size(), s.sections.size(),
		" · %d set here" % set_here if set_here > 0 else ""],
		"run": func() -> void: _menu.push("All settings", _section_list()) })
	return out


func _choice_rows(s: Dictionary, global: bool) -> Array:
	var shader: Dictionary = s.shader
	var out := []
	if not global:
		out.append({ "label": ("● " if shader.value == null else "") + "Default · %s" % _choice_label(s, shader.inherited.value),
			"detail": "What the level above has", "run": _choose.bind("") })
	for c: Dictionary in shader.choices:
		out.append({ "label": ("● " if shader.value == c.value else "") + c.label, "run": _choose.bind(c.value) })
	return out


func _choose(choice: String) -> void:
	var error: String = Core.set_shader(_system, _game_id, "choice", choice)
	_menu.back()
	if error != "":
		_menu.notify("Could not: %s" % error)
	_redraw.call()


func _param(key: String) -> Dictionary:
	var s = page()
	if s is Dictionary:
		for section: Dictionary in s.sections:
			for p: Dictionary in section.params:
				if p.key == key:
					return p
	return {}


func _save_param(key: String, value) -> void:
	var error: String = Core.set_shader(_system, _game_id, key, value)
	if error != "":
		_menu.notify("Could not: %s" % error)


## A setting's row: a switch flips with A; a number opens its own page.
func _param_row(p: Dictionary) -> Dictionary:
	var row := { "label": p.label, "detail": _param_detail(p) }
	if _switch(p):
		row.run = func() -> void:
			var now: float = p.value if p.value != null else p.inherited.value
			_save_param(p.key, 0.0 if now >= 0.5 else 1.0)
			_redraw_here()
	else:
		# Back shows the page under it with the new value.
		row.run = func() -> void: _menu.push(p.label, _number_rows(p.key), func() -> bool:
			_menu.back()
			_redraw_here()
			return false)
	return row


## Whatever page is on top, drawn again: the options page, a section, a number.
func _redraw_here() -> void:
	var title := _menu.showing()
	if title == "All settings":
		_menu.refresh(_section_list())
	else:
		var s = page()
		var found := false
		if s is Dictionary:
			for section: Dictionary in s.sections:
				if section.title == title:
					_menu.refresh(_section_rows(title))
					found = true
		if not found:
			_redraw.call()


func _number_rows(key: String) -> Array:
	var p := _param(key)
	if p.is_empty():
		return [{ "label": "No such setting" }]
	var now: float = p.value if p.value != null else p.inherited.value
	var step := func(by: int) -> void:
		var next := clampf(snappedf(now + by * p.step, 0.000001), p.min, p.max)
		if next != now:
			_save_param(key, next)
		_menu.refresh(_number_rows(key))
	var out := [
		{ "label": "Now: %s" % _param_detail(p), "detail": "From %s to %s" % [shown(p.min, p.step), shown(p.max, p.step)] },
		{ "label": "More", "detail": "+%s" % shown(p.step, p.step), "run": step.bind(1) },
		{ "label": "Less", "detail": "−%s" % shown(p.step, p.step), "run": step.bind(-1) },
		{ "label": "Type a value…", "run": func() -> void:
			var typed = await _keyboard.ask("%s (%s to %s)" % [p.label, shown(p.min, p.step), shown(p.max, p.step)], shown(now, p.step))
			if not typed is String:
				return
			if typed.strip_edges() == "":
				_save_param(key, null)
			elif typed.replace(",", ".").is_valid_float():
				_save_param(key, clampf(typed.replace(",", ".").to_float(), p.min, p.max))
			else:
				_menu.notify("%s is not a number" % typed)
			_menu.refresh(_number_rows(key)) },
	]
	if p.value != null:
		out.append({ "label": "Default", "detail": "What the level above or the preset has", "run": func() -> void:
			_save_param(key, null)
			_menu.refresh(_number_rows(key)) })
	return out


## koko-aio's sections, each a page of its settings.
func _section_list() -> Array:
	var s = page()
	if not s is Dictionary:
		return []
	var out := []
	for section: Dictionary in s.sections:
		var lead := {}
		for p: Dictionary in section.params:
			if p.key == section.get("switch"):
				lead = p
		var set_here: int = section.params.filter(func(p: Dictionary) -> bool: return p.value != null).size()
		var bits := []
		if not lead.is_empty():
			bits.append(_value_text(lead, lead.value if lead.value != null else lead.inherited.value))
		bits.append("%d set here" % set_here if set_here > 0 else "%d settings" % section.params.size())
		out.append({ "label": section.title + "…", "detail": " · ".join(bits),
			"run": func() -> void: _menu.push(section.title, _section_rows(section.title)) })
	return out


func _section_rows(title: String) -> Array:
	var s = page()
	if s is Dictionary:
		for section: Dictionary in s.sections:
			if section.title == title:
				return section.params.map(_param_row)
	return []
