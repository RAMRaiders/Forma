# The first slice of Forma in Godot (#322): a loading screen while the core starts, a carousel of
# systems, and a system's games with their box art. Everything moves on the GPU (tweens of
# position, scale and opacity); art is decoded off the main thread, so a frame never waits on it.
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

enum Screen { LOADING, SYSTEMS, GAMES, PLAYING }

var screen := Screen.LOADING
var systems: Array[Dictionary] = []
var system_index := 0
var games: Array[Dictionary] = []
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
var _confirming := ""
var _confirm_until := 0

var _art_cache := {}
var _art_wanted := -1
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
	systems.assign(Core.systems())
	await _warm_up()
	print("forma: %d systems, ready in %d ms" % [systems.size(), Time.get_ticks_msec() - started])
	_show_systems()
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
	if event.is_action_pressed("forma_start") and screen in [Screen.SYSTEMS, Screen.GAMES]:
		_menu.open("Menu", _start_rows())
		return
	if event.is_action_pressed("ui_page_up") or (event is InputEventKey and event.pressed and event.keycode == KEY_F3):
		_hud.visible = not _hud.visible
	match screen:
		Screen.SYSTEMS:
			if event.is_action_pressed("ui_right", true):
				_select_system(system_index + 1)
			elif event.is_action_pressed("ui_left", true):
				_select_system(system_index - 1)
			elif event.is_action_pressed("ui_accept"):
				_open_system()
			elif event.is_action_pressed("ui_cancel") and OS.get_environment("FORMA_BESIDE") == "1":
				# Tried beside the current Forma (scripts/batocera/try-godot.sh): Back closes it.
				get_tree().quit()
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
				if not Core.launch(games[game_index].id):
					_game_info.text = "This game could not start."
			elif event.is_action_pressed("ui_cancel"):
				_show_systems()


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

	_hud = _label(22, ACCENT)
	_hud.position = Vector2(24, 16)
	_hud.size = Vector2(600, 32)
	_hud.visible = OS.get_environment("FORMA_HUD") == "1"
	add_child(_hud)


func _card(system: Dictionary) -> Control:
	var card := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.set_corner_radius_all(20)
	style.border_color = ACCENT
	card.add_theme_stylebox_override("panel", style)
	card.size = CARD
	card.pivot_offset = CARD / 2
	var name := _label(34, TEXT)
	name.text = system.fullname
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


func _start_rows() -> Array:
	return [
		{ "heading": "Power", "label": "Switch to ES",
			"detail": "EmulationStation; Forma returns at the next boot", "run": get_tree().quit },
		{ "label": "Restart", "detail": "Restart the console. Press A twice",
			"run": _power.bind("restart") },
		{ "label": "Shut down", "detail": "Turn the console off. Press A twice", "danger": true,
			"run": _power.bind("shutdown") },
	]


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
	for s in systems:
		var card := _card(s)
		_carousel.add_child(card)
		_cards.append(card)
	_select_system(0, false)
	for card in _cards:
		card.visible = true
	if not systems.is_empty():
		games.assign(Core.games(systems[0].name, 0, ROWS_SHOWN))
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
	games.clear()
	print("forma: warmed up in %d ms" % (Time.get_ticks_msec() - started))


# --- Screens ------------------------------------------------------------------------------

func _show_loading() -> void:
	screen = Screen.LOADING
	_loading.visible = true
	_carousel.visible = false
	_games_view.visible = false


func _show_systems() -> void:
	screen = Screen.SYSTEMS
	_loading.visible = false
	_games_view.visible = false
	_carousel.visible = true
	if systems.is_empty():
		_system_title.text = "No games yet"
		return
	_select_system(system_index, false)


func _select_system(index: int, animate := true) -> void:
	if systems.is_empty():
		return
	system_index = clampi(index, 0, systems.size() - 1)
	var centre := Vector2(960 - CARD.x / 2, 360 - CARD.y / 2)
	for i in _cards.size():
		var card := _cards[i]
		var offset := i - system_index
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
	var s := systems[system_index]
	_system_title.text = s.fullname
	var bits: Array[String] = []
	if s.maker != "":
		bits.append(s.maker)
	if s.year > 0:
		bits.append(str(s.year))
	bits.append("%d games" % s.games)
	_system_info.text = " · ".join(bits)


func _open_system() -> void:
	if systems.is_empty():
		return
	var started := Time.get_ticks_usec()
	games.assign(Core.games(systems[system_index].name, 0, PAGE))
	print("forma: %d games of %s in %.1f ms" % [games.size(), systems[system_index].name, (Time.get_ticks_usec() - started) / 1000.0])
	if games.is_empty():
		return
	screen = Screen.GAMES
	_carousel.visible = false
	_games_view.visible = true
	_games_view.modulate.a = 0.0
	_games_view.create_tween().tween_property(_games_view, "modulate:a", 1.0, MOVE)
	game_index = 0
	_select_game(0, false)


func _select_game(index: int, animate := true) -> void:
	game_index = clampi(index, 0, games.size() - 1)
	var first := clampi(game_index - ROWS_SHOWN / 2, 0, maxi(games.size() - ROWS_SHOWN, 0))
	for i in ROWS_SHOWN:
		var at := first + i
		_rows[i].text = games[at].name if at < games.size() else ""
		_rows[i].add_theme_color_override("font_color", ACCENT if at == game_index else TEXT)
	var y := (game_index - first) * ROW_HEIGHT
	if animate:
		_highlight.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
			.tween_property(_highlight, "position:y", y, MOVE * 0.6)
	else:
		_highlight.position.y = y
	var g := games[game_index]
	_game_title.text = g.name
	var bits: Array[String] = []
	for key in ["year", "genre", "players"]:
		if g[key] != "":
			bits.append(("%s players" % g[key]) if key == "players" else g[key])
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
	WorkerThreadPool.add_task(_decode.bind(game_id, file))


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
		_press("forma_start")
		await _settle()
		_press("ui_down")
		_press("ui_accept")
		await _settle()
		_shot(shots, "menu")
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
	print("forma bench: carousel %s · list %s · %s" % [carousel, list, RenderingServer.get_video_adapter_name()])
	# With the pretend launcher (FORMA_LAUNCHER=mock, a two-second game): the whole round trip.
	if OS.get_environment("FORMA_LAUNCHER") == "mock":
		var started := Time.get_ticks_msec()
		_press("ui_accept")
		var ended: Array = await Core.game_ended
		print("forma bench: game round trip %d ms, %d s played, error '%s', drawing %s" % [
			Time.get_ticks_msec() - started, ended[1], ended[3], RenderingServer.render_loop_enabled])
	get_tree().quit()


func _press(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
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
