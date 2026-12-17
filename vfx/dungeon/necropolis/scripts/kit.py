"""Sunscorched Necropolis modular kit: every piece as a face-coloured MB plus its placement metadata.
Pure Python (imported by build.py inside Blender and by layouts.py for metadata).

Conventions (Blender metres, 1 cell = 3 m = 9 studs):
  * pivot at the piece's ground centre (z = 0 is the floor top), front faces +Y (= -Z in Roblox);
  * walls are WHOLE-CELL blocks (3 x 3 m), decorated faces sit on the cell edge (y = +1.5 for the front);
  * tall walls 3.45 m (10.4 studs), camera-side low walls 1.2 m (3.6 studs);
  * floor tiles are 3 m (or 6 / 12 m) squares, 0.3 m thick, top at z = 0.

META[pid]:
  kind     floor | overlay | wall | wall_low | door | gate | prop | light | glow | marker
  cells    (w, d) footprint in cells
  col      [(x0, y0, z0, x1, y1, z1), ...] local collision boxes (walls get merged boxes from the layout instead)
  lights   [(x, y, z, range_studs, (r, g, b), brightness)]
  children [(pieceId, (x, y, z), scale)] extra visual pieces placed with it (flames)
  floors   [(x0, y0, x1, y1, ztop)] extra walkable slabs (raised dais)
  glow     True: the runtime may render it Neon / unlit (flames)
  fade     wall-top darkening steps for the bake
"""
import math
import random

from necro_common import (BASALT, BASALT_DK, CELL, CLAY, CLAY_DK, CLOTH_R, CLOTH_W, COAL, CREAM, FLAME_M, FLAME_O, FLAME_Y,
                          FLOOR_A, FLOOR_B, FLOOR_C, FLOOR_D, GLYPH_NAMES, GOLD, GOLD_DK, GOLD_LT, GROUT, HC, INK, LAPIS,
                          LAPIS_DK, MB, PLASTER, RED, RED_DK, SAND, SAND_DK, SAND_LT, SAND_SH, SHADOW, STONE, STONE_DK,
                          STONE_LT, STONE_MD, STONE_SH, TURQ, VOID, WATER, WATER_LT, WOOD, WOOD_DK, glyph_px, mul, rot_z,
                          vary)

WH = 3.45          # tall wall height
LH = 1.2           # low (camera-side) wall height
WALL_FADE = [(2.6, 0.84), (3.05, 0.72)]
PILLAR_FADE = [(2.9, 0.86)]
CAP = (52, 38, 32)  # wall top: the tomb dark

PIECES = {}        # pid -> (MB, fade)
META = {}


def register(pid, mb, kind, cells=(1, 1), col=(), lights=(), children=(), floors=(), glow=False, fade=None, note=""):
    PIECES[pid] = (mb, fade)
    META[pid] = dict(kind=kind, cells=tuple(cells), col=list(col), lights=list(lights), children=list(children),
                     floors=list(floors), glow=glow, fade=fade, note=note, tris=mb.tris())


def rng(pid):
    return random.Random(sum(ord(c) * (i + 7) for i, c in enumerate(pid)))


def rot_y90(mb, off=(0, 0, 0)):
    """Lay a z-axis shape along +X (proper rotation about Y: (x, y, z) -> (z, y, -x))."""
    out = MB()
    for p in mb.v:
        out.v.append((p[2] + off[0], p[1] + off[1], -p[0] + off[2]))
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


def rot_x90(mb, off=(0, 0, 0)):
    """Lay a z-axis shape along -Y... (x, y, z) -> (x, -z, y): a disc facing +z ends up facing -y; use rot_x90n."""
    out = MB()
    for p in mb.v:
        out.v.append((p[0] + off[0], -p[2] + off[1], p[1] + off[2]))
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


def rot_xm90(mb, off=(0, 0, 0)):
    """(x, y, z) -> (x, z, -y): a disc facing +z ends up facing +y."""
    out = MB()
    for p in mb.v:
        out.v.append((p[0] + off[0], p[2] + off[1], -p[1] + off[2]))
    out.f, out.col, out.flag = list(mb.f), list(mb.col), list(mb.flag)
    return out


# ================================================================== patterns
BLOCK_BAND = [LAPIS, CREAM, RED, CREAM, TURQ, CREAM, GOLD, CREAM]


def block_band_px(i, j, nv):
    """Egyptian 'block border': coloured rectangles with thin cream separators, framed top and bottom."""
    if j == 0 or j == nv - 1:
        return INK
    k = i % 8
    return BLOCK_BAND[k] if k % 2 == 0 else CREAM


def winged_sun(i, j, nu, nv):
    """Winged sun disc, pixel art (nu x nv, j from bottom)."""
    cx, cy = (nu - 1) / 2, (nv - 1) / 2
    dx, dy = i - cx, j - cy
    r = math.hypot(dx, dy * 1.1)
    if r < nv * 0.18:
        return RED
    if r < nv * 0.3:
        return GOLD
    ax = abs(dx)
    if nv * 0.3 <= ax < nu * 0.48 and -nv * 0.25 < dy - (ax - nv * 0.3) * 0.12 < nv * 0.22:
        band = int((ax - nv * 0.3) / 2) % 3
        rowk = int((dy + nv) / 2) % 2
        return (LAPIS, GOLD, TURQ)[band] if rowk == 0 else (GOLD, LAPIS, GOLD)[band]
    return None


# ================================================================== floors
def slab(mb, x0, y0, x1, y1, col, z1=0.0, z0=-0.3):
    mb.box(x0, y0, z0, x1, y1, z1, mul(col, 0.8), top=col, skip=("-z",))


def grout_plate(mb, w=CELL, d=CELL):
    mb.box(-w / 2, -d / 2, -0.3, w / 2, d / 2, -0.05, GROUT, skip=("-z",))


def floor_0():
    r, mb = rng("f0"), MB()
    grout_plate(mb)
    g = 0.03
    for ix in (0, 1):
        for iy in (0, 1):
            x0, y0 = -HC + ix * 1.5, -HC + iy * 1.5
            slab(mb, x0 + g, y0 + g, x0 + 1.5 - g, y0 + 1.5 - g, vary(r.choice((FLOOR_A, FLOOR_B, FLOOR_A)), r, 0.05))
    return mb


def floor_1():
    r, mb = rng("f1"), MB()
    grout_plate(mb)
    g = 0.03
    rows = [[(-1.5, 0), (0, 1.5)], [(-1.5, -0.75), (-0.75, 0.75), (0.75, 1.5)], [(-1.5, 0), (0, 1.5)]]
    for k, row in enumerate(rows):
        y0 = -HC + k
        for (a, b) in row:
            slab(mb, a + g, y0 + g, b - g, y0 + 1 - g, vary(r.choice((FLOOR_A, FLOOR_B, FLOOR_C)), r, 0.04))
    return mb


def floor_2():
    """Cracked, heaved flags with a sand patch."""
    r, mb = rng("f2"), MB()
    grout_plate(mb)
    g = 0.03
    # two whole slabs
    slab(mb, -HC + g, -HC + g, 0 - g, 0 - g, vary(FLOOR_B, r))
    slab(mb, 0 + g, 0 + g, HC - g, HC - g, vary(FLOOR_A, r))
    # one split diagonally (two prisms)
    x0, y0, x1, y1 = 0 + g, -HC + g, HC - g, 0 - g
    c1, c2 = vary(FLOOR_C, r), vary(FLOOR_D, r)
    for tri, c, zt in (([(x0, y0), (x1, y0), (x0 + 1.1, y1)], c1, 0.0), ([(x0, y0 + 0.08), (x0 + 1.04, y1), (x0, y1)], c2, -0.04)):
        top = [(p[0], p[1], zt) for p in tri]
        bot = [(p[0], p[1], -0.3) for p in tri]
        mb.poly(top, c)
        for i in range(3):
            j = (i + 1) % 3
            mb.quad(bot[i], bot[j], top[j], top[i], mul(c, 0.8))
    # one tilted / sunken
    tl = vary(FLOOR_D, r)
    a, b = (-HC + g, 0 + g), (0 - g, HC - g)
    top = [(a[0], a[1], -0.07), (b[0], a[1], -0.02), (b[0], b[1], 0.02), (a[0], b[1], -0.03)]
    bot = [(p[0], p[1], -0.3) for p in top]
    mb.poly(top, tl)
    for i in range(4):
        j = (i + 1) % 4
        mb.quad(bot[i], bot[j], top[j], top[i], mul(tl, 0.8))
    # sand patch + pebbles
    sand_field(mb, lambda x, y: 0.09 - 0.11 * math.hypot((x + 0.7) / 1.0, (y - 0.6) / 0.7) + 0.02 * math.sin(x * 5 + y * 3),
               (-1.5, 0.0, 0.0, 1.5), 0.25, base=0.035)
    for _ in range(4):
        px, py = r.uniform(-1.2, 1.2), r.uniform(-1.2, 1.2)
        s = r.uniform(0.08, 0.16)
        mb.cbox(px, py, 0.0, s, s * 0.8, s * 0.5, vary(STONE_MD, r), rot=r.uniform(0, 3))
    return mb


def inlay_cell(i, j, n):
    """floor_3: 24 x 24 px, a lotus rosette in lapis and gold inside a slab border."""
    c = (n - 1) / 2
    dx, dy = i - c, j - c
    if i % 12 == 0 or j % 12 == 0:
        return GROUT
    d = math.hypot(dx, dy)
    a = math.atan2(dy, dx)
    if d < 2.2:
        return GOLD
    if d < 3.3:
        return RED
    if d < 7.2 and math.cos(a * 8) > (d - 3.3) / 4.2 * 1.4 - 0.4:
        return LAPIS if math.cos(a * 4) > 0 else TURQ
    if 8.0 < d < 9.0:
        return GOLD_DK
    q = ((i // 12) + (j // 12)) % 2
    return FLOOR_A if q == 0 else FLOOR_B


def pixel_floor(mb, size, n, colfn, z=0.0):
    mb.box(-size / 2, -size / 2, -0.3, size / 2, size / 2, z, mul(FLOOR_B, 0.8), skip=("+z", "-z"))
    mb.panel((-size / 2, -size / 2, z), (1, 0, 0), (0, 1, 0), size, size, n, n, colfn)


def floor_3():
    mb = MB()
    pixel_floor(mb, CELL, 24, lambda i, j: inlay_cell(i, j, 24))
    return mb


def floor_big_2x2():
    """6 m sun disc: gold ring, lapis/gold rays, slab border."""
    n = 48

    def f(i, j):
        c = (n - 1) / 2
        dx, dy = (i - c) / 8.0, (j - c) / 8.0          # metres from the centre (8 px / m)
        d = math.hypot(dx, dy)
        a = math.atan2(dy, dx)
        if i % 12 == 0 or j % 12 == 0:
            if d > 2.75:
                return GROUT
        if d < 0.55:
            return RED
        if d < 0.9:
            return GOLD
        if d < 1.05:
            return INK
        if d < 2.3:
            k = int((a + math.pi) / (2 * math.pi) * 16) % 2
            return GOLD if k == 0 else LAPIS
        if d < 2.45:
            return GOLD_DK
        if d < 2.75:
            return block_band_px(int((a + math.pi) * 9), 1, 3)
        q = ((i // 12) + (j // 12)) % 2
        return FLOOR_A if q == 0 else FLOOR_C
    mb = MB()
    pixel_floor(mb, 6.0, n, f)
    return mb


def floor_big_4x4():
    """12 m great seal: a block-border frame, 16 rays and a gold scarab on lapis at the centre."""
    n = 64
    s = 12.0 / n

    def f(i, j):
        x, y = (i + 0.5) * s - 6, (j + 0.5) * s - 6
        d = math.hypot(x, y)
        a = math.atan2(y, x)
        sq = max(abs(x), abs(y))
        if sq > 5.4:
            if (i % 8 == 0 or j % 8 == 0):
                return GROUT
            return FLOOR_B if ((i // 8) + (j // 8)) % 2 else FLOOR_D
        if sq > 5.05:
            k = int(((x + y) if abs(x) > abs(y) else (x - y)) / 0.35) % 8
            return BLOCK_BAND[k] if k % 2 == 0 else CREAM
        if sq > 4.9:
            return INK
        if d < 1.6:
            gi, gj = int((x + 1.4) / 0.4), int((y + 1.6) / 0.4)
            if glyph_px("scarab", gi, gj):
                return GOLD
            return LAPIS_DK
        if d < 1.85:
            return GOLD
        if d < 4.2:
            k = int((a + math.pi) / (2 * math.pi) * 24) % 3
            if d > 3.9:
                return GOLD_DK
            return (LAPIS, CREAM, TURQ)[k] if d < 2.4 else (FLOOR_C if k != 1 else GOLD_DK)
        if d < 4.4:
            return INK
        if i % 8 == 0 or j % 8 == 0:
            return GROUT
        return FLOOR_A if ((i // 8) + (j // 8)) % 2 else FLOOR_C
    mb = MB()
    pixel_floor(mb, 12.0, n, f)
    return mb


# ================================================================== sand
def sand_field(mb, hfn, rect, res, base=0.02, cols=None):
    """Heightfield drift: faces only where the drift rises; colour by height band and slope."""
    x0, y0, x1, y1 = rect
    nx, ny = max(1, round((x1 - x0) / res)), max(1, round((y1 - y0) / res))
    H = {}
    for i in range(nx + 1):
        for j in range(ny + 1):
            x, y = x0 + (x1 - x0) * i / nx, y0 + (y1 - y0) * j / ny
            H[i, j] = hfn(x, y)
    lo, md, hi = cols or (SAND_DK, SAND, SAND_LT)
    for i in range(nx):
        for j in range(ny):
            hs = [H[i, j], H[i + 1, j], H[i + 1, j + 1], H[i, j + 1]]
            if max(hs) <= 0.0:
                continue
            ps = []
            for (a, b), hh in zip(((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)), hs):
                ps.append((x0 + (x1 - x0) * a / nx, y0 + (y1 - y0) * b / ny, max(base, hh + base)))
            m = sum(hs) / 4
            slope = max(hs) - min(hs)
            c = hi if m > 0.22 else (md if m > 0.07 else lo)
            if slope > res * 0.55:
                c = mul(c, 0.86)
            mb.quad(ps[0], ps[1], ps[2], ps[3], c)


def sand_0():
    mb = MB()
    sand_field(mb, lambda x, y: 0.3 * (1 - math.hypot(x / 1.45, y / 1.25)) + 0.05 * math.sin(x * 3.1) * math.cos(y * 2.3),
               (-HC, -HC, HC, HC), 0.3)
    return mb


def sand_1():
    """2 x 1 cells: a long rippled dune ridge along X."""
    mb = MB()
    sand_field(mb, lambda x, y: 0.42 * (1 - (x / 2.9) ** 2) * math.exp(-((y + 0.2 * math.sin(x)) / 0.85) ** 2) - 0.04 + 0.03 * math.sin(x * 4 + y * 6),
               (-3.0, -HC, 3.0, HC), 0.3)
    return mb


def sand_2():
    """Drift banked against a wall at the back (-Y), sloping down toward the front."""
    mb = MB()
    sand_field(mb, lambda x, y: (0.75 * max(0.0, (HC - y) / CELL) ** 1.6 * (1 - min(1.0, abs(x / 1.65)) ** 4)) - 0.03 + 0.03 * math.sin(x * 5),
               (-HC, -HC - 0.05, HC, HC), 0.3)
    return mb


# ================================================================== walls
def wall_core(mb, h=WH, col=STONE_SH):
    mb.box(-HC, -HC, -0.3, HC, HC, h, col, top=CAP, skip=("-z",))


def ashlar(mb, r, x0, x1, z0, z1, y, course=0.42, depth=0.035, cols=(STONE, STONE_MD, STONE_LT), missing=0.0):
    z = z0
    k = 0
    while z < z1 - 0.05:
        zt = min(z1, z + course)
        x = x0 - (0.45 if k % 2 else 0.0)
        while x < x1 - 0.01:
            L = r.uniform(0.8, 1.35)
            a, b = max(x, x0), min(x + L, x1)
            if b - a > 0.12:
                if missing and r.random() < missing:
                    mb.box(a + 0.02, y - 0.12, z + 0.02, b - 0.02, y, zt - 0.02, SHADOW, skip=("-y", "+y"))
                    mb.poly([(a + 0.02, y - 0.12, z + 0.02), (b - 0.02, y - 0.12, z + 0.02), (b - 0.02, y - 0.12, zt - 0.02), (a + 0.02, y - 0.12, zt - 0.02)], SHADOW)
                else:
                    mb.box(a + 0.015, y, z + 0.015, b - 0.015, y + depth, zt - 0.015, mul(r.choice(cols), 0.86), top=None,
                           sides={"+y": r.choice(cols)}, skip=("-y",))
            x += L
        z = zt
        k += 1


def cornice(mb, x0, x1, y, z0=2.95, z1=WH):
    """Top of an Egyptian wall as read from a high camera: gold torus roll, a vertical khekher frieze (stylised
    reed bundles in lapis / red / turquoise on cream), then a slim lip under the dark wall top."""
    mb.box(x0, y, z0, x1, y + 0.09, z0 + 0.09, GOLD_DK, top=GOLD, skip=("-y",))
    zf0, zf1 = z0 + 0.09, z1 - 0.1
    n = max(2, round((x1 - x0) / 0.06))
    nv = 6
    leaf = (LAPIS, RED, TURQ, RED)

    def f(i, j):
        k = i // 5
        li = i % 5
        if li == 0:
            return INK
        if j >= nv - 2 and li in (1, 4):
            return CREAM
        if j == 0:
            return CREAM
        return leaf[k % 4] if li in (2, 3) or j < nv - 2 else CREAM
    mb.panel((x0, y + 0.05, zf0), (1, 0, 0), (0, 0, 1), x1 - x0, zf1 - zf0, n, nv, f)
    mb.box(x0, y, zf0, x1, y + 0.05, zf1, STONE_SH, skip=("-y", "+y", "+z", "-z"))
    mb.box(x0, y, zf1, x1, y + 0.16, z1, STONE_DK, top=CAP, sides={"+y": GOLD_DK}, skip=("-y",))


def band(mb, x0, x1, y, z0=2.0, z1=2.36):
    mb.box(x0, y, z0, x1, y + 0.05, z0 + 0.05, GOLD_DK, top=GOLD, sides={"+y": GOLD}, skip=("-y",))
    n = max(1, round((x1 - x0) / 0.12))
    mb.panel((x0, y + 0.05, z0 + 0.05), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0 - 0.1, n, 3, lambda i, j: block_band_px(i, j, 3))
    mb.box(x0, y, z1 - 0.05, x1, y + 0.05, z1, GOLD_DK, top=GOLD, sides={"+y": GOLD}, skip=("-y",))


def glyph_panel(mb, r, x0, x1, z0, z1, y, ncol=4, rows=2):
    px = 0.075
    nu, nv = round((x1 - x0) / px), round((z1 - z0) / px)
    cw = nu // ncol
    pick = [[r.choice(GLYPH_NAMES) for _ in range(rows)] for _ in range(ncol)]
    inks = [[r.choice((INK, INK, RED_DK, LAPIS_DK, GOLD_DK)) for _ in range(rows)] for _ in range(ncol)]
    rh = nv // rows

    def f(i, j):
        c = i // cw
        if c >= ncol:
            return PLASTER
        li = i - c * cw
        if li == 0:
            return LAPIS
        if j == 0 or j == nv - 1:
            return LAPIS
        rr = min(rows - 1, j // rh)
        lj = j - rr * rh
        if lj == 0 and rr > 0:
            return GOLD_DK
        gi, gj = li - (cw - 6) // 2, lj - (rh - 7) // 2
        if glyph_px(pick[c][rr], gi, gj):
            return inks[c][rr]
        return PLASTER
    mb.panel((x0, y, z0), (1, 0, 0), (0, 0, 1), x1 - x0, z1 - z0, nu, nv, f)


def face_ashlar(mb, r, x0, x1, style=0):
    y = HC
    mb.box(x0, y, -0.3, x1, y + 0.08, 0.4, STONE_DK, top=STONE_MD, skip=("-y",))          # plinth
    if style == 1:
        ashlar(mb, r, x0, x0 + 0.18, 0.4, 2.0, y)
        ashlar(mb, r, x1 - 0.18, x1, 0.4, 2.0, y)
        mb.box(x0 + 0.18, y, 0.4, x1 - 0.18, y + 0.02, 2.0, PLASTER, skip=("-y", "+y"))
        glyph_panel(mb, r, x0 + 0.18, x1 - 0.18, 0.45, 1.95, y + 0.02)
    elif style == 2:
        ashlar(mb, r, x0, x1, 0.4, 2.0, y, missing=0.18)
    else:
        ashlar(mb, r, x0, x1, 0.4, 2.0, y)
    band(mb, x0, x1, y)
    ashlar(mb, r, x0, x1, 2.36, 2.95, y, course=0.3, cols=(STONE_MD, STONE, STONE_DK))
    cornice(mb, x0, x1, y)


def false_door(mb, r):
    """wall_3 centre: the stepped tomb false door, red and gold, recessed."""
    y = HC
    ashlar(mb, r, -HC, -0.8, 0.4, 2.0, y)
    ashlar(mb, r, 0.8, HC, 0.4, 2.0, y)
    mb.box(-HC, y, -0.3, HC, y + 0.08, 0.4, STONE_DK, top=STONE_MD, skip=("-y",))
    steps = [(0.8, 2.55, 0.12, STONE_LT), (0.62, 2.3, 0.06, RED), (0.45, 2.1, 0.0, STONE_MD)]
    for hw, top, d, c in steps:
        mb.box(-hw, y, 0.4, hw, y + d + 0.02, top, mul(c, 0.85), sides={"+y": c}, skip=("-y",))
    mb.box(-0.3, y - 0.25, 0.4, 0.3, y + 0.02, 1.85, SHADOW, skip=("+y", "-y", "-z"))
    mb.poly([(-0.3, y - 0.25, 0.4), (0.3, y - 0.25, 0.4), (0.3, y - 0.25, 1.85), (-0.3, y - 0.25, 1.85)], VOID)
    mb.box(-0.62, y + 0.06, 1.9, 0.62, y + 0.16, 2.3, GOLD_DK, sides={"+y": GOLD}, skip=("-y",))
    mb.panel((-0.5, y + 0.161, 1.95), (1, 0, 0), (0, 0, 1), 1.0, 0.3, 13, 4, lambda i, j: winged_sun(i, j, 13, 4) or GOLD)
    band(mb, -HC, -0.8, y)
    band(mb, 0.8, HC, y)
    ashlar(mb, r, -HC, -0.8, 2.36, 2.95, y, course=0.3, cols=(STONE_MD, STONE, STONE_DK))
    ashlar(mb, r, 0.8, HC, 2.36, 2.95, y, course=0.3, cols=(STONE_MD, STONE, STONE_DK))
    ashlar(mb, r, -0.8, 0.8, 2.55, 2.95, y, course=0.4, cols=(STONE_MD, STONE, STONE_DK))
    cornice(mb, -HC, HC, y)


def corner_post(mb, sx, sy):
    """Vertical torus roll on a convex wall corner (+x/+y quadrant scaled by sx, sy = +-1)."""
    x0, x1 = sorted((sx * HC, sx * (HC + 0.3)))
    y0, y1 = sorted((sy * HC, sy * (HC + 0.3)))
    mb.box(x0, y0, -0.3, x1, y1, 2.95, STONE_MD, top=CAP)
    for z in (0.4, 2.0, 2.31, 2.9):
        mb.box(x0 - 0.01, y0 - 0.01, z, x1 + 0.01, y1 + 0.01, z + 0.05, GOLD, skip=("-z",))
    mb.box(x0, y0, 2.95, x1, y1, WH, STONE_DK, top=CAP)


SIDES = {"+y": 0.0, "+x": -math.pi / 2, "-y": math.pi, "-x": math.pi / 2}
DIRV = {"+y": (0, 1), "+x": (1, 0), "-y": (0, -1), "-x": (-1, 0)}


def wall_piece(pid, faces, style=0):
    r = rng(pid)
    mb = MB()
    wall_core(mb)
    for s in faces:
        f = MB()
        if style == 3 and s == "+y":
            false_door(f, r)
        else:
            face_ashlar(f, r, -HC, HC, style if s == "+y" else 0)
        mb.merge(f, SIDES[s])
    for a in faces:
        for b in faces:
            da, db = DIRV[a], DIRV[b]
            if da[0] * db[0] + da[1] * db[1] == 0 and a < b:
                corner_post(mb, da[0] + db[0], da[1] + db[1])
    return mb


def wall_low(pid, sand=False):
    r = rng(pid)
    mb = MB()
    mb.box(-HC, -HC, -0.3, HC, HC, 1.0, STONE_SH, top=CAP, skip=("-z",))
    for s, ang in SIDES.items():
        f = MB()
        f.box(-HC, HC, -0.3, HC, HC + 0.06, 0.25, STONE_DK, top=STONE_MD, skip=("-y",))
        ashlar(f, r, -HC, HC, 0.25, 0.82, HC, course=0.29)
        f.box(-HC, HC, 0.82, HC, HC + 0.04, 0.86, GOLD_DK, top=GOLD, sides={"+y": GOLD}, skip=("-y",))
        f.panel((-HC, HC + 0.04, 0.86), (1, 0, 0), (0, 0, 1), CELL, 0.12, 25, 1, lambda i, j: BLOCK_BAND[i % 8] if i % 2 == 0 else CREAM)
        f.box(-HC, HC, 0.98, HC, HC + 0.04, 1.0, GOLD_DK, top=GOLD, skip=("-y",))
        mb.merge(f, ang)
    if sand:
        mb.box(-HC - 0.05, -HC - 0.05, 1.0, 0.4, HC + 0.05, 1.12, STONE_DK, top=STONE_MD)
        for _ in range(4):
            x, y = r.uniform(0.6, 1.3), r.uniform(-1.3, 1.3)
            s = r.uniform(0.25, 0.45)
            mb.cbox(x, y, 1.0, s, s * 0.8, s * 0.6, vary(STONE_LT, r), rot=r.uniform(0, 3))
        sand_field(mb, lambda x, y: 0.3 * (1 - math.hypot((x - 1.0) / 1.4, y / 1.6)), (-HC, -HC, HC, HC), 0.3, base=1.0)
    else:
        mb.box(-HC - 0.06, -HC - 0.06, 1.0, HC + 0.06, HC + 0.06, LH, STONE_DK, top=STONE_MD)
        mb.box(-HC + 0.25, -HC + 0.25, LH, HC - 0.25, HC - 0.25, LH + 0.02, STONE_SH, top=mul(STONE_DK, 0.9))
    return mb


def wall_cap():
    mb = MB()
    wall_core(mb, col=STONE_DK)
    return mb


# ================================================================== doorways and gates
def pylon(mb, r, cx, h, lintel):
    bx, by = 0.45, 1.7
    t = 0.86
    mb.frustum(cx, 0, 0, h, bx, by, bx * t, by * 0.95, STONE, top=CAP)
    for sx in (-1, 1):
        for sy in (-1, 1):
            x = cx + sx * bx * 0.93
            y = sy * by * 0.97
            mb.box(x - 0.06, y - 0.06, 0, x + 0.06, y + 0.06, h - 0.25, GOLD_DK, top=GOLD)
    mb.box(cx - bx - 0.05, -by - 0.05, 0, cx + bx + 0.05, by + 0.05, 0.3, STONE_DK, top=STONE_MD)
    if not lintel:
        mb.box(cx - bx * t - 0.08, -by * 0.95 - 0.08, h, cx + bx * t + 0.08, by * 0.95 + 0.08, h + 0.15, GOLD_DK, top=GOLD)


_GC = {}


def glyph_col(i, j, r):
    """8 x 24 px glyph column: 3 glyphs on plaster, lapis frame."""
    if i == 0 or i == 7 or j == 0 or j == 23:
        return LAPIS
    k = (j - 1) // 7
    key = (id(r), k)
    if key not in _GC:
        _GC[key] = r.choice(GLYPH_NAMES)
    if glyph_px(_GC[key], i - 1, (j - 1) % 7 + 0):
        return INK if k != 1 else RED_DK
    return PLASTER


def arch(pid, w, lintel=True):
    r = rng(pid)
    mb = MB()
    h = 3.9 if lintel else 1.8
    for sx in (-1, 1):
        pylon(mb, r, sx * w / 2, h, lintel)
    # glyph columns on the pylon faces toward +Y and -Y
    for sx in (-1, 1):
        cx = sx * w / 2
        mb.panel((cx - 0.26, 1.62 + 0.03, 0.5), (1, 0, 0), (0, 0, 1), 0.52, min(2.6, h - 0.8), 7, 24 if lintel else 12,
                 lambda i, j: glyph_col(i, j % 24, r))
        mb.panel((cx + 0.26, -1.62 - 0.03, 0.5), (-1, 0, 0), (0, 0, 1), 0.52, min(2.6, h - 0.8), 7, 24 if lintel else 12,
                 lambda i, j: glyph_col(i, j % 24, r))
    if lintel:
        x0, x1 = -w / 2 - 0.5, w / 2 + 0.5
        mb.box(x0, -0.75, 3.35, x1, 0.75, 3.95, STONE_DK, top=CAP)
        for sgn in (1, -1):
            y = sgn * 0.75
            u = (1, 0, 0) if sgn > 0 else (-1, 0, 0)
            o = (x0, y, 3.4) if sgn > 0 else (x1, y, 3.4)
            nu = 34
            mb.panel(o, u, (0, 0, 1), x1 - x0, 0.5, nu, 6, lambda i, j: winged_sun(i, j, nu, 6) or STONE_MD)
        mb.box(x0 - 0.05, -0.85, 3.95, x1 + 0.05, 0.85, 4.05, GOLD_DK, top=GOLD_DK)
    col = [(sx * w / 2 - 0.5, -1.75, 0, sx * w / 2 + 0.5, 1.75, h) for sx in (-1, 1)]
    return mb, col


def gate_bars(w):
    mb = MB()
    W = w - 0.9
    x0, x1 = -W / 2, W / 2
    n = max(4, round(W / 0.38))
    for k in range(n + 1):
        x = x0 + W * k / n
        mb.box(x - 0.045, -0.05, 0, x + 0.045, 0.05, 2.95, GOLD_DK, top=GOLD, sides={"+y": GOLD, "-y": GOLD})
        mb.frustum(x, 0, 2.95, 3.2, 0.07, 0.07, 0.005, 0.005, GOLD, bottom=False)
    for z in (0.15, 1.1, 2.3):
        mb.box(x0 - 0.05, -0.09, z, x1 + 0.05, 0.09, z + 0.14, GOLD_DK, top=GOLD_LT, sides={"+y": GOLD, "-y": GOLD})
    for k in range(n):
        if k % 2 == 0:
            x = x0 + W * (k + 0.5) / n
            mb.cbox(x, 0, 1.55, 0.16, 0.12, 0.16, LAPIS, top=TURQ, rot=math.pi / 4, pivot=(x, 0))
    return mb


def gate_slab(w):
    mb = MB()
    W = w - 0.9
    mb.box(-W / 2, -0.25, 0, W / 2, 0.25, 3.4, STONE_DK, top=CAP)
    for sgn in (1, -1):
        y = sgn * 0.251
        u = (1, 0, 0) if sgn > 0 else (-1, 0, 0)
        o = (-W / 2 + 0.2, y, 0.2) if sgn > 0 else (W / 2 - 0.2, y, 0.2)
        nu, nv = 40, 22
        Wp = W - 0.4

        def f(i, j, nu=nu, nv=nv):
            if i < 1 or i >= nu - 1 or j < 1 or j >= nv - 1:
                return GOLD
            gi, gj = int((i - nu / 2 + 6) / 2 * 2) // 2, (j - 4) // 2
            if 0 <= gi < 6 and 0 <= gj < 7 and glyph_px("eye", gi, gj):
                return GOLD_LT
            if j in (3, nv - 4):
                return block_band_px(i, 1, 3)
            return LAPIS_DK if (i // 5 + j // 5) % 2 else STONE_MD
        mb.panel(o, u, (0, 0, 1), Wp, 3.0, nu, nv, f)
    return mb


# ================================================================== pillars
def pillar_0():
    """Papyrus-bundle column with a flared capital."""
    mb = MB()
    prof = [(0.66, 0.0), (0.66, 0.22), (0.46, 0.22), (0.44, 1.2), (0.43, 2.2), (0.43, 2.3), (0.43, 2.4), (0.43, 2.5), (0.43, 2.6),
            (0.56, 2.85), (0.68, 3.08), (0.68, 3.15), (0.0, 3.15)]
    ring_cols = {3: GOLD, 4: LAPIS, 5: GOLD, 6: RED, 7: GOLD}

    def colfn(k, j, p):
        if j <= 1:
            return STONE_DK
        if j in ring_cols:
            return ring_cols[j]
        if j >= 8:
            return TURQ if k % 2 == 0 else CREAM
        return STONE if k % 2 == 0 else STONE_MD
    mb.lathe(prof, 12, colfn)
    mb.cbox(0, 0, 3.15, 0.9, 0.9, 0.3, STONE_DK, top=CAP)
    return mb


def pillar_1():
    """Square glyph pillar."""
    r = rng("pillar_1")
    mb = MB()
    mb.cbox(0, 0, 0, 1.2, 1.2, 0.25, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.25, 0.95, 0.95, 2.85, STONE)
    mb.cbox(0, 0, 3.1, 1.15, 1.15, 0.35, STONE_DK, top=CAP)
    mb.cbox(0, 0, 2.9, 1.0, 1.0, 0.2, GOLD_DK, top=GOLD)
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        f.panel((-0.3, 0.476, 0.45), (1, 0, 0), (0, 0, 1), 0.6, 2.3, 8, 24, lambda i, j: glyph_col(i, j, r))
        mb.merge(f, ang)
    return mb


def pillar_2():
    """Broken stump and fallen drums."""
    r = rng("pillar_2")
    mb = MB()
    mb.lathe([(0.66, 0.0), (0.66, 0.22), (0.46, 0.22), (0.44, 1.0)], 12, lambda k, j, p: STONE_DK if j <= 1 else (STONE if k % 2 else STONE_MD), cap_top=False)
    ring = [(0.44 * math.cos(2 * math.pi * k / 12), 0.44 * math.sin(2 * math.pi * k / 12), 1.0 + r.uniform(0.0, 0.45)) for k in range(12)]
    for k in range(12):
        a, b = ring[k], ring[(k + 1) % 12]
        mb.quad((a[0], a[1], 1.0), (b[0], b[1], 1.0), b, a, STONE if k % 2 else STONE_MD)
    mb.poly(ring, STONE_LT)
    drum = MB()
    drum.lathe([(0.43, 0.0), (0.43, 0.8)], 12, lambda k, j, p: STONE if k % 2 else STONE_MD, cap_bot=True)
    mb.merge(rot_y90(drum).transformed(0.5, (0.3, 0.9, 0.43)))
    mb.merge(rot_y90(drum).transformed(-0.3, (-1.1, -0.6, 0.43)))
    return mb


# ================================================================== light sources
def flame(scale=1.0):
    mb = MB()
    layers = [(0.36, 0.95, FLAME_O), (0.26, 0.74, FLAME_M), (0.15, 0.48, FLAME_Y)]
    for L, (r0, h, c) in enumerate(layers):
        n = 5
        rings = []
        for j, (rr, zz, tw) in enumerate(((r0, 0.0, 0), (r0 * 0.9, h * 0.35, 0.5), (r0 * 0.45, h * 0.72, 1.0))):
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
        mb.frustum(x, y, 0.1, h, 0.08, 0.08, 0.005, 0.005, FLAME_O, flag=1)
    return mb.transformed(0, (0, 0, 0), scale)


def brazier_0():
    mb = MB()
    mb.cbox(0, 0, 0, 0.9, 0.9, 0.15, STONE_DK, top=STONE_MD)
    mb.frustum(0, 0, 0.15, 0.85, 0.26, 0.26, 0.18, 0.18, STONE, top=STONE_MD)
    mb.cbox(0, 0, 0.62, 0.42, 0.42, 0.08, GOLD_DK, top=GOLD)
    mb.lathe([(0.16, 0.85), (0.44, 0.98), (0.56, 1.2), (0.6, 1.24), (0.5, 1.24), (0.0, 1.16)], 10,
             lambda k, j, p: GOLD if j in (1, 2) else (GOLD_DK if j < 1 else (COAL if j >= 4 else GOLD_LT)))
    for k in range(10):
        a = 2 * math.pi * (k + 0.5) / 10
        if k % 2 == 0:
            mb.cbox(0.5 * math.cos(a), 0.5 * math.sin(a), 1.02, 0.07, 0.07, 0.1, LAPIS, rot=a, pivot=(0.5 * math.cos(a), 0.5 * math.sin(a)))
    return mb


def brazier_1():
    """Big tripod fire bowl (boss hall, start hall)."""
    mb = MB()
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.3
        x, y = math.cos(a), math.sin(a)
        mb.frustum(x * 0.62, y * 0.62, 0.0, 0.95, 0.08, 0.08, 0.06, 0.06, GOLD_DK, top=GOLD)
        mb.cbox(x * 0.66, y * 0.66, 0, 0.26, 0.26, 0.14, GOLD_DK, top=GOLD, rot=a, pivot=(x * 0.66, y * 0.66))
    mb.lathe([(0.2, 0.7), (0.62, 0.84), (0.86, 1.08), (0.92, 1.14), (0.8, 1.14), (0.0, 1.05)], 12,
             lambda k, j, p: (GOLD if k % 2 else GOLD_DK) if j == 1 else (LAPIS if j == 2 and k % 3 == 0 else (GOLD if j <= 2 else (GOLD_LT if j == 3 else COAL))))
    return mb


def torch_0():
    """Wall sconce: hangs on a wall face, pivot on the floor at the wall face, sticking out toward +Y."""
    mb = MB()
    mb.box(-0.14, 0.0, 1.6, 0.14, 0.07, 2.2, GOLD_DK, sides={"+y": GOLD})
    mb.box(-0.05, 0.05, 1.8, 0.05, 0.32, 1.88, GOLD_DK, top=GOLD)
    mb.lathe([(0.04, 1.9), (0.16, 2.08), (0.17, 2.12), (0.0, 2.08)], 8, lambda k, j, p: GOLD if j < 2 else COAL, cy=0.32)
    mb.frustum(0, 0.3, 1.7, 1.9, 0.03, 0.03, 0.05, 0.05, GOLD_DK)
    return mb


# ================================================================== tomb furniture
def stripes_box(mb, x0, y0, z0, x1, y1, z1, axis, step, cols, top=True):
    """A box built from slices along `axis` ('x' or 'y') cycling colours: lapis/gold sarcophagus bands."""
    if axis == "y":
        n = max(1, round((y1 - y0) / step))
        for k in range(n):
            a, b = y0 + (y1 - y0) * k / n, y0 + (y1 - y0) * (k + 1) / n
            mb.box(x0, a, z0, x1, b, z1, cols[k % len(cols)], skip=(() if k in (0, n - 1) else ("+y", "-y")) + (() if top else ("+z",)) + ("-z",))
    else:
        n = max(1, round((x1 - x0) / step))
        for k in range(n):
            a, b = x0 + (x1 - x0) * k / n, x0 + (x1 - x0) * (k + 1) / n
            mb.box(a, y0, z0, b, y1, z1, cols[k % len(cols)], skip=(() if k in (0, n - 1) else ("+x", "-x")) + (() if top else ("+z",)) + ("-z",))


def sarcophagus_gold(mb, z0=0.0):
    mb.box(-0.72, -1.35, z0, 0.72, 1.35, z0 + 0.25, STONE_DK, top=STONE_MD)
    mb.box(-0.74, -1.37, z0 + 0.25, 0.74, 1.37, z0 + 0.3, GOLD_DK, top=GOLD)
    mb.frustum(0, 0, z0 + 0.3, z0 + 0.95, 0.5, 1.2, 0.46, 1.15, LAPIS, top=GOLD)
    stripes_box(mb, -0.47, -1.12, z0 + 0.95, 0.47, 0.7, z0 + 1.12, "y", 0.16, (GOLD, LAPIS, GOLD, TURQ))
    mb.box(-0.47, 0.7, z0 + 0.95, 0.47, 1.14, z0 + 1.12, GOLD)
    # head: gold face with nemes lappets
    mb.box(-0.26, 0.72, z0 + 1.12, 0.26, 1.1, z0 + 1.42, GOLD_LT, top=GOLD)
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 0.26, sx * 0.42))
        stripes_box(mb, x0, 0.6, z0 + 0.98, x1, 1.0, z0 + 1.36, "y", 0.08, (GOLD, LAPIS))
    mb.box(-0.06, 1.1, z0 + 1.15, 0.06, 1.18, z0 + 1.3, GOLD_DK)          # beard
    # crossed arms: crook and flail
    mb.box(-0.36, 0.3, z0 + 1.12, 0.36, 0.42, z0 + 1.2, GOLD_LT)
    mb.box(-0.08, -0.1, z0 + 1.12, 0.08, 0.5, z0 + 1.18, LAPIS)


def sarcophagus_0():
    mb = MB()
    sarcophagus_gold(mb)
    return mb


def sarcophagus_1():
    """Open stone sarcophagus, lid slid aside."""
    mb = MB()
    mb.box(-0.75, -1.35, 0, 0.75, 1.35, 0.22, STONE_DK, top=STONE_MD)
    t = 0.12
    x0, y0, x1, y1, z0, z1 = -0.6, -1.2, 0.6, 1.2, 0.22, 1.0
    mb.box(x0, y0, z0, x1, y0 + t, z1, STONE, top=STONE_LT)
    mb.box(x0, y1 - t, z0, x1, y1, z1, STONE, top=STONE_LT)
    mb.box(x0, y0 + t, z0, x0 + t, y1 - t, z1, STONE, top=STONE_LT)
    mb.box(x1 - t, y0 + t, z0, x1, y1 - t, z1, STONE, top=STONE_LT)
    mb.box(x0 + t, y0 + t, z0, x1 - t, y1 - t, z0 + 0.25, SHADOW, top=VOID)
    for sx in (-1, 1):
        f = MB()
        f.panel((-1.0, 0.6005, 0.45), (1, 0, 0), (0, 0, 1), 2.0, 0.35, 26, 4, lambda i, j: (glyph_px(GLYPH_NAMES[(i // 7) % 10], i % 7, j + 1) and RED_DK) or STONE)
        mb.merge(f, -math.pi / 2 if sx > 0 else math.pi / 2)
    lid = MB()
    lid.box(-0.66, -1.3, 0, 0.66, 1.3, 0.16, STONE_MD, top=STONE_LT)
    lid.box(-0.3, 0.5, 0.16, 0.3, 1.1, 0.24, STONE, top=STONE_LT)
    mb.merge(lid, 0.35, (0.7, -0.3, 1.0))
    return mb


def statue_jackal():
    """Anubis recumbent on a gilded shrine chest, facing +Y."""
    mb = MB()
    mb.box(-0.55, -1.0, 0, 0.55, 1.0, 0.1, STONE_DK, top=STONE_MD)
    mb.box(-0.5, -0.95, 0.1, 0.5, 0.95, 0.85, GOLD_DK, sides={"+y": GOLD, "-y": GOLD})
    for sgn in (1, -1):
        f = MB()
        f.panel((-0.9, 0.501, 0.25), (1, 0, 0), (0, 0, 1), 1.8, 0.45, 18, 4, lambda i, j: (LAPIS if (i // 2 + j) % 3 else GOLD) if 0 < j < 3 else GOLD_DK)
        mb.merge(f, -math.pi / 2 if sgn > 0 else math.pi / 2)
    mb.box(-0.52, -0.97, 0.85, 0.52, 0.97, 0.92, GOLD, top=GOLD_LT)
    B, BD = BASALT, BASALT_DK
    z = 0.92
    mb.box(-0.26, -0.75, z, 0.26, 0.35, z + 0.42, BD, top=B)                       # body
    mb.box(-0.3, -0.8, z, 0.3, -0.3, z + 0.38, BD, top=B)                          # haunch
    for sx in (-1, 1):
        mb.box(sx * 0.17 - 0.07, 0.25, z, sx * 0.17 + 0.07, 0.85, z + 0.12, BD, top=B)   # forelegs
    mb.frustum(0, 0.32, z + 0.3, z + 0.82, 0.16, 0.14, 0.12, 0.1, BD, top=B)        # neck
    mb.box(-0.15, 0.22, z + 0.78, 0.15, 0.55, z + 1.04, BD, top=B)                # head
    mb.frustum(0, 0.65, z + 0.82, z + 0.97, 0.07, 0.12, 0.04, 0.06, BD, top=B)      # snout (rough)
    mb.box(-0.06, 0.52, z + 0.8, 0.06, 0.8, z + 0.95, BD, top=B)
    for sx in (-1, 1):
        mb.frustum(sx * 0.09, 0.32, z + 1.04, z + 1.36, 0.05, 0.035, 0.01, 0.01, BD)     # ears
        mb.box(sx * 0.15 - 0.01, 0.46, z + 0.9, sx * 0.15 + 0.01, 0.52, z + 0.95, GOLD_LT, flag=1)  # eyes
    mb.box(-0.18, 0.26, z + 0.6, 0.18, 0.42, z + 0.7, GOLD, top=GOLD_LT)            # collar
    mb.box(-0.04, -1.05, z, 0.04, -0.75, z + 0.06, BD, top=B)                       # tail
    return mb


def statue_sphinx():
    """Sandstone sphinx, 1 x 2 cells, facing +Y."""
    mb = MB()
    mb.box(-1.0, -2.5, 0, 1.0, 2.5, 0.5, STONE_DK, top=STONE_MD)
    f = MB()
    f.panel((-2.4, 1.001, 0.12), (1, 0, 0), (0, 0, 1), 4.8, 0.26, 48, 3, lambda i, j: block_band_px(i, j, 3))
    mb.merge(f, -math.pi / 2)
    mb.merge(f, math.pi / 2)
    L, LD = STONE_LT, STONE
    z = 0.5
    mb.frustum(0, -0.6, z, z + 1.05, 0.66, 1.5, 0.5, 1.4, LD, top=L)                 # body
    for sx in (-1, 1):
        mb.box(sx * 0.42 - 0.2, -2.1, z, sx * 0.42 + 0.2, -0.9, z + 0.75, LD, top=L)    # haunch
        mb.box(sx * 0.38 - 0.16, 0.7, z, sx * 0.38 + 0.16, 2.3, z + 0.3, LD, top=L)    # paws
    mb.frustum(0, 0.75, z, z + 1.65, 0.6, 0.45, 0.48, 0.32, LD, top=L)               # chest
    mb.box(-0.3, 0.72, z + 1.6, 0.3, 1.22, z + 2.2, L, top=L)                      # face
    # nemes: striped headcloth and lappets
    stripes_box(mb, -0.42, 0.55, z + 2.15, 0.42, 1.15, z + 2.45, "x", 0.1, (GOLD, LAPIS))
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 0.3, sx * 0.46))
        stripes_box(mb, x0, 0.75, z + 1.25, x1, 1.08, z + 2.18, "x", 0.08, (GOLD, LAPIS))
    mb.frustum(0, 0.6, z + 1.4, z + 2.3, 0.45, 0.25, 0.42, 0.12, GOLD_DK, top=GOLD)
    mb.box(-0.07, 1.18, z + 1.45, 0.07, 1.28, z + 1.75, LAPIS)                      # beard
    mb.box(-0.06, 1.2, z + 2.3, 0.06, 1.28, z + 2.5, GOLD_LT)                       # uraeus
    mb.box(-0.06, -2.5, z, 0.06, -1.6, z + 0.08, LD, top=L)                          # tail
    return mb


def obelisk_0():
    r = rng("obelisk_0")
    mb = MB()
    mb.cbox(0, 0, 0, 1.25, 1.25, 0.3, STONE_DK, top=STONE_MD)
    mb.cbox(0, 0, 0.3, 0.95, 0.95, 0.2, STONE, top=STONE_MD)
    mb.frustum(0, 0, 0.5, 3.55, 0.36, 0.36, 0.24, 0.24, STONE_MD, top=STONE, bottom=False)
    mb.frustum(0, 0, 3.55, 4.0, 0.24, 0.24, 0.004, 0.004, GOLD, bottom=False)
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        h = math.hypot(3.05, 0.12)
        v = (0, -0.12 / h, 3.05 / h)
        f.panel((-0.16, 0.365, 0.6), (1, 0, 0), v, 0.32, 2.8, 6, 40, lambda i, j: (LAPIS if i in (0, 5) else ((INK if glyph_px(GLYPH_NAMES[(j // 8) % 10], i - 0, j % 8) else STONE_LT) if j % 8 < 7 else GOLD_DK)))
        mb.merge(f, ang)
    return mb


def rubble_0():
    r = rng("rubble_0")
    mb = MB()
    for _ in range(9):
        x, y = r.uniform(-1.0, 1.0), r.uniform(-1.0, 1.0)
        s = r.uniform(0.25, 0.7)
        mb.cbox(x, y, 0, s, s * r.uniform(0.6, 1.0), s * r.uniform(0.35, 0.7), vary(r.choice((STONE, STONE_MD, STONE_LT)), r), rot=r.uniform(0, 3), pivot=(x, y))
    f = MB()
    cornice(f, -0.6, 0.6, 0.0, 0.0, 0.5)
    mb.merge(f, 0.7, (0.4, -0.5, 0))
    sand_field(mb, lambda x, y: 0.18 * (1 - math.hypot(x / 1.4, y / 1.3)), (-1.5, -1.5, 1.5, 1.5), 0.3)
    return mb


def rubble_1():
    """Fallen column: two drums and a capital chunk (2 x 1 cells)."""
    mb = MB()
    drum = MB()
    drum.lathe([(0.43, 0.0), (0.43, 1.3)], 12, lambda k, j, p: STONE if k % 2 else STONE_MD, cap_bot=True)
    mb.merge(rot_y90(drum), 0.0, (-2.4, 0.0, 0.43))
    mb.merge(rot_y90(drum), 0.25, (-0.9, 0.15, 0.43))
    cap = MB()
    cap.lathe([(0.43, 0.0), (0.56, 0.25), (0.68, 0.5), (0.0, 0.5)], 12, lambda k, j, p: TURQ if k % 2 == 0 else CREAM)
    mb.merge(rot_y90(cap), -0.3, (1.2, -0.3, 0.6))
    sand_field(mb, lambda x, y: 0.22 * (1 - math.hypot(x / 2.6, y / 1.2)), (-3.0, -1.5, 3.0, 1.5), 0.3)
    return mb


def jar(mb, x, y, s, body, band_col, lid_col=None):
    prof = [(0.12, 0), (0.2, 0.08), (0.24, 0.3), (0.2, 0.5), (0.11, 0.6), (0.13, 0.66), (0.0, 0.7)]
    prof = [(a * s, b * s) for a, b in prof]
    mb.lathe(prof, 10, lambda k, j, p: band_col if j == 2 else (lid_col if (lid_col and j >= 4) else body), cx=x, cy=y)


def urn_0():
    """Canopic jars and an amphora."""
    mb = MB()
    jar(mb, -0.35, 0.2, 1.0, CREAM, LAPIS, GOLD)
    jar(mb, 0.1, 0.35, 0.95, CREAM, RED, BASALT)
    jar(mb, 0.3, -0.15, 1.05, CREAM, TURQ, GOLD_DK)
    jar(mb, -0.25, -0.35, 1.6, CLAY, INK, CLAY_DK)
    return mb


def urn_1():
    mb = MB()
    prof = [(0.2, 0), (0.36, 0.12), (0.46, 0.45), (0.42, 0.8), (0.24, 1.0), (0.2, 1.08), (0.25, 1.12), (0.0, 1.12)]
    mb.lathe(prof, 12, lambda k, j, p: (INK if j == 2 else (LAPIS_DK if j == 3 and k % 2 == 0 else (CLAY if j < 4 else CLAY_DK))))
    return mb


# ================================================================== run furniture
def fork_plinth():
    """Branch-gate plinth: the reward sign sits on the tilted lapis plate (marker 1.6 m up)."""
    mb = MB()
    mb.cbox(0, 0, 0, 1.15, 1.15, 0.2, STONE_DK, top=STONE_MD)
    mb.frustum(0, 0, 0.2, 1.0, 0.4, 0.4, 0.32, 0.32, STONE, top=STONE_MD)
    mb.cbox(0, 0, 0.55, 0.72, 0.72, 0.1, GOLD_DK, top=GOLD)
    plate = MB()
    plate.box(-0.5, -0.35, 0, 0.5, 0.35, 0.08, GOLD_DK, top=LAPIS, sides={"+y": GOLD, "-y": GOLD, "+x": GOLD, "-x": GOLD})
    plate.box(-0.3, -0.2, 0.08, 0.3, 0.2, 0.1, TURQ, top=LAPIS_DK)
    # tilt 25 degrees toward +Y (rotate about X)
    a = math.radians(-25)
    ca, sa = math.cos(a), math.sin(a)
    for i, p in enumerate(plate.v):
        plate.v[i] = (p[0], p[1] * ca - p[2] * sa, p[1] * sa + p[2] * ca + 1.05)
    mb.merge(plate)
    return mb


def boss_dais():
    """4 x 4 cells, two low steps (walkable), the throne at the back facing +Y."""
    mb = MB()
    mb.box(-6, -6, -0.05, 6, 6, 0.2, STONE_DK, top=STONE_MD)
    mb.box(-4.5, -4.5, 0.2, 4.5, 4.5, 0.4, STONE_DK, skip=("+z",))
    n = 36

    def f(i, j):
        x, y = (i + 0.5) / 4 - 4.5, (j + 0.5) / 4 - 4.5
        d = math.hypot(x, y)
        if max(abs(x), abs(y)) > 4.25:
            return GOLD
        if 2.6 < d < 2.9:
            return GOLD
        if d < 2.6:
            a = math.atan2(y, x)
            return LAPIS if int((a + math.pi) / (2 * math.pi) * 12) % 2 else LAPIS_DK
        return FLOOR_A if (i // 6 + j // 6) % 2 else FLOOR_C
    mb.panel((-4.5, -4.5, 0.4), (1, 0, 0), (0, 1, 0), 9, 9, n, n, f)
    # throne
    y0 = -3.6
    mb.box(-1.2, y0 - 0.6, 0.4, 1.2, y0 + 0.9, 0.7, STONE_DK, top=GOLD_DK)
    mb.box(-0.85, y0 - 0.4, 0.7, 0.85, y0 + 0.75, 1.3, LAPIS, top=GOLD)
    stripes_box(mb, -0.95, y0 - 0.65, 0.7, 0.95, y0 - 0.35, 3.0, "x", 0.19, (GOLD, LAPIS, GOLD, TURQ, GOLD))
    for sx in (-1, 1):
        mb.box(sx * 0.95 - 0.15, y0 - 0.4, 0.7, sx * 0.95 + 0.15, y0 + 0.8, 1.6, GOLD_DK, top=GOLD)
        mb.box(sx * 0.95 - 0.13, y0 + 0.62, 1.6, sx * 0.95 + 0.13, y0 + 0.92, 1.85, GOLD, top=GOLD_LT)
    disc = MB()
    disc.cyl(0, 0, 0, 0.16, 0.75, 0.75, 14, GOLD_DK, top=GOLD_LT)
    disc.cyl(0, 0, 0.16, 0.2, 0.45, 0.45, 14, RED, top=RED)
    mb.merge(rot_xm90(disc), 0, (0, y0 - 0.35, 3.45))
    for sx in (-1, 1):
        mb.frustum(sx * 1.3, y0 - 0.5, 3.0, 3.6, 0.1, 0.1, 0.01, 0.01, GOLD)
    return mb


def shrine_0():
    """Boon shrine: sun stele behind an altar (choice room)."""
    mb = MB()
    mb.cbox(0, -0.9, 0, 1.6, 0.4, 0.25, STONE_DK, top=STONE_MD)
    mb.frustum(0, -0.9, 0.25, 2.5, 0.7, 0.16, 0.6, 0.12, STONE, top=CAP)
    disc = MB()
    disc.cyl(0, 0, 0, 0.1, 0.48, 0.48, 14, GOLD_DK, top=GOLD_LT)
    disc.cyl(0, 0, 0.1, 0.13, 0.26, 0.26, 14, RED, top=RED)
    mb.merge(rot_xm90(disc), 0, (0, -0.76, 1.9))
    mb.panel((-0.5, -0.76, 0.5), (1, 0, 0), (0, 0, 1), 1.0, 0.9, 13, 12, lambda i, j: glyph_col(i % 8, j * 2 % 24, rng("sh")) if 0 < i < 12 else LAPIS)
    mb.box(-0.8, 0.0, 0, 0.8, 0.9, 0.95, STONE_MD, top=STONE_LT)
    mb.box(-0.84, -0.04, 0.95, 0.84, 0.94, 1.02, GOLD_DK, top=GOLD)
    mb.box(-0.25, -0.05, 0.3, 0.25, 0.95, 1.03, CLOTH_R, top=CLOTH_R)
    jar(mb, -0.55, 0.45, 0.6, GOLD, LAPIS, GOLD_LT)
    jar(mb, 0.55, 0.45, 0.6, GOLD, LAPIS, GOLD_LT)
    return mb


def fountain_0():
    mb = MB()
    prof = [(1.65, 0), (1.65, 0.62), (1.42, 0.62), (1.42, 0.3)]
    mb.lathe(prof, 16, lambda k, j, p: STONE_MD if j == 0 else (GOLD if j == 1 else STONE_DK), cap_top=False)
    mb.lathe([(1.66, 0.38), (1.68, 0.48)], 16, lambda k, j, p: LAPIS if k % 2 else TURQ, cap_top=False)
    mb.cyl(0, 0, 0.3, 0.46, 1.43, 1.43, 16, WATER, top=WATER)
    for k in range(5):
        a = k * 1.3
        mb.cbox(0.9 * math.cos(a), 0.9 * math.sin(a), 0.46, 0.25, 0.06, 0.004, WATER_LT, rot=a + 1.0, pivot=(0.9 * math.cos(a), 0.9 * math.sin(a)), flag=2)
    mb.cyl(0, 0, 0.46, 0.95, 0.32, 0.26, 10, STONE, top=STONE_MD)
    # gold ankh
    mb.box(-0.06, -0.06, 0.95, 0.06, 0.06, 1.6, GOLD_DK, top=GOLD)
    mb.box(-0.3, -0.06, 1.45, 0.3, 0.06, 1.56, GOLD, top=GOLD_LT)
    ring = MB()
    ring.lathe([(0.17, 0.0), (0.17, 0.1), (0.1, 0.1), (0.1, 0.0)], 10, lambda k, j, p: GOLD, cap_top=False)
    mb.merge(rot_xm90(ring), 0, (0, -0.05, 1.8))
    return mb


def shop_stall_0():
    """Merchant stall, 2 x 1 cells: striped awning, counter of wares, rug."""
    r = rng("shop")
    mb = MB()

    def rug(i, j):
        if i in (0, 19) or j in (0, 9):
            return GOLD_DK
        if i in (1, 18) or j in (1, 8):
            return CREAM
        return CLOTH_R if (i + j) % 4 else LAPIS
    mb.panel((-2.5, 0.0, 0.02), (1, 0, 0), (0, 1, 0), 5.0, 1.4, 20, 10, rug)
    mb.box(-1.8, -0.9, 0, 1.8, -0.1, 0.9, WOOD_DK, sides={"+y": WOOD}, top=WOOD)
    for sx in (-1, 1):
        for y in (-1.3, 0.9):
            mb.cbox(sx * 2.3, y, 0, 0.12, 0.12, 2.75 if y < 0 else 2.35, WOOD_DK, top=WOOD)
    # sloped awning, stripes along X, high at the back (-Y)
    n = 10
    for k in range(n):
        a, b = -2.5 + 5.0 * k / n, -2.5 + 5.0 * (k + 1) / n
        c = CLOTH_R if k % 2 == 0 else CLOTH_W
        mb.quad((a, -1.45, 2.8), (b, -1.45, 2.8), (b, 1.05, 2.35), (a, 1.05, 2.35), c)
        mb.quad((a, 1.05, 2.35), (b, 1.05, 2.35), (b, -1.45, 2.8), (a, -1.45, 2.8), mul(c, 0.7))
        mb.quad((a, 1.05, 2.35), (b, 1.05, 2.35), (b, 1.05, 2.15), (a, 1.05, 2.15), c)
    for x, y in ((-2.0, 0.55), (2.1, 0.4)):
        mb.cbox(x, y, 0, 0.6, 0.6, 0.55, WOOD, top=WOOD_DK, rot=0.3, pivot=(x, y))
    return mb


def wares():
    """Small jars standing on the counter of the stall (merged into shop_stall_0)."""
    r = rng("wares")
    mb = MB()
    for x in (-1.4, -0.7, 0.0, 0.7, 1.4):
        jar(mb, x, -0.5, r.uniform(0.6, 0.9), r.choice((CLAY, CREAM, GOLD)), r.choice((LAPIS, INK, RED)))
    return mb.transformed(0, (0, 0, 0.9))


def entrance_0():
    """Arrival stair: 2 cells wide, 3 deep, rising to a dark doorway at the back (-Y)."""
    mb = MB()
    n = 8
    for k in range(n):
        y1 = 4.3 - k * 0.95
        y0 = y1 - 0.95
        z = 0.22 * (k + 1)
        mb.box(-2.4, y0, -0.05, 2.4, y1, z, STONE_DK, top=vary(STONE_MD, random.Random(k), 0.04) if k % 2 else STONE_MD, skip=("-z", "-y"))
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 2.4, sx * 2.95))
        mb.box(x0, -4.5, 0, x1, 4.4, 0.5, STONE_DK, top=STONE)
        mb.box(x0, -4.5, 0.5, x1, -0.2, 2.1, STONE, top=STONE_LT)
        mb.box(x0 - 0.02, -0.2, 0.5, x1 + 0.02, 0.0, 2.1, GOLD_DK, top=GOLD)
        mb.cbox((x0 + x1) / 2, 4.1, 0.5, 0.6, 0.6, 0.6, STONE_LT, top=GOLD)
    mb.box(-3.0, -4.5, 1.76, 3.0, -3.6, 3.95, STONE_DK, top=CAP)
    mb.box(-1.6, -3.61, 1.76, 1.6, -3.59, 3.3, VOID, skip=("-y",))
    mb.panel((-3.0, -3.59, 3.35), (1, 0, 0), (0, 0, 1), 6.0, 0.55, 34, 6, lambda i, j: winged_sun(i, j, 34, 6) or STONE_MD)
    return mb


def pit_4x4():
    """Sunken burial pit (4 x 4 cells, not walkable) with the gold sarcophagus on a pedestal in the middle."""
    mb = MB()
    S, R = 6.0, 5.5
    for ang in (0, math.pi / 2, math.pi, -math.pi / 2):
        f = MB()
        f.box(-S, R, -0.3, S, S, 0.45, STONE_DK, top=STONE_LT)
        f.box(-S, R - 0.02, 0.34, S, S + 0.02, 0.4, GOLD_DK, top=GOLD, skip=("+z", "-z"))
        for (z0, z1, c) in ((-0.3, -0.8, STONE_DK), (-0.8, -1.4, STONE_SH), (-1.4, -2.1, SHADOW)):
            f.quad((R, R, z1), (-R, R, z1), (-R, R, z0), (R, R, z0), c)
        mb.merge(f, ang)
    mb.poly([(-R, -R, -2.1), (R, -R, -2.1), (R, R, -2.1), (-R, R, -2.1)], VOID)
    for sx in (-1, 1):
        for sy in (-1, 1):
            mb.cbox(sx * 5.75, sy * 5.75, 0.45, 0.62, 0.62, 0.5, STONE, top=GOLD)
    mb.box(-1.0, -1.7, -2.1, 1.0, 1.7, 0.15, STONE_SH, top=STONE_MD, skip=("-z",))
    mb.box(-1.02, -1.72, -0.3, 1.02, 1.72, -0.2, GOLD_DK, top=GOLD, skip=("+z", "-z"))
    sarcophagus_gold(mb, 0.15)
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
    register("wall_low_1", wall_low("wall_low_1", sand=True), "wall_low")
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
    register("flame_0", flame(1.0), "glow", glow=True)
    register("flame_1", flame(0.5), "glow", glow=True)
    register("brazier_0", brazier_0(), "light", col=[(-0.45, -0.45, 0, 0.45, 0.45, 1.3)],
             lights=[(0, 0, 1.9, 30, (1.0, 0.6, 0.3), 1.6)], children=[("flame_0", (0, 0, 1.18), 1.0)])
    register("brazier_1", brazier_1(), "light", col=[(-0.8, -0.8, 0, 0.8, 0.8, 1.2)],
             lights=[(0, 0, 2.2, 40, (1.0, 0.6, 0.3), 2.0)], children=[("flame_0", (0, 0, 1.08), 1.6)])
    register("torch_0", torch_0(), "light", lights=[(0, 0.6, 2.5, 24, (1.0, 0.6, 0.3), 1.3)],
             children=[("flame_1", (0, 0.32, 2.08), 1.0)], note="pivot on the floor at a wall face")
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
    register("pit_4x4", pit_4x4(), "prop", cells=(4, 4), col=[(-6.0, -6.0, 0, 6.0, 6.0, 2.0)])
    return PIECES, META


if __name__ == "__main__":
    build_all()
    tot = 0
    for k, m in META.items():
        print(f"{k:16s} {m['tris']:6d}")
        tot += m["tris"]
    print("total", tot)
