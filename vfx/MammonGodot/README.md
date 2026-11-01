# Mammon: Godot effects (full Blender look)

These are Mammon's six ability effects and his placeholder model, exported straight from the Blender kit into Pantheon. Unlike the Roblox meshes in `vfx/MammonToon/`, they keep the real Blender shaders (translated to Godot shaders) and the baked animation.

- **Source:** `myth_gamedev/vfx/mammon_champion_toon/mammon_champion_toon.blend`, built by `scripts/build.py`.
- **Exporter:** `scripts/export_pantheon.py` (one Blender run per piece; the .blend is never saved). To re-export everything, run `sh scripts/run_export_pantheon.sh [piece ...]`, then `Godot --path pantheon --headless --import`.
- **In game:** `MammonFx.USE_TOON` (`pantheon/scripts/client/fx/champions/mammon_fx.gd`) plays these and gives Mammon the Blender body. Set it to `false` to go back to the Roblox-mesh port.

## How this differs from Plutus

Plutus's exports were whole 5-second demo reels that the game had to slice. Each Mammon export is **one beat**, cut out of the kit's 150-frame timeline:

- Clip frame 1 is the start of the beat.
- The origin is placed where the game spawns the piece: Mammon's feet, the landing spot, or the enemy.
- The stand-ins, the other beats and the labels are left out.
- The sidecar carries named events (`impact`, `loop_start`/`loop_end` for holds, `fade`/`out` for early ends).
- **Travelling pieces** (the gamble flask, the oil glob) are exported sitting on their origin, still spinning and stretching. Their trailing drips are re-keyed relative to them, and the game carries the whole effect along the real lob.
- **On-enemy pieces** have the stand-in's walk and flinch removed, so they ride the real enemy with `follow`.

## Pieces

All frame counts are at 30 fps. "Station" is the frame range on the kit's timeline that the clip was cut from.

| Id | Station | Frames | Events | Contents |
|---|---|---|---|---|
| `mammon_rend_swing0` / `_swing1` | 7-20 / 22-35 | 14 | impact 3 | Gold crescent over its oil backing, coin sparks. Swing 1 is mirrored. The kit's lunge (ghost, streaks, dust) is left out because the game's Rend doesn't move him. |
| `mammon_rend_target` | 8-38 | 31 | impact 2 | Hit pop, ring, sparks, coins knocked out |
| `mammon_gamble_throw_<pick>` | launch-impact | 13 | impact 12 | Flask (explosion / poison / slow) and its liquid drips, carried |
| `mammon_gamble_explosion` | 36-80 | 45 | impact 2 | Crimson blast puffs, rings, sparks, scorch, smoke |
| `mammon_gamble_poison` | 82-124 | 43 | impact 2 | Lingering gas cloud, wisps, ring |
| `mammon_gamble_slow` | 128-150 | 23 | impact 2 | Frost puffs, glitter, ice sheet |
| `mammon_gamble_explosion_target` | 37-47 | 11 | impact 2 | Hit pop |
| `mammon_gamble_poison_target` | 83-150 | 68 | impact 2, loop 11-23 | Toxin coat (hidden in game), bubbles, hit pop |
| `mammon_gamble_slow_target` | 129-150 | 22 | impact 2, loop 7-9 | Chill coat (hidden in game), foot ice, frost motes, hit pop |
| `mammon_rush` | 11-49 | 39 | dash 2, land 8 | First dash, 5 kit units along +X: oil kick-off, ring, splat, 3 ghosts, streaks, coins, skid, glints |
| `mammon_hoard` | 6-78 | 73 | set 11, heal0-3 28/43/58/73, crack 65, burst 73 | Cast pop, gold shell climbing him, pedestal, heal rings and coins, motes, cracks |
| `mammon_hoard_burst` | 77-114 | 38 | impact 2 | Body flash, gold puffs, two shock rings, shards, coins, sparks, drips |
| `mammon_hoard_target` | 78-105 | 28 | impact 2 | Hit pop with coins |
| `mammon_hoard_tink` | 35-45 | 11 | impact 2 | A strike sparking off the gold |
| `mammon_tithe_throw` | 5-20 | 16 | throw 2, impact 15 | The fling pop at his hand, and the oil glob plus trail (carried) |
| `mammon_tithe_pool` | 18-148 | 131 | impact 2, loop 27-44, fade 121 | Splat, droplets, ring, sheen puddle, bloops |
| `mammon_tithe_target` | 56-148 | 93 | impact 2, loop 22-52 | Oil coat (hidden in game), drips, falling drops, slow swirl, step-in splash |
| `mammon_pyre_cast` | 3-18 | 16 | impact 10 | Fire gathering over his head |
| `mammon_pyre` | 11-48 | 38 | impact 2 | Slam flash, ring, coins, the 48-card ring of fire, ember line, scorch with lava cracks, smoke |
| `mammon_pyre_target` | 16-47 | 32 | impact 2 | Clean enemy: hit pop and embers |
| `mammon_pyre_ignite_target` | 17-150 | 134 | impact 2, loop 32-62 | Ignite pop, ring, puffs, sparks, engulfing column, burning licks, ash, smoke, one flare per second |
| `mammon_pyre_puddlefire` | 18-133 | 116 | out 107 | Flames over a burning puddle |
| `mammon_model` | | 2-frame loop | | Placeholder Mammon (crown, belt, coins, eyes), lit by the scene |

## Authoring conventions

- **Facing:** everything is authored facing **+X**. Pieces that sat off-axis in the kit are turned back by the angle the game uses:
  - Gamble lobs: 23.2° (explosion), -9.9° (poison), -36.6° (slow).
  - The Pyre's clean enemy: -71.6°.
  - The Hoard tink: -14.6°.
- **Scale:** the kit is at Myth scale (Mammon is about 2.5 tall), so the game plays it at 2x. Gameplay-sized pieces are refit:

  | Piece | Scale | Why |
  |---|---|---|
  | Rend | 2.2 | The 3.0 reach onto the 6.62 cone |
  | Gamble landing | `Radius / 2.4` (1.52) | The kit's blast radius onto the real one |
  | Rush | x stretched to `distance / 5`, y and z 2 | The kit's 5-unit dash onto the real one |
  | Hoard burst | 1.4 | The 3.6 shock ring onto the 4-stud burst plus the hitbox |
  | Tithe pool | `Radius / 2.2` (2.0) | The kit's puddle radius onto the real one |
  | Pyre | `Radius / 5` (1.5) | The kit's ring radius onto the real one |
  | Puddle fire | x and z `pool radius / 1.3`, y 2 | The kit's 1.3 puddle onto the pool |
  | Statuses round a body | (3.2, 2.6, 3.2), or (2.6, 2.4, 2.6) for burning | The capsule stand-in onto the blocky body |

- **Shader patches**, applied by `export_pantheon.py` after the shared exporter has run:
  - **`fx_world_scale`:** world-position noise (the oil sheen, lava cracks, flame and puff noise) is divided by the effect's scale. `ToonEffect` sets it, so the patterns keep their Blender size at 2x. Without it, the puddle's sheen bands broke into specks.
  - **`fx_hdr_keep` = 0.35:** above 0.9, only 35% of the excess brightness is kept. Pantheon's linear tonemap and additive glow had turned the gas, gold and flames white, and this keeps their colours while the white-hot flashes still glow.

## In game (`mammon_fx.gd`, `USE_TOON`)

| Server event | What plays |
|---|---|
| `ConeStrike` GildedRend | `rend_swing0`/`swing1` alternating, aimed along `Direction`, following him. `rend_target` on each hit. |
| `Dash` CoinRush | `rush` at `From`, aimed at `To`, stretched to the distance |
| `ToggleStarted` | The Godot picker plate (kept, because its lit flask follows the server's shuffle clock). It closes on the throw. |
| `GambleThrown` | `gamble_throw_<pick>` carried along a lob from the plate to `Position`. The speed fits `FlightTime`. |
| `GambleLanded` | `gamble_<pick>` at `Position`. Each hit gets one of: `explosion_target`; `poison_target` (looped 4.2 s, Godot Toxin glow); `slow_target` (looped 3 s, Godot Frost glow). |
| `StatueStarted` | `hoard` riding his Blender body, sped up so the crack lands just before the 2 s burst, held if the burst is late |
| `StatueBurst` | `hoard_burst` at `Position`, `hoard_target` on each hit |
| `Immune` (while Gilded) | `hoard_tink` at a random spot on him |
| `OilThrown` | The `tithe_throw` fling at his hand, and the glob carried along the lob. The speed fits `FlightTime`. |
| `OilPoolCreated` | `tithe_pool`, looping until `OilPoolEnded` |
| `OilPoolEnded` | Expired: jumps to the fade. Ignited: once the pyre ring reaches the puddle's edge, heat goes to 1 on the puddle shader, `pyre_puddlefire` burns 0.8 s, then both fade. |
| `StatusApplied` Oiled | Godot oil glow, plus `tithe_target` (coat hidden) following, looped while it is re-applied |
| `CastStarted` GildedPyre | `pyre_cast` following him, reaching the slam as the cast ends |
| `AreaImpact` GildedPyre | `pyre` at the centre. `pyre_target` pops on each hit as the ring reaches it. |
| `Ignited` | The oil run ends. After the ring's travel time, `pyre_ignite_target` follows them, looped for `Duration`, with the Godot burning glow. |
| `Death` | Their status runs play out and his statue is freed |

- **Body:** `Combatant._toon_body("mammon_model")` (`combatant.gd`). The box parts stay, hidden, so the health bar, ring and status highlights still run on them. They don't show on this body.
- **Prewarm:** `PlutusFx` already loads and warms every export when its own exports are on. Otherwise `MammonFx` does it.

## Preview

`pantheon/tests/fx/mammon_toon_preview.tscn` rebuilds the kit's six stations from the pieces (each at its spot and frame) so they can be compared frame for frame with the sheets:

```
godot --path pantheon res://tests/fx/mammon_toon_preview.tscn -- --shots=<dir> [--stations=Rend,Pyre] [--persp]
```

It writes `sheet_<station>.png` with the sheets' 12 frames and framing, to compare with `vfx/MammonToon/sheets/`.

## Known gaps

- **Picker plate:** the kit's 3D plate and slowing selector aren't used. Its timing can't follow the server's shuffle, so the Godot plate stays.
- **Status coats:** the Toxin, Chill and Oil coats are capsule-shaped, so they are hidden on the blocky bodies and the Godot glow shows instead. With the toon body on, Mammon's own status highlights and tints (Gilded and others) don't show, because they paint the hidden box parts.
- **Colour differences:**
  - The oil sheen bands are sparser than Blender's, and the poison gas is paler. The shared exporter's noise doesn't match Blender's exactly.
  - Godot's glow still lifts big bright surfaces more than Blender's bloom.
- **First cast stalls:** a piece's first cast can appear about 0.1 s late while its shaders compile, if the prewarm hasn't reached it.
