"""Asphodel Depths modular kit (Trials realm 2): every piece as a face-coloured MB plus its placement metadata.
Pure Python (imported by build.py inside Blender and by asph_layouts.py for metadata).

Same piece-id vocabulary, grid and conventions as the Necropolis kit (vfx/dungeon/necropolis/scripts/kit.py), so the
layout assembler and DungeonBuilder treat both realms alike; the ids keep their role, the look is the underworld's:
  floor_*      basalt flags (floor_3: an asphodel inlay), floor_big_2x2 / 4x4: bone mosaics (soul rosette, Hades seal)
  sand_*       ash drifts with asphodel spikes                  wall_*     basalt ashlar, meander frieze, dentil cornice
               (wall_1 ossuary niches, wall_2 cracked with soul light, wall_3 a votive niche)
  arch_*       Greek propylon (lintel with triglyphs; _lo: piers with soul-fire bowls)
  gate_*       iron spear bars / a bronze bident door            pillar_*   Doric column, ossuary pillar, broken drum
  flame_*      teal soul fire                                    brazier_*, torch_0 (a Charon lantern on a bracket)
  sarcophagus_*  marble chest / opened basalt coffin             statue_jackal  hooded mourner with a lantern
  statue_sphinx  reclining three-headed Cerberus (1 x 2)         obelisk_0  funerary stele with an anthemion
  urn_*        white-ground lekythoi / a black amphora           rubble_*   fallen masonry, ash, asphodels
  fork_plinth, boss_dais (Hades' throne), shrine_0 (Persephone's altar), fountain_0 (Lethe), shop_stall_0 (Charon's
  stall: obols), entrance_0 (the arrival stair), pit_4x4 (a Styx pool with Charon's skiff)
Extra pieces (the Styx channels that cross rooms): water_0 (one cell of river), water_bank_0 (a bank on the cell's +Y
edge), bridge_0 (bridge deck with a balustrade on +X), bridge_1 (deck only).

META[pid]: kind, cells, col, lights, children, floors, glow, fade (see the Necropolis kit). Soul-fire pieces are
registered with glow=False on purpose: DungeonBuilder paints Glow pieces orange Neon, which would undo the teal.
"""
import math
import random

from asph_common import (ASH, ASH_DK, ASH_LT, ASPH_P, ASPH_W, BONE, BONE_DK, BONE_LT, BRONZE, BRONZE_DK, BRONZE_LT, CAP,
                         CELL, COAL, FLAG_A, FLAG_B, FLAG_C, FLAG_D, GROUT, HC, INK, IRON, IRON_LT, LETHE, LETHE_LT, MARBLE,
                         MARBLE_DK, MARBLE_LT, MB, POME, POME_DK, SHADOW, SOUL, SOUL_DK, SOUL_LIGHT, SOUL_LT, SOUL_W,
                         STALK, STONE, STONE_DK, STONE_LT, STONE_MD, STONE_SH, STYX, STYX_LT, STYX_MD, VERD, VIOLET,
                         VIOLET_DK, VIOLET_LT, VOID, WOOD, WOOD_DK, glyph_px, meander_px, mul, vary)

WH = 3.45
LH = 1.2
WALL_FADE = [(2.6, 0.84), (3.05, 0.72)]
PILLAR_FADE = [(2.9, 0.86)]
WATER_Z = -0.5

PIECES = {}
META = {}


def register(pid, mb, kind, cells=(1, 1), col=(), lights=(), children=(), floors=(), glow=False, fade=None, note=""):
    PIECES[pid] = (mb, fade)
    META[pid] = dict(kind=kind, cells=tuple(cells), col=list(col), lights=list(lights), children=list(children),
                     floors=list(floors), glow=glow, fade=fade, note=note, tris=mb.tris())


def rng(pid):
    return random.Random(sum(ord(c) * (i + 11) for i, c in enumerate(pid)) + 7)


def rot_y90(mb, off=(0, 0, 0)):
    out = MB()
    for p in mb.v:
        out.v.append((p[2] + off[0], p[1] + off[1], -p[0] + off[2]))
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


def rot_xm90(mb, off=(0, 0, 0)):
    """(x, y, z) -> (x, z, -y): a disc facing +z ends up facing +y."""
    out = MB()
    for p in mb.v:
        out.v.append((p[0] + off[0], p[2] + off[1], -p[1] + off[2]))
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


SIDES = {"+y": 0.0, "+x": -math.pi / 2, "-y": math.pi, "-x": math.pi / 2}
DIRV = {"+y": (0, 1), "+x": (1, 0), "-y": (0, -1), "-x": (-1, 0)}


# ================================================================== small shared shapes
def soul_flame(mb, x, y, z, s=1.0, n=5):
    """Inline teal flame (glow faces), for pieces that carry their own small fire (no light)."""
    for L, (r0, h, c) in enumerate(((0.36, 0.95, SOUL), (0.24, 0.72, SOUL_LT), (0.13, 0.46, SOUL_W))):
        r0, h = r0 * s, h * s
        ring = [(x + r0 * math.cos(2 * math.pi * k / n + L), y + r0 * math.sin(2 * math.pi * k / n + L), z) for k in range(n)]
        mid = [(x + r0 * 0.7 * math.cos(2 * math.pi * k / n + L + 0.6), y + r0 * 0.7 * math.sin(2 * math.pi * k / n + L + 0.6), z + h * 0.45) for k in range(n)]
        tip = (x + 0.03 * L * s, y - 0.02 * L * s, z + h)
        for k in range(n):
            k2 = (k + 1) % n
            mb.quad(ring[k], ring[k2], mid[k2], mid[k], c, flag=1)
            mb.poly((mid[k], mid[k2], tip), c, flag=1)


def asphodel(mb, r, x, y, z=0.0, h=None):
    """One asphodel spike: a thin stalk with white star blossoms up its top half."""
    h = h or r.uniform(0.45, 0.8)
    lean = (r.uniform(-0.06, 0.06), r.uniform(-0.06, 0.06))
    mb.frustum(x, y, z, z + h, 0.025, 0.025, 0.012, 0.012, STALK, bottom=False)
    for k in range(3):
        t = 0.55 + 0.17 * k
        bx, by, bz = x + lean[0] * t, y + lean[1] * t, z + h * t
        s = 0.07 - 0.012 * k
        c = ASPH_W if (k + int(x * 10)) % 3 else ASPH_P
        mb.cbox(bx, by, bz, s * 2, s * 2, s * 1.2, c, rot=r.uniform(0, 1.5), pivot=(bx, by), skip=("-z",))


def ash_field(mb, hfn, rect, res, base=0.02, cols=(ASH_DK, ASH, ASH_LT)):
    """Heightfield ash drift (the Necropolis sand_field with the ash palette)."""
    x0, y0, x1, y1 = rect
    nx, ny = max(1, round((x1 - x0) / res)), max(1, round((y1 - y0) / res))
    H = {}
    for i in range(nx + 1):
        for j in range(ny + 1):
            H[i, j] = hfn(x0 + (x1 - x0) * i / nx, y0 + (y1 - y0) * j / ny)
    lo, md, hi = cols
    for i in range(nx):
        for j in range(ny):
            hs = [H[i, j], H[i + 1, j], H[i + 1, j + 1], H[i, j + 1]]
            if max(hs) <= 0.0:
                continue
            ps = [(x0 + (x1 - x0) * a / nx, y0 + (y1 - y0) * b / ny, max(base, hh + base))
                  for (a, b), hh in zip(((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)), hs)]
            m = sum(hs) / 4
            c = hi if m > 0.2 else (md if m > 0.07 else lo)
            if max(hs) - min(hs) > res * 0.55:
                c = mul(c, 0.86)
            mb.quad(ps[0], ps[1], ps[2], ps[3], c)


def jar(mb, x, y, s, body, band_col, neck=None):
    prof = [(0.1, 0), (0.17, 0.06), (0.2, 0.32), (0.17, 0.52), (0.07, 0.6), (0.06, 0.74), (0.11, 0.78), (0.0, 0.8)]
    prof = [(a * s, b * s) for a, b in prof]
    mb.lathe(prof, 8, lambda k, j, p: band_col if j == 2 else (neck if (neck and j >= 4) else body), cx=x, cy=y)


# ================================================================== floors
def slab(mb, x0, y0, x1, y1, col, z1=0.0, z0=-0.3):
    mb.box(x0, y0, z0, x1, y1, z1, mul(col, 0.8), top=col, skip=("-z",))


def grout_plate(mb, w=CELL, d=CELL):
    mb.box(-w / 2, -d / 2, -0.3, w / 2, d / 2, -0.05, GROUT, skip=("-z",))


def floor_0():
    r, mb = rng("f0"), MB()
    grout_plate(mb)
    g = 0.035
    for ix in (0, 1):
        for iy in (0, 1):
            x0, y0 = -HC + ix * 1.5, -HC + iy * 1.5
            slab(mb, x0 + g, y0 + g, x0 + 1.5 - g, y0 + 1.5 - g, vary(r.choice((FLAG_A, FLAG_B, FLAG_A)), r, 0.05))
    return mb


def floor_1():
    """Long slabs laid north-south (the Necropolis runs them east-west)."""
    r, mb = rng("f1"), MB()
    grout_plate(mb)
    g = 0.035
    cols = [[(-1.5, 0.3), (0.3, 1.5)], [(-1.5, -0.6), (-0.6, 1.5)], [(-1.5, 0.9), (0.9, 1.5)]]
    for k, col in enumerate(cols):
        x0 = -HC + k
        for (a, b) in col:
            slab(mb, x0 + g, a + g, x0 + 1 - g, b - g, vary(r.choice((FLAG_A, FLAG_B, FLAG_C)), r, 0.04))
    return mb


def floor_2():
    """Cracked flags: a soul-lit fissure, an ash patch and bone shards."""
    r, mb = rng("f2"), MB()
    grout_plate(mb)
    g = 0.035
    slab(mb, -HC + g, -HC + g, 0 - g, 0 - g, vary(FLAG_B, r))
    slab(mb, 0 + g, 0 + g, HC - g, HC - g, vary(FLAG_A, r))
    slab(mb, -HC + g, 0 + g, 0 - g, HC - g, vary(FLAG_D, r), z1=-0.04)
    # the split slab with the fissure between its halves
    slab(mb, 0 + g, -HC + g, 0.62, 0 - g, vary(FLAG_C, r))
    slab(mb, 0.8, -HC + g, HC - g, 0 - g, vary(FLAG_D, r), z1=-0.03)
    pts = [(0.66, -1.45), (0.74, -1.0), (0.68, -0.6), (0.77, -0.05)]
    for (a, b) in zip(pts, pts[1:]):
        mb.quad((a[0] - 0.035, a[1], -0.06), (a[0] + 0.035, a[1], -0.06), (b[0] + 0.035, b[1], -0.06), (b[0] - 0.035, b[1], -0.06), SOUL_DK, flag=1)
    ash_field(mb, lambda x, y: 0.09 - 0.11 * math.hypot((x + 0.7) / 1.0, (y - 0.7) / 0.7) + 0.02 * math.sin(x * 5 + y * 3),
              (-1.5, 0.0, 0.0, 1.5), 0.25, base=0.035)
    for _ in range(4):
        px, py = r.uniform(-1.2, 1.2), r.uniform(-1.2, 1.2)
        s = r.uniform(0.08, 0.16)
        mb.cbox(px, py, 0.0, s * 1.8, s * 0.5, s * 0.4, BONE_DK, rot=r.uniform(0, 3), pivot=(px, py))
    return mb


def pixel_floor(mb, size, n, colfn, z=0.0, side=FLAG_B):
    mb.box(-size / 2, -size / 2, -0.3, size / 2, size / 2, z, mul(side, 0.8), skip=("+z", "-z"))
    mb.panel((-size / 2, -size / 2, z), (1, 0, 0), (0, 1, 0), size, size, n, n, colfn)


def floor_3():
    """Asphodel inlay: a bone six-petal flower on violet inside a slab border."""
    n = 24

    def f(i, j):
        c = (n - 1) / 2
        dx, dy = i - c, j - c
        if i % 12 == 0 or j % 12 == 0:
            return GROUT
        d = math.hypot(dx, dy)
        a = math.atan2(dy, dx)
        if d < 1.6:
            return SOUL_DK
        if d < 7.4 and math.cos(a * 6) > (d - 2.0) / 5.4 * 1.5 - 0.5:
            return BONE if d > 2.6 else ASPH_P
        if 8.2 < d < 9.2:
            return VIOLET_DK
        return FLAG_A if ((i // 12) + (j // 12)) % 2 == 0 else FLAG_B
    mb = MB()
    pixel_floor(mb, CELL, n, f)
    return mb


def floor_big_2x2():
    """6 m soul rosette: meander ring in bone, a violet field with a twelve-ray star, teal heart."""
    n = 48

    def f(i, j):
        c = (n - 1) / 2
        dx, dy = (i - c) / 8.0, (j - c) / 8.0
        d = math.hypot(dx, dy)
        a = math.atan2(dy, dx)
        if d > 2.75:
            if i % 12 == 0 or j % 12 == 0:
                return GROUT
            return FLAG_A if ((i // 12) + (j // 12)) % 2 == 0 else FLAG_C
        if d < 0.45:
            return SOUL_LT
        if d < 0.75:
            return SOUL_DK
        if d < 0.88:
            return INK
        if d < 2.2:
            k = int((a + math.pi) / (2 * math.pi) * 24) % 2
            if math.cos(a * 12) > (d - 0.9) / 1.3 * 1.6 - 0.6:
                return BONE if k == 0 else BONE_DK
            return VIOLET_DK
        if d < 2.3:
            return BONE_DK
        if d < 2.65:
            # the meander, run round the ring
            k = int((a + math.pi) / (2 * math.pi) * 36)
            return BONE if (k % 3 == 0 or d < 2.38 or d > 2.57) else STONE_DK
        return INK
    mb = MB()
    pixel_floor(mb, 6.0, n, f)
    return mb


def floor_big_4x4():
    """12 m seal of the Underworld: meander square frame, a ring of skulls, Hades' bident on a violet disc."""
    n = 64
    s = 12.0 / n

    def f(i, j):
        x, y = (i + 0.5) * s - 6, (j + 0.5) * s - 6
        d = math.hypot(x, y)
        a = math.atan2(y, x)
        sq = max(abs(x), abs(y))
        if sq > 5.4:
            if i % 8 == 0 or j % 8 == 0:
                return GROUT
            return FLAG_B if ((i // 8) + (j // 8)) % 2 else FLAG_D
        if sq > 4.85:
            # meander along each side of the square
            along = (x if abs(y) > abs(x) else y) + 6
            u = int(along / s)
            v = int((sq - 4.85) / 0.55 * 7)
            return meander_px(u, 6 - min(6, v), 7, BONE, INK)
        if d < 1.7:
            gi, gj = int((x + 1.5) / 0.5), int((y + 1.75) / 0.5)
            if glyph_px("bident", gi, gj):
                return BONE_LT
            return VIOLET_DK
        if d < 1.9:
            return SOUL_DK
        if d < 2.05:
            return INK
        if d < 3.75:
            # eight skulls round the ring
            k = round((a + math.pi) / (2 * math.pi) * 8) % 8
            ca = -math.pi + k * 2 * math.pi / 8
            cx, cy = 2.9 * math.cos(ca), 2.9 * math.sin(ca)
            gi, gj = int((x - cx + 0.6) / 0.2), int((y - cy + 0.7) / 0.2)
            if glyph_px("skull", gi, gj):
                return BONE
            return FLAG_D if int((a + math.pi) / (2 * math.pi) * 32) % 2 else STONE_DK
        if d < 3.9:
            return BONE_DK
        if d < 4.05:
            return INK
        if i % 8 == 0 or j % 8 == 0:
            return GROUT
        return FLAG_A if ((i // 8) + (j // 8)) % 2 else FLAG_C
    mb = MB()
    pixel_floor(mb, 12.0, n, f)
    return mb


# ================================================================== ash + asphodels (the Necropolis sand slots)
def sand_0():
    r, mb = rng("sand_0"), MB()
    ash_field(mb, lambda x, y: 0.22 * (1 - math.hypot(x / 1.45, y / 1.25)) + 0.04 * math.sin(x * 3.1) * math.cos(y * 2.3),
              (-HC, -HC, HC, HC), 0.3)
    for _ in range(6):
        a, d = r.uniform(0, 6.28), r.uniform(0.0, 0.8)
        asphodel(mb, r, d * math.cos(a), d * math.sin(a), 0.08)
    return mb


def sand_1():
    """2 x 1 cells: a meadow strip of asphodels on a low ash ridge."""
    r, mb = rng("sand_1"), MB()
    ash_field(mb, lambda x, y: 0.3 * (1 - (x / 2.9) ** 2) * math.exp(-((y + 0.2 * math.sin(x)) / 0.85) ** 2) - 0.04,
              (-3.0, -HC, 3.0, HC), 0.3)
    for k in range(7):
        x = -2.4 + 4.8 * k / 6 + r.uniform(-0.15, 0.15)
        asphodel(mb, r, x, r.uniform(-0.5, 0.4), 0.06)
    return mb


def sand_2():
    """Ash banked against a wall at the back (-Y) with asphodels growing out of it."""
    r, mb = rng("sand_2"), MB()
    ash_field(mb, lambda x, y: (0.6 * max(0.0, (HC - y) / CELL) ** 1.6 * (1 - min(1.0, abs(x / 1.65)) ** 4)) - 0.03,
              (-HC, -HC - 0.05, HC, HC), 0.3)
    for _ in range(4):
        asphodel(mb, r, r.uniform(-1.0, 1.0), r.uniform(-1.3, -0.6), 0.2)
    return mb


# ================================================================== walls
def wall_core(mb, h=WH, col=STONE_SH):
    mb.box(-HC, -HC, -0.3, HC, HC, h, col, top=CAP, skip=("-z",))


def ashlar(mb, r, x0, x1, z0, z1, y, course=0.46, depth=0.04, cols=(STONE, STONE_MD, STONE_LT), missing=0.0):
    """Coursed basalt blocks (fewer, longer stones than the Necropolis, which reads heavier)."""
    z = z0
    k = 0
    while z < z1 - 0.05:
        zt = min(z1, z + course)
        x = x0 - (0.55 if k % 2 else 0.0)
        while x < x1 - 0.01:
            L = r.uniform(1.0, 1.6)
            a, b = max(x, x0), min(x + L, x1)
            if b - a > 0.14:
                if missing and r.random() < missing:
                    mb.box(a + 0.02, y - 0.12, z + 0.02, b - 0.02, y, zt - 0.02, SHADOW, skip=("-y", "+y"))
                    mb.poly([(a + 0.02, y - 0.12, z + 0.02), (b - 0.02, y - 0.12, z + 0.02), (b - 0.02, y - 0.12, zt - 0.02),
                             (a + 0.02, y - 0.12, zt - 0.02)], SHADOW)
                else:
                    mb.box(a + 0.018, y, z + 0.018, b - 0.018, y + depth, zt - 0.018, mul(r.choice(cols), 0.86),
                           sides={"+y": r.choice(cols)}, skip=("-y",))
            x += L
        z = zt
        k += 1


def frieze(mb, x0, x1, y, z0=1.98, z1=2.4):
    """Bone meander band between two bone fillets."""
    mb.box(x0, y, z0, x1, y + 0.06, z0 + 0.05, BONE_DK, top=BONE, sides={"+y": BONE}, skip=("-y",))
    n = max(6, round((x1 - x0) / 0.055))
    mb.panel((x0, y + 0.05, z0 + 0.05), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0 - 0.1, n, 7,
             lambda i, j: meander_px(i, j, 7, BONE, STONE_DK, STONE_DK))
    mb.box(x0, y, z1 - 0.05, x1, y + 0.06, z1, BONE_DK, top=BONE, sides={"+y": BONE}, skip=("-y",))


def cornice(mb, x0, x1, y, z0=2.95, z1=WH):
    """Dentil cornice under the dark wall top."""
    mb.box(x0, y, z0, x1, y + 0.08, z0 + 0.06, STONE_DK, top=STONE_MD, skip=("-y",))
    n = max(2, round((x1 - x0) / 0.25))
    for k in range(n):
        a = x0 + (x1 - x0) * k / n + 0.04
        b = x0 + (x1 - x0) * (k + 1) / n - 0.06
        mb.box(a, y, z0 + 0.06, b, y + 0.11, z0 + 0.2, BONE_DK, sides={"+y": BONE}, skip=("-y",))
    mb.box(x0, y, z0 + 0.2, x1, y + 0.18, z1, STONE_DK, top=CAP, sides={"+y": STONE_MD}, skip=("-y",))


def skull_niche(mb, x0, x1, z0, z1, y, depth=0.22):
    """A recessed ossuary niche stacked with skulls (bone pixel skulls on the dark)."""
    mb.box(x0, y - depth, z0, x1, y + 0.01, z1, STONE_SH, skip=("+y", "-y"))
    nu, nv = 12, 14
    mb.panel((x0, y - depth, z0), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0, nu, nv,
             lambda i, j: BONE if glyph_px("skull", i % 6, j % 7) else (SHADOW if j % 7 else BONE_DK))
    mb.box(x0 - 0.05, y, z0 - 0.06, x1 + 0.05, y + 0.07, z0, BONE_DK, top=BONE, skip=("-y",))


def face_basalt(mb, r, x0, x1, style=0):
    y = HC
    mb.box(x0, y, -0.3, x1, y + 0.09, 0.35, STONE_DK, top=STONE_MD, skip=("-y",))          # plinth
    if style == 1:
        ashlar(mb, r, x0, x1, 0.35, 0.55, y, course=0.2)
        for k in range(2):
            a = x0 + 0.25 + k * 1.35
            skull_niche(mb, a, a + 1.1, 0.6, 1.75, y)
        ashlar(mb, r, x0, x1, 1.75, 1.98, y, course=0.23)
        for xx in (x0, x0 + 1.35 + 0.15, x1 - 0.25):
            mb.box(xx, y, 0.55, xx + 0.25, y + 0.04, 1.75, STONE_MD, sides={"+y": STONE}, skip=("-y",))
    elif style == 2:
        ashlar(mb, r, x0, x1, 0.35, 1.98, y, missing=0.2)
        pts = [(x0 + 0.9, 0.4), (x0 + 1.1, 0.95), (x0 + 0.95, 1.4), (x0 + 1.3, 1.95)]
        for (a, b) in zip(pts, pts[1:]):
            mb.quad((a[0] - 0.035, y + 0.045, a[1]), (a[0] + 0.035, y + 0.045, a[1]), (b[0] + 0.035, y + 0.045, b[1]),
                    (b[0] - 0.035, y + 0.045, b[1]), SOUL, flag=1)
    else:
        ashlar(mb, r, x0, x1, 0.35, 1.98, y)
    frieze(mb, x0, x1, y)
    ashlar(mb, r, x0, x1, 2.4, 2.95, y, course=0.28, cols=(STONE_MD, STONE, STONE_DK))
    cornice(mb, x0, x1, y)


def votive_niche(mb, r):
    """wall_3: an arched niche with a mourner relief over a soul-fire votive bowl."""
    y = HC
    mb.box(-HC, y, -0.3, HC, y + 0.09, 0.35, STONE_DK, top=STONE_MD, skip=("-y",))
    ashlar(mb, r, -HC, -0.75, 0.35, 1.98, y)
    ashlar(mb, r, 0.75, HC, 0.35, 1.98, y)
    for sx in (-1, 1):                                                   # bone pilasters framing the niche
        x0, x1 = sorted((sx * 0.62, sx * 0.85))
        mb.box(x0, y, 0.35, x1, y + 0.14, 2.35, BONE_DK, sides={"+y": BONE}, top=BONE)
    mb.box(-0.62, y - 0.3, 0.35, 0.62, y + 0.01, 2.2, STONE_SH, skip=("+y", "-y", "-z"))
    # stepped (corbelled) arch head
    for k, (hw, z) in enumerate(((0.62, 2.2), (0.46, 2.32), (0.28, 2.42))):
        mb.box(-hw, y - 0.3, z - 0.12, hw, y + 0.01, z, SHADOW, skip=("+y",))
    # the relief: a hooded mourner in bone on the niche back
    nu, nv = 12, 24

    def fig(i, j):
        cx = 5.5
        if j < 2:
            return STONE_MD
        w = 2.2 + (12 - j) * 0.18 if j < 12 else (1.6 if j < 20 else 0)
        if j >= 20 and abs(i - cx) < 1.6 - (j - 20) * 0.3:
            return BONE_DK
        if j < 20 and abs(i - cx) < w:
            return BONE if (i + j) % 7 else BONE_DK
        return VIOLET_DK
    mb.panel((-0.55, y - 0.29, 0.75), (1, 0, 0), (0, 0, 1), 1.1, 1.4, nu, nv, fig)
    mb.cyl(0, y - 0.05, 0.35, 0.62, 0.2, 0.26, 8, BRONZE_DK, top=COAL)                 # votive bowl
    soul_flame(mb, 0, y - 0.05, 0.6, 0.45)
    frieze(mb, -HC, -0.85, y)
    frieze(mb, 0.85, HC, y)
    ashlar(mb, r, -HC, HC, 2.4, 2.95, y, course=0.28, cols=(STONE_MD, STONE, STONE_DK))
    cornice(mb, -HC, HC, y)


def corner_post(mb, sx, sy):
    x0, x1 = sorted((sx * HC, sx * (HC + 0.3)))
    y0, y1 = sorted((sy * HC, sy * (HC + 0.3)))
    mb.box(x0, y0, -0.3, x1, y1, 2.95, STONE_MD, top=CAP)
    for z in (0.35, 1.98, 2.35):
        mb.box(x0 - 0.012, y0 - 0.012, z, x1 + 0.012, y1 + 0.012, z + 0.05, BONE, skip=("-z",))
    mb.box(x0, y0, 2.95, x1, y1, WH, STONE_DK, top=CAP)


def wall_piece(pid, faces, style=0):
    r = rng(pid)
    mb = MB()
    wall_core(mb)
    for s in faces:
        f = MB()
        if style == 3 and s == "+y":
            votive_niche(f, r)
        else:
            face_basalt(f, r, -HC, HC, style if s == "+y" else 0)
        mb.merge(f, SIDES[s])
    for a in faces:
        for b in faces:
            da, db = DIRV[a], DIRV[b]
            if da[0] * db[0] + da[1] * db[1] == 0 and a < b:
                corner_post(mb, da[0] + db[0], da[1] + db[1])
    return mb


def wall_low(pid, broken=False):
    """Camera-side parapet: basalt with a bone meander rail; the broken one sprouts asphodels."""
    r = rng(pid)
    mb = MB()
    top = 0.85 if broken else 1.0
    mb.box(-HC, -HC, -0.3, HC, HC, top, STONE_SH, top=CAP, skip=("-z",))
    for s, ang in SIDES.items():
        f = MB()
        f.box(-HC, HC, -0.3, HC, HC + 0.06, 0.22, STONE_DK, top=STONE_MD, skip=("-y",))
        ashlar(f, r, -HC, HC, 0.22, 0.72, HC, course=0.25)
        f.panel((-HC, HC + 0.04, 0.72), (1, 0, 0), (0, 0, 1), CELL, 0.13, 30, 7,
                lambda i, j: meander_px(i, j, 7, BONE, STONE_DK, BONE_DK))
        if not broken:
            f.box(-HC, HC, 0.85, HC, HC + 0.04, 1.0, STONE_DK, top=STONE_MD, skip=("-y",))
        mb.merge(f, ang)
    if broken:
        for _ in range(4):
            x, y = r.uniform(-1.2, 1.2), r.uniform(-1.2, 1.2)
            s = r.uniform(0.25, 0.45)
            mb.cbox(x, y, top, s, s * 0.8, s * 0.5, vary(STONE_LT, r), rot=r.uniform(0, 3), pivot=(x, y))
        ash_field(mb, lambda x, y: 0.22 * (1 - math.hypot((x + 0.5) / 1.4, y / 1.6)), (-HC, -HC, HC, HC), 0.3, base=top)
        for _ in range(5):
            asphodel(mb, r, r.uniform(-1.2, 0.6), r.uniform(-1.1, 1.1), top + 0.05)
    else:
        mb.box(-HC - 0.06, -HC - 0.06, 1.0, HC + 0.06, HC + 0.06, LH, STONE_DK, top=MARBLE_DK)
        mb.box(-HC + 0.3, -HC + 0.3, LH, HC - 0.3, HC - 0.3, LH + 0.02, STONE_SH, top=mul(STONE_DK, 0.9))
    return mb


def wall_cap():
    mb = MB()
    wall_core(mb, col=STONE_DK)
    return mb


# ================================================================== doorways and gates
def pier(mb, cx, h, lintel):
    """Propylon pier: square basalt pier with bone fluting strips and a Doric capital."""
    bx, by = 0.45, 1.7
    mb.box(cx - bx - 0.06, -by - 0.06, 0, cx + bx + 0.06, by + 0.06, 0.32, STONE_DK, top=STONE_MD)
    mb.frustum(cx, 0, 0.32, h - 0.3, bx, by, bx * 0.9, by * 0.96, STONE, top=STONE_MD)
    for sy in (-1, 1):
        for k in (-1, 1):
            x = cx + k * 0.2
            y = sy * by * 0.98
            y0, y1 = sorted((y, y + sy * 0.05))
            mb.box(x - 0.045, y0, 0.4, x + 0.045, y1, h - 0.45, BONE_DK, sides={"+y" if sy > 0 else "-y": BONE}, skip=("-z", "+z", "-y" if sy > 0 else "+y"))
    mb.box(cx - bx - 0.1, -by - 0.1, h - 0.3, cx + bx + 0.1, by + 0.1, h - 0.18, BONE_DK, top=BONE)      # echinus band
    mb.box(cx - bx - 0.14, -by - 0.14, h - 0.18, cx + bx + 0.14, by + 0.14, h, STONE_DK, top=CAP)      # abacus


def arch(pid, w, lintel=True):
    mb = MB()
    h = 3.6 if lintel else 1.6
    for sx in (-1, 1):
        pier(mb, sx * w / 2, h, lintel)
    if lintel:
        x0, x1 = -w / 2 - 0.6, w / 2 + 0.6
        mb.box(x0, -0.8, h, x1, 0.8, h + 0.32, STONE_DK, top=CAP)                     # architrave
        mb.box(x0, -0.86, h + 0.32, x1, 0.86, h + 0.38, BONE_DK, top=BONE)            # taenia
        nu = round((x1 - x0) / 0.12)
        for sgn in (1, -1):
            u = (1, 0, 0) if sgn > 0 else (-1, 0, 0)
            o = (x0, sgn * 0.8, h + 0.38) if sgn > 0 else (x1, sgn * 0.8, h + 0.38)

            def tri(i, j, nu=nu):
                k = i % 7
                if j == 0 or j == 3:
                    return BONE_DK
                if k < 3:
                    return BONE if k % 2 == 0 else BONE_DK
                return VIOLET_DK if 3 <= k <= 5 else STONE_DK
            mb.box(x0, -0.8, h + 0.38, x1, 0.8, h + 0.78, STONE_DK, skip=("-z", "+y", "-y"))
            mb.panel(o, u, (0, 0, 1), x1 - x0, 0.4, nu, 4, tri)
        mb.box(x0 - 0.1, -0.95, h + 0.78, x1 + 0.1, 0.95, h + 0.9, BONE_DK, top=STONE_MD)  # cornice
        mb.box(x0 - 0.05, -0.85, h + 0.9, x1 + 0.05, 0.85, h + 0.98, STONE_DK, top=CAP)
        # a skull acroterion at the centre
        mb.cbox(0, 0, h + 0.98, 0.5, 0.5, 0.35, BONE_DK, top=BONE)
        mb.cbox(0, 0, h + 1.33, 0.36, 0.36, 0.06, INK, top=INK)
    else:
        for sx in (-1, 1):                                                              # soul-fire bowls on the piers
            cx = sx * w / 2
            mb.lathe([(0.12, h), (0.34, h + 0.12), (0.4, h + 0.26), (0.32, h + 0.26), (0.0, h + 0.2)], 8,
                     lambda k, j, p: BRONZE if j < 2 else (BRONZE_LT if j == 2 else COAL), cx=cx)
            soul_flame(mb, cx, 0, h + 0.2, 0.55)
    col = [(sx * w / 2 - 0.5, -1.75, 0, sx * w / 2 + 0.5, 1.75, h) for sx in (-1, 1)]
    return mb, col


def gate_bars(w):
    """Iron spear bars with bone points, three rails and teal soul-glass studs."""
    mb = MB()
    W = w - 0.9
    x0, x1 = -W / 2, W / 2
    n = max(4, round(W / 0.36))
    for k in range(n + 1):
        x = x0 + W * k / n
        mb.box(x - 0.045, -0.05, 0, x + 0.045, 0.05, 2.9, IRON, top=IRON_LT, sides={"+y": IRON_LT, "-y": IRON_LT})
        mb.frustum(x, 0, 2.9, 3.25, 0.075, 0.03, 0.004, 0.004, BONE, bottom=False)
    for z in (0.15, 1.15, 2.35):
        mb.box(x0 - 0.05, -0.09, z, x1 + 0.05, 0.09, z + 0.13, IRON, top=IRON_LT, sides={"+y": IRON_LT, "-y": IRON_LT})
    for k in range(n):
        if k % 2 == 0:
            x = x0 + W * (k + 0.5) / n
            mb.cbox(x, 0, 1.62, 0.15, 0.14, 0.15, SOUL_DK, top=SOUL, rot=math.pi / 4, pivot=(x, 0), flag=1)
    return mb


def gate_slab(w):
    """The boss door: verdigris bronze leaves with Hades' bident and a meander frame."""
    mb = MB()
    W = w - 0.9
    mb.box(-W / 2, -0.25, 0, W / 2, 0.25, 3.4, BRONZE_DK, top=CAP)
    for sgn in (1, -1):
        y = sgn * 0.251
        u = (1, 0, 0) if sgn > 0 else (-1, 0, 0)
        o = (-W / 2 + 0.15, y, 0.15) if sgn > 0 else (W / 2 - 0.15, y, 0.15)
        nu, nv = 44, 26
        Wp = W - 0.3

        def f(i, j, nu=nu, nv=nv):
            if i < 2 or i >= nu - 2 or j < 2 or j >= nv - 2:
                return BRONZE_LT if (i in (0, nu - 1) or j in (0, nv - 1)) else BRONZE_DK
            if abs(i - nu / 2) < 0.6:
                return INK                                              # the seam between the leaves
            gi, gj = (i - (nu // 2 - 9)) // 3, (j - 5) // 2
            if 0 <= gi < 6 and 0 <= gj < 7 and glyph_px("bident", gi, gj):
                return BONE
            return VERD if (i // 4 + j // 4) % 2 else BRONZE
        mb.panel(o, u, (0, 0, 1), Wp, 3.1, nu, nv, f)
    return mb


# ================================================================== pillars
def pillar_0():
    """Fluted Doric column in grey-violet marble."""
    mb = MB()
    prof = [(0.66, 0.0), (0.66, 0.24), (0.5, 0.24), (0.46, 1.4), (0.42, 2.7), (0.5, 2.82), (0.62, 2.98), (0.0, 2.98)]

    def colfn(k, j, p):
        if j <= 1:
            return STONE_DK
        if j in (2, 3):
            return MARBLE if k % 2 == 0 else MARBLE_DK
        if j == 4:
            return BONE_DK
        return MARBLE_LT
    mb.lathe(prof, 16, colfn)
    mb.cbox(0, 0, 2.98, 1.3, 1.3, 0.28, STONE_DK, top=CAP, sides={"+y": MARBLE_DK, "-y": MARBLE_DK, "+x": MARBLE_DK, "-x": MARBLE_DK})
    return mb


def pillar_1():
    """Square ossuary pillar: basalt, skull niches on all four faces."""
    mb = MB()
    mb.cbox(0, 0, 0, 1.25, 1.25, 0.28, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.28, 0.98, 0.98, 2.82, STONE)
    mb.cbox(0, 0, 2.86, 1.12, 1.12, 0.12, BONE_DK, top=BONE)
    mb.cbox(0, 0, 2.98, 1.2, 1.2, 0.3, STONE_DK, top=CAP)
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        skull_niche(f, -0.32, 0.32, 1.0, 2.2, 0.49, depth=0.14)
        mb.merge(f, ang)
    return mb


def pillar_2():
    """Broken Doric stump and fallen drums."""
    r = rng("pillar_2")
    mb = MB()
    mb.lathe([(0.66, 0.0), (0.66, 0.24), (0.5, 0.24), (0.47, 1.0)], 16,
             lambda k, j, p: STONE_DK if j <= 1 else (MARBLE if k % 2 else MARBLE_DK), cap_top=False)
    ring = [(0.47 * math.cos(2 * math.pi * k / 16), 0.47 * math.sin(2 * math.pi * k / 16), 1.0 + r.uniform(0.0, 0.4)) for k in range(16)]
    for k in range(16):
        a, b = ring[k], ring[(k + 1) % 16]
        mb.quad((a[0], a[1], 1.0), (b[0], b[1], 1.0), b, a, MARBLE if k % 2 else MARBLE_DK)
    mb.poly(ring, MARBLE_LT)
    drum = MB()
    drum.lathe([(0.45, 0.0), (0.45, 0.8)], 12, lambda k, j, p: MARBLE if k % 2 else MARBLE_DK, cap_bot=True)
    mb.merge(rot_y90(drum).transformed(0.6, (0.4, 0.9, 0.45)))
    mb.merge(rot_y90(drum).transformed(-0.4, (-1.15, -0.55, 0.45)))
    return mb


# ================================================================== light sources
def flame(scale=1.0):
    mb = MB()
    layers = [(0.3, 1.25, SOUL), (0.2, 0.95, SOUL_LT), (0.11, 0.58, SOUL_W)]
    for L, (r0, h, c) in enumerate(layers):
        n = 5
        rings = []
        for j, (rr, zz, tw) in enumerate(((r0, 0.0, 0), (r0 * 0.9, h * 0.3, 0.6), (r0 * 0.35, h * 0.68, 1.3))):
            rings.append([(rr * math.cos(2 * math.pi * k / n + tw + L), rr * math.sin(2 * math.pi * k / n + tw + L), zz) for k in range(n)])
        tip = (0.05 * L, -0.03 * L, h)
        for j in range(2):
            for k in range(n):
                k2 = (k + 1) % n
                mb.quad(rings[j][k], rings[j][k2], rings[j + 1][k2], rings[j + 1][k], c, flag=1)
        for k in range(n):
            mb.poly((rings[2][k], rings[2][(k + 1) % n], tip), c, flag=1)
        mb.poly(rings[0][::-1], c, flag=1)
    for (x, y, h) in ((0.22, 0.1, 0.62), (-0.2, -0.12, 0.7), (0.05, -0.24, 0.5)):           # wisps
        mb.frustum(x, y, 0.15, h, 0.07, 0.07, 0.005, 0.005, SOUL, flag=1)
    return mb.transformed(0, (0, 0, 0), scale)


def brazier_0():
    """Bronze tripod with a shallow soul-fire bowl."""
    mb = MB()
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.5
        x, y = math.cos(a), math.sin(a)
        mb.frustum(x * 0.32, y * 0.32, 0.0, 0.9, 0.05, 0.05, 0.04, 0.04, BRONZE_DK, top=BRONZE)
        mb.cbox(x * 0.34, y * 0.34, 0, 0.16, 0.16, 0.08, BRONZE_DK, top=BRONZE, rot=a, pivot=(x * 0.34, y * 0.34))
    mb.cbox(0, 0, 0.5, 0.5, 0.5, 0.05, BRONZE_DK, top=BRONZE)
    mb.lathe([(0.12, 0.86), (0.4, 0.96), (0.5, 1.14), (0.54, 1.18), (0.44, 1.18), (0.0, 1.1)], 10,
             lambda k, j, p: (VERD if k % 2 else BRONZE) if j in (1, 2) else (BRONZE_DK if j < 1 else (COAL if j >= 4 else BRONZE_LT)))
    return mb


def brazier_1():
    """Great soul-fire bowl on a stepped basalt plinth (boss hall, start hall)."""
    mb = MB()
    mb.cbox(0, 0, 0, 1.5, 1.5, 0.2, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.2, 1.15, 1.15, 0.25, STONE, top=STONE_MD)
    mb.frustum(0, 0, 0.45, 0.75, 0.32, 0.32, 0.22, 0.22, STONE_DK, top=STONE_MD)
    mb.lathe([(0.22, 0.72), (0.66, 0.84), (0.88, 1.06), (0.94, 1.12), (0.8, 1.12), (0.0, 1.04)], 12,
             lambda k, j, p: (BONE if k % 3 == 0 else BRONZE) if j == 1 else (BRONZE if j <= 2 else (BRONZE_LT if j == 3 else COAL)))
    return mb


def torch_0():
    """Charon lantern: an iron bracket out of the wall face (+Y) and a hanging bronze lantern (pivot: floor at the wall)."""
    mb = MB()
    mb.box(-0.14, 0.0, 1.9, 0.14, 0.06, 2.45, IRON, sides={"+y": IRON_LT})
    mb.box(-0.04, 0.03, 2.3, 0.04, 0.55, 2.37, IRON, top=IRON_LT)                     # arm
    mb.box(-0.015, 0.47, 2.06, 0.015, 0.5, 2.3, IRON)                                  # hanger
    # lantern: frame posts, a cap and a floor, glass panes glowing faintly
    cx, cy, z0, z1 = 0.0, 0.485, 1.72, 2.06
    s = 0.13
    mb.box(cx - s - 0.02, cy - s - 0.02, z0 - 0.04, cx + s + 0.02, cy + s + 0.02, z0, BRONZE_DK, top=BRONZE)
    mb.frustum(cx, cy, z1, z1 + 0.1, s + 0.03, s + 0.03, 0.03, 0.03, BRONZE_DK, top=BRONZE)
    for (sx, sy) in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        mb.box(cx + sx * s - 0.015, cy + sy * s - 0.015, z0, cx + sx * s + 0.015, cy + sy * s + 0.015, z1, BRONZE)
    for ang in range(4):
        f = MB()
        f.quad((-s + 0.015, s, z0), (s - 0.015, s, z0), (s - 0.015, s, z1), (-s + 0.015, s, z1), SOUL_DK, flag=1)
        mb.merge(f, ang * math.pi / 2, (cx, cy, 0))
    return mb


# ================================================================== tomb furniture
def sarcophagus_0():
    """Marble chest with a gabled lid, corner acroteria and a meander band."""
    mb = MB()
    mb.box(-0.75, -1.38, 0, 0.75, 1.38, 0.2, STONE_DK, top=STONE_MD)
    mb.box(-0.62, -1.25, 0.2, 0.62, 1.25, 0.95, MARBLE_DK, top=MARBLE)
    for ang in (-math.pi / 2, math.pi / 2):
        f = MB()
        f.panel((-1.2, 0.621, 0.55), (1, 0, 0), (0, 0, 1), 2.4, 0.22, 44, 7, lambda i, j: meander_px(i, j, 7, BONE, VIOLET_DK))
        mb.merge(f, ang)
    for ang in (0, math.pi):
        f = MB()
        f.panel((-0.5, 1.251, 0.3), (1, 0, 0), (0, 0, 1), 1.0, 0.6, 6, 7, lambda i, j: BONE if glyph_px("skull", i, j) else MARBLE_DK)
        mb.merge(f, ang)
    mb.box(-0.7, -1.33, 0.95, 0.7, 1.33, 1.05, MARBLE_DK, top=MARBLE_LT)
    # gable roof lid
    for sx in (-1, 1):
        mb.quad((sx * 0.7, -1.33, 1.05), (sx * 0.7, 1.33, 1.05), (0, 1.33, 1.32), (0, -1.33, 1.32), MARBLE if sx < 0 else MARBLE_LT)
    for sy in (-1, 1):
        mb.poly([(-0.7, sy * 1.33, 1.05), (0.7, sy * 1.33, 1.05), (0, sy * 1.33, 1.32)][::sy], MARBLE_DK)
        for sx in (-1, 1):
            mb.cbox(sx * 0.62, sy * 1.25, 1.05, 0.16, 0.16, 0.22, BONE_DK, top=BONE)
    return mb


def sarcophagus_1():
    """Opened basalt coffin, lid shoved aside, a skull on the rim."""
    mb = MB()
    mb.box(-0.75, -1.35, 0, 0.75, 1.35, 0.2, STONE_DK, top=STONE_MD)
    t = 0.12
    x0, y0, x1, y1, z0, z1 = -0.6, -1.2, 0.6, 1.2, 0.2, 0.95
    for (a, b, c, d) in ((x0, y0, x1, y0 + t), (x0, y1 - t, x1, y1), (x0, y0 + t, x0 + t, y1 - t), (x1 - t, y0 + t, x1, y1 - t)):
        mb.box(a, b, z0, c, d, z1, STONE, top=STONE_LT)
    mb.box(x0 + t, y0 + t, z0, x1 - t, y1 - t, z0 + 0.3, SHADOW, top=VOID)
    for k in range(3):                                                           # bones inside
        mb.cbox(-0.2 + 0.2 * k, -0.4 + 0.35 * k, 0.5, 0.08, 0.6, 0.06, BONE_DK, top=BONE, rot=0.3 * k, pivot=(-0.2 + 0.2 * k, -0.4 + 0.35 * k))
    mb.cbox(0.0, 0.85, 0.95, 0.24, 0.26, 0.22, BONE_DK, top=BONE)
    mb.cbox(0.0, 0.98, 1.02, 0.18, 0.02, 0.06, INK, top=INK)
    lid = MB()
    lid.box(-0.66, -1.3, 0, 0.66, 1.3, 0.16, STONE_MD, top=STONE_LT)
    lid.panel((-0.5, -0.9, 0.161), (1, 0, 0), (0, 1, 0), 1.0, 1.8, 6, 7, lambda i, j: BONE_DK if glyph_px("asphodel", i, j) else None)
    mb.merge(lid, 0.4, (0.75, -0.35, 0.95))
    return mb


def statue_jackal():
    """(id kept from the Necropolis) A hooded mourner on a plinth, holding up a soul lantern; faces +Y."""
    mb = MB()
    mb.box(-0.55, -0.6, 0, 0.55, 0.6, 0.25, STONE_DK, top=STONE_MD)
    mb.box(-0.48, -0.53, 0.25, 0.48, 0.53, 0.55, STONE, top=STONE_MD)
    f = MB()
    f.panel((-0.46, 0.531, 0.29), (1, 0, 0), (0, 0, 1), 0.92, 0.22, 18, 7, lambda i, j: meander_px(i, j, 7, BONE, STONE_DK))
    mb.merge(f)
    mb.merge(f, math.pi)
    z = 0.55
    mb.frustum(0, 0, z, z + 1.35, 0.4, 0.32, 0.2, 0.18, MARBLE_DK, top=MARBLE)          # robe
    mb.frustum(0, 0.02, z + 1.3, z + 1.72, 0.22, 0.22, 0.14, 0.16, MARBLE, top=MARBLE_LT)  # hood
    mb.box(-0.11, 0.1, z + 1.38, 0.11, 0.2, z + 1.58, SHADOW)                          # face shadow
    mb.box(-0.06, 0.15, z + 0.9, 0.06, 0.6, z + 1.0, MARBLE_DK, top=MARBLE)             # arm
    mb.box(-0.015, 0.57, z + 0.66, 0.015, 0.6, z + 0.92, IRON)
    mb.cbox(0, 0.585, z + 0.5, 0.18, 0.18, 0.18, SOUL_DK, top=SOUL, flag=1)            # lantern
    mb.cbox(0, 0.585, z + 0.68, 0.22, 0.22, 0.04, BRONZE_DK, top=BRONZE)
    mb.cbox(0, 0.585, z + 0.46, 0.22, 0.22, 0.04, BRONZE_DK, top=BRONZE)
    return mb


def statue_sphinx():
    """(id kept from the Necropolis) Reclining three-headed Cerberus in basalt, 1 x 2 cells, facing +Y."""
    mb = MB()
    mb.box(-1.0, -2.5, 0, 1.0, 2.5, 0.45, STONE_DK, top=STONE_MD)
    f = MB()
    f.panel((-2.4, 1.001, 0.1), (1, 0, 0), (0, 0, 1), 4.8, 0.28, 42, 7, lambda i, j: meander_px(i, j, 7, BONE, STONE_DK))
    mb.merge(f, -math.pi / 2)
    mb.merge(f, math.pi / 2)
    B, BD = (66, 62, 78), (46, 42, 58)
    z = 0.45
    mb.frustum(0, -0.7, z, z + 0.95, 0.68, 1.45, 0.52, 1.3, BD, top=B)                  # body
    for sx in (-1, 1):
        mb.box(sx * 0.45 - 0.22, -2.15, z, sx * 0.45 + 0.22, -1.0, z + 0.7, BD, top=B)     # haunches
        mb.box(sx * 0.36 - 0.15, 0.6, z, sx * 0.36 + 0.15, 2.25, z + 0.24, BD, top=B)     # forepaws
        mb.box(sx * 0.36 - 0.17, 2.05, z, sx * 0.36 + 0.17, 2.32, z + 0.12, BONE_DK, top=BONE)  # claws
    mb.frustum(0, 0.5, z, z + 1.25, 0.6, 0.45, 0.5, 0.36, BD, top=B)                   # chest
    # three heads on short necks, fanned
    for k, ang in enumerate((-0.55, 0.0, 0.55)):
        hx, hy = math.sin(ang) * 0.55, 0.75 + math.cos(ang) * 0.35
        hz = z + 1.25 + (0.18 if k == 1 else 0.0)
        head = MB()
        head.box(-0.2, -0.22, 0, 0.2, 0.22, 0.36, BD, top=B)
        head.box(-0.12, 0.2, 0.02, 0.12, 0.55, 0.2, BD, top=B)                       # muzzle
        head.box(-0.13, 0.5, 0.0, 0.13, 0.58, 0.06, BONE_DK, top=BONE)                # fangs
        for sx in (-1, 1):
            head.frustum(sx * 0.12, -0.08, 0.36, 0.62, 0.07, 0.06, 0.01, 0.01, BD)      # ears
            head.box(sx * 0.12 - 0.035, 0.2, 0.22, sx * 0.12 + 0.035, 0.23, 0.28, SOUL, flag=1)   # eyes
        head.box(-0.2, -0.1, -0.08, 0.2, 0.14, 0.02, BONE_DK, top=BONE)               # collar
        mb.merge(head, -ang, (hx, hy, hz))
    mb.box(-0.06, -2.5, z, 0.06, -1.6, z + 0.1, BD, top=B)                             # tail (a serpent)
    mb.cbox(0, -2.45, z + 0.12, 0.16, 0.2, 0.14, VERD, top=VERD)
    return mb


def obelisk_0():
    """(id kept) A tall funerary stele: tapered basalt slab, a bone relief column, an anthemion crown."""
    mb = MB()
    mb.cbox(0, 0, 0, 1.25, 1.25, 0.3, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.3, 0.95, 0.95, 0.25, STONE, top=STONE_MD)
    mb.frustum(0, 0, 0.55, 3.35, 0.4, 0.22, 0.32, 0.18, STONE_MD, top=STONE, bottom=False)
    for ang in (0, math.pi):
        f = MB()
        f.panel((-0.24, 0.205, 0.75), (1, 0, 0), (0, -0.03, 1), 0.48, 2.3, 6, 28,
                lambda i, j: BONE if glyph_px(("asphodel", "skull", "lamp", "bident")[(j // 7) % 4], i, j % 7) else STONE_DK)
        mb.merge(f, ang)
    # anthemion: a fan of bone petals over the top
    for k in range(7):
        a = math.radians(-60 + 20 * k)
        L = 0.42 if k % 2 == 0 else 0.32
        x, z = math.sin(a) * L, math.cos(a) * L
        mb.quad((-0.05 * math.cos(a), -0.06, 3.35), (0.05 * math.cos(a), -0.06, 3.35), (x + 0.07 * math.cos(a), -0.06, 3.35 + z),
                (x - 0.07 * math.cos(a), -0.06, 3.35 + z), BONE)
        mb.quad((x - 0.07 * math.cos(a), 0.06, 3.35 + z), (x + 0.07 * math.cos(a), 0.06, 3.35 + z), (0.05 * math.cos(a), 0.06, 3.35),
                (-0.05 * math.cos(a), 0.06, 3.35), BONE_DK)
    mb.cbox(0, 0, 3.32, 0.36, 0.22, 0.12, BONE_DK, top=BONE)
    # votive lamp at its foot
    mb.cyl(0, 0.62, 0.55, 0.62, 0.1, 0.13, 6, BRONZE_DK, top=COAL)
    soul_flame(mb, 0, 0.62, 0.62, 0.25)
    return mb


def rubble_0():
    r = rng("rubble_0")
    mb = MB()
    for _ in range(8):
        x, y = r.uniform(-1.0, 1.0), r.uniform(-1.0, 1.0)
        s = r.uniform(0.25, 0.65)
        mb.cbox(x, y, 0, s, s * r.uniform(0.6, 1.0), s * r.uniform(0.35, 0.7), vary(r.choice((STONE, STONE_MD, STONE_LT)), r),
                rot=r.uniform(0, 3), pivot=(x, y))
    f = MB()
    f.box(-0.6, -0.15, 0, 0.6, 0.15, 0.42, STONE_DK, top=STONE_MD)
    f.panel((-0.6, 0.151, 0.06), (1, 0, 0), (0, 0, 1), 1.2, 0.3, 22, 7, lambda i, j: meander_px(i, j, 7, BONE, STONE_DK))
    mb.merge(f, 0.7, (0.4, -0.5, 0))
    mb.cbox(-0.7, 0.6, 0, 0.22, 0.24, 0.2, BONE_DK, top=BONE)                        # a skull in the ash
    ash_field(mb, lambda x, y: 0.16 * (1 - math.hypot(x / 1.4, y / 1.3)), (-1.5, -1.5, 1.5, 1.5), 0.3)
    return mb


def rubble_1():
    """Fallen Doric column: drums and a capital in an ash bank with asphodels (2 x 1 cells)."""
    r = rng("rubble_1")
    mb = MB()
    drum = MB()
    drum.lathe([(0.45, 0.0), (0.45, 1.3)], 12, lambda k, j, p: MARBLE if k % 2 else MARBLE_DK, cap_bot=True)
    mb.merge(rot_y90(drum), 0.0, (-2.4, 0.0, 0.45))
    mb.merge(rot_y90(drum), 0.25, (-0.9, 0.15, 0.45))
    cap = MB()
    cap.lathe([(0.45, 0.0), (0.56, 0.18), (0.62, 0.3), (0.0, 0.3)], 12, lambda k, j, p: MARBLE_LT if j < 2 else BONE_DK)
    cap.cbox(0, 0, 0.3, 1.3, 1.3, 0.25, STONE_DK, top=MARBLE_DK)
    mb.merge(rot_y90(cap), -0.3, (1.2, -0.3, 0.65))
    ash_field(mb, lambda x, y: 0.2 * (1 - math.hypot(x / 2.6, y / 1.2)), (-3.0, -1.5, 3.0, 1.5), 0.3)
    for _ in range(6):
        asphodel(mb, r, r.uniform(-2.6, 2.6), r.uniform(-1.1, 1.1), 0.05)
    return mb


def urn_0():
    """White-ground lekythoi and a black amphora."""
    mb = MB()
    jar(mb, -0.35, 0.2, 1.15, BONE, INK, INK)
    jar(mb, 0.12, 0.38, 1.0, BONE_LT, VIOLET_DK, INK)
    jar(mb, 0.32, -0.15, 1.2, BONE, INK, INK)
    jar(mb, -0.25, -0.35, 1.6, INK, BONE_DK, INK)
    return mb


def urn_1():
    """Big black-figure amphora: black glaze, bone band, violet shoulder, handles."""
    mb = MB()
    prof = [(0.2, 0), (0.34, 0.1), (0.46, 0.45), (0.42, 0.8), (0.22, 1.0), (0.17, 1.12), (0.24, 1.18), (0.0, 1.18)]
    mb.lathe(prof, 12, lambda k, j, p: (BONE_DK if j == 2 and k % 2 else (BONE if j == 2 else (VIOLET_DK if j == 3 else INK))))
    for sx in (-1, 1):
        mb.box(sx * 0.3 - 0.03, -0.03, 0.85, sx * 0.3 + 0.03, 0.03, 1.1, INK)
        mb.box(sx * 0.22, -0.03, 1.08, sx * 0.33, 0.03, 1.12, INK)
    return mb


# ================================================================== run furniture
def fork_plinth():
    mb = MB()
    mb.cbox(0, 0, 0, 1.15, 1.15, 0.2, STONE_DK, top=STONE_MD)
    mb.frustum(0, 0, 0.2, 1.0, 0.4, 0.4, 0.32, 0.32, STONE, top=STONE_MD)
    mb.cbox(0, 0, 0.55, 0.72, 0.72, 0.1, BONE_DK, top=BONE)
    plate = MB()
    plate.box(-0.5, -0.35, 0, 0.5, 0.35, 0.08, BRONZE_DK, top=VERD, sides={"+y": BRONZE, "-y": BRONZE, "+x": BRONZE, "-x": BRONZE})
    plate.box(-0.24, -0.16, 0.08, 0.24, 0.16, 0.1, SOUL_DK, top=SOUL, flag=1)
    a = math.radians(-25)
    ca, sa = math.cos(a), math.sin(a)
    for i, p in enumerate(plate.v):
        plate.v[i] = (p[0], p[1] * ca - p[2] * sa, p[1] * sa + p[2] * ca + 1.05)
    mb.merge(plate)
    return mb


def boss_dais():
    """4 x 4 cells, two low steps (walkable); Hades' throne at the back facing +Y, a bident behind it."""
    mb = MB()
    mb.box(-6, -6, -0.05, 6, 6, 0.2, STONE_DK, top=STONE_MD)
    mb.box(-4.5, -4.5, 0.2, 4.5, 4.5, 0.4, STONE_DK, skip=("+z",))
    n = 36

    def f(i, j):
        x, y = (i + 0.5) / 4 - 4.5, (j + 0.5) / 4 - 4.5
        d = math.hypot(x, y)
        sq = max(abs(x), abs(y))
        if sq > 4.25:
            return BONE
        if sq > 3.9:
            return meander_px(int((x + y + 9) * 4), int((sq - 3.9) / 0.35 * 7), 7, BONE_DK, INK)
        if 2.6 < d < 2.85:
            return SOUL_DK
        if d < 2.6:
            a = math.atan2(y, x)
            return VIOLET_DK if int((a + math.pi) / (2 * math.pi) * 12) % 2 else VIOLET
        return FLAG_A if (i // 6 + j // 6) % 2 else FLAG_C
    mb.panel((-4.5, -4.5, 0.4), (1, 0, 0), (0, 1, 0), 9, 9, n, n, f)
    y0 = -3.6
    mb.box(-1.25, y0 - 0.6, 0.4, 1.25, y0 + 0.9, 0.72, STONE_DK, top=STONE_MD)       # throne step
    mb.box(-0.85, y0 - 0.4, 0.72, 0.85, y0 + 0.75, 1.3, INK, top=VIOLET_DK)           # seat
    mb.box(-0.95, y0 - 0.65, 0.72, 0.95, y0 - 0.32, 3.1, INK, top=CAP, sides={"+y": VIOLET_DK})   # back
    f2 = MB()
    f2.panel((-0.8, y0 - 0.319, 1.4), (1, 0, 0), (0, 0, 1), 1.6, 1.5, 12, 14,
             lambda i, j: BONE if glyph_px("skull", i - 3, j - 4) else (BONE_DK if i in (0, 11) or j in (0, 13) else VIOLET_DK))
    mb.merge(f2)
    for sx in (-1, 1):
        mb.box(sx * 0.95 - 0.15, y0 - 0.4, 0.72, sx * 0.95 + 0.15, y0 + 0.8, 1.6, INK, top=BONE_DK)
        mb.box(sx * 0.95 - 0.16, y0 + 0.6, 1.6, sx * 0.95 + 0.16, y0 + 0.95, 1.9, BONE_DK, top=BONE)      # skull armrests
        mb.lathe([(0.1, 0.4), (0.32, 0.55), (0.4, 0.75), (0.32, 0.75), (0.0, 0.68)], 8,
                 lambda k, j, p: BRONZE if j < 2 else (BRONZE_LT if j == 2 else COAL), cx=sx * 2.0, cy=y0 + 0.2)
        soul_flame(mb, sx * 2.0, y0 + 0.2, 0.68, 0.8)
    # the bident behind the throne
    mb.box(-0.06, y0 - 0.9, 0.4, 0.06, y0 - 0.78, 4.1, IRON, top=IRON_LT)
    mb.box(-0.6, y0 - 0.9, 3.55, 0.6, y0 - 0.78, 3.67, IRON, top=IRON_LT)
    for sx in (-1, 1):
        mb.box(sx * 0.6 - 0.06, y0 - 0.9, 3.55, sx * 0.6 + 0.06, y0 - 0.78, 4.2, IRON, top=IRON_LT)
        mb.frustum(sx * 0.6, y0 - 0.84, 4.2, 4.55, 0.08, 0.06, 0.005, 0.005, BONE)
    return mb


def shrine_0():
    """Boon shrine: Persephone's altar, a pomegranate stele behind a draped altar with fruit and soul candles."""
    mb = MB()
    mb.cbox(0, -0.9, 0, 1.6, 0.4, 0.25, STONE_DK, top=STONE_MD)
    mb.frustum(0, -0.9, 0.25, 2.5, 0.7, 0.16, 0.6, 0.12, STONE, top=CAP)
    mb.panel((-0.5, -0.76, 0.6), (1, 0, 0), (0, 0, 1), 1.0, 1.5, 12, 18,
             lambda i, j: POME if glyph_px("pome", i - 3, j - 6) else (BONE_DK if i in (0, 11) or j in (0, 17) else VIOLET_DK))
    for k in range(5):                                                               # anthemion crown
        a = math.radians(-50 + 25 * k)
        x, z = math.sin(a) * 0.38, math.cos(a) * 0.38
        mb.quad((-0.05, -0.75, 2.5), (0.05, -0.75, 2.5), (x + 0.06, -0.75, 2.5 + z), (x - 0.06, -0.75, 2.5 + z), BONE)
    mb.box(-0.8, 0.0, 0, 0.8, 0.9, 0.95, MARBLE_DK, top=MARBLE)
    mb.box(-0.84, -0.04, 0.95, 0.84, 0.94, 1.02, BONE_DK, top=BONE)
    mb.box(-0.3, -0.05, 0.3, 0.3, 0.95, 1.03, VIOLET, top=VIOLET)
    for (x, y) in ((-0.2, 0.45), (0.15, 0.55), (0.0, 0.3)):
        mb.lathe([(0.0, 1.02), (0.11, 1.06), (0.13, 1.14), (0.1, 1.22), (0.04, 1.24), (0.0, 1.26)], 8,
                 lambda k, j, p: POME if j < 3 else POME_DK, cx=x, cy=y)
    for sx in (-1, 1):
        mb.cbox(sx * 0.6, 0.45, 1.02, 0.1, 0.1, 0.22, BONE, top=BONE_LT)
        soul_flame(mb, sx * 0.6, 0.45, 1.24, 0.25)
    return mb


def fountain_0():
    """Fountain of Lethe: a round basalt basin of pale forgetting-water, a stem with a small upper bowl."""
    mb = MB()
    prof = [(1.65, 0), (1.65, 0.6), (1.42, 0.6), (1.42, 0.3)]
    mb.lathe(prof, 16, lambda k, j, p: STONE_MD if j == 0 else (BONE if j == 1 else STONE_DK), cap_top=False)
    mb.lathe([(1.66, 0.36), (1.68, 0.46)], 16, lambda k, j, p: VIOLET_DK if k % 2 else BONE_DK, cap_top=False)
    mb.cyl(0, 0, 0.3, 0.46, 1.43, 1.43, 16, LETHE, top=LETHE)
    for k in range(5):
        a = k * 1.3
        mb.cbox(0.9 * math.cos(a), 0.9 * math.sin(a), 0.46, 0.28, 0.06, 0.004, LETHE_LT, rot=a + 1.0,
                pivot=(0.9 * math.cos(a), 0.9 * math.sin(a)), flag=2)
    mb.cyl(0, 0, 0.46, 1.15, 0.3, 0.22, 10, MARBLE_DK, top=MARBLE)
    mb.lathe([(0.15, 1.15), (0.52, 1.3), (0.58, 1.42), (0.5, 1.42), (0.0, 1.36)], 12,
             lambda k, j, p: MARBLE if j < 2 else (BONE if j == 2 else LETHE_LT))
    mb.cyl(0, 0, 1.36, 1.62, 0.1, 0.06, 6, MARBLE, top=MARBLE_LT)
    mb.cbox(0, 0, 1.62, 0.16, 0.16, 0.16, SOUL_DK, top=SOUL, flag=1)
    return mb


def shop_stall_0():
    """Charon's stall, 2 x 1 cells: violet-and-black awning, a dark counter, piles of obols, a lantern."""
    r = rng("shop")
    mb = MB()

    def rug(i, j):
        if i in (0, 19) or j in (0, 9):
            return BONE_DK
        if j in (1, 8):
            return meander_px(i, 3, 7, BONE, VIOLET_DK)
        return VIOLET_DK if (i + j) % 4 else VIOLET
    mb.panel((-2.5, 0.0, 0.02), (1, 0, 0), (0, 1, 0), 5.0, 1.4, 20, 10, rug)
    mb.box(-1.8, -0.9, 0, 1.8, -0.1, 0.9, WOOD_DK, sides={"+y": WOOD}, top=WOOD)
    for sx in (-1, 1):
        for y in (-1.3, 0.9):
            mb.cbox(sx * 2.3, y, 0, 0.12, 0.12, 2.75 if y < 0 else 2.35, IRON, top=IRON_LT)
    n = 10
    for k in range(n):
        a, b = -2.5 + 5.0 * k / n, -2.5 + 5.0 * (k + 1) / n
        c = VIOLET if k % 2 == 0 else INK
        mb.quad((a, -1.45, 2.8), (b, -1.45, 2.8), (b, 1.05, 2.35), (a, 1.05, 2.35), c)
        mb.quad((a, 1.05, 2.35), (b, 1.05, 2.35), (b, -1.45, 2.8), (a, -1.45, 2.8), mul(c, 0.7))
        mb.quad((a, 1.05, 2.35), (b, 1.05, 2.35), (b, 1.05, 2.15), (a, 1.05, 2.15), c if k % 2 else BONE_DK)
    # obol piles on the counter
    for x in (-1.3, -0.5, 0.4, 1.2):
        h = r.uniform(0.08, 0.2)
        mb.cyl(x, -0.5, 0.9, 0.9 + h, 0.16, 0.12, 8, BRONZE, top=BRONZE_LT)
    # lantern hanging from the front of the awning
    mb.box(-0.02, 1.0, 1.9, 0.02, 1.04, 2.35, IRON)
    mb.cbox(0, 1.02, 1.62, 0.24, 0.24, 0.28, SOUL_DK, top=SOUL, flag=1)
    mb.cbox(0, 1.02, 1.9, 0.3, 0.3, 0.05, BRONZE_DK, top=BRONZE)
    for x, y in ((-2.0, 0.55), (2.1, 0.4)):
        mb.cbox(x, y, 0, 0.6, 0.6, 0.55, WOOD, top=WOOD_DK, rot=0.3, pivot=(x, y))
    return mb


def wares():
    r = rng("wares")
    mb = MB()
    for x in (-1.6, -0.9, 0.0, 0.8, 1.6):
        jar(mb, x, -0.25, r.uniform(0.6, 0.9), r.choice((BONE, INK, BONE_LT)), r.choice((INK, VIOLET_DK, BONE_DK)), INK)
    return mb.transformed(0, (0, 0, 0.9))


def entrance_0():
    """Arrival stair: 2 cells wide, 3 deep, rising to a dark doorway at the back (-Y) under a meander lintel."""
    mb = MB()
    n = 8
    for k in range(n):
        y1 = 4.3 - k * 0.95
        y0 = y1 - 0.95
        z = 0.22 * (k + 1)
        mb.box(-2.4, y0, -0.05, 2.4, y1, z, STONE_DK, top=FLAG_C if k % 2 else FLAG_A, skip=("-z", "-y"))
        mb.box(-2.4, y1 - 0.06, z - 0.02, 2.4, y1, z + 0.005, BONE_DK, top=BONE, skip=("-z",))
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 2.4, sx * 2.95))
        mb.box(x0, -4.5, 0, x1, 4.4, 0.5, STONE_DK, top=STONE)
        mb.box(x0, -4.5, 0.5, x1, -0.2, 2.1, STONE, top=STONE_LT)
        mb.box(x0 - 0.02, -0.2, 0.5, x1 + 0.02, 0.0, 2.1, BONE_DK, top=BONE)
        mb.cbox((x0 + x1) / 2, 4.1, 0.5, 0.6, 0.6, 0.6, STONE_LT, top=BONE)
        mb.cyl((x0 + x1) / 2, 4.1, 1.1, 1.25, 0.25, 0.3, 8, BRONZE_DK, top=COAL)
        soul_flame(mb, (x0 + x1) / 2, 4.1, 1.25, 0.4)
    mb.box(-3.0, -4.5, 1.76, 3.0, -3.6, 3.95, STONE_DK, top=CAP)
    mb.box(-1.6, -3.61, 1.76, 1.6, -3.59, 3.3, VOID, skip=("-y",))
    mb.panel((-3.0, -3.59, 3.35), (1, 0, 0), (0, 0, 1), 6.0, 0.4, 56, 7, lambda i, j: meander_px(i, j, 7, BONE, STONE_DK))
    return mb


def pit_4x4():
    """A pool of the Styx (4 x 4 cells, not walkable): basalt rim with bone coping, black water with teal glints,
    Charon's skiff moored with its lantern."""
    r = rng("pit")
    mb = MB()
    S, R = 6.0, 5.5
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        f.box(-S, R, -0.3, S, S, 0.4, STONE_DK, top=STONE_LT)
        f.box(-S, R - 0.03, 0.3, S, S + 0.02, 0.4, BONE_DK, top=BONE, skip=("+z", "-z"))
        f.quad((R, R, -0.7), (-R, R, -0.7), (-R, R, 0.3), (R, R, 0.3), STONE_SH)
        mb.merge(f, ang)
    mb.poly([(-R, -R, -0.7), (R, -R, -0.7), (R, R, -0.7), (-R, R, -0.7)], STYX, flag=2)
    for k in range(12):
        x, y = r.uniform(-4.8, 4.8), r.uniform(-4.8, 4.8)
        L = r.uniform(0.5, 1.4)
        mb.quad((x, y, -0.69), (x + L, y, -0.69), (x + L, y + 0.06, -0.69), (x, y + 0.06, -0.69), STYX_LT if k % 3 else SOUL_DK, flag=1)
    for sx in (-1, 1):
        for sy in (-1, 1):
            mb.cbox(sx * 5.75, sy * 5.75, 0.4, 0.62, 0.62, 0.45, STONE, top=BONE)
    # the skiff: a long black hull with a bone skull prow and a lantern pole
    hull = MB()
    L, Wd = 2.6, 0.75
    top = [(-L, 0), (-L * 0.6, Wd), (L * 0.6, Wd), (L, 0), (L * 0.6, -Wd), (-L * 0.6, -Wd)]
    bot = [(x * 0.8, y * 0.6) for x, y in top]
    for k in range(6):
        a, b = top[k], top[(k + 1) % 6]
        c, d = bot[(k + 1) % 6], bot[k]
        hull.quad((d[0], d[1], -0.95), (c[0], c[1], -0.95), (b[0], b[1], -0.35), (a[0], a[1], -0.35), INK)
    hull.poly([(p[0] * 0.92, p[1] * 0.85, -0.5) for p in top], WOOD_DK)
    hull.cbox(L - 0.1, 0, -0.35, 0.3, 0.3, 0.3, BONE_DK, top=BONE)
    hull.box(-L * 0.7 - 0.03, -0.03, -0.5, -L * 0.7 + 0.03, 0.03, 1.4, WOOD)
    hull.box(-L * 0.7, -0.02, 1.35, -L * 0.7 + 0.45, 0.02, 1.4, WOOD)
    hull.cbox(-L * 0.7 + 0.45, 0, 0.95, 0.2, 0.2, 0.3, SOUL_DK, top=SOUL, flag=1)
    mb.merge(hull, 0.35, (0.8, -0.6, 0))
    return mb


# ================================================================== the Styx channels
def water_0():
    """One cell of the Styx channel: black water at WATER_Z with teal current streaks along X, a dark bed below."""
    r = rng("water_0")
    mb = MB()
    mb.poly([(-HC, -HC, WATER_Z), (HC, -HC, WATER_Z), (HC, HC, WATER_Z), (-HC, HC, WATER_Z)], STYX, flag=2)
    for k in range(4):
        y = -1.2 + 0.8 * k + r.uniform(-0.15, 0.15)
        x = r.uniform(-1.4, 0.2)
        L = r.uniform(0.6, 1.2)
        mb.quad((x, y, WATER_Z + 0.01), (x + L, y, WATER_Z + 0.01), (x + L, y + 0.05, WATER_Z + 0.01), (x, y + 0.05, WATER_Z + 0.01),
                STYX_LT if k % 2 else STYX_MD, flag=1 if k % 2 else 2)
    return mb


def water_bank_0():
    """The bank on a water cell's +Y edge: a basalt face down to the water and a bone coping lip at floor level."""
    mb = MB()
    mb.quad((HC, HC, WATER_Z - 0.05), (-HC, HC, WATER_Z - 0.05), (-HC, HC, 0.0), (HC, HC, 0.0), STONE_SH)
    mb.box(-HC, HC - 0.16, -0.12, HC, HC + 0.04, 0.04, BONE_DK, top=BONE, skip=("-z", "+y"))
    return mb


def bridge_deck(mb, rail):
    mb.box(-HC, -HC, -0.32, HC, HC, 0.0, STONE_DK, top=FLAG_C, skip=("-y", "+y"))
    mb.box(-HC, -HC, -0.32, HC, HC, -0.3, STONE_SH, skip=("+z",))
    for k in range(3):
        y = -HC + k + 0.5
        mb.box(-HC, y - 0.48, 0.0, HC, y + 0.48, 0.012, FLAG_A if k % 2 else FLAG_B)
    if rail:
        mb.box(HC - 0.22, -HC, 0.0, HC, HC, 0.14, STONE_DK, top=STONE_MD)
        for k in range(4):
            y = -HC + 0.375 + k * 0.75
            mb.lathe([(0.07, 0.14), (0.1, 0.3), (0.06, 0.48), (0.08, 0.56)], 6, lambda kk, j, p: BONE if j != 1 else BONE_DK,
                     cx=HC - 0.11, cy=y, cap_top=False)
        mb.box(HC - 0.24, -HC, 0.56, HC + 0.02, HC, 0.66, BONE_DK, top=BONE)
    # an arch face under the deck on the +X side, seen over the water
    mb.quad((HC, -HC, WATER_Z), (HC, HC, WATER_Z), (HC, HC, -0.32), (HC, -HC, -0.32), STONE_SH)


def bridge_0():
    mb = MB()
    bridge_deck(mb, True)
    return mb


def bridge_1():
    mb = MB()
    bridge_deck(mb, False)
    return mb


# ================================================================== register everything
def build_all():
    PIECES.clear()
    META.clear()
    for pid, fn in (("floor_0", floor_0), ("floor_1", floor_1), ("floor_2", floor_2), ("floor_3", floor_3)):
        register(pid, fn(), "floor")
    register("floor_big_2x2", floor_big_2x2(), "floor", cells=(2, 2))
    register("floor_big_4x4", floor_big_4x4(), "floor", cells=(4, 4))
    register("sand_0", sand_0(), "overlay")
    register("sand_1", sand_1(), "overlay", cells=(2, 1))
    register("sand_2", sand_2(), "overlay", note="back (-Y) against a wall")
    for k, style in ((0, 0), (1, 1), (2, 2), (3, 3)):
        register(f"wall_{k}", wall_piece(f"wall_{k}", ["+y"], style), "wall", fade=WALL_FADE)
    register("wall_corner_0", wall_piece("wall_corner_0", ["+y", "+x"]), "wall", fade=WALL_FADE)
    register("wall_thin_0", wall_piece("wall_thin_0", ["+y", "-y"]), "wall", fade=WALL_FADE)
    register("wall_end_0", wall_piece("wall_end_0", ["+y", "+x", "-x"]), "wall", fade=WALL_FADE)
    register("wall_cap_0", wall_cap(), "wall", fade=WALL_FADE)
    register("wall_low_0", wall_low("wall_low_0"), "wall_low")
    register("wall_low_1", wall_low("wall_low_1", broken=True), "wall_low")
    for w in (2, 3):
        mb, col = arch(f"arch_{w}", w * CELL, True)
        register(f"arch_{w}", mb, "door", cells=(w, 1), col=col, fade=[(3.3, 0.85)])
        mb, col = arch(f"arch_{w}_lo", w * CELL, False)
        register(f"arch_{w}_lo", mb, "door", cells=(w, 1), col=col)
        register(f"gate_bars_{w}", gate_bars(w * CELL), "gate", cells=(w, 1))
    register("gate_slab_3", gate_slab(3 * CELL), "gate", cells=(3, 1))
    register("pillar_0", pillar_0(), "prop", col=[(-0.6, -0.6, 0, 0.6, 0.6, 4.0)], fade=PILLAR_FADE)
    register("pillar_1", pillar_1(), "prop", col=[(-0.6, -0.6, 0, 0.6, 0.6, 4.0)], fade=PILLAR_FADE)
    register("pillar_2", pillar_2(), "prop", col=[(-0.6, -0.6, 0, 0.6, 0.6, 1.5)])
    register("flame_0", flame(1.0), "glow")
    register("flame_1", flame(0.5), "glow")
    register("brazier_0", brazier_0(), "light", col=[(-0.45, -0.45, 0, 0.45, 0.45, 1.3)],
             lights=[(0, 0, 1.9, 30, SOUL_LIGHT, 1.6)], children=[("flame_0", (0, 0, 1.12), 1.0)])
    register("brazier_1", brazier_1(), "light", col=[(-0.8, -0.8, 0, 0.8, 0.8, 1.2)],
             lights=[(0, 0, 2.2, 40, SOUL_LIGHT, 2.0)], children=[("flame_0", (0, 0, 1.06), 1.6)])
    register("torch_0", torch_0(), "light", lights=[(0, 0.6, 2.0, 24, SOUL_LIGHT, 1.3)],
             children=[("flame_1", (0, 0.485, 1.74), 0.55)], note="pivot on the floor at a wall face")
    register("sarcophagus_0", sarcophagus_0(), "prop", col=[(-0.75, -1.4, 0, 0.75, 1.4, 1.5)])
    register("sarcophagus_1", sarcophagus_1(), "prop", col=[(-0.75, -1.4, 0, 0.75, 1.4, 1.2)])
    register("statue_jackal", statue_jackal(), "prop", col=[(-0.6, -1.05, 0, 0.6, 1.05, 2.3)])
    register("statue_sphinx", statue_sphinx(), "prop", cells=(1, 2), col=[(-1.05, -2.55, 0, 1.05, 2.55, 3.0)])
    register("obelisk_0", obelisk_0(), "prop", col=[(-0.65, -0.65, 0, 0.65, 0.65, 4.0)])
    register("rubble_0", rubble_0(), "prop")
    register("rubble_1", rubble_1(), "prop", cells=(2, 1), col=[(-3.0, -0.5, 0, 1.6, 0.6, 0.9)])
    register("urn_0", urn_0(), "prop")
    register("urn_1", urn_1(), "prop", col=[(-0.45, -0.45, 0, 0.45, 0.45, 1.1)])
    register("fork_plinth", fork_plinth(), "marker", col=[(-0.6, -0.6, 0, 0.6, 0.6, 1.3)], note="sign marker at (0, 0, 1.6)")
    register("boss_dais", boss_dais(), "marker", cells=(4, 4), col=[(-1.25, -4.3, 0, 1.25, -2.6, 3.6)],
             floors=[(-6, -6, 6, 6, 0.2), (-4.5, -4.5, 4.5, 4.5, 0.4)])
    register("shrine_0", shrine_0(), "marker", col=[(-0.9, -1.15, 0, 0.9, 0.95, 2.5)])
    register("fountain_0", fountain_0(), "marker", col=[(-1.65, -1.65, 0, 1.65, 1.65, 1.0)])
    stall = shop_stall_0()
    stall.merge(wares())
    register("shop_stall_0", stall, "marker", cells=(2, 1), col=[(-1.85, -0.95, 0, 1.85, -0.05, 1.0)])
    register("entrance_0", entrance_0(), "marker", cells=(2, 3), col=[(-3.0, -4.5, 0, 3.0, 4.4, 4.0)])
    register("pit_4x4", pit_4x4(), "prop", cells=(4, 4), col=[(-6.0, -6.0, 0, 6.0, 6.0, 2.0)],
             lights=[(0, 0, 0.6, 36, SOUL_LIGHT, 1.0)])
    register("water_0", water_0(), "floor", note="Styx channel cell; current along +-X")
    register("water_bank_0", water_bank_0(), "overlay", note="bank on the water cell's +Y edge")
    register("bridge_0", bridge_0(), "floor", note="deck spanning Y, balustrade on +X")
    register("bridge_1", bridge_1(), "floor", note="deck spanning Y")
    return PIECES, META


if __name__ == "__main__":
    build_all()
    tot = 0
    for k, m in META.items():
        print(f"{k:16s} {m['tris']:6d}")
        tot += m["tris"]
    print("total", tot, "pieces", len(META))
