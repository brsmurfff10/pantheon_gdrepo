// Shared toon template (vfx/shared/shader_share.py) -- do not edit. The numbers each
// material bakes live in its <id>.json "k" list and arrive as fxk[].
shader_type spatial;
render_mode blend_mix, cull_back, depth_draw_always, skip_vertex_transform;
uniform vec4 fxk[22];
#define SUN_L (vec3(fxk[0].x, -fxk[0].y, fxk[0].z))
#define SUN_E (fxk[0].w)
#define AMB_E (fxk[1].x)
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float heat : instance_index(5) = 0.0;

void vertex() {
	v_obj = blender_dir(VERTEX);
	v_gen = (v_obj - gen_min) / max(gen_size, vec3(1e-5));
	b_pos = blender_dir((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
	b_nrm = normalize(blender_dir((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz));
	b_obj_loc = blender_dir(MODEL_MATRIX[3].xyz);
	VERTEX = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 b_nrm_view = FRONT_FACING ? NORMAL : -NORMAL;
	vec3 b_inc = normalize(blender_dir((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz));
	vec3 b_nrm_obj = b_nrm;
	float v1 = fbm3(((v_obj) * (fxk[1].y)), fxk[1].z, fxk[1].w, fxk[2].x);
	float v2 = clamp((fxk[2].y + ((v1) - (fxk[2].z)) / max((fxk[2].w) - (fxk[3].x), 1e-6) * ((fxk[3].y) - (fxk[3].z))), min(fxk[3].w, fxk[4].x), max(fxk[4].y, fxk[4].z));
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? fxk[4].w : fxk[5].x);
	float v5 = fbm3(((v_obj) * (fxk[5].y)), fxk[5].z, fxk[5].w, fxk[6].x);
	float v6 = ((heat) > (v5) ? fxk[6].y : fxk[6].z);
	vec4 v7 = vec4((vec3(fxk[6].w, fxk[7].x, fxk[7].y)) * lambert(b_nrm), fxk[7].z);
	float v8 = dot((v7).rgb, vec3(fxk[7].w, fxk[8].x, fxk[8].y));
	float v9 = (v8) * (fxk[8].z);
	float v10 = lw_facing(fxk[8].w, b_nrm_view, VIEW);
	float v11 = (fxk[9].x) - (v10);
	float v12 = (v11) * (fxk[9].y);
	float v13 = (v9) + (v12);
	float v14 = (v13) + (-fxk[9].z);
	float v15 = (v14) + (fxk[9].w);
	float v16 = fbm3(((v_obj) * (fxk[10].x)), fxk[10].y, fxk[10].z, fxk[10].w);
	float v17 = (v16) - (fxk[11].x);
	float v18 = (v17) * (fxk[11].y);
	float v19 = (v15) + (v18);
	float v20 = v19;
	vec3 v21 = ((v20) >= fxk[11].z ? vec3(fxk[11].w, fxk[12].x, fxk[12].y) : ((v20) >= fxk[12].z ? vec3(fxk[12].w, fxk[13].x, fxk[13].y) : ((v20) >= fxk[13].z ? vec3(fxk[13].w, fxk[14].x, fxk[14].y) : vec3(fxk[14].z, fxk[14].w, fxk[15].x))));
	float v22 = (heat) * (fxk[15].y);
	float v23 = (v19) + (v22);
	float v24 = v23;
	vec3 v25 = ((v24) >= fxk[15].z ? vec3(fxk[15].w, fxk[16].x, fxk[16].y) : ((v24) >= fxk[16].z ? vec3(fxk[16].w, fxk[17].x, fxk[17].y) : ((v24) >= fxk[17].z ? vec3(fxk[17].w, fxk[18].x, fxk[18].y) : vec3(fxk[18].z, fxk[18].w, fxk[19].x))));
	vec3 v26 = mix(v21, v25, clamp(v6, fxk[19].y, fxk[19].z));
	float v27 = (v6) * (fxk[19].w);
	float v28 = (fxk[20].x) + (v27);
	vec4 v29 = vec4((v26) * (v28), fxk[20].y);
	vec4 v30 = mix(vec4(fxk[20].z), v29, clamp(v4, fxk[20].w, fxk[21].x));
	vec4 S = v30;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	vec3 rad = S.rgb / max(S.a, 1e-4);
	float peak = max(max(rad.r, rad.g), max(rad.b, 1.0));
	ALBEDO = rad / peak;          // world-lit part
	EMISSION = rad - ALBEDO;      // anything brighter than 1 stays self-lit
	ALPHA = a;
}


// Lit by the game world (sun/moon, ambient, shadows) but flat: the toon bands
// are already in ALBEDO. LIGHT_COLOR carries a PI factor in Godot 4.
void light() {
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR / PI;
}
