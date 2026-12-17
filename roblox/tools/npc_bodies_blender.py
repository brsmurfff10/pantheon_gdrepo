"""Blender side of npc_to_roblox.py: builds Pantheon Online's NPC bodies on the Myth vendor rig (headless).

    blender -b --factory-startup -P roblox/tools/npc_bodies_blender.py -- <job.json>

job.json (written by npc_to_roblox.py): {"work": dir, "npcs": [{"Id", "Zone", "Name", "Look", "Gender"}], "preview": bool}

The vendor kit (myth_gamedev/assets_toon/vendors_toon/scripts/build.py, read-only) is loaded as a module: its
65-bone Mixamo-named rig, parametric base body (male / female / heavy / face age), outfit blocks (tunic, skirt, cape,
hood, hair, beard, sandals, ...), its Idle + six Idle_* variants (idles.py) and the Mixamo walk (acts_straton.py).
Nothing in that folder is written: the palette PNG and every output go to job["work"].

Per NPC (one fresh scene each):
  * a base body: male, female, elder (stooped: the stoop is in the base Idle, so every clip inherits it), child (built
    at adult size with the head enlarged; npc_to_roblox scales the whole child down) or stout (heavy torso);
  * its costume from the NPC's Look text, kitbashed from the vendor blocks + the culture garments below, palette by
    culture (Egyptian, Japanese, Greek underworld, Olympian, Norse, Minoan, infernal); a held prop is a mesh weighted
    100% to the hand bone; non-human NPCs get wings / masks / pale "ghost" palettes / coal eyes;
  * clips: Idle, Idle_* (vendor), Walk (vendor), and new hand-keyed ones on the vendor's IK pose solver: Talk (beats
    with the free hand), Wave (free hand), Bow, Cheer, Point. Hands that hold props are left out of the gestures;
  * export: finger joints 2-4 folded into joint 1 (32 weighted bones instead of 52), every mesh joined into one
    object, one material per palette swatch (SW_<name>; npc_to_roblox bakes their toon colour), the head of a child
    enlarged, -> <work>/glb/<NpcId>.glb + <work>/glb/<NpcId>.json (meta: base, scale, held hands, clip roles).
"""
import json
import math
import os
import random
import sys
import types

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

VENDOR = os.path.join(os.path.expanduser("~"), "OneDrive", "Documents", "myth_gamedev", "assets_toon", "vendors_toon",
                      "scripts")
MX = "mixamorig:"
V = Vector
R = math.radians


# ====================================================================== the vendor kit as a module
def load_vendor_kit(work):
    sys.dont_write_bytecode = True          # never write __pycache__ into the read-only vendor folder
    if VENDOR not in sys.path:
        sys.path.insert(0, VENDOR)
    path = os.path.join(VENDOR, "build.py")
    src = open(path, encoding="utf-8").read()
    cut = src.rstrip().rfind("\nmain()")
    src = src[:cut]
    mod = types.ModuleType("vendor_build")
    mod.__file__ = path
    sys.modules["vendor_build"] = mod
    exec(compile(src, path, "exec"), mod.__dict__)
    mod.PALETTE_PNG = os.path.join(work, "npc_palette.png")
    mod.RENDER = work
    mod.BLEND = os.path.join(work, "unused.blend")
    mod.BLENDS = work
    mod.GRID = 16                              # 256 swatches: the vendor 64 + the NPC cultures
    mod.PAL.extend(EXTRA_PAL)
    mod.SW.clear()
    mod.SW.update({name: i for i, (name, _) in enumerate(mod.PAL)})
    return mod


# NPC swatches (sRGB, flat), appended after the vendor 64
EXTRA_PAL = [
    # wave-5 late NPCs (caravan, Minoan court, Gehenna / Pandemonium guests)
    ("ochre_faded", (0.76, 0.58, 0.30)), ("ochre_faded_dk", (0.55, 0.40, 0.20)), ("dusty_green", (0.44, 0.52, 0.36)),
    ("dusty_green_dk", (0.30, 0.37, 0.25)), ("rose", (0.92, 0.72, 0.70)), ("rose_dk", (0.74, 0.52, 0.52)),
    ("olive_white", (0.90, 0.92, 0.80)), ("auburn", (0.56, 0.24, 0.12)), ("toga", (0.86, 0.84, 0.80)),
    ("toga_dk", (0.66, 0.64, 0.62)), ("purple_faded", (0.46, 0.30, 0.52)), ("sackcloth", (0.56, 0.54, 0.50)),
    ("sackcloth_dk", (0.40, 0.38, 0.36)), ("storm", (0.42, 0.45, 0.52)), ("storm_dk", (0.28, 0.30, 0.36)),
    ("tear", (0.70, 0.88, 1.00)), ("imp_red", (0.78, 0.20, 0.14)), ("imp_red_dk", (0.55, 0.12, 0.09)),
    ("brocade", (0.94, 0.52, 0.12)), ("brocade_dk", (0.70, 0.36, 0.08)), ("velvet", (0.36, 0.06, 0.10)),
    ("sailor_blue", (0.22, 0.36, 0.70)), ("snake", (0.36, 0.52, 0.24)), ("devil_skin", (0.62, 0.28, 0.24)),
    # Egypt
    ("linen", (0.93, 0.90, 0.82)), ("linen_dk", (0.74, 0.70, 0.60)), ("kaftan", (0.16, 0.27, 0.66)),
    ("kaftan_dk", (0.10, 0.17, 0.45)), ("amber", (0.96, 0.62, 0.14)), ("brown", (0.45, 0.32, 0.22)),
    ("brown_dk", (0.30, 0.21, 0.14)), ("kilt_red", (0.66, 0.22, 0.16)), ("kilt_red_dk", (0.46, 0.14, 0.10)),
    ("bronze", (0.74, 0.52, 0.26)), ("bronze_dk", (0.50, 0.33, 0.15)), ("teal_dress", (0.25, 0.58, 0.62)),
    ("teal_dress_dk", (0.15, 0.40, 0.44)), ("turquoise", (0.30, 0.78, 0.80)), ("sand", (0.80, 0.70, 0.52)),
    ("sand_dk", (0.60, 0.51, 0.37)), ("undyed", (0.86, 0.79, 0.65)), ("undyed_dk", (0.66, 0.59, 0.47)),
    ("rope_dk", (0.24, 0.19, 0.15)), ("nemes", (0.18, 0.31, 0.74)), ("clay", (0.72, 0.40, 0.24)),
    ("clay_dk", (0.52, 0.27, 0.15)), ("ash", (0.38, 0.36, 0.36)), ("hide", (0.80, 0.68, 0.50)),
    # Japan
    ("vermilion", (0.86, 0.20, 0.14)), ("vermilion_dk", (0.60, 0.12, 0.09)), ("indigo", (0.20, 0.25, 0.44)),
    ("indigo_dk", (0.12, 0.15, 0.29)), ("lacquer", (0.09, 0.08, 0.09)), ("lacquer_hi", (0.24, 0.22, 0.24)),
    ("straw", (0.84, 0.72, 0.43)), ("straw_dk", (0.63, 0.51, 0.28)), ("kimono_grey", (0.56, 0.55, 0.53)),
    ("kimono_grey_dk", (0.40, 0.39, 0.38)), ("sky", (0.47, 0.65, 0.87)), ("sky_dk", (0.31, 0.46, 0.67)),
    ("lavender", (0.63, 0.53, 0.79)), ("lavender_dk", (0.45, 0.36, 0.60)), ("navy", (0.15, 0.20, 0.38)),
    ("navy_dk", (0.09, 0.12, 0.25)), ("paper", (0.97, 0.96, 0.91)), ("crow", (0.11, 0.11, 0.13)),
    ("crow_hi", (0.25, 0.25, 0.31)), ("tengu_red", (0.80, 0.20, 0.16)), ("yukata_red", (0.84, 0.27, 0.25)),
    ("yukata_red_dk", (0.60, 0.16, 0.15)), ("hanten", (0.43, 0.33, 0.25)), ("hanten_dk", (0.29, 0.22, 0.16)),
    ("bamboo", (0.70, 0.66, 0.36)), ("silk", (0.94, 0.95, 0.98)), ("blush", (0.90, 0.48, 0.42)),
    # Greek underworld / Olympus
    ("ghost_skin", (0.80, 0.92, 0.94)), ("ghost_skin_dk", (0.62, 0.76, 0.80)), ("silver", (0.82, 0.85, 0.88)),
    ("silver_dk", (0.60, 0.64, 0.68)), ("teal_dk", (0.12, 0.38, 0.42)), ("gauze", (0.70, 0.74, 0.78)),
    ("ghost_blue", (0.64, 0.78, 0.88)), ("ghost_blue_dk", (0.47, 0.60, 0.72)), ("charon_skin", (0.63, 0.67, 0.68)),
    ("pomegranate", (0.52, 0.11, 0.17)), ("pomegranate_dk", (0.35, 0.06, 0.11)), ("saffron", (0.93, 0.71, 0.22)),
    ("saffron_dk", (0.73, 0.51, 0.13)), ("faded_red", (0.62, 0.34, 0.30)), ("faded_red_dk", (0.45, 0.24, 0.21)),
    ("faded_blue", (0.42, 0.52, 0.64)), ("faded_blue_dk", (0.29, 0.37, 0.47)), ("soot", (0.31, 0.28, 0.26)),
    ("asphodel", (0.95, 0.95, 0.90)), ("leaf", (0.42, 0.60, 0.26)), ("sky_cloak", (0.45, 0.66, 0.88)),
    ("sky_cloak_dk", (0.30, 0.48, 0.68)),
    # Norse
    ("fur_white", (0.93, 0.93, 0.91)), ("fur_grey", (0.62, 0.62, 0.64)), ("fur_grey_dk", (0.44, 0.44, 0.47)),
    ("mail", (0.52, 0.54, 0.58)), ("mail_dk", (0.33, 0.35, 0.39)), ("crimson", (0.64, 0.11, 0.13)),
    ("crimson_dk", (0.43, 0.06, 0.08)), ("woad", (0.22, 0.44, 0.82)), ("deep_green", (0.16, 0.36, 0.22)),
    ("deep_green_dk", (0.09, 0.23, 0.13)), ("copper_hair", (0.74, 0.40, 0.19)), ("ash_blond", (0.84, 0.77, 0.58)),
    ("wool_blue", (0.26, 0.40, 0.70)), ("wool_blue_dk", (0.17, 0.27, 0.51)), ("pelt", (0.56, 0.43, 0.30)),
    ("pelt_dk", (0.38, 0.28, 0.19)), ("fish", (0.70, 0.72, 0.70)), ("rune_wood", (0.58, 0.42, 0.25)),
    # Minoan
    ("minoan_red", (0.72, 0.19, 0.13)), ("minoan_red_dk", (0.50, 0.12, 0.08)), ("minoan_blue", (0.20, 0.46, 0.72)),
    ("minoan_blue_dk", (0.12, 0.31, 0.52)), ("sea", (0.20, 0.62, 0.62)), ("sea_dk", (0.12, 0.42, 0.44)),
    ("shell", (0.96, 0.86, 0.80)), ("reed", (0.66, 0.66, 0.40)),
    # infernal
    ("hell_red", (0.56, 0.07, 0.06)), ("hell_red_dk", (0.33, 0.03, 0.03)), ("obsidian", (0.10, 0.09, 0.11)),
    ("obsidian_hi", (0.24, 0.20, 0.26)), ("ash_grey", (0.43, 0.41, 0.41)), ("ash_grey_dk", (0.28, 0.27, 0.27)),
    ("sulfur", (0.90, 0.80, 0.26)), ("demon_skin", (0.72, 0.24, 0.19)), ("demon_skin_dk", (0.50, 0.14, 0.11)),
    ("horn", (0.88, 0.82, 0.70)), ("horn_dk", (0.55, 0.48, 0.38)), ("sin_purple", (0.38, 0.14, 0.44)),
    ("sin_purple_dk", (0.24, 0.07, 0.29)), ("ember_hi", (1.00, 0.78, 0.30)), ("brass_dk", (0.55, 0.40, 0.17)),
    ("cinder_skin", (0.50, 0.44, 0.42)),
]

B = None          # the vendor kit module (set in main)


# ====================================================================== helpers
def dk(sw):
    """The darker partner of a swatch (fold shadows): '<sw>_dk' when it exists."""
    for cand in (sw + "_dk", sw.replace("_hi", "")):
        if cand in B.SW and cand != sw:
            return cand
    return sw


def cloth(sw, sw_dk=None):
    sw_dk = sw_dk or dk(sw)
    return lambda c, n: sw if n.dot(V((c.x, c.y, 0)).normalized()) > -0.2 else sw_dk


def hem_rule(sw, sw_dk, hem, z_hem, h=0.035):
    base = cloth(sw, sw_dk)
    return lambda c, n: hem if c.z < z_hem + h else base(c, n)


SIDE = {"R": "Right", "L": "Left"}


def hand_w(side):
    bone = SIDE.get(side, side) + "Hand"
    return lambda p: {bone: 1.0}


def hair_w(p):
    """Long hair / braids / veils: the head above the neck, the chest / upper back below."""
    t = B.smooth01(1.50, 1.38, p.z)
    if t <= 0:
        return {"Head": 1.0}
    return {"Head": 1 - t, "Spine2": t}


class G:
    """One NPC's costume on the vendor rig: wraps the vendor Kit with culture garments and keeps the meta data."""

    def __init__(self, npc, coll, rig):
        self.npc = npc
        self.id = npc["Id"]
        self.coll, self.rig = coll, rig
        self.held = {"R": False, "L": False}
        self.base = "male"
        self.stoop = 0.0
        self.scale = 1.0
        self.head_scale = 1.0
        self.greet = None
        self.extra_idles = []
        self.bearded = False
        self.seed = abs(hash(self.id)) % 1000
        self.layers = []        # garments later layers hang over (bvh)
        self.cover = []         # garments that hide the body under them (culled before export)

    # -------------------------------------------------------------- body
    def body(self, kind="male", skin="skin", brows="stern", brow_sw="brow_dark", iris="iris_grey", head=None,
             under="underwear", heavy=None, eye_r=0.0155, toes=False):
        """kind: male | female | elder | elder_f | child | child_f | stout | stout_f."""
        self.base = kind
        female = kind in ("female", "elder_f", "child", "child_f", "stout_f")
        hp = dict(B.HEAD_F if female else B.HEAD_MID)
        if kind == "elder":
            hp = dict(B.HEAD_OLD)
        elif kind == "elder_f":
            hp.update(cheek=1.0, hollow=0.9, temple=0.8, jaw=0.6)
        elif kind in ("child", "child_f"):
            hp.update(brow=0.1, orbit=0.5, cheek=0.6, hollow=0.1, temple=0.1, jaw=0.35, chin=0.45, nose=0.62, sz=0.90)
            brows = "arch"
            eye_r = 0.0175
        elif kind in ("stout", "stout_f"):
            hp.update(sx=1.06, cheek=1.2, full=1.0, jaww=1.08)
        if head:
            hp.update(head)
        B.HP.clear()
        B.HP.update(hp)
        if heavy is None:
            heavy = 1.0 if kind.startswith("stout") else 0.0
        bp = dict(B.BODY_M, female=female, heavy=heavy, skin=skin, under=under, toes=toes)
        if kind in ("elder", "elder_f"):
            self.stoop = 1.0
        if kind in ("child", "child_f"):
            self.scale = 0.64
            self.head_scale = 1.30
        self.skin = skin
        self.female = female
        b, e, br = B.build_base_body(self.coll, self.rig, self.id, bp, brows, brow_sw, iris, eye_r=eye_r)
        self.body_ob, self.eyes, self.brows = b, e, br
        self.K = B.Kit(self.id, self.coll, self.rig, b)
        self.mats = B.idle_hand_mats(self.rig)
        self.layers = [b]
        return self

    def under(self, *extra):
        return B.bvh_of(self.layers + list(extra))

    def add(self, bm, name, rule, weights="copy", sharp=22, tight=False, layer=False, wmap=None):
        ob = self.K.add(bm, name, rule, weights, sharp=sharp, tight=tight, wmap=wmap)
        if layer:
            self.layers.append(ob)
        if layer or tight:
            self.cover.append(ob)
        return ob

    def paint_face(self, sw, region):
        """Recolour body faces (war paint, ash, blush): region(c) on the face centre (rest pose, metres)."""
        me = self.body_ob.data
        uv = me.uv_layers.active.data
        u = B.sw_uv(sw)
        for p in me.polygons:
            if region(p.center) and p.normal.y < 0.2:
                for li in p.loop_indices:
                    uv[li].uv = u

    # -------------------------------------------------------------- torso / legs
    def tunic(self, sw, sw_dk=None, sleeve=0.30, z_lo=0.97, vneck=0.035, flare=0.0, offset=0.016, trim=None,
              rule=None, name="Tunic"):
        bm = B.tunic_bm(self.body_ob, sleeve_x=sleeve, offset=offset, vneck=vneck, belly=0.004, z_lo=z_lo,
                        seed=self.seed + 1, noise=0.004, wrist_flare=flare)
        ob = self.add(bm, name, rule or cloth(sw, sw_dk), sharp=22, tight=True, layer=True)
        if trim:
            bm = bmesh.new()
            B.arm_bands(bm, ob, (sleeve - 0.012,), margin=0.0, hw=0.010, bulge=0.008 + flare * 0.5, n=10)
            self.add(bm, name + "Hems", trim, sharp=50)
        self.torso = ob
        return ob

    def skirt(self, sw, sw_dk=None, z_top=1.08, z_hem=0.10, flare=1.30, hem=None, hem_h=0.035, fold=0.016,
              split=True, gap=0.0, margin=0.026, rule=None, name="Skirt", twist=0.5, under=None, N=26):
        bv = under if under is not None else self.under()
        bm, wm = B.skirt_bm(bv, z_top, z_hem, flare, fold, N=N, mid_rings=5 if z_hem < 0.4 else 3, split=split,
                            gap_deg=gap, margin=margin, seed=self.seed + 3, twist=twist)
        if rule is None:
            rule = hem_rule(sw, sw_dk or dk(sw), hem, z_hem, hem_h) if hem else cloth(sw, sw_dk)
        return self.add(bm, name, rule, sharp=22, wmap=wm, layer=True)

    def trousers(self, sw, z_lo=0.30, offset=0.012, baggy=0.0):
        bm = B.dup_region(self.body_ob, lambda c: z_lo < c.z < 0.99 and abs(c.x) < 0.3, offset,
                          extra=(lambda co: baggy * B.gauss(((co.z - 0.40) / 0.16) ** 2)) if baggy else None)
        B.facet(bm, 0.003, self.seed + 5)
        return self.add(bm, "Trousers", cloth(sw), sharp=25, tight=True, layer=True)

    def boots(self, sw, top=0.36, sole="black", cuff=None):
        bm = B.dup_region(self.body_ob, lambda c: c.z < top and abs(c.x) < 0.3, 0.017)
        B.lift_boot(bm, 0.013)
        B.facet(bm, 0.002, self.seed + 6, tri=False)
        boots = self.add(bm, "Boots", sw, sharp=32, tight=True)
        self.add(B.sole_bm(female=self.female, margin=0.008, t_front=0.014, t_heel=0.028), "Soles",
                 lambda c, n: sole if n.z < 0.5 else sw, sharp=30)
        if cuff:
            bm = bmesh.new()
            B.leg_bands(bm, boots, (top - 0.03,), margin=0.008, hw=0.020, bulge=0.010)
            self.add(bm, "BootCuffs", cuff, sharp=50)
        return boots

    def shoes(self, sw, sole="black"):
        bm = B.dup_region(self.body_ob, lambda c: c.z < 0.075 and abs(c.x) < 0.3, 0.008)
        B.lift_boot(bm, 0.007)
        self.add(bm, "Shoes", sw, sharp=35, tight=True)
        self.add(B.sole_bm(female=self.female, margin=0.004, t_front=0.008, t_heel=0.011), "ShoeSoles",
                 lambda c, n: sole if n.z < 0.5 else sw, sharp=30)

    def sandals(self, sole="leather_dk", strap="leather"):
        soles, straps = B.sandals(self.body_ob, self.coll, female=self.female)
        self.K.adopt(soles, "Sandals", sole)
        self.K.adopt(straps, "SandalStraps", strap)

    def leg_wraps(self, sw, zs=(0.12, 0.20, 0.28, 0.36)):
        bm = bmesh.new()
        B.leg_bands(bm, self.body_ob, zs, margin=0.006, hw=0.016, bulge=0.006, n=10)
        self.add(bm, "LegWraps", sw, sharp=50)

    def belt(self, sw, z=1.04, w=0.020, bulge=0.006, name="Belt", knot=None):
        bv = self.under()
        bm = bmesh.new()
        B.band(bm, bv, V((0, 0, z)), V((0, 0, 1)), 22, 0.010, w, bulge, inset=0.012)
        rule = sw
        if knot:                                       # a tied knot + two tails at the front
            f = B.surf(bv, V((0, 0, z)), V((0.25, -1, 0)), 0.6) + V((0, -0.012, 0))
            B.box(bm, f, Matrix.Identity(3), 0.05, 0.03, w * 1.6)
            for s in (-1, 1):
                B.box(bm, f + V((s * 0.02, -0.004, -0.09)), Matrix.Rotation(R(8 * s), 3, 'Y'), 0.030, 0.012, 0.15)
            rule = knot
        return self.add(bm, name, rule, sharp=40, layer=True)

    def obi(self, sw, z=1.10, w=0.055, cord=None):
        ob = self.belt(sw, z=z, w=w, bulge=0.008, name="Obi")
        if cord:
            bm = bmesh.new()
            B.band(bm, self.under(), V((0, 0, z)), V((0, 0, 1)), 22, 0.022, 0.006, 0.004, inset=0.002)
            self.add(bm, "ObiCord", cord, sharp=50)
        return ob

    def sash(self, sw, from_left=True, w=0.034):
        bm = bmesh.new()
        s = 1 if from_left else -1
        B.strap_loop(bm, self.under(), V((s * 0.11, 0.0, 1.50)), V((-s * 0.18, 0.0, 1.00)), w, 0.008)
        return self.add(bm, "Sash", sw, sharp=45, layer=True)

    def collar_v(self, sw):
        """Kimono / robe wrap collar: a band down from the back of the neck, crossing left over right."""
        bm = bmesh.new()
        B.strap_loop(bm, self.under(), V((-0.10, 0.0, 1.52)), V((0.13, 0.0, 1.06)), 0.022, 0.007, arc=(150, 360),
                     M=24)
        B.strap_loop(bm, self.under(), V((0.10, 0.0, 1.52)), V((-0.10, 0.0, 1.14)), 0.020, 0.006, arc=(180, 300),
                     M=14, margin=0.010)
        return self.add(bm, "Collar", sw, sharp=45)

    def overfold(self, sw, sw_dk=None, hem=None, z_lo=1.10):
        bm = B.dup_region(self.body_ob, lambda c: z_lo < c.z < 1.46 and abs(c.x) < 0.205, 0.030,
                          extra=lambda co: 0.010 * B.smooth01(1.30, 1.12, co.z))
        B.facet(bm, 0.003, self.seed + 7)
        ob = self.add(bm, "Overfold", cloth(sw, sw_dk), sharp=22, tight=True, layer=True)
        if hem:
            bm = bmesh.new()
            B.band(bm, B.bvh_of([ob]), V((0, 0, z_lo + 0.005)), V((0, 0, 1)), 22, 0.003, 0.012, 0.004, inset=0.004)
            self.add(bm, "OverfoldHem", hem, sharp=40)
        return ob

    def cape(self, sw, sw_dk=None, hem_z=0.34, a0=-30, a1=210, flare=0.12, shoulder=0.09, name="Cloak", long=False,
             rule=None, top=1.505):
        tb = B.bvh_of([self.torso if hasattr(self, "torso") else self.body_ob], keep=lambda c: abs(c.x) < 0.26)
        zs = [top, top - 0.075]
        z = top - 0.075
        while z - 0.20 > hem_z:
            z -= 0.20 if not long else 0.12
            zs.append(z)
        zs.append(hem_z)
        hull = self.under() if long else None
        bm = B.cape_loft(tb, top, tuple(zs), a0, a1, 20, shoulder=shoulder, flare=flare, r_add=0.04 if long else 0.02,
                         hull=hull, clear=0.06)
        weights = B.cape_weights_long if (long or hem_z < 0.5) else B.cape_weights
        return self.add(bm, name, rule or cloth(sw, sw_dk), weights, sharp=25)

    def mantle(self, sw, sw_dk=None, hem_z=1.18, a0=-70, a1=250, scallop=0.0, rule=None, name="Mantle", r_add=0.035):
        tb = B.bvh_of(self.layers, keep=lambda c: abs(c.x) < 0.30)
        bm = B.cape_loft(tb, 1.52, (1.52, 1.46, 1.36, hem_z), a0, a1, 22, shoulder=0.08, flare=0.06, fold=0.014,
                         r_add=r_add)
        if scallop:
            for v in bm.verts:
                if v.co.z < hem_z + 0.08:
                    a = math.atan2(v.co.y, v.co.x)
                    v.co.z -= scallop * (0.5 + 0.5 * math.sin(a * 9.0))
        return self.add(bm, name, rule or cloth(sw, sw_dk), B.cape_weights, sharp=20)

    def drape(self, sw, sw_dk=None):
        """A himation drawn over the left shoulder down to the right hip."""
        tsk = self.under()
        bm = bmesh.new()
        B.strap_loop(bm, tsk, V((0.13, 0.0, 1.53)), V((-0.21, 0.0, 1.02)), 0.075, 0.013, M=30, margin=0.018)
        B.strap_loop(bm, tsk, V((0.14, 0.0, 1.51)), V((-0.21, 0.0, 0.98)), 0.036, 0.011, M=30, margin=0.030)
        B.facet(bm, 0.003, self.seed + 9, tri=True)
        return self.add(bm, "Drape", cloth(sw, sw_dk), sharp=28, layer=True)

    def hood(self, sw, sw_dk=None, point=0.05, cowl=0.07, inflate=0.035, name="Hood"):
        sw_dk = sw_dk or dk(sw)
        bm = B.hood_bm(inflate=inflate, cowl=cowl, point=point)
        return self.add(bm, name, lambda c, n: sw_dk if ((c - B.HEAD_C).dot(n) < 0 or c.z < 1.50) else sw, "hood",
                        sharp=28)

    def veil(self, sw, sw_dk=None, back_to=1.05, open_top=0.95):
        """A head veil: open-faced hood without a point, falling down the back."""
        sw_dk = sw_dk or dk(sw)
        bm = B.hood_bm(inflate=0.030, cowl=0.05, point=0.0, open_w=0.74, open_top=open_top, open_bot=-0.95)
        self.add(bm, "Veil", lambda c, n: sw_dk if (c - B.HEAD_C).dot(n) < 0 else sw, "hood", sharp=28)
        if back_to:
            tb = B.bvh_of([self.torso if hasattr(self, "torso") else self.body_ob], keep=lambda c: abs(c.x) < 0.24)
            bm = B.cape_loft(tb, 1.52, (1.52, 1.47, 1.30, back_to), 25, 155, 12, shoulder=0.04, flare=0.05,
                             fold=0.010, r_add=0.05)
            self.add(bm, "VeilBack", cloth(sw, sw_dk), B.cape_weights, sharp=22)

    def apron(self, sw, z_top=1.08, z_bot=0.42, w=0.17, rule=None):
        inner = self.under()
        bm = bmesh.new()
        rings = []
        h0 = inner.ray_cast(V((0, -1, z_top)), V((0, 1, 0)))[0]
        y0 = h0.y if h0 else -0.13
        for i in range(6):
            t = i / 5
            z = z_top - (z_top - z_bot) * t
            hit = inner.ray_cast(V((0, -1, z)), V((0, 1, 0)))[0]
            yb = min(hit.y if hit else y0, y0) - 0.022 - 0.04 * t
            row = [V((x * w * (1 + 0.15 * t), yb + (0.006 if k % 2 else 0) * t, z)) for k, x in
                   enumerate((-1, -0.5, 0, 0.5, 1))]
            rings.append(row)
        vs = [[bm.verts.new(p) for p in r] for r in rings]
        for a, b in zip(vs, vs[1:]):
            for c in range(4):
                bm.faces.new((a[c], a[c + 1], b[c + 1], b[c]))
        bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.006)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        return self.add(bm, "Apron", rule or sw, lambda p: {"Hips": 0.6, "LeftUpLeg": 0.2, "RightUpLeg": 0.2},
                        sharp=40)

    def cuirass(self, sw, sw_dk=None, scales=False, z_lo=1.02, belly=True):
        sw_dk = sw_dk or dk(sw)
        bm = B.dup_region(self.body_ob, lambda c: z_lo < c.z < 1.47 and abs(c.x) < 0.25, 0.036,
                          extra=(lambda co: 0.006 * B.smooth01(1.30, 1.10, co.z)) if belly else None)
        B.facet(bm, 0.002, self.seed + 11, tri=False)
        if scales:
            rule = lambda c, n: sw if int((c.z - z_lo) / 0.035 + (0.5 if int(c.x / 0.04) % 2 else 0)) % 2 else sw_dk
        else:
            rule = lambda c, n: sw if n.y < -0.2 or n.z > 0.4 else sw_dk
        return self.add(bm, "Cuirass", rule, sharp=30, tight=True, layer=True)

    def pauldrons(self, sw, sw_dk=None, size=0.10, layers=1):
        P = B.Parts()
        sw_dk = sw_dk or dk(sw)
        for s in (-1, 1):
            for k in range(layers):
                c = V((s * (0.25 + 0.03 * k), 0.01, 1.47 - 0.035 * k))
                P.box(c, Matrix.Rotation(R(-18 * s), 3, 'Y'), size * 1.1, size * 1.3, 0.026, sw if k % 2 == 0 else sw_dk)
        return P.add(self.K, "Pauldrons", "copy")

    def pteruges(self, sw, sw_dk=None, z_top=1.04, z_hem=0.80):
        sw_dk = sw_dk or dk(sw)
        bm, wm = B.skirt_bm(self.under(), z_top, z_hem, 1.10, 0.0, N=18, mid_rings=2, split=True, seed=self.seed + 13,
                            margin=0.040, twist=0.0, hem_wave=0.0)
        return self.add(bm, "Pteruges", lambda c, n: (sw if int((math.atan2(c.y, c.x) + math.pi) / (math.pi / 9)) % 2
                                                      else sw_dk), sharp=20, wmap=wm)

    def greaves(self, sw, sw_dk=None):
        sw_dk = sw_dk or dk(sw)
        bm = B.dup_region(self.body_ob, lambda c: 0.13 < c.z < 0.47 and abs(c.x) < 0.3 and c.y < 0.035, 0.016)
        B.facet(bm, 0.0015, self.seed + 15, tri=False)
        return self.add(bm, "Greaves", lambda c, n: sw if n.y < -0.35 else sw_dk, sharp=30, tight=True)

    def bracers(self, sw):
        bm = B.dup_region(self.body_ob, lambda c: 0.47 < abs(c.x) < 0.645 and c.z > 1.3, 0.012)
        return self.add(bm, "Bracers", sw, sharp=35, tight=True)

    def pelt(self, top="fur_grey", mid=None, under_sw=None, hem_z=1.26, scallop=0.025):
        mid = mid or dk(top)
        under_sw = under_sw or dk(mid)
        return self.mantle(top, rule=lambda c, n: top if n.z > 0.35 else (mid if n.z > -0.3 else under_sw),
                           hem_z=hem_z, a0=-42, a1=222, scallop=scallop, name="Pelt", r_add=0.045)

    def necklace(self, sw, pendant=None, z_front=1.34, bead=0.0115, n=20):
        tv = B.bvh_of(self.layers, keep=lambda c: abs(c.x) < 0.13 and c.z > 1.25)
        pts, dirs = B.neck_loop_pts(tv, 1.52, z_front, n, 0.020)
        bm = bmesh.new()
        for p in pts:
            B.octa(bm, p, bead)
        front = min(pts, key=lambda p: p.z)
        if pendant:
            B.disc(bm, front + V((0, -0.006, -0.022)), V((0, -1, 0.2)), 0.020, 0.005, n=8)
        self.add(bm, "Necklace", (lambda c, n2: pendant if c.z < front.z - 0.008 else sw) if pendant else sw, sharp=40)

    def crest_disc(self, sw, back=True, r=0.07, z=1.30):
        """A round emblem (brewery crest on a happi's back, an owl brooch, ...)."""
        bv = self.under()
        d = V((0, 1 if back else -1, 0))
        p = B.surf(bv, V((0, 0, z)), d, 0.6) + d * 0.004
        bm = bmesh.new()
        B.disc(bm, p, d, r, 0.004, n=12)
        return self.add(bm, "Crest", sw, sharp=40)

    def brooch(self, sw="brass", x=0.12, z=1.45):
        bv = self.under()
        bm = bmesh.new()
        d = V((0.25 if x > 0 else -0.25, -1, 0.35))
        pin = B.surf(bv, V((x, 0.0, z)), d, 0.4)
        B.disc(bm, pin, d, 0.022, 0.007, n=10)
        self.add(bm, "Brooch", sw, sharp=40)

    # -------------------------------------------------------------- hair / beard
    def hair(self, style, sw, sw_dk=None, seed=None):
        sw_dk = sw_dk or dk(sw)
        sd = seed or self.seed + 21
        rule = lambda c, n: sw_dk if n.z < -0.5 else sw
        if style == "bald":
            return None
        if style == "fringe":
            hb = B.hair_shell(keep_extra=lambda c: -0.60 < c.z < 0.18 and c.y > -0.30, base=0.008, top=0.0, back=0.012,
                              side=0.012, noise=0.006, tufts=10, tuft_amt=(0.006, 0.012), tuft_zmin=-0.5, lift=0.0, seed=sd)
            return self.add(hb, "Hair", rule, "head", sharp=30)
        if style == "shaven":           # monk: a faint stubble cap
            hb = B.hair_shell(hl_front=0.72, temple=-0.24, nape=-0.50, base=0.002, top=0.001, back=0.003, side=0.002,
                              noise=0.0, tufts=0, lift=0.0, seed=sd)
            return self.add(hb, "Hair", sw, "head", sharp=30)
        if style in ("short", "cropped", "swept"):
            k = {"short": (0.009, 0.012, 0.012, 0.008, 0.010), "cropped": (0.004, 0.003, 0.006, 0.004, 0.0),
                 "swept": (0.010, 0.016, 0.014, 0.010, 0.016)}[style]
            hb = B.hair_shell(hl_front=0.68, temple=-0.24, nape=-0.58, base=k[0], top=k[1], back=k[2], side=k[3],
                              noise=0.005, tufts=16, tuft_amt=(0.004, 0.010), lift=k[4], seed=sd)
            return self.add(hb, "Hair", rule, "head", sharp=30)
        if style == "wild":
            hb = B.hair_shell(hl_front=0.70, temple=-0.10, nape=-0.85, base=0.012, top=0.018, back=0.024, side=0.020,
                              noise=0.014, tufts=24, tuft_amt=(0.012, 0.026), lift=0.006, seed=sd)
            return self.add(hb, "Hair", rule, "head", sharp=30)
        # long styles share a shell pulled back from the face
        hb = B.hair_shell(hl_front=0.62, temple=-0.10 if style != "bun" else 0.10, nape=-0.70, base=0.010, top=0.012,
                          back=0.018, side=0.014, noise=0.006, tufts=12, tuft_amt=(0.006, 0.012), lift=0.0, seed=sd)
        hbv = BVHTree.FromBMesh(hb)
        rnd = random.Random(sd)
        if style == "bob":                   # child's bob with a fringe
            hb = B.hair_shell(hl_front=0.30, temple=0.30, nape=-0.42, base=0.014, top=0.016, back=0.020, side=0.024,
                              noise=0.006, tufts=10, tuft_amt=(0.006, 0.012), lift=0.0, seed=sd)
            return self.add(hb, "Hair", rule, "head", sharp=30)
        if style in ("bun", "topknot", "updo"):
            hbv = BVHTree.FromBMesh(hb)
            d = {"bun": V((0, 0.85, 0.75)), "topknot": V((0, 0.35, 1.0)), "updo": V((0, 0.6, 0.9))}[style]
            sz = {"bun": (0.058, 0.048, 0.050), "topknot": (0.030, 0.032, 0.045), "updo": (0.070, 0.055, 0.055)}[style]
            c = B.surf(hbv, B.HEAD_C, d, 0.4)
            g = bmesh.ops.create_icosphere(hb, subdivisions=2, radius=1.0)
            for v in g["verts"]:
                dd = v.co.normalized()
                v.co = c + V((dd.x * sz[0], dd.y * sz[1], dd.z * sz[2])) * (1 + rnd.uniform(-0.06, 0.06)) + d * 0.02
            return self.add(hb, "Hair", rule, "head", sharp=30)
        if style in ("long", "braids", "braid_back", "ponytail", "braids_long"):
            ob = None
            if style == "long":                   # a mass down the back to the shoulder blades
                g = bmesh.ops.create_icosphere(hb, subdivisions=2, radius=1.0)
                for v in g["verts"]:
                    dd = v.co.normalized()
                    v.co = V((dd.x * 0.118, dd.y * 0.066, dd.z * 0.20)) * (1 + rnd.uniform(-0.05, 0.05)) + V((0, 0.072, 1.52))
                B.noise_along_normals(hb, 0.004, sd)
                return self.add(hb, "Hair", rule, hair_w, sharp=30)
            ob = self.add(hb, "Hair", rule, "head", sharp=30)
            bm = bmesh.new()
            if style in ("braids", "braids_long"):         # two braids over the shoulders, down the front
                z_end = 1.18 if style == "braids" else 1.06
                for s in (-1, 1):
                    pts = [V((s * (0.085 + 0.03 * t), -0.02 - 0.04 * t, 1.60 - (1.60 - z_end) * t)) for t in
                           [i / 8 for i in range(9)]]
                    self._braid(bm, pts, 0.020)
            else:                                           # one braid / tail down the back
                z_end = 1.12 if style == "braid_back" else 1.30
                pts = [V((0, 0.10 + 0.03 * math.sin(t * 2), 1.66 - (1.66 - z_end) * t)) for t in [i / 8 for i in range(9)]]
                self._braid(bm, pts, 0.024 if style == "braid_back" else 0.032)
            self.add(bm, "Braids", rule, hair_w, sharp=30)
            return ob
        raise ValueError(style)

    def _braid(self, bm, pts, w):
        for i in range(len(pts) - 1):
            a, b = pts[i], pts[i + 1]
            m = (a + b) * 0.5
            g = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
            d = (b - a)
            q = V((0, 0, 1)).rotation_difference(d.normalized())
            r = w * (1.0 - 0.35 * i / len(pts))
            bmesh.ops.transform(bm, matrix=Matrix.Translation(m) @ q.to_matrix().to_4x4() @
                                Matrix.Diagonal((r, r * 0.8, d.length * 0.62, 1)), verts=g["verts"])

    def beard(self, style, sw, sw_dk=None, skin=None):
        sw_dk = sw_dk or dk(sw)
        skin = skin or self.skin
        self.bearded = style not in ("stubble",)
        if style == "stubble":
            bb = B.beard_bm(top=-0.30, side_rise=0.34, back_lim=0.04, inflate=0.0035, tip=0.0, fwd=0.0, taper=0.12,
                            noise=0.0012, lip=0.003, seed=self.seed + 31)
            return self.add(bb, "Stubble", lambda c, n: skin if (c - B.HEAD_C).dot(n) < 0 else sw, "head", sharp=35)
        p = {"short": dict(top=-0.40, side_rise=0.34, back_lim=0.03, inflate=0.010, tip=0.045, fwd=0.012, taper=0.30),
             "full": dict(top=-0.36, side_rise=0.36, back_lim=0.05, inflate=0.013, tip=0.09, fwd=0.035, taper=0.36),
             "long": dict(top=-0.36, side_rise=0.36, back_lim=0.05, inflate=0.014, tip=0.17, fwd=0.050, taper=0.40),
             "scraggly": dict(top=-0.38, side_rise=0.30, back_lim=0.02, inflate=0.010, tip=0.14, fwd=0.030, taper=0.55,
                              noise=0.009)}[style]
        bb = B.beard_bm(seed=self.seed + 33, **p)
        bbv = BVHTree.FromBMesh(bb)
        if style in ("long", "scraggly"):
            B.beard_tufts(bb, bbv, [(0.0, 1.50, 0.07, 0.020, 0.010), (-0.032, 1.52, 0.06, 0.018, 0.008),
                                    (0.032, 1.52, 0.06, 0.018, 0.008)])
        self.add(bb, "Beard", lambda c, n: (skin if (c - B.HEAD_C).dot(n) < 0 else sw_dk if n.z < -0.5 else sw), "head",
                 sharp=30)
        mb, mz = B.moustache_bm(self.K.head_bvh, bbv, droop=0.008 if style != "short" else 0.006, thick=0.011)
        self.add(mb, "Moustache", lambda c, n: "mouth" if abs(c.z - mz) < 0.0045 and abs(c.x) < 0.016 and n.y < -0.5
                 else sw, "head", sharp=45)
        return bbv

    def beard_rings(self, sw="silver", zs=(1.47, 1.43)):
        P = B.Parts()
        for z in zs:
            P.cyl(V((0, -0.135, z + 0.012)), V((0, -0.128, z - 0.012)), 0.020, 0.020, sw, segs=8)
        P.add(self.K, "BeardRings", "head")

    # -------------------------------------------------------------- headwear (all weighted to the head)
    def _head_parts(self, name, fill, weights="head"):
        P = B.Parts()
        fill(P)
        return P.add(self.K, name, weights)

    def band_head(self, sw, z=0.040, tilt=-0.42, w=0.010, bulge=0.004, name="Headband", knot=False):
        hb = B.hair_shell(hl_front=0.66, temple=-0.24, nape=-0.62, base=0.012, top=0.014, back=0.014, side=0.010,
                          noise=0.0, tufts=0, lift=0.0, seed=1)
        hbv = BVHTree.FromBMesh(hb)
        bm = bmesh.new()
        B.band(bm, hbv, B.HEAD_C + V((0, 0.01, z)), V((0, tilt, 1)), 18, 0.004, w, bulge, inset=0.004, reach=0.4)
        if knot:
            k = B.surf(hbv, B.HEAD_C + V((0, 0.01, z)), V((0.3, 1, 0.2)), 0.4)
            B.box(bm, k, Matrix.Identity(3), 0.030, 0.028, 0.026)
            for s in (-1, 1):
                B.box(bm, k + V((s * 0.025, 0.02, -0.04)), Matrix.Rotation(R(25 * s), 3, 'Y'), 0.018, 0.008, 0.07)
        return self.add(bm, name, sw, "head", sharp=40)

    def cloth_cap(self, sw, sw_dk=None, name="Headscarf", tails=True, big=1.0):
        """Wrapped headscarf / tenugui / turban base: a cloth shell over the crown + a knot behind."""
        sw_dk = sw_dk or dk(sw)
        cb = B.hair_shell(keep_extra=lambda c: c.z > 0.0 - 0.5 * max(0, c.y) and not (c.y < -0.5 and c.z < 0.40),
                          base=0.040 * big, top=0.046 * big, back=0.032 * big, side=0.018 * big, noise=0.004, tufts=12,
                          tuft_amt=(0.010, 0.018), tuft_r=0.05, lift=0.012, seed=41)
        B.facet(cb, 0.003, 42, folds=((V((1, 0, 0.2)).normalized(), 0.045, 0.0045),
                                      (V((0.5, 0.85, 0.1)).normalized(), 0.05, 0.0040)))
        if tails:
            cbv = BVHTree.FromBMesh(cb)
            knot = B.surf(cbv, B.HEAD_C, V((0, 1, 0.25)), 0.4)
            B.box(cb, knot + V((0, 0.012, 0)), Matrix.Identity(3), 0.05, 0.03, 0.035)
            for s in (-1, 1):
                pts2 = [knot + V((s * (0.02 + 0.10 * i / 4), 0.012 + 0.01 * i / 4, -0.045 * (i / 4) ** 1.5)) for i in range(5)]
                B.clump(cb, pts2, [V((0, 1, 0.4)).normalized()] * 5, [0.034 - 0.003 * i for i in range(5)], [0.008] * 5,
                        under=1.0)
        return self.add(cb, name, lambda c, n: sw if n.z > -0.3 else sw_dk, "head", sharp=20)

    def turban(self, sw, sw_dk=None, jewel=None):
        sw_dk = sw_dk or dk(sw)
        cb = B.hair_shell(keep_extra=lambda c: c.z > 0.22 - 0.55 * max(0, c.y) and not (c.y < -0.5 and c.z < 0.42),
                          base=0.022, top=0.040, back=0.022, side=0.014, noise=0.003, tufts=0, lift=0.010, seed=43)
        cbv = BVHTree.FromBMesh(cb)
        for k, z in enumerate((0.07, 0.10, 0.13)):     # wraps
            B.band(cb, cbv, B.HEAD_C + V((0, 0.01, z)), V((0, -0.30 + 0.25 * k, 1)), 16, 0.002, 0.014, 0.008,
                   inset=0.004, reach=0.4)
        self.add(cb, "Turban", lambda c, n: sw if n.z > -0.2 else sw_dk, "head", sharp=25)
        if jewel:
            front = cbv.ray_cast(V((0, -1, B.HEAD_C.z + 0.10)), V((0, 1, 0)))[0]
            if front is not None:
                self._head_parts("TurbanJewel", lambda P: (P.ball(front + V((0, -0.016, 0)), 0.018, jewel, subdiv=1),
                                                           P.ball(front + V((0, -0.008, 0.03)), 0.010, "gold", subdiv=0)))

    def nemes(self, sw="nemes", stripe="gold"):
        """The striped Egyptian head cloth: a shell over the crown, flared lappets down to the chest."""
        cb = B.hair_shell(keep_extra=lambda c: c.z > -0.25 and not (c.y < -0.45 and c.z < 0.55),
                          base=0.026, top=0.030, back=0.040, side=0.050, noise=0.0, tufts=0, lift=0.0, seed=45)
        rule = lambda c, n: sw if int((c.z - 1.30) / 0.022) % 2 else stripe
        self.add(cb, "Nemes", rule, "head", sharp=30)
        P = B.Parts()
        for s in (-1, 1):
            for k in range(5):                    # lappets: stacked flat slabs, wider at the bottom
                z = 1.60 - 0.045 * k
                P.box(V((s * (0.115 + 0.004 * k), -0.035, z)), Matrix.Identity(3), 0.020, 0.060 + 0.006 * k, 0.044,
                      stripe if k % 2 else sw)
        P.add(self.K, "Lappets", lambda p: {"Head": 1.0} if p.z > 1.56 else {"Head": 0.5, "Neck": 0.3, "Spine2": 0.2})
        self.band_head("gold", z=0.035, tilt=-0.20, w=0.008, name="NemesBand")

    def circlet(self, sw="gold", disc=None):
        self.band_head(sw, z=0.055, tilt=-0.30, w=0.008, bulge=0.005, name="Circlet")
        if disc:                                    # a sun disc on the brow
            c = B.HEAD_C + V((0, -0.135, 0.11))
            self._head_parts("SunDisc", lambda P: (P.cyl(c + V((0, 0.010, 0)), c - V((0, 0.012, 0)), 0.042, 0.042, disc,
                                                         segs=12),
                                                   P.cyl(c - V((0, 0.012, 0)), c - V((0, 0.018, 0)), 0.026, 0.026,
                                                         "ember_hi", segs=10)))

    def helmet(self, sw="bronze", crest="red", crest_dk=None, pushed=False, face=True, plume=True):
        crest_dk = crest_dk or dk(crest)
        hc = B.HEAD_C + V((0, 0.010, 0.040 + (0.06 if pushed else 0.0)))
        tilt = Matrix.Rotation(R(-22 if pushed else 0), 3, 'X')
        P = B.Parts()
        P.ball(hc, 0.128, sw, scale=(0.92, 1.02, 0.96), subdiv=2)
        if face and not pushed:
            for s in (-1, 1):
                P.box(hc + V((s * 0.080, -0.075, -0.085)), Matrix.Rotation(R(18 * s), 3, 'Z'), 0.020, 0.070, 0.10, sw)
        if face and pushed:                        # the face plate, tipped up over the brow
            P.box(hc + V((0, -0.110, -0.030)), Matrix.Rotation(R(-30), 3, 'X'), 0.15, 0.024, 0.08, sw)
            P.box(hc + V((0, -0.124, -0.024)), Matrix.Rotation(R(-30), 3, 'X'), 0.11, 0.010, 0.014, "black")
        if plume:
            P.box(hc + V((0, 0.02, 0.135)), Matrix.Identity(3), 0.030, 0.20, 0.040, dk(sw))
            for k in range(9):
                y = -0.10 + 0.25 * k / 8
                P.box(hc + V((0, y, 0.175 - 0.035 * (abs(k - 3.5) / 4.5) ** 2)), Matrix.Identity(3), 0.034, 0.034, 0.075,
                      crest if k % 2 else crest_dk)
        bmesh.ops.transform(P.bm, matrix=Matrix.Translation(hc) @ tilt.to_4x4() @ Matrix.Translation(-hc),
                            verts=P.bm.verts[:])
        return P.add(self.K, "Helmet", "head")

    def straw_hat(self, sw="straw", where="head", r=0.24, h=0.11, tilt=0.0):
        """Conical kasa / sedge hat: on the head, or hanging down the back (where='back')."""
        P = B.Parts()
        top = B.HEAD_C + V((0, 0.0, 0.18))
        P.cyl(top - V((0, 0, h * 0.75)), top + V((0, 0, h * 0.25)), r, 0.012, sw, segs=12)
        P.cyl(top - V((0, 0, h * 0.75)), top - V((0, 0, h * 0.75 + 0.012)), r, r * 0.96, dk(sw), segs=12)
        if where == "back":
            c = top
            M = Matrix.Translation(V((0, 0.17, 1.30))) @ Matrix.Rotation(R(-75), 4, 'X') @ Matrix.Translation(-c)
            bmesh.ops.transform(P.bm, matrix=M, verts=P.bm.verts[:])
            P.cyl(V((-0.10, -0.08, 1.48)), V((0.0, 0.10, 1.40)), 0.003, 0.003, "rope_dk", segs=3)
            return P.add(self.K, "StrawHat", lambda p: {"Spine2": 1.0})
        if tilt:
            bmesh.ops.transform(P.bm, matrix=Matrix.Translation(B.HEAD_C) @ Matrix.Rotation(R(tilt), 4, 'X') @
                                Matrix.Translation(-B.HEAD_C), verts=P.bm.verts[:])
        return P.add(self.K, "StrawHat", "head")

    def eboshi(self, sw="lacquer"):
        c = B.HEAD_C + V((0, 0.03, 0.12))
        P = B.Parts()
        P.cyl(c, c + V((0, 0.06, 0.20)), 0.075, 0.055, sw, segs=8)
        P.ball(c + V((0, 0.06, 0.20)), 0.055, sw, scale=(1.0, 1.0, 0.5), subdiv=1)
        P.cyl(c - V((0, 0, 0.04)), c, 0.105, 0.098, sw, segs=10)
        return P.add(self.K, "Eboshi", "head")

    def tokin(self, sw="lacquer"):
        c = B.HEAD_C + V((0, -0.06, 0.120))
        P = B.Parts()
        P.cyl(c, c + V((0, -0.01, 0.06)), 0.040, 0.010, sw, segs=6)
        P.cyl(c - V((0, 0, 0.012)), c, 0.044, 0.042, sw, segs=6)
        return P.add(self.K, "Tokin", "head")

    def fur_hat(self, sw="fur_white", top="red"):
        c = B.HEAD_C + V((0, 0.012, 0.075))
        P = B.Parts()
        P.cyl(c - V((0, 0, 0.02)), c + V((0, 0, 0.065)), 0.124, 0.130, sw, segs=12)
        P.ball(c + V((0, 0, 0.07)), 0.110, top, scale=(1.0, 1.0, 0.55), subdiv=2)
        return P.add(self.K, "FurHat", "head")

    def cap(self, sw, brim=False, big=1.0):
        cb = B.hair_shell(keep_extra=lambda c: c.z > 0.05 - 0.3 * max(0, c.y) and not (c.y < -0.55 and c.z < 0.5),
                          base=0.020 * big, top=0.028 * big, back=0.020 * big, side=0.012 * big, noise=0.003, tufts=0,
                          lift=0.006, seed=47)
        ob = self.add(cb, "Cap", lambda c, n: sw if n.z > -0.3 else dk(sw), "head", sharp=25)
        if brim:
            c = B.HEAD_C + V((0, -0.11, 0.06))
            self._head_parts("CapBrim", lambda P: P.box(c, Matrix.Rotation(R(-15), 3, 'X'), 0.16, 0.08, 0.012, dk(sw)))
        return ob

    def goggles(self, lens="amber", strap="leather_dk"):
        self.band_head(strap, z=0.085, tilt=-0.55, w=0.010, name="GoggleStrap")
        c = B.HEAD_C + V((0, -0.095, 0.105))
        self._head_parts("Goggles", lambda P: [P.cyl(c + V((s * 0.040, 0.012, 0)), c + V((s * 0.040, -0.016, 0.006)),
                                                     0.026, 0.024, "brass", segs=8) or
                                               P.cyl(c + V((s * 0.040, -0.016, 0.006)), c + V((s * 0.040, -0.020, 0.007)),
                                                     0.018, 0.018, lens, segs=8) for s in (-1, 1)])

    def laurel(self, sw="gold", leaf=None):
        leaf = leaf or sw
        self.band_head(sw, z=0.050, tilt=-0.35, w=0.006, name="Fillet")

        def fill(P):
            for i in range(14):
                a = math.pi * (0.15 + 0.7 * i / 13) * (1 if i % 2 else -1) + (0 if i % 2 else math.pi)
                d = V((math.cos(a), math.sin(a) * 1.15, 0))
                p = B.HEAD_C + V((d.x * 0.112, d.y * 0.124 - 0.005, 0.07 + 0.02 * d.y))
                P.box(p, B.frame_on(d), 0.010, 0.006, 0.030, leaf)
        self._head_parts("Laurel", fill)

    def flower_crown(self, sw="asphodel", leaf="leaf"):
        self.band_head(leaf, z=0.070, tilt=-0.25, w=0.008, name="CrownBand")

        def fill(P):
            for i in range(9):
                a = -math.pi * 0.9 + 1.8 * math.pi * i / 8
                d = V((math.sin(a), -math.cos(a), 0))
                p = B.HEAD_C + V((d.x * 0.118, d.y * 0.128 - 0.002, 0.08))
                P.ball(p, 0.016, sw, subdiv=0)
        self._head_parts("Flowers", fill)

    def ribbon(self, sw="red", big=1.0):
        c = B.HEAD_C + V((0.085, 0.035, 0.095))

        def fill(P):
            P.ball(c, 0.016 * big, sw, subdiv=0)
            for s in (-1, 1):
                P.box(c + V((0.0, s * 0.040 * big, 0.012)), Matrix.Rotation(R(20 * s), 3, 'X'), 0.018, 0.060 * big,
                      0.045 * big, sw)
        self._head_parts("Ribbon", fill)

    def mask_up(self, sw="tengu_red"):
        """A long-nosed tengu mask pushed up onto the brow."""
        c = B.HEAD_C + V((0, -0.080, 0.135))

        def fill(P):
            P.box(c, Matrix.Rotation(R(-60), 3, 'X'), 0.120, 0.040, 0.120, sw)
            P.cyl(c + V((0, -0.025, 0.02)), c + V((0, -0.06, 0.17)), 0.020, 0.006, sw, segs=6)
            for s in (-1, 1):
                P.box(c + V((s * 0.030, -0.028, -0.010)), Matrix.Rotation(R(-60), 3, 'X'), 0.026, 0.008, 0.012, "black")
        self._head_parts("Mask", fill)

    def comb(self, sw="wood"):
        c = B.HEAD_C + V((0.03, 0.10, 0.10))
        self._head_parts("Comb", lambda P: P.box(c, Matrix.Rotation(R(-30), 3, 'X'), 0.070, 0.012, 0.030, sw))

    def reed_pen(self):
        c = B.HEAD_C + V((-0.105, 0.010, 0.010))
        self._head_parts("ReedPen", lambda P: P.cyl(c + V((0, -0.06, 0.05)), c + V((0, 0.07, -0.04)), 0.004, 0.003,
                                                     "reed", segs=4))

    def horns(self, sw="horn", curl=1.0):
        def fill(P):
            for s in (-1, 1):
                base = B.HEAD_C + V((s * 0.070, -0.02, 0.10))
                pts = [base + V((s * 0.05 * t, 0.06 * t * curl, 0.11 * t - 0.03 * t * t * curl)) for t in
                       [i / 5 for i in range(6)]]
                P.tube(pts, 0.016, sw)
        self._head_parts("Horns", fill)

    # -------------------------------------------------------------- props
    def grip(self, side, along=0.078, palm=0.022):
        return B.grip_point(self.mats, SIDE.get(side, side) + "Hand", along, palm)

    def hold(self, side, name, fill):
        """A prop in a hand: fill(P, g) builds it around the idle-pose fist g; carried to the rest pose."""
        P = B.Parts()
        g = self.grip(side)
        fill(P, g)
        B.to_rest(P.bm, self.mats, SIDE.get(side, side) + "Hand")
        self.held[side] = True
        return P.add(self.K, name, hand_w(side))

    def staff(self, side="R", wood="wood_dk", h=2.05, top=None, top_sw="gold", r=0.016):
        def fill(P, g):
            P.cyl(V((g.x, g.y, 0.03)), V((g.x, g.y, h)), r, r * 0.85, wood, segs=6)
            t = V((g.x, g.y, h))
            if top == "sun":
                P.cyl(t, t + V((0, 0, 0.04)), 0.03, 0.03, top_sw, segs=8)
                P.cyl(t + V((0, 0.02, 0.13)), t + V((0, -0.02, 0.13)), 0.085, 0.085, top_sw, segs=14)
                P.cyl(t + V((0, -0.022, 0.13)), t + V((0, -0.030, 0.13)), 0.055, 0.055, "ember_hi", segs=12)
                for k in range(8):
                    a = 2 * math.pi * k / 8
                    P.box(t + V((math.cos(a) * 0.115, 0, 0.13 + math.sin(a) * 0.115)), Matrix.Rotation(-a, 3, 'Y'),
                          0.045, 0.012, 0.014, top_sw)
            elif top == "rings":            # shakujo: a loop with jingling rings
                P.cyl(t, t + V((0, 0, 0.05)), 0.02, 0.02, top_sw, segs=6)
                for k in range(10):
                    a = 2 * math.pi * k / 10
                    P.box(t + V((math.cos(a) * 0.06, 0, 0.12 + math.sin(a) * 0.075)), Matrix.Rotation(-a, 3, 'Y'),
                          0.012, 0.012, 0.04, top_sw)
                for s in (-1, 1):
                    P.cyl(t + V((s * 0.065, -0.012, 0.07)), t + V((s * 0.065, 0.012, 0.07)), 0.026, 0.026, top_sw, segs=8)
            elif top == "crook":
                pts = [t + V((0.07 * math.sin(a), 0, 0.07 - 0.07 * math.cos(a))) for a in [i * 0.5 for i in range(7)]]
                P.tube(pts, r, wood)
            elif top == "lantern":           # Charon's pole: a bronze lantern on a hook at the top
                hook = t + V((0.10, 0, -0.02))
                P.cyl(t - V((0, 0, 0.05)), hook, 0.008, 0.008, top_sw, segs=4)
                P.cyl(hook, hook - V((0, 0, 0.08)), 0.003, 0.003, "rope_dk", segs=3)
                lc = hook - V((0, 0, 0.16))
                P.cyl(lc - V((0, 0, 0.06)), lc + V((0, 0, 0.06)), 0.05, 0.04, top_sw, segs=6)
                P.cyl(lc - V((0, 0, 0.045)), lc + V((0, 0, 0.045)), 0.042, 0.042, "ember", segs=6)
                P.cyl(lc + V((0, 0, 0.06)), lc + V((0, 0, 0.09)), 0.035, 0.008, top_sw, segs=6)
            elif top == "wick":              # Ume's lighting pole: a glowing wick in a little cage
                P.cyl(t, t + V((0.08, 0, 0.05)), 0.008, 0.008, wood, segs=4)
                P.ball(t + V((0.09, 0, 0.03)), 0.030, "ember", subdiv=1)
            elif top == "spear":
                P.cyl(t, t + V((0, 0, 0.20)), 0.032, 0.002, "bronze", segs=4)
                P.cyl(t - V((0, 0, 0.02)), t + V((0, 0, 0.01)), 0.022, 0.022, "bronze_dk", segs=6)
        return self.hold(side, "Staff", fill)

    def lantern(self, side="L", sw="bronze", light="ember", paper=False):
        def fill(P, g):
            P.cyl(g + V((0, 0, 0.02)), g - V((0, 0, 0.08)), 0.003, 0.003, "rope_dk", segs=3)
            c = g - V((0, 0, 0.17))
            if paper:
                P.cyl(c - V((0, 0, 0.09)), c + V((0, 0, 0.09)), 0.075, 0.075, "paper", segs=10)
                P.cyl(c + V((0, 0, 0.09)), c + V((0, 0, 0.105)), 0.05, 0.05, "lacquer", segs=10)
                P.cyl(c - V((0, 0, 0.105)), c - V((0, 0, 0.09)), 0.05, 0.05, "lacquer", segs=10)
            else:
                P.cyl(c - V((0, 0, 0.07)), c + V((0, 0, 0.07)), 0.055, 0.045, sw, segs=6)
                P.cyl(c - V((0, 0, 0.05)), c + V((0, 0, 0.05)), 0.048, 0.048, light, segs=6)
                P.cyl(c + V((0, 0, 0.07)), c + V((0, 0, 0.10)), 0.04, 0.01, sw, segs=6)
        return self.hold(side, "Lantern", fill)

    def oil_lamp(self, side="L", sw="clay", flame="ember"):
        def fill(P, g):
            c = g + V((0, -0.02, 0.05))
            P.ball(c, 0.045, sw, scale=(1.0, 1.4, 0.55), subdiv=1)
            P.cyl(c + V((0, -0.06, 0.005)), c + V((0, -0.075, 0.02)), 0.014, 0.010, sw, segs=6)
            if flame:
                P.ball(c + V((0, -0.08, 0.05)), 0.018, flame, scale=(1, 1, 1.6), subdiv=0)
        return self.hold(side, "Lamp", fill)

    def scroll(self, side="R", sw="paper", ends="wood_dk", seal=None):
        def fill(P, g):
            P.cyl(g + V((0, -0.11, 0.01)), g + V((0, 0.11, -0.01)), 0.026, 0.026, sw, segs=8)
            for k in (-1, 1):
                e = g + V((0, 0.12 * k, -0.01 * k))
                P.cyl(e - V((0, 0.012 * k, 0)), e + V((0, 0.012 * k, 0)), 0.013, 0.013, ends, segs=6)
            if seal:
                P.box(g, Matrix.Identity(3), 0.056, 0.018, 0.056, seal)
        return self.hold(side, "Scroll", fill)

    def keys_ring(self, z=0.98, side=1, sw="bronze"):
        """A ring of keys hanging at the belt (side +1 = left hip)."""
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.92, -0.38, 0)).normalized()
        top = B.surf(bv, V((0, 0, z + 0.05)), d, 0.7) + d * 0.02
        ring = top - V((0, 0, 0.05))
        for k in range(10):
            a = 2 * math.pi * k / 10
            P.box(ring + V((math.cos(a) * 0.04, 0, math.sin(a) * 0.04)), Matrix.Rotation(-a, 3, 'Y'), 0.010, 0.010, 0.026,
                  sw)
        for k in range(4):
            x = (k - 1.5) * 0.022
            P.cyl(ring + V((x, -0.006, -0.03)), ring + V((x * 1.4, -0.010, -0.13)), 0.006, 0.006, sw, segs=4)
            P.box(ring + V((x * 1.4, -0.010, -0.13)), Matrix.Identity(3), 0.020, 0.006, 0.020, sw)
        P.add(self.K, "Keys", "hips")

    def belt_pouch(self, sw="leather", side=-1, z=0.98, r=0.045, name="Pouch"):
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.92, -0.38, 0)).normalized()
        pc = B.surf(bv, V((0, 0, z)), d, 0.7) + d * (r * 0.9)
        P.ball(pc, r, sw, scale=(1.0, 0.75, 1.1))
        P.cyl(pc + V((0, 0, r * 0.9)), pc + V((0, 0, r * 1.5)), r * 0.45, r * 0.28, dk(sw), segs=6)
        P.add(self.K, name, "hips")

    def hip_sword(self, side=1, sheath="lacquer", hilt="indigo", length=0.70, curve=0.0, guard="gold"):
        """A sword or katana thrust through the belt at the hip (side +1 = left hip, the usual)."""
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.98, -0.10, 0)).normalized()
        hip = B.surf(bv, V((0, 0, 1.0)), d, 0.7) + d * 0.050
        ax = V((side * 0.10, 0.55, -1)).normalized()
        pts = [hip + ax * (length * t) + V((0, 0.06 * curve * t * t, 0)) for t in [i / 6 for i in range(7)]]
        P.tube(pts, 0.018, sheath, h=0.012)
        P.cyl(hip + ax * 0.01, hip - ax * 0.03, 0.032, 0.032, guard, segs=8)
        P.cyl(hip - ax * 0.03, hip - ax * 0.24, 0.016, 0.016, hilt, segs=6)
        P.add(self.K, "Sword", lambda p: {"Hips": 1.0})

    def shield_back(self, sw="red", rim="iron", boss="iron", r=0.34, paint=None):
        bv = self.under()
        c = B.surf(bv, V((0, 0, 1.20)), V((0, 1, 0)), 0.6) + V((0, 0.045, 0))
        P = B.Parts()
        P.cyl(c, c + V((0, 0.03, 0)), r, r, sw, segs=16)
        P.cyl(c + V((0, 0.005, 0)), c + V((0, 0.035, 0)), r + 0.018, r + 0.018, rim, segs=16)
        P.cyl(c + V((0, 0.03, 0)), c + V((0, 0.08, 0)), 0.07, 0.03, boss, segs=8)
        if paint:
            for k in range(4):
                a = math.pi / 2 * k + 0.4
                P.box(c + V((math.cos(a) * r * 0.5, 0.032, math.sin(a) * r * 0.5)), Matrix.Rotation(-a, 3, 'Y'),
                      r * 0.9, 0.006, 0.05, paint)
        P.add(self.K, "Shield", lambda p: {"Spine2": 1.0})

    def shield_arm(self, side="L", sw="hide", rim="bronze", r=0.30, boss="bronze", spots=None, oval=1.0):
        """A shield held at the side by the hand (round hoplon / hide shield)."""
        def fill(P, g):
            s = 1 if side == "L" else -1
            c = g + V((s * 0.07, -0.02, 0.02))
            ax = V((s, 0, 0))
            P.cyl(c, c + ax * 0.035, r, r, sw, segs=16)
            P.cyl(c + ax * 0.03, c + ax * 0.045, r + 0.02, r + 0.02, rim, segs=16)
            P.cyl(c + ax * 0.04, c + ax * 0.09, 0.07, 0.025, boss, segs=8)
            bmesh.ops.scale(P.bm, vec=V((1, 1, oval)), space=Matrix.Translation(-c), verts=P.bm.verts[:])
            if spots:
                for k in range(5):
                    a = 2 * math.pi * k / 5 + 0.3
                    P.ball(c + ax * 0.04 + V((0, math.cos(a) * r * 0.55, math.sin(a) * r * 0.55 * oval)), 0.04, spots,
                           scale=(0.3, 1, 1), subdiv=0)
        return self.hold(side, "Shield", fill)

    def censer(self, side="R", sw="bronze", smoke="ash_grey"):
        def fill(P, g):
            for k in range(3):
                a = 2 * math.pi * k / 3
                P.cyl(g, g + V((math.cos(a) * 0.04, math.sin(a) * 0.04, -0.26)), 0.002, 0.002, sw, segs=3)
            c = g - V((0, 0, 0.30))
            P.ball(c, 0.065, sw, scale=(1, 1, 0.8), subdiv=1)
            P.cyl(c + V((0, 0, 0.04)), c + V((0, 0, 0.09)), 0.05, 0.01, sw, segs=8)
            if smoke:
                P.ball(c + V((0.02, 0, 0.14)), 0.035, smoke, subdiv=0)
                P.ball(c + V((-0.01, 0, 0.20)), 0.025, smoke, subdiv=0)
        return self.hold(side, "Censer", fill)

    def jar_shoulder(self, sw="clay", side="L"):
        """A water jar balanced on the shoulder (rides the shoulder, the hand stays free)."""
        s = 1 if side == "L" else -1
        c = V((s * 0.17, 0.02, 1.62))
        P = B.Parts()
        P.ball(c, 0.11, sw, scale=(1, 1, 1.25), subdiv=2)
        P.cyl(c + V((0, 0, 0.12)), c + V((0, 0, 0.18)), 0.045, 0.055, sw, segs=10)
        P.cyl(c - V((0, 0, 0.13)), c - V((0, 0, 0.15)), 0.05, 0.04, dk(sw), segs=10)
        for z in (-0.02, 0.03):
            P.cyl(c + V((0, 0, z)), c + V((0, 0, z + 0.012)), 0.112, 0.112, "teal_dress", segs=12)
        sh = SIDE[side] + "Shoulder"
        P.add(self.K, "Jar", lambda p: {sh: 0.7, "Spine2": 0.3})

    def toy_sword(self, side="R"):
        def fill(P, g):
            P.cyl(g - V((0, 0, 0.06)), g + V((0, 0, 0.05)), 0.014, 0.014, "wood_dk", segs=6)
            P.box(g + V((0, 0, 0.06)), Matrix.Identity(3), 0.13, 0.025, 0.022, "wood_dk")
            P.box(g + V((0, 0, 0.30)), Matrix.Identity(3), 0.045, 0.016, 0.46, "wood_lt")
        return self.hold(side, "ToySword", fill)

    def gohei(self, side="R"):
        def fill(P, g):
            P.cyl(g - V((0, 0, 0.10)), g + V((0, 0, 0.42)), 0.009, 0.009, "wood_lt", segs=5)
            t = g + V((0, 0, 0.40))
            for s in (-1, 1):
                for k in range(4):
                    P.box(t + V((s * 0.03, 0, -0.045 * k)), Matrix.Rotation(R(25 * s * (1 if k % 2 else -1)), 3, 'Y'),
                          0.030, 0.004, 0.045, "paper")
        return self.hold(side, "Gohei", fill)

    def ofuda_fan(self, side="R"):
        def fill(P, g):
            for k in range(5):
                a = R(-40 + 20 * k)
                M3 = Matrix.Rotation(a, 3, 'Y')
                P.box(g + M3 @ V((0, -0.02, 0.10)), M3, 0.040, 0.004, 0.13, "paper")
                P.box(g + M3 @ V((0, -0.023, 0.10)), M3, 0.012, 0.002, 0.08, "vermilion")
        return self.hold(side, "Ofuda", fill)

    def feather_fan(self, side="R", sw="crow", hi="crow_hi"):
        def fill(P, g):
            P.cyl(g - V((0, 0, 0.06)), g + V((0, 0, 0.08)), 0.012, 0.012, "lacquer", segs=5)
            for k in range(7):
                a = R(-54 + 18 * k)
                M3 = Matrix.Rotation(a, 3, 'Y')
                P.box(g + V((0, 0, 0.08)) + M3 @ V((0, 0, 0.13)), M3, 0.045, 0.006, 0.24, sw if k % 2 else hi)
        return self.hold(side, "Fan", fill)

    def spool(self, side="R"):
        def fill(P, g):
            P.cyl(g + V((0, -0.05, 0)), g + V((0, 0.05, 0)), 0.030, 0.030, "silk", segs=8)
            for k in (-1, 1):
                P.cyl(g + V((0, 0.055 * k, 0)), g + V((0, 0.065 * k, 0)), 0.042, 0.042, "wood", segs=8)
        return self.hold(side, "Spool", fill)

    def cup(self, side="R", sw="silver", wide=True, liquid="sea"):
        def fill(P, g):
            c = g + V((0, -0.05, 0.06))
            if wide:     # kylix
                P.cyl(c, c + V((0, 0, 0.035)), 0.02, 0.10, sw, segs=12)
                P.cyl(c + V((0, 0, 0.030)), c + V((0, 0, 0.034)), 0.09, 0.09, liquid, segs=12)
                P.cyl(c - V((0, 0, 0.05)), c, 0.03, 0.012, sw, segs=8)
            else:
                P.cyl(c, c + V((0, 0, 0.05)), 0.03, 0.04, sw, segs=8)
        return self.hold(side, "Cup", fill)

    def harp(self, side="L"):
        def fill(P, g):
            c = g + V((0.04 if side == "L" else -0.04, -0.06, 0.12))
            pts = [c + V((0, -0.10 * math.sin(t * 3.0), 0.32 * t)) for t in [i / 6 for i in range(7)]]
            P.tube(pts, 0.016, "rune_wood")
            P.cyl(c, c + V((0, -0.22, 0.05)), 0.016, 0.016, "rune_wood", segs=5)
            P.cyl(c + V((0, -0.22, 0.05)), pts[-1], 0.014, 0.014, "rune_wood", segs=5)
            for k in range(4):
                a = c + V((0, -0.04 - 0.045 * k, 0.01 * k))
                P.cyl(a, a + V((0, 0.03, 0.22 - 0.03 * k)), 0.002, 0.002, "silver", segs=3)
        return self.hold(side, "Harp", fill)

    def horn_cup(self, side=1):
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.9, -0.40, 0)).normalized()
        top = B.surf(bv, V((0, 0, 1.0)), d, 0.7) + d * 0.04
        pts = [top + V((0.04 * t * side, -0.04 * t, -0.16 * t + 0.08 * t * t)) for t in [i / 5 for i in range(6)]]
        P.tube(pts, 0.030, "horn")
        P.cyl(top, top + V((0, 0, 0.012)), 0.034, 0.034, "silver", segs=8)
        P.add(self.K, "DrinkingHorn", "hips")

    def hip_axe(self, side=1, head="iron"):
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.98, -0.20, 0)).normalized()
        hip = B.surf(bv, V((0, 0, 1.0)), d, 0.7) + d * 0.04
        P.cyl(hip + V((0, 0, 0.10)), hip - V((0, 0, 0.40)), 0.014, 0.014, "wood_dk", segs=5)
        P.box(hip + V((0, -0.07, 0.07)), Matrix.Identity(3), 0.020, 0.14, 0.12, head)
        P.box(hip + V((0, -0.14, 0.04)), Matrix.Identity(3), 0.012, 0.04, 0.20, head)
        P.add(self.K, "Axe", "hips")

    def satchel(self, sw="leather", strap="leather_dk", goods=None, side=-1):
        self.sash(strap, from_left=side < 0, w=0.020)
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.95, -0.15, 0)).normalized()
        c = B.surf(bv, V((0, 0, 0.98)), d, 0.7) + d * 0.08
        P.box(c, B.frame_on(d), 0.22, 0.11, 0.18, sw)
        P.box(c + V((0, 0, 0.07)) - d * 0.0, B.frame_on(d), 0.23, 0.115, 0.05, dk(sw))
        if goods:
            for k in range(3):
                q = c + V(((k - 1) * 0.05 * d.y, (k - 1) * 0.05 * -d.x, 0.12))
                P.ball(q, 0.035, goods, scale=(1, 1, 1.6), subdiv=1)
                P.cyl(q + V((0, 0, 0.05)), q + V((0, 0, 0.09)), 0.012, 0.016, goods, segs=6)
        P.add(self.K, "Satchel", "hips")

    def backpack(self, sw="pelt", tie="rope_dk", extra=None):
        bv = self.under()
        c = B.surf(bv, V((0, 0, 1.18)), V((0, 1, 0)), 0.6) + V((0, 0.14, 0))
        P = B.Parts()
        P.box(c, Matrix.Identity(3), 0.34, 0.22, 0.48, sw)
        P.box(c + V((0, 0.02, 0.27)), Matrix.Identity(3), 0.30, 0.20, 0.08, dk(sw))
        for z in (-0.12, 0.12):
            P.box(c + V((0, 0, z)), Matrix.Identity(3), 0.36, 0.235, 0.025, tie)
        if extra == "axes_fish":
            P.cyl(c + V((0.12, 0.08, 0.20)), c + V((0.20, 0.08, 0.55)), 0.012, 0.012, "wood_dk", segs=5)
            P.box(c + V((0.21, 0.04, 0.52)), Matrix.Identity(3), 0.02, 0.10, 0.10, "iron")
            for k in range(3):
                P.box(c + V((-0.12 + 0.05 * k, -0.13, 0.08 - 0.03 * k)), Matrix.Rotation(R(10 * k), 3, 'Y'), 0.04,
                      0.012, 0.18, "fish")
        for s in (-1, 1):
            P.box(V((s * 0.09, -0.02, 1.42)), Matrix.Identity(3), 0.035, 0.26, 0.02, tie)
        P.add(self.K, "Pack", lambda p: {"Spine2": 0.8, "Spine1": 0.2})

    def wings(self, sw="crow", hi="crow_hi", span=1.0):
        """Folded crow wings on the back: layered feather slabs from the shoulder blades down to the knees."""
        bv = self.under()
        P = B.Parts()
        for s in (-1, 1):
            root = B.surf(bv, V((s * 0.09, 0, 1.36)), V((s * 0.3, 1, 0)), 0.6) + V((0, 0.03, 0))
            tip = root + V((s * 0.30 * span, 0.10, 0.20))
            low = root + V((s * 0.18 * span, 0.16, -0.78))
            P.tube([root, root + (tip - root) * 0.5, tip], 0.035, hi)
            for k in range(9):
                t = k / 8
                a = tip.lerp(low, t)
                b = root.lerp(low, t * 0.9) + V((0, 0.02, 0))
                d = (a - b)
                L = d.length + 0.10
                M3 = B.frame_on(V((0, 1, 0)))
                q = V((0, 0, 1)).rotation_difference(V((d.x, 0, d.z)).normalized() if d.length > 1e-4 else V((0, 0, 1)))
                P.box((a + b) * 0.5 + V((0, 0.03 + 0.008 * k, -0.06)), q.to_matrix(), 0.075 + 0.030 * (1 - t),
                      0.012, L, sw if k % 2 else hi)
        P.add(self.K, "Wings", lambda p: {"Spine2": 0.85, "Spine1": 0.15})

    def wing_frame(self, side=1):
        """Daedalus' single wing frame of wood and feathers strapped to the back."""
        bv = self.under()
        P = B.Parts()
        root = B.surf(bv, V((side * 0.06, 0, 1.30)), V((0, 1, 0)), 0.6) + V((0, 0.05, 0))
        tip = root + V((side * 0.55, 0.10, 0.30))
        P.cyl(root, tip, 0.012, 0.010, "wood", segs=5)
        for k in range(7):
            t = (k + 1) / 8
            a = root.lerp(tip, t)
            P.cyl(a, a + V((side * 0.02, 0.01, -0.30 * (1 - 0.6 * t) - 0.10)), 0.006, 0.006, "wood_lt", segs=4)
            P.box(a + V((side * 0.02, 0.015, -0.18 * (1 - 0.5 * t) - 0.05)), Matrix.Identity(3), 0.07, 0.006,
                  0.30 * (1 - 0.6 * t) + 0.08, "cream" if k % 2 else "white_cloth")
        for s in (-1, 1):
            P.box(V((s * 0.09, -0.02, 1.36)), Matrix.Identity(3), 0.03, 0.26, 0.02, "leather_dk")
        P.add(self.K, "WingFrame", lambda p: {"Spine2": 1.0})

    def prayer_beads(self, sw="wood_dk"):
        self.necklace(sw, pendant="wood", z_front=1.22, bead=0.014, n=24)

    def pompoms(self, sw="white_cloth", z=1.28):
        """Yamabushi bonbon: big fluffy balls down the front of the sash."""
        bv = self.under()
        P = B.Parts()
        for k, x in enumerate((-0.06, 0.06)):
            for j in range(3):
                p = B.surf(bv, V((x, 0, z - 0.10 * j)), V((0, -1, 0)), 0.6) + V((0, -0.035, 0))
                P.ball(p, 0.038, sw, subdiv=1)
        P.add(self.K, "Pompoms", "copy")

    def tool_belt(self, z=1.02):
        bv = self.under()
        P = B.Parts()
        for k in range(7):
            a = math.pi * (-0.85 + 0.7 * k / 6) - math.pi / 2
            d = V((math.cos(a), math.sin(a), 0))
            p = B.surf(bv, V((0, 0, z)), d, 0.7) + d * 0.015
            P.cyl(p, p - V((0, 0, 0.10)), 0.008, 0.006, "iron" if k % 2 else "brass", segs=4)
        P.add(self.K, "Tools", "hips")

    def blueprints(self, side="L"):
        def fill(P, g):
            P.cyl(g + V((0, -0.16, 0.02)), g + V((0, 0.16, -0.02)), 0.032, 0.032, "bronze", segs=8)
            P.cyl(g + V((0, -0.17, 0.02)), g + V((0, -0.16, 0.02)), 0.036, 0.036, "bronze_dk", segs=8)
        return self.hold(side, "Blueprints", fill)

    def sprig(self, side=-1, fruit="pomegranate"):
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.9, -0.42, 0)).normalized()
        p = B.surf(bv, V((0, 0, 1.03)), d, 0.7) + d * 0.02
        P.cyl(p, p + V((0, -0.01, -0.12)), 0.004, 0.004, "leaf", segs=3)
        P.ball(p + V((0, -0.015, -0.13)), 0.030, fruit, subdiv=1)
        for k in range(3):
            P.box(p + V((0.02 * (k - 1), -0.01, -0.05)), Matrix.Rotation(R(30 * (k - 1)), 3, 'Y'), 0.012, 0.004, 0.05,
                  "leaf")
        P.add(self.K, "Sprig", "hips")

    def tablet_cup(self, side=1, sw="wood"):
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.6, -0.8, 0)).normalized()
        p = B.surf(bv, V((0, 0, 1.08)), d, 0.7) + d * 0.02
        P.cyl(p - V((0, 0, 0.03)), p + V((0, 0, 0.02)), 0.032, 0.040, sw, segs=8)
        P.add(self.K, "SakeCup", "hips")

    def scales_purse(self, side=-1):
        bv = self.under()
        P = B.Parts()
        d = V((side * 0.92, -0.38, 0)).normalized()
        top = B.surf(bv, V((0, 0, 1.03)), d, 0.7) + d * 0.02
        P.cyl(top, top - V((0, 0, 0.10)), 0.004, 0.004, "brass", segs=3)
        P.box(top - V((0, 0, 0.10)), Matrix.Identity(3), 0.16, 0.008, 0.008, "brass")
        for s in (-1, 1):
            q = top - V((s * 0.075, 0, 0.10))
            P.cyl(q, q - V((0, 0, 0.07)), 0.002, 0.002, "brass", segs=3)
            P.cyl(q - V((0, 0, 0.07)), q - V((0, 0, 0.085)), 0.035, 0.045, "brass", segs=8)
        P.add(self.K, "Scales", "hips")
        self.belt_pouch("leather", side=-side, z=0.97)

    def finish(self):
        objs = [self.body_ob, self.eyes, self.brows] + self.K.finish()
        self.cull_hidden()
        return objs

    def cull_hidden(self):
        """Deletes body faces hidden under the clothes (the vendor export's CULL_HIDDEN, widened for robes): every ray
        from the face centre and its corners along the normal hits a garment within 3.5 cm (torso, arms) or 25 cm
        (hips and legs under skirts). The head and the hands stay; freed triangles go to what shows."""
        if not self.cover:
            return 0
        bv = B.bvh_of(self.cover)
        me = self.body_ob.data
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.normal_update()
        kill = []
        for f in bm.faces:
            c = f.calc_center_median()
            if c.z > 1.50 or abs(c.x) > 0.64:
                continue
            reach = 0.25 if c.z < 1.0 else 0.035
            n = f.normal
            ok = True
            for p in [c] + [c.lerp(v.co, 0.85) for v in f.verts]:
                if bv.ray_cast(p + n * 0.001, n, reach)[0] is None:
                    ok = False
                    break
            if ok:
                kill.append(f)
        bmesh.ops.delete(bm, geom=kill, context='FACES')
        bm.to_mesh(me)
        bm.free()
        return len(kill)


# ====================================================================== the NPCs
# Each recipe reads its NPC's Look text (Shared/Online/Npcs.lua). Culture palettes: Egyptian linen + gold + lapis,
# Japanese vermilion / indigo / straw / lacquer, Greek underworld pale silver + teal + pomegranate, Olympian saffron /
# sky / cream, Norse wool + fur + crimson, Minoan red / blue / saffron / sea teal, infernal blood red / obsidian /
# brass / ember.
RECIPES = {}


def recipe(fn):
    RECIPES[fn.__name__[2:]] = fn
    return fn


# ---------------------------------------------------------------- Outskirts (Egyptian)
@recipe
def r_Oracle(g):     # serene oracle, white linen + gold hems, sheer veil over braided black hair, sun circlet, sun staff
    g.body("female", skin="skin_tan", brow_sw="hair_black", iris="hair_brown")
    g.tunic("linen", sleeve=0.55, flare=0.025, trim="gold", vneck=0.02)
    g.skirt("linen", z_hem=0.06, flare=1.38, hem="gold", hem_h=0.04)
    g.belt("gold", z=1.05, w=0.016)
    g.hair("braids", "hair_black")
    g.veil("gauze", "silver_dk", back_to=0.95)
    g.circlet("gold", disc="gold")
    g.necklace("turquoise", pendant="gold", z_front=1.36)
    g.staff("R", wood="gold_dk", top="sun", top_sw="gold")
    g.sandals("gold_dk", "gold")
    g.greet = "Bow"


@recipe
def r_Merchant(g):   # portly caravan master, deep blue kaftan, gold trim, cream turban + amber jewel, purse + scales
    g.body("stout", skin="skin_dark", brow_sw="hair_black", iris="hair_brown", head=dict(cheek=1.3, full=1.2))
    g.tunic("kaftan", sleeve=0.60, flare=0.02, trim="gold", vneck=0.05)
    g.skirt("kaftan", z_hem=0.08, flare=1.34, hem="gold", hem_h=0.035)
    g.belt("ochre", z=1.06, w=0.035, bulge=0.010, knot="ochre")
    g.turban("cream", "cloth_shade", jewel="amber")
    g.beard("short", "hair_black")
    g.scales_purse(side=1)
    g.shoes("leather")
    g.extra_idles = ["Idle_Beckon"]


@recipe
def r_StashKeeper(g):  # stooped elderly vault-keeper, brown hooded linen robe, ring of keys, small oil lantern
    g.body("elder_f", skin="skin", brow_sw="hair_shade", iris="iris_grey")
    g.tunic("brown", sleeve=0.58, flare=0.02)
    g.skirt("brown", z_hem=0.06, flare=1.30)
    g.belt("rope_dk", z=1.04, w=0.012)
    g.hair("short", "hair_white", "hair_shade")
    g.hood("brown", "brown_dk", point=0.03)
    g.keys_ring(side=1)
    g.lantern("R", sw="bronze", light="ember")
    g.sandals()


@recipe
def r_Nebet(g):      # tall battle-scarred guard captain, red linen kilt, bronze scale cuirass, crested helm, spear, hide shield
    g.body("female", skin="skin_dark", brow_sw="hair_black", iris="hair_brown", head=dict(jaw=0.75, brow=0.6))
    g.tunic("kilt_red", sleeve=0.24)
    g.cuirass("bronze", "bronze_dk", scales=True)
    g.skirt("kilt_red", z_top=1.04, z_hem=0.56, flare=1.18, hem="gold", hem_h=0.03)
    g.belt("leather_dk", z=1.03, w=0.022)
    g.hair("braid_back", "hair_black")
    g.helmet("bronze", crest="kilt_red", face=False)
    g.staff("R", wood="wood_dk", h=2.15, top="spear")
    g.shield_arm("L", sw="hide", rim="bronze", spots="brown", oval=1.25)
    g.sandals()
    g.paint_face("skin_light", lambda c: c.z > 1.62 and 0.02 < c.x < 0.06 and c.y < -0.08)   # an old scar


@recipe
def r_Tamit(g):      # cheerful young water-bearer, teal dress, cream shawl, turquoise headscarf, jar on the shoulder
    g.body("female", skin="skin_tan", brow_sw="hair_black", iris="hair_brown", head=dict(cheek=0.6))
    g.tunic("teal_dress", sleeve=0.26, trim="cream")
    g.skirt("teal_dress", z_hem=0.10, flare=1.32)
    g.mantle("cream", "cloth_shade", hem_z=1.25, name="Shawl")
    g.belt("cream", z=1.05, w=0.014)
    g.hair("long", "hair_black")
    g.cloth_cap("turquoise", "teal_dress_dk", tails=True)
    g.jar_shoulder("clay", side="L")
    g.sandals()
    g.greet = "Wave"


@recipe
def r_Ibi(g):        # scrappy little boy, dusty sand tunic, red sash, too-big leather cap, wooden toy sword held high
    g.body("child", skin="skin_tan", brow_sw="hair_black", iris="hair_brown")
    g.tunic("sand", sleeve=0.24)
    g.skirt("sand", z_top=1.06, z_hem=0.62, flare=1.14)
    g.belt("red", z=1.04, w=0.022, knot="red")
    g.hair("short", "hair_black")
    g.cap("leather", big=1.6)
    g.toy_sword("R")
    g.greet = "Cheer"


@recipe
def r_Sennu(g):      # gentle bald pilgrim, pale undyed linen robes, dark rope belt, ash on the brow, smoking censer
    g.body("male", skin="skin", brow_sw="brow_dark", iris="hair_brown", head=dict(cheek=0.8, hollow=0.5))
    g.tunic("undyed", sleeve=0.58, flare=0.025)
    g.skirt("undyed", z_hem=0.06, flare=1.32)
    g.belt("rope_dk", z=1.04, w=0.010, knot="rope_dk")
    g.hair("shaven", "skin_dark")
    g.paint_face("ash", lambda c: c.z > 1.70 and abs(c.x) < 0.035 and c.y < -0.06)
    g.censer("R", sw="bronze", smoke="ash_grey")
    g.sandals()
    g.greet = "Bow"


@recipe
def r_Merit(g):      # ink-stained scribe, white linen robe with blue trim, striped nemes, reed pen behind the ear, scroll
    g.body("female", skin="skin_tan", brow_sw="hair_black", iris="hair_brown")
    g.tunic("linen", sleeve=0.40, trim="nemes")
    g.skirt("linen", z_hem=0.08, flare=1.30, hem="nemes", hem_h=0.03)
    g.belt("nemes", z=1.05, w=0.014)
    g.nemes("nemes", "gold")
    g.reed_pen()
    g.scroll("L", sw="cream", ends="wood_dk")
    g.sandals()


# ---------------------------------------------------------------- Yomi (Japanese)
@recipe
def r_Hoshiko(g):    # shrine priestess: white kosode, vermilion hakama, paper-tasselled hairband, long black hair, gohei
    g.body("female", skin="skin_light", brow_sw="hair_black", iris="hair_brown")
    g.tunic("white_cloth", "cloth_shade", sleeve=0.63, flare=0.035)
    g.collar_v("white_cloth")
    g.skirt("vermilion", z_top=1.14, z_hem=0.07, flare=1.45, fold=0.022)
    g.obi("vermilion", z=1.13, w=0.030)
    g.hair("long", "hair_black")
    g.band_head("paper", z=0.03, tilt=-0.10, w=0.010, knot=True)
    g.gohei("R")
    g.shoes("white_cloth", sole="wood")
    g.greet = "Bow"


@recipe
def r_Tetsuo(g):     # weathered ronin captain: faded indigo kimono, dented black lacquer shoulder armour, straw hat on
    g.body("male", skin="skin_tan", brow_sw="hair_black", iris="hair_brown",   # the back, katana, paper lantern
           head=dict(brow=1.4, cheek=1.3, hollow=1.0, jaw=1.3))
    g.tunic("indigo", sleeve=0.63, flare=0.03)
    g.collar_v("indigo_dk")
    g.skirt("indigo", z_top=1.12, z_hem=0.10, flare=1.42, fold=0.020)
    g.obi("kimono_grey", z=1.10, w=0.035)
    g.pauldrons("lacquer", "lacquer_hi", size=0.11, layers=2)
    g.hair("topknot", "hair_black")
    g.beard("stubble", "hair_black")
    g.straw_hat("straw", where="back")
    g.hip_sword(side=1, sheath="lacquer", hilt="indigo_dk", curve=1.0)
    g.lantern("R", paper=True)
    g.sandals("straw_dk", "straw")
    g.greet = "Bow"


@recipe
def r_Ume(g):        # tiny bent old woman, patched brown hanten over a grey kimono, white tenugui, bamboo lighting pole
    g.body("elder_f", skin="skin_light", brow_sw="hair_shade", iris="hair_brown", head=dict(sz=0.96))
    g.tunic("kimono_grey", sleeve=0.60, flare=0.02)
    g.skirt("kimono_grey", z_top=1.12, z_hem=0.08, flare=1.30)
    g.tunic("hanten", sleeve=0.50, offset=0.032, z_lo=0.95, name="Hanten", trim="hanten_dk")
    g.obi("hanten_dk", z=1.08, w=0.030)
    g.hair("bun", "hair_white", "hair_shade")
    g.cloth_cap("white_cloth", "cloth_shade", name="Tenugui", tails=True)
    g.staff("R", wood="bamboo", h=2.20, top="wick", r=0.013)
    g.sandals("straw_dk", "straw")
    g.greet = "Bow"


@recipe
def r_Sayo(g):       # worried young weaver: sky-blue kasuri kimono, indigo obi, rolled sleeves, wooden comb, silver spool
    g.body("female", skin="skin_light", brow_sw="hair_black", iris="hair_brown")
    g.tunic("sky", sleeve=0.42, rule=lambda c, n: "white_cloth" if (int(c.z / 0.05) + int((c.x + 1) / 0.05)) % 7 == 0
            else ("sky" if n.dot(V((c.x, c.y, 0)).normalized()) > -0.2 else "sky_dk"), trim="sky_dk")
    g.collar_v("indigo")
    g.skirt("sky", z_top=1.12, z_hem=0.08, flare=1.24, split=True)
    g.obi("indigo", z=1.12, w=0.045, cord="vermilion")
    g.hair("updo", "hair_black")
    g.comb("wood")
    g.spool("R")
    g.sandals("wood", "indigo")
    g.greet = "Bow"


@recipe
def r_Mio(g):        # small girl of seven, red-and-white yukata, muddy hem, big red ribbon, silk thread round her wrist
    g.body("child_f", skin="skin_light", brow_sw="hair_black", iris="hair_brown")
    g.tunic("yukata_red", sleeve=0.50, flare=0.02,
            rule=lambda c, n: "white_cloth" if int(c.z / 0.06) % 3 == 0 else cloth("yukata_red")(c, n))
    g.skirt("yukata_red", z_top=1.10, z_hem=0.12, flare=1.22, hem="clay_dk", hem_h=0.05)
    g.obi("white_cloth", z=1.12, w=0.040)
    g.hair("bob", "hair_black")
    g.ribbon("red", big=1.4)
    bm = bmesh.new()
    B.arm_bands(bm, g.body_ob, (0.60,), margin=0.006, hw=0.006, bulge=0.004, n=8)
    g.add(bm, "Thread", "silk", sharp=50)
    g.sandals("wood", "red")
    g.greet = "Wave"


@recipe
def r_MioLost(g):    # Mio, lost: torn yukata, ribbon askew, wrapped in loose glittering spider silk
    r_Mio(g)
    bv = g.under()
    bm = bmesh.new()
    for k, (a, b) in enumerate(((V((0.14, 0, 1.40)), V((-0.16, 0, 0.80))), (V((-0.15, 0, 1.30)), V((0.15, 0, 0.62))),
                                (V((0.12, 0, 1.05)), V((-0.10, 0, 0.40))))):
        B.strap_loop(bm, bv, a, b, 0.006, 0.004, M=22, margin=0.030 + 0.01 * k)
    g.add(bm, "Silk", "silk", sharp=45)
    g.greet = "Bow"


@recipe
def r_Gonbei(g):     # round red-cheeked sake brewer: navy happi coat, white crest, twisted hachimaki, straw sandals
    g.body("stout", skin="skin_tan", brow_sw="hair_black", iris="hair_brown", head=dict(cheek=1.4, full=1.4))
    g.trousers("navy_dk", z_lo=0.40)
    g.tunic("navy", sleeve=0.40, trim="white_cloth", vneck=0.06)
    g.collar_v("white_cloth")
    g.skirt("navy", z_top=1.10, z_hem=0.66, flare=1.16, gap=26, hem="white_cloth", hem_h=0.025)
    g.crest_disc("white_cloth", back=True, r=0.09)
    g.obi("hanten_dk", z=1.04, w=0.030)
    g.hair("cropped", "hair_black")
    g.band_head("white_cloth", z=0.02, tilt=-0.15, w=0.012, bulge=0.010, name="Hachimaki", knot=True)
    g.paint_face("blush", lambda c: 1.58 < c.z < 1.62 and 0.035 < abs(c.x) < 0.075 and c.y < -0.07)
    g.tablet_cup(side=-1)
    g.sandals("straw_dk", "straw")
    g.extra_idles = ["Idle_Beckon"]


@recipe
def r_Jokai(g):      # lean shaven monk: black kesa over grey under-robes, straw sedge hat pushed back, beads, shakujo
    g.body("male", skin="skin_tan", brow_sw="hair_black", iris="hair_brown",
           head=dict(sx=0.94, cheek=1.4, hollow=1.5, temple=1.2))
    g.tunic("kimono_grey", sleeve=0.63, flare=0.03)
    g.skirt("kimono_grey", z_top=1.12, z_hem=0.08, flare=1.30)
    g.drape("lacquer", "lacquer_hi")
    g.obi("lacquer", z=1.10, w=0.022)
    g.hair("shaven", "skin_dark")
    g.straw_hat("straw", where="head", r=0.25, h=0.14, tilt=-35)
    g.prayer_beads("wood_dk")
    g.staff("R", wood="wood_dk", h=2.00, top="rings", top_sw="brass")
    g.sandals("straw_dk", "straw")
    g.greet = "Bow"


@recipe
def r_Kiyoko(g):     # sharp-eyed onmyoji: layered lavender kariginu, wide sleeves, tall black eboshi, fan of ofuda
    g.body("female", skin="skin_light", brow_sw="hair_black", iris="hair_brown", head=dict(brow=0.5, orbit=0.9))
    g.tunic("white_cloth", "cloth_shade", sleeve=0.63, flare=0.02, name="Under")
    g.tunic("lavender", sleeve=0.63, flare=0.05, offset=0.034, trim="lavender_dk", name="Kariginu")
    g.skirt("lavender_dk", z_top=1.10, z_hem=0.07, flare=1.40, fold=0.020)
    g.obi("lacquer", z=1.10, w=0.020)
    g.hair("long", "hair_black")
    g.eboshi("lacquer")
    g.ofuda_fan("R")
    g.shoes("lacquer")
    g.greet = "Bow"


@recipe
def r_Kurohane(g):   # tall crow-winged tengu: black-and-white yamabushi robes, pompom sash, tokin cap, red mask pushed
    g.body("male", skin="skin_tan", brow_sw="hair_black", iris="amber",       # up, a feather fan in a clawed hand
           head=dict(brow=1.6, orbit=1.3, nose=1.3, cheek=1.2), eye_r=0.0160)
    g.trousers("white_cloth", z_lo=0.30, baggy=0.02)
    g.tunic("white_cloth", "cloth_shade", sleeve=0.63, flare=0.03)
    g.collar_v("crow")
    g.skirt("crow", z_top=1.10, z_hem=0.50, flare=1.30, gap=30, hem="white_cloth", hem_h=0.03)
    g.obi("crow", z=1.10, w=0.030)
    g.pompoms("white_cloth")
    g.hair("wild", "crow", "crow_hi")
    g.tokin("lacquer")
    g.mask_up("tengu_red")
    g.wings("crow", "crow_hi")
    g.feather_fan("R")
    g.boots("lacquer", top=0.20)
    g.greet = "Bow"


# ---------------------------------------------------------------- Asphodel (Greek underworld)
@recipe
def r_Kallista(g):   # ageless priestess: pale silver peplos, black-and-teal meander border, grey gauze veil, kylix
    g.body("female", skin="ghost_skin", brow_sw="gauze", iris="teal_dk", head=dict(sz=0.96))
    g.tunic("silver", sleeve=0.30, trim="teal_dk")
    g.skirt("silver", z_hem=0.06, flare=1.36,
            rule=lambda c, n: ("teal_dk" if int((math.atan2(c.y, c.x) + math.pi) / 0.2) % 2 else "black")
            if c.z < 0.11 else cloth("silver")(c, n))
    g.overfold("silver", hem="teal_dk")
    g.belt("teal_dk", z=1.06, w=0.012)
    g.hair("long", "fur_white", "gauze")
    g.veil("gauze", "silver_dk", back_to=0.90)
    g.brooch("silver", x=0.0, z=1.47)
    g.cup("R", sw="silver", liquid="sea")
    g.sandals("silver_dk", "silver")
    g.greet = "Bow"


@recipe
def r_Ianthe(g):     # small translucent ghost girl: faded sky-blue child's chiton, grey cord, barefoot, asphodel crown,
    g.body("child_f", skin="ghost_skin", brow_sw="gauze", iris="ghost_blue_dk")   # tiny unlit clay lamp
    g.tunic("ghost_blue", sleeve=0.24)
    g.skirt("ghost_blue", z_hem=0.20, flare=1.24)
    g.belt("kimono_grey", z=1.08, w=0.008)
    g.hair("long", "fur_white", "gauze")
    g.flower_crown("asphodel", "leaf")
    g.oil_lamp("R", sw="clay", flame=None)
    g.greet = "Wave"


@recipe
def r_Charon(g):     # gaunt towering old ferryman: tattered charcoal hooded himation, scraggly white beard, coal eyes,
    g.body("elder", skin="charon_skin", brow_sw="hair_white", iris="ember",     # long black punting pole + lantern
           head=dict(sx=0.90, sz=1.06, cheek=1.8, hollow=2.2, temple=2.0, orbit=1.6, jaww=0.92))
    g.stoop = 0.6
    g.tunic("charcoal", sleeve=0.62, flare=0.03)
    g.skirt("charcoal", z_hem=0.05, flare=1.36, rule=lambda c, n: "charcoal_dk" if c.z < 0.10 else cloth("charcoal")(c, n))
    g.cape("charcoal", "charcoal_dk", hem_z=0.12, long=True, a0=-20, a1=200)
    g.hood("charcoal", "black", point=0.07, cowl=0.08)
    g.beard("scraggly", "hair_white", "hair_shade", skin="charon_skin")
    g.staff("R", wood="black", h=2.40, top="lantern", top_sw="bronze", r=0.018)
    g.greet = "Bow"


@recipe
def r_Doros(g):      # ghostly hoplite shade: dented bronze muscle cuirass, faded red chiton, Corinthian helm pushed back,
    g.body("male", skin="ghost_skin", brow_sw="gauze", iris="ghost_blue_dk",   # cracked round hoplon, pale
           head=dict(jaw=1.3, brow=1.2))
    g.tunic("faded_red", sleeve=0.25)
    g.skirt("faded_red", z_top=1.06, z_hem=0.58, flare=1.16)
    g.cuirass("bronze", "bronze_dk")
    g.pteruges("faded_red", "bronze_dk")
    g.greaves("bronze")
    g.hair("short", "gauze", "ghost_skin_dk")
    g.helmet("bronze", crest="faded_red", pushed=True)
    g.shield_arm("L", sw="bronze", rim="bronze_dk", r=0.36, boss="bronze_dk")
    g.sandals("silver_dk", "gauze")
    g.greet = "Wave"


@recipe
def r_Phaedra(g):    # stern temple-keeper shade: dark pomegranate peplos, gold border, black veil drawn back over braided
    g.body("female", skin="ghost_skin", brow_sw="gauze", iris="pomegranate_dk",   # pale hair, temple keys, pomegranate
           head=dict(brow=0.6, jaw=0.6))
    g.tunic("pomegranate", sleeve=0.30, trim="gold")
    g.skirt("pomegranate", z_hem=0.06, flare=1.34, hem="gold", hem_h=0.035)
    g.overfold("pomegranate", hem="gold")
    g.belt("gold", z=1.06, w=0.012)
    g.hair("braids", "fur_white", "gauze")
    g.veil("black", "charcoal_dk", back_to=1.00, open_top=0.40)
    g.keys_ring(side=1, sw="brass")
    g.sprig(side=-1)
    g.sandals()
    g.greet = "Bow"


@recipe
def r_SennuShade(g):  # Sennu as a fading shade: pale, his undyed robe wrapped in a borrowed grey himation, cold censer
    g.body("male", skin="ghost_skin", brow_sw="gauze", iris="ghost_blue_dk", head=dict(cheek=0.8, hollow=0.5))
    g.tunic("undyed", sleeve=0.58, flare=0.025)
    g.skirt("undyed", z_hem=0.06, flare=1.32)
    g.drape("kimono_grey", "kimono_grey_dk")
    g.belt("rope_dk", z=1.04, w=0.010)
    g.hair("shaven", "ghost_skin_dk")
    g.paint_face("ash", lambda c: c.z > 1.70 and abs(c.x) < 0.035 and c.y < -0.06)
    g.censer("R", sw="bronze_dk", smoke=None)
    g.sandals()
    g.greet = "Bow"


# ---------------------------------------------------------------- Olympus
@recipe
def r_Aglaia(g):     # serene hearth priestess: saffron chiton, red meander border, white himation, gold laurel, bronze lamp
    g.body("female", skin="skin_tan", brow_sw="hair_dkbrown", iris="hair_brown")
    g.tunic("saffron", sleeve=0.30, trim="red")
    g.skirt("saffron", z_hem=0.06, flare=1.34,
            rule=lambda c, n: ("red" if int((math.atan2(c.y, c.x) + math.pi) / 0.2) % 2 else "saffron_dk")
            if c.z < 0.11 else cloth("saffron")(c, n))
    g.drape("white_cloth", "cloth_shade")
    g.belt("red", z=1.06, w=0.010)
    g.hair("bun", "hair_dkbrown")
    g.laurel("gold")
    g.oil_lamp("R", sw="bronze", flame="ember")
    g.sandals()
    g.greet = "Bow"


@recipe
def r_Daedalus(g):   # wiry grey-bearded inventor: soot-stained leather apron, faded blue tunic, brass goggles on a bald head,
    g.body("elder", skin="skin_light", brow_sw="hair_shade", iris="iris_grey",   # belt of tools, bronze blueprints,
           head=dict(sx=0.95, cheek=1.4, hollow=1.4))                          # a wing frame on his back
    g.stoop = 0.4
    g.tunic("faded_blue", sleeve=0.30)
    g.skirt("faded_blue", z_top=1.06, z_hem=0.52, flare=1.16)
    g.apron("leather", rule=lambda c, n: "soot" if (c.z < 0.70 and int(c.x * 40) % 3 == 0) else "leather")
    g.belt("leather_dk", z=1.03, w=0.020)
    g.tool_belt()
    g.hair("fringe", "hair_white", "hair_shade")
    g.beard("full", "hair_white", "hair_shade")
    g.goggles("amber", "leather_dk")
    g.blueprints("L")
    g.wing_frame(side=1)
    g.sandals()


@recipe
def r_Kallias(g):    # cheerful sun-browned trader: sky-blue chlamys + silver owl brooch, cream tunic, petasos, knee-laced
    g.body("male", skin="skin_dark", brow_sw="hair_black", iris="hair_brown",   # sandals, satchel of amphorae
           head=dict(cheek=0.9))
    g.tunic("cream", "cloth_shade", sleeve=0.26)
    g.skirt("cream", "cloth_shade", z_top=1.06, z_hem=0.58, flare=1.16)
    g.belt("leather", z=1.04, w=0.016)
    g.cape("sky_cloak", "sky_cloak_dk", hem_z=0.62, a0=-10, a1=190)
    g.brooch("silver", x=-0.13)
    g.hair("short", "hair_black")
    bm, zb, lab = B.petasos_bm()
    ob = g.add(bm, "Petasos", "leather", "head", sharp=30)
    g.K.items[-1] = (ob, B._swatch_by_vertex(ob.data, lab), "head", False)
    g.sandals()
    g.leg_wraps("leather", zs=(0.14, 0.24, 0.34, 0.44))
    g.satchel("leather", "leather_dk", goods="clay")
    g.greet = "Wave"
    g.extra_idles = ["Idle_Beckon"]


# ---------------------------------------------------------------- Frostveil (Norse)
@recipe
def r_Ulfhild(g):    # tall scarred shieldmaiden jarl: ash-blonde braids, blue war paint across the eyes, wolf-pelt cloak,
    g.body("female", skin="skin_light", brow_sw="ash_blond", iris="woad",       # riveted mail, crimson tunic, painted
           head=dict(jaw=0.8, brow=0.7, sz=0.97))                               # shield on the back, bearded axe
    g.trousers("charcoal", z_lo=0.30)
    g.boots("pelt_dk", top=0.38, cuff="fur_grey")
    g.tunic("crimson", sleeve=0.55)
    g.cuirass("mail", "mail_dk", scales=True, belly=False)
    g.skirt("crimson", z_top=1.04, z_hem=0.56, flare=1.18)
    g.belt("leather_dk", z=1.03, w=0.024)
    g.cape("fur_grey", "fur_grey_dk", hem_z=0.40, a0=-25, a1=205)
    g.pelt("fur_grey", "fur_grey_dk", "charcoal")
    g.hair("braids_long", "ash_blond")
    g.paint_face("woad", lambda c: 1.655 < c.z < 1.69 and c.y < -0.06)
    g.paint_face("skin_light", lambda c: 1.60 < c.z < 1.70 and -0.07 < c.x < -0.05 and c.y < -0.07)
    g.shield_back("crimson", rim="iron", boss="iron", paint="cream")
    g.hip_axe(side=1)
    g.greet = "Wave"


@recipe
def r_Bragi(g):      # old skald: long white beard braided with silver rings, rune-carved harp, deep green cloak with white
    g.body("elder", skin="skin_light", brow_sw="hair_white", iris="iris_grey")  # fox fur over brown tunic, drinking
    g.stoop = 0.5                                                               # horn, ravens' feathers in his hood
    g.trousers("brown_dk", z_lo=0.30)
    g.boots("leather_dk", top=0.30)
    g.tunic("brown", sleeve=0.60)
    g.skirt("brown", z_top=1.04, z_hem=0.50, flare=1.16)
    g.belt("leather_dk", z=1.03, w=0.020)
    g.cape("deep_green", "deep_green_dk", hem_z=0.20, long=True, a0=-28, a1=208)
    g.mantle("fur_white", "fur_grey", hem_z=1.32, a0=-40, a1=220, name="FoxFur", scallop=0.015)
    g.hood("deep_green", "deep_green_dk", point=0.04)
    g.hair("long", "hair_white", "hair_shade")
    g.beard("long", "hair_white", "hair_shade")
    g.beard_rings("silver")

    def feathers(P):
        for k in range(3):
            c = B.HEAD_C + V((0.12, 0.05 + 0.02 * k, 0.06 + 0.03 * k))
            P.box(c, Matrix.Rotation(R(-25 - 10 * k), 3, 'Y'), 0.022, 0.006, 0.15, "crow")
    g._head_parts("Feathers", feathers)
    g.horn_cup(side=-1)
    g.harp("L")
    g.greet = "Bow"


@recipe
def r_Sigrun(g):     # stout red-cheeked trader woman: copper braids under a white fur hat, layered furs, blue apron dress,
    g.body("stout_f", skin="skin_light", brow_sw="copper_hair", iris="woad",    # bronze turtle brooches + amber beads,
           head=dict(cheek=1.3, full=1.3))                                      # sledge-pack of pelts, axes, fish
    g.boots("pelt_dk", top=0.30, cuff="fur_white")
    g.tunic("cream", "cloth_shade", sleeve=0.60)
    g.skirt("wool_blue", z_top=1.10, z_hem=0.08, flare=1.30)
    g.overfold("wool_blue", hem="cream", z_lo=1.00)
    g.pelt("pelt", "pelt_dk", "brown_dk", hem_z=1.22)
    for x in (-0.08, 0.08):
        g.brooch("bronze", x=x, z=1.40)
    g.necklace("amber", z_front=1.30, bead=0.010, n=18)
    g.hair("braids", "copper_hair")
    g.fur_hat("fur_white", top="wool_blue")
    g.paint_face("blush", lambda c: 1.58 < c.z < 1.62 and 0.035 < abs(c.x) < 0.075 and c.y < -0.07)
    g.backpack("pelt", extra="axes_fish")
    g.extra_idles = ["Idle_Beckon"]
    g.greet = "Wave"


# ---------------------------------------------------------------- late additions (Outskirts, Labyrinth, Gehenna, Pandemonium)
@recipe
def r_Paneb(g):      # broad caravan master: grey-streaked beard, sun-faded ochre kaftan over a leather jerkin, striped
    g.body("male", skin="skin_dark", brow_sw="hair_shade", iris="hair_brown",   # red-and-sand headcloth, compass on a
           head=dict(jaw=1.25, cheek=1.2, brow=1.2))                            # cord, long caravan staff
    g.tunic("ochre_faded", "ochre_faded_dk", sleeve=0.58, flare=0.02)
    g.skirt("ochre_faded", "ochre_faded_dk", z_hem=0.10, flare=1.30)
    g.cuirass("leather", "leather_dk", belly=False)
    g.belt("leather_dk", z=1.04, w=0.026, knot="kilt_red")
    g.cloth_cap("sand", "kilt_red", tails=True)
    g.beard("full", "hair_shade", "hair_black")
    g.necklace("leather_dk", pendant="brass", z_front=1.26, bead=0.006, n=16)
    g.staff("R", wood="wood_dk", h=2.15, top="crook", top_sw="wood_dk")
    g.sandals()
    g.greet = "Wave"


@recipe
def r_Hetepi(g):     # wiry tomb-robber guide: patched dusty-green tunic, dark sash, black headscarf, rope coil over the
    g.body("female", skin="skin_tan", brow_sw="hair_black", iris="hair_brown",  # shoulder, a crowbar in her belt
           head=dict(cheek=0.8, hollow=0.8, brow=0.6))
    g.trousers("sand_dk", z_lo=0.30)
    g.tunic("dusty_green", "dusty_green_dk", sleeve=0.40,
            rule=lambda c, n: "sand" if (0.70 < c.z < 0.80 and c.x > 0.05) or (1.25 < c.z < 1.32 and c.x < -0.06)
            else cloth("dusty_green", "dusty_green_dk")(c, n))
    g.skirt("dusty_green", "dusty_green_dk", z_top=1.06, z_hem=0.62, flare=1.12)
    g.sash("charcoal", from_left=False)
    g.belt("charcoal", z=1.04, w=0.030)
    g.cloth_cap("black", "charcoal", tails=True, big=0.95)
    g.satchel("rope_dk", "rope_dk", side=1)

    def crowbar(P):
        P.tube([V((-0.20, 0.07, 1.14)), V((-0.21, 0.08, 0.80)), V((-0.18, 0.05, 0.74))], 0.009, "iron")
    g._head_parts("Crowbar", crowbar, weights="hips")
    g.sandals()
    g.greet = "Wave"
    g.extra_idles = ["Idle_ArmsCrossed"]


@recipe
def r_Deukalion(g):  # lean young Minoan prince: long black curls in a blue fillet, bare chest, crimson kilt with a gold-and-
    g.body("male", skin="skin_tan", brow_sw="hair_black", iris="hair_brown",    # blue spiral border, bull-horned helm
           head=dict(jaw=0.95, cheek=0.85))                                     # under one arm, labrys at the belt
    g.skirt("minoan_red", "minoan_red_dk", z_top=1.06, z_hem=0.62, flare=1.14,
            rule=lambda c, n: ("gold" if int((math.atan2(c.y, c.x) + math.pi) / 0.25) % 2 else "minoan_blue")
            if c.z < 0.69 else cloth("minoan_red", "minoan_red_dk")(c, n))
    g.belt("gold", z=1.05, w=0.030, bulge=0.010)
    g.hair("long", "hair_black")
    g.band_head("minoan_blue", z=0.050, w=0.012)
    g.necklace("gold", pendant="minoan_blue", z_front=1.36)
    g.bracers("gold")
    g.hip_axe(side=1, head="bronze")

    def helm(P):              # the bull-horned helm hung at the left hip: a bronze dome, two horns
        c = V((0.25, -0.02, 0.90))
        P.ball(c, 0.10, "bronze", scale=(0.85, 1.0, 0.9))
        P.cyl(c + V((0, 0, -0.07)), c + V((0, 0, -0.10)), 0.095, 0.10, "bronze_dk", segs=10)
        for s_ in (-1, 1):
            P.tube([c + V((0.02, s_ * 0.08, 0.04)), c + V((0.03, s_ * 0.16, 0.10)), c + V((0.03, s_ * 0.15, 0.19))],
                   0.011, "horn")
    g._head_parts("Helm", helm, weights="hips")
    g.sandals("leather_dk", "shell")
    g.greet = "Bow"


@recipe
def r_Akakallis(g):  # tall grave Minoan priestess: flounced tiered skirt in saffron and sea blue, tight bodice, a snake
    g.body("female", skin="skin_tan", brow_sw="hair_black", iris="hair_brown",  # on each forearm, hair piled under a
           head=dict(sz=0.98, brow=0.8, jaw=0.8))                               # gold horned diadem, smoking censer
    g.tunic("minoan_blue", "minoan_blue_dk", sleeve=0.18, trim="gold", vneck=0.05)
    g.skirt("saffron", "saffron_dk", z_hem=0.04, flare=1.44,
            rule=lambda c, n: ("minoan_blue" if int(c.z / 0.16) % 2 else "saffron")
            if c.z < 1.0 else cloth("saffron", "saffron_dk")(c, n))
    g.belt("gold", z=1.08, w=0.040, bulge=0.012)
    g.hair("updo", "hair_black")
    g.circlet("gold", disc="gold")
    g.horns("gold", curl=0.6)
    for side in ("R", "L"):
        bones = g.rig.data.bones
        a0 = g.rig.matrix_world @ bones[B.MX + SIDE[side] + "ForeArm"].head_local
        a1 = g.rig.matrix_world @ bones[B.MX + SIDE[side] + "Hand"].head_local

        def snake(P, a0=a0, a1=a1):           # a coil round the bare forearm (rest pose), the head at the wrist
            ax = (a1 - a0).normalized()
            u = ax.orthogonal().normalized()
            w = ax.cross(u)
            pts = []
            for k in range(15):
                t = 0.25 + 0.65 * k / 14
                ang = k * 0.95
                pts.append(a0.lerp(a1, t) + (u * math.cos(ang) + w * math.sin(ang)) * 0.040)
            P.tube(pts, 0.008, "snake")
            P.ball(pts[-1] + ax * 0.02, 0.014, "snake", scale=(1.3, 1.0, 0.8))
        g._head_parts("Snake" + side, snake, weights=lambda p, b=SIDE[side] + "ForeArm": {b: 1.0})
    g.censer("R", sw="bronze", smoke="ash_grey")
    g.greet = "Bow"


@recipe
def r_Myrtilos(g):   # round sun-darkened harbour trader: curly grey beard, gold earring, striped blue-and-white sailor's
    g.body("stout", skin="skin_dark", brow_sw="hair_shade", iris="hair_brown",  # tunic, salt-faded red cloak, sea-cap,
           head=dict(cheek=1.3, full=1.2))                                      # net bag of amphorae over the shoulder
    g.tunic("white_cloth", "cloth_shade", sleeve=0.30,
            rule=lambda c, n: "sailor_blue" if int(c.z / 0.05) % 2 else cloth("white_cloth")(c, n))
    g.skirt("white_cloth", "cloth_shade", z_top=1.06, z_hem=0.58, flare=1.18,
            rule=lambda c, n: "sailor_blue" if int(c.z / 0.05) % 2 else cloth("white_cloth")(c, n))
    g.belt("leather", z=1.06, w=0.020)
    g.cape("faded_red", "faded_red_dk", hem_z=0.50, a0=-15, a1=195)
    g.beard("full", "hair_shade", "hair_white")
    g.hair("short", "hair_shade")
    g.cap("sailor_blue", big=1.0)
    g._head_parts("Earring", lambda P: P.ball(B.HEAD_C + V((-0.085, 0.0, -0.05)), 0.011, "gold"))
    g.satchel("rope_dk", "rope_dk", goods="clay")
    g.sandals()
    g.greet = "Wave"
    g.extra_idles = ["Idle_Beckon"]


@recipe
def r_Virgil(g):     # shade of a Roman poet: gaunt, laurel on grey cropped hair, ash-white toga with a faded purple
    g.body("elder", skin="ghost_skin", brow_sw="gauze", iris="ghost_blue_dk",  # border over a tunic, scroll case on
           head=dict(cheek=1.4, hollow=1.6, sx=0.94))                          # a strap, a reed pen behind one ear
    g.stoop = 0.3
    g.tunic("toga", "toga_dk", sleeve=0.30)
    g.skirt("toga", "toga_dk", z_hem=0.06, flare=1.30)
    g.drape("toga", "toga_dk")
    g.sash("purple_faded", from_left=True, w=0.022)
    g.hair("cropped", "kimono_grey", "gauze")
    g.laurel("gold")
    g.reed_pen()
    g.satchel("leather_dk", "leather_dk", side=1)
    g.scroll("L", sw="paper", ends="wood_dk")
    g.sandals()
    g.greet = "Bow"


@recipe
def r_Abaddona(g):   # tall fallen angel: soot-dark skin, long silver hair, scorched black wings with ember edges, torn
    g.body("female", skin="cinder_skin", brow_sw="silver", iris="ember",       # grey sackcloth robe bound with a brass
           head=dict(sz=0.98, cheek=1.1, hollow=0.8))                          # chain, a cracked gold halo pendant
    g.tunic("sackcloth", "sackcloth_dk", sleeve=0.58, flare=0.03)
    g.skirt("sackcloth", "sackcloth_dk", z_hem=0.05, flare=1.36,
            rule=lambda c, n: "sackcloth_dk" if c.z < 0.10 or (c.z < 0.20 and int(c.x * 30) % 2) else
            cloth("sackcloth", "sackcloth_dk")(c, n))
    g.belt("brass", z=1.04, w=0.014, bulge=0.004)
    g.hair("long", "silver", "silver_dk")
    g.necklace("brass_dk", pendant="gold", z_front=1.30, bead=0.006, n=14)
    g.wings("obsidian", "ember", span=1.15)
    g.greet = "Bow"


@recipe
def r_Gorrim(g):     # short pot-bellied imp: red skin, curling black ram's horns, too many teeth, gaudy orange-and-gold
    g.body("stout", skin="imp_red", brow_sw="black", iris="sulfur",            # brocade waistcoat, brass monocle,
           head=dict(cheek=1.3, full=1.2, brow=1.5, jaw=1.2))                   # jangling purses, overstuffed pack
    g.scale = 0.78
    g.trousers("obsidian", z_lo=0.30, baggy=0.02)
    g.tunic("brocade", "brocade_dk", sleeve=0.10, trim="gold", vneck=0.06, offset=0.022)
    g.belt("leather_dk", z=1.02, w=0.024)
    for k, x in enumerate((-0.16, -0.08, 0.08, 0.16)):
        g.belt_pouch("leather" if k % 2 else "brass", side=1 if x > 0 else -1, z=0.96, r=0.036, name=f"Purse{k}")
    g.horns("obsidian", curl=1.4)
    g.hair("bald", "black")
    g._head_parts("Monocle", lambda P: P.cyl(B.HEAD_C + V((-0.035, -0.095, 0.0)), B.HEAD_C + V((-0.035, -0.105, 0.0)),
                                             0.024, 0.024, "brass", segs=10))
    g.paint_face("white_cloth", lambda c: 1.565 < c.z < 1.58 and abs(c.x) < 0.04 and c.y < -0.07)
    g.backpack("brocade_dk", extra=None)
    g.boots("obsidian", top=0.20)
    g.greet = "Cheer"
    g.extra_idles = ["Idle_Beckon"]


@recipe
def r_Beatrice(g):   # calm Florentine woman glowing from within: flowing pale rose and gold-white gown, deep green mantle,
    g.body("female", skin="skin_light", brow_sw="auburn", iris="deep_green",   # white olive crown on loose auburn hair,
           head=dict(jaw=0.8, cheek=0.9))                                       # a small flame cupped in her hands
    g.tunic("rose", "rose_dk", sleeve=0.60, flare=0.03, trim="olive_white")
    g.skirt("rose", "rose_dk", z_hem=0.04, flare=1.42, hem="olive_white", hem_h=0.05)
    g.belt("gold", z=1.12, w=0.012)
    g.cape("deep_green", "deep_green_dk", hem_z=0.10, long=True, a0=-18, a1=198)
    g.hair("long", "auburn")
    g.flower_crown("olive_white", "leaf")
    g.oil_lamp("R", sw="gold", flame="ember")
    g.greet = "Bow"


@recipe
def r_Cassiel(g):    # tall gaunt angel of tears: storm-grey silk robe banded with tarnished silver, drooping ash wings,
    g.body("male", skin="skin_deep", brow_sw="hair_white", iris="tear",        # silver tear-tracks, hood over white
           head=dict(sz=1.02, cheek=1.3, hollow=1.3, sx=0.95))                 # hair, a crystal censer of tears
    g.stoop = 0.25
    g.tunic("storm", "storm_dk", sleeve=0.62, flare=0.03)
    g.skirt("storm", "storm_dk", z_hem=0.04, flare=1.36,
            rule=lambda c, n: "silver_dk" if 0.30 < c.z < 0.34 or c.z < 0.08 else cloth("storm", "storm_dk")(c, n))
    g.belt("silver_dk", z=1.05, w=0.014)
    g.hair("cropped", "hair_white")
    g.hood("storm", "storm_dk", point=0.03)
    g.paint_face("tear", lambda c: 1.575 < c.z < 1.62 and 0.030 < abs(c.x) < 0.037 and c.y < -0.075)
    g.wings("ash_grey", "ash_grey_dk", span=1.05)
    g.censer("R", sw="tear", smoke="gauze")
    g.greet = "Bow"


@recipe
def r_Mephisto(g):   # lean dapper devil: ash-red skin, small swept horns, waxed black goatee, crimson doublet slashed with
    g.body("male", skin="devil_skin", brow_sw="black", iris="sulfur",          # black, short velvet cape, feathered
           head=dict(jaw=0.9, cheek=1.1, brow=1.3, sx=0.95))                   # black cap, lace cuffs, a long contract
    g.trousers("obsidian", z_lo=0.30)
    g.boots("obsidian", top=0.40)
    g.tunic("crimson", "crimson_dk", sleeve=0.58, trim="white_cloth",
            rule=lambda c, n: "obsidian" if 1.0 < c.z < 1.45 and int((c.x + 0.3) / 0.05) % 3 == 0
            else cloth("crimson", "crimson_dk")(c, n))
    g.skirt("crimson", "crimson_dk", z_top=1.04, z_hem=0.82, flare=1.10)
    g.belt("obsidian", z=1.04, w=0.020)
    g.cape("velvet", "obsidian", hem_z=0.86, a0=-5, a1=185)
    g.hair("swept", "black")
    g.beard("short", "black", "obsidian")
    g.horns("horn_dk", curl=0.5)
    g.cap("obsidian", big=1.0)

    def plume(P):
        P.box(B.HEAD_C + V((0.10, 0.05, 0.13)), Matrix.Rotation(R(-35), 3, 'Y'), 0.030, 0.008, 0.20, "crimson")
    g._head_parts("Plume", plume)
    g.scroll("R", sw="paper", ends="crimson", seal="crimson")
    g.greet = "Bow"
    g.extra_idles = ["Idle_Beckon"]


# ---------------------------------------------------------------- generic (new NPCs: built from the Look text)
CULTURE = {
    "Outskirts": dict(skin="skin_tan", cloth=("linen", "kaftan", "teal_dress", "sand", "kilt_red"), trim="gold",
                      hair="hair_black", feet="sandals"),
    "Yomi": dict(skin="skin_light", cloth=("indigo", "kimono_grey", "sky", "vermilion", "navy"), trim="white_cloth",
                 hair="hair_black", feet="sandals"),
    "Asphodel": dict(skin="ghost_skin", cloth=("silver", "gauze", "ghost_blue", "pomegranate", "charcoal"),
                     trim="teal_dk", hair="fur_white", feet="sandals"),
    "Olympus": dict(skin="skin_tan", cloth=("saffron", "white_cloth", "sky_cloak", "cream", "red"), trim="gold",
                    hair="hair_dkbrown", feet="sandals"),
    "Frostveil": dict(skin="skin_light", cloth=("wool_blue", "crimson", "deep_green", "brown", "fur_grey"),
                      trim="fur_white", hair="ash_blond", feet="boots"),
    "Labyrinth": dict(skin="skin_tan", cloth=("minoan_red", "minoan_blue", "saffron", "sea", "white_cloth"),
                      trim="gold", hair="hair_black", feet="sandals"),
    "Gehenna": dict(skin="cinder_skin", cloth=("hell_red", "obsidian", "ash_grey", "brass", "sin_purple"),
                    trim="brass", hair="hair_black", feet="boots"),
    "Pandemonium": dict(skin="cinder_skin", cloth=("sin_purple", "hell_red", "obsidian", "crimson", "ash_grey"),
                        trim="gold", hair="hair_black", feet="boots"),
}
COLOUR_WORDS = [
    ("vermilion", "vermilion"), ("scarlet", "vermilion"), ("crimson", "crimson"), ("blood", "hell_red"),
    ("red", "minoan_red"), ("saffron", "saffron"), ("yellow", "saffron"), ("gold", "saffron"), ("ochre", "ochre"),
    ("orange", "amber"), ("brown", "brown"), ("tan", "sand"), ("sand", "sand"), ("white", "white_cloth"),
    ("cream", "cream"), ("ivory", "cream"), ("linen", "linen"), ("silver", "silver"), ("grey", "kimono_grey"),
    ("gray", "kimono_grey"), ("ash", "ash_grey"), ("charcoal", "charcoal"), ("black", "obsidian"),
    ("obsidian", "obsidian"), ("purple", "sin_purple"), ("violet", "sin_purple"), ("lavender", "lavender"),
    ("indigo", "indigo"), ("navy", "navy"), ("sky", "sky"), ("azure", "minoan_blue"), ("blue", "minoan_blue"),
    ("teal", "sea"), ("sea-green", "sea"), ("turquoise", "turquoise"), ("green", "deep_green"),
    ("olive", "deep_green"), ("bronze", "bronze"), ("brass", "brass"), ("copper", "bronze"),
]
SKIN_WORDS = [("pale", "ghost_skin"), ("ghost", "ghost_skin"), ("translucent", "ghost_skin"), ("ashen", "cinder_skin"),
              ("red-skinned", "demon_skin"), ("crimson-skinned", "demon_skin"), ("demon", "demon_skin"),
              ("sun-browned", "skin_dark"), ("dark-skinned", "skin_deep"), ("bronzed", "skin_tan")]


def _words_colour(text, default):
    t = text.lower()
    best = None
    for w, sw in COLOUR_WORDS:
        k = t.find(w)
        if k >= 0 and (best is None or k < best[0]):
            best = (k, sw)
    return best[1] if best else default


def r_generic(g):
    """Any NPC without a hand-made recipe (new zones): read the costume off the Look text, culture by zone."""
    npc = g.npc
    look = (npc.get("Look") or "").lower()
    cul = CULTURE.get(npc.get("Zone"), CULTURE["Olympus"])
    female = (npc.get("Gender") or "male") == "female"
    kind = "female" if female else "male"
    if any(w in look for w in ("child", " girl", " boy", "little", "small girl", "small boy")):
        kind = "child_f" if female else "child"
    elif any(w in look for w in ("old ", "elderly", "aged", "ancient", "crone", "grey-bearded", "white-bearded")):
        kind = "elder_f" if female else "elder"
    elif any(w in look for w in ("stout", "portly", "round", "heavy", "burly", "fat ")):
        kind = "stout_f" if female else "stout"
    skin = cul["skin"]
    for w, sw in SKIN_WORDS:
        if w in look:
            skin = sw
            break
    g.body(kind, skin=skin, brow_sw=cul["hair"] if cul["hair"] != "fur_white" else "gauze", iris="hair_brown")
    main = _words_colour(look, cul["cloth"][abs(hash(npc["Id"])) % len(cul["cloth"])])
    trim = cul["trim"]
    for w in ("gold", "silver", "bronze", "brass"):
        if w + " trim" in look or w + "-trimmed" in look or w + " border" in look or w + " hem" in look:
            trim = {"gold": "gold", "silver": "silver", "bronze": "bronze", "brass": "brass"}[w]
    armoured = any(w in look for w in ("armour", "armor", "cuirass", "mail", "breastplate", "plate"))
    long_robe = any(w in look for w in ("robe", "gown", "dress", "peplos", "chiton", "kimono", "kaftan", "skirt"))
    if kind.startswith("child"):
        long_robe = long_robe and "dress" in look
    if armoured:
        g.trousers("charcoal" if main != "charcoal" else "obsidian")
        g.boots("leather_dk", top=0.36)
        g.tunic(main, sleeve=0.30)
        g.cuirass("bronze" if "bronze" in look else ("mail" if "mail" in look else "iron"), scales="scale" in look)
        g.skirt(main, z_top=1.04, z_hem=0.58, flare=1.16)
        g.belt("leather_dk", z=1.03, w=0.022)
    elif long_robe:
        g.tunic(main, sleeve=0.58 if "sleeve" not in look else 0.62, flare=0.02, trim=trim)
        g.skirt(main, z_hem=0.07, flare=1.32, hem=trim)
        g.belt(trim, z=1.05, w=0.014)
        g.sandals() if cul["feet"] == "sandals" else g.shoes("leather_dk")
    else:
        g.trousers(dk(main) if dk(main) != main else "charcoal")
        g.tunic(main, sleeve=0.30)
        g.skirt(main, z_top=1.06, z_hem=0.60, flare=1.16)
        g.belt("leather_dk", z=1.04, w=0.018)
        g.boots("leather_dk") if cul["feet"] == "boots" else g.sandals()
    if any(w in look for w in ("cloak", "cape", "mantle", "himation")):
        g.cape(dk(main) if dk(main) != main else "charcoal", hem_z=0.30, long=True)
    if "shawl" in look or "fur" in look or "pelt" in look:
        g.pelt("fur_grey" if "fur" in look or "pelt" in look else main)
    if "apron" in look:
        g.apron("leather")
    # head
    hood = "hood" in look
    hair_sw = cul["hair"]
    for w, sw in (("white hair", "hair_white"), ("silver hair", "hair_white"), ("grey hair", "hair_shade"),
                  ("blonde", "ash_blond"), ("golden hair", "hair_blond"), ("red hair", "copper_hair"),
                  ("copper", "copper_hair"), ("black hair", "hair_black"), ("brown hair", "hair_brown"),
                  ("auburn", "hair_auburn")):
        if w in look:
            hair_sw = sw
            break
    if "bald" in look or "shaven" in look:
        g.hair("fringe" if kind.startswith("elder") else "shaven", hair_sw if "bald" in look else "skin_dark")
    elif "braid" in look:
        g.hair("braids" if female else "braid_back", hair_sw)
    elif female or "long hair" in look:
        g.hair("long" if not kind.startswith("child") else "bob", hair_sw)
    else:
        g.hair("short", hair_sw)
    if not female and not kind.startswith("child"):
        if "beard" in look:
            g.beard("long" if any(w in look for w in ("long beard", "long white", "flowing beard")) else "full",
                    "hair_white" if ("white" in look or kind == "elder") else hair_sw)
        elif kind == "elder":
            g.beard("short", "hair_white")
    if hood:
        g.hood(dk(main) if dk(main) != main else main)
    elif "veil" in look:
        g.veil("gauze")
    elif "helm" in look:
        g.helmet("bronze" if "bronze" in look else "iron", crest="hell_red" if "crest" in look else "red",
                 plume="crest" in look or "plume" in look)
    elif "turban" in look:
        g.turban("cream")
    elif "hat" in look:
        g.straw_hat("straw" if "straw" in look else "leather")
    elif any(w in look for w in ("circlet", "diadem", "crown", "tiara")):
        g.circlet("gold")
    elif "headband" in look or "fillet" in look:
        g.band_head(trim)
    if "horn" in look and ("demon" in look or "horned" in look or npc.get("Zone") in ("Gehenna", "Pandemonium")):
        g.horns("horn")
    if "wing" in look:
        g.wings("crow" if "black" in look or "crow" in look else "white_cloth",
                "crow_hi" if "black" in look or "crow" in look else "cream")
    # what the hands hold (first match per hand)
    right = [("spear", lambda: g.staff("R", top="spear", h=2.15)), ("trident", lambda: g.staff("R", top="spear", h=2.1)),
             ("staff", lambda: g.staff("R")), ("pole", lambda: g.staff("R", h=2.3)), ("lantern", lambda: g.lantern("R")),
             ("torch", lambda: g.lantern("R", light="ember")), ("scroll", lambda: g.scroll("R")),
             ("tablet", lambda: g.scroll("R", sw="clay")), ("censer", lambda: g.censer("R")),
             ("lamp", lambda: g.oil_lamp("R")), ("cup", lambda: g.cup("R")), ("goblet", lambda: g.cup("R", wide=False)),
             ("chalice", lambda: g.cup("R", sw="gold", wide=False)), ("fan", lambda: g.feather_fan("R")),
             ("ledger", lambda: g.scroll("R", sw="leather")), ("book", lambda: g.scroll("R", sw="leather"))]
    for w, fn in right:
        if w in look:
            fn()
            break
    if "shield" in look:
        g.shield_arm("L", sw=main if main not in ("white_cloth",) else "bronze", rim=trim if trim != "white_cloth" else "bronze")
    elif "keys" in look:
        g.keys_ring(side=1)
    if any(w in look for w in ("sword", "blade", "katana", "dagger")) and not g.held["R"]:
        g.hip_sword(side=1, sheath="leather_dk", hilt="leather", length=0.62)
    elif "axe" in look:
        g.hip_axe(side=1)
    if "pouch" in look or "purse" in look:
        g.belt_pouch("leather", side=-1)
    if any(w in look for w in ("pack", "satchel", "bag")):
        g.satchel("leather")
    if any(w in look for w in ("necklace", "beads", "amulet", "pendant")):
        g.necklace("gold" if "gold" in look else "amber", pendant=trim)
    if npc.get("Zone") == "Yomi":
        g.greet = "Bow"


# ====================================================================== clips
def build_idle_npc(rig, stoop=0.0, frames=120):
    """The vendor Idle (build.py build_idle) + an elder's stoop on the spine / neck (head brought back level)."""
    act = B.build_idle(rig, frames)
    if stoop <= 0:
        return act
    add = {"Spine1": R(6 * stoop), "Spine2": R(9 * stoop), "Neck": R(6 * stoop), "Head": R(-16 * stoop),
           "Spine": R(3 * stoop)}
    for fc in _fcurves(act):
        for n, a in add.items():
            if fc.data_path == 'pose.bones["%s"].rotation_euler' % (MX + n) and fc.array_index == 0:
                for kp in fc.keyframe_points:
                    kp.co.y += a
                    kp.handle_left.y += a
                    kp.handle_right.y += a
    return act


def _fcurves(act):
    import acts_straton as AS
    return AS.fcurves_of(act)


class NpcSolver:
    """idles.Solver plus a pointing index finger."""

    def __init__(self, rig, base):
        import idles
        self.inner = idles.Solver(rig, base)
        self.rig = rig
        self.pb = self.inner.pb
        self.base = self.inner.base

    def reset(self):
        self.inner.reset()

    def pose(self, spec):
        out = self.inner.pose(spec)
        side = spec.get("index")
        if side:
            for k in (1, 2, 3):
                out[MX + side + "HandIndex" + str(k)] = Euler((0, 0, 0), 'XYZ')
        return out


def mirror_spec(spec):
    """Right <-> left: arm targets and hand / pole / palm vectors mirrored in x, spine yaw / roll negated."""
    out = {}
    for k, v in spec.items():
        if k == "rot":
            r = {}
            for n, (x, y, z) in v.items():
                n2 = n.replace("Left", "#").replace("Right", "Left").replace("#", "Right")
                r[n2] = (x, -y, -z)
            out["rot"] = r
        elif k == "arm":
            a = {}
            for side, d in v.items():
                s2 = "Left" if side == "Right" else "Right"
                a[s2] = {kk: V((vv.x * -1, vv.y, vv.z)) for kk, vv in d.items()}
            out["arm"] = a
        elif k in ("fingers", "thumb"):
            out[k] = {("Left" if s == "Right" else "Right"): c for s, c in v.items()}
        elif k == "index":
            out[k] = "Left" if v == "Right" else "Right"
        elif k == "hips":
            out[k] = (-v[0], v[1], v[2])
        else:
            out[k] = v
    return out


def gesture_clips(rig, base, held, kind):
    """Talk, Wave, Bow, Cheer, Point for this NPC (the free hand gestures; a full hand keeps its prop still)."""
    import idles
    S = NpcSolver(rig, base)
    acts = []
    free = "Right" if not held["R"] else ("Left" if not held["L"] else None)
    flip = (lambda s: mirror_spec(s)) if free == "Left" else (lambda s: s)
    child = kind.startswith("child")

    # ---- Talk: beats with the free hand (palm up, turn, palm up), head nods; both hands full: nods and shrugs
    def talk_arm(w, h, p, curl=(10, 12, 8)):
        return {"arm": {"Right": dict(wrist=w, pole=V((-0.8, 0.4, -1.0)), hand=h, palm=p)}, "fingers": {"Right": curl},
                "thumb": {"Right": 8}}

    def merge(a, b):
        out = dict(a)
        for k, v in b.items():
            if k in out and isinstance(v, dict):
                out[k] = {**out[k], **v}
            else:
                out[k] = v
        return out

    A = {"rot": {"Head": (4, -5, 3), "Neck": (2, -2, 0), "Spine2": (1, -3, 0)}}
    Bp = {"rot": {"Head": (-2, 4, -2), "Neck": (0, 2, 0), "Spine2": (0, 2, 0)}}
    if free:
        A1 = merge(A, talk_arm(V((-0.20, -0.29, 1.10)), V((0.1, -1.0, 0.15)), V((0.0, 0.1, 1.0))))
        B1 = merge(Bp, talk_arm(V((-0.25, -0.27, 1.17)), V((-0.3, -1.0, 0.3)), V((-0.4, 0.0, 1.0)), (16, 20, 12)))
        A2 = merge(A, talk_arm(V((-0.17, -0.31, 1.13)), V((0.2, -1.0, 0.2)), V((0.1, 0.0, 1.0)), (6, 8, 5)))
        A1, B1, A2 = flip(A1), flip(B1), flip(A2)
    else:
        A1 = merge(A, {"rot": {"LeftShoulder": (-5, 0, 0), "RightShoulder": (-5, 0, 0)}})
        B1, A2 = Bp, A
    acts.append(idles.bake(S, "Talk", 150, [(0, {}), (14, A1), (32, B1), (50, A2), (70, B1), (90, A1), (108, B1),
                                           (128, {})]))

    # ---- Wave (free hand high, three waves)
    def wave(k):
        return {"rot": {"Head": (2, -6, 4), "Spine2": (0, -3, 2), "RightShoulder": (0, 0, -6)},
                "arm": {"Right": dict(wrist=V((-0.36, -0.10, 1.74)), pole=V((-1.0, 0.2, -0.8)),
                                      hand=V((0.35 * k, -0.15, 1.0)), palm=V((0.0, -1.0, 0.0)))},
                "fingers": {"Right": (4, 4, 2)}, "thumb": {"Right": 0}}
    if free:
        keys = [(0, {}), (12, flip({"rot": {"RightShoulder": (0, 0, -4)},
                                    "arm": {"Right": dict(wrist=V((-0.30, -0.12, 1.45)), pole=V((-1, 0.2, -0.8)),
                                                          hand=V((0.1, -0.3, 1.0)), palm=V((0, -1, 0)))}})),
                (22, flip(wave(1))), (31, flip(wave(-1))), (40, flip(wave(1))), (49, flip(wave(-1))), (58, flip(wave(0.6))),
                (76, {})]
        acts.append(idles.bake(S, "Wave", 90, keys))

    # ---- Bow (hands to the thighs when free)
    deep = 1.0 if not child else 0.7

    def bow(k):
        sp = {"rot": {"Spine": (9 * k * deep, 0, 0), "Spine1": (10 * k * deep, 0, 0), "Spine2": (8 * k * deep, 0, 0),
                      "Neck": (4 * k, 0, 0), "Head": (9 * k, 0, 0)}, "hips": (0, 0, 0.035 * k)}
        arms = {}
        fing = {}
        for side, s, h in (("Right", -1, "R"), ("Left", 1, "L")):
            if not held[h]:
                arms[side] = dict(wrist=V((s * 0.10, -0.15 - 0.05 * k, 0.86 + 0.02 * (1 - k))), pole=V((s * 0.5, 0.6, 0)),
                                  hand=V((0, -0.25, -1.0)), palm=V((0, 1, 0)))
                fing[side] = (8, 10, 6)
        if arms:
            sp["arm"] = arms
            sp["fingers"] = fing
        return sp
    acts.append(idles.bake(S, "Bow", 100, [(0, {}), (14, bow(0.5)), (28, bow(1.0)), (54, bow(1.0)), (72, bow(0.3)),
                                          (86, {})]))

    # ---- Cheer: both arms up (fists), a little dip first
    fist = (78, 96, 72)

    def cheer(k, shake=0.0):
        arms, fing = {}, {}
        for side, s, h in (("Right", -1, "R"), ("Left", 1, "L")):
            arms[side] = dict(wrist=V((s * (0.27 + shake * 0.03), -0.04, 1.86 + 0.02 * k)), pole=V((s * 1.0, 0.3, -0.3)),
                              hand=V((s * 0.15, 0.0, 1.0)), palm=V((-s * 1.0, 0.0, 0.0)))
            if not held[h]:
                fing[side] = fist
        return {"rot": {"Head": (-6, 0, 0), "Spine2": (-3, 0, 0)}, "arm": arms, "fingers": fing}
    acts.append(idles.bake(S, "Cheer", 90, [(0, {}), (10, {"hips": (0, -0.025, 0), "rot": {"Spine": (3, 0, 0)}}),
                                            (22, cheer(1)), (32, cheer(0, 1)), (42, cheer(1)), (52, cheer(0, -1)),
                                            (72, {})]))

    # ---- Point: the free arm out toward the front right, index straight
    if free:
        pt = {"rot": {"Head": (0, -10, 0), "Spine2": (0, -6, 0), "RightShoulder": (0, 0, -4)},
              "arm": {"Right": dict(wrist=V((-0.36, -0.42, 1.42)), pole=V((-0.6, 0.6, -0.8)), hand=V((-0.35, -1.0, 0.05)),
                                    palm=V((0.1, 0.0, -1.0)))},
              "fingers": {"Right": fist}, "thumb": {"Right": 24}, "index": "Right"}
        pt2 = merge(pt, {"arm": {"Right": dict(wrist=V((-0.37, -0.43, 1.44)), pole=V((-0.6, 0.6, -0.8)),
                                              hand=V((-0.38, -1.0, 0.08)), palm=V((0.1, 0.0, -1.0)))}})
        acts.append(idles.bake(S, "Point", 100, [(0, {}), (16, flip(pt)), (40, flip(pt2)), (62, flip(pt)), (84, {})]))
    rig.animation_data.action = base
    bpy.context.scene.frame_set(0)
    return acts, free


# ====================================================================== export
FINGERS = ("Index", "Middle", "Ring", "Pinky", "Thumb")


def fold_fingers(ob):
    """Finger joints 2-4 -> joint 1 (the kit plays 32 bones; the curl at the knuckle reads at game zoom)."""
    vg = ob.vertex_groups
    for side in ("Left", "Right"):
        for f in FINGERS:
            dst = MX + side + "Hand" + f + "1"
            for k in (2, 3, 4):
                src = vg.get(MX + side + "Hand" + f + str(k))
                if src is None:
                    continue
                d = vg.get(dst) or vg.new(name=dst)
                for v in ob.data.vertices:
                    for g in v.groups:
                        if g.group == src.index and g.weight > 0:
                            d.add([v.index], g.weight, 'ADD')
                vg.remove(src)


def enlarge_head(ob, k):
    """Child proportions: everything riding the head grows about the neck by up to k."""
    vg = ob.vertex_groups.get(MX + "Head")
    if vg is None:
        return
    pivot = V((0, 0.0, 1.50))
    for v in ob.data.vertices:
        w = 0.0
        for g in v.groups:
            if g.group == vg.index:
                w = g.weight
        if w > 0:
            s = 1 + (k - 1) * w
            v.co = pivot + (v.co - pivot) * s


def swatch_of_uv(u, v):
    i = int(u * B.GRID) + int(v * B.GRID) * B.GRID
    return B.PAL[i][0] if 0 <= i < len(B.PAL) else "grey"


def join_and_material(objs, name, face_objs=()):
    """Joins every mesh into one object with one material per swatch: SW_<swatch>, or SWF_<swatch> for the eyes and
    brows (npc_to_roblox protects those from the decimation and leaves them out of the ink hull)."""
    mesh_objs = [o for o in objs if o.type == 'MESH']
    for o in mesh_objs:
        B.limit_weights(o, 4)
    for o in face_objs:                         # mark the face parts: UV u shifted by +1 (undone below)
        for d in o.data.uv_layers.active.data:
            d.uv = (d.uv[0] + 1.0, d.uv[1])
    bpy.ops.object.select_all(action='DESELECT')
    for o in mesh_objs:
        o.select_set(True)
    body = mesh_objs[0]
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = name
    ob.data.name = name
    me = ob.data
    uv = me.uv_layers.active.data
    names = []
    for p in me.polygons:
        u = uv[p.loop_indices[0]].uv
        face = u[0] >= 1.0
        names.append(("SWF_" if face else "SW_") + swatch_of_uv(u[0] - (1.0 if face else 0.0), u[1]))
        if face:
            for li in p.loop_indices:
                uv[li].uv = (uv[li].uv[0] - 1.0, uv[li].uv[1])
    order = sorted(set(names))
    me.materials.clear()
    for n in order:
        m = bpy.data.materials.get(n) or bpy.data.materials.new(n)
        c = B.PAL[B.SW[n.split("_", 1)[1]]][1]
        m.diffuse_color = (c[0], c[1], c[2], 1.0)
        me.materials.append(m)
    idx = {n: i for i, n in enumerate(order)}
    for p, n in zip(me.polygons, names):
        p.material_index = idx[n]
    return ob


def build_npc(npc, work, preview):
    import acts_straton
    import idles
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.unit_settings.system = 'METRIC'
    B.MAT = B.make_palette()
    rig = B.build_rig(B.new_coll("Rig"))
    coll = B.new_coll("Npc_" + npc["Id"])
    g = G(npc, coll, rig)
    fn = RECIPES.get(npc["Id"], r_generic)
    fn(g)
    objs = g.finish()
    if g.head_scale != 1.0:
        for o in objs:
            if o.type == 'MESH':
                enlarge_head(o, g.head_scale)
    # clips
    idle = build_idle_npc(rig, g.stoop)
    idles.build_variants(rig, idle)
    walk, nf, speed = acts_straton.build_walk(rig, base_action=idle, props=False)
    gest, free = gesture_clips(rig, idle, g.held, g.base)
    # roles
    child = g.base.startswith("child")
    idle_list = ["Idle", "Idle_LookAround", "Idle_WeightShift"]
    if not g.held["R"] and not child and (g.bearded or g.base in ("elder", "elder_f", "male", "stout")):
        idle_list.append("Idle_BeardStroke")
    if not g.held["R"] and not g.held["L"] and not child:
        idle_list.append("Idle_ArmsCrossed")
    if not child:
        idle_list.append("Idle_Stretch")
    for e in g.extra_idles:
        if e == "Idle_Beckon" and g.held["R"]:
            continue
        if e not in idle_list:
            idle_list.append(e)
    greet = g.greet or ("Wave" if free else "Bow")
    if greet in ("Wave", "Point") and not free:
        greet = "Bow"
    roles = {"Idle": idle_list, "Talk": "Talk", "Greet": greet, "Walk": "Walk"}
    clips = sorted(set(idle_list) | {"Talk", greet, "Walk", "Bow", "Cheer"} | ({"Wave", "Point"} if free else set()))
    # export
    for o in objs:
        if o.type == 'MESH':
            fold_fingers(o)
    ob = join_and_material(objs, "Npc_" + npc["Id"], face_objs=(g.eyes, g.brows))
    for a in list(bpy.data.actions):
        if a.name not in clips:
            bpy.data.actions.remove(a)
    rig.animation_data.action = bpy.data.actions["Idle"]
    bpy.context.scene.frame_set(0)
    os.makedirs(os.path.join(work, "glb"), exist_ok=True)
    path = os.path.join(work, "glb", npc["Id"] + ".glb")
    bpy.ops.object.select_all(action='DESELECT')
    rig.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_animation_mode='ACTIONS',
                              export_force_sampling=True, export_frame_range=False, export_yup=True,
                              export_materials='EXPORT', export_image_format='NONE')
    tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
    meta = {"Id": npc["Id"], "Zone": npc.get("Zone"), "Name": npc.get("Name"), "Base": g.base, "Scale": g.scale,
            "Held": g.held, "Roles": roles, "Clips": clips, "WalkSpeed": speed, "Triangles": tris,
            "Recipe": "hand" if npc["Id"] in RECIPES else "generic",
            "Swatches": {m.name: list(B.PAL[B.SW[m.name.split("_", 1)[1]]][1]) for m in ob.data.materials}}
    json.dump(meta, open(os.path.join(work, "glb", npc["Id"] + ".json"), "w", encoding="utf-8"), indent=1)
    print(f"[npc] {npc['Id']}: {meta['Recipe']} {g.base} {tris} tris, held {g.held}, greet {greet}, clips {clips}")
    if preview:
        render_preview(rig, ob, os.path.join(work, "preview", npc["Id"] + ".png"))
    return meta


def render_preview(rig, ob, path):
    """Quick flat-colour check of the costume (front, 3/4, the game camera): Workbench, material colours."""
    sc = bpy.context.scene
    sc.render.engine = 'BLENDER_WORKBENCH'
    sh = sc.display.shading
    sh.light = 'FLAT'
    sh.color_type = 'MATERIAL'
    sh.show_object_outline = True
    sh.object_outline_color = (0.02, 0.02, 0.02)
    sc.render.resolution_x, sc.render.resolution_y = 360, 480
    sc.render.film_transparent = False
    sc.world = sc.world or bpy.data.worlds.new("W")
    sc.world.color = (0.55, 0.55, 0.58)
    cam_d = bpy.data.cameras.new("C")
    cam_d.type = 'ORTHO'
    cam_d.ortho_scale = 2.3
    cam = bpy.data.objects.new("C", cam_d)
    sc.collection.objects.link(cam)
    sc.camera = cam
    os.makedirs(os.path.dirname(path), exist_ok=True)
    out = []
    tgt = V((0, 0, 0.95))
    for k, (az, el) in enumerate(((0, 4), (35, 10), (0, 61))):
        d = V((math.sin(R(az)) * math.cos(R(el)), -math.cos(R(az)) * math.cos(R(el)), math.sin(R(el))))
        cam.location = tgt + d * 6
        cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
        p = path.replace(".png", f"_{k}.png")
        sc.render.filepath = p
        bpy.ops.render.render(write_still=True)
        out.append(p)
    return out


def main():
    global B
    argv = sys.argv[sys.argv.index("--") + 1:]
    job = json.load(open(argv[0], encoding="utf-8"))
    work = job["work"]
    os.makedirs(work, exist_ok=True)
    B = load_vendor_kit(work)
    done = []
    for npc in job["npcs"]:
        try:
            done.append(build_npc(npc, work, job.get("preview", False)))
        except Exception as e:  # noqa: BLE001
            import traceback
            traceback.print_exc()
            print(f"[npc] FAILED {npc['Id']}: {e!r}")
    print(f"[npc] built {len(done)}/{len(job['npcs'])}")


if __name__ == "__main__":
    main()
