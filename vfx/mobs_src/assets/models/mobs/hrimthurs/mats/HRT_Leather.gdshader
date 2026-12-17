// Auto-generated from Blender material "HRT_Leather" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 3.0000;
const float AMB_E = 0.0123;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
uniform float boost = 0.0;
uniform float erode = 0.0;
uniform float fade = 0.0;
uniform float stone = 0.0;

void vertex() {
	v_obj = blender_dir(VERTEX);
	v_gen = (v_obj - gen_min) / max(gen_size, vec3(1e-5));
	b_pos = blender_dir((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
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
	float v3 = (v2) * (0.500000);
	float v4 = (v_gen.z) * (0.500000);
	float v5 = (v3) + (v4);
	float v6 = max(erode, fade);
	float v7 = ((v5) > (v6) ? 1.0 : 0.0);
	float v8 = ((v_gen.z) < (stone) ? 1.0 : 0.0);
	float v9 = (stone) - (0.045000);
	float v10 = ((v_gen.z) > (v9) ? 1.0 : 0.0);
	float v11 = (v8) * (v10);
	float v12 = ((stone) < (1.020000) ? 1.0 : 0.0);
	float v13 = (v11) * (v12);
	vec4 v14 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v15 = dot((v14).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v16 = (v15) * (0.600000);
	float v17 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v18 = (1.000000) - (v17);
	float v19 = (v18) * (0.500000);
	float v20 = (v16) + (v19);
	float v21 = (v20) + (0.080000);
	float v22 = (v21) + (boost);
	float v23 = ((v_obj).y) * (0.700000);
	float v24 = ((v_obj).x) + (v23);
	float v25 = fbm3(((v_obj) * (5.000000)), 1.500000, 0.500000, 0.000000);
	float v26 = (v25) * (0.025714);
	float v27 = (v24) + (v26);
	float v28 = (v27) * (140.000000);
	float v29 = sin(v28);
	float v30 = ((v29) > (0.400000) ? 1.0 : 0.0);
	float v31 = (v30) * (-0.120000);
	float v32 = (v22) + (v31);
	float v33 = v32;
	vec3 v34 = ((v33) >= 0.820000 ? vec3(0.450000, 0.320000, 0.200000) : ((v33) >= 0.546667 ? vec3(0.300000, 0.200000, 0.120000) : ((v33) >= 0.273333 ? vec3(0.160000, 0.100000, 0.060000) : vec3(0.050000, 0.030000, 0.020000))));
	float v35 = v32;
	vec3 v36 = ((v35) >= 0.820000 ? vec3(0.740000, 0.940000, 1.000000) : ((v35) >= 0.546667 ? vec3(0.420000, 0.720000, 0.900000) : ((v35) >= 0.273333 ? vec3(0.180000, 0.420000, 0.620000) : vec3(0.060000, 0.180000, 0.320000))));
	vec3 v37 = mix(v34, v36, clamp(v8, 0.0, 1.0));
	vec3 v38 = mix(v37, vec3(0.550000, 0.980000, 1.000000), clamp(v13, 0.0, 1.0));
	float v39 = ((v32) > (0.820000) ? 1.0 : 0.0);
	float v40 = (v39) * (0.000000);
	float v41 = (1.000000) - (v8);
	float v42 = (v40) * (v41);
	float v43 = (1.000000) + (v42);
	float v44 = (v39) * (0.120000);
	float v45 = (v44) * (v8);
	float v46 = (v43) + (v45);
	float v47 = (v13) * (0.450000);
	float v48 = (v46) + (v47);
	vec4 v49 = vec4((v38) * (v48), 1.0);
	vec4 v50 = mix(vec4(0.0), v49, clamp(v7, 0.0, 1.0));
	vec4 S = v50;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	vec3 rad = S.rgb / max(S.a, 1e-4);
	float peak = max(max(rad.r, rad.g), max(rad.b, 1.0));
	ALBEDO = rad / peak;          // world-lit part
	EMISSION = rad - ALBEDO;      // anything brighter than 1 stays self-lit
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}


// Lit by the game world (sun/moon, ambient, shadows) but flat: the toon bands
// are already in ALBEDO. LIGHT_COLOR carries a PI factor in Godot 4.
void light() {
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR / PI;
}
