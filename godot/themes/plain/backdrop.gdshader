// A game's art behind everything, full screen and faint: fainter still on the left, where the
// list is read. `origin` is where the picture starts on screen, in pixels.
shader_type canvas_item;

uniform vec2 origin = vec2(0.0);
varying vec2 at;

void vertex() {
	at = (VERTEX + origin) / vec2(1920.0, 1080.0);
}

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	c.a *= mix(0.35, 1.0, smoothstep(0.15, 0.75, at.x));
	COLOR = c;
}
