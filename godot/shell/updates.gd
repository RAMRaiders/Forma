# Start → Batocera updates (the admin's), as EmulationStation's Updates menu and the current
# Forma have it: the version the box runs, the newest for its channel, and, only after a second
# page asks, the update itself, its progress shown as it downloads and unpacks. Restarting is
# left to the user, with a row for it.
class_name UpdatesPage
extends RefCounted

var _menu: Menu
## The version just installed, once one is: the page then offers the restart.
var _installed := ""
var _power: Callable


func _init(menu: Menu, power: Callable) -> void:
	_menu = menu
	_power = power


func rows() -> Array:
	if _installed != "":
		return [
			{ "label": "Installed", "detail": "Batocera %s, from the next start" % _installed },
			{ "label": "Restart now", "detail": "Press A twice", "run": _power.bind("restart") },
		]
	var check = await Core.task(Core.updates("check"))
	if not check is Dictionary or check.has("error"):
		return [
			{ "label": "Could not check", "detail": check.error if check is Dictionary else "No answer" },
			{ "label": "Check again", "run": _refresh },
		]
	var out := [
		{ "label": "This box", "detail": "Batocera %s" % check.current },
		{ "label": "Newest (%s)" % check.channel, "detail": "Batocera %s" % check.latest if check.available else "Up to date" },
	]
	if check.available:
		out.append({ "label": "Update to Batocera %s…" % check.latest,
			"run": func() -> void: _menu.push("Update to Batocera %s?" % check.latest, [
				{ "label": "Not now", "detail": "Nothing is downloaded", "run": _menu.back },
				{ "label": "Update now", "detail": "Downloads a few gigabytes; keep the box plugged in. Forma keeps working until you restart",
					"run": _install.bind(check.latest) },
			]) })
	out.append({ "label": "Check again", "run": _refresh })
	return out


func _refresh() -> void:
	_menu.notify("Checking…")
	_menu.refresh(await rows())


func _install(latest: String) -> void:
	_menu.back()
	_menu.notify("Updating to Batocera %s…" % latest)
	var done = await Core.task(Core.updates("install"), func(message: String) -> void:
		_menu.notify("Updating to Batocera %s… %s" % [latest, message]))
	if done is Dictionary and done.has("error"):
		_menu.notify("Could not: %s" % done.error)
		return
	_installed = latest
	_menu.notify("Batocera %s installed: restart to use it" % latest)
	if _menu.showing() == "Batocera updates":
		_menu.refresh(await rows())
