# Toon VFX reference pack

Everything needed to build combat VFX in the house style: stylized anime/toon effects, fast and snappy, with hard colour bands, ink contrast, glow only on the hottest edge, and soft fade-outs. These effects were designed in Blender and approved. Match them.

**Start here:**
1. `style/roblox_vfx_style_prompt.md`: **the style guide.**
   - the look rules
   - the two palettes (ocean, prism)
   - how each technique maps to Roblox (Neon + Bloom, banded meshes, Beams, ParticleEmitters, Highlights, tweens)
   - reference recipes for four effects
   - how to work
2. `prism_slash/`: **the anime slash.**
   - the reference renders
   - `PrismSlashMeshes.glb` (the crescent baked into 5 stages × layers × colours)
   - the `.lua` with offsets and colours
   - a README with the full timeline
3. `example_mammon/`: **a full champion kit as an example of the whole pipeline.**
   - six abilities: sheets, `MammonToonMeshes.glb` + `.lua`, and a README with per-ability timings and what to build without meshes
   - Its meshes are also imported from `ArenaVFX/MammonToonMeshes.glb` (prefix `MamFx_`). Don't import both copies.
4. `style/roblox_export_method.md`: how Blender effects become Roblox meshes:
   - axis conversion
   - band meshes + `Ink` outline hulls
   - staged meshes for animated reveals
   - checking the file
   - the handover package
5. `style/toon_vfx_workflow.md`: the Blender-side workflow and the taste learned from the user (what they liked and what they rejected). The paths in it point at the Myth project on this PC.

**Core rules (short version):**
- **Bands, not gradients.** Use 3–5 flat colour layers, from white-hot down to dark.
- **Dark behind bright.** Put an ink or oil backing, an outline, or a few dark shards behind bright shapes.
- **Only the white edge glows hard.** Colour bands stay saturated.
- **One palette per effect.** Hot colours at the head or impact, cool colours at the tail.
- **Real 3D for things the player tracks** (projectiles, orbs, waves). Flat cards only for split-second flashes, rings and lines.
- **The main motion takes 2–3 frames,** easing out (Exponential/Back Out).
- **Nothing vanishes.** Fade out over the last 30–40% of life.
- **White flashes stay smaller than the body.**
- **Statuses and buffs wrap the character's own silhouette,** never an oval around it.
- **Endings match the material:** bubbles pop, oil splats, gold shatters. Basic attacks stay small.
