// Plain's three bands of light, drawn once into a small picture that repeats across: each in a
// channel (red, green, blue), over the strip of screen they move in. Values are four times their
// light, for precision; bands.gdshader takes them back down.
shader_type canvas_item;

float band(vec2 uv, float offset, float height) {
	// Whole turns across, so the picture joins up with itself.
	float c = 0.5 + 0.125 * sin(TAU * uv.x + offset) + 0.045 * sin(TAU * 2.0 * uv.x - offset * 1.4);
	float d = abs(uv.y - c);
	return (smoothstep(height, 0.0, d) * 0.10 + smoothstep(0.008, 0.0, d) * 0.12) * 4.0;
}

void fragment() {
	COLOR = vec4(band(UV, 0.0, 0.18), band(UV, 2.1, 0.11), band(UV, 4.0, 0.25) * 0.7, 1.0);
}
