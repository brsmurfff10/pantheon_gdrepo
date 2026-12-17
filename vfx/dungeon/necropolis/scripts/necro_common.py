"""Shared helpers for the Sunscorched Necropolis dungeon kit: palette, a tiny face-coloured mesh builder and
the toon bake. Pure Python (no bpy) except `to_blender_mesh`, so the layout code can import it anywhere.

Roblox has no custom shaders, so the toon look is baked into per-face colours (hard bands, never gradients):
  * every face carries a base colour (sRGB 0-255) and is shaded by a band picked from its normal only
    (top / side / underside), so a piece looks the same at any yaw; Roblox's own lighting adds the direction;
  * walls and pillars step darker above `fade` heights (the tomb dark swallowing the wall tops);
  * glowing faces (flames) skip the bands.
Colours are stored LINEAR in Blender (FLOAT_COLOR, corner domain, attribute "Col"); dungeon_to_roblox.py
re-encodes them to sRGB exactly like toon_to_roblox.write_glb does.

Units: Blender metres, ONE CELL = 3 m (= 9 studs). +Y is a piece's front (= -Z in Roblox), ground at z = 0.
"""
import math
import random

CELL = 3.0
HC = CELL / 2

# ------------------------------------------------------------------ palette (sRGB 0-255, moderate values)
SAND = (150, 118, 78)
SAND_DK = (128, 98, 62)
SAND_LT = (164, 130, 86)
SAND_SH = (108, 80, 50)
STONE = (176, 136, 86)        # sandstone (RealmBuilder SANDSTONE)
STONE_MD = (156, 118, 74)
STONE_LT = (184, 146, 96)
STONE_DK = (118, 84, 50)
STONE_SH = (84, 58, 36)
FLOOR_A = (132, 104, 72)
FLOOR_B = (122, 95, 65)
FLOOR_C = (142, 112, 78)
FLOOR_D = (112, 86, 58)
GROUT = (62, 44, 32)
PLASTER = (172, 142, 100)
GOLD = (214, 162, 52)
GOLD_DK = (150, 104, 30)
GOLD_LT = (232, 190, 92)
LAPIS = (38, 72, 168)
LAPIS_DK = (24, 44, 112)
TURQ = (36, 132, 128)
RED = (150, 56, 36)
RED_DK = (104, 36, 26)
GLYPH = (60, 40, 26)
INK = (30, 22, 20)
BASALT = (56, 52, 62)
BASALT_DK = (36, 32, 42)
CLAY = (160, 92, 52)
CLAY_DK = (112, 60, 34)
CREAM = (176, 152, 112)
CLOTH_R = (150, 46, 40)
CLOTH_W = (180, 160, 120)
WOOD = (110, 74, 44)
WOOD_DK = (78, 50, 30)
WATER = (44, 110, 160)
WATER_LT = (90, 160, 200)
SHADOW = (40, 28, 26)
VOID = (20, 14, 14)
FLAME_O = (255, 112, 28)
FLAME_M = (255, 164, 54)
FLAME_Y = (255, 222, 130)
COAL = (60, 30, 20)

FIRE_LIGHT = (1.0, 0.6, 0.3)   # Roblox PointLight colour for braziers / torches


def srgb_to_lin(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def mul(col, k):
    return tuple(max(0, min(255, v * k)) for v in col)


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def vary(col, rnd, amt=0.06):
    """A per-face hard tint step (one of three), for stones and blocks."""
    return mul(col, 1.0 + rnd.choice((-amt, 0.0, amt)))


# ------------------------------------------------------------------ vector helpers
def v_add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def v_sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_mul(a, k):
    return (a[0] * k, a[1] * k, a[2] * k)


def v_cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def v_norm(a):
    l = math.sqrt(a[0] ** 2 + a[1] ** 2 + a[2] ** 2) or 1.0
    return (a[0] / l, a[1] / l, a[2] / l)


def rot_z(p, ang):
    c, s = math.cos(ang), math.sin(ang)
    return (p[0] * c - p[1] * s, p[0] * s + p[1] * c, p[2])


def newell(pts):
    n = [0.0, 0.0, 0.0]
    for i in range(len(pts)):
        a, b = pts[i], pts[(i + 1) % len(pts)]
        n[0] += (a[1] - b[1]) * (a[2] + b[2])
        n[1] += (a[2] - b[2]) * (a[0] + b[0])
        n[2] += (a[0] - b[0]) * (a[1] + b[1])
    return v_norm(n)


# ------------------------------------------------------------------ mesh builder
class MB:
    """Polygons with a base colour each. `flag`: 0 = toon-banded, 1 = glow (no bands), 2 = no fade."""

    def __init__(self):
        self.v = []
        self.f = []
        self.col = []
        self.flag = []

    # ---------------------------------------------------------- primitives
    def poly(self, pts, col, flag=0):
        i0 = len(self.v)
        self.v.extend(tuple(float(x) for x in p) for p in pts)
        self.f.append(tuple(range(i0, i0 + len(pts))))
        self.col.append(tuple(col))
        self.flag.append(flag)

    def quad(self, a, b, c, d, col, flag=0):
        self.poly((a, b, c, d), col, flag)

    def box(self, x0, y0, z0, x1, y1, z1, col, top=None, bottom=None, sides=None, skip=(), flag=0, rot=0.0, pivot=(0, 0)):
        """Axis box (optionally turned `rot` radians about z through `pivot`). Faces: +z,-z,+x,-x,+y,-y.
        `sides` may be a dict {'+x': col, ...}; `skip` names faces to leave out."""
        P = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        if rot:
            P = [v_add(rot_z((p[0] - pivot[0], p[1] - pivot[1], p[2]), rot), (pivot[0], pivot[1], 0)) for p in P]
        sd = sides or {}
        faces = {"+z": (4, 5, 6, 7), "-z": (0, 3, 2, 1), "+x": (1, 2, 6, 5), "-x": (0, 4, 7, 3), "+y": (2, 3, 7, 6), "-y": (0, 1, 5, 4)}
        for k, idx in faces.items():
            if k in skip:
                continue
            c = col
            if k == "+z" and top is not None:
                c = top
            elif k == "-z" and bottom is not None:
                c = bottom
            elif k in sd:
                c = sd[k]
            self.poly([P[i] for i in idx], c, flag)

    def cbox(self, cx, cy, z0, sx, sy, h, col, **kw):
        self.box(cx - sx / 2, cy - sy / 2, z0, cx + sx / 2, cy + sy / 2, z0 + h, col, **kw)

    def frustum(self, cx, cy, z0, z1, bx, by, tx, ty, col, top=None, bottom=True, flag=0):
        """Square/rect frustum (battered pylon, obelisk shaft): base half sizes bx,by -> top tx,ty."""
        B = [(cx - bx, cy - by, z0), (cx + bx, cy - by, z0), (cx + bx, cy + by, z0), (cx - bx, cy + by, z0)]
        T = [(cx - tx, cy - ty, z1), (cx + tx, cy - ty, z1), (cx + tx, cy + ty, z1), (cx - tx, cy + ty, z1)]
        for i in range(4):
            j = (i + 1) % 4
            self.quad(B[i], B[j], T[j], T[i], col, flag)
        self.poly(T, top if top is not None else col, flag)
        if bottom:
            self.poly(B[::-1], col, flag)

    def lathe(self, prof, n, colfn, cx=0.0, cy=0.0, phase=0.0, cap_top=True, cap_bot=False, flag=0):
        """Revolve profile [(r, z), ...] (bottom to top). colfn(seg_index, ring_index, (r,z)) -> colour."""
        rings = []
        for (r, z) in prof:
            rings.append([(cx + r * math.cos(phase + 2 * math.pi * k / n), cy + r * math.sin(phase + 2 * math.pi * k / n), z) for k in range(n)])
        for j in range(len(prof) - 1):
            for k in range(n):
                k2 = (k + 1) % n
                a, b, c, d = rings[j][k], rings[j][k2], rings[j + 1][k2], rings[j + 1][k]
                if prof[j][0] < 1e-4 and prof[j + 1][0] < 1e-4:
                    continue
                if prof[j][0] < 1e-4:
                    self.poly((a, c, d), colfn(k, j, prof[j]), flag)
                elif prof[j + 1][0] < 1e-4:
                    self.poly((a, b, c), colfn(k, j, prof[j]), flag)
                else:
                    self.quad(a, b, c, d, colfn(k, j, prof[j]), flag)
        if cap_top and prof[-1][0] > 1e-4:
            self.poly(rings[-1], colfn(0, len(prof) - 1, prof[-1]), flag)
        if cap_bot and prof[0][0] > 1e-4:
            self.poly(rings[0][::-1], colfn(0, 0, prof[0]), flag)

    def cyl(self, cx, cy, z0, z1, r0, r1, n, col, top=None, phase=0.0, flag=0, bot=False):
        self.lathe([(r0, z0), (r1, z1)], n, lambda k, j, p: col if j == 0 else (top or col), cx, cy, phase, True, bot, flag)

    def panel(self, origin, u, v, w, h, nu, nv, colfn, flag=0, skip=None):
        """Pixel panel on the plane origin + s*u*w + t*v*h (u, v unit vectors; u x v is the facing). Each row is
        run-length merged so same-coloured neighbours share a quad. colfn(i, j) -> colour (j = row from bottom).
        `skip(col)` -> True drops that run (leave a hole for a background drawn elsewhere)."""
        du, dv = w / nu, h / nv
        for j in range(nv):
            i = 0
            while i < nu:
                c = colfn(i, j)
                k = i + 1
                while k < nu and colfn(k, j) == c:
                    k += 1
                if c is not None and not (skip and skip(c)):
                    p0 = v_add(origin, v_add(v_mul(u, i * du), v_mul(v, j * dv)))
                    p1 = v_add(origin, v_add(v_mul(u, k * du), v_mul(v, j * dv)))
                    p2 = v_add(p1, v_mul(v, dv))
                    p3 = v_add(p0, v_mul(v, dv))
                    self.quad(p0, p1, p2, p3, c, flag)
                i = k

    # ---------------------------------------------------------- whole-mesh ops
    def merge(self, other, rot=0.0, off=(0, 0, 0), scale=1.0):
        i0 = len(self.v)
        for p in other.v:
            q = rot_z((p[0] * scale, p[1] * scale, p[2] * scale), rot) if rot else (p[0] * scale, p[1] * scale, p[2] * scale)
            self.v.append(v_add(q, off))
        for f in other.f:
            self.f.append(tuple(i + i0 for i in f))
        self.col.extend(other.col)
        self.flag.extend(other.flag)

    def transformed(self, rot=0.0, off=(0, 0, 0), scale=1.0):
        m = MB()
        m.merge(self, rot, off, scale)
        return m

    def tris(self):
        return sum(len(f) - 2 for f in self.f)

    def bounds(self):
        xs = [p[0] for p in self.v]
        ys = [p[1] for p in self.v]
        zs = [p[2] for p in self.v]
        return (min(xs), min(ys), min(zs)), (max(xs), max(ys), max(zs))


# ------------------------------------------------------------------ toon bake
def band_for(n):
    if n[2] > 0.6:
        return 1.0
    if n[2] < -0.6:
        return 0.42
    if n[2] > 0.25:
        return 0.93
    return 0.8


def shade(mb, fade=None):
    """Final per-face colour, linear floats. `fade` = [(z, k), ...] ascending: faces whose centre is above z are
    multiplied by k (steps, not a ramp) and pulled toward the tomb shadow."""
    out = []
    for f, c, fl in zip(mb.f, mb.col, mb.flag):
        pts = [mb.v[i] for i in f]
        if fl == 1:
            col = c
        else:
            n = newell(pts)
            col = mul(c, band_for(n))
            if fade and fl != 2:
                zc = sum(p[2] for p in pts) / len(pts)
                for z, k in fade:
                    if zc > z:
                        col = mix(mul(col, k), SHADOW, (1 - k) * 0.35)
        out.append(tuple(srgb_to_lin(x) for x in col))
    return out


# ------------------------------------------------------------------ glyph bitmaps (6 x 7, row 0 = top)
GLYPHS = {
    "ankh": ["..##..", ".#..#.", ".#..#.", "..##..", "######", "..##..", "..##.."],
    "eye": ["......", ".####.", "#.##.#", ".####.", "...#..", "..#.#.", ".#...#"],
    "bird": ["..##..", ".###..", "..##..", ".####.", "#####.", "..#.#.", "..#.#."],
    "reed": ["..#...", ".###..", "..#...", "..#...", "..#.#.", "..###.", "..#..."],
    "water": ["......", "#.#.#.", ".#.#.#", "......", "#.#.#.", ".#.#.#", "......"],
    "snake": ["...##.", "...#..", "..##..", ".##...", ".#....", ".####.", "......"],
    "scarab": ["#....#", ".####.", "######", ".####.", "######", ".####.", "#....#"],
    "sun": ["......", "..##..", ".####.", ".####.", "..##..", "......", "######"],
    "djed": ["######", ".#..#.", "######", ".#..#.", "######", "..##..", "..##.."],
    "feather": ["...#..", "..##..", "..##..", ".###..", ".###..", "..#...", "..#..."],
}
GLYPH_NAMES = sorted(GLYPHS)


def glyph_px(name, i, j, w=6, h=7):
    """Pixel (i, j) of a glyph, j counted from the BOTTOM."""
    rows = GLYPHS[name]
    jj = h - 1 - j
    if 0 <= jj < h and 0 <= i < w:
        return rows[jj][i] == "#"
    return False


# ------------------------------------------------------------------ blender
def to_blender_mesh(name, mb, fade=None):
    import bpy
    me = bpy.data.meshes.new(name)
    me.from_pydata(mb.v, [], mb.f)
    me.update()
    cols = shade(mb, fade)
    attr = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
    data = []
    for poly in me.polygons:
        c = cols[poly.index]
        for _ in poly.loop_indices:
            data.extend((c[0], c[1], c[2], 1.0))
    attr.data.foreach_set("color", data)
    me.color_attributes.active_color = attr
    for p in me.polygons:
        p.use_smooth = False
    return me
