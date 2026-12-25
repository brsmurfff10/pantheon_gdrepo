"""Flora kit for Roblox (Myth MMO world dressing): ~45 trees, palms, bushes, grass patches, rocks and pebbles in the
Myth leaf-card / faceted-stone cel language, built as ONE vertex-coloured mesh per asset for Roblox (no textures).

  blender -b --factory-startup -P scripts/build.py                   (saves flora_roblox.blend)
  blender -b flora_roblox.blend -P scripts/render_sheets.py -- <out_dir> [tile]
  python -X utf8 roblox/tools/flora_to_roblox.py                     (Flora.glb + FloraKit.lua)

Conventions (same as the dungeon kits): Blender metres, z up, pivot = ground centre (mesh origin at 0,0,0), colours
sRGB 0-255 in the scripts, stored LINEAR in the "Col" corner attribute; flat faces; the converter does metres x 3 =
studs and the axis swap. Every asset is one mesh object named exactly by its id in collection FLORA_<Id>, with custom
props flora_id / kind / biomes / trunk. Labels, the stand-in, ground, camera and sun are presentation only (never
exported: the exporter takes objects with a flora_id).

Leaves are opaque one-sided leaf polygons (5-8 verts) facing out of their twig clump and UP (the game camera looks
down at ~57 deg), crown cel bands baked per leaf from its place in the crown vs the sun; blades / fronds / fans are
two-sided by duplication (Roblox culls back faces); trunks, main limbs and rocks carry an inverted-hull ink outline
merged into the mesh. Twigs stay un-inked. No filler blobs anywhere.
"""
import math
import os
import sys
import zlib

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import flora_lib as fl  # noqa: E402
from flora_lib import (MB, SUN, SUNH, TAU, UP, V3, Leaf, banded, blade, card_shell, catmull, colour_leaves,  # noqa: E402
                       cone, emit_leaves, frond, grow, ink_hull, jitter, lin, mixc, newell, octa, petals, random,
                       rock, roots, ru, split_rock, star, stone_col, taper, tint, tube)

HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox"
OUT_BLEND = os.path.join(HERE, "flora_roblox.blend")
assert "myth_gamedev" not in OUT_BLEND

# ================================================================== palettes (sRGB 0-255: dark, mid, light, highlight)
LEAF = {
    "classic": [(40, 84, 40), (64, 122, 46), (106, 162, 58), (166, 204, 88)],
    "spring": [(62, 106, 32), (100, 148, 40), (148, 192, 58), (206, 228, 112)],
    "beech": [(46, 96, 44), (76, 134, 50), (122, 172, 62), (180, 212, 100)],
    "birch": [(84, 122, 40), (124, 164, 50), (170, 202, 76), (222, 236, 136)],
    "deep": [(30, 72, 44), (46, 104, 54), (80, 140, 66), (132, 180, 94)],
    "meadow2": [(58, 92, 36), (90, 128, 44), (134, 168, 62), (188, 206, 104)],
    "willow": [(44, 92, 66), (68, 126, 82), (110, 164, 104), (166, 204, 140)],
    "olive": [(72, 86, 68), (104, 122, 94), (146, 162, 128), (194, 206, 176)],
    "silver": [(120, 132, 120), (156, 168, 152), (190, 200, 184), (224, 230, 216)],
    "acacia": [(70, 92, 40), (98, 124, 50), (136, 158, 70), (182, 196, 108)],
    "pink": [(184, 88, 124), (226, 132, 168), (246, 178, 204), (255, 226, 236)],
    "gold": [(176, 108, 24), (218, 154, 32), (242, 198, 66), (255, 232, 142)],
    "red": [(124, 22, 26), (178, 38, 32), (222, 74, 42), (250, 140, 92)],
    "burning": [(132, 20, 30), (188, 32, 34), (230, 62, 44), (255, 124, 84)],
    "cypress": [(22, 56, 42), (34, 78, 52), (54, 106, 64), (90, 140, 84)],
    "pine": [(22, 56, 58), (32, 80, 70), (50, 110, 86), (88, 148, 110)],
    "juniper": [(44, 86, 90), (62, 112, 108), (94, 146, 134), (146, 188, 168)],
    "tamarisk": [(112, 128, 114), (146, 162, 144), (180, 194, 174), (216, 226, 204)],
    "ghost": [(112, 102, 128), (146, 136, 162), (184, 176, 198), (222, 216, 232)],
    "box": [(30, 70, 38), (44, 98, 46), (72, 132, 56), (120, 172, 80)],
    "palm": [(48, 96, 40), (76, 132, 48), (118, 170, 62), (172, 208, 96)],
    "fan": [(44, 102, 62), (66, 136, 74), (104, 170, 90), (156, 204, 126)],
    "snow": [(176, 196, 220), (212, 226, 242), (236, 244, 252), (255, 255, 255)],
}
BARK = {
    "brown": [(62, 44, 32), (90, 62, 44), (120, 86, 60), (152, 114, 82)],
    "grey": [(74, 72, 70), (102, 98, 94), (134, 130, 122), (168, 162, 152)],
    "birch": [(158, 156, 150), (198, 196, 188), (228, 226, 218), (246, 244, 238)],
    "warm": [(70, 44, 30), (102, 66, 42), (138, 94, 60), (172, 126, 84)],
    "olive": [(82, 76, 64), (112, 104, 88), (144, 136, 116), (174, 166, 144)],
    "dead": [(92, 88, 86), (124, 120, 116), (156, 152, 146), (188, 184, 176)],
    "charred": [(20, 18, 20), (34, 30, 32), (50, 44, 44), (68, 60, 58)],
    "ghost": [(152, 148, 160), (186, 182, 192), (214, 210, 220), (236, 234, 242)],
    "palm": [(96, 72, 50), (128, 98, 68), (160, 128, 90), (190, 160, 118)],
    "palmdk": [(74, 54, 38), (100, 76, 52), (128, 100, 70), (152, 124, 90)],
    "stem": [(70, 60, 40), (96, 84, 54), (124, 110, 70), (150, 138, 92)],
}
STONE = {
    "granite": [(84, 84, 90), (112, 112, 118), (144, 144, 148), (180, 180, 180)],
    "cool": [(74, 80, 92), (102, 110, 122), (134, 142, 152), (170, 176, 184)],
    "warm": [(96, 86, 76), (126, 114, 100), (158, 146, 128), (190, 180, 160)],
    "pale": [(132, 128, 120), (166, 162, 152), (196, 192, 182), (224, 220, 210)],
    "sand": [(150, 102, 64), (186, 136, 88), (214, 170, 116), (240, 208, 154)],
    "sandcut": [(196, 150, 104), (222, 182, 132), (240, 208, 160), (252, 230, 190)],
    "dark": [(34, 32, 42), (50, 48, 60), (72, 70, 84), (100, 98, 114)],
    "snow": [(184, 200, 222), (214, 226, 242), (236, 244, 252), (255, 255, 255)],
}
MOSS = [(52, 90, 42), (72, 118, 50), (102, 150, 60), (144, 186, 86)]
LICHEN = [(126, 124, 80), (156, 154, 98), (184, 180, 120), (212, 208, 150)]
MARK = (52, 48, 50)
EMBER = [(220, 70, 20), (255, 110, 28), (255, 160, 50)]

# ================================================================== trees
TREE_BASE = dict(trunk_h=2.6, trunk_r=0.24, lean=0.25, mains=4, main_h=(2.2, 2.6), main_ang=(0.55, 0.85), main_len=2.4,
                 depth=2, kids=(2, 3), spread=0.75, shrink=0.68, bend=0.2, up=0.15, droop=0.0, leaf_r=0.65, along=False,
                 pal="classic", bark="brown", cards=34, card_len=0.62, wr=0.6, shape="pointed", mix=0.0, mix_pal=None,
                 leader=True, H=7.5, budget=2500, top=False, wob=0.12, ink_depth=2, inner=0.25, ink=0.055, stems=None,
                 face_up=0.9, roots=3, leafless=False, cracks=0.0, strands=0, max_leaves=99999)


class Parts:
    def __init__(self, bark):
        self.wood, self.twig, self.plain = MB(), MB(), MB()
        self.leaves = []
        self.band = banded(bark, 0.1)
        self.barkf = lambda i, k: self.band


def finish(T, H, budget, ink, trunk_r, scale=True, leaf_cap=99999, spread=0.28):
    """Scale to height H, colour + emit leaves within the tri budget (wood is counted twice: its ink hull), merge."""
    zs = [v.z for v in T.wood.v + T.twig.v + T.plain.v] + [l.c.z + l.L * 0.5 for l in T.leaves]
    k = H / max(zs) if scale else 1.0
    for mb in (T.wood, T.twig, T.plain):
        mb.scale(k)
    for l in T.leaves:
        l.c = l.c * k
        l.L *= k
        l.W *= k
    colour_leaves(T.leaves, spread)
    fixed = T.wood.tris() * (2 if ink else 1) + T.twig.tris() + T.plain.tris()
    leaf_mb = MB()
    n = emit_leaves(leaf_mb, T.leaves[:leaf_cap] if leaf_cap < len(T.leaves) else T.leaves, int(budget * 0.985) - fixed)
    out = MB()
    out.extend(T.wood)
    if ink:
        out.extend(ink_hull(T.wood, ink))
    out.extend(T.twig)
    out.extend(T.plain)
    out.extend(leaf_mb)
    return out, dict(leaves=n, trunk=trunk_r * k)


def broadleaf(**spec):
    C = dict(TREE_BASE, **spec)
    T = Parts(BARK[C["bark"]])
    if C["bark"] == "birch":
        T.barkf = lambda i, k: (MARK if random.random() < 0.16 else T.band)
    if C["cracks"]:
        cols = set(random.sample(range(7), 3))
        T.barkf = lambda i, k: (jitter(EMBER[min(2, int(ru(0, 3)))], 0.04) if (k in cols and random.random() < C["cracks"])
                                else T.band)
    twigs = []
    stems = C["stems"] or [(0.0, 0.0, 1.0)]
    trunk_r = C["trunk_r"]
    for sx, sy, hs in stems:
        base = V3(sx, sy, 0)
        H, R = C["trunk_h"] * hs, C["trunk_r"] * hs ** 0.5
        lean = base.normalized() * C["lean"] * hs if base.length > 0 else V3(ru(-1, 1), ru(-1, 1), 0).normalized() * C["lean"]
        trunk = catmull([base + V3(0, 0, -0.2), base + lean * 0.2 + V3(0, 0, H * 0.35), base + lean * 0.6 + V3(ru(-0.1, 0.1), 0, H * 0.7),
                         base + lean + V3(0, 0, H)], 2)
        tube(T.wood, trunk, taper(len(trunk), R, R * 0.62), 6, C["wob"], T.barkf, cap=C["leafless"])
        if C["roots"]:
            roots(T.wood, R * 1.4, C["roots"] if len(stems) == 1 else 2, T.barkf, 0.35, 0.7)

        def at_h(h, trunk=trunk, H=H):
            return trunk[min(len(trunk) - 1, int(len(trunk) * h / H))]
        for k in range(C["mains"]):
            az = k * TAU / C["mains"] + ru(-0.3, 0.3)
            if base.length > 0:
                az = math.atan2(lean.y, lean.x) + (k / max(1, C["mains"] - 1) - 0.5) * 2.4
            ang = ru(*C["main_ang"])
            d = V3(math.cos(az) * math.sin(ang), math.sin(az) * math.sin(ang), math.cos(ang))
            grow(T, at_h(ru(*C["main_h"]) * hs), d, C["main_len"] * ru(0.85, 1.1), R * 0.62, C["depth"], C, twigs)
        if C["leader"] and C["mains"]:
            grow(T, trunk[-1], (V3(0, 0, 1) + lean * 0.5).normalized(), C["main_len"] * 0.9, R * 0.55, C["depth"], C, twigs)
    spots = []
    for pts in twigs:
        spots.append(pts[-1])
        if C["along"]:
            spots.append(pts[len(pts) // 2])
    if not C["leafless"]:
        pal = LEAF[C["pal"]]
        for p in spots:
            r = C["leaf_r"] * ru(0.65, 1.3)
            nc = C["cards"]
            n2 = int(nc * C["mix"])
            ni = int(nc * C["inner"])
            card_shell(T, p, r, nc - n2, C["card_len"], C["wr"], C["shape"], pal, 1.0 if C["top"] else 0.5, C["top"], face_up=C["face_up"])
            if n2:
                card_shell(T, p, r, n2, C["card_len"], C["wr"], C["shape"], LEAF[C["mix_pal"]], 0.5, C["top"], face_up=C["face_up"])
            if ni:
                card_shell(T, p, r, ni, C["card_len"], C["wr"], C["shape"], pal, 0.3, False, inner=True, face_up=C["face_up"])
        if C["strands"]:
            hang_strands(T, spots, C)
    random.shuffle(T.leaves)
    return T, C, trunk_r


def hang_strands(T, spots, C):
    """Weeping curtains: chains of narrow cards hanging from the twig tips, facing out and up."""
    pal = LEAF[C["pal"]]
    for p in [q + V3(ru(-0.3, 0.3), ru(-0.3, 0.3), ru(-0.2, 0.1)) for q in spots for _ in range(C.get("strand_n", 1))]:
        out = V3(p.x, p.y, 0)
        out = out.normalized() if out.length > 1e-3 else V3(1, 0, 0)
        Ls = ru(0.6, 1.0) * C["strands"]
        n = max(3, int(Ls / (C["card_len"] * 0.55)))
        for j in range(n):
            t = j / n
            c = p + out * (0.12 + 0.25 * t) * Ls * 0.4 + V3(ru(-0.06, 0.06), ru(-0.06, 0.06), -Ls * t)
            nn = (out + UP * 0.6 + V3(ru(-0.3, 0.3), ru(-0.3, 0.3), 0)).normalized()
            T.leaves.append(Leaf(c, nn, C["card_len"] * ru(0.85, 1.15), C["card_len"] * C["wr"], C["shape"], pal,
                                 t=V3(0, 0, -1) + out * 0.25, bias=-0.1))


def tree_asset(**spec):
    T, C, tr = broadleaf(**spec)
    return finish(T, C["H"], C["budget"], C["ink"], tr, leaf_cap=C["max_leaves"])


# ------------------------------------------------------------------ conifers
def bough(mb, root, az, L, droop, W, segs, colf, lift=0.0, prof=None):
    d = V3(math.cos(az), math.sin(az), 0)
    pts = [root + d * (L * i / segs) + V3(0, 0, L * (0.14 * i / segs - droop * (i / segs) ** 2) + lift) for i in range(segs + 1)]
    side_w = prof or (lambda t: 1.0 - 0.65 * t)
    for i in range(segs):
        t = i / segs
        dv = pts[i + 1] - pts[i]
        side = dv.normalized().cross(UP).normalized()
        w = W * side_w(t)
        for s in (1, -1):
            tip = pts[i] + dv * 1.5 + side * s * w + V3(0, 0, -w * 0.28)
            mb.poly([pts[i], tip, pts[i + 1]], colf(t, s, d), facing=UP)


def pine(H=8.5, tiers=10, Rmax=2.6, budget=2500, snow=False, trunk_r=0.3, pal="pine", ink=0.055, two_layer=True):
    T = Parts(BARK["warm"])
    trunk = catmull([V3(0, 0, -0.2), V3(0.04, 0, H * 0.35), V3(-0.03, 0.02, H * 0.7), V3(0, 0, H * 0.96)], 2)
    tube(T.wood, trunk, taper(len(trunk), trunk_r, 0.04), 6, 0.08, T.barkf)
    roots(T.wood, trunk_r * 1.3, 3, T.barkf, 0.3, 0.55)
    P = LEAF[pal]
    S = LEAF["snow"]
    z0 = H * 0.14
    ztop = H * 0.9
    for i in range(tiers):
        f = i / (tiers - 1)
        z = z0 + (ztop - z0) * f ** 0.92
        R = Rmax * (1 - f) ** 0.85 + 0.3
        nb = max(5, min(9, round(R * 3.0)))
        a0 = ru(0, TAU)
        segs = 5 if R > 1.0 else 4

        def colf(t, s, d, f=f, lay=0.0):
            v = 0.18 + 0.6 * t + 0.22 * d.dot(SUNH) + 0.18 * f + lay + ru(-0.1, 0.1)
            return jitter(P[fl.band_idx(v)], 0.04)

        def snowf(t, s, d, f=f):
            v = 0.45 + 0.4 * t + 0.25 * d.dot(SUNH) + ru(-0.08, 0.08)
            return S[max(1, fl.band_idx(v))]
        for k in range(nb):
            az = a0 + k * TAU / nb + ru(-0.15, 0.15)
            L = R * ru(0.9, 1.08)
            dr = ru(0.18, 0.28)
            W = 0.26 + 0.14 * R
            bough(T.plain, V3(0, 0, z), az, L, dr, W, segs, colf)
            if snow:
                bough(T.plain, V3(0, 0, z), az, L * 0.7, dr * 1.1, W * 0.78, max(3, segs - 2), snowf, lift=0.06)
        if two_layer and R > 0.7:
            for k in range(max(4, nb - 2)):
                az = a0 + (k + 0.5) * TAU / max(4, nb - 2) + ru(-0.15, 0.15)
                bough(T.plain, V3(0, 0, z + 0.22), az, R * 0.62, 0.22, 0.24 + 0.1 * R, 3, lambda t, s, d, f=f: colf(t, s, d, f, 0.12))
    # leader tip
    for k in range(4):
        az = k * TAU / 4 + ru(-0.2, 0.2)
        d = V3(math.cos(az) * 0.35, math.sin(az) * 0.35, 1).normalized()
        top = V3(0, 0, ztop)
        tip = top + d * (H - ztop) * 1.05
        side = d.cross(UP).normalized() if abs(d.z) < 0.999 else V3(1, 0, 0)
        tri = [top + side * 0.22, tip, top - side * 0.22]
        T.plain.poly2(tri, P[2], P[1])
    if snow:
        tri_top = V3(0, 0, H * 1.0)
        fl.cone(T.plain, V3(0, 0, ztop + 0.1), UP, H - ztop, 0.18, 4, (S[1], S[3]))
    return finish(T, H, budget, ink, trunk_r, scale=False)


def cypress(H=9.5, Rm=1.65, budget=2500):
    T = Parts(BARK["warm"])
    trunk = catmull([V3(0, 0, -0.2), V3(0.02, 0, H * 0.3), V3(-0.02, 0, H * 0.6), V3(0, 0, H * 0.82)], 2)
    tube(T.wood, trunk, taper(len(trunk), 0.24, 0.05), 6, 0.06, T.barkf)
    roots(T.wood, 0.3, 3, T.barkf, 0.25, 0.4)
    z0 = 0.8

    def env(s):
        return Rm * (1 - s) ** 0.8 * min(1.0, s * 3.0 + 0.55)
    # steep twigs up the spire carry the cards
    spots = []
    for k in range(16):
        s = ru(0.05, 0.85)
        z = z0 + (H - z0) * s
        az = ru(0, TAU)
        d = V3(math.cos(az) * 0.45, math.sin(az) * 0.45, 1).normalized()
        p0 = V3(0, 0, z)
        p1 = p0 + V3(math.cos(az), math.sin(az), 0) * env(s) * 0.7 + V3(0, 0, 0.6)
        tube(T.twig, [p0, (p0 + p1) / 2 + V3(0, 0, 0.1), p1], [0.05, 0.035, 0.02], 3, 0, T.barkf)
        spots.append(p1)
    P = LEAF["cypress"]
    for _ in range(900):
        s = ru(0, 1) ** 0.9
        z = z0 + (H - z0) * s
        r = env(s)
        u = ru(0.12, 1.0) ** 0.5
        az = ru(0, TAU)
        out = V3(math.cos(az), math.sin(az), 0)
        c = V3(0, 0, z) + out * r * u
        nn = (out * 0.85 + UP * 0.6 + V3(ru(-0.2, 0.2), ru(-0.2, 0.2), 0)).normalized()
        L = ru(0.34, 0.46)
        T.leaves.append(Leaf(c, nn, L, L * 0.5, "pointed", P, inner=u < 0.6, t=UP + out * 0.4))
    return finish(T, H, budget, 0.05, 0.24, scale=False)


# ------------------------------------------------------------------ palms
def palm_trunk(T, pts, r0, r1, sides=6):
    light, dark = banded(BARK["palm"], 0.08), banded(BARK["palmdk"], 0.08)
    radii = [(r0 + (r1 - r0) * i / (len(pts) - 1)) * (1.08 if i % 2 else 0.94) for i in range(len(pts))]
    tube(T.wood, pts, radii, sides, 0.0, lambda i, k: light if i % 2 == 0 else dark, cap=False)


def palm_date(H=9.0, budget=2500):
    T = Parts(BARK["palm"])
    lean = V3(ru(-1, 1), ru(-1, 1), 0).normalized()
    ctrl = [V3(0, 0, -0.2), lean * 0.25 + V3(0, 0, H * 0.3), lean * 0.85 + V3(0, 0, H * 0.62), lean * 1.35 + V3(0, 0, H * 0.9)]
    pts = catmull(ctrl, 8)
    palm_trunk(T, pts, 0.34, 0.24)
    top = pts[-1]
    # boot: old frond stubs under the crown
    for k in range(8):
        az = k * TAU / 8 + ru(-0.2, 0.2)
        d = V3(math.cos(az), math.sin(az), ru(-0.5, 0.2))
        cone(T.wood, top + V3(0, 0, -0.35 + ru(-0.1, 0.1)), d, 0.45, 0.08, 3, (BARK["palmdk"][1], BARK["palm"][2]))
    P = LEAF["palm"]
    nf = 12
    a0 = ru(0, TAU)
    for k in range(nf):
        az = a0 + k * TAU / nf + ru(-0.15, 0.15)
        el = [0.75, 0.35, 0.05, -0.25][k % 4] + ru(-0.1, 0.1)
        d = V3(math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el))
        L = ru(4.0, 4.6)
        segs = 12
        sp = []
        for i in range(segs + 1):
            s = i / segs
            sp.append(top + d * (L * s) + V3(0, 0, -1.4 * L * 0.3 * s * s))
        sun = math.cos(az) * SUNH.x + math.sin(az) * SUNH.y

        def colf(t, s, sun=sun):
            v = 0.2 + 0.5 * t + 0.25 * sun + ru(-0.1, 0.1)
            return jitter(P[fl.band_idx(v)], 0.04)
        tube(T.twig, sp[:3], [0.06, 0.05, 0.04], 3, 0.0, lambda i, k: banded(BARK["stem"]), cap=False)
        frond(T.plain, sp, 0.95, colf, droop=0.55, two=True, start=1, back=0.78, lean=1.5)
    # date clusters
    for k in range(3):
        az = a0 + k * TAU / 3 + 0.5
        c0 = top + V3(math.cos(az) * 0.4, math.sin(az) * 0.4, -0.55)
        tube(T.twig, [top + V3(0, 0, -0.2), c0], [0.035, 0.03], 3, 0, lambda i, k: banded(BARK["stem"]), cap=False)
        for j in range(8):
            c = c0 + V3(ru(-0.18, 0.18), ru(-0.18, 0.18), ru(-0.45, 0.0))
            octa(T.plain, c, ru(0.07, 0.09), jitter((196, 104, 40) if j % 3 else (150, 70, 30), 0.06), 1.3)
    return finish(T, H + 0.6, budget, 0.055, 0.34, scale=False)


def fan(mb, c, nrm, out, R, pleats, pal, span=3.6):
    """Pleated fan leaf: ridges / valleys alternate, ridge tips split into spikes; two-sided."""
    nrm = nrm.normalized()
    out = (out - nrm * out.dot(nrm)).normalized()
    side = nrm.cross(out)
    pts, cols = [], []
    m = pleats * 2
    for k in range(m + 1):
        a = -span / 2 + span * k / m
        ridge = k % 2 == 0
        rr = R * (1.0 if ridge else 0.72) * ru(0.92, 1.05)
        p = c + (out * math.cos(a) + side * math.sin(a)) * rr + nrm * (0.07 if ridge else -0.05) * R
        pts.append(p)
        cols.append(pal[3] if ridge and math.cos(a) > 0.2 else pal[2] if ridge else pal[1])
    for k in range(m):
        tri = [c, pts[k], pts[k + 1]]
        cl = [pal[0], cols[k], cols[k + 1]]
        mb.poly(tri, cl, facing=nrm)
        mb.poly(tri, [tint(x, 0.78) for x in cl], facing=-nrm)


def palm_small(H=3.4, budget=2500):
    T = Parts(BARK["palm"])
    lean = V3(ru(-1, 1), ru(-1, 1), 0).normalized() * 0.2
    pts = catmull([V3(0, 0, -0.2), lean * 0.4 + V3(0, 0, 0.9), lean + V3(0, 0, 1.9)], 3)
    palm_trunk(T, pts, 0.17, 0.13)
    top = pts[-1]
    P = LEAF["fan"]
    nf = 11
    a0 = ru(0, TAU)
    for k in range(nf):
        az = a0 + k * TAU / nf + ru(-0.2, 0.2)
        el = ru(0.55, 1.35)
        d = V3(math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el))
        L = ru(0.9, 1.3)
        end = top + d * L
        tube(T.twig, [top, top + d * L * 0.5 + V3(0, 0, 0.05), end], [0.035, 0.03, 0.025], 3, 0,
             lambda i, k: banded(BARK["stem"]), cap=False)
        out = V3(d.x, d.y, 0).normalized()
        nrm = (UP * 0.8 + out * 0.9 + V3(ru(-0.2, 0.2), ru(-0.2, 0.2), 0)).normalized()
        sun = out.dot(SUNH)
        pal = [jitter(P[0]), jitter(P[1]), jitter(P[2] if sun > -0.3 else P[1]), jitter(P[3] if sun > 0 else P[2])]
        fan(T.plain, end, nrm, out, ru(0.85, 1.05), 7, pal)
    return finish(T, H, budget, 0.05, 0.17, scale=True)


# ------------------------------------------------------------------ acacia
def acacia(H=6.8, budget=2500):
    C = dict(TREE_BASE, depth=1, kids=(2, 3), spread=0.55, shrink=0.7, up=0.12, droop=0.0, bend=0.18, ink_depth=1)
    T = Parts(BARK["warm"])
    lean = V3(ru(-1, 1), ru(-1, 1), 0).normalized() * 0.35
    trunk = catmull([V3(0, 0, -0.2), lean * 0.3 + V3(0, 0, 1.0), lean + V3(0, 0, 2.2)], 2)
    tube(T.wood, trunk, taper(len(trunk), 0.26, 0.18), 7, 0.12, T.barkf, cap=False)
    roots(T.wood, 0.36, 3, T.barkf, 0.3, 0.6)
    twigs = []
    for k in range(4):
        az = k * TAU / 4 + ru(-0.35, 0.35)
        ang = ru(0.55, 0.85)
        d = V3(math.cos(az) * math.sin(ang), math.sin(az) * math.sin(ang), math.cos(ang))
        grow(T, trunk[-1], d, ru(2.4, 2.9), 0.15, 1, C, twigs)
    tips = [p[-1] for p in twigs]
    zc = sum(p.z for p in tips) / len(tips) + 0.35
    P = LEAF["acacia"]
    for p in tips:
        q = V3(p.x * 1.08, p.y * 1.08, zc + (p.z - zc) * 0.25)
        tube(T.twig, [p, (p + q) / 2 + V3(0, 0, 0.05), q], [0.03, 0.025, 0.02], 3, 0, T.barkf)
        R = ru(1.3, 1.6)
        for layer, (dz, n, inner) in enumerate(((0.0, 70, False), (-0.28, 34, True))):
            for _ in range(n):
                a, r = ru(0, TAU), R * ru(0, 1) ** 0.5
                c = q + V3(math.cos(a) * r, math.sin(a) * r, dz + ru(-0.1, 0.12) - 0.22 * (r / R) ** 2)
                nn = (UP + V3(ru(-0.3, 0.3), ru(-0.3, 0.3), 0) + V3(math.cos(a), math.sin(a), 0) * 0.25 * (r / R)).normalized()
                L = ru(0.48, 0.6)
                T.leaves.append(Leaf(c, nn, L, L * 0.55, "ovate", P, inner=inner))
    return finish(T, H, budget, 0.055, 0.26, scale=True, spread=0.12)


# ================================================================== bushes
BUSH_BASE = dict(stems=7, stem_ang=(0.25, 0.85), stem_len=1.0, depth=1, kids=(2, 3), spread=0.7, shrink=0.7, bend=0.2, up=0.2,
                 droop=0.0, leaf_r=0.42, along=True, cards=20, card_len=0.3, wr=0.6, shape="round", pal="classic", bark="brown",
                 H=1.3, budget=1200, inner=0.3, ink_depth=9, wob=0.0, extras=None, face_up=0.8)


def bush_asset(**spec):
    C = dict(BUSH_BASE, **spec)
    T = Parts(BARK[C["bark"]])
    fl.SIDES.update({1: 3, 0: 3})
    fl.SEGS.update({1: 2, 0: 1})
    twigs = []
    a0 = ru(0, TAU)
    for k in range(C["stems"]):
        az = a0 + k * TAU / C["stems"] + ru(-0.3, 0.3)
        ang = ru(*C["stem_ang"])
        base = V3(math.cos(az) * ru(0, 0.15), math.sin(az) * ru(0, 0.15), -0.05)
        d = V3(math.cos(az) * math.sin(ang), math.sin(az) * math.sin(ang), math.cos(ang))
        grow(T, base, d, C["stem_len"] * ru(0.8, 1.1), 0.04, C["depth"], C, twigs)
    spots = []
    for pts in twigs:
        spots.append(pts[-1])
        if C["along"]:
            spots.append(pts[len(pts) // 2])
    pal = LEAF[C["pal"]]
    for p in spots:
        r = C["leaf_r"] * ru(0.7, 1.25)
        card_shell(T, p, r, C["cards"], C["card_len"], C["wr"], C["shape"], pal, 0.6, face_up=C["face_up"])
        card_shell(T, p, r, int(C["cards"] * C["inner"]), C["card_len"], C["wr"], C["shape"], pal, 0.3, inner=True,
                   face_up=C["face_up"])
    if C["extras"]:
        C["extras"](T, spots)
    random.shuffle(T.leaves)
    return finish(T, C["H"], C["budget"], 0.0, 0.0)


def berries(T, spots):
    for p in random.sample(spots, min(14, len(spots))):
        for _ in range(2):
            c = p + V3(ru(-0.25, 0.25), ru(-0.25, 0.25), ru(-0.2, 0.15))
            octa(T.plain, c, ru(0.045, 0.06), jitter((206, 34, 44), 0.08))


def lilac_cones(T, spots):
    hi = sorted(spots, key=lambda p: -p.z)[:14]
    pal = LEAF.get("lilacf", [(116, 66, 156), (156, 100, 196), (196, 150, 230), (232, 206, 248)])
    for p in hi:
        d = (V3(p.x, p.y, 0) * 0.4 + UP).normalized()
        cone(T.plain, p + V3(0, 0, 0.1), d, ru(0.32, 0.42), 0.11, 5, (pal[1], pal[3]))


def tamarisk_plumes(T, spots):
    for p in random.sample(spots, min(12, len(spots))):
        d = (V3(p.x, p.y, 0) * 0.6 + UP).normalized()
        cone(T.plain, p, d, ru(0.3, 0.4), 0.07, 4, ((214, 150, 176), (244, 206, 222)))


def juniper(H=0.85, budget=1200):
    T = Parts(BARK["warm"])
    P = LEAF["juniper"]
    a0 = ru(0, TAU)
    for layer, (n, el, L, z) in enumerate(((11, 0.12, 1.35, 0.12), (8, 0.35, 1.0, 0.3), (5, 0.7, 0.6, 0.45))):
        for k in range(n):
            az = a0 + k * TAU / n + layer * 0.4 + ru(-0.2, 0.2)

            def colf(t, s, d, layer=layer):
                v = 0.15 + 0.5 * t + 0.22 * d.dot(SUNH) + 0.14 * layer + ru(-0.12, 0.12)
                return jitter(P[fl.band_idx(v)], 0.04)
            Lk = L * ru(0.85, 1.15)
            root = V3(math.cos(az) * 0.1, math.sin(az) * 0.1, z)
            pts = [root + V3(math.cos(az), math.sin(az), 0) * (Lk * i / 4) + V3(0, 0, Lk * (math.sin(el) * i / 4 - 0.35 * (i / 4) ** 2))
                   for i in range(5)]
            tube(T.twig, pts[:3], [0.04, 0.03, 0.02], 3, 0, T.barkf, cap=False)
            for i in range(4):
                t = i / 4
                dv = pts[i + 1] - pts[i]
                side = dv.normalized().cross(UP).normalized()
                w = (0.3 - 0.18 * t) * (1.0 if layer == 0 else 0.85)
                for s in (1, -1):
                    for j in (0.0, 0.5):
                        a = pts[i] + dv * j
                        tip = a + dv * 1.1 + side * s * w + V3(0, 0, -w * 0.15)
                        T.plain.poly([a, tip, a + dv * 0.5], colf(t + j / 4, s, V3(math.cos(az), math.sin(az), 0)), facing=UP)
    return finish(T, H, budget, 0.0, 0.0)


# ================================================================== grass patches
def scatter(r, n, rmin=0.0):
    out = []
    for i in range(n):
        a = i * 2.399963 + ru(-0.3, 0.3)
        rr = r * math.sqrt((i + 0.5) / n) * ru(0.85, 1.1)
        rr = max(rr, rmin)
        out.append(V3(math.cos(a) * rr, math.sin(a) * rr, 0))
    return out


def gcol(base, k=0.07):
    return tuple(jitter(c, k) for c in base)


def tuft(mb, c, n, h, w, bend, cols, spread=0.12, lean=0.25, segs=2):
    a0 = ru(0, TAU)
    tips = []
    for j in range(n):
        az = a0 + j * TAU / n + ru(-0.4, 0.4)
        b = c + V3(ru(-spread, spread), ru(-spread, spread), -0.02)
        tips.append(blade(mb, b, az, h * ru(0.75, 1.15), w * ru(0.85, 1.15), bend * ru(0.7, 1.2), gcol(cols), segs,
                          lean=lean * ru(0.5, 1.2)))
    return tips


GR_MEADOW = ((44, 84, 32), (86, 140, 48), (156, 202, 84))
GR_TALL = ((50, 88, 34), (98, 148, 54), (176, 206, 104))
GR_SAV = ((120, 92, 40), (190, 152, 64), (236, 210, 126))
GR_FROST = ((112, 132, 150), (176, 194, 210), (230, 240, 250))
GR_EMBER = ((22, 12, 14), (112, 20, 18), (255, 116, 34))
GR_LAV = ((76, 96, 80), (118, 140, 116), (168, 186, 160))
GR_ASPH = ((86, 98, 80), (130, 140, 116), (182, 188, 160))


def grass_meadow(H=None):
    mb = MB()
    for c in scatter(1.15, 16):
        tuft(mb, c, 5, ru(0.28, 0.45), 0.11, 0.35, GR_MEADOW)
    return mb, {}


def grass_tall(H=None):
    mb = MB()
    for c in scatter(1.1, 10):
        tips = tuft(mb, c, 6, ru(0.75, 1.05), 0.085, 0.55, GR_TALL, lean=0.15)
        for tp in tips[:1]:
            cone(mb, tp - V3(0, 0, 0.02), UP + V3(ru(-0.3, 0.3), ru(-0.3, 0.3), 0), 0.16, 0.025, 3, ((150, 140, 80), (214, 200, 130)))
    return mb, {}


FLOWERS = [((250, 250, 244), (250, 210, 60)), ((255, 214, 56), (230, 140, 30)), ((120, 150, 236), (250, 240, 160)),
           ((240, 130, 170), (250, 230, 120)), ((176, 116, 220), (250, 230, 120))]


def grass_wildflowers(H=None):
    mb = MB()
    for c in scatter(1.15, 11):
        tuft(mb, c, 5, ru(0.25, 0.42), 0.08, 0.35, GR_MEADOW)
    for i, c in enumerate(scatter(1.1, 15)):
        c = c + V3(ru(-0.15, 0.15), ru(-0.15, 0.15), 0)
        h = ru(0.35, 0.55)
        top = c + V3(ru(-0.06, 0.06), ru(-0.06, 0.06), h)
        side = V3(0.02, 0, 0)
        mb.poly2([c - side, c + side, top], [GR_MEADOW[0], GR_MEADOW[0], GR_MEADOW[1]])
        pc, cc = FLOWERS[i % len(FLOWERS)]
        petals(mb, top, 5, ru(0.07, 0.09), jitter(pc, 0.04), (UP + V3(ru(-0.3, 0.3), ru(-0.3, 0.3), 0)).normalized(), 0.15, cc)
    return mb, {}


def grass_ferns(H=None):
    mb = MB()
    P = [(44, 96, 44), (70, 130, 52), (110, 168, 66), (162, 204, 100)]
    for c in scatter(0.75, 3):
        a0 = ru(0, TAU)
        for j in range(7):
            az = a0 + j * TAU / 7 + ru(-0.25, 0.25)
            out = V3(math.cos(az), math.sin(az), 0)
            L = ru(0.75, 1.0)
            pts = [c + out * (L * t) + UP * (L * (1.1 * t - 0.95 * t * t)) for t in (i / 5 for i in range(6))]
            sun = out.dot(SUNH)
            frond(mb, pts, 0.17, lambda t, s, sun=sun: jitter(P[fl.band_idx(0.2 + 0.5 * t + 0.25 * sun + ru(-0.1, 0.1))], 0.04),
                  droop=0.3, two=True, start=0, lean=1.4)
    return mb, {}


def grass_clover(H=None):
    mb = MB()
    P = [(52, 104, 46), (72, 132, 56), (100, 160, 70), (142, 192, 96)]
    for c in scatter(1.1, 22):
        z = ru(0.06, 0.13)
        a0 = ru(0, TAU)
        for j in range(3):
            az = a0 + j * TAU / 3
            d = V3(math.cos(az), math.sin(az), 0)
            L = ru(0.09, 0.12)
            v = 0.45 + 0.3 * d.dot(SUNH) + ru(-0.25, 0.25)
            fl.emit_leaf(mb, c + d * L * 0.5 + V3(0, 0, z), (UP + d * 0.25).normalized(), L, L * 0.95, "heart",
                         jitter(P[fl.band_idx(v)], 0.04), t=d)
    for c in scatter(1.0, 7):
        c = c + V3(ru(-0.1, 0.1), ru(-0.1, 0.1), 0)
        mb.poly2([c - V3(0.012, 0, 0), c + V3(0.012, 0, 0), c + V3(0, 0, 0.2)], (70, 120, 50))
        octa(mb, c + V3(0, 0, 0.22), 0.045, (244, 242, 236), 0.9)
    for c in scatter(1.0, 6):
        tuft(mb, c, 1, 0.22, 0.06, 0.3, GR_MEADOW)
    return mb, {}


def grass_lavender(H=None):
    mb = MB()
    pal = [(104, 72, 160), (140, 100, 200), (180, 146, 228)]
    for c in scatter(0.8, 4):
        tuft(mb, c, 10, ru(0.35, 0.5), 0.05, 0.25, GR_LAV, spread=0.15, lean=0.1)
        for j in range(6):
            az = ru(0, TAU)
            b = c + V3(ru(-0.1, 0.1), ru(-0.1, 0.1), 0)
            top = b + V3(math.cos(az) * 0.15, math.sin(az) * 0.15, ru(0.55, 0.72))
            mb.poly2([b - V3(0.012, 0, 0), b + V3(0.012, 0, 0), top], [GR_LAV[0], GR_LAV[0], GR_LAV[1]])
            d = (top - b).normalized()
            cone(mb, top - d * 0.18, d, 0.26, 0.04, 4, (jitter(pal[0], 0.05), jitter(pal[2], 0.05)))
    return mb, {}


def grass_moss(H=None):
    mb = MB()
    P = [(52, 88, 40), (72, 116, 48), (100, 146, 58), (138, 178, 78)]
    for c in scatter(1.1, 9):
        R = ru(0.25, 0.42)
        h = ru(0.035, 0.06)
        n = 8
        ph = ru(0, TAU)
        inner, outer = [], []
        for k in range(n):
            a = ph + k * TAU / n
            j = ru(0.8, 1.15)
            outer.append(c + V3(math.cos(a) * R * j, math.sin(a) * R * j * 0.85, 0.0))
            inner.append(c + V3(math.cos(a) * R * j * 0.55, math.sin(a) * R * j * 0.47, h * 0.8))
        top = c + V3(0, 0, h)
        for k in range(n):
            k2 = (k + 1) % n
            d = V3(math.cos(ph + k * TAU / n), math.sin(ph + k * TAU / n), 0)
            v = 0.62 + 0.25 * d.dot(SUNH) + ru(-0.08, 0.08)
            mb.poly([top, inner[k], inner[k2]], jitter(P[fl.band_idx(v)], 0.03), facing=UP)
            mb.poly([inner[k], outer[k], outer[k2], inner[k2]], jitter(P[fl.band_idx(v - 0.25)], 0.03), facing=UP + d)
    for c in scatter(1.15, 20):
        blade(mb, c, ru(0, TAU), ru(0.08, 0.14), 0.05, 0.2, gcol(((60, 98, 44), (96, 140, 56), (150, 186, 86))), 1)
    return mb, {}


def grass_savanna(H=None):
    mb = MB()
    for c in scatter(1.2, 9):
        tips = tuft(mb, c, 7, ru(0.5, 0.85), 0.075, 0.5, GR_SAV, spread=0.1)
        for tp in tips[:1]:
            cone(mb, tp - V3(0, 0, 0.02), UP, 0.14, 0.02, 3, ((176, 140, 70), (232, 204, 130)))
    return mb, {}


def grass_papyrus(H=None):
    mb = MB()
    stem = banded([(70, 112, 48), (92, 140, 56), (120, 168, 70), (150, 192, 90)], 0.04)
    for c in scatter(0.7, 3):
        tuft(mb, c, 5, ru(0.4, 0.6), 0.09, 0.4, GR_TALL, spread=0.12)
        for j in range(4):
            b = c + V3(ru(-0.2, 0.2), ru(-0.2, 0.2), -0.05)
            lean = V3(ru(-0.25, 0.25), ru(-0.25, 0.25), 0)
            h = ru(1.7, 2.4)
            top = b + lean + V3(0, 0, h)
            tube(mb, [b, b + lean * 0.4 + V3(0, 0, h * 0.5), top], [0.03, 0.025, 0.018], 3, 0, lambda i, k: stem, cap=False)
            a0 = ru(0, TAU)
            for k in range(9):
                az = a0 + k * TAU / 9 + ru(-0.15, 0.15)
                d = V3(math.cos(az), math.sin(az), 0)
                L = ru(0.38, 0.5)
                end = top + d * L + V3(0, 0, ru(-0.12, 0.1))
                side = d.cross(UP) * 0.045
                mb.poly2([top, end - side, end + side], [(96, 140, 56), (196, 214, 110), (196, 214, 110)])
    return mb, {}


def grass_frost(H=None):
    mb = MB()
    for c in scatter(1.2, 12):
        tuft(mb, c, 6, ru(0.3, 0.55), 0.06, 0.55, GR_FROST, spread=0.1)
    return mb, {}


def grass_asphodel(H=None):
    mb = MB()
    for c in scatter(1.0, 5):
        tuft(mb, c, 5, ru(0.3, 0.45), 0.06, 0.35, GR_ASPH)
    for c in scatter(1.1, 12):
        c = c + V3(ru(-0.12, 0.12), ru(-0.12, 0.12), 0)
        h = ru(0.7, 1.1)
        top = c + V3(ru(-0.08, 0.08), ru(-0.08, 0.08), h)
        mb.poly2([c - V3(0.015, 0, 0), c + V3(0.015, 0, 0), top], [GR_ASPH[0], GR_ASPH[0], GR_ASPH[2]])
        for j in range(3):
            p = c.lerp(top, 0.72 + 0.12 * j)
            az = ru(0, TAU)
            nn = (UP + V3(math.cos(az), math.sin(az), 0) * 0.6).normalized()
            star(mb, p + V3(math.cos(az), math.sin(az), 0) * 0.03, 6 if j == 2 else 5, 0.065, 0.03,
                 jitter((246, 242, 232), 0.03), nn, 0.0, (232, 200, 120) if j == 2 else None)
    return mb, {}


def grass_ember(H=None):
    mb = MB()
    for c in scatter(1.15, 9):
        tuft(mb, c, 7, ru(0.35, 0.7), 0.09, 0.15, GR_EMBER, spread=0.1, lean=0.35)
    return mb, {}


# ================================================================== rocks
def rock_asset(kind, ink=0.045):
    mb = MB()
    g = STONE
    if kind == "RockBoulder":
        cf = stone_col(g["granite"], spots=LICHEN, spot_p=0.14)
        rock(mb, V3(0, 0, 0.5), (1.2, 1.0, 0.9), 34, 0.12, (0, 0, ru(0, TAU)), cf)
        rock(mb, V3(1.3, -0.6, 0.12), (0.28, 0.24, 0.2), 9, 0.2, (0, 0, 1.0), cf)
    elif kind in ("RockPile", "RockPileSand"):
        cf = stone_col(g["warm"] if kind == "RockPile" else g["sand"], strata=1.6 if kind == "RockPileSand" else 0.0,
                       spots=LICHEN if kind == "RockPile" else None, spot_p=0.1)
        rock(mb, V3(-0.6, 0.2, 0.55), (1.05, 0.9, 0.8), 18, 0.16, (0.1, 0, 0.4), cf)
        rock(mb, V3(0.8, -0.1, 0.38), (0.8, 0.72, 0.6), 16, 0.18, (0, 0.15, 1.3), cf)
        rock(mb, V3(0.15, 0.05, 1.12), (0.62, 0.52, 0.5), 14, 0.18, (0.25, -0.2, 2.2), cf, floor=-0.9)
        rock(mb, V3(0.1, -0.9, 0.2), (0.36, 0.3, 0.28), 10, 0.2, (0, 0, 0.6), cf)
        rock(mb, V3(-1.45, -0.55, 0.12), (0.24, 0.2, 0.18), 8, 0.2, (0, 0, 0), cf)
    elif kind == "RockMossy":
        cf = stone_col(g["cool"], moss=MOSS, moss_amt=0.42)
        rock(mb, V3(0, 0, 0.55), (1.6, 1.3, 0.95), 36, 0.12, (0, 0, ru(0, TAU)), cf)
        rock(mb, V3(1.45, -0.6, 0.18), (0.38, 0.32, 0.28), 10, 0.2, (0, 0, 1.0), cf)
    elif kind == "RockSplit":
        cf = stone_col(g["granite"], cut=g["pale"], spots=LICHEN, spot_p=0.1)
        split_rock(mb, V3(0, 0, 0.6), (1.25, 1.05, 1.05), 0.16, 0.12, 24, 0.5, cf)
        rock(mb, V3(0.1, -1.0, 0.1), (0.22, 0.18, 0.16), 8, 0.2, (0, 0, 0), cf)
        rock(mb, V3(-0.4, -1.1, 0.08), (0.15, 0.13, 0.11), 7, 0.2, (0, 0, 0), cf)
    elif kind == "RockMenhir":
        cf = stone_col(g["warm"], spots=LICHEN, spot_p=0.16)
        rock(mb, V3(0, 0, 1.5), (0.68, 0.48, 2.0), 18, 0.1, (0.08, -0.06, 0.3), cf, floor=-0.78, top=0.88)
        for a, s in ((0.6, 0.34), (2.4, 0.26), (4.1, 0.3), (5.2, 0.2)):
            rock(mb, V3(math.cos(a) * 1.05, math.sin(a) * 0.95, s * 0.3), (s * 1.2, s, s * 0.8), 8, 0.2, (0, 0, a), cf)
    elif kind in ("RockFlat", "RockFlatSand"):
        cf = stone_col(g["granite"] if kind == "RockFlat" else g["sand"], spots=LICHEN if kind == "RockFlat" else None,
                       spot_p=0.12, strata=2.2 if kind == "RockFlatSand" else 0.0)
        rock(mb, V3(0, 0, 0.28), (1.6, 1.2, 0.5), 28, 0.12, (0, 0, ru(0, TAU)), cf, floor=-0.5, top=0.85)
        rock(mb, V3(-1.45, -0.65, 0.1), (0.26, 0.22, 0.17), 8, 0.2, (0, 0, 0), cf)
        rock(mb, V3(1.35, 0.7, 0.08), (0.2, 0.17, 0.14), 7, 0.2, (0, 0, 0), cf)
    elif kind == "RockRubble":
        cf = stone_col(g["granite"], spots=LICHEN, spot_p=0.1)
        for k in range(3):
            a, r = k * TAU / 3 + ru(-0.3, 0.3), ru(0.35, 0.9)
            s = ru(0.38, 0.52)
            rock(mb, V3(math.cos(a) * r, math.sin(a) * r, s * 0.35), (s * 1.2, s, s * 0.75), 10, 0.2, (0, 0, ru(0, TAU)), cf)
        for _ in range(13):
            a, r = ru(0, TAU), ru(0.5, 2.0)
            s = ru(0.09, 0.24)
            rock(mb, V3(math.cos(a) * r, math.sin(a) * r * 0.85, s * 0.3), (s * 1.3, s, s * 0.7), 6, 0.25, (0, 0, ru(0, TAU)), cf,
                 floor=-0.5)
    elif kind == "RockBoulderSand":
        cf = stone_col(g["sand"], strata=1.8)
        rock(mb, V3(0, 0, 0.5), (1.3, 1.05, 0.85), 30, 0.13, (0, 0, ru(0, TAU)), cf, top=0.8)
        rock(mb, V3(1.35, -0.55, 0.12), (0.3, 0.25, 0.2), 8, 0.2, (0, 0, 1.0), cf)
    elif kind == "RockBoulderSnow":
        cf = stone_col(g["cool"], snow=g["snow"], snow_amt=0.5)
        rock(mb, V3(0, 0, 0.55), (1.3, 1.05, 0.95), 34, 0.12, (0, 0, ru(0, TAU)), cf)
        rock(mb, V3(-1.25, -0.6, 0.15), (0.34, 0.28, 0.24), 9, 0.2, (0, 0, 1.0), cf)
    elif kind == "RockBoulderDark":
        cf = stone_col(g["dark"], glints=(118, 92, 140), jit=0.05)
        rock(mb, V3(0, 0, 0.55), (1.25, 0.85, 0.9), 18, 0.26, (0.12, 0.06, ru(0, TAU)), cf, floor=-0.45, top=0.8)
        rock(mb, V3(1.0, -0.55, 0.2), (0.34, 0.28, 0.28), 7, 0.25, (0, 0, 0.5), cf)
        rock(mb, V3(-0.95, -0.5, 0.14), (0.24, 0.2, 0.2), 6, 0.25, (0, 0, 2.5), cf)
    elif kind in ("PebblesGrey", "PebblesSand"):
        cf = stone_col(g["granite"] if kind == "PebblesGrey" else g["sand"], jit=0.1)
        ink = 0.025
        for c in scatter(0.55, 9):
            s = ru(0.07, 0.2)
            rock(mb, c + V3(ru(-0.1, 0.1), ru(-0.1, 0.1), s * 0.3), (s * 1.3, s, s * 0.7), 6, 0.2, (0, 0, ru(0, TAU)), cf, floor=-0.5)
    out = MB()
    out.extend(mb)
    out.extend(ink_hull(mb, ink))
    return out, {}


# ================================================================== the asset list
TEMP, MED, DES, SNOW, DEAD = "Temperate", "Mediterranean", "Desert", "Snow", "Dead"
ASSETS = [
    # id, kind, biomes, builder
    ("TreeOak", "Tree", [TEMP], lambda: tree_asset(depth=2, trunk_r=0.28, mains=5, leaf_r=0.72, cards=30, pal="classic", H=7.5)),
    ("TreeBeech", "Tree", [TEMP], lambda: tree_asset(trunk_h=3.0, trunk_r=0.22, mains=5, main_ang=(0.35, 0.6), main_len=2.6, up=0.3,
                                                      leaf_r=0.6, shape="ovate", pal="beech", bark="grey", H=8.5)),
    ("TreeSpread", "Tree", [TEMP], lambda: tree_asset(trunk_h=1.8, trunk_r=0.28, mains=5, main_h=(1.6, 1.9), main_ang=(1.0, 1.25),
                                                       main_len=3.0, spread=0.8, up=0.35, leaf_r=0.66, pal="meadow2", bark="warm", H=6.5)),
    ("TreeYoung", "Tree", [TEMP], lambda: tree_asset(trunk_h=2.8, trunk_r=0.14, mains=4, main_len=2.0, kids=(2, 2), leaf_r=0.55,
                                                      card_len=0.6, cards=24, pal="spring", bark="warm", H=5.0, ink=0.045)),
    ("TreeBirch", "Tree", [TEMP, SNOW], lambda: tree_asset(trunk_h=3.6, trunk_r=0.15, mains=5, main_h=(2.0, 3.6), main_ang=(0.35, 0.6),
                                                            main_len=2.4, kids=(2, 2), spread=0.6, up=0.25, droop=0.2, leaf_r=0.48,
                                                            along=True, cards=18, card_len=0.55, wr=0.85, shape="heart", pal="birch",
                                                            bark="birch", H=8.0, ink=0.045)),
    ("TreeBlossom", "Tree", [TEMP], lambda: tree_asset(trunk_h=2.0, mains=5, main_h=(1.7, 2.0), main_ang=(0.8, 1.1), leaf_r=0.72, cards=30,
                                                        card_len=0.56, wr=0.85, shape="round", pal="pink", mix=0.15, mix_pal="spring",
                                                        bark="warm", H=6.0)),
    ("TreeRedMaple", "Tree", [TEMP], lambda: tree_asset(leaf_r=0.68, cards=26, card_len=0.72, wr=1.0, shape="lobed", pal="red", mains=5,
                                                         H=7.5, bark="grey")),
    ("TreeGoldenAsh", "Tree", [TEMP], lambda: tree_asset(trunk_h=3.0, mains=5, main_ang=(0.45, 0.75), leaf_r=0.62, cards=30, card_len=0.62,
                                                          shape="ovate", pal="gold", bark="grey", H=8.5)),
    ("TreeGreatOak", "Tree", [TEMP], lambda: tree_asset(trunk_h=3.4, trunk_r=0.38, mains=6, main_h=(1.8, 3.4), main_ang=(0.75, 1.1),
                                                         main_len=3.2, kids=(3, 3), leaf_r=0.8, cards=30, card_len=0.66, pal="deep",
                                                         bark="warm", H=12.5, budget=3500, ink=0.07, roots=4)),
    ("TreeWeeping", "Tree", [TEMP], lambda: tree_asset(trunk_h=3.4, trunk_r=0.32, mains=6, main_h=(2.6, 3.4), main_ang=(0.55, 0.9),
                                                        main_len=3.0, kids=(2, 3), spread=0.9, up=0.3, droop=0.5, leaf_r=0.45,
                                                        along=False, cards=7, card_len=0.68, wr=0.3, shape="narrow", pal="willow",
                                                        bark="grey", H=11.0, budget=3500, ink=0.065, strands=3.6, strand_n=2, inner=0.0)),
    ("TreeOlive", "Tree", [MED], lambda: tree_asset(stems=[(-0.22, 0.0, 1.0), (0.26, 0.12, 0.85)], lean=0.6, trunk_h=1.7, trunk_r=0.26,
                                                     wob=0.4, mains=3, main_h=(1.3, 1.7), main_ang=(0.8, 1.15), main_len=2.6, kids=(2, 2),
                                                     spread=0.85, bend=0.32, leaf_r=0.62, cards=44, card_len=0.58, wr=0.32, shape="narrow",
                                                     pal="olive", mix=0.35, mix_pal="silver", bark="olive", H=5.6, leader=False)),
    ("TreeCypress", "Tree", [MED], lambda: cypress()),
    ("PalmDate", "Tree", [DES], lambda: palm_date()),
    ("PalmSmall", "Tree", [DES], lambda: palm_small()),
    ("TreeAcacia", "Tree", [DES], lambda: acacia()),
    ("TreePine", "Tree", [SNOW, TEMP], lambda: pine()),
    ("TreePineSnow", "Tree", [SNOW], lambda: pine(snow=True, two_layer=False)),
    ("TreePineTall", "Tree", [SNOW, TEMP], lambda: pine(H=13.5, tiers=14, Rmax=3.3, budget=3500, trunk_r=0.42, ink=0.07)),
    ("TreeDead", "Tree", [DEAD], lambda: tree_asset(leafless=True, depth=3, kids=(2, 2), bend=0.3, wob=0.3, trunk_r=0.3, mains=4,
                                                    main_ang=(0.5, 0.9), shrink=0.62, spread=0.7, up=0.2, bark="dead", H=7.0)),
    ("TreeCharred", "Tree", [DEAD], lambda: tree_asset(leafless=True, depth=2, kids=(1, 2), shrink=0.55, trunk_h=2.6, trunk_r=0.32,
                                                       mains=4, main_len=1.9, bark="charred", cracks=0.3, wob=0.3, H=5.5, ink_depth=1,
                                                       leader=True)),
    ("TreeGhost", "Tree", [DEAD], lambda: tree_asset(trunk_h=3.0, trunk_r=0.22, lean=0.45, wob=0.28, mains=5, main_ang=(0.5, 0.8),
                                                     droop=0.45, along=True, leaf_r=0.5, cards=9, card_len=0.5, wr=0.3, shape="narrow",
                                                     pal="ghost", bark="ghost", H=7.5, strands=1.4, inner=0.0)),
    ("BushBoxwood", "Bush", [TEMP, MED], lambda: bush_asset(stems=9, stem_ang=(0.15, 1.1), stem_len=0.8, leaf_r=0.36, cards=22,
                                                            card_len=0.2, wr=0.85, shape="round", pal="box", H=1.1)),
    ("BushBerry", "Bush", [TEMP], lambda: bush_asset(stems=8, leaf_r=0.42, cards=18, card_len=0.28, wr=0.6, shape="ovate", pal="classic",
                                                     H=1.3, extras=berries)),
    ("BushHazel", "Bush", [TEMP], lambda: bush_asset(stems=7, stem_ang=(0.2, 0.6), stem_len=1.8, droop=0.3, leaf_r=0.4, cards=14,
                                                     card_len=0.34, wr=0.9, shape="heart", pal="spring", H=2.2)),
    ("BushLilac", "Bush", [TEMP], lambda: bush_asset(stems=7, stem_ang=(0.15, 0.55), stem_len=1.5, leaf_r=0.4, cards=14, card_len=0.32,
                                                     wr=0.85, shape="heart", pal="deep", H=2.2, extras=lilac_cones)),
    ("BushBurning", "Bush", [TEMP], lambda: bush_asset(stems=8, stem_ang=(0.3, 0.9), leaf_r=0.44, cards=18, card_len=0.3,
                                                       shape="pointed", pal="burning", H=1.5)),
    ("BushTamarisk", "Bush", [DES], lambda: bush_asset(stems=9, stem_ang=(0.2, 0.7), stem_len=1.6, droop=0.25, leaf_r=0.42, cards=22,
                                                       card_len=0.42, wr=0.2, shape="needle", pal="tamarisk", H=2.0,
                                                       extras=tamarisk_plumes)),
    ("BushJuniper", "Bush", [SNOW, MED], lambda: juniper()),
    ("GrassMeadow", "Grass", [TEMP], grass_meadow),
    ("GrassTall", "Grass", [TEMP], grass_tall),
    ("GrassWildflowers", "Grass", [TEMP], grass_wildflowers),
    ("GrassFerns", "Grass", [TEMP], grass_ferns),
    ("GrassClover", "Grass", [TEMP], grass_clover),
    ("GrassLavender", "Grass", [TEMP, MED], grass_lavender),
    ("GrassMoss", "Grass", [TEMP], grass_moss),
    ("GrassSavanna", "Grass", [DES, MED], grass_savanna),
    ("GrassPapyrus", "Grass", [DES], grass_papyrus),
    ("GrassFrost", "Grass", [SNOW], grass_frost),
    ("GrassAsphodel", "Grass", [DEAD], grass_asphodel),
    ("GrassEmber", "Grass", [DEAD], grass_ember),
    ("RockBoulder", "Rock", [TEMP, MED, SNOW], lambda: rock_asset("RockBoulder")),
    ("RockPile", "Rock", [TEMP, MED], lambda: rock_asset("RockPile")),
    ("RockMossy", "Rock", [TEMP], lambda: rock_asset("RockMossy")),
    ("RockSplit", "Rock", [TEMP, MED, SNOW], lambda: rock_asset("RockSplit")),
    ("RockMenhir", "Rock", [TEMP, MED, DEAD], lambda: rock_asset("RockMenhir")),
    ("RockFlat", "Rock", [TEMP, MED], lambda: rock_asset("RockFlat")),
    ("RockRubble", "Rock", [TEMP, MED, DEAD], lambda: rock_asset("RockRubble")),
    ("RockBoulderSand", "Rock", [DES], lambda: rock_asset("RockBoulderSand")),
    ("RockPileSand", "Rock", [DES], lambda: rock_asset("RockPileSand")),
    ("RockFlatSand", "Rock", [DES], lambda: rock_asset("RockFlatSand")),
    ("RockBoulderSnow", "Rock", [SNOW], lambda: rock_asset("RockBoulderSnow")),
    ("RockBoulderDark", "Rock", [DEAD], lambda: rock_asset("RockBoulderDark")),
    ("PebblesGrey", "Pebbles", [TEMP, MED, SNOW], lambda: rock_asset("PebblesGrey")),
    ("PebblesSand", "Pebbles", [DES], lambda: rock_asset("PebblesSand")),
]
BUDGET = {"Tree": 2500, "Bush": 1200, "Grass": 500, "Rock": 300, "Pebbles": 150}
LARGE = {"TreeGreatOak", "TreeWeeping", "TreePineTall"}
ROWS = [("Tree", 16.0, 0.0, 11), ("Bush", 6.0, -29.0, 7), ("Grass", 5.0, -37.0, 15), ("Rock", 6.0, -45.0, 15)]
SWAY = {"Tree": 0.9, "Bush": 1.6, "Grass": 3.0}


# ================================================================== scene
def reset():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for c in list(bpy.data.collections):
        bpy.data.collections.remove(c)
    for me in list(bpy.data.meshes):
        bpy.data.meshes.remove(me)


def vcol_material():
    m = bpy.data.materials.get("FLORA_VCol") or bpy.data.materials.new("FLORA_VCol")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    at = nt.nodes.new("ShaderNodeAttribute")
    at.attribute_name = "Col"
    at.attribute_type = "GEOMETRY"
    df = nt.nodes.new("ShaderNodeBsdfDiffuse")
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(at.outputs["Color"], df.inputs["Color"])
    nt.links.new(df.outputs["BSDF"], out.inputs["Surface"])
    m.use_backface_culling = True       # Roblox culls back faces: one-sided cards must still read
    return m


def flat_material(name, rgb, emit=0.0):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    if emit:
        e = nt.nodes.new("ShaderNodeEmission")
        e.inputs["Color"].default_value = (*rgb, 1)
        e.inputs["Strength"].default_value = emit
        nt.links.new(e.outputs[0], out.inputs["Surface"])
    else:
        d = nt.nodes.new("ShaderNodeBsdfDiffuse")
        d.inputs["Color"].default_value = (*rgb, 1)
        nt.links.new(d.outputs[0], out.inputs["Surface"])
    return m


def to_mesh(name, mb):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in mb.v], [], mb.f)
    me.update()
    cols = mb.resolve()
    attr = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
    data = []
    for poly in me.polygons:
        cl = cols[poly.index]
        for j, _ in enumerate(poly.loop_indices):
            c = lin(cl[j])
            data.extend((c[0], c[1], c[2], 1.0))
    attr.data.foreach_set("color", data)
    me.color_attributes.active_color = attr
    for p in me.polygons:
        p.use_smooth = False
    return me


def iso_rot(az_deg=35.0, el_deg=57.0):
    az, el = math.radians(az_deg), math.radians(el_deg)
    back = Vector((math.sin(az) * math.cos(el), -math.cos(az) * math.cos(el), math.sin(el)))
    return back, (-back).to_track_quat("-Z", "Y").to_euler()


def main():
    reset()
    scene = bpy.context.scene
    mat = vcol_material()
    lab_mat = flat_material("FLORA_LabelMat", (0.85, 0.85, 0.8), emit=1.0)
    back, rot = iso_rot()
    counters = {}
    rows = {k: (sx, y, cols) for k, sx, y, cols in ROWS}
    table = []
    for idx, (aid, kind, biomes, fn) in enumerate(ASSETS):
        random.seed(zlib.crc32(aid.encode()))
        fl.SIDES.update({3: 5, 2: 4, 1: 3, 0: 3})
        fl.SEGS.update({3: 3, 2: 3, 1: 2, 0: 1})
        res = fn()
        mb, info = res if isinstance(res, tuple) else (res, {})
        rk = "Rock" if kind == "Pebbles" else kind
        sx, y0, ncol = rows[rk]
        i = counters.get(rk, 0)
        counters[rk] = i + 1
        o = Vector(((i % ncol) * sx, y0 - (i // ncol) * sx * 1.1, 0))
        col = bpy.data.collections.new(f"FLORA_{aid}")
        scene.collection.children.link(col)
        me = to_mesh(aid, mb)
        ob = bpy.data.objects.new(aid, me)
        col.objects.link(ob)
        me.materials.append(mat)
        ob.location = o
        ob["flora_id"] = aid
        ob["order"] = idx
        ob["kind"] = kind
        ob["biomes"] = ",".join(biomes)
        ob["trunk"] = float(info.get("trunk", 0.0))
        tris = sum(len(p.vertices) - 2 for p in me.polygons)
        budget = 3500 if aid in LARGE else BUDGET[kind]
        ob["tris"] = tris
        amp = SWAY.get(kind)
        if amp:
            ph = ru(0, 6.28)
            for axis, k in ((0, 1.0), (1, 0.6)):
                fc = ob.driver_add("rotation_euler", axis)
                fc.driver.type = "SCRIPTED"
                fc.driver.expression = f"sin(frame*{0.06 * (1.3 if axis else 1.0):.3f}+{ph + axis:.2f})*{math.radians(amp) * k:.4f}"
        cu = bpy.data.curves.new(f"FLORA_{aid}_Label", "FONT")
        cu.body = aid
        cu.size = 0.55 if rk != "Tree" else 0.8
        cu.align_x = "CENTER"
        lb = bpy.data.objects.new(f"FLORA_{aid}_Label", cu)
        col.objects.link(lb)
        lb.data.materials.append(lab_mat)
        xs = [v.co.x for v in me.vertices]
        ys = [v.co.y for v in me.vertices]
        lb.location = o + Vector((0, min(ys) - 0.9, 0.05))
        lb.rotation_euler = rot
        lb.visible_shadow = False
        h = max(v.co.z for v in me.vertices)
        table.append((aid, kind, tris, budget, h, max(xs) - min(xs), max(ys) - min(ys), info.get("leaves", "")))
        print(f"ASSET {aid:18s} {kind:7s} tris {tris:5d} / {budget:5d} {'OK' if tris <= budget else 'OVER'}  "
              f"h {h:5.2f} m  w {max(xs) - min(xs):5.2f} x {max(ys) - min(ys):5.2f} m  leaves {info.get('leaves', '-')}", flush=True)
    # ------------------------------------------------------------------ stage (render only, never exported)
    st = bpy.data.collections.new("FLORA_Stage")
    scene.collection.children.link(st)
    gm = bpy.data.meshes.new("FLORA_Ground")
    s = 400
    gm.from_pydata([(-s, -s, 0), (s, -s, 0), (s, s, 0), (-s, s, 0)], [], [(0, 1, 2, 3)])
    gob = bpy.data.objects.new("FLORA_Ground", gm)
    st.objects.link(gob)
    gob.location = (80, -30, -0.01)
    gm.materials.append(flat_material("FLORA_GroundMat", (0.075, 0.08, 0.07)))
    smb = MB()
    fl.tube(smb, [V3(0, 0, 0), V3(0, 0, 0.8), V3(0, 0, 1.45)], [0.17, 0.22, 0.2], 8, 0, lambda i, k: banded(
        [(150, 80, 50), (200, 110, 70), (230, 140, 90), (250, 170, 120)]), cap=False)
    octa(smb, V3(0, 0, 1.62), 0.17, (230, 180, 140), 1.1)
    sme = to_mesh("FLORA_StandIn", smb)
    sob = bpy.data.objects.new("FLORA_StandIn", sme)
    sme.materials.append(mat)
    st.objects.link(sob)
    sob.location = (-4.0, 0, 0)
    sob["note"] = "1.8 m scale stand-in, render only"
    cam_d = bpy.data.cameras.new("FLORA_Cam")
    cam = bpy.data.objects.new("FLORA_Cam", cam_d)
    st.objects.link(cam)
    cam_d.type = "ORTHO"
    cam_d.ortho_scale = 190
    cam_d.clip_end = 1000
    centre = Vector((80, -28, 0))
    cam.location = centre + back * 300
    cam.rotation_euler = rot
    scene.camera = cam
    ld = bpy.data.lights.new("FLORA_Sun", "SUN")
    ld.energy = 3.2
    ld.angle = 0.0
    sun = bpy.data.objects.new("FLORA_Sun", ld)
    sun.rotation_euler = (-SUN).to_track_quat("-Z", "Y").to_euler()
    st.objects.link(sun)
    world = scene.world or bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = next((n for n in world.node_tree.nodes if n.type == "BACKGROUND"), None)
    if bg:
        bg.inputs["Color"].default_value = (0.42, 0.46, 0.52, 1)
        bg.inputs["Strength"].default_value = 0.55
    scene.render.engine = "BLENDER_EEVEE"
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.render.resolution_x, scene.render.resolution_y = 2400, 1400
    scene.render.fps = 30
    scene.frame_start, scene.frame_end = 1, 240
    scene.frame_set(1)
    os.makedirs(HERE, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
    print("\nTRI TABLE")
    print(f"{'id':18s} {'kind':7s} {'tris':>5s} {'budget':>6s}  height   footprint")
    for aid, kind, tris, budget, h, w, d, nl in table:
        print(f"{aid:18s} {kind:7s} {tris:5d} {budget:6d}  {h:5.2f} m  {w:5.2f} x {d:5.2f} m {'' if tris <= budget else ' OVER'}")
    print("RESULT flora:", len(table), "assets, total tris", sum(t[2] for t in table))


main()
