# Start → Audio: the music Forma plays in its menus (Batocera's `audio.bgmusic` turns it on), as
# the current Forma has it: what plays, pause, next, previous, stop; volume, shuffle, how long a
# new song is shown; the music folder's folders and playlists, and the web radios.
class_name MusicPage
extends RefCounted

const SONG_SECONDS := [0, 4, 8, 15, 30]

var _menu: Menu
var _keyboard: Keyboard
## Applies when a folder or playlist starts; it begins as the last one's.
var _shuffle = null


func _init(menu: Menu, keyboard: Keyboard) -> void:
	_menu = menu
	_keyboard = keyboard


static func now_playing(status: Dictionary) -> String:
	if status.get("state", "stopped") == "stopped":
		return "Nothing playing"
	var title = status.get("title")
	var artist = status.get("artist")
	var source = status.get("source")
	var name: String = title if title is String else (source.name if source is Dictionary else "Music")
	return "%s — %s" % [name, artist] if artist is String else name


func rows() -> Array:
	var status = await Core.task(Core.music("status", {}))
	var sources = await Core.task(Core.music("sources", {}))
	if not status is Dictionary or status.has("error"):
		return [{ "label": "The music player does not answer",
			"detail": status.error if status is Dictionary else "No answer" }]
	if _shuffle == null:
		_shuffle = status.get("shuffle", true)
	var source = status.get("source")
	var out := [{ "heading": "Now", "label": now_playing(status),
		"detail": ("Paused · " if status.state == "paused" else "") + (source.name if source is Dictionary else "") }]
	if status.state != "stopped":
		out.append({ "label": "Pause" if status.state == "playing" else "Resume", "run": _act.bind("toggle", {}) })
		if status.get("tracks") != null:
			out.append({ "label": "Next", "run": _act.bind("next", {}) })
			out.append({ "label": "Previous", "run": _act.bind("previous", {}) })
		out.append({ "label": "Stop", "detail": "Nothing plays at the next start either",
			"run": _act.bind("stop", {}) })
	out.append({ "heading": "Settings", "label": "Volume", "detail": "%d%%" % status.volume,
		"run": func() -> void: _menu.push("Volume", _volume_rows(status.volume)) })
	out.append({ "label": "Shuffle: %s" % ("on" if _shuffle else "off"),
		"detail": "When a folder or playlist starts",
		"run": func() -> void:
			_shuffle = not _shuffle
			_menu.refresh(await rows()) })
	var heard: bool = Core.setting("video.sound") != false
	out.append({ "label": "Video sound: %s" % ("on" if heard else "off"),
		"detail": "The music goes quiet while a game's video plays" if heard else "Games' videos play muted",
		"run": func() -> void:
			Core.set_setting("video.sound", not heard)
			_menu.refresh(await rows()) })
	var shown = Core.setting("music.songSeconds")
	var seconds: int = int(shown) if shown is float or shown is int else 8
	out.append({ "label": "Show each new song", "detail": "Off" if seconds == 0 else "For %d seconds" % seconds,
		"run": func() -> void:
			var at := SONG_SECONDS.find(seconds)
			Core.set_setting("music.songSeconds", SONG_SECONDS[(at + 1) % SONG_SECONDS.size()])
			_menu.refresh(await rows()) })
	var playing_id: String = source.id if source is Dictionary else ""
	var lists := []
	var radios := []
	for s: Dictionary in (sources if sources is Array else []):
		(radios if s.kind == "radio" else lists).append(s)
	for i in lists.size():
		var s: Dictionary = lists[i]
		out.append({ "heading": "Folders and playlists" if i == 0 else "", "label": s.name,
			"detail": "%d %s%s" % [s.tracks, "track" if s.tracks == 1 else "tracks", " · playing" if s.id == playing_id else ""],
			"run": _play.bind(s, true) })
	for i in radios.size():
		var s: Dictionary = radios[i]
		# The user's own (radios.m3u) can be removed; a music add-on's go with the add-on.
		var mine: bool = s.id.begins_with("radio:")
		out.append({ "heading": "Web radios" if i == 0 else "", "label": s.name,
			"detail": ("Playing · " if s.id == playing_id else "") + ("A: play or remove" if mine else "From an add-on"),
			"run": (func() -> void: _menu.push(s.name, _radio_rows(s))) if mine else _play.bind(s, false) })
	out.append({ "heading": "Web radios" if radios.is_empty() else "", "label": "Add a web radio…",
		"detail": "A stream address, like https://ice1.somafm.com/groovesalad-128-mp3",
		"run": _add_radio })
	return out


func _volume_rows(now: int) -> Array:
	var out := []
	for v in range(100, -1, -10):
		out.append({ "label": ("● " if v == now else "") + "%d%%" % v,
			"run": func() -> void:
				_menu.back()
				await _act("volume", { "volume": v }) })
	return out


func _radio_rows(s: Dictionary) -> Array:
	return [
		{ "label": "Play", "run": func() -> void:
			_menu.back()
			await _play(s, false) },
		{ "label": "Remove", "danger": true, "detail": "From the music folder's radios.m3u",
			"run": func() -> void:
				_menu.back()
				await _act("remove_radio", { "url": s.id.trim_prefix("radio:") }, "%s removed" % s.name) },
	]


func _add_radio() -> void:
	var name = await _keyboard.ask("Radio name")
	if not name is String or name.strip_edges() == "":
		return
	var url = await _keyboard.ask("Address of %s" % name.strip_edges(), "https://")
	if not url is String or url.strip_edges() in ["", "https://"]:
		return
	await _act("add_radio", { "name": name.strip_edges(), "url": url.strip_edges() }, "%s added" % name.strip_edges())


func _play(s: Dictionary, shuffled: bool) -> void:
	_menu.notify("Starting %s…" % s.name)
	await _act("play", { "source": s.id, "shuffle": shuffled and _shuffle }, "Playing %s" % s.name)


func _act(action: String, args: Dictionary, done := "") -> void:
	var got = await Core.task(Core.music(action, args))
	if got is Dictionary and got.has("error"):
		_menu.notify("Could not: %s" % got.error)
	elif done != "":
		_menu.notify(done)
	if _menu.showing() == "Audio":
		_menu.refresh(await rows())
