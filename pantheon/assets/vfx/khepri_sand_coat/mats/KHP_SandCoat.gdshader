// Auto-generated from Blender material "KHP_SandCoat" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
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
instance uniform float erode : instance_index(2) = 0.0;
instance uniform float fade : instance_index(3) = 0.0;
instance uniform float level : instance_index(4) = 0.0;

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
	float v1 = fbm3(((v_obj) * (9.000000)), 1.000000, 0.500000, 0.000000);
	float v2 = (v1) - (0.500000);
	float v3 = (v2) * (0.160000);
	float v4 = (level) + (v3);
	float v5 = (((v_obj).z) < (v4) ? 1.0 : 0.0);
	float v6 = (level) - (0.120000);
	float v7 = (((v_obj).z) > (v6) ? 1.0 : 0.0);
	float v8 = ((v_obj).x) * (18.000000);
	float v9 = ((v_obj).y) * (18.000000);
	vec3 v10 = vec3(v8, v9, 5.000000);
	float v11 = fbm3(((v10) * (1.000000)), 0.000000, 0.500000, 0.000000);
	float v12 = ((v11) > (0.520000) ? 1.0 : 0.0);
	float v13 = (level) - (0.420000);
	float v14 = (((v_obj).z) > (v13) ? 1.0 : 0.0);
	float v15 = (v12) * (v14);
	float v16 = max(v7, v15);
	float v17 = (v1) * (0.100000);
	float v18 = (0.200000) + (v17);
	float v19 = (((v_obj).z) < (v18) ? 1.0 : 0.0);
	float v20 = max(v16, v19);
	float v21 = (v5) * (v20);
	float v22 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v23 = clamp((0.001000 + ((v22) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v24 = max(erode, fade);
	float v25 = ((v23) > (v24) ? 1.0 : 0.0);
	float v26 = (v21) * (v25);
	vec4 v27 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v28 = dot((v27).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v29 = (v28) * (0.750000);
	float v30 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v31 = (1.000000) - (v30);
	float v32 = (v31) * (0.300000);
	float v33 = (v29) + (v32);
	float v34 = (v33) + (0.000000);
	float v35 = ((v1) > (0.550000) ? 1.0 : 0.0);
	float v36 = (v35) - (0.500000);
	float v37 = (v36) * (0.140000);
	float v38 = (v34) + (v37);
	float v39 = v38;
	vec3 v40 = ((v39) >= 0.860000 ? vec3(1.000000, 0.930000, 0.760000) : ((v39) >= 0.660000 ? vec3(0.930000, 0.700000, 0.360000) : ((v39) >= 0.380000 ? vec3(0.720000, 0.420000, 0.160000) : vec3(0.420000, 0.200000, 0.060000))));
	float v41 = ((v38) > (0.860000) ? 1.0 : 0.0);
	float v42 = (v41) * (0.900000);
	float v43 = (1.000000) + (v42);
	vec4 v44 = vec4((v40) * (v43), 1.0);
	vec4 v45 = mix(vec4(0.0), v44, clamp(v26, 0.0, 1.0));
	vec4 S = v45;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
