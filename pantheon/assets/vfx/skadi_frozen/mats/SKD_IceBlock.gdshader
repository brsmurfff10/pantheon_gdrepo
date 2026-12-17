// Auto-generated from Blender material "SKD_IceBlock" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0131;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by skadi_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.14;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float frost : instance_index(5) = 0.0;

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
	float v5 = lw_facing(0.350000, b_nrm_view, VIEW);
	float v6 = ((v5) > (0.720000) ? 1.0 : 0.0);
	float v7 = (v6) * (0.850000);
	float v8 = max(0.500000, v7);
	float v9 = (v4) * (v8);
	float v10 = (1.000000) - (fade);
	float v11 = (v9) * (v10);
	float v12 = (v6) * (1.000000);
	vec4 v13 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v14 = dot((v13).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v15 = (v14) * (0.600000);
	float v16 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v17 = (1.000000) - (v16);
	float v18 = (v17) * (0.450000);
	float v19 = (v15) + (v18);
	float v20 = (v19) + (0.020000);
	vec4 v21 = voronoi3((v_obj) * (9.000000), 1.000000);
	vec3 v22 = voronoi3c((v_obj) * (9.000000), 1.000000);
	float v23 = dot(v22, vec3(0.2126, 0.7152, 0.0722));
	float v24 = (v23) - (0.500000);
	float v25 = (v24) * (0.220000);
	float v26 = (v20) + (v25);
	float v27 = (frost) * (0.100000);
	float v28 = (v26) + (v27);
	float v29 = fbm3(((v_obj) * (14.000000)), 1.000000, 0.500000, 0.000000);
	float v30 = (frost) * (0.550000);
	float v31 = (1.000000) - (v30);
	float v32 = ((v29) > (v31) ? 1.0 : 0.0);
	float v33 = (v32) * (0.220000);
	float v34 = (v28) + (v33);
	float v35 = (v34) + (boost);
	float v36 = v35;
	vec3 v37 = ((v36) >= 0.860000 ? vec3(0.930000, 0.980000, 1.000000) : ((v36) >= 0.660000 ? vec3(0.720000, 0.870000, 0.970000) : ((v36) >= 0.500000 ? vec3(0.440000, 0.640000, 0.840000) : ((v36) >= 0.330000 ? vec3(0.100000, 0.600000, 0.860000) : ((v36) >= 0.160000 ? vec3(0.025000, 0.200000, 0.420000) : vec3(0.030000, 0.075000, 0.180000))))));
	vec3 v38 = mix(v37, vec3(0.720000, 0.870000, 0.970000), clamp(v12, 0.0, 1.0));
	float v39 = ((v35) > (0.860000) ? 1.0 : 0.0);
	float v40 = (v39) * (0.900000);
	float v41 = (1.000000) + (v40);
	vec4 v42 = vec4((v38) * (v41), 1.0);
	vec4 v43 = mix(vec4(0.0), v42, clamp(v11, 0.0, 1.0));
	vec4 S = v43;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
