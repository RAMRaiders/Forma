# Plain: Forma's own look, built in, the one every box starts with. A cross: the groups run
# across a band near the top, the selected one standing at a fixed column; a group's games run
# down that column, the selected one at a fixed row, its art to the right. Under it all a deep
# blue background with soft bands of light, drawn once at start into a small picture: the box
# draws nothing while nothing moves. Only position, scale and opacity move, on the GPU.
# Resting on a game, its details come in by themselves on the right, from whatever media its
# scraper found: its fan art faint behind, its picture or video, its box, its logo, who made it,
# its rating, the player's record with it and what it is about. Nothing of it is read while the
# list moves.
extends FormaTheme

## The column the selected group and the games stand in, and the band's height.
const COLUMN_X := 560.0
## The band of groups in the middle of the screen; over a game list it goes up.
const BAR_Y := 460.0
const BAR_Y_GAMES := 120.0
const GROUP_GAP := 330.0
const GROUP_SIZE := Vector2(440, 110)
const GROUPS_SHOWN := 5
const OTHER_SCALE := 0.62

const LIST_X := 340.0
const ROW_WIDTH := 640.0
const SELECTED_Y := 430.0
const ROW_HEIGHT := 62.0
const ROWS_ABOVE := 3
const ROWS_BELOW := 7
## Under the selected game, its facts: the rows after it start this much lower.
const FACTS_GAP := 46.0
const ART := Rect2(1180, 190, 660, 500)
const ART_WIDTH := 660
const MOVE := 0.2
## How long the selection rests on a game before its details come in.
const DETAILS_AFTER := 0.6
## The details under the picture (or video), its box over the picture's corner, its fan art
## over the right of the screen.
const LOGO := Rect2(1180, 712, 500, 78)
const BOX := Rect2(1700, 530, 160, 210)
const BACKDROP := Rect2(560, 0, 1360, 1080)

const TEXT := Color("f4f7ff")
const DIM := Color(0.85, 0.9, 1.0, 0.6)

## The background picture (half the screen's size, stretched: it is soft anyway) and the
## material that leaves the video's hole in it.
const BACKGROUND_SIZE := Vector2i(960, 540)
var _background: TextureRect
var _hole: ShaderMaterial
var _clock: Label
## Breadcrumbs, top left, level with the clock.
var _trail: Label

var _bar: Control
var _groups: Array[Label] = []
## Systems' logos made white, by system: made once, off the main thread.
var _logos := {}
var _logo_plain: ShaderMaterial
var _logo_badge: ShaderMaterial
var _items: Array = []
var _group_by := ""
var _group_index := 0
var _group_info: Label

var _games_view: Control
var _list: Control
var _rows: Array[Label] = []
var _facts: Label
var _art: TextureRect
var _games: Array = []
var _game_index := -1
var _art_wanted := -1
var _details: Control
var _backdrop: TextureRect
var _box: TextureRect
var _logo: TextureRect
var _title: Label
var _credits: Label
var _record: Label
var _about: Label
## Counts selections: details asked for an earlier one are dropped.
var _details_turn := 0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_background = TextureRect.new()
	_background.position = Vector2.ZERO
	_background.size = Vector2(1920, 1080)
	_background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background.stretch_mode = TextureRect.STRETCH_SCALE
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hole = ShaderMaterial.new()
	_hole.shader = load("res://themes/plain/hole.gdshader")
	add_child(_background)
	_paint_background()

	_clock = _label(28, TEXT)
	_clock.position = Vector2(1480, 22)
	_clock.size = Vector2(380, 40)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(_clock)
	_trail = _label(24, DIM)
	_trail.position = Vector2(96, 26)
	_trail.size = Vector2(1100, 36)
	add_child(_trail)
	var tick := Timer.new()
	tick.wait_time = 10.0
	tick.timeout.connect(_tick)
	add_child(tick)
	tick.start()
	_tick()

	_bar = Control.new()
	_bar.position = Vector2(0, BAR_Y)
	_bar.visible = false
	add_child(_bar)
	_group_info = _label(28, DIM)
	_group_info.position = Vector2(COLUMN_X - 300, GROUP_SIZE.y / 2 + 70)
	_group_info.size = Vector2(600, 40)
	_group_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar.add_child(_group_info)

	_games_view = Control.new()
	_games_view.visible = false
	add_child(_games_view)
	_backdrop = TextureRect.new()
	_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_backdrop.position = BACKDROP.position
	_backdrop.size = BACKDROP.size
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Blue-tinted, faint: Plain's sky still shows through it.
	_backdrop.self_modulate = Color(0.62, 0.72, 1.0, 0.42)
	var fade := ShaderMaterial.new()
	fade.shader = load("res://themes/plain/backdrop.gdshader")
	fade.set_shader_parameter("origin", BACKDROP.position)
	_backdrop.material = fade
	_games_view.add_child(_backdrop)
	_list = Control.new()
	_games_view.add_child(_list)
	for i in ROWS_ABOVE + 1 + ROWS_BELOW:
		var row := _label(32, TEXT)
		row.size = Vector2(ROW_WIDTH, ROW_HEIGHT)
		row.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.pivot_offset = Vector2(0, ROW_HEIGHT / 2)
		_list.add_child(row)
		_rows.append(row)
	_facts = _label(26, DIM)
	_facts.position = Vector2(LIST_X, SELECTED_Y + ROW_HEIGHT - 6)
	_facts.size = Vector2(ROW_WIDTH, 40)
	_games_view.add_child(_facts)
	_art = TextureRect.new()
	_art.position = ART.position
	_art.size = ART.size
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_games_view.add_child(_art)
	_make_details()


## The strip of screen the moving bands cross (fractions of its height), and the size of their
## picture, drawn once.
const BANDS_TOP := 0.30
const BANDS_HEIGHT := 0.56
const BANDS_PICTURE := Vector2i(1024, 256)
## Gradient and moving bands, drawn small for each frame; null at light.
var _sky: SubViewport
var _bands_material: ShaderMaterial
var _time := 0.0
## The bands move while someone uses Forma: a minute after the last press they slow to a stop
## (nothing drawn from then on), and move again at the next.
const STILL_AFTER := 60.0
## How fast they move: 1 slid them ~18 px a second, too slow to see.
const BANDS_SPEED := 4.0
const SETTLE := 2.0
var _last_press := 0
var _video_on := false
var _resting := false


## Draws the background off screen, small. At `light` (a Pi 4) once, the bands in it, still.
## Above it, the gradient is drawn once and the bands move over it: the two are drawn together,
## small, for each frame (`_sky`), and shown as the background, scaled up as it always was.
func _paint_background() -> void:
	var moving := quality != "light"
	var gradient := await _paint(BACKGROUND_SIZE, "res://themes/plain/waves.gdshader",
		{ "band_strength": 0.0 if moving else 1.0 })
	if gradient == null:
		return
	if not moving:
		_background.texture = ImageTexture.create_from_image(gradient)
		return
	var picture := await _paint(BANDS_PICTURE, "res://themes/plain/bands_bake.gdshader", {})
	if picture == null:
		_background.texture = ImageTexture.create_from_image(gradient)
		return
	_sky = SubViewport.new()
	_sky.size = BACKGROUND_SIZE
	_sky.render_target_update_mode = SubViewport.UPDATE_ONCE
	var behind := TextureRect.new()
	behind.texture = ImageTexture.create_from_image(gradient)
	behind.size = Vector2(BACKGROUND_SIZE)
	_sky.add_child(behind)
	_bands_material = ShaderMaterial.new()
	_bands_material.shader = load("res://themes/plain/bands.gdshader")
	_bands_material.set_shader_parameter("bands", ImageTexture.create_from_image(picture))
	var strip := ColorRect.new()
	strip.position = Vector2(0, BANDS_TOP * BACKGROUND_SIZE.y)
	strip.size = Vector2(BACKGROUND_SIZE.x, BANDS_HEIGHT * BACKGROUND_SIZE.y)
	strip.material = _bands_material
	_sky.add_child(strip)
	add_child(_sky)
	_background.texture = _sky.get_texture()


## `shader` drawn once at `size`, off screen, as a picture.
func _paint(size: Vector2i, shader: String, parameters: Dictionary) -> Image:
	var viewport := SubViewport.new()
	viewport.size = size
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var paint := ColorRect.new()
	paint.size = Vector2(size)
	var material := ShaderMaterial.new()
	material.shader = load(shader)
	for key: String in parameters:
		material.set_shader_parameter(key, parameters[key])
	paint.material = material
	viewport.add_child(paint)
	add_child(viewport)
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	return image if image != null and not image.is_empty() else null


## The bands move on: a frame drawn each time, only while something shows, nothing rests and
## someone used Forma in the last minute.
func _process(delta: float) -> void:
	if _sky == null or _resting or _video_on or not _clock.visible or not is_visible_in_tree():
		return
	var idle := (Time.get_ticks_msec() - _last_press) / 1000.0
	var speed := clampf((STILL_AFTER - idle) / SETTLE, 0.0, 1.0)
	if speed == 0.0:
		return
	_time += delta * speed * BANDS_SPEED
	_bands_material.set_shader_parameter("time", _time)
	_sky.render_target_update_mode = SubViewport.UPDATE_ONCE
	_background.queue_redraw()


func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0.05, 0.2, 0.55))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


## A kind's picture above its name, made once per kind.
var _kinds := {}
## Within the group's box (a label clips what is outside it): the picture, then the name.
const KIND_HEIGHT := 60.0


func _show_kind(label: Label, kind: String) -> void:
	if not _kinds.has(kind):
		var image := PlainKinds.image(kind, KIND_HEIGHT * 1.5)
		image.generate_mipmaps()
		_kinds[kind] = ImageTexture.create_from_image(image)
	var picture := TextureRect.new()
	picture.texture = _kinds[kind]
	# Told to fit before it is sized: otherwise it keeps the picture's own size.
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.position = Vector2(0, 2)
	picture.size = Vector2(GROUP_SIZE.x, KIND_HEIGHT)
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_child(picture)
	var word := _label(30, TEXT)
	word.text = label.text
	word.position = Vector2(0, KIND_HEIGHT + 4)
	word.size = Vector2(GROUP_SIZE.x, 44)
	word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_child(word)
	label.self_modulate.a = 0.0


## A logo fills more of its box than this: a badge, drawn on a filled plate.
const BADGE_COVER := 0.6
## The box a logo fits in, within a group's: wide ones keep clear of their neighbours.
const LOGO_SIZE := Vector2(360, 96)


## A system's logo in place of its name, once made; the name stays where it has none.
func _show_logo(label: Label, system: String) -> void:
	if _logos.has(system):
		_put_logo(label, system)
		return
	var file := system_logo_file(system)
	if file == "":
		return
	_logos[system] = null
	# Among the theme's decodes: waited for before it goes.
	_decoding.append(WorkerThreadPool.add_task(_make_logo.bind(system, file)))
	_put_logo(label, system)


## On a worker: the SVG drawn to fit a group's box, and whether it is a badge.
func _make_logo(system: String, file: String) -> void:
	var svg := FileAccess.get_file_as_string(file)
	var small := Image.new()
	if svg == "" or small.load_svg_from_string(svg, 0.1) != OK or small.is_empty():
		return
	small.convert(Image.FORMAT_RGBA8)
	var opaque := 0
	for y in small.get_height():
		for x in small.get_width():
			if small.get_pixel(x, y).a > 0.5:
				opaque += 1
	var badge := float(opaque) / (small.get_width() * small.get_height()) > BADGE_COVER
	var native := Vector2(small.get_size()) * 10.0
	var fit := minf(LOGO_SIZE.x / native.x, LOGO_SIZE.y / native.y)
	var image := Image.new()
	if image.load_svg_from_string(svg, fit) != OK:
		return
	image.generate_mipmaps()
	_logo_made.call_deferred(system, image, badge)


func _logo_made(system: String, image: Image, badge: bool) -> void:
	if not is_inside_tree():
		return
	_logos[system] = { "texture": ImageTexture.create_from_image(image), "badge": badge }
	for i in _groups.size():
		if i < _items.size() and str(_items[i].get("key", "")) == system and _group_by == "system":
			_put_logo(_groups[i], system)


func _put_logo(label: Label, system: String) -> void:
	var made = _logos.get(system)
	if not made is Dictionary:
		return
	if _logo_plain == null:
		var shader: Shader = load("res://themes/plain/logo.gdshader")
		_logo_plain = ShaderMaterial.new()
		_logo_plain.shader = shader
		_logo_badge = ShaderMaterial.new()
		_logo_badge.shader = shader
		_logo_badge.set_shader_parameter("badge", true)
	var logo := TextureRect.new()
	logo.texture = made.texture
	logo.material = _logo_badge if made.badge else _logo_plain
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	logo.size = LOGO_SIZE
	logo.position = (GROUP_SIZE - LOGO_SIZE) / 2
	logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_child(logo)
	# The name is still the label's (for a theme reading it), only not drawn.
	label.self_modulate.a = 0.0


func pressed() -> void:
	_last_press = Time.get_ticks_msec()


func rest(on: bool) -> void:
	_resting = on


func show_trail(labels: Array) -> void:
	_trail.text = "  ›  ".join(PackedStringArray(labels))


## Kinds of system (consoles, handhelds…), then systems, then games.
func suggested_view() -> String:
	return "kind-system"


## Forma's status left of the clock, level with it.
func status_corner() -> Vector2:
	return Vector2(1680, 26)


func _tick() -> void:
	var now := Time.get_datetime_dict_from_system()
	_clock.text = "%d/%d  %02d:%02d" % [now.day, now.month, now.hour, now.minute]


func warm_up(groups: Array, games: Array) -> void:
	_bar.visible = true
	_games_view.visible = true
	show_groups(groups, "")
	select_group(0, false)
	if not games.is_empty():
		show_games(games)
		select_game(0, false)
	for i in 3:
		await get_tree().process_frame
	_games_view.visible = false
	_games = []


func show_screen(which: String) -> void:
	var games := which == "games"
	_bar.visible = which != ""
	_clock.visible = which != ""
	_trail.visible = which != ""
	# In a group the band moves up, its neighbours fade, and the games come in below.
	var tween := _bar.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(_bar, "position:y", BAR_Y_GAMES if games else BAR_Y, MOVE)
	_group_info.visible = not games
	if games and not _games_view.visible:
		_games_view.modulate.a = 0.0
		_games_view.create_tween().tween_property(_games_view, "modulate:a", 1.0, MOVE)
	_games_view.visible = games
	if not games:
		_details_turn += 1
		_hide_details()
	_place_groups(_group_index, true)


func show_groups(items: Array, group_by: String) -> void:
	_items = items
	_group_by = group_by
	for label in _groups:
		label.queue_free()
	_groups.clear()
	for item: Dictionary in items:
		var label := _label(40, TEXT)
		label.text = item_name(item)
		label.size = GROUP_SIZE
		label.pivot_offset = GROUP_SIZE / 2
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.clip_text = true
		label.visible = false
		_bar.add_child(label)
		_groups.append(label)
		if group_by == "system":
			_show_logo(label, str(item.get("key", "")))
		elif group_by == "hardware":
			_show_kind(label, str(item.get("key", "")))
	_group_info.text = ""


func select_group(index: int, animate: bool) -> void:
	_group_index = index
	_place_groups(index, animate)
	if index < 0 or index >= _items.size():
		return
	var item: Dictionary = _items[index]
	var bits: Array[String] = []
	# A system says its maker and year.
	var system := system_of(item, _group_by)
	if system.get("maker", "") != "":
		bits.append(system.maker)
	if system.get("year", 0) > 0:
		bits.append(str(system.year))
	# A kind says how many systems it has.
	if _group_by == "hardware":
		var count := systems_of_kind(str(item.get("key", ""))).size()
		if count > 0:
			bits.append("1 system" if count == 1 else "%d systems" % count)
	if item.has("gameCount"):
		bits.append("1 game" if item.gameCount == 1 else "%s games" % number(item.gameCount))
	elif item.get("description") is String:
		bits.append(item.description)
	_group_info.text = " · ".join(bits)


## The groups along the band: the selected one at the column, full size; the rest smaller and
## fainter, fainter still while a group's games show. Only those near are drawn.
func _place_groups(index: int, animate: bool) -> void:
	var in_games := _games_view.visible
	for i in _groups.size():
		var label := _groups[i]
		var offset: int = i - index
		# Over a game list the band is at the top, where the status and clock are on the right.
		var near := offset >= -2 and offset <= (2 if in_games else GROUPS_SHOWN)
		if not near:
			label.visible = false
			continue
		var target := Vector2(COLUMN_X - GROUP_SIZE.x / 2 + offset * GROUP_GAP, -GROUP_SIZE.y / 2)
		var scale := Vector2.ONE * (1.0 if offset == 0 else OTHER_SCALE)
		var alpha := 1.0 if offset == 0 else (0.25 if in_games else 0.55) / (1.0 + 0.25 * absi(offset))
		if animate and label.visible:
			var tween := label.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tween.tween_property(label, "position", target, MOVE)
			tween.tween_property(label, "scale", scale, MOVE)
			tween.tween_property(label, "modulate:a", alpha, MOVE)
		else:
			label.position = target
			label.scale = scale
			label.modulate.a = alpha
		label.visible = true


func show_games(games: Array) -> void:
	_games = games
	_game_index = -1


func page_size() -> int:
	return ROWS_BELOW + 1


func select_game(index: int, animate: bool) -> void:
	if _games.is_empty():
		return
	var moved := index - _game_index if _game_index >= 0 else 0
	_game_index = index
	for i in _rows.size():
		var at := index - ROWS_ABOVE + i
		var row := _rows[i]
		var offset := i - ROWS_ABOVE
		row.visible = at >= 0 and at < _games.size()
		if not row.visible:
			continue
		row.text = _line(_games[at])
		var y := SELECTED_Y + offset * ROW_HEIGHT + (FACTS_GAP if offset > 0 else 0.0)
		row.position = Vector2(LIST_X, y)
		row.scale = Vector2.ONE * (1.25 if offset == 0 else 1.0)
		row.modulate.a = 1.0 if offset == 0 else maxf(0.18, 0.7 - 0.12 * absi(offset))
	# The list slides by the rows moved (one at most, so a page does not fly).
	if animate and moved != 0:
		_list.position.y = clampf(moved, -1, 1) * ROW_HEIGHT
		_list.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
			.tween_property(_list, "position:y", 0.0, MOVE * 0.7)
	else:
		_list.position.y = 0
	var g: Dictionary = _games[index]
	_facts.text = " · ".join(game_facts(g))
	_art_wanted = g.id
	_art.texture = null
	request_art(g.id, "image", ART_WIDTH, _art_ready)
	_details_turn += 1
	var turn := _details_turn
	_hide_details()
	get_tree().create_timer(DETAILS_AFTER).timeout.connect(func() -> void:
		if turn == _details_turn and _games_view.visible:
			_show_details(g))


func _art_ready(game_id: int, texture: Texture2D) -> void:
	if game_id != _art_wanted:
		return
	_art.texture = texture
	_art.modulate.a = 0.0
	_art.create_tween().tween_property(_art, "modulate:a", 1.0, MOVE)


func video_area() -> Rect2:
	return ART


func video_shown(on: bool) -> void:
	_art.visible = not on
	_video_on = on
	# The hole only while a video shows: its discard costs every pixel of every frame.
	_background.material = _hole if on else null
	var hole := Vector4.ZERO
	if on:
		hole = Vector4(ART.position.x / 1920.0, ART.position.y / 1080.0, ART.size.x / 1920.0, ART.size.y / 1080.0)
	_hole.set_shader_parameter("hole", hole)
	(_backdrop.material as ShaderMaterial).set_shader_parameter("hole", hole)
	# The bands stand still meanwhile: the last picture of them stays, with the hole.


func show_message(text: String) -> void:
	if _games_view.visible:
		_facts.text = text
	else:
		_group_info.text = text


func _line(game: Dictionary) -> String:
	return ("★ " if game.get("favorite", false) else "") + game.name


# --- A game's details --------------------------------------------------------------------------

func _make_details() -> void:
	_details = Control.new()
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.visible = false
	_games_view.add_child(_details)
	_box = TextureRect.new()
	_box.position = BOX.position
	_box.size = BOX.size
	_box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_box.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.rotation_degrees = 4.0
	_box.pivot_offset = BOX.size / 2
	_details.add_child(_box)
	_logo = TextureRect.new()
	_logo.position = LOGO.position
	_logo.size = LOGO.size
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_child(_logo)
	_title = _label(38, TEXT)
	_title.position = LOGO.position + Vector2(0, 14)
	_title.size = Vector2(LOGO.size.x, 50)
	_details.add_child(_title)
	_credits = _label(22, DIM)
	_credits.position = Vector2(LOGO.position.x, LOGO.end.y + 8)
	_credits.size = Vector2(LOGO.size.x, 30)
	_details.add_child(_credits)
	_record = _label(22, TEXT)
	_record.position = Vector2(LOGO.position.x, LOGO.end.y + 40)
	_record.size = Vector2(LOGO.size.x, 30)
	_details.add_child(_record)
	_about = _label(19, DIM)
	_about.position = Vector2(LOGO.position.x, LOGO.end.y + 78)
	_about.size = Vector2(LOGO.size.x, 72)
	_about.clip_text = false
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.max_lines_visible = 3
	_details.add_child(_about)


func _hide_details() -> void:
	_details.visible = false
	_box.texture = null
	_logo.texture = null
	_backdrop.texture = null


## The selected game's details: words at once, pictures as each is ready.
func _show_details(game: Dictionary) -> void:
	_title.text = str(game.get("name", ""))
	_title.visible = true
	var credits: Array[String] = []
	for key in ["developer", "publisher"]:
		var who = game.get(key)
		if who is String and who != "" and not who in credits:
			credits.append(who)
	var released = game.get("releaseDate")
	if released is String and released.length() >= 4:
		credits.append(released.substr(0, 4))
	_credits.text = " · ".join(credits)
	var record: Array[String] = []
	var rating = game.get("rating")
	if rating is float or rating is int:
		var stars := clampi(roundi(float(rating) * 5.0), 0, 5)
		record.append("★".repeat(stars) + "☆".repeat(5 - stars))
	var players = game.get("players")
	if players is String and players != "":
		record.append("1 player" if players == "1" else "%s players" % players)
	record.append(_played(game))
	_record.text = "   ".join(record)
	var about = game.get("description")
	_about.text = _one_paragraph(about) if about is String else ""
	_details.modulate.a = 0.0
	_details.visible = true
	_details.create_tween().tween_property(_details, "modulate:a", 1.0, MOVE)
	var id: int = game.id
	request_art(id, "wheel", int(LOGO.size.x), _picture_ready.bind(_logo, true))
	request_art(id, "thumbnail", int(BOX.size.x * 1.5), _picture_ready.bind(_box, false))
	if quality != "light":
		request_art(id, "fanart", 960, _picture_ready.bind(_backdrop, false))


## A description as one paragraph: its line breaks and runs of spaces made single spaces, a
## trailing "..." (scrapers' cut) dropped.
static func _one_paragraph(text: String) -> String:
	var out := RegEx.create_from_string("\\s+").sub(text, " ", true).strip_edges()
	while out.ends_with("...") or out.ends_with("…"):
		out = out.trim_suffix("...").trim_suffix("…").strip_edges()
	return out


## The player's record with a game: how long, how often; or that it is new to them.
static func _played(game: Dictionary) -> String:
	var count := int(game.get("playCount", 0))
	if count == 0:
		return "Never played"
	var seconds := int(game.get("gameTime", 0))
	var bits: Array[String] = []
	if seconds >= 60:
		bits.append("%dh %02dm" % [seconds / 3600, seconds / 60 % 60] if seconds >= 3600 else "%d min" % (seconds / 60))
	bits.append("once" if count == 1 else "%d times" % count)
	return "Played " + ", ".join(bits)


## A picture of the details arrived: shown, faded in, if its game is still the one wanted (its
## logo standing in for the title).
func _picture_ready(game_id: int, texture: Texture2D, where: TextureRect, is_logo: bool) -> void:
	if game_id != _art_wanted or not _details.visible:
		return
	where.texture = texture
	if is_logo:
		_title.visible = false
	where.modulate.a = 0.0
	where.create_tween().tween_property(where, "modulate:a", 1.0, MOVE * 2)
