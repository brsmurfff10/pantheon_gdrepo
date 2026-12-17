import os, sys
KIT = r"C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\roblox\assets\mob_clips\cerberus_whelp"
src = open(os.path.join(KIT, "scripts", "clips_extra.py"), encoding="utf-8").read()
src = src[:src.index("# ------------------------------------------------------------------ stations")]
exec(compile(src, "clips_extra", "exec"), globals())
for nm, n, fn in (("pounce", PN, pounce), ("breath", BN, breath), ("summon", SN, summon), ("howl", HN, howl), ("roar", RN, roar), ("hit", TN, hit), ("spawn", PWN, spawn)):
    worst = {}
    bad = {}
    for t in range(n + 1):
        r = fn.raw(t)
        p = fn(t)
        Ms = KIN.fk(p)
        for lg, (up, lo, end) in LEGS.items():
            tgt = FOOT0[lg] + V(_vec(r.get("~" + lg, (0, 0, 0))))
            e = (Ms[end].translation - tgt).length
            if e > 0.025 and abs(_vec(r.get("~" + lg, (0, 0, 0)))[2]) < 0.005:
                bad.setdefault(lg, []).append(t)
            if e > worst.get(lg, (0, 0))[0]:
                worst[lg] = (round(e, 3), t)
        if t in (0, n):
            d = max(max(abs(a - b) for a, b in zip(_vec(p.get(k, (0,0,0))), _vec(IDLE0.get(k, (0,0,0))))) for k in set(p) | set(IDLE0) if not k.startswith("!"))
            print(nm, "t", t, "max diff vs idle0", round(d, 5))
    print(nm, "foot target err", worst, "PLANTED MISS", {k: (v[0], v[-1], len(v)) for k, v in bad.items()})
