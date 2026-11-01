"""Exports what the Roblox version of the dagger needs from nyx_dagger3d.blend.

Run headless:  blender -b nyx_dagger3d.blend -P export_for_roblox.py
  * meshes.json        : vertices/triangles of the blade, edge shell, shard, glint and slash, already
                         converted to Roblox axes (Blender (x, y, z) -> Roblox (x, z, -y), so the
                         templates' +Y forward becomes Roblox's -Z LookVector)
  * smoke_puff_4x4.png : a 16-frame sprite sheet of a simulated shadow-smoke puff (transparent)
"""
import json
import math
import os

import bmesh
import bpy
import numpy as np
from mathutils import Vector

OUT = os.path.dirname(os.path.abspath(bpy.data.filepath))


def export_meshes():
    data = {}
    for name in ("T_Blade", "T_BladeEdge", "T_Shard", "T_Mote"):
        ob = bpy.data.objects[name]
        me = ob.data
        me.calc_loop_triangles()
        verts = [round(c, 4) for v in me.vertices for c in (v.co.x, v.co.z, -v.co.y)]
        tris = [i + 1 for t in me.loop_triangles for i in t.vertices]
        data[name[2:]] = {"v": verts, "t": tris}
    # The slash crescent is built per impact in the Blender scene; rebuild one here the same way.
    bm = bmesh.new()
    steps, span, prev = 44, math.radians(115), None
    for i in range(steps + 1):
        s = i / steps
        a = -span / 2 + s * span + math.pi / 2
        taper = math.sin(math.pi * s) ** 0.7
        tooth = abs(((s * 9) % 1) - 0.5) * 2
        inner = 1.0 - (0.16 + 0.24 * (1 - tooth)) * taper
        o = bm.verts.new((math.cos(a), math.sin(a), 0))
        n = bm.verts.new((math.cos(a) * inner, math.sin(a) * inner, 0))
        if prev:
            bm.faces.new((prev[0], prev[1], n, o))
        prev = (o, n)
    # give it a little thickness so it renders from both sides
    bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.04)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.verts.index_update()
    verts = [round(c, 4) for v in bm.verts for c in (v.co.x, v.co.z, -v.co.y)]
    tris = [v.index + 1 for f in bm.faces for v in f.verts]
    data["Slash"] = {"v": verts, "t": tris}
    bm.free()
    with open(os.path.join(OUT, "meshes.json"), "w") as f:
        json.dump(data, f, separators=(",", ":"))
    return {k: (len(v["v"]) // 3, len(v["t"]) // 3) for k, v in data.items()}


def smoke_flipbook():
    """A small simulated puff, seen from above, rendered to 16 transparent frames."""
    sc = bpy.data.scenes.new("SmokePuff")
    bpy.context.window.scene = sc
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.film_transparent = True
    sc.render.resolution_x = sc.render.resolution_y = 256
    sc.view_settings.view_transform = "Standard"
    sc.frame_start, sc.frame_end = 1, 48
    world = bpy.data.worlds.new("PuffWorld")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.0
    sc.world = world
    for attr, value in (("volumetric_tile_size", "2"), ("volumetric_samples", 64)):
        if hasattr(sc.eevee, attr):
            setattr(sc.eevee, attr, value)

    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, 1.5))
    domain = bpy.context.active_object
    domain.scale = (5, 5, 3)
    mod = domain.modifiers.new("Fluid", "FLUID")
    mod.fluid_type = "DOMAIN"
    ds = mod.domain_settings
    ds.domain_type = "GAS"
    ds.resolution_max = 96
    ds.use_dissolve_smoke = True
    ds.dissolve_speed = 30
    ds.vorticity = 0.35
    ds.alpha = 0.3
    ds.cache_type = "ALL"
    ds.cache_directory = os.path.join(OUT, "puff_cache")
    ds.cache_frame_start, ds.cache_frame_end = 1, 48
    m = bpy.data.materials.new("PuffSmoke")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    vol.inputs["Color"].default_value = (1, 1, 1, 1)  # white: tinted in Roblox
    vol.inputs["Density"].default_value = 10.0
    vol.inputs["Absorption Color"].default_value = (1, 1, 1, 1)  # scatter, do not absorb: reads as light smoke
    nt.links.new(vol.outputs[0], out.inputs["Volume"])
    domain.data.materials.append(m)

    bpy.ops.mesh.primitive_ico_sphere_add(radius=0.5, location=(0, 0, 0.8))
    flow = bpy.context.active_object
    fmod = flow.modifiers.new("Fluid", "FLUID")
    fmod.fluid_type = "FLOW"
    fs = fmod.flow_settings
    fs.flow_type = "SMOKE"
    fs.flow_behavior = "INFLOW"
    fs.use_initial_velocity = True
    fs.velocity_normal = 2.0
    fs.surface_distance = 0.6
    flow.hide_render = True
    for frame, density in ((1, 1.0), (7, 1.0), (8, 0.0)):
        fs.density = density
        fs.keyframe_insert("density", frame=frame)
    for fc in flow.animation_data.action.fcurves if hasattr(flow.animation_data.action, "fcurves") else [
        fc for layer in flow.animation_data.action.layers for strip in layer.strips for bag in strip.channelbags for fc in bag.fcurves
    ]:
        for kp in fc.keyframe_points:
            kp.interpolation = "CONSTANT"

    # A spherical force field at the centre blows the puff outward so it billows and spreads.
    bpy.ops.object.effector_add(type="FORCE", location=(0, 0, 0.8))
    push = bpy.context.active_object
    push.field.strength = 14.0
    push.field.flow = 0.0
    bpy.ops.object.effector_add(type="TURBULENCE", location=(0, 0, 1.0))
    churn = bpy.context.active_object
    churn.field.strength = 6.0
    churn.field.size = 0.6
    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
    sc.collection.objects.link(sun)
    sun.data.energy = 4
    sun.rotation_euler = (math.radians(30), 0, math.radians(30))
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = 5.0
    cam.location = (0, 0, 10)
    sc.camera = cam

    with bpy.context.temp_override(object=domain, active_object=domain, selected_objects=[domain], selected_editable_objects=[domain]):
        bpy.ops.fluid.bake_all()

    frames = []
    for i, frame in enumerate(range(2, 48, 3)[:16]):
        sc.frame_set(frame)
        path = os.path.join(OUT, "puff_frames", f"puff_{i:02d}.png")
        sc.render.filepath = path
        bpy.ops.render.render(write_still=True)
        frames.append(path)
    tiles = []
    for path in frames:
        img = bpy.data.images.load(path)
        w, h = img.size
        tiles.append(np.array(img.pixels[:], dtype=np.float32).reshape(h, w, 4))
        bpy.data.images.remove(img)
    th, tw, _ = tiles[0].shape
    sheet = np.zeros((4 * th, 4 * tw, 4), dtype=np.float32)
    for i, tile in enumerate(tiles):
        r, c = divmod(i, 4)
        sheet[(3 - r) * th:(4 - r) * th, c * tw:(c + 1) * tw] = tile
    img = bpy.data.images.new("PuffSheet", 4 * tw, 4 * th, alpha=True)
    img.pixels = sheet.ravel()
    img.filepath_raw = os.path.join(OUT, "smoke_puff_4x4.png")
    img.file_format = "PNG"
    img.save()
    return len(frames)


print("MESHES", export_meshes())
print("SMOKE FRAMES", smoke_flipbook())
