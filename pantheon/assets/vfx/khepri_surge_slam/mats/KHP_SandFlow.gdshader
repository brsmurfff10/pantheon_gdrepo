// Auto-generated from Blender material "KHP_SandFlow" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0126;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by khepri_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.16;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;

void vertex() {
	v_obj = blender_dir(VERTEX);
	v_gen = (v_obj - gen_min) / max(gen_size, vec3(1e-5));
	b_pos = blender_dir((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz) / fx_world_scale;
	b_nrm = normalize(blender_dir((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz));
	b_obj_loc = blender_dir(MODEL_MATRIX[3].xyz);
	VERTEX = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 b_nrm_view = FRONT_FACING ? NORMAL : -NORMAL;
	vec3 b_inc = normalize(blender_dir((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz));
	vec3 b_nrm_obj = b_nrm;
	float v1 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v2 = clamp((0.001000 + ((v1) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? 1.0 : 0.0);
	vec4 v5 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v6 = dot((v5).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v7 = (v6) * (0.650000);
	float v8 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v9 = (1.000000) - (v8);
	float v10 = (v9) * (0.450000);
	float v11 = (v7) + (v10);
	float v12 = (v11) + (0.000000);
	float v13 = ((v_obj).x) * (22.000000);
	float v14 = ((v_obj).y) * (22.000000);
	float v15 = ((v_obj).z) * (1.200000);
	vec3 v16 = vec3(v13, v14, v15);
	float v17 = fbm3(((v16) * (1.000000)), 0.000000, 0.500000, 0.000000);
	float v18 = ((v17) > (0.580000) ? 1.0 : 0.0);
	float v19 = (v18) - (0.500000);
	float v20 = (v19) * (0.100000);
	float v21 = (v12) + (v20);
	float v22 = (v21) + (boost);
	float v23 = v22;
	vec3 v24 = ((v23) >= 0.940000 ? vec3(1.000000, 0.930000, 0.760000) : ((v23) >= 0.760000 ? vec3(0.930000, 0.700000, 0.360000) : ((v23) >= 0.500000 ? vec3(0.720000, 0.420000, 0.160000) : ((v23) >= 0.260000 ? vec3(0.420000, 0.200000, 0.060000) : vec3(0.085000, 0.028000, 0.008000)))));
	float v25 = ((v22) > (0.940000) ? 1.0 : 0.0);
	float v26 = (v25) * (1.300000);
	float v27 = (1.000000) + (v26);
	vec4 v28 = vec4((v24) * (v27), 1.0);
	vec4 v29 = mix(vec4(0.0), v28, clamp(v4, 0.0, 1.0));
	vec4 S = v29;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
