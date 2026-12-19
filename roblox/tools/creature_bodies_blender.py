"""Blender side of creature_to_roblox.py: sculpts, rigs and animates Pantheon Online's companions (pets) and ambient
critters as skinned toon meshes (headless). The same pipeline as the mounts: it IMPORTS mount_bodies_blender.py as a
library (the Mount builder: metaball flesh with field-derived skin weights, tubes, wraps, feather slabs, ray-cast
placement, clip keying, export) and adds the small-creature helpers and recipes below. The mount tool is not changed.

    blender -b --factory-startup -P roblox/tools/creature_bodies_blender.py -- <job.json>

job.json (written by creature_to_roblox.py): {"work": dir, "ids": ["kitsune_kit", "goat", ...]}

Author space (as the mounts): x = the creature's side, f = FORWARD, z = up, feet at z 0, in DESIGN units -- each
recipe is modelled at a comfortable working size (2-4 units tall, so the metaball resolution and the helpers' small
offsets suit it); `Fit` = (axis, studs) then sets meta Scale so the exported model is the creature's real size in
studs (Pets.Size for companions). Exported like a mount: <work>/glb/<Name>.glb + <Name>.json with Swatches, Clips,
Sockets (design units; the converter scales them), Speeds, Kind ("Pet" | "Critter"), Pack.

Clips (30 fps; keyed loops end on their first pose):
  companions  Idle (a long loop with several beats: look-arounds, ear flicks, grooming...), Run (ground) or Fly
              (fliers), Act (one shot that starts and ends at rest: the companion's gesture -- pounce, dig, flare...);
  critters    Idle, Run (walk / hop / scuttle), Flee (bolt); fliers Idle (glide flutter) and Fly.
"""
import json
import math
import os
import random
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector, noise

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mount_bodies_blender as MB  # noqa: E402  (library use: its main() only runs as a script)

# extra protected face swatches (no decimation loss, no ink hull, lit flat) -- this process only
MB.FACE_SW |= {"iris", "mouth", "blush", "eye_glow", "pupil"}

Mount = MB.Mount
rx, ry, rz, S, lerp, smooth01 = MB.rx, MB.ry, MB.rz, MB.S, MB.lerp, MB.smooth01
FPS = MB.FPS


def V(*a):
    return Vector(a)


def rot(axis, a):
    return Matrix.Rotation(a, 3, Vector(axis).normalized())


def env(t, a, b, c, d):
    """0 before a, ramps to 1 by b, holds, back to 0 from c to d."""
    return smooth01(a, b, t) * (1.0 - smooth01(c, d, t))


def pulse(t, c, w):
    """a smooth bump centred on c, half-width w."""
    x = abs(t - c) / w
    return 0.0 if x >= 1 else 0.5 + 0.5 * math.cos(math.pi * x)


def pal(**kw):
    d = {"pupil": (0.04, 0.03, 0.05), "eye": (0.07, 0.05, 0.08)}
    d.update(kw)
    return MB.pal(**d)


class Creature(Mount):
    def __init__(self, cid, name, palette, kind, fit, pack):
        super().__init__(cid, name, palette)
        self.meta.update(Kind=kind, Pack=pack, Fit=list(fit))
        self.res = 0.055
        self.owner_proj = True
        self.thin_k = 3.0
        # critters (a few hundred triangles) are below what a re-meshed surface survives: the goat's horns and
        # hooves and a hare's bone melt away. They keep the metaball body; at game scale they are specks.
        if self.budget and self.budget < 1500:
            self.fuse = False


# ====================================================================== shared anatomy helpers
def limb(b, tag, hip, knee, ankle, toe, r_up, r_knee, r_low, paw, sw_up, sw_low, sw_paw, parent, thigh=None, toes=0,
         toe_sw=None):
    """a leg of three bones (tag_Up hip->knee, tag_Low knee->ankle, tag_Foot ankle->toe); flesh tapering down to a
    paw / hoof ellipsoid `paw` = (side, along, up) radii centred between ankle and toe on the ground."""
    hip, knee, ankle, toe = Vector(hip), Vector(knee), Vector(ankle), Vector(toe)
    b.bone(tag + "_Up", hip, knee, parent)
    b.bone(tag + "_Low", knee, ankle, tag + "_Up")
    b.bone(tag + "_Foot", ankle, toe, tag + "_Low")
    if thigh:
        b.ell(thigh[0], thigh[1], sw_up, tag + "_Up", d=thigh[2] if len(thigh) > 2 else None)
    b.seg(hip, knee, r_up, sw_up, tag + "_Up")
    b.ball(knee, r_knee, sw_low, tag + "_Low")
    b.seg(knee, ankle, r_low, sw_low, tag + "_Low")
    pc = Vector((lerp(ankle.x, toe.x, 0.55), lerp(ankle.y, toe.y, 0.55), paw[2] * 0.95))
    b.ell(pc, paw, sw_paw, tag + "_Foot", s=4.0)
    for k in range(toes):
        q = (k - (toes - 1) / 2) / max(toes - 1, 1)
        b.ball(pc + V(q * paw[0] * 1.1, paw[1] * 0.75, -paw[2] * 0.25), paw[0] * 0.38, toe_sw or sw_paw,
               tag + "_Foot", s=4.0)


def big_eye(b, centre, d, r, bone, sw="eye", hi=True, pupil=None, pupil_r=None, sink=0.45, hi_off=(0.35, 0.4)):
    """a toon eye: an ellipsoid lens (r = (width, depth, height)) seated on the surface where a ray from `centre`
    along d leaves it, facing the surface normal; optional pupil disc and a white highlight up-and-in."""
    hit, n = b.cast_out(Vector(centre), Vector(d))
    if hit is None:
        return None
    n = (n * 0.6 + Vector(d).normalized() * 0.4).normalized()
    c = hit - n * (r[1] * sink)
    b.sphere(c, r, sw, {"bone": bone}, seg=10, rings=6, d=n)
    front = c + n * (r[1] * 0.98)
    if pupil:
        pr = pupil_r or (r[0] * 0.5, r[1] * 0.25, r[2] * 0.55)
        b.sphere(front - n * pr[1] * 0.3, pr, pupil, {"bone": bone}, seg=8, rings=5, d=n)
    if hi:
        upv = Vector((0, 0, 1))
        sd = n.cross(upv)
        if sd.length < 1e-3:
            sd = Vector((1, 0, 0))
        sd.normalize()
        hp = front + upv * (r[2] * hi_off[1]) - sd * (r[0] * hi_off[0] * (1 if d[0] >= 0 else -1)) + n * r[1] * 0.12
        b.sphere(hp, max(r[0], r[2]) * 0.24, "eye_hi", {"bone": bone}, seg=6, rings=4)
    return hit, n


def ear(b, root, tip_dir, length, width, sw, sw_in, bone, sw_tip=None, flat=0.4, bend=0.0, inner=True):
    """a tall pointed ear: a flattened tapered tube with an inner-ear blade in front."""
    root = Vector(root)
    d = Vector(tip_dir).normalized()
    side = Vector((1 if d.x >= 0 else -1, 0, 0))
    pts = [root, root + d * length * 0.35, root + d * length * 0.72 + side * bend * length,
           root + d * length + side * bend * length * 1.4]
    swf = (lambda k: sw_tip if (sw_tip and k >= 2) else sw)
    b.tube(pts, [width, width * 0.85, width * 0.45, 0], swf, {"bone": bone}, sides=6, flat=flat, up=(0, 1, 0))
    if inner:
        off = Vector((0, width * flat * 0.75, 0))
        b.tube([p + off for p in pts[:3]] + [pts[3] + off * 0.6 - d * length * 0.12],
               [width * 0.62, width * 0.55, width * 0.25, 0], sw_in, {"bone": bone}, sides=5, flat=0.25, up=(0, 1, 0))
    return pts


def tuft(b, root, d, length, r0, sw, w, sides=4, flat=0.5, up=(0, 0, 1), curl=None):
    """a single tapered fur lock / feather tuft."""
    root, d = Vector(root), Vector(d).normalized()
    c = Vector(curl) if curl is not None else Vector((0, 0, 0))
    pts = [root, root + d * length * 0.45 + c * length * 0.1, root + d * length * 0.85 + c * length * 0.35,
           root + d * length + c * length * 0.6]
    b.tube(pts, [r0, r0 * 0.8, r0 * 0.4, 0], sw, w, sides=sides, flat=flat, up=up)


def wing_rig(b, root, span, parent, rise=0.45, sweep=0.2):
    """Wing<L|R>1..3 (as the mount wing rig, sized by span, rooted at (±root.x, root.f, root.z))."""
    k = span / 4.0
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        r0 = Vector((s * root[0], root[1], root[2]))
        e1 = r0 + Vector((s * span * 0.3, -sweep * k, rise * k))
        e2 = e1 + Vector((s * span * 0.32, -0.35 * k, 0.3 * k))
        e3 = e2 + Vector((s * span * 0.38, -0.6 * k, 0.05 * k))
        b.bone(f"Wing{side}1", r0, e1, parent)
        b.bone(f"Wing{side}2", e1, e2, f"Wing{side}1")
        b.bone(f"Wing{side}3", e2, e3, f"Wing{side}2")


def wing_feathers(b, span, main, alt, tip, cov, n_sec=5, n_pri=5, chord=1.0):
    MB.wing_feathers(b, {"p": "", "R": (lambda r: r * span / 4.0)}, main, alt, main, tip, span=4.0, sw_cov=cov,
                     n_sec=n_sec, n_pri=n_pri, chord=chord)


def flap(out, t, k, beat, glide, fold=0.0):
    """wing beat (the phoenix's): Wing*1 lifts / drops about the forward axis, *2 / *3 follow late."""
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        a = S(t, k, 0.0)
        out[f"Wing{side}1"] = (ry(-s * (glide + 0.75 * a) * beat) @ rz(s * (0.08 * a - fold)), None)
        out[f"Wing{side}2"] = (ry(-s * 0.38 * S(t, k, -0.12) * beat), None)
        out[f"Wing{side}3"] = (ry(-s * 0.32 * S(t, k, -0.22) * beat), None)


def gait(out, t, legs, kind="trot", amp=1.0, k=1, sw_f=0.6, sw_h=0.55, lift_f=1.0, lift_h=0.8):
    """legs = [(name, front, right)]: a phase-locked stride (walk / trot / bound / gallop)."""
    for name, front, right in legs:
        if kind == "gallop":
            ph = (0.5 if front else 0.0) + (0.12 if right else 0.0)
        elif kind == "bound":
            ph = (0.45 if front else 0.0) + (0.05 if right else 0.0)
        elif kind == "walk":
            ph = {(True, False): 0.0, (False, True): 0.25, (True, True): 0.5, (False, False): 0.75}[(front, right)]
        else:
            ph = 0.0 if front == right else 0.5
        swa, bend = MB.leg_swing(t, ph, sw_f if front else sw_h, lift_f if front else lift_h, k)
        out[name + "_Up"] = (rx(swa * amp), None)
        if front:
            out[name + "_Low"] = (rx(-bend * 1.2 * amp), None)
            out[name + "_Foot"] = (rx(bend * 0.5 * amp), None)
        else:
            out[name + "_Low"] = (rx(bend * 0.6 * amp - 0.05), None)
            out[name + "_Foot"] = (rx(-bend * 0.8 * amp), None)


def chain(out, names, rots):
    for n, r in zip(names, rots):
        out[n] = (r, None)


QUAD = [("FL", True, False), ("FR", True, True), ("HL", False, False), ("HR", False, True)]


# ====================================================================== companions
def r_kitsune(cid):
    b = Creature(cid, "KitsuneKit", pal(body=(0.92, 0.5, 0.22), body_dk=(0.78, 0.36, 0.14), cream=(0.98, 0.93, 0.85),
                                        sock=(0.24, 0.16, 0.16), ear_in=(0.98, 0.8, 0.7), nose=(0.14, 0.09, 0.1),
                                        rope=(0.86, 0.78, 0.55), paper=(0.97, 0.97, 0.95), bell=(0.94, 0.75, 0.32),
                                        glow_fox=(0.45, 0.8, 1.0), mark=(0.82, 0.2, 0.18)), "Pet", ("z", 1.8), "PetBodies")

    def paint(p, n, sw):
        if sw == "body" and n[2] > 0.55 and -0.9 < p[1] < 0.6:
            return "body_dk"                      # a darker saddle along the back
        return sw
    b.paint = paint
    hz = 1.12
    b.bone("Body", (0, -0.3, hz), (0, 0.3, hz))
    b.bone("Chest", (0, 0.3, hz + 0.02), (0, 0.8, hz + 0.1), "Body")
    b.bone("Hips", (0, -0.3, hz), (0, -0.8, hz), "Body")
    b.bone("Neck", (0, 0.8, hz + 0.25), (0, 1.0, hz + 0.7), "Chest")
    b.bone("Head", (0, 1.0, hz + 0.95), (0, 1.9, hz + 0.9), "Neck")
    # torso: a short cub barrel with a deep fluffy chest
    b.ell((0, -0.08, hz), (0.46, 0.8, 0.44), "body", "Body")
    b.ell((0, 0.05, hz - 0.22), (0.34, 0.62, 0.24), "cream", "Body")
    b.ell((0, 0.58, hz + 0.02), (0.47, 0.42, 0.48), "body", "Chest")
    b.ell((0, 0.82, hz - 0.08), (0.36, 0.3, 0.42), "cream", "Chest", s=3.5)
    b.ell((0, -0.62, hz + 0.05), (0.47, 0.45, 0.45), "body", "Hips")
    b.ell((0, 0.92, hz + 0.45), (0.33, 0.3, 0.42), "body", "Neck", d=(0, 0.45, 0.9))
    b.ell((0, 1.0, hz + 0.32), (0.27, 0.22, 0.3), "cream", "Neck")
    # a big cub head: round cranium, fluffy cheeks, a short pointed muzzle
    hc = V(0, 1.22, hz + 1.02)
    b.ell(hc, (0.56, 0.5, 0.48), "body", "Head")
    for s in (-1, 1):
        b.ell(hc + V(s * 0.36, 0.0, -0.2), (0.3, 0.3, 0.26), "cream", "Head", s=3.2)
    b.seg(hc + V(0, 0.3, -0.12), hc + V(0, 0.72, -0.2), 0.16, "cream", "Head")
    b.ell(hc + V(0, 0.68, -0.22), (0.15, 0.16, 0.12), "cream", "Head")
    b.ball(hc + V(0, 0.84, -0.16), 0.07, "nose", "Head", s=4.0)
    b.ell(hc + V(0, 0.18, 0.12), (0.4, 0.3, 0.3), "body", "Head")
    # legs: short, dark socks
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        x = s * 0.27
        limb(b, "F" + side, (x, 0.72, hz - 0.12), (x, 0.74, 0.5), (x, 0.76, 0.14), (x, 0.92, 0.02), 0.14, 0.1, 0.1,
             (0.12, 0.16, 0.08), "body", "sock", "sock", "Chest", toes=0)
        limb(b, "H" + side, (x, -0.66, hz - 0.05), (x, -0.82, 0.52), (x, -0.76, 0.14), (x, -0.6, 0.02), 0.15, 0.1,
             0.1, (0.12, 0.17, 0.08), "body", "sock", "sock", "Hips",
             thigh=((x * 1.05, -0.62, hz - 0.18), (0.22, 0.3, 0.34), (0, -0.2, 1)))
    # one huge brush of a tail sweeping back and up, the tip cream and lit with foxfire
    tp = [V(0, -0.95, hz + 0.2), V(0, -1.4, hz + 0.45), V(0, -1.75, hz + 0.9), V(0, -1.85, hz + 1.45),
          V(0, -1.62, hz + 1.85)]
    names = ["Tail1", "Tail2", "Tail3", "Tail4"]
    b.bone("Tail1", tp[0], tp[1], "Hips")
    b.bone("Tail2", tp[1], tp[2], "Tail1")
    b.bone("Tail3", tp[2], tp[3], "Tail2")
    b.bone("Tail4", tp[3], tp[4] + (tp[4] - tp[3]) * 0.4, "Tail3")
    radii = [0.16, 0.34, 0.44, 0.42, 0.3]
    for k in range(4):
        b.seg(tp[k], tp[k + 1], (radii[k] + radii[k + 1]) / 2, "cream" if k == 3 else "body", names[k])
    b.ball(tp[4] + (tp[4] - tp[3]) * 0.2, 0.26, "cream", "Tail4")
    b.body_tris = 2400
    b.build_body()
    # eyes: big and dark with a highlight
    for s in (-1, 1):
        big_eye(b, hc + V(0, 0.1, 0.04), (s * 0.62, 0.78, 0.12), (0.12, 0.08, 0.15), "Head", sw="eye",
                pupil=None)
    # tall ears, dark tipped, a red kumadori stroke under each eye
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        b.bone("Ear" + side, hc + V(s * 0.3, -0.02, 0.35), hc + V(s * 0.5, -0.08, 0.95), "Head")
        hit, n = b.cast_out(hc, V(s * 0.55, -0.05, 0.85))
        if hit is not None:
            ear(b, hit - n * 0.08, (s * 0.35, -0.08, 1.0), 0.62, 0.24, "body", "ear_in", "Ear" + side, sw_tip="sock",
                flat=0.42)
        hit, n = b.cast_out(hc + V(0, 0.2, -0.05), V(s * 0.7, 0.7, 0.05))
        if hit is not None:
            b.tube([hit + n * 0.01 + V(0, 0.02, 0), hit + n * 0.015 + V(s * 0.08, -0.1, -0.04)], [0.03, 0.0], "mark",
                   {"bone": "Head"}, sides=4, flat=0.4, up=n)
    # cheek and chest ruffs: tufts of the cream fur
    for s in (-1, 1):
        for k, (df, dz) in enumerate(((0.0, -0.15), (-0.08, -0.28), (0.06, -0.3))):
            hit, n = b.cast_out(hc + V(0, df, dz), V(s, 0.1, -0.15))
            if hit is not None:
                tuft(b, hit - n * 0.04, n + V(0, -0.5, -0.2), 0.28 - 0.04 * k, 0.09, "cream", {"bone": "Head"},
                     flat=0.45, up=(0, 0, 1))
    for k in range(5):
        a = (k - 2) / 2
        hit, n = b.cast_out(V(0, 0.65, hz - 0.05), V(a * 0.6, 1.0, -0.3))
        if hit is not None:
            tuft(b, hit - n * 0.04, n + V(0, 0.0, -0.9), 0.26, 0.1, "cream", {"field": ["Chest", "Neck"]}, flat=0.5,
                 up=(0, 1, 0))
    # tail fluff: locks along the brush
    for k in range(9):
        q = (k + 0.5) / 9
        i = min(int(q * 4), 3)
        c = lerp(tp[i], tp[i + 1], q * 4 - i)
        ang = k * 2.4
        d = V(math.cos(ang), -0.3, math.sin(ang))
        hit, n = b.cast_out(c, d)
        if hit is not None:
            tuft(b, hit - n * 0.06, n + (tp[min(i + 1, 4)] - tp[i]).normalized() * 0.6, 0.3, 0.12,
                 "cream" if q > 0.75 else "body", {"seg": names}, flat=0.5, up=(0, 0, 1))
    tip = tp[4] + (tp[4] - tp[3]) * 0.55
    b.socket("TailTip", tip, "Tail4")
    # a shimenawa collar with a paper shide and a little gold bell
    a, bb = V(0, 0.7, hz + 0.05), V(0, 1.05, hz + 0.75)
    b.wrap(a, bb, 0.4, 0.55, -180, 180, 2, 18, lambda u, v: 0.06, "rope", {"field": ["Neck", "Chest"]}, lift=0.015)
    hit, n = b.cast_out(lerp(a, bb, 0.45), V(0, 1, -0.4))
    if hit is not None:
        b.sphere(hit + n * 0.1, 0.1, "bell", {"field": ["Neck", "Chest"]}, seg=8, rings=5)
        b.socket("Bell", hit + n * 0.12, "Neck")
    b.make_objects()

    legs = QUAD
    tails = names

    def tail_idle(out, t, amp=1.0):
        sw = 0.18 * S(t, 3) + 0.25 * pulse(t, 0.35, 0.06) * S(t, 18)
        for i, n in enumerate(tails):
            out[n] = (rz(amp * (sw * (0.6 + 0.3 * i)) * (1 if i % 2 == 0 else 1.1)) @ rx(0.04 * S(t, 2, 0.1 * i)), None)

    def idle(t):
        out = {}
        br = S(t, 6)
        out["Body"] = (None, V(0, 0, 0.012 * br))
        out["Chest"] = (rx(0.01 * br), None)
        look = 0.5 * env(t, 0.08, 0.14, 0.26, 0.32) - 0.45 * env(t, 0.5, 0.56, 0.64, 0.7)
        tilt = 0.32 * env(t, 0.38, 0.42, 0.5, 0.54)
        sniff = env(t, 0.78, 0.83, 0.92, 0.97)
        out["Neck"] = (rx(-0.55 * sniff + 0.03 * br) @ rz(look * 0.4), None)
        out["Head"] = (rx(-0.25 * sniff + 0.06 * sniff * S(t, 40)) @ rz(look * 0.6) @ ry(tilt), None)
        flick_l = pulse(t, 0.2, 0.02) + pulse(t, 0.62, 0.02)
        flick_r = pulse(t, 0.23, 0.02) + pulse(t, 0.86, 0.02)
        out["EarL"] = (ry(0.45 * flick_l) @ rx(-0.15 * tilt), None)
        out["EarR"] = (ry(-0.45 * flick_r) @ rx(-0.15 * tilt), None)
        paw = env(t, 0.42, 0.46, 0.52, 0.56)
        out["FL_Up"] = (rx(0.55 * paw), None)
        out["FL_Low"] = (rx(-1.1 * paw), None)
        tail_idle(out, t)
        return out

    def run(t):
        out = {}
        bob = abs(S(t, 1, 0.1))
        out["Body"] = (rx(0.12 * S(t, 1, 0.3)), V(0, 0, 0.16 * bob - 0.04))
        out["Chest"] = (rx(0.08 * S(t, 1, 0.55)), None)
        out["Hips"] = (rx(-0.1 * S(t, 1, 0.05)), None)
        gait(out, t, legs, "bound", amp=1.15, sw_f=0.7, sw_h=0.65)
        out["Neck"] = (rx(-0.1 - 0.08 * S(t, 1, 0.6)), None)
        out["Head"] = (rx(0.12 + 0.08 * S(t, 1, 0.75)), None)
        out["EarL"] = (rx(-0.35), None)
        out["EarR"] = (rx(-0.35), None)
        for i, n in enumerate(tails):
            out[n] = (rx(-0.28 - 0.06 * i + 0.1 * S(t, 1, 0.2 + 0.1 * i)) @ rz(0.06 * S(t, 1, 0.15 * i)), None)
        return out

    def act(t):
        """pounce: crouch, spring up and forward, land on the front paws, tail high."""
        out = {}
        crouch = env(t, 0.0, 0.25, 0.3, 0.38)
        air = env(t, 0.3, 0.42, 0.55, 0.68)
        land = env(t, 0.6, 0.68, 0.8, 1.0)
        out["Body"] = (rx(0.35 * air - 0.25 * land), V(0, 0.5 * air, -0.22 * crouch + 0.55 * air - 0.12 * land))
        out["Hips"] = (rx(0.25 * crouch - 0.2 * air), None)
        for s in ("L", "R"):
            out["F" + s + "_Up"] = (rx(-0.3 * crouch + 0.9 * air - 0.2 * land), None)
            out["F" + s + "_Low"] = (rx(-0.9 * crouch - 0.4 * air), None)
            out["H" + s + "_Up"] = (rx(0.45 * crouch - 0.8 * air), None)
            out["H" + s + "_Low"] = (rx(0.3 * crouch + 0.5 * air), None)
            out["H" + s + "_Foot"] = (rx(-0.6 * crouch), None)
        out["Neck"] = (rx(-0.35 * crouch + 0.1 * air - 0.35 * land), None)
        out["Head"] = (rx(-0.15 * crouch - 0.2 * land) @ rz(0.1 * land * S(t, 6)), None)
        out["EarL"] = (rx(0.25 * crouch - 0.3 * air), None)
        out["EarR"] = (rx(0.25 * crouch - 0.3 * air), None)
        for i, n in enumerate(tails):
            out[n] = (rx(0.25 * crouch - 0.2 * air + 0.15 * land) @ rz((0.3 * crouch + 0.2 * land) * S(t, 5, 0.1 * i)),
                      None)
        return out
    b.clip("Idle", 240, idle)
    b.clip("Run", 14, run)
    b.clip("Act", 36, act)
    b.meta.update(Speeds={"Run": 9.0}, Blend=4.0, Fly=False)
    return b


def r_cat(cid):
    b = Creature(cid, "ShadowCat", pal(body=(0.15, 0.14, 0.2), sheen=(0.27, 0.25, 0.36), belly=(0.2, 0.18, 0.27),
                                       ear_in=(0.42, 0.33, 0.5), nose=(0.5, 0.36, 0.48), ribbon=(0.42, 0.3, 0.62),
                                       gold=(0.9, 0.72, 0.32), glow_eye=(0.74, 1.0, 0.45), glow_lamp=(0.74, 1.0, 0.45)),
                  "Pet", ("z", 1.5), "PetBodies")
    MB.FACE_SW.add("glow_eye")

    def paint(p, n, sw):
        if sw == "body" and n[2] > 0.5:
            q = noise.noise(Vector((p[0] * 1.2, p[1] * 3.2, 2.0)))
            return "sheen" if q > -0.15 else sw      # a violet sheen on the back, broken into soft stripes
        return sw
    b.paint = paint
    hz = 1.22
    b.bone("Body", (0, -0.3, hz), (0, 0.3, hz))
    b.bone("Chest", (0, 0.3, hz + 0.02), (0, 0.85, hz + 0.08), "Body")
    b.bone("Hips", (0, -0.3, hz), (0, -0.85, hz + 0.05), "Body")
    b.bone("Neck", (0, 0.85, hz + 0.2), (0, 1.05, hz + 0.6), "Chest")
    b.bone("Head", (0, 1.05, hz + 0.78), (0, 1.75, hz + 0.75), "Neck")
    b.ell((0, -0.05, hz), (0.38, 0.85, 0.36), "body", "Body")
    b.ell((0, 0.05, hz - 0.18), (0.28, 0.6, 0.2), "belly", "Body")
    b.ell((0, 0.6, hz + 0.02), (0.4, 0.42, 0.42), "body", "Chest")
    b.ell((0, -0.66, hz + 0.06), (0.42, 0.45, 0.42), "body", "Hips")
    b.ell((0, 0.95, hz + 0.38), (0.27, 0.27, 0.36), "body", "Neck", d=(0, 0.45, 0.9))
    hc = V(0, 1.2, hz + 0.82)
    b.ell(hc, (0.46, 0.42, 0.4), "body", "Head")
    for s in (-1, 1):
        b.ell(hc + V(s * 0.25, 0.12, -0.16), (0.24, 0.24, 0.2), "body", "Head", s=3.2)    # whisker pads / cheeks
    b.ell(hc + V(0, 0.36, -0.14), (0.18, 0.16, 0.13), "body", "Head")
    b.ball(hc + V(0, 0.48, -0.08), 0.045, "nose", "Head", s=4.0)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        x = s * 0.22
        limb(b, "F" + side, (x, 0.7, hz - 0.1), (x, 0.72, 0.55), (x, 0.74, 0.14), (x, 0.88, 0.02), 0.12, 0.08, 0.08,
             (0.1, 0.14, 0.07), "body", "body", "body", "Chest")
        limb(b, "H" + side, (x, -0.7, hz - 0.05), (x, -0.9, 0.6), (x, -0.82, 0.14), (x, -0.68, 0.02), 0.13, 0.09,
             0.08, (0.1, 0.15, 0.07), "body", "body", "body", "Hips",
             thigh=((x * 1.05, -0.66, hz - 0.2), (0.2, 0.28, 0.34), (0, -0.2, 1)))
    # a long tail: up from the rump, an S curve, the tip curled
    tp = [V(0, -1.0, hz + 0.18), V(0, -1.35, hz + 0.55), V(0, -1.5, hz + 1.05), V(0, -1.42, hz + 1.5),
          V(0, -1.18, hz + 1.72)]
    names = ["Tail1", "Tail2", "Tail3", "Tail4"]
    for k in range(4):
        b.bone(names[k], tp[k], tp[k + 1] if k < 3 else tp[4] + (tp[4] - tp[3]) * 0.3, names[k - 1] if k else "Hips")
        b.seg(tp[k], tp[k + 1], 0.1 - 0.012 * k, "body", names[k])
    b.body_tris = 2200
    b.build_body()
    for s in (-1, 1):
        big_eye(b, hc + V(0, 0.08, 0.06), (s * 0.6, 0.8, 0.12), (0.13, 0.07, 0.12), "Head", sw="glow_eye",
                pupil="pupil", pupil_r=(0.025, 0.03, 0.1), hi=True)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        b.bone("Ear" + side, hc + V(s * 0.25, 0.0, 0.3), hc + V(s * 0.42, -0.02, 0.72), "Head")
        hit, n = b.cast_out(hc, V(s * 0.6, 0.05, 0.8))
        if hit is not None:
            ear(b, hit - n * 0.06, (s * 0.38, 0.05, 1.0), 0.42, 0.24, "body", "ear_in", "Ear" + side, flat=0.38)
        # whiskers
        for k in range(2):
            hit, n = b.cast_out(hc + V(0, 0.3, -0.16 - 0.04 * k), V(s * 0.8, 0.5, -0.05))
            if hit is not None:
                b.tube([hit - n * 0.02, hit + V(s * 0.25, 0.04, 0.03 - 0.04 * k), hit + V(s * 0.45, 0.02, -0.02 - 0.06 * k)],
                       [0.014, 0.01, 0.0], "sheen", {"bone": "Head"}, sides=3)
    # chest ruff tufts
    for k in range(4):
        a = (k - 1.5) / 1.5
        hit, n = b.cast_out(V(0, 0.75, hz - 0.05), V(a * 0.5, 1.0, -0.4))
        if hit is not None:
            tuft(b, hit - n * 0.03, n + V(0, 0, -0.8), 0.2, 0.08, "belly", {"field": ["Chest", "Neck"]}, up=(0, 1, 0))
    # a violet ribbon collar with a green-glowing lantern bell
    a, bb = V(0, 0.8, hz + 0.05), V(0, 1.1, hz + 0.6)
    b.wrap(a, bb, 0.42, 0.56, -180, 180, 2, 18, lambda u, v: 0.05, "ribbon", {"field": ["Neck", "Chest"]}, lift=0.015)
    hit, n = b.cast_out(lerp(a, bb, 0.46), V(0, 1, -0.4))
    if hit is not None:
        c = hit + n * 0.1
        b.tube([c + V(0, 0, 0.08), c + V(0, 0, -0.1)], [0.08, 0.08], "gold", {"field": ["Neck", "Chest"]}, sides=6)
        b.sphere(c + V(0, 0, -0.01), (0.07, 0.07, 0.07), "glow_lamp", {"field": ["Neck", "Chest"]}, seg=6, rings=4)
        b.socket("Bell", c, "Neck")
    b.make_objects()

    def tail_wave(out, t, k, amp, base=0.0):
        for i, n in enumerate(names):
            out[n] = (rz(amp * S(t, k, -0.12 * i)) @ rx(base + 0.05 * S(t, k, 0.2 - 0.1 * i)), None)

    def idle(t):
        out = {}
        br = S(t, 6)
        out["Body"] = (None, V(0, 0, 0.01 * br))
        look = -0.55 * env(t, 0.1, 0.16, 0.3, 0.36) + 0.4 * env(t, 0.66, 0.7, 0.76, 0.8)
        groom = env(t, 0.44, 0.5, 0.6, 0.64)
        out["Neck"] = (rz(look * 0.4) @ rx(-0.4 * groom), None)
        out["Head"] = (rz(look * 0.6) @ rx(-0.2 * groom + 0.12 * groom * S(t, 30)) @ ry(0.2 * groom), None)
        out["FR_Up"] = (rx(0.9 * groom) @ ry(0.2 * groom), None)
        out["FR_Low"] = (rx(-1.5 * groom), None)
        out["EarL"] = (ry(0.5 * pulse(t, 0.24, 0.02) + 0.4 * pulse(t, 0.9, 0.02)), None)
        out["EarR"] = (ry(-0.5 * pulse(t, 0.4, 0.02)), None)
        tail_wave(out, t, 4, 0.22 + 0.1 * pulse(t, 0.7, 0.1))
        return out

    def run(t):
        out = {}
        out["Body"] = (rx(0.1 * S(t, 1, 0.3)), V(0, 0, 0.12 * abs(S(t, 1, 0.1)) - 0.04))
        out["Chest"] = (rx(0.1 * S(t, 1, 0.55)), None)
        out["Hips"] = (rx(-0.12 * S(t, 1, 0.05)), None)
        gait(out, t, QUAD, "gallop", amp=1.15, sw_f=0.7, sw_h=0.7)
        out["Neck"] = (rx(-0.15), None)
        out["Head"] = (rx(0.15 + 0.06 * S(t, 1, 0.7)), None)
        out["EarL"] = (rx(-0.3), None)
        out["EarR"] = (rx(-0.3), None)
        for i, n in enumerate(names):
            out[n] = (rx(-0.5 + 0.12 * i * 0.5 + 0.12 * S(t, 1, 0.2 + 0.1 * i)), None)
        return out

    def act(t):
        """the big stretch: front paws reach out and down, rump up, tail straight up, then a shake back to stand."""
        out = {}
        e = env(t, 0.05, 0.3, 0.62, 0.85)
        out["Body"] = (rx(-0.32 * e), V(0, 0.08 * e, -0.12 * e))
        out["Hips"] = (rx(0.1 * e), None)
        for s in ("L", "R"):
            out["F" + s + "_Up"] = (rx(1.05 * e), None)
            out["F" + s + "_Low"] = (rx(-0.15 * e), None)
            out["F" + s + "_Foot"] = (rx(-0.4 * e), None)
            out["H" + s + "_Up"] = (rx(-0.1 * e), None)
        out["Neck"] = (rx(0.2 * e), None)
        out["Head"] = (rx(0.35 * e) @ ry(0.15 * pulse(t, 0.9, 0.05) * S(t, 12)), None)
        for i, n in enumerate(names):
            out[n] = (rx(0.4 * e * (1 if i == 0 else 0.2)) @ rz(0.1 * S(t, 2, 0.1 * i)), None)
        return out
    b.clip("Idle", 240, idle)
    b.clip("Run", 16, run)
    b.clip("Act", 54, act)
    b.meta.update(Speeds={"Run": 10.0}, Blend=4.0, Fly=False)
    return b


def r_scarab_pet(cid):
    return scarab(cid, "DawnScarab", pet=True)


def r_scarab_critter(cid):
    return scarab(cid, "Scarab", pet=False)


def scarab(cid, name, pet):
    if pet:
        p = pal(shell=(0.16, 0.43, 0.67), shell_hi=(0.3, 0.6, 0.86), under=(0.1, 0.12, 0.2), gold=(0.94, 0.77, 0.36),
                gold_dk=(0.72, 0.52, 0.22), glow_eye=(1.0, 0.84, 0.47), glow_sun=(1.0, 0.86, 0.5))
        b = Creature(cid, name, p, "Pet", ("z", 1.3), "PetBodies")
    else:
        p = pal(shell=(0.12, 0.2, 0.36), shell_hi=(0.2, 0.36, 0.52), under=(0.07, 0.08, 0.11), gold=(0.42, 0.55, 0.4),
                gold_dk=(0.3, 0.36, 0.3), eye=(0.05, 0.05, 0.06))
        b = Creature(cid, name, p, "Critter", ("y", 0.8), "CritterBodies")

    def paint(p_, n, sw):
        if sw == "shell" and abs(p_[0]) < 0.06 and n[2] > 0.6 and p_[1] < 0.35:
            return "gold" if pet else "under"                   # the seam between the wing cases
        return sw
    b.paint = paint
    z = 0.8
    b.bone("Body", (0, -0.4, z), (0, 0.35, z))
    b.bone("Thorax", (0, 0.4, z), (0, 1.0, z + 0.05), "Body")
    b.bone("Head", (0, 1.05, z - 0.05), (0, 1.6, z - 0.05), "Thorax")
    b.ell((0, -0.35, z - 0.18), (0.82, 1.08, 0.38), "under", "Body")
    for s in (-1, 1):
        b.ell((s * 0.42, -0.32, z + 0.12), (0.5, 1.12, 0.6), "shell", "Body", s=4.0)
    b.ell((0, 0.72, z + 0.06), (0.74, 0.42, 0.45), "shell", "Thorax", s=3.5)
    b.ell((0, 0.7, z - 0.2), (0.55, 0.36, 0.3), "under", "Thorax")
    b.ell((0, 1.18, z - 0.12), (0.44, 0.32, 0.3), "under", "Head")
    b.ell((0, 1.42, z - 0.12), (0.5, 0.24, 0.09), "gold", "Head", s=5.0)
    for t_ in (-2, -1, 0, 1, 2):
        b.ball((t_ * 0.16, 1.62, z - 0.12), 0.06, "gold", "Head", s=5.0)
    legs = [(0.85, 1), (0.35, 2), (-0.3, 3)]
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        for f, i in legs:
            n = f"Leg{side}{i}"
            hip = V(s * 0.5, f, z - 0.25)
            knee = V(s * 1.0, f + (0.25 if i == 1 else (-0.2 if i == 3 else 0.02)), z + 0.05)
            foot = V(s * 1.3, f + (0.5 if i == 1 else (-0.5 if i == 3 else 0.06)), 0.03)
            b.bone(n + "_Up", hip, knee, "Thorax" if i == 1 else "Body")
            b.bone(n + "_Low", knee, foot, n + "_Up")
            b.taper([hip, lerp(hip, knee, 0.5), knee], [0.13, 0.16, 0.12], "under", n + "_Up", s=4.0)
            b.ball(knee, 0.1, "under", n + "_Low", s=4.0)
            b.taper([knee, lerp(knee, foot, 0.6), foot + V(0, 0, 0.08)], [0.11, 0.09, 0.06], "under", n + "_Low", s=4.0)
            if pet:
                b.ball(foot + V(0, 0, 0.06), 0.08, "gold", n + "_Low", s=5.0)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        b.bone("Ant" + side, (s * 0.22, 1.35, z), (s * 0.42, 1.7, z + 0.45), "Head")
    b.body_tris = 1500 if pet else 700
    b.build_body()
    hc = V(0, 1.16, z - 0.08)
    for s in (-1, 1):
        if pet:
            big_eye(b, hc, (s * 1.0, 0.55, 0.25), (0.11, 0.07, 0.13), "Head", sw="glow_eye", pupil="pupil",
                    pupil_r=(0.05, 0.03, 0.06), hi=True)
        else:
            big_eye(b, hc, (s * 1.0, 0.55, 0.2), (0.08, 0.05, 0.08), "Head", sw="eye", hi=False)
    # clubbed (lamellate) antennae
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        base = V(s * 0.22, 1.35, z)
        pts = [base, base + V(s * 0.1, 0.18, 0.22), base + V(s * 0.2, 0.33, 0.42)]
        b.tube(pts, [0.035, 0.03, 0.025], "under", {"bone": "Ant" + side}, sides=4)
        for k in range(3):
            b.sphere(pts[-1] + V(s * 0.04 * k, 0.03 * k, 0.04 * k), (0.08, 0.05, 0.035),
                     "gold" if pet else "under", {"bone": "Ant" + side}, seg=6, rings=4)
    if pet:
        # the dawn sun-disc, raised over the wing cases on a gold stand, its face tipped to the sky
        b.bone("Sun", (0, -0.25, z + 1.05), (0, -0.25, z + 1.4), "Body")
        nrm = V(0, -0.22, 1.0).normalized()
        c = V(0, -0.25, z + 1.12)
        for s in (-1, 1):
            r0 = V(s * 0.2, -0.05, z + 0.5)
            b.tube([r0, r0 + V(s * 0.06, -0.08, 0.3), c + V(s * 0.3, 0.05, -0.05)], [0.05, 0.045, 0.04], "gold",
                   {"bone": "Body"}, sides=5)
        MB.disc(b, c, nrm, 0.5, "gold", {"bone": "Sun"}, sides=16, thick=0.07, rays=10, ray_len=0.24, sw_ray="gold_dk",
                up=(0, 1, 0))
        MB.disc(b, c + nrm * 0.04, nrm, 0.3, "glow_sun", {"bone": "Sun"}, sides=12, thick=0.05, up=(0, 1, 0))
        b.socket("Sun", c + nrm * 0.1, "Sun")
    b.make_objects()
    sun_axis = V(0, -0.22, 1.0)

    def tri(side, i):
        return 0.0 if ((i % 2 == 1) == (side == "L")) else 0.5

    def scuttle(t, k, amp, bob):
        out = {"Body": (rx(0.02 * S(t, 2 * k)), V(0, 0, bob * abs(S(t, 2 * k)))),
               "Head": (rz(0.05 * S(t, k)), None)}
        for side in "LR":
            sgn = -1 if side == "L" else 1
            for i in (1, 2, 3):
                a = 2 * math.pi * (t * k + tri(side, i))
                swing = 0.45 * amp * math.sin(a)
                lift = max(0.0, math.cos(a)) * 0.45 * amp
                out[f"Leg{side}{i}_Up"] = (rz(-sgn * swing) @ ry(-sgn * lift), None)
                out[f"Leg{side}{i}_Low"] = (ry(sgn * lift * 0.6), None)
            out["Ant" + side] = (rx(-0.3) @ rz(sgn * 0.08 * S(t, 2 * k)), None)
        if pet:
            out["Sun"] = (rot(sun_axis, 2 * math.pi * t), None)
        return out

    def idle(t):
        out = {"Body": (None, V(0, 0, 0.012 * S(t, 4))),
               "Head": (rz(0.25 * env(t, 0.1, 0.16, 0.3, 0.36) - 0.2 * env(t, 0.7, 0.75, 0.85, 0.9)), None)}
        groom = env(t, 0.45, 0.5, 0.6, 0.65)
        for side in "LR":
            sgn = -1 if side == "L" else 1
            tw = pulse(t, 0.2 if side == "L" else 0.24, 0.015) + pulse(t, 0.8, 0.02)
            out["Ant" + side] = (rx(0.12 * S(t, 2, 0.1 * sgn) - 0.4 * groom + 0.4 * tw) @ rz(sgn * 0.15 * tw), None)
            # the front legs rise and comb the antennae
            out[f"Leg{side}1_Up"] = (ry(-sgn * 0.7 * groom) @ rz(sgn * (0.35 * groom + 0.12 * groom * S(t, 12))), None)
            out[f"Leg{side}1_Low"] = (ry(sgn * 0.5 * groom), None)
        if pet:
            out["Sun"] = (rot(sun_axis, 2 * math.pi * t), None)
        return out

    def act(t):
        """rears up on the hind legs and lifts the sun to the sky, rays spinning, then drops back."""
        e = env(t, 0.05, 0.3, 0.7, 0.92)
        out = {"Body": (rx(0.55 * e), V(0, -0.15 * e, 0.12 * e)), "Head": (rx(-0.2 * e), None)}
        for side in "LR":
            sgn = -1 if side == "L" else 1
            out[f"Leg{side}1_Up"] = (ry(-sgn * 0.9 * e) @ rz(sgn * 0.3 * e * S(t, 4)), None)
            out[f"Leg{side}2_Up"] = (ry(-sgn * 0.4 * e), None)
            out[f"Leg{side}3_Up"] = (rz(sgn * 0.25 * e) @ ry(sgn * 0.3 * e), None)
            out["Ant" + side] = (rx(0.4 * e), None)
        if pet:
            out["Sun"] = (rot(sun_axis, 2 * math.pi * (3 * smooth01(0.1, 0.9, t))) @ rx(-0.3 * e), V(0, 0, 0.25 * e))
        return out

    b.clip("Idle", 180, idle)
    if pet:
        b.clip("Run", 16, lambda t: scuttle(t, 1, 1.0, 0.04))
        b.clip("Act", 48, act)
        b.meta.update(Speeds={"Run": 7.0}, Blend=3.0, Fly=False)
    else:
        b.clip("Run", 16, lambda t: scuttle(t, 1, 0.9, 0.03))
        b.clip("Flee", 10, lambda t: scuttle(t, 1, 1.15, 0.05))
        b.meta.update(Speeds={"Run": 3.5, "Flee": 6.0}, Blend=1.0, Fly=False)
    return b


def r_owl(cid):
    b = Creature(cid, "AthenaOwl", pal(body=(0.58, 0.53, 0.47), body_dk=(0.42, 0.37, 0.32), belly=(0.9, 0.86, 0.79),
                                       disc=(0.93, 0.9, 0.84), spot=(0.93, 0.9, 0.84), streak=(0.5, 0.42, 0.36),
                                       beak=(0.9, 0.74, 0.36), talon=(0.25, 0.22, 0.22), wing=(0.56, 0.5, 0.44),
                                       wing_sec=(0.66, 0.6, 0.53), wing_tip=(0.36, 0.31, 0.27), eye_glow=(0.82, 0.92, 1.0),
                                       iris=(0.82, 0.92, 1.0)), "Pet", ("z", 1.6), "PetBodies")

    def paint(p, n, sw):
        if sw == "body" and n[1] < -0.45 and n[2] > -0.2:
            return "body_dk"                      # the back a shade darker than the front
        return sw
    b.paint = paint
    z = 1.55
    b.bone("Body", (0, -0.1, z - 0.4), (0, -0.05, z + 0.3))
    b.bone("Head", (0, 0.0, z + 0.55), (0, 0.6, z + 0.55), "Body")
    b.bone("Tail", (0, -0.55, z - 0.45), (0, -1.1, z - 0.7), "Body")
    b.ell((0, 0, z), (0.78, 0.72, 0.85), "body", "Body")
    b.ell((0, 0.28, z - 0.18), (0.6, 0.5, 0.68), "belly", "Body")
    hc = V(0, 0.08, z + 0.7)
    b.ell(hc, (0.78, 0.66, 0.6), "body", "Head")
    for s in (-1, 1):
        b.ell(hc + V(s * 0.3, 0.44, -0.04), (0.33, 0.16, 0.36), "disc", "Head", s=4.0)   # the facial discs
    b.ell(hc + V(0, 0.48, 0.22), (0.5, 0.12, 0.12), "body_dk", "Head", s=4.5)            # the brow
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        lb = "Leg" + side
        b.bone(lb, (s * 0.28, 0.12, z - 0.55), (s * 0.28, 0.2, z - 1.15), "Body")
        b.seg((s * 0.28, 0.12, z - 0.6), (s * 0.28, 0.18, z - 1.05), 0.13, "belly", lb)
    wing_rig(b, (0.62, -0.05, z + 0.3), 2.4, "Body", rise=0.3)
    b.body_tris = 1800
    b.build_body()
    for s in (-1, 1):
        big_eye(b, hc + V(s * 0.3, 0.2, 0.0), (s * 0.18, 1.0, 0.04), (0.2, 0.1, 0.2), "Head", sw="iris",
                pupil="pupil", pupil_r=(0.1, 0.04, 0.1), hi=True, sink=0.55)
    bk = hc + V(0, 0.52, -0.08)
    b.tube([bk, bk + V(0, 0.12, -0.04), bk + V(0, 0.15, -0.16), bk + V(0, 0.1, -0.26)], [0.08, 0.06, 0.03, 0],
           "beak", {"bone": "Head"}, sides=5, flat=0.8, up=(1, 0, 0))
    for s in (-1, 1):
        hit, n = b.cast_out(hc, V(s * 0.75, 0.15, 0.7))
        if hit is not None:
            for k in range(3):
                tuft(b, hit - n * 0.05 + V(0, -0.05 * k, -0.03 * k), V(s * 0.45, -0.1 - 0.1 * k, 1.0), 0.34 - 0.06 * k,
                     0.07, "body_dk", {"bone": "Head"}, flat=0.45, up=(0, 1, 0))
    # tail fan
    for k in range(5):
        a = (k - 2) / 2
        r0 = V(a * 0.1, -0.5, z - 0.4)
        b.feather(r0, V(a * 0.35, -0.85, -0.45), 0.55, 0.22, V(0, -0.3, 1), "wing_tip" if k % 2 else "wing",
                  {"bone": "Tail"}, bend=0.05)
    # feathered legs and talons
    for s in (-1, 1):
        lb = "Leg" + ("L" if s < 0 else "R")
        foot = V(s * 0.28, 0.24, z - 1.12)
        for t_ in (-1, 0, 1):
            b.tube([foot, foot + V(t_ * 0.08, 0.14, -0.03), foot + V(t_ * 0.1, 0.2, -0.12)], [0.04, 0.03, 0], "talon",
                   {"bone": lb}, sides=4)
    # belly fluff locks
    for k in range(6):
        a = (k - 2.5) / 2.5
        hit, n = b.cast_out(V(0, 0.1, z - 0.35), V(a * 0.6, 0.8, -0.5))
        if hit is not None:
            tuft(b, hit - n * 0.04, n + V(0, 0, -0.8), 0.2, 0.08, "belly", {"bone": "Body"}, up=(0, 1, 0))
    wing_feathers(b, 2.4, "wing", "wing_sec", "wing_tip", "body", n_sec=5, n_pri=5, chord=1.7)
    b.socket("Eyes", hc + V(0, 0.6, 0.05), "Head")
    b.make_objects()

    def common(out, t, k, bob, pitch, beat, glide):
        lift = -S(t, k, 0.25)
        out["Body"] = (rx(pitch + 0.03 * lift), V(0, 0, bob * lift))
        out["Tail"] = (rx(0.1 * S(t, k, -0.2) - pitch * 0.5), None)
        out["LegL"] = (rx(-0.1 - pitch * 0.8), None)
        out["LegR"] = (rx(-0.1 - pitch * 0.8), None)
        flap(out, t, k, beat, glide)

    def idle(t):
        out = {}
        common(out, t, 8, 0.08, 0.0, 0.85, 0.15)
        swivel = 0.9 * env(t, 0.12, 0.2, 0.32, 0.4) - 1.1 * env(t, 0.55, 0.62, 0.72, 0.78)
        tilt = 0.4 * env(t, 0.84, 0.87, 0.93, 0.96)
        out["Head"] = (rz(swivel) @ ry(tilt), None)
        return out

    def fly(t):
        out = {}
        common(out, t, 1, 0.12, -0.35, 1.0, 0.05)
        out["Head"] = (rx(0.3), None)
        out["LegL"] = (rx(-0.9), None)
        out["LegR"] = (rx(-0.9), None)
        return out

    def act(t):
        """the sense: the head swivels right round, the wings flare and hold, a hoot (a puff of the chest)."""
        out = {}
        e = env(t, 0.05, 0.2, 0.75, 0.95)
        common(out, t, 4, 0.08, 0.0, 0.85 * (1 - e), 0.15 * (1 - e))
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            out[f"Wing{side}1"] = (ry(-s * (0.15 + 0.6 * S(t, 4)) * 0.85 * (1 - e) - s * (-0.1) * e) @ rz(s * 0.3 * e),
                                   None)
        sw = 2.4 * env(t, 0.15, 0.35, 0.5, 0.75)
        out["Head"] = (rz(sw) @ rx(0.1 * pulse(t, 0.6, 0.05)), None)
        out["Body"] = (rx(-0.15 * pulse(t, 0.62, 0.06)), V(0, 0, 0.1 * e))
        return out
    b.clip("Idle", 192, idle)
    b.clip("Fly", 32, fly)
    b.clip("Act", 60, act)
    b.meta.update(Speeds={"Fly": 14.0}, Blend=4.0, Fly=True)
    return b


def r_gryphon(cid):
    b = Creature(cid, "GryphonChick", pal(body=(0.9, 0.77, 0.52), fluff=(0.97, 0.95, 0.9), fluff_dk=(0.86, 0.82, 0.74),
                                          beak=(0.86, 0.56, 0.22), talon=(0.28, 0.2, 0.16), tuft=(0.72, 0.44, 0.2),
                                          wing=(0.9, 0.79, 0.58), wing_sec=(0.97, 0.94, 0.88), wing_tip=(0.82, 0.5, 0.22),
                                          paw=(0.8, 0.66, 0.44)), "Pet", ("z", 1.8), "PetBodies")
    hz = 1.35
    b.bone("Body", (0, -0.3, hz), (0, 0.3, hz))
    b.bone("Chest", (0, 0.3, hz + 0.05), (0, 0.75, hz + 0.2), "Body")
    b.bone("Hips", (0, -0.3, hz), (0, -0.8, hz - 0.05), "Body")
    b.bone("Head", (0, 0.75, hz + 0.55), (0, 1.4, hz + 0.55), "Chest")
    b.ell((0, -0.1, hz), (0.5, 0.75, 0.48), "body", "Body")
    b.ell((0, 0.5, hz + 0.08), (0.62, 0.55, 0.62), "fluff", "Chest")
    b.ell((0, -0.62, hz - 0.02), (0.5, 0.48, 0.46), "body", "Hips")
    hc = V(0, 0.82, hz + 0.75)
    b.ell(hc, (0.55, 0.52, 0.52), "fluff", "Head")
    b.ell(hc + V(0, -0.1, 0.25), (0.42, 0.35, 0.28), "fluff_dk", "Head")
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        x = s * 0.26
        # eagle forelegs (scaly, taloned), lion hind legs (padded paws)
        limb(b, "F" + side, (x, 0.55, hz - 0.3), (x, 0.62, 0.62), (x, 0.64, 0.18), (x, 0.8, 0.02), 0.13, 0.08, 0.07,
             (0.1, 0.12, 0.06), "fluff", "beak", "beak", "Chest")
        limb(b, "H" + side, (x, -0.6, hz - 0.1), (x, -0.8, 0.62), (x, -0.72, 0.15), (x, -0.58, 0.02), 0.15, 0.1, 0.09,
             (0.12, 0.16, 0.08), "body", "body", "paw", "Hips",
             thigh=((x * 1.05, -0.58, hz - 0.2), (0.22, 0.32, 0.36), (0, -0.2, 1)), toes=3)
    tp = [V(0, -1.0, hz + 0.05), V(0, -1.4, hz - 0.25), V(0, -1.8, hz - 0.3), V(0, -2.1, hz - 0.1)]
    tn = ["Tail1", "Tail2", "Tail3"]
    for k in range(3):
        b.bone(tn[k], tp[k], tp[k + 1], tn[k - 1] if k else "Hips")
        b.seg(tp[k], tp[k + 1], 0.07, "body", tn[k])
    b.ell(tp[3] + V(0, -0.1, 0.08), (0.17, 0.26, 0.17), "tuft", "Tail3", d=(0, -0.8, 0.6))
    wing_rig(b, (0.45, 0.35, hz + 0.45), 1.9, "Chest", rise=0.5)
    b.body_tris = 2000
    b.build_body()
    for s in (-1, 1):
        big_eye(b, hc + V(0, 0.05, 0.05), (s * 0.7, 0.72, 0.1), (0.13, 0.08, 0.16), "Head", sw="eye")
    # hooked beak
    bk = hc + V(0, 0.42, -0.02)
    b.tube([bk, bk + V(0, 0.22, 0.0), bk + V(0, 0.34, -0.1), bk + V(0, 0.32, -0.24)], [0.15, 0.1, 0.05, 0], "beak",
           {"bone": "Head"}, sides=6, flat=0.8, up=(1, 0, 0))
    b.tube([bk + V(0, 0.0, -0.08), bk + V(0, 0.17, -0.11), bk + V(0, 0.22, -0.14)], [0.1, 0.06, 0], "beak",
           {"bone": "Head"}, sides=5, flat=0.6, up=(1, 0, 0))
    # a downy crest and cheek fluff
    for k in range(5):
        a = (k - 2) / 2
        tuft(b, hc + V(a * 0.15, 0.1 - abs(a) * 0.1, 0.42), V(a * 0.4, -0.6, 1.0), 0.42 - abs(a) * 0.12, 0.08,
             "tuft" if k % 2 == 0 else "fluff_dk", {"bone": "Head"}, flat=0.5, up=(0, 1, 0), curl=(0, -1, 0))
    for s in (-1, 1):
        for k in range(3):
            hit, n = b.cast_out(hc + V(0, 0.05 - 0.1 * k, -0.15), V(s, -0.1, -0.3))
            if hit is not None:
                tuft(b, hit - n * 0.04, n + V(0, -0.4, -0.3), 0.25, 0.08, "fluff", {"bone": "Head"}, flat=0.5)
    # a ruff of chick down on the chest
    for k in range(7):
        a = (k - 3) / 3
        hit, n = b.cast_out(V(0, 0.5, hz + 0.05), V(a * 0.8, 1.0, -0.2 - 0.3 * abs(a)))
        if hit is not None:
            tuft(b, hit - n * 0.05, n + V(0, 0, -0.6), 0.28, 0.1, "fluff", {"field": ["Chest"]}, up=(0, 1, 0))
    # forefoot talons
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        foot = V(s * 0.26, 0.78, 0.06)
        for t_ in (-1, 0, 1):
            b.tube([foot, foot + V(t_ * 0.07, 0.13, -0.01), foot + V(t_ * 0.09, 0.2, -0.06)], [0.035, 0.03, 0], "talon",
                   {"bone": "F" + side + "_Foot"}, sides=4)
    wing_feathers(b, 1.9, "wing", "wing_sec", "wing_tip", "wing", n_sec=4, n_pri=4, chord=1.7)
    b.socket("Talons", V(0, 0.8, 0.1), "Chest")
    b.make_objects()

    def common(out, t, k, bob, pitch, beat, glide, dangle):
        lift = -S(t, k, 0.25)
        out["Body"] = (rx(pitch + 0.04 * lift), V(0, 0, bob * lift))
        for i, n in enumerate(tn):
            out[n] = (rx(0.05 * S(t, k * 0.5, -0.2 * i)) @ rz(0.18 * S(t, 2, -0.12 * i)), None)
        for side in "LR":
            out["F" + side + "_Up"] = (rx(0.15 * dangle + 0.05 * S(t, k, 0.3)), None)
            out["F" + side + "_Low"] = (rx(-0.35 * dangle), None)
            out["H" + side + "_Up"] = (rx(-0.35 * dangle + 0.06 * S(t, k, 0.4)), None)
            out["H" + side + "_Low"] = (rx(0.45 * dangle), None)
        flap(out, t, k, beat, glide)

    def idle(t):
        out = {}
        common(out, t, 12, 0.1, 0.05, 1.0, 0.1, 1.0)
        look = 0.45 * env(t, 0.1, 0.16, 0.3, 0.36) - 0.4 * env(t, 0.55, 0.6, 0.7, 0.75)
        tilt = 0.4 * env(t, 0.8, 0.84, 0.9, 0.94)
        out["Head"] = (rz(look) @ ry(tilt) @ rx(0.05 * S(t, 12, 0.4)), None)
        out["Chest"] = (rx(0.02 * S(t, 12, 0.2)), None)
        return out

    def fly(t):
        out = {}
        common(out, t, 1, 0.14, -0.35, 1.1, 0.05, 1.6)
        out["Head"] = (rx(0.3), None)
        return out

    def act(t):
        """the fetch: a swoop down with the talons thrown forward, a grab, then a proud chest-puff with the wings
        spread."""
        out = {}
        grab = env(t, 0.05, 0.25, 0.4, 0.55)
        proud = env(t, 0.5, 0.62, 0.85, 0.98)
        common(out, t, 4, 0.08, 0.0, 1.0 - 0.6 * proud, 0.1, 1.0)
        out["Body"] = (rx(0.35 * grab - 0.2 * proud), V(0, 0.2 * grab, -0.3 * grab + 0.1 * proud))
        for side in "LR":
            out["F" + side + "_Up"] = (rx(1.0 * grab), None)
            out["F" + side + "_Low"] = (rx(-0.2 * grab), None)
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            out[f"Wing{side}1"] = (ry(-s * (0.1 + 0.75 * S(t, 4)) * (1 - proud) + s * 0.25 * proud) @ rz(s * 0.5 * proud),
                                   None)
        out["Chest"] = (rx(-0.2 * proud), None)
        out["Head"] = (rx(-0.4 * grab + 0.35 * proud) @ rz(0.2 * proud * S(t, 3)), None)
        return out
    b.clip("Idle", 192, idle)
    b.clip("Fly", 30, fly)
    b.clip("Act", 48, act)
    b.meta.update(Speeds={"Fly": 14.0}, Blend=4.0, Fly=True)
    return b


def r_sprite(cid):
    b = Creature(cid, "FrostSprite", pal(body=(0.78, 0.9, 0.98), body_hi=(0.92, 0.97, 1.0), ice=(0.5, 0.74, 0.98),
                                         ice_dk=(0.34, 0.55, 0.86), flake=(0.86, 0.95, 1.0), glow_core=(0.62, 0.88, 1.0),
                                         glow_flake=(0.7, 0.9, 1.0), blush=(0.62, 0.78, 0.98), mouth=(0.16, 0.22, 0.38)),
                  "Pet", ("z", 1.4), "PetBodies")

    def paint(p, n, sw):
        if sw == "body" and n[2] > 0.55 and n[1] > -0.4:
            return "body_hi"
        return sw
    b.paint = paint
    z = 1.75
    b.bone("Body", (0, 0, z - 0.4), (0, 0, z + 0.2))
    b.bone("Tail1", (0, -0.1, z - 0.55), (0, -0.25, z - 1.1), "Body")
    b.bone("Tail2", (0, -0.25, z - 1.1), (0, -0.5, z - 1.6), "Tail1")
    b.bone("Flake", (0, -0.62, z + 0.2), (0, -0.92, z + 0.2), "Body")
    b.ell((0, 0, z), (0.62, 0.58, 0.64), "body", "Body")
    b.ell((0, 0.05, z - 0.4), (0.45, 0.42, 0.4), "body", "Body")
    b.taper([V(0, -0.05, z - 0.55), V(0, -0.2, z - 1.05), V(0, -0.38, z - 1.4), V(0, -0.55, z - 1.68)],
            [0.36, 0.24, 0.12, 0.03], "body", ["Tail1", "Tail2", "Tail2"])
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        b.bone("Arm" + side, (s * 0.5, 0.08, z - 0.25), (s * 0.85, 0.2, z - 0.55), "Body")
        b.seg((s * 0.5, 0.08, z - 0.25), (s * 0.82, 0.2, z - 0.52), 0.1, "body", "Arm" + side)
        b.ball((s * 0.86, 0.22, z - 0.56), 0.11, "body", "Arm" + side)
    b.body_tris = 1300
    b.build_body()
    hc = V(0, 0.0, z + 0.05)
    for s in (-1, 1):
        big_eye(b, hc, (s * 0.42, 1.0, 0.02), (0.13, 0.08, 0.17), "Body", sw="eye")
        hit, n = b.cast_out(hc + V(0, 0, -0.2), V(s * 0.6, 1.0, -0.15))
        if hit is not None:
            b.sphere(hit + n * 0.005, (0.08, 0.02, 0.05), "blush", {"bone": "Body"}, seg=6, rings=4, d=n)
    hit, n = b.cast_out(hc + V(0, 0, -0.15), V(0, 1, -0.3))
    if hit is not None:
        b.tube([hit + V(-0.06, 0, 0.02), hit + V(0, 0.01, -0.02), hit + V(0.06, 0, 0.02)], [0.018, 0.022, 0.018],
               "mouth", {"bone": "Body"}, sides=4)
    # a crown of ice shards for hair
    rnd = random.Random(11)
    for k in range(9):
        a = -1.2 + 2.4 * k / 8
        d = V(math.sin(a) * 0.7, -0.35 - 0.2 * rnd.random(), math.cos(a))
        hit, n = b.cast_out(hc, d)
        if hit is None:
            continue
        L = 0.38 + 0.25 * (1 - abs(a) / 1.2) + 0.1 * rnd.random()
        r0 = hit - n * 0.1
        b.tube([r0, r0 + d.normalized() * L * 0.55, r0 + d.normalized() * L], [0.11, 0.08, 0.0],
               "ice" if k % 2 else "ice_dk", {"bone": "Body"}, sides=4, flat=0.6, up=(0, 1, 0))
    # the snowflake halo behind: six arms with barbs and a glowing hub
    fc = V(0, -0.72, z + 0.2)
    fn_ = V(0, 1, 0)
    MB.disc(b, fc, fn_, 0.2, "glow_flake", {"bone": "Flake"}, sides=6, thick=0.08, up=(0, 0, 1))
    for k in range(6):
        a = 2 * math.pi * k / 6
        dr = V(math.sin(a), 0, math.cos(a))
        side = V(math.cos(a), 0, -math.sin(a))
        p0 = fc + dr * 0.15
        p1 = fc + dr * 1.05
        b.tube([p0, lerp(p0, p1, 0.5), p1, p1 + dr * 0.15], [0.07, 0.06, 0.05, 0], "flake", {"bone": "Flake"}, sides=4,
               flat=0.35, up=(0, 1, 0))
        for q, L in ((0.45, 0.3), (0.72, 0.22)):
            c = lerp(p0, p1, q)
            for sg in (-1, 1):
                e = c + (dr * 0.55 + side * sg).normalized() * L
                b.tube([c, e], [0.04, 0.0], "flake", {"bone": "Flake"}, sides=4, flat=0.35, up=(0, 1, 0))
    b.socket("Core", hc + V(0, 0.2, 0), "Body")
    b.socket("Flake", fc, "Flake")
    b.make_objects()

    def common(out, t, bob, pitch, spin, wave, k_bob=1):
        out["Body"] = (rx(pitch) @ ry(0.05 * S(t, k_bob, 0.3)), V(0, 0, bob * S(t, k_bob)))
        out["Tail1"] = (rx(0.15 * S(t, k_bob, -0.2) - pitch * 0.6) @ rz(0.15 * S(t, k_bob, 0.1)), None)
        out["Tail2"] = (rx(0.2 * S(t, k_bob, -0.35) - pitch * 0.4) @ rz(0.2 * S(t, k_bob, -0.1)), None)
        out["Flake"] = (ry(spin), None)
        out["ArmL"] = (ry(0.2 * wave) @ rx(0.1 * S(t, 2 * k_bob)), None)
        out["ArmR"] = (ry(-0.2 * wave) @ rx(0.1 * S(t, 2 * k_bob, 0.5)), None)

    def idle(t):
        out = {}
        wave = S(t, 2) * 0.6 + 1.6 * env(t, 0.55, 0.6, 0.72, 0.78) * S(t, 10)
        common(out, t, 0.12, 0.0, 2 * math.pi * t, wave, 2)
        return out

    def fly(t):
        out = {}
        common(out, t, 0.06, -0.4, 2 * math.pi * t * 2, -1.0, 1)
        out["ArmL"] = (rx(-0.8), None)
        out["ArmR"] = (rx(-0.8), None)
        return out

    def act(t):
        """the mend: the arms lift, the halo spins up, the little body rises and glows."""
        e = env(t, 0.05, 0.3, 0.7, 0.95)
        out = {}
        common(out, t, 0.04, -0.1 * e, 2 * math.pi * (2.5 * smooth01(0.05, 0.95, t)), 0.0, 1)
        out["Body"] = (rx(-0.15 * e), V(0, 0, 0.3 * e))
        out["ArmL"] = (ry(1.4 * e) @ rx(0.3 * e), None)
        out["ArmR"] = (ry(-1.4 * e) @ rx(0.3 * e), None)
        return out
    b.clip("Idle", 120, idle)
    b.clip("Fly", 30, fly)
    b.clip("Act", 45, act)
    b.meta.update(Speeds={"Fly": 14.0}, Blend=4.0, Fly=True)
    return b


def r_wisp(cid):
    b = Creature(cid, "EmberWisp", pal(body=(0.98, 0.5, 0.16), body_dk=(0.78, 0.28, 0.1), glow_core=(1.0, 0.84, 0.42),
                                       glow_flame=(1.0, 0.62, 0.2), glow_hi=(1.0, 0.92, 0.56), coal=(0.3, 0.1, 0.08),
                                       mouth=(0.3, 0.08, 0.06)), "Pet", ("z", 1.3), "PetBodies")

    def paint(p, n, sw):
        if sw == "body" and n[1] > 0.55 and abs(p[0]) < 0.38 and p[2] < 1.3:
            return "glow_core"                    # the bright heart of the flame on its face and belly
        if sw == "body" and n[2] < -0.3:
            return "body_dk"
        return sw
    b.paint = paint
    z = 1.2
    b.bone("Body", (0, 0, z - 0.4), (0, 0, z + 0.2))
    b.bone("Flame1", (0, -0.05, z + 0.35), (0, -0.25, z + 1.0), "Body")
    b.bone("Flame2", (-0.25, -0.05, z + 0.3), (-0.45, -0.25, z + 0.8), "Body")
    b.bone("Flame3", (0.25, -0.05, z + 0.3), (0.45, -0.25, z + 0.8), "Body")
    b.bone("Tail1", (0, -0.15, z - 0.45), (0, -0.45, z - 0.85), "Body")
    b.bone("Tail2", (0, -0.45, z - 0.85), (0, -0.8, z - 1.0), "Tail1")
    b.ell((0, 0, z), (0.6, 0.56, 0.62), "body", "Body")
    b.ell((0, -0.05, z + 0.35), (0.42, 0.4, 0.5), "body", "Body")
    b.taper([V(0, -0.05, z - 0.45), V(0, -0.35, z - 0.8), V(0, -0.65, z - 0.98), V(0, -0.95, z - 0.95)],
            [0.3, 0.2, 0.1, 0.02], "body", ["Tail1", "Tail2", "Tail2"])
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        b.bone("Arm" + side, (s * 0.48, 0.1, z - 0.15), (s * 0.75, 0.2, z - 0.4), "Body")
        b.seg((s * 0.48, 0.1, z - 0.15), (s * 0.72, 0.22, z - 0.38), 0.09, "body", "Arm" + side)
    b.body_tris = 1200
    b.build_body()
    hc = V(0, 0.0, z + 0.05)
    for s in (-1, 1):
        big_eye(b, hc, (s * 0.4, 1.0, 0.05), (0.12, 0.08, 0.17), "Body", sw="eye")
    hit, n = b.cast_out(hc + V(0, 0, -0.2), V(0, 1, -0.25))
    if hit is not None:
        b.sphere(hit - n * 0.01, (0.09, 0.03, 0.06), "mouth", {"bone": "Body"}, seg=8, rings=4, d=n)
    # tongues of flame: the crown (three bones), licking up and back
    rnd = random.Random(5)
    specs = [("Flame1", V(0, 0.0, z + 0.45), V(0, -0.35, 1.0), 1.0), ("Flame2", V(-0.25, 0.0, z + 0.35), V(-0.45, -0.35, 1.0), 0.72),
             ("Flame3", V(0.25, 0.0, z + 0.35), V(0.45, -0.35, 1.0), 0.72), ("Flame1", V(0, -0.3, z + 0.3), V(0, -0.8, 0.8), 0.6),
             ("Flame2", V(-0.4, 0.1, z + 0.15), V(-0.8, -0.2, 0.7), 0.45), ("Flame3", V(0.4, 0.1, z + 0.15), V(0.8, -0.2, 0.7), 0.45),
             ("Flame1", V(-0.12, 0.15, z + 0.4), V(-0.1, 0.1, 1.0), 0.55), ("Flame1", V(0.12, 0.15, z + 0.4), V(0.12, 0.1, 1.0), 0.5)]
    for bone, r0, d, L in specs:
        d = d.normalized()
        side = V(1, 0, 0) if abs(d.x) < 0.5 else V(0, 1, 0)
        wig = side * 0.12 * L
        pts = [r0, r0 + d * L * 0.35 + wig, r0 + d * L * 0.7 - wig, r0 + d * L * 1.0 + wig * 0.5]
        b.tube(pts, [0.24 * L + 0.05, 0.18 * L + 0.04, 0.09 * L + 0.02, 0], lambda i: "glow_hi" if i >= 2 else "glow_flame",
               {"seg": [bone, "Body"], "sharp": 3.0}, sides=6, flat=0.7, up=(0, 1, 0))
    # a few coals in the ember tail
    for k in range(3):
        c = V(rnd.uniform(-0.1, 0.1), -0.4 - 0.18 * k, z - 0.8 - 0.05 * k)
        b.sphere(c, 0.07 - 0.015 * k, "coal", {"seg": ["Tail1", "Tail2"]}, seg=5, rings=3)
    b.socket("Mouth", hc + V(0, 0.55, -0.2), "Body")
    b.socket("Flame", V(0, -0.2, z + 0.9), "Flame1")
    b.make_objects()

    def flick(out, t, k, amp, lean):
        for i, n in enumerate(("Flame1", "Flame2", "Flame3")):
            out[n] = (rx(lean + amp * (0.18 * S(t, k, 0.13 * i) + 0.08 * S(t, 3 * k, 0.3 + 0.2 * i))) @
                      rz(amp * 0.15 * S(t, 2 * k, 0.25 * i)), None)

    def common(out, t, bob, pitch):
        out["Body"] = (rx(pitch) @ ry(0.06 * S(t, 2, 0.2)), V(0, 0, bob * S(t, 2)))
        out["Tail1"] = (rx(0.15 * S(t, 2, -0.2) - pitch * 0.5) @ rz(0.2 * S(t, 2, 0.1)), None)
        out["Tail2"] = (rx(0.2 * S(t, 2, -0.35)) @ rz(0.3 * S(t, 2, -0.15)), None)
        out["ArmL"] = (ry(0.25 * S(t, 2, 0.1)), None)
        out["ArmR"] = (ry(-0.25 * S(t, 2, 0.6)), None)

    def idle(t):
        out = {}
        common(out, t, 0.1, 0.0)
        flick(out, t, 4, 1.0, 0.0)
        return out

    def fly(t):
        out = {}
        common(out, t, 0.05, -0.35)
        flick(out, t, 4, 0.6, -0.5)
        return out

    def act(t):
        """the spit: rears back, flames flaring, then snaps forward."""
        out = {}
        back = env(t, 0.0, 0.35, 0.38, 0.48)
        snap = env(t, 0.4, 0.5, 0.6, 0.95)
        common(out, t, 0.05, 0.4 * back - 0.45 * snap)
        flick(out, t, 6, 1.4, 0.3 * back - 0.6 * snap)
        out["Body"] = (rx(0.4 * back - 0.45 * snap), V(0, -0.15 * back + 0.25 * snap, 0.05 * back))
        out["ArmL"] = (ry(0.6 * back) @ rx(-0.8 * snap), None)
        out["ArmR"] = (ry(-0.6 * back) @ rx(-0.8 * snap), None)
        return out
    b.clip("Idle", 60, idle)
    b.clip("Fly", 30, fly)
    b.clip("Act", 30, act)
    b.meta.update(Speeds={"Fly": 14.0}, Blend=4.0, Fly=True)
    return b


def r_golem(cid):
    b = Creature(cid, "MiniGolem", pal(stone=(0.77, 0.63, 0.43), stone_dk=(0.56, 0.45, 0.32), stone_lt=(0.85, 0.74, 0.55),
                                       moss=(0.45, 0.55, 0.3), glow_rune=(0.47, 0.86, 1.0), glow_crystal=(0.55, 0.9, 1.0),
                                       eye_glow=(0.6, 0.95, 1.0)), "Pet", ("z", 1.9), "PetBodies")

    def paint(p, n, sw):
        if sw in ("stone", "stone_dk") and n[2] > 0.6:
            q = noise.noise(Vector((p[0] * 2.5, p[1] * 2.5, 1.0)))
            if q > 0.3:
                return "moss"
        return sw
    b.paint = paint
    b.smooth = 1
    b.bone("Body", (0, 0, 1.15), (0, 0, 1.75))
    b.bone("Chest", (0, 0, 1.75), (0, 0, 2.4), "Body")
    b.bone("Head", (0, 0.25, 2.5), (0, 0.8, 2.5), "Chest")
    b.ell((0, 0, 1.9), (0.92, 0.72, 0.82), "stone", "Chest", s=4.0)
    b.ell((0, -0.05, 2.3), (1.0, 0.65, 0.5), "stone", "Chest", s=4.0)
    b.ell((0, 0.0, 1.35), (0.7, 0.55, 0.45), "stone_dk", "Body", s=4.0)
    b.ell((0, 0.38, 2.62), (0.4, 0.36, 0.32), "stone", "Head", s=4.0)
    b.ell((0, 0.62, 2.74), (0.46, 0.14, 0.12), "stone_dk", "Head", s=5.0)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        sh = V(s * 0.98, 0.0, 2.35)
        el = V(s * 1.2, 0.1, 1.55)
        wr = V(s * 1.22, 0.25, 0.75)
        fi = V(s * 1.22, 0.35, 0.35)
        b.bone("Arm" + side, sh, el, "Chest")
        b.bone("Fore" + side, el, wr, "Arm" + side)
        b.bone("Fist" + side, wr, fi, "Fore" + side)
        b.ell(sh, (0.42, 0.42, 0.4), "stone", "Arm" + side, s=4.0)
        b.seg(sh, el, 0.25, "stone", "Arm" + side, s=4.0)
        b.seg(el, wr, 0.3, "stone", "Fore" + side, s=4.0)
        b.ell(lerp(el, wr, 0.55), (0.38, 0.38, 0.45), "stone", "Fore" + side, d=(0, 0.2, -1), s=4.0)
        b.ell(fi + V(0, 0, 0.12), (0.4, 0.4, 0.36), "stone_dk", "Fist" + side, s=4.0)
        hip = V(s * 0.42, 0, 1.15)
        kn = V(s * 0.48, 0.05, 0.6)
        an = V(s * 0.48, 0.0, 0.2)
        b.bone("Leg" + side, hip, kn, "Body")
        b.bone("Shin" + side, kn, an, "Leg" + side)
        b.bone("Foot" + side, an, an + V(0, 0.4, -0.15), "Shin" + side)
        b.seg(hip, kn, 0.26, "stone", "Leg" + side, s=4.0)
        b.seg(kn, an, 0.24, "stone", "Shin" + side, s=4.0)
        b.ell(an + V(0, 0.12, -0.04), (0.3, 0.38, 0.17), "stone_dk", "Foot" + side, s=5.0)
    b.res = 0.07
    b.body_tris = 900
    b.build_body()
    hc = V(0, 0.4, 2.6)
    for s in (-1, 1):
        hit, n = b.cast_out(hc, V(s * 0.45, 1.0, 0.05))
        if hit is not None:
            b.sphere(hit - n * 0.02, (0.1, 0.05, 0.055), "eye_glow", {"bone": "Head"}, seg=8, rings=4, d=n)
    # a crystal cluster grown through the back, plates and pebbles on the shoulders
    rnd = random.Random(3)
    for k in range(5):
        a = (k - 2) / 2
        r0 = V(a * 0.35, -0.55, 2.3 - abs(a) * 0.25)
        d = V(a * 0.5, -0.45, 1.0).normalized()
        L = 0.75 - abs(a) * 0.25
        b.tube([r0, r0 + d * L * 0.7, r0 + d * L], [0.14 - abs(a) * 0.03, 0.12, 0], "glow_crystal", {"bone": "Chest"},
               sides=5)
    for s in (-1, 1):
        for k in range(3):
            hit, n = b.cast_out(V(s * 0.95, 0.0, 2.3), V(s * 0.4, rnd.uniform(-0.5, 0.5), 1.0))
            if hit is not None:
                b.sphere(hit, (0.16, 0.14, 0.08), "stone_lt", {"bone": "Arm" + ("L" if s < 0 else "R")}, seg=5, rings=3,
                         d=n)
    # the chest rune: a ring of light with a stroke through it, laid on the stone
    ring = []
    for k in range(13):
        a = 2 * math.pi * k / 12
        hit, n = b.cast_out(V(0, 0.0, 1.9), V(math.sin(a) * 0.32, 1.0, math.cos(a) * 0.32))
        if hit is not None:
            ring.append(hit + n * 0.02)
    if len(ring) > 4:
        b.tube(ring, [0.045] * len(ring), "glow_rune", {"bone": "Chest"}, sides=4, cap0=False, cap1=False)
    stroke = []
    for k in range(5):
        hit, n = b.cast_out(V(0, 0.0, 1.9), V(0, 1.0, -0.45 + 0.9 * k / 4))
        if hit is not None:
            stroke.append(hit + n * 0.02)
    if len(stroke) > 1:
        b.tube(stroke, [0.04] * len(stroke), "glow_rune", {"bone": "Chest"}, sides=4)
    b.socket("Crystal", V(0, -0.8, 2.9), "Chest")
    b.socket("FistL", V(-1.22, 0.35, 0.3), "FistL")
    b.socket("FistR", V(1.22, 0.35, 0.3), "FistR")
    b.make_objects()
    for p_ in b.ob.data.polygons:
        p_.use_smooth = False                     # hewn stone: flat facets
    b.meta["Crease"] = 28

    def idle(t):
        out = {}
        br = S(t, 3)
        out["Body"] = (ry(0.04 * S(t, 1)), V(0, 0, 0.02 * br))
        out["Chest"] = (rx(0.03 * br), None)
        look = 0.45 * env(t, 0.15, 0.22, 0.35, 0.42) - 0.4 * env(t, 0.6, 0.66, 0.76, 0.82)
        out["Head"] = (rz(look) @ rx(-0.1 * env(t, 0.45, 0.5, 0.55, 0.6)), None)
        scratch = env(t, 0.44, 0.48, 0.56, 0.6)
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            sw = 0.05 * S(t, 3, 0.25 * s)
            if side == "R":
                out["Arm" + side] = (rx(sw + 2.2 * scratch) @ ry(0.4 * scratch), None)
                out["Fore" + side] = (rx(0.9 * scratch + 0.15 * scratch * S(t, 24)), None)
            else:
                out["Arm" + side] = (rx(sw), None)
                out["Fore" + side] = (rx(0.05 * br), None)
        return out

    def run(t):
        out = {}
        out["Body"] = (ry(0.12 * S(t, 1)) @ rz(0.08 * S(t, 1, 0.25)), V(0, 0, 0.08 * abs(S(t, 1))))
        out["Chest"] = (rx(-0.12), None)
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            ph = 0.0 if s < 0 else 0.5
            swa, bend = MB.leg_swing(t, ph, 0.55, 0.9)
            out["Leg" + side] = (rx(swa), None)
            out["Shin" + side] = (rx(-bend), None)
            out["Foot" + side] = (rx(bend * 0.4), None)
            out["Arm" + side] = (rx(-0.6 * math.sin(2 * math.pi * (t + ph))), None)
            out["Fore" + side] = (rx(0.3 + 0.2 * math.sin(2 * math.pi * (t + ph))), None)
        return out

    def act(t):
        """the dig: both fists go up and slam the ground twice."""
        out = {}
        e = env(t, 0.0, 0.08, 0.85, 1.0)
        up1, hit1 = env(t, 0.05, 0.2, 0.22, 0.3), pulse(t, 0.32, 0.05)
        up2, hit2 = env(t, 0.38, 0.52, 0.54, 0.62), pulse(t, 0.64, 0.05)
        up = up1 + up2
        hit = hit1 + hit2
        out["Body"] = (rx(-0.1 * up + 0.35 * hit), V(0, 0, 0.08 * up - 0.12 * hit))
        out["Chest"] = (rx(-0.2 * up + 0.3 * hit), None)
        for s in (-1, 1):
            side = "L" if s < 0 else "R"
            out["Arm" + side] = (rx(2.6 * up + 0.4 * hit) @ ry(-s * 0.25 * up), None)
            out["Fore" + side] = (rx(0.5 * up - 0.2 * hit), None)
        out["Head"] = (rx(0.15 * up - 0.2 * hit) @ rz(0.15 * e * S(t, 2)), None)
        return out
    b.clip("Idle", 180, idle)
    b.clip("Run", 24, run)
    b.clip("Act", 60, act)
    b.meta.update(Speeds={"Run": 7.0}, Blend=3.0, Fly=False)
    return b


# ====================================================================== critters
def r_goat(cid):
    b = Creature(cid, "Goat", pal(tint=(1.0, 1.0, 1.0), tint_lt=(1.0, 1.0, 1.0), tint_dk=(0.78, 0.76, 0.74),
                                  horn=(0.42, 0.38, 0.33), horn_dk=(0.3, 0.27, 0.24), hoof=(0.22, 0.2, 0.19),
                                  nose=(0.3, 0.26, 0.26), eye=(0.08, 0.06, 0.05)), "Critter", ("z", 2.9), "CritterBodies")

    def paint(p, n, sw):
        if sw == "tint" and n[2] < -0.45:
            return "tint_dk"
        return sw
    b.paint = paint
    hz = 1.65
    b.bone("Body", (0, -0.3, hz), (0, 0.3, hz))
    b.bone("Chest", (0, 0.3, hz + 0.02), (0, 0.95, hz + 0.1), "Body")
    b.bone("Hips", (0, -0.3, hz), (0, -0.95, hz + 0.05), "Body")
    b.bone("Neck", (0, 0.95, hz + 0.25), (0, 1.3, hz + 0.85), "Chest")
    b.bone("Head", (0, 1.3, hz + 0.95), (0, 1.95, hz + 0.6), "Neck")
    b.bone("Tail", (0, -1.15, hz + 0.3), (0, -1.35, hz + 0.6), "Hips")
    b.ell((0, -0.05, hz), (0.55, 1.0, 0.52), "tint", "Body")
    b.ell((0, 0.78, hz - 0.02), (0.5, 0.4, 0.55), "tint", "Chest")
    b.ell((0, -0.82, hz + 0.05), (0.52, 0.42, 0.5), "tint", "Hips")
    b.ell((0, 0.6, hz + 0.32), (0.3, 0.45, 0.22), "tint", "Chest")          # withers
    b.ell((0, 1.1, hz + 0.5), (0.26, 0.28, 0.48), "tint", "Neck", d=(0, 0.5, 0.86))
    hc = V(0, 1.42, hz + 0.95)
    b.ell(hc, (0.27, 0.3, 0.27), "tint", "Head")
    b.seg(hc + V(0, 0.1, -0.05), hc + V(0, 0.55, -0.32), 0.15, "tint", "Head")
    b.ell(hc + V(0, 0.56, -0.36), (0.14, 0.13, 0.12), "tint_lt", "Head")
    for s in (-1, 1):
        b.ball(hc + V(s * 0.06, 0.66, -0.33), 0.035, "nose", "Head", s=4.0)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        x = s * 0.33
        limb(b, "F" + side, (x, 0.8, hz - 0.3), (x, 0.82, 0.72), (x, 0.84, 0.18), (x, 0.98, 0.02), 0.13, 0.09, 0.07,
             (0.08, 0.11, 0.08), "tint", "tint", "hoof", "Chest",
             thigh=((x * 0.95, 0.82, hz - 0.3), (0.18, 0.24, 0.34), (0, 0.2, 1)))
        limb(b, "H" + side, (x, -0.85, hz - 0.2), (x, -1.12, 0.78), (x, -1.02, 0.18), (x, -0.88, 0.02), 0.15, 0.09,
             0.07, (0.08, 0.11, 0.08), "tint", "tint", "hoof", "Hips",
             thigh=((x * 0.95, -0.8, hz - 0.2), (0.22, 0.34, 0.42), (0, -0.2, 1)))
    b.seg((0, -1.15, hz + 0.3), (0, -1.3, hz + 0.55), 0.08, "tint", "Tail")
    b.res = 0.06
    b.body_tris = 900
    b.build_body()
    for s in (-1, 1):
        big_eye(b, hc + V(0, 0.05, 0.02), (s * 1.0, 0.35, 0.15), (0.06, 0.04, 0.05), "Head", sw="eye", hi=False)
    # swept-back ridged horns, ears out sideways, a beard
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        r0 = hc + V(s * 0.12, 0.05, 0.2)
        pts = [r0, r0 + V(s * 0.06, -0.12, 0.22), r0 + V(s * 0.12, -0.35, 0.32), r0 + V(s * 0.16, -0.58, 0.25),
               r0 + V(s * 0.18, -0.68, 0.08)]
        b.tube(pts, [0.07, 0.065, 0.05, 0.035, 0.0], lambda i: "horn_dk" if i % 2 else "horn", {"bone": "Head"},
               sides=5)
        hit, n = b.cast_out(hc, V(s, -0.2, 0.25))
        if hit is not None:
            e0 = hit - n * 0.03
            b.tube([e0, e0 + V(s * 0.18, -0.04, -0.03), e0 + V(s * 0.32, 0.0, -0.08)], [0.07, 0.06, 0.0], "tint",
                   {"bone": "Head"}, sides=5, flat=0.35, up=(0, 0, 1))
    bc = hc + V(0, 0.38, -0.42)
    b.tube([bc, bc + V(0, 0.02, -0.15), bc + V(0, -0.02, -0.3)], [0.06, 0.05, 0.0], "tint_lt", {"bone": "Head"},
           sides=4, flat=0.6, up=(0, 1, 0))
    b.make_objects()

    def idle(t):
        """grazes: the head goes down and nibbles, comes up chewing and looks round; an ear and the tail flick."""
        out = {}
        graze = env(t, 0.02, 0.1, 0.42, 0.5) + env(t, 0.7, 0.78, 0.94, 0.99)
        nib = 0.08 * S(t, 30) * graze
        look = 0.35 * env(t, 0.52, 0.56, 0.6, 0.64)
        out["Body"] = (None, V(0, 0, 0.01 * S(t, 6)))
        out["Neck"] = (rx(-1.05 * graze), None)
        out["Head"] = (rx(-0.45 * graze + nib) @ rz(look), None)
        out["Tail"] = (rx(0.4 * pulse(t, 0.3, 0.02) + 0.4 * pulse(t, 0.82, 0.02)), None)
        out["FL_Up"] = (rx(0.1 * graze), None)
        out["FR_Up"] = (rx(0.1 * graze), None)
        return out

    def walk(t):
        out = {}
        out["Body"] = (rx(0.02 * S(t, 2)), V(0, 0, 0.03 * abs(S(t, 2))))
        gait(out, t, QUAD, "walk", amp=0.75, sw_f=0.45, sw_h=0.42, lift_f=0.8, lift_h=0.6)
        out["Neck"] = (rx(-0.15 + 0.05 * S(t, 2)), None)
        out["Head"] = (rx(0.05 * S(t, 2, 0.2)), None)
        return out

    def flee(t):
        out = {}
        out["Body"] = (rx(0.1 * S(t, 1, 0.3)), V(0, 0, 0.25 * abs(S(t, 1, 0.1)) - 0.05))
        out["Hips"] = (rx(-0.1 * S(t, 1, 0.05)), None)
        gait(out, t, QUAD, "bound", amp=1.1, sw_f=0.65, sw_h=0.6)
        out["Neck"] = (rx(0.1 - 0.08 * S(t, 1, 0.6)), None)
        out["Head"] = (rx(-0.1), None)
        out["Tail"] = (rx(0.6), None)
        return out
    b.clip("Idle", 240, idle)
    b.clip("Run", 32, walk)
    b.clip("Flee", 16, flee)
    b.meta.update(Speeds={"Run": 2.4, "Flee": 9.0}, Blend=1.5, Fly=False, Tint=True)
    return b


def r_hare(cid):
    b = Creature(cid, "SnowHare", pal(tint=(1.0, 1.0, 1.0), tint_dk=(0.84, 0.84, 0.86), tip=(0.22, 0.2, 0.22),
                                      ear_in=(0.95, 0.82, 0.82), nose=(0.7, 0.48, 0.5), eye=(0.08, 0.06, 0.07)),
                  "Critter", ("z", 1.45), "CritterBodies")

    def paint(p, n, sw):
        if sw == "tint" and n[2] < -0.5:
            return "tint_dk"
        return sw
    b.paint = paint
    z = 0.78
    b.bone("Body", (0, -0.25, z), (0, 0.25, z + 0.1))
    b.bone("Chest", (0, 0.25, z + 0.1), (0, 0.6, z + 0.25), "Body")
    b.bone("Head", (0, 0.65, z + 0.5), (0, 1.15, z + 0.4), "Chest")
    b.bone("Tail", (0, -0.75, z + 0.05), (0, -0.95, z + 0.12), "Body")
    b.ell((0, -0.2, z), (0.5, 0.62, 0.52), "tint", "Body")
    b.ell((0, 0.35, z + 0.1), (0.4, 0.4, 0.45), "tint", "Chest")
    hc = V(0, 0.78, z + 0.5)
    b.ell(hc, (0.3, 0.34, 0.3), "tint", "Head")
    b.ell(hc + V(0, 0.25, -0.08), (0.17, 0.16, 0.14), "tint", "Head")
    for s in (-1, 1):
        b.ell(hc + V(s * 0.13, 0.22, -0.12), (0.12, 0.12, 0.1), "tint", "Head")
    b.ball(hc + V(0, 0.38, -0.04), 0.04, "nose", "Head", s=4.0)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        x = s * 0.25
        # big hind legs: a haunch, the long foot flat on the ground
        limb(b, "H" + side, (x, -0.3, z - 0.05), (x, -0.08, 0.32), (x, -0.5, 0.1), (x, 0.05, 0.02), 0.16, 0.1, 0.09,
             (0.1, 0.32, 0.07), "tint", "tint", "tint_dk", "Body",
             thigh=((x * 1.2, -0.3, z - 0.1), (0.26, 0.42, 0.36), (0, 0.3, 1)))
        limb(b, "F" + side, (x * 0.7, 0.45, z - 0.2), (x * 0.7, 0.5, 0.3), (x * 0.7, 0.52, 0.08), (x * 0.7, 0.62, 0.02),
             0.08, 0.06, 0.06, (0.07, 0.1, 0.05), "tint", "tint", "tint_dk", "Chest")
    b.ball((0, -0.78, z + 0.06), 0.16, "tint", "Tail", s=3.5)
    b.res = 0.045
    b.body_tris = 800
    b.build_body()
    for s in (-1, 1):
        big_eye(b, hc + V(0, 0.05, 0.03), (s * 1.0, 0.45, 0.15), (0.07, 0.05, 0.08), "Head", sw="eye")
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        b.bone("Ear" + side, hc + V(s * 0.1, -0.05, 0.2), hc + V(s * 0.2, -0.35, 0.78), "Head")
        hit, n = b.cast_out(hc, V(s * 0.35, -0.2, 1.0))
        if hit is not None:
            ear(b, hit - n * 0.04, (s * 0.18, -0.35, 1.0), 0.78, 0.13, "tint", "ear_in", "Ear" + side, sw_tip="tip",
                flat=0.38)
    b.make_objects()

    def idle(t):
        """nibbles (nose twitching), swivels its ears, sits up on its haunches to look round, grooms an ear."""
        out = {}
        up = env(t, 0.32, 0.38, 0.55, 0.6)
        out["Body"] = (rx(0.45 * up), V(0, -0.05 * up, 0.1 * up))
        out["Chest"] = (rx(0.15 * up), None)
        nib = 0.04 * S(t, 40) * (1 - up)
        look = 0.5 * env(t, 0.4, 0.43, 0.48, 0.52) * up
        out["Head"] = (rx(-0.5 * up - 0.1 * (1 - up) + nib) @ rz(look), None)
        for s, side in ((-1, "L"), (1, "R")):
            sw = 0.25 * pulse(t, 0.15 if side == "L" else 0.2, 0.03) + 0.3 * pulse(t, 0.75, 0.03)
            out["Ear" + side] = (ry(-s * sw) @ rx(-0.2 * up), None)
            out["F" + side + "_Up"] = (rx(-0.4 * up), None)
            out["F" + side + "_Low"] = (rx(-0.8 * up), None)
            out["H" + side + "_Up"] = (rx(-0.35 * up), None)
        out["Tail"] = (rx(0.3 * pulse(t, 0.9, 0.02)), None)
        return out

    def hop(t, k=1.0):
        """one hop: the hind legs drive, the body arcs, the forepaws reach and land first."""
        out = {}
        a = 2 * math.pi * t
        air = max(0.0, math.sin(a))
        out["Body"] = (rx(0.25 * math.sin(a + 0.6) * k), V(0, 0, 0.5 * air * k))
        out["Chest"] = (rx(0.1 * math.sin(a + 1.0) * k), None)
        for side in "LR":
            out["H" + side + "_Up"] = (rx((-0.7 * math.sin(a + 0.3)) * k), None)
            out["H" + side + "_Low"] = (rx((0.5 * max(0.0, math.sin(a + 0.3))) * k), None)
            out["H" + side + "_Foot"] = (rx((-0.6 * max(0.0, math.sin(a))) * k), None)
            out["F" + side + "_Up"] = (rx((0.7 * math.sin(a + 1.2)) * k), None)
            out["F" + side + "_Low"] = (rx((-0.6 * max(0.0, -math.sin(a + 1.2))) * k), None)
            out["Ear" + side] = (rx(-0.5 * k - 0.15 * math.sin(a)), None)
        out["Head"] = (rx(0.1 * math.sin(a + 0.8) * k), None)
        return out
    b.clip("Idle", 180, idle)
    b.clip("Run", 18, lambda t: hop(t, 0.7))
    b.clip("Flee", 12, lambda t: hop(t, 1.25))
    b.meta.update(Speeds={"Run": 4.0, "Flee": 17.0}, Blend=1.5, Fly=False, Tint=True)
    return b


def butterfly(cid, name, palette, shape, pattern, fit=0.95, moth=False):
    b = Creature(cid, name, palette, "Critter", ("x", fit), "CritterBodies")
    z = 0.6
    b.bone("Body", (0, -0.3, z), (0, 0.3, z))
    b.bone("WingL", (-0.06, 0.0, z + 0.05), (-0.8, 0.0, z + 0.05), "Body")
    b.bone("WingR", (0.06, 0.0, z + 0.05), (0.8, 0.0, z + 0.05), "Body")
    b.ell((0, 0.12, z), (0.11, 0.18, 0.11) if not moth else (0.15, 0.2, 0.14), "body", "Body")
    b.seg((0, 0.0, z), (0, -0.55, z - 0.04), 0.07 if not moth else 0.11, "body", "Body")
    b.ball((0, 0.33, z + 0.01), 0.09 if not moth else 0.1, "body", "Body")
    b.res = 0.03
    b.body_tris = 300
    b.build_body()
    for s in (-1, 1):
        big_eye(b, V(0, 0.33, z + 0.01), (s, 0.6, 0.1), (0.045, 0.03, 0.045), "Body", sw="eye", hi=False, sink=0.3)
        side = "L" if s < 0 else "R"
        r0 = V(s * 0.04, 0.4, z + 0.06)
        if moth:
            # feathery antennae
            pts = [r0, r0 + V(s * 0.12, 0.18, 0.1), r0 + V(s * 0.25, 0.3, 0.12)]
            b.tube(pts, [0.04, 0.05, 0.0], "body", {"bone": "Body"}, sides=4, flat=0.25, up=(0, 0, 1))
        else:
            pts = [r0, r0 + V(s * 0.1, 0.2, 0.12), r0 + V(s * 0.18, 0.38, 0.2)]
            b.tube(pts, [0.012, 0.012, 0.012], "body", {"bone": "Body"}, sides=3)
            b.sphere(pts[-1], 0.03, "body", {"bone": "Body"}, seg=5, rings=3)
    # the wings: fans from the hinge; each fore / hind wing a slab whose outline is r(angle)
    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        for wing, (a0, a1, rfun) in shape.items():
            cols = []
            n = 9
            for c in range(n):
                q = c / (n - 1)
                ang = math.radians(lerp(a0, a1, q))             # 0 = straight out sideways, + = forward
                rr = rfun(q)
                d = V(s * math.cos(ang), math.sin(ang), 0)
                root = V(s * 0.06, 0.12 if wing == "fore" else -0.02, z + (0.06 if wing == "fore" else 0.04))
                cols.append([root + d * rr * k_ for k_ in (0.02, 0.55, 0.82, 1.0)])

            sw_fn = (lambda ci, ri, wing=wing: pattern(ci, ri, wing, n))
            MB.slab(b, cols, sw_fn, {"bone": "Wing" + side}, up=(0, 0, 1), thick=(0.012, 0.008), under=0.008)
    b.make_objects()

    def idle(t):
        """gliding: wings held open, a lazy flutter."""
        out = {"Body": (rx(0.05 * S(t, 1)), V(0, 0, 0.05 * S(t, 1)))}
        a = 0.35 + 0.35 * S(t, 2)
        out["WingL"] = (ry(a), None)
        out["WingR"] = (ry(-a), None)
        return out

    def fly(t):
        out = {"Body": (rx(0.12 * S(t, 1, 0.25)), V(0, 0, 0.06 * S(t, 1, 0.25)))}
        a = 0.45 + 0.95 * S(t, 1)
        out["WingL"] = (ry(a), None)
        out["WingR"] = (ry(-a), None)
        return out
    b.clip("Idle", 30, idle)
    b.clip("Fly", 8, fly)
    b.meta.update(Speeds={"Fly": 4.0}, Blend=1.0, Fly=True, Tint=bool(moth))
    return b


def _butterfly(cid, name, colors, shape, pattern, moth=False, fit=0.95):
    return butterfly(cid, name, colors, shape, pattern, fit=fit, moth=moth)


def r_monarch(cid):
    def fore(q):
        return 0.55 + 0.35 * math.sin(math.pi * min(q * 1.15, 1.0)) ** 0.7

    def hind(q):
        return 0.45 + 0.15 * math.sin(math.pi * q)

    def pat(ci, ri, wing, n):
        if ri >= 2:
            return "spot" if (ci % 2 == 0 and ri == 2) else "edge"
        if ci in (2, 5) and ri == 1:
            return "edge"                           # black veins
        return "wing"
    return _butterfly(cid, "Monarch", pal(body=(0.12, 0.1, 0.1), wing=(0.96, 0.52, 0.14), edge=(0.12, 0.1, 0.1),
                                          spot=(0.96, 0.94, 0.88)),
                      {"fore": (10, 80, fore), "hind": (-75, -5, hind)}, pat)


def r_swallowtail(cid):
    def fore(q):
        return 0.5 + 0.4 * math.sin(math.pi * min(q * 1.1, 1.0)) ** 0.6

    def hind(q):
        return 0.42 + 0.12 * math.sin(math.pi * q) + (0.3 if 0.15 < q < 0.3 else 0.0)   # the swallow tail

    def pat(ci, ri, wing, n):
        if ri >= 2:
            return "edge" if not (wing == "hind" and ci == 6 and ri == 2) else "spot"
        if ci in (1, 3, 6) and wing == "fore":
            return "edge"                           # tiger stripes
        return "wing"
    return _butterfly(cid, "Swallowtail", pal(body=(0.14, 0.12, 0.1), wing=(0.98, 0.86, 0.36), edge=(0.14, 0.12, 0.1),
                                              spot=(0.3, 0.5, 0.9)),
                      {"fore": (12, 82, fore), "hind": (-82, -8, hind)}, pat)


def r_morpho(cid):
    def fore(q):
        return 0.58 + 0.32 * math.sin(math.pi * min(q * 1.1, 1.0)) ** 0.7

    def hind(q):
        return 0.48 + 0.16 * math.sin(math.pi * q)

    def pat(ci, ri, wing, n):
        if ri >= 3 or (ri == 2 and ci in (0, n - 2)):
            return "edge"
        if ri == 2 and wing == "fore" and ci in (5, 6):
            return "spot"
        return "wing"
    return _butterfly(cid, "Morpho", pal(body=(0.1, 0.1, 0.14), wing=(0.24, 0.55, 0.98), edge=(0.08, 0.08, 0.12),
                                         spot=(0.94, 0.96, 1.0)),
                      {"fore": (8, 78, fore), "hind": (-70, -4, hind)}, pat)


def r_moth(cid):
    def fore(q):
        return 0.5 + 0.18 * math.sin(math.pi * q) + 0.08 * q

    def hind(q):
        return 0.36 + 0.1 * math.sin(math.pi * q)

    def pat(ci, ri, wing, n):
        if ri == 2 and ci in (3, 4) and wing == "fore":
            return "spot"                           # an eye mark
        if ri >= 3:
            return "edge"
        return "tint"
    return _butterfly(cid, "Moth", pal(body=(0.85, 0.84, 0.8), tint=(1.0, 1.0, 1.0), edge=(0.78, 0.76, 0.72),
                                       spot=(0.45, 0.42, 0.4)),
                      {"fore": (25, 95, fore), "hind": (-40, 10, hind)}, pat, moth=True, fit=0.9)


RECIPES = {"dawn_scarab": r_scarab_pet, "kitsune_kit": r_kitsune, "athena_owl": r_owl, "frost_sprite": r_sprite,
           "ember_wisp": r_wisp, "shadow_cat": r_cat, "mini_golem": r_golem, "baby_gryphon": r_gryphon,
           "goat": r_goat, "hare": r_hare, "scarab": r_scarab_critter, "monarch": r_monarch,
           "swallowtail": r_swallowtail, "morpho": r_morpho, "moth": r_moth}


# ====================================================================== fit + export
def fit_scale(b):
    """meta Scale so the exported mesh measures Fit studs along its axis (the converter multiplies by 3)."""
    axis, target = b.meta["Fit"]
    V_ = np.array([v.co[:] for v in b.ob.data.vertices])      # Blender (x, -f, z), rest pose
    if axis == "z":
        ext = V_[:, 2].max()
    elif axis == "x":
        ext = V_[:, 0].max() - V_[:, 0].min()
    else:
        ext = V_[:, 1].max() - V_[:, 1].min()
    b.meta["Scale"] = float(target) / (3.0 * float(ext))
    b.meta["DesignExtent"] = float(ext)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:]
    job = json.load(open(argv[0], encoding="utf-8"))
    work = job["work"]
    MB.BUDGETS.update(job.get("budgets", {}))
    os.makedirs(work, exist_ok=True)
    done = []
    for cid in job["ids"]:
        try:
            bpy.ops.wm.read_factory_settings(use_empty=True)
            for a in list(bpy.data.actions):
                bpy.data.actions.remove(a)
            random.seed(7)
            b = RECIPES[cid](cid)
            fit_scale(b)
            MB.export(b, work)
            done.append(cid)
        except Exception as e:  # noqa: BLE001
            import traceback
            traceback.print_exc()
            print(f"[mount] FAILED {cid}: {e!r}")
    print(f"[mount] built {len(done)}/{len(job['ids'])}")


if __name__ == "__main__":
    main()
