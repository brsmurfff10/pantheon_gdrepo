// Auto-generated from Blender material "KHP_CoatAllySand" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0126;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by khepri_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.16;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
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
	float v1 = lw_facing(0.400000, b_nrm_view, VIEW);
	float v2 = ((v1) > (0.820000) ? 1.0 : 0.0);
	float v3 = (v2) * (0.900000);
	float v4 = max(v3, 0.080000);
	float v5 = (1.000000) - (fade);
	float v6 = (v4) * (v5);
	vec3 v7 = mix(vec3(0.720000, 0.420000, 0.160000), vec3(0.930000, 0.700000, 0.360000), clamp(v2, 0.0, 1.0));
	float v8 = (0.900000) + (boost);
	float v9 = (v2) * (v8);
	float v10 = (1.000000) + (v9);
	vec4 v11 = vec4((v7) * (v10), 1.0);
	vec4 v12 = mix(vec4(0.0), v11, clamp(v6, 0.0, 1.0));
	vec4 S = v12;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
