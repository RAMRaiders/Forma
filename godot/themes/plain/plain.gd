# Plain: Forma's own look, built in, the one every box starts with. Groups as cards in a
# carousel; a group's games in a list beside the selected game's box art. Only position, scale
# and opacity move, on the GPU.
extends FormaTheme

const CARD := Vector2(360, 240)
const CARD_GAP := 48.0
const ROW_HEIGHT := 56.0
const ROWS_SHOWN := 13
const ART_WIDTH := 480
const MOVE := 0.18

const PANEL := Color("161a26")
const ACCENT := Color("4cc9f0")
const TEXT := Color("e8ecf4")
const DIM := Color("8a93a8")

var _carousel: Control
var _cards: Array[Control] = []
var _items: Array = []
var _group_by := ""
var _system_title: Label
var _system_info: Label
var _games_view: Control
var _list: Control
var _rows: Array[Label] = []
var _highlight: ColorRect
var _art: TextureRect
var _game_title: Label
var _game_info: Label
var _games: Array = []
var _art_wanted := -1


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_carousel = Control.new()
	_carousel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_carousel.visible = false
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
	_games_view.visible = false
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


func _label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func warm_up(groups: Array, games: Array) -> void:
	_carousel.visible = true
	_games_view.visible = true
	show_groups(groups, "")
	for card in _cards:
		card.visible = true
	if not games.is_empty():
		show_games(games)
		select_game(0, false)
	for i in 3:
		await get_tree().process_frame
	_games_view.visible = false
	_games = []


func show_screen(which: String) -> void:
	_carousel.visible = which == "groups"
	var games := which == "games"
	if games and not _games_view.visible:
		_games_view.modulate.a = 0.0
		_games_view.create_tween().tween_property(_games_view, "modulate:a", 1.0, MOVE)
	_games_view.visible = games


func show_groups(items: Array, group_by: String) -> void:
	_items = items
	_group_by = group_by
	for card in _cards:
		card.queue_free()
	_cards.clear()
	for item: Dictionary in items:
		var card := _card(item)
		_carousel.add_child(card)
		_cards.append(card)
	_system_title.text = ""
	_system_info.text = ""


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
	name.text = item_name(item)
	name.position = Vector2(20, 0)
	name.size = Vector2(CARD.x - 40, CARD.y)
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(name)
	return card


func select_group(index: int, animate: bool) -> void:
	var centre := Vector2(960 - CARD.x / 2, 360 - CARD.y / 2)
	for i in _cards.size():
		var card := _cards[i]
		var offset: int = i - index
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
	if index < 0 or index >= _items.size():
		return
	var item: Dictionary = _items[index]
	_system_title.text = item_name(item)
	var bits: Array[String] = []
	# A system's card says its maker and year.
	var system := system_of(item, _group_by)
	if system.get("maker", "") != "":
		bits.append(system.maker)
	if system.get("year", 0) > 0:
		bits.append(str(system.year))
	if item.has("gameCount"):
		bits.append("%d games" % item.gameCount)
	elif item.get("description") is String:
		bits.append(item.description)
	_system_info.text = " · ".join(bits)


func show_games(games: Array) -> void:
	_games = games


func page_size() -> int:
	return ROWS_SHOWN


func select_game(index: int, animate: bool) -> void:
	if _games.is_empty():
		return
	var first := clampi(index - ROWS_SHOWN / 2, 0, maxi(_games.size() - ROWS_SHOWN, 0))
	for i in ROWS_SHOWN:
		var at := first + i
		_rows[i].text = _line(_games[at]) if at < _games.size() else ""
		_rows[i].add_theme_color_override("font_color", ACCENT if at == index else TEXT)
	var y := (index - first) * ROW_HEIGHT
	if animate:
		_highlight.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT) \
			.tween_property(_highlight, "position:y", y, MOVE * 0.6)
	else:
		_highlight.position.y = y
	var g: Dictionary = _games[index]
	_game_title.text = g.name
	_game_info.text = " · ".join(game_facts(g))
	_art_wanted = g.id
	_art.texture = null
	request_art(g.id, "image", ART_WIDTH, _art_ready)


func _art_ready(game_id: int, texture: Texture2D) -> void:
	if game_id != _art_wanted:
		return
	_art.texture = texture
	_art.modulate.a = 0.0
	_art.create_tween().tween_property(_art, "modulate:a", 1.0, MOVE)


func video_area() -> Rect2:
	return Rect2(_art.position, _art.size)


func video_shown(on: bool) -> void:
	_art.visible = not on


func show_message(text: String) -> void:
	if _carousel.visible:
		_system_title.text = text
		_system_info.text = ""
	else:
		_game_info.text = text


func _line(game: Dictionary) -> String:
	return ("★ " if game.get("favorite", false) else "") + game.name
