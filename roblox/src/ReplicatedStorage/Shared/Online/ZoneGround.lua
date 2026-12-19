--!strict
-- Pantheon Online ground identity (visual polish step 3, "terrain and ground"): the rules the server's ground painter
-- (ServerScriptService/Services/Online/TerrainPainter) uses to repaint a zone's walkable floor and raised terrain
-- after WorldService has laid the zone's fill list, plus the extra terrain colours those rules need. Pure data,
-- shared: WorldService and the client (Controllers/Trials/DungeonLighting, owner "world") merge Colors into the
-- zone module's MaterialColors.
--
-- Why default materials and not custom terrain material slots (Terrain:SetMaterialSlot, the documented way to give
-- an area its own shade): in this place, a slot set on the server crashed Studio's play client outright (twice,
-- 2026-12-18; once with only a SetMaterialSlot call and no painting). Until that is safe (try again after turning on
-- Workspace "Expanded Terrain" in the place, which needs a place restart), every zone paints with the default
-- materials it doesn't otherwise use as its own "slots": the client tints all default materials per zone anyway, so
-- a zone's spare Asphalt, Concrete or Snow can be its moss earth, packed snow or ash. Each entry of Slots names the
-- stand-in material and the colour it takes in that zone.
--
-- Per zone:
--   Slots     { [slot name] = { Material = default material name, Color } }; the material must not be one the zone's
--             fills use for something else
--   Fill      { [fill material name] = default material name }: fill names that are not terrain materials (Marble
--             fills come out as Grass) are laid as this material instead
--   Remap     { [material name] = slot or material name }: every painted voxel of that material becomes the other
--   Crisp     { [name] = true }: built paving; never noise-warped, and it gets the Edge band
--   Warp      { Amp, Scale } studs: soft materials take their neighbour's material through a noise offset of up to
--             Amp studs, so circles, strips and blobs get broken, organic edges (no concentric rings)
--   Edge      { Slot, Width (voxels, 1-2), Into = { [name] = true }? }: a worn band on the soft ground beside crisp
--             paving, noise-jittered a voxel wider in places (a kerb / shoulder instead of paving fading into sand)
--   Vary      { [name] = { { Slot, Scale (studs), Above? (noise > Above), Ridge? (|noise| < Ridge: thin veins and
--             cracks), Seed } } }: variation patches so big areas are never one flat colour
--   Steep     { Slot, Ratio (height drop in voxels per voxel), Keep = { [name] = true }? }: raised terrain this steep
--             turns to Slot on every exposed voxel (rock on cliff faces and island rims)
--   Smooth    true: the floor's top voxel beside a drop (rivers, canals, pits, island rims) gets a bevelled
--             occupancy, which rounds the 4-stud stair steps of rotated fills
--   Below     voxels under the floor the painter reaches (default 3; Olympus's island undersides need more)
--   Above     voxels over the floor it reaches (default 24)
-- A name in these rules is a slot name (resolved to its Material) or a default material name.

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local ZONES: { [string]: any } = {
	-- cracked sun-baked clay, wind-shadowed sand, packed sand roads with worn shoulders, sandstone cliff faces
	Outskirts = {
		Slots = {
			DuneShade = { Material = "Snow", Color = rgb(200, 158, 110) },
			CrackedClay = { Material = "Basalt", Color = rgb(214, 172, 128) }, -- Basalt renders darker than its tint
			Shoulder = { Material = "Concrete", Color = rgb(172, 132, 94) },
			CliffFace = { Material = "Slate", Color = rgb(160, 110, 80) },
		},
		Crisp = { Pavement = true, Cobblestone = true, Sandstone = true },
		Warp = { Amp = 12, Scale = 70 },
		Edge = { Slot = "Shoulder", Width = 1, Into = { Sand = true, DuneShade = true } }, -- roads through the sand only
		Vary = {
			Sand = {
				{ Slot = "DuneShade", Scale = 150, Above = 0.18, Seed = 11 },
				{ Slot = "CrackedClay", Scale = 90, Above = 0.42, Seed = 12 },
			},
			Ground = { { Slot = "CrackedClay", Scale = 60, Above = 0.15, Seed = 13 } },
			-- the town square and the roads: worn, packed patches and drifted sand on the paving
			Sandstone = {
				{ Slot = "Shoulder", Scale = 45, Above = 0.34, Seed = 14 },
				{ Slot = "DuneShade", Scale = 80, Above = 0.4, Seed = 15 },
			},
		},
		Steep = { Slot = "CliffFace", Ratio = 1.15, Keep = { Rock = true, Sand = true } },
		Smooth = true,
	},
	-- mossy dark earth and leafy grass (kept), rust leaf litter under the maples, lighter worn trail edges
	Yomi = {
		Slots = {
			MossEarth = { Material = "Asphalt", Color = rgb(80, 84, 56) },
			LeafLitter = { Material = "Snow", Color = rgb(126, 92, 58) },
			TrailEdge = { Material = "Concrete", Color = rgb(120, 104, 82) },
		},
		Crisp = { Cobblestone = true, Pavement = true, Slate = true },
		Warp = { Amp = 12, Scale = 60 },
		Edge = { Slot = "TrailEdge", Width = 1 },
		Vary = {
			Grass = {
				{ Slot = "MossEarth", Scale = 110, Above = 0.3, Seed = 21 },
				{ Slot = "LeafLitter", Scale = 70, Above = 0.4, Seed = 22 },
			},
			LeafyGrass = { { Slot = "LeafLitter", Scale = 70, Above = 0.32, Seed = 22 } },
			Ground = { { Slot = "MossEarth", Scale = 50, Above = 0.15, Seed = 23 } },
		},
		Steep = { Slot = "Rock", Ratio = 1.15, Keep = { LeafyGrass = true, Basalt = true, Slate = true } },
		Smooth = true,
	},
	-- ashen pale grass, grey soil, pale stone roads with grey shoulders, cold slate faces
	Asphodel = {
		Slots = {
			Ash = { Material = "Snow", Color = rgb(166, 168, 156) },
			GreySoil = { Material = "Asphalt", Color = rgb(116, 114, 108) },
		},
		Crisp = { Pavement = true, Limestone = true, Concrete = true },
		Warp = { Amp = 12, Scale = 70 },
		Edge = { Slot = "GreySoil", Width = 1 },
		Vary = {
			Grass = {
				{ Slot = "Ash", Scale = 120, Above = 0.2, Seed = 31 },
				{ Slot = "GreySoil", Scale = 70, Above = 0.42, Seed = 32 },
			},
			Ground = { { Slot = "GreySoil", Scale = 50, Above = 0.0, Seed = 33 } },
			-- the town square: worn grey flags with drifts of ash
			Pavement = {
				{ Slot = "GreySoil", Scale = 50, Above = 0.36, Seed = 34 },
				{ Slot = "Ash", Scale = 90, Above = 0.4, Seed = 35 },
			},
		},
		Steep = { Slot = "Slate", Ratio = 1.15, Keep = { Basalt = true, Limestone = true } },
		Smooth = true,
	},
	-- marble flagstone with cobbled kerbs, alpine meadow (two greens), warm rock rims under the islands
	Olympus = {
		Slots = {
			Kerb = { Material = "Cobblestone", Color = rgb(170, 162, 146) },
			Hollow = { Material = "Asphalt", Color = rgb(96, 118, 74) },
		},
		Crisp = { Pavement = true, Limestone = true, Salt = true },
		Warp = { Amp = 10, Scale = 60 },
		Edge = { Slot = "Kerb", Width = 1 },
		Vary = {
			Grass = {
				{ Slot = "LeafyGrass", Scale = 110, Above = 0.16, Seed = 41 },
				{ Slot = "Hollow", Scale = 60, Above = 0.42, Seed = 42 },
			},
			Ground = { { Slot = "Grass", Scale = 60, Above = 0.3, Seed = 43 } },
		},
		Steep = { Slot = "Rock", Ratio = 1.0, Keep = { CrackedLava = true, Basalt = true } },
		Smooth = true,
		Below = 30,
	},
	-- snow with blue drift shadows, packed snow roads and town ground, a frozen-earth street (was the plastic
	-- WoodPlanks road), blue-grey shingle on the fjord banks (were dark slate stains), dark rock faces
	Frostveil = {
		Slots = {
			SnowShade = { Material = "Sand", Color = rgb(178, 192, 214) },
			PackedSnow = { Material = "Concrete", Color = rgb(166, 172, 184) },
			FrozenStreet = { Material = "Asphalt", Color = rgb(98, 92, 90) },
			Shingle = { Material = "Limestone", Color = rgb(128, 136, 150) },
			DarkRock = { Material = "Basalt", Color = rgb(70, 76, 88) },
		},
		Remap = { Ground = "PackedSnow", WoodPlanks = "FrozenStreet", Slate = "Shingle" },
		Crisp = { Cobblestone = true, Pavement = true, FrozenStreet = true, Glacier = true, Ice = true },
		Warp = { Amp = 14, Scale = 70 },
		Edge = { Slot = "SnowShade", Width = 1 },
		Vary = {
			Snow = { { Slot = "SnowShade", Scale = 130, Above = 0.2, Seed = 51 } },
			PackedSnow = { { Slot = "SnowShade", Scale = 50, Above = 0.34, Seed = 52 } },
			Grass = { { Slot = "SnowShade", Scale = 60, Above = 0.25, Seed = 53 } },
		},
		Steep = { Slot = "DarkRock", Ratio = 1.1, Keep = { Glacier = true, Ice = true } },
		Smooth = true,
	},
	-- sun-bleached limestone paving with gravel kerbs, dry Mediterranean scrub and red earth on the plains
	Labyrinth = {
		Slots = {
			TerraRossa = { Material = "Concrete", Color = rgb(148, 112, 90) },
			Kerb = { Material = "Asphalt", Color = rgb(158, 142, 116) },
		},
		Crisp = { Pavement = true, Cobblestone = true, Limestone = true },
		Warp = { Amp = 12, Scale = 70 },
		Edge = { Slot = "Kerb", Width = 1 },
		Vary = {
			Ground = {
				{ Slot = "Grass", Scale = 90, Above = 0.1, Seed = 61 },
				{ Slot = "TerraRossa", Scale = 120, Above = 0.28, Seed = 62 },
			},
			Sand = { { Slot = "Grass", Scale = 60, Above = 0.42, Seed = 63 } },
			-- the town square and the limestone roads: worn darker kerb-stone patches and red earth blown in
			Pavement = {
				{ Slot = "Kerb", Scale = 50, Above = 0.3, Seed = 64 },
				{ Slot = "TerraRossa", Scale = 90, Above = 0.44, Seed = 65 },
			},
			Limestone = {
				{ Slot = "Kerb", Scale = 50, Above = 0.34, Seed = 66 },
				{ Slot = "TerraRossa", Scale = 90, Above = 0.46, Seed = 67 },
			},
		},
		Steep = { Slot = "Rock", Ratio = 1.15, Keep = { Grass = true, Limestone = true } },
		Smooth = true,
	},
	-- cracked basalt with thin ember veins, grey ash drifts, cinder shoulders (darker and less orange than before)
	Gehenna = {
		Slots = {
			Ash = { Material = "Concrete", Color = rgb(104, 98, 96) },
			Cinder = { Material = "Asphalt", Color = rgb(66, 58, 56) },
		},
		Crisp = { Pavement = true, Cobblestone = true, Slate = true },
		Warp = { Amp = 12, Scale = 70 },
		Edge = { Slot = "Cinder", Width = 1 },
		Vary = {
			Ground = {
				{ Slot = "Ash", Scale = 110, Above = 0.22, Seed = 71 },
				{ Slot = "Basalt", Scale = 70, Above = 0.26, Seed = 72 },
				{ Slot = "CrackedLava", Scale = 46, Ridge = 0.03, Seed = 73 },
			},
			Basalt = {
				{ Slot = "CrackedLava", Scale = 40, Ridge = 0.035, Seed = 74 },
				{ Slot = "Ash", Scale = 90, Above = 0.36, Seed = 75 },
			},
			Mud = { { Slot = "Ash", Scale = 40, Above = 0.2, Seed = 76 } },
			-- the town and road paving: soot and cinder wear
			Pavement = {
				{ Slot = "Cinder", Scale = 50, Above = 0.3, Seed = 77 },
				{ Slot = "Ash", Scale = 80, Above = 0.4, Seed = 78 },
			},
		},
		Steep = { Slot = "Basalt", Ratio = 1.15, Keep = { CrackedLava = true, Sandstone = true } },
		Smooth = true,
	},
	-- obsidian and violet-black stone that still reads: neutral dark paving, polished onyx (the Marble fills, which
	-- were rendering as grass), a slate kerb, glassy obsidian patches
	Pandemonium = {
		Slots = {
			Onyx = { Material = "Limestone", Color = rgb(134, 124, 138) },
			Obsidian = { Material = "Asphalt", Color = rgb(48, 44, 56) },
			Kerb = { Material = "Concrete", Color = rgb(78, 72, 84) },
		},
		Fill = { Marble = "Limestone" },
		Crisp = { Pavement = true, Cobblestone = true, Onyx = true },
		Warp = { Amp = 12, Scale = 70 },
		Edge = { Slot = "Kerb", Width = 1 },
		Vary = {
			Slate = {
				{ Slot = "Obsidian", Scale = 100, Above = 0.24, Seed = 81 },
				{ Slot = "Kerb", Scale = 60, Above = 0.42, Seed = 82 },
			},
			Basalt = { { Slot = "Kerb", Scale = 70, Above = 0.3, Seed = 83 } },
			Ground = { { Slot = "Obsidian", Scale = 60, Above = 0.2, Seed = 84 } },
			-- the town and avenue paving: worn black flags and soot
			Pavement = {
				{ Slot = "Obsidian", Scale = 60, Above = 0.32, Seed = 85 },
				{ Slot = "Kerb", Scale = 40, Above = 0.42, Seed = 86 },
			},
		},
		Steep = { Slot = "Basalt", Ratio = 1.15, Keep = { CrackedLava = true } },
		Smooth = true,
	},
	-- the split field: a gold meadow on the Concord side, violet blight with glowing veins on the Pact side, white
	-- marble (the Marble fills, which were rendering as grass) round the camps and the Titan's Grave
	Sundered = {
		Slots = {
			WhiteMarble = { Material = "Concrete", Color = rgb(206, 196, 178) },
			GoldMeadow = { Material = "Grass", Color = rgb(176, 158, 82) },
			Blight = { Material = "Asphalt", Color = rgb(86, 68, 98) },
			RidgeEdge = { Material = "Sandstone", Color = rgb(116, 104, 102) },
		},
		Fill = { Marble = "Concrete" },
		Crisp = { Pavement = true, Cobblestone = true, WhiteMarble = true, Slate = true },
		Warp = { Amp = 16, Scale = 80 },
		Edge = { Slot = "RidgeEdge", Width = 1 },
		Vary = {
			LeafyGrass = {
				{ Slot = "GoldMeadow", Scale = 120, Above = 0.05, Seed = 91 },
				{ Slot = "Blight", Scale = 70, Above = 0.48, Seed = 92 },
			},
			Ground = {
				{ Slot = "Blight", Scale = 110, Above = -0.05, Seed = 93 },
				{ Slot = "CrackedLava", Scale = 50, Ridge = 0.03, Seed = 94 },
			},
			Basalt = { { Slot = "CrackedLava", Scale = 44, Ridge = 0.035, Seed = 95 } },
		},
		Steep = { Slot = "Basalt", Ratio = 1.15, Keep = { Limestone = true, Basalt = true } },
		Smooth = true,
	},
}

local ZoneGround = {}

ZoneGround.Zones = ZONES

-- The zone's ground rules (or nil: the painter leaves that zone's fills as they are).
function ZoneGround.Get(zoneId: string): any?
	return ZONES[zoneId]
end

-- A rule name (slot or default material) -> the default material name it paints with.
function ZoneGround.Resolve(zoneId: string, name: string): string
	local cfg = ZONES[zoneId]
	local slot = cfg and cfg.Slots and cfg.Slots[name]
	return if slot then slot.Material else name
end

-- The zone's slot colours: { [default material name] = Color3 } (merged over the zone module's MaterialColors).
function ZoneGround.Colors(zoneId: string): { [string]: Color3 }
	local colors = {}
	local cfg = ZONES[zoneId]
	for _, slot in (cfg and cfg.Slots) or {} do
		colors[slot.Material] = slot.Color
	end
	return colors
end

-- The default material a fill entry's Material name is laid as in this zone (Fill aliases), or the name itself.
function ZoneGround.FillMaterial(zoneId: string, name: string): string
	local cfg = ZONES[zoneId]
	local alias = cfg and cfg.Fill and cfg.Fill[name]
	return alias or name
end

return table.freeze(ZoneGround)
