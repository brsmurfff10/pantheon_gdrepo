"""Flora kit helpers: a tiny vertex-coloured mesh builder (MB) plus the Myth foliage helpers ported to it.

Ported (copied + edited) from the Myth kits, see scripts/ref/: trees_toon (catmull, tube, taper, limb, roots),
trees2_toon (grow, leaf_card, card_shell), rocks_toon (fib_dirs, hull_bm, split_hull), grass_toon (blade, tuft).
Differences for Roblox: no materials or textures, every face carries its own colour (sRGB 0-255 here, stored LINEAR
in the "Col" corner attribute, flora_to_roblox.py re-encodes to sRGB), cel bands are baked per face, leaves are
opaque one-sided leaf-shaped polygons (5-8 verts) facing up/outward (the game camera looks down at ~57 deg), blades
and fronds are two-sided by duplication, and the ink outline is an inverted hull merged into the asset mesh.
"""
import math
import random

import bmesh
from mathutils import Euler, Vector
from mathutils import noise as mnoise

TAU = math.tau
SUN = Vector((0.38, -0.32, 0.87)).normalized()          # to the sun (front-right, high: the game's daylight)
SUNH = Vector((SUN.x, SUN.y, 0)).normalized()
UP = Vector((0, 0, 1))
INK = (24, 20, 26)


def V3(x, y, z):
    return Vector((x, y, z))


def ru(a, b):
    return random.uniform(a, b)


def lin(c):
    out = []
    for x in c[:3]:
        x = max(0.0, min(1.0, x / 255.0))
        out.append(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4)
    return tuple(out)


def tint(c, k):
    return tuple(max(0.0, min(255.0, x * k)) for x in c)


def mixc(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def jitter(c, amt=0.06):
    k = ru(1 - amt, 1 + amt)
    return (min(255, c[0] * k * ru(0.97, 1.03)), min(255, c[1] * k * ru(0.97, 1.03)), min(255, c[2] * k * ru(0.97, 1.03)))


def newell(pts):
    n = Vector((0, 0, 0))
    m = len(pts)
    for i in range(m):
        a, b = pts[i], pts[(i + 1) % m]
        n.x += (a.y - b.y) * (a.z + b.z)
        n.y += (a.z - b.z) * (a.x + b.x)
        n.z += (a.x - b.x) * (a.y + b.y)
    return n


def basis(d):
    ref = V3(0, 0, 1) if abs(d.z) < 0.9 else V3(1, 0, 0)
    a = d.cross(ref).normalized()
    return a, d.cross(a)


# ================================================================== mesh builder
class MB:
    """Vertices + faces; per face a colour: an sRGB tuple, a list of per-corner tuples, or a callable(pts, n) -> rgb
    resolved by resolve() (used for the sun bands on bark and stone)."""

    def __init__(self):
        self.v, self.f, self.c = [], [], []

    def addv(self, p):
        self.v.append(Vector(p))
        return len(self.v) - 1

    def addf(self, ids, col):
        self.f.append(tuple(ids))
        self.c.append(col)

    def poly(self, pts, col, facing=None):
        """Polygon from points; facing (vector): flip the winding so the face normal points that way."""
        pts = [Vector(p) for p in pts]
        if facing is not None and newell(pts).dot(facing) < 0:
            pts.reverse()
            if isinstance(col, list):
                col = list(reversed(col))
        base = len(self.v)
        self.v.extend(pts)
        self.f.append(tuple(range(base, base + len(pts))))
        self.c.append(col)

    def poly2(self, pts, col, back=None):
        """Two-sided polygon: the face plus a reversed duplicate (Roblox culls back faces)."""
        self.poly(pts, col)
        bc = back if back is not None else (([tint(x, 0.82) for x in col]) if isinstance(col, list) else
                                             (tint(col, 0.82) if isinstance(col, tuple) else col))
        self.poly(list(reversed(pts)), list(reversed(bc)) if isinstance(bc, list) else bc)

    def extend(self, o):
        b = len(self.v)
        self.v.extend(o.v)
        self.f.extend(tuple(i + b for i in f) for f in o.f)
        self.c.extend(o.c)

    def tris(self):
        return sum(len(f) - 2 for f in self.f)

    def scale(self, k):
        for v in self.v:
            v *= k

    def resolve(self):
        """Per-face colour lists (one per corner, sRGB) with callables evaluated on the final geometry."""
        out = []
        for f, c in zip(self.f, self.c):
            if callable(c):
                pts = [self.v[i] for i in f]
                n = newell(pts)
                n = n.normalized() if n.length > 1e-12 else Vector((0, 0, 1))
                c = c(pts, n)
            if isinstance(c, list):
                out.append(c)
            else:
                out.append([c] * len(f))
        return out


def ink_hull(mb, t):
    """Inverted hull: vertices pushed out along area-weighted normals, winding flipped, near-black."""
    vn = [Vector((0, 0, 0)) for _ in mb.v]
    for f in mb.f:
        n = newell([mb.v[i] for i in f])
        for i in f:
            vn[i] += n
    out = MB()
    for i, p in enumerate(mb.v):
        out.v.append(p + vn[i].normalized() * t if vn[i].length > 1e-12 else p.copy())
    for f in mb.f:
        out.f.append(tuple(reversed(f)))
        out.c.append(INK)
    return out


# ================================================================== cel bands
def banded(pal, jit=0.08, bias=0.0, stops=(0.3, 0.55, 0.8)):
    """Sun bands: tone = dot(n, sun) banded into 4 palette steps (+ a little per-face jitter)."""
    def f(pts, n):
        t = n.dot(SUN) * 0.5 + 0.45 + bias + ru(-jit, jit)
        return pal[0 if t < stops[0] else 1 if t < stops[1] else 2 if t < stops[2] else 3]
    return f


def band_idx(t, stops=(0.3, 0.55, 0.8)):
    return 0 if t < stops[0] else 1 if t < stops[1] else 2 if t < stops[2] else 3


# ================================================================== curves / tubes (trees_toon)
def catmull(pts, n=4):
    if n <= 1 or len(pts) < 3:
        return [p.copy() for p in pts]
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


def taper(n, r0, r1, power=1.0):
    return [r0 + (r1 - r0) * (i / (n - 1)) ** power for i in range(n)]


def tube(mb, pts, radii, sides, wob=0.0, colf=None, cap=True, wf=1.4):
    """Swept polygon along a polyline (parallel-transport frames), outward winding; cap = point at the tip."""
    t = (pts[1] - pts[0]).normalized()
    ref = V3(0, 0, 1) if abs(t.z) < 0.9 else V3(1, 0, 0)
    nrm = t.cross(ref).normalized()
    rings = []
    seed = V3(ru(0, 50), ru(0, 50), ru(0, 50))
    tw = ru(0, TAU)
    for i, p in enumerate(pts):
        t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        nrm = (nrm - t * nrm.dot(t)).normalized()
        bi = t.cross(nrm)
        ring = []
        for k in range(sides):
            a = k / sides * TAU + tw
            d = nrm * math.cos(a) + bi * math.sin(a)
            r = max(radii[i], 0.006)
            if wob:
                r *= 1 + wob * mnoise.noise(p * wf + d * 0.9 + seed)
            ring.append(mb.addv(p + d * r))
        rings.append(ring)
    for i in range(len(rings) - 1):
        for k in range(sides):
            k2 = (k + 1) % sides
            mb.addf((rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k]), colf(i, k) if colf else (128, 128, 128))
    if cap:
        d = (pts[-1] - pts[-2]).normalized()
        c = mb.addv(pts[-1] + d * radii[-1] * 0.8)
        for k in range(sides):
            mb.addf((rings[-1][k], rings[-1][(k + 1) % sides], c), colf(len(rings) - 1, k) if colf else (128, 128, 128))
    return rings


def limb(mb, p0, d, length, r0, r1, bend, segs, sides, up=0.0, wob=0.0, colf=None, cap=True):
    pts = [p0.copy()]
    dd = d.normalized()
    p = p0.copy()
    for _ in range(segs):
        dd = (dd + V3(ru(-bend, bend), ru(-bend, bend), ru(-bend, bend) * 0.5 + up)).normalized()
        p = p + dd * (length / segs)
        pts.append(p.copy())
    tube(mb, pts, taper(len(pts), r0, r1), sides, wob, colf, cap=cap)
    return pts


def roots(mb, r, n, colf, z=0.6, reach=1.2, sides=4):
    a0 = ru(0, TAU)
    for k in range(n):
        a = a0 + k * TAU / n + ru(-0.3, 0.3)
        d = V3(math.cos(a), math.sin(a), 0)
        pts = [d * r * 0.3 + V3(0, 0, z), d * r * 0.9 + V3(0, 0, z * 0.35), d * (r + reach) + V3(0, 0, -0.12)]
        tube(mb, pts, taper(3, r * 0.5, r * 0.12), sides, 0.1, colf, cap=False)


# ================================================================== branching (trees2_toon grow, low mode)
SIDES = {3: 5, 2: 4, 1: 3, 0: 3}
SEGS = {3: 3, 2: 3, 1: 2, 0: 1}


def grow(T, p0, d, L, r, depth, C, twigs):
    """Recursive branch: the first kid continues the leader, the rest fork off along the limb. Limbs at depth >=
    C['ink_depth'] go to T.wood (inked), thinner ones to T.twig (no outline)."""
    droop = C["droop"] * (1.0 if depth == 0 else 0.35)
    mb = T.wood if depth >= C["ink_depth"] else T.twig
    pts = limb(mb, p0, d, L, r, r * 0.6, C["bend"], SEGS.get(depth, 4), SIDES.get(depth, 5), -droop,
               C.get("wob", 0.12) * (1.0 if depth >= 2 else 0.0), T.barkf, cap=depth >= 2)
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
        grow(T, pts[idx], nd, L * C["shrink"] * (1.0 if lead else ru(0.75, 1.0)), r * (1 - 0.4 * t) * 0.72, depth - 1, C, twigs)


# ================================================================== leaves
SHAPES = {
    # (u along the leaf in L, v across in W, h along the normal in L); stem first
    "pointed": [(-0.5, 0.14, 0), (-0.06, 0.5, 0.04), (0.5, 0, 0.1), (-0.06, -0.5, 0.04), (-0.5, -0.14, 0)],
    "round": [(-0.5, 0, 0.0), (-0.22, 0.48, 0.05), (0.22, 0.48, 0.07), (0.5, 0, 0.06), (0.22, -0.48, 0.07), (-0.22, -0.48, 0.05)],
    "narrow": [(-0.5, 0, 0), (-0.05, 0.5, 0.05), (0.5, 0, 0.1), (-0.05, -0.5, 0.05)],
    "ovate": [(-0.5, 0.2, 0), (0.08, 0.5, 0.06), (0.5, 0, 0.1), (0.08, -0.5, 0.06), (-0.5, -0.2, 0)],
    "heart": [(-0.36, 0, 0.0), (-0.5, 0.42, 0.03), (-0.05, 0.5, 0.05), (0.5, 0, 0.1), (-0.05, -0.5, 0.05), (-0.5, -0.42, 0.03)],
    "lobed": [(-0.5, 0, 0), (-0.1, 0.5, 0.05), (0.12, 0.2, 0.05), (0.5, 0, 0.09), (0.12, -0.2, 0.05), (-0.1, -0.5, 0.05)],
    "needle": [(-0.5, 0, 0), (0.0, 0.5, 0.03), (0.5, 0, 0.06), (0.0, -0.5, 0.03)],
}


def leaf_tris(shape):
    return len(SHAPES[shape]) - 2


def emit_leaf(mb, c, n, L, W, shape, col, t=None):
    n = n.normalized()
    if t is None:
        a, b = basis(n)
        th = ru(0, TAU)
        t = a * math.cos(th) + b * math.sin(th)
    else:
        t = (t - n * t.dot(n)).normalized()
    s = n.cross(t)
    pts = [c + t * (u * L) + s * (v * W) + n * (h * L) for u, v, h in SHAPES[shape]]
    mb.poly(pts, col, facing=n)


class Leaf:
    __slots__ = ("c", "n", "L", "W", "shape", "pal", "inner", "t", "bias")

    def __init__(self, c, n, L, W, shape, pal, inner=False, t=None, bias=0.0):
        self.c, self.n, self.L, self.W, self.shape, self.pal, self.inner, self.t, self.bias = c, n, L, W, shape, pal, inner, t, bias


def card_shell(T, c, r, n, L, wr, shape, pal, up=0.5, top_only=False, inner=False, face_up=0.9):
    """Leaf cards scattered around a twig tip, facing out of the clump and up (visible from the game camera)."""
    for _ in range(n):
        d = V3(ru(-1, 1), ru(-1, 1), ru(-0.6, 1.0) + up).normalized()
        if top_only and d.z < 0.15:
            d.z = abs(d.z) + 0.25
            d.normalize()
        Lk = L * ru(0.8, 1.2)
        nn = (d * 0.7 + UP * face_up + V3(ru(-1, 1), ru(-1, 1), 0) * 0.25).normalized()
        if nn.z < 0.25:
            nn.z = 0.25
            nn.normalize()
        rr = r * ru(0.2, 1.0) ** 0.6 * (0.55 if inner else 1.0)
        T.leaves.append(Leaf(c + d * rr, nn, Lk, Lk * wr, shape, pal, inner))


def colour_leaves(leaves, spread=0.28):
    """Crown bands: position in the crown's ellipsoid vs the sun (top + sun side light, underside dark)."""
    if not leaves:
        return
    lo = Vector((min(l.c.x for l in leaves), min(l.c.y for l in leaves), min(l.c.z for l in leaves)))
    hi = Vector((max(l.c.x for l in leaves), max(l.c.y for l in leaves), max(l.c.z for l in leaves)))
    cc = (lo + hi) / 2
    rad = Vector((max((hi.x - lo.x) / 2, 0.3), max((hi.y - lo.y) / 2, 0.3), max((hi.z - lo.z) / 2, 0.3)))
    for l in leaves:
        d = l.c - cc
        d = Vector((d.x / rad.x, d.y / rad.y, d.z / rad.z))
        v = 0.45 * (d.x * SUNH.x + d.y * SUNH.y) + 0.55 * d.z + ru(-spread, spread) + l.bias + 0.1 * l.n.dot(SUN)
        idx = 0 if v < -0.45 else 1 if v < 0.02 else 2 if v < 0.45 else 3
        if l.inner:
            idx = max(0, idx - 1)
        l.pal = jitter(l.pal[idx], 0.05)


def emit_leaves(mb, leaves, budget):
    """Shuffle and emit leaf cards until the triangle budget is spent; returns the count."""
    random.shuffle(leaves)
    used = 0
    k = 0
    for l in leaves:
        tr = leaf_tris(l.shape)
        if used + tr > budget:
            break
        emit_leaf(mb, l.c, l.n, l.L, l.W, l.shape, l.pal, l.t)
        used += tr
        k += 1
    return k


# ================================================================== fronds / blades (trees_toon frond, grass_toon blade)
def frond(mb, pts, wmax, cols, droop=0.35, two=True, start=0, side_up=None, back=0.8, lean=1.4, narrow=1.0):
    """Feather frond: a leaflet triangle each side of every spine segment (sawtooth). cols(t, side) -> rgb."""
    n = len(pts)
    for i in range(start, n - 1):
        t = i / (n - 1)
        dv = pts[i + 1] - pts[i]
        side = dv.normalized().cross(UP)
        if side.length < 1e-6:
            side = V3(1, 0, 0)
        side.normalize()
        w = wmax * math.sin(math.pi * min(1.0, t * 1.0 + 0.12)) * narrow
        for s in (1, -1):
            tip = pts[i] + dv * lean + side * s * w + V3(0, 0, -w * droop)
            tri = [pts[i], tip, pts[i + 1]] if s == 1 else [pts[i], pts[i + 1], tip]
            col = cols(t, s)
            mb.poly(tri, col, facing=UP)
            if two:
                mb.poly(tri, tint(col, back) if isinstance(col, tuple) else col, facing=-UP)


def blade(mb, base, az, h, w, bend, cols, segs=2, two=True, lean=0.0):
    """Tapered curved grass blade card, root -> tip colour gradient (per corner), two-sided."""
    dr = V3(math.cos(az), math.sin(az), 0)
    side = V3(-math.sin(az), math.cos(az), 0)
    cl = []
    for i in range(segs + 1):
        t = i / segs
        p = base + dr * (bend * h * t * t + lean * h * t) + UP * h * (t - 0.25 * bend * t * t)
        cl.append(p)
    root, mid, tip = cols
    L, R = [], []
    for i in range(segs):
        t = i / segs
        ww = w * (1 - t) * 0.5
        L.append(cl[i] - side * ww)
        R.append(cl[i] + side * ww)

    def cat(t):
        return mixc(root, mid, t * 2) if t < 0.5 else mixc(mid, tip, (t - 0.5) * 2)
    for i in range(segs - 1):
        t0, t1 = i / segs, (i + 1) / segs
        q = [L[i], R[i], R[i + 1], L[i + 1]]
        cq = [cat(t0), cat(t0), cat(t1), cat(t1)]
        if two:
            mb.poly2(q, cq)
        else:
            mb.poly(q, cq)
    t0 = (segs - 1) / segs
    q = [L[-1], R[-1], cl[-1]]
    cq = [cat(t0), cat(t0), cat(1.0)]
    if two:
        mb.poly2(q, cq)
    else:
        mb.poly(q, cq)
    return cl[-1]


def octa(mb, c, r, col, sq=1.0):
    """Tiny 8-tri ball (berries, dates, clover heads)."""
    px, nx, py, ny = c + V3(r, 0, 0), c + V3(-r, 0, 0), c + V3(0, r, 0), c + V3(0, -r, 0)
    pz, nz = c + V3(0, 0, r * sq), c + V3(0, 0, -r * sq)
    for a, b in ((px, py), (py, nx), (nx, ny), (ny, px)):
        mb.poly([a, b, pz], col(a, b, pz) if callable(col) else col, facing=((a + b + pz) / 3 - c))
        mb.poly([b, a, nz], tint(col, 0.72) if not callable(col) else col(b, a, nz), facing=((a + b + nz) / 3 - c))


def cone(mb, base, d, L, r, sides, cols, cap=False):
    """Spike / flower cone along d; cols = (base, tip) gradient."""
    d = d.normalized()
    a, b = basis(d)
    tw = ru(0, TAU)
    ring = [base + (a * math.cos(tw + k / sides * TAU) + b * math.sin(tw + k / sides * TAU)) * r for k in range(sides)]
    tip = base + d * L
    for k in range(sides):
        tri = [ring[k], ring[(k + 1) % sides], tip]
        mb.poly(tri, [cols[0], cols[0], cols[1]], facing=(ring[k] + ring[(k + 1) % sides]) / 2 - base)
    if cap:
        mb.poly(list(reversed(ring)), cols[0], facing=-d)


def star(mb, c, n, r, ri, col, nrm=UP, lift=0.02, centre=None):
    """Flat flower: n-point star (2n verts) facing nrm; optional centre dot."""
    a, b = basis(nrm.normalized())
    tw = ru(0, TAU)
    pts = []
    for k in range(2 * n):
        rr = r if k % 2 == 0 else ri
        q = tw + k / (2 * n) * TAU
        pts.append(c + (a * math.cos(q) + b * math.sin(q)) * rr + nrm * (lift if k % 2 == 0 else 0))
    mb.poly(pts, col, facing=nrm)
    if centre:
        q = [c + (a * math.cos(tw + k / 3 * TAU) + b * math.sin(tw + k / 3 * TAU)) * ri * 0.7 + nrm * 0.012 for k in range(3)]
        mb.poly(q, centre, facing=nrm)


def petals(mb, c, n, r, col, nrm=UP, cup=0.25, centre=None):
    """Polygon flower: n-gon (n-2 tris) cupped slightly; centre triangle."""
    a, b = basis(nrm.normalized())
    tw = ru(0, TAU)
    pts = [c + (a * math.cos(tw + k / n * TAU) + b * math.sin(tw + k / n * TAU)) * r + nrm * r * cup for k in range(n)]
    mb.poly(pts, col, facing=nrm)
    if centre:
        q = [c + (a * math.cos(tw + k / 3 * TAU) + b * math.sin(tw + k / 3 * TAU)) * r * 0.38 + nrm * (r * cup + 0.012) for k in range(3)]
        mb.poly(q, centre, facing=nrm)


# ================================================================== rocks (rocks_toon)
def fib_dirs(n):
    g = math.pi * (3 - math.sqrt(5))
    out = []
    for i in range(n):
        z = 1 - 2 * (i + 0.5) / n
        r = math.sqrt(max(0.0, 1 - z * z))
        out.append(V3(math.cos(g * i) * r, math.sin(g * i) * r, z))
    return out


def hull_bm(size, n=18, jag=0.18, floor=-0.35, top=None):
    tmp = bmesh.new()
    vs = []
    for d in fib_dirs(n):
        d = (d + V3(ru(-1, 1), ru(-1, 1), ru(-1, 1)) * 0.22).normalized()
        k = 1 + jag * ru(-1, 1)
        p = V3(d.x * size[0], d.y * size[1], d.z * size[2]) * k
        p.z = max(p.z, floor * size[2])
        if top is not None:
            p.z = min(p.z, top * size[2])
        vs.append(tmp.verts.new(p))
    bmesh.ops.remove_doubles(tmp, verts=vs, dist=0.01 * max(size))
    bmesh.ops.convex_hull(tmp, input=tmp.verts[:])
    bmesh.ops.delete(tmp, geom=[v for v in tmp.verts if not v.link_faces], context="VERTS")
    bmesh.ops.dissolve_limit(tmp, angle_limit=math.radians(3), verts=tmp.verts[:], edges=tmp.edges[:])
    bmesh.ops.recalc_face_normals(tmp, faces=tmp.faces[:])
    return tmp


def paste_rock(mb, tmp, c, M3, colf, tag=0):
    vm = {}
    for v in tmp.verts:
        vm[v] = mb.addv(c + M3 @ v.co)
    for f in tmp.faces:
        mb.addf([vm[v] for v in f.verts], colf(tag))
    tmp.free()


def rock(mb, c, size, n, jag, rot, colf, floor=-0.35, top=None, tag=0):
    paste_rock(mb, hull_bm(size, n, jag, floor, top), c, Euler(rot).to_matrix(), colf, tag)


def split_rock(mb, c, size, gap, lean, n, yaw, colf):
    src = hull_bm(size, n, 0.16)
    for side in (1, -1):
        tmp = src.copy()
        geom = tmp.verts[:] + tmp.edges[:] + tmp.faces[:]
        res = bmesh.ops.bisect_plane(tmp, geom=geom, plane_co=V3(ru(-0.05, 0.05), 0, 0), plane_no=V3(-side, 0.15, 0),
                                     clear_outer=True)
        cut = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
        fill = bmesh.ops.holes_fill(tmp, edges=cut, sides=0)
        bmesh.ops.recalc_face_normals(tmp, faces=tmp.faces[:])
        cutf = set(fill["faces"])
        M3 = Euler((0, 0, yaw)).to_matrix() @ Euler((0, lean * side, 0)).to_matrix()
        at = c + Euler((0, 0, yaw)).to_matrix() @ V3(gap * side, 0, 0)
        vm = {v: mb.addv(at + M3 @ v.co) for v in tmp.verts}
        for f in tmp.faces:
            mb.addf([vm[v] for v in f.verts], colf(1 if f in cutf else 0))
        tmp.free()
    src.free()


def stone_col(pal, moss=None, moss_amt=0.0, snow=None, snow_amt=0.0, strata=0.0, spots=None, spot_p=0.0, cut=None,
              jit=0.07, glints=None):
    """Faceted stone: tone = dot(n, sun) in 4 bands (+ jitter); moss / snow on up-facing facets, strata stripes by
    height, lichen spots on random facets, a paler colour on cut faces."""
    seed = V3(ru(0, 99), ru(0, 99), ru(0, 99))

    def for_tag(tag):
        def f(pts, n):
            c = sum(pts, Vector()) / len(pts)
            t = n.dot(SUN) * 0.5 + 0.42 + ru(-jit, jit)
            if strata:
                band = (c.z * strata + 0.25 * mnoise.noise(c * 0.8 + seed)) % 1.0
                t += 0.12 if band > 0.55 else -0.06
            idx = band_idx(t)
            if tag == 1 and cut:
                return cut[idx]
            if snow and n.z + 0.35 * mnoise.noise(c * 1.3 + seed) > 1.0 - snow_amt:
                return snow[max(1, idx)]
            if moss and n.z + 0.5 * mnoise.noise(c * 1.2 + seed) > 1.0 - moss_amt:
                return moss[idx]
            if glints and random.random() < 0.06:
                return glints
            if spots and random.random() < spot_p:
                return spots[idx]
            return pal[idx]
        return f
    return for_tag
