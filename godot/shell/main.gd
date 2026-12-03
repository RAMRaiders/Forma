# Forma in Godot (#341): a loading screen while the core starts, then the library by any view
# (systems, makers, genres, years, the user's own): its groups in a carousel, a group's games in a
# list with their box art. Everything moves on the GPU (tweens of position, scale and opacity);
# art is decoded off the main thread, so a frame never waits on it.
extends Control

const CARD := Vector2(360, 240)
const CARD_GAP := 48.0
const ROW_HEIGHT := 56.0
const ROWS_SHOWN := 13
const ART_WIDTH := 480
const PAGE := 500
const MOVE := 0.18

const BG := Color("0b0d14")
const PANEL := Color("161a26")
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
var _carousel: Control
var _cards: Array[Control] = []
var _system_title: Label
var _system_info: Label
var _games_view: Control
var _list: Control
var _rows: Array[Label] = []
var _highlight: ColorRect
var _art: TextureRect
var _game_title: Label
var _game_info: Label
var _hud: Label
var _cover: ColorRect
var _menu: Menu
var _keyboard: Keyboard
var _system_settings: SettingsPages
var _confirming := ""
var _confirm_until := 0

var _art_cache := {}
var _art_wanted := -1
## Decodes still running: waited for before this screen goes, so none ends on a freed one.
var _decoding: Array[int] = []
var _frame_times: PackedFloat32Array = []


func _ready() -> void:
	RenderingServer.set_default_clear_color(BG)
	_build()
	_show_loading()
	Core.game_started.connect(_on_game_started)
	Core.game_ended.connect(_on_game_ended)
	# One frame for the loading screen to be drawn, then the core starts.
	await get_tree().process_frame
	await get_tree().process_frame
	var started := Time.get_ticks_msec()
	if not Core.start():
		_loading.text = "Forma could not open the library."
		return
	for s: Dictionary in Core.systems():
		systems[s.name] = s
	view = Core.default_view()
	await _warm_up()
	_open_view(view)
	# More than the admin: who plays is asked first (B keeps the one in last).
	if UsersPage.others() and OS.get_environment("FORMA_BENCH") != "1":
		_menu.open("Who's playing?", UsersPage.new(_menu, _keyboard).who_rows(_entered))
	print("forma: %d systems, view %s, ready in %d ms" % [systems.size(), view, Time.get_ticks_msec() - started])
	_tell_ready()
	if OS.get_environment("FORMA_BENCH") == "1":
		_bench()


func _process(delta: float) -> void:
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


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("forma_start") and screen in [Screen.GROUPS, Screen.GAMES]:
		_menu.open("Menu", _start_rows())
		return
	if event.is_action_pressed("ui_page_up") or (event is InputEventKey and event.pressed and event.keycode == KEY_F3):
		_hud.visible = not _hud.visible
	match screen:
		Screen.GROUPS:
			if event.is_action_pressed("ui_right", true):
				_select_group(levels[-1].index + 1)
			elif event.is_action_pressed("ui_left", true):
				_select_group(levels[-1].index - 1)
			elif event.is_action_pressed("ui_accept"):
				_open_group()
			elif event.is_action_pressed("ui_cancel"):
				_back()
		Screen.GAMES:
			if event.is_action_pressed("ui_down", true):
				_select_game(game_index + 1)
			elif event.is_action_pressed("ui_up", true):
				_select_game(game_index - 1)
			elif event.is_action_pressed("ui_right", true):
				_select_game(game_index + ROWS_SHOWN)
			elif event.is_action_pressed("ui_left", true):
				_select_game(game_index - ROWS_SHOWN)
			elif event.is_action_pressed("ui_accept"):
				_play(games[game_index])
			elif event.is_action_pressed("ui_cancel"):
				_back()
			elif event.is_action_pressed("forma_select"):
				_open_game_menu()


# --- Building -----------------------------------------------------------------------------

func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _build() -> void:
	_loading = _label(40, DIM)
	_loading.text = "Forma"
	_loading.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_loading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_loading)

	_carousel = Control.new()
	_carousel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_carousel)
	_system_title = _label(56, TEXT)
	_system_title.position = Vector2(0, 720)
	_system_title.size = Vector2(1920, 80)
	_system_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_carousel.add_child(_system_title)
	_system_info = _label(28, DIM)
	_system_info.position = Vector2(0, 800)
	_system_info.size = Vector2(1920, 40)
	_system_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_carousel.add_child(_system_info)

	_games_view = Control.new()
	_games_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_games_view)
	_list = Control.new()
	_list.position = Vector2(96, 120)
	_list.size = Vector2(900, ROW_HEIGHT * ROWS_SHOWN)
	_list.clip_contents = true
	_games_view.add_child(_list)
	_highlight = ColorRect.new()
	_highlight.color = PANEL
	_highlight.size = Vector2(900, ROW_HEIGHT)
	_list.add_child(_highlight)
	for i in ROWS_SHOWN:
		var row := _label(30, TEXT)
		row.position = Vector2(24, i * ROW_HEIGHT)
		row.size = Vector2(852, ROW_HEIGHT)
		row.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_list.add_child(row)
		_rows.append(row)
	_art = TextureRect.new()
	_art.position = Vector2(1100, 120)
	_art.size = Vector2(720, 640)
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_games_view.add_child(_art)
	_game_title = _label(40, TEXT)
	_game_title.position = Vector2(1100, 800)
	_game_title.size = Vector2(720, 56)
	_games_view.add_child(_game_title)
	_game_info = _label(26, DIM)
	_game_info.position = Vector2(1100, 860)
	_game_info.size = Vector2(720, 40)
	_games_view.add_child(_game_info)

	# Over everything while the loading screen shows, so what is drawn behind it is not seen.
	_cover = ColorRect.new()
	_cover.color = BG
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cover.visible = false
	add_child(_cover)
	move_child(_loading, -1)

	_menu = Menu.new()
	add_child(_menu)
	# Over the menu: it answers what the menu asks.
	_keyboard = Keyboard.new()
	add_child(_keyboard)
	_system_settings = SettingsPages.new(_menu, _keyboard, Core.system_settings,
		func(key: String, value) -> String: return Core.set_system_setting(key, value),
		"Batocera's default")

	_hud = _label(22, ACCENT)
	_hud.position = Vector2(24, 16)
	_hud.size = Vector2(600, 32)
	_hud.visible = OS.get_environment("FORMA_HUD") == "1"
	add_child(_hud)


func _card(item: Dictionary) -> Control:
	var card := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.set_corner_radius_all(20)
	style.border_color = ACCENT
	card.add_theme_stylebox_override("panel", style)
	card.size = CARD
	card.pivot_offset = CARD / 2
	var name := _label(34, TEXT)
	name.text = _item_name(item)
	name.position = Vector2(20, 0)
	name.size = Vector2(CARD.x - 40, CARD.y)
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(name)
	return card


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
		_game_info.text = "This game could not start."


## Emulator options at a level: every game (`system` empty, `game_id` -1), a system, a game.
func _open_options(system: String, game_id: int, title: String) -> void:
	var pages := SettingsPages.new(_menu, _keyboard,
		func(): return Core.emulator_options(system, game_id),
		func(key: String, value) -> String: return Core.set_emulator_option(system, game_id, key, value))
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
const ADMIN_ONLY := ["Emulator options", "System settings", "Controllers", "Network"]


func _start_rows() -> Array:
	var users := UsersPage.new(_menu, _keyboard)
	var me := UsersPage.current()
	var rows := _all_start_rows()
	var at := rows.find_custom(func(r: Dictionary) -> bool: return r.get("heading", "") == "Power")
	var own := []
	if UsersPage.others():
		own.append({ "label": "Switch user", "detail": "%s is playing: another enters" % me.name,
			"run": func() -> void: _menu.push("Switch user", users.who_rows(_entered)) })
	if me.admin:
		own.append({ "label": "Manage users", "detail": "Who plays here: add or remove them, and your PIN",
			"run": func() -> void: _menu.push("Users", users.manage_rows()) })
	else:
		own.append({ "label": "Add games", "detail": "Put back on your list the games you took off it",
			"run": func() -> void: _menu.push("Add games", users.my_games_rows(systems)) })
	own[0]["heading"] = "Users"
	for i in own.size():
		rows.insert(at + i, own[i])
	if me.admin:
		return rows
	var out := []
	var heading := ""  # a hidden row's section title passes to the next row shown
	for r: Dictionary in rows:
		if r.label in ADMIN_ONLY:
			if r.get("heading", "") != "":
				heading = r.heading
			continue
		if heading != "" and r.get("heading", "") == "":
			r = r.duplicate()
			r.heading = heading
		heading = ""
		out.append(r)
	return out


func _all_start_rows() -> Array:
	return [
		{ "heading": "Library", "label": "Collections", "detail": "Your own lists of games",
			"run": func() -> void: _menu.push("Collections", _collection_rows()) },
		{ "label": "Views", "detail": "Organise the library another way",
			"run": func() -> void: _menu.push("Views", _view_rows()) },
		{ "heading": "Play", "label": "Achievements",
			"detail": "Your RetroAchievements account and how achievements work",
			"run": func() -> void: _menu.push("RetroAchievements", AchievementsPage.new(_menu, _keyboard).rows()) },
		{ "label": "Netplay", "detail": "Join a room online or on your network, and how others reach you",
			"run": func() -> void: _menu.push("Netplay", NetplayPage.new(_menu, _keyboard).rows()) },
		{ "heading": "Settings", "label": "Emulator options",
			"detail": "For every game: emulator, picture, decorations, rewind, saves…",
			"run": _open_options.bind("", -1, "Emulator options") },
		{ "heading": "System", "label": "System settings",
			"detail": "Display, audio, language, region, storage",
			"run": func() -> void: _menu.push("System settings", _system_settings.rows()) },
		{ "label": "Controllers", "detail": "Pads in use, Bluetooth, pairing a new one",
			"run": func() -> void: _menu.push("Controllers", await ControllersPage.new(_menu).rows()) },
		{ "label": "Network", "detail": "Wi-Fi and Ethernet",
			"run": func() -> void: _menu.push("Network", await NetworkPage.new(_menu, _keyboard).rows()) },
		{ "label": "About this box", "detail": "Batocera's version, the model, storage",
			"run": func() -> void: _menu.push("About this box", _info_rows()) },
		{ "label": "BIOS files", "detail": _bios_summary(),
			"run": func() -> void: _menu.push("BIOS files", _bios_rows()) },
		{ "heading": "Power", "label": "Switch to ES",
			"detail": "EmulationStation; Forma returns at the next boot", "run": get_tree().quit },
		{ "label": "Restart", "detail": "Restart the console. Press A twice",
			"run": _power.bind("restart") },
		{ "label": "Shut down", "detail": "Turn the console off. Press A twice", "danger": true,
			"run": _power.bind("shutdown") },
	]


func _view_rows() -> Array:
	var rows := []
	for v: Dictionary in Core.views():
		var chosen := func() -> void:
			_menu.close()
			_open_view(v.id)
		rows.append({ "label": ("● " if v.id == view else "") + v.name, "detail": v.description,
			"run": chosen })
	return rows


# --- Select's menu on a game ---------------------------------------------------------------

## "1 player", "2 players", "1-4 players".
func _players(players: String) -> String:
	return "%s player%s" % [players, "" if players == "1" else "s"]


func _game_line(game: Dictionary) -> String:
	return ("★ " if game.get("favorite", false) else "") + String(game.name)


func _open_game_menu() -> void:
	var game: Dictionary = games[game_index]
	_menu.open(game.name, _game_rows(game))


func _game_rows(game: Dictionary) -> Array:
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
	if UsersPage.current().admin:
		return rows
	# Another user's: their list, not the pool, nor the emulators.
	rows = rows.filter(func(r: Dictionary) -> bool:
		return not r.label.begins_with("For ") and r.label != "Delete this game")
	rows.append({ "heading": "My list", "label": "Remove from my list",
		"detail": "It stays in the library: Start → Add games puts it back",
		"run": func() -> void:
			if Core.set_listed(game.id, false):
				_drop_game(game, "%s is off your list" % game.name) })
	return rows


# --- Collections ---------------------------------------------------------------------------

func _collection_rows() -> Array:
	var rows := []
	var all = Core.collections()
	for c: Dictionary in (all if all is Array else []):
		rows.append({ "label": c.name, "detail": "%d games" % c.games,
			"run": func() -> void: _menu.push(c.name, [
				{ "label": "Open", "detail": "Its games, as a list", "run": _open_collection.bind(c.name) },
				{ "label": "Delete", "detail": "The list goes; its games stay. Press A twice",
					"danger": true, "run": _delete_collection.bind(c.name) },
			]) })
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
	_select_game(0, false)
	_menu.close()
	_menu.notify(_filter_summary())


func _toggle_favourite(game: Dictionary) -> void:
	var on: bool = not game.get("favorite", false)
	if not Core.set_favorite(game.id, on):
		_menu.notify("Could not change the favourite")
		return
	game.favorite = on
	_select_game(game_index, false)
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


## Another user entered: their games, from the top of the view.
func _entered(user: Dictionary) -> void:
	_menu.close()
	systems.clear()
	for s: Dictionary in Core.systems():
		systems[s.name] = s
	_open_view(view)
	_menu.notify("%s is playing" % user.name)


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
	_games_view.visible = false
	_loading.text = "Starting %s…" % name
	_loading.visible = true
	await get_tree().create_timer(STEP_ASIDE).timeout
	if screen == Screen.PLAYING:
		RenderingServer.render_loop_enabled = false


func _on_game_ended(_game_id: int, seconds: int, _exit_code: int, error: String) -> void:
	RenderingServer.render_loop_enabled = true
	print("forma: game ended after %d s %s" % [seconds, error])
	_loading.visible = false
	_loading.text = "Forma"
	screen = Screen.GAMES
	_games_view.visible = true
	_select_game(game_index, false)
	if error != "":
		_game_info.text = "The game did not start: %s" % error


# --- Warming up ---------------------------------------------------------------------------

# The first time Godot draws a kind of thing it prepares it: a shader for a rounded panel, each
# letter of a font at each size. On the Pi that was a 135 ms pause at the first move. So every
# screen is drawn once behind the loading screen, with every letter at every size, before it goes.
func _warm_up() -> void:
	var started := Time.get_ticks_msec()
	_cover.visible = true
	_carousel.visible = true
	_games_view.visible = true
	# A level of cards and a list of games, like the ones about to be shown.
	var root = Core.browse(view, PackedStringArray(), 0, 60) if view != "" else null
	if root is Dictionary:
		_show_cards(root.listing.get("items", []))
		for card in _cards:
			card.visible = true
	var some: Array = []
	for s: String in systems:
		some.append_array(Core.games(s, 0, ROWS_SHOWN))
		if not some.is_empty():
			break
	games = some
	if not games.is_empty():
		_select_game(0, false)
	var letters: Array[Label] = []
	var text := ""
	for c in range(32, 127):
		text += char(c)
	text += "àáâãäçèéêëìíîïñòóôõöùúûüýÀÁÂÃÄÇÈÉÊËÍÓÔÕÖÚÜ·–—’"
	for size in [22, 26, 28, 30, 34, 40, 56]:
		var label := _label(size, TEXT)
		label.clip_text = false
		label.text = text
		_carousel.add_child(label)
		letters.append(label)
	for i in 3:
		await get_tree().process_frame
	for label in letters:
		label.queue_free()
	_games_view.visible = false
	_cover.visible = false
	games = []
	print("forma: warmed up in %d ms" % (Time.get_ticks_msec() - started))


# --- Screens ------------------------------------------------------------------------------

func _show_loading() -> void:
	screen = Screen.LOADING
	_loading.visible = true
	_carousel.visible = false
	_games_view.visible = false


## Browses `id` from its root.
func _open_view(id: String) -> void:
	view = id
	levels.clear()
	if not _go(PackedStringArray()):
		_loading.visible = false
		_games_view.visible = false
		_carousel.visible = true
		screen = Screen.GROUPS
		_show_cards([])
		_system_title.text = "No games yet"
		_system_info.text = ""


## Opens the level at `path`: groups in the carousel, games in the list. False when it is empty.
func _go(path: PackedStringArray) -> bool:
	var started := Time.get_ticks_usec()
	var page = Core.browse(view, path, 0, PAGE)
	if not page is Dictionary:
		return false
	var listing: Dictionary = page.listing
	if listing.get("items", []).is_empty():
		return false
	print("forma: %s/%s: %d %s in %.1f ms" % [view, "/".join(path), listing.items.size(),
		listing.kind, (Time.get_ticks_usec() - started) / 1000.0])
	levels.append({ "path": path, "listing": listing, "index": 0 })
	_show_level()
	return true


func _show_level() -> void:
	var level: Dictionary = levels[-1]
	_loading.visible = false
	if level.listing.kind == "games":
		screen = Screen.GAMES
		_carousel.visible = false
		_games_view.visible = true
		_games_view.modulate.a = 0.0
		_games_view.create_tween().tween_property(_games_view, "modulate:a", 1.0, MOVE)
		games = level.listing.items
		_select_game(level.index, false)
	else:
		screen = Screen.GROUPS
		_games_view.visible = false
		_carousel.visible = true
		_show_cards(level.listing.items)
		_select_group(level.index, false)


## Back: up a level. At the root of a try beside the current Forma
## (scripts/batocera/try-godot.sh), it closes the Godot UI.
func _back() -> void:
	if screen == Screen.GAMES and not _filter().is_empty():
		_apply_filter({})
		return
	if levels.size() > 1:
		levels.pop_back()
		_show_level()
	elif OS.get_environment("FORMA_BESIDE") == "1":
		get_tree().quit()


func _item_name(item: Dictionary) -> String:
	if item.has("label"):
		return item.label if item.label != "" else "Unknown"
	return item.get("name", "")


func _show_cards(items: Array) -> void:
	for card in _cards:
		card.queue_free()
	_cards.clear()
	for item: Dictionary in items:
		var card := _card(item)
		_carousel.add_child(card)
		_cards.append(card)


func _select_group(index: int, animate := true) -> void:
	var level: Dictionary = levels[-1]
	var items: Array = level.listing.items
	level.index = clampi(index, 0, items.size() - 1)
	var centre := Vector2(960 - CARD.x / 2, 360 - CARD.y / 2)
	for i in _cards.size():
		var card := _cards[i]
		var offset: int = i - level.index
		# Only the cards near the centre are drawn; the rest wait off screen.
		card.visible = absi(offset) <= 4
		if not card.visible:
			continue
		var target := centre + Vector2(offset * (CARD.x + CARD_GAP), 0)
		var scale := Vector2.ONE * (1.15 if offset == 0 else 0.85)
		var alpha := 1.0 if offset == 0 else 0.55
		var style: StyleBoxFlat = card.get_theme_stylebox("panel")
		style.border_width_bottom = 6 if offset == 0 else 0
		if animate:
			var tween := card.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tween.tween_property(card, "position", target, MOVE)
			tween.tween_property(card, "scale", scale, MOVE)
			tween.tween_property(card, "modulate:a", alpha, MOVE)
		else:
			card.position = target
			card.scale = scale
			card.modulate.a = alpha
	var item: Dictionary = items[level.index]
	_system_title.text = _item_name(item)
	var bits: Array[String] = []
	# A system's card says its maker and year.
	if level.listing.get("groupBy", "") == "system" and systems.has(item.key):
		var s: Dictionary = systems[item.key]
		if s.maker != "":
			bits.append(s.maker)
		if s.year > 0:
			bits.append(str(s.year))
	if item.has("gameCount"):
		bits.append("%d games" % item.gameCount)
	elif item.get("description") is String:
		bits.append(item.description)
	_system_info.text = " · ".join(bits)


func _open_group() -> void:
	var level: Dictionary = levels[-1]
	var item: Dictionary = level.listing.items[level.index]
	var path: PackedStringArray = level.path.duplicate()
	path.append(item.key if item.has("key") else item.id)
	if not _go(path):
		_menu.notify("Nothing in %s" % _item_name(item))


func _select_game(index: int, animate := true) -> void:
	game_index = clampi(index, 0, games.size() - 1)
	if not levels.is_empty() and screen == Screen.GAMES:
		levels[-1].index = game_index
	var first := clampi(game_index - ROWS_SHOWN / 2, 0, maxi(games.size() - ROWS_SHOWN, 0))
	for i in ROWS_SHOWN:
		var at := first + i
		_rows[i].text = _game_line(games[at]) if at < games.size() else ""
		_rows[i].add_theme_color_override("font_color", ACCENT if at == game_index else TEXT)
	var y := (game_index - first) * ROW_HEIGHT
	if animate:
		_highlight.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
			.tween_property(_highlight, "position:y", y, MOVE * 0.6)
	else:
		_highlight.position.y = y
	var g: Dictionary = games[game_index]
	_game_title.text = g.name
	var bits: Array[String] = []
	var released = g.get("releaseDate")
	if released is String and released.length() >= 4:
		bits.append(released.substr(0, 4))
	if g.get("genre") is String:
		bits.append(g.genre)
	if g.get("players") is String:
		bits.append(_players(g.players))
	_game_info.text = " · ".join(bits)
	_show_art(g.id)


# --- Art, decoded off the main thread -----------------------------------------------------

func _show_art(game_id: int) -> void:
	_art_wanted = game_id
	if _art_cache.has(game_id):
		_art.texture = _art_cache[game_id]
		return
	_art.texture = null
	var file: String = Core.art(game_id, "image", ART_WIDTH)
	if file == "":
		return
	_decoding.append(WorkerThreadPool.add_task(_decode.bind(game_id, file)))


func _exit_tree() -> void:
	for task in _decoding:
		WorkerThreadPool.wait_for_task_completion(task)
	_decoding.clear()


func _decode(game_id: int, file: String) -> void:
	var image := Image.load_from_file(file)
	if image == null:
		return
	_decoded.call_deferred(game_id, image)


func _decoded(game_id: int, image: Image) -> void:
	var texture := ImageTexture.create_from_image(image)
	if _art_cache.size() > 64:
		_art_cache.clear()
	_art_cache[game_id] = texture
	if game_id == _art_wanted:
		_art.texture = texture
		_art.modulate.a = 0.0
		_art.create_tween().tween_property(_art, "modulate:a", 1.0, MOVE)


# --- Bench: FORMA_BENCH=1 walks the UI by itself and prints frame times, the measure #322 and
# #316 judge by. FORMA_SHOTS=<dir> also saves a screenshot of each screen. ------------------

func _bench() -> void:
	var shots := OS.get_environment("FORMA_SHOTS")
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
	var users := UsersPage.new(_menu, _keyboard)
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
		var put_back := Core.set_listed(games[game_index].id, true)
		var back: String = Core.user_enter(1, "")
		var removed: String = Core.manage_user("remove", bench_id, "")
		print("forma bench: users: add '%s', enter '%s' as %s; off list %s, %d unlisted, back %s; Start %d rows → %d (%s); admin '%s' %s, remove '%s', %d left" % [
			added, entered, "Bench", off, unlisted, put_back, admin_rows, user_rows.size(),
			", ".join(user_rows.filter(func(r: Dictionary) -> bool: return r.get("heading", "") == "Users" or r.label == "Add games").map(func(r: Dictionary) -> String: return r.label)),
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
		_open_view(Core.default_view())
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
