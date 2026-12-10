# Forma's screensaver, over any theme, as the current Forma has it: after the minutes chosen with
# no button pressed (and no game running), the screen dims or goes black, or shows the library's
# pictures or videos. The first press only wakes it; with controls on, left and right change
# game and A plays it. Its settings are Forma's `screensaver` setting, one object, set from
# Start → Screensaver (`rows`).
class_name Screensaver
extends Control

const SETTING := "screensaver"
const DEFAULTS := {
	"after": 5, "type": "dim", "swap": 10, "info": "always", "stretch": false,
	"picture": "image", "sound": false, "games": "all", "controls": true, "clock": false,
}
const AFTER_MINUTES := [0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60]
const SWAP_SECONDS := [5, 8, 10, 15, 20, 30, 45, 60, 90, 120]
const TYPES := [
	["dim", "Dim", "The screen darkens; the theme stays under it"],
	["black", "Black", "A black screen"],
	["slideshow", "Slideshow", "Pictures of your games, one after another"],
	["video", "Videos", "Your games' videos, one after another"],
]
const PICTURES := [["image", "Screenshot"], ["titleshot", "Title screen"], ["fanart", "Fan art"],
	["boxart", "Box"], ["mix", "Mix"]]
const INFO := [["always", "Always"], ["start", "At the start"], ["off", "Never"]]
const GAMES := [
	["all", "All games", "From the whole library"],
	["favorites", "Favourites", "Only your favourites"],
	["system", "Selected system", "The system shown, else the whole library"],
]
## Pictures and videos that will not load before giving up.
const MAX_MISSES := 8
## How long "At the start" shows the game's name.
const INFO_SECONDS := 5.0
const FADE := 0.9
const WAKE_SWALLOW_MS := 400
## The game's logo in place of its name, the first of these it has (as Plain's rows).
const LOGO_ART: Array[String] = ["wheel", "marquee"]
## The most room the logo takes, above the system's line.
const LOGO_BOX := Vector2(560, 200)

## What it asks of Forma: `blocked() -> bool` (a game runs, the keyboard is up), `active(on)`
## (it came or went), `see_through(on)` (a video shows under the window: nothing of Forma's may
## cover it), `system() -> String` (the one shown, for "Selected system"), `launch(game)`,
## `art(game_id, kind, width, done)` (FormaTheme.request_art).
var hooks := {}
var active := false

var _settings := DEFAULTS.duplicate()
var _idle: Timer
var _swap: Timer
var _shade: ColorRect
var _pictures: Array[TextureRect] = []
var _front := 0
var _name: Label
var _logo: TextureRect
var _system: Label
var _clock: Label
var _games: Array = []
var _at := -1
var _misses := 0
## When it last went: what comes just after (the waking button held, repeating) is swallowed, so
## the theme does not act on it.
var _woke_at := -100000
## Counts each start and stop, so a late answer is dropped.
var _run := 0
var _systems := {}


func _ready() -> void:
	# Main's size, whatever the screen draws (see main's stage).
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_shade = ColorRect.new()
	_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shade)
	for i in 2:
		var picture := TextureRect.new()
		picture.set_anchors_preset(Control.PRESET_FULL_RECT)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(picture)
		_pictures.append(picture)
	_logo = TextureRect.new()
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_SCALE
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_logo.visible = false
	add_child(_logo)
	_name = _label(44, Color.WHITE)
	_name.position = Vector2(64, 930)
	_system = _label(28, Color(1, 1, 1, 0.75))
	_system.position = Vector2(64, 990)
	_clock = _label(40, Color.WHITE)
	_clock.position = Vector2(1600, 40)
	_clock.size = Vector2(256, 56)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_idle = Timer.new()
	_idle.one_shot = true
	_idle.timeout.connect(_due)
	add_child(_idle)
	_swap = Timer.new()
	_swap.one_shot = true
	_swap.timeout.connect(func() -> void: _next(1))
	add_child(_swap)
	var clock_timer := Timer.new()
	clock_timer.wait_time = 10.0
	clock_timer.timeout.connect(_tick)
	add_child(clock_timer)
	clock_timer.start()


func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.size = Vector2(1700, 60)
	add_child(label)
	return label


## The stored settings over the defaults; anything unknown or out of range is the default.
static func read() -> Dictionary:
	var stored = Core.setting(SETTING)
	var s := DEFAULTS.duplicate()
	if not stored is Dictionary:
		return s
	var one_of := func(key: String, table: Array) -> void:
		for entry: Array in table:
			if stored.get(key) == entry[0]:
				s[key] = entry[0]
	one_of.call("type", TYPES)
	one_of.call("picture", PICTURES)
	one_of.call("info", INFO)
	one_of.call("games", GAMES)
	for key in ["stretch", "sound", "controls", "clock"]:
		if stored.get(key) is bool:
			s[key] = stored[key]
	if stored.get("after") is float or stored.get("after") is int:
		s.after = clampi(int(stored.after), 0, 600)
	if stored.get("swap") is float or stored.get("swap") is int:
		s.swap = clampi(int(stored.swap), 3, 600)
	return s


## The settings were changed, or the core has just started: read them; the wait starts over.
func apply() -> void:
	_settings = read()
	if not active:
		poke()


## Someone pressed something: the wait starts again; a showing screensaver goes.
func poke() -> void:
	_idle.stop()
	if _settings.after > 0:
		_idle.start(_settings.after * 60.0)
	if active:
		stop()


func _input(event: InputEvent) -> void:
	# Pads reach Forma through the core, as actions: Godot's own reading of them is not used.
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		if active:
			get_viewport().set_input_as_handled()
		return
	var pressed := event.is_pressed() and not event.is_echo() and not event is InputEventMouseMotion
	if not active:
		if Time.get_ticks_msec() - _woke_at < WAKE_SWALLOW_MS:
			get_viewport().set_input_as_handled()
		elif pressed:
			poke()
		return
	get_viewport().set_input_as_handled()
	if not pressed:
		return
	if _settings.controls and _settings.type in ["slideshow", "video"] and not _games.is_empty():
		if event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
			_next(1 if event.is_action_pressed("ui_right") else -1)
			return
		if event.is_action_pressed("ui_accept") and _at >= 0:
			var game: Dictionary = _games[_at]
			stop()
			hooks.launch.call(game)
			return
	poke()


func _due() -> void:
	if active:
		return
	if hooks.blocked.call():
		poke()
		return
	start()


## Shows it now, whatever the wait (Start → Screensaver → Start it now).
func start() -> void:
	if active:
		return
	_idle.stop()
	_run += 1
	var run := _run
	_settings = read()
	var s := _settings
	active = true
	# Main's size now: hidden since Forma started, it may never have taken it (it stayed 0x0, so
	# nothing showed).
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Over everything, the hints at the bottom too.
	move_to_front()
	visible = true
	_games = []
	_at = -1
	_misses = 0
	_shade.color = Color(0, 0, 0, 0.7) if s.type == "dim" else Color.BLACK
	_shade.visible = s.type != "video"
	for picture in _pictures:
		picture.texture = null
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED if s.stretch \
			else TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_show_info({})
	_clock.visible = s.clock
	_tick()
	hooks.active.call(true)
	if not s.type in ["slideshow", "video"]:
		return
	var system: String = hooks.system.call() if s.games == "system" else ""
	var got = Core.random_games(PackedStringArray(["video" if s.type == "video" else s.picture]),
		200, s.games == "favorites", system)
	_games = got if got is Array else []
	if _systems.is_empty():
		for each: Dictionary in Core.systems():
			_systems[each.name] = each.get("fullname", each.name)
	if _games.is_empty():
		# Nothing to show: dimmed, saying why.
		_shade.color = Color(0, 0, 0, 0.7)
		_shade.visible = true
		_name.text = "No game has a video yet" if s.type == "video" else "No game has that picture yet"
		_system.text = "Scrape your games first"
		_name.visible = true
		_system.visible = true
		return
	if s.type == "video":
		hooks.see_through.call(true)
	if run == _run:
		_next(1)


func stop() -> void:
	if not active:
		return
	_run += 1
	active = false
	visible = false
	_woke_at = Time.get_ticks_msec()
	_swap.stop()
	for picture in _pictures:
		picture.texture = null
	_logo.texture = null
	_logo.visible = false
	if _settings.type == "video" and not _games.is_empty():
		Core.video_stop()
		hooks.see_through.call(false)
	_games = []
	hooks.active.call(false)
	poke()


func _tick() -> void:
	var now := Time.get_time_dict_from_system()
	_clock.text = "%02d:%02d" % [now.hour, now.minute]


func _next(direction: int) -> void:
	_swap.stop()
	var run := _run
	var count := _games.size()
	if count == 0:
		return
	_at = (_at + direction + count) % count
	var game: Dictionary = _games[_at]
	var shown := false
	if _settings.type == "video":
		var got = await Core.task(Core.video_play(game.id, Rect2(), not _settings.sound))
		shown = got is Dictionary and got.get("playing", false)
	else:
		shown = await _picture(game)
	if run != _run:
		return
	if not shown:
		# A file gone or unreadable: on to the next, but not for ever.
		_misses += 1
		if _misses >= mini(MAX_MISSES, count):
			stop()
			return
		_next(direction)
		return
	_misses = 0
	_show_info(game)
	_swap.start(_settings.swap)


## The game's picture over the last one, faded in once decoded. Answers whether there was one.
func _picture(game: Dictionary) -> bool:
	if Core.art(game.id, _settings.picture, int(size.x)) == "":
		return false
	var got := [null]
	var waiting := [true]
	hooks.art.call(game.id, _settings.picture, int(size.x), func(_id: int, texture: Texture2D) -> void:
		got[0] = texture
		waiting[0] = false)
	# The art comes at once when cached, after a decode otherwise, never when there is none.
	var until := Time.get_ticks_msec() + 3000
	while waiting[0] and Time.get_ticks_msec() < until and active:
		await get_tree().process_frame
	if got[0] == null:
		return false
	_front = 1 - _front
	var picture := _pictures[_front]
	# Over the last one, which it fades in on.
	move_child(picture, maxi(picture.get_index(), _pictures[1 - _front].get_index()))
	picture.texture = got[0]
	picture.modulate.a = 0.0
	picture.create_tween().tween_property(picture, "modulate:a", 1.0, FADE)
	return true


func _show_info(game: Dictionary) -> void:
	var shown: bool = not game.is_empty() and _settings.info != "off"
	_name.visible = shown
	_system.visible = shown
	_logo.visible = false
	if not shown:
		return
	_name.text = game.name
	_show_logo(game)
	var bits: Array[String] = [_systems.get(game.system, game.system)]
	var released = game.get("releaseDate")
	if released is String and released.length() >= 4:
		bits.append(released.substr(0, 4))
	_system.text = " · ".join(bits)
	if _settings.info == "start":
		var run := _run
		var at := _at
		await get_tree().create_timer(INFO_SECONDS).timeout
		if run == _run and at == _at:
			_name.visible = false
			_system.visible = false
			_logo.visible = false


## The game's logo, where it has one, over the system's line in place of its name.
func _show_logo(game: Dictionary) -> void:
	var kind := ""
	for each in LOGO_ART:
		if Core.art(game.id, each, int(LOGO_BOX.x)) != "":
			kind = each
			break
	if kind == "":
		return
	var run := _run
	var at := _at
	hooks.art.call(game.id, kind, int(LOGO_BOX.x), func(_id: int, texture: Texture2D) -> void:
		if run != _run or at != _at or texture == null or not _system.visible:
			return
		# As big as the box allows, its shape kept, its bottom left just above the system's line.
		var k := minf(LOGO_BOX.x / texture.get_width(), LOGO_BOX.y / texture.get_height())
		_logo.texture = texture
		_logo.size = texture.get_size() * k
		_logo.position = Vector2(64, _system.position.y - 16 - _logo.size.y)
		_logo.visible = true
		_name.visible = false)


# --- Start → Screensaver ----------------------------------------------------------------------

## Its settings, each switched on the spot with A; the last row shows it now.
func rows(menu: Menu) -> Array:
	var s := read()
	var save := func(key: String, value) -> void:
		s[key] = value
		Core.set_setting(SETTING, s)
		apply()
		menu.refresh(rows(menu))
	var next_of := func(table: Array, now) -> Variant:
		var values := table.map(func(e): return e[0] if e is Array else e)
		return values[(values.find(now) + 1) % values.size()]
	var entry := func(table: Array, now) -> Array:
		for e: Array in table:
			if e[0] == now:
				return e
		return table[0]
	var toggle := func(key: String, label: String, on: String, off: String) -> Dictionary:
		return { "label": "%s: %s" % [label, "On" if s[key] else "Off"], "detail": on if s[key] else off,
			"run": func() -> void: save.call(key, not s[key]) }
	var type: Array = entry.call(TYPES, s.type)
	var out := [
		{ "label": "Start after: %s" % ("Never" if s.after == 0 else "1 minute" if s.after == 1 else "%d minutes" % s.after),
			"detail": "The screensaver is off" if s.after == 0 else "With no button pressed for that long, and no game running",
			"run": func() -> void: save.call("after", next_of.call(AFTER_MINUTES, _nearest(AFTER_MINUTES, s.after))) },
		{ "label": "Type: %s" % type[1], "detail": type[2],
			"run": func() -> void: save.call("type", next_of.call(TYPES, s.type)) },
	]
	if s.type in ["slideshow", "video"]:
		var games: Array = entry.call(GAMES, s.games)
		var info: Array = entry.call(INFO, s.info)
		var swap := _nearest(SWAP_SECONDS, s.swap)
		out.append({ "heading": "Videos" if s.type == "video" else "Slideshow",
			"label": "Next game after: %s" % ("%d min" % (swap / 60) if swap >= 60 and swap % 60 == 0 else "%d s" % swap),
			"detail": "A short video loops until then" if s.type == "video" else "How long each picture shows",
			"run": func() -> void: save.call("swap", next_of.call(SWAP_SECONDS, swap)) })
		out.append({ "label": "Games: %s" % games[1], "detail": games[2],
			"run": func() -> void: save.call("games", next_of.call(GAMES, s.games)) })
		out.append({ "label": "Game info: %s" % info[1], "detail": "The game's logo (else its name) and system over it",
			"run": func() -> void: save.call("info", next_of.call(INFO, s.info)) })
		if s.type == "slideshow":
			var picture: Array = entry.call(PICTURES, s.picture)
			out.append({ "label": "Picture: %s" % picture[1], "detail": "Which of each game's pictures; games without one are left out",
				"run": func() -> void: save.call("picture", next_of.call(PICTURES, s.picture)) })
			out.append(toggle.call("stretch", "Fill the screen", "Pictures fill the screen, their edges cut off",
				"Pictures fit inside the screen, whole"))
		else:
			out.append(toggle.call("sound", "Sound", "Heard, the music lowered, as Audio → Video sound allows",
				"Videos play muted; the music goes on"))
		out.append(toggle.call("controls", "Controls", "Left and right change game, A plays it; other buttons wake",
			"Any button wakes"))
	out.append(toggle.call("clock", "Clock", "The time in a corner while it shows", "The time in a corner while it shows"))
	out.append({ "heading": "Try it", "label": "Start the screensaver now", "detail": "Any button stops it",
		"run": func() -> void:
			menu.close()
			start() })
	return out


static func _nearest(values: Array, now: int) -> int:
	var best: int = values[0]
	for v: int in values:
		if absi(v - now) < absi(best - now):
			best = v
	return best
