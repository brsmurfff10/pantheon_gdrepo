"""Trials realm 2 ("Asphodel Depths") mobs: runs mob_to_roblox.py's pipeline on the realm-2 Myth mobs without touching
the realm-1 outputs (mob_to_roblox.py itself is not edited; its module globals are re-pointed here).

    python -X utf8 roblox/tools/trials_realm2_mobs.py [--blender <exe>] [--mobs shade,lemure] [--skip-fx] [--skip-mobs]

Outputs:
  vfx/Roblox/TrialsRealm2Mobs.glb                      skinned meshes named <MobId> (PascalCase of the Myth id)
  StarterPlayerScripts/MobKits/<MobId>.lua             one per realm-2 mob (same format as realm 1)
  vfx/Roblox/TrialsRealm2Fx.glb + ToonKits/Trials/mob_<id>_{attack,death}.lua
                                                       mesh prefix "TrialsFx2_" so the meshes can sit next to realm 1's
                                                       "TrialsFx0001..." in ReplicatedStorage.VfxMeshes.Trials

Per-mob source overrides (Myth's exports are read-only; these only change how they are evaluated here):
  shade   Myth's "ghost" mech fades the robe and bones to ~25% alpha unless the shader prop `solid` is up, which would
          make the analysis drop them (one opaque skinned mesh can't blend). Evaluated at solid = 0.5: the pale,
          half-materialised ghost look, fully kept.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import mob_to_roblox as M  # noqa: E402

T = M.T
MOBS = ["shade", "skeletal_hoplite", "lemure", "keres", "cerberus_whelp", "erinyes"]
FX_PREFIX = "TrialsFx2_"
OUT_MOBS_GLB = os.path.join(M.REPO, "vfx", "Roblox", "TrialsRealm2Mobs.glb")
OUT_FX_GLB = os.path.join(M.REPO, "vfx", "Roblox", "TrialsRealm2Fx.glb")

# re-point the module (mob_impacts reads M.MOBS; write_kit the header)
M.MOBS = MOBS
M.OUT_MOBS_GLB = OUT_MOBS_GLB
M.OUT_FX_GLB = OUT_FX_GLB
M.KIT_HEADER = M.KIT_HEADER.replace("TrialsRealm1Mobs.glb", "TrialsRealm2Mobs.glb")

SHADER_PROPS = {"shade": {"solid": 0.5}}


def load_mob(mid):
    mob = M.Mob(mid)
    over = SHADER_PROPS.get(mid)
    if over:
        meta = mob.meta
        dicts = [meta.setdefault("rig_props", {}).setdefault("idle", {}), meta.setdefault("consts", {}).setdefault("Body", {})]
        dicts += list(meta.setdefault("mat_props", {}).setdefault("idle", {}).values())
        for d in dicts:
            d.update(over)
    return mob


def convert_fx(mobs, out_glb, out_dir):
    """mob_to_roblox.convert_fx with the realm-2 mesh prefix."""
    bank = T.MeshBank(FX_PREFIX)
    bank.prefix = FX_PREFIX
    report, effects = [], []
    os.makedirs(out_dir, exist_ok=True)
    for mid in mobs:
        for role in ("attack", "death"):
            d = os.path.join(M.VFX_DIR, f"mob_{mid}_{role}")
            if not os.path.isdir(d):
                report.append(f"missing {d}")
                continue
            before = set(m[0] for m in bank.meshes)
            e = T.convert_effect(d, bank, report)
            e["_meshes"] = [m[0] for m in bank.meshes if m[0] not in before]
            effects.append(e)
    tris = {m[0]: len(m[4]) for m in bank.meshes}
    per = {e["Id"]: sum(tris[n] for n in e["_meshes"]) for e in effects}
    total = sum(per.values())
    cap = max(per.values()) if per else 0
    if total > M.FX_BUDGET:
        lo, hi = 0, cap
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if sum(min(v, mid) for v in per.values()) <= M.FX_BUDGET:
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
                P2, N2, C2, F2 = M.cluster_decimate(P, Nn, Cc, F, max(8, int(len(F) * r)))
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blender", default=M.BLENDER)
    ap.add_argument("--mobs", default=",".join(MOBS))
    ap.add_argument("--work", default=os.path.join(os.environ.get("TEMP", "."), "mob_to_roblox_realm2"))
    ap.add_argument("--skip-fx", action="store_true")
    ap.add_argument("--skip-mobs", action="store_true")
    args = ap.parse_args()
    mobs = [m for m in args.mobs.split(",") if m]
    os.makedirs(args.work, exist_ok=True)
    if not args.skip_mobs:
        impacts = M.mob_impacts()
        built = []
        for mid in mobs:
            mob = load_mob(mid)
            info = M.analyse(mob)
            print(f"{mid}: ink {info['ink']} t={info['ink_t']:.4f}, drop {info['drop']}, hull {len(info['hull'])}/{len(info['keep'])} materials")
            dec = M.run_blender(mob, info, args.work, args.blender)
            b = M.build_mob(mob, info, dec)
            built.append(b)
            size = M.write_kit(b, impacts, M.OUT_KITS)
            print(f"  {mob.name}: {b['tris']} triangles, {len(b['sk'].names)} bones, kit {size // 1024} KB")
        M.write_skinned_glb(built, OUT_MOBS_GLB)
        print(f"-> {OUT_MOBS_GLB}")
    if not args.skip_fx:
        convert_fx(mobs, OUT_FX_GLB, M.OUT_FX_LUA)


if __name__ == "__main__":
    main()
