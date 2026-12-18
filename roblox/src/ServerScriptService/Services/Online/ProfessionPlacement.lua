-- Pantheon Online professions: where gathering nodes, fishing spots and town stations may stand (roblox/ONLINE.md
-- "Gathering, fishing, professions"). Not a service (no Start); GatheringService and FishingService require it.
--
-- A spot is usable when:
--   * a ray from high above lands on Terrain (not a prop, not a collision box) within 2 studs of the zone's FloorY,
--     and the surface there is not water (Floor), or is water (Water: fishing);
--   * no collision part (CanQuery: WorldService's Collision boxes, kit collision, NPC anchors) overlaps a small box
--     standing on it (Clear);
--   * it keeps its distance (Avoid) from the zone's props (data Props: decor is CanQuery = false, so the zone data is
--     read instead), NPCs, waypoints, exits, the gate, safe zones (nodes only), and anything another builder tagged
--     as a world secret / interactive (any CollectionService tag containing "Secret", "Hidden", "Rare", "Shrine",
--     "Chest", "Interact" or "WorldEventObject"), plus the spots already taken.
--
-- API:
--   ProfessionPlacement.Floor(zone, position) -> (ok, y?, material?)
--   ProfessionPlacement.Water(zone, position) -> (ok, y?)          a water surface under the point
--   ProfessionPlacement.Clear(position, size, ignore?) -> boolean   size: the box standing on the floor at position
--   ProfessionPlacement.Blockers(zone, opts) -> { { Position = Vector3, Radius = number } }   (world space)
--       opts = { SafeZones = boolean?, Npcs = boolean? }
--   ProfessionPlacement.Free(position, blockers, extra?) -> boolean
--   ProfessionPlacement.Ignore                                       a Folder list the rays skip (add yours)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local ProfessionPlacement = {}

local FLOOR_TOLERANCE = 2.2
local PROP_RADIUS = 7
local TAG_WORDS = { "Secret", "Hidden", "Rare", "Shrine", "Chest", "Interact", "WorldEventObject", "Treasure", "Cache" }

ProfessionPlacement.Ignore = {} :: { Instance }

local npcsData: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Npcs)
	npcsData = if ok then result else nil
end

local function excluded(): { Instance }
	local list = table.clone(ProfessionPlacement.Ignore)
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	return list
end

local function cast(zone: any, position: Vector3, ignoreWater: boolean): RaycastResult?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded()
	params.IgnoreWater = ignoreWater
	local top = Vector3.new(position.X, zone.FloorY + 80, position.Z)
	return workspace:Raycast(top, Vector3.new(0, -100, 0), params)
end

function ProfessionPlacement.Floor(zone: any, position: Vector3): (boolean, number?, Enum.Material?)
	local hit = cast(zone, position, false)
	if not hit or hit.Instance ~= workspace.Terrain then
		return false, nil, nil
	end
	if hit.Material == Enum.Material.Water or math.abs(hit.Position.Y - zone.FloorY) > FLOOR_TOLERANCE then
		return false, nil, nil
	end
	return true, hit.Position.Y, hit.Material
end

function ProfessionPlacement.Water(zone: any, position: Vector3): (boolean, number?)
	local hit = cast(zone, position, false)
	if hit and hit.Instance == workspace.Terrain and hit.Material == Enum.Material.Water and hit.Position.Y < zone.FloorY + 1.5 then
		return true, hit.Position.Y
	end
	return false, nil
end

function ProfessionPlacement.Clear(position: Vector3, size: Vector3, ignore: { Instance }?): boolean
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local list = excluded()
	for _, item in ignore or {} do
		table.insert(list, item)
	end
	params.FilterDescendantsInstances = list
	local parts = workspace:GetPartBoundsInBox(CFrame.new(position + Vector3.new(0, size.Y / 2 + 0.6, 0)), size, params)
	for _, part in parts do
		if part ~= workspace.Terrain and not part:IsA("Terrain") then
			return false
		end
	end
	return true
end

local function add(list: { any }, position: Vector3, radius: number)
	table.insert(list, { Position = Vector3.new(position.X, 0, position.Z), Radius = radius })
end

local function v3(p: any): Vector3?
	if typeof(p) == "Vector3" then
		return p
	end
	return nil
end

function ProfessionPlacement.Blockers(zone: any, opts: any?): { any }
	local o = opts or {}
	local list = {}
	local data = zone.Data or {}
	local origin = zone.Origin or Vector3.zero
	local function world(x: number, z: number): Vector3
		return Vector3.new(origin.X + x, 0, origin.Z + z)
	end
	for _, entry in data.Props or {} do
		if type(entry) == "table" and type(entry[2]) == "number" and type(entry[3]) == "number" then
			local scale = tonumber(entry[5]) or 1
			add(list, world(entry[2], entry[3]), PROP_RADIUS * math.clamp(scale, 0.5, 3))
		end
	end
	for _, wp in zone.WaypointList or {} do
		if typeof(wp.Position) == "Vector3" then
			add(list, wp.Position, 16)
		end
	end
	for _, exit in data.Exits or {} do
		local c = v3(exit.Center)
		if c then
			local half = v3(exit.HalfSize) or Vector3.new(20, 0, 20)
			add(list, world(c.X, c.Z), math.max(half.X, half.Z) + 12)
		end
	end
	-- camp centres and pack spots: InteractablesService puts its barrels, traps and pillars there (built lazily, so
	-- they can't be seen yet), and nodes in the middle of a pack read badly anyway
	for _, camp in data.Camps or {} do
		local c = v3(camp.Center)
		if c then
			add(list, world(c.X, c.Z), 16)
		end
		for _, spot in camp.Spots or {} do
			local s = v3(spot)
			if s then
				add(list, world(s.X, s.Z), 10)
			end
		end
	end
	if data.Gate and v3(data.Gate.Position) then
		add(list, world(data.Gate.Position.X, data.Gate.Position.Z), 24)
	end
	if data.Boss and v3(data.Boss.Center) then
		add(list, world(data.Boss.Center.X, data.Boss.Center.Z), (tonumber(data.Boss.Radius) or 40) * 0.6)
	end
	if o.SafeZones then
		for _, safe in data.SafeZones or {} do
			local c = v3(safe.Center)
			if c then
				add(list, world(c.X, c.Z), (tonumber(safe.Radius) or 60) + 6)
			end
		end
	end
	if o.Npcs ~= false and npcsData and type(npcsData.ForZone) == "function" then
		local ok, defs = pcall(npcsData.ForZone, zone.Id)
		for _, def in (ok and defs) or {} do
			if typeof(def.Position) == "Vector3" then
				add(list, world(def.Position.X, def.Position.Z), 9)
			end
		end
	end
	-- other builders' interactive things (secrets, chests, shrines, event objects): keep well clear
	for _, tag in CollectionService:GetAllTags() do
		local wanted = false
		for _, word in TAG_WORDS do
			if string.find(tag, word, 1, true) then
				wanted = true
				break
			end
		end
		if wanted then
			for _, instance in CollectionService:GetTagged(tag) do
				local position: Vector3? = nil
				if instance:IsA("BasePart") then
					position = instance.Position
				elseif instance:IsA("Model") then
					local ok, pivot = pcall(instance.GetPivot, instance)
					position = if ok then pivot.Position else nil
				end
				if position then
					add(list, position, 14)
				end
			end
		end
	end
	return list
end

function ProfessionPlacement.Free(position: Vector3, blockers: { any }, extra: { any }?): boolean
	local flat = Vector3.new(position.X, 0, position.Z)
	for _, b in blockers do
		if (flat - b.Position).Magnitude < b.Radius then
			return false
		end
	end
	for _, b in extra or {} do
		if (flat - b.Position).Magnitude < b.Radius then
			return false
		end
	end
	return true
end

return ProfessionPlacement
