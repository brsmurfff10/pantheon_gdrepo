"""COPY of myth_gamedev/vfx/mobs_ref/export_mobs.py for Pantheon Trials: exports ONLY the golem, from
golem_extra.blend in this folder, with the shipped roles (idle/walk/run/attack/death) + the extra clips
(slam/shockwave/summon/roar/hit/spawn), to golem_extra.glb (+ .json, mats/) in this folder. Nothing is
written inside myth_gamedev (the shared godot_export.py / shader_share.py there are only read).

  blender -b --factory-startup --python scripts/export_extra.py

Original docstring:
Batch export of the raid mobs (vfx/mob_<name>_toon/<name>_toon.blend) into the game.

  blender -b --python vfx/mobs_ref/export_mobs.py -- [mob_id ...]       (no ids = all)

Per mob, from its review layout (one station per clip, each with its own copy of the rig):
  - keeps ONE rig (the Idle station's) + every mesh under / skinned to it; everything else in
    the file (other stations, labels, player stand-ins, attack/death effects, Movers) is deleted
  - turns the mob to face the game's forward (Blender -Y = glTF +Z), using where the player
    stand-in stands in its attack station
  - maps the clip Actions to the pipeline roles (MobDefs.CLIPS): idle, walk (=roam), run (=move),
    attack, attack2, death, death2 -- renamed so the .glb's animations carry the role names
  - Mammon lessons: root drift stripped from loops (in place), death clips checked for a
    stand-back-up / duplicated take at the end, attack impact frames measured
  - node materials -> Godot shaders with vfx/shared/godot_export.py's translator (lit, so they
    darken at night); the armature's custom props (ash / erode / stone ...) are sampled per clip
    into the .json (phase 2 drives them), their idle values are the constants
Writes myth-arpg/assets/models/mobs/<id>/<id>.glb + <id>.json + mats/*.gdshader, and prints a
report line per mob (MOBREPORT ...)."""
import bpy, os, sys, json, math, re
from mathutils import Vector, Matrix, Quaternion

WORK = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))      # .../roblox/assets/mob_clips/golem
VFX = r"C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx"                # READ-ONLY (shared translator source)
GAME = os.path.join(WORK, "_godot")                                         # shader_share templates land here, not in myth-arpg
FPS = 30

## id -> folder, rig (the Idle station's), clip role -> Action name
def std(folder, pfx, rig, extra=None, attack_rig=None):
    c = {"idle": pfx + "_idle", "walk": pfx + "_roam", "run": pfx + "_move", "attack": pfx + "_attack", "death": pfx + "_death"}
    c.update(extra or {})
    return {"folder": folder, "rig": rig, "clips": c, "attack_rig": attack_rig or rig.replace("Idle", "Attack")}

MOBS = {
    "lemure": std("mob_lemure_toon", "lemure", "LEM_Idle"),
    "hellspawn": std("mob_hellspawn_toon", "hellspawn", "HSP_Idle"),
    "hellspawn_v2": std("mob_hellspawn_toon", "hellspawn", "HSP_V2Idle", {"attack": "hellspawn_attack2", "death": "hellspawn_death2"}, "HSP_Attack2"),
    "gello": std("mob_gello_toon", "gello", "GEL_Idle"),
    "cacodemon": std("mob_cacodemon_toon", "cacodemon", "CAC_Idle"),
    "hecate": std("mob_hecate_apostle_toon", "hecate_v1", "HEC_Idle_Rig"),
    "hecate_v2": std("mob_hecate_apostle_toon", "hecate_v2", "HEC_V2Idle_Rig", {"attack": "hecate_v2_attack2"}, "HEC_V2Attack2_Rig"),
    "empusa": std("mob_empusa_toon", "empusa", "EMP_Idle_Rig"),
    "erinyes": std("mob_erinyes_toon", "erinyes", "ERI_Idle_Rig"),
    "keres": std("mob_keres_toon", "keres", "KER_Idle_Rig"),
    "satyr": std("mob_satyr_toon", "satyr", "SAT_Idle_Rig"),
    "gorgon": std("mob_gorgon_toon", "gorgon", "GOR_Idle_Rig"),
    "lamia": std("mob_lamia_toon", "lamia", "LAM_Idle_Rig"),
    "nymph": std("mob_nymph_toon", "nymph", "NYM_Idle_Rig"),
    "chthonic_spirit": std("mob_chthonic_spirit_toon", "chthonic_spirit", "CHS_Idle_Rig"),
    "imp": std("mob_imp_toon", "imp", "IMP_Idle_Rig"),
    "eurynomos": std("mob_eurynomos_toon", "eurynomos", "EUR_Idle_Rig"),
    "abishai": std("mob_abishai_toon", "abishai", "ABI_Idle_Rig"),
}
## batch 2 (2026-11-03)
for _id, _p, _extra in [
    ("stymphalian_bird", "STY", None), ("talos_fragment", "TAL", None), ("myrmidon_ant", "ANT", None),
    ("harpy", "HAR", {"attack2": "harpy_attack2"}), ("shade", "SHD", {"ghost": "shade_state_ghost", "solid": "shade_state_solid"}),
    ("python_spawn", "PYS", None), ("mummified_priest", "MUM", None), ("mara", "MAR", None), ("gallu", "GAL", None),
    ("pazuzu_locust", "PZL", None), ("gashadokuro", "GSH", None), ("rusalka", "RUS", {"attack2": "rusalka_attack2"}),
    ("fomorian", "FOM", None), ("spartoi", "SPA", {"emerge": "spartoi_spawn"}),
    ("cerberus_whelp", "CER", {"attack": "cerberus_whelp_attack_fire", "attack2": "cerberus_whelp_attack_frost", "attack3": "cerberus_whelp_attack_poison"}),
    ("chimera_cub", "CHI", {"attack2": "chimera_cub_attack2", "attack3": "chimera_cub_attack3"}),
    ("ammit_hound", "AMT", {"devour": "ammit_hound_devour"}), ("scarab_swarm", "SCB", {"split": "scarab_swarm_split"}),
    ("draugr", "DRG", {"attack2": "draugr_attack2", "revive": "draugr_revive", "death_final": "draugr_death_final"}),
    ("kappa", "KAP", {"stunned": "kappa_stunned"}),
]:
    MOBS[_id] = std("mob_%s_toon" % _id, _id, "%s_Idle_Rig" % _p, _extra)
## batch 3 (2026-11-03)
for _id, _p, _extra in [
    ("hydra_spawn", "HYD", {"decapitate": "hydra_spawn_decapitate", "cauterize": "hydra_spawn_cauterize"}),
    ("minotaur_calf", "MIN", {"attack2": "minotaur_calf_attack2", "stunned": "minotaur_calf_stunned"}),
    ("jorogumo", "JOR", {"attack2": "jorogumo_attack2"}), ("golem", "GOL", None),
    ("nuckelavee", "NUC", {"aura": "nuckelavee_aura", "hurt_water": "nuckelavee_hurt_water"}),
    ("ifrit", "IFR", {"teleport": "ifrit_teleport"}), ("ahuizotl", "AHU", {"emerge": "ahuizotl_ambush"}),
    ("tikbalang", "TIK", None), ("banshee", "BAN", None),
    ("manticore", "MAN", {"retreat": "manticore_retreat", "attack2": "manticore_attack2"}),
]:
    MOBS[_id] = std("mob_%s_toon" % _id, _id, "%s_Idle_Rig" % _p, _extra)
## batch 4 (2026-11-04): exactly 5 clips each (idle/roam/move/attack/death)
for _id, _p in [
    ("skeletal_hoplite", "SKH"), ("siren", "SIR"), ("cyclops_youth", "CYC"), ("centaur_raider", "CEN"),
    ("lycaon_wolf", "LYC"), ("bronze_bull", "BUL"), ("anubite_jackal", "ANU"), ("serpopard", "SRP"),
    ("sand_wraith", "SWR"), ("fenrir_pup", "FNR"), ("troll", "TRL"), ("dokkalfr", "DKA"), ("naga_guard", "NAG"),
    ("rakshasa", "RAK"), ("kappa_elder", "KPE"), ("kamaitachi", "KMT"), ("chupacabra", "CHU"),
    ("tzitzimitl", "TZI"), ("bog_body", "BOG"), ("domovoi_shade", "DOM"), ("basilisk", "BAS"),
    ("mimic_pithos", "MIM"), ("cockatrice", "COC"), ("lernaean_leech", "LEE"), ("wraith_hoplite", "WRH"),
    ("tengu", "TEN"), ("oni", "ONI"), ("nian", "NIA"), ("jiangshi", "JSH"), ("wendigo_husk", "WDH"),
    ("bunyip", "BUN"), ("mares_of_diomedes", "MOD"),
]:
    MOBS[_id] = std("mob_%s_toon" % _id, _id, "%s_Idle_Rig" % _p)
BATCH4 = [k for k in MOBS][-32:]
## bosses built in the mob style (2026-11-04): own folder/.blend, faces +X (no player stand-in),
## every clip in place (BossEnemy moves him; his casts must not drift then snap back)
MOBS["lucifer"] = {"folder": "lucifer_character_toon", "blend": "lucifer_toon.blend", "rig": "LUC_Idle_Rig", "attack_rig": "LUC_Attack_Rig",
                   "fwd": (1, 0, 0), "strip_all": True,
                   "clips": {r: "lucifer_" + r for r in ("idle", "run", "attack", "pyrokinesis", "chronokinesis", "heavenly_spear", "necromancy",
                                                         "omnipresence", "transition_stoop", "transition_hold", "transition_rise", "seated_idle",
                                                         "intro", "death")}}
## the boss character kits (2026-11-05, vfx/bosses_ref/INTEGRATION_PROMPT.md): every <boss>_<clip>
## Action is a clip (role = <clip>), minus the review / staging-only ones; per-kit exceptions from
## each kit's README row (strip_all off for Leviathan + Icarus, Orias' death keeps its roll).
BOSS_SKIP = re.compile(r"_(look\d*|lookidle\d+|lookref|ref_pose|\w+_station|attack_missdemo|warp_image\d+|mirror_ill\d+|mirror_copy\d+|immortal_demo)$")
for _id, _p, _over in [
    ("asmodeus", "ASD", None), ("leviathan", "LVT", {"strip_all": False}), ("beelzebub", "BZB", None),
    ("satan", "STN", None), ("belphegor", "BPG", None),
    ("plutus", "PLU", {"attack_rig": "PLU_Smack_Rig"}), ("king_midas", "KMD", None), ("wendigo", "WDG", None),
    ("icarus", "ICR", {"strip_all": False}), ("vassago", "VSG", None), ("orias", "ORS", {"strip_except": ["death"]}),
    ("dis", "DSP", None), ("naamah", "NAH", None), ("aphrodite", "APR", None), ("belial", "BLL", None),
    ("baal", "BTY", None), ("chemoth", "CMH", None), ("atlach_nacha", "ANC", None), ("moloch", "MLC", None),
    ("cain", "CFM", None), ("andras", "ADR", None), ("theokoles", "TKL", None), ("zodd", "ZDT", None),
    ("titivilus", "TTV", None), ("astaroth", "ASR", None), ("pluto", "PTO", None),
]:
    MOBS[_id] = {"folder": _id + "_character_toon", "blend": _id + "_toon.blend", "rig": _p + "_Idle_Rig",
                 "attack_rig": _p + "_Attack_Rig", "fwd": (1, 0, 0), "strip_all": True, "boss_kit": True, "clips": {}}
    MOBS[_id].update(_over or {})
for v in ("Black", "Blue", "Green", "White"):
    MOBS["abishai_" + v.lower()] = std("mob_abishai_toon", "abishai", "ABI_Variants%s_Rig" % v, None, "ABI_Attack_Rig")
LOOPS = ("idle", "walk", "run")

## Pantheon Trials: only the golem, with the extra clips, from this folder's blend, into this folder
EXTRA_ROLES = ("slam", "shockwave", "summon", "roar", "hit", "spawn")
MOBS = {"golem": std("mob_golem_toon", "golem", "GOL_Idle_Rig", {r: "golem_" + r for r in EXTRA_ROLES})}
MOBS["golem"].update({"blend_path": os.path.join(WORK, "golem_extra.blend"), "out_dir": WORK, "out_name": "golem_extra"})
todo = ["golem"]

## the material translator from the shared effect exporter (node tree -> Godot shader)
_src = open(os.path.join(VFX, "shared", "godot_export.py"), encoding="utf-8").read()
sys.path.insert(0, os.path.join(VFX, "shared"))
import shader_share  # noqa: E402  (shared shader templates, see vfx/shared/shader_share.py)
_TX_SRC = _src[_src.index("# ------------------------------------------------------------------ scene light"):_src.index("INST_INDEX = {}\nmaterials = {}")]


def fcurves(a):
    out = []
    if not a.layers:
        return out
    for st in a.layers[0].strips:
        for sl in a.slots:
            cb = st.channelbag(sl)
            if cb:
                out.extend(cb.fcurves)
    return out


def channelbag(a):
    st = a.layers[0].strips[0]
    return st.channelbag(a.slots[0])


def descendants(o):
    out = []
    for c in o.children:
        out.append(c)
        out.extend(descendants(c))
    return out


def safe(n):
    return re.sub(r"[^A-Za-z0-9_]", "_", n)


def merge_parts(rig, parts, kp=None):
    """All of the rig's meshes -> one mesh skinned to the rig (modifiers applied, rest pose).
    kp: sample_keyed_parts()' parts -- each bakes at its bind pose, skinned to its own bone."""
    if len(parts) < 2:
        return None
    rig.data.pose_position = "REST"
    bpy.context.view_layer.update()
    kp_of = {e["obj"]: e for e in (kp or {}).values() if e.get("kp_bone")}
    for o, e in kp_of.items():
        o.matrix_world = rig.matrix_world @ rig.data.bones[e["bone"]].matrix_local @ e["ref"]
    bpy.context.view_layer.update()
    root = next((b.name for b in rig.data.bones if b.parent is None), rig.data.bones[0].name)
    made = []
    for o in parts:
        # which bone carries it: its own bone parent, or the nearest bone-parented ancestor
        bone, a = None, o
        while a is not None and a is not rig:
            if a.parent is rig and a.parent_type == "BONE":
                bone = a.parent_bone
                break
            a = a.parent
        skinned = any(m.type == "ARMATURE" and m.object == rig for m in o.modifiers)
        for m in o.modifiers:
            if m.type == "ARMATURE":
                m.show_viewport = False                  # evaluate the undeformed shape
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(o.evaluated_get(dg), preserve_all_data_layers=True, depsgraph=dg)
        mw = o.matrix_world.copy()
        ob = bpy.data.objects.new(o.name + "_m", me)
        bpy.context.scene.collection.objects.link(ob)
        ob.matrix_world = mw
        for vg in o.vertex_groups:
            ob.vertex_groups.new(name=vg.name)
        if o in kp_of:                                    # a keyed part: on its own bone
            bone = kp_of[o]["kp_bone"]
        if not skinned:                                   # rigid: all of it on its bone
            vg = ob.vertex_groups.get(bone or root) or ob.vertex_groups.new(name=bone or root)
            vg.add(list(range(len(me.vertices))), 1.0, "REPLACE")
        made.append(ob)
    for o in parts:
        bpy.data.objects.remove(o, do_unlink=True)
    for ob in made:
        ob.parent = rig
        ob.matrix_parent_inverse = rig.matrix_world.inverted()
    bpy.ops.object.select_all(action="DESELECT")
    for ob in made:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = made[0]
    bpy.ops.object.join()
    body = bpy.context.view_layer.objects.active
    body.name = "Body"
    mod = body.modifiers.new("Armature", "ARMATURE")
    mod.object = rig
    rig.data.pose_position = "POSE"
    return body


## KEYED PARTS (2026-11-05): a rigid part riding a bone whose OWN object keys move / turn / scale it
## (Baal's bolt variants + dropped mace, Dis's Iron Fortress plates cracking off, Moloch's furnace doors,
## Wendigo's regen heart ...) used to lose those keys (the merge bakes one mesh on its bone, so it froze
## at whatever scale the scene frame left it -- often 0). Now each such part gets a bone of its own under
## its carrier bone, and every clip keys that bone from the part's motion on the clip's own station.
## Glow coats (*_Coat) are left out: the game draws its own model glow.
KP_SKIP = re.compile(r"_Coat(\.\d+)?$")
KP_PATHS = ("location", "rotation_euler", "rotation_quaternion", "scale")


def _has_xf_keys(o):
    ad = o.animation_data
    if not ad or not ad.action:
        return False
    try:
        fcs = list(ad.action.fcurves)
    except Exception:
        fcs = [fc for l in ad.action.layers for st in l.strips for cb in st.channelbags for fc in cb.fcurves]
    return any(fc.data_path in KP_PATHS for fc in fcs)


def _suffix(o, srig):
    return o.name[len(srig.name) + 1:] if o.name.startswith(srig.name + "_") else o.name


def _rigid_on_bone(o, srig):
    return (o.type == "MESH" and o.parent is srig and o.parent_type == "BONE" and o.parent_bone in srig.pose.bones
            and not any(m.type == "ARMATURE" for m in o.modifiers))


def _bone_rel(srig, o):
    """the part's transform relative to its carrier bone's posed frame (station space)."""
    pb = srig.pose.bones[o.parent_bone]
    return (srig.matrix_world @ pb.matrix).inverted_safe() @ o.matrix_world


def sample_keyed_parts(clips, rig, keep):
    """-> {suffix: {"obj": the export rig's part (a copy when only a station has it), "bone": carrier,
    "samples": {role: [Matrix per frame] or None}, "ref": bind pose}}. Runs while the stations exist."""
    sc = bpy.context.scene
    stations = {}
    for role, a in clips.items():
        st = station_of(a, rig)
        if st:
            stations[role] = st
    kp = {}
    for srig in [rig] + [s[0] for s in stations.values()]:
        for o in descendants(srig):
            if _rigid_on_bone(o, srig) and _has_xf_keys(o) and not KP_SKIP.search(o.name):
                kp.setdefault(_suffix(o, srig), {"bone": o.parent_bone, "src": o, "srig": srig})
    if not kp:
        return {}
    own = {_suffix(o, rig): o for o in descendants(rig) if _rigid_on_bone(o, rig)}
    for sfx, e in kp.items():
        e["station_only"] = sfx not in own
        if sfx in own:
            e["obj"] = own[sfx]
        else:                                               # bring the station's part onto the export rig
            c = e["src"].copy()
            c.animation_data_clear()
            c.name = rig.name + "_" + sfx
            for col in rig.users_collection:
                col.objects.link(c)
            c.parent = rig
            c.parent_type = "BONE"
            c.parent_bone = e["bone"]
            keep.add(c)
            e["obj"] = c
        e["samples"] = {}
    for role, (srig, s0) in stations.items():
        a = clips[role]
        f0, f1 = int(a.frame_range[0]), int(a.frame_range[1])
        here = {}
        for o in descendants(srig):
            sfx = _suffix(o, srig)
            if sfx in kp and _rigid_on_bone(o, srig):
                here[sfx] = o
        tr = {sfx: [] for sfx in here}
        for f in range(f0, f1 + 1):
            sc.frame_set(s0 + f - f0)
            for sfx, o in here.items():
                tr[sfx].append(_bone_rel(srig, o).copy())
        for sfx in kp:
            kp[sfx]["samples"][role] = tr.get(sfx)
    # the bind pose of each part: its largest-scale sample (a part hidden at rest still has a shape)
    for sfx, e in kp.items():
        best, bs = None, -1.0
        for tr in e["samples"].values():
            for m in tr or ():
                v = abs(m.to_3x3().determinant())
                if v > bs:
                    best, bs = m, v
        if best is None or bs < 1e-9:
            sc.frame_set(1)
            best = _bone_rel(e["srig"], e["src"])
            l_, r_, s_ = best.decompose()
            best = Matrix.LocRotScale(l_, r_, Vector((1, 1, 1)))
        e["ref"] = best.copy()
    return kp


def build_keyed_part_bones(rig, clips, kp):
    """a bone per keyed part (rest = carrier rest @ the part's bind pose, unscaled) + its keys in every clip."""
    if not kp:
        return
    bpy.ops.object.select_all(action="DESELECT")
    rig.hide_set(False)
    rig.hide_viewport = False
    rig.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    eb = rig.data.edit_bones
    for sfx, e in kp.items():
        l_, r_, _s = e["ref"].decompose()
        ref_n = Matrix.LocRotScale(l_, r_, Vector((1, 1, 1)))
        name = "kp_" + re.sub(r"[^A-Za-z0-9_]", "_", sfx)
        b = eb.new(name)
        par = eb[e["bone"]]
        M = par.matrix @ ref_n
        b.head = M.translation
        b.tail = M.translation + M.to_3x3() @ Vector((0, 0.05, 0))
        b.align_roll(M.to_3x3() @ Vector((0, 0, 1)))
        b.parent = par
        b.use_connect = False
        b.use_deform = True
        e["kp_bone"] = name
    bpy.ops.object.mode_set(mode="OBJECT")
    for e in kp.values():
        # the bone's rest as Blender stored it (roll rounding): re-derive the unscaled bind from it
        bone = rig.data.bones[e["kp_bone"]]
        par = rig.data.bones[e["bone"]]
        e["ref_n"] = par.matrix_local.inverted() @ bone.matrix_local
        rig.pose.bones[e["kp_bone"]].rotation_mode = "QUATERNION"
    for role, a in clips.items():
        cb = channelbag(a)
        f0, f1 = int(a.frame_range[0]), int(a.frame_range[1])
        n = f1 - f0 + 1
        for e in kp.values():
            tr = e["samples"].get(role)
            ref, ref_n = e["ref"], e["ref_n"]
            fix = ref_n.inverted() @ ref                    # the (scaled) bind relative to the bone's rest
            keys = []
            for i in range(n):
                if tr:
                    rel = tr[min(i, len(tr) - 1)]
                elif e["station_only"]:
                    rel = None                              # a station's own part: hidden in the other clips
                else:
                    rel = ref
                if rel is None or abs(rel.to_3x3().determinant()) < 1e-9:
                    loc = rel.translation if rel is not None else ref.translation
                    basis = ref_n.inverted() @ Matrix.Translation(loc) @ Matrix.Translation(-ref.translation) @ ref_n
                    rot = keys[-1][1].copy() if keys else Quaternion()
                    keys.append((basis.translation.copy(), rot, Vector((0, 0, 0))))
                    continue
                basis = ref_n.inverted() @ rel @ fix.inverted()
                l_, r_, s_ = basis.decompose()
                if keys and r_.dot(keys[-1][1]) < 0:
                    r_.negate()
                keys.append((l_, r_, s_))
            pbn = e["kp_bone"]
            for prop, cnt, ix in (("location", 3, 0), ("rotation_quaternion", 4, 1), ("scale", 3, 2)):
                dp = 'pose.bones["%s"].%s' % (pbn, prop)
                for c in range(cnt):
                    fc = cb.fcurves.new(dp, index=c, group_name=pbn)
                    fc.keyframe_points.add(n)
                    for i, k in enumerate(keys):
                        pt = fc.keyframe_points[i]
                        pt.co = (f0 + i, k[ix][c])
                        pt.interpolation = "CONSTANT" if prop == "scale" else "LINEAR"
                    fc.update()


def station_of(a, rig):
    """The armature that plays action `a` in the review layout, with the scene frames it plays at."""
    best = None
    for o in bpy.data.objects:
        if o.type != "ARMATURE" or "Player" in o.name or not o.animation_data:
            continue
        ad = o.animation_data
        hit = None
        if ad.action == a:
            hit = (o, int(a.frame_range[0]))
        for t in ad.nla_tracks:
            for st in t.strips:
                if st.action == a and not t.mute:
                    hit = (o, int(st.frame_start))
        if hit and (best is None or hit[0] is not rig):
            best = hit
    return best


def sample_mat_props(clips, rig):
    """Per clip, the props each material's shader reads (ash / erode / stone_h / hide ...), sampled on
    that clip's own station parts as the scene plays (their drivers off the station rig, or their
    own object keys) -- the parts merge into one mesh, so a material takes its largest part's value."""
    sc = bpy.context.scene
    out = {}
    for role, a in clips.items():
        st = station_of(a, rig)
        if not st:
            continue
        srig, s0 = st
        parts = [o for o in descendants(srig) if o.type == "MESH"]
        for o in bpy.data.objects:
            if o.type == "MESH" and o not in parts and any(m.type == "ARMATURE" and m.object == srig for m in o.modifiers):
                parts.append(o)
        rep = {}                                                   # material -> its largest part
        if parts:                                                  # "*": the largest part, for materials
            rep["*"] = max(parts, key=lambda o: len(o.data.vertices))   # the station doesn't have (colour variants)
        for o in parts:
            for sl in o.material_slots:
                if sl.material and (sl.material.name not in rep or len(o.data.vertices) > len(rep[sl.material.name].data.vertices)):
                    rep[sl.material.name] = o
        f0, f1 = int(a.frame_range[0]), int(a.frame_range[1])
        tr = {}
        for f in range(f0, f1 + 1):
            sc.frame_set(s0 + f - f0)
            for mn, o in rep.items():
                for k in o.keys():
                    v = o[k]
                    if isinstance(v, (int, float)) and not isinstance(v, bool):
                        tr.setdefault(mn, {}).setdefault(k, []).append(round(float(v), 4))
        out[role] = {mn: {k: (v if max(v) - min(v) > 1e-4 else v[0]) for k, v in d.items()} for mn, d in tr.items()}
    return out


GEO_HEIGHT = {"sgrad"}                ## mesh attributes that are a feet-to-top height ramp (see export_mob)
GEO_REST = {"rest"}                   ## ... and rest positions
## see-through by design (the Shade's incorporeal ghost state): keeps alpha blending, no shadow
NO_SCISSOR = {"shade"}


def scissor(src):
    """Shaded body materials: alpha scissor instead of alpha blending. The translator writes ALPHA
    (dissolves / erode), which put every mob in Godot's transparent pass -- and transparent
    materials cast no shadow ("the new mobs dont have shadows"). A toon dissolve edge is hard
    anyway. Unshaded glow bits stay blended."""
    head = src.split("\n", 4)[:4]
    if any("unshaded" in h for h in head) or "ALPHA_SCISSOR_THRESHOLD" in src:
        return src
    return src.replace("\tALPHA = a;", "\tALPHA = a;\n\tALPHA_SCISSOR_THRESHOLD = 0.5;")


def export_mob(mid, spec):
    path = spec.get("blend_path") or os.path.join(VFX, spec["folder"], spec.get("blend") or spec["folder"][4:-5] + "_toon.blend")
    bpy.ops.wm.open_mainfile(filepath=path)
    sc = bpy.context.scene
    sc.render.fps = FPS
    if spec.get("boss_kit"):                                   # every <boss>_<clip> Action but the review-only ones
        pre = mid + "_"
        spec["clips"] = {a.name[len(pre):]: a.name for a in bpy.data.actions
                         if a.name.startswith(pre) and not BOSS_SKIP.search(a.name)}
    rig = bpy.data.objects.get(spec["rig"])
    assert rig and rig.type == "ARMATURE", f"{mid}: no rig {spec['rig']}"
    # the player stand-in in the attack station gives "forward"
    att_rig = bpy.data.objects.get(spec["attack_rig"])
    target = None
    if att_rig:
        cols = set(att_rig.users_collection)
        for o in bpy.data.objects:
            if "Player" in o.name and o.type in ("ARMATURE", "EMPTY", "MESH") and cols & set(o.users_collection):
                target = o
                break
    # collection instances (parts kept in a *_Lib collection) -> real objects, or deleting the
    # library would leave the rig empty
    for o in [rig] + descendants(rig):
        if o.type == "EMPTY" and o.instance_type == "COLLECTION" and o.instance_collection:
            for x in bpy.context.view_layer.objects:
                x.select_set(False)
            o.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.duplicates_make_real(use_base_parent=True, use_hierarchy=True)
    keep = {rig} | set(descendants(rig))
    for o in bpy.data.objects:
        if o.type == "MESH" and any(m.type == "ARMATURE" and m.object == rig for m in o.modifiers):
            keep.add(o)
            keep |= set(descendants(o))
    # forward: rig-local direction toward the stand-in (in the attack station), else -Y
    fwd_local = Vector(spec.get("fwd", (0, -1, 0)))
    if target and att_rig:
        d = att_rig.matrix_world.inverted() @ target.matrix_world.translation
        d.z = 0
        if d.length > 0.1:
            fwd_local = d.normalized()
    target_name = target.name if target else None
    clips = {}
    for role, an in spec["clips"].items():
        a = bpy.data.actions.get(an)
        if a:
            clips[role] = a
    mat_props = sample_mat_props(clips, rig)
    kp = sample_keyed_parts(clips, rig, keep) if spec.get("keyed_parts", spec.get("boss_kit")) else {}
    # strip the scene down to the rig
    world_m = rig.matrix_world.copy()
    for o in list(bpy.data.objects):
        if o not in keep:
            bpy.data.objects.remove(o, do_unlink=True)
    rig.parent = None
    loc, rot, scl = world_m.decompose()
    scl = rig.scale.copy()                                     # its own size: a station's Mover may be keyed tiny
    rig.matrix_world = Matrix.LocRotScale(Vector((0, 0, 0)), rot, scl)
    # yaw so rig-local forward -> world -Y
    fw = (rot @ fwd_local)
    fw.z = 0
    yaw = math.atan2(fw.x, -fw.y)                                  # angle from -Y
    rig.matrix_world = Matrix.Rotation(-yaw, 4, "Z") @ rig.matrix_world
    for a in list(bpy.data.actions):
        if a not in clips.values():
            bpy.data.actions.remove(a)
    if rig.animation_data is None:
        rig.animation_data_create()
    ad = rig.animation_data
    for t in list(ad.nla_tracks):
        ad.nla_tracks.remove(t)
    for o in keep:
        if o is not rig and o.animation_data:
            o.animation_data_clear()                              # loose part keys belong to station effects
    for role, a in clips.items():
        a.name = role
        a.use_fake_user = True
    build_keyed_part_bones(rig, clips, kp)
    ## every clip self-contained: each bone channel a clip doesn't key gets its rest value keyed --
    ## else it keeps whatever the previous clip left (Chthonic Spirit's death shrinks bones to 0
    ## and his idle never scaled them back: the whole mob vanished; Godot would do the same)
    for role, a in clips.items():
        cb = channelbag(a)
        have = {(fc.data_path, fc.array_index) for fc in cb.fcurves}
        f0, f1 = a.frame_range
        for pb in rig.pose.bones:
            rot = ("rotation_quaternion", (1.0, 0.0, 0.0, 0.0)) if pb.rotation_mode == "QUATERNION" else                   ("rotation_axis_angle", (0.0, 0.0, 1.0, 0.0)) if pb.rotation_mode == "AXIS_ANGLE" else ("rotation_euler", (0.0, 0.0, 0.0))
            for prop, rest in (("location", (0.0, 0.0, 0.0)), rot, ("scale", (1.0, 1.0, 1.0))):
                dp = 'pose.bones["%s"].%s' % (pb.name, prop)
                for i, v in enumerate(rest):
                    if (dp, i) not in have:
                        fc = cb.fcurves.new(dp, index=i, group_name=pb.name)
                        fc.keyframe_points.insert(f0, v)
                        fc.keyframe_points.insert(f1, v)
    root = next((b for b in rig.pose.bones if b.parent is None), rig.pose.bones[0])
    report = {"clips": {}}
    meshes = [o for o in keep if o.type == "MESH"]

    def root_w():
        ## the body's centroid (every bone head): rigs here keep a still root and move child bones
        c = Vector()
        bs = [b for b in rig.pose.bones if not b.name.startswith("kp_")]
        for b in bs:
            c += rig.matrix_world @ b.head
        return c / max(1, len(bs))

    home = Vector()                                            # where the idle stands (an intro ends there)
    if clips.get("idle"):
        ad.action = clips["idle"]
        if clips["idle"].slots and ad.action_slot is None:
            ad.action_slot = clips["idle"].slots[0]
        sc.frame_set(int(clips["idle"].frame_range[0]))
        home = root_w()
    for role, a in clips.items():
        ad.action = a
        if a.slots and ad.action_slot is None:
            ad.action_slot = a.slots[0]
        f0, f1 = int(a.frame_range[0]), int(a.frame_range[1])
        sc.frame_set(f0)
        p0 = root_w()
        pts = []
        for f in range(f0, f1 + 1):
            sc.frame_set(f)
            pts.append(root_w())
        drift = Vector((pts[-1].x - p0.x, pts[-1].y - p0.y)).length
        wander = max(Vector((p.x - p0.x, p.y - p0.y)).length for p in pts)
        info = {"frames": f1 - f0 + 1, "len": round((f1 - f0) / FPS, 3), "drift": round(drift, 3), "wander": round(wander, 3)}
        # in place: loops lose any horizontal travel of the root (and of the rig object itself)
        fixed = False
        strip = spec.get("strip_all") and role not in spec.get("strip_except", ())
        if strip and role.startswith("intro") and drift > 0.02:
            ## INTROS (2026-11-05): the flat strip froze an entrance in place (Andras' landing, Theokoles'
            ## walk-in, Moloch's shadow); now the whole clip shifts so it ends on the spot -- he travels in
            cb = channelbag(a)
            for fc in list(cb.fcurves):
                if fc.data_path == "location" and fc.array_index in (0, 1) and len(fc.keyframe_points) > 1:
                    dv = fc.keyframe_points[0].co.y - fc.keyframe_points[-1].co.y
                    for k in fc.keyframe_points:
                        k.co.y += dv
                        k.handle_left.y += dv
                        k.handle_right.y += dv
            sc.frame_set(f0)
            q0 = root_w()
            sc.frame_set(f1)
            q1 = root_w()
            d_end = Vector((q1.x - home.x, q1.y - home.y, 0.0))      # end where the idle stands
            if d_end.length > 0.02:
                to_local = (rig.matrix_world @ root.bone.matrix_local).to_3x3().inverted()
                fix = []
                for f in range(f0, f1 + 1):
                    sc.frame_set(f)
                    fix.append((f, root.location.copy()))
                bp = 'pose.bones["%s"].location' % root.name
                for fc in [fc for fc in cb.fcurves if fc.data_path == bp]:
                    cb.fcurves.remove(fc)
                for f, l in fix:
                    root.location = l - to_local @ d_end
                    root.keyframe_insert("location", frame=f, group=root.name)
            sc.frame_set(f0)
            q0 = root_w()
            info["intro_start_offset"] = round(Vector((q0.x - home.x, q0.y - home.y)).length, 3)
            info["drift_fixed"] = "intro_end"
            report["clips"][role] = info
            continue
        if role in LOOPS or role in ("teleport", "retreat") or (role.startswith("attack") and drift > 0.2) or (strip and drift > 0.02):   # the game moves it
            cb = channelbag(a)
            for fc in list(cb.fcurves):
                if fc.data_path == "location" and fc.array_index in (0, 1) and len(fc.keyframe_points) > 1:
                    v = fc.keyframe_points[0].co.y
                    for k in fc.keyframe_points:
                        k.co.y = v
                        k.handle_left.y = v
                        k.handle_right.y = v
                    fixed = True
            if drift > 0.05:
                to_local = (rig.matrix_world @ root.bone.matrix_local).to_3x3().inverted()
                fix = []
                for i, f in enumerate(range(f0, f1 + 1)):
                    sc.frame_set(f)
                    w = root_w()
                    fix.append((f, root.location.copy(), Vector((w.x - p0.x, w.y - p0.y, 0.0))))
                bp = 'pose.bones["%s"].location' % root.name
                for fc in [fc for fc in cb.fcurves if fc.data_path == bp]:
                    cb.fcurves.remove(fc)
                for f, l, d in fix:
                    root.location = l - to_local @ d
                    root.keyframe_insert("location", frame=f, group=root.name)
                fixed = True
        info["drift_fixed"] = fixed
        # death: the last frame should be the lowest, settled pose (no rising back up)
        if role.startswith("death"):
            hs = [p.z for p in pts]
            info["death_end_h"] = round(hs[-1], 3)
            info["death_min_h"] = round(min(hs), 3)
            info["death_rises_at_end"] = bool(hs[-1] > min(hs) + 0.25 * max(0.01, hs[0] - min(hs)) and hs[0] - min(hs) > 0.05)
        # attack impact: the frame something reaches furthest forward (world -Y)
        if role.startswith("attack"):
            best_f, best_v = f0, -1e9
            for f in range(f0, f1 + 1):
                sc.frame_set(f)
                v = max(-(rig.matrix_world @ b.tail).y for b in rig.pose.bones if not b.name.startswith("kp_"))
                if v > best_v:
                    best_v, best_f = v, f
            info["impact_frame"] = best_f
            info["impact"] = round((best_f - f0) / FPS, 3)
        report["clips"][role] = info
    # size (idle, first frame)
    ad.action = clips.get("idle")
    sc.frame_set(1)
    dg = bpy.context.evaluated_depsgraph_get()
    lo, hi = Vector((1e9,) * 3), Vector((-1e9,) * 3)
    for m in meshes:
        e = m.evaluated_get(dg)
        me = e.to_mesh()
        for v in me.vertices:
            w = m.matrix_world @ v.co
            lo = Vector(map(min, lo, w))
            hi = Vector(map(max, hi, w))
        e.to_mesh_clear()
    report["height"] = round(hi.z - lo.z, 3)
    report["width"] = round(max(hi.x - lo.x, hi.y - lo.y), 3)
    report["foot_y"] = round(lo.z, 3)
    # custom props on the rig (ash / erode / stone ...): per-clip tracks for phase 2
    props = [k for k in rig.keys() if isinstance(rig[k], (int, float)) and not isinstance(rig[k], bool)]
    tracks = {}
    for role, a in clips.items():
        ad.action = a
        f0, f1 = int(a.frame_range[0]), int(a.frame_range[1])
        tr = {k: [] for k in props}
        for f in range(f0, f1 + 1):
            sc.frame_set(f)
            for k in props:
                tr[k].append(round(float(rig[k]), 4))
        tracks[role] = {k: (v if max(v) - min(v) > 1e-4 else v[0]) for k, v in tr.items()}
    ad.action = clips.get("idle")
    sc.frame_set(1)
    # materials -> Godot shaders (the shared translator)
    out = spec.get("out_dir") or os.path.join(GAME, "assets", "models", "mobs", mid)
    oname = spec.get("out_name") or mid
    os.makedirs(os.path.join(out, "mats"), exist_ok=True)
    for fn in os.listdir(os.path.join(out, "mats")):
        if fn.endswith(".gdshader"):
            os.remove(os.path.join(out, "mats", fn))
    g = {"__name__": "mobtx", "bpy": bpy, "math": math, "re": re, "json": json, "os": os, "scene": sc,
         "safe": safe, "LIT": True, "ON_TOP": False, "EFFECT": mid, "INST_INDEX": {}, "ALIAS": {}, "objs": list(keep)}
    exec(_TX_SRC, g)
    Tx = g["Tx"]
    ## mesh (GEOMETRY) attributes don't survive the glTF: the kits' height gradients ("sgrad" --
    ## the Shade's ghost fill, the Draugr's frost front, the Spartoi's soil front ...) become the
    ## merged body's Generated height (the same 0 feet .. 1 top ramp), "rest" (rest position) the
    ## object position. Without it the Shade drew nothing at all.
    _emit = Tx.emit

    def emit(self, node, sock):
        if node.bl_idname == "ShaderNodeAttribute" and node.attribute_type == "GEOMETRY":
            vec = sock.name in ("Color", "Vector")
            if node.attribute_name in GEO_HEIGHT:
                self.uses.add("gen")
                return "vec3(v_gen.z)" if vec else "v_gen.z"
            if node.attribute_name in GEO_REST:
                return "v_obj" if vec else "((v_obj.x + v_obj.y + v_obj.z) / 3.0)"
        return _emit(self, node, sock)
    Tx.emit = emit
    mats = {}
    for m in meshes:
        for s in m.material_slots:
            if s.material:
                mats[s.material.name] = s.material
    union = set()
    for name, m in mats.items():
        t = Tx(m)
        try:
            t.build()
        except Exception as e:
            print(f"[mobs] {mid}: material {name} translate failed: {e}")
            continue
        union |= t.attrs
    g["INST_INDEX"] = {"gen_min": 0, "gen_size": 1}
    for a_ in sorted(union):
        g["INST_INDEX"][a_] = len(g["INST_INDEX"])
    mat_map = {}
    for name, m in mats.items():
        t = Tx(m)
        try:
            src = t.build()
        except Exception:
            continue
        fn = f"{safe(name)}.gdshader"
        # the animated props become per-material uniforms (the game's merged mesh is one instance,
        # so instance uniforms couldn't tell skin from robe); gen_min / gen_size stay per instance
        src = re.sub(r"instance uniform float (\w+) : instance_index\(\d+\)", r"uniform float \1", src)
        src = src if mid in NO_SCISSOR else scissor(src)
        ## "frame / 24" drivers come out as int division (a GLSL error: the material fell back grey)
        src = re.sub(r"fx_frame\s*/\s*(\d+)(?![.\d])", r"fx_frame / \1.0", src)
        with open(os.path.join(out, "mats", fn), "w", encoding="utf-8") as fh:
            fh.write(src)
        mat_map[name] = {"shader": f"mats/{fn}", "attrs": sorted(t.attrs), "gen": "gen" in t.uses, "lit": t.lit,
                         "anim": "fx_frame /" in src}
        shader_share.share_entry(GAME, mat_map[name], src)   # shared template + its numbers ("tpl" / "k")
    # per-mesh constants of the props the shaders read (their idle values)
    consts = {}
    for m in meshes:
        for k in m.keys():
            if isinstance(m[k], (int, float)) and not isinstance(m[k], bool):
                consts.setdefault(m.name, {})[k] = round(float(m[k]), 4)
    # one skinned mesh: bone-parented rigid parts become weight-1 skin on their bone and everything
    # joins into a single object (one surface per material) -- 20-160 separate parts per mob would
    # be thousands of draw calls in a Greed horde
    merged = merge_parts(rig, [o for o in keep if o.type == "MESH"], kp)
    if merged:
        union = {}
        for v in consts.values():
            for k, x in v.items():
                union.setdefault(k, x)
        consts = {merged.name: union} if union else {}
        keep = {rig, merged}
        report["parts_merged"] = True
    report["keyed_parts"] = sorted(e["kp_bone"] for e in kp.values() if e.get("kp_bone"))
    # export
    bpy.ops.object.select_all(action="DESELECT")
    for o in keep:
        o.hide_set(False)
        o.hide_viewport = False
        o.hide_render = False
        o.select_set(True)
    bpy.context.view_layer.objects.active = rig
    sc.frame_set(1)
    bpy.ops.export_scene.gltf(filepath=os.path.join(out, oname + ".glb"), export_format="GLB", use_selection=True,
                              export_apply=True, export_yup=True, export_materials="EXPORT", export_animations=True,
                              export_animation_mode="ACTIONS", export_force_sampling=True, export_frame_range=False,
                              export_optimize_animation_size=False, export_extras=False)
    meta = {"id": mid, "fps": FPS, "materials": mat_map, "consts": consts, "rig_props": tracks, "mat_props": mat_props,
            "report": report, "source": spec["folder"]}
    with open(os.path.join(out, oname + ".json"), "w", encoding="utf-8") as fh:
        json.dump(meta, fh, separators=(",", ":"))
    print("MOBREPORT", mid, json.dumps({"h": report["height"], "w": report["width"], "mats": len(mat_map), "objs": len(keep),
                                         "fwd": [round(fwd_local.x, 2), round(fwd_local.y, 2)], "target": target_name,
                                         "clips": report["clips"], "props": props}), flush=True)


for mid in todo:
    try:
        export_mob(mid, MOBS[mid])
    except Exception as e:
        import traceback
        traceback.print_exc()
        print("MOBREPORT", mid, json.dumps({"error": str(e)}), flush=True)
