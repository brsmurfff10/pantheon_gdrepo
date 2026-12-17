// Auto-generated from Blender material "SKD_IcePatch" by vfx/shared/godot_export.py -- do not edit.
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
	float v5 = (1.000000) - (fade);
	float v6 = (v4) * (v5);
	float v7 = fx_frame / 60.0;
	float v8 = fbm4(vec4((v_obj) * (5.000000), (v7) * (5.000000)), 1.500000, 0.500000, 0.000000);
	float v9 = ((v8) > (0.790000) ? 1.0 : 0.0);
	vec4 v10 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v11 = dot((v10).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v12 = (v11) * (0.800000);
	float v13 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v14 = (1.000000) - (v13);
	float v15 = (v14) * (0.250000);
	float v16 = (v12) + (v15);
	float v17 = (v16) + (0.000000);
	float v18 = (v17) * (0.550000);
	float v19 = (v18) + (0.180000);
	float v20 = ((v_obj).y) * (0.600000);
	float v21 = ((v_obj).x) + (v20);
	float v22 = (v21) * (2.200000);
	float v23 = (v7) * (1.000000);
	float v24 = (v22) + (v23);
	float v25 = fract(v24);
	float v26 = ((v25) < (0.160000) ? 1.0 : 0.0);
	float v27 = (v26) * (0.200000);
	float v28 = (v19) + (v27);
	float v29 = (((v_obj).z) > (0.035000) ? 1.0 : 0.0);
	float v30 = (v29) * (0.260000);
	float v31 = (v28) + (v30);
	vec4 v32 = voronoi3((v_obj) * (1.900000), 1.000000);
	vec3 v33 = voronoi3c((v_obj) * (1.900000), 1.000000);
	float v34 = voronoi_edge((v_obj) * (1.900000), 1.000000);
	float v35 = ((v34) < (0.022000) ? 1.0 : 0.0);
	float v36 = (v35) * (0.280000);
	float v37 = (v31) + (v36);
	float v38 = (v37) + (boost);
	float v39 = v38;
	vec3 v40 = ((v39) >= 0.950000 ? vec3(0.930000, 0.980000, 1.000000) : ((v39) >= 0.700000 ? vec3(0.720000, 0.870000, 0.970000) : ((v39) >= 0.520000 ? vec3(0.440000, 0.640000, 0.840000) : ((v39) >= 0.360000 ? vec3(0.100000, 0.600000, 0.860000) : ((v39) >= 0.200000 ? vec3(0.025000, 0.200000, 0.420000) : vec3(0.030000, 0.075000, 0.180000))))));
	vec3 v41 = mix(v40, vec3(0.930000, 0.980000, 1.000000), clamp(v9, 0.0, 1.0));
	float v42 = ((v38) > (0.950000) ? 1.0 : 0.0);
	float v43 = max(v42, v9);
	float v44 = (v43) * (1.100000);
	float v45 = (1.000000) + (v44);
	vec4 v46 = vec4((v41) * (v45), 1.0);
	vec4 v47 = mix(vec4(0.0), v46, clamp(v6, 0.0, 1.0));
	vec4 S = v47;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
