// Plain's bands of light, moving: the three bands of a picture drawn once (bands_bake.gdshader)
// slide past each other, each its own way and speed, so their crossings seem to sway. Three
// reads of a small picture per pixel, over their strip only: cheap enough for every frame.
shader_type canvas_item;
render_mode blend_add;

uniform sampler2D bands : repeat_enable, filter_linear;
uniform vec4 band_color : source_color = vec4(0.75, 0.88, 1.0, 1.0);
// Seconds, given by the theme (it stops counting while nothing should move).
uniform float time = 0.0;
// Left open for a game's video (x, y, width, height, as fractions of this strip).
uniform vec4 hole = vec4(0.0);

void fragment() {
	if (hole.z > 0.0 && UV.x >= hole.x && UV.x <= hole.x + hole.z
			&& UV.y >= hole.y && UV.y <= hole.y + hole.w) {
		discard;
	}
	float a = texture(bands, vec2(UV.x * 0.42 + time * 0.0040, UV.y)).r;
	float b = texture(bands, vec2(UV.x * 0.50 - time * 0.0031 + 0.30, UV.y)).g;
	float c = texture(bands, vec2(UV.x * 0.36 + time * 0.0023 + 0.60, UV.y)).b;
	COLOR = vec4(band_color.rgb * (a + b + c) * 0.25, 1.0);
}
