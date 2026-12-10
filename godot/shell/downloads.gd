# Batocera's content downloads (the admin's), as Start → Get more lists them (StorePage), as
# EmulationStation's downloader has them: free games, ports, decorations and music, through
# `batocera-store`, so what is installed here is installed for EmulationStation too. Games land in the ROM folders, where the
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
## Asked first when a page may need redrawing after a job: `again(heading) -> bool`, true when
## it redrew it (a store page mixing both sources).
var again := Callable()
## The package a first A on Remove picked, until when a second removes it.
var _confirming := ""
var _confirm_until := 0


func _init(menu: Menu) -> void:
	_menu = menu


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


## Its category here: a system's name for its games, else Decorations, Music, Ports, Other.
static func group(p: Dictionary) -> String:
	var system = p.get("system")
	if not system is String or system == "":
		return GROUPS.get(p.group, p.group)
	var named = p.get("systemName")
	return named if named is String else system.to_upper()


static func rank(label: String) -> int:
	var fixed := FIRST.find(label)
	return fixed if fixed >= 0 else (99 if label == "Other" else 3)


## A category's packages, read again each time it opens: what is installed changes.
func open(heading: String, pick: Callable) -> void:
	_menu.notify("Reading…")
	_menu.push(heading, await _category(heading, pick))


func _category(heading: String, pick: Callable) -> Array:
	var packages = await Core.task(Core.downloads("list", ""))
	if not packages is Array:
		return [{ "label": "Could not read Batocera's store",
			"detail": packages.error if packages is Dictionary else "No answer" }]
	return packages.filter(pick).map(func(p: Dictionary) -> Dictionary: return package_row(p, heading, pick))


## A package's row on the page `heading` (which lists those `pick` keeps): what it is, and
## whether it is installed, has an update, or its size.
func package_row(p: Dictionary, heading: String, pick: Callable) -> Dictionary:
	var named := title(p)
	var state: String = "Update available" if p.get("update", false) else ("Installed" if p.installed else size(p.downloadSize))
	return { "label": named[0], "detail": " · ".join([named[1], state].filter(func(s: String) -> bool: return s != "")),
		"run": _package.bind(p, heading, pick) }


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
	if again.is_valid() and await again.call(heading):
		return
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
