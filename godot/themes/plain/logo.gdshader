// A system's logo in Plain's one colour: its shape in white. A badge (a logo drawn on a filled
// plate) keeps its lettering bright and its plate dim, by how light each part is.
shader_type canvas_item;

uniform vec4 tint : source_color = vec4(0.957, 0.969, 1.0, 1.0);
uniform bool badge = false;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float a = c.a;
	if (badge) {
		float light = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
		a *= clamp((light - 0.15) / 0.6, 0.12, 1.0);
	}
	// COLOR comes in as the item's fade (its label's modulate): kept.
	COLOR = vec4(tint.rgb, a * tint.a * COLOR.a);
}
