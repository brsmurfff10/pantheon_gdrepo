"""Pantheon toon heroes: shared Blender library (run inside Blender).

Reuses Myth's living-vendor character kit (myth_gamedev/assets_toon/vendors_toon/scripts/build.py, read-only): its
Mixamo-named 65-bone rig, the parametric base body (male/female/heavy, skull-based faces) and the outfit building blocks
(tunics, skirts, capes, hoods, hair, beards, sandals, Parts props). The vendor script is executed into a namespace
(`L`) without its trailing main(); its palette is extended with the champions' colours (16x16 swatch grid) and its
outputs are redirected to vfx/heroes.

    import hero_lib as H
    L = H.load()            # the vendor kit's namespace (functions + globals)
"""
import math
import os
import sys

import bpy
from mathutils import Matrix, Quaternion, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
HEROES = os.path.dirname(HERE)                                     # vfx/heroes
REPO = os.path.abspath(os.path.join(HEROES, "..", ".."))
MYTH_ROOT = os.path.abspath(os.path.join(REPO, "..", "myth_gamedev"))
VENDOR_BUILD = os.path.join(MYTH_ROOT, "assets_toon", "vendors_toon", "scripts", "build.py")
HERO_GLB = os.path.join(MYTH_ROOT, "myth-arpg", "models", "player", "Hero.glb")
WARRIOR_GLB = os.path.join(MYTH_ROOT, "myth-arpg", "models", "player", "Warrior.glb")
BASE_BLEND = os.path.join(HEROES, "toon_humanoid_base.blend")
PALETTE_PNG = os.path.join(HEROES, "hero_palette.png")
MX = "mixamorig:"

# Extra swatches (sRGB) appended after the vendor palette's 64: index order is fixed, never reorder.
HERO_PAL = [
    # Vex
    ("vex_violet", (0.38, 0.24, 0.66)), ("vex_violet_dk", (0.22, 0.14, 0.44)), ("vex_prism", (0.78, 0.64, 1.00)),
    # Bront
    ("fur_tan", (0.70, 0.55, 0.38)), ("fur_dk", (0.48, 0.35, 0.22)), ("hair_ginger", (0.84, 0.44, 0.16)),
    ("steel", (0.80, 0.82, 0.86)),
    # Nyx
    ("nyx_night", (0.14, 0.13, 0.22)), ("nyx_dusk", (0.33, 0.24, 0.47)), ("mint", (0.45, 1.00, 0.78)),
    # Liora
    ("sage", (0.32, 0.52, 0.38)), ("sage_dk", (0.21, 0.36, 0.26)), ("toxic", (0.52, 0.96, 0.36)),
    # Korrin
    ("basalt", (0.26, 0.23, 0.23)), ("basalt_dk", (0.16, 0.14, 0.14)), ("fire", (1.00, 0.52, 0.12)),
    ("flame_hair", (1.00, 0.68, 0.22)),
    # Thessa
    ("storm", (0.19, 0.22, 0.44)), ("storm_dk", (0.12, 0.14, 0.29)), ("cloud", (0.84, 0.87, 0.94)),
    ("copper", (0.80, 0.47, 0.26)), ("spark", (0.62, 0.88, 1.00)),
    # Maren
    ("sea", (0.11, 0.26, 0.46)), ("sea_dk", (0.07, 0.17, 0.32)), ("foam", (0.90, 0.97, 1.00)),
    ("water", (0.46, 0.86, 1.00)),
    # Mammon
    ("maroon", (0.50, 0.16, 0.20)), ("maroon_dk", (0.32, 0.09, 0.12)),
    # Plutus
    ("plum", (0.36, 0.27, 0.50)), ("plum_dk", (0.22, 0.16, 0.32)), ("crystal", (0.46, 0.86, 1.00)),
    ("bone", (0.88, 0.84, 0.76)),
    # Ostra
    ("dawn_plum", (0.36, 0.12, 0.28)), ("rose", (0.93, 0.46, 0.56)), ("peach", (1.00, 0.76, 0.56)),
    ("dawn_gold", (1.00, 0.84, 0.46)),
    # Ariadne
    ("crimson", (0.66, 0.09, 0.16)), ("crimson_dk", (0.44, 0.05, 0.11)), ("silver", (0.82, 0.82, 0.88)),
    # Oren
    ("ink", (0.09, 0.10, 0.13)), ("paper", (0.94, 0.91, 0.84)), ("vermilion", (0.94, 0.34, 0.15)),
    ("hakama", (0.38, 0.17, 0.12)),
    # Khepri
    ("sand", (0.84, 0.66, 0.42)), ("sand_lt", (0.94, 0.84, 0.64)), ("bronze", (0.64, 0.37, 0.16)),
    ("turquoise", (0.26, 0.86, 0.76)),
    # Skadi
    ("fur_white", (0.91, 0.95, 0.99)), ("navy", (0.10, 0.18, 0.40)), ("ice", (0.42, 0.82, 1.00)),
    # Lyra
    ("magenta", (0.92, 0.26, 0.66)), ("pink", (1.00, 0.55, 0.82)), ("hair_purple", (0.46, 0.26, 0.64)),
    ("cyan", (0.22, 0.86, 0.96)),
    # Tamamo
    ("ivory", (0.96, 0.93, 0.87)), ("hair_silver", (0.86, 0.88, 0.96)), ("foxfire", (0.36, 0.66, 1.00)),
    # shared
    ("ink_line", (0.03, 0.025, 0.035)), ("glow_white", (1.0, 1.0, 1.0)),
]

_L = None


def load():
    """Execute the vendor kit into a namespace (once per process)."""
    global _L
    if _L is not None:
        return _L
    src = open(VENDOR_BUILD, encoding="utf-8").read()
    src = src.rstrip()
    assert src.endswith("main()"), "vendor build.py no longer ends with main()"
    src = src[: -len("main()")]
    vdir = os.path.dirname(VENDOR_BUILD)
    if vdir not in sys.path:
        sys.path.insert(0, vdir)
    ns = {"__file__": VENDOR_BUILD, "__name__": "vendor_kit"}
    exec(compile(src, VENDOR_BUILD, "exec"), ns)
    for name, c in HERO_PAL:
        if name not in ns["SW"]:
            ns["PAL"].append((name, c))
    ns["SW"].clear()
    ns["SW"].update({n: i for i, (n, _) in enumerate(ns["PAL"])})
    ns["GRID"] = 16
    assert len(ns["PAL"]) <= 256
    ns["PALETTE_PNG"] = PALETTE_PNG
    ns["RENDER"] = HEROES
    ns["BLEND"] = BASE_BLEND
    _L = ns
    return ns


def palette_colour(name):
    L = load()
    return L["PAL"][L["SW"][name]][1]


def swatch_of_uv(u, v):
    """The swatch name under a palette UV (inverse of sw_uv)."""
    L = load()
    g = L["GRID"]
    i = int(min(max(v, 0.0), 0.9999) * g) * g + int(min(max(u, 0.0), 0.9999) * g)
    if 0 <= i < len(L["PAL"]):
        return L["PAL"][i][0]
    return "grey"


def set_action(ob, act):
    """Assign an action to an object (Blender 4.4+ slotted actions included)."""
    if ob.animation_data is None:
        ob.animation_data_create()
    ob.animation_data.action = act
    try:
        if act is not None and ob.animation_data.action_slot is None and len(act.slots):
            ob.animation_data.action_slot = act.slots[0]
    except AttributeError:
        pass


def frame_range(act):
    a, b = act.frame_range
    return int(round(a)), int(round(b))
