# Prism Slash: anime crescent slash (reference effect)

One big, fast anime slash in hot-to-cool colour with high contrast. It's the template for any melee slash in this style. See `renders/`:
- `hero_05.png`, `hero_08.png`: the Blender render mid-swing
- `prism_slash_sheet.png`: the whole effect frame by frame
- `baked_stages_S0-S4.png`: the exported meshes, coloured from the `.lua`

## Files
- `PrismSlashMeshes.glb`: Import 3D into `ReplicatedStorage.VfxMeshes`. The meshes come in as `PrismFx_S<stage><Layer><Colour>`.
- `PrismSlashMeshes.lua`: per-mesh offsets `O`, `Colors` (sRGB) and `StageTimes`.
- `export_prism_slash.py`: regenerates both. Run `blender -b --factory-startup -P export_prism_slash.py`.
- `blender_build.py`: the original Blender build, the source of truth for every detail below.

## How the crescent is built (and why it's staged)
In Blender the crescent is a shader. A head/tail window sweeps along the arc, the colour is cut into hard bands across it, and a hard seam switches the cool tail to the hot head. Roblox can't run shaders, so each layer is baked into real geometry at **5 moments** (S0–S4), with **one mesh per colour**. Show one stage at a time.

| Stage | Time after the press | Moment |
|---|---|---|
| S0 | 0.065 s | head rising, a third of the way round |
| S1 | 0.087 s | half way |
| S2 | 0.108 s | full arc. Flash the main crescent white for 1–2 frames here (the impact frame) |
| S3 | 0.163 s | the tail is eating it from the start |
| S4 | 0.206 s | nearly gone. Fade the last stage's Transparency to 1 over ~0.1 s, never cut it |

Layers, back to front:

| Layer | Colours | Notes |
|---|---|---|
| `Shadow` | Ink, Violet | Wide ink backing with a violet lip: the contrast. SmoothPlastic. |
| `Outer` | Cyan, Teal, Violet, Ink | Cyan echo, 1 frame behind the head |
| `Main` | White, Gold, Pink, Violet, Ink (head) / White, Cyan, Teal, Violet, Ink (tail) | Bands from the outer edge in; a hard seam where it turns hot |
| `Inner` | White, Gold, Pink | Gold echo inside, half a frame ahead |
| `RibPink`, `RibCyan`, `RibInner` | thin ribbons | Chase the head and linger longest |

**Materials:**
- **White:** Neon, so it blooms (Lighting BloomEffect with Intensity ~0.8, Size ~24, Threshold ~1).
- **Coloured bands:** Neon at Transparency 0.1–0.2, so they stay saturated instead of washing out to pastel.
- **Ink:** SmoothPlastic.

**Placement:**
- The model origin is the slash pivot. Put it ~2 studs above the attacker's feet.
- The slash lies in the XY plane facing +Z, with its outer edge cupped back. Turn it to face the camera.
- In Blender it is pitched 40° toward the camera and rolled -20° so it reads diagonal. It sweeps from upper-left, over the top, to lower-right.
- Scale it to your rig: the arc's radius is ~4–5 studs in the export.

## Everything else in the effect (build these from parts/particles)
Times in seconds after the press (Blender frame f → (f−1) × 0.65 / 30):

| Time | What |
|---|---|
| 0–0.065 | **Wind-up.** A thin white/gold hairline traces the arc. Coloured needles (thin diamonds) gather toward it. 4-point star glints pop on it (scale 0→1 in 1 frame, shrink + spin over 3). |
| 0.065–0.13 | **Sweep.** Crescent stages S0→S2 (above). One white impact frame on the crescents. |
| 0.09–0.37 | **Particle trails.** Glowing motes thrown off the rim along the swing, each with a tapered tail that shrinks as it slows. Use a ParticleEmitter with `:Emit()`, Orientation = VelocityParallel, Squash for the stretch, Drag 4–8. Colours follow the arc: cool where the swing started, hot where it ends. Also speed lines, torn shards (about 1 in 5 ink), and twinkling glints. |
| 0.09–0.33 | **Space cut.** A straight chord line flashes across the arc, then splits into a pink half and a cyan half that slide apart with ink between them. |
| 0.11–0.5 | **Impact at the end of the swing.** A needle burst, colour impact arcs, and where the slash bites the ground: a hot pink gouge cooling to ink, side cracks, ground streaks, a fountain of spark trails. |
| until ~0.63 | Everything fades out (Transparency → 1). Nothing pops off. |

Palette (sRGB): White 255,255,255 · Gold 255,221,80 · Pink 255,69,166 · Violet 144,39,206 · Cyan 63,237,255 · Teal 0,153,203 · Ink 33,0,53. Hot colours (white, gold, pink) sit at the head and the end of the swing; cool colours (cyan, violet) at the tail.
