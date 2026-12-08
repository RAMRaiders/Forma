# Plain's pictures for the kinds of system (Batocera's hardware words, and virtual and
# educational): solid shapes, each kind in its own colour lit from above, their details cut
# through, drawn from SVG once at the size wanted. Generic shapes: a pad, a handheld, a computer, a cabinet, a box, a gear with a
# play sign, app tiles, a pixel heart, a graduation cap.
class_name PlainKinds
extends RefCounted

const VIEW := Vector2(64, 48)

## Each a solid shape, lit from above, with its details cut through it (`evenodd`).
const SHAPES := {
	# A pad: its D-pad, four buttons and two sticks.
	"console": '<path d="M18 8h28c6 0 9.5 3.5 11 9l3.6 13.5c1.4 5.5-4.4 9.6-8.8 6L45 30H19l-6.8 6.5c-4.4 3.6-10.2-.5-8.8-6L7 17c1.5-5.5 5-9 11-9z M15.5 12.5h3.5v3h3v3.5h-3v3h-3.5v-3h-3v-3.5h3z M43 13.2a2 2 0 1 0 4 0a2 2 0 1 0-4 0z M47 17.2a2 2 0 1 0 4 0a2 2 0 1 0-4 0z M43 21.2a2 2 0 1 0 4 0a2 2 0 1 0-4 0z M39 17.2a2 2 0 1 0 4 0a2 2 0 1 0-4 0z M21.6 25.2a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0-6.4 0z M36 25.2a3.2 3.2 0 1 0 6.4 0a3.2 3.2 0 1 0-6.4 0z"/>',
	# Upright: a screen above a D-pad and two buttons.
	"portable": '<path d="M23 2h18c2.8 0 5 2.2 5 5v32c0 3.9-3.1 7-7 7H23c-2.8 0-5-2.2-5-5V7c0-2.8 2.2-5 5-5z M22.5 6.5h19v15h-19z M25 27h3v2.5h2.5v3H28V35h-3v-2.5h-2.5v-3H25z M34.6 32.4a1.9 1.9 0 1 0 3.8 0a1.9 1.9 0 1 0-3.8 0z M38.4 28.6a1.9 1.9 0 1 0 3.8 0a1.9 1.9 0 1 0-3.8 0z"/>',
	# A screen on its stand, a keyboard before it.
	"computer": '<path d="M14 2h36c2.2 0 4 1.8 4 4v21c0 2.2-1.8 4-4 4H14c-2.2 0-4-1.8-4-4V6c0-2.2 1.8-4 4-4z M15 7h34v19H15z"/><path d="M28 31h8v3.5h-8z"/><path d="M7 37h50l3.5 9h-57z M10 39.5h5v2h-5z M17 39.5h5v2h-5z M24 39.5h5v2h-5z M31 39.5h5v2h-5z M38 39.5h5v2h-5z M45 39.5h5v2h-5z M52 39.5h3v2h-3z M15 43h34v1.6H15z"/>',
	# A cabinet: screen, stick and buttons, the coin slot.
	"arcade": '<path d="M20 2h24v10l4 6v28H16V18l4-6z M23 5.5h18v12H23z M18 21.5h28v2H18z M23.8 28a2.2 2.2 0 1 0 4.4 0a2.2 2.2 0 1 0-4.4 0z M34.4 28a1.6 1.6 0 1 0 3.2 0a1.6 1.6 0 1 0-3.2 0z M39.4 28a1.6 1.6 0 1 0 3.2 0a1.6 1.6 0 1 0-3.2 0z M30.5 36h3v5h-3z"/>',
	# A box, its faces lit from above: games brought over from elsewhere.
	"port": '<path d="M32 3.5L52.5 13.5L32 23.5L11.5 13.5z"/><path fill="url(#side)" d="M11 14.5L31.2 24.4V45L11 35z"/><path fill="url(#shade)" d="M53 14.5V35L32.8 45V24.4z"/>',
	# A gear turning a game on: an engine that runs games made for it.
	"library": '<path d="M44.5 19.0 L48.6 20.3 L48.6 27.7 L44.5 29.0 L44.4 29.3 L46.4 33.1 L41.1 38.4 L37.3 36.4 L37.0 36.5 L35.7 40.6 L28.3 40.6 L27.0 36.5 L26.7 36.4 L22.9 38.4 L17.6 33.1 L19.6 29.3 L19.5 29.0 L15.4 27.7 L15.4 20.3 L19.5 19.0 L19.6 18.7 L17.6 14.9 L22.9 9.6 L26.7 11.6 L27.0 11.5 L28.3 7.4 L35.7 7.4 L37.0 11.5 L37.3 11.6 L41.1 9.6 L46.4 14.9 L44.4 18.7z M29 17.5L39 24L29 30.5z"/>',
	# Four tiles, the last a plus: programs, not games.
	"app": '<path d="M17 3.5h9a4 4 0 0 1 4 4v9a4 4 0 0 1 -4 4h-9a4 4 0 0 1 -4 -4v-9a4 4 0 0 1 4 -4z M38 3.5h9a4 4 0 0 1 4 4v9a4 4 0 0 1 -4 4h-9a4 4 0 0 1 -4 -4v-9a4 4 0 0 1 4 -4z M17 24.5h9a4 4 0 0 1 4 4v9a4 4 0 0 1 -4 4h-9a4 4 0 0 1 -4 -4v-9a4 4 0 0 1 4 -4z"/><path d="M40.75 24.5h3.5v6.75h6.75v3.5h-6.75v6.75h-3.5v-6.75h-6.75v-3.5h6.75z"/>',
	# A pixel heart: consoles that never needed a factory.
	"virtual": '<path d="M20 10h8v4h8v-4h8v4h4v12h-4v4h-4v4h-4v4h-8v-4h-4v-4h-4v-4h-4V14h4z"/>',
	# A graduation cap.
	"educational": '<path d="M32 8L6 19l26 11 26-11z"/><path d="M16 24v10c4 4 10 6 16 6s12-2 16-6V24l-16 7z"/><path d="M55 20.5h2.2v11H55z M56.1 30a2.4 2.4 0 1 0 0.01 0z"/>',
	# Anything else.
	"": '<path d="M16.5 24a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0z M28.5 24a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0z M40.5 24a3.5 3.5 0 1 0 7 0a3.5 3.5 0 1 0-7 0z"/>',
}

## Each kind's colour, light at the top and deeper at the bottom: told apart at a glance, like
## the systems' own logos beside them.
const COLOURS := {
	"console": ["#7cc0ff", "#2f74dc"],
	"portable": ["#8ef0a0", "#2fae55"],
	"computer": ["#ffd27a", "#e38a1f"],
	"arcade": ["#ff8a8a", "#d22f3c"],
	"port": ["#d2b0ff", "#7f52d6"],
	"library": ["#7debe2", "#1c9e95"],
	"app": ["#d9f07a", "#8bb02a"],
	"virtual": ["#ff9cc6", "#d6407e"],
	"educational": ["#aeb6ff", "#5862d6"],
	"": ["#ffffff", "#c9d1e3"],
}


## The gradients `kind` is drawn in: its colour lit from above, and a box's sides darker.
static func _light(kind: String) -> String:
	var c: Array = COLOURS.get(kind, COLOURS[""])
	var top := Color(c[0])
	var bottom := Color(c[1])
	var stop := func(id: String, a: Color, b: Color) -> String:
		return '<linearGradient id="%s" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#%s"/><stop offset="1" stop-color="#%s"/></linearGradient>' % [id, a.to_html(false), b.to_html(false)]
	return "<defs>%s%s%s</defs>" % [stop.call("lit", top, bottom),
		stop.call("side", top.darkened(0.12), bottom.darkened(0.15)),
		stop.call("shade", top.darkened(0.25), bottom.darkened(0.35))]


## The picture of `kind`, `height` pixels high (the unknown's for a kind not known).
static func image(kind: String, height: float) -> Image:
	var shape: String = SHAPES.get(kind, SHAPES[""])
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d" fill="url(#lit)" fill-rule="evenodd">%s%s</svg>' % [VIEW.x, VIEW.y, _light(kind), shape]
	var made := Image.new()
	made.load_svg_from_string(svg, height / VIEW.y)
	return made
