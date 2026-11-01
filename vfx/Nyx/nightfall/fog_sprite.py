"""Renders a 4x4 flipbook of one fog patch from a smoke simulation using the Low Fog Pool settings
(ground-hugging, slow churn), seen from the game's high angle, white on transparent so Roblox
particles can tint it.

    blender -b --factory-startup -P fog_sprite.py
Writes fog_patch_4x4.png (and _fog_view.png, the sheet over a dark background, for checking).
"""
import math
import os

import bpy
import numpy as np

OUT = os.path.dirname(os.path.abspath(__file__))
FRAMES = 64

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = "BLENDER_EEVEE"
sc.render.film_transparent = True
sc.render.resolution_x = sc.render.resolution_y = 256
sc.view_settings.view_transform = "Standard"
sc.frame_start, sc.frame_end = 1, FRAMES
for attr, value in (("volumetric_tile_size", "2"), ("volumetric_samples", 64), ("volumetric_end", 40.0)):
    if hasattr(sc.eevee, attr):
        setattr(sc.eevee, attr, value)
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (1, 1, 1, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.6  # soft ambient fill
sc.world = world

bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, 1.5))
domain = bpy.context.active_object
domain.scale = (10, 10, 3)
mod = domain.modifiers.new("Fluid", "FLUID")
mod.fluid_type = "DOMAIN"
ds = mod.domain_settings
ds.domain_type = "GAS"
ds.resolution_max = 128
ds.use_dissolve_smoke = True
ds.dissolve_speed = 50
ds.vorticity = 0.3
ds.alpha = -0.7  # sinks: ground-hugging
ds.use_collision_border_bottom = True
ds.cache_type = "ALL"
ds.cache_directory = os.path.join(OUT, "cache_fog_sprite")
ds.cache_frame_start, ds.cache_frame_end = 1, FRAMES
m = bpy.data.materials.new("Fog")
m.use_nodes = True
nt = m.node_tree
nt.nodes.clear()
out = nt.nodes.new("ShaderNodeOutputMaterial")
vol = nt.nodes.new("ShaderNodeVolumePrincipled")
vol.inputs["Color"].default_value = (1, 1, 1, 1)
vol.inputs["Absorption Color"].default_value = (1, 1, 1, 1)
vol.inputs["Density"].default_value = 18.0
nt.links.new(vol.outputs[0], out.inputs["Volume"])
domain.data.materials.append(m)

bpy.ops.mesh.primitive_cylinder_add(radius=1.6, depth=0.4, vertices=24, location=(0, 0, 0.3))
flow = bpy.context.active_object
fmod = flow.modifiers.new("Fluid", "FLUID")
fmod.fluid_type = "FLOW"
fs = fmod.flow_settings
fs.flow_type = "SMOKE"
fs.flow_behavior = "INFLOW"
fs.use_initial_velocity = True
fs.velocity_normal = 3.0
fs.surface_distance = 0.6
flow.hide_render = True
for frame, density in ((1, 1.0), (10, 1.0), (11, 0.0)):
    fs.density = density
    fs.keyframe_insert("density", frame=frame)
ad = flow.animation_data.action
curves = getattr(ad, "fcurves", None)
if curves is None:
    curves = [fc for layer in ad.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves]
for fc in curves:
    for kp in fc.keyframe_points:
        kp.interpolation = "CONSTANT"

bpy.ops.object.effector_add(type="TURBULENCE", location=(0, 0, 0.8))
turb = bpy.context.active_object
turb.field.strength = 1.5
turb.field.size = 0.8

sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sc.collection.objects.link(sun)
sun.data.energy = 5
sun.rotation_euler = (math.radians(35), 0, math.radians(25))
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
sc.collection.objects.link(cam)
cam.data.type = "ORTHO"
cam.data.ortho_scale = 9.0
cam.location = (0, -6, 9)
cam.rotation_euler = (math.radians(34), 0, 0)  # the game camera's tilt
sc.camera = cam

with bpy.context.temp_override(object=domain, active_object=domain, selected_objects=[domain], selected_editable_objects=[domain]):
    bpy.ops.fluid.bake_all()

tiles = []
for i, frame in enumerate(range(3, FRAMES, 4)[:16]):
    sc.frame_set(frame)
    path = os.path.join(OUT, "fog_frames", f"fog_{i:02d}.png")
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    img = bpy.data.images.load(path)
    w, h = img.size
    tiles.append(np.array(img.pixels[:], dtype=np.float32).reshape(h, w, 4))
    bpy.data.images.remove(img)

# Fade the first frames in and the last frames out so particles never pop on or off.
for i, tile in enumerate(tiles):
    fade = min(1.0, (i + 1) / 3) * min(1.0, (16 - i) / 4)
    tile[:, :, 3] *= fade
th, tw, _ = tiles[0].shape
sheet = np.zeros((4 * th, 4 * tw, 4), dtype=np.float32)
for i, tile in enumerate(tiles):
    r, c = divmod(i, 4)
    sheet[(3 - r) * th:(4 - r) * th, c * tw:(c + 1) * tw] = tile
sheet[:, :, :3] = 1.0  # pure white colour; the shape lives in alpha, tinted in Roblox


def save(arr, name):
    img = bpy.data.images.new(name, arr.shape[1], arr.shape[0], alpha=True)
    img.pixels = arr.ravel()
    img.filepath_raw = os.path.join(OUT, name)
    img.file_format = "PNG"
    img.save()


save(sheet, "fog_patch_4x4.png")
view = sheet.copy()
a = view[:, :, 3:4]
bg = np.array([0.03, 0.025, 0.07, 1.0], dtype=np.float32)
view[:, :, :3] = bg[:3] * (1 - a) + np.array([0.2, 0.12, 0.35]) * a
view[:, :, 3] = 1
save(view, "_fog_view.png")
print("FOG SPRITE DONE")
