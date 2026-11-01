// Auto-generated from Blender material "OST_DayShell" by vfx/shared/godot_export.py -- do not edit.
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
	float v1 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v2 = ((v1) > (0.500000) ? 1.0 : 0.0);
	float v3 = fbm3(((v_obj) * (2.200000)), 1.500000, 0.500000, 0.000000);
	float v4 = clamp((0.001000 + ((v3) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v5 = max(erode, fade);
	float v6 = ((v4) > (v5) ? 1.0 : 0.0);
	float v7 = (v2) * (v6);
	float v8 = (v1) - (0.500000);
	float v9 = ((0.500000) == 0.0 ? 0.0 : (v8) / (0.500000));
	float v10 = (1.000000) - (v9);
	float v11 = v10;
	vec3 v12 = ((v11) >= 0.900000 ? vec3(1.000000, 0.950000, 0.840000) : ((v11) >= 0.720000 ? vec3(1.000000, 0.720000, 0.300000) : ((v11) >= 0.500000 ? vec3(1.000000, 0.360000, 0.150000) : ((v11) >= 0.250000 ? vec3(0.780000, 0.050000, 0.190000) : vec3(0.200000, 0.006000, 0.100000)))));
	float v13 = ((v10) > (0.900000) ? 1.0 : 0.0);
	float v14 = (v13) * (1.300000);
	float v15 = (1.000000) + (v14);
	vec4 v16 = vec4((v12) * (v15), 1.0);
	vec4 v17 = mix(vec4(0.0), v16, clamp(v7, 0.0, 1.0));
	vec4 S = v17;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
