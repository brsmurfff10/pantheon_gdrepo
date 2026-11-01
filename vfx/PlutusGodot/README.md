# Plutus: Godot effects (full Blender look)

These are Plutus's six ability effects and his placeholder model, exported straight from the Blender kit into Pantheon. Unlike the Roblox meshes in `vfx/PlutusToon/`, they keep the real Blender shaders (translated to Godot shaders) and the animation. They play exactly as they did in the Blender viewport.

- **Source:** `myth_gamedev/vfx/plutus_champion_toon/plutus_champion_toon.blend`, built by `scripts/build.py`.
- **Exporter:** `scripts/export_pantheon.py`. To re-export everything, run `sh scripts/run_export_pantheon.sh`, then let Godot import.

## What's in the project

| Path | What |
|---|---|
| `pantheon/assets/vfx/plutus_<id>/` | One folder per effect: `.glb` (meshes + baked motion), `.json` (shader prop tracks, frame count) and `mats/*.gdshader` |
| `pantheon/scripts/client/fx/toon_effect.gd` | `ToonEffect`, the player for these folders. Copied from Myth; it only differs in using a fixed camera yaw. |
| `pantheon/shaders/toon_fx_lib.gdshaderinc` | Shared code the generated shaders include |
| `pantheon/tests/fx/plutus_toon_preview.tscn` | Plays everything in a loop at Pantheon's camera angle. Keys: `1`-`6` abilities, `7` `8` `9` `-` on-enemy parts, `M` model, `0` all. |

### Effect ids

| Id | Slot | Frames (30 fps) | Contents |
|---|---|---|---|
| `plutus_staff` | LMB | 150 | Cleave, cleave, then the pierce: crescents, crystal lance, glass afterimages, hit pops |
| `plutus_barrage` | RMB | 150 | 5 crystal shots with banded trails, muzzle flashes, the 3-hit crystal burst |
| `plutus_burrow` | Space | 150 | Dive slabs, rock-pop tunnel trail, surfacing slabs and stun glints, shield coat and plates |
| `plutus_wall` | Q | 150 | Ring of 22 crystal pillars and base slabs, a block flash, the recast drop |
| `plutus_aura` | E | 150 | Aura field (wall, hem, edge, fill, pulse rings), 6 orbiting gems with ribbons, hex glow on Plutus |
| `plutus_petrify` | R | 150 | Cone of heaving slabs and crystal spikes racing out |
| `plutus_barrage_target` | RMB hit | 119 | Stuck shards and the 3 mark pips over the enemy |
| `plutus_burrow_target` | Space hit | 19 | Stun coat |
| `plutus_aura_target` | E slow | 81 | Violet slow coat |
| `plutus_petrify_target` | R hit | 137 | Crystal bands climbing the enemy for 2 s, then the shell |
| `plutus_model` | | 2-frame loop | Placeholder Plutus in his rest pose (lit by the scene) |

## Authoring conventions

- **Origin and facing:**
  - Ability effects: Plutus stands at the origin, facing **+X**.
  - `_target` effects: the enemy stands at the origin.
- **Scale:** authored at Myth scale, where Plutus is 2.76 tall. Pantheon bodies are 5.5 studs, so the preview plays everything at **2x**.
  - At 2x, Shatterquake reaches 19 studs, but its gameplay range is 14.25.
  - At 2x, the aura ring has a 9-stud radius, but its gameplay radius is 5.4.
  - Either scale those two down at spawn (Petrify 1.5, Aura 1.2), or ask for them to be resized in Blender.
- **Left out on purpose:**
  - The stand-in Plutus and stand-in enemies.
  - The enemy projectile the wall blocks in the demo.
  - All text (damage numbers, PETRIFIED, -20%), which the HUD already draws.
- **Status coats:** the coats in the `_target` effects are shaped to the old stand-in enemy (a capsule). On Pantheon's blocky bodies, `HighlightController` may read better. The stuck shards, pips and petrify crystals work as they are.
- **Pieces that travel with Plutus:** the shield plates, aura field and hex glow are parented to the authored Plutus root. In game, Plutus doesn't follow the authored path, so set `fx.follow = plutus` for the aura. For Burrow, the travelling parts would need to be split out per beat.
- **No hit events yet:** the exports have no named events (hit frames). The beat timings are in `vfx/PlutusToon/README.md`. Events can be added in the exporter (`impact=N`).

## Spawning

```gdscript
# ability, aimed along the cast direction (authored facing +X)
var fx := ToonEffect.spawn_aimed("plutus_petrify", parent, caster.global_position, aim_dir, Vector3(1, 0, 0), Vector3.ONE * 2.0)
# on-enemy part, riding the enemy
var hit := ToonEffect.spawn("plutus_petrify_target", parent, enemy.global_position, 0.0, Vector3.ONE * 2.0)
hit.follow = enemy
# looping placeholder body
var body := ToonEffect.spawn("plutus_model", plutus_node, plutus_node.global_position, 0.0, Vector3.ONE * 2.0)
body.looping = true
body.free_on_finish = false
```

Nothing in the existing port was changed. `plutus_fx.gd` still plays the Roblox-mesh version until something calls these.
