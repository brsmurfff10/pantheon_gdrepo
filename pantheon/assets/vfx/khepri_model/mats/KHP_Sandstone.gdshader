// Auto-generated from Blender material "KHP_Sandstone" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0126;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by khepri_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.04;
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
	vec4 v5 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v6 = dot((v5).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v7 = (v6) * (0.800000);
	float v8 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v9 = (1.000000) - (v8);
	float v10 = (v9) * (0.300000);
	float v11 = (v7) + (v10);
	float v12 = (v11) + (0.000000);
	float v13 = ((v_obj).z) * (4.500000);
	float v14 = fbm3(((v_obj) * (3.000000)), 1.000000, 0.500000, 0.000000);
	float v15 = (v14) * (0.900000);
	float v16 = (v13) + (v15);
	float v17 = fract(v16);
	float v18 = ((v17) < (0.450000) ? 1.0 : 0.0);
	float v19 = (v18) * (0.080000);
	float v20 = (v12) - (v19);
	float v21 = (v20) + (boost);
	float v22 = v21;
	vec3 v23 = ((v22) >= 0.940000 ? vec3(1.000000, 0.930000, 0.760000) : ((v22) >= 0.760000 ? vec3(0.930000, 0.700000, 0.360000) : ((v22) >= 0.500000 ? vec3(0.720000, 0.420000, 0.160000) : ((v22) >= 0.260000 ? vec3(0.420000, 0.200000, 0.060000) : vec3(0.085000, 0.028000, 0.008000)))));
	float v24 = ((v21) > (0.940000) ? 1.0 : 0.0);
	float v25 = (v24) * (0.000000);
	float v26 = (1.000000) + (v25);
	vec4 v27 = vec4((v23) * (v26), 1.0);
	vec4 v28 = mix(vec4(0.0), v27, clamp(v4, 0.0, 1.0));
	vec4 S = v28;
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
