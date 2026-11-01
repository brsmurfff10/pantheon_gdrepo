// Auto-generated from Blender material "MAM_Tongue" by vfx/shared/godot_export.py -- do not edit.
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
	float v5 = fbm3(((v_obj) * (2.600000)), 2.000000, 0.500000, 0.000000);
	float v6 = ((v5) > (0.780000) ? 1.0 : 0.0);
	float v7 = ((v_obj).z) * (0.850000);
	float v8 = (1.000000) - (v7);
	float v9 = fx_frame / 6.0;
	float v10 = fbm4(vec4((v_obj) * (3.000000), (v9) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v11 = (v10) - (0.500000);
	float v12 = (v11) * (0.450000);
	float v13 = (v8) + (v12);
	float v14 = v13;
	vec3 v15 = ((v14) >= 0.720000 ? vec3(1.000000, 0.940000, 0.680000) : ((v14) >= 0.380000 ? vec3(1.000000, 0.520000, 0.060000) : vec3(0.450000, 0.070000, 0.010000)));
	vec3 v16 = mix(v15, vec3(0.010000, 0.007000, 0.014000), clamp(v6, 0.0, 1.0));
	vec4 v17 = vec4((v16) * (2.000000), 1.0);
	vec4 v18 = mix(vec4(0.0), v17, clamp(v4, 0.0, 1.0));
	vec4 S = v18;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALBEDO = min(ALBEDO, vec3(0.9)) + max(ALBEDO - vec3(0.9), vec3(0.0)) * fx_hdr_keep;
	ALPHA = a;
}
