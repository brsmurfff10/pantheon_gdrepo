// Auto-generated from Blender material "HRT_Smear" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0123;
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
	vec3 v1 = vec3(UV.x, 1.0 - UV.y, 0.0);
	float v2 = (((v1).x) < (reach) ? 1.0 : 0.0);
	float v3 = (((v1).x) > (tail) ? 1.0 : 0.0);
	float v4 = (v2) * (v3);
	float v5 = (1.000000) - (fade);
	float v6 = (v4) * (v5);
	float v7 = ((v1).y) * (0.600000);
	float v8 = ((v1).x) * (0.200000);
	float v9 = (v7) + (v8);
	float v10 = (v9) + (0.300000);
	float v11 = (boost) * (0.300000);
	float v12 = (v10) + (v11);
	float v13 = v12;
	vec3 v14 = ((v13) >= 0.970000 ? vec3(0.900000, 1.000000, 1.000000) : ((v13) >= 0.720000 ? vec3(0.400000, 0.800000, 1.000000) : ((v13) >= 0.450000 ? vec3(0.160000, 0.460000, 0.760000) : vec3(0.060000, 0.200000, 0.400000))));
	float v15 = ((v12) > (0.970000) ? 1.0 : 0.0);
	float v16 = (v15) * (0.800000);
	float v17 = (1.000000) + (v16);
	vec4 v18 = vec4((v14) * (v17), 1.0);
	vec4 v19 = mix(vec4(0.0), v18, clamp(v6, 0.0, 1.0));
	vec4 S = v19;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALPHA = a;
}
