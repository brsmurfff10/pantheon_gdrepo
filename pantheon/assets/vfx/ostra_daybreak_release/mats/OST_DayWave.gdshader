// Auto-generated from Blender material "OST_DayWave" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0271;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by ostra_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.15;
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
	vec3 v1 = vec3(UV.x, 1.0 - UV.y, 0.0);
	float v2 = fbm3(((v_obj) * (4.000000)), 2.000000, 0.500000, 0.000000);
	float v3 = (v2) * (0.150000);
	float v4 = (0.120000) + (v3);
	float v5 = (((v1).y) > (v4) ? 1.0 : 0.0);
	float v6 = fbm3(((v_obj) * (2.500000)), 1.500000, 0.500000, 0.000000);
	float v7 = clamp((0.001000 + ((v6) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v8 = max(erode, fade);
	float v9 = ((v7) > (v8) ? 1.0 : 0.0);
	float v10 = (v5) * (v9);
	float v11 = ((v1).y) * (1.100000);
	float v12 = (v2) - (0.500000);
	float v13 = (v12) * (0.200000);
	float v14 = (v11) + (v13);
	float v15 = ((v1).x) - (0.500000);
	float v16 = abs(v15);
	float v17 = (v16) * (0.400000);
	float v18 = (v14) - (v17);
	float v19 = (v18) + (boost);
	float v20 = v19;
	vec3 v21 = ((v20) >= 0.860000 ? vec3(1.000000, 0.950000, 0.840000) : ((v20) >= 0.700000 ? vec3(1.000000, 0.720000, 0.300000) : ((v20) >= 0.500000 ? vec3(1.000000, 0.360000, 0.150000) : ((v20) >= 0.250000 ? vec3(0.780000, 0.050000, 0.190000) : vec3(0.200000, 0.006000, 0.100000)))));
	float v22 = ((v19) > (0.860000) ? 1.0 : 0.0);
	float v23 = (v22) * (1.400000);
	float v24 = (1.000000) + (v23);
	vec4 v25 = vec4((v21) * (v24), 1.0);
	vec4 v26 = mix(vec4(0.0), v25, clamp(v10, 0.0, 1.0));
	vec4 S = v26;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
