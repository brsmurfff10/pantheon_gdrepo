class_name MarenFx
extends RefCounted
## Maren's kit in the toon style approved in Blender (ArenaVFX/Maren/maren_kit.blend), rebuilt from the same
## meshes (MarenFx_ library; the foam cloud, impact star, ring, orb and plus are borrowed from LioraFx_).
## Port of MarenFx.module.lua (+ MarenMeshes offsets, MarenWaveMeshes). Every solid piece carries an ink
## outline: the "<Name>Ink" hull, inside out and single-sided, so only its rim shows. Each mesh is centred
## on its bounding box; its O offset puts the model origin (a wave's centre, a geyser's base) back.
##
## Colour follows the Blender materials: toon pieces (drops, ropes, billows, foam) are lit SmoothPlastic;
## the breaking-wave water is unlit and banded up its height ("<Name>B0".."B3" band meshes in Neon); the
## whirlpool's basin is banded in rings. Glowing pieces (bubbles, the shock dome) are translucent Neon with
## a fresnel rim twin (Roblox's ForceField); the Riptide dome is glass. Wet ground is the caustic web.
## Over the solid pieces runs an anime layer of additive sprites; big hits add punch: hit-stop on the
## effect clock, camera shake and a brief brightness pop.
##
##   Tide Orb (LMB)        new_cast("Orb"); spawn/move/finish: a wobbling bubble; heal burst or splash
##   Undertow (RMB)        new_cast("Undertow"): water swirling in; undertow: the Bold Cartoon wave
##   Surf (SPACE)          surf: a board of water under a curling wave; haste_stream: skating on water
##   Riptide Bubble (Q)    new_dome / dome_hit: a geyser falling back into a dome; bursts when it ends
##   Whirlpool (E)         whirlpool (opens, spins up, collapses), whirlpool_burst; stun_bubbles
##   High Tide (R)         new_cast("Tide"): ropes spiral into an orb; high_tide: crown, petals, shock dome
## Every effect runs on the module's own clock (time_scale, set_time_scale, advance), as in Luau.

const PREFIX := "MarenFx_"
const LIORA_PREFIX := "LioraFx_"

const FLARE := "rbxassetid://130671782879476" # glint
const TRAIL := "rbxassetid://79626073838039"
const CAUSTIC := "rbxassetid://137692909234871" # textures/caustic.png
# The anime layer's sprites (white; tinted by each emitter).
const SPARKLE := "rbxassetid://139504827476109" # four-point star
const SOFT := "rbxassetid://111795129603891" # soft round glow
const STREAK := "rbxassetid://139144218791860" # speed line, long along its width
# A streak is drawn along its motion (VelocityParallel); a negative Squash stretches it (about 4.8 x Size long).
const STREAK_SQUASH := -2.0
const STREAK_LENGTH := 4.8
const SHOCK := "rbxassetid://134389549587360" # shockwave ring (edge at 80% of its half-width)
const BUBBLE_SPRITE := "rbxassetid://104498315622659"

const WHITE := Color(1, 1, 1)
const INK := Color8(10, 18, 28)
const WATER := Color8(70, 170, 225) # lit toon water
const WATER_LIGHT := Color8(150, 228, 255)
const GLOW := Color8(70, 140, 175) # translucent Neon bubbles
const RIM := Color8(180, 245, 255) # their rims
const BUBBLE := Color8(120, 205, 255) # the Riptide dome's glass
const FOAM := Color8(225, 245, 255)
const HEAL := Color8(90, 240, 175)

# The wave material's bands, deep to foam: three Neon water bands and a lit white foam lip.
const NEON := "Neon"
const LIT := "SmoothPlastic"
const WAVE_BANDS := [Color8(60, 95, 120), Color8(88, 128, 148), Color8(122, 156, 170), Color8(240, 250, 255)]
# The basin's rings from the eye out (darkened in steps toward the centre).
const BASIN_BANDS := [Color8(14, 52, 150), Color8(22, 112, 215), Color8(45, 170, 250), Color8(110, 215, 255)]
# Meshes exported in colour bands, with each band's colour and material.
const BANDED := {
	"Crown": {"Colors": WAVE_BANDS, "Materials": [NEON, NEON, NEON, LIT]},
	"WaveSmall": {"Colors": WAVE_BANDS, "Materials": [NEON, NEON, NEON, LIT]},
	"Crest": {"Colors": WAVE_BANDS, "Materials": [NEON, NEON, NEON, LIT]},
	"Barrel": {"Colors": WAVE_BANDS, "Materials": [NEON, NEON, NEON, LIT]},
	"Petal": {"Colors": WAVE_BANDS, "Materials": [NEON, NEON, NEON, LIT]},
	"Column": {"Colors": WAVE_BANDS, "Materials": [NEON, NEON, NEON, LIT]},
	"Basin": {"Colors": BASIN_BANDS, "Materials": [LIT, LIT, LIT, LIT]},
}

const GRAVITY := 22.0 # studs/s^2 for lobbed drops (the kit's)
const UP := Vector3.UP

# Meshes borrowed from Liora's kit (LioraFx_*).
const BORROWED := ["Cloud", "CloudInk", "Impact", "Ring", "Orb", "Plus", "PlusInk"]

# MIRRORED_IMPORT (Luau) compensated a Roblox import mirroring of the spiral meshes; the Godot geometry
# comes from the correct vertex data, so no offset is mirrored here.

# MarenMeshes O offsets (from MarenMeshes/Part1..5): where each mesh's bounding-box centre sits in its model.
const OFFSETS := {
	"Drop": Vector3(0.0, 0.0, 0.14),
	"DropInk": Vector3(0.0, 0.0, 0.14),
	"Jet": Vector3(0.0, 0.0, 1.09),
	"JetInk": Vector3(0.0, 0.0, 1.09),
	"Crown": Vector3(0.0, 0.5, 0.0),
	"CrownInk": Vector3(0.0, 0.533, 0.0),
	"CrownB0": Vector3(0.0, 0.15, 0.0),
	"CrownB1": Vector3(0.0, 0.46, 0.0),
	"CrownB2": Vector3(0.0, 0.73, 0.0),
	"CrownB3": Vector3(0.0, 0.92, 0.0),
	"WaveSmall": Vector3(0.0, 0.66, -1.2),
	"WaveSmallInk": Vector3(0.0, 0.666, -1.205),
	"WaveSmallB0": Vector3(0.0, 0.205, -1.06),
	"WaveSmallB1": Vector3(0.0, 0.608, -1.074),
	"WaveSmallB2": Vector3(0.0, 0.959, -1.294),
	"WaveSmallB3": Vector3(0.0, 1.206, -1.42),
	"Crest": Vector3(0.0, 1.51, -0.162),
	"CrestInk": Vector3(0.0, 1.518, -0.169),
	"CrestB0": Vector3(0.0, 0.46, 0.065),
	"CrestB1": Vector3(0.0, 1.39, -0.065),
	"CrestB2": Vector3(0.0, 2.2, -0.316),
	"CrestB3": Vector3(0.0, 2.77, -0.521),
	"Surge": Vector3(0.0, 0.235, -0.25),
	"SurgeInk": Vector3(0.0, 0.243, -0.252),
	"Barrel": Vector3(0.0, 2.21, -3.073),
	"BarrelInk": Vector3(0.0, 2.219, -3.079),
	"BarrelB0": Vector3(0.0, 0.67, -2.758),
	"BarrelB1": Vector3(0.0, 2.034, -2.783),
	"BarrelB2": Vector3(0.0, 3.222, -3.364),
	"BarrelB3": Vector3(0.0, 4.058, -3.701),
	"Board": Vector3(0.0, 0.0, 0.575),
	"BoardInk": Vector3(0.0, 0.0, 0.575),
	"Petal": Vector3(0.0, 0.86, -0.036),
	"PetalInk": Vector3(0.0, 0.868, -0.041),
	"PetalB0": Vector3(0.0, 0.265, 0.095),
	"PetalB1": Vector3(0.0, 0.792, 0.057),
	"PetalB2": Vector3(0.0, 1.251, -0.181),
	"PetalB3": Vector3(0.0, 1.574, -0.3),
	"Column": Vector3(0.0, 1.9, 0.0),
	"ColumnInk": Vector3(0.0, 1.914, 0.0),
	"ColumnB0": Vector3(0.0, 0.57, 0.0),
	"ColumnB1": Vector3(0.0, 1.748, 0.0),
	"ColumnB2": Vector3(0.0, 2.774, 0.0),
	"ColumnB3": Vector3(0.0, 3.496, 0.0),
	"OrbWater": Vector3(0.0, 0.0, 0.0),
	"OrbWaterInk": Vector3(0.0, 0.0, 0.0),
	"Rope0": Vector3(0.34, 3.405, -0.344),
	"Rope0Ink": Vector3(0.337, 3.403, -0.344),
	"Rope1": Vector3(-0.347, 3.405, -0.13),
	"Rope1Ink": Vector3(-0.347, 3.403, -0.129),
	"Rope2": Vector3(0.284, 3.405, 0.349),
	"Rope2Ink": Vector3(0.286, 3.403, 0.349),
	"Basin": Vector3(0.0, 0.56, 0.0),
	"BasinInk": Vector3(0.0, 0.585, 0.0),
	"BasinB0": Vector3(0.0, 0.076, 0.0),
	"BasinB1": Vector3(0.0, 0.251, 0.0),
	"BasinB2": Vector3(0.0, 0.584, 0.0),
	"BasinB3": Vector3(0.0, 0.56, 0.0),
	"VortexArm0": Vector3(0.841, 0.742, -0.855),
	"VortexArm0Ink": Vector3(0.839, 0.74, -0.855),
	"VortexArm1": Vector3(-0.855, 0.742, -0.841),
	"VortexArm1Ink": Vector3(-0.855, 0.74, -0.839),
	"VortexArm2": Vector3(-0.841, 0.742, 0.855),
	"VortexArm2Ink": Vector3(-0.839, 0.74, 0.855),
	"VortexArm3": Vector3(0.855, 0.742, 0.841),
	"VortexArm3Ink": Vector3(0.855, 0.74, 0.839),
	"RimFoam": Vector3(0.036, 1.04, -0.003),
	"RimFoamInk": Vector3(0.036, 1.04, -0.003),
	"Billow0": Vector3(-0.001, 0.09, -0.016),
	"Billow0Ink": Vector3(-0.002, 0.09, -0.016),
	"Billow1": Vector3(-0.068, 0.015, -0.03),
	"Billow1Ink": Vector3(-0.069, 0.015, -0.03),
	"Billow2": Vector3(0.028, 0.111, -0.093),
	"Billow2Ink": Vector3(0.029, 0.111, -0.093),
	"Billow3": Vector3(0.09, 0.058, 0.064),
	"Billow3Ink": Vector3(0.09, 0.058, 0.064),
	"Billow4": Vector3(-0.096, -0.017, -0.097),
	"Billow4Ink": Vector3(-0.097, -0.017, -0.097),
	"Billow5": Vector3(0.131, 0.032, -0.009),
	"Billow5Ink": Vector3(0.131, 0.032, -0.009),
	"DomeShell": Vector3(0.0, 0.425, 0.0),
	"DomeStream0": Vector3(0.176, 0.458, -0.297),
	"DomeStream0Ink": Vector3(0.175, 0.457, -0.297),
	"DomeStream1": Vector3(-0.263, 0.458, -0.051),
	"DomeStream1Ink": Vector3(-0.263, 0.457, -0.051),
	"DomeStream2": Vector3(0.196, 0.458, 0.223),
	"DomeStream2Ink": Vector3(0.197, 0.457, 0.223),
	"DomeFoam": Vector3(-0.012, 0.004, 0.01),
	"DomeFoamInk": Vector3(-0.012, 0.004, 0.01),
}
# MarenWaveMeshes.Meshes O offsets (the Bold Cartoon wave; model origin = the caster's feet).
const WAVE_OFFSETS := {
	"BoldWave0B0": Vector3(0.001, 1.071, -5.121),
	"BoldWave0B1": Vector3(0.01, 1.743, -5.303),
	"BoldWave0B2": Vector3(0.002, 2.294, -6.378),
	"BoldWave0B3": Vector3(-0.002, 2.089, -7.65),
	"BoldWave0F0": Vector3(0.001, 0.604, -5.251),
	"BoldWave0F1": Vector3(0.001, 1.066, -6.545),
	"BoldWave0F2": Vector3(0.0, 1.612, -7.065),
	"BoldWave0F3": Vector3(0.0, 1.629, -7.586),
	"BoldWave0Shine": Vector3(0.01, 1.725, -5.321),
	"BoldWave0Ink": Vector3(0.0, 1.846, -6.589),
	"BoldWave1B0": Vector3(-0.001, 1.031, -5.123),
	"BoldWave1B1": Vector3(0.007, 1.662, -5.676),
	"BoldWave1B2": Vector3(0.005, 2.187, -6.952),
	"BoldWave1B3": Vector3(-0.002, 1.991, -8.109),
	"BoldWave1F0": Vector3(-0.001, 0.585, -5.363),
	"BoldWave1F1": Vector3(0.002, 1.019, -6.754),
	"BoldWave1F2": Vector3(-0.001, 1.536, -7.427),
	"BoldWave1F3": Vector3(-0.003, 1.553, -7.903),
	"BoldWave1Shine": Vector3(0.009, 1.648, -5.716),
	"BoldWave1Ink": Vector3(0.0, 1.77, -6.836),
	"BoldWave2B0": Vector3(-0.004, 0.991, -5.125),
	"BoldWave2B1": Vector3(0.004, 1.58, -6.044),
	"BoldWave2B2": Vector3(0.004, 2.079, -7.524),
	"BoldWave2B3": Vector3(-0.003, 1.893, -8.528),
	"BoldWave2F0": Vector3(-0.004, 0.567, -5.476),
	"BoldWave2F1": Vector3(0.004, 0.971, -6.959),
	"BoldWave2F2": Vector3(-0.001, 1.461, -7.761),
	"BoldWave2F3": Vector3(-0.007, 1.476, -8.226),
	"BoldWave2Shine": Vector3(0.008, 1.57, -6.133),
	"BoldWave2Ink": Vector3(-0.001, 1.694, -7.112),
	"BoldWave3B0": Vector3(-0.006, 0.774, -5.24),
	"BoldWave3B1": Vector3(0.0, 1.226, -6.453),
	"BoldWave3B2": Vector3(0.003, 1.613, -8.125),
	"BoldWave3B3": Vector3(-0.004, 1.469, -8.979),
	"BoldWave3F0": Vector3(-0.006, 0.446, -5.595),
	"BoldWave3F1": Vector3(0.0, 0.757, -7.198),
	"BoldWave3F2": Vector3(0.001, 1.133, -8.112),
	"BoldWave3F3": Vector3(-0.011, 1.145, -8.574),
	"BoldWave3Shine": Vector3(0.007, 1.223, -6.571),
	"BoldWave3Ink": Vector3(-0.001, 1.32, -7.428),
	"BoldWave4B0": Vector3(-0.009, 0.558, -5.45),
	"BoldWave4B1": Vector3(-0.003, 0.872, -6.878),
	"BoldWave4B2": Vector3(0.002, 1.147, -8.644),
	"BoldWave4B3": Vector3(-0.004, 1.044, -9.379),
	"BoldWave4F0": Vector3(-0.009, 0.324, -5.713),
	"BoldWave4F1": Vector3(-0.003, 0.544, -7.438),
	"BoldWave4F2": Vector3(0.01, 0.806, -8.463),
	"BoldWave4F3": Vector3(-0.014, 0.814, -8.911),
	"BoldWave4Shine": Vector3(0.006, 0.876, -6.959),
	"BoldWave4Ink": Vector3(-0.002, 0.946, -7.766),
	"BoldWave5B0": Vector3(-0.01, 0.063, -5.562),
	"BoldWave5B1": Vector3(-0.005, 0.07, -7.106),
	"BoldWave5B2": Vector3(0.001, 0.074, -8.913),
	"BoldWave5B3": Vector3(-0.005, 0.072, -9.595),
	"BoldWave5F0": Vector3(-0.01, 0.06, -5.776),
	"BoldWave5F1": Vector3(-0.005, 0.064, -7.566),
	"BoldWave5F2": Vector3(0.011, 0.07, -8.651),
	"BoldWave5F3": Vector3(-0.016, 0.07, -9.085),
	"BoldWave5Shine": Vector3(0.005, 0.077, -7.186),
	"BoldWave5Ink": Vector3(0.002, 0.067, -7.956),
	"BoldBubbles": Vector3(0.051, 0.926, -7.879),
	"BoldBubblesInk": Vector3(0.051, 0.926, -7.879),
	"BoldRing": Vector3(0.006, 0.132, -0.017),
	"BoldRingInk": Vector3(0.006, 0.132, -0.018),
	"BoldMound": Vector3(0.0, 0.5, 0.0),
	"BoldMoundInk": Vector3(0.0, 0.523, 0.0),
	"BoldBlob": Vector3(0.0, 0.0, 0.0),
	"BoldBlobInk": Vector3(0.0, 0.0, 0.0),
	"BoldPatch0": Vector3(0.046, 0.021, 0.005),
	"BoldPatch0Ink": Vector3(0.047, 0.021, 0.005),
	"BoldPatch1": Vector3(0.021, -0.014, 0.004),
	"BoldPatch1Ink": Vector3(0.021, -0.014, 0.004),
	"BoldRipple": Vector3(0.001, 0.027, -0.001),
	"BoldPetalB0": Vector3(0.0, 0.225, 0.0),
	"BoldPetalB1": Vector3(0.0, 0.6, 0.0),
	"BoldPetalB2": Vector3(0.0, 0.875, 0.0),
	"BoldPetalInk": Vector3(0.0, 0.497, 0.0),
}
# LioraMeshes O offsets of the borrowed meshes.
const LIORA_OFFSETS := {
	"Cloud": Vector3(0.047, 0.008, -0.005),
	"CloudInk": Vector3(0.047, 0.008, -0.005),
	"Impact": Vector3(0.0, 0.0, 0.0),
	"Ring": Vector3(0.0, 0.0, 0.0),
	"Orb": Vector3(0.0, 0.0, 0.0),
	"Plus": Vector3(0.0, 0.0, 0.0),
	"PlusInk": Vector3(0.0, 0.0, 0.0),
}
# MarenWaveMeshes.Lip: 29 samples along the wave as built (kit axes: x right, y forward, z up).
const LIP := [
	{"Tip": [4.427, 6.905, 0.642], "Out": [0.5398, 0.8418], "Tangent": [-0.8418, 0.5398], "H": 1.446},
	{"Tip": [4.169, 7.125, 0.811], "Out": [0.505, 0.8631], "Tangent": [-0.8631, 0.505], "H": 1.825},
	{"Tip": [3.905, 7.344, 1.009], "Out": [0.4695, 0.8829], "Tangent": [-0.8829, 0.4695], "H": 2.271},
	{"Tip": [3.626, 7.545, 1.177], "Out": [0.4331, 0.9013], "Tangent": [-0.9013, 0.4331], "H": 2.651},
	{"Tip": [3.328, 7.714, 1.273], "Out": [0.3961, 0.9182], "Tangent": [-0.9182, 0.3961], "H": 2.866},
	{"Tip": [3.011, 7.844, 1.275], "Out": [0.3584, 0.9336], "Tangent": [-0.9336, 0.3584], "H": 2.872},
	{"Tip": [2.686, 7.95, 1.243], "Out": [0.3201, 0.9474], "Tangent": [-0.9474, 0.3201], "H": 2.798},
	{"Tip": [2.36, 8.054, 1.245], "Out": [0.2812, 0.9596], "Tangent": [-0.9596, 0.2812], "H": 2.803},
	{"Tip": [2.033, 8.154, 1.281], "Out": [0.2419, 0.9703], "Tangent": [-0.9703, 0.2419], "H": 2.884},
	{"Tip": [1.703, 8.247, 1.337], "Out": [0.2022, 0.9793], "Tangent": [-0.9793, 0.2022], "H": 3.011},
	{"Tip": [1.369, 8.327, 1.391], "Out": [0.1622, 0.9868], "Tangent": [-0.9868, 0.1622], "H": 3.133},
	{"Tip": [1.03, 8.385, 1.423], "Out": [0.1219, 0.9925], "Tangent": [-0.9925, 0.1219], "H": 3.203},
	{"Tip": [0.687, 8.419, 1.419], "Out": [0.0814, 0.9967], "Tangent": [-0.9967, 0.0814], "H": 3.195},
	{"Tip": [0.343, 8.429, 1.382], "Out": [0.0407, 0.9992], "Tangent": [-0.9992, 0.0407], "H": 3.111},
	{"Tip": [0.0, 8.418, 1.325], "Out": [0.0, 1.0], "Tangent": [-1.0, 0.0], "H": 2.984},
	{"Tip": [-0.342, 8.394, 1.272], "Out": [-0.0407, 0.9992], "Tangent": [-0.9992, -0.0407], "H": 2.863},
	{"Tip": [-0.683, 8.364, 1.242], "Out": [-0.0814, 0.9967], "Tangent": [-0.9967, -0.0814], "H": 2.795},
	{"Tip": [-1.023, 8.33, 1.247], "Out": [-0.1219, 0.9925], "Tangent": [-0.9925, -0.1219], "H": 2.807},
	{"Tip": [-1.363, 8.294, 1.285], "Out": [-0.1622, 0.9868], "Tangent": [-0.9868, -0.1622], "H": 2.893},
	{"Tip": [-1.703, 8.249, 1.342], "Out": [-0.2022, 0.9793], "Tangent": [-0.9793, -0.2022], "H": 3.021},
	{"Tip": [-2.042, 8.189, 1.395], "Out": [-0.2419, 0.9703], "Tangent": [-0.9703, -0.2419], "H": 3.141},
	{"Tip": [-2.376, 8.108, 1.424], "Out": [-0.2812, 0.9596], "Tangent": [-0.9596, -0.2812], "H": 3.206},
	{"Tip": [-2.703, 8.002, 1.417], "Out": [-0.3201, 0.9474], "Tangent": [-0.9474, -0.3201], "H": 3.191},
	{"Tip": [-3.023, 7.874, 1.378], "Out": [-0.3584, 0.9336], "Tangent": [-0.9336, -0.3584], "H": 3.102},
	{"Tip": [-3.326, 7.712, 1.264], "Out": [-0.3961, 0.9182], "Tangent": [-0.9182, -0.3961], "H": 2.846},
	{"Tip": [-3.612, 7.517, 1.077], "Out": [-0.4331, 0.9013], "Tangent": [-0.9013, -0.4331], "H": 2.426},
	{"Tip": [-3.886, 7.309, 0.881], "Out": [-0.4695, 0.8829], "Tangent": [-0.8829, -0.4695], "H": 1.983},
	{"Tip": [-4.154, 7.099, 0.712], "Out": [-0.505, 0.8631], "Tangent": [-0.8631, -0.505], "H": 1.603},
	{"Tip": [-4.42, 6.893, 0.597], "Out": [-0.5398, 0.8418], "Tangent": [-0.8418, -0.5398], "H": 1.344},
]

var fx: FxWorld
## False when some meshes could not be loaded; the router then uses the generic glow effects.
var ready := false

# ======================================================================= time
# Every effect runs on this clock: each frame it advances by the frame time * time_scale, so effects can be
# slowed or frozen (set_time_scale) and stepped (advance) to inspect them.
var time_scale := 1.0
var _clock := 0.0
var _timers: Array = [] # [{At, Fn}]
var _emitters: Array = [] # every emitter made (they follow time_scale)
var _flyers: Array = []
var _puffs: Array = []
var _billows: Array = []
var _domes: Dictionary = {} # id -> dome
var _hold := 0.0 # seconds of real time the effect clock stays still (hit-stop)
var _grades: Dictionary = {} # pop id -> [brightness, contrast, saturation]
var _grade_id := 0
static var _rim_shader: Shader


func init(world: FxWorld) -> void:
	fx = world
	var own := OFFSETS.keys() + WAVE_OFFSETS.keys()
	var own_ready := FxLib.load_library(PREFIX, own)
	var borrowed_ready := FxLib.load_library(LIORA_PREFIX, BORROWED)
	ready = own_ready and borrowed_ready
	# the clock and everything driven from it (first on the frame list, so it steps before the animations)
	fx.on_frame(func(dt): _on_frame(dt))


func _now() -> float:
	return _clock


## Calls fn once `seconds` have passed on the effect clock (bind arguments into fn).
func _later(seconds: float, fn: Callable) -> void:
	_timers.append({"At": _clock + seconds, "Fn": fn})


func _run_timers() -> void:
	var i := 0
	while i < _timers.size():
		var timer: Dictionary = _timers[i]
		if _clock >= timer.At:
			_timers.remove_at(i)
			timer.Fn.call()
		else:
			i += 1


func _expire(node: Node, seconds: float) -> void:
	_later(seconds, func():
		if is_instance_valid(node):
			node.queue_free())


func set_time_scale(scale: float) -> void:
	time_scale = scale
	_emitters = _emitters.filter(func(e): return is_instance_valid(e))
	for e in _emitters:
		e.set_prop("TimeScale", clampf(scale, 0.0, 1.0))


func _step(dt: float) -> void:
	_clock += dt
	_run_timers()
	_update_pieces(dt)
	_update_domes()


func _on_frame(dt: float) -> void:
	if _hold > 0.0:
		_hold -= dt
		_step(0.0)
	else:
		_step(dt * time_scale)


## Steps every effect on by `seconds`, a sixtieth at a time (with the clock frozen, to look at a moment).
func advance(seconds: float) -> void:
	var count := maxi(ceili(seconds * 60.0), 1)
	for i in range(count):
		_step(seconds / count)


## Runs fn(t) every frame for `duration` seconds (t from 0 to 1), then once with t = 1, then done().
func _animate(duration: float, fn: Callable, done := Callable()) -> void:
	var born := _now()
	var conn := fx.on_frame(func(_dt): pass)
	conn.fn = func(_dt):
		var t := minf((_now() - born) / maxf(duration, 1e-4), 1.0)
		fn.call(t)
		if t >= 1.0:
			conn.stop()
			if done.is_valid():
				done.call()


func _ease_out(t: float) -> float:
	return 1.0 - (1.0 - t) * (1.0 - t)


## Tweens properties of `obj` to `goals` over `duration` on the effect clock (eased out, or in).
func _tween(obj: Object, duration: float, goals: Dictionary, ease_in := false) -> void:
	var start := {}
	for key in goals:
		start[key] = obj.get(key)
	_animate(duration, func(t):
		if not is_instance_valid(obj):
			return
		var u: float = t * t if ease_in else 1.0 - (1.0 - t) * (1.0 - t)
		for key in goals:
			obj.set(key, start[key] + (goals[key] - start[key]) * u))


# ======================================================================= building blocks

func _prefix(mesh_name: String) -> String:
	return LIORA_PREFIX if BORROWED.has(mesh_name) else PREFIX


func _tsize(mesh_name: String) -> Vector3:
	return FxLib.template(_prefix(mesh_name), mesh_name).get("Size", Vector3.ONE)


func _offset(mesh_name: String) -> Vector3:
	if BORROWED.has(mesh_name):
		return LIORA_OFFSETS.get(mesh_name, Vector3.ZERO)
	if OFFSETS.has(mesh_name):
		return OFFSETS[mesh_name]
	return WAVE_OFFSETS.get(mesh_name, Vector3.ZERO)


# Roblox's Neon renders steeply (measured in the arena: 60 -> 32, 80 -> 82, 100 -> 146, 120 -> 198, 140 -> 241,
# 160 and up clip at 255); the wave's Neon colours were chosen through that curve, and Neon here is plain
# unlit colour, so calibrated colours are put through it to render as approved.
const NEON_CURVE := [[0.0, 0.0], [60.0, 32.0], [80.0, 82.0], [100.0, 146.0], [120.0, 198.0], [140.0, 241.0], [160.0, 255.0], [255.0, 255.0]]


static func _neon(color: Color) -> Color:
	var out: Array = [float(color.r8), float(color.g8), float(color.b8)]
	for c in range(3):
		var v: float = out[c]
		for k in range(NEON_CURVE.size() - 1):
			var a: Array = NEON_CURVE[k]
			var b: Array = NEON_CURVE[k + 1]
			if v <= b[0]:
				out[c] = lerpf(a[1], b[1], (v - a[0]) / (b[0] - a[0]))
				break
	return Color8(int(out[0]), int(out[1]), int(out[2]))


## calibrated: a colour picked through Roblox's Neon curve (the wave's palette); see _neon.
func _mesh(mesh_name: String, color: Color, transparency: float, scale := 1.0, material := LIT, calibrated := false) -> FxPart:
	var part := fx.mesh(_prefix(mesh_name), mesh_name)
	part.material = material
	part.color = _neon(color) if calibrated and material == NEON else color
	part.transparency = transparency
	part.size = _tsize(mesh_name) * scale
	return part


## A cartoon piece: the body and its ink outline hull, placed and sized together. A banded mesh's body is
## its four band meshes in their own colours (`color` is not used for it).
func _toon(mesh_name: String, color: Color, scale := 1.0, material := LIT, calibrated := false) -> Array:
	var parts := []
	if BANDED.has(mesh_name):
		var bands: Dictionary = BANDED[mesh_name]
		for k in range(4):
			parts.append(_mesh(mesh_name + "B" + str(k), bands.Colors[k], 0.0, scale, bands.Materials[k], true))
	else:
		parts.append(_mesh(mesh_name, color, 0.0, scale, material, calibrated))
	var ink := _mesh(mesh_name + "Ink", INK, 0.0, scale)
	ink.double_sided = false # only the hull's far side draws: an outline around the body
	parts.append(ink)
	return parts


## The bright silhouette of Blender's rim material (bubbles, the dome); Roblox drew it as a ForceField
## twin. Local helper: a fresnel shader on the same mesh, bright at the silhouette, clear facing you.
func _rim(mesh_name: String) -> FxPart:
	var part := _mesh(mesh_name, RIM, 0.0, 0.01, "ForceField")
	if _rim_shader == null:
		_rim_shader = Shader.new()
		_rim_shader.code = """
shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_draw_never;
uniform vec4 rim_color : source_color;
uniform float alpha = 1.0;
void fragment() {
	float f = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.2);
	ALBEDO = rim_color.rgb;
	ALPHA = clamp(f * 1.4, 0.0, 1.0) * alpha;
}
"""
	var m := ShaderMaterial.new()
	m.shader = _rim_shader
	m.set_shader_parameter("rim_color", RIM)
	part.mesh_node.material_override = m
	return part


## A rim's Transparency (the fresnel shader carries the fade).
func _rim_fade(part: FxPart, transparency: float) -> void:
	part.transparency = transparency
	var m := part.mesh_node.material_override as ShaderMaterial
	if m:
		m.set_shader_parameter("alpha", 1.0 - clampf(transparency, 0.0, 1.0))


## Puts a piece at `frame` (its model origin), honouring the offset of its bounding-box centre; stretch
## (per axis, on top of the scale) squashes or stretches it about that origin.
func _place_stretched(parts: Array, frame: Transform3D, scale: float, stretch: Vector3) -> void:
	for p in parts:
		if not is_instance_valid(p):
			continue
		var n: String = p.mesh_name
		p.size = _tsize(n) * scale * stretch
		var o := _offset(n)
		p.cframe = frame * FxLib.cfxyz(o.x * scale * stretch.x, o.y * scale * stretch.y, o.z * scale * stretch.z)


func _place_all(parts: Array, frame: Transform3D, scale: float) -> void:
	_place_stretched(parts, frame, scale, Vector3.ONE)


func _destroy_all(parts: Array) -> void:
	for p in parts:
		if is_instance_valid(p):
			p.queue_free()


## The scale at which a borrowed Orb (a sphere) is `diameter` studs across.
func _orb_scale(diameter: float) -> float:
	return diameter / _tsize("Orb").y


func _holder(frame: Transform3D) -> FxPart:
	var part := fx.holder(frame)
	part.name = "MarenFx"
	return part


func _light(parent: Node3D, color: Color, light_range: float, brightness: float) -> FxLight:
	return fx.light(parent, {"Color": color, "Range": light_range, "Brightness": brightness})


## A pop of light (the kit's brightness drawn at a third, as in Luau).
func _flash(position: Vector3, color: Color, light_range: float, brightness: float, life: float) -> void:
	var part := _holder(FxLib.cf(position))
	var l := _light(part, color, light_range, brightness * 0.35)
	_tween(l, life, {"brightness": 0.0})
	_expire(part, life + 0.05)


func _emitter(parent: Node3D, props: Dictionary) -> FxEmitter:
	var base := {
		"LightEmission": 1.0, "LightInfluence": 0.0, "Brightness": 1.6, "Rate": 0.0, "Rotation": FxLib.nr(0),
		"TimeScale": clampf(time_scale, 0.0, 1.0),
	}
	for key in props:
		base[key] = props[key]
	var e := fx.emitter(parent, base)
	_emitters.append(e)
	return e


static func _flat(direction: Vector3) -> Vector3:
	var d := Vector3(direction.x, 0, direction.z)
	return d.normalized() if d.length() > 0.01 else Vector3(0, 0, -1)


static func _side(direction: Vector3) -> Vector3:
	return _flat(direction).cross(UP)


## A planar direction within `degrees` of `forward`.
static func _cone_direction(forward: Vector3, degrees: float) -> Vector3:
	return Basis(Vector3.UP, deg_to_rad((randf() * 2.0 - 1.0) * degrees)) * _flat(forward)


static func _around() -> Vector3:
	var a := randf() * TAU
	return Vector3(cos(a), 0, sin(a))


func _camera_position(fallback: Vector3) -> Vector3:
	var camera := fx.camera()
	return camera.global_position if camera else fallback + Vector3(0, 40, 25)


## A frame at `at` whose Y axis is `up`.
static func _upright(at: Vector3, up: Vector3) -> Transform3D:
	if up.y > 0.999:
		return FxLib.cf(at)
	var right := up.cross(UP)
	right = right.normalized() if right.length() > 0.01 else Vector3(1, 0, 0)
	return FxLib.from_matrix(at, right, up)


static func _ground(position: Vector3, floor_y: float, lift := 0.0) -> Vector3:
	return Vector3(position.x, floor_y + lift, position.z)


## Two attachments on `parent` and a trail between them. Returns [trail, a0, a1].
func _trail(parent: Node3D, p0: Vector3, p1: Vector3, color: Array, lifetime: float, face_camera: bool) -> Array:
	var a0 := Node3D.new()
	a0.name = "Attachment"
	a0.position = p0
	parent.add_child(a0)
	var a1 := Node3D.new()
	a1.name = "Attachment"
	a1.position = p1
	parent.add_child(a1)
	var t := fx.trail(parent, {
		"Attachment0": a0, "Attachment1": a1, "Texture": TRAIL, "LightEmission": 0.6, "LightInfluence": 0.3,
		"Brightness": 1.4, "FaceCamera": face_camera, "Lifetime": lifetime, "MinLength": 0.05, "Color": color,
		"Transparency": FxLib.seq(0, 0.1, 0.6, 0.45, 1, 1), "WidthScale": FxLib.seq(0, 1, 1, 0.2),
	})
	return [t, a0, a1]


var WATER_TRAIL := FxLib.cseq_points([[0.0, WHITE], [0.3, WATER_LIGHT], [1.0, WATER]])

# ======================================================================= moving pieces
# Flyers: thrown pieces under gravity. Aligned ones (drops, jets) point along their motion; others tumble.

func _fling(parts: Array, from: Vector3, velocity: Vector3, life: float, scale: float, gravity: float, align: bool, drag := 0.6) -> void:
	_flyers.append({
		"Parts": parts, "Position": from, "Velocity": velocity, "Gravity": gravity, "Drag": drag,
		"Spin": Vector3(randi_range(-10, 10), randi_range(-10, 10), randi_range(-10, 10)),
		"Align": align, "Born": _now(), "Life": life, "Scale": scale,
	})
	_place_all(parts, FxLib.cf(from), 0.01)


func _drop(from: Vector3, velocity: Vector3, life: float, scale: float) -> void:
	_fling(_toon("Drop", WATER, scale), from, velocity, life, scale, GRAVITY, true)


## Drops lobbed out of `at`, round `forward` within `degrees` (180 = all round).
func _drops(at: Vector3, forward: Vector3, degrees: float, count: int, speed: Vector2, up: Vector2, scale: float) -> void:
	for i in range(count):
		var v := _cone_direction(forward, degrees) * (speed.x + randf() * (speed.y - speed.x)) + UP * (up.x + randf() * (up.y - up.x))
		_drop(at, v, 0.45 + randf() * 0.25, scale * (0.9 + randf() * 0.5))


## A little glowing bubble drifting along `velocity`, slowing and shrinking away (the kit's motes).
func _mote(from: Vector3, velocity: Vector3, life: float, size: float, color = null) -> void:
	_fling([_mesh("Orb", color if color != null else WATER_LIGHT, 0.15, 0.01, NEON)], from, velocity, life, _orb_scale(0.28 * size), 0.0, false, 2.5)


## Puffs: pop in past full size, settle, then shrink away while drifting (foam).
func _puff(mesh_name: String, color: Color, at: Vector3, life: float, size: float, drift: Vector3) -> void:
	var parts := _toon(mesh_name, color, 0.01)
	_puffs.append({"Parts": parts, "At": at, "Drift": drift, "Yaw": randf() * TAU, "Born": _now(), "Life": life, "Size": size})
	_place_all(parts, FxLib.cf(at), 0.01)


func _foam(at: Vector3, life: float, size: float, drift: Vector3) -> void:
	_puff("Cloud", FOAM, at, life, size, drift)


## Billows: explosion clouds hurled from one point to another, swelling with an overshoot, hanging, then
## drifting on and shrinking away.
func _billow(white: bool, from: Vector3, to: Vector3, rise: float, life: float, size: float, drift: Vector3) -> void:
	var variant := randi_range(0, 2) + (0 if white else 3)
	var parts := _toon("Billow" + str(variant), FOAM if white else WATER, 0.01)
	_billows.append({
		"Parts": parts, "From": from, "To": to, "Drift": drift,
		"Spin": Vector3((randf() - 0.5) * 0.8, randf() * TAU, (randf() - 0.5) * 0.8),
		"Born": _now(), "Rise": rise, "Life": life, "Size": size,
	})
	_place_all(parts, FxLib.cf(from), 0.01)


func _update_pieces(dt: float) -> void:
	for i in range(_flyers.size() - 1, -1, -1):
		var f: Dictionary = _flyers[i]
		var t: float = (_clock - f.Born) / f.Life
		if t >= 1.0 or not is_instance_valid(f.Parts[0]):
			_destroy_all(f.Parts)
			_flyers.remove_at(i)
			continue
		f.Velocity -= Vector3(0, f.Gravity * dt, 0)
		f.Velocity *= maxf(1.0 - f.Drag * dt, 0.0)
		f.Position += f.Velocity * dt
		if f.Gravity > 0 and f.Position.y < 0.15:
			f.Position = Vector3(f.Position.x, 0.15, f.Position.z)
			f.Velocity = Vector3(f.Velocity.x * 0.5, 0, f.Velocity.z * 0.5)
		var grow: float = (0.6 + 0.4 * t / 0.12) if t < 0.12 else (1.0 if t < 0.6 else 1.0 - (t - 0.6) / 0.4)
		var frame: Transform3D
		if f.Align and f.Velocity.length() > 0.1:
			frame = FxLib.look_at(f.Position, f.Position + f.Velocity)
		else:
			var age: float = _clock - f.Born
			frame = FxLib.cf(f.Position) * FxLib.angles(f.Spin.x * age, f.Spin.y * age, f.Spin.z * age)
		_place_all(f.Parts, frame, maxf(f.Scale * grow, 0.01))
	for i in range(_puffs.size() - 1, -1, -1):
		var p: Dictionary = _puffs[i]
		var t: float = (_clock - p.Born) / p.Life
		if t >= 1.0:
			_destroy_all(p.Parts)
			_puffs.remove_at(i)
			continue
		var s: float
		if t < 0.12:
			s = 0.3 + (1.18 - 0.3) * _ease_out(t / 0.12)
		elif t < 0.22:
			s = 1.18 - 0.18 * (t - 0.12) / 0.1
		else:
			s = 1.0 - pow((t - 0.22) / 0.78, 2)
		var drift: Vector3 = p.Drift * _ease_out(t)
		_place_all(p.Parts, FxLib.cf(p.At + drift) * FxLib.angles(0, p.Yaw + t * 0.6, 0), maxf(p.Size * s, 0.01))
	for i in range(_billows.size() - 1, -1, -1):
		var b: Dictionary = _billows[i]
		var age: float = _clock - b.Born
		var t: float = age / b.Life
		if t >= 1.0:
			_destroy_all(b.Parts)
			_billows.remove_at(i)
			continue
		var rise: float = b.Rise
		var life: float = b.Life
		var u := minf(age / rise, 1.0)
		var s: float
		if age < rise:
			s = 0.25 + (1.15 - 0.25) * _ease_out(u)
		elif age < rise + 0.08:
			s = 1.15 - 0.15 * (age - rise) / 0.08
		elif t < 0.7:
			s = 1.0 - 0.15 * (t - (rise + 0.08) / life) / maxf(0.7 - (rise + 0.08) / life, 0.01)
		else:
			s = 0.85 * (1.0 - pow((t - 0.7) / 0.3, 1.5))
		var at: Vector3 = (b.From as Vector3).lerp(b.To, _ease_out(u)) + b.Drift * maxf(t - rise / life, 0.0)
		var turn := FxLib.angles(b.Spin.x * t, b.Spin.y + t * 0.8, b.Spin.z * t)
		_place_all(b.Parts, FxLib.cf(at) * turn, maxf(b.Size * s, 0.01))


# ======================================================================= shared bursts

## The anime impact frame: a jagged white star facing the camera that snaps open for a few frames.
func _impact(position: Vector3, size: float) -> void:
	var star := _mesh("Impact", WHITE, 0.0, 0.05, NEON)
	var frame := FxLib.look_at(position, _camera_position(position)) * FxLib.angles(deg_to_rad(90), 0, 0) * FxLib.angles(0, randf() * TAU, 0)
	var update := func(t):
		var s: float = size * (0.4 + 0.6 * t / 0.25) if t < 0.25 else size * (1.0 + 0.1 * t)
		_place_all([star], frame, s)
	_animate(0.12, update, func(): if is_instance_valid(star): star.queue_free())


## One-shot spray of water streaks from `at` along its LookVector (cone half-angle `spread`), drawn thin
## along their flight, about 2.6 * `size` studs long.
func _spray(at: Transform3D, count: int, spread: float, speed: Vector2, size: float, color = null) -> void:
	var part := _holder(at)
	_emitter(part, {
		"Texture": STREAK, "Color": FxLib.cseq(WHITE, color if color != null else WATER_LIGHT),
		"Orientation": "VelocityParallel", "EmissionDirection": "Front", "SpreadAngle": Vector2(spread, spread),
		"Speed": speed, "Lifetime": FxLib.nr(0.15, 0.28), "Drag": 5.0, "Squash": STREAK_SQUASH,
		"Size": FxLib.seq(0, size * 0.55, 1, 0),
	}).emit(count)
	_expire(part, 1.0)


## Glinting motes thrown out of `at`.
func _glints(at: Vector3, count: int, speed: float, size: float, color = null) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": FLARE, "Color": FxLib.cseq(WHITE, color if color != null else WATER_LIGHT),
		"Lifetime": FxLib.nr(0.35, 0.6), "Speed": FxLib.nr(speed * 0.4, speed), "SpreadAngle": Vector2(180, 180),
		"Acceleration": Vector3(0, 4, 0), "Rotation": FxLib.nr(0, 360), "RotSpeed": FxLib.nr(-200, 200),
		"Drag": 2.0, "Size": FxLib.seq(0, size, 1, 0),
	}).emit(count)
	_expire(part, 1.0)


## A ring (torus) growing from r0 to r1 studs and fading; frame's Y axis is the ring's axis.
func _ring_pulse(frame: Transform3D, color: Color, r0: float, r1: float, life: float) -> void:
	var unit := _tsize("Ring") / (_tsize("Ring").x / 2.0)
	var ring := _mesh("Ring", color, 0.05, 1.0, NEON)
	ring.size = unit * r0
	ring.cframe = frame
	_tween(ring, life, {"size": Vector3(unit.x * r1, unit.y * 0.5, unit.z * r1), "transparency": 1.0})
	_expire(ring, life + 0.05)


## A crown of water bursting up (or back along `axis`) and flaring out, drops flung from its spike tips,
## then sinking away. `size` is its base radius in studs.
func _crown(at: Vector3, size: float, life: float, axis = null, with_drops := true) -> void:
	var parts := _toon("Crown", WATER)
	var up: Vector3 = (axis as Vector3).normalized() if axis != null else UP
	var frame := _upright(at, up) * FxLib.angles(0, randf() * TAU, 0)
	var update := func(t):
		var flare: float
		var height: float
		if t < 0.25:
			var u := _ease_out(t / 0.25)
			flare = 0.45 + 0.65 * u
			height = 0.2 + 1.15 * u
		elif t < 0.6:
			var u: float = (t - 0.25) / 0.35
			flare = 1.1 + 0.4 * u
			height = 1.35 - 0.35 * u
		else:
			var u: float = (t - 0.6) / 0.4
			flare = 1.5 + 0.25 * u
			height = 1.0 - u
		_place_stretched(parts, frame, size, Vector3(flare, maxf(height, 0.01), flare))
	_animate(life, update, func(): _destroy_all(parts))
	if with_drops:
		for i in range(1, 7):
			var a := (i / 6.0 + randf() * 0.05) * TAU
			var out := frame.basis * Vector3(cos(a), 0, sin(a))
			var tip := at + out * 1.4 * size + up * 1.3 * size
			_later(life * 0.2, _drop.bind(tip, out * (2.5 + randf() * 2) * size + up * (4 + randf() * 2), 0.33 + randf() * 0.13, minf(size, 1.6) * (1 + randf() * 0.3)))


## Water striking something: an impact frame, a crown thrown back toward where it came from, drops,
## spray and foam.
func _splash(at: Vector3, direction: Vector3, size: float) -> void:
	_impact(at, 1.6 * size)
	_crown(at, 0.55 * size, 0.27, -_flat(direction), false)
	_drops(at, -_flat(direction), 120, roundi(8 * size), FxLib.nr(3, 7), FxLib.nr(4, 8), size)
	_spray(FxLib.look_at(at, at - _flat(direction) + UP * 0.3), roundi(8 * size), 60, FxLib.nr(14, 24), 1.1 * size)
	for i in range(3):
		_foam(at + Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 1.2, 0.4, 0.45 * size, UP * 0.8)
	_flash(at, WATER_LIGHT, 12 * size, 2.5, 0.25)


## A heal landing: a soft splash, + signs rising, motes spiralling up, a green ring at the feet.
func _heal_burst(at: Vector3, floor_y: float) -> void:
	var feet := _ground(at, floor_y, 0.08)
	_ring_pulse(FxLib.cf(feet), HEAL, 0.4, 2.6, 0.3)
	_drops(at, Vector3(1, 0, 0), 180, 5, FxLib.nr(2, 4), FxLib.nr(3, 6), 0.85)
	_glints(at, 10, 6, 0.45, HEAL)
	for i in range(1, 4):
		var plus := _toon("Plus", HEAL, 0.01, NEON)
		var start := at + Vector3((randf() - 0.5) * 1.6, (randf() - 0.3) * 1.2, (randf() - 0.5) * 1)
		var rise := func(t):
			var s: float
			if t < 0.15:
				s = 1.3 * _ease_out(t / 0.15)
			elif t < 0.25:
				s = 1.3 - 0.2 * (t - 0.15) / 0.1
			else:
				s = 1.1 * (1.0 - pow((t - 0.25) / 0.75, 2))
			var frame := FxLib.look_at(start + UP * 2.4 * t, _camera_position(start))
			_place_all(plus, frame, maxf(s * 1.4, 0.01))
		_place_all(plus, FxLib.cf(start), 0.01)
		_later((i - 1) * 0.06, func(): _animate(0.5, rise, func(): _destroy_all(plus)))
	_flash(at, HEAL, 12, 2, 0.3)


## Wet ground: a glowing web of caustic light lines that spreads to `radius` in 0.2s, shimmers (turning
## slowly) and dries away over `life`. Luau drew it with a SurfaceGui; here a flat textured quad.
func _wet_ground(at: Vector3, radius: float, floor_y: float, life: float) -> void:
	var sheen := _holder(FxLib.cf(_ground(at, floor_y, 0.05)))
	var web := MeshInstance3D.new()
	var quad := PlaneMesh.new()
	quad.size = Vector2.ONE
	web.mesh = quad
	web.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = FxLib.texture(CAUSTIC)
	m.albedo_color = Color(WATER_LIGHT, 0.0)
	web.material_override = m
	sheen.add_child(web)
	var spin := randf() * TAU
	var update := func(t):
		if not is_instance_valid(sheen):
			return
		var age: float = t * life
		var d := radius * 2.0 * (0.23 + 0.77 * _ease_out(minf(age / 0.2, 1.0)))
		web.scale = Vector3(d, 1, d)
		sheen.cframe = FxLib.cf(_ground(at, floor_y, 0.05)) * FxLib.angles(0, spin + age * 0.25, 0)
		var strength: float
		if age < 0.1:
			strength = age / 0.1
		elif t < 0.45:
			strength = 1.0 - 0.3 * t / 0.45
		else:
			strength = 0.7 * pow(1.0 - (t - 0.45) / 0.55, 2)
		m.albedo_color = Color(WATER_LIGHT, clampf(strength, 0.0, 1.0))
	_animate(life, update, func(): if is_instance_valid(sheen): sheen.queue_free())


## The water thrown up falls back: drops raining down across a circle, a little after `delay`.
func _rain(centre: Vector3, radius: float, floor_y: float, count: int, delay: float) -> void:
	for i in range(count):
		var land := _ground(centre, floor_y, 0.2) + _around() * randf() * radius
		_later(delay + randf() * 0.4, _drop.bind(land + UP * 9, -UP * 38, 0.25, 1.2))


# ======================================================================= punch
# Hit-stop (effect clock only), camera shake and a screen pop, felt in proportion to how close the hit
# is to what the camera is looking at.

func _hit_stop(seconds: float) -> void:
	_hold = maxf(_hold, seconds)


## How strongly a hit at `at` is felt: 1 at the centre of the view, fading to 0 by `reach` studs away.
func _nearness(at: Vector3, reach: float) -> float:
	var camera := fx.camera()
	if camera == null:
		return 0.0
	var look := FxLib.look(camera.global_transform)
	var eye := camera.global_position
	var focus := eye + look * ((eye.y - at.y) / -look.y) if look.y < -0.05 else at
	var d := Vector3(at.x - focus.x, 0, at.z - focus.z).length()
	return clampf(1.0 - d / reach, 0.0, 1.0)


## Shakes the camera by up to `strength` studs, dying away over `life` seconds (the layer's shake).
func _shake(at: Vector3, strength: float, life: float) -> void:
	var felt := strength * _nearness(at, 60)
	if felt > 0.01:
		fx.shake(at, felt, life)


## The whole screen flashes brighter and harder for a few frames (on the effect clock). Luau used a
## ColorCorrectionEffect; local helper: the world Environment's adjustments, restored when done.
func _pop(at: Vector3, strength: float, life: float) -> void:
	var felt := strength * _nearness(at, 50)
	if felt <= 0.01:
		return
	_grade_id += 1
	var id := _grade_id
	var update := func(t):
		var u: float = (1.0 - t) * (1.0 - t)
		_grades[id] = [0.15 * felt * u, 0.5 * felt * u, 0.25 * felt * u]
		_apply_grade()
	var done := func():
		_grades.erase(id)
		_apply_grade()
	_animate(life, update, done)


func _apply_grade() -> void:
	var w3d := fx.get_world_3d() if fx.is_inside_tree() else null
	var env: Environment = w3d.environment if w3d else null
	if env == null:
		var cam := fx.camera()
		env = cam.environment if cam and cam.environment else null
	if env == null:
		return
	if _grades.is_empty():
		env.adjustment_enabled = false
		env.adjustment_brightness = 1.0
		env.adjustment_contrast = 1.0
		env.adjustment_saturation = 1.0
		return
	var b := 0.0
	var c := 0.0
	var s := 0.0
	for g in _grades.values():
		b = maxf(b, g[0])
		c = maxf(c, g[1])
		s = maxf(s, g[2])
	env.adjustment_enabled = true
	# Roblox's Brightness adds to every channel; a multiplier about twice it reads similarly here
	env.adjustment_brightness = 1.0 + b * 2.0
	env.adjustment_contrast = 1.0 + c * 0.6
	env.adjustment_saturation = 1.0 + s


# ======================================================================= anime particle layer
# Glowing additive sprites over the solid pieces.

## Four-point star glints thrown out of `at` in every direction, slowing, twinkling out.
func _sparkles(at: Vector3, count: int, speed: float, size: float, color = null) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": SPARKLE, "Color": FxLib.cseq(WHITE, color if color != null else WATER_LIGHT),
		"Lifetime": FxLib.nr(0.45, 0.8), "Speed": FxLib.nr(speed * 0.35, speed), "SpreadAngle": Vector2(180, 180),
		"Drag": 4.0, "Acceleration": Vector3(0, -6, 0), "Rotation": FxLib.nr(0, 0),
		"Size": FxLib.seq(0, size * 0.4, 0.15, size, 1, 0),
	}).emit(count)
	_expire(part, 1.0)


## A soft glowing flare at `at`: snaps to `size` studs across and fades over `life`.
func _flare(at: Vector3, size: float, life: float, color: Color) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": SOFT, "Color": FxLib.cseq(color), "Lifetime": FxLib.nr(life), "Speed": FxLib.nr(0),
		"Size": FxLib.seq(0, size * 0.5, 0.2, size, 1, size * 1.1), "Transparency": FxLib.seq(0, 0, 0.3, 0.2, 1, 1),
	}).emit(1)
	_expire(part, life + 0.1)


## A shockwave racing out along the floor: the ring sprite laid flat at `at`, growing to `radius` studs
## over `life`, its edge thinning out as it goes.
func _shockwave(at: Vector3, radius: float, life: float, color: Color) -> void:
	var part := _holder(FxLib.cf(at))
	_emitter(part, {
		"Texture": SHOCK, "Color": FxLib.cseq(WHITE, color), "Brightness": 3.0,
		"Orientation": "VelocityPerpendicular", "EmissionDirection": "Top", "Speed": FxLib.nr(0.01),
		"Lifetime": FxLib.nr(life),
		# Size is the sprite's half-width, so the ring's edge is at 0.8 * Size
		"Size": FxLib.seq(0, radius * 0.15, 0.3, radius * 0.95, 1, radius * 1.25),
		"Transparency": FxLib.seq(0, 0, 0.5, 0.15, 1, 1),
	}).emit(1)
	_expire(part, life + 0.1)


## Emitters on `count` attachments round a circle of `radius` about `part`, each aimed straight out from
## the centre (or in to it), tilted up by about `lift`. One emitter per direction.
func _ring_emitters(part: FxPart, count: int, radius: float, inward: bool, lift: float, props: Dictionary) -> Array:
	var list := []
	for i in range(count):
		var a := (i + randf() * 0.6) / count * TAU
		var out := Vector3(cos(a), 0, sin(a))
		var at := out * radius
		var attachment := part.attachment()
		attachment.transform = FxLib.look_at(at, at + (-out if inward else out) + UP * lift * (0.5 + randf()))
		var e := _emitter(attachment, props)
		e.set_prop("EmissionDirection", "Front")
		list.append(e)
	return list


## Speed lines flung straight out all round from a ring `start` studs about `at`, low over the floor
## (`lift` up from flat), each about `length` studs long.
func _speed_lines(at: Vector3, count: int, start: float, speed: Vector2, length: float, lift: float, color = null) -> void:
	var part := _holder(FxLib.cf(at))
	for lines in _ring_emitters(part, count, start, false, lift, {
		"Texture": STREAK, "Color": FxLib.cseq(WHITE, color if color != null else WATER_LIGHT),
		"Orientation": "VelocityParallel", "Speed": speed, "Lifetime": FxLib.nr(0.16, 0.26), "Drag": 3.0,
		"Size": FxLib.seq(0, length / STREAK_LENGTH * 0.5, 0.2, length / STREAK_LENGTH, 1, 0), "Squash": STREAK_SQUASH,
	}):
		lines.emit(1)
	_expire(part, 1.0)


# ======================================================================= Tide Orb (LMB)
# Handle = {Body, Rim, Glint, Carrier, Born, NextMote, NextDrip}

const ORB_SIZE := 1.4 # the bubble's diameter


## The bubble: translucent glowing water with a bright rim and a white glint, popping in with an
## overshoot (a muzzle flash at her hand).
func spawn(origin: Vector3, direction: Vector3) -> Dictionary:
	var body := _mesh("Orb", GLOW, 0.45, 0.01, NEON)
	var glint := _mesh("Orb", WHITE, 0.0, 0.01, NEON)
	var carrier := _holder(FxLib.look_at(origin, origin + direction))
	_light(carrier, WATER_LIGHT, 9, 0.7)
	_impact(origin, 0.5)
	var handle := {"Body": body, "Rim": _rim("Orb"), "Glint": glint, "Carrier": carrier, "Born": _now(), "NextMote": _now(), "NextDrip": _now()}
	move(handle, origin, direction)
	return handle


## Moves the bubble, wobbling and tumbling, shedding little bubbles that drift back and up, and drips.
func move(handle: Dictionary, position: Vector3, direction: Vector3) -> void:
	if not is_instance_valid(handle.Body):
		return
	var age: float = _now() - handle.Born
	var dir := _flat(direction)
	var grow: float
	if age < 0.033:
		grow = 0.5 + 0.6 * age / 0.033
	elif age < 0.07:
		grow = 1.1 - 0.1 * (age - 0.033) / 0.037
	else:
		grow = 1.0
	var wobble := 1.0 + 0.15 * sin(age * 69)
	var spin := FxLib.angles(age * 15, age * 21, 0)
	var size := _tsize("Orb") * _orb_scale(ORB_SIZE) * grow
	var body: FxPart = handle.Body
	var rim: FxPart = handle.Rim
	var glint: FxPart = handle.Glint
	body.size = size * Vector3(wobble, 1.0 / wobble, wobble)
	body.cframe = FxLib.cf(position) * spin
	rim.size = body.size
	rim.cframe = body.cframe
	glint.size = _tsize("Orb") * _orb_scale(0.25) * grow
	glint.cframe = FxLib.cf(position + Vector3(-0.22, 0.32, 0.2) * grow)
	handle.Carrier.cframe = FxLib.look_at(position, position + dir)
	var at := _now()
	if at >= handle.NextMote:
		handle.NextMote = at + 1.0 / 45.0
		var jitter := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * 0.8
		var drift := -dir * (1 + randf() * 2) + _side(dir) * (randf() - 0.5) * 2.4 + UP * (0.4 + randf() * 1.6)
		_mote(position + jitter, drift, 0.3 + randf() * 0.23, 0.7 + randf() * 0.5)
	if at >= handle.NextDrip:
		handle.NextDrip = at + 1.0 / 30.0
		_drop(position, -dir * randf() * 1.5 + _side(dir) * (randf() - 0.5) * 2 + UP * 1.5, 0.3, 0.8)


## healed: it reached an ally (a heal) rather than an enemy or a wall (a splash).
func finish(handle: Dictionary, position: Vector3, direction: Vector3, reason: String, healed: bool, floor_y: float) -> void:
	_destroy_all([handle.Body, handle.Rim, handle.Glint, handle.Carrier])
	if reason == "Cancelled":
		return
	if reason == "Hit" and healed:
		_heal_burst(position, floor_y)
		for i in range(6):
			_mote(position, _around() * (3 + randf() * 3) + UP * (2 + randf() * 2), 0.4, 0.85, HEAL)
	elif reason == "Hit" or reason == "Countered":
		_splash(position, direction, 1)
	else:
		_splash(position, direction, 0.6)


# ======================================================================= the bold wave's timeline
# Undertow is the Bold Cartoon wave approved in Blender (wave_study/bold_wave.py), played on the kit's own
# timeline: 60 frames per game second from the release. Kit points are in the kit's axes from the
# caster's feet (x right, y forward, z up); the rig carries them out (spreading x and y, pushing y forward)
# and the whole wave is scaled to the cone's range.
const BOLD_FPS := 60.0
const BOLD_RADIUS := 8.0 # the crest's distance as built
const BOLD_ARC := 70.0 # degrees of arc
const BOLD_HEIGHT := 3.0
const BOLD_PIVOT := BOLD_RADIUS + 0.25 * BOLD_HEIGHT # its foot, that it falls over
const BOLD_LAND := BOLD_PIVOT + BOLD_HEIGHT * 0.8 # where the lip comes down
const BOLD_RANGE := 15.0 # the crest's reach as the kit has it
const BOLD_LAUNCH := 2.6 # where it erupts, ahead of the caster
const TRAVEL_END := 21
const SLAM := 27
const GONE := 32
# the rig: (frame, forward push, spread), and its height (frame, scale)
const BOLD_TRAVEL := [[0, -6, 0.75], [5, -2.3, 0.9], [11, 0, 1], [21, 5, 1.2], [27, 6, 1.23], [32, 6.4, 1.25]]
const BOLD_RISE := [[0, 0.02], [3, 1.4], [6, 0.9], [9, 1], [27, 1], [32, 0.03]]
# the last frame each topple stage (BoldWave0..5) is shown to
const BOLD_STAGES := [21.75, 23.25, 24.5, 25.5, 26.5, INF]

# The wave's colours (mat_bold): the back's bands, the hollow face's a step darker, then the shine dashes.
# Calibrated against Roblox's Neon curve (see _neon); the whites are lit SmoothPlastic.
const BOLD_LOOK := [
	["B0", Color8(61, 88, 110), NEON],
	["B1", Color8(69, 101, 125), NEON],
	["B2", Color8(91, 116, 130), NEON],
	["B3", Color8(225, 236, 244), LIT],
	["F0", Color8(58, 85, 105), NEON],
	["F1", Color8(67, 98, 119), NEON],
	["F2", Color8(88, 111, 123), NEON],
	["F3", Color8(195, 208, 218), LIT],
	["Shine", Color8(150, 150, 150), NEON],
]
const PETAL_LOOK := [[Color8(69, 101, 125), NEON], [Color8(94, 119, 130), NEON], [Color8(225, 236, 244), LIT]]
const RIPPLE := Color8(116, 125, 130) # Neon
const DOT := Color8(126, 128, 130) # the bubbles on its face (Neon)
const DROP_LIGHT := Color8(150, 225, 255)
const BUBBLE_TOON := Color8(205, 240, 255)


func _quad_in(u: float) -> float:
	return u * u


func _cubic_in(u: float) -> float:
	return u * u * u


func _expo_out(u: float) -> float:
	return 1.0 if u >= 1.0 else 1.0 - pow(2.0, -10.0 * u)


func _sine_out(u: float) -> float:
	return sin(u * PI / 2.0)


## Keys [frame, value, ...] read at frame f: linear between keys (or `shape` over each segment), held
## before the first and after the last. Returns [f, values...].
func _keyed(keys: Array, f: float, shape := Callable()) -> Array:
	if f <= keys[0][0]:
		return keys[0]
	for i in range(keys.size() - 1):
		var a: Array = keys[i]
		var b: Array = keys[i + 1]
		if f <= b[0]:
			var u: float = (f - a[0]) / (b[0] - a[0])
			if shape.is_valid():
				u = shape.call(u)
			var out := [f]
			for j in range(1, a.size()):
				out.append(a[j] + (b[j] - a[j]) * u)
			return out
	return keys[keys.size() - 1]


static func _rand(lo: float, hi: float) -> float:
	return lo + randf() * (hi - lo)


# Rig = {Base: Transform3D, Fit: float}

## Where the rig puts kit point (x, y, z) at frame f.
func _carried(rig: Dictionary, x: float, y: float, z: float, f: float) -> Vector3:
	var key := _keyed(BOLD_TRAVEL, f)
	var fit: float = rig.Fit
	return rig.Base * Vector3(x * key[2] * fit, z, -(y * key[2] + key[1]) * fit)


## A kit direction or velocity in the world (horizontal parts scaled to the range).
func _kit_vector(rig: Dictionary, x: float, y: float, z: float) -> Vector3:
	var fit: float = rig.Fit
	return rig.Base.basis * Vector3(x * fit, z, -y * fit)


## An outward direction on the wave's arc (kit x, y), within `spread` of its half-width either side.
static func _on_arc(spread: float) -> Vector2:
	var a := PI / 2.0 + deg_to_rad((randf() * 2.0 - 1.0) * BOLD_ARC * spread)
	return Vector2(cos(a), sin(a))


## How far out the crest is at frame f.
func _crest_reach(rig: Dictionary, f: float) -> float:
	var key := _keyed(BOLD_TRAVEL, f)
	return ((BOLD_RADIUS + 0.15) * key[2] + key[1]) * rig.Fit


## A kit piece on its keys (kit frames from when it appears): `path` is where it is ([frame, x, y, z]
## in the world, `shape` easing each segment), `sizes` its scale ([frame, scale], linear) times `size`;
## it is removed at the last size key.
func _keyed_piece(parts: Array, path: Array, shape: Callable, sizes: Array, size: float, turn: Transform3D, stretch := Vector3.ONE) -> void:
	var last: float = sizes[sizes.size() - 1][0]
	var update := func(t):
		var f: float = t * last
		var p := _keyed(path, f, shape)
		var s: float = _keyed(sizes, f)[1]
		_place_stretched(parts, FxLib.cfxyz(p[1], p[2], p[3]) * turn, maxf(s * size, 0.01), stretch)
	_animate(last / BOLD_FPS, update, func(): _destroy_all(parts))


## [frame, x, y, z] keys from (frame, position) pairs.
static func _path_at(pairs: Array) -> Array:
	var keys := []
	for i in range(0, pairs.size(), 2):
		var p: Vector3 = pairs[i + 1]
		keys.append([pairs[i], p.x, p.y, p.z])
	return keys


## One speed line from `at` along `direction`, covering about `distance` studs in `life` seconds as it
## slows (drag), `length` studs long.
func _streak(at: Vector3, direction: Vector3, distance: float, life: float, length: float, color = null) -> void:
	var drag := 8.0
	var part := _holder(FxLib.look_at(at, at + direction))
	_emitter(part, {
		"Texture": STREAK, "Color": FxLib.cseq(WHITE, color if color != null else WATER_LIGHT),
		"Orientation": "VelocityParallel", "EmissionDirection": "Front",
		"Speed": FxLib.nr(distance * drag / (1.0 - exp(-drag * life))), "Lifetime": FxLib.nr(life), "Drag": drag,
		"Squash": STREAK_SQUASH, "Size": FxLib.seq(0, length / STREAK_LENGTH * 0.4, 0.25, length / STREAK_LENGTH, 1, 0),
	}).emit(1)
	_expire(part, life + 0.1)


## One star glint twinkling at `at` (moving at `velocity`): snaps open to `size` and shuts over `life`.
func _twinkle(at: Vector3, velocity: Vector3, size: float, life: float) -> void:
	var part := _holder(FxLib.look_at(at, at + (velocity if velocity.length() > 0.01 else UP)))
	_emitter(part, {
		"Texture": SPARKLE, "Color": FxLib.cseq(WHITE), "Brightness": 1.4, "EmissionDirection": "Front",
		"Speed": FxLib.nr(velocity.length()), "Lifetime": FxLib.nr(life), "Rotation": FxLib.nr(-15, 15),
		"Size": FxLib.seq(0, 0, 0.33, size, 1, 0),
	}).emit(1)
	_expire(part, life + 0.1)


# ======================================================================= casts (wind-ups)
# Cast = {Parts, Update: Callable(progress, root_position, facing)}

static func _hand(root_position: Vector3, facing: Vector3) -> Vector3:
	return root_position + _flat(facing) * 1.1 + UP * 0.6


## Motes drawn in to a point over a cast (the kit's cast_gather): each starts somewhere round it, within
## `radius`, at its own moment, and flies in, shrinking away as it arrives. Returns [motes, update(progress, centre)].
func _gatherer(count: int, radius: float) -> Array:
	var motes := []
	var parts := []
	for i in range(count):
		var offset := Vector3(randf() * 2 - 1, randf() * 2 - 1, randf() * 1.3 - 0.5)
		offset = (offset.normalized() if offset.length() > 0.01 else UP) * radius * (0.7 + randf() * 0.3)
		var start := randf() * 0.7
		var part := _mesh("Orb", WATER_LIGHT, 1.0, 0.01, NEON)
		motes.append({"Part": part, "Offset": offset, "Start": start, "Length": maxf(1 - start - randf() * 0.1, 0.15), "Size": 0.6 + randf() * 0.4})
		parts.append(part)
	var update := func(progress: float, centre: Vector3):
		for m in motes:
			var p: FxPart = m.Part
			if not is_instance_valid(p):
				continue
			var t: float = (progress - m.Start) / m.Length
			if t <= 0 or t >= 1:
				p.transparency = 1.0
			else:
				var s: float = 0.6 + 0.4 * t / 0.17 if t < 0.17 else 1.0 - (t - 0.17) / 0.83
				p.transparency = 0.15
				p.size = _tsize("Orb") * _orb_scale(0.28 * m.Size * maxf(s, 0.05))
				p.cframe = FxLib.cf(centre + m.Offset * (1.0 - _ease_out(t)))
	return [parts, update]


## Tide Orb: a bubble swells in her hand.
func _orb_cast() -> Dictionary:
	var bubble := _mesh("Orb", GLOW, 0.45, 0.01, NEON)
	var edge := _rim("Orb")
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		if not is_instance_valid(bubble):
			return
		var d := 1.1 * _ease_out(progress)
		bubble.size = _tsize("Orb") * _orb_scale(maxf(d, 0.01))
		bubble.cframe = FxLib.cf(_hand(root_position, facing)) * FxLib.angles(progress * 6, progress * 9, 0)
		edge.size = bubble.size
		edge.cframe = bubble.cframe
	return {"Parts": [bubble, edge], "Update": update}


# Undertow: the kit's wind-up, where the wave will erupt (2.6 studs ahead of her): a ring of water swirling
# in, closing up and turning faster, drops and glints drawn in, a mound swelling up and squashing down
# wide. The cast's progress runs the kit's frames 1 to 21 (the release).
const UNDERTOW_RING := [[1, 3.4, 0], [8, 2.6, 1.2], [14, 1.6, 3], [20, 0.9, 5.5]] # (frame, radius, turn)
const UNDERTOW_MOUND := [[3, 0.3, 0.1], [10, 1.1, 1.4], [15, 1.35, 2], [18, 2, 0.8], [20, 2.2, 0.55]] # (frame, width, height)


func _shown(parts: Array, on: bool) -> void:
	for p in parts:
		if is_instance_valid(p):
			p.transparency = 0.0 if on else 1.0


func _undertow_cast(floor_y: float) -> Dictionary:
	var ring := _toon("BoldRing", WATER)
	var mound := _toon("BoldMound", WATER)
	var parts := []
	parts.append_array(ring)
	parts.append_array(mound)
	var pulled := []
	for i in range(14):
		var a := randf() * TAU
		var glint := i % 3 == 0
		var pieces: Array = [_mesh("Impact", WHITE, 1.0, 0.01, NEON)] if glint else _toon("BoldBlob", DROP_LIGHT)
		parts.append_array(pieces)
		pulled.append({
			"Parts": pieces, "Glint": glint,
			"Offset": Vector3(cos(a), 0, sin(a)) * _rand(3.5, 5) + UP * _rand(0.3, 2.2),
			"Start": randi_range(2, 11), "Size": 0.3 if glint else _rand(0.12, 0.18),
		})
	_shown(parts, false)
	var update := func(progress: float, root_position: Vector3, facing: Vector3):
		var f := 1.0 + 20.0 * progress
		var launch := _ground(root_position, floor_y) + _flat(facing) * BOLD_LAUNCH
		_shown(ring, f < 20.5)
		var r := _keyed(UNDERTOW_RING, f, _quad_in)
		_place_stretched(ring, FxLib.cf(launch) * FxLib.angles(0, r[2], 0), 1, Vector3(r[1], 1 + 0.15 * (3.4 - r[1]), r[1]))
		_shown(mound, f >= 3 and f < 20.5)
		var m := _keyed(UNDERTOW_MOUND, f, _ease_out)
		_place_stretched(mound, FxLib.cf(launch), 1, Vector3(m[1], m[2], m[1]))
		var centre := launch + UP * 0.6
		for p in pulled:
			var start: float = p.Start
			var on := f >= start and f < 19
			if p.Glint:
				if is_instance_valid(p.Parts[0]):
					p.Parts[0].transparency = 0.0 if on else 1.0
			else:
				_shown(p.Parts, on)
			if on:
				var u := _cubic_in((f - start) / (19 - start))
				var at: Vector3 = (launch + p.Offset).lerp(centre, u)
				var s: float = _keyed([[start, 0.3], [start + 3, 1], [19, 0.4]], f)[1] * p.Size
				var frame: Transform3D
				if p.Glint:
					frame = FxLib.look_at(at, _camera_position(at)) * FxLib.angles(deg_to_rad(90), 0, 0)
				else:
					frame = FxLib.cf(at)
				_place_all(p.Parts, frame, s)
	return {"Parts": parts, "Update": update}


## High Tide: three ropes of water spiral up round her into an orb overhead, motes drawn into it as it
## swells and wobbles; at the end she brings it down on herself, squashing it.
func _tide_cast(floor_y: float) -> Dictionary:
	var ropes := [_toon("Rope0", WATER), _toon("Rope1", WATER), _toon("Rope2", WATER)]
	var orb := _toon("OrbWater", WATER)
	var glint := _mesh("Orb", WHITE, 0.0, 0.01, NEON)
	var gathered := _gatherer(20, 3.2)
	var motes: Array = gathered[0]
	var gather: Callable = gathered[1]
	var glow := _holder(Transform3D())
	var l := _light(glow, WATER_LIGHT, 14, 0)
	var parts := [glint, glow]
	for rope in ropes:
		parts.append_array(rope)
	parts.append_array(orb)
	parts.append_array(motes)
	for rope in ropes:
		_place_all(rope, FxLib.cf(Vector3(0, -1000, 0)), 0.01)
	_place_all(orb, FxLib.cf(Vector3(0, -1000, 0)), 0.01)
	var update := func(progress: float, root_position: Vector3, _facing: Vector3):
		if not is_instance_valid(glint):
			return
		var feet := _ground(root_position, floor_y)
		# the ropes rise in the first 0.4 of the cast, turn 1.2 times by 0.7, then draw in by 0.83
		var spin := FxLib.angles(0, minf(progress / 0.7, 1.0) * TAU * 1.2, 0)
		var rise := minf(progress / 0.4, 1.0)
		var thin: float = 1.0 if progress < 0.7 else maxf(1.0 - (progress - 0.7) / 0.13, 0.01)
		for rope in ropes:
			_place_stretched(rope, FxLib.cf(feet + UP * 0.05) * spin, 1, Vector3(thin, maxf(_ease_out(rise), 0.01), thin))
		# the orb: appears at 0.2, swells to 1.45 by 0.83, then is brought down, stretching as it falls
		# and squashing flat on her
		var top := feet + UP * 7.4
		var at := top
		var stretch := Vector3.ONE
		var size := 0.01
		if progress >= 0.2 and progress < 0.83:
			var wobble := 0.07 * sin(progress * 60)
			size = 0.4 + 1.1 * progress
			stretch = Vector3(1 + wobble, 1 - wobble, 1 - wobble)
		elif progress >= 0.83:
			var u := (progress - 0.83) / 0.17
			if u < 0.75:
				var v := u / 0.75
				at = (top + UP * 0.5).lerp(feet + UP * 2, v * v)
				size = 1.45 + (1.1 - 1.45) * v
				stretch = Vector3(1, 1 + (1.8 / 1.1 - 1) * v, 1)
			else:
				var v := (u - 0.75) / 0.25
				at = (feet + UP * 2).lerp(feet + UP * 1, v)
				size = 1.1 + 0.8 * v
				stretch = Vector3(1, (1.8 / 1.1) * (1 - v) + (0.7 / 1.9) * v, 1)
		_place_stretched(orb, FxLib.cf(at), maxf(size, 0.01), stretch)
		glint.size = _tsize("Orb") * _orb_scale(0.36 * size)
		glint.cframe = FxLib.cf(at + Vector3(-0.38, 0.5, 0.55) * size)
		glint.transparency = 0.0 if progress >= 0.2 and progress < 0.97 else 1.0
		gather.call(clampf((progress - 0.2) / 0.63, 0.0, 1.0), top)
		glow.cframe = FxLib.cf(at)
		l.brightness = 0.0 if progress < 0.2 else 0.35 + 0.9 * minf((progress - 0.2) / 0.63, 1.0)
	return {"Parts": parts, "Update": update}


func new_cast(kind: String, floor_y: float) -> Dictionary:
	if kind == "Orb":
		return _orb_cast()
	elif kind == "Undertow":
		return _undertow_cast(floor_y)
	return _tide_cast(floor_y)


# ======================================================================= Undertow (RMB)

## The wave at one stage of its topple: its colour regions and its ink hull.
func _bold_wave(stage: int) -> Array:
	var parts := []
	for look in BOLD_LOOK:
		parts.append(_mesh("BoldWave%d%s" % [stage, look[0]], look[1], 0.0, 1.0, look[2], true))
	var ink := _mesh("BoldWave%dInk" % stage, INK, 0.0, 1.0)
	ink.double_sided = false
	parts.append(ink)
	return parts


func _petal() -> Array:
	var parts := []
	for k in range(PETAL_LOOK.size()):
		parts.append(_mesh("BoldPetalB%d" % k, PETAL_LOOK[k][0], 0.0, 0.01, PETAL_LOOK[k][1], true))
	var ink := _mesh("BoldPetalInk", INK, 0.0, 0.01)
	ink.double_sided = false
	parts.append(ink)
	return parts


## The release: impact stars where it bursts, speed lines shooting out ahead along the floor, a shock ring
## of foam, and the anime layer's flash, ring and glints.
func _undertow_release(rig: Dictionary, floor_y: float) -> void:
	var base: Transform3D = rig.Base
	var fit: float = rig.Fit
	var launch := base * Vector3(0, 0, -BOLD_LAUNCH)
	for i in range(3):
		_later(i / BOLD_FPS, _impact.bind(base * Vector3(_rand(-1.2, 1.2), _rand(0.8, 1.8), -(BOLD_LAUNCH + _rand(-0.3, 0.6))), _rand(1.8, 2.5)))
	for i in range(9):
		var arc := _on_arc(0.5)
		var out := _kit_vector(rig, arc.x, arc.y, 0).normalized()
		_later(randi_range(0, 2) / BOLD_FPS, _streak.bind(launch + out * 0.5 + UP * _rand(0.15, 0.9), out, _rand(9, 12) * fit, 9 / BOLD_FPS, _rand(2.5, 4)))
	for i in range(12):
		var a := (i + _rand(-0.4, 0.4)) / 12.0 * TAU
		var out := Vector3(cos(a), 0, sin(a))
		_foam(launch + out * 0.8 + UP * 0.2, 0.3, _rand(0.7, 1), out * _rand(1.8, 2.6) + UP * 0.15)
	_shockwave(_ground(launch, floor_y, 0.06), 4, 0.25, WATER_LIGHT)
	_flare(launch + UP * 1.2, 4.5, 0.15, WATER_LIGHT)
	_sparkles(launch + UP * 1.2, 8, 11, 0.8)
	_flash(launch + UP * 1.5, WATER_LIGHT, 22, 3, 0.3)
	_shake(launch, 0.25, 0.15)


func _lip() -> Dictionary:
	return LIP[randi() % LIP.size()]


## While it travels (kit frames 3 to 24): foam blobs flung up off the lip, star glints twinkling on the
## cap, bubbles rising off its back and popping, speed lines streaking behind it, and a wake of foam left
## on the floor behind its foot.
func _undertow_travel(rig: Dictionary, floor_y: float) -> void:
	var fit: float = rig.Fit
	for f in range(4, TRAVEL_END + 1):
		_later(f / BOLD_FPS, func():
			for n in range(2):
				var l := _lip()
				var spin := _rand(-2.5, 2.5)
				var v := _kit_vector(rig, l.Out[0] * _rand(16, 28) + l.Tangent[0] * spin, l.Out[1] * _rand(16, 28) + l.Tangent[1] * spin, _rand(5, 9))
				_fling(_toon("BoldBlob", FOAM), _carried(rig, l.Tip[0], l.Tip[1], l.Tip[2] + 0.15, f), v, 12 / BOLD_FPS, _rand(0.16, 0.3), GRAVITY, false, 0.0))
	for f in range(6, TRAVEL_END - 2 + 1, 2):
		_later(f / BOLD_FPS, func():
			for n in range(2):
				var l := _lip()
				var r: float = BOLD_RADIUS + 0.05 * l.H
				var a := _carried(rig, l.Out[0] * r, l.Out[1] * r, l.H + 0.2, f)
				var b := _carried(rig, l.Out[0] * r, l.Out[1] * r, l.H + 0.2, f + 6)
				_twinkle(a, (b - a) / (6 / BOLD_FPS), _rand(1, 1.5), 6 / BOLD_FPS))
	for f in range(5, TRAVEL_END + 3 + 1, 2):
		_later(f / BOLD_FPS, func():
			for n in range(2):
				var l := _lip()
				var r: float = BOLD_RADIUS - _rand(0.3, 0.9) * l.H
				var at := _carried(rig, l.Out[0] * r, l.Out[1] * r, _rand(0.3, 0.9) * l.H, mini(f, TRAVEL_END))
				var drift := _rand(-0.6, 0.6)
				var to := at + UP * _rand(1.2, 2) + _kit_vector(rig, l.Tangent[0] * drift, l.Tangent[1] * drift, 0)
				var life := randi_range(12, 18)
				_keyed_piece(_toon("BoldBlob", BUBBLE_TOON), _path_at([0, at, life, to]), _sine_out, [[0, 0.3], [3, 1], [life - 2, 1], [life, 1.5]], _rand(0.14, 0.26), Transform3D())
				_later(life / BOLD_FPS, _sparkles.bind(to, 2, 3, 0.35)))
	for f in range(6, TRAVEL_END - 1 + 1, 3):
		_later(f / BOLD_FPS, func():
			for n in range(2):
				var arc := _on_arc(0.42)
				var r := BOLD_RADIUS - 0.9 * BOLD_HEIGHT - _rand(0.5, 2)
				_streak(_carried(rig, arc.x * r, arc.y * r, _rand(0.3, 1.6), f), _kit_vector(rig, arc.x, arc.y, 0).normalized(), 3 * fit, 7 / BOLD_FPS, _rand(2.2, 3.5)))
	for f in range(3, TRAVEL_END - 1 + 1, 2):
		_later(f / BOLD_FPS, func():
			for n in range(2):
				var arc := _on_arc(0.4)
				var r := BOLD_RADIUS - 0.8 * BOLD_HEIGHT
				var at := _ground(_carried(rig, arc.x * r, arc.y * r, 0, f), floor_y, 0.08)
				_keyed_piece(_toon("BoldPatch%d" % randi_range(0, 1), FOAM), _path_at([0, at]), Callable(), [[0, 0.3], [3, 1], [16, 0]], _rand(0.4, 0.65), FxLib.angles(0, randf() * TAU, 0)))


## The crash (kit frame 26 on): white impact stars along where it lands, a wall of foam billows bursting
## up and rolling forward, drops flung off it, a carpet of foam, splash petals, ripple rings, speed lines,
## blue puddles; and the punch: hit-stop, shake, a screen pop, a shockwave, a flash, spray, wet ground.
func _undertow_crash(rig: Dictionary, floor_y: float) -> void:
	var fit: float = rig.Fit
	var base: Transform3D = rig.Base
	# landing(spread, extra) -> [point, outward]
	var landing := func(spread: float, extra: float) -> Array:
		var arc := _on_arc(spread)
		var r := BOLD_LAND + extra
		return [_carried(rig, arc.x * r, arc.y * r, 0, SLAM), _kit_vector(rig, arc.x, arc.y, 0).normalized()]
	var centre := _carried(rig, 0, BOLD_LAND, 0, SLAM)
	_later((SLAM - 1) / BOLD_FPS, func():
		for i in range(5):
			var at: Vector3 = landing.call(0.38, 0.0)[0]
			_later((i % 2) / BOLD_FPS, _impact.bind(at + UP * 1.2, _rand(2.2, 2.8))))
	_later(SLAM / BOLD_FPS, func():
		_hit_stop(0.06)
		_shake(centre, 0.8, 0.35)
		_pop(centre, 0.8, 0.18)
		_shockwave(_ground(centre, floor_y, 0.06), 9, 0.35, WATER_LIGHT)
		_flare(centre + UP * 1.5, 7, 0.18, WHITE)
		_sparkles(centre + UP * 1.5, 16, 14, 1)
		_flash(centre + UP * 2, WATER_LIGHT, 26, 3.5, 0.35)
		var forward := (centre - base.origin).normalized()
		_spray(FxLib.look_at(centre, centre + UP + forward * 0.4), 14, 30, FxLib.nr(20, 32), 1.4)
		_wet_ground(centre, 6 * fit, floor_y, 1.2))

	# the foam wall: two rows of billows along the line, the back row taller; swelling past full size,
	# hanging, shrinking away as they drift up
	var rows := [[13, 1.2, 1.4, 1.0], [10, 2.6, 2.8, 1.3]]
	for row in range(rows.size()):
		var spec: Array = rows[row]
		var count: int = spec[0]
		var reach: float = spec[1]
		var rise: float = spec[2]
		var size: float = spec[3]
		for i in range(count):
			var along := (i + _rand(-0.3, 0.3)) / (count - 1)
			var a := PI / 2.0 + deg_to_rad(-BOLD_ARC * 0.44 + BOLD_ARC * 0.88 * along)
			var x := cos(a)
			var y := sin(a)
			var out := _kit_vector(rig, x, y, 0).normalized()
			var middle := pow(sin(PI * clampf(along, 0.0, 1.0)), 0.7)
			var f0 := SLAM - 1 + randi_range(0, 2) + row
			var foot := _carried(rig, x * (BOLD_LAND - 0.6), y * (BOLD_LAND - 0.6), 0, SLAM)
			var last := 34 - randi_range(0, 8)
			var route := _path_at([0, foot + UP * 0.3, 8, foot + out * reach * fit + UP * rise * (0.45 + 0.75 * middle) * _rand(0.75, 1.25), 34, foot + out * (reach + 1.2) * fit + UP * (rise + 0.9)])
			var radius := size * (0.55 + 0.6 * middle) * _rand(0.75, 1.3)
			_later(f0 / BOLD_FPS, func():
				_keyed_piece(_toon("Billow%d" % randi_range(0, 2), FOAM), route, _expo_out, [[0, 0.2], [5, 1.25], [10, 1], [last - 12, 0.9], [last, 0]], radius, FxLib.angles(0, randf() * TAU, 0)))

	# round drops flung off the wall
	for i in range(16):
		var hit: Array = landing.call(0.46, 0.0)
		var at: Vector3 = hit[0]
		var out: Vector3 = hit[1]
		_later((SLAM + randi_range(0, 3)) / BOLD_FPS, func():
			_fling(_toon("BoldBlob", DROP_LIGHT), at + UP * _rand(0.8, 2), out * _rand(6, 11) * fit + UP * _rand(5, 9), 30 / BOLD_FPS, _rand(0.14, 0.22), GRAVITY, false, 0.0))

	# the foam carpet: low patches spreading out over the floor, lingering, fizzling away
	for i in range(12):
		var hit: Array = landing.call(0.5, _rand(-0.5, 1.5))
		var at: Vector3 = hit[0]
		var out: Vector3 = hit[1]
		var f0 := SLAM + 2 + randi_range(0, 3)
		var last := SLAM + 40 + randi_range(-4, 6) - f0
		var floor_at := _ground(at, floor_y, 0.08)
		_later(f0 / BOLD_FPS, func():
			_keyed_piece(_toon("BoldPatch%d" % randi_range(0, 1), FOAM), _path_at([0, floor_at, 30, floor_at + out * _rand(2, 3.5) * fit]), _expo_out, [[0, 0.2], [8, 1.35], [last - 10, 1.1], [last, 0]], _rand(0.8, 1.2), FxLib.angles(0, randf() * TAU, 0)))

	# splash petals: fat drops standing up out of the floor, splaying outward as they grow, falling away
	for i in range(14):
		var along := (i + _rand(-0.3, 0.3)) / 13.0
		var a := PI / 2.0 + deg_to_rad(-BOLD_ARC * 0.45 + BOLD_ARC * 0.9 * along)
		var x := cos(a)
		var y := sin(a)
		var out := _kit_vector(rig, x, y, 0).normalized()
		var middle := pow(sin(PI * clampf(along, 0.0, 1.0)), 0.6)
		var length := (1.6 + 1.6 * middle) * _rand(0.8, 1.15)
		var r := BOLD_LAND + _rand(-0.4, 0.6)
		var at := _ground(_carried(rig, x * r, y * r, 0, SLAM), floor_y)
		var tilt := _rand(0.25, 0.45)
		_later((SLAM + randi_range(0, 2)) / BOLD_FPS, func():
			var parts := _petal()
			var update := func(t):
				var f: float = t * 17
				var lean: float = _keyed([[0, tilt * 0.5], [6, tilt], [16, tilt * 2.2]], f, _ease_out)[1]
				var s := _keyed([[0, 0.4, 0.05], [3, 0.85, 1.15], [6, 1, 1], [12, 0.9, 0.75], [17, 0.3, 0.001]], f)
				_place_stretched(parts, FxLib.look_at(at, at + out) * FxLib.angles(-lean, 0, 0), length, Vector3(s[1], maxf(s[2], 0.01), s[1]))
			_animate(17 / BOLD_FPS, update, func(): _destroy_all(parts)))

	# ripple rings racing out over the floor from three points along the landing line
	for along in [-0.3, 0.0, 0.3]:
		var a := PI / 2.0 + deg_to_rad(BOLD_ARC * along)
		var at := _ground(_carried(rig, cos(a) * BOLD_LAND, sin(a) * BOLD_LAND, 0, SLAM), floor_y, 0.02)
		_later((SLAM + 1) / BOLD_FPS, func():
			var ring := [_mesh("BoldRipple", RIPPLE, 0.0, 0.01, NEON, true)]
			var update := func(t):
				var k := _keyed([[0, 0.5, 1], [8, 2.3, 0.7], [16, 3.3, 0.3]], t * 15, _ease_out)
				_place_stretched(ring, FxLib.cf(at), k[1] * fit, Vector3(1, k[2], 1))
			_animate(15 / BOLD_FPS, update, func(): _destroy_all(ring)))

	# speed lines flung out along the floor from the impact
	for i in range(12):
		var hit: Array = landing.call(0.55, 0.0)
		var at: Vector3 = hit[0]
		var out: Vector3 = hit[1]
		_later((SLAM + randi_range(0, 1)) / BOLD_FPS, _streak.bind(at + UP * _rand(0.2, 0.8), out, _rand(6, 9) * fit, 8 / BOLD_FPS, _rand(2.5, 4)))

	# puddles: flat blue splats spreading where it landed, drying away
	for i in range(8):
		var at: Vector3 = landing.call(0.45, _rand(0, 2.5))[0]
		var f0 := SLAM + 3 + randi_range(0, 3)
		var last := SLAM + 52 + randi_range(-6, 6) - f0
		_later(f0 / BOLD_FPS, func():
			_keyed_piece(_toon("BoldPatch%d" % randi_range(0, 1), WATER), _path_at([0, _ground(at, floor_y, 0.03)]), Callable(), [[0, 0.2], [7, 1.25], [last - 14, 1.1], [last, 0]], _rand(0.9, 1.4), FxLib.angles(0, randf() * TAU, 0), Vector3(1, 0.375, 1)))


## The wave: it bursts up 2.6 studs ahead of her with an overshoot and races out across the cone for
## 0.35 s, then topples forward, slams down 0.1 s later and sinks away into the foam it throws up.
## Enemies are splashed as the crest reaches them, allies healed as it washes over them.
func undertow(root: Combatant, direction: Vector3, range_: float, angle: float, hits: Array, healed: Array, floor_y: float) -> void:
	var dir := _flat(direction)
	var origin := _ground(root.global_position, floor_y)
	var rig := {"Base": FxLib.look_at(origin, origin + dir), "Fit": range_ / BOLD_RANGE}

	var stages := []
	for k in range(6):
		stages.append(_bold_wave(k))
	var bubbles := _toon("BoldBubbles", DOT, 1.0, NEON, true)
	for parts in stages + [bubbles]:
		for p in parts:
			p.visible = false
	var state := {"Current": -1}
	var update := func(t):
		var f: float = t * GONE
		var stage := 0
		while f > BOLD_STAGES[stage]:
			stage += 1
		if stage != state.Current:
			for k in range(stages.size()):
				for p in stages[k]:
					if is_instance_valid(p):
						p.visible = k == stage
			for p in bubbles:
				if is_instance_valid(p):
					p.visible = stage == 0
			state.Current = stage
		var key := _keyed(BOLD_TRAVEL, f)
		var frame: Transform3D = rig.Base * FxLib.cfxyz(0, 0, -key[1] * rig.Fit)
		var stretch := Vector3(key[2] * rig.Fit, _keyed(BOLD_RISE, f)[1], key[2] * rig.Fit)
		_place_stretched(stages[stage], frame, 1, stretch)
		if stage == 0:
			_place_stretched(bubbles, frame, 1, stretch)
	var done := func():
		for parts in stages:
			_destroy_all(parts)
		_destroy_all(bubbles)
	_animate(GONE / BOLD_FPS, update, done)

	_undertow_release(rig, floor_y)
	_undertow_travel(rig, floor_y)
	_undertow_crash(rig, floor_y)

	for target in hits:
		if not is_instance_valid(target):
			continue
		var tp: Vector3 = target.global_position
		var away := _flat(tp - origin)
		_later(_arrival(rig, Vector3(tp.x - origin.x, 0, tp.z - origin.z).length()), func():
			if is_instance_valid(target) and not target.removed:
				_splash(target.global_position, away, 0.9))
	for target in healed:
		if not is_instance_valid(target):
			continue
		var tp: Vector3 = target.global_position
		_later(_arrival(rig, Vector3(tp.x - origin.x, 0, tp.z - origin.z).length()), func():
			if is_instance_valid(target) and not target.removed:
				_heal_burst(target.global_position, floor_y))


## When the crest reaches `distance` (it stops at the end of its travel).
func _arrival(rig: Dictionary, distance: float) -> float:
	var f := 0.0
	while f <= TRAVEL_END:
		if _crest_reach(rig, f) >= distance:
			return f / BOLD_FPS
		f += 0.25
	return TRAVEL_END / BOLD_FPS


# ======================================================================= Surf (SPACE)

## She rides a board of water while a great wave curls over her from behind (spray off its lip, foam
## churning at its foot, a V of wake); it crashes forward as she lands.
func surf(root: Combatant, from: Vector3, to: Vector3, startup: float, duration: float, floor_y: float) -> void:
	var dir := _flat(to - from)
	var barrel := _toon("Barrel", WATER)
	var board := _toon("Board", WATER_LIGHT)
	var lip := _holder(FxLib.cf(from))
	var lip_spray := _emitter(lip, {
		"Texture": STREAK, "Color": FxLib.cseq(WHITE, WATER_LIGHT), "Orientation": "VelocityParallel",
		"EmissionDirection": "Front", "SpreadAngle": Vector2(25, 40), "Speed": FxLib.nr(10, 18),
		"Lifetime": FxLib.nr(0.15, 0.25), "Drag": 4.0, "Rate": 90.0, "Squash": STREAK_SQUASH, "Size": FxLib.seq(0, 0.6, 1, 0),
	})
	lip_spray.enabled = false
	var total := startup + duration
	var run := {"NextWake": 0.0, "Crashed": false, "Last": root.global_position}
	_place_all(barrel, FxLib.cf(from), 0.01)
	_place_all(board, FxLib.cf(from), 0.01)
	var update := func(t):
		var age: float = t * (total + 0.18)
		if is_instance_valid(root):
			run.Last = root.global_position
		var feet := _ground(run.Last, floor_y)
		var riding := age >= startup and age <= total
		var u := clampf((age - startup) / duration, 0.0, 1.0)
		# the barrel stands 5 studs behind her (its crest 2 behind, its lip curling over her)
		var grow := minf(maxf(age - startup + 0.05, 0.0) / 0.08, 1.0)
		var height: float = _ease_out(grow) if age <= total else 1.0 - (age - total) / 0.18
		var reach: float = 0.0 if age <= total else (age - total) / 0.18 * 2
		var foot := feet - dir * (5 - reach)
		_place_stretched(barrel, FxLib.look_at(foot, foot + dir), 1, Vector3(1, maxf(height, 0.01), 1))
		_place_stretched(board, FxLib.look_at(feet + UP * 0.35, feet + UP * 0.35 + dir), 1.3 * grow + 0.01 if riding else 0.01, Vector3.ONE)
		if is_instance_valid(lip):
			lip.cframe = FxLib.look_at(feet + UP * 4 + dir * 0.3, feet + UP * 3.5 + dir * 3)
			lip_spray.enabled = riding
		if riding and _now() >= run.NextWake:
			run.NextWake = _now() + 0.03
			var across := _side(dir)
			for s in [-1, 1]:
				_foam(feet - dir * 2.4 + across * s * 2.4 + UP * 0.15, 0.55, 0.85 + randf() * 0.2, (-dir + across * s * 2.6) * 1)
			_foam(feet - dir * 1.4 + across * (randf() - 0.5) * 3.6 + UP * 0.35, 0.37, 0.9 + randf() * 0.3, -dir * 1.5 + UP * 0.6)
			_drop(feet + UP * 3.9 + dir * 0.6 + across * (randf() - 0.5) * 3.2, dir * (4 + randf() * 4) + UP * 2, 0.37, 1)
		if u >= 1 and not run.Crashed:
			run.Crashed = true
			var at := feet + dir * 1.2
			_crown(at, 1.4, 0.33)
			_splash(at + UP * 1.6, dir, 0.8)
			for i in range(1, 7):
				var a := (randf() - 0.5) * 2.4
				_later(i * 0.015, _foam.bind(at + dir * (0.6 + randf() * 1.5) + _side(dir) * a * 1.6 + UP * 0.4, 0.5, 0.9 + randf() * 0.3, dir * 1.4 + _side(dir) * a + UP * 0.6))
			_flash(at + UP * 2, WATER_LIGHT, 18, 3, 0.3)
	var done := func():
		_destroy_all(barrel)
		_destroy_all(board)
		_expire(lip, 0.3)
		if is_instance_valid(lip_spray):
			lip_spray.enabled = false
	_animate(total + 0.18, update, done)


## Hasted: she skates on a stream of water laid down behind her as she moves, water streaming back off
## her shoulders and splashing up from her feet, for `duration`.
func haste_stream(root: Combatant, duration: float, floor_y: float) -> void:
	var trails := []
	for s in [-1, 1]:
		trails.append(_trail(root, Vector3(s * 0.75, 1.4, 0.2), Vector3(s * 0.75, 0.2, 0.2), WATER_TRAIL, 0.3, false))
	var run := {"Last": root.global_position, "NextStreak": 0.0, "NextSplash": _now() + 0.2}
	var update := func(t):
		if not is_instance_valid(root) or root.removed:
			return
		var at := _now()
		var pos := root.global_position
		var last: Vector3 = run.Last
		var moved := Vector3(pos.x - last.x, 0, pos.z - last.z)
		run.Last = pos
		if moved.length() < 0.02 or t >= 1:
			return
		var heading := moved.normalized()
		var feet := _ground(pos, floor_y, 0.08)
		if at >= run.NextStreak:
			run.NextStreak = at + 0.035
			# a flat streak of water on the floor, pointing back along her path, thinning away
			var streak := _toon("Drop", WATER_LIGHT, 0.01)
			var frame := FxLib.look_at(feet, feet - heading)
			var grow := func(u):
				_place_stretched(streak, frame, 2.4, Vector3(maxf(2.4 * (1 - u) + 0.2, 0.01), 0.35 * (1 - u) + 0.05, 2.6 - u))
			_animate(0.5, grow, func(): _destroy_all(streak))
		if at >= run.NextSplash:
			run.NextSplash = at + 0.2
			_crown(feet - heading * 0.4, 0.45, 0.23, null, false)
			_drops(feet + UP * 0.3, -heading, 60, 3, FxLib.nr(2, 4), FxLib.nr(3, 5), 0.8)
	var done := func():
		for pieces in trails:
			for k in [1, 2]:
				if is_instance_valid(pieces[k]):
					pieces[k].position = Vector3(0, 0.8, 0)
			for node in pieces:
				_expire(node, 0.4)
	_animate(duration, update, done)


# ======================================================================= Riptide Bubble (Q)
const DOME_SQUASH := 0.85 # the shell's height over its radius
const DOME_RISE := 0.067 # from the geyser bursting up to the dome forming


## Cast at the cursor: a geyser bursts out of the ground at `position` (with a crown of water) and falls
## back into a dome of water `radius` round it: a glass shell with a glowing lining, three currents winding
## up its sides and a ring of foam round its foot (turning slowly), glints on its face, bubbles rising
## inside. After `duration` it bursts.
func new_dome(id: int, position: Vector3, radius: float, duration: float, floor_y: float) -> void:
	var centre := _ground(position, floor_y, 0.02)
	var geyser := _toon("Column", WATER)
	_place_all(geyser, FxLib.cf(centre), 0.01)
	var rise := func(t):
		var w: float
		var h: float
		if t < 0.38:
			var u := _ease_out(t / 0.38)
			w = 0.9 + 0.2 * u
			h = 1.7 * u
		else:
			var u := _ease_out((t - 0.38) / 0.62)
			w = 1.1 + 0.5 * u
			h = 1.7 * (1 - u)
		_place_stretched(geyser, FxLib.cf(centre), 1, Vector3(w, maxf(h, 0.01), w))
	_animate(0.22, rise, func(): _destroy_all(geyser))
	_crown(centre, 1.4, 0.3)
	_flash(centre + UP * 2, WATER_LIGHT, 18, 3, 0.27)
	var dome := {
		# Glass, with a faint glowing lining just inside that gives it its water colour
		"Shell": _mesh("DomeShell", BUBBLE, 0.35, 0.01, "Glass"),
		"Tint": _mesh("DomeShell", GLOW, 0.82, 0.01, NEON),
		"Rim": _rim("DomeShell"),
		"Streams": [_toon("DomeStream0", WATER, 0.01), _toon("DomeStream1", WATER, 0.01), _toon("DomeStream2", WATER, 0.01)],
		"Foam": _toon("DomeFoam", FOAM, 0.01),
		"Glints": [],
		"Centre": centre, "Radius": radius, "Born": _now() + DOME_RISE, "EndsAt": _now() + duration,
		"Hit": -1.0, "NextBubble": _now() + 0.2,
	}
	var hide: Array = [dome.Shell, dome.Tint, dome.Rim] + dome.Foam
	for stream in dome.Streams:
		hide.append_array(stream)
	_place_all(hide, FxLib.cf(centre), 0.01)
	for i in range(3):
		var g := _mesh("Orb", WHITE, 0.0, 0.01, NEON)
		g.transparency = 1.0
		dome.Glints.append(g)
	_domes[id] = dome


## An enemy projectile swallowed at `position`: a crown of water bursts out of the surface where it
## landed (with an impact frame and drops), and the dome jolts.
func dome_hit(id: int, position: Vector3) -> bool:
	var dome = _domes.get(id)
	if dome == null:
		return false
	dome.Hit = _now()
	var c: Vector3 = dome.Centre
	var r: float = dome.Radius
	var out := Vector3(position.x - c.x, 0, position.z - c.z)
	out = out.normalized() if out.length() > 0.01 else Vector3(1, 0, 0)
	var height := clampf(position.y - c.y, 0.3, r * DOME_SQUASH * 0.9)
	# the point on the shell at that height, and the shell's normal there
	var across := r * sqrt(maxf(1.0 - pow(height / (r * DOME_SQUASH), 2), 0.04))
	var contact := c + out * across * 0.98 + UP * height
	var normal := (out * (across / r) + UP * (height / (r * DOME_SQUASH * DOME_SQUASH))).normalized()
	_crown(contact, 0.55, 0.27, normal, true)
	_impact(contact, 1.2)
	_drops(contact, out, 70, 6, FxLib.nr(3, 6), FxLib.nr(3, 6), 0.8)
	_flash(contact, WATER_LIGHT, 10, 2, 0.2)
	return true


## The dome bursts from within: an impact frame, a crown, billows of water and foam thrown out round it,
## drops and spray.
func _burst_dome(dome: Dictionary) -> void:
	var R: float = dome.Radius
	var c: Vector3 = dome.Centre
	var top := c + UP * R * DOME_SQUASH * 0.6
	_impact(top, 2.6)
	_crown(c, R * 0.45, 0.37)
	for i in range(10):
		var a := i / 10.0 * TAU
		var out := Vector3(cos(a), 0, sin(a))
		_billow(i % 2 == 1, c + UP, c + out * R * 0.9 + UP * (0.6 + (i % 3) * 0.8), 0.117, 0.43, 0.7 + randf() * 0.25, out * 1.2 + UP * 0.6)
	_drops(top, Vector3(1, 0, 0), 180, 16, FxLib.nr(4, 8), FxLib.nr(5, 9), 0.75)
	_spray(FxLib.look_at(top, top + UP), 10, 90, FxLib.nr(10, 16), 1.2)
	_flash(top, WATER_LIGHT, 18, 3, 0.3)


func _update_domes() -> void:
	var at := _now()
	for id in _domes.keys():
		var dome: Dictionary = _domes[id]
		var age: float = at - dome.Born
		var left: float = dome.EndsAt - at
		if left <= 0:
			_destroy_all([dome.Shell, dome.Tint, dome.Rim])
			_destroy_all(dome.Glints)
			for stream in dome.Streams:
				_destroy_all(stream)
			_destroy_all(dome.Foam)
			_domes.erase(id)
			_burst_dome(dome)
			continue
		var R: float = dome.Radius
		var c: Vector3 = dome.Centre
		# forming: out of the geyser, overshooting tall, then settling; swelling just before it bursts
		var wide: float
		var tall: float
		if age < 0:
			wide = 0.01
			tall = 0.01
		elif age < 0.117:
			var u := _ease_out(age / 0.117)
			wide = 0.1 + 1.02 * u
			tall = 1.25 * u
		elif age < 0.2:
			var u := (age - 0.117) / 0.083
			wide = 1.12 - 0.12 * u
			tall = 1.25 - 0.25 * u
		else:
			wide = 1.0
			tall = 1.0
		if left < 0.067:
			var u := 1.0 - left / 0.067
			wide = 1.0 + 0.15 * u
			tall = 1.0 + 0.2 * u
		# a jolt where a shot struck: pinched in and stretched up, then back
		var since: float = at - dome.Hit
		var jolt: float = since / 0.05 if since < 0.05 else (1.0 - (since - 0.05) / 0.1 if since < 0.15 else 0.0)
		var stretch := Vector3(wide * (1 - 0.05 * jolt), maxf(tall * (1 + 0.06 * jolt), 0.01), wide * (1 + 0.04 * jolt))
		var frame := FxLib.cf(c)
		var turn := frame * FxLib.angles(0, maxf(age, 0.0) * TAU * 0.35, 0)
		_place_stretched([dome.Shell, dome.Rim], frame, R, stretch)
		_place_stretched([dome.Tint], frame, R * 0.96, stretch)
		for stream in dome.Streams:
			_place_stretched(stream, turn, R, stretch)
		_place_stretched(dome.Foam, turn, R, stretch)
		# glints on its face toward the camera's side, high on the left
		var shown := age > 0.067 and left > 0.067
		for i in range(dome.Glints.size()):
			var glint: FxPart = dome.Glints[i]
			if not is_instance_valid(glint):
				continue
			var a := deg_to_rad(125 + i * 13)
			glint.transparency = 0.0 if shown else 1.0
			glint.size = _tsize("Orb") * _orb_scale(0.25 * R)
			glint.cframe = FxLib.cf(c + Vector3(cos(a) * 0.55 * R * stretch.x, (sin(a) * 0.55 * DOME_SQUASH + 0.25) * R * stretch.y, 0.62 * R * stretch.z))
		# bubbles rising inside
		if age > 0.2 and at >= dome.NextBubble:
			dome.NextBubble = at + 0.1
			_mote(c + _around() * R * 0.55 + UP * 0.3, UP * (2 + randf() * 1.2), 0.5, 0.9 + randf() * 0.4)


# ======================================================================= Whirlpool (E)
const BASIN_RADIUS := 5.05 # the basin mesh's rim


func _set_rate(list: Array, total: float) -> void:
	for e in list:
		if is_instance_valid(e):
			e.rate = total / list.size()


## The vortex opens at `position` and spins up over `gather` seconds (basin, foam arms, a rolling foam
## rim, foam and drops spiralling down into its eye), then collapses with suction lines rushing in.
func whirlpool(position: Vector3, radius: float, gather: float, floor_y: float) -> void:
	var centre := _ground(position, floor_y, 0.02)
	var k := radius / BASIN_RADIUS
	var pieces := [_toon("Basin", WATER), _toon("RimFoam", FOAM)]
	for i in range(4):
		pieces.append(_toon("VortexArm%d" % i, FOAM))
	for piece in pieces:
		_place_all(piece, FxLib.cf(centre), 0.01)
	var total := gather + 0.27
	var glow := _holder(FxLib.cf(centre + UP * 1.5))
	var l := _light(glow, WATER_LIGHT, radius * 2.5, 0)
	_tween(l, gather, {"brightness": 0.9}, true)
	_expire(glow, total)
	# the anime layer: a glow welling up in the eye, suction lines and sparkles drawn in from all round the
	# rim (faster and thicker as it spins up), and a glowing ring closing in on the eye
	var eye := _holder(FxLib.cf(centre + UP * 0.8))
	var eye_glow := _emitter(eye, {
		"Texture": SOFT, "Color": FxLib.cseq(WATER_LIGHT), "Lifetime": FxLib.nr(0.2), "Speed": FxLib.nr(0),
		"Rate": 30.0, "Size": FxLib.seq(0, 0.1, 1, 0.1), "Transparency": FxLib.seq(0, 0.45, 1, 1),
	})
	var rim_ring := _holder(FxLib.cf(centre + UP * 1.1))
	var suction := _ring_emitters(rim_ring, 14, radius * 1.25, true, 0, {
		"Texture": STREAK, "Color": FxLib.cseq(WHITE, WATER_LIGHT), "Orientation": "VelocityParallel",
		"Speed": FxLib.nr(radius * 1.1 / 0.28), "Lifetime": FxLib.nr(0.24, 0.28), "Size": FxLib.seq(0, 0.35, 0.4, 0.8, 1, 0),
		"Squash": STREAK_SQUASH, "Transparency": FxLib.seq(0, 1, 0.2, 0, 1, 0.3),
	})
	var drawn := _ring_emitters(rim_ring, 10, radius * 1.2, true, 0, {
		"Texture": SPARKLE, "Color": FxLib.cseq(WHITE, WATER_LIGHT), "Speed": FxLib.nr(radius * 1.1 / 0.55),
		"SpreadAngle": Vector2(12, 12), "Lifetime": FxLib.nr(0.5, 0.55), "Size": FxLib.seq(0, 0, 0.2, 0.9, 1, 0.2),
	})
	# the pull ring: a glowing ring on the floor just outside the basin, closing in on it, again and again
	for i in range(floori(gather / 0.25) + 1):
		_later(i * 0.25, func():
			var part := _holder(FxLib.cf(_ground(centre, floor_y, 0.1)))
			_emitter(part, {
				"Texture": SHOCK, "Color": FxLib.cseq(WATER_LIGHT), "Orientation": "VelocityPerpendicular",
				"EmissionDirection": "Top", "Speed": FxLib.nr(0.01), "Lifetime": FxLib.nr(0.4),
				# its edge (0.8 * Size) closes from 1.5 to 1 times the radius
				"Size": FxLib.seq(0, radius * 1.9, 1, radius * 1.25), "Transparency": FxLib.seq(0, 1, 0.3, 0.25, 1, 1),
			}).emit(1)
			_expire(part, 0.5))
	_later(gather + 0.067, func():
		if is_instance_valid(eye_glow):
			eye_glow.rate = 0.0
		_set_rate(suction, 0)
		_set_rate(drawn, 0))
	_expire(eye, total + 0.4)
	_expire(rim_ring, total + 0.6)
	var update := func(t):
		var age: float = t * total
		var charge := minf(age / gather, 1.0)
		if age < gather + 0.067:
			_set_rate(suction, 25 + 140 * charge * charge)
			_set_rate(drawn, 12 + 40 * charge)
		var eye_size := radius * (0.25 + 0.35 * charge * charge)
		if is_instance_valid(eye_glow):
			eye_glow.set_prop("Size", FxLib.seq(0, eye_size, 1, eye_size * 1.3))
		# spinning faster and faster
		var spin: float = -TAU * 3.2 * t * t
		# opening wide and tall with an overshoot, settling, holding, then collapsing to a point
		var wide: float
		var tall: float
		if age < 0.15:
			var u := _ease_out(age / 0.15)
			wide = 0.15 + 0.93 * u
			tall = 1.25 * u
		elif age < 0.233:
			var u := (age - 0.15) / 0.083
			wide = 1.08 - 0.08 * u
			tall = 1.25 - 0.25 * u
		elif age < gather + 0.067:
			wide = 1.0
			tall = 1.0
		else:
			var u := _ease_out(minf((age - gather - 0.067) / 0.183, 1.0))
			wide = 1.0 - 0.8 * u
			tall = 1.0 - 0.5 * u
		var frame := FxLib.cf(centre) * FxLib.angles(0, spin, 0)
		for piece in pieces:
			_place_stretched(piece, frame, maxf(wide * k, 0.01), Vector3(1, maxf(tall / wide, 0.01), 1))
	var done := func():
		for piece in pieces:
			_destroy_all(piece)
	_animate(total, update, done)
	# foam, bubbles and drops drawn round and down into the eye; the kit's angle a (Blender x = cos a,
	# y = sin a) is (cos a, -sin a) here, Blender's y running along -Z
	for i in range(1, 19):
		var life := 0.37 + randf() * 0.2
		var r0 := radius * (0.75 + randf() * 0.25)
		var a0 := randf() * TAU
		_later(0.067 + (i - 1) * 0.033, func():
			var kind := i % 4
			var piece: Array
			var size: float
			if kind == 2:
				piece = [_mesh("Orb", WATER_LIGHT, 0.15, 0.01, NEON)]
				size = _orb_scale(0.28 * 1.1)
			elif kind == 3:
				piece = _toon("Drop", WATER, 0.01)
				size = 1.2
			else:
				piece = _toon("Cloud", FOAM, 0.01)
				size = 0.5
			var spiral := func(t):
				var r: float = r0 * (1 - t) + 0.3 * t
				var a: float = a0 - 1.4 * TAU * t
				var floor_lift := 0.05 + 1.0 * pow(minf(r, radius) / radius, 1.8)
				_place_all(piece, FxLib.cf(centre + Vector3(cos(a) * r, floor_lift * k + 0.35, -sin(a) * r)) * FxLib.angles(0, a, 0), maxf(size * (1 - pow(t, 3)), 0.01))
			_animate(life, spiral, func(): _destroy_all(piece)))
	# the collapse: streaks rushing in from all round to the centre
	_later(maxf(gather - 0.12, 0.0), func():
		for i in range(1, 19):
			var a := i / 18.0 * TAU + (randf() - 0.5) * 0.2
			var from := centre + Vector3(cos(a), 0, sin(a)) * (radius + 1 + randf() * 2) + UP * (0.5 + randf() * 2.3)
			_later(randf() * 0.12, _spray.bind(FxLib.look_at(from, centre + UP * 1.4), 1, 0.0, FxLib.nr(40, 50), 1.1)))


## The whirlpool erupts: a white-hot flash, a column of water and foam billows mushrooming up, rings of
## billows rolling out along the floor, jets of water, drops thrown high and raining back, wet ground.
func whirlpool_burst(position: Vector3, radius: float, floor_y: float) -> void:
	var centre := _ground(position, floor_y)
	var k := radius / 4.6 # the kit's pool was 4.6 studs across
	# the punch: everything holds on the white-hot first frame, the camera kicks, the screen pops
	_hit_stop(0.07)
	_shake(centre, 0.9 * k, 0.45)
	_pop(centre, 1, 0.16)
	# the glow and anime layer over the blast
	_flare(centre + UP * 2, 10 * k, 0.25, WATER_LIGHT)
	# (out past the ring of billows rolling along the floor, about 7 * k)
	_shockwave(_ground(centre, floor_y, 0.12), 15 * k, 0.35, WATER_LIGHT)
	_later(0.06, _shockwave.bind(_ground(centre, floor_y, 0.1), 12 * k, 0.5, WATER_LIGHT))
	_speed_lines(centre + UP * 0.8, 30, 2.5 * k, FxLib.nr(55, 75), 6 * k, 0.15)
	_sparkles(centre + UP * 5, 36, 60 * k, 1.6)
	var dust := _holder(FxLib.cf(centre + UP * 1.5))
	dust.size = Vector3(radius * 2.2, 2, radius * 2.2)
	_emitter(dust, {
		"Texture": SOFT, "Color": FxLib.cseq(WATER_LIGHT), "Shape": "Box", "Speed": FxLib.nr(0.5, 2),
		"SpreadAngle": Vector2(180, 180), "Acceleration": Vector3(0, 2.5, 0), "Lifetime": FxLib.nr(1, 1.7),
		"Size": FxLib.seq(0, 0, 0.15, 0.9, 1, 0), "Transparency": FxLib.seq(0, 0, 0.7, 0.2, 1, 1),
	}).emit(40)
	_expire(dust, 1.8)
	var core := _mesh("Orb", WHITE, 0.0, 0.01, NEON)
	core.cframe = FxLib.cf(centre + UP * 1.8)
	var blast := func(t):
		var d: float
		if t < 0.35:
			d = 0.9 + 4.7 * _ease_out(t / 0.35)
		elif t < 0.6:
			d = 5.6 + 1.4 * (t - 0.35) / 0.25
		else:
			d = 7 * (1 - (t - 0.6) / 0.4)
		d *= 0.65
		if is_instance_valid(core):
			core.size = _tsize("Orb") * _orb_scale(maxf(d * k, 0.01))
			core.cframe = FxLib.cf(centre + UP * 1.8)
	_animate(0.14, blast, func(): if is_instance_valid(core): core.queue_free())
	_impact(centre + UP * 2.2, 4.8 * k)
	_later(0.05, _impact.bind(centre + UP * 4, 3.4 * k))
	# the column, mushrooming at the top
	for i in range(18):
		var t := i / 17.0
		var a := randf() * TAU
		var spread := (0.6 + 1.6 * t * t) * (0.6 + randf() * 0.4) * k
		var to := centre + Vector3(cos(a) * spread, 1.2 + 8 * t, sin(a) * spread)
		var white := t > 0.55 or i % 3 == 0
		_later(t * 0.08, _billow.bind(white, centre + UP, to, 0.1 + 0.08 * t, 0.8 + randf() * 0.23, (1.2 + 1.1 * t) * (0.9 + randf() * 0.2) * k, Vector3(cos(a) * 0.8, 1.5, sin(a) * 0.8)))
	for i in range(1, 8):
		var a := i / 7.0 * TAU + (randf() - 0.5) * 0.4
		var to := centre + Vector3(cos(a) * 3 * k, 9 + (randf() - 0.5) * 1.2, sin(a) * 3 * k)
		_later(0.08, _billow.bind(true, centre + UP * 6, to, 0.17, 0.77 + randf() * 0.17, (1.6 + randf() * 0.4) * k, Vector3(cos(a) * 1.6, 1, sin(a) * 1.6)))
	# the ground shock: two uneven rings of billows rolling out along the floor
	var rings := [[26, 6.6, 0.02, true, 1.25], [16, 4.2, 0.05, false, 1.05]]
	for rank in range(rings.size()):
		var ring: Array = rings[rank]
		var count: int = ring[0]
		var reach: float = ring[1]
		var delay: float = ring[2]
		var white: bool = ring[3]
		var size: float = ring[4]
		for i in range(1, count + 1):
			var a := (i + 0.5 * rank + (randf() - 0.5) * 0.7) / count * TAU
			var d := Vector3(cos(a), 0, sin(a))
			var r := (reach + (randf() - 0.5) * 1.4) * k
			_later(delay + randf() * 0.03, _billow.bind(white, centre + d * k + UP * 0.5, centre + d * r + UP * (0.5 + randf() * 0.7), 0.13 + randf() * 0.07, 0.4 + randf() * 0.2, size * (0.8 + randf() * 0.5) * k, d * 1.4 + UP * 0.4))
	# jets of water, spray, drops lobbed high
	for i in range(16):
		var dir := (_around() + UP * (0.25 + randf() * 1.15)).normalized()
		_fling(_toon("Jet", WATER, 1), centre + UP * 1.5, dir * (24 + randf() * 10) * k, 0.23 + randf() * 0.1, 1 + randf() * 0.4, GRAVITY * 0.5, true, 2)
	_spray(FxLib.look_at(centre + UP * 2, centre + UP * 10), 22, 90, FxLib.nr(20, 32), 1.8)
	_drops(centre + UP * 3, Vector3(1, 0, 0), 180, 24, FxLib.nr(6, 12), FxLib.nr(8, 14), 1.1)
	_flash(centre + UP * 3, WATER_LIGHT, 24 * k, 4, 0.4)
	var column := _holder(FxLib.cf(centre + UP * 5))
	var glow := _light(column, WATER_LIGHT, 30 * k, 1.1)
	_tween(glow, 0.8, {"brightness": 0.0})
	_expire(column, 0.85)
	_rain(centre, 5.5 * k, floor_y, 20, 0.33)
	_wet_ground(centre, 6.8 * k, floor_y, 1.7)


## Stunned by Maren: three bubbles circling the head for `duration`.
func stun_bubbles(root: Combatant, duration: float) -> void:
	var bubbles := []
	for i in range(3):
		bubbles.append([_mesh("Orb", GLOW, 0.4, 0.01, NEON), _mesh("Orb", WHITE, 0.0, 0.01, NEON)])
	var born := _now()
	var update := func(t):
		if not is_instance_valid(root) or root.removed:
			return
		var age := _now() - born
		var grow: float
		if age < 0.08:
			grow = age / 0.08 * 1.2
		elif age < 0.13:
			grow = 1.2 - (age - 0.08) / 0.05 * 0.2
		else:
			grow = 1.0
		if t > 0.85:
			grow *= (1 - t) / 0.15
		var centre := root.global_position + Vector3(0, 3.2, 0)
		for i in range(bubbles.size()):
			var pair: Array = bubbles[i]
			if not is_instance_valid(pair[0]) or not is_instance_valid(pair[1]):
				continue
			var a := age * 8 + (i + 1) / 3.0 * TAU
			var p := centre + Vector3(cos(a), 0.18 * sin(a * 2), sin(a))
			pair[0].size = _tsize("Orb") * _orb_scale(maxf(0.7 * grow, 0.01))
			pair[0].cframe = FxLib.cf(p)
			pair[1].size = _tsize("Orb") * _orb_scale(maxf(0.16 * grow, 0.01))
			pair[1].cframe = FxLib.cf(p + Vector3(-0.15, 0.17, 0))
	var done := func():
		for pair in bubbles:
			var at: Vector3 = pair[0].pos if is_instance_valid(pair[0]) else Vector3.ZERO
			_destroy_all(pair)
			_glints(at, 4, 4, 0.3)
	_animate(duration, update, done)


# ======================================================================= High Tide (R)
const PETAL_WIDTH := 4.5 # the petal mesh's width across


## The orb comes down and the tide explodes out of her: a crown of water, two ranks of breaking waves
## racing outward like a flower opening, a shock of spray, geysers under every enemy struck (and round the
## edge), the water raining back down on wet ground, and a cleansing shower over each ally cleansed.
func high_tide(position: Vector3, radius: float, hits: Array, cleansed: Array, floor_y: float) -> void:
	var centre := _ground(position, floor_y)
	var k := radius / 8.0 # the kit's tide reached 8 studs
	_impact(centre + UP * 2.5, 3.4 * k)
	_crown(centre, 2.6 * k, 0.43)
	var waves := [[8, 0.0, 7.6, 1.0], [8, 0.08, 5.4, 0.75]]
	for rank in range(waves.size()):
		var wave: Array = waves[rank]
		var count: int = wave[0]
		var delay: float = wave[1]
		var reach: float = wave[2] * k
		var size: float = wave[3] * k
		for i in range(1, count + 1):
			var a := (i + 0.5 * rank) / count * TAU
			var out := Vector3(cos(a), 0, sin(a))
			_later(delay, func():
				var petal := _toon("Petal", WATER)
				var bloom := func(t):
					var r: float
					var sx: float
					var sy: float
					var sz: float
					if t < 0.32:
						var u := _ease_out(t / 0.32)
						r = 1 + (reach * 0.55 - 1) * u
						sx = 0.35 + 0.4 * u
						sy = 0.3 + 1.2 * u
						sz = 0.6 + 0.4 * u
					elif t < 0.68:
						var u: float = (t - 0.32) / 0.36
						r = reach * (0.55 + 0.35 * u)
						sx = 0.75 + 0.25 * u
						sy = 1.5 - 0.35 * u
						sz = 1.0
					else:
						var u: float = (t - 0.68) / 0.32
						r = reach * (0.9 + 0.1 * u)
						sx = 1 + 0.1 * u
						sy = 1.15 * (1 - u)
						sz = 1 - 0.1 * u
					var at := centre + out * r + UP * 0.02
					_place_stretched(petal, FxLib.look_at(at, at + out), size, Vector3(sx, maxf(sy, 0.01), sz))
				_animate(0.37, bloom, func(): _destroy_all(petal)))
	# the shock: a glowing dome of water swelling out over the circle and flattening away
	var shock := _mesh("DomeShell", GLOW, 0.6, 0.01, NEON)
	var edge := _rim("DomeShell")
	_place_all([shock, edge], FxLib.cf(centre), 0.01)
	var swell := func(t):
		var r: float
		var h: float
		if t < 0.77:
			var u := _ease_out(t / 0.77)
			r = 1 + 7 * u
			h = 0.6 + 2 * u
		else:
			var u: float = (t - 0.77) / 0.23
			r = 8 + 0.6 * u
			h = 2.6 * (1 - u)
		_place_stretched([shock, edge], FxLib.cf(centre), r * k, Vector3(1, maxf(h / (r * DOME_SQUASH), 0.01), 1))
		if is_instance_valid(shock):
			shock.transparency = 0.6 + 0.3 * t
			_rim_fade(edge, t)
	_animate(0.22, swell, func(): _destroy_all([shock, edge]))
	_spray(FxLib.look_at(centre + UP * 1.2, centre + UP * 10), 22, 90, FxLib.nr(18, 28), 1.6)
	_flash(centre + UP * 3, WATER_LIGHT, 40 * k, 6, 0.37)
	_wet_ground(centre, radius, floor_y, 1.8)
	# geysers: under each enemy struck, and smaller ones round the edge
	var spots := []
	for target in hits:
		if is_instance_valid(target):
			spots.append({"At": _ground(target.global_position, floor_y), "Size": 0.75})
	var struck := spots.size()
	for i in range(1, 6):
		var a := deg_to_rad(30 + i * 72)
		spots.append({"At": centre + Vector3(cos(a), 0, sin(a)) * 7.4 * k, "Size": 0.5})
	for i in range(spots.size()):
		var at: Vector3 = spots[i].At
		var size: float = spots[i].Size
		var delay := 0.15 + (0.0 if i < struck else 0.03 + randf() * 0.09)
		_later(delay, func():
			var geyser := _toon("Column", WATER)
			_place_all(geyser, FxLib.cf(at), 0.01)
			var gush := func(t):
				var w: float
				var h: float
				if t < 0.23:
					var u := _ease_out(t / 0.23)
					w = 1 + 0.1 * u
					h = 1.6 * u
				elif t < 0.64:
					var u: float = (t - 0.23) / 0.41
					w = 1.1 - 0.1 * u
					h = 1.6 - 0.3 * u
				else:
					var u: float = (t - 0.64) / 0.36
					w = 1 - 0.6 * u
					h = 1.3 * (1 - u)
				_place_stretched(geyser, FxLib.cf(at), size, Vector3(w, maxf(h, 0.01), w))
			_animate(0.37, gush, func(): _destroy_all(geyser))
			_crown(at, size * 1.3, 0.3, null, i < struck))
	_rain(centre, radius, floor_y, 26, 0.23)
	# the cleansing shower: water pouring down over each ally cleansed, washing them clean
	for target in cleansed:
		if not is_instance_valid(target):
			continue
		_later(0.2, func():
			if not is_instance_valid(target) or target.removed:
				return
			var feet := _ground(target.global_position, floor_y)
			for i in range(6):
				_later(i * 0.03, _spray.bind(FxLib.look_at(feet + UP * 9 + _around() * 0.6, feet), 3, 6.0, FxLib.nr(36, 44), 1.4, WHITE))
			_later(0.13, _crown.bind(feet, 0.9, 0.3))
			_later(0.23, _heal_burst.bind(target.global_position, floor_y))
			_later(0.23, _glints.bind(target.global_position + UP * 0.5, 14, 8.0, 0.5, WHITE)))
