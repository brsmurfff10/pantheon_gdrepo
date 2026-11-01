-- Offsets + colours for MammonToonMeshes.glb (Import 3D into ReplicatedStorage.VfxMeshes, as MamFx_<Name>),
-- exported by ArenaVFX/MammonToon/export_mammon_toon.py from myth_gamedev/vfx/mammon_champion_toon (Blender).
-- See MammonToon/README.md for what each ability does frame by frame, and sheets/ for the reference renders.
-- O = where each mesh's bounding-box centre sits in its model (Roblox axes, -Z forward, studs).
-- SlashS0..S3: the LMB crescent at four moments of the swing (0 starting, 1 half way, 2 full, 3 tail running
--   out), model origin = Mammon's feet; show S0 -> S1 -> S2 -> S3 one frame each, then fade S3. Each stage is
--   B0..B3 (dark gold -> white edge) over its Ink backing. Sweeps left -> right; for the return swing turn
--   the whole slash 180 degrees about the forward axis (it is flat, so that mirrors it).
-- The rest are single templates centred on their own origin (O = their centre in their own frame).

return {
	Colors = {
		Slash = { {115,82,9}, {255,218,98}, {255,248,216}, {255,255,250} }, -- B0..B3
		SlashInk = {12,8,20}, SlashInkRim = {173,110,226},
		Flame = { {180,75,15}, {255,190,70}, {255,246,215} }, FlameInk = {12,8,14}, -- B0 red-orange, B1 orange, B2 core
		Gold = { {180,128,22}, {255,218,98}, {255,248,216} }, Coin = {255,218,98},
		Oil = {12,10,18}, OilSheen = { {150,80,196}, {57,173,166}, {245,206,107} },
		Potion = { Explosion = {255,145,100}, Poison = {170,255,150}, Slow = {170,226,255} },
		PoisonPuff = { {16,90,60}, {170,240,180}, {232,255,205} }, FrostPuff = { {160,220,255}, {242,250,255} },
		BlastPuff = { {200,10,25}, {255,145,95}, {255,226,170} }, Ink = {12,8,4},
	},
	Meshes = {
		SlashS0B1 = { O = { -1.71,1.254,-1.134 } },
		SlashS0B2 = { O = { -1.351,1.258,-1.842 } },
		SlashS0B3 = { O = { -1.497,1.262,-2.079 } },
		SlashS0Ink = { O = { -1.621,1.22,-1.737 } },
		SlashS1B0 = { O = { -2.242,1.25,-1.512 } },
		SlashS1B1 = { O = { -0.874,1.254,-2.194 } },
		SlashS1B2 = { O = { 0.137,1.258,-2.05 } },
		SlashS1B3 = { O = { 0.541,1.262,-2.353 } },
		SlashS1Ink = { O = { -0.544,1.22,-1.952 } },
		SlashS2B0 = { O = { -0.397,1.25,-2.605 } },
		SlashS2B1 = { O = { 0.856,1.254,-1.743 } },
		SlashS2B2 = { O = { 1.922,1.258,-1.609 } },
		SlashS2B3 = { O = { 1.938,1.262,-1.601 } },
		SlashS2Ink = { O = { 0.557,1.22,-1.924 } },
		SlashS3B0 = { O = { 1.67,1.25,-2.136 } },
		SlashS3B1 = { O = { 2.043,1.254,-1.541 } },
		SlashS3B2 = { O = { 2.573,1.258,-1.067 } },
		SlashS3Ink = { O = { 1.742,1.22,-1.808 } },
		FlaskGlass = { O = { 0,0.3,0 } },
		FlaskInk = { O = { 0,0.313,0 } },
		FlaskLiquid = { O = { 0,0.21,0 } },
		FlaskCap = { O = { 0,0,0 } },
		Puff = { O = { 0.014,0.014,0.012 } },
		PuffInk = { O = { 0.014,0.014,0.012 } },
		Glob = { O = { -0.009,0.002,0.045 } },
		GlobInk = { O = { -0.009,0.002,0.046 } },
		Coin = { O = { 0,0,0 } },
		CoinInk = { O = { 0,0,0 } },
		Crystal = { O = { -0.019,0.5,0 } },
		CrystalInk = { O = { -0.02,0.503,0 } },
		Pedestal = { O = { 0.004,0.08,-0.034 } },
		PedestalInk = { O = { 0.003,0.08,-0.034 } },
		Puddle = { O = { 0.044,0,0.1 } },
		PuddleRim = { O = { 0.046,0,0.106 } },
		FlameInk = { O = { 0,0.53,-0.03 } },
		FlameB0 = { O = { 0,0.5,0 } },
		FlameB1 = { O = { 0,0.38,0.01 } },
		FlameB2 = { O = { 0,0.24,0.02 } },
		Spark = { O = { 0,0,0 } },
		Shard = { O = { 0.015,0.06,0 } },
	},
}
