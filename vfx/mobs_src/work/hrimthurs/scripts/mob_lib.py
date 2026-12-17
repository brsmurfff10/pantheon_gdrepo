# Shared mob toolkit for the batch-4 Sand Wraith / Fenrir Pup / Troll / Dokkalfr kits (copied from mob_nuckelavee_toon, which is mob_kappa_toon (satyr lib + batch-2 water extras) + mob_draugr_toon extras + batch-3 additions at the end); exec'd by build.py into its globals.
# Expects before exec: PFX ("SAT"), MOB ("satyr"), HERE (kit folder).
#
# RIG CONVENTION: every bone points +Y with roll 0, so at rest each bone's axes == the armature's axes and pose
# rotations read in world terms (the mob faces +X):  +ry tips the top of a part forward (toward +X) / swings a
# hanging limb BACK;  -ry swings a hanging limb FORWARD;  +rx rolls the top toward -Y (its right side);
# +rz yaws toward +Y (its left).  Rigid parts are bone-parented (mesh verts relative to the bone head);
# skinned parts (tails, snakes, hair) use an Armature modifier with chain weights.
# One Blender Action per clip on the station's armature (<mob>_idle, _roam, _move, _attack, _death);
# clip-level props (stone / wither / dim / erode / glow) are keyed on the armature and driven onto every part.
import json
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

sys.path.insert(0, r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx\shared")
import toon_nodes as tn  # noqa: E402
import warrior_rig as wr  # noqa: E402

FPS = 30
TAU = math.tau
V = Vector
D2R = math.pi / 180.0
cam_pitch = math.radians(50)
cam_rot = Euler((math.radians(90) - cam_pitch, 0, 0))
toward_cam = V((0, -math.cos(cam_pitch), math.sin(cam_pitch)))
UPV = V((0, 0, 1))
scene = bpy.context.scene

# ------------------------------------------------------------------ scene reset + collections
for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for c in list(bpy.data.collections):
    bpy.data.collections.remove(c)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.armatures, bpy.data.actions, bpy.data.curves, bpy.data.lights, bpy.data.cameras):
    for d_ in list(coll):
        if d_.users == 0:
            coll.remove(d_)
COLL = {}
CUR = [None]
FXPAR = [None]          # when set, FX objects without a parent are made children of it (a station's yawed local frame)


def tcl():
    """toward-camera in the current FX frame."""
    if FXPAR[0] is None:
        return toward_cam
    return Matrix.Rotation(-FXPAR[0].rotation_euler.z, 3, "Z") @ toward_cam


def fx_space(name, at, yaw):
    FXPAR[0] = None
    e = empty(name, at)
    e.rotation_euler = (0, 0, yaw)
    FXPAR[0] = e
    return e


def LW(at, yaw, v):
    """station-local -> world."""
    return V(at) + Matrix.Rotation(yaw, 3, "Z") @ V(v)
SHOTS = {}


def station(name):
    c = bpy.data.collections.new(f"{PFX}_{name}")
    scene.collection.children.link(c)
    COLL[name] = c
    CUR[0] = c
    FXPAR[0] = None
    return c


# ------------------------------------------------------------------ materials
def M(nt, op, a, b=None):
    return tn.math_node(nt, op, a, b)


def blended(mat):
    mat.surface_render_method = "BLENDED"
    mat.use_transparency_overlap = True
    return mat


def gone(nt):
    return M(nt, "MAXIMUM", tn.object_attr(nt, "erode"), tn.object_attr(nt, "fade"))


def dissolve_alpha(nt, coords, scale=2.5):
    n = tn.remap(nt, tn.noise(nt, coords, scale), 0.3, 0.7, 0.001, 1.0)
    return M(nt, "GREATER_THAN", n, gone(nt))


def ramp_n(nt, fac, stops):
    r = nt.nodes.new("ShaderNodeValToRGB")
    r.color_ramp.interpolation = "CONSTANT"
    els = r.color_ramp.elements
    els[0].position, els[0].color = stops[0][0], (*stops[0][1], 1)
    els[1].position, els[1].color = stops[1][0], (*stops[1][1], 1)
    for p, c in stops[2:]:
        e = els.new(p)
        e.color = (*c, 1)
    nt.links.new(fac, r.inputs["Fac"])
    return r.outputs["Color"]


def uv_split(nt):
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(tc.outputs["UV"], sep.inputs[0])
    return tc, sep.outputs["X"], sep.outputs["Y"]


def geom_attr(nt, name):
    a = nt.nodes.new("ShaderNodeAttribute")
    a.attribute_type = "GEOMETRY"
    a.attribute_name = name
    return a.outputs["Fac"]


def even_stops(cols, start=0.0, end=0.82):
    n = len(cols)
    return [(0.0 if i == 0 else start + (end - start) * i / (n - 1), c) for i, c in enumerate(cols)]


def body_mat(name, cols, stops=None, hot=0.0, fw=0.5, lw=0.6, bias=0.08, alt=None, alt_attr="stone", edge=None, edge_w=0.05,
             alt_hot=0.0, dim_to=None, strength=1.0, mix2=None, tone_add=None, egrad=0.0):
    """Toon body: hard CONSTANT bands (cols dark -> light) on diffuse + camera-facing tone; glow (hot) only on the
    top band. alt: a second band set (stone / dead bark) that takes over where the vertex attribute 'sgrad' <
    the object prop alt_attr (a front sweeping 0 -> 1); edge: the bright band riding that front.
    dim_to: the object prop 'dim' (0..1) cross-fades the colour to this (eyes going out)."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    tone = tn.cel_tone(nt, facing_weight=fw, light_weight=lw, bias=bias)
    tone = M(nt, "ADD", tone, tn.object_attr(nt, "boost"))
    if tone_add:
        tone = M(nt, "ADD", tone, tone_add(nt, co))
    st = stops or even_stops(cols)
    color = ramp_n(nt, tone, st)
    if mix2:  # (mask_fn(nt, u, v, co) -> socket, cols2): a second band set where the mask is 1 (belly scutes, stripes)
        _tc, u_, v_ = uv_split(nt)
        m2 = mix2[0](nt, u_, v_, co)
        color = tn.mix_rgb(nt, m2, color, ramp_n(nt, tone, even_stops(mix2[1])))
    hotm = M(nt, "GREATER_THAN", tone, st[-1][0])
    strength_s = M(nt, "ADD", strength, M(nt, "MULTIPLY", hotm, hot))
    if alt:
        sg = geom_attr(nt, "sgrad")
        front = tn.object_attr(nt, alt_attr)
        mask = M(nt, "LESS_THAN", sg, front)
        acol = ramp_n(nt, tone, even_stops(alt))
        color = tn.mix_rgb(nt, mask, color, acol)
        strength_s = M(nt, "ADD", strength, M(nt, "MULTIPLY", M(nt, "MULTIPLY", hotm, hot), M(nt, "SUBTRACT", 1.0, mask)))
        if alt_hot:
            strength_s = M(nt, "ADD", strength_s, M(nt, "MULTIPLY", M(nt, "MULTIPLY", hotm, alt_hot), mask))
        if edge:
            band = M(nt, "MULTIPLY", mask, M(nt, "GREATER_THAN", sg, M(nt, "SUBTRACT", front, edge_w)))
            band = M(nt, "MULTIPLY", band, M(nt, "LESS_THAN", front, 1.02))
            color = tn.mix_rgb(nt, band, color, edge)
            strength_s = M(nt, "ADD", strength_s, M(nt, "MULTIPLY", band, 0.45))
    if dim_to is not None:
        dim = tn.object_attr(nt, "dim")
        color = tn.mix_rgb(nt, dim, color, dim_to)
        strength_s = M(nt, "MULTIPLY", strength_s, M(nt, "SUBTRACT", 1.0, M(nt, "MULTIPLY", dim, 0.6)))
    if egrad:  # directional erode: the dissolve front follows the 'sgrad' attribute (0 goes first), noise-ragged
        n = tn.remap(nt, tn.noise(nt, co, 3.0), 0.3, 0.7, 0.001, 1.0)
        n = M(nt, "ADD", M(nt, "MULTIPLY", n, 1.0 - egrad), M(nt, "MULTIPLY", geom_attr(nt, "sgrad"), egrad))
        alpha = M(nt, "GREATER_THAN", n, gone(nt))
    else:
        alpha = dissolve_alpha(nt, co, 3.0)
    tn.finish(nt, color, alpha, strength_s)
    return mat


def flat(name, color, strength=1.0, opacity=1.0, ink=False, nscale=3.0, emul=1.0):
    """nscale: the erode noise scale -- match the surface it hulls (puff_mat uses 2.2) so ink + fill erode together."""
    mat = tn.new_material(name, ink=ink)
    nt = mat.node_tree
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    if emul != 1.0:   # erodes emul x faster than its surface (puff ink: gone before holes can show the hull's inside)
        n = tn.remap(nt, tn.noise(nt, co, nscale), 0.3, 0.7, 0.001, 1.0)
        alpha = M(nt, "MULTIPLY", M(nt, "GREATER_THAN", n, M(nt, "MULTIPLY", gone(nt), emul)), opacity)
    else:
        alpha = M(nt, "MULTIPLY", dissolve_alpha(nt, co, nscale), opacity)
    tn.finish(nt, tn.const_color(nt, color), alpha, strength)
    if opacity < 1.0:
        blended(mat)
    return mat


def glow(name, color, strength=1.5, opacity=1.0):
    """Blended flat colour that fades by the 'fade' prop (flashes, soft fills)."""
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    a = M(nt, "MULTIPLY", M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")), opacity)
    tn.finish(nt, tn.const_color(nt, color), a, strength)
    return mat


def fx_mat(name, stops, hot=1.6, fw=0.9, lw=0.2, bias=0.0, blend_=True):
    """Energy / FX solid: facing bands, glow on the top band only, erode dissolve + fade (blended)."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    tone = M(nt, "ADD", tn.cel_tone(nt, facing_weight=fw, light_weight=lw, bias=bias), tn.object_attr(nt, "boost"))
    color = ramp_n(nt, tone, stops)
    hotm = M(nt, "GREATER_THAN", tone, stops[-1][0])
    a = M(nt, "MULTIPLY", dissolve_alpha(nt, co, 3.0), M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")))
    tn.finish(nt, color, a, M(nt, "ADD", 1.0, M(nt, "MULTIPLY", hotm, hot)))
    return blended(mat) if blend_ else mat


def crescent_mat(name, stops, hot=1.8):
    """Volumetric crescent slash: UV.x 0 tail -> 1 head, UV.y 0 inner -> 1 outer (cutting) edge.
    Bands across (hot outer edge), cooler toward the tail; visible only where tail < UV.x < reach; fades by 'fade'."""
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    tc, u, v = uv_split(nt)
    tone = M(nt, "ADD", M(nt, "ADD", M(nt, "MULTIPLY", v, 0.6), M(nt, "MULTIPLY", u, 0.2)), 0.3)
    tone = M(nt, "ADD", tone, M(nt, "MULTIPLY", tn.object_attr(nt, "boost"), 0.3))
    color = ramp_n(nt, tone, stops)
    hotm = M(nt, "GREATER_THAN", tone, stops[-1][0])
    vis = M(nt, "MULTIPLY", M(nt, "LESS_THAN", u, tn.object_attr(nt, "reach")), M(nt, "GREATER_THAN", u, tn.object_attr(nt, "tail")))
    a = M(nt, "MULTIPLY", vis, M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")))
    tn.finish(nt, color, a, M(nt, "ADD", 1.0, M(nt, "MULTIPLY", hotm, hot)))
    return mat


def crescent_ink(name, color):
    mat = blended(tn.new_material(name, ink=False))
    nt = mat.node_tree
    tc, u, v = uv_split(nt)
    vis = M(nt, "MULTIPLY", M(nt, "LESS_THAN", u, tn.object_attr(nt, "reach")), M(nt, "GREATER_THAN", u, tn.object_attr(nt, "tail")))
    tn.finish(nt, tn.const_color(nt, color), M(nt, "MULTIPLY", vis, M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade"))), 1.0)
    return mat


def streak_mat(name, cols, strength=1.8, opacity=0.9):
    """Tapered streak along UV.x (0 tail -> 1 head): white-hot head, transparent tail."""
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    tc, u, v = uv_split(nt)
    across = M(nt, "SUBTRACT", 1.0, M(nt, "MULTIPLY", M(nt, "ABSOLUTE", M(nt, "SUBTRACT", v, 0.5)), 2.0))
    tone = M(nt, "ADD", M(nt, "MULTIPLY", u, 0.75), M(nt, "MULTIPLY", across, 0.3))
    color = tn.ramp3(nt, tone, cols, stops=(0.0, 0.42, 0.8))
    alpha = M(nt, "MULTIPLY", M(nt, "POWER", u, 1.3), opacity)
    alpha = M(nt, "MULTIPLY", alpha, M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")))
    tn.finish(nt, color, alpha, strength)
    return mat


def trail_mat(name, stops, hot=1.6):
    """3D tube trail (arrow / projectile wake): UV.x 0 tail -> 1 head; bands toward the head, alpha tapering to
    the tail; masked by tail < UV.x < reach; fades."""
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    tc, u, v = uv_split(nt)
    tone = M(nt, "ADD", M(nt, "MULTIPLY", u, 0.7), M(nt, "MULTIPLY", tn.cel_tone(nt, facing_weight=0.8, light_weight=0.0, bias=0.0), 0.35))
    color = ramp_n(nt, tone, stops)
    hotm = M(nt, "GREATER_THAN", tone, stops[-1][0])
    vis = M(nt, "MULTIPLY", M(nt, "LESS_THAN", u, tn.object_attr(nt, "reach")), M(nt, "GREATER_THAN", u, tn.object_attr(nt, "tail")))
    a = M(nt, "MULTIPLY", vis, M(nt, "MULTIPLY", M(nt, "POWER", M(nt, "MINIMUM", M(nt, "MULTIPLY", u, 1.6), 1.0), 1.2), 0.9))
    a = M(nt, "MULTIPLY", a, M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")))
    tn.finish(nt, color, a, M(nt, "ADD", 1.0, M(nt, "MULTIPLY", hotm, hot)))
    return mat


def puff_mat(name, smoke, fire=None, hot_strength=1.2, nscale=1.7):
    """Cel smoke puff: hard bands (smoke dark -> light), optional hot colours while 'heat' is up; erodes by 'erode'."""
    mat = tn.new_material(name)
    nt = mat.node_tree
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    tone = M(nt, "ADD", tn.cel_tone(nt), 0.12)
    tone = M(nt, "ADD", tone, M(nt, "MULTIPLY", M(nt, "SUBTRACT", tn.noise(nt, co, nscale), 0.5), 0.3))
    scol = ramp_n(nt, tone, even_stops(smoke, 0.0, 0.72))
    strength = 1.0
    if fire:
        fcol = ramp_n(nt, M(nt, "ADD", tone, M(nt, "MULTIPLY", tn.object_attr(nt, "heat"), 0.35)), even_stops(fire, 0.0, 0.78))
        n = tn.noise(nt, co, 2.2, detail=2.0)
        hotm = M(nt, "GREATER_THAN", tn.object_attr(nt, "heat"), n)
        scol = tn.mix_rgb(nt, hotm, scol, fcol)
        strength = M(nt, "ADD", 1.0, M(nt, "MULTIPLY", hotm, hot_strength))
    tn.finish(nt, scol, dissolve_alpha(nt, co, 2.2), strength)
    mat.use_backface_culling = True   # eroded holes show through, not the puff's dark inside
    return mat


def ghost_mat(name, rim_col, fill_col, fill_a=0.1, rim_t=0.8):
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    lw_ = nt.nodes.new("ShaderNodeLayerWeight")
    lw_.inputs["Blend"].default_value = 0.4
    rim = M(nt, "GREATER_THAN", lw_.outputs["Facing"], rim_t)
    color = tn.mix_rgb(nt, rim, fill_col, rim_col)
    a = M(nt, "MULTIPLY", M(nt, "MAXIMUM", M(nt, "MULTIPLY", rim, 0.9), fill_a), M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")))
    tn.finish(nt, color, a, M(nt, "ADD", 1.0, M(nt, "MULTIPLY", rim, 0.9)))
    return mat


M_INK = flat(f"{PFX}_Ink", (0.01, 0.008, 0.012), 1.0, ink=True)
M_SHADOW = glow(f"{PFX}_Shadow", (0.0, 0.0, 0.0), 1.0, 0.42)
M_FLASH_W = glow(f"{PFX}_FlashWhite", (1.0, 0.98, 0.92), 2.2, 1.0)
M_LABEL = tn.flat_material(f"{PFX}_LabelMat", (0.95, 0.9, 0.8), 1.0)


# ------------------------------------------------------------------ geometry
def merge(dst, src):
    """Append bmesh src into dst (src freed)."""
    me = bpy.data.meshes.new("_tmp_merge")
    src.to_mesh(me)
    src.free()
    dst.from_mesh(me)
    bpy.data.meshes.remove(me)
    return dst


def xf(bm, mat):
    bmesh.ops.transform(bm, matrix=mat, verts=bm.verts)
    return bm


def mtx(loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    """Matrix from loc, rot (degrees XYZ), scale."""
    s = scale if isinstance(scale, (tuple, list, Vector)) else (scale,) * 3
    return Matrix.LocRotScale(V(loc), Euler([r * D2R for r in rot]), V(s))


def ellipsoid(c, r, seg=16, rings=10, rot=(0, 0, 0), lump=0.0, seed_=None):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=rings, radius=1.0)
    if lump:
        rnd = random.Random(seed_)
        ph = [rnd.uniform(0, 6.28) for _ in range(3)]
        for v in bm.verts:
            d = v.co.normalized()
            v.co = d * (1 + lump * math.sin(d.x * 3 + ph[0]) * math.sin(d.y * 3 + ph[1]) * math.sin(d.z * 3 + ph[2]))
    rr = r if isinstance(r, (tuple, list, Vector)) else (r, r, r)
    return xf(bm, mtx(c, rot, rr))


def ico(c, r, sub=2):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=r)
    return xf(bm, Matrix.Translation(V(c)))


def lumpy(r, lump=0.18, sub=2, seed_=None):
    rnd = random.Random(seed_)
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=r)
    ph = [rnd.uniform(0, 6.28) for _ in range(3)]
    for v in bm.verts:
        d = v.co.normalized()
        v.co = d * r * (1 + lump * math.sin(d.x * 3 + ph[0]) * math.sin(d.y * 3 + ph[1]) * math.sin(d.z * 3 + ph[2]))
    return bm


def tube_bm(pts, radii, around=10, caps=True, flat_y=1.0, twist_ref=None, sq=None):
    """Tube through pts with per-point radius (float, or (ra, rb) for an elliptic section); UV.x 0 -> 1 by length.
    sq: per-point (sa, sb) squash multipliers. twist_ref: a fixed reference vector for the section frame."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    pts = [V(p) for p in pts]
    n = len(pts)
    acc = [0.0]
    for i in range(1, n):
        acc.append(acc[-1] + (pts[i] - pts[i - 1]).length)
    tot = max(acc[-1], 1e-6)
    s = [a / tot for a in acc]
    rings = []
    prev_a = None
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]).normalized()
        if prev_a is None:
            ref = V(twist_ref) if twist_ref is not None else (V((0, 0, 1)) if abs(d.z) < 0.9 else V((1, 0, 0)))
            a = d.cross(ref).normalized()
        else:  # parallel transport
            a = (prev_a - d * prev_a.dot(d)).normalized()
        prev_a = a
        b = d.cross(a).normalized()
        rr = radii[i]
        ra, rb = (rr, rr) if isinstance(rr, (int, float)) else rr
        if sq:
            ra, rb = ra * sq[i][0], rb * sq[i][1]
        rings.append([bm.verts.new(p + (a * math.cos(t) * ra + b * math.sin(t) * rb)) for t in (k / around * TAU for k in range(around))])
    for i in range(n - 1):
        for k in range(around):
            k1 = (k + 1) % around
            f = bm.faces.new((rings[i][k], rings[i][k1], rings[i + 1][k1], rings[i + 1][k]))
            for lp, uv in zip(f.loops, ((s[i], k / around), (s[i], (k + 1) / around), (s[i + 1], (k + 1) / around), (s[i + 1], k / around))):
                lp[uvl].uv = uv
    if caps:
        for i, rr in ((0, rings[0]), (n - 1, rings[-1])):
            c = bm.verts.new(pts[i])
            for k in range(around):
                k1 = (k + 1) % around
                f = bm.faces.new((rr[k], rr[k1], c) if i == n - 1 else (rr[k1], rr[k], c))
                for lp in f.loops:
                    lp[uvl].uv = (s[i], 0.5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def bez(p0, p1, p2, n=8, p3=None):
    """Points on a quadratic (or cubic with p3) bezier."""
    p0, p1, p2 = V(p0), V(p1), V(p2)
    out = []
    for i in range(n + 1):
        t = i / n
        if p3 is None:
            out.append(p0 * (1 - t) ** 2 + p1 * 2 * t * (1 - t) + p2 * t * t)
        else:
            q = V(p3)
            out.append(p0 * (1 - t) ** 3 + p1 * 3 * t * (1 - t) ** 2 + p2 * 3 * t * t * (1 - t) + q * t ** 3)
    return out


def catmull(pts, per_seg=6):
    """Smooth Catmull-Rom resample through pts; returns (points, fractional control index per point)."""
    P = [V(p) for p in pts]
    out, sidx = [], []
    n = len(P)
    for i in range(n - 1):
        p0 = P[max(i - 1, 0)]
        p1, p2 = P[i], P[i + 1]
        p3 = P[min(i + 2, n - 1)]
        for j in range(per_seg):
            t = j / per_seg
            t2, t3 = t * t, t * t * t
            q = 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
            out.append(q)
            sidx.append(i + t)
    out.append(P[-1])
    sidx.append(float(n - 1))
    return out, sidx


def chain_weights(samples, sidx, owner):
    """weights(co) for a tube along samples: owner(i) = the bone driving control segment i (Pi -> Pi+1);
    blends across each control joint (50/50 at the joint, full ownership mid-segment)."""
    nseg = int(max(sidx))

    def w(co):
        best, bi = 1e9, 0
        for k, q in enumerate(samples):
            d = (q - co).length_squared
            if d < best:
                best, bi = d, k
        s_ = min(sidx[bi], nseg - 1e-4)
        i = int(s_)
        f = s_ - i
        out = {}
        if f < 0.5:
            a, b, wb = owner(max(i - 1, 0)), owner(i), 0.5 + f
        else:
            a, b, wb = owner(i), owner(min(i + 1, nseg - 1)), 1.5 - f
            a, b, wb = b, a, wb
        out[b] = out.get(b, 0.0) + wb
        out[a] = out.get(a, 0.0) + (1 - wb)
        return out
    return w


def taper(n, r0, r1=0.0, pw=1.0, bulge=0.0):
    return [r1 + (r0 - r1) * (1 - i / (n - 1)) ** pw + bulge * math.sin(math.pi * i / (n - 1)) for i in range(n)]


def horn_bm(pts, r0, r1=0.004, ridges=0, ridge_amp=0.12, around=10, pw=0.9):
    """A tapering horn / claw / spike along pts; ridges: ring bumps along it (ram-horn ridging)."""
    n = len(pts)
    radii = taper(n, r0, r1, pw)
    if ridges:
        radii = [r * (1 + ridge_amp * (0.5 + 0.5 * math.cos(i / (n - 1) * ridges * TAU))) for i, r in enumerate(radii)]
    return tube_bm(pts, radii, around)


def box_bm(c, s, rot=(0, 0, 0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    return xf(bm, mtx(c, rot, s))


def cone_bm(base, tip, r, segs=8):
    """A spike cone from base (radius r) to tip."""
    return tube_bm([V(base), V(base).lerp(V(tip), 0.5), V(tip)], [r, r * 0.55, 0.002], segs)


def lathe_bm(prof, segs=20, mat=None, a0=0.0, a1=None, xs=1.0):
    """Surface of revolution round Z from prof [(radius, z)]; optional partial arc; then transformed by mat."""
    bm = bmesh.new()
    full = a1 is None
    a1 = a0 + TAU if full else a1
    cols = segs if full else segs + 1
    angs = [a0 + (a1 - a0) * k / segs for k in range(cols)]
    rings = []
    for r, z in prof:
        rings.append([bm.verts.new((math.cos(a) * max(r, 1e-4) * xs, math.sin(a) * max(r, 1e-4), z)) for a in angs])
    for j in range(len(rings) - 1):
        A, B = rings[j], rings[j + 1]
        for k in range(cols if full else cols - 1):
            k1 = (k + 1) % cols
            bm.faces.new((A[k], A[k1], B[k1], B[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if mat is not None:
        xf(bm, mat)
    return bm


def ring_band_bm(c, axis, r, h, thick, segs=20):
    """A thick band (bracer / anklet ring) round axis at c: radius r, height h, radial thickness thick."""
    prof = [(r, -h / 2), (r + thick, -h / 2), (r + thick * 1.25, 0.0), (r + thick, h / 2), (r, h / 2)]
    bm = lathe_bm(prof, segs)
    q = V((0, 0, 1)).rotation_difference(V(axis).normalized())
    return xf(bm, Matrix.Translation(V(c)) @ q.to_matrix().to_4x4())


def plate_bm(c, w, h, t, rot=(0, 0, 0), curve=0.0, point=0.0, n=6):
    """Curved armour plate (w across X-local, h down -Z-local, thickness t), optional pointed bottom tip."""
    bm = bmesh.new()
    rows = []
    for j in range(n + 1):
        v = j / n
        row = []
        for i in range(5):
            u = i / 4 - 0.5
            x = u * w * (1 - point * v ** 2)
            y = -curve * (u * 2) ** 2 * w * 0.5
            z = -v * h - (point * h * 0.25 * (1 - (u * 2) ** 2) if j == n else 0.0)
            row.append((x, y, z))
        rows.append(row)
    front = [[bm.verts.new(p) for p in row] for row in rows]
    back = [[bm.verts.new((p[0], p[1] + t, p[2])) for p in row] for row in rows]
    for j in range(n):
        for i in range(4):
            bm.faces.new((front[j][i], front[j][i + 1], front[j + 1][i + 1], front[j + 1][i]))
            bm.faces.new((back[j][i + 1], back[j][i], back[j + 1][i], back[j + 1][i + 1]))
    for j in range(n):
        bm.faces.new((front[j][0], front[j + 1][0], back[j + 1][0], back[j][0]))
        bm.faces.new((front[j + 1][4], front[j][4], back[j][4], back[j + 1][4]))
    for i in range(4):
        bm.faces.new((front[0][i + 1], front[0][i], back[0][i], back[0][i + 1]))
        bm.faces.new((front[n][i], front[n][i + 1], back[n][i + 1], back[n][i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return xf(bm, mtx(c, rot))


def tuft_bm(base, d, length, r, n=5, spread=0.5, seed_=None, droop=0.3):
    """A shaggy fur tuft: n tapered curved spikes fanning from base along d."""
    rnd = random.Random(seed_)
    d = V(d).normalized()
    side = d.cross(V((0, 0, 1)))
    side = side.normalized() if side.length > 1e-3 else V((1, 0, 0))
    up = side.cross(d).normalized()
    bm = bmesh.new()
    for k in range(n):
        a = (k / max(n - 1, 1) - 0.5) * spread * 2 + rnd.uniform(-0.15, 0.15)
        dd = (d + side * math.sin(a) * 0.8 + up * rnd.uniform(-0.2, 0.2)).normalized()
        L = length * rnd.uniform(0.75, 1.15)
        p0 = V(base) + side * math.sin(a) * r * 0.8
        p2 = p0 + dd * L + V((0, 0, -droop * L))
        p1 = p0 + dd * L * 0.55
        merge(bm, horn_bm(bez(p0, p1, p2, 5), r * rnd.uniform(0.7, 1.0), 0.002, around=6))
    return bm


def fringe_bm(c, axis, R, length, n=12, r=0.03, droop=0.6, seed_=None, out=0.6):
    """A ring of fur spikes hanging round a limb (shaggy fringe at a joint)."""
    rnd = random.Random(seed_)
    ax = V(axis).normalized()
    a0 = ax.orthogonal().normalized()
    b0 = ax.cross(a0)
    bm = bmesh.new()
    for k in range(n):
        t = k / n * TAU + rnd.uniform(-0.2, 0.2)
        rad = a0 * math.cos(t) + b0 * math.sin(t)
        p0 = V(c) + rad * R
        L = length * rnd.uniform(0.7, 1.2)
        p2 = p0 + rad * L * out + V((0, 0, -droop * L))
        merge(bm, horn_bm(bez(p0, p0 + rad * L * 0.5, p2, 4), r * rnd.uniform(0.7, 1.1), 0.002, around=6))
    return bm


def crescent_bm(R, arc, W, T, n=28, a0=0.0, head_round=0.25, tail_w=0.05):
    """Volumetric crescent in the local XY plane round Z: from angle a0 sweeping +arc (radians); UV.x 0 tail -> 1
    head; cross-section a diamond: inner edge (v 0), mid ridge top/bottom (v .5), outer cutting edge (v 1).
    Width grows from the tail to near the head then rounds off."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.new("UVMap")
    rows = []
    for i in range(n + 1):
        u = i / n
        if u < 1 - head_round:
            w = tail_w + (1 - tail_w) * (u / (1 - head_round)) ** 0.8
        else:
            w = math.sqrt(max(0.0, 1 - ((u - (1 - head_round)) / head_round) ** 2))
        w = max(0.02, w) * W
        t = T * max(0.05, w / W)
        a = a0 + arc * u
        dr = V((math.cos(a), math.sin(a), 0))
        outer = dr * R
        inner = dr * (R - w)
        mid = dr * (R - w * 0.4)
        rows.append(([bm.verts.new(inner), bm.verts.new(mid + V((0, 0, t))), bm.verts.new(outer), bm.verts.new(mid - V((0, 0, t)))], u))
    vv = (0.0, 0.5, 1.0, 0.5)
    for i in range(n):
        (A, u0), (B, u1) = rows[i], rows[i + 1]
        for k in range(4):
            k1 = (k + 1) % 4
            f = bm.faces.new((A[k], A[k1], B[k1], B[k]))
            for lp, uv in zip(f.loops, ((u0, vv[k]), (u0, vv[k1]), (u1, vv[k1]), (u1, vv[k]))):
                lp[uvl].uv = uv
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def shard_bm(L=0.12, W=0.035):
    """A small 3D diamond shard (octahedron stretched along +X)."""
    bm = bmesh.new()
    vs = [bm.verts.new(p) for p in ((L, 0, 0), (-L * 0.35, 0, 0), (0, W, 0), (0, -W, 0), (0, 0, W), (0, 0, -W))]
    for a, b in ((2, 4), (4, 3), (3, 5), (5, 2)):
        bm.faces.new((vs[0], vs[a], vs[b]))
        bm.faces.new((vs[1], vs[b], vs[a]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def leaf_bm(L=0.12, W=0.06, curl=0.03):
    """A small curled leaf with thickness (two sides), along +X."""
    bm = bmesh.new()
    n = 6
    top, bot = [], []
    for i in range(n + 1):
        t = i / n
        w = W * math.sin(math.pi * t) ** 0.8
        x = L * t
        z = curl * math.sin(math.pi * t)
        top.append((bm.verts.new((x, w, z + curl * 0.3 * (w / W))), bm.verts.new((x, 0, z + 0.008)), bm.verts.new((x, -w, z + curl * 0.3 * (w / W)))))
    for i in range(n):
        for k in range(2):
            bm.faces.new((top[i][k], top[i][k + 1], top[i + 1][k + 1], top[i + 1][k]))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.006)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def mesh_obj(name, bm, mats=(), smooth=False, parent=None, coll=None, ink=None):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = smooth
    ob = bpy.data.objects.new(name, me)
    (coll or CUR[0]).objects.link(ob)
    for m in (mats if isinstance(mats, (list, tuple)) else [mats]):
        me.materials.append(m)
    for k in ("erode", "fade", "boost", "reach", "tail", "heat"):
        ob[k] = 0.0
    ob["reach"] = 1.01
    ob["tail"] = -0.01
    if parent:
        ob.parent = parent
    elif FXPAR[0] is not None:
        ob.parent = FXPAR[0]
    if ink:
        tn.add_ink(ob, M_INK, ink)
    return ob


def empty(name, loc=(0, 0, 0), parent=None):
    e = bpy.data.objects.new(name, None)
    CUR[0].objects.link(e)
    e.location = loc
    if parent:
        e.parent = parent
    return e


def hidden_until(ob, frame):
    tn.key(ob, 1, scale=0.0)
    if frame > 2:
        tn.key(ob, frame - 1, scale=0.0)


def step_keys(ob):
    for fc in tn.fcurves(ob):
        for kp in fc.keyframe_points:
            kp.interpolation = "CONSTANT"


def erode_out(obs, f0, f1):
    for ob in obs:
        tn.key(ob, 1, erode=0.0)
        tn.key(ob, f0, erode=0.0)
        tn.key(ob, f1, erode=1.02)


def set_sgrad(me, fn):
    """Float point attribute 'sgrad' (0..1) per vertex from fn(co) -- drives stone / wither fronts."""
    at = me.attributes.get("sgrad") or me.attributes.new("sgrad", "FLOAT", "POINT")
    vals = [max(0.0, min(1.0, fn(v.co))) for v in me.vertices]
    at.data.foreach_set("value", vals)


# ------------------------------------------------------------------ easing + pose tracks
def clamp(x, a=0.0, b=1.0):
    return a if x < a else b if x > b else x


def smooth(u):
    u = clamp(u)
    return u * u * (3 - 2 * u)


EASE = {
    "lin": lambda u: u,
    "smooth": smooth,
    "out": lambda u: 1 - (1 - u) ** 3,
    "in": lambda u: u ** 3,
    "outq": lambda u: 1 - (1 - u) ** 5,
    "inq": lambda u: u ** 2,
    "back": lambda u: 1 + 2.70158 * (u - 1) ** 3 + 1.70158 * (u - 1) ** 2,
    "hold": lambda u: 0.0,
}


def _vec(v, n=3):
    return tuple(v) if isinstance(v, (tuple, list, Vector)) else (float(v),) * n


def pblend(a, b, u):
    out = {}
    for k in set(a) | set(b):
        va = a.get(k)
        vb = b.get(k)
        if va is None:
            va = 0.0 if k.startswith("!") else (0.0, 0.0, 0.0)
        if vb is None:
            vb = 0.0 if k.startswith("!") else (0.0, 0.0, 0.0)
        if k.startswith("!"):
            out[k] = va + (vb - va) * u
        else:
            va, vb = _vec(va), _vec(vb)
            out[k] = tuple(x + (y - x) * u for x, y in zip(va, vb))
    return out


def padd(*ps):
    out = {}
    for p in ps:
        for k, v in p.items():
            if k.startswith("!"):
                out[k] = out.get(k, 0.0) + v
            else:
                o = out.get(k, (0.0, 0.0, 0.0))
                out[k] = tuple(x + y for x, y in zip(o, _vec(v)))
    return out


def pscale(p, s):
    return {k: (v * s if k.startswith("!") else tuple(x * s for x in _vec(v))) for k, v in p.items()}


class Track:
    """Keyposes [(t, pose, ease_into)] (ease names in EASE); __call__(t) blends; t outside clamps."""

    def __init__(self, keys):
        self.keys = sorted([(k[0], k[1], k[2] if len(k) > 2 else "smooth") for k in keys], key=lambda k: k[0])

    def __call__(self, t):
        ks = self.keys
        if t <= ks[0][0]:
            return dict(ks[0][1])
        for (t0, p0, _), (t1, p1, e) in zip(ks, ks[1:]):
            if t <= t1:
                u = (t - t0) / max(t1 - t0, 1e-6)
                return pblend(p0, p1, EASE[e](u))
        return dict(ks[-1][1])


def lagged(track, t, lags):
    """Overlap: sample the track per-bone at t - lag (lags: {bone_prefix_or_name: frames})."""
    base = track(t)
    out = dict(base)
    cache = {}
    for k in base:
        bn = k.rstrip("@%")
        lag = None
        for pre, lg in lags.items():
            if bn == pre or bn.startswith(pre):
                lag = lg
        if lag:
            if lag not in cache:
                cache[lag] = track(t - lag)
            out[k] = cache[lag].get(k, (0.0, 0.0, 0.0))
    return out


def wave(t, period, phase=0.0):
    return math.sin(TAU * (t / period + phase))


# ------------------------------------------------------------------ the rig
class Rig:
    """An armature of world-aligned bones + its parts. bones: [(name, head, parent)]."""

    def __init__(self, name, bones, at=V((0, 0, 0)), yaw=0.0, coll=None):
        self.name = name
        ad = bpy.data.armatures.new(name)
        ad.display_type = "STICK"
        arm = bpy.data.objects.new(name, ad)
        (coll or CUR[0]).objects.link(arm)
        arm.location = V(at)
        arm.rotation_euler = (0, 0, yaw)
        arm.show_in_front = False
        self.arm = arm
        bpy.context.view_layer.update()
        prev = bpy.context.view_layer.objects.active
        bpy.context.view_layer.objects.active = arm
        bpy.ops.object.mode_set(mode="EDIT")
        self.heads = {}
        self.parent = {}
        self.order = []
        for bn, head, par in bones:
            self.parent[bn] = par
            self.order.append(bn)
            eb = ad.edit_bones.new(bn)
            eb.head = V(head)
            eb.tail = V(head) + V((0, 0.05, 0))
            eb.roll = 0.0
            if par:
                eb.parent = ad.edit_bones[par]
                eb.use_connect = False
            self.heads[bn] = V(head)
        bpy.ops.object.mode_set(mode="OBJECT")
        bpy.context.view_layer.objects.active = prev
        for pb in arm.pose.bones:
            pb.rotation_mode = "XYZ"
        self.parts = []
        self.props = []
        self.defaults = {}
        arm.hide_render = True

    # ---- kinematics on pose dicts (armature space; scale ignored)
    def fk(self, p):
        Ms = {}
        for bn in self.order:
            par = self.parent[bn]
            loc = V(_vec(p.get(bn + "@", (0.0, 0.0, 0.0))))
            rot = Euler([x * D2R for x in _vec(p.get(bn, (0.0, 0.0, 0.0)))]).to_matrix().to_4x4()
            base = (Ms[par] @ Matrix.Translation(self.heads[bn] - self.heads[par])) if par else Matrix.Translation(self.heads[bn])
            Ms[bn] = base @ Matrix.Translation(loc) @ rot
        return Ms

    def _par_rot(self, Ms, bn):
        par = self.parent[bn]
        return Ms[par].to_3x3() if par else Matrix.Identity(3)

    def orient(self, p, bn, Rw):
        """Set bone bn's local rotation so its world (armature-space) rotation is Rw (3x3)."""
        Ms = self.fk(p)
        R = self._par_rot(Ms, bn).transposed() @ Rw
        p[bn] = tuple(math.degrees(x) for x in R.to_euler("XYZ"))
        return p

    def place(self, p, bn, target):
        """Set bone bn's pose location so its head sits at target (armature space)."""
        Ms = self.fk(p)
        par = self.parent[bn]
        base = (Ms[par] @ Matrix.Translation(self.heads[bn] - self.heads[par])) if par else Matrix.Translation(self.heads[bn])
        p[bn + "@"] = tuple(base.inverted() @ V(target))
        return p

    def head_pos(self, p, bn):
        return self.fk(p)[bn].translation.copy()

    def ik2(self, p, up, lo, end, target, pole, end_rot=None):
        """Analytic two-bone IK: rotate up + lo so end's head reaches target; pole: elbow/knee direction hint.
        end_rot: optional world rotation (3x3) for the end bone."""
        Ms = self.fk(p)
        S = Ms[up].translation.copy()
        h = self.heads
        L1 = (h[lo] - h[up]).length
        L2 = (h[end] - h[lo]).length
        d1 = (h[lo] - h[up]).normalized()
        d2 = (h[end] - h[lo]).normalized()
        Tv = V(target) - S
        dist = clamp(Tv.length, 1e-4, (L1 + L2) * 0.999)
        Tn = Tv.normalized()
        ca = clamp((L1 * L1 + dist * dist - L2 * L2) / (2 * L1 * dist), -1.0, 1.0)
        aa = math.acos(ca)
        pd = V(pole) - Tn * V(pole).dot(Tn)
        pd = pd.normalized() if pd.length > 1e-5 else Tn.orthogonal().normalized()
        E = S + (Tn * math.cos(aa) + pd * math.sin(aa)) * L1
        Tp = S + Tn * dist
        D1 = (E - S).normalized()
        D2 = (Tp - E).normalized()
        nr = d1.cross(d2)
        nr = nr.normalized() if nr.length > 1e-4 else d1.orthogonal().normalized()
        n = D1.cross(D2)
        n = n.normalized() if n.length > 1e-4 else pd.cross(Tn).normalized()

        def frame(a, nn):
            return Matrix((a, nn, a.cross(nn))).transposed()
        Rw1 = frame(D1, n) @ frame(d1, nr).transposed()
        Rw2 = frame(D2, n) @ frame(d2, nr).transposed()
        R1 = self._par_rot(Ms, up).transposed() @ Rw1
        R2 = Rw1.transposed() @ Rw2
        p[up] = tuple(math.degrees(x) for x in R1.to_euler("XYZ"))
        p[lo] = tuple(math.degrees(x) for x in R2.to_euler("XYZ"))
        if end_rot is not None:
            self.orient(p, end, end_rot)
        return p

    def part(self, pname, bone, bm, mats, ink=0.012, smooth=True, sgrad=None):
        """Rigid part: bm in armature rest space, bone-parented."""
        h = self.heads[bone]
        xf(bm, Matrix.Translation(-h))
        ob = mesh_obj(f"{self.name}_{pname}", bm, mats, smooth=smooth, parent=self.arm)
        ob.parent_type = "BONE"
        ob.parent_bone = bone
        ob.location = (0, -0.05, 0)
        if sgrad:
            set_sgrad(ob.data, lambda co: sgrad(co + h))
        if ink:
            tn.add_ink(ob, M_INK, ink)
        self.parts.append(ob)
        return ob

    def skin(self, pname, bm, mats, weights, ink=0.012, smooth=True, sgrad=None):
        """Skinned part: weights(co) -> {bone: w}; Armature modifier then the ink hull."""
        ob = mesh_obj(f"{self.name}_{pname}", bm, mats, smooth=smooth, parent=self.arm)
        groups = {}
        for v in ob.data.vertices:
            for bn, w in weights(V(v.co)).items():
                if w <= 1e-4:
                    continue
                g = groups.get(bn)
                if g is None:
                    g = groups[bn] = ob.vertex_groups.new(name=bn)
                g.add([v.index], w, "REPLACE")
        mod = ob.modifiers.new("Rig", "ARMATURE")
        mod.object = self.arm
        mod.use_deform_preserve_volume = getattr(self, "preserve_volume", False)  # v2: dual-quaternion skinning
        if sgrad:
            set_sgrad(ob.data, sgrad)
        if ink:
            tn.add_ink(ob, M_INK, ink)
        self.parts.append(ob)
        return ob

    def drive(self, *props, parts=None):
        """Clip-level props keyed on the armature (in the clip's action) and driven onto every part (or `parts`)."""
        for p in props:
            self.arm[p] = 0.0
            self.props.append(p)
            for ob in (parts if parts is not None else self.parts):
                ob[p] = 0.0
                fc = ob.driver_add(f'["{p}"]')
                d = fc.driver
                d.type = "AVERAGE"
                var = d.variables.new()
                var.type = "SINGLE_PROP"
                var.targets[0].id = self.arm
                var.targets[0].data_path = f'["{p}"]'

    def pose(self, f, p):
        pbs = self.arm.pose.bones
        p = dict(p)
        for k_, v_ in self.defaults.items():
            p.setdefault(k_, v_)
        if "shadow" in self.heads and "shadow@" not in p:
            rl = _vec(p.get("root@", (0.0, 0.0, 0.0)))
            p = dict(p)
            p["shadow@"] = (rl[0], rl[1], 0.0)
        for pb in pbs:
            r = p.get(pb.name, (0.0, 0.0, 0.0))
            pb.rotation_euler = [x * D2R for x in _vec(r)]
            pb.location = _vec(p.get(pb.name + "@", (0.0, 0.0, 0.0)))
            s = _vec(p.get(pb.name + "%", (0.0, 0.0, 0.0)))
            pb.scale = (1 + s[0], 1 + s[1], 1 + s[2])
            pb.keyframe_insert("rotation_euler", frame=f, group=pb.name)
            pb.keyframe_insert("location", frame=f, group=pb.name)
            pb.keyframe_insert("scale", frame=f, group=pb.name)
        for pr in self.props:
            self.arm[pr] = float(p.get("!" + pr, 0.0))
            self.arm.keyframe_insert(f'["{pr}"]', frame=f)

    def clip(self, action, n, fn, loop=False, f0=1):
        """Sample fn(t) for t = 0..n (a loop keys t = n == t = 0 and cycles); one action named `action`."""
        ad = self.arm.animation_data
        if ad and ad.action:
            ad.action = None
        last = n if loop else n
        for t in range(0, last + 1):
            self.pose(f0 + t, fn(t))
        act = self.arm.animation_data.action
        act.name = action
        for fc in tn.fcurves(self.arm):
            for kp in fc.keyframe_points:
                kp.interpolation = "LINEAR"
            if loop:
                fc.modifiers.new("CYCLES")
        return act


def shadow_blob(rig, r=(0.55, 0.4), follow="root"):
    """A soft dark ground blob under the mob (a 'shadow' bone keeps it on the floor under `follow`)."""
    bm = bmesh.new()
    bmesh.ops.create_circle(bm, cap_ends=True, segments=32, radius=1.0)
    xf(bm, mtx((0, 0, 0.012), (0, 0, 0), (r[0], r[1], 1)))
    ob = mesh_obj(f"{rig.name}_Shadow", bm, M_SHADOW, parent=rig.arm)
    if "shadow" in rig.heads:
        ob.parent_type = "BONE"
        ob.parent_bone = "shadow"
        ob.location = (0, -0.05, 0)
    return ob


def label(name, text, at, size=0.42):
    cu = bpy.data.curves.new(f"{PFX}_Label_{name}", "FONT")
    cu.body = text
    cu.size = size
    cu.align_x = "CENTER"
    cu.extrude = 0.01
    lb = bpy.data.objects.new(f"{PFX}_Label_{name}", cu)
    CUR[0].objects.link(lb)
    lb.data.materials.append(M_LABEL)
    lb.location = V(at)
    lb.rotation_euler = cam_rot
    return lb


# ------------------------------------------------------------------ little FX
def flash(name, at, f, size=0.12, life=3, mat=None):
    """A small round white-hot pop (smaller than the body), nudged toward the camera."""
    bm = ico((0, 0, 0), 1.0, 2)
    ob = mesh_obj(name, bm, mat or M_FLASH_W, smooth=True)
    ob.location = V(at) + tcl() * 0.2
    hidden_until(ob, f)
    tn.key(ob, f, scale=size * 0.4, fade=0.0)
    tn.set_interp(ob, f, "EXPO", "EASE_OUT")
    tn.key(ob, f + 1, scale=size)
    tn.key(ob, f + max(1, int(life * 0.5)), fade=0.0)
    tn.key(ob, f + life, scale=size * 0.7, fade=1.0)
    tn.key(ob, f + life + 1, scale=0.0)
    return ob


def shards(prefix, at, f0, n, mats, speed=(1.5, 3.5), up=(0.5, 2.0), life=(9, 14), size=(0.6, 1.1), dirv=None, cone=1.2, grav=6.0,
           drag=0.9, ink=0.004, L=0.12, W=0.035):
    """3D shards / sparks flung out, tumbling, eroding over their last third."""
    for k in range(n):
        if dirv is not None:
            a = math.atan2(dirv.y, dirv.x) + random.uniform(-cone, cone)
        else:
            a = random.uniform(0, TAU)
        sp = random.uniform(*speed)
        vel = V((math.cos(a) * sp, math.sin(a) * sp, random.uniform(*up)))
        ob = mesh_obj(f"{prefix}{k:02d}", shard_bm(L, W), mats[k % len(mats)], ink=ink)
        ob.rotation_mode = "XYZ"
        pos = V(at)
        Lf = random.randint(*life)
        s = random.uniform(*size)
        fs = f0 + random.randint(0, 1)
        hidden_until(ob, fs)
        spin = V((random.uniform(-12, 12), random.uniform(-12, 12), random.uniform(-12, 12)))
        rot = V((0, 0, a))
        for f in range(fs, fs + Lf + 1):
            u = (f - fs) / Lf
            sc = s * (1.0 if u < 0.6 else max(0.05, (1 - u) / 0.4))
            tn.key(ob, f, loc=pos.copy(), rot=Euler(rot), scale=sc)
            vel *= drag
            vel.z -= grav / FPS
            pos += vel / FPS
            rot += spin / FPS
            if pos.z < 0.02:
                pos.z, vel = 0.02, V((vel.x * 0.4, vel.y * 0.4, abs(vel.z) * 0.25))
        tn.key(ob, fs + Lf + 1, scale=0.0)


def puffs(prefix, at, f0, n, mat, r=0.4, size=(0.1, 0.18), life=(16, 22), rise=0.3, dirv=None, ground=True, lift=0.08,
          ink_mat=None, heat=False, spread_z=(-0.1, 0.5), stagger=1):
    """Chunky cel smoke puffs billowing out + up, shrinking and eroding over the last ~40%."""
    obs = []
    for k in range(n):
        a = k / n * TAU + random.uniform(-0.35, 0.35)
        el = random.uniform(*spread_z)
        d = V((math.cos(a), math.sin(a), el)).normalized()
        if dirv is not None:
            d = (d * 0.55 + V(dirv)).normalized()
        pf = mesh_obj(f"{prefix}{k:02d}", lumpy(1.0, 0.22, 2, seed_=k * 7 + len(prefix)), mat, smooth=True)
        tn.add_ink(pf, ink_mat or M_INK, 0.035)
        s1 = random.uniform(*size)
        fs = f0 + random.randint(0, stagger)
        L_ = random.randint(*life)
        c = V(at) + V((0, 0, lift))
        hidden_until(pf, fs)
        tn.key(pf, fs, loc=c + d * 0.05, scale=s1 * 0.3, heat=1.0 if heat else 0.0)
        tn.set_interp(pf, fs, "EXPO", "EASE_OUT")
        tn.key(pf, fs + 5, loc=c + d * r, scale=s1)
        tn.key(pf, fs + 9, heat=0.0)
        tn.key(pf, fs + L_, loc=c + d * r * 1.35 + V((0, 0, rise)), scale=s1 * 0.6)
        tn.key(pf, 1, erode=0.0)
        tn.key(pf, fs + int(L_ * 0.55), erode=0.0)
        tn.key(pf, fs + L_, erode=1.02)
        tn.key(pf, fs + L_ + 1, scale=0.0)
        obs.append(pf)
    return obs


def speed_lines(prefix, pts_fn, f0, f1, fwd, mat, per=2, L=(0.4, 0.8), zs=(0.3, 1.5), spread=0.4, life=4, w=0.022):
    """Short flat streaks (camera-facing, split-second) trailing a dash."""
    k = 0
    fwd = V(fwd).normalized()
    side = fwd.cross(UPV).normalized()
    for f in range(f0, f1 + 1, per):
        base = pts_fn(f)
        for j in range(2):
            Lr = random.uniform(*L)
            p = base + side * random.uniform(-spread, spread) + V((0, 0, random.uniform(*zs))) - fwd * random.uniform(0.0, 0.3)
            pts = [p - fwd * Lr * (1 - t / 5) for t in range(6)]
            ob = mesh_obj(f"{prefix}{k:03d}", ribbon_bm(pts, w, w * 0.15), mat)
            k += 1
            hidden_until(ob, f)
            tn.key(ob, f, scale=1.0, fade=0.0)
            tn.key(ob, f + int(life * 0.5), fade=0.0)
            tn.key(ob, f + life, fade=1.0)
            tn.key(ob, f + life + 1, scale=0.0)


def ribbon_bm(pts, w_head, w_tail):
    """Camera-facing ribbon through pts (tail -> head), UV.x 0 tail -> 1 head."""
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    n = len(pts)
    rows = []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]).normalized()
        side = d.cross(tcl())
        side = side.normalized() if side.length > 1e-4 else V((1, 0, 0))
        s = i / (n - 1)
        w = w_tail + (w_head - w_tail) * s ** 0.7
        rows.append((bm.verts.new(p + side * w), bm.verts.new(p - side * w), s))
    for i in range(n - 1):
        (a0, b0, s0), (a1, b1, s1) = rows[i], rows[i + 1]
        f = bm.faces.new((a0, a1, b1, b0))
        for loop, uvv in zip(f.loops, ((s0, 0), (s1, 0), (s1, 1), (s0, 1))):
            loop[uv].uv = uvv
    return bm


def crescent_slash(name, at, rot, R, arc, W, T, f0, grow=3, hold=3, shrink=8, mat=None, ink_mat=None, a0=0.0, scale=1.0):
    """A volumetric crescent slash: sweeps out head-first (reach 0 -> 1 over `grow` frames), holds, then shrinks
    from its tail (tail 0 -> 1) while fading in the last 40%. rot: Euler orienting the local XY arc plane.
    ink_mat: a dark, slightly larger backing crescent just behind it (away from the camera) for contrast."""
    out = []
    specs = [(name, R, W, T, mat, V((0, 0, 0)))]
    if ink_mat is not None:
        specs.append((name + "Back", R * 1.015, W * 1.22, T * 1.3, ink_mat, -tcl() * 0.06))
    for nm, R_, W_, T_, m_, off in specs:
        ob = mesh_obj(nm, crescent_bm(R_, arc, W_, T_, a0=a0), [m_], smooth=True)
        ob.location = V(at) + off
        ob.rotation_euler = rot
        hidden_until(ob, f0)
        tn.key(ob, f0, scale=scale, reach=0.0, tail=-0.01, fade=0.0)
        tn.set_interp(ob, f0, "QUAD", "EASE_OUT")
        tn.key(ob, f0 + grow, reach=1.01)
        tn.key(ob, f0 + grow + hold, tail=-0.01, fade=0.0)
        tn.set_interp(ob, f0 + grow + hold, "QUAD", "EASE_IN")
        tn.key(ob, f0 + grow + hold + int(shrink * 0.6), fade=0.0)
        tn.key(ob, f0 + grow + hold + shrink, tail=1.0, fade=1.0, scale=scale * 1.04)
        tn.key(ob, f0 + grow + hold + shrink + 1, scale=0.0)
        out.append(ob)
    return out[0]


def flinch(root, f, push, base, sq=(1.1, 1.1, 0.88), s0=1.0):
    """Squash + small knock-back, recovering."""
    tn.key(root, f - 1, loc=base, scale=s0)
    tn.key(root, f, loc=base + push * 0.6, scale=tuple(x * s0 for x in sq))
    tn.set_interp(root, f, "EXPO", "EASE_OUT")
    tn.key(root, f + 4, loc=base + push, scale=s0)
    tn.key(root, f + 16, loc=base + push * 0.3, scale=s0)


def player_standin(at, face_dir, frames=120):
    """The player warrior (myth-arpg Warrior.glb) as the attack target; root empty for flinches."""
    arm, parts = wr.load(scene)
    for ob in [arm] + list(arm.children_recursive) + [o for o in bpy.data.objects if o.name in ("Icosphere",)]:
        for c in list(ob.users_collection):
            c.objects.unlink(ob)
        CUR[0].objects.link(ob)
    wr.play(arm, [("Sword_Idle", 1, 88, 3)], PFX)
    root = empty(f"{PFX}_PlayerRoot", V(at))
    arm.parent = root
    arm.location = (0, 0, 0)
    arm.rotation_euler = (0, 0, wr.face(V(face_dir)))
    tn.key(root, 1, loc=V(at), scale=1.0)
    return root, arm


# ------------------------------------------------------------------ stage + save
def finish(grid_center, shots, end, label_size=0.42, ortho=22.0):
    c = bpy.data.collections.new(f"{PFX}_Stage")
    scene.collection.children.link(c)
    CUR[0] = c
    cam_data = bpy.data.cameras.new(f"{PFX}_Cam")
    cam = bpy.data.objects.new(f"{PFX}_Cam", cam_data)
    c.objects.link(cam)
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = ortho
    cam_data.clip_end = 400
    cam.location = V(grid_center) + V((0, 0, 1.0)) + toward_cam * 120
    cam.rotation_euler = cam_rot
    scene.camera = cam
    ld = bpy.data.lights.new(f"{PFX}_Sun", "SUN")
    ld.energy = 2.6
    ld.use_shadow = False
    sunl = bpy.data.objects.new(f"{PFX}_Sun", ld)
    sunl.rotation_euler = V((-0.45, 0.35, -0.82)).to_track_quat("-Z", "Y").to_euler()
    c.objects.link(sunl)
    gm = tn.new_material(f"{PFX}_Ground")
    nt = gm.node_tree
    ch = nt.nodes.new("ShaderNodeTexChecker")
    ch.inputs["Scale"].default_value = 60.0
    ch.inputs["Color1"].default_value = (0.05, 0.052, 0.058, 1)
    ch.inputs["Color2"].default_value = (0.062, 0.064, 0.07, 1)
    tcg = nt.nodes.new("ShaderNodeTexCoord")
    nt.links.new(tcg.outputs["UV"], ch.inputs["Vector"])
    tn.finish(nt, ch.outputs["Color"], 1.0, 1.0)
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=globals().get("GROUND", 30), calc_uvs=True)
    gro = mesh_obj(f"{PFX}_Ground", bm, gm)
    gro.location = V(grid_center)
    world = scene.world or bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bgn = next((n for n in world.node_tree.nodes if n.type == "BACKGROUND"), None)
    if bgn:
        bgn.inputs["Color"].default_value = (0.012, 0.012, 0.016, 1)
    scene.render.engine = "BLENDER_EEVEE"
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
    scene.render.fps = FPS
    scene.frame_start, scene.frame_end = 1, end
    scene.sync_mode = "NONE"
    try:
        tn.setup_bloom(scene, f"{PFX}_Bloom", threshold=1.25, strength=0.4)
    except Exception as e:  # noqa: BLE001
        print("bloom skipped", e)
    scene["shots"] = json.dumps({k: [list(v[0]), v[1], v[2], v[3]] for k, v in shots.items()})
    scene["pfx"] = PFX
    scene.frame_set(1)
    out = os.path.join(HERE, f"{MOB}_toon.blend")
    if bpy.app.background:
        os.makedirs(HERE, exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=out)
    print("RESULT", MOB, len(bpy.data.objects), "objects | actions", sorted(a.name for a in bpy.data.actions if a.name.startswith(MOB)), "| saved", out)


# ================================================================== batch-2 extras (Kappa / Gashadokuro / Rusalka / Fomorian)
def interp_r(radii, s):
    i = min(int(s), len(radii) - 2)
    f = s - i
    a, b = radii[i], radii[i + 1]
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        return a + (b - a) * f
    a, b = _vec(a, 2), _vec(b, 2)
    return (a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)


def limb(R, pname, pts, radii, owners, mats, ink=0.01, around=12, per_seg=5, sgrad=None, twist_ref=None):
    """A smooth tapered limb / body tube through control pts (catmull), one radius per control point (muscle bulges,
    narrow joints), skinned: segment i (pts[i] -> pts[i+1]) owned by owners[i], blended across each joint."""
    samples, sidx = catmull(pts, per_seg)
    rr = [interp_r(radii, s) for s in sidx]
    bm = tube_bm(samples, rr, around, twist_ref=twist_ref)
    w = chain_weights(samples, sidx, lambda i: owners[min(i, len(owners) - 1)])
    return R.skin(pname, bm, mats, w, ink=ink, sgrad=sgrad)


def bone_pt(R, p, bone, co):
    """Armature-space position of rest-space point co carried by bone in pose p."""
    return R.fk(p)[bone] @ (V(co) - R.heads[bone])


def water_mat(name, stops, hot=1.1, opacity=0.9, fw=0.85, lw=0.35, bias=0.0, nscale=0.0):
    """Blended cel water: facing bands (deep -> light -> white crest), glow on the crest only, masked by
    tail < UV.x < reach (pours / streams), fades by 'fade', erodes by 'erode'."""
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    tc, u, v = uv_split(nt)
    co = tc.outputs["Object"]
    tone = M(nt, "ADD", tn.cel_tone(nt, facing_weight=fw, light_weight=lw, bias=bias), tn.object_attr(nt, "boost"))
    if nscale:
        tone = M(nt, "ADD", tone, M(nt, "MULTIPLY", M(nt, "SUBTRACT", tn.noise(nt, co, nscale), 0.5), 0.25))
    color = ramp_n(nt, tone, stops)
    hotm = M(nt, "GREATER_THAN", tone, stops[-1][0])
    vis = M(nt, "MULTIPLY", M(nt, "LESS_THAN", u, tn.object_attr(nt, "reach")), M(nt, "GREATER_THAN", u, tn.object_attr(nt, "tail")))
    a = M(nt, "MULTIPLY", vis, M(nt, "MULTIPLY", M(nt, "ADD", M(nt, "MULTIPLY", hotm, 1.0 - opacity), opacity),
                                 M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade"))))
    a = M(nt, "MULTIPLY", a, dissolve_alpha(nt, co, 2.6))
    tn.finish(nt, color, a, M(nt, "ADD", 1.0, M(nt, "MULTIPLY", hotm, hot)))
    mat.use_backface_culling = True
    return mat


def outward(bm, pts):
    """Flip any tube face whose normal points toward its centreline (fixes tight / self-touching tubes)."""
    P = [V(p) for p in pts]
    bm.normal_update()
    for f in bm.faces:
        c = f.calc_center_median()
        q = min(P, key=lambda p: (p - c).length_squared)
        if f.normal.dot(c - q) < 0:
            f.normal_flip()
    return bm


_WR = {}


def player_copy(at, face_dir, name=None):
    """A COPY of the player warrior per call (several attack stations can each have one); root empty for flinches."""
    if not _WR:
        before = set(bpy.data.objects)
        arm, parts = wr.load(scene)
        src = bpy.data.collections.new(f"{PFX}_PlayerSrc")
        scene.collection.children.link(src)
        for o in set(bpy.data.objects) - before:
            for cc in list(o.users_collection):
                cc.objects.unlink(o)
            src.objects.link(o)
        src.hide_render = True
        bpy.context.view_layer.layer_collection.children[src.name].exclude = True
        _WR["arm"], _WR["parts"] = arm, [o for o in arm.children if o.type == "MESH"]
    root = empty(name or f"{PFX}_PlayerRoot_{CUR[0].name}", V(at))
    a = _WR["arm"].copy()
    a.animation_data_clear()
    CUR[0].objects.link(a)
    a.parent = root
    a.location = (0, 0, 0)
    a.rotation_euler = (0, 0, wr.face(V(face_dir)))
    for p in _WR["parts"]:
        q = p.copy()
        CUR[0].objects.link(q)
        q.parent = a
        if p.parent_type == "BONE":
            q.parent_type = "BONE"
            q.parent_bone = p.parent_bone
        for m in q.modifiers:
            if m.type == "ARMATURE":
                m.object = a
    wr.play(a, [("Sword_Idle", 1, 88, 3)], root.name)
    tn.key(root, 1, loc=V(at), scale=1.0)
    return root, a


def masked_ink(name, color):
    """Ink hull material that honours the reach/tail UV mask + fade (for pours / streams that grow)."""
    mat = tn.new_material(name, ink=True)  # hard 0/1 mask -> keep it depth-writing (a blended hull would draw over its own blended surface)
    nt = mat.node_tree
    tc, u, v = uv_split(nt)
    vis = M(nt, "MULTIPLY", M(nt, "LESS_THAN", u, tn.object_attr(nt, "reach")), M(nt, "GREATER_THAN", u, tn.object_attr(nt, "tail")))
    tn.finish(nt, tn.const_color(nt, color), M(nt, "MULTIPLY", vis, M(nt, "LESS_THAN", tn.object_attr(nt, "fade"), 0.6)), 1.0)
    return mat


def drop_bm(L=0.1, r=0.03, around=8):
    """A teardrop along +X: round head at +X, tapering tail toward -X; UV.x 0 tail -> 1 head."""
    pts = [V((-L, 0, 0)), V((-L * 0.55, 0, 0)), V((-r * 0.6, 0, 0)), V((0, 0, 0)), V((r * 0.6, 0, 0)), V((r * 0.95, 0, 0))]
    radii = [0.002, r * 0.35, r * 0.85, r, r * 0.8, 0.003]
    return tube_bm(pts, radii, around)


def droplets(prefix, at, f0, n, mats, speed=(1.2, 2.6), up=(1.0, 2.4), life=(12, 18), size=(0.7, 1.2), dirv=None, cone=1.3,
             grav=9.0, drag=0.97, ink=0.004, L=0.09, r=0.03, stagger=1, splat=True, spread=0.0):
    """3D water droplets flung out: each a teardrop pointing along its velocity, stretching with speed; on landing
    it flattens to a little bead and erodes away (fades over its last ~40%)."""
    obs = []
    for k in range(n):
        a = (math.atan2(dirv.y, dirv.x) + random.uniform(-cone, cone)) if dirv is not None else random.uniform(0, TAU)
        sp = random.uniform(*speed)
        vel = V((math.cos(a) * sp, math.sin(a) * sp, random.uniform(*up)))
        ob = mesh_obj(f"{prefix}{k:02d}", drop_bm(L, r), mats[k % len(mats)], smooth=True, ink=ink)
        ob.rotation_mode = "QUATERNION"
        pos = V(at) + V((random.uniform(-spread, spread), random.uniform(-spread, spread), 0))
        Lf = random.randint(*life)
        s = random.uniform(*size)
        fs = f0 + random.randint(0, stagger)
        hidden_until(ob, fs)
        landed = False
        for f in range(fs, fs + Lf + 1):
            u = (f - fs) / Lf
            if not landed:
                q = vel.to_track_quat("X", "Z")
                st = 1.0 + min(vel.length / 4.0, 0.8)
                sc = (s * st, s / st ** 0.5, s / st ** 0.5)
            else:
                q = Quaternion()
                sc = (s * 1.5, s * 1.5, s * 0.3)
            k_ = 1.0 if u < 0.6 else max(0.05, (1 - u) / 0.4)
            ob.location = pos.copy()
            ob.rotation_quaternion = q
            ob.scale = tuple(x * k_ for x in sc)
            ob.keyframe_insert("location", frame=f)
            ob.keyframe_insert("rotation_quaternion", frame=f)
            ob.keyframe_insert("scale", frame=f)
            if not landed:
                vel *= drag
                vel.z -= grav / FPS
                pos += vel / FPS
                if pos.z < 0.015:
                    pos.z = 0.015
                    landed = splat
                    if not splat:
                        vel = V((vel.x * 0.4, vel.y * 0.4, abs(vel.z) * 0.25))
        ob.scale = (0, 0, 0)
        ob.keyframe_insert("scale", frame=fs + Lf + 1)
        obs.append(ob)
    return obs


def crown_bm(R=0.4, H=0.3, n=12, wall=0.05, seed_=None, segs=36):
    """A splash crown: a thick flared wall (lathe) whose rim rises into n jagged pointed spikes leaning outward."""
    rnd = random.Random(seed_)
    bm = bmesh.new()
    rows = 7
    ph = [rnd.uniform(0.6, 1.25) for _ in range(n)]
    verts = []
    for j in range(rows + 1):
        v = j / rows
        ring = []
        for k in range(segs):
            t = k / segs * TAU
            kk = (k / segs) * n
            sp = abs(math.sin(math.pi * kk)) ** 1.7        # spike profile (rounded peaks between columns)
            hh = H * (0.35 + 0.65 * sp * ph[int(kk) % n])
            z = v * hh
            rad = R * (1 + 0.45 * v ** 1.6) - wall * 0.5
            thick = wall * (1 - 0.85 * v)
            ring.append((t, rad, z, thick))
        verts.append(ring)
    outer = [[bm.verts.new((math.cos(t) * (r_ + th), math.sin(t) * (r_ + th), z)) for (t, r_, z, th) in ring] for ring in verts]
    inner = [[bm.verts.new((math.cos(t) * r_, math.sin(t) * r_, z)) for (t, r_, z, th) in ring] for ring in verts]
    for j in range(rows):
        for k in range(segs):
            k1 = (k + 1) % segs
            bm.faces.new((outer[j][k], outer[j][k1], outer[j + 1][k1], outer[j + 1][k]))
            bm.faces.new((inner[j][k1], inner[j][k], inner[j + 1][k], inner[j + 1][k1]))
    for k in range(segs):
        k1 = (k + 1) % segs
        bm.faces.new((outer[rows][k], outer[rows][k1], inner[rows][k1], inner[rows][k]))
        bm.faces.new((inner[0][k], inner[0][k1], outer[0][k1], outer[0][k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def crown_splash(name, at, f0, mat, R=0.35, H=0.35, n=11, grow=5, life=16, ink_mat=None, seed_=None, rise=1.0, s_end=1.6):
    """A volumetric splash crown bursting up at `at`: shoots up + flares out, then sinks back, eroding over its last 40%."""
    ob = mesh_obj(name, crown_bm(R, H, n, seed_=seed_), mat, smooth=True)
    if ink_mat is not None:
        tn.add_ink(ob, ink_mat, 0.012)
    ob.location = V(at)
    hidden_until(ob, f0)
    tn.key(ob, f0, scale=(0.4, 0.4, 0.15), erode=0.0, fade=0.0)
    tn.set_interp(ob, f0, "EXPO", "EASE_OUT")
    tn.key(ob, f0 + grow, scale=(1.0, 1.0, rise))
    tn.key(ob, f0 + int(life * 0.55), scale=(1.25, 1.25, rise * 0.8), erode=0.0)
    tn.key(ob, f0 + life, scale=(s_end, s_end, 0.25), erode=1.02)
    tn.key(ob, f0 + life + 1, scale=0.0)
    return ob


def puddle(name, at, f0, mat, r=(0.6, 0.45), grow=10, hold=None, out=12, seed_=3, thick=0.035, lump=0.22):
    """A thick lumpy water puddle (a squashed lumpy blob, not a decal) spreading from `at`; optional erode-out."""
    bm = lumpy(1.0, lump, 3, seed_=seed_)
    ob = mesh_obj(name, bm, mat, smooth=True)
    tn.add_ink(ob, M_INK, 0.01)
    ob.location = V(at)
    hidden_until(ob, f0)
    tn.key(ob, f0, scale=(r[0] * 0.15, r[1] * 0.15, thick * 0.5), erode=0.0)
    tn.set_interp(ob, f0, "EXPO", "EASE_OUT")
    tn.key(ob, f0 + grow, scale=(r[0], r[1], thick))
    if hold is not None:
        tn.key(ob, f0 + grow + hold, scale=(r[0] * 1.06, r[1] * 1.06, thick * 0.8), erode=0.0)
        tn.key(ob, f0 + grow + hold + out, scale=(r[0] * 1.1, r[1] * 1.1, thick * 0.5), erode=1.02)
        tn.key(ob, f0 + grow + hold + out + 1, scale=0.0)
    return ob


def music_note_bm(s=0.12, double=False):
    """A chunky 3D eighth note: a tilted ellipsoid head, a tube stem and a curved flag (or a beamed pair)."""
    bm = ellipsoid((0, 0, 0), (s * 0.62, s * 0.36, s * 0.44), seg=14, rings=8, rot=(0, -25, 0))
    stem_x = s * 0.5
    merge(bm, tube_bm([(stem_x, 0, 0.05 * s), (stem_x, 0, s * 1.7)], [s * 0.09, s * 0.08], 8))
    if double:
        merge(bm, xf(ellipsoid((0, 0, 0), (s * 0.62, s * 0.36, s * 0.44), seg=14, rings=8, rot=(0, -25, 0)), Matrix.Translation(V((s * 1.3, 0, s * 0.3)))))
        merge(bm, tube_bm([(stem_x + s * 1.3, 0, s * 0.35), (stem_x + s * 1.3, 0, s * 2.0)], [s * 0.09, s * 0.08], 8))
        merge(bm, box_bm((stem_x + s * 0.65, 0, s * 1.85), (s * 1.4, s * 0.16, s * 0.3), rot=(0, -12, 0)))
    else:
        merge(bm, tube_bm(bez((stem_x, 0, s * 1.7), (stem_x + s * 0.7, 0, s * 1.3), (stem_x + s * 0.45, 0, s * 0.75), 6),
                          [s * 0.16, s * 0.15, s * 0.13, s * 0.11, s * 0.08, s * 0.05, s * 0.02], 8))
    return bm

# ================================================================== draugr extras (copied from vfx/mob_draugr_toon/scripts/mob_lib.py)
def player(name, at, face_dir=V((-1, 0, 0)), action="Sword_Idle"):
    """A COPY of the player warrior under a root empty (several per .blend); key the root for flinches / drags."""
    if not _WR:
        before = set(bpy.data.objects)
        arm, parts = wr.load(scene)
        src = bpy.data.collections.new(f"{PFX}_PlayerSrc")
        scene.collection.children.link(src)
        for o in set(bpy.data.objects) - before:
            for cc in list(o.users_collection):
                cc.objects.unlink(o)
            src.objects.link(o)
        bpy.context.view_layer.layer_collection.children[src.name].exclude = True
        _WR["arm"], _WR["parts"] = arm, [o for o in arm.children if o.type == "MESH" and not o.hide_render]
    FX = FXPAR[0]
    FXPAR[0] = None
    root = empty(name, V(at))
    FXPAR[0] = FX
    root.rotation_euler = (0, 0, wr.face(V(face_dir)))
    a = _WR["arm"].copy()
    a.animation_data_clear()
    CUR[0].objects.link(a)
    a.parent = root
    a.location = (0, 0, 0)
    for p in _WR["parts"]:
        q = p.copy()
        CUR[0].objects.link(q)
        q.parent = a
        if p.parent_type == "BONE":
            q.parent_type = "BONE"
            q.parent_bone = p.parent_bone
        for m in q.modifiers:
            if m.type == "ARMATURE":
                m.object = a
    if action in bpy.data.actions:
        wr.play(a, [(action, 1, None, 12)], name)
    tn.key(root, 1, loc=V(at), scale=1.0)
    return root, a


def set_world(R, p, bn, Mw):
    """Pose bone bn so its frame (armature space) equals the 4x4 Mw (rotation + head position)."""
    R.orient(p, bn, Mw.to_3x3().normalized())
    R.place(p, bn, Mw.translation)
    return p


def legs_ik(R, p, targets, pole=V((1, 0, 0)), chains=None, flat=True):
    """Plant feet: targets {side: ankle position (armature space)}; chains: {side: (thigh, shin, foot)}."""
    for s, tgt in targets.items():
        up, lo, ft = chains[s] if chains else (f"thigh_{s}", f"shin_{s}", f"foot_{s}")
        R.ik2(p, up, lo, ft, V(tgt), pole, end_rot=Matrix.Identity(3) if flat else None)
    return p


def gait(t, per, ph, stride, lift, duty=0.6):
    """Foot offset along x (+fwd) and z lift for a looping in-place gait; ph 0..1."""
    u = ((t / per) + ph) % 1.0
    if u < duty:                         # stance: foot slides back on the ground
        s = u / duty
        return stride * (0.5 - s), 0.0
    s = (u - duty) / (1 - duty)          # swing: lift + forward
    e = smooth(s)
    return stride * (-0.5 + e), lift * math.sin(math.pi * s)


def prism_bm(outline, thick):
    """Extrude a 2D outline [(x, z)] along Y by thick (centred): a slab (axe heads, blades, sigils)."""
    bm = bmesh.new()
    n = len(outline)
    f_ = [bm.verts.new((x, -thick / 2, z)) for x, z in outline]
    b_ = [bm.verts.new((x, thick / 2, z)) for x, z in outline]
    bm.faces.new(f_)
    bm.faces.new(list(reversed(b_)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((f_[i], f_[j], b_[j], b_[i]))
    bmesh.ops.triangulate(bm, faces=bm.faces[:2])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def crystal_bm(base, d, L, r, sides=6, seed_=0):
    """A hexagonal ice / crystal prism with a pointed tip from base along d."""
    d = V(d).normalized()
    a = d.orthogonal().normalized()
    b = d.cross(a)
    bm = bmesh.new()
    rnd = random.Random(seed_)
    tw = rnd.uniform(0, 1)
    ringA = [bm.verts.new(V(base) + (a * math.cos(tw + k / sides * TAU) + b * math.sin(tw + k / sides * TAU)) * r) for k in range(sides)]
    ringB = [bm.verts.new(V(base) + d * L * 0.72 + (a * math.cos(tw + k / sides * TAU) + b * math.sin(tw + k / sides * TAU)) * r * 0.92) for k in range(sides)]
    tip = bm.verts.new(V(base) + d * L)
    bot = bm.verts.new(V(base) - d * r * 0.3)
    for k in range(sides):
        k1 = (k + 1) % sides
        bm.faces.new((ringA[k], ringA[k1], ringB[k1], ringB[k]))
        bm.faces.new((ringB[k], ringB[k1], tip))
        bm.faces.new((ringA[k1], ringA[k], bot))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def crystal_cluster_bm(base, up, n, L, r, spread=0.6, seed_=0):
    rnd = random.Random(seed_)
    up = V(up).normalized()
    a = up.orthogonal().normalized()
    b = up.cross(a)
    bm = bmesh.new()
    for k in range(n):
        t = rnd.uniform(0, TAU)
        sp = rnd.uniform(0.15, 1.0) * spread
        d = (up + (a * math.cos(t) + b * math.sin(t)) * sp).normalized()
        off = (a * math.cos(t) + b * math.sin(t)) * r * rnd.uniform(0.3, 1.6) if k else V((0, 0, 0))
        f = rnd.uniform(0.55, 1.0) if k else 1.0
        merge(bm, crystal_bm(V(base) + off, d, L * f, r * rnd.uniform(0.6, 1.0) * f ** 0.5, 6, seed_ + k))
    return bm


def link_bm(L=0.09, R=0.03, r=0.009, seg=14, around=6):
    """One chain link: a stadium ring in local XZ (long axis X), wire radius r."""
    pts = []
    half = L / 2 - R
    for k in range(seg + 1):
        t = k / seg * TAU
        x = R * math.cos(t) + (half if math.cos(t) >= 0 else -half)
        pts.append(V((x, 0, R * 1.0 * math.sin(t))))
    bm = tube_bm(pts, [r] * len(pts), around, caps=False)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    return bm


def chain_frames(pts, L=0.09, r=0.009, per_seg=8):
    """Matrices (link centre + orientation) for a chain of links laid along a polyline (alternating 90 deg twists)."""
    P, _ = catmull(pts, per_seg)
    acc = [0.0]
    for i in range(1, len(P)):
        acc.append(acc[-1] + (P[i] - P[i - 1]).length)
    step = L - 2 * r - 0.01
    out = []
    s, k = step * 0.5, 0
    while s < acc[-1]:
        i = 0
        while i < len(P) - 2 and acc[i + 1] < s:
            i += 1
        f = (s - acc[i]) / max(acc[i + 1] - acc[i], 1e-6)
        c = P[i].lerp(P[i + 1], f)
        d = (P[i + 1] - P[i]).normalized()
        q = V((1, 0, 0)).rotation_difference(d)
        out.append(Matrix.Translation(c) @ q.to_matrix().to_4x4() @ Matrix.Rotation(math.pi / 2 * (k % 2), 4, "X"))
        s += step
        k += 1
    return out


def chain_bm(pts, L=0.09, R=0.03, r=0.009):
    """A static chain mesh along a polyline."""
    bm = bmesh.new()
    for Mx in chain_frames(pts, L, r):
        merge(bm, xf(link_bm(L, R, r), Mx))
    return bm


def poly_point(P, s):
    """Point at arc fraction s (0..1) along a polyline + its direction."""
    P = [V(p) for p in P]
    acc = [0.0]
    for i in range(1, len(P)):
        acc.append(acc[-1] + (P[i] - P[i - 1]).length)
    L = clamp(s) * acc[-1]
    for i in range(len(P) - 1):
        if acc[i + 1] >= L:
            f = (L - acc[i]) / max(acc[i + 1] - acc[i], 1e-6)
            return P[i].lerp(P[i + 1], f), (P[i + 1] - P[i]).normalized()
    return P[-1], (P[-1] - P[-2]).normalized()


def wing_bm(L, W, curl=0.02, thick=0.005, n=10, sweep=0.0, notch=0.0, seed_=0):
    """A thin wing in local XY: root at the origin, out along +Y, leading edge on +X, with thickness.
    W is the max chord; sweep shifts the tip back; notch adds ragged bites on the trailing edge."""
    rnd = random.Random(seed_)
    bm = bmesh.new()
    top, bot = [], []
    for i in range(n + 1):
        t = i / n
        w = W * (0.25 + 0.75 * math.sin(math.pi * (0.15 + 0.85 * t)) ** 0.7) if i < n else W * 0.08
        if notch and 0 < i < n:
            w *= 1 - notch * rnd.uniform(0, 1) * (i % 2)
        y = L * t
        z = curl * math.sin(math.pi * t)
        x0, x1 = w * 0.3 - sweep * t * t, -w * 0.7 - sweep * t * t
        top.append((bm.verts.new((x0, y, z + thick)), bm.verts.new((x1, y, z + thick))))
        bot.append((bm.verts.new((x0, y, z - thick)), bm.verts.new((x1, y, z - thick))))
    for i in range(n):
        bm.faces.new((top[i][0], top[i + 1][0], top[i + 1][1], top[i][1]))
        bm.faces.new((bot[i][1], bot[i + 1][1], bot[i + 1][0], bot[i][0]))
        bm.faces.new((top[i][0], bot[i][0], bot[i + 1][0], top[i + 1][0]))
        bm.faces.new((top[i + 1][1], bot[i + 1][1], bot[i][1], top[i][1]))
    bm.faces.new((top[0][1], bot[0][1], bot[0][0], top[0][0]))
    bm.faces.new((top[n][0], bot[n][0], bot[n][1], top[n][1]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def fade_out(ob, f0, f1):
    tn.key(ob, f0, fade=0.0)
    tn.key(ob, f1, fade=1.0)
    tn.key(ob, f1 + 1, scale=0.0)


def stripe_mask(axis="Z", freq=40.0, width=0.5, warp=0.0):
    """mix2 mask fn for body_mat: hard stripes along an object-space axis (mail rows, plank lines, scale rows)."""
    def fn(nt, u, v, co):
        sep = nt.nodes.new("ShaderNodeSeparateXYZ")
        nt.links.new(co, sep.inputs[0])
        a = sep.outputs[{"X": 0, "Y": 1, "Z": 2}[axis]]
        if warp:
            a = M(nt, "ADD", a, M(nt, "MULTIPLY", tn.noise(nt, co, 6.0), warp))
        s = M(nt, "SINE", M(nt, "MULTIPLY", a, freq))
        return M(nt, "GREATER_THAN", s, 1 - 2 * width)
    return fn


def noise_mask(scale=4.0, thr=0.55):
    """mix2 mask fn: blotches (mould, rust, frost patches)."""
    def fn(nt, u, v, co):
        return M(nt, "GREATER_THAN", tn.noise(nt, co, scale, detail=2.0), thr)
    return fn


# ================================================================== batch-3 additions (Nuckelavee / Ifrit / Ahuizotl)
def ell_pt(C, r, rot, th, ph):
    """Point + outward normal on a rotated ellipsoid (th: azimuth round local Z, ph: elevation)."""
    Rm = Euler([a * D2R for a in rot]).to_matrix()
    loc = V((r[0] * math.cos(ph) * math.cos(th), r[1] * math.cos(ph) * math.sin(th), r[2] * math.sin(ph)))
    nrm = V((loc.x / r[0] ** 2, loc.y / r[1] ** 2, loc.z / r[2] ** 2)).normalized()
    return V(C) + Rm @ loc, (Rm @ nrm).normalized()


def lens_on(p, n, rr, h, seg=10, spin=0.0):
    """A raised lens plate (scute / scale / boil) sitting on a surface at p facing n."""
    bm = ellipsoid((0, 0, 0), (rr[0], rr[1], h), seg=seg, rings=6, rot=(0, 0, spin))
    q = V((0, 0, 1)).rotation_difference(V(n))
    return xf(bm, Matrix.Translation(V(p)) @ q.to_matrix().to_4x4())


def surf_path(C, r, rot, thph, lift=0.004, per=4):
    """A smooth path lying on an ellipsoid surface through (theta, phi) control pairs, lifted off it."""
    pts = []
    for th, ph in thph:
        p, n = ell_pt(C, r, rot, th, ph)
        pts.append(p + n * lift)
    return catmull(pts, per)[0]


def stripe_tone(axis="Z", freq=60.0, amt=-0.14, width=0.3, warp=0.6, scale=5.0):
    """tone_add fn: hard striations (muscle fibres) as band shifts along an object-space axis (or 'XY')."""
    def fn(nt, co):
        sep = nt.nodes.new("ShaderNodeSeparateXYZ")
        nt.links.new(co, sep.inputs[0])
        if axis == "XY":
            a = M(nt, "ADD", sep.outputs[0], M(nt, "MULTIPLY", sep.outputs[1], 0.7))
        else:
            a = sep.outputs[{"X": 0, "Y": 1, "Z": 2}[axis]]
        if warp:
            a = M(nt, "ADD", a, M(nt, "MULTIPLY", tn.noise(nt, co, scale), warp / freq * 6.0))
        s = M(nt, "SINE", M(nt, "MULTIPLY", a, freq))
        return M(nt, "MULTIPLY", M(nt, "GREATER_THAN", s, 1 - 2 * width), amt)
    return fn


def prop_tone(prop, gain):
    """tone_add fn: shift the tone by an object prop (pulses / heat)."""
    def fn(nt, co):
        return M(nt, "MULTIPLY", tn.object_attr(nt, prop), gain)
    return fn


def tones(*fns):
    def fn(nt, co):
        out = None
        for f_ in fns:
            s = f_(nt, co)
            out = s if out is None else M(nt, "ADD", out, s)
        return out
    return fn


def frame_value(nt, expr):
    """A Value node driven by a simple-expression driver (e.g. 'sin(frame/90*6.2832)')."""
    v = nt.nodes.new("ShaderNodeValue")
    fc = v.outputs[0].driver_add("default_value")
    fc.driver.type = "SCRIPTED"
    fc.driver.expression = expr
    return v.outputs[0]


def coat_mat(name, stops, scale=3.0, thr=0.48, opacity=0.72, N=90, hot=0.8, rise=0.0, edge=None, edge_w=0.035, edge_hot=1.2):
    """A clinging smoke / tint coat (wraps a body as a pushed-out copy): 4D-noise patches (W loops over N frames),
    hard bands, glow on the top band, blended, front faces only; fades by 'fade', strength scaled by 'coat'."""
    mat = blended(tn.new_material(name))
    nt = mat.node_tree
    co = nt.nodes.new("ShaderNodeTexCoord").outputs["Object"]
    if rise:
        vec = nt.nodes.new("ShaderNodeVectorMath")
        vec.operation = "ADD"
        nt.links.new(co, vec.inputs[0])
        cmb = nt.nodes.new("ShaderNodeCombineXYZ")
        nt.links.new(frame_value(nt, f"-{rise}*(frame % {N})/{N}"), cmb.inputs[2])
        nt.links.new(cmb.outputs[0], vec.inputs[1])
        co_n = vec.outputs[0]
    else:
        co_n = co
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.noise_dimensions = "4D"
    nz.inputs["Scale"].default_value = scale
    nz.inputs["Detail"].default_value = 2.0
    nt.links.new(co_n, nz.inputs["Vector"])
    nt.links.new(frame_value(nt, f"0.8*sin(frame/{N}*6.283185)"), nz.inputs["W"])
    n = nz.outputs["Fac"]
    tone = M(nt, "ADD", tn.cel_tone(nt, facing_weight=0.6, light_weight=0.4, bias=0.0), M(nt, "MULTIPLY", M(nt, "SUBTRACT", n, 0.5), 1.2))
    color = ramp_n(nt, tone, stops)
    hotm = M(nt, "GREATER_THAN", tone, stops[-1][0])
    T = M(nt, "ADD", thr, M(nt, "MULTIPLY", M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "coat")), 0.6))
    a = M(nt, "MULTIPLY", M(nt, "GREATER_THAN", n, T), opacity)
    strength = M(nt, "ADD", 1.0, M(nt, "MULTIPLY", hotm, hot))
    if edge is not None:  # a glowing band riding each patch's edge (the patches read from far away)
        em = M(nt, "LESS_THAN", n, M(nt, "ADD", T, edge_w))
        color = tn.mix_rgb(nt, em, color, tn.const_color(nt, edge))
        strength = M(nt, "ADD", strength, M(nt, "MULTIPLY", em, edge_hot))
        a = M(nt, "MAXIMUM", a, M(nt, "MULTIPLY", M(nt, "MULTIPLY", em, M(nt, "GREATER_THAN", n, T)), 0.95))
    a = M(nt, "MULTIPLY", a, M(nt, "SUBTRACT", 1.0, tn.object_attr(nt, "fade")))
    tn.finish(nt, color, a, strength)
    mat.use_backface_culling = True
    return mat


def coat(parts, mat, push=0.03, suffix="Coat", coll=None):
    """Pushed-out copies (shared mesh, object-linked material) of body parts: an aura / status / tint that wraps
    the silhouette. Ink hulls are dropped. Returns the coat objects (key their 'coat' 0..1 + 'fade')."""
    bpy.context.view_layer.update()
    obs = []
    for ob in parts:
        if ob.type != "MESH":
            continue
        c = ob.copy()
        c.name = f"{ob.name}_{suffix}"
        (coll or CUR[0]).objects.link(c)
        for m in list(c.modifiers):
            if m.type == "SOLIDIFY":
                c.modifiers.remove(m)
        for slot in c.material_slots:
            slot.link = "OBJECT"
            slot.material = mat
        ws = max(ob.matrix_world.to_scale().x, 1e-6)
        d = c.modifiers.new("Push", "DISPLACE")
        d.mid_level = 0.0
        d.strength = push / ws
        d.direction = "NORMAL"
        c["coat"] = 1.0
        c["fade"] = 0.0
        if c.animation_data:
            for fc in list(c.animation_data.drivers):
                if fc.data_path in ('["fade"]', '["coat"]', '["erode"]'):
                    c.animation_data.drivers.remove(fc)
        obs.append(c)
    return obs


def cycle_all(ob):
    for fc in tn.fcurves(ob):
        if not any(m.type == "CYCLES" for m in fc.modifiers):
            fc.modifiers.new("CYCLES")


def loop_puff(name, mat, N, f0, life, path_fn, size_fn, ink_mat=None, ink=0.03, seed_=0, sub=2):
    """A cel puff living frames f0..f0+life on a looping station (keys span exactly N frames, CYCLES): path_fn(u)
    -> position, size_fn(u) -> scale (u 0..1 over the life); erodes over the last ~40%."""
    pf = mesh_obj(name, lumpy(1.0, 0.24, sub, seed_=seed_), mat, smooth=True)
    tn.add_ink(pf, ink_mat or M_INK, ink)
    pf.rotation_euler = (random.uniform(0, 6), random.uniform(0, 6), random.uniform(0, 6))
    tn.key(pf, f0, loc=path_fn(0.0), scale=0.0, erode=0.0)
    steps = 6
    for i in range(1, steps + 1):
        u = i / steps
        f = f0 + life * u
        pf.location = path_fn(u)
        sz = size_fn(u)
        pf.scale = tuple(sz) if isinstance(sz, (tuple, list)) else (sz,) * 3
        pf.keyframe_insert("location", frame=f)
        pf.keyframe_insert("scale", frame=f)
    tn.key(pf, f0 + life * 0.55, erode=0.0)
    tn.key(pf, f0 + life, erode=1.02)
    tn.key(pf, f0 + life + 1, scale=0.0)
    tn.key(pf, f0 + N, loc=path_fn(0.0), scale=0.0, erode=0.0)
    cycle_all(pf)
    return pf


def bubble(name, at_fn, f0, grow, mat, r=0.04, pop=2, ink=0.004, drops=None):
    """A boiling bubble swelling on a surface (at_fn(f) -> position) and popping (shrinks fast, leaves `drops`)."""
    ob = mesh_obj(name, ico((0, 0, 0), 1.0, 2), mat, smooth=True, ink=ink)
    hidden_until(ob, f0)
    for f in range(f0, f0 + grow + pop + 1):
        u = (f - f0) / grow
        s = r * (0.2 + 0.8 * smooth(u)) if f <= f0 + grow else r * 1.15 * (1 - (f - f0 - grow) / (pop + 1))
        tn.key(ob, f, loc=at_fn(f), scale=max(s, 0.0))
    tn.key(ob, f0 + grow + pop + 1, scale=0.0)
    return ob


# ================================================================== ANIMATION KIT v2 (Dokkalfr re-animation, 2026-11-04)
# Reusable for any humanoid mob on the world-aligned bone rig above. See ../ANIMATION_METHOD.md for the recipe.
#   Keys          pose-to-pose track: key poses at frames, monotone cubic (PCHIP) spacing per channel, so extremes
#                 ease and passing poses flow; 'hold' keys stop dead; loop=N wraps tangents for seamless cycles;
#                 per-bone time offsets (succession / overlap) via Keys.at(t, offs).
#   SUCCESSION    default overlap offsets (frames): hips lead, chest, shoulder, arm, hand trail.
#   foot_ik       planted feet: ankle targets + foot pitch/yaw, soft IK (no knee pop at full extension).
#   Chain / cloth_pass   bone chains (cloak grid, hair, hood tail, flaps) simulated as damped springs with gravity,
#                 air drag + wind, distance links between columns, capsule colliders and a floor; loops are simulated
#                 for several cycles and seam-corrected so frame N == frame 0.
#   Rig.clip_v2   samples a clip fn(t) -> pose, runs cloth_pass, keys one Action.
#   sheet_weights cloth-sheet skin weights (columns x rows) for a chain grid.

class Keys:
    """Pose-to-pose track. keys: [(frame, pose)] or (frame, pose, 'hold'). Each channel is interpolated with a
    monotone cubic through the key values (PCHIP: never overshoots, eases into extremes, flows through passing
    poses). 'hold' = zero tangent (ease in and out of that key). loop=N: keys in [0, N); the curve wraps."""

    def __init__(self, keys, loop=None):
        ks = sorted([(k[0], k[1], k[2] if len(k) > 2 else "auto") for k in keys], key=lambda k: k[0])
        self.loop = loop
        self.ts = [float(k[0]) for k in ks]
        self.flags = [k[2] for k in ks]
        chans = set()
        for k in ks:
            chans |= set(k[1])
        self.vals, self.ms = {}, {}
        for c in chans:
            vs = []
            for k in ks:
                v = k[1].get(c)
                if v is None:
                    v = 0.0 if c.startswith("!") else (0.0, 0.0, 0.0)
                vs.append((float(v),) if c.startswith("!") else tuple(float(x) for x in _vec(v)))
            self.vals[c] = vs
            self.ms[c] = [self._slopes([v[i] for v in vs]) for i in range(len(vs[0]))]

    def _slopes(self, v):
        ts, n = self.ts, len(self.ts)
        if n == 1:
            return [0.0]
        if self.loop:
            T = [ts[-1] - self.loop] + ts + [ts[0] + self.loop]
            Vv = [v[-1]] + v + [v[0]]
        else:
            T, Vv = ts, v
        m = []
        rng = range(1, n + 1) if self.loop else range(n)
        for i in rng:
            k = i - 1 if self.loop else i
            if self.flags[k] == "hold" or (not self.loop and (i == 0 or i == n - 1)):
                m.append(0.0)
                continue
            h0, h1 = T[i] - T[i - 1], T[i + 1] - T[i]
            d0, d1 = (Vv[i] - Vv[i - 1]) / max(h0, 1e-6), (Vv[i + 1] - Vv[i]) / max(h1, 1e-6)
            if d0 * d1 <= 0.0:
                m.append(0.0)
            else:
                w1, w2 = 2 * h1 + h0, h1 + 2 * h0
                m.append((w1 + w2) / (w1 / d0 + w2 / d1))
        return m

    def _eval(self, c, t):
        ts, n = self.ts, len(self.ts)
        vs, ms = self.vals[c], self.ms[c]
        if self.loop:
            t = t % self.loop
            if t < ts[0]:
                t += self.loop
        elif t <= ts[0]:
            return vs[0]
        elif t >= ts[-1]:
            return vs[-1]
        i = n - 1
        for j in range(n - 1):
            if ts[j] <= t < ts[j + 1]:
                i = j
                break
        j = (i + 1) % n
        t0 = ts[i]
        t1 = ts[j] if j > i else ts[j] + self.loop
        h = t1 - t0
        s = (t - t0) / h
        h00, h10, h01, h11 = 2 * s ** 3 - 3 * s * s + 1, s ** 3 - 2 * s * s + s, -2 * s ** 3 + 3 * s * s, s ** 3 - s * s
        return tuple(h00 * a + h10 * h * ma + h01 * b + h11 * h * mb
                     for a, b, ma, mb in zip(vs[i], vs[j], [m[i] for m in ms], [m[j] for m in ms]))

    def at(self, t, offs=None):
        """pose at frame t; offs {bone name or prefix: frames late (+) / early (-)} shifts each channel in time."""
        out = {}
        for c in self.vals:
            off = 0.0
            if offs:
                bn = c.lstrip("!").rstrip("@%")
                for pre, o in offs.items():
                    if bn == pre or bn.startswith(pre):
                        off = o
            v = self._eval(c, t - off)
            out[c] = v[0] if c.startswith("!") else v
        return out

    __call__ = at


SUCCESSION = {"root": -1.0, "hips": -1.0, "spine": -0.5, "chest": 0.0, "neck": 0.6, "head": 1.2, "clav_": 0.4, "uarm_": 0.9,
              "farm_": 1.8, "hand_": 2.6, "ear_": 2.0}


def ease_seg(t, a, b, e="smooth"):
    """0 -> 1 over frames a..b with an EASE curve (clamped)."""
    return EASE[e](clamp((t - a) / max(b - a, 1e-6)))


def soft_ik_target(R, p, up, lo, end, target, soft=0.04):
    """pull an over-reaching target in along a soft curve so a 2-bone limb never snaps straight (no knee pop)."""
    S = R.fk(p)[up].translation
    h = R.heads
    L = (h[lo] - h[up]).length + (h[end] - h[lo]).length
    v = V(target) - S
    d = v.length
    lim = L * (1.0 - soft)
    if d <= lim:
        return V(target)
    ds = lim + L * soft * (1.0 - math.exp(-(d - lim) / (L * soft)))
    return S + v.normalized() * ds


def foot_ik(R, p, feet, pole_yaw=0.0, poles=None):
    """feet {side: (ankle_xyz, pitch_deg, yaw_deg)} armature space; +pitch = toe down. Soft two-bone IK, knees
    toward the body forward (pole_yaw) unless poles {side: vec} is given."""
    for s, (pos, pitch, yaw) in feet.items():
        up, lo, ft = f"thigh_{s}", f"shin_{s}", f"foot_{s}"
        tgt = soft_ik_target(R, p, up, lo, ft, pos)
        Rf = Matrix.Rotation(math.radians(yaw), 3, "Z") @ Matrix.Rotation(math.radians(pitch), 3, "Y")
        pole = poles[s] if poles and s in poles else Matrix.Rotation(math.radians(pole_yaw + yaw * 0.5), 3, "Z") @ V((1, 0, -0.15))
        R.ik2(p, up, lo, ft, tgt, pole, end_rot=Rf)
    return p


def ankle_on_toe(toe, pitch, yaw=0.0, ankle_rest=(0, 0, 0.09), toe_rest=(0.11, 0, 0.015)):
    """ankle position that keeps the toe ball at `toe` when the foot is pitched (heel-off / toe-pivot) and yawed."""
    off = V(toe_rest) - V(ankle_rest)
    return V(toe) - Matrix.Rotation(math.radians(yaw), 3, "Z") @ Matrix.Rotation(math.radians(pitch), 3, "Y") @ off


class Chain:
    """A simulated bone chain. bones: names root-first (bone i spans head_i -> head_{i+1}, the last one -> tip).
    k: per-particle shape stiffness toward the animated pose (1/s^2), grav: gravity scale, drag: air drag (1/s),
    damp: internal damping (1/s), r: collision radius."""

    def __init__(self, bones, tip, k=30.0, grav=1.0, drag=2.0, damp=2.0, r=0.025, floor=True, hang=0.5, collide=True, limit=None):
        self.bones = list(bones)
        self.tip = V(tip)
        n = len(self.bones)
        self.k = list(k) if isinstance(k, (list, tuple)) else [k] * n
        self.collide = collide
        self.limit = limit
        self.hang = list(hang) if isinstance(hang, (list, tuple)) else [hang] * n   # 0 = keep the animated shape, 1 = hang straight down
        self.grav, self.drag, self.damp, self.r, self.floor = grav, drag, damp, r, floor


def _chain_rest(R, ch):
    heads = [R.heads[b] for b in ch.bones]
    tails = heads[1:] + [ch.tip]
    return heads, tails


def cloth_pass(R, poses, chains, links=(), colliders=(), loop=False, wind=None, flutter=0.0, sub=4, warm=3, preroll=45,
               iters=3, floor_z=0.02, floor_fn=None, gravity=9.8):
    """Simulate chains over the sampled body poses (list, t = 0..n; for a loop poses[n] == poses[0]) and write the
    chain bones' rotations back into the poses. links: [((ci, j), (cj, j2), stiffness)] distance links between
    particles of different chains (cloak columns). colliders: [(bone, p0_rest, p1_rest, radius)] capsules carried by a
    bone. wind(t) -> armature-space air velocity (an in-place run = the air streaming back). flutter: small periodic
    lateral turbulence (m/s^2), whole cycles per loop so it stays seamless. floor_fn(t) -> floor height or None."""
    n = len(poses) - 1
    rests = [_chain_rest(R, ch) for ch in chains]
    lens = [[(tl - hd).length for hd, tl in zip(*rs)] for rs in rests]

    def targets(f):
        p = poses[f]
        Ms = R.fk(p)
        T = []
        for ch, (heads, tails) in zip(chains, rests):
            anc = Ms[ch.bones[0]].translation.copy()
            pts = [Ms[b] @ (tl - R.heads[b]) for b, tl in zip(ch.bones, tails)]
            T.append((anc, pts))
        caps = []
        for bn, a, b, r in colliders:
            caps.append((Ms[bn] @ (V(a) - R.heads[bn]), Ms[bn] @ (V(b) - R.heads[bn]), r))
        return T, caps, Ms

    TG = [targets(f) for f in range(n + 1)]
    if loop:
        seq = [f for _ in range(warm) for f in range(n)] + list(range(n + 1))
        rec0 = warm * n
    else:
        seq = [0] * preroll + list(range(n + 1))
        rec0 = preroll
    X = [[q.copy() for q in TG[seq[0]][0][c][1]] for c in range(len(chains))]
    Vl = [[V((0, 0, 0)) for _ in ch.bones] for ch in chains]
    dt = 1.0 / FPS / sub
    rec = []
    g = V((0, 0, -gravity))
    prev = seq[0]
    for si, f in enumerate(seq):
        A, B = TG[prev], TG[f]
        for s in range(sub):
            a = (s + 1) / sub
            tt = (prev + (f - prev) * a) if f >= prev else f - 1 + a
            wv = wind(tt) if wind else V((0, 0, 0))
            caps = [(c0.lerp(c1, a), d0.lerp(d1, a), r) for (c0, d0, r), (c1, d1, _) in zip(A[1], B[1])]
            fl = floor_fn(f) if floor_fn else floor_z
            P = []
            for c, ch in enumerate(chains):
                anc = A[0][c][0].lerp(B[0][c][0], a)
                tg = [q0.lerp(q1, a) for q0, q1 in zip(A[0][c][1], B[0][c][1])]
                row = []
                for j in range(len(ch.bones)):
                    x, v = X[c][j], Vl[c][j]
                    # angular shape spring: toward the parent particle + the animated segment direction bent toward
                    # gravity by hang (so cloth hangs from a leaning body instead of sticking out rigidly)
                    base = anc if j == 0 else X[c][j - 1]
                    dr = tg[j] - (anc if j == 0 else tg[j - 1])
                    dr = dr.normalized() if dr.length > 1e-6 else V((0, 0, -1))
                    dh = dr.lerp(V((0, 0, -1)), ch.hang[j])
                    dh = dh.normalized() if dh.length > 1e-6 else V((0, 0, -1))
                    tgt = base + dh * lens[c][j]
                    acc = g * ch.grav + (tgt - x) * ch.k[j] + (wv - v) * ch.drag
                    if flutter and n:
                        ph = TAU * (tt / n) * (2 if loop else 1) + c * 1.7 + j * 0.9
                        acc += V((0, math.sin(ph) * flutter, math.cos(ph * 1.5 + 0.4) * flutter * 0.5)) * (j + 1) / len(ch.bones)
                    v = v + acc * dt
                    v = v * max(0.0, 1.0 - ch.damp * dt)
                    row.append(x + v * dt)
                P.append((anc, row))
            for _ in range(iters):
                for c, ch in enumerate(chains):
                    anc, row = P[c]
                    tgc = [q0.lerp(q1, a) for q0, q1 in zip(A[0][c][1], B[0][c][1])]
                    for j in range(len(row)):
                        base = anc if j == 0 else row[j - 1]
                        d = row[j] - base
                        L = lens[c][j]
                        if d.length > 1e-6:
                            d = d.normalized()
                            if ch.limit:   # joint limit: bend at most ch.limit deg from the parent segment (root: the animated one)
                                ref = (row[j - 1] - (anc if j == 1 else row[j - 2])) if j > 0 else (tgc[0] - anc)
                                if ref.length > 1e-6 and d.angle(ref.normalized(), 0.0) > math.radians(ch.limit):
                                    ax = ref.cross(d)
                                    if ax.length > 1e-6:
                                        d = Quaternion(ax.normalized(), math.radians(ch.limit)) @ ref.normalized()
                            row[j] = base + d * L
                for (ci, j1), (cj, j2), st in links:
                    pa, pb = P[ci][1][j1], P[cj][1][j2]
                    rest = (B[0][ci][1][j1] - B[0][cj][1][j2]).length
                    d = pb - pa
                    if d.length > 1e-6:
                        corr = d * ((d.length - rest) / d.length * 0.5 * st)
                        P[ci][1][j1] = pa + corr
                        P[cj][1][j2] = pb - corr
                for c, ch in enumerate(chains):
                    row = P[c][1]
                    for j in range(len(row)):
                        q = row[j]
                        for c0, c1, r in (caps if ch.collide else ()):
                            ax = c1 - c0
                            u = clamp((q - c0).dot(ax) / max(ax.length_squared, 1e-9)) if ax.length_squared > 1e-9 else 0.0
                            cp = c0 + ax * u
                            dv = q - cp
                            rr = r + ch.r
                            if dv.length < rr:
                                q = cp + (dv.normalized() if dv.length > 1e-6 else V((-1, 0, 0))) * rr
                        if ch.floor and fl is not None and q.z < fl + ch.r:
                            q = V((q.x, q.y, fl + ch.r))
                        row[j] = q
            for c in range(len(chains)):
                for j in range(len(chains[c].bones)):
                    Vl[c][j] = (P[c][1][j] - X[c][j]) / dt
                    X[c][j] = P[c][1][j]
        prev = f
        if si >= rec0:
            rec.append([[q.copy() for q in X[c]] for c in range(len(chains))])
    if loop:   # seam correction: spread the residual cycle error linearly so frame n == frame 0
        for c in range(len(chains)):
            for j in range(len(chains[c].bones)):
                e = rec[n][c][j] - rec[0][c][j]
                for f in range(n + 1):
                    rec[f][c][j] = rec[f][c][j] - e * (f / n)
    out = []
    for f in range(n + 1):
        p = dict(poses[f])
        Ms = TG[f][2]
        for c, (ch, (heads, tails)) in enumerate(zip(chains, rests)):
            par = R.parent[ch.bones[0]]
            Rpar = Ms[par].to_3x3() if par else Matrix.Identity(3)
            base = TG[f][0][c][0]
            for j, b in enumerate(ch.bones):
                # joint-relative: the bone keeps its keyed local rotation on top of the SIMULATED parent, then bends
                Ran = Rpar @ (Ms[R.parent[b]].to_3x3().transposed() @ Ms[b].to_3x3()) if R.parent[b] else Ms[b].to_3x3()
                da = (Ran @ (tails[j] - heads[j])).normalized()
                d = rec[f][c][j] - base
                d = d.normalized() if d.length > 1e-6 else da
                Rw = da.rotation_difference(d).to_matrix() @ Ran
                loc = (Rpar.transposed() @ Rw).to_euler("XYZ")
                p[b] = tuple(math.degrees(x) for x in loc)
                Rpar = Rw
                base = base + d * lens[c][j]
        out.append(p)
    if loop:
        out[n] = dict(out[0])
    return out


def clip_v2(R, action, n, fn, loop=False, cloth=None, f0=1):
    """Sample fn(t) for t = 0..n, run cloth_pass(**cloth) over it, key one Action (linear per-frame keys, Cycles on
    loops). Returns (action, poses)."""
    poses = [fn(t) for t in range(n + 1)]
    if loop:
        poses[n] = dict(poses[0])
    if cloth:
        poses = cloth_pass(R, poses, loop=loop, **cloth)
    euler_compat(poses, loop)
    ad = R.arm.animation_data
    if ad and ad.action:
        ad.action = None
    for t, p in enumerate(poses):
        R.pose(f0 + t, p)
    act = R.arm.animation_data.action
    act.name = action
    for fc in tn.fcurves(R.arm):
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"
        if loop:
            fc.modifiers.new("CYCLES")
    return act, poses


def sheet_weights(cols, col_param, row_param):
    """Skin weights for a cloth sheet driven by a grid of chains. cols: [(param, [bone per row])] sorted by param;
    col_param(co) -> column parameter, row_param(co) -> s in [0, nrows] (0 = top bone head). Bilinear across columns,
    chain-style across rows (50/50 at each joint, full ownership mid-segment)."""
    def w(co):
        cp = col_param(co)
        ps = [c[0] for c in cols]
        if cp <= ps[0]:
            cw = {0: 1.0}
        elif cp >= ps[-1]:
            cw = {len(ps) - 1: 1.0}
        else:
            i = max(k for k in range(len(ps)) if ps[k] <= cp)
            u = (cp - ps[i]) / (ps[i + 1] - ps[i])
            cw = {i: 1 - u, i + 1: u}
        s = row_param(co)
        nr = len(cols[0][1])
        s = clamp(s, 0.0, nr - 1e-4)
        i = int(s)
        f = s - i
        if f < 0.5:
            rw = {max(i - 1, 0): 0.5 - f, i: 0.5 + f}
        else:
            rw = {i: 1.5 - f, min(i + 1, nr - 1): f - 0.5}
        out = {}
        for ci, a in cw.items():
            for ri, b in rw.items():
                bn = cols[ci][1][ri]
                out[bn] = out.get(bn, 0.0) + a * b
        return out
    return w


def gait_foot(t, N, t_contact, t_lift, D, swing, y=0.0, ankle_z=0.09, heel=(-0.045, 0.015), toe=(0.11, 0.015), roll=(3, -10.0),
              peel=(8, 28.0)):
    """In-place foot for one foot of a looping gait (the ground slides back under a static body).
    Stance t_contact -> t_lift: heel strikes at x = +D/2 and the foot slides back at the body speed to x = -D/2; it
    rolls heel -> flat over roll[0] frames from pitch roll[1] (toe up) and peels heel -> toe over peel[0] frames to
    pitch peel[1] (toe pivot), both pivoting on the ground so nothing slides. Swing t_lift -> t_contact: swing keys
    [(w 0..1, x, z, pitch)] for the ankle, the toe-off and heel-strike ends are added automatically.
    Returns (ankle Vector, pitch_deg)."""
    Ls = (t_lift - t_contact) % N
    u = (t - t_contact) % N
    v = D / Ls
    A0 = V((0.0, 0.0, ankle_z))
    Hr, Tr = V((heel[0], 0.0, heel[1])), V((toe[0], 0.0, toe[1]))

    def on_heel(xf, pitch):
        hp = V((xf, 0.0, 0.0)) + Hr
        return hp - Matrix.Rotation(math.radians(pitch), 3, "Y") @ (Hr - A0)

    def on_toe(xf, pitch):
        tp = V((xf, 0.0, 0.0)) + Tr
        return tp - Matrix.Rotation(math.radians(pitch), 3, "Y") @ (Tr - A0)

    if u <= Ls:
        xf = D / 2 - v * u
        if u < roll[0]:
            p = roll[1] * (1 - smooth(u / roll[0]))
            a = on_heel(xf, p)
        elif u > Ls - peel[0]:
            p = peel[1] * smooth((u - (Ls - peel[0])) / peel[0])
            a = on_toe(xf, p)
        else:
            p = 0.0
            a = V((xf, 0.0, ankle_z))
        return V((a.x, y, a.z)), p
    w = (u - Ls) / (N - Ls)
    a0 = on_toe(-D / 2, peel[1])
    a1 = on_heel(D / 2, roll[1])
    ks = [(0.0, {"f": (a0.x, a0.z, peel[1])})] + [(k[0], {"f": (k[1], k[2], k[3])}) for k in swing] + [(1.0, {"f": (a1.x, a1.z, roll[1])})]
    x, z, p = Keys([(k * 100.0, q) for k, q in ks])(w * 100.0)["f"]
    return V((x, y, z)), p




def euler_compat(poses, loop=False):
    """make every bone rotation channel continuous frame to frame (IK / cloth solve can return equivalent eulers that
    jump by 180 / 360 deg, which per-frame linear keys would spin through)."""
    for i in range(1, len(poses)):
        a, b = poses[i - 1], poses[i]
        for k, v in list(b.items()):
            if k.startswith("!") or k.endswith("@") or k.endswith("%") or k not in a:
                continue
            ref = Euler([x * D2R for x in _vec(a[k])])
            e = Euler([x * D2R for x in _vec(v)])
            e2 = Euler((e.x + math.pi, math.pi - e.y, e.z + math.pi))     # the same rotation, the other euler branch
            e.make_compatible(ref)
            e2.make_compatible(ref)
            dist = lambda q: sum((qq - rr) ** 2 for qq, rr in zip(q, ref))  # noqa: E731
            b[k] = tuple(math.degrees(x) for x in (e if dist(e) <= dist(e2) else e2))
    if loop and len(poses) > 1:
        poses[-1] = dict(poses[0])
    return poses
