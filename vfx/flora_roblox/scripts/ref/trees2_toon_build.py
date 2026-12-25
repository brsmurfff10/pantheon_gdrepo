# REFERENCE COPY from myth_gamedev (read-only source). Not run by the Flora kit; paths repointed into flora_roblox.
"""Tree kit 2: ten generic broadleaf trees (TRG), slim trunks + real branch networks with leaves ON the branches.

Each one is an iteration on the same idea (a plain deciduous tree), changing the branching and the leaf treatment.
The trees_toon helpers (tube, limb, blob, leaf_mat, bark_mat, patch, drift...) are exec'd with the prefix renamed.

  blender -b --factory-startup -P scripts/build.py          (saves trees2_toon.blend)
  blender -b --factory-startup -P scripts/build.py -- low   (game-ready low-poly copy: trees2_toon_low.blend)
  blender -b trees2_toon.blend -P scripts/render_sheets.py -- <out_dir> [tile] [frame]

  All ten are the user's pick, LEAF CARDS: twigs carry a dark core clump wrapped in a shell of individual leaf cards.
  01 LEAF CARDS  the original pick (spring green)
  02 OAK         deeper branching, denser smaller cards
  03 ASPEN       slim upright branching, cards along the twigs
  04 SPREAD      low wide limbs, olive cards
  05 WEEPING     drooping twigs, blue-green cards
  06 YOUNG       slim young tree, few big cards, small cores
  07 ROUND LEAF  round cupped cards
  08 WILLOW LEAF long narrow cards on arching twigs
  09 TURNING     green + autumn cards mixed, falling leaves
  10 GIANT       big mature crown, limbs from several heights
  11 MAPLE LEAF  five-lobed cards
  12 BIRCH       white marked bark, small heart cards, airy
  13 BLOSSOM     pink blossom cards with a little green, petals falling
  14 GOLDEN      full yellow autumn crown
  15 RED MAPLE   lobed crimson cards
  16 POPLAR      tall narrow column of steep limbs
  17 VASE        horizontal limbs turning up into a vase-shaped crown
  18 TWIN TRUNK  two leaning stems sharing one crown
  19 GNARLED     old twisted low-forked tree, sparse cards
  20 ORCHARD     round cards with red fruit
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector

HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
KIT1 = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\trees_toon_build.py"
NAMES2 = ["LeafCards", "CardOak", "CardAspen", "CardSpread", "CardWeep", "CardYoung", "CardRound", "CardWillow", "CardAutumn",
          "CardGiant", "CardMaple", "CardBirch", "CardBlossom", "CardGold", "CardRedMaple", "CardPoplar", "CardParasol", "CardTwin",
          "CardGnarled", "CardOrchard"]
TITLES2 = ["01 LEAF CARDS", "02 OAK", "03 ASPEN", "04 SPREAD", "05 WEEPING", "06 YOUNG", "07 ROUND LEAF", "08 WILLOW LEAF",
           "09 TURNING", "10 GIANT", "11 MAPLE LEAF", "12 BIRCH", "13 BLOSSOM", "14 GOLDEN", "15 RED MAPLE", "16 POPLAR",
           "17 VASE", "18 TWIN TRUNK", "19 GNARLED", "20 ORCHARD"]
_k = open(KIT1, encoding="utf-8").read()
_k = _k[:_k.index("# ================================================================== the 20 trees")]
_a = _k.index("NAMES = [")
_b = _k.index("TITLES = [")
_k = _k[:_a] + f"NAMES = {NAMES2!r}\n" + _k[_b:]
_k = _k.replace('CUR = [COLL["Oak"]]', 'CUR = [COLL["LeafCards"]]')
_k = _k.replace('"TRE_', '"TRG_').replace('f"TRE_', 'f"TRG_')
exec(compile(_k, KIT1, "exec"), globals())       # noqa: S102
HERE = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\flora_roblox\scripts\ref\_scratch"
OUT_BLEND = os.path.join(HERE, "trees2_toon.blend")
SX, SY = 15.0, 17.0
ORIGINS = [Vector(((i % 5) * SX, -(i // 5) * SY, 0)) for i in range(20)]
GRID_CENTER = Vector((2 * SX, -24.0, 0))


# ================================================================== growth
def basis(d):
    ref = V3(0, 0, 1) if abs(d.z) < 0.9 else V3(1, 0, 0)
    a = d.cross(ref).normalized()
    return a, d.cross(a)


def grow(bm, p0, d, L, r, depth, C, twigs):
    """Recursive branch: the first kid continues the leader from the tip, the rest fork off along the limb."""
    droop = C["droop"] * (1.0 if depth == 0 else 0.35)
    pts = limb(bm, p0, d, L, r, r * 0.6, C["bend"], 4 if depth else 3, 0.08 if depth > 1 else 0.0, max(4, 5 + depth), -droop)
    if depth == 0:
        twigs.append(pts)
        return
    n = random.randint(*C["kids"])
    a0 = ru(0, TAU)
    a, b = basis(d)
    for k in range(n):
        lead = k == 0
        t = 1.0 if lead else ru(0.35, 0.9)
        idx = int((len(pts) - 1) * t)
        az = a0 + k * TAU / max(n, 1) + ru(-0.4, 0.4)
        perp = a * math.cos(az) + b * math.sin(az)
        sp = C["spread"] * (0.45 if lead else ru(0.8, 1.15))
        nd = (d * math.cos(sp) + perp * math.sin(sp) + V3(0, 0, C["up"])).normalized()
        grow(bm, pts[idx], nd, L * C["shrink"] * (1.0 if lead else ru(0.75, 1.0)), r * (1 - 0.4 * t) * 0.72, depth - 1, C, twigs)


def leaf_uv(bm, f, c, t, s, L, W):
    """UVMap: u along the leaf (0 stem .. 1 tip), v across (0.5 = midrib). LeafRnd.x: one hash per leaf (no RNG use,
    so the tree shapes stay identical)."""
    uv = bm.loops.layers.uv.get("UVMap") or bm.loops.layers.uv.new("UVMap")
    rnd = bm.loops.layers.uv.get("LeafRnd") or bm.loops.layers.uv.new("LeafRnd")
    h = math.sin(c.x * 12.9898 + c.y * 78.233 + c.z * 37.719) * 43758.5453
    h -= math.floor(h)
    w = max(W, L * 0.3)
    for lp in f.loops:
        d = lp.vert.co - c
        lp[uv].uv = (d.dot(t) / L + 0.5, d.dot(s) / w + 0.5)
        lp[rnd].uv = (h, 0.0)


def leaf_card(bm, c, n, L, W, shape="pointed"):
    n = n.normalized()
    a, b = basis(n)
    th = ru(0, TAU)
    t = a * math.cos(th) + b * math.sin(th)
    s = n.cross(t)
    if shape == "round":
        pts = [c + t * math.cos(q) * L * 0.5 + s * math.sin(q) * W * 0.5 + n * L * 0.12 * (1 - math.cos(q) ** 2)
               for q in (k / 9 * TAU for k in range(9))]
        leaf_uv(bm, bm.faces.new([bm.verts.new(p) for p in pts]), c, t, s, L, W)
        return
    if shape == "lobed":
        pts = []
        for k in range(20):
            q = k / 20 * TAU
            rr = 0.5 * (0.55 + 0.45 * abs(math.cos(2.5 * q)))
            pts.append(c + t * math.cos(q) * L * rr + s * math.sin(q) * L * rr + n * L * 0.06 * rr)
        leaf_uv(bm, bm.faces.new([bm.verts.new(p) for p in pts]), c, t, s, L, W)
        return
    if shape == "heart":
        pts = []
        for k in range(16):
            q = k / 16 * TAU
            x = 16 * math.sin(q) ** 3
            y = 13 * math.cos(q) - 5 * math.cos(2 * q) - 2 * math.cos(3 * q) - math.cos(4 * q)
            pts.append(c + s * x * W / 34 + t * y * L / 32)
        leaf_uv(bm, bm.faces.new([bm.verts.new(p) for p in pts]), c, t, s, L, W)
        return
    pts = [c - t * L * 0.5, c - t * L * 0.12 + s * W * 0.5, c + t * L * 0.22 + s * W * 0.36 + n * L * 0.05, c + t * L * 0.5 + n * L * 0.1,
           c + t * L * 0.22 - s * W * 0.36 + n * L * 0.05, c - t * L * 0.12 - s * W * 0.5]
    leaf_uv(bm, bm.faces.new([bm.verts.new(p) for p in pts]), c, t, s, L, W)


def card_shell(bm, c, r, n, L, up=0.5, top_only=False, shape="pointed", wr=0.55):
    for _ in range(n):
        d = V3(ru(-1, 1), ru(-1, 1), ru(-0.6, 1.0) + up).normalized()
        if top_only and d.z < 0.15:
            d.z = abs(d.z) + 0.25
            d.normalize()
        Lk = L * ru(0.8, 1.2)
        leaf_card(bm, c + d * r * ru(0.2, 1.0) ** 0.6, d + V3(0, 0, 0.4), Lk, Lk * wr, shape)


def ragged_blob(bm, c, r, sc=(1, 1, 0.8)):
    """Leafy clump with a torn silhouette: random per-vertex leaf points over a lumpy base."""
    res = bmesh.ops.create_icosphere(bm, subdivisions=3, radius=1.0)
    off = V3(ru(0, 90), ru(0, 90), ru(0, 90))
    for v in res["verts"]:
        d = v.co.normalized()
        k = 1 + 0.2 * mnoise.noise(d * 1.6 + off) + (ru(0.25, 0.55) if random.random() < 0.22 else 0.0)
        p = d * r * k
        p = V3(p.x * sc[0], p.y * sc[1], p.z * sc[2] * (0.6 if p.z < 0 else 1.0))
        v.co = c + p


# ================================================================== palettes
GREENS = {
    "classic": [(0.03, 0.12, 0.05), (0.09, 0.3, 0.1), (0.24, 0.54, 0.15), (0.58, 0.82, 0.3)],
    "spring": [(0.08, 0.2, 0.04), (0.24, 0.48, 0.08), (0.5, 0.74, 0.16), (0.84, 0.95, 0.42)],
    "deep": [(0.02, 0.09, 0.05), (0.05, 0.22, 0.1), (0.14, 0.4, 0.16), (0.42, 0.66, 0.3)],
    "blue": [(0.02, 0.1, 0.09), (0.06, 0.26, 0.2), (0.18, 0.48, 0.34), (0.52, 0.78, 0.56)],
    "autumn": [(0.4, 0.08, 0.02), (0.82, 0.3, 0.05), (1.0, 0.6, 0.12), (1.0, 0.88, 0.45)],
    "pink": [(0.5, 0.14, 0.3), (0.88, 0.44, 0.62), (1.0, 0.72, 0.84), (1.0, 0.93, 0.96)],
    "gold": [(0.45, 0.25, 0.02), (0.85, 0.58, 0.06), (1.0, 0.82, 0.2), (1.0, 0.96, 0.6)],
    "red": [(0.3, 0.02, 0.03), (0.68, 0.06, 0.05), (0.95, 0.24, 0.1), (1.0, 0.6, 0.35)],
    "olive": [(0.08, 0.12, 0.03), (0.22, 0.32, 0.07), (0.44, 0.56, 0.14), (0.76, 0.84, 0.36)],
}
BARKS = {
    "brown": BARK_BROWN,
    "grey": [(0.06, 0.055, 0.055), (0.18, 0.16, 0.15), (0.32, 0.29, 0.27), (0.5, 0.46, 0.42)],
    "birch": [(0.45, 0.44, 0.42), (0.72, 0.7, 0.66), (0.9, 0.89, 0.85), (1.0, 1.0, 0.97)],
    "warm": [(0.07, 0.035, 0.02), (0.22, 0.11, 0.05), (0.4, 0.22, 0.1), (0.58, 0.38, 0.2)],
}


def darker(cols, f=0.55):
    return [tuple(c * f for c in col) for col in cols]


# ================================================================== the ten
BASE = dict(trunk_h=2.6, trunk_r=0.24, lean=0.25, mains=4, main_h=(2.2, 2.6), main_ang=(0.55, 0.85), main_len=2.4, depth=2,
            kids=(2, 3), spread=0.75, shrink=0.68, bend=0.2, up=0.15, droop=0.0, leaf="clump", leaf_r=0.6, along=False,
            green="classic", bark="brown", cards=26, card_len=0.32, sway=1.3, leader=True, falling=0)
CARD = dict(leaf="cards", core=0.5, shape="pointed", wr=0.55, mix=0.0, mix_green="autumn")
SPECS = {
    "LeafCards": dict(depth=2, leaf_r=0.7, green="spring", cards=34, falling=8),
    "CardOak": dict(depth=3, trunk_r=0.26, leaf_r=0.6, cards=30, card_len=0.27, green="classic", falling=5),
    "CardAspen": dict(trunk_h=3.2, trunk_r=0.15, mains=5, main_h=(1.8, 3.2), main_ang=(0.2, 0.4), main_len=3.0, depth=2, kids=(2, 2),
                      spread=0.42, up=0.4, leaf_r=0.45, along=True, cards=20, card_len=0.26, green="spring", bark="grey", sway=1.8, falling=6),
    "CardSpread": dict(trunk_h=1.8, trunk_r=0.26, mains=5, main_h=(1.6, 1.9), main_ang=(1.0, 1.25), main_len=3.0, depth=2, kids=(2, 3),
                       spread=0.8, up=0.35, leaf_r=0.62, cards=30, green="olive", bark="warm", sway=0.9),
    "CardWeep": dict(trunk_h=3.6, mains=5, main_ang=(0.3, 0.55), depth=2, kids=(2, 3), spread=0.9, up=0.3, droop=0.45, leaf_r=0.5,
                     along=True, cards=22, green="blue", bark="grey", sway=1.5),
    "CardYoung": dict(trunk_h=2.8, trunk_r=0.13, mains=4, main_len=2.0, depth=2, kids=(2, 2), leaf_r=0.55, cards=16, card_len=0.42,
                      core=0.32, green="spring", bark="warm", sway=2.0, falling=4),
    "CardRound": dict(depth=2, leaf_r=0.7, cards=36, card_len=0.3, wr=0.85, shape="round", green="classic"),
    "CardWillow": dict(trunk_h=3.4, mains=5, main_ang=(0.55, 0.85), depth=2, kids=(2, 3), spread=0.9, up=0.15, droop=0.5, leaf_r=0.55,
                       along=True, cards=30, card_len=0.5, wr=0.2, green="spring", bark="grey", sway=1.8),
    "CardAutumn": dict(depth=2, leaf_r=0.7, cards=34, green="classic", mix=0.45, falling=10, bark="warm"),
    "CardGiant": dict(trunk_h=3.4, trunk_r=0.3, mains=6, main_h=(1.8, 3.4), main_ang=(0.7, 1.05), main_len=3.0, depth=3, kids=(2, 3),
                      leaf_r=0.6, cards=26, green="deep", bark="warm", sway=1.0),
    "CardMaple": dict(depth=2, leaf_r=0.7, cards=28, card_len=0.36, shape="lobed", green="classic", falling=4),
    "CardBirch": dict(trunk_h=3.6, trunk_r=0.14, mains=5, main_h=(2.0, 3.6), main_ang=(0.35, 0.6), main_len=2.4, depth=2, kids=(2, 2),
                      spread=0.6, up=0.25, droop=0.2, leaf_r=0.45, along=True, cards=18, card_len=0.24, wr=0.8, shape="heart",
                      core=0.38, green="spring", bark="birch", sway=1.8, falling=5),
    "CardBlossom": dict(depth=2, leaf_r=0.7, cards=36, card_len=0.24, wr=0.8, shape="round", green="pink", mix=0.2,
                        mix_green="spring", bark="warm", falling=16),
    "CardGold": dict(depth=2, leaf_r=0.72, cards=34, green="gold", falling=10, bark="grey"),
    "CardRedMaple": dict(depth=2, kids=(2, 3), leaf_r=0.68, cards=30, card_len=0.36, shape="lobed", green="red", falling=8),
    "CardPoplar": dict(trunk_h=2.0, trunk_r=0.2, mains=8, main_h=(1.0, 2.0), main_ang=(0.12, 0.28), main_len=4.2, depth=2, kids=(2, 2),
                       spread=0.36, up=0.6, shrink=0.55, leaf_r=0.52, along=True, cards=24, card_len=0.24, green="deep", bark="grey", sway=2.0),
    "CardParasol": dict(trunk_h=3.8, trunk_r=0.2, mains=6, main_h=(3.2, 3.8), main_ang=(1.15, 1.3), main_len=2.8, depth=2, kids=(2, 3),
                        spread=0.5, up=0.6, shrink=0.55, leaf_r=0.8, top=True, cards=36, green="olive", bark="warm", leader=False, sway=0.8),
    "CardTwin": dict(stems=[(-0.5, 0.0, 1.0), (0.55, 0.15, 0.82)], lean=0.7, trunk_h=3.0, trunk_r=0.2, mains=3, depth=2, leaf_r=0.62,
                     cards=30, green="classic", bark="brown"),
    "CardGnarled": dict(trunk_h=1.6, trunk_r=0.34, lean=0.5, mains=4, main_h=(1.3, 1.6), main_ang=(0.7, 1.0), main_len=2.6, depth=2,
                        kids=(2, 2), bend=0.45, spread=0.9, leaf_r=0.55, cards=18, card_len=0.34, green="deep", bark="grey", wob=0.35, sway=0.6),
    "CardOrchard": dict(trunk_h=1.8, trunk_r=0.2, mains=5, main_h=(1.5, 1.8), main_ang=(0.6, 0.9), main_len=2.0, depth=2, leaf_r=0.6,
                        cards=30, card_len=0.28, wr=0.8, shape="round", green="classic", fruit=26, bark="warm"),
}
for _k2 in SPECS:
    SPECS[_k2] = dict(CARD, **SPECS[_k2])


def build_generic(o, nm, C):
    leaf = leaf_mat(f"TRG_{nm}Leaf", GREENS[C["green"]])
    leaf_dark = leaf_mat(f"TRG_{nm}LeafDark", darker(GREENS[C["green"]]), 0.2)
    bark = bark_mat(f"TRG_{nm}Bark", BARKS[C["bark"]], (4.0, 4.0, 0.6), 0.25 if C["bark"] == "birch" else 0.4,
                    (0.04, 0.035, 0.03) if C["bark"] == "birch" else None)
    bm = bmesh.new()
    twigs = []
    stems = C.get("stems") or [(0.0, 0.0, 1.0)]
    for sx, sy, hs in stems:
        base = V3(sx, sy, 0)
        H, R = C["trunk_h"] * hs, C["trunk_r"] * hs ** 0.5
        if base.length > 0:
            lean = base.normalized() * C["lean"] * hs
        else:
            lean = V3(ru(-1, 1), ru(-1, 1), 0).normalized() * C["lean"]
        trunk = catmull([base + V3(0, 0, -0.2), base + lean * 0.2 + V3(0, 0, H * 0.35), base + lean * 0.6 + V3(ru(-0.1, 0.1), 0, H * 0.7),
                         base + lean + V3(0, 0, H)], 4)
        tube(bm, trunk, taper(len(trunk), R, R * 0.62), 9, C.get("wob", 0.12))
        roots(bm, R * 1.4, 5 if len(stems) == 1 else 3, 0.35, 0.7, 0.15)

        def at_h(h, trunk=trunk, H=H):
            return trunk[min(len(trunk) - 1, int(len(trunk) * h / H))]

        if "tiers" in C:
            for h, n, L in C["tiers"]:
                a0 = ru(0, TAU)
                for k in range(n):
                    az = a0 + k * TAU / n
                    grow(bm, at_h(h), V3(math.cos(az), math.sin(az), ru(0.05, 0.2)), L, R * 0.45, C["depth"], C, twigs)
        for k in range(C["mains"]):
            az = k * TAU / C["mains"] + ru(-0.3, 0.3)
            if base.length > 0:
                az = math.atan2(lean.y, lean.x) + (k / max(1, C["mains"] - 1) - 0.5) * 2.4
            ang = ru(*C["main_ang"])
            d = V3(math.cos(az) * math.sin(ang), math.sin(az) * math.sin(ang), math.cos(ang))
            grow(bm, at_h(ru(*C["main_h"]) * hs), d, C["main_len"] * ru(0.85, 1.1), R * 0.62, C["depth"], C, twigs)
        if C["leader"] and C["mains"]:
            grow(bm, trunk[-1], (V3(0, 0, 1) + lean * 0.5).normalized(), C["main_len"] * 0.9, R * 0.55, C["depth"], C, twigs)
    make("Wood", bm, bark, 0.035)

    spots = []
    for pts in twigs:
        spots.append(pts[-1])
        if C["along"]:
            spots.append(pts[len(pts) // 2])
    lr = C["leaf_r"]
    mode = C["leaf"]
    bm = bmesh.new()
    cards = bmesh.new()
    cards2 = bmesh.new()
    for p in spots:
        r = lr * ru(0.65, 1.3)
        if mode == "clump":
            blob(bm, p + V3(0, 0, r * 0.25), r, (1, 1, 0.8), 0.25)
        elif mode == "ragged":
            ragged_blob(bm, p + V3(0, 0, r * 0.2), r)
        elif mode == "pads":
            blob(bm, p + V3(0, 0, 0.12), r * 0.95, (1.3, 1.3, 0.3), 0.2)
        elif mode == "cards":
            nc = int(C["cards"] * 1.5)
            n2 = int(nc * C["mix"])
            top = C.get("top", False)
            card_shell(cards, p, r, nc - n2, C["card_len"], 1.0 if top else 0.5, top, C["shape"], C["wr"])
            if n2:
                card_shell(cards2, p, r, n2, C["card_len"], 1.0 if top else 0.5, top, C["shape"], C["wr"])
        elif mode == "twotone":
            blob(bm, p, r * 0.85, (1, 1, 0.8), 0.25)
            card_shell(cards, p + V3(0, 0, r * 0.25), r * 0.85, C["cards"], C["card_len"], 1.2, True)
        elif mode == "mixed":
            blob(bm, p + V3(0, 0, r * 0.2), r, (1, 1, 0.8), 0.25)
            card_shell(cards, p + V3(0, 0, r * 0.2), r * 1.05, C["cards"], C["card_len"], 0.3)
    if mode in ("cards", "twotone"):
        if mode == "cards":
            bm.free()
        else:
            make("Clumps", bm, leaf, 0.05)
        bright = leaf if mode == "cards" else leaf_mat(f"TRG_{nm}LeafSun", [GREENS[C["green"]][2], GREENS[C["green"]][3],
                                                                                  (0.85, 0.95, 0.55), (1.0, 1.0, 0.8)], 0.15)
        make("Leaves", cards, bright, 0.0)
        if C.get("mix"):
            make("Leaves2", cards2, leaf_mat(f"TRG_{nm}Leaf2", GREENS[C["mix_green"]]), 0.0)
        else:
            cards2.free()
    else:
        make("Clumps", bm, leaf, 0.05)
        if mode == "mixed":
            make("Leaves", cards, leaf, 0.0)
        else:
            cards.free()
        cards2.free()
    if C.get("fruit"):
        fb = bmesh.new()
        for p in random.sample(spots, min(C["fruit"], len(spots))) + random.sample(spots, min(C["fruit"] // 2, len(spots))):
            blob(fb, p + V3(ru(-0.35, 0.35), ru(-0.6, -0.2), ru(-0.45, -0.1)), 0.12, (1, 1, 0.95), 0.05, 1, 2)
        make("Fruit", fb, leaf_mat(f"TRG_{nm}Fruit", [(0.3, 0.02, 0.02), (0.72, 0.06, 0.05), (0.95, 0.22, 0.12), (1.0, 0.7, 0.55)], 0.0), 0.02)
    patch(o, 3.6, GRASS_GND)
    tufts(o, 9, 1.0, 3.3, GRASS)
    stones(o, 3, 1.5, 3.2)
    if C["falling"]:
        fall = glow(f"TRG_{nm}Fall", GREENS[C["mix_green"] if C.get("mix") else C["green"]][2], 1.0, 1.0)
        top = max(p.z for p in spots) if spots else 5.0
        drift("Fall", o, C["falling"], lambda: card_bm(0.08, 0.12), fall, in_canopy(V3(0, 0, top - 1.2), 2.6, 0.8), 120,
              V3(0.5, 0, -1.4), 0.5, 6.0, 1.0, True)
    ROOT[0]["sway"] = C["sway"]
    return len(twigs)


LOW = "low" in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
if LOW:
    OUT_BLEND = os.path.join(HERE, "trees2_toon_low.blend")

# ================================================================== low-poly mode
# Same RNG draws as the full build, so the branch structure is identical; only the mesh density changes:
#   limbs: catmull x1 (control points only), fewer sides by depth, no end caps; depth 0-1 limbs go to an un-inked
#   "Twigs" object (the solidify outline only doubles trunk + main limbs);
#   leaves: one quad (2 tris) per card, leaf silhouette cut by an alpha mask from its UVs; ~0.3x the cards (0.2x on along-the-twig trees) at 1.7x size.
TWIG_BM = [None]
LOW_SIDES = {5: 3, 6: 3, 7: 5, 8: 6}
if LOW:
    _limb_full = limb

    def limb(bm, p0, d, length, r0, r1, bend=0.25, segs=5, wob=0.15, sides=8, up=0.0):
        pts = [p0.copy()]
        dd = d.normalized()
        p = p0.copy()
        for _ in range(segs):
            dd = (dd + V3(ru(-bend, bend), ru(-bend, bend), ru(-bend, bend) * 0.5 + up)).normalized()
            p = p + dd * (length / segs)
            pts.append(p.copy())
        pts = catmull(pts, 1)
        target = TWIG_BM[0] if (TWIG_BM[0] is not None and sides <= 6) else bm
        tube(target, pts, taper(len(pts), r0, r1), LOW_SIDES.get(sides, max(3, sides - 2)), wob, cap=False)
        return pts

    def leaf_card(bm, c, n, L, W, shape="pointed"):
        n = n.normalized()
        a, b = basis(n)
        th = ru(0, TAU)
        t = a * math.cos(th) + b * math.sin(th)
        sd = n.cross(t)
        w = max(W, L * 0.3)
        pts = [c - t * L * 0.5 - sd * w * 0.5, c + t * L * 0.5 - sd * w * 0.5 + n * L * 0.1,
               c + t * L * 0.5 + sd * w * 0.5 + n * L * 0.1, c - t * L * 0.5 + sd * w * 0.5]
        leaf_uv(bm, bm.faces.new([bm.verts.new(q) for q in pts]), c, t, sd, L, W)


def leaf_mask(mat, shape, narrow=1.0):
    """Alpha-cut the leaf silhouette out of the quad from its UVs (u stem->tip, v across)."""
    nt = mat.node_tree
    M = _M(nt)
    uv = nt.nodes.new("ShaderNodeUVMap")
    uv.uv_map = "UVMap"
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv.outputs["UV"], sep.inputs[0])
    u, v = sep.outputs["X"], sep.outputs["Y"]
    x = M("SUBTRACT", M("MULTIPLY", u, 2.0), 1.0)
    y = M("SUBTRACT", M("MULTIPLY", v, 2.0), 1.0)
    if shape == "round":
        mask = M("LESS_THAN", M("ADD", M("MULTIPLY", x, x), M("MULTIPLY", y, y)), 0.96)
    elif shape == "lobed":
        r = M("SQRT", M("ADD", M("MULTIPLY", x, x), M("MULTIPLY", y, y)))
        th = M("ARCTAN2", y, x)
        mask = M("LESS_THAN", r, M("ADD", 0.5, M("MULTIPLY", M("ABSOLUTE", M("COSINE", M("MULTIPLY", th, 2.5))), 0.48)))
    else:
        edge = M("MULTIPLY", M("POWER", M("MAXIMUM", M("SINE", M("MULTIPLY", u, math.pi)), 0.0), 0.75), 0.96 * narrow)
        mask = M("LESS_THAN", M("ABSOLUTE", y), edge)
    mix = next(nd for nd in nt.nodes if nd.type == "MIX_SHADER")
    nt.links.new(mask, mix.inputs["Fac"])



if LOW:          # display soil / tufts / stones -> hidden TRG_DisplayGround (the game has its own ground)
    def display_ground():
        c = bpy.data.collections.get("TRG_DisplayGround")
        if not c:
            c = bpy.data.collections.new("TRG_DisplayGround")
            scene.collection.children.link(c)
            c.hide_viewport = True
            c.hide_render = True
        return c

    def _to_display(fn):
        def wrapped(*a, **kw):
            before = set(CUR[0].objects)
            fn(*a, **kw)
            for ob in set(CUR[0].objects) - before:
                CUR[0].objects.unlink(ob)
                display_ground().objects.link(ob)
        return wrapped

    patch, tufts, stones = _to_display(patch), _to_display(tufts), _to_display(stones)
    _blob_full = blob

    def blob(bm, c, r, sc=(1, 1, 1), lump=0.22, flat_bottom=0.55, subd=3):
        return _blob_full(bm, c, r, sc, lump, flat_bottom, 1 if r < 0.25 else min(subd, 2))


# ================================================================== build
for i, nm in enumerate(NAMES2):
    random.seed(300 + i)
    o = ORIGINS[i]
    CUR[0] = COLL[nm]
    PRE[0] = f"TRG_{nm}_"
    root = bpy.data.objects.new(f"TRG_{nm}_Root", None)
    root.empty_display_size = 0.5
    COLL[nm].objects.link(root)
    root.location = o
    ROOT[0] = root
    C = dict(BASE, **SPECS[nm])
    if LOW:
        C["cards"] = max(8, int(C["cards"] * (0.2 if C["along"] else 0.3)))
        C["card_len"] = C["card_len"] * 1.7
        TWIG_BM[0] = bmesh.new()
    n_tw = build_generic(o, nm, C)
    if LOW:
        make("Twigs", TWIG_BM[0], bpy.data.materials[f"TRG_{nm}Bark"], 0.0)
        TWIG_BM[0] = None
        for suf in ("Leaf", "Leaf2"):
            m = bpy.data.materials.get(f"TRG_{nm}{suf}")
            if m:
                leaf_mask(m, C["shape"], C["wr"] / 0.3 if C["wr"] < 0.3 else 1.0)
    amp = math.radians(root["sway"])
    ph = random.uniform(0, TAU)
    for f in range(1, 122, 15):
        t = (f - 1) / 120 * TAU
        tn.key(root, f, rot=(math.sin(t + ph) * amp * 0.6, math.sin(t * 2 + ph) * amp * 0.25 + math.cos(t + ph) * amp, 0))
    tn.make_cyclic(root)
    cu = bpy.data.curves.new(f"TRG_{nm}_Label", "FONT")
    cu.body = TITLES2[i]
    cu.size = 0.75
    cu.align_x = "CENTER"
    cu.extrude = 0.02
    lb = bpy.data.objects.new(f"TRG_{nm}_Label", cu)
    COLL[nm].objects.link(lb)
    lb.data.materials.append(M_LABEL_T)
    lb.location = o + V3(0, -4.9, 0.05)
    lb.rotation_euler = cam_rot
    print("TREE", nm, n_tw, "twigs", flush=True)

# ================================================================== stage
CUR[0] = COLL["Stage"]
cam_data = bpy.data.cameras.new("TRG_Cam")
cam = bpy.data.objects.new("TRG_Cam", cam_data)
COLL["Stage"].objects.link(cam)
cam_data.type = "ORTHO"
cam_data.ortho_scale = 92.0
cam_data.clip_end = 400
cam.location = GRID_CENTER + toward_cam * 120
cam.rotation_euler = cam_rot
scene.camera = cam
ld = bpy.data.lights.new("TRG_Sun", "SUN")
ld.energy = 2.6
sun = bpy.data.objects.new("TRG_Sun", ld)
sun.rotation_euler = Vector((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
COLL["Stage"].objects.link(sun)
bm = bmesh.new()
bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=140)
me = bpy.data.meshes.new("TRG_Ground")
bm.to_mesh(me)
bm.free()
ground = bpy.data.objects.new("TRG_Ground", me)
COLL["Stage"].objects.link(ground)
ground.location = GRID_CENTER
ground.data.materials.append(tn.flat_material("TRG_GroundMat", (0.1, 0.1, 0.11)))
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
    tn.setup_bloom(scene, "TRG_Bloom", threshold=1.3, strength=0.4)
except Exception:  # noqa: BLE001
    pass
scene.frame_set(1)
os.makedirs(HERE, exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("RESULT trees2:", sum(len(c.objects) for c in COLL.values()), "objects")
