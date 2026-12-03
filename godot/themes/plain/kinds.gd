# Plain's pictures for the kinds of system (Batocera's hardware words): white lines, drawn from
# SVG once at the size wanted. Generic shapes: a pad, a handheld, a computer, a cabinet, a box,
# a grid, sliders.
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
	# Four tiles.
	"library": '<rect x="16" y="5" width="14" height="14" rx="3"/><rect x="34" y="5" width="14" height="14" rx="3"/><rect x="16" y="23" width="14" height="14" rx="3"/><rect x="34" y="23" width="14" height="14" rx="3"/>',
	# Three sliders.
	"system": '<path d="M14 12h6.5M27.5 12H50M14 24h22.5M43.5 24H50M14 36h12.5M33.5 36H50"/><circle cx="24" cy="12" r="3.5"/><circle cx="40" cy="24" r="3.5"/><circle cx="30" cy="36" r="3.5"/>',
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
