-- Edit-time tool: rebuilds Workspace.Arena from Config.Arena, Workspace.Lobby from Config.Lobby and
-- Workspace.Practice from Config.Practice.
-- Run from the command bar: require(game.ServerStorage.Tools.ArenaBuilder).Build() / .BuildLobby() / .BuildPractice()
--
-- Layout contract used by runtime services:
--   Arena.Floor      walkable floor parts
--   Arena.Collision  solid geometry that blocks movement, dashes and projectiles
--   Arena.Spawns     non-colliding markers with attributes TeamId ("A"/"B") and Slot (1..3)
--   Arena.Decor      purely cosmetic, never collides or receives queries

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")

local Config = require(ReplicatedStorage.Shared.Config)
local Ranks = require(ReplicatedStorage.Shared.Ranks)

local ArenaBuilder = {}

local STONE = Color3.fromRGB(98, 98, 103)
local STONE_DARK = Color3.fromRGB(68, 68, 72)
local FLOOR_A = Color3.fromRGB(58, 58, 62)
local FLOOR_B = Color3.fromRGB(66, 66, 70)
local ARCANE = Color3.fromRGB(150, 110, 255)
local TEAM_COLORS = {
	A = Color3.fromRGB(70, 170, 255),
	B = Color3.fromRGB(255, 140, 60),
}

local function makePart(props: { [string]: any }, parent: Instance): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(part :: any)[key] = value
	end
	part.Parent = parent
	return part
end

local function makeDecor(props: { [string]: any }, parent: Instance): Part
	local part = makePart(props, parent)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	return part
end

-- A wall segment from a to b (planar points) with a visible stone body and a tall invisible barrier on top.
-- `region` supplies FloorY, WallHeight and BarrierHeight (Config.Arena or Config.Lobby).
local function buildWall(name: string, a: Vector3, b: Vector3, thickness: number, collision: Instance, decor: Instance, region: any?)
	local arena = region or Config.Arena
	local mid = (a + b) / 2
	local length = (b - a).Magnitude
	local facing = CFrame.lookAt(mid, mid + (b - a))
	local visibleHeight = arena.WallHeight + 2 -- sinks 2 studs below the floor

	makePart({
		Name = name,
		Size = Vector3.new(thickness, visibleHeight, length + thickness),
		CFrame = facing + Vector3.new(0, arena.FloorY - 2 + visibleHeight / 2, 0),
		Material = Enum.Material.Cobblestone,
		Color = STONE,
	}, collision)

	makePart({
		Name = name .. "Barrier",
		Size = Vector3.new(thickness, arena.BarrierHeight, length + thickness),
		CFrame = facing + Vector3.new(0, arena.FloorY + arena.WallHeight + arena.BarrierHeight / 2, 0),
		Transparency = 1,
		CastShadow = false,
	}, collision)

	makeDecor({
		Name = name .. "Trim",
		Size = Vector3.new(thickness * 0.35, 0.2, length + thickness),
		CFrame = facing + Vector3.new(0, arena.FloorY + arena.WallHeight + 0.1, 0),
		Material = Enum.Material.Neon,
		Color = ARCANE,
	}, decor)
end

local function buildPillar(name: string, position: Vector3, radius: number, height: number, collision: Instance, decor: Instance)
	local floorY = Config.Arena.FloorY
	makePart({
		Name = name,
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, radius * 2, radius * 2),
		CFrame = CFrame.new(position.X, floorY + height / 2, position.Z) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Marble,
		Color = STONE,
	}, collision)
	makeDecor({
		Name = name .. "Base",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.6, radius * 2 + 1.2, radius * 2 + 1.2),
		CFrame = CFrame.new(position.X, floorY + 0.3, position.Z) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Slate,
		Color = STONE_DARK,
	}, decor)
	local crystal = makeDecor({
		Name = name .. "Crystal",
		Size = Vector3.new(1.4, 2.4, 1.4),
		CFrame = CFrame.new(position.X, floorY + height + 1.2, position.Z) * CFrame.Angles(0, math.rad(45), 0),
		Material = Enum.Material.Neon,
		Color = ARCANE,
	}, decor)
	local light = Instance.new("PointLight")
	light.Color = ARCANE
	light.Range = 14
	light.Brightness = 1.2
	light.Parent = crystal
end

local function buildRing(name: string, center: Vector3, radius: number, segments: number, color: Color3, parent: Instance)
	local segmentLength = 2 * math.pi * radius / segments + 0.1
	for i = 1, segments do
		local angle = (i / segments) * math.pi * 2
		local pos = center + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
		makeDecor({
			Name = name,
			Size = Vector3.new(0.35, 0.05, segmentLength),
			CFrame = CFrame.lookAt(pos, center) * CFrame.Angles(0, math.rad(90), 0),
			Material = Enum.Material.Neon,
			Color = color,
			Transparency = 0.35,
		}, parent)
	end
end

local function applyLighting()
	Lighting.ClockTime = 15.2
	Lighting.Brightness = 2.2
	Lighting.Ambient = Color3.fromRGB(70, 70, 74)
	Lighting.OutdoorAmbient = Color3.fromRGB(130, 130, 136)
	Lighting.EnvironmentDiffuseScale = 0.4
	Lighting.EnvironmentSpecularScale = 0.4
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmosphere then
		atmosphere.Density = 0.32
		atmosphere.Color = Color3.fromRGB(150, 150, 156)
		atmosphere.Decay = Color3.fromRGB(64, 64, 70)
		atmosphere.Haze = 1
		atmosphere.Glare = 0
	end
end

-- Rectangle with chamfered corners around `center`, built from buildWall segments.
local function buildPerimeter(region, collision: Instance, decor: Instance)
	local center = region.Center
	local hx, hz, cut = region.HalfSizeX, region.HalfSizeZ, region.CornerCut
	local t = 2
	local ox, oz = hx + t / 2, hz + t / 2
	local function p(x: number, z: number): Vector3
		return center + Vector3.new(x, 0, z)
	end
	buildWall("WallNorth", p(-hx + cut, -oz), p(hx - cut, -oz), t, collision, decor, region)
	buildWall("WallSouth", p(-hx + cut, oz), p(hx - cut, oz), t, collision, decor, region)
	buildWall("WallWest", p(-ox, -hz + cut), p(-ox, hz - cut), t, collision, decor, region)
	buildWall("WallEast", p(ox, -hz + cut), p(ox, hz - cut), t, collision, decor, region)
	local off = t / 2 / math.sqrt(2)
	for _, s in { Vector2.new(1, 1), Vector2.new(1, -1), Vector2.new(-1, 1), Vector2.new(-1, -1) } do
		buildWall("WallCorner", p(s.X * (hx - cut + off), s.Y * (hz + off)), p(s.X * (hx + off), s.Y * (hz - cut + off)), t, collision, decor, region)
	end
end

-- Lobby: walled platform with spawn points, a central emblem and one obelisk per rank tier.
function ArenaBuilder.BuildLobby(): Model
	local lobby = Config.Lobby
	local center, hx, hz, floorY = lobby.Center, lobby.HalfSizeX, lobby.HalfSizeZ, lobby.FloorY

	local existing = workspace:FindFirstChild("Lobby")
	if existing then
		existing:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "Lobby"
	local folders = {}
	for _, name in { "Floor", "Collision", "Spawns", "Decor" } do
		local folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = model
		folders[name] = folder
	end

	local tile = 8
	for ix = 0, (2 * hx) / tile - 1 do
		for iz = 0, (2 * hz) / tile - 1 do
			makePart({
				Name = "FloorTile",
				Size = Vector3.new(tile, 2, tile),
				Position = center + Vector3.new(-hx + tile / 2 + ix * tile, floorY - 1, -hz + tile / 2 + iz * tile),
				Material = Enum.Material.Slate,
				Color = if (ix + iz) % 2 == 0 then FLOOR_A else FLOOR_B,
			}, folders.Floor)
		end
	end
	buildPerimeter(lobby, folders.Collision, folders.Decor)

	buildRing("LobbyEmblem", center + Vector3.new(0, floorY + 0.03, 0), 9, 32, ARCANE, folders.Decor)
	buildRing("LobbyEmblemInner", center + Vector3.new(0, floorY + 0.03, 0), 5, 24, ARCANE, folders.Decor)

	-- Rank obelisks along the north wall, lowest tier on the left.
	local tiers = Ranks.Tiers
	for index, tier in tiers do
		local x = -hx + 6 + (index - 1) * ((2 * hx - 12) / (#tiers - 1))
		local base = center + Vector3.new(x, floorY, -hz + 3)
		makePart({
			Name = "RankPlinth",
			Size = Vector3.new(2.4, 1, 2.4),
			Position = base + Vector3.new(0, 0.5, 0),
			Material = Enum.Material.Marble,
			Color = STONE_DARK,
		}, folders.Collision)
		local obelisk = makeDecor({
			Name = "RankObelisk" .. tier.Id,
			Size = Vector3.new(1.1, 2 + index * 0.45, 1.1),
			CFrame = CFrame.new(base + Vector3.new(0, 1 + (2 + index * 0.45) / 2, 0)) * CFrame.Angles(0, math.rad(45), 0),
			Material = Enum.Material.Neon,
			Color = tier.Color,
		}, folders.Decor)
		local light = Instance.new("PointLight")
		light.Color = tier.Color
		light.Range = 8
		light.Brightness = 1
		light.Parent = obelisk
	end

	-- Spawn points: two rows of four around the emblem.
	local slot = 0
	for _, z in { -4, 4 } do
		for _, x in { -15, -10, 10, 15 } do
			slot += 1
			local marker = makeDecor({
				Name = "LobbySpawn" .. slot,
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.1, 3, 3),
				CFrame = CFrame.new(center + Vector3.new(x, floorY + 0.04, z)) * CFrame.Angles(0, 0, math.rad(90)),
				Material = Enum.Material.Neon,
				Color = ARCANE,
				Transparency = 0.6,
			}, folders.Spawns)
			marker:SetAttribute("Slot", slot)
		end
	end

	model.Parent = workspace
	return model
end

-- Words painted on the floor (read from the top-down camera, top edge toward -Z).
local function floorText(text: string, position: Vector3, width: number, color: Color3, parent: Instance)
	local plate = makeDecor({
		Name = "FloorText",
		-- A Top-face SurfaceGui runs along the part's Z axis; the quarter turn lays it along world X.
		Size = Vector3.new(width / 5, 0.05, width),
		CFrame = CFrame.new(position) * CFrame.Angles(0, math.rad(-90), 0),
		Transparency = 1,
	}, parent)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 16 -- low enough that TextScaled's 100 px cap still fills the plate
	gui.LightInfluence = 0
	gui.Parent = plate
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = text
	label.TextColor3 = color
	label.TextTransparency = 0.25
	label.Parent = gui
end

-- Practice range: walled platform with three stations TrainingService fills with dummies (targets
-- west, shooters north-east behind cover, allies under attack south-east) and spawns in the south.
function ArenaBuilder.BuildPractice(): Model
	local practice = Config.Practice
	local center, hx, hz, floorY = practice.Center, practice.HalfSizeX, practice.HalfSizeZ, practice.FloorY
	local function at(x: number, z: number, y: number?): Vector3
		return center + Vector3.new(x, floorY + (y or 0), z)
	end

	local existing = workspace:FindFirstChild("Practice")
	if existing then
		existing:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "Practice"
	local folders = {}
	for _, name in { "Floor", "Collision", "Spawns", "Decor" } do
		local folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = model
		folders[name] = folder
	end

	local tile = 8
	for ix = 0, (2 * hx) / tile - 1 do
		for iz = 0, (2 * hz) / tile - 1 do
			makePart({
				Name = "FloorTile",
				Size = Vector3.new(tile, 2, tile),
				Position = at(-hx + tile / 2 + ix * tile, -hz + tile / 2 + iz * tile, -1),
				Material = Enum.Material.Slate,
				Color = if (ix + iz) % 2 == 0 then FLOOR_A else FLOOR_B,
			}, folders.Floor)
		end
	end
	buildPerimeter(practice, folders.Collision, folders.Decor)

	-- Stations: a ring and a floor sign each.
	buildRing("TargetZone", at(-31, -2, 0.03), 15, 40, ARCANE, folders.Decor)
	floorText("TARGETS", at(-31, -22, 0.06), 18, ARCANE, folders.Decor)
	buildRing("ShooterZone", at(27, -24, 0.03), 13, 36, TEAM_COLORS.B, folders.Decor)
	floorText("INCOMING FIRE", at(27, -3, 0.06), 20, TEAM_COLORS.B, folders.Decor)
	buildRing("AllyZone", at(35, 18, 0.03), 11, 32, TEAM_COLORS.A, folders.Decor)
	floorText("PROTECT ALLIES", at(35, 5, 0.06), 18, TEAM_COLORS.A, folders.Decor)

	-- Cover between the shooters and the floor, and a pillar mid-range to break line of sight.
	for _, x in { 19, 35 } do
		makePart({
			Name = "CoverWall",
			Size = Vector3.new(9, 4, 2),
			Position = at(x, -12, 2),
			Material = Enum.Material.Cobblestone,
			Color = STONE,
		}, folders.Collision)
	end
	makePart({
		Name = "Pillar",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(8, 5, 5),
		CFrame = CFrame.new(at(0, -12, 4)) * CFrame.Angles(0, 0, math.rad(90)),
		Material = Enum.Material.Marble,
		Color = STONE,
	}, folders.Collision)

	-- Spawn points: two rows of two in the south.
	local slot = 0
	for _, z in { 20, 25 } do
		for _, x in { -4, 4 } do
			slot += 1
			local marker = makeDecor({
				Name = "PracticeSpawn" .. slot,
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.1, 3, 3),
				CFrame = CFrame.new(at(x, z, 0.04)) * CFrame.Angles(0, 0, math.rad(90)),
				Material = Enum.Material.Neon,
				Color = TEAM_COLORS.A,
				Transparency = 0.6,
			}, folders.Spawns)
			marker:SetAttribute("Slot", slot)
		end
	end

	model.Parent = workspace
	return model
end

function ArenaBuilder.Build(): Model
	local arena = Config.Arena
	local hx, hz, cut, floorY = arena.HalfSizeX, arena.HalfSizeZ, arena.CornerCut, arena.FloorY

	local existing = workspace:FindFirstChild("Arena")
	if existing then
		existing:Destroy()
	end

	local model = Instance.new("Model")
	model.Name = "Arena"
	local floor = Instance.new("Folder")
	floor.Name = "Floor"
	floor.Parent = model
	local collision = Instance.new("Folder")
	collision.Name = "Collision"
	collision.Parent = model
	local spawns = Instance.new("Folder")
	spawns.Name = "Spawns"
	spawns.Parent = model
	local decor = Instance.new("Folder")
	decor.Name = "Decor"
	decor.Parent = model

	-- Checkered floor: tile contrast makes motion and distances readable from the top-down camera.
	local tile = 10
	for ix = 0, (2 * hx) / tile - 1 do
		for iz = 0, (2 * hz) / tile - 1 do
			makePart({
				Name = "FloorTile",
				Size = Vector3.new(tile, 2, tile),
				Position = Vector3.new(-hx + tile / 2 + ix * tile, floorY - 1, -hz + tile / 2 + iz * tile),
				Material = Enum.Material.Slate,
				Color = if (ix + iz) % 2 == 0 then FLOOR_A else FLOOR_B,
			}, floor)
		end
	end

	-- Perimeter: straight walls plus four 45-degree chamfers.
	local t = 2
	local ox, oz = hx + t / 2, hz + t / 2
	buildWall("WallNorth", Vector3.new(-hx + cut, 0, -oz), Vector3.new(hx - cut, 0, -oz), t, collision, decor)
	buildWall("WallSouth", Vector3.new(-hx + cut, 0, oz), Vector3.new(hx - cut, 0, oz), t, collision, decor)
	buildWall("WallWest", Vector3.new(-ox, 0, -hz + cut), Vector3.new(-ox, 0, hz - cut), t, collision, decor)
	buildWall("WallEast", Vector3.new(ox, 0, -hz + cut), Vector3.new(ox, 0, hz - cut), t, collision, decor)
	for _, s in { Vector2.new(1, 1), Vector2.new(1, -1), Vector2.new(-1, 1), Vector2.new(-1, -1) } do
		-- Chamfer lies just outside the line |x| + |z| = hx + hz - cut.
		local off = t / 2 / math.sqrt(2)
		local a = Vector3.new(s.X * (hx - cut + off), 0, s.Y * (hz + off))
		local b = Vector3.new(s.X * (hx + off), 0, s.Y * (hz - cut + off))
		buildWall("WallCorner", a, b, t, collision, decor)
	end

	-- Obstacles (positions scale with arena size): inner pillars for lane breaks, smaller outer
	-- pillars, a central monolith, low cover walls north/south, and flank cover in front of each spawn.
	local function mirrored(x: number, z: number): { Vector3 }
		return { Vector3.new(x, 0, z), Vector3.new(-x, 0, z), Vector3.new(x, 0, -z), Vector3.new(-x, 0, -z) }
	end
	for _, p in mirrored(math.floor(hx * 0.4), math.floor(hz * 0.42)) do
		buildPillar("Pillar", p, 3, 8, collision, decor)
	end
	for _, p in mirrored(math.floor(hx * 0.62), math.floor(hz * 0.62)) do
		buildPillar("OuterPillar", p, 2.2, 6, collision, decor)
	end
	for _, x in { math.floor(hx * 0.54), -math.floor(hx * 0.54) } do
		makePart({
			Name = "FlankCover",
			Size = Vector3.new(2, 4, 10),
			Position = Vector3.new(x, floorY + 2, 0),
			Material = Enum.Material.Cobblestone,
			Color = STONE,
		}, collision)
	end

	makePart({
		Name = "Monolith",
		Size = Vector3.new(4.5, 9, 4.5),
		CFrame = CFrame.new(0, floorY + 4.5, 0) * CFrame.Angles(0, math.rad(45), 0),
		Material = Enum.Material.Marble,
		Color = STONE_DARK,
	}, collision)
	local core = makeDecor({
		Name = "MonolithCore",
		Size = Vector3.new(1.2, 3, 1.2),
		CFrame = CFrame.new(0, floorY + 10.8, 0) * CFrame.Angles(0, math.rad(45), 0),
		Material = Enum.Material.Neon,
		Color = ARCANE,
	}, decor)
	local coreLight = Instance.new("PointLight")
	coreLight.Color = ARCANE
	coreLight.Range = 20
	coreLight.Brightness = 1.5
	coreLight.Parent = core

	for _, z in { math.floor(hz * 0.68), -math.floor(hz * 0.68) } do
		makePart({
			Name = "CoverWall",
			Size = Vector3.new(14, 4, 2),
			Position = Vector3.new(0, floorY + 2, z),
			Material = Enum.Material.Cobblestone,
			Color = STONE,
		}, collision)
	end

	buildRing("RuneRing", Vector3.new(0, floorY + 0.03, 0), 14, 36, ARCANE, decor)
	buildRing("RuneRingInner", Vector3.new(0, floorY + 0.03, 0), 8, 24, ARCANE, decor)

	-- Spawns: three slots per side so 1v1/2v2/3v3 all use the same map.
	local slotZ = { -5, 5, 0 }
	for teamId, sign in { A = -1, B = 1 } do
		local x = sign * (hx - 12)
		for slot, z in slotZ do
			local marker = makeDecor({
				Name = "Spawn" .. teamId .. slot,
				Shape = Enum.PartType.Cylinder,
				Size = Vector3.new(0.1, 4.5, 4.5),
				CFrame = CFrame.new(x, floorY + 0.04, z) * CFrame.Angles(0, 0, math.rad(90)),
				Material = Enum.Material.Neon,
				Color = TEAM_COLORS[teamId],
				Transparency = 0.45,
			}, spawns)
			marker:SetAttribute("TeamId", teamId)
			marker:SetAttribute("Slot", slot)
		end
		buildRing("TeamZone" .. teamId, Vector3.new(x, floorY + 0.03, 0), 10, 30, TEAM_COLORS[teamId], decor)
	end

	-- Distant ground below the arena gives the camera something to frame beyond the walls.
	makeDecor({
		Name = "Abyss",
		Size = Vector3.new(600, 2, 600),
		Position = Vector3.new(0, floorY - 14, 0),
		Material = Enum.Material.Basalt,
		Color = Color3.fromRGB(26, 26, 28),
	}, decor)

	model.Parent = workspace
	applyLighting()
	return model
end

return ArenaBuilder
