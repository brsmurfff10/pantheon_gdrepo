// Auto-generated from Blender material "LYR_StaffCyan" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0110;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by lyra_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.12;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float hide : instance_index(5) = 0.0;
instance uniform float tail : instance_index(6) = 0.0;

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
	float v2 = ((v1).y) * (5.000000);
	float v3 = (v2) + (0.000000);
	float v4 = fract(v3);
	float v5 = (v4) - (0.500000);
	float v6 = abs(v5);
	float v7 = ((v6) > (0.360000) ? 1.0 : 0.0);
	float v8 = (((v1).y) < (0.090000) ? 1.0 : 0.0);
	float v9 = (((v1).y) > (0.910000) ? 1.0 : 0.0);
	float v10 = max(v8, v9);
	float v11 = max(v7, v10);
	float v12 = max(v11, 0.429000);
	float v13 = (1.001000) - (hide);
	float v14 = (((v1).x) < (v13) ? 1.0 : 0.0);
	float v15 = (((v1).x) > (tail) ? 1.0 : 0.0);
	float v16 = (v14) * (v15);
	float v17 = (v12) * (v16);
	float v18 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v19 = clamp((0.001000 + ((v18) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v20 = max(erode, fade);
	float v21 = ((v19) > (v20) ? 1.0 : 0.0);
	float v22 = (1.000000) - (fade);
	float v23 = (v21) * (v22);
	float v24 = (v17) * (v23);
	float v25 = ((boost) > (0.500000) ? 1.0 : 0.0);
	vec3 v26 = mix(vec3(0.000000, 0.250000, 0.400000), vec3(0.780000, 1.000000, 1.000000), clamp(v7, 0.0, 1.0));
	vec3 v27 = mix(v26, vec3(0.000000, 0.600000, 0.900000), clamp(v10, 0.0, 1.0));
	vec3 v28 = mix(v27, vec3(1.000000, 0.900000, 0.970000), clamp(v25, 0.0, 1.0));
	float v29 = (v7) * (1.300000);
	float v30 = (1.000000) + (v29);
	vec4 v31 = vec4((v28) * (v30), 1.0);
	vec4 v32 = mix(vec4(0.0), v31, clamp(v24, 0.0, 1.0));
	vec4 S = v32;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
