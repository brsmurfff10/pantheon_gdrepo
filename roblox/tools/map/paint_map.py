"""Paints Pantheon Online zone maps: an illustrated parchment map per zone, rendered from the zone module's data.

    python roblox/tools/map/paint_map.py                 # every zone in Shared/Online/Zones (Index.lua + the folder)
    python roblox/tools/map/paint_map.py Outskirts Yomi  # just these
    options: --luau <luau.exe> (or env LUAU), --width 1024, --ss 2 (supersampling), --no-manifest, --no-lua,
             --manifest-only (just re-add the "Map" entries to assets/icons/manifest.json, e.g. after build_icons.py
             rewrote it; run it before the icon upload / make_icons_lua step)

Outputs, per zone:
  roblox/assets/maps/<ZoneId>.png    the map (labels OFF: the UI draws names and markers so they stay crisp)
  roblox/assets/maps/<ZoneId>.json   its layout: image size, the world->pixel transform (zone-LOCAL studs:
                                     px = OffsetX + x * Scale, py = OffsetY + z * Scale; -Z is north = up), the
                                     drawn map rect, the cartouche rect (the UI writes the zone name in it), the
                                     compass centre
and, for all zones together:
  roblox/src/StarterPlayer/StarterPlayerScripts/Controllers/Online/MapLayouts.lua   (generated: the same layouts
                                     for MapUi / Minimap)
  roblox/assets/maps/Fog.png         the fog-of-war cloud sprite MapUi tiles over undiscovered cells (Map kind "Fog")
  roblox/assets/icons/manifest.json  "Map" entries (read-modify-write: other kinds are kept) so the icon upload
                                     pipeline uploads the PNGs and Shared/Icons.lua gets Icons.Get("Map", zoneId)

Style: aged paper; terrain from the zone's fill list (sand floor, hatched and shaded cliffs and mesas with ink
contours, stippled rippled dunes, water with ink wave lines, grass by the oasis, cracked salt flats, paved squares),
roads as dashed ink paths from the road strips, walls from the Collision boxes, kit props and clutter as tiny ink
glyphs, a Greek-key border, a compass rose and an empty cartouche.

A zone may carry an optional `Map = { Margin = studs, Paper = {r,g,b}, Tint = {r,g,b} }` table to tune its sheet,
plus (wave 5) `Wash = { [material] = {r,g,b} }` overrides of the WASH palette and `WaterTint = { {r,g,b} shallow,
{r,g,b} deep }`. Sunk CrackedLava (below the floor: Gehenna's lava rivers and pools) is painted as glowing lava with
an ink shore and dark crust strokes.
"""

import json
import math
import os
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

import zone_to_json

HERE = os.path.dirname(os.path.abspath(__file__))
ROBLOX = zone_to_json.ROBLOX
OUT_DIR = os.path.join(ROBLOX, "assets", "maps")
MANIFEST = os.path.join(ROBLOX, "assets", "icons", "manifest.json")
LAYOUT_LUA = os.path.join(ROBLOX, "src", "StarterPlayer", "StarterPlayerScripts", "Controllers", "Online",
                          "MapLayouts.lua")

INK = (58, 38, 24)
INK_SOFT = (96, 68, 44)
PAPER = (231, 212, 170)

# Map wash colour per terrain material (multiplied into the paper), and whether it reads as "rock" (hatched).
WASH = {
    "Sand": (252, 240, 214),
    "Limestone": (255, 248, 228),
    "Salt": (255, 252, 240),
    "Ground": (240, 220, 182),
    "Mud": (196, 160, 112),
    "Grass": (176, 196, 120),
    "LeafyGrass": (190, 206, 132),
    "Pavement": (236, 222, 192),
    "Cobblestone": (224, 206, 172),
    "Sandstone": (236, 198, 148),
    "Rock": (196, 170, 146),
    "Basalt": (160, 146, 140),
    "Slate": (176, 170, 168),
    "Granite": (196, 186, 176),
    "Snow": (255, 255, 255),
    "Glacier": (220, 240, 250),
    "Ice": (220, 236, 246),
    "Water": (126, 172, 178),
    "Asphalt": (170, 160, 150),
    "Concrete": (220, 214, 200),
    "Brick": (210, 150, 120),
    "WoodPlanks": (200, 160, 110),
    "CrackedLava": (200, 110, 70),
    "Grass2": (170, 190, 120),
}
ROCKY = {"Rock", "Basalt", "Slate", "Granite", "Sandstone", "CrackedLava", "Brick", "Concrete"}
GREEN = {"Grass", "LeafyGrass"}
PAVED = {"Pavement", "Cobblestone", "Concrete", "Brick", "Asphalt"}
MOUNTAIN_HEIGHT = 30  # studs above the floor: taller rock is drawn as mountain glyphs
ROAD_MATERIALS = {"Sandstone", "Ground", "Pavement", "Cobblestone", "Limestone", "Mud", "Asphalt", "Concrete",
                  "Slate", "WoodPlanks"}


def vec(v, default=(0.0, 0.0, 0.0)):
    if isinstance(v, (list, tuple)) and len(v) >= 3:
        return float(v[0]), float(v[1]), float(v[2])
    return default


# --------------------------------------------------------------------------------------------------
# Layout: where the world goes on the sheet
# --------------------------------------------------------------------------------------------------

def layout_for(zone, width, ss):
    region = zone.get("Region") or {}
    cx, _, cz = vec(region.get("Center"))
    hx = float(region.get("HalfSizeX") or 500)
    hz = float(region.get("HalfSizeZ") or 400)
    opts = zone.get("Map") or {}
    margin = float(opts.get("Margin") or 55)
    border = 36  # final px: the decorative frame
    min_x, max_x = cx - hx - margin, cx + hx + margin
    min_z, max_z = cz - hz - margin, cz + hz + margin
    scale = (width - border * 2) / (max_x - min_x)
    height = int(round((max_z - min_z) * scale + border * 2))
    layout = {
        "ZoneId": zone["Id"],
        "Width": width,
        "Height": height,
        "Scale": scale,
        "OffsetX": border - min_x * scale,
        "OffsetY": border - min_z * scale,
        "Bounds": {"MinX": min_x, "MaxX": max_x, "MinZ": min_z, "MaxZ": max_z},
        "MapRect": {"X": border, "Y": border, "W": width - border * 2, "H": height - border * 2},
        "Region": {"CenterX": cx, "CenterZ": cz, "HalfSizeX": hx, "HalfSizeZ": hz},
        "Border": border,
    }
    return layout


def to_px(layout, x, z, ss=1):
    return ((layout["OffsetX"] + x * layout["Scale"]) * ss, (layout["OffsetY"] + z * layout["Scale"]) * ss)


def key_points(zone):
    pts = []
    for w in zone.get("Waypoints") or []:
        pts.append(vec(w.get("Position")))
    for c in zone.get("Camps") or []:
        pts.append(vec(c.get("Center")))
    for k in ("Boss", "Town"):
        if isinstance(zone.get(k), dict):
            pts.append(vec(zone[k].get("Center")))
    if isinstance(zone.get("Gate"), dict):
        pts.append(vec(zone["Gate"].get("Position")))
    return pts


def place_ornaments(zone, layout):
    """Cartouche and compass go into the two emptiest corners of the map rect (fewest key places nearby)."""
    rect = layout["MapRect"]
    cw, ch = 300, 66
    pad = 16
    corners = {
        "TL": (rect["X"] + pad, rect["Y"] + pad),
        "TR": (rect["X"] + rect["W"] - pad - cw, rect["Y"] + pad),
        "BL": (rect["X"] + pad, rect["Y"] + rect["H"] - pad - ch),
        "BR": (rect["X"] + rect["W"] - pad - cw, rect["Y"] + rect["H"] - pad - ch),
    }
    pts = [to_px(layout, p[0], p[2]) for p in key_points(zone)]

    def crowd(x, y, w, h):
        score = 0.0
        for px, py in pts:
            dx = max(x - px, 0, px - (x + w))
            dy = max(y - py, 0, py - (y + h))
            score += math.exp(-(dx * dx + dy * dy) / (2 * 60 ** 2))
        return score

    order = sorted(corners, key=lambda k: crowd(*corners[k], cw, ch) + (0.01 if k.startswith("T") else 0))
    cart = order[0]
    x, y = corners[cart]
    layout["Cartouche"] = {"X": x, "Y": y, "W": cw, "H": ch}
    # compass: the emptiest corner left, preferring the opposite side
    r = 58
    comp_corners = {
        "TL": (rect["X"] + pad + r + 10, rect["Y"] + pad + r + 10),
        "TR": (rect["X"] + rect["W"] - pad - r - 10, rect["Y"] + pad + r + 10),
        "BL": (rect["X"] + pad + r + 10, rect["Y"] + rect["H"] - pad - r - 10),
        "BR": (rect["X"] + rect["W"] - pad - r - 10, rect["Y"] + rect["H"] - pad - r - 10),
    }
    rest = [k for k in order if k != cart]
    rest.sort(key=lambda k: crowd(comp_corners[k][0] - r, comp_corners[k][1] - r, 2 * r, 2 * r)
              + (0 if (k[0] != cart[0] and k[1] != cart[1]) else 0.3))
    cx, cy = comp_corners[rest[0]]
    layout["Compass"] = {"X": cx, "Y": cy, "R": r}


# --------------------------------------------------------------------------------------------------
# Terrain raster: the surface height and material per pixel, from the fill list
# --------------------------------------------------------------------------------------------------

class Raster:
    def __init__(self, layout, ss):
        self.ss = ss
        self.w = layout["Width"] * ss
        self.h = layout["Height"] * ss
        self.scale = layout["Scale"] * ss
        self.ox = layout["OffsetX"] * ss
        self.oy = layout["OffsetY"] * ss
        self.top = np.full((self.h, self.w), -60.0, np.float32)
        self.mat = np.zeros((self.h, self.w), np.int16)
        self.materials = ["Sand"]

    def mat_id(self, name):
        if name not in self.materials:
            self.materials.append(name)
        return self.materials.index(name)

    def window(self, x0, x1, z0, z1):
        """Pixel window covering world box; returns (slices, world x grid, world z grid) or None."""
        px0 = int(math.floor(self.ox + x0 * self.scale)) - 1
        px1 = int(math.ceil(self.ox + x1 * self.scale)) + 1
        py0 = int(math.floor(self.oy + z0 * self.scale)) - 1
        py1 = int(math.ceil(self.oy + z1 * self.scale)) + 1
        px0, py0 = max(px0, 0), max(py0, 0)
        px1, py1 = min(px1, self.w), min(py1, self.h)
        if px1 <= px0 or py1 <= py0:
            return None
        xs = (np.arange(px0, px1) + 0.5 - self.ox) / self.scale
        zs = (np.arange(py0, py1) + 0.5 - self.oy) / self.scale
        X, Z = np.meshgrid(xs, zs)
        return (slice(py0, py1), slice(px0, px1)), X, Z

    def fill(self, shape):
        kind = shape.get("Shape")
        material = shape.get("Material") or "Sand"
        cx, cy, cz = vec(shape.get("Center"))
        if kind in ("Block", "Wedge"):
            sx, sy, sz = vec(shape.get("Size"), (8, 8, 8))
            yaw = math.radians(float(shape.get("Yaw") or 0))
            ext = math.hypot(sx, sz) / 2
            win = self.window(cx - ext, cx + ext, cz - ext, cz + ext)
            if not win:
                return
            sl, X, Z = win
            dx, dz = X - cx, Z - cz
            c, s = math.cos(yaw), math.sin(yaw)
            lx = c * dx - s * dz
            lz = s * dx + c * dz
            inside = (np.abs(lx) <= sx / 2) & (np.abs(lz) <= sz / 2)
            bottom = np.full(X.shape, cy - sy / 2, np.float32)
            if kind == "Block":
                topv = np.full(X.shape, cy + sy / 2, np.float32)
            else:  # wedge: full height at +Z, down to the bottom at -Z
                topv = (cy - sy / 2 + sy * (lz + sz / 2) / sz).astype(np.float32)
        elif kind == "Ball":
            r = float(shape.get("Radius") or 8)
            win = self.window(cx - r, cx + r, cz - r, cz + r)
            if not win:
                return
            sl, X, Z = win
            d2 = (X - cx) ** 2 + (Z - cz) ** 2
            inside = d2 <= r * r
            hh = np.sqrt(np.maximum(r * r - d2, 0)).astype(np.float32)
            topv, bottom = cy + hh, cy - hh
        elif kind == "Cylinder":
            r = float(shape.get("Radius") or 8)
            height = float(shape.get("Height") or 4)
            win = self.window(cx - r, cx + r, cz - r, cz + r)
            if not win:
                return
            sl, X, Z = win
            inside = (X - cx) ** 2 + (Z - cz) ** 2 <= r * r
            topv = np.full(X.shape, cy + height / 2, np.float32)
            bottom = np.full(X.shape, cy - height / 2, np.float32)
        else:
            return
        top = self.top[sl]
        mat = self.mat[sl]
        if material == "Air":
            carve = inside & (topv >= top - 0.01) & (bottom < top)
            top[carve] = bottom[carve]
        else:
            cover = inside & (topv >= top - 0.01)
            top[cover] = topv[cover]
            mat[cover] = self.mat_id(material)


# --------------------------------------------------------------------------------------------------
# Image helpers
# --------------------------------------------------------------------------------------------------

def smooth_noise(h, w, cell, rng, octaves=4):
    total = np.zeros((h, w), np.float32)
    amp, norm = 1.0, 0.0
    for o in range(octaves):
        c = max(int(cell / (2 ** o)), 2)
        small = rng.random((h // c + 3, w // c + 3)).astype(np.float32)
        img = Image.fromarray((small * 255).astype(np.uint8)).resize(((w // c + 3) * c, (h // c + 3) * c),
                                                                       Image.BICUBIC)
        arr = np.asarray(img, np.float32)[:h, :w] / 255.0
        total += arr * amp
        norm += amp
        amp *= 0.5
    return total / norm


def _box(arr, r, axis):
    """Box blur of half-width r along axis (edge-padded), via a running sum."""
    if r < 1:
        return arr
    pad = [(0, 0)] * arr.ndim
    pad[axis] = (r + 1, r)
    a = np.pad(arr, pad, mode="edge")
    c = np.cumsum(a, axis=axis, dtype=np.float64)
    n = arr.shape[axis]
    hi = np.take(c, np.arange(2 * r + 1, 2 * r + 1 + n), axis=axis)
    lo = np.take(c, np.arange(0, n), axis=axis)
    return ((hi - lo) / (2 * r + 1)).astype(np.float32)


def blur(arr, radius):
    """Gaussian-like blur of a float array (three box passes per axis)."""
    if radius <= 0:
        return arr.astype(np.float32)
    # three boxes of width w approximate a gaussian of sigma: w = sqrt(12 sigma^2 / 3 + 1)
    w = math.sqrt(4 * radius * radius + 1)
    r = max(int(round((w - 1) / 2)), 1)
    out = arr.astype(np.float32)
    for _ in range(3):
        out = _box(out, r, 0)
        out = _box(out, r, 1)
    return out


def blur_rgb(arr, radius):
    return np.stack([blur(arr[..., i], radius) for i in range(arr.shape[2])], axis=-1)


def edges(mask, width=1):
    """Pixels of `mask` on its boundary."""
    m = mask.astype(bool)
    e = np.zeros_like(m)
    for dy, dx in ((0, 1), (1, 0), (0, -1), (-1, 0)):
        e |= m & ~np.roll(np.roll(m, dy, 0), dx, 1)
    if width > 1:
        e = blur(e.astype(np.float32), width * 0.5) > 0.15
    return e


def composite_ink(base, ink_layer):
    """Alpha-composite an RGBA PIL layer onto a float RGB array."""
    layer = np.asarray(ink_layer, np.float32) / 255.0
    a = layer[..., 3:4]
    return base * (1 - a) + layer[..., :3] * 255.0 * a


# --------------------------------------------------------------------------------------------------
# Painting
# --------------------------------------------------------------------------------------------------

def paint_zone(zone, width=1024, ss=2):
    zid = zone["Id"]
    seed = sum(ord(ch) * (i + 1) for i, ch in enumerate(zid))
    rng = np.random.default_rng(seed)
    layout = layout_for(zone, width, ss)
    place_ornaments(zone, layout)
    R = Raster(layout, ss)
    for shape in zone.get("Terrain") or []:
        R.fill(shape)
    H, W = R.h, R.w
    S = R.scale  # px per stud at working resolution
    opts = zone.get("Map") or {}
    paper_rgb = tuple(opts.get("Paper") or PAPER)

    mats = R.materials
    mat = R.mat
    top = R.top
    floor = 0.0

    def mask_of(names):
        ids = [i for i, n in enumerate(mats) if n in names]
        return np.isin(mat, ids) if ids else np.zeros_like(mat, bool)

    water = mask_of({"Water"})
    raised = (top > floor + 1.5) & ~water
    low = (top < floor - 1.0) & ~water
    # tall rock (cliffs, massifs) is drawn as ranges of little mountains; lower rock (mesas) in plan with contours
    mountain = mask_of(ROCKY) & (top > MOUNTAIN_HEIGHT)
    mountain = blur(mountain.astype(np.float32), 1.5 * ss) > 0.5

    # ---------------- paper
    n1 = smooth_noise(H, W, 160 * ss, rng, 5)
    n2 = smooth_noise(H, W, 24 * ss, rng, 3)
    fib = smooth_noise(H, W, 3 * ss, rng, 1)
    paper = np.empty((H, W, 3), np.float32)
    for i in range(3):
        paper[..., i] = paper_rgb[i]
    paper *= (0.90 + 0.16 * n1)[..., None]
    paper *= (0.97 + 0.05 * n2)[..., None]
    paper *= (0.985 + 0.03 * fib)[..., None]
    # tea stains: irregular blotches with darker tide lines, and one broken cup ring
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    blot = smooth_noise(H, W, 110 * ss, rng, 3)
    stain = np.clip((blot - 0.6) * 5, 0, 1)
    tide = np.clip(1 - np.abs(blot - 0.6) * 40, 0, 1)
    paper *= (1 - 0.06 * stain - 0.05 * tide)[..., None]
    sx, sy = rng.uniform(0.2, 0.8) * W, rng.uniform(0.2, 0.8) * H
    rad = rng.uniform(50, 80) * ss
    d = np.sqrt((xx - sx) ** 2 + (yy - sy) ** 2)
    ring = np.exp(-((d - rad) / (2.5 * ss)) ** 2) * np.clip((n2 - 0.4) * 4, 0, 1) * 0.07
    paper *= (1 - ring)[..., None]

    # ---------------- terrain washes
    wash = np.ones((H, W, 3), np.float32) * 255
    palette = dict(WASH)
    for name, rgb in (opts.get("Wash") or {}).items():
        palette[name] = tuple(rgb)
    for i, name in enumerate(mats):
        m = mat == i
        if m.any():
            wash[m] = palette.get(name, (235, 220, 190))
    # raised ground a touch deeper the higher it climbs; carved ground (banks, the dry channel) darker
    lift = np.clip(top / 60.0, 0, 1)
    wash *= (1 - 0.10 * lift)[..., None]
    wash[low] *= 0.92
    wash[mountain] = (238, 220, 186)
    # floor-level sandstone (squares, roads) is paving, not cliff: much paler
    floor_sandstone = (mat == R.mat_id("Sandstone")) & ~raised
    wash[floor_sandstone] = (244, 222, 182)
    # watercolour softness: floor-level washes bleed more than the crisp raised ground
    soft = blur_rgb(wash, 3.0 * ss)
    crisp = blur_rgb(wash, 1.0 * ss)
    rmask = blur(raised.astype(np.float32), 1.0 * ss)[..., None]
    wash = soft * (1 - rmask) + crisp * rmask
    img = paper * wash / 255.0

    # watercolour pooling: darker rims at wash borders
    for names, strength in ((GREEN, 0.18), ({"Water"}, 0.25), ({"Salt"}, 0.08), (PAVED, 0.10),
                            ({"Mud"}, 0.08)):
        m = mask_of(names).astype(np.float32)
        if m.any():
            inner = m - blur(m, 3 * ss)
            rim = np.clip(inner * 2.5, 0, 1) * m
            img *= (1 - strength * rim)[..., None]

    # ---------------- relief: shaded with light from the north-west
    hgt = np.clip(top, -10, 120)
    hs = blur(hgt, 2.5 * ss)
    gy, gx = np.gradient(hs)
    k = 1.0 / max(S, 0.5)  # studs per pixel -> slope in studs/stud
    nx, nz = -gx / k * 0.35, -gy / k * 0.35
    norm = np.sqrt(nx * nx + nz * nz + 1)
    light = np.array([-0.55, 0.65, -0.52])
    light /= np.linalg.norm(light)
    shade = (nx * light[0] + 1 * light[1] + nz * light[2]) / norm
    flat_shade = light[1]
    rel = np.clip(shade - flat_shade, -1, 1)
    relief_mask = np.clip(blur((hgt > 1.0).astype(np.float32), 1.5 * ss) * 1.4, 0, 1)
    relief_mask *= 1 - blur(mountain.astype(np.float32), 2 * ss)
    img *= (1 + rel * 0.55 * relief_mask)[..., None]
    # cast shadow to the south-east of raised ground onto the floor
    shadow_src = blur(np.clip(hgt, 0, 40) / 40.0, 3 * ss)
    off = int(6 * ss)
    cast = np.zeros_like(shadow_src)
    cast[off:, off:] = shadow_src[:-off, :-off]
    cast = np.clip(cast - shadow_src * 1.2, 0, 1)
    img *= (1 - 0.35 * cast)[..., None]

    ink = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(ink)
    ink_rgb = INK

    def a(alpha):
        return ink_rgb + (int(alpha),)

    # ---------------- hatching on rock (engraved shadow side + light everywhere on cliffs)
    rocky = mask_of(ROCKY) & raised
    tall = rocky & (top > 8) & ~mountain
    period = 5 * ss
    diag = ((xx + yy) % period) < (1.0 * ss)
    diag2 = ((xx - yy) % (period * 1.4)) < (0.9 * ss)
    hatch = tall & diag & (rel < 0.02)
    hatch |= tall & diag2 & (rel < -0.12)
    hatch_a = np.zeros((H, W), np.float32)
    hatch_a[hatch] = 0.42
    hatch_a = np.maximum(hatch_a, blur(hatch_a, 0.5 * ss) * 0.8)

    # ---------------- contours (ink) on raised ground, bold footprint outline
    step = 7.0
    level = np.floor(np.maximum(hs, 0) / step)
    contour = np.zeros((H, W), bool)
    for dy, dx in ((0, 1), (1, 0)):
        contour |= level != np.roll(np.roll(level, dy, 0), dx, 1)
    contour &= (hs > 2.5) & ~mountain & ~mask_of({"Sand"})
    footprint = edges(raised & (top > floor + 2.5) & ~mountain & ~mask_of({"Sand"}))
    footprint = blur(footprint.astype(np.float32), 0.6 * ss) > 0.12
    sand_edge = edges(raised & mask_of({"Sand"}) & (top > floor + 2.5))
    sand_edge = blur(sand_edge.astype(np.float32), 0.5 * ss) > 0.2

    # ---------------- dunes: sand that rises; ripples + stipple
    sandy = mask_of({"Sand"}) & raised
    ripple_phase = (xx * 0.6 + yy * 0.8) / (3.2 * ss) + hs * 0.35
    ripples = sandy & (np.abs(np.sin(ripple_phase)) < 0.10) & (rel > -0.6)
    stipple_p = np.clip(0.02 + (-rel) * 0.25, 0, 0.3)
    dots = sandy & (rng.random((H, W)) < stipple_p * 0.35)
    # floor sand also gets very sparse stipple for texture
    floor_sand = (mat == R.mat_id("Sand")) & ~raised & ~water
    dots |= floor_sand & (rng.random((H, W)) < 0.0035)

    # ---------------- salt cracks (voronoi)
    salt = mask_of({"Salt"})
    crack = np.zeros((H, W), bool)
    if salt.any():
        ys, xs = np.nonzero(salt)
        y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
        cell = 16 * ss
        gxn, gyn = (x1 - x0) // cell + 2, (y1 - y0) // cell + 2
        seeds = []
        for gyi in range(gyn):
            for gxi in range(gxn):
                seeds.append((x0 + (gxi + rng.uniform(0.1, 0.9)) * cell, y0 + (gyi + rng.uniform(0.1, 0.9)) * cell))
        seeds = np.array(seeds, np.float32)
        sub_y, sub_x = np.mgrid[y0:y1, x0:x1].astype(np.float32)
        d1 = np.full(sub_x.shape, 1e9, np.float32)
        d2 = np.full(sub_x.shape, 1e9, np.float32)
        for sxp, syp in seeds:
            d = np.sqrt((sub_x - sxp) ** 2 + (sub_y - syp) ** 2)
            closer = d < d1
            d2 = np.where(closer, d1, np.minimum(d2, d))
            d1 = np.where(closer, d, d1)
        c = (d2 - d1) < 1.1 * ss
        crack[y0:y1, x0:x1] = c
        crack &= salt & ~edges(salt, 2)

    # ---------------- paving: faint tile grid on paved squares
    paved = mask_of(PAVED) & ~raised
    tile = 7 * ss
    grid = paved & (((xx % tile) < 0.8 * ss) | ((yy % tile) < 0.8 * ss))

    # ---------------- grass tufts
    green = mask_of(GREEN) & ~water

    # compose the ink rasters
    ink_a = np.zeros((H, W), np.float32)
    ink_a = np.maximum(ink_a, hatch_a)
    ink_a = np.maximum(ink_a, contour.astype(np.float32) * 0.30)
    ink_a = np.maximum(ink_a, footprint.astype(np.float32) * 0.85)
    ink_a = np.maximum(ink_a, sand_edge.astype(np.float32) * 0.28)
    ink_a = np.maximum(ink_a, ripples.astype(np.float32) * 0.22)
    ink_a = np.maximum(ink_a, dots.astype(np.float32) * 0.55)
    ink_a = np.maximum(ink_a, crack.astype(np.float32) * 0.45)
    ink_a = np.maximum(ink_a, grid.astype(np.float32) * 0.12)
    img = img * (1 - ink_a[..., None]) + np.array(INK, np.float32)[None, None, :] * ink_a[..., None]

    # ---------------- water: wash, deep centre, ink shore line, wave strokes
    if water.any():
        wf = water.astype(np.float32)
        depth = blur(wf, 4 * ss)
        water_tint = opts.get("WaterTint") or [(96, 150, 166), (62, 112, 140)]
        blue = np.array(water_tint[0], np.float32)
        deep = np.array(water_tint[1], np.float32)
        tint = blue[None, None, :] * (1 - depth[..., None]) + deep[None, None, :] * depth[..., None]
        img = np.where(water[..., None], img * 0.35 + tint * 0.65 * (img / 230.0), img)
        shore = blur(edges(water).astype(np.float32), 0.6 * ss) > 0.15
        img = np.where(shore[..., None], img * 0.35 + np.array(INK, np.float32) * 0.65, img)
        # a second, faint ripple line just outside the shore
        outer = edges(blur(wf, 2.2 * ss) > 0.05) & ~water
        img = np.where(outer[..., None], img * 0.75 + np.array(INK_SOFT, np.float32) * 0.25, img)
        ys, xs = np.nonzero(water & (depth > 0.55))
        if len(xs):
            count = max(int(len(xs) / (90 * ss * ss)), 1)
            pick = rng.choice(len(xs), size=min(count, len(xs)), replace=False)
            for i in pick:
                x, y = xs[i], ys[i]
                L = 4 * ss
                draw.arc([x - L, y - L * 0.6, x, y + L * 0.6], 200, 340, fill=(235, 245, 245, 170), width=max(ss, 1))
                draw.arc([x, y - L * 0.6, x + L, y + L * 0.6], 200, 340, fill=(235, 245, 245, 170), width=max(ss, 1))

    # ---------------- lava (sunk CrackedLava): a hot wash, a brighter core, an ink shore and dark crust strokes
    lava = mask_of({"CrackedLava"}) & low
    if lava.any():
        lf = lava.astype(np.float32)
        heat = blur(lf, 3 * ss)
        rim_c = np.array([214, 84, 40], np.float32)
        core_c = np.array([255, 196, 92], np.float32)
        tint = rim_c[None, None, :] * (1 - heat[..., None]) + core_c[None, None, :] * heat[..., None]
        img = np.where(lava[..., None], img * 0.2 + tint * 0.8 * np.clip(img / 200.0, 0.8, 1.2), img)
        shore = blur(edges(lava).astype(np.float32), 0.6 * ss) > 0.15
        img = np.where(shore[..., None], img * 0.3 + np.array(INK, np.float32) * 0.7, img)
        glow = np.clip(blur(lf, 5 * ss) - lf, 0, 1)
        img *= (1 + 0.18 * glow)[..., None] * np.array([1.0, 0.9, 0.8], np.float32)[None, None, :] ** glow[..., None]
        ys, xs = np.nonzero(lava & (heat > 0.5))
        if len(xs):
            count = max(int(len(xs) / (70 * ss * ss)), 1)
            for i in rng.choice(len(xs), size=min(count, len(xs)), replace=False):
                x, y = xs[i], ys[i]
                L = rng.uniform(2.5, 5) * ss
                ang = rng.uniform(0, math.pi)
                draw.line([(x - math.cos(ang) * L, y - math.sin(ang) * L), (x + math.cos(ang) * L, y + math.sin(ang) * L)],
                          fill=(70, 30, 20, 170), width=max(ss, 1))

    # grass tufts (little ink "v"s)
    ys, xs = np.nonzero(green)
    if len(xs):
        count = int(len(xs) / (55 * ss * ss))
        for i in rng.choice(len(xs), size=min(count, len(xs)), replace=False):
            x, y = xs[i], ys[i]
            g = (70, 90, 40, 170)
            draw.line([(x - 2 * ss, y - 2 * ss), (x, y)], fill=g, width=max(ss // 2, 1))
            draw.line([(x + 2 * ss, y - 2.5 * ss), (x, y)], fill=g, width=max(ss // 2, 1))

    # ---------------- hachures: short downhill strokes along cliff faces (the engraver's mountains)
    slope = np.sqrt(gx * gx + gy * gy) * S
    sand_id = R.mat_id("Sand")
    spacing = int(4 * ss)
    for y in range(spacing, H - spacing, spacing):
        for x in range(spacing, W - spacing, spacing):
            jx = x + int(rng.integers(-spacing // 2, spacing // 2 + 1))
            jy = y + int(rng.integers(-spacing // 2, spacing // 2 + 1))
            if not (0 <= jx < W and 0 <= jy < H):
                continue
            sv = slope[jy, jx]
            if sv < 0.35 or hs[jy, jx] < 3 or water[jy, jx] or mountain[jy, jx] or mat[jy, jx] == sand_id:
                continue
            dxg, dyg = gx[jy, jx], gy[jy, jx]
            m = math.hypot(dxg, dyg)
            if m < 1e-4:
                continue
            ux, uy = -dxg / m, -dyg / m  # downhill
            L = min(3 + sv * 2.2, 8) * ss
            dark = rel[jy, jx] < 0.05
            alpha = 150 if dark else 80
            draw.line([(jx, jy), (jx + ux * L, jy + uy * L)], fill=a(alpha), width=max(int(ss * 0.7), 1))

    # ---------------- roads: dashed ink paths along the flat road strips
    def is_strip(t):
        if t.get("Shape") != "Block" or t.get("Material") not in ROAD_MATERIALS:
            return False
        sx, sy, sz = vec(t.get("Size"), (0, 0, 0))
        cy = vec(t.get("Center"))[1]
        return sy <= 6 and cy <= floor and cy >= floor - 4 and sz >= sx * 1.6 and sx <= 24 and t.get("Solid") is False

    strips = [t for t in zone.get("Terrain") or [] if is_strip(t)]
    # river banks are strips too (LeafyGrass / Mud) and are excluded by material; the town's main street isn't
    road_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    rd = ImageDraw.Draw(road_layer)
    for t in strips:
        cx, _, cz = vec(t["Center"])
        sx, _, sz = vec(t["Size"])
        yaw = math.radians(float(t.get("Yaw") or 0))
        ux, uz = math.sin(yaw), math.cos(yaw)
        half = sz / 2 - 0.5
        ax, az = cx - ux * half, cz - uz * half
        bx, bz = cx + ux * half, cz + uz * half
        p0 = to_px(layout, ax, az, ss)
        p1 = to_px(layout, bx, bz, ss)
        major = sx >= 13 and t["Material"] != "Ground"
        # a pale band under the dashes (worn road)
        rd.line([p0, p1], fill=(255, 246, 222, 70 if major else 40), width=int(sx * S * 0.55))
    road_layer = road_layer.filter(ImageFilter.GaussianBlur(1.2 * ss))
    dash_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    dd = ImageDraw.Draw(dash_layer)
    for t in strips:
        cx, _, cz = vec(t["Center"])
        sx, _, sz = vec(t["Size"])
        yaw = math.radians(float(t.get("Yaw") or 0))
        ux, uz = math.sin(yaw), math.cos(yaw)
        major = sx >= 13 and t["Material"] != "Ground"
        dash, gap = (6 * ss, 4 * ss) if major else (3 * ss, 4 * ss)
        length = (sz - 1) * S
        p0 = to_px(layout, cx - ux * (sz / 2 - 0.5), cz - uz * (sz / 2 - 0.5), ss)
        dirx, diry = ux, uz
        sdist = 0.0
        # phase from world position so dashes on joined strips line up roughly
        sdist = -((p0[0] * 0.37 + p0[1] * 0.61) % (dash + gap))
        while sdist < length:
            s0, s1 = max(sdist, 0), min(sdist + dash, length)
            if s1 > s0:
                dd.line([(p0[0] + dirx * s0, p0[1] + diry * s0), (p0[0] + dirx * s1, p0[1] + diry * s1)],
                        fill=a(200 if major else 150), width=max(int(ss * (1.4 if major else 1.0)), 1))
            sdist += dash + gap
    img = composite_ink(img, ink)
    ink = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(ink)
    relief_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw_dunes(ImageDraw.Draw(relief_layer), sandy & (top > floor + 3), ss, rng)
    draw_mountains(ImageDraw.Draw(relief_layer), mountain, top, ss, rng)
    rsh = np.asarray(relief_layer.split()[3].filter(ImageFilter.GaussianBlur(1.5 * ss)), np.float32) / 255.0
    img *= (1 - 0.22 * np.roll(np.roll(rsh, int(1.5 * ss), 0), int(1.5 * ss), 1))[..., None]
    img = composite_ink(img, relief_layer)
    img = composite_ink(img, road_layer)
    img = composite_ink(img, dash_layer)

    # ---------------- walls from the Collision boxes (town walls), towers at their corners
    wall_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    wd = ImageDraw.Draw(wall_layer)
    corners_seen = []
    for c in zone.get("Collision") or []:
        if not isinstance(c, list) or len(c) < 7:
            continue
        cx, cy, cz, sx, sy, sz, yaw = [float(v) for v in c[:7]]
        yaw = math.radians(yaw)
        ux, uz = math.sin(yaw), math.cos(yaw)  # local Z in world
        vx, vz = math.cos(yaw), -math.sin(yaw)  # local X in world
        if max(sx, sz) < 10:  # a tower / post: remember it
            corners_seen.append((cx, cz, max(sx, sz)))
            continue
        pts = []
        for lx, lz in ((-sx / 2, -sz / 2), (sx / 2, -sz / 2), (sx / 2, sz / 2), (-sx / 2, sz / 2)):
            wx, wz = cx + vx * lx + ux * lz, cz + vz * lx + uz * lz
            pts.append(to_px(layout, wx, wz, ss))
        wd.polygon(pts, fill=(214, 180, 130, 255), outline=a(255))
        # a thick ink line down the middle of thin walls
        if min(sx, sz) * S < 3 * ss:
            if sz >= sx:
                e0 = to_px(layout, cx - ux * sz / 2, cz - uz * sz / 2, ss)
                e1 = to_px(layout, cx + ux * sz / 2, cz + uz * sz / 2, ss)
            else:
                e0 = to_px(layout, cx - vx * sx / 2, cz - vz * sx / 2, ss)
                e1 = to_px(layout, cx + vx * sx / 2, cz + vz * sx / 2, ss)
            wd.line([e0, e1], fill=a(255), width=int(3.2 * ss))
            wd.line([e0, e1], fill=(226, 196, 150, 255), width=int(1.4 * ss))
            # crenellation ticks on the outside
            L = math.hypot(e1[0] - e0[0], e1[1] - e0[1])
            if L > 1:
                tx, ty = (e1[0] - e0[0]) / L, (e1[1] - e0[1]) / L
                step_px = 4 * ss
                s = step_px / 2
                while s < L:
                    bx, by = e0[0] + tx * s, e0[1] + ty * s
                    wd.line([(bx - ty * 1.5 * ss, by + tx * 1.5 * ss), (bx - ty * 3 * ss, by + tx * 3 * ss)],
                            fill=a(210), width=max(ss, 1))
                    s += step_px
    for cx, cz, size in corners_seen:
        x, y = to_px(layout, cx, cz, ss)
        r = max(size * S * 0.7, 3.4 * ss)
        wd.ellipse([x - r, y - r, x + r, y + r], fill=(222, 188, 138, 255), outline=a(255), width=max(ss, 1))
        wd.ellipse([x - r * 0.45, y - r * 0.45, x + r * 0.45, y + r * 0.45], fill=a(200))
    img = composite_ink(img, wall_layer)

    # ---------------- props and clutter as tiny ink glyphs
    glyph = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glyph)
    draw_props(gd, zone, layout, ss, rng)
    draw_scatter(gd, zone, layout, ss, rng)
    # soft drop shadow under glyphs for a little lift
    shadow = glyph.split()[3].filter(ImageFilter.GaussianBlur(1.2 * ss))
    sh = np.asarray(shadow, np.float32) / 255.0 * 0.25
    img *= (1 - np.roll(np.roll(sh, int(ss), 0), int(ss), 1))[..., None]
    img = composite_ink(img, ink)
    img = composite_ink(img, glyph)

    # ---------------- outside the playable region: a faint sepia veil (still readable)
    reg = layout["Region"]
    rx0, ry0 = to_px(layout, reg["CenterX"] - reg["HalfSizeX"], reg["CenterZ"] - reg["HalfSizeZ"], ss)
    rx1, ry1 = to_px(layout, reg["CenterX"] + reg["HalfSizeX"], reg["CenterZ"] + reg["HalfSizeZ"], ss)
    outside = ~((xx >= rx0) & (xx <= rx1) & (yy >= ry0) & (yy <= ry1))
    veil = blur(outside.astype(np.float32), 10 * ss)
    img = img * (1 - 0.16 * veil[..., None]) + np.array([120, 90, 60], np.float32) * 0.16 * veil[..., None] * 0.5

    # ---------------- edge burn and vignette
    dist_edge = np.minimum.reduce([xx, yy, W - 1 - xx, H - 1 - yy]) / ss
    burn = np.clip(1 - dist_edge / 90.0, 0, 1) ** 2
    burn *= 0.6 + 0.8 * n2
    img *= (1 - 0.42 * burn)[..., None]
    img *= (1 - 0.15 * burn)[..., None] * np.array([1.0, 0.97, 0.92])[None, None, :]

    img = np.clip(img, 0, 255).astype(np.uint8)
    out = Image.fromarray(img, "RGB")
    out = out.resize((layout["Width"], layout["Height"]), Image.LANCZOS)
    out = draw_frame(out, layout, seed)
    return out, layout


# --------------------------------------------------------------------------------------------------
# Glyphs
# --------------------------------------------------------------------------------------------------

def jitter_grid(mask, step_x, step_y, rng, jitter=0.35):
    H, W = mask.shape
    pts = []
    row = 0
    for y in range(int(step_y / 2), H, int(step_y)):
        offset = step_x * 0.5 if row % 2 else 0
        row += 1
        x = step_x * 0.25 + offset
        while x < W:
            jx = int(x + rng.uniform(-jitter, jitter) * step_x)
            jy = int(y + rng.uniform(-jitter, jitter) * step_y)
            if 0 <= jx < W and 0 <= jy < H and mask[jy, jx]:
                pts.append((jy, jx))
            x += step_x
    pts.sort()
    return pts


def draw_mountains(d, mask, top, ss, rng):
    """Side-view peaks in rows (north to south, so nearer ones overlap): lit west face, hatched east face."""
    ink = INK + (255,)
    lit = (240, 224, 190, 228)
    shade = (190, 156, 116, 236)
    lw = max(int(ss * 1.0), 1)
    for jy, jx in jitter_grid(mask, 25 * ss, 13 * ss, rng):
        h = float(top[jy, jx])
        size = min(max(h / 60.0, 0.75), 1.4) * rng.uniform(0.85, 1.15)
        hh, ww = 21 * ss * size, 14 * ss * size
        px, py = jx + rng.uniform(-1.2, 1.2) * ss, jy - hh
        bl, br = (jx - ww, jy), (jx + ww, jy)
        foot = (jx + ww * rng.uniform(0.0, 0.3), jy)
        d.polygon([(px, py), bl, foot], fill=lit)
        d.polygon([(px, py), foot, br], fill=shade)
        # hatching on the shaded face, parallel to the ridge
        n = 8
        for i in range(1, n + 1):
            t = i / (n + 1)
            ax, ay = px + (br[0] - px) * t, py + (br[1] - py) * t
            bx, by = ax + (foot[0] - px) * 0.55 * (1 - t * 0.5), ay + (foot[1] - py) * 0.55 * (1 - t * 0.5)
            d.line([(ax, ay), (bx, by)], fill=INK + (150,), width=max(int(ss * 0.7), 1))
        # snow-less cap line, the ridge, the outline (open at the base)
        d.line([(px, py), (px + (foot[0] - px) * 0.55, py + (foot[1] - py) * 0.55)], fill=INK + (200,), width=lw)
        d.line([bl, (px, py), br], fill=ink, width=lw, joint="curve")
        # a little ground line at the foot
        d.line([(bl[0] - ww * 0.15, jy), (bl[0] + ww * 0.4, jy)], fill=INK + (120,), width=max(int(ss * 0.6), 1))


def draw_dunes(d, mask, ss, rng):
    """Crescent dune crests with stipple in their lee."""
    for jy, jx in jitter_grid(mask, 21 * ss, 11 * ss, rng, 0.4):
        w = rng.uniform(7, 10) * ss
        lift = rng.uniform(1.4, 2.2) * ss
        skew = rng.uniform(-0.25, 0.25)
        pts = []
        for i in range(13):
            t = -1 + i / 6
            pts.append((jx + t * w, jy - lift * (1 - t * t) + skew * t * lift))
        d.line(pts, fill=INK + (190,), width=max(int(ss * 0.9), 1), joint="curve")
        for _ in range(12):
            t = rng.uniform(-0.9, 0.9)
            x = jx + t * w * 0.95
            y = jy - lift * (1 - t * t) + skew * t * lift + rng.uniform(0.8, 3.2) * ss * (1 - abs(t) * 0.6)
            r = 0.38 * ss
            d.ellipse([x - r, y - r, x + r, y + r], fill=INK + (140,))

def draw_props(gd, zone, layout, ss, rng):
    S = layout["Scale"] * ss
    u = max(S * 1.0, 1.0)  # px per stud

    def ink(alpha=255):
        return INK + (alpha,)

    lw = max(int(ss * 0.9), 1)
    for entry in zone.get("Props") or []:
        if not isinstance(entry, list) or len(entry) < 3:
            continue
        pid = str(entry[0])
        x, y = to_px(layout, float(entry[1]), float(entry[2]), ss)
        yaw = math.radians(float(entry[3] or 0)) if len(entry) > 3 and entry[3] is not None else 0
        scale = float(entry[4] or 1) if len(entry) > 4 and entry[4] is not None else 1
        r = 2.2 * ss
        if pid.startswith("wall") or pid in ("Waypoint", "Stash", "Vendor", "floor_big_4x4") or pid.startswith("floor"):
            continue
        if pid == "Palm":
            # a palm: a trunk dot and six fronds
            for i in range(6):
                ang = yaw + i * math.pi / 3
                ex, ey = x + math.cos(ang) * 4.2 * ss, y + math.sin(ang) * 4.2 * ss
                mx, my = x + math.cos(ang + 0.35) * 2.6 * ss, y + math.sin(ang + 0.35) * 2.6 * ss
                gd.line([(x, y), (mx, my), (ex, ey)], fill=(54, 84, 40, 235), width=max(int(ss * 1.1), 1))
            gd.ellipse([x - 1.1 * ss, y - 1.1 * ss, x + 1.1 * ss, y + 1.1 * ss], fill=(90, 60, 30, 255))
        elif pid.startswith("pillar"):
            rr = r * 0.85 * scale
            if pid == "pillar_2":  # broken: a ring with a crack
                gd.ellipse([x - rr, y - rr, x + rr, y + rr], outline=ink(230), width=lw)
                gd.line([(x - rr, y + rr * 0.2), (x + rr * 0.3, y - rr * 0.4)], fill=ink(200), width=lw)
            else:
                gd.ellipse([x - rr, y - rr, x + rr, y + rr], fill=(226, 204, 166, 255), outline=ink(255), width=lw)
        elif pid.startswith("obelisk"):
            h = 6 * ss * scale
            gd.polygon([(x, y - h), (x + 1.3 * ss, y - h + 1.6 * ss), (x + 1.3 * ss, y), (x - 1.3 * ss, y),
                        (x - 1.3 * ss, y - h + 1.6 * ss)], fill=(226, 204, 166, 255), outline=ink(255))
            gd.line([(x + 1.3 * ss, y - h + 1.6 * ss), (x + 1.3 * ss, y)], fill=ink(255), width=lw)
            gd.line([(x - 2.4 * ss, y), (x + 2.4 * ss, y)], fill=ink(230), width=lw)
        elif pid.startswith("brazier"):
            gd.ellipse([x - 1.6 * ss, y - 1.6 * ss, x + 1.6 * ss, y + 1.6 * ss], fill=(200, 80, 30, 255),
                       outline=ink(255), width=max(int(ss * 0.6), 1))
            gd.polygon([(x, y - 3.6 * ss), (x + 1.0 * ss, y - 1.2 * ss), (x - 1.0 * ss, y - 1.2 * ss)],
                       fill=(226, 110, 40, 230))
        elif pid.startswith("statue_sphinx") or pid.startswith("statue"):
            # a couchant beast: a body block facing `yaw` with a head
            fx, fz = math.sin(yaw), math.cos(yaw)
            fx, fz = -fx, -fz  # the piece's -Z side looks that way
            bx, by = fx * 3 * ss, fz * 3 * ss
            px, py = -by * 0.45, bx * 0.45
            body = [(x - bx + px, y - by + py), (x + bx * 0.4 + px, y + by * 0.4 + py),
                    (x + bx * 0.4 - px, y + by * 0.4 - py), (x - bx - px, y - by - py)]
            gd.polygon(body, fill=(214, 186, 140, 255), outline=ink(255))
            hx, hy = x + bx * 0.75, y + by * 0.75
            gd.ellipse([hx - 1.3 * ss, hy - 1.3 * ss, hx + 1.3 * ss, hy + 1.3 * ss], fill=(214, 186, 140, 255),
                       outline=ink(255), width=lw)
        elif pid.startswith("sarcophagus"):
            fx, fz = math.cos(yaw), -math.sin(yaw)
            L, Wd = 3.4 * ss, 1.5 * ss
            pts = [(x + fx * L + fz * Wd, y + fz * L - fx * Wd), (x + fx * L - fz * Wd, y + fz * L + fx * Wd),
                   (x - fx * L - fz * Wd, y - fz * L + fx * Wd), (x - fx * L + fz * Wd, y - fz * L - fx * Wd)]
            gd.polygon(pts, fill=(200, 170, 120, 255), outline=ink(255))
            gd.line([(x + fx * L * 0.5, y + fz * L * 0.5), (x - fx * L * 0.5, y - fz * L * 0.5)], fill=ink(150),
                    width=max(int(ss * 0.6), 1))
        elif pid.startswith("urn"):
            gd.ellipse([x - 1.2 * ss, y - 1.0 * ss, x + 1.2 * ss, y + 1.4 * ss], fill=(176, 110, 70, 255),
                       outline=ink(255), width=max(int(ss * 0.6), 1))
        elif pid.startswith("rubble") or pid.startswith("sand_"):
            for _ in range(4):
                ox, oy = rng.uniform(-3, 3) * ss, rng.uniform(-2.4, 2.4) * ss
                rr = rng.uniform(0.6, 1.2) * ss
                gd.rectangle([x + ox - rr, y + oy - rr, x + ox + rr, y + oy + rr], fill=(206, 180, 140, 255),
                             outline=ink(220))
        elif pid.startswith("arch"):
            fx, fz = math.cos(yaw), -math.sin(yaw)
            L = 5.5 * ss * scale
            for sgn in (-1, 1):
                ex, ey = x + fx * L * sgn, y + fz * L * sgn
                gd.rectangle([ex - 1.6 * ss, ey - 1.6 * ss, ex + 1.6 * ss, ey + 1.6 * ss], fill=(226, 196, 150, 255),
                             outline=ink(255), width=lw)
            gd.line([(x - fx * L, y - fz * L), (x + fx * L, y + fz * L)], fill=ink(200), width=lw)
        elif pid.startswith("shrine"):
            gd.rectangle([x - 3 * ss, y - 2.4 * ss, x + 3 * ss, y + 2.4 * ss], fill=(232, 210, 170, 255),
                         outline=ink(255), width=lw)
            gd.polygon([(x - 3.6 * ss, y - 2.4 * ss), (x, y - 4.6 * ss), (x + 3.6 * ss, y - 2.4 * ss)],
                       fill=(214, 180, 130, 255), outline=ink(255))
        elif pid == "Tent":
            gd.polygon([(x - 3.4 * ss, y + 2 * ss), (x, y - 3 * ss), (x + 3.4 * ss, y + 2 * ss)],
                       fill=(222, 170, 110, 255), outline=ink(255))
            gd.line([(x, y - 3 * ss), (x, y + 2 * ss)], fill=ink(200), width=lw)
        elif pid == "Banner":
            gd.line([(x, y + 2 * ss), (x, y - 4 * ss)], fill=ink(255), width=lw)
            gd.polygon([(x, y - 4 * ss), (x + 3 * ss, y - 3 * ss), (x, y - 2 * ss)], fill=(176, 50, 40, 255))
        elif pid == "Bridge":
            fx, fz = math.cos(yaw), -math.sin(yaw)
            L, Wd = 9 * ss, 3 * ss
            for sgn in (-1, 1):
                gd.line([(x - fx * L + fz * Wd * sgn, y - fz * L - fx * Wd * sgn),
                         (x + fx * L + fz * Wd * sgn, y + fz * L - fx * Wd * sgn)], fill=ink(255), width=lw * 2)
            for i in range(-3, 4):
                bx, by = x + fx * L * i / 3.5, y + fz * L * i / 3.5
                gd.line([(bx + fz * Wd, by - fx * Wd), (bx - fz * Wd, by + fx * Wd)], fill=(120, 80, 50, 255),
                        width=lw)
        elif pid.startswith("Colossus"):
            fx, fz = math.cos(yaw), -math.sin(yaw)
            k = scale * ss
            if pid == "ColossusLegs":
                for sgn in (-1, 1):
                    lx, ly = x + fx * 3.5 * k * sgn, y + fz * 3.5 * k * sgn
                    gd.rectangle([lx - 2.2 * k, ly - 2.2 * k, lx + 2.2 * k, ly + 2.2 * k], fill=(206, 176, 132, 255),
                                 outline=ink(255), width=lw)
                    gd.line([(lx - 2.2 * k, ly), (lx + 2.2 * k, ly)], fill=ink(170), width=lw)
            elif pid == "ColossusHead":
                gd.ellipse([x - 5 * k, y - 4 * k, x + 5 * k, y + 4 * k], fill=(206, 176, 132, 255), outline=ink(255),
                           width=lw)
                gd.arc([x - 3 * k, y - 1 * k, x + 3 * k, y + 3 * k], 20, 160, fill=ink(220), width=lw)
                gd.ellipse([x - 2.4 * k, y - 1.8 * k, x - 1.0 * k, y - 0.6 * k], fill=ink(230))
                gd.ellipse([x + 1.0 * k, y - 1.8 * k, x + 2.4 * k, y - 0.6 * k], fill=ink(230))
            else:  # hand: a palm and four fingers
                gd.ellipse([x - 3 * k, y - 2.4 * k, x + 3 * k, y + 2.4 * k], fill=(206, 176, 132, 255),
                           outline=ink(255), width=lw)
                for i in range(4):
                    ang = yaw - 0.6 + i * 0.4
                    gd.line([(x + math.cos(ang) * 2.6 * k, y + math.sin(ang) * 2.6 * k),
                             (x + math.cos(ang) * 5.4 * k, y + math.sin(ang) * 5.4 * k)], fill=ink(255),
                            width=int(1.4 * k))
        elif pid == "NecropolisGate":
            k = ss * 1.25
            gd.rectangle([x - 9 * k, y - 5 * k, x + 9 * k, y + 3 * k], fill=(180, 150, 110, 255), outline=ink(255),
                         width=lw * 2)
            gd.rectangle([x - 4 * k, y - 2 * k, x + 4 * k, y + 3 * k], fill=(40, 26, 20, 255))
            gd.polygon([(x - 10 * k, y - 5 * k), (x, y - 9 * k), (x + 10 * k, y - 5 * k)], fill=(200, 166, 120, 255),
                       outline=ink(255))
            for sgn in (-1, 1):
                gd.rectangle([x + sgn * 6.5 * k - 1.2 * k, y - 4 * k, x + sgn * 6.5 * k + 1.2 * k, y + 3 * k],
                             outline=ink(220), width=lw)
        else:
            gd.ellipse([x - 1 * ss, y - 1 * ss, x + 1 * ss, y + 1 * ss], fill=ink(200))


def draw_scatter(gd, zone, layout, ss, rng):
    for entry in zone.get("Scatter") or []:
        if not isinstance(entry, list) or len(entry) < 3:
            continue
        kind = entry[0]
        x, y = to_px(layout, float(entry[1]), float(entry[2]), ss)
        scale = float(entry[4] or 1) if len(entry) > 4 and entry[4] is not None else 1
        if kind == "Rock":
            if rng.random() < 0.55:
                rr = (0.5 + 0.45 * scale) * ss
                gd.ellipse([x - rr, y - rr * 0.8, x + rr, y + rr * 0.8], fill=(150, 120, 92, 200),
                           outline=INK + (170,))
        elif kind == "Shrub":
            if rng.random() < 0.6:
                g = (92, 96, 52, 190)
                for ang in (-2.2, -1.57, -0.9):
                    gd.line([(x, y), (x + math.cos(ang) * 2.2 * ss * scale, y + math.sin(ang) * 2.2 * ss * scale)],
                            fill=g, width=max(int(ss * 0.6), 1))
        elif kind == "Bones":
            gd.line([(x - 1.4 * ss, y - 0.6 * ss), (x + 1.4 * ss, y + 0.6 * ss)], fill=(250, 246, 230, 220),
                    width=max(ss, 1))
        elif kind == "Tuft":
            opts = entry[6] if len(entry) > 6 and isinstance(entry[6], dict) else {}
            if rng.random() < 0.35:
                g = (140, 120, 70, 150) if opts.get("Dry") else (70, 100, 44, 190)
                gd.line([(x - 1 * ss, y - 1.6 * ss), (x, y)], fill=g, width=max(int(ss * 0.6), 1))
                gd.line([(x + 1 * ss, y - 1.6 * ss), (x, y)], fill=g, width=max(int(ss * 0.6), 1))


# --------------------------------------------------------------------------------------------------
# Frame, compass, cartouche (drawn at 3x on the final image and downsampled for clean lines)
# --------------------------------------------------------------------------------------------------

def draw_frame(img, layout, seed):
    K = 3
    W, H = img.size
    big = img.resize((W * K, H * K), Image.BICUBIC).convert("RGBA")
    over = Image.new("RGBA", big.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    B = layout["Border"] * K
    ink = INK + (255,)
    band = (92, 60, 34, 255)
    gold = (226, 186, 112, 255)
    paper = (222, 198, 150, 255)

    # the band: dark leather with a gold Greek key, ruled inside and out
    d.rectangle([0, 0, W * K - 1, H * K - 1], outline=band, width=B)
    # rough outer paper edge
    d.rectangle([0, 0, W * K - 1, H * K - 1], outline=(70, 44, 26, 255), width=3 * K)
    inset = 5 * K
    d.rectangle([inset, inset, W * K - 1 - inset, H * K - 1 - inset], outline=gold, width=int(1.2 * K))
    d.rectangle([B - inset, B - inset, W * K - 1 - B + inset, H * K - 1 - B + inset], outline=gold,
                width=int(1.2 * K))
    d.rectangle([B - 1, B - 1, W * K - B, H * K - B], outline=ink, width=int(2 * K))
    d.rectangle([B + 3 * K, B + 3 * K, W * K - B - 3 * K, H * K - B - 3 * K], outline=INK + (150,), width=K)

    # Greek key (meander) along the band
    key_h = B - 2 * inset - 4 * K
    unit = key_h  # one key module is square

    def meander(x0, y0, length, horizontal):
        n = int(length // unit)
        start = (length - n * unit) / 2
        lw = max(int(K * 1.3), 1)
        for i in range(n):
            if horizontal:
                ox, oy = x0 + start + i * unit, y0
                pts = [(0, 1), (0, 0), (0.8, 0), (0.8, 0.6), (0.4, 0.6), (0.4, 0.35), (0.6, 0.35)]
                path = [(ox + px * unit, oy + py * unit) for px, py in pts]
                d.line(path, fill=gold, width=lw, joint="curve")
                d.line([(ox, oy + unit), (ox + unit, oy + unit)], fill=gold, width=lw)
            else:
                ox, oy = x0, y0 + start + i * unit
                pts = [(1, 0), (0, 0), (0, 0.8), (0.6, 0.8), (0.6, 0.4), (0.35, 0.4), (0.35, 0.6)]
                path = [(ox + px * unit, oy + py * unit) for px, py in pts]
                d.line(path, fill=gold, width=lw, joint="curve")
                d.line([(ox + unit, oy), (ox + unit, oy + unit)], fill=gold, width=lw)

    off = inset + 2 * K
    meander(B, off, W * K - 2 * B, True)
    meander(B, H * K - B + inset - 0 * K + 1 * K, W * K - 2 * B, True)
    meander(off, B, H * K - 2 * B, False)
    meander(W * K - B + inset + 1 * K, B, H * K - 2 * B, False)

    # corner blocks with rosettes
    for cx, cy in ((B / 2, B / 2), (W * K - B / 2, B / 2), (B / 2, H * K - B / 2), (W * K - B / 2, H * K - B / 2)):
        s = B / 2 - inset * 0.6
        d.rectangle([cx - s, cy - s, cx + s, cy + s], fill=band, outline=gold, width=int(1.2 * K))
        rr = s * 0.62
        for i in range(8):
            ang = i * math.pi / 4
            px, py = cx + math.cos(ang) * rr * 0.55, cy + math.sin(ang) * rr * 0.55
            d.ellipse([px - rr * 0.38, py - rr * 0.38, px + rr * 0.38, py + rr * 0.38], outline=gold,
                      width=max(int(K * 0.9), 1))
        d.ellipse([cx - rr * 0.3, cy - rr * 0.3, cx + rr * 0.3, cy + rr * 0.3], fill=gold)

    big = Image.alpha_composite(big, over)

    # compass rose
    comp = layout["Compass"]
    big = draw_compass(big, comp["X"] * K, comp["Y"] * K, comp["R"] * K, K)
    # cartouche (empty: the UI writes the zone name)
    cart = layout["Cartouche"]
    big = draw_cartouche(big, cart["X"] * K, cart["Y"] * K, cart["W"] * K, cart["H"] * K, K)
    return big.resize((W, H), Image.LANCZOS).convert("RGB")


def draw_compass(big, cx, cy, R, K):
    layer = Image.new("RGBA", big.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    ink = INK + (255,)
    light = (240, 226, 192, 255)
    dark = (70, 46, 28, 255)
    gold = (206, 160, 80, 255)
    red = (150, 44, 32, 255)
    # soft paper disc behind
    halo = Image.new("L", big.size, 0)
    ImageDraw.Draw(halo).ellipse([cx - R * 1.08, cy - R * 1.08, cx + R * 1.08, cy + R * 1.08], fill=150)
    halo = halo.filter(ImageFilter.GaussianBlur(R * 0.12))
    wash = Image.new("RGBA", big.size, (236, 220, 182, 255))
    wash.putalpha(halo)
    big = Image.alpha_composite(big, wash)
    lw = max(int(K * 1.1), 1)
    # rings and ticks
    for rr, w in ((R * 0.98, 2), (R * 0.90, 1), (R * 0.62, 1)):
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=ink, width=lw * w)
    for i in range(64):
        ang = i * math.pi * 2 / 64
        r0 = R * (0.90 if i % 4 else 0.84)
        d.line([(cx + math.cos(ang) * r0, cy + math.sin(ang) * r0),
                (cx + math.cos(ang) * R * 0.98, cy + math.sin(ang) * R * 0.98)], fill=ink, width=lw)

    def point(angle, length, width, colors):
        tip = (cx + math.cos(angle) * length, cy + math.sin(angle) * length)
        left = (cx + math.cos(angle - math.pi / 2) * width, cy + math.sin(angle - math.pi / 2) * width)
        right = (cx + math.cos(angle + math.pi / 2) * width, cy + math.sin(angle + math.pi / 2) * width)
        d.polygon([tip, left, (cx, cy)], fill=colors[0], outline=ink)
        d.polygon([tip, right, (cx, cy)], fill=colors[1], outline=ink)

    for i in range(8):  # minor (diagonal) points
        ang = -math.pi / 2 + math.pi / 4 + i * math.pi / 2
        if i < 4:
            point(ang, R * 0.6, R * 0.09, (light, gold))
    for i in range(4):  # cardinal points
        ang = -math.pi / 2 + i * math.pi / 2
        cols = (red, (110, 30, 24, 255)) if i == 0 else (light, dark)
        point(ang, R * (0.95 if i == 0 else 0.82), R * 0.13, cols)
    d.ellipse([cx - R * 0.07, cy - R * 0.07, cx + R * 0.07, cy + R * 0.07], fill=gold, outline=ink, width=lw)
    # a small fleur atop north
    ty = cy - R * 1.0
    d.polygon([(cx, ty - R * 0.18), (cx + R * 0.06, ty - R * 0.04), (cx, ty + R * 0.02), (cx - R * 0.06, ty - R * 0.04)],
              fill=red, outline=ink)
    for sgn in (-1, 1):
        d.arc([cx + sgn * R * 0.02 - R * 0.11, ty - R * 0.12, cx + sgn * R * 0.02 + R * 0.11, ty + R * 0.06],
              200 if sgn < 0 else 270, 270 if sgn < 0 else 340, fill=ink, width=lw)
    return Image.alpha_composite(big, layer)


def draw_cartouche(big, x, y, w, h, K):
    layer = Image.new("RGBA", big.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    ink = INK + (255,)
    gold = (196, 150, 72, 255)
    fillc = (240, 226, 190, 255)
    shadow = Image.new("L", big.size, 0)
    ImageDraw.Draw(shadow).rectangle([x + 3 * K, y + 4 * K, x + w + 3 * K, y + h + 4 * K], fill=110)
    shadow = shadow.filter(ImageFilter.GaussianBlur(4 * K))
    sh = Image.new("RGBA", big.size, (40, 24, 12, 255))
    sh.putalpha(shadow)
    big = Image.alpha_composite(big, sh)
    curl = h * 0.32
    # scroll ends rolled behind the panel
    for sgn, ex in ((-1, x), (1, x + w)):
        cx0 = ex + sgn * curl * 0.15
        d.ellipse([cx0 - curl, y + h * 0.12, cx0 + curl, y + h * 0.12 + curl * 2], fill=(214, 190, 142, 255),
                  outline=ink, width=K)
        d.ellipse([cx0 - curl * 0.45, y + h * 0.12 + curl * 0.55, cx0 + curl * 0.45, y + h * 0.12 + curl * 1.45],
                  outline=ink, width=K)
    notch = h * 0.18
    poly = [(x + notch, y), (x + w - notch, y), (x + w, y + notch), (x + w, y + h - notch), (x + w - notch, y + h),
            (x + notch, y + h), (x, y + h - notch), (x, y + notch)]
    d.polygon(poly, fill=fillc, outline=ink)
    d.line(poly + [poly[0]], fill=ink, width=int(2 * K))
    ins = 5 * K
    poly2 = [(x + notch + ins * 0.4, y + ins), (x + w - notch - ins * 0.4, y + ins), (x + w - ins, y + notch + ins * 0.4),
             (x + w - ins, y + h - notch - ins * 0.4), (x + w - notch - ins * 0.4, y + h - ins),
             (x + notch + ins * 0.4, y + h - ins), (x + ins, y + h - notch - ins * 0.4), (x + ins, y + notch + ins * 0.4)]
    d.line(poly2 + [poly2[0]], fill=gold, width=K)
    # little diamonds at the ends of a rule under the (UI's) title
    for sgn, ex in ((-1, x + ins * 2.6), (1, x + w - ins * 2.6)):
        my = y + h / 2
        s = h * 0.09
        d.polygon([(ex, my - s), (ex + s, my), (ex, my + s), (ex - s, my)], fill=gold, outline=ink)
    return Image.alpha_composite(big, layer)


# --------------------------------------------------------------------------------------------------
# Fog of war sprite: one soft cloud (MapUi tiles it over every undiscovered cell, ~2 cells wide)
# --------------------------------------------------------------------------------------------------

def paint_fog(size=256, seed=7):
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    c = size / 2
    alpha = np.zeros((size, size), np.float32)
    # a cluster of soft puffs, denser in the middle
    for _ in range(7):
        ang = rng.uniform(0, math.pi * 2)
        dist = rng.uniform(0, size * 0.14)
        px, py = c + math.cos(ang) * dist, c + math.sin(ang) * dist
        r = rng.uniform(size * 0.2, size * 0.28)
        alpha = np.maximum(alpha, np.exp(-(((xx - px) ** 2 + (yy - py) ** 2) / (2 * r * r))) * rng.uniform(0.85, 1.0))
    noise = smooth_noise(size, size, 64, rng, 3)
    alpha = np.clip((alpha * (0.85 + 0.3 * noise) - 0.15) * 1.5, 0, 1) * 0.84
    # fade to nothing at the sprite's edge so tiles never show a seam
    d = np.sqrt((xx - c) ** 2 + (yy - c) ** 2) / (size / 2)
    alpha *= np.clip((1 - d) * 3, 0, 1)
    # colour: dark sepia with lighter wisps
    wisps = smooth_noise(size, size, 70, rng, 3)
    rgb = np.empty((size, size, 3), np.float32)
    base = np.array([66, 52, 40], np.float32)
    light = np.array([96, 80, 62], np.float32)
    t = np.clip((wisps - 0.4) * 1.6, 0, 1)[..., None]
    rgb[:] = base * (1 - t) + light * t
    out = np.dstack([rgb, alpha * 255]).astype(np.uint8)
    return Image.fromarray(out, "RGBA")


# --------------------------------------------------------------------------------------------------
# Outputs
# --------------------------------------------------------------------------------------------------

def update_manifest(zone_ids):
    data = {}
    if os.path.isfile(MANIFEST):
        with open(MANIFEST, encoding="utf-8") as f:
            data = json.load(f)
    entries = data.get("Map")
    if not isinstance(entries, dict):
        entries = {}
    for zid in zone_ids:
        rel = os.path.relpath(os.path.join(OUT_DIR, zid + ".png"), os.path.dirname(MANIFEST)).replace("\\", "/")
        entries[zid] = rel
    data["Map"] = dict(sorted(entries.items()))
    os.makedirs(os.path.dirname(MANIFEST), exist_ok=True)
    with open(MANIFEST, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent="\t", sort_keys=True)  # the icon pipeline's format


def lua_value(v, indent="\t"):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(round(float(v), 4)) if isinstance(v, float) else str(v)
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, dict):
        inner = ", ".join(f"{k} = {lua_value(val)}" for k, val in v.items())
        return "{ " + inner + " }"
    raise TypeError(type(v))


def write_layout_lua(layouts):
    lines = [
        "-- Generated by roblox/tools/map/paint_map.py -- do not edit. The painted zone maps' layouts (assets/maps/*.json):",
        "-- image size, the zone-LOCAL world -> image pixel transform (px = OffsetX + x * Scale, py = OffsetY + z * Scale;",
        "-- -Z north is up), the drawn map rect, the empty cartouche (the UI writes the zone name in it) and the compass.",
        "-- The image itself comes from Shared/Icons: Icons.Get(\"Map\", zoneId).",
        "return table.freeze({",
    ]
    for zid in sorted(layouts):
        lay = layouts[zid]
        keys = ["Width", "Height", "Scale", "OffsetX", "OffsetY", "Border", "MapRect", "Bounds", "Region", "Cartouche",
                "Compass"]
        body = ",\n\t\t".join(f"{k} = {lua_value(lay[k])}" for k in keys)
        lines.append(f"\t{zid} = table.freeze({{\n\t\t{body},\n\t}}),")
    lines.append("})")
    with open(LAYOUT_LUA, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def existing_layouts():
    out = {}
    if os.path.isdir(OUT_DIR):
        for name in os.listdir(OUT_DIR):
            if name.endswith(".json"):
                with open(os.path.join(OUT_DIR, name), encoding="utf-8") as f:
                    lay = json.load(f)
                if isinstance(lay, dict) and "ZoneId" in lay:
                    out[lay["ZoneId"]] = lay
    return out


def main(argv):
    args = list(argv)
    opts = {"--luau": None, "--width": "1024", "--ss": "2"}
    flags = set()
    for key in list(opts):
        if key in args:
            i = args.index(key)
            opts[key] = args[i + 1]
            del args[i:i + 2]
    for flag in ("--no-manifest", "--no-lua", "--manifest-only"):
        if flag in args:
            flags.add(flag)
            args.remove(flag)
    if "--manifest-only" in flags:  # re-add the Map entries after the icon builder rewrote manifest.json
        update_manifest(sorted(existing_layouts()) + ["Fog"])
        print(f"updated {MANIFEST}")
        return
    ids = args or zone_to_json.zone_ids()
    os.makedirs(OUT_DIR, exist_ok=True)
    for zid in ids:
        zone = zone_to_json.load_zone(zid, opts["--luau"])
        zone.setdefault("Id", zid)
        img, layout = paint_zone(zone, int(opts["--width"]), int(opts["--ss"]))
        png = os.path.join(OUT_DIR, zid + ".png")
        img.save(png, optimize=True)
        layout["Image"] = zid + ".png"
        with open(os.path.join(OUT_DIR, zid + ".json"), "w", encoding="utf-8") as f:
            json.dump(layout, f, indent=2)
            f.write("\n")
        print(f"{zid}: {png} ({layout['Width']}x{layout['Height']})")
    fog = paint_fog()
    fog.save(os.path.join(OUT_DIR, "Fog.png"), optimize=True)
    print(f"Fog: {os.path.join(OUT_DIR, 'Fog.png')}")
    layouts = existing_layouts()
    if "--no-lua" not in flags:
        write_layout_lua(layouts)
        print(f"wrote {LAYOUT_LUA}")
    if "--no-manifest" not in flags:
        update_manifest(sorted(layouts) + ["Fog"])
        print(f"updated {MANIFEST} (Map: {', '.join(sorted(layouts))})")


if __name__ == "__main__":
    main(sys.argv[1:])
