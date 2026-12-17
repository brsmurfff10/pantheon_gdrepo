// Auto-generated from Blender material "GOL_Clay" by vfx/shared/godot_export.py -- do not edit.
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
uniform float dry = 0.0;
uniform float erode = 0.0;
uniform float fade = 0.0;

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
	float v3 = max(erode, fade);
	float v4 = ((v2) > (v3) ? 1.0 : 0.0);
	float v5 = ((v_gen.z) < (dry) ? 1.0 : 0.0);
	float v6 = (dry) - (0.050000);
	float v7 = ((v_gen.z) > (v6) ? 1.0 : 0.0);
	float v8 = (v5) * (v7);
	float v9 = ((dry) < (1.020000) ? 1.0 : 0.0);
	float v10 = (v8) * (v9);
	float v11 = fbm3(((v_obj) * (3.200000)), 2.000000, 0.500000, 0.000000);
	float v12 = ((v11) > (0.560000) ? 1.0 : 0.0);
	vec4 v13 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v14 = dot((v13).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v15 = (v14) * (0.600000);
	float v16 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v17 = (1.000000) - (v16);
	float v18 = (v17) * (0.500000);
	float v19 = (v15) + (v18);
	float v20 = (v19) + (0.080000);
	float v21 = (v20) + (boost);
	float v22 = v21;
	vec3 v23 = ((v22) >= 0.820000 ? vec3(0.540000, 0.290000, 0.130000) : ((v22) >= 0.546667 ? vec3(0.330000, 0.140000, 0.055000) : ((v22) >= 0.273333 ? vec3(0.150000, 0.055000, 0.022000) : vec3(0.045000, 0.016000, 0.007000))));
	float v24 = v21;
	vec3 v25 = ((v24) >= 0.820000 ? vec3(0.320000, 0.160000, 0.075000) : ((v24) >= 0.546667 ? vec3(0.190000, 0.085000, 0.038000) : ((v24) >= 0.273333 ? vec3(0.085000, 0.035000, 0.016000) : vec3(0.025000, 0.010000, 0.005000))));
	vec3 v26 = mix(v23, v25, clamp(v12, 0.0, 1.0));
	float v27 = v21;
	vec3 v28 = ((v27) >= 0.820000 ? vec3(0.660000, 0.560000, 0.410000) : ((v27) >= 0.546667 ? vec3(0.500000, 0.400000, 0.270000) : ((v27) >= 0.273333 ? vec3(0.310000, 0.230000, 0.150000) : vec3(0.130000, 0.090000, 0.055000))));
	vec3 v29 = mix(v26, v28, clamp(v5, 0.0, 1.0));
	vec3 v30 = mix(v29, vec3(0.580000, 0.470000, 0.330000), clamp(v10, 0.0, 1.0));
	float v31 = ((v21) > (0.820000) ? 1.0 : 0.0);
	float v32 = (v31) * (0.000000);
	float v33 = (1.000000) - (v5);
	float v34 = (v32) * (v33);
	float v35 = (1.000000) + (v34);
	float v36 = (v10) * (0.450000);
	float v37 = (v35) + (v36);
	vec4 v38 = vec4((v30) * (v37), 1.0);
	vec4 v39 = mix(vec4(0.0), v38, clamp(v4, 0.0, 1.0));
	vec4 S = v39;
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
