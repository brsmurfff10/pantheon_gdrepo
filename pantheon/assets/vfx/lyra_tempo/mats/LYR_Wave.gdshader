// Auto-generated from Blender material "LYR_Wave" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0110;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by lyra_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.14;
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
	float v7 = ((0.200000) == 0.0 ? 0.0 : ((v_obj).z) / (0.200000));
	float v8 = (v7) * (0.820000);
	vec4 v9 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v10 = dot((v9).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v11 = (v10) * (0.350000);
	float v12 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v13 = (1.000000) - (v12);
	float v14 = (v13) * (0.200000);
	float v15 = (v11) + (v14);
	float v16 = (v15) + (0.000000);
	float v17 = (v16) * (0.300000);
	float v18 = (v8) + (v17);
	float v19 = (v18) + (boost);
	float v20 = v19;
	vec3 v21 = ((v20) >= 0.860000 ? vec3(1.000000, 0.900000, 0.970000) : ((v20) >= 0.720000 ? vec3(1.000000, 0.400000, 0.820000) : ((v20) >= 0.520000 ? vec3(0.900000, 0.025000, 0.480000) : ((v20) >= 0.340000 ? vec3(0.340000, 0.005000, 0.240000) : ((v20) >= 0.200000 ? vec3(0.130000, 0.035000, 0.300000) : ((v20) >= 0.100000 ? vec3(0.000000, 0.150000, 0.300000) : vec3(0.020000, 0.004000, 0.050000)))))));
	float v22 = ((v19) > (0.860000) ? 1.0 : 0.0);
	float v23 = (v22) * (1.400000);
	float v24 = (1.000000) + (v23);
	vec4 v25 = vec4((v21) * (v24), 1.0);
	vec4 v26 = mix(vec4(0.0), v25, clamp(v6, 0.0, 1.0));
	vec4 S = v26;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
