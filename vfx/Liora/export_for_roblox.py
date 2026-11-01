"""Exports Liora's effect meshes from liora_kit.blend as a Luau module, LioraMeshes.lua.

    blender -b liora_kit.blend -P export_for_roblox.py

Roblox axes: Blender (x, y, z) -> Roblox (x, z, -y), so the templates' +Y forward becomes Roblox's -Z
LookVector. Every mesh is centred on its bounding box (Roblox MeshParts are); O is where that centre
sat in the model, so pieces modelled together (the flask) can be put back together.

Outlined toon meshes also get an "<Name>Ink" hull: the mesh pushed out along its normals with its
triangles reversed. Drawn single-sided in ink behind the real mesh, only its rim shows: the cartoon
outline (Blender does the same with a flipped Solidify modifier).
"""
import os

import bpy

OUT = os.path.dirname(os.path.abspath(bpy.data.filepath))

# Roblox name -> (template object, outline thickness or 0)
MESHES = {
    "Orb": ("T_Orb", 0),
    "OrbShell": ("T_OrbShell", 0),
    "Drop": ("T_Drop", 0),
    "Plus": ("T_Plus", 0.07),
    "FlaskGlass": ("T_FlaskGlass", 0),
    "FlaskLiquid": ("T_FlaskLiquid", 0.035),
    "FlaskCork": ("T_FlaskCork", 0.04),
    "GlassShard": ("T_GlassShard", 0),
    "Arrow": ("T_Arrow", 0.05),
    "Rock": ("T_Rock", 0.05),
    "Cloud": ("T_Cloud_dust", 0.09),
    "Impact": ("T_Impact", 0),
    "Ring": ("T_ring_tox", 0),
    "Bubble": ("T_Bubble", 0),
    "BubbleCells": ("T_BubbleCells", 0),
}


def fmt(nums):
    return ",".join(("%g" % n) for n in nums)


def geometry(me, inflate):
    """Vertices (Blender axes) and triangles, optionally inflated along normals and reversed."""
    me.calc_loop_triangles()
    verts = [v.co + v.normal * inflate for v in me.vertices]
    tris = [tuple(t.vertices) for t in me.loop_triangles]
    if inflate:
        tris = [(a, c, b) for a, b, c in tris]
    return verts, tris


def entry(name, verts, tris):
    lo = [min(v[i] for v in verts) for i in range(3)]
    hi = [max(v[i] for v in verts) for i in range(3)]
    c = [(lo[i] + hi[i]) / 2 for i in range(3)]
    flat = [round(x, 3) for v in verts for x in (v.x - c[0], v.z - c[2], -(v.y - c[1]))]
    idx = [i + 1 for t in tris for i in t]
    offset = [round(x, 3) for x in (c[0], c[2], -c[1])]
    print(name, len(verts), "verts", len(tris), "tris", "size", [round(hi[i] - lo[i], 2) for i in range(3)])
    return [f"\t{name} = {{", f"\t\tV = {{ {fmt(flat)} }},", f"\t\tT = {{ {fmt(idx)} }},", f"\t\tO = {{ {fmt(offset)} }},", "\t},"]


lines = [
    "-- Mesh data for Liora's effects, exported from ArenaVFX/Liora/liora_kit.blend by export_for_roblox.py",
    "-- (Roblox axes; -Z is forward). V and T are centred on the mesh's bounding box; O is where that",
    "-- centre sits in the model. <Name>Ink meshes are inside-out outline hulls for the toon pieces.",
    "-- Built into MeshParts by MeshLibrary for LioraFx.",
    "",
    "return {",
]
for name, (template, outline) in MESHES.items():
    me = bpy.data.objects[template].data
    lines += entry(name, *geometry(me, 0))
    if outline:
        lines += entry(name + "Ink", *geometry(me, outline))
lines.append("}")
with open(os.path.join(OUT, "LioraMeshes.lua"), "w") as f:
    f.write("\n".join(lines) + "\n")
print("EXPORTED")
