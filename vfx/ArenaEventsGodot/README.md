# Arena events: Godot effects (the centre orb)

The centre orb the user approved in Blender, exported into Pantheon with its real Blender shaders (translated to Godot shaders) and baked animation, the same way as the Mammon kit (`vfx/MammonGodot/`). The closing storm is not part of this export. It stays the hand-written shader in `arena_event_fx.gd`, which is already approved.

- **Source:** `myth_gamedev/vfx/arena_events_toon/arena_events_toon.blend`, station "Orb" (collection `MAM_Orb`), built by `scripts/build.py`. Reference sheet: `render/sheet_Orb.png`.
- **Exporter:** `scripts/export_pantheon.py` runs one Blender per piece. It loads the review .blend and never saves it. To re-export everything, run `sh scripts/run_export_pantheon.sh [piece ...]`, then `Godot --path pantheon --headless --import`.
- **In game:** `ArenaEventFx.USE_TOON` (`pantheon/scripts/client/fx/arena_event_fx.gd`). Set it to `false` to get the placeholder octahedron back.

## Pieces

Each export is one beat of the station's 150-frame timeline. Clip frame 1 is the start of the beat, and the origin is the floor under the orb. Everything is authored facing +X. Frame counts are at 30 fps.

| Id | Station | Frames | Events | Contents |
|---|---|---|---|---|
| `orb_spawn` | 1-26 | 26 | pop 14 | 16 motes falling in, the small hot core, the pop and its shock ring |
| `orb_idle` | re-keyed | 117 | loop 12-117 | The violet diamond (cel bands, ink hull), the double floor ring, 26 motes with tails spiralling up, 3 orbiting chips. It pops in with the build's BACK ease on frame 1, then loops seamlessly every 3.5 s. |
| `orb_hit` | 59-70 | 12 | impact 2 | The first strike's small pop and 7 sparks, on the diamond's -X side |
| `orb_break` | 99-123 | 25 | impact 2 | The pop, the floor ring and the camera-facing hot ring, 12 ink-backed shards bouncing, and the two floor rings swelling out and fading |
| `orb_claim_stream` | 100-118 | 19 | arrive 13 | 14 energy motes streaming from the orb along +X to a claimer 3.225 kit units away, ending 1 unit up |
| `orb_claim_target` | 111-143 | 33 | impact 2 | The ring and rising motes round the claimer |

How these differ from the build:

- **The idle is re-keyed** (`export_pantheon.py`, `rekey="idle"`). The build's bob (2.4 rad/s), spin, chip orbit and mote births don't repeat, and its three hits (hit, crack, wobble) are baked into the diamond. The loop keeps the build's shapes and amplitudes on a 3.5 s period:
  - the diamond bobs once and turns 180°;
  - the chips orbit once;
  - the floor rings pulse twice;
  - each mote is reborn every 3.5 s at a random phase.
  
  The diamond's `hit` and `crack` are held at 0 so the game can drive them.
- **The stream is turned** onto +X (the build streams to its stand-in at (-3.2, 0.4)), so the game can aim it.
- **The claim silhouette is left out.** The build's capsule coat wouldn't fit the blocky bodies, so the game glows the real body instead.
- **Height.** The build hovers the diamond at 1.35. Every piece is moved by `z += LIFT * clamp(z / 1.35, 0, 1)`, so at the 3x play scale the diamond's centre is `OrbHeight` (3.4 studs) while the floor rings and the shards' bounce stay on the floor.

## Scale

The orb plays at **3x**, not the champions' 2x. The build's diamond is as tall as its 1.8-unit stand-in. At 3x it is again about a body tall: 5.1 studs high and 3.1 across, which matches `OrbSize` 3.4 from the top-down camera. At 2x it read as a small gem under its health bar.

| Piece | Scale | Why |
|---|---|---|
| spawn, idle, hit, break | 3 | See above |
| `orb_claim_stream` | (distance / 3.225, 3, 3) | Stretched to each claimer. The motes are put back to a uniform 3x every frame (`ArenaEventFx._unstretch`), or a claimer across the arena would get long slashes. |
| `orb_claim_target` | 2.6 | The kit's ring round its 0.6-wide stand-in onto a ~3.5-stud body |

## Shader patches

These are applied by `export_pantheon.py` after the shared exporter has run.

- **Hue-keeping knee.** Above 0.85, only `fx_hdr_keep` of the excess brightness is kept: 0.3, or 0.2 for the hit and 0.1 for the break. Unlike the Mammon patch, the whole colour is scaled down rather than each channel being clipped. Clipping turned the violet floor rings pink-white. The knee sits just under Pantheon's glow threshold (0.9), so the mid violet band doesn't bloom and only the white-hot band, the flashes and the crack edges glow. Without it, the break bloomed into one big violet smear.
- **`fx_sun` = 0.65 (diamond only).** In EEVEE the diamond's own ink hull shadows it from the sun, so the approved look is lit mostly by the camera-facing term: dark and mid violet facets with a white band. Godot has no such shadow and came out a band too bright, nearly white, so the sun's share of the tone is cut.
- **`fx_world_scale`** is only declared. These shaders use object coordinates.

## In game (`arena_event_fx.gd`, `USE_TOON`)

The entry points are unchanged. `ArenaEventCtl` drives them.

| Call | What plays |
|---|---|
| `orb_spawned(pos)` | `orb_spawn` on the floor under the orb. On its `pop` event, `orb_idle` starts there, looping until the orb goes. This also runs when joining a round whose orb is already up. |
| `orb_damaged(hp, max)` | `crack` = 1 - hp/max on `AEV_Orb_Diamond` (`set_instance_shader_parameter`), so the cracks spread as health drops and close if it heals. On each drop: `hit` flashes to 1 and fades over 0.15 s (the violet-white tint); the build's 8-frame wobble (a tip about X and a squash) is laid over the diamond's animated pose; `orb_hit` plays turned so its pop faces the nearest living fighter, the likely striker. ArenaEventFx runs at `process_priority` 1, after the ToonEffects have posed their frame. |
| `orb_destroyed(pos, team)` | The idle is dropped and `orb_break` plays. For each living member of `team` (from `client.world.combatant_list()`), `orb_claim_stream` is aimed and stretched from the orb to them. On its `arrive` event: `orb_claim_target` follows them, `FxWorld.flash` fires, and `FxWorld.set_glow(c, "OrbClaim", violet, 0.45, light violet)` holds for 0.9 s. |
| `clear()` | Everything at once: the orb effects, the claims and the glows |

- **Prewarm:** `PlutusFx` already loads and draws every export under `res://assets/vfx` once the local body is in, so these are included. In `tests/orbstorm_shots.tscn`, the worst frame around the first orb spawn of a match was about 14-18 ms.

## Tests

- `pantheon/tests/fx/orb_toon_preview.tscn -- --shots=<dir> [--persp]` rebuilds the Orb station from the pieces at the sheet's 12 frames and framing, with the build's hit and crack keys. It writes `sheet_orb.png` to compare with `render/sheet_Orb.png`.
- `pantheon/tests/orbstorm_shots.tscn -- --out=<dir>` takes windowed shots of a real VS AI match:
  - the gather, the pop and the orb up;
  - a hit, and the orb cracked at 22 HP;
  - the break, the stream and the claim glow;
  - the storm.
  
  The bots are held at the sides during the orb shots. It also prints the worst frame around the first spawn.

## Known gaps

- **Lighting arrangement.** The diamond's lit and white facets don't fall on the same faces as in EEVEE (there the hull's shadow decides them), but the band mix matches. The EEVEE shadow stipple on the white facet isn't reproduced.
- **The idle's timing** follows the 3.5 s loop, not the build's (slightly slower bob and spin).
- **Mammon's Blender body** (`ToonBody`) doesn't show the claim glow, because `set_glow` paints the hidden box parts, the same gap as his statuses.
- **Striker guess.** The hit pop faces the nearest fighter. The damage event carries no attacker, so a far ranged striker can see the pop on the wrong side.
