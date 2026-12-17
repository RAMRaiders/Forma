# Start → Scraper (the admin's), as the current Forma's ROMs → Media has it: the services'
# accounts, asked in order; the region profile and how games' names are shown; and scraping
# the systems chosen, in the background. Moving a row or taking it off, which the current Forma
# does with left, right and Y, is a small page of its own here.
class_name ScraperPage
extends RefCounted

## What a run does with a game already scraped: skipScraped, replace, label.
const EXISTING := [[true, false, "Skip them"], [false, false, "Fill in what is missing"], [false, true, "Replace what they have"]]
const NAME_STYLES := [
	["asGiven", "As scraped", "The Adventures of Batman & Robin: sorted under T"],
	["articleLast", "Article last", "Adventures of Batman & Robin, The: as No-Intro names games"],
	["subjectFirst", "Subject first", "Batman & Robin, The Adventures of: sorted under B"],
]

var _menu: Menu
var _keyboard: Keyboard
## Starts a run over a scope (main follows it).
var _start: Callable
## The systems chosen for a run, kept while Forma runs.
var _chosen := {}


func _init(menu: Menu, keyboard: Keyboard, start: Callable) -> void:
	_menu = menu
	_keyboard = keyboard
	_start = start


static func _settings() -> Dictionary:
	var got = Core.scraper("settings", {})
	return got if got is Dictionary else { "error": "No answer" }


## The settings changed (`change`): saved, and the page on top drawn again by `rows`.
func _save(change: Dictionary, rows: Callable) -> void:
	var got = Core.scraper("configure", change)
	if got is Dictionary and got.has("error"):
		_menu.notify("Could not: %s" % got.error)
	_menu.refresh(rows.call())


func rows() -> Array:
	var settings := _settings()
	if settings.has("error"):
		return [{ "label": "The scraper does not answer", "detail": settings.error }]
	var status = Core.scraper("status", {})
	var out := []
	if status is Dictionary and status.get("running", false):
		out.append({ "heading": "Scraping", "label": "Stop scraping",
			"detail": "%s: %d of %d · after the game it is on" % [status.get("scope", ""), status.done, status.total],
			"run": func() -> void:
				Core.scraper("stop", {})
				_menu.notify("Stopping after this game…") })
	var problems: Array = status.get("problems", []) if status is Dictionary else []
	for i in mini(problems.size(), 3):
		out.append({ "heading": "Problems" if i == 0 else "", "label": problems[problems.size() - 1 - i] })
	var on: Array = settings.sources.filter(func(s: Dictionary) -> bool: return s.enabled)
	var unready: int = on.filter(func(s: Dictionary) -> bool: return not s.ready).size()
	out.append({ "heading": "Media", "label": "Accounts",
		"detail": "%d of %d services on%s" % [on.size(), settings.sources.size(), " · %d to set up" % unready if unready > 0 else ""],
		"run": func() -> void: _menu.push("Accounts", _accounts_rows()) })
	out.append({ "label": "Profile", "detail": _profile_line(settings),
		"run": func() -> void: _menu.push("Profile", _profile_rows()) })
	var running: bool = status is Dictionary and status.get("running", false)
	out.append({ "label": "Scrape", "detail": "Scraping now: see the bottom of the screen" if running else "Choose the systems, then start",
		"run": (func() -> void: _menu.notify("A run is going on")) if running else (func() -> void:
			_menu.push("Scrape", _scrape_rows())
			# Its systems, chosen on the page over it, show once back, and Start takes them.
			_menu.rebuild_on_return(_scrape_rows)) })
	return out


## What a run did, in a line: `12 found · 3 not found · 1736 skipped, scraped before`.
static func summary(status: Dictionary) -> String:
	var parts := ["%d found" % status.get("found", 0), "%d not found" % status.get("notFound", 0)]
	if status.get("skipped", 0) > 0:
		parts.append("%d had everything" % status.skipped)
	var before: int = status.get("scrapedBefore", 0)
	if before > 0:
		parts.append("%d skipped, scraped before" % before)
	var problems: Array = status.get("problems", [])
	if not problems.is_empty():
		parts.append(problems[-1])
	return " · ".join(parts)


static func _profile_line(s: Dictionary) -> String:
	var list: String = ", ".join(s.regions) if not s.regions.is_empty() else "none chosen"
	return "The game's own region, then %s" % list if s.ownRegion else list


static func _source_detail(s: Dictionary) -> String:
	if not s.enabled:
		return "Off"
	if not s.ready:
		return "On · needs setting up: A"
	return "On · set up" if not s.needs.is_empty() else "On · nothing to set up"


# --- Accounts -------------------------------------------------------------------------------

func _accounts_rows() -> Array:
	var settings := _settings()
	var out := []
	for i in settings.get("sources", []).size():
		var s: Dictionary = settings.sources[i]
		out.append({ "heading": "Asked in this order" if i == 0 else "", "label": s.name, "detail": _source_detail(s),
			"run": func() -> void: _menu.push(s.name, _source_rows(s.id)) })
	return out


## The order with `id` on or off, or moved by `step`; null when it cannot move.
static func _sources_with(settings: Dictionary, id: String, flip: bool, step: int) -> Variant:
	var list := []
	for s: Dictionary in settings.sources:
		list.append({ "id": s.id, "enabled": (not s.enabled) if flip and s.id == id else s.enabled })
	if step != 0:
		var at := -1
		for i in list.size():
			if list[i].id == id:
				at = i
		var to := at + step
		if at < 0 or to < 0 or to >= list.size():
			return null
		var moved = list[at]
		list[at] = list[to]
		list[to] = moved
	return list


func _source_rows(id: String) -> Array:
	var settings := _settings()
	var at := -1
	for i in settings.get("sources", []).size():
		if settings.sources[i].id == id:
			at = i
	if at < 0:
		return [{ "label": "No such source" }]
	var s: Dictionary = settings.sources[at]
	var again := func() -> Array: return _source_rows(id)
	var out := [
		{ "label": s.about },
		{ "label": "Use it: %s" % ("On" if s.enabled else "Off"),
			"run": func() -> void: _save({ "sources": _sources_with(settings, id, true, 0) }, again) },
		{ "label": "Asked %d of %d" % [at + 1, settings.sources.size()], "detail": "A to ask it sooner",
			"run": func() -> void:
				var list = _sources_with(settings, id, false, -1)
				if list != null:
					_save({ "sources": list }, again) },
		{ "label": "Ask it later", "detail": "Down the order",
			"run": func() -> void:
				var list = _sources_with(settings, id, false, 1)
				if list != null:
					_save({ "sources": list }, again) },
	]
	for i in s.needs.size():
		var n: Dictionary = s.needs[i]
		var detail: String
		if n.set:
			detail = "Entered" if n.secret else String(n.get("value", ""))
		else:
			detail = "Needed: A to enter" if n.required else "Optional: A to enter"
		out.append({ "heading": "Account" if i == 0 else "", "label": n.label, "detail": detail,
			"run": func() -> void:
				var typed = await _keyboard.ask(n.label, "" if n.secret else String(n.get("value", "") if n.get("value") is String else ""), n.secret)
				if not typed is String:
					return
				var got = Core.scraper("credential", { "source": id, "key": n.key, "value": typed })
				if got is Dictionary and got.has("error"):
					_menu.notify("Could not: %s" % got.error)
				else:
					_menu.notify("%s saved" % n.label if typed.strip_edges() != "" else "%s cleared" % n.label)
				_menu.refresh(_source_rows(id)) })
		if n.set:
			out.append({ "label": "Clear %s" % n.label.to_lower(), "danger": true,
				"run": func() -> void:
					Core.scraper("credential", { "source": id, "key": n.key })
					_menu.refresh(_source_rows(id)) })
	return out


# --- Profile --------------------------------------------------------------------------------

func _profile_rows() -> Array:
	var settings := _settings()
	if settings.has("error"):
		return [{ "label": settings.error }]
	var regions: Array = settings.regions
	var again := _profile_rows
	var out := [
		{ "label": "The game's own region first: %s" % ("On" if settings.ownRegion else "Off"),
			"detail": "A Europe copy gets its European name and box" if settings.ownRegion else "Always the regions below, whatever the game is",
			"run": func() -> void: _save({ "ownRegion": not settings.ownRegion }, again) },
		{ "label": "Download manuals: %s" % ("On" if settings.manuals else "Off"),
			"detail": "A game gets its manual. They are large" if settings.manuals else "No manuals, to save space and time",
			"run": func() -> void: _save({ "manuals": not settings.manuals }, again) },
	]
	var at := 0
	for i in NAME_STYLES.size():
		if NAME_STYLES[i][0] == settings.nameStyle:
			at = i
	out.append({ "heading": "Game names", "label": "Names: %s" % NAME_STYLES[at][1], "detail": NAME_STYLES[at][2],
		"run": func() -> void: _save({ "nameStyle": NAME_STYLES[(at + 1) % NAME_STYLES.size()][0] }, again) })
	if settings.nameStyle == "subjectFirst":
		var count: int = settings.namePrefixes.size()
		out.append({ "label": "Phrases moved to the end",
			"detail": ", ".join(settings.namePrefixes.slice(0, 2)) + (" and %d more" % (count - 2) if count > 2 else "") if count > 0 else "None: only The, A and An",
			"run": func() -> void: _menu.push("Phrases moved", _prefix_rows()) })
	for i in regions.size():
		var r: String = regions[i]
		out.append({ "heading": "Preferred regions, best first" if i == 0 else "", "label": r,
			"detail": "%d of %d · A to move it or take it off" % [i + 1, regions.size()],
			"run": func() -> void: _menu.push(r, _region_rows(r)) })
	var left: Array = settings.allRegions.filter(func(r: String) -> bool: return not r in regions)
	if not left.is_empty():
		out.append({ "heading": "Preferred regions, best first" if regions.is_empty() else "", "label": "Add a region…",
			"detail": "A country, or a region such as Europe",
			"run": func() -> void: _menu.push("Add a region", left.map(func(r: String) -> Dictionary:
				return { "label": r, "run": func() -> void:
					_menu.back()
					_save({ "regions": regions + [r] }, again) })) })
	return out


func _region_rows(r: String) -> Array:
	var regions: Array = _settings().get("regions", [])
	var at := regions.find(r)
	var moved := func(step: int) -> void:
		var to := at + step
		if at < 0 or to < 0 or to >= regions.size():
			return
		var next := regions.duplicate()
		next[at] = regions[to]
		next[to] = r
		_menu.back()
		_save({ "regions": next }, _profile_rows)
	return [
		{ "label": "Move it up", "detail": "Preferred sooner", "run": moved.bind(-1) },
		{ "label": "Move it down", "run": moved.bind(1) },
		{ "label": "Take it off", "danger": true, "run": func() -> void:
			_menu.back()
			_save({ "regions": regions.filter(func(x: String) -> bool: return x != r) }, _profile_rows) },
	]


func _prefix_rows() -> Array:
	var prefixes: Array = _settings().get("namePrefixes", [])
	var out := []
	for i in prefixes.size():
		var p: String = prefixes[i]
		out.append({ "heading": "Moved when a name starts with it" if i == 0 else "", "label": p, "detail": "A to take it off",
			"run": func() -> void: _save({ "namePrefixes": prefixes.filter(func(x: String) -> bool: return x != p) }, _prefix_rows) })
	out.append({ "heading": "Moved when a name starts with it" if prefixes.is_empty() else "", "label": "Add a phrase…",
		"detail": "Such as Sid Meier's. The, A and An are always moved",
		"run": func() -> void:
			var typed = await _keyboard.ask("A phrase to move")
			if not typed is String or typed.strip_edges() == "":
				return
			for p: String in prefixes:
				if p.to_lower() == typed.strip_edges().to_lower():
					return
			_save({ "namePrefixes": prefixes + [typed.strip_edges()] }, _prefix_rows) })
	return out


# --- Scrape ---------------------------------------------------------------------------------

func _scrape_rows() -> Array:
	var settings := _settings()
	if settings.has("error"):
		return [{ "label": settings.error }]
	var systems: Array = Core.systems().filter(func(s: Dictionary) -> bool: return s.get("games", 0) > 0)
	var names: Array = systems.filter(func(s: Dictionary) -> bool: return _chosen.has(s.name))
	var games := 0
	for s: Dictionary in names:
		games += int(s.games)
	var at := 0
	for i in EXISTING.size():
		if EXISTING[i][0] == settings.skipScraped and EXISTING[i][1] == settings.replace:
			at = i
	var usable: bool = settings.sources.any(func(s: Dictionary) -> bool: return s.enabled and s.ready)
	var labels := {}
	for k: Dictionary in settings.mediaKinds:
		labels[k.kind] = k.label
	var fetched: Array = settings.media.map(func(k: String) -> String: return labels.get(k, k))
	var detail: String
	if names.is_empty():
		detail = "None chosen yet"
	elif names.size() == systems.size():
		detail = "Every system · %d games" % games
	else:
		detail = "%d of %d · %d games" % [names.size(), systems.size(), games]
	var ready: String
	if not usable:
		ready = "Turn on a service that is set up first, under Accounts"
	elif names.is_empty():
		ready = "Choose a system first"
	else:
		ready = "In the background: it carries on if you leave"
	return [
		{ "label": "Systems", "detail": detail, "run": func() -> void: _menu.push("Systems", _systems_rows(systems)) },
		{ "label": "Games already scraped: %s" % EXISTING[at][2], "detail": "A to change",
			"run": func() -> void:
				var next: Array = EXISTING[(at + 1) % EXISTING.size()]
				_save({ "skipScraped": next[0], "replace": next[1] }, _scrape_rows) },
		{ "label": "What is fetched", "detail": "Details and %s" % ", ".join(fetched) },
		{ "heading": "Ready", "label": "Start scraping", "detail": ready,
			"run": func() -> void:
				if not usable or names.is_empty():
					_menu.notify(ready)
					return
				_menu.back()
				_start.call({ "kind": "systems", "names": names.map(func(s: Dictionary) -> String: return s.name) }) },
	]


func _systems_rows(systems: Array) -> Array:
	var on := systems.filter(func(s: Dictionary) -> bool: return _chosen.has(s.name)).size()
	var redraw := func() -> void:
		_menu.refresh(_systems_rows(systems))
	var out := [
		{ "label": "Select all", "detail": "%d of %d on" % [on, systems.size()], "run": func() -> void:
			for s: Dictionary in systems:
				_chosen[s.name] = true
			redraw.call() },
		{ "label": "Unselect all", "run": func() -> void:
			_chosen.clear()
			redraw.call() },
	]
	for i in systems.size():
		var s: Dictionary = systems[i]
		out.append({ "heading": "Systems" if i == 0 else "", "label": s.get("fullname", s.name),
			"detail": "%s · %d games" % ["On" if _chosen.has(s.name) else "Off", s.games],
			"run": func() -> void:
				if _chosen.has(s.name):
					_chosen.erase(s.name)
				else:
					_chosen[s.name] = true
				redraw.call() })
	return out
