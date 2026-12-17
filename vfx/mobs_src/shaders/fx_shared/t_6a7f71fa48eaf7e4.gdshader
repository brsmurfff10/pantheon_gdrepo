// Shared toon template (vfx/shared/shader_share.py) -- do not edit. The numbers each
// material bakes live in its <id>.json "k" list and arrive as fxk[].
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
uniform vec4 fxk[9];
#define SUN_L (vec3(fxk[0].x, -fxk[0].y, fxk[0].z))
#define SUN_E (fxk[0].w)
#define AMB_E (fxk[1].x)
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float fade : instance_index(4) = 0.0;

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
	vec3 v1 = vec3(UV.x, fxk[1].y - UV.y, fxk[1].z);
	float v2 = (((v1).x) < fxk[1].w ? fxk[2].x : pow((v1).x, fxk[2].y));
	float v3 = (v2) * (fxk[2].z);
	float v4 = (fxk[2].w) - (fade);
	float v5 = (v3) * (v4);
	float v6 = ((v1).x) * (fxk[3].x);
	float v7 = ((v1).y) - (fxk[3].y);
	float v8 = abs(v7);
	float v9 = (v8) * (fxk[3].z);
	float v10 = (fxk[3].w) - (v9);
	float v11 = (v10) * (fxk[4].x);
	float v12 = (v6) + (v11);
	float v13 = v12;
	vec3 v14 = ((v13) >= fxk[4].y ? vec3(fxk[4].z, fxk[4].w, fxk[5].x) : ((v13) >= fxk[5].y ? vec3(fxk[5].z, fxk[5].w, fxk[6].x) : vec3(fxk[6].y, fxk[6].z, fxk[6].w)));
	vec4 v15 = vec4((v14) * (fxk[7].x), fxk[7].y);
	vec4 v16 = mix(vec4(fxk[7].z), v15, clamp(v5, fxk[7].w, fxk[8].x));
	vec4 S = v16;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALPHA = a;
}
