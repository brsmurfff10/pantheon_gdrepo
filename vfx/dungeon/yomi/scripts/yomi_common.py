"""Shared helpers for the Yomi Shrine dungeon kit (Trials realm 3): palette and the toon bake.

The mesh builder (MB), vector helpers and banding come from the Necropolis kit (vfx/dungeon/necropolis/scripts/
necro_common.py, imported read-only); only the palette and the fade colour (the indigo night instead of the tomb's
brown dark) are Yomi's own. Same conventions: Blender metres, ONE CELL = 3 m (= 9 studs), +Y is a piece's front
(= -Z in Roblox), ground at z = 0; colours stored LINEAR (attribute "Col"), dungeon_to_roblox.py re-encodes to sRGB.
"""
import os
import sys

NECRO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "necropolis", "scripts"))
if NECRO not in sys.path:
    sys.path.append(NECRO)

from necro_common import (CELL, HC, MB, band_for, mix, mul, newell, rot_z, srgb_to_lin, v_add, v_cross, v_mul,  # noqa: E402,F401
                          v_norm, v_sub, vary)

# ------------------------------------------------------------------ palette (sRGB 0-255)
STONE = (96, 94, 108)          # blue-grey shrine stone
STONE_MD = (82, 80, 94)
STONE_LT = (118, 116, 128)
STONE_DK = (62, 60, 74)
STONE_SH = (42, 40, 54)
FLOOR_A = (86, 82, 98)
FLOOR_B = (78, 74, 90)
FLOOR_C = (96, 92, 106)
FLOOR_D = (68, 64, 80)
GROUT = (30, 26, 40)
CEDAR = (92, 54, 40)           # dark cedar timber
CEDAR_DK = (60, 34, 28)
CEDAR_LT = (118, 74, 52)
PLANK = (122, 92, 68)          # weathered engawa boards
PLANK_DK = (98, 72, 54)
PLANK_LT = (138, 106, 78)
RED = (178, 38, 32)            # vermilion lacquer
RED_DK = (122, 24, 24)
RED_LT = (208, 66, 44)
BLACK = (30, 24, 32)           # black lacquer
BLACK_LT = (50, 44, 56)
GOLD = (212, 166, 66)
GOLD_DK = (150, 108, 40)
GOLD_LT = (236, 200, 110)
PLASTER = (178, 166, 144)
PLASTER_DK = (146, 134, 114)
PAPER = (210, 196, 162)
TILE = (46, 48, 64)            # kawara roof tiles
TILE_LT = (66, 68, 86)
MAPLE = (188, 30, 36)
MAPLE_DK = (128, 20, 32)
MAPLE_LT = (224, 72, 50)
MOSS = (70, 96, 64)
MOSS_DK = (48, 70, 50)
GRAVEL = (148, 146, 156)
GRAVEL_DK = (120, 118, 130)
GRAVEL_LT = (168, 166, 174)
ROPE = (196, 170, 100)
ROPE_DK = (150, 124, 70)
SHIDE = (234, 230, 218)
BONE = (212, 204, 178)
BONE_DK = (164, 154, 128)
BRONZE = (84, 104, 88)
BRONZE_DK = (56, 72, 62)
WATER = (30, 48, 80)
WATER_LT = (72, 102, 144)
INDIGO = (30, 24, 48)          # the night: fade target, wall tops
VOID = (12, 9, 20)
INK = (24, 18, 26)
CAP = (40, 34, 52)
FLAME_O = (255, 112, 28)
FLAME_M = (255, 164, 54)
FLAME_Y = (255, 222, 130)
ONIBI_D = (90, 120, 255)       # will-o'-wisp ghost fire
ONIBI_M = (150, 190, 255)
ONIBI_L = (220, 236, 255)
LANTERN = (255, 128, 52)       # lit paper lantern
LANTERN_LT = (255, 186, 110)
COAL = (60, 28, 24)

FIRE_LIGHT = (1.0, 0.55, 0.3)
ONIBI_LIGHT = (0.55, 0.62, 1.0)


def shade(mb, fade=None):
    """Final per-face colour, linear floats (Necropolis bands; fade pulls toward the indigo night)."""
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
                        col = mix(mul(col, k), INDIGO, (1 - k) * 0.4)
        out.append(tuple(srgb_to_lin(x) for x in col))
    return out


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
