"""Mammon (toon kit from myth_gamedev/vfx/mammon_champion_toon) -> meshes for Studio's Import 3D.

    blender -b --factory-startup -P export_mammon_toon.py

Writes ArenaVFX/MammonToonMeshes.glb (one object per mesh, MamFx_<Name>, each centred on its own origin, no
materials) and ArenaVFX/MammonToon/MammonToonMeshes.lua (each mesh's bounding-box centre O in its model + the
band colours). Same conventions as export_vfx_meshes.py: built in Roblox axes (x right, y up, -z forward,
studs = Blender metres), turned to Blender (-x, z, y) so the glTF Y-up conversion + Studio's half turn land
them back. Colour bands are separate meshes (B0 darkest .. B3 white-hot); <Name>Ink = inverted-hull outline.

The Blender slash is a shader (a reveal sweeping along the crescent); Studio can't run that, so it is baked
into geometry at four moments of the swing (SlashS0..S3), each split into its bands + an oil-black backing.
"""
import math
import os

import bmesh
import bpy
from mathutils import Vector

ROOT = r"C:\Users\lucas\ArenaVFX"
GLB = os.path.join(ROOT, "MammonToonMeshes.glb")
LUA = os.path.join(ROOT, "MammonToon", "MammonToonMeshes.lua")
TAU = math.tau

bpy.ops.wm.read_factory_settings(use_empty=True)
made = []   # (name, centre, tris)


def emit(name, verts, faces, smooth=True):
    """verts in Roblox axes; centres the mesh on its own origin and records where that centre sits."""
    lo = Vector([min(v[i] for v in verts) for i in range(3)])
    hi = Vector([max(v[i] for v in verts) for i in range(3)])
    c = (lo + hi) / 2
    me = bpy.data.meshes.new("MamFx_" + name)
    me.from_pydata([(-(v[0] - c.x), v[2] - c.z, v[1] - c.y) for v in verts], [], faces)
    me.update()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new("MamFx_" + name, me)
    bpy.context.scene.collection.objects.link(ob)
    made.append((name, c, sum(len(f) - 2 for f in faces)))


def two_sided(verts, faces):
    n = len(verts)
    return verts + verts, faces + [tuple(i + n for i in reversed(f)) for f in faces]


def from_bm(name, bm, smooth=True, flip=False, double=False, xf=None):
    """bm built in Blender-kit axes (x forward, y left, z up) unless xf is given; converted to Roblox axes."""
    bm.verts.index_update()
    conv = xf or (lambda p: (-p[1], p[2], -p[0]))       # kit (fwd, left, up) -> Roblox (x right, y up, -z fwd)
    verts = [conv(tuple(v.co)) for v in bm.verts]
    faces = [tuple(v.index for v in (reversed(f.verts) if flip else f.verts)) for f in bm.faces]
    bm.free()
    if double:
        verts, faces = two_sided(verts, faces)
    emit(name, verts, faces, smooth)


def hull(bm_fn, name, grow, smooth=True):
    """Ink outline: the same shape pushed out along its normals, faces flipped (inverted hull)."""
    bm = bm_fn()
    bm.normal_update()
    for v in bm.verts:
        v.co += v.normal * grow
    from_bm(name, bm, smooth, flip=True)


def nz(x, y, s=0.0):
    """Cheap deterministic noise 0..1 for the baked slash edges."""
    return 0.5 + 0.22 * math.sin(7.1 * x + 3.3 * y + s) + 0.16 * math.sin(13.7 * y - 5.2 * x + 2 * s) + 0.1 * math.sin(23.0 * x + 17.0 * y)


# ============================================================ the slash crescent, baked at 4 moments of the swing
A0, A1 = 1.5, -1.5          # sweep angles (kit axes: 0 = forward, + = left); sweeps left -> right


def crescent_bands(r0, r1, head, tail, ink=False, segs=200):
    """The Blender slash shader solved per slice along the arc: in each slice the visible part runs from the
    eaten inner edge out to the rim, and the colour bands are v-intervals (tone falls as v rises), so each
    band is a smooth strip. Returns {band: [(slice index, v_lo, v_hi), ...]}."""
    out = {}
    for i in range(segs + 1):
        u = i / segs
        q = (head - u) / tail
        if not (0.0 <= q < 1.0):
            continue
        thin = min(1.0, max(0.0, q * 0.92 + (nz(u * 3, 0.5) - 0.5) * 0.3))
        if ink:
            out.setdefault("Ink", []).append((i, thin, 1.0))
            continue
        base = q * 0.8 + (nz(u * 5, 1.0, 1.0) - 0.5) * 0.22
        vt = lambda t: 1.0 - (t - base) / 0.38          # noqa: E731 -- tone < t above this v
        cuts = [thin, vt(0.78), vt(0.44), vt(0.2), 1.0]  # B0 | B1 | B2 | B3
        if q < 0.55:
            cuts[3] = min(cuts[3], 0.88)                 # the white rim along the outer edge near the head
        cuts = [min(1.0, max(thin, c)) for c in cuts]
        for k in range(1, 4):
            cuts[k] = max(cuts[k], cuts[k - 1])
        for k in range(4):
            out.setdefault(f"B{k}", []).append((i, cuts[k], cuts[k + 1]))
    return out, segs


def band_mesh(name, rows, segs, r0, r1, z, dx=0.3):
    def pos(i, v):
        u = i / segs
        a = A0 + (A1 - A0) * u
        ri = r1 - (r1 - r0) * (0.04 + 0.96 * math.sin(math.pi * u) ** 0.55)
        r = ri + (r1 - ri) * v
        x, y = math.cos(a) * r + dx, math.sin(a) * r
        return (-y, z, -x)
    by = {i: (lo, hi) for i, lo, hi in rows}
    verts, faces = [], []
    for i in sorted(by):
        if i + 1 not in by:
            continue
        (l0, h0), (l1, h1) = by[i], by[i + 1]
        if h0 - l0 < 1e-4 and h1 - l1 < 1e-4:
            continue
        n = len(verts)
        verts += [pos(i, l0), pos(i + 1, l1), pos(i + 1, h1), pos(i, h0)]
        faces.append((n + 3, n + 2, n + 1, n))
    if not faces:
        return
    emit(name, *two_sided(verts, faces), smooth=False)


SLASH_Y = 1.25              # crescent height above Mammon's feet; centre 0.3 ahead of him
for st, head in enumerate((0.4, 0.75, 1.0, 1.3)):
    bands, segs = crescent_bands(0.95, 2.7, head, 0.62)
    for band in sorted(bands):
        band_mesh(f"SlashS{st}{band}", bands[band], segs, 0.95, 2.7, SLASH_Y + 0.004 * int(band[1]))
    ink, segs = crescent_bands(0.75, 2.7 * 1.07, head - 0.03, 0.7, ink=True)
    band_mesh(f"SlashS{st}Ink", ink["Ink"], segs, 0.75, 2.7 * 1.07, SLASH_Y - 0.03)


# ============================================================ solid pieces (each centred on its own origin)
def lathe(prof, segs=20):
    bm = bmesh.new()
    rings = []
    for r, z in prof:
        rings.append(bm.verts.new((0, 0, z)) if r < 1e-4 else
                     [bm.verts.new((math.cos(k / segs * TAU) * r, math.sin(k / segs * TAU) * r, z)) for k in range(segs)])
    for j in range(len(rings) - 1):
        A, B = rings[j], rings[j + 1]
        for k in range(segs):
            k1 = (k + 1) % segs
            if isinstance(A, list) and isinstance(B, list):
                bm.faces.new((A[k], A[k1], B[k1], B[k]))
            elif isinstance(A, list):
                bm.faces.new((A[k], A[k1], B))
            else:
                bm.faces.new((A, B[k1], B[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


FLASK = [(0.0, 0.0), (0.16, 0.01), (0.25, 0.12), (0.26, 0.24), (0.2, 0.36), (0.085, 0.43), (0.075, 0.56), (0.095, 0.6)]
from_bm("FlaskGlass", lathe(FLASK, 20), double=True)
hull(lambda: lathe(FLASK, 20), "FlaskInk", 0.018)


def ball(r=1.0, sub=2, sx=1.0, sy=1.0, sz=1.0, z=0.0):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=r)
    for v in bm.verts:
        v.co = Vector((v.co.x * sx, v.co.y * sy, v.co.z * sz + z))
    return bm


from_bm("FlaskLiquid", ball(1, 2, 0.24, 0.24, 0.21, 0.21))


def cyl(r, h, segs=16):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=segs, radius1=r, radius2=r, depth=h)
    return bm


from_bm("FlaskCap", cyl(0.1, 0.056), smooth=False)


def lumpy(sub=2, lump=0.22, seed=(1.3, 4.1, 2.2)):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=1.0)
    for v in bm.verts:
        d = v.co.normalized()
        v.co = d * (1 + lump * math.sin(d.x * 3 + seed[0]) * math.sin(d.y * 3 + seed[1]) * math.sin(d.z * 3 + seed[2]))
    return bm


from_bm("Puff", lumpy())                                   # cel puffs: blast, gas cloud, smoke, dust, frost (radius ~1)
hull(lumpy, "PuffInk", 0.05)
from_bm("Glob", lumpy(2, 0.2, (0.4, 2.7, 5.1)))            # the oil glob (stretch it along its flight)
hull(lambda: lumpy(2, 0.2, (0.4, 2.7, 5.1)), "GlobInk", 0.05)
from_bm("Coin", cyl(1.0, 0.16, 20), smooth=False)          # radius 1, lying flat (scale ~0.1-0.16)
hull(lambda: cyl(1.0, 0.16, 20), "CoinInk", 0.06, smooth=False)


def crystal(h=1.0, r=0.2, segs=5):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=segs, radius1=r, radius2=0.0, depth=h)
    for v in bm.verts:
        v.co.z += h / 2
    return bm


from_bm("Crystal", crystal(), smooth=False)                # ice crystal / gold crystal, base at the bottom, 1 tall
hull(crystal, "CrystalInk", 0.012, smooth=False)


def pedestal():
    bm = lumpy(2, 0.25, (2.0, 0.7, 3.3))
    for v in bm.verts:
        v.co = Vector((v.co.x * 1.15, v.co.y * 1.15, max(v.co.z, -0.2) * 0.2))
    return bm


from_bm("Pedestal", pedestal())                            # the gold base under the Q statue (radius ~1.15)
hull(pedestal, "PedestalInk", 0.03)


def puddle(r=1.0, segs=48):
    verts, faces = [(0.0, 0.0, 0.0)], []
    for k in range(segs):
        a = k / segs * TAU
        rr = r * (1 + 0.14 * math.sin(3 * a + 0.8) + 0.07 * math.sin(7 * a + 2.1) + 0.04 * math.sin(11 * a + 4.0))
        verts.append((math.cos(a) * rr, 0.0, -math.sin(a) * rr))
    for k in range(segs):
        faces.append((0, 1 + (k + 1) % segs, 1 + k))
    return verts, faces


v, f = puddle()
emit("Puddle", *two_sided(v, f), smooth=False)             # oil puddle splat (mean radius 1)
v, f = puddle(1.06)
emit("PuddleRim", *two_sided(v, f), smooth=False)          # a slightly bigger copy under it: the violet sheen rim


def flame(w=0.36, h=1.0, s=1.0):
    pts = [(0, 0.0), (w * 0.9, 0.12 * h), (w, 0.35 * h), (w * 0.55, 0.55 * h), (w * 0.75, 0.72 * h), (w * 0.2, 0.82 * h), (0.0, h),
           (-w * 0.3, 0.78 * h), (-w * 0.7, 0.6 * h), (-w * 0.45, 0.45 * h), (-w, 0.3 * h), (-w * 0.85, 0.1 * h)]
    return [(x * s, z * s, 0.0) for x, z in pts]


def flat_poly(name, pts, dz=0.0):
    bm = bmesh.new()
    face = bm.faces.new([bm.verts.new((x, y, z + dz)) for x, y, z in pts])
    bmesh.ops.triangulate(bm, faces=[face])
    bm.verts.index_update()
    verts = [tuple(v.co) for v in bm.verts]
    faces = [tuple(v.index for v in f.verts) for f in bm.faces]
    bm.free()
    emit(name, *two_sided(verts, faces), smooth=False)


# flame tongue cards (stand up +Y, face +Z; turn them to the camera): ink edge, then red -> orange -> yellow core
flat_poly("FlameInk", [(x * 1.3, y * 1.18 - 0.06, z) for x, y, z in flame()], -0.03)
flat_poly("FlameB0", flame())
flat_poly("FlameB1", [(x, y + 0.02, z) for x, y, z in flame(0.36, 1.0, 0.72)], 0.01)
flat_poly("FlameB2", [(x, y + 0.03, z) for x, y, z in flame(0.36, 1.0, 0.42)], 0.02)
flat_poly("Spark", [(0, 0.2, 0), (0.035, 0, 0), (0, -0.2, 0), (-0.035, 0, 0)])        # gold spark diamond
flat_poly("Shard", [(0, 0.3, 0), (0.17, -0.12, 0), (-0.14, -0.18, 0)])                  # gold / ice / glass shard

# ============================================================ export
bpy.ops.export_scene.gltf(filepath=GLB, export_format="GLB", export_yup=True, export_materials="NONE", export_apply=True)

r3 = lambda c: ",".join(f"{x:.3f}".rstrip("0").rstrip(".") if abs(x) > 5e-4 else "0" for x in c)  # noqa: E731
lines = [
    "-- Offsets + colours for MammonToonMeshes.glb (Import 3D into ReplicatedStorage.VfxMeshes, as MamFx_<Name>),",
    "-- exported by ArenaVFX/MammonToon/export_mammon_toon.py from myth_gamedev/vfx/mammon_champion_toon (Blender).",
    "-- See MammonToon/README.md for what each ability does frame by frame, and sheets/ for the reference renders.",
    "-- O = where each mesh's bounding-box centre sits in its model (Roblox axes, -Z forward, studs).",
    "-- SlashS0..S3: the LMB crescent at four moments of the swing (0 starting, 1 half way, 2 full, 3 tail running",
    "--   out), model origin = Mammon's feet; show S0 -> S1 -> S2 -> S3 one frame each, then fade S3. Each stage is",
    "--   B0..B3 (dark gold -> white edge) over its Ink backing. Sweeps left -> right; for the return swing turn",
    "--   the whole slash 180 degrees about the forward axis (it is flat, so that mirrors it).",
    "-- The rest are single templates centred on their own origin (O = their centre in their own frame).",
    "",
    "return {",
    "\tColors = {",
    "\t\tSlash = { {115,82,9}, {255,218,98}, {255,248,216}, {255,255,250} }, -- B0..B3",
    "\t\tSlashInk = {12,8,20}, SlashInkRim = {173,110,226},",
    "\t\tFlame = { {180,75,15}, {255,190,70}, {255,246,215} }, FlameInk = {12,8,14}, -- B0 red-orange, B1 orange, B2 core",
    "\t\tGold = { {180,128,22}, {255,218,98}, {255,248,216} }, Coin = {255,218,98},",
    "\t\tOil = {12,10,18}, OilSheen = { {150,80,196}, {57,173,166}, {245,206,107} },",
    "\t\tPotion = { Explosion = {255,145,100}, Poison = {170,255,150}, Slow = {170,226,255} },",
    "\t\tPoisonPuff = { {16,90,60}, {170,240,180}, {232,255,205} }, FrostPuff = { {160,220,255}, {242,250,255} },",
    "\t\tBlastPuff = { {200,10,25}, {255,145,95}, {255,226,170} }, Ink = {12,8,4},",
    "\t},",
    "\tMeshes = {",
]
for name, c, _ in made:
    lines.append(f"\t\t{name} = {{ O = {{ {r3(c)} }} }},")
lines += ["\t},", "}", ""]
open(LUA, "w", encoding="utf-8", newline="\n").write("\n".join(lines))
print("EXPORTED", GLB, len(made))
for name, c, t in made:
    print(f"  {name:16s} tris {t:6d}  O {r3(c)}")
