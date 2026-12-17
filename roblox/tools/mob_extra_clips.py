"""Adds extra animation clips (boss moves, hit reactions, spawns) to a Trials mob without touching its mesh.

    python -X utf8 roblox/tools/mob_extra_clips.py golem [cerberus_whelp oni ...] [--glb <path>]

Input per mob (Myth id): roblox/assets/mob_clips/<id>/<id>_extra.glb, the mob's rig re-exported the way
myth_gamedev/vfx/mobs_ref/export_mobs.py exports it, holding the shipped clips plus the new ones, and an optional
clips.json beside it ({ name: { impact_s, ... } }). The skeleton and rest pose are read from the shipped Myth glb
(myth-arpg/assets/models/mobs/<id>/<id>.glb, read-only) and the bone list from the existing
StarterPlayerScripts/MobKits/<MobId>.lua, so the clips line up with the mesh that's already imported.

Checks before writing: every kit bone is in the extra glb under the same name, its rest TRS matches the shipped glb,
and the extra glb's `idle` reproduces the kit's Idle (same Transforms per frame).

Output: StarterPlayerScripts/MobKits/Extra/<MobId>.lua = { Clips = { <Name> = <clip in the MobKits format> },
Impacts = { <Name> = seconds } }. Clip names are PascalCase of the glb's animation names (slam -> Slam). MobBody
merges them into the kit: a boss's Special plays the clip named after the attack key (MobAttack), Spawn plays Spawn,
and a hit plays Hit over Idle / Move.
"""
import argparse
import json
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mob_to_roblox as M  # noqa: E402
import toon_to_roblox as T  # noqa: E402

CLIPS_DIR = os.path.join(M.REPO, "roblox", "assets", "mob_clips")
OUT_DIR = os.path.join(M.OUT_KITS, "Extra")
SHIPPED = {"idle", "walk", "run", "attack", "attack2", "attack3", "death", "death2"}
REST_TOL = 2e-4
IDLE_TOL = 2e-3


class ExtraSource:
    """The extra glb's animations, re-targeted onto the shipped glb's node indices by node name."""

    def __init__(self, mob, path):
        self.j, self.bin = T.read_glb(path)
        self.mob = mob
        by_name = {n.get("name"): i for i, n in enumerate(mob.nodes)}
        self.remap = {}
        for i, n in enumerate(self.j["nodes"]):
            k = by_name.get(n.get("name"))
            if k is not None:
                self.remap[i] = k
        self.anims = {a["name"]: a for a in self.j.get("animations", [])}

    def rest_errors(self, names):
        own = {n.get("name"): n for n in self.j["nodes"]}
        worst = []
        for name in names:
            n = own.get(name)
            if n is None:
                worst.append((name, float("inf")))
                continue
            i = next(k for k, m in enumerate(self.mob.nodes) if m.get("name") == name)
            t0, r0, s0 = self.mob.trs(i)
            t1 = np.array(n.get("translation", [0, 0, 0]), float)
            r1 = np.array(n.get("rotation", [0, 0, 0, 1]), float)
            s1 = np.array(n.get("scale", [1, 1, 1]), float)
            if np.dot(r0, r1) < 0:
                r1 = -r1
            e = max(np.abs(t0 - t1).max(), np.abs(r0 - r1).max(), np.abs(s0 - s1).max())
            worst.append((name, e))
        return sorted(worst, key=lambda x: -x[1])

    def sample(self, clip):
        a = self.anims[clip]
        out = {}
        frames = 0
        for ch in a["channels"]:
            node = ch["target"].get("node")
            if node not in self.remap:
                continue
            s = a["samplers"][ch["sampler"]]
            v = T.accessor(self.j, self.bin, s["output"])
            if s.get("interpolation") == "CUBICSPLINE":
                v = v[1::3]
            out.setdefault(self.remap[node], {})[ch["target"]["path"]] = v
            frames = max(frames, len(v))
        return out, frames


def kit_bones(name):
    src = open(os.path.join(M.OUT_KITS, name + ".lua"), encoding="utf-8").read()
    m = re.search(r"\n\tBones = \{(.*?)\},\n", src)
    bones = json.loads("[" + m.group(1) + "]")
    prefix = name + "_"
    return [b[len(prefix):] if b.startswith(prefix) else b for b in bones]


def pascal_clip(n):
    return "".join(w[:1].upper() + w[1:] for w in re.split(r"[_\s]+", n) if w)


def transforms(sk, src, clip):
    """Per frame, per bone 4x4 Transforms of `clip` read from `src` (Skeleton.clip with a swapped sampler)."""
    real = sk.mob.sample
    sk.mob.sample = src.sample
    try:
        return sk.clip(clip)
    finally:
        sk.mob.sample = real


def clip_lua(name, tr, frames, fps, loop):
    lines = [f"\t\t{name} = {{",
             f"\t\t\tFps = {T.fmt(fps)}, Frames = {frames}, Length = {T.fmt((frames - 1) / fps)}, Loop = {'true' if loop else 'false'},",
             "\t\t\tKeys = {"]
    for bi in range(len(tr[0])):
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
        lines.append("\t\t\t\t" + M.lua_num_list(flat, 4) + ",")
    lines += ["\t\t\t},", "\t\t},"]
    return lines


def convert(mid, glb=None):
    mob = M.Mob(mid)
    name = mob.name
    glb = glb or os.path.join(CLIPS_DIR, mid, mid + "_extra.glb")
    meta_path = os.path.join(os.path.dirname(glb), "clips.json")
    meta = json.load(open(meta_path, encoding="utf-8")) if os.path.exists(meta_path) else {}
    bones = kit_bones(name)
    sk = M.Skeleton(mob, set(bones))
    if sk.names != bones:
        raise RuntimeError(f"{mid}: the skeleton rebuilt from the shipped glb doesn't match MobKits/{name}.lua's bones")
    src = ExtraSource(mob, glb)
    errs = src.rest_errors([mob.nodes[n].get("name") for n in sk.nodes])
    if errs[0][1] > REST_TOL:
        raise RuntimeError(f"{mid}: extra glb rest pose differs from the shipped one: {errs[:5]}")
    fps = float(mob.meta.get("fps", 30))
    if "idle" in src.anims:
        a, fa = sk.clip("idle")
        b, fb = transforms(sk, src, "idle")
        if fa != fb:
            raise RuntimeError(f"{mid}: idle has {fb} frames in the extra glb, {fa} shipped")
        worst = max(np.abs(a[f][k] - b[f][k]).max() for f in range(fa) for k in range(len(bones)))
        if worst > IDLE_TOL:
            raise RuntimeError(f"{mid}: the extra glb's idle differs from the shipped idle by {worst:.4f}")
        print(f"{mid}: rest max err {errs[0][1]:.2e}, idle max err {worst:.2e}")
    else:
        print(f"{mid}: WARNING no idle in the extra glb to check against; rest max err {errs[0][1]:.2e}")
    lines = [f"-- Generated by roblox/tools/mob_extra_clips.py from roblox/assets/mob_clips/{mid} -- do not edit.",
             f"-- Extra clips for MobKits/{name} (same bones, same format); MobBody merges them into the kit.",
             "return {", "\tClips = {"]
    impacts = {}
    made = []
    for an in src.anims:
        if an in SHIPPED:
            continue
        cname = pascal_clip(an)
        tr, frames = transforms(sk, src, an)
        lines += clip_lua(cname, tr, frames, fps, bool(meta.get(an, {}).get("loop", False)))
        imp = meta.get(an, {}).get("impact_s")
        if isinstance(imp, list):   # several hits (shockwave rings): the first one is the attack's Impact
            imp = imp[0] if imp else None
        if imp is not None:
            impacts[cname] = float(imp)
        made.append(f"{cname}({frames}f)")
    lines.append("\t},")
    lines.append("\tImpacts = {" + ", ".join(f"{k} = {T.fmt(v, 3)}" for k, v in sorted(impacts.items())) + "},")
    lines.append("}")
    os.makedirs(OUT_DIR, exist_ok=True)
    out = os.path.join(OUT_DIR, name + ".lua")
    open(out, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    print(f"{mid}: wrote {os.path.relpath(out, M.REPO)}: {' '.join(made)}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mobs", nargs="+")
    ap.add_argument("--glb")
    a = ap.parse_args()
    for mid in a.mobs:
        convert(mid, a.glb)


if __name__ == "__main__":
    main()
