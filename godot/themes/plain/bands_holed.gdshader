// Plain's bands of light, standing still while a game's video shows: left open where it plays.
// Drawn only when something else changes.
shader_type canvas_item;
render_mode blend_add;

#include "res://themes/plain/bands.gdshaderinc"

// x, y, width, height, as fractions of the bands' strip.
uniform vec4 hole = vec4(0.0);

void fragment() {
	if (UV.x >= hole.x && UV.x <= hole.x + hole.z && UV.y >= hole.y && UV.y <= hole.y + hole.w) {
		discard;
	}
	COLOR = bands_at(UV);
}
