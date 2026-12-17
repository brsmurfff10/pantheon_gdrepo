# Pantheon Online items: balance note (wave 1, 2026-12-15)

Data: `src/ReplicatedStorage/Shared/Online/{Rarities,ItemBases,Affixes,Legendaries}.lua`. Applied by
`Services/Online/GearStatService.lua`.

## How power stacks
- **Level power** (`Leveling.Power`, 1 + 0.07/level) multiplies champion health and every hit the character deals,
  once, multiplicatively. Mobs of level L get the same multiplier × `MobPowerScale`, so a same-level fight keeps the
  PvP ratios. The additive `Leveling.LevelStats` form is deliberately not used: at level 60 it would be +413% Damage,
  and a +5% gear roll would then add only about 1%.
- **Gear %** stats (Damage, crit, CDR, ...) multiply on top of that. **Flat** stats (Armor, MaxHealth) roll already
  scaled by Power(item level), and Armor is divided by the player's Power when it is applied
  (`100 / (100 + Armor × ArmorK / Power)`). A level-appropriate set therefore gives the same mitigation at level 5 and
  at level 60, and outleveled gear falls off naturally.
- Affix tiers (8, gated at item level 1/6/12/20/30/40/50/58) only span ×0.80 to ×1.06 of an affix's nominal value.
  Levels carry the progression and tiers add a little upgrade itch. Rolls favour the best 3 allowed tiers (3:2:1).

## Measured (Monte Carlo of the tables, 3000 sets; offence = damage × crit × half the CDR, defence = EHP)
| Level | White vs naked | Full Rare (3-4 affixes) vs White |
|---|---|---|
| 5-8 | dmg ×1.10, EHP ×1.25 | dmg ×1.31, EHP ×1.32, **total ×1.72-1.75** |
| 20 | dmg ×1.11, EHP ×1.29 | **×1.81** |
| 35 | dmg ×1.12, EHP ×1.32 | **×1.85** |
| 60 | dmg ×1.13, EHP ×1.36 | **×1.96** (top tiers + highest implicits) |

These figures leave out procs, lifesteal (about 1%) and the situational elite/boss damage. Legendaries add one Epic
boon (a proc, conditional damage or a champion ability change) plus small stats. That is worth about one Trials
boon each.

## Knobs (in order of preference)
1. `Config.Online.MobPowerScale`: white gear already gives about +10% damage and +25-35% EHP over the bare kit.
   If same-level fodder feels soft in whites, set **1.1-1.15**.
2. `Affixes` nominals (`stat(id, kind, nominal, weight, ...)`): MaxHealth 8, Armor 3 (both × Power), Damage 0.05
   (×1.5 on weapons), CritChance 0.02, CritDamage 0.10, CDR 0.025, MaxHealthPct 0.03.
3. `ArmorK` (1). `Rarities.Defs[*].Weight` and `ItemGen.ELITE_/BOSS_MAGIC_FIND` (0.75 / 2.5) for drop quality.
4. LootService drop rates (`Config.Online.LootDropChance` 0.16, `LootEliteDrops` 2, `LootBossDrops` 4,
   `LootGoldChance` 0.45, `LootGoldBase` 3). At 0.16 per kill a camp of 6 drops about one item. With base weights,
   about 1 drop in 77 is Legendary (1.3%) and 1 in 12 is Rare.

## Known gaps
- Ability heals and shields (Ostra, Khepri, shield procs) are flat. They don't scale with Power, so a healer falls
  behind at high level. Possible fix: scale Healing-stat heals by Power for heals the player gives, outside
  lifesteal.
- Proc damage scales with Power through the outgoing filter, but HealSelf and Shield procs don't, for the same
  reason.
- CooldownReduction goes through BoonService's CooldownMult. A run boon and gear could stack to BoonService's
  0.6 cap, but in practice a player is never both in a run and in the world.
