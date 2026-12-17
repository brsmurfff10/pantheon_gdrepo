"""Writes Shared/Trials/MobDefs/Bosses.lua: the Myth ARPG bosses as Trials mob defs (ONLINE.md wave 5, boss stream).

    python -X utf8 roblox/tools/boss_defs_to_lua.py [--print-clips]

The packs were made with (one run per pack; see the report in ONLINE.md wave 5 / the boss stream):
    python -X utf8 roblox/tools/mob_to_roblox.py --mobs <ids> --pack-name TrialsBosses<N> --kit-prefix Boss --budget 8000
        --skip-fx --extra-max 3.5 --tol-mult 5 --extra-clips "$(python -X utf8 roblox/tools/boss_defs_to_lua.py --print-clips)"

The kits come from mob_to_roblox.py (packs TrialsBosses<N>, --kit-prefix Boss, --extra-clips); --print-clips prints
the --extra-clips argument the BOSSES table below needs (every ability's and transition's Myth clip).

Read-only inputs: myth-arpg/assets/models/mobs/<id>/<id>.json (the report's clip lengths and impact frames, the model
height). Each ability's Impact is its clip's impact (Myth's, else EXTRA_IMPACT of its length, at most
EXTRA_IMPACT_MAX: the same rule mob_to_roblox writes into the kit's Impacts), so MobBody's clip lands on the hit.

Numbers: Health = Myth base_hp x HP_SCALE (the Golem Warden is 900); world bosses get Leveling's level power on top
(WorldService / WorldEventService). Speed = Myth move_speed x SPEED_SCALE studs/s (bosses walk a little slower than
heroes run). Damage is Myth's ability damage, roughly (a Golem Warden slam is 36). Every boss gets its body at
HEIGHT studs (BodyOf = itself, BodyScale = HEIGHT / the kit's height).
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
MYTH = os.path.abspath(os.path.join(REPO, "..", "myth_gamedev", "myth-arpg"))
MOB_DIR = os.path.join(MYTH, "assets", "models", "mobs")
OUT = os.path.join(REPO, "roblox", "src", "ReplicatedStorage", "Shared", "Trials", "MobDefs", "Bosses.lua")
SCALE = 3.0
HP_SCALE = 0.25
SPEED_SCALE = 1.5
EXTRA_IMPACT = 0.45
EXTRA_IMPACT_MAX = 1.4
EXTRA_MAX = 3.5          # mob_to_roblox --extra-max: the kit's ability / transition clips are cut to this many seconds


def pascal(s):
    return "".join(w.capitalize() for w in s.split("_"))


# ---------------------------------------------------------------- attack builders (MobService kinds)
def melee(dmg, rng=13, angle=110, windup=0.9, cd=2.2, **kw):
    return dict(Kind="Melee", Range=rng, Angle=angle, MaxRange=rng - 2, Windup=windup, Damage=dmg, Cooldown=cd,
                Recover=0.6, **kw)


def slam(dmg, radius=14, windup=1.2, cd=8, max_range=None, **kw):
    return dict(Kind="Slam", Radius=radius, MaxRange=max_range or radius * 0.8, Windup=windup, Damage=dmg,
                Cooldown=cd, Recover=0.7, **kw)


def bolt(dmg, count=1, spread=0, speed=55, radius=1.4, rng=70, windup=1.0, cd=7, **kw):
    d = dict(Kind="Projectile", MinRange=0, MaxRange=rng * 0.8, NeedsSight=True, Speed=speed, Radius=radius,
             Range=rng, Windup=windup, Damage=dmg, Cooldown=cd, Recover=0.5, **kw)
    if count > 1:
        d["Count"], d["Spread"] = count, spread
    return d


def dash(dmg, length=40, width=7, speed=60, windup=1.0, cd=9, min_range=10, **kw):
    return dict(Kind="Dash", MinRange=min_range, MaxRange=length * 0.85, NeedsSight=True, Speed=speed,
                Length=length, Width=width, Windup=windup, Damage=dmg, Cooldown=cd, Recover=0.8, **kw)


def rings(dmg, n=4, first=12, step=10, width=6, delay=0.4, windup=1.2, cd=12, **kw):
    return dict(Kind="Shockwave", MaxRange=max(first, first + step * (n - 1)), Windup=windup, Damage=dmg, Cooldown=cd, Recover=0.5,
                Rings=[dict(Radius=first + step * i, Width=width, Delay=round(delay * i, 2)) for i in range(n)], **kw)


def summon(mob, count=2, max_alive=4, cd=16, windup=1.1, spread=16, **kw):
    return dict(Kind="Summon", MaxRange=200, MobId=mob, Count=count, MaxAlive=max_alive, Spread=spread,
                Windup=windup, Cooldown=cd, Recover=0.5, **kw)


def rain(dmg, count=6, radius=7, spread=22, interval=0.25, windup=1.3, cd=12, rng=90, **kw):
    return dict(Kind="Rain", MaxRange=rng, Count=count, Radius=radius, Spread=spread, Interval=interval,
                Windup=windup, Damage=dmg, Cooldown=cd, Recover=0.5, **kw)


def line(dmg, length=60, width=8, windup=1.3, cd=10, **kw):
    return dict(Kind="Line", MaxRange=length * 0.85, Length=length, Width=width, Windup=windup, Damage=dmg,
                Cooldown=cd, Recover=0.6, **kw)


def leap(dmg, radius=11, windup=1.3, cd=12, min_range=12, max_range=60, **kw):
    return dict(Kind="Leap", MinRange=min_range, MaxRange=max_range, Radius=radius, Windup=windup, Damage=dmg,
                Cooldown=cd, Recover=0.8, **kw)


def buff(windup=0.8, cd=20, **kw):
    return dict(Kind="Buff", MaxRange=200, Windup=windup, Cooldown=cd, Recover=0.4, **kw)


def st(name, dur):
    return dict(Name=name, Duration=dur)


def kb(dist, dur=0.3):
    return dict(Distance=dist, Duration=dur)


def burn(dps, ticks=3):
    return dict(Kind="Burn", Damage=dps, Ticks=ticks)


def poison(dps, ticks=4):
    return dict(Kind="Poison", Damage=dps, Ticks=ticks)


# ---------------------------------------------------------------- the bosses
# id: Myth id. hp / speed: Myth base_hp / move_speed. height: studs. basic: the Basic attack (the kit's Attack clip).
# abilities: [ (key, Myth name, clip, attack) ] in Myth's order. tiers: [ (until, [keys added]) ] as Myth's tiers.
# transition: (clip, seconds) played invulnerable at each tier boundary. summon / flavour in the comments.
B = {}

B["plutus"] = dict(
    blurb="Greed's roaming lord: a crystal-crowned miser whose staff hurls shrapnel and hexes.",
    hp=5000, speed=4.6, height=16, color=(120, 220, 200), basic=melee(24, 13, 100, cd=2.0),
    abilities=[
        ("MetalExplosion", "Metal Explosion", "metal_explosion", rain(18, count=5, radius=6, spread=16, interval=0.18, cd=9)),
        ("HexSlow", "Hex of Sloth", "hex_slow", bolt(16, windup=0.9, cd=7, Status=st("Slowed", 2.5))),
        ("CrystalRain", "Crystal Rain", "crystal_rain", rain(34, count=8, radius=6, spread=26, interval=0.3, windup=1.4, cd=14)),
        ("HexAvarice", "Hex of Avarice", "hex_avarice", bolt(14, count=3, spread=24, windup=1.0, cd=10, Status=st("Silenced", 1.5))),
        ("SoulControl", "Soul Control", "soul_control", line(16, length=55, width=7, cd=13, Pull=kb(14, 0.35), Lifesteal=1.0, Status=st("Slowed", 2))),
    ],
    tiers=[(0.6, ["MetalExplosion", "HexSlow", "CrystalRain"]), (0, ["HexAvarice", "SoulControl"])],
    transition=("crystal_eruption_rise", 2.0),
)
B["atlach_nacha"] = dict(
    blurb="The spider-god that spins the bridge between worlds; no title on any sheet.",
    hp=3500, speed=4.5, height=15, color=(70, 50, 90), basic=melee(26, 14, 120, windup=1.0),
    abilities=[
        ("RockThrow", "Rock Throw", "rock_throw", bolt(32, speed=48, radius=2.6, windup=1.3, cd=9, Status=st("Stunned", 1.0))),
        ("BlindingWeb", "Blinding Web", "blinding_web", line(14, length=50, width=10, cd=11, Status=st("Rooted", 1.4))),
        ("ExplosiveSpiders", "Explosive Spiders", "explosive_spiders", summon("jorogumo", count=2, max_alive=4, cd=18)),
        ("CocoonTrap", "Cocoon Trap", "cocoon_trap", rain(22, count=5, radius=6, spread=30, interval=0.35, cd=14, Status=st("Rooted", 1.2))),
    ],
    tiers=[(0.6, ["RockThrow"]), (0, ["BlindingWeb", "ExplosiveSpiders", "CocoonTrap"])],
    transition=("transition", 2.0),
)
B["theokoles"] = dict(
    blurb="The Unconquered Giant of the arena sands, blind in one eye and never once beaten.",
    hp=4600, speed=4.6, height=17, color=(170, 110, 80), basic=melee(28, 14, 110),
    abilities=[
        ("Combo", "Combo", "combo", melee(36, 15, 140, windup=1.1, cd=7, Knockback=kb(6))),
        ("MagmaSlam", "Magma Slam", "magma_slam", line(34, length=55, width=9, cd=10, Dot=burn(5))),
        ("Cleave", "Cleave", "cleave", melee(40, 16, 180, windup=1.2, cd=9, Knockback=kb(10))),
        ("MurderousStrikes", "Murderous Strikes", "murderous_strikes", dash(26, length=36, width=10, speed=24, windup=1.0, cd=14, min_range=0)),
        ("Shatter", "Shatter", "shatter", melee(38, 40, 60, windup=1.3, cd=12)),
        ("Rampage", "Rampage", "rampage", dash(34, length=50, width=9, speed=50, cd=12, Knockback=kb(9))),
    ],
    tiers=[(0.5, ["Combo", "MagmaSlam", "Cleave"]), (0, ["MurderousStrikes", "Shatter", "Rampage"])],
    transition=("transition", 3.2),
)
B["pluto"] = dict(
    blurb="Hades's Roman face: the Lord of the Underworld, ferryman of every soul in Asphodel.",
    hp=3600, speed=6.3, height=17, color=(60, 40, 90), basic=melee(24, 13, 100),
    abilities=[
        ("Combo", "Combo", "combo", melee(32, 15, 120, windup=1.1, cd=7)),
        ("LostSouls", "Lost Souls", "lost_souls", summon("shade", count=3, max_alive=5, cd=16)),
        ("JudgmentOfHades", "Judgment of Hades", "judgment_of_hades", rain(26, count=10, radius=6, spread=18, interval=0.22, windup=1.4, cd=15)),
        ("RiverStyx", "River Styx", "river_styx", line(22, length=70, width=12, cd=12, Status=st("Slowed", 3))),
        ("SoulHarvest", "Soul Harvest", "soul_harvest", slam(20, radius=22, windup=1.4, cd=16, Lifesteal=1.5)),
        ("UnderworldGate", "Underworld Gate", "underworld_gate", summon("lemure", count=2, max_alive=4, cd=20)),
    ],
    tiers=[(0.5, ["Combo", "LostSouls", "JudgmentOfHades"]), (0, ["RiverStyx", "SoulHarvest", "UnderworldGate"])],
    transition=("transition", 4.0),
)
B["king_midas"] = dict(
    blurb="The Gilded King, starving on a throne of gold; all he touches he keeps.",
    hp=5000, speed=4.6, height=16, color=(240, 196, 92), basic=melee(28, 13, 100),
    abilities=[
        ("GoldenWave", "Golden Wave", "golden_wave", line(35, length=60, width=10, windup=1.4, cd=10, Knockback=kb(8), Dot=burn(4))),
        ("GoldenTouch", "Golden Touch", "golden_touch", slam(20, radius=16, windup=2.2, cd=16, Status=st("Stunned", 2.5))),
        ("StatueImplosion", "Statue Implosion", "statue_implosion", rain(40, count=6, radius=8, spread=20, interval=0.4, windup=1.6, cd=16)),
    ],
    tiers=[(0.5, ["GoldenWave", "GoldenTouch"]), (0, ["StatueImplosion"])],
    transition=("gold_eruption", 2.0),
)
B["icarus"] = dict(
    blurb="Daedalos's son, who flew too high and came back down as something else.",
    hp=3500, speed=6.0, height=15, color=(250, 220, 160), basic=melee(24, 14, 110, cd=1.8),
    abilities=[
        ("Razor", "Razor", "razor", bolt(22, count=5, spread=40, speed=70, windup=0.8, cd=7)),
        ("Dive", "Dive", "dive_land", leap(40, radius=11, windup=1.4, cd=12, Knockback=kb(10))),
        ("Storm", "Storm", "storm", rain(28, count=10, radius=6, spread=34, interval=0.3, windup=1.2, cd=14)),
        ("Static", "Static", "static", slam(18, radius=13, windup=0.9, cd=10, Status=st("Stunned", 0.6))),
    ],
    tiers=[(0.5, ["Razor", "Dive"]), (0, ["Storm", "Static"])],
    transition=("transition", 4.0),
)
B["wendigo"] = dict(
    blurb="The Starving Frost: a hunger that walks on antlers, and smells blood across the glacier.",
    hp=4500, speed=5.4, height=16, color=(200, 220, 235), basic=melee(28, 12, 90, cd=1.8),
    abilities=[
        ("Taunt", "Taunt", "taunt", slam(8, radius=26, windup=1.0, cd=12, Pull=kb(16, 0.4), Status=st("Slowed", 3))),
        ("Dash", "Dash", "dash", dash(30, length=46, width=7, speed=70, windup=0.9, cd=9, Dot=poison(4, 5))),
        ("Rend", "Rend", "rend", melee(35, 15, 160, windup=1.0, cd=8, Dot=poison(5, 6))),
        ("Howl", "Howl", "howl", rings(10, n=3, first=10, step=10, windup=1.0, cd=16, Status=st("Slowed", 4))),
        ("Regen", "Regen", "regen", buff(windup=1.0, cd=22, SelfHeal=0.05)),
    ],
    tiers=[(0.5, ["Taunt", "Dash", "Rend", "Howl", "Regen"]), (0, [])],
    transition=("howl", 1.8),
    enrage=True,  # Myth: no tiers; below 50% he hunts you (faster, more often)
)
B["zodd"] = dict(
    blurb="Nosferatu Zodd, the Immortal: three hundred years of battlefields and not one he lost.",
    hp=3600, speed=5.0, height=18, color=(110, 70, 60), basic=melee(28, 14, 110),
    abilities=[
        ("Combo", "Combo", "combo", melee(38, 15, 130, windup=1.0, cd=6, Knockback=kb(7))),
        ("Pierce", "Pierce", "pierce", dash(42, length=40, width=6, speed=75, windup=0.9, cd=9, StopOnHit=True, Knockback=kb(8))),
        ("Slash", "Slash", "slash", bolt(26, count=5, spread=60, speed=50, radius=2.2, windup=1.1, cd=10)),
        ("Taunt", "Taunt", "taunt", rings(12, n=3, first=12, step=12, windup=1.0, cd=16, Status=st("Slowed", 4))),
    ],
    tiers=[(0.5, ["Combo", "Pierce"]), (0, ["Slash", "Taunt"])],
    transition=("transition", 3.3),
)
B["aphrodite"] = dict(
    blurb="Lady of Beauty: love as a weapon, petals that cut and a gaze you cannot look away from.",
    hp=3500, speed=5.5, height=16, color=(255, 160, 200), basic=melee(22, 13, 90),
    abilities=[
        ("SeductiveGaze", "Seductive Gaze", "seductive_gaze", melee(12, 34, 70, windup=1.6, cd=14, Status=st("Charmed", 1.6))),
        ("LoveBlasts", "Love Blasts", "love_blasts", rings(24, n=4, first=10, step=10, windup=1.2, cd=12, Knockback=kb(8))),
        ("Chlorokinesis", "Chlorokinesis", "chlorokinesis", line(22, length=60, width=10, cd=11, Status=st("Rooted", 1.3))),
        ("RealityWarp", "Reality Warp", "reality_warp", leap(30, radius=12, windup=1.5, cd=14, min_range=0, Knockback=kb(8))),
        ("MirrorImage", "Mirror Image", "mirror_image", bolt(20, count=6, spread=70, speed=50, windup=1.0, cd=11)),
    ],
    tiers=[(0.5, ["SeductiveGaze", "LoveBlasts", "Chlorokinesis"]), (0, ["RealityWarp", "MirrorImage"])],
    transition=("transition", 4.0),
)
B["naamah"] = dict(
    blurb="Mother of All Demons, queen of the night veil, whose kiss drinks you dry.",
    hp=3500, speed=5.0, height=16, color=(150, 30, 70), basic=melee(24, 13, 110, cd=1.8),
    abilities=[
        ("Combo", "Combo", "combo", melee(34, 14, 140, windup=1.0, cd=6)),
        ("Shadowstep", "Shadowstep", "shadowstep", leap(30, radius=9, windup=1.0, cd=10, min_range=8)),
        ("NightVeil", "Night Veil", "night_veil", rain(16, count=5, radius=9, spread=26, interval=0.2, windup=1.2, cd=15, Status=st("Slowed", 2.5))),
        ("BloodKiss", "Blood Kiss", "blood_kiss", bolt(26, speed=45, radius=2.4, windup=1.2, cd=13, Lifesteal=2.0, Status=st("Charmed", 1.2))),
    ],
    tiers=[(0.5, ["Combo", "Shadowstep"]), (0, ["NightVeil", "BloodKiss"])],
    transition=("transition", 3.2),
)
B["moloch"] = dict(
    blurb="The Infernal Furnace: a brass god with a fire in its belly, fed on offerings for a thousand years.",
    hp=4000, speed=4.3, height=20, color=(255, 110, 40), basic=melee(32, 16, 120, windup=1.1),
    abilities=[
        ("InfernalSlam", "Infernal Slam", "infernal_slam", rain(36, count=4, radius=8, spread=8, interval=0.25, windup=1.4, cd=10, Dot=burn(6))),
        ("FlamePrison", "Flame Prison", "flame_prison", rings(28, n=2, first=18, step=10, width=5, delay=0.6, windup=1.6, cd=15, Dot=burn(5))),
        ("MeteorRain", "Meteor Rain", "meteor_rain", rain(42, count=12, radius=8, spread=40, interval=0.3, windup=1.6, cd=16, Dot=burn(6))),
        ("LavaGeysers", "Lava Geysers", "lava_geysers", line(30, length=60, width=10, cd=11, Dot=burn(5))),
    ],
    tiers=[(0.5, ["InfernalSlam", "FlamePrison", "LavaGeysers"]), (0, ["MeteorRain"])],
    transition=("transition", 3.0),
)
B["andras"] = dict(
    blurb="Infernal Executioner, raven-headed on a black wolf, who sows discord with his blade.",
    hp=3800, speed=5.4, height=16, color=(60, 60, 70), basic=melee(26, 13, 110),
    abilities=[
        ("Combo", "Combo", "combo", melee(36, 14, 130, windup=1.0, cd=6)),
        ("ExecutionersCleave", "Executioner's Cleave", "executioners_cleave", line(54, length=30, width=10, windup=1.5, cd=12)),
        ("Decapitation", "Decapitation", "decapitation", leap(60, radius=8, windup=2.0, cd=18, min_range=0)),
        ("CrossSlash", "Cross Slash", "cross_slash", dash(34, length=30, width=12, speed=55, windup=1.0, cd=10, min_range=6)),
    ],
    tiers=[(0.5, ["Combo", "ExecutionersCleave"]), (0, ["Decapitation", "CrossSlash"])],
    transition=("transition", 3.7),
)
B["orias"] = dict(
    blurb="Hell's Electorate, the star-reader on a serpent-tailed horse: he has seen how this fight ends.",
    hp=3500, speed=5.2, height=17, color=(90, 120, 200), basic=melee(22, 14, 100),
    abilities=[
        ("Serpent", "Serpent Staff", "serpent", bolt(18, count=3, spread=30, windup=0.8, cd=7, Dot=poison(6, 5))),
        ("Starfall", "Starfall", "starfall", rain(38, count=8, radius=7, spread=30, interval=0.35, windup=1.4, cd=13, Dot=burn(4))),
        ("Blood", "Blood Sacrifice", "blood", slam(40, radius=18, windup=1.5, cd=16, Lifesteal=1.0)),
        ("Necro", "Necromancy", "necro", summon("skeletal_hoplite", count=3, max_alive=5, cd=20)),
        ("Predict", "Prediction", "predict", buff(cd=22, Haste=dict(Mult=1.3, Duration=8), SelfHeal=0.03)),
    ],
    tiers=[(0.5, ["Serpent", "Starfall", "Blood"]), (0, ["Necro", "Predict"])],
    transition=("transition", 4.0),
)
B["vassago"] = dict(
    blurb="Lesser Key of Solomon: the prince who finds what is lost and foretells what is coming.",
    hp=3500, speed=5.0, height=16, color=(120, 80, 160), basic=melee(22, 13, 100),
    abilities=[
        ("Blink", "Blink", "blink", leap(32, radius=8, windup=0.8, cd=9, min_range=8)),
        ("Vision", "Vision of Tomorrow", "vision", line(50, length=80, width=8, windup=1.6, cd=12)),
        ("Knowledge", "Forbidden Knowledge", "knowledge", bolt(12, count=3, spread=40, windup=0.9, cd=12, Status=st("Silenced", 2))),
        ("Mirror", "Mirror", "mirror", bolt(30, count=4, spread=50, speed=48, radius=2.2, windup=1.1, cd=11)),
        ("Mirage", "Mirage", "mirage", rain(45, count=5, radius=7, spread=28, interval=0.1, windup=1.8, cd=15)),
    ],
    tiers=[(0.5, ["Blink", "Vision", "Knowledge"]), (0, ["Mirror", "Mirage"])],
    transition=("transition", 4.0),
)
B["titivilus"] = dict(
    blurb="The Infernal Scribe, collector of every word mumbled or skipped, and keeper of the damning ledgers.",
    hp=3500, speed=5.0, height=14, color=(150, 120, 80), basic=melee(22, 12, 100),
    abilities=[
        ("Combo", "Combo", "combo", melee(32, 13, 130, windup=1.0, cd=6)),
        ("LivingManuscripts", "Living Manuscripts", "living_manuscripts", bolt(18, count=4, spread=50, windup=1.0, cd=9)),
        ("SilencingQuill", "Silencing Quill", "silencing_quill", bolt(20, count=3, spread=24, speed=70, windup=0.8, cd=10, Status=st("Silenced", 2.5))),
        ("CorruptedScroll", "Corrupted Scroll", "corrupted_scroll", rain(34, count=6, radius=7, spread=18, interval=0.2, windup=1.4, cd=13)),
    ],
    tiers=[(0.5, ["Combo", "LivingManuscripts"]), (0, ["SilencingQuill", "CorruptedScroll"])],
    transition=("transition", 3.3),
)
B["belphegor"] = dict(
    blurb="Prince of Sloth, who rarely wakes; when he does, the whole march grows heavy-lidded.",
    hp=8000, speed=4.6, height=18, color=(120, 170, 90), basic=melee(30, 14, 110, windup=1.1),
    abilities=[
        ("Exhaustion", "Exhaustion", "drain", line(24, length=60, width=7, cd=11, Status=st("Slowed", 3), Lifesteal=0.5)),
        ("LazyCurse", "Lazy Curse", "curse", bolt(14, count=3, spread=36, windup=1.0, cd=12, Status=st("Slowed", 4))),
        ("SleepCloud", "Sleep Cloud", "sleep", rain(14, count=4, radius=10, spread=22, interval=0.3, windup=1.5, cd=15, Status=st("Stunned", 1.5))),
        ("NightmarePortals", "Nightmare Portals", "portals", summon("shade", count=3, max_alive=6, cd=18)),
        ("SlothSlam", "Slothful Slam", "slam", slam(40, radius=16, windup=1.3, cd=9, Knockback=kb(8))),
    ],
    tiers=[(0.7, ["Exhaustion", "LazyCurse", "SlothSlam"]), (0.4, ["SleepCloud", "NightmarePortals"]), (0, [])],
    transition=("transition_rise", 3.0),
)
B["cain"] = dict(
    blurb="Father of Murder, the first killer, marked so none may kill him in turn.",
    hp=3500, speed=4.6, height=16, color=(140, 50, 40), basic=melee(28, 13, 110),
    abilities=[
        ("Combo", "Combo", "combo", melee(38, 14, 130, windup=1.0, cd=6, Knockback=kb(6))),
        ("Spin", "Spin to Win", "spin", slam(30, radius=14, windup=1.0, cd=9, Knockback=kb(10))),
        ("LeapSlam", "Leap Slam", "leap_slam", leap(44, radius=12, windup=1.3, cd=11)),
        ("GapClose", "Gap Close", "gap_close", leap(28, radius=8, windup=0.9, cd=9, min_range=10)),
        ("Fratricide", "Fratricide", "attack", melee(60, 15, 90, windup=1.6, cd=14, Knockback=kb(12))),
    ],
    tiers=[(0.5, ["Combo", "Spin"]), (0, ["LeapSlam", "GapClose", "Fratricide"])],
    transition=("transition", 3.3),
)
B["chemoth"] = dict(
    blurb="Chemosh, the Blood Priest, who reads omens in what he spills.",
    hp=3500, speed=4.4, height=15, color=(170, 30, 50), basic=melee(20, 12, 100),
    abilities=[
        ("Combo", "Shadow Bolt Combo", "combo", bolt(22, count=3, spread=16, windup=0.9, cd=6)),
        ("BloodHail", "Blood Hail", "blood_offering", rain(26, count=8, radius=6, spread=24, interval=0.3, windup=1.3, cd=12)),
        ("CurseTotem", "Curse Totem", "curse_totem", summon("lemure", count=2, max_alive=4, cd=20)),
        ("CorruptionField", "Corruption Field", "corruption_field", rain(16, count=4, radius=10, spread=20, interval=0.25, windup=1.4, cd=15, Dot=poison(6, 4), Status=st("Slowed", 2.5))),
        ("ShadowBarrage", "Shadow Barrage", "shadow_barrage", bolt(22, count=5, spread=60, windup=1.0, cd=10)),
    ],
    tiers=[(0.5, ["Combo", "BloodHail"]), (0, ["CurseTotem", "CorruptionField", "ShadowBarrage"])],
    transition=("transition", 3.0),
)
B["beelzebub"] = dict(
    blurb="Lord of the Flies, a buzzing gluttony that eats its own young to stay alive.",
    hp=8000, speed=5.0, height=18, color=(110, 130, 40), basic=melee(28, 13, 110),
    abilities=[
        ("Barrage", "Poison Barrage", "barrage", bolt(20, count=5, spread=50, windup=1.0, cd=8, Dot=poison(6, 5))),
        ("Swarm", "Fly Cloud", "swarm", line(18, length=55, width=14, cd=11, Status=st("Slowed", 3))),
        ("Spawn", "Spawn Flies", "spawn", summon("keres", count=2, max_alive=5, cd=14)),
        ("Consume", "Consume", "consume", buff(windup=1.2, cd=18, SelfHeal=0.06)),
        ("Call", "Call of Flies", "call", rings(24, n=4, first=30, step=-6, width=6, delay=0.3, windup=1.6, cd=18, Lifesteal=0.5)),
    ],
    tiers=[(0.5, ["Barrage", "Swarm"]), (0, ["Spawn", "Consume", "Call"])],
    transition=("transition_rise", 3.0),
)
B["asmodeus"] = dict(
    blurb="Demon of Impurity: three heads, a serpent's tail and a whip of hellfire.",
    hp=8000, speed=5.4, height=22, color=(200, 60, 40), basic=melee(32, 16, 120, windup=1.0),
    abilities=[
        ("FireBreath", "Fire Breath", "breath", melee(38, 34, 70, windup=1.4, cd=10, Dot=burn(6))),
        ("Ergokinesis", "Ergokinesis", "ergo", rain(34, count=5, radius=8, spread=20, interval=0.35, windup=1.4, cd=12)),
        ("ThrowLightning", "Throw Lightning", "bolt", rain(40, count=3, radius=9, spread=10, interval=0.15, windup=1.2, cd=10)),
        ("HellfireLash", "Hellfire Lash", "lash", line(44, length=46, width=8, windup=1.2, cd=9, Dot=burn(6))),
        ("DesireIncarnate", "Desire Incarnate", "desire", summon("erinyes", count=2, max_alive=4, cd=20)),
        ("Slam", "Slam", "slam", slam(46, radius=16, windup=1.3, cd=9, Knockback=kb(9))),
    ],
    tiers=[(0.7, ["FireBreath", "Ergokinesis", "Slam"]), (0.4, ["ThrowLightning"]), (0, ["HellfireLash", "DesireIncarnate"])],
    transition=("transition_rise", 3.5),
)
B["lucifer"] = dict(
    blurb="The Morning Star, first and brightest of the fallen, on the Throne of Sin.",
    hp=8000, speed=5.4, height=20, color=(255, 230, 170), basic=melee(32, 15, 120),
    abilities=[
        ("Pyrokinesis", "Pyrokinesis", "pyrokinesis", rain(44, count=3, radius=10, spread=12, interval=0.3, windup=1.4, cd=10, Dot=burn(8))),
        ("HeavenlySpear", "Heavenly Spear", "heavenly_spear", line(50, length=70, width=8, windup=1.5, cd=11, Status=st("Stunned", 1.0))),
        ("Chronokinesis", "Chronokinesis", "chronokinesis", buff(cd=24, Haste=dict(Mult=1.25, Duration=10))),
        ("Omnipresence", "Omnipresence", "omnipresence", bolt(26, count=8, spread=140, speed=50, radius=2.2, windup=1.2, cd=12, Dot=burn(5))),
        ("Necromancy", "Necromancy", "necromancy", summon("shade", count=4, max_alive=6, cd=18)),
        ("MorningStar", "Morning Star", "pyrokinesis", rings(40, n=5, first=10, step=10, windup=1.4, cd=16)),
    ],
    tiers=[(0.7, ["Pyrokinesis", "HeavenlySpear"]), (0.4, ["Chronokinesis", "Omnipresence"]), (0, ["Necromancy", "MorningStar"])],
    transition=("transition_rise", 4.0),
)
B["dis"] = dict(
    blurb="The Shell of Satan, a walking city of iron towers and burning windows.",
    hp=4000, speed=3.6, height=22, color=(130, 100, 90), basic=melee(34, 16, 120, windup=1.2),
    abilities=[
        ("FortressSlam", "Fortress Slam", "fortress_slam", rings(36, n=4, first=10, step=8, windup=1.3, cd=10)),
        ("Earthquake", "Earthquake", "earthquake", line(40, length=60, width=10, windup=1.5, cd=12, Status=st("Stunned", 0.8))),
        ("TowerSlam", "Tower Slam", "attack", slam(44, radius=16, windup=1.5, cd=9, Knockback=kb(10))),
    ],
    tiers=[(0.5, ["TowerSlam"]), (0, ["FortressSlam", "Earthquake"])],
    transition=("transition", 2.8),
)
B["belial"] = dict(
    blurb="Satan's Predecessor, the worthless one, prince of lies who wore the crown first.",
    hp=3500, speed=4.6, height=17, color=(80, 160, 120), basic=melee(26, 13, 110),
    abilities=[
        ("Combo", "Combo", "combo", melee(36, 14, 130, windup=1.0, cd=6, Knockback=kb(6))),
        ("Deception", "Deception Strike", "deception_strike", leap(34, radius=8, windup=0.9, cd=10, min_range=6)),
        ("Rift", "Shadow Rift", "shadow_rift", bolt(20, count=5, spread=70, windup=1.0, cd=9)),
        ("MindBreak", "Mind Break", "mind_break", melee(24, 30, 70, windup=1.3, cd=12, Status=st("Stunned", 1.2))),
        ("MirrorArmy", "Mirror Army", "mirror_army", summon("skeletal_hoplite", count=3, max_alive=5, cd=18)),
    ],
    tiers=[(0.65, ["Combo", "Deception", "Rift"]), (0, ["MindBreak", "MirrorArmy"])],
    transition=("transition", 3.2),
)
B["baal"] = dict(
    blurb="The Storm Tyrant, a god of thunder fallen in with Hell, mace crackling with captive lightning.",
    hp=3500, speed=5.6, height=17, color=(120, 180, 255), basic=melee(30, 14, 110, windup=1.1),
    abilities=[
        ("TempestAura", "Tempest Aura", "tempest_aura", slam(26, radius=15, windup=1.0, cd=9, Status=st("Slowed", 2))),
        ("ChainLightning", "Chain Lightning", "chain_lightning", bolt(28, count=3, spread=30, speed=80, windup=0.9, cd=8)),
        ("Skyfall", "Skyfall", "skyfall", leap(50, radius=14, windup=1.6, cd=13, Knockback=kb(10))),
        ("StormWall", "Storm Wall", "storm_wall", rings(30, n=3, first=12, step=12, width=7, delay=0.7, windup=1.4, cd=14)),
    ],
    tiers=[(0.5, ["TempestAura"]), (0, ["ChainLightning", "Skyfall", "StormWall"])],
    transition=("transition", 3.3),
)
B["astaroth"] = dict(
    blurb="Grand Duke of Hell, treasurer of forbidden learning, who answers every question truly and cruelly.",
    hp=3800, speed=5.75, height=18, color=(140, 90, 200), basic=melee(24, 14, 100),
    abilities=[
        ("ArcaneBlast", "Arcane Blast", "arcane_blast", bolt(28, count=3, spread=20, windup=1.0, cd=7)),
        ("HexOfWeakness", "Hex of Weakness", "hex_of_weakness", bolt(12, speed=60, windup=0.9, cd=12, Status=st("Slowed", 4), Dot=poison(6, 5))),
        ("KnowledgeDrain", "Knowledge Drain", "knowledge_drain", line(20, length=70, width=7, windup=1.2, cd=12, Lifesteal=1.0, Status=st("Silenced", 2))),
        ("InfernalSigils", "Infernal Sigils", "infernal_sigils", rain(40, count=6, radius=9, spread=28, interval=0.4, windup=1.5, cd=14)),
        ("DemonicPortal", "Demonic Portal", "demonic_portal", bolt(22, count=7, spread=110, windup=1.2, cd=12)),
    ],
    tiers=[(0.5, ["ArcaneBlast", "HexOfWeakness", "KnowledgeDrain"]), (0, ["InfernalSigils", "DemonicPortal"])],
    transition=("transition", 2.4),
)
B["leviathan"] = dict(
    blurb="King of the Sea: the coiled serpent under Pandemonium's lake of brimstone.",
    hp=9000, speed=3.0, height=30, color=(40, 90, 130), basic=melee(36, 22, 100, windup=1.3),
    abilities=[
        ("WaterBolt", "Water Bolt", "water_bolt", bolt(30, count=3, spread=30, speed=50, radius=2.6, windup=1.1, cd=7)),
        ("Sweep", "Lightning Sweep", "sweep", rain(34, count=12, radius=7, spread=40, interval=0.2, windup=1.5, cd=14)),
        ("Geyser", "Geyser", "geyser", rain(30, count=4, radius=9, spread=14, interval=0.3, windup=1.3, cd=10, Knockback=kb(8))),
        ("Breath", "Freezing Breath", "breath", melee(30, 44, 60, windup=1.6, cd=13, Status=st("Frozen", 1.5))),
        ("Gaze", "Abyssal Gaze", "gaze", line(40, length=90, width=10, windup=1.8, cd=14, Status=st("Silenced", 2.5))),
    ],
    tiers=[(0.7, ["WaterBolt", "Sweep", "Geyser"]), (0.4, ["Breath"]), (0, ["Gaze"])],
    transition=("transition_rise", 4.0),
)
B["satan"] = dict(
    blurb="The Devil himself, the adversary at the bottom of everything, eclipse-crowned.",
    hp=9000, speed=5.4, height=22, color=(200, 30, 30), basic=melee(36, 16, 120),
    abilities=[
        ("AttackDash", "Infernal Charge", "attack_dash", dash(40, length=44, width=9, speed=70, windup=1.0, cd=9, Knockback=kb(9))),
        ("AttackSlam", "Throne-Breaker", "attack_slam", slam(48, radius=16, windup=1.3, cd=9, Knockback=kb(10))),
        ("AttackThrow", "Trident Throw", "attack_throw", bolt(40, speed=75, radius=2.4, windup=1.1, cd=8)),
        ("AstralProjection", "Astral Projection", "astral_projection", rings(44, n=5, first=12, step=11, windup=1.6, cd=16, Status=st("Stunned", 0.6))),
        ("WeatherManipulation", "Weather Manipulation", "weather_manipulation", rain(36, count=12, radius=7, spread=40, interval=0.25, windup=1.4, cd=14)),
        ("HolyWhiteLight", "Holy White Light", "holy_white_light", line(60, length=100, width=10, windup=2.0, cd=15)),
        ("Hellstorm", "Hellstorm", "hellstorm", rain(42, count=14, radius=8, spread=48, interval=0.22, windup=1.6, cd=16, Dot=burn(8))),
    ],
    tiers=[(0.7, ["AttackDash", "AttackSlam", "AttackThrow"]), (0.4, ["AstralProjection", "WeatherManipulation"]), (0, ["HolyWhiteLight", "Hellstorm"])],
    transition=("transition_rise", 4.0),
)
# Mammon has no toon rig in Myth (assets/models/bosses/mammon is a textured, non-toon model the converter can't bake):
# he wears Plutus's crystal-and-gold body, gilded and larger, with his own Treasurer-of-Hell kit on Plutus's clips.
MAMMON = dict(
    blurb="Treasurer of Hell, Greed's lord, bent over a hoard that outweighs kingdoms.",
    hp=8000, speed=5.85, height=22, color=(240, 196, 92), basic=melee(34, 15, 120, windup=1.0),
    abilities=[
        ("BlackTithe", "Black Tithe", "hex_slow", rain(20, count=5, radius=8, spread=22, interval=0.25, windup=1.3, cd=10, Status=st("Slowed", 4))),
        ("GildedPyre", "Gilded Pyre", "crystal_rain", rings(40, n=4, first=10, step=10, windup=1.4, cd=12, Dot=burn(8))),
        ("MidasLure", "Midas Lure", "soul_control", line(18, length=60, width=8, cd=12, Pull=kb(16, 0.4), Status=st("Rooted", 1.5))),
        ("MidasTouch", "Midas Touch", "hex_avarice", line(36, length=70, width=6, windup=1.5, cd=14, Status=st("Stunned", 2.0))),
        ("AlchemistsGamble", "Alchemist's Gamble", "metal_explosion", rain(50, count=3, radius=10, spread=14, interval=0.5, windup=1.4, cd=13, Dot=poison(10, 4))),
    ],
    tiers=[(0.8, ["BlackTithe", "GildedPyre"]), (0.25, ["MidasLure", "MidasTouch", "AlchemistsGamble"]), (0, [])],
    transition=("crystal_eruption_rise", 3.0),
    base="plutus",
    tint=(255, 205, 90),
)

ORDER = ["plutus", "atlach_nacha", "theokoles", "pluto", "king_midas", "icarus", "king_midas", "wendigo", "zodd",
         "aphrodite", "naamah", "moloch", "andras", "orias", "vassago", "titivilus", "belphegor", "cain", "chemoth",
         "beelzebub", "asmodeus", "lucifer", "dis", "belial", "baal", "astaroth", "leviathan", "satan"]
ORDER = list(dict.fromkeys(ORDER))


# ---------------------------------------------------------------- Myth clip data
def myth_meta(mid):
    return json.load(open(os.path.join(MOB_DIR, mid, mid + ".json"), encoding="utf-8"))


def clip_info(meta, clip):
    c = meta["report"]["clips"].get(clip)
    if c is None:
        raise KeyError(clip)
    imp = c.get("impact", min(max(c["len"] * EXTRA_IMPACT, 0.35), EXTRA_IMPACT_MAX))
    return float(c["len"]), float(imp)


def clips_needed(spec):
    out = [a[2] for a in spec["abilities"] if a[2] != "attack"]
    out.append(spec["transition"][0])
    return list(dict.fromkeys(out))


# ---------------------------------------------------------------- Lua
def lua(v, ind):
    pad = "\t" * ind
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        f = float(v)
        return str(int(f)) if f == int(f) else f"{round(f, 3):g}"
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, tuple):
        return f"Color3.fromRGB({v[0]}, {v[1]}, {v[2]})"
    if isinstance(v, list):
        if all(not isinstance(x, (dict, list)) for x in v):
            return "{ " + ", ".join(lua(x, ind) for x in v) + " }"
        return "{\n" + "".join(f"{pad}\t{lua(x, ind + 1)},\n" for x in v) + pad + "}"
    if isinstance(v, dict):
        if all(not isinstance(x, (dict, list)) for x in v.values()) and len(v) <= 4:
            return "{ " + ", ".join(f"{k} = {lua(x, ind)}" for k, x in v.items()) + " }"
        return "{\n" + "".join(f"{pad}\t{k} = {lua(x, ind + 1)},\n" for k, x in v.items()) + pad + "}"
    raise TypeError(v)


ATTACK_KEYS = ["Name", "Kind", "Clip", "MinRange", "MaxRange", "NeedsSight", "Range", "Angle", "Radius", "Speed",
               "Length", "Width", "Count", "Spread", "Interval", "Rings", "MobId", "MaxAlive", "Windup", "Impact",
               "Damage", "Cooldown", "Recover", "StopOnHit", "Knockback", "Pull", "Status", "Dot", "Lifesteal",
               "SelfHeal", "Haste"]


def build(mid, spec, roster):
    body_id = spec.get("base", mid)
    meta = myth_meta(body_id)
    kit_h = float(meta["report"]["height"]) * SCALE
    kit_w = float(meta["report"]["width"]) * SCALE
    body_scale = spec["height"] / kit_h
    radius = max(min(kit_w * body_scale * 0.32, spec["height"] * 0.3), 3.0)
    name, title = roster
    attacks = {}
    basic = dict(spec["basic"])
    # the kit's Impact (mob_to_roblox: the attack clip's Myth impact, else 0.5)
    clips = meta["report"]["clips"]
    src = "attack" if "attack" in clips else next(c for c in ("staff_smack", "lunge_bite", "punch", "bite", "combo") if c in clips)
    basic["Impact"] = float(clips[src].get("impact", 0.5))
    attacks["Basic"] = basic
    for key, aname, clip, attack in spec["abilities"]:
        a = dict(attack)
        a["Name"] = aname
        if clip == "attack":
            a["Impact"] = basic["Impact"]
        else:
            a["Clip"] = pascal(clip)
            a["Impact"] = clip_info(meta, clip)[1]
        a["Impact"] = round(min(a["Impact"], a["Windup"] + 0.6), 3)
        attacks[key] = a
    for a in attacks.values():
        for k in list(a):
            if k not in ATTACK_KEYS:
                raise KeyError(f"{mid}: unknown attack field {k}")
    tclip, tsec = spec["transition"]
    tlen = clip_info(meta, tclip)[0]
    phases = []
    unlocked = []
    for i, (until, keys) in enumerate(spec["tiers"]):
        unlocked = unlocked + keys
        ph = {"Until": until, "Attacks": unlocked + ["Basic"]}
        if i > 0:
            ph["CooldownMult"] = round(0.85 ** i, 3)
            ph["WindupMult"] = round(0.94 ** i, 3)
            ph["SpeedMult"] = round(1 + 0.1 * i, 2)
            ph["Transition"] = {"Duration": round(min(max(tsec, 1.5), min(tlen, EXTRA_MAX) + 0.6, 4.0), 2), "Attack": pascal(tclip)}
        phases.append(ph)
    if spec.get("enrage"):
        phases[-1].pop("Transition", None)
        phases[-1]["Attacks"] = phases[0]["Attacks"]
        phases[-1]["CooldownMult"], phases[-1]["SpeedMult"] = 0.7, 1.3
    order = list(dict.fromkeys(sum((p["Attacks"] for p in phases), [])))
    order = [k for k in order if k != "Basic"] + ["Basic"]
    d = {
        "Name": name,
        "Title": title,
        "Role": "Boss",
        "Archetype": "Bruiser",
        "Boss": True,
        "BodyOf": "boss_" + body_id,
        "BodyScale": round(body_scale, 3),
        "Health": int(round(spec["hp"] * HP_SCALE / 25) * 25),
        "Speed": round(spec["speed"] * SPEED_SCALE, 2),
        "Radius": round(radius, 2),
        "Height": round(spec["height"], 2),
        "Aggro": 90,
        "Obols": [40, 60],
        "Color": spec["color"],
    }
    if spec.get("tint"):
        d["BodyTint"], d["BodyTintAmount"] = spec["tint"], 0.55
    d["AttackOrder"] = order
    d["Attacks"] = {k: {f: a[f] for f in ATTACK_KEYS if f in a} for k, a in attacks.items()}
    d["Phases"] = phases
    return d


def roster_names():
    import re
    src = open(os.path.join(REPO, "roblox", "src", "ReplicatedStorage", "Shared", "Online", "BossRoster.lua"),
               encoding="utf-8").read()
    out = {}
    for m in re.finditer(r'(boss_[a-z_]+) = entry\("(\w+)", "(\w+)", (\d+), "([^"]*)", "([^"]*)"', src):
        out[m.group(1)] = (m.group(5), m.group(6))
    return out


def main():
    if "--print-clips" in sys.argv:
        print(",".join(f"{m}:" + "+".join(clips_needed(B[m])) for m in ORDER))
        return
    names = roster_names()
    lines = [
        "-- Generated by roblox/tools/boss_defs_to_lua.py -- edit the tool, not this file.",
        "-- The Myth ARPG bosses (myth-arpg scripts/world/boss_defs.gd + bosses/<id>_def.gd) as Trials mob defs, ids",
        "-- boss_<mythId> (ONLINE.md \"Wave 5: One World, One Style\", boss stream). Placement: Shared/Online/BossRoster.lua.",
        "-- Bodies: StarterPlayerScripts/MobKits/Boss<MythId>.lua + packs vfx/Roblox/TrialsBosses<N>.glb (tools/mob_to_roblox.py",
        "-- --kit-prefix Boss), drawn at BodyScale. Each ability names its Myth clip (Clip; MobBody plays it) and lands on that",
        "-- clip's impact frame (Impact). Phases follow Myth's tiers: each adds that tier's abilities after an invulnerable",
        "-- transition (Myth's transition clip). Attack kinds Rain / Line / Leap / Buff and the Count, Pull, Dot, Lifesteal,",
        "-- SelfHeal, Haste fields are MobService's wave-5 primitives (see its header).",
        "-- Mammon has no toon rig in Myth: he wears Plutus's body, gilded and larger (VariantOf-free: his own full def).",
        "",
        "return {",
    ]
    all_specs = [(m, B[m]) for m in ORDER] + [("mammon", MAMMON)]
    for mid, spec in all_specs:
        bid = "boss_" + mid
        if bid not in names:
            raise KeyError(f"{bid} is not in BossRoster.lua")
        d = build(mid, spec, names[bid])
        lines.append(f"\t-- {d['Name']}" + (f", {d['Title']}" if d["Title"] else "") + f": {spec['blurb']}")
        lines.append(f"\t{bid} = {lua(d, 1)},")
    lines.append("}")
    open(OUT, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    print(f"-> {OUT} ({len(all_specs)} bosses)")


if __name__ == "__main__":
    main()
