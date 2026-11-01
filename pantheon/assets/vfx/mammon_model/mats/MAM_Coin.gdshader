// Auto-generated from Blender material "MAM_Coin" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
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
	float v5 = abs((v_obj).x);
	float v6 = abs((v_obj).y);
	float v7 = (v5) + (v6);
	float v8 = ((v7) < (0.300000) ? 1.0 : 0.0);
	float v9 = abs((b_nrm).z);
	float v10 = ((v9) < (0.500000) ? 1.0 : 0.0);
	float v11 = (1.000000) - (v10);
	float v12 = (v8) * (v11);
	float v13 = ((v_obj).x) * ((v_obj).x);
	float v14 = ((v_obj).y) * ((v_obj).y);
	float v15 = (v13) + (v14);
	float v16 = sqrt(max(v15, 0.0));
	float v17 = ((v16) > (0.830000) ? 1.0 : 0.0);
	float v18 = ((v16) > (0.520000) ? 1.0 : 0.0);
	float v19 = ((v16) < (0.600000) ? 1.0 : 0.0);
	float v20 = (v18) * (v19);
	float v21 = max(v17, v20);
	float v22 = max(v21, v10);
	vec4 v23 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v24 = dot((v23).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v25 = (v24) * (0.700000);
	float v26 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v27 = (1.000000) - (v26);
	float v28 = (v27) * (0.600000);
	float v29 = (v25) + (v28);
	float v30 = (v29) + (-0.120000);
	float v31 = (v30) + (0.120000);
	float v32 = v31;
	vec3 v33 = ((v32) >= 0.700000 ? vec3(1.000000, 0.950000, 0.650000) : ((v32) >= 0.360000 ? vec3(1.000000, 0.700000, 0.120000) : vec3(0.450000, 0.220000, 0.020000)));
	vec3 v34 = mix(v33, vec3(0.450000, 0.220000, 0.020000), clamp(v22, 0.0, 1.0));
	vec3 v35 = mix(v34, vec3(1.000000, 0.940000, 0.680000), clamp(v12, 0.0, 1.0));
	vec4 v36 = vec4((v35) * (1.350000), 1.0);
	vec4 v37 = mix(vec4(0.0), v36, clamp(v4, 0.0, 1.0));
	vec4 S = v37;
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
