# REFERENCE COPY from myth_gamedev (read-only source). Not run by the Flora kit; paths repointed into flora_roblox.
"""Tree kit: 20 stylized toon trees (TRE), one per collection on a 5 x 4 grid, swaying in wind.

The Mammon boss build (vfx/mammon_toon) supplies the toon language (ramp_n, flat/glow, ink);
its helper section is exec'd here with the prefix renamed to TRE_.

  blender -b --factory-startup -P scripts/build.py          (saves trees_toon.blend)
  blender -b trees_toon.blend -P scripts/render_sheets.py -- <out_dir> [tile]

120-frame loop at 30 fps: every tree sways on its root; petals, leaves, snow, coins, embers,
spores and motes drift on looping paths.
  Row 1  Oak, Pine, Birch, Willow, Palm
  Row 2  Sakura, Maple, Baobab, Cypress, Deadwood
  Row 3  Olive, CliffPine, Acacia, Mushroom, Crystal
  Row 4  Gilded, Hellfire, Frost, Wisteria, WorldTree
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Euler, Vector
from mathutils import noise as mnoise

HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
BOSS = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\trees_toon_build.py"
NAMES = ["Oak", "Pine", "Birch", "Willow", "Palm", "Sakura", "Maple", "Baobab", "Cypress", "Deadwood",
         "Olive", "CliffPine", "Acacia", "Mushroom", "Crystal", "Gilded", "Hellfire", "Frost", "Wisteria", "WorldTree"]
TITLES = ["OAK", "PINE", "BIRCH", "WILLOW", "PALM", "SAKURA", "MAPLE", "BAOBAB", "CYPRESS", "DEADWOOD",
          "OLIVE", "CLIFF PINE", "ACACIA", "TOADSTOOL", "CRYSTAL", "GILDED", "HELLFIRE", "FROST", "WISTERIA", "WORLD TREE"]
_src = open(BOSS, encoding="utf-8").read()
_src = _src[:_src.index("# ================================================================== 1. OIL")]
_src = _src.replace('STATIONS = ["Oil", "Flame", "Charm", "Gild", "Potions"]', f"STATIONS = {NAMES!r}")
_src = _src.replace('CUR = [COLL["Oil"]]', 'CUR = [COLL["Oak"]]')
_src = _src.replace('"MAM_', '"TRE_').replace('f"MAM_', 'f"TRE_')
exec(compile(_src, BOSS, "exec"), globals())       # noqa: S102 -- materials + helpers
OUT_BLEND = os.path.join(HERE, "trees_toon.blend")

SX, SY = 15.0, 17.0
ORIGINS = [Vector(((i % 5) * SX, -(i // 5) * SY, 0)) for i in range(20)]
GRID_CENTER = Vector((2 * SX, -24.0, 0))
TAU = math.tau
ROOT = [None]
PRE = ["TRE_"]


def V3(x, y, z):
    return Vector((x, y, z))


def ru(a, b):
    return random.uniform(a, b)


# ================================================================== materials
def _M(nt):
    return lambda op, a, b=None: tn.math_node(nt, op, a, b)


def _scaled(nt, co, s):
    vm = nt.nodes.new("ShaderNodeVectorMath")
    vm.operation = "MULTIPLY"
    nt.links.new(co, vm.inputs[0])
    vm.inputs[1].default_value = s
    return vm.outputs[0]


def leaf_mat(name, cols, jitter=0.22, nscale=1.8, hot=0.0, base=1.0, stops=(0.0, 0.3, 0.55, 0.8)):
    """Foliage / solid toon: light + puffiness tone, scalloped band edges from noise, 4 hard bands."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    M = _M(nt)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    t = tn.cel_tone(nt, facing_weight=0.4, light_weight=0.75, bias=-0.05)
    if jitter:
        n = tn.noise(nt, tc.outputs["Object"], nscale, detail=2.0)
        t = M("ADD", t, M("MULTIPLY", M("SUBTRACT", n, 0.5), jitter))
    color = ramp_n(nt, t, list(zip(stops, cols)))
    strength = M("ADD", base, M("MULTIPLY", M("GREATER_THAN", t, stops[-1]), hot)) if hot else base
    tn.finish(nt, color, 1.0, strength)
    return mat


def bark_mat(name, cols, grain=(5.0, 5.0, 0.55), jitter=0.45, marks=None, cracks=None, crack_hot=2.4):
    """Bark: tone broken by stretched noise (vertical grain). marks = birch dashes, cracks = glowing seams."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    M = _M(nt)
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    n = tn.noise(nt, _scaled(nt, co, grain), 1.0, detail=2.5)
    t = M("ADD", tn.cel_tone(nt, facing_weight=0.35, light_weight=0.8, bias=-0.05), M("MULTIPLY", M("SUBTRACT", n, 0.5), jitter))
    color = ramp_n(nt, t, [(0.0, cols[0]), (0.3, cols[1]), (0.56, cols[2]), (0.82, cols[3])])
    strength = 1.0
    if marks:
        n2 = tn.noise(nt, _scaled(nt, co, (1.4, 1.4, 9.0)), 1.0, detail=1.5)
        color = tn.mix_rgb(nt, M("GREATER_THAN", n2, 0.64), color, marks)
    if cracks:
        n3 = tn.noise(nt, _scaled(nt, co, (2.2, 2.2, 0.9)), 1.0, detail=2.0)
        seam = M("LESS_THAN", M("ABSOLUTE", M("SUBTRACT", n3, 0.5)), 0.035)
        color = tn.mix_rgb(nt, seam, color, cracks)
        strength = M("ADD", 1.0, M("MULTIPLY", seam, crack_hot))
    tn.finish(nt, color, 1.0, strength)
    return mat


def shadow_mat(name, opacity=0.38):
    return glow(name, (0.0, 0.0, 0.0), 1.0, opacity)


M_INK = flat("TRE_TreeInk", (0.025, 0.018, 0.022), 1.0, ink=True)
M_LABEL_T = tn.flat_material("TRE_LabelMat", (0.85, 0.85, 0.82), 1.0)
M_SHADOW = shadow_mat("TRE_Shadow")
ROCK = leaf_mat("TRE_Rock", [(0.07, 0.07, 0.08), (0.2, 0.2, 0.22), (0.36, 0.36, 0.38), (0.55, 0.55, 0.56)], 0.3, 3.0)
GRASS = leaf_mat("TRE_Grass", [(0.05, 0.14, 0.05), (0.14, 0.34, 0.1), (0.32, 0.56, 0.16), (0.6, 0.8, 0.3)], 0.2)
GRASS_DRY = leaf_mat("TRE_GrassDry", [(0.2, 0.15, 0.04), (0.45, 0.36, 0.1), (0.72, 0.6, 0.24), (0.92, 0.85, 0.5)], 0.2)
GRASS_GND = leaf_mat("TRE_GrassGnd", [(0.04, 0.1, 0.04), (0.09, 0.22, 0.07), (0.15, 0.33, 0.1), (0.26, 0.46, 0.15)], 0.25, 1.2)
DRY_GND = leaf_mat("TRE_DryGnd", [(0.16, 0.12, 0.05), (0.32, 0.26, 0.1), (0.46, 0.38, 0.17), (0.6, 0.52, 0.28)], 0.25, 1.2)
BARK_BROWN = [(0.05, 0.03, 0.02), (0.16, 0.09, 0.05), (0.3, 0.18, 0.1), (0.48, 0.32, 0.18)]


# ================================================================== geometry
def catmull(pts, n=4):
    P = [pts[0] + (pts[0] - pts[1])] + list(pts) + [pts[-1] + (pts[-1] - pts[-2])]
    out = []
    for i in range(1, len(P) - 2):
        p0, p1, p2, p3 = P[i - 1], P[i], P[i + 1], P[i + 2]
        for k in range(n):
            t = k / n
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3))
    out.append(pts[-1].copy())
    return out


def tube(bm, pts, radii, sides=8, wob=0.0, wf=1.4, cap=True):
    """Swept circle along a polyline (parallel-transport frames); wob = gnarly noisy radius."""
    t = (pts[1] - pts[0]).normalized()
    ref = V3(0, 0, 1) if abs(t.z) < 0.9 else V3(1, 0, 0)
    nrm = t.cross(ref).normalized()
    rings = []
    seed = V3(ru(0, 50), ru(0, 50), ru(0, 50))
    for i, p in enumerate(pts):
        t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        nrm = (nrm - t * nrm.dot(t)).normalized()
        bi = t.cross(nrm)
        ring = []
        for k in range(sides):
            a = k / sides * TAU
            d = nrm * math.cos(a) + bi * math.sin(a)
            r = max(radii[i], 0.008)
            if wob:
                r *= 1 + wob * mnoise.noise(p * wf + d * 0.9 + seed)
            ring.append(bm.verts.new(p + d * r))
        rings.append(ring)
    for i in range(len(rings) - 1):
        for k in range(sides):
            bm.faces.new((rings[i][k], rings[i][(k + 1) % sides], rings[i + 1][(k + 1) % sides], rings[i + 1][k]))
    if cap:
        for ring, pt in ((rings[0], pts[0]), (rings[-1], pts[-1])):
            c = bm.verts.new(pt)
            for k in range(sides):
                bm.faces.new((ring[k], ring[(k + 1) % sides], c))
    return rings


def taper(n, r0, r1, power=1.0):
    return [r0 + (r1 - r0) * (i / (n - 1)) ** power for i in range(n)]


def limb(bm, p0, d, length, r0, r1, bend=0.25, segs=5, wob=0.15, sides=8, up=0.0):
    pts = [p0.copy()]
    dd = d.normalized()
    p = p0.copy()
    for _ in range(segs):
        dd = (dd + V3(ru(-bend, bend), ru(-bend, bend), ru(-bend, bend) * 0.5 + up)).normalized()
        p = p + dd * (length / segs)
        pts.append(p.copy())
    pts = catmull(pts, 3)
    tube(bm, pts, taper(len(pts), r0, r1), sides, wob)
    return pts


def branches(bm, p0, d, length, r, depth, kids, tips, spread=0.75, shrink=0.66, bend=0.25, up=0.25, wob=0.15, sides=8):
    pts = limb(bm, p0, d, length, r, r * 0.55, bend, 5, wob, sides)
    if depth == 0:
        tips.append(pts[-1])
        return
    az0 = ru(0, TAU)
    for k in range(kids):
        idx = int((len(pts) - 1) * ru(0.55, 0.95))
        az = az0 + k * TAU / kids + ru(-0.4, 0.4)
        nd = (d.normalized() * 0.7 + V3(math.cos(az), math.sin(az), up) * spread).normalized()
        branches(bm, pts[idx], nd, length * shrink, r * 0.62, depth - 1, kids, tips, spread, shrink, bend, up, wob, max(5, sides - 1))
    tips.append(pts[-1])


def roots(bm, r, n, z=0.7, reach=1.5, wob=0.2):
    a0 = ru(0, TAU)
    for k in range(n):
        a = a0 + k * TAU / n + ru(-0.3, 0.3)
        d = V3(math.cos(a), math.sin(a), 0)
        pts = [d * r * 0.3 + V3(0, 0, z), d * r * 0.9 + V3(0, 0, z * 0.4), d * (r + reach * 0.6) + V3(0, 0, 0.05),
               d * (r + reach) + V3(0, 0, -0.15)]
        tube(bm, catmull(pts, 3), taper(10, r * 0.45, 0.03), 7, wob)


def blob(bm, c, r, sc=(1, 1, 1), lump=0.22, flat_bottom=0.55, subd=3):
    res = bmesh.ops.create_icosphere(bm, subdivisions=subd, radius=1.0)
    off = V3(ru(0, 90), ru(0, 90), ru(0, 90))
    for v in res["verts"]:
        d = v.co.normalized()
        k = 1 + lump * mnoise.noise(d * 1.6 + off) + lump * 0.4 * mnoise.noise(d * 4.4 + off * 2)
        p = d * r * k
        p = V3(p.x * sc[0], p.y * sc[1], p.z * sc[2])
        if p.z < 0:
            p.z *= flat_bottom
        v.co = c + p
    return res["verts"]


def tier(bm, c, r, h, n=11, jag=0.32, droop=0.4):
    """Pine tier: a jagged cone skirt with drooping tips and a hollow underside."""
    tw = ru(0, TAU)
    apex = bm.verts.new(c + V3(0, 0, h))
    under = bm.verts.new(c + V3(0, 0, h * 0.25))
    mid, rim = [], []
    for k in range(2 * n):
        a = k / (2 * n) * TAU + tw
        tip = k % 2 == 0
        rr = r * (1.0 if tip else 1 - jag) * ru(0.92, 1.06)
        mid.append(bm.verts.new(c + V3(math.cos(a) * rr * 0.52, math.sin(a) * rr * 0.52, h * 0.5)))
        rim.append(bm.verts.new(c + V3(math.cos(a) * rr, math.sin(a) * rr, -droop * h * 0.3 if tip else h * 0.08)))
    m = 2 * n
    for k in range(m):
        k2 = (k + 1) % m
        bm.faces.new((apex, mid[k], mid[k2]))
        bm.faces.new((mid[k], rim[k], rim[k2], mid[k2]))
        bm.faces.new((under, rim[k2], rim[k]))


def lathe(bm, c, prof, sides=16, wob=0.0, wf=1.5, twist=0.0):
    seed = V3(ru(0, 50), ru(0, 50), ru(0, 50))
    rings = []
    for r, z in prof:
        ring = []
        for k in range(sides):
            a = k / sides * TAU + twist * z
            d = V3(math.cos(a), math.sin(a), 0)
            rr = r * (1 + wob * mnoise.noise(d * wf + V3(0, 0, z * wf * 0.8) + seed)) if wob else r
            ring.append(bm.verts.new(c + d * rr + V3(0, 0, z)))
        rings.append(ring)
    for i in range(len(rings) - 1):
        for k in range(sides):
            bm.faces.new((rings[i][k], rings[i][(k + 1) % sides], rings[i + 1][(k + 1) % sides], rings[i + 1][k]))
    for ring, (r, z) in ((rings[0], prof[0]), (rings[-1], prof[-1])):
        if r > 0.002:
            cv = bm.verts.new(c + V3(0, 0, z))
            for k in range(sides):
                bm.faces.new((ring[k], ring[(k + 1) % sides], cv))
    return rings


def shard(bm, base, d, L, w, sides=6):
    d = d.normalized()
    ref = V3(0, 0, 1) if abs(d.z) < 0.9 else V3(1, 0, 0)
    nrm = d.cross(ref).normalized()
    bi = d.cross(nrm)
    tw = ru(0, TAU)
    ring = lambda at, s: [bm.verts.new(at + (nrm * math.cos(tw + k / sides * TAU) + bi * math.sin(tw + k / sides * TAU)) * s) for k in range(sides)]  # noqa: E731
    r0 = ring(base, w * 0.75)
    r1 = ring(base + d * L * 0.68, w)
    tip = bm.verts.new(base + d * L)
    bot = bm.verts.new(base - d * L * 0.06)
    for k in range(sides):
        k2 = (k + 1) % sides
        bm.faces.new((r0[k], r0[k2], r1[k2], r1[k]))
        bm.faces.new((r1[k], r1[k2], tip))
        bm.faces.new((r0[k2], r0[k], bot))


def frond(bm, pts, wmax):
    """Palm frond: sawtooth leaflets either side of a curved spine."""
    S = [bm.verts.new(p) for p in pts]
    n = len(pts)
    for i in range(n - 1):
        t = i / (n - 1)
        dv = pts[i + 1] - pts[i]
        side = dv.normalized().cross(V3(0, 0, 1)).normalized()
        w = wmax * math.sin(math.pi * min(1.0, t * 1.1 + 0.1))
        for s in (1, -1):
            tip = pts[i] + dv * 1.6 + side * s * w + V3(0, 0, -w * 0.5)
            bm.faces.new((S[i], bm.verts.new(tip), S[i + 1]))


def ribbon(bm, pts, widths, normal):
    vs = []
    for i, p in enumerate(pts):
        t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        side = t.cross(normal).normalized() * widths[i] * 0.5
        vs.append((bm.verts.new(p - side), bm.verts.new(p + side)))
    for i in range(len(vs) - 1):
        bm.faces.new((vs[i][0], vs[i][1], vs[i + 1][1], vs[i + 1][0]))


def card_bm(w, h):
    bm = bmesh.new()
    vs = [bm.verts.new(v) for v in (V3(0, -h, 0), V3(w, 0, 0), V3(0, h, 0), V3(-w, 0, 0))]
    bm.faces.new(vs)
    return bm


def paste(bm, src, M3, at):
    vm = {v: bm.verts.new(at + M3 @ v.co) for v in src.verts}
    for f in src.faces:
        bm.faces.new([vm[v] for v in f.verts])
    src.free()


def flat_rot():
    return Euler((ru(-0.3, 0.3), ru(-0.3, 0.3), ru(0, TAU))).to_matrix()


def coin_bm(r=0.16):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=14, radius1=r, radius2=r, depth=0.035)
    return bm


# ================================================================== objects
def make(name, bm, mat, ink=0.0, smooth=True, parent=True, loc=None):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(PRE[0] + name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(PRE[0] + name, me)
    CUR[0].objects.link(ob)
    me.materials.append(mat)
    if ink:
        tn.add_ink(ob, M_INK, ink)
    if parent:
        ob.parent = ROOT[0]
        if loc is not None:
            ob.location = loc
    elif loc is not None:
        ob.location = loc
    return ob


def patch(o, r, mat, n=40, jag=0.08):
    bm = bmesh.new()
    c = bm.verts.new(V3(0, 0, 0.02))
    rim = []
    ph = ru(0, 9)
    for k in range(n):
        a = k / n * TAU
        rr = r * (1 + jag * mnoise.noise(V3(math.cos(a) * 1.7 + ph, math.sin(a) * 1.7, 0)) * 2)
        rim.append(bm.verts.new(V3(math.cos(a) * rr, math.sin(a) * rr, 0.02)))
    for k in range(n):
        bm.faces.new((c, rim[k], rim[(k + 1) % n]))
    make("Patch", bm, mat, 0.0, False, False, o)
    bm = bmesh.new()
    bmesh.ops.create_circle(bm, cap_ends=True, segments=32, radius=1.0)
    for v in bm.verts:
        v.co = V3(v.co.x * r * 0.62, v.co.y * r * 0.52 + 0.4, 0.035)
    make("Shadow", bm, M_SHADOW, 0.0, False, False, o)


def tufts(o, n, rmin, rmax, mat, h=(0.25, 0.55)):
    bm = bmesh.new()
    for _ in range(n):
        a, r = ru(0, TAU), ru(rmin, rmax)
        c = V3(math.cos(a) * r, math.sin(a) * r, 0.02)
        for _ in range(4):
            b = c + V3(ru(-0.12, 0.12), ru(-0.12, 0.12), 0)
            side = V3(ru(-1, 1), ru(-1, 1), 0).normalized() * 0.05
            tip = b + V3(ru(-0.18, 0.18), ru(-0.18, 0.18), ru(*h))
            bm.faces.new((bm.verts.new(b - side), bm.verts.new(b + side), bm.verts.new(tip)))
    make("Tufts", bm, mat, 0.0, False, False, o)


def stones(o, n, rmin, rmax, size=(0.18, 0.4), mat=None):
    bm = bmesh.new()
    for _ in range(n):
        a, r = ru(0, TAU), ru(rmin, rmax)
        s = ru(*size)
        blob(bm, V3(math.cos(a) * r, math.sin(a) * r, s * 0.25), s, (1.2, 1.0, 0.65), 0.3, 0.4, 2)
    make("Stones", bm, mat or ROCK, 0.03, True, False, o)


def drift(name, o, n, bm_fn, mat, src, life, vel, wobble=0.35, spin=4.0, size=1.0, glowy=False):
    """Looping particles: spawn in src(), travel vel (m/s) for life frames, scale in and out, cyclic."""
    for i in range(n):
        ob = make(f"{name}{i}", bm_fn(), mat, 0.0, not glowy, False)
        s = o + src()
        e = s + vel * (life / 30.0) + V3(ru(-0.4, 0.4), ru(-0.4, 0.4), 0)
        f0 = random.randint(1, life)
        ph = ru(0, TAU)
        r0 = Euler((ru(0, TAU), ru(0, TAU), ru(0, TAU)))
        for t in (0.0, 0.25, 0.5, 0.75, 1.0):
            p = s.lerp(e, t) + V3(math.cos(ph + t * TAU * 1.5), math.sin(ph + t * TAU * 1.5), 0) * wobble
            sc = size * max(0.0, min(1.0, t / 0.15, (1 - t) / 0.3))
            tn.key(ob, f0 + round(t * life), loc=p, scale=sc, rot=(r0.x + spin * t, r0.y + spin * 0.7 * t, r0.z + spin * 0.4 * t))
        for fc in tn.fcurves(ob):
            for kp in fc.keyframe_points:
                kp.interpolation = "LINEAR"
        tn.make_cyclic(ob)


def in_canopy(c, rx, rz):
    def f():
        a, r = ru(0, TAU), ru(0, rx)
        return c + V3(math.cos(a) * r, math.sin(a) * r, ru(-rz, rz))
    return f


# ================================================================== the 20 trees
def t_oak(o):
    bark = bark_mat("TRE_OakBark", BARK_BROWN)
    leaf = leaf_mat("TRE_OakLeaf", [(0.03, 0.12, 0.06), (0.09, 0.3, 0.1), (0.25, 0.55, 0.15), (0.62, 0.84, 0.3)])
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.12, 0, 1.2), V3(-0.05, 0.06, 2.4), V3(0.05, 0, 3.2)], 4), taper(13, 0.6, 0.36), 10, 0.2)
    roots(bm, 0.6, 5)
    tips = []
    for k in range(5):
        a = k * TAU / 5 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.4, 3.0)), V3(math.cos(a) * 0.9, math.sin(a) * 0.9, 0.8), 2.4, 0.26, 1, 2, tips)
    make("Trunk", bm, bark, 0.05)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 5.6), 2.3, (1.15, 1.15, 0.85))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.35), ru(1.0, 1.45), (1, 1, 0.82))
    make("Canopy", bm, leaf, 0.07)
    patch(o, 3.6, GRASS_GND)
    tufts(o, 9, 1.2, 3.2, GRASS)
    stones(o, 3, 1.5, 3.0)


def t_pine(o):
    bark = bark_mat("TRE_PineBark", [(0.06, 0.03, 0.02), (0.2, 0.09, 0.05), (0.36, 0.17, 0.08), (0.52, 0.3, 0.16)])
    leaf = leaf_mat("TRE_PineLeaf", [(0.02, 0.08, 0.08), (0.05, 0.2, 0.16), (0.12, 0.38, 0.24), (0.36, 0.64, 0.4)], 0.28, 3.2)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.05, 0, 3), V3(-0.03, 0, 6), V3(0, 0, 8.4)], 4), taper(13, 0.36, 0.05), 9, 0.12)
    roots(bm, 0.36, 4, 0.5, 1.0)
    make("Trunk", bm, bark, 0.04)
    bm = bmesh.new()
    for i in range(6):
        t = i / 5
        tier(bm, V3(0, 0, 1.7 + i * 1.08), 2.5 * (1 - t * 0.78) + 0.3, 1.9 - t * 0.5)
    tier(bm, V3(0, 0, 8.1), 0.45, 1.0, 7, 0.25, 0.2)
    make("Tiers", bm, leaf, 0.06)
    patch(o, 3.4, GRASS_GND)
    bm = bmesh.new()
    for _ in range(5):
        a, r = ru(0, TAU), ru(1.2, 3.0)
        blob(bm, V3(math.cos(a) * r, math.sin(a) * r, 0.12), 0.13, (1, 1.5, 1), 0.3, 1, 2)
    make("Cones", bm, bark, 0.02, True, False, o)
    stones(o, 4, 1.4, 3.0)


def t_birch(o):
    bark = bark_mat("TRE_BirchBark", [(0.45, 0.44, 0.42), (0.72, 0.7, 0.66), (0.9, 0.89, 0.85), (1.0, 1.0, 0.97)],
                    jitter=0.2, marks=(0.04, 0.035, 0.03))
    leaf = leaf_mat("TRE_BirchLeaf", [(0.12, 0.2, 0.04), (0.35, 0.5, 0.08), (0.62, 0.75, 0.18), (0.92, 0.96, 0.45)], 0.4, 3.4)
    bm = bmesh.new()
    tops = []
    for k, (a, h) in enumerate(((0.3, 8.4), (2.4, 7.2), (4.3, 6.4))):
        d = V3(math.cos(a), math.sin(a), 0)
        pts = catmull([d * 0.15 + V3(0, 0, -0.2), d * 0.35 + V3(0, 0, h * 0.4), d * 0.9 + V3(0, 0, h * 0.75), d * 1.4 + V3(0, 0, h)], 4)
        tube(bm, pts, taper(len(pts), 0.17, 0.05), 8, 0.06)
        for j in (5, 8, 10):
            limb(bm, pts[j], d + V3(ru(-0.5, 0.5), ru(-0.5, 0.5), 1.2), 1.1, 0.05, 0.02, 0.3, 3, 0.0, 5)
        tops.append(pts)
    make("Trunks", bm, bark, 0.035)
    bm = bmesh.new()
    for pts in tops:
        for j in range(5, len(pts), 2):
            p = pts[j]
            blob(bm, p + V3(ru(-1.1, 1.1), ru(-1.1, 1.1), ru(0, 0.4)), ru(0.55, 0.85), (1.1, 1.1, 0.8), 0.3)
    make("Canopy", bm, leaf, 0.055)
    patch(o, 3.2, GRASS_GND)
    tufts(o, 12, 0.8, 3.0, GRASS)
    drift("Leaf", o, 10, lambda: card_bm(0.08, 0.12), leaf, in_canopy(V3(0.5, 0, 6.2), 2.2, 1.0), 120, V3(0.6, 0, -1.6), 0.5)


def t_willow(o):
    bark = bark_mat("TRE_WillowBark", BARK_BROWN)
    leaf = leaf_mat("TRE_WillowLeaf", [(0.06, 0.16, 0.07), (0.18, 0.4, 0.14), (0.42, 0.66, 0.26), (0.76, 0.9, 0.5)], 0.3, 4.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.2, 0, 1.4), V3(0, 0.1, 3.0)], 4), taper(9, 0.55, 0.38), 10, 0.25)
    roots(bm, 0.55, 5)
    for k in range(6):
        a = k * TAU / 6 + ru(-0.2, 0.2)
        d = V3(math.cos(a), math.sin(a), 0)
        tube(bm, catmull([V3(0, 0, 2.6), d * 0.8 + V3(0, 0, 4.4), d * 2.0 + V3(0, 0, 5.4), d * 2.8 + V3(0, 0, 5.2)], 4), taper(13, 0.24, 0.06), 7, 0.15)
    make("Trunk", bm, bark, 0.05)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 5.6), 1.7, (1.3, 1.3, 0.5))
    for k in range(6):
        a = k * TAU / 6 + 0.5
        blob(bm, V3(math.cos(a) * 1.7, math.sin(a) * 1.7, 5.4), 0.85, (1.2, 1.2, 0.55))
    make("Crown", bm, leaf, 0.06)
    bm = bmesh.new()
    strand = leaf_mat("TRE_WillowStrand", [(0.04, 0.12, 0.05), (0.12, 0.3, 0.1), (0.28, 0.52, 0.18), (0.55, 0.76, 0.34)], 0.2, 3.0)
    for i in range(140):
        a = ru(0, TAU)
        R = ru(1.6, 3.5)
        out = V3(math.cos(a), math.sin(a), 0)
        z0 = 5.6 - (R / 3.3) ** 2 * 1.1
        zb = ru(0.5, 1.9)
        pts = catmull([out * R + V3(0, 0, z0), out * (R + 0.35) + V3(0, 0, z0 - 1.2), out * (R + 0.45) + V3(0, 0, (z0 + zb) * 0.5),
                       out * (R + 0.4) + V3(0, 0, zb)], 3)
        ribbon(bm, pts, taper(len(pts), 0.24, 0.05), out)
    make("Strands", bm, strand, 0.0)
    patch(o, 3.8, GRASS_GND)
    tufts(o, 8, 2.0, 3.6, GRASS)


def t_palm(o):
    bark = bark_mat("TRE_PalmBark", [(0.18, 0.12, 0.06), (0.38, 0.27, 0.14), (0.58, 0.45, 0.26), (0.8, 0.68, 0.46)], (2.5, 2.5, 3.0))
    leaf = leaf_mat("TRE_PalmLeaf", [(0.04, 0.15, 0.06), (0.12, 0.38, 0.1), (0.35, 0.65, 0.18), (0.72, 0.9, 0.36)], 0.25)
    sand = leaf_mat("TRE_Sand", [(0.36, 0.28, 0.16), (0.6, 0.5, 0.3), (0.8, 0.7, 0.46), (0.95, 0.88, 0.66)], 0.2, 2.0)
    nut = leaf_mat("TRE_Coconut", [(0.06, 0.04, 0.02), (0.2, 0.12, 0.05), (0.36, 0.22, 0.1), (0.52, 0.36, 0.18)], 0.1)
    pts = catmull([V3(-0.4, 0, -0.2), V3(-0.1, 0, 2.5), V3(0.5, 0, 5.0), V3(1.4, 0, 7.0)], 9)
    radii = [(0.34 - 0.12 * i / (len(pts) - 1)) * (1.13 if i % 2 else 1.0) for i in range(len(pts))]
    bm = bmesh.new()
    tube(bm, pts, radii, 10, 0.0)
    make("Trunk", bm, bark, 0.04, smooth=False)
    crown = pts[-1] + V3(0, 0, 0.1)
    bm = bmesh.new()
    for k in range(9):
        a = k * TAU / 9 + ru(-0.15, 0.15)
        L = ru(3.4, 4.2)
        lift = ru(0.4, 0.75)
        dh = V3(math.cos(a), math.sin(a), 0)
        spine = [crown + dh * (s * L) + V3(0, 0, L * lift * s - L * 1.05 * s * s) for s in (j / 17 for j in range(18))]
        frond(bm, spine, 0.75)
    make("Fronds", bm, leaf, 0.0)
    bm = bmesh.new()
    for k in range(4):
        a = k * TAU / 4 + 0.4
        blob(bm, crown + V3(math.cos(a) * 0.32, math.sin(a) * 0.32, -0.3), 0.22, (1, 1, 1), 0.1, 1, 2)
    make("Coconuts", bm, nut, 0.03)
    patch(o, 3.6, sand)
    tufts(o, 5, 1.5, 3.2, GRASS_DRY)
    stones(o, 3, 1.4, 3.2, mat=sand)
    ROOT[0]["sway"] = 2.2


def t_sakura(o):
    bark = bark_mat("TRE_SakuraBark", [(0.04, 0.02, 0.03), (0.13, 0.07, 0.08), (0.24, 0.13, 0.13), (0.38, 0.24, 0.22)], (1.2, 1.2, 6.0))
    leaf = leaf_mat("TRE_SakuraLeaf", [(0.5, 0.16, 0.32), (0.86, 0.42, 0.6), (1.0, 0.7, 0.83), (1.0, 0.93, 0.96)], 0.38, 3.2)
    pet = glow("TRE_SakuraPetal", (1.0, 0.72, 0.84), 1.1, 1.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.3, 0, 1.0), V3(-0.25, 0.1, 2.0), V3(0.1, 0, 2.8)], 4), taper(13, 0.42, 0.28), 9, 0.3)
    roots(bm, 0.42, 4)
    tips = []
    for k in range(5):
        a = k * TAU / 5 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, 2.6), V3(math.cos(a), math.sin(a), 0.45), 2.8, 0.2, 1, 2, tips, 0.8, 0.6, 0.35, 0.1, 0.25)
    make("Trunk", bm, bark, 0.045)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 4.7), 1.9, (1.4, 1.4, 0.6))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.3), ru(0.85, 1.25), (1.15, 1.15, 0.7))
    make("Blossom", bm, leaf, 0.06)
    patch(o, 3.8, GRASS_GND)
    bm = bmesh.new()
    for _ in range(60):
        a, r = ru(0, TAU), ru(0.6, 3.6)
        paste(bm, card_bm(0.07, 0.1), flat_rot(), V3(math.cos(a) * r, math.sin(a) * r, 0.05))
    make("Fallen", bm, pet, 0.0, False, False, o)
    drift("Petal", o, 30, lambda: card_bm(0.07, 0.1), pet, in_canopy(V3(0, 0, 4.6), 3.2, 0.8), 120, V3(0.7, 0.2, -1.4), 0.5, 5.0, 1.0, True)


def t_maple(o):
    bark = bark_mat("TRE_MapleBark", [(0.05, 0.03, 0.03), (0.16, 0.1, 0.08), (0.3, 0.2, 0.15), (0.46, 0.34, 0.26)])
    cols = [(0.35, 0.04, 0.02), (0.75, 0.18, 0.04), (0.98, 0.48, 0.1), (1.0, 0.82, 0.36)]
    leaf = leaf_mat("TRE_MapleLeaf", cols, 0.4, 3.0)
    fall = glow("TRE_MapleFall", (0.95, 0.38, 0.06), 1.0, 1.0)
    fall2 = glow("TRE_MapleFall2", (0.78, 0.14, 0.04), 1.0, 1.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(-0.1, 0, 1.4), V3(0.08, 0, 2.8), V3(0, 0, 3.6)], 4), taper(13, 0.5, 0.3), 10, 0.15)
    roots(bm, 0.5, 5)
    tips = []
    for k in range(4):
        a = k * TAU / 4 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.8, 3.4)), V3(math.cos(a) * 0.6, math.sin(a) * 0.6, 1.0), 2.4, 0.24, 1, 2, tips)
    make("Trunk", bm, bark, 0.05)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 6.0), 2.2, (1.05, 1.05, 1.0))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.3), ru(1.0, 1.35), (1, 1, 0.9))
    make("Canopy", bm, leaf, 0.07)
    patch(o, 3.6, GRASS_GND)
    for m, nm in ((fall, "PileA"), (fall2, "PileB")):
        bm = bmesh.new()
        for _ in range(45):
            a, r = ru(0, TAU), ru(0.6, 3.4)
            c = V3(math.cos(a) * r, math.sin(a) * r, 0.05)
            M3 = flat_rot()
            vs = [bm.verts.new(c + M3 @ V3(x, y, 0)) for x, y in ((0, -0.12), (0.1, 0), (0, 0.12), (-0.1, 0))]
            bm.faces.new(vs)
        make(nm, bm, m, 0.0, False, False, o)
    drift("LeafA", o, 12, lambda: card_bm(0.1, 0.13), fall, in_canopy(V3(0, 0, 5.4), 2.8, 1.0), 120, V3(0.5, 0, -1.5), 0.6, 6.0, 1.0, True)
    drift("LeafB", o, 8, lambda: card_bm(0.1, 0.13), fall2, in_canopy(V3(0, 0, 5.4), 2.8, 1.0), 120, V3(0.5, 0, -1.5), 0.6, 6.0, 1.0, True)


def t_baobab(o):
    bark = bark_mat("TRE_BaobabBark", [(0.2, 0.15, 0.14), (0.42, 0.33, 0.3), (0.62, 0.52, 0.47), (0.82, 0.74, 0.68)], (1.2, 1.2, 3.5))
    leaf = leaf_mat("TRE_BaobabLeaf", [(0.06, 0.13, 0.04), (0.18, 0.34, 0.08), (0.4, 0.58, 0.16), (0.72, 0.82, 0.36)])
    sand = leaf_mat("TRE_SavannaSoil", [(0.3, 0.17, 0.08), (0.52, 0.32, 0.15), (0.7, 0.48, 0.26), (0.86, 0.66, 0.42)], 0.25, 2.0)
    bm = bmesh.new()
    lathe(bm, V3(0, 0, 0), [(1.2, -0.2), (1.55, 0.7), (1.62, 1.8), (1.4, 3.0), (0.98, 4.0), (0.62, 4.8), (0.52, 5.5)], 20, 0.16, 2.2)
    tips = []
    for k in range(7):
        a = k * TAU / 7 + ru(-0.2, 0.2)
        d = V3(math.cos(a), math.sin(a), 0)
        branches(bm, d * 0.25 + V3(0, 0, 5.3), (d + V3(0, 0, 1.1)).normalized(), 1.4, 0.24, 1, 2, tips, 0.9, 0.6, 0.3, 0.3, 0.1, 7)
    make("Trunk", bm, bark, 0.05)
    bm = bmesh.new()
    for p in tips:
        blob(bm, p + V3(0, 0, 0.15), ru(0.55, 0.8), (1.3, 1.3, 0.5), 0.3)
    make("Tufts", bm, leaf, 0.05)
    patch(o, 3.6, sand)
    tufts(o, 14, 1.8, 3.4, GRASS_DRY, (0.3, 0.7))
    stones(o, 4, 1.8, 3.2)
    ROOT[0]["sway"] = 0.35


def t_cypress(o):
    bark = bark_mat("TRE_CypressBark", BARK_BROWN)
    leaf = leaf_mat("TRE_CypressLeaf", [(0.02, 0.07, 0.04), (0.05, 0.18, 0.09), (0.12, 0.33, 0.15), (0.32, 0.54, 0.26)], 0.35, 3.6)
    for k, (dx, H, R) in enumerate(((-0.9, 9.6, 1.25), (1.5, 6.4, 0.95))):
        c = V3(dx, ru(-0.3, 0.3), 0)
        bm = bmesh.new()
        tube(bm, [c + V3(0, 0, -0.2), c + V3(0, 0, 1.2)], [0.26, 0.2], 8, 0.15)
        make(f"Trunk{k}", bm, bark, 0.04)
        prof = []
        for j in range(27):
            t = j / 26
            prof.append((max(0.001, R * math.sin(math.pi * min(1.0, t * 1.02)) ** 0.7 * (1 - 0.45 * t)), 0.7 + t * (H - 0.7)))
        bm = bmesh.new()
        lathe(bm, c, prof, 20, 0.2, 1.8, 0.45)
        make(f"Crown{k}", bm, leaf, 0.06)
    patch(o, 3.4, GRASS_GND)
    tufts(o, 8, 1.6, 3.2, GRASS)
    stones(o, 3, 1.4, 3.0)
    ROOT[0]["sway"] = 0.9


def t_dead(o):
    bark = bark_mat("TRE_DeadBark", [(0.05, 0.045, 0.05), (0.16, 0.14, 0.15), (0.3, 0.27, 0.27), (0.5, 0.47, 0.45)], (3.0, 3.0, 0.4))
    soil = leaf_mat("TRE_DeadSoil", [(0.05, 0.04, 0.04), (0.12, 0.1, 0.09), (0.2, 0.17, 0.15), (0.3, 0.27, 0.24)], 0.3, 2.0)
    eye = glow("TRE_DeadEye", (1.0, 0.75, 0.2), 3.0, 1.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.25, 0, 1.2), V3(-0.2, 0.1, 2.4), V3(0.1, 0, 3.3)], 4), taper(13, 0.55, 0.3), 9, 0.32)
    roots(bm, 0.55, 6, 0.8, 1.8, 0.3)
    tips = []
    for k in range(3):
        a = k * TAU / 3 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.6, 3.2)), V3(math.cos(a) * 0.8, math.sin(a) * 0.8, 0.9), 2.4, 0.24, 2, 2, tips,
                 0.85, 0.7, 0.45, 0.15, 0.25)
    make("Trunk", bm, bark, 0.045)
    bm = bmesh.new()
    for dx in (-0.12, 0.12):
        blob(bm, V3(dx, -0.52, 1.75), 0.055, (1, 0.5, 0.7), 0.0, 1, 2)
    make("Eyes", bm, eye, 0.0)
    patch(o, 3.4, soil)
    stones(o, 6, 1.0, 3.2)
    tufts(o, 4, 1.8, 3.0, GRASS_DRY)
    ROOT[0]["sway"] = 0.5


def t_olive(o):
    bark = bark_mat("TRE_OliveBark", [(0.08, 0.07, 0.05), (0.22, 0.19, 0.14), (0.38, 0.34, 0.27), (0.56, 0.52, 0.44)], (2.0, 2.0, 2.0))
    leaf = leaf_mat("TRE_OliveLeaf", [(0.1, 0.15, 0.11), (0.28, 0.38, 0.27), (0.5, 0.6, 0.46), (0.8, 0.86, 0.72)], 0.4, 3.6)
    fruit = leaf_mat("TRE_OliveFruit", [(0.04, 0.02, 0.05), (0.14, 0.06, 0.16), (0.3, 0.16, 0.34), (0.55, 0.4, 0.6)], 0.0)
    bm = bmesh.new()
    for ph in (0.0, math.pi):
        pts = [V3(math.cos(z * 1.7 + ph) * 0.32, math.sin(z * 1.7 + ph) * 0.32, z) for z in (j / 12 * 3.2 - 0.2 for j in range(13))]
        tube(bm, pts, taper(13, 0.32, 0.2), 8, 0.3)
    roots(bm, 0.5, 5, 0.6, 1.3, 0.3)
    tips = []
    for k in range(5):
        a = k * TAU / 5 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, 2.8), V3(math.cos(a), math.sin(a), 0.6), 2.0, 0.17, 1, 2, tips, 0.8, 0.6, 0.4, 0.15, 0.25)
    make("Trunk", bm, bark, 0.045)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 5.0), 1.5, (1.3, 1.3, 0.45))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.35), ru(0.7, 0.95), (1.25, 1.25, 0.5), 0.32)
    make("Canopy", bm, leaf, 0.055)
    bm = bmesh.new()
    for p in tips[:14]:
        for _ in range(2):
            blob(bm, p + V3(ru(-0.6, 0.6), ru(-0.9, -0.3), ru(-0.5, 0.0)), 0.09, (1, 1, 1.3), 0.0, 1, 1)
    make("Olives", bm, fruit, 0.02)
    patch(o, 3.6, DRY_GND)
    stones(o, 5, 1.3, 3.2)
    tufts(o, 6, 1.5, 3.2, GRASS)


def t_cliffpine(o):
    bark = bark_mat("TRE_CliffBark", [(0.06, 0.03, 0.03), (0.2, 0.1, 0.07), (0.38, 0.2, 0.12), (0.56, 0.36, 0.22)], (2.0, 2.0, 2.0))
    leaf = leaf_mat("TRE_CliffLeaf", [(0.02, 0.08, 0.07), (0.06, 0.22, 0.17), (0.15, 0.42, 0.3), (0.44, 0.7, 0.52)], 0.36, 3.6)
    moss = leaf_mat("TRE_Moss", [(0.03, 0.08, 0.03), (0.08, 0.18, 0.06), (0.16, 0.3, 0.1), (0.3, 0.44, 0.16)], 0.4, 4.0)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 0.2), 1.6, (1.5, 1.1, 0.7), 0.3, 0.3)
    blob(bm, V3(1.4, 0.6, 0.0), 0.9, (1.2, 1.0, 0.7), 0.3, 0.3)
    make("Rock", bm, ROCK, 0.06)
    bm = bmesh.new()
    pts = catmull([V3(-0.3, 0, 0.7), V3(0.4, 0, 2.0), V3(-0.5, 0, 3.4), V3(0.6, 0, 4.6), V3(2.4, 0, 5.2), V3(3.4, 0, 5.0)], 4)
    tube(bm, pts, taper(len(pts), 0.4, 0.1), 9, 0.22)
    pads = [pts[-1] + V3(0.2, 0, 0.2)]
    for j, d in ((9, V3(-1, 0.2, 0.5)), (13, V3(-1, -0.3, 0.6)), (15, V3(0.3, 0.8, 0.9)), (17, V3(0.4, -0.7, 0.7))):
        lp = limb(bm, pts[j], d, 1.6, 0.13, 0.05, 0.2, 4, 0.1, 6)
        pads.append(lp[-1])
    make("Trunk", bm, bark, 0.045)
    bm = bmesh.new()
    for p in pads:
        blob(bm, p + V3(0, 0, 0.25), ru(1.0, 1.3), (1.35, 1.1, 0.32), 0.18)
        blob(bm, p + V3(ru(-0.4, 0.4), ru(-0.3, 0.3), 0.55), ru(0.5, 0.7), (1.3, 1.1, 0.4), 0.18)
    make("Pads", bm, leaf, 0.06)
    bm = bmesh.new()
    blob(bm, V3(-0.4, -0.3, 1.0), 0.6, (1.3, 1.0, 0.22), 0.3, 0.5, 2)
    make("Moss", bm, moss, 0.0)
    patch(o, 3.4, ROCK)
    tufts(o, 6, 1.8, 3.0, GRASS)
    stones(o, 5, 1.8, 3.2)
    ROOT[0]["sway"] = 0.6


def t_acacia(o):
    bark = bark_mat("TRE_AcaciaBark", [(0.05, 0.035, 0.03), (0.15, 0.1, 0.08), (0.28, 0.2, 0.15), (0.42, 0.32, 0.24)], (3.0, 3.0, 0.6))
    leaf = leaf_mat("TRE_AcaciaLeaf", [(0.1, 0.13, 0.03), (0.3, 0.36, 0.08), (0.55, 0.6, 0.16), (0.84, 0.84, 0.42)], 0.34, 3.0)
    soil = leaf_mat("TRE_AcaciaSoil", [(0.32, 0.18, 0.07), (0.56, 0.34, 0.14), (0.74, 0.5, 0.24), (0.88, 0.68, 0.4)], 0.25, 2.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.1, 0, 1.2), V3(-0.05, 0, 2.2)], 4), taper(9, 0.3, 0.22), 8, 0.15)
    roots(bm, 0.3, 4, 0.4, 1.0)
    tops = []
    for k in range(4):
        a = k * TAU / 4 + ru(-0.3, 0.3)
        d = V3(math.cos(a), math.sin(a), 0)
        pts = catmull([V3(0, 0, 2.0), d * 0.9 + V3(0, 0, 3.4), d * 1.9 + V3(0, 0, 4.8), d * 2.3 + V3(0, 0, 5.7)], 4)
        tube(bm, pts, taper(len(pts), 0.17, 0.07), 7, 0.15)
        tops.append(pts[-1])
        limb(bm, pts[6], d + V3(ru(-0.6, 0.6), ru(-0.6, 0.6), 1.0), 1.4, 0.08, 0.04, 0.25, 3, 0.1, 6)
    make("Trunk", bm, bark, 0.04)
    bm = bmesh.new()
    for k in range(11):
        a, r = (k * TAU / 10, 2.6) if k < 10 else (0.0, 0.0)
        blob(bm, V3(math.cos(a) * r, math.sin(a) * r, 6.0 + ru(-0.1, 0.1)), ru(1.1, 1.3) if k < 10 else 2.0, (1.2, 1.2, 0.24), 0.15)
    make("Canopy", bm, leaf, 0.06)
    patch(o, 3.6, soil)
    tufts(o, 16, 1.0, 3.6, GRASS_DRY, (0.35, 0.8))
    stones(o, 3, 2.0, 3.2)
    ROOT[0]["sway"] = 0.7


def t_mushroom(o):
    cap = leaf_mat("TRE_CapRed", [(0.25, 0.02, 0.04), (0.62, 0.06, 0.08), (0.92, 0.22, 0.16), (1.0, 0.56, 0.42)], 0.25)
    cream = leaf_mat("TRE_Stalk", [(0.4, 0.33, 0.26), (0.7, 0.62, 0.5), (0.9, 0.84, 0.72), (1.0, 0.98, 0.9)], 0.2)
    gill = leaf_mat("TRE_Gills", [(0.22, 0.1, 0.1), (0.42, 0.24, 0.22), (0.6, 0.4, 0.36), (0.78, 0.6, 0.54)], 0.2)
    moss = leaf_mat("TRE_ForestMoss", [(0.03, 0.09, 0.05), (0.08, 0.22, 0.1), (0.2, 0.4, 0.16), (0.44, 0.64, 0.28)], 0.4, 4.0)
    spore = glow("TRE_Spore", (1.0, 0.95, 0.6), 2.4, 1.0)

    def shroom(nm, c, s, lean=0.0):
        bm = bmesh.new()
        lathe(bm, c, [(0.56 * s, -0.1), (0.46 * s, 0.4 * s), (0.36 * s, 1.6 * s), (0.33 * s, 3.2 * s), (0.36 * s, 4.6 * s)], 14, 0.06)
        lathe(bm, c, [(0.34 * s, 3.25 * s), (0.62 * s, 3.05 * s), (0.66 * s, 2.95 * s), (0.36 * s, 3.1 * s)], 14, 0.1)
        make(nm + "Stalk", bm, cream, 0.04 * s ** 0.5)
        bm = bmesh.new()
        prof = [(0.01, 5.95), (1.2, 5.78), (2.0, 5.38), (2.5, 4.85), (2.62, 4.45), (2.4, 4.42), (1.4, 4.6), (0.4, 4.7)]
        lathe(bm, c, [(r * s, z * s) for r, z in prof], 26, 0.05, 1.2)
        make(nm + "Cap", bm, cap, 0.06 * s ** 0.5)
        bm = bmesh.new()
        lathe(bm, c, [(r * s, z * s) for r, z in ((2.42, 4.46), (1.4, 4.63), (0.38, 4.72))], 26)
        make(nm + "Gills", bm, gill, 0.0)
        bm = bmesh.new()
        outer = prof[:5]
        for _ in range(int(16 * s) + 4):
            a, u = ru(0, TAU), ru(0.3, 3.6)
            k = min(int(u), 3)
            (r0, z0), (r1, z1) = outer[k], outer[k + 1]
            r, z = r0 + (r1 - r0) * (u - k), z0 + (z1 - z0) * (u - k)
            blob(bm, c + V3(math.cos(a) * r * s, math.sin(a) * r * s, z * s), ru(0.2, 0.34) * s, (1, 1, 0.6), 0.15, 1, 2)
        make(nm + "Spots", bm, cream, 0.0)

    shroom("Big", V3(0, 0, 0), 1.0)
    shroom("Small", V3(2.2, -0.8, 0), 0.32)
    shroom("Tiny", V3(-1.8, -1.2, 0), 0.22)
    patch(o, 3.6, moss)
    tufts(o, 8, 1.6, 3.2, GRASS)
    drift("Spore", o, 22, lambda: card_bm(0.05, 0.05), spore, in_canopy(V3(0, 0, 2.5), 3.0, 2.0), 120, V3(0, 0, 0.6), 0.5, 2.0, 1.0, True)
    ROOT[0]["sway"] = 0.3


def t_crystal(o):
    stone = bark_mat("TRE_CrystalStone", [(0.04, 0.03, 0.07), (0.12, 0.09, 0.18), (0.24, 0.19, 0.32), (0.4, 0.34, 0.5)], (2, 2, 2))
    gem = leaf_mat("TRE_Amethyst", [(0.16, 0.04, 0.32), (0.46, 0.16, 0.82), (0.76, 0.52, 1.0), (1.0, 0.93, 1.0)], 0.2, 2.0, 1.4)
    floor = leaf_mat("TRE_CrystalFloor", [(0.05, 0.03, 0.08), (0.12, 0.08, 0.18), (0.2, 0.14, 0.28), (0.3, 0.22, 0.4)], 0.3, 2.0)
    mote = glow("TRE_CrystalMote", (0.9, 0.7, 1.0), 3.0, 1.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.2, 0, 1.4), V3(-0.15, 0, 2.6), V3(0, 0, 3.4)], 4), taper(13, 0.5, 0.3), 6, 0.25)
    roots(bm, 0.5, 4, 0.6, 1.4, 0.2)
    tips = []
    for k in range(5):
        a = k * TAU / 5 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.6, 3.2)), V3(math.cos(a) * 0.8, math.sin(a) * 0.8, 1.0), 2.2, 0.22, 1, 2, tips,
                 0.75, 0.62, 0.2, 0.25, 0.2, 6)
    make("Trunk", bm, stone, 0.045, smooth=False)
    bm = bmesh.new()
    for p in tips:
        for _ in range(random.randint(5, 8)):
            d = V3(ru(-1, 1), ru(-1, 1), ru(0.2, 1.4)).normalized()
            shard(bm, p, d, ru(0.7, 1.6), ru(0.13, 0.24))
    make("Shards", bm, gem, 0.03, smooth=False)
    bm = bmesh.new()
    for _ in range(9):
        a, r = ru(0, TAU), ru(1.0, 3.0)
        shard(bm, V3(math.cos(a) * r, math.sin(a) * r, -0.05), V3(ru(-0.4, 0.4), ru(-0.4, 0.4), 1), ru(0.4, 0.9), ru(0.1, 0.18))
    make("GroundShards", bm, gem, 0.025, False, False, o)
    patch(o, 3.6, floor)
    stones(o, 4, 1.4, 3.2, mat=stone)
    drift("Mote", o, 22, lambda: card_bm(0.06, 0.06), mote, in_canopy(V3(0, 0, 3.5), 3.2, 2.5), 120, V3(0, 0, 0.8), 0.4, 2.0, 1.0, True)
    ROOT[0]["sway"] = 0.0


def t_gilded(o):
    gold_b = bark_mat("TRE_GoldBark", [(0.3, 0.13, 0.02), (0.66, 0.38, 0.05), (0.95, 0.68, 0.18), (1.0, 0.92, 0.6)], (3, 3, 0.6), 0.35)
    gold_l = leaf_mat("TRE_GoldLeaf", [(0.4, 0.2, 0.02), (0.82, 0.52, 0.07), (1.0, 0.8, 0.24), (1.0, 0.97, 0.76)], 0.36, 3.0, 0.7)
    coin = leaf_mat("TRE_Coin", [(0.45, 0.24, 0.03), (0.85, 0.58, 0.1), (1.0, 0.85, 0.32), (1.0, 0.98, 0.8)], 0.0, 1.0, 0.8)
    oil = leaf_mat("TRE_GoldOil", [OIL[0], OIL[1], OIL[2], SHEEN[0]], 0.4, 2.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.15, 0, 1.3), V3(-0.12, 0.05, 2.6), V3(0.05, 0, 3.3)], 4), taper(13, 0.55, 0.34), 10, 0.22)
    roots(bm, 0.55, 5)
    tips = []
    for k in range(5):
        a = k * TAU / 5 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.6, 3.1)), V3(math.cos(a) * 0.9, math.sin(a) * 0.9, 0.8), 2.3, 0.24, 1, 2, tips)
    make("Trunk", bm, gold_b, 0.05)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 5.6), 2.2, (1.15, 1.15, 0.82))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.35), ru(0.95, 1.35), (1, 1, 0.8))
    make("Canopy", bm, gold_l, 0.07)
    bm = bmesh.new()
    for p in tips[:12]:
        q = p + V3(ru(-0.4, 0.4), ru(-0.8, -0.4), -0.9)
        tube(bm, [q + V3(0, 0, 0.6), q], [0.01, 0.01], 4, 0.0)
        paste(bm, coin_bm(0.15), Euler((math.pi / 2, 0, ru(-0.6, 0.6))).to_matrix(), q)
    make("HangCoinsWire", bm, coin, 0.0, True)
    patch(o, 3.6, oil)
    bm = bmesh.new()
    for _ in range(70):
        a, r = ru(0, TAU), ru(0.7, 2.6) ** 1.0
        c = V3(math.cos(a) * r, math.sin(a) * r, 0.04 + ru(0, 0.18) * (1 - r / 2.6))
        paste(bm, coin_bm(0.15), Euler((ru(-0.4, 0.4), ru(-0.4, 0.4), ru(0, TAU))).to_matrix(), c)
    make("CoinPile", bm, coin, 0.015, False, False, o)
    drift("Coin", o, 14, lambda: coin_bm(0.14), coin, in_canopy(V3(0, 0, 5.0), 2.8, 0.8), 60, V3(0, 0, -2.6), 0.15, 9.0, 1.0)
    ROOT[0]["sway"] = 0.6


def t_hellfire(o):
    char = bark_mat("TRE_CharBark", [(0.02, 0.012, 0.012), (0.07, 0.04, 0.035), (0.14, 0.08, 0.06), (0.24, 0.14, 0.1)], (2.5, 2.5, 0.7),
                    0.4, None, (1.0, 0.45, 0.08), 2.6)
    fire = leaf_mat("TRE_HellFlame", [(0.5, 0.05, 0.01), (0.95, 0.3, 0.03), (1.0, 0.65, 0.12), (1.0, 0.96, 0.62)], 0.3, 2.4, 1.8, 1.3)
    soil = leaf_mat("TRE_Scorch", [(0.03, 0.015, 0.012), (0.09, 0.04, 0.03), (0.16, 0.07, 0.05), (0.26, 0.12, 0.07)], 0.3, 2.0)
    ember = glow("TRE_Ember", (1.0, 0.55, 0.12), 3.0, 1.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(-0.2, 0, 1.3), V3(0.2, 0.1, 2.6), V3(0, 0, 3.4)], 4), taper(13, 0.55, 0.3), 9, 0.3)
    roots(bm, 0.55, 6, 0.8, 1.7, 0.3)
    tips = []
    for k in range(4):
        a = k * TAU / 4 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.6, 3.2)), V3(math.cos(a) * 0.8, math.sin(a) * 0.8, 1.0), 2.3, 0.23, 1, 2, tips,
                 0.8, 0.65, 0.4, 0.2, 0.28)
    make("Trunk", bm, char, 0.045)
    for i, p in enumerate(tips):
        s = ru(1.1, 1.5)
        bm = bmesh.new()
        prof = [(0.01, -0.15), (0.42, 0.1), (0.5, 0.5), (0.36, 1.1), (0.16, 1.6), (0.01, 2.1)]
        lathe(bm, V3(0, 0, 0), [(r * s, z * s) for r, z in prof], 12, 0.3, 2.2, 1.2)
        fl = make(f"Flame{i}", bm, fire, 0.04, loc=p - V3(0, 0, 0.2))
        ph = random.randint(0, 9)
        for f, sz in ((1, 1.0), (6, 1.25), (11, 0.9), (16, 1.15), (21, 1.0)):
            tn.key(fl, f + ph, scale=(1.0 / sz ** 0.3, 1.0 / sz ** 0.3, sz), rot=(0, 0, (f / 20) * TAU * 0.25))
        tn.make_cyclic(fl)
    patch(o, 3.6, soil)
    stones(o, 5, 1.3, 3.2)
    drift("Ember", o, 26, lambda: card_bm(0.05, 0.08), ember, in_canopy(V3(0, 0, 4.6), 2.8, 1.2), 60, V3(0.2, 0, 2.2), 0.4, 3.0, 1.0, True)
    ROOT[0]["sway"] = 0.3


def t_frost(o):
    bark = bark_mat("TRE_FrostBark", [(0.18, 0.24, 0.34), (0.4, 0.5, 0.64), (0.66, 0.76, 0.88), (0.92, 0.96, 1.0)], (3, 3, 0.6))
    snow = leaf_mat("TRE_FrostSnow", [(0.26, 0.4, 0.66), (0.5, 0.66, 0.9), (0.78, 0.88, 1.0), (1.0, 1.0, 1.0)], 0.25, 2.0)
    ice = leaf_mat("TRE_Icicle", [(0.2, 0.5, 0.85), (0.45, 0.78, 1.0), (0.78, 0.95, 1.0), (1.0, 1.0, 1.0)], 0.1, 2.0, 0.9)
    flake = glow("TRE_Flake", (0.92, 0.97, 1.0), 1.4, 1.0)
    bm = bmesh.new()
    tube(bm, catmull([V3(0, 0, -0.2), V3(0.1, 0, 1.3), V3(-0.1, 0.05, 2.6), V3(0, 0, 3.3)], 4), taper(13, 0.5, 0.32), 9, 0.2)
    roots(bm, 0.5, 5)
    tips = []
    for k in range(5):
        a = k * TAU / 5 + ru(-0.3, 0.3)
        branches(bm, V3(0, 0, ru(2.5, 3.1)), V3(math.cos(a) * 0.9, math.sin(a) * 0.9, 0.85), 2.3, 0.22, 1, 2, tips)
    make("Trunk", bm, bark, 0.045)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 5.5), 2.1, (1.15, 1.15, 0.78))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.3), ru(0.95, 1.3), (1.05, 1.05, 0.72))
    make("Canopy", bm, snow, 0.065)
    bm = bmesh.new()
    for p in tips:
        for _ in range(3):
            q = p + V3(ru(-0.7, 0.7), ru(-0.7, 0.7), -0.25)
            shard(bm, q, V3(ru(-0.1, 0.1), ru(-0.1, 0.1), -1), ru(0.4, 0.9), ru(0.05, 0.09), 5)
    make("Icicles", bm, ice, 0.02, smooth=False)
    patch(o, 3.6, snow)
    stones(o, 4, 1.4, 3.2, mat=snow)
    drift("Flake", o, 40, lambda: card_bm(0.05, 0.05), flake, lambda: V3(ru(-3.4, 3.4), ru(-3.4, 3.4), ru(5.0, 8.0)), 120, V3(0.3, 0, -1.8), 0.45, 3.0, 1.0, True)
    ROOT[0]["sway"] = 0.6


def t_wisteria(o):
    bark = bark_mat("TRE_WistBark", [(0.05, 0.03, 0.04), (0.16, 0.1, 0.12), (0.3, 0.2, 0.22), (0.46, 0.34, 0.36)], (2, 2, 2))
    leaf = leaf_mat("TRE_WistLeaf", [(0.05, 0.12, 0.06), (0.14, 0.3, 0.12), (0.32, 0.5, 0.2), (0.6, 0.74, 0.36)], 0.38, 3.4)
    bloom = leaf_mat("TRE_WistBloom", [(0.2, 0.06, 0.36), (0.46, 0.2, 0.72), (0.74, 0.52, 0.96), (0.97, 0.88, 1.0)], 0.4, 4.5, 0.7)
    fly = glow("TRE_Firefly", (0.85, 1.0, 0.6), 3.0, 1.0)
    bm = bmesh.new()
    for ph in (0.0, 2.1, 4.2):
        pts = [V3(math.cos(z * 1.3 + ph) * 0.28, math.sin(z * 1.3 + ph) * 0.28, z) for z in (j / 12 * 3.2 - 0.2 for j in range(13))]
        tube(bm, pts, taper(13, 0.24, 0.15), 7, 0.2)
    roots(bm, 0.5, 5, 0.6, 1.3)
    arms = []
    for k in range(6):
        a = k * TAU / 6 + ru(-0.2, 0.2)
        d = V3(math.cos(a), math.sin(a), 0)
        pts = catmull([V3(0, 0, 2.8), d * 1.0 + V3(0, 0, 4.4), d * 2.2 + V3(0, 0, 5.0), d * 3.0 + V3(0, 0, 4.6)], 4)
        tube(bm, pts, taper(len(pts), 0.17, 0.05), 7, 0.2)
        arms.append(pts)
    make("Trunk", bm, bark, 0.045)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 5.5), 1.5, (1.4, 1.4, 0.42))
    for pts in arms:
        blob(bm, pts[8] + V3(0, 0, 0.45), ru(0.7, 0.9), (1.2, 1.2, 0.42), 0.3)
    make("Canopy", bm, leaf, 0.055)
    bm = bmesh.new()
    for _ in range(95):
        a, r = ru(0, TAU), ru(0.8, 3.5)
        top = V3(math.cos(a) * r, math.sin(a) * r, 5.3 - (r / 3.5) ** 2 * 0.9)
        L = ru(1.4, 2.8)
        prof = [(max(0.015, 0.34 * (1 - t) ** 0.7 * (1 + 0.14 * math.sin(t * 18))), -t * L) for t in (j / 15 for j in range(16))]
        prof.reverse()
        lathe(bm, top, prof, 9, 0.0)
    make("Racemes", bm, bloom, 0.03)
    patch(o, 3.6, GRASS_GND)
    bm = bmesh.new()
    for _ in range(50):
        a, r = ru(0, TAU), ru(0.8, 3.4)
        blob(bm, V3(math.cos(a) * r, math.sin(a) * r, 0.04), 0.07, (1, 1, 0.4), 0.0, 1, 1)
    make("Fallen", bm, bloom, 0.0, True, False, o)
    drift("Fly", o, 16, lambda: card_bm(0.06, 0.06), fly, in_canopy(V3(0, 0, 2.5), 3.4, 1.6), 120, V3(0, 0, 0.3), 1.1, 2.0, 1.0, True)
    ROOT[0]["sway"] = 1.0


def t_world(o):
    bark = bark_mat("TRE_WorldBark", [(0.04, 0.025, 0.02), (0.13, 0.08, 0.05), (0.26, 0.16, 0.09), (0.42, 0.28, 0.16)], (3.0, 3.0, 0.4), 0.5)
    leaf = leaf_mat("TRE_WorldLeaf", [(0.02, 0.12, 0.1), (0.05, 0.32, 0.22), (0.18, 0.58, 0.36), (0.6, 0.92, 0.62)], 0.34, 2.2)
    rune = glow("TRE_WorldRune", (0.45, 1.0, 0.9), 3.2, 1.0)
    mote = glow("TRE_WorldMote", (0.6, 1.0, 0.85), 3.0, 1.0)
    moss = leaf_mat("TRE_WorldMoss", [(0.03, 0.09, 0.05), (0.08, 0.22, 0.1), (0.2, 0.4, 0.16), (0.44, 0.64, 0.28)], 0.4, 4.0)
    bm = bmesh.new()
    trunk = catmull([V3(0, 0, -0.2), V3(0.2, 0, 2.0), V3(-0.15, 0.1, 4.0), V3(0, 0, 5.4)], 4)
    trunk_r = taper(len(trunk), 1.25, 0.75)
    tube(bm, trunk, trunk_r, 14, 0.12, 0.9)
    a0 = ru(0, TAU)
    for k in range(9):
        a = a0 + k * TAU / 9 + ru(-0.2, 0.2)
        d = V3(math.cos(a), math.sin(a), 0)
        reach = ru(2.6, 4.0)
        pts = catmull([d * 0.6 + V3(0, 0, 1.8), d * 1.5 + V3(0, 0, 0.9), d * (1.6 + reach * 0.5) + V3(0, 0, 0.55), d * (1.4 + reach) + V3(0, 0, -0.2)], 4)
        tube(bm, pts, taper(len(pts), 0.6, 0.06, 0.8), 8, 0.2)
    tips = []
    for k in range(7):
        a = k * TAU / 7 + ru(-0.25, 0.25)
        branches(bm, V3(0, 0, ru(4.6, 5.3)), V3(math.cos(a), math.sin(a), 0.75), 3.4, 0.4, 2, 2, tips, 0.75, 0.6, 0.25, 0.25, 0.15, 9)
    make("Trunk", bm, bark, 0.06)
    bm = bmesh.new()
    for ph in (0.0, 2.1, 4.2):
        pts = []
        for j in range(len(trunk) - 2):
            th = ph + j * 0.33
            pts.append(trunk[j] + V3(math.cos(th), math.sin(th), 0) * trunk_r[j] * 1.2)
        tube(bm, catmull(pts, 2), [0.075] * (2 * len(pts) - 1), 6, 0.0)
    make("Runes", bm, rune, 0.0)
    bm = bmesh.new()
    blob(bm, V3(0, 0, 9.0), 3.0, (1.3, 1.3, 0.62))
    for p in tips:
        blob(bm, p + V3(0, 0, 0.35), ru(1.1, 1.6), (1.1, 1.1, 0.72))
    make("Canopy", bm, leaf, 0.08)
    patch(o, 5.2, moss)
    stones(o, 6, 3.0, 5.0, (0.25, 0.5))
    tufts(o, 10, 3.0, 5.0, GRASS)
    drift("Mote", o, 30, lambda: card_bm(0.07, 0.07), mote, in_canopy(V3(0, 0, 4.0), 5.0, 3.0), 120, V3(0, 0, 0.7), 0.5, 2.0, 1.0, True)
    ROOT[0]["sway"] = 0.5


BUILDERS = [t_oak, t_pine, t_birch, t_willow, t_palm, t_sakura, t_maple, t_baobab, t_cypress, t_dead,
            t_olive, t_cliffpine, t_acacia, t_mushroom, t_crystal, t_gilded, t_hellfire, t_frost, t_wisteria, t_world]

# ================================================================== build
for i, (nm, fn) in enumerate(zip(NAMES, BUILDERS)):
    random.seed(100 + i)
    o = ORIGINS[i]
    CUR[0] = COLL[nm]
    PRE[0] = f"TRE_{nm}_"
    root = bpy.data.objects.new(f"TRE_{nm}_Root", None)
    root.empty_display_size = 0.5
    COLL[nm].objects.link(root)
    root.location = o
    root["sway"] = 1.2
    ROOT[0] = root
    fn(o)
    amp = math.radians(root["sway"])
    if amp > 0:
        ph = random.uniform(0, TAU)
        for f in range(1, 122, 15):
            t = (f - 1) / 120 * TAU
            tn.key(root, f, rot=(math.sin(t + ph) * amp * 0.6, math.sin(t * 2 + ph) * amp * 0.25 + math.cos(t + ph) * amp, 0))
        tn.make_cyclic(root)
    cu = bpy.data.curves.new(f"TRE_{nm}_Label", "FONT")
    cu.body = TITLES[i]
    cu.size = 0.75
    cu.align_x = "CENTER"
    cu.extrude = 0.02
    lb = bpy.data.objects.new(f"TRE_{nm}_Label", cu)
    COLL[nm].objects.link(lb)
    lb.data.materials.append(M_LABEL_T)
    lb.location = o + V3(0, -4.9 if nm != "WorldTree" else -6.0, 0.05)
    lb.rotation_euler = cam_rot
    print("TREE", nm, flush=True)

# ================================================================== stage
CUR[0] = COLL["Stage"]
cam_data = bpy.data.cameras.new("TRE_Cam")
cam = bpy.data.objects.new("TRE_Cam", cam_data)
COLL["Stage"].objects.link(cam)
cam_data.type = "ORTHO"
cam_data.ortho_scale = 92.0
cam_data.clip_end = 400
cam.location = GRID_CENTER + toward_cam * 120
cam.rotation_euler = cam_rot
scene.camera = cam
ld = bpy.data.lights.new("TRE_Sun", "SUN")
ld.energy = 2.6
sun = bpy.data.objects.new("TRE_Sun", ld)
sun.rotation_euler = Vector((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
COLL["Stage"].objects.link(sun)
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=160)
me = bpy.data.meshes.new("TRE_Ground")
bm.to_mesh(me)
bm.free()
ground = bpy.data.objects.new("TRE_Ground", me)
COLL["Stage"].objects.link(ground)
ground.location = GRID_CENTER
ground.data.materials.append(tn.flat_material("TRE_GroundMat", (0.1, 0.1, 0.11)))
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
    tn.setup_bloom(scene, "TRE_Bloom", threshold=1.3, strength=0.4)
    bloom = "on"
except Exception as e:  # noqa: BLE001
    bloom = f"skipped: {e}"
scene.frame_set(1)
n_obj = sum(len(c.objects) for c in COLL.values())
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("RESULT trees:", n_obj, "objects, bloom", bloom)
