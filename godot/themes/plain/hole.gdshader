// Plain's background, drawn once (see plain.gd): shown as is, but for `hole` (x, y, width,
// height, as fractions of the screen), left open for a game's video under the window.
shader_type canvas_item;

uniform vec4 hole = vec4(0.0);

void fragment() {
	if (hole.z > 0.0 && UV.x >= hole.x && UV.x <= hole.x + hole.z
			&& UV.y >= hole.y && UV.y <= hole.y + hole.w) {
		discard;
	}
	COLOR = texture(TEXTURE, UV);
}
