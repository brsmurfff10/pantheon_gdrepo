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
uniform float dry = 0.0;
uniform float erode = 0.0;
uniform float fade = 0.0;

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
	float v5 = ((v_gen.z) < (dry) ? fxk[5].y : fxk[5].z);
	float v6 = (dry) - (fxk[5].w);
	float v7 = ((v_gen.z) > (v6) ? fxk[6].x : fxk[6].y);
	float v8 = (v5) * (v7);
	float v9 = ((dry) < (fxk[6].z) ? fxk[6].w : fxk[7].x);
	float v10 = (v8) * (v9);
	vec4 v11 = vec4((vec3(fxk[7].y, fxk[7].z, fxk[7].w)) * lambert(b_nrm), fxk[8].x);
	float v12 = dot((v11).rgb, vec3(fxk[8].y, fxk[8].z, fxk[8].w));
	float v13 = (v12) * (fxk[9].x);
	float v14 = lw_facing(fxk[9].y, b_nrm_view, VIEW);
	float v15 = (fxk[9].z) - (v14);
	float v16 = (v15) * (fxk[9].w);
	float v17 = (v13) + (v16);
	float v18 = (v17) + (fxk[10].x);
	float v19 = (v18) + (boost);
	float v20 = v19;
	vec3 v21 = ((v20) >= fxk[10].y ? vec3(fxk[10].z, fxk[10].w, fxk[11].x) : ((v20) >= fxk[11].y ? vec3(fxk[11].z, fxk[11].w, fxk[12].x) : ((v20) >= fxk[12].y ? vec3(fxk[12].z, fxk[12].w, fxk[13].x) : vec3(fxk[13].y, fxk[13].z, fxk[13].w))));
	float v22 = v19;
	vec3 v23 = ((v22) >= fxk[14].x ? vec3(fxk[14].y, fxk[14].z, fxk[14].w) : ((v22) >= fxk[15].x ? vec3(fxk[15].y, fxk[15].z, fxk[15].w) : ((v22) >= fxk[16].x ? vec3(fxk[16].y, fxk[16].z, fxk[16].w) : vec3(fxk[17].x, fxk[17].y, fxk[17].z))));
	vec3 v24 = mix(v21, v23, clamp(v5, fxk[17].w, fxk[18].x));
	vec3 v25 = mix(v24, vec3(fxk[18].y, fxk[18].z, fxk[18].w), clamp(v10, fxk[19].x, fxk[19].y));
	float v26 = ((v19) > (fxk[19].z) ? fxk[19].w : fxk[20].x);
	float v27 = (v26) * (fxk[20].y);
	float v28 = (fxk[20].z) - (v5);
	float v29 = (v27) * (v28);
	float v30 = (fxk[20].w) + (v29);
	float v31 = (v10) * (fxk[21].x);
	float v32 = (v30) + (v31);
	vec4 v33 = vec4((v25) * (v32), fxk[21].y);
	vec4 v34 = mix(vec4(fxk[21].z), v33, clamp(v4, fxk[21].w, fxk[22].x));
	vec4 S = v34;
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
