"""Converts Myth ARPG's skinned toon mobs (and their attack / death ToonEffects) for Pantheon's Trials on Roblox.

    python -X utf8 roblox/tools/mob_to_roblox.py [--blender <blender.exe>] [--mobs sand_wraith,golem] [--work <dir>]
                                                  [--skip-fx] [--skip-mobs] [--realm N]

--realm N (default 1) names the outputs TrialsRealm<N>Mobs.glb / TrialsRealm<N>Fx.glb; realms other than 1 need --mobs
and their effect meshes are named TrialsR<N>Fx#### (realm 1 keeps TrialsFx####) so every realm's effects can share
ReplicatedStorage.VfxMeshes.Trials. Realm 1's outputs are unchanged by the option.

Inputs (read-only): myth_gamedev/myth-arpg/assets/models/mobs/<id>/{<id>.glb, <id>.json, <id>_fx.json, mats/*.gdshader}
and myth-arpg/assets/vfx/mob_<id>_{attack,death}/ (ToonEffect exports); impact times from
myth-arpg/scripts/world/mob_defs.gd.

Outputs:
  vfx/Roblox/TrialsRealm1Mobs.glb     one skinned mesh per mob, named <MobId> (PascalCase of the Myth id), its bones
                                      children of the mesh node and named <MobId>_<bone>; no materials, sRGB COLOR_0.
  StarterPlayerScripts/MobKits/<MobId>.lua   bones, rest pose, per-clip Bone.Transform keys, impact, death fade, fx.
  vfx/Roblox/TrialsRealm1Fx.glb + StarterPlayerScripts/ToonKits/Trials/mob_<id>_<role>.lua   the effects, through
                                      toon_to_roblox.py (mesh prefix TrialsFx), decimated to FX_BUDGET triangles.

Pipeline per mob:
  1. analyse (here): evaluate every material's gdshader on the source faces (toon_to_roblox's GLSL->numpy) to sort
     materials into ink (cull_back inverted hulls), dropped (mostly transparent: shadow blobs, glow shells -- one
     opaque skinned mesh can't blend them) and kept; measure the ink hull's thickness and which materials it wraps;
  2. Blender pre-pass (mob_decimate_blender.py, `blender -b`): drop ink + dropped faces, Collapse-decimate the body
     with the faces (eyes, teeth, mouths ...) protected, rebuild the ink as a fresh inverted hull of the decimated
     body, all <= BUDGET triangles, skin weights kept (vertex groups);
  3. bake (here): each triangle's toon colour from its material's gdshader at the rest pose, seen from Pantheon's
     camera direction (toon_to_roblox.CAM_DIR, the mob facing it), stored per face as sRGB COLOR_0 (Roblox's
     importer reads COLOR_0 as sRGB); the hull gets the ink colour and stays single-sided (back-face culled, it
     draws only its far side: the outline);
  4. write the glb and the MobKits data. The skeleton and the clips come straight from the source glb.

Coordinates and the bone convention (also written at the top of every MobKits file):
  * Model space = the Myth glb's scene space x SCALE (3: Myth metres -> studs, as the Pantheon champion bodies):
    glTF/Godot axes = Roblox axes (x right, y up), feet at the origin, the mob FACING +Z (Myth: yaw = atan2(x, z)).
  * The glb is written turned half round about Y (x and z negated, every node translation, rotation axis, vertex
    and normal) because Studio's Import 3D turns a glTF half round; after import the mesh and its Bones are back in
    model space. Bone rest transforms are written equal to the bind pose (inverse bind matrices = inverse rest world).
  * Rest[i] = the bone's local rest transform relative to its parent bone (the top bone: relative to the model
    origin), in model space = what Roblox shows as Bone.CFrame (for a top bone, relative to the model origin, which
    the runtime maps onto the MeshPart; Import 3D re-centres the MeshPart on its bounding box).
  * Clips: Transform(f) = Rest^-1 * AnimLocal(f), both in model space, so Bone.CFrame * Bone.Transform = the clip's
    local pose (Roblox: a bone's posed frame = parent's posed frame * CFrame * Transform). Bone scale is not
    supported by Roblox: scale keys are dropped, except a bone whose world scale goes below 5% (Myth hides a
    weapon that way): its keys send it HIDE_DROP studs below the feet instead.
  * MobBody.lua checks the imported bones against Rest at load; if Import 3D gave them other local axes it
    conjugates every Transform by the per-bone offset (K^-1 * T * K), and if the whole model came in turned it
    compensates the facing, so the data stays correct either way.
"""
import argparse
import json
import math
import os
import re
import struct
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import toon_to_roblox as T  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
MYTH = os.path.abspath(os.path.join(REPO, "..", "myth_gamedev", "myth-arpg"))
MOB_DIR = os.path.join(MYTH, "assets", "models", "mobs")
VFX_DIR = os.path.join(MYTH, "assets", "vfx")
MOB_DEFS = os.path.join(MYTH, "scripts", "world", "mob_defs.gd")
SPS = os.path.join(REPO, "roblox", "src", "StarterPlayer", "StarterPlayerScripts")
OUT_MOBS_GLB = os.path.join(REPO, "vfx", "Roblox", "TrialsRealm1Mobs.glb")
OUT_FX_GLB = os.path.join(REPO, "vfx", "Roblox", "TrialsRealm1Fx.glb")
OUT_KITS = os.path.join(SPS, "MobKits")
OUT_FX_LUA = os.path.join(SPS, "ToonKits", "Trials")
BLENDER = r"C:\corsairgarbage\C\Program Files (x86)\Steam\steamapps\common\Blender\blender.exe"
BLENDER_SCRIPT = os.path.join(HERE, "mob_decimate_blender.py")

MOBS = ["sand_wraith", "anubite_jackal", "mummified_priest", "ammit_hound", "serpopard", "golem"]
CLIPS = {"Idle": "idle", "Move": "run", "Walk": "walk", "Attack": "attack", "Death": "death"}
LOOPING = {"Idle", "Move", "Walk"}
# a CLIPS source a mob lacks -> the first of these it has (bosses: Myth boss rigs, no "attack" / "walk" on some)
CLIP_FALLBACK = {"walk": ["run", "submerged_move"], "run": ["walk", "submerged_move"],
                 "attack": ["staff_smack", "lunge_bite", "punch", "bite", "combo"]}
EXTRA_CLIPS = {}         # --extra-clips: mob id -> extra Myth clip names written into the kit (PascalCase names)
EXTRA_IMPACT = 0.45      # an extra clip's hit time with no Myth impact: this share of its length ...
EXTRA_IMPACT_MAX = 1.4   # ... at most this many seconds
EXTRA_MAX = 0.0          # --extra-max: extra clips are cut to this many seconds (0: whole)
TOL_MULT = 1.0           # --tol-mult: x POS_TOL / ROT_TOL (bigger kits: the bosses' long, many-boned clips)
SCALE = 3.0
BUDGET = 7000
FX_BUDGET = 58000
POS_TOL = 0.004          # studs: key reduction tolerance for bone translations
ROT_TOL = 0.0025         # quaternion components
HIDE_DROP = 60.0         # studs below the feet for a bone Myth hides by scaling it to ~0
DEATH_HOLD = 0.8         # s the corpse lies on the death clip's last frame before fading
DEATH_FADE = 0.8         # s of fade
INK_BOOST = 2.0          # the rebuilt hull is at least this much thicker than Myth's (Roblox draws it at ~70 studs)
INK_MIN = 0.013          # metres: and never thinner than the Pantheon champion bodies' ink (1-1.4 cm)
PROTECT = r"Eye|Pupil|Teeth|Tooth|Mouth|Kohl|Socket|Letter|Gem"   # the faces: decimated on their own
PROTECT_KEEP = 0.3       # ... to this share of their triangles
PROTECT_MIN = 120        # ... but never below this many (or all they have)
SMOOTH_SHADE = True      # bake the toon colour per corner (smooth) instead of per triangle (faceted)
# materials cut from a mob before decimation, and job overrides for the Blender pre-pass: the golem's forehead
# inscription (raised GOL_Letter strokes in GOL_Cavity grooves) read as "NOX" in game, so both go, leaving a plain
# tablet. CREASE_DEG: edges sharper than this stay hard in the decimated mesh; 55 left the low-poly bodies faceted
DROP_MATS = {"golem": ("GOL_Letter",)}
MOB_JOB = {"golem": {"drop_near": [["GOL_Cavity", "GOL_Letter", 0.06]]}}
CREASE_DEG = 80
C = np.array([-1.0, 1.0, -1.0])   # the half turn about Y the glb is written with


def pascal(mid):
    return "".join(w.capitalize() for w in mid.split("_"))


# ====================================================================== source mob
class Mob:
    def __init__(self, mid):
        self.id = mid
        self.name = pascal(mid)
        d = os.path.join(MOB_DIR, mid)
        self.dir = d
        self.glb = os.path.join(d, mid + ".glb")
        self.j, self.bin = T.read_glb(self.glb)
        self.meta = json.load(open(os.path.join(d, mid + ".json"), encoding="utf-8"))
        fxp = os.path.join(d, mid + "_fx.json")   # bosses have none (their effects are not station effects)
        self.fx = json.load(open(fxp, encoding="utf-8")) if os.path.exists(fxp) else {}
        self.shaders = {}
        for mname, info in self.meta.get("materials", {}).items():
            p = os.path.join(d, info["shader"])
            if os.path.exists(p):
                self.shaders[mname] = T.Shader(p)
        j = self.j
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
            raise RuntimeError(f"{mid}: inverse bind matrices are not the rest pose's inverse ({err}); positions would need skinning")
        self.mats = [m.get("name", "") for m in j.get("materials", [])]
        mesh_node = next(n for n in self.nodes if "skin" in n)
        prims = j["meshes"][mesh_node["mesh"]]["primitives"]
        self.faces = {}     # material -> (pos (T,3,3), nrm (T,3,3), uv (T,3,2))
        allp = []
        for p in prims:
            a = p["attributes"]
            pos = T.accessor(j, self.bin, a["POSITION"])
            nrm = T.accessor(j, self.bin, a["NORMAL"])
            uv = T.accessor(j, self.bin, a["TEXCOORD_0"]) if "TEXCOORD_0" in a else np.zeros((len(pos), 2))
            idx = T.accessor(j, self.bin, p["indices"]).astype(np.int64).reshape(-1, 3)
            self.faces[self.mats[p["material"]]] = (pos[idx], nrm[idx], uv[idx])
            allp.append(pos)
        allp = np.concatenate(allp)
        self.lo, self.hi = allp.min(axis=0), allp.max(axis=0)
        self.anims = {a["name"]: a for a in j["animations"]}

    # -- transforms
    def trs(self, i, over=None):
        n = self.nodes[i]
        t = n.get("translation", [0, 0, 0])
        r = n.get("rotation", [0, 0, 0, 1])
        s = n.get("scale", [1, 1, 1])
        if over:
            t, r, s = over.get("translation", t), over.get("rotation", r), over.get("scale", s)
        return np.array(t, float), np.array(r, float), np.array(s, float)

    def world_rest(self, i):
        m = T.trs_mat(*self.trs(i))
        p = self.parent.get(i)
        while p is not None:
            m = T.trs_mat(*self.trs(p)) @ m
            p = self.parent.get(p)
        return m

    def sample(self, clip):
        """node -> {path: (frames, k) array}, frames = keys of the clip (Myth exports one key per frame)."""
        a = self.anims[clip]
        out = {}
        frames = 0
        for ch in a["channels"]:
            s = a["samplers"][ch["sampler"]]
            v = T.accessor(self.j, self.bin, s["output"])
            if s.get("interpolation") == "CUBICSPLINE":
                v = v[1::3]
            out.setdefault(ch["target"]["node"], {})[ch["target"]["path"]] = v
            frames = max(frames, len(v))
        return out, frames

    # -- shading
    def props(self, mat):
        p = {}
        for k, v in self.meta.get("consts", {}).get("Body", {}).items():
            p[k] = v
        for k, v in self.meta.get("rig_props", {}).get("idle", {}).items():
            p[k] = float(np.mean(v)) if isinstance(v, list) else float(v)
        mp = self.meta.get("mat_props", {}).get("idle", {})
        for k, v in (mp.get(mat) or mp.get("*") or {}).items():
            p[k] = float(np.mean(v)) if isinstance(v, list) else float(v)
        return p

    def shade(self, mat, cpos, cnrm, cuv):
        """Per-triangle toon colour (linear rgb, alpha) of material `mat` at the rest pose (scene space, metres)."""
        sh = self.shaders.get(mat)
        n = len(cpos)
        if sh is None or n == 0:
            return np.full((n, 3), 0.8), np.ones(n)
        wn = cnrm / np.maximum(np.linalg.norm(cnrm, axis=1, keepdims=True), 1e-9)
        V = {
            "v_obj": T.F_blender_dir(cpos), "b_pos": T.F_blender_dir(cpos), "b_nrm": T.F_blender_dir(wn),
            "b_obj_loc": np.zeros((n, 3)), "NORMAL": wn, "VIEW": np.tile(T.CAM_DIR, (n, 1)),
            "VIEW_B": np.tile(T.F_blender_dir(T.CAM_DIR[None, :]), (n, 1)), "FRONT_FACING": np.ones((n, 1)),
            "UV": cuv, "fx_frame": T._as(np.ones(n)), "fx_opacity": T._as(np.ones(n)),
            "fx_world_scale": T._as(np.ones(n)),
        }
        lo, hi = self.lo, self.hi
        gmin = T.F_blender_dir(np.array([[lo[0], lo[1], hi[2]]]))[0]
        gsize = np.abs(T.F_blender_dir(np.array([hi - lo]))[0])
        V["v_gen"] = (V["v_obj"] - gmin) / np.maximum(gsize, 1e-5)
        V["gen_min"], V["gen_size"] = np.tile(gmin, (n, 1)), np.tile(gsize, (n, 1))
        for k, v in sh.uniforms.items():
            V[k] = T._as(np.tile(np.atleast_1d(v), (n, 1)))
        for k, v in self.props(mat).items():
            V[k] = T._as(np.full(n, float(v)))
        V["erode"], V["fade"], V["hide"] = T._as(np.zeros(n)), T._as(np.zeros(n)), T._as(np.zeros(n))
        try:
            rgb, alpha = sh.run(V, n)
        except Exception as e:  # noqa: BLE001
            print(f"  ! {self.id}: shader {mat} failed: {e!r}")
            return np.full((n, 3), 0.8), np.ones(n)
        rgb = np.clip(np.nan_to_num(rgb), 0.0, 4.0)
        peak = np.maximum(rgb.max(axis=1, keepdims=True), 1.0)
        return np.clip(rgb / peak, 0.0, 1.0), np.clip(np.nan_to_num(alpha), 0.0, 1.0)


# ====================================================================== analysis
def nearest_dist(a, b, chunk=256):
    out = np.empty(len(a))
    bb = (b * b).sum(axis=1)
    for k in range(0, len(a), chunk):
        x = a[k:k + chunk]
        d2 = (x * x).sum(axis=1)[:, None] + bb[None, :] - 2 * x @ b.T
        out[k:k + chunk] = np.sqrt(np.maximum(d2.min(axis=1), 0.0))
    return out


def analyse(mob):
    rng = np.random.default_rng(1)
    ink, drop, keep = [], [], []
    for mat, (pos, nrm, uv) in mob.faces.items():
        sh = mob.shaders.get(mat)
        if sh is not None and sh.cull_back:
            ink.append(mat)
            continue
        if mat in DROP_MATS.get(mob.id, ()):
            drop.append(mat)
            continue
        rgb, a = mob.shade(mat, pos.mean(axis=1), nrm.mean(axis=1), uv.mean(axis=1))
        (drop if a.mean() < 0.5 else keep).append(mat)
    ink_pts = np.concatenate([mob.faces[m][0].reshape(-1, 3) for m in ink]) if ink else np.zeros((0, 3))
    body_pts = np.concatenate([mob.faces[m][0].reshape(-1, 3) for m in keep])
    ink_rgb = np.array([0.01, 0.008, 0.012])
    hull, t = [], 0.01
    if len(ink_pts):
        ip = np.unique(np.round(ink_pts, 5), axis=0)
        bp = np.unique(np.round(body_pts, 5), axis=0)
        sample = ip[rng.choice(len(ip), min(2500, len(ip)), replace=False)]
        d = nearest_dist(sample, bp)
        t = float(np.median(d))
        for mat in keep:
            vp = np.unique(np.round(mob.faces[mat][0].reshape(-1, 3), 5), axis=0)
            s = vp[rng.choice(len(vp), min(400, len(vp)), replace=False)]
            cover = float((nearest_dist(s, ip) < max(2.5 * t, 0.004)).mean())
            if cover > 0.5:
                hull.append(mat)
        m0 = ink[0]
        pos, nrm, uv = mob.faces[m0]
        rgb, a = mob.shade(m0, pos.mean(axis=1), nrm.mean(axis=1), uv.mean(axis=1))
        ink_rgb = rgb[a > 0.5].mean(axis=0) if (a > 0.5).any() else ink_rgb
    protect = {}
    for mat in keep:
        n = len(mob.faces[mat][0])
        if re.search(PROTECT, mat):
            protect[mat] = int(min(n, max(PROTECT_MIN, n * PROTECT_KEEP)))
    return {"ink": ink, "drop": drop, "keep": keep, "hull": hull, "ink_t": t, "ink_rgb": ink_rgb, "protect": protect}


def run_blender(mob, info, work, blender):
    out = os.path.join(work, mob.id + "_dec.json")
    job = {"glb": mob.glb, "out": out, "drop": info["drop"], "ink": info["ink"], "hull": info["hull"],
           "protect": info["protect"], "budget": BUDGET, "ink_t": max(info["ink_t"] * INK_BOOST, INK_MIN)}
    job["crease_deg"] = CREASE_DEG
    job.update(MOB_JOB.get(mob.id, {}))
    job.update(info.get("job_extra", {}))   # per-mob overrides (bestiary_mobs.MOB_TUNE); none by default
    jp = os.path.join(work, mob.id + "_job.json")
    json.dump(job, open(jp, "w", encoding="utf-8"))
    r = subprocess.run([blender, "-b", "--factory-startup", "-P", BLENDER_SCRIPT, "--", jp], capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(out):
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise RuntimeError(f"Blender failed on {mob.id}")
    for line in r.stdout.splitlines():
        if "[mob_decimate]" in line:
            print("  " + line.strip())
    return json.load(open(out, encoding="utf-8"))


# ====================================================================== skeleton + clips
def quat_from_mat(r3):
    t = np.trace(r3)
    if t > 0:
        s = math.sqrt(t + 1.0) * 2
        q = [(r3[2, 1] - r3[1, 2]) / s, (r3[0, 2] - r3[2, 0]) / s, (r3[1, 0] - r3[0, 1]) / s, 0.25 * s]
    elif r3[0, 0] > r3[1, 1] and r3[0, 0] > r3[2, 2]:
        s = math.sqrt(1.0 + r3[0, 0] - r3[1, 1] - r3[2, 2]) * 2
        q = [0.25 * s, (r3[0, 1] + r3[1, 0]) / s, (r3[0, 2] + r3[2, 0]) / s, (r3[2, 1] - r3[1, 2]) / s]
    elif r3[1, 1] > r3[2, 2]:
        s = math.sqrt(1.0 + r3[1, 1] - r3[0, 0] - r3[2, 2]) * 2
        q = [(r3[0, 1] + r3[1, 0]) / s, 0.25 * s, (r3[1, 2] + r3[2, 1]) / s, (r3[0, 2] - r3[2, 0]) / s]
    else:
        s = math.sqrt(1.0 + r3[2, 2] - r3[0, 0] - r3[1, 1]) * 2
        q = [(r3[0, 2] + r3[2, 0]) / s, (r3[1, 2] + r3[2, 1]) / s, 0.25 * s, (r3[1, 0] - r3[0, 1]) / s]
    q = np.array(q)
    return q / np.linalg.norm(q)


def rigid(m):
    """4x4 (maybe scaled) -> rigid 4x4 (scale removed from the rotation columns)."""
    r = m[:3, :3]
    u, _, vt = np.linalg.svd(r)
    rr = u @ vt
    if np.linalg.det(rr) < 0:
        u[:, -1] *= -1
        rr = u @ vt
    out = np.eye(4)
    out[:3, :3] = rr
    out[:3, 3] = m[:3, 3]
    return out


def inv_rigid(m):
    out = np.eye(4)
    out[:3, :3] = m[:3, :3].T
    out[:3, 3] = -m[:3, :3].T @ m[:3, 3]
    return out


class Skeleton:
    """The mob's bones (skin joints still used by the kept geometry), parents, rest and clips in MODEL space
    (scene space x SCALE, rigid)."""

    def __init__(self, mob, used_joint_names):
        self.mob = mob
        names = {i: mob.nodes[i].get("name", f"node{i}") for i in range(len(mob.nodes))}
        jset = set(mob.joints)
        # keep a joint if it, or a descendant joint, carries weights
        keep = set()
        for jt in mob.joints:
            if names[jt] in used_joint_names:
                k = jt
                while k is not None:
                    if k in jset:
                        keep.add(k)
                    k = mob.parent.get(k)
        order = []

        def visit(i):
            if i in keep:
                order.append(i)
            for c in mob.nodes[i].get("children", []):
                visit(c)
        for r in mob.j["scenes"][mob.j.get("scene", 0)]["nodes"]:
            visit(r)
        self.nodes = order
        self.index = {n: k for k, n in enumerate(order)}
        self.names = [names[n] for n in order]
        self.parent = []
        self.chain = []     # per bone: node chain from (exclusive) the parent bone down to (inclusive) the bone
        for n in order:
            chain = [n]
            p = mob.parent.get(n)
            while p is not None and p not in self.index:
                chain.append(p)
                p = mob.parent.get(p)
            self.parent.append(self.index[p] if p is not None else -1)
            self.chain.append(list(reversed(chain)))
        self.rest_local = [self.local(b, {}) for b in range(len(order))]
        self.rest_world = self.worlds(self.rest_local)

    def local(self, b, anim, f=0):
        m = np.eye(4)
        for n in self.chain[b]:
            over = {path: v[min(f, len(v) - 1)] for path, v in anim.get(n, {}).items()}
            m = m @ T.trs_mat(*self.mob.trs(n, over))
        return m

    def worlds(self, locals_):
        out = []
        for b, m in enumerate(locals_):
            p = self.parent[b]
            out.append(m if p < 0 else out[p] @ m)
        return out

    def scaled_rigid(self, m):
        r = rigid(m)
        r[:3, 3] *= SCALE
        return r

    def clip(self, clip):
        anim, frames = self.mob.sample(clip)
        out = []          # per frame, per bone: 4x4 Transform (model space, rigid)
        rest_r = [self.scaled_rigid(m) for m in self.rest_local]
        for f in range(frames):
            loc = [self.local(b, anim, f) for b in range(len(self.nodes))]
            wor = self.worlds(loc)
            rig_loc = [self.scaled_rigid(m) for m in loc]
            rig_wor = []
            for b, m in enumerate(rig_loc):
                p = self.parent[b]
                rig_wor.append(m if p < 0 else rig_wor[p] @ m)
            tr = []
            for b in range(len(self.nodes)):
                ws = np.linalg.norm(wor[b][:3, :3], axis=0).min()
                if ws < 0.05:
                    # Myth hides this bone (scale ~0): park it below the floor instead
                    want = rig_wor[b].copy()
                    want[:3, 3] = [0.0, -HIDE_DROP, 0.0]
                    p = self.parent[b]
                    pw = rig_wor[p] if p >= 0 else np.eye(4)
                    rig_loc[b] = inv_rigid(pw) @ want
                    rig_wor[b] = want
                tr.append(inv_rigid(rest_r[b]) @ rig_loc[b])
            out.append(tr)
        return out, frames


def reduce_track(vals, tol_p, tol_q):
    """vals: (frames, 7) [px,py,pz,qx,qy,qz,qw]: frames (0-based) to keep for linear (slerp ~ lerp) interpolation."""
    n = len(vals)
    if n <= 2:
        return list(range(n))
    keep = [0]
    a = 0
    for b in range(2, n):
        ok = True
        for k in range(a + 1, b):
            u = (k - a) / (b - a)
            lerp = vals[a] + (vals[b] - vals[a]) * u
            q = lerp[3:] / max(np.linalg.norm(lerp[3:]), 1e-9)
            if np.max(np.abs(lerp[:3] - vals[k][:3])) > tol_p or np.max(np.abs(q - vals[k][3:])) > tol_q:
                ok = False
                break
        if not ok:
            keep.append(b - 1)
            a = b - 1
    keep.append(n - 1)
    return keep


def to7(m):
    q = quat_from_mat(m[:3, :3])
    return np.concatenate([m[:3, 3], q])


# ====================================================================== impacts
def mob_impacts():
    src = open(MOB_DEFS, encoding="utf-8").read()
    out = {}
    for mid in MOBS:
        m = re.search(r'"%s":\s*\{(.*?)\n\t\},' % mid, src, re.S)
        if not m:
            continue
        body = m.group(1)
        im = re.search(r'"basic":\s*\{[^}]*"impact":\s*([\d.]+)', body)
        if im:
            out[mid] = float(im.group(1))
        col = re.search(r'"color":\s*Color\(([\d.]+),\s*([\d.]+),\s*([\d.]+)\)', body)
        if col:
            out[mid + ":color"] = [float(col.group(k)) for k in (1, 2, 3)]
    return out


# ====================================================================== build per mob
def srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def build_mob(mob, info, dec):
    tris = dec["tris"]
    verts = dec["verts"]
    used = set()
    for vi, ws in enumerate(verts):
        for w, b in ws[:4]:
            used.add(b)
    sk = Skeleton(mob, used)
    bone_of = {n: k for k, n in enumerate(sk.names)}
    nt = len(tris)
    P = np.zeros((nt, 3, 3))
    N = np.zeros((nt, 3, 3))
    UV = np.zeros((nt, 3, 2))
    VI = np.zeros((nt, 3), dtype=np.int64)
    mats = []
    for k, (mat, corners) in enumerate(tris):
        mats.append(mat)
        for c in range(3):
            x = corners[c]
            P[k, c] = x[0:3]
            N[k, c] = x[3:6]
            UV[k, c] = x[6:8]
            VI[k, c] = x[8]
    mats = np.array(mats)
    # Blender's coordinates must be the source's scene space (sanity check on the bounds)
    lo, hi = P.reshape(-1, 3).min(axis=0), P.reshape(-1, 3).max(axis=0)
    kp = np.concatenate([mob.faces[m][0].reshape(-1, 3) for m in info["keep"]])
    klo, khi = kp.min(axis=0), kp.max(axis=0)
    tol = max(0.08, 0.004 * float((khi - klo).max()))   # 8 cm, or 0.4% of a huge model (Leviathan: 53 m)
    if "src_bounds" in dec:
        # min_island culled small pieces (the output bounds shrink): check Blender's uncut bounds instead, and the
        # output inside them
        blo, bhi = np.array(dec["src_bounds"][0]), np.array(dec["src_bounds"][1])
        if (lo < blo - tol).any() or (hi > bhi + tol).any():
            raise RuntimeError(f"{mob.id}: decimated mesh outside the source bounds ({lo}, {hi} vs {blo}, {bhi})")
        lo, hi = blo, bhi
    if np.abs(lo - klo).max() > tol or np.abs(hi - khi).max() > tol:
        raise RuntimeError(f"{mob.id}: Blender coordinates don't match the glb ({lo}, {hi} vs {klo}, {khi})")
    col = np.zeros((nt, 3))
    fn = np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0])
    fn = fn / np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
    cn = N.mean(axis=1)
    # the face normal, on the side the smooth normals point to (thin parts can have flipped windings)
    flip = (fn * cn).sum(axis=1) < 0
    fn[flip] *= -1
    if SMOOTH_SHADE:
        # per-corner colours: the toon shader runs at each corner with its smooth normal, so the baked light blends
        # across the surface instead of one flat colour per triangle (which read as faceting in game)
        col = np.zeros((nt, 3, 3))
    for mat in set(mats.tolist()):
        sel = mats == mat
        if mat == "__INK__":
            col[sel] = info["ink_rgb"]
            continue
        if SMOOTH_SHADE:
            k = int(sel.sum())
            cp = P[sel].reshape(-1, 3)
            cnr = N[sel].reshape(-1, 3)
            bad = np.linalg.norm(cnr, axis=1) < 0.5
            cnr[bad] = np.repeat(fn[sel], 3, axis=0)[bad]
            rgb, a = mob.shade(mat, cp, cnr, UV[sel].reshape(-1, 2))
            col[sel] = rgb.reshape(k, 3, 3)
        else:
            rgb, a = mob.shade(mat, P[sel].mean(axis=1), fn[sel], UV[sel].mean(axis=1))
            col[sel] = rgb
    # skin: top 4 weights per vertex
    J = np.zeros((nt, 3, 4), dtype=np.int64)
    W = np.zeros((nt, 3, 4))
    for k in range(nt):
        for c in range(3):
            ws = [(w, bone_of[b]) for w, b in verts[VI[k, c]] if b in bone_of][:4]
            s = sum(w for w, _ in ws)
            if s <= 0:
                ws, s = [(1.0, 0)], 1.0
            for q, (w, b) in enumerate(ws):
                J[k, c, q] = b
                W[k, c, q] = w / s
    counts = {}
    for m in mats.tolist():
        counts[m] = counts.get(m, 0) + 1
    return {"mob": mob, "sk": sk, "P": P * SCALE, "N": N, "col": col, "J": J, "W": W, "tris": nt, "counts": counts}


# ====================================================================== glb writer (skinned)
def write_skinned_glb(built, path):
    nodes, meshes, accessors, views, skins = [], [], [], [], []
    blob = bytearray()

    def add_view(data, target=None):
        while len(blob) % 4:
            blob.append(0)
        v = {"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)}
        if target:
            v["target"] = target
        views.append(v)
        blob.extend(data)
        return len(views) - 1

    def add_acc(arr, ctype, typ, target=None, minmax=False):
        fmt = {5126: "<f4", 5123: "<u2", 5125: "<u4"}[ctype]
        a = np.ascontiguousarray(arr.astype(fmt))
        v = add_view(a.tobytes(), target)
        acc = {"bufferView": v, "componentType": ctype, "count": int(a.shape[0]), "type": typ}
        if minmax:
            acc["min"] = [float(x) for x in a.min(axis=0)]
            acc["max"] = [float(x) for x in a.max(axis=0)]
        accessors.append(acc)
        return len(accessors) - 1

    roots = []
    for b in built:
        mob, sk = b["mob"], b["sk"]
        nt = b["tris"]
        P = (b["P"].reshape(-1, 3)) * C
        Nn = (b["N"].reshape(-1, 3)) * C
        Nn = Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
        Nn[np.linalg.norm(Nn, axis=1) < 0.5] = [0, 1, 0]
        cols = srgb(b["col"].reshape(-1, 3)) if b["col"].ndim == 3 else np.repeat(srgb(b["col"]), 3, axis=0)
        C4 = np.concatenate([cols, np.ones((len(cols), 1))], axis=1)
        Jv = b["J"].reshape(-1, 4)
        Wv = b["W"].reshape(-1, 4)
        idx = np.arange(nt * 3, dtype=np.uint32)
        prim = {"attributes": {
            "POSITION": add_acc(P, 5126, "VEC3", 34962, True),
            "NORMAL": add_acc(Nn, 5126, "VEC3", 34962),
            "COLOR_0": add_acc(C4, 5126, "VEC4", 34962),
            "JOINTS_0": add_acc(Jv, 5123, "VEC4", 34962),
            "WEIGHTS_0": add_acc(Wv, 5126, "VEC4", 34962),
        }, "indices": add_acc(idx, 5125, "SCALAR", 34963)}
        meshes.append({"name": mob.name, "primitives": [prim]})
        mesh_node = len(nodes)
        nodes.append({"name": mob.name, "mesh": len(meshes) - 1, "children": []})
        roots.append(mesh_node)
        first = len(nodes)
        rest_written = []
        for k, m in enumerate(sk.rest_local):
            r = sk.scaled_rigid(m)
            q = quat_from_mat(r[:3, :3])
            t = r[:3, 3] * C
            q = np.array([q[0] * C[0], q[1] * C[1], q[2] * C[2], q[3]])   # rotation axis turned with the half turn
            nodes.append({"name": f"{mob.name}_{sk.names[k]}", "translation": [float(x) for x in t],
                          "rotation": [float(x) for x in q]})
            rest_written.append(T.trs_mat(t, q, [1, 1, 1]))
        world = []
        for k in range(len(sk.names)):
            p = sk.parent[k]
            world.append(rest_written[k] if p < 0 else world[p] @ rest_written[k])
            if p < 0:
                nodes[mesh_node]["children"].append(first + k)
            else:
                nodes[first + p].setdefault("children", []).append(first + k)
        ibm = np.array([np.linalg.inv(w).T.reshape(-1) for w in world])
        ia = add_acc(ibm, 5126, "MAT4")
        skins.append({"name": mob.name, "joints": [first + k for k in range(len(sk.names))], "inverseBindMatrices": ia,
                      "skeleton": first})
        nodes[mesh_node]["skin"] = len(skins) - 1
        # sanity: written skin at rest reproduces the written positions (bind = rest)
    while len(blob) % 4:
        blob.append(0)
    gj = {"asset": {"version": "2.0", "generator": "pantheon mob_to_roblox.py"}, "scene": 0,
          "scenes": [{"nodes": roots}], "nodes": nodes, "meshes": meshes, "skins": skins,
          "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}]}
    js = json.dumps(gj, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    out = bytearray(b"glTF") + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(blob))
    out += struct.pack("<I", len(js)) + b"JSON" + js
    out += struct.pack("<I", len(blob)) + b"BIN\x00" + bytes(blob)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    open(path, "wb").write(out)


# ====================================================================== MobKits writer
KIT_HEADER = """-- Generated by roblox/tools/mob_to_roblox.py from myth-arpg/assets/models/mobs/{mid} -- do not edit.
--
-- {name}: the skinned mesh {name} in vfx/Roblox/TrialsRealm1Mobs.glb (ReplicatedStorage.VfxMeshes.Mobs.{name}), its
-- bones named {name}_<bone>. Played by Controllers/Trials/MobBody.lua.
--
-- Conventions (studs, Roblox axes):
--   Model space: Myth's scene space x {scale:g} (metres -> studs), x right, y up, the feet at the origin and the mob
--     FACING +Z (turn it by CFrame.Angles(0, math.pi, 0) to face a part's LookVector).
--   The glb is written turned half round about Y (x, z negated) because Import 3D turns glTF half round: after
--     import mesh and bones are back in model space. Bones are written at the bind pose.
--   Bones[i], Parents[i] (index into Bones, 0 = top bone, its parent is the model origin / the MeshPart).
--   Rest[i] = {{px, py, pz, qx, qy, qz, qw}}: the bone's rest transform relative to its parent = Bone.CFrame
--     (CFrame.new(px, py, pz, qx, qy, qz, qw)).
--   Clips.<Name>.Keys[i] = {{f, px, py, pz, qx, qy, qz, qw, f, ...}}: Bone.Transform at frame f (0-based, Fps per
--     second; between keys lerp the position and slerp the rotation). Bone.CFrame * Bone.Transform = the clip's
--     local pose. A bone with no Keys keeps the identity Transform. Loop clips wrap at Frames - 1 (= frame 0).
--   Bone scale isn't supported by Roblox: Myth's scale keys are dropped; a bone Myth hides by scaling it to ~0 is
--     parked {hide:g} studs below the feet instead.
--   Impact: seconds into Attack when the hit lands (Myth mob_defs). DeathFade: the body fades from Start to
--     Start + Length seconds after the death began. Fx.<Role>: the ToonEffect (kit "Trials") played with the clip
--     from its start: Start = the effect frame at clip time 0, Anchor = where the mob stood in the effect's
--     authored space and Axis its facing there (Myth: ToonEffect.spawn_anchored(id, feet, Anchor, facing, Axis)).
"""


def lua_num_list(vals, nd=4):
    return "{" + ",".join(T.fmt(float(v), nd) for v in vals) + "}"


def clip_source(mob, src):
    """The Myth clip standing in for `src` (bosses name their basic / locomotion clips their own way)."""
    if src in mob.anims:
        return src
    for alt in CLIP_FALLBACK.get(src, []):
        if alt in mob.anims:
            return alt
    raise RuntimeError(f"{mob.id}: no clip for {src} (has {sorted(mob.anims)})")


def write_kit(b, impacts, out_dir):
    mob, sk = b["mob"], b["sk"]
    lines = [KIT_HEADER.format(mid=mob.id, name=mob.name, scale=SCALE, hide=HIDE_DROP).replace(
        "TrialsRealm1Mobs.glb", os.path.basename(OUT_MOBS_GLB)), "return {"]
    rep = mob.meta.get("report", {})
    lines.append(f'\tMobId = "{mob.name}",')
    lines.append(f'\tMythId = "{mob.id}",')
    lines.append(f"\tScale = {T.fmt(SCALE)},")
    lines.append(f"\tHeight = {T.fmt(rep.get('height', 2.0) * SCALE, 3)},")
    lines.append(f"\tWidth = {T.fmt(rep.get('width', 1.0) * SCALE, 3)},")
    col = impacts.get(mob.id + ":color", [0.7, 0.6, 0.5])
    lines.append(f"\tColor = {lua_num_list(col, 3)},")
    lines.append(f"\tTriangles = {b['tris']},")
    lines.append("\tBones = {" + ",".join(json.dumps(f"{mob.name}_{n}") for n in sk.names) + "},")
    lines.append("\tParents = {" + ",".join(str(p + 1) for p in sk.parent) + "},")
    lines.append("\tRest = {")
    for m in sk.rest_local:
        lines.append("\t\t" + lua_num_list(to7(sk.scaled_rigid(m)), 5) + ",")
    lines.append("\t},")
    lines.append("\tClips = {")
    clip_len = {}
    clip_list = [(name, clip_source(mob, src)) for name, src in CLIPS.items()]
    clip_list += [(pascal(src), src) for src in EXTRA_CLIPS.get(mob.id, []) if src in mob.anims]
    for name, src in clip_list:
        tr, frames = sk.clip(src)
        fps = float(mob.meta.get("fps", 30))
        if name not in CLIPS and EXTRA_MAX and frames > EXTRA_MAX * fps + 1:
            frames = int(EXTRA_MAX * fps) + 1      # --extra-max: a boss move is only seen for its first seconds
            tr = tr[:frames]
        clip_len[name] = (frames - 1) / fps
        lines.append(f"\t\t{name} = {{")
        lines.append(f"\t\t\tFps = {T.fmt(fps)}, Frames = {frames}, Length = {T.fmt((frames - 1) / fps)}, Loop = {'true' if name in LOOPING else 'false'},")
        lines.append("\t\t\tKeys = {")
        nk = 0
        for bi in range(len(sk.names)):
            vals = [to7(tr[f][bi]) for f in range(frames)]
            for f in range(1, frames):          # quaternion hemisphere continuity
                if np.dot(vals[f][3:], vals[f - 1][3:]) < 0:
                    vals[f][3:] *= -1
            vals = np.array(vals)
            if np.abs(vals[:, :3]).max() < 1e-4 and np.abs(np.abs(vals[:, 6]) - 1).max() < 1e-6:
                lines.append("\t\t\t\tfalse,")
                continue
            keep = reduce_track(vals, POS_TOL * TOL_MULT, ROT_TOL * TOL_MULT)
            flat = []
            for k in keep:
                flat.append(k)
                flat.extend(vals[k])
            nk += len(keep)
            lines.append("\t\t\t\t" + lua_num_list(flat, 4) + ",")
        lines.append("\t\t\t},")
        lines.append("\t\t},")
    lines.append("\t},")
    imp = impacts.get(mob.id, rep.get("clips", {}).get(clip_source(mob, "attack"), {}).get("impact", 0.5))
    lines.append(f"\tImpact = {T.fmt(imp, 3)},")
    if EXTRA_CLIPS.get(mob.id):
        # --extra-clips: the extra (ability) clips' hit times, as MobKits/Extra's Impacts (MobBody reads kit.Impacts)
        ex = []
        for src in EXTRA_CLIPS[mob.id]:
            if src not in mob.anims or pascal(src) not in clip_len:
                continue
            ci = rep.get("clips", {}).get(src, {})
            hit = ci.get("impact", min(max(clip_len[pascal(src)] * EXTRA_IMPACT, 0.35), EXTRA_IMPACT_MAX))
            ex.append(f"{pascal(src)} = {T.fmt(float(hit), 3)}")
        lines.append("\tImpacts = { " + ", ".join(ex) + " },")
    lines.append(f"\tDeathFade = {{ Start = {T.fmt(clip_len['Death'] + DEATH_HOLD, 3)}, Length = {T.fmt(DEATH_FADE, 3)} }},")
    lines.append("\tFx = {")
    for role, key in (("Attack", "attack"), ("Death", "death")):
        e = mob.fx.get(key)
        if not e:
            continue
        parts = [f'Id = "{e["id"]}"', f"Start = {T.fmt(float(e.get('start', 1)))}",
                 f"Frames = {int(e.get('frames', 0))}", f"Anchor = {lua_num_list(e.get('anchor', [0, 0, 0]))}",
                 f"Axis = {lua_num_list(e.get('axis', [0, 0, 1]))}"]
        if e.get("target"):
            parts.append(f"Target = {lua_num_list(e['target'])}")
        lines.append(f"\t\t{role} = {{ " + ", ".join(parts) + " },")
    lines.append("\t},")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    os.makedirs(out_dir, exist_ok=True)
    open(os.path.join(out_dir, mob.name + ".lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text)


# ====================================================================== effects
def cluster_decimate(P, Nn, Cc, F, target):
    """Vertex-clustering decimation of one triangle soup to ~target triangles; bounds kept exactly."""
    if len(F) <= target:
        return P, Nn, Cc, F
    lo, hi = P.min(axis=0), P.max(axis=0)
    size = np.maximum(hi - lo, 1e-6)
    q = np.round((P - lo) / size.max() * 1e5).astype(np.int64)
    _, weld = np.unique(q, axis=0, return_inverse=True)
    weld = weld.reshape(-1)

    def attempt(cells):
        cell = np.floor((P - lo) / size.max() * cells).astype(np.int64)
        cell = np.minimum(cell, cells - 1)
        key = cell[:, 0] * (cells + 1) ** 2 + cell[:, 1] * (cells + 1) + cell[:, 2]
        uk, cid = np.unique(key, return_inverse=True)
        cid = cid.reshape(-1)
        nf = cid[F]
        ok = (nf[:, 0] != nf[:, 1]) & (nf[:, 1] != nf[:, 2]) & (nf[:, 0] != nf[:, 2])
        nf = nf[ok]
        # keep both windings of a triangle (front + reversed copy) but drop exact duplicates: rotate each so its
        # smallest index leads (same vertices + opposite winding stay distinct)
        r = np.argmin(nf, axis=1)
        rot = np.stack([nf[np.arange(len(nf)), (r + k) % 3] for k in range(3)], axis=1)
        _, first = np.unique(rot, axis=0, return_index=True)
        nf = nf[np.sort(first)]
        return cid, len(uk), nf

    lo_c, hi_c = 1, 256
    best = None
    while lo_c <= hi_c:
        mid = (lo_c + hi_c) // 2
        cid, nv, nf = attempt(mid)
        if len(nf) <= target:
            best = (cid, nv, nf)
            lo_c = mid + 1
        else:
            hi_c = mid - 1
    if best is None or len(best[2]) < 2:
        return P, Nn, Cc, F
    cid, nv, nf = best
    cnt = np.bincount(cid, minlength=nv)[:, None]
    NP = np.zeros((nv, 3))
    np.add.at(NP, cid, P)
    NP /= np.maximum(cnt, 1)
    NC = np.zeros((nv, 3))
    np.add.at(NC, cid, Cc)
    NC /= np.maximum(cnt, 1)
    # per-corner normals: split the vertices again per (cell, side) so the reversed copies keep their own normal
    fnrm = np.cross(NP[nf[:, 1]] - NP[nf[:, 0]], NP[nf[:, 2]] - NP[nf[:, 0]])
    fnrm /= np.maximum(np.linalg.norm(fnrm, axis=1, keepdims=True), 1e-12)
    used = np.unique(nf)
    remap = -np.ones(nv, dtype=np.int64)
    remap[used] = np.arange(len(used))
    out_p = NP[used]
    out_c = NC[used]
    out_f = remap[nf]
    # corners flat-shaded: one vertex per corner
    fp = out_p[out_f].reshape(-1, 3)
    fc = out_c[out_f].reshape(-1, 3)
    fnn = np.repeat(fnrm, 3, axis=0)
    ff = np.arange(len(fp)).reshape(-1, 3)
    # keep the bounding box exactly (ToonEffect sizes each part from the source bounds)
    nlo, nhi = fp.min(axis=0), fp.max(axis=0)
    span = np.where(nhi - nlo > 1e-9, (hi - lo) / np.maximum(nhi - nlo, 1e-9), 1.0)
    fp = lo + (fp - nlo) * span
    return fp, fnn, fc, ff


def convert_fx(mobs, out_glb, out_dir, prefix="TrialsFx"):
    bank = T.MeshBank(prefix)
    bank.prefix = prefix
    report = []
    effects = []
    os.makedirs(out_dir, exist_ok=True)
    for mid in mobs:
        for role in ("attack", "death"):
            d = os.path.join(VFX_DIR, f"mob_{mid}_{role}")
            if not os.path.isdir(d):
                report.append(f"missing {d}")
                continue
            before = set(m[0] for m in bank.meshes)
            e = T.convert_effect(d, bank, report)
            e["_meshes"] = [m[0] for m in bank.meshes if m[0] not in before]
            effects.append(e)
    tris = {m[0]: len(m[4]) for m in bank.meshes}
    per = {e["Id"]: sum(tris[n] for n in e["_meshes"]) for e in effects}
    # water-fill: every effect gets at most `cap` triangles, cap chosen so the total fits FX_BUDGET
    total = sum(per.values())
    cap = max(per.values()) if per else 0
    if total > FX_BUDGET:
        lo, hi = 0, cap
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if sum(min(v, mid) for v in per.values()) <= FX_BUDGET:
                lo = mid
            else:
                hi = mid
        cap = lo
    index = {m[0]: k for k, m in enumerate(bank.meshes)}
    after = {}
    for e in effects:
        have = per[e["Id"]]
        if have > cap:
            names = e["_meshes"]
            small = sum(tris[n] for n in names if tris[n] <= 24)
            big = have - small
            r = max((cap - small) / max(big, 1), 0.05)
            for n in names:
                if tris[n] <= 24:
                    continue
                name, P, Nn, Cc, F = bank.meshes[index[n]]
                P2, N2, C2, F2 = cluster_decimate(P, Nn, Cc, F, max(8, int(len(F) * r)))
                bank.meshes[index[n]] = (name, P2, N2, C2, F2)
        after[e["Id"]] = sum(len(bank.meshes[index[n]][4]) for n in e["_meshes"])
    for e in effects:
        e.pop("_meshes")
        T.write_effect(e, out_dir)
    T.write_glb(bank, out_glb)
    for k in per:
        print(f"  fx {k}: {per[k]} -> {after[k]} triangles")
    print(f"  fx total {sum(after.values())} triangles, {len(bank.meshes)} meshes -> {out_glb}")
    for r in report:
        print("  !", r)
    return after, len(bank.meshes)


# ====================================================================== main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=BLENDER)
    ap.add_argument("--mobs", default=",".join(MOBS))
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "mob_to_roblox"))
    ap.add_argument("--skip-fx", action="store_true")
    ap.add_argument("--skip-mobs", action="store_true")
    ap.add_argument("--realm", type=int, default=1)
    # boss packs (ONLINE.md wave 5): --pack-name TrialsBosses1 writes vfx/Roblox/TrialsBosses1.glb (+ ...Fx.glb), its fx
    # meshes named <pack>Fx####; --kit-prefix Boss names the meshes / kits Boss<MobId>; --budget sets the triangle
    # budget; --extra-clips "zodd:slash+pierce,moloch:meteor_rain" also writes those Myth clips into the kit (PascalCase)
    ap.add_argument("--pack-name")
    ap.add_argument("--kit-prefix", default="")
    ap.add_argument("--budget", type=int)
    ap.add_argument("--extra-clips", default="")
    ap.add_argument("--extra-max", type=float, default=0.0)
    ap.add_argument("--tol-mult", type=float, default=1.0)
    args = ap.parse_args()
    global OUT_MOBS_GLB, OUT_FX_GLB, BUDGET, EXTRA_MAX, TOL_MULT
    EXTRA_MAX, TOL_MULT = args.extra_max, args.tol_mult
    fx_prefix = "TrialsFx"
    if args.realm != 1:
        if args.mobs == ",".join(MOBS):
            sys.exit("--realm other than 1 needs --mobs")
        OUT_MOBS_GLB = os.path.join(REPO, "vfx", "Roblox", f"TrialsRealm{args.realm}Mobs.glb")
        OUT_FX_GLB = os.path.join(REPO, "vfx", "Roblox", f"TrialsRealm{args.realm}Fx.glb")
        fx_prefix = f"TrialsR{args.realm}Fx"
    if args.pack_name:
        if args.mobs == ",".join(MOBS):
            sys.exit("--pack-name needs --mobs")
        OUT_MOBS_GLB = os.path.join(REPO, "vfx", "Roblox", f"{args.pack_name}.glb")
        OUT_FX_GLB = os.path.join(REPO, "vfx", "Roblox", f"{args.pack_name}Fx.glb")
        fx_prefix = f"{args.pack_name}Fx"
    if args.budget:
        BUDGET = args.budget
    for spec in filter(None, args.extra_clips.split(",")):
        mid, _, clips = spec.partition(":")
        EXTRA_CLIPS[mid] = [c for c in clips.split("+") if c]
    mobs = [m for m in args.mobs.split(",") if m]
    os.makedirs(args.work, exist_ok=True)
    if not args.skip_mobs:
        impacts = mob_impacts()
        built = []
        for mid in mobs:
            mob = Mob(mid)
            mob.name = args.kit_prefix + mob.name
            info = analyse(mob)
            print(f"{mid}: ink {info['ink']} t={info['ink_t']:.4f}, drop {info['drop']}, hull {len(info['hull'])}/{len(info['keep'])} materials")
            dec = run_blender(mob, info, args.work, args.blender)
            b = build_mob(mob, info, dec)
            built.append(b)
            size = write_kit(b, impacts, OUT_KITS)
            print(f"  {mob.name}: {b['tris']} triangles, {len(b['sk'].names)} bones, kit {size // 1024} KB; "
                  f"ink {b['counts'].get('__INK__', 0)}, protected " + ", ".join(
                      f"{m} {len(mob.faces[m][0])}->{b['counts'].get(m, 0)}" for m in info["protect"]))
        write_skinned_glb(built, OUT_MOBS_GLB)
        print(f"-> {OUT_MOBS_GLB}")
    if not args.skip_fx:
        convert_fx(mobs, OUT_FX_GLB, OUT_FX_LUA, fx_prefix)


if __name__ == "__main__":
    main()
