# Forma's settings pages, the same for every list of settings the core gives: Batocera's system
# settings, emulator options. A setting is a Dictionary from the core:
#   key, label, description, kind ("choice", "number" or "text"), choices [{ value, label }],
#   min, max, step (a number's), value (null: not set here), default, inherited { value, from },
#   where it is filed: section (system settings) or group (emulator options), and submenu (a page
#   of its own); applies: "now", "restart" or "reboot".
# `load` gives the settings, as a list or as an options page { options, cores } (whose emulator
# and core become one Core row); it is asked again each time a page draws, as another emulator
# means other options. `save(key, value)` sets one (null: not set here) and answers "" or why not.
class_name SettingsPages
extends RefCounted

## Words Batocera writes in capitals that stay so in sentence case.
const KEEP_CAPS := ["AI", "API", "BIOS", "CPU", "CRT", "FPS", "GPU", "HD", "HUD", "MSAA", "NTSC",
	"OSD", "PAL", "PNG", "RAM", "RGB", "SNES", "NES", "USB", "VRR", "XBR"]
const BREAKS := " /(),.&-"

var _menu: Menu
var _keyboard: Keyboard
var _load: Callable
var _save: Callable
var _default_label: String
## Rows put at the top of the main page, after the core (the shader, in emulator options).
var top_rows := Callable()
## `note(setting) -> String`: a setting that cannot be changed here now, said instead of its row
## (Bezel while koko-aio draws its own); "" for the usual row.
var note := Callable()
## Keys never listed (the shader set: the shader row is the one place to choose it).
var hidden: Array = []


func _init(menu: Menu, keyboard: Keyboard, load: Callable, save: Callable,
		default_label := "Default") -> void:
	_menu = menu
	_keyboard = keyboard
	_load = load
	_save = save
	_default_label = default_label


## `GAME ASPECT RATIO` as `Game aspect ratio`; `AI`, `4K`, `N64` and the like stay.
static func sentence(label: String) -> String:
	if label != label.to_upper():
		return label
	var out := ""
	var word := ""
	var first := true
	for c in label + " ":
		if not c in BREAKS:
			word += c
			continue
		if word != "":
			var has_letter := word.to_lower() != word
			var has_digit := false
			var bare := ""
			for k in word:
				if k >= "0" and k <= "9":
					has_digit = true
				if (k >= "A" and k <= "Z") or (k >= "0" and k <= "9"):
					bare += k
			if not has_letter or has_digit or bare in KEEP_CAPS:
				out += word
			else:
				out += (word[0] + word.substr(1).to_lower()) if first else word.to_lower()
			if has_letter:
				first = false
			word = ""
		out += c
	return out.left(-1)


func _items() -> Array:
	var got = _load.call()
	if got is Dictionary:
		return got.get("options", [])
	return got if got is Array else []


func _cores() -> Array:
	var got = _load.call()
	return got.get("cores", []) if got is Dictionary else []


## The rows of a page: the top one (`submenu` empty), or a submenu's.
func rows(submenu := "") -> Array:
	var items := _items()
	if items.is_empty():
		return [{ "label": "Nothing to set here", "detail": "These settings are only on Batocera" }]
	var cores := _cores()
	var one_core_row: bool = submenu == "" and not cores.is_empty() \
		and items.any(func(o: Dictionary) -> bool: return o.key == "emulator")
	var here := items.filter(func(o: Dictionary) -> bool:
		return _submenu_of(o) == submenu and not o.key in hidden \
			and not (one_core_row and (o.key == "emulator" or o.key == "core")))
	var out := []
	if one_core_row:
		out.append(_core_row(cores))
	# Ungrouped first, in Batocera's order; then each group under its heading.
	var groups := [""]
	for o: Dictionary in here:
		if not _group_of(o) in groups:
			groups.append(_group_of(o))
	for group: String in groups:
		# The top rows come after the ungrouped settings (the emulator, video mode), before the
		# first group.
		if group != "" and submenu == "" and top_rows.is_valid() and not out.any(func(r: Dictionary) -> bool: return r.get("top", false)):
			for r: Dictionary in top_rows.call():
				r["top"] = true
				out.append(r)
		var first := true
		for o: Dictionary in here:
			if _group_of(o) != group:
				continue
			var said: String = note.call(o) if note.is_valid() else ""
			var row := { "label": sentence(o.label), "detail": said if said != "" else _detail(o) }
			if said == "":
				row["run"] = _open.bind(o.key)
			if first and group != "":
				row["heading"] = sentence(group)
			first = false
			out.append(row)
	if submenu == "" and top_rows.is_valid() and not out.any(func(r: Dictionary) -> bool: return r.get("top", false)):
		out.append_array(top_rows.call())
	if submenu == "":
		var pages := []
		for o: Dictionary in items:
			var name := _submenu_of(o)
			if name != "" and not name in pages:
				pages.append(name)
		for i in pages.size():
			var name: String = pages[i]
			var inside := items.filter(func(o: Dictionary) -> bool: return _submenu_of(o) == name and not o.key in hidden)
			var set_here := inside.filter(func(o: Dictionary) -> bool: return o.value != null).size()
			var row := { "label": sentence(name) + "…",
				"detail": "%d set here" % set_here if set_here > 0 else "%d options" % inside.size(),
				"run": func() -> void: _menu.push(sentence(name), rows(name)) }
			if i == 0:
				row["heading"] = "More"
			out.append(row)
	return out


func _group_of(o: Dictionary) -> String:
	var filed = o.get("section", o.get("group"))
	return filed if filed is String else ""


func _submenu_of(o: Dictionary) -> String:
	return o.submenu if o.get("submenu") is String else ""


func _find(key: String) -> Dictionary:
	for o: Dictionary in _items():
		if o.key == key:
			return o
	return {}


func _detail(o: Dictionary) -> String:
	var about = o.get("description")
	return _value_label(o) + (" · " + about if about is String and about != "" else "")


func _label_of(o: Dictionary, value) -> String:
	for c: Dictionary in o.get("choices", []):
		if String(c.value) == String(value):
			return c.label
	return String(value)


## What it is now: set here, inherited from a level above, or Batocera's default.
func _value_label(o: Dictionary) -> String:
	if o.get("value") != null:
		return _label_of(o, o.value)
	return _unset_label(o)


## What applies when it is not set here.
func _unset_label(o: Dictionary) -> String:
	var inherited = o.get("inherited")
	if inherited is Dictionary:
		return "%s · %s (%s)" % [_default_label, _label_of(o, inherited.value),
			"every game" if inherited.from == "global" else "system"]
	if o.get("default") != null:
		return "%s · %s" % [_default_label, _label_of(o, o.default)]
	return _default_label


## A setting's own page: its choices, the current one marked; a text is typed instead.
func _open(key: String) -> void:
	var o := _find(key)
	if o.is_empty():
		return
	if o.kind == "text":
		var typed = await _keyboard.ask(sentence(o.label), o.value if o.value is String else "")
		if typed is String:
			_apply(o, typed if typed.strip_edges() != "" else null, false)
		return
	_menu.push(sentence(o.label), _choice_rows(o))


func _choices(o: Dictionary) -> Array:
	if o.kind != "number":
		return o.get("choices", [])
	var out := []
	var low: float = o.min if o.get("min") != null else 0.0
	var high: float = o.max if o.get("max") != null else 100.0
	var step: float = o.step if o.get("step") != null and o.step > 0 else 1.0
	var v := low
	while v <= high + 0.0001 and out.size() < 200:
		var text := str(int(v)) if is_equal_approx(v, roundf(v)) else str(v)
		out.append({ "value": text, "label": text })
		v += step
	return out


func _choice_rows(o: Dictionary) -> Array:
	var rows := [{ "label": ("● " if o.value == null else "") + _unset_label(o),
		"detail": o.description if o.get("description") is String else "",
		"run": func() -> void: _apply(o, null, true) }]
	for c: Dictionary in _choices(o):
		var on: bool = o.value != null and String(o.value) == String(c.value)
		rows.append({ "label": ("● " if on else "") + c.label,
			"run": func() -> void: _apply(o, c.value, true) })
	return rows


func _apply(o: Dictionary, value, from_choices: bool) -> void:
	var error: String = _save.call(o.key, value)
	if error != "":
		_menu.notify("Could not set it: %s" % error)
		return
	if from_choices:
		_menu.back()
	_menu.refresh(rows(_submenu_of(o)))
	match o.get("applies", "now"):
		"restart":
			_menu.notify("%s: from the next time Forma starts" % sentence(o.label))
		"reboot":
			_menu.notify("%s: after the console restarts" % sentence(o.label))
		_:
			_menu.notify("%s: %s" % [sentence(o.label), _value_label(_find(o.key))])


# --- The emulator and core as one row ---------------------------------------------------------

func _core_key(c: Dictionary) -> String:
	return "%s/%s" % [c.emulator, c.core]


## Every core the system can run, a standalone emulator as one of them. Choosing sets the
## emulator, then its core where it has some to choose from.
func _core_row(cores: Array) -> Dictionary:
	var emulator := _find("emulator")
	var core := _find("core")
	var is_set: bool = emulator.value != null or (not core.is_empty() and core.value != null)
	var now := _current_core(emulator, core, cores)
	var label: String = now.get("label", "?")
	return { "label": "Core", "detail": label if is_set else "%s · %s" % [_default_label, label],
		"run": func() -> void:
			var rows := [{ "label": ("● " if not is_set else "") + _default_label,
				"detail": "What the system runs when nothing is set",
				"run": func() -> void: _choose_core({}) }]
			for c: Dictionary in cores:
				var on: bool = is_set and not now.is_empty() and _core_key(c) == _core_key(now)
				rows.append({ "label": ("● " if on else "") + c.label + (" (default)" if c.get("default", false) else ""),
					"run": func() -> void: _choose_core(c) })
			_menu.push("Core", rows) }


func _current_core(emulator: Dictionary, core: Dictionary, cores: Array) -> Dictionary:
	var em = _now(emulator)
	var co = _now(core) if not core.is_empty() else em
	for c: Dictionary in cores:
		if c.emulator == em and c.core == co:
			return c
	for c: Dictionary in cores:
		if c.emulator == em:
			return c
	return {}


## What applies now: set here, inherited, or the default.
func _now(o: Dictionary):
	if o.is_empty():
		return null
	if o.get("value") != null:
		return o.value
	if o.get("inherited") is Dictionary:
		return o.inherited.value
	return o.get("default")


func _choose_core(c: Dictionary) -> void:
	# Unsetting the emulator unsets its core too.
	var error: String = _save.call("emulator", null if c.is_empty() else c.emulator)
	if error == "" and not c.is_empty() and not _find("core").is_empty():
		error = _save.call("core", c.core)
	if error != "":
		_menu.notify("Could not set it: %s" % error)
		return
	_menu.back()
	_menu.refresh(rows())
	_menu.notify("Core: %s" % (c.label if not c.is_empty() else _default_label))
