# Plain's pictures for the kinds of system (Forma's: Batocera's hardware words, and virtual and educational): white lines, drawn from
# SVG once at the size wanted. Generic shapes: a pad, a handheld, a computer, a cabinet, a box,
# a gear, sliders, a pixel heart, a graduation cap.
class_name PlainKinds
extends RefCounted

const VIEW := Vector2(64, 48)
const STROKE := "#f4f7ff"

const SHAPES := {
	# A pad, its D-pad and four buttons.
	"console": '<g transform="translate(0 3) scale(2)" stroke-width="1.3"><path d="M8.5 3h15c4 0 6.3 2.6 7.1 6.8l.9 5c.6 3.4-2.3 5.6-4.9 3.6L23 15.6H9l-3.6 2.8c-2.6 2-5.5-.2-4.9-3.6l.9-5C2.2 5.6 4.5 3 8.5 3z"/><path d="M9.2 7.4v4.2M7.1 9.5h4.2"/><circle cx="22.4" cy="7.4" r=".9"/><circle cx="24.6" cy="9.6" r=".9"/><circle cx="22.4" cy="11.8" r=".9"/><circle cx="20.2" cy="9.6" r=".9"/></g>',
	# Upright, a screen above its controls.
	"portable": '<rect x="20" y="3" width="24" height="42" rx="4"/><rect x="24.5" y="8" width="15" height="13" rx="1.5"/><path d="M27 29v6M24 32h6"/><circle cx="37" cy="30.5" r="1.6"/><circle cx="40.5" cy="34" r="1.6"/>',
	# A screen on a keyboard.
	"computer": '<rect x="12" y="3" width="40" height="27" rx="3"/><rect x="17" y="8" width="30" height="17" rx="1.5"/><path d="M28 30v4h8v-4"/><path d="M8 38h48l-3 7H11z"/>',
	# A cabinet: screen, stick and buttons, the coin slot.
	"arcade": '<path d="M20 3h24v9l4 8v25H16V20l4-8z"/><rect x="23" y="7" width="18" height="11" rx="1"/><path d="M16 24h32"/><path d="M26 33v-3.5"/><circle cx="26" cy="28.5" r="1.8"/><circle cx="35" cy="31" r="1.6"/><circle cx="40" cy="31" r="1.6"/><path d="M30 39h4"/>',
	# A box: games brought over from elsewhere.
	"port": '<path d="M32 4l20 10v20L32 44 12 34V14z"/><path d="M12 14l20 10 20-10M32 24v20"/>',
	# A gear: an engine that runs games made for it.
	"library": '<path d="M44.5 19.0 L48.6 20.3 L48.6 27.7 L44.5 29.0 L44.4 29.3 L46.4 33.1 L41.1 38.4 L37.3 36.4 L37.0 36.5 L35.7 40.6 L28.3 40.6 L27.0 36.5 L26.7 36.4 L22.9 38.4 L17.6 33.1 L19.6 29.3 L19.5 29.0 L15.4 27.7 L15.4 20.3 L19.5 19.0 L19.6 18.7 L17.6 14.9 L22.9 9.6 L26.7 11.6 L27.0 11.5 L28.3 7.4 L35.7 7.4 L37.0 11.5 L37.3 11.6 L41.1 9.6 L46.4 14.9 L44.4 18.7z"/><circle cx="32" cy="24" r="5.5"/>',
	# Three sliders.
	"system": '<path d="M14 12h6.5M27.5 12H50M14 24h22.5M43.5 24H50M14 36h12.5M33.5 36H50"/><circle cx="24" cy="12" r="3.5"/><circle cx="40" cy="24" r="3.5"/><circle cx="30" cy="36" r="3.5"/>',
	# A pixel heart: consoles that never needed a factory.
	"virtual": '<path d="M20 10h8v4h8v-4h8v4h4v12h-4v4h-4v4h-4v4h-8v-4h-4v-4h-4v-4h-4V14h4z"/>',
	# A graduation cap.
	"educational": '<path d="M32 8L6 19l26 11 26-11z"/><path d="M16 23.5V34c4 4 10 6 16 6s12-2 16-6V23.5"/><path d="M56 20v12"/>',
	# Anything else.
	"": '<circle cx="20" cy="24" r="3"/><circle cx="32" cy="24" r="3"/><circle cx="44" cy="24" r="3"/>',
}


## The picture of `kind`, `height` pixels high (the unknown's for a kind not known).
static func image(kind: String, height: float) -> Image:
	var shape: String = SHAPES.get(kind, SHAPES[""])
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d" fill="none" stroke="%s" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round">%s</svg>' % [VIEW.x, VIEW.y, STROKE, shape]
	var made := Image.new()
	made.load_svg_from_string(svg, height / VIEW.y)
	return made
