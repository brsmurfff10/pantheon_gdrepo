"""Pantheon Online class base bodies: one dressed body per class and frame on the shared HeroRig.

    blender -b vfx/heroes/toon_humanoid_base.blend --python vfx/heroes/scripts/hero_bases.py -- <BodyId> <work_dir>
            [--no-sheet]

BodyId = Base_<Class>_<M|F> (Guardian, Slayer, Shadow, Arcanist, Oracle). Run by roblox/tools/base_to_roblox.py.

Same base, rig and clips as the champion bodies (hero_champs.py, whose helpers this imports): the vendor kit's
parametric body on HeroRig, so every hero clip (HeroKits/HeroClips) drives these bodies unchanged.

What is new is that a body is split into REGIONS the player colours at creation (Shared/Online/HeroLook):
  * faces painted with the region swatches rg_skin, rg_p / rg_p_dk (primary outfit), rg_s / rg_s_dk (secondary),
    rg_hair / rg_hair_dk are baked GREY (light value only); in game each region is its own MeshPart whose Color is
    the chosen colour (MeshPart.Color multiplies the vertex colours);
  * every other swatch (metal, leather, the weapon, glows, eyes) keeps its baked colour (the main MeshPart);
  * head STYLES (hair, helms, hoods, veils, beards) are built separately; only the chosen one is shown.

Outputs (per body):
  <work>/<BodyId>.glb                 the core body (rig + one joined mesh, no clips; sw_<swatch> / eye_<swatch>)
  <work>/<BodyId>__<Style>.glb         one per head style (same rig)
  <work>/<BodyId>.json                styles, regions, held weapons (for the kit), the palette
  <work>/sheet_<BodyId>/*.png          body sheet frames, <work>/custom_<BodyId>/*.png customization frames
  vfx/heroes/bases/<BodyId>.blend
"""
import json
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Matrix, Quaternion, Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hero_lib as H  # noqa: E402
import hero_champs as HC  # noqa: E402

L = HC.L
MX = H.MX
R = math.radians
V3 = Vector

# Region swatches (grey: the light value; the hue comes from MeshPart.Color in game) + a few extra fixed colours.
REGION_PAL = [
    ("rg_skin", (1.0, 1.0, 1.0)), ("rg_p", (1.0, 1.0, 1.0)), ("rg_p_dk", (0.78, 0.78, 0.81)),
    ("rg_s", (1.0, 1.0, 1.0)), ("rg_s_dk", (0.78, 0.78, 0.81)), ("rg_hair", (1.0, 1.0, 1.0)),
    ("rg_hair_dk", (0.66, 0.66, 0.69)),
]
EXTRA_PAL = [
    ("bb_bronze_dk", (0.40, 0.22, 0.09)), ("bb_steel_dk", (0.46, 0.48, 0.54)), ("bb_leather_lt", (0.62, 0.48, 0.32)),
    ("bb_arcane", (0.62, 0.86, 1.00)), ("bb_ember", (1.00, 0.62, 0.22)), ("bb_wood_lt", (0.66, 0.50, 0.32)),
    ("bb_strap", (0.26, 0.19, 0.13)), ("bb_cloth_dk", (0.16, 0.15, 0.19)),
]
for _n, _c in REGION_PAL + EXTRA_PAL:
    if _n not in L["SW"]:
        L["PAL"].append((_n, _c))
L["SW"].clear()
L["SW"].update({n: i for i, (n, _) in enumerate(L["PAL"])})
assert len(L["PAL"]) <= 256, len(L["PAL"])

REGION = {"rg_skin": "Skin", "rg_p": "Primary", "rg_p_dk": "Primary", "rg_s": "Secondary", "rg_s_dk": "Secondary",
          "rg_hair": "Hair", "rg_hair_dk": "Hair"}

# Review colours (sRGB) per class: the HeroLook defaults (keep in step with Shared/Online/HeroLook.lua CLASS_DEFAULTS).
DEFAULTS = {
    "Guardian": {"Skin": (0.86, 0.62, 0.46), "Primary": (0.62, 0.14, 0.12), "Secondary": (0.90, 0.84, 0.70),
                 "Hair": (0.36, 0.23, 0.14)},
    "Slayer": {"Skin": (0.74, 0.50, 0.33), "Primary": (0.34, 0.25, 0.20), "Secondary": (0.88, 0.40, 0.14),
               "Hair": (0.12, 0.10, 0.09)},
    "Shadow": {"Skin": (0.88, 0.67, 0.52), "Primary": (0.17, 0.16, 0.25), "Secondary": (0.44, 0.27, 0.62),
               "Hair": (0.12, 0.10, 0.09)},
    "Arcanist": {"Skin": (0.88, 0.67, 0.52), "Primary": (0.20, 0.28, 0.62), "Secondary": (0.86, 0.66, 0.26),
                 "Hair": (0.85, 0.70, 0.40)},
    "Oracle": {"Skin": (0.58, 0.36, 0.25), "Primary": (0.94, 0.92, 0.86), "Secondary": (0.18, 0.52, 0.54),
               "Hair": (0.12, 0.10, 0.09)},
}
# alternative looks for the customization sheet
VARIANTS = [
    {"Skin": (0.96, 0.80, 0.68), "Primary": (0.22, 0.44, 0.30), "Secondary": (0.86, 0.66, 0.26), "Hair": (0.85, 0.70, 0.40)},
    {"Skin": (0.27, 0.21, 0.15), "Primary": (0.92, 0.91, 0.88), "Secondary": (0.66, 0.09, 0.16), "Hair": (0.93, 0.93, 0.91)},
    {"Skin": (0.63, 0.42, 0.28), "Primary": (0.13, 0.13, 0.15), "Secondary": (0.30, 0.66, 0.86), "Hair": (0.66, 0.29, 0.16)},
    {"Skin": (0.80, 0.55, 0.38), "Primary": (0.46, 0.26, 0.64), "Secondary": (0.95, 0.80, 0.40), "Hair": (0.46, 0.26, 0.64)},
]


def smooth01(a, b, x):
    return L["smooth01"](a, b, x)


# =========================================================================================== building blocks
class Prop(object):
    """A mesh built in a local frame (a bone's rest frame, or the world), one swatch per FACE."""

    def __init__(self, M=None):
        self.bm = bmesh.new()
        self.M = M if M is not None else Matrix.Identity(4)
        self.lab = []        # per face, in creation order

    def w(self, p):
        return self.M @ V3(p)

    def _label(self, faces, sw):
        for f in faces:
            f[self.layer] = 0
        for f in faces:
            self.lab_of[f] = sw

    def loft(self, rings, sw, cap_start=False, cap_end=False, wrap=True, centre=None, swfn=None):
        """rings: local points. sw: swatch, swfn(ring_index, seg_index) -> swatch overrides."""
        rw = [[self.w(p) for p in r] for r in rings]
        vs = [[self.bm.verts.new(p) for p in r] for r in rw]
        n = len(rw[0])
        out = []
        for k in range(len(vs) - 1):
            a, b = vs[k], vs[k + 1]
            for i in range(n if wrap else n - 1):
                j = (i + 1) % n
                f = self.bm.faces.new((a[i], a[j], b[j], b[i]))
                out.append((f, swfn(k, i) if swfn else sw))
        if cap_start:
            out.append((self.bm.faces.new(vs[0][::-1]), swfn(-1, 0) if swfn else sw))
        if cap_end:
            out.append((self.bm.faces.new(vs[-1]), swfn(len(vs) - 1, 0) if swfn else sw))
        cw = None if centre is None else self.w(centre)
        for f, s in out:
            f.normal_update()
            if cw is not None:
                if f.normal.dot(f.calc_center_median() - cw) < 0:
                    f.normal_flip()
            self.lab.append((f, s))
        return vs

    def ring(self, c, u, v, rx, ry, n, phase=0.0):
        c, u, v = V3(c), V3(u), V3(v)
        return [c + u * (rx * math.cos(phase + 2 * math.pi * i / n)) + v * (ry * math.sin(phase + 2 * math.pi * i / n))
                for i in range(n)]

    def tube(self, pts, radii, sw, n=6, cap=True, swfn=None, up=V3((0, 0, 1))):
        """Round tube along local points (radii per point, or (rx, ry) tuples)."""
        rings = []
        m = len(pts)
        for i, p in enumerate(pts):
            p = V3(p)
            t = (V3(pts[min(i + 1, m - 1)]) - V3(pts[max(i - 1, 0)])).normalized()
            a = (up - t * up.dot(t))
            if a.length < 1e-4:
                a = t.orthogonal()
            a.normalize()
            b = t.cross(a).normalized()
            r = radii[i] if isinstance(radii, (list, tuple)) else radii
            rx, ry = (r, r) if not isinstance(r, (list, tuple)) else r
            rings.append(self.ring(p, a, b, rx, ry, n))
        centre_pts = [self.w(p) for p in pts]
        vs = self.loft(rings, sw, cap_start=cap, cap_end=cap, swfn=swfn)
        return vs, centre_pts

    def revolve(self, c, axis, prof, n, swfn, phase=0.0):
        """Surface of revolution: prof = [(radius, height)] along axis from c; swfn(k) -> swatch for band k."""
        axis = V3(axis).normalized()
        a = axis.orthogonal().normalized()
        b = axis.cross(a).normalized()
        rings = []
        for r, h in prof:
            rings.append(self.ring(V3(c) + axis * h, a, b, max(r, 1e-4), max(r, 1e-4), n, phase))
        return self.loft(rings, None, swfn=lambda k, i: swfn(k), centre=None)

    def ball(self, c, r, sw, scale=(1, 1, 1), subdiv=2):
        g = bmesh.ops.create_icosphere(self.bm, subdivisions=subdiv, radius=1.0)
        S = Matrix.Diagonal((r * scale[0], r * scale[1], r * scale[2], 1))
        bmesh.ops.transform(self.bm, matrix=self.M @ Matrix.Translation(V3(c)) @ S, verts=g["verts"])
        fs = {f for v in g["verts"] for f in v.link_faces}
        for f in fs:
            self.lab.append((f, sw))

    def fix_normals(self):
        """Recompute normals outward per connected piece."""
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces[:])

    def add(self, K, name, weights, sharp=40, recalc=True):
        if recalc:
            self.fix_normals()
        bmesh.ops.triangulate(self.bm, faces=self.bm.faces[:], quad_method="ALTERNATE")
        # label lookup by face centre (triangulation keeps the face centres inside the source faces)
        self.bm.faces.ensure_lookup_table()
        ob = K.add(self.bm.copy(), name, "grey", weights, sharp=sharp)
        return ob, self

    def rule_for(self, ob):
        """A swatch rule: the label of the source face nearest each (triangulated) face centre."""
        kd = KDTree(len(self.lab))
        labs = []
        for k, (f, s) in enumerate(self.lab):
            if not f.is_valid:
                labs.append(s)
                kd.insert(V3((1e6, 1e6, 1e6 + k)), k)
                continue
            kd.insert(f.calc_center_median(), k)
            labs.append(s)
        kd.balance()
        return lambda c, n: labs[kd.find(c)[1]]


def prop_add(K, prop, name, weights, sharp=40):
    """Builds the prop's mesh and sets its swatch rule (by the labelled source faces)."""
    prop.fix_normals()
    # label table before triangulation
    kd = KDTree(max(1, len(prop.lab)))
    labs = []
    for k, (f, s) in enumerate(prop.lab):
        kd.insert(f.calc_center_median(), k)
        labs.append(s)
    kd.balance()
    bm = prop.bm
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="ALTERNATE")
    ob = K.add(bm, name, "grey", weights, sharp=sharp)
    rule = (lambda c, n: labs[kd.find(c)[1]]) if labs else "grey"
    for i, (o, sw, wt, tight) in enumerate(K.items):
        if o is ob:
            K.items[i] = (o, rule, wt, tight)
    return ob


def bone_frame(rig, bone, axis=None):
    M = rig.data.bones[MX + bone].matrix_local.copy()
    if axis is not None:
        M = M @ V3((0, 1, 0)).rotation_difference(V3(axis).normalized()).to_matrix().to_4x4()
    return M


def lip(bm, depth):
    """Extrude a shell's open border inward along the vertex normals: its edge reads as a thick plate."""
    bm.normal_update()
    edges = [e for e in bm.edges if e.is_boundary]
    if not edges:
        return
    nrm = {}
    for e in edges:
        for v in e.verts:
            nrm[v.co.to_tuple(6)] = v.normal.copy()
    ext = bmesh.ops.extrude_edge_only(bm, edges=edges)
    for v in [g for g in ext["geom"] if isinstance(g, bmesh.types.BMVert)]:
        n = nrm.get(v.co.to_tuple(6))
        if n is not None:
            v.co -= n * depth


def shell(K, keep, offset, rule, name, tight=True, extra=None, seed=0, depth=0.0, sharp=32, noise=0.0015,
          smooth_edge=3):
    bm = L["dup_region"](K.body, keep, offset, extra)
    if smooth_edge:
        L["smooth_boundary"](bm, smooth_edge)
    if noise:
        L["facet"](bm, noise, seed or 7, tri=False)
    if depth:
        lip(bm, depth)
    return K.add(bm, name, rule, sharp=sharp, tight=tight)


def gauss2(dx, dz, s):
    return math.exp(-(dx * dx + dz * dz) / (s * s))


# ------------------------------------------------------------------------------------ armour pieces
def muscle_cuirass(K, sw, dk, female, z_lo=1.00, off=0.036, name="Cuirass"):
    def extra(co):
        e = 0.0
        if co.y < 0:
            if not female:
                for s in (-1, 1):
                    e += 0.010 * gauss2(co.x - s * 0.075, co.z - 1.355, 0.055)
                for z in (1.22, 1.15):
                    for s in (-1, 1):
                        e += 0.004 * gauss2(co.x - s * 0.035, co.z - z, 0.03)
            e += 0.006 * smooth01(1.10, 1.02, co.z)       # flared lower edge
        return e

    def rule(c, n):
        if c.z < z_lo + 0.035:
            return dk                                       # the rolled lower rim
        if abs(c.x) < 0.012 and c.y < 0 and c.z < 1.40:
            return dk                                       # the sternum line
        return sw if (n.y < -0.15 or n.z > 0.45 or c.y < -0.02) else dk
    return shell(K, lambda c: z_lo < c.z < 1.47 and abs(c.x) < 0.25 and not (c.z > 1.44 and abs(c.x) < 0.09),
                 off, rule, name, extra=extra, seed=31, depth=0.014, noise=0.0008)


def pauldron_lames(K, sw, dk, trim, side=(1, -1), n=3, scale=1.0, name="Pauldrons", z_cut=1.395):
    """Stacked plates over the shoulder and down the upper arm (T-pose: the arm runs along x), each a copy of the
    body's shoulder skin pushed out (so they ride the shoulder / arm weights) with a thick rim; the lowest lame is
    trimmed with `trim`."""
    out = []
    for s in side:
        for k in range(n):
            x0 = 0.125 + 0.042 * k * scale
            x1 = 0.235 + 0.042 * k * scale + 0.02 * scale
            off = (0.050 - 0.008 * k) * scale + 0.012
            zc = z_cut - 0.012 * k

            def keep(c, s=s, x0=x0, x1=x1, zc=zc):
                return x0 < c.x * s < x1 and c.z > zc - 0.10 * max(0.0, (c.x * s - 0.20)) * 0 and c.z > zc

            def rule(c, n_, s=s, x1=x1, k=k):
                edge = c.x * s > x1 - 0.022
                if edge:
                    return trim if k == n - 1 else dk
                return sw if n_.z > -0.2 else dk
            out.append(shell(K, keep, off, rule, f"{name}{'L' if s > 0 else 'R'}{k}", tight=False, seed=40 + k,
                             depth=0.016, noise=0.0006))
    return out


def greaves(K, sw, dk, z0=0.14, z1=0.48):
    return shell(K, lambda c: z0 < c.z < z1 and abs(c.x) < 0.3 and c.y < 0.04, 0.018,
                 lambda c, n: sw if n.y < -0.3 else dk, "Greaves", seed=51, depth=0.010)


def bracers(K, sw, dk, x0=0.46, x1=0.64, off=0.016, name="Bracers"):
    return shell(K, lambda c: x0 < abs(c.x) < x1 and c.z > 1.30, off,
                 lambda c, n: dk if (abs(c.x) < x0 + 0.018 or abs(c.x) > x1 - 0.018) else sw, name, seed=53,
                 depth=0.010)


def gorget(K, objs, sw, z=1.47, name="Collar", half=0.15):
    # only the neck and the trapezius within `half` of the middle: in the T-pose the arms run out at this height,
    # and a ring fitted to them grew spokes down the arms (Shadow's scarf streaked the sleeves)
    bv = L["bvh_of"](objs, keep=lambda c: c.z > 1.36 and abs(c.x) < half)
    bm = bmesh.new()
    L["band"](bm, bv, V3((0, 0.012, z)), V3((0, 0.05, 1)).normalized(), 22, 0.006, 0.020, 0.010, inset=0.010,
              reach=0.26)
    return K.add(bm, name, sw, sharp=40)


def strap(K, objs, a, b, sw, w=0.024, th=0.007, name="Strap", side=V3((0, 1, 0)), arc=None):
    bv = L["bvh_of"](objs)
    bm = bmesh.new()
    L["strap_loop"](bm, bv, V3(a), V3(b), w, th, side=side, arc=arc)
    return K.add(bm, name, sw, sharp=45)


def strips(K, under_objs, z_top, z_hem, n, sw_fn, margin=0.04, flare=1.12, name="Pteruges", seed=13, split=True,
           fold=0.0):
    bm, wm = L["skirt_bm"](L["bvh_of"](under_objs), z_top, z_hem, flare, fold, N=n, mid_rings=2, split=split,
                           seed=seed, margin=margin, twist=0.0, hem_wave=0.0)
    return K.add(bm, name, sw_fn, sharp=20, wmap=wm)


# ------------------------------------------------------------------------------------ head pieces
HEAD_C = L["HEAD_C"]


def head_shell(keep, inflate, extra=None, noise=0.0, depth=0.012, seed=5):
    """A shell over the vendor head (build_head_bm), keep(rel) on face centres in head-relative coordinates
    (x right, y back, z up; -1..1 over the head), pushed out by inflate (+extra(rel, v))."""
    bm = L["build_head_bm"]()
    rel = {v: L["head_rel"](v.co) for v in bm.verts}

    def k(f):
        c = sum((rel[v] for v in f.verts), V3()) / len(f.verts)
        return keep(c)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if not k(f)], context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    L["smooth_boundary"](bm, 5)
    for v in bm.verts:
        r = rel[v]
        n = (v.co - HEAD_C).normalized()
        v.co += n * inflate
        if extra:
            extra(r, v)
    if noise:
        L["noise_along_normals"](bm, noise, seed)
    if depth:
        L["thicken_lip"](bm, depth, HEAD_C)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def hair_weights(p):
    return HC.long_weights(p)


def hair_style(K, kind, seed=1, sw="rg_hair", dk="rg_hair_dk"):
    rule = lambda c, n: dk if n.z < -0.5 else sw
    S = L["hair_shell"]
    if kind == "crop":
        hb = S(hl_front=0.70, temple=-0.24, nape=-0.55, base=0.006, top=0.008, back=0.008, side=0.005, noise=0.004,
               tufts=14, tuft_amt=(0.004, 0.009), lift=0.006, seed=seed)
        return [K.add(hb, "Hair", rule, "head", sharp=30)]
    if kind == "swept":
        hb = S(hl_front=0.68, temple=-0.22, nape=-0.60, base=0.010, top=0.020, back=0.016, side=0.010, noise=0.006,
               tufts=16, tuft_amt=(0.006, 0.014), lift=0.022, seed=seed)
        return [K.add(hb, "Hair", rule, "head", sharp=30)]
    if kind == "shaggy":
        hb = S(hl_front=0.60, temple=-0.05, nape=-0.85, base=0.012, top=0.020, back=0.026, side=0.020, noise=0.012,
               tufts=22, tuft_amt=(0.010, 0.022), lift=0.010, seed=seed)
        return [K.add(hb, "Hair", rule, "head", sharp=30)]
    if kind == "undercut":
        hb = S(hl_front=0.70, temple=-0.24, nape=-0.50, base=0.003, top=0.002, back=0.003, side=0.002, noise=0.0,
               tufts=0, lift=0.0, seed=seed)
        ob = K.add(hb, "HairShaved", "rg_hair_dk", "head", sharp=30)
        top = S(keep_extra=lambda c: c.z > 0.25 and abs(c.x) < 0.45, base=0.012, top=0.030, back=0.012, side=0.004,
                noise=0.008, tufts=14, tuft_amt=(0.012, 0.024), tuft_zmin=0.2, lift=0.03, seed=seed + 3)
        return [ob, K.add(top, "Hair", rule, "head", sharp=30)]
    if kind in ("long", "ponytail", "braid", "bun", "topknot", "braids2", "long_loose"):
        hb = S(hl_front=0.64, temple=-0.10, nape=-0.70, base=0.010, top=0.014, back=0.018, side=0.014, noise=0.006,
               tufts=12, tuft_amt=(0.006, 0.012), lift=0.004, seed=seed)
        out = [K.add(hb, "Hair", rule, "head", sharp=30)]
        P = Prop()
        if kind in ("long", "long_loose"):
            # a lofted fall of hair down the back: wide at the nape, tapering to points at the shoulder blades
            zs = [1.70, 1.62, 1.54, 1.46, 1.38, 1.30] if kind == "long" else [1.70, 1.60, 1.50, 1.40, 1.30, 1.22]
            rings = []
            for k, z in enumerate(zs):
                t = k / (len(zs) - 1)
                wx = 0.115 - 0.02 * t + 0.01 * math.sin(t * 3)
                d = 0.075 + 0.018 * t
                ring = []
                for i in range(12):
                    a = math.pi * (i / 11)                                   # half ring round the back
                    zig = 0.012 * t * (1 if i % 2 else -1)
                    ring.append(V3((-math.cos(a) * (wx + zig), 0.03 + math.sin(a) * (d + zig), z - (0.03 * t if i % 2 else 0))))
                rings.append(ring)
            P.loft(rings, sw, wrap=False, swfn=lambda k, i: dk if k == len(zs) - 2 else sw)
            inner = [[p + V3((0, -0.012, 0)) for p in r] for r in rings]
            P.loft(inner[::-1], dk, wrap=False)
            out.append(prop_add(K, P, "HairFall", hair_weights, sharp=30))
        elif kind == "ponytail":
            pts = [V3((0, 0.095, 1.74)), V3((0, 0.135, 1.72)), V3((0, 0.165, 1.66)), V3((0, 0.175, 1.58)),
                   V3((0, 0.17, 1.50)), V3((0, 0.16, 1.42)), V3((0, 0.15, 1.35))]
            rr = [0.030, 0.034, 0.036, 0.034, 0.030, 0.022, 0.006]
            P.tube(pts, [(r, r * 0.8) for r in rr], sw, n=7, up=V3((1, 0, 0)))
            P.ball(V3((0, 0.105, 1.74)), 0.024, "leather_dk", scale=(1.2, 0.9, 0.9), subdiv=1)
            out.append(prop_add(K, P, "Ponytail", hair_weights, sharp=35))
        elif kind == "braid":
            pts = [V3((0, 0.10 + 0.02 * math.sin(t * 2), 1.68 - 0.50 * t)) for t in [i / 9 for i in range(10)]]
            for i in range(len(pts) - 1):
                a, b = pts[i], pts[i + 1]
                m = (a + b) * 0.5
                r = 0.028 * (1 - 0.4 * i / len(pts))
                P.ball(m, r, sw if i % 2 else dk, scale=(1.0, 0.8, 1.9), subdiv=1)
            P.ball(pts[-1] - V3((0, 0, 0.02)), 0.018, "leather_dk", scale=(1, 1, 1.2), subdiv=1)
            out.append(prop_add(K, P, "Braid", hair_weights, sharp=35))
        elif kind == "braids2":
            for s in (-1, 1):
                pts = [V3((s * (0.090 + 0.035 * t), -0.01 - 0.045 * t, 1.62 - 0.42 * t)) for t in [i / 8 for i in range(9)]]
                for i in range(len(pts) - 1):
                    m = (pts[i] + pts[i + 1]) * 0.5
                    P.ball(m, 0.022 * (1 - 0.35 * i / 8), sw if i % 2 else dk, scale=(1, 0.85, 1.8), subdiv=1)
            out.append(prop_add(K, P, "Braids", hair_weights, sharp=35))
        elif kind in ("bun", "topknot"):
            hbv = BVHTree.FromBMesh(hb.copy()) if False else None
            c = HEAD_C + (V3((0, 0.105, 0.085)) if kind == "bun" else V3((0, 0.035, 0.150)))
            sz = (0.060, 0.050, 0.052) if kind == "bun" else (0.034, 0.036, 0.048)
            P.ball(c, 1.0, sw, scale=sz, subdiv=2)
            for k in range(5 if kind == "bun" else 3):
                a = 2 * math.pi * k / 5
                P.ball(c + V3((math.cos(a) * sz[0] * 0.6, math.sin(a) * sz[1] * 0.5, sz[2] * 0.55)), 1.0, sw,
                       scale=(sz[0] * 0.45, sz[1] * 0.45, sz[2] * 0.4), subdiv=1)
            if kind == "topknot":
                P.tube([c - V3((0, 0, 0.035)), c - V3((0, 0, 0.020))], 0.026, "rg_s", n=8)
            out.append(prop_add(K, P, "Knot", "head", sharp=35))
        return out
    raise ValueError(kind)


def beard_style(K, kind, seed=3):
    p = {"short": dict(top=-0.40, side_rise=0.34, back_lim=0.03, inflate=0.010, tip=0.045, fwd=0.012, taper=0.30),
         "full": dict(top=-0.36, side_rise=0.36, back_lim=0.05, inflate=0.013, tip=0.10, fwd=0.035, taper=0.36),
         "stubble": dict(top=-0.30, side_rise=0.34, back_lim=0.04, inflate=0.0035, tip=0.0, fwd=0.0, taper=0.12,
                         noise=0.0012, lip=0.003)}[kind]
    bb = L["beard_bm"](seed=seed, **p)
    if kind == "stubble":
        return [K.add(bb, "Stubble", lambda c, n: "rg_skin" if (c - HEAD_C).dot(n) < 0 else "rg_hair_dk", "head",
                      sharp=35)]
    bbv = BVHTree.FromBMesh(bb)
    out = [K.add(bb, "Beard", lambda c, n: ("rg_skin" if (c - HEAD_C).dot(n) < 0 else "rg_hair_dk" if n.z < -0.5
                                             else "rg_hair"), "head", sharp=30)]
    mb, mz = L["moustache_bm"](K.head_bvh, bbv, droop=0.008, thick=0.011)
    out.append(K.add(mb, "Moustache", lambda c, n: "mouth" if abs(c.z - mz) < 0.0045 and abs(c.x) < 0.016 and n.y < -0.5
                     else "rg_hair", "head", sharp=45))
    return out


def head_band(K, sw, z=0.080, tilt=-0.30, w=0.012, bulge=0.006, name="Headband", tails=False):
    bm = bmesh.new()
    L["band"](bm, K.head_bvh, HEAD_C + V3((0, 0, z)), V3((0, tilt, 1)).normalized(), 18, 0.012, w, bulge, reach=0.3)
    out = [K.add(bm, name, sw, "head", sharp=40)]
    if tails:
        P = Prop()
        for s in (-1, 1):
            pts = [HEAD_C + V3((s * 0.025, 0.125, z + 0.01)), HEAD_C + V3((s * 0.05, 0.17, z - 0.06)),
                   HEAD_C + V3((s * 0.07, 0.19, z - 0.16))]
            P.tube(pts, [(0.014, 0.004), (0.016, 0.004), (0.010, 0.003)], sw, n=4, up=V3((0, 1, 0)))
        out.append(prop_add(K, P, name + "Tails", hair_weights, sharp=40))
    return out


def hood_style(K, sw="rg_p", dk="rg_p_dk", inflate=0.032, cowl=0.075, point=0.07, open_w=0.70, name="Hood"):
    hb = L["hood_bm"](inflate=inflate, cowl=cowl, point=point, open_w=open_w)
    return [K.add(hb, name, L["cloth"](sw, dk), "hood", sharp=25)]


def deep_cowl(K, sw="rg_p", dk="rg_p_dk", trim="rg_s"):
    """Arcanist (M) hood: a deep, heavy cowl -- wide, a narrow face opening shadowing the face, a low rounded point --
    over a heavy shoulder mantle that wraps the shoulders and the upper chest (trimmed in the secondary colour)."""
    hb = L["hood_bm"](inflate=0.046, cowl=0.060, point=0.035, open_w=0.62, open_top=0.70, open_bot=-0.80, seed=27)
    out = [K.add(hb, "Cowl", L["cloth"](sw, dk), "hood", sharp=25)]
    tb = L["bvh_of"]([K.body], keep=lambda c: abs(c.x) < 0.26)
    # rides OUTSIDE the robe's own high mantle (cape r_add 0.04, shoulder 0.07): the core can't be hidden by a style
    bm = L["cape_loft"](tb, 1.55, (1.55, 1.49, 1.39, 1.28, 1.19), -45, 225, 22, shoulder=0.105, flare=0.16, fold=0.012,
                        r_add=0.065)
    out.append(K.add(bm, "CowlMantle", lambda c, n: trim if c.z < 1.215 else (sw if n.z > -0.3 else dk),
                     L["cape_weights"], sharp=25))
    return out


def swept_hood(K, sw="rg_p", dk="rg_p_dk", seed=0):
    """Arcanist (F) hood: a light hood swept back off the crown -- the hair shows at the brow and temples, the rim
    rides the top of the head and the cloth falls in a soft peak down the back; no cowl on the shoulders."""
    hair = hair_style(K, "crop", seed=seed or 519)                # thin: only the brow and temples show
    hb = L["hood_bm"](inflate=0.036, cowl=0.050, point=0.0, open_w=0.90, open_top=1.2, open_bot=-1.0, seed=29)
    for v in hb.verts:
        r = L["head_rel"](v.co)
        k = max(0.0, 0.35 - r.y) / 1.35                          # 1 at the face rim, 0 at the back
        v.co.y += 0.032 * k                                       # the rim slides back over the crown
        if r.y > 0.2 and r.z < 0.2:                               # the back falls in a soft peak toward the nape
            t = (r.y - 0.2) * max(0.0, 0.2 - r.z)
            v.co.y += 0.05 * t
            v.co.z -= 0.08 * t
    return hair + [K.add(hb, "SweptHood", L["cloth"](sw, dk), "hood", sharp=25)]


def lower_mask(K, sw, name="Mask", top=-0.05, inflate=0.010):
    """Cloth over the lower face, nose to chin, wrapping to the ears."""
    bm = head_shell(lambda c: c.z < top and c.y < 0.35 and c.z > -1.05, inflate, depth=0.006,
                    extra=lambda r, v: setattr(v, "co", v.co + V3((0, 0, -0.012 * max(0, -r.z - 0.75)))))
    return [K.add(bm, name, lambda c, n: sw if n.z > -0.4 else "bb_cloth_dk", "head", sharp=30)]


def corinthian_helm(K, crest_sw="rg_s", crest_dk="rg_s_dk", metal="bronze", metal_dk="bb_bronze_dk"):
    def keep(c):
        face = c.y < -0.25
        if face and abs(c.x) < 0.24 and -0.70 < c.z < 0.20:     # the T: nose / mouth opening
            return False
        if face and abs(c.x) < 0.62 and -0.05 < c.z < 0.22:     # the eye slits
            return False
        return c.z > -1.15

    def extra(r, v):
        if r.z < -0.4:                                            # cheek guards flare out a little and down
            v.co += V3((v.co.x - HEAD_C.x, 0, 0)).normalized() * 0.010 * smooth01(-0.4, -1.0, r.z)
            v.co.z -= 0.025 * smooth01(-0.5, -1.0, r.z)
        if r.y > 0.4 and r.z < -0.2:                              # the neck guard flares back
            v.co.y += 0.025 * smooth01(-0.2, -0.9, r.z)
        if r.z > 0.5:
            v.co.z += 0.008 * (r.z - 0.5)

    bm = head_shell(keep, 0.026, extra=extra, depth=0.014, noise=0.0)
    rel_rule = lambda c, n: metal if n.z > -0.35 else metal_dk
    out = [K.add(bm, "Helm", rel_rule, "head", sharp=35)]
    # brow ridge band + nose guard
    P = Prop()
    P.tube([HEAD_C + V3((0, -0.142, 0.030)), HEAD_C + V3((0, -0.147, -0.020)), HEAD_C + V3((0, -0.145, -0.055))],
           [(0.013, 0.006), (0.012, 0.006), (0.010, 0.005)], metal, n=6, up=V3((0, -1, 0)))
    # transverse-free crest: a fin on a holder, front to back over the crown
    path = []
    for i in range(11):
        t = i / 10
        a = R(-70 + 160 * t)
        path.append(HEAD_C + V3((0, -math.cos(R(90) - a) * 0.0 + math.sin(a) * 0.150, math.cos(a) * 0.168 + 0.02)))
    rings_h, rings_f = [], []
    for i, p in enumerate(path):
        t = i / 10
        out_d = (p - HEAD_C).normalized()
        h = 0.020 + 0.105 * math.sin(math.pi * min(1.0, t * 1.08)) ** 0.7
        tail = 0.05 * smooth01(0.6, 1.0, t)
        w = 0.016 * (1 - 0.4 * abs(t - 0.45))
        base = p + out_d * 0.004
        top = base + out_d * h + V3((0, tail, -tail * 0.6))
        rings_f.append([base + V3((-w, 0, 0)), base + V3((w, 0, 0)), top + V3((w * 0.7, 0, 0)), top + V3((-w * 0.7, 0, 0))])
        rings_h.append([base + V3((-0.012, 0, -0.006)), base + V3((0.012, 0, -0.006)), base + V3((0.012, 0, 0.012)),
                        base + V3((-0.012, 0, 0.012))])
    P.loft(rings_f, crest_sw, cap_start=True, cap_end=True,
           swfn=lambda k, i: crest_dk if i == 3 or k in (-1, len(rings_f) - 1) else (crest_sw if i != 0 else crest_dk))
    P.loft(rings_h, metal_dk, cap_start=True, cap_end=True)
    out.append(prop_add(K, P, "Crest", "head", sharp=35))
    return out


def laurel(K, sw="gold", dk="gold_dk", z=0.050, n=14, name="Laurel"):
    P = Prop()
    for side in (-1, 1):
        for k in range(n // 2):
            t = k / (n // 2 - 1)
            a = math.pi * (0.08 + 0.80 * t)
            d = V3((side * math.sin(a), -math.cos(a), 0))
            c = HEAD_C + V3((d.x * 0.112, d.y * 0.128 + 0.004, z - 0.02 * t))
            tg = V3((side * math.cos(a), math.sin(a), 0)).normalized()
            out_d = (c - HEAD_C).normalized()
            for up in (1, -1):
                leaf_c = c + out_d * 0.008 + V3((0, 0, up * 0.012))
                M = Matrix((tg, out_d, V3((0, 0, 1)))).transposed()
                g = bmesh.ops.create_icosphere(P.bm, subdivisions=1, radius=1.0)
                rot = Matrix.Rotation(R(up * 38), 3, "X") @ Matrix.Rotation(R(-25), 3, "Z")
                bmesh.ops.transform(P.bm, matrix=Matrix.Translation(leaf_c) @ (M @ rot).to_4x4() @
                                    Matrix.Diagonal((0.030, 0.0035, 0.011, 1)), verts=g["verts"])
                for f in {f for v in g["verts"] for f in v.link_faces}:
                    P.lab.append((f, sw if up > 0 else dk))
    return [prop_add(K, P, name, "head", sharp=50)]


def circlet(K, sw="gold", gem="bb_arcane", z=0.058, tilt=-0.30):
    out = head_band(K, sw, z=z, tilt=tilt, w=0.009, bulge=0.005, name="Circlet")
    P = Prop()
    c = HEAD_C + V3((0, -0.140, z + 0.045))
    P.ball(c, 0.016, gem, scale=(1.0, 0.6, 1.4), subdiv=1)
    P.ball(c + V3((0, 0.004, 0)), 0.024, sw, scale=(1.0, 0.4, 1.3), subdiv=1)
    out.append(prop_add(K, P, "CircletGem", "head", sharp=40))
    return out


def veil(K, sw="rg_s", dk="rg_s_dk"):
    hb = L["hood_bm"](inflate=0.024, cowl=0.05, point=0.0, open_w=0.82, open_top=0.86, open_bot=-1.0)
    out = [K.add(hb, "Veil", L["cloth"](sw, dk), "hood", sharp=25)]
    # the drape down the back to the shoulder blades
    P = Prop()
    rings = []
    zs = [1.72, 1.62, 1.50, 1.38, 1.26, 1.16]
    for k, z in enumerate(zs):
        t = k / (len(zs) - 1)
        wx = 0.12 + 0.07 * t
        d = 0.10 + 0.05 * t
        ring = []
        for i in range(13):
            a = math.pi * i / 12
            zig = 0.010 * t * (1 if (i + k) % 2 else -1)
            ring.append(V3((-math.cos(a) * (wx + zig), 0.025 + math.sin(a) * (d + zig), z)))
        rings.append(ring)
    P.loft(rings, sw, wrap=False, swfn=lambda k, i: dk if k == len(zs) - 2 else sw)
    P.loft([[p + V3((0, -0.008, 0)) for p in r] for r in rings][::-1], dk, wrap=False)
    out.append(prop_add(K, P, "VeilDrape", hair_weights, sharp=25))
    return out


# ------------------------------------------------------------------------------------ weapons (Weapon bone: +Y grip)
def blade(P, y0, length, width, thick, sw, spine_sw=None, curve=0.0, leaf=0.0, tip=0.16, n=10, fuller=None):
    """A blade along +Y: diamond section (edge, spine, edge, spine), a leaf swell, an optional curve toward +X."""
    rings = []
    for i in range(n + 1):
        t = i / n
        y = y0 + length * t
        w = width * (1 + leaf * math.sin(math.pi * min(1.0, t / 0.82)))
        w *= min(1.0, (1.0 - t) / tip) ** 0.75 if t > 1 - tip else 1.0
        w = max(w, 0.0015)
        th = max(thick * (0.4 + 0.6 * (1 - t)), 0.0012)
        x = curve * (t * t) * length
        rings.append([V3((x + w, y, 0)), V3((x, y, th)), V3((x - w, y, 0)), V3((x, y, -th))])

    def swf(k, i):
        if fuller and 0 < k < n * 0.75 and i in (0, 1):
            return fuller
        return sw if i in (0, 3) else (spine_sw or sw)
    P.loft(rings, sw, cap_start=True, swfn=swf)


def grip(P, y0, y1, r, sw, wrap_sw=None, bands=4):
    P.tube([V3((0, y0, 0)), V3((0, y1, 0))], r, sw, n=8)
    if wrap_sw:
        for k in range(bands):
            y = y0 + (y1 - y0) * (k + 0.5) / bands
            P.tube([V3((0, y - 0.007, 0)), V3((0, y + 0.007, 0))], r * 1.18, wrap_sw, n=8)


def guard(P, y, half, r, sw, curl=0.0):
    pts = [V3((-half, y - curl, 0)), V3((-half * 0.5, y, 0)), V3((0, y + 0.004, 0)), V3((half * 0.5, y, 0)),
           V3((half, y - curl, 0))]
    P.tube(pts, [r * 0.7, r, r * 1.25, r, r * 0.7], sw, n=6, up=V3((0, 0, 1)))


def sword_xiphos(rig, K, name="Sword"):
    P = Prop(bone_frame(rig, "Weapon"))
    grip(P, -0.07, 0.07, 0.015, "leather_dk", "bronze", bands=3)
    P.ball(V3((0, -0.085, 0)), 0.024, "bronze", scale=(1, 0.8, 1), subdiv=2)
    guard(P, 0.08, 0.065, 0.014, "bronze", curl=-0.01)
    blade(P, 0.085, 0.56, 0.030, 0.007, "steel", "bb_steel_dk", leaf=0.30, tip=0.22, n=12, fuller="bb_steel_dk")
    return prop_add(K, P, name, lambda p: {"Weapon": 1.0})


def greatsword(rig, K, name="Greatsword"):
    P = Prop(bone_frame(rig, "Weapon"))
    grip(P, -0.26, 0.07, 0.017, "leather_dk", "bb_strap", bands=6)
    P.ball(V3((0, -0.285, 0)), 0.030, "iron", scale=(1, 0.9, 1), subdiv=2)
    guard(P, 0.085, 0.15, 0.020, "iron", curl=0.035)
    P.ball(V3((0, 0.09, 0)), 0.032, "iron_dk", scale=(1.3, 0.8, 0.8), subdiv=2)
    blade(P, 0.10, 1.02, 0.060, 0.011, "steel", "bb_steel_dk", leaf=0.06, tip=0.13, n=14, fuller="bb_steel_dk")
    return prop_add(K, P, name, lambda p: {"Weapon": 1.0})


def dagger(rig, K, bone, name):
    P = Prop(bone_frame(rig, bone))
    grip(P, -0.05, 0.06, 0.013, "bb_cloth_dk", "rg_s", bands=3)
    P.ball(V3((0, -0.065, 0)), 0.017, "silver", scale=(1, 0.9, 1), subdiv=1)
    guard(P, 0.068, 0.040, 0.010, "silver", curl=0.012)
    blade(P, 0.072, 0.30, 0.024, 0.006, "silver", "iron", curve=0.10, leaf=0.12, tip=0.30, n=10)
    return prop_add(K, P, name, lambda p, b=bone: {b: 1.0})


def arcane_staff(rig, K, name="Staff"):
    up = HC.idle_up(rig, "Weapon")
    P = Prop(bone_frame(rig, "Weapon", up))
    rnd = random.Random(7)
    # gnarled shaft: a twisting 7-sided loft with knots
    pts, rr = [], []
    for i in range(15):
        t = i / 14
        y = -0.55 + 1.70 * t
        pts.append(V3((0.008 * math.sin(t * 9.0), y, 0.008 * math.cos(t * 7.0))))
        rr.append(0.019 * (1.0 - 0.25 * t) + (0.006 if i in (4, 9) else 0.0))
    P.tube(pts, rr, "wood_dk", n=7, swfn=lambda k, i: "bb_wood_lt" if (k + i) % 5 == 0 else "wood_dk")
    top = pts[-1]
    # three curling prongs cradle the crystal
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.3
        d = V3((math.cos(a), 0, math.sin(a)))
        ps = [top + V3((0, -0.02, 0)) + d * 0.012]
        for j in range(1, 6):
            u = j / 5
            ps.append(top + d * (0.020 + 0.055 * math.sin(math.pi * u * 0.85)) + V3((0, 0.05 + 0.16 * u, 0)) - d * 0.03 * u * u)
        P.tube(ps, [0.012, 0.012, 0.011, 0.009, 0.006, 0.002], "wood_dk", n=5)
    c = top + V3((0, 0.12, 0))
    g = bmesh.ops.create_icosphere(P.bm, subdivisions=1, radius=1.0)
    bmesh.ops.transform(P.bm, matrix=P.M @ Matrix.Translation(c) @ Matrix.Diagonal((0.042, 0.075, 0.042, 1)),
                        verts=g["verts"])
    for f in {f for v in g["verts"] for f in v.link_faces}:
        P.lab.append((f, "bb_arcane"))
    # gold collar bands
    for y in (top.y - 0.03, -0.12):
        P.tube([V3((0, y - 0.012, 0)), V3((0, y + 0.012, 0))], 0.025, "gold", n=8)
    return prop_add(K, P, name, lambda p: {"Weapon": 1.0}), up


def censer(rig, K, name="Censer"):
    up = HC.idle_up(rig, "Weapon", (0.0, 0.0, 1.0))
    P = Prop(bone_frame(rig, "Weapon", up))     # +Y = world up in the idle: the censer hangs along -Y
    P.tube([V3((0, -0.02, 0)), V3((0, 0.03, 0))], 0.022, "gold", n=8)        # the ring in the fist
    bowl_c = V3((0, -0.36, 0))
    for k in range(3):
        a = 2 * math.pi * k / 3
        tgt = bowl_c + V3((math.cos(a) * 0.055, 0.045, math.sin(a) * 0.055))
        P.tube([V3((0, -0.02, 0)), tgt], 0.0035, "gold_dk", n=3, cap=False)
    prof = [(0.004, -0.085), (0.040, -0.075), (0.066, -0.045), (0.072, -0.010), (0.070, 0.005), (0.074, 0.012),
            (0.072, 0.030), (0.055, 0.050), (0.030, 0.068), (0.010, 0.080), (0.016, 0.096), (0.002, 0.11)]

    def band(k):
        if k in (3, 4):
            return "bb_ember"                       # the pierced band: embers showing through
        if k == 5:
            return "gold"
        return "bronze" if k < 5 else "gold_dk"
    P.revolve(bowl_c, (0, 1, 0), prof, 12, band)
    return prop_add(K, P, name, lambda p: {"Weapon": 1.0}), up


def hoplite_shield(rig, K, face="rg_s", rim="bronze", rim_dk="bb_bronze_dk", emblem="rg_p", r=0.34, name="Shield"):
    """A dished aspis on the left forearm (rigid to it): in the T-pose its face looks up (+Z) -- the outer side of the
    arm once it hangs -- held a little off the forearm."""
    fa = rig.data.bones[MX + "LeftForeArm"]
    a, b = fa.head_local, fa.tail_local
    c = a.lerp(b, 0.42) + V3((0, 0.0, 0.085))
    M = Matrix.Translation(c) @ Matrix(((1, 0, 0), (0, 1, 0), (0, 0, 1))).to_4x4()
    P = Prop(M)
    # local: z = out of the face, x = along the forearm
    N = 28
    prof = [(0.0, 0.070), (0.06, 0.068), (0.14, 0.058), (0.22, 0.040), (0.28, 0.020), (r - 0.035, 0.006),
            (r - 0.030, 0.014), (r, 0.012), (r + 0.004, 0.0), (r - 0.010, -0.010), (r - 0.04, -0.004)]

    def sw(k, i):
        ang = 2 * math.pi * (i + 0.5) / N
        if k >= 5:
            return rim if k != 8 else rim_dk
        if k == 4:
            return rim_dk
        # emblem: a ring band + eight rays (painted)
        if k == 2 and i % 2 == 0:
            return emblem
        if k == 3:
            return emblem
        if k <= 1:
            return rim
        return face
    rings = []
    for rad, h in prof:
        rings.append([V3((math.cos(2 * math.pi * i / N) * rad * 1.0, math.sin(2 * math.pi * i / N) * rad, h)) for i in range(N)])
    P.loft(rings, face, swfn=sw)
    # the boss
    P.ball(V3((0, 0, 0.074)), 0.055, rim, scale=(1, 1, 0.45), subdiv=2)
    return prop_add(K, P, name, lambda p: {"LeftForeArm": 1.0})


def tome(K, at, sw="rg_s", page="cream", name="Tome", bone="Hips"):
    P = Prop()
    c = V3(at)
    rot = Matrix.Rotation(R(12), 3, "Z")
    for (sx, sy, sz, s, off) in ((0.11, 0.035, 0.15, sw, 0.0), (0.10, 0.028, 0.14, page, 0.004)):
        g = bmesh.ops.create_cube(P.bm, size=1.0)
        bmesh.ops.transform(P.bm, matrix=Matrix.Translation(c + V3((off, 0, 0))) @ rot.to_4x4() @
                            Matrix.Diagonal((sx, sy, sz, 1)), verts=g["verts"])
        for f in {f for v in g["verts"] for f in v.link_faces}:
            P.lab.append((f, s))
    P.ball(c + V3((0, -0.02, 0)), 0.016, "gold", scale=(1, 0.5, 1), subdiv=1)
    return prop_add(K, P, name, lambda p, b=bone: {b: 1.0})


def pouch(P, c, r, sw="leather", flap="leather_dk"):
    P.ball(c, r, sw, scale=(1.0, 0.7, 1.1), subdiv=1)
    P.ball(c + V3((0, -0.004, r * 0.55)), r * 0.95, flap, scale=(1.05, 0.72, 0.45), subdiv=1)


# =========================================================================================== the classes
class Build(object):
    def __init__(self, body_id, coll, rig):
        self.id = body_id
        _, self.cls, frame = body_id.split("_")
        self.female = frame == "F"
        self.coll, self.rig = coll, rig
        self.styles = {}             # style -> [object names]
        self.style_order = []
        self.weapons = []            # (bone role, from, to (studs), axis (bone space)) for HeroBody's clearance pass
        self._mark = None

    def body(self, heavy, head=None, brow="normal", iris="iris_grey"):
        objs, self.K = HC.start(self.id, self.coll, self.rig, female=self.female, heavy=heavy, skin="rg_skin",
                                under="rg_s_dk", head=head, brow=brow, brow_sw="rg_hair_dk", iris=iris)
        self.core_base = objs
        return objs

    def style(self, name, fn):
        n0 = len(self.K.items)
        fn()
        self.styles[name] = [o.name for o, *_ in self.K.items[n0:]]
        self.style_order.append(name)


def b_guardian(B):
    F = B.female
    B.body(heavy=0.35 if F else 1.3, brow="normal" if F else "stern",
           head=None if F else dict(jaw=1.35, brow=1.3, chin=1.1))
    K = B.K
    t = HC.tunic(K, "rg_p", "rg_p_dk", sleeve_x=0.36, vneck=0.0, seed=201, offset=0.016)
    cu = muscle_cuirass(K, "bronze", "bb_bronze_dk", F)
    sk = HC.skirt(K, 1.04, 0.56, 1.22, "rg_p", "rg_p_dk", seed=203, N=24, fold=0.016)
    strips(K, [cu, sk], 1.04, 0.70, 18, lambda c, n: "bb_leather_lt" if n.dot(V3((c.x, c.y, 0)).normalized()) > 0.93
           else "leather", margin=0.050, name="Pteruges", fold=0.012)
    HC.trousers(K, "rg_p_dk", z_lo=0.40, offset=0.010, name="Leggings")
    HC.boots(K, "leather_dk", top=0.20, sole_sw="black")
    greaves(K, "bronze", "bb_bronze_dk")
    bracers(K, "leather_dk", "bb_strap")
    HC.band_at(K, [cu, sk], 1.035, "leather_dk", hw=0.026, name="Belt")
    gorget(K, [cu, t], "bronze")
    pauldron_lames(K, "bronze", "bb_bronze_dk", "rg_s", n=3, scale=1.1 if not F else 0.95)
    HC.cape(K, [cu, t], "rg_s", "rg_s_dk", zs=(1.50, 1.44, 1.22, 0.98, 0.76, 0.56), flare=0.10, name="Cloak")
    hoplite_shield(B.rig, K, face="rg_s", emblem="rg_p", r=0.34 if not F else 0.32)
    sword_xiphos(B.rig, K)
    B.weapons.append(("Weapon", -0.25, 2.0, (0, 1, 0)))
    B.style("Helm", lambda: corinthian_helm(K))
    if F:
        B.style("Braid", lambda: hair_style(K, "braid", seed=211))
        B.style("Ponytail", lambda: hair_style(K, "ponytail", seed=212))
        B.style("Crop", lambda: hair_style(K, "crop", seed=213))
    else:
        B.style("Crop", lambda: (hair_style(K, "crop", seed=211), beard_style(K, "short", seed=215)))
        B.style("Swept", lambda: (hair_style(K, "swept", seed=212), beard_style(K, "full", seed=216)))
        B.style("Shaved", lambda: beard_style(K, "full", seed=217))


def b_slayer(B):
    F = B.female
    B.body(heavy=0.0 if F else 0.6, brow="arch" if F else "stern",
           head=None if F else dict(jaw=1.4, brow=1.35, cheek=1.15))
    K = B.K
    # sleeveless jerkin (primary) over bare arms, a leather harness across it
    t = HC.tunic(K, "rg_p", "rg_p_dk", sleeve_x=0.20, vneck=0.06, seed=301, offset=0.016)
    sk = HC.skirt(K, 1.05, 0.52, 1.26, "rg_p", "rg_p_dk", seed=303, N=24, fold=0.02, gap=22,
                  swfn=lambda c, n: "rg_s" if c.z < 0.585 else ("rg_p" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "rg_p_dk"))
    HC.trousers(K, "bb_cloth_dk", z_lo=0.24, offset=0.011, name="Trousers")
    HC.boots(K, "leather_dk", top=0.30, sole_sw="black")
    bm = bmesh.new()
    L["leg_bands"](bm, K.body, (0.32,), margin=0.022, hw=0.024, bulge=0.012, n=12)
    K.add(bm, "BootFur", "fur_tan", sharp=40)
    b = HC.band_at(K, [t, sk], 1.04, "leather_dk", hw=0.040, name="Belt")
    P = Prop()
    P.ball(V3((0, -0.16 if not F else -0.15, 1.04)), 0.036, "iron", scale=(1.2, 0.45, 1.0), subdiv=2)
    pouch(P, V3((0.17, -0.10, 1.00)), 0.040)
    prop_add(K, P, "Buckle", "hips")
    HC.sash(K, [t, sk, b], (-0.16, 0.02, 1.06), (-0.22, 0.02, 0.62), "rg_s", w=0.034, name="SashTail")
    strap(K, [t], (0.17, 0, 1.47), (-0.17, 0, 1.03), "bb_strap", w=0.028, th=0.008, name="Harness")
    # forearm wraps (secondary) and a heavy left pauldron with a fur collar
    bm = bmesh.new()
    L["arm_bands"](bm, K.body, (0.50, 0.545, 0.59), margin=0.004, hw=0.016, bulge=0.008, n=10)
    K.add(bm, "Wraps", lambda c, n: "rg_s" if n.z > -0.3 else "rg_s_dk", sharp=45)
    pauldron_lames(K, "iron", "iron_dk", "rg_s", side=(1,), n=3, scale=1.15)
    HC.cape(K, [t], "fur_tan", "fur_dk", zs=(1.53, 1.47, 1.37, 1.27), a0=-10, a1=190, M=16, flare=0.10, name="FurCollar")
    greatsword(B.rig, K)
    B.weapons.append(("Weapon", -0.9, 3.6, (0, 1, 0)))
    if F:
        B.style("Ponytail", lambda: hair_style(K, "ponytail", seed=311))
        B.style("Undercut", lambda: hair_style(K, "undercut", seed=312))
        B.style("Braids", lambda: hair_style(K, "braids2", seed=313))
        B.style("Warband", lambda: (hair_style(K, "shaggy", seed=314), head_band(K, "rg_s", tails=True)))
    else:
        B.style("Undercut", lambda: (hair_style(K, "undercut", seed=311), beard_style(K, "stubble", seed=315)))
        B.style("Topknot", lambda: (hair_style(K, "topknot", seed=312), beard_style(K, "short", seed=316)))
        B.style("Shaggy", lambda: (hair_style(K, "shaggy", seed=313), beard_style(K, "full", seed=317)))
        B.style("Warband", lambda: (hair_style(K, "crop", seed=314), head_band(K, "rg_s", tails=True)))


def b_shadow(B):
    F = B.female
    B.body(heavy=0.0, brow="arch" if F else "normal", iris="purple",
           head=None if F else dict(sx=0.96, jaw=1.1, cheek=1.1))
    K = B.K
    t = HC.tunic(K, "rg_p", "rg_p_dk", sleeve_x=0.66, vneck=0.0, seed=401, offset=0.012)
    HC.trousers(K, "rg_p_dk", z_lo=0.20, offset=0.010, name="Trousers")
    HC.boots(K, "bb_cloth_dk", top=0.34, sole_sw="black")
    bm = bmesh.new()
    L["leg_bands"](bm, K.body, (0.38, 0.43, 0.48), margin=0.012, hw=0.012, bulge=0.006, n=10)
    K.add(bm, "ShinWraps", lambda c, n: "rg_s" if n.z > -0.3 else "rg_s_dk", sharp=45)
    tails = HC.skirt(K, 1.03, 0.50, 1.30, "rg_p", "rg_p_dk", gap=70, seed=403, N=20, fold=0.02, name="CoatTails")
    b = HC.band_at(K, [t, tails], 1.03, "bb_strap", hw=0.022, name="Belt")
    HC.band_at(K, [t, tails, b], 1.08, "rg_s", hw=0.030, name="Sash")
    HC.sash(K, [t, tails], (0.16, 0, 1.49), (-0.16, 0, 1.04), "bb_strap", w=0.020, name="Baldric")
    bracers(K, "bb_strap", "black", x0=0.47, x1=0.63, off=0.014, name="Vambraces")
    # scarf: a neck loop with a tail streaming down the back (secondary)
    gorget(K, [t], "rg_s", z=1.47, name="Scarf")
    P = Prop()
    pts = [V3((0.05, 0.11, 1.47)), V3((0.08, 0.15, 1.38)), V3((0.10, 0.17, 1.26)), V3((0.11, 0.18, 1.14))]
    P.tube(pts, [(0.035, 0.007), (0.038, 0.007), (0.034, 0.006), (0.026, 0.005)], "rg_s", n=4, up=V3((0, 1, 0)))
    Q = Prop()
    pouch(Q, V3((-0.15, -0.09, 1.00)), 0.034)
    pouch(Q, V3((-0.19, 0.0, 0.99)), 0.030)
    prop_add(K, Q, "Pouches", "hips")
    prop_add(K, P, "ScarfTail", lambda p: {"Spine2": 0.7, "Spine1": 0.3} if p.z > 1.3 else
             ({"Spine1": 0.6, "Spine": 0.4} if p.z > 1.1 else {"Hips": 1.0}))
    dagger(B.rig, K, "Weapon", "DaggerR")
    dagger(B.rig, K, "WeaponL", "DaggerL")
    B.weapons += [("Weapon", -0.15, 1.15, (0, 1, 0)), ("WeaponL", -0.15, 1.15, (0, 1, 0))]
    B.style("Hood", lambda: (hood_style(K, "rg_p", "rg_p_dk", point=0.10, inflate=0.028, cowl=0.06),
                             lower_mask(K, "bb_cloth_dk")))
    B.style("Mask", lambda: (hair_style(K, "shaggy" if not F else "ponytail", seed=412), lower_mask(K, "rg_s")))
    if F:
        B.style("Braid", lambda: hair_style(K, "braid", seed=413))
        B.style("Crop", lambda: hair_style(K, "crop", seed=414))
    else:
        B.style("Swept", lambda: (hair_style(K, "swept", seed=413), beard_style(K, "stubble", seed=416)))
        B.style("Topknot", lambda: hair_style(K, "topknot", seed=414))


def b_arcanist(B):
    F = B.female
    B.body(heavy=0.0 if F else 0.2, brow="arch" if F else "normal", iris="trim_blue" if "trim_blue" in L["SW"] else "iris_grey")
    K = B.K
    t = HC.tunic(K, "rg_p", "rg_p_dk", sleeve_x=0.62, wrist_flare=0.045, vneck=0.03, seed=501, offset=0.016)
    sk = HC.skirt(K, 1.08, 0.06, 1.42, "rg_p", "rg_p_dk", seed=503, fold=0.022,
                  swfn=lambda c, n: "rg_s" if c.z < 0.12 else ("rg_p" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "rg_p_dk"))
    HC.trousers(K, "rg_p_dk", offset=0.010, name="Leggings")
    HC.boots(K, "leather_dk", top=0.14, sole_sw="black")
    b = HC.band_at(K, [t, sk], 1.08, "leather_dk", hw=0.024, name="Belt")
    bm = bmesh.new()
    L["arm_bands"](bm, t, (0.60,), margin=0.0, hw=0.018, bulge=0.010, n=12)
    K.add(bm, "Cuffs", "rg_s", sharp=50)
    # the stole: two bands from the neck down the front to the knees (secondary, gold edged)
    P = Prop()
    for s in (-1, 1):
        rings = []
        for k in range(9):
            z = 1.50 - 0.95 * k / 8
            bv = L["bvh_of"]([t, sk])
            p = L["surf"](bv, V3((s * (0.07 + 0.02 * k / 8), 0.0, z)), V3((0, -1, 0)), 0.5) + V3((0, -0.012, 0))
            rings.append([p + V3((-0.030, 0, 0)), p + V3((0.030, 0, 0)), p + V3((0.030, 0.004, 0)), p + V3((-0.030, 0.004, 0))])
        P.loft(rings, "rg_s", cap_start=True, cap_end=True, swfn=lambda k, i: "gold" if k >= 7 else ("rg_s" if i == 0 else "rg_s_dk"))
    prop_add(K, P, "Stole", "copy" if False else (lambda p: {"Spine2": 1.0} if p.z > 1.3 else
                                                  ({"Spine1": 0.5, "Spine": 0.5} if p.z > 1.1 else {"Hips": 1.0})))
    # high mantle collar
    HC.cape(K, [t], "rg_s", "rg_s_dk", zs=(1.55, 1.50, 1.40, 1.33), a0=-35, a1=215, M=18, flare=0.06, name="Mantle")
    tome(K, (0.20, -0.05, 0.96), sw="rg_s")
    _, up = arcane_staff(B.rig, K)
    B.weapons.append(("Weapon", -1.65, 3.6, tuple(up)))
    if F:
        B.style("Hood", lambda: swept_hood(K))
    else:
        B.style("Hood", lambda: deep_cowl(K))
    if F:
        B.style("Long", lambda: (hair_style(K, "long", seed=511), circlet(K)))
        B.style("Bun", lambda: hair_style(K, "bun", seed=512))
        B.style("Braids", lambda: hair_style(K, "braids2", seed=513))
    else:
        B.style("Long", lambda: (hair_style(K, "long", seed=511), beard_style(K, "full", seed=515)))
        B.style("Circlet", lambda: (hair_style(K, "swept", seed=512), circlet(K)))
        B.style("Topknot", lambda: (hair_style(K, "topknot", seed=513), beard_style(K, "short", seed=516)))


def b_oracle(B):
    F = B.female
    B.body(heavy=0.0 if F else 0.3, brow="arch" if F else "normal", iris="iris_grey")
    K = B.K
    t = HC.tunic(K, "rg_p", "rg_p_dk", sleeve_x=0.46, wrist_flare=0.035, vneck=0.07, seed=601, offset=0.016)
    sk = HC.skirt(K, 1.10 if F else 1.06, 0.04, 1.40, "rg_p", "rg_p_dk", seed=603, fold=0.020,
                  swfn=lambda c, n: "gold" if c.z < 0.085 else ("rg_p" if n.dot(V3((c.x, c.y, 0)).normalized()) > -0.2 else "rg_p_dk"))
    HC.trousers(K, "rg_p_dk", offset=0.010, name="Leggings")
    HC.boots(K, "gold_dk", top=0.10, sole_sw="leather_dk")
    HC.band_at(K, [t, sk], 1.20 if F else 1.08, "gold", hw=0.016, name="Girdle")
    # the himation: a drape over the left shoulder, across the chest to the right hip and down the back
    HC.cape(K, [t, sk], "rg_s", "rg_s_dk", zs=(1.52, 1.46, 1.28, 1.08, 0.86, 0.64), a0=20, a1=200, M=16, flare=0.12,
            name="Himation")
    HC.sash(K, [t, sk], (0.15, 0, 1.50), (-0.20, 0, 1.00), "rg_s", w=0.060, name="HimationFront")
    # a broad gold collar with a sun pendant
    gorget(K, [t], "gold", z=1.475, name="Collar", half=0.19)
    P = Prop()
    bv = L["bvh_of"]([t])
    pc = L["surf"](bv, V3((0, 0, 1.40)), V3((0, -1, 0)), 0.5) + V3((0, -0.012, 0))
    P.revolve(pc, (0, -1, 0), [(0.002, -0.006), (0.030, -0.004), (0.034, 0.004), (0.022, 0.010), (0.002, 0.012)], 12,
              lambda k: "gold" if k < 2 else "bb_arcane")
    prop_add(K, P, "Pendant", lambda p: {"Spine2": 1.0})
    _, up = censer(B.rig, K)
    B.weapons.append(("Weapon", -1.4, 0.15, tuple(up)))
    B.style("Veil", lambda: (hair_style(K, "crop", seed=611), veil(K)))
    if F:
        B.style("Laurel", lambda: (hair_style(K, "long", seed=612), laurel(K)))
        B.style("Bun", lambda: (hair_style(K, "bun", seed=613), circlet(K, gem="gold")))
        B.style("Braids", lambda: hair_style(K, "braids2", seed=614))
    else:
        B.style("Laurel", lambda: (hair_style(K, "swept", seed=612), beard_style(K, "full", seed=615), laurel(K)))
        B.style("Long", lambda: (hair_style(K, "long", seed=613), beard_style(K, "short", seed=616)))
        B.style("Shaved", lambda: (beard_style(K, "short", seed=617), circlet(K, gem="gold")))


CLASSES = {"Guardian": b_guardian, "Slayer": b_slayer, "Shadow": b_shadow, "Arcanist": b_arcanist,
           "Oracle": b_oracle}


# =========================================================================================== blending (one sculpt)
# The dressed body is built from primitives (the vendor's low-poly body, offset shells, bands, balls). To read as one
# smoothly joined sculpt, the pieces that sit ON the body (the body itself, tight clothing, armour plates, belts,
# bands, pouches) are fused: open shells are closed inward (solidified down into the body), everything is unioned by
# a voxel remesh, then smoothed (facets and seams melt into soft joints). The fused surface is then coloured face by
# face from the nearest source piece (its swatch: region swatches stay region swatches, so the region MeshParts are
# cut from this one surface and meet seamlessly) and skinned from the nearest source piece's weights (smoothed a
# little). Loose cloth (skirts, capes, strips), the weapons, the shield and the eyes stay as they are.
BLEND_VOXEL = 0.0045            # metres
BLEND_SMOOTH = (0.5, 40)        # Taubin lambda, passes (head: a fraction, see head_mask)
BLEND_KEEP_TRIS = 60000
RAY_DEPTH = 0.012               # how far under the fused surface a source layer still paints it
LAYER_WIN = 0.008               # layers this close together: the one dressed last paints         # pre-decimation of the fused surface (the Roblox decimation takes it to budget)
LOOSE = ("Eyes", "Eyebrows", "Mouth", "Head", "ScarfTail", "Skirt", "Pteruges", "Cloak", "Cape", "CoatTails", "Himation", "HimationFront", "Stole",
         "SashTail", "Shield", "Sword", "Greatsword", "DaggerR", "DaggerL", "Staff", "Censer")
# head-style pieces that stay as built: long falls / drapes hang off the back (their own weights), thin tails and
# laurel leaves would break up at the voxel size, stubble is a 3 mm skin-tight shell (fused, it turns patchy)
LOOSE_STYLE = ("HairFall", "VeilDrape", "Laurel", "HeadbandTails", "Stubble")
STYLE_SMOOTH = (0.5, 14)


def _bm_of(o):
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bm.transform(o.matrix_world)
    return bm


def _swatches(o):
    me = o.data
    uv = me.uv_layers.active.data
    return [H.swatch_of_uv(*uv[p.loop_indices[0]].uv) for p in me.polygons]


def _closed_copy(o, body_bvh, coll):
    """A watertight copy of piece o (world space): open shells solidified inward, down into the body."""
    bm = _bm_of(o)
    if any(e.is_boundary for e in bm.edges):
        bm.normal_update()
        ds, out = [], 0.0
        for v in bm.verts:
            hit = body_bvh.find_nearest(v.co)
            if hit[0] is not None:
                ds.append(hit[3])
                out += v.normal.dot(v.co - hit[0])
        if out < 0:
            bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
        ds.sort()
        t = min(max((ds[len(ds) // 2] if ds else 0.01) + 0.008, 0.010), 0.085)
    else:
        t = 0.0
    me = bpy.data.meshes.new(o.name + "_cl")
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(me.name, me)
    coll.objects.link(ob)
    if t:
        m = ob.modifiers.new("sol", "SOLIDIFY")
        m.thickness = t
        m.offset = -1.0
        m.use_even_offset = False
        m.thickness_clamp = 2.0
        m.use_rim = True
        m.use_quality_normals = True
        _apply_all(ob)
    return ob


def _apply_all(ob):
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    for m in list(ob.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)


class _Src(object):
    """Every source piece's faces in one BVH: swatch + per-vertex weights (bone name -> w) of the nearest face."""

    def __init__(self, objs):
        self.verts, self.polys, self.sw, self.vw, self.piece = [], [], [], [], []
        for k, o in enumerate(objs):
            base = len(self.verts)
            gname = {g.index: g.name for g in o.vertex_groups}
            mw = o.matrix_world
            for v in o.data.vertices:
                self.verts.append(mw @ v.co)
                self.vw.append({gname[g.group]: g.weight for g in v.groups if g.weight > 1e-4 and g.group in gname})
            sws = _swatches(o)
            for p, s in zip(o.data.polygons, sws):
                self.polys.append([base + i for i in p.vertices])
                self.sw.append(s)
                self.piece.append(k)
        self.bvh = BVHTree.FromPolygons(self.verts, self.polys)

    def nearest(self, p):
        return self.bvh.find_nearest(p)

    def layer_at(self, p, n, out=0.03):
        """The face of the outermost layer under p: a ray from `out` outside along -n; of the layers it meets within
        LAYER_WIN of the first, the one built last (pieces are dressed inside-out: bracers after the sleeve)."""
        o = p + n * out
        reach = out + RAY_DEPTH
        hits, start, left = [], o, reach
        for _ in range(5):
            h = self.bvh.ray_cast(start, -n, left)
            if h[0] is None:
                break
            t = (h[0] - o).length
            hits.append((t, h[2]))
            start = h[0] - n * 1e-4
            left = reach - t
            if left <= 0 or t > hits[0][0] + LAYER_WIN:
                break
        if not hits:
            return None
        t0 = hits[0][0]
        return max((fi for t, fi in hits if t <= t0 + LAYER_WIN), key=lambda fi: self.piece[fi])

    def weights_at(self, p):
        loc, _n, fi, _d = self.bvh.find_nearest(p)
        if fi is None:
            return {"Hips": 1.0}
        acc, tot = {}, 0.0
        for vi in self.polys[fi]:
            w = 1.0 / (1e-4 + (self.verts[vi] - loc).length)
            tot += w
            for b, x in self.vw[vi].items():
                acc[b] = acc.get(b, 0.0) + x * w
        s = sum(acc.values()) or 1.0
        return {b: x / s for b, x in acc.items()}


def _label_filter(bm, labs, passes=2):
    """Majority filter over edge neighbours: removes single-face speckles along swatch borders."""
    bm.faces.ensure_lookup_table()
    for _ in range(passes):
        new = list(labs)
        for f in bm.faces:
            cnt = {}
            for e in f.edges:
                for g in e.link_faces:
                    if g is not f:
                        cnt[labs[g.index]] = cnt.get(labs[g.index], 0) + 1
            if not cnt:
                continue
            best = max(cnt, key=cnt.get)
            if best != labs[f.index] and cnt[best] > len(f.edges) / 2:
                new[f.index] = best
        labs = new
    return labs


def _write_weights(ob, W, names):
    for g in list(ob.vertex_groups):
        ob.vertex_groups.remove(g)
    gs = [ob.vertex_groups.new(name=n) for n in names]
    for gi, g in enumerate(gs):
        col = W[:, gi]
        nz = col.nonzero()[0]
        for vi in nz:
            g.add([int(vi)], float(col[vi]), "REPLACE")


def fuse(name, solid, rig, coll, ref_bvh=None, voxel=BLEND_VOXEL, smooth=BLEND_SMOOTH, mask=None, keep_tris=BLEND_KEEP_TRIS,
         filter_passes=2, weight_iters=3, remap=None):
    """One smooth, skinned, swatch-painted mesh from the pieces `solid` (see the section comment). mask(p) -> 0..1:
    how much of the smoothing a vertex takes (1 = all)."""
    import numpy as np
    src = _Src(solid)
    ref_bvh = ref_bvh or src.bvh
    copies = [_closed_copy(o, ref_bvh, coll) for o in solid]
    bpy.ops.object.select_all(action="DESELECT")
    for o in copies:
        o.select_set(True)
    bpy.context.view_layer.objects.active = copies[0]
    if len(copies) > 1:
        bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = name
    ob.data.name = name
    rm = ob.modifiers.new("remesh", "REMESH")
    rm.mode = "VOXEL"
    rm.voxel_size = voxel
    rm.adaptivity = 0.0
    _apply_all(ob)
    # smoothing (Taubin: no shrinking; masked: the face keeps its features)
    me = ob.data
    taubin(me, smooth[1], mask)
    # pre-decimate (keeps the fused surface's shape; the Roblox pass decimates to the budget)
    n = len(me.polygons) * 2
    if keep_tris and n > keep_tris:
        dm = ob.modifiers.new("dec", "DECIMATE")
        dm.decimate_type = "COLLAPSE"
        dm.ratio = keep_tris / n
        dm.use_collapse_triangulate = True
        _apply_all(ob)
    me = ob.data
    # swatches: the nearest source face
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    labs = []
    bm.normal_update()
    for f in bm.faces:
        c = f.calc_center_median()
        # the OUTERMOST source layer under the face (a ray from just outside, inward), else the nearest: where a
        # shell rides close over the skin the cloth wins, not whichever happens to be a hair nearer after smoothing
        fi = src.layer_at(c, f.normal)
        if fi is None:
            fi = src.nearest(c)[2]
        labs.append(src.sw[fi] if fi is not None else "grey")
    if remap:
        labs = [remap.get(x, x) for x in labs]
    labs = _label_filter(bm, labs, filter_passes)
    bm.free()
    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    uv = me.uv_layers.active.data
    for p, s in zip(me.polygons, labs):
        u = L["sw_uv"](s)
        for li in p.loop_indices:
            uv[li].uv = u
    # skin: the nearest source face's weights, then smoothed over the fused surface
    names = sorted({b for d in src.vw for b in d})
    col = {b: i for i, b in enumerate(names)}
    W = np.zeros((len(me.vertices), len(names)))
    for v in me.vertices:
        for b, x in src.weights_at(v.co).items():
            W[v.index, col[b]] = x
    if weight_iters:
        ev = np.zeros(len(me.edges) * 2, dtype=np.int64)
        me.edges.foreach_get("vertices", ev)
        ev = ev.reshape(-1, 2)
        deg = np.bincount(ev.ravel(), minlength=len(me.vertices)).astype(float)
        for _ in range(weight_iters):
            acc = np.zeros_like(W)
            np.add.at(acc, ev[:, 0], W[ev[:, 1]])
            np.add.at(acc, ev[:, 1], W[ev[:, 0]])
            W = W * 0.5 + 0.5 * acc / np.maximum(deg, 1)[:, None]
    W[W < 0.01] = 0.0
    W /= np.maximum(W.sum(axis=1, keepdims=True), 1e-9)
    _write_weights(ob, W, names)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    if not me.materials:
        me.materials.append(L["MAT"])
    L["bind"](ob, rig)
    print("FUSED", name, "pieces", len(solid), "tris", L["tris"](ob))
    return ob


def taubin(me, passes, mask=None, lam=0.5, mu=-0.53):
    """Taubin (lambda|mu) smoothing of a mesh's vertices over its edges: rounds facets and seams without the
    shrinking of plain Laplacian smoothing. mask(p) -> 0..1 scales each vertex's step."""
    import numpy as np
    nv = len(me.vertices)
    co = np.zeros(nv * 3)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    ev = np.zeros(len(me.edges) * 2, dtype=np.int64)
    me.edges.foreach_get("vertices", ev)
    ev = ev.reshape(-1, 2)
    deg = np.maximum(np.bincount(ev.ravel(), minlength=nv), 1).astype(float)[:, None]
    k = np.ones((nv, 1)) if mask is None else np.array([[float(mask(V3(c)))] for c in co])
    for _ in range(passes):
        for f in (lam, mu):
            acc = np.zeros_like(co)
            np.add.at(acc, ev[:, 0], co[ev[:, 1]])
            np.add.at(acc, ev[:, 1], co[ev[:, 0]])
            co = co + f * k * (acc / deg - co)
    me.vertices.foreach_set("co", co.ravel())
    me.update()


def head_mask(lo=0.0):
    """Smoothing mask: the full amount up to the neck, `lo` on the head (its features stay crisp)."""
    def f(p):
        t = smooth01(1.535, 1.585, p.z)
        return 1.0 - (1.0 - lo) * t
    return f


def _short(B, o):
    pre = B.id + "_"
    n = o.name[len(pre):] if o.name.startswith(pre) else o.name
    return n.split(".")[0]


def split_swatch(ob, swatch, name):
    """Moves the faces painted `swatch` out of ob into a new object `name` (weights, binding kept); None if none."""
    sws = _swatches(ob)
    if swatch not in sws:
        return None
    new = ob.copy()
    new.data = ob.data.copy()
    new.name = name
    new.data.name = name
    for c in ob.users_collection:
        c.objects.link(new)
    for o, keep in ((ob, lambda s: s != swatch), (new, lambda s: s == swatch)):
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[f for f, s in zip(bm.faces, sws) if not keep(s)], context="FACES")
        bm.to_mesh(o.data)
        bm.free()
    return new


def split_head(ob, name, z_min=1.50):
    """Moves the head pieces (the vendor head, nose, ears: islands lying wholly above z_min, the neck tube runs up
    into them) out of the body into `name`. The face stays as modelled: at the voxel size the remesh fills the eye
    sockets and buries the eyes. The fused neck still rises into the head, so the join reads as the jaw line."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    seen, head_faces = set(), set()
    for f in bm.faces:
        if f in seen:
            continue
        stack, piece = [f], []
        seen.add(f)
        while stack:
            g = stack.pop()
            piece.append(g)
            for e in g.edges:
                for h in e.link_faces:
                    if h not in seen:
                        seen.add(h)
                        stack.append(h)
        if min(v.co.z for g in piece for v in g.verts) > z_min:
            head_faces.update(g.index for g in piece)
    bm.free()
    if not head_faces:
        return None
    new = ob.copy()
    new.data = ob.data.copy()
    new.name = name
    new.data.name = name
    for c in ob.users_collection:
        c.objects.link(new)
    for o, keep in ((ob, lambda i: i not in head_faces), (new, lambda i: i in head_faces)):
        b2 = bmesh.new()
        b2.from_mesh(o.data)
        b2.faces.ensure_lookup_table()
        bmesh.ops.delete(b2, geom=[f for f in b2.faces if not keep(f.index)], context="FACES")
        bmesh.ops.delete(b2, geom=[v for v in b2.verts if not v.link_faces], context="VERTS")
        b2.to_mesh(o.data)
        b2.free()
    return new


def fuse_core(B, core_objs, coll):
    """Splits the core pieces into the fused body and the loose ones; returns the new core object list. Keeps the
    unfused body's BVH (B.body_bvh) for the head styles."""
    loose, solid = [], []
    for o in core_objs:
        (loose if _short(B, o) in LOOSE else solid).append(o)
    body = next(o for o in solid if o.name == B.id + "_Body")
    B.body_bvh = L["bvh_of"]([body])
    mouth = split_swatch(body, "mouth", B.id + "_Mouth")    # the lip slit stays a crisp little box
    if mouth is not None:
        loose.append(mouth)
    head = split_head(body, B.id + "_Head")
    if head is not None:
        loose.append(head)
    fused = fuse(B.id + "_Fused", solid, B.rig, coll, ref_bvh=B.body_bvh, mask=head_mask())
    for o in solid:
        bpy.data.objects.remove(o, do_unlink=True)
    return [fused] + loose


def fuse_style(B, style, obs, coll):
    """A head style's pieces fused the same way (hair + knots + ties, helm + crest, hood + mask, beard + moustache)."""
    loose, solid = [], []
    for o in obs:
        (loose if _short(B, o) in LOOSE_STYLE else solid).append(o)
    if not solid:
        return obs
    fused = fuse(B.id + "_S_" + style, solid, B.rig, coll, ref_bvh=B.body_bvh, smooth=STYLE_SMOOTH, keep_tris=20000,
                 remap={"mouth": "rg_hair"})     # the moustache's lip line would spread into a red smear
    for o in solid:
        bpy.data.objects.remove(o, do_unlink=True)
    return [fused] + loose


# =========================================================================================== assembly + export
def assemble(name, objs, eye_names=(), cull=False):
    """Joins objs into one mesh `name` with sw_<swatch> / eye_<swatch> materials."""
    objs = list(objs)
    if cull:
        body = next(o for o in objs if o.name.endswith("_Body"))
        res = L["culled_body_copy"](body, objs)
        if res:
            copy, _n = res
            objs = [copy if o is body else o for o in objs]
            bpy.data.objects.remove(body, do_unlink=True)
            copy.name = name + "_Body"
    for o in objs:
        L["limit_weights"](o, 4)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
        a = o.data.attributes.get("is_eye") or o.data.attributes.new("is_eye", "INT", "FACE")
        a.data.foreach_set("value", [1 if o.name in eye_names else 0] * len(o.data.polygons))
    main = max(objs, key=lambda o: len(o.data.polygons))
    bpy.context.view_layer.objects.active = main
    if len(objs) > 1:
        bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = name
    ob.data.name = name
    me = ob.data
    uv = me.uv_layers.active.data
    eyev = [0] * len(me.polygons)
    me.attributes["is_eye"].data.foreach_get("value", eyev)
    names, idx = [], []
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
    print("ASSEMBLED", name, "tris", L["tris"](ob), "materials", len(names))
    return ob


def export(rig, ob, path):
    HC.rest_pose(rig)
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_animations=False,
                              export_yup=True, export_image_format="NONE", export_apply=False)
    print("EXPORTED", path)


# =========================================================================================== review renders
class Toon(object):
    """Toon emission materials whose colours can be re-tinted per region (the in-game MeshPart.Color multiply)."""

    def __init__(self):
        self.nodes = {}      # material name -> (mix node, base sRGB)
        ink = bpy.data.materials.get("INK_render") or bpy.data.materials.new("INK_render")
        ink.use_nodes = True
        nt = ink.node_tree
        for n in list(nt.nodes):
            nt.nodes.remove(n)
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs[0].default_value = (0.004, 0.003, 0.005, 1)
        nt.links.new(em.outputs[0], out.inputs[0])
        ink.use_backface_culling = True
        self.ink = ink

    def prepare(self, ob):
        for m in ob.data.materials:
            if m is None or m.name in self.nodes or m.name == "INK_render":
                continue
            c = tuple(m.diffuse_color[:3])
            m.use_nodes = True
            nt = m.node_tree
            for n in list(nt.nodes):
                nt.nodes.remove(n)
            out = nt.nodes.new("ShaderNodeOutputMaterial")
            dif = nt.nodes.new("ShaderNodeBsdfDiffuse")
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
            em = nt.nodes.new("ShaderNodeEmission")
            nt.links.new(dif.outputs[0], s2r.inputs[0])
            nt.links.new(s2r.outputs[0], ramp.inputs[0])
            nt.links.new(ramp.outputs[0], mul.inputs[7])
            nt.links.new(mul.outputs[2], em.inputs[0])
            nt.links.new(em.outputs[0], out.inputs[0])
            sw = m.name[3:] if m.name.startswith("sw_") else m.name[4:]
            glow = sw in ("bb_arcane", "bb_ember", "crystal", "ember", "spark", "mint")
            if glow:
                nt.links.new(mul.outputs[2], em.inputs[0])
                ramp.color_ramp.elements[0].color = (1, 1, 1, 1)
                ramp.color_ramp.elements[1].color = (1, 1, 1, 1)
            self.nodes[m.name] = (mul, c, REGION.get(sw))
        if "INK_render" not in [m.name for m in ob.data.materials if m]:
            ob.data.materials.append(self.ink)
        if not ob.modifiers.get("Ink"):
            sol = ob.modifiers.new("Ink", "SOLIDIFY")
            sol.thickness = 0.013
            sol.offset = 1.0
            sol.use_flip_normals = True
            sol.material_offset = len(ob.data.materials) - 1
            sol.use_rim = False

    def tint(self, colours):
        for mul, c, region in self.nodes.values():
            k = colours.get(region, (1, 1, 1)) if region else (1, 1, 1)
            s = [c[i] * k[i] for i in range(3)]
            lin = [x ** 2.2 for x in s]
            mul.inputs[6].default_value = (lin[0], lin[1], lin[2], 1)


def setup_render():
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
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
    return sc, cam


def shot(sc, cam, path, yaw, pitch, ortho=None, fov=None, ctr_z=0.95, dist=12, res=(300, 380)):
    sc.render.resolution_x, sc.render.resolution_y = res
    yr, pr = R(yaw), R(pitch)
    off = V3((math.sin(yr) * math.cos(pr), -math.cos(yr) * math.cos(pr), math.sin(pr))) * dist
    ctr = V3((0, 0, ctr_z))
    cam.location = ctr + off
    cam.rotation_euler = (-off).to_track_quat("-Z", "Y").to_euler()
    if ortho:
        cam.data.type = "ORTHO"
        cam.data.ortho_scale = ortho
    else:
        cam.data.type = "PERSP"
        cam.data.angle = R(fov or 28)
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def pose(rig, clip, frac):
    act = bpy.data.actions.get(clip)
    H.set_action(rig, act)
    a, b = H.frame_range(act)
    bpy.context.scene.frame_set(int(a + (b - a) * frac))


BODY_SHEET = [("Idle", 0.0, "game", "Idle"), ("Run", 0.3, "game", "Run"), ("Attack1", 0.42, "game", "Attack1"),
              ("Attack3", 0.45, "game", "Attack3"), ("CastTwoHand", 0.6, "game", "CastTwoHand"),
              ("Slam", 0.55, "game", "Slam"), ("Ride", 0.0, "game", "Ride")]


def render_sheets(B, rig, core, style_obs, work):
    sc, cam = setup_render()
    toon = Toon()
    for o in [core] + [o for obs in style_obs.values() for o in obs]:
        toon.prepare(o)
    cls = B.cls
    first = B.style_order[0]

    def show(style):
        for s, obs in style_obs.items():
            for o in obs:
                o.hide_render = s != style
    out = os.path.join(work, "sheet_" + B.id)
    os.makedirs(out, exist_ok=True)
    toon.tint(DEFAULTS[cls])
    show(first)
    pose(rig, "Idle", 0.0)
    shot(sc, cam, os.path.join(out, "00_front 3-4.png"), 28, 10, ortho=2.15)
    shot(sc, cam, os.path.join(out, "01_back 3-4.png"), 208, 10, ortho=2.15)
    i = 2
    for clip, frac, view, label in BODY_SHEET:
        pose(rig, clip, frac)
        shot(sc, cam, os.path.join(out, "%02d_%s.png" % (i, label)), 25, 61, ortho=2.6)
        i += 1
    for clip, frac, label in (("Run", 0.3, "Run close"), ("Attack1", 0.42, "Attack close")):
        pose(rig, clip, frac)
        shot(sc, cam, os.path.join(out, "%02d_%s.png" % (i, label)), 35, 14, ortho=2.3)
        i += 1
    # customization: every style in the defaults + each variant palette (3/4 close and the game camera)
    cout = os.path.join(work, "custom_" + B.id)
    os.makedirs(cout, exist_ok=True)
    pose(rig, "Idle", 0.0)
    k = 0
    for si, style in enumerate(B.style_order):
        show(style)
        for vi, cols in enumerate([DEFAULTS[cls]] + VARIANTS):
            if vi not in (0, 1 + (si % len(VARIANTS)), 1 + ((si + 2) % len(VARIANTS))):
                continue
            toon.tint(cols)
            tag = "default" if vi == 0 else "look %d" % vi
            shot(sc, cam, os.path.join(cout, "%02d_%s %s.png" % (k, style, tag)), -32, 12, ortho=1.35, ctr_z=1.36,
                 res=(260, 300))
            k += 1
            shot(sc, cam, os.path.join(cout, "%02d_%s %s game.png" % (k, style, tag)), 25, 61, ortho=2.6,
                 res=(260, 300))
            k += 1
    toon.tint(DEFAULTS[cls])
    show(first)
    print("SHEET", out, cout)


# =========================================================================================== main
def main():
    argv = sys.argv[sys.argv.index("--") + 1:]
    body_id, work = argv[0], argv[1]
    sheet = "--no-sheet" not in argv
    os.makedirs(work, exist_ok=True)
    L["MAT"] = bpy.data.materials.get("M_VendorPalette")
    rig = bpy.data.objects["HeroRig"]
    base = bpy.data.collections.get("Base")
    if base:
        for o in list(base.objects):
            bpy.data.objects.remove(o, do_unlink=True)
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name.startswith("Base"):
            bpy.data.objects.remove(o, do_unlink=True)
    HC.rest_pose(rig)
    coll = L["new_coll"]("Hero_" + body_id)
    B = Build(body_id, coll, rig)
    CLASSES[B.cls](B)
    objs = B.K.finish()
    objs = B.core_base[:1] + [o for o in B.core_base[1:]] + [o for o in objs]
    seen, uniq = set(), []
    for o in objs:
        if o.name not in seen:
            seen.add(o.name)
            uniq.append(o)
    objs = uniq
    for o in objs:
        L["limit_weights"](o, 4)
    style_names = {n for ns in B.styles.values() for n in ns}
    core_objs = [o for o in objs if o.name not in style_names]
    HC.curl_fingers(rig, core_objs)
    core_objs = fuse_core(B, core_objs, coll)
    eye_names = (body_id + "_Eyes", body_id + "_Eyebrows")
    core = assemble(body_id, core_objs, eye_names)
    export(rig, core, os.path.join(work, body_id + ".glb"))
    style_obs = {}
    for s in B.style_order:
        obs = [bpy.data.objects[n] for n in B.styles[s] if n in bpy.data.objects]
        obs = fuse_style(B, s, obs, coll)
        ob = assemble(body_id + "__" + s, obs)
        export(rig, ob, os.path.join(work, body_id + "__" + s + ".glb"))
        style_obs[s] = [ob]
    meta = {"id": body_id, "class": B.cls, "frame": "F" if B.female else "M", "styles": B.style_order,
            "weapons": [[r, a, b, list(ax)] for r, a, b, ax in B.weapons],
            "palette": {n: list(c) for n, c in L["PAL"]}, "regions": REGION}
    json.dump(meta, open(os.path.join(work, body_id + ".json"), "w", encoding="utf-8"), indent=1)
    os.makedirs(os.path.join(H.HEROES, "bases"), exist_ok=True)
    H.set_action(rig, bpy.data.actions["Idle"])
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(H.HEROES, "bases", body_id + ".blend"))
    if sheet:
        render_sheets(B, rig, core, style_obs, work)
    print("DONE", body_id)


if __name__ == "__main__":
    main()
