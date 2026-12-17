// Shared toon template (vfx/shared/shader_share.py) -- do not edit. The numbers each
// material bakes live in its <id>.json "k" list and arrive as fxk[].
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
uniform vec4 fxk[10];
#define SUN_L (vec3(fxk[0].x, -fxk[0].y, fxk[0].z))
#define SUN_E (fxk[0].w)
#define AMB_E (fxk[1].x)
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float reach : instance_index(6) = 0.0;
instance uniform float tail : instance_index(7) = 0.0;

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
	float v2 = (((v1).x) < (reach) ? fxk[1].w : fxk[2].x);
	float v3 = (((v1).x) > (tail) ? fxk[2].y : fxk[2].z);
	float v4 = (v2) * (v3);
	float v5 = (fxk[2].w) - (fade);
	float v6 = (v4) * (v5);
	float v7 = ((v1).y) * (fxk[3].x);
	float v8 = ((v1).x) * (fxk[3].y);
	float v9 = (v7) + (v8);
	float v10 = (v9) + (fxk[3].z);
	float v11 = (boost) * (fxk[3].w);
	float v12 = (v10) + (v11);
	float v13 = v12;
	vec3 v14 = ((v13) >= fxk[4].x ? vec3(fxk[4].y, fxk[4].z, fxk[4].w) : ((v13) >= fxk[5].x ? vec3(fxk[5].y, fxk[5].z, fxk[5].w) : ((v13) >= fxk[6].x ? vec3(fxk[6].y, fxk[6].z, fxk[6].w) : vec3(fxk[7].x, fxk[7].y, fxk[7].z))));
	float v15 = ((v12) > (fxk[7].w) ? fxk[8].x : fxk[8].y);
	float v16 = (v15) * (fxk[8].z);
	float v17 = (fxk[8].w) + (v16);
	vec4 v18 = vec4((v14) * (v17), fxk[9].x);
	vec4 v19 = mix(vec4(fxk[9].y), v18, clamp(v6, fxk[9].z, fxk[9].w));
	vec4 S = v19;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALPHA = a;
}
