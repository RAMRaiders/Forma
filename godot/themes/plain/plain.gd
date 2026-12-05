# Plain: Forma's own look, built in, the one every box starts with. A cross: the groups run
# across a band near the top, the selected one standing at a fixed column; what is in it runs
# down that column, the selected one at a fixed row, its art to the right. A kind opened, the
# band goes up and its systems run down under it; left and right go on to the next kind's. A
# system opened, its games run down the same way, the kinds still across. Under it all a deep
# blue background with soft bands of light, drawn once at start into a small picture: the box
# draws nothing while nothing moves. Only position, scale and opacity move, on the GPU.
# Resting on a game, its details come in by themselves under its picture: who made it, its
# rating, the player's record with it and what it is about, its fan art faint behind; what the
# list already says (its name, year, genre, players) is not said again. Nothing of it is read
# while the list moves.
extends FormaTheme

## The column the selected group and the games stand in, and the band's height.
const COLUMN_X := 560.0
## The band of groups in the middle of the screen; over a game list it goes up.
const BAR_Y := 330.0
const BAR_Y_GAMES := 120.0
const GROUP_GAP := 330.0
const GROUP_SIZE := Vector2(440, 110)
const GROUPS_SHOWN := 5
const OTHER_SCALE := 0.62

const LIST_X := 340.0
const ROW_WIDTH := 640.0
## The list's first row, just under the band: the selection goes down from it, and the list
## scrolls once rows are above it.
const LIST_TOP := 250.0
const ROW_HEIGHT := 62.0
const ROWS_ABOVE := 3
const ROWS_BELOW := 7
## Under the selected game, its facts: the rows after it start this much lower.
const FACTS_GAP := 46.0
const ART := Rect2(1180, 250, 640, 450)
const ART_WIDTH := 660
const MOVE := 0.2
## How long the selection rests on a game before its details come in.
const DETAILS_AFTER := 0.6
## The details under the picture (or video): a row of facts, each named, then a few lines of
## what it is about; its fan art over the right of the screen.
const FACTS := Rect2(1180, 728, 640, 56)
const ABOUT := Rect2(1180, 802, 640, 90)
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
## The levels above the one showing (FormaTheme.show_path); the band shows the nearest of them
## that runs across when what shows runs down.
var _parents: Array = []
## The groups running down the column under the band (a kind's systems); empty when the groups
## showing are the band's own.
var _column: Array = []
## What the band holds now, to keep it as it is when it is shown again.
var _band_holds := ""
var _group_info: Label

var _games_view: Control
var _list: Control
var _rows: Array[Label] = []
var _facts: Label
var _art: TextureRect
var _games: Array = []
## The row selected in the list (a game, or a system in a kind's column); -1 when none yet.
var _row_index := -1
var _art_wanted := -1
var _details: Control
var _backdrop: TextureRect
var _details_facts: HBoxContainer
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
	_backdrop.self_modulate = Color(0.62, 0.72, 1.0, 0.34)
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
	_facts.position = Vector2(LIST_X, LIST_TOP + ROW_HEIGHT - 6)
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
	if _row_index >= 0 and _row_index < _column.size() and str(_column[_row_index].get("key", "")) == system:
		_show_system_art(system)


## The materials that draw a logo white (or a badge's lettering bright), made once.
func _logo_materials() -> void:
	if _logo_plain != null:
		return
	var shader: Shader = load("res://themes/plain/logo.gdshader")
	_logo_plain = ShaderMaterial.new()
	_logo_plain.shader = shader
	_logo_badge = ShaderMaterial.new()
	_logo_badge.shader = shader
	_logo_badge.set_shader_parameter("badge", true)


func _put_logo(label: Label, system: String) -> void:
	var made = _logos.get(system)
	if not made is Dictionary:
		return
	_logo_materials()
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


func show_path(parents: Array) -> void:
	_parents = parents


## A kind's systems run down under the band; systems at the top of a view run across.
func groups_down(group_by: String) -> bool:
	return group_by == "system" and not _parents.is_empty()


## Down (or up) on a kind brings its systems down under it.
func down_opens(group_by: String) -> bool:
	return group_by == "hardware"


## The level the band shows when what shows runs down: the nearest above that runs across.
func _band_level() -> Dictionary:
	for i in range(_parents.size() - 1, -1, -1):
		var level: Dictionary = _parents[i]
		if not (level.groupBy == "system" and i > 0):
			return level
	return {}


func show_screen(which: String) -> void:
	# A list shows under the band: games, or a kind's systems.
	var games := which == "games" or (which == "groups" and not _column.is_empty())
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
	if which != "games":
		_details_turn += 1
		_hide_details()
	_place_groups(_group_index, true)


func show_groups(items: Array, group_by: String) -> void:
	if groups_down(group_by):
		# The kinds stay across (sliding to the one opened); its systems run down the column.
		var band := _band_level()
		_fill_band(band.items, band.groupBy)
		_group_index = band.index
		_place_groups(_group_index, true)
		_column = items
		_row_index = -1
		return
	_column = []
	_fill_band(items, group_by)


## The band's groups, made again only when they are not the ones it holds already.
func _fill_band(items: Array, group_by: String) -> void:
	var holds := group_by + ":" + ",".join(items.map(func(item: Dictionary) -> String: return str(item.get("key", item.get("id", "")))))
	if holds == _band_holds and _groups.size() == items.size():
		return
	_band_holds = holds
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
	if not _column.is_empty():
		_select_system(index, animate)
		return
	_group_index = index
	_place_groups(index, animate)
	if index < 0 or index >= _items.size():
		return
	_group_info.text = " · ".join(_group_words(_items[index], _group_by))


## What a group is, in a few words: a system its maker, year and games; a kind its systems.
func _group_words(item: Dictionary, group_by: String) -> Array[String]:
	var bits: Array[String] = []
	# A system says its maker and year.
	var system := system_of(item, group_by)
	if system.get("maker", "") != "":
		bits.append(system.maker)
	if system.get("year", 0) > 0:
		bits.append(str(system.year))
	# A kind says how many systems it has.
	if group_by == "hardware":
		var count := systems_of_kind(str(item.get("key", ""))).size()
		if count > 0:
			bits.append("1 system" if count == 1 else "%d systems" % count)
	if item.has("gameCount"):
		bits.append("1 game" if item.gameCount == 1 else "%s games" % number(item.gameCount))
	elif item.get("description") is String:
		bits.append(item.description)
	return bits


## A system of the kind's column selected: its row, its words under it, its logo to the right.
func _select_system(index: int, animate: bool) -> void:
	if index < 0 or index >= _column.size():
		return
	var item: Dictionary = _column[index]
	_place_rows(_column, index, animate, func(entry: Dictionary) -> String: return item_name(entry))
	_facts.text = " · ".join(_group_words(item, "system"))
	_art_wanted = -1
	_show_system_art(str(item.get("key", "")))


## A system's logo in the picture's place, white, at its own size; made first if it is not.
func _show_system_art(system: String) -> void:
	_art.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	_art.texture = null
	_art.material = null
	var made = _logos.get(system)
	if made is Dictionary:
		_logo_materials()
		_art.texture = made.texture
		_art.material = _logo_badge if made.badge else _logo_plain
	elif not _logos.has(system) and system_logo_file(system) != "":
		_logos[system] = null
		_decoding.append(WorkerThreadPool.add_task(_make_logo.bind(system, system_logo_file(system))))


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
	_row_index = -1
	_column = []
	# The band shows the level that runs across above: the kinds, over a system's games.
	var band := _band_level()
	if not band.is_empty():
		_fill_band(band.items, band.groupBy)
		_group_index = band.index


func page_size() -> int:
	return ROWS_BELOW + 1


func select_game(index: int, animate: bool) -> void:
	if _games.is_empty():
		return
	_place_rows(_games, index, animate, _line)
	var g: Dictionary = _games[index]
	_facts.text = " · ".join(game_facts(g))
	_art_wanted = g.id
	_art.texture = null
	_art.material = null
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	request_art(g.id, "image", ART_WIDTH, _art_ready)
	_details_turn += 1
	var turn := _details_turn
	_hide_details()
	get_tree().create_timer(DETAILS_AFTER).timeout.connect(func() -> void:
		if turn == _details_turn and _games_view.visible and _column.is_empty():
			_show_details(g))


## The list down the column at `index` of `entries`, each row's words from `line`: the selected
## row larger at its fixed place, the others fainter away from it; sliding a row when it moves.
func _place_rows(entries: Array, index: int, animate: bool, line: Callable) -> void:
	var moved := index - _row_index if _row_index >= 0 else 0
	# Rows above the selected one: as many as there are, up to ROWS_ABOVE; then the list scrolls.
	var lead := mini(index, ROWS_ABOVE)
	var scrolled := moved != 0 and lead == ROWS_ABOVE and mini(_row_index, ROWS_ABOVE) == ROWS_ABOVE
	_row_index = index
	var selected_y := LIST_TOP + lead * ROW_HEIGHT
	_facts.position.y = selected_y + ROW_HEIGHT - 6
	for i in _rows.size():
		var at := index - lead + i
		var row := _rows[i]
		var offset := i - lead
		row.visible = at >= 0 and at < entries.size()
		if not row.visible:
			continue
		row.text = line.call(entries[at])
		var y := selected_y + offset * ROW_HEIGHT + (FACTS_GAP if offset > 0 else 0.0)
		row.position = Vector2(LIST_X, y)
		row.scale = Vector2.ONE * (1.25 if offset == 0 else 1.0)
		row.modulate.a = 1.0 if offset == 0 else maxf(0.18, 0.7 - 0.12 * absi(offset))
	# The list slides by the rows moved (one at most, so a page does not fly) when it scrolls.
	if animate and scrolled:
		_list.position.y = clampf(moved, -1, 1) * ROW_HEIGHT
		_list.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
			.tween_property(_list, "position:y", 0.0, MOVE * 0.7)
	else:
		_list.position.y = 0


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
	_details_facts = HBoxContainer.new()
	_details_facts.position = FACTS.position
	_details_facts.size = FACTS.size
	_details_facts.add_theme_constant_override("separation", 44)
	_details_facts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_child(_details_facts)
	_about = _label(20, DIM)
	_about.position = ABOUT.position
	_about.size = ABOUT.size
	_about.clip_text = false
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about.max_lines_visible = 3
	_details.add_child(_about)


func _hide_details() -> void:
	_details.visible = false
	_backdrop.texture = null


## The selected game's details: its facts and words at once, its fan art when it is ready.
func _show_details(game: Dictionary) -> void:
	for old in _details_facts.get_children():
		old.queue_free()
	var developer = game.get("developer")
	var publisher = game.get("publisher")
	if developer is String and developer != "":
		_add_fact("Developer", developer)
	if publisher is String and publisher != "" and publisher != developer:
		_add_fact("Publisher", publisher)
	var rating = game.get("rating")
	if rating is float or rating is int:
		var stars := clampi(roundi(float(rating) * 5.0), 0, 5)
		_add_fact("Rating", "★".repeat(stars) + "☆".repeat(5 - stars))
	_add_fact("Played", _played(game))
	var about = game.get("description")
	_about.text = _one_paragraph(about) if about is String else ""
	_details.modulate.a = 0.0
	_details.visible = true
	_details.create_tween().tween_property(_details, "modulate:a", 1.0, MOVE)
	if quality != "light":
		request_art(game.id, "fanart", 960, _backdrop_ready)


## One of the details' facts: its name, small and faint, over it.
func _add_fact(name: String, value: String) -> void:
	var fact := VBoxContainer.new()
	fact.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fact.add_theme_constant_override("separation", 0)
	# Sized to their words (Plain's labels clip, which in a row leaves them no width).
	var named := _label(16, DIM)
	named.clip_text = false
	named.text = name.to_upper()
	fact.add_child(named)
	var said := _label(22, TEXT)
	said.clip_text = false
	said.text = value
	fact.add_child(said)
	_details_facts.add_child(fact)


## The game's fan art arrived: faded in behind, if its game is still the one wanted.
func _backdrop_ready(game_id: int, texture: Texture2D) -> void:
	if game_id != _art_wanted or not _details.visible:
		return
	_backdrop.texture = texture
	_backdrop.modulate.a = 0.0
	_backdrop.create_tween().tween_property(_backdrop, "modulate:a", 1.0, MOVE * 2)


## A description as one paragraph: its line breaks and runs of spaces made single spaces, a
## trailing "..." (scrapers' cut) dropped.
static func _one_paragraph(text: String) -> String:
	var out := RegEx.create_from_string("\\s+").sub(text, " ", true).strip_edges()
	while out.ends_with("...") or out.ends_with("…"):
		out = out.trim_suffix("...").trim_suffix("…").strip_edges()
	return out


## The player's record with a game: how long, or how often; or that it is new to them.
static func _played(game: Dictionary) -> String:
	var count := int(game.get("playCount", 0))
	if count == 0:
		return "Never"
	var seconds := int(game.get("gameTime", 0))
	if seconds >= 3600:
		return "%dh %02dm" % [seconds / 3600, seconds / 60 % 60]
	if seconds >= 60:
		return "%d min" % (seconds / 60)
	return "Once" if count == 1 else "%d times" % count
