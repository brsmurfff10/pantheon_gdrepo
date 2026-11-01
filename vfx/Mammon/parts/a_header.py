"""Mammon's kit as stylised (anime / cartoon) 3D effects, six stations in one scene, for review in
Blender's viewport. Same toon language as the other kits (hard colour bands, ink-outlined cel shapes,
streak bursts, impact frames); the shared helpers are copied from korrin_kit.py, the billow from
maren_kit.py. Mammon is the demon of greed: gold is his signature (coins thrown off his hits, gilded
smears, a golden shell), with alchemy (potions, oil) and hellfire.

    blender -b --factory-startup -P mammon_kit.py -- [stills]
Builds mammon_kit.blend. With "stills", also renders a few overview frames into stills/.
(mammon_kit.py is assembled from parts/ by build.sh.)

The timeline runs at TIME frames per real second (2x slow motion at 30 fps) and loops every LOOP
frames. Stations, back row then front:
  Cleave (LMB) | Potion Throw (RMB) | Dash (SPACE)
  Golden Form (Q) | Oil Slick (E) | Flame Burst (R)
Status marks: Toxin (green bubbles circling the head, a green ring at the feet), Slow (blue chevrons
sinking over the head), Oiled (a black drop over the head, oil dripping off the body, dark chevrons),
Burning (flames clinging to the body, a tick of embers every second).
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

OUT = os.path.dirname(os.path.abspath(__file__))
STILLS = "stills" in sys.argv
TIME = 60  # timeline frames per real second
LOOP = 380
random.seed(13)

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.name = "MammonKit"
sc.render.engine = "BLENDER_EEVEE"
sc.render.fps = 30
sc.frame_start, sc.frame_end = 1, LOOP
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
sc.eevee.taa_render_samples = 16
world = bpy.data.worlds.new("World")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.016, 0.012, 0.014, 1)
sc.world = world

lib = bpy.data.collections.new("Templates")
sc.collection.children.link(lib)
lib.hide_render = True
lib.hide_viewport = True

# band palettes: white core -> light tint -> main -> dark edge
FIRE = [(1, 1, 0.9), (1.0, 0.82, 0.3), (1.0, 0.42, 0.05), (0.5, 0.07, 0.02)]
EMBER = [(1, 0.95, 0.75), (1.0, 0.7, 0.25), (0.95, 0.32, 0.04), (0.4, 0.06, 0.02)]
GOLD = [(1, 1, 0.92), (1.0, 0.93, 0.55), (1.0, 0.72, 0.12), (0.55, 0.3, 0.02)]
CRIMSON = [(1, 0.92, 0.88), (1.0, 0.45, 0.35), (0.85, 0.08, 0.12), (0.35, 0.02, 0.05)]
POISON = [(0.92, 1, 0.82), (0.62, 1.0, 0.35), (0.2, 0.75, 0.1), (0.05, 0.25, 0.04)]
ICE = [(1, 1, 1), (0.7, 0.88, 1.0), (0.3, 0.6, 1.0), (0.05, 0.18, 0.45)]
OILGLOW = [(0.9, 0.85, 1.0), (0.6, 0.45, 0.9), (0.3, 0.15, 0.55), (0.08, 0.03, 0.15)]
SOOT = [(0.62, 0.52, 0.45), (0.45, 0.37, 0.32), (0.3, 0.25, 0.22), (0.14, 0.12, 0.11)]
# flame bands (core -> tip) for the opaque outlined fire shapes: hellfire, gold at the heart, crimson at the tips
HELLFLAME = [(1.0, 0.97, 0.72), (1.0, 0.8, 0.2), (0.98, 0.32, 0.06), (0.55, 0.04, 0.06)]
# toon palettes for lit, outlined shapes (shadow, mid, light)
SMOKE_T = ((0.07, 0.05, 0.06), (0.19, 0.15, 0.16), (0.36, 0.3, 0.31))
DUST_T = ((0.22, 0.17, 0.13), (0.42, 0.35, 0.28), (0.62, 0.55, 0.46))
GOLD_T = ((0.45, 0.22, 0.02), (0.92, 0.62, 0.1), (1.0, 0.93, 0.55))
EXPLO_T = ((0.5, 0.05, 0.04), (1.0, 0.38, 0.07), (1.0, 0.86, 0.35))
FIRE_T = ((0.55, 0.04, 0.05), (1.0, 0.42, 0.08), (1.0, 0.9, 0.42))
POISON_T = ((0.05, 0.2, 0.05), (0.24, 0.66, 0.14), (0.64, 1.0, 0.36))
FROST_T = ((0.05, 0.18, 0.48), (0.22, 0.56, 1.0), (0.75, 0.94, 1.0))
GLASS_T = ((0.4, 0.55, 0.65), (0.72, 0.88, 0.95), (1.0, 1.0, 1.0))
HEAL_T = ((0.15, 0.5, 0.15), (0.45, 0.95, 0.4), (0.9, 1.0, 0.8))
OIL_DARK, OIL_MID = (0.0015, 0.001, 0.0025), (0.008, 0.005, 0.014)  # linear: about 0.03 and 0.1 on screen
INK = (0.02, 0.015, 0.02)
GOLD_LIGHT = (1.0, 0.75, 0.3)

