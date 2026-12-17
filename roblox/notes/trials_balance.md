# Trials balance pass 1 (paper, 2026-11-25)

No playtests yet: these are paper numbers from the data files, meant to get the first real runs into a sane band.
Tune again from playtests (watch the run-end screen's Time, deaths per room, and which Aspects get picked).

## Assumptions

- Champion sustained single-target DPS from the kits (primary + secondary on cooldown): about 10-16 (Vex ~11,
  Bront ~14 with cleave, Thessa/Nyx ~20, Liora ~7). Used: **15**, x0.75 uptime (dodging telegraphs, walking),
  x1.25 vs packs (cleaves, pierce, AoE), +7% per Aspect held (about 0.6 Aspects per room).
- An AI ally (Normal) deals about 9 DPS at 0.6-0.7 uptime: roughly half a player.
- Champion health 185-280 (average ~215). Room overhead: ~15 s (reward, Aspect pick, door vote) + ~6 s per wave
  (spawn, approach); choice rooms ~25 s.
- Script: a Monte Carlo of the room layout using TrialService's wave rolling (`rollWave` / `planWaves`).

## Before / after

| Thing | Before | After | Why |
|---|---|---|---|
| Party size for mob scaling | every member = 1 | human 1, **bot 0.5** (`Config.Trials.BotScalingWeight`) | Solo + 2 bots scaled like 3 players (x2.2 mob health, +4 wave budget) while the bots add ~1.2 players of damage: adding allies made runs slower and harder. Also used for the wave budget and the 2-elite rule. |
| Mob health per room (`HealthScalePerRoom`) | 0.12 (room 8 x1.96) | **0.10** (x1.80) | Late rooms and the boss were the long tail. |
| Mob damage per room (`DamageScalePerRoom`) | 0.12 (room 8 x1.96) | **0.09** (x1.72) | Boss slam was 78 (36% of an average champion), its basic swing 55; attrition over 8 rooms with no in-room healing. |
| Heal on fight-room clear (`ClearHealFraction`, new) | 0 | **8%** of max health | The only sustain was Heal doors (30%), the fountain (50%) and lifesteal Aspects; solo runs bled out by room 6 on paper. 0 turns it off. |
| Wave budget base (`Realms` `WaveBudget.Base`) | 4 | **5** | With less scaling, rooms were short (room 1 ~45 s); one more fodder per wave keeps them ~1 min. |
| Elite health (`Mobs.Elite.HealthMult`) | x4 | **x3.5** | A solo elite golem in room 5 (896 HP, 1165 with Shielded's shield) took ~80-100 s. Now 735 HP, ~65 s (less with Aspects); still the room's centrepiece. |
| Hasted affix `CooldownMult` | 0.6 | **0.7** | With WindupMult 0.8 and Speed 1.35 it attacked ~2x as often as the base mob: the outlier affix. |
| Vampiric affix `DeathHealPct` / `Lifesteal` | 0.1 / 0.6 | **0.06 / 0.5** | Elite rooms bring 1-2 fodder waves; each nearby death healed 10%, so it often got back to full. |
| Golem Warden health | 1400 | **900** | Paper boss fight, solo + 2 Normal bots: ~250 s before -> **~110 s** after (target 60-120 s). Solo, no bots: ~200 s -> ~120 s. 4 players: ~140 s -> ~85 s. |
| Golem Warden Slam / Basic damage | 40 / 28 | **36 / 24** | Its 15-stud, 120-degree basic cone hits melee champions every ~3.7 s. |
| Sand Wraith / Anubite obols | 1-3 | **2-3** | First shop (room 3) arrived with ~40 obols: only a heal was affordable. Now ~50-55. |
| Shop prices (Common / Rare / Epic / Heal / MaxHealth / Reroll) | 60 / 95 / 140 / 40 / 75 / 50 | **55 / 90 / 135 / 35 / 70 / 40** | First shop can buy a Common Aspect or a heal; the room-7 shop (~170-250 obols over the run) buys 2 things. |

Run length on paper (fighting + overhead, no deaths): before ~11 min solo, ~14.5 min with 2 bots (bots made it
slower); after **~9.5 min** for every party shape. Real runs (retreats, revives, misses, reading Aspects) usually take
~1.4-1.6x paper, so **~13-16 min** expected for a full realm-1 clear. If playtests come in under 13 min, raise
`Waves.Early` to 3 or `WaveBudget.PerRoom` to 1.0 rather than mob health (more mobs feels better than spongier ones).

Time to kill (one player, 15 DPS x0.75 uptime, no Aspects), room 1 -> room 6, after:

| Mob | HP room 1 | TTK room 1 | HP room 6 | TTK room 6 |
|---|---|---|---|---|
| Sand Wraith | 40 | 3.5 s | 58 | 5.1 s |
| Anubite | 55 | 4.9 s | 80 | 7.1 s |
| Mummified Priest | 29 | 2.5 s | 42 | 3.7 s |
| Ammit | 48 (room 2+) | 4.3 s | 64 | 5.7 s |
| Serpopard | 55 (room 2+) | 4.9 s | 74 | 6.5 s |
| Golem | 196 (room 4+) | 17 s | 224 | 20 s |
| Elite Golem (room 5, x3.5) | 735 (+30% if Shielded) | 65 s solo / ~30 s with 2 bots | | |
| Golem Warden (room 8) | 1620 solo, 2592 with 2 bots | ~120 s / ~110 s | | |

Incoming damage, room 6 (x1.54 after, was x1.72): a fodder swing 21-25 (10-12% of an average champion), a lunge or
charge 34, a golem slam 52. With 3-4 melee mobs on you and ~40% of swings landing, ~16 DPS: about 13 s to go from full
to down if you stand still, which is the intended "move or die" pressure; telegraphs are 0.6-1.25 s.

## Aspects (Boons.lua)

Benchmark: Wrath of Ares, +8/12/17% all damage. Primary-slot damage is ~65-75% of a champion's output, secondary ~15-25%.

| Aspect | Before | After | Note |
|---|---|---|---|
| Zeus Chain Lightning | every 4th hit, 3 x 8/11/15 | **every 5th hit, 3 x 6/8/11** | Outlier: in packs it was +60-100% damage for fast hitters. Now ~+35-60% in packs, nothing single target. Still strong; Every-N procs favour fast hitters (Ostra's beam ticks, Thessa). |
| Ares Doom Strike | every 6th hit, 14/20/28 | **10/14/20** | Was +25-50% single target vs 8-damage basics (3x Wrath). |
| Ares Rupture | every 5th, 10/14/20 in 5 studs | **8/11/16** | Same reason, plus splash. |
| Demeter Reaping | heal 4/6/9 per kill | **3/5/7** | 15-25 kills per late room: up to ~200 healing a room at Epic, a must-pick for sustain. |
| Demeter Deep Roots | +15/25/38 max health | **+22/32/48** | Was strictly worse than Winter's Permafrost (same effect, smaller). |
| Winter Permafrost | +20/30/45 | **+18/27/40** | Now the smaller of the two; Demeter is the health god. |
| Zeus High Voltage | +18/27/38% secondary | **+22/32/45%** | Secondary is ~20% of output: it was worth ~4-8% total. Still situational (big for Vex, Korrin, Thessa). |
| Hermes Quickening | -6/9/13% all cooldowns | **-8/11/15%** | Weak next to the slot-specific ones. |
| Hermes Second Wind | 8/12/17 shield per dash | **12/18/25** | ~1 dash per 8-12 s: it blocked about one fodder swing. |
| Helios Blazing Step | 10/15/22 burst per dash | **14/20/28** | Same cadence problem; now matches Solar Flare. |
| Zeus Thunder Step | 2 x 12/17/24 per dash | **2 x 14/20/28** | As above. |
| Ostra Full Bloom | +60/100/150% bloom damage, 40% wider | **+40/65/100%** | Morning Bloom is her main damage; Epic was +150% of most of her output: a must-pick. |
| Vex Binding Stars | mark every 2nd hit, +4/7/11 | **+2/4/6** | Mark every 2nd hit is already ~+24%; Epic was +64%. |

Left alone, with notes: Sunfire (burns don't stack: worth +3-6 DPS, fine), Radiance / Shatter / Execution /
Slayer (conditional damage, 20-65%: fine), Lifesteal (4-9%, AoE-friendly), Abundance (**niche**: only worth it for
healers or with lifesteal; acceptable as a build piece), Hermes' Purse (economy), the movement-speed and cooldown
Aspects, and the other champion Aspects (Starburst, Returning Bolt, Rending Wave, Ricochet, Earthquake, Split Ray,
Dawnfire Step, Skadi's three): each is a visible change worth ~15-35% on its ability, none dominant on paper.

## Not changed (watch in playtests)

- Mob base stats and attack timings (Mobs.lua): fodder dies in 3-5 s, which reads well.
- Ichor rates and Altar prices.
- `HealthScalePerExtraPlayer` 0.6: with 4 humans the boss has x2.8 health and dies in ~85 s on paper; fine.
- Revive: 3 s within 6 studs, back at 40%.
