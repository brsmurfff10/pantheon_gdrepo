// Auto-generated from Blender material "MCH_SlashEcho" by vfx/shared/godot_export.py -- do not edit.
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
instance uniform float fade : instance_index(3) = 0.0;
instance uniform float head : instance_index(4) = 0.0;
instance uniform float tail : instance_index(5) = 0.0;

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
	float v2 = (head) - ((v1).x);
	float v3 = ((v2) > (0.000000) ? 1.0 : 0.0);
	float v4 = max(tail, 0.010000);
	float v5 = ((v4) == 0.0 ? 0.0 : (v2) / (v4));
	float v6 = ((v5) < (1.000000) ? 1.0 : 0.0);
	float v7 = (v3) * (v6);
	float v8 = (v5) * (0.920000);
	float v9 = fbm3(((v_obj) * (2.600000)), 2.000000, 0.500000, 0.000000);
	float v10 = (v9) - (0.500000);
	float v11 = (v10) * (0.300000);
	float v12 = (v8) + (v11);
	float v13 = (((v1).y) > (v12) ? 1.0 : 0.0);
	float v14 = (v7) * (v13);
	float v15 = (1.000000) - (fade);
	float v16 = (v14) * (v15);
	float v17 = (((v1).y) > (0.880000) ? 1.0 : 0.0);
	float v18 = ((v5) < (0.550000) ? 1.0 : 0.0);
	float v19 = (v17) * (v18);
	float v20 = (v5) * (0.800000);
	float v21 = (1.000000) - ((v1).y);
	float v22 = (v21) * (0.380000);
	float v23 = (v20) + (v22);
	float v24 = (v9) - (0.500000);
	float v25 = (v24) * (0.220000);
	float v26 = (v23) + (v25);
	float v27 = v26;
	vec3 v28 = ((v27) >= 0.780000 ? vec3(0.400000, 0.180000, 0.020000) : ((v27) >= 0.440000 ? vec3(0.850000, 0.500000, 0.060000) : ((v27) >= 0.200000 ? vec3(1.000000, 0.840000, 0.320000) : vec3(1.000000, 1.000000, 0.950000))));
	vec3 v29 = mix(v28, vec3(1.000000, 1.000000, 0.950000), clamp(v19, 0.0, 1.0));
	float v30 = ((v26) < (0.200000) ? 1.0 : 0.0);
	float v31 = max(v30, v19);
	float v32 = (v31) * (1.600000);
	float v33 = (1.400000) + (v32);
	vec4 v34 = vec4((v29) * (v33), 1.0);
	vec4 v35 = mix(vec4(0.0), v34, clamp(v16, 0.0, 1.0));
	vec4 S = v35;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALBEDO = min(ALBEDO, vec3(0.9)) + max(ALBEDO - vec3(0.9), vec3(0.0)) * fx_hdr_keep;
	ALPHA = a;
}
