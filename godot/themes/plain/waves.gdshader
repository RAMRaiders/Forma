// Plain's background: a deep blue gradient with soft bands of light across it. Drawn small, off
// screen (see plain.gd): once at light, else a few times a second as `phase` moves; never per frame.
shader_type canvas_item;

uniform vec4 top_color : source_color = vec4(0.03, 0.07, 0.18, 1.0);
uniform vec4 bottom_color : source_color = vec4(0.09, 0.21, 0.42, 1.0);
uniform vec4 band_color : source_color = vec4(0.75, 0.88, 1.0, 1.0);
uniform float phase = 0.6;
// 0: the gradient alone (the bands are drawn moving, over it, by bands.gdshader).
uniform float band_strength = 1.0;

float band(vec2 uv, float offset, float height) {
	float y = 0.58 + 0.07 * sin(uv.x * 2.6 + phase + offset)
		+ 0.025 * sin(uv.x * 6.3 - phase * 1.4 + offset * 2.0);
	float d = abs(uv.y - y);
	return smoothstep(height, 0.0, d) * 0.10 + smoothstep(0.004, 0.0, d) * 0.12;
}

void fragment() {
	vec2 uv = UV;
	vec3 c = mix(top_color.rgb, bottom_color.rgb, smoothstep(0.0, 1.0, uv.y));
	float light = band(uv, 0.0, 0.10) + band(uv, 2.1, 0.06) + band(uv, 4.0, 0.14) * 0.7;
	COLOR = vec4(c + band_color.rgb * light * band_strength, 1.0);
}
