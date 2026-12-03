# Start → Add-ons (the admin's): what is installed, by category (themes, scrapers, music,
# tools), each turned on or off, set up, opened, updated or removed; and getting more from
# Forma's catalogue or from a link. Themes are add-ons too: Start → Theme chooses among them,
# and gets more through here, its category alone.
class_name AddonsPage
extends RefCounted

const CATEGORIES := [["theme", "Themes"], ["scraper", "Scrapers"], ["music", "Music"], ["tool", "Tools"]]

var _menu: Menu
var _keyboard: Keyboard
## What it asks of main: `theme_rows(id) -> Array` (a theme's page in Start → Theme), and
## `changed(category)` once an add-on came, went or changed.
var hooks := {}


func _init(menu: Menu, keyboard: Keyboard) -> void:
	_menu = menu
	_keyboard = keyboard


static func category_label(category) -> String:
	for c: Array in CATEGORIES:
		if c[0] == category:
			return c[1]
	return "Others"


## Its version to show: none for a theme moved in from before themes were add-ons ("0.0.0").
static func _version(a: Dictionary) -> String:
	var v = a.get("version")
	return v if v is String and v != "0.0.0" else ""


static func _installed() -> Array:
	var got = Core.addons()
	return got if got is Array else []


func rows() -> Array:
	var all := _installed()
	var out := []
	for c: Array in CATEGORIES:
		var mine := all.filter(func(a: Dictionary) -> bool: return a.get("category") == c[0])
		for i in mine.size():
			out.append(_addon_row(mine[i], c[1] if i == 0 else ""))
	# One whose addon.json cannot be read has no category: it is listed with why.
	var broken := all.filter(func(a: Dictionary) -> bool: return a.get("category") == null)
	for i in broken.size():
		out.append(_addon_row(broken[i], "Cannot be read" if i == 0 else ""))
	if all.is_empty():
		out.append({ "heading": "Installed", "label": "None yet", "detail": "Get some below" })
	out.append({ "heading": "More", "label": "Get add-ons…", "detail": "From Forma's catalogue, each checked before it is installed",
		"run": func() -> void:
			_menu.notify("Asking the catalogue…")
			_menu.push("Get add-ons", await catalogue_rows("")) })
	out.append({ "label": "From a link…", "detail": "An add-on package anyone made: you are asked first",
		"run": func() -> void: _menu.push("From a link", link_rows("add-on")) })
	return out


func _addon_row(a: Dictionary, heading: String) -> Dictionary:
	var state: String
	if a.get("problem") is String:
		state = "Cannot run: " + a.problem
	elif not a.enabled:
		state = "Off"
	elif a.get("update") is String:
		state = "Update to %s" % a.update
	else:
		state = "On"
	var bits := [_version(a), state]
	return { "heading": heading, "label": a.name, "detail": " · ".join(bits.filter(func(b: String) -> bool: return b != "")),
		"run": func() -> void: _menu.push(a.name, _one_rows(a.id)) }


## One add-on: what it is and may do, on or off, its settings, its pages, update, remove.
func _one_rows(id: String) -> Array:
	var found := _installed().filter(func(x: Dictionary) -> bool: return x.id == id)
	if found.is_empty():
		return [{ "label": "It is no longer installed" }]
	var a: Dictionary = found[0]
	var again := func() -> void: _menu.refresh(_one_rows(id))
	var out := []
	var about := [category_label(a.get("category")).trim_suffix("s") if a.get("category") != "music" else "Music",
		_version(a), a.get("author") if a.get("author") is String else ""]
	out.append({ "label": a.description if a.get("description") is String else a.name,
		"detail": " · ".join(about.filter(func(b: String) -> bool: return b != "")) })
	if a.get("problem") is String:
		out.append({ "label": "It cannot run", "detail": a.problem })
	if a.get("category") == "theme" and hooks.has("theme_rows") and a.enabled and not a.get("problem") is String:
		out.append({ "label": "Use it", "detail": "Its page in Start → Theme",
			"run": func() -> void: _menu.push(a.name, hooks.theme_rows.call(id)) })
	if a.get("menu") is Dictionary and a.enabled and not a.get("problem") is String:
		out.append({ "label": "Open %s" % a.menu.label, "detail": a.menu.description if a.menu.get("description") is String else "Its pages",
			"run": func() -> void: _open_page(id, PackedStringArray()) })
	out.append({ "label": "Turned on" if a.enabled else "Turned off", "detail": "A to turn it %s" % ("off" if a.enabled else "on"),
		"run": func() -> void:
			var error: String = Core.addon_change("enable", { "id": id, "on": not a.enabled })
			if error != "":
				_menu.notify("Could not: %s" % error)
			_changed(a)
			again.call() })
	for i in a.settings.size():
		var n: Dictionary = a.settings[i]
		var detail: String
		if n.set:
			detail = "Entered" if n.secret else String(n.get("value", ""))
		else:
			detail = "Needed: A to enter" if n.required else "Optional: A to enter"
		out.append({ "heading": "Settings" if i == 0 else "", "label": n.label, "detail": detail,
			"run": func() -> void:
				var typed = await _keyboard.ask(n.label, "" if n.secret or not n.get("value") is String else n.value, n.secret)
				if not typed is String:
					return
				var error: String = Core.addon_change("setting", { "id": id, "key": n.key, "value": typed })
				_menu.notify("Could not: %s" % error if error != "" else ("%s saved" % n.label if typed.strip_edges() != "" else "%s cleared" % n.label))
				again.call() })
	var may: Array = a.get("permissionDescriptions", [])
	if a.get("category") == "theme":
		may = ["run its own code to draw Forma, with Forma's rights on this box"]
	for i in may.size():
		out.append({ "heading": "What it may do" if i == 0 else "", "label": may[i] })
	if not a.hosts.is_empty():
		out.append({ "label": "Sites it may reach", "detail": ", ".join(a.hosts) })
	if a.get("update") is String:
		out.append({ "heading": "Version", "label": "Update to %s" % a.update, "detail": "From Forma's catalogue",
			"run": func() -> void: await _install(a.name, id, false, true) })
	out.append({ "heading": "" if a.get("update") is String else "Version", "label": "Remove", "danger": true,
		"detail": "Takes it off the box",
		"run": func() -> void: _menu.push("Remove %s?" % a.name, [
			{ "label": "Keep it", "run": _menu.back },
			{ "label": "Remove it", "danger": true, "detail": "Its files and settings go", "run": func() -> void:
				_menu.notify("Removing %s…" % a.name)
				var done = await Core.task(Core.addon_remove(id))
				if done is Dictionary and done.has("error"):
					_menu.notify("Could not remove it: %s" % done.error)
					_menu.back()
					return
				_menu.back()
				_menu.back()
				_changed(a)
				if _menu.showing() == "Add-ons":
					_menu.refresh(rows())
				_menu.notify("%s removed" % a.name) },
		]) })
	return out


func _changed(a: Dictionary) -> void:
	if hooks.has("changed"):
		hooks.changed.call(a.get("category"))


# --- Catalogue ------------------------------------------------------------------------------

## The catalogue's add-ons, by category; `only` keeps one category ("" for all).
func catalogue_rows(only: String) -> Array:
	var got = await Core.task(Core.addon_catalogue())
	if not got is Dictionary or got.has("error"):
		return [{ "label": "The catalogue does not answer",
			"detail": "%s. A: try again" % (got.error if got is Dictionary else "No answer"),
			"run": func() -> void: _menu.refresh(await catalogue_rows(only)) }]
	var out := []
	if got.get("stale", false):
		out.append({ "label": "Offline: the catalogue from a moment ago" })
	for c: Array in CATEGORIES:
		if only != "" and c[0] != only:
			continue
		var mine: Array = got.addons.filter(func(e: Dictionary) -> bool: return e.category == c[0])
		for i in mine.size():
			var entry: Dictionary = mine[i]
			var state: String
			if not entry.runsHere:
				state = "Needs another Forma"
			elif not entry.installed is String:
				state = "A to install"
			elif entry.update:
				state = "A to update from %s" % entry.installed
			else:
				state = "Installed"
			var bits := [entry.version, entry.author if entry.get("author") is String else "", state]
			out.append({ "heading": c[1] if i == 0 and only == "" else "", "label": entry.name,
				"detail": " · ".join(bits.filter(func(b: String) -> bool: return b != "")),
				"run": func() -> void:
					if state == "A to install" or state.begins_with("A to update"):
						_menu.push(entry.name, _offer_rows(entry, only)) })
	if out.is_empty() or (out.size() == 1 and got.get("stale", false)):
		out.append({ "label": "Nothing in the catalogue yet" if only == "" else "No %s in the catalogue yet" % category_label(only).to_lower() })
	return out


## Before installing: what it is and what it may do; Cancel is where A lands.
func _offer_rows(entry: Dictionary, only: String) -> Array:
	var out := [{ "label": "Cancel", "run": _menu.back }]
	var may: Array = entry.permissionDescriptions
	if entry.category == "theme":
		may = ["run its own code to draw Forma, with Forma's rights on this box"]
	out.append({ "label": "Install %s" % entry.version if not entry.installed is String else "Update to %s" % entry.version,
		"detail": entry.description if entry.get("description") is String else "",
		"run": func() -> void:
			_menu.back()
			await _install(entry.name, entry.id, false, entry.installed is String)
			if _menu.showing() in ["Get add-ons", "Get themes"]:
				_menu.refresh(await catalogue_rows(only)) })
	for i in may.size():
		out.append({ "heading": "It may" if i == 0 else "", "label": may[i] })
	return out


## Anyone's add-on: what it can do is said first, and Cancel is where A lands.
func link_rows(what: String) -> Array:
	return [
		{ "label": "Cancel", "detail": "Nothing is installed", "run": _menu.back },
		{ "label": "I trust it: type the link", "danger": true,
			"detail": "Nobody has checked this one. A theme runs its own code on this box",
			"run": func() -> void:
				var url = await _keyboard.ask("The %s's link (https://…/<id>.zip)" % what, "https://")
				if not url is String or url.strip_edges() in ["", "https://"]:
					return
				_menu.back()
				await _install("The %s" % what, url.strip_edges(), true, false) },
	]


func _install(name: String, source: String, link: bool, update: bool) -> void:
	_menu.notify("Downloading %s…" % name)
	var done = await Core.task(Core.addon_install(source, link))
	if not done is Dictionary or done.has("error"):
		_menu.notify("Could not install it: %s" % (done.error if done is Dictionary else "no answer"))
		return
	_changed(done)
	var theme: bool = done.get("category") == "theme"
	if update:
		_menu.notify("%s updated%s" % [done.name, ": the new version is used from Forma's next start" if theme else ""])
	else:
		_menu.notify("%s installed%s" % [done.name, ": choose it in Start → Theme" if theme else ""])


# --- A tool's pages -------------------------------------------------------------------------

## Opens one of a tool's pages, drawn by Forma from the rows it gives.
func _open_page(id: String, path: PackedStringArray) -> void:
	var page = await Core.task(Core.addon_page(id, path, "", null))
	if not page is Dictionary or page.has("error"):
		_menu.notify("It did not answer: %s" % (page.error if page is Dictionary else "no answer"))
		return
	_menu.push(page.title if page.get("title") is String else "Add-on", _page_rows(id, path, page))


func _page_rows(id: String, path: PackedStringArray, page: Dictionary) -> Array:
	var out := []
	for r: Dictionary in page.rows:
		var row := { "label": r.label, "detail": r.detail if r.get("detail") is String else "",
			"heading": r.heading if r.get("heading") is String else "" }
		var choices := []
		if r.get("open") is Array:
			row.run = _open_page.bind(id, PackedStringArray(r.open))
		elif r.get("action") is String:
			row.run = _act.bind(id, path, r.action, r.get("ask"), null)
		# Left and right, and Y, in the current Forma: here a small page of their own.
		if r.get("adjust") is String:
			choices.append({ "label": "Less", "run": func() -> void:
				_menu.back()
				_act(id, path, r.adjust, null, -1) })
			choices.append({ "label": "More", "run": func() -> void:
				_menu.back()
				_act(id, path, r.adjust, null, 1) })
		if r.get("alt") is Dictionary and r.alt.get("action", "") != "":
			choices.append({ "label": r.alt.label, "run": func() -> void:
				_menu.back()
				_act(id, path, r.alt.action, null, null) })
		if not choices.is_empty():
			if row.has("run"):
				choices.push_front({ "label": r.label, "run": func() -> void:
					_menu.back()
					row.run.call() })
			row.run = func() -> void: _menu.push(r.label, choices)
		out.append(row)
	if out.is_empty():
		out.append({ "label": "Nothing here" })
	return out


## Runs an action, asking for text first when the row says; then does what it answers.
func _act(id: String, path: PackedStringArray, action: String, ask, input) -> void:
	if ask is Dictionary:
		var typed = await _keyboard.ask(ask.title, ask.value if ask.get("value") is String else "", ask.get("secret", false))
		if not typed is String:
			return
		input = typed
	var out = await Core.task(Core.addon_page(id, path, action, input))
	if not out is Dictionary or out.has("error"):
		_menu.notify("It did not answer: %s" % (out.error if out is Dictionary else "no answer"))
		return
	if out.get("notify") is String:
		_menu.notify(out.notify)
	if out.get("back", false):
		_menu.back()
	elif out.get("open") is Array:
		await _open_page(id, PackedStringArray(out.open))
	else:
		# The page as it is now.
		var page = await Core.task(Core.addon_page(id, path, "", null))
		if page is Dictionary and not page.has("error"):
			_menu.refresh(_page_rows(id, path, page))
