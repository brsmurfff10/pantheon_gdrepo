"""Builds Pantheon Online's mounts as skinned toon meshes (ONLINE.md "Mounts and Companions"; user 2026-12-18: "the
mounts look terrible, super basic and bland, i can see the shapes that were just placed together to make them").

    python -X utf8 roblox/tools/mount_to_roblox.py [--mounts pegasus,hellhound] [--blender <exe>] [--work <dir>]
                                                   [--jobs 4] [--skip-build] [--skip-review] [--no-pack]

Steps (per mount id in Shared/Online/Mounts.lua's Style roster, MOUNTS below):
  1. mount_bodies_blender.py (headless Blender): the sculpted metaball body + shaped hair / tack / feathers, the rig,
     the clips (Idle, Run), one joined skinned mesh with one material per swatch -> <work>/glb/<Name>.glb + .json;
  2. mob_decimate_blender.py (the mob pre-pass, unchanged): Collapse-decimates to the mount's budget (eyes kept) and
     rebuilds the ink as an inverted hull (INK_T studs);
  3. bake (npc_to_roblox.build_npc: the mob light model seen from Pantheon's camera, four toon bands, sRGB COLOR_0;
     "glow*" swatches are lit flat);
  4. writes vfx/Roblox/MountBodies.glb (import to ReplicatedStorage.VfxMeshes.Mounts; one Model per mount, named
     <Name>), the kits StarterPlayerScripts/MountKits/<Name>.lua (the MobKits / NpcKits bone format + SeatY,
     RunSpeed, Hover, Sockets) and review glbs that mount_review_blender.py renders into
     roblox/screenshots/mounts/<id>.png (game camera ~61 deg down, FOV 28; and a 3/4 close view) + lineup.png.

Model space = Blender studs (author x, z, forward) = glTF axes, the mount FACING +Z, feet (hull bottom) at the origin;
the pack is turned half round about Y for Import 3D, exactly as the mob / NPC packs (see mob_to_roblox's docstring).
"""
import argparse
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mob_to_roblox as M  # noqa: E402
import npc_to_roblox as N  # noqa: E402
import toon_to_roblox as T  # noqa: E402

REPO = M.REPO
SPS = M.SPS
OUT_KITS = os.path.join(SPS, "MountKits")
OUT_GLB = os.path.join(REPO, "vfx", "Roblox", "MountBodies.glb")
SHOTS = os.path.join(REPO, "roblox", "screenshots", "mounts")
BUILD_SCRIPT = os.path.join(HERE, "mount_bodies_blender.py")
REVIEW_SCRIPT = os.path.join(HERE, "mount_review_blender.py")
BLENDER = M.BLENDER

MOUNTS = ["sand_skiff", "sand_strider", "scarab_strider", "lantern_fox", "frost_elk", "asphodel_nightmare", "pegasus",
          "bronze_bull", "hellhound", "erebus_nightmare", "sun_chariot", "scarab_skiff", "sleipnir_foal", "ashen_phoenix"]
BUDGET = 5000                       # triangles per mount, body + ink hull
BUDGETS = {"sun_chariot": 6200, "pegasus": 5600, "ashen_phoenix": 5600, "sleipnir_foal": 5400}
INK_T = 0.05                        # studs: the hull's thickness (NPCs 0.042 at x3; mounts are bigger)
POS_TOL = 0.004
ROT_TOL = 0.003
RIDER_DROP = 1.45                   # studs: the seated rider's feet sit this far below the seat surface (Ride pose)


def run_build(ids, work, blender, jobs):
    os.makedirs(work, exist_ok=True)
    chunks = [c for c in (ids[i::jobs] for i in range(jobs)) if c]

    def one(k, chunk):
        jp = os.path.join(work, f"build_job{k}.json")
        json.dump({"work": work, "mounts": chunk, "budgets": {m: BUDGETS.get(m, BUDGET) for m in chunk}},
                  open(jp, "w", encoding="utf-8"))
        log = os.path.join(work, f"build_job{k}.log")
        with open(log, "w", encoding="utf-8") as fh:
            subprocess.run([blender, "-b", "--factory-startup", "-P", BUILD_SCRIPT, "--", jp], stdout=fh,
                           stderr=subprocess.STDOUT)
        lines = open(log, encoding="utf-8", errors="replace").read().splitlines()
        return [ln for ln in lines if ln.startswith("[mount]") or "Error" in ln or "Traceback" in ln or "line " in ln]

    with ThreadPoolExecutor(len(chunks)) as ex:
        for lines in ex.map(lambda a: one(*a), enumerate(chunks)):
            for ln in lines:
                print("  " + ln)


def run_decimate(src, work, blender, budget):
    mats = list(src.faces)
    protect = {m: len(src.faces[m][0]) for m in mats if m.startswith("SWF_")}
    hull = [m for m in mats if not m.startswith("SWF_")]
    out = os.path.join(work, "dec", src.id + ".json")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    job = {"glb": src.glb, "out": out, "drop": [], "ink": [], "hull": hull, "protect": protect, "budget": budget,
           "ink_t": INK_T, "crease_deg": 70}
    jp = os.path.join(work, "dec", src.id + "_job.json")
    json.dump(job, open(jp, "w", encoding="utf-8"))
    r = subprocess.run([blender, "-b", "--factory-startup", "-P", M.BLENDER_SCRIPT, "--", jp], capture_output=True,
                       text=True)
    if r.returncode != 0 or not os.path.exists(out):
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise RuntimeError(f"Blender decimation failed on {src.id}")
    return json.load(open(out, encoding="utf-8"))


# ====================================================================== bake (mounts: seen from every side)
# The NPC bake shades for a camera in front of the figure; a mount is mostly seen from behind and the sides with its
# rider on it, so its bands come from the sun + a sky term only (no view term), per CORNER (smooth normals: Roblox
# interpolates the vertex colours, so the low-poly facets don't show as patches). Four bands like the mob ramps; the
# palette colour is the MID band (the flanks).
SUN_B = np.array([0.45059, -0.35046, 0.82107])      # Blender space (the Myth mob shaders' sun)
MBANDS = (0.74, 0.44, 0.24)
SHADOW_TINT = np.array([0.9, 0.93, 1.0])


def mount_ramp(base):
    lit = np.minimum(1.0, base * 1.45 + 0.025) * np.array([1.0, 0.99, 0.96])
    mid = base
    shade = base * 0.62 * SHADOW_TINT
    deep = base * 0.4 * SHADOW_TINT
    return lit, mid, shade, deep


def mount_colours(rgb, n_gltf):
    nb = T.F_blender_dir(n_gltf)
    nb = nb / np.maximum(np.linalg.norm(nb, axis=1, keepdims=True), 1e-9)
    v = 0.42 * np.maximum(nb @ SUN_B, 0.0) + 0.58 * (0.5 + 0.5 * nb[:, 2])
    base = N.srgb_to_lin(rgb)
    lit, mid, shade, deep = mount_ramp(base)
    return np.where((v >= MBANDS[0])[:, None], lit, np.where((v >= MBANDS[1])[:, None], mid,
                                                             np.where((v >= MBANDS[2])[:, None], shade, deep)))


def bake(b, dec):
    """per-corner toon colours (replaces build_npc's per-face ones)."""
    sw = b["src"].meta["Swatches"]
    mats = [t[0] for t in dec["tris"]]
    nt = len(mats)
    Nn = b["N"].reshape(-1, 3)
    rgb = np.zeros((nt * 3, 3))
    glow = np.zeros(nt * 3, dtype=bool)
    ink = np.zeros(nt * 3, dtype=bool)
    for k, m in enumerate(mats):
        if m == "__INK__":
            ink[k * 3:k * 3 + 3] = True
            continue
        name = m.split("_", 1)[1] if m.startswith(("SW_", "SWF_")) else m
        rgb[k * 3:k * 3 + 3] = sw.get(m, [0.7, 0.7, 0.7])
        if name.startswith("glow") or m.startswith("SWF_"):
            glow[k * 3:k * 3 + 3] = True
    col = mount_colours(rgb, Nn)
    col[glow] = N.srgb_to_lin(rgb[glow])
    col[ink] = N.INK_RGB
    b["col"] = col.reshape(nt, 3, 3)
    return b


def corner_arrays(b, turned):
    """npc_to_roblox.corner_arrays with per-corner colours."""
    Cm = M.C if turned else np.array([1.0, 1.0, 1.0])
    P = b["P"].reshape(-1, 3) * Cm
    Nn = b["N"].reshape(-1, 3) * Cm
    Nn = Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
    Nn[np.linalg.norm(Nn, axis=1) < 0.5] = [0, 1, 0]
    c = b["col"]
    cols = M.srgb(c.reshape(-1, 3)) if c.ndim == 3 else np.repeat(M.srgb(c), 3, axis=0)
    Jv = b["J"].reshape(-1, 4).astype(float)
    Wv = b["W"].reshape(-1, 4)
    key = np.concatenate([np.round(P, 4), np.round(Nn, 3), np.round(cols, 3), Jv, np.round(Wv, 3)], axis=1)
    uniq, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    inv = inv.reshape(-1)
    return P[first], Nn[first], cols[first], b["J"].reshape(-1, 4)[first], Wv[first], inv.astype(np.uint32)


N.corner_arrays = corner_arrays


KIT_HEADER = """-- Generated by roblox/tools/mount_to_roblox.py (mount_bodies_blender.py) -- do not edit.
--
-- {name} (mount "{mid}"): the skinned mesh {name} in vfx/Roblox/MountBodies.glb (ReplicatedStorage.VfxMeshes.Mounts.
-- {name}), its bones named {name}_<bone>. Played by Controllers/Online/MountBody.lua for MountController.
--
-- Conventions (studs, Roblox axes; the MobKits / NpcKits format):
--   Model space: x right, y up, the mount FACING +Z, its feet (a hull's keel) at the origin. The pack is written
--     turned half round about Y (Import 3D turns glTF half round).
--   Bones[i], Parents[i] (0 = top bone), Rest[i] = {{px, py, pz, qx, qy, qz, qw}} = Bone.CFrame.
--   Clips.<Name>.Keys[i] = {{f, px, py, pz, qx, qy, qz, qw, f, ...}}: Bone.Transform at frame f (Fps per second; lerp
--     the position, slerp the rotation); false = identity. Loop clips wrap at Frames - 1 (= frame 0).
--   Idle loops standing; Run loops the gait (gallop / bound / tripod / glide), one cycle covering RunSpeed studs/s
--     at rate 1 (MountController scales the rate by the rider's ground speed).
--   SeatY: the saddle (deck) surface above the feet, studs; SeatHeight = SeatY - {drop} (the Ride pose's drop) is
--     kept in Shared/Online/Mounts.lua. Sockets.<Name> = {{x, y, z, bone}}: model-space points for VFX (flames,
--     foxfire, lights) that ride that bone.
"""


def write_kit(b, out_dir):
    src, sk = b["src"], b["sk"]
    meta = src.meta
    name = src.name
    lines = [KIT_HEADER.format(name=name, mid=meta["Id"], drop=RIDER_DROP), "return {"]
    lines.append(f'\tMountId = "{meta["Id"]}",')
    lines.append(f'\tMobId = "{name}",')
    lines.append('\tPack = "MountBodies",')
    lines.append(f"\tHeight = {T.fmt(b['height'], 3)},")
    lines.append(f"\tWidth = {T.fmt(b['width'], 3)},")
    lines.append(f"\tTriangles = {b['tris']},")
    lines.append(f"\tSeatY = {T.fmt(float(meta.get('SeatY', 4.0)), 3)},")
    lines.append(f"\tRunSpeed = {T.fmt(float(meta.get('RunSpeed', 26.0)), 2)},")
    lines.append(f"\tHover = {'true' if meta.get('Hover') else 'false'},")
    lines.append(f'\tGait = "{meta.get("Gait", "Gallop")}",')
    lines.append(f"\tStepsPerCycle = {int(meta.get('Steps', 2))},")
    lines.append("\tSockets = {")
    for sname, (x, y, z, bone) in sorted(meta.get("Sockets", {}).items()):
        lines.append(f'\t\t{sname} = {{{T.fmt(x, 3)}, {T.fmt(y, 3)}, {T.fmt(z, 3)}, "{name}_{bone}"}},')
    lines.append("\t},")
    lines.append("\tBones = {" + ",".join(json.dumps(f"{name}_{n}") for n in sk.names) + "},")
    lines.append("\tParents = {" + ",".join(str(p + 1) for p in sk.parent) + "},")
    lines.append("\tRest = {")
    for m in sk.rest_local:
        lines.append("\t\t" + N.lua_list(M.to7(sk.scaled_rigid(m)), 5) + ",")
    lines.append("\t},")
    lines.append("\tClips = {")
    review = {}
    for cname in meta["Clips"]:
        if cname not in src.anims:
            continue
        tr, frames = sk.clip(cname)
        review[cname] = tr
        lines.append(f"\t\t{cname} = {{")
        lines.append(f"\t\t\tFps = {N.FPS}, Frames = {frames}, Length = {T.fmt((frames - 1) / N.FPS)}, Loop = true,")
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
            lines.append("\t\t\t\t" + N.lua_list(flat, 4) + ",")
        lines.append("\t\t\t},")
        lines.append("\t\t},")
    lines.append("\t},")
    lines.append("}")
    text = "\n".join(lines) + "\n"
    os.makedirs(out_dir, exist_ok=True)
    open(os.path.join(out_dir, name + ".lua"), "w", encoding="utf-8", newline="\n").write(text)
    return len(text), review


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=BLENDER)
    ap.add_argument("--mounts", default="")
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "mount_to_roblox"))
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--skip-review", action="store_true")
    ap.add_argument("--no-pack", action="store_true", help="kits + review only")
    args = ap.parse_args()
    ids = [m for m in args.mounts.split(",") if m] or MOUNTS
    print(f"{len(ids)} mounts: {', '.join(ids)}")
    if not args.skip_build:
        run_build(ids, args.work, args.blender, args.jobs)
    names = {}
    for mid in ids:
        for fn in os.listdir(os.path.join(args.work, "glb")):
            if fn.endswith(".json"):
                meta = json.load(open(os.path.join(args.work, "glb", fn), encoding="utf-8"))
                if meta.get("Id") == mid:
                    names[mid] = meta["Name"]
    srcs = {mid: N.NpcSource(names[mid], args.work) for mid in ids if mid in names}
    N.GLOW.update(n for s in srcs.values() for n in (k.split("_", 1)[1] for k in s.meta["Swatches"])
                  if n.startswith("glow"))
    with ThreadPoolExecutor(args.jobs) as ex:
        decs = dict(zip(srcs, ex.map(lambda kv: run_decimate(kv[1], args.work, args.blender,
                                                             BUDGETS.get(kv[0], BUDGET)), srcs.items())))
    built = []
    for mid, src in srcs.items():
        b = bake(N.build_npc(src, decs[mid]), decs[mid])
        built.append(b)
        print(f"  {mid} ({src.name}): {b['tris']} triangles (ink {b['counts'].get('__INK__', 0)}), "
              f"{len(b['sk'].names)} bones, height {b['height']:.2f}, seat {src.meta.get('SeatY', 0):.2f}, "
              f"ratio {decs[mid]['ratio']:.3f}")
    review_dir = os.path.join(args.work, "review")
    os.makedirs(review_dir, exist_ok=True)
    pack = N.GlbWriter()
    kits = []
    for b in built:
        name = b["src"].name
        size, review = write_kit(b, OUT_KITS)
        kits.append((name, [f"{name}_{n}" for n in b["sk"].names], [p + 1 for p in b["sk"].parent]))
        pack.add_body(b, name, True, name + "_")
        rw = N.GlbWriter()
        first = rw.add_body(b, name, False, "", separate_armature=True)
        for cname, tr in review.items():
            rw.add_clip(b, first, cname, tr, N.FPS)
        rw.write(os.path.join(review_dir, name + ".glb"))
        print(f"  kit {name}: {size // 1024} KB")
    if not args.no_pack and len(built) == len(MOUNTS):
        n = pack.write(OUT_GLB, "pantheon mount_to_roblox.py")
        bad = N.check_pack(OUT_GLB, kits)
        print(f"-> {OUT_GLB}: {n / 1e6:.2f} MB, {len(built)} mounts" + (f"; BONE CHECK FAILED: {bad[:6]}" if bad else "; bones ok"))
    elif not args.no_pack:
        part = os.path.join(args.work, "MountBodies_partial.glb")
        pack.write(part)
        print(f"(partial set: pack written to {part}, not vfx/Roblox)")
    if not args.skip_review:
        os.makedirs(SHOTS, exist_ok=True)
        r = subprocess.run([args.blender, "-b", "--factory-startup", "-P", REVIEW_SCRIPT, "--", review_dir, SHOTS,
                            ",".join(f"{mid}:{names[mid]}" for mid in srcs)], capture_output=True, text=True)
        for ln in r.stdout.splitlines():
            if ln.startswith("[review]") or "Error" in ln:
                print("  " + ln)
        montage(list(srcs), names)
        print(f"review sheets -> {SHOTS}")


def montage(ids, names):
    from PIL import Image, ImageDraw, ImageFont
    frames = os.path.join(SHOTS, "frames")
    labels = ["game: Idle", "game: Run (side)", "game: Run (behind)", "close 3/4: Idle", "close: Run", "close: front"]
    try:
        font = ImageFont.truetype("C:/Windows/Fonts/georgiab.ttf", 16)
    except OSError:
        font = None
    for mid in ids:
        ims = []
        for k in range(len(labels)):
            f = os.path.join(frames, f"{mid}_{k}.png")
            if os.path.exists(f):
                ims.append(Image.open(f).convert("RGB"))
        if not ims:
            continue
        w, h = ims[0].size
        cols = 3
        rows = -(-len(ims) // cols)
        sheet = Image.new("RGB", (w * cols, rows * (h + 24) + 30), (24, 22, 20))
        d = ImageDraw.Draw(sheet)
        d.text((8, 6), f"{mid} ({names[mid]})", fill=(240, 230, 210), font=font)
        for k, im in enumerate(ims):
            r, c = divmod(k, cols)
            sheet.paste(im, (c * w, 30 + r * (h + 24) + 24))
            d.text((c * w + 6, 30 + r * (h + 24) + 4), labels[k], fill=(230, 220, 200), font=font)
        sheet.save(os.path.join(SHOTS, mid + ".png"))


if __name__ == "__main__":
    main()
