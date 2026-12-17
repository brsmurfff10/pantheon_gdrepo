"""Rebuilds the mob / boss mesh packs (vfx/Roblox/TrialsRealm<N>Mobs.glb, TrialsBosses<N>.glb) after a change to how
mob_to_roblox.py bakes meshes (2026-12-16: per-corner toon colours + 80 degree creases, so bodies read smooth instead of
faceted; the golem's forehead inscription cut). Only the GLBs are written: the kits (MobKits/*.lua) hold the skeleton
and clips, which these changes don't touch, so they stay as they are (realm 1-3 kits also carry hand edits).

    python -X utf8 roblox/tools/rebuild_mob_glbs.py [--packs realm1,boss3,...] [--jobs 6] [--out <dir>]

Each pack is built with the settings it was first made with (see the scripts named in PACKS) and checked against the
kits' Triangles counts (a mesh whose count moved by more than 2% is reported; the golem's is expected to move).
"""
import argparse
import concurrent.futures as cf
import json
import os
import re
import sys
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

KITS = os.path.join(HERE, "..", "src", "StarterPlayer", "StarterPlayerScripts", "MobKits")
MOBS_SRC = os.path.join(HERE, "..", "..", "vfx", "mobs_src", "assets")

# name -> (output glb stem, kind, mob ids); kind picks the build settings
PACKS = {
    "realm1": ("TrialsRealm1Mobs", "trials", ["sand_wraith", "anubite_jackal", "mummified_priest", "ammit_hound",
                                              "serpopard", "golem"]),
    "realm2": ("TrialsRealm2Mobs", "realm2", ["shade", "skeletal_hoplite", "lemure", "keres", "cerberus_whelp",
                                              "erinyes"]),
    "realm3": ("TrialsRealm3Mobs", "trials", ["kappa", "tengu", "jorogumo", "jiangshi", "kamaitachi", "oni"]),
    # realm 4 drops Gashadokuro: its body moved to realm 12 (the template was replaced)
    "realm4": ("TrialsRealm4Mobs", "bestiary", ["scarab_swarm", "mimic_pithos", "nian"]),
    "realm5": ("TrialsRealm5Mobs", "bestiary", ["kappa_elder", "chthonic_spirit", "bog_body", "spartoi", "harpy",
                                                "centaur_raider", "cyclops_youth", "stymphalian_bird"]),
    "realm6": ("TrialsRealm6Mobs", "bestiary", ["talos_fragment", "bronze_bull", "satyr", "myrmidon_ant", "draugr",
                                                "troll", "fenrir_pup", "dokkalfr"]),
    "realm7": ("TrialsRealm7Mobs", "bestiary", ["wendigo_husk", "lycaon_wolf", "minotaur_calf", "gorgon", "lamia",
                                                "hydra_spawn", "siren", "basilisk"]),
    "realm8": ("TrialsRealm8Mobs", "bestiary", ["lernaean_leech", "python_spawn", "empusa", "naga_guard", "abishai",
                                                "abishai_black", "abishai_blue", "abishai_green"]),
    "realm9": ("TrialsRealm9Mobs", "bestiary", ["abishai_white", "hellspawn", "imp", "cacodemon", "gallu",
                                                "eurynomos", "pazuzu_locust", "ifrit"]),
    "realm10": ("TrialsRealm10Mobs", "bestiary", ["hellspawn_v2", "mara", "nuckelavee", "tzitzimitl", "rakshasa",
                                                  "chimera_cub", "manticore", "banshee"]),
    "realm12": ("TrialsRealm12Mobs", "bestiary", ["gashadokuro"]),
    "realm13": ("TrialsRealm13Mobs", "hrimthurs", ["hrimthurs"]),
    "boss1": ("TrialsBosses1", "boss", ["plutus", "atlach_nacha", "theokoles", "pluto", "king_midas"]),
    "boss2": ("TrialsBosses2", "boss", ["icarus", "wendigo", "zodd", "aphrodite", "naamah"]),
    "boss3": ("TrialsBosses3", "boss", ["moloch", "andras", "orias", "vassago", "titivilus"]),
    "boss4": ("TrialsBosses4", "boss", ["belphegor", "cain", "chemoth", "beelzebub", "asmodeus"]),
    "boss5": ("TrialsBosses5", "boss", ["lucifer", "dis", "belial", "baal", "astaroth"]),
    "boss6": ("TrialsBosses6", "boss", ["leviathan", "satan"]),
}


def kit_tris(name):
    p = os.path.join(KITS, name + ".lua")
    if not os.path.exists(p):
        return None
    m = re.search(r"Triangles = (\d+)", open(p, encoding="utf-8").read())
    return int(m.group(1)) if m else None


def build_pack(key, out_dir, work_root):
    """One pack, in its own process (the modules' globals are re-pointed per kind)."""
    stem, kind, mids = PACKS[key]
    try:
        if kind == "realm2":
            import trials_realm2_mobs as R2
            M = R2.M
            load = R2.load_mob
        else:
            import mob_to_roblox as M
            load = M.Mob
        B = None
        if kind in ("bestiary", "hrimthurs"):
            import bestiary_mobs as B  # noqa: N811  (sets M.BUDGET = 5200, adds its shader / clip shims)
        M.BUDGET = {"trials": 7000, "realm2": 7000, "bestiary": 5200, "hrimthurs": 5200, "boss": 8000}[kind]
        if kind == "hrimthurs":
            M.MOB_DIR = os.path.join(MOBS_SRC, "models", "mobs")
            M.VFX_DIR = os.path.join(MOBS_SRC, "vfx")
        work = os.path.join(work_root, key)
        os.makedirs(work, exist_ok=True)
        built, report = [], []
        for mid in mids:
            mob = load(mid)
            if kind == "boss":
                mob.name = "Boss" + mob.name
            if B is not None:
                # bestiary_mobs.prepare: its protect cap and MOB_TUNE (Gashadokuro's island cull), then the cached job
                _, _, err = B.prepare(mid, work, M.BLENDER, True)
                if err:
                    raise RuntimeError(err)
                import numpy as np
                info = json.load(open(os.path.join(work, mid + "_info.json"), encoding="utf-8"))
                info["ink_rgb"] = np.array(info["ink_rgb"])
                dec = json.load(open(os.path.join(work, mid + "_dec.json"), encoding="utf-8"))
            else:
                info = M.analyse(mob)
                dec = M.run_blender(mob, info, work, M.BLENDER)
            b = M.build_mob(mob, info, dec)
            built.append(b)
            old = kit_tris(mob.name)
            report.append((mob.name, old, b["tris"]))
        out = os.path.join(out_dir, stem + ".glb")
        M.write_skinned_glb(built, out)
        return key, out, report, None
    except Exception as e:  # noqa: BLE001
        return key, None, [], f"{e!r}\n{traceback.format_exc()[-2000:]}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--packs", default=",".join(PACKS))
    ap.add_argument("--jobs", type=int, default=6)
    ap.add_argument("--out", default=os.path.join(HERE, "..", "..", "vfx", "Roblox"))
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "rebuild_mob_glbs"))
    args = ap.parse_args()
    keys = [k for k in args.packs.split(",") if k]
    os.makedirs(args.out, exist_ok=True)
    bad = 0
    with cf.ProcessPoolExecutor(max_workers=args.jobs, max_tasks_per_child=1) as ex:  # fresh globals per pack
        futs = [ex.submit(build_pack, k, os.path.abspath(args.out), args.work) for k in keys]
        for f in cf.as_completed(futs):
            key, out, report, err = f.result()
            if err:
                bad += 1
                print(f"! {key} failed: {err}", flush=True)
                continue
            print(f"{key} -> {out}", flush=True)
            for name, old, new in report:
                flag = "" if old and abs(new - old) <= 0.02 * old else "   <-- moved"
                print(f"    {name}: {old} -> {new} triangles{flag}", flush=True)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
