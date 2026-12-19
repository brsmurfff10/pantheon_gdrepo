"""Pantheon champion toon bodies: one variant per champion on the shared HeroRig (vfx/heroes/toon_humanoid_base.blend).

    blender -b vfx/heroes/toon_humanoid_base.blend --python vfx/heroes/scripts/hero_champs.py -- <Champ> <work_dir> [--no-sheet]

Per champion (one Blender process each, run by roblox/tools/hero_to_roblox.py):
  1. dresses the vendor kit's parametric base body (hero_lib) as the champion: head + hair, outfit, armour / robes and
     the held weapon (modelled along the Weapon / WeaponL bone, weighted 100% to it), in the champion's colours;
  2. curls the fingers into fists and folds the finger weights into the hands (fingers aren't animated in game);
  3. deletes body faces hidden under tight clothing, joins everything into one skinned mesh <Champ> with one material
     per palette swatch (sw_<swatch>: hero_to_roblox bakes each face's toon colour from it);
  4. writes <work_dir>/<Champ>.glb (HeroRig + mesh + every clip as a glTF animation), vfx/heroes/champs/<Champ>.blend,
     and the contact sheet frames (game camera + close views) to <work_dir>/sheet_<Champ>/ (composed by
     hero_to_roblox into vfx/notes/heroes/<Champ>.png).
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Quaternion, Vector
from mathutils.bvhtree import BVHTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hero_lib as H  # noqa: E402

L = H.load()
G = L  # the vendor kit's functions
MX = H.MX
R = math.radians
V3 = Vector


# =========================================================================================== small helpers
def start(name, coll, rig, female=False, heavy=0.0, skin="skin", under="underwear", head=None, brow="normal",
          brow_sw="brow_dark", iris="iris_grey", **kw):
    L["HP"].clear()
    L["HP"].update(L["HEAD_F"] if female else L["HEAD_MID"])
    if head:
        L["HP"].update(head)
    bp = dict(L["BODY_M"], female=female, heavy=heavy, skin=skin, under=under)
    body, eyes, brows = L["build_base_body"](coll, rig, name, bp, brow, brow_sw, iris, **kw)
    K = L["Kit"](name, coll, rig, body)
    return [body, eyes, brows], K


def cloth(a, b):
    return L["cloth"](a, b)


def tunic(K, sw, dk, sleeve_x=0.40, offset=0.020, vneck=0.05, seed=1, z_lo=0.97, wrist_flare=0.0, belly=0.010, name="Tunic"):
    bm = L["tunic_bm"](K.body, z_lo=z_lo, sleeve_x=sleeve_x, offset=offset, vneck=vneck, seed=seed,
                       wrist_flare=wrist_flare, belly=belly)
    return K.add(bm, name, cloth(sw, dk) if dk else sw, sharp=22, tight=True)


def skirt(K, z_top, z_hem, flare, sw, dk, fold=0.018, N=26, gap=0.0, seed=3, margin=0.030, bvh=None, name="Skirt",
          swfn=None):
    bm, wm = L["skirt_bm"](bvh or K.body_bvh, z_top, z_hem, flare, fold, N=N, mid_rings=5, split=True, gap_deg=gap,
                           seed=seed, margin=margin)
    return K.add(bm, name, swfn or cloth(sw, dk), sharp=22, wmap=wm)


def trousers(K, sw, z_lo=0.20, offset=0.012, name="Trousers"):
    bm = L["dup_region"](K.body, lambda c: z_lo < c.z < 0.99 and abs(c.x) < 0.3, offset)
    L["facet"](bm, 0.003, 2)
    return K.add(bm, name, sw, sharp=25, tight=True)


def boots(K, sw, top=0.32, sole_sw="black", offset=0.016, name="Boots"):
    bm = L["dup_region"](K.body, lambda c: c.z < top and abs(c.x) < 0.3, offset)
    L["lift_boot"](bm, 0.012)
    L["facet"](bm, 0.0015, 81, tri=False)
    b = K.add(bm, name, sw, sharp=32, tight=True)
    K.add(L["sole_bm"](margin=0.007, t_front=0.013, t_heel=0.024), name + "Soles",
          lambda c, n: sole_sw if n.z < 0.5 else sw, sharp=30)
    return b


def band_at(K, objs, z, sw, hw=0.022, bulge=0.006, margin=0.012, name="Belt"):
    bv = L["bvh_of"](objs)
    bm = bmesh.new()
    L["band"](bm, bv, V3((0, 0, z)), V3((0, 0, 1)), 22, margin, hw, bulge, inset=0.012)
    return K.add(bm, name, sw, sharp=40)


def sash(K, objs, a, b, sw, w=0.034, th=0.008, name="Sash"):
    bv = L["bvh_of"](objs)
    bm = bmesh.new()
    L["strap_loop"](bm, bv, V3(a), V3(b), w, th)
    return K.add(bm, name, sw, sharp=45)


def hood(K, sw, dk, inflate=0.035, cowl=0.07, point=0.05, name="Hood"):
    bm = L["hood_bm"](inflate=inflate, cowl=cowl, point=point)
    return K.add(bm, name, cloth(sw, dk), "hood", sharp=25)


def cape(K, objs, sw, dk, zs=(1.51, 1.44, 1.22, 0.98, 0.74, 0.50), a0=4, a1=176, M=14, flare=0.12, name="Cape"):
    tb = L["bvh_of"](objs, keep=lambda c: abs(c.x) < 0.26)
    bm = L["cape_loft"](tb, zs[0], zs, a0, a1, M, shoulder=0.07, flare=flare, fold=0.014, r_add=0.04)
    fn = L["cape_weights_long"] if zs[-1] < 0.45 else L["cape_weights"]
    return K.add(bm, name, cloth(sw, dk), fn, sharp=25)


def hair(K, sw, dk, name="Hair", **kw):
    hb = L["hair_shell"](**kw)
    return K.add(hb, name, lambda c, n: dk if n.z < -0.5 else sw, "head", sharp=30), hb


def long_weights(p):
    if p.z > 1.58:
        return {"Head": 1.0}
    t = L["smooth01"](1.38, 1.58, p.z)
    return {"Head": t, "Neck": (1 - t) * 0.4, "Spine2": (1 - t) * 0.6}


def hair_mass(K, sw, dk, size=(0.115, 0.065, 0.20), centre=(0, 0.075, 1.50), seed=35, bumps=18, name="HairLong"):
    """A lumpy long-hair mass down the back of the head (Zoe's blob, longer)."""
    bm = bmesh.new()
    g = bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
    rnd = random.Random(seed)
    bs = [V3((rnd.uniform(-1, 1), rnd.uniform(-0.2, 1), rnd.uniform(-1, 1))).normalized() for _ in range(bumps)]
    for v in g["verts"]:
        d = v.co.normalized()
        r = 1.0 + sum(0.14 * max(0.0, d.dot(b) - 0.82) / 0.18 for b in bs) + rnd.uniform(-0.04, 0.04)
        v.co = V3((d.x * size[0] * r, d.y * size[1] * r, d.z * size[2] * r)) + V3(centre)
    L["noise_along_normals"](bm, 0.004, seed + 1)
    return K.add(bm, name, lambda c, n: dk if n.z < -0.55 else sw, long_weights, sharp=30)


def beard(K, sw, dk, skin, **kw):
    bb = L["beard_bm"](**kw)
    HC = L["HEAD_C"]
    return K.add(bb, "Beard", lambda c, n: skin if (c - HC).dot(n) < 0 else (dk if n.z < -0.45 else sw), "head", sharp=30)


class P(object):
    """Parts in a bone's rest frame: coordinates (x, y, z) local to `bone` (Weapon bones: +Y = grip axis)."""

    def __init__(self, rig, bone, axis=None):
        self.parts = L["Parts"]()
        self.rig = rig
        self.bone = bone
        self.M = rig.data.bones[MX + bone].matrix_local.copy()
        if axis is not None:
            self.M = self.M @ V3((0, 1, 0)).rotation_difference(V3(axis).normalized()).to_matrix().to_4x4()
        self.R = self.M.to_3x3()

    def w(self, v):
        return self.M @ V3(v)

    def cyl(self, a, b, r1, r2, sw, segs=8):
        self.parts.cyl(self.w(a), self.w(b), r1, r2, sw, segs)

    def box(self, c, sx, sy, sz, sw, rot=None):
        M3 = self.R @ (rot if rot is not None else Matrix.Identity(3))
        self.parts.box(self.w(c), M3, sx, sy, sz, sw)

    def ball(self, c, r, sw, scale=(1, 1, 1), subdiv=1):
        if scale == (1, 1, 1):
            self.parts.ball(self.w(c), r, sw, subdiv=subdiv)
            return
        # scaled in the bone frame
        bm = self.parts.bm
        g = bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=1.0)
        S = Matrix.Diagonal((r * scale[0], r * scale[1], r * scale[2], 1))
        bmesh.ops.transform(bm, matrix=Matrix.Translation(self.w(c)) @ self.R.to_4x4() @ S, verts=g["verts"])
        self.parts._tag(g["verts"], sw)

    def tube(self, pts, w, sw, h=None):
        self.parts.tube([self.w(p) for p in pts], w, sw, h)

    def add(self, K, name, weights=None):
        bone = self.bone
        return self.parts.add(K, name, weights or (lambda p: {bone: 1.0}))


UP_CACHE = {}


def idle_up(rig, bone="Weapon", lean=(0.0, -0.25, 1.0)):
    """World up (leaning a little forward) at the Idle clip's first frame, in `bone`'s frame: staffs modelled along it
    stand upright in the idle and follow the fist everywhere else."""
    key = (bone, tuple(lean))
    if key in UP_CACHE:
        return UP_CACHE[key]
    H.set_action(rig, bpy.data.actions["Idle"])
    bpy.context.scene.frame_set(0)
    bpy.context.view_layer.update()
    q = rig.pose.bones[MX + bone].matrix.to_quaternion()
    u = q.inverted() @ V3(lean).normalized()
    rest_pose(rig)
    UP_CACHE[key] = u
    return u


def world_parts():
    return L["Parts"]()


def rigid(*pairs):
    d = dict(pairs)
    return lambda p: d


# =========================================================================================== weapons (Weapon bone: +Y grip)
def sword(rig, K, blade=0.62, width=0.032, blade_sw="steel", edge_sw=None, hilt_sw="leather_dk", guard_sw="brass",
          bone="Weapon", name="Sword", curve=0.0):
    p = P(rig, bone)
    p.cyl((0, -0.06, 0), (0, 0.06, 0), 0.016, 0.016, hilt_sw, segs=6)
    p.ball((0, -0.075, 0), 0.022, guard_sw, subdiv=1)
    p.box((0, 0.075, 0), 0.10, 0.018, 0.022, guard_sw)
    n = 6
    pts = []
    for i in range(n + 1):
        t = i / n
        pts.append((curve * t * t * blade, 0.09 + blade * t, 0))
    for i in range(n):
        a, b = V3(pts[i]), V3(pts[i + 1])
        t = (i + 0.5) / n
        wd = width * (1.0 - 0.55 * max(0, t - 0.75) / 0.25)
        c = (a + b) / 2
        d = (b - a)
        rot = V3((0, 1, 0)).rotation_difference(d.normalized()).to_matrix()
        p.box(c, wd, d.length * 1.04, 0.006, blade_sw, rot=rot)
        if edge_sw:
            p.box(c + rot @ V3((wd * 0.5, 0, 0)), 0.006, d.length * 1.04, 0.0045, edge_sw, rot=rot)
    tip = V3(pts[-1])
    p.cyl(tip, tip + V3((0, 0.05, 0)), 0.018, 0.001, blade_sw, segs=4)
    return p.add(K, name)


def staff(rig, K, length=1.7, r=0.016, sw="wood_dk", head=None, bone="Weapon", below=0.55, name="Staff"):
    p = P(rig, bone, idle_up(rig, bone))
    p.cyl((0, -below, 0), (0, length - below, 0), r, r * 0.85, sw, segs=6)
    if head:
        head(p, V3((0, length - below, 0)))
    return p.add(K, name)


def axe(rig, K):
    p = P(rig, "Weapon")
    p.cyl((0, -0.25, 0), (0, 0.78, 0), 0.020, 0.018, "wood_dk", segs=6)
    for y in (-0.05, 0.05, 0.18):
        p.cyl((0, y - 0.015, 0), (0, y + 0.015, 0), 0.024, 0.024, "leather", segs=6)
    # bearded blade on +X near the top, spike on -X
    p.box((0.12, 0.64, 0), 0.10, 0.10, 0.012, "steel")
    p.box((0.20, 0.58, 0), 0.03, 0.17, 0.010, "steel")
    p.box((0.12, 0.52, 0), 0.06, 0.05, 0.012, "steel")
    p.box((0.235, 0.58, 0), 0.008, 0.19, 0.008, "white_cloth")
    p.cyl((0, 0.66, 0), (-0.12, 0.66, 0), 0.026, 0.004, "iron", segs=4)
    p.ball((0, 0.79, 0), 0.026, "iron")
    return p.add(K, "Axe")


def dagger(rig, K, bone, name):
    return sword(rig, K, blade=0.30, width=0.026, blade_sw="nyx_dusk", edge_sw="mint", hilt_sw="nyx_night",
                 guard_sw="mint", bone=bone, name=name, curve=0.05)


def crossbow(rig, K):
    p = P(rig, "Weapon")
    p.box((0, 0.10, 0.03), 0.030, 0.32, 0.030, "vex_violet_dk")       # stock along the grip
    p.box((0, -0.10, 0.0), 0.026, 0.07, 0.05, "vex_violet_dk")
    for s in (-1, 1):                                                   # gold bow limbs across the front
        pts = [V3((0.03, 0.40 - 0.012 * k * k, s * 0.035 * k)) for k in range(0, 7)]
        p.tube(pts, 0.012, "gold", 0.010)
    p.tube([V3((0.03, 0.33, -0.21)), V3((0.03, 0.24, 0)), V3((0.03, 0.33, 0.21))], 0.003, "white_cloth")
    p.box((0, 0.33, 0.065), 0.012, 0.20, 0.012, "vex_prism")              # the prism bolt
    p.cyl((0, 0.43, 0.065), (0, 0.50, 0.065), 0.022, 0.001, "vex_prism", segs=4)
    return p.add(K, "Crossbow")


def maul(rig, K):
    p = P(rig, "Weapon")
    p.cyl((0, -0.30, 0), (0, 0.90, 0), 0.024, 0.022, "bronze", segs=6)
    for y in (-0.1, 0.05):
        p.cyl((0, y, 0), (0, y + 0.04, 0), 0.030, 0.030, "turquoise", segs=6)
    p.box((0, 0.98, 0), 0.30, 0.17, 0.17, "sand")
    p.box((0, 0.98, 0), 0.31, 0.04, 0.18, "bronze")
    for s in (-1, 1):
        p.box((s * 0.155, 0.98, 0), 0.02, 0.15, 0.15, "turquoise")
    p.ball((0, 1.08, 0), 0.05, "sand_lt")
    return p.add(K, "Maul")


def spear(rig, K, sw="navy", tip="ice", length=1.75):
    p = P(rig, "Weapon", idle_up(rig, "Weapon", (0.0, -0.45, 1.0)))
    p.cyl((0, -0.7, 0), (0, length - 0.7, 0), 0.016, 0.014, sw, segs=6)
    top = length - 0.7
    p.cyl((0, top, 0), (0, top + 0.26, 0), 0.040, 0.002, tip, segs=4)
    p.cyl((0, top - 0.03, 0), (0, top + 0.02, 0), 0.026, 0.026, "fur_white", segs=6)
    p.cyl((0, -0.7, 0), (0, -0.78, 0), 0.020, 0.004, tip, segs=4)
    return p.add(K, "Javelin")


def katana(rig, K):
    return sword(rig, K, blade=0.78, width=0.024, blade_sw="silver", edge_sw="paper", hilt_sw="ink", guard_sw="vermilion",
                 name="Katana", curve=0.07)


# =========================================================================================== champions
def build_vex(coll, rig):
    objs, K = start("Vex", coll, rig, skin="skin_light", under="vex_violet_dk", brow="stern", iris="purple",
                    head=dict(sx=0.95, jaw=1.2, cheek=1.2))
    t = tunic(K, "vex_violet", "vex_violet_dk", sleeve_x=0.60, wrist_flare=0.014, vneck=0.0, seed=11)
    sk = skirt(K, 1.08, 0.10, 1.36, "vex_violet", "vex_violet_dk", gap=22, seed=13, fold=0.022,
               swfn=lambda c, n: "gold" if c.z < 0.17 else ("vex_violet" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "vex_violet_dk"))
    trousers(K, "vex_violet_dk")
    boots(K, "charcoal", top=0.30)
    band_at(K, [t, sk], 1.03, "gold", name="Belt")
    sash(K, [t, sk], (-0.12, 0, 1.50), (0.18, 0, 1.00), "gold", w=0.020)
    hood(K, "vex_violet", "vex_violet_dk", point=0.09)
    hair(K, "hair_black", "hair_black", hl_front=0.70, nape=-0.5, base=0.006, top=0.006, back=0.01, side=0.006, tufts=8)
    # gold trim on the sleeves + prism shard brooch
    bm = bmesh.new()
    L["arm_bands"](bm, t, (0.58,), margin=0.0, hw=0.014, bulge=0.008, n=10)
    K.add(bm, "Cuffs", "gold", sharp=50)
    pp = world_parts()
    pp.ball(V3((0.10, -0.15, 1.42)), 0.022, "vex_prism", subdiv=0)
    pp.add(K, "Brooch", "copy")
    crossbow(rig, K)
    return objs + K.finish()


def build_bront(coll, rig):
    objs, K = start("Bront", coll, rig, heavy=1.4, skin="skin", under="fur_dk", brow="stern", brow_sw="hair_ginger",
                    head=dict(sx=1.08, sz=0.98, jaw=1.6, brow=1.6, jaww=1.1))
    t = tunic(K, "leather", "leather_dk", sleeve_x=0.30, vneck=0.02, seed=21, offset=0.022)
    trousers(K, "fur_dk")
    boots(K, "iron", top=0.34, sole_sw="iron_dk")
    sk = skirt(K, 1.06, 0.55, 1.25, "fur_tan", "fur_dk", fold=0.03, seed=23, N=22)
    band_at(K, [t, sk], 1.04, "iron", hw=0.03, name="Belt")
    # fur mantle over the shoulders
    cape(K, [t], "fur_tan", "fur_dk", zs=(1.53, 1.47, 1.34, 1.20), a0=-30, a1=210, M=18, flare=0.10, name="Mantle")
    pp = world_parts()
    for s, side in ((1, "Left"), (-1, "Right")):
        pp.ball(V3((s * 0.22, 0.01, 1.47)), 0.085, "iron", scale=(1.2, 1.1, 0.8), subdiv=1)
    pp.add(K, "Pauldrons", "copy")
    # iron helm with a nose guard
    hb = L["hair_shell"](keep_extra=lambda c: c.z > 0.05, base=0.022, top=0.022, back=0.02, side=0.02, noise=0.0,
                         tufts=0, lift=0.0)
    K.add(hb, "Helm", lambda c, n: "iron" if n.z > -0.3 else "iron_dk", "head", sharp=35)
    pp = world_parts()
    pp.box(V3((0, -0.12, 1.69)), Matrix.Identity(3), 0.014, 0.012, 0.05, "iron")
    pp.add(K, "NoseGuard", "head")
    beard(K, "hair_ginger", "rust", "skin", top=-0.36, side_rise=0.36, inflate=0.016, tip=0.15, fwd=0.05, taper=0.4)
    hair_mass(K, "hair_ginger", "rust", size=(0.03, 0.03, 0.16), centre=(0, 0.11, 1.48), bumps=4, name="Braid")
    axe(rig, K)
    return objs + K.finish()


def build_nyx(coll, rig):
    objs, K = start("Nyx", coll, rig, female=True, skin="skin_light", under="nyx_night", brow="arch",
                    brow_sw="hair_black", iris="mint" if "mint" in L["SW"] else "teal")
    t = tunic(K, "nyx_night", "nyx_dusk", sleeve_x=0.66, vneck=0.0, seed=31, offset=0.012)
    trousers(K, "nyx_night", offset=0.010)
    boots(K, "nyx_dusk", top=0.36)
    band_at(K, [t], 1.02, "nyx_dusk", name="Belt")
    sk = skirt(K, 1.02, 0.62, 1.3, "nyx_dusk", "nyx_night", gap=60, seed=33, N=20, name="Tails")
    hood(K, "nyx_night", "nyx_dusk", inflate=0.025, cowl=0.05, point=0.12)
    # mask over the lower face
    pp = world_parts()
    pp.box(V3((0, -0.105, 1.605)), Matrix.Identity(3), 0.085, 0.03, 0.035, "nyx_dusk")
    pp.add(K, "Mask", "head")
    bm = bmesh.new()
    L["arm_bands"](bm, t, (0.50, 0.60), margin=0.0, hw=0.010, bulge=0.006, n=10)
    K.add(bm, "Wraps", "mint", sharp=50)
    dagger(rig, K, "Weapon", "DaggerR")
    dagger(rig, K, "WeaponL", "DaggerL")
    return objs + K.finish()


def build_liora(coll, rig):
    objs, K = start("Liora", coll, rig, female=True, skin="skin_light", under="sage_dk", brow="arch",
                    brow_sw="hair_auburn", iris="green")
    t = tunic(K, "sage", "sage_dk", sleeve_x=0.42, vneck=0.05, seed=41)
    sk = skirt(K, 1.08, 0.08, 1.34, "sage", "sage_dk", seed=43)
    trousers(K, "sage_dk", offset=0.010, name="Leggings")
    # cream apron (front panel)
    bm, wm = L["skirt_bm"](L["bvh_of"]([sk]), 1.05, 0.30, 1.2, 0.0, N=12, mid_rings=3, split=False, gap_deg=0,
                           seed=45, margin=0.022)
    bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.calc_center_median().y > -0.02 or
                               abs(f.calc_center_median().x) > 0.16], context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    wm = {v: w for v, w in wm.items() if v.is_valid}
    K.add(bm, "Apron", cloth("cream", "white_cloth"), sharp=22, wmap=wm)
    band_at(K, [t, sk], 1.05, "leather", name="Belt")
    boots(K, "leather_dk", top=0.20)
    hair(K, "hair_auburn", "rust", hl_front=0.72, nape=-0.62, base=0.010, top=0.016, back=0.016, side=0.012, tufts=10)
    hair_mass(K, "hair_auburn", "rust", size=(0.06, 0.06, 0.06), centre=(0, 0.09, 1.74), bumps=8, name="Bun")
    # vials on the belt
    pp = world_parts()
    for k, x in enumerate((-0.16, -0.10, 0.12)):
        c = V3((x, -0.15 + abs(x) * 0.3, 0.98))
        pp.cyl(c, c + V3((0, 0, 0.07)), 0.018, 0.018, "toxic", segs=6)
        pp.cyl(c + V3((0, 0, 0.07)), c + V3((0, 0, 0.085)), 0.008, 0.008, "cream", segs=6)
    pp.add(K, "Vials", "hips")
    # recurve bow on the back (Spine2)
    pp = world_parts()
    pts = [V3((0.25 * math.sin(a) * 0.9, 0.17 + 0.04 * math.cos(a * 2), 1.25 + 0.42 * math.cos(a)))
           for a in [math.pi * (-0.5 + k / 10) for k in range(11)]]
    pp.tube(pts, 0.012, "wood", 0.010)
    pp.add(K, "BowBack", rigid(("Spine2", 1.0)))
    # glowing flask in the right hand
    p = P(rig, "Weapon")
    p.ball((0, 0.02, 0.10), 0.055, "toxic", scale=(1, 1, 1))
    p.cyl((0, 0.02, 0.15), (0, 0.02, 0.21), 0.016, 0.016, "toxic", segs=6)
    p.cyl((0, 0.02, 0.21), (0, 0.02, 0.23), 0.020, 0.020, "cream", segs=6)
    p.add(K, "Flask")
    return objs + K.finish()


def build_korrin(coll, rig):
    objs, K = start("Korrin", coll, rig, heavy=1.0, skin="skin_tan", under="basalt_dk", brow="stern",
                    brow_sw="fire", head=dict(jaw=1.5, brow=1.5, cheek=1.2))
    vest = L["dup_region"](K.body, lambda c: 1.02 < c.z < 1.50 and abs(c.x) < 0.24, 0.022)
    L["facet"](vest, 0.003, 51)
    v = K.add(vest, "Vest", cloth("basalt", "basalt_dk"), sharp=25, tight=True)
    trousers(K, "basalt_dk", offset=0.016)
    boots(K, "leather_dk", top=0.22)
    s = band_at(K, [v, K.body], 1.02, "fire", hw=0.04, name="Sash")
    sash(K, [s, K.body], (0.16, -0.05, 1.0), (0.20, 0.0, 0.70), "fire", w=0.03, name="SashTail")
    # iron gauntlets with molten knuckles
    g = L["dup_region"](K.body, lambda c: abs(c.x) > 0.50 and c.z > 1.30, 0.020)
    L["facet"](g, 0.002, 53)
    K.add(g, "Gauntlets", lambda c, n: "ember" if abs(c.x) > 0.72 and n.x * c.x > 0.3 else "iron", sharp=30)
    # flame crest
    pp = world_parts()
    for k in range(7):
        y = -0.07 + 0.03 * k
        z = 1.79 - 0.02 * abs(k - 2)
        pp.cyl(V3((0, y, z - 0.03)), V3((0, y + 0.03, z + 0.10 - 0.008 * k)), 0.028, 0.002, "flame_hair" if k % 2 else "fire", segs=4)
    pp.add(K, "Crest", "head")
    hair(K, "basalt_dk", "basalt_dk", hl_front=0.6, nape=-0.4, base=0.004, top=0.003, back=0.004, side=0.003, tufts=4)
    return objs + K.finish()


def build_thessa(coll, rig):
    objs, K = start("Thessa", coll, rig, female=True, skin="skin_light", under="storm_dk", brow="normal",
                    brow_sw="cloud", iris="spark")
    t = tunic(K, "storm", "storm_dk", sleeve_x=0.62, wrist_flare=0.03, vneck=0.03, seed=61)
    sk = skirt(K, 1.08, 0.05, 1.40, "storm", "storm_dk", seed=63, fold=0.022,
               swfn=lambda c, n: "spark" if abs(c.x - 0.03 * math.sin(c.z * 40)) < 0.012 and c.y < 0 else
               ("storm" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "storm_dk"))
    band_at(K, [t, sk], 1.06, "copper", name="Belt")
    boots(K, "storm_dk", top=0.11, sole_sw="black")
    trousers(K, "storm_dk", offset=0.010, name="Leggings")
    # cloud mantle: puffs round the shoulders
    pp = world_parts()
    rnd = random.Random(65)
    for k in range(14):
        a = math.pi * 2 * k / 14
        pp.ball(V3((0.19 * math.cos(a), 0.01 + 0.15 * math.sin(a), 1.45 + 0.02 * rnd.random())), 0.07 + 0.02 * rnd.random(),
                "cloud", subdiv=1)
    pp.add(K, "Clouds", rigid(("Spine2", 1.0)))
    hair(K, "cloud", "wrap_grey", hl_front=0.72, nape=-0.75, base=0.016, top=0.03, back=0.02, side=0.018, tufts=16,
         tuft_amt=(0.012, 0.024))
    hair_mass(K, "cloud", "wrap_grey", size=(0.11, 0.06, 0.15), centre=(0, 0.07, 1.55), name="HairLong")

    def rod(p, top):
        p.ball(top + V3((0, 0.04, 0)), 0.04, "spark", subdiv=1)
        p.cyl(top - V3((0, 0.02, 0)), top + V3((0, 0.02, 0)), 0.026, 0.026, "copper", segs=6)
        for k in range(4):
            p.cyl(top - V3((0, 0.12 + 0.2 * k, 0)), top - V3((0, 0.10 + 0.2 * k, 0)), 0.022, 0.022, "copper", segs=6)
    staff(rig, K, length=1.75, sw="copper", head=rod, name="Rod")
    return objs + K.finish()


def build_maren(coll, rig):
    objs, K = start("Maren", coll, rig, female=True, skin="skin_light", under="sea_dk", brow="arch",
                    brow_sw="teal", iris="water")
    t = tunic(K, "teal", "sea", sleeve_x=0.60, wrist_flare=0.025, vneck=0.04, seed=71)
    sk = skirt(K, 1.08, 0.04, 1.45, "sea", "sea_dk", seed=73, fold=0.02,
               swfn=lambda c, n: "foam" if c.z < 0.10 + 0.025 * math.sin(math.atan2(c.y, c.x) * 9) else
               ("sea" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "sea_dk"))
    over = skirt(K, 1.10, 0.40, 1.3, "teal", "sea", seed=75, gap=40, margin=0.06, bvh=L["bvh_of"]([sk]), name="OverRobe",
                 swfn=lambda c, n: "foam" if c.z < 0.45 else ("teal" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "sea"))
    band_at(K, [t, over], 1.08, "coral", name="Belt")
    boots(K, "sea_dk", top=0.11, sole_sw="black")
    trousers(K, "sea_dk", offset=0.010, name="Leggings")
    hair(K, "teal", "sea", hl_front=0.74, nape=-0.8, base=0.012, top=0.016, back=0.02, side=0.016, tufts=12)
    hair_mass(K, "teal", "sea", size=(0.115, 0.06, 0.24), centre=(0, 0.075, 1.44), name="HairLong")
    pp = world_parts()
    for k in range(3):
        pp.cyl(V3((0.07 + 0.02 * k, 0.03, 1.74)), V3((0.09 + 0.035 * k, 0.04, 1.80 + 0.01 * k)), 0.010, 0.003, "coral", segs=4)
    pp.add(K, "Coral", "head")
    p = P(rig, "Weapon")
    p.ball((0, 0.02, 0.13), 0.075, "water", subdiv=2)
    for k in range(3):
        a = 2 * math.pi * k / 3
        p.ball((0.12 * math.cos(a), 0.02 + 0.03 * math.sin(a), 0.13 + 0.12 * math.sin(a)), 0.016, "foam", subdiv=0)
    p.add(K, "Orb")
    return objs + K.finish()


def build_mammon(coll, rig):
    objs, K = start("Mammon", coll, rig, heavy=2.0, skin="skin_tan", under="maroon_dk", brow="stern",
                    brow_sw="hair_black", head=dict(sx=1.1, jaw=1.7, chin=1.2, jaww=1.15, cheek=1.4, brow=1.5))
    t = tunic(K, "maroon", "maroon_dk", sleeve_x=0.40, vneck=0.06, seed=81, belly=0.05, offset=0.026)
    sk = skirt(K, 1.06, 0.08, 1.30, "maroon", "maroon_dk", seed=83,
               swfn=lambda c, n: "gold" if c.z < 0.16 else ("maroon" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "maroon_dk"))
    b = band_at(K, [t, sk], 1.05, "gold", hw=0.045, name="Belt")
    bm = bmesh.new()
    bv = L["bvh_of"]([b])
    m = L["surf"](bv, V3((0, 0, 1.05)), V3((0, -1, 0)), 0.5)
    L["disc"](bm, m + V3((0, -0.01, 0)), V3((0, -1, 0)), 0.06, 0.014, n=12)
    K.add(bm, "Medallion", "gold", "hips", sharp=40)
    bm2 = bmesh.new()
    L["arm_bands"](bm2, t, (0.38,), margin=0.0, hw=0.02, bulge=0.01, n=10)
    K.add(bm2, "Cuffs", "gold", sharp=50)
    g = L["dup_region"](K.body, lambda c: abs(c.x) > 0.55 and c.z > 1.30, 0.024)
    L["facet"](g, 0.002, 85)
    K.add(g, "Gauntlets", lambda c, n: "gold" if n.z > -0.2 else "gold_dk", sharp=30)
    boots(K, "maroon_dk", top=0.12)
    trousers(K, "maroon_dk", offset=0.010, name="Leggings")
    # crown + small horns
    pp = world_parts()
    HC = L["HEAD_C"]
    for k in range(10):
        a = 2 * math.pi * k / 10
        c = HC + V3((0.105 * math.cos(a), 0.12 * math.sin(a), 0.10))
        pp.cyl(c, c + V3((0, 0, 0.06 if k % 2 == 0 else 0.035)), 0.022, 0.004, "gold", segs=4)
    for s in (-1, 1):
        pp.cyl(HC + V3((s * 0.085, 0.0, 0.08)), HC + V3((s * 0.15, 0.02, 0.17)), 0.022, 0.003, "bone", segs=5)
    pp.add(K, "Crown", "head")
    bm3 = bmesh.new()
    L["band"](bm3, K.head_bvh, HC + V3((0, 0, 0.09)), V3((0, 0, 1)), 16, 0.006, 0.02, 0.006, reach=0.3)
    K.add(bm3, "CrownBand", "gold", "head", sharp=40)
    beard(K, "hair_black", "hair_black", "skin_tan", top=-0.38, side_rise=0.3, inflate=0.012, tip=0.08, fwd=0.03)
    hair(K, "hair_black", "hair_black", hl_front=0.70, nape=-0.5, base=0.008, top=0.010, back=0.012, side=0.010, tufts=8)
    return objs + K.finish()


def build_plutus(coll, rig):
    objs, K = start("Plutus", coll, rig, skin="bone", under="plum_dk", brow="stern", brow_sw="plum_dk", iris="crystal",
                    head=dict(sx=0.95, hollow=1.6, cheek=1.5, temple=1.4))
    t = tunic(K, "bone", "grey", sleeve_x=0.50, vneck=0.0, seed=91, offset=0.014)
    trousers(K, "plum_dk")
    boots(K, "plum_dk", top=0.30)
    bm = bmesh.new()
    L["arm_bands"](bm, t, (0.30, 0.40, 0.48), margin=0.0, hw=0.010, bulge=0.006, n=10)
    K.add(bm, "Wraps", "plum", sharp=50)
    sk = skirt(K, 1.04, 0.45, 1.25, "plum", "plum_dk", seed=93, N=22)
    band_at(K, [t, sk], 1.04, "crystal", name="Belt")
    cape(K, [t], "plum", "plum_dk", zs=(1.52, 1.45, 1.20, 0.90, 0.60, 0.30), name="Cloak")
    # visor band across the eyes
    bm2 = bmesh.new()
    HC = L["HEAD_C"]
    L["band"](bm2, K.head_bvh, HC + V3((0, 0, 0.012)), V3((0, 0, 1)), 16, 0.006, 0.018, 0.008, reach=0.3)
    K.add(bm2, "Visor", lambda c, n: "crystal" if n.y < -0.4 else "plum_dk", "head", sharp=40)
    hood(K, "plum", "plum_dk", inflate=0.03, cowl=0.05, point=0.04)

    def gem(p, top):
        p.cyl(top, top + V3((0, 0.20, 0)), 0.05, 0.001, "crystal", segs=5)
        p.cyl(top, top - V3((0, 0.08, 0)), 0.05, 0.01, "crystal", segs=5)
        for k in range(3):
            a = 2 * math.pi * k / 3
            p.cyl(top + V3((0.05 * math.cos(a), -0.02, 0.05 * math.sin(a))),
                  top + V3((0.09 * math.cos(a), 0.10, 0.09 * math.sin(a))), 0.018, 0.001, "crystal", segs=4)
    staff(rig, K, length=1.8, sw="plum_dk", head=gem, name="Staff")
    return objs + K.finish()


def build_ostra(coll, rig):
    objs, K = start("Ostra", coll, rig, female=True, skin="peach", under="dawn_plum", brow="arch", brow_sw="dawn_plum",
                    iris="dawn_gold")
    t = tunic(K, "dawn_plum", "plum_dk", sleeve_x=0.58, wrist_flare=0.02, vneck=0.05, seed=101)
    sk = skirt(K, 1.08, 0.05, 1.42, "dawn_plum", "plum_dk", seed=103,
               swfn=lambda c, n: "rose" if c.z < 0.13 else ("dawn_plum" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "plum_dk"))
    b = band_at(K, [t, sk], 1.07, "dawn_gold", name="Belt")
    boots(K, "dawn_gold", top=0.11, sole_sw="black")
    trousers(K, "plum_dk", offset=0.010, name="Leggings")
    sash(K, [t, sk, b], (0.11, 0, 1.50), (-0.18, 0, 1.00), "rose", w=0.03)
    hair(K, "dawn_plum", "plum_dk", hl_front=0.74, nape=-0.7, base=0.012, top=0.02, back=0.02, side=0.016, tufts=10)
    hair_mass(K, "dawn_plum", "plum_dk", size=(0.10, 0.06, 0.18), centre=(0, 0.075, 1.50), name="HairLong")
    # sunburst crown
    pp = world_parts()
    HC = L["HEAD_C"]
    for k in range(9):
        a = math.pi * (0.1 + 0.8 * k / 8)
        d = V3((math.cos(a), 0.25, math.sin(a))).normalized()
        c = HC + V3((0, 0.03, 0.02)) + d * 0.13
        pp.cyl(c, c + d * (0.10 if k % 2 == 0 else 0.06), 0.016, 0.002, "dawn_gold", segs=4)
    pp.add(K, "Sunburst", "head")
    bm = bmesh.new()
    L["band"](bm, K.head_bvh, HC + V3((0, 0, 0.07)), V3((0, 0.3, 1)).normalized(), 16, 0.008, 0.012, 0.006, reach=0.3)
    K.add(bm, "Circlet", "dawn_gold", "head", sharp=40)

    def sun(p, top):
        p.ball(top + V3((0, 0.05, 0)), 0.05, "dawn_gold", subdiv=1)
        for k in range(8):
            a = 2 * math.pi * k / 8
            d = V3((math.cos(a), 0, math.sin(a)))
            p.cyl(top + V3((0, 0.05, 0)) + d * 0.04, top + V3((0, 0.05, 0)) + d * 0.10, 0.012, 0.001, "peach", segs=4)
    staff(rig, K, length=0.55, sw="dawn_gold", head=sun, below=0.12, name="Scepter")
    return objs + K.finish()


def build_ariadne(coll, rig):
    objs, K = start("Ariadne", coll, rig, female=True, skin="skin_light", under="crimson_dk", brow="arch",
                    brow_sw="hair_black", iris="crimson")
    t = tunic(K, "crimson", "crimson_dk", sleeve_x=0.60, vneck=0.03, seed=111, wrist_flare=0.01)
    under = skirt(K, 1.05, 0.05, 1.25, "white_cloth", "silver", seed=113, name="UnderSkirt")
    sk = skirt(K, 1.08, 0.04, 1.45, "crimson", "crimson_dk", seed=115, gap=40, margin=0.05, bvh=L["bvh_of"]([under]))
    band_at(K, [t, sk], 1.06, "silver", name="Belt")
    boots(K, "silver", top=0.11, sole_sw="black")
    trousers(K, "crimson_dk", offset=0.010, name="Leggings")
    pp = world_parts()
    for s in (-1, 1):
        pp.ball(V3((s * 0.20, 0.01, 1.47)), 0.07, "silver", scale=(1.1, 1.1, 0.8))
    pp.add(K, "Pauldrons", "copy")
    bm = bmesh.new()
    L["arm_bands"](bm, t, (0.45, 0.58), margin=0.0, hw=0.012, bulge=0.007, n=10)
    K.add(bm, "Bracers", "silver", sharp=50)
    HC = L["HEAD_C"]
    hair(K, "hair_black", "hair_black", hl_front=0.74, nape=-0.6, base=0.010, top=0.012, back=0.014, side=0.012, tufts=8)
    hair_mass(K, "hair_black", "hair_black", size=(0.055, 0.055, 0.055), centre=(0, 0.09, 1.75), bumps=6, name="Bun")
    bm2 = bmesh.new()
    L["band"](bm2, K.head_bvh, HC + V3((0, 0, 0.065)), V3((0, 0.25, 1)).normalized(), 16, 0.014, 0.016, 0.008, reach=0.3)
    K.add(bm2, "Circlet", "silver", "head", sharp=40)
    # the spindle wheel in the right hand: a silver hoop with red spindles
    p = P(rig, "Weapon", idle_up(rig, "Weapon", (0.0, -0.3, 1.0)))
    n = 16
    c0 = V3((0, 0.20, 0))
    pts = [c0 + V3((0.16 * math.cos(2 * math.pi * k / n), 0.16 * math.sin(2 * math.pi * k / n), 0)) for k in range(n + 1)]
    p.tube(pts, 0.010, "silver", 0.010)
    for k in range(4):
        a = 2 * math.pi * k / 4 + 0.4
        c = c0 + V3((0.16 * math.cos(a), 0.16 * math.sin(a), 0))
        p.cyl(c - V3((0, 0, 0.05)), c + V3((0, 0, 0.05)), 0.018, 0.004, "crimson", segs=6)
    p.cyl((0, 0, 0), (0, 0.06, 0), 0.012, 0.012, "silver", segs=6)
    p.add(K, "Spindle")
    return objs + K.finish()


def build_oren(coll, rig):
    objs, K = start("Oren", coll, rig, skin="paper", under="ink", brow="stern", brow_sw="ink", iris="vermilion",
                    head=dict(jaw=1.2, cheek=1.2))
    t = tunic(K, "ink", "ink", sleeve_x=0.55, wrist_flare=0.03, vneck=0.10, seed=121)
    # paper-white inner collar
    bm = L["dup_region"](K.body, lambda c: 1.30 < c.z < 1.52 and abs(c.x) < 0.07 and c.y < 0, 0.012)
    K.add(bm, "Collar", "paper", sharp=30, tight=True)
    sk = skirt(K, 1.06, 0.06, 1.38, "hakama", "ink", seed=123, fold=0.024, name="Hakama")
    b = band_at(K, [t, sk], 1.04, "vermilion", hw=0.04, name="Obi")
    sash(K, [b, sk], (-0.15, 0.1, 1.02), (-0.20, 0.12, 0.72), "vermilion", w=0.03, name="ObiTail")
    boots(K, "ink", top=0.10, sole_sw="paper")
    trousers(K, "hakama", offset=0.010, name="Leggings")
    hair(K, "ink", "ink", hl_front=0.74, nape=-0.55, base=0.010, top=0.014, back=0.014, side=0.010, tufts=8)
    hair_mass(K, "ink", "ink", size=(0.03, 0.05, 0.05), centre=(0, 0.06, 1.80), bumps=4, name="Topknot")
    pp = world_parts()
    pp.box(V3((0, -0.118, 1.705)), Matrix.Identity(3), 0.010, 0.006, 0.010, "vermilion")
    pp.add(K, "Mark", "head")
    # scabbard at the left hip
    pp = world_parts()
    c = V3((0.17, -0.02, 1.0))
    ax = V3((-0.12, 0.50, -0.86)).normalized()
    pp.cyl(c - ax * 0.15, c + ax * 0.65, 0.022, 0.020, "ink", segs=6)
    pp.cyl(c - ax * 0.15, c - ax * 0.12, 0.026, 0.026, "vermilion", segs=6)
    pp.add(K, "Scabbard", "hips")
    katana(rig, K)
    return objs + K.finish()


def build_khepri(coll, rig):
    objs, K = start("Khepri", coll, rig, heavy=2.0, skin="skin_deep", under="sand", brow="stern", brow_sw="black",
                    iris="turquoise", face_hi="skin_deep_hi", head=dict(sx=1.05, jaw=1.6, brow=1.4))
    cu = L["dup_region"](K.body, lambda c: 1.0 < c.z < 1.46 and abs(c.x) < 0.25, 0.03)
    L["facet"](cu, 0.002, 131, tri=False)
    cuir = K.add(cu, "Cuirass", lambda c, n: "bronze" if abs(c.z - 1.20) < 0.015 else ("sand" if n.y < 0.2 else "sand_lt"),
                 sharp=30, tight=True)
    sk = skirt(K, 1.04, 0.45, 1.25, "sand_lt", "sand", seed=133, N=24,
               swfn=lambda c, n: "bronze" if int(c.z * 30) % 2 == 0 else "sand_lt")
    b = band_at(K, [cuir, sk], 1.02, "bronze", hw=0.03, name="Belt")
    trousers(K, "sand", offset=0.010)
    boots(K, "bronze", top=0.30, sole_sw="leather_dk")
    pp = world_parts()
    for s in (-1, 1):
        pp.ball(V3((s * 0.23, 0.02, 1.47)), 0.10, "bronze", scale=(1.15, 1.2, 0.75), subdiv=2)
        pp.box(V3((s * 0.23, 0.02, 1.50)), Matrix.Identity(3), 0.008, 0.2, 0.04, "turquoise")
    pp.add(K, "Pauldrons", "copy")
    # usekh collar
    bv = L["bvh_of"]([cuir, K.body], keep=lambda c: c.z > 1.30)
    bm = bmesh.new()
    for k, (z, sw) in enumerate(((1.47, "turquoise"), (1.43, "bronze"), (1.39, "turquoise"))):
        L["band"](bm, bv, V3((0, 0.01, z)), V3((0, 0, 1)), 18, 0.012 + 0.008 * k, 0.018, 0.006, inset=0.01)
    K.add(bm, "Collar", lambda c, n: "turquoise" if (int(c.z * 60) % 2) else "bronze", sharp=40)
    # striped nemes headdress (hood with long lappets)
    hb = L["hood_bm"](inflate=0.03, cowl=0.11, point=0.0, open_w=0.75)
    K.add(hb, "Nemes", lambda c, n: "sand_lt" if int((c.z + 10) * 40) % 2 else "bronze", "hood", sharp=25)
    pp = world_parts()
    pp.ball(V3((0, -0.13, 1.76)), 0.025, "turquoise", scale=(1, 0.6, 1))
    pp.add(K, "BrowScarab", "head")
    maul(rig, K)
    return objs + K.finish()


def build_skadi(coll, rig):
    objs, K = start("Skadi", coll, rig, female=True, skin="skin_light", under="navy", brow="normal", brow_sw="fur_white",
                    iris="ice")
    t = tunic(K, "navy", "navy", sleeve_x=0.62, vneck=0.02, seed=141)
    sk = skirt(K, 1.06, 0.10, 1.32, "navy", "navy", seed=143, gap=30,
               swfn=lambda c, n: "fur_white" if c.z < 0.18 else "navy")
    trousers(K, "navy")
    boots(K, "fur_white", top=0.34, sole_sw="navy")
    band_at(K, [t, sk], 1.05, "ice", name="Belt")
    cape(K, [t], "fur_white", "cloud", zs=(1.53, 1.46, 1.30, 1.10, 0.90), a0=-30, a1=210, M=18, flare=0.14, name="FurMantle")
    hood(K, "fur_white", "cloud", inflate=0.05, cowl=0.09, point=0.06)
    bm = bmesh.new()
    L["arm_bands"](bm, t, (0.58,), margin=0.0, hw=0.03, bulge=0.016, n=10)
    K.add(bm, "FurCuffs", "fur_white", sharp=50)
    hair(K, "fur_white", "cloud", hl_front=0.7, nape=-0.7, base=0.008, top=0.006, back=0.01, side=0.008, tufts=4)
    hair_mass(K, "fur_white", "cloud", size=(0.08, 0.04, 0.12), centre=(0, -0.02, 1.47), bumps=8, name="Braids")
    spear(rig, K)
    return objs + K.finish()


def build_lyra(coll, rig):
    objs, K = start("Lyra", coll, rig, female=True, skin="skin_light", under="magenta", brow="arch",
                    brow_sw="hair_purple", iris="cyan")
    t = tunic(K, "magenta", "pink", sleeve_x=0.40, vneck=0.04, seed=151)
    # puffy sleeves
    pp = world_parts()
    for s in (-1, 1):
        pp.ball(V3((s * 0.30, 0.01, 1.43)), 0.085, "pink", scale=(1.3, 1, 1))
    pp.add(K, "Puffs", "copy")
    sk = skirt(K, 1.08, 0.12, 1.50, "magenta", "pink", seed=153,
               swfn=lambda c, n: "cyan" if c.z < 0.19 else ("magenta" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "pink"))
    band_at(K, [t, sk], 1.07, "cyan", name="Belt")
    boots(K, "hair_purple", top=0.12)
    trousers(K, "hair_purple", offset=0.010, name="Leggings")
    hair(K, "hair_purple", "purple", hl_front=0.80, nape=-0.9, base=0.012, top=0.018, back=0.02, side=0.02, tufts=8)
    hair_mass(K, "hair_purple", "purple", size=(0.12, 0.06, 0.26), centre=(0, 0.07, 1.42), name="HairLong")
    # hime side locks + cyan ribbon bows
    pp = world_parts()
    for s in (-1, 1):
        pp.box(V3((s * 0.095, -0.03, 1.55)), Matrix.Identity(3), 0.022, 0.035, 0.12, "hair_purple")
        for k in (-1, 1):
            pp.ball(V3((s * 0.08 + k * 0.035, 0.10, 1.78)), 0.035, "cyan", scale=(1.2, 0.6, 0.8))
    pp.add(K, "Locks", "head")
    # the lyre in the left hand
    p = P(rig, "WeaponL", idle_up(rig, "WeaponL", (0.0, -0.3, 1.0)))
    for s in (-1, 1):
        pts = [V3((s * (0.03 + 0.07 * math.sin(k / 6 * math.pi * 0.8)), 0.05 + 0.05 * k, 0)) for k in range(7)]
        p.tube(pts, 0.012, "pink", 0.012)
    p.box((0, 0.06, 0), 0.07, 0.025, 0.02, "pink")
    p.box((0, 0.33, 0), 0.14, 0.012, 0.012, "pink")
    for k in range(5):
        x = -0.06 + 0.03 * k
        p.cyl((x, 0.07, 0), (x, 0.32, 0), 0.0035, 0.0035, "cyan", segs=3)
    p.add(K, "Lyre")
    return objs + K.finish()


def build_tamamo(coll, rig):
    objs, K = start("Tamamo", coll, rig, female=True, skin="skin_light", under="ivory", brow="arch",
                    brow_sw="hair_silver", iris="foxfire")
    t = tunic(K, "ivory", "white_cloth", sleeve_x=0.66, wrist_flare=0.05, vneck=0.08, seed=161)
    sk = skirt(K, 1.06, 0.06, 1.40, "vermilion", "red_dk", seed=163, fold=0.022, name="Hakama")
    band_at(K, [t, sk], 1.06, "ivory", hw=0.035, name="Obi")
    boots(K, "ivory", top=0.10, sole_sw="hakama")
    trousers(K, "red_dk", offset=0.010, name="Leggings")
    # furisode: long hanging sleeves under the arms
    pp = world_parts()
    for s in (-1, 1):
        pp.box(V3((s * 0.50, 0.01, 1.31)), Matrix.Identity(3), 0.12, 0.05, 0.11, "ivory")
        pp.box(V3((s * 0.50, 0.01, 1.205)), Matrix.Identity(3), 0.12, 0.05, 0.006, "vermilion")
    pp.add(K, "Sleeves", "copy")
    hair(K, "hair_silver", "silver", hl_front=0.80, nape=-0.9, base=0.012, top=0.016, back=0.02, side=0.02, tufts=10)
    hair_mass(K, "hair_silver", "silver", size=(0.12, 0.06, 0.28), centre=(0, 0.07, 1.40), name="HairLong")
    HC = L["HEAD_C"]
    pp = world_parts()
    for s in (-1, 1):                                                      # fox ears
        b = HC + V3((s * 0.075, 0.01, 0.10))
        pp.cyl(b, b + V3((s * 0.03, 0.0, 0.11)), 0.035, 0.002, "hair_silver", segs=4)
        pp.cyl(b + V3((0, -0.012, 0.01)), b + V3((s * 0.028, -0.012, 0.09)), 0.020, 0.002, "vermilion", segs=4)
    pp.box(HC + V3((0.10, -0.02, 0.05)), Matrix.Rotation(R(20), 3, "Z"), 0.012, 0.05, 0.05, "ivory")   # mask at the temple
    pp.add(K, "Ears", "head")
    # nine tails fanned behind (on the hips): tapered, curving up, foxfire tips
    pp = world_parts()
    for k in range(9):
        a = math.pi * (-0.62 + 1.24 * k / 8)
        d = V3((math.sin(a), 0.75, 0.30 + 0.25 * math.cos(a))).normalized()
        base = V3((0, 0.10, 0.95))
        pts = [base]
        for i in range(1, 6):
            t = i / 5
            pts.append(base + d * (0.62 * t) + V3((0, 0, 0.30 * t * t)))
        rad = [0.030, 0.060, 0.072, 0.066, 0.050, 0.034]
        for i in range(5):
            pp.cyl(pts[i], pts[i + 1], rad[i], rad[i + 1], "ivory", segs=7)
        pp.ball(pts[5] + (pts[5] - pts[4]).normalized() * 0.03, 0.05, "foxfire", subdiv=1)
    pp.add(K, "Tails", rigid(("Hips", 0.7), ("Spine", 0.3)))
    # folding fan in the right hand
    p = P(rig, "Weapon")
    for k in range(7):
        a = R(-40 + 80 * k / 6)
        d = V3((math.sin(a), math.cos(a), 0))
        p.box(d * 0.12, 0.022, 0.12, 0.004, "vermilion" if k % 2 else "ivory",
              rot=V3((0, 1, 0)).rotation_difference(d).to_matrix())
    p.add(K, "Fan")
    return objs + K.finish()


BUILD = {"Vex": build_vex, "Bront": build_bront, "Nyx": build_nyx, "Liora": build_liora, "Korrin": build_korrin,
         "Thessa": build_thessa, "Maren": build_maren, "Mammon": build_mammon, "Plutus": build_plutus,
         "Ostra": build_ostra, "Ariadne": build_ariadne, "Oren": build_oren, "Khepri": build_khepri,
         "Skadi": build_skadi, "Lyra": build_lyra, "Tamamo": build_tamamo}


# =========================================================================================== assembly
def rest_pose(rig):
    H.set_action(rig, None)
    for pb in rig.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = Quaternion()
        pb.location = V3()
    bpy.context.view_layer.update()


FINGERS = ("Index", "Middle", "Ring", "Pinky", "Thumb")


def curl_fingers(rig, objs):
    """Bake a loose fist into the meshes, then fold the finger weights into the hands."""
    rest_pose(rig)
    for side in ("Left", "Right"):
        for fn in FINGERS:
            for k in (1, 2, 3):
                pb = rig.pose.bones.get(MX + side + "Hand" + fn + str(k))
                if not pb:
                    continue
                pb.rotation_mode = "XYZ"
                if fn == "Thumb":
                    pb.rotation_euler = (R(18 if k == 1 else 25), 0, 0)
                else:
                    pb.rotation_euler = (R({1: 62, 2: 80, 3: 50}[k]), 0, 0)
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    for o in objs:
        if o.type != "MESH" or not any(m.type == "ARMATURE" for m in o.modifiers):
            continue
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        co = [v.co.copy() for v in me.vertices]
        ev.to_mesh_clear()
        if len(co) == len(o.data.vertices):
            for v, c in zip(o.data.vertices, co):
                v.co = c
    rest_pose(rig)
    for o in objs:
        if o.type != "MESH":
            continue
        for side in ("Left", "Right"):
            hand = o.vertex_groups.get(MX + side + "Hand")
            fgs = [g for g in o.vertex_groups if g.name.startswith(MX + side + "Hand") and g.name != MX + side + "Hand"]
            if not fgs:
                continue
            if hand is None:
                hand = o.vertex_groups.new(name=MX + side + "Hand")
            idx = {g.index for g in fgs}
            for v in o.data.vertices:
                extra = sum(g.weight for g in v.groups if g.group in idx)
                if extra <= 0:
                    continue
                cur = next((g.weight for g in v.groups if g.group == hand.index), 0.0)
                hand.add([v.index], cur + extra, "REPLACE")
            for g in fgs:
                o.vertex_groups.remove(g)


def assemble(champ, rig, objs):
    """Cull hidden body faces, join into one mesh with sw_<swatch> materials. Returns the mesh object."""
    body = next(o for o in objs if o.name == champ + "_Body")
    res = L["culled_body_copy"](body, objs)
    culled = 0
    if res:
        copy, culled = res
        objs = [copy if o is body else o for o in objs]
        bpy.data.objects.remove(body, do_unlink=True)
        copy.name = champ + "_Body"
    for o in objs:
        L["limit_weights"](o, 4)
    # the eyes / brows: their own materials (eye_<swatch>), protected in the decimation and left out of the ink hull
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
        a = o.data.attributes.get("is_eye") or o.data.attributes.new("is_eye", "INT", "FACE")
        v = 1 if o.name in (champ + "_Eyes", champ + "_Eyebrows") else 0
        a.data.foreach_set("value", [v] * len(o.data.polygons))
    main = next(o for o in objs if o.name == champ + "_Body")
    bpy.context.view_layer.objects.active = main
    bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = champ
    ob.data.name = champ
    me = ob.data
    uv = me.uv_layers.active.data
    names = []
    idx = []
    eyeattr = me.attributes.get("is_eye")
    eyev = [0] * len(me.polygons)
    if eyeattr:
        eyeattr.data.foreach_get("value", eyev)
    for p in me.polygons:
        u = uv[p.loop_indices[0]].uv
        n = H.swatch_of_uv(u[0], u[1])
        if eyev[p.index]:
            n = "eye:" + n
        if n not in names:
            names.append(n)
        idx.append(names.index(n))
    me.materials.clear()
    for n in names:
        mname = ("eye_" + n[4:]) if n.startswith("eye:") else ("sw_" + n)
        m = bpy.data.materials.get(mname) or bpy.data.materials.new(mname)
        c = H.palette_colour(n[4:] if n.startswith("eye:") else n)
        m.diffuse_color = (c[0], c[1], c[2], 1)
        me.materials.append(m)
    me.polygons.foreach_set("material_index", idx)
    L["limit_weights"](ob, 4)
    print("ASSEMBLED", champ, "tris", L["tris"](ob), "culled", culled, "materials", len(names))
    return ob


def export(champ, rig, ob, work):
    os.makedirs(work, exist_ok=True)
    path = os.path.join(work, champ + ".glb")
    rest_pose(rig)
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_animation_mode="ACTIONS",
                              export_force_sampling=True, export_frame_range=False, export_yup=True,
                              export_optimize_animation_size=False, export_image_format="NONE", export_apply=False)
    print("EXPORTED", path)
    return path


# =========================================================================================== contact sheet
def toon_materials(ob):
    ink = bpy.data.materials.new("INK_render")
    ink.use_nodes = True
    nt = ink.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs[0].default_value = (0.004, 0.003, 0.005, 1)
    nt.links.new(em.outputs[0], out.inputs[0])
    ink.use_backface_culling = True
    for m in ob.data.materials:
        c = m.diffuse_color
        m.use_nodes = True
        nt = m.node_tree
        for n in list(nt.nodes):
            nt.nodes.remove(n)
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        dif = nt.nodes.new("ShaderNodeBsdfDiffuse")
        dif.inputs[0].default_value = (1, 1, 1, 1)
        s2r = nt.nodes.new("ShaderNodeShaderToRGB")
        ramp = nt.nodes.new("ShaderNodeValToRGB")
        ramp.color_ramp.interpolation = "CONSTANT"
        e = ramp.color_ramp.elements
        e[0].position, e[0].color = 0.0, (0.58, 0.56, 0.66, 1)
        e[1].position, e[1].color = 0.30, (0.84, 0.83, 0.88, 1)
        e3 = e.new(0.62)
        e3.color = (1.0, 1.0, 1.0, 1)
        mul = nt.nodes.new("ShaderNodeMix")
        mul.data_type = "RGBA"
        mul.blend_type = "MULTIPLY"
        mul.inputs[0].default_value = 1.0
        lin = [x ** 2.2 for x in c[:3]]
        mul.inputs[6].default_value = (lin[0], lin[1], lin[2], 1)
        em = nt.nodes.new("ShaderNodeEmission")
        nt.links.new(dif.outputs[0], s2r.inputs[0])
        nt.links.new(s2r.outputs[0], ramp.inputs[0])
        nt.links.new(ramp.outputs[0], mul.inputs[7])
        nt.links.new(mul.outputs[2], em.inputs[0])
        nt.links.new(em.outputs[0], out.inputs[0])
    ob.data.materials.append(ink)
    sol = ob.modifiers.new("Ink", "SOLIDIFY")
    sol.thickness = 0.014
    sol.offset = 1.0
    sol.use_flip_normals = True
    sol.material_offset = len(ob.data.materials) - 1
    sol.use_rim = False


# (clip, frame fraction, label)
SHEET = [("Idle", 0.0, "Idle"), ("Run", 0.3, "Run"), ("Attack1", 0.42, "Attack1"), ("Attack3", 0.45, "Attack3"),
         ("CastTwoHand", 0.6, "CastTwoHand"), ("Slam", 0.55, "Slam"), ("Dash", 0.9, "Dash"), ("Wave", 0.2, "Wave")]


def render_sheet(champ, rig, ob, work):
    toon_materials(ob)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x, sc.render.resolution_y = 300, 380
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "Standard"
    w = sc.world or bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes.get("Background")
    bg.inputs[0].default_value = (0.20, 0.22, 0.24, 1)
    bg.inputs[1].default_value = 1.0
    sun = bpy.data.objects.new("Key", bpy.data.lights.new("Key", "SUN"))
    sun.data.energy = 3.0
    sun.rotation_euler = (R(40), 0, R(25))
    sc.collection.objects.link(sun)
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.type = "ORTHO"
    out = os.path.join(work, "sheet_" + champ)
    os.makedirs(out, exist_ok=True)
    views = {"game": (25, 61, 2.6), "front": (25, 8, 2.15), "back": (205, 8, 2.15)}

    def shot(view, path):
        yaw, pitch, scale = views[view]
        yr, pr = R(yaw), R(pitch)
        off = V3((math.sin(yr) * math.cos(pr), -math.cos(yr) * math.cos(pr), math.sin(pr))) * 12
        ctr = V3((0, 0, 0.95))
        cam.location = ctr + off
        cam.rotation_euler = (-off).to_track_quat("-Z", "Y").to_euler()
        cam.data.ortho_scale = scale
        sc.render.filepath = path
        bpy.ops.render.render(write_still=True)

    H.set_action(rig, bpy.data.actions["Idle"])
    sc.frame_set(0)
    shot("front", os.path.join(out, "00_front.png"))
    shot("back", os.path.join(out, "01_back.png"))
    for i, (clip, frac, label) in enumerate(SHEET):
        act = bpy.data.actions.get(clip)
        if not act:
            continue
        H.set_action(rig, act)
        a, b = H.frame_range(act)
        sc.frame_set(int(a + (b - a) * frac))
        shot("game", os.path.join(out, "%02d_%s.png" % (i + 2, label)))
    print("SHEET", out)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:]
    champ, work = argv[0], argv[1]
    sheet = "--no-sheet" not in argv
    L["MAT"] = bpy.data.materials.get("M_VendorPalette")
    rig = bpy.data.objects["HeroRig"]
    base = bpy.data.collections.get("Base")
    if base:
        for o in list(base.objects):
            bpy.data.objects.remove(o, do_unlink=True)
    rest_pose(rig)
    coll = L["new_coll"]("Hero_" + champ)
    objs = BUILD[champ](coll, rig)
    for o in objs:
        L["limit_weights"](o, 4)
    curl_fingers(rig, objs)
    ob = assemble(champ, rig, objs)
    export(champ, rig, ob, work)
    os.makedirs(os.path.join(H.HEROES, "champs"), exist_ok=True)
    H.set_action(rig, bpy.data.actions["Idle"])
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(H.HEROES, "champs", champ + ".blend"))
    if sheet:
        render_sheet(champ, rig, ob, work)
    print("DONE", champ)


if __name__ == "__main__":   # hero_bases.py imports this module for its helpers
    main()
