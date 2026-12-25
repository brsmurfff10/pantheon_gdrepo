# REFERENCE COPY from myth_gamedev (read-only source). Not run by the Flora kit; paths repointed into flora_roblox.
"""Grass kit: ten toon grass-patch designs (GRS), same card style as the leaf-card trees, clumps swaying in wind.

The trees_toon helpers (leaf_mat, blob, lathe, frond, tube, make, drift...) are exec'd with the prefix renamed.

  blender -b --factory-startup -P scripts/build.py          (saves grass_toon.blend)
  blender -b --factory-startup -P scripts/build.py -- low   (game-ready low-poly copy: grass_toon_low.blend:
                                                             3-segment blades, 3-sided stems, 8-point clover,
                                                             lighter lavender spikes and moss mats; same RNG draws)
  blender -b grass_toon.blend -P scripts/render_sheets.py -- <out_dir> [tile] [frame]

The soil / turf discs are presentation only and live in GRS_DisplayGround (hidden); the plants,
puddle, moss mats and stones stay with their patch.
Blades are tapered, curved cards with UVs (u root -> tip): the band ramp runs dark at the root to light at the tip,
with a per-blade tone shift. Each clump is its own object rotating on its base, phased by position (a wind wave).
  01 MEADOW       short dense tufts on soil
  02 TALL GRASS   long arching blades with seed tips
  03 CLOVER       low trefoil leaves, white clover heads
  04 WILDFLOWERS  meadow grass with mixed five-petal flowers
  05 FERNS        arching fronds in clumps
  06 REEDS        tall straight reeds and cattails round a puddle
  07 SAVANNA      sparse dry yellow tufts on sand
  08 MOSS         low moss mats, tiny blades, pebbles
  09 DANDELIONS   leaf rosettes, yellow heads, white seed puffs, drifting seeds
  10 LAVENDER     grey-green bushes with purple spikes, a few motes
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Euler, Vector

KIT1 = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\trees_toon_build.py"
NAMES3 = ["Meadow", "TallGrass", "Clover", "Wildflowers", "Ferns", "Reeds", "Savanna", "Moss", "Dandelions", "Lavender"]
TITLES3 = ["01 MEADOW", "02 TALL GRASS", "03 CLOVER", "04 WILDFLOWERS", "05 FERNS", "06 REEDS", "07 SAVANNA", "08 MOSS",
           "09 DANDELIONS", "10 LAVENDER"]
_k = open(KIT1, encoding="utf-8").read()
_k = _k[:_k.index("# ================================================================== the 20 trees")]
_a = _k.index("NAMES = [")
_b = _k.index("TITLES = [")
_k = _k[:_a] + f"NAMES = {NAMES3!r}\n" + _k[_b:]
_k = _k.replace('CUR = [COLL["Oak"]]', 'CUR = [COLL["Meadow"]]')
_k = _k.replace('"TRE_', '"GRS_').replace('f"TRE_', 'f"GRS_')
exec(compile(_k, KIT1, "exec"), globals())       # noqa: S102
HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
LOW = "low" in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
OUT_BLEND = os.path.join(HERE, "grass_toon_low.blend" if LOW else "grass_toon.blend")
BLADE_SEGS = 3 if LOW else 4
SX, SY = 9.0, 9.5
ORIGINS = [Vector(((i % 5) * SX, -(i // 5) * SY, 0)) for i in range(10)]
GRID_CENTER = Vector((2 * SX, -5.5, 0))
WIND = []


# ================================================================== materials
def blade_mat(name, cols, shift=0.24, tipw=0.55):
    """Blade: cel light + root->tip gradient (UVMap u) + per-blade shift (BladeRnd), 4 hard bands."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    M = _M(nt)
    uv = nt.nodes.new("ShaderNodeUVMap")
    uv.uv_map = "UVMap"
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv.outputs["UV"], sep.inputs[0])
    rn = nt.nodes.new("ShaderNodeUVMap")
    rn.uv_map = "BladeRnd"
    sr = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(rn.outputs["UV"], sr.inputs[0])
    t = M("MULTIPLY", tn.cel_tone(nt, facing_weight=0.25, light_weight=0.55, bias=-0.12), 0.6)
    t = M("ADD", t, M("MULTIPLY", sep.outputs["X"], tipw))
    t = M("ADD", t, M("MULTIPLY", M("SUBTRACT", sr.outputs["X"], 0.5), shift))
    tn.finish(nt, ramp_n(nt, t, [(0.0, cols[0]), (0.3, cols[1]), (0.55, cols[2]), (0.8, cols[3])]), 1.0, 1.0)
    return mat


def solid(name, cols, hot=0.0):
    return leaf_mat(name, cols, 0.12, 2.0, hot)


G_MEADOW = [(0.03, 0.12, 0.04), (0.1, 0.32, 0.08), (0.28, 0.56, 0.14), (0.62, 0.84, 0.3)]
G_SPRING = [(0.06, 0.18, 0.04), (0.2, 0.44, 0.08), (0.46, 0.72, 0.16), (0.82, 0.94, 0.42)]
G_DRY = [(0.22, 0.14, 0.04), (0.5, 0.38, 0.1), (0.76, 0.62, 0.24), (0.95, 0.88, 0.54)]
G_DEEP = [(0.02, 0.09, 0.05), (0.06, 0.22, 0.1), (0.15, 0.4, 0.16), (0.42, 0.64, 0.28)]
G_SAGE = [(0.08, 0.13, 0.1), (0.24, 0.34, 0.26), (0.46, 0.56, 0.44), (0.74, 0.8, 0.68)]
G_MOSS = [(0.05, 0.12, 0.03), (0.16, 0.3, 0.06), (0.34, 0.5, 0.1), (0.62, 0.74, 0.26)]
SOIL = solid("GRS_Soil", [(0.05, 0.03, 0.02), (0.1, 0.065, 0.04), (0.16, 0.105, 0.065), (0.24, 0.17, 0.11)])
SAND = solid("GRS_Sand", [(0.36, 0.28, 0.16), (0.58, 0.48, 0.3), (0.76, 0.66, 0.44), (0.92, 0.85, 0.64)])
TURF = solid("GRS_Turf", [(0.04, 0.1, 0.04), (0.08, 0.2, 0.07), (0.14, 0.3, 0.1), (0.22, 0.4, 0.14)])
WATER = leaf_mat("GRS_Water", [(0.04, 0.12, 0.2), (0.08, 0.24, 0.36), (0.2, 0.44, 0.58), (0.7, 0.88, 0.95)], 0.3, 1.5, 0.3)


# ================================================================== geometry
def _uvl(bm):
    return (bm.loops.layers.uv.get("UVMap") or bm.loops.layers.uv.new("UVMap"),
            bm.loops.layers.uv.get("BladeRnd") or bm.loops.layers.uv.new("BladeRnd"))


def blade(bm, base, az, h, w, bend, segs=4, lean=0.0):
    """Tapered curved card: root at base, curling toward az; UV u 0 root -> 1 tip."""
    uv, rn = _uvl(bm)
    d = V3(math.cos(az), math.sin(az), 0)
    side = V3(-math.sin(az), math.cos(az), 0)
    hr = math.sin(base.x * 12.9898 + base.y * 78.233 + h * 37.7) * 43758.5453
    hr -= math.floor(hr)
    rows = []
    for i in range(segs + 1):
        t = i / segs
        p = base + V3(0, 0, h * t * (1 - 0.35 * bend * t)) + d * (bend * h * t * t + lean * h * t)
        if i < segs:
            ww = w * (1 - t) ** 0.8 * 0.5
            rows.append([(bm.verts.new(p - side * ww), (t, 0.0)), (bm.verts.new(p + side * ww), (t, 1.0))])
        else:
            rows.append([(bm.verts.new(p), (1.0, 0.5))])
    for i in range(segs):
        a, b = rows[i], rows[i + 1]
        vs = [a[0], a[1], b[1], b[0]] if len(b) == 2 else [a[0], a[1], b[0]]
        f = bm.faces.new([x[0] for x in vs])
        for lp, (_, q) in zip(f.loops, vs):
            lp[uv].uv = q
            lp[rn].uv = (hr, 0.0)


def tuft(bm, c, n, h, w, spread, bend, lean=0.3):
    for _ in range(n):
        az = ru(0, TAU)
        r = ru(0, spread)
        base = c + V3(math.cos(az) * r, math.sin(az) * r, 0)
        blade(bm, base, az + ru(-0.6, 0.6), ru(*h), w * ru(0.8, 1.2), bend * ru(0.6, 1.4), BLADE_SEGS, lean * r / max(spread, 0.01))


def disc(o, r, mat, z=0.02, n=40, jag=0.1, name="Ground"):
    bm = bmesh.new()
    c = bm.verts.new(V3(0, 0, z))
    ph = ru(0, 9)
    rim = []
    for k in range(n):
        a = k / n * TAU
        rr = r * (1 + jag * mnoise.noise(V3(math.cos(a) * 1.7 + ph, math.sin(a) * 1.7, 0)) * 2)
        rim.append(bm.verts.new(V3(math.cos(a) * rr, math.sin(a) * rr, z)))
    for k in range(n):
        bm.faces.new((c, rim[k], rim[(k + 1) % n]))
    ob = make(name, bm, mat, 0.0, False, False, o)
    if name in ("Ground", "Turf"):          # showcase base only: the user has their own ground
        CUR[0].objects.unlink(ob)
        display_ground().objects.link(ob)
    return ob


def display_ground():
    """GRS_DisplayGround: the soil / turf discs under each patch, kept for presentation, hidden by default."""
    c = bpy.data.collections.get("GRS_DisplayGround")
    if not c:
        c = bpy.data.collections.new("GRS_DisplayGround")
        scene.collection.children.link(c)
        c.hide_viewport = True
        c.hide_render = True
    return c


def scatter(r, n, rmin=0.0):
    out = []
    while len(out) < n:
        p = V3(ru(-r, r), ru(-r, r), 0)
        if rmin <= p.length <= r:
            out.append(p)
    return out


def clump_obj(o, name, c, bm, mat, sway=3.0):
    """bm built around the local origin; the object sits at o + c and rocks on its base."""
    ob = make(name, bm, mat, 0.0, False, False, o + c)
    WIND.append((ob, sway, (o + c).x * 0.7 + (o + c).y * 0.3))
    return ob


def petal_ring(bm, c, r, n, tilt=0.5):
    """Flower head: n oval petals round c, opening toward the camera."""
    nrm = (V3(0, 0, 1) + toward_cam * tilt).normalized()
    a = nrm.cross(V3(1, 0, 0)).normalized()
    b = nrm.cross(a)
    a0 = ru(0, TAU)
    for k in range(n):
        q = a0 + k * TAU / n
        dirv = a * math.cos(q) + b * math.sin(q)
        side = nrm.cross(dirv)
        pts = [c + dirv * r * 0.15, c + dirv * r * 0.55 + side * r * 0.26, c + dirv * r * 1.0 + nrm * r * 0.08,
               c + dirv * r * 0.55 - side * r * 0.26]
        bm.faces.new([bm.verts.new(p) for p in pts])


def heart(bm, c, L, nrm, rot):
    a = nrm.cross(V3(0, 0, 1) if abs(nrm.z) < 0.9 else V3(1, 0, 0)).normalized()
    b = nrm.cross(a)
    t = a * math.cos(rot) + b * math.sin(rot)
    s = nrm.cross(t)
    pts = []
    nh = 8 if LOW else 14
    for k in range(nh):
        q = k / nh * TAU
        x = 16 * math.sin(q) ** 3
        y = 13 * math.cos(q) - 5 * math.cos(2 * q) - 2 * math.cos(3 * q) - math.cos(4 * q)
        pts.append(c + s * x * L / 34 + t * (y + 6) * L / 30)
    bm.faces.new([bm.verts.new(p) for p in pts])


def stem(bm, base, top, r=0.012):
    mid = base.lerp(top, 0.5) + V3(ru(-0.04, 0.04), ru(-0.04, 0.04), 0)
    if LOW:
        tube(bm, [base, mid, top], [r] * 3, 3, 0.0, cap=False)
    else:
        tube(bm, catmull([base, mid, top], 3), [r] * 7, 4, 0.0, cap=False)


# ================================================================== the ten
def p_meadow(o):
    disc(o, 2.9, SOIL)
    disc(o, 2.6, TURF, 0.03, name="Turf")
    mat = blade_mat("GRS_MeadowBlade", G_MEADOW)
    for i, c in enumerate(scatter(2.45, 72)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), random.randint(10, 16), (0.28, 0.55), 0.07, 0.24, 0.35)
        clump_obj(o, f"Tuft{i}", c, bm, mat)
    stones(o, 3, 1.5, 2.6, (0.12, 0.25))


def p_tall(o):
    disc(o, 2.9, SOIL)
    disc(o, 2.5, TURF, 0.03, name="Turf")
    mat = blade_mat("GRS_TallBlade", G_SPRING)
    seed = solid("GRS_TallSeed", G_DRY)
    for i, c in enumerate(scatter(2.3, 30)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), random.randint(9, 14), (0.8, 1.5), 0.08, 0.25, 0.6)
        clump_obj(o, f"Tall{i}", c, bm, mat, 5.0)
        if i % 2 == 0:
            sb = bmesh.new()
            for _ in range(2):
                az = ru(0, TAU)
                top = V3(math.cos(az) * 0.2, math.sin(az) * 0.2, ru(1.2, 1.6))
                stem(sb, V3(0, 0, 0), top, 0.01)
                lathe(sb, top, [(0.005, -0.02), (0.035, 0.06), (0.03, 0.2), (0.005, 0.3)], 6)
            clump_obj(o, f"Seed{i}", c, sb, seed, 5.0)


def p_clover(o):
    disc(o, 2.9, SOIL)
    disc(o, 2.6, TURF, 0.03, name="Turf")
    leaf = solid("GRS_CloverLeaf", G_MEADOW)
    head = solid("GRS_CloverHead", [(0.55, 0.5, 0.55), (0.82, 0.78, 0.82), (0.96, 0.94, 0.95), (1, 1, 1)])
    stalk = solid("GRS_CloverStalk", G_DEEP)
    blades = blade_mat("GRS_CloverBlade", G_MEADOW)
    for i, c in enumerate(scatter(2.4, 26)):
        bm = bmesh.new()
        sb = bmesh.new()
        for _ in range(random.randint(6, 10)):
            p = V3(ru(-0.3, 0.3), ru(-0.3, 0.3), ru(0.1, 0.22))
            stem(sb, V3(p.x, p.y, 0), p, 0.008)
            nrm = (V3(0, 0, 1) + toward_cam * 0.4 + V3(ru(-0.3, 0.3), ru(-0.3, 0.3), 0)).normalized()
            r0 = ru(0, TAU)
            for k in range(3):
                heart(bm, p, 0.13, nrm, r0 + k * TAU / 3)
        clump_obj(o, f"Clover{i}", c, bm, leaf, 1.5)
        clump_obj(o, f"CloverStem{i}", c, sb, stalk, 1.5)
        if i % 3 == 0:
            hb, s2 = bmesh.new(), bmesh.new()
            top = V3(ru(-0.2, 0.2), ru(-0.2, 0.2), ru(0.3, 0.4))
            stem(s2, V3(top.x, top.y, 0), top, 0.008)
            blob(hb, top, 0.06, (1, 1, 1.1), 0.25, 1, 2)
            clump_obj(o, f"CloverHead{i}", c, hb, head, 1.5)
            clump_obj(o, f"CloverHeadStem{i}", c, s2, stalk, 1.5)
    for i, c in enumerate(scatter(2.5, 14)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), 6, (0.18, 0.32), 0.05, 0.12, 0.3)
        clump_obj(o, f"Blades{i}", c, bm, blades)


def p_wild(o):
    disc(o, 2.9, SOIL)
    disc(o, 2.6, TURF, 0.03, name="Turf")
    mat = blade_mat("GRS_WildBlade", G_MEADOW)
    stalk = solid("GRS_WildStalk", G_DEEP)
    eye = solid("GRS_WildEye", [(0.5, 0.3, 0.02), (0.85, 0.6, 0.05), (1.0, 0.82, 0.2), (1, 0.95, 0.6)])
    petals = [solid("GRS_PetalYellow", [(0.6, 0.42, 0.02), (0.95, 0.75, 0.08), (1.0, 0.9, 0.3), (1, 1, 0.75)]),
              solid("GRS_PetalWhite", [(0.6, 0.6, 0.66), (0.85, 0.85, 0.9), (0.97, 0.97, 1.0), (1, 1, 1)]),
              solid("GRS_PetalPink", [(0.55, 0.15, 0.32), (0.88, 0.42, 0.6), (1.0, 0.68, 0.82), (1, 0.92, 0.96)]),
              solid("GRS_PetalBlue", [(0.12, 0.16, 0.45), (0.3, 0.42, 0.85), (0.56, 0.68, 1.0), (0.88, 0.92, 1.0)])]
    for i, c in enumerate(scatter(2.4, 36)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), random.randint(8, 13), (0.3, 0.6), 0.07, 0.22, 0.4)
        clump_obj(o, f"Tuft{i}", c, bm, mat)
    for i, c in enumerate(scatter(2.3, 30)):
        top = V3(ru(-0.1, 0.1), ru(-0.1, 0.1), ru(0.45, 0.8))
        sb, pb, eb = bmesh.new(), bmesh.new(), bmesh.new()
        stem(sb, V3(0, 0, 0), top)
        petal_ring(pb, top, ru(0.1, 0.15), random.choice((5, 5, 6)))
        blob(eb, top + toward_cam * 0.01, 0.04, (1, 1, 0.6), 0.1, 1, 1)
        clump_obj(o, f"FlowerStem{i}", c, sb, stalk, 4.0)
        clump_obj(o, f"Flower{i}", c, pb, petals[i % 4], 4.0)
        clump_obj(o, f"FlowerEye{i}", c, eb, eye, 4.0)


def p_ferns(o):
    disc(o, 2.9, SOIL)
    disc(o, 2.5, TURF, 0.03, name="Turf")
    fern = leaf_mat("GRS_Fern", G_DEEP, 0.2, 3.0)
    for i, c in enumerate([V3(0, 0, 0)] + [V3(math.cos(a) * 1.5, math.sin(a) * 1.5, 0) for a in (0.3, 1.6, 2.9, 4.2, 5.4)]):
        s = 1.0 if i == 0 else ru(0.6, 0.85)
        for k in range(random.randint(7, 10)):
            bm = bmesh.new()
            az = k * TAU / 8 + ru(-0.25, 0.25)
            L = ru(1.0, 1.4) * s
            lift = ru(0.9, 1.3)
            dh = V3(math.cos(az), math.sin(az), 0)
            spine = [dh * (q * L) + V3(0, 0, L * lift * q - L * 1.0 * q * q) for q in (j / 15 for j in range(16))]
            frond(bm, spine, 0.2 * s)
            clump_obj(o, f"Frond{i}_{k}", c, bm, fern, 3.0)
    stones(o, 4, 1.8, 2.7, (0.15, 0.3))


def p_reeds(o):
    disc(o, 2.9, SOIL)
    disc(o, 1.3, WATER, 0.035, 28, 0.15, "Puddle")
    mat = blade_mat("GRS_ReedBlade", G_MEADOW, 0.2, 0.45)
    cat = solid("GRS_Cattail", [(0.08, 0.04, 0.02), (0.22, 0.12, 0.05), (0.38, 0.22, 0.1), (0.55, 0.38, 0.2)])
    stalk = solid("GRS_ReedStalk", G_MEADOW)
    for i, c in enumerate(scatter(2.6, 26, 1.3)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), random.randint(7, 11), (1.0, 1.9), 0.06, 0.18, 0.15, 0.1)
        clump_obj(o, f"Reeds{i}", c, bm, mat, 3.5)
        if i % 2 == 0:
            sb, cb = bmesh.new(), bmesh.new()
            for _ in range(random.randint(1, 3)):
                top = V3(ru(-0.15, 0.15), ru(-0.15, 0.15), ru(1.5, 2.1))
                stem(sb, V3(0, 0, 0), top + V3(0, 0, 0.25), 0.013)
                lathe(cb, top - V3(0, 0, 0.3), [(0.01, 0.0), (0.06, 0.04), (0.065, 0.3), (0.05, 0.38), (0.01, 0.4)], 8)
            clump_obj(o, f"CatStem{i}", c, sb, stalk, 3.5)
            clump_obj(o, f"Cattail{i}", c, cb, cat, 3.5)
    stones(o, 4, 1.4, 2.5, (0.12, 0.26))


def p_savanna(o):
    disc(o, 2.9, SAND)
    mat = blade_mat("GRS_SavannaBlade", G_DRY, 0.3)
    for i, c in enumerate(scatter(2.4, 16)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), random.randint(14, 22), (0.4, 0.95), 0.06, 0.18, 0.55, 0.45)
        clump_obj(o, f"Tuft{i}", c, bm, mat, 3.0)
    stones(o, 6, 0.6, 2.6, (0.12, 0.3))


def p_moss(o):
    disc(o, 2.9, SOIL)
    moss = leaf_mat("GRS_MossMat", G_MOSS, 0.18, 3.0)
    mat = blade_mat("GRS_MossBlade", G_MOSS, 0.3, 0.5)
    bm = bmesh.new()
    for c in scatter(2.2, 9):
        blob(bm, c, ru(0.45, 0.8), (1.3, 1.1, 0.16), 0.3, 0.2, 2 if LOW else 3)
    make("MossMats", bm, moss, 0.025, True, False, o)
    for i, c in enumerate(scatter(2.3, 40)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0.04), random.randint(8, 12), (0.07, 0.16), 0.04, 0.14, 0.3)
        clump_obj(o, f"Sprig{i}", c, bm, mat, 1.0)
    stones(o, 10, 0.4, 2.7, (0.1, 0.3))


def p_dandelion(o):
    disc(o, 2.9, SOIL)
    disc(o, 2.6, TURF, 0.03, name="Turf")
    mat = blade_mat("GRS_DandBlade", G_MEADOW)
    rosette = leaf_mat("GRS_DandLeaf", G_SPRING, 0.2, 3.0)
    stalk = solid("GRS_DandStalk", G_SPRING)
    yellow = solid("GRS_DandHead", [(0.7, 0.4, 0.02), (0.98, 0.72, 0.06), (1.0, 0.88, 0.25), (1, 0.98, 0.7)], 0.3)
    puff = solid("GRS_DandPuff", [(0.62, 0.62, 0.62), (0.84, 0.84, 0.84), (0.96, 0.96, 0.96), (1, 1, 1)])
    seed = glow("GRS_DandSeed", (0.95, 0.95, 0.92), 1.4, 1.0)
    for i, c in enumerate(scatter(2.4, 26)):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), random.randint(8, 12), (0.25, 0.45), 0.06, 0.2, 0.35)
        clump_obj(o, f"Tuft{i}", c, bm, mat)
    for i, c in enumerate(scatter(2.2, 14)):
        rb = bmesh.new()
        for k in range(random.randint(6, 9)):
            az = k * TAU / 8 + ru(-0.2, 0.2)
            d = V3(math.cos(az), math.sin(az), 0)
            L = ru(0.3, 0.45)
            pts = [d * L * q + V3(0, 0, 0.05 + 0.12 * q * (1 - q)) for q in (j / 6 for j in range(7))]
            frond(rb, pts, 0.05)
        make(f"Rosette{i}", rb, rosette, 0.0, False, False, o + c)
        top = V3(ru(-0.05, 0.05), ru(-0.05, 0.05), ru(0.4, 0.65))
        sb, hb = bmesh.new(), bmesh.new()
        stem(sb, V3(0, 0, 0), top, 0.012)
        if i % 3 == 2:
            blob(hb, top, 0.11, (1, 1, 1), 0.12, 1, 2)
            clump_obj(o, f"Puff{i}", c, hb, puff, 3.0)
        else:
            petal_ring(hb, top, 0.08, 14)
            petal_ring(hb, top + toward_cam * 0.01, 0.05, 10)
            clump_obj(o, f"Head{i}", c, hb, yellow, 3.0)
        clump_obj(o, f"Stalk{i}", c, sb, stalk, 3.0)
    drift("Seed", o, 14, lambda: card_bm(0.025, 0.025), seed, lambda: V3(ru(-2, 2), ru(-2, 2), ru(0.5, 1.0)), 120,
          V3(0.6, 0.2, 0.35), 0.5, 2.0, 1.0, True)


def p_lavender(o):
    disc(o, 2.9, SOIL)
    mat = blade_mat("GRS_LavBlade", G_SAGE, 0.2)
    spike = solid("GRS_LavSpike", [(0.2, 0.08, 0.36), (0.42, 0.24, 0.7), (0.66, 0.5, 0.92), (0.92, 0.84, 1.0)], 0.3)
    stalk = solid("GRS_LavStalk", G_SAGE)
    mote = glow("GRS_LavMote", (0.95, 0.9, 1.0), 2.4, 1.0)
    for i, c in enumerate([V3(math.cos(a) * r, math.sin(a) * r, 0) for a, r in [(k * TAU / 7 + 0.3, 1.75) for k in range(7)] + [(0.0, 0.0), (2.0, 0.85), (4.2, 0.85)]]):
        bm = bmesh.new()
        tuft(bm, V3(0, 0, 0), 46, (0.35, 0.6), 0.045, 0.42, 0.15, 0.6)
        clump_obj(o, f"Bush{i}", c, bm, mat, 2.0)
        sb, kb = bmesh.new(), bmesh.new()
        for _ in range(random.randint(12, 18)):
            az, r = ru(0, TAU), ru(0, 0.4)
            top = V3(math.cos(az) * r * 1.6, math.sin(az) * r * 1.6, ru(0.7, 1.0))
            stem(sb, V3(math.cos(az) * r * 0.5, math.sin(az) * r * 0.5, 0), top - V3(0, 0, 0.15), 0.008)
            prof = [(max(0.006, 0.045 * (1 - q) ** 0.4 * (1 + 0.3 * math.sin(q * 24))), q * 0.3) for q in ((j / 4 for j in range(5)) if LOW else (j / 12 for j in range(13)))]
            lathe(kb, top - V3(0, 0, 0.18), prof, 3 if LOW else 6)
        clump_obj(o, f"Stalks{i}", c, sb, stalk, 3.0)
        clump_obj(o, f"Spikes{i}", c, kb, spike, 3.0)
    drift("Mote", o, 10, lambda: card_bm(0.03, 0.03), mote, lambda: V3(ru(-2, 2), ru(-2, 2), ru(0.6, 1.4)), 120,
          V3(0.2, 0.1, 0.25), 0.8, 2.0, 1.0, True)


BUILDERS = [p_meadow, p_tall, p_clover, p_wild, p_ferns, p_reeds, p_savanna, p_moss, p_dandelion, p_lavender]

# ================================================================== build
for i, (nm, fn) in enumerate(zip(NAMES3, BUILDERS)):
    random.seed(500 + i)
    o = ORIGINS[i]
    CUR[0] = COLL[nm]
    PRE[0] = f"GRS_{nm}_"
    WIND.clear()
    fn(o)
    for ob, sway, ph in WIND:
        amp = math.radians(sway)
        for f in range(1, 122, 15):
            t = (f - 1) / 120 * TAU * 2
            tn.key(ob, f, rot=(math.sin(t - ph) * amp * 0.4, math.sin(t - ph) * amp, 0))
        tn.make_cyclic(ob)
    cu = bpy.data.curves.new(f"GRS_{nm}_Label", "FONT")
    cu.body = TITLES3[i]
    cu.size = 0.55
    cu.align_x = "CENTER"
    cu.extrude = 0.02
    lb = bpy.data.objects.new(f"GRS_{nm}_Label", cu)
    COLL[nm].objects.link(lb)
    lb.data.materials.append(M_LABEL_T)
    lb.location = o + V3(0, -3.7, 0.05)
    lb.rotation_euler = cam_rot
    print("PATCH", nm, flush=True)

# ================================================================== stage
CUR[0] = COLL["Stage"]
cam_data = bpy.data.cameras.new("GRS_Cam")
cam = bpy.data.objects.new("GRS_Cam", cam_data)
COLL["Stage"].objects.link(cam)
cam_data.type = "ORTHO"
cam_data.ortho_scale = 48.0
cam_data.clip_end = 400
cam.location = GRID_CENTER + toward_cam * 120
cam.rotation_euler = cam_rot
scene.camera = cam
ld = bpy.data.lights.new("GRS_Sun", "SUN")
ld.energy = 2.6
sun = bpy.data.objects.new("GRS_Sun", ld)
sun.rotation_euler = Vector((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
COLL["Stage"].objects.link(sun)
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=100)
me = bpy.data.meshes.new("GRS_Ground")
bm.to_mesh(me)
bm.free()
ground = bpy.data.objects.new("GRS_Ground", me)
COLL["Stage"].objects.link(ground)
ground.location = GRID_CENTER
ground.data.materials.append(tn.flat_material("GRS_GroundMat", (0.1, 0.1, 0.11)))
world = scene.world or bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
bg = next((n for n in world.node_tree.nodes if n.type == "BACKGROUND"), None)
if bg:
    bg.inputs["Color"].default_value = (0.03, 0.03, 0.035, 1)
scene.render.engine = "BLENDER_EEVEE"
scene.view_settings.view_transform = "Standard"
scene.view_settings.look = "None"
scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
scene.render.fps = FPS
scene.frame_start, scene.frame_end = 1, END
scene.sync_mode = "NONE"
try:
    tn.setup_bloom(scene, "GRS_Bloom", threshold=1.3, strength=0.4)
except Exception:  # noqa: BLE001
    pass
scene.frame_set(1)
os.makedirs(HERE, exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("RESULT grass:", sum(len(c.objects) for c in COLL.values()), "objects")
