# Start → Play → Netplay: join a room online or on this network, and how others see and reach
# this box (batocera.conf's netplay keys, as ES keeps them). Hosting is a game's: Select on it.
class_name NetplayPage
extends RefCounted

const NP := "global.netplay"
const RELAYS := {
	"none": "Off (direct connection)", "nyc": "New York", "madrid": "Madrid",
	"montreal": "Montreal", "saopaulo": "São Paulo", "custom": "Custom server",
}

var _menu: Menu
var _keyboard: Keyboard
var _everything := false  # the lobby shows every room, not only those for games here


func _init(menu: Menu, keyboard: Keyboard) -> void:
	_menu = menu
	_keyboard = keyboard


func rows() -> Array:
	var all = Core.batocera_settings(NP)
	if not all is Array or all.is_empty():
		return [{ "label": "Only on Batocera", "detail": "Netplay goes through Batocera's RetroArch" }]
	var settings := {}
	for s: Dictionary in all:
		settings[s.key] = s
	var out := []
	var on: bool = settings.get(NP, {}).get("value") == "1"
	if on:
		out.append({ "heading": "Play", "label": "Rooms online…",
			"detail": "Games others are hosting in the libretro lobby",
			"run": func() -> void: _menu.push("Rooms online", await _lobby_rows()) })
		out.append({ "label": "On this network…", "detail": "Boxes and PCs hosting here, without the internet",
			"run": func() -> void: _menu.push("On this network", await _lan_rows()) })
	out.append({ "heading": "Settings", "label": "Netplay: %s" % ("on" if on else "off"),
		"detail": "Play online with others, through RetroArch",
		"run": func() -> void: _save(NP, "0" if on else "1", "Netplay %s" % ("off" if on else "on")) })
	_text_row(out, settings.get(NP + ".nickname"), "Nickname", "Not set: how others see you")
	_text_row(out, settings.get(NP + ".port"), "Port", "55435", "address")
	var relay = settings.get(NP + ".relay")
	if relay is Dictionary:
		var now: String = relay.value if relay.value is String else "none"
		out.append({ "label": "Relay server", "detail": RELAYS.get(now, now),
			"run": func() -> void: _menu.push("Relay server", _relay_rows(relay)) })
		if now == "custom":
			_text_row(out, settings.get(NP + ".customserver"), "Custom server", "Not set")
	return out


func _text_row(out: Array, setting, label: String, empty: String, layout := "text") -> void:
	if not setting is Dictionary:
		return
	out.append({ "label": label, "detail": setting.value if setting.value is String and setting.value != "" else empty,
		"run": func() -> void:
			var typed = await _keyboard.ask(label, setting.value if setting.value is String else "", false, layout)
			if typed is String:
				_save(setting.key, typed.strip_edges(), "%s saved" % label) })


func _relay_rows(relay: Dictionary) -> Array:
	var out := []
	var choices: Array = relay.choices if not relay.choices.is_empty() else RELAYS.keys()
	for c: String in choices:
		out.append({ "label": ("● " if relay.value == c else "") + RELAYS.get(c, c),
			"run": func() -> void:
				_menu.back()
				_save(relay.key, c, "Relay server: %s" % RELAYS.get(c, c)) })
	return out


func _save(key: String, value: String, done: String) -> void:
	var error: String = Core.batocera_set(key, value)
	if error != "":
		_menu.notify("Could not save it: %s" % error)
		return
	_menu.refresh(rows())
	_menu.notify(done)


## Lets a message draw before the next call waits on the network.
func _waiting(message: String) -> void:
	_menu.notify(message)
	await _menu.get_tree().process_frame
	await _menu.get_tree().process_frame


func _lobby_rows() -> Array:
	await _waiting("Asking the lobby…")
	var toggle := { "label": "Showing: every room" if _everything else "Showing: rooms for your games",
		"detail": "A: only games on this box" if _everything \
			else "Games on this box, answering within a second. A: every room",
		"run": func() -> void:
			_everything = not _everything
			_menu.refresh(await _lobby_rows()) }
	var got = Core.netplay_lobby(not _everything)
	if not got is Dictionary or got.has("error"):
		return [toggle, { "label": "The lobby does not answer",
			"detail": "%s. A: try again" % (got.error if got is Dictionary else "No answer"),
			"run": func() -> void: _menu.refresh(await _lobby_rows()) }]
	var out := [toggle]
	if got.get("stale", false):
		out.append({ "label": "Offline: rooms from a moment ago" })
	var rooms: Array = got.get("data", [])
	for room: Dictionary in rooms:
		out.append(_room_row(room))
	if rooms.is_empty():
		out.append({ "label": "No rooms" })
	return out


func _lan_rows() -> Array:
	await _waiting("Listening on this network…")
	var rooms = Core.netplay_lan()
	var out := [{ "label": "Look again", "detail": "RetroArch hosts answer on this network; not those behind a relay",
		"run": func() -> void: _menu.refresh(await _lan_rows()) }]
	for room: Dictionary in (rooms if rooms is Array else []):
		out.append(_room_row(room))
	if out.size() == 1:
		out.append({ "label": "Nobody is hosting here" })
	return out


## What stops a room being joined from here, if anything.
func _blocker(room: Dictionary) -> String:
	if room.get("localGameId") == null:
		return "Not on this box"
	if room.get("core") == null:
		return "%s is not installed" % room.get("coreName", "Its core")
	if room.get("join") == null:
		return "No way in"
	return ""


func _room_row(room: Dictionary) -> Dictionary:
	var why := _blocker(room)
	var facts: Array[String] = [room.get("username", "") if room.get("username", "") != "" else "Someone",
		room.get("coreName", "")]
	if room.get("pingMs") != null:
		facts.append("%d ms" % room.pingMs)
	if room.get("hasPassword", false):
		facts.append("Password")
	if why != "":
		facts.append(why)
	var row := { "label": room.get("gameName", "?"), "detail": " · ".join(facts) }
	if why == "":
		row["run"] = func() -> void: _menu.push(room.gameName, [
			{ "label": "Play", "detail": "Join %s's game" % facts[0], "run": _join.bind(room, false) },
			{ "label": "Watch", "detail": "Join as a spectator", "run": _join.bind(room, true) },
		])
	return row


func _join(room: Dictionary, spectate: bool) -> void:
	var netplay := { "mode": "client", "host": room.join.host, "port": room.join.port }
	if room.join.get("session") is String:
		netplay["session"] = room.join.session
	if spectate:
		netplay["spectate"] = true
	if room.get("hasPassword", false) or (spectate and room.get("hasSpectatePassword", false)):
		var typed = await _keyboard.ask("Password for %s's room" % room.get("username", "the"), "", true)
		if not typed is String:
			return
		netplay["password"] = typed
	_menu.close()
	if not Core.launch_with(room.localGameId, { "emulator": "libretro", "core": room.core, "netplay": netplay }):
		_menu.notify("Could not join that room")


## Select on a game → Host netplay: others join it from the lobby or this network.
static func host_rows(menu: Menu, keyboard: Keyboard, game: Dictionary) -> Array:
	var host := func(password: String) -> void:
		var netplay := { "mode": "host" }
		if password != "":
			netplay["password"] = password
		menu.close()
		if not Core.launch_with(game.id, { "netplay": netplay }):
			menu.notify("Could not start hosting")
	return [
		{ "label": "Start hosting", "detail": "Others join from the lobby or this network",
			"run": host.bind("") },
		{ "label": "With a password", "detail": "Players must give it to join",
			"run": func() -> void:
				var typed = await keyboard.ask("Password for players")
				if typed is String and typed.strip_edges() != "":
					host.call(typed.strip_edges()) },
	]
