// Auto-generated from Blender material "LYR_WaveLED" by vfx/shared/godot_export.py -- do not edit.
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
	float v5 = (1.000000) - (fade);
	float v6 = (v4) * (v5);
	float v7 = ((v_obj).z) * (6.000000);
	float v8 = fract(v7);
	float v9 = ((v8) > (0.800000) ? 1.0 : 0.0);
	float v10 = ((v_obj).z) * (6.000000);
	float v11 = floor(v10);
	float v12 = ((6.000000) == 0.0 ? 0.0 : (v11) / (6.000000));
	float v13 = (v12) * (0.900000);
	vec4 v14 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v15 = dot((v14).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v16 = (v15) * (0.350000);
	float v17 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v18 = (1.000000) - (v17);
	float v19 = (v18) * (0.200000);
	float v20 = (v16) + (v19);
	float v21 = (v20) + (0.000000);
	float v22 = (v21) * (0.200000);
	float v23 = (v13) + (v22);
	float v24 = (v23) + (boost);
	float v25 = v24;
	vec3 v26 = ((v25) >= 0.860000 ? vec3(1.000000, 0.900000, 0.970000) : ((v25) >= 0.740000 ? vec3(1.000000, 0.620000, 0.900000) : ((v25) >= 0.560000 ? vec3(1.000000, 0.400000, 0.820000) : ((v25) >= 0.360000 ? vec3(0.900000, 0.025000, 0.480000) : ((v25) >= 0.180000 ? vec3(0.340000, 0.005000, 0.240000) : vec3(0.130000, 0.035000, 0.300000))))));
	vec3 v27 = mix(v26, vec3(0.012000, 0.004000, 0.030000), clamp(v9, 0.0, 1.0));
	float v28 = ((v24) > (0.860000) ? 1.0 : 0.0);
	float v29 = (1.000000) - (v9);
	float v30 = (v28) * (v29);
	float v31 = (v30) * (1.400000);
	float v32 = (1.000000) + (v31);
	vec4 v33 = vec4((v27) * (v32), 1.0);
	vec4 v34 = mix(vec4(0.0), v33, clamp(v6, 0.0, 1.0));
	vec4 S = v34;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
