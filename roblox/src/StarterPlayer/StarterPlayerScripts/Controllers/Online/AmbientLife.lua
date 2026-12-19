-- Pantheon Online ambient life (client only, cosmetic; ONLINE.md "Wave 3: the Living World", stream B; reworked in
-- visual polish step 5, "world life"). Everything lives in a local Workspace folder near the camera focus
-- (Weather.Focus) while Weather.Active() (InWorld, not in an Online dungeon run), and is torn down on leaving or
-- changing zone. All parts are anchored, non-colliding and non-queryable (CanQuery false: click-to-move, mouse hover
-- and aim rays never see them), and move in one BulkMoveTo per frame.
--   * Birds: per-zone species built from parts (body, head, tail, two-segment wings with a tapered wedge tip, so the
--     silhouette reads as a bird from the iso camera; bats get membrane wings, cranes a long neck). Three behaviours:
--       Flocks cross high over the hero in a loose V (casting moving shadows);
--       Circlers gyre over a spot near the hero (vultures, eagles, crows);
--       Ground flocks glide in and land 30-60 studs from the hero, peck and hop, and scatter (take off away from the
--       threat, staggered, climbing out) when any character comes within SCATTER_RANGE.
--     Day and night lists differ (bats at night in the desert and the hells).
--   * Critters near the hero: scarabs, butterflies, moths (night), fireflies (night, pulsing), wisps, snow hares (flee
--     when approached), goats (graze, trot off when approached). Scarabs, butterflies (Monarch / Swallowtail / Morpho),
--     moths, hares and goats are sculpted skinned toon meshes when imported (Controllers/Online/CreatureBody:
--     ReplicatedStorage.VfxMeshes.Critters + StarterPlayerScripts/CreatureKits, made by
--     roblox/tools/creature_to_roblox.py; clips Idle / Run / Flee, fliers Idle / Fly; goat coats, hare fur and moth
--     colours tint the white-baked body through MeshPart.Color, toned by Shared/ModelStyle), else the part builds.
--   * Fish: in the zone data's Water terrain fills near the camera (oasis fish, koi, trout, sea fish).
--   * Water shimmer: glints on those same water surfaces.
--   * Sway: vegetation, cloth and lanterns of the built zone (Decor, Tall and the step-4 Dress models) near the
--     camera move with the wind (Weather.Wind), gusts rolling across the ground. Three rules by part name:
--       Bend  = the part shifts downwind by its height above the floor (crowns, fronds, leaves): neighbouring parts
--               move together, so multi-part crowns never come apart;
--       Base  = rotates about its bottom (free-standing grass blades);
--       Hang  = rotates about a hinge (banner cloth about its bar, curtains and noren about their top edge, lanterns
--               as pendulums); a banner's cloth, trim, emblem and tails share the bar's hinge.
--   * Drift: zone particles Weather doesn't already draw (Olympus petals and pollen, Labyrinth thistledown, night
--     fireflies in the Outskirts, Olympus and Labyrinth); calm weather only.
--   * Chimney / forge smoke: soft smoke columns on forge chimneys near the camera.
--   * Footstep dust: puffs under moving heroes and world mobs (not while the player attribute Mounted is true).
-- Graphics: Gfx_AmbientLife false (the Low preset) tears it all down. Otherwise every budget scales with the Quality
-- preset (LIFE_SCALE: Medium, the phone default, ~0.55) and the sway / critter budgets with Gfx_Foliage.
-- Startle(position, radius) (polish step 8; CombatFeelController calls it on kills, big hits and slams): for STARTLE_TIME
-- the spot counts as a threat to everything within `radius`, so ground flocks take off and hares / goats bolt away
-- from the fight (the same scatter as a hero walking up).
-- Debug: AmbientLife.Stats() -> { Parts, Moved, StepMs (smoothed), Flocks, Ground, Critters, Fish, Sway, Smoke }.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ModelStyle = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("ModelStyle"))
local CreatureBody = require(script.Parent:WaitForChild("CreatureBody"))

local AmbientLife = {}

local player = Players.LocalPlayer

local Weather: any = nil
local MapKit: any = nil

local SWAY_RADIUS = 120
local SWAY_MAX = 520 -- at LIFE_SCALE 1 and Foliage 1
local FISH_RADIUS = 170
local FISH_MAX = 14
local SHIMMER_RADIUS = 190
local DUST_RADIUS = 120
local DUST_GAP = 0.24 -- s between puffs per walker
local DUST_SPEED = 5 -- studs/s before a walker kicks dust
local SCATTER_RANGE = 15 -- studs: a character this close sends a ground flock up
local SMOKE_RADIUS = 230
local SMOKE_MAX = 6

-- Budget multiplier by Gfx_Quality (Low only counts if the player turned Ambient Life back on).
local LIFE_SCALE = { Low = 0.35, Medium = 0.55, High = 1, Ultra = 1 }

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local TEX_GLINT = "rbxassetid://110902944443310" -- GlowFx spark
local TEX_SMOKE = "rbxassetid://85978123583046" -- GlowFx 4x4 smoke flipbook
local TEX_DOT = "rbxasset://textures/whiteCircle.png"
local TEX_SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"

----------------------------------------------------------------------------------------------------
-- Species
----------------------------------------------------------------------------------------------------

-- Size = body scale; Span = half-wing length (inner + outer); Chord = wing depth; Speed studs/s; Flap rad/s;
-- Glide = share of the time gliding; Wing / Tip / Head colours; Bat = membrane wings, no tail; Neck = crane neck.
local SPECIES: { [string]: any } = {
	Gull = { Size = 1, Span = 2.4, Chord = 0.8, Speed = 24, Flap = 7, Glide = 0.55, Body = rgb(236, 234, 228), Wing = rgb(196, 200, 206), Tip = rgb(50, 50, 56), Head = rgb(240, 238, 232) },
	Vulture = { Size = 1.35, Span = 3.2, Chord = 1.25, Speed = 18, Flap = 4, Glide = 0.85, Body = rgb(64, 48, 40), Wing = rgb(70, 54, 44), Tip = rgb(34, 28, 26), Head = rgb(196, 140, 120) },
	Crow = { Size = 1, Span = 2, Chord = 0.8, Speed = 22, Flap = 10, Glide = 0.25, Body = rgb(28, 28, 34), Wing = rgb(32, 32, 40), Tip = rgb(20, 20, 26), Head = rgb(26, 26, 32) },
	Raven = { Size = 1.05, Span = 2.2, Chord = 0.9, Speed = 22, Flap = 8, Glide = 0.35, Body = rgb(24, 26, 36), Wing = rgb(30, 34, 48), Tip = rgb(18, 20, 28), Head = rgb(22, 24, 34) },
	Eagle = { Size = 1.3, Span = 3.1, Chord = 1.15, Speed = 20, Flap = 5, Glide = 0.8, Body = rgb(98, 66, 40), Wing = rgb(110, 76, 46), Tip = rgb(52, 36, 26), Head = rgb(236, 230, 214) },
	Dove = { Size = 0.95, Span = 1.9, Chord = 0.75, Speed = 22, Flap = 13, Glide = 0.2, Body = rgb(232, 230, 226), Wing = rgb(220, 220, 222), Tip = rgb(180, 182, 190), Head = rgb(236, 234, 230) },
	SandDove = { Size = 0.95, Span = 1.9, Chord = 0.75, Speed = 22, Flap = 13, Glide = 0.2, Body = rgb(190, 160, 128), Wing = rgb(170, 140, 110), Tip = rgb(90, 74, 62), Head = rgb(150, 150, 160) },
	Crane = { Size = 1.2, Span = 3, Chord = 1, Speed = 17, Flap = 4.5, Glide = 0.45, Body = rgb(240, 240, 236), Wing = rgb(236, 236, 232), Tip = rgb(30, 30, 34), Head = rgb(210, 40, 36), Neck = true },
	Bat = { Size = 0.6, Span = 1.3, Chord = 0.75, Speed = 20, Flap = 17, Glide = 0, Body = rgb(40, 30, 32), Wing = rgb(54, 40, 44), Tip = rgb(30, 22, 26), Head = rgb(40, 30, 32), Bat = true, Wobble = 3 },
	BigBat = { Size = 1, Span = 2.2, Chord = 1.1, Speed = 18, Flap = 11, Glide = 0.1, Body = rgb(46, 24, 26), Wing = rgb(70, 30, 30), Tip = rgb(30, 14, 16), Head = rgb(46, 24, 26), Bat = true, Wobble = 2 },
	GhostCrow = { Size = 0.9, Span = 1.8, Chord = 0.75, Speed = 18, Flap = 7, Glide = 0.4, Body = rgb(40, 48, 54), Wing = rgb(56, 70, 76), Tip = rgb(120, 200, 190), Head = rgb(40, 48, 54) },
}

----------------------------------------------------------------------------------------------------
-- Zones
----------------------------------------------------------------------------------------------------

-- Flocks: { Day = { species... }, Night = { ... } } crossing high; Circlers = { Day, Night, Count };
-- Ground = { Day = { species }, Night?, Count = {min, max} } landing flocks; Critters = { { Kind, Count, When? =
-- "Day" | "Night", Color? } }; Fish colours; Glint; Dust; Drift (see DRIFT); Smoke = { [part name] = colour }.
local ZONES: { [string]: any } = {
	Outskirts = {
		Flocks = { Day = { "Gull", "SandDove" }, Night = { "Bat" } },
		Circlers = { Day = { "Vulture" }, Count = 3 },
		Ground = { Day = { "SandDove" }, Count = { 5, 8 } },
		Critters = { { Kind = "Scarab", Count = 6 }, { Kind = "Firefly", Count = 6, When = "Night", Color = rgb(236, 226, 120) } },
		Fish = { rgb(176, 188, 196), rgb(150, 164, 172), rgb(196, 170, 120) },
		Glint = { Day = rgb(255, 240, 200), Night = rgb(190, 210, 255) },
		Dust = rgb(214, 184, 140),
		Drift = { Night = "Fireflies" },
		Calm = { Clear = true, Heat = true },
	},
	Yomi = {
		Flocks = { Day = { "Crane", "Crow" }, Night = { "Bat" } },
		Circlers = { Day = { "Crow" }, Count = 2 },
		Ground = { Day = { "Crow" }, Night = { "Crow" }, Count = { 4, 7 } },
		Critters = { { Kind = "Butterfly", Count = 7, When = "Day" }, { Kind = "Firefly", Count = 8, When = "Night", Color = rgb(190, 255, 140) } },
		Fish = { rgb(236, 120, 40), rgb(244, 240, 232), rgb(220, 70, 40), rgb(240, 180, 60) },
		Glint = { Day = rgb(255, 236, 214), Night = rgb(196, 206, 255) },
		Dust = rgb(150, 140, 120),
		Smoke = { HouseRidge = rgb(150, 146, 150) }, -- hearth smoke out of the town's roofs
	},
	Asphodel = {
		Flocks = { Day = { "GhostCrow" }, Night = { "GhostCrow" } },
		Circlers = { Day = { "GhostCrow" }, Night = { "GhostCrow" }, Count = 3 },
		Ground = { Day = { "Crow" }, Night = { "GhostCrow" }, Count = { 4, 7 } },
		Critters = { { Kind = "Wisp", Count = 5 }, { Kind = "Moth", Count = 6, Color = rgb(196, 214, 206) } },
		Glint = { Day = rgb(150, 255, 230), Night = rgb(130, 230, 255) },
		Dust = rgb(196, 204, 204),
	},
	Olympus = {
		Flocks = { Day = { "Dove", "Eagle" }, Night = { "Dove" } },
		Circlers = { Day = { "Eagle" }, Count = 2 },
		Ground = { Day = { "Dove" }, Count = { 5, 9 } },
		Critters = { { Kind = "Butterfly", Count = 6, When = "Day" }, { Kind = "Firefly", Count = 5, When = "Night", Color = rgb(255, 236, 170) } },
		Fish = { rgb(220, 200, 120), rgb(236, 236, 240) },
		Glint = { Day = rgb(255, 246, 220), Night = rgb(210, 220, 255) },
		Dust = rgb(214, 206, 190),
		Drift = { Day = "Petals", Night = "Fireflies" },
	},
	Frostveil = {
		Flocks = { Day = { "Raven" }, Night = { "Raven" } },
		Circlers = { Day = { "Raven" }, Count = 3 },
		Ground = { Day = { "Raven" }, Night = { "Raven" }, Count = { 4, 7 } },
		Critters = { { Kind = "Hare", Count = 4 } },
		Fish = { rgb(150, 160, 170), rgb(120, 136, 120), rgb(196, 120, 100) },
		Glint = { Day = rgb(230, 246, 255), Night = rgb(180, 200, 255) },
		Dust = rgb(232, 238, 246),
		Smoke = { GableBoard = rgb(130, 128, 132) }, -- longhouse smoke holes
	},
	Labyrinth = {
		Flocks = { Day = { "Gull", "Dove" }, Night = { "Bat" } },
		Ground = { Day = { "Gull" }, Count = { 4, 7 } },
		Critters = { { Kind = "Butterfly", Count = 5, When = "Day" }, { Kind = "Goat", Count = 3, When = "Day" }, { Kind = "Firefly", Count = 5, When = "Night", Color = rgb(210, 255, 150) } },
		Fish = { rgb(70, 150, 170), rgb(220, 200, 120), rgb(200, 210, 214) },
		Glint = { Day = rgb(220, 255, 246), Night = rgb(150, 220, 240) },
		Dust = rgb(206, 190, 160),
		Drift = { Day = "Thistledown", Night = "Fireflies" },
		Calm = { Brine = true },
	},
	Gehenna = {
		Flocks = { Day = { "BigBat" }, Night = { "BigBat", "Bat" } },
		Circlers = { Day = { "Vulture" }, Night = { "BigBat" }, Count = 3 },
		Critters = { { Kind = "Wisp", Count = 4, Color = rgb(255, 150, 60) }, { Kind = "Bat", Count = 4, When = "Night" } },
		Glint = { Day = rgb(255, 190, 110), Night = rgb(255, 140, 80) },
		Dust = rgb(110, 90, 80),
		Smoke = { HellForge = rgb(60, 48, 46), ForgeChimney = rgb(70, 60, 58) },
	},
	Pandemonium = {
		Flocks = { Day = { "Bat" }, Night = { "BigBat" } },
		Circlers = { Day = { "GhostCrow" }, Night = { "BigBat" }, Count = 4 },
		Critters = { { Kind = "Wisp", Count = 7, Color = rgb(210, 180, 255) }, { Kind = "Moth", Count = 4, When = "Night", Color = rgb(196, 170, 236) } },
		Glint = { Day = rgb(220, 200, 255), Night = rgb(190, 170, 255) },
		Dust = rgb(110, 100, 116),
	},
	Sundered = { -- the Faction War's field: war crows over the battle and on the bones, soul-wisps off the Rift
		Flocks = { Day = { "Crow", "Raven" }, Night = { "Crow" } },
		Circlers = { Day = { "Crow" }, Night = { "Crow" }, Count = 5 },
		Ground = { Day = { "Crow" }, Night = { "Crow" }, Count = { 6, 10 } },
		Critters = { { Kind = "Wisp", Count = 5, Color = rgb(200, 170, 255) } },
		Glint = { Day = rgb(255, 220, 160), Night = rgb(200, 180, 255) },
		Dust = rgb(150, 130, 120),
	},
}

-- Drift emitters: zone particles that Weather.lua doesn't draw.
local DRIFT: { [string]: any } = {
	Petals = { Rate = 7, Colors = { rgb(255, 236, 240), rgb(250, 214, 226), rgb(255, 250, 236) }, Size = 0.32, Fall = -1.2, Life = 9, Emission = 0.1 },
	Thistledown = { Rate = 5, Colors = { rgb(250, 248, 240), rgb(240, 236, 220) }, Size = 0.22, Fall = 0.15, Life = 10, Emission = 0.2 },
	Fireflies = { Rate = 6, Colors = { rgb(220, 255, 140), rgb(255, 236, 140) }, Size = 0.42, Fall = 0.05, Life = 5, Emission = 1, Glow = true },
}

----------------------------------------------------------------------------------------------------
-- Sway rules (part name -> rule). Bend: { "Bend", amplitude (studs per stud of height) }; Base: { "Base", radians };
-- Hang: { "Hang", radians, anchor? (sibling part name whose position is the hinge), "Top"? (hinge = own top edge) }.
----------------------------------------------------------------------------------------------------

local BANNER_HANG = { "Hang", 0.14, "BannerBar" }
local SWAY: { [string]: any } = {
	-- vegetation
	PalmFrond = { "Bend", 0.035 },
	Frond = { "Bend", 0.035 },
	FrondTip = { "Bend", 0.035 },
	Date = { "Bend", 0.03 },
	Blade = { "Base", 0.16 },
	BambooLeaves = { "Bend", 0.04 },
	MapleCrown = { "Bend", 0.025 },
	Blossom = { "Bend", 0.025 },
	CedarCrown = { "Bend", 0.018 },
	CedarTip = { "Bend", 0.022 },
	CypressCrown = { "Bend", 0.02 },
	OliveCrown = { "Bend", 0.025 },
	ShrubLeaves = { "Bend", 0.05 },
	ShrubLeaf = { "Bend", 0.05 },
	Leaves = { "Bend", 0.04 },
	Leaf = { "Bend", 0.04 },
	AsphodelLeaves = { "Bend", 0.05 },
	Reeds = { "Bend", 0.06 },
	PineTier = { "Bend", 0.012 },
	-- cloth
	BannerCloth = BANNER_HANG,
	BannerTrim = BANNER_HANG,
	BannerEmblem = BANNER_HANG,
	BannerTail = BANNER_HANG,
	BannerSun = BANNER_HANG,
	Noren = { "Hang", 0.18, nil, "Top" },
	RuinCloth = { "Hang", 0.1, nil, "Top" },
	PavilionPennant = { "Hang", 0.2, nil, "Top" },
	SailRag = { "Hang", 0.15, nil, "Top" },
	StallRugHang = { "Hang", 0.06, nil, "Top" },
	-- hanging lanterns
	PaperLantern = { "Hang", 0.12, nil, "Top" },
	YataiLantern = { "Hang", 0.1, nil, "Top" },
	DockLantern = { "Hang", 0.1, nil, "Top" },
	FerryLantern = { "Hang", 0.1, nil, "Top" },
}

local state = {
	Zone = nil :: string?,
	Folder = nil :: Folder?,
	Info = nil :: any,
	FloorY = 0,
	Origin = Vector3.zero,
	Scale = 1,
	Flocks = {} :: { any },
	NextFlock = 0,
	Circlers = {} :: { any },
	CircleKey = "",
	CircleCenter = nil :: Vector3?,
	GroundFlock = nil :: any,
	NextGround = 0,
	Critters = {} :: { any },
	Waters = {} :: { any },
	Fish = {} :: { any },
	Glints = {} :: { [any]: { Part: BasePart, Emitter: ParticleEmitter } },
	Sway = {} :: { [BasePart]: any },
	SwayActive = {} :: { BasePart },
	SwayConns = {} :: { RBXScriptConnection },
	SwayWatched = false,
	SmokeSources = {} :: { BasePart },
	Smokes = {} :: { [BasePart]: BasePart },
	Drift = nil :: BasePart?,
	DriftEmitter = nil :: ParticleEmitter?,
	Walkers = {} :: { [Model]: { Last: Vector3, Next: number } },
	DustPart = nil :: BasePart?,
	DustEmitter = nil :: ParticleEmitter?,
	LastSlow = 0,
	LastDust = 0,
	Night = 0,
	Safe = {} :: { any },
	StepMs = 0,
	Moved = 0,
}

local rng = Random.new()

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }, parent: Instance?): BasePart
	local p = Instance.new(props.ClassName or "Part")
	props.ClassName = nil
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	for key, value in props do
		(p :: any)[key] = value
	end
	if p.Material ~= Enum.Material.Neon then
		-- the shared model palette (Shared/ModelStyle, polish step 6): white gulls, doves and cranes no longer bloom
		p.Color = ModelStyle.Tone(p.Color, p.Material, p.Transparency, p.Size)
	end
	p.Parent = parent or state.Folder
	return p :: BasePart
end

local function seq(...: number): NumberSequence
	local points = {}
	local values = { ... }
	for i = 1, #values, 2 do
		table.insert(points, NumberSequenceKeypoint.new(values[i], values[i + 1]))
	end
	return NumberSequence.new(points)
end

local terrainParams = RaycastParams.new()
terrainParams.FilterType = Enum.RaycastFilterType.Include

-- Open ground at (x, z)? -> the floor height there, or nil over water / cliffs / nothing.
local function groundAt(x: number, z: number): number?
	terrainParams.FilterDescendantsInstances = { workspace.Terrain }
	local top = state.FloorY + 40
	local hit = workspace:Raycast(Vector3.new(x, top, z), Vector3.new(0, -80, 0), terrainParams)
	if not hit or hit.Material == Enum.Material.Water then
		return nil
	end
	if math.abs(hit.Position.Y - state.FloorY) > 2.5 then
		return nil
	end
	return state.FloorY
end

-- Open ground with no part on it (props, walls, floors over pits): for landing birds and grazing goats.
local clearParams = RaycastParams.new()
clearParams.FilterType = Enum.RaycastFilterType.Exclude
local function clearGroundAt(x: number, z: number): number?
	local excluded = { state.Folder :: Instance }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(excluded, other.Character)
		end
	end
	clearParams.FilterDescendantsInstances = excluded
	local hit = workspace:Raycast(Vector3.new(x, state.FloorY + 40, z), Vector3.new(0, -80, 0), clearParams)
	if not hit or not hit.Instance:IsA("Terrain") or hit.Material == Enum.Material.Water then
		return nil
	end
	if math.abs(hit.Position.Y - state.FloorY) > 2.5 then
		return nil
	end
	return hit.Position.Y
end

local function horizontal(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function pick(list: { any }?): any
	if not list or #list == 0 then
		return nil
	end
	return list[rng:NextInteger(1, #list)]
end

local function nightList(spec: any): { any }?
	if not spec then
		return nil
	end
	if state.Night > 0.55 then
		return spec.Night
	end
	return spec.Day
end

-- Combat startles (AmbientLife.Startle): { Pos, Radius, Until }.
local STARTLE_TIME = 1.2
local MAX_STARTLES = 8
local startles: { { Pos: Vector3, Radius: number, Until: number } } = {}

-- Character roots near a point (heroes of every player), and recent combat startles: the threats that scatter birds
-- and critters. A startle within its radius reads as a threat at distance 0 (so it always triggers a scatter).
local function nearestCharacter(at: Vector3): (number, Vector3?)
	local best, where = math.huge, nil
	if #startles > 0 then
		local now = os.clock()
		for i = #startles, 1, -1 do
			local s = startles[i]
			if now > s.Until then
				table.remove(startles, i)
			else
				local d = (horizontal(s.Pos - at)).Magnitude
				if d <= s.Radius and 0 < best then
					best, where = 0, s.Pos
				end
			end
		end
	end
	for _, other in Players:GetPlayers() do
		local character = other.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local d = (horizontal(root.Position - at)).Magnitude
			if d < best then
				best, where = d, root.Position
			end
		end
	end
	return best, where
end

----------------------------------------------------------------------------------------------------
-- Birds
----------------------------------------------------------------------------------------------------

local function makeBird(kind: string): any
	local sp = SPECIES[kind] or SPECIES.Crow
	local s = sp.Size
	local inner = sp.Span * 0.48
	local outer = sp.Span * 0.52
	local bird = {
		Kind = kind,
		Sp = sp,
		S = s,
		Inner = inner,
		Outer = outer,
		Phase = rng:NextNumber(0, math.pi * 2),
		Parts = {},
	}
	local shadow = true
	local function add(name: string, props: { [string]: any })
		props.Name = name
		props.CastShadow = shadow
		local p = part(props)
		table.insert(bird.Parts, p)
		return p
	end
	if sp.Bat then
		bird.Body = add("Bird", { Size = Vector3.new(0.4, 0.35, 0.8) * s, Color = sp.Body })
		bird.Head = add("BirdHead", { Size = Vector3.new(0.34, 0.3, 0.3) * s, Color = sp.Head })
	else
		bird.Body = add("Bird", { Size = Vector3.new(0.5, 0.42, 1.25) * s, Color = sp.Body })
		bird.Head = add("BirdHead", { Size = Vector3.new(0.34, 0.34, 0.42) * s, Color = sp.Head })
		bird.Tail = add("BirdTail", { Size = Vector3.new(0.5 * s, 0.07, 0.75 * s), Color = sp.Wing })
	end
	if sp.Neck then
		bird.Neck = add("BirdNeck", { Size = Vector3.new(0.16, 0.16, 1.1) * s, Color = sp.Body })
	end
	bird.LIn = add("Wing", { Size = Vector3.new(inner, 0.08, sp.Chord), Color = sp.Wing })
	bird.RIn = add("Wing", { Size = Vector3.new(inner, 0.08, sp.Chord), Color = sp.Wing })
	-- the tip: a flat wedge, swept back (its point at the trailing edge)
	bird.LOut = add("WingTip", { ClassName = "WedgePart", Size = Vector3.new(0.08, outer, sp.Chord * 0.95), Color = sp.Tip:Lerp(sp.Wing, 0.35) })
	bird.ROut = add("WingTip", { ClassName = "WedgePart", Size = Vector3.new(0.08, outer, sp.Chord * 0.95), Color = sp.Tip:Lerp(sp.Wing, 0.35) })
	return bird
end

local function destroyBird(bird: any)
	for _, p in bird.Parts do
		p:Destroy()
	end
	table.clear(bird.Parts)
end

-- a wing-tip wedge lying flat, its length running back (wedge X up, Y back)
local FOLDED_TIP = CFrame.fromMatrix(Vector3.zero, Vector3.yAxis, Vector3.zAxis)

-- Pose a bird: cf = its body frame (facing -Z), flap = wing angle (+ up), fold = 0 flying .. 1 wings folded.
local function poseBird(bird: any, cf: CFrame, flap: number, fold: number, parts: { BasePart }, frames: { CFrame })
	local s = bird.S
	local sp = bird.Sp
	table.insert(parts, bird.Body)
	table.insert(frames, cf)
	if sp.Bat then
		table.insert(parts, bird.Head)
		table.insert(frames, cf * CFrame.new(0, 0.05 * s, -0.5 * s))
	else
		local neckLen = if sp.Neck then 1.1 * s else 0
		if bird.Neck then
			table.insert(parts, bird.Neck)
			table.insert(frames, cf * CFrame.new(0, 0.08 * s, -0.62 * s - neckLen / 2))
		end
		table.insert(parts, bird.Head)
		table.insert(frames, cf * CFrame.new(0, 0.12 * s, -0.74 * s - neckLen))
		table.insert(parts, bird.Tail)
		-- the wedge lies flat, its point toward the body
		table.insert(frames, cf * CFrame.new(0, 0.04 * s, 0.92 * s) * CFrame.Angles(0.12, 0, 0))
	end
	local inner, outer = bird.Inner, bird.Outer
	for side = -1, 1, 2 do
		local shoulder = cf * CFrame.new(side * 0.2 * s, 0.08 * s, -0.08 * s)
		local wing: CFrame
		local tip: CFrame
		if fold >= 0.5 then
			-- folded flat along the flanks, the tips crossed over the tail
			wing = cf * CFrame.new(side * 0.27 * s, 0.08 * s, 0.12 * s) * CFrame.Angles(0, 0, side * 1.25) * CFrame.Angles(0, math.pi / 2, 0)
			tip = cf * CFrame.new(side * 0.1 * s, 0.18 * s, 0.35 * s + outer * 0.35) * FOLDED_TIP
		else
			-- the wings swept back a little (a shallow V, never a flat cross), the hand swept further
			local sweep = sp.Sweep or 0.28
			local root = shoulder * CFrame.Angles(0, -side * sweep, 0) * CFrame.Angles(0, 0, side * flap)
			wing = root * CFrame.new(side * inner / 2, 0, 0)
			local elbow = root * CFrame.new(side * inner, 0, 0) * CFrame.Angles(0, -side * sweep * 0.9, 0) * CFrame.Angles(0, 0, side * flap * 0.6)
			tip = elbow * CFrame.new(side * outer / 2, 0, 0.05 * s) * CFrame.Angles(0, 0, -side * math.pi / 2)
		end
		table.insert(parts, if side < 0 then bird.LIn else bird.RIn)
		table.insert(frames, wing)
		table.insert(parts, if side < 0 then bird.LOut else bird.ROut)
		table.insert(frames, tip)
	end
end

-- The wing beat at time t: flap a few beats, glide a while (by species).
local function flapAt(bird: any, t: number, rate: number?): number
	local sp = bird.Sp
	local f = rate or sp.Flap
	local cycle = (t * 0.35 + bird.Phase) % 1
	if cycle < sp.Glide then
		return 0.12 + math.sin(t * 1.3 + bird.Phase) * 0.04 -- a slight dihedral while gliding
	end
	return math.sin(t * f + bird.Phase) * 0.85
end

local function spawnFlock(focus: Vector3, kind: string, count: number)
	local sp = SPECIES[kind]
	local angle = rng:NextNumber(0, math.pi * 2)
	local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local height = state.FloorY + rng:NextNumber(30, 44)
	local start = Vector3.new(focus.X, height, focus.Z) - dir * 150 + side * rng:NextNumber(-35, 35)
	local birds = {}
	local spacing = math.max(sp.Span * 1.3, 2.6)
	for i = 1, count do
		local rank = math.ceil((i - 1) / 2)
		local wing = if i % 2 == 0 then 1 else -1
		local offset = -dir * rank * spacing * 1.1 + side * wing * rank * spacing + Vector3.new(0, rng:NextNumber(-1.2, 1.2), 0)
		local bird = makeBird(kind)
		bird.Offset = if i == 1 then Vector3.zero else offset
		table.insert(birds, bird)
	end
	table.insert(state.Flocks, { Birds = birds, Start = start, Dir = dir, Speed = sp.Speed, Wobble = sp.Wobble or 0, Born = os.clock() })
end

local function updateFlocks(focus: Vector3, now: number, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	local maxFlocks = if state.Scale < 0.7 then 1 else 2
	local kinds = nightList(info.Flocks)
	if kinds and now >= state.NextFlock and #state.Flocks < maxFlocks then
		local kind = pick(kinds)
		local count = math.max(2, math.floor(rng:NextInteger(4, 8) * math.min(state.Scale, 1) + 0.5))
		if kind == "Crane" or kind == "Eagle" or kind == "Vulture" then
			count = math.min(count, 5)
		end
		spawnFlock(focus, kind, count)
		state.NextFlock = now + rng:NextNumber(14, 30) / math.max(state.Scale, 0.5)
	end
	for i = #state.Flocks, 1, -1 do
		local flock = state.Flocks[i]
		local t = now - flock.Born
		local travelled = flock.Speed * t
		if travelled > 320 then
			for _, bird in flock.Birds do
				destroyBird(bird)
			end
			table.remove(state.Flocks, i)
			continue
		end
		for _, bird in flock.Birds do
			local wobble = if flock.Wobble > 0 then Vector3.new(math.sin(t * 3 + bird.Phase) * flock.Wobble, math.sin(t * 5 + bird.Phase) * 0.8, 0) else Vector3.zero
			local pos = flock.Start + flock.Dir * travelled + bird.Offset + wobble + Vector3.new(0, math.sin(t * 0.8 + bird.Phase) * 0.6, 0)
			poseBird(bird, CFrame.lookAt(pos, pos + flock.Dir), flapAt(bird, t), 0, parts, frames)
		end
	end
	-- circlers gyring over one spot near the hero
	local circ = info.Circlers
	local circKinds = nightList(circ)
	if not circKinds and #state.Circlers > 0 then
		for _, bird in state.Circlers do
			destroyBird(bird)
		end
		table.clear(state.Circlers)
		state.CircleKey = ""
	end
	if circ and circKinds then
		local want = math.max(1, math.floor(circ.Count * math.min(state.Scale, 1) + 0.5))
		local key = table.concat(circKinds, ",") .. want
		if key ~= state.CircleKey then
			for _, bird in state.Circlers do
				destroyBird(bird)
			end
			table.clear(state.Circlers)
			state.CircleKey = key
			for _ = 1, want do
				local bird = makeBird(pick(circKinds))
				bird.Radius = rng:NextNumber(14, 26)
				bird.Height = rng:NextNumber(28, 38)
				bird.Speed = rng:NextNumber(0.22, 0.36) * (if rng:NextNumber() < 0.5 then 1 else -1)
				table.insert(state.Circlers, bird)
			end
		end
		local center = state.CircleCenter
		if not center or (horizontal(center - focus)).Magnitude > 90 then
			local a = rng:NextNumber(0, math.pi * 2)
			center = Vector3.new(focus.X + math.cos(a) * 30, state.FloorY, focus.Z + math.sin(a) * 30)
			state.CircleCenter = center
		end
		for _, bird in state.Circlers do
			local a = now * bird.Speed + bird.Phase
			local dir = if bird.Speed >= 0 then 1 else -1
			local pos = (center :: Vector3) + Vector3.new(math.cos(a) * bird.Radius, bird.Height + math.sin(now * 0.5 + bird.Phase) * 1.5, math.sin(a) * bird.Radius)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a)) * dir
			local cf = CFrame.lookAt(pos, pos + tangent) * CFrame.Angles(0, 0, 0.35 * dir) -- banked into the turn
			local flap = if math.sin(now * 0.7 + bird.Phase) > 0.75 then math.sin(now * bird.Sp.Flap + bird.Phase) * 0.7 else 0.1
			poseBird(bird, cf, flap, 0, parts, frames)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Ground flocks: glide in, land, peck, scatter
----------------------------------------------------------------------------------------------------

local function spawnGround(focus: Vector3, kind: string, count: number): boolean
	for _ = 1, 8 do
		local a = rng:NextNumber(0, math.pi * 2)
		local d = rng:NextNumber(30, 58)
		local cx, cz = focus.X + math.cos(a) * d, focus.Z + math.sin(a) * d
		if clearGroundAt(cx, cz) then
			local birds = {}
			local from = rng:NextNumber(0, math.pi * 2)
			for _ = 1, count do
				local bx, bz = cx + rng:NextNumber(-5, 5), cz + rng:NextNumber(-5, 5)
				local y = clearGroundAt(bx, bz)
				if y then
					local bird = makeBird(kind)
					bird.Spot = Vector3.new(bx, y, bz)
					bird.Heading = rng:NextNumber(0, math.pi * 2)
					bird.Arrive = Vector3.new(bx + math.cos(from) * 70, y + rng:NextNumber(24, 32), bz + math.sin(from) * 70)
					bird.Delay = rng:NextNumber(0, 0.8)
					bird.Hop = 0
					table.insert(birds, bird)
				end
			end
			if #birds >= 2 then
				state.GroundFlock = { Birds = birds, Center = Vector3.new(cx, state.FloorY, cz), Mode = "Arrive", Since = os.clock() }
				return true
			end
			for _, bird in birds do
				destroyBird(bird)
			end
		end
	end
	return false
end

local function updateGround(focus: Vector3, now: number, dt: number, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	local spec = info.Ground
	local flock = state.GroundFlock
	if not flock then
		local kinds = nightList(spec) or nil
		if kinds and now >= state.NextGround then
			local count = math.max(3, math.floor(rng:NextInteger(spec.Count[1], spec.Count[2]) * math.min(state.Scale, 1) + 0.5))
			if not spawnGround(focus, pick(kinds), count) then
				state.NextGround = now + 4
			end
		end
		return
	end
	local t = now - flock.Since
	-- leave it if the hero wandered off
	if flock.Mode ~= "Scatter" and (horizontal(flock.Center - focus)).Magnitude > 110 then
		for _, bird in flock.Birds do
			destroyBird(bird)
		end
		state.GroundFlock = nil
		state.NextGround = now + rng:NextNumber(6, 14)
		return
	end
	if flock.Mode == "Ground" or flock.Mode == "Arrive" then
		local d, threat = nearestCharacter(flock.Center)
		if d < SCATTER_RANGE + 5 and threat then
			flock.Mode = "Scatter"
			flock.Since = now
			flock.Threat = threat
			t = 0
			for _, bird in flock.Birds do
				local away = horizontal(bird.Spot - threat)
				away = if away.Magnitude > 0.1 then away.Unit else Vector3.new(1, 0, 0)
				local turn = rng:NextNumber(-0.6, 0.6)
				away = Vector3.new(away.X * math.cos(turn) - away.Z * math.sin(turn), 0, away.X * math.sin(turn) + away.Z * math.cos(turn))
				bird.Away = away
				bird.Delay = rng:NextNumber(0, 0.45)
				bird.Climb = rng:NextNumber(0.55, 0.8)
				bird.From = bird.Pos or bird.Spot
			end
		elseif flock.Mode == "Arrive" and t > 4.2 then
			flock.Mode = "Ground"
		end
	end
	local done = true
	for _, bird in flock.Birds do
		local sp = bird.Sp
		local cf: CFrame
		local flap, fold = 0, 0
		if flock.Mode == "Arrive" then
			-- a gliding descent along a curve, a few beats to brake at the end
			local u = math.clamp((t - bird.Delay) / 3.6, 0, 1)
			local e = 1 - (1 - u) ^ 2
			local pos = bird.Arrive:Lerp(bird.Spot, e) + Vector3.new(0, math.sin(u * math.pi) * 3, 0)
			local dir = horizontal(bird.Spot - bird.Arrive).Unit
			if u >= 1 then
				cf = CFrame.new(bird.Spot + Vector3.new(0, 0.32 * bird.S, 0)) * CFrame.Angles(0, bird.Heading, 0)
				fold = 1
			else
				cf = CFrame.lookAt(pos, pos + dir) * CFrame.Angles(-0.15 * (1 - u), 0, 0)
				flap = if u > 0.75 then math.sin(now * sp.Flap * 1.3 + bird.Phase) * 0.9 else 0.18
				done = false
			end
			bird.Pos = pos
		elseif flock.Mode == "Ground" then
			-- peck, turn, hop
			bird.Hop -= dt
			if bird.Hop <= 0 then
				bird.Hop = rng:NextNumber(0.8, 3.2)
				bird.Heading += rng:NextNumber(-1.2, 1.2)
				local step = Vector3.new(math.sin(bird.Heading), 0, math.cos(bird.Heading)) * -rng:NextNumber(0.4, 1.2)
				local nextSpot = bird.Spot + step
				if (horizontal(nextSpot - flock.Center)).Magnitude < 8 and clearGroundAt(nextSpot.X, nextSpot.Z) then
					bird.Spot = nextSpot
					bird.HopAt = now
				end
			end
			local hopLift = if bird.HopAt and now - bird.HopAt < 0.25 then math.sin((now - bird.HopAt) / 0.25 * math.pi) * 0.35 else 0
			local peck = math.max(0, math.sin(now * 2.2 + bird.Phase * 3)) ^ 6 * 0.6
			cf = CFrame.new(bird.Spot + Vector3.new(0, 0.32 * bird.S + hopLift, 0)) * CFrame.Angles(0, bird.Heading, 0) * CFrame.Angles(-peck, 0, 0)
			fold = 1
			bird.Pos = bird.Spot
			done = false
		else -- Scatter
			local u = t - bird.Delay
			if u <= 0 then
				cf = CFrame.new((bird.From :: Vector3) + Vector3.new(0, 0.32 * bird.S, 0)) * CFrame.Angles(0, bird.Heading, 0)
				fold = 1
				done = false
			elseif u < 9 then
				local speed = sp.Speed * math.min(1, 0.35 + u * 0.6)
				local pos = (bird.From :: Vector3) + bird.Away * speed * u + Vector3.new(0, speed * bird.Climb * u * (1 - math.min(u, 6) / 14), 0)
				local vel = bird.Away + Vector3.new(0, bird.Climb * 0.8, 0)
				cf = CFrame.lookAt(pos, pos + vel)
				flap = math.sin(now * sp.Flap * 1.5 + bird.Phase) * 1
				done = false
			else
				cf = CFrame.new(0, -1000, 0)
			end
		end
		poseBird(bird, cf, flap, fold, parts, frames)
	end
	if flock.Mode == "Scatter" and done then
		for _, bird in flock.Birds do
			destroyBird(bird)
		end
		state.GroundFlock = nil
		state.NextGround = now + rng:NextNumber(14, 30) / math.max(state.Scale, 0.5)
	end
end

----------------------------------------------------------------------------------------------------
-- Critters
----------------------------------------------------------------------------------------------------

local BUTTERFLY_COLORS = { rgb(255, 250, 240), rgb(255, 214, 90), rgb(120, 170, 255), rgb(255, 150, 60), rgb(240, 170, 220) }

-- the sculpted body per critter kind (CreatureKits names); one is picked at random
local CRITTER_MESH: { [string]: { string } } = {
	Scarab = { "Scarab" },
	Butterfly = { "Monarch", "Swallowtail", "Morpho" },
	Moth = { "Moth" },
	Hare = { "SnowHare" },
	Goat = { "Goat" },
}

local function destroyCritter(critter: any)
	if critter.Body then
		critter.Body.Model:Destroy()
	end
	if critter.Bird then
		destroyBird(critter.Bird)
	end
	for _, p in critter.Parts do
		p:Destroy()
	end
end

local function makeCritter(kind: string, at: Vector3, color: Color3?): any
	local critter = { Kind = kind, Pos = at, Heading = rng:NextNumber(0, math.pi * 2), Timer = 0, Moving = false, Phase = rng:NextNumber(0, 10), Parts = {} }
	if kind == "Scarab" then
		critter.Parts = {
			part({ Name = "Scarab", Size = Vector3.new(0.5, 0.28, 0.7), Color = rgb(30, 46, 84), Material = Enum.Material.Metal, Reflectance = 0.25 }),
			part({ Name = "ScarabHead", Size = Vector3.new(0.3, 0.18, 0.22), Color = rgb(20, 22, 30) }),
		}
	elseif kind == "Butterfly" or kind == "Moth" then
		local c = if kind == "Moth" then (color or rgb(206, 200, 180)) else BUTTERFLY_COLORS[rng:NextInteger(1, #BUTTERFLY_COLORS)]
		critter.Tint = if kind == "Moth" then c else nil
		local size = if kind == "Moth" then Vector3.new(0.5, 0.04, 0.42) else Vector3.new(0.45, 0.04, 0.38)
		critter.Parts = {
			part({ Name = "Wing", Size = size, Color = c, Material = if kind == "Moth" then Enum.Material.Neon else Enum.Material.SmoothPlastic, Transparency = if kind == "Moth" then 0.35 else 0 }),
			part({ Name = "Wing", Size = size, Color = c, Material = if kind == "Moth" then Enum.Material.Neon else Enum.Material.SmoothPlastic, Transparency = if kind == "Moth" then 0.35 else 0 }),
		}
		critter.Height = rng:NextNumber(1.5, 4)
	elseif kind == "Firefly" then
		critter.Parts = { part({ Name = "Firefly", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.48, Color = color or rgb(220, 255, 140), Material = Enum.Material.Neon }) }
		critter.Height = rng:NextNumber(1, 4.5)
	elseif kind == "Wisp" then
		local orb = part({ Name = "Wisp", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.6, Color = color or rgb(170, 255, 236), Material = Enum.Material.Neon, Transparency = 0.15 })
		local tail = Instance.new("ParticleEmitter")
		tail.Texture = TEX_DOT
		tail.Color = ColorSequence.new(color or rgb(150, 255, 230))
		tail.LightEmission = 1
		tail.LightInfluence = 0
		tail.Size = seq(0, 0.25, 1, 0)
		tail.Transparency = seq(0, 0.2, 1, 1)
		tail.Lifetime = NumberRange.new(0.6, 1)
		tail.Speed = NumberRange.new(0)
		tail.Rate = 10
		tail.Parent = orb
		critter.Parts = { orb }
		critter.Height = rng:NextNumber(2, 5)
	elseif kind == "Hare" then
		local fur = rgb(236, 238, 242):Lerp(rgb(170, 160, 150), rng:NextNumber(0, 0.35))
		critter.Tint = fur
		critter.Parts = {
			part({ Name = "Hare", Size = Vector3.new(0.8, 0.75, 1.3), Color = fur, CastShadow = true }),
			part({ Name = "HareHead", Size = Vector3.new(0.55, 0.55, 0.6), Color = fur }),
			part({ Name = "HareEar", Size = Vector3.new(0.14, 0.75, 0.22), Color = fur }),
			part({ Name = "HareEar", Size = Vector3.new(0.14, 0.75, 0.22), Color = fur }),
			part({ Name = "HareTail", Shape = Enum.PartType.Ball, Size = Vector3.one * 0.35, Color = rgb(250, 250, 252) }),
		}
		critter.Timer = rng:NextNumber(0.5, 2)
	elseif kind == "Goat" then
		local coat = pick({ rgb(236, 230, 214), rgb(120, 92, 70), rgb(70, 60, 56), rgb(196, 170, 130) })
		local dark = coat:Lerp(rgb(30, 26, 24), 0.45)
		critter.Tint = coat
		critter.Parts = {
			part({ Name = "Goat", Size = Vector3.new(1.3, 1.25, 2.6), Color = coat, CastShadow = true }),
			part({ Name = "GoatHead", Size = Vector3.new(0.8, 0.85, 1.1), Color = coat }),
			part({ Name = "GoatHorn", Size = Vector3.new(0.16, 0.7, 0.16), Color = rgb(70, 62, 54) }),
			part({ Name = "GoatHorn", Size = Vector3.new(0.16, 0.7, 0.16), Color = rgb(70, 62, 54) }),
			part({ Name = "GoatLeg", Size = Vector3.new(0.3, 1.3, 0.3), Color = dark }),
			part({ Name = "GoatLeg", Size = Vector3.new(0.3, 1.3, 0.3), Color = dark }),
			part({ Name = "GoatLeg", Size = Vector3.new(0.3, 1.3, 0.3), Color = dark }),
			part({ Name = "GoatLeg", Size = Vector3.new(0.3, 1.3, 0.3), Color = dark }),
		}
		critter.Timer = rng:NextNumber(1, 4)
	elseif kind == "Bat" then
		critter.Bird = makeBird("Bat")
		critter.Height = rng:NextNumber(5, 10)
	end
	local meshes = CRITTER_MESH[kind]
	if meshes then
		local name = meshes[rng:NextInteger(1, #meshes)]
		if CreatureBody.Has(name) then
			local tint = if critter.Tint then (ModelStyle.Tone(critter.Tint)) else nil
			local ok, body = pcall(CreatureBody.Build, name, state.Folder, 1, tint)
			if ok then
				for _, p in critter.Parts do
					p:Destroy()
				end
				critter.Parts = {}
				critter.Body = body
			else
				warn(`[AmbientLife] {name}: {body}`)
			end
		end
	end
	return critter
end

-- a sculpted critter: every part rides the ground (or air) frame, the clips do the rest
local function poseBody(critter: any, base: CFrame, dt: number, speed: number, clip: string?, parts: { BasePart }, frames: { CFrame })
	local body = critter.Body
	for index, p in body.Parts do
		table.insert(parts, p)
		table.insert(frames, base * body.Offsets[index])
	end
	CreatureBody.Animate(body, dt, speed, clip)
end

local function placeCritter(focus: Vector3, kind: string): Vector3?
	for _ = 1, 6 do
		local a = rng:NextNumber(0, math.pi * 2)
		local d = rng:NextNumber(18, 60)
		local x, z = focus.X + math.cos(a) * d, focus.Z + math.sin(a) * d
		local grazer = kind == "Goat" or kind == "Hare"
		local y = if grazer then clearGroundAt(x, z) else groundAt(x, z)
		if y and grazer then
			-- grazing animals stay out of the towns
			for _, safe in state.Safe do
				if (Vector3.new(x, 0, z) - safe[1]).Magnitude < safe[2] + 10 then
					y = nil
					break
				end
			end
		end
		if y then
			return Vector3.new(x, if kind == "Goat" or kind == "Hare" then y else state.FloorY, z)
		end
	end
	return nil
end

local function critterWant(spec: any): number
	local density = player:GetAttribute("Gfx_Foliage") -- settings window: Foliage Density thins critters too
	local scale = math.min(state.Scale, 1) * (if typeof(density) == "number" then math.clamp(density, 0.25, 1) else 1)
	local want = (spec.Count or 0) * scale
	if spec.When == "Day" then
		want *= 1 - state.Night
	elseif spec.When == "Night" then
		want *= math.clamp((state.Night - 0.3) / 0.5, 0, 1)
	end
	if spec.Kind == "Wisp" or spec.Kind == "Moth" then
		want *= 1 + state.Night * 0.8
	end
	return math.floor(want + 0.5)
end

-- A ground walker's step: open ground ahead, or turn round.
local function walkStep(critter: any, speed: number, dt: number): boolean
	local step = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading)) * speed * dt
	local nextPos = critter.Pos + step
	if clearGroundAt(nextPos.X, nextPos.Z) then
		critter.Pos = nextPos
		return true
	end
	critter.Heading += math.pi * rng:NextNumber(0.7, 1.3)
	return false
end

local function updateCritters(focus: Vector3, now: number, dt: number, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	local specs = info.Critters or {}
	local counts = {}
	-- recycle the far ones and the surplus, top up near the hero (one spawn per frame)
	for i = #state.Critters, 1, -1 do
		local critter = state.Critters[i]
		local spec = critter.Spec
		counts[spec] = (counts[spec] or 0) + 1
		if (horizontal(critter.Pos - focus)).Magnitude > 95 or counts[spec] > critterWant(spec) then
			counts[spec] -= 1
			destroyCritter(critter)
			table.remove(state.Critters, i)
		end
	end
	for _, spec in specs do
		if (counts[spec] or 0) < critterWant(spec) then
			local at = placeCritter(focus, spec.Kind)
			if at then
				local critter = makeCritter(spec.Kind, at, spec.Color)
				critter.Spec = spec
				table.insert(state.Critters, critter)
			end
			break
		end
	end
	for _, critter in state.Critters do
		critter.Timer -= dt
		local kind = critter.Kind
		if kind == "Scarab" then
			if critter.Timer <= 0 then
				critter.Moving = not critter.Moving
				critter.Timer = if critter.Moving then rng:NextNumber(0.4, 1.3) else rng:NextNumber(0.6, 2.4)
				if critter.Moving then
					critter.Heading += rng:NextNumber(-1.6, 1.6)
				end
			end
			if critter.Moving then
				local step = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading)) * 6 * dt
				local nextPos = critter.Pos + step
				if groundAt(nextPos.X, nextPos.Z) then
					critter.Pos = nextPos
				else
					critter.Heading += math.pi
				end
			end
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			if critter.Body then
				poseBody(critter, CFrame.lookAt(critter.Pos, critter.Pos + look), dt, if critter.Moving then 6 else 0, "Run", parts, frames)
				continue
			end
			local jiggle = if critter.Moving then math.sin(now * 40 + critter.Phase) * 0.03 else 0
			local cf = CFrame.lookAt(critter.Pos + Vector3.new(0, 0.16 + jiggle, 0), critter.Pos + Vector3.new(0, 0.16, 0) + look)
			table.insert(parts, critter.Parts[1])
			table.insert(frames, cf)
			table.insert(parts, critter.Parts[2])
			table.insert(frames, cf * CFrame.new(0, -0.02, -0.42))
		elseif kind == "Hare" then
			-- sits, nibbles, hops a little; bolts (fast zig-zag hops) from anyone within 12 studs
			local d, threat = nearestCharacter(critter.Pos)
			if d < 12 and threat and not critter.Fleeing then
				critter.Fleeing = true
				local away = horizontal(critter.Pos - threat)
				critter.Heading = math.atan2(away.X, away.Z)
				critter.Timer = 0
			end
			local hopping = false
			if critter.Fleeing then
				if critter.Timer <= 0 then
					critter.Timer = 0.35
					critter.Heading += rng:NextNumber(-0.5, 0.5)
				end
				hopping = walkStep(critter, 17, dt)
				if d > 30 then
					critter.Fleeing = false
					critter.Timer = rng:NextNumber(1, 3)
				end
			else
				if critter.Timer <= 0 then
					critter.Moving = not critter.Moving
					critter.Timer = if critter.Moving then rng:NextNumber(0.4, 0.9) else rng:NextNumber(1.5, 4)
					critter.Heading += rng:NextNumber(-1.2, 1.2)
				end
				if critter.Moving then
					hopping = walkStep(critter, 4, dt)
				end
			end
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			if critter.Body then
				local speed = if hopping then (if critter.Fleeing then 17 else 4) else 0
				poseBody(critter, CFrame.lookAt(critter.Pos, critter.Pos + look), dt, speed, if critter.Fleeing then "Flee" else "Run", parts, frames)
				continue
			end
			local hop = if hopping then math.abs(math.sin(now * (if critter.Fleeing then 14 else 9) + critter.Phase)) * (if critter.Fleeing then 0.9 else 0.4) else 0
			local base = CFrame.lookAt(critter.Pos, critter.Pos + look)
			local body = base * CFrame.new(0, 0.42 + hop, 0) * CFrame.Angles(if hopping then -0.2 else 0.12, 0, 0)
			local ears = if critter.Fleeing then -0.8 else 0.15 + math.sin(now * 1.3 + critter.Phase) * 0.1
			table.insert(parts, critter.Parts[1])
			table.insert(frames, body)
			table.insert(parts, critter.Parts[2])
			table.insert(frames, body * CFrame.new(0, 0.3, -0.7))
			table.insert(parts, critter.Parts[3])
			table.insert(frames, body * CFrame.new(-0.14, 0.62, -0.68) * CFrame.Angles(ears, 0, -0.15) * CFrame.new(0, 0.3, 0))
			table.insert(parts, critter.Parts[4])
			table.insert(frames, body * CFrame.new(0.14, 0.62, -0.68) * CFrame.Angles(ears, 0, 0.15) * CFrame.new(0, 0.3, 0))
			table.insert(parts, critter.Parts[5])
			table.insert(frames, body * CFrame.new(0, 0.12, 0.7))
		elseif kind == "Goat" then
			-- grazes (head down), ambles, trots off from anyone within 10 studs
			local d, threat = nearestCharacter(critter.Pos)
			local speed = 0
			if d < 10 and threat then
				local away = horizontal(critter.Pos - threat)
				critter.Heading = math.atan2(away.X, away.Z) + math.sin(now + critter.Phase) * 0.3
				speed = 9
				critter.Moving = true
				critter.Timer = 1.2
			elseif critter.Timer <= 0 then
				critter.Moving = not critter.Moving
				critter.Timer = if critter.Moving then rng:NextNumber(1, 2.5) else rng:NextNumber(3, 8)
				critter.Heading += rng:NextNumber(-1, 1)
			end
			if critter.Moving then
				speed = math.max(speed, 2.4)
				if not walkStep(critter, speed, dt) then
					speed = 0
				end
			end
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			local base = CFrame.lookAt(critter.Pos, critter.Pos + look)
			if critter.Body then
				poseBody(critter, base, dt, speed, if speed > 5 then "Flee" else "Run", parts, frames)
				continue
			end
			local gait = if speed > 0 then now * (if speed > 5 then 14 else 7) + critter.Phase else 0
			local bob = if speed > 0 then math.abs(math.sin(gait)) * 0.12 else 0
			local body = base * CFrame.new(0, 1.9 + bob, 0)
			local graze = if speed == 0 then 0.9 + math.sin(now * 0.8 + critter.Phase) * 0.1 else 0.05
			local head = body * CFrame.new(0, 0.35, -1.3) * CFrame.Angles(-graze, 0, 0) * CFrame.new(0, 0.1, -0.45)
			table.insert(parts, critter.Parts[1])
			table.insert(frames, body)
			table.insert(parts, critter.Parts[2])
			table.insert(frames, head)
			table.insert(parts, critter.Parts[3])
			table.insert(frames, head * CFrame.new(-0.22, 0.55, 0.25) * CFrame.Angles(0.5, 0, -0.2))
			table.insert(parts, critter.Parts[4])
			table.insert(frames, head * CFrame.new(0.22, 0.55, 0.25) * CFrame.Angles(0.5, 0, 0.2))
			for k = 0, 3 do
				local sx = if k % 2 == 0 then -0.42 else 0.42
				local sz = if k < 2 then -0.95 else 0.95
				local swing = if speed > 0 then math.sin(gait + (if (k == 0 or k == 3) then 0 else math.pi)) * 0.45 else 0
				table.insert(parts, critter.Parts[5 + k])
				table.insert(frames, body * CFrame.new(sx, -0.55, sz) * CFrame.Angles(swing, 0, 0) * CFrame.new(0, -0.6, 0))
			end
		elseif kind == "Bat" then
			-- a low erratic flutter round the hero's area
			critter.Heading += (math.sin(now * 2.3 + critter.Phase) + math.sin(now * 5.1 + critter.Phase * 2) * 0.6) * dt * 2.4
			critter.Pos += Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading)) * 13 * dt
			local pos = critter.Pos + Vector3.new(0, critter.Height + math.sin(now * 3 + critter.Phase) * 1.5, 0)
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			poseBird(critter.Bird, CFrame.lookAt(pos, pos + look), math.sin(now * 17 + critter.Phase) * 0.9, 0, parts, frames)
		else
			-- fliers wander: a smooth turn, a bob
			local erratic = if kind == "Moth" then math.sin(now * 4.7 + critter.Phase * 2) * 2.2 else 0
			critter.Heading += (math.sin(now * 0.7 + critter.Phase) * 1.4 + erratic) * dt
			local speed = if kind == "Butterfly" then 4 elseif kind == "Moth" then 3.4 elseif kind == "Firefly" then 1.2 else 2.4
			critter.Pos += Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading)) * speed * dt
			local bobRate = if kind == "Butterfly" or kind == "Moth" then 3 else 1.3
			local bob = math.sin(now * bobRate + critter.Phase) * 0.6
			local pos = critter.Pos + Vector3.new(0, critter.Height + bob, 0)
			local look = Vector3.new(math.sin(critter.Heading), 0, math.cos(critter.Heading))
			local cf = CFrame.lookAt(pos, pos + look)
			if critter.Body then
				-- flutter bursts and glides (moths flap without a break)
				local flapping = if kind == "Moth" then 4 else 4 * math.clamp(0.5 + math.sin(now * 0.9 + critter.Phase) * 0.8, 0, 1)
				poseBody(critter, cf, dt, flapping, "Fly", parts, frames)
				continue
			end
			if kind == "Butterfly" or kind == "Moth" then
				local flap = math.sin(now * (if kind == "Moth" then 30 else 22) + critter.Phase) * 1.1
				table.insert(parts, critter.Parts[1])
				table.insert(frames, cf * CFrame.Angles(0, 0, flap) * CFrame.new(-0.24, 0, 0))
				table.insert(parts, critter.Parts[2])
				table.insert(frames, cf * CFrame.Angles(0, 0, -flap) * CFrame.new(0.24, 0, 0))
			else
				if kind == "Firefly" then
					-- a slow pulse: on for a beat, dark for a while
					local pulse = math.max(0, math.sin(now * 1.6 + critter.Phase * 3))
					critter.Parts[1].Transparency = 1 - pulse ^ 2 * 0.95
				end
				table.insert(parts, critter.Parts[1])
				table.insert(frames, cf)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Water: fish and shimmer
----------------------------------------------------------------------------------------------------

-- The zone's water surfaces (Water fills below the floor; waterfall sheets are skipped), world space.
local function collectWaters(data: any): { any }
	local out = {}
	local origin = state.Origin
	for _, fill in (if type(data.Terrain) == "table" then data.Terrain else {}) do
		if type(fill) == "table" and fill.Material == "Water" and typeof(fill.Center) == "Vector3" and fill.Center.Y < (tonumber(data.FloorY) or 0) - 2 then
			local center = origin + fill.Center
			if fill.Shape == "Cylinder" and tonumber(fill.Radius) then
				local h = tonumber(fill.Height) or 4
				table.insert(out, { Kind = "Disc", Center = center, Top = center.Y + h / 2, Radius = fill.Radius })
			elseif fill.Shape == "Block" and typeof(fill.Size) == "Vector3" then
				table.insert(out, { Kind = "Strip", Center = center, Top = center.Y + fill.Size.Y / 2, Size = fill.Size, Yaw = math.rad(tonumber(fill.Yaw) or 0) })
			end
		end
	end
	return out
end

local function makeFish(water: any, colors: { Color3 }): any
	local color = colors[rng:NextInteger(1, #colors)]
	local s = rng:NextNumber(0.8, 1.2)
	local body = part({ Name = "Fish", Size = Vector3.new(0.45, 0.3, 1.4) * s, Color = color, Transparency = 0.1 })
	local tail = part({ Name = "FishTail", Size = Vector3.new(0.05, 0.4, 0.5) * s, Color = color:Lerp(rgb(0, 0, 0), 0.15), Transparency = 0.1 })
	local fish = { Water = water, Body = body, Tail = tail, Size = s, Phase = rng:NextNumber(0, math.pi * 2), Speed = rng:NextNumber(0.25, 0.55) }
	if water.Kind == "Disc" then
		fish.Orbit = water.Radius * rng:NextNumber(0.3, 0.7)
		fish.Dir = if rng:NextNumber() < 0.5 then 1 else -1
	else
		fish.Lane = rng:NextNumber(-0.25, 0.25) * water.Size.X
	end
	return fish
end

local function updateWater(focus: Vector3, now: number, slow: boolean, parts: { BasePart }, frames: { CFrame })
	local info = state.Info
	if slow then
		-- a lower graphics preset trims the fish already swimming
		local fishCap = math.floor(FISH_MAX * math.min(state.Scale, 1))
		while #state.Fish > fishCap do
			local fish = table.remove(state.Fish)
			fish.Body:Destroy()
			fish.Tail:Destroy()
		end
		-- which waters are near: fish for them (up to FISH_MAX), a glint plate each
		for _, water in state.Waters do
			local d = (horizontal(water.Center - focus)).Magnitude
			local nearFish = info.Fish and d < FISH_RADIUS
			if nearFish and not water.Fished then
				water.Fished = true
				local count = if water.Kind == "Disc" then math.clamp(math.floor(water.Radius / 5), 2, 5) else 2
				for _ = 1, count do
					if #state.Fish < math.floor(FISH_MAX * math.min(state.Scale, 1)) then
						table.insert(state.Fish, makeFish(water, info.Fish))
					end
				end
			elseif not nearFish and water.Fished then
				water.Fished = false
				for i = #state.Fish, 1, -1 do
					local fish = state.Fish[i]
					if fish.Water == water then
						fish.Body:Destroy()
						fish.Tail:Destroy()
						table.remove(state.Fish, i)
					end
				end
			end
			local glint = state.Glints[water]
			if d < SHIMMER_RADIUS and not glint then
				local plate: BasePart
				local area: number
				if water.Kind == "Disc" then
					plate = part({ Name = "WaterGlint", Size = Vector3.new(water.Radius * 1.6, 0.2, water.Radius * 1.6), Transparency = 1, CFrame = CFrame.new(water.Center.X, water.Top + 0.15, water.Center.Z) })
					area = math.pi * water.Radius * water.Radius
				else
					plate = part({ Name = "WaterGlint", Size = Vector3.new(water.Size.X * 0.8, 0.2, water.Size.Z * 0.9), Transparency = 1, CFrame = CFrame.new(water.Center.X, water.Top + 0.15, water.Center.Z) * CFrame.Angles(0, water.Yaw, 0) })
					area = water.Size.X * water.Size.Z
				end
				local emitter = Instance.new("ParticleEmitter")
				emitter.Texture = TEX_GLINT
				emitter.LightEmission = 1
				emitter.LightInfluence = 0
				emitter.Brightness = 1.6
				emitter.Size = seq(0, 0, 0.5, 0.55, 1, 0)
				emitter.Transparency = seq(0, 0.1, 1, 0.3)
				emitter.Lifetime = NumberRange.new(0.5, 1.1)
				emitter.Speed = NumberRange.new(0)
				emitter.Rotation = NumberRange.new(0, 360)
				emitter:SetAttribute("BaseRate", math.clamp(area / 70, 2, 26))
				emitter.Parent = plate
				glint = { Part = plate, Emitter = emitter }
				state.Glints[water] = glint
			elseif d >= SHIMMER_RADIUS + 20 and glint then
				glint.Part:Destroy()
				state.Glints[water] = nil
				glint = nil
			end
			if glint then
				local night = state.Night
				glint.Emitter.Rate = (glint.Emitter:GetAttribute("BaseRate") or 4) * (1 - 0.5 * night)
				glint.Emitter.Color = ColorSequence.new(info.Glint.Day:Lerp(info.Glint.Night, night))
			end
		end
	end
	for _, fish in state.Fish do
		local water = fish.Water
		local y = water.Top - 0.9
		local pos: Vector3
		local look: Vector3
		if water.Kind == "Disc" then
			local a = now * fish.Speed * fish.Dir + fish.Phase
			local r = fish.Orbit + math.sin(now * 0.3 + fish.Phase) * 1.5
			pos = Vector3.new(water.Center.X + math.cos(a) * r, y, water.Center.Z + math.sin(a) * r)
			look = Vector3.new(-math.sin(a), 0, math.cos(a)) * fish.Dir
		else
			local half = water.Size.Z * 0.42
			local u = math.sin(now * fish.Speed * 0.35 + fish.Phase) -- back and forth along the channel
			local along = Vector3.new(math.sin(water.Yaw), 0, math.cos(water.Yaw))
			local across = Vector3.new(along.Z, 0, -along.X)
			pos = Vector3.new(water.Center.X, y, water.Center.Z) + along * u * half + across * fish.Lane
			look = along * (if math.cos(now * fish.Speed * 0.35 + fish.Phase) >= 0 then 1 else -1)
		end
		local wiggle = math.sin(now * 9 + fish.Phase) * 0.25
		local cf = CFrame.lookAt(pos, pos + look) * CFrame.Angles(0, wiggle * 0.3, 0)
		table.insert(parts, fish.Body)
		table.insert(frames, cf)
		table.insert(parts, fish.Tail)
		table.insert(frames, cf * CFrame.new(0, 0, 0.8 * fish.Size) * CFrame.Angles(0, wiggle, 0) * CFrame.new(0, 0, 0.2 * fish.Size))
	end
end


----------------------------------------------------------------------------------------------------
-- Sway
----------------------------------------------------------------------------------------------------

local function indexSway(instance: Instance)
	if not instance:IsA("BasePart") then
		return
	end
	local rule = SWAY[instance.Name]
	if not rule or state.Sway[instance] then
		return
	end
	local base = instance.CFrame
	local entry: any = { Base = base, Kind = rule[1], Amp = rule[2] }
	if rule[1] == "Bend" then
		entry.Height = math.clamp(base.Position.Y - state.FloorY, 0, 26)
		if entry.Height < 0.5 then
			return
		end
	elseif rule[1] == "Hang" then
		local anchorName = rule[3]
		if anchorName then
			-- the nearest sibling hinge (a banner's bar); its long axis (a Cylinder rod's X) is the swing axis
			local best, bestD = nil, math.huge
			local parent = instance.Parent
			if parent then
				for _, sibling in parent:GetChildren() do
					if sibling.Name == anchorName and sibling:IsA("BasePart") then
						local d = (sibling.Position - base.Position).Magnitude
						if d < bestD then
							best, bestD = sibling, d
						end
					end
				end
			end
			if not best or bestD > 12 then
				return
			end
			entry.Pivot = best.Position
			entry.Axis = best.CFrame.RightVector
			entry.Key = best
		else
			entry.Pivot = (base * CFrame.new(0, instance.Size.Y / 2, 0)).Position
			entry.Axis = base.RightVector
		end
	end
	state.Sway[instance] = entry
end

local function unindexSway()
	for p, entry in state.Sway do
		if p.Parent then
			p.CFrame = entry.Base
		end
	end
	table.clear(state.Sway)
	table.clear(state.SwayActive)
	for _, conn in state.SwayConns do
		conn:Disconnect()
	end
	table.clear(state.SwayConns)
end

local function zoneFolder(zone: string): Instance?
	local world = workspace:FindFirstChild("World")
	return world and world:FindFirstChild(zone)
end

local function watchZoneFolder(zone: string)
	local folder = zoneFolder(zone)
	if not folder then
		return false
	end
	for _, name in { "Decor", "Tall", "Dress" } do
		local sub = folder:FindFirstChild(name)
		if sub then
			for _, d in sub:GetDescendants() do
				indexSway(d)
			end
			table.insert(state.SwayConns, sub.DescendantAdded:Connect(function(d)
				-- a streamed-in dress model's parts arrive with it; index after its siblings exist (banner hinges)
				task.defer(indexSway, d)
			end))
			table.insert(state.SwayConns, sub.DescendantRemoving:Connect(function(d)
				state.Sway[d :: any] = nil
			end))
		end
	end
	return true
end

local function pickSway(focus: Vector3)
	local active = state.SwayActive
	local keep = {}
	for p, entry in state.Sway do
		if p.Parent then
			local d = (horizontal(entry.Base.Position - focus)).Magnitude
			if d < SWAY_RADIUS then
				table.insert(keep, { p, d })
			end
		end
	end
	local foliage = player:GetAttribute("Gfx_Foliage") -- settings window: Foliage Density scales the sway budget
	local swayMax = math.floor(SWAY_MAX * state.Scale * (if typeof(foliage) == "number" then math.clamp(foliage, 0, 1) else 1))
	if #keep > swayMax then
		table.sort(keep, function(a, b)
			return a[2] < b[2]
		end)
	end
	local chosen = {}
	for i = 1, math.min(#keep, swayMax) do
		chosen[keep[i][1]] = true
	end
	-- the ones that leave the set go back to rest
	for _, p in active do
		if not chosen[p] and p.Parent and state.Sway[p] then
			p.CFrame = state.Sway[p].Base
		end
	end
	table.clear(active)
	for p in chosen do
		table.insert(active, p)
	end
end

local swayFrame = 0

-- Half the swaying parts each frame (30 Hz each at 60 fps: plenty for wind, half the cost).
local function updateSway(now: number, parts: { BasePart }, frames: { CFrame })
	swayFrame += 1
	local wind = Weather.Wind()
	local strength = 0.5 + wind.Magnitude * 1.1
	local dir = if wind.Magnitude > 1e-3 then wind.Unit else Vector3.new(1, 0, 0)
	local axis = Vector3.new(dir.Z, 0, -dir.X) -- tips lean downwind
	local parity = swayFrame % 2
	for i, p in state.SwayActive do
		if i % 2 ~= parity then
			continue
		end
		local entry = state.Sway[p]
		if entry and p.Parent then
			local base = entry.Base
			local pos = if entry.Pivot then entry.Pivot else base.Position
			local phase = pos:Dot(dir) * 0.08
			local gust = math.sin(now * 1.7 - phase) * 0.7 + math.sin(now * 2.9 - phase * 1.3 + 1.1) * 0.3
			local kind = entry.Kind
			local cf: CFrame
			if kind == "Bend" then
				-- shift downwind by height: neighbours move together, a little flutter on top
				local lean = entry.Amp * entry.Height * strength * (0.45 + 0.55 * gust)
				local flutter = math.sin(now * 4.3 + phase * 7) * 0.012 * strength
				cf = (base + dir * lean) * CFrame.Angles(flutter, 0, flutter * 0.7)
			elseif kind == "Base" then
				local angle = entry.Amp * strength * (0.35 + 0.65 * gust)
				local pivot = (base * CFrame.new(0, -p.Size.Y / 2, 0)).Position
				cf = CFrame.new(pivot) * CFrame.fromAxisAngle(axis, angle) * CFrame.new(-pivot) * base
			else -- Hang
				local pivot = entry.Pivot
				local hingeAxis = entry.Axis
				-- blow out of the plane downwind, with a ripple
				local angle = entry.Amp * strength * (0.2 + 0.8 * gust) + math.sin(now * 5.2 + phase * 5) * 0.02 * strength
				local twist = math.sin(now * 1.1 + phase) * entry.Amp * 0.25
				cf = CFrame.new(pivot) * CFrame.fromAxisAngle(hingeAxis, angle) * CFrame.Angles(0, twist, 0) * CFrame.new(-pivot) * base
			end
			table.insert(parts, p)
			table.insert(frames, cf)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Footstep dust
----------------------------------------------------------------------------------------------------

local function dustEmitter(): ParticleEmitter?
	if state.DustEmitter and state.DustEmitter.Parent then
		return state.DustEmitter
	end
	local plate = part({ Name = "FootDust", Size = Vector3.new(1.2, 0.2, 1.2), Transparency = 1 })
	local e = Instance.new("ParticleEmitter")
	e.Texture = TEX_SMOKE
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	e.FlipbookMode = Enum.ParticleFlipbookMode.OneShot
	e.Rate = 0
	e.LightEmission = 0
	e.LightInfluence = 1
	e.Size = seq(0, 0.8, 1, 2.4)
	e.Transparency = seq(0, 0.45, 1, 1)
	e.Lifetime = NumberRange.new(0.5, 0.8)
	e.Speed = NumberRange.new(1, 2.5)
	e.SpreadAngle = Vector2.new(70, 70)
	e.EmissionDirection = Enum.NormalId.Top
	e.Acceleration = Vector3.new(0, -1, 0)
	e.Drag = 3
	e.Rotation = NumberRange.new(0, 360)
	e.Color = ColorSequence.new(state.Info.Dust)
	e.Parent = plate
	state.DustPart = plate
	state.DustEmitter = e
	return e
end

local function updateDust(focus: Vector3, now: number)
	local dt = now - state.LastDust
	if dt < 0.1 then
		return
	end
	state.LastDust = now
	local emitter = dustEmitter()
	local plate = state.DustPart
	if not emitter or not plate then
		return
	end
	local seen = {}
	local function consider(model: Model, owner: Player?)
		local root = model:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then
			return
		end
		seen[model] = true
		local pos = root.Position
		if (horizontal(pos - focus)).Magnitude > DUST_RADIUS then
			state.Walkers[model] = nil
			return
		end
		local walker = state.Walkers[model]
		if not walker then
			state.Walkers[model] = { Last = pos, Next = now }
			return
		end
		local speed = (horizontal(pos - walker.Last)).Magnitude / dt
		walker.Last = pos
		if speed < DUST_SPEED or now < walker.Next then
			return
		end
		if owner and owner:GetAttribute("Mounted") == true then
			return
		end
		if model:GetAttribute("Dead") == true then
			return
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.FloorMaterial == Enum.Material.Air then
			return
		end
		if humanoid and humanoid.FloorMaterial == Enum.Material.Water then
			return
		end
		walker.Next = now + DUST_GAP
		local feet = Vector3.new(pos.X, state.FloorY + 0.3, pos.Z)
		plate.CFrame = CFrame.new(feet)
		emitter:Emit(if speed > 14 then 3 else 2)
	end
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character then
			consider(character, other)
		end
	end
	local trials = workspace:FindFirstChild("Trials")
	local mobs = trials and trials:FindFirstChild("Mobs")
	if mobs then
		for _, mob in mobs:GetChildren() do
			if mob:IsA("Model") and mob:GetAttribute("World") then
				consider(mob, nil)
			end
		end
	end
	for model in state.Walkers do
		if not seen[model] then
			state.Walkers[model] = nil
		end
	end
end


----------------------------------------------------------------------------------------------------
-- Drift (zone particles Weather doesn't draw) and chimney smoke
----------------------------------------------------------------------------------------------------

local function driftEmitter(): ParticleEmitter
	if state.DriftEmitter and state.DriftEmitter.Parent then
		return state.DriftEmitter
	end
	local plate = part({ Name = "Drift", Size = Vector3.new(110, 1, 110), Transparency = 1 })
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	e.Texture = TEX_DOT
	e.Shape = Enum.ParticleEmitterShape.Box
	e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
	e.EmissionDirection = Enum.NormalId.Top
	e.Speed = NumberRange.new(0.2, 0.8)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Drag = 0.8
	e.LightInfluence = 0.6
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-90, 90)
	e.Parent = plate
	state.Drift = plate
	state.DriftEmitter = e
	return e
end

local function updateDrift(focus: Vector3)
	local info = state.Info
	local spec = info.Drift
	local name = spec and (if state.Night > 0.55 then spec.Night else spec.Day)
	local d = name and DRIFT[name]
	if not d then
		if state.DriftEmitter then
			state.DriftEmitter.Rate = 0
		end
		return
	end
	local e = driftEmitter()
	if e:GetAttribute("Kind") ~= name then
		e:SetAttribute("Kind", name)
		local colors = {}
		for i, c in d.Colors do
			table.insert(colors, ColorSequenceKeypoint.new((i - 1) / math.max(#d.Colors - 1, 1), c))
		end
		e.Color = ColorSequence.new(colors)
		e.Lifetime = NumberRange.new(d.Life * 0.7, d.Life)
		e.LightEmission = d.Emission
		e.Brightness = if d.Glow then 2 else 1
		e.LightInfluence = if d.Glow then 0 else 0.6
		if d.Glow then
			e.Texture = TEX_SPARKLE
			e.Size = seq(0, 0, 0.15, d.Size, 0.3, d.Size * 0.2, 0.5, d.Size, 0.7, d.Size * 0.15, 0.85, d.Size, 1, 0)
			e.Transparency = seq(0, 0.1, 1, 0.3)
		else
			e.Texture = TEX_DOT
			e.Size = seq(0, d.Size, 1, d.Size * 0.8)
			e.Transparency = seq(0, 1, 0.12, 0.15, 0.85, 0.25, 1, 1)
		end
	end
	-- calm weather only (a squall or a sandstorm sweeps it away), the settings' Weather density, the budget
	local current, intensity = Weather.State(state.Zone)
	local calm = 1
	if info.Calm and not info.Calm[current] then
		calm = 1 - intensity
	end
	local density = player:GetAttribute("Gfx_Weather")
	local w = if typeof(density) == "number" then math.clamp(density, 0, 1) else 1
	local phase = if state.Night > 0.55 then math.clamp((state.Night - 0.55) / 0.35, 0, 1) else math.clamp(1 - state.Night / 0.5, 0, 1)
	e.Rate = d.Rate * calm * w * phase * math.min(state.Scale, 1)
	local wind = Weather.Wind()
	e.Acceleration = Vector3.new(wind.X * 0.8, d.Fall, wind.Z * 0.8)
	if state.Drift then
		state.Drift.CFrame = CFrame.new(focus.X, state.FloorY + (if d.Glow then 2.5 else 9), focus.Z)
	end
end

local function findSmokeSources(zone: string)
	table.clear(state.SmokeSources)
	local names = state.Info.Smoke
	local folder = zoneFolder(zone)
	if not names or not folder then
		return
	end
	for _, sub in { "Decor", "Tall", "Dress" } do
		local f = folder:FindFirstChild(sub)
		if f then
			for _, d in f:GetDescendants() do
				if d:IsA("BasePart") and names[d.Name] then
					table.insert(state.SmokeSources, d)
				end
			end
		end
	end
end

local function smokeAt(source: BasePart, color: Color3): BasePart
	local top = source.CFrame * CFrame.new(0, source.Size.Y / 2 + 0.5, 0)
	local plate = part({ Name = "ChimneySmoke", Size = Vector3.new(math.min(source.Size.X, 3), 0.2, math.min(source.Size.Z, 3)), Transparency = 1, CFrame = CFrame.new(top.Position) })
	local e = Instance.new("ParticleEmitter")
	e.Texture = TEX_SMOKE
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4
	e.FlipbookMode = Enum.ParticleFlipbookMode.Loop
	e.Color = ColorSequence.new(color, color:Lerp(rgb(150, 150, 150), 0.4))
	e.LightEmission = 0
	e.LightInfluence = 1
	e.Size = seq(0, 2, 1, 7)
	e.Transparency = seq(0, 1, 0.12, 0.55, 0.6, 0.7, 1, 1)
	e.Lifetime = NumberRange.new(5, 7)
	e.Speed = NumberRange.new(3, 4.5)
	e.SpreadAngle = Vector2.new(8, 8)
	e.EmissionDirection = Enum.NormalId.Top
	e.Drag = 0.4
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-20, 20)
	e.Rate = 2.2
	e.Parent = plate
	return plate
end

local function updateSmoke(focus: Vector3)
	local names = state.Info.Smoke
	if not names then
		return
	end
	if #state.SmokeSources == 0 and state.Zone then
		findSmokeSources(state.Zone)
	end
	local near = {}
	for _, source in state.SmokeSources do
		if source.Parent then
			local d = (horizontal(source.Position - focus)).Magnitude
			if d < SMOKE_RADIUS then
				table.insert(near, { source, d })
			end
		end
	end
	table.sort(near, function(a, b)
		return a[2] < b[2]
	end)
	local want = {}
	for i = 1, math.min(#near, math.max(1, math.floor(SMOKE_MAX * state.Scale + 0.5))) do
		want[near[i][1]] = true
	end
	for source, plate in state.Smokes do
		if not want[source] then
			plate:Destroy()
			state.Smokes[source] = nil
		end
	end
	local wind = Weather.Wind()
	for source in want do
		local plate = state.Smokes[source]
		if not plate then
			plate = smokeAt(source, names[source.Name])
			state.Smokes[source] = plate
		end
		local e = plate:FindFirstChildOfClass("ParticleEmitter")
		if e then
			e.Acceleration = Vector3.new(wind.X * 2.5, 0.2, wind.Z * 2.5)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------------

local function lifeScale(): number
	return LIFE_SCALE[player:GetAttribute("Gfx_Quality") :: any] or 1
end

local function clearBirds()
	for _, flock in state.Flocks do
		for _, bird in flock.Birds do
			destroyBird(bird)
		end
	end
	table.clear(state.Flocks)
	for _, bird in state.Circlers do
		destroyBird(bird)
	end
	table.clear(state.Circlers)
	state.CircleKey = ""
	if state.GroundFlock then
		for _, bird in state.GroundFlock.Birds do
			destroyBird(bird)
		end
	end
	state.GroundFlock = nil
end

local function teardown()
	unindexSway()
	state.SwayWatched = false
	if state.Folder then
		state.Folder:Destroy()
	end
	state.Folder = nil
	state.Zone = nil
	state.Info = nil
	table.clear(state.Flocks)
	table.clear(state.Circlers)
	state.CircleKey = ""
	state.CircleCenter = nil
	state.GroundFlock = nil
	table.clear(state.Critters)
	table.clear(state.Waters)
	table.clear(state.Fish)
	table.clear(state.Glints)
	table.clear(state.Walkers)
	table.clear(state.SmokeSources)
	table.clear(state.Smokes)
	state.Drift = nil
	state.DriftEmitter = nil
	state.DustPart = nil
	state.DustEmitter = nil
end

local function build(zone: string)
	teardown()
	local info = ZONES[zone]
	if not info then
		return
	end
	local data = MapKit and MapKit.ZoneData(zone)
	if type(data) ~= "table" then
		return
	end
	state.Zone = zone
	state.Info = info
	state.Origin = MapKit.Origin(zone)
	state.FloorY = state.Origin.Y + (tonumber(data.FloorY) or 0)
	state.Scale = lifeScale()
	state.NextFlock = os.clock() + rng:NextNumber(3, 8)
	state.NextGround = os.clock() + rng:NextNumber(2, 5)
	local folder = Instance.new("Folder")
	folder.Name = "PantheonAmbientLife"
	folder.Parent = workspace
	state.Folder = folder
	state.Waters = collectWaters(data)
	state.Safe = {}
	for _, safe in (if type(data.SafeZones) == "table" then data.SafeZones else {}) do
		if typeof(safe.Center) == "Vector3" and tonumber(safe.Radius) then
			table.insert(state.Safe, { Vector3.new(state.Origin.X + safe.Center.X, 0, state.Origin.Z + safe.Center.Z), safe.Radius })
		end
	end
	state.SwayWatched = watchZoneFolder(zone)
end

local function step(dt: number)
	-- settings window: Ambient Life off (GraphicsSettings attribute Gfx_AmbientLife) tears it all down
	local zone = if Weather.Active() and player:GetAttribute("Gfx_AmbientLife") ~= false then player:GetAttribute("OnlineZone") else nil
	if typeof(zone) ~= "string" then
		zone = nil
	end
	if zone ~= state.Zone then
		if zone then
			build(zone :: string)
		else
			teardown()
		end
	end
	if not state.Zone or not state.Info then
		return
	end
	local focus = Weather.Focus()
	if not focus then
		return
	end
	local started = os.clock()
	local now = started
	local slow = now - state.LastSlow > 1
	if slow then
		state.LastSlow = now
		state.Night = Weather.Clock().Night or 0
		local scale = lifeScale()
		if scale ~= state.Scale then
			-- the preset changed: rebuild the flocks at the new size (critters and sway follow on their own)
			state.Scale = scale
			clearBirds()
		end
		if not state.SwayWatched then
			state.SwayWatched = watchZoneFolder(state.Zone)
		end
		pickSway(focus)
		updateSmoke(focus)
	end
	local parts: { BasePart } = {}
	local frames: { CFrame } = {}
	updateFlocks(focus, now, parts, frames)
	updateGround(focus, now, math.min(dt, 0.1), parts, frames)
	updateCritters(focus, now, math.min(dt, 0.1), parts, frames)
	updateWater(focus, now, slow, parts, frames)
	updateSway(now, parts, frames)
	if #parts > 0 then
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	state.Moved = #parts
	updateDrift(focus)
	updateDust(focus, now)
	state.StepMs = state.StepMs * 0.95 + (os.clock() - started) * 1000 * 0.05
end

function AmbientLife.Startle(position: Vector3, radius: number?)
	if typeof(position) ~= "Vector3" then
		return
	end
	if #startles >= MAX_STARTLES then
		table.remove(startles, 1)
	end
	table.insert(startles, { Pos = position, Radius = math.clamp(tonumber(radius) or 30, 4, 90), Until = os.clock() + STARTLE_TIME })
end

function AmbientLife.Stats(): any
	local folder = state.Folder
	local ground = state.GroundFlock
	return {
		Zone = state.Zone,
		Scale = state.Scale,
		Parts = if folder then #folder:GetDescendants() else 0,
		Moved = state.Moved,
		StepMs = math.floor(state.StepMs * 1000) / 1000,
		Flocks = #state.Flocks,
		Circlers = #state.Circlers,
		Ground = if ground then ground.Mode .. ":" .. #ground.Birds else "none",
		Critters = #state.Critters,
		Fish = #state.Fish,
		Sway = #state.SwayActive,
		SwayIndexed = (function()
			local n = 0
			for _ in state.Sway do
				n += 1
			end
			return n
		end)(),
		Smoke = #state.SmokeSources,
		Night = state.Night,
	}
end

local started = false

function AmbientLife.Start()
	if started then
		return
	end
	started = true
	local okW, weather = pcall(require, script.Parent:WaitForChild("Weather"))
	local okM, mapKit = pcall(require, script.Parent:WaitForChild("MapKit"))
	if not okW or type(weather) ~= "table" or not okM or type(mapKit) ~= "table" then
		warn("[AmbientLife] needs Weather and MapKit:", weather, mapKit)
		return
	end
	Weather = weather
	MapKit = mapKit
	local failures = 0
	RunService.RenderStepped:Connect(function(dt)
		if failures > 5 then
			return
		end
		local ok, err = pcall(step, dt)
		if not ok then
			failures += 1
			warn("[AmbientLife] step:", err)
			if failures > 5 then
				warn("[AmbientLife] stopped after repeated errors")
				pcall(teardown)
			end
		end
	end)
	-- Studio debug: read the counts from the command bar / MCP (a BindableFunction under PlayerScripts)
	if RunService:IsStudio() then
		local probe = Instance.new("BindableFunction")
		probe.Name = "AmbientLifeStats"
		probe.OnInvoke = AmbientLife.Stats
		probe.Parent = script.Parent
	end
end

return AmbientLife
