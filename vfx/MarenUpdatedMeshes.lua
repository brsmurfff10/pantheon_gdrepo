-- Offsets for MarenUpdatedMeshes.glb (Import 3D into ReplicatedStorage.VfxMeshes, as MarenFx_<Name>),
-- exported by export_maren_updated.py from the Myth Blender effects Bubble Shot (vfx/bubble_shot_toon) and
-- Tidal Burst (vfx/tidal_wave_toon). O is where each mesh's bounding-box centre sits in its model (Roblox axes,
-- -Z forward, studs).
-- BubbleShot*: model origin = the bubble's centre, flying toward -Z. BubbleShot (body, radius 0.55),
--   BubbleShotInk (inverted-hull outline), BubbleShotShine (2 glint patches, upper-left toward the camera),
--   BubbleTail / BubbleTailCore / BubbleTailInk (the tapered water tail trailing +Z behind it).
--   Ink pieces are inverted hulls: keep the body they outline mostly opaque (Transparency <= ~0.2), or the
--   hull's dark inside shows through it. For a glassier bubble drop BubbleShotInk and use a Highlight outline.
--   BubbleTear1, BubbleTear2 (+Rim, both two-sided, no Ink): the pop - the film with a growing hole torn from the front-top,
--   and its foam rim. Swap body -> Tear1 -> Tear2 -> gone over ~1.5 frames at end of range, no explosion.
-- TideWallB0..B3: the curling wave wall at full size (radius 7, crest 1.9), origin = caster's feet;
--   B0 blue base .. B3 foam lip. Scale it out from ~0.06 to 1 (height lags, then collapses) for the push.
-- TideSheetB0..B3: flat banded water sheet under the wave (B3 at the leading edge).
-- TideSpout: one splash-crown spout (crossed lenses) standing up +Y from its base; tilt outward.
-- Colours (ocean kit): FOAM 255,255,255  AQUA 149,255,242  CYAN 39,207,255  BLUE 0,124,231
--   DEEP 0,63,153  INK 0,20,56. B0 BLUE, B1 CYAN, B2 AQUA, B3 FOAM; *Ink INK; Shine/Rim FOAM.

return {
	Meshes = {
		BubbleShot = { O = { 0,0,0 } },
		BubbleShotInk = { O = { 0,0,0 } },
		BubbleShotShine = { O = { -0.003,0.238,0.326 } },
		BubbleTail = { O = { 0,0,1.462 } },
		BubbleTailCore = { O = { 0,0,1.212 } },
		BubbleTailInk = { O = { 0,0,1.472 } },
		BubbleTear1 = { O = { -0.012,-0.082,0.037 } },
		BubbleTear1Rim = { O = { 0.024,0.063,-0.043 } },
		BubbleTear2 = { O = { -0.13,-0.28,0.204 } },
		BubbleTear2Rim = { O = { -0.092,-0.212,0.145 } },
		TideWallB0 = { O = { 0.114,1.366,-0.062 } },
		TideWallB1 = { O = { 0.059,1.805,0.008 } },
		TideWallB2 = { O = { 0.04,1.597,-0.006 } },
		TideWallB3 = { O = { 0.031,1.346,-0.035 } },
		TideSheetB0 = { O = { 0.004,0.015,-0.056 } },
		TideSheetB1 = { O = { 0.022,0.017,-0.097 } },
		TideSheetB2 = { O = { 0.059,0.019,0.041 } },
		TideSheetB3 = { O = { 0,0.021,0 } },
		TideSpout = { O = { 0,1,0 } },
	},
}
