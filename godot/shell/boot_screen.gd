## Forma's boot screen: its logo in the middle over a faint bar, the versions (Batocera's, Forma's,
## the theme's) in the bottom right corner, RAMRaiders' logo small in the bottom left, on a dark
## blue. Laid out in hundredths of the screen's height, so it looks the same at any size.
##
## Drawn once at the screen's real size into the boot picture (`main.gd`, `_draw_boot_picture`),
## which Batocera shows while the box starts and forma-standalone keeps under Forma's window;
## Forma then opens on that same picture (or, without one, on this screen drawn live) until its
## first screen is up: one picture from Batocera's logo to Forma's home.
class_name BootScreen
extends Control

## Forma's mark (docs/forma-logo.svg): an F built from blocks, its last block in a second colour.
const LOGO_SVG := """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 130">
<defs>
<linearGradient id="b" x1="0" y1="0" x2="0.6" y2="1"><stop offset="0" stop-color="#22e4ff"/><stop offset="1" stop-color="#3b6dff"/></linearGradient>
<linearGradient id="a" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ff2e88"/><stop offset="1" stop-color="#b23cff"/></linearGradient>
</defs>
<g fill="url(#b)">
<rect x="0" y="0" width="28" height="28" rx="5"/><rect x="34" y="0" width="28" height="28" rx="5"/>
<rect x="0" y="34" width="28" height="28" rx="5"/><rect x="0" y="68" width="28" height="28" rx="5"/>
<rect x="34" y="68" width="28" height="28" rx="5"/><rect x="0" y="102" width="28" height="28" rx="5"/>
</g>
<rect x="68" y="0" width="28" height="28" rx="5" fill="url(#a)"/>
</svg>"""
const LOGO_ASPECT := 96.0 / 130.0
const RAMRAIDERS := "res://boot/ramraiders.png"

const CENTRE := Color("0a1a2e")
const EDGE := Color("04060c")
const BAR := Color(0.133, 0.894, 1.0, 0.15)
const NAME := Color("8aa0b6")
const VERSION := Color("e6f7ff")
const ACCENT := Color("ff2e88")

## Sizes, in hundredths of the height: Forma's logo, the gap to the bar under it, the bar; the
## corners' margin, the versions' text, their icons and the gaps between, RAMRaiders' logo.
const LOGO_H := 24.0
const BAR_GAP := 5.0
const BAR_W := 26.0
const BAR_H := 0.5
const MARGIN := 4.0
const FONT := 2.0
const ICON := 3.0
const GAP := 1.4
const ROW_GAP := 1.2
const RAMRAIDERS_H := 9.0

## `[[name, version]]`, top to bottom; those without a version are left out.
var _rows: Array = []


## The screen for `rows` (`[[name, version]]`), laid out for `size`.
func build(size_: Vector2, rows: Array) -> void:
	_rows = rows.filter(func(r: Array) -> bool: return str(r[1]) != "")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	lay_out(size_)


## Everything placed again for `size_` (made again: the logos are drawn at their size).
func lay_out(size_: Vector2) -> void:
	for child in get_children():
		child.queue_free()
	size = size_
	var vh := size_.y / 100.0

	var back := TextureRect.new()
	back.texture = _gradient()
	back.size = size_
	back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	back.stretch_mode = TextureRect.STRETCH_SCALE
	add_child(back)

	var logo_h := roundf(LOGO_H * vh)
	var logo := _picture(_svg(LOGO_SVG, logo_h / 130.0))
	logo.size = Vector2(roundf(logo_h * LOGO_ASPECT), logo_h)
	var top := roundf((size_.y - (LOGO_H + BAR_GAP + BAR_H) * vh) / 2.0)
	logo.position = Vector2(roundf((size_.x - logo.size.x) / 2.0), top)
	add_child(logo)

	var bar := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = BAR
	style.set_corner_radius_all(int(ceilf(BAR_H * vh)))
	bar.add_theme_stylebox_override("panel", style)
	bar.size = Vector2(roundf(BAR_W * vh), maxf(1.0, roundf(BAR_H * vh)))
	bar.position = Vector2(roundf((size_.x - bar.size.x) / 2.0), top + logo_h + roundf(BAR_GAP * vh))
	add_child(bar)

	var margin := roundf(MARGIN * vh)
	var mark := _picture(load(RAMRAIDERS) as Texture2D)
	mark.size = Vector2.ONE * roundf(RAMRAIDERS_H * vh)
	mark.position = Vector2(margin, size_.y - margin - mark.size.y)
	mark.modulate.a = 0.9
	add_child(mark)

	_versions(vh, margin)


## The versions, bottom right: an icon, the name, the version; the block's right edge at the
## margin, its columns as wide as their widest.
func _versions(vh: float, margin: float) -> void:
	if _rows.is_empty():
		return
	var font := ThemeDB.fallback_font
	var font_size := int(roundf(FONT * vh))
	var icon := roundf(ICON * vh)
	var gap := roundf(GAP * vh)
	var row_h := maxf(icon, roundf(font_size * 1.35))
	var row_gap := roundf(ROW_GAP * vh)
	var name_w := 0.0
	var version_w := 0.0
	for r: Array in _rows:
		name_w = maxf(name_w, font.get_string_size(r[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		version_w = maxf(version_w, font.get_string_size(r[1], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var x_version := size.x - margin - ceilf(version_w)
	var x_name := x_version - gap - ceilf(name_w)
	var x_icon := x_name - gap - icon
	var block_h := row_h * _rows.size() + row_gap * (_rows.size() - 1)
	for i in _rows.size():
		var y := size.y - margin - block_h + i * (row_h + row_gap)
		var mid := y + row_h / 2.0
		if _rows[i][0] == "Forma":
			var mark := _picture(_svg(LOGO_SVG, icon / 130.0))
			mark.size = Vector2(roundf(icon * LOGO_ASPECT), icon)
			mark.position = Vector2(x_icon + roundf((icon - mark.size.x) / 2.0), roundf(mid - icon / 2.0))
			add_child(mark)
		else:
			var dot := ColorRect.new()
			var side := roundf(1.2 * vh)
			dot.color = ACCENT if i == _rows.size() - 1 else NAME
			dot.size = Vector2(side, side)
			dot.position = Vector2(x_icon + roundf((icon - side) / 2.0), roundf(mid - side / 2.0))
			add_child(dot)
		add_child(_text(_rows[i][0], NAME, font_size, Vector2(x_name, y), row_h))
		add_child(_text(_rows[i][1], VERSION, font_size, Vector2(x_version, y), row_h))


func _text(words: String, colour: Color, font_size: int, at: Vector2, height: float) -> Label:
	var label := Label.new()
	label.text = words
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", colour)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.position = at
	label.size = Vector2(0, height)
	return label


func _picture(texture: Texture2D) -> TextureRect:
	var picture := TextureRect.new()
	picture.texture = texture
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_SCALE
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return picture


## An SVG drawn at `scale`, sharp at its size.
static func _svg(svg: String, scale_: float) -> Texture2D:
	var image := Image.new()
	image.load_svg_from_string(svg, maxf(scale_, 0.01))
	return ImageTexture.create_from_image(image)


## The background: dark blue, lighter a little above the middle.
static func _gradient() -> Texture2D:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray([CENTRE, EDGE])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.45)
	texture.fill_to = Vector2(1.2, 0.45)
	texture.width = 512
	texture.height = 512
	return texture
