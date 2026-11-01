"""Prism Slash, Beam version: the band textures + a preview of what PrismSlashBeam.lua draws.

    python make_beam_assets.py

Writes textures/*.png (upload these to Roblox, paste the ids into PrismSlashBeam.lua) and
../preview/beam_preview.gif + beam_stages.png. The preview runs the SAME maths as the Lua module (a Python
twin of it), drawing each beam as a strip the way Roblox does: attachments spread over the visible window,
widths lerped between them, one band texture per segment. Needs Pillow + numpy.
"""
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
TEX = os.path.join(HERE, "textures")
PREV = os.path.join(os.path.dirname(HERE), "preview")
os.makedirs(TEX, exist_ok=True)
os.makedirs(PREV, exist_ok=True)

# sRGB, the same palette as PrismSlashMeshes.lua
COL = {"White": (255, 255, 255), "Gold": (255, 221, 80), "Pink": (255, 69, 166), "Violet": (144, 39, 206),
       "Cyan": (63, 237, 255), "Teal": (0, 153, 203), "Ink": (33, 0, 53)}
STOPS = (0.0, 0.09, 0.26, 0.55, 0.86, 1.0)          # band cuts, outer edge (0) -> inner edge (1)

# ---- these tables are copied 1:1 into PrismSlashBeam.lua
A0, A1 = math.radians(140), math.radians(-75)
R_IN, R_OUT, CUP = 2.2, 4.1, 0.35
#            r0           r1            cup        hot texture   cool texture  thin  ragged shift seed  lag   tend  segs
LAYERS = [
    ("Shadow", R_IN - 0.2, R_OUT + 0.45, CUP, "Shadow", None, 0.7, 0.3, 0.0, 11.0, 0.4, 4.9, 28),
    ("Outer", R_OUT + 0.15, R_OUT + 0.75, CUP * 1.6, "Outer", None, 0.9, 0.45, 0.0, 3.0, 1.0, 6.0, 18),
    ("Main", R_IN, R_OUT, CUP, "MainHot", "MainCool", 0.6, 0.45, 0.55, 0.0, 0.0, 6.0, 40),
    ("Inner", R_IN - 0.55, R_IN - 0.1, CUP * 0.3, "Inner", None, 0.8, 0.7, 0.0, 7.0, -0.5, 4.5, 18),
    ("RibPink", R_OUT + 0.85, R_OUT + 1.0, CUP * 2.0, "RibPink", None, 0.4, 0.15, 0.0, 13.0, 0.8, 8.2, 16),
    ("RibCyan", R_OUT + 1.15, R_OUT + 1.26, CUP * 2.3, "RibCyan", None, 0.4, 0.15, 0.0, 17.0, 1.4, 9.6, 16),
    ("RibInner", R_IN - 0.9, R_IN - 0.78, CUP * 0.2, "RibPink", None, 0.4, 0.15, 0.0, 13.0, 1.1, 6.9, 16),
]
# band colours per texture, outer edge -> in
TEXTURES = {
    "Shadow": ["Violet", "Ink", "Ink", "Ink", "Ink"],
    "Outer": ["Cyan", "Cyan", "Teal", "Violet", "Ink"],
    "MainHot": ["White", "Gold", "Pink", "Violet", "Ink"],
    "MainCool": ["White", "Cyan", "Teal", "Violet", "Ink"],
    "Inner": ["White", "Gold", "Gold", "Pink", "Pink"],
    "RibPink": ["White", "Pink", "Pink", "Pink", "Violet"],
    "RibCyan": ["White", "Cyan", "Cyan", "Cyan", "Teal"],
    "Flash": ["White", "White", "Pink", "Violet", "Ink"],   # impact frame: the white edge swallows the gold band
    "Edge": ["White"] * 5,                                 # the glowing overlay on the white band
}
# brush streaks in the dark inner bands: alpha at the inner edge (1 = solid). Uniform along the beam, so they
# never seam between segments.
STREAK = {"Shadow": 0.45, "MainHot": 0.25, "MainCool": 0.25, "Flash": 0.25}
SPEED = 0.65                     # Blender's speed-up: authored frame f plays at (f - 1) * 0.65 / 30 s


def write_textures():
    """32 x 256 strips: the image's horizontal axis runs along the beam, the vertical across it. Row 0 (top) is
    the outer edge. A 3-pixel lead-in at each side keeps bilinear filtering from greying the edges."""
    for name, bands in TEXTURES.items():
        h = 256
        img = np.zeros((h, 32, 4), dtype=np.uint8)
        for y in range(h):
            d = (y + 0.5) / h
            k = max(i for i in range(5) if STOPS[i] <= d)
            img[y, :, :3] = COL[bands[k]]
            a = 1.0
            if name in STREAK and d > 0.5:
                fall = 1 - (1 - STREAK[name]) * (d - 0.5) / 0.5
                hair = 0.5 + 0.25 * math.sin(y * 1.9) + 0.15 * math.sin(y * 4.3 + 1.0) + 0.1 * math.sin(y * 0.7)
                a = fall * min(1.0, 0.35 + 0.9 * hair)
            img[y, :, 3] = round(255 * min(1.0, max(0.0, a)))
        Image.fromarray(img).save(os.path.join(TEX, f"PrismBeam_{name}.png"))


# ---- the Python twin of PrismSlashBeam.lua -------------------------------------------------------------
def ease_out(t, p=2.2):
    t = min(1.0, max(0.0, t))
    return 1 - (1 - t) ** p


def ease_in(t, p=2.2):
    t = min(1.0, max(0.0, t))
    return t ** p


def nz(x, s):
    return 0.5 + 0.22 * math.sin(7.1 * x + s) + 0.16 * math.sin(13.7 * x + 2.3 * s) + 0.1 * math.sin(23.0 * x + 0.7 * s)


def window(L, f):
    name, lag, tend = L[0], L[10], L[11]
    h0, h1 = 3 + max(lag, 0), 6 + lag
    t0, t1 = h1 + 1, h1 + tend
    head = ease_out((f - h0) / (h1 - h0)) * (0.98 if name == "Shadow" else 1.0)
    if f <= h1:
        tail = 0.0
    elif f >= t0:
        tail = 0.04 + 0.96 * ease_in((f - t0) / (t1 - t0))
    else:
        tail = 0.04 * (f - h1)
    return head, tail


def edge_at(L, u, head, tail):
    """Width of the strip at arc position u, as a fraction of the layer's band (the shader's w * ragged)."""
    thin, ragged, seed = L[6], L[7], L[9]
    Lw = min(1.0, max(0.0, (u - tail) / (head - tail)))
    cap = min(1.0, max(0.0, (head - u) / 0.05))
    w = (Lw ** thin) * (cap ** 0.45) * max(math.sin(math.pi * u), 0.0) ** 0.55
    return max(0.0, w * (0.82 + (nz(u * 3, seed) - 0.5) * ragged * 2))


def frame_beams(f):
    """Every beam to draw at authored frame f: (layer, texture, [(x, y, z, width) at the two ends], z order)."""
    out = []
    for order, L in enumerate(LAYERS):
        name, r0, r1, cup, hot, cool, thin, ragged, shift, seed, lag, tend, segs = L
        head, tail = window(L, f)
        if head - tail < 0.002:
            continue
        pts = []
        for i in range(segs + 1):
            u = tail + (head - tail) * i / segs
            e = edge_at(L, u, head, tail)
            band = (r1 - r0) * e
            r = r1 - band / 2                      # the strip grows inward from the outer edge
            v = 1 - e / 2
            a = A0 + (A1 - A0) * u
            pts.append((math.cos(a) * r, math.sin(a) * r, -cup * v * v, band))
        for i in range(segs):
            um = tail + (head - tail) * (i + 0.5) / segs
            Lm = (i + 0.5) / segs
            tex = hot
            if cool and Lm + (nz(um * 3, seed) - 0.5) * 0.25 <= 1 - shift:
                tex = cool
            if name == "Main" and 6.0 <= f < 7.0:  # the impact frame: the main crescent flashes white
                tex = "Flash"
            out.append((name, tex, pts[i], pts[i + 1], order))
    return out


# ---- preview drawing ----------------------------------------------------------------------------------
PX, SIZE = 44, 560                                 # pixels per stud, image size
ROLL = math.radians(-20)


def to_px(x, y):
    xr = x * math.cos(ROLL) - y * math.sin(ROLL)
    yr = x * math.sin(ROLL) + y * math.cos(ROLL)
    return SIZE / 2 + xr * PX, SIZE * 0.6 - yr * PX


def draw(f):
    base = Image.new("RGBA", (SIZE, SIZE), (46, 44, 54, 255))
    glow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d, g = ImageDraw.Draw(base, "RGBA"), ImageDraw.Draw(glow)
    for name, tex, p, q, _ in frame_beams(f):
        bands = TEXTURES[tex]
        steps = 4                                   # curved beam: sample the arc between the attachments
        for s in range(steps):
            fa, fb = s / steps, (s + 1) / steps
            ends = []
            for t in (fa, fb):
                x, y = p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t
                rr = math.hypot(x, y)
                ang = math.atan2(p[1], p[0]) + (math.atan2(q[1], q[0]) - math.atan2(p[1], p[0])) * t
                rad_p = math.hypot(p[0], p[1]) + (math.hypot(q[0], q[1]) - math.hypot(p[0], p[1])) * t
                wdt = p[3] + (q[3] - p[3]) * t
                ends.append((ang, rad_p, wdt))
                del rr
            texpx = TEXPX[tex]
            rows = 32
            for k in range(rows):
                lo, hi = k / rows, (k + 1) / rows
                poly = []
                for (ang, rad, wdt), dd in ((ends[0], lo), (ends[1], lo), (ends[1], hi), (ends[0], hi)):
                    rr = rad + wdt / 2 - dd * wdt
                    poly.append(to_px(math.cos(ang) * rr, math.sin(ang) * rr))
                c = texpx[int((lo + hi) / 2 * 256)]
                d.polygon(poly, fill=tuple(int(x) for x in c))
                if tuple(c[:3]) == (255, 255, 255):
                    g.polygon(poly, fill=(255, 255, 255, 255))
    blur = glow.filter(ImageFilter.GaussianBlur(7))
    out = np.asarray(base, dtype=np.float32)
    gl = np.asarray(blur, dtype=np.float32)[..., 3:4] / 255.0
    out[..., :3] = np.minimum(255, out[..., :3] + gl * 150)
    return Image.fromarray(out.astype(np.uint8)).convert("RGB")


if __name__ == "__main__":
    write_textures()
    TEXPX = {n: np.asarray(Image.open(os.path.join(TEX, f"PrismBeam_{n}.png")).convert("RGBA"))[:, 0] for n in TEXTURES}
    frames = []
    t = 0.0
    while t <= 0.40:                               # 30 fps real time
        frames.append(draw(1 + t * 30 / SPEED))
        t += 1 / 30
    frames += [frames[-1]] * 0 + [Image.new("RGB", (SIZE, SIZE), (46, 44, 54))] * 12
    frames[0].save(os.path.join(PREV, "beam_preview.gif"), save_all=True, append_images=frames[1:],
                   duration=33, loop=0)
    # slow-motion strip of single moments for side-by-side checks
    stages = [4.0, 5.0, 6.0, 6.5, 8.5, 10.5]
    sheet = Image.new("RGB", (SIZE * 3, SIZE * 2))
    for i, f in enumerate(stages):
        im = draw(f)
        ImageDraw.Draw(im).text((10, 10), f"t = {(f - 1) * SPEED / 30:.3f}s", fill=(255, 255, 255))
        sheet.paste(im, ((i % 3) * SIZE, (i // 3) * SIZE))
    sheet.save(os.path.join(PREV, "beam_stages.png"))
    print("textures:", sorted(os.listdir(TEX)))
    print("preview:", PREV)
