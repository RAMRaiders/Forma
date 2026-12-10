# Start → Get more (the admin's): one store for what can be put on this box, by kind of thing,
# whoever provides it: Forma's add-on catalogue (AddonsPage) and Batocera's content downloads
# (DownloadsPage) listed together. One Update all and one Installed list cover both; what an
# item is and what A does on it stay its source's.
class_name StorePage
extends RefCounted

const TITLE := "Get more"
## The kinds, in order: its name, what it holds, the add-on categories and the Batocera groups
## in it ("games": every system's games, each its own page).
const KINDS := [
	["Games & ports", "Free games for your systems, and ports", [], ["ports", "games"]],
	["Themes", "How Forma looks", ["theme"], []],
	["Music", "For the menus", ["music"], ["music"]],
	["Decorations", "Bezels around the games", [], ["bezel"]],
	["Scrapers & tools", "More sources for boxes and videos, and tools", ["scraper", "tool"], []],
	["Other", "Everything else", [], ["misc"]],
]
const INSTALLED := "Installed"

var _menu: Menu
var _addons: AddonsPage
var _downloads: DownloadsPage


func _init(menu: Menu, addons: AddonsPage, downloads: DownloadsPage) -> void:
	_menu = menu
	_addons = addons
	_downloads = downloads
	_downloads.again = func(_heading: String) -> bool: return await again()


## Both sources at once: [the catalogue (a Dictionary, `error` when it failed), Batocera's
## packages (an Array, else a Dictionary with `error`)].
func _read() -> Array:
	var catalogue = await Core.task(Core.addon_catalogue())
	var packages = await Core.task(Core.downloads("list", ""))
	if not catalogue is Dictionary:
		catalogue = { "error": "No answer" }
	if not packages is Array and not packages is Dictionary:
		packages = { "error": "No answer" }
	return [catalogue, packages]


static func _entries(catalogue: Dictionary) -> Array:
	return catalogue.get("addons", []) if not catalogue.has("error") else []


static func _packages(packages) -> Array:
	return packages if packages is Array else []


## A Batocera package's kind group: "games" for a system's games, else its own group.
static func _group_of(p: Dictionary) -> String:
	var system = p.get("system")
	return "games" if system is String and system != "" else String(p.group)


static func _in_kind(kind: Array, entries: Array, packages: Array) -> Array:
	return [entries.filter(func(e: Dictionary) -> bool: return e.category in kind[2]),
		packages.filter(func(p: Dictionary) -> bool: return _group_of(p) in kind[3])]


## The first page: Update all (when anything has one), Installed, the kinds, then Refresh and
## From a link.
func rows() -> Array:
	var got := await _read()
	var entries := _entries(got[0])
	var packages := _packages(got[1])
	var out := []
	var addon_updates: Array = entries.filter(func(e: Dictionary) -> bool: return e.runsHere and e.installed is String and e.update)
	var package_updates: Array = packages.filter(func(p: Dictionary) -> bool: return p.get("update", false))
	var names: Array = addon_updates.map(func(e: Dictionary) -> String: return e.name) \
		+ package_updates.map(func(p: Dictionary) -> String: return DownloadsPage.title(p)[0])
	if not names.is_empty():
		out.append({ "label": "Update all (%d)" % names.size(), "detail": ", ".join(names),
			"run": _update_all.bind(addon_updates, not package_updates.is_empty()) })
	var have: int = AddonsPage.installed().size() + packages.filter(func(p: Dictionary) -> bool: return p.installed).size()
	out.append({ "label": "%s (%d)" % [INSTALLED, have] if have else INSTALLED,
		"detail": "Turn on or off, set up, update or remove them" if have else "Nothing yet",
		"run": func() -> void: _menu.push(INSTALLED, await _installed_rows()) })
	var first := true
	for kind: Array in KINDS:
		var inside := _in_kind(kind, entries, packages)
		var count: int = inside[0].size() + inside[1].size()
		if count == 0 and kind[0] == "Other":
			continue
		var mine: int = inside[0].filter(func(e: Dictionary) -> bool: return e.installed is String).size() \
			+ inside[1].filter(func(p: Dictionary) -> bool: return p.installed).size()
		var bits: Array[String] = [kind[1]]
		if count:
			bits.append("%d %s" % [count, "item" if count == 1 else "items"])
		if mine:
			bits.append("%d installed" % mine)
		out.append({ "heading": "Get" if first else "", "label": kind[0], "detail": " · ".join(bits),
			"run": func() -> void:
				_menu.notify("Reading…")
				_menu.push(kind[0], await _kind_rows(kind)) })
		first = false
	for i in 2:
		var failed = got[i]
		if failed is Dictionary and failed.has("error"):
			out.append({ "label": "Forma's catalogue does not answer" if i == 0 else "Batocera's store could not be read",
				"detail": failed.error })
	out.append({ "heading": "More", "label": "Refresh the lists", "detail": "Read what is new from Forma's catalogue and Batocera's store",
		"run": _refresh })
	out.append({ "label": "From a link…", "detail": "An add-on package anyone made: you are asked first",
		"run": func() -> void: _menu.push("From a link", _addons.link_rows("add-on")) })
	return out


## One kind's page: the catalogue's add-ons, then Batocera's packages; games by system.
func _kind_rows(kind: Array) -> Array:
	var got := await _read()
	var inside := _in_kind(kind, _entries(got[0]), _packages(got[1]))
	var out := []
	for category: String in kind[2]:
		var mine: Array = inside[0].filter(func(e: Dictionary) -> bool: return e.category == category)
		for i in mine.size():
			var heading := AddonsPage.category_label(category) if i == 0 and kind[2].size() > 1 else ""
			out.append(_addons.entry_row(mine[i], heading, category))
	var pick := func(p: Dictionary) -> bool: return _group_of(p) in kind[3] and _group_of(p) != "games"
	for p: Dictionary in inside[1].filter(pick):
		out.append(_downloads.package_row(p, kind[0], pick))
	if "games" in kind[3]:
		# Each system's games on its own page, as Batocera's store groups them.
		var games: Array = inside[1].filter(func(p: Dictionary) -> bool: return _group_of(p) == "games")
		var systems := {}
		for p: Dictionary in games:
			systems[DownloadsPage.group(p)] = systems.get(DownloadsPage.group(p), 0) + 1
		var order: Array = systems.keys()
		order.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
		for i in order.size():
			var system: String = order[i]
			out.append({ "heading": "Games" if i == 0 else "", "label": system,
				"detail": "%d %s" % [systems[system], "game" if systems[system] == 1 else "games"],
				"run": _downloads.open.bind(system, func(p: Dictionary) -> bool:
					return _group_of(p) == "games" and DownloadsPage.group(p) == system) })
	for i in 2:
		var failed = got[i]
		if failed is Dictionary and failed.has("error") and not (kind[2] if i == 0 else kind[3]).is_empty():
			out.append({ "label": "Forma's catalogue does not answer" if i == 0 else "Batocera's store could not be read",
				"detail": failed.error })
	if out.is_empty():
		out.append({ "label": "Nothing here yet" })
	return out


## Everything installed from either: add-ons by category, then Batocera's packages.
func _installed_rows() -> Array:
	var out := []
	var addons := AddonsPage.installed()
	for c: Array in AddonsPage.CATEGORIES:
		var mine := addons.filter(func(a: Dictionary) -> bool: return a.get("category") == c[0])
		for i in mine.size():
			out.append(_addons.installed_row(mine[i], c[1] if i == 0 else ""))
	# One whose addon.json cannot be read has no category: it is listed with why.
	var broken := addons.filter(func(a: Dictionary) -> bool: return a.get("category") == null)
	for i in broken.size():
		out.append(_addons.installed_row(broken[i], "Cannot be read" if i == 0 else ""))
	var packages = await Core.task(Core.downloads("list", ""))
	var pick := func(p: Dictionary) -> bool: return p.installed
	var mine: Array = _packages(packages).filter(pick)
	for i in mine.size():
		var row := _downloads.package_row(mine[i], INSTALLED, pick)
		row.heading = "From Batocera" if i == 0 else ""
		out.append(row)
	if out.is_empty():
		out.append({ "label": "Nothing installed yet", "detail": "Get some from Get more" })
	return out


## Redraws the store page showing, if one is; answers whether it did.
func again() -> bool:
	var showing := _menu.showing()
	if showing == TITLE:
		_menu.refresh(await rows())
		return true
	if showing == INSTALLED:
		_menu.refresh(await _installed_rows())
		return true
	for kind: Array in KINDS:
		if showing == kind[0]:
			_menu.refresh(await _kind_rows(kind))
			return true
	return false


func _update_all(addon_updates: Array, packages: bool) -> void:
	for entry: Dictionary in addon_updates:
		await _addons.install(entry.name, entry.id, false, true)
	if packages:
		_menu.notify("Updating Batocera's downloads…")
		var done = await Core.task(Core.downloads("update", ""))
		if done is Dictionary and done.has("error"):
			_menu.notify("Could not: %s" % done.error)
			return
	_menu.notify("Everything is up to date")
	again()


func _refresh() -> void:
	_menu.notify("Refreshing…")
	var done = await Core.task(Core.downloads("refresh", ""))
	_menu.notify("Could not: %s" % done.error if done is Dictionary and done.has("error") else "The lists are up to date")
	again()
