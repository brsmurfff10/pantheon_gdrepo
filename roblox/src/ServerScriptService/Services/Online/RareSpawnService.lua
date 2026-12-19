-- Pantheon Online rare named foes and the night (roblox/ONLINE.md "A living, interactive world", parts 2 and
-- 4). Data: Shared/Online/Secrets (Rares, RareConfig, Night, NightEvents). Client: Controllers/Online/SecretsUi.
--
-- Rare named foes: every zone has 3-5 (Secrets.Rares). While a hero is in the zone, each one off cooldown rolls
-- RareConfig.Chance every CheckEvery seconds; on a hit it rises at its region's centre (nudged free of collision) as a
-- MobService world mob: its region's top level + Bonus, an elite base (Elite), x HealthMult health, the golden name
-- plate (tag "WorldEventNamed" + EventNamed / EventTitle, as WorldEventUi draws for event foes), attributes RareId,
-- ZoneId, Region. Heroes in its region (or within AnnounceRange) get OnlineEvent "RareSpawn" ("A rare foe stirs
-- nearby"); everyone in the zone gets its map marker. Killers (every hero who hurt it) get a guaranteed item of
-- RareConfig.MinRarity or better, Essence, and RareKills. Left alone for Lonely seconds it slinks away. If
-- Services/Online/EliteService exists, its Decorate / Apply hook is offered the model (guarded).
--
-- Night: WorldClockService.Phase() == "Night" grows spectral variants at camps with a hero near (Secrets.Night:
-- PerCamp per camp per night, MaxPerZone): the camp's own mobs, tougher (HealthMult / DamageMult / LevelBonus),
-- glowing (a light and wisps on the root; attribute Spectral = true, SecretsUi fades the body), worth XpBonus x the
-- normal kill XP more to everyone who hurt them (SpectralKills). At dawn they fade away. Once a night each zone may
-- raise its night-only world event (Secrets.NightEvents -> WorldEvents defs with NightOnly) after EventDelay, with
-- EventChance, when no other scheduled event runs there.
--
-- OnlineEvent fired: "RareSpawn" { Id, Name, Title, ZoneId, Position, Near (bool: in its region) } (the zone),
--   "RareGone" { Id, Killed? } (the zone), "NightFall" { ZoneId } (heroes in a zone when the spectral hour begins).
-- API: RareSpawnService.Start(), RareSpawnService.Spawn(rareId) -> Model?, reason?, RareSpawnService.IsNight().
-- Debug (ServerStorage.DebugCommand, Studio): SpawnRare(rareId?) (the first player's zone when nil: a random one),
--   SetNight(on? = true) (jumps the world clock into the night, or back to day), RareState().

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Online = ReplicatedStorage.Shared.Online
local Secrets = require(Online.Secrets)
local Regions = require(Online.Regions)
local Leveling = require(Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local getWorld = OnlineNet.Lazy("Online/WorldService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getLoot = OnlineNet.Lazy("Online/LootService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getMounts = OnlineNet.Lazy("Online/MountService")
local getClock = OnlineNet.Lazy("Online/WorldClockService")
local getEvents = OnlineNet.Lazy("Online/WorldEventService")
local getInteractables = OnlineNet.Lazy("Online/InteractablesService")
local getTraining = OnlineNet.Lazy("TrainingService")

local RareSpawnService = {}

local NAMED_TAG = "WorldEventNamed"
local RC = Secrets.RareConfig
local NIGHT = Secrets.Night

local rng = Random.new()
local started = false
local rareState: { [string]: { NextRoll: number, Model: Model?, LonelySince: number? } } = {}
local zoneSeen: { [string]: number } = {}
local tracked: { [Model]: { Kind: string, Id: string?, ZoneId: string, Level: number, MobId: string, Hurt: { [Player]: boolean } } } = {}
local nightIndex = 0
local wasNight = false
local campNight: { [string]: number } = {} -- zoneId:campId -> spectrals grown this night
local zoneSpectral: { [string]: number } = {}
local nightEventDone: { [string]: number } = {} -- zoneId -> nightIndex it rolled

local MobsData: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Trials.Mobs)
	MobsData = if ok then result else nil
end
local ZoneIndex: any = nil
do
	local ok, result = pcall(require, Online.Zones.Index)
	ZoneIndex = if ok then result else nil
end

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[RareSpawnService] {message}`)
	end
end

local function call(module: any, name: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	return pcall(module[name], ...)
end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function zoneIds(): { string }
	return if ZoneIndex and type(ZoneIndex.Zones) == "table" then ZoneIndex.Zones else { "Outskirts" }
end

local function zoneRecord(zoneId: string): any?
	local ok, zone = call(getWorld(), "GetZone", zoneId)
	return if ok and type(zone) == "table" and zone.Built then zone else nil
end

local function zoneOf(player: Player): string?
	local ok, zoneId = call(getWorld(), "ZoneOf", player)
	return if ok and type(zoneId) == "string" then zoneId else nil
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	if not character or not CombatService.IsAlive(character) then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function playersInZone(zoneId: string): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InWorld") == true and zoneOf(player) == zoneId then
			table.insert(list, player)
		end
	end
	return list
end

local function anyHeroWithin(zoneId: string, position: Vector3, range: number): boolean
	for _, player in playersInZone(zoneId) do
		local root = rootOf(player)
		if root and flat(root.Position - position).Magnitude <= range then
			return true
		end
	end
	return false
end

local function inSafe(zone: any, position: Vector3): boolean
	for _, s in zone.SafeZones or {} do
		if flat(position - s.Center).Magnitude <= s.Radius + 10 then
			return true
		end
	end
	return false
end

local function freeSpot(zone: any, point: Vector3, radius: number): Vector3
	local interactables = getInteractables()
	if interactables and type(interactables.FreeSpot) == "function" then
		local ok, p = pcall(interactables.FreeSpot, zone, point, radius)
		if ok and typeof(p) == "Vector3" then
			return p
		end
	end
	return Vector3.new(point.X, zone.FloorY, point.Z)
end

local function pickWeighted(entries: any): string?
	local total = 0
	for _, e in entries or {} do
		total += tonumber(e[2]) or 1
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber(0, total)
	for _, e in entries do
		roll -= tonumber(e[2]) or 1
		if roll <= 0 then
			return e[1]
		end
	end
	return entries[#entries][1]
end

local function playerOfSource(source: Model?): Player?
	if source == nil then
		return nil
	end
	local combatant = CombatService.Get(source)
	if combatant and combatant.Player then
		return combatant.Player
	end
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return Players:GetPlayerFromCharacter(source)
end

function RareSpawnService.IsNight(): boolean
	local ok, phase = call(getClock(), "Phase")
	return ok and phase == "Night"
end

local function spawnWorldMob(zone: any, mobId: string, position: Vector3, level: number, opts: any): Model?
	local mobs = getMobs()
	if not mobs or type(mobs.Spawn) ~= "function" then
		return nil
	end
	if not (MobsData and MobsData.Defs and MobsData.Defs[mobId]) then
		warnOnce("mob:" .. mobId, `unknown mob {mobId}`)
		return nil
	end
	local ok, model = pcall(mobs.Spawn, mobId, position, {
		Region = zone.Region,
		Level = level,
		World = true,
		Leash = opts.Leash,
		SafeZones = zone.SafeZones,
		HealthMult = Leveling.MobHealthMult(level, mobId) * (opts.HealthMult or 1),
		DamageMult = Leveling.MobDamageMult(level, mobId) * (opts.DamageMult or 1),
		Elite = opts.Elite,
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("spawn:" .. mobId, `spawning {mobId} failed: {model}`)
		return nil
	end
	model:SetAttribute("ZoneId", zone.Id)
	return model
end

local function despawn(model: Model)
	tracked[model] = nil
	local mobs = getMobs()
	if model.Parent then
		if mobs and type(mobs.Despawn) == "function" then
			pcall(mobs.Despawn, model)
		else
			model:Destroy()
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Rares
----------------------------------------------------------------------------------------------------

local function rareSpot(zone: any, rare: any): (Vector3?, any?)
	local region = Regions.Get(zone.Id, rare.Region)
	if not region then
		return nil, nil
	end
	-- the rare's own Spot (zone-local), else a hashed point a third of the way out from the region centre
	local localPos = rare.Spot
	if typeof(localPos) ~= "Vector3" then
		local a = math.rad(Secrets.Hash(rare.Id) % 360)
		local d = region.Radius * 0.3
		localPos = region.Center + Vector3.new(math.cos(a) * d, 0, math.sin(a) * d)
	end
	return freeSpot(zone, zone.World(localPos), 3.5), region
end

function RareSpawnService.Spawn(rareId: string): (Model?, string?)
	local rare = Secrets.Rare(rareId)
	if not rare then
		return nil, `unknown rare {rareId}`
	end
	local zone = zoneRecord(rare.Zone)
	if not zone then
		return nil, `zone {rare.Zone} is not built`
	end
	local st = rareState[rareId] or { NextRoll = 0 }
	rareState[rareId] = st
	if st.Model and st.Model.Parent and CombatService.IsAlive(st.Model) then
		return st.Model, "already up"
	end
	local at, region = rareSpot(zone, rare)
	if not at or not region then
		return nil, `no region {rare.Region} in {rare.Zone}`
	end
	local level = math.min((region.LevelMax or zone.LevelMax) + (rare.Bonus or 2), Leveling.MaxLevel or 80)
	local model = spawnWorldMob(zone, rare.MobId, at, level, {
		Leash = { Center = at, Radius = RC.Leash },
		HealthMult = rare.HealthMult or RC.HealthMult,
		DamageMult = 1.15,
		Elite = rare.Elite,
	})
	if not model then
		return nil, "spawn failed"
	end
	model.Name = rare.Name
	model:SetAttribute("EventNamed", rare.Name)
	model:SetAttribute("EventTitle", rare.Title)
	model:SetAttribute("RareId", rare.Id)
	model:SetAttribute("Region", rare.Region)
	CollectionService:AddTag(model, NAMED_TAG)
	-- EliteService (another stream) may decorate it with extra affixes; optional and guarded
	local eliteModule = script.Parent:FindFirstChild("EliteService")
	if eliteModule and eliteModule:IsA("ModuleScript") then
		local ok, elite = pcall(require, eliteModule)
		if ok and type(elite) == "table" then
			for _, hook in { "Decorate", "Apply", "MakeElite" } do
				if type(elite[hook]) == "function" then
					pcall(elite[hook], model, { Named = true, Count = 3 })
					break
				end
			end
		end
	end
	tracked[model] = { Kind = "Rare", Id = rare.Id, ZoneId = zone.Id, Level = level, MobId = rare.MobId, Hurt = {} }
	st.Model = model
	st.LonelySince = nil
	model.Destroying:Connect(function()
		if st.Model == model then
			st.Model = nil
		end
		tracked[model] = nil
	end)
	-- the announcement: heroes in its region (or near) hear it stir; the whole zone gets the marker
	for _, player in playersInZone(zone.Id) do
		local root = rootOf(player)
		local near = false
		if root then
			local localPos = root.Position - (zone.Origin or Vector3.zero)
			local here = Regions.RegionAt(zone.Id, Vector3.new(localPos.X, 0, localPos.Z))
			near = (here ~= nil and here.Id == rare.Region) or flat(root.Position - at).Magnitude <= RC.AnnounceRange
		end
		OnlineNet.Fire(player, "RareSpawn", { Id = rare.Id, Name = rare.Name, Title = rare.Title, ZoneId = zone.Id, Position = at, Near = near })
	end
	print(`[RareSpawnService] {rare.Name} rises in {zone.Id} (Lv {level})`)
	return model, nil
end

local function rareGone(rareId: string, zoneId: string, killed: boolean)
	for _, player in playersInZone(zoneId) do
		OnlineNet.Fire(player, "RareGone", { Id = rareId, Killed = killed or nil })
	end
end

local function rareTick(t: number)
	for _, zoneId in zoneIds() do
		local list = Secrets.Rares[zoneId]
		if not list then
			continue
		end
		local zone = zoneRecord(zoneId)
		local heroes = if zone then #playersInZone(zoneId) else 0
		if heroes == 0 then
			zoneSeen[zoneId] = nil
		elseif not zoneSeen[zoneId] then
			zoneSeen[zoneId] = t
		end
		for _, rare in list do
			local st = rareState[rare.Id]
			if not st then
				st = { NextRoll = t + rng:NextNumber(RC.FirstDelay[1], RC.FirstDelay[2]) }
				rareState[rare.Id] = st
			end
			local model = st.Model
			if model and model.Parent and CombatService.IsAlive(model) then
				local root = model:FindFirstChild("HumanoidRootPart")
				local near = root and root:IsA("BasePart") and anyHeroWithin(zoneId, root.Position, RC.LonelyRange)
				if near then
					st.LonelySince = nil
				elseif not st.LonelySince then
					st.LonelySince = t
				elseif t - st.LonelySince > RC.Lonely then
					st.Model = nil
					despawn(model)
					st.NextRoll = t + rng:NextNumber(RC.Cooldown[1], RC.Cooldown[2]) * 0.5
					rareGone(rare.Id, zoneId, false)
				end
				continue
			end
			if heroes > 0 and zone and t >= st.NextRoll then
				st.NextRoll = t + RC.CheckEvery
				if rng:NextNumber() < RC.Chance then
					local _, reason = RareSpawnService.Spawn(rare.Id)
					if reason then
						warnOnce("rare:" .. rare.Id, `{rare.Id}: {reason}`)
					end
				end
			end
		end
	end
end

local function payRare(model: Model, info: any)
	local rare = Secrets.Rare(info.Id)
	local root = model:FindFirstChild("HumanoidRootPart")
	local at = if root and root:IsA("BasePart") then root.Position else Vector3.zero
	for player in info.Hurt do
		if player.Parent ~= Players or player:GetAttribute("InWorld") ~= true then
			continue
		end
		local okStats, stats = call(getGear(), "GetStats", player)
		local magicFind = if okStats and type(stats) == "table" then (stats.MagicFind or 0) else 0
		local championId = player:GetAttribute("ChampionId")
		local ok, item = call(getItems(), "RollDrop", info.Level, {
			MagicFind = magicFind,
			Elite = true,
			MinRarity = RC.MinRarity,
			ChampionId = if type(championId) == "string" then championId else nil,
		})
		if ok and type(item) == "table" then
			local a = rng:NextNumber(0, math.pi * 2)
			call(getLoot(), "Drop", player, "Item", item, at + Vector3.new(math.cos(a) * 3, 0, math.sin(a) * 3))
		end
		if (RC.Essence or 0) > 0 then
			call(getLoadout(), "AddEssence", player, RC.Essence)
		end
		call(getAchievements(), "Progress", player, "RareKills", 1)
		call(getMounts(), "RollDrop", player, "Rare:" .. tostring(info.ZoneId)) -- mounts and companions (ONLINE.md "Mounts and Companions")
		OnlineNet.Toast(player, `{rare and rare.Name or "A rare foe"} is slain! Its hoard is yours.`, "Loot")
	end
end

----------------------------------------------------------------------------------------------------
-- Night
----------------------------------------------------------------------------------------------------

local function glow(model: Model)
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local l = Instance.new("PointLight")
	l.Name = "SpectralLight"
	l.Color = NIGHT.Color
	l.Range = 14
	l.Brightness = 1.6
	l.Shadows = false
	l.Parent = root
	local e = Instance.new("ParticleEmitter")
	e.Name = "SpectralWisps"
	e.Color = ColorSequence.new(NIGHT.Color)
	e.LightEmission = 1
	e.Rate = 10
	e.Lifetime = NumberRange.new(0.8, 1.6)
	e.Speed = NumberRange.new(0.5, 1.6)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Acceleration = Vector3.new(0, 2.5, 0)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	e.Parent = root
end

local function spawnSpectral(zone: any, camp: any): boolean
	local def = camp.Def
	local mobId = def and pickWeighted(def.Mobs)
	if not mobId then
		return false
	end
	local spot = camp.Spots and camp.Spots[rng:NextInteger(1, math.max(#camp.Spots, 1))] or camp.Center
	local a = rng:NextNumber(0, math.pi * 2)
	local p = freeSpot(zone, spot + Vector3.new(math.cos(a) * 6, 0, math.sin(a) * 6), 2.5)
	local level = math.min((camp.LevelMax or zone.LevelMax) + NIGHT.LevelBonus, Leveling.MaxLevel or 80)
	local model = spawnWorldMob(zone, mobId, p, level, {
		Leash = { Center = camp.Center, Radius = (camp.Radius or 40) + 40 },
		HealthMult = NIGHT.HealthMult,
		DamageMult = NIGHT.DamageMult,
	})
	if not model then
		return false
	end
	model:SetAttribute("Spectral", true)
	if camp.Region then
		model:SetAttribute("Region", camp.Region)
	end
	glow(model)
	tracked[model] = { Kind = "Spectral", ZoneId = zone.Id, Level = level, MobId = mobId, Hurt = {} }
	zoneSpectral[zone.Id] = (zoneSpectral[zone.Id] or 0) + 1
	model.Destroying:Connect(function()
		if tracked[model] then
			tracked[model] = nil
		end
		zoneSpectral[zone.Id] = math.max((zoneSpectral[zone.Id] or 1) - 1, 0)
	end)
	return true
end

local function clearSpectrals()
	local list = {}
	for model, info in tracked do
		if info.Kind == "Spectral" then
			table.insert(list, model)
		end
	end
	for _, model in list do
		if model.Parent and CombatService.IsAlive(model) then
			-- fade with the dawn: a last flare of wisps, then gone
			local root = model:FindFirstChild("HumanoidRootPart")
			local wisps = root and root:FindFirstChild("SpectralWisps")
			if wisps and wisps:IsA("ParticleEmitter") then
				wisps:Emit(25)
			end
			task.delay(0.6, function()
				despawn(model)
			end)
		else
			tracked[model] = nil
		end
	end
end

local function payBonusXp(model: Model, info: any)
	local cost = Leveling.MobCost(info.MobId)
	local root = model:FindFirstChild("HumanoidRootPart")
	local at = if root and root:IsA("BasePart") then root.Position else nil
	for player in info.Hurt do
		if player.Parent ~= Players or player:GetAttribute("InWorld") ~= true then
			continue
		end
		local okLevel, heroLevel = call(getProgression(), "Level", player)
		if okLevel and type(heroLevel) == "number" then
			local xp = math.floor(Leveling.MobXp(cost, info.Level, heroLevel, nil) * NIGHT.XpBonus)
			if xp > 0 then
				call(getProgression(), "AddXp", player, xp, at)
			end
		end
		call(getAchievements(), "Progress", player, "SpectralKills", 1)
	end
end

local function nightEventFor(zoneId: string)
	local defId = Secrets.NightEvents[zoneId]
	local events = getEvents()
	if not defId or not events then
		return
	end
	local okList, list = call(events, "List")
	if okList and type(list) == "table" then
		for _, ev in list do
			if ev.Zone == zoneId and ev.Phase ~= "Ended" and not string.find(tostring(ev.DefId), "^Named_") and not string.find(tostring(ev.DefId), "^MythBoss_") then
				return -- something else is running there
			end
		end
	end
	if type(events.Begin) ~= "function" then
		return
	end
	local ok, uid, reason = pcall(events.Begin, defId)
	if not ok or not uid then
		warnOnce("night:" .. defId, `night event {defId} did not start: {reason or uid}`)
	end
end

local function nightTick()
	local night = RareSpawnService.IsNight()
	if night and not wasNight then
		nightIndex += 1
		table.clear(campNight)
		for _, zoneId in zoneIds() do
			for _, player in playersInZone(zoneId) do
				OnlineNet.Fire(player, "NightFall", { ZoneId = zoneId })
			end
		end
	elseif not night and wasNight then
		clearSpectrals()
	end
	wasNight = night
	if not night then
		return
	end
	for _, zoneId in zoneIds() do
		local zone = zoneRecord(zoneId)
		if not zone or #playersInZone(zoneId) == 0 then
			continue
		end
		-- the night event, once a night
		if Secrets.NightEvents[zoneId] and nightEventDone[zoneId] ~= nightIndex then
			nightEventDone[zoneId] = nightIndex
			if rng:NextNumber() < NIGHT.EventChance then
				local delay = rng:NextNumber(NIGHT.EventDelay[1], NIGHT.EventDelay[2])
				local index = nightIndex
				task.delay(delay, function()
					if nightIndex == index and RareSpawnService.IsNight() and #playersInZone(zoneId) > 0 then
						nightEventFor(zoneId)
					end
				end)
			end
		end
		-- spectral camps: one a tick per zone, so they trickle in
		if (zoneSpectral[zoneId] or 0) >= NIGHT.MaxPerZone then
			continue
		end
		for _, camp in zone.CampList or {} do
			local key = zoneId .. ":" .. camp.Id
			if (campNight[key] or 0) < NIGHT.PerCamp and not inSafe(zone, camp.Center) and anyHeroWithin(zoneId, camp.Center, NIGHT.CampRange) then
				campNight[key] = (campNight[key] or 0) + 1
				spawnSpectral(zone, camp)
				break
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

local function onDamaged(target: Model, amount: number, source: Model?)
	local info = tracked[target]
	if not info or amount <= 0 then
		return
	end
	local player = playerOfSource(source)
	if player then
		info.Hurt[player] = true
	end
end

local function onDied(model: Model)
	local info = tracked[model]
	if not info then
		return
	end
	tracked[model] = nil
	if info.Kind == "Rare" then
		local st = info.Id and rareState[info.Id]
		if st then
			st.Model = nil
			st.NextRoll = os.clock() + rng:NextNumber(RC.Cooldown[1], RC.Cooldown[2])
		end
		task.spawn(payRare, model, info)
		rareGone(info.Id, info.ZoneId, true)
	elseif info.Kind == "Spectral" then
		task.spawn(payBonusXp, model, info)
	end
end

----------------------------------------------------------------------------------------------------
-- Debug and start
----------------------------------------------------------------------------------------------------

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local register = training.RegisterDebugCommand
	-- SpawnRare(rareId?): that rare now (its zone must be built), or a random one of the first player's zone
	register("SpawnRare", function(rareId: any)
		local id = if type(rareId) == "string" and rareId ~= "" then rareId else nil
		if not id then
			local player = findPlayer(nil)
			local list = player and Secrets.Rares[zoneOf(player) or ""]
			if not list or #list == 0 then
				return "no rares for the first player's zone"
			end
			id = list[rng:NextInteger(1, #list)].Id
		end
		local model, reason = RareSpawnService.Spawn(id :: string)
		return if model then `{id} up at {model:GetPivot().Position}` else reason
	end)
	-- SetNight(on? = true): jumps the shared clock (ReplicatedStorage WorldClock* attributes) into the night or the day
	register("SetNight", function(on: any)
		local day = tonumber(ReplicatedStorage:GetAttribute("WorldClockDay")) or 840
		local dusk = tonumber(ReplicatedStorage:GetAttribute("WorldClockDusk")) or 180
		local night = tonumber(ReplicatedStorage:GetAttribute("WorldClockNight")) or 300
		local offset = if on == false then day * 0.3 else day + dusk + night * 0.05
		ReplicatedStorage:SetAttribute("WorldClockStart", workspace:GetServerTimeNow() - offset)
		local ok, phase = call(getClock(), "Phase")
		return { Phase = if ok then phase else "?" }
	end)
	register("RareState", function()
		local out = { Night = RareSpawnService.IsNight(), NightIndex = nightIndex, Spectral = zoneSpectral, Rares = {} }
		for id, st in rareState do
			out.Rares[id] = { Up = st.Model ~= nil and st.Model.Parent ~= nil, NextRollIn = math.floor(st.NextRoll - os.clock()) }
		end
		return out
	end)
end

function RareSpawnService.Start()
	if started then
		return
	end
	started = true
	table.insert(CombatService.DamagedListeners, onDamaged)
	CombatService.Died:Connect(function(model: Model)
		onDied(model)
	end)
	task.spawn(function()
		for _ = 1, 30 do
			local mobs = getMobs()
			local signal = mobs and mobs.Died
			if type(signal) == "table" and type(signal.Connect) == "function" then
				signal:Connect(function(model: Model)
					onDied(model)
				end)
				return
			end
			task.wait(2)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		for _, info in tracked do
			info.Hurt[player] = nil
		end
	end)
	local clock = 0
	RunService.Heartbeat:Connect(function(dt: number)
		clock += dt
		if clock < 1 then
			return
		end
		clock = 0
		local t = os.clock()
		local ok, err = pcall(rareTick, t)
		if not ok then
			warnOnce("rareTick", `rares failed: {err}`)
		end
		ok, err = pcall(nightTick)
		if not ok then
			warnOnce("nightTick", `night failed: {err}`)
		end
	end)
	task.defer(registerDebug)
end

return RareSpawnService
