// Plain's bands of light, moving, over their strip of the small background picture redrawn for
// each frame (see plain.gd): nothing costly here. While a video shows they stand still, the last
// picture kept. Their strip's alpha fades them (a game's picture over them).
shader_type canvas_item;
render_mode blend_add;

#include "res://themes/plain/bands.gdshaderinc"

void fragment() {
	COLOR = bands_at(UV) * COLOR;
}
