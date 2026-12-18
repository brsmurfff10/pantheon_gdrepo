-- Pantheon Online Waygates (roblox/ONLINE.md "Wave 4: Worlds, Regions and Polish", stream B): portals between worlds.
--
-- The hub Waygate stands in Helios' Rest (Shared/Online/Zones/Index Waygates); every world (zone data Kind = "World",
-- Shared/Online/Zones/<Id>.lua with Portal = { RequiredLevel, Name, Title, Blurb, Color, Arrival }) has its own return
-- Waygate by its town. WorldService builds each as a Markers part with attributes Waygate (= gate id), WaygateColor and
-- ZoneId in Workspace.World.<ZoneId>.Markers; this service rescans for them.
--
-- Flow: a player in the world presses F at a Waygate (Controllers/Online/PortalUi) -> action OpenWaygate(gateId) ->
-- OnlineEvent "Waygate" with the destination list -> TRAVEL sends UseWaygate(worldId) -> checks -> "WaygateTravel"
-- (the client's flash) -> WorldService.TravelTo(player, worldId, Portal.Arrival) after a short beat.
--
-- Destinations: the home world (Index.Home: the Outskirts, arriving at Helios' Rest) and every Kind = "World" zone,
-- sorted by RequiredLevel. The one the player stands in is listed as Current (not travellable).
--
-- Checks for UseWaygate: in the world, alive, within USE_RANGE of a Waygate, hero level >= RequiredLevel, not in combat
-- (WorldService.InCombat: dealt or took damage within Config.Online.WaypointCombatLock), not in a Trials run /
-- Online dungeon (attributes InTrial / InOnlineRun, DungeonGateService.IsInDungeon), not already travelling, cooldown.
--
-- OnlineEvent kinds (server -> client):
--   "Waygate"        { GateId, ZoneId, Level, Worlds = { { Id, Name, Title, Blurb, Color, RequiredLevel, LevelMin,
--                    LevelMax, Unlocked, Current, Home } } }
--   "WaygateTravel"  { Id, Name, Title, Color }   (the player is being sent; the client plays the flash)
-- OnlineAction (client -> server):
--   ("OpenWaygate", gateId)   the world list, within USE_RANGE (30) of that gate
--   ("UseWaygate", worldId)   travel, within USE_RANGE of any Waygate in the player's zone
--
-- Config.Online keys read (optional): WaygateUseRange 30, WaygateCooldown 3, WaygateTravelDelay 0.6.
--
-- API: PortalService.Start(), PortalService.Worlds(player?) -> the destination list, PortalService.Gates().
-- Debug (TrainingService.RegisterDebugCommand):
--   PortalOpen(player?)            the world list as if at a Waygate (no range check)
--   PortalTravel(worldId, player?) travel now, skipping level / range / combat checks
--
-- Every other module is optional: lazily required, pcall'd, warned about once.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)

local Services = script.Parent.Parent

local PortalService = {}

-- (player, worldId) -> (reason: string?, arrival: string?): a reason refuses Waygate travel to that world (it shows as
-- locked in the list); an arrival waypoint id overrides the world's Arrival. FactionService: the Sundered Fields are
-- for pledged heroes only, arriving at their own banner's camp. Empty otherwise.
PortalService.TravelGates = {} :: { (Player, string) -> (string?, string?) }

local function gateCheck(player: Player, worldId: string): (string?, string?)
	local arrival = nil
	for _, gate in PortalService.TravelGates do
		local ok, reason, where = pcall(gate, player, worldId)
		if ok and type(reason) == "string" then
			return reason, nil
		end
		if ok and type(where) == "string" then
			arrival = where
		end
	end
	return nil, arrival
end

local function setting(name: string, default: number): number
	local online = (Config :: any).Online
	local value = if type(online) == "table" then online[name] else nil
	return if type(value) == "number" then value else default
end

local USE_RANGE = setting("WaygateUseRange", 30)
local COOLDOWN = setting("WaygateCooldown", 3)
local TRAVEL_DELAY = setting("WaygateTravelDelay", 0.6)

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[PortalService] {message}`)
	end
end

local function lazy(root: Instance, path: string): () -> any
	local cached: any = nil
	return function()
		if cached ~= nil then
			return cached or nil
		end
		local ok, result = pcall(function()
			local node: Instance = root
			for part in string.gmatch(path, "[^/]+") do
				node = node:FindFirstChild(part) or error(`{path} not found`)
			end
			return require(node :: ModuleScript)
		end)
		if ok and type(result) == "table" then
			cached = result
		else
			if ok or not string.find(tostring(result), "not found", 1, true) then
				cached = false
			end
			warnOnce("lazy:" .. path, `optional module {path} unavailable: {result}`)
		end
		return cached or nil
	end
end

local getNet = lazy(Services, "Online/OnlineNet")
local getProfile = lazy(Services, "Online/ProfileService")
local getWorld = lazy(Services, "Online/WorldService")
local getGates = lazy(Services, "Online/DungeonGateService")
local getCombat = lazy(Services, "CombatService")
local getTraining = lazy(Services, "TrainingService")
local getIndex = lazy(ReplicatedStorage, "Shared/Online/Zones/Index")

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[name], ...)
	if not ok then
		warnOnce("call:" .. name .. tostring(result), `{name} failed: {result}`)
	end
	return ok, result
end

local function fire(player: Player, kind: string, data: any)
	call(getNet(), "Fire", player, kind, data)
end

local function toast(player: Player, text: string, kind: string?)
	fire(player, "Toast", { Text = text, Kind = kind or "Info" })
end

----------------------------------------------------------------------------------------------------
-- The worlds
----------------------------------------------------------------------------------------------------

type World = {
	Id: string,
	Name: string,
	Title: string,
	Blurb: string,
	Color: Color3,
	RequiredLevel: number,
	LevelMin: number,
	LevelMax: number,
	Arrival: string?,
	Home: boolean,
}

local worldList: { World }? = nil

local function zoneModule(zoneId: string): any?
	local ok, result = pcall(function()
		local folder = ReplicatedStorage.Shared.Online.Zones
		local module = folder:FindFirstChild(zoneId)
		return if module and module:IsA("ModuleScript") then require(module) else nil
	end)
	return if ok and type(result) == "table" then result else nil
end

local function buildWorlds(): { World }
	if worldList then
		return worldList
	end
	local list: { World } = {}
	local index = getIndex()
	if not index then
		return list
	end
	local home = type(index.Home) == "table" and index.Home or { Zone = "Outskirts", Name = "Helios' Rest" }
	for _, zoneId in index.Zones or {} do
		local data = zoneModule(zoneId)
		if not data then
			continue
		end
		local level = type(data.Level) == "table" and data.Level or { 1, 1 }
		if zoneId == home.Zone then
			table.insert(list, {
				Id = zoneId,
				Name = tostring(home.Name or data.Name or zoneId),
				Title = "Home",
				Blurb = "The oasis town under the burning sun, where every hero's road begins. Return to rest, trade and climb the old road onward.",
				Color = Color3.fromRGB(255, 200, 110),
				RequiredLevel = 1,
				LevelMin = level[1] or 1,
				LevelMax = level[2] or 1,
				Arrival = home.Waypoint,
				Home = true,
			})
		elseif data.Kind == "World" and type(data.Portal) == "table" then
			local portal = data.Portal
			table.insert(list, {
				Id = zoneId,
				Name = tostring(portal.Name or data.Name or zoneId),
				Title = tostring(portal.Title or data.Name or ""),
				Blurb = tostring(portal.Blurb or ""),
				Color = if typeof(portal.Color) == "Color3" then portal.Color else Color3.fromRGB(255, 200, 110),
				RequiredLevel = tonumber(portal.RequiredLevel) or 1,
				LevelMin = level[1] or 1,
				LevelMax = level[2] or 1,
				Arrival = if type(portal.Arrival) == "string" then portal.Arrival else data.StartWaypoint,
				Home = false,
			})
		end
	end
	table.sort(list, function(a, b)
		if a.Home ~= b.Home then
			return a.Home
		end
		return a.RequiredLevel < b.RequiredLevel
	end)
	worldList = list
	return list
end

local function findWorld(worldId: any): World?
	if type(worldId) ~= "string" then
		return nil
	end
	for _, world in buildWorlds() do
		if world.Id == worldId then
			return world
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Players
----------------------------------------------------------------------------------------------------

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function alive(player: Player): boolean
	local character = player.Character
	if not character then
		return false
	end
	local combat = getCombat()
	if combat and type(combat.IsAlive) == "function" then
		local ok, result = pcall(combat.IsAlive, character)
		return ok and result == true
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function heroLevel(player: Player): number
	local ok, hero = call(getProfile(), "Active", player)
	if ok and type(hero) == "table" and type(hero.Level) == "number" then
		return hero.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function zoneOf(player: Player): string?
	local ok, zoneId = call(getWorld(), "ZoneOf", player)
	if ok and type(zoneId) == "string" then
		return zoneId
	end
	local attr = player:GetAttribute("OnlineZone")
	return if type(attr) == "string" then attr else nil
end

local function inWorld(player: Player): boolean
	local ok, result = call(getWorld(), "IsInWorld", player)
	return ok and result == true
end

-- Why the player can't step through right now, or nil.
local function busyReason(player: Player): string?
	if player:GetAttribute("InTrial") or player:GetAttribute("InOnlineRun") then
		return "You can't use a Waygate during a run."
	end
	local ok, inDungeon = call(getGates(), "IsInDungeon", player)
	if ok and inDungeon == true then
		return "You can't use a Waygate during a dungeon run."
	end
	local okCombat, fighting = call(getWorld(), "InCombat", player)
	if okCombat and fighting == true then
		return "You can't use a Waygate in combat."
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Gates (WorldService's Markers parts with the Waygate attribute)
----------------------------------------------------------------------------------------------------

type Gate = { Id: string, ZoneId: string, Part: BasePart }

local gates: { [BasePart]: Gate } = {}

local function scanGates()
	for part in gates do
		if not part.Parent then
			gates[part] = nil
		end
	end
	local root = workspace:FindFirstChild("World")
	if not root then
		return
	end
	for _, zoneFolder in root:GetChildren() do
		local markers = zoneFolder:FindFirstChild("Markers")
		if not markers then
			continue
		end
		for _, part in markers:GetChildren() do
			local id = part:GetAttribute("Waygate")
			if part:IsA("BasePart") and type(id) == "string" and not gates[part] then
				local zoneId = part:GetAttribute("ZoneId") or zoneFolder.Name
				gates[part] = { Id = id, ZoneId = tostring(zoneId), Part = part }
			end
		end
	end
end

-- The nearest Waygate in the player's zone (optionally with id `gateId`) and its planar distance.
local function nearestGate(player: Player, gateId: string?): (Gate?, number)
	local root = rootOf(player)
	if not root then
		return nil, math.huge
	end
	local zoneId = zoneOf(player)
	local best, bestDistance = nil, math.huge
	for _, gate in gates do
		if (gateId == nil or gate.Id == gateId) and (zoneId == nil or gate.ZoneId == zoneId) and gate.Part.Parent then
			local offset = gate.Part.Position - root.Position
			local distance = Vector3.new(offset.X, 0, offset.Z).Magnitude
			if distance < bestDistance then
				best, bestDistance = gate, distance
			end
		end
	end
	return best, bestDistance
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local cooldown: { [Player]: number } = {}
local travelling: { [Player]: boolean } = {}

local function worldsFor(player: Player): { any }
	local level = heroLevel(player)
	local here = zoneOf(player)
	local out = {}
	for _, world in buildWorlds() do
		table.insert(out, {
			Id = world.Id,
			Name = world.Name,
			Title = world.Title,
			Blurb = world.Blurb,
			Color = world.Color,
			RequiredLevel = world.RequiredLevel,
			LevelMin = world.LevelMin,
			LevelMax = world.LevelMax,
			Unlocked = level >= world.RequiredLevel and gateCheck(player, world.Id) == nil,
			Locked = (gateCheck(player, world.Id)),
			Current = world.Id == here,
			Home = world.Home,
		})
	end
	return out
end

local function sendList(player: Player, gate: Gate?)
	fire(player, "Waygate", {
		GateId = if gate then gate.Id else nil,
		ZoneId = zoneOf(player),
		Level = heroLevel(player),
		Worlds = worldsFor(player),
	})
end

local function onOpenWaygate(player: Player, gateId: any)
	if type(gateId) ~= "string" or #gateId > 64 or not inWorld(player) then
		return
	end
	scanGates()
	local gate, distance = nearestGate(player, gateId)
	if not gate or distance > USE_RANGE + 6 then
		return
	end
	sendList(player, gate)
end

local function travel(player: Player, world: World, arrival: string?)
	travelling[player] = true
	cooldown[player] = os.clock()
	fire(player, "WaygateTravel", { Id = world.Id, Name = world.Name, Title = world.Title, Color = world.Color })
	task.delay(TRAVEL_DELAY, function()
		local ok, result = false, nil
		if player.Parent == Players and inWorld(player) then
			ok, result = call(getWorld(), "TravelTo", player, world.Id, arrival or world.Arrival)
		end
		travelling[player] = nil
		if not (ok and result == true) then
			toast(player, "The Waygate flickers and fades. Try again in a moment.", "Error")
		end
	end)
end

local function onUseWaygate(player: Player, worldId: any)
	if travelling[player] or not inWorld(player) then
		return
	end
	if os.clock() - (cooldown[player] or -math.huge) < COOLDOWN then
		return
	end
	local world = findWorld(worldId)
	if not world then
		return
	end
	if world.Id == zoneOf(player) then
		toast(player, `You are already in {world.Name}.`)
		return
	end
	scanGates()
	local _, distance = nearestGate(player, nil)
	if distance > USE_RANGE + 6 then
		toast(player, "Stand at a Waygate to travel.", "Error")
		return
	end
	if not alive(player) then
		return
	end
	local level = heroLevel(player)
	if level < world.RequiredLevel then
		toast(player, `{world.Name} opens at level {world.RequiredLevel}.`, "Error")
		return
	end
	local reason = busyReason(player)
	if reason then
		toast(player, reason, "Error")
		return
	end
	local refused, arrival = gateCheck(player, world.Id)
	if refused then
		toast(player, refused, "Error")
		return
	end
	travel(player, world, arrival)
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

function PortalService.Worlds(player: Player?): { any }
	if player then
		return worldsFor(player)
	end
	local out = {}
	for _, world in buildWorlds() do
		table.insert(out, table.clone(world))
	end
	return out
end

function PortalService.Gates(): { any }
	scanGates()
	local out = {}
	for part, gate in gates do
		table.insert(out, { Id = gate.Id, ZoneId = gate.ZoneId, Position = part.Position })
	end
	return out
end

local started = false
function PortalService.Start()
	if started then
		return
	end
	started = true
	local net = getNet()
	if net and type(net.On) == "function" then
		net.On("OpenWaygate", onOpenWaygate)
		net.On("UseWaygate", onUseWaygate)
	else
		warn("[PortalService] OnlineNet unavailable: Waygates can't be used this session.")
	end

	Players.PlayerRemoving:Connect(function(player)
		cooldown[player] = nil
		travelling[player] = nil
	end)

	local clock = math.huge
	RunService.Heartbeat:Connect(function(dt)
		clock += dt
		if clock >= 4 then
			clock = 0
			local ok, err = pcall(scanGates)
			if not ok then
				warnOnce("scan", `Waygate scan failed: {err}`)
			end
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		local function target(name: any): Player?
			local p = if type(name) == "string" and name ~= "" then Players:FindFirstChild(name) else Players:GetPlayers()[1]
			return if p and p:IsA("Player") then p else nil
		end
		-- PortalOpen(player?): the world list as if standing at a Waygate
		pcall(training.RegisterDebugCommand, "PortalOpen", function(playerName: any)
			local player = target(playerName)
			if not player then
				return "no player"
			end
			scanGates()
			sendList(player, (nearestGate(player, nil)))
			return "sent"
		end)
		-- PortalTravel(worldId, player?): travel now (no level / range / combat checks)
		pcall(training.RegisterDebugCommand, "PortalTravel", function(worldId: any, playerName: any)
			local player = target(playerName)
			local world = findWorld(worldId)
			if not player then
				return "no player"
			end
			if not inWorld(player) then
				return "enter the world first"
			end
			if not world then
				-- a road zone (Yomi, Asphodel): straight to its first waypoint
				local ws = getWorld()
				if ws and type(worldId) == "string" and ws.TravelTo(player, worldId) then
					return worldId
				end
				return "unknown zone (Outskirts, Yomi, Asphodel, Olympus, Frostveil, Labyrinth, Gehenna, Pandemonium)"
			end
			travel(player, world)
			return world.Id
		end)
	end
end

return PortalService
