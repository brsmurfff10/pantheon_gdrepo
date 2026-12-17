"""Yomi Shrine modular kit (Trials realm 3): every piece as a face-coloured MB plus its placement metadata.
Pure Python (imported by build.py inside Blender and by layouts.py for metadata).

Same grid, conventions and structural piece ids as the Necropolis kit (so DungeonBuilder and the shared assembler
work unchanged): floor_0..3 / floor_big_*, wall_*, wall_low_*, arch_*, gate_*, pillar_0..2, flame_*, brazier_*,
torch_0, fork_plinth, boss_dais, shrine_0, fountain_0, shop_stall_0, entrance_0, pit_4x4, urn_*, rubble_*.
Theme: the Japanese underworld -- ruined vermilion shrine halls of dark cedar, plaster and black lacquer with gold
trim, kawara tile eaves, paper and stone lanterns, shimenawa ropes, blood-red maples, an indigo night.

Conventions (Blender metres, 1 cell = 3 m = 9 studs): pivot at the ground centre (z = 0 = floor top), front +Y;
walls are whole-cell blocks 3.45 m tall (low camera-side walls 1.2 m); floor tiles 0.3 m thick, top at z = 0.
META[pid]: kind, cells, col (local boxes), lights, children, floors, glow, fade (see the Necropolis kit.py).
"""
import math
import random

from yomi_common import (BLACK, BLACK_LT, BONE, BONE_DK, BRONZE, BRONZE_DK, CAP, CEDAR, CEDAR_DK, CEDAR_LT, CELL, COAL,
                         FIRE_LIGHT, FLAME_M, FLAME_O, FLAME_Y, FLOOR_A, FLOOR_B, FLOOR_C, FLOOR_D, GOLD, GOLD_DK, GOLD_LT,
                         GRAVEL, GRAVEL_DK, GRAVEL_LT, GROUT, HC, INDIGO, INK, LANTERN, LANTERN_LT, MAPLE, MAPLE_DK,
                         MAPLE_LT, MB, MOSS, MOSS_DK, ONIBI_D, ONIBI_L, ONIBI_LIGHT, ONIBI_M, PAPER, PLANK, PLANK_DK,
                         PLANK_LT, PLASTER, PLASTER_DK, RED, RED_DK, RED_LT, ROPE, ROPE_DK, SHIDE, STONE, STONE_DK,
                         STONE_LT, STONE_MD, STONE_SH, TILE, TILE_LT, VOID, WATER, WATER_LT, mul, rot_z, v_add, vary)

WH = 3.45
LH = 1.2
WALL_FADE = [(2.6, 0.86), (3.05, 0.74)]
PILLAR_FADE = [(2.9, 0.88)]

PIECES = {}
META = {}


def register(pid, mb, kind, cells=(1, 1), col=(), lights=(), children=(), floors=(), glow=False, fade=None, note=""):
    PIECES[pid] = (mb, fade)
    META[pid] = dict(kind=kind, cells=tuple(cells), col=list(col), lights=list(lights), children=list(children),
                     floors=list(floors), glow=glow, fade=fade, note=note, tris=mb.tris())


def rng(pid):
    return random.Random(sum(ord(c) * (i + 13) for i, c in enumerate(pid)) + 3)


def rot_y90(mb, off=(0, 0, 0)):
    """(x, y, z) -> (z, y, -x): a z-axis shape laid along +X."""
    out = MB()
    out.v = [(p[2] + off[0], p[1] + off[1], -p[0] + off[2]) for p in mb.v]
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


def rot_xm90(mb, off=(0, 0, 0)):
    """(x, y, z) -> (x, z, -y): a disc facing +z ends up facing +y."""
    out = MB()
    out.v = [(p[0] + off[0], p[2] + off[1], -p[1] + off[2]) for p in mb.v]
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


def rot_x(mb, ang, off=(0, 0, 0)):
    c, s = math.cos(ang), math.sin(ang)
    out = MB()
    out.v = [(p[0] + off[0], p[1] * c - p[2] * s + off[1], p[1] * s + p[2] * c + off[2]) for p in mb.v]
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


def tube(mb, pts, r, col, n=5, flag=0, cols=None):
    """Prisms along a polyline (ropes, branches). `r` a number or a list per point."""
    rs = r if isinstance(r, (list, tuple)) else [r] * len(pts)
    for k in range(len(pts) - 1):
        a, b = pts[k], pts[k + 1]
        d = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        ln = math.sqrt(sum(x * x for x in d)) or 1.0
        d = (d[0] / ln, d[1] / ln, d[2] / ln)
        up = (0, 0, 1) if abs(d[2]) < 0.9 else (1, 0, 0)
        u = (d[1] * up[2] - d[2] * up[1], d[2] * up[0] - d[0] * up[2], d[0] * up[1] - d[1] * up[0])
        lu = math.sqrt(sum(x * x for x in u))
        u = (u[0] / lu, u[1] / lu, u[2] / lu)
        v = (d[1] * u[2] - d[2] * u[1], d[2] * u[0] - d[0] * u[2], d[0] * u[1] - d[1] * u[0])
        ra, rb = rs[k], rs[k + 1]
        ring_a = [tuple(a[i] + ra * (math.cos(2 * math.pi * j / n) * u[i] + math.sin(2 * math.pi * j / n) * v[i]) for i in range(3)) for j in range(n)]
        ring_b = [tuple(b[i] + rb * (math.cos(2 * math.pi * j / n) * u[i] + math.sin(2 * math.pi * j / n) * v[i]) for i in range(3)) for j in range(n)]
        c = cols[k % len(cols)] if cols else col
        for j in range(n):
            j2 = (j + 1) % n
            mb.quad(ring_a[j], ring_a[j2], ring_b[j2], ring_b[j], c, flag)


def field(mb, hfn, rect, res, base=0.02, cols=((84, 30, 34), MAPLE_DK, MAPLE), th=(0.08, 0.2)):
    """Heightfield heap (leaf drifts): faces only where it rises; colour by height band."""
    x0, y0, x1, y1 = rect
    nx, ny = max(1, round((x1 - x0) / res)), max(1, round((y1 - y0) / res))
    H = {(i, j): hfn(x0 + (x1 - x0) * i / nx, y0 + (y1 - y0) * j / ny) for i in range(nx + 1) for j in range(ny + 1)}
    lo, md, hi = cols
    for i in range(nx):
        for j in range(ny):
            hs = [H[i, j], H[i + 1, j], H[i + 1, j + 1], H[i, j + 1]]
            if max(hs) <= 0.0:
                continue
            ps = [(x0 + (x1 - x0) * a / nx, y0 + (y1 - y0) * b / ny, max(base, hh + base))
                  for (a, b), hh in zip(((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)), hs)]
            m = sum(hs) / 4
            c = hi if m > th[1] else (md if m > th[0] else lo)
            if (i * 7 + j * 3) % 5 == 0:
                c = mul(c, 0.88)
            mb.quad(ps[0], ps[1], ps[2], ps[3], c)


def leaf(mb, x, y, z, s, ang, col):
    """A flat five-point maple leaf (3 triangles) lying on the ground."""
    pts = [(0, 1.0), (0.35, 0.35), (1.0, 0.45), (0.45, -0.1), (0.55, -0.8), (0, -0.4), (-0.55, -0.8), (-0.45, -0.1),
           (-1.0, 0.45), (-0.35, 0.35)]
    P = [v_add(rot_z((px * s, py * s, 0), ang), (x, y, z)) for px, py in pts]
    c = (x, y, z)
    for k in range(0, 10, 2):
        mb.poly((c, P[k], P[(k + 1) % 10]), col)
        mb.poly((c, P[(k + 1) % 10], P[(k + 2) % 10]), col)


# ================================================================== motifs (pixel functions)
def tomoe(x, y, R):
    """Mitsudomoe (three swirling commas): 0 = background, 1 = comma, at polar radius R."""
    r = math.hypot(x, y)
    if r > R:
        return 0
    a = math.atan2(y, x)
    for k in range(3):
        base = 2 * math.pi * k / 3
        hx, hy = 0.42 * R * math.cos(base), 0.42 * R * math.sin(base)
        if math.hypot(x - hx, y - hy) < 0.3 * R:
            return 1
        phi = (base - a) % (2 * math.pi)
        if phi < 2.3:
            t = phi / 2.3
            rc = 0.42 * R + 0.42 * R * t
            hw = 0.3 * R * (1 - t) ** 0.8
            if abs(r - rc) < hw:
                return 1
    return 0


def kiku(x, y, R, petals=16):
    """Chrysanthemum crest: 2 = centre, 1 = petal, 0 = gap / outside."""
    r = math.hypot(x, y)
    if r < R * 0.2:
        return 2
    if r > R:
        return 0
    a = math.atan2(y, x)
    edge = R * (0.86 + 0.14 * abs(math.cos(a * petals / 2)))
    if r > edge:
        return 0
    if math.cos(a * petals) < -0.82 and r > R * 0.3:
        return 0
    return 1


def sakura(x, y, R):
    """Five-petal blossom crest: 2 = centre, 1 = petal."""
    r = math.hypot(x, y)
    if r < R * 0.16:
        return 2
    a = math.atan2(y, x)
    ph = (a + math.pi / 2) % (2 * math.pi / 5) - math.pi / 5
    lim = R * (0.55 + 0.45 * math.cos(ph * 2.2))
    notch = abs(ph) < 0.12 and r > R * 0.82
    if r < lim and not notch and abs(ph) < math.pi / 5 - 0.05:
        return 1
    return 0


# ================================================================== floors
def slab(mb, x0, y0, x1, y1, col, z1=0.0, z0=-0.3):
    mb.box(x0, y0, z0, x1, y1, z1, mul(col, 0.8), top=col, skip=("-z",))


def grout_plate(mb, w=CELL, d=CELL, col=GROUT):
    mb.box(-w / 2, -d / 2, -0.3, w / 2, d / 2, -0.05, col, skip=("-z",))


def floor_0():
    """Big worn shrine flags, 2 x 2 per cell."""
    r, mb = rng("f0"), MB()
    grout_plate(mb)
    g = 0.035
    for ix in (0, 1):
        for iy in (0, 1):
            x0, y0 = -HC + ix * 1.5, -HC + iy * 1.5
            slab(mb, x0 + g, y0 + g, x0 + 1.5 - g, y0 + 1.5 - g, vary(r.choice((FLOOR_A, FLOOR_B, FLOOR_A)), r, 0.05))
    return mb


def floor_1():
    """Running-bond pavers (corridors)."""
    r, mb = rng("f1"), MB()
    grout_plate(mb)
    g = 0.03
    rows = [[(-1.5, -0.5), (-0.5, 0.75), (0.75, 1.5)], [(-1.5, 0.1), (0.1, 1.5)], [(-1.5, -0.8), (-0.8, 0.6), (0.6, 1.5)]]
    for k, row in enumerate(rows):
        y0 = -HC + k
        for (a, b) in row:
            slab(mb, a + g, y0 + g, b - g, y0 + 1 - g, vary(r.choice((FLOOR_A, FLOOR_B, FLOOR_C)), r, 0.04))
    return mb


def floor_2():
    """Cracked, heaved flags, moss in the seams and a few fallen maple leaves."""
    r, mb = rng("f2"), MB()
    grout_plate(mb, col=MOSS_DK)
    g = 0.05
    slab(mb, -HC + g, -HC + g, 0 - g, 0 - g, vary(FLOOR_B, r))
    slab(mb, 0 + g, 0 + g, HC - g, HC - g, vary(FLOOR_A, r))
    x0, y0, x1, y1 = 0 + g, -HC + g, HC - g, 0 - g
    for tri, c, zt in (([(x0, y0), (x1, y0), (x0 + 1.1, y1)], vary(FLOOR_C, r), 0.0),
                       ([(x0, y0 + 0.1), (x0 + 1.02, y1), (x0, y1)], vary(FLOOR_D, r), -0.05)):
        top = [(p[0], p[1], zt) for p in tri]
        bot = [(p[0], p[1], -0.3) for p in tri]
        mb.poly(top, c)
        for i in range(3):
            j = (i + 1) % 3
            mb.quad(bot[i], bot[j], top[j], top[i], mul(c, 0.8))
    tl = vary(FLOOR_D, r)
    a, b = (-HC + g, 0 + g), (0 - g, HC - g)
    top = [(a[0], a[1], -0.08), (b[0], a[1], -0.02), (b[0], b[1], 0.03), (a[0], b[1], -0.03)]
    bot = [(p[0], p[1], -0.3) for p in top]
    mb.poly(top, tl)
    for i in range(4):
        j = (i + 1) % 4
        mb.quad(bot[i], bot[j], top[j], top[i], mul(tl, 0.8))
    mb.box(-HC, -0.07, -0.3, HC, 0.07, 0.02, MOSS_DK, top=MOSS, skip=("-z",))
    for _ in range(3):
        leaf(mb, r.uniform(-1.2, 1.2), r.uniform(-1.2, 1.2), 0.035, r.uniform(0.1, 0.15), r.uniform(0, 6), r.choice((MAPLE, MAPLE_DK, MAPLE_LT)))
    return mb


def pixel_floor(mb, size, n, colfn, z=0.0, side=FLOOR_B):
    mb.box(-size / 2, -size / 2, -0.3, size / 2, size / 2, z, mul(side, 0.8), skip=("+z", "-z"))
    mb.panel((-size / 2, -size / 2, z), (1, 0, 0), (0, 1, 0), size, size, n, n, colfn)


def floor_3():
    """A stone cell with a gold sakura crest inlaid in black lacquer."""
    n = 20

    def f(i, j):
        if i % 10 == 0 or j % 10 == 0:
            return GROUT
        x, y = (i + 0.5) / n * 3 - 1.5, (j + 0.5) / n * 3 - 1.5
        d = math.hypot(x, y)
        if d < 1.05:
            s = sakura(x, y, 0.9)
            return GOLD if s == 1 else (RED if s == 2 else BLACK)
        if d < 1.15:
            return GOLD_DK
        return FLOOR_A if ((i // 10) + (j // 10)) % 2 == 0 else FLOOR_B
    mb = MB()
    pixel_floor(mb, CELL, n, f)
    return mb


def floor_wood():
    """Engawa boards: weathered planks along X with dark gaps and nail heads."""
    r, mb = rng("fw"), MB()
    grout_plate(mb, col=CEDAR_DK)
    n = 6
    for k in range(n):
        y0 = -HC + CELL * k / n
        y1 = y0 + CELL / n
        if k % 3 == 1:
            cut = r.uniform(-0.6, 0.6)
            slab(mb, -HC, y0 + 0.02, cut - 0.015, y1 - 0.02, vary(r.choice((PLANK, PLANK_LT)), r, 0.05), z0=-0.12)
            slab(mb, cut + 0.015, y0 + 0.02, HC, y1 - 0.02, vary(r.choice((PLANK, PLANK_DK)), r, 0.05), z0=-0.12)
        else:
            slab(mb, -HC, y0 + 0.02, HC, y1 - 0.02, vary(r.choice((PLANK, PLANK_LT, PLANK_DK)), r, 0.05), z0=-0.12)
    return mb


def floor_gravel():
    """Raked white gravel (karesansui): soft parallel rake lines along X (they continue across neighbouring cells)."""
    n = 12

    def f(i, j):
        return GRAVEL if j % 2 == 0 else (138, 136, 148)
    mb = MB()
    pixel_floor(mb, CELL, n, f, side=GRAVEL_DK)
    return mb


def floor_moss():
    """Moss lawn with a worn gravel edge and two embedded stones."""
    r, mb = rng("fm"), MB()
    grout_plate(mb, col=MOSS_DK)
    slab(mb, -HC, -HC, HC, HC, MOSS, z0=-0.1)
    for _ in range(5):
        x, y = r.uniform(-1.2, 1.2), r.uniform(-1.2, 1.2)
        s = r.uniform(0.3, 0.6)
        mb.cbox(x, y, -0.05, s, s * 0.8, 0.08, r.choice((MOSS_DK, mul(MOSS, 1.1))), rot=r.uniform(0, 3), pivot=(x, y))
    for (x, y, s) in ((-0.6, 0.5, 0.55), (0.7, -0.6, 0.45)):
        mb.frustum(x, y, -0.05, 0.08, s * 0.5, s * 0.4, s * 0.42, s * 0.33, STONE_MD, top=STONE_LT)
    return mb


def floor_big_2x2():
    """6 m stone square with a red-and-black mitsudomoe inside a gold ring."""
    n = 40

    def f(i, j):
        x, y = (i + 0.5) / n * 6 - 3, (j + 0.5) / n * 6 - 3
        d = math.hypot(x, y)
        if d < 1.9:
            return BLACK if tomoe(x, y, 1.7) else RED
        if d < 2.1:
            return GOLD
        if d < 2.35:
            return BLACK
        if i % 10 == 0 or j % 10 == 0:
            return GROUT
        return FLOOR_A if ((i // 10) + (j // 10)) % 2 else FLOOR_C
    mb = MB()
    pixel_floor(mb, 6.0, n, f)
    return mb


def floor_big_4x4():
    """12 m seal: a gold sixteen-petal chrysanthemum on black lacquer, red and gold rings, flag border."""
    n = 56

    def f(i, j):
        x, y = (i + 0.5) / n * 12 - 6, (j + 0.5) / n * 12 - 6
        d = math.hypot(x, y)
        sq = max(abs(x), abs(y))
        if sq > 5.35:
            if i % 7 == 0 or j % 7 == 0:
                return GROUT
            return FLOOR_B if ((i // 7) + (j // 7)) % 2 else FLOOR_D
        if sq > 5.1:
            return GOLD_DK
        if d < 2.6:
            k = kiku(x, y, 2.5)
            return GOLD if k == 1 else (GOLD_LT if k == 2 else BLACK)
        if d < 2.8:
            return BLACK
        if d < 3.05:
            return GOLD
        if d < 4.2:
            a = math.atan2(y, x)
            return RED if int((a + math.pi) / (2 * math.pi) * 24) % 2 else RED_DK
        if d < 4.45:
            return GOLD
        if d < 4.6:
            return BLACK
        if i % 7 == 0 or j % 7 == 0:
            return GROUT
        return FLOOR_A if ((i // 7) + (j // 7)) % 2 else FLOOR_C
    mb = MB()
    pixel_floor(mb, 12.0, n, f)
    return mb


# ================================================================== overlays
def leaves_0():
    """Fallen maple leaves scattered over a cell."""
    r, mb = rng("leaves_0"), MB()
    for _ in range(16):
        leaf(mb, r.uniform(-1.3, 1.3), r.uniform(-1.3, 1.3), r.uniform(0.02, 0.05), r.uniform(0.1, 0.17), r.uniform(0, 6.3),
             r.choice((MAPLE, MAPLE, MAPLE_DK, MAPLE_LT, GOLD)))
    return mb


def leaves_2():
    """A drift of red leaves banked against a wall at the back (-Y): overlapping leaves, densest at the wall."""
    r, mb = rng("leaves_2"), MB()
    for k in range(26):
        y = -HC + 0.1 + (r.random() ** 1.8) * 2.4
        z = 0.03 + 0.12 * max(0.0, 1 - (y + HC) / 1.4) * r.random()
        leaf(mb, r.uniform(-1.35, 1.35), y, z, r.uniform(0.11, 0.17), r.uniform(0, 6.3),
             r.choice((MAPLE, MAPLE_DK, MAPLE_DK, MAPLE_LT, (120, 46, 30), GOLD_DK)))
    return mb


def stones_0():
    """Stepping stones (tobi-ishi) across a cell, front to back."""
    r, mb = rng("stones_0"), MB()
    for k, (x, y) in enumerate(((-0.3, -1.05), (0.25, -0.2), (-0.2, 0.7), (0.35, 1.35))):
        s = r.uniform(0.62, 0.8)
        mb.lathe([(s * 0.5, -0.02), (s * 0.48, 0.07), (s * 0.4, 0.1), (0.0, 0.1)], 7, lambda kk, j, p: STONE_LT if j >= 1 else STONE_MD,
                 cx=x, cy=y, phase=r.uniform(0, 1))
    return mb


# ================================================================== walls
def wall_core(mb, h=WH, col=STONE_SH):
    mb.box(-HC, -HC, -0.3, HC, HC, h, col, top=CAP, skip=("-z",))


def eave(mb, x0, x1, y):
    """The kawara tile eave over a wall face, as read from the high camera: black fascia, ribbed tile slope, ridge."""
    mb.box(x0, y, 2.88, x1, y + 0.32, 3.0, BLACK, top=BLACK_LT, skip=("-y",))
    n = max(2, round((x1 - x0) / 0.25))
    for k in range(n):
        a, b = x0 + (x1 - x0) * k / n, x0 + (x1 - x0) * (k + 1) / n
        c = TILE if k % 2 == 0 else TILE_LT
        mb.quad((a, y + 0.38, 3.0), (b, y + 0.38, 3.0), (b, y - 0.1, WH), (a, y - 0.1, WH), c)
        mb.quad((a, y + 0.38, 2.98), (b, y + 0.38, 2.98), (b, y + 0.38, 3.0), (a, y + 0.38, 3.0), c)
    for k in range(n):
        xc = x0 + (x1 - x0) * (k + 0.5) / n
        if k % 2 == 1:
            mb.box(xc - 0.05, y + 0.36, 2.94, xc + 0.05, y + 0.42, 3.06, GOLD_DK, top=GOLD)


def frame(mb, r, x0, x1, y, upper, lower, fill=None):
    """Timber frame on a wall face: stone plinth, cedar posts, a red lacquer tie beam with gold nail caps, panels
    between (upper / lower panel painters get (x0, x1, z0, z1, y))."""
    mb.box(x0, y, -0.3, x1, y + 0.1, 0.42, STONE_DK, top=STONE_MD, skip=("-y",))
    for xc in (x0 + 0.12, x1 - 0.12):
        mb.box(xc - 0.12, y, 0.42, xc + 0.12, y + 0.14, 2.88, CEDAR_DK, top=CEDAR, sides={"+y": CEDAR})
    mb.box(x0, y, 1.36, x1, y + 0.1, 1.48, CEDAR_DK, top=CEDAR, sides={"+y": CEDAR})
    mb.box(x0, y, 2.42, x1, y + 0.16, 2.62, RED_DK, top=RED, sides={"+y": RED})
    for xc in (x0 + 0.12, x1 - 0.12):
        mb.box(xc - 0.09, y + 0.16, 2.47, xc + 0.09, y + 0.2, 2.57, GOLD_DK, sides={"+y": GOLD})
    mb.box(x0, y, 2.62, x1, y + 0.06, 2.88, PLASTER_DK, sides={"+y": PLASTER}, skip=("-y",))
    lower(mb, r, x0 + 0.24, x1 - 0.24, 0.42, 1.36, y)
    upper(mb, r, x0 + 0.24, x1 - 0.24, 1.48, 2.42, y)


def p_plaster(mb, r, x0, x1, z0, z1, y):
    mb.box(x0, y, z0, x1, y + 0.04, z1, PLASTER_DK, sides={"+y": vary(PLASTER, r, 0.04)}, skip=("-y",))


def p_boards(mb, r, x0, x1, z0, z1, y):
    n = max(2, round((x1 - x0) / 0.3))
    for k in range(n):
        a, b = x0 + (x1 - x0) * k / n, x0 + (x1 - x0) * (k + 1) / n
        mb.box(a + 0.01, y, z0, b - 0.01, y + 0.07, z1, CEDAR_DK, sides={"+y": vary(r.choice((CEDAR, CEDAR_LT)), r, 0.05)}, skip=("-y",))


def p_shoji(mb, r, x0, x1, z0, z1, y):
    """Paper screen with a kumiko lattice, one pane torn open to the dark."""
    nu, nv = 10, 6
    torn = (r.randrange(nu), r.randrange(nv))

    def f(i, j):
        if i % 3 == 0 or j % 2 == 0:
            return CEDAR_DK
        if abs(i - torn[0]) + abs(j - torn[1]) <= 1:
            return VOID
        return PAPER
    mb.box(x0, y, z0, x1, y + 0.04, z1, CEDAR_DK, skip=("-y", "+y"))
    mb.panel((x0, y + 0.04, z0), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0, nu, nv, f)


def p_ruined(mb, r, x0, x1, z0, z1, y):
    """Plaster fallen away to the bamboo lath and the dark, a scorched patch and a paper ofuda."""
    nu, nv = 10, 7
    holes = {(r.randrange(nu), r.randrange(nv)) for _ in range(3)}

    def f(i, j):
        for (hi, hj) in holes:
            if abs(i - hi) <= 1 and abs(j - hj) <= 1 and (i + j) % 3:
                return VOID if (i + j) % 2 else CEDAR_DK
        if j < 2 and (i * 3 + j) % 5 == 0:
            return mul(PLASTER_DK, 0.7)
        return vary(PLASTER, random.Random(i * 31 + j), 0.04)
    mb.panel((x0, y + 0.03, z0), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0, nu, nv, f)
    ox = r.uniform(x0 + 0.2, x1 - 0.5)
    mb.box(ox, y + 0.03, z0 + 0.25, ox + 0.18, y + 0.05, z0 + 0.75, SHIDE, sides={"+y": SHIDE}, skip=("-y",))
    mb.box(ox + 0.06, y + 0.05, z0 + 0.35, ox + 0.12, y + 0.06, z0 + 0.65, RED, skip=("-y",))


def scroll_alcove(mb, r):
    """wall_3 (north walls only): a tokonoma alcove, a hanging scroll with an ink enso and red seal, an offering stand."""
    y = HC
    frame(mb, r, -HC, -0.95, y, p_plaster, p_boards)
    frame(mb, r, 0.95, HC, y, p_plaster, p_boards)
    mb.box(-0.95, y, -0.3, 0.95, y + 0.1, 0.42, STONE_DK, top=STONE_MD, skip=("-y",))
    mb.box(-0.95, y - 0.4, 0.42, 0.95, y, 2.42, INDIGO, skip=("+y", "-z"))
    mb.box(-0.95, y - 0.4, 0.42, 0.95, y + 0.05, 0.55, BLACK, top=BLACK_LT)
    mb.box(-1.0, y, 2.42, 1.0, y + 0.16, 2.62, RED_DK, top=RED, sides={"+y": RED})
    mb.box(-1.0, y, 2.62, 1.0, y + 0.06, 2.88, PLASTER_DK, sides={"+y": PLASTER}, skip=("-y",))
    n, m = 9, 16

    def f(i, j):
        if j in (0, m - 1):
            return CEDAR_DK
        if i in (0, n - 1) or j in (1, m - 2):
            return GOLD_DK
        x, yy = (i - (n - 1) / 2) / 3.2, (j - 8.5) / 3.2
        d = math.hypot(x, yy)
        if 0.75 < d < 1.15 and math.atan2(yy, x) < 2.3:
            return INK
        if i == n - 3 and j == 3:
            return RED
        return PAPER
    mb.panel((-0.38, y - 0.38, 0.75), (1, 0, 0), (0, 0, 1), 0.76, 1.55, n, m, f)
    mb.cbox(0, y - 0.15, 0.55, 0.5, 0.25, 0.12, RED_DK, top=RED)
    mb.lathe([(0.08, 0.67), (0.1, 0.8), (0.04, 0.9), (0.0, 0.9)], 6, lambda k, j, p: BLACK, cy=y - 0.15)


def corner_post(mb, sx, sy):
    x0, x1 = sorted((sx * HC, sx * (HC + 0.3)))
    y0, y1 = sorted((sy * HC, sy * (HC + 0.3)))
    mb.box(x0, y0, -0.3, x1, y1, 2.88, RED_DK, top=CAP, sides={"+x" if sx > 0 else "-x": RED, "+y" if sy > 0 else "-y": RED})
    for z in (0.42, 2.5):
        mb.box(x0 - 0.01, y0 - 0.01, z, x1 + 0.01, y1 + 0.01, z + 0.08, GOLD_DK, top=GOLD, skip=("-z",))
    mb.box(x0 - 0.02, y0 - 0.02, 2.88, x1 + 0.02, y1 + 0.02, WH, BLACK, top=TILE_LT)


SIDES = {"+y": 0.0, "+x": -math.pi / 2, "-y": math.pi, "-x": math.pi / 2}
DIRV = {"+y": (0, 1), "+x": (1, 0), "-y": (0, -1), "-x": (-1, 0)}
STYLE_PANELS = {0: (p_plaster, p_boards), 1: (p_shoji, p_boards), 2: (p_ruined, p_ruined)}


def wall_face(f, r, style):
    up, lo = STYLE_PANELS[style]
    frame(f, r, -HC, 0.0, HC, up, lo)
    frame(f, r, 0.0, HC, HC, up if style != 2 else p_plaster, lo)
    eave(f, -HC, HC, HC)


def wall_piece(pid, faces, style=0):
    r = rng(pid)
    mb = MB()
    wall_core(mb)
    for s in faces:
        f = MB()
        if style == 3 and s == "+y":
            scroll_alcove(f, r)
            eave(f, -HC, HC, HC)
        else:
            wall_face(f, r, style if s == "+y" else 0)
        mb.merge(f, SIDES[s])
    for a in faces:
        for b in faces:
            da, db = DIRV[a], DIRV[b]
            if da[0] * db[0] + da[1] * db[1] == 0 and a < b:
                corner_post(mb, da[0] + db[0], da[1] + db[1])
    return mb


def wall_low(pid, broken=False):
    """Camera-side low wall: a stone footing under a red lacquer railing with gold giboshi caps."""
    r = rng(pid)
    mb = MB()
    mb.box(-HC, -HC, -0.3, HC, HC, 0.55, STONE_SH, top=CAP, skip=("-z",))
    for s, ang in SIDES.items():
        f = MB()
        f.box(-HC, HC, -0.3, HC, HC + 0.06, 0.55, STONE_DK, top=STONE_MD, skip=("-y",))
        for k in range(3):
            a = -HC + k + 0.03
            f.box(a, HC + 0.06, 0.05, a + 0.94, HC + 0.09, 0.5, STONE_DK, sides={"+y": vary(STONE, r, 0.05)}, skip=("-y",))
        mb.merge(f, ang)
    # railing on the top
    posts = [(-1.35, -1.35), (1.35, -1.35), (-1.35, 1.35), (1.35, 1.35)]
    for k, (x, y) in enumerate(posts):
        if broken and k == 1:
            mb.box(x - 0.09, y - 0.09, 0.55, x + 0.09, y + 0.09, 0.8, BLACK, top=CEDAR_DK)
            continue
        mb.box(x - 0.09, y - 0.09, 0.55, x + 0.09, y + 0.09, LH, RED_DK, top=RED, sides={"+y": RED, "-y": RED})
        mb.lathe([(0.1, LH), (0.12, LH + 0.06), (0.0, LH + 0.18)], 6, lambda kk, j, p: GOLD if j == 0 else GOLD_LT, cx=x, cy=y)
    for (y, x0, x1) in ((1.35, -1.35, 1.35), (-1.35, -1.35, 1.35)):
        if broken and y < 0:
            mb.box(x0, y - 0.05, 1.0, x0 + 1.4, y + 0.05, 1.1, RED_DK, top=RED)
            mb.box(0.3, y - 0.05, 0.55, 1.35, y + 0.05, 0.63, CEDAR_DK, top=RED_DK, rot=0.2, pivot=(0.8, y))
            continue
        mb.box(x0, y - 0.05, 1.0, x1, y + 0.05, 1.1, RED_DK, top=RED)
        mb.box(x0, y - 0.04, 0.72, x1, y + 0.04, 0.78, RED_DK, top=RED)
    for (x, y0, y1) in ((1.35, -1.35, 1.35), (-1.35, -1.35, 1.35)):
        mb.box(x - 0.05, y0, 1.0, x + 0.05, y1, 1.1, RED_DK, top=RED)
    if broken:
        for k in range(10):
            leaf(mb, r.uniform(-1.3, 1.3), r.uniform(-1.3, 1.3), 0.57, r.uniform(0.12, 0.17), r.uniform(0, 6.3), r.choice((MAPLE, MAPLE_DK, MAPLE_LT)))
    return mb


def wall_cap():
    mb = MB()
    wall_core(mb, col=STONE_DK)
    return mb


# ================================================================== doorways (torii frames) and gates
def rope(mb, x0, x1, z, sag, y=0.0, r=0.09, shide=True, n=8):
    pts = [(x0 + (x1 - x0) * k / n, y, z - sag * (1 - (2 * k / n - 1) ** 2)) for k in range(n + 1)]
    rr = [r * (0.7 + 0.5 * (1 - (2 * k / n - 1) ** 2)) for k in range(n + 1)]
    tube(mb, pts, rr, ROPE, 5, cols=(ROPE, ROPE_DK))
    if shide:
        for k in (2, 4, 6):
            x, _, zz = pts[k]
            zz -= rr[k]
            for (a, b, c) in ((0, 0.12, 0.1), (0.1, -0.02, 0.22), (-0.02, 0.1, 0.34)):
                mb.quad((x + a - 0.05, y + 0.012, zz - c + 0.12), (x + a + 0.05, y + 0.012, zz - c + 0.12),
                        (x + b + 0.05, y + 0.012, zz - c), (x + b - 0.05, y + 0.012, zz - c), SHIDE)
                mb.quad((x + b - 0.05, y - 0.012, zz - c), (x + b + 0.05, y - 0.012, zz - c),
                        (x + a + 0.05, y - 0.012, zz - c + 0.12), (x + a - 0.05, y - 0.012, zz - c + 0.12), SHIDE)


def kasagi(mb, x0, x1, z, depth=0.5, h=0.32, lift=0.22):
    """The torii's top beam: black lacquer over a red under-beam, the ends swept up."""
    mb.box(x0 + 0.3, -depth * 0.4, z, x1 - 0.3, depth * 0.4, z + 0.18, RED_DK, top=RED, sides={"+y": RED, "-y": RED})
    n = 6
    xs = [x0 + (x1 - x0) * k / n for k in range(n + 1)]

    def lz(x):
        t = abs((x - (x0 + x1) / 2) / ((x1 - x0) / 2))
        return z + 0.18 + lift * t ** 2.2

    for k in range(n):
        a, b = xs[k], xs[k + 1]
        za, zb = lz(a), lz(b)
        d = depth / 2
        P = [(a, -d, za), (b, -d, zb), (b, d, zb), (a, d, za), (a, -d, za + h), (b, -d, zb + h), (b, d, zb + h), (a, d, za + h)]
        for idx, c in (((4, 5, 6, 7), BLACK_LT), ((0, 1, 5, 4), BLACK), ((2, 3, 7, 6), BLACK), ((0, 3, 2, 1), BLACK)):
            mb.poly([P[i] for i in idx], c)
        if k == 0:
            mb.poly([P[i] for i in (0, 4, 7, 3)], BLACK)
        if k == n - 1:
            mb.poly([P[i] for i in (1, 2, 6, 5)], BLACK)


def torii_post(mb, x, y, h, r=0.26, n=8):
    mb.cbox(x, y, 0, r * 2.6, r * 2.6, 0.2, STONE_DK, top=STONE_MD)
    mb.lathe([(r * 1.15, 0.2), (r * 1.15, 0.5), (r, 0.5), (r * 0.92, h)], n,
             lambda k, j, p: BLACK if j == 0 else (BLACK_LT if j == 1 else (RED if k % 2 == 0 else RED_LT)), cx=x, cy=y, cap_top=False)


def arch(pid, w, lintel=True):
    """Doorway in a wall line: a vermilion torii frame (posts on the flanking wall cells), black kasagi with swept
    ends, nuki tie, gold name plaque, a shimenawa rope with shide. Low (camera-side) version: just the posts with
    lantern caps."""
    mb = MB()
    h = 3.6 if lintel else 1.7
    for sx in (-1, 1):
        cx = sx * w / 2
        # a plaster wall-end block finishing the wall cell, posts in front and behind
        mb.box(cx - 0.45, -1.5, -0.3, cx + 0.45, 1.5, min(h, 2.9) - 0.2, PLASTER_DK, top=CAP, sides={"+x": PLASTER, "-x": PLASTER})
        mb.box(cx - 0.47, -1.52, -0.3, cx + 0.47, 1.52, 0.42, STONE_DK, top=STONE_MD)
        for sy in (-1, 1):
            torii_post(mb, cx, sy * 1.15, h, 0.24, 8)
        if not lintel:
            for sy in (-1, 1):
                mb.cbox(cx, sy * 1.15, h, 0.5, 0.5, 0.1, BLACK, top=BLACK_LT)
                mb.lathe([(0.22, h + 0.1), (0.28, h + 0.3), (0.26, h + 0.5), (0.0, h + 0.62)], 6,
                         lambda k, j, p: GOLD if j == 3 else (STONE_LT if j < 2 else STONE), cx=cx, cy=sy * 1.15)
        else:
            mb.box(cx - 0.1, -1.15, 2.95, cx + 0.1, 1.15, 3.1, RED_DK, top=RED)
    if lintel:
        for sy in (-1, 1):
            x0, x1 = -w / 2 - 0.75, w / 2 + 0.75
            mb.box(-w / 2 - 0.35, sy * 1.15 - 0.1, 2.95, w / 2 + 0.35, sy * 1.15 + 0.1, 3.15, RED_DK, top=RED, sides={"+y": RED, "-y": RED})
            f = MB()
            kasagi(f, x0, x1, h, 0.45, 0.24, 0.24)
            mb.merge(f, 0, (0, sy * 1.15, 0))
        mb.box(-w / 2 - 0.4, -1.3, h + 0.05, w / 2 + 0.4, 1.3, h + 0.16, BLACK, top=TILE_LT)
        mb.box(-0.32, 1.15 + 0.12, 3.15, 0.32, 1.15 + 0.2, 3.6, GOLD_DK, sides={"+y": BLACK}, top=GOLD)
        mb.box(-0.22, 1.15 + 0.2, 3.22, 0.22, 1.15 + 0.22, 3.53, GOLD, skip=("-y",))
        rope(mb, -w / 2 + 0.3, w / 2 - 0.3, 2.9, 0.3, y=1.15, r=0.1)
    col = [(sx * w / 2 - 0.5, -1.75, 0, sx * w / 2 + 0.5, 1.75, h) for sx in (-1, 1)]
    return mb, col


def gate_bars(w):
    """Sliding koshi grille: red lacquer slats and rails, black top rail, gold studs."""
    mb = MB()
    W = w - 0.9
    x0, x1 = -W / 2, W / 2
    n = max(4, round(W / 0.34))
    for k in range(n + 1):
        x = x0 + W * k / n
        mb.box(x - 0.05, -0.06, 0, x + 0.05, 0.06, 2.95, RED_DK, top=RED, sides={"+y": RED, "-y": RED})
    for z, c in ((0.0, BLACK), (1.15, RED), (2.15, RED), (2.85, BLACK)):
        mb.box(x0 - 0.06, -0.1, z, x1 + 0.06, 0.1, z + 0.16, mul(c, 0.8), top=c, sides={"+y": c, "-y": c})
    for k in range(n):
        if k % 2 == 0:
            x = x0 + W * (k + 0.5) / n
            for z in (1.23, 2.23):
                mb.box(x - 0.05, -0.12, z - 0.05, x + 0.05, 0.12, z + 0.05, GOLD_DK, sides={"+y": GOLD, "-y": GOLD}, top=GOLD_LT)
    return mb


def gate_slab(w):
    """The boss hall's door: heavy black lacquer with a gold border and a gold mitsudomoe on each face."""
    mb = MB()
    W = w - 0.9
    mb.box(-W / 2, -0.25, 0, W / 2, 0.25, 3.4, BLACK, top=BLACK_LT)
    mb.box(-0.03, -0.27, 0, 0.03, 0.27, 3.4, GOLD_DK)
    for sgn in (1, -1):
        y = sgn * 0.251
        u = (1, 0, 0) if sgn > 0 else (-1, 0, 0)
        o = (-W / 2 + 0.15, y, 0.15) if sgn > 0 else (W / 2 - 0.15, y, 0.15)
        nu, nv = 36, 20
        Wp = W - 0.3

        def f(i, j, nu=nu, nv=nv):
            if i < 1 or i >= nu - 1 or j < 1 or j >= nv - 1:
                return GOLD
            x = (i + 0.5 - nu / 2) / nu * Wp
            z = (j + 0.5) / nv * 3.1 - 1.9
            d = math.hypot(x, z)
            if d < 1.2:
                return GOLD if tomoe(x, z, 1.0) else (RED if d < 1.02 else GOLD_DK)
            if j in (3, nv - 3):
                return GOLD_DK
            return BLACK if (i + j) % 2 else BLACK_LT
        mb.panel(o, u, (0, 0, 1), Wp, 3.1, nu, nv, f)
    return mb


# ================================================================== pillars
def pillar_0():
    """Round vermilion column: stone plinth, black foot, gold rings, a black-and-red bracket block on top."""
    mb = MB()
    mb.cbox(0, 0, 0, 1.1, 1.1, 0.25, STONE_DK, top=STONE_MD)
    prof = [(0.44, 0.25), (0.44, 0.5), (0.38, 0.5), (0.38, 2.7), (0.4, 2.7), (0.4, 2.82), (0.38, 2.82), (0.38, 3.0)]
    cols = {0: BLACK, 1: GOLD, 3: GOLD, 4: GOLD_LT, 5: GOLD}

    def colfn(k, j, p):
        if j in cols:
            return cols[j]
        return RED if k % 2 == 0 else RED_LT
    mb.lathe(prof, 10, colfn, cap_top=False)
    mb.cbox(0, 0, 3.0, 0.62, 0.62, 0.14, BLACK, top=BLACK_LT)
    mb.cbox(0, 0, 3.14, 1.0, 0.36, 0.16, RED_DK, top=RED)
    mb.cbox(0, 0, 3.14, 0.36, 1.0, 0.16, RED_DK, top=RED)
    mb.cbox(0, 0, 3.3, 0.8, 0.8, 0.14, BLACK, top=CAP)
    return mb


def pillar_1():
    """Square cedar post plastered with ofuda talismans and girdled by a shimenawa."""
    r = rng("pillar_1")
    mb = MB()
    mb.cbox(0, 0, 0, 1.15, 1.15, 0.3, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.3, 0.8, 0.8, 2.95, CEDAR_DK, top=CEDAR, sides={"+y": CEDAR, "-y": CEDAR})
    mb.cbox(0, 0, 3.25, 1.0, 1.0, 0.2, BLACK, top=CAP)
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        for k in range(2):
            x = -0.22 + k * 0.28 + r.uniform(-0.04, 0.04)
            z0 = r.uniform(0.9, 1.4) + k * 0.5
            f.box(x, 0.4, z0, x + 0.16, 0.42, z0 + 0.55, SHIDE, sides={"+y": SHIDE}, skip=("-y",))
            f.box(x + 0.05, 0.42, z0 + 0.1, x + 0.11, 0.43, z0 + 0.45, RED if k else INK, skip=("-y",))
        mb.merge(f, ang)
    ring = [(0.47 * math.cos(2 * math.pi * k / 8 + math.pi / 8), 0.47 * math.sin(2 * math.pi * k / 8 + math.pi / 8), 2.55 + 0.04 * (k % 2)) for k in range(9)]
    tube(mb, ring, 0.09, ROPE, 5, cols=(ROPE, ROPE_DK))
    for k in (1, 5):
        x, y, z = ring[k]
        mb.box(x - 0.05, y - 0.05, z - 0.4, x + 0.05, y + 0.05, z - 0.08, SHIDE)
    return mb


def pillar_2():
    """Charred, broken column and a fallen bracket block."""
    r = rng("pillar_2")
    mb = MB()
    mb.cbox(0, 0, 0, 1.1, 1.1, 0.25, STONE_DK, top=STONE_MD)
    mb.lathe([(0.44, 0.25), (0.44, 0.5), (0.38, 0.5), (0.38, 0.95)], 10, lambda k, j, p: BLACK if j == 0 else (RED if k % 2 else RED_DK), cap_top=False)
    ring = [(0.38 * math.cos(2 * math.pi * k / 10), 0.38 * math.sin(2 * math.pi * k / 10), 0.95 + r.uniform(0.05, 0.55)) for k in range(10)]
    for k in range(10):
        a, b = ring[k], ring[(k + 1) % 10]
        mb.quad((a[0], a[1], 0.95), (b[0], b[1], 0.95), b, a, BLACK if k % 3 == 0 else RED_DK)
    mb.poly(ring, BLACK_LT)
    mb.cbox(0.6, 0.8, 0, 0.9, 0.36, 0.3, RED_DK, top=RED, rot=0.6, pivot=(0.6, 0.8))
    mb.cbox(-0.8, -0.6, 0, 0.62, 0.62, 0.14, BLACK, top=BLACK_LT, rot=0.3, pivot=(-0.8, -0.6))
    return mb


# ================================================================== light sources
def flame(scale=1.0, cols=(FLAME_O, FLAME_M, FLAME_Y)):
    mb = MB()
    layers = [(0.36, 0.95, cols[0]), (0.26, 0.74, cols[1]), (0.15, 0.48, cols[2])]
    for L, (r0, h, c) in enumerate(layers):
        n = 5
        rings = []
        for (rr, zz, tw) in ((r0, 0.0, 0), (r0 * 0.9, h * 0.35, 0.5), (r0 * 0.45, h * 0.72, 1.0)):
            rings.append([(rr * math.cos(2 * math.pi * k / n + tw + L), rr * math.sin(2 * math.pi * k / n + tw + L), zz) for k in range(n)])
        tip = (0.04 * L, -0.03 * L, h)
        for j in range(2):
            for k in range(n):
                k2 = (k + 1) % n
                mb.quad(rings[j][k], rings[j][k2], rings[j + 1][k2], rings[j + 1][k], c, flag=1)
        for k in range(n):
            mb.poly((rings[2][k], rings[2][(k + 1) % n], tip), c, flag=1)
        mb.poly(rings[0][::-1], c, flag=1)
    for (x, y, h) in ((0.22, 0.1, 0.55), (-0.2, -0.12, 0.6)):
        mb.frustum(x, y, 0.1, h, 0.08, 0.08, 0.005, 0.005, cols[0], flag=1)
    return mb.transformed(0, (0, 0, 0), scale)


def onibi():
    """Will-o'-wisp: a blue ghost fire with a curled tail."""
    mb = flame(0.8, (ONIBI_D, ONIBI_M, ONIBI_L))
    tube(mb, [(0.0, 0.0, 0.55), (0.12, 0.05, 0.85), (0.02, 0.1, 1.1), (-0.12, 0.06, 1.25)], [0.14, 0.1, 0.06, 0.01], ONIBI_D, 4, flag=1)
    return mb


def lantern_paper():
    """The lit body of a hanging paper lantern (chochin), black rims, a darker character band."""
    mb = MB()
    prof = [(0.0, -0.28), (0.12, -0.28), (0.12, -0.24), (0.2, -0.17), (0.24, -0.06), (0.24, 0.06), (0.2, 0.17), (0.12, 0.24), (0.12, 0.28), (0.0, 0.28)]

    def colfn(k, j, p):
        if j in (0, 1, 7, 8):
            return BLACK
        if j in (3, 4) and k % 4 == 0:
            return RED_DK
        return LANTERN if j in (3, 4, 5) else LANTERN_LT
    mb.lathe(prof, 8, colfn, flag=1)
    return mb


def brazier_0():
    """Stone lantern (toro): hex base, shaft, firebox with lit windows, swept hex roof and a jewel finial."""
    mb = MB()
    mb.lathe([(0.5, 0.0), (0.5, 0.14), (0.4, 0.22), (0.0, 0.22)], 6, lambda k, j, p: STONE_DK if j == 0 else STONE_MD)
    mb.lathe([(0.17, 0.22), (0.15, 0.78)], 6, lambda k, j, p: STONE, cap_top=False)
    mb.lathe([(0.2, 0.78), (0.36, 0.9), (0.36, 0.96), (0.0, 0.96)], 6, lambda k, j, p: STONE_MD if j < 2 else STONE_LT)
    # firebox: corner posts and lit windows (the flame child glows inside)
    for k in range(4):
        a = math.pi / 4 + k * math.pi / 2
        x, y = 0.24 * math.cos(a), 0.24 * math.sin(a)
        mb.cbox(x, y, 0.96, 0.1, 0.1, 0.42, STONE, top=STONE_LT)
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        f.quad((-0.16, 0.2, 1.0), (0.16, 0.2, 1.0), (0.16, 0.2, 1.34), (-0.16, 0.2, 1.34), LANTERN, flag=1)
        f.quad((-0.16, 0.2, 1.0), (-0.16, 0.2, 1.34), (0.16, 0.2, 1.34), (0.16, 0.2, 1.0), LANTERN, flag=1)
        mb.merge(f, ang)
    # roof: hexagonal, corners lifted
    rr, z0, z1 = 0.56, 1.38, 1.62
    eaves = [(rr * math.cos(2 * math.pi * k / 6), rr * math.sin(2 * math.pi * k / 6), z0 + 0.06) for k in range(6)]
    inner = [(0.42 * math.cos(2 * math.pi * k / 6 + math.pi / 6), 0.42 * math.sin(2 * math.pi * k / 6 + math.pi / 6), z0) for k in range(6)]
    for k in range(6):
        k2 = (k + 1) % 6
        mb.poly((eaves[k], inner[k], eaves[k2], (0, 0, z1)), STONE_LT if k % 2 else STONE)
    mb.poly(eaves[::-1], STONE_DK)
    mb.lathe([(0.08, z1 - 0.02), (0.11, z1 + 0.08), (0.06, z1 + 0.18), (0.0, z1 + 0.22)], 6, lambda k, j, p: STONE_LT)
    leaf(mb, 0.25, -0.3, 0.23, 0.12, 1.2, MAPLE)
    return mb


def brazier_1():
    """Big bronze fire cauldron on three lion legs, gold rim (start and boss halls)."""
    mb = MB()
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.3
        x, y = math.cos(a), math.sin(a)
        mb.frustum(x * 0.6, y * 0.6, 0.0, 0.8, 0.12, 0.12, 0.08, 0.08, BRONZE_DK, top=BRONZE)
        mb.cbox(x * 0.66, y * 0.66, 0, 0.3, 0.3, 0.12, BLACK, top=BLACK_LT, rot=a, pivot=(x * 0.66, y * 0.66))
    mb.lathe([(0.24, 0.62), (0.68, 0.74), (0.88, 0.98), (0.94, 1.08), (0.82, 1.08), (0.0, 1.0)], 12,
             lambda k, j, p: (BRONZE if k % 2 else BRONZE_DK) if j < 2 else (GOLD if j == 2 else (GOLD_LT if j == 3 else COAL)))
    for k in range(6):
        a = 2 * math.pi * k / 6
        mb.cbox(0.8 * math.cos(a), 0.8 * math.sin(a), 0.8, 0.14, 0.14, 0.14, GOLD_DK, top=GOLD, rot=a, pivot=(0.8 * math.cos(a), 0.8 * math.sin(a)))
    return mb


def brazier_2():
    """A low stone bowl of blue onibi fire on a black lacquer stand (eerie side light)."""
    mb = MB()
    mb.cbox(0, 0, 0, 0.8, 0.8, 0.12, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.12, 0.5, 0.5, 0.5, BLACK, top=BLACK_LT)
    for k in range(4):
        a = math.pi / 4 + k * math.pi / 2
        mb.cbox(0.24 * math.cos(a), 0.24 * math.sin(a), 0.62, 0.08, 0.08, 0.1, GOLD_DK, top=GOLD)
    mb.lathe([(0.18, 0.6), (0.42, 0.72), (0.48, 0.86), (0.4, 0.86), (0.0, 0.8)], 8,
             lambda k, j, p: STONE if j < 1 else (STONE_LT if j == 1 else (STONE_MD if j == 2 else INDIGO)))
    return mb


def torch_0():
    """Wall lantern bracket: a black iron arm from the wall face (pivot on the floor at the face, out toward +Y);
    the paper lantern (lantern_paper_0, glow) hangs from it."""
    mb = MB()
    mb.box(-0.12, 0.0, 2.05, 0.12, 0.06, 2.55, BLACK, sides={"+y": BLACK_LT})
    mb.box(-0.04, 0.04, 2.38, 0.04, 0.5, 2.46, BLACK, top=BLACK_LT)
    mb.box(-0.012, 0.44, 2.08, 0.012, 0.468, 2.4, BLACK)
    mb.box(-0.1, 0.36, 2.03, 0.1, 0.56, 2.08, BLACK, top=BLACK_LT)
    return mb


# ================================================================== shrine furniture
def statue_komainu():
    """Stone guardian lion-dog on a plinth, facing +Y, curly mane, red bib."""
    mb = MB()
    mb.box(-0.55, -0.85, 0, 0.55, 0.85, 0.5, STONE_DK, top=STONE_MD)
    mb.box(-0.6, -0.9, 0.5, 0.6, 0.9, 0.6, STONE_MD, top=STONE_LT)
    S, SD = STONE_LT, STONE
    z = 0.6
    mb.box(-0.32, -0.7, z, 0.32, -0.1, z + 0.5, SD, top=S)                      # haunches (seated)
    mb.frustum(0, -0.25, z + 0.3, z + 1.05, 0.3, 0.3, 0.24, 0.2, SD, top=S)      # chest, upright
    for sx in (-1, 1):
        mb.box(sx * 0.2 - 0.08, 0.05, z, sx * 0.2 + 0.08, 0.3, z + 0.65, SD, top=S)   # forelegs
        mb.box(sx * 0.2 - 0.1, 0.12, z, sx * 0.2 + 0.1, 0.42, z + 0.1, SD, top=S)     # paws
    mb.box(-0.28, -0.25, z + 0.95, 0.28, 0.25, z + 1.4, SD, top=S)                # head
    mb.box(-0.2, 0.2, z + 0.98, 0.2, 0.42, z + 1.22, SD, top=S)                   # muzzle
    for sx in (-1, 1):
        mb.box(sx * 0.15 - 0.05, 0.25, z + 1.24, sx * 0.15 + 0.05, 0.27, z + 1.3, GOLD, flag=1)   # gilded eyes
        mb.frustum(sx * 0.3, -0.05, z + 0.95, z + 1.35, 0.1, 0.18, 0.06, 0.1, STONE_MD, top=S)    # mane curls
    for k in range(3):
        mb.lathe([(0.1, 0.0), (0.12, 0.08), (0.0, 0.14)], 5, lambda kk, j, p: STONE_MD, cx=-0.15 + 0.15 * k, cy=-0.25, phase=k)
    for k in range(3):
        mb.lathe([(0.0, z + 1.4), (0.09, z + 1.42), (0.06, z + 1.52), (0.0, z + 1.56)], 5, lambda kk, j, p: STONE_MD, cx=-0.14 + 0.14 * k, cy=-0.1)
    mb.frustum(0, 0.18, z + 0.6, z + 0.98, 0.3, 0.18, 0.24, 0.1, RED_DK, top=RED)   # bib
    mb.frustum(0, -0.75, z + 0.4, z + 1.0, 0.08, 0.08, 0.16, 0.16, STONE_MD, top=S)  # flame tail
    return mb


def jizo_0():
    """Three small Jizo statues on a stone ledge, red bibs and caps, offering cups."""
    r = rng("jizo")
    mb = MB()
    mb.box(-1.2, -0.4, 0, 1.2, 0.4, 0.25, STONE_DK, top=STONE_MD)
    for k, x in enumerate((-0.8, 0.0, 0.8)):
        s = r.uniform(0.9, 1.05)
        mb.lathe([(0.24 * s, 0.25), (0.26 * s, 0.4), (0.22 * s, 0.75 * s), (0.0, 0.8 * s)], 7, lambda kk, j, p: STONE if j < 2 else STONE_LT, cx=x)
        mb.lathe([(0.0, 0.78 * s), (0.17 * s, 0.82 * s), (0.18 * s, 0.98 * s), (0.12 * s, 1.08 * s), (0.0, 1.1 * s)], 7, lambda kk, j, p: STONE_LT, cx=x)
        mb.frustum(x, 0.08, 0.55 * s, 0.8 * s, 0.22 * s, 0.16 * s, 0.17 * s, 0.1 * s, RED_DK, top=RED)
        mb.lathe([(0.19 * s, 1.0 * s), (0.2 * s, 1.08 * s), (0.0, 1.16 * s)], 7, lambda kk, j, p: RED, cx=x)
        mb.lathe([(0.04, 0.25), (0.06, 0.32), (0.0, 0.32)], 5, lambda kk, j, p: PAPER, cx=x + 0.22, cy=0.25)
    return mb


def grave_0():
    """Old family graves: stepped stone markers, one toppled, sotoba planks behind."""
    r = rng("grave")
    mb = MB()
    for k, (x, y) in enumerate(((-0.75, -0.3), (0.55, -0.45))):
        mb.cbox(x, y, 0, 0.9, 0.9, 0.2, STONE_DK, top=STONE_MD)
        mb.cbox(x, y, 0.2, 0.66, 0.66, 0.22, STONE, top=STONE_LT)
        mb.cbox(x, y, 0.42, 0.36, 0.36, 1.0 + 0.2 * k, STONE_MD, top=STONE_LT, sides={"+y": STONE_LT})
        mb.box(x - 0.06, y + 0.18, 0.6, x + 0.06, y + 0.185, 1.2, INK, skip=("-y",))
        mb.lathe([(0.05, 0.42), (0.07, 0.6), (0.0, 0.6)], 5, lambda kk, j, p: BRONZE, cx=x + 0.3, cy=y + 0.35)
    mb.cbox(0.2, 0.75, 0, 0.36, 1.2, 0.36, STONE_MD, top=STONE_LT, rot=0.4, pivot=(0.2, 0.75))
    for k in range(4):
        x = -1.1 + k * 0.32 + r.uniform(-0.05, 0.05)
        h = r.uniform(1.4, 1.9)
        a = r.uniform(-0.12, 0.12)
        p = MB()
        p.box(-0.07, -0.02, 0, 0.07, 0.02, h, PLANK_DK, top=PLANK, sides={"+y": PLANK})
        p.frustum(0, 0, h, h + 0.12, 0.07, 0.02, 0.0, 0.02, PLANK)
        for zz in (h - 0.4, h - 0.8):
            p.box(-0.02, 0.02, zz, 0.02, 0.025, zz + 0.3, INK)
        mb.merge(rot_x(p, a), 0, (x, -1.1, 0))
    return mb


def taru_0():
    """Stacked straw-wrapped sake barrels (komodaru) with red labels."""
    mb = MB()

    def barrel(x, y, z, flip=False):
        b = MB()
        b.lathe([(0.34, 0.0), (0.37, 0.12), (0.37, 0.5), (0.34, 0.62), (0.0, 0.62)], 8,
                lambda k, j, p: ROPE_DK if j in (0, 2) else (ROPE if j == 1 and k % 4 else (RED if j == 1 else PLANK)), cap_bot=True)
        b.box(-0.02, 0.36, 0.2, 0.02, 0.37, 0.42, INK)
        return b
    for (x, y) in ((-0.42, 0.0), (0.38, 0.05)):
        mb.merge(barrel(0, 0, 0), 0, (x, y, 0))
    mb.merge(barrel(0, 0, 0), 0.4, (0.0, 0.05, 0.62))
    lie = rot_y90(barrel(0, 0, 0))
    mb.merge(lie, 0.3, (-0.25, -0.8, 0.36))
    return mb


def bell_0():
    """Temple bell (bonsho) hanging in a red frame under a little tile roof, with its striking log."""
    mb = MB()
    for sx in (-1, 1):
        mb.cbox(sx * 1.05, 0, 0, 0.5, 0.5, 0.2, STONE_DK, top=STONE_MD)
        mb.cbox(sx * 1.05, 0, 0.2, 0.22, 0.22, 2.6, RED_DK, top=RED, sides={"+y": RED, "-y": RED})
    mb.box(-1.3, -0.15, 2.6, 1.3, 0.15, 2.8, RED_DK, top=RED)
    roof = MB()
    kasagi(roof, -1.6, 1.6, 2.8, 1.2, 0.18, 0.18)
    mb.merge(roof)
    mb.box(-0.03, -0.03, 2.3, 0.03, 0.03, 2.6, BLACK)
    mb.lathe([(0.0, 1.0), (0.48, 1.0), (0.5, 1.12), (0.42, 1.25), (0.42, 2.05), (0.34, 2.22), (0.0, 2.3)], 10,
             lambda k, j, p: BRONZE_DK if j in (0, 1) else (BRONZE if j % 2 else mul(BRONZE, 1.1)), cap_top=False)
    log = MB()
    log.lathe([(0.1, 0.0), (0.1, 1.0)], 6, lambda k, j, p: CEDAR_LT, cap_bot=True)
    mb.merge(rot_y90(log), 0, (0.6, 0.0, 1.55))
    tube(mb, [(0.9, 0.0, 1.55), (0.95, 0.0, 2.6)], 0.015, ROPE, 3)
    return mb


def maple_0():
    """Blood-red maple, 2 x 2 cells: a dark twisted trunk and a compact faceted canopy (kept low and tight so the
    camera still sees the floor beside it)."""
    r = rng("maple")
    mb = MB()
    tube(mb, [(0, 0, 0), (0.15, 0.1, 1.0), (0.0, 0.25, 1.9), (-0.3, 0.1, 2.5)], [0.3, 0.22, 0.17, 0.1], CEDAR_DK, 6)
    tube(mb, [(0.05, 0.2, 1.7), (0.7, 0.35, 2.4), (1.1, 0.1, 2.7)], [0.12, 0.08, 0.04], CEDAR_DK, 5)
    tube(mb, [(0.0, 0.2, 1.5), (-0.6, -0.4, 2.2)], [0.1, 0.05], CEDAR_DK, 5)
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.5
        tube(mb, [(0, 0, 0.25), (0.55 * math.cos(a), 0.55 * math.sin(a), 0.0)], [0.16, 0.06], CEDAR_DK, 5)
    for (x, y, z, s, c) in ((0.0, 0.1, 2.9, 1.25, MAPLE), (1.0, 0.2, 2.75, 0.85, MAPLE_LT), (-0.85, -0.3, 2.6, 0.9, MAPLE_DK),
                            (0.3, -0.75, 2.75, 0.8, MAPLE), (-0.2, 0.8, 3.05, 0.8, MAPLE_LT)):
        prof = [(0.0, -0.55 * s), (0.75 * s, -0.25 * s), (0.85 * s, 0.1 * s), (0.55 * s, 0.45 * s), (0.0, 0.6 * s)]
        cols = (mul(c, 0.72), c, mul(c, 1.08), mul(c, 1.15))
        mb.lathe([(a, b + z) for a, b in prof], 7, lambda k, j, p, cols=cols: cols[j] if (k + j) % 3 else mul(cols[j], 0.9),
                 cx=x, cy=y, phase=r.uniform(0, 1))
    for _ in range(10):
        leaf(mb, r.uniform(-2.2, 2.2), r.uniform(-2.2, 2.2), 0.03, r.uniform(0.12, 0.18), r.uniform(0, 6.3), r.choice((MAPLE, MAPLE_DK, MAPLE_LT)))
    return mb


def rubble_0():
    """Fallen roof: broken kawara tiles, a splintered rafter, red leaves."""
    r = rng("rubble_0")
    mb = MB()
    for _ in range(9):
        x, y = r.uniform(-1.1, 1.1), r.uniform(-1.1, 1.1)
        mb.cbox(x, y, 0, r.uniform(0.25, 0.4), r.uniform(0.2, 0.3), r.uniform(0.05, 0.1), r.choice((TILE, TILE_LT)),
                rot=r.uniform(0, 3), pivot=(x, y))
    mb.cbox(0.1, 0.2, 0.0, 2.0, 0.18, 0.18, CEDAR_DK, top=CEDAR, rot=0.6, pivot=(0.1, 0.2))
    mb.cbox(-0.5, -0.4, 0.12, 0.9, 0.14, 0.14, RED_DK, top=RED, rot=-0.4, pivot=(-0.5, -0.4))
    for _ in range(8):
        leaf(mb, r.uniform(-1.3, 1.3), r.uniform(-1.3, 1.3), 0.03, r.uniform(0.1, 0.16), r.uniform(0, 6.3), r.choice((MAPLE, MAPLE_DK, MAPLE_LT)))
    return mb


def rubble_1():
    """A fallen torii (2 x 1 cells): the black kasagi on its side and a broken red post."""
    mb = MB()
    k = MB()
    kasagi(k, -2.8, 2.0, 0.0, 0.45, 0.28, 0.25)
    mb.merge(k, 0.08, (0.0, 0.1, 0.0))
    post = MB()
    post.lathe([(0.26, 0.0), (0.26, 1.7)], 8, lambda kk, j, p: RED if kk % 2 else RED_LT, cap_bot=True)
    mb.merge(rot_y90(post), -0.35, (0.9, -0.55, 0.26))
    mb.cbox(2.3, -0.2, 0, 0.7, 0.7, 0.25, STONE_DK, top=STONE_MD)
    r = rng("rubble_1")
    for _ in range(10):
        leaf(mb, r.uniform(-2.8, 2.8), r.uniform(-1.3, 1.3), 0.03, r.uniform(0.1, 0.16), r.uniform(0, 6.3), r.choice((MAPLE, MAPLE_DK, MAPLE_LT)))
    return mb


def jar(mb, x, y, s, body, band_col, lid_col=None):
    prof = [(0.12, 0), (0.2, 0.08), (0.24, 0.3), (0.2, 0.5), (0.11, 0.6), (0.13, 0.66), (0.0, 0.7)]
    prof = [(a * s, b * s) for a, b in prof]
    mb.lathe(prof, 8, lambda k, j, p: band_col if j == 2 else (lid_col if (lid_col and j >= 4) else body), cx=x, cy=y)


def urn_0():
    """Glazed sake jars and an offering bottle."""
    mb = MB()
    jar(mb, -0.35, 0.2, 1.0, WATER_LT, INDIGO, BLACK)
    jar(mb, 0.1, 0.35, 0.95, PLASTER, RED, BLACK)
    jar(mb, 0.3, -0.15, 1.05, CEDAR_LT, BLACK, CEDAR_DK)
    jar(mb, -0.25, -0.35, 1.5, BRONZE_DK, BLACK, BRONZE)
    return mb


def urn_1():
    """A big indigo-glazed storage jar with a wooden lid."""
    mb = MB()
    prof = [(0.2, 0), (0.36, 0.12), (0.46, 0.45), (0.42, 0.8), (0.24, 1.0), (0.26, 1.04), (0.3, 1.08), (0.0, 1.1)]
    mb.lathe(prof, 10, lambda k, j, p: INK if j == 2 else (WATER_LT if j == 3 and k % 2 == 0 else (WATER if j < 4 else CEDAR)))
    return mb


def rock_shimenawa():
    """A sacred boulder girdled with a shimenawa and shide."""
    r = rng("rock")
    mb = MB()
    prof = [(0.0, 0.0), (0.95, 0.0), (1.05, 0.5), (0.9, 1.2), (0.55, 1.65), (0.0, 1.8)]
    mb.lathe(prof, 7, lambda k, j, p: (STONE_MD, STONE, STONE_LT, STONE_LT, STONE_LT)[j] if (k + j) % 3 else STONE_DK, phase=0.4)
    ring = [(1.02 * math.cos(2 * math.pi * k / 10), 1.02 * math.sin(2 * math.pi * k / 10), 1.0 - 0.12 * math.sin(2 * math.pi * k / 10)) for k in range(11)]
    tube(mb, ring, 0.11, ROPE, 5, cols=(ROPE, ROPE_DK))
    for k in (1, 3, 5, 7, 9):
        x, y, z = ring[k]
        ang = math.atan2(y, x)
        p = MB()
        for (a, c) in ((0.0, 0.1), (0.1, 0.25), (0.0, 0.4)):
            p.quad((a - 0.05, 0, -c), (a + 0.05, 0, -c), (a + 0.05, 0, -c - 0.13), (a - 0.05, 0, -c - 0.13), SHIDE)
            p.quad((a - 0.05, 0, -c - 0.13), (a + 0.05, 0, -c - 0.13), (a + 0.05, 0, -c), (a - 0.05, 0, -c), SHIDE)
        mb.merge(p, ang + math.pi / 2, (x * 1.06, y * 1.06, z))
    return mb


def torii_0():
    """A corridor torii, 3 cells wide: the posts stand at the corridor's walls (pivot on the corridor centreline)."""
    mb = MB()
    w = 8.4
    for sx in (-1, 1):
        torii_post(mb, sx * w / 2, 0, 3.7, 0.28, 8)
    mb.box(-w / 2 - 0.45, -0.1, 3.0, w / 2 + 0.45, 0.1, 3.22, RED_DK, top=RED, sides={"+y": RED, "-y": RED})
    kasagi(mb, -w / 2 - 0.9, w / 2 + 0.9, 3.7, 0.5, 0.28, 0.3)
    mb.box(-0.3, 0.1, 3.22, 0.3, 0.16, 3.7, GOLD_DK, sides={"+y": BLACK}, top=GOLD)
    mb.box(-0.3, -0.16, 3.22, 0.3, -0.1, 3.7, GOLD_DK, sides={"-y": BLACK}, top=GOLD)
    return mb


def pond_4x4():
    """pit_4x4: a sunken koi pond (4 x 4 cells, not walkable): stone rim, dark water, lotus pads, rocks and a stone
    lantern on an islet."""
    r = rng("pond")
    mb = MB()
    S, R = 6.0, 5.4
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        f.box(-S, R, -0.3, S, S, 0.4, STONE_DK, top=STONE_LT)
        for k in range(6):
            a = -S + k * 2.0
            f.box(a + 0.05, R - 0.02, 0.0, a + 1.95, S, 0.42, STONE_MD, top=vary(STONE_LT, r, 0.05), skip=("-z", "+y"))
        f.quad((R, R, -0.4), (-R, R, -0.4), (-R, R, 0.0), (R, R, 0.0), STONE_SH)
        mb.merge(f, ang)
    mb.poly([(-R, -R, -0.4), (R, -R, -0.4), (R, R, -0.4), (-R, R, -0.4)], WATER, flag=2)
    for _ in range(14):
        x, y = r.uniform(-4.6, 4.6), r.uniform(-4.6, 4.6)
        if math.hypot(x - 1.5, y + 1.0) < 1.6:
            continue
        s = r.uniform(0.3, 0.6)
        mb.lathe([(s, -0.38), (s, -0.37), (0.0, -0.37)], 7, lambda k, j, p: MOSS if k else MOSS_DK, cx=x, cy=y, phase=r.uniform(0, 3), flag=2)
    for _ in range(6):
        x, y = r.uniform(-4.5, 4.5), r.uniform(-4.5, 4.5)
        mb.cbox(x, y, -0.39, r.uniform(0.6, 1.4), 0.04, 0.005, WATER_LT, rot=r.uniform(0, 3), pivot=(x, y), flag=2)
    for (x, y) in ((-3.2, 3.0), (3.6, 3.4), (-3.8, -3.5)):
        mb.cbox(x, y, -0.4, 0.4, 0.3, 0.3, MAPLE, top=MAPLE_LT, rot=r.uniform(0, 3), pivot=(x, y), flag=2)   # koi
    mb.lathe([(1.4, -0.42), (1.3, 0.05), (0.8, 0.35), (0.0, 0.4)], 7, lambda k, j, p: (STONE_MD, STONE, MOSS)[j], cx=1.5, cy=-1.0)
    t = brazier_0()
    mb.merge(t, 0.3, (1.5, -1.0, 0.35), 0.9)
    for (x, y, s) in ((-2.2, 1.8, 0.8), (-1.4, 1.2, 0.5), (3.6, -3.2, 0.7)):
        mb.lathe([(s, -0.42), (s * 0.9, 0.0), (s * 0.5, s * 0.6), (0.0, s * 0.7)], 6, lambda k, j, p: (STONE_DK, STONE, STONE_LT)[j], cx=x, cy=y)
    return mb


# ================================================================== run furniture
def fork_plinth():
    """Branch-gate plinth: a stone post holding a tilted wooden ema board under a little red roof (sign 1.6 m up)."""
    mb = MB()
    mb.cbox(0, 0, 0, 1.15, 1.15, 0.2, STONE_DK, top=STONE_MD)
    mb.frustum(0, 0, 0.2, 1.0, 0.36, 0.36, 0.28, 0.28, STONE, top=STONE_MD)
    plate = MB()
    plate.box(-0.5, -0.35, 0, 0.5, 0.35, 0.08, PLANK_DK, top=PLANK_LT, sides={"+y": PLANK, "-y": PLANK, "+x": PLANK, "-x": PLANK})
    plate.box(-0.42, -0.27, 0.08, 0.42, 0.27, 0.09, PLANK, top=PLANK_LT)
    plate.box(-0.55, -0.42, 0.09, 0.55, -0.32, 0.14, RED_DK, top=RED)
    a = math.radians(-25)
    ca, sa = math.cos(a), math.sin(a)
    plate.v = [(p[0], p[1] * ca - p[2] * sa, p[1] * sa + p[2] * ca + 1.05) for p in plate.v]
    mb.merge(plate)
    rope(mb, -0.3, 0.3, 0.95, 0.05, y=0.3, r=0.05, shide=False, n=4)
    return mb


def boss_dais():
    """4 x 4 cells, two low steps (walkable): black lacquer with gold edging and a red tomoe ring; at the back a
    throne of giant bones and skulls under a vermilion torii (facing +Y)."""
    mb = MB()
    mb.box(-6, -6, -0.05, 6, 6, 0.2, BLACK, top=BLACK_LT)
    mb.box(-6.02, -6.02, 0.12, 6.02, 6.02, 0.2, GOLD_DK, top=GOLD, skip=("+z", "-z"))
    mb.box(-4.5, -4.5, 0.2, 4.5, 4.5, 0.4, BLACK, skip=("+z",))
    n = 32

    def f(i, j):
        x, y = (i + 0.5) / n * 9 - 4.5, (j + 0.5) / n * 9 - 4.5
        d = math.hypot(x, y)
        if max(abs(x), abs(y)) > 4.25:
            return GOLD
        if 2.6 < d < 2.85:
            return GOLD
        if d < 2.6:
            return BLACK if tomoe(x, y, 2.4) else RED_DK
        return BLACK if (i // 4 + j // 4) % 2 else BLACK_LT
    mb.panel((-4.5, -4.5, 0.4), (1, 0, 0), (0, 1, 0), 9, 9, n, n, f)
    y0 = -3.6
    # throne of bones
    mb.box(-1.2, y0 - 0.6, 0.4, 1.2, y0 + 0.9, 0.75, BLACK, top=RED_DK)
    for k in range(5):
        x = -0.9 + k * 0.45
        tube(mb, [(x, y0 - 0.55, 0.75), (x * 1.1, y0 - 0.6, 2.4 + 0.25 * (2 - abs(k - 2)))], [0.11, 0.08], BONE, 5)
        mb.lathe([(0.0, 0.0), (0.16, 0.05), (0.18, 0.2), (0.0, 0.26)], 5, lambda kk, j, p: BONE,
                 cx=x * 1.1, cy=y0 - 0.6, phase=0.3)
    # the crowning skull
    sk = MB()
    sk.lathe([(0.0, -0.4), (0.38, -0.3), (0.5, 0.05), (0.42, 0.4), (0.0, 0.55)], 8, lambda kk, j, p: BONE if j > 0 else BONE_DK)
    mb.merge(sk, 0, (0, y0 - 0.55, 3.15))
    for sx in (-1, 1):
        mb.box(sx * 0.2 - 0.1, y0 - 0.12, 3.08, sx * 0.2 + 0.1, y0 - 0.1, 3.3, VOID)
        mb.box(sx * 1.0 - 0.15, y0 - 0.4, 0.75, sx * 1.0 + 0.15, y0 + 0.8, 1.35, BONE_DK, top=BONE)
        mb.lathe([(0.0, 1.32), (0.2, 1.36), (0.22, 1.55), (0.0, 1.66)], 6, lambda kk, j, p: BONE, cx=sx * 1.0, cy=y0 + 0.6)
    mb.box(-0.8, y0 - 0.4, 0.75, 0.8, y0 + 0.7, 1.1, RED_DK, top=RED)
    # torii behind
    for sx in (-1, 1):
        torii_post(mb, sx * 2.6, y0 - 1.2, 3.6, 0.22, 8)
    mb.box(-3.0, y0 - 1.3, 2.9, 3.0, y0 - 1.1, 3.1, RED_DK, top=RED)
    k = MB()
    kasagi(k, -3.6, 3.6, 3.6, 0.45, 0.26, 0.3)
    mb.merge(k, 0, (0, y0 - 1.2, 0))
    rope(mb, -2.3, 2.3, 2.8, 0.35, y=y0 - 1.2, r=0.11)
    return mb


def shrine_0():
    """Boon shrine (hokora): a small red shrine house on a stone base, offering box, bell rope and shide."""
    mb = MB()
    mb.cbox(0, -0.6, 0, 1.6, 1.0, 0.35, STONE_DK, top=STONE_MD)
    mb.cbox(0, -0.65, 0.35, 1.1, 0.8, 1.05, RED_DK, top=RED, sides={"+y": BLACK})
    for sx in (-1, 1):
        mb.box(sx * 0.18 - 0.17, -0.24, 0.45, sx * 0.18 + 0.17, -0.23, 1.3, GOLD_DK, skip=("-y",))
    mb.box(-0.05, -0.245, 0.75, 0.05, -0.235, 0.95, GOLD_LT)
    # gabled roof (ridge along Y)
    zr, zt = 1.4, 1.95
    for sx in (-1, 1):
        mb.quad((0, -1.25, zt), (0, 0.05, zt), (sx * 0.8, 0.05, zr), (sx * 0.8, -1.25, zr), TILE_LT if sx > 0 else TILE)
        mb.quad((sx * 0.8, -1.25, zr), (sx * 0.8, 0.05, zr), (0, 0.05, zt), (0, -1.25, zt), BLACK)
    mb.box(-0.06, -1.27, zt - 0.03, 0.06, 0.07, zt + 0.08, BLACK, top=GOLD_DK)
    for sx in (-1, 1):
        mb.box(sx * 0.68, 0.04, 1.36, sx * 0.68 + sx * 0.04, 0.12, 1.5, GOLD)
    # offering box and bell rope
    mb.box(-0.55, 0.15, 0, 0.55, 0.75, 0.6, CEDAR_DK, top=CEDAR, sides={"+y": CEDAR})
    for k in range(5):
        mb.box(-0.5 + k * 0.22, 0.15, 0.6, -0.42 + k * 0.22, 0.75, 0.64, CEDAR_LT)
    mb.lathe([(0.0, 1.3), (0.1, 1.36), (0.1, 1.46), (0.0, 1.52)], 6, lambda k, j, p: GOLD, cy=-0.1)
    tube(mb, [(0.0, -0.1, 1.3), (0.02, 0.0, 0.45)], 0.04, RED, 4, cols=(RED, SHIDE))
    rope(mb, -0.75, 0.75, 1.32, 0.12, y=0.08, r=0.07)
    return mb


def fountain_0():
    """Purification basin (chozubachi): a round stone basin of still water, a bamboo spout and ladles."""
    mb = MB()
    prof = [(1.6, 0), (1.62, 0.55), (1.38, 0.62), (1.32, 0.3)]
    mb.lathe(prof, 12, lambda k, j, p: STONE_MD if j == 0 else (STONE_LT if j == 1 else STONE_DK), cap_top=False)
    mb.lathe([(1.63, 0.18), (1.65, 0.28)], 12, lambda k, j, p: ROPE if k % 2 else ROPE_DK, cap_top=False)
    mb.cyl(0, 0, 0.3, 0.48, 1.33, 1.33, 12, WATER, top=WATER)
    for k in range(4):
        a = k * 1.4
        mb.cbox(0.8 * math.cos(a), 0.8 * math.sin(a), 0.48, 0.3, 0.05, 0.004, WATER_LT, rot=a + 1.0, pivot=(0.8 * math.cos(a), 0.8 * math.sin(a)), flag=2)
    leaf(mb, -0.4, 0.3, 0.49, 0.16, 0.5, MAPLE)
    leaf(mb, 0.5, -0.5, 0.49, 0.14, 2.0, MAPLE_LT)
    # bamboo spout from a post at the back (-Y)
    mb.cbox(0, -1.75, 0, 0.3, 0.3, 1.6, CEDAR_DK, top=CEDAR)
    tube(mb, [(0, -1.75, 1.4), (0, -1.1, 1.3), (0, -0.6, 1.05)], 0.07, MOSS, 6, cols=(MOSS, mul(MOSS, 1.2)))
    tube(mb, [(0, -0.6, 1.0), (0, -0.55, 0.5)], 0.025, WATER_LT, 4, flag=2)
    for k, x in enumerate((-0.6, 0.6)):
        tube(mb, [(x, 1.2, 0.62), (x * 0.6, 0.4, 0.8)], 0.02, CEDAR_LT, 4)
        mb.cyl(x * 0.55, 0.32, 0.72, 0.84, 0.08, 0.08, 6, CEDAR_LT, top=CEDAR_DK)
    return mb


def shop_stall_0():
    """Merchant stall (yatai), 2 x 1 cells: a wooden counter of wares, red noren curtains, paper lanterns, a mat."""
    r = rng("shop")
    mb = MB()

    def mat(i, j):
        if i in (0, 19) or j in (0, 7):
            return BLACK
        return PLANK_LT if (i + j) % 2 else PLANK
    mb.panel((-2.5, 0.0, 0.02), (1, 0, 0), (0, 1, 0), 5.0, 1.3, 20, 8, mat)
    mb.box(-1.8, -0.9, 0, 1.8, -0.1, 0.9, CEDAR_DK, sides={"+y": CEDAR}, top=CEDAR_LT)
    for sx in (-1, 1):
        for y in (-1.3, 0.9):
            mb.cbox(sx * 2.2, y, 0, 0.14, 0.14, 2.75 if y < 0 else 2.35, CEDAR_DK, top=CEDAR)
    n = 8
    for k in range(n):
        a, b = -2.5 + 5.0 * k / n, -2.5 + 5.0 * (k + 1) / n
        c = TILE if k % 2 == 0 else TILE_LT
        mb.quad((a, -1.45, 2.8), (b, -1.45, 2.8), (b, 1.05, 2.35), (a, 1.05, 2.35), c)
        mb.quad((a, 1.05, 2.35), (b, 1.05, 2.35), (b, -1.45, 2.8), (a, -1.45, 2.8), BLACK)
    # noren: split red curtains hanging at the front edge, a white crest on the middle panel
    for k in range(5):
        a = -2.2 + k * 0.88
        c = RED if k != 2 else RED_DK
        mb.quad((a + 0.02, 1.07, 1.65), (a + 0.86, 1.07, 1.65), (a + 0.86, 1.07, 2.35), (a + 0.02, 1.07, 2.35), c)
        mb.quad((a + 0.86, 1.06, 1.65), (a + 0.02, 1.06, 1.65), (a + 0.02, 1.06, 2.35), (a + 0.86, 1.06, 2.35), mul(c, 0.7))
    mb.box(-0.2, 1.075, 1.85, 0.2, 1.08, 2.15, SHIDE)
    for sx in (-1, 1):
        lp = lantern_paper()
        lp.flag = [0] * len(lp.flag)
        mb.merge(lp, 0, (sx * 2.2, 1.0, 1.9), 1.1)
    wares = MB()
    for x in (-1.3, -0.6, 0.1, 0.8, 1.4):
        jar(wares, x, -0.5, r.uniform(0.55, 0.8), r.choice((PLASTER, WATER_LT, CEDAR_LT)), r.choice((RED, INK, INDIGO)))
    mb.merge(wares, 0, (0, 0, 0.9))
    for x in (-2.0, 2.1):
        mb.cbox(x, 0.5, 0, 0.55, 0.55, 0.5, CEDAR, top=CEDAR_DK, rot=0.3, pivot=(x, 0.5))
    return mb


def entrance_0():
    """Arrival stair: 2 cells wide, 3 deep, rising to a dark doorway at the back (-Y) under a torii."""
    mb = MB()
    n = 8
    for k in range(n):
        y1 = 4.3 - k * 0.95
        y0 = y1 - 0.95
        z = 0.22 * (k + 1)
        mb.box(-2.4, y0, -0.05, 2.4, y1, z, STONE_DK, top=STONE_MD if k % 2 else vary(STONE_MD, random.Random(k), 0.05), skip=("-z", "-y"))
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 2.4, sx * 2.95))
        mb.box(x0, -4.5, 0, x1, 4.4, 0.5, STONE_DK, top=STONE)
        mb.box(x0, -4.5, 0.5, x1, -0.2, 2.1, STONE, top=STONE_LT)
        mb.cbox((x0 + x1) / 2, 4.0, 0.5, 0.55, 0.55, 0.6, STONE_LT, top=MOSS)
    mb.box(-3.0, -4.5, 1.76, 3.0, -3.6, 3.4, BLACK, top=CAP)
    mb.box(-1.6, -3.61, 1.76, 1.6, -3.59, 3.0, VOID, skip=("-y",))
    for sx in (-1, 1):
        torii_post(mb, sx * 2.0, -3.3, 3.75, 0.22, 8)
    mb.box(-2.4, -3.4, 3.05, 2.4, -3.2, 3.25, RED_DK, top=RED)
    k = MB()
    kasagi(k, -3.0, 3.0, 3.75, 0.45, 0.24, 0.26)
    mb.merge(k, 0, (0, -3.3, 0))
    rope(mb, -1.7, 1.7, 2.95, 0.3, y=-3.15, r=0.1)
    return mb


# ================================================================== register everything
def build_all():
    PIECES.clear()
    META.clear()
    for pid, fn in (("floor_0", floor_0), ("floor_1", floor_1), ("floor_2", floor_2), ("floor_3", floor_3),
                    ("floor_wood", floor_wood), ("floor_gravel", floor_gravel), ("floor_moss", floor_moss)):
        register(pid, fn(), "floor")
    register("floor_big_2x2", floor_big_2x2(), "floor", cells=(2, 2))
    register("floor_big_4x4", floor_big_4x4(), "floor", cells=(4, 4))
    register("leaves_0", leaves_0(), "overlay")
    register("leaves_2", leaves_2(), "overlay", note="back (-Y) against a wall")
    register("stones_0", stones_0(), "overlay")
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
        register(f"arch_{w}", mb, "door", cells=(w, 1), col=col, fade=[(3.3, 0.88)])
        mb, col = arch(f"arch_{w}_lo", w * CELL, False)
        register(f"arch_{w}_lo", mb, "door", cells=(w, 1), col=col)
        register(f"gate_bars_{w}", gate_bars(w * CELL), "gate", cells=(w, 1))
    register("gate_slab_3", gate_slab(3 * CELL), "gate", cells=(3, 1))
    register("pillar_0", pillar_0(), "prop", col=[(-0.6, -0.6, 0, 0.6, 0.6, 4.0)], fade=PILLAR_FADE)
    register("pillar_1", pillar_1(), "prop", col=[(-0.6, -0.6, 0, 0.6, 0.6, 4.0)], fade=PILLAR_FADE)
    register("pillar_2", pillar_2(), "prop", col=[(-0.6, -0.6, 0, 0.6, 0.6, 1.5)])
    register("flame_0", flame(1.0), "glow", glow=True)
    register("flame_1", flame(0.5), "glow", glow=True)
    register("onibi_0", onibi(), "glow", glow=True)
    register("lantern_paper_0", lantern_paper(), "glow", glow=True)
    register("brazier_0", brazier_0(), "light", col=[(-0.5, -0.5, 0, 0.5, 0.5, 1.8)],
             lights=[(0, 0, 1.4, 26, FIRE_LIGHT, 1.4)], children=[("flame_1", (0, 0, 1.0), 0.75)], note="stone lantern")
    register("brazier_1", brazier_1(), "light", col=[(-0.8, -0.8, 0, 0.8, 0.8, 1.2)],
             lights=[(0, 0, 2.2, 40, FIRE_LIGHT, 2.0)], children=[("flame_0", (0, 0, 1.02), 1.6)])
    register("brazier_2", brazier_2(), "light", col=[(-0.45, -0.45, 0, 0.45, 0.45, 1.0)],
             lights=[(0, 0, 1.6, 26, ONIBI_LIGHT, 1.5)], children=[("onibi_0", (0, 0, 0.82), 1.0)], note="blue ghost fire")
    register("torch_0", torch_0(), "light", lights=[(0, 0.6, 2.2, 24, FIRE_LIGHT, 1.3)],
             children=[("lantern_paper_0", (0, 0.46, 1.75), 1.0)], note="pivot on the floor at a wall face")
    register("statue_komainu", statue_komainu(), "prop", col=[(-0.6, -0.9, 0, 0.6, 0.9, 2.3)])
    register("jizo_0", jizo_0(), "prop", col=[(-1.2, -0.4, 0, 1.2, 0.4, 1.1)])
    register("grave_0", grave_0(), "prop", col=[(-1.2, -1.2, 0, 1.0, 0.1, 1.8)])
    register("taru_0", taru_0(), "prop", col=[(-0.8, -1.0, 0, 0.75, 0.4, 1.3)])
    register("bell_0", bell_0(), "prop", col=[(-1.3, -0.6, 0, 1.3, 0.6, 3.2)])
    register("maple_0", maple_0(), "prop", cells=(2, 2), col=[(-0.45, -0.45, 0, 0.45, 0.45, 4.0)])
    register("rubble_0", rubble_0(), "prop")
    register("rubble_1", rubble_1(), "prop", cells=(2, 1), col=[(-3.0, -0.5, 0, 2.6, 0.6, 0.9)])
    register("urn_0", urn_0(), "prop")
    register("urn_1", urn_1(), "prop", col=[(-0.45, -0.45, 0, 0.45, 0.45, 1.1)])
    register("rock_shimenawa", rock_shimenawa(), "prop", col=[(-1.0, -1.0, 0, 1.0, 1.0, 1.8)])
    register("torii_0", torii_0(), "door", cells=(3, 1), col=[(sx * 4.2 - 0.4, -0.4, 0, sx * 4.2 + 0.4, 0.4, 3.7) for sx in (-1, 1)],
             fade=[(3.3, 0.88)], note="corridor torii, posts at the corridor walls")
    register("pit_4x4", pond_4x4(), "prop", cells=(4, 4), col=[(-6.0, -6.0, 0, 6.0, 6.0, 2.0)], note="koi pond")
    register("fork_plinth", fork_plinth(), "marker", col=[(-0.6, -0.6, 0, 0.6, 0.6, 1.3)], note="sign marker at (0, 0, 1.6)")
    register("boss_dais", boss_dais(), "marker", cells=(4, 4), col=[(-1.25, -4.3, 0, 1.25, -2.6, 3.6)],
             floors=[(-6, -6, 6, 6, 0.2), (-4.5, -4.5, 4.5, 4.5, 0.4)])
    register("shrine_0", shrine_0(), "marker", col=[(-0.9, -1.15, 0, 0.9, 0.95, 2.5)])
    register("fountain_0", fountain_0(), "marker", col=[(-1.65, -1.65, 0, 1.65, 1.65, 1.0)])
    register("shop_stall_0", shop_stall_0(), "marker", cells=(2, 1), col=[(-1.85, -0.95, 0, 1.85, -0.05, 1.0)])
    register("entrance_0", entrance_0(), "marker", cells=(2, 3), col=[(-3.0, -4.5, 0, 3.0, 4.4, 4.0)])
    return PIECES, META


if __name__ == "__main__":
    build_all()
    tot = 0
    for k, m in META.items():
        print(f"{k:16s} {m['tris']:6d}")
        tot += m["tris"]
    print("pieces", len(META), "total", tot)
