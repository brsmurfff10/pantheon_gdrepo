-- Pantheon Online fog of war (ONLINE.md "Overhaul: the Godforged", Map). Each zone is cut into a grid of CellSize
-- (40-stud) cells over its Region (zone-local; cell index = row * Cols + col, 0-based, row 0 = the north edge at
-- Region.Center.Z - HalfSizeZ, col 0 = the west edge). While a hero is InWorld, every cell whose centre lies within
-- RevealRadius (70 studs) of them is discovered, for good.
--
-- Saved: Hero.Discovered[zoneId] = { cell index, ... } (sorted; ProfileService's sanitizer keeps integer lists), via
-- ProfileService.Active(player) + MarkDirty(player).
--
-- OnlineEvent "Discovery" { ZoneId, Cells, Cols, Rows, CellSize, MinX, MinZ, Count } to the hero:
--   on entering the world / changing zone (every zone the hero has discovered, the current one first) and whenever
--   new cells are found (throttled to one per SendGap seconds). Cells = the bitmask as text, 6 cells per character,
--   low bit first, alphabet "A-Za-z0-9-_" (value 0..63), so cell i is bit (i % 6) of character floor(i / 6) + 1.
--   MinX / MinZ = the grid's north-west corner (zone-local studs). Controllers/Online/MapKit decodes it.
-- OnlineAction "GetDiscovery" (zoneId?) re-sends one zone (or all).
--
-- API:
--   DiscoveryService.Start()
--   DiscoveryService.Grid(zoneId) -> { Cols, Rows, CellSize, MinX, MinZ }?
--   DiscoveryService.IsDiscovered(player, zoneId, localPosition: Vector3) -> boolean
--   DiscoveryService.Reveal(player, zoneId, localPosition?, radius?) -> number (cells newly found; all when no position)
--   DiscoveryService.Count(player, zoneId) -> (found, total)
-- Debug (TrainingService.RegisterDebugCommand): WorldRevealMap(player?, zoneId?), WorldResetMap(player?, zoneId?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local DiscoveryService = {}

local CELL_SIZE = 40
local REVEAL_RADIUS = 70
local TICK = 0.5
local SEND_GAP = 1.5
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

local Services = script.Parent.Parent

type ZoneState = { Bits: { [number]: boolean }, Count: number, Pending: boolean, LastSent: number }
type PlayerState = { Hero: any, ZoneId: string?, Zones: { [string]: ZoneState } }

local states: { [Player]: PlayerState } = {}
local grids: { [string]: any } = {}
local started = false

----------------------------------------------------------------------------------------------------
-- Lazy modules
----------------------------------------------------------------------------------------------------

local cache: { [string]: any } = {}
local function service(path: string): any
	local cached = cache[path]
	if cached ~= nil then
		return cached or nil
	end
	local node: Instance? = Services
	for part in string.gmatch(path, "[^/]+") do
		node = node and node:FindFirstChild(part)
	end
	if not (node and node:IsA("ModuleScript")) then
		return nil -- may not exist (yet): look again next time
	end
	local ok, result = pcall(require, node)
	if not ok then
		warn(`[DiscoveryService] {path} failed to load: {result}`)
	end
	cache[path] = if ok and type(result) == "table" then result else false
	return cache[path] or nil
end

local function call(module: any, fn: string, ...): any
	if module and type(module[fn]) == "function" then
		local ok, result = pcall(module[fn], ...)
		if ok then
			return result
		end
		warn(`[DiscoveryService] {fn} failed: {result}`)
	end
	return nil
end

local function fire(player: Player, kind: string, data: any)
	local net = service("Online/OnlineNet")
	if net then
		call(net, "Fire", player, kind, data)
		return
	end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("OnlineEvent")
	if remote and remote:IsA("RemoteEvent") then
		remote:FireClient(player, kind, data)
	end
end

----------------------------------------------------------------------------------------------------
-- Grid
----------------------------------------------------------------------------------------------------

local function zoneModule(zoneId: string): any
	local world = service("Online/WorldService")
	local record = world and call(world, "GetZone", zoneId)
	if type(record) == "table" and type(record.Data) == "table" then
		return record.Data
	end
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local online = shared and shared:FindFirstChild("Online")
	local zones = online and online:FindFirstChild("Zones")
	local module = zones and zones:FindFirstChild(zoneId)
	if module and module:IsA("ModuleScript") then
		local ok, data = pcall(require, module)
		if ok and type(data) == "table" then
			return data
		end
	end
	return nil
end

function DiscoveryService.Grid(zoneId: string): any
	local grid = grids[zoneId]
	if grid then
		return grid
	end
	local data = zoneModule(zoneId)
	local region = data and data.Region
	if type(region) ~= "table" then
		return nil
	end
	local center = if typeof(region.Center) == "Vector3" then region.Center else Vector3.zero
	local hx, hz = tonumber(region.HalfSizeX) or 500, tonumber(region.HalfSizeZ) or 400
	grid = {
		CellSize = CELL_SIZE,
		MinX = center.X - hx,
		MinZ = center.Z - hz,
		Cols = math.max(math.ceil(hx * 2 / CELL_SIZE), 1),
		Rows = math.max(math.ceil(hz * 2 / CELL_SIZE), 1),
	}
	grids[zoneId] = grid
	return grid
end

local function originOf(zoneId: string): Vector3?
	local world = service("Online/WorldService")
	local record = world and call(world, "GetZone", zoneId)
	if type(record) == "table" and typeof(record.Origin) == "Vector3" then
		return record.Origin
	end
	local folder = workspace:FindFirstChild("World")
	local zoneFolder = folder and folder:FindFirstChild(zoneId)
	local origin = zoneFolder and zoneFolder:GetAttribute("Origin")
	return if typeof(origin) == "Vector3" then origin else nil
end

local function encode(bits: { [number]: boolean }, total: number): string
	local chars = table.create(math.ceil(total / 6))
	for c = 0, math.ceil(total / 6) - 1 do
		local value = 0
		for b = 0, 5 do
			if bits[c * 6 + b] then
				value += bit32.lshift(1, b)
			end
		end
		chars[c + 1] = string.sub(ALPHABET, value + 1, value + 1)
	end
	return table.concat(chars)
end

----------------------------------------------------------------------------------------------------
-- Player state
----------------------------------------------------------------------------------------------------

local function heroOf(player: Player): any
	local profiles = service("Online/ProfileService")
	local hero = profiles and call(profiles, "Active", player)
	return if type(hero) == "table" then hero else nil
end

local function stateOf(player: Player): PlayerState?
	local hero = heroOf(player)
	if not hero then
		states[player] = nil
		return nil
	end
	local state = states[player]
	if not state or state.Hero ~= hero then
		state = { Hero = hero, ZoneId = nil, Zones = {} }
		states[player] = state
	end
	return state
end

local function zoneState(state: PlayerState, zoneId: string): ZoneState?
	local zs = state.Zones[zoneId]
	if zs then
		return zs
	end
	local grid = DiscoveryService.Grid(zoneId)
	if not grid then
		return nil
	end
	local total = grid.Cols * grid.Rows
	zs = { Bits = {}, Count = 0, Pending = false, LastSent = 0 }
	local saved = type(state.Hero.Discovered) == "table" and state.Hero.Discovered[zoneId] or nil
	if type(saved) == "table" then
		for _, index in saved do
			if type(index) == "number" and index % 1 == 0 and index >= 0 and index < total and not zs.Bits[index] then
				zs.Bits[index] = true
				zs.Count += 1
			end
		end
	end
	state.Zones[zoneId] = zs
	return zs
end

local function save(player: Player, state: PlayerState, zoneId: string, zs: ZoneState)
	local list = table.create(zs.Count)
	for index in zs.Bits do
		table.insert(list, index)
	end
	table.sort(list)
	if type(state.Hero.Discovered) ~= "table" then
		state.Hero.Discovered = {}
	end
	state.Hero.Discovered[zoneId] = list
	local profiles = service("Online/ProfileService")
	call(profiles, "MarkDirty", player)
end

local function send(player: Player, state: PlayerState, zoneId: string)
	local zs = zoneState(state, zoneId)
	local grid = DiscoveryService.Grid(zoneId)
	if not zs or not grid then
		return
	end
	zs.Pending = false
	zs.LastSent = os.clock()
	fire(player, "Discovery", {
		ZoneId = zoneId,
		Cells = encode(zs.Bits, grid.Cols * grid.Rows),
		Cols = grid.Cols,
		Rows = grid.Rows,
		CellSize = grid.CellSize,
		MinX = grid.MinX,
		MinZ = grid.MinZ,
		Count = zs.Count,
	})
end

-- Every zone this hero has data for (the current one first).
local function sendAll(player: Player, state: PlayerState)
	if state.ZoneId then
		send(player, state, state.ZoneId)
	end
	if type(state.Hero.Discovered) == "table" then
		for zoneId in state.Hero.Discovered do
			if typeof(zoneId) == "string" and zoneId ~= state.ZoneId and DiscoveryService.Grid(zoneId) then
				send(player, state, zoneId)
			end
		end
	end
end

-- Marks the cells within `radius` of the zone-local point; returns how many were new.
local function revealAt(zs: ZoneState, grid: any, x: number, z: number, radius: number): number
	local size = grid.CellSize
	local c0 = math.max(math.floor((x - radius - grid.MinX) / size), 0)
	local c1 = math.min(math.floor((x + radius - grid.MinX) / size), grid.Cols - 1)
	local r0 = math.max(math.floor((z - radius - grid.MinZ) / size), 0)
	local r1 = math.min(math.floor((z + radius - grid.MinZ) / size), grid.Rows - 1)
	local found = 0
	local r2 = radius * radius
	for row = r0, r1 do
		local cz = grid.MinZ + (row + 0.5) * size - z
		for col = c0, c1 do
			local index = row * grid.Cols + col
			if not zs.Bits[index] then
				local cx = grid.MinX + (col + 0.5) * size - x
				if cx * cx + cz * cz <= r2 then
					zs.Bits[index] = true
					zs.Count += 1
					found += 1
				end
			end
		end
	end
	return found
end

local function currentZone(player: Player): string?
	if player:GetAttribute("InWorld") ~= true then
		return nil
	end
	local world = service("Online/WorldService")
	local zoneId = world and call(world, "ZoneOf", player)
	if typeof(zoneId) ~= "string" then
		zoneId = player:GetAttribute("OnlineZone")
	end
	return if typeof(zoneId) == "string" then zoneId else nil
end

local function tickPlayer(player: Player)
	local zoneId = currentZone(player)
	local state = if zoneId then stateOf(player) else states[player]
	if not state then
		return
	end
	if not zoneId then
		state.ZoneId = nil
		return
	end
	local entered = state.ZoneId ~= zoneId
	state.ZoneId = zoneId
	local zs = zoneState(state, zoneId)
	local grid = DiscoveryService.Grid(zoneId)
	local origin = originOf(zoneId)
	if not zs or not grid or not origin then
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		local here = root.Position - origin
		if revealAt(zs, grid, here.X, here.Z, REVEAL_RADIUS) > 0 then
			zs.Pending = true
			save(player, state, zoneId, zs)
		end
	end
	if entered then
		sendAll(player, state)
	elseif zs.Pending and os.clock() - zs.LastSent >= SEND_GAP then
		send(player, state, zoneId)
	end
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

function DiscoveryService.IsDiscovered(player: Player, zoneId: string, localPosition: Vector3): boolean
	local state = stateOf(player)
	local zs = state and zoneState(state, zoneId)
	local grid = DiscoveryService.Grid(zoneId)
	if not zs or not grid then
		return false
	end
	local col = math.floor((localPosition.X - grid.MinX) / grid.CellSize)
	local row = math.floor((localPosition.Z - grid.MinZ) / grid.CellSize)
	if col < 0 or row < 0 or col >= grid.Cols or row >= grid.Rows then
		return false
	end
	return zs.Bits[row * grid.Cols + col] == true
end

function DiscoveryService.Reveal(player: Player, zoneId: string, localPosition: Vector3?, radius: number?): number
	local state = stateOf(player)
	local zs = state and zoneState(state, zoneId)
	local grid = DiscoveryService.Grid(zoneId)
	if not state or not zs or not grid then
		return 0
	end
	local found = 0
	if localPosition then
		found = revealAt(zs, grid, localPosition.X, localPosition.Z, radius or REVEAL_RADIUS)
	else
		for index = 0, grid.Cols * grid.Rows - 1 do
			if not zs.Bits[index] then
				zs.Bits[index] = true
				zs.Count += 1
				found += 1
			end
		end
	end
	if found > 0 then
		save(player, state, zoneId, zs)
		send(player, state, zoneId)
	end
	return found
end

function DiscoveryService.Count(player: Player, zoneId: string): (number, number)
	local state = stateOf(player)
	local zs = state and zoneState(state, zoneId)
	local grid = DiscoveryService.Grid(zoneId)
	return if zs then zs.Count else 0, if grid then grid.Cols * grid.Rows else 0
end

local function registerDebugCommands()
	local training = service("TrainingService")
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local function target(name: any): Player?
		if typeof(name) == "string" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	pcall(training.RegisterDebugCommand, "WorldRevealMap", function(name: any, zoneId: any)
		local player = target(name)
		local zone = if typeof(zoneId) == "string" then zoneId elseif player then currentZone(player) else nil
		if player and zone then
			return DiscoveryService.Reveal(player, zone)
		end
		return 0
	end)
	pcall(training.RegisterDebugCommand, "WorldResetMap", function(name: any, zoneId: any)
		local player = target(name)
		local state = player and stateOf(player)
		local zone = if typeof(zoneId) == "string" then zoneId elseif player then currentZone(player) else nil
		if player and state and zone then
			state.Zones[zone] = { Bits = {}, Count = 0, Pending = false, LastSent = 0 }
			save(player, state, zone, state.Zones[zone])
			send(player, state, zone)
		end
		return true
	end)
end

function DiscoveryService.Start()
	if started then
		return
	end
	started = true
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
	local net = service("Online/OnlineNet")
	if net and type(net.On) == "function" then
		net.On("GetDiscovery", function(player: Player, zoneId: any)
			local state = stateOf(player)
			if not state then
				return
			end
			if typeof(zoneId) == "string" and #zoneId <= 64 then
				if DiscoveryService.Grid(zoneId) then
					send(player, state, zoneId)
				end
			else
				sendAll(player, state)
			end
		end)
	end
	if RunService:IsStudio() then
		task.defer(registerDebugCommands)
	end
	task.spawn(function()
		while true do
			task.wait(TICK)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(tickPlayer, player)
				if not ok then
					warn(`[DiscoveryService] {player.Name}: {err}`)
				end
			end
		end
	end)
end

return DiscoveryService
