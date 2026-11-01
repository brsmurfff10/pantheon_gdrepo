// Auto-generated from Blender material "OST_DaySpear" by vfx/shared/godot_export.py -- do not edit.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, skip_vertex_transform;
const vec3 SUN_L = vec3(0.45059, -0.35046, 0.82107);
const float SUN_E = 2.6000;
const float AMB_E = 0.0271;
#include "res://shaders/toon_fx_lib.gdshaderinc"
uniform float fx_frame = 0.0;
uniform float fx_opacity = 1.0;
// patched in by ostra_toon/scripts/export_pantheon.py:
uniform float fx_world_scale = 1.0;
uniform float fx_hdr_keep = 0.15;
instance uniform vec3 gen_min : instance_index(0) = vec3(-1.0);
instance uniform vec3 gen_size : instance_index(1) = vec3(2.0);
instance uniform float boost : instance_index(2) = 0.0;
instance uniform float erode : instance_index(3) = 0.0;
instance uniform float fade : instance_index(4) = 0.0;
instance uniform float reach : instance_index(6) = 0.0;
instance uniform float tail : instance_index(7) = 0.0;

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
	float v2 = (((v1).x) < (reach) ? 1.0 : 0.0);
	float v3 = (((v1).x) > (tail) ? 1.0 : 0.0);
	float v4 = (v2) * (v3);
	float v5 = fbm3(((v_obj) * (3.000000)), 1.500000, 0.500000, 0.000000);
	float v6 = clamp((0.001000 + ((v5) - (0.300000)) / max((0.700000) - (0.300000), 1e-6) * ((1.000000) - (0.001000))), min(0.001000, 1.000000), max(0.001000, 1.000000));
	float v7 = max(erode, fade);
	float v8 = ((v6) > (v7) ? 1.0 : 0.0);
	float v9 = (v4) * (v8);
	vec4 v10 = vec4((vec3(0.800000, 0.800000, 0.800000)) * lambert(b_nrm), 1.0);
	float v11 = dot((v10).rgb, vec3(0.2126, 0.7152, 0.0722));
	float v12 = (v11) * (0.600000);
	float v13 = lw_facing(0.500000, b_nrm_view, VIEW);
	float v14 = (1.000000) - (v13);
	float v15 = (v14) * (0.700000);
	float v16 = (v12) + (v15);
	float v17 = (v16) + (-0.080000);
	float v18 = (reach) - (0.170000);
	float v19 = (((v1).x) > (v18) ? 1.0 : 0.0);
	float v20 = (v19) * (0.420000);
	float v21 = (v17) + (v20);
	float v22 = (1.000000) - ((v1).x);
	float v23 = ((v22) < 0.0 ? 0.0 : pow(v22, 3.000000));
	float v24 = (v23) * (0.300000);
	float v25 = (v21) - (v24);
	float v26 = (v25) + (boost);
	float v27 = v26;
	vec3 v28 = ((v27) >= 0.950000 ? vec3(1.000000, 0.950000, 0.840000) : ((v27) >= 0.780000 ? vec3(1.000000, 0.720000, 0.300000) : ((v27) >= 0.550000 ? vec3(1.000000, 0.360000, 0.150000) : ((v27) >= 0.300000 ? vec3(0.780000, 0.050000, 0.190000) : vec3(0.200000, 0.006000, 0.100000)))));
	float v29 = ((v26) > (0.950000) ? 1.0 : 0.0);
	float v30 = (v29) * (1.500000);
	float v31 = (1.000000) + (v30);
	vec4 v32 = vec4((v28) * (v31), 1.0);
	vec4 v33 = mix(vec4(0.0), v32, clamp(v9, 0.0, 1.0));
	vec4 S = v33;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	float fx_peak = max(max(ALBEDO.r, ALBEDO.g), ALBEDO.b);
	if (fx_peak > 0.85) { ALBEDO *= (0.85 + (fx_peak - 0.85) * fx_hdr_keep) / fx_peak; }
	ALPHA = a;
}
