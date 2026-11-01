# Prism Slash in Roblox: two test versions

The Blender Prism Slash, made two ways so they can be compared in Studio. Neither needs the `.glb`.

Open `preview/` first:
- `flipbook_preview.gif` and `flipbook_sheet_on_dark.png` show the flipbook version.
- `beam_preview.gif` and `beam_stages.png` show the Beam version, drawn by a Python twin of the Lua module.

| | **Flipbook** (`flipbook/`) | **Beam** (`beam/`) |
|---|---|---|
| What it is | The Blender render itself, as 16 frames on one ParticleEmitter | The slash shader rebuilt live from Beams with banded textures |
| Looks like Blender | Exactly, including motes, shards, the space cut, the gouge and the impact flash | The crescent, its echoes and the ribbons only. No particles. |
| Resolution | 256 px per frame, a little soft up close | Sharp at any zoom |
| Camera | Always faces the camera, so it looks flat if the camera orbits low | Real 3D path that can lie along the character's swing |
| Cost | 1 particle | ~260 beams for 0.35 s, updated every frame |
| Uploads | 2 images | 9 small images |

The two can also be combined: the Beam crescent, plus a flipbook of only the particles on top. If one version wins, I can make that split.

## Flipbook setup
1. Upload `flipbook/PrismSlash_Flipbook.png` and `PrismSlash_Flipbook_Mirror.png`. Paste their ids into `PrismSlashFlipbook.lua`.
2. Put `PrismSlashFlipbook.lua` in ReplicatedStorage as a ModuleScript. On each client, call `PrismSlashFlipbook.Play(rootPos + Vector3.new(0, 2, 0))`, or add `{ Mirror = true }` for the back-swing.

Details:
- It uses a 4×4 grid in OneShot mode, playing over 0.533 s.
- It uses LightEmission 0, so the ink backing stays dark.
- `SizeStuds` is 14.5, where 1 stud = 1 Blender metre. If it comes out at the wrong scale, tune `SIZE` once.

## Beam setup
1. Upload the 9 images in `beam/textures/`. Paste their ids into `TEX` in `PrismSlashBeam.lua`.
2. Add a `BloomEffect` to Lighting (Intensity ~0.8, Size ~24, Threshold ~0.95). Only the white edge beams are bright enough to bloom.
3. Call `PrismSlashBeam.Play(PrismSlashBeam.FacingCamera(rootPos + Vector3.new(0, 2, 0)))`. To lay the slash along the character's swing, pass your own CFrame: the slash lies in its XY plane, seen from +Z.

**First test, two switches at the top of the module:**
- If the white edge is on the inside of the arc, set `BAND_FLIP = true`.
- If the strips scallop between joints, set `USE_CURVES = false`.

## Regenerating
- **Beam:** run `python beam/make_beam_assets.py`. It rewrites the textures and the previews. If you change its tables, change the copy in the Lua module too.
- **Flipbook:** run `blender -b <myth_gamedev>/vfx/prism_slash_toon/prism_slash_toon.blend -P flipbook/render_frames.py`, then `python flipbook/make_flipbook.py`. The frame dumps from the first step are big (~90 MB) and were deleted after packing.

Palette and timing match `ToonVfxReference/prism_slash/README.md`.
