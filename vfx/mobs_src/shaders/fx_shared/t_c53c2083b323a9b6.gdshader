// Shared toon template (vfx/shared/shader_share.py) -- do not edit. The numbers each
// material bakes live in its <id>.json "k" list and arrive as fxk[].
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
uniform vec4 fxk[23];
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
	vec4 v14 = vec4((vec3(fxk[7].w, fxk[8].x, fxk[8].y)) * lambert(b_nrm), fxk[8].z);
	float v15 = dot((v14).rgb, vec3(fxk[8].w, fxk[9].x, fxk[9].y));
	float v16 = (v15) * (fxk[9].z);
	float v17 = lw_facing(fxk[9].w, b_nrm_view, VIEW);
	float v18 = (fxk[10].x) - (v17);
	float v19 = (v18) * (fxk[10].y);
	float v20 = (v16) + (v19);
	float v21 = (v20) + (-fxk[10].z);
	float v22 = (v21) + (boost);
	float v23 = v22;
	vec3 v24 = ((v23) >= fxk[10].w ? vec3(fxk[11].x, fxk[11].y, fxk[11].z) : ((v23) >= fxk[11].w ? vec3(fxk[12].x, fxk[12].y, fxk[12].z) : ((v23) >= fxk[12].w ? vec3(fxk[13].x, fxk[13].y, fxk[13].z) : vec3(fxk[13].w, fxk[14].x, fxk[14].y))));
	float v25 = v22;
	vec3 v26 = ((v25) >= fxk[14].z ? vec3(fxk[14].w, fxk[15].x, fxk[15].y) : ((v25) >= fxk[15].z ? vec3(fxk[15].w, fxk[16].x, fxk[16].y) : ((v25) >= fxk[16].z ? vec3(fxk[16].w, fxk[17].x, fxk[17].y) : vec3(fxk[17].z, fxk[17].w, fxk[18].x))));
	vec3 v27 = mix(v24, v26, clamp(v8, fxk[18].y, fxk[18].z));
	vec3 v28 = mix(v27, vec3(fxk[18].w, fxk[19].x, fxk[19].y), clamp(v13, fxk[19].z, fxk[19].w));
	float v29 = ((v22) > (fxk[20].x) ? fxk[20].y : fxk[20].z);
	float v30 = (v29) * (fxk[20].w);
	float v31 = (fxk[21].x) - (v8);
	float v32 = (v30) * (v31);
	float v33 = (fxk[21].y) + (v32);
	float v34 = (v29) * (fxk[21].z);
	float v35 = (v34) * (v8);
	float v36 = (v33) + (v35);
	float v37 = (v13) * (fxk[21].w);
	float v38 = (v36) + (v37);
	vec4 v39 = vec4((v28) * (v38), fxk[22].x);
	vec4 v40 = mix(vec4(fxk[22].y), v39, clamp(v7, fxk[22].z, fxk[22].w));
	vec4 S = v40;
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
