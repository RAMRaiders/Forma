# Plain: Forma's own look, built in, the one every box starts with. A cross that stays put: the
# selected one at a fixed column, named under its picture. Browsing starts on the categories
# (kinds of system), in a row of their own on the screen's middle, nothing under them. A or down
# opens one: the categories go up and smaller, and its systems come in across a band on the
# middle (LB and RB still step the categories). A or down again opens a system: the band goes
# up and smaller in turn, and its games come in down the column, the selected row growing at a
# fixed place under the band, the rows before it going up out of sight. Left and right there
# go on to the next system's games, the band following; up comes back out, a row at a time.
#
# A system's row has its logo; a game's its own logo (its wheel, or marquee) where it has one.
# Resting on a game, its picture fills the screen behind, and its details come in on the right;
# its video, once it comes, takes the picture's place, full screen under a veil.
#
# Under it all a background in the month's colour (or blue), with soft bands of light, drawn once
# at start into a small picture: the box draws nothing while nothing moves. Only position, scale
# and opacity move, with short tweens, on the GPU; at `light` (a Pi 4) nothing moves by itself.
extends FormaTheme

## The selected group's centre, across, and the band's height: the cross's middle.
const COLUMN_X := 470.0
const BAND_Y := 300.0
## A group's box in the band, the gap between groups (pictures, logos or words), the others' size.
const CELL := Vector2(220, 110)
const GAP_PICTURE := 200.0
const GAP_LOGO := 290.0
const GAP_WORDS := 330.0
const OTHER_SCALE := 0.7
const KIND_HEIGHT := 84.0
## The box a system's logo fits in, in the band (a row shows it smaller).
const LOGO_SIZE := Vector2(240, 80)

## The rows: their picture's box, where the words start, their height. The selected row's top
## under the band; its facts under it, so the rows after it start lower. The rows before it run
## up from just above the band.
const ROW_X := COLUMN_X - 70.0
const ICON := Vector2(140, 72)
const WORDS_X := 164.0
## A system row's name: clear of the picture on the right, at the selected row's size.
const WORDS_WIDTH := (PANEL_X - 40 - ROW_X) / SELECTED_SCALE - WORDS_X
const ROW_HEIGHT := 104.0
const ROW_WIDTH := 860.0
const SELECTED_Y := 340.0
const SELECTED_SCALE := 1.2
## A gap under the selected row, for its larger size.
const SELECTED_GAP := ROW_HEIGHT * (SELECTED_SCALE - 1.0) / 2.0 + 30.0
## A game's logo in its row: alone there, so wider than a system's icon. Logos and names are
## centred on GAME_AXIS (from the row's left), the selected row growing about it too.
const GAME_LOGO := Vector2(400, 76)
const GAME_AXIS := 170.0
## A game's name where it has no logo: as wide as this, centred on GAME_AXIS too.
const GAME_WORDS := 560.0
## The selected game's name and facts, in the info zone on the right, over its box.
## The selected game's name: one line, or two where it is long, its last line always just above
## its facts (a second line goes up).
const TITLE := Rect2(PANEL_X, 88, 560, 100)
const TITLE_FACTS := Rect2(PANEL_X, 192, 560, 32)
const ABOVE_Y := 160.0
## Rows passed go up out of sight: the band and the categories are above.
const ROWS_ABOVE := 0
const ROWS_BELOW := 6
## A game's picture in its row: its logo (scrapers call it the wheel; a few gamelists only a
## marquee), the first of these it has. None where it has neither.
const ROW_ART: Array[String] = ["wheel", "marquee"]
## The categories (kinds of system) in a row of their own above the band, the selected one
## at the column: its centre's height once a category is open, a category's cell, the gap
## between them.
const CATS_Y := 135.0
const CAT_CELL := Vector2(200, 96)
const CAT_GAP := 220.0
## The row the selection is on sits on the cross's middle (BAND_Y): the categories while they
## are chosen from, nothing under them yet. Opening one (A or down) sends them up and smaller,
## and its systems come in on the band; opening a system sends the band up and smaller in turn,
## the categories further still, and its games come in under it.
const CATS_FOCUS_Y := BAND_Y
const CATS_AWAY_SCALE := 0.7
const CATS_HIGH_Y := 82.0
const CATS_HIGH_SCALE := 0.55
const BAND_HIGH_Y := 215.0
## Under the categories, their groups (a kind's systems) run down the column instead: the
## selected one under the categories, the rest below it, a little apart. Opening one moves the
## column to the left, smaller, only the opened one seen, level with the selected row: its games
## run down where it was.
const DOWN_GAP := 112.0
const DOWN_SELECTED_GAP := 46.0
const DOWN_SHOWN := 6
const PARKED_X := 190.0
const PARKED_SCALE := 0.62
const PARKED_Y := SELECTED_Y + ROW_HEIGHT / 2.0
## The selected group's few words, beside it while the groups run down.
const DOWN_CAPTION_X := COLUMN_X + (GAP_LOGO - 30.0) * FOCUS_SCALE / 2.0 + 24.0
const AWAY_SCALE := 0.75
## The selected group on the band while the selection is on it: bigger than a category.
const FOCUS_SCALE := 1.3
## The soft light behind what is selected, on the row the selection is on.
const SPOT_CATS := Vector2(400, 220)
const SPOT_BAND := Vector2(520, 210)
## The light across the selected row of a list, under it all.
## A soft rounded plate, hugging what the selected row shows (its logo or its name), a little
## past it all round.
const BAR_PAD := Vector2(22, 12)
const BAR_HEIGHT := ROW_HEIGHT * SELECTED_SCALE + 2 * BAR_PAD.y
const BAR_Y := SELECTED_Y + ROW_HEIGHT / 2.0 - BAR_HEIGHT / 2.0
const BAR_MIN_WIDTH := 220.0
## How far the selection's light spreads past what is selected, fading to nothing.
const GLOW_PAD := Vector2(80, 14)
## The list's moves: a little longer than MOVE, slowing smoothly to a stop.
const LIST_MOVE := 0.28

## The details keep within the screen's safe area (96 px from its sides): from PANEL_X on. The
## list's names stop short of them.
const PANEL_X := 1264.0
const MOVE := 0.18
## How long the selection rests before a game's details come in.
const DETAILS_AFTER := 0.6
## Under the game's name and facts: what it has (favourite, manual, achievements), a line of
## tags; then a row: its box, big, set on its top-left corner whatever its shape, and beside it
## its facts, one a line (a long one is cut short, never pushed off). Under them, across: its
## words, going up a few lines at a time when they are more.
const MARKS := Rect2(PANEL_X, 236, 560, 30)
const BOX := Rect2(PANEL_X, 284, 250, 350)
const SIDE := Rect2(PANEL_X + 280, 284, 280, 350)
const FACT_WIDTH := 280.0
const FACTS := 6
const ABOUT := Rect2(PANEL_X, 660, 560, 326)
## A region's flag beside its name, a little taller than the words are.
const FLAG := Vector2(30, 20)
## The most flags a fact shows (a region: `us, eu, jp`).
const FLAGS_SHOWN := 5
## The age label, at the title's right end: the title is narrower while it shows.
const AGE_LABEL := Rect2(PANEL_X + 560 - 64, 142, 64, 78)
const AGE_GAP := 16.0
## The words rest this long before going up, and again after each step; at their end, back to
## their start.
## The words rest this long for each line newly in their window, and at least ABOUT_REST.
const ABOUT_LINE_TIME := 1.6
const ABOUT_REST := 6.0
const ABOUT_STEP_TIME := 0.6
const BACKDROP := Rect2(0, 0, 1920, 1080)

const TEXT := Color("f4f7ff")
const DIM := Color(0.88, 0.92, 1.0, 0.62)


## One row down the column: its picture and its words. `key` says what it shows.
class Row extends Control:
	var icon: TextureRect
	var words: Label
	var key := ""
	var tween: Tween


## Where the trail starts, top left (after who is playing, when one is shown).
const TRAIL_X := 96.0
## The background picture (half the screen's size, stretched: it is soft anyway).
const BACKGROUND_SIZE := Vector2i(960, 540)
var _background: TextureRect
## While a game's video plays full screen behind everything, the background gives way to it and
## this darkens it, evenly: as much as a game's picture is (BEHIND_DIM), so the two look alike.
var _veil: ColorRect
## How much a game's picture or video behind is darkened, the whole screen alike.
const BEHIND_DIM := 0.45
## The background and the veil crossing over as a video comes in.
var _video_fade: Tween
const VIDEO_FADE := 0.6
var _clock: Label
## Breadcrumbs, top left, level with the clock.
var _trail: Label
var _trail_labels: Array = []
var _font: FontVariation

var _band: Control
var _groups: Array[Control] = []
## Systems' logos made white, by system: made once, off the main thread.
var _logos := {}
## Kinds' pictures, by kind.
var _kinds := {}
var _items: Array = []
var _group_by := ""
var _group_index := 0
var _caption: Label
## The levels above the one showing (FormaTheme.show_path): over games, the band shows the
## groups they are in.
var _parents: Array = []
## The categories' row: its cells, what they are, the one selected, its name under it.
var _cats: Control
var _cat_cells: Array[Control] = []
var _cat_keys := ""
var _cat_index := 0
var _cat_name: Label
## Under the selected category's name, while the selection is on the categories: its games.
var _cat_more: Label
var _cat_items: Array = []
var _spot: TextureRect
var _bar: Control
var _bar_tween: Tween
var _light_tween: Tween
var _band_tween: Tween
var _cats_tween: Tween
## Under the selected system's name: its maker, year and games.
var _caption_more: Label
## Where the selection is: on the categories' row, or on the band (or under it).
var _cats_focused := false
var _band_focused := true
## A level was just shown (opened or come back to): its first selection moves into place, as
## every step does, though Forma gives it without moving.
var _entering := false
## How far below its place a row that comes in starts.
const RISE_IN := 80.0
## What the band holds now, to keep it as it is when it is shown again.
var _band_holds := ""

## What runs down the column: a group's games (`_entries_kind` `games`), once it is opened.
## `_row_index` is the selected one, -1 before one is.
var _entries: Array = []
var _entries_kind := ""
var _row_index := -1
var _rows_layer: Control
var _rows := {}
var _spare: Array[Row] = []
var _facts: Label
var _title: Label
var _message: Label
## Counts selections: pictures and details asked for an earlier one are dropped.
var _turn := 0

var _games_view: Control
## The selected game: its picture and details, asked for, come in only while it still is.
var _art_wanted := -1
var _details: Control
var _backdrop: TextureRect
## The picture before, under the one fading in: one picture gives way to the next, the
## background never seen between them.
var _backdrop_under: TextureRect
## The game whose picture `_backdrop` holds; -1 for none.
var _backdrop_game := -1
var _backdrop_tween: Tween
## A game with no picture: the one before fades away once the selection has rested this long.
const BACKDROP_LET_GO := 0.7
var _details_facts: GridContainer
## Its facts' cells, made once (developer, publisher, rating, played): showing a game only
## changes their words and hides the ones it has nothing for. Making them each time cost
## 1–4 ms on a Pi 5 at light.
var _fact_cells: Array[VBoxContainer] = []
var _facts_shown := 0
var _about: Label
var _about_clip: Control
var _about_turn := 0
var _box: TextureRect
var _age_label: PanelContainer
## What the game has, as small tags: favourite, manual, achievements.
var _marks: HFlowContainer
## Its tags, made once: favourite, manual, achievements, each its icon and words.
var _mark_tags: Array[PanelContainer] = []
var _mark_words: Array[Label] = []
## The tags' icons, drawn from SVG once: a star, a book, a trophy.
## The marks' icons, in their order: its release (a cartridge), favourite, manual, achievements.
const MARK_ICONS := [
	["M7 2.5h10a2 2 0 0 1 2 2v15a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-15a2 2 0 0 1 2-2z M8.5 6v6h7V6z M8 16.5v2h8v-2z", "d9dee6", "8f99a8"],
	["M12 2.5l2.9 6 6.6.9-4.8 4.6 1.2 6.5L12 17.4l-5.9 3.1 1.2-6.5L2.5 9.4l6.6-.9z", "ffe08a", "e0a526"],
	["M2.5 5c3.2-1.3 6.4-1.1 8.8.9V20.3c-2.4-1.7-5.6-1.9-8.8-.9z M12.7 5.9C15.1 3.9 18.3 3.7 21.5 5v14.4c-3.2-1-6.4-.8-8.8.9z", "a9d8ff", "4a8fe0"],
	["M6 2.5h12v2h3.5v3.2c0 3-2.3 5.4-5.2 5.6a5.6 5.6 0 0 1-3.1 2.4V18h3.3v2.2H7.5V18h3.3v-2.3a5.6 5.6 0 0 1-3.1-2.4C4.8 13.1 2.5 10.7 2.5 7.7V4.5H6z M4.6 6.6v1.1c0 1.7 1.1 3.1 2.6 3.5A8.4 8.4 0 0 1 6.2 6.6z M19.4 6.6h-1.6a8.4 8.4 0 0 1-1 4.6c1.5-.4 2.6-1.8 2.6-3.5z M6.5 21h11v1.8h-11z", "ffe08a", "e0a526"],
]
const MARK_ICON_SIZE := 20.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Forma's font, a little lighter.
	_font = FontVariation.new()
	_font.base_font = ThemeDB.fallback_font
	_font.variation_embolden = -0.25
	theme = Theme.new()
	theme.default_font = _font
	_background = TextureRect.new()
	_background.size = Vector2(1920, 1080)
	_background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background.stretch_mode = TextureRect.STRETCH_SCALE
	_background.material = _dithered()
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)
	_veil = ColorRect.new()
	_veil.color = Color(0, 0, 0, BEHIND_DIM)
	_veil.size = Vector2(1920, 1080)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil.visible = false
	add_child(_veil)
	_paint_background()

	_clock = _label(28, Color(TEXT, STILL_WHITE))
	_clock.position = Vector2(1480, 22)
	_clock.size = Vector2(380, 40)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(_clock)
	_trail = _label(24, DIM)
	_trail.position = Vector2(TRAIL_X, 26)
	_trail.size = Vector2(1100, 36)
	add_child(_trail)
	_spot = TextureRect.new()
	_spot.texture = _glow_texture()
	_spot.material = _dithered()
	_spot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_spot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spot.modulate.a = 0.0
	add_child(_spot)
	_cats = Control.new()
	_cats.position = Vector2(0, CATS_Y)
	_cats.pivot_offset = Vector2(COLUMN_X, 0)
	_cats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cats)
	_cat_name = _label(26, TEXT)
	_cat_name.position = Vector2(COLUMN_X - 150, CAT_CELL.y / 2 + 2)
	_cat_name.size = Vector2(300, 36)
	_cat_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cats.add_child(_cat_name)
	_cat_more = _label(20, DIM)
	_cat_more.position = Vector2(COLUMN_X - 200, CAT_CELL.y / 2 + 36)
	_cat_more.size = Vector2(400, 28)
	_cat_more.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cats.add_child(_cat_more)
	var tick := Timer.new()
	tick.wait_time = 10.0
	tick.timeout.connect(_tick)
	add_child(tick)
	tick.start()
	_tick()

	_games_view = Control.new()
	_games_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_games_view.visible = false
	add_child(_games_view)
	_backdrop_under = _backdrop_layer()
	_backdrop = _backdrop_layer()
	_make_details()
	# The selected game's name and facts on the right: its row shows only its logo, if it has one.
	_title = _label(36, TEXT)
	_title.position = TITLE.position
	_title.size = TITLE.size
	_title.clip_text = false
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.max_lines_visible = 2
	_title.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_title.add_theme_constant_override("line_spacing", -4)
	_games_view.add_child(_title)
	_facts = _label(22, DIM)
	_facts.position = TITLE_FACTS.position
	_facts.size = TITLE_FACTS.size
	_games_view.add_child(_facts)

	_band = Control.new()
	_band.position = Vector2(0, BAND_Y)
	_band.pivot_offset = Vector2(COLUMN_X, 0)
	_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.visible = false
	add_child(_band)
	_caption = _label(28, TEXT)
	_caption.position = Vector2(COLUMN_X - 300, 58)
	_caption.size = Vector2(600, 40)
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_band.add_child(_caption)
	_caption_more = _label(22, DIM)
	_caption_more.position = Vector2(COLUMN_X - 300, 93)
	_caption_more.size = Vector2(600, 30)
	_caption_more.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_band.add_child(_caption_more)

	# The selection: a soft light behind it, no edge, and a thin line of light under it.
	_bar = Control.new()
	_bar.position = Vector2(ROW_X - GLOW_PAD.x, BAR_Y - GLOW_PAD.y)
	_bar.size = Vector2(BAR_MIN_WIDTH, BAR_HEIGHT + 2 * GLOW_PAD.y)
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var light := Gradient.new()
	light.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	light.colors = PackedColorArray([Color(1, 1, 1, 0.2), Color(1, 1, 1, 0.08), Color(1, 1, 1, 0)])
	var glow := GradientTexture2D.new()
	glow.gradient = light
	glow.width = 256
	glow.height = 64
	glow.fill = GradientTexture2D.FILL_RADIAL
	glow.fill_from = Vector2(0.5, 0.5)
	glow.fill_to = Vector2(1.0, 0.5)
	var behind := TextureRect.new()
	behind.texture = glow
	behind.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	behind.stretch_mode = TextureRect.STRETCH_SCALE
	behind.set_anchors_preset(Control.PRESET_FULL_RECT)
	behind.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.add_child(behind)
	var line := Gradient.new()
	line.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	line.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0.6), Color(1, 1, 1, 0)])
	var line_texture := GradientTexture2D.new()
	line_texture.gradient = line
	line_texture.width = 256
	line_texture.height = 1
	var under := TextureRect.new()
	under.texture = line_texture
	under.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	under.stretch_mode = TextureRect.STRETCH_SCALE
	under.anchor_left = 0.18
	under.anchor_right = 0.82
	under.anchor_top = 1.0
	under.anchor_bottom = 1.0
	under.offset_top = -GLOW_PAD.y - 4
	under.offset_bottom = -GLOW_PAD.y - 2
	under.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.add_child(under)
	_bar.modulate.a = 0.0
	add_child(_bar)

	_rows_layer = Control.new()
	_rows_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_rows_layer)
	# The rows, made now: browsing only moves and fills them.
	for i in ROWS_ABOVE + ROWS_BELOW + 8:
		var row := _make_row()
		row.visible = false
		_spare.append(row)
	_message = _label(28, DIM)
	_message.position = Vector2(ROW_X + WORDS_X, SELECTED_Y)
	_message.size = Vector2(ROW_WIDTH - WORDS_X, ROW_HEIGHT)
	_message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_rows_layer.add_child(_message)


# --- The background ----------------------------------------------------------------------------

## The strip of screen the moving bands cross (fractions of its height), and the size of their
## picture, drawn once.
const BANDS_TOP := 0.30
const BANDS_HEIGHT := 0.56
const BANDS_PICTURE := Vector2i(1024, 256)
## The month's colours: hue and how strong, January first. `blue` is Plain's own.
const MONTHS := [[0.60, 0.12], [0.12, 0.70], [0.33, 0.62], [0.93, 0.45], [0.24, 0.66],
	[0.78, 0.55], [0.50, 0.75], [0.57, 0.72], [0.73, 0.60], [0.08, 0.75], [0.03, 0.58],
	[0.99, 0.74]]
const BLUE := [0.615, 0.82]
## Gradient and moving bands, drawn small for each frame; null at light.
var _sky: SubViewport
var _bands_material: ShaderMaterial
## The bands' strip in `_sky`: faded out while a game's picture shows.
var _bands_strip: ColorRect
## At light, the background painted without its bands: shown while a game's picture shows.
var _plain_sky: Texture2D
var _banded_sky: Texture2D
var _time := randf_range(0.0, 1000.0)
## At light, where the bands are painted still: where along their waves they are.
var _phase := randf_range(0.0, TAU)
## OLED screens keep what stays lit in one place too long. The bands' bright lines start
## somewhere else each time, and move on a little every few minutes with nobody pressing
## (drawn once each time). What is always in the same place (the clock, the categories'
## pictures, the status) is never full white.
const SHIFT_EVERY := 180.0
const STILL_WHITE := 0.85
var _last_shift := 0
## The month the background was painted for (it changes colour with it).
var _painted_month := 0
## The bands move while someone uses Forma: a minute after the last press they slow to a stop
## (nothing drawn from then on), and move again at the next.
const STILL_AFTER := 60.0
const BANDS_SPEED := 4.0
const SETTLE := 2.0
var _last_press := 0
const BANDS_HALF_AFTER := 1.5
var _since_bands := 0.0
var _video_on := false
var _resting := false


## The background's three colours (top, bottom, the bands'), for the month or blue.
func _colours() -> Array[Color]:
	var month: int = Time.get_date_dict_from_system().month
	var hue_strength: Array = BLUE if setting("colour") == "blue" else MONTHS[month - 1]
	var h: float = hue_strength[0]
	var s: float = hue_strength[1]
	return [Color.from_hsv(h, s, 0.17), Color.from_hsv(h, s * 0.9, 0.42),
		Color.from_hsv(h, s * 0.22, 1.0)]


## Draws the background off screen, small. At `light` (a Pi 4) once, the bands in it, still.
## Above it, the gradient is drawn once and the bands move over it: the two are drawn together,
## small, for each frame (`_sky`), and shown as the background, scaled up.
func _paint_background() -> void:
	_painted_month = Time.get_date_dict_from_system().month
	var colours := _colours()
	var moving := quality != "light"
	var gradient := await _paint(BACKGROUND_SIZE, "res://themes/plain/waves.gdshader", {
		"band_strength": 0.0 if moving else 1.0, "phase": _phase, "top_color": colours[0],
		"bottom_color": colours[1], "band_color": colours[2] })
	if gradient == null:
		return
	if _sky != null:
		_place_backdrop(null)
		_sky.queue_free()
		_sky = null
	if not moving:
		_banded_sky = ImageTexture.create_from_image(gradient)
		var plain := await _paint(BACKGROUND_SIZE, "res://themes/plain/waves.gdshader", {
			"band_strength": 0.0, "phase": _phase, "top_color": colours[0],
			"bottom_color": colours[1], "band_color": colours[2] })
		_plain_sky = ImageTexture.create_from_image(plain) if plain != null else _banded_sky
		_background.texture = _plain_sky if _backdrop.texture != null else _banded_sky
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
	_bands_material.set_shader_parameter("band_color", colours[2])
	_bands_material.set_shader_parameter("time", _time)
	var strip := ColorRect.new()
	strip.position = Vector2(0, BANDS_TOP * BACKGROUND_SIZE.y)
	strip.size = Vector2(BACKGROUND_SIZE.x, BANDS_HEIGHT * BACKGROUND_SIZE.y)
	strip.material = _bands_material
	_sky.add_child(strip)
	_bands_strip = strip
	add_child(_sky)
	_place_backdrop(_sky)
	_background.texture = _sky.get_texture()


## One of the game's pictures behind: stretched to the screen, as its video is (nothing cut),
## darkened as its video is (BEHIND_DIM), its colours kept, the whole screen alike.
func _backdrop_layer() -> TextureRect:
	var layer := TextureRect.new()
	layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	layer.stretch_mode = TextureRect.STRETCH_SCALE
	layer.position = BACKDROP.position
	layer.size = BACKDROP.size
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.self_modulate = Color(1, 1, 1).darkened(BEHIND_DIM)
	_games_view.add_child(layer)
	return layer


## A game's art behind is drawn into the small background picture where there is one (not at
## light), not as a full-screen layer of its own: on a Pi 5 at 1080p, a second full-screen layer
## fading in made every frame of it 23–32 ms. Small, it costs a quarter of the pixels, and the
## screen still draws one picture behind everything. `into` null: back on the games' view.
func _place_backdrop(into: SubViewport) -> void:
	# The one before under, the one coming in over it.
	for i in 2:
		var layer: TextureRect = [_backdrop_under, _backdrop][i]
		var parent := layer.get_parent()
		if parent:
			parent.remove_child(layer)
		if into:
			into.add_child(layer)
			layer.position = Vector2.ZERO
			layer.size = Vector2(BACKGROUND_SIZE)
		else:
			_games_view.add_child(layer)
			_games_view.move_child(layer, i)
			layer.position = BACKDROP.position
			layer.size = BACKDROP.size
	_art_drawn = []


## What the background picture holds of the game's art: drawn again when that changes (a new
## picture, a step of its fade).
var _art_drawn := []


func _draw_art_into_sky() -> void:
	if _backdrop.get_parent() != _sky:
		return
	var now := [_backdrop.texture, _backdrop.modulate.a, _backdrop_under.texture, _backdrop_under.modulate.a]
	if now == _art_drawn:
		return
	_art_drawn = now
	# The bands give way to the game's pictures.
	var covered := maxf(_backdrop.modulate.a if _backdrop.texture != null else 0.0,
		_backdrop_under.modulate.a if _backdrop_under.texture != null else 0.0)
	_bands_strip.modulate.a = 1.0 - covered
	_sky.render_target_update_mode = SubViewport.UPDATE_ONCE
	_background.queue_redraw()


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
	if _sky == null:
		return
	_draw_art_into_sky()
	if _resting or _video_on or not _clock.visible or not is_visible_in_tree():
		return
	var idle := (Time.get_ticks_msec() - _last_press) / 1000.0
	var speed := clampf((STILL_AFTER - idle) / SETTLE, 0.0, 1.0)
	if speed == 0.0:
		return
	_time += delta * speed * BANDS_SPEED
	# A moment after the last press, half the frames: the bands move under a pixel a frame,
	# smooth at this, and each of their frames costs the GPU the whole screen (on a Pi 5 at
	# 1080p, more than a 60 Hz frame has).
	_since_bands += delta
	if idle > BANDS_HALF_AFTER and _since_bands < 1.0 / 30.0 - 0.002:
		return
	_since_bands = 0.0
	_bands_material.set_shader_parameter("time", _time)
	_sky.render_target_update_mode = SubViewport.UPDATE_ONCE
	_background.queue_redraw()


func setting_changed(key: String, _value: Variant) -> void:
	if key == "colour":
		_paint_background()


# --- Small things ------------------------------------------------------------------------------

func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _picture(texture: Texture2D, box: Vector2) -> TextureRect:
	var picture := TextureRect.new()
	picture.texture = texture
	# Told to fit before it is sized: otherwise it keeps the picture's own size.
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.size = box
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return picture


## A kind's picture (white lines), made once per kind.
func _kind_texture(kind: String) -> Texture2D:
	if not _kinds.has(kind):
		var image := PlainKinds.image(kind, KIND_HEIGHT * 1.5)
		image.generate_mipmaps()
		_kinds[kind] = ImageTexture.create_from_image(image)
	return _kinds[kind]


func pressed() -> void:
	_last_press = Time.get_ticks_msec()


func rest(on: bool) -> void:
	_resting = on


func show_trail(labels: Array) -> void:
	_trail_labels = labels
	_trail.text = "  ›  ".join(PackedStringArray(labels))


## Kinds of system (along the top), their systems across, each one's games straight under it.
func suggested_view() -> String:
	return "kind-system"


## Forma's status left of the clock (the time alone), level with it.
func status_corner() -> Vector2:
	return Vector2(1750, 26)


## Who is playing top left, where the trail starts, level with the clock.
func user_corner() -> Vector2:
	return Vector2(TRAIL_X, 26)


## The trail starts after who is playing.
func user_shown(x: float) -> void:
	if _trail == null:
		return
	var start := TRAIL_X if x <= TRAIL_X else x + 32.0
	_trail.position.x = start
	_trail.size.x = 1196.0 - start


func _tick() -> void:
	var now := Time.get_datetime_dict_from_system()
	_clock.text = "%02d:%02d" % [now.hour, now.minute]
	var idle := (Time.get_ticks_msec() - _last_press) / 1000.0
	if idle > STILL_AFTER and Time.get_ticks_msec() - _last_shift > SHIFT_EVERY * 1000.0 \
			and _painted_month != 0 and _clock.visible and not _video_on and not _resting:
		_shift_bands()
	if _painted_month != 0 and now.month != _painted_month:
		_paint_background()


## The bands a little further on, drawn once: as far as they drift in a few seconds of use.
func _shift_bands() -> void:
	_last_shift = Time.get_ticks_msec()
	if _sky != null:
		_time += BANDS_SPEED * 6.0
		_bands_material.set_shader_parameter("time", _time)
		_sky.render_target_update_mode = SubViewport.UPDATE_ONCE
		_background.queue_redraw()
	else:
		_phase = fmod(_phase + 0.5, TAU)
		_paint_background()


## Forma's status (pads, network) in the clock's white.
func status_ink() -> Color:
	return TEXT.darkened(1.0 - STILL_WHITE)


func warm_up(groups: Array, games: Array) -> void:
	# Every letter at the theme's sizes, in its font: drawn once, behind the loading cover.
	var text := ""
	for c in range(32, 127):
		text += char(c)
	text += "àáâãäçèéêëìíîïñòóôõöùúûüýÀÁÂÃÄÇÈÉÊËÍÓÔÕÖÚÜ·–—’›★☆"
	var letters: Array[Control] = []
	for size in [16, 20, 22, 24, 28, 30, 34]:
		var label := _label(size, TEXT)
		label.clip_text = false
		label.text = text
		add_child(label)
		letters.append(label)
	# Every system's logo, made now (on workers, for a moment at most): none is made while
	# browsing.
	for system: String in systems:
		if systems[system].get("games", 0) > 0:
			_start_logo(system)
	var started := Time.get_ticks_msec()
	while null in _logos.values() and Time.get_ticks_msec() - started < LOGOS_WAIT_MS:
		await get_tree().process_frame
	_band.visible = true
	_games_view.visible = true
	show_groups(groups, "")
	select_group(0, false)
	if not games.is_empty():
		show_games(games)
		select_game(0, false)
	for i in 3:
		await get_tree().process_frame
	for label in letters:
		label.queue_free()
	_games_view.visible = false
	_clear_backdrop()
	_entries = []
	_lay_rows(false)


# --- Where the user is -------------------------------------------------------------------------

func show_path(parents: Array) -> void:
	_parents = parents


## Kinds of system at the top: LB and RB step them from their systems and games.
func steps_top(group_by: String) -> bool:
	return group_by == "hardware"


## Down goes into the selected group: what it holds is already showing under it.
func down_opens(_group_by: String) -> bool:
	return true


## Under the categories (a level above), groups run down the column: up and down choose, left
## and right step the categories.
func groups_down(_group_by: String) -> bool:
	return true


## Whether the band's groups run down: they do under another level (see `groups_down`). Set
## as a level shows: groups under a level above, or a list whose groups are under one.
var _band_down := false


func _down() -> bool:
	return _band_down


## Whether the categories' row shows: the view starts with the kinds.
func _with_cats(group_by: String) -> bool:
	return steps_top(group_by if _parents.is_empty() else str(_parents[0].groupBy))


## The categories' row: bright where the selection is on it, quieter once it is below.
func _show_cats(items: Array, index: int, focused: bool, animate: bool) -> void:
	var keys := ",".join(items.map(func(item: Dictionary) -> String: return _key(item)))
	if keys != _cat_keys:
		_cat_keys = keys
		for cell in _cat_cells:
			cell.queue_free()
		_cat_cells.clear()
		for item: Dictionary in items:
			var cell := Control.new()
			cell.size = CAT_CELL
			cell.pivot_offset = CAT_CELL / 2
			cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cell.add_child(_picture(_kind_texture(str(item.get("key", ""))), CAT_CELL))
			_cats.add_child(cell)
			_cat_cells.append(cell)
		animate = false
	_cat_index = index
	var item: Dictionary = items[index] if index >= 0 and index < items.size() else {}
	_cat_name.text = item_name(item) if not item.is_empty() else ""
	_cat_more.text = _count(int(item.gameCount), "game") if item.has("gameCount") else ""
	_cat_more.visible = focused
	for i in _cat_cells.size():
		var cell := _cat_cells[i]
		var offset := i - index
		if offset < -2 or offset > 8:
			cell.visible = false
			continue
		var target := Vector2(COLUMN_X - CAT_CELL.x / 2 + offset * CAT_GAP, -CAT_CELL.y / 2)
		var scale := Vector2.ONE * (1.0 if offset == 0 else 0.75)
		var alpha := (STILL_WHITE if focused else 0.8) if offset == 0 else (0.5 if focused else 0.3)
		if animate and cell.visible:
			var tween := cell.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tween.tween_property(cell, "position", target, MOVE)
			tween.tween_property(cell, "scale", scale, MOVE)
			tween.tween_property(cell, "modulate:a", alpha, MOVE)
		else:
			cell.position = target
			cell.scale = scale
			cell.modulate.a = alpha
		cell.visible = true


## The categories' row where the selection leaves it: on the middle while it is on them, up
## and smaller over the systems, higher and smaller still over a system's games.
func _place_cats(animate: bool) -> void:
	var high := not _cats_focused and _row_index >= 0 and not _groups.is_empty()
	var y := CATS_FOCUS_Y if _cats_focused else CATS_HIGH_Y if high else CATS_Y
	var scale := Vector2.ONE * (1.0 if _cats_focused else CATS_HIGH_SCALE if high else CATS_AWAY_SCALE)
	var alpha := 1.0 if _cats_focused else 0.6 if high else 0.75
	if _cats_tween:
		_cats_tween.kill()
	if animate:
		_cats_tween = _cats.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_cats_tween.tween_property(_cats, "scale", scale, MOVE * 1.5)
		_cats_tween.tween_property(_cats, "position:y", y, MOVE * 1.5)
		_cats_tween.tween_property(_cats, "modulate:a", alpha, MOVE * 1.5)
	else:
		_cats.scale = scale
		_cats.position.y = y
		_cats.modulate.a = alpha


## Under the categories, from below: their row from the level they are (the view's top).
func _cats_from_path() -> void:
	var on := not _parents.is_empty() and _with_cats("")
	_cats.visible = on and _band.visible
	_trail.visible = not on and _band.visible and not _cats_focused
	if on:
		_show_cats(_parents[0].items, _parents[0].index, false, true)


func show_screen(which: String) -> void:
	_band.visible = which != ""
	_rows_layer.visible = which != ""
	_clock.visible = which != ""
	_cats.visible = which != "" and (_cats_focused or not _parents.is_empty() and _with_cats(""))
	_trail.visible = which != "" and not _cats.visible
	var games := which == "games"
	if games and not _games_view.visible:
		_games_view.modulate.a = 0.0
		_games_view.create_tween().tween_property(_games_view, "modulate:a", 1.0, MOVE)
	_games_view.visible = games
	if not games:
		_turn += 1
		_hide_details()
		_clear_backdrop()
	_place_groups(true)


func show_groups(items: Array, group_by: String) -> void:
	_band_down = not _parents.is_empty()
	_message.text = ""
	_entering = true
	_set_entries([], "")
	_lay_rows(true)
	# The categories themselves: their own row on the middle, nothing under it until one is
	# opened.
	_cats_focused = _parents.is_empty() and _with_cats(group_by)
	if _cats_focused:
		_cat_items = items
		_cats.visible = _band.visible
		_trail.visible = false
		_band_focused = false
		_place_groups(true)
		return
	_band_focused = true
	_cats_from_path()
	_fill_band(items, group_by)


func show_games(games: Array) -> void:
	_band_down = _parents.size() > 1
	_message.text = ""
	_entering = true
	_cats_focused = false
	_band_focused = true
	_cats_from_path()
	# The band shows the groups the games are in: a system's games under the systems. Under a
	# category (ports, apps) it is empty: the categories' row names them.
	if not _parents.is_empty() and _with_cats(str(_parents[-1].groupBy)) and _parents.size() == 1:
		_fill_band([], "")
		_group_index = -1
		_caption.text = ""
		_caption_more.text = ""
	elif not _parents.is_empty():
		var band: Dictionary = _parents[-1]
		_fill_band(band.items, band.groupBy)
		_group_index = band.index
		_name_band()
	_set_entries(games, "games")


## "1 game", "1,234 games".
static func _count(n: int, what: String) -> String:
	return "1 %s" % what if n == 1 else "%s %ss" % [number(n), what]


func _set_entries(entries: Array, kind: String) -> void:
	_entries = entries
	_entries_kind = kind
	_row_index = -1


func select_group(index: int, animate: bool) -> void:
	animate = animate or _entering
	_entering = false
	if _cats_focused:
		_show_cats(_cat_items, index, true, animate)
		return
	_group_index = index
	_place_groups(animate)
	_name_band()
	if animate:
		for label in [_caption, _caption_more]:
			label.modulate.a = 0.4
			label.create_tween().tween_property(label, "modulate:a", 1.0, MOVE)


## The selected group named under the band, with a few words on it (a system's maker, year and
## games).
func _name_band() -> void:
	var item: Dictionary = _items[_group_index] if _group_index >= 0 and _group_index < _items.size() else {}
	var words := " · ".join(_group_words(item, _group_by)) if not item.is_empty() else ""
	# Running down: beside the selected group, its name (if no logo says it) over its words.
	if _down():
		# A system's logo says its name; other groups' pictures (and words) say it.
		_caption.text = ""
		_caption_more.text = words
		for label: Label in [_caption, _caption_more]:
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			label.position.x = DOWN_CAPTION_X
			label.size.x = PANEL_X - 60 - DOWN_CAPTION_X
		_caption_more.position.y = -15
		return
	for label: Label in [_caption, _caption_more]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.position.x = COLUMN_X - 300
		label.size.x = 600
	_caption.position.y = 58
	# A system's logo says its name: under it only its maker, year and games, where the name was.
	if _group_by == "system":
		_caption.text = ""
		_caption_more.text = words
		_caption_more.position.y = 58 + (40 - 30) / 2
	else:
		_caption.text = item_name(item) if not item.is_empty() else ""
		_caption_more.text = words
		_caption_more.position.y = 93


func select_game(index: int, animate: bool) -> void:
	if _entries.is_empty() or _entries_kind != "games" or (animate and index == _row_index):
		return
	animate = animate or _entering
	_entering = false
	var step := signi(index - _row_index) if _row_index >= 0 else 1
	_select_row(index, animate)
	_logos_ahead(index, step)
	var g: Dictionary = _entries[index]
	_title.text = g.name
	_facts.text = " · ".join(game_facts(g))
	_hide_details()
	_show_backdrop(g.id)
	var turn := _turn
	get_tree().create_timer(DETAILS_AFTER).timeout.connect(func() -> void:
		if turn == _turn and _games_view.visible and _entries_kind == "games":
			_show_details(g))


func page_size() -> int:
	return ROWS_BELOW + 1


## A favourite set or unset: only the selected game's tags change; its picture, video and words
## stay as they are.
func game_changed(index: int) -> void:
	if index == _row_index and _details.visible and _entries_kind == "games":
		_show_marks(_entries[index])


## What a group is, in a few words: a system its maker, year and games; a kind its systems.
func _group_words(item: Dictionary, group_by: String) -> Array[String]:
	var bits: Array[String] = []
	var system := system_of(item, group_by)
	if system.get("maker", "") != "":
		bits.append(system.maker)
	if system.get("year", 0) > 0:
		bits.append(str(system.year))
	if item.has("gameCount"):
		bits.append("1 game" if item.gameCount == 1 else "%s games" % number(item.gameCount))
	return bits


# --- The band ----------------------------------------------------------------------------------

## The band's groups, made again only when they are not the ones it holds already.
func _fill_band(items: Array, group_by: String) -> void:
	var holds := group_by + ":" + ",".join(items.map(func(item: Dictionary) -> String: return _key(item)))
	if holds == _band_holds and _groups.size() == items.size():
		return
	_band_holds = holds
	_items = items
	_group_by = group_by
	for cell in _groups:
		cell.queue_free()
	_groups.clear()
	for item: Dictionary in items:
		var cell := Control.new()
		cell.size = CELL
		cell.pivot_offset = CELL / 2
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.visible = false
		_band.add_child(cell)
		_groups.append(cell)
		if group_by == "hardware":
			var picture := _picture(_kind_texture(str(item.get("key", ""))), Vector2(CELL.x, KIND_HEIGHT))
			picture.position = Vector2(0, (CELL.y - KIND_HEIGHT) / 2)
			cell.add_child(picture)
		elif group_by == "system":
			_band_logo(cell, str(item.get("key", "")), item)
		else:
			_band_words(cell, item_name(item))
	_band.move_child(_caption, -1)


## A group shown by its name, where it has no picture: then it needs no caption.
func _band_words(cell: Control, words: String) -> void:
	var label := _label(32, TEXT)
	label.text = words
	label.size = Vector2(_gap() - 30, CELL.y)
	label.position = Vector2((CELL.x - label.size.x) / 2, 0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cell.add_child(label)
	cell.set_meta("words", true)


func _band_logo(cell: Control, system: String, item: Dictionary) -> void:
	var logo := _logo_picture(system, LOGO_SIZE)
	if logo == null:
		_band_words(cell, item_name(item))
		return
	logo.position = (CELL - LOGO_SIZE) / 2
	cell.add_child(logo)
	cell.set_meta("words", false)


func _gap() -> float:
	match _group_by:
		"hardware":
			return GAP_PICTURE
		"system":
			return GAP_LOGO
	return GAP_WORDS


## The groups along the band: the selected one at the column, full size; the rest smaller and
## fainter, fainter still while a list is open. Only those near are drawn; with a picture on the
## right, none reach it.
func _place_groups(animate: bool) -> void:
	if _down():
		_place_groups_down(animate)
		return
	var open := _row_index >= 0
	var gap := _gap()
	var last := int((PANEL_X - 60 - COLUMN_X) / gap) if open else int((1920 - COLUMN_X) / gap) + 1
	for i in _groups.size():
		var cell := _groups[i]
		var offset: int = i - _group_index
		if offset < -2 or offset > last:
			cell.visible = false
			continue
		var target := Vector2(COLUMN_X - CELL.x / 2 + offset * gap, -CELL.y / 2)
		var scale := Vector2.ONE * ((FOCUS_SCALE if _band_focused and not open else 1.0) if offset == 0 else OTHER_SCALE)
		var alpha := 1.0 if offset == 0 else (0.3 if open else 0.6)
		if not _band_focused:
			alpha *= 0.6
		if animate and cell.visible:
			var tween := cell.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tween.tween_property(cell, "position", target, MOVE)
			tween.tween_property(cell, "scale", scale, MOVE)
			tween.tween_property(cell, "modulate:a", alpha, MOVE)
		else:
			cell.position = target
			cell.scale = scale
			cell.modulate.a = alpha
		cell.visible = true
	# A group shown by its name is not named again under it. On the categories the band is
	# not named: what the selected one holds is said under its name.
	_caption.visible = _band_focused and _group_index >= 0 \
		and _group_index < _groups.size() and not _groups[_group_index].get_meta("words", false)
	_caption_more.visible = _caption.visible
	# The band full size on the middle while the selection is on it; up and smaller over a
	# list; not there while the categories are chosen from.
	var band_scale := Vector2.ONE * (AWAY_SCALE if open else 1.0)
	var band_y := BAND_HIGH_Y if open else BAND_Y
	var band_alpha := 0.0 if _cats_focused else 1.0
	if _band_tween:
		_band_tween.kill()
	if animate:
		# Coming in (a category opened): up from below as it shows.
		if _band.modulate.a < 0.05 and band_alpha > 0.0:
			_band.position.y = band_y + RISE_IN
		_band_tween = _band.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_band_tween.tween_property(_band, "scale", band_scale, MOVE * 1.5)
		_band_tween.tween_property(_band, "position:y", band_y, MOVE * 1.5)
		_band_tween.tween_property(_band, "modulate:a", band_alpha, MOVE * 1.5)
	else:
		_band.scale = band_scale
		_band.position.y = band_y
		_band.modulate.a = band_alpha
	_place_cats(animate)
	_light(animate)


## The groups down the column: the selected one under the categories, full size, the rest
## below it smaller and fainter. A list open: the column to the left, smaller, only the opened
## one seen, level with the list's selected row.
func _place_groups_down(animate: bool) -> void:
	var open := _row_index >= 0
	var x := PARKED_X if open else COLUMN_X
	for i in _groups.size():
		var cell := _groups[i]
		var offset: int = i - _group_index
		if offset < 0 or offset > DOWN_SHOWN or open and offset != 0:
			# Gone the way the column went: up out of sight, or faded where it parks.
			if cell.visible and animate:
				var away := cell.create_tween().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
				away.tween_property(cell, "modulate:a", 0.0, MOVE)
				away.tween_callback(cell.hide)
			else:
				cell.visible = false
			continue
		var y := 0.0 if offset == 0 else DOWN_SELECTED_GAP + offset * DOWN_GAP
		var target := Vector2(x - CELL.x / 2, y - CELL.y / 2)
		var scale := Vector2.ONE * (PARKED_SCALE if open else FOCUS_SCALE if offset == 0 else OTHER_SCALE)
		var alpha := 1.0 if offset == 0 else maxf(0.2, 0.7 - 0.09 * offset)
		if not cell.visible:
			# Coming in from below, as rows do.
			cell.position = target + Vector2(0, RISE_IN)
			cell.scale = scale
			cell.modulate.a = 0.0
			cell.visible = true
		if animate:
			var tween := cell.create_tween().set_parallel().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
			tween.tween_property(cell, "position", target, LIST_MOVE)
			tween.tween_property(cell, "scale", scale, LIST_MOVE)
			tween.tween_property(cell, "modulate:a", alpha, LIST_MOVE)
		else:
			cell.position = target
			cell.scale = scale
			cell.modulate.a = alpha
	_caption.visible = not open and _group_index >= 0 and _group_index < _groups.size() \
		and not _groups[_group_index].get_meta("words", false)
	_caption_more.visible = not open and _group_index >= 0
	var band_y := PARKED_Y if open else BAND_Y
	var band_alpha := 0.0 if _cats_focused else 1.0
	if _band_tween:
		_band_tween.kill()
	if animate:
		if _band.modulate.a < 0.05 and band_alpha > 0.0:
			_band.position.y = band_y + RISE_IN
		_band_tween = _band.create_tween().set_parallel().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		_band_tween.tween_property(_band, "scale", Vector2.ONE, LIST_MOVE)
		_band_tween.tween_property(_band, "position:y", band_y, LIST_MOVE)
		_band_tween.tween_property(_band, "modulate:a", band_alpha, LIST_MOVE)
	else:
		_band.scale = Vector2.ONE
		_band.position.y = band_y
		_band.modulate.a = band_alpha
	_place_cats(animate)
	_light(animate)


## The soft light behind the selection: on the categories or the band, where the selection is;
## across the selected row once in a list.
func _light(animate: bool) -> void:
	var in_list := _row_index >= 0
	var box := SPOT_CATS if _cats_focused else SPOT_BAND
	var centre := Vector2(COLUMN_X, CATS_FOCUS_Y if _cats_focused else BAND_Y)
	var spot := 0.0 if in_list else 1.0
	var bar := 1.0 if in_list else 0.0
	if _light_tween:
		_light_tween.kill()
	if not animate:
		_spot.position = centre - box / 2
		_spot.size = box
		_spot.modulate.a = spot
		_bar.modulate.a = bar
		return
	_light_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_light_tween.tween_property(_spot, "position", centre - box / 2, MOVE * 1.5)
	_light_tween.tween_property(_spot, "size", box, MOVE * 1.5)
	_light_tween.tween_property(_spot, "modulate:a", spot, MOVE * 1.5)
	_light_tween.tween_property(_bar, "modulate:a", bar, MOVE * 1.5)


## The background's, the glow's and the band's material: their fades dithered
## (dither.gdshader). One for all.
static var _dither: ShaderMaterial


static func _dithered() -> ShaderMaterial:
	if _dither == null:
		_dither = ShaderMaterial.new()
		_dither.shader = load("res://themes/plain/dither.gdshader")
	return _dither


## A round soft light, white at its middle, gone at its edge: stretched to its box.
static func _glow_texture() -> Texture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gradient.colors = PackedColorArray([Color(1, 1, 1, 0.20), Color(1, 1, 1, 0.08), Color(1, 1, 1, 0.0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(0.5, 0.0)
	texture.width = 128
	texture.height = 128
	return texture


## A band of light across the selected row: strongest by its picture and name, fading right,
## its top and bottom soft.








# --- The column --------------------------------------------------------------------------------

static func _key(item: Dictionary) -> String:
	return str(item.get("id", item.get("key", item.get("name", ""))))


func _select_row(index: int, animate: bool) -> void:
	if index < 0 or index >= _entries.size():
		return
	var was := _row_index
	_row_index = index
	_turn += 1
	_lay_rows(animate)
	_fit_bar(animate)
	if was < 0:
		_place_groups(animate)
	for label in [_title, _facts]:
		label.modulate.a = 0.0
		label.create_tween().tween_property(label, "modulate:a", 1.0, MOVE)


## Where each entry near the selection goes, and how it looks: `{ index: [y, scale, alpha] }`.
func _layout() -> Dictionary:
	var out := {}
	if _row_index < 0:
		return out
	for offset in range(-ROWS_ABOVE - 1, ROWS_BELOW + 1):
		var i := _row_index + offset
		if i < 0 or i >= _entries.size():
			continue
		if offset == 0:
			out[i] = [SELECTED_Y, SELECTED_SCALE, 1.0]
		elif offset > 0:
			# A little smaller and fainter the further down: the list goes back from the selection.
			out[i] = [SELECTED_Y + SELECTED_GAP + offset * ROW_HEIGHT, maxf(0.82, 1.0 - 0.035 * offset),
				maxf(0.25, 0.75 - 0.08 * offset)]
		else:
			# Above the band; the one past the last fades out on its way up.
			var up := -offset - 1
			out[i] = [ABOVE_Y - up * ROW_HEIGHT, 1.0, 0.0 if up >= ROWS_ABOVE else 0.6 - 0.25 * up]
	return out


## The rows to their places: those still shown slide, new ones come in from the side the list
## moves from, those gone fade. Their pictures are read once the selection rests.
func _lay_rows(animate: bool) -> void:
	var layout := _layout()
	var keep := {}
	for i: int in layout:
		keep[_key(_entries[i])] = i
	for key: String in _rows.keys():
		if not keep.has(key):
			var gone: Row = _rows[key]
			_rows.erase(key)
			_retire(gone, animate)
	for i: int in layout:
		var entry: Dictionary = _entries[i]
		var key := _key(entry)
		var place: Array = layout[i]
		var target := Vector2(ROW_X, place[0])
		var row: Row = _rows.get(key)
		var fresh := row == null
		if not fresh:
			# Kept from before the list was read again: its name may be new (a scrape).
			row.words.text = _row_name(entry)
		if fresh:
			row = _row_for(entry, key)
			_rows[key] = row
			# From below in a preview or going down; from above going up.
			row.position = target + Vector2(0, RISE_IN)
			row.scale = Vector2.ONE * place[1]
			row.modulate.a = 0.0
		if row.tween:
			row.tween.kill()
		if animate or fresh and _row_index < 0:
			row.tween = row.create_tween().set_parallel().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
			row.tween.tween_property(row, "position", target, LIST_MOVE)
			row.tween.tween_property(row, "scale", Vector2.ONE * place[1], LIST_MOVE)
			row.tween.tween_property(row, "modulate:a", place[2], LIST_MOVE)
		else:
			row.position = target
			row.scale = Vector2.ONE * place[1]
			row.modulate.a = place[2]
	_title.visible = _row_index >= 0
	_facts.visible = _row_index >= 0


func _row_for(entry: Dictionary, key: String) -> Row:
	var row: Row = _spare.pop_back() if not _spare.is_empty() else _make_row()
	row.key = key
	row.visible = true
	row.words.text = _row_name(entry)
	_put_icon(row, entry)
	return row


func _row_name(entry: Dictionary) -> String:
	return entry.name if _entries_kind == "games" else item_name(entry)


func _make_row() -> Row:
	var row := Row.new()
	row.size = Vector2(ROW_WIDTH, ROW_HEIGHT)
	row.pivot_offset = Vector2(0, ROW_HEIGHT / 2)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.icon = _picture(null, ICON)
	row.icon.position = Vector2(0, (ROW_HEIGHT - ICON.y) / 2)
	row.add_child(row.icon)
	row.words = _label(30, TEXT)
	row.words.position = Vector2(WORDS_X, 0)
	# Clear of the picture on the right, at the selected row's size.
	row.words.size = Vector2(WORDS_WIDTH, ROW_HEIGHT)
	row.words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(row.words)
	_rows_layer.add_child(row)
	return row


func _retire(row: Row, animate: bool) -> void:
	if row.tween:
		row.tween.kill()
	row.key = ""
	if not animate:
		row.visible = false
		_spare.append(row)
		return
	row.tween = row.create_tween()
	row.tween.tween_property(row, "modulate:a", 0.0, MOVE * 0.6)
	row.tween.tween_callback(func() -> void:
		row.visible = false
		_spare.append(row))


## A row's picture as far as it is known now: a system's logo, a game's box if it was read
## already; else the picture of its kind of system, faint.
func _put_icon(row: Row, entry: Dictionary) -> void:
	row.icon.material = null
	row.icon.self_modulate = Color.WHITE
	row.set_meta("logo_rank", 99)
	if _entries_kind == "games":
		# Its logo (ROW_ART) alone where it has one; its name only where it has none. Both
		# centred on GAME_AXIS.
		row.pivot_offset.x = GAME_AXIS
		row.words.position.x = GAME_AXIS - GAME_WORDS / 2
		row.words.size.x = GAME_WORDS
		row.words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.icon.texture = null
		for rank in ROW_ART.size():
			var logo = cached_art(entry.id, ROW_ART[rank], int(GAME_LOGO.x))
			if logo != null:
				_logo_in_row(row, logo)
				row.set_meta("logo_rank", rank)
				break
		row.words.visible = row.icon.texture == null
		if row.icon.texture == null:
			_ask_logo(row, int(entry.id))
		return
	row.icon.size = ICON
	row.icon.position = Vector2(0, (ROW_HEIGHT - ICON.y) / 2)
	row.pivot_offset.x = 0
	row.words.position.x = WORDS_X
	row.words.size.x = WORDS_WIDTH
	row.words.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.words.visible = true
	# A system's logo; its name alone where it has none.
	var key := str(entry.get("key", ""))
	if not (systems.has(key) and _logo_into(row.icon, key)):
		row.icon.texture = null


## A game's art changed (scraped, turned, removed): its row on screen, kept as the list is read
## again, asks for its logo anew; else it showed the old one (or none) until it went and came
## back.
func forget_art(game_id: int) -> void:
	super(game_id)
	if _entries_kind != "games":
		return
	var row: Row = _rows.get(str(game_id))
	if row == null:
		return
	for entry: Dictionary in _entries:
		if int(entry.id) == game_id:
			_put_icon(row, entry)
			_fit_bar(true)
			return


## The plate behind the selected row, as wide as what it shows: its logo, or its name (with a
## system's icon before it).
func _fit_bar(animate: bool) -> void:
	if _row_index < 0 or _row_index >= _entries.size():
		return
	var row: Row = _rows.get(_key(_entries[_row_index]))
	if row == null:
		return
	var games := _entries_kind == "games"
	var width := 0.0
	if row.icon.texture != null:
		width = row.icon.size.x if games else row.icon.position.x + row.icon.size.x
	if row.words.visible:
		var font := row.words.get_theme_font("font")
		var size := row.words.get_theme_font_size("font_size")
		var text := minf(font.get_string_size(row.words.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x, row.words.size.x)
		width = text if games else row.words.position.x + text
	var to := Vector2(maxf(BAR_MIN_WIDTH, width * SELECTED_SCALE + 2 * GLOW_PAD.x), BAR_HEIGHT + 2 * GLOW_PAD.y)
	# A game's light is centred on the axis its logo or name is; a system's starts at its icon.
	var at := Vector2(ROW_X + GAME_AXIS - to.x / 2 if games else ROW_X - GLOW_PAD.x, BAR_Y - GLOW_PAD.y)
	if _bar_tween:
		_bar_tween.kill()
	if not animate:
		_bar.size = to
		_bar.position = at
		return
	_bar_tween = create_tween().set_parallel().set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	_bar_tween.tween_property(_bar, "size", to, LIST_MOVE)
	_bar_tween.tween_property(_bar, "position", at, LIST_MOVE)


## A game's logo in its row, as big as GAME_LOGO lets it, its shape kept: centred on GAME_AXIS,
## as names are, and up and down.
func _logo_in_row(row: Row, texture: Texture2D) -> void:
	var fit := minf(GAME_LOGO.x / texture.get_width(), GAME_LOGO.y / texture.get_height())
	row.icon.size = Vector2(texture.get_width(), texture.get_height()) * fit
	row.icon.position = Vector2(GAME_AXIS - row.icon.size.x / 2, (ROW_HEIGHT - row.icon.size.y) / 2)
	row.icon.texture = texture


## A row's logo asked for now, as the row comes in: found and decoded off the main thread, it
## shows when it arrives, if the row still shows that game. Each kind asked for: the one first
## in ROW_ART wins, whichever arrives first.
func _ask_logo(row: Row, game_id: int) -> void:
	var key := str(game_id)
	for rank in ROW_ART.size():
		request_art(game_id, ROW_ART[rank], int(GAME_LOGO.x), func(id: int, texture: Texture2D) -> void:
			if row.key != key or int(row.get_meta("logo_rank", 99)) < rank:
				return
			var first := row.icon.texture == null
			row.set_meta("logo_rank", rank)
			_logo_in_row(row, texture)
			row.words.visible = false
			if _row_index >= 0 and _key(_entries[_row_index]) == key:
				_fit_bar(true)
			if first:
				row.icon.self_modulate.a = 0.0
				row.icon.create_tween().tween_property(row.icon, "self_modulate:a", 1.0, MOVE))


## The logos of the games the list moves to next, asked for ahead: the rows coming in find them
## read already. Those behind too, a few, for scrolling back.
const LOGOS_AHEAD := 12
const LOGOS_BEHIND := 4


func _logos_ahead(index: int, step: int) -> void:
	var near: Array[int] = []
	for d in range(1, LOGOS_AHEAD + 1):
		near.append(index + ROWS_BELOW * maxi(step, 0) + d * (1 if step >= 0 else -1))
	for d in range(1, LOGOS_BEHIND + 1):
		near.append(index - d * (1 if step >= 0 else -1))
	for i in near:
		if i < 0 or i >= _entries.size():
			continue
		var id := int(_entries[i].id)
		for rank in ROW_ART.size():
			if cached_art(id, ROW_ART[rank], int(GAME_LOGO.x)) != null:
				break
			request_art(id, ROW_ART[rank], int(GAME_LOGO.x), func(_id: int, _texture: Texture2D) -> void: pass)


# --- Logos -------------------------------------------------------------------------------------

## A system's logo, in its own colours, fitted in `box`; null while it is being made or where there is none.
func _logo_picture(system: String, box: Vector2) -> TextureRect:
	var picture := _picture(null, box)
	if _logo_into(picture, system):
		return picture
	picture.free()
	return null


## Puts `system`'s logo in `picture`, starting to make it if it is not; false until it is made.
func _logo_into(picture: TextureRect, system: String) -> bool:
	var made = _logos.get(system)
	if made is Texture2D:
		picture.texture = made
		return true
	_start_logo(system)
	return false


## How long the loading screen waits for the systems' logos.
const LOGOS_WAIT_MS := 3000


## Starts making `system`'s logo, on a worker, unless it is made or on its way.
func _start_logo(system: String) -> void:
	if _logos.has(system):
		return
	var file := system_logo_file(system)
	if file == "":
		return
	_logos[system] = null
	# Among the theme's decodes: waited for before it goes.
	_decoding.append(WorkerThreadPool.add_task(_make_logo.bind(system, file)))


## On a worker: the SVG drawn to fit the band's box.
func _make_logo(system: String, file: String) -> void:
	var svg := FileAccess.get_file_as_string(file)
	var small := Image.new()
	if svg == "" or small.load_svg_from_string(svg, 0.1) != OK or small.is_empty():
		_logo_failed.call_deferred(system)
		return
	var native := Vector2(small.get_size()) * 10.0
	var fit := minf(LOGO_SIZE.x / native.x, LOGO_SIZE.y / native.y)
	var image := Image.new()
	if image.load_svg_from_string(svg, fit) != OK:
		_logo_failed.call_deferred(system)
		return
	image.generate_mipmaps()
	_logo_made.call_deferred(system, image)


## A logo that could not be made: the system keeps its name.
func _logo_failed(system: String) -> void:
	_logos[system] = false


func _logo_made(system: String, image: Image) -> void:
	if not is_inside_tree():
		return
	_logos[system] = ImageTexture.create_from_image(image)
	if _group_by == "system":
		for i in mini(_groups.size(), _items.size()):
			if str(_items[i].get("key", "")) == system:
				for child in _groups[i].get_children():
					child.queue_free()
				_band_logo(_groups[i], system, _items[i])
	if _entries_kind == "groups" and _rows.has(system):
		_put_icon(_rows[system], { "key": system })


# --- A game's picture and details --------------------------------------------------------------

## The selected game's picture behind everything, full screen: the game in play, else its fan
## art. Until its video comes.
func _show_backdrop(game_id: int) -> void:
	_art_wanted = game_id
	request_art(game_id, "image", 960, _backdrop_ready)
	get_tree().create_timer(0.3).timeout.connect(func() -> void:
		if _backdrop_game != game_id and game_id == _art_wanted:
			request_art(game_id, "fanart", 960, _backdrop_ready))
	# None came: the one before fades away to the background.
	get_tree().create_timer(BACKDROP_LET_GO).timeout.connect(func() -> void:
		if _backdrop_game != game_id and game_id == _art_wanted and _backdrop.texture != null:
			_backdrop_game = -1
			_fade_backdrop(null))


## A game's video plays full screen, behind everything.
func video_area() -> Rect2:
	return Rect2(0, 0, 1920, 1080)


## The video came in: the background and the game's picture behind fade away to it, under the
## veil. It went (the selection moved): all at once back as it was. The
## bands stand still meanwhile.
func video_shown(on: bool) -> void:
	_video_on = on
	if _video_fade:
		_video_fade.kill()
	if not on:
		_background.modulate.a = 1.0
		_backdrop.modulate.a = 1.0
		_backdrop_under.texture = null
		_veil.visible = false
		return
	_veil.visible = true
	_veil.modulate.a = 0.0
	_video_fade = create_tween().set_parallel().set_trans(Tween.TRANS_SINE)
	_video_fade.tween_property(_background, "modulate:a", 0.0, VIDEO_FADE)
	_video_fade.tween_property(_backdrop, "modulate:a", 0.0, VIDEO_FADE)
	_video_fade.tween_property(_backdrop_under, "modulate:a", 0.0, VIDEO_FADE)
	_video_fade.tween_property(_veil, "modulate:a", 1.0, VIDEO_FADE)


func show_message(text: String) -> void:
	if _row_index >= 0:
		_facts.text = text
	else:
		_message.text = text


func _make_details() -> void:
	_details = Control.new()
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.visible = false
	_games_view.add_child(_details)
	_box = TextureRect.new()
	_box.position = BOX.position
	_box.size = BOX.size
	_box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_box.stretch_mode = TextureRect.STRETCH_SCALE
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_child(_box)
	# The age label: its age large, PEGI under it, on a plate of the age's colour.
	_age_label = PanelContainer.new()
	_age_label.custom_minimum_size = AGE_LABEL.size
	_age_label.position = AGE_LABEL.position
	_age_label.size = AGE_LABEL.size
	_age_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var plate := StyleBoxFlat.new()
	plate.set_corner_radius_all(6)
	plate.set_border_width_all(2)
	plate.border_color = Color.WHITE
	plate.shadow_color = Color(0, 0, 0, 0.4)
	plate.shadow_size = 6
	_age_label.add_theme_stylebox_override("panel", plate)
	var age_words := VBoxContainer.new()
	age_words.add_theme_constant_override("separation", -8)
	age_words.alignment = BoxContainer.ALIGNMENT_CENTER
	age_words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_age_label.add_child(age_words)
	var bold := FontVariation.new()
	bold.base_font = ThemeDB.fallback_font
	bold.variation_embolden = 0.9
	for size in [42, 15]:
		var said := _label(size, Color.WHITE)
		said.add_theme_font_override("font", bold)
		said.add_theme_constant_override("shadow_offset_y", 0)
		said.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		age_words.add_child(said)
	(age_words.get_child(1) as Label).text = "PEGI"
	_age_label.visible = false
	_details.add_child(_age_label)
	var side := VBoxContainer.new()
	side.position = SIDE.position
	side.size = SIDE.size
	side.add_theme_constant_override("separation", 10)
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_child(side)
	_marks = HFlowContainer.new()
	_marks.position = MARKS.position
	_marks.size = MARKS.size
	_marks.add_theme_constant_override("h_separation", 8)
	_marks.add_theme_constant_override("v_separation", 6)
	_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_child(_marks)
	var tag_style := StyleBoxFlat.new()
	tag_style.bg_color = Color(1, 1, 1, 0.12)
	tag_style.set_corner_radius_all(13)
	tag_style.content_margin_left = 9
	tag_style.content_margin_right = 12
	tag_style.content_margin_top = 2
	tag_style.content_margin_bottom = 3
	for i in MARK_ICONS.size():
		var tag := PanelContainer.new()
		tag.add_theme_stylebox_override("panel", tag_style)
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag.visible = false
		var inside := HBoxContainer.new()
		inside.add_theme_constant_override("separation", 6)
		inside.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tag.add_child(inside)
		var icon := TextureRect.new()
		icon.texture = ImageTexture.create_from_image(_mark_icon(MARK_ICONS[i]))
		icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inside.add_child(icon)
		var words := _label(16, TEXT)
		words.clip_text = false
		words.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		inside.add_child(words)
		_marks.add_child(tag)
		_mark_tags.append(tag)
		_mark_words.append(words)
	_details_facts = GridContainer.new()
	_details_facts.columns = 1
	_details_facts.add_theme_constant_override("v_separation", 8)
	_details_facts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	side.add_child(_details_facts)
	for i in FACTS:
		var fact := VBoxContainer.new()
		fact.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fact.add_theme_constant_override("separation", 0)
		var named := _label(16, DIM)
		named.custom_minimum_size.x = FACT_WIDTH
		fact.add_child(named)
		# Its value, after a flag where it is a region.
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fact.add_child(line)
		for f in FLAGS_SHOWN:
			var flag := TextureRect.new()
			flag.custom_minimum_size = FLAG
			flag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			flag.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			flag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			flag.mouse_filter = Control.MOUSE_FILTER_IGNORE
			flag.visible = false
			line.add_child(flag)
		var said := _label(22, TEXT)
		said.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		said.custom_minimum_size.x = 40
		line.add_child(said)
		fact.visible = false
		_details_facts.add_child(fact)
		_fact_cells.append(fact)
	# The words, in a window they go up in.
	_about_clip = Control.new()
	_about_clip.position = ABOUT.position
	_about_clip.size = ABOUT.size
	_about_clip.clip_contents = true
	_about_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_child(_about_clip)
	_about = _label(21, DIM)
	_about.size = Vector2(ABOUT.size.x, 0)
	_about.clip_text = false
	_about.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_about.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_about_clip.add_child(_about)


func _hide_details() -> void:
	_details.visible = false
	_title.size.x = TITLE.size.x
	_facts.size.x = TITLE_FACTS.size.x
	_about_turn += 1


## What the game has, as tags beside its box, each with its icon: favourite, a manual,
## achievements (how many are earned of how many, as last stored).
func _show_marks(game: Dictionary) -> void:
	var words: Array = ["", "", "", ""]
	words[0] = _release_words(game)
	if game.get("favorite", false):
		words[1] = "Favourite"
	var media = game.get("media")
	if media is Dictionary and media.has("manual"):
		words[2] = "Manual"
	if game.get("raGameId") != null:
		var progress = Core.ra_progress(game.id)
		if progress is Dictionary and int(progress.get("achievements", 0)) > 0:
			words[3] = "%d / %d" % [progress.earned, progress.achievements]
		else:
			words[3] = "Achievements"
	for i in _mark_tags.size():
		_mark_tags[i].visible = words[i] != ""
		_mark_words[i].text = words[i]


## What kind of release its file is, and its version: `Release`, `Beta`, `Unlicensed · Demo`,
## `Release · Rev 1`.
static func _release_words(game: Dictionary) -> String:
	var kinds = game.get("releaseKinds")
	var words: Array = kinds.duplicate() if kinds is Array and not kinds.is_empty() else ["Release"]
	var version = game.get("version")
	if version is String and version != "":
		words.append(version)
	return " · ".join(words)


## A tag's icon: `[path, top colour, bottom colour]` on a 24-pixel square, lit from above.
static func _mark_icon(icon: Array) -> Image:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><defs><linearGradient id="lit" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#%s"/><stop offset="1" stop-color="#%s"/></linearGradient></defs><path fill="url(#lit)" fill-rule="evenodd" d="%s"/></svg>' % [icon[1], icon[2], icon[0]]
	var made := Image.new()
	made.load_svg_from_string(svg, MARK_ICON_SIZE / 24.0)
	return made


## The words from their start; when they are more than their window, up a few lines at a time
## after a rest, then back to their start.
func _show_about(text: String) -> void:
	_about_turn += 1
	_about.text = text
	_about.position.y = 0
	_about.size.y = 0
	_about.modulate.a = 1.0
	var line := float(_about.get_line_height() + _about.get_theme_constant("line_spacing"))
	var shown := floori(ABOUT.size.y / line)
	var lines := _about.get_line_count()
	_about.size.y = lines * line
	# Whole lines only in the window.
	_about_clip.size.y = shown * line
	if text == "" or lines <= shown:
		return
	var turn := _about_turn
	var at := 0
	await get_tree().create_timer(_about_rest(shown)).timeout
	while turn == _about_turn:
		var tween := _about.create_tween().set_trans(Tween.TRANS_SINE)
		var fresh := shown
		if at + shown >= lines:
			at = 0
			tween.tween_property(_about, "modulate:a", 0.0, ABOUT_STEP_TIME)
			tween.tween_property(_about, "position:y", 0.0, 0.0)
			tween.tween_property(_about, "modulate:a", 1.0, ABOUT_STEP_TIME)
		else:
			var next := mini(at + shown - 1, lines - shown)
			fresh = next - at
			at = next
			tween.tween_property(_about, "position:y", -at * line, ABOUT_STEP_TIME)
		await get_tree().create_timer(_about_rest(fresh) + ABOUT_STEP_TIME).timeout
		if turn != _about_turn:
			tween.kill()


static func _about_rest(fresh_lines: int) -> float:
	return maxf(ABOUT_REST, fresh_lines * ABOUT_LINE_TIME)


## The age label for a European age, its colour and its number.
func _show_age_label(age: int) -> void:
	var words := _age_label.get_child(0)
	(words.get_child(0) as Label).text = str(age)
	(_age_label.get_theme_stylebox("panel") as StyleBoxFlat).bg_color = PlainRegions.pegi_colour(age)
	_age_label.visible = true
	_title.size.x = TITLE.size.x - AGE_LABEL.size.x - AGE_GAP
	_facts.size.x = TITLE_FACTS.size.x - AGE_LABEL.size.x - AGE_GAP


## The box at most BOX's size, its shape kept, on BOX's top-left corner.
func _place_box(texture: Texture2D) -> void:
	var fit := minf(BOX.size.x / texture.get_width(), BOX.size.y / texture.get_height())
	_box.size = Vector2(texture.get_width(), texture.get_height()) * fit
	_box.position = BOX.position


## The selected game's details: its facts and words at once, its fan art when it is ready.
func _show_details(game: Dictionary) -> void:
	_facts_shown = 0
	_age_label.visible = false
	var developer = game.get("developer")
	var publisher = game.get("publisher")
	if developer is String and developer != "":
		_add_fact("Developer", developer)
	if publisher is String and publisher != "" and publisher != developer:
		_add_fact("Publisher", publisher)
	var region = game.get("region")
	if region is String and region != "":
		# Its flags only; a region with none (`asi`) by its name.
		var flags := []
		var unflagged := []
		for code in _codes(region):
			var flag := PlainRegions.flag(code)
			if flag != null and flags.size() < FLAGS_SHOWN:
				if not flag in flags:
					flags.append(flag)
			elif flag == null:
				unflagged.append(PlainRegions.name_of(code))
		_add_fact("Region", ", ".join(unflagged), flags)
	var lang = game.get("lang")
	if lang is String and lang != "":
		_add_fact("Languages", PlainRegions.languages(_codes(lang)))
	var age = game.get("ageRating")
	if age is String and age != "":
		var pegi := PlainRegions.pegi(age)
		if pegi.is_empty():
			_add_fact("Age rating", age)
		else:
			_show_age_label(pegi.age)
	var rating = game.get("rating")
	if rating is float or rating is int:
		var stars := clampi(roundi(float(rating) * 5.0), 0, 5)
		_add_fact("Rating", "★".repeat(stars) + "☆".repeat(5 - stars))
	_add_fact("Played", _played(game))
	for i in range(_facts_shown, _fact_cells.size()):
		_fact_cells[i].visible = false
	_show_marks(game)
	var about = game.get("description")
	_show_about(_one_paragraph(about) if about is String else "")
	_details.modulate.a = 0.0
	_details.visible = true
	_details.create_tween().tween_property(_details, "modulate:a", 1.0, MOVE)
	# Its box beside them, when it has one.
	_box.texture = null
	request_art(game.id, "thumbnail", int(BOX.size.x * 1.5), func(id: int, texture: Texture2D) -> void:
		if id == _art_wanted and _details.visible:
			_place_box(texture)
			_box.texture = texture
			_box.modulate.a = 0.0
			_box.create_tween().tween_property(_box, "modulate:a", 1.0, MOVE))


## One of the details' facts, in the next cell: its name, small and faint, over it; flags
## before it where it has them. Past the last cell, left out.
func _add_fact(name: String, value: String, flags: Array = []) -> void:
	if _facts_shown >= _fact_cells.size():
		return
	var fact := _fact_cells[_facts_shown]
	_facts_shown += 1
	(fact.get_child(0) as Label).text = name.to_upper()
	var line := fact.get_child(1)
	for f in FLAGS_SHOWN:
		var picture := line.get_child(f) as TextureRect
		picture.texture = flags[f] if f < flags.size() else null
		picture.visible = picture.texture != null
	(line.get_child(FLAGS_SHOWN) as Label).text = value
	fact.visible = true


## A gamelist's list (`us, eu` or `en,fr`) as its codes, lower case.
static func _codes(text: String) -> Array:
	var out := []
	for code in text.to_lower().replace(";", ",").replace("/", ",").split(",", false):
		if code.strip_edges() != "":
			out.append(code.strip_edges())
	return out if not out.is_empty() else [text.to_lower()]


## No game's picture behind: out of the games (at `light` it is drawn into the background, which
## stays).
func _clear_backdrop() -> void:
	_art_wanted = -1
	_backdrop_game = -1
	if _backdrop_tween:
		_backdrop_tween.kill()
	_backdrop.texture = null
	_backdrop_under.texture = null
	_still_bands(true)


## At light, the bands painted in the background, or not while a game's picture shows.
func _still_bands(on: bool) -> void:
	if _sky == null and _banded_sky != null:
		_background.texture = _banded_sky if on else _plain_sky


## The game's picture arrived: faded in behind, if its game is still the one wanted.
func _backdrop_ready(game_id: int, texture: Texture2D) -> void:
	if game_id != _art_wanted or _video_on or game_id == _backdrop_game:
		return
	_backdrop_game = game_id
	_fade_backdrop(texture)


## `texture` fades in over the picture before (it stays under until then); null: the picture
## before fades away.
func _fade_backdrop(texture: Texture2D) -> void:
	if _backdrop_tween:
		_backdrop_tween.kill()
	if texture == null:
		_backdrop_tween = _backdrop.create_tween().set_parallel()
		_backdrop_tween.tween_property(_backdrop, "modulate:a", 0.0, MOVE * 2)
		_backdrop_tween.tween_property(_backdrop_under, "modulate:a", 0.0, MOVE * 2)
		_backdrop_tween.chain().tween_callback(func() -> void:
			_backdrop.texture = null
			_backdrop_under.texture = null
			_still_bands(true))
		return
	_backdrop_under.texture = _backdrop.texture
	_backdrop_under.modulate.a = _backdrop.modulate.a
	_backdrop.texture = texture
	_still_bands(false)
	_backdrop.modulate.a = 0.0
	_backdrop_tween = _backdrop.create_tween()
	_backdrop_tween.tween_property(_backdrop, "modulate:a", 1.0, MOVE * 2)
	_backdrop_tween.tween_callback(func() -> void: _backdrop_under.texture = null)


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
