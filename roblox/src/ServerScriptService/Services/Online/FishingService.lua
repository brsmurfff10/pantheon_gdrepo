-- Pantheon Online fishing (roblox/ONLINE.md "Gathering, fishing, professions"): fishing spots at every zone's water,
-- the cast / bite / fight session, the catch roll (Shared/Online/Fish: species by zone, time of day, weather and
-- rarity), the journal and the trophy announcements. Skills, materials and the fishmonger live in ProfessionService.
--
-- Spots (built once per zone, a few seconds after WorldService has built it):
--   Workspace.World.<ZoneId>.Fishing.Spot_<n>: an invisible anchor tagged "FishingSpot" where the angler stands
--   (attributes SpotId, ZoneId, Water = Vector3 where the bobber lands, Pool = true for a built pond). Found from:
--     1. the zone's docks (WorldService "DockDeck" parts): the deck's far end, over the water;
--     2. the banks of the zone's water (Terrain fill entries of Material "Water" below the floor: round ponds and
--        river / canal / sea blocks), sampled along their edges;
--     3. none found (e.g. the sky-island Olympus): a small spring pool is built 52-118 studs out from the town waypoint.
--   Every candidate is checked in the world (ProfessionPlacement): dry floor to stand on, real Terrain water under
--   the bobber, no collision box, away from props, NPCs, waypoints, exits and other builders' secrets; spots keep
--   SPOT_SPACING apart, at most MAX_SPOTS per zone.
--
-- Session (one per player; server-authoritative timers):
--   FishCast(spotId)   in the world, that zone, within CAST_RANGE of the spot, not gathering, not hit for 3 s ->
--                      state Wait; a bite comes after 4-11 s (faster with Fishing skill; a Glimmer Lure from the bag is
--                      spent per cast when you carry one: x0.6 and luck). Fires "FishCast".
--   bite               state Bite for BITE_WINDOW s: "FishBite". FishHook() in time -> the fish is rolled now, state
--                      Fight: "FishFight" { Rarity, Difficulty, Known, Name? }. Too early -> "FishSpook" (the bite is
--                      pushed back); too late -> "FishMiss" and another bite later (3 misses end the session).
--   FishLand(true)     after at least Fish.MinFight(difficulty) seconds of fighting -> the catch: the fish into the
--                      materials bag, the journal (count, best weight), Fishing XP, achievement stats; "FishCaught".
--                      A Trophy is announced to everyone in the zone. FishLand(false, "Snap" | "Escape") or a fight
--                      past Fish.MaxFight -> "FishEnd".
--   Moving more than MOVE_TOLERANCE studs, taking damage, leaving the zone or FishStop() ends it ("FishEnd").
-- Player attributes (every client may draw the rod, line and bobber): Fishing = true, FishingWater = Vector3,
--   FishingState = "Wait" | "Bite" | "Fight".
--
-- OnlineAction handled: FishCast(spotId), FishHook(), FishLand(success, reason?), FishStop().
-- OnlineEvent fired: "FishCast" { SpotId, Water, Lure }, "FishBite" { Window }, "FishSpook", "FishMiss" { Left },
--   "FishFight" { Rarity, Difficulty, Known, Name?, Size }, "FishCaught" { Id, Name, Rarity, Weight, New, Record, Xp,
--   Price }, "FishEnd" { Reason }, "Toast".
-- API: FishingService.Start(), FishingService.IsFishing(player) -> boolean, FishingService.Stop(player, reason?)
-- Debug: SpawnFishBite(playerName?) (the bite comes now), FishSpots(zoneId?) -> spot count.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Fish = require(ReplicatedStorage.Shared.Online.Fish)
local Professions = require(ReplicatedStorage.Shared.Online.Professions)
local OnlineNet = require(script.Parent.OnlineNet)
local Placement = require(script.Parent.ProfessionPlacement)

local getWorldService = OnlineNet.Lazy("Online/WorldService")
local getProfessions = OnlineNet.Lazy("Online/ProfessionService")
local getClock = OnlineNet.Lazy("Online/WorldClockService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getTraining = OnlineNet.Lazy("TrainingService")
local getProfileProxy = OnlineNet.Lazy("Online/ProfileService")
local getGathering = OnlineNet.Lazy("Online/GatheringService")

local FishingService = {}

local SPOT_TAG = "FishingSpot"
local MAX_SPOTS = 12
local SPOT_SPACING = 40
local CAST_RANGE = 11
local MOVE_TOLERANCE = 3
local BITE_WINDOW = 1.25
local LATENCY_SLACK = 0.45
local MAX_MISSES = 3
local COMBAT_LOCK = 3
local BUILD_DELAY = 3.5
local POLL = 2

type Spot = { Id: string, ZoneId: string, Stand: Vector3, Water: Vector3 }
type Session = {
	Spot: Spot,
	State: string,
	Stand: Vector3,
	BiteAt: number,
	BiteUntil: number,
	Misses: number,
	Lure: boolean,
	Fish: any?,
	Weight: number?,
	FightStart: number,
}

local spots: { [string]: Spot } = {}
local zoneFolders: { [string]: Instance } = {}
local zoneSeen: { [string]: number } = {}
local sessions: { [Player]: Session } = {}
local lastHit: { [Player]: number } = {}
local rng = Random.new()
local started = false

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function flat(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function hashString(s: string): number
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 2147483647
	end
	return h
end

----------------------------------------------------------------------------------------------------
-- Finding spots
----------------------------------------------------------------------------------------------------

-- { Stand, Water, Dock? } candidates (world space, Y = the zone floor) from the zone's water fill entries.
local function bankCandidates(zone: any): { any }
	local list = {}
	local data = zone.Data or {}
	local origin: Vector3 = zone.Origin
	local floorLocal = tonumber(data.FloorY) or 0
	for _, shape in data.Terrain or {} do
		if type(shape) == "table" and shape.Material == "Water" and typeof(shape.Center) == "Vector3" and shape.Center.Y < floorLocal then
			local c = Vector3.new(origin.X + shape.Center.X, zone.FloorY, origin.Z + shape.Center.Z)
			if shape.Shape == "Cylinder" or shape.Shape == "Ball" then
				local r = tonumber(shape.Radius) or 8
				for k = 0, 7 do
					local a = k / 8 * math.pi * 2
					local dir = Vector3.new(math.cos(a), 0, math.sin(a))
					table.insert(list, { Stand = c + dir * (r + 4.5), Water = c + dir * math.max(r - 5, 0) })
				end
			elseif shape.Shape == "Block" and typeof(shape.Size) == "Vector3" then
				local yaw = math.rad(tonumber(shape.Yaw) or 0)
				local xAxis = Vector3.new(math.cos(yaw), 0, -math.sin(yaw))
				local zAxis = Vector3.new(math.sin(yaw), 0, math.cos(yaw))
				local hx, hz = shape.Size.X / 2, shape.Size.Z / 2
				-- along the long sides (and the short ones of a wide body of water)
				for _, pair in { { zAxis, hz, xAxis, hx }, { xAxis, hx, zAxis, hz } } do
					local along, halfAlong, across, halfAcross = pair[1], pair[2], pair[3], pair[4]
					if halfAlong > 12 then
						local steps = math.clamp(math.floor(halfAlong * 2 / 45), 1, 12)
						for i = 0, steps do
							local t = -halfAlong + 10 + (halfAlong * 2 - 20) * (i / math.max(steps, 1))
							for _, side in { -1, 1 } do
								table.insert(list, {
									Stand = c + along * t + across * side * (halfAcross + 4.5),
									Water = c + along * t + across * side * math.max(halfAcross - 5, 0),
								})
							end
						end
					end
				end
			end
		end
	end
	return list
end

local function dockCandidates(zone: any): { any }
	local list = {}
	for _, part in zone.Folder:GetDescendants() do
		if part:IsA("BasePart") and part.Name == "DockDeck" then
			local cf = part.CFrame
			local stand = (cf * CFrame.new(0, 0, -part.Size.Z / 2 + 2.5)).Position
			local water = (cf * CFrame.new(0, 0, -part.Size.Z / 2 - 6)).Position
			table.insert(list, { Stand = Vector3.new(stand.X, part.Position.Y + part.Size.Y / 2, stand.Z), Water = Vector3.new(water.X, zone.FloorY, water.Z), Dock = true })
		end
	end
	return list
end

local function addSpot(zone: any, folder: Instance, stand: Vector3, water: Vector3, pool: boolean?)
	local id = `{zone.Id}:F{#folder:GetChildren() + 1}`
	local anchor = Instance.new("Part")
	anchor.Name = "Spot_" .. id
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(2, 2, 2)
	anchor.CFrame = CFrame.lookAt(stand + Vector3.new(0, 1, 0), Vector3.new(water.X, stand.Y + 1, water.Z))
	anchor:SetAttribute("SpotId", id)
	anchor:SetAttribute("ZoneId", zone.Id)
	anchor:SetAttribute("Water", water)
	if pool then
		anchor:SetAttribute("Pool", true)
	end
	anchor.Parent = folder
	CollectionService:AddTag(anchor, SPOT_TAG)
	spots[id] = { Id = id, ZoneId = zone.Id, Stand = stand, Water = water }
end

-- The spring pool's look per zone (visual polish step 3): the water, its bed and its rim stones, so a town's pool
-- belongs to its world (a green oasis spring in the desert, a grey-green Styx well in Asphodel, a lava basin in
-- Gehenna, a brimstone pool in Pandemonium) instead of the same flat blue disc everywhere.
local POOL_STYLES: { [string]: any } = {
	Outskirts = { Water = Color3.fromRGB(52, 132, 118), Transparency = 0.25, Bed = Color3.fromRGB(46, 70, 56), Rim = Enum.Material.Sandstone, RimColor = Color3.fromRGB(196, 160, 118) },
	Yomi = { Water = Color3.fromRGB(54, 90, 84), Transparency = 0.2, Bed = Color3.fromRGB(40, 46, 40), Rim = Enum.Material.Slate, RimColor = Color3.fromRGB(100, 102, 104) },
	Asphodel = { Water = Color3.fromRGB(92, 116, 108), Transparency = 0.2, Bed = Color3.fromRGB(42, 50, 48), Rim = Enum.Material.Limestone, RimColor = Color3.fromRGB(168, 170, 166) },
	Olympus = { Water = Color3.fromRGB(104, 168, 186), Transparency = 0.3, Bed = Color3.fromRGB(96, 122, 130), Rim = Enum.Material.Marble, RimColor = Color3.fromRGB(222, 216, 202) },
	Frostveil = { Water = Color3.fromRGB(40, 70, 90), Transparency = 0.2, Bed = Color3.fromRGB(24, 36, 46), Rim = Enum.Material.Slate, RimColor = Color3.fromRGB(122, 130, 142) },
	Labyrinth = { Water = Color3.fromRGB(42, 150, 148), Transparency = 0.25, Bed = Color3.fromRGB(64, 112, 108), Rim = Enum.Material.Limestone, RimColor = Color3.fromRGB(212, 196, 162) },
	-- a lava basin: crusted lava, no glass, no reflections
	Gehenna = { Water = Color3.fromRGB(200, 84, 36), Material = Enum.Material.CrackedLava, Transparency = 0, Reflectance = 0, Bed = Color3.fromRGB(40, 20, 16), Rim = Enum.Material.Basalt, RimColor = Color3.fromRGB(56, 48, 48) },
	-- a brimstone pool: dark violet, glassy
	Pandemonium = { Water = Color3.fromRGB(70, 46, 92), Transparency = 0.1, Reflectance = 0.4, Bed = Color3.fromRGB(22, 16, 30), Rim = Enum.Material.Basalt, RimColor = Color3.fromRGB(58, 52, 66) },
}
local DEFAULT_POOL = { Water = Color3.fromRGB(70, 150, 210), Transparency = 0.15, Bed = Color3.fromRGB(40, 60, 80), Rim = Enum.Material.Slate, RimColor = Color3.fromRGB(150, 146, 140) }

-- A small spring pool (zones without reachable water): a stone ring round a still pool in the zone's style.
local function buildPool(zone: any, folder: Instance, blockers: { any }): boolean
	local wp = (zone.StartWaypoint and zone.Waypoints and zone.Waypoints[zone.StartWaypoint]) or (zone.WaypointList and zone.WaypointList[1])
	if not wp then
		return false
	end
	local center: Vector3 = wp.Position
	-- outer rings first so the pool never sits in the spawn plaza; the inner rings are a last resort
	for _, ring in { 70, 85, 100, 118, 52 } do
		for step = 0, 11 do
			local angle = step / 12 * math.pi * 2 + 0.4
			local p = Vector3.new(center.X + math.cos(angle) * ring, zone.FloorY, center.Z + math.sin(angle) * ring)
			if Placement.Free(p, blockers) then
				local ok, y = Placement.Floor(zone, p)
				if ok and y and Placement.Clear(Vector3.new(p.X, y, p.Z), Vector3.new(20, 4, 20)) then
					local at = Vector3.new(p.X, y, p.Z)
					local model = Instance.new("Model")
					model.Name = "SpringPool"
					model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
					local function part(props: { [string]: any })
						local x = Instance.new("Part")
						x.Anchored = true
						x.CanCollide = false
						x.CanQuery = false
						x.CanTouch = false
						for k, v in props do
							(x :: any)[k] = v
						end
						x.Parent = model
						return x
					end
					local style = POOL_STYLES[zone.Id] or DEFAULT_POOL
					part({ Name = "Water", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 15, 15), CFrame = CFrame.new(at + Vector3.new(0, 0.35, 0)) * CFrame.Angles(0, 0, math.rad(90)), Material = style.Material or Enum.Material.Glass, Color = style.Water, Transparency = style.Transparency, Reflectance = style.Reflectance or 0.25, CastShadow = false })
					part({ Name = "Bed", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 15.5, 15.5), CFrame = CFrame.new(at + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Slate, Color = style.Bed, CastShadow = false })
					-- rim stones of uneven size, a little jittered, so the ring isn't a perfect gear
					local jitter = Random.new(hashString(zone.Id) + 7)
					for i = 1, 14 do
						local a = (i + jitter:NextNumber(-0.2, 0.2)) / 14 * math.pi * 2
						local w = jitter:NextNumber(1.9, 2.8)
						part({
							Name = "Rim",
							Size = Vector3.new(w, jitter:NextNumber(0.8, 1.25), jitter:NextNumber(1.2, 1.7)),
							CFrame = CFrame.new(at + Vector3.new(math.cos(a) * 8, 0.45, math.sin(a) * 8)) * CFrame.Angles(0, -a + math.pi / 2 + jitter:NextNumber(-0.15, 0.15), 0),
							Material = style.Rim,
							Color = style.RimColor,
						})
					end
					model.Parent = folder
					-- the angler stands on the rim facing the middle
					local dir = (center - at)
					dir = Vector3.new(dir.X, 0, dir.Z)
					dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(0, 0, 1)
					addSpot(zone, folder, at + dir * 10, at + Vector3.new(0, 0.5, 0), true)
					return true
				end
			end
		end
	end
	return false
end

local function buildZone(zone: any)
	local folder = Instance.new("Folder")
	folder.Name = "Fishing"
	for id, spot in spots do
		if spot.ZoneId == zone.Id then
			spots[id] = nil
		end
	end
	table.insert(Placement.Ignore, folder)
	local blockers = Placement.Blockers(zone, { SafeZones = false })
	local taken = {}
	local count = 0
	local candidates = dockCandidates(zone)
	local banks = bankCandidates(zone)
	-- shuffle the banks (seeded) so the cap spreads spots over every pond and river
	local shuffle = Random.new(hashString(zone.Id))
	for i = #banks, 2, -1 do
		local j = shuffle:NextInteger(1, i)
		banks[i], banks[j] = banks[j], banks[i]
	end
	for _, c in banks do
		table.insert(candidates, c)
	end
	for _, c in candidates do
		if count >= MAX_SPOTS then
			break
		end
		local stand: Vector3 = c.Stand
		if Placement.Free(stand, if c.Dock then {} else blockers, taken) then
			local ok = c.Dock == true
			local standAt = stand
			if not ok then
				local floorOk, y = Placement.Floor(zone, stand)
				if floorOk and y then
					standAt = Vector3.new(stand.X, y, stand.Z)
					ok = Placement.Clear(standAt, Vector3.new(3, 5, 3))
				end
			end
			local wet, waterY = false, nil
			if ok then
				wet, waterY = Placement.Water(zone, c.Water)
			end
			if ok and wet and waterY then
				addSpot(zone, folder, standAt, Vector3.new(c.Water.X, waterY, c.Water.Z))
				table.insert(taken, { Position = Vector3.new(stand.X, 0, stand.Z), Radius = SPOT_SPACING })
				count += 1
			end
		end
	end
	-- a spring pool only where the zone has no real water to fish at all
	if count == 0 then
		if buildPool(zone, folder, blockers) then
			count += 1
		end
	end
	folder.Parent = zone.Folder
	zoneFolders[zone.Id] = folder
	print(`[FishingService] {zone.Id}: {count} fishing spots`)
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
						warn(`[FishingService] building {zoneId} failed: {err}`)
						local stub = Instance.new("Folder")
						stub.Name = "Fishing"
						stub.Parent = zone.Folder
						zoneFolders[zoneId] = stub
					end
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Sessions
----------------------------------------------------------------------------------------------------

local function setState(player: Player, state: string?)
	player:SetAttribute("FishingState", state)
end

function FishingService.IsFishing(player: Player): boolean
	return sessions[player] ~= nil
end

function FishingService.Stop(player: Player, reason: string?)
	if not sessions[player] then
		return
	end
	sessions[player] = nil
	player:SetAttribute("Fishing", nil)
	player:SetAttribute("FishingWater", nil)
	setState(player, nil)
	OnlineNet.Fire(player, "FishEnd", { Reason = reason or "You reel in your line." })
end

local function fishingLevel(player: Player): number
	local professions = getProfessions()
	local ok, level = call(professions, "Level", player, "Fishing")
	return if ok and type(level) == "number" then level else 1
end

local function biteDelay(player: Player, lure: boolean): number
	local level = fishingLevel(player)
	local base = rng:NextNumber(4, 11) * (1 - math.min(level * 0.007, 0.35))
	return base * (if lure then Professions.BaitBite else 1)
end

local function cast(player: Player, spotId: any)
	local professions = getProfessions()
	if not professions or type(spotId) ~= "string" then
		return
	end
	local spot = spots[spotId]
	if not spot or sessions[player] then
		return
	end
	local function refuse(text: string)
		OnlineNet.Toast(player, text, "Warn")
		OnlineNet.Fire(player, "FishEnd", { Reason = text })
	end
	if not professions.InWorld(player) or player:GetAttribute("OnlineZone") ~= spot.ZoneId then
		return
	end
	local root = professions.Root(player)
	if not root or flat(root.Position, spot.Stand) > CAST_RANGE then
		return refuse("Stand at the fishing spot to cast.")
	end
	local gathering = getGathering()
	if player:GetAttribute("Gathering") or (gathering and gathering.IsGathering and gathering.IsGathering(player)) then
		return refuse("You're busy.")
	end
	if lastHit[player] and os.clock() - lastHit[player] < COMBAT_LOCK then
		return refuse("You can't fish in combat.")
	end
	local level = fishingLevel(player)
	local tierReq = Professions.TierReq[Professions.ZoneTier[spot.ZoneId] or 1] or 1
	if level < tierReq - 2 then
		OnlineNet.Toast(player, `These waters are hard for you (Fishing {tierReq} recommended). Expect boots.`, "Info")
	end
	local lure = professions.SpendConsumable(player, "bait_lure") == true
	sessions[player] = {
		Spot = spot,
		State = "Wait",
		Stand = root.Position,
		BiteAt = os.clock() + 0.9 + biteDelay(player, lure), -- 0.9: the cast's flight
		BiteUntil = 0,
		Misses = 0,
		Lure = lure,
		Fish = nil,
		Weight = nil,
		FightStart = 0,
	}
	player:SetAttribute("Fishing", true)
	player:SetAttribute("FishingWater", spot.Water)
	setState(player, "Wait")
	OnlineNet.Fire(player, "FishCast", { SpotId = spot.Id, Water = spot.Water, Lure = lure })
end

local function rollCatch(player: Player, session: Session): (any, number)
	local professions = getProfessions()
	local level = fishingLevel(player)
	local zoneId = session.Spot.ZoneId
	local tierReq = Professions.TierReq[Professions.ZoneTier[zoneId] or 1] or 1
	local luck = math.clamp((level - tierReq) * 0.01, 0, 0.3)
	local okBuff, buff = call(professions, "BuffValue", player, "FishLuck")
	luck += if okBuff and type(buff) == "number" then buff else 0
	if session.Lure then
		luck += Professions.BaitLuck
	end
	local okPhase, phase = call(getClock(), "Phase")
	local okWeather, weather = call(getClock(), "Weather", zoneId)
	local def = Fish.Roll(rng, zoneId, {
		Skill = level,
		Luck = luck,
		Phase = if okPhase then phase else "Day",
		Weather = if okWeather then weather else nil,
	})
	if not def then
		-- nothing of this water will take your hook yet: a boot
		def = Fish.Species.junk_sandal
	end
	return def, Fish.RollWeight(rng, def, luck)
end

local function hook(player: Player)
	local session = sessions[player]
	if not session then
		return
	end
	local now = os.clock()
	if session.State == "Wait" then
		session.BiteAt = math.max(session.BiteAt, now) + rng:NextNumber(1.5, 3)
		OnlineNet.Fire(player, "FishSpook", {})
		return
	end
	if session.State ~= "Bite" or now > session.BiteUntil + LATENCY_SLACK then
		return
	end
	local def, weight = rollCatch(player, session)
	session.Fish = def
	session.Weight = weight
	session.State = "Fight"
	session.FightStart = now
	setState(player, "Fight")
	local known = false
	local _, hero = call(getProfileProxy(), "Active", player)
	if type(hero) == "table" and type(hero.Professions) == "table" and type(hero.Professions.Journal) == "table" then
		known = hero.Professions.Journal[def.Id] ~= nil
	end
	local rarity = Fish.Rarity(def.Rarity)
	OnlineNet.Fire(player, "FishFight", {
		Rarity = def.Rarity,
		Difficulty = if def.Junk then 1 else (rarity and rarity.Difficulty or 1),
		Known = known,
		Name = if known then def.Name else nil,
		Size = def.Size,
	})
end

local function land(player: Player, success: any, reason: any)
	local session = sessions[player]
	if not session or session.State ~= "Fight" or not session.Fish then
		return
	end
	local def = session.Fish
	local rarity = Fish.Rarity(def.Rarity)
	local difficulty = if def.Junk then 1 else (rarity and rarity.Difficulty or 1)
	local elapsed = os.clock() - session.FightStart
	if success ~= true then
		FishingService.Stop(player, if reason == "Snap" then "The line snapped!" else "It got away...")
		return
	end
	if elapsed < Fish.MinFight(difficulty) then
		FishingService.Stop(player, "It got away...") -- faster than a perfect fight: not a real catch
		return
	end
	sessions[player] = nil
	player:SetAttribute("Fishing", nil)
	player:SetAttribute("FishingWater", nil)
	setState(player, nil)
	local professions = getProfessions()
	if not professions then
		return
	end
	local weight = session.Weight or def.Weight[1]
	professions.Give(player, Fish.MaterialId(def.Id), 1)
	local isNew, isRecord = false, false
	if not def.Junk then
		isNew, isRecord = professions.RecordFish(player, def.Id, weight)
	end
	local index = Fish.RarityIndex(def.Rarity)
	local baseXp = 14 + 6 * (Professions.ZoneTier[session.Spot.ZoneId] or 1)
	local xp = professions.AddXp(player, "Fishing", if def.Junk then 4 else baseXp * (1 + (index - 1) * 0.6) + (if isNew then 25 else 0))
	local achievements = getAchievements()
	if not def.Junk then
		call(achievements, "Progress", player, "FishCaught", 1)
		call(achievements, "Progress", player, "Fish:" .. def.Rarity, 1)
		if def.Rarity == "Trophy" then
			call(achievements, "Progress", player, "TrophyFish", 1)
		end
		local _, hero = call(getProfileProxy(), "Active", player)
		if type(hero) == "table" and type(hero.Professions) == "table" and type(hero.Professions.Journal) == "table" then
			local species = 0
			for _ in hero.Professions.Journal do
				species += 1
			end
			call(achievements, "SetMax", player, "FishSpecies", species)
		end
	end
	OnlineNet.Fire(player, "FishCaught", {
		Id = def.Id,
		Name = def.Name,
		Rarity = def.Rarity,
		Weight = weight,
		New = isNew,
		Record = isRecord and not isNew,
		Xp = xp,
		Price = Fish.PriceOf(def, weight),
	})
	if def.Rarity == "Trophy" then
		local zoneId = session.Spot.ZoneId
		local who = player:GetAttribute("OnlineHero") or player.DisplayName
		for _, other in Players:GetPlayers() do
			if other:GetAttribute("OnlineZone") == zoneId then
				OnlineNet.Toast(other, `{who} landed a TROPHY: {def.Name} ({string.format("%.1f", weight)} lb)!`, "Loot")
			end
		end
	end
end

local function step()
	local now = os.clock()
	local professions = getProfessions()
	for player, session in sessions do
		local root = professions and professions.Root(player)
		if player.Parent ~= Players or not root or not professions.InWorld(player) then
			sessions[player] = nil
			if player.Parent == Players then
				player:SetAttribute("Fishing", nil)
				player:SetAttribute("FishingWater", nil)
				setState(player, nil)
			end
		elseif flat(root.Position, session.Stand) > MOVE_TOLERANCE then
			FishingService.Stop(player, "You moved and lost the line.")
		elseif session.State == "Wait" and now >= session.BiteAt then
			session.State = "Bite"
			session.BiteUntil = now + BITE_WINDOW
			setState(player, "Bite")
			OnlineNet.Fire(player, "FishBite", { Window = BITE_WINDOW })
		elseif session.State == "Bite" and now > session.BiteUntil + LATENCY_SLACK then
			session.Misses += 1
			if session.Misses >= MAX_MISSES then
				FishingService.Stop(player, "The fish lost interest.")
			else
				session.State = "Wait"
				session.BiteAt = now + biteDelay(player, session.Lure) * 0.7
				setState(player, "Wait")
				OnlineNet.Fire(player, "FishMiss", { Left = MAX_MISSES - session.Misses })
			end
		elseif session.State == "Fight" and now - session.FightStart > Fish.MaxFight then
			FishingService.Stop(player, "It got away...")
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
	training.RegisterDebugCommand("SpawnFishBite", function(name: any)
		local player = if typeof(name) == "string" and name ~= "" then Players:FindFirstChild(name) :: Player? else Players:GetPlayers()[1]
		local session = player and sessions[player :: Player]
		if not session then
			return "not fishing (cast at a spot first)"
		end
		if session.State == "Wait" then
			session.BiteAt = os.clock()
		end
		return session.State
	end)
	training.RegisterDebugCommand("FishSpots", function(zoneId: any)
		local count = 0
		for _, spot in spots do
			if zoneId == nil or spot.ZoneId == zoneId then
				count += 1
			end
		end
		return count
	end)
end

function FishingService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.On("FishCast", cast)
	OnlineNet.On("FishHook", hook)
	OnlineNet.On("FishLand", land)
	OnlineNet.On("FishStop", function(player: Player)
		FishingService.Stop(player, "You reel in your line.")
	end)
	local professions = getProfessions()
	if professions and professions.Damaged then
		professions.Damaged:Connect(function(player: Player)
			lastHit[player] = os.clock()
			if sessions[player] then
				FishingService.Stop(player, "Interrupted! The fish got away.")
			end
		end)
	end
	local function watch(player: Player)
		player:GetAttributeChangedSignal("OnlineZone"):Connect(function()
			FishingService.Stop(player, "You left the water.")
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player)
		sessions[player] = nil
		lastHit[player] = nil
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			local ok, err = pcall(step)
			if not ok then
				warn(`[FishingService] step: {err}`)
			end
		end
	end)
	task.spawn(function()
		while true do
			local ok, err = pcall(pollZones)
			if not ok then
				warn(`[FishingService] poll: {err}`)
			end
			task.wait(POLL)
		end
	end)
	task.defer(registerDebug)
end

return FishingService
