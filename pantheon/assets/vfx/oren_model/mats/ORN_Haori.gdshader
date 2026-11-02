// Auto-generated from Blender material "ORN_Haori" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0271;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by oren_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.3;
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
	float v1 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v2 = clamp((0.001000 + ((v1) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? 1.0 : 0.0);
	float v5 = ((v_obj).x) * (16.000000);
	float v6 = ((v_obj).y) * (16.000000);
	float v7 = ((v_obj).z) * (1.200000);
	vec3 v8 = vec3(v5, v6, v7);
	float v9 = fbm3(((v8) * (1.000000)), 1.000000, 0.500000, 0.000000);
	float v10 = (v9) - (0.500000);
	float v11 = (v10) * (0.500000);
	float v12 = (0.680000) + (v11);
	float v13 = (((v_obj).z) < (v12) ? 1.0 : 0.0);
	vec4 v14 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v15 = dot((v14).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v16 = (v15) * (0.600000);
	float v17 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v18 = (1.000000) - (v17);
	float v19 = (v18) * (0.500000);
	float v20 = (v16) + (v19);
	float v21 = (v20) + (-0.120000);
	float v22 = (v21) + (0.100000);
	float v23 = v22;
	vec3 v24 = ((v23) >= 0.620000 ? vec3(0.070000, 0.084000, 0.120000) : ((v23) >= 0.330000 ? vec3(0.026000, 0.031000, 0.047000) : vec3(0.006000, 0.007000, 0.011000)));
	float v25 = v22;
	vec3 v26 = ((v25) >= 0.620000 ? vec3(0.950000, 0.900000, 0.800000) : ((v25) >= 0.330000 ? vec3(0.700000, 0.660000, 0.580000) : vec3(0.420000, 0.390000, 0.330000)));
	vec3 v27 = mix(v24, v26, clamp(v13, 0.0, 1.0));
	vec4 v28 = vec4((v27) * (1.000000), 1.0);
	vec4 v29 = mix(vec4(0.0), v28, clamp(v4, 0.0, 1.0));
	vec4 S = v29;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	vec3 rad = S.rgb / max(S.a, 1e-4);
	float peak = max(max(rad.r, rad.g), max(rad.b, 1.0));
	ALBEDO = rad / peak;          // world-lit part
	EMISSION = rad - ALBEDO;      // anything brighter than 1 stays self-lit
	ALPHA = a;
}


// Lit by the game world (sun/moon, ambient, shadows) but flat: the toon bands
// are already in ALBEDO. LIGHT_COLOR carries a PI factor in Godot 4.
void light() {
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR / PI;
}
