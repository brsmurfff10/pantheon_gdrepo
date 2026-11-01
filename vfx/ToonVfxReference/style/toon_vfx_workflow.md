---
name: toon-vfx
description: Build stylized anime/toon combat VFX (abilities, attacks, buffs, boss moves) in headless Blender, review them with contact sheets and the viewport, then export them to Godot or Roblox. Use whenever the user asks for a new effect, ability kit, champion/boss attacks, or to restyle, speed up, or export VFX, in either the Myth game (Godot) or the Roblox arena game.
---

# Toon VFX

The user's house style: stylized anime/cartoon VFX for games viewed from a zoomed-out top-down (ARPG) camera. Effects are fast and snappy, high contrast, with hard colour bands, ink outlines, glow only on the hottest edge, and soft fade-outs. You build every effect in Blender first, show it, iterate on the user's feedback, and only then export.

## Where things live
- Blender: `C:\corsairgarbage\C\Program Files (x86)\Steam\steamapps\common\Blender\blender.exe` (5.2). Use `-b` for builds and renders.
- Myth effects: `C:\Users\lucas\OneDrive\Documents\myth_gamedev\vfx\<effect>_toon\{<effect>_toon.blend, scripts/build.py, scripts/render_sheets.py, render/}`. Add a row to `vfx/README.md`.
- Shared helpers: `vfx/shared/toon_nodes.py` (`tn`):
  - materials: `new_material`, `finish`, `ramp3`, `cel_tone`, `noise`, `mix_rgb`, `object_attr`
  - animation: `key(ob, f, loc=, rot=, scale=, **props)`, `set_interp`, `make_linear`
  - outlines: `add_ink` (solidify inverted hull)
  - glow: `setup_bloom`
  - also: `godot_export.py`, `warrior_rig.py` (player model), `contact_sheet.py`
- Big kits to reuse by exec'ing their helper sections (cut the source at the first station marker, string-replace the station list, `exec` into globals):
  - `vfx/mammon_toon/scripts/build.py`: oil, coins, molten gold, flames, cel puffs, flasks, zone previews, droplets, shards, coats
  - `vfx/nova_blessings_toon/scripts/build.py` (exec with `HELPERS_ONLY=True`): `mesh_obj`, `ico`, `hidden_until`, `ease`, `dissolve_alpha`, `energy`
  - `vfx/mammon_champion_toon/scripts/build.py`: the newest full example. It has the crescent slash, rim afterimages, the BillboardGui-style picker, and status coats on a moving enemy.
- Roblox arena game files: `C:\Users\lucas\ArenaVFX\` (one folder per champion). Another Claude console works there, so never edit its files. Add new folders and files only, with your own mesh prefix.
- The style guide written for the Roblox console: `vfx/notes/roblox_vfx_style_prompt.md`.

## Workflow
1. **Timeline first.** Write the phases with frame numbers before building: wind-up → release (2–3 frames) → impact → linger → fade. Work at 30 fps real time.
2. **One build script per effect** that rebuilds the whole `.blend` from scratch. For a kit, put each ability in its own station: a collection `PREFIX_<Station>`, laid out on a grid, with a key label facing the camera.
3. **Stand-ins:** the hero stand-in faces +X. Enemies are blue-grey stand-ins. Show enemies reacting (flinch = a squash plus a small knock-back), and show statuses on them.
4. **Render contact sheets and LOOK at them before reporting.** Use 12 frames per station, framed on the action (`render_sheets.py -- <out> 480 [names]`). Make extra close-ups for small details such as UI. Expect to fix several things on the first pass. The fails are almost always: flashes too big, effects too heavy or blobby, things too small to read, or bad framing.
5. **Show it in the viewport:** open the GUI on the `.blend` with a startup script that sets the camera view, RENDERED shading and `animation_play`. Leave any Blender window you didn't open alone.
6. **Feedback:**
   - "Quicker": compress all keys toward frame 1 with a speed multiplier.
   - "Softer ending": lengthen only the fade tails.
   - Apply exactly what was asked, nothing extra.
7. **Save a memory note** per effect: the request in the user's words, what was built, the fixes, and the verdict.

## Look rules
- **Hard bands, never gradients.** Use CONSTANT colour ramps and 3–5 bands: white-hot → light → main → dark.
- **Contrast.** Put an ink or oil-black backing, outline or a few dark shards behind bright shapes.
- **Glow only on the white or hottest band.** Glowing every band washes the colours out to pastel.
- **One palette per effect.**
- **Real 3D for hero objects** (projectiles, orbs, waves, the bubble). Flat camera-facing cards only for split-second things: flashes, rings, speed lines.
- **Nothing vanishes.** Everything fades over its last 30–40%. Things may appear instantly; they never disappear instantly. Attack-indicator previews fade in over ~4 frames and out over ~12.
- **Small white flashes,** smaller than the body. Big white balls swallow the effect.
- **Statuses, buffs and auras wrap the character model** as a glowing copy of its silhouette, never an oval around it. Afterimages are rim-only silhouettes (a bright edge over a faint fill), not solid glow blobs.
- **Match the ending to the material:** a bubble pops, it doesn't explode. Basic attacks get small, gentle endings and no baked-in hit effects. On-hit is a separate effect.
- **Use see-through BLENDED alpha.** Dithered alpha looks fizzy.
- **Anime grammar** where it fits: an impact frame, speed lines, motes with tails, shards, echo copies, a crescent slash that shrinks from its tail.

## The user's taste (learned)
- **Liked:**
  - energized over physical; "go crazy" overhauls; jagged over straight
  - tapered streaks with white-hot heads at varied heights
  - cooling cel fire puffs
  - the Mammon theme: gold, coins and black oil with a rainbow sheen
- **Rejected:**
  - tentacle-looking shapes
  - lightning or veins spreading across the ground
  - literal star-shaped flashes
  - charge-ups on instant abilities
  - ground decals on effects that follow the player
  - flat animated shader patterns on a ground disc ("plain textures")
  - flat fire cards
  - rim or edge-highlight lighting
  - plain ovals for buffs
- **Workflow taste:** the user prefers a few clear options to choose from, and quick iterations.

## Exporting
- **Godot (Myth):** `vfx/shared/godot_export.py` → `myth-arpg/assets/vfx/<id>/` → `ToonEffect`. Only edit `myth-arpg` when asked. Godot glow blows bright values to white, so lower emission compared with Blender.
- **Roblox:** see [roblox-export.md](roblox-export.md). Roblox has no custom shaders, so shader looks must be baked into geometry. Colour bands become separate meshes coloured in Lua, outlines become inverted-hull `Ink` meshes, and timed reveals become stage meshes. Always hand over the reference sheets plus a README with per-ability timings, because meshes carry no animation.
