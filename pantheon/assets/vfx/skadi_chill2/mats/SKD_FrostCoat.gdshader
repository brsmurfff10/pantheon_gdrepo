// Auto-generated from Blender material "SKD_FrostCoat" by vfx/shared/godot_export.py -- do not edit.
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
uniform float fx_hdr_keep = 0.16;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float level : instance_index(6) = 0.0;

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
	float v1 = fbm3(((v_obj) * (7.000000)), 1.000000, 0.500000, 0.000000);
	float v2 = (v1) - (0.500000);
	float v3 = (v2) * (0.180000);
	float v4 = (level) + (v3);
	float v5 = (((v_obj).z) < (v4) ? 1.0 : 0.0);
	float v6 = ((v_obj).x) * (16.000000);
	float v7 = ((v_obj).y) * (16.000000);
	vec3 v8 = vec3(v6, v7, 3.000000);
	float v9 = fbm3(((v8) * (1.000000)), 0.000000, 0.500000, 0.000000);
	float v10 = ((v9) > (0.600000) ? 1.0 : 0.0);
	float v11 = (v4) + (0.130000);
	float v12 = (((v_obj).z) < (v11) ? 1.0 : 0.0);
	float v13 = (v10) * (v12);
	float v14 = (((v_obj).z) > (v4) ? 1.0 : 0.0);
	float v15 = (v13) * (v14);
	float v16 = max(v5, v15);
	float v17 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v18 = clamp((0.001000 + ((v17) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v19 = max(erode, fade);
	float v20 = ((v18) > (v19) ? 1.0 : 0.0);
	float v21 = (v16) * (v20);
	vec4 v22 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v23 = dot((v22).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v24 = (v23) * (0.700000);
	float v25 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v26 = (1.000000) - (v25);
	float v27 = (v26) * (0.350000);
	float v28 = (v24) + (v27);
	float v29 = (v28) + (0.050000);
	vec4 v30 = voronoi3((v_obj) * (11.000000), 1.000000);
	vec3 v31 = voronoi3c((v_obj) * (11.000000), 1.000000);
	float v32 = dot(v31, vec3(0.2126, 0.7152, 0.0722));
	float v33 = (v32) - (0.500000);
	float v34 = (v33) * (0.300000);
	float v35 = (v29) + (v34);
	float v36 = (v4) - (0.045000);
	float v37 = (((v_obj).z) > (v36) ? 1.0 : 0.0);
	float v38 = max(v37, v15);
	float v39 = (v38) * (0.350000);
	float v40 = (v35) + (v39);
	float v41 = (v40) + (boost);
	float v42 = v41;
	vec3 v43 = ((v42) >= 0.920000 ? vec3(0.930000, 0.980000, 1.000000) : ((v42) >= 0.620000 ? vec3(0.720000, 0.870000, 0.970000) : ((v42) >= 0.420000 ? vec3(0.440000, 0.640000, 0.840000) : ((v42) >= 0.220000 ? vec3(0.100000, 0.600000, 0.860000) : vec3(0.025000, 0.200000, 0.420000)))));
	float v44 = ((v41) > (0.920000) ? 1.0 : 0.0);
	float v45 = (v44) * (0.900000);
	float v46 = (1.000000) + (v45);
	vec4 v47 = vec4((v43) * (v46), 1.0);
	vec4 v48 = mix(vec4(0.0), v47, clamp(v21, 0.0, 1.0));
	vec4 S = v48;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
