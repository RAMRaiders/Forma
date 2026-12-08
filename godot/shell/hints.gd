# The buttons that do something on this screen, and what each does: Forma decides them, a theme
# may draw them its own way (`FormaTheme.show_hints`, which can use this bar in its own fonts and
# colours); else this bar, at the bottom right. Drawn when the screen changes, then still.
class_name FormaHints
extends HBoxContainer

## How it looks: a theme sets these before `show_hints`.
var font: Font = null
var font_size := 22
var words := Color("8a93a8")
## Never full white: the bar stays in one place, and OLED screens keep what does.
var key_words := Color("c5c8cf")
var key_fill := Color(1, 1, 1, 0.1)
## The D-pad's arms that move here.
var lit := Color("c5c8cf")
## From the screen's bottom-right corner.
var margin := Vector2(60, 30)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 28)


func _ready() -> void:
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_right = -margin.x
	offset_bottom = -margin.y
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN


## `hints`: `[{ button, label }]`; a button is `A`, `B`, `Y`, `Select`, `Start`, or the D-pad's
## arms that move here: `pad:v`, `pad:h`, `pad:all`.
func show_hints(hints: Array) -> void:
	for old in get_children():
		old.queue_free()
	for hint: Dictionary in hints:
		var one := HBoxContainer.new()
		one.mouse_filter = Control.MOUSE_FILTER_IGNORE
		one.add_theme_constant_override("separation", 10)
		var button := str(hint.get("button", ""))
		one.add_child(_pad(button.trim_prefix("pad:")) if button.begins_with("pad:") else _key(button))
		one.add_child(_word(str(hint.get("label", "")), words))
		add_child(one)


func _word(text: String, colour: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if font:
		label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", colour)
	return label


func _key(text: String) -> PanelContainer:
	var key := PanelContainer.new()
	key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = key_fill
	style.set_corner_radius_all(int(font_size * 0.45))
	style.content_margin_left = font_size * 0.45
	style.content_margin_right = font_size * 0.45
	style.content_margin_top = 1
	style.content_margin_bottom = 1
	key.add_theme_stylebox_override("panel", style)
	key.custom_minimum_size = Vector2(font_size * 1.7, 0)
	var label := _word(text, key_words)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", int(font_size * 0.85))
	key.add_child(label)
	return key


func _pad(arms: String) -> Control:
	var pad := Pad.new()
	pad.arms = arms
	pad.fill = key_fill
	pad.dim = Color(key_words, 0.3)
	pad.lit = lit
	pad.custom_minimum_size = Vector2.ONE * font_size * 1.4
	return pad


## The D-pad drawn: a cross, the arms that move here lit.
class Pad extends Control:
	var arms := "all"
	var fill: Color
	var dim: Color
	var lit: Color

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var s := size.y
		var back := StyleBoxFlat.new()
		back.bg_color = fill
		back.set_corner_radius_all(int(s * 0.25))
		draw_style_box(back, Rect2(Vector2.ZERO, size))
		var w := s * 0.22
		var c := size / 2
		var long := s * 0.36
		var v := arms in ["v", "all"]
		var h := arms in ["h", "all"]
		draw_rect(Rect2(c.x - w / 2, c.y - long, w, long * 2), lit if v else dim)
		draw_rect(Rect2(c.x - long, c.y - w / 2, long * 2, w), lit if h else dim)
