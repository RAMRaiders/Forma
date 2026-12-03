# Forma's status, over every theme, as the current Forma has it: who is playing, one icon per
# pad connected (drawn for its kind, numbered by player), then the connection. Grows leftwards
# from the theme's `status_corner`; a theme may draw its own (FormaTheme.show_status). Asked
# once a second, drawn only when it changed.
class_name StatusCorner
extends HBoxContainer

const ICON_HEIGHT := 34
const TEXT := Color(0.93, 0.95, 1.0)
const BG := "#04060c"
const PAD_COLOURS := { "xbox": "#3ddc4f", "playstation": "#4d8dff", "nintendo": "#ff4d5e", "generic": "#8a93a8" }
const ONLINE := "#5fd3ff"
const OFFLINE := "#8a93a8"

## A pad's body: two grips and a bridge, the outline every kind shares but Nintendo's.
const BODY := '<path d="M9 5h14c3.6 0 5.5 2.6 6.4 6.6l1.1 5.2c.6 2.9-1.9 4.9-4.2 3.2L22.6 17H9.4l-3.7 3c-2.3 1.7-4.8-.3-4.2-3.2l1.1-5.2C3.5 7.6 5.4 5 9 5z"/>'
const PADS := {
	# The guide button in the middle, an X across it.
	"xbox": BODY + '<circle cx="16" cy="10" r="3.2" fill="currentColor" stroke="none"/><path d="M14.2 8.2l3.6 3.6M17.8 8.2l-3.6 3.6" stroke="BG" stroke-width="1.3"/>',
	# The four symbols: triangle, circle, cross, square.
	"playstation": BODY + '<path d="M23 7.4l1.3 2.2h-2.6z" stroke-width="1"/><circle cx="26" cy="11.2" r="1.1" stroke-width="1"/><path d="M22.2 12.2l1.6 1.6M23.8 12.2l-1.6 1.6" stroke-width="1"/><rect x="19.1" y="10.1" width="2" height="2" stroke-width="1"/>',
	# Two Joy-Con, side by side.
	"nintendo": '<path d="M15 4H11a5 5 0 0 0-5 5v6a5 5 0 0 0 5 5h4z"/><path d="M17 4h4a5 5 0 0 1 5 5v6a5 5 0 0 1-5 5h-4z"/><circle cx="11" cy="9" r="1.6" fill="currentColor" stroke="none"/><circle cx="21" cy="14" r="1.6" fill="currentColor" stroke="none"/>',
	# A D-pad and two buttons.
	"generic": BODY + '<path d="M9 9v4M7 11h4" stroke-width="1.5"/><circle cx="22" cy="10" r="1" fill="currentColor" stroke="none"/><circle cx="24.5" cy="12.2" r="1" fill="currentColor" stroke="none"/>',
}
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
	add_theme_constant_override("separation", 18)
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
		who.add_child(_icon("person", PERSON, TEXT.to_html(false), 28))
		var name := Label.new()
		name.text = _user
		name.add_theme_font_size_override("font_size", 26)
		name.add_theme_color_override("font_color", TEXT)
		_shadow(name)
		who.add_child(name)
		add_child(who)
	for c: Dictionary in status.controllers:
		var kind: String = c.kind if PADS.has(c.kind) else "generic"
		var pad := Control.new()
		var icon := _icon(kind, _svg(PADS[kind]), PAD_COLOURS[kind], ICON_HEIGHT)
		pad.custom_minimum_size = icon.custom_minimum_size + Vector2(10, 4)
		pad.tooltip_text = "Player %d: %s" % [c.player, c.name]
		pad.add_child(icon)
		var number := Label.new()
		number.text = str(c.player)
		number.add_theme_font_size_override("font_size", 15)
		number.add_theme_color_override("font_color", Color(BG))
		var badge := StyleBoxFlat.new()
		badge.bg_color = TEXT
		badge.set_corner_radius_all(9)
		badge.content_margin_left = 5
		badge.content_margin_right = 5
		number.add_theme_stylebox_override("normal", badge)
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		number.position = Vector2(pad.custom_minimum_size.x - 18, pad.custom_minimum_size.y - 18)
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
		var source := svg.replace("currentColor", colour).replace('"BG"', '"%s"' % BG)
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
