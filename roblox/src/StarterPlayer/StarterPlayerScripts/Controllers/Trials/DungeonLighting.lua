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
local TweenService = game:GetService("TweenService")

local DungeonLighting = {}

local EASE_IN = TweenInfo.new(1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local EASE_OUT = TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
local HERO_LIGHT = "TrialsHeroLight"
local GRADE = "TrialsDungeonGrade"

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
	Erebus = { -- the Halls of Erebus raid (ONLINE.md "Raids"): ink-black halls under violet black-fire
		Lighting = {
			ClockTime = 14.5,
			Brightness = 0.08,
			Ambient = rgb(10, 8, 16),
			OutdoorAmbient = rgb(14, 11, 22),
			EnvironmentDiffuseScale = 0.04,
			EnvironmentSpecularScale = 0.12,
			ExposureCompensation = 0,
		},
		Atmosphere = { Density = 0.46, Color = rgb(12, 8, 22), Decay = rgb(6, 3, 12), Glare = 0, Haze = 1.4 },
		Grade = { Contrast = 0.16, Saturation = -0.04, TintColor = rgb(238, 232, 255), Brightness = 0 },
		Hero = { Color = rgb(230, 220, 255), Range = 24, Brightness = 2.2 },
	},
	-- Pantheon Online zones (owner "world", Controllers/Online/WorldLighting): open sky, not dungeons. No hero light.
	-- Wave 4 (stream E) light quality: ColorShift_Top tints the sun / moon key (warm sun, blue moon) against the
	-- ambient, so lit faces and shadows separate in colour (gold light, cool shade) instead of only in brightness;
	-- ShadowSoftness sets the shadow edge per mood (crisp desert noon, soft mist). Presets that leave them out keep the
	-- arena's values (EXTRA_LIGHTING below). Reviewed in Studio from the gameplay camera, every phase.
	Outskirts = { -- hot desert afternoon: warm sun, sand-bounce ambient, dusty haze that swallows the horizon
		Lighting = {
			ClockTime = 14.8,
			Brightness = 2.7,
			Ambient = rgb(98, 84, 74),
			OutdoorAmbient = rgb(146, 122, 98),
			EnvironmentDiffuseScale = 0.5,
			EnvironmentSpecularScale = 0.3,
			ExposureCompensation = -0.1,
			ColorShift_Top = rgb(255, 226, 186),
			ShadowSoftness = 0.12,
		},
		Atmosphere = { Density = 0.28, Color = rgb(236, 202, 160), Decay = rgb(196, 136, 92), Glare = 0.35, Haze = 1.6 },
		Grade = { Contrast = 0.1, Saturation = 0.14, TintColor = rgb(255, 246, 232), Brightness = 0 },
		Hero = { Color = rgb(255, 230, 200), Range = 16, Brightness = 0 },
		-- Day / night (WorldLighting + WorldClockService; owner "world" only). Clock: the sun's hour at the start and
		-- end of the day phase (it sweeps between them). Phases: the keys that differ from the day values above at
		-- full dusk / night / dawn; the client blends them by the world clock. Night is a moonlit blue: a strong cool
		-- moon key over a low ambient, so the ground keeps shape and the warm hero light reads.
		Clock = { From = 10.5, To = 16.6 },
		Phases = {
			Dusk = {
				-- the engine's own sunset sky already floods the scene red as the sun sets: less sky light
				-- (EnvironmentDiffuseScale) and a rose-violet ambient keep it a twilight, not a furnace
				Lighting = {
					Brightness = 2.2,
					Ambient = rgb(118, 102, 130),
					OutdoorAmbient = rgb(164, 140, 172),
					EnvironmentDiffuseScale = 0.2,
					ExposureCompensation = 0.2,
					ColorShift_Top = rgb(255, 186, 130),
					ShadowSoftness = 0.2,
				},
				Atmosphere = { Density = 0.3, Color = rgb(226, 172, 156), Decay = rgb(150, 96, 124), Glare = 0.8, Haze = 2 },
				Grade = { Contrast = 0.12, Saturation = 0.08, TintColor = rgb(250, 236, 240) },
			},
			Night = {
				Lighting = {
					Brightness = 2.6,
					Ambient = rgb(56, 64, 100),
					OutdoorAmbient = rgb(78, 92, 146),
					EnvironmentDiffuseScale = 0.35,
					ExposureCompensation = 0.35,
					ColorShift_Top = rgb(140, 170, 255),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Density = 0.26, Color = rgb(70, 86, 140), Decay = rgb(36, 44, 90), Glare = 0, Haze = 1.2 },
				Grade = { Contrast = 0.16, Saturation = 0.06, TintColor = rgb(206, 218, 255), Brightness = 0.03 },
				Hero = { Color = rgb(255, 214, 170), Range = 16, Brightness = 0.75 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(110, 98, 124),
					OutdoorAmbient = rgb(156, 136, 162),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0.15,
					ColorShift_Top = rgb(255, 196, 186),
					ShadowSoftness = 0.2,
				},
				Atmosphere = { Color = rgb(232, 184, 184), Decay = rgb(176, 122, 152), Glare = 0.35, Haze = 1.8 },
				Grade = { Saturation = 0.12, TintColor = rgb(255, 236, 240) },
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
	-- Zone 2, the Lantern Road (zone id "Yomi": WORLD_PRESETS below): a misty mountain pass at dusk. The sun sits low
	-- and cool, blue-violet ambient and haze fill the valleys, so the warm stone and paper lanterns (the zone's
	-- LightScale 0.8) read as pools of light; a faint warm hero light keeps the hero readable in the dark woods.
	LanternRoad = {
		Lighting = {
			ClockTime = 17.2, -- low golden-hour sun: long shadows but the floor still lit from the isometric camera
			Brightness = 2.2,
			Ambient = rgb(96, 86, 118),
			OutdoorAmbient = rgb(132, 120, 164),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.25,
			ExposureCompensation = 0.15,
			ColorShift_Top = rgb(255, 178, 112), -- gold light on violet shade
			ShadowSoftness = 0.25,
		},
		-- thin enough that a camera ~70 studs up still sees colour on the ground; the haze tints only the distance
		Atmosphere = { Density = 0.24, Color = rgb(176, 160, 206), Decay = rgb(120, 96, 150), Glare = 0.15, Haze = 1.4 },
		Grade = { Contrast = 0.12, Saturation = 0.06, TintColor = rgb(240, 232, 255), Brightness = 0.01 },
		Hero = { Color = rgb(255, 214, 170), Range = 16, Brightness = 0.6 },
		-- the pass's "day" is a long golden afternoon; dusk turns violet, night is a blue moonlit mist the paper
		-- lanterns glow through, dawn a pink haze
		Clock = { From = 15.4, To = 17.3 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(108, 94, 132),
					OutdoorAmbient = rgb(152, 128, 176),
					EnvironmentDiffuseScale = 0.25,
					ExposureCompensation = 0.25,
					ColorShift_Top = rgb(255, 160, 130),
				},
				Atmosphere = { Color = rgb(190, 146, 196), Decay = rgb(150, 86, 140), Glare = 0.3, Haze = 1.6 },
				Grade = { Saturation = 0.08, TintColor = rgb(240, 220, 250) },
			},
			Night = {
				Lighting = {
					Brightness = 2.2,
					Ambient = rgb(88, 92, 138),
					OutdoorAmbient = rgb(118, 124, 182),
					EnvironmentDiffuseScale = 0.45,
					ExposureCompensation = 0.5,
					ColorShift_Top = rgb(150, 170, 255),
					ShadowSoftness = 0.35,
				},
				Atmosphere = { Density = 0.22, Color = rgb(104, 110, 170), Decay = rgb(58, 62, 118), Glare = 0, Haze = 1.1 },
				Grade = { Contrast = 0.12, Saturation = 0.04, TintColor = rgb(214, 222, 255), Brightness = 0.05 },
				Hero = { Color = rgb(255, 214, 170), Range = 18, Brightness = 1.1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(112, 98, 126),
					OutdoorAmbient = rgb(160, 138, 168),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.2,
					ColorShift_Top = rgb(255, 190, 200),
				},
				Atmosphere = { Density = 0.27, Color = rgb(214, 178, 200), Decay = rgb(160, 116, 150), Glare = 0.2, Haze = 1.7 },
				Grade = { TintColor = rgb(250, 232, 244) },
			},
		},
	},
	-- Zone 3, the Fields of Asphodel (zone id "Asphodel"): a sunless underworld meadow under a cold silver-teal haze;
	-- pale fields, a black river, soul-fire braziers (LightScale 0.7).
	AsphodelFields = {
		Lighting = {
			ClockTime = 15.5,
			Brightness = 1.1,
			Ambient = rgb(72, 80, 98),
			OutdoorAmbient = rgb(98, 110, 134),
			EnvironmentDiffuseScale = 0.35,
			EnvironmentSpecularScale = 0.3,
			ExposureCompensation = 0.05,
			ColorShift_Top = rgb(150, 224, 212), -- the sunless glow is a pale soul-teal
			ShadowSoftness = 0.45,
		},
		Atmosphere = { Density = 0.28, Color = rgb(160, 190, 196), Decay = rgb(86, 100, 130), Glare = 0, Haze = 1.8 },
		Grade = { Contrast = 0.13, Saturation = -0.12, TintColor = rgb(222, 240, 248), Brightness = 0.01 },
		Hero = { Color = rgb(210, 245, 240), Range = 16, Brightness = 0.5 },
		-- sunless: the "sun" is a pale glow behind the haze, so the day / night swing is gentle. Night is the
		-- soul-night: deeper teal, the soul-fire braziers burn brighter
		Clock = { From = 14.6, To = 16.2 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 0.95,
					Ambient = rgb(70, 78, 100),
					OutdoorAmbient = rgb(96, 106, 136),
					EnvironmentDiffuseScale = 0.2, -- the engine's sunset sky would turn the sunless fields red
					ColorShift_Top = rgb(160, 200, 230),
				},
				Atmosphere = { Color = rgb(146, 172, 192), Decay = rgb(80, 94, 130) },
				Grade = { TintColor = rgb(220, 236, 250) },
			},
			Night = {
				Lighting = {
					Brightness = 1,
					Ambient = rgb(58, 72, 100),
					OutdoorAmbient = rgb(80, 100, 136),
					ExposureCompensation = 0.25,
					ColorShift_Top = rgb(120, 220, 210),
				},
				Atmosphere = { Density = 0.27, Color = rgb(96, 130, 160), Decay = rgb(50, 74, 108), Haze = 1.6 },
				Grade = { Contrast = 0.12, Saturation = -0.08, TintColor = rgb(206, 236, 255), Brightness = 0.03 },
				Hero = { Color = rgb(196, 240, 236), Range = 18, Brightness = 0.8 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1,
					Ambient = rgb(80, 86, 100),
					OutdoorAmbient = rgb(110, 120, 138),
					EnvironmentDiffuseScale = 0.2,
					ColorShift_Top = rgb(200, 220, 230),
				},
				Atmosphere = { Color = rgb(180, 192, 200), Decay = rgb(106, 116, 134) },
				Grade = { TintColor = rgb(234, 242, 248) },
			},
		},
	},
	-- Waygate world 1, Olympus (zone id "Olympus", wave 4 stream B): the Shattered Heights at an endless sunset.
	-- Marble islands over a sea of cloud, a low gold sun, warm rose haze; night is a clear violet sky full of
	-- starlight where the temple fires and the bridges of light carry the warmth (LightScale 0.6).
	Olympus = {
		Lighting = {
			ClockTime = 17.4,
			Brightness = 2.6,
			Ambient = rgb(118, 100, 96),
			OutdoorAmbient = rgb(170, 140, 126),
			EnvironmentDiffuseScale = 0.5,
			EnvironmentSpecularScale = 0.4,
			ExposureCompensation = 0.1,
			ColorShift_Top = rgb(255, 196, 120),
			ShadowSoftness = 0.2,
		},
		Atmosphere = { Density = 0.22, Color = rgb(250, 206, 170), Decay = rgb(220, 140, 110), Glare = 0.35, Haze = 1.5 },
		Grade = { Contrast = 0.1, Saturation = 0.12, TintColor = rgb(255, 240, 222), Brightness = 0.02 },
		Hero = { Color = rgb(255, 226, 180), Range = 16, Brightness = 0.5 },
		Clock = { From = 15.8, To = 17.6 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2.2,
					Ambient = rgb(124, 96, 104),
					OutdoorAmbient = rgb(176, 128, 132),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.2,
					ColorShift_Top = rgb(255, 160, 110),
				},
				Atmosphere = { Color = rgb(250, 180, 160), Decay = rgb(200, 104, 110), Glare = 0.5, Haze = 1.7 },
				Grade = { Saturation = 0.15, TintColor = rgb(255, 228, 220) },
			},
			Night = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(98, 88, 132),
					OutdoorAmbient = rgb(128, 114, 176),
					EnvironmentDiffuseScale = 0.4,
					ExposureCompensation = 0.45,
					ColorShift_Top = rgb(190, 170, 255),
					ShadowSoftness = 0.3,
				},
				Atmosphere = { Density = 0.2, Color = rgb(132, 116, 178), Decay = rgb(78, 62, 128), Glare = 0, Haze = 1.2 },
				Grade = { Contrast = 0.12, Saturation = 0.06, TintColor = rgb(232, 224, 255), Brightness = 0.04 },
				Hero = { Color = rgb(255, 226, 180), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.2,
					Ambient = rgb(124, 106, 112),
					OutdoorAmbient = rgb(180, 150, 156),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.15,
					ColorShift_Top = rgb(255, 200, 190),
				},
				Atmosphere = { Density = 0.25, Color = rgb(250, 210, 206), Decay = rgb(210, 150, 160), Glare = 0.3, Haze = 1.8 },
				Grade = { TintColor = rgb(255, 238, 240) },
			},
		},
	},
	-- Waygate world 2, Frostveil (zone id "Frostveil", wave 4 stream B): the Drowned Glacier under a pale, low winter
	-- sun; blue shade on the snow, a cold white haze. Night is deep blue-green: the aurora over the northern peaks
	-- (WorldService Procedural.Aurora beams) burns through, the bonfires and runes carry the light (LightScale 0.85).
	Frostveil = {
		Lighting = {
			ClockTime = 15.8,
			Brightness = 2.1,
			Ambient = rgb(98, 110, 132),
			OutdoorAmbient = rgb(138, 156, 186),
			EnvironmentDiffuseScale = 0.5,
			EnvironmentSpecularScale = 0.45,
			ExposureCompensation = -0.05, -- the snow is bright: hold the exposure down a touch
			ColorShift_Top = rgb(230, 236, 255),
			ShadowSoftness = 0.3,
		},
		Atmosphere = { Density = 0.26, Color = rgb(206, 222, 240), Decay = rgb(140, 164, 196), Glare = 0.1, Haze = 1.8 },
		Grade = { Contrast = 0.12, Saturation = -0.06, TintColor = rgb(236, 244, 255), Brightness = 0 },
		Hero = { Color = rgb(255, 210, 170), Range = 16, Brightness = 0.6 },
		Clock = { From = 13.5, To = 16.2 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(104, 104, 136),
					OutdoorAmbient = rgb(150, 146, 188),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 190, 170),
				},
				Atmosphere = { Color = rgb(210, 196, 226), Decay = rgb(150, 120, 170), Glare = 0.25 },
				Grade = { TintColor = rgb(244, 236, 255) },
			},
			Night = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(70, 98, 118),
					OutdoorAmbient = rgb(92, 134, 156),
					EnvironmentDiffuseScale = 0.45,
					ExposureCompensation = 0.15, -- was 0.45: with the pale snow it washed the screen out (wave 5)
					ColorShift_Top = rgb(150, 196, 190), -- aurora-light on the snow (softened in wave 5: it dyed the snow green)
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.2, Color = rgb(70, 120, 130), Decay = rgb(34, 70, 96), Glare = 0, Haze = 1 },
				Grade = { Contrast = 0.14, Saturation = 0.04, TintColor = rgb(210, 255, 240), Brightness = 0 },
				Hero = { Color = rgb(255, 210, 170), Range = 18, Brightness = 1.1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(108, 108, 132),
					OutdoorAmbient = rgb(156, 154, 184),
					EnvironmentDiffuseScale = 0.3,
					ColorShift_Top = rgb(255, 206, 214),
				},
				Atmosphere = { Density = 0.28, Color = rgb(226, 214, 232), Decay = rgb(170, 150, 186), Glare = 0.15 },
				Grade = { TintColor = rgb(248, 240, 255) },
			},
		},
	},
	-- Waygate world 3, the Labyrinth (zone id "Labyrinth", wave 5 Zones stream): the Sunken Labyrinth on a bright
	-- Aegean late morning; warm limestone, teal water, a light sea haze. Night is a deep sea-blue under a big moon:
	-- the sea-fire of the horn altars and labryses carries the teal, the hearths the warmth (LightScale 0.75).
	Labyrinth = {
		Lighting = {
			ClockTime = 14.2,
			Brightness = 2.1,
			Ambient = rgb(104, 108, 104),
			OutdoorAmbient = rgb(150, 156, 146),
			EnvironmentDiffuseScale = 0.5,
			EnvironmentSpecularScale = 0.5,
			ExposureCompensation = 0,
			ColorShift_Top = rgb(255, 232, 196),
			ShadowSoftness = 0.25,
		},
		-- pale limestone floors: keep the haze low or the whole zone bleaches out
		Atmosphere = { Density = 0.2, Color = rgb(176, 206, 206), Decay = rgb(120, 164, 170), Glare = 0.1, Haze = 0.6 },
		Grade = { Contrast = 0.16, Saturation = 0.14, TintColor = rgb(250, 248, 238), Brightness = 0 },
		Hero = { Color = rgb(255, 222, 180), Range = 16, Brightness = 0.5 },
		Clock = { From = 11.5, To = 15.5 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(118, 100, 100),
					OutdoorAmbient = rgb(170, 136, 128),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 170, 120),
				},
				Atmosphere = { Color = rgb(236, 190, 170), Decay = rgb(170, 110, 110), Glare = 0.4, Haze = 1.7 },
				Grade = { Saturation = 0.12, TintColor = rgb(255, 236, 224) },
			},
			Night = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(70, 92, 112),
					OutdoorAmbient = rgb(96, 128, 152),
					EnvironmentDiffuseScale = 0.4,
					ExposureCompensation = 0.25,
					ColorShift_Top = rgb(170, 200, 230),
					ShadowSoftness = 0.35,
				},
				Atmosphere = { Density = 0.22, Color = rgb(70, 106, 130), Decay = rgb(34, 60, 90), Glare = 0, Haze = 1.2 },
				Grade = { Contrast = 0.12, Saturation = 0.02, TintColor = rgb(222, 238, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 222, 180), Range = 18, Brightness = 1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 2.1,
					Ambient = rgb(112, 104, 112),
					OutdoorAmbient = rgb(164, 150, 158),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 204, 186),
				},
				Atmosphere = { Density = 0.27, Color = rgb(226, 212, 214), Decay = rgb(160, 150, 170), Glare = 0.2, Haze = 1.8 },
				Grade = { TintColor = rgb(255, 240, 238) },
			},
		},
	},
	-- Waygate world 4, Gehenna (zone id "Gehenna", wave 5 Zones stream): the Burning Marches under a smoke-red sky.
	-- A sullen copper sun through the haze, warm-dark shade, the lava rivers glowing from below (LightScale 0.8).
	-- Night keeps the sky a deep oxblood rather than black: the lava, lanterns and tower fires carry the light.
	Gehenna = {
		Lighting = {
			ClockTime = 16.6,
			Brightness = 2,
			Ambient = rgb(112, 84, 76),
			OutdoorAmbient = rgb(156, 112, 96),
			EnvironmentDiffuseScale = 0.4,
			EnvironmentSpecularScale = 0.4,
			ExposureCompensation = 0.05,
			ColorShift_Top = rgb(255, 170, 110),
			ShadowSoftness = 0.3,
		},
		Atmosphere = { Density = 0.28, Color = rgb(186, 110, 78), Decay = rgb(120, 52, 40), Glare = 0.15, Haze = 1.3 },
		Grade = { Contrast = 0.12, Saturation = 0.08, TintColor = rgb(255, 238, 224), Brightness = 0 },
		Hero = { Color = rgb(255, 214, 170), Range = 16, Brightness = 0.6 },
		Clock = { From = 15, To = 17.4 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(120, 78, 74),
					OutdoorAmbient = rgb(164, 100, 92),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 130, 90),
				},
				Atmosphere = { Color = rgb(200, 100, 76), Decay = rgb(120, 40, 36), Glare = 0.3 },
				Grade = { Saturation = 0.1, TintColor = rgb(255, 230, 220) },
			},
			Night = {
				Lighting = {
					Brightness = 1.7,
					Ambient = rgb(96, 62, 64),
					OutdoorAmbient = rgb(130, 80, 78),
					EnvironmentDiffuseScale = 0.35,
					ExposureCompensation = 0.25,
					ColorShift_Top = rgb(220, 120, 100),
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.28, Color = rgb(120, 52, 44), Decay = rgb(60, 20, 22), Glare = 0, Haze = 1.6 },
				Grade = { Contrast = 0.14, Saturation = 0.06, TintColor = rgb(255, 226, 214), Brightness = 0.02 },
				Hero = { Color = rgb(255, 214, 170), Range = 18, Brightness = 1.1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(116, 86, 84),
					OutdoorAmbient = rgb(160, 116, 110),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.1,
					ColorShift_Top = rgb(255, 170, 140),
				},
				Atmosphere = { Density = 0.3, Color = rgb(196, 132, 112), Decay = rgb(120, 60, 60), Glare = 0.15 },
				Grade = { TintColor = rgb(255, 236, 230) },
			},
		},
	},
	-- Waygate world 5, Pandemonium (zone id "Pandemonium", wave 5 Zones stream, the endgame): the capital of Hell
	-- under a violet twilight that never ends; a cold pale sun low over the spires, lilac haze, black stone that the
	-- sin-sigils and soul-river light from below (LightScale 0.85). Night is indigo, never pitch: the sigils glow.
	Pandemonium = {
		Lighting = {
			ClockTime = 17.8,
			Brightness = 1.7,
			Ambient = rgb(84, 68, 100),
			OutdoorAmbient = rgb(116, 96, 136),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.5,
			ExposureCompensation = -0.1,
			ColorShift_Top = rgb(230, 196, 255),
			ShadowSoftness = 0.3,
		},
		Atmosphere = { Density = 0.26, Color = rgb(112, 82, 140), Decay = rgb(60, 34, 84), Glare = 0.1, Haze = 0.9 },
		Grade = { Contrast = 0.2, Saturation = 0.1, TintColor = rgb(246, 238, 255), Brightness = 0 },
		Hero = { Color = rgb(255, 226, 196), Range = 16, Brightness = 0.6 },
		Clock = { From = 16.8, To = 18 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(112, 86, 116),
					OutdoorAmbient = rgb(156, 116, 160),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.15,
					ColorShift_Top = rgb(255, 150, 170),
				},
				Atmosphere = { Color = rgb(190, 124, 170), Decay = rgb(110, 50, 110), Glare = 0.35 },
				Grade = { TintColor = rgb(255, 232, 244) },
			},
			Night = {
				Lighting = {
					Brightness = 1.8,
					Ambient = rgb(80, 72, 118),
					OutdoorAmbient = rgb(106, 96, 156),
					EnvironmentDiffuseScale = 0.4,
					ExposureCompensation = 0.25,
					ColorShift_Top = rgb(170, 160, 255),
					ShadowSoftness = 0.4,
				},
				Atmosphere = { Density = 0.26, Color = rgb(84, 70, 140), Decay = rgb(40, 28, 84), Glare = 0, Haze = 1.4 },
				Grade = { Contrast = 0.14, Saturation = 0.06, TintColor = rgb(230, 226, 255), Brightness = 0.02 },
				Hero = { Color = rgb(255, 226, 196), Range = 18, Brightness = 1.1 },
			},
			Dawn = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(108, 96, 120),
					OutdoorAmbient = rgb(150, 134, 164),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.12,
					ColorShift_Top = rgb(255, 196, 214),
				},
				Atmosphere = { Density = 0.3, Color = rgb(196, 164, 204), Decay = rgb(120, 90, 140), Glare = 0.2 },
				Grade = { TintColor = rgb(252, 240, 255) },
			},
		},
	},
	-- The Faction War's warzone, the Sundered Fields (zone id "Sundered", project 5): a split sky over a broken meadow.
	-- A low gold sun from the Concord's west, the Pact's violet haze rising out of the Rift in the east; warm marble
	-- light, lilac shadows. Night is deep indigo lit by the shrines' pillars and the soul-river (LightScale 0.75).
	Sundered = {
		Lighting = {
			ClockTime = 17.2,
			Brightness = 2.3,
			Ambient = rgb(110, 92, 108),
			OutdoorAmbient = rgb(158, 130, 140),
			EnvironmentDiffuseScale = 0.45,
			EnvironmentSpecularScale = 0.45,
			ExposureCompensation = 0.05,
			ColorShift_Top = rgb(255, 196, 140),
			ShadowSoftness = 0.25,
		},
		Atmosphere = { Density = 0.24, Color = rgb(214, 170, 176), Decay = rgb(130, 90, 150), Glare = 0.25, Haze = 1.3 },
		Grade = { Contrast = 0.14, Saturation = 0.12, TintColor = rgb(255, 242, 236), Brightness = 0.01 },
		Hero = { Color = rgb(255, 226, 196), Range = 16, Brightness = 0.55 },
		Clock = { From = 16.2, To = 17.8 },
		Phases = {
			Dusk = {
				Lighting = {
					Brightness = 2,
					Ambient = rgb(120, 90, 112),
					OutdoorAmbient = rgb(170, 120, 146),
					EnvironmentDiffuseScale = 0.3,
					ExposureCompensation = 0.2,
					ColorShift_Top = rgb(255, 156, 130),
				},
				Atmosphere = { Color = rgb(226, 150, 170), Decay = rgb(140, 70, 130), Glare = 0.4, Haze = 1.5 },
				Grade = { Saturation = 0.14, TintColor = rgb(255, 230, 236) },
			},
			Night = {
				Lighting = {
					Brightness = 1.9,
					Ambient = rgb(90, 80, 126),
					OutdoorAmbient = rgb(118, 106, 168),
					EnvironmentDiffuseScale = 0.4,
					ExposureCompensation = 0.35,
					ColorShift_Top = rgb(180, 166, 255),
					ShadowSoftness = 0.35,
				},
				Atmosphere = { Density = 0.28, Color = rgb(170, 150, 206), Decay = rgb(100, 80, 150), Glare = 0.2 },
				Grade = { TintColor = rgb(248, 240, 255) },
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

local function grade(): ColorCorrectionEffect
	local cc = Lighting:FindFirstChild(GRADE)
	if not cc then
		cc = Instance.new("ColorCorrectionEffect")
		cc.Name = GRADE
		cc.Contrast, cc.Saturation, cc.Brightness, cc.TintColor = 0, 0, 0, Color3.new(1, 1, 1)
		cc.Parent = Lighting
	end
	return cc :: ColorCorrectionEffect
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
	active = key
	local preset = presetFor(id, owner)
	activePreset = preset
	tweenTo(Lighting, EASE_IN, lightingGoal(preset))
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		tweenTo(atmosphere, EASE_IN, preset.Atmosphere)
	end
	tweenTo(grade(), EASE_IN, preset.Grade)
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
	local cc = Lighting:FindFirstChild(GRADE)
	if cc then
		tweenTo(cc, EASE_OUT, { Contrast = 0, Saturation = 0, Brightness = 0, TintColor = Color3.new(1, 1, 1) })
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
	local colors = if type(data.MaterialColors) == "table" then data.MaterialColors else {}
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
function DungeonLighting.WorldClock(zoneId: string?): { From: number, To: number }?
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
	local info = TweenInfo.new(math.max(tonumber(seconds) or 2, 0.05), Enum.EasingStyle.Linear)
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
	tweenTo(grade(), info, preset.Grade)
	local light = heroLight()
	if light then
		light.Color = preset.Hero.Color
		light.Range = preset.Hero.Range
		tweenTo(light, info, { Brightness = preset.Hero.Brightness })
	end
end

return DungeonLighting
