// A game's fan art behind Plain's details: it fades in from the left (the list stays on the plain
// blue) and towards the bottom, and leaves the video's hole open while one shows. `origin` is
// where the picture starts on screen, in pixels; `hole` as in hole.gdshader, fractions of the screen.
shader_type canvas_item;

uniform vec2 origin = vec2(0.0);
uniform vec4 hole = vec4(0.0);
varying vec2 at;

void vertex() {
	at = (VERTEX + origin) / vec2(1920.0, 1080.0);
}

void fragment() {
	if (hole.z > 0.0 && at.x >= hole.x && at.x <= hole.x + hole.z
			&& at.y >= hole.y && at.y <= hole.y + hole.w) {
		discard;
	}
	vec4 c = texture(TEXTURE, UV) * COLOR;
	c.a *= smoothstep(0.32, 0.72, at.x) * (1.0 - 0.55 * smoothstep(0.55, 1.0, at.y));
	COLOR = c;
}
