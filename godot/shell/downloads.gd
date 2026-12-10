# Start → Downloads (the admin's): Batocera's content downloader, as EmulationStation's has it:
# free games, ports, decorations and music, through `batocera-store`, so what is installed
# here is installed for EmulationStation too. Games land in the ROM folders, where the
# library's watcher finds them. A on a package opens what can be done with it: install or
# update (its progress shown as it goes), or remove.
class_name DownloadsPage
extends RefCounted

## Batocera's groups that are not a system's games, by what Forma calls them.
const GROUPS := { "bezel": "Decorations", "music": "Music", "ports": "Ports", "misc": "Other" }
## Their order at the top; each system's games follow by name, then Other.
const FIRST := ["Decorations", "Music", "Ports"]

const CONFIRM_MS := 3000

var _menu: Menu
## The package a first A on Remove picked, until when a second removes it.
var _confirming := ""
var _confirm_until := 0


func _init(menu: Menu) -> void:
	_menu = menu


## The first page: Update all (when there are updates), Refresh, Installed, then the categories.
func rows() -> Array:
	var packages = await Core.task(Core.downloads("list", ""))
	if not packages is Array:
		return [
			{ "label": "Could not read Batocera's store",
				"detail": packages.error if packages is Dictionary else "No answer" },
			{ "label": "Try again", "run": _reload },
		]
	var out := []
	var updates: Array = packages.filter(func(p: Dictionary) -> bool: return p.get("update", false))
	if not updates.is_empty():
		out.append({ "label": "Update all (%d)" % updates.size(),
			"detail": ", ".join(updates.map(func(p: Dictionary) -> String: return title(p)[0])),
			"run": _run.bind("update", "Updating…", "Everything is up to date") })
	out.append({ "label": "Refresh the list", "detail": "Read what is new from Batocera's store",
		"run": _run.bind("refresh", "Refreshing…", "The list is up to date") })
	var installed: Array = packages.filter(func(p: Dictionary) -> bool: return p.installed)
	if not installed.is_empty():
		out.append({ "label": "Installed (%d)" % installed.size(), "detail": "Update or remove them",
			"run": _open.bind("Installed", func(p: Dictionary) -> bool: return p.installed) })
	var labels := {}
	for p: Dictionary in packages:
		labels[_group(p)] = true
	var order: Array = labels.keys()
	order.sort_custom(func(a: String, b: String) -> bool:
		return _rank(a) < _rank(b) or (_rank(a) == _rank(b) and a.naturalnocasecmp_to(b) < 0))
	for label: String in order:
		var inside: Array = packages.filter(func(p: Dictionary) -> bool: return _group(p) == label)
		var have: int = inside.filter(func(p: Dictionary) -> bool: return p.installed).size()
		out.append({ "heading": "Categories" if label == order[0] else "", "label": label,
			"detail": "%d %s%s" % [inside.size(), "item" if inside.size() == 1 else "items",
				" · %d installed" % have if have else ""],
			"run": _open.bind(label, func(p: Dictionary) -> bool: return _group(p) == label) })
	return out


## `Amoeba Jump - Infinite Jumper with RetroAchievements`: the title, then what it is.
static func title(p: Dictionary) -> Array:
	var description: String = p.get("description", "")
	var at := description.find(" - ")
	if at > 0:
		return [description.left(at), description.substr(at + 3)]
	return [description if description != "" else p.name, ""]


static func size(bytes: int) -> String:
	if bytes >= 1024 ** 3:
		return "%.1f GB" % (bytes / float(1024 ** 3))
	if bytes >= 1024 ** 2:
		return "%d MB" % roundi(bytes / float(1024 ** 2))
	return "%d KB" % maxi(1, roundi(bytes / 1024.0))


func _group(p: Dictionary) -> String:
	var system = p.get("system")
	if not system is String or system == "":
		return GROUPS.get(p.group, p.group)
	var named = p.get("systemName")
	return named if named is String else system.to_upper()


func _rank(label: String) -> int:
	var fixed := FIRST.find(label)
	return fixed if fixed >= 0 else (99 if label == "Other" else 3)


## A category's packages, read again each time it opens: what is installed changes.
func _open(heading: String, pick: Callable) -> void:
	_menu.notify("Reading…")
	_menu.push(heading, await _category(heading, pick))


func _category(heading: String, pick: Callable) -> Array:
	var packages = await Core.task(Core.downloads("list", ""))
	if not packages is Array:
		return [{ "label": "Could not read Batocera's store",
			"detail": packages.error if packages is Dictionary else "No answer" }]
	return packages.filter(pick).map(func(p: Dictionary) -> Dictionary:
		var named := title(p)
		var state: String = "Update available" if p.get("update", false) else ("Installed" if p.installed else size(p.downloadSize))
		return { "label": named[0], "detail": " · ".join([named[1], state].filter(func(s: String) -> bool: return s != "")),
			"run": _package.bind(p, heading, pick) })


## What can be done with one package.
func _package(p: Dictionary, heading: String, pick: Callable) -> void:
	var named: String = title(p)[0]
	var update: bool = p.get("update", false)
	var out := []
	if not p.installed or update:
		out.append({ "label": "Update" if update else "Install",
			"detail": "%s to download" % size(p.downloadSize) if p.downloadSize else "",
			"run": _install.bind(p, heading, pick) })
	if p.installed:
		out.append({ "label": "Remove", "detail": "Its files are deleted. Press A twice", "danger": true,
			"run": _remove.bind(p, heading, pick) })
	out.append({ "label": "Version", "detail": p.get("version", "") })
	_menu.push(named, out)


## The category's page again, if it is still the one showing once a long job ends.
func _again(heading: String, pick: Callable) -> void:
	if _menu.showing() == heading:
		_menu.refresh(await _category(heading, pick))


func _install(p: Dictionary, heading: String, pick: Callable) -> void:
	var named: String = title(p)[0]
	_menu.back()
	_menu.notify("Downloading %s…" % named)
	var done = await Core.task(Core.downloads("install", p.name), func(message: String) -> void:
		var parts := message.split(" ")
		_menu.notify("Downloading %s… %s" % [named, parts[1]] if parts[0] == "download"
			else "Installing %s…" % named))
	if done is Dictionary and done.has("error"):
		_menu.notify("Could not: %s" % done.error)
		return
	_menu.notify("%s %s" % [named, "updated" if p.get("update", false) else "installed"])
	_again(heading, pick)


func _remove(p: Dictionary, heading: String, pick: Callable) -> void:
	var named: String = title(p)[0]
	var now := Time.get_ticks_msec()
	if _confirming != p.name or now > _confirm_until:
		_confirming = p.name
		_confirm_until = now + CONFIRM_MS
		_menu.notify("Press A again to remove %s" % named)
		return
	_confirming = ""
	_menu.back()
	_menu.notify("Removing %s…" % named)
	var done = await Core.task(Core.downloads("remove", p.name))
	if done is Dictionary and done.has("error"):
		_menu.notify("Could not: %s" % done.error)
		return
	_menu.notify("%s removed" % named)
	_again(heading, pick)


func _run(action: String, busy: String, finished: String) -> void:
	_menu.notify(busy)
	var done = await Core.task(Core.downloads(action, ""))
	if done is Dictionary and done.has("error"):
		_menu.notify("Could not: %s" % done.error)
		return
	_menu.notify(finished)
	if _menu.showing() == "Downloads":
		_menu.refresh(await rows())


func _reload() -> void:
	_menu.notify("Reading…")
	_menu.refresh(await rows())
