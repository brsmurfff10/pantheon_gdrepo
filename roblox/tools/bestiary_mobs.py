"""Pantheon Online wave 5 bestiary (roblox/ONLINE.md "Wave 5: One World, One Style"): runs mob_to_roblox.py's
pipeline on the new zones' Myth mobs and packs them into Trials realm packs 4.. without touching the realm 1-3 outputs
(its module globals are re-pointed per pack, as trials_realm2_mobs.py does; MOB_TUNE passes per-mob overrides to
the Blender pre-pass through info["job_extra"]).

    python -X utf8 roblox/tools/bestiary_mobs.py [--blender <exe>] [--mobs a,b] [--jobs 6] [--force] [--skip-fx]
                                                 [--plan]

Steps:
  1. per mob, in parallel: analyse + the Blender decimation pre-pass (cached in --work as <id>_info.json /
     <id>_dec.json; --force redoes them, and is needed after a MOB_TUNE change). A mob that fails is skipped and
     reported.
  2. the converted mobs, in ONLINE.md zone order, are packed into realms 4.. : a pack takes mobs while it stays
     under PACK_TRIS triangles (~8.6 MB, the size of the realm 1-3 packs) and MAX_PER_PACK mobs.
  3. per pack N: vfx/Roblox/TrialsRealm<N>Mobs.glb + MobKits/<MobId>.lua, and the attack / death ToonEffects
     vfx/Roblox/TrialsRealm<N>Fx.glb (mesh prefix TrialsR<N>Fx, like realm 3) + ToonKits/Trials/mob_<id>_<role>.lua.
     FX_REALM sends a mob's effects to their own realm's Fx pack (Pazuzu Locust -> TrialsRealm11Fx.glb); FX_SKIP
     leaves an effect out and drops it from the kit (Gashadokuro's death).
  4. writes the pack plan to <work>/bestiary_packs.json (mob -> realm, triangles, bytes).

Import targets (Studio, Import 3D): TrialsRealm<N>Mobs.glb -> ReplicatedStorage.VfxMeshes.Mobs,
TrialsRealm<N>Fx.glb -> ReplicatedStorage.VfxMeshes.Trials.

--skip-mobs writes only the effects; FX conversion is the slow part (minutes per realm), so run one process per realm:
    for n in 4 5 6 7 8 9 10; do python -X utf8 roblox/tools/bestiary_mobs.py --skip-mobs --only-realm $n & done

--plan prints the packing from the cached decimations without writing anything.
"""
import argparse
import concurrent.futures as cf
import json
import os
import sys
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mob_to_roblox as M  # noqa: E402

import numpy as np  # noqa: E402

T = M.T
# Wave 5 has ~50 mobs for 8 packs: a lower triangle budget than realms 1-3 (7000), so 7-8 mobs fit one ~8.6 MB pack.
M.BUDGET = 5200
# Protected materials (eyes, teeth, sockets ...) together keep at most this share of the budget: Gashadokuro's whole
# skull-and-ribs material is called "Socket" and would otherwise keep 36k triangles.
PROTECT_SHARE = 0.25
# Per-mob overrides of the Blender pre-pass job (mob_decimate_blender.py keys; "protect" replaces those materials'
# targets). Gashadokuro is ~3900 separate little bones and skulls (3448 bone pieces, 2115 of them 12-triangle
# nubs; 423 eye-socket spheres): Collapse can't take a closed piece below ~4 triangles, so no ratio fit the budget
# and the 0.02 floor left 16.5k triangles of shards (+ their black hull). min_island drops every piece under 25 cm
# (the skull crown, teeth, finger tips, vertebrae: sub-pixel at the game camera), leaving 130 bones, the big skull's
# two sockets and the 30 wisps, which then decimate cleanly to the budget. island_keep spares the tail's vertebrae
# (their bones would otherwise drop out of the kit); the two sockets keep 96 triangles each.
MOB_TUNE = {"gashadokuro": {"min_island": 0.25, "island_keep": ["tail1", "tail2", "tail3"],
                            "protect": {"GSH_Socket": 192}}}
# GLSL distance(), used by Hellspawn v2's shaders, is missing from toon_to_roblox's translator: added here only.
if "F_distance" not in T.NS:
    T.NS["F_distance"] = lambda a, b: np.linalg.norm(T._as(a) - T._as(b), axis=1, keepdims=True)

# ONLINE.md wave 5 bestiary table, zone order (Outskirts -> Pandemonium).
ZONES = [
    ("Outskirts", ["scarab_swarm", "mimic_pithos"]),
    ("Yomi", ["gashadokuro", "nian", "kappa_elder"]),
    ("Asphodel", ["chthonic_spirit", "bog_body", "spartoi"]),
    ("Olympus", ["harpy", "centaur_raider", "cyclops_youth", "stymphalian_bird", "talos_fragment", "bronze_bull",
                 "satyr", "myrmidon_ant"]),
    ("Frostveil", ["draugr", "troll", "fenrir_pup", "dokkalfr", "wendigo_husk", "lycaon_wolf"]),
    ("Labyrinth", ["minotaur_calf", "gorgon", "lamia", "hydra_spawn", "siren", "basilisk", "lernaean_leech",
                   "python_spawn", "empusa", "naga_guard"]),
    ("Gehenna", ["abishai", "abishai_black", "abishai_blue", "abishai_green", "abishai_white", "hellspawn", "imp",
                 "cacodemon", "gallu", "eurynomos", "pazuzu_locust", "ifrit"]),
    ("Pandemonium", ["hellspawn_v2", "mara", "nuckelavee", "tzitzimitl", "rakshasa", "chimera_cub", "manticore",
                     "banshee"]),
]
FIRST_REALM = 4
LAST_REALM = 11
PACK_TRIS = 42500        # ~8.7 MB of skinned triangles (204 bytes each), the realm 1-3 packs' size
MAX_PER_PACK = 8
# Effects too heavy to share their realm's Fx pack go to a realm of their own (Pazuzu Locust's swarms are ~970k source
# triangles in hundreds of tiny meshes: decimated they still fill most of a pack).
FX_REALM = {"pazuzu_locust": 11}
# Effects left out: Gashadokuro's death (24 MB, 424 tracks) runs for over half an hour in toon_to_roblox's
# convert_effect without finishing; its kit drops the Fx.Death entry (the body still plays its death clip and fades).
FX_SKIP = {"gashadokuro": {"death"}}
# A skipped effect's stand-in: another mob's effect, written into the kit with a Scale (MobBody multiplies it into
# the body scale). Gashadokuro (15.5 studs) collapses in the Skeletal Hoplite's bone burst (8 studs) x1.9.
FX_STANDIN = {("gashadokuro", "death"): 'Death = { Id = "mob_skeletal_hoplite_death", Start = 0, Frames = 85, '
                                        'Anchor = {6.2,0,5.5}, Axis = {0.8192,0,0.5736}, Scale = 1.9 },'}


class _SkipPath:
    """os.path for mob_to_roblox.convert_fx with the FX_SKIP effect folders reported missing."""

    def __getattr__(self, name):
        return getattr(os.path, name)

    @staticmethod
    def isdir(p):
        base = os.path.basename(os.path.normpath(p))
        for mid, roles in FX_SKIP.items():
            if base in {f"mob_{mid}_{r}" for r in roles}:
                return False
        return os.path.isdir(p)


class _SkipOs:
    path = _SkipPath()

    def __getattr__(self, name):
        return getattr(os, name)


M.os = _SkipOs()
# Myth's "basic" plays another clip for these (attack2); the kit's only Attack clip is "attack", so its Impact is
# the impact of the Myth attack that plays "attack".
IMPACT_OVERRIDE = {"minotaur_calf": 1.933, "manticore": 0.433}
# The four coloured Abishai and Hellspawn v2 ship no idle clip (Myth keeps the last clip playing): their kit's Idle is
# the walk clip.
M.CLIP_FALLBACK.setdefault("idle", [])
if "walk" not in M.CLIP_FALLBACK["idle"]:
    M.CLIP_FALLBACK["idle"].append("walk")


def all_mobs():
    return [m for _, ms in ZONES for m in ms]


def prepare(mid, work, blender, force):
    """Analyse + Blender pre-pass for one mob (worker process). Returns (mid, tris, error)."""
    info_p = os.path.join(work, mid + "_info.json")
    dec_p = os.path.join(work, mid + "_dec.json")
    try:
        if not force and os.path.exists(info_p) and os.path.exists(dec_p):
            return mid, len(json.load(open(dec_p, encoding="utf-8"))["tris"]), None
        mob = M.Mob(mid)
        info = M.analyse(mob)
        prot = info["protect"]
        cap = PROTECT_SHARE * M.BUDGET
        if sum(prot.values()) > cap:
            k = cap / sum(prot.values())
            info["protect"] = {m: int(min(n, max(60, n * k))) for m, n in prot.items()}
        tune = dict(MOB_TUNE.get(mid, {}))
        info["protect"].update(tune.pop("protect", {}))
        if tune:
            info["job_extra"] = tune
        if not info["keep"]:
            return mid, 0, "every material is ink or transparent"
        dec = M.run_blender(mob, info, work, blender)
        js = dict(info)
        js["ink_rgb"] = [float(x) for x in np.asarray(info["ink_rgb"]).reshape(-1)]
        json.dump(js, open(info_p, "w", encoding="utf-8"))
        return mid, len(dec["tris"]), None
    except Exception as e:  # noqa: BLE001
        return mid, 0, f"{e!r}\n{traceback.format_exc()[-1500:]}"


def plan_packs(ok):
    """[(realm, [mids])] in zone order, each under PACK_TRIS / MAX_PER_PACK."""
    packs, cur, tris = [], [], 0
    for mid in all_mobs():
        if mid not in ok:
            continue
        t = ok[mid]
        if cur and (tris + t > PACK_TRIS or len(cur) >= MAX_PER_PACK):
            packs.append(cur)
            cur, tris = [], 0
        cur.append(mid)
        tris += t
    if cur:
        packs.append(cur)
    return [(FIRST_REALM + k, p) for k, p in enumerate(packs)]


def write_fx(realm, mids):
    M.OUT_FX_GLB = os.path.join(M.REPO, "vfx", "Roblox", f"TrialsRealm{realm}Fx.glb")
    M.convert_fx(mids, M.OUT_FX_GLB, M.OUT_FX_LUA, f"TrialsR{realm}Fx")
    print(f"-> {M.OUT_FX_GLB} ({os.path.getsize(M.OUT_FX_GLB) / 1e6:.2f} MB)", flush=True)


def write_pack(realm, mids, work, skip_fx, skip_mobs=False):
    M.MOBS = list(mids)   # mob_impacts reads M.MOBS
    M.OUT_MOBS_GLB = os.path.join(M.REPO, "vfx", "Roblox", f"TrialsRealm{realm}Mobs.glb")
    M.OUT_FX_GLB = os.path.join(M.REPO, "vfx", "Roblox", f"TrialsRealm{realm}Fx.glb")
    impacts = M.mob_impacts()
    impacts.update({k: v for k, v in IMPACT_OVERRIDE.items() if k in mids})
    built = []
    for mid in ([] if skip_mobs else mids):
        mob = M.Mob(mid)
        info = json.load(open(os.path.join(work, mid + "_info.json"), encoding="utf-8"))
        info["ink_rgb"] = np.array(info["ink_rgb"])
        dec = json.load(open(os.path.join(work, mid + "_dec.json"), encoding="utf-8"))
        b = M.build_mob(mob, info, dec)
        built.append(b)
        size = M.write_kit(b, impacts, M.OUT_KITS)
        for role in FX_SKIP.get(mid, ()):
            kp = os.path.join(M.OUT_KITS, mob.name + ".lua")
            lines = open(kp, encoding="utf-8").read().split("\n")
            tag = f'Id = "mob_{mid}_{role}"'
            hit = [i for i, l in enumerate(lines) if tag in l]
            lines = [l for l in lines if tag not in l]
            standin = FX_STANDIN.get((mid, role))
            if standin:
                # in the skipped line's place (Attack, Death order kept), else first in Fx
                at = hit[0] if hit else next(i for i, l in enumerate(lines) if l.strip() == "Fx = {") + 1
                lines.insert(at, "\t\t" + standin)
            open(kp, "w", encoding="utf-8", newline="\n").write("\n".join(lines))
        print(f"  realm {realm} {mob.name}: {b['tris']} triangles, {len(b['sk'].names)} bones, kit {size // 1024} KB")
    if built:
        M.write_skinned_glb(built, M.OUT_MOBS_GLB)
        print(f"-> {M.OUT_MOBS_GLB} ({os.path.getsize(M.OUT_MOBS_GLB) / 1e6:.2f} MB)", flush=True)
    if not skip_fx:
        write_fx(realm, [m for m in mids if FX_REALM.get(m, realm) == realm])
    return {mid: b["tris"] for mid, b in zip(mids, built)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=M.BLENDER)
    ap.add_argument("--mobs", default="")
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "bestiary_mobs"))
    ap.add_argument("--jobs", type=int, default=6)
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--skip-fx", action="store_true")
    ap.add_argument("--skip-mobs", action="store_true", help="only the effects (e.g. one process per realm)")
    ap.add_argument("--plan", action="store_true")
    ap.add_argument("--only-realm", type=int, default=0, help="write only this realm's pack")
    args = ap.parse_args()
    os.makedirs(args.work, exist_ok=True)
    mobs = [m for m in args.mobs.split(",") if m] or all_mobs()
    ok, failed = {}, {}
    with cf.ProcessPoolExecutor(max_workers=max(1, args.jobs)) as ex:
        futs = [ex.submit(prepare, m, args.work, args.blender, args.force) for m in mobs]
        for f in cf.as_completed(futs):
            mid, tris, err = f.result()
            if err:
                failed[mid] = err
                print(f"! {mid} failed: {err.splitlines()[0]}", flush=True)
            else:
                ok[mid] = tris
                print(f"{mid}: {tris} triangles", flush=True)
    if args.mobs:
        # a partial run: only prepare; packing needs the full set
        for m in all_mobs():
            if m not in ok and os.path.exists(os.path.join(args.work, m + "_dec.json")):
                ok[m] = len(json.load(open(os.path.join(args.work, m + "_dec.json"), encoding="utf-8"))["tris"])
    packs = plan_packs(ok)
    for realm, mids in packs:
        print(f"realm {realm}: {', '.join(mids)} ({sum(ok[m] for m in mids)} triangles)")
    if packs and packs[-1][0] > LAST_REALM:
        sys.exit(f"needs realms up to {packs[-1][0]} (> {LAST_REALM}): lower the budget or drop mobs")
    if args.plan:
        return
    plan = {"packs": {}, "failed": failed}
    for realm, mids in packs:
        if args.only_realm and realm != args.only_realm:
            continue
        tris = write_pack(realm, mids, args.work, args.skip_fx, args.skip_mobs)
        plan["packs"][str(realm)] = {"mobs": tris, "bytes": os.path.getsize(M.OUT_MOBS_GLB)}
    if not args.skip_fx:
        for realm in sorted(set(FX_REALM.values())):
            if args.only_realm in (0, realm):
                write_fx(realm, [m for m, r in FX_REALM.items() if r == realm and m in ok])
    if not args.skip_mobs:
        name = f"bestiary_packs_{args.only_realm}.json" if args.only_realm else "bestiary_packs.json"
        json.dump(plan, open(os.path.join(args.work, name), "w"), indent=1)


if __name__ == "__main__":
    main()
