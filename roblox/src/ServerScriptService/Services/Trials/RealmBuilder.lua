-- Shared helpers for the Trials world (roblox/TRIALS.md "Architecture"): the Workspace.Trials root, the necropolis
-- palette, the door/gate reward-kind colours and the procedural props (braziers, obelisks, palms, the shop stall,
-- the fountain, the Aspect shrine, the warden's throne).
--
-- Wave 3: rooms are no longer built one at a time here. A run is one connected dungeon built by DungeonBuilder from a
-- layout module (Shared/Trials/Dungeons/<Realm>_<Name>.lua); DungeonBuilder uses these props for layout Markers
-- and Lights the realm's kit doesn't have meshes for, and for its greybox fallback. The old per-room templates and
-- RealmBuilder.Build / OpenDoors are retired.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local settings = Config.Trials

local RealmBuilder = {}

RealmBuilder.CollisionTag = "TrialsCollision"

local FLOOR_Y = settings.FloorY

-- The necropolis palette (kept well under the bloom threshold: bright sand blows out at the top-down camera).
local Palette = table.freeze({
	Sand = Color3.fromRGB(150, 118, 78),
	SandDark = Color3.fromRGB(128, 98, 62),
	Sandstone = Color3.fromRGB(176, 136, 86),
	SandstoneDark = Color3.fromRGB(118, 84, 50),
	Gold = Color3.fromRGB(214, 162, 52),
	Lapis = Color3.fromRGB(38, 72, 168),
	Glyph = Color3.fromRGB(104, 66, 36),
	Flame = Color3.fromRGB(255, 138, 40),
	Water = Color3.fromRGB(70, 170, 220),
	Palm = Color3.fromRGB(70, 140, 60),
	Trunk = Color3.fromRGB(120, 86, 52),
	Bronze = Color3.fromRGB(122, 86, 44),
})
RealmBuilder.Palette = Palette

RealmBuilder.KindColors = table.freeze({
	Boon = Color3.fromRGB(255, 176, 60),
	Obols = Color3.fromRGB(250, 228, 120),
	Heal = Color3.fromRGB(110, 230, 120),
	Shop = Color3.fromRGB(90, 200, 255),
	Fountain = Color3.fromRGB(110, 230, 120), -- heals, like Heal
	Shrine = Color3.fromRGB(255, 176, 60), -- an Aspect offer, like Boon
	Elite = Color3.fromRGB(230, 60, 60),
	Boss = Color3.fromRGB(170, 80, 255),
})

----------------------------------------------------------------------------------------------------
-- Parts
----------------------------------------------------------------------------------------------------

function RealmBuilder.MakePart(props: { [string]: any }, parent: Instance?, class: string?): BasePart
	local part = Instance.new(class or "Part") :: BasePart
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for k, value in props do
		(part :: any)[k] = value
	end
	part.Parent = parent
	return part
end

-- Cosmetic only: never collides, is never hit by a query or a touch.
function RealmBuilder.MakeDecor(props: { [string]: any }, parent: Instance?, class: string?): BasePart
	local castShadow = props.CastShadow == true
	props.CastShadow = nil
	local part = RealmBuilder.MakePart(props, nil, class)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = castShadow
	part.Parent = parent
	return part
end

function RealmBuilder.AddLight(part: Instance, color: Color3, range: number, brightness: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false
	light.Parent = part
	return light
end

local makeDecor = RealmBuilder.MakeDecor
local addLight = RealmBuilder.AddLight

-- Workspace.Trials (Main.server creates it at start; this is the fallback).
function RealmBuilder.GetRoot(): Folder
	local root = workspace:FindFirstChild("Trials")
	if not root then
		root = Instance.new("Folder")
		root.Name = "Trials"
		root.Parent = workspace
	end
	return root :: Folder
end

----------------------------------------------------------------------------------------------------
-- Props (positions are world space on the floor; `cf` carries the yaw)
----------------------------------------------------------------------------------------------------

-- A gilded brazier standing on the floor at `at`, its flame `scale` x 3.5 studs up. `light` false: no PointLight.
function RealmBuilder.Brazier(at: Vector3, scale: number, parent: Instance, light: boolean?)
	local p = Palette
	makeDecor({
		Name = "BrazierStand",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(2.2 * scale, 1.1 * scale, 1.1 * scale),
		CFrame = CFrame.new(at + Vector3.new(0, 1.1 * scale, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Metal,
		Color = p.Gold,
	}, parent)
	makeDecor({
		Name = "BrazierBowl",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.8 * scale, 2.6 * scale, 2.6 * scale),
		CFrame = CFrame.new(at + Vector3.new(0, 2.5 * scale, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Metal,
		Color = p.SandstoneDark,
	}, parent)
	local flame = makeDecor({
		Name = "BrazierFlame",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1.7, 2.2, 1.7) * scale,
		CFrame = CFrame.new(at + Vector3.new(0, 3.5 * scale, 0)),
		Material = Enum.Material.Neon,
		Color = p.Flame,
	}, parent)
	makeDecor({
		Name = "BrazierCore",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1, 1.3, 1) * scale,
		CFrame = CFrame.new(at + Vector3.new(0, 3.8 * scale, 0)),
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 226, 140),
	}, parent)
	if light ~= false then
		addLight(flame, p.Flame, 24, 2.2)
	end
	return flame
end

function RealmBuilder.Obelisk(at: Vector3, height: number, parent: Instance)
	local p = Palette
	makeDecor({ Name = "ObeliskBase", Size = Vector3.new(4.4, 1.6, 4.4), CFrame = CFrame.new(at + Vector3.new(0, 0.8, 0)), Material = Enum.Material.Sandstone, Color = p.SandstoneDark, CastShadow = true }, parent)
	makeDecor({ Name = "Obelisk", Size = Vector3.new(2.6, height, 2.6), CFrame = CFrame.new(at + Vector3.new(0, 1.6 + height / 2, 0)), Material = Enum.Material.Sandstone, Color = p.Sandstone, CastShadow = true }, parent)
	makeDecor({ Name = "ObeliskGlyphs", Size = Vector3.new(1.2, height * 0.7, 2.7), CFrame = CFrame.new(at + Vector3.new(0, 1.6 + height * 0.45, 0)), Material = Enum.Material.SmoothPlastic, Color = p.Glyph }, parent)
	makeDecor({ Name = "ObeliskCap", Size = Vector3.new(1.9, 1.9, 1.9), CFrame = CFrame.new(at + Vector3.new(0, 1.6 + height + 0.55, 0)) * CFrame.Angles(math.rad(45), 0, math.rad(45)), Material = Enum.Material.Foil, Color = p.Gold }, parent)
end

function RealmBuilder.Palm(at: Vector3, rng: Random, parent: Instance)
	local p = Palette
	local lean = CFrame.Angles(math.rad(rng:NextNumber(-8, 8)), 0, math.rad(rng:NextNumber(-8, 8)))
	local height = rng:NextNumber(10, 14)
	local trunkCFrame = CFrame.new(at + Vector3.new(0, height / 2, 0)) * lean
	makeDecor({ Name = "PalmTrunk", Shape = Enum.PartType.Cylinder, Size = Vector3.new(height, 1.1, 1.1), CFrame = trunkCFrame * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Wood, Color = p.Trunk, CastShadow = true }, parent)
	local top = (trunkCFrame * CFrame.new(0, height / 2, 0)).Position
	for i = 0, 5 do
		local yaw = math.rad(i * 60 + rng:NextNumber(-10, 10))
		local frond = CFrame.new(top) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(math.rad(-18), 0, 0) * CFrame.new(0, 0, -2.6)
		makeDecor({ Name = "PalmFrond", Size = Vector3.new(1.6, 0.25, 5.4), CFrame = frond, Material = Enum.Material.Grass, Color = p.Palm, CastShadow = true }, parent)
	end
end

local function shopStall(cf: CFrame, parent: Instance)
	local p = Palette
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x, y, z)
	end
	makeDecor({ Name = "ShopTable", Size = Vector3.new(8, 2.6, 3.4), CFrame = at(0, 1.3, 0), Material = Enum.Material.Wood, Color = p.Trunk }, parent)
	makeDecor({ Name = "ShopAwning", Size = Vector3.new(9.5, 0.3, 5), CFrame = at(0, 7, 0.6) * CFrame.Angles(math.rad(-12), 0, 0), Material = Enum.Material.Fabric, Color = Color3.fromRGB(60, 150, 210) }, parent)
	for sx = -1, 1, 2 do
		makeDecor({ Name = "ShopPost", Size = Vector3.new(0.5, 7, 0.5), CFrame = at(sx * 4.4, 3.5, 2.4), Material = Enum.Material.Wood, Color = p.Trunk }, parent)
	end
	local coins = makeDecor({ Name = "ShopCoins", Shape = Enum.PartType.Ball, Size = Vector3.new(1.6, 1, 1.6), CFrame = at(0, 3, 0), Material = Enum.Material.Foil, Color = p.Gold }, parent)
	addLight(coins, p.Gold, 10, 1)
end

local function shrine(cf: CFrame, parent: Instance)
	local p = Palette
	makeDecor({ Name = "ShrineStep", Size = Vector3.new(7, 1, 7), CFrame = cf * CFrame.new(0, 0.5, 0), Material = Enum.Material.Sandstone, Color = p.SandstoneDark }, parent)
	makeDecor({ Name = "ShrineAltar", Size = Vector3.new(3.4, 3.4, 3.4), CFrame = cf * CFrame.new(0, 2.7, 0), Material = Enum.Material.Sandstone, Color = p.Sandstone }, parent)
	local orb = makeDecor({ Name = "ShrineOrb", Shape = Enum.PartType.Ball, Size = Vector3.new(2.2, 2.2, 2.2), CFrame = cf * CFrame.new(0, 5.6, 0), Material = Enum.Material.Neon, Color = Color3.fromRGB(255, 200, 90) }, parent)
	addLight(orb, Color3.fromRGB(255, 200, 90), 16, 1.6)
end

local function fountain(cf: CFrame, parent: Instance)
	local p = Palette
	local radius = 6
	local top = 2
	local up = CFrame.Angles(0, 0, math.rad(90))
	makeDecor({ Name = "FountainBasin", Shape = Enum.PartType.Cylinder, Size = Vector3.new(top, radius * 2, radius * 2), CFrame = cf * CFrame.new(0, top / 2, 0) * up, Material = Enum.Material.Sandstone, Color = p.Sandstone }, parent)
	makeDecor({ Name = "FountainRim", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, radius * 2 + 0.6, radius * 2 + 0.6), CFrame = cf * CFrame.new(0, top + 0.1, 0) * up, Material = Enum.Material.Foil, Color = p.Gold }, parent)
	local water = makeDecor({ Name = "FountainWater", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, radius * 2 - 1.2, radius * 2 - 1.2), CFrame = cf * CFrame.new(0, top + 0.25, 0) * up, Material = Enum.Material.Glass, Color = p.Water, Transparency = 0.25 }, parent)
	addLight(water, p.Water, 18, 1.2)
	makeDecor({ Name = "FountainSpout", Size = Vector3.new(1.6, 5, 1.6), CFrame = cf * CFrame.new(0, top + 2.5, 0), Material = Enum.Material.Sandstone, Color = p.Sandstone }, parent)
	makeDecor({ Name = "FountainSpoutCap", Size = Vector3.new(1.3, 1.3, 1.3), CFrame = cf * CFrame.new(0, top + 5.5, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)), Material = Enum.Material.Foil, Color = p.Gold }, parent)
end

local function throne(cf: CFrame, parent: Instance)
	local p = Palette
	makeDecor({ Name = "ThroneDais", Size = Vector3.new(18, 1.4, 7), CFrame = cf * CFrame.new(0, 0.7, 0), Material = Enum.Material.Sandstone, Color = p.SandstoneDark }, parent)
	makeDecor({ Name = "ThroneSeat", Size = Vector3.new(9, 5, 4), CFrame = cf * CFrame.new(0, 3.9, -0.6), Material = Enum.Material.Sandstone, Color = p.Sandstone, CastShadow = true }, parent)
	makeDecor({ Name = "ThroneBack", Size = Vector3.new(9, 10, 1.4), CFrame = cf * CFrame.new(0, 6.4, -2.2), Material = Enum.Material.Foil, Color = p.Gold, CastShadow = true }, parent)
	local disc = makeDecor({ Name = "ThroneSun", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 6, 6), CFrame = cf * CFrame.new(0, 13, -2.2) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = Color3.fromRGB(255, 160, 50) }, parent)
	addLight(disc, p.Flame, 34, 2.5)
	RealmBuilder.Brazier((cf * CFrame.new(-12, 0, 1)).Position, 1.3, parent)
	RealmBuilder.Brazier((cf * CFrame.new(12, 0, 1)).Position, 1.3, parent)
end

-- Builds the prop for a layout Marker by name (case-insensitive substring match: "Shop", "Fountain", "Shrine",
-- "Throne", "Brazier", "Obelisk", "Palm"). `cf` is the marker's floor CFrame (position + yaw). Returns whether the
-- name was known.
function RealmBuilder.BuildMarker(name: string, cf: CFrame, parent: Instance, rng: Random?): boolean
	local lower = string.lower(name)
	if string.find(lower, "shop", 1, true) or string.find(lower, "stall", 1, true) then
		shopStall(cf, parent)
	elseif string.find(lower, "fountain", 1, true) then
		fountain(cf, parent)
	elseif string.find(lower, "shrine", 1, true) then
		shrine(cf, parent)
	elseif string.find(lower, "throne", 1, true) then
		throne(cf, parent)
	elseif string.find(lower, "brazier", 1, true) or string.find(lower, "torch", 1, true) then
		RealmBuilder.Brazier(cf.Position, 1.1, parent)
	elseif string.find(lower, "obelisk", 1, true) then
		RealmBuilder.Obelisk(cf.Position, 14, parent)
	elseif string.find(lower, "palm", 1, true) then
		RealmBuilder.Palm(cf.Position, rng or Random.new(), parent)
	else
		return false
	end
	return true
end

-- A glowing ring marking a downed champion (removed when they rise). `room` is anything with a Decor folder (a
-- DungeonBuilder dungeon) or the folder itself.
function RealmBuilder.MarkDowned(room: any, position: Vector3): BasePart
	local parent = if typeof(room) == "Instance" then room elseif type(room) == "table" and room.Decor then room.Decor else RealmBuilder.GetRoot()
	local ring = makeDecor({
		Name = "DownedMark",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.08, settings.ReviveRadius * 2, settings.ReviveRadius * 2),
		CFrame = CFrame.new(position.X, FLOOR_Y + 0.06, position.Z) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Neon,
		Color = Palette.Gold,
		Transparency = 0.6,
	}, parent)
	addLight(ring, Palette.Gold, 12, 1)
	return ring
end

function RealmBuilder.DestroyRun(runId: number)
	local root = workspace:FindFirstChild("Trials")
	local f = root and root:FindFirstChild(`Run_{runId}`)
	if f then
		f:Destroy()
	end
end

return RealmBuilder
