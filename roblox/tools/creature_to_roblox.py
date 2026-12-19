"""Builds Pantheon Online's companions (Shared/Online/Pets.lua) and ambient critters (Controllers/Online/AmbientLife) as
skinned toon meshes -- the mount pipeline (mount_to_roblox.py) generalised to small creatures.

    python -X utf8 roblox/tools/creature_to_roblox.py [--ids kitsune_kit,goat] [--blender <exe>] [--work <dir>]
                                                      [--jobs 4] [--skip-build] [--skip-review] [--no-pack]

Steps (shared with the mounts; this imports mount_to_roblox / npc_to_roblox / mob_to_roblox and reuses their bake,
corner welding, skeleton, kit-key reduction, glb writer and pack check, so the mount tools are untouched):
  1. creature_bodies_blender.py (headless Blender; it imports mount_bodies_blender as its library): metaball flesh,
     tufts / ears / feathers / halos, rig, clips -> <work>/glb/<Name>.glb + .json, modelled in design units with a
     meta Scale fitting the real size (Pets.Size for companions);
  2. mob_decimate_blender.py: Collapse-decimates to the creature's budget (eyes kept) + the ink hull (INK studs,
     converted to design units);
  3. the mounts' view-independent four-band toon bake (mount_to_roblox.bake), with the palette first held to
     Shared/ModelStyle's limits (value <= 0.82, saturation <= 0.85; glow*, face and tint* swatches exempt) so a
     white owl reads like the rest of the part-built world under bloom;
  4. writes vfx/Roblox/PetBodies.glb (import to ReplicatedStorage.VfxMeshes.Pets) and vfx/Roblox/CritterBodies.glb
     (-> ReplicatedStorage.VfxMeshes.Critters), one Model per creature named <Name>; the kits
     StarterPlayerScripts/CreatureKits/<Name>.lua (the MountKits bone format + Kind, Fly, Tint, Speeds, Blend,
     Sockets; Act clips are one-shots, Loop = false), and review glbs that creature_review_blender.py renders into
     roblox/screenshots/pets/<id>.png (game camera ~61 deg down, FOV 28: zoomed and at true scale beside a 5-stud
     hero marker; close 3/4 views) + lineup.png (companions) and lineup_critters.png.
"""
import argparse
import colorsys
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mount_to_roblox as MT  # noqa: E402  (also installs the per-corner colour welding into npc_to_roblox)
import mob_to_roblox as M  # noqa: E402
import npc_to_roblox as N  # noqa: E402
import toon_to_roblox as T  # noqa: E402

REPO = M.REPO
SPS = M.SPS
OUT_KITS = os.path.join(SPS, "CreatureKits")
OUT_GLB = {"PetBodies": os.path.join(REPO, "vfx", "Roblox", "PetBodies.glb"),
           "CritterBodies": os.path.join(REPO, "vfx", "Roblox", "CritterBodies.glb")}
FOLDER = {"PetBodies": "Pets", "CritterBodies": "Critters"}
SHOTS = os.path.join(REPO, "roblox", "screenshots", "pets")
BUILD_SCRIPT = os.path.join(HERE, "creature_bodies_blender.py")
REVIEW_SCRIPT = os.path.join(HERE, "creature_review_blender.py")
BLENDER = M.BLENDER

PETS = ["dawn_scarab", "kitsune_kit", "athena_owl", "frost_sprite", "ember_wisp", "shadow_cat", "mini_golem",
        "baby_gryphon"]
CRITTERS = ["goat", "hare", "scarab", "monarch", "swallowtail", "morpho", "moth"]
ALL = PETS + CRITTERS
# triangles, body + ink hull
BUDGET = {"dawn_scarab": 2400, "kitsune_kit": 3000, "athena_owl": 3000, "frost_sprite": 2200, "ember_wisp": 2000,
          "shadow_cat": 2800, "mini_golem": 1800, "baby_gryphon": 3000,
          "goat": 1200, "hare": 1000, "scarab": 600, "monarch": 420, "swallowtail": 420, "morpho": 420, "moth": 420}
# ink hull thickness in studs (the mounts' is 0.05 on 5-stud bodies; small creatures get a relatively thicker line)
INK = {"goat": 0.04, "hare": 0.03, "scarab": 0.012, "monarch": 0.01, "swallowtail": 0.01, "morpho": 0.01, "moth": 0.01}
INK_PET = 0.035
# review: the Act frame to show, the review tint for tinted critters (MeshPart.Color at runtime)
ACT_FRAME = {"dawn_scarab": 22, "kitsune_kit": 16, "athena_owl": 30, "frost_sprite": 22, "ember_wisp": 16,
             "shadow_cat": 24, "mini_golem": 18, "baby_gryphon": 14}
REVIEW_TINT = {"goat": [0.55, 0.42, 0.32], "hare": [0.93, 0.94, 0.96], "moth": [0.77, 0.84, 0.8]}
HOVER = 3.4                      # PetController's flight height for the true-scale shot
POS_TOL = 0.002
ROT_TOL = 0.003
MAX_VALUE, MAX_SAT = 0.82, 0.85  # Shared/ModelStyle.lua


def run_build(ids, work, blender, jobs):
    os.makedirs(work, exist_ok=True)
    chunks = [c for c in (ids[i::jobs] for i in range(jobs)) if c]

    def one(k, chunk):
        jp = os.path.join(work, f"build_job{k}.json")
        json.dump({"work": work, "ids": chunk, "budgets": {c: BUDGET[c] for c in chunk if c in BUDGET}},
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


def cap_palette(meta):
    """Shared/ModelStyle's colour limits on every lit swatch (glow*, SWF_ face swatches and tint* bases exempt)."""
    out = {}
    for m, rgb in meta["Swatches"].items():
        name = m.split("_", 1)[1] if m.startswith(("SW_", "SWF_")) else m
        if m.startswith("SWF_") or name.startswith(("glow", "tint")):
            out[m] = rgb
            continue
        h, s, v = colorsys.rgb_to_hsv(*rgb)
        out[m] = list(colorsys.hsv_to_rgb(h, min(s, MAX_SAT), min(v, MAX_VALUE)))
    meta["Swatches"] = out


def run_decimate(src, work, blender, budget, ink_studs):
    mats = list(src.faces)
    protect = {m: len(src.faces[m][0]) for m in mats if m.startswith("SWF_")}
    hull = [m for m in mats if not m.startswith("SWF_")]
    out = os.path.join(work, "dec", src.id + ".json")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    unit = 3.0 * float(src.meta.get("Scale", 1.0))          # studs per design unit
    job = {"glb": src.glb, "out": out, "drop": [], "ink": [], "hull": hull, "protect": protect, "budget": budget,
           "ink_t": ink_studs / unit, "crease_deg": float(src.meta.get("Crease", 70))}
    jp = os.path.join(work, "dec", src.id + "_job.json")
    json.dump(job, open(jp, "w", encoding="utf-8"))
    r = subprocess.run([blender, "-b", "--factory-startup", "-P", M.BLENDER_SCRIPT, "--", jp], capture_output=True,
                       text=True)
    if r.returncode != 0 or not os.path.exists(out):
        print(r.stdout[-3000:], r.stderr[-3000:])
        raise RuntimeError(f"Blender decimation failed on {src.id}")
    return json.load(open(out, encoding="utf-8"))


KIT_HEADER = """-- Generated by roblox/tools/creature_to_roblox.py (creature_bodies_blender.py) -- do not edit.
--
-- {name} ({kind} "{cid}"): the skinned mesh {name} in vfx/Roblox/{pack}.glb (ReplicatedStorage.VfxMeshes.{folder}.
-- {name}), its bones named {name}_<bone>. Played by Controllers/Online/CreatureBody.lua ({user}).
--
-- Conventions (studs, Roblox axes; the MountKits / MobKits format):
--   Model space: x right, y up, the creature FACING +Z, its feet at the origin (fliers: the bottom of the body).
--     The pack is written turned half round about Y (Import 3D turns glTF half round).
--   Bones[i], Parents[i] (0 = top bone), Rest[i] = {{px, py, pz, qx, qy, qz, qw}} = Bone.CFrame.
--   Clips.<Name>.Keys[i] = {{f, px, py, pz, qx, qy, qz, qw, f, ...}}: Bone.Transform at frame f (Fps per second; lerp
--     the position, slerp the rotation); false = identity. Loop clips wrap at Frames - 1 (= frame 0); Act is a
--     one-shot (Loop = false) that starts and ends at rest.
--   Speeds.<Clip>: studs/s the moving clip (Run / Flee / Fly) covers at rate 1; Blend: studs/s for its full weight.
--   Tint: the body is baked white where MeshPart.Color should tint it (coat / fur / moth colours).
--   Sockets.<Name> = {{x, y, z, bone}}: model-space points for VFX that ride that bone.
"""


def write_kit(b, out_dir):
    src, sk = b["src"], b["sk"]
    meta = src.meta
    name = src.name
    k = b["scale"]
    pack = meta["Pack"]
    user = "PetController" if meta["Kind"] == "Pet" else "AmbientLife"
    lines = [KIT_HEADER.format(name=name, kind="companion" if meta["Kind"] == "Pet" else "critter", cid=meta["Id"],
                               pack=pack, folder=FOLDER[pack], user=user), "return {"]
    lines.append(f'\tId = "{meta["Id"]}",')
    lines.append(f'\tMobId = "{name}",')
    lines.append(f'\tKind = "{meta["Kind"]}",')
    lines.append(f'\tPack = "{pack}",')
    lines.append(f'\tFolder = "{FOLDER[pack]}",')
    lines.append(f"\tHeight = {T.fmt(b['height'], 3)},")
    lines.append(f"\tWidth = {T.fmt(b['width'], 3)},")
    lines.append(f"\tTriangles = {b['tris']},")
    lines.append(f"\tFly = {'true' if meta.get('Fly') else 'false'},")
    lines.append(f"\tTint = {'true' if meta.get('Tint') else 'false'},")
    lines.append(f"\tBlend = {T.fmt(float(meta.get('Blend', 4.0)), 2)},")
    lines.append("\tSpeeds = { " + ", ".join(f"{c} = {T.fmt(float(v), 2)}" for c, v in sorted(meta.get("Speeds", {}).items()))
                 + " },")
    lines.append("\tSockets = {")
    for sname, (x, y, z, bone) in sorted(meta.get("Sockets", {}).items()):
        lines.append(f'\t\t{sname} = {{{T.fmt(x * k, 3)}, {T.fmt(y * k, 3)}, {T.fmt(z * k, 3)}, "{name}_{bone}"}},')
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
        loop = cname != "Act"
        lines.append(f"\t\t{cname} = {{")
        lines.append(f"\t\t\tFps = {N.FPS}, Frames = {frames}, Length = {T.fmt((frames - 1) / N.FPS)}, "
                     f"Loop = {'true' if loop else 'false'},")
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
            for kk in keep:
                flat.append(kk)
                flat.extend(vals[kk])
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
    ap.add_argument("--ids", default="")
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "creature_to_roblox"))
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--skip-build", action="store_true")
    ap.add_argument("--skip-review", action="store_true")
    ap.add_argument("--no-pack", action="store_true", help="kits + review only")
    args = ap.parse_args()
    ids = [m for m in args.ids.split(",") if m] or ALL
    print(f"{len(ids)} creatures: {', '.join(ids)}")
    if not args.skip_build:
        run_build(ids, args.work, args.blender, args.jobs)
    names = {}
    for fn in os.listdir(os.path.join(args.work, "glb")):
        if fn.endswith(".json"):
            meta = json.load(open(os.path.join(args.work, "glb", fn), encoding="utf-8"))
            if meta.get("Id") in ids:
                names[meta["Id"]] = meta["Name"]
    srcs = {cid: N.NpcSource(names[cid], args.work) for cid in ids if cid in names}
    for s in srcs.values():
        cap_palette(s.meta)
    N.GLOW.update(n for s in srcs.values() for n in (k.split("_", 1)[1] for k in s.meta["Swatches"])
                  if n.startswith("glow"))
    with ThreadPoolExecutor(args.jobs) as ex:
        decs = dict(zip(srcs, ex.map(lambda kv: run_decimate(kv[1], args.work, args.blender, BUDGET[kv[0]],
                                                             INK.get(kv[0], INK_PET)), srcs.items())))
    built = []
    for cid, src in srcs.items():
        b = MT.bake(N.build_npc(src, decs[cid]), decs[cid])
        built.append(b)
        print(f"  {cid} ({src.name}): {b['tris']} triangles (ink {b['counts'].get('__INK__', 0)}), "
              f"{len(b['sk'].names)} bones, height {b['height']:.2f}, width {b['width']:.2f}, "
              f"ratio {decs[cid]['ratio']:.3f}")
    review_dir = os.path.join(args.work, "review")
    os.makedirs(review_dir, exist_ok=True)
    packs = {p: (N.GlbWriter(), []) for p in OUT_GLB}
    for b in built:
        name = b["src"].name
        size, review = write_kit(b, OUT_KITS)
        pk = b["src"].meta["Pack"]
        packs[pk][1].append((name, [f"{name}_{n}" for n in b["sk"].names], [p + 1 for p in b["sk"].parent]))
        packs[pk][0].add_body(b, name, True, name + "_")
        rw = N.GlbWriter()
        first = rw.add_body(b, name, False, "", separate_armature=True)
        for cname, tr in review.items():
            rw.add_clip(b, first, cname, tr, N.FPS)
        rw.write(os.path.join(review_dir, name + ".glb"))
        print(f"  kit {name}: {size // 1024} KB")
    if not args.no_pack:
        for pk, (writer, kits) in packs.items():
            want = PETS if pk == "PetBodies" else CRITTERS
            have = {b["src"].meta["Id"] for b in built if b["src"].meta["Pack"] == pk}
            if not kits:
                continue
            if set(want) <= have:
                n = writer.write(OUT_GLB[pk], "pantheon creature_to_roblox.py")
                bad = N.check_pack(OUT_GLB[pk], kits)
                print(f"-> {OUT_GLB[pk]}: {n / 1e6:.2f} MB, {len(kits)} meshes"
                      + (f"; BONE CHECK FAILED: {bad[:6]}" if bad else "; bones ok"))
            else:
                part = os.path.join(args.work, pk + "_partial.glb")
                writer.write(part)
                print(f"(partial {pk}: written to {part}, not vfx/Roblox)")
    if not args.skip_review:
        os.makedirs(SHOTS, exist_ok=True)
        items = []
        for b in built:
            meta = b["src"].meta
            cid = meta["Id"]
            clips = [c for c in ("Idle", "Run", "Fly", "Flee", "Act") if c in meta["Clips"]]
            items.append({"id": cid, "name": meta["Name"], "clips": clips, "fly": bool(meta.get("Fly")),
                          "kind": meta["Kind"], "act": ACT_FRAME.get(cid, 0), "tint": REVIEW_TINT.get(cid),
                          "hover": HOVER if (meta.get("Fly") and meta["Kind"] == "Pet") else 0.0})
        cfg = {"review": review_dir, "out": SHOTS, "items": items,
               "lineups": [{"file": "lineup.png", "ids": [i for i in PETS if i in srcs]},
                           {"file": "lineup_critters.png", "ids": [i for i in CRITTERS if i in srcs]}]}
        cp = os.path.join(args.work, "review_cfg.json")
        json.dump(cfg, open(cp, "w", encoding="utf-8"))
        r = subprocess.run([args.blender, "-b", "--factory-startup", "-P", REVIEW_SCRIPT, "--", cp], capture_output=True,
                           text=True)
        for ln in r.stdout.splitlines():
            if ln.startswith("[review]") or "Error" in ln:
                print("  " + ln)
        if r.returncode != 0:
            print(r.stderr[-2000:])
        montage(items)
        print(f"review sheets -> {SHOTS}")


LABELS = ["game: Idle", "game: moving", "game: true scale (5-stud hero)", "close 3/4: Idle", "close: moving",
          "close: Act", "close: front"]


def montage(items):
    from PIL import Image, ImageDraw, ImageFont
    frames = os.path.join(SHOTS, "frames")
    try:
        font = ImageFont.truetype("C:/Windows/Fonts/georgiab.ttf", 16)
    except OSError:
        font = None
    for it in items:
        cid = it["id"]
        ims = []
        for k in range(len(LABELS)):
            f = os.path.join(frames, f"{cid}_{k}.png")
            if os.path.exists(f):
                ims.append((LABELS[k], Image.open(f).convert("RGB")))
        if not ims:
            continue
        w, h = ims[0][1].size
        cols = 4
        rows = -(-len(ims) // cols)
        sheet = Image.new("RGB", (w * cols, rows * (h + 24) + 30), (24, 22, 20))
        d = ImageDraw.Draw(sheet)
        d.text((8, 6), f"{cid} ({it['name']}): {', '.join(it['clips'])}", fill=(240, 230, 210), font=font)
        for k, (label, im) in enumerate(ims):
            r, c = divmod(k, cols)
            sheet.paste(im, (c * w, 30 + r * (h + 24) + 24))
            d.text((c * w + 6, 30 + r * (h + 24) + 4), label, fill=(230, 220, 200), font=font)
        sheet.save(os.path.join(SHOTS, cid + ".png"))


if __name__ == "__main__":
    main()
