"""Shared helpers for the Asphodel Depths dungeon kit (Trials realm 2): palette and the toon bake.

The mesh builder (MB) and the vector helpers come from the Necropolis kit (vfx/dungeon/necropolis/scripts/necro_common.py,
imported read-only); the palette, the shadow the wall tops fade into, and the bake live here.

Look: grey-violet basalt halls of the underworld, pale bone and marble trim, Greek meander friezes, black Styx water
with teal glints, and ghostly teal-green soul fire instead of the Necropolis's orange flames. Colours stay moderate
(the Roblox lighting adds the direction); glowing faces (soul fire, glints) skip the bands.

Units: Blender metres, ONE CELL = 3 m (= 9 studs). +Y is a piece's front (= -Z in Roblox), ground at z = 0.
"""
import os
import sys

NECRO = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "necropolis", "scripts")
if NECRO not in sys.path:
    sys.path.append(NECRO)

from necro_common import CELL, HC, MB, mix, mul, newell, rot_z, srgb_to_lin, v_add, vary  # noqa: E402,F401

# ------------------------------------------------------------------ palette (sRGB 0-255)
FLAG_A = (82, 76, 92)          # basalt flags, grey-violet
FLAG_B = (74, 68, 84)
FLAG_C = (90, 84, 100)
FLAG_D = (66, 60, 76)
GROUT = (30, 26, 38)
STONE = (98, 92, 110)          # wall ashlar
STONE_MD = (86, 80, 98)
STONE_LT = (112, 106, 124)
STONE_DK = (62, 56, 74)
STONE_SH = (44, 40, 54)
MARBLE = (178, 174, 188)       # columns, sarcophagi
MARBLE_DK = (146, 142, 160)
MARBLE_LT = (196, 192, 204)
BONE = (208, 200, 178)
BONE_DK = (164, 154, 132)
BONE_LT = (228, 222, 202)
BRONZE = (150, 112, 64)
BRONZE_DK = (98, 70, 42)
BRONZE_LT = (190, 152, 92)
VERD = (78, 140, 122)          # verdigris
IRON = (52, 50, 62)
IRON_LT = (82, 80, 94)
VIOLET = (98, 72, 132)
VIOLET_DK = (60, 44, 88)
VIOLET_LT = (140, 112, 176)
ASH = (92, 86, 100)            # ash drifts (the Necropolis sand)
ASH_DK = (76, 70, 84)
ASH_LT = (110, 104, 118)
ASPH_W = (228, 224, 236)       # asphodel blossoms
ASPH_P = (190, 170, 214)
STALK = (96, 112, 92)
STYX = (20, 34, 44)            # river water
STYX_MD = (28, 56, 66)
STYX_LT = (64, 136, 138)
LETHE = (150, 188, 204)        # Lethe fountain water
LETHE_LT = (196, 224, 232)
SOUL = (60, 222, 182)          # soul fire (glow)
SOUL_LT = (150, 255, 222)
SOUL_W = (232, 255, 246)
SOUL_DK = (30, 150, 132)
POME = (156, 34, 48)           # pomegranates
POME_DK = (104, 22, 34)
WOOD = (74, 58, 50)
WOOD_DK = (50, 38, 34)
INK = (20, 16, 26)
CAP = (34, 30, 44)             # wall tops: the underworld dark
SHADOW = (22, 18, 30)
VOID = (10, 8, 14)
COAL = (40, 30, 48)

SOUL_LIGHT = (0.35, 1.0, 0.8)  # Roblox PointLight colour for soul-fire braziers / lanterns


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
    """Per-face colour, linear floats. flag 0 = banded, 1 = glow (no bands), 2 = banded but no fade."""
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


# ------------------------------------------------------------------ pixel glyphs (6 x 7, row 0 = top)
GLYPHS = {
    "skull": [".####.", "######", "#.##.#", "######", "###.##", ".####.", ".#.#.."],
    "asphodel": ["#.#.#.", ".###..", "#.#.#.", "..#...", ".###..", "..#...", "..#..."],
    "bident": ["#...#.", "#...#.", "#...#.", "#####.", "..#...", "..#...", "..#..."],
    "pome": ["..#...", ".###..", "#####.", "#####.", "#####.", ".###..", "......"],
    "lamp": ["..#...", ".###..", "..#...", "######", ".####.", "..##..", ".####."],
    "key": ["######", "#.....", "#.###.", "#.#.#.", "#...#.", "#####."],
}


def glyph_px(name, i, j):
    """Pixel (i, j) of a glyph, j counted from the BOTTOM."""
    rows = GLYPHS[name]
    h = len(rows)
    jj = h - 1 - j
    if 0 <= jj < h and 0 <= i < len(rows[0]):
        return rows[jj][i] == "#"
    return False


def meander_px(i, j, nv, fg=BONE, bg=STONE_DK, frame=None):
    """Greek key band: nv rows (j from the bottom); rows 0 and nv-1 are frame lines, the 6x6 key repeats between."""
    if j == 0 or j == nv - 1:
        return frame or fg
    jj = j - 1
    h = nv - 2
    if h < 6:
        return fg if (i + jj) % 4 == 0 else bg
    row = GLYPHS["key"][5 - min(5, jj * 6 // h)]
    return fg if row[i % 6] == "#" else bg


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
