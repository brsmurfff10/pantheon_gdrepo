// Auto-generated from Blender material "MAM_IceSheet" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0273;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by mammon_champion_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.35;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float crack : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float fill : instance_index(5) = 0.0;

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
	float v1 = ((v_obj).x) * ((v_obj).x);
	float v2 = ((v_obj).y) * ((v_obj).y);
	float v3 = (v1) + (v2);
	float v4 = sqrt(max(v3, 0.0));
	float v5 = fbm3(((v_obj) * (6.000000)), 2.000000, 0.500000, 0.000000);
	float v6 = (v5) * (0.120000);
	float v7 = (fill) - (v6);
	float v8 = ((v4) < (v7) ? 1.0 : 0.0);
	float v9 = ((v4) < (1.000000) ? 1.0 : 0.0);
	float v10 = (v8) * (v9);
	float v11 = (v10) * (0.880000);
	float v12 = (1.000000) - (fade);
	float v13 = (v11) * (v12);
	float v14 = fbm3(((b_pos) * (1.600000)), 1.500000, 0.500000, 0.000000);
	float v15 = ((v14) > (erode) ? 1.0 : 0.0);
	float v16 = (v13) * (v15);
	float v17 = ((fill) < (0.995000) ? 1.0 : 0.0);
	float v18 = (v17) * (v10);
	float v19 = fbm3(((v_obj) * (6.000000)), 2.000000, 0.500000, 0.000000);
	float v20 = (v19) * (0.120000);
	float v21 = (fill) - (v20);
	float v22 = (v21) - (0.100000);
	float v23 = ((v4) > (v22) ? 1.0 : 0.0);
	float v24 = (v18) * (v23);
	vec4 v25 = voronoi3((b_pos) * (2.600000), 1.000000);
	vec3 v26 = voronoi3c((b_pos) * (2.600000), 1.000000);
	float v27 = voronoi_edge((b_pos) * (2.600000), 1.000000);
	float v28 = ((v27) < (0.040000) ? 1.0 : 0.0);
	float v29 = fbm3(((v_obj) * (1.200000)), 1.500000, 0.500000, 0.000000);
	float v30 = (crack) * (1.200000);
	float v31 = ((v29) < (v30) ? 1.0 : 0.0);
	float v32 = (v28) * (v31);
	float v33 = fx_frame / 30.0;
	float v34 = fbm4(vec4((b_pos) * (3.000000), (v33) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v35 = ((v34) > (0.800000) ? 1.0 : 0.0);
	vec4 v36 = voronoi3((b_pos) * (1.100000), 1.000000);
	vec3 v37 = voronoi3c((b_pos) * (1.100000), 1.000000);
	float v38 = voronoi_edge((b_pos) * (1.100000), 1.000000);
	float v39 = ((v38) < (0.025000) ? 1.0 : 0.0);
	vec4 v40 = voronoi3((b_pos) * (1.100000), 1.000000);
	vec3 v41 = voronoi3c((b_pos) * (1.100000), 1.000000);
	float v42 = dot(v41, vec3(0.2126, 0.7152, 0.0722));
	float v43 = (v4) - (0.500000);
	float v44 = (v43) * (-0.250000);
	float v45 = (v42) + (v44);
	float v46 = v45;
	vec3 v47 = ((v46) >= 0.660000 ? vec3(0.880000, 0.980000, 1.000000) : ((v46) >= 0.400000 ? vec3(0.350000, 0.720000, 1.000000) : vec3(0.080000, 0.280000, 0.550000)));
	vec3 v48 = mix(v47, vec3(0.950000, 1.000000, 1.000000), clamp(v39, 0.0, 1.0));
	vec3 v49 = mix(v48, vec3(1.000000, 1.000000, 1.000000), clamp(v35, 0.0, 1.0));
	vec3 v50 = mix(v49, vec3(0.030000, 0.080000, 0.200000), clamp(v32, 0.0, 1.0));
	vec3 v51 = mix(v50, vec3(1.000000, 1.000000, 1.000000), clamp(v24, 0.0, 1.0));
	float v52 = max(v39, v35);
	float v53 = (v52) * (0.700000);
	float v54 = (v24) * (1.400000);
	float v55 = (v53) + (v54);
	float v56 = (1.150000) + (v55);
	vec4 v57 = vec4((v51) * (v56), 1.0);
	vec4 v58 = mix(vec4(0.0), v57, clamp(v16, 0.0, 1.0));
	vec4 S = v58;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALBEDO = min(ALBEDO, vec3(0.9)) + max(ALBEDO - vec3(0.9), vec3(0.0)) * fx_hdr_keep;
	ALPHA = a;
}
