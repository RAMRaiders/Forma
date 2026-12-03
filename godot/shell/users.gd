# Who plays here (#301), as the current Forma has it: Who's playing? (at start when there is
# more than the admin, and Start → Switch user); the admin's Manage users (rename, add, remove,
# their PIN); and for the others, Add games: what they took off their own list, to put back.
class_name UsersPage
extends RefCounted

var _menu: Menu
var _keyboard: Keyboard


func _init(menu: Menu, keyboard: Keyboard) -> void:
	_menu = menu
	_keyboard = keyboard


static func current() -> Dictionary:
	var all = Core.users()
	return all.current if all is Dictionary else { "id": 1, "name": "Admin", "admin": true, "pin": false }


static func others() -> bool:
	var all = Core.users()
	return all is Dictionary and all.users.size() > 1


## Every user; A enters as them, asking the PIN of one who has it. `entered` follows, with them.
func who_rows(entered: Callable) -> Array:
	var all = Core.users()
	if not all is Dictionary:
		return []
	var out := []
	for u: Dictionary in all.users:
		var marks := []
		if u.admin:
			marks.append("Admin")
		if u.pin:
			marks.append("PIN")
		if u.id == all.current.id:
			marks.append("In now")
		out.append({ "heading": "Who's playing?" if out.is_empty() else "", "label": u.name,
			"detail": " · ".join(marks),
			"run": func() -> void:
				var pin := ""
				if u.pin:
					var typed = await _keyboard.ask("%s's PIN" % u.name, "", true, "address")
					if not typed is String:
						return
					pin = typed.strip_edges()
				var error: String = Core.user_enter(u.id, pin)
				if error != "":
					_menu.notify(error)
					return
				entered.call(u) })
	return out


## The admin's page: themselves (rename), their PIN, each other user, and adding one.
func manage_rows() -> Array:
	var all = Core.users()
	if not all is Dictionary:
		return []
	var admin: Dictionary = all.users[0]
	var out := [
		{ "heading": "Admin", "label": admin.name, "detail": "The library and Forma are theirs. A to rename",
			"run": _rename.bind(admin) },
		{ "label": "PIN", "detail": "Set: A to change it or take it off" if admin.pin \
				else "No PIN: anyone can enter as the admin. A to set one",
			"run": func() -> void: _menu.push("PIN", _pin_rows(admin.pin)) },
	]
	var listed := 0
	for u: Dictionary in all.users:
		if u.admin:
			continue
		out.append({ "heading": "Users" if listed == 0 else "", "label": u.name,
			"detail": "Their own list, favourites, saves and accounts",
			"run": func() -> void: _menu.push(u.name, _user_rows(u)) })
		listed += 1
	out.append({ "heading": "Users" if listed == 0 else "", "label": "Add a user…",
		"detail": "Their list starts as every game; they take off what they do not want",
		"run": func() -> void:
			var typed = await _keyboard.ask("Their name")
			if typed is String and typed.strip_edges() != "":
				_done(Core.manage_user("add", -1, typed.strip_edges()), "%s added" % typed.strip_edges()) })
	return out


func _user_rows(u: Dictionary) -> Array:
	return [
		{ "label": "Rename", "detail": u.name, "run": _rename.bind(u) },
		# Keep first, so a stray A does no harm.
		{ "label": "Keep them", "detail": "Nothing is removed", "run": _menu.back },
		{ "label": "Remove %s" % u.name, "danger": true,
			"detail": "Their list, favourites, history and accounts. Their saves stay on disk",
			"run": func() -> void:
				_menu.back()
				_done(Core.manage_user("remove", u.id, ""), "%s removed" % u.name) },
	]


func _pin_rows(has_pin: bool) -> Array:
	var out := [{ "label": "Change the PIN" if has_pin else "Set a PIN", "detail": "4 to 8 digits",
		"run": func() -> void:
			var typed = await _keyboard.ask("A PIN, 4 to 8 digits", "", true, "address")
			if typed is String and typed.strip_edges() != "":
				_menu.back()
				_done(Core.manage_user("pin", -1, typed.strip_edges()),
					"PIN set: it is asked when entering as the admin") }]
	if has_pin:
		out.append({ "label": "Take the PIN off", "detail": "Anyone can then enter as the admin",
			"run": func() -> void:
				_menu.back()
				_done(Core.manage_user("pin", -1, ""), "PIN taken off") })
	return out


func _rename(u: Dictionary) -> void:
	var typed = await _keyboard.ask("Their name", u.name)
	if not typed is String or typed.strip_edges() == "" or typed.strip_edges() == u.name:
		return
	if _menu.showing() == u.name:
		_menu.back()
	_done(Core.manage_user("rename", u.id, typed.strip_edges()), "Renamed %s" % typed.strip_edges())


func _done(error: String, done: String) -> void:
	_menu.notify(done if error == "" else "Could not: %s" % error)
	if _menu.showing() == "Users":
		_menu.refresh(manage_rows())


## Add games: each system with games the user took off their list; in one, A puts a game back.
func my_games_rows(systems: Dictionary) -> Array:
	var out := []
	for name: String in systems:
		var off = Core.unlisted(name)
		if not off is Array or off.is_empty():
			continue
		var title: String = systems[name].get("fullname", name)
		out.append({ "label": title, "detail": "%d %s off your list" % [off.size(), "game" if off.size() == 1 else "games"],
			"run": func() -> void: _menu.push("Add games: %s" % title, _put_back_rows(name)) })
	if out.is_empty():
		out.append({ "label": "Every game is on your list", "detail": "Take one off with Select on it" })
	return out


func _put_back_rows(system: String) -> Array:
	var off = Core.unlisted(system)
	if not off is Array or off.is_empty():
		return [{ "label": "Every game is back on your list" }]
	var out := []
	for g: Dictionary in off:
		out.append({ "label": g.name, "detail": "A to put it back on your list",
			"run": func() -> void:
				if Core.set_listed(g.id, true):
					_menu.notify("%s is on your list" % g.name)
					_menu.refresh(_put_back_rows(system)) })
	return out
