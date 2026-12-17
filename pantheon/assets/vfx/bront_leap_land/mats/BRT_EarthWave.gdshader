// Auto-generated from Blender material "BRT_EarthWave" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0142;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by bront_toon/scripts/export_pantheon.py:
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
	float v5 = ((0.450000) == 0.0 ? 0.0 : ((v_obj).z) / (0.450000));
	float v6 = (v5) * (0.800000);
	vec4 v7 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v8 = dot((v7).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v9 = (v8) * (0.800000);
	float v10 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v11 = (1.000000) - (v10);
	float v12 = (v11) * (0.200000);
	float v13 = (v9) + (v12);
	float v14 = (v13) + (0.000000);
	float v15 = (v14) * (0.300000);
	float v16 = (v6) + (v15);
	float v17 = (v16) + (boost);
	float v18 = v17;
	vec3 v19 = ((v18) >= 0.950000 ? vec3(1.000000, 0.950000, 0.860000) : ((v18) >= 0.860000 ? vec3(0.740000, 0.620000, 0.450000) : ((v18) >= 0.700000 ? vec3(0.500000, 0.390000, 0.250000) : ((v18) >= 0.500000 ? vec3(0.300000, 0.215000, 0.130000) : ((v18) >= 0.260000 ? vec3(0.200000, 0.175000, 0.150000) : vec3(0.075000, 0.062000, 0.052000))))));
	float v20 = ((v17) > (0.950000) ? 1.0 : 0.0);
	float v21 = (v20) * (0.600000);
	float v22 = (1.000000) + (v21);
	vec4 v23 = vec4((v19) * (v22), 1.0);
	vec4 v24 = mix(vec4(0.0), v23, clamp(v4, 0.0, 1.0));
	vec4 S = v24;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
