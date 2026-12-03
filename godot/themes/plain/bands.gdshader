// Plain's bands of light, moving, over their strip of screen: drawn every frame, so nothing
// costly here (no discard: a tiled GPU pays for it on every pixel). While a video shows they
// stand still, drawn by bands_holed.gdshader instead.
shader_type canvas_item;
render_mode blend_add;

#include "res://themes/plain/bands.gdshaderinc"

void fragment() {
	COLOR = bands_at(UV);
}
