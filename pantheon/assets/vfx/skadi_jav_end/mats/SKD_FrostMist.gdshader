// Auto-generated from Blender material "SKD_FrostMist" by vfx/shared/godot_export.py -- do not edit.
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
uniform float fx_hdr_keep = 0.16;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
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
	float v1 = fx_frame / 40.0;
	float v2 = fbm4(vec4((v_obj) * (1.800000), (v1) * (1.800000)), 2.000000, 0.500000, 0.000000);
	float v3 = ((v2) > (0.380000) ? 1.0 : 0.0);
	float v4 = (v3) * (0.420000);
	float v5 = lw_facing(0.450000, b_nrm_view, VIEW);
	float v6 = (1.000000) - (v5);
	float v7 = (0.300000) + (v6);
	float v8 = (v4) * (v7);
	float v9 = (1.000000) - (fade);
	float v10 = (v8) * (v9);
	float v11 = (v6) * (0.600000);
	float v12 = (v2) - (0.500000);
	float v13 = (v12) * (0.800000);
	float v14 = (v11) + (v13);
	float v15 = v14;
	vec3 v16 = ((v15) >= 0.700000 ? vec3(0.720000, 0.870000, 0.970000) : ((v15) >= 0.420000 ? vec3(0.440000, 0.640000, 0.840000) : vec3(0.300000, 0.460000, 0.640000)));
	vec4 v17 = vec4((v16) * (1.200000), 1.0);
	vec4 v18 = mix(vec4(0.0), v17, clamp(v10, 0.0, 1.0));
	vec4 S = v18;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
