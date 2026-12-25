-- Pantheon Online environment dressing (client only, cosmetic; ONLINE.md "Wave 4", stream E). Lighting itself (sun,
-- ambient, Atmosphere, colour grade, hero light) stays DungeonLighting's; this module dresses everything around it to
-- match the preset it shows:
--   * Sky: a per-zone Sky (the place's own skybox textures, so it darkens to stars and a moon at night): sun size,
--     moon, star count, sunless for Asphodel. The place's Sky is parked while ours shows and put back after.
--   * Clouds: Terrain Clouds per zone and phase (cover, density, colour), heavier in rain, mist, sandstorms and ash.
--     Their shadows drift over the ground, the main thing the high isometric camera sees of the sky. Polish step 2:
--     fair-weather cover stays at or under ~0.45; above that the cloud shadows covered most of the frame (Yomi read
--     dark and murky at midday under 0.58).
--   * Post FX: the place's Bloom / SunRays tuned per zone and phase (the arena's values come back after). Depth of
--     field is left alone (off for the isometric view). GraphicsSettings (stream F) switches the effects themselves.
--   * Terrain grass length per zone.
--   * Near the hero (open world only): drifting dust motes in sunlight, soft god-ray shafts slanting along the sun,
--     heat shimmer over the desert by day, and ground detail (pebbles, dry tufts, flowers) scattered on the terrain
--     round the camera focus in cells, by ground material, density from GraphicsSettings Foliage. Polish step 5: on the
--     step-3 stand-in ground (ZoneGround slots) the scatter is chosen per zone slot (SLOT_SCATTER: leaf litter, cinder
--     shards, twigs, stones), and every cell model is tagged DecorDetail so the Low / low-Foliage hiding applies.
--
-- Owners: it dresses only while DungeonLighting shows an open-world preset (owner "world", or "menu" for WorldBackdrop's
-- title shots; DungeonLighting.Current). A Trials or Online dungeon run (owner "run") and the arena get their own sky
-- and effects back untouched. Weather (Weather.State / Clock / Focus / Active) is read lazily.
--
--   Environment.Start()      idempotent
--   Environment.Profile(id?) -> the dressing table for a DungeonLighting preset id (debug / other modules)

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Environment = {}

local player = Players.LocalPlayer

local TICK = 0.5
local EASE = TweenInfo.new(TICK + 0.1, Enum.EasingStyle.Linear)
local SKY_NAME = "PantheonSky"
local CLOUDS_NAME = "PantheonClouds"
local FOLDER_NAME = "PantheonEnvironment"

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local function seq(...: number): NumberSequence
	local points = {}
	local values = { ... }
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

-- Verified to load in Studio (ContentProvider, 2026-12-15): the place's skybox, sun and moon; the engine's moon; the
-- GlowFx wisp flipbook (Weather uses it too); the engine's sparkle and circle sprites.
local SKYBOX = {
	SkyboxBk = "rbxassetid://6444884337",
	SkyboxDn = "rbxassetid://6444884785",
	SkyboxFt = "rbxassetid://6444884337",
	SkyboxLf = "rbxassetid://6444884337",
	SkyboxRt = "rbxassetid://6444884337",
	SkyboxUp = "rbxassetid://6412503613",
	SunTextureId = "rbxassetid://6196665106",
}
local MOON = "rbxasset://sky/moon.jpg"
local TEX = {
	Wisp = "rbxassetid://89098456622187", -- 4x4 flipbook
	Sparkle = "rbxasset://textures/particles/sparkles_main.dds",
	Circle = "rbxasset://textures/whiteCircle.png",
	Square = "rbxasset://textures/particles/SquareParticle.png", -- solid card: god-ray beams
}

----------------------------------------------------------------------------------------------------
-- Profiles (by DungeonLighting preset id). Phase tables: Day, plus optional Dusk / Night / Dawn (missing = Day).
----------------------------------------------------------------------------------------------------

type Phased = { [string]: { [string]: any } }

local PROFILES: { [string]: any } = {
	Outskirts = { -- desert gold: a big white-gold sun, thin high cloud, clear starry nights
		Sky = { SunAngularSize = 15, MoonAngularSize = 12, StarCount = 3500, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.36, Density = 0.26, Color = rgb(255, 246, 232) },
			Dusk = { Cover = 0.42, Density = 0.3, Color = rgb(255, 184, 140) },
			Night = { Cover = 0.32, Density = 0.22, Color = rgb(96, 108, 150) },
			Dawn = { Cover = 0.45, Density = 0.3, Color = rgb(255, 206, 200) },
		},
		Bloom = {
			Day = { Intensity = 0.3, Size = 24, Threshold = 1.4 }, -- the bright sand and white plaster must not bloom
			Dusk = { Intensity = 0.4, Size = 26, Threshold = 1.25 },
			-- torches and lanterns glow; was Threshold 0.9 / Intensity 0.7, which with the lamps at x3.2 turned every
			-- lamp pool on the sand into a white disc (audit 47)
			Night = { Intensity = 0.5, Size = 26, Threshold = 1.15 },
		},
		SunRays = {
			Day = { Intensity = 0.03, Spread = 0.4 },
			Dusk = { Intensity = 0.1, Spread = 0.6 },
			Night = { Intensity = 0, Spread = 0.3 },
			Dawn = { Intensity = 0.08, Spread = 0.55 },
		},
		GrassLength = 0.5, -- the oasis's grass: short and dry
		GodRays = { Color = rgb(255, 228, 176), Count = 3, Strength = 0.9, Width = 9 },
		Motes = { Color = rgb(255, 236, 196), Rate = 5 },
		Shimmer = { Rate = 4 },
		Scatter = "Desert",
		Flowers = { rgb(240, 160, 60), rgb(226, 90, 60), rgb(250, 214, 96) }, -- marigold, desert rose, sunflower
	},
	LanternRoad = { -- misty violet dusk: a smaller sun low in the haze, a large moon over the pass
		Sky = { SunAngularSize = 9, MoonAngularSize = 17, StarCount = 2600, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.4, Density = 0.3, Color = rgb(236, 240, 250) },
			Dusk = { Cover = 0.46, Density = 0.34, Color = rgb(222, 168, 208) },
			Night = { Cover = 0.4, Density = 0.28, Color = rgb(110, 112, 168) },
			Dawn = { Cover = 0.42, Density = 0.3, Color = rgb(250, 200, 214) },
		},
		Bloom = {
			Day = { Intensity = 0.35, Size = 26, Threshold = 1.3 },
			Night = { Intensity = 0.55, Size = 28, Threshold = 1.1 }, -- paper lanterns
		},
		SunRays = {
			Day = { Intensity = 0.05, Spread = 0.5 },
			Dusk = { Intensity = 0.1, Spread = 0.65 },
			Night = { Intensity = 0, Spread = 0.3 },
		},
		GrassLength = 0.9,
		GodRays = { Color = rgb(255, 196, 140), Count = 4, Strength = 1, Width = 8 },
		Motes = { Color = rgb(255, 226, 170), Rate = 5 }, -- golden pollen
		Scatter = "Meadow",
		Flowers = { rgb(246, 244, 255), rgb(255, 186, 212), rgb(170, 156, 240), rgb(255, 214, 120) },
	},
	AsphodelFields = { -- sunless underworld: no sun, no moon, no stars; a low grey-teal overcast
		Sky = { SunAngularSize = 0, MoonAngularSize = 0, StarCount = 0, CelestialBodiesShown = false },
		Clouds = {
			Day = { Cover = 0.5, Density = 0.32, Color = rgb(190, 200, 186) },
			Night = { Cover = 0.5, Density = 0.32, Color = rgb(70, 98, 104) },
		},
		Bloom = {
			-- soul-fire braziers; polish step 2: the pale pavement under the teal lamps bloomed into a white haze at
			-- night (1.05), so the threshold now sits above the lit floor
			Day = { Intensity = 0.4, Size = 26, Threshold = 1.4 },
			Night = { Intensity = 0.4, Size = 26, Threshold = 1.6 },
		},
		SunRays = { Day = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.8,
		-- pale soul-light falling through the overcast (Weather's soul motes cover the drifting lights)
		GodRays = { Color = rgb(180, 240, 230), Count = 2, Strength = 0.7, Width = 10, AnyTime = true },
		Scatter = "Underworld",
		Flowers = { rgb(240, 244, 236), rgb(226, 232, 214) }, -- asphodel: white star flowers
	},
	-- Wave 5 fix: Frostveil whited out. The default profile's night bloom (Threshold 0.9) caught the whole snowfield
	-- (snow is near-white under ExposureCompensation 0.45) and smeared the screen white. Snow worlds bloom only the
	-- fires, the aurora and spell light: a threshold well above lit snow, and a small, soft size.
	Frostveil = { -- the drowned glacier: a low pale sun, aurora nights
		Sky = { SunAngularSize = 8, MoonAngularSize = 15, StarCount = 3800, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.44, Density = 0.3, Color = rgb(226, 234, 246) },
			Dusk = { Cover = 0.46, Density = 0.32, Color = rgb(232, 196, 214) },
			Night = { Cover = 0.35, Density = 0.25, Color = rgb(84, 112, 140) },
		},
		Bloom = {
			-- polish step 2: the snowfield and the Frost Elk still bloomed white at 1.6; lit snow now sits under 1.8
			Day = { Intensity = 0.2, Size = 18, Threshold = 1.8 },
			Night = { Intensity = 0.35, Size = 22, Threshold = 1.4 },
		},
		SunRays = { Day = { Intensity = 0.02, Spread = 0.35 }, Night = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.4,
		Motes = { Color = rgb(236, 246, 255), Rate = 3 }, -- drifting ice glitter
		Scatter = "Meadow",
		Flowers = { rgb(226, 236, 255), rgb(180, 206, 255) },
	},
	Olympus = { -- the Shattered Heights: golden afternoon over a sea of cloud
		Sky = { SunAngularSize = 13, MoonAngularSize = 14, StarCount = 3000, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.36, Density = 0.24, Color = rgb(250, 248, 244) },
			Dusk = { Cover = 0.44, Density = 0.3, Color = rgb(255, 190, 150) },
			Night = { Cover = 0.4, Density = 0.28, Color = rgb(120, 116, 170) },
		},
		Bloom = {
			-- white marble and the bridges of light: the bridges bloomed into white slabs at 1.3 (audit 17)
			Day = { Intensity = 0.25, Size = 22, Threshold = 1.6 },
			Night = { Intensity = 0.4, Size = 24, Threshold = 1.6 }, -- lamp-lit marble bloomed white at 1.25
		},
		SunRays = { Day = { Intensity = 0.05, Spread = 0.5 }, Dusk = { Intensity = 0.1, Spread = 0.6 }, Night = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.7,
		GodRays = { Color = rgb(255, 226, 160), Count = 3, Strength = 0.8, Width = 9 },
		Motes = { Color = rgb(255, 236, 190), Rate = 4 },
		Scatter = "Meadow",
		Flowers = { rgb(255, 250, 240), rgb(255, 214, 120), rgb(186, 170, 255) },
	},
	-- the wave 5 worlds (Zones stream)
	Labyrinth = { -- the Sunken Labyrinth: an Aegean late morning, sea haze, teal water
		Sky = { SunAngularSize = 12, MoonAngularSize = 18, StarCount = 3000, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.42, Density = 0.28, Color = rgb(250, 248, 240) },
			Dusk = { Cover = 0.48, Density = 0.32, Color = rgb(255, 196, 160) },
			Night = { Cover = 0.36, Density = 0.26, Color = rgb(84, 112, 140) },
		},
		Bloom = {
			Day = { Intensity = 0.25, Size = 22, Threshold = 1.5 },
			Night = { Intensity = 0.4, Size = 24, Threshold = 1.55 }, -- lamp-lit limestone, as on Olympus
		},
		SunRays = { Day = { Intensity = 0.04, Spread = 0.45 }, Night = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.6,
		Motes = { Color = rgb(200, 250, 240), Rate = 3 },
		Scatter = "Meadow",
		Flowers = { rgb(255, 246, 230), rgb(240, 120, 90), rgb(120, 170, 255) },
	},
	Gehenna = { -- the Burning Marches: a smoke-red sky, embers on the wind
		Sky = { SunAngularSize = 16, MoonAngularSize = 16, StarCount = 600, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.48, Density = 0.36, Color = rgb(150, 92, 72) },
			Dusk = { Cover = 0.52, Density = 0.4, Color = rgb(170, 80, 60) },
			Night = { Cover = 0.5, Density = 0.38, Color = rgb(96, 40, 36) },
		},
		Bloom = {
			Day = { Intensity = 0.38, Size = 24, Threshold = 1.25 }, -- the lava should bloom, the ash should not
			Night = { Intensity = 0.5, Size = 26, Threshold = 1.1 },
		},
		SunRays = { Day = { Intensity = 0.05, Spread = 0.4 }, Night = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.3,
		Motes = { Color = rgb(255, 170, 80), Rate = 4 },
		Shimmer = { Rate = 3 }, -- polish step 5: heat haze off the cinder plains (High / Ultra only: PostFX)
		Scatter = "Underworld",
		Flowers = { rgb(200, 60, 40), rgb(255, 150, 60) },
	},
	Pandemonium = { -- the Throne of Sin: an endless violet twilight over black spires
		Sky = { SunAngularSize = 9, MoonAngularSize = 22, StarCount = 4000, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.42, Density = 0.3, Color = rgb(170, 140, 196) },
			Dusk = { Cover = 0.46, Density = 0.34, Color = rgb(196, 120, 160) },
			Night = { Cover = 0.4, Density = 0.3, Color = rgb(70, 56, 120) },
		},
		Bloom = {
			Day = { Intensity = 0.38, Size = 24, Threshold = 1.2 }, -- the sigils are the accents: let them glow
			Night = { Intensity = 0.5, Size = 26, Threshold = 1.1 },
		},
		SunRays = { Day = { Intensity = 0.04, Spread = 0.45 }, Night = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.3,
		Motes = { Color = rgb(210, 190, 255), Rate = 4 },
		Scatter = "Underworld",
		Flowers = { rgb(170, 120, 255), rgb(220, 200, 255) },
	},
	Sundered = { -- the Faction War's Sundered Fields: a split sky, gold sun west, violet haze rising from the Rift
		Sky = { SunAngularSize = 12, MoonAngularSize = 18, StarCount = 3500, CelestialBodiesShown = true },
		Clouds = {
			Day = { Cover = 0.42, Density = 0.3, Color = rgb(250, 214, 196) },
			Dusk = { Cover = 0.46, Density = 0.32, Color = rgb(230, 150, 170) },
			Night = { Cover = 0.42, Density = 0.3, Color = rgb(96, 80, 140) },
		},
		Bloom = {
			Day = { Intensity = 0.32, Size = 24, Threshold = 1.35 },
			Night = { Intensity = 0.5, Size = 26, Threshold = 1.15 },
		},
		SunRays = { Day = { Intensity = 0.05, Spread = 0.5 }, Dusk = { Intensity = 0.1, Spread = 0.6 }, Night = { Intensity = 0, Spread = 0.3 } },
		GrassLength = 0.5,
		GodRays = { Color = rgb(255, 216, 170), Count = 2, Strength = 0.6, Width = 8 },
		Motes = { Color = rgb(255, 220, 230), Rate = 3 },
		Scatter = "Meadow",
		Flowers = { rgb(255, 230, 170), rgb(190, 150, 255), rgb(255, 250, 240) },
	},
}

-- Any other open-world preset (new worlds): a neutral dressing that keeps the sky and only adds soft clouds.
local DEFAULT_PROFILE = {
	Sky = { SunAngularSize = 11, MoonAngularSize = 13, StarCount = 3000, CelestialBodiesShown = true },
	Clouds = {
		Day = { Cover = 0.5, Density = 0.35, Color = rgb(255, 255, 255) },
		Night = { Cover = 0.4, Density = 0.28, Color = rgb(100, 110, 150) },
	},
	Bloom = { Day = { Intensity = 0.3, Size = 24, Threshold = 1.4 }, Night = { Intensity = 0.45, Size = 26, Threshold = 1.15 } },
	SunRays = { Day = { Intensity = 0.04, Spread = 0.45 }, Night = { Intensity = 0, Spread = 0.3 } },
	Scatter = "Meadow",
	Flowers = { rgb(246, 244, 255), rgb(255, 214, 120) },
}

-- Weather: cloud overrides at full intensity (Weather.State); ShaftCut / MoteCut: how much the state dims sunlight
-- effects (1 = gone).
local WEATHER_CLOUDS: { [string]: any } = {
	Sandstorm = { Cover = 0.7, Density = 0.55, Color = rgb(214, 168, 112), ShaftCut = 1, MoteCut = 1 },
	Heat = { Cover = 0.2, Density = 0.2, ShaftCut = 0, MoteCut = 0 },
	Mist = { Cover = 0.6, Density = 0.4, Color = rgb(214, 216, 232), ShaftCut = 0.5, MoteCut = 0.6 },
	Rain = { Cover = 0.88, Density = 0.72, Color = rgb(130, 138, 156), ShaftCut = 1, MoteCut = 1 },
	Ash = { Cover = 0.78, Density = 0.6, Color = rgb(132, 132, 140), ShaftCut = 0.8, MoteCut = 1 },
	SoulTide = { Color = rgb(150, 226, 214), ShaftCut = 0, MoteCut = 0 },
	SeaFog = { Cover = 0.6, Density = 0.4, Color = rgb(190, 214, 214), ShaftCut = 0.5, MoteCut = 0.6 },
	Squall = { Cover = 0.9, Density = 0.74, Color = rgb(116, 136, 146), ShaftCut = 1, MoteCut = 1 },
	Ashfall = { Cover = 0.8, Density = 0.62, Color = rgb(104, 84, 80), ShaftCut = 0.8, MoteCut = 0.5 },
	Brimstone = { Cover = 0.7, Density = 0.55, Color = rgb(200, 120, 60), ShaftCut = 1, MoteCut = 0 },
	Eclipse = { Cover = 0.7, Density = 0.5, Color = rgb(90, 70, 120), ShaftCut = 1, MoteCut = 0 },
	SoulStorm = { Cover = 0.8, Density = 0.6, Color = rgb(150, 120, 200), ShaftCut = 1, MoteCut = 0 },
	Snowfall = { Cover = 0.62, Density = 0.42, Color = rgb(214, 222, 236), ShaftCut = 0.7, MoteCut = 0.3 },
	Blizzard = { Cover = 0.85, Density = 0.65, Color = rgb(200, 210, 226), ShaftCut = 1, MoteCut = 1 },
	Riftstorm = { Cover = 0.72, Density = 0.52, Color = rgb(130, 100, 180), ShaftCut = 1, MoteCut = 0.5 },
}

-- Ground detail by Terrain material: weighted item kinds per sample ("None" leaves the spot bare).
local SCATTER_RULES: { [string]: { [string]: { [string]: number } } } = {
	Desert = {
		Sand = { Pebble = 0.07, DryTuft = 0.12, None = 0.81 },
		Ground = { Pebble = 0.15, DryTuft = 0.25, None = 0.6 },
		Mud = { Tuft = 0.4, Pebble = 0.2, None = 0.4 },
		Grass = { Flower = 0.45, Tuft = 0.25, None = 0.3 },
		LeafyGrass = { Flower = 0.45, Tuft = 0.25, None = 0.3 },
		Sandstone = { Pebble = 0.5, None = 0.5 },
		Rock = { Pebble = 0.5, None = 0.5 },
		Limestone = { Pebble = 0.35, None = 0.65 },
		Salt = { Pebble = 0.15, None = 0.85 },
		Cobblestone = { Pebble = 0.1, None = 0.9 },
		Pavement = { Pebble = 0.08, None = 0.92 },
	},
	Meadow = {
		Grass = { Flower = 0.4, Tuft = 0.2, Pebble = 0.05, None = 0.35 },
		LeafyGrass = { Flower = 0.35, Tuft = 0.25, None = 0.4 },
		Ground = { Pebble = 0.3, Tuft = 0.3, None = 0.4 },
		Mud = { Tuft = 0.35, Pebble = 0.15, None = 0.5 },
		Rock = { Pebble = 0.45, Tuft = 0.1, None = 0.45 },
		Slate = { Pebble = 0.45, None = 0.55 },
		Sand = { Pebble = 0.3, None = 0.7 },
		Cobblestone = { Tuft = 0.12, None = 0.88 },
		Pavement = { Tuft = 0.08, None = 0.92 },
		Snow = { Pebble = 0.12, None = 0.88 },
	},
	Underworld = {
		Grass = { Flower = 0.5, Tuft = 0.15, None = 0.35 },
		LeafyGrass = { Flower = 0.4, Tuft = 0.2, None = 0.4 },
		Ground = { Pebble = 0.35, DryTuft = 0.2, None = 0.45 },
		Mud = { Pebble = 0.2, None = 0.8 },
		Rock = { Pebble = 0.45, None = 0.55 },
		Slate = { Pebble = 0.45, None = 0.55 },
		Basalt = { Pebble = 0.4, None = 0.6 },
		Limestone = { Pebble = 0.2, None = 0.8 },
		Sand = { Pebble = 0.3, None = 0.7 },
	},
}

-- Polish step 5: the step-3 stand-in ground "slots" (Shared/Online/ZoneGround: a zone paints its own shades with
-- default materials it doesn't otherwise use, e.g. Outskirts Basalt = cracked clay, Frostveil Sand = snow shade). A
-- material that is a slot in the zone takes these rules instead of the default-name ones above (which would dress
-- Frostveil's snow shade as sand); a slot with no entry stays bare. Kinds: Pebble, Tuft, DryTuft, Flower, Leaf (litter
-- chips in the slot's own autumn colours), Shard (angular cinder / obsidian chips), Twig.
local SLOT_SCATTER: { [string]: { [string]: { [string]: number } } } = {
	Outskirts = {
		CrackedClay = { Pebble = 0.3, DryTuft = 0.12, Shard = 0.1, None = 0.48 },
		DuneShade = { DryTuft = 0.08, Pebble = 0.05, None = 0.87 },
		Shoulder = { Pebble = 0.35, Twig = 0.05, None = 0.6 },
		CliffFace = { Pebble = 0.4, None = 0.6 },
	},
	Yomi = {
		MossEarth = { Tuft = 0.35, Flower = 0.1, Pebble = 0.12, None = 0.43 },
		LeafLitter = { Leaf = 0.55, Twig = 0.15, None = 0.3 },
		TrailEdge = { Pebble = 0.3, Tuft = 0.15, None = 0.55 },
	},
	Asphodel = {
		Ash = { Pebble = 0.2, DryTuft = 0.12, None = 0.68 },
		GreySoil = { DryTuft = 0.25, Pebble = 0.2, Flower = 0.08, None = 0.47 },
	},
	Olympus = {
		Kerb = { Tuft = 0.12, None = 0.88 },
		Hollow = { Tuft = 0.35, Flower = 0.3, None = 0.35 },
	},
	Frostveil = {
		SnowShade = { Pebble = 0.08, Twig = 0.05, None = 0.87 },
		PackedSnow = { Pebble = 0.06, None = 0.94 },
		FrozenStreet = { Pebble = 0.12, Twig = 0.06, None = 0.82 },
		Shingle = { Pebble = 0.55, Twig = 0.08, None = 0.37 },
		DarkRock = { Pebble = 0.35, None = 0.65 },
	},
	Labyrinth = {
		TerraRossa = { DryTuft = 0.3, Pebble = 0.2, Flower = 0.08, None = 0.42 },
		Kerb = { Pebble = 0.2, Tuft = 0.06, None = 0.74 },
	},
	Gehenna = {
		Ash = { Shard = 0.2, Pebble = 0.15, None = 0.65 },
		Cinder = { Shard = 0.35, Pebble = 0.1, None = 0.55 },
	},
	Pandemonium = {
		Onyx = { Shard = 0.08, None = 0.92 },
		Obsidian = { Shard = 0.4, None = 0.6 },
		Kerb = { Pebble = 0.15, None = 0.85 },
	},
	Sundered = {
		WhiteMarble = { Pebble = 0.12, Tuft = 0.05, None = 0.83 },
		GoldMeadow = { Tuft = 0.3, Flower = 0.3, None = 0.4 },
		Blight = { DryTuft = 0.25, Shard = 0.2, None = 0.55 },
		RidgeEdge = { Pebble = 0.4, None = 0.6 },
	},
}

-- zone -> { [default material name] = slot name }, from ZoneGround (lazily; nil entry = not a slot)
local slotIndex: { [string]: { [string]: string } } = {}
local zoneGround: any = nil
local function slotOf(zone: string, material: string): string?
	local index = slotIndex[zone]
	if not index then
		index = {}
		if zoneGround == nil then
			local ok, result = pcall(function()
				return require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("ZoneGround"))
			end)
			zoneGround = if ok and type(result) == "table" then result else false
		end
		local cfg = zoneGround and zoneGround.Get(zone)
		for name, slot in (cfg and cfg.Slots) or {} do
			index[slot.Material] = name
		end
		slotIndex[zone] = index
	end
	return index[material]
end

local CELL = 14 -- studs per scatter cell
local SCATTER_RADIUS = 112 -- cells whose centre is this close to the focus are dressed (the iso camera sees ~110 studs either side)
local SCATTER_KEEP = 132 -- and torn down past this
local SAMPLES_PER_CELL = 5 -- at Foliage 1
local CELLS_PER_STEP = 3 -- built per frame

function Environment.Profile(id: string?): any
	return if id then PROFILES[id] or DEFAULT_PROFILE else DEFAULT_PROFILE
end

----------------------------------------------------------------------------------------------------
-- Lazy modules
----------------------------------------------------------------------------------------------------

local function lazyModule(parent: Instance?, name: string): any
	local module = parent and parent:FindFirstChild(name)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			return result
		end
	end
	return nil
end

local dungeonLighting: any = nil
local function lighting(): any
	if dungeonLighting == nil then
		dungeonLighting = lazyModule(script.Parent.Parent:FindFirstChild("Trials"), "DungeonLighting") or false
	end
	return dungeonLighting or nil
end

local weatherModule: any = nil
local function weather(): any
	if weatherModule == nil then
		weatherModule = lazyModule(script.Parent, "Weather") or false
	end
	return weatherModule or nil
end

-- GraphicsSettings (stream F): Get(key) and the Changed (key, value) signal. Without it, a fallback from Roblox's own
-- quality slider.
local graphicsModule: any = nil
local graphicsHooked = false
local dirtyGraphics = true
local function graphics(): any
	if graphicsModule == nil then
		graphicsModule = lazyModule(script.Parent.Parent, "GraphicsSettings") or false
	end
	if graphicsModule and not graphicsHooked then
		graphicsHooked = true
		local changed = graphicsModule.Changed
		if type(changed) == "table" and type(changed.Connect) == "function" then
			pcall(function()
				changed:Connect(function()
					dirtyGraphics = true
				end)
			end)
		end
	end
	return graphicsModule or nil
end

local function fallbackQuality(): string
	local ok, level = pcall(function()
		return (UserSettings():GetService("UserGameSettings") :: any).SavedQualityLevel.Value
	end)
	if ok and type(level) == "number" and level > 0 then
		return if level <= 3 then "Low" elseif level <= 6 then "Medium" elseif level <= 8 then "High" else "Ultra"
	end
	return "High"
end

local FALLBACK = {
	Low = { PostFX = false, Bloom = false, Foliage = 0, Shadows = false },
	Medium = { PostFX = false, Bloom = true, Foliage = 0.5, Shadows = true },
	High = { PostFX = true, Bloom = true, Foliage = 0.8, Shadows = true },
	Ultra = { PostFX = true, Bloom = true, Foliage = 1, Shadows = true },
}

local function setting(key: string): any
	local gs = graphics()
	if gs and type(gs.Get) == "function" then
		local ok, value = pcall(gs.Get, key)
		if ok and value ~= nil then
			return value
		end
	end
	local quality = fallbackQuality()
	if key == "Quality" then
		return quality
	end
	return (FALLBACK[quality] or FALLBACK.High)[key]
end

type Gfx = { Low: boolean, PostFX: boolean, Foliage: number }
local gfx: Gfx = { Low = false, PostFX = true, Foliage = 0.8 }

local function readGraphics()
	dirtyGraphics = false
	local quality = setting("Quality")
	local foliage = tonumber(setting("Foliage")) or 0.8
	gfx.Low = quality == "Low"
	gfx.PostFX = setting("PostFX") ~= false and not gfx.Low
	-- Low: no ground detail (its Foliage 0.25 still thins the grass elsewhere); below 0.3 counts as off
	gfx.Foliage = if gfx.Low or foliage < 0.3 then 0 else math.clamp(foliage, 0, 1)
end

----------------------------------------------------------------------------------------------------
-- Phase blending
----------------------------------------------------------------------------------------------------

local function phaseWeights(): { [string]: number }
	local w = weather()
	if w then
		local ok, clock = pcall(w.Clock)
		if ok and type(clock) == "table" and clock.Active and type(clock.Weights) == "table" then
			return clock.Weights
		end
	end
	return { Dusk = 0, Night = 0, Dawn = 0 }
end

local function lerpValue(a: any, b: any, t: number): any
	if type(a) == "number" and type(b) == "number" then
		return a + (b - a) * t
	elseif typeof(a) == "Color3" and typeof(b) == "Color3" then
		return a:Lerp(b, t)
	end
	return if t >= 0.5 then b else a
end

-- The Day values with each phase's overrides blended in by its weight.
local function blend(phased: Phased?, weights: { [string]: number }): { [string]: any }
	if not phased or not phased.Day then
		return {}
	end
	local out = table.clone(phased.Day)
	for key, base in phased.Day do
		local value = base
		for phase, weight in weights do
			local over = weight > 0 and phased[phase] and phased[phase][key]
			if over ~= nil then
				value = lerpValue(value, over, weight)
			end
		end
		out[key] = value
	end
	return out
end

-- How much of the day's sun is up (0 at full night; dusk / dawn count half), from the same weights.
local function sunLevel(weights: { [string]: number }): number
	return math.clamp(1 - (weights.Night or 0) - 0.5 * ((weights.Dusk or 0) + (weights.Dawn or 0)), 0, 1)
end

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local state = {
	PresetId = nil :: string?,
	Owner = nil :: string?,
	Profile = nil :: any,
	Tweens = {} :: { Tween },
	-- sky
	ParkedSky = nil :: Sky?,
	ParkedSkyParent = nil :: Instance?,
	Sky = nil :: Sky?,
	-- clouds
	Clouds = nil :: Clouds?,
	CloudsOwned = false,
	CloudsSaved = nil :: any,
	-- post effects: [effect] = saved properties
	Effects = {} :: { [Instance]: { [string]: any } },
	OwnedEffects = {} :: { Instance },
	GrassSaved = nil :: number?,
	-- near-hero dressing
	Folder = nil :: Folder?,
	Holder = nil :: BasePart?,
	Motes = nil :: ParticleEmitter?,
	Shimmer = nil :: ParticleEmitter?,
	Shafts = {} :: { any },
	Cells = {} :: { [string]: { Model: Model, X: number, Z: number } },
	Queue = {} :: { { X: number, Z: number } },
	ScatterZone = nil :: string?,
	ScatterFoliage = -1,
	Sun = 1,
	ShaftCut = 0,
	MoteCut = 0,
	Near = false,
}

local function stopTweens()
	for _, t in state.Tweens do
		t:Cancel()
	end
	table.clear(state.Tweens)
end

local function ease(instance: Instance, goal: { [string]: any })
	if next(goal) == nil then
		return
	end
	local ok, tween = pcall(TweenService.Create, TweenService, instance, EASE, goal)
	if ok and tween then
		table.insert(state.Tweens, tween)
		tween:Play()
	end
end

----------------------------------------------------------------------------------------------------
-- Sky
----------------------------------------------------------------------------------------------------

local function placeSky(): Sky?
	for _, child in Lighting:GetChildren() do
		if child:IsA("Sky") and child.Name ~= SKY_NAME then
			return child
		end
	end
	return nil
end

local function showSky(profile: any)
	local spec = profile.Sky or DEFAULT_PROFILE.Sky
	local sky = state.Sky
	if not sky or not sky.Parent then
		local original = state.ParkedSky or placeSky()
		local fresh: Sky
		if original then
			fresh = original:Clone() :: Sky
		else
			fresh = Instance.new("Sky")
			for key, value in SKYBOX do
				(fresh :: any)[key] = value
			end
		end
		fresh.Name = SKY_NAME
		fresh.MoonTextureId = MOON
		if original and not state.ParkedSky then
			state.ParkedSky = original
			state.ParkedSkyParent = original.Parent
			original.Parent = nil
		end
		fresh.Parent = Lighting
		state.Sky = fresh
		sky = fresh
	end
	local s = sky :: Sky
	for key, value in spec do
		pcall(function()
			(s :: any)[key] = value
		end)
	end
end

local function restoreSky()
	if state.Sky then
		state.Sky:Destroy()
		state.Sky = nil
	end
	if state.ParkedSky then
		state.ParkedSky.Parent = state.ParkedSkyParent or Lighting
		state.ParkedSky = nil
		state.ParkedSkyParent = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Clouds
----------------------------------------------------------------------------------------------------

local CLOUD_KEYS = { "Cover", "Density", "Color", "Enabled" }

local function cloudsInstance(): Clouds?
	if state.Clouds and state.Clouds.Parent then
		return state.Clouds
	end
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain then
		return nil
	end
	local existing = terrain:FindFirstChildOfClass("Clouds")
	if existing then
		state.CloudsSaved = {}
		for _, key in CLOUD_KEYS do
			state.CloudsSaved[key] = (existing :: any)[key]
		end
		state.CloudsOwned = false
		state.Clouds = existing
		return existing
	end
	local ok, clouds = pcall(Instance.new, "Clouds")
	if not ok then
		return nil
	end
	clouds.Name = CLOUDS_NAME
	clouds.Cover = 0
	clouds.Density = 0
	clouds.Parent = terrain
	state.CloudsOwned = true
	state.Clouds = clouds
	return clouds
end

local function restoreClouds()
	local clouds = state.Clouds
	state.Clouds = nil
	if not clouds then
		return
	end
	if state.CloudsOwned then
		clouds:Destroy()
	elseif state.CloudsSaved then
		for key, value in state.CloudsSaved do
			pcall(function()
				(clouds :: any)[key] = value
			end)
		end
	end
	state.CloudsSaved = nil
	state.CloudsOwned = false
end

----------------------------------------------------------------------------------------------------
-- Post effects (the place's Bloom / SunRays; created only if the place has none)
----------------------------------------------------------------------------------------------------

local EFFECT_KEYS = {
	BloomEffect = { "Intensity", "Size", "Threshold" },
	SunRaysEffect = { "Intensity", "Spread" },
}

local function effect(className: string): Instance?
	for instance in state.Effects do
		if instance.Parent and instance.ClassName == className then
			return instance
		end
	end
	local found = Lighting:FindFirstChildOfClass(className :: any)
	if not found then
		local ok, made = pcall(Instance.new, className :: any)
		if not ok then
			return nil
		end
		made.Name = "Pantheon" .. className;
		(made :: any).Intensity = 0
		made.Parent = Lighting
		table.insert(state.OwnedEffects, made)
		found = made
	end
	if not state.Effects[found] then
		local saved = {}
		for _, key in EFFECT_KEYS[className] or {} do
			saved[key] = (found :: any)[key]
		end
		state.Effects[found] = saved
	end
	return found
end

local function restoreEffects()
	for instance, saved in state.Effects do
		if instance.Parent then
			for key, value in saved do
				pcall(function()
					(instance :: any)[key] = value
				end)
			end
		end
	end
	table.clear(state.Effects)
	for _, instance in state.OwnedEffects do
		instance:Destroy()
	end
	table.clear(state.OwnedEffects)
end

----------------------------------------------------------------------------------------------------
-- Grass length
----------------------------------------------------------------------------------------------------

local function setGrass(length: number?)
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain then
		return
	end
	pcall(function()
		if length then
			if state.GrassSaved == nil then
				state.GrassSaved = terrain.GrassLength
			end
			terrain.GrassLength = length
		elseif state.GrassSaved ~= nil then
			terrain.GrassLength = state.GrassSaved
			state.GrassSaved = nil
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Near the hero: motes, shimmer, god rays
----------------------------------------------------------------------------------------------------

local function newPart(name: string, size: Vector3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Size = size
	part.Parent = parent
	return part
end

local function ensureFolder(): Folder
	if state.Folder and state.Folder.Parent then
		return state.Folder
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	folder.Parent = workspace
	state.Folder = folder
	local holder = newPart("EnvAir", Vector3.new(90, 8, 90), folder)
	holder.Transparency = 1
	state.Holder = holder

	local motes = Instance.new("ParticleEmitter")
	motes.Name = "Motes"
	motes.Texture = TEX.Circle
	motes.Rate = 0
	motes.Lifetime = NumberRange.new(6, 10)
	motes.Speed = NumberRange.new(0.2, 0.7)
	motes.SpreadAngle = Vector2.new(180, 180)
	motes.Size = seq(0, 0, 0.2, 0.11, 0.8, 0.08, 1, 0)
	motes.Transparency = seq(0, 1, 0.25, 0.45, 0.75, 0.55, 1, 1)
	motes.LightEmission = 0.5
	motes.LightInfluence = 0.4
	motes.Brightness = 1.2
	motes.Drag = 0.6
	motes.Rotation = NumberRange.new(0, 360)
	motes.Parent = holder
	state.Motes = motes

	local shimmer = Instance.new("ParticleEmitter")
	shimmer.Name = "Shimmer"
	shimmer.Texture = TEX.Wisp
	shimmer.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	shimmer.FlipbookMode = Enum.ParticleFlipbookMode.Loop
	shimmer.Rate = 0
	shimmer.Lifetime = NumberRange.new(3, 4.5)
	shimmer.Speed = NumberRange.new(0.4, 1.2)
	shimmer.EmissionDirection = Enum.NormalId.Top
	shimmer.Acceleration = Vector3.new(0, 1.2, 0)
	shimmer.Size = seq(0, 5, 1, 9)
	shimmer.Transparency = seq(0, 1, 0.35, 0.93, 0.7, 0.94, 1, 1)
	shimmer.LightEmission = 0.3
	shimmer.LightInfluence = 0.5
	shimmer.Color = ColorSequence.new(rgb(255, 240, 214))
	shimmer.Rotation = NumberRange.new(0, 360)
	shimmer.Parent = holder
	state.Shimmer = shimmer
	return folder
end

-- A god-ray shaft: two attachments on Terrain (world positions) and three camera-facing beams of falling width and
-- rising opacity, which read as one soft-edged shaft. Each lives Life seconds: fades in, holds, fades out, then moves.
type Shaft = { Top: Attachment, Bottom: Attachment, Beams: { Beam }, Born: number, Life: number, Peak: number, Shown: number }

local SHAFT_LAYERS = { { Width = 1, Alpha = 0.35 }, { Width = 0.6, Alpha = 0.6 }, { Width = 0.28, Alpha = 1 } }

local function newShaft(): Shaft?
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	if not terrain then
		return nil
	end
	local top = Instance.new("Attachment")
	top.Name = "EnvShaftTop"
	top.Parent = terrain
	local bottom = Instance.new("Attachment")
	bottom.Name = "EnvShaftBottom"
	bottom.Parent = terrain
	local beams = {}
	for _ in SHAFT_LAYERS do
		local beam = Instance.new("Beam")
		beam.Attachment0 = top
		beam.Attachment1 = bottom
		beam.FaceCamera = true
		-- a beam needs a texture to draw, and segments for its transparency curve (1 segment samples only the ends)
		beam.Texture = TEX.Square
		beam.TextureMode = Enum.TextureMode.Stretch
		beam.TextureLength = 1
		beam.Segments = 10
		beam.LightEmission = 0.7
		beam.LightInfluence = 0
		beam.Transparency = NumberSequence.new(1)
		beam.Parent = top
		table.insert(beams, beam)
	end
	return { Top = top, Bottom = bottom, Beams = beams, Born = -1e9, Life = 1, Peak = 0, Shown = -1 }
end

local function destroyShaft(shaft: Shaft)
	shaft.Top:Destroy()
	shaft.Bottom:Destroy()
end

local rng = Random.new()

local function placeShaft(shaft: Shaft, focus: Vector3, ground: number, profile: any)
	local spec = profile.GodRays
	-- the sun's direction (pointing up toward it); a high sun still slants a little so the shaft has length on screen
	local sun = Lighting:GetSunDirection()
	if sun.Y < 0.15 then
		sun = Vector3.new(sun.X, 0.15, sun.Z)
	end
	local flat = Vector3.new(sun.X, 0, sun.Z)
	if flat.Magnitude < 0.25 then
		flat = Vector3.new(0.6, 0, 0.4)
	end
	sun = (flat.Unit * 0.45 + Vector3.new(0, 1, 0)).Unit
	local angle = rng:NextNumber(0, math.pi * 2)
	local distance = rng:NextNumber(14, 46)
	local foot = Vector3.new(focus.X + math.cos(angle) * distance, ground + 0.5, focus.Z + math.sin(angle) * distance)
	local length = rng:NextNumber(46, 64)
	shaft.Bottom.Position = foot
	shaft.Top.Position = foot + sun * length
	local width = (spec.Width or 8) * rng:NextNumber(0.75, 1.3)
	for i, beam in shaft.Beams do
		local layer = SHAFT_LAYERS[i]
		beam.Width0 = width * layer.Width * 1.3
		beam.Width1 = width * layer.Width
		beam.Color = ColorSequence.new(spec.Color)
	end
	shaft.Born = os.clock()
	shaft.Life = rng:NextNumber(9, 15)
	shaft.Shown = -1
end

local function shaftAlpha(shaft: Shaft, now: number): number
	local t = now - shaft.Born
	local fade = 2.5
	if t < 0 or t > shaft.Life then
		return 0
	end
	return math.min(t / fade, (shaft.Life - t) / fade, 1)
end

local function drawShaft(shaft: Shaft, strength: number)
	-- strength 0..1: the most opaque layer reaches ~28% at the shaft's middle (reviewed from the gameplay camera: a
	-- soft streak, never a wall)
	if math.abs(strength - shaft.Shown) < 0.02 then
		return
	end
	shaft.Shown = strength
	for i, beam in shaft.Beams do
		local peak = 0.11 * strength * SHAFT_LAYERS[i].Alpha
		if peak <= 0.002 then
			beam.Transparency = NumberSequence.new(1)
		else
			beam.Transparency = seq(0, 1, 0.25, 1 - peak * 0.7, 0.7, 1 - peak, 1, 1)
		end
	end
end

local function clearShafts()
	for _, shaft in state.Shafts do
		destroyShaft(shaft)
	end
	table.clear(state.Shafts)
end

----------------------------------------------------------------------------------------------------
-- Ground detail
----------------------------------------------------------------------------------------------------

local function cellKey(x: number, z: number): string
	return x .. ":" .. z
end

local function hashCell(zone: string, x: number, z: number): number
	local h = 7
	for i = 1, #zone do
		h = (h * 31 + string.byte(zone, i)) % 1000003
	end
	return (h * 92821 + x * 73856093 + z * 19349663) % 2147483647
end

local function shade(color: Color3, k: number): Color3
	return Color3.new(math.clamp(color.R * k, 0, 1), math.clamp(color.G * k, 0, 1), math.clamp(color.B * k, 0, 1))
end

local function detailPart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material
	if shape then
		part.Shape = shape
	end
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function materialColor(material: Enum.Material): Color3
	local terrain = workspace:FindFirstChildOfClass("Terrain")
	local ok, color = pcall(function()
		return (terrain :: Terrain):GetMaterialColor(material)
	end)
	return if ok and typeof(color) == "Color3" then color else rgb(140, 130, 110)
end

local GRASS_TINT = rgb(110, 130, 70)

local function spawnItem(parent: Instance, kind: string, at: Vector3, normal: Vector3, ground: Enum.Material, r: Random, profile: any)
	-- local +Y along the ground normal, a random turn about it
	local up = if normal.Y > 0.5 then normal.Unit else Vector3.yAxis
	local right = up:Cross(Vector3.zAxis).Unit
	local base = CFrame.fromMatrix(at, right, up) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), 0)
	if kind == "Pebble" then
		local tone = materialColor(ground)
		for _ = 1, r:NextInteger(1, 2) do
			local s = r:NextNumber(0.3, 0.7)
			local offset = Vector3.new(r:NextNumber(-1.2, 1.2), 0, r:NextNumber(-1.2, 1.2))
			-- close to the ground's own colour, a little darker: stones, not litter
			local color = shade(tone, r:NextNumber(0.78, 0.95))
			-- squashed balls half sunk in the ground read as smooth stones (boxes read as crates/litter from above)
			detailPart(parent, "Pebble", Vector3.new(s * r:NextNumber(1, 1.4), s * 0.5, s), base * CFrame.new(offset) * CFrame.Angles(0, r:NextNumber(0, 6.28), 0), color, Enum.Material.Slate, Enum.PartType.Ball)
		end
	elseif kind == "Leaf" then
		-- litter: flat chips in the ground's own (slot) colour, some brighter and redder
		local tone = materialColor(ground)
		for _ = 1, r:NextInteger(3, 6) do
			local s = r:NextNumber(0.28, 0.45)
			local offset = Vector3.new(r:NextNumber(-1.6, 1.6), 0.04, r:NextNumber(-1.6, 1.6))
			local color = shade(tone:Lerp(rgb(160, 66, 36), r:NextNumber(0, 0.45)):Lerp(rgb(176, 124, 56), r:NextNumber(0, 0.25)), r:NextNumber(0.85, 1))
			detailPart(parent, "Leaf", Vector3.new(s, 0.05, s * 0.7), base * CFrame.new(offset) * CFrame.Angles(r:NextNumber(-0.2, 0.2), r:NextNumber(0, 6.28), r:NextNumber(-0.2, 0.2)), color, Enum.Material.SmoothPlastic)
		end
	elseif kind == "Shard" then
		-- angular chips (cinder, obsidian, flint): small wedges, darker than the ground
		local tone = materialColor(ground)
		for _ = 1, r:NextInteger(1, 3) do
			local s = r:NextNumber(0.3, 0.65)
			local offset = Vector3.new(r:NextNumber(-1.3, 1.3), s * 0.2, r:NextNumber(-1.3, 1.3))
			detailPart(parent, "Shard", Vector3.new(s * 0.7, s * 0.6, s * 1.2), base * CFrame.new(offset) * CFrame.Angles(r:NextNumber(-0.4, 0.4), r:NextNumber(0, 6.28), 0), shade(tone, r:NextNumber(0.55, 0.8)), Enum.Material.Slate, Enum.PartType.Wedge)
		end
	elseif kind == "Twig" then
		local color = rgb(104, 78, 56)
		for _ = 1, r:NextInteger(1, 2) do
			local length = r:NextNumber(1, 2.2)
			local offset = Vector3.new(r:NextNumber(-1.2, 1.2), 0.06, r:NextNumber(-1.2, 1.2))
			detailPart(parent, "Twig", Vector3.new(0.12, 0.1, length), base * CFrame.new(offset) * CFrame.Angles(0, r:NextNumber(0, 6.28), 0), shade(color, r:NextNumber(0.8, 1.1)), Enum.Material.Wood)
		end
	elseif kind == "Tuft" or kind == "DryTuft" then
		local color = if kind == "Tuft" then materialColor(Enum.Material.Grass):Lerp(GRASS_TINT, 0.3) else rgb(196, 170, 112)
		local blades = r:NextInteger(4, 7)
		for i = 1, blades do
			local length = r:NextNumber(0.9, 1.8)
			local tilt = r:NextNumber(0.15, 0.55)
			local yaw = (i / blades) * math.pi * 2 + r:NextNumber(-0.3, 0.3)
			local blade = base * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0, -0.12) * CFrame.Angles(-tilt, 0, 0) * CFrame.new(0, length / 2, 0)
			detailPart(parent, "Blade", Vector3.new(0.16, length, 0.05), blade, shade(color, r:NextNumber(0.8, 1.15)), Enum.Material.SmoothPlastic)
		end
	elseif kind == "Flower" then
		local palette = profile.Flowers or DEFAULT_PROFILE.Flowers
		local stemColor = materialColor(Enum.Material.Grass):Lerp(GRASS_TINT, 0.4)
		local headColor = palette[r:NextInteger(1, #palette)]
		for _ = 1, r:NextInteger(2, 4) do
			-- tall enough to stand over the terrain grass seen from the high camera
			local offset = Vector3.new(r:NextNumber(-1.3, 1.3), 0, r:NextNumber(-1.3, 1.3))
			local height = r:NextNumber(1.5, 2.4)
			local stem = base * CFrame.new(offset) * CFrame.Angles(r:NextNumber(-0.2, 0.2), 0, r:NextNumber(-0.2, 0.2))
			detailPart(parent, "Stem", Vector3.new(0.12, height, 0.12), stem * CFrame.new(0, height / 2, 0), stemColor, Enum.Material.SmoothPlastic)
			local head = r:NextNumber(0.6, 0.9)
			detailPart(parent, "Bloom", Vector3.new(head, head * 0.6, head), stem * CFrame.new(0, height, 0), shade(headColor, r:NextNumber(0.9, 1.08)), Enum.Material.SmoothPlastic, Enum.PartType.Ball)
		end
	end
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = false

-- Environment overhaul (2026-12-25): ground-cover patches from Shared/Online/FloraBiomes (Cover lists by ground
-- group): the Flora pack's grass / flower / fern / pebble meshes (ReplicatedStorage.VfxMeshes.Flora.<Id>, one
-- MeshPart each, a 6-9 stud patch) or, before the pack is imported, a small cluster of the stand-in kinds above. Patchy
-- on purpose: a low-frequency noise makes meadows and bare stretches instead of an even carpet.
local COVER_SCALE = 1.6 -- FloraBiomes' Cover densities are per 10,000 square studs at Foliage 1
local floraBiomes: any = nil
local function biomes(): any
	if floraBiomes == nil then
		floraBiomes = false
		local shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared")
		local m = shared and shared:FindFirstChild("Online") and shared.Online:FindFirstChild("FloraBiomes")
		if m and m:IsA("ModuleScript") then
			local ok, data = pcall(require, m)
			if ok and type(data) == "table" then
				floraBiomes = data
			end
		end
	end
	return floraBiomes or nil
end

local function coverTemplate(id: string): BasePart?
	local vfx = game:GetService("ReplicatedStorage"):FindFirstChild("VfxMeshes")
	local folder = vfx and vfx:FindFirstChild("Flora")
	local t = folder and folder:FindFirstChild(id)
	return if t and t:IsA("BasePart") then t else nil
end

local function buildCover(model: Model, zone: string, cx: number, cz: number, ground: number, density: number)
	local fb = biomes()
	local spec = fb and fb.Zones[zone]
	if not spec then
		return
	end
	local r = Random.new(hashCell(zone, cx, cz) + 7919)
	-- at most this many patches per cell (enough for the lushest group); each draws the same numbers whatever the
	-- density or ground, so a cell rebuilds identically
	for _ = 1, 4 do
		local x = (cx + r:NextNumber()) * CELL
		local z = (cz + r:NextNumber()) * CELL
		local roll, pick, scaleRoll, yaw = r:NextNumber(), r:NextNumber(), r:NextNumber(), r:NextNumber() * math.pi * 2
		local patchy = math.clamp((math.noise(x / 70, z / 70, 3.7) + 0.2) * 2.2, 0, 2.2)
		if patchy > 0 then
			local hit = workspace:Raycast(Vector3.new(x, ground + 30, z), Vector3.new(0, -60, 0), rayParams)
			if hit and hit.Instance:IsA("Terrain") and hit.Material ~= Enum.Material.Water and hit.Normal.Y > 0.8 and math.abs(hit.Position.Y - ground) < 6 then
				local groupName = spec.Ground[hit.Material.Name]
				local group = groupName and spec.Groups[groupName]
				local cover = group and group.Cover
				local d = group and group.Density.Cover or 0
				if cover and roll < d * (CELL * CELL / 10000) * COVER_SCALE * patchy * density / 4 then
					local id = fb.Pick(cover, pick)
					local template = id and coverTemplate(id)
					if template then
						local s = 0.75 + scaleRoll * 0.55
						local clone = template:Clone()
						clone.Size = template.Size * s
						clone.CFrame = CFrame.new(hit.Position) * CFrame.Angles(0, yaw, 0) * CFrame.new(0, template.Size.Y * s / 2 - 0.1, 0)
						clone.Anchored = true
						clone.CanCollide = false
						clone.CanQuery = false
						clone.CanTouch = false
						clone.CastShadow = false
						clone.Color = fb.TintFor(zone, id)
						clone.Parent = model
					elseif id then
						-- stand-in: a cluster of the old detail kinds, spread like a patch
						local kind = fb.Fallback[id] or "Tuft"
						local pr = Random.new(math.floor(x * 7 + z * 13))
						for _ = 1, pr:NextInteger(3, 5) do
							local o = Vector3.new(pr:NextNumber(-3, 3), 0, pr:NextNumber(-3, 3))
							spawnItem(model, kind, hit.Position + o, hit.Normal, hit.Material, Random.new(pr:NextInteger(1, 2 ^ 30)), state.Profile or DEFAULT_PROFILE)
						end
					end
				end
			end
		end
	end
end

local function buildCell(zone: string, cx: number, cz: number, ground: number, profile: any, density: number): Model?
	local rules = SCATTER_RULES[profile.Scatter or "Meadow"] or SCATTER_RULES.Meadow
	local r = Random.new(hashCell(zone, cx, cz))
	local samples = math.floor(SAMPLES_PER_CELL * density + r:NextNumber())
	local model = Instance.new("Model")
	model.Name = "Cell"
	local excluded: { Instance } = { state.Folder :: Instance }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(excluded, other.Character)
		end
	end
	rayParams.FilterDescendantsInstances = excluded
	-- every sample draws the same random numbers whatever the density, so a cell looks the same each time it builds
	for i = 1, SAMPLES_PER_CELL do
		local x = (cx + r:NextNumber()) * CELL
		local z = (cz + r:NextNumber()) * CELL
		local pick = r:NextNumber()
		local seed = r:NextInteger(1, 2 ^ 30)
		if i <= samples then
			local hit = workspace:Raycast(Vector3.new(x, ground + 30, z), Vector3.new(0, -60, 0), rayParams)
			-- terrain only (a part above the ground, a floor, a wall or a prop, leaves the spot bare); flat-ish ground
			-- near the walkable floor
			if hit and hit.Instance:IsA("Terrain") and hit.Material ~= Enum.Material.Water and hit.Normal.Y > 0.75 and math.abs(hit.Position.Y - ground) < 6 then
				local slot = slotOf(zone, hit.Material.Name)
				local weights = if slot then (SLOT_SCATTER[zone] or {})[slot] else rules[hit.Material.Name]
				if weights then
					local total = 0
					for _, w in weights do
						total += w
					end
					local roll = pick * total
					local kind = "None"
					for name, w in weights do
						roll -= w
						if roll <= 0 then
							kind = name
							break
						end
					end
					if kind ~= "None" then
						spawnItem(model, kind, hit.Position, hit.Normal, hit.Material, Random.new(seed), profile)
					end
				end
			end
		end
	end
	buildCover(model, zone, cx, cz, ground, density)
	if #model:GetChildren() == 0 then
		model:Destroy()
		return nil
	end
	return model
end

local function clearCells()
	for _, cell in state.Cells do
		if cell.Model then
			cell.Model:Destroy()
		end
	end
	table.clear(state.Cells)
	table.clear(state.Queue)
end

local zoneOrigin: { [string]: Vector3 } = {}
local mapKitModule: any = nil
local function groundHeight(zone: string, focus: Vector3): number
	if mapKitModule == nil then
		mapKitModule = lazyModule(script.Parent, "MapKit") or false
	end
	local mapKit = mapKitModule or nil
	if mapKit and type(mapKit.ZoneData) == "function" and type(mapKit.Origin) == "function" then
		local ok, data = pcall(mapKit.ZoneData, zone)
		if ok and type(data) == "table" and type(data.FloorY) == "number" then
			local origin = zoneOrigin[zone]
			if not origin then
				local okO, o = pcall(mapKit.Origin, zone)
				origin = if okO and typeof(o) == "Vector3" then o else Vector3.zero
				zoneOrigin[zone] = origin
			end
			return origin.Y + data.FloorY
		end
	end
	return focus.Y - 3
end

-- Queue the cells round the focus that aren't built; drop the ones that drifted out of range.
local function planCells(focus: Vector3)
	local fx, fz = focus.X / CELL, focus.Z / CELL
	for key, cell in state.Cells do
		local dx, dz = (cell.X + 0.5) * CELL - focus.X, (cell.Z + 0.5) * CELL - focus.Z
		if dx * dx + dz * dz > SCATTER_KEEP * SCATTER_KEEP then
			if cell.Model then
				cell.Model:Destroy()
			end
			state.Cells[key] = nil
		end
	end
	table.clear(state.Queue)
	local reach = math.ceil(SCATTER_RADIUS / CELL)
	local cx0, cz0 = math.floor(fx), math.floor(fz)
	for cx = cx0 - reach, cx0 + reach do
		for cz = cz0 - reach, cz0 + reach do
			local dx, dz = (cx + 0.5) * CELL - focus.X, (cz + 0.5) * CELL - focus.Z
			local d2 = dx * dx + dz * dz
			if d2 <= SCATTER_RADIUS * SCATTER_RADIUS and not state.Cells[cellKey(cx, cz)] then
				table.insert(state.Queue, { X = cx, Z = cz, D = d2 } :: any)
			end
		end
	end
	-- nearest first
	table.sort(state.Queue, function(a: any, b: any)
		return a.D < b.D
	end)
end

local lastPlan = Vector3.new(1e9, 0, 1e9)

local function stepScatter(zone: string, focus: Vector3, profile: any)
	if gfx.Foliage <= 0 then
		if next(state.Cells) then
			clearCells()
		end
		return
	end
	if zone ~= state.ScatterZone or gfx.Foliage ~= state.ScatterFoliage then
		clearCells()
		state.ScatterZone = zone
		state.ScatterFoliage = gfx.Foliage
		lastPlan = Vector3.new(1e9, 0, 1e9)
	end
	if (Vector3.new(focus.X, 0, focus.Z) - Vector3.new(lastPlan.X, 0, lastPlan.Z)).Magnitude > CELL * 0.5 then
		lastPlan = focus
		planCells(focus)
	end
	if #state.Queue == 0 or not state.Folder then
		return
	end
	local ground = groundHeight(zone, focus)
	for _ = 1, CELLS_PER_STEP do
		local nextCell = table.remove(state.Queue, 1)
		if not nextCell then
			break
		end
		local key = cellKey(nextCell.X, nextCell.Z)
		if not state.Cells[key] then
			local model = buildCell(zone, nextCell.X, nextCell.Z, ground, profile, gfx.Foliage)
			if model then
				-- polish step 5: tagged like the server's set dressing, so DecorDetail hides it with the rest on a low
				-- Foliage setting
				CollectionService:AddTag(model, "DecorDetail")
				model.Parent = state.Folder
			end
			state.Cells[key] = { Model = model :: any, X = nextCell.X, Z = nextCell.Z }
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Near-hero update (every frame, cheap)
----------------------------------------------------------------------------------------------------

local function zoneId(): string?
	local zone = player:GetAttribute("OnlineZone")
	return if typeof(zone) == "string" and zone ~= "" then zone else nil
end

local function nearActive(): boolean
	local w = weather()
	if not w then
		return false
	end
	local ok, active = pcall(w.Active)
	return ok and active == true
end

local function teardownNear()
	clearShafts()
	clearCells()
	state.ScatterZone = nil
	if state.Folder then
		state.Folder:Destroy()
	end
	state.Folder = nil
	state.Holder = nil
	state.Motes = nil
	state.Shimmer = nil
	state.Near = false
end

local function frame()
	if not state.Near or not state.Profile then
		return
	end
	local w = weather()
	local focus = w and w.Focus()
	local zone = zoneId()
	if not focus or not zone then
		return
	end
	local profile = state.Profile
	local ground = groundHeight(zone, focus)
	if state.Holder then
		state.Holder.CFrame = CFrame.new(focus.X, ground + 4, focus.Z)
	end

	-- god rays
	local spec = profile.GodRays
	local wantShafts = 0
	local strength = 0
	if spec and gfx.PostFX then
		local light = if spec.AnyTime then 1 else state.Sun
		strength = (spec.Strength or 1) * light * (1 - state.ShaftCut)
		if strength > 0.05 then
			wantShafts = spec.Count or 3
		end
	end
	while #state.Shafts > wantShafts do
		destroyShaft(table.remove(state.Shafts) :: Shaft)
	end
	while #state.Shafts < wantShafts do
		local shaft = newShaft()
		if not shaft then
			break
		end
		table.insert(state.Shafts, shaft)
		placeShaft(shaft, focus, ground, profile)
		-- stagger the first ones so they don't all fade together
		shaft.Born = os.clock() - rng:NextNumber(0, shaft.Life * 0.8)
	end
	local now = os.clock()
	for _, shaft in state.Shafts do
		local foot = shaft.Bottom.Position
		local far = (Vector3.new(foot.X - focus.X, 0, foot.Z - focus.Z)).Magnitude > 70
		if now - shaft.Born > shaft.Life or far then
			placeShaft(shaft, focus, ground, profile)
		end
		drawShaft(shaft, strength * shaftAlpha(shaft, now))
	end

	-- scatter
	stepScatter(zone, focus, profile)
end

----------------------------------------------------------------------------------------------------
-- Tick: profile, sky, clouds, post, emitters
----------------------------------------------------------------------------------------------------

local function deactivate()
	stopTweens()
	restoreSky()
	restoreClouds()
	restoreEffects()
	setGrass(nil)
	teardownNear()
	state.PresetId = nil
	state.Owner = nil
	state.Profile = nil
end

local function tick()
	if dirtyGraphics then
		readGraphics()
	end
	local dl = lighting()
	local id, owner = nil, nil
	if dl and type(dl.Current) == "function" then
		id, owner = dl.Current()
	end
	local open = (owner == "world" or owner == "menu") and id ~= nil and (PROFILES[id] ~= nil or owner == "world")
	if not open then
		if state.PresetId then
			deactivate()
		end
		return
	end
	local profile = PROFILES[id :: string] or DEFAULT_PROFILE
	if id ~= state.PresetId or owner ~= state.Owner then
		state.PresetId = id
		state.Owner = owner
		state.Profile = profile
		showSky(profile)
		setGrass(profile.GrassLength)
	end

	stopTweens()
	local weights = phaseWeights()
	state.Sun = sunLevel(weights)

	-- weather
	local current, intensity = "Clear", 0
	local w = weather()
	if w and owner == "world" then
		local ok, s, i = pcall(w.State, zoneId())
		if ok and type(s) == "string" then
			current, intensity = s, tonumber(i) or 0
		end
	end
	local storm = WEATHER_CLOUDS[current]
	state.ShaftCut = if storm then (storm.ShaftCut or 0) * intensity else 0
	state.MoteCut = if storm then (storm.MoteCut or 0) * intensity else 0

	-- clouds (off on Low)
	if gfx.Low then
		restoreClouds()
	else
		local clouds = cloudsInstance()
		if clouds then
			local goal = blend(profile.Clouds, weights)
			if storm then
				for key, value in storm do
					if goal[key] ~= nil then
						goal[key] = lerpValue(goal[key], value, intensity)
					end
				end
			end
			if not state.CloudsOwned then
				clouds.Enabled = true
			end
			ease(clouds, goal)
		end
	end

	-- post effects (Enabled is GraphicsSettings'; only the look is tuned here)
	local bloom = effect("BloomEffect")
	if bloom then
		ease(bloom, blend(profile.Bloom, weights))
	end
	local rays = effect("SunRaysEffect")
	if rays then
		local goal = blend(profile.SunRays, weights)
		if goal.Intensity then
			goal.Intensity *= (1 - state.ShaftCut)
		end
		ease(rays, goal)
	end

	-- near the hero: the open world only (not the menu's flyover, not an Online dungeon run)
	local near = owner == "world" and nearActive()
	if near and not state.Near then
		ensureFolder()
		state.Near = true
	elseif not near and state.Near then
		teardownNear()
	end
	if state.Near then
		local motes = state.Motes
		if motes then
			local spec = profile.Motes
			local rate = 0
			if spec and gfx.PostFX then
				rate = spec.Rate * state.Sun * (1 - state.MoteCut)
				motes.Color = ColorSequence.new(spec.Color)
			end
			motes.Rate = rate
			local wind = if w then w.Wind() else Vector3.zero
			motes.Acceleration = wind * 0.6 + Vector3.new(0, 0.05, 0)
		end
		local shimmer = state.Shimmer
		if shimmer then
			local spec = profile.Shimmer
			-- Weather's own Heat shimmer takes over while that state is up
			local heat = if current == "Heat" then intensity else 0
			shimmer.Rate = if spec and gfx.PostFX then spec.Rate * state.Sun * state.Sun * (1 - state.MoteCut) * (1 - heat) else 0
		end
	end
end

----------------------------------------------------------------------------------------------------

local started = false

function Environment.Start()
	if started then
		return
	end
	started = true
	readGraphics()
	RunService.RenderStepped:Connect(function()
		if state.Near then
			local ok, err = pcall(frame)
			if not ok then
				warn("[Environment] frame:", err)
			end
		end
	end)
	task.spawn(function()
		while true do
			local ok, err = pcall(tick)
			if not ok then
				warn("[Environment] tick:", err)
			end
			task.wait(TICK)
		end
	end)
end

return Environment
