# Forma in Godot (#341): a loading screen while the core starts, then the library by any view
# (systems, makers, genres, years, the user's own): a level of groups, then a group's games. This
# keeps where the user is, the pad, Forma's menus and launching; the theme in use (FormaTheme,
# ThemeStore) draws the browsing.
extends Control

const PAGE := 500

const BG := Color("0b0d14")
const ACCENT := Color("4cc9f0")
const TEXT := Color("e8ecf4")
const DIM := Color("8a93a8")

enum Screen { LOADING, GROUPS, GAMES, PLAYING }

var screen := Screen.LOADING
## The view being browsed, and where in it: one level per step down, the last on screen. A level
## is { path: PackedStringArray, listing: Dictionary (the core's), index: int }.
var view := ""
var levels: Array[Dictionary] = []
## The systems by name, for what a system's card says (maker, year).
var systems := {}
var games: Array = []
var game_index := 0

var _loading: Label
## Forma's own background, under the theme: the window is see-through so that a game's video
## (mpv, under it) shows where the backdrop leaves a hole. Four rects around that hole.
var _backdrop: Array[ColorRect] = []
## The video: asked for (a play may be on its way), and showing.
var _video_asked := false
var _video_on := false
## Counts rests: a video asked for after a move that came later is not shown.
var _video_rest := 0
var _theme: FormaTheme
var _screensaver: Screensaver
var _viewer: Viewer
## Kept: an update installed is remembered while Forma runs (its page then offers the restart).
var _updates: UpdatesPage
var _downloads: DownloadsPage
var _theme_id := ""
var _hud: Label
## Each new song, shown for a moment (Start → Audio sets how long).
var _song: Label
## A scraper run's progress, bottom right; the page that sets it up.
var _jobs: JobCards
var _hints: FormaHints
## Whether Forma's hints show when the screensaver goes (hidden while it shows).
var _hints_shown := false
var _scraper: ScraperPage
var _pick: ScrapePick
var _addons: AddonsPage
var _store: StorePage
var _picker: PickScreen
## What a game earned, shown after it.
var _unlocks: Unlocks
var _status: StatusCorner
var _last_song := ""
var _cover: ColorRect
## Forma's boot screen, over everything while Forma starts (see `_boot_layer`).
var _boot: Control
## The theme in use, as listed (its name and version are on the boot screen).
var _theme_info := {}
var _menu: Menu
var _keyboard: Keyboard
var _system_settings: SettingsPages
var _confirming := ""
var _confirm_until := 0

var _frame_times: PackedFloat32Array = []


func _ready() -> void:
	RenderingServer.set_default_clear_color(BG)
	_build()
	_show_loading()
	get_viewport().size_changed.connect(_place_boot)
	Core.game_started.connect(_on_game_started)
	Core.game_ended.connect(_on_game_ended)
	Core.library_changed.connect(_on_library_changed)
	Core.views_changed.connect(func() -> void: _on_library_changed(PackedStringArray(["views"])))
	# One frame for the loading screen to be drawn, then the core starts.
	await get_tree().process_frame
	await get_tree().process_frame
	var started := Time.get_ticks_msec()
	if not Core.start():
		_loading.text = "Forma could not open the library."
		_loading.visible = true
		return
	get_viewport().size_changed.connect(_fit_stage)
	_fit_stage()
	for s: Dictionary in Core.systems():
		systems[s.name] = s
	if not _use_theme(ThemeStore.chosen()):
		_use_theme(ThemeStore.themes()[0])
	view = Core.default_view(_theme.suggested_view())
	await _warm_up()
	# The sync's first pass over the disk (what changed since the last start), waited for a
	# moment: new games are there from the first screen; a longer one ends behind it.
	if Core.passes() == 0:
		_loading.text = "Looking for new games…"
		while Core.passes() == 0 and Time.get_ticks_msec() - started < FIRST_PASS_MS:
			await get_tree().process_frame
		_loading.text = "Forma"
	print("forma: first pass %s at %d ms" % ["done" if Core.passes() > 0 else "still going", Time.get_ticks_msec() - started])
	systems.clear()
	for s: Dictionary in Core.systems():
		systems[s.name] = s
	_open_view(view)
	_boot.queue_free()
	_status.visible = true
	_show_user()
	# More than the admin: who plays is asked first (B keeps the one in last).
	if UsersPage.others() and OS.get_environment("FORMA_BENCH") != "1":
		UsersPage.new(_menu, _keyboard, _picker).who(_entered, _picker.close)
	print("forma: %d systems, view %s, ready in %d ms" % [systems.size(), view, Time.get_ticks_msec() - started])
	_tell_ready()
	_screensaver.apply()
	if OS.get_environment("FORMA_BENCH") != "1":
		Core.music("menu", {})
	_watch_music()
	_draw_boot_picture()
	_check_batocera_update()
	if OS.get_environment("FORMA_BENCH") == "1":
		_bench()


## Forma's boot picture: under Forma's window from the compositor's start (forma-standalone,
## swaybg) and Forma's first frame until its first screen, where EmulationStation showed its
## loading screen. Forma's own folder, not Batocera's /userdata/splash: Batocera's boot (its logo,
## its video) stays Batocera's.
const SPLASH_DIR := "/userdata/system/forma/boot"
## Where Forma drew it before: there it took the place of Batocera's boot video. Taken away.
const OLD_SPLASH := "/userdata/splash"


## Draws the boot picture (#321): Forma's boot screen (BootScreen) at the console's real size,
## so from the compositor's start to Forma's first screen one picture shows. Drawn again when
## what it shows changes (the screen's size, a version, the theme). Only on Batocera.
## No screen is bigger than this (8K is 7680 wide): a size past it is a misread.
const MAX_SCREEN := 8192


func _draw_boot_picture() -> void:
	var dir := _splash_dir()
	if dir == SPLASH_DIR:
		# Only on Batocera (its folder there), made the first time.
		if not DirAccess.dir_exists_absolute(OLD_SPLASH):
			return
		for old in ["forma.png", "forma.key"]:
			if FileAccess.file_exists(OLD_SPLASH.path_join(old)):
				DirAccess.remove_absolute(OLD_SPLASH.path_join(old))
		DirAccess.make_dir_recursive_absolute(dir)
	if not DirAccess.dir_exists_absolute(dir):
		return
	var screen_size := DisplayServer.screen_get_size()
	# Its first line only: a sysfs file says it is 4096 bytes long whatever it holds, and
	# get_file_as_string reads that many, the rest whatever was in memory ("1920,10804" made a
	# picture ten times too tall; a height in the billions crashed Forma).
	var file := FileAccess.open("/sys/class/graphics/fb0/virtual_size", FileAccess.READ)
	var fb := file.get_line().strip_edges().split(",") if file else PackedStringArray()
	if fb.size() == 2 and fb[0].is_valid_int() and fb[1].is_valid_int():
		var size := Vector2i(fb[0].to_int(), fb[1].to_int())
		if size.x > 0 and size.y > 0 and size.x <= MAX_SCREEN and size.y <= MAX_SCREEN:
			screen_size = size
	var rows := _boot_rows()
	var key := "%dx%d boot screen 1 %s" % [screen_size.x, screen_size.y, JSON.stringify(rows)]
	var picture := dir.path_join("forma.png")
	# What it was drawn for, to draw it again only when that changes (fbv shows only pictures).
	var key_file := dir.path_join("forma.key")
	if FileAccess.file_exists(picture) and FileAccess.get_file_as_string(key_file) == key:
		return
	# The screen drawn once, off screen, at the console's size: one frame on the GPU.
	var stage := SubViewport.new()
	stage.size = screen_size
	stage.transparent_bg = false
	stage.render_target_update_mode = SubViewport.UPDATE_ONCE
	var screen := BootScreen.new()
	stage.add_child(screen)
	screen.build(Vector2(screen_size), rows)
	add_child(stage)
	await RenderingServer.frame_post_draw
	var image := stage.get_texture().get_image()
	stage.queue_free()
	if image == null or image.is_empty():
		printerr("forma: cannot draw the boot picture")
		return
	image.convert(Image.FORMAT_RGB8)
	WorkerThreadPool.add_task(func() -> void:
		# Written beside, then moved: a box that stops halfway never boots on half a picture.
		var part := picture + ".part"
		if image.save_png(part) != OK or DirAccess.rename_absolute(part, picture) != OK:
			printerr("forma: cannot draw the boot picture in %s" % dir)
			return
		var f := FileAccess.open(key_file, FileAccess.WRITE)
		if f:
			f.store_string(key)
		print("forma: boot picture drawn at %dx%d" % [screen_size.x, screen_size.y]))


## Where the boot picture goes (FORMA_SPLASH_DIR for tests).
static func _splash_dir() -> String:
	var dir := OS.get_environment("FORMA_SPLASH_DIR")
	return SPLASH_DIR if dir.is_empty() else dir


## The versions on the boot screen: Batocera's (on Batocera), Forma's, the theme's (once known).
func _boot_rows() -> Array:
	var rows := []
	var batocera := FileAccess.open("/usr/share/batocera/batocera.version", FileAccess.READ)
	if batocera:
		# `43.1 2026/05/29 12:46`: the version is the first word.
		rows.append(["Batocera", batocera.get_line().get_slice(" ", 0)])
	rows.append(["Forma", Core.version() if Core.has_method("version") else "dev"])
	if not _theme_info.is_empty():
		rows.append(["Theme", "%s %s" % [_theme_info.get("name", _theme_info.get("id", "")),
			_theme_info.get("version", "")]])
	return rows


## How long the loading screen waits for the sync's first pass, from the core's start.
const FIRST_PASS_MS := 3000
## The library changed while a game was on: drawn again when it ends.
var _stale := false


## The sync found changes: the systems, and the levels shown, read again; drawn again only where
## what is shown changed, the same group or game selected.
func _on_library_changed(changed: PackedStringArray) -> void:
	if changed.is_empty() or screen == Screen.LOADING:
		return
	if screen == Screen.PLAYING:
		_stale = true
		return
	_stale = false
	_forget_reads()
	systems.clear()
	for s: Dictionary in Core.systems():
		systems[s.name] = s
	if levels.is_empty():
		_open_view(view)
		return
	var shown_changed := false
	var kept := []
	for level: Dictionary in levels:
		var page = Core.browse_filtered(view, level.path, 0, PAGE, level.get("filter", {}))
		if not page is Dictionary or page.listing.get("items", []).is_empty():
			# Its games are gone: the levels from here up are closed.
			shown_changed = true
			break
		var items: Array = page.listing.items
		var old: Array = level.listing.get("items", [])
		# A long list holds more than the page read here (`_read_rest`): its first page and
		# its total are compared.
		if JSON.stringify(items) != JSON.stringify(old.slice(0, items.size())) \
				or page.listing.get("total") != level.listing.get("total"):
			var at: int = clampi(level.index, 0, maxi(0, old.size() - 1))
			var was = _item_key(old[at]) if at < old.size() else null
			level.listing = page.listing
			level.index = 0
			for i in items.size():
				if _item_key(items[i]) == was:
					level.index = i
			level.index = mini(level.index, items.size() - 1)
			shown_changed = true
		kept.append(level)
	if kept.is_empty():
		_open_view(view)
		return
	levels.assign(kept)
	if shown_changed:
		print("forma: library changed (%s), drawn again" % ", ".join(changed))
		_show_level()


static func _item_key(item: Dictionary):
	return item.get("key", item.get("id"))


func _process(delta: float) -> void:
	if Engine.max_fps == 0 and Time.get_ticks_msec() > _full_until and OS.get_environment("FORMA_BENCH") != "1":
		Engine.max_fps = IDLE_FPS
	_frame_times.append(delta * 1000.0)
	if _frame_times.size() > 120 and OS.get_environment("FORMA_BENCH") != "1":
		_frame_times.remove_at(0)
	if _hud.visible and Engine.get_process_frames() % 15 == 0:
		var sorted := _frame_times.duplicate()
		sorted.sort()
		var worst := sorted[int(sorted.size() * 0.99)] if sorted.size() > 0 else 0.0
		_hud.text = "%d fps · p99 %.1f ms · %d MB" % [
			Engine.get_frames_per_second(), worst,
			int(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0)]


## Frames a second while nobody presses anything: what moves by itself then (a theme's slow
## background) moves under a pixel a frame, smooth at this. Half the frames is half of what the
## GPU spends. At full speed for a while after any press (FULL_FOR): capped, Forma also looks at
## the buttons only this often, so the first press after the cap set in waited up to a frame of
## it (33 ms) and its move started with a jump; the pauses while browsing are shorter than this.
const IDLE_FPS := 30
const FULL_FOR := 10.0
## How long after a press someone counts as pressing: the read-ahead waits until then.
const AWAKE_FOR := 1.5
var _awake_until := 0
var _full_until := 0


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		return
	_awake_until = Time.get_ticks_msec() + int(AWAKE_FOR * 1000)
	_full_until = Time.get_ticks_msec() + int(FULL_FOR * 1000)
	Engine.max_fps = 0
	Core.touched()
	if _theme:
		_theme.pressed()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("forma_start") and screen in [Screen.GROUPS, Screen.GAMES]:
		_stop_video()
		_menu.open("Menu", _start_rows())
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_F3:
		_hud.visible = not _hud.visible
	if screen in [Screen.GROUPS, Screen.GAMES] and _top_steps() and levels.size() > 1:
		if event.is_action_pressed("ui_page_up", true) or event.is_action_pressed("ui_page_down", true):
			_step_top(1 if event.is_action_pressed("ui_page_down", true) else -1)
			return
	match screen:
		Screen.GROUPS:
			var down := _groups_down()
			if event.is_action_pressed("ui_down" if down else "ui_right", true):
				_select_group(levels[-1].index + 1)
			elif down and event.is_action_pressed("ui_up") and _up_closes():
				_back()
			elif event.is_action_pressed("ui_up" if down else "ui_left", true):
				_select_group(levels[-1].index - 1)
			elif down and event.is_action_pressed("ui_right", true):
				_step_parent(1)
			elif down and event.is_action_pressed("ui_left", true):
				_step_parent(-1)
			elif not down and event.is_action_pressed("ui_down") \
					and _theme.down_opens(levels[-1].listing.get("groupBy", "")):
				_open_group()
			elif not down and event.is_action_pressed("ui_up") and _opened_by_down():
				_back()
			elif event.is_action_pressed("ui_accept"):
				_open_group()
			elif event.is_action_pressed("ui_cancel"):
				_back()
		Screen.GAMES:
			if event.is_action_pressed("ui_down", true):
				_select_game(game_index + 1)
			elif event.is_action_pressed("ui_up") and _up_closes():
				_back()
			elif event.is_action_pressed("ui_up", true):
				_select_game(game_index - 1)
			elif event.is_action_pressed("ui_right", true):
				if _theme.turns() and _theme.turn(1):
					pass
				elif _opened_by_down():
					_step_parent(1)
				else:
					_select_game(game_index + _theme.page_size())
			elif event.is_action_pressed("ui_left", true):
				if _theme.turns() and _theme.turn(-1):
					pass
				elif _opened_by_down():
					_step_parent(-1)
				else:
					_select_game(game_index - _theme.page_size())
			elif event.is_action_pressed("ui_accept"):
				_play(games[game_index])
			elif event.is_action_pressed("ui_cancel"):
				_back()
			elif event.is_action_pressed("forma_select"):
				_open_game_menu()
			elif event.is_action_pressed("forma_north") and not games.is_empty():
				_toggle_favourite(games[game_index])


# --- Building -----------------------------------------------------------------------------

func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _build() -> void:
	for i in 4:
		var rect := ColorRect.new()
		rect.color = BG
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(rect)
		_backdrop.append(rect)
	_set_hole(Rect2())
	_loading = _label(40, DIM)
	_loading.text = "Forma"
	_loading.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_loading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_loading)

	# Over everything while the loading screen shows, so what is drawn behind it is not seen.
	_cover = ColorRect.new()
	_cover.color = BG
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cover.visible = false
	add_child(_cover)
	_boot = _boot_layer()
	add_child(_boot)
	_place_boot()
	move_child(_loading, -1)

	_menu = Menu.new()
	add_child(_menu)
	# What a menu did may change what is in the groups: previews are read again.
	_menu.closed.connect(_forget_reads)
	# Over the menu: it answers what the menu asks.
	_keyboard = Keyboard.new()
	add_child(_keyboard)
	_picker = PickScreen.new()
	_picker.hooks = {
		"blocked": _keyboard.is_open,
		"opened": func() -> void: move_child(_keyboard, -1),
	}
	add_child(_picker)
	move_child(_picker, _keyboard.get_index())
	_screensaver = Screensaver.new()
	# While it shows, the theme rests: whatever moves by itself stops.
	_screensaver.visibility_changed.connect(func() -> void:
		if _theme:
			_theme.rest(_screensaver.visible))
	_screensaver.hooks = {
		# Not before someone is in: Who's playing? (and the other whole screens) wait for a choice.
		"blocked": func() -> bool: return screen == Screen.PLAYING or _keyboard.is_open() or _viewer.is_open() \
			or _picker.is_open(),
		"active": func(on: bool) -> void:
			# Nothing of Forma's own over it (who plays, pads, connection, the hints, the
			# background jobs' cards); the theme's video goes while it shows, and all comes
			# back after.
			_status.visible = not on and screen != Screen.PLAYING
			_jobs.visible = not on
			if on:
				_hints_shown = _hints.visible
				_hints.visible = false
				_stop_video()
			else:
				_hints.visible = _hints_shown
				if screen == Screen.GAMES:
					_rest_on_game(),
		"system_name": _system_name,
		"see_through": _see_through,
		"system": _shown_system,
		"launch": _launch,
		"art": func(id: int, kind: String, width: int, done: Callable) -> void:
			_theme.request_art(id, kind, width, done),
	}
	_updates = UpdatesPage.new(_menu, _power)
	_downloads = DownloadsPage.new(_menu)
	_scraper = ScraperPage.new(_menu, _keyboard, _scrape)
	_addons = AddonsPage.new(_menu, _keyboard)
	_addons.hooks = {
		"theme_rows": func(id: String) -> Array:
			for theme: Dictionary in ThemeStore.themes():
				if theme.id == id:
					return _one_theme_rows(theme)
			return [{ "label": "It cannot be used: see Forma's log" }],
		"changed": func(category) -> void:
			if category == "theme" and _menu.showing() == "Theme":
				_menu.refresh(_theme_rows())
			_store.again(),
	}
	_store = StorePage.new(_menu, _addons, _downloads)
	_viewer = Viewer.new()
	_viewer.hooks = { "see_through": _see_through }
	_unlocks = Unlocks.new()
	add_child(_unlocks)
	_status = StatusCorner.new()
	UsersPage.changed = _show_user
	_status.visible = false
	add_child(_status)
	_pick = ScrapePick.new(_menu, _keyboard, _viewer, func(id: int) -> void:
		_theme.forget_art(id)
		_reload_games(id))
	add_child(_viewer)
	add_child(_screensaver)
	_system_settings = SettingsPages.new(_menu, _keyboard, Core.system_settings,
		func(key: String, value) -> String:
			var error: String = Core.set_system_setting(key, value)
			# Batocera's menu music: Forma plays it, so it starts or stops now.
			if error == "" and key == "audio.bgmusic":
				Core.music("menu", { "on": str(value) == "1" })
			return error,
		"Batocera's default")

	_song = _label(26, TEXT)
	_song.position = Vector2(48, 1000)
	_song.size = Vector2(900, 40)
	_song.modulate.a = 0.0
	add_child(_song)
	move_child(_song, _menu.get_index())
	# Forma's background work, a card each at the top: over the menus too.
	_hints = FormaHints.new()
	_hints.visible = false
	add_child(_hints)
	_jobs = JobCards.new()
	add_child(_jobs)

	_hud = _label(22, ACCENT)
	_hud.position = Vector2(24, 16)
	_hud.size = Vector2(600, 32)
	_hud.visible = OS.get_environment("FORMA_HUD") == "1"
	add_child(_hud)


# --- Start's menu ------------------------------------------------------------------------------

# A press within this long after the first confirms restarting or shutting down.
const CONFIRM_MS := 3000


# --- Playing, and BIOS files ------------------------------------------------------------------

## Starts a game; first asks, when its system lacks a BIOS it needs, whether to start it anyway.
func _play(game: Dictionary) -> void:
	var missing = Core.bios_missing(game.id)
	if missing is Array and not missing.is_empty():
		var rows := [{ "label": "Start anyway", "detail": "It may not start, or not play right",
			"run": func() -> void:
				_menu.close()
				_launch(game) }]
		for f: Dictionary in missing:
			rows.append({ "heading": "Missing" if rows.size() == 1 else "", "label": f.file,
				"detail": _bios_state(f) })
		_menu.open("%s needs a BIOS" % game.name, rows)
		return
	_launch(game)


func _launch(game: Dictionary) -> void:
	if not Core.launch(game.id):
		_theme.show_message("This game could not start.")


## Emulator options at a level: every game (`system` empty, `game_id` -1), a system, a game.
func _open_options(system: String, game_id: int, title: String) -> void:
	var pages := SettingsPages.new(_menu, _keyboard,
		func(): return Core.emulator_options(system, game_id),
		func(key: String, value) -> String: return Core.set_emulator_option(system, game_id, key, value))
	# How games look, at the top: the shader is the one place to choose Batocera's set too.
	var shader := ShaderRows.new(_menu, _keyboard, system, game_id, func() -> void:
		if _menu.showing() == title:
			_menu.refresh(pages.rows()))
	pages.top_rows = shader.rows
	pages.note = shader.bezel_note
	pages.hidden = ["shaderset"]
	if _menu.is_open():
		_menu.push(title, pages.rows())
	else:
		_menu.open(title, pages.rows())


func _system_name(name: String) -> String:
	var s = systems.get(name)
	return s.get("fullname", name) if s is Dictionary else name


func _info_rows() -> Array:
	var rows := []
	var info = Core.system_info()
	for item: Dictionary in (info if info is Array else []):
		rows.append({ "label": item.value, "detail": item.label })
	if rows.is_empty():
		rows.append({ "label": "Forma", "detail": "Not on Batocera: nothing more to show" })
	return rows


func _bios_state(f: Dictionary) -> String:
	match f.get("state"):
		"ok":
			return "There and right"
		"wrong":
			return "There, but not the file expected (MD5 %s)" % f.get("md5", "")
	return "Not there: put it in /userdata/bios"


func _bios_summary() -> String:
	var all = Core.bios()
	if not all is Array or all.is_empty():
		return "Batocera lists none for your systems"
	var lacking: Array = all.filter(func(b: Dictionary) -> bool: return b.missing and b.needed)
	if lacking.is_empty():
		return "Every system with games has what it needs"
	return "%d system%s cannot start without one" % [lacking.size(), "" if lacking.size() == 1 else "s"]


func _bios_rows() -> Array:
	var all = Core.bios()
	if not all is Array or all.is_empty():
		return [{ "label": "Nothing to check", "detail": "Batocera lists no BIOS for your systems" }]
	var rows := []
	for b: Dictionary in all:
		var ok: int = (b.files as Array).filter(func(f: Dictionary) -> bool: return f.state == "ok").size()
		var detail := "%d of %d files" % [ok, b.files.size()]
		if b.missing:
			detail += " · needs one to start" if b.needed else " · some games want one"
		rows.append({ "label": ("✓ " if not b.missing else "") + b.fullname, "detail": detail,
			"danger": b.missing and b.needed,
			"run": func() -> void:
				var files := []
				for f: Dictionary in b.files:
					files.append({ "label": f.file, "detail": _bios_state(f) })
				_menu.push(b.fullname, files) })
	return rows


## What only the admin may open: the pool's and the box's settings.
const ADMIN_ONLY := ["Scraper", "Get more", "Emulator options", "Theme", "Audio", "Screensaver", "Batocera updates", "System settings", "Controllers", "Network"]


## The Start menu: a few entries, each opening its related options (a group's detail names
## them). What only the admin may open is left out for the others; a group left with one option
## is that option itself, and one left with none is not shown.
func _start_rows() -> Array:
	var groups := {}
	var order: Array[String] = []
	for item: Dictionary in _start_items():
		var group: String = item.get("group", item.label)
		if not groups.has(group):
			groups[group] = []
			order.append(group)
		groups[group].append(item)
	var out := []
	for group in order:
		var items: Array = groups[group]
		if items.size() == 1:
			out.append(items[0])
			continue
		out.append({ "label": group,
			"detail": ", ".join(items.map(func(r: Dictionary) -> String: return r.label)),
			"run": func() -> void: _menu.push(group, items) })
	return out


## Every option of the Start menu that the user in may open, each with its group, in order.
func _start_items() -> Array:
	var users := UsersPage.new(_menu, _keyboard, _picker)
	var me := UsersPage.current()
	var own := []
	if UsersPage.others():
		own.append({ "group": "Users", "label": "Switch user", "detail": "%s is playing: another enters" % me.name,
			"run": func() -> void:
				_menu.close()
				users.who(_entered, _picker.close) })
	if me.admin:
		own.append({ "group": "Users", "label": "Manage users", "detail": "Who plays here: add or remove them, and your PIN",
			"run": func() -> void: _menu.push("Users", users.manage_rows()) })
	else:
		own.append({ "group": "Users", "label": "Add games", "detail": "Put back on your list the games you took off it",
			"run": func() -> void: _menu.push("Add games", users.my_games_rows(systems)) })
		var mine := users.picture_row(me)
		mine.label = "Your picture"
		own.append(mine.merged({ "group": "Users" }))
	var items := _all_start_items()
	var at := items.find_custom(func(r: Dictionary) -> bool: return r.get("group", "") == "System")
	for i in own.size():
		items.insert(at + i, own[i])
	if me.admin:
		return items
	return items.filter(func(r: Dictionary) -> bool: return not r.label in ADMIN_ONLY)


func _all_start_items() -> Array:
	return [
		{ "group": "Library", "label": "Collections", "detail": "Your own lists of games",
			"run": func() -> void: _menu.push("Collections", _collection_rows()) },
		{ "group": "Library", "label": "Views", "detail": "Organise the library another way",
			"run": func() -> void: _menu.push("Views", _view_rows()) },
		{ "group": "Library", "label": "Order", "detail": _order_line(),
			"run": func() -> void: _menu.push("Order", _order_rows()) },
		{ "group": "Media", "label": "Scraper", "detail": "Boxes, videos and details from the web: accounts, regions, scraping",
			"run": func() -> void: _menu.push("Scraper", _scraper.rows()) },
		{ "group": "Media", "label": "Magazines", "detail": "Scanned magazines, read page by page",
			"run": func() -> void: _menu.push("Magazines", _magazine_rows()) },
		{ "group": "Play", "label": "Emulator options",
			"detail": "For every game: emulator, picture, decorations, rewind, saves…",
			"run": _open_options.bind("", -1, "Emulator options") },
		{ "group": "Play", "label": "Achievements",
			"detail": "Your RetroAchievements account and how achievements work",
			"run": func() -> void: _menu.push("RetroAchievements", AchievementsPage.new(_menu, _keyboard).rows()) },
		{ "group": "Play", "label": "Netplay", "detail": "Join a room online or on your network, and how others reach you",
			"run": func() -> void: _menu.push("Netplay", NetplayPage.new(_menu, _keyboard).rows()) },
		{ "group": "Play", "label": "BIOS files", "detail": _bios_summary(),
			"run": func() -> void: _menu.push("BIOS files", _bios_rows()) },
		{ "group": "Look & sound", "label": "Theme", "detail": "%s · %s" % [ThemeStore.chosen().get("name", _theme_id), _quality_line()],
			"run": func() -> void: _menu.push("Theme", _theme_rows()) },
		{ "group": "Look & sound", "label": "Audio", "detail": "The menu music: what plays, volume, web radios",
			"run": func() -> void: _menu.push("Audio", await MusicPage.new(_menu, _keyboard).rows()) },
		{ "group": "Look & sound", "label": "Screensaver", "detail": "When it starts, and what it shows",
			"run": func() -> void: _menu.push("Screensaver", _screensaver.rows(_menu)) },
		{ "label": StorePage.TITLE, "detail": "Games, themes, music, decorations, scrapers and tools: installed, and more to get",
			"run": func() -> void:
				_menu.notify("Reading…")
				_menu.push(StorePage.TITLE, await _store.rows()) },
		{ "group": "System", "label": "System settings",
			"detail": "Display, audio, language, region, storage",
			"run": func() -> void: _menu.push("System settings", _system_settings.rows()) },
		{ "group": "System", "label": "Controllers", "detail": "Pads in use, Bluetooth, pairing a new one",
			"run": func() -> void: _menu.push("Controllers", await ControllersPage.new(_menu).rows()) },
		{ "group": "System", "label": "Network", "detail": "Wi-Fi and Ethernet",
			"run": func() -> void: _menu.push("Network", await NetworkPage.new(_menu, _keyboard).rows()) },
		{ "group": "System", "label": "Batocera updates", "detail": "The version this box runs, and the newest",
			"run": func() -> void:
				_menu.notify("Checking…")
				_menu.push("Batocera updates", await _updates.rows()) },
		{ "label": "About this box", "detail": "Batocera's version, the model, storage",
			"run": func() -> void: _menu.push("About this box", _info_rows()) },
		{ "group": "Power", "label": "Restart", "detail": "Restart the console. Press A twice",
			"run": _power.bind("restart") },
		{ "group": "Power", "label": "Shut down", "detail": "Turn the console off. Press A twice", "danger": true,
			"run": _power.bind("shutdown") },
		{ "group": "Power", "label": "Switch to ES",
			"detail": "EmulationStation; Forma returns at the next boot", "run": _switch_to_es },
	]


func _view_rows() -> Array:
	var rows := []
	for v: Dictionary in Core.views():
		var chosen := func() -> void:
			_menu.close()
			_open_view(v.id)
		rows.append({ "label": ("● " if v.id == view else "") + v.name, "detail": v.description,
			"run": chosen })
	var home: String = Core.default_view(_theme.suggested_view())
	var home_name := home
	for v: Dictionary in Core.views():
		if v.id == home:
			home_name = v.name
	# The admin's, as the library's for everyone.
	if Core.views().size() > 1 and UsersPage.current().get("admin", false):
		rows.append({ "heading": "At the start", "label": "Opens on", "detail": home_name,
			"run": func() -> void: _menu.push("Opens on", _home_rows()) })
	return rows


## The view Forma opens on (`views.default`), the library's for every user.
func _home_rows() -> Array:
	var home: String = Core.default_view(_theme.suggested_view())
	var rows := []
	for v: Dictionary in Core.views():
		var pick := func() -> void:
			if Core.set_setting("views.default", v.id):
				_menu.back()
				_menu.refresh(_view_rows())
				_menu.notify("Forma will open on %s" % v.name)
		rows.append({ "label": ("● " if v.id == home else "") + v.name, "detail": v.description, "run": pick })
	return rows


# --- Select's menu on a game ---------------------------------------------------------------

## "1 player", "2 players", "1-4 players".
func _open_game_menu() -> void:
	_stop_video()
	var game: Dictionary = games[game_index]
	_menu.open(game.name, _game_rows(game))
	# Its versions and siblings can take a while on a Pi: the page opens without them, and
	# gets their row when they are found.
	var same = await Core.task(Core.same_game(game.id))
	if same is Array and same.size() > 1 and _menu.showing() == game.name:
		_menu.refresh(_game_rows(game, same))


## The game's menu; `same`: it and its versions and siblings, when there are any.
func _game_rows(game: Dictionary, same := []) -> Array:
	var favourite: bool = game.get("favorite", false)
	var rows := [
		{ "label": "Remove from favourites" if favourite else "Add to favourites",
			"detail": "Favourites show a star, and can be listed alone",
			"run": _toggle_favourite.bind(game) },
		{ "label": "Details", "detail": "Released, made by, played, what it is about",
			"run": _game_details.bind(game.id) },
		{ "label": "Collections", "detail": _in_collections(game.id),
			"run": func() -> void: _menu.push("Collections", _game_collection_rows(game)) },
		{ "label": "Host netplay", "detail": "Start it for others to join, as Start → Netplay sets it",
			"run": func() -> void: _menu.push("Host netplay", NetplayPage.host_rows(_menu, _keyboard, game)) },
		{ "heading": "Emulator options", "label": "For this game",
			"detail": "Its own core and options, over its system's",
			"run": _open_options.bind("", game.id, game.name) },
		{ "label": "For %s" % _system_name(game.get("system", "")),
			"detail": "Every game of the system",
			"run": _open_options.bind(game.get("system", ""), -1, _system_name(game.get("system", ""))) },
		{ "heading": "This list", "label": "Filter", "detail": _filter_summary(),
			"run": func() -> void: _menu.push("Filter", _filter_rows()) },
		{ "label": "Random game", "detail": "Jump to any game in this list",
			"run": func() -> void:
				_menu.close()
				_select_game(randi() % games.size()) },
		{ "heading": "Delete", "label": "Delete this game",
			"detail": "Its files go from the box, saves kept. Press A twice", "danger": true,
			"run": _delete_game.bind(game) },
	]
	var theme_rows := _theme_setting_rows(_theme_id, _theme.declared, "games", func() -> void:
		_menu.refresh(_game_rows(game, same)))
	if not theme_rows.is_empty():
		theme_rows[0].heading = ThemeStore.chosen().get("name", _theme_id)
		rows.append_array(theme_rows)
	var at := 2
	var full = Core.game(game.id)
	var media: Dictionary = full.get("media", {}) if full is Dictionary else {}
	var shown := _media_to_show(media)
	if not shown.is_empty():
		rows.insert(at, { "label": "Media", "detail": " · ".join(shown.map(func(k: Array) -> String: return k[1])),
			"run": _show_media.bind(game.id, game.name, "") })
	var progress = Core.ra_progress(game.id)
	if progress is Dictionary and progress.get("achievements", 0) > 0:
		rows.insert(at, { "label": "Achievements", "detail": "%d of %d earned" % [progress.earned, progress.achievements],
			"run": func() -> void:
				_menu.notify("Asking RetroAchievements…")
				_menu.push("Achievements", await AchievementsPage.new(_menu, _keyboard).game_rows(game.id)) })
	if media.has("manual"):
		rows.insert(at, { "label": "Manual", "detail": "Read it: Left and Right turn pages, A and X zoom in and out",
			"run": _read_manual.bind(game) })
	if same.size() > 1:
		rows.insert(at, { "label": "Sibling games",
			"detail": "Only it and its %s (other versions, other names) in the list; B shows every game again" \
				% ("sibling" if same.size() == 2 else "%d siblings" % (same.size() - 1)),
			"run": _apply_filter.bind({ "games": same }) })
	if UsersPage.current().admin:
		rows.insert(at, { "label": "Edit details", "detail": "Its name, description and more, by hand",
			"run": func() -> void: _menu.push("Edit %s" % game.name, _edit_rows(game.id)) })
		rows.insert(at, { "label": "Pick what is saved", "detail": "What each scraper has for it, to choose from by hand",
			"run": _pick.open.bind(game) })
		rows.insert(at, { "label": "Scrape this game", "detail": "Its box, video and details, from the services on under Start → Scraper",
			"run": func() -> void:
				_menu.close()
				_scrape({ "kind": "game", "id": game.id }) })
		return rows
	# Another user's: their list, not the pool, the emulators nor the collections.
	rows = rows.filter(func(r: Dictionary) -> bool:
		return not r.label.begins_with("For ") and not r.label in ["Delete this game", "Collections"])
	rows.append({ "heading": "My list", "label": "Remove from my list",
		"detail": "It stays in the library: Start → Add games puts it back",
		"run": func() -> void:
			if Core.set_listed(game.id, false):
				_drop_game(game, "%s is off your list" % game.name) })
	return rows


# --- Collections ---------------------------------------------------------------------------

## Every collection; the admin's to change (others open them).
func _collection_rows() -> Array:
	var rows := []
	var all = Core.collections()
	var admin: bool = UsersPage.current().admin
	for c: Dictionary in (all if all is Array else []):
		if not admin:
			rows.append({ "label": c.name, "detail": "%d games" % c.games, "run": _open_collection.bind(c.name) })
			continue
		rows.append({ "label": c.name, "detail": "%d games" % c.games,
			"run": func() -> void: _menu.push(c.name, [
				{ "label": "Open", "detail": "Its games, as a list", "run": _open_collection.bind(c.name) },
				{ "label": "Delete", "detail": "The list goes; its games stay. Press A twice",
					"danger": true, "run": _delete_collection.bind(c.name) },
			]) })
	if not admin:
		if rows.is_empty():
			rows.append({ "label": "No collections yet", "detail": "The admin makes them" })
		return rows
	rows.append({ "heading": "New" if not rows.is_empty() else "", "label": "New collection",
		"detail": "Name it with the keyboard", "run": _new_collection.bind(-1) })
	return rows


func _game_collection_rows(game: Dictionary) -> Array:
	var rows := []
	var mine := Core.collections_of(game.id)
	var all = Core.collections()
	for c: Dictionary in (all if all is Array else []):
		var member: bool = c.name in mine
		rows.append({ "label": ("✓ " if member else "") + c.name,
			"detail": "Take it out" if member else "Put it in",
			"run": func() -> void:
				if Core.set_in_collection(c.name, game.id, not member):
					_menu.refresh(_game_collection_rows(game))
					_menu.notify(("Taken out of %s" if member else "Put in %s") % c.name) })
	rows.append({ "label": "New collection with this game", "detail": "Name it with the keyboard",
		"run": _new_collection.bind(game.id) })
	return rows


# --- The viewer: a game's media and manual, magazines ---------------------------------------

## Media kinds in words, in the order they are shown; the manual is read, not shown.
const MEDIA := [
	["video", "Video"], ["image", "Screenshot"], ["titleshot", "Title screen"], ["thumbnail", "Box"],
	["boxart", "Box art"], ["boxback", "Box back"], ["boxside", "Box spine"], ["boxfull", "Whole box"],
	["cartridge", "Cartridge"], ["fanart", "Fan art"], ["marquee", "Marquee"], ["wheel", "Logo"],
	["banner", "Banner"], ["flyer", "Flyer"], ["cabinet", "Cabinet"], ["map", "Map"], ["mix", "Mix"],
	["bezel", "Bezel"],
]


## The media a game has to show, in order, with their names: [[kind, label]].
func _media_to_show(media: Dictionary) -> Array:
	return MEDIA.filter(func(k: Array) -> bool: return media.has(k[0]))


## A game's media in the viewer, from `first` (a kind; empty: the first).
func _show_media(id: int, name: String, first: String) -> void:
	var g = Core.game(id)
	if not g is Dictionary:
		return
	var shown := _media_to_show(g.get("media", {}))
	if shown.is_empty():
		return
	var kinds := shown.map(func(k: Array) -> String: return k[0])
	_stop_video()
	_viewer.open({ "title": name, "count": shown.size(), "start": maxi(kinds.find(first), 0),
		"labels": shown.map(func(k: Array) -> String: return k[1]),
		"page": func(at: int, width: int) -> String: return Core.art(id, kinds[at], width),
		"video": func(at: int) -> int: return id if kinds[at] == "video" else -1 })


func _read_manual(game: Dictionary) -> void:
	_menu.notify("Opening the manual…")
	var count = await Core.task(Core.document_pages("manual", str(game.id)))
	if not count is int and not count is float or count <= 0:
		_menu.notify("This manual cannot be read")
		return
	_stop_video()
	_viewer.open({ "title": "%s: manual" % game.name, "count": int(count), "page": _document_page.bind("manual", str(game.id)) })


func _document_page(at: int, width: int, kind: String, id: String) -> String:
	var file = await Core.task(Core.document_page(kind, id, at, width))
	return file if file is String else ""


## Start → Magazines: every magazine, by folder; A opens it where the user left it.
func _magazine_rows() -> Array:
	var all = Core.magazines()
	var rows := []
	var folder := "-"
	for m: Dictionary in (all if all is Array else []):
		var page = m.get("page")
		rows.append({ "heading": (m.folder if m.folder != "" else "Magazines") if m.folder != folder else "",
			"label": m.title, "detail": "Page %d" % (int(page) + 1) if page != null else "Not opened yet",
			"run": _read_magazine.bind(m) })
		folder = m.folder
	if rows.is_empty():
		rows.append({ "label": "No magazines yet",
			"detail": "Put scanned magazines (PDF, CBZ, CBR or a folder of pictures) in /userdata/magazines" })
	return rows


func _read_magazine(m: Dictionary) -> void:
	_menu.notify("Opening %s…" % m.title)
	var count = await Core.task(Core.document_pages("magazine", m.id))
	if not count is int and not count is float or count <= 0:
		_menu.notify("This magazine cannot be read")
		return
	var page = m.get("page")
	_viewer.open({ "title": m.title, "count": int(count), "start": int(page) if page != null else 0,
		"page": _document_page.bind("magazine", m.id),
		"on_page": func(at: int) -> void: Core.set_magazine_page(m.id, at) })
	await _viewer.closed
	if _menu.showing() == "Magazines":
		_menu.refresh(_magazine_rows())


## Edit details → a picture: show it, turn a spine half round, remove it.
func _picture_rows(id: int, kind: String, label: String) -> Array:
	var name: String = Core.game(id).get("name", "")
	var rows := [{ "label": "Show it", "detail": "Full screen", "run": _show_media.bind(id, name, kind) }]
	if kind == "boxside":
		rows.append({ "label": "Turn half round", "detail": "When its title shows upside down",
			"run": func() -> void:
				_menu.notify("Turning…")
				var got = await Core.task(Core.turn_media(id, kind))
				if got is Dictionary and got.has("error"):
					_menu.notify("Could not: %s" % got.error)
					return
				_theme.forget_art(id)
				if screen == Screen.GAMES:
					_select_game(game_index, false)
				_menu.notify("Spine turned") })
	rows.append({ "label": "Remove and delete", "danger": true, "detail": "Off the game, its file deleted",
		"run": func() -> void: _menu.push("Delete its %s?" % label.to_lower(), [
			{ "label": "Keep it", "detail": "Nothing is deleted", "run": _menu.back },
			{ "label": "Delete for good", "danger": true, "detail": "%s's %s" % [name, label.to_lower()],
				"run": func() -> void:
					var got = await Core.task(Core.remove_media(id, kind))
					_menu.back()
					_menu.back()
					if got is Dictionary and got.has("error"):
						_menu.notify("Could not: %s" % got.error)
						return
					_theme.forget_art(id)
					_reload_games(id)
					_menu.refresh(_edit_rows(id))
					var problems: Array = got.get("problems", []) if got is Dictionary else []
					_menu.notify(" · ".join(problems) if not problems.is_empty() else "Deleted its %s" % label.to_lower()) },
		]) })
	return rows


## The details the admin can type, in order: field, label, how (for those it matters for).
const EDITABLE := [
	["name", "Name", ""], ["description", "Description", ""], ["developer", "Developer", ""],
	["publisher", "Publisher", ""], ["genre", "Genre", ""], ["players", "Players", ""],
	["releaseDate", "Release date", "YYYY, YYYY-MM or YYYY-MM-DD"], ["rating", "Rating", "From 0 to 100"],
]


func _edit_rows(id: int) -> Array:
	var g = Core.game(id)
	if not g is Dictionary:
		return [{ "label": "This game is gone" }]
	var rows := []
	for field: Array in EDITABLE:
		var value = g.get(field[0])
		var shown := ""
		if field[0] == "rating" and (value is float or value is int):
			shown = str(roundi(value * 100))
		elif value is String:
			shown = value
		rows.append({ "label": field[1], "detail": shown if shown != "" else (field[2] if field[2] != "" else "Empty"),
			"run": func() -> void:
				var typed = await _keyboard.ask("%s (%s)" % [field[1], field[2]] if field[2] != "" else field[1], shown)
				if not typed is String or typed.strip_edges() == shown:
					return
				var text: String = typed.strip_edges()
				if field[0] == "rating" and text != "":
					if not text.is_valid_float() or float(text) < 0 or float(text) > 100:
						_menu.notify("A rating is a number from 0 to 100")
						return
					text = str(float(text) / 100.0)
				_menu.notify("Saving…")
				var got = await Core.task(Core.edit_game(id, field[0], text))
				if got is Dictionary and got.has("error"):
					_menu.notify("Could not: %s" % got.error)
					return
				_menu.notify("%s saved" % field[1])
				_reload_games(id)
				if _menu.showing().begins_with("Edit "):
					_menu.refresh(_edit_rows(id)) })
	var pictures := _media_to_show(g.get("media", {})).filter(func(k: Array) -> bool: return k[0] != "video")
	for i in pictures.size():
		var kind: String = pictures[i][0]
		var label: String = pictures[i][1]
		rows.append({ "heading": "Pictures" if i == 0 else "", "label": label, "detail": "Show, turn or remove it",
			"run": func() -> void: _menu.push(label, _picture_rows(id, kind, label)) })
	return rows


## The list read again (after an edit), the same game selected.
func _reload_games(id: int) -> void:
	_forget_reads()
	if screen != Screen.GAMES:
		return
	var level: Dictionary = levels[-1]
	var page = Core.browse_filtered(view, level.path, 0, PAGE, level.get("filter", {}))
	if not page is Dictionary:
		return
	level.listing = page.listing
	games = level.listing.items
	var at := 0
	for i in games.size():
		if games[i].id == id:
			at = i
	_theme.show_games(games)
	_select_game(at, false)
	_read_rest(level)


# --- Scraping ------------------------------------------------------------------------------

## Scrapes `scope` in the background, its card at the top (JobCards) saying how it goes and, at
## the end, what it did. Then the games shown are read again with their new art.
func _scrape(scope: Dictionary) -> void:
	var got = await Core.task(Core.scrape(scope))
	if not got is Dictionary:
		return
	if got.has("error"):
		_menu.notify("Not scraped: %s" % got.error)
		return
	# How it went is on its card at the top (JobCards), as a run over systems'.
	if scope.kind == "game":
		_theme.forget_art(scope.id)
	if screen == Screen.GAMES and game_index >= 0 and game_index < games.size():
		var id: int = games[game_index].id
		_theme.forget_art(id)
		_reload_games(id)


func _in_collections(game_id: int) -> String:
	var mine := Core.collections_of(game_id)
	return "In " + ", ".join(mine) if not mine.is_empty() else "Put it in one of your lists"


## Asks a name and makes the collection, with `game_id` in it when there is one (not -1).
func _new_collection(game_id: int) -> void:
	var typed = await _keyboard.ask("New collection")
	if not typed is String or typed.strip_edges() == "":
		return
	var name: String = Core.create_collection(typed.strip_edges())
	if name == "":
		_menu.notify("Could not make that collection")
		return
	if game_id >= 0:
		Core.set_in_collection(name, game_id, true)
		_menu.refresh(_game_collection_rows(Core.game(game_id)))
	else:
		_menu.refresh(_collection_rows())
	_menu.notify("Made %s" % name)


func _delete_collection(name: String) -> void:
	var now := Time.get_ticks_msec()
	if _confirming != "delete " + name or now > _confirm_until:
		_confirming = "delete " + name
		_confirm_until = now + CONFIRM_MS
		_menu.notify("Press A again to delete %s" % name)
		return
	_confirming = ""
	if Core.delete_collection(name):
		_menu.back()
		_menu.refresh(_collection_rows())
		_menu.notify("Deleted %s" % name)


## Shows a collection's games: the collections view, at that collection.
func _open_collection(name: String) -> void:
	_menu.close()
	view = "collections"
	levels.clear()
	var root = Core.browse(view, PackedStringArray(), 0, PAGE)
	if root is Dictionary:
		for item: Dictionary in root.listing.get("items", []):
			if item.get("name") == name:
				levels.append({ "path": PackedStringArray(), "listing": root.listing, "index": 0 })
				if _go(PackedStringArray([item.id])):
					return
	_open_view(view)
	_menu.notify("%s has no game on this box" % name)


# --- Filtering a game list ----------------------------------------------------------------

## What a filter property is called, and the core's names for it in the filter and its options.
const FILTERS := [
	["Letter", "letter", "letters"],
	["Genre", "genre", "genres"],
	["Developer", "developer", "developers"],
	["Publisher", "publisher", "publishers"],
	["Region", "region", "regions"],
	["Year", "year", "years"],
	["Players", "players", "players"],
]


func _filter() -> Dictionary:
	return levels[-1].get("filter", {})


func _filter_summary() -> String:
	var f := _filter()
	if f.is_empty():
		return "Every game: narrow the list down"
	var bits: Array[String] = []
	if f.has("name"):
		bits.append("“%s”" % f.name)
	if f.get("favorites", false):
		bits.append("favourites")
	if f.has("games"):
		bits.append("one game's versions and siblings")
	for property in FILTERS:
		if f.has(property[1]):
			bits.append("%s %s" % [String(property[0]).to_lower(), f[property[1]]])
	return "Showing " + ", ".join(bits)


func _filter_rows() -> Array:
	var level: Dictionary = levels[-1]
	var f := _filter()
	var options = Core.filter_options(view, level.path, f)
	if not options is Dictionary:
		return []
	var rows := [
		{ "label": "Name contains: %s" % f.get("name", "any"),
			"detail": "Words in the game's name, typed with the keyboard", "run": _ask_name },
		{ "label": "Favourites only: %s" % ("on" if f.get("favorites", false) else "off"),
			"detail": "Only the games marked with a star",
			"run": func() -> void: _set_filter("favorites", not f.get("favorites", false)) },
	]
	for property in FILTERS:
		var choices: Array = options.get(property[2], [])
		if choices.is_empty() and not f.has(property[1]):
			continue
		var now = f.get(property[1])
		rows.append({ "label": "%s: %s" % [property[0], now if now != null else "any"],
			"detail": "%d to choose from" % choices.size(),
			"run": func() -> void: _menu.push(property[0], _choice_rows(property[1], choices)) })
	if not f.is_empty():
		rows.append({ "label": "Clear the filter", "detail": "Every game in the list again",
			"run": func() -> void: _apply_filter({}) })
	rows[0]["heading"] = "%d of %d games" % [options.total, options.all]
	return rows


func _ask_name() -> void:
	var typed = await _keyboard.ask("Name contains", _filter().get("name", ""))
	if typed is String:
		_set_filter("name", typed.strip_edges() if typed.strip_edges() != "" else null)


func _choice_rows(key: String, choices: Array) -> Array:
	var rows := [{ "label": "Any", "detail": "Not filtered by this",
		"run": func() -> void: _set_filter(key, null) }]
	for choice: Dictionary in choices:
		var value = int(choice.value) if key in ["year", "players"] else choice.value
		rows.append({ "label": choice.value, "detail": "%d games" % choice.count,
			"run": func() -> void: _set_filter(key, value) })
	return rows


func _set_filter(key: String, value) -> void:
	var f := _filter().duplicate()
	if value == null or (value is bool and not value):
		f.erase(key)
	else:
		f[key] = value
	_apply_filter(f)


## Shows the list again through `filter`. One that would leave nothing is not set.
func _apply_filter(filter: Dictionary) -> void:
	var level: Dictionary = levels[-1]
	var page = Core.browse_filtered(view, level.path, 0, PAGE, filter)
	if not page is Dictionary or page.listing.get("items", []).is_empty():
		_menu.notify("No game left with that")
		return
	level.listing = page.listing
	level.filter = filter
	level.index = 0
	games = level.listing.items
	_theme.show_games(games)
	_select_game(0, false)
	_read_rest(level)
	_show_hints()
	_menu.close()
	_menu.notify(_filter_summary())


func _toggle_favourite(game: Dictionary) -> void:
	_forget_reads()
	var on: bool = not game.get("favorite", false)
	if not Core.set_favorite(game.id, on):
		_menu.notify("Could not change the favourite")
		return
	game.favorite = on
	_theme.game_changed(game_index)
	_menu.refresh(_game_rows(game))
	_menu.notify("Added to favourites" if on else "Removed from favourites")


func _delete_game(game: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	if _confirming != "delete game %d" % game.id or now > _confirm_until:
		_confirming = "delete game %d" % game.id
		_confirm_until = now + CONFIRM_MS
		_menu.notify("Press A again to delete %s" % game.name)
		return
	_confirming = ""
	var error: String = Core.delete_game(game.id)
	if error != "":
		_menu.notify("Could not delete it: %s" % error)
		return
	_drop_game(game, "Deleted %s" % game.name)


## A game leaves the list shown (deleted, or off the user's list).
func _drop_game(game: Dictionary, message: String) -> void:
	_menu.close()
	_menu.notify(message)
	var at := games.find(game)
	if at >= 0:
		games.remove_at(at)
	if games.is_empty():
		_back()
	else:
		_select_game(mini(game_index, games.size() - 1), false)


## "Battery save and 3 save states, the latest on 2026-12-01".
func _saves_line(id: int) -> String:
	var saves = Core.saves(id)
	if not saves is Dictionary or (not saves.get("battery", false) and saves.get("states", 0) == 0):
		return "None yet"
	var bits: Array[String] = []
	if saves.battery:
		bits.append("battery save")
	if saves.states > 0:
		bits.append("%d save state%s" % [saves.states, "" if saves.states == 1 else "s"])
	var line := " and ".join(bits)
	line = line[0].to_upper() + line.substr(1)
	if saves.get("latest") is String:
		line += ", the latest on %s" % String(saves.latest).left(10)
	return line


func _game_details(id: int) -> void:
	var g = Core.game(id)
	if not g is Dictionary:
		return
	var lines: Array[String] = []
	var add := func(label: String, value) -> void:
		if value is String and value != "":
			lines.append("%s: %s" % [label, value])
		elif (value is int or value is float) and value > 0:
			lines.append("%s: %s" % [label, value])
	add.call("Released", g.get("releaseDate"))
	add.call("Developer", g.get("developer"))
	add.call("Publisher", g.get("publisher"))
	add.call("Genre", g.get("genre"))
	add.call("Players", g.get("players"))
	add.call("Region", g.get("region"))
	if g.get("rating") is float and g.rating > 0:
		lines.append("Rating: %d%%" % roundi(g.rating * 100))
	add.call("Played", g.get("playCount"))
	if g.get("gameTime", 0) > 0:
		lines.append("Time played: %dh %02dm" % [g.gameTime / 3600, (g.gameTime / 60) % 60])
	add.call("Last played", g.get("lastPlayed"))
	lines.append("Saves: %s" % _saves_line(id))
	add.call("File", g.get("path"))
	var text := "\n".join(lines)
	if g.get("description") is String and g.description != "":
		text += "\n\n" + g.description
	_menu.push_text("Details", text)


## Every second, what the music plays; a new song is shown for the seconds Start → Audio says.
## Nothing while a game runs (the music is paused for it).
func _watch_music() -> void:
	while is_inside_tree():
		await get_tree().create_timer(1.0).timeout
		if screen == Screen.PLAYING:
			continue
		var status = await Core.task(Core.music("status", {}))
		if not status is Dictionary or status.get("state") != "playing" or not status.get("title") is String:
			continue
		var song := "%s|%s|%s" % [status.title, status.get("artist"), status.get("track")]
		if song == _last_song:
			continue
		_last_song = song
		var shown = Core.setting("music.songSeconds")
		var seconds: float = float(shown) if shown is float or shown is int else 8.0
		if seconds <= 0:
			continue
		_song.text = "♪ " + MusicPage.now_playing(status)
		var tween := _song.create_tween()
		tween.tween_property(_song, "modulate:a", 1.0, 0.3)
		tween.tween_interval(seconds)
		tween.tween_property(_song, "modulate:a", 0.0, 0.6)


# --- The stage -------------------------------------------------------------------------------

## Pixels drawn at `light`: two thirds of 1080p, half the pixels to fill; the screen scales them up.
const LIGHT_HEIGHT := 720
## The most lines Forma draws: a bigger screen gets a 1080p frame, stretched (see `_fit_stage`).
const MAX_HEIGHT := 1080

## Everything is laid out for 1080p. At `light` the window draws 720p and the shell, scaled down
## by two thirds, keeps its 1080p layout; at the others the window draws the screen's pixels.
func _fit_stage() -> void:
	var window := get_window()
	var light := ThemeStore.quality() == "light"
	# Past 1080p (a 4K TV) drawn at 1080p and the finished frame stretched to the screen: at
	# 3840x2160 the Pi 5 took 50-70 ms a frame (15-20 fps) on every move, standing still too.
	var big := window.size.y > MAX_HEIGHT
	var mode := Window.CONTENT_SCALE_MODE_VIEWPORT if light or big else Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	var base := Vector2i(LIGHT_HEIGHT * 16 / 9, LIGHT_HEIGHT) if light else Vector2i(1920, 1080)
	if window.content_scale_mode != mode or window.content_scale_size != base:
		window.content_scale_mode = mode
		window.content_scale_size = base
	var k := LIGHT_HEIGHT / 1080.0 if light else 1.0
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	scale = Vector2(k, k)
	size = get_viewport_rect().size / k
	_place_boot()


## Forma's boot screen from Forma's first frame until its first screen is up: the boot picture
## itself, which forma-standalone keeps under the window (so the screen stays one picture from
## Batocera's boot to Forma's first screen, #321), or without one the screen drawn here. Opaque:
## Forma's backdrop, warm-up and theme start underneath it, out of sight.
func _boot_layer() -> Control:
	var image := Image.load_from_file(_splash_dir().path_join("forma.png")) \
			if FileAccess.file_exists(_splash_dir().path_join("forma.png")) else null
	if image and not image.is_empty():
		var picture := TextureRect.new()
		picture.texture = ImageTexture.create_from_image(image)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_SCALE
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return picture
	var screen := BootScreen.new()
	screen.build(get_viewport_rect().size, _boot_rows())
	return screen


## The boot screen over the whole window. The picture is drawn at the screen's size: stretched
## over the window, it is one screen pixel per pixel.
func _place_boot() -> void:
	if not is_instance_valid(_boot) or _boot.is_queued_for_deletion():
		return
	var cover := get_viewport_rect().size / scale.x
	_boot.position = Vector2.ZERO
	if _boot is BootScreen:
		if not _boot.size.is_equal_approx(cover):
			(_boot as BootScreen).lay_out(cover)
	else:
		_boot.size = cover


# --- A game's video ----------------------------------------------------------------------------

## The backdrop everywhere but `hole` (screen pixels); an empty one closes it.
func _set_hole(hole: Rect2) -> void:
	if not hole.has_area():
		_backdrop[0].position = Vector2.ZERO
		_backdrop[0].size = size
		for i in range(1, 4):
			_backdrop[i].size = Vector2.ZERO
		return
	hole = hole.intersection(Rect2(Vector2.ZERO, size))
	var end := hole.end
	var rects := [
		Rect2(0, 0, size.x, hole.position.y),
		Rect2(0, end.y, size.x, size.y - end.y),
		Rect2(0, hole.position.y, hole.position.x, hole.size.y),
		Rect2(end.x, hole.position.y, size.x - end.x, hole.size.y),
	]
	for i in 4:
		_backdrop[i].position = rects[i].position
		_backdrop[i].size = rects[i].size


## The selection moved to a game: what played stops, and after a rest its video plays where
## the theme wants it, unless the selection moved again, a menu opened or the screen changed.
## A video full screen (the screensaver's, the viewer's): Forma's backdrop opens all the way
## and nothing of the theme or the menus covers it.
func _see_through(on: bool) -> void:
	_set_hole(Rect2(Vector2.ZERO, size) if on else Rect2())
	_theme.visible = not on
	_menu.visible = not on


func _rest_on_game() -> void:
	_stop_video()
	var rest := _video_rest
	await get_tree().create_timer(_theme.video_wait()).timeout
	if rest != _video_rest or screen != Screen.GAMES or _menu.is_open() or games.is_empty():
		return
	var area := _theme.video_area()
	if not area.has_area():
		return
	_video_asked = true
	# The whole screen plays as the screensaver does: stretched to it, nothing cut (an area's
	# picture fills it cut to its shape, losing a 4:3 video's top and bottom on a 16:9 screen).
	var whole := area.position.is_zero_approx() and (area.size / size).is_equal_approx(Vector2.ONE)
	var got = await Core.task(Core.video_play(games[game_index].id,
		Rect2() if whole else Rect2(area.position / size, area.size / size), false))
	if rest != _video_rest or not got is Dictionary or not got.get("playing", false):
		return
	_video_on = true
	_set_hole(area)
	_theme.video_shown(true)


func _stop_video() -> void:
	_video_rest += 1
	if _video_on:
		_video_on = false
		_set_hole(Rect2())
		_theme.video_shown(false)
	if _video_asked:
		_video_asked = false
		Core.video_stop()


## Batocera's launcher (forma-standalone) waits for FORMA_READY_FILE, then for `<file>.up` to
## take its boot picture away: both once the first screen is drawn.
func _tell_ready() -> void:
	var file := OS.get_environment("FORMA_READY_FILE")
	if file == "":
		return
	await get_tree().process_frame
	await get_tree().process_frame
	FileAccess.open(file, FileAccess.WRITE)
	FileAccess.open(file + ".up", FileAccess.WRITE)


## Quits, telling Batocera's launcher first (`<FORMA_READY_FILE>.quit`): it starts
## EmulationStation once Forma has closed, and kills a Forma that does not finish closing.
func _switch_to_es() -> void:
	var file := OS.get_environment("FORMA_READY_FILE")
	if file != "":
		FileAccess.open(file + ".quit", FileAccess.WRITE)
	get_tree().quit()


## Who is playing, in the status: only where there is more than the admin to tell apart.
func _exit_tree() -> void:
	Avatars.forget()


func _show_user() -> void:
	var me := UsersPage.current()
	_status.set_user(me.get("name", "") if UsersPage.others() else "", Avatars.of(me) if UsersPage.others() else "")


## Another user entered: their games, from the top of the view.
func _entered(user: Dictionary) -> void:
	_menu.close()
	systems.clear()
	for s: Dictionary in Core.systems():
		systems[s.name] = s
	_open_view(view)
	_show_user()
	_menu.notify("%s is playing" % user.name)
	if user.get("admin", false) and _update_notice != "":
		_menu.notify(_update_notice, 6.0)
		_update_notice = ""


## A newer Batocera, said once to the admin (EmulationStation says so at its start too): asked
## once, after the first screen, in the background, when Batocera's "Check for updates" is not
## off. Quiet offline, off Batocera, and on any error. Not the admin in yet: said when they enter.
var _update_notice := ""


func _check_batocera_update() -> void:
	if OS.get_environment("FORMA_BENCH") == "1":
		return
	for setting: Dictionary in Core.system_settings():
		if setting.key == "updates.enabled" and setting.value == "0":
			return
	var check = await Core.task(Core.updates("check"))
	if not check is Dictionary or check.has("error") or not check.get("available", false):
		return
	print("forma: Batocera %s available (this box %s)" % [check.latest, check.current])
	var notice := "Batocera %s is available: Start → Batocera updates" % check.latest
	if UsersPage.current().get("admin", false):
		_menu.notify(notice, 6.0)
	else:
		_update_notice = notice


func _power(action: String) -> void:
	var now := Time.get_ticks_msec()
	if _confirming != action or now > _confirm_until:
		_confirming = action
		_confirm_until = now + CONFIRM_MS
		_menu.notify("Press A again to %s" % ("restart" if action == "restart" else "shut down"))
		return
	_confirming = ""
	var error: String = Core.power(action)
	if error != "":
		_menu.notify(error)


# --- A game running --------------------------------------------------------------------------

# While the emulator has the screen, nothing here reacts to the pad and nothing is drawn: the
# game gets the whole GPU. Drawing stops once the emulator's window has had time to open.
const STEP_ASIDE := 3.0


func _on_game_started(_game_id: int, name: String) -> void:
	screen = Screen.PLAYING
	_stop_video()
	_show_screen("")
	_status.visible = false
	_show_hints()
	_loading.text = "Starting %s…" % name
	_loading.visible = true
	await get_tree().create_timer(STEP_ASIDE).timeout
	if screen == Screen.PLAYING:
		RenderingServer.render_loop_enabled = false


func _on_game_ended(game_id: int, seconds: int, _exit_code: int, error: String) -> void:
	RenderingServer.render_loop_enabled = true
	_status.visible = true
	print("forma: game ended after %d s %s" % [seconds, error])
	_loading.visible = false
	_loading.text = "Forma"
	screen = Screen.GAMES
	_show_screen("games")
	_select_game(game_index, false)
	_show_hints()
	if _stale:
		_on_library_changed(PackedStringArray(["while playing"]))
	if error != "":
		_theme.show_message("The game did not start: %s" % error)
	elif seconds >= MIN_SESSION:
		_report_unlocks(game_id, int(Time.get_unix_time_from_system()) - seconds)


## Shorter than this, nothing could have been earned: RetroAchievements is not asked.
const MIN_SESSION := 10


## Asks RetroAchievements what the session earned, and shows it (the theme's way, or the card).
func _report_unlocks(game_id: int, since: int) -> void:
	var session = await Core.task(Core.ra("session", { "id": game_id, "since": since }))
	# Another game started meanwhile: its own end will ask.
	if screen == Screen.PLAYING or not session is Dictionary or session.get("unlocked", []).is_empty():
		if session is Dictionary and session.has("error"):
			print("forma: achievements after the game: %s" % session.error)
		return
	if not _theme.show_unlocks(session):
		_unlocks.show_session(session)


# --- Warming up ---------------------------------------------------------------------------

# The first time Godot draws a kind of thing it prepares it: a shader for a rounded panel, each
# letter of a font at each size. On the Pi that was a 135 ms pause at the first move. So every
# screen is drawn once behind the loading screen, with every letter at every size, before it goes.
func _warm_up() -> void:
	var started := Time.get_ticks_msec()
	_cover.visible = true
	# A level of groups and a list of games, like the ones about to be shown.
	var root = Core.browse(view, PackedStringArray(), 0, 60) if view != "" else null
	var groups: Array = root.listing.get("items", []) if root is Dictionary else []
	var some: Array = []
	for s: String in systems:
		some.append_array(Core.games(s, 0, 13))
		if not some.is_empty():
			break
	# Every letter at every size the menus use, drawn once.
	var letters: Array[Label] = []
	var text := ""
	for c in range(32, 127):
		text += char(c)
	text += "àáâãäçèéêëìíîïñòóôõöùúûüýÀÁÂÃÄÇÈÉÊËÍÓÔÕÖÚÜ·–—’"
	for size in [22, 26, 28, 30, 34, 40, 56]:
		var label := _label(size, TEXT)
		label.clip_text = false
		label.text = text
		add_child(label)
		move_child(label, 0)
		letters.append(label)
	await _theme.warm_up(groups, some)
	for i in 2:
		await get_tree().process_frame
	for label in letters:
		label.queue_free()
	_show_screen("")
	_cover.visible = false
	print("forma: warmed up in %d ms" % (Time.get_ticks_msec() - started))


# --- Order -----------------------------------------------------------------------------------

## How systems are listed (the core's `library.systemsOrder`), and the A-to-Z game lists
## (`library.gamesOrder`): the first of each is the default.
const SYSTEMS_ORDERS := [["maker", "By maker, then year"], ["year", "By year"], ["name", "By name"]]
const GAMES_ORDERS := [["name", "By name"], ["releaseDate", "By release date, oldest first"],
	["rating", "By rating, best first"], ["lastPlayed", "Last played first"],
	["playCount", "Most played first"]]
const ORDER_SETTINGS := { "Systems": ["library.systemsOrder", SYSTEMS_ORDERS],
	"Games": ["library.gamesOrder", GAMES_ORDERS] }


## The order chosen for `what` (`Systems` or `Games`): its value, the default where none is set.
func _order_of(what: String) -> String:
	var choices: Array = ORDER_SETTINGS[what][1]
	var set_to = Core.setting(ORDER_SETTINGS[what][0])
	for c: Array in choices:
		if c[0] == set_to:
			return c[0]
	return choices[0][0]


func _order_line() -> String:
	var bits := []
	for what: String in ORDER_SETTINGS:
		for c: Array in ORDER_SETTINGS[what][1]:
			if c[0] == _order_of(what):
				bits.append("%s %s" % [what, c[1].to_lower()])
	return " · ".join(bits)


## Each order's choices, the chosen one marked: choosing one lists everything again in it, the
## same system and game still selected. Lists with an order of their own (recently played…)
## keep it.
func _order_rows() -> Array:
	var out := []
	for what: String in ORDER_SETTINGS:
		var key: String = ORDER_SETTINGS[what][0]
		var choices: Array = ORDER_SETTINGS[what][1]
		for i in choices.size():
			var c: Array = choices[i]
			out.append({ "heading": what if i == 0 else "",
				"label": ("● " if c[0] == _order_of(what) else "") + c[1],
				"detail": "How systems are listed" if what == "Systems" else "How a system's games are listed",
				"run": func() -> void:
					Core.set_setting(key, null if i == 0 else c[0])
					_on_library_changed(PackedStringArray(["order"]))
					_menu.refresh(_order_rows()) })
	return out


# --- Themes ----------------------------------------------------------------------------------

func _quality_line() -> String:
	var set_to = Core.setting(ThemeStore.QUALITY_SETTING)
	return "Quality %s" % (set_to if set_to in ThemeStore.QUALITIES else "auto (%s)" % ThemeStore.auto_quality())


## Every theme (A opens its page: use it, remove it), then the quality level.
func _theme_rows() -> Array:
	var out := []
	for theme: Dictionary in ThemeStore.themes():
		var bits := [theme.get("version", "")]
		if theme.get("author", "") != "":
			bits.append(theme.author)
		if theme.get("description", "") != "":
			bits.append(theme.description)
		out.append({ "heading": "Themes" if out.is_empty() else "",
			"label": ("● " if theme.id == _theme_id else "") + theme.get("name", theme.id),
			"detail": " · ".join(bits.filter(func(b: String) -> bool: return b != "")),
			"run": func() -> void: _menu.push(theme.get("name", theme.id), _one_theme_rows(theme)) })
	out.append({ "label": "Get themes…", "detail": "From Forma's catalogue, each checked before it is installed",
		"run": func() -> void:
			_menu.notify("Asking the catalogue…")
			_menu.push("Get themes", await _addons.catalogue_rows("theme")) })
	out.append({ "label": "From a link…", "detail": "A theme anyone made, as an add-on package: you are asked first",
		"run": func() -> void: _menu.push("From a link", _addons.link_rows("theme")) })
	var level = Core.setting(ThemeStore.QUALITY_SETTING)
	var choices := [["auto", "Auto: %s for this box" % ThemeStore.auto_quality()],
		["light", "Light: least drawing, at 720p (Pi 4)"], ["normal", "Normal (Pi 5)"], ["full", "Full (a PC)"]]
	for i in choices.size():
		var c: Array = choices[i]
		var on: bool = c[0] == level or (c[0] == "auto" and not level in ThemeStore.QUALITIES)
		out.append({ "heading": "Quality" if i == 0 else "", "label": ("● " if on else "") + c[1],
			"detail": "How much a theme draws: less is smoother on a small box",
			"run": func() -> void:
				Core.set_setting(ThemeStore.QUALITY_SETTING, null if c[0] == "auto" else c[0])
				_theme.quality = ThemeStore.quality()
				_fit_stage()
				_reshow_theme()
				_menu.refresh(_theme_rows()) })
	return out


## Rows for a theme's settings (those Select offers on `list` alone, when it is given):
## a toggle flips in place, a choice opens its choices. `refresh` redraws the page after.
func _theme_setting_rows(theme_id: String, declared: Array, list: String, refresh: Callable) -> Array:
	var out := []
	var group := ""
	for one: Dictionary in declared:
		if list != "" and not list in one.get("select", []):
			continue
		var key: String = one.get("key", "")
		var stored := "theme.%s.%s" % [theme_id, key]
		var value = Core.setting(stored)
		if value == null:
			value = one.get("default")
		var row := { "label": one.get("label", key), "detail": one.get("description", "") }
		if list == "" and one.get("group", "") != group:
			group = one.get("group", "")
			row.heading = group
		if one.get("type") == "toggle":
			row.label = "%s: %s" % [row.label, "On" if value == true else "Off"]
			row.run = func() -> void:
				_set_theme_setting(theme_id, key, not (value == true))
				refresh.call()
		else:
			var shown := str(value)
			for choice: Dictionary in one.get("choices", []):
				if choice.get("value") == value:
					shown = choice.get("label", shown)
			row.label = "%s: %s" % [row.label, shown]
			row.run = func() -> void:
				var choices := []
				for choice: Dictionary in one.get("choices", []):
					choices.append({ "label": ("● " if choice.get("value") == value else "") + choice.get("label", ""),
						"run": func() -> void:
							_set_theme_setting(theme_id, key, choice.get("value"))
							_menu.back()
							refresh.call() })
				_menu.push(one.get("label", key), choices)
		out.append(row)
	return out


func _set_theme_setting(theme_id: String, key: String, value: Variant) -> void:
	Core.set_setting("theme.%s.%s" % [theme_id, key], value)
	if theme_id == _theme_id:
		_theme.setting_changed(key, value)
		_reshow_theme()


func _one_theme_rows(theme: Dictionary) -> Array:
	var out := [{ "label": "Use it", "detail": "In use now" if theme.id == _theme_id else "Browse with it from now on",
		"run": func() -> void:
			_menu.back()
			if theme.id == _theme_id:
				return
			if not _use_theme(theme):
				_menu.notify("%s could not start: see Forma's log" % theme.get("name", theme.id))
				return
			Core.set_setting(ThemeStore.THEME_SETTING, theme.id)
			await _theme.warm_up([], [])
			_reshow_theme()
			_menu.refresh(_theme_rows())
			_menu.notify("%s in use" % theme.get("name", theme.id)) }]
	if not theme.built_in:
		out.append({ "label": "Remove", "danger": true,
			"detail": "Takes it off the box. Press A twice",
			"run": func() -> void:
				var now := Time.get_ticks_msec()
				if _confirming != "theme " + theme.id or now > _confirm_until:
					_confirming = "theme " + theme.id
					_confirm_until = now + CONFIRM_MS
					_menu.notify("Press A again to remove %s" % theme.get("name", theme.id))
					return
				_confirming = ""
				if theme.id == _theme_id:
					_use_theme(ThemeStore.themes()[0])
					Core.set_setting(ThemeStore.THEME_SETTING, null)
					await _theme.warm_up([], [])
					_reshow_theme()
				var error: String = await ThemeStore.remove(theme)
				_menu.back()
				_menu.refresh(_theme_rows())
				_menu.notify("Could not remove it: %s" % error if error != "" else "%s removed" % theme.get("name", theme.id)) })
	var settings: Array = theme.get("settings", []) if theme.get("settings") is Array else []
	out.append_array(_theme_setting_rows(theme.id, settings, "", func() -> void:
		_menu.refresh(_one_theme_rows(theme))))
	return out


## The theme draws where the user is again: after a new theme or quality.
func _reshow_theme() -> void:
	if screen in [Screen.GROUPS, Screen.GAMES] and not levels.is_empty():
		_show_level()


## Puts theme `theme` in (from ThemeStore.themes()): behind Forma's menus, warmed up behind the
## loading cover, then showing where the user is. False when it cannot be made.
func _use_theme(theme: Dictionary) -> bool:
	var made := ThemeStore.instance(theme)
	if made == null:
		return false
	if _theme:
		_theme.queue_free()
	_theme = made
	_theme_id = theme.id
	_theme_info = theme
	_theme.id = theme.id
	_theme.declared = theme.get("settings", []) if theme.get("settings") is Array else []
	_theme.quality = ThemeStore.quality()
	_theme.systems = systems
	_status.corner = _theme.status_corner()
	_status.user_corner = _theme.user_corner()
	_status.user_shown = _theme.user_shown
	_status.theme_draws = _theme.show_status
	_status.ink_of = _theme.status_ink
	add_child(_theme)
	_status.redraw()
	move_child(_theme, 0)
	for rect in _backdrop:
		move_child(rect, 0)
	print("forma: theme %s %s at %s" % [theme.id, theme.get("version", ""), _theme.quality])
	return true


# --- Screens ------------------------------------------------------------------------------

## Starting: the boot layer is the loading screen, so no words over it (only an error).
func _show_loading() -> void:
	screen = Screen.LOADING
	_loading.visible = false


## Browses `id` from its root.
func _open_view(id: String) -> void:
	view = id
	levels.clear()
	_reads += 1
	_read.clear()
	if not _go(PackedStringArray()):
		_loading.visible = false
		screen = Screen.GROUPS
		_theme.show_groups([], "")
		_show_screen("groups")
		_theme.show_message("No games yet")


## Opens the level at `path`: groups in the carousel, games in the list. False when it is empty.
func _go(path: PackedStringArray) -> bool:
	var started := Time.get_ticks_usec()
	var page = _read.get(_read_key(path))
	if page == null:
		page = _read_listing(path)
	if not page is Dictionary:
		return false
	var listing: Dictionary = page.listing
	if listing.get("items", []).is_empty():
		return false
	print("forma: %s/%s: %d %s in %.1f ms" % [view, "/".join(path), listing.items.size(),
		listing.kind, (Time.get_ticks_usec() - started) / 1000.0])
	var trail: Array = page.get("trail", []).map(func(c: Dictionary) -> String: return c.label)
	levels.append({ "path": path, "listing": listing, "index": 0, "trail": trail })
	_show_level()
	return true


func _show_level() -> void:
	_step_turn += 1
	_step_pending = {}
	var level: Dictionary = levels[-1]
	_loading.visible = false
	_theme.show_path(levels.slice(0, -1).map(func(l: Dictionary) -> Dictionary:
		return { "items": l.listing.items, "groupBy": l.listing.get("groupBy", ""), "index": l.index }))
	_theme.show_trail(level.get("trail", []))
	if level.listing.kind == "games":
		screen = Screen.GAMES
		games = level.listing.items
		_theme.show_games(games)
		_show_screen("games")
		_select_game(level.index, false)
		_read_rest(level)
	else:
		screen = Screen.GROUPS
		_stop_video()
		_theme.show_groups(level.listing.items, level.listing.get("groupBy", ""))
		_show_screen("groups")
		_select_group(level.index, false)
	_show_hints()
	_read_ahead()


## What the buttons do here, for the theme to show (or Forma's bar, if it does not).
func _show_hints() -> void:
	var list := []
	var in_games := screen == Screen.GAMES
	if in_games:
		list = [{ "button": "pad:v", "label": "Game" }, { "button": "A", "label": "Play" }]
		if _theme.turns():
			list.append({ "button": "pad:h", "label": "Turn" })
		elif _opened_by_down():
			list.append({ "button": "pad:h", "label": "Switch" })
		list.append({ "button": "Y", "label": "Favourite" })
	elif screen == Screen.GROUPS and _groups_down():
		list = [{ "button": "pad:v", "label": "Browse" }, { "button": "pad:h", "label": "Switch" }, { "button": "A", "label": "Open" }]
	elif screen == Screen.GROUPS:
		list = [{ "button": "pad:h", "label": "Browse" }, { "button": "A", "label": "Open" }]
	else:
		if _same_hints([]):
			return
		_hints.visible = false
		_theme.show_hints([])
		return
	if _top_steps() and levels.size() > 1:
		list.append({ "button": "LB RB", "label": "Category" })
	if in_games and not _filter().is_empty():
		list.append({ "button": "B", "label": "All" })
	elif levels.size() > 1:
		list.append({ "button": "B", "label": "Back" })
	if in_games:
		list.append({ "button": "Select", "label": "Options" })
	list.append({ "button": "Start", "label": "Menu" })
	if _same_hints(list):
		return
	var drawn: bool = _theme.show_hints(list)
	_hints.visible = not drawn and not _screensaver.active
	_hints_shown = not drawn
	if not drawn:
		_hints.show_hints(list)


## The hints last drawn, and by which theme: drawing them costs a few milliseconds (a Pi 5 at
## light: 3–6 ms), and stepping from one list to the next shows the same ones again.
var _hints_drawn := []
var _hints_theme: Object = null


## Whether `list` is what shows already; if not, it is what will.
func _same_hints(list: Array) -> bool:
	if list == _hints_drawn and is_same(_hints_theme, _theme):
		return true
	_hints_drawn = list
	_hints_theme = _theme
	return false


## Back: up a level.
func _back() -> void:
	if screen == Screen.GAMES and not _filter().is_empty():
		_apply_filter({})
		return
	if levels.size() > 1:
		levels.pop_back()
		_show_level()


## The system shown, for the screensaver's "Selected system": the selected game's, or the
## selected group's when the groups are systems; else none.
func _shown_system() -> String:
	if screen == Screen.GAMES and not games.is_empty():
		return games[game_index].system
	var level: Dictionary = levels[-1] if not levels.is_empty() else {}
	if screen == Screen.GROUPS and level.listing.get("groupBy", "") == "system":
		var items: Array = level.listing.items
		var at: int = level.get("index", 0)
		if at < items.size():
			return items[at].get("key", "")
	return ""


func _select_group(index: int, animate := true) -> void:
	var level: Dictionary = levels[-1]
	level.index = clampi(index, 0, level.listing.items.size() - 1)
	_theme.select_group(level.index, animate)
	if not _groups_down() and _theme.previews(level.listing.get("groupBy", "")):
		_preview(_child_path(level))


## The path of the selected group of `level`.
func _child_path(level: Dictionary) -> PackedStringArray:
	var item: Dictionary = level.listing.items[level.index]
	var path: PackedStringArray = level.path.duplicate()
	path.append(item.key if item.has("key") else item.id)
	return path


## Listings read for the theme's previews, by view and path: moving back and forth reads each
## once, and opening a group takes what its preview read. Dropped when anything may have changed
## them (the library, a favourite, an edit, a menu).
var _read := {}
## Counts the times `_read` was dropped: a read that began before is not kept.
var _reads := 0
var _preview_turn := 0
## A group's preview not read yet is read once the selection rests this long: holding a
## direction reads nothing on the way.
const PREVIEW_AFTER := 0.15


## What is in the group at `path`, for the theme: at once if read already, else when the
## selection rests on it (none meanwhile).
func _preview(path: PackedStringArray) -> void:
	_preview_turn += 1
	var key := _read_key(path)
	if _read.has(key):
		_show_preview(_read[key])
		return
	_theme.show_preview([], "")
	var turn := _preview_turn
	get_tree().create_timer(PREVIEW_AFTER).timeout.connect(func() -> void:
		if turn != _preview_turn:
			return
		var page = await _read_later(path)
		# Still on that group, not opened meanwhile.
		if turn == _preview_turn and screen == Screen.GROUPS and not _groups_down() \
				and _child_path(levels[-1]) == path:
			_show_preview(page))


func _show_preview(page: Variant) -> void:
	var inside: Dictionary = page.listing if page is Dictionary else {}
	_theme.show_preview(inside.get("items", []), inside.get("kind", ""))


func _read_key(path: PackedStringArray) -> String:
	return view + "/" + "/".join(path)


## A games list longer than a page: the rest is read after the first page shows, a page at a
## time (on the reader thread; a filtered one on the main thread), and given to the theme once
## it is all there. Before, only the first page ever showed (PlayStation stopped at F).
const REST_PAGE := 1000


func _read_rest(level: Dictionary) -> void:
	var items: Array = level.listing.get("items", [])
	# Once a list: what is being read is that list's rest.
	if is_same(level.get("reading_rest"), items) or items.size() >= int(level.listing.get("total", 0)):
		return
	level.reading_rest = items
	var at_view := view
	var filter: Dictionary = level.get("filter", {})
	while items.size() < int(level.listing.get("total", 0)):
		var page: Variant = null
		var id: int = Core.browse_later(view, level.path, items.size(), REST_PAGE) if filter.is_empty() else -1
		if id >= 0:
			page = await Core.task(id)
		else:
			page = Core.browse_filtered(view, level.path, items.size(), REST_PAGE, filter)
		# Read again meanwhile (an edit, a filter, another view): that one reads its own rest.
		if view != at_view or not is_same(level.listing.get("items"), items) or not page is Dictionary:
			if is_same(level.get("reading_rest"), items):
				level.erase("reading_rest")
			return
		var more: Array = page.listing.get("items", [])
		if more.is_empty():
			break
		items.append_array(more)
	level.erase("reading_rest")
	if screen == Screen.GAMES and not levels.is_empty() and is_same(levels[-1], level):
		_theme.show_games(games)
		_select_game(game_index, false)


## The listing at `path`, kept for the next preview or opening of it.
func _read_listing(path: PackedStringArray) -> Variant:
	var page = Core.browse(view, path, 0, PAGE)
	if page is Dictionary:
		_read[_read_key(path)] = page
	return page


## [`_read_listing`] read on the core's reader thread: the main thread waits for nothing. Kept
## only if nothing was dropped meanwhile (the library changed, another view).
func _read_later(path: PackedStringArray) -> Variant:
	var key := _read_key(path)
	if _read.has(key):
		return _read[key]
	var id: int = Core.browse_later(view, path, 0, PAGE)
	if id < 0:
		return _read_listing(path)
	var reads := _reads
	var page = await Core.task(id)
	if page is Dictionary and reads == _reads and not _read.has(key):
		_read[key] = page
	return _read.get(key, page)


## What was read for previews may be out of date: it goes, and is read ahead again.
func _forget_reads() -> void:
	_reads += 1
	_read.clear()
	_read_ahead()


## What the groups shown hold, read ahead one at a time, nearest each level's selection first,
## up to this many a level: previews, opening a group and stepping to the next from its list
## then read nothing. The nearest few are read at once; the rest while nobody presses anything.
const READ_AHEAD := 16
var _reading_ahead := 0


func _read_ahead() -> void:
	_reading_ahead += 1
	var turn := _reading_ahead
	var at_view := view
	# What may open next: the groups of every level shown, the deepest first (left and right
	# from a list step its groups), each level's nearest its selection first.
	var paths: Array[PackedStringArray] = []
	# The first of these (the deepest level's selection and its neighbours, what a step opens
	# next) are read at once, even while keys are pressed: on the reader thread that costs the
	# main thread only the conversion.
	var now := -1
	for d in range(levels.size() - 1, -1, -1):
		var level: Dictionary = levels[d]
		if level.listing.get("kind", "") == "games":
			continue
		var order := range(level.listing.items.size())
		order.sort_custom(func(a: int, b: int) -> bool: return absi(a - level.index) < absi(b - level.index))
		if now < 0:
			now = paths.size() + mini(3, order.size())
		for i: int in order.slice(0, READ_AHEAD):
			var path: PackedStringArray = level.path.duplicate()
			var item: Dictionary = level.listing.items[i]
			path.append(item.key if item.has("key") else item.id)
			paths.append(path)
	for n in paths.size():
		var path := paths[n]
		if _read.has(_read_key(path)):
			continue
		# Past the neighbours, between presses only; and only while nothing has moved since.
		while (n >= now and Time.get_ticks_msec() < _awake_until) or screen == Screen.PLAYING:
			await get_tree().create_timer(0.5).timeout
		if turn != _reading_ahead or view != at_view:
			return
		await _read_later(path)


## Up on the first row of what down opened (a list under groups that run across): back to them.
func _up_closes() -> bool:
	return _opened_by_down() and levels[-1].index == 0


## Whether what shows hangs under groups that run across and open with down: then the list
## is theirs to step through too, left and right going to the next group's.
func _opened_by_down() -> bool:
	if levels.size() < 2:
		return false
	var parent: Dictionary = levels[-2]
	var parent_down := levels.size() > 2 and _theme.groups_down(parent.listing.get("groupBy", ""))
	return not parent_down and _theme.down_opens(parent.listing.get("groupBy", ""))


## Whether LB and RB step the view's top level here (FormaTheme.steps_top).
func _top_steps() -> bool:
	return not levels.is_empty() and _theme.steps_top(levels[0].listing.get("groupBy", ""))


## LB or RB: the top level steps to its next group and opens it, from anywhere under it.
func _step_top(direction: int) -> void:
	var top: Dictionary = levels[0]
	var to := clampi(top.index + direction, 0, top.listing.items.size() - 1)
	if to == top.index:
		return
	var kept := levels.duplicate()
	var was: int = top.index
	levels.resize(1)
	top.index = to
	var item: Dictionary = top.listing.items[to]
	if not _go(PackedStringArray([item.key if item.has("key") else item.id])):
		top.index = was
		levels = kept
		_menu.notify("Nothing in %s" % FormaTheme.item_name(item))


## Whether the groups showing run down (FormaTheme.groups_down): only below another level.
func _groups_down() -> bool:
	return levels.size() > 1 and _theme.groups_down(levels[-1].listing.get("groupBy", ""))


## Left or right on groups that run down: the level above steps to its next group and opens it
## (another kind's systems), as backing out, moving and opening again would.
func _step_parent(direction: int) -> void:
	var parent: Dictionary = levels[-2]
	var from: int = _step_pending.to if is_same(_step_pending.get("parent"), parent) else parent.index
	var to := clampi(from + direction, 0, parent.listing.items.size() - 1)
	if to == from:
		return
	var item: Dictionary = parent.listing.items[to]
	var path: PackedStringArray = parent.path.duplicate()
	path.append(item.key if item.has("key") else item.id)
	_step_pending = { "parent": parent, "to": to }
	if not await _await_read(path):
		return
	var showing: Dictionary = levels.pop_back()
	var was: int = parent.index
	parent.index = to
	# One that cannot be opened (nothing in it): what shows stays, and says so.
	if not _go(path):
		parent.index = was
		levels.append(showing)
		_menu.notify("Nothing in %s" % FormaTheme.item_name(item))


## A step waiting for its listing (`_await_read`): the parent level and where it goes. Steps
## pressed meanwhile go on from there, so none is lost; showing any level clears it.
var _step_pending := {}
var _step_turn := 0


## Waits, on the core's reader thread, for the listing at `path` when it is not read yet, so a
## step never reads on the main thread. False when another step or move came meanwhile: that
## one wins.
func _await_read(path: PackedStringArray) -> bool:
	if _read.has(_read_key(path)):
		return true
	_step_turn += 1
	var turn := _step_turn
	var at: Dictionary = levels[-1]
	await _read_later(path)
	return turn == _step_turn and not levels.is_empty() and is_same(levels[-1], at)


func _open_group() -> void:
	var level: Dictionary = levels[-1]
	var item: Dictionary = level.listing.items[level.index]
	var path: PackedStringArray = level.path.duplicate()
	path.append(item.key if item.has("key") else item.id)
	if not _go(path):
		_menu.notify("Nothing in %s" % FormaTheme.item_name(item))


func _select_game(index: int, animate := true) -> void:
	game_index = clampi(index, 0, games.size() - 1)
	if not levels.is_empty() and screen == Screen.GAMES:
		levels[-1].index = game_index
	_theme.select_game(game_index, animate)
	_rest_on_game()


# --- Bench: FORMA_BENCH=1 walks the UI by itself and prints frame times, the measure #322 and
# #316 judge by. FORMA_SHOTS=<dir> also saves a screenshot of each screen. ------------------

func _bench() -> void:
	var shots := OS.get_environment("FORMA_SHOTS")
	await _settle()
	# The start's view is the theme's (Plain: kinds, then systems); the walk below is the
	# Systems view's.
	print("forma bench: opened on %s, %d groups" % [view, levels[-1].listing.items.size()])
	# A kind opened (down, where the theme opens with it): where the theme runs its systems down,
	# right goes on to the next kind's.
	_press("ui_down" if _theme.down_opens(levels[-1].listing.get("groupBy", "")) else "ui_accept")
	await _settle()
	var opened := " › ".join(levels[-1].get("trail", []))
	_shot(shots, "kind")
	_press("ui_accept")
	await _settle()
	_shot(shots, "kind-games")
	_press("ui_cancel")
	await _settle()
	_press("ui_down")
	_press("ui_right")
	await _settle()
	print("forma bench: kind %s, its groups down %s, right → %s" % [opened, _groups_down(), " › ".join(levels[-1].get("trail", []))])
	_press("ui_cancel")
	await _settle()
	_open_view("systems")
	await _settle()
	_shot(shots, "systems")
	if shots != "":
		# Start's menu, then its Views page: nothing there acts until a view is chosen.
		_press("forma_start")
		await _settle()
		_shot(shots, "menu")
		_press("ui_accept")
		await _settle()
		_shot(shots, "views")
		_press("ui_cancel")
		_press("ui_cancel")
		await _settle()
	await _settle()
	_frame_times.clear()
	for i in 12:
		_press("ui_right" if i < 8 else "ui_left")
		await get_tree().create_timer(0.15).timeout
	var carousel := _stats()
	_press("ui_accept")
	await _settle()
	_shot(shots, "games")
	await _settle()
	_frame_times.clear()
	for i in 40:
		_press("ui_down")
		await get_tree().create_timer(0.08).timeout
	var list := _stats()
	# Steps that write (a favourite, a collection) only on the test library: never the user's.
	var test_library := OS.get_environment("FORMA_LAUNCHER") == "mock"
	# Select on a game: favourite on and off again, then its details.
	_press("forma_select")
	await _settle()
	if test_library:
		_menu.choose("Add to favourites")
		await _settle()
		_menu.choose("Remove from favourites")
		await _settle()
	_menu.choose("Details")
	await _settle()
	_shot(shots, "details")
	_menu.close()
	await _settle()
	print("forma bench: select menu ok, favourite %s" % games[game_index].get("favorite"))
	if test_library:
		var game: Dictionary = games[game_index]
		var same = await Core.task(Core.same_game(game.id))
		var before: String = game.get("developer", "") if game.get("developer") is String else ""
		var edited = await Core.task(Core.edit_game(game.id, "developer", "Bench Dev"))
		_reload_games(game.id)
		var after = Core.game(game.id).get("developer")
		await Core.task(Core.edit_game(game.id, "developer", before))
		var pictured: Dictionary = game
		for each: Dictionary in games:
			var found = Core.game(each.id)
			if found is Dictionary and not _media_to_show(found.get("media", {})).is_empty():
				pictured = each
				break
		var pictures: Array = _edit_rows(pictured.id).filter(func(r: Dictionary) -> bool: return r.get("detail", "") == "Show, turn or remove it")
		_show_media(pictured.id, pictured.name, "")
		await get_tree().create_timer(0.5).timeout
		var viewer_open := _viewer.is_open()
		var viewer_status := _viewer._status.text
		_viewer.close()
		var manual_pages = await Core.task(Core.document_pages("manual", str(game.id)))
		print("forma bench: viewer: %d pictures to edit, open %s (%s), magazines %d rows, manual %s" % [
			pictures.size(), viewer_open, viewer_status, _magazine_rows().size(), manual_pages])
		print("forma bench: game page: same game %s, edit %s → developer %s, edit rows %d" % [
			same, edited, after, _edit_rows(game.id).size()])
	print("forma bench: saves %s, random game id %d" % [_saves_line(games[game_index].id), Core.random_game("")])
	print("forma bench: bios: %s; %d systems listed" % [_bios_summary(), _bios_rows().size()])
	var system_rows := _system_settings.rows()
	_menu.open("System settings", system_rows)
	await _settle()
	_shot(shots, "settings")
	_menu.close()
	await _settle()
	var info = Core.system_info()
	print("forma bench: system settings %d rows, about %d lines" % [system_rows.size(), info.size() if info is Array else 0])
	_open_options("", -1, "Emulator options")
	await _settle()
	_shot(shots, "options")
	var option_rows: int = _menu._pages[-1].rows.size()
	_menu.close()
	_open_options(games[game_index].get("system", ""), -1, "System")
	await _settle()
	_shot(shots, "system-options")
	print("forma bench: menu shown after close and open: %s" % _menu.visible)
	print("forma bench: emulator options %d rows; %s: %d rows, first %s" % [option_rows,
		games[game_index].get("system", ""), _menu._pages[-1].rows.size(), _menu._pages[-1].rows[0].detail])
	_menu.close()
	await _settle()
	_menu.open("RetroAchievements", AchievementsPage.new(_menu, _keyboard).rows())
	await _settle()
	_shot(shots, "achievements")
	print("forma bench: achievements %d rows, first %s" % [_menu._pages[-1].rows.size(), _menu._pages[-1].rows[0].label])
	_menu.close()
	await _settle()
	var netplay := NetplayPage.new(_menu, _keyboard)
	_menu.open("Netplay", netplay.rows())
	await _settle()
	_shot(shots, "netplay")
	var lobby = await Core.task(Core.netplay_lobby(false))
	var joinable := 0
	if lobby is Dictionary and lobby.has("data"):
		for room: Dictionary in lobby.data:
			if netplay._blocker(room) == "":
				joinable += 1
	print("forma bench: netplay %d rows; lobby %s rooms, %d joinable here" % [_menu._pages[-1].rows.size(),
		lobby.data.size() if lobby is Dictionary and lobby.has("data") else lobby, joinable])
	_menu.close()
	await _settle()
	# Controllers: Bluetooth's status comes from a task; off Batocera it answers an error.
	_menu.open("Controllers", await ControllersPage.new(_menu).rows())
	await _settle()
	_shot(shots, "controllers")
	var bt = await Core.task(Core.bluetooth("status", ""))
	print("forma bench: controllers %d rows, %d pads; bluetooth %s" % [_menu._pages[-1].rows.size(),
		Core.controllers().size(), bt.error if bt is Dictionary and bt.has("error") \
			else "%s, %d paired" % ["on" if bt.enabled else "off", bt.devices.size()]])
	_menu.close()
	await _settle()
	_menu.open("Network", await NetworkPage.new(_menu, _keyboard).rows())
	await _settle()
	_shot(shots, "network")
	print("forma bench: network %d rows, first %s · %s" % [_menu._pages[-1].rows.size(),
		_menu._pages[-1].rows[0].label, _menu._pages[-1].rows[0].get("detail", "")])
	var themes := ThemeStore.themes()
	print("forma bench: themes %s; in use %s at %s; %d rows" % [", ".join(themes.map(func(t: Dictionary) -> String: return t.id)),
		_theme_id, _theme.quality, _theme_rows().size()])
	var saver := _screensaver.rows(_menu)
	Core.set_setting("screensaver", { "type": "slideshow", "after": 0 })
	_screensaver.start()
	await get_tree().create_timer(1.0).timeout
	print("forma bench: screensaver %d rows, active %s, %d games, picture %s, covers %s" % [saver.size(),
		_screensaver.active, _screensaver._games.size(), _screensaver._pictures[_screensaver._front].texture != null,
		_screensaver.size == size])
	_screensaver.stop()
	Core.set_setting("screensaver", null)
	var update_rows := await _updates.rows()
	print("forma bench: updates %d rows, first %s · %s" % [update_rows.size(), update_rows[0].label, update_rows[0].get("detail", "")])
	var store_rows := await _store.rows()
	print("forma bench: store %s" % ", ".join(store_rows.map(func(r: Dictionary) -> String:
		return "%s (%s)" % [r.label, r.get("detail", "")])))
	for kind: Array in StorePage.KINDS:
		var inside := await _store._kind_rows(kind)
		print("forma bench: store %s: %d rows, first %s" % [kind[0], inside.size(), inside[0].label])
	if OS.has_environment("FORMA_BATOCERA_STORE"):
		var everything := await _downloads._category("All", func(_p: Dictionary) -> bool: return true)
		var installed = await Core.task(Core.downloads("install", "atari2600-amoeba-jump"), func(m: String) -> void:
			print("forma bench: downloads install says %s" % m))
		var broken = await Core.task(Core.downloads("install", "-rf"))
		print("forma bench: downloads %d packages, first %s · %s; install %s; bad name %s" % [everything.size(),
			everything[0].label, everything[0].detail, installed, broken])
	var scraper_rows := _scraper.rows()
	var scraper_settings: Dictionary = Core.scraper("settings", {})
	var sources: Array = scraper_settings.sources.map(func(x: Dictionary) -> Dictionary: return { "id": x.id, "enabled": x.enabled })
	print("forma bench: scraper %d rows (%s · %s), %d sources, profile %d rows, accounts %d rows, scrape %d rows" % [
		scraper_rows.size(), scraper_rows[0].label, scraper_rows[0].get("detail", ""), sources.size(),
		_scraper._profile_rows().size(), _scraper._accounts_rows().size(), _scraper._scrape_rows().size()])
	if test_library:
		# Offline: every source off, so a run finds nobody to ask, and says so.
		Core.scraper("configure", { "sources": sources.map(func(x: Dictionary) -> Dictionary: return { "id": x.id, "enabled": false }) })
		var ran = await Core.task(Core.scrape({ "kind": "game", "id": games[game_index].id }))
		var again = await Core.task(Core.scrape({ "kind": "nothing" }))
		await _pick.open(games[game_index])
		var picking: Array = _menu._pages[-1].rows if _menu.is_open() else []
		var asked_first := _menu.showing() if _menu.is_open() else ""
		_pick._text["developer"] = "Bench"
		var stays := _pick._leave()
		var asks := _menu.showing()
		_menu.close()
		Core.scraper("configure", { "sources": sources })
		print("forma bench: pick page %s, %d rows (%s · %s); leaving with a change: goes %s, asks %s" % [asked_first, picking.size(),
			picking[0].label if not picking.is_empty() else "", picking[0].get("detail", "") if not picking.is_empty() else "", stays, asks])
		print("forma bench: scrape with no sources: %s; bad scope: %s" % [ScraperPage.summary(ran), again.get("error", "")])
		# The job cards: one running, one waiting, then the first ended (its card stays a moment).
		_jobs.show_jobs([{ "id": 901, "kind": "scrape", "title": "Scraping NES", "running": true, "done": 3, "total": 12, "current": "Duck Hunt", "ended": null },
			{ "id": 902, "kind": "identify", "title": "Identifying Mega Drive", "running": false, "done": 0, "total": 0, "current": null, "ended": null }])
		var running: String = (_jobs.get_child(0).find_child("Count", true, false) as Label).text
		var waiting: String = (_jobs.get_child(1).find_child("Count", true, false) as Label).text
		var cards := _jobs.get_child_count()
		_jobs.show_jobs([{ "id": 901, "kind": "scrape", "title": "Scraping done", "running": false, "done": 12, "total": 12, "current": null, "ended": "12 found" }])
		print("forma bench: job cards %d (%s; %s), then %d: %s" % [cards, running, waiting, _jobs.get_child_count(),
			(_jobs.get_child(0).find_child("Current", true, false) as Label).text])
	var audio := await MusicPage.new(_menu, _keyboard).rows()
	print("forma bench: audio %d rows, first %s · %s" % [audio.size(), audio[0].label, audio[0].get("detail", "")])
	var shop := await _addons.catalogue_rows("")
	var session := { "gameId": 1, "points": 15, "game": { "title": "Bench Game", "icon": null, "earned": 3,
		"achievementCount": 10, "completion": 0.3 }, "unlocked": [] }
	for i in 5:
		session.unlocked.append({ "title": "Unlock %d" % i, "description": "Did a thing", "points": 3, "badge": null })
	_unlocks.show_session(session)
	await get_tree().process_frame
	var profile := await AchievementsPage.new(_menu, _keyboard).profile_rows()
	print("forma bench: unlocks card shown %s, %d×%d, %d rows; progress %s; profile: %s · %s" % [_unlocks.visible,
		_unlocks.size.x, _unlocks.size.y, _unlocks.get_child(0).get_child_count() if _unlocks.get_child_count() > 0 else 0,
		Core.ra_progress(games[game_index].id) if not games.is_empty() else null, profile[0].label, profile[0].get("detail", "")])
	var addon_rows := await _store._installed_rows()
	print("forma bench: add-ons %d rows, first %s · %s" % [addon_rows.size(), addon_rows[0].label, addon_rows[0].get("detail", "")])
	if test_library:
		# A theme add-on, made here: a pack holding a theme.json that runs Plain's script.
		var addon_dir := OS.get_environment("FORMA_USERDATA").path_join("system/forma/addons/bench-theme")
		DirAccess.make_dir_recursive_absolute(addon_dir)
		var meta := OS.get_user_data_dir().path_join("bench-theme.json")
		FileAccess.open(meta, FileAccess.WRITE).store_string(JSON.stringify({ "name": "Bench", "main": "res://themes/plain/plain.gd" }))
		var packer := PCKPacker.new()
		packer.pck_start(addon_dir.path_join("theme.pck"))
		packer.add_file("res://themes/bench-theme/theme.json", meta)
		packer.flush()
		FileAccess.open(addon_dir.path_join("addon.json"), FileAccess.WRITE).store_string(JSON.stringify({
			"id": "bench-theme", "name": "Bench theme", "version": "1.0.0", "category": "theme",
			"theme": { "pack": "theme.pck", "contract": 1 } }))
		var listed: Array = ThemeStore.themes().map(func(t: Dictionary) -> String: return "%s %s" % [t.id, t.get("version", "")])
		var added := await _store._installed_rows()
		Core.addon_change("enable", { "id": "bench-theme", "on": false })
		var off := ThemeStore.themes().size()
		Core.addon_change("enable", { "id": "bench-theme", "on": true })
		print("forma bench: theme add-on: themes %s; add-ons first %s · %s (%s); off leaves %d" % [", ".join(listed),
			added[0].get("heading", ""), added[0].label, added[0].get("detail", ""), off])
	print("forma bench: catalogue %d rows, first %s · %s" % [shop.size(), shop[0].label, shop[0].get("detail", "")])
	if test_library:
		# Each installed theme in turn, drawing where the user is, then Plain again.
		for theme: Dictionary in themes.slice(1):
			var used := _use_theme(theme)
			await _theme.warm_up([], [])
			_reshow_theme()
			await _settle()
			print("forma bench: theme %s used %s, now %s" % [theme.id, used, _theme_id])
		_use_theme(themes[0])
		await _theme.warm_up([], [])
		_reshow_theme()
	var users := UsersPage.new(_menu, _keyboard, _picker)
	print("forma bench: users: %s in, manage %d rows" % [UsersPage.current().name, users.manage_rows().size()])
	if test_library:
		var admin_rows := _start_rows().size()
		var added: String = Core.manage_user("add", -1, "Bench")
		var bench_id := -1
		for u: Dictionary in Core.users().users:
			if u.name == "Bench":
				bench_id = u.id
		var entered: String = Core.user_enter(bench_id, "")
		var system: String = games[game_index].get("system", "")
		var off := Core.set_listed(games[game_index].id, false)
		var unlisted: int = Core.unlisted(system).size()
		var user_rows := _start_rows()
		var refused: bool = Core.create_collection("Not theirs") == "" \
			and _collection_rows().all(func(r: Dictionary) -> bool: return r.label != "New collection")
		print("forma bench: users: collections refused to a user %s" % refused)
		var put_back := Core.set_listed(games[game_index].id, true)
		var back: String = Core.user_enter(1, "")
		var removed: String = Core.manage_user("remove", bench_id, "")
		print("forma bench: users: add '%s', enter '%s' as %s; off list %s, %d unlisted, back %s; Start %d rows → %d (%s); admin '%s' %s, remove '%s', %d left" % [
			added, entered, "Bench", off, unlisted, put_back, admin_rows, user_rows.size(),
			", ".join(user_rows.map(func(r: Dictionary) -> String: return r.label)),
			back, UsersPage.current().name, removed, Core.users().users.size()])
	if test_library:
		Core.set_setting("bench.check", { "a": 1 })
		var back = Core.setting("bench.check")
		Core.set_setting("bench.check", null)
		print("forma bench: setting round trip %s, then %s" % [back, Core.setting("bench.check")])
	_menu.close()
	await _settle()
	if test_library:
		var store := { "volume": null }
		var fake := func() -> Array:
			return [
				{ "key": "volume", "label": "Volume", "section": "Audio", "description": "How loud",
					"kind": "number", "choices": [], "min": 0, "max": 100, "step": 10,
					"value": store.volume, "applies": "now" },
				{ "key": "name", "label": "Name", "section": "Box", "description": "",
					"kind": "text", "choices": [], "value": store.get("name"), "applies": "reboot" },
			]
		var pages := SettingsPages.new(_menu, _keyboard, fake,
			func(key: String, value) -> String:
				store[key] = value
				return "")
		_menu.open("Pretend settings", pages.rows())
		await _settle()
		_menu.choose("Volume")
		await _settle()
		_menu.choose("70")
		await _settle()
		var shown: String = _menu._pages[-1].rows[0].detail
		_menu.close()
		await _settle()
		print("forma bench: settings: volume %s, row says %s" % [store.volume, shown])
		var conf := { "emulator": null, "core": null, "ratio": null, "smooth": null }
		var fake_options := func() -> Dictionary:
			return { "flags": [], "cores": [
					{ "emulator": "libretro", "core": "fceumm", "label": "fceumm", "default": true },
					{ "emulator": "libretro", "core": "nestopia", "label": "nestopia", "default": false }],
				"options": [
					{ "key": "emulator", "label": "EMULATOR", "kind": "choice", "choices": [],
						"default": "libretro", "value": conf.emulator },
					{ "key": "core", "label": "CORE", "kind": "choice", "choices": [],
						"default": "fceumm", "value": conf.core },
					{ "key": "ratio", "label": "GAME ASPECT RATIO", "group": "GAME RENDERING",
						"kind": "choice", "choices": [{ "value": "4/3", "label": "4:3" }],
						"value": conf.ratio, "inherited": { "value": "4/3", "from": "global" } },
					{ "key": "smooth", "label": "SMOOTH N64 4K CRT", "submenu": "ADVANCED",
						"kind": "choice", "choices": [{ "value": "1", "label": "On" }], "value": conf.smooth },
				] }
		var options := SettingsPages.new(_menu, _keyboard, fake_options,
			func(key: String, value) -> String:
				conf[key] = value
				return "")
		_menu.open("Pretend options", options.rows())
		await _settle()
		var labels := (_menu._pages[-1].rows as Array).map(func(r: Dictionary) -> String: return r.label)
		var ratio: String = _menu._pages[-1].rows[1].detail
		_menu.choose("Core")
		await _settle()
		_menu.choose("nestopia")
		await _settle()
		_menu.choose("Advanced")
		await _settle()
		_menu.choose("Smooth")
		await _settle()
		_menu.choose("On")
		await _settle()
		_menu.close()
		await _settle()
		print("forma bench: options rows %s; ratio %s; core %s/%s, smooth %s" % [labels, ratio, conf.emulator, conf.core, conf.smooth])
	# Filter by the first letter offered, then Back clears it.
	var before := games.size()
	_press("forma_select")
	await _settle()
	_menu.choose("Filter")
	await _settle()
	_menu.choose("Letter")
	await _settle()
	_press("ui_down")
	_press("ui_accept")
	await _settle()
	var narrowed := games.size()
	_press("ui_cancel")
	await _settle()
	print("forma bench: filter %d → %d games (%s), back → %d" % [before, narrowed, _filter_summary(), games.size()])
	_press("forma_select")
	await _settle()
	_menu.choose("Filter")
	await _settle()
	_menu.choose("Name contains")
	await _settle()
	for c in "zel":
		var key := InputEventKey.new()
		key.pressed = true
		key.unicode = c.unicode_at(0)
		Input.parse_input_event(key)
	await _settle()
	_shot(shots, "keyboard")
	_press("forma_start")
	await _settle()
	print("forma bench: name filter → %d games (%s)" % [games.size(), _filter_summary()])
	_press("ui_cancel")
	await _settle()
	if test_library:
		var game_name: String = games[game_index].name
		var made: String = Core.create_collection("Bench list")
		Core.set_in_collection(made, games[game_index].id, true)
		_open_collection(made)
		await _settle()
		var listed := games.size()
		Core.delete_collection(made)
		print("forma bench: collection %s: %d game (%s), in it %s" % [made, listed, game_name, games[0].name if listed > 0 else "-"])
		_open_view("systems")
		await _settle()
		_press("ui_accept")
		await _settle()
	print("forma bench: carousel %s · list %s · %s" % [carousel, list, RenderingServer.get_video_adapter_name()])
	# With the pretend launcher (FORMA_LAUNCHER=mock, a two-second game): the whole round trip.
	if OS.get_environment("FORMA_LAUNCHER") == "mock":
		var started := Time.get_ticks_msec()
		_press("ui_accept")
		var ended: Array = await Core.game_ended
		print("forma bench: game round trip %d ms, %d s played, error '%s', drawing %s" % [
			Time.get_ticks_msec() - started, ended[1], ended[3], RenderingServer.render_loop_enabled])
		await get_tree().create_timer(3.5).timeout
		var hosting: bool = Core.launch_with(games[game_index].id, { "netplay": { "mode": "host", "password": "pw" } })
		ended = await Core.game_ended
		print("forma bench: netplay host started %s, error '%s'" % [hosting, ended[3]])
	_status.set_user("Bench")
	await get_tree().process_frame
	await get_tree().process_frame
	print("forma bench: status %s, %d drawn, ends at %s" % [JSON.stringify(Core.status()), _status.drawn(), _status.right_end()])
	# A game put in a folder: the watcher finds it, and the list shown has it.
	var rom := OS.get_environment("FORMA_USERDATA").path_join("roms/nes/Bench Newcomer.nes")
	var items_before: int = levels[-1].listing.items.size()
	FileAccess.open(rom, FileAccess.WRITE).store_string("NES\u001a bench")
	var changed = await Core.library_changed
	await get_tree().process_frame
	print("forma bench: rescan saw %s, %d → %d items, passes %d" % [changed[0], items_before, levels[-1].listing.items.size(), Core.passes()])
	DirAccess.remove_absolute(rom)
	get_tree().quit()


## A press and its release, as a pad gives them: a second press of a held action is not one.
func _press(action: String) -> void:
	for pressed in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = pressed
		Input.parse_input_event(event)


func _settle() -> void:
	for i in 30:
		await get_tree().process_frame


func _shot(dir: String, name: String) -> void:
	if dir != "":
		get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])


func _stats() -> String:
	var sorted := _frame_times.duplicate()
	sorted.sort()
	if sorted.is_empty():
		return "-"
	var total := 0.0
	for t in sorted:
		total += t
	return "avg %.1f ms, p99 %.1f ms, worst %.1f ms" % [
		total / sorted.size(), sorted[int(sorted.size() * 0.99)], sorted[-1]]


## The theme shows `which` screen; Forma's status drawn again in its colour for it.
func _show_screen(which: String) -> void:
	_theme.show_screen(which)
	_status.refresh()
