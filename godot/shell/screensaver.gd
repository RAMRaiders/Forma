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
	"effect": true,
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
## A video shows at least this long (looping when shorter only if the setting asks longer), and
## goes on to the next when it ends, whichever comes first past it.
const VIDEO_MIN_SECONDS := 15.0
## The screen effect: one dark line in this many (of 1080), this dark; the corners this dark.
const SCANLINE_EVERY := 3
const SCANLINE_DARK := 0.28
const VIGNETTE_DARK := 0.45
const WAKE_SWALLOW_MS := 400
## The game's logo in place of its name, the first of these it has (as Plain's rows).
const LOGO_ART: Array[String] = ["wheel", "marquee"]
## The most room the logo takes, beside the box.
const LOGO_BOX := Vector2(620, 220)
## The most room the box takes, at the bottom left.
const BOX_ROOM := Vector2(300, 360)
## The info's bottom left corner, and the gap between the box and the logo.
const INFO_AT := Vector2(72, 1008)
const INFO_GAP := 44.0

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
## The screen effect over the pictures and videos: still, drawn once (see `_effect_layer`).
var _effect: Control
var _front := 0
var _name: Label
var _logo: TextureRect
## The game's info: a dark fade from the bottom, its box (with a shadow) and its logo (else
## its name), coming in together for each game.
var _info: Control
var _box: TextureRect
var _box_shadow: Panel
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
	_effect = _effect_layer()
	add_child(_effect)
	_info = Control.new()
	_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info.size = Vector2(1920, 1080)
	_info.visible = false
	add_child(_info)
	var fade := TextureRect.new()
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0, 0, 0, 0))
	ramp.set_color(1, Color(0, 0, 0, 0.8))
	var ramp_texture := GradientTexture2D.new()
	ramp_texture.gradient = ramp
	ramp_texture.fill_from = Vector2(0, 0)
	ramp_texture.fill_to = Vector2(0, 1)
	ramp_texture.width = 4
	ramp_texture.height = 128
	fade.texture = ramp_texture
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.position = Vector2(0, 600)
	fade.size = Vector2(1920, 480)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info.add_child(fade)
	_box_shadow = Panel.new()
	var shadow := StyleBoxFlat.new()
	shadow.bg_color = Color(0, 0, 0, 0.9)
	shadow.set_corner_radius_all(6)
	shadow.shadow_color = Color(0, 0, 0, 0.55)
	shadow.shadow_size = 28
	shadow.shadow_offset = Vector2(0, 10)
	_box_shadow.add_theme_stylebox_override("panel", shadow)
	_box_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box_shadow.visible = false
	_info.add_child(_box_shadow)
	_box = TextureRect.new()
	_box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_box.stretch_mode = TextureRect.STRETCH_SCALE
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.visible = false
	_info.add_child(_box)
	_logo = TextureRect.new()
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_SCALE
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_logo.visible = false
	_info.add_child(_logo)
	_name = _label(52, Color.WHITE)
	_name.position = Vector2(64, 930)
	_name.reparent(_info)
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


## Fine dark lines across the screen and darker corners, as an old TV's: still, so it costs
## nothing past its first frame. Over a video too (it shows under the window).
func _effect_layer() -> Control:
	var layer := Control.new()
	layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.visible = false
	var lines := Image.create(1, SCANLINE_EVERY, false, Image.FORMAT_RGBA8)
	lines.fill(Color(0, 0, 0, 0))
	lines.set_pixel(0, SCANLINE_EVERY - 1, Color(0, 0, 0, SCANLINE_DARK))
	var scan := TextureRect.new()
	scan.texture = ImageTexture.create_from_image(lines)
	scan.stretch_mode = TextureRect.STRETCH_TILE
	scan.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scan.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	scan.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	scan.set_anchors_preset(Control.PRESET_FULL_RECT)
	scan.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(scan)
	var ramp := Gradient.new()
	ramp.set_offset(0, 0.55)
	ramp.set_color(0, Color(0, 0, 0, 0))
	ramp.set_color(1, Color(0, 0, 0, VIGNETTE_DARK))
	var round := GradientTexture2D.new()
	round.gradient = ramp
	round.fill = GradientTexture2D.FILL_RADIAL
	round.fill_from = Vector2(0.5, 0.5)
	round.fill_to = Vector2(1.0, 1.0)
	round.width = 256
	round.height = 144
	var corners := TextureRect.new()
	corners.texture = round
	corners.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	corners.stretch_mode = TextureRect.STRETCH_SCALE
	corners.set_anchors_preset(Control.PRESET_FULL_RECT)
	corners.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(corners)
	return layer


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
	for key in ["stretch", "sound", "controls", "clock", "effect"]:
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
	_effect.visible = false
	_clock.visible = s.clock
	_tick()
	hooks.active.call(true)
	if not s.type in ["slideshow", "video"]:
		return
	var system: String = hooks.system.call() if s.games == "system" else ""
	var got = Core.random_games(PackedStringArray(["video" if s.type == "video" else s.picture]),
		200, s.games == "favorites", system)
	_games = got if got is Array else []
	if _games.is_empty():
		# Nothing to show: dimmed, saying why.
		_shade.color = Color(0, 0, 0, 0.7)
		_shade.visible = true
		_name.text = "No game has a video yet" if s.type == "video" else "No game has that picture yet"
		_name.add_theme_font_size_override("font_size", 44)
		_name.position = Vector2(64, 930)
		_system.text = "Scrape your games first"
		_name.visible = true
		_system.visible = true
		_info.visible = true
		_info.modulate.a = 1.0
		_info.position.y = 0.0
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
	_hide_info()
	if _settings.type == "video" and not _games.is_empty():
		Core.video_stop()
		hooks.see_through.call(false)
	_games = []
	_effect.visible = false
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
	var wait := float(_settings.swap)
	if _settings.type == "video":
		var got = await Core.task(Core.video_play(game.id, Rect2(), not _settings.sound))
		shown = got is Dictionary and got.get("playing", false)
		# At least 15 s (or longer when asked), and on when it ends, whichever comes first.
		wait = maxf(wait, VIDEO_MIN_SECONDS)
		var length = got.get("duration") if got is Dictionary else null
		if length is float and length > 1.0:
			wait = minf(wait, length)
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
	_effect.visible = _settings.effect
	_show_info(game)
	_swap.start(wait)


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
	_hide_info()
	if game.is_empty() or _settings.info == "off":
		return
	# The name until the logo comes (and for good when there is none), where the logo goes.
	_name.text = game.name
	_name.add_theme_font_size_override("font_size", 52)
	_name.visible = true
	_info.visible = true
	_place()
	# Coming up and in, together.
	_info.modulate.a = 0.0
	_info.position.y = 24.0
	var tween := _info.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(_info, "modulate:a", 1.0, 0.6)
	tween.tween_property(_info, "position:y", 0.0, 0.6)
	var run := _run
	var at := _at
	_art(game, ["boxart"], int(BOX_ROOM.x), func(texture: Texture2D) -> void:
		if run != _run or at != _at:
			return
		_box.texture = texture
		_box.size = _fit(texture.get_size(), BOX_ROOM)
		_box.visible = true
		_box_shadow.visible = true
		_place())
	_art(game, LOGO_ART, int(LOGO_BOX.x), func(texture: Texture2D) -> void:
		if run != _run or at != _at:
			return
		_logo.texture = texture
		_logo.size = _fit(texture.get_size(), LOGO_BOX)
		_logo.visible = true
		_name.visible = false
		_place())
	if _settings.info == "start":
		await get_tree().create_timer(INFO_SECONDS).timeout
		if run == _run and at == _at:
			_info.create_tween().tween_property(_info, "modulate:a", 0.0, 0.6)


func _hide_info() -> void:
	_info.visible = false
	_box.texture = null
	_box.visible = false
	_box_shadow.visible = false
	_logo.texture = null
	_logo.visible = false
	_name.visible = false
	_system.visible = false


## The first of `kinds` the game has, `width` wide, to `done` once decoded; never when it has none.
func _art(game: Dictionary, kinds: Array, width: int, done: Callable) -> void:
	for kind: String in kinds:
		if Core.art(game.id, kind, width) != "":
			hooks.art.call(game.id, kind, width, func(_id: int, texture: Texture2D) -> void:
				if texture != null:
					done.call(texture))
			return


static func _fit(have: Vector2, room: Vector2) -> Vector2:
	return have * minf(room.x / have.x, room.y / have.y)


## The box at the bottom left; the logo (or the name) beside it, their bottoms on one line.
func _place() -> void:
	var left := INFO_AT.x
	if _box.visible:
		_box.position = Vector2(left, INFO_AT.y - _box.size.y)
		_box_shadow.position = _box.position
		_box_shadow.size = _box.size
		left += _box.size.x + INFO_GAP
	_logo.position = Vector2(left, INFO_AT.y - _logo.size.y)
	_name.position = Vector2(left, INFO_AT.y - 64)
	_name.size = Vector2(1920 - left - 72, 64)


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
		# A video shows 15 s at least, whatever is stored.
		var shown := maxi(swap, int(VIDEO_MIN_SECONDS)) if s.type == "video" else swap
		out.append({ "heading": "Videos" if s.type == "video" else "Slideshow",
			"label": "Next game after: %s" % ("%d min" % (shown / 60) if shown >= 60 and shown % 60 == 0 else "%d s" % shown),
			"detail": "Or sooner, when the video ends" if s.type == "video" else "How long each picture shows",
			"run": func() -> void: save.call("swap", next_of.call(SWAP_SECONDS, swap)) })
		out.append({ "label": "Games: %s" % games[1], "detail": games[2],
			"run": func() -> void: save.call("games", next_of.call(GAMES, s.games)) })
		out.append({ "label": "Game info: %s" % info[1], "detail": "The game's box and logo (else its name) over it",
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
		out.append(toggle.call("effect", "Screen effect", "Fine lines and soft corners, as an old TV: kind to old games",
			"Pictures and videos as they are"))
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
