"""The motif library: every ability icon is one or more motifs over the painted ground.

A motif is `fn(c, pal, **params)`. pal = { main, acc, trim, body } (float RGB arrays):
  main  the ability's Color (energy, glow)       acc  the champion's Accent (secondary sparks)
  trim  the champion's Trim                      body the champion's Body colour
Common params: s (scale), x / y (offset, unit space), a (angle in degrees; 0 points right, -45 up-right).
Motifs are drawn in a local frame (pointing along +x where it matters) and placed with Tf.
"""

import math

import numpy as np

from engine import (
    N, R, UX, UY, URAD, UANG, WHITE, col, mix, lighten, darken, vivid, sat, rot, xf, arc_pts, bezier, star_pts,
    ellipse_pts, taper_pts, poly, circle, ellipse, ring, line, rect, taper, union, sub, inter, shift, blur,
    smoothstep, dilate, erode, noise, text_mask, MATERIALS,
)


class Tf:
    """Local frame: scale s (sy across, if given), then rotate by a degrees, then move to (x, y)."""

    def __init__(self, s=1.0, x=0.0, y=0.0, a=0.0, sy=None):
        self.s, self.x, self.y, self.a, self.sy = s, x, y, a, sy

    def p(self, pts):
        return xf(pts, self.s, self.x, self.y, self.a, self.sy)

    def pt(self, x, y):
        return self.p([(x, y)])[0]

    def r(self, v):
        return v * self.s


def trect(tf, x0, y0, x1, y1, radius=0.0):
    """A (rounded) rectangle in a Tf's local frame, so it rotates and scales with it."""
    if radius <= 0:
        pts = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
    else:
        r = min(radius, (x1 - x0) / 2, (y1 - y0) / 2)
        pts = []
        for (cx, cy, a0) in ((x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)):
            pts += arc_pts(cx, cy, r, a0, a0 + 90, 8)
    return poly(tf.p(pts))


def ramp(p0, p1):
    """0 at p0, 1 at p1 (unit space), clamped, along the p0->p1 direction."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    L2 = dx * dx + dy * dy or 1
    return np.clip(((UX - p0[0]) * dx + (UY - p0[1]) * dy) / L2, 0, 1)


def radial(cx, cy, r):
    return np.clip(1 - np.sqrt((UX - cx) ** 2 + (UY - cy) ** 2) / r, 0, 1)


# ---------------------------------------------------------------------------------------------------- small helpers

def sparkle(c, x, y, r, color, k=1.0):
    m = poly(star_pts(x, y, r, r * 0.18, 4, -90))
    m2 = poly(star_pts(x, y, r * 0.55, r * 0.12, 4, -45))
    c.glow(union(m, m2), color, 0.07, 0.9 * k)
    c.screen(union(m, m2 * 0.7), lighten(color, 0.7), k)


def speed_lines(c, color, a=-45, n=4, x=0.0, y=0.0, length=0.6, spread=0.5, back=0.35, w=0.025, k=0.8, seed=0):
    tf = Tf(1, x, y, a)
    rng = np.random.default_rng(seed)
    for i in range(n):
        off = (i - (n - 1) / 2) / max(n - 1, 1) * spread
        L = length * (0.7 + 0.5 * rng.random())
        x0 = -back - rng.random() * 0.15
        path = tf.p([(x0, off), (x0 - L, off)])
        m = taper(path, w, 0.002)
        c.screen(m, lighten(color, 0.35), k)


def trail(c, tf, color, x0, x1, w0, w1=0.0, k=0.95, glow=True):
    """A fading energy trail along local x from x0 (bright) to x1 (faded)."""
    path = tf.p([(x0 + (x1 - x0) * i / 15, 0) for i in range(16)])
    m = taper(path, w0, max(w1, 0.003))
    fade = 1 - ramp(tf.pt(x0, 0), tf.pt(x1, 0))
    m = m * fade ** 1.2
    if glow:
        c.glow(m, color, 0.1, 0.7 * k)
    c.screen(m, lighten(vivid(color), 0.25), k)


def ground_ring(c, color, cx=0.0, cy=0.35, r=0.75, ry=0.38, w=0.05, k=1.0, runes=0, seed=0):
    """A perspective ground circle (sigil)."""
    m = ring(cx, cy, r, w, ry)
    c.glow(m, color, 0.09, 0.9 * k)
    c.screen(m, lighten(vivid(color), 0.3), k)
    if runes:
        rng = np.random.default_rng(seed)
        r2 = r * 0.8
        for i in range(runes):
            a = 2 * math.pi * i / runes + 0.3
            px, py = cx + math.cos(a) * r2, cy + math.sin(a) * r2 * ry
            ln = []
            for _ in range(2):
                ang = rng.uniform(0, 180)
                ln.append(line([(px + math.cos(math.radians(ang)) * 0.05, py + math.sin(math.radians(ang)) * 0.03),
                                (px - math.cos(math.radians(ang)) * 0.05, py - math.sin(math.radians(ang)) * 0.03)], 0.018))
            c.screen(union(*ln), lighten(vivid(color), 0.4), 0.9 * k)
        c.screen(ring(cx, cy, r * 0.62, w * 0.5, ry), lighten(vivid(color), 0.2), 0.6 * k)


def blob(circles):
    return union(*[circle(x, y, r) for x, y, r in circles])


def smoke_mask(cx, cy, s, seed=0, n=7, flat=0.6):
    rng = np.random.default_rng(seed)
    cs = []
    for i in range(n):
        a = i / n * math.pi * 2 + rng.random() * 0.5
        cs.append((cx + math.cos(a) * 0.32 * s, cy + math.sin(a) * 0.32 * s * flat, (0.2 + rng.random() * 0.12) * s))
    cs.append((cx, cy - 0.05 * s, 0.35 * s))
    return blob(cs)


def energy_shape(c, m, color, **kw):
    c.energy(m, color, **kw)


def blade_pts(length=1.0, w=0.09, tip=0.22, curve=0.0, n=20):
    """Blade along +x from 0 to length, curved by `curve` (positive bends toward -y)."""
    top, bot = [], []
    for i in range(n):
        t = i / (n - 1)
        x = t * length
        y = -curve * math.sin(t * math.pi * 0.5) * length * 0.25
        hw = w if t < 1 - tip else w * (1 - (t - (1 - tip)) / tip)
        top.append((x, y - hw))
        bot.append((x, y + hw * (0.9 if curve else 1)))
    return top + bot[::-1]


# ---------------------------------------------------------------------------------------------------- energy / projectile motifs

def m_orb(c, pal, s=1.0, x=0.0, y=0.0, rings=0, swirl=True, color=None, trail_a=None, sparks=3, seed=0, **_):
    color = pal["main"] if color is None else col(color)
    r = 0.36 * s
    if trail_a is not None:
        tf = Tf(s, x, y, trail_a)
        trail(c, tf, color, -0.2, -1.4, 0.2, 0.02, k=0.7)
    m = circle(x, y, r)
    c.energy(m, color, core=0.9, halo=0.22, inner=0.06 * s)
    if swirl:
        for i in range(3):
            pts = arc_pts(x, y, r * (0.55 + 0.15 * i), 200 + i * 120, 320 + i * 120, 24)
            c.screen(taper(pts, 0.002, 0.004, w_mid=0.025 * s), lighten(color, 0.6), 0.6)
    for i in range(rings):
        ang = 30 + i * 60
        pts = ellipse_pts(x, y, r * 1.45, r * 0.45, ang)
        mm = line(pts + pts[:1], 0.03 * s)
        c.glow(mm, pal["acc"], 0.05, 0.8)
        c.screen(mm, lighten(pal["acc"], 0.4), 0.95)
    rng = np.random.default_rng(seed)
    for i in range(sparks):
        a = rng.uniform(0, 2 * math.pi)
        d = r * rng.uniform(1.3, 1.9)
        sparkle(c, x + math.cos(a) * d, y + math.sin(a) * d, 0.07 + rng.random() * 0.05, lighten(color, 0.3))


def m_bolt(c, pal, s=1.0, x=0.0, y=0.0, a=-45, length=1.6, w=0.12, color=None, lines=4, pierce=False, **_):
    """A fast elongated bolt of energy with a comet tail."""
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, a)
    L = length / 2
    head = tf.p([(L, 0), (L - 0.35, -w), (-L, -w * 0.15), (-L, w * 0.15), (L - 0.35, w)])
    m = poly(head)
    c.energy(m, color, core=0.95, halo=0.14, inner=0.03)
    if pierce:
        for t in (-0.25, 0.3):
            px, py = tf.pt(t, 0)
            mm = ring(px, py, 0.14 * s, 0.03, 1.0)
            mm = inter(mm, 1 - poly(tf.p([(-2, -w * 1.8), (2, -w * 1.8), (2, w * 1.8), (-2, w * 1.8)])))
            c.screen(mm, lighten(color, 0.4), 0.85)
    speed_lines(c, color, a, lines, x, y, length=0.5, spread=0.7, back=0.1)


def m_shard(c, pal, s=1.0, x=0.0, y=0.0, a=-45, color=None, n=1, gap=0.55, tail=True, material=None, **_):
    """Crystal shard(s) with facets, flying along a."""
    color = pal["main"] if color is None else col(color)
    for i in range(n):
        off = (i - (n - 1) / 2) * gap
        tf = Tf(s * (1 - 0.15 * abs(off)), x, y, a)
        tf.x += math.cos(math.radians(a + 90)) * off * s * 0.6 - math.cos(math.radians(a)) * abs(off) * 0.5 * s
        tf.y += math.sin(math.radians(a + 90)) * off * s * 0.6 - math.sin(math.radians(a)) * abs(off) * 0.5 * s
        pts = tf.p([(0.62, 0), (0.05, -0.2), (-0.42, 0), (0.05, 0.2)])
        m = poly(pts)
        if tail:
            trail(c, tf, color, -0.3, -1.3, 0.16, 0.0, k=0.6)
        c.glow(m, color, 0.16, 0.9)
        c.outline(m, 0.015, darken(color, 0.8), 0.7)
        c.shaded(m, lighten(color, 0.15) if material is None else MATERIALS[material][0], "gloss", hi=WHITE, bevel=0.03)
        facet = poly(tf.p([(0.62, 0), (0.05, -0.2), (-0.42, 0)]))
        c.screen(facet, WHITE, 0.35)
        c.screen(line(tf.p([(0.5, 0), (-0.3, 0)]), 0.012), WHITE, 0.6)


def m_beam(c, pal, s=1.0, a=-35, w=0.2, color=None, split=False, **_):
    """A ray pouring from the lower left across the icon, flared at the source."""
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, 0, 0, a)
    beams = [0] if not split else [-14, 14]
    for b in beams:
        t2 = Tf(s, 0, 0, a + b)
        path = t2.p([(-1.3 + i * 0.18, 0) for i in range(16)])
        m = taper(path, w * 1.4, w * 0.5)
        c.energy(m, color, core=0.95, halo=0.2, inner=0.06)
    sx, sy = tf.pt(-0.85, 0)
    c.glow(circle(sx, sy, 0.3), color, 0.2, 1)
    sparkle(c, sx, sy, 0.45, lighten(color, 0.4))
    for i in range(5):
        ex, ey = tf.pt(0.2 + i * 0.25, (-1) ** i * 0.3)
        sparkle(c, ex, ey, 0.06, lighten(color, 0.5), 0.8)


def _bolt_path(pts, w0, w1):
    """A jagged path drawn segment by segment with shrinking width and round joins."""
    ms = []
    n = len(pts) - 1
    for i in range(n):
        w = w0 + (w1 - w0) * i / max(n - 1, 1)
        ms.append(line([pts[i], pts[i + 1]], w))
    return union(*ms)


def m_lightning(c, pal, s=1.0, x=0.0, y=0.0, a=70, forks=0, seed=3, w=0.07, length=1.9, color=None, glyph=False, **_):
    """A lightning bolt (local +x is its direction): a jagged tapering path, optionally forking at the end, or the
    classic zig-zag glyph (glyph=True)."""
    color = pal["main"] if color is None else col(color)
    rng = np.random.default_rng(seed)
    tf = Tf(s, x, y, a)
    if glyph:
        L = length / 2
        m = poly(tf.p([(-L, -0.2), (0.12, 0.08), (0.02, -0.1), (L, 0.22), (-0.1, -0.06), (0.0, 0.12)]))
        m = poly(tf.p([(-L, -0.12), (0.08, 0.2), (0.05, -0.02), (L, 0.16), (-0.08, -0.2), (-0.05, 0.02)]))
    else:
        pts = []
        n = 8
        for i in range(n + 1):
            t = i / n
            amp = 0 if i in (0, n) else rng.uniform(0.07, 0.15) * (1 if i % 2 else -1)
            pts.append((-length / 2 + t * length, amp))
        masks = [_bolt_path(tf.p(pts), w * 1.5, w * 0.5)]
        if forks:
            ex, ey = pts[-4]
            for k in range(forks):
                ang = (k - (forks - 1) / 2) * 50
                fp = [(ex, ey)]
                for j in range(1, 4):
                    d = j * 0.2
                    fp.append((ex + math.cos(math.radians(ang)) * d + rng.uniform(-0.05, 0.05),
                               ey + math.sin(math.radians(ang)) * d + rng.uniform(-0.07, 0.07)))
                masks.append(_bolt_path(tf.p(fp), w * 0.9, w * 0.35))
        m = union(*masks)
    c.glow(m, color, 0.3, 0.8)
    c.energy(m, color, core=1.0, halo=0.14, inner=0.02)
    c.glow(m, WHITE, 0.03, 0.6)


def jag(p0, p1, n, amp, rng):
    """A jagged path from p0 to p1: n segments with alternating perpendicular offsets."""
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    L = math.hypot(dx, dy) or 1
    nx, ny = -dy / L, dx / L
    pts = [p0]
    for i in range(1, n):
        t = i / n
        o = rng.uniform(0.5, 1.0) * amp * (1 if i % 2 else -1)
        pts.append((p0[0] + dx * t + nx * o, p0[1] + dy * t + ny * o))
    return pts + [p1]


def m_forked(c, pal, s=1.0, seed=6, color=None, **_):
    """A heavy bolt that strikes down and splits into three."""
    color = pal["main"] if color is None else col(color)
    rng = np.random.default_rng(seed)
    hub = (0.0, 0.0)
    masks = [_bolt_path(jag((-0.8, -0.85), hub, 5, 0.12, rng), 0.15, 0.09)]
    for end in ((0.88, 0.05), (0.62, 0.72), (0.0, 0.92)):
        masks.append(_bolt_path(jag(hub, end, 4, 0.09, rng), 0.08, 0.025))
    m = union(*masks)
    c.glow(m, color, 0.3, 0.8)
    c.energy(m, color, core=1.0, halo=0.14, inner=0.02)
    c.glow(m, WHITE, 0.03, 0.6)
    c.energy(circle(*hub, 0.12), color, halo=0.15)
    for end in ((0.88, 0.05), (0.62, 0.72), (0.0, 0.92)):
        sparkle(c, end[0], end[1], 0.12, lighten(color, 0.4))


def m_chain_lightning(c, pal, s=1.0, **_):
    """Lightning arcing between three nodes."""
    color = pal["main"]
    nodes = [(-0.65, 0.45), (0.0, -0.35), (0.62, 0.35)]
    rng = np.random.default_rng(5)
    for (x0, y0), (x1, y1) in zip(nodes, nodes[1:]):
        pts = [(x0 + (x1 - x0) * t + rng.uniform(-0.08, 0.08), y0 + (y1 - y0) * t + rng.uniform(-0.08, 0.08)) for t in np.linspace(0, 1, 6)]
        pts[0], pts[-1] = (x0, y0), (x1, y1)
        c.energy(line(pts, 0.05 * s), color, core=1, halo=0.15, inner=0.01)
    for x, y in nodes:
        c.energy(circle(x, y, 0.13), color, core=0.9, halo=0.15)


def m_flame(c, pal, s=1.0, x=0.0, y=0.08, color=None, tongues=3, lean=0.0, **_):
    """A layered flame: outer, middle and white-hot inner tongues."""
    color = pal["main"] if color is None else col(color)

    def tongue(sc, dx, h, lean2):
        pts = []
        for i in range(25):
            t = i / 24
            ang = math.pi * t
            # teardrop: wide bottom, pointy top
            rr = math.sin(ang) ** 1.3
            pts.append((rr * 0.42, -math.cos(ang)))
        outline_pts = [(px * sc, py * sc * h) for px, py in pts]
        right = [(x + dx + px + lean2 * (1 - (py / (sc * h) + 1) / 2) * 0.4 * sc, y + py * 0.85) for px, py in outline_pts]
        left = [(x + dx - px + lean2 * (1 - (py / (sc * h) + 1) / 2) * 0.4 * sc, y + py * 0.85) for px, py in outline_pts[::-1]]
        return poly(right + left)

    outer = union(tongue(0.82 * s, 0, 1.0, lean), tongue(0.5 * s, -0.32 * s, 0.8, lean - 0.4), tongue(0.5 * s, 0.32 * s, 0.75, lean + 0.4)) if tongues >= 3 else tongue(0.82 * s, 0, 1.0, lean)
    mid = tongue(0.6 * s, 0.02, 0.82, lean)
    inner = tongue(0.34 * s, 0.03, 0.6, lean)
    inner = shift(inner, 0, 0.18 * R * s)
    mid = shift(mid, 0, 0.1 * R * s)
    c.glow(outer, color, 0.2, 1.0)
    c.over(outer, sat(darken(color, 0.1), 1.2))
    c.over(mid, mix(vivid(color), (255, 220, 90), 0.5))
    c.over(inner, (255, 250, 220))
    c.glow(inner, WHITE, 0.06, 0.4)


def m_snowflake(c, pal, s=1.0, x=0.0, y=0.0, color=None, arms=6, **_):
    color = pal["main"] if color is None else col(color)
    ms = []
    for i in range(arms):
        a = i * 360 / arms - 90
        tf = Tf(s, x, y, a)
        ms.append(line(tf.p([(0, 0), (0.78, 0)]), 0.075 * s))
        for d, L in ((0.38, 0.2), (0.6, 0.14)):
            ms.append(line(tf.p([(d, 0), (d + L * 0.8, -L)]), 0.05 * s))
            ms.append(line(tf.p([(d, 0), (d + L * 0.8, L)]), 0.05 * s))
    ms.append(poly(star_pts(x, y, 0.2 * s, 0.1 * s, 6, -90)))
    m = union(*ms)
    c.glow(m, color, 0.14, 0.9)
    c.outline(m, 0.014, darken(color, 0.85), 0.6)
    c.shaded(m, lighten(color, 0.45), "gloss", hi=WHITE, bevel=0.02)


def m_drops(c, pal, s=1.0, x=0.0, y=0.0, color=None, n=3, skull=False, **_):
    """Toxic / oily droplets with bubbles."""
    color = pal["main"] if color is None else col(color)

    def drop(cx, cy, sc):
        pts = [(cx, cy - 0.55 * sc)]
        pts += arc_pts(cx, cy + 0.12 * sc, 0.3 * sc, -30, 210, 30)
        return poly(pts)

    places = [(x, y, s)] if n == 1 else [(x - 0.05, y - 0.05, s * 0.95), (x + 0.5 * s, y + 0.38 * s, s * 0.45), (x - 0.55 * s, y + 0.4 * s, s * 0.38)][:n]
    for cx, cy, sc in places:
        m = drop(cx, cy, sc)
        c.glow(m, color, 0.12, 0.8)
        c.outline(m, 0.018, darken(color, 0.85), 0.8)
        c.shaded(m, color, "gloss", hi=WHITE, bevel=0.06)
        c.screen(ellipse(cx - 0.1 * sc, cy + 0.02 * sc, 0.05 * sc, 0.1 * sc, 20), WHITE, 0.7)
    for bx, by, br in ((x + 0.45 * s, y - 0.45 * s, 0.07), (x + 0.62 * s, y - 0.2 * s, 0.045), (x - 0.5 * s, y - 0.35 * s, 0.05)):
        mm = ring(bx, by, br * s, 0.018)
        c.screen(mm, lighten(color, 0.5), 0.9)
    if skull:
        m_skull(c, pal, s=0.42 * s, x=x - 0.03, y=y + 0.1, material="bone", glow=False)


def m_cross(c, pal, s=1.0, x=0.0, y=0.0, color=None, **_):
    color = pal["main"] if color is None else col(color)
    w = 0.2 * s
    L = 0.62 * s
    m = union(rect(x - w, y - L, x + w, y + L, 0.06), rect(x - L, y - w, x + L, y + w, 0.06))
    c.glow(m, color, 0.2, 1.0)
    c.outline(m, 0.02, darken(color, 0.8), 0.7)
    c.shaded(m, lighten(color, 0.35), "gloss", hi=WHITE, bevel=0.05)


def m_flower(c, pal, s=1.0, x=0.0, y=0.0, petals=8, color=None, center=None, layers=2, bud=False, **_):
    color = pal["main"] if color is None else col(color)
    center = (255, 220, 120) if center is None else center
    for layer in range(layers):
        sc = s * (1 - layer * 0.35)
        off = layer * 180 / petals
        ms = []
        for i in range(petals):
            a = i * 360 / petals + off - 90
            tf = Tf(sc, x, y, a)
            ms.append(poly(tf.p([(0.08, 0)] + arc_pts(0.42, 0, 0.36, 200, 160 + 360 - 360 + 160 + 40, 2)[:0] + bezier((0.05, 0), (0.3, -0.32), (0.85, -0.12), (0.8, 0)) + bezier((0.8, 0), (0.85, 0.12), (0.3, 0.32), (0.05, 0)))))
        m = union(*ms)
        if layer == 0:
            c.glow(m, color, 0.16, 0.9)
            c.shadow(m, 0.02, 0.04, 0.03, 0.5)
        c.outline(m, 0.015, darken(color, 0.75), 0.7)
        c.shaded(m, lighten(color, 0.1 + layer * 0.2), "matte", hi=WHITE, bevel=0.06, spec=0.35)
    cm = circle(x, y, 0.16 * s)
    c.outline(cm, 0.015, (60, 30, 10), 0.7)
    c.shaded(cm, center, "gloss", bevel=0.05)
    c.glow(cm, center, 0.1, 0.6)


def m_sun(c, pal, s=1.0, x=0.0, y=0.0, rays=12, color=None, horizon=None, half=False, face=False, **_):
    color = pal["main"] if color is None else col(color)
    ms = []
    for i in range(rays):
        a = i * 360 / rays - 90
        tf = Tf(s, x, y, a)
        L = 0.95 if i % 2 == 0 else 0.75
        ms.append(poly(tf.p([(0.42, -0.08), (L, 0), (0.42, 0.08)])))
    rays_m = union(*ms)
    disk = circle(x, y, 0.4 * s)
    if horizon is not None:
        clip = poly([(-2, -2), (2, -2), (2, horizon), (-2, horizon)])
        rays_m, disk = rays_m * clip, disk * clip
    c.glow(union(rays_m, disk), color, 0.25, 1.0)
    c.screen(rays_m, lighten(vivid(color), 0.2), 1.0)
    c.energy(disk, color, core=0.9, halo=0.1, inner=0.12 * s)
    if horizon is not None:
        hm = poly([(-1.3, horizon), (1.3, horizon), (1.3, horizon + 0.04), (-1.3, horizon + 0.04)])
        c.screen(blur(hm, 6), lighten(color, 0.6), 1)
        c.over(poly([(-1.3, horizon + 0.02), (1.3, horizon + 0.02), (1.3, 1.4), (-1.3, 1.4)]), darken(pal["body"], 0.3), 0.55)


def m_moon(c, pal, s=1.0, x=0.0, y=0.0, color=None, phase=0.42, **_):
    color = pal["main"] if color is None else col(color)
    m = sub(circle(x, y, 0.55 * s), circle(x + phase * s, y - 0.18 * s, 0.5 * s))
    c.glow(m, color, 0.22, 1.0)
    c.shaded(m, lighten(color, 0.55), "gloss", hi=WHITE, bevel=0.05, tex=0.25, seed=11)


def m_star(c, pal, s=1.0, x=0.0, y=0.0, points=5, color=None, inner=0.45, a=-90, **_):
    color = pal["main"] if color is None else col(color)
    m = poly(star_pts(x, y, 0.6 * s, 0.6 * s * inner, points, a))
    c.glow(m, color, 0.18, 1.0)
    c.outline(m, 0.015, darken(color, 0.8), 0.6)
    c.shaded(m, lighten(color, 0.3), "gloss", hi=WHITE, bevel=0.06)


def m_starfall(c, pal, s=1.0, **_):
    """Stars raining in a spiral onto a marked area."""
    ground_ring(c, pal["main"], 0, 0.45, 0.82, 0.36, 0.045, runes=0)
    spiral = []
    for i in range(7):
        t = i / 6
        a = t * 300 + 200
        r = 0.7 * (1 - t)
        spiral.append((math.cos(math.radians(a)) * r, 0.45 + math.sin(math.radians(a)) * r * 0.36))
    for i, (px, py) in enumerate(spiral):
        sc = 0.24 + 0.05 * i
        tf = Tf(1, px, py - 0.35 - 0.06 * i, 0)
        trail(c, Tf(1, px, py - 0.3 - 0.06 * i, -110), pal["main"], 0, -0.55, 0.05, 0.0, k=0.6, glow=False)
        m_star(c, pal, s=sc, x=tf.x, y=tf.y, color=lighten(pal["main"], 0.1))


def m_eye(c, pal, s=1.0, x=0.0, y=0.0, color=None, closed=False, iris=None, **_):
    color = pal["main"] if color is None else col(color)
    up = bezier((-0.85 * s + x, y), (-0.3 * s + x, -0.62 * s + y), (0.3 * s + x, -0.62 * s + y), (0.85 * s + x, y))
    dn = bezier((0.85 * s + x, y), (0.3 * s + x, 0.62 * s + y), (-0.3 * s + x, 0.62 * s + y), (-0.85 * s + x, y))
    m = poly(up + dn)
    c.glow(m, color, 0.18, 0.9)
    c.outline(m, 0.03, (10, 6, 14), 0.95)
    c.shaded(m, (240, 236, 228), "gloss", bevel=0.05)
    iris_c = col(iris) if iris is not None else color
    ir = inter(circle(x, y, 0.3 * s), m)
    c.shaded(ir, iris_c, "gloss", hi=WHITE, bevel=0.06)
    c.over(inter(ellipse(x, y, 0.09 * s, 0.24 * s), m), (8, 6, 10))
    c.screen(circle(x - 0.1 * s, y - 0.1 * s, 0.06 * s), WHITE, 0.9)


def m_notes(c, pal, s=1.0, x=0.0, y=0.0, n=2, color=None, color2=None, tilt=0, **_):
    """Eighth notes (beamed pair or single)."""
    color = pal["main"] if color is None else col(color)
    color2 = pal["acc"] if color2 is None else col(color2)
    if n == 1:
        heads = [(x - 0.2 * s, y + 0.45 * s)]
    else:
        heads = [(x - 0.42 * s, y + 0.45 * s), (x + 0.38 * s, y + 0.3 * s)]
    ms = []
    for hx, hy in heads:
        ms.append(ellipse(hx, hy, 0.2 * s, 0.14 * s, -25))
        ms.append(rect(hx + 0.13 * s, hy - 0.85 * s, hx + 0.2 * s, hy - 0.02 * s))
    if n == 1:
        hx, hy = heads[0]
        ms.append(taper(bezier((hx + 0.17 * s, hy - 0.85 * s), (hx + 0.5 * s, hy - 0.6 * s), (hx + 0.55 * s, hy - 0.4 * s), (hx + 0.42 * s, hy - 0.2 * s)), 0.05 * s, 0.015))
    else:
        (x0, y0), (x1, y1) = heads
        ms.append(poly([(x0 + 0.13 * s, y0 - 0.85 * s), (x1 + 0.2 * s, y1 - 0.85 * s), (x1 + 0.2 * s, y1 - 0.68 * s), (x0 + 0.13 * s, y0 - 0.68 * s)]))
    m = union(*ms)
    if tilt:
        pass
    c.glow(m, color, 0.16, 1.0)
    c.glow(m, color2, 0.05, 0.6)
    c.outline(m, 0.02, darken(color, 0.85), 0.8)
    c.shaded(m, lighten(vivid(color), 0.15), "gloss", hi=WHITE, bevel=0.03)


def m_fox_mask(c, pal, s=1.0, x=0.0, y=0.0, hearts=False, **_):
    """A white kitsune mask with red markings."""
    tf = Tf(s, x, y, 0)
    face = poly(tf.p([(-0.62, -0.25), (-0.55, -0.85), (-0.22, -0.42), (0.22, -0.42), (0.55, -0.85), (0.62, -0.25),
                      (0.48, 0.25), (0.12, 0.72), (0, 0.78), (-0.12, 0.72), (-0.48, 0.25)]))
    c.glow(face, pal["main"], 0.16, 0.9)
    c.shadow(face)
    c.outline(face, 0.025)
    c.shaded(face, (248, 244, 236), "gloss", bevel=0.06)
    red = col((215, 40, 30))
    ears = union(poly(tf.p([(-0.5, -0.35), (-0.5, -0.7), (-0.3, -0.42)])), poly(tf.p([(0.5, -0.35), (0.5, -0.7), (0.3, -0.42)])))
    c.over(ears, red)
    for sx in (-1, 1):
        eye = taper(tf.p([(sx * 0.12, -0.05), (sx * 0.3, -0.12), (sx * 0.45, -0.22)]), 0.02, 0.05)
        c.over(eye, (20, 10, 14))
        c.over(taper(tf.p([(sx * 0.15, 0.08), (sx * 0.35, 0.04), (sx * 0.5, -0.05)]), 0.012, 0.03), red)
    c.over(taper(tf.p([(0, -0.38), (0, -0.15)]), 0.04, 0.01), red)
    c.over(ellipse(*tf.pt(0, 0.62), 0.06 * s, 0.04 * s), (20, 10, 14))
    if hearts:
        for hx, hy, hs in ((0.62, -0.55, 0.22), (0.78, -0.2, 0.15), (-0.7, 0.45, 0.16)):
            m_heart(c, pal, s=hs, x=hx, y=hy, color=(255, 90, 160))


def m_heart(c, pal, s=1.0, x=0.0, y=0.0, color=None, **_):
    color = pal["main"] if color is None else col(color)
    pts = []
    for i in range(60):
        t = i / 60 * 2 * math.pi
        px = 16 * math.sin(t) ** 3
        py = -(13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t))
        pts.append((x + px / 17 * s, y + py / 17 * s))
    m = poly(pts)
    c.glow(m, color, 0.1, 0.9)
    c.outline(m, 0.015, darken(color, 0.8), 0.8)
    c.shaded(m, color, "gloss", hi=WHITE, bevel=0.04)


def m_fox_tails(c, pal, s=1.0, x=0.0, y=0.0, n=5, **_):
    color = pal["main"]
    for i in range(n):
        a = -90 + (i - (n - 1) / 2) * 28
        tf = Tf(s, x, y + 0.6 * s, a)
        path = tf.p(bezier((0, 0), (0.5, 0.25), (0.9, -0.2), (1.25, 0.05)))
        m = taper(path, 0.06, 0.02, w_mid=0.2)
        tip = taper(path[-12:], 0.12, 0.02)
        c.glow(m, color, 0.1, 0.6)
        c.outline(m, 0.015)
        c.shaded(m, (250, 245, 235), "matte", bevel=0.05)
        c.energy(inter(tip, m), color, core=0.6, halo=0.08)


def m_scarab(c, pal, s=1.0, x=0.0, y=0.0, material="bronze", glow=True, wings=False, sun=False, **_):
    tf = Tf(s, x, y, 0)
    if sun:
        disk = circle(*tf.pt(0, -0.62), 0.3 * s)
        c.energy(disk, (255, 170, 60), core=0.6, halo=0.15)
    if wings:
        for sx in (-1, 1):
            wm = poly(tf.p([(sx * 0.2, -0.15), (sx * 0.95, -0.45), (sx * 1.0, -0.2), (sx * 0.85, 0.1), (sx * 0.25, 0.15)]))
            c.mat(wm, "faience", outline=0.015)
            for k in range(3):
                c.over(line(tf.p([(sx * (0.35 + k * 0.18), -0.1), (sx * (0.45 + k * 0.18), 0.08)]), 0.02), (10, 30, 60), 0.6)
    legs = []
    for sx in (-1, 1):
        for ly in (-0.1, 0.12, 0.32):
            legs.append(line(tf.p([(sx * 0.2, ly), (sx * 0.48, ly + 0.05), (sx * 0.55, ly + 0.2)]), 0.04 * s))
    legs = union(*legs)
    c.over(dilate(legs, 0.015), (10, 6, 4))
    c.over(legs, (40, 26, 14))
    body = ellipse(*tf.pt(0, 0.12), 0.34 * s, 0.42 * s)
    head = ellipse(*tf.pt(0, -0.38), 0.2 * s, 0.14 * s)
    m = union(body, head)
    if glow:
        c.glow(m, pal["main"], 0.18, 0.8)
    c.mat(m, material, glow=None)
    c.over(line(tf.p([(0, -0.18), (0, 0.5)]), 0.02), (20, 12, 6), 0.8)
    c.over(line(tf.p([(-0.3, -0.18), (0.3, -0.18)]), 0.02), (20, 12, 6), 0.8)
    c.screen(ellipse(*tf.pt(-0.12, 0.0), 0.06 * s, 0.16 * s), WHITE, 0.35)


def m_web(c, pal, s=1.0, x=0.0, y=0.0, color=None, spokes=8, rings=4, maze=False, **_):
    color = pal["main"] if color is None else col(color)
    ms = []
    for i in range(spokes):
        a = math.radians(i * 360 / spokes + 10)
        ms.append(line([(x, y), (x + math.cos(a) * 0.95 * s, y + math.sin(a) * 0.95 * s)], 0.025 * s))
    for k in range(1, rings + 1):
        r = k / rings * 0.88 * s
        pts = []
        for i in range(spokes + 1):
            a = math.radians(i * 360 / spokes + 10)
            pts.append((x + math.cos(a) * r, y + math.sin(a) * r))
        sag = []
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            mx, my = (ax + bx) / 2, (ay + by) / 2
            sag += bezier((ax, ay), (mx * 0.92 + x * 0.08, my * 0.92 + y * 0.08), (bx, by), n=8)
        ms.append(line(sag, 0.02 * s))
    m = union(*ms)
    if maze:
        gaps = union(*[circle(x + math.cos(math.radians(a)) * r * s, y + math.sin(math.radians(a)) * r * s, 0.08 * s)
                       for a, r in ((30, 0.44), (150, 0.66), (260, 0.22), (300, 0.88))])
        m = sub(m, gaps)
    c.glow(m, color, 0.1, 0.9)
    c.screen(m, lighten(vivid(color), 0.4), 1.0)


def m_needle(c, pal, s=1.0, x=0.0, y=0.0, a=-45, thread=True, **_):
    tf = Tf(s, x, y, a)
    if thread:
        pts = tf.p(bezier((-0.55, 0), (-1.0, 0.6), (-0.2, 0.9), (-0.9, 1.25)))
        th = line(tf.p([(-0.4, 0), (-0.55, 0)]) + pts, 0.04 * s)
        c.glow(th, pal["main"], 0.08, 0.9)
        c.over(th, vivid(pal["main"]))
    nd = poly(tf.p([(0.8, 0), (-0.5, -0.06), (-0.62, 0), (-0.5, 0.06)]))
    eye_ = ellipse(*tf.pt(-0.48, 0), 0.06 * s, 0.022 * s, a)
    nd = sub(nd, eye_)
    c.glow(nd, WHITE, 0.08, 0.5)
    c.mat(nd, "silver", outline=0.015)
    sparkle(c, *tf.pt(0.75, 0), 0.14, WHITE)


def m_spindle(c, pal, s=1.0, x=0.0, y=0.0, **_):
    tf = Tf(s, x, y, 0)
    shaft = trect(tf, -0.05, -0.95, 0.05, 0.85)
    whorl = ellipse(*tf.pt(0, 0.55), 0.3 * s, 0.1 * s)
    c.mat(shaft, "wood")
    yarn = ellipse(*tf.pt(0, -0.15), 0.3 * s, 0.48 * s)
    c.glow(yarn, pal["main"], 0.14, 0.8)
    c.outline(yarn, 0.02)
    c.shaded(yarn, pal["main"], "matte", bevel=0.08, spec=0.3)
    for k in range(7):
        yy = -0.55 + k * 0.13
        c.over(inter(line(tf.p([(-0.4, yy - 0.08), (0.4, yy + 0.08)]), 0.018), yarn), darken(pal["main"], 0.45), 0.7)
    c.mat(whorl, "bronze")
    thread = line(tf.p(bezier((0.25, -0.2), (0.7, -0.1), (0.6, 0.5), (0.95, 0.85))), 0.025)
    c.glow(thread, pal["main"], 0.06, 0.8)
    c.over(thread, vivid(pal["main"]))


def m_snap(c, pal, s=1.0, **_):
    color = pal["main"]
    left = taper(bezier((-0.95, 0.35), (-0.6, 0.0), (-0.35, 0.25), (-0.12, -0.05)), 0.04, 0.02)
    right = taper(bezier((0.12, 0.05), (0.35, -0.25), (0.6, 0.1), (0.95, -0.35)), 0.02, 0.04)
    m = union(left, right)
    c.glow(m, color, 0.1, 1)
    c.over(m, vivid(color))
    c.screen(m, WHITE, 0.25)
    sparkle(c, 0, 0, 0.42, lighten(color, 0.5))
    for a in range(0, 360, 45):
        tf = Tf(1, 0, 0, a)
        c.screen(taper(tf.p([(0.22, 0), (0.48, 0)]), 0.03, 0.004), lighten(color, 0.6), 0.9)
    for sx, sy in ((-0.6, 0.6), (0.62, -0.62)):
        m_spindle(c, pal, s=0.28, x=sx, y=sy)


def m_sword(c, pal, s=1.0, x=0.0, y=0.0, a=-45, material="steel", curve=0.0, hilt="bronze", length=1.45, w=0.1, glow=None, guard=0.28, **_):
    tf = Tf(s, x, y, a)
    blade = poly(tf.p([(p[0] - 0.4, p[1]) for p in blade_pts(length, w, 0.2, curve)]))
    guard_m = poly(tf.p([(-0.46, -guard), (-0.36, -guard), (-0.36, guard), (-0.46, guard)]))
    grip = poly(tf.p([(-0.85, -0.05), (-0.46, -0.05), (-0.46, 0.05), (-0.85, 0.05)]))
    pommel = circle(*tf.pt(-0.9, 0), 0.08 * s)
    c.mat(blade, material, glow=pal["main"] if glow is None else glow, bevel=0.03)
    c.screen(inter(line(tf.p([(-0.3, 0), (length - 0.6, -curve * 0.18)]), 0.016), blade), WHITE, 0.5)
    c.mat(grip, "darkleather")
    c.mat(union(guard_m, pommel), hilt)


def m_katana(c, pal, s=1.0, x=0.0, y=0.0, a=-50, **kw):
    tf = Tf(s, x, y, a, sy=kw.get("sy"))
    blade = poly(tf.p([(p[0] - 0.35, p[1]) for p in blade_pts(1.45, 0.065, 0.12, 0.45)]))
    tsuba = ellipse(*tf.pt(-0.38, 0), 0.05 * s, 0.17 * s, a)
    grip = poly(tf.p([(-0.95, -0.055), (-0.4, -0.055), (-0.4, 0.055), (-0.95, 0.055)]))
    c.mat(blade, "steel", glow=kw.get("glow", pal["main"]), bevel=0.025)
    c.screen(inter(line(tf.p([(-0.3, 0.03), (0.9, -0.1)]), 0.012), blade), WHITE, 0.55)
    c.mat(grip, "lacquer_black")
    for i in range(5):
        c.over(line(tf.p([(-0.9 + i * 0.1, -0.05), (-0.85 + i * 0.1, 0.05)]), 0.018), (200, 190, 170), 0.8)
    c.mat(tsuba, "gold")


def m_dagger(c, pal, s=1.0, x=0.0, y=0.0, a=-45, material="darksteel", glow=None, **_):
    m_sword(c, pal, s=s * 0.8, x=x, y=y, a=a, material=material, length=1.1, w=0.13, hilt="silver", glow=glow, guard=0.22)


def m_axe(c, pal, s=1.0, x=0.0, y=0.0, a=-40, double=False, material="steel", **_):
    tf = Tf(s, x, y, a)
    haft = poly(tf.p([(-0.95, -0.05), (0.75, -0.05), (0.75, 0.05), (-0.95, 0.05)]))
    c.mat(haft, "wood", tex=0.3)
    heads = [1] if not double else [1, -1]
    ms = []
    for sy in heads:
        pts = [(0.35, 0), (0.42, -0.1 * sy)]
        pts += [(0.42 + 0.0, -0.1 * sy)] + [(px, py * sy) for px, py in bezier((0.2, -0.25), (0.15, -0.55), (0.35, -0.72), (0.4, -0.75))]
        pts += [(px, py * sy) for px, py in bezier((0.4, -0.75), (0.75, -0.6), (0.95, -0.45), (0.95, -0.25))]
        pts += [(0.62, -0.08 * sy), (0.65, 0)]
        ms.append(poly(tf.p(pts)))
    head = union(*ms)
    c.mat(head, material, glow=pal["main"], bevel=0.04)
    edge = inter(dilate(head, 0.0) - erode(head, 0.03), head)
    c.screen(edge * ramp(tf.pt(0.5, 0), tf.pt(0.2, -0.7)), WHITE, 0.4)
    c.mat(poly(tf.p([(0.3, -0.12), (0.7, -0.12), (0.7, 0.12), (0.3, 0.12)])), "darksteel")


def m_hammer(c, pal, s=1.0, x=0.0, y=0.0, a=-40, material="iron", scarab=False, **_):
    tf = Tf(s, x, y, a)
    haft = poly(tf.p([(-0.95, -0.055), (0.6, -0.055), (0.6, 0.055), (-0.95, 0.055)]))
    c.mat(haft, "wood", tex=0.3)
    head = poly(tf.p([(0.35, -0.55), (0.85, -0.5), (0.85, 0.5), (0.35, 0.55)]))
    c.mat(head, material, glow=pal["main"], bevel=0.05)
    bands = union(poly(tf.p([(0.33, -0.57), (0.43, -0.57), (0.43, 0.57), (0.33, 0.57)])),
                  poly(tf.p([(0.77, -0.52), (0.87, -0.52), (0.87, 0.52), (0.77, 0.52)])))
    c.mat(bands, "bronze", shadow=False)
    if scarab:
        cx, cy = tf.pt(0.6, 0)
        m_scarab(c, pal, s=0.28 * s, x=cx, y=cy, material="gold", glow=False)


def m_spear(c, pal, s=1.0, x=0.0, y=0.0, a=-45, material="steel", ice=False, **_):
    tf = Tf(s, x, y, a)
    shaft = poly(tf.p([(-1.15, -0.035), (0.6, -0.035), (0.6, 0.035), (-1.15, 0.035)]))
    head = poly(tf.p([(0.55, 0), (0.7, -0.11), (1.15, 0), (0.7, 0.11)]))
    if ice:
        c.glow(union(shaft, head), pal["main"], 0.15, 1.0)
        c.mat(shaft, "crystal", bevel=0.02)
        c.mat(head, "crystal", bevel=0.03)
        for t in (-0.6, -0.1, 0.35):
            px, py = tf.pt(t, 0)
            sparkle(c, px, py, 0.08, WHITE, 0.7)
    else:
        c.mat(shaft, "wood")
        c.mat(head, material, glow=pal["main"])


def m_bow(c, pal, s=1.0, x=0.0, y=0.0, a=0, **_):
    tf = Tf(s, x, y, a)
    limb = taper(tf.p(bezier((-0.15, -0.9), (0.55, -0.6), (0.55, 0.6), (-0.15, 0.9))), 0.03, 0.03, w_mid=0.07)
    string = line(tf.p([(-0.15, -0.9), (-0.15, 0.9)]), 0.015)
    c.screen(string, (240, 240, 230), 0.9)
    c.mat(limb, "darkwood", glow=pal["main"])


def m_arrow(c, pal, s=1.0, x=0.0, y=0.0, a=-45, material="steel", stone=False, **_):
    tf = Tf(s, x, y, a)
    shaft = line(tf.p([(-0.85, 0), (0.55, 0)]), 0.05 * s)
    head = poly(tf.p([(0.45, -0.15), (0.95, 0), (0.45, 0.15), (0.52, 0)]))
    fl = union(poly(tf.p([(-0.85, 0), (-0.6, 0), (-0.75, -0.18), (-0.98, -0.18)])), poly(tf.p([(-0.85, 0), (-0.6, 0), (-0.75, 0.18), (-0.98, 0.18)])))
    if stone:
        c.glow(union(shaft, head), pal["main"], 0.12, 0.6)
        c.mat(shaft, "stone", tex=0.5, seed=4)
        c.mat(head, "stone", tex=0.5, seed=5)
        c.mat(fl, "stone", tex=0.5, seed=6)
        for t in (-0.3, 0.1, 0.5):
            px, py = tf.pt(t, 0)
            c.over(line([(px - 0.03, py - 0.04), (px + 0.03, py + 0.03)], 0.012), (40, 40, 44), 0.8)
    else:
        c.mat(shaft, "wood")
        c.mat(head, material, glow=pal["main"])
        c.mat(fl, "cloth_red")


def m_fan(c, pal, s=1.0, n=5, spread=70, a=-45, kind="blade", **_):
    """A fan of projectiles spreading from the lower left."""
    color = pal["main"]
    for i in range(n):
        ang = a + (i - (n - 1) / 2) * spread / max(n - 1, 1)
        tf = Tf(s, -0.55, 0.55, ang)
        bx, by = tf.pt(1.05, 0)
        trail(c, Tf(s, bx, by, ang), color, -0.15, -0.95, 0.05, 0.0, k=0.6, glow=False)
        if kind == "blade":
            m = poly(Tf(s * 0.55, bx, by, ang).p([(0.4, 0), (-0.1, -0.12), (-0.3, 0), (-0.1, 0.12)]))
            c.glow(m, color, 0.08, 0.9)
            c.mat(m, "darksteel", outline=0.012, shadow=False)
            c.screen(m * 0.4, color, 0.6)
        else:
            c.energy(circle(bx, by, 0.09 * s), color, halo=0.08)


def m_slash(c, pal, s=1.0, x=0.0, y=0.0, a=0, n=1, color=None, r=0.72, sweep=150, w=0.13, gap=0.22, claw=False, **_):
    """Crescent slash arcs (n of them; claw makes parallel straight rakes)."""
    color = pal["main"] if color is None else col(color)
    for i in range(n):
        if claw:
            off = (i - (n - 1) / 2) * gap
            tf = Tf(s, x, y, a)
            path = tf.p(bezier((-0.75, off - 0.2), (-0.25, off - 0.05), (0.25, off + 0.05), (0.8, off + 0.25)))
            m = taper(path, 0.005, 0.005, w_mid=w * 0.6)
        else:
            rr = r * s * (1 - i * 0.18)
            a0 = a - sweep / 2 + i * 25
            pts = arc_pts(x, y + i * gap * s * 0.3, rr, a0, a0 + sweep, 40)
            m = taper(pts, 0.004, 0.004, w_mid=w * s * (1 - 0.2 * i))
        c.glow(m, color, 0.12, 1.0)
        c.energy(m, color, core=0.95, halo=0.05, inner=0.015)


def m_cone(c, pal, s=1.0, angle=70, a=-45, color=None, cracks=False, waves=0, spikes=False, **_):
    """A cone blast spreading from the lower left toward a."""
    color = pal["main"] if color is None else col(color)
    ox, oy = -0.78, 0.78
    tf = Tf(s, ox, oy, a)
    L = 2.0
    pts = [(0, 0)] + [(math.cos(math.radians(t)) * L, math.sin(math.radians(t)) * L) for t in np.linspace(-angle / 2, angle / 2, 30)]
    m = poly(tf.p(pts))
    fade = np.clip(1 - ramp((ox, oy), tf.pt(L, 0)) * 0.9, 0, 1)
    c.glow(m * fade, color, 0.12, 0.6)
    c.screen(m * fade * 0.55, vivid(color), 0.9)
    for k in range(3 + waves):
        rr = 0.55 + k * 0.42
        arc = arc_pts(0, 0, rr, -angle / 2 + 4, angle / 2 - 4, 30)
        am = taper(tf.p(arc), 0.004, 0.004, w_mid=0.045 + 0.01 * k)
        c.screen(am, lighten(vivid(color), 0.5), 0.9)
    if cracks:
        rng = np.random.default_rng(2)
        for k in range(5):
            ang = (k - 2) * angle / 5
            pts = [(0.25, 0)]
            for j in range(1, 6):
                pts.append((0.25 + j * 0.32, math.tan(math.radians(ang)) * (0.25 + j * 0.32) + rng.uniform(-0.06, 0.06)))
            cm = taper(tf.p(pts), 0.035, 0.005)
            c.over(dilate(cm, 0.01), (20, 10, 6), 0.8)
            c.screen(cm, lighten(vivid(color), 0.4), 1.0)
    if spikes:
        rng = np.random.default_rng(3)
        for k in range(7):
            ang = (k - 3) * angle / 8 + rng.uniform(-4, 4)
            d = 0.75 + (k % 3) * 0.3
            bx, by = tf.pt(math.cos(math.radians(ang)) * d, math.sin(math.radians(ang)) * d)
            h = 0.42 + rng.random() * 0.25
            sm = poly([(bx - 0.1, by + 0.05), (bx + rng.uniform(-0.05, 0.05), by - h), (bx + 0.1, by + 0.05)])
            c.glow(sm, color, 0.06, 0.6)
            c.mat(sm, "crystal", outline=0.012, shadow=False, bevel=0.025)
    c.energy(circle(ox, oy, 0.1), color, halo=0.12)


def m_shockwave(c, pal, s=1.0, x=0.0, y=0.25, rings=3, color=None, rocks=False, fire=False, **_):
    color = pal["main"] if color is None else col(color)
    for k in range(rings):
        r = (0.35 + k * 0.28) * s
        m = ring(x, y, r, 0.07 * (1 - k * 0.2), 0.42)
        c.glow(m, color, 0.08, 0.9 - k * 0.2)
        c.screen(m, lighten(vivid(color), 0.4), 1 - k * 0.22)
    if rocks:
        rng = np.random.default_rng(9)
        for k in range(9):
            a = rng.uniform(0, 2 * math.pi)
            d = rng.uniform(0.2, 0.85) * s
            rx, ry = x + math.cos(a) * d, y + math.sin(a) * d * 0.42 - rng.uniform(0.2, 0.6)
            rr = rng.uniform(0.05, 0.11)
            rm = poly([(rx + math.cos(t) * rr * rng.uniform(0.7, 1.2), ry + math.sin(t) * rr * rng.uniform(0.7, 1.2)) for t in np.linspace(0, 6.28, 7)[:-1]])
            c.mat(rm, "stone", outline=0.012, shadow=False, bevel=0.02)
    if fire:
        for k in range(7):
            a = k / 7 * 2 * math.pi
            fx, fy = x + math.cos(a) * 0.72 * s, y + math.sin(a) * 0.3 * s
            m_flame(c, pal, s=0.28, x=fx, y=fy - 0.15, tongues=1, color=color)


def m_sigil(c, pal, s=1.0, x=0.0, y=0.25, color=None, star=True, runes=8, pillar=False, **_):
    color = pal["main"] if color is None else col(color)
    ground_ring(c, color, x, y, 0.85 * s, 0.42, 0.05, runes=runes, seed=7)
    if star:
        pts = [(x + math.cos(math.radians(-90 + i * 144)) * 0.6 * s, y + math.sin(math.radians(-90 + i * 144)) * 0.6 * s * 0.42) for i in range(6)]
        c.screen(line(pts, 0.022), lighten(vivid(color), 0.3), 0.9)
    if pillar:
        pm = rect(x - 0.32 * s, -1.3, x + 0.32 * s, y)
        fade = smoothstep(-1.2, y, UY)
        c.screen(pm * fade * 0.35, vivid(color), 1.0)
        c.glow(pm * fade, color, 0.15, 0.5)


def m_shield(c, pal, s=1.0, x=0.0, y=0.0, style="round", material="bronze", emblem=None, reflect=False, energy=False, **_):
    tf = Tf(s, x, y, 0)
    if style == "round":
        m = circle(x, y, 0.72 * s)
    elif style == "kite":
        m = poly(tf.p([(-0.62, -0.7), (0.62, -0.7), (0.6, 0.05), (0, 0.85), (-0.6, 0.05)]))
    elif style == "tower":
        m = trect(tf, -0.55, -0.8, 0.55, 0.8, radius=0.12)
    else:  # heater
        m = poly(tf.p([(-0.62, -0.68)] + bezier((-0.62, 0.0), (-0.5, 0.55), (-0.2, 0.75), (0, 0.88)) + bezier((0, 0.88), (0.2, 0.75), (0.5, 0.55), (0.62, 0.0)) + [(0.62, -0.68)]))
        m = union(m, poly(tf.p([(-0.62, -0.68), (0.62, -0.68), (0.62, 0.0), (-0.62, 0.0)])))
    if energy:
        c.glow(m, pal["main"], 0.18, 1.0)
        c.screen(m * 0.55, vivid(pal["main"]), 0.8)
        c.screen(np.clip(m - erode(m, 0.06), 0, 1), lighten(vivid(pal["main"]), 0.4), 1)
        c.screen(m * np.clip(0.6 - UY - UX, 0, 1) * 0.4, WHITE, 0.6)
    else:
        c.mat(m, material, glow=pal["main"], bevel=0.06)
        inner = erode(m, 0.1)
        c.shaded(inner, darken(pal["trim"], 0.1), "matte", bevel=0.05)
        boss = circle(x, y, 0.18 * s)
        c.mat(boss, material, shadow=False)
    if emblem == "cross":
        em = union(rect(x - 0.06 * s, y - 0.42 * s, x + 0.06 * s, y + 0.42 * s), rect(x - 0.42 * s, y - 0.06 * s, x + 0.42 * s, y + 0.06 * s))
        c.mat(sub(em, circle(x, y, 0.2 * s)), material, shadow=False, outline=0.01)
    if reflect:
        for t in (-0.35, 0.25):
            ar = Tf(1, x + 0.6 * s, y + t * s, 180 + 28)
            c.energy(taper(ar.p([(0, 0), (0.6, 0)]), 0.035, 0.005), pal["main"], halo=0.06)
            ar2 = Tf(1, x + 0.6 * s, y + t * s, 180 - 28)
            c.energy(taper(ar2.p([(0, 0), (-0.55, 0)]), 0.035, 0.005), lighten(pal["main"], 0.3), halo=0.06)


def m_ward(c, pal, s=1.0, x=0.0, y=0.0, color=None, prism=False, leaf=False, hexes=True, **_):
    """A protective bubble / prism ward around a small core."""
    color = pal["main"] if color is None else col(color)
    if prism:
        tri = poly([(x, y - 0.8 * s), (x + 0.72 * s, y + 0.5 * s), (x - 0.72 * s, y + 0.5 * s)])
        c.glow(tri, color, 0.2, 1.0)
        c.over(tri, darken(color, 0.5), 0.6)
        c.screen(poly([(x, y - 0.8 * s), (x + 0.72 * s, y + 0.5 * s), (x, y + 0.2 * s)]), lighten(color, 0.3), 0.7)
        c.screen(poly([(x, y - 0.8 * s), (x - 0.72 * s, y + 0.5 * s), (x, y + 0.2 * s)]), color, 0.45)
        edge = np.clip(tri - erode(tri, 0.035), 0, 1)
        c.screen(edge, WHITE, 0.9)
        # incoming ray reflected
        c.energy(taper([(-1.2, -0.1), (x - 0.4, y - 0.1)], 0.03, 0.05), (255, 255, 255), halo=0.05)
        for k, cc in enumerate(((255, 90, 120), (255, 220, 90), (90, 220, 255))):
            c.energy(taper([(x + 0.36, y - 0.15 + k * 0.08), (1.2, y - 0.5 + k * 0.32)], 0.035, 0.02), cc, halo=0.05, core=0.4)
        return
    m = circle(x, y, 0.78 * s)
    c.glow(m, color, 0.1, 0.5)
    c.screen(m * (1 - radial(x, y, 0.78 * s)) ** 1.5, vivid(color), 0.9)
    c.screen(ring(x, y, 0.76 * s, 0.04), lighten(vivid(color), 0.5), 1)
    if hexes:
        hm = []
        for i in range(-3, 4):
            for j in range(-3, 4):
                hx = x + (i + (j % 2) * 0.5) * 0.24 * s
                hy = y + j * 0.21 * s
                if (hx - x) ** 2 + (hy - y) ** 2 < (0.7 * s) ** 2:
                    pts = [(hx + math.cos(math.radians(30 + 60 * k)) * 0.12 * s, hy + math.sin(math.radians(30 + 60 * k)) * 0.12 * s) for k in range(7)]
                    hm.append(line(pts, 0.012))
        c.screen(union(*hm) * 0.6, lighten(vivid(color), 0.4), 0.8)
    c.screen(ellipse(x - 0.3 * s, y - 0.38 * s, 0.22 * s, 0.1 * s, -35), WHITE, 0.55)
    if leaf:
        m_leaf(c, pal, s=0.45 * s, x=x, y=y + 0.05)


def m_leaf(c, pal, s=1.0, x=0.0, y=0.0, a=-50, color=None, **_):
    color = (110, 220, 120) if color is None else color
    tf = Tf(s, x, y, a)
    m = poly(tf.p(bezier((-0.8, 0), (-0.3, -0.6), (0.4, -0.5), (0.85, 0)) + bezier((0.85, 0), (0.4, 0.5), (-0.3, 0.6), (-0.8, 0))))
    c.outline(m, 0.015)
    c.shaded(m, color, "gloss", bevel=0.06)
    c.over(line(tf.p([(-0.9, 0), (0.7, 0)]), 0.025), darken(color, 0.5), 0.7)


def m_wall(c, pal, s=1.0, color=None, kind="energy", curved=False, **_):
    """A barrier wall seen at an angle."""
    color = pal["main"] if color is None else col(color)
    if curved:
        top = arc_pts(0, 1.0, 1.15, 230, 310, 24)
        bot = [(px, py + 0.75) for px, py in top]
    else:
        top = [(-0.95, -0.25 + t * 0.0) for t in range(1)] + [(0.95, -0.55)]
        top = [(-0.95, -0.35), (0.95, -0.65)]
        bot = [(-0.95, 0.55), (0.95, 0.3)]
    m = poly(top + bot[::-1])
    if kind == "energy":
        c.glow(m, color, 0.16, 0.9)
        c.screen(m * 0.45, vivid(color), 1)
        c.screen(np.clip(m - erode(m, 0.04), 0, 1), lighten(vivid(color), 0.5), 1)
        m_lightning(c, pal, s=0.5, x=-0.35, y=0.0, a=95, seed=2, w=0.05, length=1.6, color=color)
        m_lightning(c, pal, s=0.5, x=0.35, y=-0.1, a=85, seed=8, w=0.05, length=1.6, color=color)
    else:
        mat = "stone" if kind == "stone" else kind
        c.mat(m, mat, glow=color, tex=0.6, seed=12, bevel=0.04)
        # brick courses
        for k in range(1, 4):
            t = k / 4
            pts = [(top[i][0] * (1 - t) + bot[i][0] * t, top[i][1] * (1 - t) + bot[i][1] * t) for i in range(len(top))]
            c.over(inter(line(pts, 0.02), m), (40, 28, 16), 0.6)


def m_dash(c, pal, s=1.0, a=-30, color=None, figure=True, chevrons=2, smoke=False, petals=False, coins=False, sand=False, **_):
    """A dash: a streaking silhouette or chevrons with speed lines."""
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, 0.15, 0.0, a)
    speed_lines(c, color, a, 5, 0.1, 0.0, length=0.9, spread=0.9, back=0.25, w=0.035, k=0.9, seed=4)
    for k in range(chevrons):
        cx = 0.25 + k * 0.35
        m = taper(tf.p([(cx - 0.25, -0.38), (cx + 0.12, 0), (cx - 0.25, 0.38)]), 0.07, 0.07, w_mid=0.09)
        c.energy(m, color, halo=0.1, inner=0.02)
    if smoke:
        for k in range(3):
            px, py = tf.pt(-0.7 + k * 0.25, 0.2 - k * 0.1)
            sm = smoke_mask(px, py, 0.4 - k * 0.08, seed=k)
            c.over(sm, darken(color, 0.75), 0.5)
            c.screen(sm * 0.35, color, 0.6)
    if petals:
        rng = np.random.default_rng(1)
        for k in range(7):
            px, py = tf.pt(-0.9 + rng.random() * 1.2, rng.uniform(-0.6, 0.6))
            pm = ellipse(px, py, 0.08, 0.045, rng.uniform(0, 180))
            c.outline(pm, 0.008)
            c.shaded(pm, (255, 160, 180), "gloss", bevel=0.02)
    if coins:
        rng = np.random.default_rng(2)
        for k in range(5):
            px, py = tf.pt(-0.8 + k * 0.28, rng.uniform(-0.5, 0.5))
            m_coin(c, pal, s=0.14, x=px, y=py, tilt=rng.uniform(-60, 60))
    if sand:
        for k in range(3):
            px, py = tf.pt(-0.55 + k * 0.1, 0.35 + k * 0.05)
            c.over(smoke_mask(px, py, 0.4, seed=k + 5, flat=0.5), (220, 180, 110), 0.6)


def m_blink(c, pal, s=1.0, color=None, sparks=True, **_):
    """Teleport: a faded silhouette and a bright one, a dotted arc between."""
    color = pal["main"] if color is None else col(color)
    m_figure(c, pal, s=0.62, x=-0.5, y=0.25, color=color, ghost=True)
    pts = bezier((-0.4, -0.05), (-0.1, -0.7), (0.3, -0.7), (0.45, -0.25))
    for i in range(0, len(pts), 5):
        c.energy(circle(pts[i][0], pts[i][1], 0.035 + 0.02 * i / len(pts)), color, halo=0.04)
    m_figure(c, pal, s=0.7, x=0.45, y=0.15, color=color)
    if sparks:
        sparkle(c, 0.45, -0.25, 0.3, lighten(color, 0.4))


def m_figure(c, pal, s=1.0, x=0.0, y=0.0, color=None, ghost=False, pose="stand", material=None, **_):
    """A small heroic silhouette (head, shoulders, cape)."""
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, 0)
    head = circle(*tf.pt(0, -0.66), 0.16 * s)
    neck = trect(tf, -0.07, -0.55, 0.07, -0.42)
    torso = poly(tf.p([(-0.36, -0.42), (0.36, -0.42), (0.4, -0.3), (0.24, 0.12), (-0.24, 0.12), (-0.4, -0.3)]))
    shoulders = union(circle(*tf.pt(-0.33, -0.33), 0.1 * s), circle(*tf.pt(0.33, -0.33), 0.1 * s))
    arms = union(taper(tf.p([(-0.36, -0.32), (-0.46, -0.02), (-0.44, 0.22)]), 0.075, 0.055),
                 taper(tf.p([(0.36, -0.32), (0.46, -0.02), (0.44, 0.22)]), 0.075, 0.055))
    hips = poly(tf.p([(-0.25, 0.08), (0.25, 0.08), (0.27, 0.3), (-0.27, 0.3)]))
    legs = union(taper(tf.p([(-0.15, 0.25), (-0.17, 0.55), (-0.2, 0.84)]), 0.1, 0.065),
                 taper(tf.p([(0.15, 0.25), (0.17, 0.55), (0.2, 0.84)]), 0.1, 0.065))
    body = union(neck, torso, shoulders, arms, hips, legs)
    m = union(head, body)
    if ghost:
        c.glow(m, color, 0.1, 0.5)
        c.screen(m * 0.35, vivid(color), 0.9)
        c.screen(np.clip(m - erode(m, 0.03), 0, 1), lighten(vivid(color), 0.3), 0.8)
    elif material:
        c.mat(m, material, glow=color, bevel=0.06)
    else:
        c.glow(m, color, 0.12, 0.9)
        c.outline(m, 0.02, darken(color, 0.9), 0.9)
        c.shaded(m, darken(pal["body"], 0.1), "matte", bevel=0.05)
        c.rim(m, lighten(vivid(color), 0.3), 0.03, 1.0)


def m_leap(c, pal, s=1.0, mountain=True, color=None, **_):
    color = pal["main"] if color is None else col(color)
    if mountain:
        mm = poly([(-1.2, 0.9), (-0.55, -0.05), (-0.35, 0.12), (0.0, -0.45), (0.5, 0.2), (0.75, 0.05), (1.2, 0.9)])
        c.mat(mm, "stone", tex=0.5, seed=3, bevel=0.05, outline=0.015)
        snow = inter(poly([(-0.2, -0.2), (0.0, -0.5), (0.2, -0.2), (0.1, -0.15), (0, -0.25), (-0.1, -0.12)]), mm)
        c.over(snow, (240, 245, 255))
    arc = bezier((-0.85, 0.3), (-0.6, -1.2), (0.4, -1.2), (0.65, 0.35))
    m = taper(arc, 0.02, 0.06)
    c.energy(m, color, halo=0.08)
    head = poly(Tf(1, 0.65, 0.4, 75).p([(0.12, 0), (-0.12, -0.12), (-0.12, 0.12)]))
    c.energy(head, color)
    ground_ring(c, color, 0.62, 0.55, 0.3, 0.38, 0.04)


def m_roll(c, pal, s=1.0, color=None, leaf=False, **_):
    color = pal["main"] if color is None else col(color)
    pts = arc_pts(0, 0, 0.6 * s, -60, 230, 50)
    m = taper(pts, 0.03, 0.12)
    head = poly(Tf(1, *pts[-1], 230 + 90).p([(0.2, 0), (-0.1, -0.2), (-0.1, 0.2)]))
    c.energy(union(m, head), color, halo=0.12)
    pts2 = arc_pts(0, 0, 0.36 * s, 120, 380, 40)
    c.energy(taper(pts2, 0.02, 0.06), lighten(color, 0.2), halo=0.06)
    if leaf:
        m_leaf(c, pal, s=0.35, x=0.0, y=0.0)
    else:
        m_figure(c, pal, s=0.35, x=0, y=0.02, color=color)


def m_hook(c, pal, s=1.0, x=0.0, y=0.0, a=-40, chain=True, color=None, material="darksteel", fire=False, thread=False, **_):
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, a)
    # chain / thread trailing back
    if thread:
        th = line(tf.p(bezier((-1.2, 0.3), (-0.8, -0.2), (-0.4, 0.2), (0.15, 0))), 0.035)
        c.glow(th, color, 0.08, 0.9)
        c.over(th, vivid(color))
    elif chain:
        for i in range(6):
            cx, cy = tf.pt(-0.15 - i * 0.2, 0.05 * math.sin(i))
            lk = ring(cx, cy, 0.075 * s, 0.03, 0.6 if i % 2 else 1.0)
            c.mat(lk, "iron" if not fire else "darksteel", outline=0.01, shadow=False, glow=color if fire else None, glow_k=0.4)
    # hook: shank + curve + barb
    shank = taper(tf.p([(0.0, 0), (0.45, 0)]), 0.06, 0.06)
    curve_pts = tf.p(arc_pts(0.45, 0.28, 0.28, -90, 135, 30))
    hk = union(shank, taper(curve_pts, 0.06, 0.02))
    bx, by = curve_pts[-1]
    barb = poly([(bx, by), (bx + 0.12, by - 0.2), (bx - 0.05, by - 0.02)])
    eye_ = ring(*tf.pt(-0.02, 0), 0.08 * s, 0.035)
    hk = union(hk, barb, eye_)
    c.mat(hk, material, glow=color, glow_k=1.0)
    if fire:
        c.glow(hk, (255, 120, 30), 0.05, 0.8)


def m_whirlpool(c, pal, s=1.0, x=0.0, y=0.05, color=None, sand=False, arms=4, **_):
    color = pal["main"] if color is None else col(color)
    base = (220, 180, 110) if sand else color
    disk = ellipse(x, y, 0.92 * s, 0.6 * s)
    c.over(disk, darken(base, 0.55), 0.6)
    for k in range(arms):
        pts = []
        for i in range(60):
            t = i / 59
            ang = k * 360 / arms + t * 400
            r = 0.9 * (1 - t) ** 0.8 * s
            pts.append((x + math.cos(math.radians(ang)) * r, y + math.sin(math.radians(ang)) * r * 0.62))
        m = taper(pts, 0.07, 0.01)
        c.glow(m, base, 0.06, 0.5)
        c.shaded(m, lighten(base, 0.3), "gloss", hi=WHITE, bevel=0.02)
    c.over(ellipse(x, y, 0.13 * s, 0.08 * s), darken(base, 0.9), 0.9)


def m_wave(c, pal, s=1.0, x=0.0, y=0.0, color=None, big=False, rider=False, sand=False, **_):
    color = pal["main"] if color is None else col(color)
    base = (225, 185, 110) if sand else color
    tf = Tf(s, x, y, 0)
    crest = tf.p(bezier((-1.1, 0.7), (-0.6, -0.1), (0.0, -0.85 if big else -0.6), (0.55, -0.55))
                 + bezier((0.55, -0.55), (0.85, -0.5), (0.9, -0.2), (0.62, -0.1))
                 + bezier((0.62, -0.1), (0.4, -0.25), (0.2, -0.1), (0.35, 0.3))
                 + [(1.2, 0.6), (1.2, 1.2), (-1.1, 1.2)])
    m = poly(crest)
    c.glow(m, base, 0.12, 0.8)
    c.outline(m, 0.02, darken(base, 0.85), 0.8)
    c.shaded(m, base, "gloss", hi=WHITE, bevel=0.07, tex=0.2 if sand else 0)
    foam = taper(tf.p(bezier((-0.4, 0.0), (0.0, -0.65 if big else -0.45), (0.5, -0.62), (0.8, -0.35))), 0.01, 0.03, w_mid=0.05)
    c.over(foam, (250, 252, 255) if not sand else (255, 240, 200), 0.9)
    for k in range(3):
        fx, fy = tf.pt(0.55 + k * 0.12, -0.72 + k * 0.08)
        c.over(circle(fx, fy, 0.04 - k * 0.008), (250, 252, 255), 0.8)
    if rider:
        m_figure(c, pal, s=0.45, x=x - 0.1 * s, y=y - 0.62 * s, color=color)


def m_coin(c, pal, s=1.0, x=0.0, y=0.0, tilt=0, material="gold", mark=True, **_):
    m = ellipse(x, y, 0.6 * s, 0.6 * s * max(0.25, math.cos(math.radians(tilt))), tilt * 0.5)
    c.mat(m, material, outline=0.012, bevel=0.03, shadow=s > 0.3)
    inner = erode(m, 0.05 * s)
    c.shaded(inner, MATERIALS[material][0], "metal", hi=MATERIALS[material][1], bevel=0.02)
    if mark and s > 0.25:
        mk = text_mask("Ω", x, y, 0.7 * s, bold=True)
        c.over(inter(mk, inner), darken(MATERIALS[material][0], 0.45), 0.8)


def m_coins(c, pal, s=1.0, x=0.0, y=0.0, n=6, burst=False, **_):
    if burst:
        c.glow(circle(x, y, 0.5), pal["main"], 0.2, 1)
        for k in range(n):
            a = k / n * 360 + 15
            px, py = x + math.cos(math.radians(a)) * 0.55 * s, y + math.sin(math.radians(a)) * 0.55 * s
            m_coin(c, pal, s=0.25 * s, x=px, y=py, tilt=(k * 37) % 70)
        m_coin(c, pal, s=0.38 * s, x=x, y=y)
        return
    for k in range(n):
        m_coin(c, pal, s=0.36 * s, x=x - 0.15 * s + (k % 2) * 0.05, y=y + 0.5 * s - k * 0.13 * s, tilt=72)
    m_coin(c, pal, s=0.36 * s, x=x + 0.45 * s, y=y + 0.35 * s, tilt=0)


def m_skull(c, pal, s=1.0, x=0.0, y=0.0, material="bone", glow=True, horns=False, **_):
    tf = Tf(s, x, y, 0)
    cran = union(circle(*tf.pt(0, -0.15), 0.55 * s), trect(tf, -0.32, 0.1, 0.32, 0.55, radius=0.1))
    if horns:
        for sx in (-1, 1):
            hm = taper(tf.p(bezier((sx * 0.4, -0.4), (sx * 0.9, -0.5), (sx * 1.0, -0.9), (sx * 0.8, -1.1))), 0.12, 0.01)
            c.mat(hm, "bone", glow=pal["main"] if glow else None)
    c.mat(cran, material, glow=pal["main"] if glow else None, bevel=0.07)
    for sx in (-1, 1):
        c.over(ellipse(*tf.pt(sx * 0.2, -0.1), 0.15 * s, 0.13 * s), (16, 8, 10))
        if glow:
            c.energy(circle(*tf.pt(sx * 0.2, -0.08), 0.05 * s), pal["main"], halo=0.05)
    c.over(poly(tf.p([(0, 0.08), (-0.07, 0.25), (0.07, 0.25)])), (16, 8, 10))
    for k in range(4):
        c.over(trect(tf, -0.22 + k * 0.12, 0.38, -0.18 + k * 0.12, 0.55), (40, 30, 26), 0.8)


def m_lantern(c, pal, s=1.0, x=0.0, y=0.0, color=None, paper=True, **_):
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, 0)
    body = ellipse(*tf.pt(0, 0.05), 0.42 * s, 0.55 * s)
    caps = union(trect(tf, -0.25, -0.58, 0.25, -0.46), trect(tf, -0.25, 0.56, 0.25, 0.68))
    c.glow(body, color, 0.25, 1.0)
    if paper:
        c.over(body, mix(color, (255, 250, 230), 0.45))
        c.screen(body * radial(x, y + 0.05 * s, 0.5 * s), (255, 255, 240), 0.9)
        for k in range(1, 5):
            yy = -0.45 + k * 0.2
            c.over(inter(line(tf.p(arc_pts(0, yy - 0.6, 0.62, 60, 120, 16)), 0.015), body), darken(color, 0.5), 0.45)
    else:
        c.energy(body, color)
    c.mat(caps, "lacquer_black", shadow=False, outline=0.01)
    c.over(line(tf.p([(0, -0.58), (0, -0.85)]), 0.025), (40, 30, 30))


def m_feather(c, pal, s=1.0, x=0.0, y=0.0, a=-50, color=None, **_):
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, a)
    vane = poly(tf.p(bezier((-0.7, 0), (-0.3, -0.35), (0.4, -0.32), (0.95, 0)) + bezier((0.95, 0), (0.4, 0.28), (-0.3, 0.3), (-0.7, 0))))
    c.glow(vane, color, 0.14, 0.8)
    c.outline(vane, 0.015)
    c.shaded(vane, color, "matte", bevel=0.05, spec=0.4)
    for k in range(9):
        t = -0.55 + k * 0.17
        c.over(inter(line(tf.p([(t, 0), (t + 0.15, -0.3)]), 0.012), vane), darken(color, 0.4), 0.6)
        c.over(inter(line(tf.p([(t, 0), (t + 0.15, 0.3)]), 0.012), vane), darken(color, 0.4), 0.6)
    c.over(line(tf.p([(-1.0, 0), (0.9, 0)]), 0.03), lighten(color, 0.6))


def m_hourglass(c, pal, s=1.0, x=0.0, y=0.0, color=None, **_):
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, 0)
    glass = poly(tf.p(bezier((-0.4, -0.65), (-0.4, -0.2), (-0.05, -0.1), (-0.05, 0)) + bezier((-0.05, 0), (-0.05, 0.1), (-0.4, 0.2), (-0.4, 0.65))
                      + bezier((0.4, 0.65), (0.4, 0.2), (0.05, 0.1), (0.05, 0)) + bezier((0.05, 0), (0.05, -0.1), (0.4, -0.2), (0.4, -0.65))))
    c.glow(glass, color, 0.14, 0.6)
    c.over(glass, darken(color, 0.6), 0.5)
    sand_top = inter(glass, poly(tf.p([(-1, -0.3), (1, -0.3), (1, 0), (-1, 0)])))
    sand_bot = inter(glass, poly(tf.p([(-1, 0.35), (0, 0.18), (1, 0.35), (1, 1), (-1, 1)])))
    c.shaded(union(sand_top, sand_bot), (240, 200, 110), "matte", bevel=0.02)
    c.over(line(tf.p([(0, 0), (0, 0.3)]), 0.02), (240, 200, 110))
    c.screen(np.clip(glass - erode(glass, 0.03), 0, 1), lighten(color, 0.5), 0.8)
    caps = union(trect(tf, -0.55, -0.82, 0.55, -0.65, radius=0.04), trect(tf, -0.55, 0.65, 0.55, 0.82, radius=0.04))
    posts = union(trect(tf, -0.5, -0.66, -0.43, 0.66), trect(tf, 0.43, -0.66, 0.5, 0.66))
    c.mat(union(caps, posts), "bronze", shadow=True)


def m_smoke(c, pal, s=1.0, x=0.0, y=0.1, color=None, moon=False, eye=False, **_):
    color = pal["main"] if color is None else col(color)
    if moon:
        m_moon(c, pal, s=0.55, x=0.25, y=-0.45, color=(220, 230, 255))
    for k, (sx, sy, sc) in enumerate(((-0.4, 0.35, 0.8), (0.4, 0.4, 0.75), (0, 0.15, 1.0))):
        sm = smoke_mask(x + sx * s, y + sy * s, sc * s, seed=k + 2)
        c.shadow(sm, 0, 0.03, 0.04, 0.4)
        c.shaded(sm, mix(color, (20, 16, 30), 0.45), "matte", bevel=0.08, spec=0.2)
        c.rim(sm, lighten(vivid(color), 0.3), 0.025, 0.7)
    if eye:
        for sx in (-0.15, 0.15):
            c.energy(ellipse(x + sx, y + 0.05, 0.07, 0.035, 0), pal["acc"], halo=0.06)


def m_potion(c, pal, s=1.0, x=0.0, y=0.0, color=None, tilt=0, emblem=None, **_):
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, tilt)
    flask = union(circle(*tf.pt(0, 0.22), 0.45 * s), trect(tf, -0.13, -0.55, 0.13, -0.05))
    c.glow(flask, color, 0.14, 0.8)
    c.shadow(flask)
    c.outline(flask, 0.022)
    c.shaded(flask, darken(color, 0.55), "gloss", bevel=0.05)
    liquid = inter(circle(*tf.pt(0, 0.22), 0.4 * s), poly(tf.p([(-1, 0.05), (1, 0.05), (1, 1), (-1, 1)])))
    c.shaded(liquid, vivid(color), "gloss", hi=WHITE, bevel=0.04)
    c.screen(liquid * radial(*tf.pt(0, 0.3), 0.4 * s), lighten(color, 0.5), 0.6)
    c.screen(ellipse(*tf.pt(-0.18, 0.05), 0.06 * s, 0.14 * s, tilt + 20), WHITE, 0.7)
    cork = trect(tf, -0.15, -0.72, 0.15, -0.52, radius=0.03)
    c.mat(cork, "wood", shadow=False)
    if emblem == "cross":
        ex, ey = tf.pt(0, 0.28)
        em = union(rect(ex - 0.04 * s, ey - 0.16 * s, ex + 0.04 * s, ey + 0.16 * s), rect(ex - 0.16 * s, ey - 0.04 * s, ex + 0.16 * s, ey + 0.04 * s))
        c.over(dilate(em, 0.012), (20, 50, 30), 0.7)
        c.over(em, WHITE)
    for k in range(3):
        bx, by = tf.pt(-0.1 + k * 0.12, 0.25 + (k % 2) * 0.15)
        c.screen(ring(bx, by, 0.035 * s, 0.012), WHITE, 0.7)


def m_potions3(c, pal, s=1.0, **_):
    for (px, py, tl, cc) in ((-0.55, 0.2, -15, (255, 120, 60)), (0.55, 0.2, 15, (150, 80, 196)), (0.0, -0.05, 0, (120, 220, 90))):
        m_potion(c, pal, s=0.55, x=px, y=py, color=cc, tilt=tl)
    for (qx, qy) in ((-0.62, -0.62), (0.62, -0.62)):
        mk = text_mask("?", qx, qy, 0.38)
        c.glow(mk, pal["main"], 0.06, 0.9)
        c.over(mk, lighten(pal["main"], 0.5))


def m_torii(c, pal, s=1.0, x=0.0, y=0.0, n=1, **_):
    for k in range(n - 1, -1, -1):
        sc = s * (1 - k * 0.22)
        ox, oy = x + k * 0.28 * s, y - k * 0.16 * s
        tf = Tf(sc, ox, oy, 0)
        kasagi = poly(tf.p(bezier((-0.95, -0.62), (-0.4, -0.52), (0.4, -0.52), (0.95, -0.62)) + [(0.88, -0.5), (-0.88, -0.5)]))
        nuki = trect(tf, -0.75, -0.32, 0.75, -0.22)
        posts = union(trect(tf, -0.55, -0.5, -0.42, 0.85), trect(tf, 0.42, -0.5, 0.55, 0.85))
        m = union(kasagi, nuki, posts)
        black = union(poly(tf.p(bezier((-0.97, -0.67), (-0.4, -0.57), (0.4, -0.57), (0.97, -0.67)) + [(0.95, -0.6), (-0.95, -0.6)])))
        if k == 0:
            c.glow(m, pal["main"], 0.16, 0.9)
        c.mat(m, "lacquer_red", outline=0.016, bevel=0.03)
        c.mat(black, "lacquer_black", shadow=False, outline=0.01)


def m_brush(c, pal, s=1.0, strokes=3, seal=False, **_):
    """Sumi ink strokes with a vermilion edge glow."""
    rng = np.random.default_rng(4)
    paths = [bezier((-0.85, -0.45), (-0.3, -0.75), (0.3, -0.2), (0.85, -0.55)),
             bezier((-0.8, 0.1), (-0.2, -0.15), (0.3, 0.35), (0.9, 0.05)),
             bezier((-0.3, 0.85), (-0.25, 0.3), (0.25, 0.25), (0.35, -0.85))][:strokes]
    for p in paths:
        m = taper(p, 0.03, 0.01, w_mid=0.13)
        rough = noise(17)
        m = m * np.clip((rough - 0.25) * 3, 0, 1) ** 0.3
        c.glow(m, pal["main"], 0.1, 0.9)
        c.over(dilate(m, 0.008), vivid(pal["main"]), 0.9)
        c.over(m, (16, 14, 20))
        for _k in range(3):
            i = int(rng.integers(5, len(p) - 5))
            c.over(circle(p[i][0] + rng.uniform(-0.15, 0.15), p[i][1] + rng.uniform(-0.15, 0.15), rng.uniform(0.015, 0.035)), (16, 14, 20))


def m_enso(c, pal, s=1.0, blade=True, **_):
    pts = arc_pts(0, 0, 0.72 * s, -60, 250, 60)
    m = taper(pts, 0.1, 0.01, w_mid=0.08)
    m = m * np.clip((noise(19) - 0.2) * 3, 0, 1) ** 0.3
    c.glow(m, pal["main"], 0.12, 0.8)
    c.over(dilate(m, 0.01), vivid(pal["main"]), 0.8)
    c.over(m, (16, 14, 20))
    if blade:
        m_katana(c, pal, s=0.95, x=0.0, y=0.0, a=-60)


def m_seal(c, pal, s=1.0, x=0.0, y=0.0, **_):
    tf = Tf(s, x, y, -8)
    sq = poly(tf.p([(-0.62, -0.62), (0.62, -0.62), (0.62, 0.62), (-0.62, 0.62)]))
    c.glow(sq, pal["main"], 0.16, 0.9)
    c.shadow(sq)
    c.shaded(sq, (215, 50, 30), "matte", bevel=0.03, tex=0.4, seed=21)
    inner = sub(erode(sq, 0.07), erode(sq, 0.12))
    c.over(inner, (245, 230, 210), 0.9)
    glyph = union(line(tf.p([(-0.3, -0.35), (0.3, -0.35)]), 0.07), line(tf.p([(0, -0.35), (0, 0.38)]), 0.07),
                  line(tf.p([(-0.32, 0.0), (0.32, 0.0)]), 0.06), line(tf.p([(-0.3, 0.38), (0.3, 0.38)]), 0.07),
                  line(tf.p([(-0.3, 0.12), (-0.18, 0.28)]), 0.05), line(tf.p([(0.3, 0.12), (0.18, 0.28)]), 0.05))
    c.over(glyph, (245, 230, 210), 0.95)
    c.multiply(1 - inter(sq, (noise(23) < 0.22).astype(np.float32)) * 0.4)


def m_fist(c, pal, s=1.0, x=0.0, y=0.0, a=0, flame=True, material=None, down=False, **_):
    tf = Tf(s, x, y, a + (90 if down else 0))
    fist = union(trect(tf, -0.35, -0.4, 0.4, 0.38, radius=0.16),
                 trect(tf, -0.8, -0.25, -0.2, 0.25, radius=0.05))
    knuckles = union(*[circle(*tf.pt(0.32, -0.28 + k * 0.19), 0.1 * s) for k in range(4)])
    fist = union(fist, knuckles)
    thumb = trect(tf, -0.1, 0.18, 0.3, 0.38, radius=0.08)
    if flame:
        c.glow(fist, (255, 120, 30), 0.25, 1.0)
        fx, fy = tf.pt(-0.5, 0)
        for k in range(3):
            tr = Tf(s, fx, fy, a + (90 if down else 0) + 180 + (k - 1) * 25)
            m = taper(tr.p(bezier((0, 0), (0.3, -0.1), (0.5, 0.1), (0.75, 0))), 0.18, 0.005)
            c.over(m, vivid(pal["main"]), 0.85)
            c.screen(erode(m, 0.04), (255, 230, 150), 0.8)
    if material:
        c.mat(fist, material, bevel=0.05)
        c.mat(thumb, material, shadow=False, outline=0.012)
    else:
        c.obj(fist, (190, 110, 70), "matte", bevel=0.06)
        wrap = trect(tf, -0.8, -0.27, -0.3, 0.27, radius=0.04)
        c.shaded(wrap, (230, 220, 200), "matte", bevel=0.03)
        for k in range(3):
            c.over(line(tf.p([(-0.75 + k * 0.15, -0.27), (-0.65 + k * 0.15, 0.27)]), 0.015), (140, 120, 100), 0.7)
        c.obj(thumb, (200, 120, 80), "matte", bevel=0.04, outline=0.012, shadow=False)
    for k in range(3):
        c.over(line(tf.p([(0.05, -0.18 + k * 0.19), (0.38, -0.18 + k * 0.19)]), 0.012), (60, 30, 20), 0.6)


def m_lyre(c, pal, s=1.0, x=0.0, y=0.0, burst=False, **_):
    tf = Tf(s, x, y, 0)
    if burst:
        for k in range(16):
            ang = k * 22.5
            ray = taper(Tf(1, x, y, ang).p([(0.45, 0), (1.3, 0)]), 0.05, 0.005)
            c.screen(ray, vivid(pal["main"] if k % 2 else pal["acc"]), 0.6)
    arms = union(taper(tf.p(bezier((-0.35, 0.55), (-0.75, 0.2), (-0.7, -0.5), (-0.45, -0.75))), 0.09, 0.05),
                 taper(tf.p(bezier((0.35, 0.55), (0.75, 0.2), (0.7, -0.5), (0.45, -0.75))), 0.09, 0.05))
    bar = trect(tf, -0.55, -0.68, 0.55, -0.58, radius=0.03)
    base = ellipse(*tf.pt(0, 0.58), 0.42 * s, 0.17 * s)
    frame_ = union(arms, bar, base)
    c.glow(frame_, pal["main"], 0.16, 0.9)
    for k in range(5):
        xx = -0.24 + k * 0.12
        c.screen(line(tf.p([(xx, -0.6), (xx, 0.5)]), 0.016), lighten(pal["acc"], 0.4), 1)
    c.mat(frame_, "gold", outline=0.02)


def m_owl(c, pal, s=1.0, x=0.0, y=0.0, color=None, **_):
    color = pal["main"] if color is None else col(color)
    tf = Tf(s, x, y, 0)
    body = ellipse(*tf.pt(0, 0.2), 0.48 * s, 0.6 * s)
    head = ellipse(*tf.pt(0, -0.38), 0.45 * s, 0.36 * s)
    ears = union(poly(tf.p([(-0.42, -0.5), (-0.4, -0.85), (-0.2, -0.62)])), poly(tf.p([(0.42, -0.5), (0.4, -0.85), (0.2, -0.62)])))
    wings = union(ellipse(*tf.pt(-0.45, 0.25), 0.2 * s, 0.48 * s, 15), ellipse(*tf.pt(0.45, 0.25), 0.2 * s, 0.48 * s, -15))
    m = union(body, head, ears, wings)
    c.glow(m, color, 0.18, 1.0)
    c.outline(m, 0.02, darken(color, 0.85), 0.9)
    c.shaded(m, lighten(color, 0.35), "gloss", hi=WHITE, bevel=0.06)
    c.shaded(wings, color, "gloss", hi=WHITE, bevel=0.04)
    for k in range(3):
        for j in range(3 - k % 2):
            fx, fy = tf.pt(-0.18 + j * 0.18 + (k % 2) * 0.09, 0.1 + k * 0.15)
            c.over(taper([(fx - 0.06, fy - 0.02), (fx, fy + 0.04), (fx + 0.06, fy - 0.02)], 0.012), darken(color, 0.4), 0.5)
    for sx in (-1, 1):
        ex, ey = tf.pt(sx * 0.19, -0.38)
        c.over(circle(ex, ey, 0.15 * s), (240, 250, 255))
        c.energy(circle(ex, ey, 0.08 * s), (255, 210, 80), halo=0.05, core=0.3)
        c.over(circle(ex, ey, 0.04 * s), (10, 10, 20))
    c.mat(poly(tf.p([(-0.07, -0.25), (0.07, -0.25), (0, -0.1)])), "amber", shadow=False, outline=0.01)


def m_crystals(c, pal, s=1.0, x=0.0, y=0.15, n=5, color=None, ring_=False, **_):
    """A cluster (or a ring) of crystal spires."""
    color = pal["main"] if color is None else col(color)
    rng = np.random.default_rng(13)
    if ring_:
        spots = []
        for k in range(n):
            a = k / n * 2 * math.pi + 0.2
            spots.append((x + math.cos(a) * 0.72 * s, y + math.sin(a) * 0.35 * s, 0.45, rng.uniform(-10, 10)))
        spots.sort(key=lambda t: t[1])
        ground_ring(c, color, x, y + 0.05, 0.72 * s, 0.48, 0.035, k=0.6)
    else:
        spots = [(x + (k - (n - 1) / 2) * 0.28 * s, y + 0.45 * s - abs(k - (n - 1) / 2) * 0.05, 1.0 - abs(k - (n - 1) / 2) * 0.22, (k - (n - 1) / 2) * 14) for k in range(n)]
    for (bx, by, h, ang) in spots:
        tf = Tf(s * h, bx, by, ang)
        m = poly(tf.p([(-0.13, 0.0), (-0.13, -0.75), (0, -1.0), (0.13, -0.75), (0.13, 0.0)]))
        c.glow(m, color, 0.08, 0.7)
        c.outline(m, 0.012, darken(color, 0.85), 0.8)
        c.shaded(m, lighten(color, 0.1), "gloss", hi=WHITE, bevel=0.025)
        c.screen(poly(tf.p([(-0.13, 0.0), (-0.13, -0.75), (0, -1.0), (0, 0)])), WHITE, 0.3)


def m_pylon(c, pal, s=1.0, x=0.0, y=0.0, **_):
    tf = Tf(s, x, y, 0)
    rod = poly(tf.p([(-0.06, -0.7), (0.06, -0.7), (0.09, 0.7), (0.0, 0.85), (-0.09, 0.7)]))
    c.mat(rod, "darksteel", glow=pal["main"])
    for k in range(3):
        rr = ring(*tf.pt(0, -0.3 + k * 0.3), 0.15 * s, 0.035, 0.35)
        c.mat(rr, "copper", shadow=False, outline=0.01)
    orb = circle(*tf.pt(0, -0.78), 0.16 * s)
    c.energy(orb, pal["main"], halo=0.18)
    for ang in (-150, -30, -100):
        m_lightning(c, pal, s=0.35, x=x + math.cos(math.radians(ang)) * 0.4 * s, y=y - 0.78 * s + math.sin(math.radians(ang)) * 0.4 * s, a=ang, seed=int(-ang), w=0.05, length=1.1)
    ground_ring(c, pal["main"], x, y + 0.85 * s, 0.35 * s, 0.35, 0.03, k=0.8)


def m_cloud(c, pal, s=1.0, x=0.0, y=-0.25, bolts=2, color=None, snow=False, **_):
    color = pal["main"] if color is None else col(color)
    if bolts:
        for k in range(bolts):
            m_lightning(c, pal, s=0.55, x=x - 0.3 + k * 0.6, y=y + 0.75, a=100 - k * 20, seed=k + 3, color=color, w=0.07, length=1.4)
    if snow:
        rng = np.random.default_rng(3)
        for k in range(9):
            m_snowflake(c, pal, s=0.1 + rng.random() * 0.06, x=rng.uniform(-0.8, 0.8), y=rng.uniform(0.2, 0.9), color=color)
    cm = blob([(x - 0.45 * s, y + 0.08, 0.3 * s), (x, y - 0.12, 0.42 * s), (x + 0.45 * s, y + 0.05, 0.32 * s), (x - 0.15, y + 0.18, 0.3 * s), (x + 0.2, y + 0.18, 0.3 * s)])
    c.shadow(cm, 0, 0.05, 0.05, 0.5)
    c.shaded(cm, mix(color, (60, 66, 90), 0.6), "matte", bevel=0.1, spec=0.3)
    c.rim(cm, lighten(vivid(color), 0.4), 0.03, 0.9)


def m_eruption(c, pal, s=1.0, color=None, fire=False, **_):
    """Rock spikes bursting up from a cracked circle."""
    color = pal["main"] if color is None else col(color)
    ground_ring(c, color, 0, 0.5, 0.82, 0.36, 0.05)
    c.over(ellipse(0, 0.5, 0.78, 0.28), darken(color, 0.7), 0.6)
    c.glow(ellipse(0, 0.5, 0.5, 0.18), color, 0.12, 1)
    rng = np.random.default_rng(6)
    for k, (bx, h, w) in enumerate(((-0.45, 0.75, 0.16), (0.42, 0.85, 0.17), (-0.05, 1.2, 0.22), (0.18, 0.6, 0.12), (-0.25, 0.55, 0.12))):
        by = 0.55 + rng.uniform(-0.05, 0.05)
        m = poly([(bx - w, by), (bx - w * 0.3, by - h * 0.6), (bx + rng.uniform(-0.05, 0.05), by - h), (bx + w * 0.4, by - h * 0.5), (bx + w, by)])
        c.mat(m, "stone", glow=color, glow_k=0.5, tex=0.5, seed=k, bevel=0.03, outline=0.014)
        c.screen(inter(line([(bx, by), (bx + 0.02, by - h * 0.7)], 0.02), m), vivid(color), 0.8)
    if fire:
        for fx in (-0.62, 0.62):
            m_flame(c, pal, s=0.35, x=fx, y=0.2, tongues=1)


def m_burrow(c, pal, s=1.0, **_):
    hole = ellipse(0, 0.35, 0.65, 0.25)
    mound = poly([(-0.95, 0.5)] + bezier((-0.95, 0.5), (-0.6, -0.15), (0.6, -0.15), (0.95, 0.5)) + [(0.95, 0.6), (-0.95, 0.6)])
    c.mat(mound, "stone", tex=0.8, seed=31, bevel=0.06)
    c.over(hole, (20, 14, 10))
    c.glow(hole, pal["main"], 0.1, 0.5)
    rng = np.random.default_rng(4)
    for k in range(7):
        a = math.radians(200 + k * 20)
        px, py = math.cos(a) * 0.8, -0.1 + math.sin(a) * 0.5
        rm = circle(px, py, 0.05 + rng.random() * 0.05)
        c.mat(rm, "stone", outline=0.01, shadow=False, bevel=0.02)
    for sx in (-1, 1):
        c.energy(taper(bezier((sx * 0.3, -0.15), (sx * 0.4, -0.6), (sx * 0.6, -0.7), (sx * 0.8, -0.75)), 0.04, 0.005), pal["main"], halo=0.06)
    c.energy(poly([(-0.12, -0.25), (0.12, -0.25), (0.12, -0.55), (0.25, -0.55), (0, -0.82), (-0.25, -0.55), (-0.12, -0.55)]), pal["main"], halo=0.08)


def m_aura(c, pal, s=1.0, color=None, gem=True, **_):
    color = pal["main"] if color is None else col(color)
    for k in range(3):
        m = ring(0, 0.3, 0.85 - k * 0.2, 0.05, 0.42)
        c.glow(m, color, 0.08, 0.7)
        c.screen(m, lighten(vivid(color), 0.3), 0.9 - k * 0.2)
    pillar = ellipse(0, -0.1, 0.62, 0.95)
    c.screen(pillar * (1 - radial(0, -0.1, 0.9)) * smoothstep(0.6, -0.9, UY) * 0.8, vivid(color), 0.7)
    if gem:
        gm = poly([(0, -0.62), (0.32, -0.2), (0, 0.22), (-0.32, -0.2)])
        c.glow(gm, color, 0.18, 1)
        c.mat(gm, "crystal", hi=WHITE, glow=None, bevel=0.03)
        c.screen(gm * 0.5, color, 0.8)
    for sx in (-0.62, 0.62):
        ar = poly([(sx - 0.08, 0.0), (sx + 0.08, 0.0), (sx + 0.08, 0.18), (sx + 0.16, 0.18), (sx, 0.38), (sx - 0.16, 0.18), (sx - 0.08, 0.18)])
        c.energy(ar, color, halo=0.06)


def m_tether(c, pal, s=1.0, color=None, **_):
    color = pal["main"] if color is None else col(color)
    p0, p1 = (-0.6, 0.45), (0.6, -0.45)
    path = bezier(p0, (-0.1, 0.55), (0.1, -0.55), p1)
    c.energy(line(path, 0.06), color, halo=0.12)
    for (px, py) in (p0, p1):
        m_figure(c, pal, s=0.42, x=px, y=py, color=color)
    for k in range(3):
        i = 8 + k * 10
        m_heart(c, pal, s=0.12, x=path[i][0], y=path[i][1], color=lighten(color, 0.3))


def m_mirror_fox(c, pal, s=1.0, **_):
    def fox(x, ghost):
        tf = Tf(0.8, x, 0.1, 0)
        head = poly(tf.p([(-0.42, -0.2), (-0.35, -0.75), (-0.12, -0.42), (0.12, -0.42), (0.35, -0.75), (0.42, -0.2), (0.25, 0.2), (0, 0.45), (-0.25, 0.2)]))
        body = ellipse(*tf.pt(0, 0.6), 0.3 * 0.8, 0.35 * 0.8)
        m = union(head, body)
        if ghost:
            c.glow(m, pal["main"], 0.1, 0.7)
            c.screen(m * 0.45, vivid(pal["main"]), 0.9)
            c.screen(np.clip(m - erode(m, 0.03), 0, 1), lighten(vivid(pal["main"]), 0.4), 1)
        else:
            c.obj(m, (248, 244, 236), "gloss", glow=pal["main"], bevel=0.05)
            c.over(union(poly(tf.p([(-0.33, -0.3), (-0.31, -0.62), (-0.18, -0.42)])), poly(tf.p([(0.33, -0.3), (0.31, -0.62), (0.18, -0.42)]))), (215, 40, 30))
            for sx in (-1, 1):
                c.over(taper(tf.p([(sx * 0.08, -0.1), (sx * 0.28, -0.2)]), 0.015, 0.04), (20, 10, 14))
    fox(0.42, True)
    fox(-0.38, False)
    c.screen(line([(0.02, -0.95), (0.02, 0.95)], 0.02), lighten(pal["main"], 0.5), 0.7)


def m_swap(c, pal, s=1.0, **_):
    color = pal["main"]
    top = taper(arc_pts(0, 0.05, 0.62, 200, 340, 30), 0.03, 0.08)
    bot = taper(arc_pts(0, -0.05, 0.62, 20, 160, 30), 0.03, 0.08)
    for m, (hx, hy), ang in ((top, arc_pts(0, 0.05, 0.62, 200, 340, 30)[-1], 340 + 90), (bot, arc_pts(0, -0.05, 0.62, 20, 160, 30)[-1], 160 + 90)):
        head = poly(Tf(1, hx, hy, ang).p([(0.18, 0), (-0.1, -0.17), (-0.1, 0.17)]))
        c.energy(union(m, head), color, halo=0.1)
    m_figure(c, pal, s=0.4, x=-0.32, y=0.05, color=color)
    m_figure(c, pal, s=0.4, x=0.32, y=0.05, color=color, ghost=True)


def m_waltz(c, pal, s=1.0, **_):
    color = pal["main"]
    for k in range(2):
        pts = []
        for i in range(60):
            t = i / 59
            ang = k * 180 + t * 330
            r = 0.25 + t * 0.55
            pts.append((math.cos(math.radians(ang)) * r, math.sin(math.radians(ang)) * r * 0.75))
        c.energy(taper(pts, 0.01, 0.05), color if k == 0 else pal["acc"], halo=0.08)
    m_notes(c, pal, s=0.35, x=0.05, y=-0.05, n=1)


def m_crescendo(c, pal, s=1.0, **_):
    color = pal["main"]
    hp = union(taper([(-0.85, 0.15), (0.85, -0.45)], 0.015, 0.045), taper([(-0.85, 0.2), (0.85, 0.75)], 0.015, 0.045))
    c.energy(hp, color, halo=0.1)
    m_notes(c, pal, s=0.35, x=-0.35, y=-0.35, n=1, color=pal["acc"])
    m_notes(c, pal, s=0.45, x=0.4, y=0.0, n=1, color=pal["acc"])
    c.energy(poly([(0.55, -0.55), (0.8, -0.85), (1.0, -0.55), (0.86, -0.55), (0.86, -0.3), (0.74, -0.3), (0.74, -0.55)]), color, halo=0.06)


def m_discord(c, pal, s=1.0, **_):
    m_cone(c, pal, angle=80, a=-40, waves=0)
    rng = np.random.default_rng(8)
    for k, (px, py) in enumerate(((-0.05, -0.2), (0.4, 0.15), (0.35, -0.55))):
        m_notes(c, pal, s=0.28, x=px, y=py, n=1 + (k % 2))
        crack = taper([(px - 0.2, py - 0.25), (px - 0.05, py - 0.05), (px - 0.12, py + 0.05), (px + 0.1, py + 0.3)], 0.02, 0.005)
        c.over(crack, (20, 10, 20), 0.9)


def m_chorus(c, pal, s=1.0, **_):
    ground_ring(c, pal["main"], 0, 0.3, 0.82, 0.42, 0.04)
    m_figure(c, pal, s=0.5, x=0, y=0.0)
    for k in range(5):
        a = math.radians(-90 + (k - 2) * 42)
        px, py = math.cos(a) * 0.72, -0.05 + math.sin(a) * 0.6
        m_notes(c, pal, s=0.22, x=px, y=py, n=1, color=pal["main"] if k % 2 else pal["acc"])


def m_starburst(c, pal, s=1.0, x=0.0, y=0.0, color=None, rays=16, **_):
    """A blinding flash (white burst)."""
    color = pal["main"] if color is None else col(color)
    ms = []
    for k in range(rays):
        ang = k * 360 / rays
        L = 1.05 if k % 2 == 0 else 0.6
        ms.append(taper(Tf(s, x, y, ang).p([(0.1, 0), (L, 0)]), 0.07, 0.003))
    m = union(*ms)
    c.glow(m, color, 0.2, 1)
    c.screen(m, lighten(vivid(color), 0.4), 1)
    c.energy(circle(x, y, 0.3 * s), color, halo=0.25, core=1)
    sparkle(c, x, y, 0.75 * s, WHITE)


def m_cleanse(c, pal, s=1.0, **_):
    ground_ring(c, pal["main"], 0, 0.5, 0.8, 0.36, 0.04)
    m_starburst(c, pal, s=0.8, x=0, y=-0.1, color=pal["main"])
    for k in range(5):
        a = -60 + k * 30
        c.over(taper(Tf(1, 0, -0.1, a - 90).p([(0.55, 0), (0.85, 0)]), 0.05, 0.01), (60, 40, 50), 0.0)


def m_rising_sun(c, pal, s=1.0, **_):
    m_sun(c, pal, s=1.0, x=0, y=0.3, horizon=0.35)
    arrow = poly([(-0.08, -0.35), (0.08, -0.35), (0.08, -0.7), (0.2, -0.7), (0, -0.95), (-0.2, -0.7), (-0.08, -0.7)])
    c.energy(arrow, lighten(pal["main"], 0.3), halo=0.08)


def m_charge(c, pal, s=1.0, **_):
    m_dash(c, pal, a=-25, chevrons=0)
    m_shield(c, pal, s=0.62, x=0.25, y=-0.05, style="round", material="bronze")
    for k in range(4):
        ang = -25 + (k - 1.5) * 22
        c.energy(taper(Tf(1, 0.25, -0.05, ang).p([(0.5, 0), (0.85, 0)]), 0.04, 0.005), pal["main"], halo=0.05)


def m_maul_swing(c, pal, s=1.0, **_):
    m_slash(c, pal, x=0.0, y=0.0, a=-100, r=0.8, sweep=170, w=0.14)
    m_hammer(c, pal, s=0.8, x=0.1, y=0.15, a=-60)


def m_axe_spin(c, pal, s=1.0, **_):
    for k in range(3):
        pts = arc_pts(0, 0, 0.82 - k * 0.1, 200 + k * 120, 300 + k * 120, 30)
        c.energy(taper(pts, 0.004, 0.035), pal["main"], halo=0.05)
    m_axe(c, pal, s=0.82, x=-0.05, y=0.05, a=-120)
    speed_lines(c, pal["main"], -30, 4, 0.0, 0.0, length=0.5, spread=0.8, back=0.75)


def m_rally(c, pal, s=1.0, **_):
    ground_ring(c, pal["main"], 0, 0.45, 0.88, 0.36, 0.05)
    for sx in (-0.62, 0.62):
        m_figure(c, pal, s=0.36, x=sx, y=0.2, color=pal["main"], ghost=True)
    m_shield(c, pal, s=0.6, x=0, y=-0.12, style="heater", material="iron", emblem="cross")
    c.glow(circle(0, -0.1, 0.6), pal["main"], 0.2, 0.4)


def m_ink_pool(c, pal, s=1.0, **_):
    rng = np.random.default_rng(11)
    pool = blob([(0.05, 0.4, 0.42)] + [(0.05 + math.cos(a) * 0.38, 0.4 + math.sin(a) * 0.18, rng.uniform(0.08, 0.16)) for a in np.linspace(0, 6.28, 10)])
    pool = inter(pool, ellipse(0.05, 0.4, 0.85, 0.42))
    c.glow(pool, pal["main"], 0.1, 0.7)
    c.over(pool, (14, 12, 18))
    c.screen(ring(0.05, 0.4, 0.35, 0.02, 0.45), vivid(pal["main"]), 0.8)
    m_figure(c, pal, s=0.55, x=0.05, y=-0.3, color=pal["main"])
    for k in range(5):
        px, py = rng.uniform(-0.7, 0.7), rng.uniform(-0.8, 0.1)
        c.over(circle(px, py, rng.uniform(0.03, 0.07)), (14, 12, 18))
    speed_lines(c, pal["main"], -90, 3, 0.05, -0.2, length=0.5, spread=0.5, back=-0.5)


def m_flicker(c, pal, s=1.0, **_):
    """Several blade flickers crossing (Final Calligraphy)."""
    for k, (a, x, y) in enumerate(((-30, -0.1, -0.25), (35, 0.1, 0.05), (-75, 0.25, 0.25), (10, -0.2, 0.35))):
        tf = Tf(1, x, y, a)
        m = taper(tf.p([(-0.9, 0), (0.9, 0)]), 0.004, 0.004, w_mid=0.06)
        c.energy(m, pal["main"] if k % 2 else (250, 245, 230), halo=0.06, core=1)
    m_brush(c, pal, strokes=1)
    m_seal(c, pal, s=0.22, x=0.62, y=0.62)


def m_staff(c, pal, s=1.0, a=-50, gem_color=None, **_):
    tf = Tf(s, 0, 0, a)
    shaft = taper(tf.p([(-1.05, 0), (0.55, 0)]), 0.045, 0.06)
    c.mat(shaft, "darkwood", glow=pal["main"], glow_k=0.4)
    claws = union(*[taper(tf.p(bezier((0.5, 0), (0.6, sy * 0.25), (0.85, sy * 0.25), (0.95, sy * 0.08))), 0.04, 0.01) for sy in (-1, 1)])
    c.mat(claws, "gold")
    gem = poly(tf.p([(0.6, 0), (0.78, -0.13), (1.05, 0), (0.78, 0.13)]))
    gc = pal["main"] if gem_color is None else col(gem_color)
    c.glow(gem, gc, 0.18, 1)
    c.mat(gem, "crystal", bevel=0.03)
    c.screen(gem * 0.5, gc, 0.8)
    speed_lines(c, pal["main"], a, 3, 0.2, 0.0, length=0.6, spread=0.5, back=0.0)


def m_sinkhole(c, pal, s=1.0, **_):
    m_whirlpool(c, pal, sand=True, arms=5, s=0.95, y=0.15)
    for k, (cx, cy) in enumerate(((-0.75, -0.45), (0.7, -0.5), (0.0, -0.75))):
        crack = taper([(cx, cy), (cx * 0.6 + 0.05, cy * 0.6 + 0.12), (cx * 0.35, cy * 0.3 + 0.1)], 0.035, 0.005)
        c.over(crack, (30, 20, 10), 0.9)


def m_rolling_sun(c, pal, s=1.0, **_):
    speed_lines(c, pal["main"], -20, 4, -0.1, 0.2, length=0.6, spread=0.9, back=0.55)
    ball = circle(0.1, 0.05, 0.55)
    c.glow(ball, (255, 160, 60), 0.2, 1)
    c.mat(ball, "bronze", bevel=0.08)
    c.energy(ring(0.1, 0.05, 0.42, 0.05), (255, 180, 70), halo=0.06)
    m_scarab(c, pal, s=0.42, x=0.1, y=0.08, material="gold", glow=False)


def m_dune_shell(c, pal, s=1.0, **_):
    shell = poly([(-0.85, 0.65)] + bezier((-0.85, 0.65), (-0.85, -0.85), (0.85, -0.85), (0.85, 0.65)))
    c.glow(shell, pal["acc"], 0.18, 0.7)
    c.mat(shell, "bronze", bevel=0.08)
    c.over(line([(0, -0.6), (0, 0.65)], 0.04), (30, 18, 8), 0.8)
    for sx in (-1, 1):
        for k in range(3):
            c.over(line(bezier((sx * 0.05, -0.35 + k * 0.3), (sx * 0.3, -0.45 + k * 0.3), (sx * 0.6, -0.3 + k * 0.32), (sx * 0.78, -0.05 + k * 0.25), n=12), 0.02), (60, 36, 14), 0.6)
    c.energy(circle(0, -0.1, 0.12), pal["acc"], halo=0.12)
    c.over(rect(-0.95, 0.62, 0.95, 0.75, radius=0.03), (90, 60, 30), 0.9)


def m_glide(c, pal, s=1.0, back=False, **_):
    ice = poly([(-1.2, 0.35), (1.2, 0.05), (1.2, 0.9), (-1.2, 0.95)])
    c.over(ice, mix(pal["main"], (230, 245, 255), 0.4), 0.55)
    c.screen(inter(line([(-1.0, 0.55), (0.9, 0.25)], 0.02), ice), WHITE, 0.6)
    trail_pts = bezier((-1.0, 0.75), (-0.4, 0.55), (0.1, 0.45), (0.5, 0.3)) if not back else bezier((1.0, 0.7), (0.4, 0.55), (-0.1, 0.45), (-0.5, 0.3))
    c.energy(taper(trail_pts, 0.01, 0.06), pal["main"], halo=0.08)
    fx = 0.45 if not back else -0.45
    m_figure(c, pal, s=0.55, x=fx, y=-0.25, color=pal["main"])
    if back:
        c.energy(poly([(0.35, -0.75), (0.95, -0.75), (0.95, -0.85), (1.1, -0.65), (0.95, -0.45), (0.95, -0.55), (0.35, -0.55)]), pal["main"], halo=0.06)
        m_snowflake(c, pal, s=0.25, x=0.6, y=0.0)
    else:
        speed_lines(c, pal["main"], -15, 4, 0.45, -0.25, length=0.6, spread=0.6, back=0.35)


def m_blizzard(c, pal, s=1.0, **_):
    for k in range(4):
        pts = arc_pts(0, 0, 0.85 - k * 0.15, k * 90, k * 90 + 200, 40)
        c.energy(taper(pts, 0.005, 0.03, w_mid=0.04), lighten(pal["main"], 0.3), halo=0.05, core=0.5)
    m_snowflake(c, pal, s=0.75)
    rng = np.random.default_rng(5)
    for k in range(12):
        a = rng.uniform(0, 6.28)
        d = rng.uniform(0.7, 1.0)
        c.screen(circle(math.cos(a) * d, math.sin(a) * d, rng.uniform(0.02, 0.04)), WHITE, 0.9)


def m_shatter(c, pal, s=1.0, **_):
    ground_ring(c, pal["main"], 0, 0.45, 0.75, 0.38, 0.04)
    m_shard(c, pal, s=1.35, x=0.0, y=-0.1, a=-90, tail=False)
    rng = np.random.default_rng(3)
    for k in range(7):
        a = math.radians(180 + k * 30 + rng.uniform(-8, 8))
        px, py = math.cos(a) * 0.72, 0.4 + math.sin(a) * 0.55
        frag = poly(star_pts(px, py, 0.1, 0.04, 3, rng.uniform(0, 360)))
        c.glow(frag, pal["main"], 0.05, 0.8)
        c.mat(frag, "crystal", outline=0.01, shadow=False, bevel=0.02)


def m_lanterns3(c, pal, s=1.0, **_):
    pts = [(0, -0.55), (-0.55, 0.42), (0.55, 0.42)]
    tri = line(pts + pts[:1], 0.025)
    c.energy(tri, pal["main"], halo=0.06, core=0.5)
    for px, py in pts:
        m_lantern(c, pal, s=0.38, x=px, y=py, color=pal["main"])


def m_wisp(c, pal, s=1.0, **_):
    color = pal["main"]
    path = bezier((-0.85, 0.75), (-0.2, 0.7), (-0.6, -0.1), (0.25, -0.25))
    c.energy(taper(path, 0.01, 0.12), color, halo=0.1, core=0.6)
    flame = poly([(0.25, -0.85)] + bezier((0.25, -0.85), (0.75, -0.45), (0.7, 0.05), (0.3, 0.12)) + bezier((0.3, 0.12), (-0.1, 0.1), (-0.15, -0.35), (0.1, -0.45)) + [(0.18, -0.6)])
    c.energy(flame, color, halo=0.25, core=0.9, inner=0.07)
    for sx, sy in ((0.6, 0.4), (-0.5, -0.4), (0.75, -0.7)):
        sparkle(c, sx, sy, 0.08, lighten(color, 0.5))


def m_statue(c, pal, s=1.0, **_):
    c.glow(circle(0, 0, 0.8), (255, 200, 80), 0.3, 0.8)
    m_figure(c, pal, s=1.05, x=0, y=0.05, material="gold", color=(255, 210, 90))
    for k in range(6):
        a = -90 + k * 60
        sparkle(c, math.cos(math.radians(a)) * 0.8, 0.05 + math.sin(math.radians(a)) * 0.8, 0.12, (255, 240, 180))


def m_oil(c, pal, s=1.0, **_):
    pool = blob([(0, 0.55, 0.5), (-0.45, 0.6, 0.25), (0.45, 0.62, 0.22)])
    pool = inter(pool, ellipse(0, 0.58, 0.9, 0.25))
    c.over(pool, darken(pal["main"], 0.6))
    c.screen(pool * 0.3, pal["main"], 0.8)
    m_drops(c, pal, s=0.8, x=0, y=-0.15, n=1)


def m_fire_ring(c, pal, s=1.0, coin=True, **_):
    ground_ring(c, pal["main"], 0, 0.35, 0.82, 0.42, 0.06)
    ang = [i * 360 / 9 for i in range(9)]
    for a in sorted(ang, key=lambda a: math.sin(math.radians(a))):
        fx, fy = math.cos(math.radians(a)) * 0.78, 0.35 + math.sin(math.radians(a)) * 0.33
        m_flame(c, pal, s=0.3 + 0.08 * (math.sin(math.radians(a)) + 1), x=fx, y=fy - 0.2, tongues=1)
    if coin:
        m_coin(c, pal, s=0.35, x=0, y=0.15)


def m_reel(c, pal, **_):
    m_hook(c, pal, a=-30, thread=True, material="silver")
    arrow = poly(Tf(1, -0.6, 0.6, 150).p([(0.2, 0), (-0.1, -0.15), (-0.1, 0.15)]))
    c.energy(arrow, pal["main"], halo=0.06)


def m_labyrinth(c, pal, s=1.0, **_):
    ground_ring(c, pal["main"], 0, 0.1, 0.88, 1.0, 0.05)
    m_web(c, pal, s=0.85, x=0, y=0.1, spokes=10, rings=4, maze=True)
    m_figure(c, pal, s=0.3, x=0, y=0.1, color=pal["main"])


def m_silk_swing(c, pal, **_):
    arc = arc_pts(-0.55, -0.85, 1.35, 20, 95, 40)
    c.energy(taper(arc, 0.02, 0.04), pal["main"], halo=0.06)
    th = line([(-0.55, -0.85), arc[-12]], 0.025)
    c.over(th, vivid(pal["main"]))
    m_figure(c, pal, s=0.45, x=arc[-12][0], y=arc[-12][1] + 0.25, color=pal["main"])
    m_spindle(c, pal, s=0.35, x=0.65, y=-0.45)
    speed_lines(c, pal["main"], -160, 3, arc[-12][0], arc[-12][1] + 0.2, length=0.4, spread=0.4, back=0.25)


def m_dagger_bounce(c, pal, **_):
    pts = bezier((-0.35, 0.1), (0.05, -0.75), (0.45, -0.75), (0.75, 0.0))
    for i in range(0, len(pts), 4):
        c.energy(circle(pts[i][0], pts[i][1], 0.03), pal["main"], halo=0.03)
    for px, py in ((-0.35, 0.1), (0.75, 0.0)):
        c.energy(ring(px, py + 0.25, 0.15, 0.03, 0.4), pal["main"], halo=0.05)
    m_dagger(c, pal, s=1.0, x=-0.25, y=0.25, a=-40)


def m_triple_stab(c, pal, **_):
    for k, (x, y) in enumerate(((-0.3, -0.45), (0.0, 0.0), (0.3, 0.45))):
        tf = Tf(1, x, y, -20)
        c.energy(taper(tf.p([(-0.7, 0), (0.6, 0)]), 0.003, 0.05), pal["main"], halo=0.06)
    m_slash(c, pal, x=0.0, y=0.0, a=-40, r=0.88, sweep=120, w=0.1)


def m_fade(c, pal, **_):
    m_figure(c, pal, s=0.95, x=0, y=0.05, color=pal["main"], ghost=True)
    rng = np.random.default_rng(2)
    for k in range(14):
        px, py = rng.uniform(0.1, 0.8), rng.uniform(-0.7, 0.6)
        sq = rect(px - 0.04, py - 0.04, px + 0.04, py + 0.04, angle=rng.uniform(0, 90))
        c.screen(sq, vivid(pal["main"]), 0.9 * (1 - (px - 0.1)))
    m_eye(c, pal, s=0.3, x=-0.5, y=-0.6, iris=pal["main"])


def m_phase(c, pal, **_):
    m_figure(c, pal, s=0.9, x=0, y=0.05, color=pal["main"], ghost=True)
    m_smoke(c, pal, s=0.75, x=0.0, y=0.45)
    for k in range(3):
        a = k * 120
        pts = arc_pts(0, 0, 0.75, a, a + 80, 20)
        c.energy(taper(pts, 0.005, 0.03), pal["main"], halo=0.05)


def m_shadow_shift(c, pal, **_):
    for k, (x, y) in enumerate(((-0.55, 0.45), (0.5, -0.3))):
        sm = smoke_mask(x, y + 0.25, 0.55, seed=k + 8)
        c.over(sm, darken(pal["main"], 0.8), 0.75)
        c.screen(sm * 0.25, pal["main"], 0.8)
    m_figure(c, pal, s=0.55, x=0.5, y=-0.45, color=pal["main"])
    m_figure(c, pal, s=0.5, x=-0.55, y=0.3, color=pal["main"], ghost=True)
    pts = bezier((-0.35, 0.2), (-0.1, -0.2), (0.1, -0.2), (0.3, -0.4))
    c.energy(taper(pts, 0.005, 0.03), pal["main"], halo=0.05)


def m_shadowstep(c, pal, **_):
    m_dash(c, pal, a=-20, chevrons=0, smoke=True)
    m_figure(c, pal, s=0.62, x=0.4, y=-0.15, color=pal["main"])
    m_figure(c, pal, s=0.6, x=0.0, y=-0.05, color=pal["main"], ghost=True)


def m_petrify(c, pal, **_):
    m_arrow(c, pal, s=1.05, stone=True)
    rng = np.random.default_rng(4)
    for k in range(5):
        px, py = 0.55 + rng.uniform(-0.2, 0.2), -0.5 + rng.uniform(-0.2, 0.2)
        frag = poly(star_pts(px, py, 0.07, 0.03, 3, rng.uniform(0, 360)))
        c.mat(frag, "stone", outline=0.008, shadow=False)


def m_sanctuary(c, pal, **_):
    m_ward(c, pal, leaf=False)
    m_figure(c, pal, s=0.45, x=0, y=0.05, color=pal["main"])


def m_haymaker(c, pal, **_):
    ground_ring(c, pal["main"], 0.1, 0.6, 0.6, 0.35, 0.05)
    c.glow(ellipse(0.1, 0.6, 0.5, 0.17), pal["main"], 0.15, 1)
    m_fist(c, pal, s=0.75, x=-0.05, y=-0.2, a=-20, down=True)
    for k in range(5):
        ang = 200 + k * 35
        c.energy(taper(Tf(1, 0.1, 0.6, ang).p([(0.35, 0), (0.7, 0)]), 0.03, 0.005), pal["main"], halo=0.04)


def m_kindling_guard(c, pal, **_):
    c.glow(circle(0, 0, 0.7), pal["main"], 0.2, 0.7)
    m_fist(c, pal, s=0.62, x=-0.12, y=-0.05, a=-60, flame=False)
    m_fist(c, pal, s=0.62, x=0.12, y=-0.05, a=-120, flame=False)
    for fx, fy in ((-0.6, 0.5), (0.6, 0.5), (0, 0.75)):
        m_flame(c, pal, s=0.3, x=fx, y=fy, tongues=1)


def m_blaze_rush(c, pal, **_):
    m_dash(c, pal, a=-30, chevrons=0)
    tf = Tf(1, 0.2, -0.05, -30)
    comet = taper(tf.p([(0.45, 0), (-1.0, 0)]), 0.26, 0.01)
    c.glow(comet, (255, 90, 20), 0.15, 1)
    c.over(comet, vivid(pal["main"]), 0.85)
    c.screen(erode(comet, 0.05), (255, 230, 140), 0.9)
    m_fist(c, pal, s=0.45, x=0.45, y=-0.2, a=-30, flame=False)


def m_static_step(c, pal, **_):
    m_blink(c, pal, sparks=False)
    for k in range(3):
        m_lightning(c, pal, s=0.3, x=0.45 + (k - 1) * 0.3, y=-0.1 + abs(k - 1) * 0.2, a=60 + k * 30, seed=k + 11, w=0.05, length=1.0)


def m_surf(c, pal, **_):
    m_wave(c, pal, s=0.95, y=0.15, rider=True)
    speed_lines(c, pal["main"], -10, 3, 0.4, -0.5, length=0.5, spread=0.4, back=0.4)


def m_high_tide(c, pal, **_):
    m_shockwave(c, pal, rings=2, y=0.55)
    m_wave(c, pal, s=1.0, y=-0.05, big=True)


def m_undertow(c, pal, **_):
    m_cone(c, pal, angle=75, a=-40, waves=1)
    m_wave(c, pal, s=0.55, x=0.35, y=-0.2)


def m_riptide(c, pal, **_):
    m_ward(c, pal, hexes=False)
    for k in range(3):
        pts = arc_pts(0, 0.05, 0.5 - k * 0.12, 160 + k * 50, 300 + k * 50, 24)
        c.energy(taper(pts, 0.005, 0.03), lighten(pal["main"], 0.3), halo=0.04, core=0.5)
    for bx, by, br in ((-0.25, 0.2, 0.08), (0.15, -0.2, 0.06), (0.3, 0.3, 0.05)):
        c.screen(ring(bx, by, br, 0.02), WHITE, 0.8)


def m_tide_orb(c, pal, **_):
    m_orb(c, pal, s=0.95, x=0.1, y=-0.05, trail_a=-35, sparks=0, swirl=False)
    for bx, by, br in ((-0.05, -0.15, 0.1), (0.3, 0.1, 0.07)):
        c.screen(ring(bx, by, br, 0.025), WHITE, 0.9)
    m_cross(c, pal, s=0.22, x=0.6, y=-0.6, color=(130, 255, 170))


def m_note_shot(c, pal, **_):
    tf = Tf(1, 0.15, -0.1, -30)
    trail(c, tf, pal["main"], -0.2, -1.3, 0.22, 0.0, k=0.7)
    m_notes(c, pal, s=0.8, x=0.15, y=-0.1, n=1)
    for k in range(3):
        pts = arc_pts(0.55, -0.35, 0.25 + k * 0.15, -60, 30, 16)
        c.energy(taper(pts, 0.004, 0.004, w_mid=0.025), pal["acc"], halo=0.04)


def m_maul_scarab(c, pal, **_):
    m_slash(c, pal, x=0.05, y=0.1, a=-110, r=0.85, sweep=150, w=0.12)
    m_hammer(c, pal, s=0.88, x=0.05, y=0.15, a=-55, material="bronze", scarab=True)


def m_sand_surge(c, pal, **_):
    m_wave(c, pal, s=0.95, y=0.12, sand=True)
    m_figure(c, pal, s=0.4, x=0.15, y=-0.55, color=pal["acc"])
    speed_lines(c, pal["main"], -5, 3, 0.3, -0.5, length=0.5, spread=0.4, back=0.5)


def m_frost_owl(c, pal, **_):
    ground_ring(c, pal["main"], 0, 0.72, 0.55, 0.35, 0.04)
    m_owl(c, pal, s=0.9, y=0.0)


def m_frost_javelin(c, pal, **_):
    trail(c, Tf(1, 0.2, -0.2, -40), pal["main"], -0.6, -1.5, 0.12, 0.0, k=0.6)
    m_spear(c, pal, s=1.0, x=0.0, y=0.0, a=-40, ice=True)


def m_spark_bolt(c, pal, **_):
    m_lightning(c, pal, s=1.0, x=0.0, y=0.0, a=-50, glyph=True, length=1.9)
    m_orb(c, pal, s=0.3, x=0.68, y=-0.7, swirl=False, sparks=0)
    m_orb(c, pal, s=0.22, x=-0.62, y=0.7, swirl=False, sparks=0)


def m_pylon_toss(c, pal, **_):
    arc = bezier((-0.9, 0.7), (-0.6, -0.6), (-0.2, -0.7), (0.05, -0.2))
    for i in range(0, len(arc), 4):
        c.energy(circle(arc[i][0], arc[i][1], 0.03), pal["main"], halo=0.03)
    m_pylon(c, pal, s=0.82, x=0.35, y=0.0)


def m_venom(c, pal, **_):
    m_orb(c, pal, s=0.8, x=0.12, y=-0.12, trail_a=-35, sparks=0, swirl=True)
    m_drops(c, pal, s=0.4, x=-0.5, y=0.55, n=1)
    m_skull(c, pal, s=0.22, x=0.15, y=-0.1, glow=False)


def m_healing_flask(c, pal, **_):
    ground_ring(c, pal["main"], 0, 0.72, 0.6, 0.32, 0.035)
    m_potion(c, pal, s=1.0, x=0.0, y=-0.05, emblem="cross", tilt=-15)


def m_purify(c, pal, **_):
    ground_ring(c, (200, 230, 255), 0, 0.55, 0.8, 0.36, 0.04)
    m_starburst(c, pal, s=0.95, x=0, y=-0.1)


def m_jab(c, pal, **_):
    m_fist(c, pal, s=0.95, x=0.1, y=0.05, a=-35)
    for k in range(3):
        c.energy(taper(Tf(1, 0.45, -0.25, -35 + (k - 1) * 30).p([(0.3, 0), (0.6, 0)]), 0.035, 0.005), pal["main"], halo=0.05)


def m_ground_slam(c, pal, **_):
    m_shockwave(c, pal, rings=3, y=0.45, fire=True)
    m_fist(c, pal, s=0.55, x=0.0, y=-0.25, a=-90, down=False, flame=True)


def m_starshard(c, pal, **_):
    m_shard(c, pal, s=1.0, x=0.05, y=0.0, a=-40)
    sparkle(c, 0.55, -0.55, 0.22, pal["main"])
    sparkle(c, -0.5, -0.35, 0.1, pal["main"])


def m_axe_combo(c, pal, **_):
    m_slash(c, pal, x=0.0, y=-0.05, a=-90, n=2, r=0.85, sweep=160, w=0.12, gap=0.4)
    m_axe(c, pal, s=0.75, x=-0.05, y=0.15, a=-60)


def m_sun_cone(c, pal, **_):
    m_cone(c, pal, angle=80, a=-40)
    m_sun(c, pal, s=0.5, x=0.35, y=-0.35, rays=10)


def m_planted_spindle(c, pal, **_):
    ground_ring(c, pal["main"], 0, 0.75, 0.45, 0.35, 0.04)
    m_spindle(c, pal, s=0.95, x=0, y=-0.05)


def m_ink_lunge(c, pal, **_):
    m_brush(c, pal, strokes=1)
    m_katana(c, pal, s=1.0, x=0.1, y=0.05, a=-30)


def m_hook_fire(c, pal, **_):
    m_hook(c, pal, a=-40, fire=True, material="darksteel")
    c.glow(circle(0.35, -0.3, 0.3), (255, 120, 30), 0.15, 0.5)


MOTIFS = {name[2:]: fn for name, fn in globals().items() if name.startswith("m_") and callable(fn)}
