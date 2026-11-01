// Auto-generated from Blender material "MAM_OilPool" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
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
instance uniform float erode : instance_index(2) = 0.0;
instance uniform float fade : instance_index(3) = 0.0;
instance uniform float heat : instance_index(4) = 0.0;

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
	float v1 = fbm3(((v_obj) * (2.400000)), 1.500000, 0.500000, 0.000000);
	float v2 = clamp((0.001000 + ((v1) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? 1.0 : 0.0);
	float v5 = fbm3(((b_pos) * (2.200000)), 2.000000, 0.500000, 0.000000);
	float v6 = ((heat) > (v5) ? 1.0 : 0.0);
	float v7 = fx_frame / 90.0;
	float v8 = (v7) * (3.000000);
	float v9 = fbm4(vec4((b_pos) * (2.200000), (v8) * (2.200000)), 1.500000, 0.500000, 0.000000);
	float v10 = ((v9) > (0.780000) ? 1.0 : 0.0);
	float v11 = fbm4(vec4((b_pos) * (0.550000), (v7) * (0.550000)), 2.000000, 0.500000, 0.000000);
	float v12 = (v11) * (6.000000);
	float v13 = fract(v12);
	float v14 = (v13) * (3.000000);
	float v15 = fract(v14);
	float v16 = ((v15) < (0.120000) ? 1.0 : 0.0);
	float v17 = fbm3(((b_pos) * (0.400000)), 1.500000, 0.500000, 0.000000);
	float v18 = ((v17) > (0.560000) ? 1.0 : 0.0);
	float v19 = (v16) * (v18);
	float v20 = (v19) * (0.600000);
	vec4 v21 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v22 = dot((v21).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v23 = (v22) * (0.600000);
	float v24 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v25 = (1.000000) - (v24);
	float v26 = (v25) * (0.600000);
	float v27 = (v23) + (v26);
	float v28 = (v27) + (-0.120000);
	float v29 = (v28) + (0.050000);
	float v30 = v29;
	vec3 v31 = ((v30) >= 0.750000 ? vec3(0.090000, 0.055000, 0.120000) : ((v30) >= 0.400000 ? vec3(0.025000, 0.016000, 0.040000) : vec3(0.006000, 0.004000, 0.010000)));
	float v32 = v13;
	vec3 v33 = ((v32) >= 0.710000 ? vec3(0.025000, 0.016000, 0.040000) : ((v32) >= 0.670000 ? vec3(0.900000, 0.620000, 0.150000) : ((v32) >= 0.400000 ? vec3(0.025000, 0.016000, 0.040000) : ((v32) >= 0.340000 ? vec3(0.040000, 0.420000, 0.380000) : ((v32) >= 0.070000 ? vec3(0.025000, 0.016000, 0.040000) : vec3(0.300000, 0.080000, 0.550000))))));
	vec3 v34 = mix(v31, v33, clamp(v20, 0.0, 1.0));
	vec3 v35 = mix(v34, vec3(0.750000, 0.680000, 0.900000), clamp(v10, 0.0, 1.0));
	float v36 = (v7) * (9.000000);
	float v37 = fbm4(vec4((b_pos) * (1.600000), (v36) * (1.600000)), 1.500000, 0.500000, 0.000000);
	float v38 = v37;
	vec3 v39 = ((v38) >= 0.680000 ? vec3(1.000000, 0.520000, 0.060000) : ((v38) >= 0.550000 ? vec3(0.450000, 0.070000, 0.010000) : vec3(0.090000, 0.012000, 0.008000)));
	vec3 v40 = mix(v35, v39, clamp(v6, 0.0, 1.0));
	float v41 = (v19) * (0.400000);
	float v42 = (1.000000) + (v41);
	float v43 = (v6) * (0.900000);
	float v44 = (v42) + (v43);
	vec4 v45 = vec4((v40) * (v44), 1.0);
	vec4 v46 = mix(vec4(0.0), v45, clamp(v4, 0.0, 1.0));
	vec4 S = v46;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALBEDO = min(ALBEDO, vec3(0.9)) + max(ALBEDO - vec3(0.9), vec3(0.0)) * fx_hdr_keep;
	ALPHA = a;
}
