-- Offsets + colours for PlutusToonMeshes.glb (Import 3D into ReplicatedStorage.VfxMeshes, as PlcFx_<Name>),
-- exported by ArenaVFX/PlutusToon/export_plutus_toon.py from myth_gamedev/vfx/plutus_champion_toon (Blender).
-- See PlutusToon/README.md for every ability beat by beat, and sheets/ for the reference renders.
-- O = where each mesh's bounding-box centre sits in its model (Roblox axes, -Z forward, studs).
-- CleaveS0..S3: the LMB crescent at four moments of the swing (model origin = Plutus' feet, 0.3 ahead); show
--   S0 -> S1 -> S2 -> S3 one frame each, then fade S3. Each stage = B0..B3 (sapphire -> white edge) over Ink.
-- Everything else is a template centred on its own origin. Colours are sRGB 0-255; 'Neon' = glows.

return {
	Colors = {
		Cleave = { {56,89,170}, {108,196,249}, {203,249,255}, {255,255,255} }, -- B0..B3 (B3 Neon)
		CleaveEcho = { {97,48,149}, {173,111,237}, {229,203,255}, {255,255,255} }, -- the violet echo: CleaveS* at 0.82 scale
		CleaveInk = {44,29,63}, CleaveInkRim = {179,124,231},
		Crystal = { {39,89,153}, {89,200,255}, {241,255,255} }, -- dark, main, light (SmoothPlastic + a Neon core)
		CrystalViolet = { {75,39,134}, {173,124,249}, {241,231,255} },
		Core = {241,253,255}, Ink = {29,25,39},
		Stone = { {75,72,75}, {149,144,142}, {203,199,194} },
		Gems = { Ruby = {249,80,124}, Emerald = {89,237,160}, Sapphire = {108,149,255}, Topaz = {255,218,89} },
		Trail = { {80,137,225}, {137,231,255}, {255,255,255} }, -- tail -> head
		TrailViolet = { {124,63,188}, {196,137,255}, {246,237,255} },
		Flash = {179,243,255}, Ring = {203,249,255}, RingPale = {237,252,255},
		Aura = { Hem = {231,255,179}, Wall = {196,97,231}, Crown = {170,80,203}, Edge = {225,255,170}, Fill = {170,80,203}, Pulse = {231,255,179} },
		AuraTransparency = { Hem = 0.1, Wall = 0.76, Crown = 0.86, Edge = 0.15, Fill = 0.95, Pulse = 0.3 },
		ShieldCoat = {196,246,255}, StunCoat = {179,237,255}, HexCoat = {203,118,249}, HexGlowPlutus = {203,255,160},
		HexMote = {218,255,149}, HexMoteDeep = {203,108,237},
	},
	Meshes = {
		CleaveS0B1 = { O = { -1.285,1.204,-0.938 } },
		CleaveS0B2 = { O = { -1.017,1.208,-1.473 } },
		CleaveS0B3 = { O = { -1.118,1.212,-1.618 } },
		CleaveS0Ink = { O = { -1.208,1.17,-1.364 } },
		CleaveS1B0 = { O = { -1.667,1.2,-1.201 } },
		CleaveS1B1 = { O = { -0.636,1.204,-1.732 } },
		CleaveS1B2 = { O = { 0.115,1.208,-1.625 } },
		CleaveS1B3 = { O = { 0.4,1.212,-1.841 } },
		CleaveS1Ink = { O = { -0.403,1.17,-1.524 } },
		CleaveS2B0 = { O = { -0.297,1.2,-2.029 } },
		CleaveS2B1 = { O = { 0.636,1.204,-1.369 } },
		CleaveS2B2 = { O = { 1.424,1.208,-1.27 } },
		CleaveS2B3 = { O = { 1.437,1.212,-1.264 } },
		CleaveS2Ink = { O = { 0.413,1.17,-1.504 } },
		CleaveS3B0 = { O = { 1.243,1.2,-1.665 } },
		CleaveS3B1 = { O = { 1.516,1.204,-1.22 } },
		CleaveS3B2 = { O = { 1.908,1.208,-0.868 } },
		CleaveS3Ink = { O = { 1.291,1.17,-1.417 } },
		Shard = { O = { 0,0,-0.188 } },
		ShardInk = { O = { 0,0,-0.188 } },
		ShardCore = { O = { 0,0,-0.093 } },
		Lance = { O = { 0,0,-0.375 } },
		LanceInk = { O = { 0,0,-0.375 } },
		LanceCore = { O = { 0,0,-0.225 } },
		Crystal = { O = { 0,0.5,0 } },
		CrystalInk = { O = { 0,0.503,0 } },
		Pillar = { O = { 0,1.212,0 } },
		PillarInk = { O = { 0,1.213,0 } },
		Gem = { O = { 0,-0.165,0 } },
		GemInk = { O = { 0,-0.166,0 } },
		Slab = { O = { -0.002,0.072,-0.008 } },
		SlabInk = { O = { -0.002,0.071,-0.007 } },
		Slab2 = { O = { 0,0.084,-0.002 } },
		Slab2Ink = { O = { 0,0.086,-0.002 } },
		Rock = { O = { 0.028,0.02,0.114 } },
		RockInk = { O = { 0.028,0.02,0.114 } },
		Band = { O = { 0,0.14,0 } },
		BandInk = { O = { 0,0.14,0 } },
		Spark = { O = { 0,0,0 } },
		Chip = { O = { 0.015,0.06,0 } },
		Ring = { O = { 0,0,0 } },
		PulseRing = { O = { 0,0,0 } },
		AuraHem = { O = { 0,0.07,0 } },
		AuraWall = { O = { 0,0.481,0 } },
		AuraCrown = { O = { 0,1.184,0 } },
		AuraEdge = { O = { 0,0,0 } },
		AuraFill = { O = { 0,0,0 } },
	},
}
