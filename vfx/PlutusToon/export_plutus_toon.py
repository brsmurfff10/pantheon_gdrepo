"""Plutus champion (toon kit from myth_gamedev/vfx/plutus_champion_toon) -> meshes for Studio's Import 3D.

    blender -b --factory-startup -P export_plutus_toon.py

Writes ArenaVFX/PlutusToonMeshes.glb (one object per mesh, PlcFx_<Name>, each centred on its own origin, no
materials) and ArenaVFX/PlutusToon/PlutusToonMeshes.lua (each mesh's bounding-box centre O + the colours, sRGB).
Same conventions as export_vfx_meshes.py / MammonToon: built in Roblox axes (x right, y up, -z forward, studs =
Blender metres), turned to Blender (-x, z, y) so the glTF Y-up conversion + Studio's half turn land them back.
Colour bands are separate meshes (B0 darkest .. B3 white-hot); <Name>Ink = inverted-hull outline.

The Blender cleave is a shader (a reveal sweeping along the crescent); Studio can't run it, so it is baked into
geometry at four moments of the swing (CleaveS0..S3), each split into its bands + an ink backing.
Trails, coats, shields, particles: no meshes -- see README.md (Trails, Highlights, ParticleEmitters).
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = r"C:\Users\lucas\ArenaVFX"
GLB = os.path.join(ROOT, "PlutusToonMeshes.glb")
LUA = os.path.join(ROOT, "PlutusToon", "PlutusToonMeshes.lua")
TAU = math.tau
PREFIX = "PlcFx_"

bpy.ops.wm.read_factory_settings(use_empty=True)
made = []   # (name, centre, tris)


def emit(name, verts, faces, smooth=True):
    """verts in Roblox axes; centres the mesh on its own origin and records where that centre sits."""
    lo = Vector([min(v[i] for v in verts) for i in range(3)])
    hi = Vector([max(v[i] for v in verts) for i in range(3)])
    c = (lo + hi) / 2
    me = bpy.data.meshes.new(PREFIX + name)
    me.from_pydata([(-(v[0] - c.x), v[2] - c.z, v[1] - c.y) for v in verts], [], faces)
    me.update()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(PREFIX + name, me)
    bpy.context.scene.collection.objects.link(ob)
    made.append((name, c, sum(len(f) - 2 for f in faces)))


def two_sided(verts, faces):
    n = len(verts)
    return verts + verts, faces + [tuple(i + n for i in reversed(f)) for f in faces]


def from_bm(name, bm, smooth=True, flip=False, double=False):
    """bm built in Blender-kit axes (x forward, y left, z up) -> Roblox (x right, y up, -z forward)."""
    bm.verts.index_update()
    verts = [(-v.co.y, v.co.z, -v.co.x) for v in bm.verts]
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


def solid(name, fn, ink, smooth=False):
    from_bm(name, fn(), smooth)
    hull(fn, name + "Ink", ink, smooth)


def nz(x, y, s=0.0):
    return 0.5 + 0.22 * math.sin(7.1 * x + 3.3 * y + s) + 0.16 * math.sin(13.7 * y - 5.2 * x + 2 * s) + 0.1 * math.sin(23.0 * x + 17.0 * y)


# ============================================================ LMB: the cleave crescent, baked at 4 moments
A0, A1 = 1.5, -1.5          # sweep angles (kit axes: 0 = forward, + = left); sweeps left -> right
R0, R1, TAIL = 0.8, 2.0, 0.62


def crescent_bands(r0, r1, head, tail, ink=False, segs=200):
    """The Blender slash shader solved per slice along the arc (smooth band strips, no stair steps)."""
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
        vt = lambda t: 1.0 - (t - base) / 0.38          # noqa: E731
        cuts = [thin, vt(0.78), vt(0.44), vt(0.2), 1.0]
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
    if faces:
        emit(name, *two_sided(verts, faces), smooth=False)


SLASH_Y = 1.2
for st, head in enumerate((0.4, 0.75, 1.0, 1.3)):
    bands, segs = crescent_bands(R0, R1, head, TAIL)
    for band in sorted(bands):
        band_mesh(f"CleaveS{st}{band}", bands[band], segs, R0, R1, SLASH_Y + 0.004 * int(band[1]))
    ink, segs = crescent_bands(0.6, R1 * 1.07, head - 0.03, 0.7, ink=True)
    band_mesh(f"CleaveS{st}Ink", ink["Ink"], segs, 0.6, R1 * 1.07, SLASH_Y - 0.03)


# ============================================================ solid pieces (kit axes: x forward, y left, z up)
def shard(L, r, segs=6):
    """Crystal shard along +X (forward): long point ahead, short point behind."""
    bm = bmesh.new()
    rot = Matrix.Rotation(math.pi / 2, 4, "Y")
    bmesh.ops.create_cone(bm, cap_ends=False, segments=segs, radius1=r, radius2=0.0, depth=L * 0.65, matrix=rot @ Matrix.Translation((0, 0, L * 0.325)))
    bmesh.ops.create_cone(bm, cap_ends=False, segments=segs, radius1=r, radius2=0.0, depth=L * 0.35,
                          matrix=rot @ Matrix.Translation((0, 0, -L * 0.175)) @ Matrix.Rotation(math.pi, 4, "X"))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def crystal(h=1.0, r=0.2, segs=6):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=segs, radius1=r, radius2=0.0, depth=h, matrix=Matrix.Translation((0, 0, h / 2)))
    return bm


def pillar():
    """One wall pillar: a tall crystal flanked by two leaning side spikes (base at the bottom, 2.5 tall)."""
    bm = crystal(2.5, 0.42, 6)
    for s in (-1, 1):
        sd = crystal(1.4, 0.22, 5)
        v = Vector((0.15, s * 0.45, 1.0)).normalized()
        q = v.to_track_quat("Z", "Y").to_matrix().to_4x4()
        bmesh.ops.transform(sd, matrix=Matrix.Translation((0, s * 0.36, 0)) @ q, verts=sd.verts)
        me = bpy.data.meshes.new("_tmp")
        sd.to_mesh(me)
        sd.free()
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    return bm


def gem(s=1.0):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=8, radius1=0.5 * s, radius2=0.32 * s, depth=0.22 * s, matrix=Matrix.Translation((0, 0, 0.11 * s)))
    bmesh.ops.create_cone(bm, cap_ends=False, segments=8, radius1=0.0, radius2=0.5 * s, depth=0.55 * s, matrix=Matrix.Translation((0, 0, -0.275 * s)))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    return bm


def slab(w=0.6, d=0.48, t=0.14, seed=0):
    rnd = random.Random(seed)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0, matrix=Matrix.Translation((0, 0, t / 2)) @ Matrix.Diagonal((w, d, t, 1.0)))
    for v in bm.verts:
        v.co.x *= rnd.uniform(0.8, 1.15)
        v.co.y *= rnd.uniform(0.8, 1.15)
        if v.co.z > t * 0.5:
            v.co.z += rnd.uniform(-0.03, 0.04)
    return bm


def lumpy(sub=1, lump=0.3, seed=(1.3, 4.1, 2.2)):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=1.0)
    for v in bm.verts:
        d = v.co.normalized()
        v.co = d * (1 + lump * math.sin(d.x * 3 + seed[0]) * math.sin(d.y * 3 + seed[1]) * math.sin(d.z * 3 + seed[2]))
    return bm


def lathe(prof, segs):
    bm = bmesh.new()
    rings = [[bm.verts.new((math.cos(k / segs * TAU) * r, math.sin(k / segs * TAU) * r, z)) for k in range(segs)] for r, z in prof]
    for A, B in zip(rings, rings[1:]):
        for k in range(segs):
            bm.faces.new((A[k], A[(k + 1) % segs], B[(k + 1) % segs], B[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


solid("Shard", lambda: shard(1.25, 0.19), 0.022)                       # RMB shot (points -Z = forward)
from_bm("ShardCore", shard(0.62, 0.085), smooth=False)                 # its white core, 0.3 ahead of the centre
solid("Lance", lambda: shard(2.5, 0.26), 0.022)                        # LMB pierce lance
from_bm("LanceCore", shard(1.5, 0.1), smooth=False)
solid("Crystal", lambda: crystal(1.0, 0.2, 6), 0.012)                  # spike, base at the bottom, 1 tall: scale it
solid("Pillar", pillar, 0.012)                                         # Q wall pillar, 2.5 tall
solid("Gem", lambda: gem(1.0), 0.02)                                   # aura gems / shield chips / pillar hearts
solid("Slab", lambda: slab(seed=1), 0.012)                             # stone slab (burrow, petrify, wall base)
solid("Slab2", lambda: slab(0.72, 0.52, 0.14, seed=2), 0.012)
solid("Rock", lambda: lumpy(), 0.03, smooth=True)                      # tunnel-trail chunk, radius 1 (scale 0.1-0.18)
solid("Band", lambda: lathe([(0.34, 0.0), (0.38, 0.12), (0.34, 0.28)], 6), 0.008)   # petrify band round a body


def flat_poly(name, pts, smooth=False):
    """pts in Roblox axes (y up), a flat card facing +Z; two-sided."""
    bm = bmesh.new()
    face = bm.faces.new([bm.verts.new(p) for p in pts])
    bmesh.ops.triangulate(bm, faces=[face])
    bm.verts.index_update()
    verts = [tuple(v.co) for v in bm.verts]
    faces = [tuple(v.index for v in f.verts) for f in bm.faces]
    bm.free()
    emit(name, *two_sided(verts, faces), smooth)


flat_poly("Spark", [(0, 0.2, 0), (0.035, 0, 0), (0, -0.2, 0), (-0.035, 0, 0)])        # glint / spark diamond, also the stack pips
flat_poly("Chip", [(0, 0.3, 0), (0.17, -0.12, 0), (-0.14, -0.18, 0)])                  # crystal chip (shards that fly off)


def ring(name, r0, r1, y=0.0, segs=96):
    """A flat annulus lying on the ground (Roblox XZ plane), two-sided."""
    verts, faces = [], []
    for k in range(segs):
        a = k / segs * TAU
        verts += [(math.cos(a) * r0, y, math.sin(a) * r0), (math.cos(a) * r1, y, math.sin(a) * r1)]
    for k in range(segs):
        i, j = 2 * k, 2 * ((k + 1) % segs)
        faces.append((i, i + 1, j + 1, j))
    emit(name, *two_sided(verts, faces), smooth=False)


def disc(name, r, y=0.0, segs=96):
    verts = [(0.0, y, 0.0)] + [(math.cos(k / segs * TAU) * r, y, math.sin(k / segs * TAU) * r) for k in range(segs)]
    faces = [(0, 1 + (k + 1) % segs, 1 + k) for k in range(segs)]
    emit(name, *two_sided(verts, faces), smooth=False)


def curtain(name, r, y0, y1, ragged=0.0, seed=0.0, segs=96):
    """A standing ring wall of light from y0 to y1 (ragged top), two-sided."""
    verts, faces = [], []
    for k in range(segs):
        a = k / segs * TAU
        top = y1 + ragged * (0.5 * math.sin(a * 7 + seed) + 0.3 * math.sin(a * 13 + 2 * seed) + 0.2 * math.sin(a * 23))
        verts += [(math.cos(a) * r, y0, math.sin(a) * r), (math.cos(a) * r, max(y0 + 0.02, top), math.sin(a) * r)]
    for k in range(segs):
        i, j = 2 * k, 2 * ((k + 1) % segs)
        faces.append((i, j, j + 1, i + 1))
    emit(name, *two_sided(verts, faces), smooth=False)


ring("Ring", 0.88, 1.0)                                  # shock ring, radius 1 (tween Size out)
ring("PulseRing", 0.975, 1.0)                            # E pulse, radius 1 (tween to 4.5)
RA = 4.5                                                  # E aura radius (studs) -- scale X/Z for another radius
curtain("AuraHem", RA, 0.0, 0.14)
curtain("AuraWall", RA, 0.14, 0.75, 0.08, 1.0)
curtain("AuraCrown", RA, 0.75, 1.35, 0.28, 2.5)
ring("AuraEdge", RA - 0.12, RA + 0.05)
disc("AuraFill", RA)

# ============================================================ export
bpy.ops.export_scene.gltf(filepath=GLB, export_format="GLB", export_yup=True, export_materials="NONE", export_apply=True)


def srgb(c):
    return tuple(round(255 * (12.92 * x if x <= 0.0031308 else 1.055 * x ** (1 / 2.4) - 0.055)) for x in c)


def L(c):
    return "{" + ",".join(str(x) for x in srgb(c)) + "}"


r3 = lambda c: ",".join(f"{x:.3f}".rstrip("0").rstrip(".") if abs(x) > 5e-4 else "0" for x in c)  # noqa: E731
lines = [
    "-- Offsets + colours for PlutusToonMeshes.glb (Import 3D into ReplicatedStorage.VfxMeshes, as PlcFx_<Name>),",
    "-- exported by ArenaVFX/PlutusToon/export_plutus_toon.py from myth_gamedev/vfx/plutus_champion_toon (Blender).",
    "-- See PlutusToon/README.md for every ability beat by beat, and sheets/ for the reference renders.",
    "-- O = where each mesh's bounding-box centre sits in its model (Roblox axes, -Z forward, studs).",
    "-- CleaveS0..S3: the LMB crescent at four moments of the swing (model origin = Plutus' feet, 0.3 ahead); show",
    "--   S0 -> S1 -> S2 -> S3 one frame each, then fade S3. Each stage = B0..B3 (sapphire -> white edge) over Ink.",
    "-- Everything else is a template centred on its own origin. Colours are sRGB 0-255; 'Neon' = glows.",
    "",
    "return {",
    "\tColors = {",
    f"\t\tCleave = {{ {L((0.04, 0.1, 0.4))}, {L((0.15, 0.55, 0.95))}, {L((0.6, 0.95, 1.0))}, {L((1, 1, 1))} }}, -- B0..B3 (B3 Neon)",
    f"\t\tCleaveEcho = {{ {L((0.12, 0.03, 0.3))}, {L((0.42, 0.16, 0.85))}, {L((0.78, 0.6, 1.0))}, {L((1, 1, 1))} }}, -- the violet echo: CleaveS* at 0.82 scale",
    f"\t\tCleaveInk = {L((0.025, 0.012, 0.05))}, CleaveInkRim = {L((0.45, 0.2, 0.8))},",
    f"\t\tCrystal = {{ {L((0.02, 0.1, 0.32))}, {L((0.1, 0.58, 1.0))}, {L((0.88, 1.0, 1.0))} }}, -- dark, main, light (SmoothPlastic + a Neon core)",
    f"\t\tCrystalViolet = {{ {L((0.07, 0.02, 0.24))}, {L((0.42, 0.2, 0.95))}, {L((0.88, 0.8, 1.0))} }},",
    f"\t\tCore = {L((0.88, 0.98, 1.0))}, Ink = {L((0.012, 0.01, 0.02))},",
    f"\t\tStone = {{ {L((0.07, 0.065, 0.07))}, {L((0.3, 0.28, 0.27))}, {L((0.6, 0.57, 0.54))} }},",
    f"\t\tGems = {{ Ruby = {L((0.95, 0.08, 0.2))}, Emerald = {L((0.1, 0.85, 0.35))}, Sapphire = {L((0.15, 0.3, 1.0))}, Topaz = {L((1.0, 0.7, 0.1))} }},",
    f"\t\tTrail = {{ {L((0.08, 0.25, 0.75))}, {L((0.25, 0.8, 1.0))}, {L((1, 1, 1))} }}, -- tail -> head",
    f"\t\tTrailViolet = {{ {L((0.2, 0.05, 0.5))}, {L((0.55, 0.25, 1.0))}, {L((0.92, 0.85, 1.0))} }},",
    f"\t\tFlash = {L((0.45, 0.9, 1.0))}, Ring = {L((0.6, 0.95, 1.0))}, RingPale = {L((0.85, 0.97, 1.0))},",
    f"\t\tAura = {{ Hem = {L((0.8, 1.0, 0.45))}, Wall = {L((0.55, 0.12, 0.8))}, Crown = {L((0.4, 0.08, 0.6))}, Edge = {L((0.75, 1.0, 0.4))}, Fill = {L((0.4, 0.08, 0.6))}, Pulse = {L((0.8, 1.0, 0.45))} }},",
    f"\t\tAuraTransparency = {{ Hem = 0.1, Wall = 0.76, Crown = 0.86, Edge = 0.15, Fill = 0.95, Pulse = 0.3 }},",
    f"\t\tShieldCoat = {L((0.55, 0.92, 1.0))}, StunCoat = {L((0.45, 0.85, 1.0))}, HexCoat = {L((0.6, 0.18, 0.95))}, HexGlowPlutus = {L((0.6, 1.0, 0.35))},",
    f"\t\tHexMote = {L((0.7, 1.0, 0.3))}, HexMoteDeep = {L((0.6, 0.15, 0.85))},",
    "\t},",
    "\tMeshes = {",
]
for name, c, _ in made:
    lines.append(f"\t\t{name} = {{ O = {{ {r3(c)} }} }},")
lines += ["\t},", "}", ""]
os.makedirs(os.path.dirname(LUA), exist_ok=True)
open(LUA, "w", encoding="utf-8", newline="\n").write("\n".join(lines))
print("EXPORTED", GLB, len(made), "meshes,", sum(t for *_, t in made), "tris")
for name, c, t in made:
    print(f"  {name:16s} tris {t:6d}  O {r3(c)}")
