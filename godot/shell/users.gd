# Who plays here (#301), as the current Forma has it: Who's playing? (at start when there is
# more than the admin, and Start → Switch user), a whole screen of their pictures and names;
# each user's picture (Avatars), chosen on a whole screen too; the admin's Manage users
# (rename, add, remove, their PIN); and for the others, Add games: what they took off their own
# list, to put back.
class_name UsersPage
extends RefCounted

## Called after any change to the users (a picture, a name, one added or removed), so who is
## playing is shown again (main sets it once).
static var changed := Callable()

var _menu: Menu
var _keyboard: Keyboard
var _screen: PickScreen


func _init(menu: Menu, keyboard: Keyboard, screen: PickScreen) -> void:
	_menu = menu
	_keyboard = keyboard
	_screen = screen


static func current() -> Dictionary:
	var all = Core.users()
	return all.current if all is Dictionary else { "id": 1, "name": "Admin", "admin": true, "pin": false }


static func others() -> bool:
	var all = Core.users()
	return all is Dictionary and all.users.size() > 1


## Who's playing?, the whole screen: every user's picture and name; A enters as them, asking
## the PIN of one who has it, then `entered` follows, with them. B (when `back` is given) leaves
## the one in.
func who(entered: Callable, back := Callable()) -> void:
	var all = Core.users()
	if not all is Dictionary:
		return
	var users: Array = all.users
	var items := users.map(func(u: Dictionary) -> Dictionary:
		var marks := []
		if u.admin:
			marks.append("Admin")
		if u.pin:
			marks.append("PIN")
		return { "texture": Avatars.texture(Avatars.of(u), 220), "label": u.name, "detail": " · ".join(marks) })
	var at := users.find_custom(func(u: Dictionary) -> bool: return u.id == all.current.id)
	_screen.open("Who's playing?", items, mini(users.size(), 5), 220, at, func(i: int) -> void:
		var u: Dictionary = users[i]
		var pin := ""
		if u.pin:
			var typed = await _keyboard.ask("%s's PIN" % u.name, "", true, "address")
			if not typed is String:
				return
			pin = typed.strip_edges()
		var error: String = Core.user_enter(u.id, pin)
		if error != "":
			_screen.say(error)
			return
		_screen.close()
		entered.call(u), back)


## A user's picture, chosen on the whole screen among Forma's own; `done` follows a change.
## B keeps the one they have.
func pick_picture(u: Dictionary, done := Callable()) -> void:
	var names := Avatars.names()
	var items := names.map(func(n: String) -> Dictionary: return { "texture": Avatars.texture(n, 130) })
	_screen.open("A picture for %s" % u.name, items, 7, 130, names.find(Avatars.of(u)), func(i: int) -> void:
		var error: String = Core.user_avatar(u.id, names[i])
		_screen.close()
		_menu.notify("Could not: %s" % error if error != "" else "%s's picture changed" % u.name)
		if error == "":
			_changed()
		if error == "" and done.is_valid():
			done.call()
		if _menu.showing() == "Users":
			_menu.refresh(manage_rows()), _screen.close)


## The user's own picture row (Start → Users), for each user.
func picture_row(u: Dictionary, done := Callable()) -> Dictionary:
	return { "label": "Picture", "detail": "%s: A to choose another" % Avatars.of(u).capitalize(),
		"run": pick_picture.bind(u, done) }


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
		picture_row(admin),
	]
	var listed := 0
	for u: Dictionary in all.users:
		if u.admin:
			continue
		out.append({ "heading": "Users" if listed == 0 else "", "label": u.name,
			"detail": "A child: games for children only" if u.get("child", false) \
				else "Their own list, favourites, saves and accounts",
			"run": func() -> void: _menu.push(u.name, _user_rows(u)) })
		listed += 1
	out.append({ "heading": "Users" if listed == 0 else "", "label": "Add a user…",
		"detail": "Their list starts as every game; they take off what they do not want",
		"run": func() -> void:
			var typed = await _keyboard.ask("Their name")
			if not typed is String or typed.strip_edges() == "":
				return
			var name: String = typed.strip_edges()
			var error: String = Core.manage_user("add", -1, name)
			_done(error, "%s added" % name)
			if error != "":
				return
			# A picture of their own straight away: one nobody has, then theirs to change.
			var users: Array = Core.users().users
			for u: Dictionary in users:
				if u.name.to_lower() == name.to_lower():
					Core.user_avatar(u.id, Avatars.free_one(users.filter(func(x: Dictionary) -> bool: return x.id != u.id)))
					pick_picture(Core.users().users.filter(func(x: Dictionary) -> bool: return x.id == u.id)[0]) })
	return out


func _user_rows(u: Dictionary) -> Array:
	return [
		{ "label": "Rename", "detail": u.name, "run": _rename.bind(u) },
		picture_row(u, func() -> void:
			if _menu.showing() == u.name:
				_menu.back()),
		{ "label": "A child",
			"detail": "On: only games for children (rated for ages up to 10). A to turn off" \
				if u.get("child", false) else "Off: every game. A for games for children only",
			"run": func() -> void:
				var child: bool = not u.get("child", false)
				var error: String = Core.manage_user("child" if child else "adult", u.id, "")
				_menu.back()
				_done(error, "%s sees only games for children" % u.name if child \
					else "%s sees every game" % u.name) },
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
	if error == "":
		_changed()
	if _menu.showing() == "Users":
		_menu.refresh(manage_rows())


static func _changed() -> void:
	if changed.is_valid():
		changed.call()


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
