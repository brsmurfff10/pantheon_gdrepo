-- Trials dungeon lighting (client): while the local player is in a run, Lighting eases from the arena's afternoon
-- sun to the realm's dungeon mood. The sun dims to a faint key light, so the walls still cast shadows, and the
-- ambient goes dark and cool, so the dungeon's torches (DungeonController's nearby PointLights) light the rooms in
-- warm pools. A soft light on the local character keeps the hero readable between torches. Leaving the run eases
-- everything back to the values Lighting had when the run began.
--
-- Enter(realmId, owner) / Leave(owner): DungeonController owns "run" (from a run's first RunState to its end), the
-- main menu's dungeon backdrop (MenuBackdrop) owns "menu"; the run's realm wins while both hold it.
--
-- Pantheon Online (owner "world"): the zone presets carry Clock + Phases (dusk / night / dawn overrides) that
-- SetWorldTime(weights, hour) blends, and SetWorldWeather(mod, weight) leans the result toward a weather mood;
-- RefreshWorld(seconds) eases to it (WorldLighting's tick). WorldClock(zoneId) -> the preset's day Clock.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local DungeonLighting = {}

local EASE_IN = TweenInfo.new(1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local EASE_OUT = TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
-- crossing into another open-world zone (or between the world and the menu backdrop) eases slower, so a border or a
-- waygate reads as a change of air rather than a cut
local EASE_WORLD = TweenInfo.new(2.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
local HERO_LIGHT = "TrialsHeroLight"
-- the colour grade per owner: a run (Trials or an Online dungeon) and the menu's dungeon backdrop use the Trials grade,
-- the open world its own, so neither inherits the other's mid-tween values; the one not in use eases to neutral
local GRADE = "TrialsDungeonGrade"
local WORLD_GRADE = "WorldGrade"

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

-- Lighting / Atmosphere / colour grade / hero light per realm. Realms not listed use Necropolis.
-- Dark by design: the sun is all but off and the ambient near black, so the rooms are lit almost only by their
-- torches (DungeonController's nearby PointLights) and a small pool round the hero.
local PRESETS = {
	Necropolis = { -- tomb dark, warm braziers
		Lighting = {
			ClockTime = 14.5,
			Brightness = 0.12,
			Ambient = rgb(9, 9, 13),
			OutdoorAmbient = rgb(14, 14, 20),
			EnvironmentDiffuseScale = 0.04,
			EnvironmentSpecularScale = 0.1,
			ExposureCompensation = 0,
		},
		Atmosphere = { Density = 0.42, Color = rgb(10, 10, 16), Decay = rgb(4, 4, 8), Glare = 0, Haze = 1 },
		Grade = { Contrast = 0.14, Saturation = -0.06, TintColor = rgb(245, 245, 255), Brightness = 0 },
		Hero = { Color = rgb(255, 225, 190), Range = 22, Brightness = 2 },
	},
	Asphodel = { -- grey-violet underworld under teal soul-fire
		Lighting = {
			ClockTime = 14.5,
			Brightness = 0.1,
			Ambient = rgb(8, 10, 14),
			OutdoorAmbient = rgb(12, 15, 21),
			EnvironmentDiffuseScale = 0.04,
			EnvironmentSpecularScale = 0.1,
			ExposureCompensation = 0,
		},
		Atmosphere = { Density = 0.45, Color = rgb(8, 12, 16), Decay = rgb(3, 6, 8), Glare = 0, Haze = 1.2 },
		Grade = { Contrast = 0.15, Saturation = -0.14, TintColor = rgb(232, 245, 255), Brightness = 0 },
		Hero = { Color = rgb(215, 238, 255), Range = 22, Brightness = 2 },
	},
	-- Polish step 2: the raid read pitch black (Brightness 0.08, Ambient 10/8/16), so the floor, walls, players and
	-- telegraphs vanished. Now a dim violet half-light: the obsidian floor reads as a surface, the hero carries a wide
	-- rim of light, and the black-fire pillars (RaidService) pool violet on the floor. The mood is in the colour.
	Erebus = { -- the Halls of Erebus raid (ONLINE.md "Raids"): dark obsidian halls under violet black-fire
		Lighting = {
			ClockTime = 14.5,
			Brightness = 1, -- the halls are open to the sky: a faint key gives the walls a lit face and a shadow side
			Ambient = rgb(72, 62, 100),
			OutdoorAmbient = rgb(84, 72, 116),
			EnvironmentDiffuseScale = 0.3,
			EnvironmentSpecularScale = 0.35,
			ExposureCompensation = 0.3,
		},
		Atmosphere = { Density = 0.3, Color = rgb(44, 30, 72), Decay = rgb(22, 12, 40), Glare = 0, Haze = 1.1 },
		Grade = { Contrast = 0.14, Saturation = 0.02, TintColor = rgb(238, 230, 255), Brightness = 0.02 },
		Hero = { Color = rgb(236, 226, 255), Range = 30, Brightness = 2.4 },
	},
	-- Pantheon Online zones (owner "world", Controllers/Online/WorldLighting): open sky, not dungeons.
	-- Light quality: ColorShift_Top tints the sun / moon key against a cooler ambient, so lit faces and shadows separate
	-- in colour (warm light, cool shade) instead of only in brightness; ShadowSoftness sets the shadow edge per mood.
	-- Presets that leave them out keep the arena's values (EXTRA_LIGHTING below).
	-- Polish step 2 (2026-12-18), reviewed from the gameplay camera (61 degrees down, FOV 28) at day / dusk / night:
	--   * The day Clock keeps the sun high (GeographicLatitude 0: hour 12 = overhead, 15 = 45 degrees). Late-afternoon
	--     suns (17+) threw 200-stud shadow bars from off-screen props across the towns and left dark basalt zones
	--     (Pandemonium) lit by a 9-degree sun, i.e. black. The time-of-day mood is carried by colour instead.
	--   * The grade's saturation stays near zero by day (the ground colours are saturated enough); the warmth is in the
	--     key light, the coolness in the ambient. Dusk and night keep a low ambient against a coloured key, so they have
	--     value contrast rather than a flat wash.
	--   * Dusk keys are pale: the engine already turns a low sun orange-red, so a deep orange ColorShift_Top on top of
	--     it flooded the screen red (the old flat dusk wash).
	--   * The world grade is its own ColorCorrectionEffect ("WorldGrade"), not the Trials one.
	Outskirts = { -- hot desert: white-gold sun, cool blue-violet shade, a dusty haze swallowing the horizon
		Lighting = {
			ClockTime = 13,
			Brightness = 2.6,
			Ambient = rgb(84, 86, 108),
			OutdoorAmbient = rgb(124, 120, 138),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.25,
			ExposureCompensation = -0.15,
			ColorShift_Top = rgb(255, 230, 194),
			ShadowSoftness = 0.2,
		},
		Atmosphere = { Density = 0.3, Color = rgb(230, 208, 176), Decay = rgb(178, 140, 112), Glare = 0.25, Haze = 1.8 },
		Grade = { Contrast = 0.12, Saturation = 0.03, TintColor = rgb(255, 250, 244), Brightness = 0 },
		Hero = { Color = rgb(255, 230, 200), Range = 16, Brightness = 0 },
		-- Day / night (WorldLighting + WorldClockService; owner "world" only). Clock: the sun's hour at the start and
		-- end of the day phase (it sweeps between them; dusk carries it on to sunset, or to Clock.Dusk where a ridge
		-- would shadow a low sun over the whole play space). Phases: the keys that differ from
		-- the day values above at full dusk / night / dawn; the client blends them by the world clock. Night is
		-- moonlit: a cool moon key over a low ambient, so the ground keeps its shape and the lamp pools read warm.
		Clock = { From = 11, To = 14.6 },
		Phases = {
			Dusk = {
				-- the engine's sunset sky floods the scene red as the sun sets: less sky light (EnvironmentDiffuseScale)
				-- and a low violet ambient under an orange key give a gradient from lit to shade, not a mauve wash
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(84, 78, 118),
					OutdoorAmbient = rgb(108, 100, 148),
					EnvironmentDiffuseScale = 0.2,
					ExposureCompensation = 0.05,
					ColorShift_Top = rgb(255, 196, 150), -- the low sun is already orange: a pale key keeps it from going red
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.32, Color = rgb(206, 164, 156), Decay = rgb(104, 80, 124), Glare = 0.3, Haze = 2.2 },
				Grade = { Contrast = 0.15, Saturation = -0.04, TintColor = rgb(246, 236, 246) },
			},
			Night = {
				Lighting = {
					Brightness = 2.2,
					Ambient = rgb(40, 48, 80),
					OutdoorAmbient = rgb(58, 70, 116),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.3,
					ColorShift_Top = rgb(150, 180, 255),
					ShadowSoftness = 0.35,
				},
				Atmosphere = { Density = 0.26, Color = rgb(60, 76, 124), Decay = rgb(30, 38, 80), Glare = 0, Haze = 1.2 },
				Grade = { Contrast = 0.16, Saturation = -0.02, TintColor = rgb(214, 224, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 214, 170), Range = 18, Brightness = 0.9 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(96, 88, 118),
					OutdoorAmbient = rgb(134, 120, 152),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 198, 180),
					ShadowSoftness = 0.25,
				},
				Atmosphere = { Color = rgb(232, 190, 184), Decay = rgb(168, 120, 148), Glare = 0.35, Haze = 2 },
				Grade = { Saturation = 0.04, TintColor = rgb(255, 238, 240) },
			},
		},
	},
	Yomi = { -- moonless shrine: blue-black night, warm paper lanterns
		Lighting = {
			ClockTime = 14.5,
			Brightness = 0.12,
			Ambient = rgb(8, 9, 16),
			OutdoorAmbient = rgb(13, 15, 26),
			EnvironmentDiffuseScale = 0.04,
			EnvironmentSpecularScale = 0.1,
			ExposureCompensation = 0,
		},
		Atmosphere = { Density = 0.42, Color = rgb(8, 9, 18), Decay = rgb(3, 3, 9), Glare = 0, Haze = 1 },
		Grade = { Contrast = 0.14, Saturation = -0.04, TintColor = rgb(236, 240, 255), Brightness = 0 },
		Hero = { Color = rgb(255, 214, 170), Range = 22, Brightness = 2 },
	},
	-- Zone 2, the Lantern Road (zone id "Yomi": WORLD_PRESETS below): a misty mountain pass. Soft pale sun through cool
	-- blue mist, so the warm stone and paper lanterns (the zone's LightScale 0.8) are the warm notes; dusk turns
	-- violet, night is a blue moonlit mist the lanterns glow through, dawn a pink haze.
	LanternRoad = {
		Lighting = {
			ClockTime = 13.5,
			Brightness = 2.3,
			Ambient = rgb(92, 104, 132),
			OutdoorAmbient = rgb(126, 142, 176),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.25,
			ExposureCompensation = 0.2, -- the dark mud and slate floors of the pass want a lift
			ColorShift_Top = rgb(255, 230, 204), -- a soft warm sun on cool blue shade
			ShadowSoftness = 0.38,
		},
		-- thin enough that the camera still sees colour on the ground; the mist tints the distance
		Atmosphere = { Density = 0.3, Color = rgb(178, 194, 216), Decay = rgb(112, 126, 162), Glare = 0.1, Haze = 2 },
		Grade = { Contrast = 0.1, Saturation = 0, TintColor = rgb(240, 246, 255), Brightness = 0.01 },
		Hero = { Color = rgb(255, 214, 170), Range = 16, Brightness = 0.5 },
		Clock = { From = 12.4, To = 15 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(90, 86, 126),
					OutdoorAmbient = rgb(118, 110, 158),
					EnvironmentDiffuseScale = 0.22,
					ExposureCompensation = 0.3,
					ColorShift_Top = rgb(255, 196, 168),
					ShadowSoftness = 0.42,
				},
				Atmosphere = { Color = rgb(172, 150, 198), Decay = rgb(108, 80, 140), Glare = 0.35, Haze = 2 },
				Grade = { Contrast = 0.12, Saturation = 0.04, TintColor = rgb(244, 232, 252) },
			},
			Night = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(44, 54, 92),
					OutdoorAmbient = rgb(62, 76, 124),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.3,
					ColorShift_Top = rgb(140, 170, 255),
					ShadowSoftness = 0.42,
				},
				Atmosphere = { Density = 0.28, Color = rgb(62, 76, 124), Decay = rgb(30, 40, 84), Glare = 0, Haze = 1.4 },
				Grade = { Contrast = 0.14, Saturation = 0, TintColor = rgb(214, 224, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 214, 170), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(100, 96, 124),
					OutdoorAmbient = rgb(140, 132, 164),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0.12,
					ColorShift_Top = rgb(255, 200, 200),
				},
				Atmosphere = { Density = 0.32, Color = rgb(206, 188, 210), Decay = rgb(150, 118, 150), Glare = 0.2, Haze = 2 },
				Grade = { TintColor = rgb(250, 236, 244) },
			},
		},
	},
	-- Zone 3, the Fields of Asphodel (zone id "Asphodel"): a sunless underworld meadow under a pale, sickly green-grey
	-- overcast; soft shadowless light, desaturated fields, soul-fire braziers (LightScale 0.7). The swing to night is
	-- gentle: the soul-night is a deeper green-teal where the braziers and wisps carry the light.
	AsphodelFields = {
		Lighting = {
			ClockTime = 13.5,
			Brightness = 1.5,
			Ambient = rgb(86, 94, 88),
			OutdoorAmbient = rgb(120, 130, 118),
			EnvironmentDiffuseScale = 0.35,
			EnvironmentSpecularScale = 0.25,
			ExposureCompensation = 0,
			ColorShift_Top = rgb(208, 226, 196), -- the sunless glow is a pale, sickly green
			ShadowSoftness = 0.6,
		},
		Atmosphere = { Density = 0.32, Color = rgb(178, 190, 170), Decay = rgb(104, 116, 102), Glare = 0, Haze = 2 },
		Grade = { Contrast = 0.14, Saturation = -0.18, TintColor = rgb(238, 248, 236), Brightness = 0.01 },
		Hero = { Color = rgb(210, 245, 230), Range = 16, Brightness = 0.5 },
		Clock = { From = 12.6, To = 14.4 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.3,
					Ambient = rgb(80, 86, 90),
					OutdoorAmbient = rgb(108, 116, 118),
					EnvironmentDiffuseScale = 0.2, -- the engine's sunset sky would turn the sunless fields red
					ColorShift_Top = rgb(190, 210, 200),
				},
				Atmosphere = { Color = rgb(150, 166, 160), Decay = rgb(90, 100, 104) },
				Grade = { TintColor = rgb(232, 244, 238) },
			},
			Night = {
				Lighting = {
					Brightness = 1.5,
					Ambient = rgb(48, 62, 64),
					OutdoorAmbient = rgb(68, 86, 88),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1, -- the pale pavement carries the lamp pools: a lift here blew them out
					ColorShift_Top = rgb(150, 220, 200),
				},
				Atmosphere = { Density = 0.3, Color = rgb(80, 108, 104), Decay = rgb(40, 60, 62), Haze = 1.8 },
				Grade = { Contrast = 0.12, Saturation = -0.12, TintColor = rgb(214, 240, 232), Brightness = 0.02 },
				Hero = { Color = rgb(196, 240, 226), Range = 18, Brightness = 0.9 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.3,
					Ambient = rgb(88, 92, 92),
					OutdoorAmbient = rgb(120, 126, 124),
					EnvironmentDiffuseScale = 0.2,
					ColorShift_Top = rgb(214, 220, 206),
				},
				Atmosphere = { Color = rgb(184, 190, 180), Decay = rgb(112, 118, 112) },
				Grade = { TintColor = rgb(240, 246, 238) },
			},
		},
	},
	-- Waygate world 1, Olympus (zone id "Olympus"): the Shattered Heights in bright, clear high-altitude light. A white
	-- sun high over marble islands, crisp shadows, thin clear air with a faint rose horizon over the sea of cloud; dusk
	-- turns gold and rose, night is a clear violet starlight where the temple fires and bridges of light carry the warmth.
	Olympus = {
		Lighting = {
			ClockTime = 12.5,
			Brightness = 2.5,
			Ambient = rgb(90, 98, 126),
			OutdoorAmbient = rgb(122, 132, 164),
			EnvironmentDiffuseScale = 0.4,
			EnvironmentSpecularScale = 0.4,
			ExposureCompensation = -0.4, -- white marble and pale paving under a strong sun: they washed out at -0.15
			ColorShift_Top = rgb(255, 246, 228),
			ShadowSoftness = 0.18,
		},
		Atmosphere = { Density = 0.18, Color = rgb(220, 226, 242), Decay = rgb(232, 196, 188), Glare = 0.2, Haze = 0.8 },
		Grade = { Contrast = 0.14, Saturation = 0.05, TintColor = rgb(250, 252, 255), Brightness = 0 },
		Hero = { Color = rgb(255, 226, 180), Range = 16, Brightness = 0.4 },
		Clock = { From = 11, To = 14.2 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2.4,
					Ambient = rgb(112, 98, 126),
					OutdoorAmbient = rgb(152, 130, 160),
					EnvironmentDiffuseScale = 0.28,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(255, 200, 160),
					ShadowSoftness = 0.28,
				},
				Atmosphere = { Density = 0.22, Color = rgb(240, 188, 172), Decay = rgb(200, 112, 130), Glare = 0.5, Haze = 1.5 },
				Grade = { Contrast = 0.12, Saturation = 0.08, TintColor = rgb(255, 234, 226) },
			},
			Night = {
				Lighting = {
					Brightness = 2.2,
					Ambient = rgb(58, 58, 96),
					OutdoorAmbient = rgb(84, 84, 136),
					EnvironmentDiffuseScale = 0.35,
					ExposureCompensation = 0, -- white marble under a moon: no lift needed
					ColorShift_Top = rgb(176, 176, 255),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Density = 0.2, Color = rgb(96, 92, 150), Decay = rgb(50, 44, 100), Glare = 0, Haze = 1 },
				Grade = { Contrast = 0.14, Saturation = 0.02, TintColor = rgb(226, 224, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 226, 180), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.4,
					Ambient = rgb(118, 106, 124),
					OutdoorAmbient = rgb(166, 148, 166),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(255, 206, 196),
				},
				Atmosphere = { Density = 0.22, Color = rgb(246, 210, 210), Decay = rgb(214, 154, 170), Glare = 0.3, Haze = 1.4 },
				Grade = { TintColor = rgb(255, 240, 242) },
			},
		},
	},
	-- Waygate world 2, Frostveil (zone id "Frostveil"): the Drowned Glacier, cold and crisp. A pale white sun, blue shade
	-- on the snow, a thin cold haze; the exposure is held down so the snow keeps its form instead of blooming white.
	-- Night is deep blue-green: the aurora over the northern peaks (WorldService Procedural.Aurora beams) burns
	-- through, the bonfires and runes carry the light (LightScale 0.85).
	Frostveil = {
		Lighting = {
			ClockTime = 13,
			Brightness = 2.4,
			Ambient = rgb(96, 114, 146),
			OutdoorAmbient = rgb(128, 150, 190),
			EnvironmentDiffuseScale = 0.38,
			EnvironmentSpecularScale = 0.35,
			-- the snow is near white: a touch under (the zone's Snow colour is a shade off white and the bloom threshold
			-- sits above lit snow, so the grey slate town can keep a normal exposure)
			ExposureCompensation = -0.1,
			ColorShift_Top = rgb(238, 244, 255),
			ShadowSoftness = 0.22,
		},
		Atmosphere = { Density = 0.24, Color = rgb(206, 222, 244), Decay = rgb(146, 172, 210), Glare = 0.05, Haze = 1.4 },
		Grade = { Contrast = 0.16, Saturation = -0.04, TintColor = rgb(238, 246, 255), Brightness = 0 },
		Hero = { Color = rgb(255, 210, 170), Range = 16, Brightness = 0.5 },
		Clock = { From = 11.6, To = 14.4 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(94, 96, 134),
					OutdoorAmbient = rgb(126, 126, 172),
					EnvironmentDiffuseScale = 0.22,
					ExposureCompensation = -0.15,
					ColorShift_Top = rgb(255, 206, 190),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Color = rgb(206, 190, 222), Decay = rgb(140, 116, 168), Glare = 0.25 },
				Grade = { TintColor = rgb(244, 236, 255) },
			},
			Night = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(46, 64, 90),
					OutdoorAmbient = rgb(64, 90, 124),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(150, 190, 220), -- aurora-light on the snow, kept pale so it doesn't dye it green
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.22, Color = rgb(60, 96, 120), Decay = rgb(28, 56, 84), Glare = 0, Haze = 1 },
				Grade = { Contrast = 0.14, Saturation = 0.02, TintColor = rgb(214, 240, 255), Brightness = 0 },
				Hero = { Color = rgb(255, 210, 170), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(104, 106, 132),
					OutdoorAmbient = rgb(146, 146, 180),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = -0.15,
					ColorShift_Top = rgb(255, 206, 214),
				},
				Atmosphere = { Density = 0.26, Color = rgb(226, 214, 232), Decay = rgb(170, 150, 186), Glare = 0.15 },
				Grade = { TintColor = rgb(248, 240, 255) },
			},
		},
	},
	-- Waygate world 3, the Labyrinth (zone id "Labyrinth"): the Sunken Labyrinth on a bright Aegean day. A bronze sun on
	-- warm limestone, teal shade and sea haze, a bronze horizon. Night is a deep sea-blue under a big moon: the sea-fire
	-- of the horn altars and labryses carries the teal, the hearths the warmth (LightScale 0.75).
	Labyrinth = {
		Lighting = {
			ClockTime = 12.5,
			Brightness = 2.4,
			Ambient = rgb(84, 104, 110),
			OutdoorAmbient = rgb(116, 146, 150),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.45,
			ExposureCompensation = -0.12, -- pale limestone floors
			ColorShift_Top = rgb(255, 226, 182),
			ShadowSoftness = 0.22,
		},
		-- keep the haze low or the pale floors bleach out
		Atmosphere = { Density = 0.2, Color = rgb(176, 210, 206), Decay = rgb(180, 150, 112), Glare = 0.15, Haze = 0.9 },
		Grade = { Contrast = 0.14, Saturation = 0.05, TintColor = rgb(255, 250, 242), Brightness = 0 },
		Hero = { Color = rgb(255, 222, 180), Range = 16, Brightness = 0.4 },
		Clock = { From = 11, To = 14.2 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(94, 92, 112),
					OutdoorAmbient = rgb(130, 124, 150),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(255, 196, 150),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Color = rgb(226, 180, 160), Decay = rgb(150, 100, 110), Glare = 0.45, Haze = 1.5 },
				Grade = { Saturation = 0.08, TintColor = rgb(255, 236, 224) },
			},
			Night = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(44, 66, 86),
					OutdoorAmbient = rgb(62, 94, 120),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(160, 200, 236),
					ShadowSoftness = 0.35,
				},
				Atmosphere = { Density = 0.22, Color = rgb(60, 100, 124), Decay = rgb(28, 56, 84), Glare = 0, Haze = 1.2 },
				Grade = { Contrast = 0.14, Saturation = 0, TintColor = rgb(220, 238, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 222, 180), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(104, 100, 112),
					OutdoorAmbient = rgb(150, 140, 156),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(255, 204, 186),
				},
				Atmosphere = { Density = 0.25, Color = rgb(226, 212, 214), Decay = rgb(160, 150, 170), Glare = 0.2, Haze = 1.6 },
				Grade = { TintColor = rgb(255, 240, 238) },
			},
		},
	},
	-- Waygate world 4, Gehenna (zone id "Gehenna"): the Burning Marches. An ember-red sun through thin smoke over
	-- maroon ground; the haze is kept light and the key strong so silhouettes separate from the ground, the lava
	-- rivers glow from below (LightScale 0.8). Night is a deep oxblood, never black: lava, lanterns and tower fires.
	Gehenna = {
		Lighting = {
			ClockTime = 13.5,
			Brightness = 2.5,
			Ambient = rgb(98, 74, 76),
			OutdoorAmbient = rgb(134, 98, 98),
			EnvironmentDiffuseScale = 0.35,
			EnvironmentSpecularScale = 0.35,
			ExposureCompensation = 0.12,
			ColorShift_Top = rgb(255, 184, 132),
			ShadowSoftness = 0.25,
		},
		Atmosphere = { Density = 0.22, Color = rgb(176, 100, 76), Decay = rgb(110, 44, 36), Glare = 0.15, Haze = 1 },
		Grade = { Contrast = 0.18, Saturation = 0.04, TintColor = rgb(255, 238, 226), Brightness = 0.02 },
		Hero = { Color = rgb(255, 214, 170), Range = 16, Brightness = 0.6 },
		Clock = { From = 12, To = 14.8 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(104, 68, 72),
					OutdoorAmbient = rgb(140, 90, 92),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0.15,
					ColorShift_Top = rgb(255, 162, 122),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Color = rgb(196, 96, 72), Decay = rgb(110, 36, 34), Glare = 0.3 },
				Grade = { Saturation = 0.06, TintColor = rgb(255, 228, 216) },
			},
			Night = {
				Lighting = {
					Brightness = 1.4,
					Ambient = rgb(74, 46, 50),
					OutdoorAmbient = rgb(100, 62, 66),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(206, 156, 156), -- a dull moon: the fires and lava carry the orange
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.24, Color = rgb(110, 44, 38), Decay = rgb(56, 18, 20), Glare = 0, Haze = 1.4 },
				Grade = { Contrast = 0.16, Saturation = -0.08, TintColor = rgb(255, 224, 214), Brightness = 0.03 },
				Hero = { Color = rgb(255, 214, 170), Range = 18, Brightness = 1.1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(108, 82, 84),
					OutdoorAmbient = rgb(148, 110, 108),
					EnvironmentDiffuseScale = 0.28,
					ExposureCompensation = 0.12,
					ColorShift_Top = rgb(255, 172, 142),
				},
				Atmosphere = { Density = 0.25, Color = rgb(196, 132, 112), Decay = rgb(120, 60, 60), Glare = 0.15 },
				Grade = { TintColor = rgb(255, 236, 230) },
			},
		},
	},
	-- Waygate world 5, Pandemonium (zone id "Pandemonium", the endgame): the capital of Hell, violet-black but readable.
	-- Polish step 2 found why it rendered black: the sun sat at 9 degrees (ClockTime 17.4-18) over Basalt with a
	-- (40, 34, 46) albedo, so the ground got almost no direct light (nothing blocks the sky). Now a cold lilac sun stands
	-- high, the shade is a lifted indigo and the black stone a little lighter (the zone's MaterialColors); the
	-- sin-sigils and soul-river stay the bright accents (LightScale 0.85). Night is indigo, never pitch.
	Pandemonium = {
		Lighting = {
			ClockTime = 13.8,
			Brightness = 2,
			Ambient = rgb(70, 60, 94),
			OutdoorAmbient = rgb(92, 80, 124),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.45,
			ExposureCompensation = -0.15,
			ColorShift_Top = rgb(222, 200, 246),
			ShadowSoftness = 0.3,
		},
		Atmosphere = { Density = 0.24, Color = rgb(96, 70, 130), Decay = rgb(50, 28, 80), Glare = 0.1, Haze = 1 },
		Grade = { Contrast = 0.2, Saturation = -0.06, TintColor = rgb(238, 232, 250), Brightness = 0.02 },
		Hero = { Color = rgb(255, 226, 196), Range = 16, Brightness = 0.7 },
		Clock = { From = 12.6, To = 15 },
		Phases = {
			Dusk = {
				Lighting = {
					-- dusk and night sit under the (darker) day key, so the hour reads as falling light, not a pink flash
					Brightness = 1.7,
					Ambient = rgb(84, 64, 100),
					OutdoorAmbient = rgb(112, 86, 128),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0,
					ColorShift_Top = rgb(255, 182, 198),
				},
				Atmosphere = { Color = rgb(150, 96, 140), Decay = rgb(80, 38, 86), Glare = 0.3 },
				Grade = { Saturation = -0.1, TintColor = rgb(250, 234, 246) },
			},
			Night = {
				Lighting = {
					Brightness = 1.5,
					Ambient = rgb(56, 48, 90),
					OutdoorAmbient = rgb(76, 66, 120),
					EnvironmentDiffuseScale = 0.35,
					ExposureCompensation = 0.15,
					ColorShift_Top = rgb(176, 160, 255),
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.24, Color = rgb(80, 64, 136), Decay = rgb(38, 26, 80), Glare = 0, Haze = 1.2 },
				Grade = { Contrast = 0.16, Saturation = -0.06, TintColor = rgb(232, 226, 255), Brightness = 0.03 },
				Hero = { Color = rgb(255, 226, 196), Range = 18, Brightness = 1.2 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(102, 90, 118),
					OutdoorAmbient = rgb(142, 126, 160),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.15,
					ColorShift_Top = rgb(255, 196, 214),
				},
				Atmosphere = { Density = 0.27, Color = rgb(196, 164, 204), Decay = rgb(120, 90, 140), Glare = 0.2 },
				Grade = { TintColor = rgb(252, 240, 255) },
			},
		},
	},
	-- The Faction War's warzone, the Sundered Fields (zone id "Sundered"): a split sky over a broken meadow. A gold sun
	-- from the Concord's west lights the faces warm, the Pact's violet haze from the Rift fills the shade and the
	-- horizon, so every frame splits gold against violet. Night is deep indigo lit by the shrines' pillars and the
	-- soul-river (LightScale 0.75).
	Sundered = {
		Lighting = {
			ClockTime = 14,
			Brightness = 2.5,
			Ambient = rgb(96, 86, 124),
			OutdoorAmbient = rgb(132, 118, 166),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.4,
			ExposureCompensation = 0,
			ColorShift_Top = rgb(255, 214, 158),
			ShadowSoftness = 0.25,
		},
		Atmosphere = { Density = 0.24, Color = rgb(222, 188, 172), Decay = rgb(124, 90, 170), Glare = 0.3, Haze = 1.3 },
		Grade = { Contrast = 0.14, Saturation = 0.05, TintColor = rgb(255, 246, 240), Brightness = 0.01 },
		Hero = { Color = rgb(255, 226, 196), Range = 16, Brightness = 0.5 },
		-- the camps sit east of the hills: below about 27 degrees the western ridge shadows most of the camp at dusk
		Clock = { From = 12.8, To = 15.2, Dusk = 16 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(100, 82, 112),
					OutdoorAmbient = rgb(140, 110, 150),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 190, 160),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Color = rgb(226, 150, 170), Decay = rgb(140, 70, 130), Glare = 0.4, Haze = 1.5 },
				Grade = { Saturation = 0.08, TintColor = rgb(255, 230, 236) },
			},
			Night = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(60, 54, 100),
					OutdoorAmbient = rgb(84, 76, 140),
					EnvironmentDiffuseScale = 0.35,
					ExposureCompensation = 0.3,
					ColorShift_Top = rgb(180, 166, 255),
					ShadowSoftness = 0.35,
				},
				Atmosphere = { Density = 0.26, Color = rgb(110, 96, 170), Decay = rgb(60, 46, 120), Glare = 0.1, Haze = 1.2 },
				Grade = { Contrast = 0.14, Saturation = 0.02, TintColor = rgb(236, 230, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 226, 196), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(104, 92, 118),
					OutdoorAmbient = rgb(146, 128, 160),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 200, 196),
				},
				Atmosphere = { Density = 0.26, Color = rgb(230, 196, 200), Decay = rgb(150, 110, 160), Glare = 0.2 },
				Grade = { TintColor = rgb(255, 240, 244) },
			},
		},
	},
}

-- Pantheon Online zones whose ids are also Trials realm ids (the realm preset is a dungeon's): their open-sky
-- preset for owner "world".
local WORLD_PRESETS = { Yomi = "LanternRoad", Asphodel = "AsphodelFields" }

local active: string? = nil
local saved: any = nil
local tweens: { Tween } = {}
local charConn: RBXScriptConnection? = nil

local function stopTweens()
	for _, t in tweens do
		t:Cancel()
	end
	table.clear(tweens)
end

local function tweenTo(instance: Instance, info: TweenInfo, goal: { [string]: any })
	local t = TweenService:Create(instance, info, goal)
	table.insert(tweens, t)
	t:Play()
	return t
end

-- Lighting keys only some presets set (the wave-4 world presets): the snapshot keeps the arena's values, and every
-- tween goal fills a key its preset leaves out with them, so leaving a zone for a run or the arena puts them back.
local EXTRA_LIGHTING = { "ColorShift_Top", "ShadowSoftness" }

local function snapshot()
	local s = { Lighting = {}, Atmosphere = nil }
	for key in PRESETS.Necropolis.Lighting do
		s.Lighting[key] = (Lighting :: any)[key]
	end
	for _, key in EXTRA_LIGHTING do
		s.Lighting[key] = (Lighting :: any)[key]
	end
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		s.Atmosphere = {}
		for key in PRESETS.Necropolis.Atmosphere do
			s.Atmosphere[key] = (atmosphere :: any)[key]
		end
	end
	return s
end

local function heroLight(): PointLight?
	local character = Players.LocalPlayer and Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then
		return nil
	end
	local light = root:FindFirstChild(HERO_LIGHT)
	if not light then
		light = Instance.new("PointLight")
		light.Name = HERO_LIGHT
		light.Brightness = 0
		light.Shadows = false -- the character's own body would shadow it
		light.Parent = root
	end
	return light :: PointLight
end

local function lightHero(preset)
	local light = heroLight()
	if light then
		light.Color = preset.Hero.Color
		light.Range = preset.Hero.Range
		tweenTo(light, EASE_IN, { Brightness = preset.Hero.Brightness })
	end
end

local NEUTRAL_GRADE = { Contrast = 0, Saturation = 0, Brightness = 0, TintColor = Color3.new(1, 1, 1) }

local function grade(name: string?): ColorCorrectionEffect
	local gradeName = name or GRADE
	local cc = Lighting:FindFirstChild(gradeName)
	if not cc then
		cc = Instance.new("ColorCorrectionEffect")
		cc.Name = gradeName
		cc.Contrast, cc.Saturation, cc.Brightness, cc.TintColor = 0, 0, 0, Color3.new(1, 1, 1)
		cc.Parent = Lighting
	end
	return cc :: ColorCorrectionEffect
end

-- The grade an owner's preset drives: the world's own for an open-sky preset ("world", or "menu" showing one).
local function gradeNameFor(id: string, owner: string): string
	local base = PRESETS[id]
	if owner == "world" or (owner == "menu" and base and base.Clock) then
		return WORLD_GRADE
	end
	return GRADE
end

-- The menu backdrop has no hero light and has to sell the dungeon at a glance: the same mood, lifted.
local MENU_LIFT = { Brightness = 0.3, Ambient = 2.6, Density = 0.32 }
local menuPresets: { [string]: any } = {}

-- Pantheon Online day / night and weather (owner "world" only; a run's or the menu's presets never change).
-- WorldLighting sets the time (phase weights + the sun's hour), Weather a mood override and its weight; both only
-- store values, and WorldLighting's tick calls RefreshWorld to ease Lighting to the result.
local worldWeights: { [string]: number } = { Dusk = 0, Night = 0, Dawn = 0 }
local worldHour: number? = nil
local worldWeather: { Mod: any?, Weight: number } = { Mod = nil, Weight = 0 }
local PRESET_GROUPS = { "Lighting", "Atmosphere", "Grade", "Hero" }

local function luminance(c: Color3): number
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end

local function worldPreset(id: string): any
	local base = PRESETS[id]
	local phases = base.Phases
	local out = {}
	for _, groupName in PRESET_GROUPS do
		local baseGroup = base[groupName]
		local result = table.clone(baseGroup)
		if phases then
			for key, value in baseGroup do
				if typeof(value) == "Color3" then
					local r, g, b = value.R, value.G, value.B
					for phaseName, weight in worldWeights do
						local phase = phases[phaseName]
						local over = weight > 0 and phase and phase[groupName] and phase[groupName][key]
						if typeof(over) == "Color3" then
							r += (over.R - value.R) * weight
							g += (over.G - value.G) * weight
							b += (over.B - value.B) * weight
						end
					end
					result[key] = Color3.new(math.clamp(r, 0, 1), math.clamp(g, 0, 1), math.clamp(b, 0, 1))
				elseif type(value) == "number" then
					local v = value
					for phaseName, weight in worldWeights do
						local phase = phases[phaseName]
						local over = weight > 0 and phase and phase[groupName] and phase[groupName][key]
						if type(over) == "number" then
							v += (over - value) * weight
						end
					end
					result[key] = v
				end
			end
		end
		out[groupName] = result
	end
	if worldHour and phases then
		out.Lighting.ClockTime = worldHour % 24
	end
	-- weather: numbers lerp to the mod's value; colours take the mod's hue at the current luminance, so a sandstorm
	-- at night is a dark dust, not a bright one
	local mod, weight = worldWeather.Mod, math.clamp(worldWeather.Weight, 0, 1)
	if type(mod) == "table" and weight > 0 then
		for _, groupName in PRESET_GROUPS do
			local overrides = mod[groupName]
			local result = out[groupName]
			if type(overrides) == "table" then
				for key, want in overrides do
					local have = result[key]
					if type(have) == "number" and type(want) == "number" then
						result[key] = have + (want - have) * weight
					elseif typeof(have) == "Color3" and typeof(want) == "Color3" then
						local scale = math.clamp(luminance(have) / math.max(luminance(want), 0.02), 0, 4)
						local target = Color3.new(math.min(want.R * scale, 1), math.min(want.G * scale, 1), math.min(want.B * scale, 1))
						result[key] = have:Lerp(target, weight)
					end
				end
			end
		end
	end
	return out
end

local function presetFor(id: string, owner: string): any
	local base = PRESETS[id]
	-- an open-sky world preset (it has a Clock) shown behind the title (WorldBackdrop, owner "menu") is the world's
	-- own look, not a dungeon's lifted darkness
	if owner == "world" or (owner == "menu" and base.Clock) then
		return worldPreset(id)
	end
	if owner ~= "menu" then
		return base
	end
	local cached = menuPresets[id]
	if cached then
		return cached
	end
	local function lift(c: Color3, k: number): Color3
		return Color3.new(math.min(c.R * k, 1), math.min(c.G * k, 1), math.min(c.B * k, 1))
	end
	local lit = table.clone(base.Lighting)
	lit.Brightness = MENU_LIFT.Brightness
	lit.Ambient = lift(base.Lighting.Ambient, MENU_LIFT.Ambient)
	lit.OutdoorAmbient = lift(base.Lighting.OutdoorAmbient, MENU_LIFT.Ambient)
	local atmosphere = table.clone(base.Atmosphere)
	atmosphere.Density = MENU_LIFT.Density
	cached = { Lighting = lit, Atmosphere = atmosphere, Grade = base.Grade, Hero = base.Hero }
	menuPresets[id] = cached
	return cached
end

local activePreset: any = nil
local appliedAt = -math.huge -- os.clock() of the last apply: RefreshWorld lets its slow ease finish

-- The preset's Lighting goal with the EXTRA_LIGHTING keys it leaves out taken from the arena snapshot.
local function lightingGoal(preset: any): { [string]: any }
	local goal = table.clone(preset.Lighting)
	if saved then
		for _, key in EXTRA_LIGHTING do
			if goal[key] == nil and saved.Lighting[key] ~= nil then
				goal[key] = saved.Lighting[key]
			end
		end
	end
	return goal
end

local function apply(id: string, owner: string)
	local key = id .. ":" .. owner
	if active == key then
		return
	end
	stopTweens()
	if not saved then
		saved = snapshot() -- the arena's lighting, taken once (it doesn't change while the game runs)
	end
	local wasWorld = active ~= nil and string.match(active, ":world$") ~= nil
	active = key
	appliedAt = os.clock()
	local preset = presetFor(id, owner)
	activePreset = preset
	-- world to world (a waygate or a road between zones) and world to menu ease slowly; into or out of a run quicker
	local info = if owner ~= "run" and (owner == "world" or wasWorld) then EASE_WORLD else EASE_IN
	tweenTo(Lighting, info, lightingGoal(preset))
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		tweenTo(atmosphere, info, preset.Atmosphere)
	end
	local gradeName = gradeNameFor(id, owner)
	tweenTo(grade(gradeName), info, preset.Grade)
	local other = Lighting:FindFirstChild(if gradeName == GRADE then WORLD_GRADE else GRADE)
	if other then
		tweenTo(other, info, NEUTRAL_GRADE)
	end
	lightHero(preset)
	if not charConn and Players.LocalPlayer then
		charConn = Players.LocalPlayer.CharacterAdded:Connect(function(character)
			character:WaitForChild("HumanoidRootPart", 10)
			if active and activePreset then
				lightHero(activePreset)
			end
		end)
	end
end

local function restore()
	if not active then
		return
	end
	active = nil
	stopTweens()
	if charConn then
		charConn:Disconnect()
		charConn = nil
	end
	if saved then
		tweenTo(Lighting, EASE_OUT, saved.Lighting)
		local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
		if atmosphere and saved.Atmosphere then
			tweenTo(atmosphere, EASE_OUT, saved.Atmosphere)
		end
	end
	for _, name in { GRADE, WORLD_GRADE } do
		local cc = Lighting:FindFirstChild(name)
		if cc then
			tweenTo(cc, EASE_OUT, NEUTRAL_GRADE)
		end
	end
	local light = heroLight()
	if light then
		tweenTo(light, EASE_OUT, { Brightness = 0 })
	end
end

-- Owners: "run" (DungeonController, while in a run) wins over "world" (WorldLighting, while in a Pantheon Online
-- zone), which wins over "menu" (the main menu's dungeon backdrop).
local owners: { [string]: string } = {}

local function resolve()
	if owners.run then
		apply(owners.run, "run")
	elseif owners.world then
		apply(owners.world, "world")
	elseif owners.menu then
		apply(owners.menu, "menu")
	else
		restore()
	end
end

-- Pantheon Online zone terrain (owner "world"): Terrain material colours and water are global, and the server only
-- tints them while one zone is in use, so each client tints them for the zone its player is in (the zone module's
-- MaterialColors and WaterColor / WaterTransparency / WaterReflectance / WaterWaveSize). Materials and water settings
-- a zone doesn't list go back to the values this client saw first.
local WATER_KEYS = { "WaterColor", "WaterTransparency", "WaterReflectance", "WaterWaveSize", "WaterWaveSpeed" }
local zoneModules: { [string]: any } = {}
local terrainDefaults: any = nil

-- Wave 4 terrain dressing (stream E): material colours and water looks a zone module leaves out (the zone's own
-- values always win). The oasis turns turquoise and glassy instead of the arena's default teal mirror; the desert's
-- grass is a sun-dried olive, not lawn green; the Lantern Road's sand is a cool grey grit, Asphodel's a pale ash.
local TERRAIN_LOOKS: { [string]: any } = {
	Outskirts = {
		MaterialColors = {
			Grass = rgb(112, 128, 62),
			LeafyGrass = rgb(96, 118, 58),
			Slate = rgb(118, 96, 80),
		},
		WaterColor = rgb(30, 120, 118),
		WaterTransparency = 0.55,
		WaterReflectance = 0.3,
		WaterWaveSize = 0.08,
		WaterWaveSpeed = 6,
	},
	Yomi = {
		MaterialColors = { Sand = rgb(150, 138, 118), Limestone = rgb(168, 160, 146), Sandstone = rgb(132, 112, 96) },
		WaterWaveSpeed = 4,
	},
	Asphodel = {
		MaterialColors = { Sand = rgb(150, 150, 142), Sandstone = rgb(120, 122, 118) },
		WaterWaveSize = 0.04,
		WaterWaveSpeed = 3,
	},
}

local function zoneData(zoneId: string): any?
	local cached = zoneModules[zoneId]
	if cached == nil then
		cached = false
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local online = shared and shared:FindFirstChild("Online")
		local folder = online and online:FindFirstChild("Zones")
		local module = folder and folder:FindFirstChild(zoneId)
		if module and module:IsA("ModuleScript") and zoneId ~= "Index" then
			local ok, data = pcall(require, module)
			if ok and type(data) == "table" then
				cached = data
			end
		end
		zoneModules[zoneId] = cached
	end
	return cached or nil
end

-- The ground painter's extra colours per zone (Shared/Online/ZoneGround Slots: spare default materials a zone
-- paints its moss earth, packed snow or ash with), merged over the zone module's MaterialColors.
local groundModule: any = nil
local function groundColors(zoneId: string): { [string]: Color3 }
	if groundModule == nil then
		groundModule = false
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local online = shared and shared:FindFirstChild("Online")
		local module = online and online:FindFirstChild("ZoneGround")
		if module and module:IsA("ModuleScript") then
			local ok, ground = pcall(require, module)
			if ok and type(ground) == "table" then
				groundModule = ground
			end
		end
	end
	return if groundModule then groundModule.Colors(zoneId) else {}
end

local function snapshotTerrain(terrain: Terrain)
	terrainDefaults = { Materials = {}, Water = {} }
	local zoneIds = {}
	-- the zone list (zoneData refuses "Index", which is not a zone, so require it here: without it only the
	-- TERRAIN_LOOKS materials were remembered and every zone's own Pavement / Ground / Basalt kept the server's palette)
	local index = nil
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local online = shared and shared:FindFirstChild("Online")
	local folder = online and online:FindFirstChild("Zones")
	local indexModule = folder and folder:FindFirstChild("Index")
	if indexModule and indexModule:IsA("ModuleScript") then
		local ok, data = pcall(require, indexModule)
		if ok and type(data) == "table" then
			index = data
		end
	end
	for _, id in (if index and type(index.Zones) == "table" then index.Zones else {}) do
		table.insert(zoneIds, id)
	end
	local function remember(name: string)
		local ok, material = pcall(function()
			return (Enum.Material :: any)[name]
		end)
		if ok and material and terrainDefaults.Materials[material] == nil then
			local okColor, color = pcall(terrain.GetMaterialColor, terrain, material)
			if okColor then
				terrainDefaults.Materials[material] = color
			end
		end
	end
	for _, id in zoneIds do
		local data = zoneData(id)
		for name in (if data and type(data.MaterialColors) == "table" then data.MaterialColors else {}) do
			remember(name)
		end
	end
	for _, id in zoneIds do
		for name in groundColors(id) do
			remember(name)
		end
	end
	for _, look in TERRAIN_LOOKS do
		for name in look.MaterialColors or {} do
			remember(name)
		end
	end
	for _, key in WATER_KEYS do
		terrainDefaults.Water[key] = (terrain :: any)[key]
	end
end

local function applyZoneTerrain(zoneId: string)
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	local data = zoneData(zoneId)
	if not terrain or not data then
		return
	end
	if not terrainDefaults then
		snapshotTerrain(terrain)
	end
	local colors = table.clone(if type(data.MaterialColors) == "table" then data.MaterialColors else {})
	for name, color in groundColors(zoneId) do
		colors[name] = color
	end
	local look = TERRAIN_LOOKS[zoneId] or {}
	local lookColors = look.MaterialColors or {}
	for material, default in terrainDefaults.Materials do
		local want = colors[material.Name]
		if typeof(want) ~= "Color3" then
			want = lookColors[material.Name]
		end
		pcall(terrain.SetMaterialColor, terrain, material, if typeof(want) == "Color3" then want else default)
	end
	for _, key in WATER_KEYS do
		local want = data[key]
		if want == nil then
			want = look[key]
		end
		if want == nil then
			want = terrainDefaults.Water[key]
		end
		pcall(function()
			(terrain :: any)[key] = want
		end)
	end
end

function DungeonLighting.Enter(realmId: string?, owner: string?)
	local id = realmId
	if owner == "world" and type(realmId) == "string" then
		local ok, err = pcall(applyZoneTerrain, realmId)
		if not ok then
			warn(`[DungeonLighting] zone terrain for {realmId} failed: {err}`)
		end
		id = WORLD_PRESETS[realmId] or realmId
	end
	owners[owner or "run"] = if type(id) == "string" and PRESETS[id] then id else "Necropolis"
	resolve()
end

function DungeonLighting.Leave(owner: string?)
	owners[owner or "run"] = nil
	resolve()
end

-- Pantheon Online day / night (Controllers/Online/WorldLighting): the dusk / night / dawn weights (0..1, summing to
-- at most 1; the rest is the day preset) and the sun's hour. Stored only; RefreshWorld applies them.
function DungeonLighting.SetWorldTime(weights: { [string]: number }?, hour: number?)
	for name in worldWeights do
		local w = weights and tonumber(weights[name]) or 0
		worldWeights[name] = math.clamp(w, 0, 1)
	end
	worldHour = hour
end

-- Weather mood (Controllers/Online/Weather): { Lighting?, Atmosphere?, Grade? } values the world preset leans to by
-- `weight` (0..1). nil / 0 clears it. Stored only; RefreshWorld applies it.
function DungeonLighting.SetWorldWeather(mod: any?, weight: number?)
	worldWeather.Mod = mod
	worldWeather.Weight = if mod then math.clamp(tonumber(weight) or 0, 0, 1) else 0
end

-- The preset being shown and its owner ("run" | "world" | "menu"), or nil, nil when Lighting is the arena's
-- (Controllers/Online/Environment dresses the sky, clouds and post effects to match). The world presets are by
-- preset id (Outskirts, LanternRoad, AsphodelFields, ...), not zone id.
function DungeonLighting.Current(): (string?, string?)
	if not active then
		return nil, nil
	end
	local id, owner = string.match(active, "^(.*):(%a+)$")
	return id, owner
end

-- The world preset's day Clock ({ From, To }: the sun's hour at the start / end of the day phase) for a zone id.
function DungeonLighting.WorldClock(zoneId: string?): { From: number, To: number, Dusk: number? }?
	local id = zoneId and (WORLD_PRESETS[zoneId] or zoneId)
	local preset = id and PRESETS[id]
	return preset and preset.Clock or nil
end

-- Eases Lighting to the current world preset (time + weather) over `seconds`, only while owner "world" is the one
-- applied (a run's dungeon and the menu backdrop are never touched).
function DungeonLighting.RefreshWorld(seconds: number?)
	local id = owners.world
	if owners.run or not id or active ~= id .. ":world" then
		return
	end
	stopTweens()
	local preset = presetFor(id, "world")
	activePreset = preset
	-- a zone change's slow ease (apply) is still running: carry on toward the new goal for at least its remaining time
	local remaining = appliedAt + EASE_WORLD.Time - os.clock()
	local info = TweenInfo.new(math.max(tonumber(seconds) or 2, remaining, 0.05), Enum.EasingStyle.Linear)
	local goal = lightingGoal(preset)
	local hour = goal.ClockTime
	if type(hour) == "number" then
		goal.ClockTime = nil
		-- the hour never tweens backwards round the dial: small steps ease, a wrap (23.9 -> 0.1) snaps
		local diff = hour - Lighting.ClockTime
		if math.abs(diff) > 12 or math.abs(diff) < 1e-4 then
			Lighting.ClockTime = hour
		else
			goal.ClockTime = hour
		end
	end
	tweenTo(Lighting, info, goal)
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		tweenTo(atmosphere, info, preset.Atmosphere)
	end
	tweenTo(grade(WORLD_GRADE), info, preset.Grade)
	local runGrade = Lighting:FindFirstChild(GRADE)
	if runGrade then
		tweenTo(runGrade, info, NEUTRAL_GRADE)
	end
	local light = heroLight()
	if light then
		light.Color = preset.Hero.Color
		light.Range = preset.Hero.Range
		tweenTo(light, info, { Brightness = preset.Hero.Brightness })
	end
end

-- Studio only, for tuning from the command bar or test tooling: script.LightingTune:Invoke(presetId, patch) deep-merges
-- `patch` (the preset's own shape: { Lighting = {...}, Phases = { Night = { Lighting = {...} } } }) into the live preset
-- and re-applies it at once. Nothing is saved: copy the values that work back into PRESETS.
if RunService:IsStudio() then
	local tune = Instance.new("BindableFunction")
	tune.Name = "LightingTune"
	tune.OnInvoke = function(presetId: string, patch: any): any
		local preset = PRESETS[presetId]
		if not preset or type(patch) ~= "table" then
			return "unknown preset"
		end
		local function merge(into: any, from: any)
			for key, value in from do
				if type(value) == "table" and type(into[key]) == "table" then
					merge(into[key], value)
				else
					into[key] = value
				end
			end
		end
		merge(preset, patch)
		table.clear(menuPresets)
		if active then
			local id, owner = string.match(active, "^(.*):(%a+)$")
			active = nil
			if id and owner then
				apply(id, owner)
			end
		end
		return "ok"
	end
	tune.Parent = script
end

return DungeonLighting
