# Forma's status, over every theme, in the colour the theme asks for (light by default): top
# left, who is playing (their picture and name), from the theme's `user_corner`; top right, one
# icon per pad connected (one shape for every kind, numbered by player when there are several),
# then the connection, growing leftwards from its `status_corner`. A theme may draw it all itself
# (FormaTheme.show_status). Asked once a second, drawn only when it changed.
class_name StatusCorner
extends Control

const ICON_HEIGHT := 24
const TEXT := Color(0.93, 0.95, 1.0)
const BG := "#0b0d14"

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
## Asked for each draw: the colour to draw in (FormaTheme.status_ink); light when not set.
var ink_of := Callable()
## Where the pads and connection end, top right, in screen pixels.
var corner := Vector2(1872, 52)
## Where who is playing starts, top left, in screen pixels.
var user_corner := Vector2(48, 52)
## Told where who is playing ends on the right (`user_corner.x` when no one is shown), so the
## theme can start what it has there after it (FormaTheme.user_shown).
var user_shown := Callable()
## Who is playing (left) and the pads and connection (right).
var _left := HBoxContainer.new()
var _right := HBoxContainer.new()
var _user := ""
## The user's picture's name (Avatars); empty: a person's outline.
var _avatar := ""
var _last := ""
var _icons := {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for box: HBoxContainer in [_left, _right]:
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_theme_constant_override("separation", 14)
		add_child(box)
	_left.add_theme_constant_override("separation", 8)
	_right.alignment = BoxContainer.ALIGNMENT_END
	var tick := Timer.new()
	tick.wait_time = 1.0
	tick.timeout.connect(refresh)
	add_child(tick)
	tick.start()


## Who is playing, shown first.
func set_user(name: String, avatar := "") -> void:
	_user = name
	_avatar = avatar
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
	status["avatar"] = _avatar
	var ink: Color = ink_of.call() if ink_of.is_valid() else TEXT
	var key := JSON.stringify(status) + str(corner) + ink.to_html()
	if key == _last:
		return
	_last = key
	for box: HBoxContainer in [_left, _right]:
		for child in box.get_children():
			box.remove_child(child)
			child.queue_free()
	if theme_draws.is_valid() and theme_draws.call(status):
		_tell_user_end(user_corner.x)
		return
	if _user != "":
		var who := _left
		if _avatar != "":
			var face := TextureRect.new()
			face.texture = Avatars.texture(_avatar, 32)
			face.custom_minimum_size = Vector2(32, 32)
			face.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			face.mouse_filter = Control.MOUSE_FILTER_IGNORE
			who.add_child(face)
		else:
			who.add_child(_icon("person", PERSON, ink.to_html(false), 22))
		var name := Label.new()
		name.text = _user
		name.add_theme_font_size_override("font_size", 22)
		name.add_theme_color_override("font_color", ink)
		if ink.get_luminance() >= 0.5:
			_shadow(name)
		who.add_child(name)
	for c: Dictionary in status.controllers:
		# The pad; with more than one, its player's number beside it, small and quiet.
		var pad := HBoxContainer.new()
		pad.add_theme_constant_override("separation", 3)
		pad.tooltip_text = "Player %d: %s" % [c.player, c.name]
		pad.add_child(_icon("pad", _svg(PAD), ink.to_html(false), ICON_HEIGHT))
		if status.controllers.size() < 2:
			_right.add_child(pad)
			continue
		var number := Label.new()
		number.text = str(c.player)
		number.add_theme_font_size_override("font_size", 16)
		number.add_theme_color_override("font_color", Color(ink, 0.6))
		number.size_flags_vertical = Control.SIZE_SHRINK_END
		pad.add_child(number)
		_right.add_child(pad)
	if status.network is Dictionary:
		var none: bool = status.network.kind == "none"
		# Offline: the same colour, halfway to grey.
		var colour := (ink.lerp(Color(0.5, 0.52, 0.58), 0.5) if none or not status.network.internet else ink).to_html(false)
		_right.add_child(_icon("net-%s" % none, _svg(NO_LINK if none else WAVES), colour, ICON_HEIGHT))
	# Laid out: who from the left corner, the rest leftwards from the right one.
	_left.reset_size()
	_right.reset_size()
	await get_tree().process_frame
	_left.position = user_corner
	_right.position = Vector2(corner.x - _right.size.x, corner.y)
	_tell_user_end(user_corner.x + _left.size.x if _user != "" else user_corner.x)


## How many things are drawn (the bench), and where the right side ends.
func drawn() -> int:
	return _left.get_child_count() + _right.get_child_count()


func right_end() -> Vector2:
	return _right.position + _right.size


func _tell_user_end(x: float) -> void:
	if user_shown.is_valid():
		user_shown.call(x)


static func _svg(body: String) -> String:
	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">%s</svg>' % body


## An icon from its SVG in `colour`, `height` pixels high, made once.
func _icon(name: String, svg: String, colour: String, height: int) -> TextureRect:
	var key := "%s %s %d" % [name, colour, height]
	if not _icons.has(key):
		var image := Image.new()
		# A pad's buttons are cut out in the dark, or in white when it is drawn dark.
		var cut := BG if Color(colour).get_luminance() >= 0.5 else "#ffffff"
		var source := svg.replace("currentColor", colour if colour.begins_with("#") else "#" + colour).replace('"BG"', '"%s"' % cut)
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
