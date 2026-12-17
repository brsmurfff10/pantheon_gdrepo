// Shared toon template (vfx/shared/shader_share.py) -- do not edit. The numbers each
// material bakes live in its <id>.json "k" list and arrive as fxk[].
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
uniform vec4 fxk[29];
#define SUN_L (vec3(fxk[0].x, -fxk[0].y, fxk[0].z))
#define SUN_E (fxk[0].w)
#define AMB_E (fxk[1].x)
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
uniform float boost = 0.0;
uniform float erode = 0.0;
uniform float fade = 0.0;
uniform float stone = 0.0;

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
	float v3 = (v2) * (fxk[4].w);
	float v4 = (v_gen.z) * (fxk[5].x);
	float v5 = (v3) + (v4);
	float v6 = max(erode, fade);
	float v7 = ((v5) > (v6) ? fxk[5].y : fxk[5].z);
	float v8 = ((v_gen.z) < (stone) ? fxk[5].w : fxk[6].x);
	float v9 = (stone) - (fxk[6].y);
	float v10 = ((v_gen.z) > (v9) ? fxk[6].z : fxk[6].w);
	float v11 = (v8) * (v10);
	float v12 = ((stone) < (fxk[7].x) ? fxk[7].y : fxk[7].z);
	float v13 = (v11) * (v12);
	float v14 = fbm3(((v_obj) * (fxk[7].w)), fxk[8].x, fxk[8].y, fxk[8].z);
	float v15 = ((v14) > (fxk[8].w) ? fxk[9].x : fxk[9].y);
	vec4 v16 = vec4((vec3(fxk[9].z, fxk[9].w, fxk[10].x)) * lambert(b_nrm), fxk[10].y);
	float v17 = dot((v16).rgb, vec3(fxk[10].z, fxk[10].w, fxk[11].x));
	float v18 = (v17) * (fxk[11].y);
	float v19 = lw_facing(fxk[11].z, b_nrm_view, VIEW);
	float v20 = (fxk[11].w) - (v19);
	float v21 = (v20) * (fxk[12].x);
	float v22 = (v18) + (v21);
	float v23 = (v22) + (fxk[12].y);
	float v24 = (v23) + (boost);
	float v25 = v24;
	vec3 v26 = ((v25) >= fxk[12].z ? vec3(fxk[12].w, fxk[13].x, fxk[13].y) : ((v25) >= fxk[13].z ? vec3(fxk[13].w, fxk[14].x, fxk[14].y) : ((v25) >= fxk[14].z ? vec3(fxk[14].w, fxk[15].x, fxk[15].y) : vec3(fxk[15].z, fxk[15].w, fxk[16].x))));
	float v27 = v24;
	vec3 v28 = ((v27) >= fxk[16].y ? vec3(fxk[16].z, fxk[16].w, fxk[17].x) : ((v27) >= fxk[17].y ? vec3(fxk[17].z, fxk[17].w, fxk[18].x) : ((v27) >= fxk[18].y ? vec3(fxk[18].z, fxk[18].w, fxk[19].x) : vec3(fxk[19].y, fxk[19].z, fxk[19].w))));
	vec3 v29 = mix(v26, v28, clamp(v15, fxk[20].x, fxk[20].y));
	float v30 = v24;
	vec3 v31 = ((v30) >= fxk[20].z ? vec3(fxk[20].w, fxk[21].x, fxk[21].y) : ((v30) >= fxk[21].z ? vec3(fxk[21].w, fxk[22].x, fxk[22].y) : ((v30) >= fxk[22].z ? vec3(fxk[22].w, fxk[23].x, fxk[23].y) : vec3(fxk[23].z, fxk[23].w, fxk[24].x))));
	vec3 v32 = mix(v29, v31, clamp(v8, fxk[24].y, fxk[24].z));
	vec3 v33 = mix(v32, vec3(fxk[24].w, fxk[25].x, fxk[25].y), clamp(v13, fxk[25].z, fxk[25].w));
	float v34 = ((v24) > (fxk[26].x) ? fxk[26].y : fxk[26].z);
	float v35 = (v34) * (fxk[26].w);
	float v36 = (fxk[27].x) - (v8);
	float v37 = (v35) * (v36);
	float v38 = (fxk[27].y) + (v37);
	float v39 = (v34) * (fxk[27].z);
	float v40 = (v39) * (v8);
	float v41 = (v38) + (v40);
	float v42 = (v13) * (fxk[27].w);
	float v43 = (v41) + (v42);
	vec4 v44 = vec4((v33) * (v43), fxk[28].x);
	vec4 v45 = mix(vec4(fxk[28].y), v44, clamp(v7, fxk[28].z, fxk[28].w));
	vec4 S = v45;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	vec3 rad = S.rgb / max(S.a, 1e-4);
	float peak = max(max(rad.r, rad.g), max(rad.b, 1.0));
	ALBEDO = rad / peak;          // world-lit part
	EMISSION = rad - ALBEDO;      // anything brighter than 1 stays self-lit
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}


// Lit by the game world (sun/moon, ambient, shadows) but flat: the toon bands
// are already in ALBEDO. LIGHT_COLOR carries a PI factor in Godot 4.
void light() {
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR / PI;
}
