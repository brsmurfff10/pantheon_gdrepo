// Auto-generated from Blender material "MAM_FlaskGlassFreeze" by vfx/shared/godot_export.py -- do not edit.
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
instance uniform float erode : instance_index(2) = 0.0;
instance uniform float fade : instance_index(3) = 0.0;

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
	float v1 = lw_facing(0.300000, b_nrm_view, VIEW);
	float v2 = ((v1) < 0.0 ? 0.0 : pow(v1, 1.500000));
	float v3 = (v2) * (0.450000);
	float v4 = (0.050000) + (v3);
	float v5 = ((v_obj).z) * (0.300000);
	float v6 = ((v_obj).x) + (v5);
	float v7 = (v6) - (0.120000);
	float v8 = abs(v7);
	float v9 = ((v8) < (0.030000) ? 1.0 : 0.0);
	float v10 = (v9) * (0.900000);
	float v11 = max(v4, v10);
	float v12 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v13 = clamp((0.001000 + ((v12) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v14 = max(erode, fade);
	float v15 = ((v13) > (v14) ? 1.0 : 0.0);
	float v16 = (v11) * (v15);
	float v17 = (v9) * (1.000000);
	float v18 = (1.200000) + (v17);
	vec4 v19 = vec4((vec3(0.700000, 0.900000, 1.000000)) * (v18), 1.0);
	vec4 v20 = mix(vec4(0.0), v19, clamp(v16, 0.0, 1.0));
	vec4 S = v20;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALBEDO = min(ALBEDO, vec3(0.9)) + max(ALBEDO - vec3(0.9), vec3(0.0)) * fx_hdr_keep;
	ALPHA = a;
}
