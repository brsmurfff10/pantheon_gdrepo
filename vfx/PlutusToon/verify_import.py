"""Re-import PlutusToonMeshes.glb into an empty scene, colour each mesh like the Lua table, lay them out, render a
check image (PlutusToon/sheets/export_check.png). The cleave stages sit at their O (one row per stage).

    blender -b --factory-startup -P verify_import.py
"""
import math
import os
import re

import bpy
from mathutils import Euler, Vector

ROOT = r"C:\Users\lucas\ArenaVFX"
OUT = os.path.join(ROOT, "PlutusToon", "sheets", "export_check.png")
LUA = os.path.join(ROOT, "PlutusToon", "PlutusToonMeshes.lua")
os.makedirs(os.path.dirname(OUT), exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.join(ROOT, "PlutusToonMeshes.glb"))
O = {}
for line in open(LUA, encoding="utf-8"):
    m = re.match(r"\s*(\w+) = \{ O = \{ ([-\d.,]+) \} \}", line)
    if m:
        O[m.group(1)] = Vector([float(x) for x in m.group(2).split(",")])


def lin(c):
    return tuple(((x / 255 + 0.055) / 1.055) ** 2.4 if x / 255 > 0.04045 else x / 255 / 12.92 for x in c)


COL = {"B0": (11, 89, 170), "B1": (108, 194, 250), "B2": (207, 250, 255), "B3": (255, 255, 255), "Ink": (8, 6, 12),
       "Shard": (29, 202, 255), "Lance": (29, 202, 255), "Core": (241, 253, 255), "Crystal": (29, 202, 255),
       "Pillar": (175, 124, 250), "Gem": (250, 79, 124), "Slab": (149, 143, 141), "Rock": (149, 143, 141),
       "Band": (175, 124, 250), "Spark": (255, 255, 255), "Chip": (207, 250, 255), "Ring": (207, 250, 255),
       "PulseRing": (234, 255, 180), "AuraHem": (234, 255, 180), "AuraWall": (194, 97, 231), "AuraCrown": (170, 79, 203),
       "AuraEdge": (225, 255, 170), "AuraFill": (170, 79, 203)}


def colour_for(n):
    if n.endswith("Ink"):
        return COL["Ink"]
    if n.endswith("Core"):
        return COL["Core"]
    for k in ("B0", "B1", "B2", "B3"):
        if n.endswith(k):
            return COL[k]
    for k in sorted(COL, key=len, reverse=True):
        if n.startswith(k):
            return COL[k]
    return (255, 0, 255)


x = 0.0
for ob in sorted(bpy.data.objects, key=lambda o: o.name):
    n = ob.name.replace("PlcFx_", "")
    ob.color = lin(colour_for(n)) + (1.0,)
    o = O.get(n, Vector())
    bo = Vector((-o.x, o.z, o.y))                                # Roblox -> Blender
    m = re.match(r"CleaveS(\d)", n)
    if m:
        ob.location = bo + Vector((0, -6.0 + int(m.group(1)) * 0.0, 0)) + Vector((int(m.group(1)) * 5.0 - 6.0, 6.0, 0))
    elif n.startswith("Aura") or n.startswith("PulseRing"):
        ob.location = bo + Vector((22.0, 3.0, 0))
        if n == "PulseRing":
            ob.scale = (2.0, 2.0, 2.0)
    else:
        base = n[:-3] if n.endswith("Ink") else n.replace("Core", "")
        if base not in COL:
            continue
        idx = sorted({k[:-3] if k.endswith("Ink") else k.replace("Core", "") for k in O if not k.startswith(("Cleave", "Aura", "Pulse"))}).index(base)
        ob.location = bo + Vector(((idx % 6) * 2.6 - 6.0, -4.0 - (idx // 6) * 3.4, 0))
        if base in ("Ring", "Rock"):
            ob.scale = (0.8, 0.8, 0.8) if base == "Ring" else (0.3, 0.3, 0.3)
            ob.location = Vector(((idx % 6) * 2.6 - 6.0, -4.0 - (idx // 6) * 3.4, 0)) + bo * ob.scale.x
sc = bpy.context.scene
sc.render.engine = "BLENDER_WORKBENCH"
sc.display.shading.light = "STUDIO"
sc.display.shading.color_type = "OBJECT"
sc.display.shading.show_object_outline = False
sc.display.shading.show_backface_culling = True          # like Studio: single-sided, so the Ink hulls only show as outlines
sc.world = bpy.data.worlds.new("W")
sc.world.color = (0.05, 0.05, 0.06)
cd = bpy.data.cameras.new("Cam")
cd.type = "ORTHO"
cd.ortho_scale = 30
cam = bpy.data.objects.new("Cam", cd)
sc.collection.objects.link(cam)
cam.rotation_euler = Euler((math.radians(40), 0, 0))
cam.location = Vector((7.0, -4.0, 0)) + Vector((0, -math.sin(math.radians(40)), math.cos(math.radians(40)))) * 60
sc.camera = cam
sc.render.resolution_x, sc.render.resolution_y = 1600, 1000
sc.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("CHECK", OUT, len(bpy.data.objects) - 1, "objects")
