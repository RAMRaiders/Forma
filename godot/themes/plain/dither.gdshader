// Plain's soft fades, dithered: the background's, the glow behind the selected item's, the band
// across the selected row's. Stretched over hundreds of pixels, a faint fade crosses only a few
// dozen of the screen's 256 levels, and an OLED shows every step as a ring or a stripe. A fixed
// noise under one level hides the steps: on the colour where the layer is opaque (the
// background), on the light where it is not (the glow, the band), none where there is no light.
shader_type canvas_item;

void fragment() {
	// COLOR already holds the texture's colour, times the modulate.
	vec4 c = COLOR;
	// A hash of the pixel's place: fixed, so nothing shimmers.
	float n = (fract(sin(dot(floor(FRAGCOORD.xy), vec2(12.9898, 78.233))) * 43758.5453) - 0.5) * (1.5 / 255.0);
	float opaque = step(0.999, c.a);
	c.rgb += n * opaque;
	c.a = max(c.a + n * (1.0 - opaque) * step(0.5 / 255.0, c.a), 0.0);
	COLOR = c;
}
