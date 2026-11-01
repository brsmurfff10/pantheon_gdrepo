// Auto-generated from Blender material "AEV_Diamond" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0273;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by arena_events_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.3;
uniform float fx_sun = 0.65;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float crack : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float hit : instance_index(5) = 0.0;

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
	float v1 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v2 = clamp((0.001000 + ((v1) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? 1.0 : 0.0);
	float v5 = (hit) * (0.300000);
	vec4 v6 = voronoi3((v_obj) * (3.200000), 1.000000);
	vec3 v7 = voronoi3c((v_obj) * (3.200000), 1.000000);
	float v8 = voronoi_edge((v_obj) * (3.200000), 1.000000);
	float v9 = ((v8) < (0.035000) ? 1.0 : 0.0);
	float v10 = fbm3(((v_obj) * (1.400000)), 1.500000, 0.500000, 0.000000);
	float v11 = (crack) * (0.750000);
	float v12 = ((v10) < (v11) ? 1.0 : 0.0);
	float v13 = (v9) * (v12);
	vec4 v14 = voronoi3((v_obj) * (3.200000), 1.000000);
	vec3 v15 = voronoi3c((v_obj) * (3.200000), 1.000000);
	float v16 = voronoi_edge((v_obj) * (3.200000), 1.000000);
	float v17 = ((v16) < (0.070000) ? 1.0 : 0.0);
	vec4 v18 = voronoi3((v_obj) * (3.200000), 1.000000);
	vec3 v19 = voronoi3c((v_obj) * (3.200000), 1.000000);
	float v20 = voronoi_edge((v_obj) * (3.200000), 1.000000);
	float v21 = ((v20) < (0.035000) ? 1.0 : 0.0);
	float v22 = (v17) - (v21);
	float v23 = (v22) * (v12);
	vec4 v24 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm) * fx_sun, 1.0);
	float v25 = dot((v24).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v26 = (v25) * (0.700000);
	float v27 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v28 = (1.000000) - (v27);
	float v29 = (v28) * (0.600000);
	float v30 = (v26) + (v29);
	float v31 = (v30) + (-0.120000);
	float v32 = (v31) + (0.120000);
	float v33 = v32;
	vec3 v34 = ((v33) >= 0.720000 ? vec3(0.960000, 0.920000, 1.000000) : ((v33) >= 0.340000 ? vec3(0.620000, 0.420000, 1.000000) : vec3(0.300000, 0.100000, 0.720000)));
	vec3 v35 = mix(v34, vec3(0.960000, 0.920000, 1.000000), clamp(v23, 0.0, 1.0));
	vec3 v36 = mix(v35, vec3(0.060000, 0.020000, 0.160000), clamp(v13, 0.0, 1.0));
	vec3 v37 = mix(v36, vec3(0.960000, 0.920000, 1.000000), clamp(v5, 0.0, 1.0));
	float v38 = ((v32) > (0.720000) ? 1.0 : 0.0);
	float v39 = max(v38, v23);
	float v40 = (v39) * (1.400000);
	float v41 = (1.000000) + (v40);
	float v42 = (hit) * (0.500000);
	float v43 = (v41) + (v42);
	vec4 v44 = vec4((v37) * (v43), 1.0);
	vec4 v45 = mix(vec4(0.0), v44, clamp(v4, 0.0, 1.0));
	vec4 S = v45;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
