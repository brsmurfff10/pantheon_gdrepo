# Plutus: champion VFX for Roblox

This kit covers Plutus, the frail old demon of Greed with a crystal-crowned staff. It was designed in Blender, at `myth_gamedev/vfx/plutus_champion_toon`, and every piece was built so it can be made in Roblox from:
- real meshes,
- Highlights,
- Trails and Beams,
- ParticleEmitters,
- BillboardGuis.

There are **no sprite sheets and no custom shaders**.

**Look at `sheets/` first.** It has one contact sheet per ability (12 frames each), plus a close-up of the barrage stacks. `export_check.png` shows the exported meshes coloured from the Lua file.

## Files
- **`../PlutusToonMeshes.glb`:** Import 3D into `ReplicatedStorage.VfxMeshes`. There are 47 meshes, all named `PlcFx_<Name>`, each centred on its own origin, with no materials.
- **`PlutusToonMeshes.lua`:** each mesh's offset `O` (its centre inside the original model, in studs, Roblox axes, -Z forward) and every colour (sRGB).
- **`export_plutus_toon.py`:** regenerates the `.glb` and the `.lua`. Run `blender -b --factory-startup -P export_plutus_toon.py`.
- **`verify_import.py`:** re-imports the `.glb` and renders `sheets/export_check.png`.

## Style rules
- **Hard colour bands, never gradients.** Each solid comes in a dark, a main and a light tone. Only the white or core parts glow: use Neon for those and SmoothPlastic for everything else.
- **Every solid has an `Ink` twin**, an inverted-hull outline. Give it the same CFrame and size as the body, coloured `Ink`, SmoothPlastic. MeshParts are single-sided, so it only shows as a dark outline. Keep the body opaque.
- **Two crystal colours, alternating:**
  - `Crystal`: sapphire to cyan to white.
  - `CrystalViolet`: a violet gem crystal.
- **Nothing pops out of existence.** Things may appear instantly, but they always fade or shrink away over their last 30-40%.
- **White flashes stay smaller than a body.** Rings are thin.
- **Statuses and shields wrap the character's own silhouette.** Use a Highlight, never a sphere or an oval.

## Meshes

| Mesh | What it is | Used by |
|---|---|---|
| `CleaveS0..S3` + `B0..B3`, `Ink` | The cleave crescent at 4 moments of the swing. Model origin = Plutus' feet, centred 0.3 studs ahead, at 1.2 studs height. | LMB |
| `Shard`, `ShardInk`, `ShardCore` | Crystal shot, 1.25 long, pointing -Z. The white Neon core sits 0.3 ahead of the centre. | RMB |
| `Lance`, `LanceInk`, `LanceCore` | Crystal lance, 2.5 long. | LMB pierce |
| `Crystal`, `CrystalInk` | Crystal spike: base at the bottom, 1 tall, radius 0.2. Scale it per use (sizes below). | everywhere |
| `Pillar`, `PillarInk` | A wall pillar: a 2.5-tall crystal with two leaning side spikes. | Q |
| `Gem`, `GemInk` | A cut gemstone, radius 0.5. Colour it from `Gems`. | E gems, shield chips, pillar hearts |
| `Slab`, `Slab2` + `Ink` | Irregular stone slabs (~0.6 x 0.5 x 0.14). | SPACE, Q base, R cone |
| `Rock`, `RockInk` | A lumpy chunk, radius 1. Scale it 0.1-0.18. | SPACE tunnel trail |
| `Band`, `BandInk` | A crystal collar round a body (radius 0.36, 0.28 tall). | R petrify climb |
| `Spark` | A flat diamond glint card. Also the stack pips. | everywhere |
| `Chip` | A flat crystal chip card, for flying shards. | everywhere |
| `Ring` | A thin flat ring, radius 1. Tween Size out. | shock rings |
| `PulseRing`, `AuraHem`, `AuraWall`, `AuraCrown`, `AuraEdge`, `AuraFill` | The E aura field at radius 4.5 (scale X/Z for another radius). Use `AuraTransparency` for each part's transparency. | E |

**Built without meshes:**
- **Projectile and gem trails:** a `Trail` between two Attachments, using the `Trail` / `TrailViolet` ColorSequence (tail to head). Transparency goes from 1 at the tail to 0 at the head. LightEmission 0.6, Lifetime 0.12-0.15 s.
- **Shields, coats, hex glow and afterimages:** a `Highlight` on the character or on a clone of it.
- **Sparks, dust, motes and glints:** ParticleEmitters fired with `:Emit(n)`.
- **Numbers and "PETRIFIED":** a BillboardGui.

## Abilities, beat by beat
Times are seconds after the press. The Blender frames were 30 fps.

### LMB: cleave, cleave, pierce
The swings are 0.5 s apart.

**Cleave 1 and 2:**
- **0.00:** staff up.
- **0.03-0.10:** he steps 0.6 forward and the crescent sweeps. Show `CleaveS0`, `S1`, `S2`, one frame each (EXPO out). Behind it, put a violet echo: the same stage at 0.82 scale, coloured `CleaveEcho`, one frame late.
- **0.10-0.30:** `CleaveS3`. The tail eats it from behind. Fade it out over the last 0.1 s.
- **Tilt:** the crescent lies tilted about 18 degrees around the forward axis.
- **Direction:** swing 2 is mirrored, so turn the model 180 degrees about forward.
- **Glints:** about 7 `Spark` glints fling off the rim along the sweep and fall in 0.25 s.
- **Hit:** a small pop (a 0.4 Neon sphere, gone in 0.1 s), a `Ring` to 0.9, 3 `Chip`s, and the enemy squashes and is pushed 0.3.

**Pierce:**
- **0.00:** the staff levels (he points it).
- **0.00-0.13:** he lunges forward (EXPO out) and **stops 1.5 studs short of the first enemy he reaches**. The one behind is untouched.
- **The lance:** it rides in front of the staff, 1.5 ahead at 1.36 height. It grows out of the staff in 2 frames, holds until 0.17 s after the hit, then bursts into 10 `Chip`s.
- **Lance trail:** a `Trail` behind the lance (width 0.32, about 3 studs long). It snaps shut on the stop.
- **Afterimages:** 2 Plutus clones at the start and mid-lunge, each with a white-rim Highlight (FillTransparency 0.9). They fade over 0.23 s.
- **Streaks:** 3 thin streak Beams at heights 0.7, 1.35 and 1.95.
- **Hit:** a pop (0.5), `Ring` 1.1, 6 chips, and the enemy is knocked back 0.9.

### RMB: crystal barrage (channelled, half move speed)
- **Channel:** the staff points forward the whole time. Crystal motes are drawn into the staff head, about two every 0.1 s.
- **Shots:** 5 shots at 0.0, 0.25, 0.5, 0.75 and 1.0 s:
  - `Shard` + `ShardInk` + `ShardCore`, alternating `Crystal` and `CrystalViolet`.
  - They fly at **~39 studs/s** from the staff head (1.36 high).
  - Each has a `Trail` (`Trail` colours, width 0.2, ~2.8 studs) plus a thinner violet one (`TrailViolet`, width 0.12, 0.16 above).
  - Glints drop off every ~0.07 s along the path.
  - Muzzle flash: a 0.14 pop.
- **Each hit:**
  - A pop of 0.26, 4 chips.
  - A crystal sticks in the enemy facing back at Plutus: `Crystal` at scale (0.55, 0.62, 0.55), popping from 1.4 to 1.0 in 0.1 s.
  - A **pip** fills over its head: 3 `Spark` pips in a BillboardGui, dark when empty, white when filled.
- **3rd stack:**
  - 0.13 s after the 3rd hit, the stuck crystals swell to 1.7 for 0.1 s and vanish.
  - **7 crystal spikes burst out of the enemy** (`Crystal`, 1.2-1.7 tall, wide 0.95, angled up and out). They grow in 2 frames, hold 0.33 s, then shatter into 14 chips.
  - Also: a pop of 0.3, a `Ring` to 1.4, and **-30**.
  - The pips flash and clear.
- **Stack timeout:** leftover stacks fade at ~2.8 s.

### SPACE: burrow
- **Dive:**
  - **0.00:** staff up.
  - **0.13:** slam. He sinks 3.2 studs in 0.2 s and is gone.
  - 7 `Slab`s heave up around the hole (r 0.9, tilted out 25-45 degrees). They hold 1 s, settle and fade.
  - Also: dust, a `Ring` to 1.5, and dark and crystal chips.
- **Tunnelling:** every 0.1 s at his position:
  - 3 `Rock`s (scale 0.1-0.18) hop up 0.35-0.7 and out 0.55, gone in 0.45 s.
  - A small dust puff.
  - Every 4th pop, a little `Crystal` tip (0.45 tall) pokes up and sinks.
- **Surfacing:** he rises 3.2 studs in 0.13 s (BACK ease out). On the spot:
  - 10 slabs are flung (up 3-6 studs/s, out 1.5-3.5, gravity ~18). They tumble, land, and fade by ~1 s.
  - 6 `Crystal` spikes (0.7-1.2 tall) jut in a ring at r 1.5, leaning out, and hold 0.6 s.
  - Also: a `Ring` to 2.3, a 0.35 pop, and dust.
- **Enemies hit:**
  - They are knocked up 0.7 and land 0.27 s later.
  - **Stun 0.25 s:** a pale crystal Highlight, FillTransparency 0.8, fading over 0.2 s, plus glints.
  - From **each enemy hit**, a `Gem` chip (scale 0.22) arcs into Plutus in 0.3 s. That is the "+10 per hit".
- **Shield (0.4 s after surfacing, lasts 3 s):**
  - A Highlight on Plutus, FillColor `ShieldCoat`, FillTransparency ~0.66, fading over its last 1 s.
  - **+20** (10 per enemy).
  - 4 small crystal plates (`Crystal` scaled to 0.32 tall) circle him at r 0.75 and fade with it.

### Q: crystal wall
- **Cast:** 0.07 s staff up, 0.2 s slam. A thin `Ring` runs out to 4.
- **The wall:**
  - **22 `Pillar`s** in a ring of **r 3.6**, alternating `Crystal` and `CrystalViolet`, 2.2-2.7 tall.
  - They rise in a sweep around the ring over 0.2 s. Each grows from height 0 in 0.1 s (BACK ease out).
  - Every 3rd pillar has a `Gem` heart (scale 0.13) at 42% of its height.
  - 12 base `Slab`s tilt up around the outside.
- **Blocks:**
  - An enemy walking in bumps (squash + 0.35 push back + a small pop).
  - A projectile shatters on it: a pop, orange sparks, chips, and the pillar it hits pulses to 1.12 for 0.17 s.
- **Recast, or 5 s ends it:**
  - Staff slam.
  - The pillars sink into the ground in a sweep (each over 0.17 s, QUAD in), shedding 4 chips per two pillars.
  - The slabs settle and fade.

### E: avarice aura (5 s, slows 20%)
- **Cast:** a cackle pose and a 0.3 pop.
- **The field** is attached to him and follows him:
  - `AuraHem`, `AuraWall`, `AuraCrown`, `AuraEdge` and `AuraFill`, Neon, with the transparencies from `AuraTransparency`.
  - It rises from flat in 0.23 s (BACK ease out) and sinks back flat over its last 0.4 s while fading.
- **Pulses:** every 1 s, a `PulseRing` grows from 0.4 to 4.5 in 0.73 s (SINE out) and fades.
- **Motes:** pale-green and violet motes rise off the wall, one every 0.1 s at a random angle, 1-1.7 studs up over 0.47 s.
- **Gems:**
  - 6 `Gem`s at scale 0.55, in the order Ruby, Emerald, Sapphire, Topaz, Ruby, Sapphire.
  - They burst out of him to r 4.5 in 0.27 s and orbit at height 0.95, turning **1.35 rad/s**.
  - Each drags a `Trail` (alternating `Trail` and `TrailViolet`), about 1.1 radians of arc, width 0.2 at the gem.
  - At the end they fly back in and fade.
- **Plutus:** a hex glow Highlight (`HexGlowPlutus`, FillTransparency ~0.87).
- **Enemies inside:** a violet Highlight (`HexCoat`, FillTransparency ~0.74) while inside, a **-20%** BillboardGui, and hex motes dragging off their feet.

### R: petrifying cone
- **Cast:** staff up, and the **slam at 0.3 s**: a small pop and dust at the staff.
- **The cone** is 32 degrees each side and 9.5 studs long. The break races out at **~40 studs/s**:
  - A row of slabs every 1.1 studs, about 1 slab per stud across. Each heaves up 0.12 and tilts 15-30 degrees outward (BACK ease out, 0.1 s).
  - They hold ~1 s (rows further out a little less), then settle back and crumble away.
  - Crystal spikes (`Crystal`, 0.5-1.1 tall, leaning forward) jut beside every other slab and sink a moment before the slabs settle.
  - Dust puffs along each row as it breaks.
- **Enemies the break reaches:**
  - A pop and a small knock.
  - Then **crystal climbs them for 2 s**: 5 `Band`s appear from the feet up, one every ~0.36 s (BACK ease out from a flat squash), each with 2 small spikes, plus glints.
- **At 2 s: PETRIFIED.**
  - The bands vanish into a full crystal shell: the enemy turns to crystal, e.g. Material Glass / Ice, colour `Crystal` main, plus a crystal Highlight. It pops from 1.2 to 1.0.
  - 4 crystal spikes jut from the shell.
  - Also: a 0.42 pop, a `Ring` to 1.2, chips, the **PETRIFIED** label, and glints.
