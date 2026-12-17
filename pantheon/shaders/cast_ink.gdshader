shader_type spatial;
// Inverted-hull ink outline for the skillshot cast-indicator pieces (material_overlay). The hull grows along
// CUSTOM0.xyz (the direction from the piece's centre, stored at build time), so flat-shaded faces do not
// split apart. Hostile indicators draw it in red ink, friendly ones in near-black.
render_mode unshaded, cull_front, depth_draw_never, blend_mix, shadows_disabled;

uniform float fade = 1.0;
uniform float grow = 0.06;
uniform vec4 ink : source_color = vec4(0.04, 0.03, 0.08, 1.0);

void vertex() {
	VERTEX += normalize(CUSTOM0.xyz + vec3(0.0, 1e-4, 0.0)) * grow;
}

void fragment() {
	ALBEDO = ink.rgb;
	ALPHA = ink.a * fade;
}
