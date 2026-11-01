"""Bubble Shot + Tidal Burst meshes (from myth_gamedev/vfx/bubble_shot_toon and tidal_wave_toon) for Studio's Import 3D.

    blender -b --factory-startup -P export_maren_updated.py

Writes ArenaVFX/MarenUpdatedMeshes.glb (one object per mesh, MarenFx_<Name>, each centred on its own origin, no
materials) and ArenaVFX/MarenUpdatedMeshes.lua (each mesh's bounding-box centre O in its model, Roblox axes).
Built in Roblox axes (x right, y up, -z forward, studs = Blender metres as in the kit), then turned to
Blender (-x, z, y) like export_vfx_meshes.py so the glTF Y-up conversion + Studio's half turn land them back.
"""
import math
import os

import bmesh
import bpy
from mathutils import Vector

OUT_DIR = r"C:\Users\lucas\ArenaVFX"
GLB = os.path.join(OUT_DIR, "MarenUpdatedMeshes.glb")
LUA = os.path.join(OUT_DIR, "MarenUpdatedMeshes.lua")
TAU = math.tau

bpy.ops.wm.read_factory_settings(use_empty=True)
made = []   # (name, centre, tris)


def emit(name, verts, faces, smooth=True):
    """verts in Roblox axes; centres the mesh on its own origin and records where that centre sits."""
    lo = Vector((min(v[0] for v in verts), min(v[1] for v in verts), min(v[2] for v in verts)))
    hi = Vector((max(v[0] for v in verts), max(v[1] for v in verts), max(v[2] for v in verts)))
    c = (lo + hi) / 2
    bl = [(-(v[0] - c.x), v[2] - c.z, v[1] - c.y) for v in verts]
    me = bpy.data.meshes.new("MarenFx_" + name)
    me.from_pydata(bl, [], faces)
    me.update()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new("MarenFx_" + name, me)
    bpy.context.scene.collection.objects.link(ob)
    made.append((name, c, sum(len(f) - 2 for f in faces)))


def from_bm(name, bm, smooth=True, flip=False, double=False):
    bm.verts.index_update()
    verts = [tuple(v.co) for v in bm.verts]
    faces = [tuple(v.index for v in (reversed(f.verts) if flip else f.verts)) for f in bm.faces]
    bm.free()
    if double:
        verts, faces = two_sided(verts, faces)
    emit(name, verts, faces, smooth)


def two_sided(verts, faces):
    """Open sheets: a reversed copy of every face on its own verts so both sides render with proper normals."""
    n = len(verts)
    return verts + verts, faces + [tuple(i + n for i in reversed(f)) for f in faces]


# ============================================================ BUBBLE SHOT (model origin = bubble centre, flies toward -Z)
R_B = 0.55
CAM = Vector((-0.45, 0.75, 0.55)).normalized()      # main glint: upper-left, toward a camera behind/above the caster
CAM2 = Vector((0.5, 0.1, 0.75)).normalized()        # small second glint, lower right
TEAR = Vector((0.35, 0.75, -0.55)).normalized()     # the film tears open from the front-top


def sphere_bm(r, seg=40, rings=20):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=rings, radius=r)
    return bm


from_bm("BubbleShot", sphere_bm(R_B))
from_bm("BubbleShotInk", sphere_bm(R_B * 1.07), flip=True)          # inverted hull: the ink outline


def glint_cap(bm_out, d, cos_max, r):
    """A curved patch of the sphere around direction d (dot > cos_max), lifted just off the surface."""
    bm = sphere_bm(r * 1.012, 64, 32)
    gone = [f for f in bm.faces if f.calc_center_median().normalized().dot(d) < cos_max]
    bmesh.ops.delete(bm, geom=gone, context="FACES")
    me = bpy.data.meshes.new("tmp")
    bm.to_mesh(me)
    bm.free()
    bm_out.from_mesh(me)
    bpy.data.meshes.remove(me)


sh = bmesh.new()
glint_cap(sh, CAM, 0.955, R_B)
glint_cap(sh, CAM2, 0.988, R_B)
from_bm("BubbleShotShine", sh)


def cone(L, r0, z0, rings=14, n=20, power=1.4, grow=0.0):
    """Tapered water tail behind the bubble: radius r0 at z0 shrinking to a point L further back (+Z), a slight droop."""
    verts, faces = [], []
    for j in range(rings + 1):
        t = j / rings
        rr = r0 * (1 - t) ** power + 0.004 + grow * (1 - t * 0.7)
        for i in range(n):
            a = TAU * i / n
            verts.append((math.cos(a) * rr, math.sin(a) * rr - 0.05 * t * t, z0 + L * t))
    for j in range(rings):
        for i in range(n):
            k = (i + 1) % n
            faces.append((j * n + i, j * n + k, (j + 1) * n + k, (j + 1) * n + i))
    faces.append(tuple(range(n - 1, -1, -1)))        # cap at the bubble end (hidden inside it)
    return verts, faces


TZ = R_B * 0.84
v, f = cone(2.0, R_B * 0.5, TZ)
emit("BubbleTail", v, f)
v, f = cone(1.5, R_B * 0.28, TZ, power=1.6)
emit("BubbleTailCore", v, f)                       # thinner inner band (aqua) for a see-through outer tail
v, f = cone(2.06, R_B * 0.5, TZ - 0.02, grow=0.035)
emit("BubbleTailInk", v, [tuple(reversed(x)) for x in f[:-1]])


def tear_pieces(stage, tear):
    """The pop as the Blender shader does it: a hole where dot(n, TEAR) > cut (a plane cut on a sphere), and a
    foam rim band 0.2 wide below the hole's edge. Two-sided (the inside of the film shows through the hole) and no
    ink hull: its inside would show through the hole as a dark disc."""
    cut = 1 - tear * 2.1
    for name, lo, hi, scale in ((f"BubbleTear{stage}", -2.0, cut - 0.2, 1.0),
                                (f"BubbleTear{stage}Rim", cut - 0.2, cut, 1.006)):
        bm = sphere_bm(R_B * scale, 64, 32)
        for d, keep_below in ((hi, True), (lo, False)):
            if -1.0 < d < 1.0:
                res = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:],
                                             plane_co=TEAR * (d * R_B * scale), plane_no=TEAR)
                del res
                side = [f for f in bm.faces if (f.calc_center_median().dot(TEAR) / (R_B * scale) > d) == keep_below]
                bmesh.ops.delete(bm, geom=side, context="FACES")
        from_bm(name, bm, double=True)


tear_pieces(1, 0.35)
tear_pieces(2, 0.7)

# ============================================================ TIDAL BURST (model origin = caster's feet, full size)
R_WAVE, WAVE_H = 7.0, 1.9
CURL = [(-0.16, 0.0), (-0.12, 0.18), (-0.07, 0.42), (-0.02, 0.66), (0.03, 0.84), (0.08, 0.96), (0.13, 1.0),
        (0.17, 0.96), (0.2, 0.86), (0.21, 0.74), (0.19, 0.64)]


def prof(v):
    x = v * (len(CURL) - 1)
    j = min(int(x), len(CURL) - 2)
    t = x - j
    return tuple(CURL[j][k] * (1 - t) + CURL[j + 1][k] * t for k in range(2))


def ragged(a, s):
    return 0.022 * math.sin(5 * a + s) + 0.014 * math.sin(11 * a + 2.3 * s) + 0.008 * math.sin(23 * a + s * 0.7)


# band edges along v (0 base .. 1 lip tip) = the Blender crest shader at w 0.8 (its navy base cut away),
# deep folded into B0 like the kit's four-band waves: B0 blue, B1 cyan, B2 aqua, B3 foam cap
WALL_EDGES = [0.2, 0.488, 0.744, 0.904, 1.0]


def wall_band(k, n=144, step=0.02):
    v0, v1 = WALL_EDGES[k], WALL_EDGES[k + 1]
    rows = max(2, round((v1 - v0) / step))
    verts, faces = [], []
    for i in range(n):
        a = TAU * i / n
        lump = 1.0 + 0.07 * math.sin(a * 7 + 1.3) + 0.04 * math.sin(a * 13)
        lo = v0 + (ragged(a, k) if k > 0 else 0.0)
        hi = v1 + (ragged(a, k + 1) if k < 3 else 0.0)
        for j in range(rows + 1):
            dr, z = prof(lo + (hi - lo) * j / rows)
            rr = R_WAVE * (1 + dr * (0.6 + 0.4 * lump))
            verts.append((math.cos(a) * rr, z * lump * WAVE_H, -math.sin(a) * rr))
    for i in range(n):
        k2 = (i + 1) % n
        for j in range(rows):
            faces.append((i * (rows + 1) + j, i * (rows + 1) + j + 1, k2 * (rows + 1) + j + 1, k2 * (rows + 1) + j))
    return two_sided(verts, faces)


for k in range(4):
    v, f = wall_band(k)
    emit(f"TideWallB{k}", v, f)

# the flat water sheet under the wave: inner 0.45 .. outer 1.0 of the radius, banded from its leading edge (w 0.8)
SHEET_EDGES = [0.2, 0.56, 0.76, 0.904, 1.0]


def sheet_band(k, n=128):
    v0, v1 = SHEET_EDGES[k], SHEET_EDGES[k + 1]
    verts, faces = [], []
    rows = 2
    R = R_WAVE * 1.02
    for i in range(n):
        a = TAU * i / n
        lo = v0 + (ragged(a, k + 5) if k > 0 else 0.0)
        hi = v1 + (ragged(a, k + 6) if k < 3 else 0.0)
        for j in range(rows + 1):
            r = R * (0.45 + 0.55 * (lo + (hi - lo) * j / rows))
            verts.append((math.cos(a) * r, 0.015 + 0.002 * k, -math.sin(a) * r))
    for i in range(n):
        k2 = (i + 1) % n
        for j in range(rows):
            faces.append((i * (rows + 1) + j, k2 * (rows + 1) + j, k2 * (rows + 1) + j + 1, i * (rows + 1) + j + 1))
    return two_sided(verts, faces)


for k in range(4):
    v, f = sheet_band(k)
    emit(f"TideSheetB{k}", v, f, smooth=False)

# splash-crown spout: two crossed lens shapes standing up +Y (base at the origin), readable from any side
L, W = 2.0, 0.13
lens = [(0, 0), (W, L * 0.3), (0, L), (-W, L * 0.3)]
sv = [(x, y, 0.0) for x, y in lens] + [(0.0, y, x) for x, y in lens]
v, f = two_sided(sv, [(0, 1, 2, 3), (4, 5, 6, 7)])
emit("TideSpout", v, f, smooth=False)

# ============================================================ export
bpy.ops.export_scene.gltf(filepath=GLB, export_format="GLB", export_yup=True, export_materials="NONE", export_apply=True)

r3 = lambda c: ",".join(f"{x:.3f}".rstrip("0").rstrip(".") if abs(x) > 5e-4 else "0" for x in c)  # noqa: E731
lines = [
    "-- Offsets for MarenUpdatedMeshes.glb (Import 3D into ReplicatedStorage.VfxMeshes, as MarenFx_<Name>),",
    "-- exported by export_maren_updated.py from the Myth Blender effects Bubble Shot (vfx/bubble_shot_toon) and",
    "-- Tidal Burst (vfx/tidal_wave_toon). O is where each mesh's bounding-box centre sits in its model (Roblox axes,",
    "-- -Z forward, studs).",
    "-- BubbleShot*: model origin = the bubble's centre, flying toward -Z. BubbleShot (body, radius 0.55),",
    "--   BubbleShotInk (inverted-hull outline), BubbleShotShine (2 glint patches, upper-left toward the camera),",
    "--   BubbleTail / BubbleTailCore / BubbleTailInk (the tapered water tail trailing +Z behind it).",
    "--   Ink pieces are inverted hulls: keep the body they outline mostly opaque (Transparency <= ~0.2), or the",
    "--   hull's dark inside shows through it. For a glassier bubble drop BubbleShotInk and use a Highlight outline.",
    "--   BubbleTear1, BubbleTear2 (+Rim, both two-sided, no Ink): the pop - the film with a growing hole torn from the front-top,",
    "--   and its foam rim. Swap body -> Tear1 -> Tear2 -> gone over ~1.5 frames at end of range, no explosion.",
    "-- TideWallB0..B3: the curling wave wall at full size (radius 7, crest 1.9), origin = caster's feet;",
    "--   B0 blue base .. B3 foam lip. Scale it out from ~0.06 to 1 (height lags, then collapses) for the push.",
    "-- TideSheetB0..B3: flat banded water sheet under the wave (B3 at the leading edge).",
    "-- TideSpout: one splash-crown spout (crossed lenses) standing up +Y from its base; tilt outward.",
    "-- Colours (ocean kit): FOAM 255,255,255  AQUA 149,255,242  CYAN 39,207,255  BLUE 0,124,231",
    "--   DEEP 0,63,153  INK 0,20,56. B0 BLUE, B1 CYAN, B2 AQUA, B3 FOAM; *Ink INK; Shine/Rim FOAM.",
    "",
    "return {",
    "\tMeshes = {",
]
for name, c, _ in made:
    lines.append(f"\t\t{name} = {{ O = {{ {r3(c)} }} }},")
lines += ["\t},", "}", ""]
open(LUA, "w", encoding="utf-8", newline="\n").write("\n".join(lines))
print("EXPORTED", GLB, len(made))
for name, c, t in made:
    print(f"  {name:22s} tris {t:6d}  O {r3(c)}")
