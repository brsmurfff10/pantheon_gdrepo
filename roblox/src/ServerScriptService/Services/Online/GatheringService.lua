-- Pantheon Online gathering (roblox/ONLINE.md "Gathering, fishing, professions"): herb and ore nodes in every zone's
-- regions, and the Alchemy Table / Cooking Fire stations in its towns. Data: Shared/Online/Professions (Nodes per
-- zone: the zone's herb and ore, its tier and skill requirement). Rewards and skills go through ProfessionService.
--
-- World (built once per zone, a few seconds after WorldService has built it; rebuilt with the zone):
--   Workspace.World.<ZoneId>.Gathering
--     Node_<id>   Model (ModelStreamingMode Atomic): an invisible anchor part "Anchor" tagged "GatherNode"
--                 (attributes NodeId, NodeKind = "Herb" | "Ore", Skill, Req, Verb, NodeName, ZoneId, Tier) and a few
--                 non-colliding, non-query parts: a herb tuft with flowers, or rocks with a glowing vein
--     Station_<kind>_<n>   Model: an anchor tagged "ProfessionStation" (attributes Station = "Alchemy" | "Cooking",
--                 Verb, StationName, ZoneId) and the table / fire (the fire has a light and flames)
--   Placement (ProfessionPlacement): random points in each region (Shared/Online/Zones Regions), HERBS_PER_REGION
--   herbs and ORES_PER_REGION ore per region (capped per zone), on open floor away from props, NPCs, waypoints, exits,
--   safe zones and other builders' secrets; seeded by zone id, so a rebuild puts them back in the same places.
--   Other builders: avoid the anchors tagged "GatherNode" / "ProfessionStation" when you place things later.
--
-- Nodes are per player: gathering one hides it for you only, for its Respawn seconds (server timers; the client
-- dims it). Gathering: OnlineAction GatherStart(nodeId) -> validated (in the world, in that zone, alive, within
-- GATHER_RANGE, not depleted for you, skill >= the node's Req, not hit in the last COMBAT_LOCK seconds, not fishing)
-- -> a channel of Professions.ChannelTime seconds; moving more than MOVE_TOLERANCE studs, taking damage or
-- GatherCancel() breaks it. On completion: 1-3 of the node's material (+1 now and then with skill over the
-- requirement), a rare find (seed / gem) at its chance, profession XP (less on grey nodes), achievement stats
-- Gathered / Gathered:<Kind>.
--
-- OnlineAction handled: GatherStart(nodeId), GatherCancel(), GetState / GatherGetState (re-send "GatherNodes").
-- OnlineEvent fired:
--   "GatherNodes"   { Depleted = { [nodeId] = seconds left } }     (your hidden nodes, on GetState / zone change)
--   "GatherChannel" { NodeId, Duration, Name, Kind }
--   "GatherCancel"  { NodeId, Reason }
--   "GatherDone"    { NodeId, Items = { { Id, N } }, Xp, Skill, Respawn }
-- Player attribute: Gathering = node kind while channelling (other clients may animate it).
-- API: GatheringService.Start(), GatheringService.IsGathering(player) -> boolean, GatheringService.Cancel(player, reason?)
-- Debug: RespawnNodes(playerName?), GatherNodes(zoneId?) -> count of nodes and stations.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Professions = require(ReplicatedStorage.Shared.Online.Professions)
local OnlineNet = require(script.Parent.OnlineNet)
local Placement = require(script.Parent.ProfessionPlacement)

local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getProfessions = OnlineNet.Lazy("Online/ProfessionService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getTraining = OnlineNet.Lazy("TrainingService")

local GatheringService = {}

local NODE_TAG = "GatherNode"
local STATION_TAG = "ProfessionStation"
local HERBS_PER_REGION = 3
local ORES_PER_REGION = 2
local MAX_NODES_PER_ZONE = 70
local NODE_SPACING = 18
local GATHER_RANGE = 11
local MOVE_TOLERANCE = 2.5
local COMBAT_LOCK = 3
local BUILD_DELAY = 3 -- after the zone is built, so the other builders' props and secrets exist first
local POLL = 2

type Node = { Id: string, ZoneId: string, Def: any, Position: Vector3 }
type Channel = { Node: Node, Ends: number, Start: Vector3 }

local nodes: { [string]: Node } = {}
local zoneFolders: { [string]: Instance } = {}
local zoneSeen: { [string]: number } = {}
local depleted: { [Player]: { [string]: number } } = {}
local channels: { [Player]: Channel } = {}
local lastHit: { [Player]: number } = {}
local started = false

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function hashString(s: string): number
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 2147483647
	end
	return h
end

----------------------------------------------------------------------------------------------------
-- Visuals
----------------------------------------------------------------------------------------------------

local function piece(parent: Instance, props: { [string]: any }): BasePart
	local part = Instance.new(props.ClassName or "Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		if key ~= "ClassName" then
			(part :: any)[key] = value
		end
	end
	part.Parent = parent
	return part
end

local function buildHerb(model: Model, at: CFrame, def: any, rng: Random)
	-- a tuft of blades round a few glowing flowers
	for i = 1, 7 do
		local angle = (i / 7) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
		local lean = rng:NextNumber(0.25, 0.55)
		local height = rng:NextNumber(1.6, 2.6)
		local cf = at * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, -0.35) * CFrame.Angles(-lean, 0, 0) * CFrame.new(0, height / 2, 0)
		piece(model, {
			ClassName = "WedgePart",
			Name = "Blade",
			Size = Vector3.new(0.16, height, 0.7),
			CFrame = cf,
			Color = def.Color:Lerp(Color3.new(0, 0, 0), rng:NextNumber(0, 0.25)),
			Material = Enum.Material.SmoothPlastic,
		})
	end
	for i = 1, 3 do
		local angle = (i / 3) * math.pi * 2 + rng:NextNumber(-0.4, 0.4)
		local r = rng:NextNumber(0.2, 0.7)
		local h = rng:NextNumber(1.8, 2.8)
		local stem = at * CFrame.new(math.cos(angle) * r, h / 2, math.sin(angle) * r)
		piece(model, { Name = "Stem", Size = Vector3.new(0.12, h, 0.12), CFrame = stem, Color = def.Color, Material = Enum.Material.SmoothPlastic })
		piece(model, {
			Name = "Flower",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(0.75, 0.75, 0.75),
			CFrame = at * CFrame.new(math.cos(angle) * r, h + 0.2, math.sin(angle) * r),
			Color = def.Accent,
			Material = Enum.Material.Neon,
			Transparency = 0.05,
		})
	end
end

local function buildOre(model: Model, at: CFrame, def: any, rng: Random)
	local rocks = {}
	for i = 1, 3 do
		local size = Vector3.new(rng:NextNumber(2.2, 3.4), rng:NextNumber(1.6, 2.8), rng:NextNumber(2, 3.2)) * (if i == 1 then 1.2 else 0.85)
		local offset = if i == 1 then Vector3.zero else Vector3.new(rng:NextNumber(-1.6, 1.6), 0, rng:NextNumber(-1.6, 1.6))
		local cf = at * CFrame.new(offset + Vector3.new(0, size.Y * 0.35, 0))
			* CFrame.Angles(rng:NextNumber(-0.35, 0.35), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.35, 0.35))
		table.insert(rocks, piece(model, {
			Name = "Rock",
			Size = size,
			CFrame = cf,
			Color = def.Color,
			Material = Enum.Material.Slate,
		}))
	end
	-- glowing vein crystals poking out of the rocks
	for i = 1, 5 do
		local rock = rocks[(i - 1) % #rocks + 1]
		local cf = rock.CFrame * CFrame.new(rng:NextNumber(-0.5, 0.5) * rock.Size.X, rock.Size.Y * 0.4, rng:NextNumber(-0.5, 0.5) * rock.Size.Z)
			* CFrame.Angles(rng:NextNumber(-0.6, 0.6), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.6, 0.6))
		piece(model, {
			Name = "Vein",
			Size = Vector3.new(0.45, rng:NextNumber(0.9, 1.6), 0.45),
			CFrame = cf,
			Color = def.Accent,
			Material = Enum.Material.Neon,
		})
	end
end

local function anchorPart(model: Model, at: Vector3, size: Vector3): BasePart
	local anchor = piece(model, {
		Name = "Anchor",
		Size = size,
		CFrame = CFrame.new(at + Vector3.new(0, size.Y / 2, 0)),
		Transparency = 1,
	})
	model.PrimaryPart = anchor
	return anchor
end

-- The alchemy bench's top and legs per town (polish step 4: one wooden potion table in every zone read as a shared kit).
local ALCHEMY_LOOK: { [string]: any } = {
	Default = { Material = Enum.Material.WoodPlanks, Color = Color3.fromRGB(92, 62, 40), LegMaterial = Enum.Material.Wood, Leg = Color3.fromRGB(92, 62, 40) },
	Outskirts = { Material = Enum.Material.Sandstone, Color = Color3.fromRGB(190, 152, 104), LegMaterial = Enum.Material.Wood, Leg = Color3.fromRGB(110, 78, 50) },
	Asphodel = { Material = Enum.Material.Limestone, Color = Color3.fromRGB(176, 180, 176), LegMaterial = Enum.Material.Limestone, Leg = Color3.fromRGB(124, 130, 132) },
	Olympus = { Material = Enum.Material.Marble, Color = Color3.fromRGB(226, 222, 210), LegMaterial = Enum.Material.Marble, Leg = Color3.fromRGB(184, 180, 170) },
	Labyrinth = { Material = Enum.Material.Limestone, Color = Color3.fromRGB(206, 188, 150), LegMaterial = Enum.Material.SmoothPlastic, Leg = Color3.fromRGB(164, 52, 38) },
	Gehenna = { Material = Enum.Material.Basalt, Color = Color3.fromRGB(66, 56, 58), LegMaterial = Enum.Material.Metal, Leg = Color3.fromRGB(54, 50, 52) },
	Pandemonium = { Material = Enum.Material.Slate, Color = Color3.fromRGB(70, 62, 80), LegMaterial = Enum.Material.Metal, Leg = Color3.fromRGB(60, 56, 66) },
}

local function buildStation(folder: Instance, zoneId: string, kind: string, position: Vector3, yaw: number, index: number)
	local station = Professions.Stations[kind]
	local model = Instance.new("Model")
	model.Name = `Station_{kind}_{index}`
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local at = CFrame.new(position) * CFrame.Angles(0, yaw, 0)
	if kind == "Alchemy" then
		-- polish step 4: the bench in the town's own material (stone in the marble towns, iron in the hells), the
		-- flasks glass with a soft coloured liquid instead of three neon balls
		local look = ALCHEMY_LOOK[zoneId] or ALCHEMY_LOOK.Default
		local wood = look.Color
		piece(model, { Name = "Top", Size = Vector3.new(6, 0.5, 3), CFrame = at * CFrame.new(0, 3, 0), Color = wood, Material = look.Material })
		for _, x in { -2.6, 2.6 } do
			for _, z in { -1.1, 1.1 } do
				piece(model, { Name = "Leg", Size = Vector3.new(0.4, 3, 0.4), CFrame = at * CFrame.new(x, 1.5, z), Color = look.Leg, Material = look.LegMaterial })
			end
		end
		local colors = { Color3.fromRGB(150, 110, 200), Color3.fromRGB(196, 84, 96), Color3.fromRGB(100, 176, 120) }
		for i, color in colors do
			local x = -2 + (i - 1) * 1.6
			piece(model, { Name = "Flask", Shape = Enum.PartType.Ball, Size = Vector3.new(1, 1, 1), CFrame = at * CFrame.new(x, 3.75, 0.2), Color = Color3.fromRGB(214, 226, 232), Material = Enum.Material.Glass, Transparency = 0.45 })
			piece(model, { Name = "Liquid", Shape = Enum.PartType.Ball, Size = Vector3.new(0.7, 0.7, 0.7), CFrame = at * CFrame.new(x, 3.68, 0.2), Color = color, Material = Enum.Material.Neon, Transparency = 0.35 })
			piece(model, { Name = "Neck", Size = Vector3.new(0.3, 0.6, 0.3), CFrame = at * CFrame.new(x, 4.45, 0.2), Color = Color3.fromRGB(220, 230, 240), Material = Enum.Material.Glass, Transparency = 0.3 })
		end
		piece(model, { Name = "Book", Size = Vector3.new(1.4, 0.3, 1), CFrame = at * CFrame.new(2.1, 3.4, -0.6) * CFrame.Angles(0, 0.3, 0), Color = Color3.fromRGB(120, 40, 50), Material = Enum.Material.Fabric })
		local glow = piece(model, { Name = "Glow", Size = Vector3.new(0.2, 0.2, 0.2), CFrame = at * CFrame.new(0, 4.2, 0), Transparency = 1 })
		local light = Instance.new("PointLight")
		light.Color = station.Color
		light.Range = 10
		light.Brightness = 1.2
		light.Parent = glow
	else
		local stone = Color3.fromRGB(96, 90, 84)
		for i = 1, 8 do
			local a = (i / 8) * math.pi * 2
			piece(model, {
				Name = "Stone",
				Size = Vector3.new(1.2, 0.9, 1),
				CFrame = at * CFrame.new(math.cos(a) * 2.2, 0.45, math.sin(a) * 2.2) * CFrame.Angles(0, -a, 0),
				Color = stone,
				Material = Enum.Material.Slate,
			})
		end
		for i = 1, 3 do
			local a = (i / 3) * math.pi * 2
			piece(model, {
				Name = "Log",
				Size = Vector3.new(0.6, 0.6, 3),
				CFrame = at * CFrame.new(0, 0.5, 0) * CFrame.Angles(0, a, 0) * CFrame.Angles(0.25, 0, 0),
				Color = Color3.fromRGB(90, 58, 36),
				Material = Enum.Material.Wood,
			})
		end
		-- a spit with a pot over the fire
		for _, x in { -2.4, 2.4 } do
			piece(model, { Name = "Post", Size = Vector3.new(0.3, 4, 0.3), CFrame = at * CFrame.new(x, 2, 0), Color = Color3.fromRGB(70, 50, 36), Material = Enum.Material.Wood })
		end
		piece(model, { Name = "Bar", Size = Vector3.new(5, 0.25, 0.25), CFrame = at * CFrame.new(0, 3.9, 0), Color = Color3.fromRGB(60, 60, 64), Material = Enum.Material.Metal })
		piece(model, { Name = "Pot", Shape = Enum.PartType.Ball, Size = Vector3.new(1.8, 1.5, 1.8), CFrame = at * CFrame.new(0, 2.7, 0), Color = Color3.fromRGB(40, 40, 44), Material = Enum.Material.Metal })
		local flame = piece(model, { Name = "Embers", Size = Vector3.new(1.6, 0.4, 1.6), CFrame = at * CFrame.new(0, 0.6, 0), Color = Color3.fromRGB(255, 120, 40), Material = Enum.Material.Neon })
		local fire = Instance.new("Fire")
		fire.Size = 4
		fire.Heat = 6
		fire.Color = Color3.fromRGB(255, 140, 50)
		fire.SecondaryColor = Color3.fromRGB(255, 60, 20)
		fire.Parent = flame
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 150, 70)
		light.Range = 14
		light.Brightness = 1.6
		light.Parent = flame
	end
	local anchor = anchorPart(model, position, Vector3.new(6, 5, 6))
	anchor:SetAttribute("Station", kind)
	anchor:SetAttribute("Verb", station.Verb)
	anchor:SetAttribute("StationName", station.Name)
	anchor:SetAttribute("ZoneId", zoneId)
	model.Parent = folder
	CollectionService:AddTag(anchor, STATION_TAG)
	call(getProfessions(), "RegisterStation", zoneId, kind, position)
end

----------------------------------------------------------------------------------------------------
-- Building a zone
----------------------------------------------------------------------------------------------------

local function place(zone: any, folder: Instance, kind: string, def: any, position: Vector3, rng: Random)
	local id = `{zone.Id}:{kind}{#folder:GetChildren() + 1}`
	local model = Instance.new("Model")
	model.Name = "Node_" .. id
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local at = CFrame.new(position) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	if kind == "Herb" then
		buildHerb(model, at, def, rng)
	else
		buildOre(model, at, def, rng)
	end
	local anchor = anchorPart(model, position, Vector3.new(3, 3, 3))
	anchor:SetAttribute("NodeId", id)
	anchor:SetAttribute("NodeKind", kind)
	anchor:SetAttribute("Skill", def.Skill)
	anchor:SetAttribute("Req", def.Req)
	anchor:SetAttribute("Verb", def.Verb)
	anchor:SetAttribute("NodeName", def.Name)
	anchor:SetAttribute("ZoneId", zone.Id)
	anchor:SetAttribute("Tier", def.Tier)
	model.Parent = folder
	CollectionService:AddTag(anchor, NODE_TAG)
	nodes[id] = { Id = id, ZoneId = zone.Id, Def = def, Position = position }
end

local function tryPoint(zone: any, center: Vector3, radius: number, rng: Random, blockers: { any }, taken: { any }): Vector3?
	for _ = 1, 24 do
		local angle = rng:NextNumber(0, math.pi * 2)
		local r = math.sqrt(rng:NextNumber()) * radius
		local point = Vector3.new(center.X + math.cos(angle) * r, zone.FloorY, center.Z + math.sin(angle) * r)
		if Placement.Free(point, blockers, taken) then
			local ok, y = Placement.Floor(zone, point)
			if ok and y then
				local floorPoint = Vector3.new(point.X, y, point.Z)
				if Placement.Clear(floorPoint, Vector3.new(4.5, 5, 4.5)) then
					return floorPoint
				end
			end
		end
	end
	return nil
end

local function buildStations(zone: any, folder: Instance, blockers: { any }, taken: { any })
	local towns = {}
	for _, wp in zone.WaypointList or {} do
		if wp.Town then
			table.insert(towns, wp)
		end
	end
	if #towns == 0 then
		local start = zone.StartWaypoint and zone.Waypoints and zone.Waypoints[zone.StartWaypoint]
		local first = start or (zone.WaypointList and zone.WaypointList[1])
		if first then
			table.insert(towns, first)
		end
	end
	-- (town blockers: the waypoints' own 16-stud ring is fine to stand beside)
	local index = 0
	for _, wp in towns do
		local placed = 0
		local center: Vector3 = wp.Position
		local firstAt: Vector3? = nil
		for _, ring in { 24, 32, 40, 52 } do
			for step = 0, 15 do
				if placed >= 2 then
					break
				end
				local angle = step / 16 * math.pi * 2 + ring * 0.1
				local point = Vector3.new(center.X + math.cos(angle) * ring, zone.FloorY, center.Z + math.sin(angle) * ring)
				local spaced = firstAt == nil or (Vector3.new(point.X - firstAt.X, 0, point.Z - firstAt.Z).Magnitude >= 9 and (Vector3.new(point.X - firstAt.X, 0, point.Z - firstAt.Z).Magnitude <= 22))
				if spaced and Placement.Free(point, blockers, taken) then
					local ok, y = Placement.Floor(zone, point)
					if ok and y and Placement.Clear(Vector3.new(point.X, y, point.Z), Vector3.new(7, 5, 7)) then
						placed += 1
						index += 1
						local at = Vector3.new(point.X, y, point.Z)
						local facing = math.atan2(center.X - at.X, center.Z - at.Z) -- toward the waypoint
						buildStation(folder, zone.Id, if placed == 1 then "Alchemy" else "Cooking", at, facing, index)
						firstAt = firstAt or at
						table.insert(taken, { Position = Vector3.new(at.X, 0, at.Z), Radius = 10 })
					end
				end
			end
			if placed >= 2 then
				break
			end
		end
		if placed < 2 then
			warn(`[GatheringService] {zone.Id}: only {placed} station(s) fit near waypoint {wp.Id}`)
		end
	end
end

local function buildZone(zone: any)
	local defs = Professions.Nodes[zone.Id]
	local folder = Instance.new("Folder")
	folder.Name = "Gathering"
	local stationFolder = Instance.new("Folder")
	stationFolder.Name = "Stations"
	stationFolder.Parent = folder
	local nodeFolder = Instance.new("Folder")
	nodeFolder.Name = "Nodes"
	nodeFolder.Parent = folder
	-- forget the old build's nodes
	for id, node in nodes do
		if node.ZoneId == zone.Id then
			nodes[id] = nil
		end
	end
	call(getProfessions(), "ClearStations", zone.Id)
	table.insert(Placement.Ignore, folder)
	local blockers = Placement.Blockers(zone, { SafeZones = true })
	local townBlockers = Placement.Blockers(zone, { SafeZones = false })
	local taken = {}
	local origin = zone.Origin
	local data = zone.Data or {}
	local rng = Random.new(hashString(zone.Id))
	if defs then
		local regions = data.Regions or {}
		local areas = {}
		for _, region in regions do
			if typeof(region.Center) == "Vector3" then
				table.insert(areas, { Center = Vector3.new(origin.X + region.Center.X, zone.FloorY, origin.Z + region.Center.Z), Radius = (tonumber(region.Radius) or 80) * 0.9 })
			end
		end
		if #areas == 0 then
			local region = zone.Region
			table.insert(areas, { Center = region.Center, Radius = math.min(region.HalfSizeX, region.HalfSizeZ) * 0.8 })
		end
		local perArea = if #areas == 1 then 6 else 1
		for _, area in areas do
			for _, kind in { "Herb", "Ore" } do
				local count = (if kind == "Herb" then HERBS_PER_REGION else ORES_PER_REGION) * perArea
				for _ = 1, count do
					if #nodeFolder:GetChildren() >= MAX_NODES_PER_ZONE then
						break
					end
					local point = tryPoint(zone, area.Center, area.Radius, rng, blockers, taken)
					if point then
						place(zone, nodeFolder, kind, defs[kind], point, rng)
						table.insert(taken, { Position = Vector3.new(point.X, 0, point.Z), Radius = NODE_SPACING })
					end
				end
			end
		end
	end
	buildStations(zone, stationFolder, townBlockers, taken)
	folder.Parent = zone.Folder
	zoneFolders[zone.Id] = folder
	print(`[GatheringService] {zone.Id}: {#nodeFolder:GetChildren()} nodes, {#stationFolder:GetChildren()} stations`)
end

local function pollZones()
	local world = getWorldService()
	if not world or type(world.GetZone) ~= "function" then
		return
	end
	for zoneId in Professions.ZoneTier do
		local ok, zone = pcall(world.GetZone, zoneId)
		if ok and type(zone) == "table" and zone.Built and typeof(zone.Folder) == "Instance" and zone.Folder.Parent then
			local folder = zoneFolders[zoneId]
			if not folder or folder.Parent ~= zone.Folder then
				-- first build or a rebuild: wait a moment for the other builders, then place
				local since = zoneSeen[zoneId]
				if not since then
					zoneSeen[zoneId] = os.clock()
				elseif os.clock() - since >= BUILD_DELAY then
					zoneSeen[zoneId] = nil
					if folder then
						folder:Destroy()
					end
					local built, err = pcall(buildZone, zone)
					if not built then
						warn(`[GatheringService] building {zoneId} failed: {err}`)
						local stub = Instance.new("Folder")
						stub.Name = "Gathering"
						stub.Parent = zone.Folder
						zoneFolders[zoneId] = stub
					end
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Gathering
----------------------------------------------------------------------------------------------------

local function flat(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function publishDepleted(player: Player)
	local list = {}
	local now = os.clock()
	for id, at in depleted[player] or {} do
		if at > now then
			list[id] = at - now
		end
	end
	OnlineNet.Fire(player, "GatherNodes", { Depleted = list })
end

function GatheringService.IsGathering(player: Player): boolean
	return channels[player] ~= nil
end

function GatheringService.Cancel(player: Player, reason: string?)
	local channel = channels[player]
	if not channel then
		return
	end
	channels[player] = nil
	player:SetAttribute("Gathering", nil)
	OnlineNet.Fire(player, "GatherCancel", { NodeId = channel.Node.Id, Reason = reason or "Interrupted." })
end

local function start(player: Player, nodeId: any)
	local professions = getProfessions()
	if not professions or type(nodeId) ~= "string" then
		return
	end
	local node = nodes[nodeId]
	if not node or channels[player] then
		return
	end
	local function refuse(text: string)
		OnlineNet.Toast(player, text, "Warn")
		OnlineNet.Fire(player, "GatherCancel", { NodeId = nodeId, Reason = text })
	end
	if not professions.InWorld(player) or player:GetAttribute("OnlineZone") ~= node.ZoneId then
		return
	end
	local root = professions.Root(player)
	if not root or flat(root.Position, node.Position) > GATHER_RANGE then
		return refuse("Too far away.")
	end
	local until_ = depleted[player] and depleted[player][nodeId]
	if until_ and until_ > os.clock() then
		return refuse("Already gathered. It grows back soon.")
	end
	if player:GetAttribute("Fishing") then
		return refuse("You're fishing.")
	end
	if lastHit[player] and os.clock() - lastHit[player] < COMBAT_LOCK then
		return refuse("You can't do that in combat.")
	end
	local def = node.Def
	local level = professions.Level(player, def.Skill)
	if level < def.Req then
		return refuse(`Requires {def.Skill} {def.Req}.`)
	end
	local duration = Professions.ChannelTime(def, level, professions.BuffValue(player, "GatherSpeed"))
	channels[player] = { Node = node, Ends = os.clock() + duration, Start = root.Position }
	player:SetAttribute("Gathering", def.Kind)
	OnlineNet.Fire(player, "GatherChannel", { NodeId = nodeId, Duration = duration, Name = def.Name, Kind = def.Kind })
end

local rewardRng = Random.new()

local function complete(player: Player, channel: Channel)
	channels[player] = nil
	player:SetAttribute("Gathering", nil)
	local professions = getProfessions()
	if not professions then
		return
	end
	local node = channel.Node
	local def = node.Def
	local level = professions.Level(player, def.Skill)
	local n = rewardRng:NextInteger(def.Yield[1], def.Yield[2])
	if rewardRng:NextNumber() < math.clamp((level - def.Req) * 0.02, 0, 0.4) then
		n += 1
	end
	local items = { { Id = def.Material, N = n } }
	professions.Give(player, def.Material, n)
	if def.Rare and rewardRng:NextNumber() < def.Rare.Chance + math.clamp((level - def.Req) * 0.001, 0, 0.03) then
		professions.Give(player, def.Rare.Id, 1)
		table.insert(items, { Id = def.Rare.Id, N = 1 })
	end
	local xp = professions.AddXp(player, def.Skill, Professions.NodeXp(def, level))
	depleted[player] = depleted[player] or {}
	depleted[player][node.Id] = os.clock() + def.Respawn
	call(getAchievements(), "Progress", player, "Gathered", 1)
	call(getAchievements(), "Progress", player, "Gathered:" .. def.Kind, 1)
	OnlineNet.Fire(player, "GatherDone", { NodeId = node.Id, Items = items, Xp = xp, Skill = def.Skill, Respawn = def.Respawn })
end

local function step()
	local now = os.clock()
	local professions = getProfessions()
	for player, channel in channels do
		local root = professions and professions.Root(player)
		if player.Parent ~= Players or not root or not professions.InWorld(player) then
			channels[player] = nil
			player:SetAttribute("Gathering", nil)
		elseif flat(root.Position, channel.Start) > MOVE_TOLERANCE then
			GatheringService.Cancel(player, "You moved.")
		elseif now >= channel.Ends then
			local ok, err = pcall(complete, player, channel)
			if not ok then
				warn(`[GatheringService] completing a gather failed: {err}`)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("RespawnNodes", function(name: any)
		local player = if typeof(name) == "string" and name ~= "" then Players:FindFirstChild(name) :: Player? else Players:GetPlayers()[1]
		if not player then
			return "no player"
		end
		depleted[player] = {}
		publishDepleted(player)
		return true
	end)
	training.RegisterDebugCommand("GatherNodes", function(zoneId: any)
		local count, stations = 0, 0
		for _, node in nodes do
			if zoneId == nil or node.ZoneId == zoneId then
				count += 1
			end
		end
		for _, anchor in CollectionService:GetTagged(STATION_TAG) do
			if zoneId == nil or anchor:GetAttribute("ZoneId") == zoneId then
				stations += 1
			end
		end
		return { Nodes = count, Stations = stations }
	end)
end

function GatheringService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.On("GatherStart", start)
	OnlineNet.On("GatherCancel", function(player: Player)
		GatheringService.Cancel(player, "Cancelled.")
	end)
	OnlineNet.On("GetState", publishDepleted)
	OnlineNet.On("GatherGetState", publishDepleted)

	local professions = getProfessions()
	if professions and professions.Damaged then
		professions.Damaged:Connect(function(player: Player)
			lastHit[player] = os.clock()
			if channels[player] then
				GatheringService.Cancel(player, "Interrupted!")
			end
		end)
	end
	local function watch(player: Player)
		player:GetAttributeChangedSignal("OnlineZone"):Connect(function()
			GatheringService.Cancel(player, "You left the area.")
			publishDepleted(player)
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player)
		channels[player] = nil
		depleted[player] = nil
		lastHit[player] = nil
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			step()
		end
	end)
	task.spawn(function()
		while true do
			local ok, err = pcall(pollZones)
			if not ok then
				warn(`[GatheringService] poll: {err}`)
			end
			task.wait(POLL)
		end
	end)
	task.defer(registerDebug)
end

return GatheringService
