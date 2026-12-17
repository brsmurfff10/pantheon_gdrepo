// Auto-generated from Blender material "SKD_SnowGustDeep" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0131;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by skadi_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.1;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float hide : instance_index(7) = 0.0;
instance uniform float hot : instance_index(8) = 0.0;
instance uniform float nodry : instance_index(9) = 0.0;
instance uniform float seed : instance_index(10) = 0.0;
instance uniform float tail : instance_index(11) = 0.0;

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
	vec3 v1 = vec3(UV.x, 1.0 - UV.y, 0.0);
	float v2 = (1.001000) - (hide);
	float v3 = (((v1).x) < (v2) ? 1.0 : 0.0);
	float v4 = ((v1).y) * (7.000000);
	float v5 = ((v1).x) * (0.900000);
	vec3 v6 = vec3(v4, v5, seed);
	float v7 = fbm3(((v6) * (1.000000)), 0.000000, 0.500000, 0.000000);
	float v8 = clamp((0.000000 + ((v7) - (0.320000)) / max((0.680000) - (0.320000), 1e-6) * ((1.000000) - (0.000000))), min(0.000000, 1.000000), max(0.000000, 1.000000));
	float v9 = (v8) - (0.500000);
	float v10 = (v9) * (0.180000);
	float v11 = (tail) + (v10);
	float v12 = (((v1).x) > (v11) ? 1.0 : 0.0);
	float v13 = (v3) * (v12);
	float v14 = (0.300000) - ((v1).x);
	float v15 = (1.000000) - (nodry);
	float v16 = (v14) * (v15);
	float v17 = (tail) + (0.160000);
	float v18 = (v17) - ((v1).x);
	float v19 = ((tail) > (0.001000) ? 1.0 : 0.0);
	float v20 = (v18) * (v19);
	float v21 = max(v16, v20);
	float v22 = (v21) * (2.600000);
	float v23 = ((v8) > (v22) ? 1.0 : 0.0);
	float v24 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v25 = clamp((0.001000 + ((v24) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v26 = max(erode, fade);
	float v27 = ((v25) > (v26) ? 1.0 : 0.0);
	float v28 = (v23) * (v27);
	float v29 = (v13) * (v28);
	float v30 = (v8) - (0.500000);
	float v31 = (v30) * (0.120000);
	float v32 = ((v1).y) + (v31);
	float v33 = ((v32) > (0.900000) ? 1.0 : 0.0);
	float v34 = ((boost) > (0.500000) ? 1.0 : 0.0);
	float v35 = max(v33, v34);
	float v36 = ((v1).y) - (0.500000);
	float v37 = abs(v36);
	float v38 = (hot) * (0.150000);
	float v39 = ((v37) < (v38) ? 1.0 : 0.0);
	float v40 = (((v1).y) < (0.140000) ? 1.0 : 0.0);
	float v41 = (((v1).y) > (0.780000) ? 1.0 : 0.0);
	float v42 = ((v1).y) * (23.000000);
	float v43 = ((v1).x) * (1.700000);
	vec3 v44 = vec3(v42, v43, seed);
	float v45 = fbm3(((v44) * (1.000000)), 0.000000, 0.500000, 0.000000);
	float v46 = clamp((0.000000 + ((v45) - (0.320000)) / max((0.680000) - (0.320000), 1e-6) * ((1.000000) - (0.000000))), min(0.000000, 1.000000), max(0.000000, 1.000000));
	float v47 = ((v46) < (0.700000) ? 1.0 : 0.0);
	float v48 = (v41) * (v47);
	float v49 = ((v8) > (0.620000) ? 1.0 : 0.0);
	float v50 = ((v46) > (0.780000) ? 1.0 : 0.0);
	float v51 = max(v49, v50);
	float v52 = (((v1).y) > (0.180000) ? 1.0 : 0.0);
	float v53 = (v51) * (v52);
	vec3 v54 = mix(vec3(0.440000, 0.640000, 0.840000), vec3(0.200000, 0.340000, 0.520000), clamp(v53, 0.0, 1.0));
	vec3 v55 = mix(v54, vec3(0.720000, 0.870000, 0.970000), clamp(v48, 0.0, 1.0));
	vec3 v56 = mix(v55, vec3(0.025000, 0.200000, 0.420000), clamp(v40, 0.0, 1.0));
	vec3 v57 = mix(v56, vec3(0.100000, 0.600000, 0.860000), clamp(v39, 0.0, 1.0));
	vec3 v58 = mix(v57, vec3(0.930000, 0.980000, 1.000000), clamp(v35, 0.0, 1.0));
	float v59 = (v35) * (0.000000);
	float v60 = (1.000000) + (v59);
	float v61 = (v39) * (0.250000);
	float v62 = (v60) + (v61);
	vec4 v63 = vec4((v58) * (v62), 1.0);
	vec4 v64 = mix(vec4(0.0), v63, clamp(v29, 0.0, 1.0));
	vec4 S = v64;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
