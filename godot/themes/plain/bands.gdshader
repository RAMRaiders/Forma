// Plain's bands of light, moving, over their strip of the small background picture redrawn for
// each frame (see plain.gd): nothing costly here. While a video shows they stand still, the last
// picture kept.
shader_type canvas_item;
render_mode blend_add;

#include "res://themes/plain/bands.gdshaderinc"

void fragment() {
	COLOR = bands_at(UV);
}
