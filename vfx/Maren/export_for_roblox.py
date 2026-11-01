"""Exports Maren's effect meshes from maren_kit.blend as a Luau module, MarenMeshes.lua.

    blender -b maren_kit.blend -P export_for_roblox.py

Roblox axes: Blender (x, y, z) -> Roblox (x, z, -y), so the templates' +Y forward becomes Roblox's -Z
LookVector. Every mesh is centred on its bounding box (Roblox MeshParts are); O is where that centre
sat in the model, so pieces modelled together can be put back together.

Outlined toon meshes also get an "<Name>Ink" hull: the mesh pushed out along its normals with its
triangles reversed. Drawn single-sided in ink behind the real mesh, only its rim shows: the cartoon
outline (Blender does the same with a flipped Solidify modifier).

Banded water: Blender colours the wave material in hard bands up the mesh's own height (deep blue at
the foot to a white foam lip; mat_wave). A MeshPart has one colour, so those meshes are also cut into
"<Name>B0".."<Name>B3", one per band, to be drawn in the band colours. The whirlpool's basin is cut
the same way into rings by distance from its centre (its darkening toward the eye; mat_vortex).
"""
import math
import os

import bmesh
import bpy

OUT = os.path.dirname(os.path.abspath(bpy.data.filepath))

# Roblox name -> (template object, outline thickness or 0)
MESHES = {
    "Drop": ("T_Drop", 0.035),
    "Jet": ("T_Jet", 0.04),
    "Crown": ("T_Crown", 0.04),
    "WaveSmall": ("T_WaveSmall", 0.04),
    "Crest": ("T_Crest", 0.05),
    "Surge": ("T_Surge", 0.035),
    "Barrel": ("T_Barrel", 0.06),
    "Board": ("T_Board", 0.04),
    "Petal": ("T_Petal", 0.05),
    "Column": ("T_Column", 0.05),
    "OrbWater": ("T_OrbWater", 0.05),
    "Rope0": ("T_Rope0", 0.04),
    "Rope1": ("T_Rope1", 0.04),
    "Rope2": ("T_Rope2", 0.04),
    "Basin": ("T_Basin", 0.05),
    "VortexArm0": ("T_VortexArm0", 0.03),
    "VortexArm1": ("T_VortexArm1", 0.03),
    "VortexArm2": ("T_VortexArm2", 0.03),
    "VortexArm3": ("T_VortexArm3", 0.03),
    "RimFoam": ("T_RimFoam", 0.06),
    "Billow0": ("T_BillowW0", 0.07),
    "Billow1": ("T_BillowW1", 0.07),
    "Billow2": ("T_BillowW2", 0.07),
    "Billow3": ("T_BillowB0", 0.07),
    "Billow4": ("T_BillowB1", 0.07),
    "Billow5": ("T_BillowB2", 0.07),
    "DomeShell": ("T_DomeShell", 0),
    "DomeStream0": ("T_DomeStream0", 0.02),
    "DomeStream1": ("T_DomeStream1", 0.02),
    "DomeStream2": ("T_DomeStream2", 0.02),
    "DomeFoam": ("T_DomeFoam", 0.03),
}

# Meshes drawn in the wave material's height bands, and where its colour ramp changes (fractions of the
# mesh's height; see mat_wave in maren_kit.py).
HEIGHT_BANDED = {"Crown", "WaveSmall", "Crest", "Barrel", "Petal", "Column"}
HEIGHT_EDGES = (0.3, 0.62, 0.84)
# The basin's rings (mat_vortex: distance from the centre over R_POOL = 4.6).
RADIAL_BANDED = {"Basin"}
RADIAL_EDGES = (0.22 * 4.6, 0.5 * 4.6, 0.78 * 4.6)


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


def bands(me, radial):
    """The mesh cut into four meshes, one per colour band: by height (cut exactly at the band edges) or
    by distance from the centre (faces assigned by their centres)."""
    bm = bmesh.new()
    bm.from_mesh(me)
    if radial:
        measure = lambda f: math.hypot(*f.calc_center_median().xy)
        edges = (-1.0,) + RADIAL_EDGES + (1e9,)
    else:
        zs = [v.co.z for v in bm.verts]
        lo, hi = min(zs), max(zs)
        cuts = tuple(lo + (hi - lo) * e for e in HEIGHT_EDGES)
        for z in cuts:
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, 0, z), plane_no=(0, 0, 1))
        measure = lambda f: f.calc_center_median().z
        edges = (lo - 1,) + cuts + (hi + 1,)
    out = []
    for k in range(4):
        part = bm.copy()
        outside = [f for f in part.faces if not (edges[k] <= measure(f) < edges[k + 1])]
        bmesh.ops.delete(part, geom=outside, context="FACES")
        band = bpy.data.meshes.new(f"{me.name}_B{k}")
        part.to_mesh(band)
        part.free()
        out.append(band)
    bm.free()
    return out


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
    "-- Mesh data for Maren's effects, exported from ArenaVFX/Maren/maren_kit.blend by export_for_roblox.py",
    "-- (Roblox axes; -Z is forward). V and T are centred on the mesh's bounding box; O is where that",
    "-- centre sits in the model. <Name>Ink meshes are inside-out outline hulls for the toon pieces;",
    "-- <Name>B0..B3 are a banded mesh cut into its colour bands (deep to foam; the basin's eye to rim).",
    "-- Built into MeshParts by MeshLibrary for MarenFx (which also borrows LioraFx's Cloud, Impact, Ring, Orb and Plus).",
    "",
    "return {",
]
for name, (template, outline) in MESHES.items():
    me = bpy.data.objects[template].data
    lines += entry(name, *geometry(me, 0))
    if outline:
        lines += entry(name + "Ink", *geometry(me, outline))
    if name in HEIGHT_BANDED or name in RADIAL_BANDED:
        for k, band in enumerate(bands(me, name in RADIAL_BANDED)):
            if len(band.polygons) == 0:
                raise RuntimeError(f"{name} band {k} is empty")
            lines += entry(f"{name}B{k}", *geometry(band, 0))
lines.append("}")
with open(os.path.join(OUT, "MarenMeshes.lua"), "w") as f:
    f.write("\n".join(lines) + "\n")
print("EXPORTED")
