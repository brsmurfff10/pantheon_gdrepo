"""Pantheon toon humanoid base: rig + clip set (+ neutral base bodies), saved to vfx/heroes/toon_humanoid_base.blend.

    blender -b --factory-startup --python vfx/heroes/scripts/hero_base.py

Rig: "HeroRig" = Myth's living-vendor rig (Mixamo names, 65 bones, T-pose, 1.8 m, metres, Z up, facing -Y) plus two
leaf bones for held props: mixamorig:Weapon (child of RightHand) and mixamorig:WeaponL (child of LeftHand), placed in
the fist with bone +Y along the grip axis the Myth hero's sword uses (so a weapon modelled along a Weapon bone's +Y sits
in the hand the way the sword does in every retargeted clip).

Clips (30 fps actions on HeroRig):
  retargeted from myth-arpg/models/player/Hero.glb (world-space per-bone delta from each rig's rest, hips height
  scaled; the method of myth_gamedev/vfx/hero_anims): Idle, Walk, Run, Attack1 (swing), Slam, CastQuick,
  CastTwoHand, Hit, Death, Roll, BowShot, Knockdown, GetUp, Drink;  from Warrior.glb: Attack2 (Sword_Attack);
  keyframed here: Attack3 (spin slash finisher), Dash, Stun, Wave, Cheer, Dance, Sit, Bow, Laugh, Point, Ride.
Collection "Base": BaseM_* and BaseF_* neutral bodies on the rig (for NPC builders to dress), hidden in renders.
"""
import math
import os
import sys

import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hero_lib as H  # noqa: E402

MX = H.MX
FPS = 30


# ------------------------------------------------------------------------------------------------ retarget
def depth(b):
    d = 0
    while b.parent:
        b = b.parent
        d += 1
    return d


def import_source(path):
    before = set(bpy.data.objects)
    acts_before = set(bpy.data.actions)
    bpy.ops.import_scene.gltf(filepath=path)
    objs = [o for o in bpy.data.objects if o not in before]
    arm = next(o for o in objs if o.type == "ARMATURE")
    acts = [a for a in bpy.data.actions if a not in acts_before]
    if arm.animation_data:
        for t in list(arm.animation_data.nla_tracks):
            arm.animation_data.nla_tracks.remove(t)
    return arm, objs, acts


def find_action(acts, name):
    for a in acts:
        if a.name == name:
            return a
    for a in acts:
        if a.name.split("_Armature")[0] == name or a.name.startswith(name + "_") or a.name.split(".")[0] == name:
            return a
    raise KeyError(name)


def retarget(tgt, src, sact, clip, in_place=True, trim=None, speed=1.0):
    """Bake `sact` (on armature src) onto tgt as action `clip` (rest-aligned world-space deltas)."""
    TW = tgt.matrix_world.copy()
    TWr = TW.to_quaternion()
    tb = sorted(tgt.data.bones, key=depth)
    trest = {b.name: (TW @ b.matrix_local).to_quaternion() for b in tb}
    t_hips_h = (TW @ tgt.data.bones[MX + "Hips"].head_local).z
    SWm = src.matrix_world.copy()
    srest = {b.name: (SWm @ b.matrix_local).to_quaternion() for b in src.data.bones}
    align = {}
    for b in tb:
        if b.name in srest:
            hd = trest[b.name] @ Vector((0, 1, 0))
            sd = srest[b.name] @ Vector((0, 1, 0))
            align[b.name] = hd.rotation_difference(sd)
    s_hips_rest = SWm @ src.data.bones[MX + "Hips"].head_local
    scale_h = t_hips_h / max(1e-4, s_hips_rest.z)
    H.set_action(src, sact)
    f0, f1 = H.frame_range(sact)
    if trim:
        f0, f1 = trim
    sc = bpy.context.scene
    sc.frame_set(f0)
    start_hips = SWm @ src.pose.bones[MX + "Hips"].head
    act = bpy.data.actions.new(clip)
    H.set_action(tgt, act)
    n_out = int(round((f1 - f0) / speed))
    for fo in range(n_out + 1):
        fs = f0 + fo * speed
        sc.frame_set(int(math.floor(fs)), subframe=fs - math.floor(fs))
        delta = {}
        for pb in src.pose.bones:
            wq = (SWm @ pb.matrix).to_quaternion()
            delta[pb.name] = wq @ srest[pb.name].inverted()
        hp = SWm @ src.pose.bones[MX + "Hips"].head
        off = (hp - s_hips_rest) * scale_h
        if in_place:
            drift = (hp - start_hips) * scale_h
            off.x -= drift.x
            off.y -= drift.y
        posed = {}
        for b in tb:
            pb = tgt.pose.bones[b.name]
            d = delta.get(b.name)
            if d is None:      # no source bone (Weapon / WeaponL): rigid on its parent
                d = Quaternion()
                if b.parent and b.parent.name in posed:
                    pass
            want_w = d @ align.get(b.name, Quaternion()) @ trest[b.name]
            if b.name not in srest and b.parent is not None:
                # follow the parent rigidly
                rel = b.parent.matrix_local.inverted() @ b.matrix_local
                M = posed[b.parent.name] @ rel
                posed[b.name] = M
                pb.rotation_mode = "QUATERNION"
                pb.rotation_quaternion = Quaternion()
                pb.keyframe_insert("rotation_quaternion", frame=fo)
                continue
            want_a = TWr.inverted() @ want_w
            rest = b.matrix_local
            if b.parent:
                rel = b.parent.matrix_local.inverted() @ rest
                pM = posed[b.parent.name]
                head = (pM @ rel).translation
            else:
                rel = rest
                pM = Matrix.Identity(4)
                head = TW.inverted() @ ((TW @ b.head_local) + off)
            M = Matrix.Translation(head) @ want_a.to_matrix().to_4x4()
            posed[b.name] = M
            basis = rel.inverted() @ pM.inverted() @ M
            loc, rot, _ = basis.decompose()
            pb.rotation_mode = "QUATERNION"
            pb.rotation_quaternion = rot
            pb.keyframe_insert("rotation_quaternion", frame=fo)
            if b.name == MX + "Hips":
                pb.location = loc
                pb.keyframe_insert("location", frame=fo)
    act.use_fake_user = True
    print("CLIP", clip, "frames", n_out + 1, "hips scale", round(scale_h, 3))
    return act


def sword_axis(src, objs):
    """The Myth hero sword's tip direction and hilt point in its RightHand's rest frame."""
    sword = next((o for o in objs if o.type == "MESH" and "sword" in o.name.lower()), None)
    if sword is None:
        return None
    src.data.pose_position = "REST"
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    ev = sword.evaluated_get(dg)
    me = ev.to_mesh()
    pts = [sword.matrix_world @ v.co for v in me.vertices]
    ev.to_mesh_clear()
    src.data.pose_position = "POSE"
    hand = src.matrix_world @ src.data.bones[MX + "RightHand"].matrix_local
    hp = hand.translation
    far = max(pts, key=lambda p: (p - hp).length)
    near = min(pts, key=lambda p: (p - hp).length)
    d = (far - hp)
    # the blade's axis: from the nearest point to the farthest one, projected away from the hand offset
    axis = (far - near).normalized()
    return hand.to_quaternion(), axis, d.length


# ------------------------------------------------------------------------------------------------ keyframed clips
def Q(*seq):
    """Rotation applied in sequence (armature axes, degrees): Q(("Y", 80), ("X", -30)) = Rx(-30) @ Ry(80)."""
    q = Quaternion()
    for ax, deg in seq:
        a = {"X": Vector((1, 0, 0)), "Y": Vector((0, 1, 0)), "Z": Vector((0, 0, 1))}[ax]
        q = Quaternion(a, math.radians(deg)) @ q
    return q


def mirror_seq(seq):
    return tuple((ax, deg if ax == "X" else -deg) for ax, deg in seq)


STAND = {
    "LeftArm": (("Y", 76), ("X", -6)),
    "LeftForeArm": (("Z", -18),),
    "Spine2": (("X", -2),),
}


def expand(pose):
    """Pose dict with Left* keys mirrored onto Right* where the Right one isn't given ("Both*" = both sides)."""
    out = {}
    for k, v in pose.items():
        if k.startswith("Both"):
            n = k[4:]
            out["Left" + n] = v
            out["Right" + n] = mirror_seq(v)
        else:
            out[k] = v
    out.pop("_asym", None)
    for k, v in list(out.items()):
        if k.startswith("Left") and ("Right" + k[4:]) not in out:
            out["Right" + k[4:]] = mirror_seq(v)
    return out


def key_pose(rig, frame, pose, hips=(0.0, 0.0, 0.0)):
    pose = expand(pose)
    for pb in rig.pose.bones:
        n = pb.name[len(MX):] if pb.name.startswith(MX) else pb.name
        R = pb.bone.matrix_local.to_quaternion()
        D = Q(*pose[n]) if n in pose else Quaternion()
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = R.inverted() @ D @ R
        pb.keyframe_insert("rotation_quaternion", frame=frame)
        if n == "Hips":
            pb.location = R.inverted() @ Vector(hips)
            pb.keyframe_insert("location", frame=frame)


def merge(*ds):
    out = {}
    for d in ds:
        out.update(d)
    return out


def new_clip(rig, name):
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    H.set_action(rig, act)
    return act


def author(rig):
    S = dict(STAND)
    out = []

    # ---- Attack3: crouch, spin once with the weapon arm out, land (finisher)
    a = new_clip(rig, "Attack3")
    crouch = merge(S, {"BothUpLeg": (("X", -25), ("Y", 0)), "BothLeg": (("X", 40),), "Spine": (("X", 12),),
                       "LeftArm": (("Y", 60), ("X", -20)), "RightArm": (("Y", -40), ("Z", 40)),
                       "RightForeArm": (("Z", 10),), "_asym": True, "LeftForeArm": (("Z", -50),)})
    out_arm = {"RightArm": (("Y", -5), ("Z", 20)), "RightForeArm": (("Z", 0),), "RightHand": (("X", 0),),
               "LeftArm": (("Y", 40), ("Z", 20)), "LeftForeArm": (("Z", -30),), "_asym": True}
    key_pose(rig, 0, merge(S, {}))
    key_pose(rig, 5, crouch, (0, 0, -0.10))
    for k, ang in enumerate((-90, -180, -270, -360)):
        p = merge(S, out_arm, {"Hips": (("Z", ang),), "Spine": (("X", 6),), "BothUpLeg": (("X", -12),),
                               "BothLeg": (("X", 18),)})
        key_pose(rig, 8 + k * 2, p, (0, 0, -0.05))
    key_pose(rig, 18, merge(S, {"Hips": (("Z", -360),), "Spine": (("X", 22),), "BothUpLeg": (("X", -35),),
                                "BothLeg": (("X", 55),), "RightArm": (("Y", -10), ("Z", 55)),
                                "RightForeArm": (("Z", 0),), "_asym": True}), (0, 0, -0.16))
    key_pose(rig, 30, merge(S, {"Hips": (("Z", -360),)}))
    out.append(a)

    # ---- Dash: brace, then a long low lean with the arms swept back (holds)
    a = new_clip(rig, "Dash")
    lean = merge(S, {"Hips": (("X", 14),), "Spine": (("X", 14),), "Spine1": (("X", 8),), "Neck": (("X", -12),),
                     "Head": (("X", -14),), "BothArm": (("Y", 66), ("X", 55)), "BothForeArm": (("Z", -15),),
                     "LeftUpLeg": (("X", -50),), "LeftLeg": (("X", 70),), "RightUpLeg": (("X", 28),),
                     "RightLeg": (("X", 45),), "_asym": True})
    lean["RightArm"] = mirror_seq(lean["LeftArm"])
    key_pose(rig, 0, merge(S, {"BothUpLeg": (("X", -20),), "BothLeg": (("X", 35),), "Spine": (("X", 10),)}),
             (0, 0, -0.09))
    key_pose(rig, 4, lean, (0, 0, -0.12))
    key_pose(rig, 14, lean, (0, 0, -0.12))
    out.append(a)

    # ---- Stun: dazed, head lolling round, swaying (loop 36)
    a = new_clip(rig, "Stun")
    for f in range(0, 37, 6):
        ph = 2 * math.pi * f / 36
        p = merge(S, {"Spine": (("X", 12), ("Y", 6 * math.sin(ph))), "Spine1": (("X", 6),),
                      "Neck": (("X", 10 + 8 * math.cos(ph)), ("Y", 12 * math.sin(ph))),
                      "Head": (("X", 8 + 8 * math.cos(ph)), ("Y", 14 * math.sin(ph))),
                      "BothArm": (("Y", 84), ("X", 4)), "BothForeArm": (("Z", -6),),
                      "BothUpLeg": (("X", -10),), "BothLeg": (("X", 18),)})
        key_pose(rig, f, p, (0.02 * math.sin(ph), 0, -0.05))
    out.append(a)

    # ---- Wave: right arm up, forearm waving (loop 30)
    a = new_clip(rig, "Wave")
    for f in range(0, 31, 5):
        w = math.sin(2 * math.pi * f / 15)
        p = merge(S, {"RightArm": (("Y", 50), ("X", -10)), "RightForeArm": (("Y", 40 + 22 * w),),
                      "RightHand": (("X", 0),), "Spine": (("Y", -4),), "Head": (("Y", 6), ("X", -4)), "_asym": True})
        key_pose(rig, f, p)
    out.append(a)

    # ---- Cheer: both fists up, hopping (loop 24)
    a = new_clip(rig, "Cheer")
    for f in range(0, 25, 3):
        ph = 2 * math.pi * f / 24
        up = max(0.0, math.sin(ph))
        p = merge(S, {"BothArm": (("Y", -55 - 10 * math.sin(2 * ph)), ("X", -15)), "BothForeArm": (("Z", -25),),
                      "Spine": (("X", -6),), "Head": (("X", -14),),
                      "BothUpLeg": (("X", -18 * (1 - up)),), "BothLeg": (("X", 30 * (1 - up)),)})
        key_pose(rig, f, p, (0, 0, 0.10 * up - 0.06 * (1 - up)))
    out.append(a)

    # ---- Dance: hip sway, arms alternating up (loop 40)
    a = new_clip(rig, "Dance")
    for f in range(0, 41, 4):
        ph = 2 * math.pi * f / 40
        s = math.sin(ph)
        p = merge(S, {"Hips": (("Y", 10 * s), ("Z", 12 * math.sin(ph / 1))),
                      "Spine": (("Y", -12 * s),), "Head": (("Y", 8 * s),),
                      "LeftArm": (("Y", 20 - 45 * s), ("X", -10)), "LeftForeArm": (("Z", -60),),
                      "RightArm": mirror_seq((("Y", 20 + 45 * s), ("X", -10))), "RightForeArm": (("Z", 60),),
                      "LeftUpLeg": (("X", -12 * max(0, s)),), "LeftLeg": (("X", 22 * max(0, s)),),
                      "RightUpLeg": (("X", -12 * max(0, -s)),), "RightLeg": (("X", 22 * max(0, -s)),), "_asym": True})
        key_pose(rig, f, p, (0.04 * s, 0, -0.03 * abs(s)))
    out.append(a)

    # ---- Sit: sit down on the ground, legs out, leaning back on the hands (In 0-15, hold)
    a = new_clip(rig, "Sit")
    sit = merge(S, {"BothUpLeg": (("X", -88), ("Y", 0)), "LeftUpLeg": (("X", -88), ("Z", 8)),
                    "RightUpLeg": (("X", -88), ("Z", -8)), "BothLeg": (("X", 22),), "BothFoot": (("X", -10),),
                    "Spine": (("X", -12),), "Head": (("X", 6),), "BothArm": (("Y", 72), ("X", 30)),
                    "BothForeArm": (("Z", -4),), "_asym": True})
    sit["RightUpLeg"] = (("X", -88), ("Z", -8))
    sit["RightLeg"] = (("X", 22),)
    sit["RightFoot"] = (("X", -10),)
    sit["RightArm"] = mirror_seq(sit["LeftArm"])
    sit["RightForeArm"] = mirror_seq(sit["LeftForeArm"])
    key_pose(rig, 0, S)
    key_pose(rig, 8, merge(S, {"BothUpLeg": (("X", -70),), "BothLeg": (("X", 100),), "Spine": (("X", 25),)}),
             (0, 0.05, -0.45))
    key_pose(rig, 16, sit, (0, 0.10, -0.80))
    key_pose(rig, 40, sit, (0, 0.10, -0.80))
    out.append(a)

    # ---- Ride: seated astride, knees forward and out, reins held forward (loop 30, a gentle bob)
    a = new_clip(rig, "Ride")
    for f in range(0, 31, 5):
        b = math.sin(2 * math.pi * f / 30)
        p = merge(S, {"LeftUpLeg": (("X", -72), ("Y", -24)), "LeftLeg": (("X", 80),), "LeftFoot": (("X", -10),),
                      "Spine": (("X", 6 + 3 * b),), "BothArm": (("Y", 68), ("X", -38)), "BothForeArm": (("Z", -48),),
                      "Head": (("X", -4 - 2 * b),)})
        key_pose(rig, f, p, (0, 0.06, -0.38 + 0.02 * b))
    out.append(a)

    # ---- Bow: a deep bow and back up (one-shot 60)
    a = new_clip(rig, "Bow")
    bowp = merge(S, {"Spine": (("X", 26),), "Spine1": (("X", 18),), "Spine2": (("X", 8),), "Neck": (("X", 10),),
                     "Head": (("X", 8),), "LeftArm": (("Y", 80), ("X", -12)), "LeftForeArm": (("Z", -70),),
                     "RightArm": mirror_seq((("Y", 84), ("X", 8))), "RightForeArm": (("Z", 10),), "_asym": True})
    key_pose(rig, 0, S)
    key_pose(rig, 14, bowp)
    key_pose(rig, 40, bowp)
    key_pose(rig, 58, S)
    out.append(a)

    # ---- Laugh: leaning back, hands on the belly, shaking (loop 20)
    a = new_clip(rig, "Laugh")
    for f in range(0, 21, 2):
        sh = math.sin(2 * math.pi * f / 10)
        p = merge(S, {"Spine": (("X", -10 - 3 * sh),), "Spine1": (("X", -6),), "Head": (("X", -16 - 4 * sh),),
                      "BothArm": (("Y", 70), ("X", -28)), "BothForeArm": (("Z", -95),), "BothHand": (("X", 10),)})
        key_pose(rig, f, p, (0, 0, 0.008 * sh))
    out.append(a)

    # ---- Point: right arm straight forward (one-shot 50, holds the point)
    a = new_clip(rig, "Point")
    pt = merge(S, {"RightArm": (("Y", -8), ("Z", 78)), "RightForeArm": (("Z", 4),), "Spine": (("Y", -10),),
                   "Head": (("Y", -6),), "_asym": True})
    key_pose(rig, 0, S)
    key_pose(rig, 8, pt)
    key_pose(rig, 40, pt)
    key_pose(rig, 50, S)
    out.append(a)
    return out


# ------------------------------------------------------------------------------------------------ main
def add_weapon_bones(rig, axis_local, along=0.078, palm=0.022):
    """Weapon / WeaponL leaf bones in the fists, +Y along the grip axis (axis_local: in RightHand's rest frame)."""
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    eb = rig.data.edit_bones
    for side, s in (("Right", 1), ("Left", -1)):
        hand = eb[MX + side + "Hand"]
        hm = rig.data.bones[MX + side + "Hand"].matrix_local
        p = hm @ Vector((0, along, palm))
        ax = hm.to_quaternion() @ Vector(axis_local)
        if s < 0:
            ax = Vector((-ax.x, ax.y, ax.z))
            # mirror the right grip axis across X onto the left hand (in world)
            hr = rig.data.bones[MX + "RightHand"].matrix_local
            axr = hr.to_quaternion() @ Vector(axis_local)
            ax = Vector((-axr.x, axr.y, axr.z))
        b = eb.new(MX + ("Weapon" if s > 0 else "WeaponL"))
        b.head = p
        b.tail = p + ax.normalized() * 0.12
        b.align_roll(hm.to_quaternion() @ Vector((0, 0, 1)))
        b.parent = hand
    bpy.ops.object.mode_set(mode="OBJECT")


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.fps = FPS
    sc.unit_settings.system = "METRIC"
    L = H.load()
    L["MAT"] = L["make_palette"]()
    rig = L["build_rig"](L["new_coll"]("Rig"))
    rig.name = "HeroRig"
    rig.data.name = "HeroRig"

    src, objs, acts = import_source(H.HERO_GLB)
    sa = sword_axis(src, objs)
    if sa:
        hq, axis_w, length = sa
        # tip direction in the source hand's frame, carried to ours through the rest alignment
        tb = rig.data.bones[MX + "RightHand"]
        trest = tb.matrix_local.to_quaternion()
        srest = hq
        hd = trest @ Vector((0, 1, 0))
        sd = srest @ Vector((0, 1, 0))
        align = hd.rotation_difference(sd)
        axis_local = (align @ trest).inverted() @ axis_w
        print("GRIP_AXIS", tuple(round(x, 3) for x in axis_local), "sword length", round(length, 3))
    else:
        axis_local = Vector((1, 0, 0))
        print("GRIP_AXIS default (no sword mesh)")
    rig["grip_axis"] = list(axis_local)
    add_weapon_bones(rig, axis_local)

    CL = [("Idle", "idle", None, 1.0), ("Walk", "walk_fwd", None, 1.0), ("Run", "run_fwd", None, 1.0),
          ("Attack1", "swing", None, 1.0), ("Slam", "slam", None, 1.0), ("CastQuick", "cast_quick", None, 1.0),
          ("CastTwoHand", "cast_two_hand", None, 1.0), ("Hit", "hit", None, 1.0), ("Death", "death", None, 1.0),
          ("Roll", "roll", None, 1.0), ("BowShot", "bow_shot", None, 1.0), ("Knockdown", "knockdown", None, 1.0),
          ("GetUp", "getup", None, 1.0), ("Drink", "drink", None, 1.0)]
    for clip, name, trim, speed in CL:
        retarget(rig, src, find_action(acts, name), clip, in_place=(clip not in ("Death", "Knockdown")), trim=trim,
                 speed=speed)
    for o in objs:
        bpy.data.objects.remove(o, do_unlink=True)
    for a in acts:
        bpy.data.actions.remove(a)

    src, objs, acts = import_source(H.WARRIOR_GLB)
    retarget(rig, src, find_action(acts, "Sword_Attack"), "Attack2")
    for o in objs:
        bpy.data.objects.remove(o, do_unlink=True)
    for a in acts:
        bpy.data.actions.remove(a)

    for a in author(rig):
        print("CLIP", a.name, "frames", H.frame_range(a)[1] + 1, "(keyframed)")

    # neutral base bodies for other builders to dress (hidden)
    base = L["new_coll"]("Base")
    H.set_action(rig, None)
    for b in rig.pose.bones:
        b.rotation_mode = "QUATERNION"
        b.rotation_quaternion = Quaternion()
        b.location = Vector()
    L["HP"].clear()
    L["HP"].update(L["HEAD_MID"])
    objs = list(L["build_base_body"](base, rig, "BaseM", dict(L["BODY_M"])))
    L["HP"].clear()
    L["HP"].update(L["HEAD_F"])
    objs += list(L["build_base_body"](base, rig, "BaseF", dict(L["BODY_M"], female=True, skin="skin_tan")))
    for o in objs:
        L["limit_weights"](o, 4)
    for i, o in enumerate(objs):
        o.location.x += 0.0
    base.hide_render = True
    base.hide_viewport = True
    H.set_action(rig, bpy.data.actions["Idle"])
    sc.frame_start, sc.frame_end = 0, 226
    bpy.ops.wm.save_as_mainfile(filepath=H.BASE_BLEND)
    print("ACTIONS", sorted(a.name for a in bpy.data.actions))
    print("WROTE", H.BASE_BLEND)


main()
