// Plain's bands of light at a time: the three bands of a picture drawn once
// (bands_bake.gdshader) slid past each other, each its own way and speed, so their crossings
// seem to sway. Three reads of a small picture per pixel.
uniform sampler2D bands : repeat_enable, filter_linear;
uniform vec4 band_color : source_color = vec4(0.75, 0.88, 1.0, 1.0);
// Seconds, given by the theme (it stops counting while nothing should move).
uniform float time = 0.0;

vec4 bands_at(vec2 uv) {
	float a = texture(bands, vec2(uv.x * 0.42 + time * 0.0040, uv.y)).r;
	float b = texture(bands, vec2(uv.x * 0.50 - time * 0.0031 + 0.30, uv.y)).g;
	float c = texture(bands, vec2(uv.x * 0.36 + time * 0.0023 + 0.60, uv.y)).b;
	return vec4(band_color.rgb * (a + b + c) * 0.25, 1.0);
}
