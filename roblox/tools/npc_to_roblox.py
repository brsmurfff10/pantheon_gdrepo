"""Builds Pantheon Online's NPC bodies (ONLINE.md wave 5 "Bodies: one toon style"): Blender toon NPCs on the Myth
vendor rig, baked like the mobs, for NpcView.

    python -X utf8 roblox/tools/npc_to_roblox.py [--npcs Oracle,Charon] [--blender <exe>] [--work <dir>] [--jobs 4]
                                                 [--skip-build] [--skip-review] [--preview]

Steps (per NPC id in Shared/Online/Npcs.lua; bounty boards -- Figure.Kind "Board" -- are objects and skipped):
  1. npc_bodies_blender.py (headless Blender, `--jobs` processes): the body on the vendor rig (male / female / elder /
     child / stout), the costume from its Look text, the clips (vendor Idle + Idle_* + Walk, and Talk / Wave / Bow /
     Cheer / Point), one joined skinned mesh with one material per palette swatch -> <work>/glb/<NpcId>.glb + .json;
  2. mob_decimate_blender.py (the mob pre-pass, unchanged): Collapse-decimates to BUDGET triangles with the face
     swatches (eyes, brows, mouth) protected and rebuilds the ink as an inverted hull of the decimated body;
  3. bake (here): each triangle's toon colour from its swatch at the rest pose seen from Pantheon's camera direction,
     with the light model of the Myth mob shaders (Blender sun SUN_L, lambert x 0.8 x 0.6 + |N.V| x 0.5 + 0.08, four
     bands: lit / base / shade / deep), stored as sRGB COLOR_0; the hull gets the mob ink colour;
  4. writes the packs vfx/Roblox/NpcBodies<N>.glb (<= PACK_BYTES each; import to ReplicatedStorage.VfxMeshes.Npcs),
     the kits StarterPlayerScripts/NpcKits/<NpcId>.lua (MobKits format + Roles), and review glbs (<work>/review:
     the same mesh with the kit's clips as glTF animations) that npc_review_blender.py renders into vfx/notes/npcs.

Conventions are mob_to_roblox's (see its docstring and the NpcKits header): model space = the Blender glb's scene
space x Scale x 3 (metres -> studs; Scale < 1 for children), the NPC facing +Z, feet at the origin; the pack is written
turned half round about Y for Import 3D; Bone.CFrame = Rest, Bone.Transform = the clip key. Bones are the vendor rig's
Mixamo names without the "mixamorig:" prefix, prefixed "<NpcId>_" in the pack.
"""
import argparse
import json
import math
import os
import re
import struct
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mob_to_roblox as M  # noqa: E402
import toon_to_roblox as T  # noqa: E402

REPO = M.REPO
SRC = os.path.join(REPO, "roblox", "src")
NPCS_LUA = os.path.join(SRC, "ReplicatedStorage", "Shared", "Online", "Npcs.lua")
SPS = M.SPS
OUT_KITS = os.path.join(SPS, "NpcKits")
OUT_DIR = os.path.join(REPO, "vfx", "Roblox")
NOTES = os.path.join(REPO, "vfx", "notes", "npcs")
BUILD_SCRIPT = os.path.join(HERE, "npc_bodies_blender.py")
REVIEW_SCRIPT = os.path.join(HERE, "npc_review_blender.py")
BLENDER = M.BLENDER

BUDGET = 7000                 # triangles per NPC, body + ink hull (the mobs' budget)
PACK_BYTES = 8_400_000        # a pack is closed before it would pass this (the mob packs are ~8.6 MB)
BASE_SCALE = 3.0              # metres -> studs (the mobs' and champions' scale)
INK_T = 0.014                 # metres: hull thickness (the champion bodies' 1-1.4 cm; mob INK_MIN 1.3 cm)
INK_RGB = np.array([0.012, 0.009, 0.014])      # linear: the mob ink
FACE = re.compile(r"^SW_(eye_white|iris_.*|pupil|mouth|brow.*|hair_.*_brow)$")
NO_HULL = re.compile(r"^SW_(eye_white|pupil|mouth)$")
FPS = 30
POS_TOL = 0.004
ROT_TOL = 0.003
MX = "mixamorig:"


# ====================================================================== Npcs.lua
def parse_npcs(path=NPCS_LUA):
    """[{Id, Zone, Name, Look, Gender, Kind}] for every defs.<Id> = { ... } block."""
    src = open(path, encoding="utf-8").read()
    out = []
    heads = list(re.finditer(r"^defs(?:\.(\w+)|\[\"(\w+)\"\])\s*=\s*\{", src, re.M))
    for k, m in enumerate(heads):
        nid = m.group(1) or m.group(2)
        end = heads[k + 1].start() if k + 1 < len(heads) else len(src)
        body = src[m.end():end]

        def field(name):
            f = re.search(r"^\t%s\s*=\s*\"((?:[^\"\\]|\\.)*)\"" % name, body, re.M)
            return f.group(1) if f else None
        kind = re.search(r"Figure\s*=\s*\{[^}]*Kind\s*=\s*\"(\w+)\"", body)
        out.append({"Id": nid, "Zone": field("Zone"), "Name": field("Name"), "Look": field("Look") or "",
                    "Gender": field("Gender") or "male", "Kind": kind.group(1) if kind else "Figure"})
    return out


def people(npcs):
    return [n for n in npcs if n["Kind"] != "Board"]


# ====================================================================== step 1: Blender bodies
def run_build(npcs, work, blender, jobs, preview):
    os.makedirs(work, exist_ok=True)
    chunks = [npcs[i::jobs] for i in range(jobs)]
    chunks = [c for c in chunks if c]

    def one(k, chunk):
        jp = os.path.join(work, f"build_job{k}.json")
        json.dump({"work": work, "npcs": chunk, "preview": preview}, open(jp, "w", encoding="utf-8"))
        log = os.path.join(work, f"build_job{k}.log")
        with open(log, "w", encoding="utf-8") as fh:
            subprocess.run([blender, "-b", "--factory-startup", "-P", BUILD_SCRIPT, "--", jp], stdout=fh,
                           stderr=subprocess.STDOUT)
        lines = open(log, encoding="utf-8", errors="replace").read().splitlines()
        return [l for l in lines if l.startswith("[npc]") or "Error" in l or "Traceback" in l]

    with ThreadPoolExecutor(len(chunks)) as ex:
        for lines in ex.map(lambda a: one(*a), enumerate(chunks)):
            for l in lines:
                print("  " + l)


# ====================================================================== step 2: decimate + ink hull (the mob pre-pass)
class NpcSource(M.Mob):
    """An NPC glb from npc_bodies_blender.py read like a Myth mob (one skinned mesh, primitives per swatch material)."""

    def __init__(self, nid, work):
        self.id = nid
        self.name = nid
        self.glb = os.path.join(work, "glb", nid + ".glb")
        self.j, self.bin = T.read_glb(self.glb)
        self.meta = json.load(open(os.path.join(work, "glb", nid + ".json"), encoding="utf-8"))
        self.fx = {}
        self.shaders = {}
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
            raise RuntimeError(f"{nid}: inverse bind matrices are not the rest pose's inverse ({err})")
        self.mats = [m.get("name", "") for m in j.get("materials", [])]
        mesh_node = next(n for n in self.nodes if "skin" in n)
        prims = j["meshes"][mesh_node["mesh"]]["primitives"]
        self.faces = {}
        allp = []
        for pr in prims:
            a = pr["attributes"]
            pos = T.accessor(j, self.bin, a["POSITION"])
            nrm = T.accessor(j, self.bin, a["NORMAL"])
            uv = T.accessor(j, self.bin, a["TEXCOORD_0"]) if "TEXCOORD_0" in a else np.zeros((len(pos), 2))
            idx = T.accessor(j, self.bin, pr["indices"]).astype(np.int64).reshape(-1, 3)
            self.faces[self.mats[pr["material"]]] = (pos[idx], nrm[idx], uv[idx])
            allp.append(pos)
        allp = np.concatenate(allp)
        self.lo, self.hi = allp.min(axis=0), allp.max(axis=0)
        self.anims = {a["name"]: a for a in j["animations"]}


def run_decimate(src, work, blender):
    mats = list(src.faces)
    protect = {}
    for m in mats:
        if FACE.match(m) or m.startswith("SWF_"):
            n = len(src.faces[m][0])
            protect[m] = int(min(n, max(M.PROTECT_MIN, n * 0.45)))
    hull = [m for m in mats if not (NO_HULL.match(m) or m.startswith("SWF_"))]
    out = os.path.join(work, "dec", src.id + ".json")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    job = {"glb": src.glb, "out": out, "drop": [], "ink": [], "hull": hull, "protect": protect, "budget": BUDGET,
           "ink_t": INK_T, "crease_deg": 55}
    jp = os.path.join(work, "dec", src.id + "_job.json")
    json.dump(job, open(jp, "w", encoding="utf-8"))
    r = subprocess.run([blender, "-b", "--factory-startup", "-P", M.BLENDER_SCRIPT, "--", jp], capture_output=True,
                       text=True)
    if r.returncode != 0 or not os.path.exists(out):
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise RuntimeError(f"Blender decimation failed on {src.id}")
    return json.load(open(out, encoding="utf-8"))


# ====================================================================== step 3: bake
SUN_L = np.array([0.45059, -0.35046, 0.82107])       # Blender space (the Myth mob shaders' sun)
SUN_E, AMB_E = 3.0, 0.0123
BANDS = (0.82, 0.546667, 0.273333)
GLOW = {"ember", "ember_hi", "amber"}


def srgb_to_lin(c):
    c = np.asarray(c, float)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def ramp(base):
    """Four toon tones of a palette colour (linear), like the mob materials' ramps (lit / base / shade / deep). The
    palette colour is the SHADE tone: from Pantheon's camera most faces (the fronts) land in the mobs' third band,
    whose ramp colours are authored as the material's proper colour; tops and sun-side faces get lighter."""
    warm = np.array([1.0, 0.985, 0.95])
    lit = np.minimum(1.0, base * 1.95 + 0.06) * warm
    mid = np.minimum(1.0, base * 1.42 + 0.015)
    shade = base
    deep = np.power(base, 1.15) * 0.42
    return lit, mid, shade, deep


def toon_colours(swatch_rgb, fn_gltf):
    """Per-face colour (linear) of faces with glTF-space normals fn, one swatch colour each (sRGB), seen from Pantheon's
    camera with the mob light model."""
    nb = T.F_blender_dir(fn_gltf)
    view = T.F_blender_dir(T.CAM_DIR[None, :])[0]
    lam = SUN_E / math.pi * np.maximum(nb @ SUN_L, 0.0) + AMB_E
    v = 0.8 * lam * 0.6 + np.abs(nb @ view) * 0.5 + 0.08
    base = srgb_to_lin(swatch_rgb)
    lit, mid, shade, deep = ramp(base)
    out = np.where((v >= BANDS[0])[:, None], lit, np.where((v >= BANDS[1])[:, None], mid,
                                                             np.where((v >= BANDS[2])[:, None], shade, deep)))
    return out


class NpcSkeleton(M.Skeleton):
    def __init__(self, src, used, scale):
        self.k = scale
        super().__init__(src, used)

    def scaled_rigid(self, m):
        r = M.rigid(m)
        r[:3, 3] *= self.k
        return r


def bone_name(n):
    return n.replace(MX, "")


def build_npc(src, dec):
    meta = src.meta
    scale = BASE_SCALE * float(meta.get("Scale", 1.0))
    tris, verts = dec["tris"], dec["verts"]
    used = set()
    for ws in verts:
        for w, b in ws[:4]:
            used.add(b)
    sk = NpcSkeleton(src, used, scale)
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
    col = np.zeros((nt, 3))
    sw = meta["Swatches"]
    for mat in set(mats.tolist()):
        sel = mats == mat
        if mat == "__INK__":
            col[sel] = INK_RGB
            continue
        name = mat.split("_", 1)[1] if mat.startswith(("SW_", "SWF_")) else mat
        rgb = np.array(sw.get(mat, [0.7, 0.7, 0.7]), float)
        if name in GLOW:
            col[sel] = ramp(srgb_to_lin(rgb))[1]
        else:
            col[sel] = toon_colours(np.tile(rgb, (int(sel.sum()), 1)), fn[sel])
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
    Ps = P * scale
    lo, hi = Ps.reshape(-1, 3).min(axis=0), Ps.reshape(-1, 3).max(axis=0)
    return {"src": src, "sk": sk, "scale": scale, "P": Ps, "N": N, "col": col, "J": J, "W": W, "tris": nt,
            "counts": counts, "height": float(hi[1]), "width": float(max(hi[0] - lo[0], hi[2] - lo[2]))}


# ====================================================================== step 4: glb writers
def corner_arrays(b, turned):
    """Indexed vertex arrays (corners sharing position, normal, colour and skin are welded)."""
    Cm = M.C if turned else np.array([1.0, 1.0, 1.0])
    P = b["P"].reshape(-1, 3) * Cm
    Nn = b["N"].reshape(-1, 3) * Cm
    Nn = Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
    Nn[np.linalg.norm(Nn, axis=1) < 0.5] = [0, 1, 0]
    cols = np.repeat(M.srgb(b["col"]), 3, axis=0)
    Jv = b["J"].reshape(-1, 4).astype(float)
    Wv = b["W"].reshape(-1, 4)
    key = np.concatenate([np.round(P, 4), np.round(Nn, 3), np.round(cols, 3), Jv, np.round(Wv, 3)], axis=1)
    uniq, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    inv = inv.reshape(-1)
    return P[first], Nn[first], cols[first], b["J"].reshape(-1, 4)[first], Wv[first], inv.astype(np.uint32)


class GlbWriter:
    def __init__(self):
        self.nodes, self.meshes, self.accessors, self.views, self.skins, self.anims = [], [], [], [], [], []
        self.blob = bytearray()
        self.roots = []

    def view(self, data, target=None):
        while len(self.blob) % 4:
            self.blob.append(0)
        v = {"buffer": 0, "byteOffset": len(self.blob), "byteLength": len(data)}
        if target:
            v["target"] = target
        self.views.append(v)
        self.blob.extend(data)
        return len(self.views) - 1

    def acc(self, arr, ctype, typ, target=None, minmax=False):
        fmt = {5126: "<f4", 5123: "<u2", 5125: "<u4"}[ctype]
        a = np.ascontiguousarray(np.asarray(arr).astype(fmt))
        v = self.view(a.tobytes(), target)
        acc = {"bufferView": v, "componentType": ctype, "count": int(a.shape[0]), "type": typ}
        if minmax:
            mn = a.min(axis=0) if a.ndim > 1 else [a.min()]
            mx = a.max(axis=0) if a.ndim > 1 else [a.max()]
            acc["min"] = [float(x) for x in np.atleast_1d(mn)]
            acc["max"] = [float(x) for x in np.atleast_1d(mx)]
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def add_body(self, b, name, turned, bone_prefix, separate_armature=False):
        sk = b["sk"]
        P, Nn, Cc, J, W, idx = corner_arrays(b, turned)
        C4 = np.concatenate([Cc, np.ones((len(Cc), 1))], axis=1)
        prim = {"attributes": {
            "POSITION": self.acc(P, 5126, "VEC3", 34962, True),
            "NORMAL": self.acc(Nn, 5126, "VEC3", 34962),
            "COLOR_0": self.acc(C4, 5126, "VEC4", 34962),
            "JOINTS_0": self.acc(J, 5123, "VEC4", 34962),
            "WEIGHTS_0": self.acc(W, 5126, "VEC4", 34962),
        }, "indices": self.acc(idx, 5125, "SCALAR", 34963)}
        self.meshes.append({"name": name, "primitives": [prim]})
        mesh_node = len(self.nodes)
        self.nodes.append({"name": name, "mesh": len(self.meshes) - 1})
        self.roots.append(mesh_node)
        holder = mesh_node
        if separate_armature:
            holder = len(self.nodes)
            self.nodes.append({"name": name + "_Armature"})
            self.roots.append(holder)
        first = len(self.nodes)
        Cm = M.C if turned else np.array([1.0, 1.0, 1.0])
        rest_written = []
        for k, m in enumerate(sk.rest_local):
            r = sk.scaled_rigid(m)
            q = M.quat_from_mat(r[:3, :3])
            t = r[:3, 3] * Cm
            q = np.array([q[0] * Cm[0], q[1] * Cm[1], q[2] * Cm[2], q[3]])
            self.nodes.append({"name": f"{bone_prefix}{bone_name(sk.names[k])}", "translation": [float(x) for x in t],
                               "rotation": [float(x) for x in q]})
            rest_written.append(T.trs_mat(t, q, [1, 1, 1]))
        world = []
        for k in range(len(sk.names)):
            p = sk.parent[k]
            world.append(rest_written[k] if p < 0 else world[p] @ rest_written[k])
            if p < 0:
                self.nodes[holder].setdefault("children", []).append(first + k)
            else:
                self.nodes[first + p].setdefault("children", []).append(first + k)
        ibm = np.array([np.linalg.inv(w).T.reshape(-1) for w in world])
        self.skins.append({"name": name, "joints": [first + k for k in range(len(sk.names))],
                           "inverseBindMatrices": self.acc(ibm, 5126, "MAT4"), "skeleton": first})
        self.nodes[mesh_node]["skin"] = len(self.skins) - 1
        return first

    def add_clip(self, b, first, clip_name, frames_tr, fps):
        """glTF animation of the kit's Transform keys: node local = Rest * Transform (review files only)."""
        sk = b["sk"]
        n = len(frames_tr)
        times = self.acc(np.arange(n, dtype=float) / fps, 5126, "SCALAR", None, True)
        samplers, channels = [], []
        for k in range(len(sk.names)):
            rest = sk.scaled_rigid(sk.rest_local[k])
            ts, qs = [], []
            prev = None
            for f in range(n):
                m = rest @ frames_tr[f][k]
                q = M.quat_from_mat(m[:3, :3])
                if prev is not None and np.dot(q, prev) < 0:
                    q = -q
                prev = q
                ts.append(m[:3, 3])
                qs.append(q)
            samplers.append({"input": times, "output": self.acc(np.array(ts), 5126, "VEC3"), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": first + k, "path": "translation"}})
            samplers.append({"input": times, "output": self.acc(np.array(qs), 5126, "VEC4"), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": first + k, "path": "rotation"}})
        self.anims.append({"name": clip_name, "samplers": samplers, "channels": channels})

    def size(self):
        return len(self.blob) + 4000 + 400 * len(self.nodes)

    def write(self, path, generator="pantheon npc_to_roblox.py"):
        while len(self.blob) % 4:
            self.blob.append(0)
        gj = {"asset": {"version": "2.0", "generator": generator}, "scene": 0, "scenes": [{"nodes": self.roots}],
              "nodes": self.nodes, "meshes": self.meshes, "skins": self.skins, "accessors": self.accessors,
              "bufferViews": self.views, "buffers": [{"byteLength": len(self.blob)}]}
        if self.anims:
            gj["animations"] = self.anims
        js = json.dumps(gj, separators=(",", ":")).encode()
        while len(js) % 4:
            js += b" "
        out = bytearray(b"glTF") + struct.pack("<II", 2, 12 + 8 + len(js) + 8 + len(self.blob))
        out += struct.pack("<I", len(js)) + b"JSON" + js
        out += struct.pack("<I", len(self.blob)) + b"BIN\x00" + bytes(self.blob)
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        open(path, "wb").write(out)
        return len(out)


# ====================================================================== NpcKits writer
KIT_HEADER = """-- Generated by roblox/tools/npc_to_roblox.py (npc_bodies_blender.py on the Myth vendor rig) -- do not edit.
--
-- {name}: the skinned mesh {name} in vfx/Roblox/{pack} (ReplicatedStorage.VfxMeshes.Npcs.{name}), its bones named
-- {name}_<bone> (the vendor rig's Mixamo names). Played by Controllers/Online/NpcBody.lua for NpcView.
--
-- Conventions (studs, Roblox axes; the MobKits format, see MobKits/*.lua and roblox/tools/mob_to_roblox.py):
--   Model space: the Blender glb's scene space x {scale:g} (metres -> studs{child}), x right, y up, the feet at the
--     origin and the NPC FACING +Z. The pack is written turned half round about Y (Import 3D turns glTF half round).
--   Bones[i], Parents[i] (0 = top bone), Rest[i] = {{px, py, pz, qx, qy, qz, qw}} = Bone.CFrame.
--   Clips.<Name>.Keys[i] = {{f, px, py, pz, qx, qy, qz, qw, f, ...}}: Bone.Transform at frame f (Fps per second; lerp
--     the position, slerp the rotation); a bone with no Keys (false) keeps the identity Transform. Loop clips wrap at
--     Frames - 1 (= frame 0). Every clip starts and ends on the Idle's first pose.
--   Roles: Idle = the idle variants to cycle (Idle loops; the Idle_* play once and return), Talk (loops while in
--     conversation), Greet (once, when a dialog opens), Walk (loops; WalkSpeed studs/s in place). Clips also holds
--     the spare gestures (Bow, Cheer, Wave, Point when a hand is free).
--   Held = which hands hold a prop (R / L).
"""


def lua_list(vals, nd=4):
    return "{" + ",".join(T.fmt(float(v), nd) for v in vals) + "}"


def write_kit(b, pack_name, out_dir):
    src, sk = b["src"], b["sk"]
    meta = src.meta
    name = src.name
    roles = meta["Roles"]
    clips = [c for c in meta["Clips"]]
    child = meta.get("Scale", 1.0) != 1.0
    lines = [KIT_HEADER.format(name=name, pack=pack_name, scale=b["scale"],
                               child=f"; x{meta['Scale']:g} for a child" if child else ""), "return {"]
    lines.append(f'\tNpcId = "{name}",')
    lines.append(f'\tMobId = "{name}",')
    lines.append(f'\tPack = "{pack_name[:-4]}",')
    lines.append(f'\tBase = "{meta["Base"]}",')
    lines.append(f"\tScale = {T.fmt(b['scale'], 4)},")
    lines.append(f"\tHeight = {T.fmt(b['height'], 3)},")
    lines.append(f"\tWidth = {T.fmt(b['width'], 3)},")
    lines.append(f"\tTriangles = {b['tris']},")
    lines.append(f"\tWalkSpeed = {T.fmt(meta['WalkSpeed'] * b['scale'], 3)},")
    lines.append(f"\tHeld = {{ R = {'true' if meta['Held']['R'] else 'false'}, L = {'true' if meta['Held']['L'] else 'false'} }},")
    lines.append("\tRoles = {")
    lines.append("\t\tIdle = {" + ", ".join(json.dumps(c) for c in roles["Idle"]) + "},")
    for r in ("Talk", "Greet", "Walk"):
        lines.append(f'\t\t{r} = "{roles[r]}",')
    lines.append("\t},")
    lines.append("\tBones = {" + ",".join(json.dumps(f"{name}_{bone_name(n)}") for n in sk.names) + "},")
    lines.append("\tParents = {" + ",".join(str(p + 1) for p in sk.parent) + "},")
    lines.append("\tRest = {")
    for m in sk.rest_local:
        lines.append("\t\t" + lua_list(M.to7(sk.scaled_rigid(m)), 5) + ",")
    lines.append("\t},")
    lines.append("\tClips = {")
    loops = {"Idle", "Talk", "Walk"}
    review = {}
    for cname in clips:
        if cname not in src.anims:
            continue
        tr, frames = sk.clip(cname)
        review[cname] = tr
        lines.append(f"\t\t{cname} = {{")
        lines.append(f"\t\t\tFps = {FPS}, Frames = {frames}, Length = {T.fmt((frames - 1) / FPS)}, "
                     f"Loop = {'true' if cname in loops else 'false'},")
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
            keep = M.reduce_track(vals, POS_TOL, ROT_TOL)
            flat = []
            for k in keep:
                flat.append(k)
                flat.extend(vals[k])
            lines.append("\t\t\t\t" + lua_list(flat, 4) + ",")
        lines.append("\t\t\t},")
        lines.append("\t\t},")
    lines.append("\t},")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    os.makedirs(out_dir, exist_ok=True)
    open(os.path.join(out_dir, name + ".lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text), review


# ====================================================================== checks
def check_pack(path, kits):
    """Every kit bone is a node of its NPC's mesh in the pack, under the right parent."""
    j, _ = T.read_glb(path)
    nodes = j["nodes"]
    by_name = {n.get("name"): i for i, n in enumerate(nodes)}
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
    bad = []
    for name, bones, parents in kits:
        mesh = by_name.get(name)
        if mesh is None or "skin" not in nodes[mesh]:
            bad.append(f"{name}: no mesh node")
            continue
        for k, bn in enumerate(bones):
            i = by_name.get(bn)
            if i is None:
                bad.append(f"{name}: bone {bn} missing")
                continue
            want = mesh if parents[k] == 0 else by_name.get(bones[parents[k] - 1])
            if parent.get(i) != want:
                bad.append(f"{name}: bone {bn} parent mismatch")
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=BLENDER)
    ap.add_argument("--npcs", default="")
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "npc_to_roblox"))
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--preview", action="store_true")
    ap.add_argument("--build-only", action="store_true")
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--skip-review", action="store_true")
    ap.add_argument("--no-packs", action="store_true", help="kits + review only (the packs need every NPC)")
    args = ap.parse_args()
    all_npcs = people(parse_npcs())
    npcs = all_npcs
    if args.npcs:
        want = set(args.npcs.split(","))
        npcs = [n for n in npcs if n["Id"] in want]
    print(f"{len(npcs)} NPCs: {', '.join(n['Id'] for n in npcs)}")
    if not args.skip_build:
        run_build(npcs, args.work, args.blender, args.jobs, args.preview)
    if args.build_only:
        return
    ok = [n for n in npcs if os.path.exists(os.path.join(args.work, "glb", n["Id"] + ".glb"))]
    srcs = {n["Id"]: NpcSource(n["Id"], args.work) for n in ok}
    with ThreadPoolExecutor(args.jobs) as ex:
        decs = dict(zip(srcs, ex.map(lambda s: run_decimate(s, args.work, args.blender), srcs.values())))
    built = []
    for nid, src in srcs.items():
        b = build_npc(src, decs[nid])
        built.append(b)
        print(f"  {nid}: {b['tris']} triangles (ink {b['counts'].get('__INK__', 0)}), {len(b['sk'].names)} bones, "
              f"height {b['height']:.2f} studs, ratio {decs[nid]['ratio']:.3f}")
    # packs: NPCs in Npcs.lua order, a new pack before one would pass PACK_BYTES
    packs = []
    cur, cur_list = GlbWriter(), []
    for b in built:
        trial = GlbWriter()
        trial.add_body(b, b["src"].name, True, b["src"].name + "_")
        need = trial.size()
        if cur_list and cur.size() + need > PACK_BYTES:
            packs.append((cur, cur_list))
            cur, cur_list = GlbWriter(), []
        cur.add_body(b, b["src"].name, True, b["src"].name + "_")
        cur_list.append(b)
    if cur_list:
        packs.append((cur, cur_list))
    review_dir = os.path.join(args.work, "review")
    os.makedirs(review_dir, exist_ok=True)
    for k, (w, lst) in enumerate(packs):
        pack_name = f"NpcBodies{k + 1}.glb"
        path = os.path.join(OUT_DIR, pack_name)
        kits = []
        for b in lst:
            size, review = write_kit(b, pack_name, OUT_KITS)
            kits.append((b["src"].name, [f"{b['src'].name}_{bone_name(n)}" for n in b["sk"].names],
                         [p + 1 for p in b["sk"].parent]))
            # review glb: the same body, not turned, with the kit's clips
            rw = GlbWriter()
            first = rw.add_body(b, b["src"].name, False, "", separate_armature=True)
            for cname, tr in review.items():
                rw.add_clip(b, first, cname, tr, FPS)
            rw.write(os.path.join(review_dir, b["src"].name + ".glb"))
            print(f"  kit {b['src'].name}: {size // 1024} KB")
        if args.no_packs:
            continue
        n = w.write(path)
        bad = check_pack(path, kits)
        print(f"-> {path}: {n / 1e6:.2f} MB, {len(lst)} NPCs ({', '.join(b['src'].name for b in lst)})"
              + (f"; BONE CHECK FAILED: {bad[:6]}" if bad else "; bones ok"))
    missing = [n["Id"] for n in all_npcs if not os.path.exists(os.path.join(OUT_KITS, n["Id"] + ".lua"))]
    print("NPCs without a kit:", missing or "none")
    if not args.skip_review:
        subprocess.run([args.blender, "-b", "--factory-startup", "-P", REVIEW_SCRIPT, "--", review_dir, NOTES,
                        ",".join(b["src"].name for b in built)], capture_output=True)
        montage([b["src"].name for b in built])
        print(f"review sheets -> {NOTES}")


def montage(ids, notes=NOTES):
    """vfx/notes/npcs/<NpcId>.png (the review frames in a row) and vfx/notes/npcs/lineup_<n>.png."""
    from PIL import Image, ImageDraw
    frames = os.path.join(notes, "frames")
    labels = ["Idle (game camera)", "Idle (front)", "Talk", "Greet", "Walk", "Cheer"]
    for nid in ids:
        ims = []
        for k in range(len(labels)):
            f = os.path.join(frames, f"{nid}_{k}.png")
            if os.path.exists(f):
                ims.append(Image.open(f).convert("RGB"))
        if not ims:
            continue
        w, h = ims[0].size
        sheet = Image.new("RGB", (w * len(ims), h + 22), (24, 22, 20))
        d = ImageDraw.Draw(sheet)
        for k, im in enumerate(ims):
            sheet.paste(im, (k * w, 22))
            d.text((k * w + 6, 5), f"{nid}: {labels[k]}" if k == 0 else labels[k], fill=(240, 230, 210))
        sheet.save(os.path.join(notes, nid + ".png"))
    for f in sorted(os.listdir(frames)):
        if f.startswith("lineup_"):
            Image.open(os.path.join(frames, f)).save(os.path.join(notes, f))


if __name__ == "__main__":
    main()
