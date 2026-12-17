"""Builds Pantheon's champion toon bodies for Roblox: skinned meshes in the mob pipeline's style (mob_to_roblox.py).

    python -X utf8 roblox/tools/hero_to_roblox.py [--champs Vex,Bront] [--blender <exe>] [--work <dir>] [--base]
                                                  [--skip-blender] [--no-sheets] [--jobs 4]

Sources (all generated, see vfx/heroes/scripts):
  vfx/heroes/toon_humanoid_base.blend   HeroRig (Myth's vendor rig: Mixamo names + Weapon / WeaponL) and the clip set
                                        (hero_base.py; --base rebuilds it first)
  hero_champs.py                        per champion: the dressed body on HeroRig -> <work>/<Champ>.glb (+ sheet frames)

Pipeline per champion (the same steps and code as a mob):
  1. Blender build (hero_champs.py, one process per champion, --jobs at a time) and the contact sheet
     vfx/notes/heroes/<Champ>.png (composed from the rendered frames);
  2. mob_decimate_blender.py: Collapse-decimates the body (eye / brow faces protected) and rebuilds the ink as an
     inverted hull of every non-eye face, body + hull <= BUDGET triangles, skin weights kept;
  3. bake: each triangle's toon colour from its palette swatch (material sw_<swatch>), lit in cel bands from a key
     light over Pantheon's camera (toon_to_roblox.CAM_DIR) at the rest pose; glowing swatches stay full bright;
     the hull gets the ink colour; stored per face as sRGB COLOR_0;
  4. mob_to_roblox.Skeleton reads the bones and samples every clip (Bone.Transform keys, model space x3, the
     MobKits conventions); mob_to_roblox.write_skinned_glb writes the packs.

Outputs:
  vfx/Roblox/HeroBodies<N>.glb     the skinned meshes (named <Champ>, bones <Champ>_<bone>, bones without "mixamorig:"),
                                   split so each pack stays under PACK_LIMIT bytes -> ReplicatedStorage.VfxMeshes.Heroes
  StarterPlayerScripts/HeroKits/<Champ>.lua   MobKits format + Roles (gameplay role -> clip), Impacts, Hands, Pack.
"""
import argparse
import json
import math
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mob_to_roblox as M  # noqa: E402
import toon_to_roblox as T  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
HEROES = os.path.join(REPO, "vfx", "heroes")
SCRIPTS = os.path.join(HEROES, "scripts")
BASE_BLEND = os.path.join(HEROES, "toon_humanoid_base.blend")
SHEETS = os.path.join(REPO, "vfx", "notes", "heroes")
SPS = os.path.join(REPO, "roblox", "src", "StarterPlayer", "StarterPlayerScripts")
OUT_KITS = os.path.join(SPS, "HeroKits")
OUT_PACK = os.path.join(REPO, "vfx", "Roblox", "HeroBodies{}.glb")

CHAMPS = ["Vex", "Bront", "Nyx", "Liora", "Korrin", "Thessa", "Maren", "Mammon", "Plutus", "Ostra", "Ariadne", "Oren",
          "Khepri", "Skadi", "Lyra", "Tamamo"]
SCALE = M.SCALE                  # 3: metres -> studs
BUDGET = 8000                    # body + ink hull triangles (mob packs: 7000)
INK_T = 0.012                    # metres: hull thickness (Pantheon champion bodies: 1-1.4 cm)
PACK_LIMIT = 8_400_000           # bytes per pack (the mob / fx packs are ~8-9 MB)
PREFIX = "mixamorig:"

# Clips written to the kit (glTF animation = Blender action name) and which play once / loop.
CLIPS = ["Idle", "Walk", "Run", "Attack1", "Attack2", "Attack3", "Slam", "CastQuick", "CastTwoHand", "BowShot", "Dash",
         "Roll", "Hit", "Stun", "Knockdown", "GetUp", "Death", "Drink", "Wave", "Cheer", "Dance", "Sit", "Bow", "Laugh",
         "Point", "Ride"]
LOOPING = {"Idle", "Walk", "Run", "Stun", "Wave", "Cheer", "Dance", "Laugh", "Ride"}
HOLD_LAST = {"Dash", "Sit", "Death", "Knockdown"}   # one-shots that hold their last frame
# gameplay role -> clip (HeroBody's state machine asks for roles)
ROLES = {
    "Idle": "Idle", "Walk": "Walk", "Run": "Run",
    "Attack1": "Attack1", "Attack2": "Attack2", "Attack3": "Attack3",
    "CastQuick": "CastQuick", "CastTwoHand": "CastTwoHand", "Slam": "Slam", "Shoot": "BowShot",
    "Dash": "Dash", "Roll": "Roll", "Hit": "Hit", "Stun": "Stun", "Knockup": "Knockdown", "GetUp": "GetUp",
    "Death": "Death", "Drink": "Drink", "Mounted": "Ride",
    "Emote_wave": "Wave", "Emote_cheer": "Cheer", "Emote_dance": "Dance", "Emote_sit": "Sit", "Emote_bow": "Bow",
    "Emote_laugh": "Laugh", "Emote_point": "Point",
}
# per champion: which role their basic attack plays (ranged champions shoot / cast instead of swinging)
PRIMARY = {"Vex": "Shoot", "Liora": "CastQuick", "Thessa": "CastQuick", "Maren": "CastQuick", "Plutus": "Attack",
           "Ostra": "CastQuick", "Ariadne": "CastQuick", "Skadi": "CastQuick", "Lyra": "CastQuick",
           "Tamamo": "CastQuick"}
# swatches that glow (no shading)
GLOW = {"spark", "mint", "toxic", "ember", "fire", "flame_hair", "crystal", "water", "vex_prism", "foxfire", "ice",
        "glow_white", "turquoise", "cyan"}
INK_RGB = np.array([0.012, 0.009, 0.016])
KEY = np.array([-0.45, 0.80, 0.55])           # key light (model space: x right, y up, z = facing / toward camera)
KEY = KEY / np.linalg.norm(KEY)
BANDS = ((0.50, 1.0), (0.05, 0.80), (-2.0, 0.62))
SHADOW_TINT = np.array([0.90, 0.88, 1.0])
BLENDER = M.BLENDER


def strip(name):
    return name[len(PREFIX):] if name.startswith(PREFIX) else name


# ====================================================================== source glb (one champion)
class HeroSrc(M.Mob):
    """A champion's Blender export, read like a Myth mob (only what Skeleton / the bake need)."""

    def __init__(self, champ, path):  # noqa: super().__init__ needs Myth's mob folders: not called
        self.id = champ
        self.name = champ
        self.glb = path
        self.j, self.bin = T.read_glb(path)
        j = self.j
        for n in j["nodes"]:
            if "name" in n:
                n["name"] = strip(n["name"])
        self.meta = {"fps": 30}
        self.nodes = j["nodes"]
        self.parent = {}
        for i, n in enumerate(self.nodes):
            for c in n.get("children", []):
                self.parent[c] = i
        skin = j["skins"][0]
        self.joints = list(skin["joints"])
        ibm = T.accessor(j, self.bin, skin["inverseBindMatrices"])
        err = max(np.abs(self.world_rest(jt) @ ibm[k].reshape(4, 4).T - np.eye(4)).max() for k, jt in enumerate(self.joints))
        if err > 1e-3:
            raise RuntimeError(f"{champ}: inverse bind matrices are not the rest pose's inverse ({err})")
        self.mats = [m.get("name", "") for m in j.get("materials", [])]
        self.anims = {a["name"]: a for a in j["animations"]}
        missing = [c for c in CLIPS if c not in self.anims]
        if missing:
            raise RuntimeError(f"{champ}: clips missing from the glb: {missing}")


# ====================================================================== palette
_PAL = None


def palette():
    """swatch -> sRGB colour, parsed from vfx/heroes/scripts/hero_lib.py + the vendor kit's PAL."""
    global _PAL
    if _PAL is not None:
        return _PAL
    import ast
    import re
    out = {}
    vendor = os.path.join(REPO, "..", "myth_gamedev", "assets_toon", "vendors_toon", "scripts", "build.py")
    for path, start in ((vendor, "PAL = ["), (os.path.join(SCRIPTS, "hero_lib.py"), "HERO_PAL = [")):
        src = open(path, encoding="utf-8").read()
        i = src.index(start) + len(start) - 1
        depth, k = 0, i
        while True:
            ch = src[k]
            if ch == "[":
                depth += 1
            elif ch == "]":
                depth -= 1
                if depth == 0:
                    break
            k += 1
        body = re.sub(r"#[^\n]*", "", src[i:k + 1])
        for name, c in ast.literal_eval(body):
            out.setdefault(name, c)
    _PAL = out
    return out


def lin(c):
    c = np.asarray(c, float)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def bake_colours(mats, fn):
    """mats: (T,) material names; fn: (T, 3) face normals (model space). -> linear rgb (T, 3)."""
    pal = palette()
    col = np.zeros((len(mats), 3))
    ndl = fn @ KEY
    shade = np.full(len(mats), BANDS[-1][1])
    for lim, v in reversed(BANDS):
        shade = np.where(ndl > lim, v, shade)
    for m in set(mats.tolist()):
        sel = mats == m
        if m == "__INK__":
            col[sel] = INK_RGB
            continue
        sw = m[3:] if m.startswith("sw_") else (m[4:] if m.startswith("eye_") else m)
        base = lin(pal.get(sw, (0.7, 0.7, 0.7)))
        if sw in GLOW or m.startswith("eye_"):
            col[sel] = base
            continue
        s = shade[sel][:, None]
        tint = np.where(s < 0.99, SHADOW_TINT[None, :], 1.0)
        col[sel] = np.clip(base[None, :] * s * tint, 0, 1)
    return col


# ====================================================================== build
def run_blender_build(champ, work, blender, sheets):
    log = os.path.join(work, champ + ".log")
    args = [blender, "-b", BASE_BLEND, "--python", os.path.join(SCRIPTS, "hero_champs.py"), "--", champ, work]
    if not sheets:
        args.append("--no-sheet")
    with open(log, "w", encoding="utf-8") as fh:
        r = subprocess.run(args, stdout=fh, stderr=subprocess.STDOUT)
    txt = open(log, encoding="utf-8", errors="replace").read()
    if r.returncode != 0 or "Traceback" in txt or ("DONE " + champ) not in txt:
        raise RuntimeError(f"Blender build failed for {champ}: see {log}")
    if sheets:
        sys.path.insert(0, SCRIPTS)
        import compose_sheet
        compose_sheet.compose(os.path.join(work, "sheet_" + champ), os.path.join(SHEETS, champ + ".png"), champ)
    return [l for l in txt.splitlines() if l.startswith("ASSEMBLED")]


def decimate(src, work, blender):
    mats = src.mats
    eyes = [m for m in mats if m.startswith("eye_")]
    hull = [m for m in mats if not m.startswith("eye_")]
    out = os.path.join(work, src.name + "_dec.json")
    job = {"glb": src.glb, "out": out, "drop": [], "ink": [], "hull": hull,
           "protect": {m: 10000 for m in eyes}, "budget": BUDGET, "ink_t": INK_T, "crease_deg": 50}
    jp = os.path.join(work, src.name + "_job.json")
    json.dump(job, open(jp, "w", encoding="utf-8"))
    r = subprocess.run([blender, "-b", "--factory-startup", "-P", M.BLENDER_SCRIPT, "--", jp], capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(out):
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise RuntimeError(f"Blender decimate failed on {src.name}")
    for line in r.stdout.splitlines():
        if "[mob_decimate]" in line:
            print("  " + line.strip())
    return json.load(open(out, encoding="utf-8"))


def build(src, dec):
    tris, verts = dec["tris"], dec["verts"]
    used = set()
    for ws in verts:
        for w, b in ws[:4]:
            used.add(strip(b))
    sk = M.Skeleton(src, used)
    bone_of = {n: k for k, n in enumerate(sk.names)}
    nt = len(tris)
    P = np.zeros((nt, 3, 3))
    N = np.zeros((nt, 3, 3))
    VI = np.zeros((nt, 3), dtype=np.int64)
    mats = []
    for k, (mat, corners) in enumerate(tris):
        mats.append(mat)
        for c in range(3):
            x = corners[c]
            P[k, c] = x[0:3]
            N[k, c] = x[3:6]
            VI[k, c] = x[8]
    mats = np.array(mats)
    fn = np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0])
    fn = fn / np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
    cn = N.mean(axis=1)
    flip = (fn * cn).sum(axis=1) < 0
    fn[flip] *= -1
    col = bake_colours(mats, fn)
    J = np.zeros((nt, 3, 4), dtype=np.int64)
    W = np.zeros((nt, 3, 4))
    for k in range(nt):
        for c in range(3):
            ws = [(w, bone_of[strip(b)]) for w, b in verts[VI[k, c]] if strip(b) in bone_of][:4]
            s = sum(w for w, _ in ws)
            if s <= 0:
                ws, s = [(1.0, 0)], 1.0
            for q, (w, b) in enumerate(ws):
                J[k, c, q] = b
                W[k, c, q] = w / s
    lo, hi = P.reshape(-1, 3).min(axis=0), P.reshape(-1, 3).max(axis=0)
    counts = {}
    for m in mats.tolist():
        counts[m] = counts.get(m, 0) + 1
    return {"mob": src, "sk": sk, "P": P * SCALE, "N": N, "col": col, "J": J, "W": W, "tris": nt, "counts": counts,
            "height": float(hi[1] - lo[1]) * SCALE, "width": float(max(hi[0] - lo[0], hi[2] - lo[2])) * SCALE}


def bone_world_positions(sk, tr_frame):
    """Model-space positions of every bone for one frame of Transforms (studs)."""
    rest_r = [sk.scaled_rigid(m) for m in sk.rest_local]
    world = []
    for b in range(len(sk.names)):
        loc = rest_r[b] @ tr_frame[b]
        p = sk.parent[b]
        world.append(loc if p < 0 else world[p] @ loc)
    return np.array([w[:3, 3] for w in world])


KIT_HEADER = """-- Generated by roblox/tools/hero_to_roblox.py from vfx/heroes (toon_humanoid_base.blend + hero_champs.py) -- do not edit.
--
-- {name}: the skinned mesh {name} in vfx/Roblox/{pack} (ReplicatedStorage.VfxMeshes.Heroes.{name}), its bones
-- named {name}_<bone> (Mixamo names without "mixamorig:"). Played by Controllers/HeroBody.lua with the shared clips
-- of HeroKits/HeroClips (every champion is on the same rig, so the clips are the same Bone.Transforms for all).
--
-- Conventions: the MobKits ones (roblox/tools/mob_to_roblox.py): model space = Blender metres x {scale:g} (studs),
-- x right, y up, feet at the origin, the hero FACING +Z; the glb is written turned half round about Y (Import 3D
-- turns it back); Rest[i] = {{px, py, pz, qx, qy, qz, qw}} = Bone.CFrame (bind pose).
--   ClipSet: the HeroKits module holding the clips. Primary: the role its basic attack plays.
--   Hands: bones FX can attach to (Right / Left hands, Weapon / WeaponL: the held props' grip bones, Head, Chest).
"""

CLIPS_HEADER = """-- Generated by roblox/tools/hero_to_roblox.py -- do not edit.
--
-- The clips every champion body (HeroKits/<Champ>) plays: Myth's hero clips retargeted onto the shared toon humanoid
-- rig (vfx/heroes/toon_humanoid_base.blend) plus keyframed ones. Played by Controllers/HeroBody.lua.
--   Bones[i]: bone names without the champion prefix (a kit's bone "<Champ>_<name>" uses the track of <name>).
--   Clips.<Name>.Keys[i] = {{f, px, py, pz, qx, qy, qz, qw, ...}}: Bone.Transform at frame f (0-based, Fps per second;
--     lerp the position, slerp the rotation between keys; false = identity). Bone.CFrame * Bone.Transform = the
--     clip's local pose (the MobKits convention). Loop clips wrap at Frames - 1.
--   Roles: gameplay role -> clip. Impacts.<Clip>: seconds into the clip when its strike lands (the weapon's fastest
--     moment). Hold: one-shots that hold their last frame.
"""


def lua_list(vals, nd=4):
    return "{" + ",".join(T.fmt(float(v), nd) for v in vals) + "}"


def write_clips(sk, out_dir):
    """HeroKits/HeroClips.lua from a skeleton holding every bone any champion uses."""
    lines = [CLIPS_HEADER, "return {"]
    lines.append("\tBones = {" + ",".join(json.dumps(n) for n in sk.names) + "},")
    weapon_bone = sk.names.index("Weapon") if "Weapon" in sk.names else sk.names.index("RightHand")
    impacts = {}
    lines.append("\tClips = {")
    for clip in CLIPS:
        tr, frames = sk.clip(clip)
        fps = 30.0
        lines.append(f"\t\t{clip} = {{")
        lines.append(f"\t\t\tFps = {T.fmt(fps)}, Frames = {frames}, Length = {T.fmt((frames - 1) / fps)}, "
                     f"Loop = {'true' if clip in LOOPING else 'false'},")
        lines.append("\t\t\tKeys = {")
        for bi in range(len(sk.names)):
            vals = [M.to7(tr[f][bi]) for f in range(frames)]
            for f in range(1, frames):
                if np.dot(vals[f][3:], vals[f - 1][3:]) < 0:
                    vals[f][3:] *= -1
            vals = np.array(vals)
            if np.abs(vals[:, :3]).max() < 1e-4 and np.abs(np.abs(vals[:, 6]) - 1).max() < 1e-6:
                lines.append("\t\t\t\tfalse,")
                continue
            keep = M.reduce_track(vals, M.POS_TOL, M.ROT_TOL)
            flat = []
            for k in keep:
                flat.append(k)
                flat.extend(vals[k])
            lines.append("\t\t\t\t" + lua_list(flat, 4) + ",")
        lines.append("\t\t\t},")
        lines.append("\t\t},")
        if clip.startswith("Attack") or clip in ("Slam", "CastQuick", "CastTwoHand", "BowShot"):
            pos = np.array([bone_world_positions(sk, tr[f])[weapon_bone] for f in range(frames)])
            sp = np.linalg.norm(np.diff(pos, axis=0), axis=1)
            lo = int(frames * 0.15)
            f = int(np.argmax(sp[lo:]) + lo) if len(sp) > lo else 0
            impacts[clip] = (f + 1) / fps
    lines.append("\t},")
    lines.append("\tRoles = {")
    for role, clip in ROLES.items():
        lines.append(f'\t\t["{role}"] = "{clip}",')
    lines.append("\t},")
    lines.append("\tImpacts = {" + ", ".join(f"{k} = {T.fmt(v, 3)}" for k, v in impacts.items()) + "},")
    lines.append("\tHold = {" + ", ".join(f"{k} = true" for k in sorted(HOLD_LAST)) + "},")
    lines.append(f"\tDeathLength = {T.fmt(sk_len(sk, 'Death'), 3)},")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    os.makedirs(out_dir, exist_ok=True)
    open(os.path.join(out_dir, "HeroClips.lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text), impacts


def write_kit(b, pack_name, out_dir):
    src, sk = b["mob"], b["sk"]
    name = src.name
    lines = [KIT_HEADER.format(name=name, pack=pack_name, scale=SCALE), "return {"]
    lines.append(f'\tHeroId = "{name}",')
    lines.append(f'\tMobId = "{name}",')
    lines.append(f'\tPack = "{os.path.splitext(pack_name)[0]}",')
    lines.append('\tClipSet = "HeroClips",')
    lines.append(f"\tScale = {T.fmt(SCALE)},")
    lines.append(f"\tHeight = {T.fmt(b['height'], 3)},")
    lines.append(f"\tWidth = {T.fmt(b['width'], 3)},")
    lines.append(f"\tTriangles = {b['tris']},")
    lines.append("\tBones = {" + ",".join(json.dumps(f"{name}_{n}") for n in sk.names) + "},")
    lines.append("\tParents = {" + ",".join(str(p + 1) for p in sk.parent) + "},")
    lines.append("\tRest = {")
    for m in sk.rest_local:
        lines.append("\t\t" + lua_list(M.to7(sk.scaled_rigid(m)), 5) + ",")
    lines.append("\t},")
    hands = {}
    for role, bone in (("Right", "RightHand"), ("Left", "LeftHand"), ("Weapon", "Weapon"), ("WeaponL", "WeaponL"),
                       ("Head", "Head"), ("Chest", "Spine2")):
        if bone in sk.names:
            hands[role] = f"{name}_{bone}"
    lines.append(f'\tPrimary = "{PRIMARY.get(name, "Attack")}",')
    lines.append("\tHands = {" + ", ".join(f'{k} = "{v}"' for k, v in hands.items()) + "},")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    os.makedirs(out_dir, exist_ok=True)
    open(os.path.join(out_dir, name + ".lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text)


def sk_len(sk, clip):
    _, frames = sk.mob.sample(clip)
    return (frames - 1) / 30.0


def estimate_bytes(b):
    v = b["tris"] * 3
    return v * (12 + 12 + 16 + 8 + 16) + v * 4 + len(b["sk"].names) * 64 + 2048


def validate(pack_path, built):
    j, _ = T.read_glb(pack_path)
    names = {n.get("name") for n in j["nodes"]}
    bad = []
    for b in built:
        for n in b["sk"].names:
            if f"{b['mob'].name}_{n}" not in names:
                bad.append(f"{b['mob'].name}_{n}")
        if b["mob"].name not in names:
            bad.append(b["mob"].name)
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=BLENDER)
    ap.add_argument("--champs", default=",".join(CHAMPS))
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "hero_to_roblox"))
    ap.add_argument("--base", action="store_true", help="rebuild toon_humanoid_base.blend first")
    ap.add_argument("--skip-blender", action="store_true", help="reuse <work>/<Champ>.glb")
    ap.add_argument("--no-sheets", action="store_true")
    ap.add_argument("--jobs", type=int, default=4)
    args = ap.parse_args()
    champs = [c for c in args.champs.split(",") if c]
    os.makedirs(args.work, exist_ok=True)
    if args.base:
        r = subprocess.run([args.blender, "-b", "--factory-startup", "--python", os.path.join(SCRIPTS, "hero_base.py")],
                           capture_output=True, text=True)
        if r.returncode != 0 or "WROTE" not in r.stdout:
            print(r.stdout[-3000:], r.stderr[-3000:])
            sys.exit("base build failed")
        print("base:", BASE_BLEND)
    if not args.skip_blender:
        with ThreadPoolExecutor(max_workers=args.jobs) as ex:
            for champ, res in zip(champs, ex.map(lambda c: run_blender_build(c, args.work, args.blender,
                                                                             not args.no_sheets), champs)):
                print(champ, *res)

    def one(champ):
        src = HeroSrc(champ, os.path.join(args.work, champ + ".glb"))
        dec = decimate(src, args.work, args.blender)
        return build(src, dec)
    with ThreadPoolExecutor(max_workers=args.jobs) as ex:
        built = list(ex.map(one, champs))
    # packs: in roster order, as few as keep each under PACK_LIMIT, balanced
    total = sum(estimate_bytes(b) for b in built)
    n_packs = max(1, math.ceil(total / PACK_LIMIT))
    per = math.ceil(len(built) / n_packs)
    packs = [built[k:k + per] for k in range(0, len(built), per)]
    # a full rebuild numbers the packs from 1; a partial one (--champs) writes its pack numbers after the existing ones
    first = 1
    if args.champs != ",".join(CHAMPS):
        while os.path.exists(OUT_PACK.format(first)):
            first += 1
    for k, pack in enumerate(packs):
        path = OUT_PACK.format(first + k)
        M.write_skinned_glb(pack, path)
        bad = validate(path, pack)
        print(f"-> {path}: {os.path.getsize(path) // 1024} KB, " + ", ".join(b["mob"].name for b in pack)
              + (f"  MISSING NODES {bad}" if bad else "  (kit bone names match the glb)"))
        for b in pack:
            kb = write_kit(b, os.path.basename(path), OUT_KITS) / 1024
            print(f"  {b['mob'].name}: {b['tris']} triangles (ink {b['counts'].get('__INK__', 0)}), "
                  f"{len(b['sk'].names)} bones, height {b['height']:.2f} studs, kit {kb:.1f} KB")
    # the shared clips: a skeleton with every bone any champion uses (same rig, same rest for all)
    used = set()
    for b in built:
        used.update(b["sk"].names)
    shared = M.Skeleton(built[0]["mob"], used)
    for b in built:
        for n, r in zip(b["sk"].names, b["sk"].rest_local):
            k = shared.names.index(n)
            if np.abs(shared.rest_local[k] - r).max() > 1e-4:
                raise RuntimeError(f"{b['mob'].name}: bone {n} rest differs from the shared rig")
    size, impacts = write_clips(shared, OUT_KITS)
    print(f"-> HeroKits/HeroClips.lua: {len(CLIPS)} clips, {len(shared.names)} bones, {size // 1024} KB; impacts "
          + ", ".join(f"{k} {v:.2f}s" for k, v in impacts.items()))


if __name__ == "__main__":
    main()
