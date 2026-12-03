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
	if signed_in:
		out.insert(1, { "label": "Your profile", "detail": "Points, rank and what you played lately",
			"run": func() -> void:
				_menu.notify("Asking RetroAchievements…")
				_menu.push("Your profile", await profile_rows()) })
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


## The user's profile: points, rank, and the games played lately.
func profile_rows() -> Array:
	var user = await Core.task(Core.ra("user", {}))
	if not user is Dictionary or user.has("error"):
		return [{ "label": "RetroAchievements does not answer", "detail": user.error if user is Dictionary else "No answer" }]
	var out := [{ "label": user.username, "detail": "%d points%s%s" % [user.points,
		" · rank %d" % user.rank if user.get("rank") is float or user.get("rank") is int else "",
		" · since %s" % String(user.memberSince).left(10) if user.get("memberSince") is String else ""] }]
	if user.get("richPresence") is String:
		out.append({ "label": "Last seen", "detail": user.richPresence })
	for i in user.recentlyPlayed.size():
		var g: Dictionary = user.recentlyPlayed[i]
		out.append({ "heading": "Played lately" if i == 0 else "", "label": g.title,
			"detail": " · ".join([g.console, String(g.lastPlayed).left(10) if g.get("lastPlayed") is String else ""].filter(func(b: String) -> bool: return b != "")) })
	return out


## One game's achievements and how far the user is: earned ones first, each with its points.
func game_rows(game_id: int) -> Array:
	var got = await Core.task(Core.ra("game", { "id": game_id }))
	if not got is Dictionary or got.has("error"):
		return [{ "label": "RetroAchievements does not answer", "detail": got.error if got is Dictionary else "No answer" }]
	var out := [{ "label": "%d of %d earned · %d%%" % [got.earned, got.achievementCount, roundi(got.completion * 100)],
		"detail": "%d in hardcore · %s" % [got.earnedHardcore, got.console] }]
	var earned: Array = got.achievements.filter(func(a: Dictionary) -> bool: return a.get("earnedAt") is String or a.get("earnedHardcoreAt") is String)
	var left: Array = got.achievements.filter(func(a: Dictionary) -> bool: return not a in earned)
	for group: Array in [["Earned", earned], ["Still to earn", left]]:
		for i in group[1].size():
			var a: Dictionary = group[1][i]
			var when = a.get("earnedHardcoreAt") if a.get("earnedHardcoreAt") is String else a.get("earnedAt")
			out.append({ "heading": group[0] if i == 0 else "", "label": "%s · %d" % [a.title, a.points],
				"detail": a.description + (" · %s" % String(when).left(10) if when is String else "") })
	return out
