// Auto-generated from Blender material "ORN_Pool" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0271;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by oren_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.18;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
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
	float v1 = fbm3(((v_obj) * (2.500000)), 1.500000, 0.500000, 0.000000);
	float v2 = clamp((0.001000 + ((v1) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? 1.0 : 0.0);
	float v5 = (((v_obj).z) > (0.064000) ? 1.0 : 0.0);
	vec4 v6 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v7 = dot((v6).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v8 = (v7) * (1.000000);
	float v9 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v10 = (1.000000) - (v9);
	float v11 = (v10) * (0.000000);
	float v12 = (v8) + (v11);
	float v13 = (v12) + (0.000000);
	float v14 = ((v13) > (0.700000) ? 1.0 : 0.0);
	float v15 = (v5) * (v14);
	float v16 = fx_frame / 90.0;
	float v17 = (v16) * (2.000000);
	float v18 = fbm4(vec4((v_obj) * (5.000000), (v17) * (5.000000)), 0.000000, 0.500000, 0.000000);
	float v19 = ((v18) > (0.790000) ? 1.0 : 0.0);
	float v20 = max(v15, v19);
	float v21 = ((v13) > (0.500000) ? 1.0 : 0.0);
	float v22 = (v5) * (v21);
	float v23 = (((v_obj).z) < (0.022000) ? 1.0 : 0.0);
	float v24 = ((v_obj).x) * (1.600000);
	float v25 = ((v_obj).y) * (4.500000);
	vec3 v26 = vec3(v24, v25, 0.000000);
	float v27 = fbm4(vec4((v26) * (1.400000), (v16) * (1.400000)), 1.000000, 0.500000, 0.000000);
	float v28 = ((v27) > (0.680000) ? 1.0 : 0.0);
	float v29 = ((v27) < (0.710000) ? 1.0 : 0.0);
	float v30 = (v28) * (v29);
	float v31 = ((v27) > (0.600000) ? 1.0 : 0.0);
	vec3 v32 = mix(vec3(0.006000, 0.007000, 0.011000), vec3(0.040000, 0.050000, 0.078000), clamp(v31, 0.0, 1.0));
	vec3 v33 = mix(v32, vec3(0.130000, 0.155000, 0.220000), clamp(v30, 0.0, 1.0));
	vec3 v34 = mix(v33, vec3(0.040000, 0.050000, 0.078000), clamp(v23, 0.0, 1.0));
	vec3 v35 = mix(v34, vec3(0.040000, 0.050000, 0.078000), clamp(v5, 0.0, 1.0));
	vec3 v36 = mix(v35, vec3(0.130000, 0.155000, 0.220000), clamp(v22, 0.0, 1.0));
	vec3 v37 = mix(v36, vec3(1.000000, 0.950000, 0.850000), clamp(v20, 0.0, 1.0));
	float v38 = (v20) * (1.300000);
	float v39 = (1.000000) + (v38);
	vec4 v40 = vec4((v37) * (v39), 1.0);
	vec4 v41 = mix(vec4(0.0), v40, clamp(v4, 0.0, 1.0));
	vec4 S = v41;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
