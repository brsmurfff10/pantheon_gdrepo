shader_type spatial;
// Skillshot cast-indicator pieces (scripts/client/fx/cast_indicators.gd): hard cel bands from a fixed key
// light on flat-shaded procedural meshes, vertex colours for the bands, glow only on the hottest band.
// CUSTOM0.w > 0.5 marks a hot vertex (drawn unlit at `hot_energy`, the only part bloom catches).
// One material per indicator: `fade` fades it all.
render_mode unshaded, cull_disabled, depth_draw_always, blend_mix, shadows_disabled;

uniform float fade = 1.0;
uniform float cel = 1.0;
uniform float hot_energy = 2.4;
uniform vec4 tint : source_color = vec4(1.0);

varying vec3 w_nrm;
varying float hot;

void vertex() {
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	hot = CUSTOM0.w;
}

void fragment() {
	// vertex colours are authored in sRGB; ALBEDO is linear
	vec3 base = pow(COLOR.rgb, vec3(2.2)) * tint.rgb;
	vec3 col = base;
	if (hot > 0.5) {
		col = base * hot_energy;
	} else if (cel > 0.5) {
		float nl = dot(normalize(w_nrm), normalize(vec3(-0.45, 1.0, 0.55)));
		// three hard bands: lit top, mid, dark underside
		col = nl > 0.62 ? base * 1.08 : (nl > 0.05 ? base * 0.78 : base * 0.5);
	}
	ALBEDO = col;
	ALPHA = clamp(COLOR.a * tint.a * fade, 0.0, 1.0);
}
