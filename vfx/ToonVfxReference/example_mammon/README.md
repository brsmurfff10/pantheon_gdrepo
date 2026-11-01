# Mammon (toon kit): reference + meshes

Mammon's six champion abilities, designed and approved in Blender (the Myth toon style). Rebuild them in
Roblox to match these. **Look at the sheets first.**

- `sheets/`: frame-by-frame reference renders, read left to right and top to bottom (30 fps, real time).
  - `sheet_rend.png` (LMB)
  - `sheet_gamble.png` + `sheet_gambleui.png` (RMB, with a close-up of the potion picker)
  - `sheet_rush.png` (SPACE)
  - `sheet_hoard.png` (Q)
  - `sheet_tithe.png` (E)
  - `sheet_pyre.png` (R)
- `../MammonToonMeshes.glb`: Import 3D into `ReplicatedStorage.VfxMeshes`. The meshes come in as `MamFx_<Name>`.
  - The prefix is `MamFx_`, not `MammonFx_`, so these can't overwrite the meshes from your own `Mammon/mammon_kit`.
- `MammonToonMeshes.lua`: per mesh, `O` is where its bounding-box centre sits in its model (same format as `MarenWaveMeshes.lua`). It also has a `Colors` table.
- `export_mammon_toon.py`: regenerates both. Run `blender -b --factory-startup -P export_mammon_toon.py`.
- Blender source: `myth_gamedev/vfx/mammon_champion_toon/` (`scripts/build.py`).

Mesh conventions are the same as `export_vfx_meshes.py`:
- Roblox axes: -Z is forward, Y is up.
- 1 stud = 1 Blender metre.
- Mammon's stand-in is about 2.5 tall, so scale everything by your rig's height ÷ 2.5.
- Colour bands are separate meshes, from `B0` (darkest) to `B3` (white-hot).
- `<Name>Ink` is an inverted-hull outline. Colour it with `Colors.Ink` / `SlashInk`.

## Style rules (what made the Blender version work)
- **Hard colour bands, no gradients.** Use the band meshes: `B3` and white Neon parts glow, the colour bands use Neon at 0.1–0.2 transparency, and anything dark uses SmoothPlastic.
- **Oil black is the contrast colour.** It goes behind every gold shape: the slash's `Ink` backing, oil globs, puddles.
- **White flashes stay small.** They should be smaller than the body. Big white balls swallow the effect.
- **Nothing pops off.** Every piece fades its Transparency to 1 over its last 30–40% of life. Motion eases out (Exponential/Back Out).
- **Status effects wrap the target's body, never a plain oval.** Use a glowing copy of the enemy model or a Highlight.

## Meshes
| Mesh | Use |
|---|---|
| `SlashS0..S3` + `B0..B3` + `Ink` | LMB crescent at 4 moments of the swing. Model origin is Mammon's feet; it sits 1.25 up and sweeps left → right in front of him. Show S0 → S1 → S2 → S3 one frame each, then fade S3 over ~5 frames. For the alternate swing, turn the whole model 180° about his forward axis (it's flat, so that mirrors it). |
| `FlaskGlass`, `FlaskLiquid`, `FlaskCap`, `FlaskInk` | Potion (glass at ~0.6 transparency tinted by the potion, liquid Neon in the potion colour, gold cap) |
| `Puff` + `PuffInk` | Toon puff (radius ~1) for every blast, gas cloud, smoke, dust and frost puff |
| `Glob` + `GlobInk` | Oil glob (stretch it along its flight) |
| `Coin` + `CoinInk` | Gold coin, radius 1 (scale 0.1–0.16) |
| `Crystal` + `CrystalInk` | Ice crystal (blue slow) / gold crystal, base at the bottom, height 1 |
| `Pedestal` + `PedestalInk` | Gold base under the Q statue |
| `Puddle` + `PuddleRim` | Oil puddle (mean radius 1). `PuddleRim` sits just under it in violet sheen `{150,80,196}`. |
| `FlameB0/B1/B2` + `FlameInk` | Flame tongue card, nested red → orange → yellow core, with a dark edge behind. Stands up +Y with its front facing +Z; turn it to the camera every frame. |
| `Spark`, `Shard` | Spark diamond / gold-ice-glass shard |

Rings, speed streaks and afterimages aren't meshes:
- **Rings:** use the `LioraFx_Ring` you already have.
- **Speed streaks:** use Beams or Trails.
- **Afterimages:** clone Mammon's model with a Highlight (Fill 0.9 transparent, Outline in gold `{255,218,98}` or violet `{158,90,255}`), fading over 0.2–0.3 s.

## Abilities (times in seconds from the key press)
**LMB, Gilded Rend** (dash + cleave, 0.5 s between attacks)
- 0–0.1: lunge ~1.5 forward (Exponential Out). An afterimage is left at the start, plus 3 short gold speed streaks and a little dust.
- 0.13–0.2: the slash S0 → S1 → S2 (one frame each), then S3. It sits on the oil-black Ink backing. 9 gold sparks fly off the rim along the swing.
- On hit: a small white pop (smaller than the enemy), a gold ring, 6 sparks, 3 coins knocked out. The enemy squashes (1.12, 0.86) and slides back 0.35.
- Swings alternate sides.

**RMB, Alchemist's Gamble**
- 0–0.1: a BillboardGui plate pops in above his head (Back Out). It's gold-rimmed and dark inside, with three flask icons: red, green, blue.
- 0.1–0.57: a white selector frame hops between the slots on frames 3, 4, 5, 6, 8, 10, 13 and 17 (it slows down). The highlighted flask pops up (scale 1.22, +0.12 up) and the others shrink to 0.92. Snap, don't tween.
- On the pick: that flask flashes its own colour with a ring, and the other two shrink away with tiny puffs.
- Then the real flask is lobbed in an arc to the target (~0.37 s, spinning), trailing 4 liquid drops. On impact it shatters into 10 glass shards.
  - **Red, explosion:** small white flash, 22 crimson `Puff`s bursting to radius 2.4, crimson + gold rings, 18 sparks, a scorch decal that cools and fades over ~1.3 s, rising smoke.
  - **Green, poison gas:** 26 mint `Puff`s billow out low and linger ~1.3 s, drifting, with 8 curling wisps rising. Toxin on the enemy shows as a green glowing copy of its body plus small green bubbles rising off it.
  - **Blue, 20% slow:** frost puffs, an ice-blue ring, glitter, a faceted ice patch on the ground. The slow shows as 7 `Crystal`s crusting round the enemy's feet, a cold blue glowing copy of its body, and frost motes.

**SPACE, Coin Rush** (short dash)
- 0–0.2: dash ~5 studs (Exponential Out), with a squash at the start and a stretch at the end.
- At the start: oil droplets kicked up, a small oil splat (`Puddle`), a gold ground ring.
- Along the path: 3 afterimages (alternating gold and violet), 5 speed streaks at different heights, coins shaken loose that fall and settle, gold glints.
- At the end: skid dust.

**Q, Midas Hoard**
- 0.2–0.5: gold climbs him from the feet up into a statue. Use a gold copy of his model, revealed bottom to top (or Material Foil with a shine Highlight). It stands on `Pedestal`. A ring and a small flash fire as it sets.
- While he's a statue (2 s), he's immune: enemy hits spark off the gold (sparks + a small ring, no flinch).
- Heal (10 over 2 s): every 0.5 s a bright gold ring climbs the statue from his feet to his head, while 4 `Coin`s spiral in toward his chest. Gold motes drift up the whole time.
- 2.0–2.3: dark cracks spread over the statue, then it EXPLODES:
  - a white flash (body-sized, no bigger)
  - 16 gold `Puff`s
  - two rings out to ~4
  - 32 gold `Shard`s
  - 18 `Coin`s
  - 16 sparks
  - molten drips running off him
  - nearby enemies flinch and get knocked back

**E, Black Tithe** (oil puddle)
- 0.2–0.6: an oil `Glob` is lobbed to the spot, stretching along its flight, trailing 4 drops.
- On landing: a splat flash, 16 oil droplets, a ring, and a `Puddle` of radius 2.2 that springs in (Back Out) and lasts. Oil bubbles bloop on it now and then.
- An enemy who steps in gets an oil splash and an oil coat for 3 s: a patchy black, sheen-streaked copy of its body, with drips sliding down and dropping. It moves 20% slower, with a slowly turning oil swirl at its feet and oily footprints after it leaves.

**R, Gilded Pyre**
- 0–0.4: fire flickers in his raised hands, then he slams. A body-sized flash, a ring, coins bounce.
- 0.4–0.73: a ring of ~48 `Flame` cards (plus a lower inner row) races out to radius 5 (Exponential Out), with a glowing ember line on the ground at the front and black smoke torn off it. A faint scorch fades out fast behind it.
- A clean enemy just takes the hit: pop, ring, flinch, a few embers.
- An oiled enemy IGNITES:
  - a flash and a ring, then the oil coat turns to fire, with a column of flames on it and dark-edged flames licking up its body, gold ash and smoke
  - its oil puddle bursts into flames too
  - a small ember pop + sparks every second for 5 s (the 2 dps ticks)
