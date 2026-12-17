// Auto-generated from Blender material "LYR_ScanCoat" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0110;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by lyra_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.12;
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
	float v1 = lw_facing(0.400000, b_nrm_view, VIEW);
	float v2 = ((v1) > (0.780000) ? 1.0 : 0.0);
	float v3 = (v2) * (0.900000);
	float v4 = ((v_obj).z) * (7.000000);
	float v5 = fx_frame / 24.0;
	float v6 = (v5) * (2.000000);
	float v7 = (v4) + (v6);
	float v8 = fract(v7);
	float v9 = ((v8) < (0.220000) ? 1.0 : 0.0);
	float v10 = (v9) * (0.500000);
	float v11 = max(v3, v10);
	float v12 = ((v_obj).z) * (1.300000);
	float v13 = (v5) * (1.000000);
	float v14 = (v12) + (v13);
	float v15 = fract(v14);
	float v16 = (v15) - (0.500000);
	float v17 = abs(v16);
	float v18 = ((v17) < (0.040000) ? 1.0 : 0.0);
	float v19 = (v18) * (0.800000);
	float v20 = max(0.100000, v19);
	float v21 = max(v11, v20);
	float v22 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v23 = clamp((0.001000 + ((v22) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v24 = max(erode, fade);
	float v25 = ((v23) > (v24) ? 1.0 : 0.0);
	float v26 = (1.000000) - (fade);
	float v27 = (v25) * (v26);
	float v28 = (v21) * (v27);
	float v29 = max(v2, v18);
	vec3 v30 = mix(vec3(0.050000, 0.010000, 0.130000), vec3(0.900000, 0.025000, 0.480000), clamp(v9, 0.0, 1.0));
	vec3 v31 = mix(v30, vec3(0.320000, 0.950000, 1.000000), clamp(v29, 0.0, 1.0));
	float v32 = max(v2, v18);
	float v33 = (0.800000) + (boost);
	float v34 = (v32) * (v33);
	float v35 = (1.000000) + (v34);
	vec4 v36 = vec4((v31) * (v35), 1.0);
	vec4 v37 = mix(vec4(0.0), v36, clamp(v28, 0.0, 1.0));
	vec4 S = v37;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
