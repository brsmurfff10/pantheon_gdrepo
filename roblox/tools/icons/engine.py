"""Painting engine for Pantheon icons: a 4x-supersampled premultiplied RGBA canvas, vector masks in unit space,
and the lighting passes (emboss bevel shading, glow, drop shadow, rim light, outline) the motifs are built from.

Unit space: (0, 0) is the icon centre, x right, y down; +-1 reaches about 10 px inside the 256 px edge.
"""

import math

import numpy as np
from PIL import Image, ImageDraw, ImageFont

OUT = 256
SS = 4
N = OUT * SS
R = N * 0.40  # unit -> pixels at the supersampled size
PX = SS  # one output pixel in supersampled pixels

_yy, _xx = np.mgrid[0:N, 0:N].astype(np.float32)
UX = (_xx + 0.5 - N / 2) / R
UY = (_yy + 0.5 - N / 2) / R
URAD = np.sqrt(UX * UX + UY * UY)
UANG = np.arctan2(UY, UX)


# ---------------------------------------------------------------------------------------------------- colour

def col(c):
    """(r, g, b) 0-255 or 0-1 or '#hex' -> float32 array 0-1."""
    if isinstance(c, str):
        c = c.lstrip("#")
        return np.array([int(c[i:i + 2], 16) / 255 for i in (0, 2, 4)], np.float32)
    a = np.array(c, np.float32)
    return a / 255 if a.max() > 1.001 else a


def mix(a, b, t):
    return col(a) * (1 - t) + col(b) * t


def lighten(c, t):
    return mix(c, (1, 1, 1), t)


def darken(c, t):
    return col(c) * (1 - t)


def sat(c, s=1.0, v=1.0):
    """Scales saturation and value."""
    c = col(c)
    grey = c.mean()
    return np.clip((grey + (c - grey) * s) * v, 0, 1)


def vivid(c):
    """Pushes a colour toward full value so energy reads bright on dark grounds."""
    c = col(c)
    m = max(c.max(), 1e-3)
    return np.clip(c / m * 0.95 + 0.05, 0, 1)


WHITE = col((255, 255, 255))
BLACK = col((0, 0, 0))
INK = col((14, 10, 18))

MATERIALS = {
    "gold": ((240, 190, 80), (255, 245, 200), "metal"),
    "bronze": ((196, 128, 62), (255, 220, 160), "metal"),
    "copper": ((190, 100, 60), (255, 200, 170), "metal"),
    "iron": ((120, 126, 136), (235, 240, 250), "metal"),
    "steel": ((160, 170, 185), (255, 255, 255), "metal"),
    "silver": ((190, 196, 210), (255, 255, 255), "metal"),
    "darksteel": ((70, 74, 88), (200, 210, 230), "metal"),
    "orichalcum": ((230, 150, 90), (255, 230, 190), "metal"),
    "leather": ((130, 84, 50), (220, 170, 120), "matte"),
    "darkleather": ((80, 52, 36), (170, 130, 100), "matte"),
    "linen": ((222, 210, 180), (255, 250, 235), "matte"),
    "cloth_red": ((170, 36, 36), (255, 140, 120), "matte"),
    "cloth_blue": ((40, 70, 150), (140, 180, 255), "matte"),
    "fur": ((150, 130, 110), (230, 215, 195), "matte"),
    "wood": ((130, 86, 48), (210, 160, 110), "matte"),
    "darkwood": ((80, 50, 30), (160, 110, 70), "matte"),
    "clay": ((176, 96, 60), (236, 170, 130), "matte"),
    "stone": ((120, 116, 112), (210, 205, 198), "matte"),
    "sandstone": ((214, 170, 104), (255, 230, 180), "matte"),
    "bone": ((226, 216, 190), (255, 252, 240), "matte"),
    "jade": ((60, 170, 110), (200, 255, 220), "gloss"),
    "faience": ((40, 160, 190), (190, 250, 255), "gloss"),
    "lapis": ((40, 60, 160), (150, 180, 255), "gloss"),
    "lacquer_red": ((170, 28, 30), (255, 160, 150), "gloss"),
    "lacquer_black": ((34, 30, 36), (170, 170, 190), "gloss"),
    "ruby": ((210, 30, 50), (255, 190, 200), "gloss"),
    "sapphire": ((40, 90, 230), (190, 220, 255), "gloss"),
    "emerald": ((30, 180, 90), (190, 255, 210), "gloss"),
    "amber": ((230, 140, 30), (255, 230, 160), "gloss"),
    "crystal": ((150, 210, 255), (255, 255, 255), "gloss"),
    "papyrus": ((214, 190, 130), (250, 238, 200), "matte"),
    "paper": ((236, 228, 210), (255, 255, 250), "matte"),
}


# ---------------------------------------------------------------------------------------------------- geometry

def P(x, y):
    return (N / 2 + x * R, N / 2 + y * R)


def rot(pts, angle_deg, cx=0.0, cy=0.0):
    a = math.radians(angle_deg)
    ca, sa = math.cos(a), math.sin(a)
    return [(cx + (x - cx) * ca - (y - cy) * sa, cy + (x - cx) * sa + (y - cy) * ca) for x, y in pts]


def xf(pts, s=1.0, dx=0.0, dy=0.0, angle=0.0, sy=None):
    sy = s if sy is None else sy
    out = [(x * s, y * sy) for x, y in pts]
    if angle:
        out = rot(out, angle)
    return [(x + dx, y + dy) for x, y in out]


def arc_pts(cx, cy, r, a0, a1, n=48, ry=None):
    ry = r if ry is None else ry
    return [(cx + math.cos(math.radians(a0 + (a1 - a0) * i / (n - 1))) * r,
             cy + math.sin(math.radians(a0 + (a1 - a0) * i / (n - 1))) * ry) for i in range(n)]


def bezier(p0, p1, p2, p3=None, n=40):
    out = []
    for i in range(n):
        t = i / (n - 1)
        if p3 is None:
            x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0]
            y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1]
        else:
            x = (1 - t) ** 3 * p0[0] + 3 * (1 - t) ** 2 * t * p1[0] + 3 * (1 - t) * t * t * p2[0] + t ** 3 * p3[0]
            y = (1 - t) ** 3 * p0[1] + 3 * (1 - t) ** 2 * t * p1[1] + 3 * (1 - t) * t * t * p2[1] + t ** 3 * p3[1]
        out.append((x, y))
    return out


def star_pts(cx, cy, ro, ri, n, angle=-90.0):
    pts = []
    for i in range(n * 2):
        r = ro if i % 2 == 0 else ri
        a = math.radians(angle + i * 180 / n)
        pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r))
    return pts


def ellipse_pts(cx, cy, rx, ry, angle=0.0, n=96):
    pts = [(math.cos(2 * math.pi * i / n) * rx, math.sin(2 * math.pi * i / n) * ry) for i in range(n)]
    return [(x + cx, y + cy) for x, y in rot(pts, angle)]


def taper_pts(path, w0, w1=None, w_mid=None, cap=True):
    """Polygon around a polyline whose half-width goes w0 -> (w_mid) -> w1 (unit), like a brush stroke."""
    w1 = w0 if w1 is None else w1
    n = len(path)
    left, right = [], []
    for i, (x, y) in enumerate(path):
        t = i / max(n - 1, 1)
        if w_mid is None:
            w = w0 + (w1 - w0) * t
        else:
            w = (w0 + (w_mid - w0) * (t / 0.5)) if t < 0.5 else (w_mid + (w1 - w_mid) * ((t - 0.5) / 0.5))
        ax, ay = path[max(i - 1, 0)]
        bx, by = path[min(i + 1, n - 1)]
        dx, dy = bx - ax, by - ay
        d = math.hypot(dx, dy) or 1
        nx, ny = -dy / d, dx / d
        left.append((x + nx * w, y + ny * w))
        right.append((x - nx * w, y - ny * w))
    return left + right[::-1]


# ---------------------------------------------------------------------------------------------------- masks

def _img():
    return Image.new("L", (N, N), 0)


def _arr(im):
    return np.asarray(im, dtype=np.float32) / 255.0


def poly(pts):
    im = _img()
    ImageDraw.Draw(im).polygon([P(*p) for p in pts], fill=255)
    return _arr(im)


def circle(cx, cy, r):
    im = _img()
    x, y = P(cx, cy)
    ImageDraw.Draw(im).ellipse([x - r * R, y - r * R, x + r * R, y + r * R], fill=255)
    return _arr(im)


def ellipse(cx, cy, rx, ry, angle=0.0):
    return poly(ellipse_pts(cx, cy, rx, ry, angle))


def ring(cx, cy, r, w, ry_scale=1.0):
    if ry_scale == 1.0:
        return np.clip(circle(cx, cy, r + w / 2) - circle(cx, cy, r - w / 2), 0, 1)
    return np.clip(ellipse(cx, cy, r + w / 2, (r + w / 2) * ry_scale) - ellipse(cx, cy, r - w / 2, (r - w / 2) * ry_scale), 0, 1)


def line(pts, w, caps=True):
    """Polyline with round joins/caps; w is the full width (unit)."""
    im = _img()
    d = ImageDraw.Draw(im)
    px = [P(*p) for p in pts]
    wp = max(1, int(w * R))
    d.line(px, fill=255, width=wp, joint="curve")
    if caps:
        for x, y in (px[0], px[-1]):
            d.ellipse([x - wp / 2, y - wp / 2, x + wp / 2, y + wp / 2], fill=255)
    return _arr(im)


def rect(x0, y0, x1, y1, radius=0.0, angle=0.0, cx=None, cy=None):
    if radius <= 0:
        pts = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
    else:
        pts = []
        r = min(radius, (x1 - x0) / 2, (y1 - y0) / 2)
        for (ccx, ccy, a0) in ((x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)):
            pts += arc_pts(ccx, ccy, r, a0, a0 + 90, 10)
    if angle:
        pts = rot(pts, angle, (x0 + x1) / 2 if cx is None else cx, (y0 + y1) / 2 if cy is None else cy)
    return poly(pts)


def taper(path, w0, w1=None, w_mid=None):
    return poly(taper_pts(path, w0, w1, w_mid))


def union(*ms):
    out = ms[0]
    for m in ms[1:]:
        out = np.maximum(out, m)
    return out


def sub(a, b):
    return np.clip(a - b, 0, 1)


def inter(a, b):
    return a * b


def shift(m, dx, dy):
    """Shifts a mask by (dx, dy) supersampled pixels, zero fill."""
    dx, dy = int(round(dx)), int(round(dy))
    out = np.zeros_like(m)
    h, w = m.shape[:2]
    xs0, xs1 = max(0, -dx), min(w, w - dx)
    ys0, ys1 = max(0, -dy), min(h, h - dy)
    out[ys0 + dy:ys1 + dy, xs0 + dx:xs1 + dx] = m[ys0:ys1, xs0:xs1]
    return out


# ---------------------------------------------------------------------------------------------------- filters

def _box1d(a, r, axis):
    if r < 1:
        return a
    pad = [(0, 0)] * a.ndim
    pad[axis] = (r + 1, r)
    p = np.pad(a, pad, mode="edge")
    cs = np.cumsum(p, axis=axis, dtype=np.float32)
    n = a.shape[axis]
    if axis == 0:
        return (cs[2 * r + 1:2 * r + 1 + n] - cs[0:n]) / (2 * r + 1)
    return (cs[:, 2 * r + 1:2 * r + 1 + n] - cs[:, 0:n]) / (2 * r + 1)


def _blur_full(a, sigma):
    w = math.sqrt(12 * sigma * sigma / 3 + 1)
    r = max(1, int(round((w - 1) / 2)))
    for _ in range(3):
        a = _box1d(a, r, 0)
        a = _box1d(a, r, 1)
    return a


def blur(m, sigma):
    """Approximate gaussian blur of a 2D float array; sigma in supersampled pixels."""
    if sigma < 0.6:
        return m
    if sigma > 16 and m.shape[0] % 4 == 0:
        h, w = m.shape
        small = m.reshape(h // 4, 4, w // 4, 4).mean(axis=(1, 3))
        small = _blur_full(small, sigma / 4)
        return np.asarray(Image.fromarray(small.astype(np.float32)).resize((w, h), Image.BILINEAR), dtype=np.float32)
    return _blur_full(m, sigma)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def dilate(m, r_unit):
    """Soft dilation by about r_unit."""
    s = r_unit * R
    b = blur(m, s * 0.55)
    return np.clip((b - 0.02) * 6, 0, 1) if s > 1 else m


def erode(m, r_unit):
    s = r_unit * R
    b = blur(m, s * 0.55)
    return np.clip((b - 0.98) * 50 + 1, 0, 1) * m if s > 1 else m


_noise_cache = {}


def noise(seed, scales=(6, 12, 24, 48, 96), weights=(0.4, 0.25, 0.17, 0.11, 0.07)):
    key = (seed, scales)
    if key in _noise_cache:
        return _noise_cache[key]
    rng = np.random.default_rng(seed)
    out = np.zeros((N, N), np.float32)
    for s, wgt in zip(scales, weights):
        g = rng.random((s, s)).astype(np.float32)
        up = np.asarray(Image.fromarray(g).resize((N, N), Image.BICUBIC), dtype=np.float32)
        out += up * wgt
    out = (out - out.min()) / max(out.max() - out.min(), 1e-6)
    _noise_cache[key] = out
    return out


def streak_noise(seed, angle=-35, length=10):
    """Brush-stroke texture: noise smeared along one direction."""
    rng = np.random.default_rng(seed + 7)
    g = rng.random((96, 96)).astype(np.float32)
    im = Image.fromarray(g).resize((N // 2, N // 2), Image.BICUBIC)
    a = np.asarray(im, dtype=np.float32)
    # smear along x then rotate
    a = _box1d(a, length, 1)
    im = Image.fromarray(a).rotate(angle, resample=Image.BILINEAR, expand=False).resize((N, N), Image.BILINEAR)
    a = np.asarray(im, dtype=np.float32)
    a = (a - a.mean()) / max(a.std(), 1e-6)
    return a


# ---------------------------------------------------------------------------------------------------- canvas

LIGHT = np.array([-0.55, -0.7, 0.62], np.float32)
LIGHT /= np.linalg.norm(LIGHT)
HALF = LIGHT + np.array([0, 0, 1], np.float32)
HALF /= np.linalg.norm(HALF)


class Canvas:
    def __init__(self, opaque=False):
        self.rgb = np.zeros((N, N, 3), np.float32)  # premultiplied
        self.a = np.ones((N, N), np.float32) if opaque else np.zeros((N, N), np.float32)

    # -- compositing (premultiplied "over")
    def over(self, m, color, opacity=1.0):
        m = np.clip(m * opacity, 0, 1)
        c = color if isinstance(color, np.ndarray) and color.ndim == 3 else col(color)[None, None, :]
        self.rgb = c * m[..., None] + self.rgb * (1 - m[..., None])
        self.a = m + self.a * (1 - m)

    def screen(self, m, color, k=1.0):
        """Additive-ish light (screen), also raising alpha so glows show on transparent icons."""
        m = np.clip(m * k, 0, 1)
        c = color if isinstance(color, np.ndarray) and color.ndim == 3 else col(color)[None, None, :]
        add = c * m[..., None]
        self.rgb = self.rgb + add * (1 - self.rgb)
        self.a = np.clip(self.a + m * add.max(axis=2) * (1 - self.a), 0, 1)
        self.rgb = np.minimum(self.rgb, self.a[..., None])

    def multiply(self, factor):
        """Darkens (factor 2D, 1 = unchanged)."""
        self.rgb *= factor[..., None]

    # -- lighting passes
    def shadow(self, m, dx=0.03, dy=0.05, soft=0.035, opacity=0.65):
        sm = blur(shift(m, dx * R, dy * R), soft * R)
        self.over(sm, (0, 0, 0), opacity)

    def glow(self, m, color, radius=0.12, k=1.0):
        self.screen(blur(m, radius * R), col(color), k)

    def outline(self, m, w=0.025, color=(10, 8, 14), opacity=0.9):
        self.over(dilate(m, w), col(color), opacity)

    def shaded(self, m, base, kind="matte", hi=None, bevel=0.05, spec=None, flat=0.0, tex=0.0, seed=1, grad=0.25):
        """Fills mask m with a lit material: an emboss-normal bevel lit from the top-left, a vertical gradient,
        speculars by kind ("matte", "metal", "gloss") and optional texture noise."""
        base = col(base)
        hi = lighten(base, 0.6) if hi is None else col(hi)
        h = blur(m, bevel * R)
        gy, gx = np.gradient(h)
        k = bevel * R * 2.2
        nx, ny = -gx * k, -gy * k
        nz = np.ones_like(nx)
        inv = 1 / np.sqrt(nx * nx + ny * ny + nz * nz)
        nx, ny, nz = nx * inv, ny * inv, nz * inv
        diff = np.clip(nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2], 0, 1)
        nh = np.clip(nx * HALF[0] + ny * HALF[1] + nz * HALF[2], 0, 1)
        vert = np.clip(0.5 - UY * 0.5 * grad / 0.25, 0, 1)  # brighter toward the top
        if kind == "metal":
            power, sk, amb = 26, 1.1, 0.35
            # environment band reflection: metals look polished
            band = 0.5 + 0.5 * np.sin((UY * 2.6 + UX * 1.2) * math.pi + ny * 3.0)
            body = base[None, None, :] * (amb + 0.85 * diff[..., None]) * (0.75 + 0.45 * band[..., None])
        elif kind == "gloss":
            power, sk, amb = 40, 1.0, 0.45
            body = base[None, None, :] * (amb + 0.75 * diff[..., None])
        else:
            power, sk, amb = 10, 0.18, 0.5
            body = base[None, None, :] * (amb + 0.7 * diff[..., None])
        if spec is not None:
            sk = spec
        body = body * (0.8 + 0.4 * vert[..., None])
        if tex:
            n = noise(seed)
            body = body * (1 + (n[..., None] - 0.5) * tex)
        sp = (nh ** power) * sk
        body = body + hi[None, None, :] * sp[..., None]
        if flat:
            body = body * (1 - flat) + base[None, None, :] * flat
        self.over(m, np.clip(body, 0, 1))

    def rim(self, m, color, w=0.02, k=0.9):
        """Light catching the top-left edge."""
        e = np.clip(m - shift(m, w * R * 0.7, w * R * 0.9), 0, 1)
        self.screen(blur(e, w * R * 0.3) * m, col(color), k)

    def energy(self, m, color, core=0.85, halo=0.16, halo_k=0.9, inner=0.035):
        """Glowing energy: a wide coloured halo, a brighter near glow, a hot white core."""
        c = vivid(color)
        self.glow(m, c, halo, halo_k)
        self.glow(m, lighten(c, 0.3), halo * 0.35, 0.8)
        hot = np.clip((blur(m, inner * R) - 0.45) * 2.2, 0, 1) * m
        body = c[None, None, :] * (1 - hot[..., None] * core) + WHITE[None, None, :] * hot[..., None] * core
        self.over(m, body)

    def obj(self, m, base, kind="matte", glow=None, glow_k=0.7, shadow=True, outline=0.022, **kw):
        """A solid object with the full treatment: drop shadow, optional coloured aura, outline, shading, rim."""
        if glow is not None:
            self.glow(m, glow, 0.14, glow_k)
        if shadow:
            self.shadow(m)
        if outline:
            self.outline(m, outline)
        self.shaded(m, base, kind, **kw)

    def mat(self, m, name, glow=None, glow_k=0.7, shadow=True, outline=0.022, **kw):
        base, hi, kind = MATERIALS[name]
        kw.setdefault("hi", hi)
        self.obj(m, base, kind, glow=glow, glow_k=glow_k, shadow=shadow, outline=outline, **kw)

    # -- output
    def image(self):
        a = np.clip(self.a, 0, 1)
        rgb = np.minimum(np.clip(self.rgb, 0, 1), a[..., None])
        # downscale premultiplied to avoid dark fringes, then un-premultiply
        data = (np.dstack([rgb, a]) * 255 + 0.5).astype(np.uint8)
        pre = Image.frombytes("RGBa", (N, N), data.tobytes())
        return pre.resize((OUT, OUT), Image.LANCZOS).convert("RGBA")


# ---------------------------------------------------------------------------------------------------- grounds + frames

def rounded_rect_mask(inset_px, radius_px):
    """Rounded square mask at supersampled size; inset/radius in output pixels."""
    im = _img()
    i = inset_px * SS
    ImageDraw.Draw(im).rounded_rectangle([i, i, N - 1 - i, N - 1 - i], radius=radius_px * SS, fill=255)
    return _arr(im)


FRAME_OUTER = rounded_rect_mask(0, 26)
FRAME_INNER = rounded_rect_mask(11, 18)


def ability_ground(c, color, accent, seed, rays=True):
    """The painted backdrop: radial light from upper centre, angular rays, painterly noise, vignette."""
    color = col(color)
    accent = col(accent)
    lit = sat(color, 1.05, 0.62) + 0.03
    mid = sat(color, 1.1, 0.28)
    deep = sat(mix(color, (10, 6, 22), 0.55), 1.0, 0.12)
    cx, cy = -0.08, -0.18
    r = np.sqrt((UX - cx) ** 2 + (UY - cy) ** 2)
    t1 = smoothstep(0.0, 0.85, r)[..., None]
    t2 = smoothstep(0.6, 1.6, r)[..., None]
    g = lit * (1 - t1) + mid * t1
    g = g * (1 - t2) + deep * t2
    rng = np.random.default_rng(seed)
    if rays:
        k = int(rng.integers(7, 12))
        ph = rng.random() * 6.28
        ray = (0.5 + 0.5 * np.sin(UANG * k + ph)) ** 6 * np.clip(1.15 - URAD, 0, 1)
        g = g + lighten(color, 0.4)[None, None, :] * ray[..., None] * 0.10
    # accent wash in the lower right
    wash = np.clip(1 - np.sqrt((UX - 0.9) ** 2 + (UY - 0.95) ** 2) / 1.3, 0, 1) ** 2
    g = g * (1 - wash[..., None] * 0.35) + sat(accent, 1.0, 0.45)[None, None, :] * wash[..., None] * 0.35
    n = noise(seed % 997)
    s = streak_noise(seed % 991, angle=float(rng.uniform(-50, -20)))
    g = g * (0.86 + 0.28 * n[..., None]) * (1 + 0.05 * s[..., None])
    vig = 1 - 0.55 * smoothstep(0.75, 1.55, np.maximum(np.abs(UX), np.abs(UY)) * 0.6 + URAD * 0.55)
    g = g * vig[..., None]
    c.over(FRAME_OUTER, np.clip(g, 0, 1))


def ability_frame(c, accent, metal="bronze"):
    """Bevelled metal frame with an inner shadow and accent studs at the corners."""
    band = np.clip(FRAME_OUTER - FRAME_INNER, 0, 1)
    # inner shadow on the painting
    inner_sh = blur(np.clip(1 - FRAME_INNER, 0, 1), 5 * SS) * FRAME_INNER
    c.over(inner_sh, (0, 0, 0), 0.75)
    base, hi, _ = MATERIALS[metal]
    c.shaded(band, darken(base, 0.15), "metal", hi=hi, bevel=0.022, grad=0.2)
    # dark lines at both edges of the band
    edge_o = np.clip(FRAME_OUTER - rounded_rect_mask(1.2, 25), 0, 1)
    edge_i = np.clip(rounded_rect_mask(10, 19) - FRAME_INNER, 0, 1)
    c.over(edge_o, (12, 8, 6), 0.85)
    c.over(edge_i, (12, 8, 6), 0.9)
    # corner studs
    accent = col(accent)
    for sx in (-1, 1):
        for sy in (-1, 1):
            d = 1.115
            m = poly([(sx * d, sy * d - 0.075), (sx * d + 0.075, sy * d), (sx * d, sy * d + 0.075), (sx * d - 0.075, sy * d)])
            c.outline(m, 0.012, (10, 6, 4))
            c.shaded(m, accent, "gloss", hi=lighten(accent, 0.8), bevel=0.02)


def font(size, bold=True):
    for name in (("georgiab.ttf", "arialbd.ttf") if bold else ("georgia.ttf", "arial.ttf")):
        try:
            return ImageFont.truetype("C:/Windows/Fonts/" + name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def text_mask(text, cx, cy, size_unit, bold=True, name=None):
    im = _img()
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype("C:/Windows/Fonts/" + name, int(size_unit * R)) if name else font(int(size_unit * R), bold)
    x, y = P(cx, cy)
    d.text((x, y), text, font=f, fill=255, anchor="mm")
    return _arr(im)
