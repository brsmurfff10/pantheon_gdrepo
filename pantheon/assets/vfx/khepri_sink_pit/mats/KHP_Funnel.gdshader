// Auto-generated from Blender material "KHP_Funnel" by vfx/shared/godot_export.py -- do not edit.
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
	float v7 = (v6) * (1.000000);
	float v8 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v9 = (1.000000) - (v8);
	float v10 = (v9) * (0.000000);
	float v11 = (v7) + (v10);
	float v12 = (v11) + (0.000000);
	float v13 = (v12) * (0.420000);
	float v14 = (v13) + (0.480000);
	float v15 = ((v_obj).z) * (-1.052632);
	float v16 = (v15) * (0.720000);
	float v17 = (v14) - (v16);
	float v18 = atan((v_obj).y, (v_obj).x);
	float v19 = (v18) * (0.477465);
	float v20 = ((v_obj).x) * ((v_obj).x);
	float v21 = ((v_obj).y) * ((v_obj).y);
	float v22 = (v20) + (v21);
	float v23 = sqrt(max(v22, 0.0));
	float v24 = (v23) + (0.030000);
	float v25 = log(v24) / log(2.718000);
	float v26 = (v25) * (1.600000);
	float v27 = (v19) + (v26);
	float v28 = fract(v27);
	float v29 = ((v28) < (0.420000) ? 1.0 : 0.0);
	float v30 = (v29) * (0.120000);
	float v31 = (v17) - (v30);
	float v32 = (v31) + (boost);
	float v33 = v32;
	vec3 v34 = ((v33) >= 0.970000 ? vec3(1.000000, 0.930000, 0.760000) : ((v33) >= 0.800000 ? vec3(0.930000, 0.700000, 0.360000) : ((v33) >= 0.550000 ? vec3(0.720000, 0.420000, 0.160000) : ((v33) >= 0.320000 ? vec3(0.420000, 0.200000, 0.060000) : ((v33) >= 0.120000 ? vec3(0.085000, 0.028000, 0.008000) : vec3(0.030000, 0.011000, 0.004000))))));
	float v35 = ((v32) > (0.970000) ? 1.0 : 0.0);
	float v36 = (v35) * (0.800000);
	float v37 = (1.000000) + (v36);
	vec4 v38 = vec4((v34) * (v37), 1.0);
	vec4 v39 = mix(vec4(0.0), v38, clamp(v4, 0.0, 1.0));
	vec4 S = v39;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
