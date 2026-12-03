# After a game, what it earned on RetroAchievements, as the current Forma shows it: the game,
# each achievement with its badge and points (four, the rest counted), the points won, and how
# far through the game the user is now. A card at the top right for 12 s; it draws only while
# it shows. A theme may draw its own instead (FormaTheme.show_unlocks).
class_name Unlocks
extends PanelContainer

const SHOWN := 4
const STAY := 12.0
const WIDTH := 640.0
const BADGE := 64

var _hide: SceneTreeTimer


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.14, 0.94)
	style.set_corner_radius_all(14)
	style.set_content_margin_all(22)
	add_theme_stylebox_override("panel", style)
	position = Vector2(1920 - WIDTH - 48, 48)
	custom_minimum_size = Vector2(WIDTH, 0)


func show_session(session: Dictionary) -> void:
	for child in get_children():
		child.queue_free()
	var game: Dictionary = session.game
	var unlocked: Array = session.unlocked
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 16)
	column.add_child(head)
	head.add_child(_picture(game.get("icon"), BADGE))
	var words := VBoxContainer.new()
	words.add_child(_label("Achievement unlocked" if unlocked.size() == 1 else "%d achievements unlocked" % unlocked.size(), 20, Color(0.55, 0.8, 1.0)))
	words.add_child(_label(game.title, 28, Color.WHITE))
	head.add_child(words)
	for a: Dictionary in unlocked.slice(0, SHOWN):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		row.add_child(_picture(a.get("badge"), 48))
		var text := VBoxContainer.new()
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.add_child(_label(a.title, 24, Color.WHITE))
		text.add_child(_label(a.description, 18, Color(1, 1, 1, 0.65)))
		row.add_child(text)
		row.add_child(_label(str(a.points), 24, Color(1.0, 0.85, 0.4)))
		column.add_child(row)
	if unlocked.size() > SHOWN:
		column.add_child(_label("and %d more" % (unlocked.size() - SHOWN), 20, Color(1, 1, 1, 0.65)))
	var foot := HBoxContainer.new()
	foot.add_child(_label("+%d points" % session.points, 22, Color(1.0, 0.85, 0.4)))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(spacer)
	foot.add_child(_label("%d of %d · %d%%" % [game.earned, game.achievementCount, roundi(game.completion * 100)], 20, Color(1, 1, 1, 0.8)))
	column.add_child(foot)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 8)
	bar.max_value = 1.0
	bar.value = game.completion
	column.add_child(bar)
	visible = true
	reset_size()
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.25)
	_hide = get_tree().create_timer(STAY)
	var mine := _hide
	await _hide.timeout
	if mine == _hide:
		var tween := create_tween()
		tween.tween_property(self, "modulate:a", 0.0, 0.4)
		tween.tween_callback(func() -> void: visible = false)


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	return label


## A badge or icon: a plain box until its picture comes (none offline).
func _picture(path, side: int) -> Control:
	var box := TextureRect.new()
	box.custom_minimum_size = Vector2(side, side)
	box.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	box.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if path is String and path != "":
		_fill(box, path)
	return box


func _fill(box: TextureRect, path: String) -> void:
	var file = await Core.task(Core.ra("picture", { "path": path }))
	if file is String and is_instance_valid(box):
		var image := Image.load_from_file(file)
		if image != null and not image.is_empty():
			box.texture = ImageTexture.create_from_image(image)
