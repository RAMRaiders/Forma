# Forma's status, over every theme, in the menus' colours: who is playing, one icon per
# pad connected (one shape for every kind, numbered by player), then the connection. Grows leftwards
# from the theme's `status_corner`; a theme may draw its own (FormaTheme.show_status). Asked
# once a second, drawn only when it changed.
class_name StatusCorner
extends HBoxContainer

const ICON_HEIGHT := 24
const TEXT := Color(0.93, 0.95, 1.0)
const BG := "#0b0d14"
## The player's number, in the menus' accent.
const ACCENT := Color("5fd3ff")
const ONLINE := "#eef2ff"
const OFFLINE := "#8a93a8"

## A pad, the same for every kind: a filled body, its D-pad and four buttons cut out of it.
const PAD := '<path fill="currentColor" stroke="none" d="M8.5 3h15c4 0 6.3 2.6 7.1 6.8l.9 5c.6 3.4-2.3 5.6-4.9 3.6L23 15.6H9l-3.6 2.8c-2.6 2-5.5-.2-4.9-3.6l.9-5C2.2 5.6 4.5 3 8.5 3z"/><path fill="BG" stroke="none" d="M8.2 6.6h1.9v2h2v1.9h-2v2H8.2v-2h-2V8.6h2z"/><g fill="BG" stroke="none"><circle cx="22.4" cy="6.9" r="1.2"/><circle cx="25.1" cy="9.5" r="1.2"/><circle cx="22.4" cy="12.1" r="1.2"/><circle cx="19.7" cy="9.5" r="1.2"/></g>'
## The signal waves for any connection, cable included: the icon everyone reads as online.
const WAVES := '<path d="M4 9.5a17 17 0 0 1 24 0M8 13.5a11 11 0 0 1 16 0M12 17.4a5 5 0 0 1 8 0"/><circle cx="16" cy="20.5" r="1.4" fill="currentColor" stroke="none"/>'
## Wi-Fi, struck through.
const NO_LINK := '<path d="M4 9.5a17 17 0 0 1 24 0M8 13.5a11 11 0 0 1 16 0M12 17.4a5 5 0 0 1 8 0" opacity=".45"/><circle cx="16" cy="20.5" r="1.4" fill="currentColor" stroke="none" opacity=".45"/><path d="M6 3l20 19"/>'
## A head and shoulders.
const PERSON := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="8" r="4"/><path d="M4 21c1.2-4 4.2-6 8-6s6.8 2 8 6"/></svg>'

## Asked for each draw: `{ user, controllers, network }` → whether the theme drew it itself.
var theme_draws := Callable()
## Where it ends, top right, in screen pixels.
var corner := Vector2(1872, 52)
var _user := ""
var _last := ""
var _icons := {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 14)
	alignment = BoxContainer.ALIGNMENT_END
	var tick := Timer.new()
	tick.wait_time = 1.0
	tick.timeout.connect(refresh)
	add_child(tick)
	tick.start()


## Who is playing, shown first.
func set_user(name: String) -> void:
	_user = name
	refresh()


## Drawn again even if nothing changed (another theme).
func redraw() -> void:
	_last = ""
	refresh()


func refresh() -> void:
	var status = Core.status()
	if not status is Dictionary:
		return
	status["user"] = _user
	var key := JSON.stringify(status) + str(corner)
	if key == _last:
		return
	_last = key
	for child in get_children():
		if not child is Timer:
			child.queue_free()
	if theme_draws.is_valid() and theme_draws.call(status):
		return
	if _user != "":
		var who := HBoxContainer.new()
		who.add_theme_constant_override("separation", 8)
		who.add_child(_icon("person", PERSON, TEXT.to_html(false), 22))
		var name := Label.new()
		name.text = _user
		name.add_theme_font_size_override("font_size", 22)
		name.add_theme_color_override("font_color", TEXT)
		_shadow(name)
		who.add_child(name)
		add_child(who)
	for c: Dictionary in status.controllers:
		# The pad, and its player's number beside it on a small round of the accent.
		var pad := HBoxContainer.new()
		pad.add_theme_constant_override("separation", 4)
		pad.tooltip_text = "Player %d: %s" % [c.player, c.name]
		pad.add_child(_icon("pad", _svg(PAD), TEXT.to_html(false), ICON_HEIGHT))
		var number := Label.new()
		number.text = str(c.player)
		number.add_theme_font_size_override("font_size", 14)
		number.add_theme_color_override("font_color", Color(BG))
		var badge := StyleBoxFlat.new()
		badge.bg_color = ACCENT
		badge.set_corner_radius_all(8)
		badge.content_margin_left = 5
		badge.content_margin_right = 5
		number.add_theme_stylebox_override("normal", badge)
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		number.size_flags_vertical = Control.SIZE_SHRINK_END
		pad.add_child(number)
		add_child(pad)
	if status.network is Dictionary:
		var none: bool = status.network.kind == "none"
		var colour := OFFLINE if none or not status.network.internet else ONLINE
		add_child(_icon("net-%s-%s" % [none, colour], _svg(NO_LINK if none else WAVES), colour, ICON_HEIGHT))
	# Laid out leftwards from the corner.
	reset_size()
	await get_tree().process_frame
	position = Vector2(corner.x - size.x, corner.y)


static func _svg(body: String) -> String:
	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">%s</svg>' % body


## An icon from its SVG in `colour`, `height` pixels high, made once.
func _icon(name: String, svg: String, colour: String, height: int) -> TextureRect:
	var key := "%s %s %d" % [name, colour, height]
	if not _icons.has(key):
		var image := Image.new()
		var source := svg.replace("currentColor", colour if colour.begins_with("#") else "#" + colour).replace('"BG"', '"%s"' % BG)
		var view_height := 24.0
		image.load_svg_from_string(source, height / view_height)
		_icons[key] = ImageTexture.create_from_image(image)
	var rect := TextureRect.new()
	rect.texture = _icons[key]
	rect.custom_minimum_size = rect.texture.get_size()
	rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


static func _shadow(label: Label) -> void:
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("shadow_offset_x", 0)
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.add_theme_constant_override("shadow_outline_size", 6)
