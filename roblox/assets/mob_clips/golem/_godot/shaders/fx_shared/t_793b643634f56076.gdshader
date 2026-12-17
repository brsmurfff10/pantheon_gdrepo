// Shared toon template (vfx/shared/shader_share.py) -- do not edit. The numbers each
// material bakes live in its <id>.json "k" list and arrive as fxk[].
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
uniform vec4 fxk[16];
#define SUN_L (vec3(fxk[0].x, -fxk[0].y, fxk[0].z))
#define SUN_E (fxk[0].w)
#define AMB_E (fxk[1].x)
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
uniform float boost = 0.0;
uniform float dim = 0.0;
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
	vec4 v5 = vec4((vec3(fxk[5].y, fxk[5].z, fxk[5].w)) * lambert(b_nrm), fxk[6].x);
	float v6 = dot((v5).rgb, vec3(fxk[6].y, fxk[6].z, fxk[6].w));
	float v7 = (v6) * (fxk[7].x);
	float v8 = lw_facing(fxk[7].y, b_nrm_view, VIEW);
	float v9 = (fxk[7].z) - (v8);
	float v10 = (v9) * (fxk[7].w);
	float v11 = (v7) + (v10);
	float v12 = (v11) + (-fxk[8].x);
	float v13 = (v12) + (boost);
	float v14 = v13;
	vec3 v15 = ((v14) >= fxk[8].y ? vec3(fxk[8].z, fxk[8].w, fxk[9].x) : ((v14) >= fxk[9].y ? vec3(fxk[9].z, fxk[9].w, fxk[10].x) : ((v14) >= fxk[10].y ? vec3(fxk[10].z, fxk[10].w, fxk[11].x) : vec3(fxk[11].y, fxk[11].z, fxk[11].w))));
	vec3 v16 = mix(v15, vec3(fxk[12].x, fxk[12].y, fxk[12].z), clamp(dim, fxk[12].w, fxk[13].x));
	float v17 = ((v13) > (fxk[13].y) ? fxk[13].z : fxk[13].w);
	float v18 = (v17) * (fxk[14].x);
	float v19 = (fxk[14].y) + (v18);
	float v20 = (dim) * (fxk[14].z);
	float v21 = (fxk[14].w) - (v20);
	float v22 = (v19) * (v21);
	vec4 v23 = vec4((v16) * (v22), fxk[15].x);
	vec4 v24 = mix(vec4(fxk[15].y), v23, clamp(v4, fxk[15].z, fxk[15].w));
	vec4 S = v24;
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
