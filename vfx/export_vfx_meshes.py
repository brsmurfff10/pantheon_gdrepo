"""Collects every effect mesh the game uses into one .glb for Studio's Import 3D.

    blender -b --factory-startup -P export_vfx_meshes.py [-- <Prefix>]
Reads ArenaVFX/Nyx/dagger3d/meshes.json, ArenaVFX/Vex/VexMeshes.lua, ArenaVFX/Liora/LioraMeshes.lua,
ArenaVFX/Korrin/KorrinMeshes.lua, ArenaVFX/Thessa/ThessaMeshes.lua and ArenaVFX/Maren/MarenMeshes.lua (already in Roblox axes: x right, y up, -z forward) and writes
ArenaVFX/VfxMeshes.glb with one object per mesh, named NyxFx_<Name> / VexFx_<Name> / LioraFx_<Name> /
KorrinFx_<Name> / ThessaFx_<Name> / MarenFx_<Name>, each centred on its own origin. With a prefix (e.g. KorrinFx_), writes only that
champion's meshes, to <Prefix minus "Fx_">Meshes.glb (KorrinMeshes.glb), for importing just them. Roblox axes are converted back to
Blender's (x, -z, y) so the glTF exporter's Y-up conversion lands them in Roblox axes again.

Studio's Import 3D turns glTF half round about Y (x and z both negated: a rotation, not a mirror). Checked
in game against markers on Maren's whirlpool arm: exported with only z negated, the arm came in mirrored
left to right (its outer end on the far side, spiralling the other way), which is that half turn applied
to a z-mirrored mesh. So x and z are both negated here first (Blender (-x, z, y)); being a rotation, it
keeps the triangles' winding. Imported meshes then match the mesh data exactly.
Meshes imported before this (VfxMeshes.glb, and the Nyx, Vex, Liora, Korrin and Thessa .glb files) are
turned half round in game; Maren's first MarenMeshes.glb import (z negated) is mirrored left to right,
which only shows on her meshes that are not symmetric across x (the spirals: VortexArm, Rope,
DomeStream).

    blender -b --factory-startup -P export_vfx_meshes.py -- <Prefix> <Name>,<Name>,...
With names after the prefix, writes only the meshes whose names start with one of them (Ink and band
meshes included), to <Prefix minus "Fx_">MeshesPatch.glb, to reimport just those.
"""
import json
import os
import re
import sys

import bpy

ROOT = os.path.dirname(os.path.abspath(__file__))


def parse_lua(path):
    text = open(path, encoding="utf-8").read()
    meshes = {}
    for name, verts, tris in re.findall(r"\t(\w+) = \{\s*V = \{ ([^}]*) \},\s*T = \{ ([^}]*) \},", text):
        meshes[name] = {"v": [float(x) for x in verts.split(",")], "t": [int(x) for x in tris.split(",")]}
    return meshes


sources = {
    "NyxFx_": json.load(open(os.path.join(ROOT, "Nyx", "dagger3d", "meshes.json"))),
    "VexFx_": parse_lua(os.path.join(ROOT, "Vex", "VexMeshes.lua")),
    "LioraFx_": parse_lua(os.path.join(ROOT, "Liora", "LioraMeshes.lua")),
    "KorrinFx_": parse_lua(os.path.join(ROOT, "Korrin", "KorrinMeshes.lua")),
    "ThessaFx_": parse_lua(os.path.join(ROOT, "Thessa", "ThessaMeshes.lua")),
    "MarenFx_": parse_lua(os.path.join(ROOT, "Maren", "MarenMeshes.lua")),
}
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
only = args[0] if args else None
names = tuple(args[1].split(",")) if len(args) > 1 else None
if only:
    sources = {only: sources[only]}

bpy.ops.wm.read_factory_settings(use_empty=True)
made = []
for prefix, meshes in sources.items():
    for name, data in meshes.items():
        if names and not name.startswith(names):
            continue
        v = data["v"]
        verts = [(-v[i], v[i + 2], v[i + 1]) for i in range(0, len(v), 3)]  # Roblox -> Blender axes, turned half round for the importer
        t = data["t"]
        faces = [(t[i] - 1, t[i + 1] - 1, t[i + 2] - 1) for i in range(0, len(t), 3)]
        me = bpy.data.meshes.new(prefix + name)
        me.from_pydata(verts, [], faces)
        me.update()
        ob = bpy.data.objects.new(prefix + name, me)
        bpy.context.scene.collection.objects.link(ob)
        made.append(ob.name)

out = os.path.join(ROOT, only.replace("Fx_", "") + ("MeshesPatch.glb" if names else "Meshes.glb") if only else "VfxMeshes.glb")
bpy.ops.export_scene.gltf(filepath=out, export_format="GLB", export_yup=True, export_materials="NONE", export_apply=True)
print("EXPORTED", out, len(made), made)
