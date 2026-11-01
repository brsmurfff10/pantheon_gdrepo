"""Nyx's R (Nightfall) redesign: five smoke-pool iterations, each a real smoke simulation.

Run headless, one variant per run:
    blender -b --factory-startup -P build_pool.py -- <variant 1-5>
Writes nightfall_v<N>.blend (with its smoke cache), v<N>_<name>.mp4 (game camera, real speed, 4 s)
and v<N>_still.png (frame 70). Layout: Nyx stands at the origin; the pool radius matches the
ability's 13-stud zone. The first half second is the cast (smoke erupting outward); after that the
pool holds and churns, and Nyx fades to near-invisible inside it.
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Vector

VARIANT = int(sys.argv[sys.argv.index("--") + 1])
OUT = os.path.dirname(os.path.abspath(__file__))
RADIUS = 13.0
FRAMES = 120  # 4 s at 30 fps

VARIANTS = {
    1: dict(name="low_fog", label="Low Fog Pool",
            smoke=(0.075, 0.04, 0.13), glow=(0.25, 1.0, 0.7), glow_strength=0.5, density=9.0,
            buoyancy=-0.7, vorticity=0.25, dissolve=140, burst=6.0, sustain=1.6,
            vortex=0.0, turbulence=0.8, flow="disc", motes=60, mote_rise=0.02, rim=False, runes=False),
    2: dict(name="vortex", label="Shadow Vortex",
            smoke=(0.06, 0.03, 0.11), glow=(0.3, 1.0, 0.75), glow_strength=0.8, density=9.0,
            buoyancy=-0.35, vorticity=0.35, dissolve=110, burst=5.0, sustain=1.8,
            vortex=7.0, turbulence=1.5, flow="disc", motes=140, mote_rise=0.0, rim=True, runes=False),
    3: dict(name="ink_bloom", label="Ink Bloom",
            smoke=(0.025, 0.015, 0.045), glow=(0.55, 0.3, 1.0), glow_strength=0.9, density=12.0,
            buoyancy=-0.5, vorticity=0.7, dissolve=90, burst=14.0, sustain=1.0,
            vortex=0.0, turbulence=2.5, flow="sphere", motes=40, mote_rise=0.03, rim=False, runes=False),
    4: dict(name="rising_wisps", label="Rising Wisps",
            smoke=(0.09, 0.05, 0.16), glow=(0.25, 1.0, 0.7), glow_strength=0.6, density=7.0,
            buoyancy=0.25, vorticity=0.3, dissolve=70, burst=4.0, sustain=2.2,
            vortex=0.0, turbulence=4.0, flow="ring", motes=90, mote_rise=0.06, rim=False, runes=True),
    5: dict(name="ember_haze", label="Ember Haze",
            smoke=(0.2, 0.12, 0.34), glow=(0.3, 1.0, 0.75), glow_strength=0.35, density=3.5,
            buoyancy=-0.4, vorticity=0.2, dissolve=120, burst=5.0, sustain=1.5,
            vortex=1.5, turbulence=1.2, flow="disc", motes=420, mote_rise=0.035, rim=True, runes=False),
}
V = VARIANTS[VARIANT]
TAG = f"v{VARIANT}_{V['name']}"

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = f"Nightfall_{TAG}"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, FRAMES
sc.render.resolution_x, sc.render.resolution_y = 960, 540
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
for attr, value in (("volumetric_tile_size", "4"), ("volumetric_samples", 48), ("volumetric_end", 90.0), ("volumetric_start", 1.0)):
    if hasattr(sc.eevee, attr):
        setattr(sc.eevee, attr, value)
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.01, 0.009, 0.02, 1)
sc.world = world


def all_fcurves(owner):
    ad = owner.animation_data
    if not ad or not ad.action:
        return []
    act = ad.action
    try:
        return list(act.fcurves)
    except AttributeError:
        return [fc for layer in act.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]


def emissive(name, color, strength):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


# ---------------------------------------------------------------- floor, Nyx stand-in, light
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=45)
floor_me = bpy.data.meshes.new("Floor")
bm.to_mesh(floor_me)
bm.free()
floor = bpy.data.objects.new("Floor", floor_me)
sc.collection.objects.link(floor)
fm = bpy.data.materials.new("FloorMat")
fm.use_nodes = True
nt = fm.node_tree
bsdf = nt.nodes["Principled BSDF"]
vor = nt.nodes.new("ShaderNodeTexVoronoi")
vor.inputs["Scale"].default_value = 0.3
mix = nt.nodes.new("ShaderNodeMix")
mix.data_type = "RGBA"
mix.inputs["A"].default_value = (0.08, 0.075, 0.15, 1)
mix.inputs["B"].default_value = (0.13, 0.12, 0.24, 1)
nt.links.new(vor.outputs["Distance"], mix.inputs["Factor"])
nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.6
floor_me.materials.append(fm)

bm = bmesh.new()
bmesh.ops.create_uvsphere(bm, u_segments=16, v_segments=10, radius=0.75)
for v in bm.verts:
    if v.co.z > 0:
        v.co.z += 3.1
nyx_me = bpy.data.meshes.new("Nyx")
bm.to_mesh(nyx_me)
bm.free()
for p in nyx_me.polygons:
    p.use_smooth = True
nyx = bpy.data.objects.new("Nyx", nyx_me)
sc.collection.objects.link(nyx)
nyx.location = (0, 0, 0.75)
nm = bpy.data.materials.new("NyxMat")
nm.use_nodes = True
nm.surface_render_method = "BLENDED"
nb = nm.node_tree.nodes["Principled BSDF"]
nb.inputs["Base Color"].default_value = (0.05, 0.04, 0.09, 1)
nb.inputs["Emission Color"].default_value = (0.2, 0.9, 0.65, 1)
nb.inputs["Emission Strength"].default_value = 0.4
nyx_me.materials.append(nm)
alpha = nb.inputs["Alpha"]
for frame, value in ((1, 1.0), (8, 1.0), (24, 0.18)):  # vanishes into the smoke as it settles
    alpha.default_value = value
    alpha.keyframe_insert("default_value", frame=frame)

moon = bpy.data.objects.new("Moon", bpy.data.lights.new("Moon", "SUN"))
sc.collection.objects.link(moon)
moon.data.energy = 2.4
moon.data.color = (0.62, 0.64, 1.0)
moon.rotation_euler = (math.radians(48), 0, math.radians(30))

# ---------------------------------------------------------------- floor rim / rune ring
if V["rim"]:
    bpy.ops.mesh.primitive_torus_add(major_radius=RADIUS, minor_radius=0.12, major_segments=96, minor_segments=6, location=(0, 0, 0.06))
    rim = bpy.context.active_object
    rim.scale.z = 0.3
    rim.data.materials.append(emissive("Rim", V["glow"], 3.0))
    for frame, scale in ((1, 0.15), (14, 1.0)):
        rim.scale = (scale, scale, 0.3)
        rim.keyframe_insert("scale", frame=frame)
if V["runes"]:
    for k, r in enumerate((RADIUS, RADIUS * 0.72)):
        bpy.ops.mesh.primitive_torus_add(major_radius=r, minor_radius=0.08, major_segments=96, minor_segments=6, location=(0, 0, 0.05))
        ring = bpy.context.active_object
        ring.scale.z = 0.3
        ring.data.materials.append(emissive(f"Rune{k}", V["glow"], 2.5))
        for frame, rot in ((1, 0.0), (FRAMES, (1 if k == 0 else -1) * math.radians(40))):
            ring.rotation_euler = (0, 0, rot)
            ring.keyframe_insert("rotation_euler", frame=frame)
        for fc in all_fcurves(ring):
            for kp in fc.keyframe_points:
                kp.interpolation = "LINEAR"
    # angular rune marks between the rings
    for i in range(12):
        a = i / 12 * math.tau
        bpy.ops.mesh.primitive_cube_add(size=1, location=(math.cos(a) * RADIUS * 0.86, math.sin(a) * RADIUS * 0.86, 0.05))
        mark = bpy.context.active_object
        mark.scale = (0.18, 1.1, 0.04)
        mark.rotation_euler = (0, 0, a + math.radians(20))
        mark.data.materials.append(emissive(f"Mark{i}", V["glow"], 2.0))

# ---------------------------------------------------------------- smoke
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, 4.0))
domain = bpy.context.active_object
domain.name = "SmokeDomain"
domain.scale = (RADIUS * 2.5, RADIUS * 2.5, 8.0)
mod = domain.modifiers.new("Fluid", "FLUID")
mod.fluid_type = "DOMAIN"
ds = mod.domain_settings
ds.domain_type = "GAS"
ds.resolution_max = 96
ds.use_dissolve_smoke = True
ds.dissolve_speed = V["dissolve"]
ds.vorticity = V["vorticity"]
ds.alpha = V["buoyancy"]
ds.beta = 0.0
ds.use_collision_border_bottom = True
ds.cache_type = "ALL"
ds.cache_directory = os.path.join(OUT, f"cache_{TAG}")
ds.cache_frame_start, ds.cache_frame_end = 1, FRAMES

sm = bpy.data.materials.new("ShadowSmoke")
sm.use_nodes = True
nt = sm.node_tree
nt.nodes.clear()
out = nt.nodes.new("ShaderNodeOutputMaterial")
vol = nt.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Color"].default_value = (*V["smoke"], 1)
vol.inputs["Density"].default_value = V["density"]
vol.inputs["Absorption Color"].default_value = (*V["smoke"], 1)
# Glow only where there is smoke (emission strength driven by the density attribute), so the
# pool's thin edges catch a little light instead of the whole domain glowing.
attr = nt.nodes.new("ShaderNodeAttribute")
attr.attribute_name = "density"
edge = nt.nodes.new("ShaderNodeMapRange")
edge.inputs["From Min"].default_value = 0.02
edge.inputs["From Max"].default_value = 0.35
edge.inputs["To Min"].default_value = 0.0
edge.inputs["To Max"].default_value = 1.0
nt.links.new(attr.outputs["Fac"], edge.inputs["Value"])
# thin smoke glows more than thick smoke: a rim light on the pool's wisps
inv = nt.nodes.new("ShaderNodeMath")
inv.operation = "MULTIPLY"
nt.links.new(edge.outputs["Result"], inv.inputs[0])
inv.inputs[1].default_value = V["glow_strength"] * 0.12
vol.inputs["Emission Color"].default_value = (*V["glow"], 1)
nt.links.new(inv.outputs[0], vol.inputs["Emission Strength"])
nt.links.new(vol.outputs[0], out.inputs["Volume"])
domain.data.materials.append(sm)


def make_flow(obj):
    fmod = obj.modifiers.new("Fluid", "FLUID")
    fmod.fluid_type = "FLOW"
    fs = fmod.flow_settings
    fs.flow_type = "SMOKE"
    fs.flow_behavior = "INFLOW"
    fs.smoke_color = (1, 1, 1)
    fs.use_initial_velocity = True
    fs.surface_distance = 0.8
    obj.hide_render = True
    # Burst outward during the cast, then a gentle steady feed that keeps the pool topped up.
    for frame, density, speed in ((1, 1.0, V["burst"]), (12, 1.0, V["burst"]), (13, 0.55, V["sustain"]), (FRAMES, 0.55, V["sustain"])):
        fs.density = density
        fs.keyframe_insert("density", frame=frame)
        fs.velocity_normal = speed
        fs.keyframe_insert("velocity_normal", frame=frame)
    for fc in all_fcurves(obj):
        for kp in fc.keyframe_points:
            kp.interpolation = "CONSTANT"


def grow(obj, start=0.15):
    for frame, scale in ((1, start), (14, 1.0)):
        obj.scale = (scale, scale, 1)
        obj.keyframe_insert("scale", frame=frame)
    for fc in all_fcurves(obj):
        if fc.data_path == "scale":
            for kp in fc.keyframe_points:
                kp.interpolation = "QUAD"
                kp.easing = "EASE_OUT"


if V["flow"] == "disc":
    bpy.ops.mesh.primitive_cylinder_add(radius=RADIUS * 0.72, depth=0.5, vertices=48, location=(0, 0, 0.4))
    disc = bpy.context.active_object
    make_flow(disc)
    grow(disc)
elif V["flow"] == "sphere":
    bpy.ops.mesh.primitive_ico_sphere_add(radius=2.4, subdivisions=2, location=(0, 0, 1.2))
    make_flow(bpy.context.active_object)
    # after the burst, a wide low feed keeps the bloomed ink pooled across the area
    bpy.ops.mesh.primitive_cylinder_add(radius=RADIUS * 0.6, depth=0.4, vertices=48, location=(0, 0, 0.3))
    pool = bpy.context.active_object
    make_flow(pool)
    pool.modifiers["Fluid"].flow_settings.density = 0.0
    fs = pool.modifiers["Fluid"].flow_settings
    for frame, density in ((1, 0.0), (10, 0.0), (11, 0.4), (FRAMES, 0.4)):
        fs.density = density
        fs.keyframe_insert("density", frame=frame)
else:  # ring of feeders around the edge plus a small centre feed
    bpy.ops.mesh.primitive_torus_add(major_radius=RADIUS * 0.8, minor_radius=0.7, major_segments=32, minor_segments=8, location=(0, 0, 0.6))
    make_flow(bpy.context.active_object)
    bpy.ops.mesh.primitive_cylinder_add(radius=RADIUS * 0.55, depth=0.4, vertices=32, location=(0, 0, 0.3))
    centre = bpy.context.active_object
    make_flow(centre)
    grow(centre)

if V["vortex"] > 0:
    bpy.ops.object.effector_add(type="VORTEX", location=(0, 0, 0))
    bpy.context.active_object.field.strength = V["vortex"]
if V["turbulence"] > 0:
    bpy.ops.object.effector_add(type="TURBULENCE", location=(0, 0, 1.5))
    t = bpy.context.active_object
    t.field.strength = V["turbulence"]
    t.field.size = 1.2
    t.field.noise = 0.5
# keep the pool inside its radius: a soft inward pull from a radial force at the edge
bpy.ops.object.effector_add(type="FORCE", location=(0, 0, 0.5))
contain = bpy.context.active_object
contain.field.strength = -1.2
contain.field.use_min_distance = True
contain.field.distance_min = RADIUS * 0.8
contain.field.falloff_type = "SPHERE"

# ---------------------------------------------------------------- glowing motes (particles)
if V["motes"] > 0:
    bpy.ops.mesh.primitive_ico_sphere_add(radius=1, subdivisions=1, location=(0, 0, -50))
    mote = bpy.context.active_object
    mote.name = "Mote"
    mote.data.materials.append(emissive("MoteMat", V["glow"], 6.0))
    bpy.ops.mesh.primitive_circle_add(radius=RADIUS * 0.9, fill_type="NGON", vertices=48, location=(0, 0, 0.4))
    emitter = bpy.context.active_object
    emitter.name = "MoteEmitter"
    ps_mod = emitter.modifiers.new("Motes", "PARTICLE_SYSTEM")
    s = ps_mod.particle_system.settings
    s.count = V["motes"]
    s.frame_start, s.frame_end = 6, FRAMES
    s.lifetime = 50
    s.lifetime_random = 0.5
    s.emit_from = "FACE"
    s.normal_factor = 0.4
    s.factor_random = 0.6
    s.brownian_factor = 0.4
    s.effector_weights.gravity = -V["mote_rise"] * 4
    s.render_type = "OBJECT"
    s.instance_object = mote
    s.particle_size = 0.07
    s.size_random = 0.6
    emitter.show_instancer_for_render = False  # render the motes, not the emitter disc

# ---------------------------------------------------------------- bloom, camera, output
ng = bpy.data.node_groups.new("Bloom", "CompositorNodeTree")
ng.interface.new_socket("Image", in_out="OUTPUT", socket_type="NodeSocketColor")
rl = ng.nodes.new("CompositorNodeRLayers")
rl.scene = sc
glare = ng.nodes.new("CompositorNodeGlare")
for name, value in (("Type", "Bloom"), ("Threshold", 0.9), ("Size", 0.7), ("Strength", 0.7), ("Quality", "Medium")):
    if name in glare.inputs:
        glare.inputs[name].default_value = value
go = ng.nodes.new("NodeGroupOutput")
ng.links.new(rl.outputs["Image"], glare.inputs["Image"])
ng.links.new(glare.outputs["Image"], go.inputs[0])
sc.compositing_node_group = ng

cam = bpy.data.objects.new("GameCam", bpy.data.cameras.new("GameCam"))
sc.collection.objects.link(cam)
cam.location = Vector((0, -27, 33))
cam.rotation_euler = (Vector((0, -1.5, 0)) - cam.location).to_track_quat("-Z", "Y").to_euler()
cam.data.lens = 24
sc.camera = cam

with bpy.context.temp_override(object=domain, active_object=domain, selected_objects=[domain], selected_editable_objects=[domain]):
    bpy.ops.fluid.bake_all()
print("BAKED", TAG)

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, f"nightfall_{TAG}.blend"))

s = sc.render.image_settings
if hasattr(s, "media_type"):
    s.media_type = "IMAGE"
s.file_format = "PNG"
sc.frame_set(70)
sc.render.filepath = os.path.join(OUT, f"{TAG}_still.png")
bpy.ops.render.render(write_still=True)

if hasattr(s, "media_type"):
    s.media_type = "VIDEO"
s.file_format = "FFMPEG"
sc.render.ffmpeg.format = "MPEG4"
sc.render.ffmpeg.codec = "H264"
sc.render.ffmpeg.constant_rate_factor = "HIGH"
sc.render.filepath = os.path.join(OUT, f"{TAG}.mp4")
bpy.ops.render.render(animation=True)
print("DONE", TAG)
