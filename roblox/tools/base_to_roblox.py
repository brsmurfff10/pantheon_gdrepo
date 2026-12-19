"""Builds Pantheon Online's class BASE bodies for Roblox (ONLINE.md "Look"): one toon body per class and frame, split
into tintable regions and swappable head styles, on the champions' rig so every hero clip drives them.

    python -X utf8 roblox/tools/base_to_roblox.py [--bodies Base_Guardian_M,...] [--blender <exe>] [--work <dir>]
                                                  [--skip-blender] [--no-sheets] [--jobs 4]

Sources (generated): vfx/heroes/toon_humanoid_base.blend (HeroRig + the clip set) and
vfx/heroes/scripts/hero_bases.py (the dressed bodies, head styles and review renders; uses hero_champs.py's helpers).

Pipeline per body (Base_<Class>_<M|F>):
  1. Blender: hero_bases.py -> <work>/<Body>.glb (core) + <Body>__<Style>.glb (each head style) + <Body>.json + the
     review frames (composed here into roblox/screenshots/basebodies/<Body>.png and <Body>_custom.png);
  2. mob_decimate_blender.py on each glb (core: CORE_BUDGET, a style: STYLE_BUDGET triangles, ink hull included);
  3. bake (hero_to_roblox's toon bands, per triangle corner on the smoothed normals so the fused sculpt shades
     without facets): fixed swatches keep their colour; region swatches (rg_*) are baked as light grey values
     (REGION_BANDS, near white so MeshPart.Color carries the hue); each triangle then goes to its MeshPart:
        <Body>                      fixed colours + the core's ink                 (Color = the look's Palette tint)
        <Body>.Skin / .Primary / .Secondary / .Hair                                 (Color = that colour x the tint)
        <Body>.<Region>.<Style>     a head style's pieces (Region also "Fixed"; the style's ink goes to Fixed)
  4. vfx/Roblox/BaseBodies<N>.glb: per body ONE skeleton (bones <Body>_<bone>) shared by all its meshes (one glTF skin);
     HeroKits/<Body>.lua: the champion kit format (rest pose, bones; clips = HeroKits/HeroClips) + Class, Frame, Parts
     (mesh name -> { Region, Style }), Styles, Weapons (HeroBody's clearance pass).
  The rest pose is checked against the champion kits (HeroKits/Nyx.lua): the shared clips only fit the same rig.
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

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import hero_to_roblox as HR  # noqa: E402
import mob_to_roblox as M  # noqa: E402
import toon_to_roblox as T  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
HEROES = os.path.join(REPO, "vfx", "heroes")
SCRIPT = os.path.join(HEROES, "scripts", "hero_bases.py")
BASE_BLEND = os.path.join(HEROES, "toon_humanoid_base.blend")
OUT_KITS = HR.OUT_KITS
OUT_PACK = os.path.join(REPO, "vfx", "Roblox", "BaseBodies{}.glb")
SHEETS = os.path.join(REPO, "roblox", "screenshots", "basebodies")
CLASSES = ["Guardian", "Slayer", "Shadow", "Arcanist", "Oracle"]
BODIES = [f"Base_{c}_{f}" for c in CLASSES for f in ("M", "F")]
CORE_BUDGET = 7000          # core body + ink hull (the champions: 8000 for everything)
STYLE_BUDGET = 1000         # one head style + its ink: a shown body stays <= 8000
INK_T = HR.INK_T
PACK_LIMIT = 8_400_000
REGION_PART = {"Skin": "Skin", "Primary": "Primary", "Secondary": "Secondary", "Hair": "Hair"}
EXTRA_GLOW = {"bb_arcane", "bb_ember"}
REGION_BANDS = ((0.50, 1.0), (0.05, 0.88), (-2.0, 0.76))   # tinted regions: lighter than HR.BANDS (1 / .80 / .62)


class GroupSrc(M.Mob):
    """One exported glb (core or a style): the parts of HeroSrc the decimation and skeleton need (no clips)."""

    def __init__(self, name, path):  # noqa: M.Mob.__init__ needs Myth's folders
        self.id = name
        self.name = name
        self.glb = path
        self.j, self.bin = T.read_glb(path)
        for n in self.j["nodes"]:
            if "name" in n:
                n["name"] = HR.strip(n["name"])
        self.meta = {"fps": 30}
        self.nodes = self.j["nodes"]
        self.parent = {}
        for i, n in enumerate(self.nodes):
            for c in n.get("children", []):
                self.parent[c] = i
        skin = self.j["skins"][0]
        self.joints = list(skin["joints"])
        ibm = T.accessor(self.j, self.bin, skin["inverseBindMatrices"])
        err = max(np.abs(self.world_rest(jt) @ ibm[k].reshape(4, 4).T - np.eye(4)).max()
                  for k, jt in enumerate(self.joints))
        if err > 1e-3:
            raise RuntimeError(f"{name}: inverse bind matrices are not the rest pose's inverse ({err})")
        self.mats = [m.get("name", "") for m in self.j.get("materials", [])]
        self.anims = {}


def run_blender(body, work, blender, sheets):
    log = os.path.join(work, body + ".log")
    args = [blender, "-b", BASE_BLEND, "--python", SCRIPT, "--", body, work]
    if not sheets:
        args.append("--no-sheet")
    with open(log, "w", encoding="utf-8") as fh:
        r = subprocess.run(args, stdout=fh, stderr=subprocess.STDOUT)
    txt = open(log, encoding="utf-8", errors="replace").read()
    if r.returncode != 0 or "Traceback" in txt or ("DONE " + body) not in txt:
        raise RuntimeError(f"Blender build failed for {body}: see {log}")
    return [l for l in txt.splitlines() if l.startswith("ASSEMBLED")]


def decimate(src, work, blender, budget):
    mats = src.mats
    eyes = [m for m in mats if m.startswith("eye_")]
    hull = [m for m in mats if not m.startswith("eye_")]
    out = os.path.join(work, src.name + "_dec.json")
    job = {"glb": src.glb, "out": out, "drop": [], "ink": [], "hull": hull,
           "protect": {m: 10000 for m in eyes}, "budget": budget, "ink_t": INK_T, "crease_deg": 50}
    jp = os.path.join(work, src.name + "_job.json")
    json.dump(job, open(jp, "w", encoding="utf-8"))
    r = subprocess.run([blender, "-b", "--factory-startup", "-P", M.BLENDER_SCRIPT, "--", jp], capture_output=True,
                       text=True)
    if r.returncode != 0 or not os.path.exists(out):
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise RuntimeError(f"Blender decimate failed on {src.name}")
    return json.load(open(out, encoding="utf-8"))


def swatch_of(mat):
    if mat == "__INK__":
        return None
    if mat.startswith("sw_"):
        return mat[3:]
    if mat.startswith("eye_"):
        return mat[4:]
    return mat


def bake_corners(mats, N, fn):
    """Toon colours per triangle CORNER (T, 3, 3) from the smooth corner normals (what Roblox lights with), so the
    bands follow the fused body's curvature instead of flickering face by face. Region swatches (rg_*: the tinted
    MeshParts) take the lighter REGION_BANDS: the chosen colour reads true, the toon shading stays."""
    nt = len(mats)
    Nn = N / np.maximum(np.linalg.norm(N, axis=2, keepdims=True), 1e-9)
    bad = np.linalg.norm(N, axis=2) < 0.5
    Nn[bad] = np.repeat(fn[:, None, :], 3, axis=1)[bad]
    m3 = np.repeat(mats, 3)
    col = HR.bake_colours(m3, Nn.reshape(-1, 3)).reshape(nt, 3, 3)
    reg = np.array([str(m).startswith("sw_rg_") for m in mats])
    if reg.any():
        saved = HR.BANDS
        try:
            HR.BANDS = REGION_BANDS
            col[reg] = HR.bake_colours(m3.reshape(nt, 3)[reg].ravel(),
                                       Nn[reg].reshape(-1, 3)).reshape(-1, 3, 3)
        finally:
            HR.BANDS = saved
    return col


def triangles(dec):
    tris, verts = dec["tris"], dec["verts"]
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
    return P, N, VI, np.array(mats), verts


def build_body(body, work, blender, regions):
    meta = json.load(open(os.path.join(work, body + ".json"), encoding="utf-8"))
    HR._PAL = {k: tuple(v) for k, v in meta["palette"].items()}
    core = GroupSrc(body, os.path.join(work, body + ".glb"))
    groups = [(None, core, CORE_BUDGET)]
    for s in meta["styles"]:
        groups.append((s, GroupSrc(f"{body}__{s}", os.path.join(work, f"{body}__{s}.glb")), STYLE_BUDGET))
    decs = [(s, src, decimate(src, work, blender, b)) for s, src, b in groups]
    used = set()
    for _, _, d in decs:
        for ws in d["verts"]:
            for w, b in ws[:4]:
                used.add(HR.strip(b))
    sk = M.Skeleton(core, used)
    bone_of = {n: k for k, n in enumerate(sk.names)}
    parts = {}          # mesh name -> lists
    counts = {"core": 0}
    lo, hi = np.full(3, 1e9), np.full(3, -1e9)
    for style, src, dec in decs:
        P, N, VI, mats, verts = triangles(dec)
        nt = len(mats)
        fn = np.cross(P[:, 1] - P[:, 0], P[:, 2] - P[:, 0])
        fn = fn / np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
        cn = N.mean(axis=1)
        flip = (fn * cn).sum(axis=1) < 0
        fn[flip] *= -1
        col = bake_corners(mats, N, fn)
        J = np.zeros((nt, 3, 4), dtype=np.int64)
        W = np.zeros((nt, 3, 4))
        for k in range(nt):
            for c in range(3):
                ws = [(w, bone_of[HR.strip(b)]) for w, b in verts[VI[k, c]] if HR.strip(b) in bone_of][:4]
                s = sum(w for w, _ in ws)
                if s <= 0:
                    ws, s = [(1.0, bone_of.get("Head", 0))], 1.0
                for q, (w, b) in enumerate(ws):
                    J[k, c, q] = b
                    W[k, c, q] = w / s
        if style is None:
            lo = np.minimum(lo, P.reshape(-1, 3).min(axis=0))
            hi = np.maximum(hi, P.reshape(-1, 3).max(axis=0))
            counts["core"] = nt
        else:
            counts[style] = nt
        for k in range(nt):
            sw = swatch_of(mats[k])
            region = regions.get(sw) if sw else None
            if style is None:
                name = f"{body}.{REGION_PART[region]}" if region else body
                reg = region or "Fixed"
            else:
                reg = region or "Fixed"
                name = f"{body}.{reg}.{style}"
            e = parts.setdefault(name, {"Region": reg, "Style": style, "idx": []})
            e["idx"].append((style, k))
        for name, e in parts.items():
            if e["Style"] == style:
                idx = [k for s2, k in e["idx"] if s2 == style]
                e["P"], e["N"], e["col"], e["J"], e["W"] = (P[idx] * HR.SCALE, N[idx], col[idx], J[idx], W[idx])
    meshes = []
    order = sorted(parts.items(), key=lambda kv: (kv[1]["Style"] is not None, kv[1]["Style"] or "", kv[0] != body, kv[0]))
    for name, e in order:
        meshes.append({"name": name, "Region": e["Region"], "Style": e["Style"], "P": e["P"], "N": e["N"],
                       "col": e["col"], "J": e["J"], "W": e["W"], "tris": len(e["P"])})
    return {"id": body, "meta": meta, "sk": sk, "meshes": meshes, "counts": counts,
            "height": float(hi[1] - lo[1]) * HR.SCALE, "width": float(max(hi[0] - lo[0], hi[2] - lo[2])) * HR.SCALE}


# ====================================================================== glb (several meshes sharing one skin per body)
def write_pack(built, path):
    C = M.C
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
        sk, body = b["sk"], b["id"]
        main_node = None
        mesh_nodes = []
        for m in b["meshes"]:
            nt = m["tris"]
            P = m["P"].reshape(-1, 3) * C
            Nn = m["N"].reshape(-1, 3) * C
            Nn = Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
            Nn[np.linalg.norm(Nn, axis=1) < 0.5] = [0, 1, 0]
            cols = M.srgb(m["col"].reshape(-1, 3))
            C4 = np.concatenate([cols, np.ones((len(cols), 1))], axis=1)
            prim = {"attributes": {
                "POSITION": add_acc(P, 5126, "VEC3", 34962, True),
                "NORMAL": add_acc(Nn, 5126, "VEC3", 34962),
                "COLOR_0": add_acc(C4, 5126, "VEC4", 34962),
                "JOINTS_0": add_acc(m["J"].reshape(-1, 4), 5123, "VEC4", 34962),
                "WEIGHTS_0": add_acc(m["W"].reshape(-1, 4), 5126, "VEC4", 34962),
            }, "indices": add_acc(np.arange(nt * 3, dtype=np.uint32), 5125, "SCALAR", 34963)}
            meshes.append({"name": m["name"], "primitives": [prim]})
            nodes.append({"name": m["name"], "mesh": len(meshes) - 1})
            mesh_nodes.append(len(nodes) - 1)
            roots.append(len(nodes) - 1)
            if m["name"] == body:
                main_node = len(nodes) - 1
        if main_node is None:
            main_node = mesh_nodes[0]
        nodes[main_node]["children"] = []
        first = len(nodes)
        rest_written = []
        for k, mloc in enumerate(sk.rest_local):
            r = sk.scaled_rigid(mloc)
            q = M.quat_from_mat(r[:3, :3])
            t = r[:3, 3] * C
            q = np.array([q[0] * C[0], q[1] * C[1], q[2] * C[2], q[3]])
            nodes.append({"name": f"{body}_{sk.names[k]}", "translation": [float(x) for x in t],
                          "rotation": [float(x) for x in q]})
            rest_written.append(T.trs_mat(t, q, [1, 1, 1]))
        world = []
        for k in range(len(sk.names)):
            p = sk.parent[k]
            world.append(rest_written[k] if p < 0 else world[p] @ rest_written[k])
            if p < 0:
                nodes[main_node]["children"].append(first + k)
            else:
                nodes[first + p].setdefault("children", []).append(first + k)
        ibm = np.array([np.linalg.inv(w).T.reshape(-1) for w in world])
        ia = add_acc(ibm, 5126, "MAT4")
        skins.append({"name": body, "joints": [first + k for k in range(len(sk.names))], "inverseBindMatrices": ia,
                      "skeleton": first})
        for mn in mesh_nodes:
            nodes[mn]["skin"] = len(skins) - 1
    while len(blob) % 4:
        blob.append(0)
    gj = {"asset": {"version": "2.0", "generator": "pantheon base_to_roblox.py"}, "scene": 0,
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


# ====================================================================== kits
KIT_HEADER = """-- Generated by roblox/tools/base_to_roblox.py from vfx/heroes (toon_humanoid_base.blend + hero_bases.py) -- do not edit.
--
-- {name}: the {cls} class base body ({frame}), meshes in vfx/Roblox/{pack} (ReplicatedStorage.VfxMeshes.Heroes.{name}:
-- one Model holding every MeshPart below and the RootPart with the bones {name}_<bone>). Same rig, rest pose and
-- clips (HeroKits/HeroClips) as the champion bodies; drawn by Controllers/HeroBody.lua, coloured by
-- Controllers/BaseBodyLook.lua from the hero's look (Shared/Online/HeroLook).
--
-- Conventions: the champion kits' (hero_to_roblox.py). Parts: MeshPart name -> Region (Fixed / Skin / Primary /
-- Secondary / Hair: which look colour tints it) and Style (nil: always shown; else shown only for that head style).
-- Weapons: {{ bone role, from, to (studs along Axis from the fist), Axis (bone space) }} for HeroBody's clearance pass.
"""


def lua_list(vals, nd=5):
    return "{" + ",".join(T.fmt(float(v), nd) for v in vals) + "}"


def write_kit(b, pack_name):
    sk, name, meta = b["sk"], b["id"], b["meta"]
    frame = "feminine frame" if meta["frame"] == "F" else "masculine frame"
    lines = [KIT_HEADER.format(name=name, cls=meta["class"], frame=frame, pack=pack_name), "return {"]
    lines.append(f'\tHeroId = "{name}",')
    lines.append(f'\tMobId = "{name}",')
    lines.append(f'\tPack = "{os.path.splitext(pack_name)[0]}",')
    lines.append('\tClipSet = "HeroClips",')
    lines.append(f'\tClass = "{meta["class"]}",')
    lines.append(f'\tFrame = "{meta["frame"]}",')
    lines.append(f"\tScale = {T.fmt(HR.SCALE)},")
    lines.append(f"\tHeight = {T.fmt(b['height'], 3)},")
    lines.append(f"\tWidth = {T.fmt(b['width'], 3)},")
    lines.append(f"\tTriangles = {b['counts']['core']},")
    lines.append("\tStyleTriangles = {" + ", ".join(f"{s} = {b['counts'][s]}" for s in meta["styles"]) + "},")
    lines.append("\tStyles = {" + ",".join(json.dumps(s) for s in meta["styles"]) + "},")
    lines.append("\tParts = {")
    for m in b["meshes"]:
        st = "nil" if m["Style"] is None else json.dumps(m["Style"])
        lines.append(f'\t\t["{m["name"]}"] = {{ Region = "{m["Region"]}", Style = {st} }},')
    lines.append("\t},")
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
    # no Primary: a base body attacks like the champion kit the hero fights as (BaseBodyLook.Primary)
    lines.append("\tHands = {" + ", ".join(f'{k} = "{v}"' for k, v in hands.items()) + "},")
    ws = []
    for role, a, bb, ax in meta["weapons"]:
        ws.append(f'{{ "{role}", {T.fmt(a, 3)}, {T.fmt(bb, 3)}, Vector3.new({T.fmt(ax[0], 3)}, '
                  f'{T.fmt(ax[1], 3)}, {T.fmt(ax[2], 3)}) }}')
    lines.append("\tWeapons = { " + ", ".join(ws) + " },")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    open(os.path.join(OUT_KITS, name + ".lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text)


def champion_rest(champ="Nyx"):
    """bone -> 7 numbers from a champion kit (the shared rig's rest)."""
    src = open(os.path.join(OUT_KITS, champ + ".lua"), encoding="utf-8").read()
    bones = json.loads("[" + re.search(r"Bones = \{(.*?)\},", src).group(1) + "]")
    rest_txt = src[src.index("Rest = {"):]
    rows = re.findall(r"\{([-0-9.,e]+)\}", rest_txt)[:len(bones)]
    return {b[len(champ) + 1:]: np.array([float(x) for x in r.split(",")]) for b, r in zip(bones, rows)}


def check_rest(b):
    ref = champion_rest()
    clips = open(os.path.join(OUT_KITS, "HeroClips.lua"), encoding="utf-8").read()
    clip_bones = set(json.loads("[" + re.search(r"Bones = \{(.*?)\},", clips).group(1) + "]"))
    bad = []
    for n, m in zip(b["sk"].names, b["sk"].rest_local):
        if n not in clip_bones:
            bad.append(f"{n}: not in HeroClips")
            continue
        if n in ref:
            v = np.array(M.to7(b["sk"].scaled_rigid(m)))
            r = ref[n]
            if v[6] * r[6] + np.dot(v[3:6], r[3:6]) < 0:
                v[3:] *= -1
            if np.abs(v - r).max() > 2e-3:
                bad.append(f"{n}: rest differs from the champions' ({np.abs(v - r).max():.4f})")
    return bad


# ====================================================================== contact sheets
def compose(frames_dir, out, title, cols=5):
    from PIL import Image, ImageDraw
    files = sorted(f for f in os.listdir(frames_dir) if f.endswith(".png"))
    ims = [Image.open(os.path.join(frames_dir, f)).convert("RGB") for f in files]
    if not ims:
        return None
    w, h = max(i.size[0] for i in ims), max(i.size[1] for i in ims)
    rows = (len(ims) + cols - 1) // cols
    top = 28
    sheet = Image.new("RGB", (cols * w, rows * (h + 18) + top), (24, 26, 30))
    d = ImageDraw.Draw(sheet)
    d.text((8, 6), title, fill=(240, 220, 160))
    for i, (f, im) in enumerate(zip(files, ims)):
        x, y = (i % cols) * w, top + (i // cols) * (h + 18)
        sheet.paste(im, (x, y + 18))
        d.text((x + 6, y + 3), os.path.splitext(f)[0][3:], fill=(220, 220, 220))
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    sheet.save(out)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=M.BLENDER)
    ap.add_argument("--bodies", default=",".join(BODIES))
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "base_to_roblox"))
    ap.add_argument("--skip-blender", action="store_true")
    ap.add_argument("--no-sheets", action="store_true")
    ap.add_argument("--no-pack", action="store_true", help="Blender + sheets only (art review)")
    ap.add_argument("--jobs", type=int, default=4)
    args = ap.parse_args()
    bodies = [b for b in args.bodies.split(",") if b]
    os.makedirs(args.work, exist_ok=True)
    if not args.skip_blender:
        with ThreadPoolExecutor(max_workers=args.jobs) as ex:
            for body, res in zip(bodies, ex.map(lambda b: run_blender(b, args.work, args.blender, not args.no_sheets),
                                                bodies)):
                print(body, *res)
    if not args.no_sheets:
        for body in bodies:
            print(compose(os.path.join(args.work, "sheet_" + body), os.path.join(SHEETS, body + ".png"), body))
            print(compose(os.path.join(args.work, "custom_" + body), os.path.join(SHEETS, body + "_custom.png"),
                          body + ": head styles x looks (3/4 close + game camera)", cols=6))
    if args.no_pack:
        return
    if bodies != BODIES:
        sys.exit("a pack holds every body: run without --bodies (or with --no-pack)")
    HR.GLOW = set(HR.GLOW) | EXTRA_GLOW

    def one(body):
        meta = json.load(open(os.path.join(args.work, body + ".json"), encoding="utf-8"))
        return build_body(body, args.work, args.blender, meta["regions"])
    with ThreadPoolExecutor(max_workers=args.jobs) as ex:
        built = list(ex.map(one, bodies))
    for b in built:
        bad = check_rest(b)
        if bad:
            raise RuntimeError(f"{b['id']}: " + "; ".join(bad[:6]))

    def est(b):
        return sum(m["tris"] for m in b["meshes"]) * 3 * 68 + len(b["sk"].names) * 64 + 4096
    packs, cur, size = [], [], 0
    for b in built:
        e = est(b)
        if cur and size + e > PACK_LIMIT:
            packs.append(cur)
            cur, size = [], 0
        cur.append(b)
        size += e
    if cur:
        packs.append(cur)
    k = 1
    while os.path.exists(OUT_PACK.format(k)):
        os.remove(OUT_PACK.format(k))
        k += 1
    for i, pack in enumerate(packs):
        path = OUT_PACK.format(i + 1)
        write_pack(pack, path)
        print(f"-> {path}: {os.path.getsize(path) // 1024} KB, " + ", ".join(b["id"] for b in pack))
        for b in pack:
            write_kit(b, os.path.basename(path))
            shown = [b["counts"]["core"] + b["counts"][s] for s in b["meta"]["styles"]]
            print(f"  {b['id']}: core {b['counts']['core']} triangles, styles "
                  + ", ".join(f"{s} {b['counts'][s]}" for s in b["meta"]["styles"])
                  + f" (shown <= {max(shown)}), {len(b['meshes'])} meshes, {len(b['sk'].names)} bones, "
                  f"height {b['height']:.2f} studs")


if __name__ == "__main__":
    main()
