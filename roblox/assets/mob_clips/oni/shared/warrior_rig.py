"""Import the player model (myth-arpg/models/player/Warrior.glb, read-only) into
the open scene and play actions on it via NLA. Used as the player or as an
enemy stand-in by the toon build scripts.

    import warrior_rig as wr
    arm, parts = wr.load(scene)                 # import once, apply fixes
    wr.play(arm, [("Sword_Idle", 1, 40)], "BLS")  # NLA strips (action, start, end)
    wr.face(v)                                  # Z rotation so the model faces v

Known fixes (also in shadowstep_toon/zeus_blink_toon):
  - the glTF import gives the leaf hand bone a ~2.2 m tail and Blender parents
    the sword at the bone tail -> move the sword back to the joint
  - a stray helper "Icosphere" ships in the glb -> hidden
  - armature scale MODEL_SCALE -> ~1.8 m tall; model forward is -X
"""
import math

import bpy

WARRIOR = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\myth-arpg\models\player\Warrior.glb"
MODEL_SCALE = 0.019


def load(scene):
    arm = bpy.data.objects.get("Armature")
    if arm is None:
        win = bpy.context.window_manager.windows[0]
        area = next((a for a in win.screen.areas if a.type == "VIEW_3D"), None) or max(win.screen.areas, key=lambda a: a.width * a.height)
        area.type = "VIEW_3D"
        region = next(r for r in area.regions if r.type == "WINDOW")
        with bpy.context.temp_override(window=win, area=area, region=region, scene=scene, view_layer=win.view_layer):
            bpy.ops.import_scene.gltf(filepath=WARRIOR)
        arm = bpy.data.objects["Armature"]
    ico = bpy.data.objects.get("Icosphere")
    if ico:
        ico.hide_render = True
        ico.hide_set(True)
    sword = bpy.data.objects.get("Sword")
    if sword and not sword.get("wr_fixed"):
        sword.location.y -= arm.data.bones["mixamorig:RightHand"].length
        sword["wr_fixed"] = True
    arm.scale = (MODEL_SCALE,) * 3
    parts = [o for o in bpy.data.objects if o.parent == arm and o.type == "MESH" and o.get("wr_copy") is None]
    return arm, parts


def play(arm, strips, prefix):
    """strips: [(action_name, start_frame, n_frames_or_None, repeat)] played back to back."""
    ad = arm.animation_data or arm.animation_data_create()
    for t in list(ad.nla_tracks):
        ad.nla_tracks.remove(t)
    tr = ad.nla_tracks.new()
    tr.name = f"{prefix}_Anim"
    for i, st in enumerate(strips):
        name, start = st[0], st[1]
        act = bpy.data.actions[name]
        s = tr.strips.new(f"{prefix}_{i}", int(start), act)
        if len(st) > 2 and st[2]:
            s.action_frame_start, s.action_frame_end = 1, st[2]
        if len(st) > 3 and st[3]:
            s.repeat = st[3]
        s.extrapolation = "HOLD"
    return tr


def face(v):
    """Z rotation so the model (forward -X in its own space) faces direction v."""
    return math.atan2(v.y, v.x) + math.pi
