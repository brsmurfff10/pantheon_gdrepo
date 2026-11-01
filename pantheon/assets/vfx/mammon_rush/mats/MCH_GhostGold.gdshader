// Auto-generated from Blender material "MCH_GhostGold" by vfx/shared/godot_export.py -- do not edit.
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
	float v1 = lw_facing(0.400000, b_nrm_view, VIEW);
	float v2 = ((v1) > (0.620000) ? 1.0 : 0.0);
	float v3 = (v2) * (0.850000);
	float v4 = max(v3, 0.100000);
	float v5 = (1.000000) - (fade);
	float v6 = (v4) * (v5);
	vec3 v7 = mix(vec3(1.000000, 0.700000, 0.120000), vec3(1.000000, 0.940000, 0.680000), clamp(v2, 0.0, 1.0));
	float v8 = (v2) * (1.200000);
	float v9 = (1.000000) + (v8);
	vec4 v10 = vec4((v7) * (v9), 1.0);
	vec4 v11 = mix(vec4(0.0), v10, clamp(v6, 0.0, 1.0));
	vec4 S = v11;
	float a = clamp(S.a * fx_opacity, 0.0, 1.0);
	if (a < 0.004) { discard; }
	ALBEDO = S.rgb / max(S.a, 1e-4);
	ALBEDO = min(ALBEDO, vec3(0.9)) + max(ALBEDO - vec3(0.9), vec3(0.0)) * fx_hdr_keep;
	ALPHA = a;
}
