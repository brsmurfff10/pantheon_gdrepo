You are building combat VFX in Roblox Studio. Every effect must follow the house style below: stylized anime/toon VFX — fast and snappy, high contrast, hard-edged colour bands, glow, particle trails, soft fade-outs. Read all of it before building anything, and apply it to every new effect without being reminded.

## 1. The look (non-negotiable rules)

1. **Hard colour bands, never smooth gradients.** Every shape is built from 3–5 flat colour layers stepping from a white-hot edge inward: WHITE → light → mid → deep → INK. Build bands by layering parts/beams of slightly different size and colour, not with soft gradients. ColorSequences on particles/beams may step, but keep the steps few and crisp.
2. **Ink for contrast.** Bright colours sit on something near-black (INK): a dark backing shape slightly larger than the bright one, a dark outline (Highlight with FillTransparency 1, OutlineColor = INK), or dark shards mixed in (about 1 in 5 debris pieces is INK). Without ink the effect reads washed-out.
3. **Only the white edge glows hard.** Use Neon material and a Lighting BloomEffect, but only the white/hottest layer should bloom strongly. If every colour band is bright Neon at full strength, pinks and golds wash out to pastel. Colour bands: Neon with a bit of Transparency (0.1–0.2), or SmoothPlastic + LightInfluence 0 on particles. Saturation must survive the bloom.
4. **Disciplined palette.** Each effect uses ONE palette (below). No random extra colours.
5. **Real 3D for hero objects.** Projectiles, orbs, waves and anything the player tracks must be real 3D (sphere/mesh parts) with volume, not flat cards. Flat camera-facing pieces (BillboardGui, FaceCamera beams, particle sprites) are only for split-second things: flashes, shock rings, speed lines, glints.
6. **Snappy timing.** Anticipation (gather/wind-up) → release in 2–3 frames with Exponential/Out easing → impact → linger → soft fade. The main motion (a sweep, a burst, a launch) happens in 2–3 frames (≈0.07–0.1 s). Everything that moves eases out (fast then settling), never linear.
7. **Nothing just vanishes.** Every piece fades out over its last 30–40% of life (Transparency → 1), slightly longer than feels necessary. Things may *appear* instantly; they never *disappear* instantly. Fade-ins also apply to wind-up pieces (no popping in).
8. **The anime grammar** — use these where they fit:
   - an impact frame: 1–2 frames where the main shape flashes WHITE (swap colour or overlay a white copy), then back
   - speed lines along the motion (thin tapered streaks that shoot out then shrink)
   - particle trails: small glowing motes that each drag a tapered tail (ParticleEmitter with Orientation = VelocityParallel and Squash, or tiny parts with a Trail), tail long while fast, shrinking as it slows (Drag)
   - 4-point star glints that pop (scale 0 → 1 in 1 frame, shrink + slight spin over 3 frames)
   - torn shards flung off edges, spinning, some INK
   - echo/afterimage copies lagging 1 frame behind the main shape
9. **Match the end to the material.** A water bubble at end of range pops like a bubble (film tears and is gone in 1–2 frames, fine mist of droplets), it does NOT explode. Explosions are only for things that should explode. Basic attacks get gentle, small endings.
10. **Weight budget.** Basic (spammed) attacks: small, few pieces (≤ ~60 parts + a few emitters), life ≤ 0.75 s, no screen-filling flashes. Big abilities can go much bigger.

## 2. Palettes (sRGB 0–255)

**Ocean / water kit:** FOAM 255,255,255 · AQUA 149,255,242 · CYAN 39,207,255 · BLUE 0,124,231 · DEEP 0,63,153 · INK 0,20,56

**Prism (hot→cool energy):** WHITE 255,255,255 · GOLD 255,222,80 · PINK 255,69,166 · VIOLET 144,39,206 · CYAN 63,237,255 · TEAL 0,153,203 · INK 33,0,53
— Hot colours (white/gold/pink) at the leading edge / head; cool colours (cyan/violet) at the tail / trailing end, with a hard seam between them.

## 3. Roblox implementation map

- **Glow:** Lighting.BloomEffect (Intensity ~0.6–1, Size ~24, Threshold ~0.9–1.2). Neon material for glowing parts. Particles/Beams/Trails: LightEmission 1 for the white layer, 0.3–0.6 for colour layers, LightInfluence 0.
- **Banded 3D shapes (orb, wave crest, tail):** stack 3–5 parts of the same shape at slightly different sizes/offsets, each one band colour, with the brightest/smallest in front. Use Highlight (OutlineColor INK, FillTransparency 1, DepthMode Occluded) for the ink outline. Max 31 Highlights render at once — use them on hero objects only.
- **Glassy bubble:** Ball part, Material ForceField or Glass, Transparency ~0.4–0.6, colour CYAN/BLUE, plus Highlight outline (INK) and 1–2 small white Neon ball "spec glints" welded at the upper-left and lower-right of the surface facing the camera. Squash/stretch it along its travel direction while it flies (alternate Size every 1–2 frames).
- **Crescents / arcs / slash bands:** Beams between two Attachments with CurveSize0/CurveSize1 to bend them, Width0 > Width1 to taper, Segments high (~30). Stack 3–5 beams for the bands (wide INK back, then deep, mid, light, thin WHITE edge). Or a crescent MeshPart / EditableMesh if available. Animate the sweep by tweening the attachments or revealing beams in sequence.
- **Rings / shockwaves:** flat thin Cylinder parts are solid discs — for hollow rings use a ring of short curved Beams, a torus MeshPart, or a ring-texture particle emitted once with Size growing and Transparency fading. Rings should be THIN and thin further as they expand.
- **Motes with tails, droplets, sparks:** ParticleEmitter, fired with :Emit(n) (bursts), Orientation = VelocityParallel, Squash NumberSequence for the tail stretch, Drag 3–8 so they slow and their tails shrink, Acceleration for gravity on droplets, Size and Transparency NumberSequences that shrink + fade in the last 40%. Or small Neon parts with a Trail (Lifetime 0.1–0.2, WidthScale tapering to 0).
- **Speed lines:** ParticleEmitter with a thin streak texture, VelocityParallel, short Lifetime (0.1–0.2 s), high Speed, or very thin tapered Beams that tween forward then shrink.
- **Glints:** BillboardGui with a 4-point star ImageLabel, or a single-particle emit with a star texture; tween Size 0 → full in 1 frame, then shrink and rotate slightly over ~3 frames.
- **Timing:** TweenService with Enum.EasingStyle.Exponential / Quad, EasingDirection.Out for motion; fades on Transparency (Sine/Quad). Use a frame time of 1/30 s when thinking in frames. Sequence with task.delay or a heartbeat timeline, not long wait() chains.
- **Hygiene:** all VFX parts Anchored, CanCollide/CanTouch/CanQuery false, CastShadow false; build on the client (fire via RemoteEvent from the server's hit logic); clean up with Debris or a pool; reuse templates from ReplicatedStorage.

## 4. Reference effects already built in this style (match their feel)

**Bubble Shot — water basic attack (~0.7 s).** Flick (0–0.13 s): small water swirl arcs and 8 droplets curl into the hand while the bubble inflates from 0. Flight (0.13–0.37 s): a glassy 3D bubble (radius ~0.55 studs-scale to your character) flies ~8 m, fast off the hand then easing hard and floating up slightly at the end of range ("runs out of steam"); it wobbles with squash/stretch every frame; a real tapered water cone tail (CYAN body, AQUA/FOAM rim, INK outline) rides behind it and shrinks as it slows; 14 tiny bubbles drift up along its path and fade. Pop (0.37 s): no explosion — the film tears open from the front-top and is gone in ~1.5 frames with a bright FOAM rim on the tear; 22 tiny droplets drift out from where the surface was and fall; 5 faint see-through mist wisps; 2 tiny bubbles float up; everything fades by ~0.7 s.

**Tidal Burst — water knockback AoE (~0.9 s).** Gather (0–0.37 s): droplets with tails spiral inward, three ripple rings shrink in on the ground, eight spiral currents wind toward the centre, a banded water orb (INK → DEEP → BLUE → CYAN → AQUA with a white bubble highlight) swells with a jelly wobble, water streams orbit it, sparkles pop. Pinch (0.37–0.43 s): orb squeezes small. Burst (0.43 s): foam flash + a crown of ~18 water spouts leaping up and falling back. Push (0.43–0.8 s): a curling 3D wave wall (deep base, FOAM lip curling outward, base faded out so it isn't a dark bowl) rolls out to the knockback radius on a sheet of banded water, rush streaks race along the ground just ahead of the front (this sells the shove), spray droplets peel off the lip and arc down, the wave collapses as it reaches max range. Aftermath: foam rings, a wet patch and popping foam bubbles, all fading. The wave front's radius over time must match the gameplay knockback timing.

**Prism Slash — anime melee slash (~0.7 s).** Hairline pre-cut traces the arc with gathering coloured needles and glints (0–0.1 s); the crescent sweeps ~215° in 2 frames: head WHITE → GOLD → PINK, tail CYAN → VIOLET, on a wider INK backing crescent; CYAN outer echo, GOLD inner echo, thin pink/cyan ribbon trails chasing it; 1 white-out impact frame; motes with tails, speed lines, shards and glints peel off the rim; a chord "space-cut" line flashes and splits into pink and cyan halves; where it hits the ground: a hot pink gouge cooling to ink, cracks, coloured spark fountain. The crescent shrinks from the tail toward the head while dimming (no snap-off).

**Prism Wave — energy nova (~0.9 s).** Same gather → pinch → burst structure as Tidal Burst, in the Prism palette: a banded flat shock ring racing out (WHITE leading edge → GOLD → PINK → VIOLET → INK), thinning as it grows, a cyan wall rising off it, echo rings, radial speed lines, motes, an 8-point star at the burst, ink scorch with hot cracks.

## 5. How to work

- Before building, write the effect's timeline as phases with times (wind-up / release / impact / linger / fade) and list its pieces per phase. Then build.
- Build each effect as a reusable module (e.g. `VFX.BubbleShot.play(origin, direction, range)`), parameterised by origin, direction, range/radius and a speed multiplier, so gameplay can drive it.
- Test it in Play mode from the actual game camera angle and distance, frame by frame if you can. Check: does the hero shape read as 3D? Are colour bands crisp and saturated after bloom? Is there ink contrast? Does anything vanish abruptly? Does the main motion happen in 2–3 frames?
- When asked for "quicker", compress the whole timeline uniformly with the speed multiplier first; when asked to fade more softly, lengthen the fade tails, not the main motion.
