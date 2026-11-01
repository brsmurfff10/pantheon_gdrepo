"""Exports Vex's effect meshes from vex_kit.blend as a Luau module (Roblox axes: Blender
(x, y, z) -> Roblox (x, z, -y), so the templates' +Y forward becomes Roblox's -Z LookVector).

    blender -b vex_kit.blend -P export_for_roblox.py
Writes VexMeshes.lua.
"""
import os

import bpy

OUT = os.path.dirname(os.path.abspath(bpy.data.filepath))
NAMES = {
    "Star": "T_Star", "StarShell": "T_StarShell", "GoldStar": "T_GoldStar",
    "Lance": "T_Lance", "LanceShell": "T_LanceShell", "Prism": "T_Prism",
    "Shard": "T_Shard", "Ring": "T_RingViolet", "SnareCore": "T_SnareCore",
}


def fmt(nums):
    return ",".join(("%g" % n) for n in nums)


lines = [
    "-- Mesh data for Vex's effects, exported from ArenaVFX/Vex/vex_kit.blend by export_for_roblox.py",
    "-- (Roblox axes; -Z is forward). Built into MeshParts at runtime by VexFx.",
    "",
    "return {",
]
for key, name in NAMES.items():
    me = bpy.data.objects[name].data
    me.calc_loop_triangles()
    verts = [round(c, 4) for v in me.vertices for c in (v.co.x, v.co.z, -v.co.y)]
    tris = [i + 1 for t in me.loop_triangles for i in t.vertices]
    lines += [f"\t{key} = {{", f"\t\tV = {{ {fmt(verts)} }},", f"\t\tT = {{ {fmt(tris)} }},", "\t},"]
    print(key, len(verts) // 3, "verts", len(tris) // 3, "tris")
lines.append("}")
with open(os.path.join(OUT, "VexMeshes.lua"), "w") as f:
    f.write("\n".join(lines) + "\n")
print("EXPORTED")
