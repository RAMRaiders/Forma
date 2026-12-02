# Start → Play → Achievements: the RetroAchievements account and how achievements work, kept in
# batocera.conf as ES keeps them, and Forma's own web API key.
class_name AchievementsPage
extends RefCounted

const RA := "global.retroachievements"
const SWITCHES := [
	["hardcore", "Hardcore mode", "No save states, rewind or cheats; counts double"],
	["encore", "Encore mode", "Unlock achievements you already have again"],
	["leaderboards", "Leaderboards", "Submit scores and times"],
	["richpresence", "Rich presence", "Show what you are doing on your profile"],
	["unofficial", "Unofficial achievements", "Include ones still being tested"],
	["challenge_indicators", "Challenge indicators", "Show an icon while a challenge is active"],
	["screenshot", "Screenshot on unlock", ""],
	["verbose", "Verbose messages", "More notifications from RetroArch"],
]
const API_KEY := "ra.apiKey"

var _menu: Menu
var _keyboard: Keyboard


func _init(menu: Menu, keyboard: Keyboard) -> void:
	_menu = menu
	_keyboard = keyboard


func rows() -> Array:
	var all = Core.batocera_settings(RA)
	if not all is Array or all.is_empty():
		return [{ "label": "Only on Batocera", "detail": "Achievements are set in batocera.conf" }]
	var settings := {}
	for s: Dictionary in all:
		settings[s.key] = s
	var user = settings.get(RA + ".username", {}).get("value")
	var signed_in: bool = user is String and user != "" and settings.get(RA + ".token", {}).get("set", false)
	var out := []
	if signed_in:
		out.append({ "label": "Signed in as %s" % user, "detail": "A: sign out", "run": _sign_out })
	else:
		out.append({ "label": "Sign in…", "detail": "Your retroachievements.org account",
			"run": _sign_in.bind(user if user is String else "") })
	out.append(_switch(settings.get(RA), "Achievements", "Earn them while you play"))
	for s: Array in SWITCHES:
		if settings.has("%s.%s" % [RA, s[0]]):
			out.append(_switch(settings["%s.%s" % [RA, s[0]]], s[1], s[2]))
	var sound = settings.get(RA + ".sound")
	if sound is Dictionary and not sound.choices.is_empty():
		out.append({ "label": "Unlock sound", "detail": sound.value if sound.value is String else "none",
			"run": func() -> void: _menu.push("Unlock sound", _sound_rows(sound)) })
	var key = Core.setting(API_KEY)
	out.append({ "heading": "Forma", "label": "Web API key",
		"detail": "Set (for your profile and unlock dates)" if key is String and key != "" \
			else "Optional. retroachievements.org → Settings → Keys; adds your profile and unlock dates",
		"run": _ask_api_key })
	return out


func _switch(setting, label: String, detail: String) -> Dictionary:
	if not setting is Dictionary:
		return { "label": label, "detail": "Not available" }
	var on: bool = setting.value == "1"
	return { "label": "%s: %s" % [label, "on" if on else "off"], "detail": detail,
		"run": func() -> void: _save(setting.key, "0" if on else "1", "%s %s" % [label, "off" if on else "on"]) }


func _sound_rows(sound: Dictionary) -> Array:
	var out := []
	for c: String in sound.choices:
		out.append({ "label": ("● " if sound.value == c else "") + c,
			"run": func() -> void:
				_menu.back()
				_save(sound.key, c, "Unlock sound: %s" % c) })
	return out


func _save(key: String, value: String, done: String) -> void:
	var error: String = Core.batocera_set(key, value)
	if error != "":
		_menu.notify("Could not save it: %s" % error)
		return
	_menu.refresh(rows())
	_menu.notify(done)


func _sign_in(user: String) -> void:
	var name = await _keyboard.ask("RetroAchievements username", user)
	if not name is String or name.strip_edges() == "":
		return
	var password = await _keyboard.ask("Password for %s" % name.strip_edges(), "", true)
	if not password is String or password == "":
		return
	_menu.notify("Signing in…")
	# Lets the message draw before the sign-in waits on the network.
	await _menu.get_tree().process_frame
	await _menu.get_tree().process_frame
	var answer: Dictionary = Core.ra_login(name.strip_edges(), password)
	if answer.has("error"):
		_menu.notify("Could not sign in: %s" % answer.error)
		return
	_menu.refresh(rows())
	_menu.notify("Signed in as %s" % answer.name)


func _sign_out() -> void:
	var error: String = Core.ra_logout()
	if error != "":
		_menu.notify("Could not sign out: %s" % error)
		return
	_menu.refresh(rows())
	_menu.notify("Signed out of RetroAchievements")


func _ask_api_key() -> void:
	var key = await _keyboard.ask("RetroAchievements web API key", "", true)
	if not key is String:
		return
	key = key.strip_edges()
	Core.set_setting(API_KEY, key if key != "" else null)
	_menu.refresh(rows())
	_menu.notify("Web API key saved" if key != "" else "Web API key removed")
