-- Pantheon Online raids (roblox/ONLINE.md "Raids"; data in Shared/Online/Raids, layout Shared/Trials/Dungeons/
-- Erebus_Halls, mobs Shared/Trials/MobDefs/Erebus). Client: Controllers/Online/RaidUi (group frames, boss bar with phase
-- markers, timer bars, the Umbral Shard vendor) and Controllers/Online/RaidFx (darkness, the void, banners, the chest).
--
-- The Halls of Erebus is an Online dungeon run (TrialService.StartOnlineRun through DungeonGateService.StartGroupRun:
-- XP, loot, the results screen and the way home are the dungeons') for up to 10, launched by FinderService's raid
-- groups (Launch). Every fight room is scripted here (TrialService Online.Room -> "Scripted", ClearOnlineRoom), so the
-- encounters run on MobService bodies and telegraphs, not waves:
--   Hall of Hollow Kings (Combat)   Tuning.TrashWaves packs of Erebus' dead, each with elites (EliteService affixes
--                                   forced through EliteForce); trash carries OnlineRun (XP, loot)
--   Achlys, the Death-Mist (Elite)  her own kit plus Tears of Achlys (marked players: telegraphed bursts that leave
--                                   death-mist pools) and wailing mourners at 50%
--   Erebus, the Unlit (Boss)        three phases:
--     P1  Umbral Weight: a stack every WeightTick on his target (+8% damage taken from him each); companions taunt off
--         at WeightSwapAt (MobService.Taunt), a player tank is told to (SWAP_GRACE later he turns on them anyway);
--         anyone but a tank holding him is taunted off at once. Heralds of Night every AddEvery: each living one
--         shrouds him (-10% damage taken). His Umbral Cleave (cone) and Nightfall Slam (frontal lane) are his kit.
--     P2  (66%) the hall goes dark (RaidFx): standing outside the light orbs gnaws at players (Gloom), Shades hunt
--         random players and dissolve in the light, the Wail of Erebus hits everyone every PulseEvery (ramping: a heal
--         check), and soak circles (Danger "Safe") must hold enough bodies or the raid takes a burst.
--     P3  (33%) he splits into a Dusk-Half and a Night-Half (the two must die within SplitWindow of each other or the
--         fallen one reforms), the void closes the arena in (outside the ring hurts) and the enrage timer runs.
-- Bosses carry no OnlineRun (no world loot): their spoils are a chest per kill (2.5 s, then an item per player:
-- the class's Raiment of the Unlit with Loot[boss].SetChance, else Legendary-or-better; gold; Umbral Shards), once per
-- boss per week (Hero.Endgame.Raid.Lockout[boss] = WeeklyChallenge week). Locked-out players still get XP.
--
-- Wipes: every player down -> TrialService Online.Wipe: the encounter is called off, everyone gets back up at the
-- hall's door (ResetOnlineRoom) and may pull again. During a boss fight nobody can be stood back up (opts.NoStandRevive):
-- only the Oracle's Resurrect raises the fallen (ClassAbilities.ResurrectHooks -> TrialService.ReviveOnline).
-- With every player down but a healer companion standing, the companion battle-resurrects a player instead
-- (COMPANION_REZZES per encounter, a COMPANION_REZ_CAST cast); out of charges, the raid has fallen.
-- Scaling: health x Leveling.MobPower(group level) x (1 + HealthPerMember x (weighted members - 1)), companions
-- weighted CompanionWeight; damage x MobPower; mechanics' damage is a fraction of each victim's max health.
--
-- Entrances and analytics (wave 9): each boss's pull plays BossIntroService (the short camera swing the first time a
-- hero meets it, the name card after; the boss holds still through the swing) and its mechanics banner follows
-- INTRO_HOLD later. Telemetry: the Raid funnel (Entered / Achlys Engaged / Achlys Defeated / Erebus Engaged /
-- Cleared), Progression "RaidBoss" per kill, Custom "RaidWipe".
--
-- Player attributes: InRaid (run id, while in the raid). Model attributes: UmbralWeight (stacks, on members),
-- RaidBoss (boss key, on bosses), Shrouded (adds alive, on Erebus).
-- OnlineEvent (server -> client):
--   "Raid"       { RunId, Encounter ("Trash" | "Achlys" | "Erebus" | nil), Phase, Wave, Waves, Bosses = { Model },
--                BossName, Markers = { fraction }, Timers = {{ Id, Label, EndsAt, Duration, Color }}, Darkness, Orbs =
--                { Vector3 }, LightRadius, Void = { Center, Radius } | nil, Split = { EndsAt } | nil, Wipes, Killed }
--   "RaidFx"     { Kind = "Banner" (Text, Sub, Color?) | "Alert" (Text) | "Pulse" | "Split" | "Chest" (Position, Boss)
--                | "Wipe" | "Soak" (Position, Held) }
--   "RaidVendor" { Shards, Week, Lockout, Stock = Raids.Vendor, ClassId }
-- OnlineAction (client -> server): ("RaidInfo") -> "RaidVendor"; ("RaidVendorBuy", itemId) near Melinoë.
--
-- API: RaidService.Start(); RaidService.Launch(players, opts) -> (ok, reason?, runId?) (FinderService);
--      RaidService.Summary(player) -> { Shards, Week, Lockout = { [boss] = bool }, Clears, ResetAt }
-- Debug (TrainingService.RegisterDebugCommand): RaidStart(playerName?) (the whole raid with companions, now),
--      RaidSkip() (the current fight won / the next hall), RaidPhase(n) (Erebus to phase n), RaidResetLockout(name?),
--      RaidShards(n, name?), RaidWipe()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Raids = require(ReplicatedStorage.Shared.Online.Raids)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local ItemSets = require(ReplicatedStorage.Shared.Online.ItemSets)
local WeeklyChallenge = require(ReplicatedStorage.Shared.Online.WeeklyChallenge)
local OnlineNet = require(script.Parent.OnlineNet)
local EndgameData = require(script.Parent.EndgameData)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
-- companions (BotService) dodge only what is marked here; raid telegraphs went to players only, so companions stood
-- in every Tears of Achlys burst and death-mist pool and died at her 50% (bot party run, 2026-12-19)
local BotIntel = require(Services.BotIntel)

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getDungeons = OnlineNet.Lazy("Online/DungeonGateService")
local getFinder = OnlineNet.Lazy("Online/FinderService")
local getLoot = OnlineNet.Lazy("Online/LootService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getCraft = OnlineNet.Lazy("Online/CraftService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getMounts = OnlineNet.Lazy("Online/MountService")
local getClassAbilities = OnlineNet.Lazy("Online/ClassAbilities")
local getTrials = OnlineNet.Lazy("Trials/TrialService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getStates = OnlineNet.Lazy("CharacterStateService")
local getTraining = OnlineNet.Lazy("TrainingService")
-- wave 9 (stream D): boss entrances (BossIntroService) and the Raid funnel / progression events (Telemetry)
local getIntro = OnlineNet.Lazy("Online/BossIntroService")
local getTelemetry = OnlineNet.Lazy("Online/Telemetry")
local getBoards = OnlineNet.Lazy("Online/LeaderboardService") -- wave 9: the Erebus fastest-clear board

local RaidService = {}

local R = Raids.Erebus
local T = R.Tuning
local REALM = "Erebus"
local STEP = 0.2
local TELEGRAPH_BASE = 3 * 2 ^ 29 -- far from MobService's counter and EliteService's 2^30 base
local VENDOR_RANGE = 26
local BOSS_XP_COST = 24 -- Leveling.MobXp cost of a raid boss (a dungeon boss is ~12)

local VIOLET = Color3.fromRGB(150, 110, 255)
local GOLD = Color3.fromRGB(255, 214, 110)
local RED = Color3.fromRGB(255, 90, 80)

type Raid = {
	RunId: number?,
	GroupId: string?,
	Level: number,
	Players: { Player },
	Roles: { [Player]: string },
	Weight: number,
	Companions: number?, -- ally bots in the group (damageMult)
	Encounter: any?,
	Killed: { [string]: boolean },
	Wipes: number,
	Decorated: boolean,
	Clearing: boolean?,
	Fx: Folder?,
	Finished: ((number, boolean, { Player }) -> ())?,
	Opts: any,
	StartedAt: number?, -- os.clock() at launch (the Erebus fastest-clear board)
}

local raids: { [number]: Raid } = {}
local pending: { [Raid]: boolean } = {}
local telegraphCount = 0

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[RaidService] {message}`)
	end
end

local function call(module: any, name: string, ...): (boolean, any, any, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil
	end
	local results = table.pack(pcall(module[name], ...))
	if not results[1] then
		warnOnce("call:" .. name .. tostring(results[2]), `{name} failed: {results[2]}`)
	end
	return table.unpack(results, 1, results.n)
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function rootOf(model: Model?): BasePart?
	local root = model and model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function week(): number
	local attr = ReplicatedStorage:GetAttribute("WeeklyWeek")
	return if type(attr) == "number" then attr else WeeklyChallenge.WeekIndex()
end

local function heroOf(player: Player): any?
	local ok, hero = call(getProfile(), "Active", player)
	return if ok and type(hero) == "table" then hero else nil
end

local function levelOf(player: Player): number
	local hero = heroOf(player)
	return if hero and type(hero.Level) == "number" then hero.Level else 1
end

----------------------------------------------------------------------------------------------------
-- Runs and members
----------------------------------------------------------------------------------------------------

local function runOf(raid: Raid): any?
	if not raid.RunId then
		return nil
	end
	local ok, run = call(getTrials(), "GetRun", raid.RunId)
	return if ok and type(run) == "table" then run else nil
end

local function humansIn(raid: Raid): { Player }
	local list = {}
	for _, p in raid.Players do
		if p.Parent == Players and p:GetAttribute("TrialRunId") == raid.RunId then
			table.insert(list, p)
		end
	end
	return list
end

type Body = { Model: Model, Player: Player?, Role: string, Name: string, Member: any }

-- Every member standing (players and companions), with their role.
local function bodies(raid: Raid, run: any?): { Body }
	local list = {}
	run = run or runOf(raid)
	if not run then
		return list
	end
	for _, member in run.Members do
		local model = member.Model
		if member.Left or member.Downed or not model or not model.Parent or not CombatService.IsAlive(model) then
			continue
		end
		local role = if member.Player then (raid.Roles[member.Player] or "Damage") else (member.Role or "Damage")
		table.insert(list, { Model = model, Player = member.Player, Role = role, Name = member.Name, Member = member })
	end
	return list
end

local function maxHealthOf(model: Model): number
	return tonumber(model:GetAttribute("MaxHealth")) or 100
end

-- A raid mechanic's hit: `fraction` of the victim's max health (environmental: no source).
local function hurt(model: Model, fraction: number, abilityId: string)
	CombatService.ApplyDamage({
		Target = model,
		Amount = maxHealthOf(model) * fraction,
		Source = nil,
		AbilityId = abilityId,
		DamageType = "Magic",
	})
end

local function fire(raid: Raid, kind: string, data: any)
	for _, p in humansIn(raid) do
		OnlineNet.Fire(p, kind, data)
	end
end

-- Companion battle resurrections per encounter (all players down while a healer companion stands), and their cast.
local COMPANION_REZZES = 2
-- A player tank told to taunt (a companion carries the weight) who doesn't within this long: he turns on them anyway.
local SWAP_GRACE = 8
-- A swap taunt's threat (MobService caps threat's pull: after the taunt, the nearest of the top-threat members keeps him).
local SWAP_THREAT = 1e6
local COMPANION_REZ_CAST = 4

local function fx(raid: Raid, data: any)
	fire(raid, "RaidFx", data)
end

local function banner(raid: Raid, text: string, sub: string?, color: Color3?)
	fx(raid, { Kind = "Banner", Text = text, Sub = sub, Color = color })
end

-- The Raid funnel step for everyone in the raid (Telemetry: 1 Entered, 2 Achlys Engaged, 3 Achlys Defeated,
-- 4 Erebus Engaged, 5 Cleared).
local function funnel(raid: Raid, step: number, players: { Player }?)
	local telemetry = getTelemetry()
	for _, p in players or humansIn(raid) do
		call(telemetry, "Funnel", p, "Raid", step, nil, if step == 1 then { `Level - {raid.Level}`, `Players - {#raid.Players}`, `Companions - {raid.Companions or 0}` } else nil)
	end
end

local INTRO_HOLD = 2.6 -- s: the boss's mechanics banner waits for its entrance (name card) to land first

-- A boss's entrance (BossIntroService: the short camera swing the first time, the name card after), then its
-- mechanics banner. Returns at once; the banner follows INTRO_HOLD later while the same encounter runs.
local function introduce(raid: Raid, e: any, bossKey: string, model: Model?, color: Color3, text: string, sub: string)
	local intro = getIntro()
	local played = false
	if intro and model then
		local ok = call(intro, "Play", humansIn(raid), bossKey, R.Bosses[bossKey].Name, model, { Color = color })
		played = ok
	end
	if not played then
		banner(raid, text, sub, color)
		return
	end
	task.delay(INTRO_HOLD, function()
		if raid.Encounter == e then
			banner(raid, text, sub, color)
		end
	end)
end

local function telegraph(raid: Raid, data: { [string]: any }): number
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	telegraphCount += 1
	local id = TELEGRAPH_BASE + telegraphCount
	if not remote or not remote:IsA("RemoteEvent") then
		return id
	end
	data.Id = id
	data.Danger = data.Danger or "Boss"
	data.At = serverNow()
	data.Direction = data.Direction or Vector3.new(0, 0, -1)
	for _, p in humansIn(raid) do
		remote:FireClient(p, "Telegraph", data)
	end
	if data.Shape == "Circle" and data.Danger ~= "Safe" and typeof(data.Position) == "Vector3" then
		BotIntel.Mark(nil, data.Position, tonumber(data.Radius) or 6, tonumber(data.Duration) or 1)
	end
	return id
end

local function cancelTelegraph(raid: Raid, id: number)
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	if remote and remote:IsA("RemoteEvent") then
		for _, p in humansIn(raid) do
			remote:FireClient(p, "Telegraph", { Id = id, Cancel = true })
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Scaling and spawning
----------------------------------------------------------------------------------------------------

local function healthMult(raid: Raid, tuning: number): number
	return Leveling.MobPower(raid.Level) * tuning * (1 + T.HealthPerMember * math.max(raid.Weight - 1, 0))
end

local function damageMult(raid: Raid, tuning: number): number
	-- groups filled with companions take less (Raids Tuning.CompanionDamage, by the companions' share)
	local companions = raid.Companions or 0
	local share = companions / math.max(#raid.Players + companions, 1)
	return Leveling.MobPower(raid.Level) * tuning * (1 - (1 - (T.CompanionDamage or 1)) * share)
end

local function roomOf(raid: Raid, roomId: string): any?
	local run = runOf(raid)
	local d = run and run.Dungeon
	return d and d.Rooms[roomId]
end

local function spawnMob(raid: Raid, mobId: string, position: Vector3, opts: { [string]: any }): Model?
	local run = runOf(raid)
	local mobs = getMobs()
	if not run or not mobs then
		return nil
	end
	local room = opts.Room or run.Room
	local options = {
		Region = room and room.Region or nil,
		RunId = raid.RunId,
		Level = raid.Level,
		HealthMult = opts.HealthMult,
		DamageMult = opts.DamageMult,
		Boss = opts.Boss,
		Elite = opts.Elite,
		OnlineRun = opts.OnlineRun,
	}
	local ok, model = call(mobs, "Spawn", mobId, position, options)
	if not ok or typeof(model) ~= "Instance" then
		return nil
	end
	if opts.EliteForce then
		model:SetAttribute("EliteForce", opts.EliteForce)
	end
	if opts.BossKey then
		model:SetAttribute("RaidBoss", opts.BossKey)
	end
	return model
end

local function alive(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil and CombatService.IsAlive(model)
end

local function fractionOf(model: Model?): number
	if not model then
		return 0
	end
	local health = tonumber(model:GetAttribute("Health")) or 0
	return health / math.max(maxHealthOf(model), 1)
end

----------------------------------------------------------------------------------------------------
-- State to the clients
----------------------------------------------------------------------------------------------------

local function broadcast(raid: Raid)
	local e = raid.Encounter
	local data: { [string]: any } = {
		RunId = raid.RunId,
		Wipes = raid.Wipes,
		Killed = raid.Killed,
		Encounter = nil,
	}
	if e then
		data.Encounter = e.Kind
		data.Phase = e.Phase
		data.Wave = e.Wave
		data.Waves = e.Waves
		data.BossName = e.BossName
		data.Markers = e.Markers
		local list = {}
		for _, model in e.Bosses or {} do
			if model.Parent then
				table.insert(list, model)
			end
		end
		data.Bosses = list
		local timers = {}
		for id, timer in e.Timers or {} do
			table.insert(timers, { Id = id, Label = timer.Label, EndsAt = timer.EndsAt, Duration = timer.Duration, Color = timer.Color })
		end
		table.sort(timers, function(a, b)
			return a.EndsAt < b.EndsAt
		end)
		data.Timers = timers
		data.Darkness = e.Darkness == true
		if e.Orbs then
			local orbs = {}
			for _, orb in e.Orbs do
				table.insert(orbs, orb.Position)
			end
			data.Orbs = orbs
			data.LightRadius = T.LightRadius
		end
		if e.Void then
			data.Void = { Center = e.Center, Radius = e.Void.Radius, Final = T.VoidEnd }
		end
		if e.SplitEndsAt then
			data.Split = { EndsAt = e.SplitEndsAt }
		end
	end
	fire(raid, "Raid", data)
end

local function setTimer(raid: Raid, id: string, label: string, seconds: number, color: Color3?)
	local e = raid.Encounter
	if not e then
		return
	end
	e.Timers = e.Timers or {}
	e.Timers[id] = { Label = label, EndsAt = serverNow() + seconds, Duration = seconds, Color = color }
	e.Dirty = true
end

local function clearTimer(raid: Raid, id: string)
	local e = raid.Encounter
	if e and e.Timers and e.Timers[id] then
		e.Timers[id] = nil
		e.Dirty = true
	end
end

----------------------------------------------------------------------------------------------------
-- The hall's look (the greybox re-skinned: obsidian, violet black-fire)
----------------------------------------------------------------------------------------------------

local function decorate(raid: Raid, run: any)
	local d = run.Dungeon
	if raid.Decorated or not d or not d.Folder then
		return
	end
	raid.Decorated = true
	-- the greybox's sandstone (floors, walls, pillars, wherever the builder put them) becomes obsidian and slate
	local floors = d.Floor
	for _, part in d.Folder:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 and part.Material == Enum.Material.Sandstone then
			if floors and part:IsDescendantOf(floors) then
				part.Material = Enum.Material.Slate
				part.Color = if part.Color.R > 0.6 then Color3.fromRGB(34, 30, 44) else Color3.fromRGB(28, 25, 37)
			else
				part.Material = Enum.Material.Basalt
				part.Color = Color3.fromRGB(30, 26, 40)
			end
		end
	end
	for _, part in (if d.Gates then d.Gates:GetDescendants() else {}) do
		if part:IsA("BasePart") then
			part.Color = Color3.fromRGB(120, 90, 200)
			part.Material = Enum.Material.Neon
			part.Transparency = math.max(part.Transparency, 0.35)
		end
	end
	local fxFolder = Instance.new("Folder")
	fxFolder.Name = "RaidFx"
	fxFolder.Parent = d.Folder
	raid.Fx = fxFolder
	-- violet flame columns along the walls of the three halls, a throne at the far end of the last
	local function column(at: Vector3, height: number)
		local base = Instance.new("Part")
		base.Name = "UmbralPillar"
		base.Anchored = true
		base.CanCollide = false
		base.CanQuery = false
		base.CanTouch = false
		base.Material = Enum.Material.Basalt
		base.Color = Color3.fromRGB(24, 20, 34)
		base.Size = Vector3.new(4, height, 4)
		base.CFrame = CFrame.new(at + Vector3.new(0, height / 2, 0))
		base.Parent = fxFolder
		local flame = Instance.new("Part")
		flame.Name = "BlackFire"
		flame.Anchored = true
		flame.CanCollide = false
		flame.CanQuery = false
		flame.CanTouch = false
		flame.Shape = Enum.PartType.Ball
		flame.Material = Enum.Material.Neon
		flame.Color = VIOLET
		flame.Transparency = 0.15
		flame.Size = Vector3.new(2.6, 2.6, 2.6)
		flame.CFrame = CFrame.new(at + Vector3.new(0, height + 1.2, 0))
		flame.Parent = fxFolder
		-- a wide, soft pool: the halls' preset is dim (DungeonLighting "Erebus"), so these pillars are what light the
		-- obsidian floor between them (polish step 2: Range 22 left the floor black past the pillar's foot)
		local light = Instance.new("PointLight")
		light.Color = VIOLET:Lerp(Color3.new(1, 1, 1), 0.25)
		light.Range = 36
		light.Brightness = 1.8
		light.Shadows = false
		light.Parent = flame
	end
	-- every room, the start room too (bot pass 2026-12-19: only H / A / T had pillars, so the party woke up in a black
	-- void); a small room still gets one pair
	for _, room in d.Rooms do
		if typeof(room.Min) == "Vector3" and typeof(room.Max) == "Vector3" and typeof(room.Center) == "Vector3" then
			local min, max = room.Min, room.Max
			local inset = 5
			local count = math.max(math.floor((max.Z - min.Z) / 36), 1)
			for i = 1, count do
				local z = min.Z + (max.Z - min.Z) * (i - 0.5) / count
				column(Vector3.new(min.X + inset, room.Center.Y, z), 10)
				column(Vector3.new(max.X - inset, room.Center.Y, z), 10)
			end
		end
	end
	local throneRoom = d.Rooms.T
	if throneRoom then
		local back = Vector3.new(throneRoom.Center.X, throneRoom.Center.Y, throneRoom.Min.Z + 10)
		local throne = Instance.new("Part")
		throne.Name = "UnlitThrone"
		throne.Anchored = true
		throne.Material = Enum.Material.Basalt
		throne.Color = Color3.fromRGB(16, 12, 24)
		throne.Size = Vector3.new(22, 16, 8)
		throne.CFrame = CFrame.new(back + Vector3.new(0, 8, 0))
		throne.Parent = fxFolder
		local halo = Instance.new("Part")
		halo.Name = "ThroneHalo"
		halo.Anchored = true
		halo.CanCollide = false
		halo.CanQuery = false
		halo.Shape = Enum.PartType.Cylinder
		halo.Material = Enum.Material.Neon
		halo.Color = VIOLET
		halo.Transparency = 0.3
		halo.Size = Vector3.new(0.6, 26, 26)
		halo.CFrame = CFrame.new(back + Vector3.new(0, 22, 2)) * CFrame.Angles(0, math.rad(90), 0)
		halo.Parent = fxFolder
	end
end

----------------------------------------------------------------------------------------------------
-- Loot, shards, lockout
----------------------------------------------------------------------------------------------------

local function addShards(player: Player, amount: number)
	local data = EndgameData.Raid(player)
	if not data or amount <= 0 then
		return
	end
	data.Shards += amount
	EndgameData.Dirty(player, true)
	OnlineNet.Toast(player, `+{amount} Umbral Shards ◆`, "Loot")
end

local function scatter(center: Vector3, radius: number): Vector3
	local angle = math.random() * math.pi * 2
	local r = radius * (0.4 + math.random() * 0.6)
	return center + Vector3.new(math.cos(angle) * r, 0, math.sin(angle) * r)
end

local function setPieceFor(player: Player, level: number, slot: string?): any?
	local hero = heroOf(player)
	local set = ItemSets.RaidSet(hero and Classes.Of(hero))
	if not set then
		return nil
	end
	local slots = {}
	for baseSlot in set.Pieces do
		table.insert(slots, baseSlot)
	end
	table.sort(slots)
	local chosen = if slot and set.Pieces[slot] then slot else slots[math.random(1, #slots)]
	local ok, item = call(getCraft(), "CreateSetItem", set.Id, chosen, level)
	return if ok and type(item) == "table" then item else nil
end

local function legendaryFor(player: Player, level: number): any?
	local stats = {}
	local okStats, sheet = call(getGear(), "GetStats", player)
	if okStats and type(sheet) == "table" then
		stats = sheet
	end
	local hero = heroOf(player)
	local ok, item = call(getItems(), "RollDrop", level, {
		MinRarity = "Legendary",
		Boss = true,
		MagicFind = stats.MagicFind or 0,
		ChampionId = hero and hero.ChampionId,
	})
	return if ok and type(item) == "table" then item else nil
end

local function giveXp(player: Player, raid: Raid, position: Vector3)
	local xp = Leveling.MobXp(BOSS_XP_COST, raid.Level, levelOf(player), { Boss = true })
	if xp > 0 then
		call(getProgression(), "AddXp", player, xp, position)
	end
end

-- The boss's chest: it appears where the boss fell, opens after a beat, and spills each player's spoils.
local function bossChest(raid: Raid, bossKey: string, at: Vector3)
	local boss = R.Bosses[bossKey]
	local loot = R.Loot[bossKey]
	local parent = raid.Fx or workspace
	local chest = Instance.new("Model")
	chest.Name = "RaidChest"
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Anchored = true
	body.CanCollide = false
	body.Size = Vector3.new(6, 3.4, 4)
	body.Material = Enum.Material.Basalt
	body.Color = Color3.fromRGB(30, 24, 44)
	body.CFrame = CFrame.new(at + Vector3.new(0, 1.7, 0))
	body.Parent = chest
	local trim = Instance.new("Part")
	trim.Name = "Trim"
	trim.Anchored = true
	trim.CanCollide = false
	trim.Size = Vector3.new(6.3, 0.5, 4.3)
	trim.Material = Enum.Material.Neon
	trim.Color = GOLD
	trim.CFrame = CFrame.new(at + Vector3.new(0, 3.2, 0))
	trim.Parent = chest
	local lid = Instance.new("Part")
	lid.Name = "Lid"
	lid.Anchored = true
	lid.CanCollide = false
	lid.Size = Vector3.new(6, 1.2, 4)
	lid.Material = Enum.Material.Basalt
	lid.Color = Color3.fromRGB(44, 36, 64)
	lid.CFrame = CFrame.new(at + Vector3.new(0, 4, 0))
	lid.Parent = chest
	local glow = Instance.new("PointLight")
	glow.Color = GOLD
	glow.Range = 18
	glow.Brightness = 0
	glow.Parent = body
	chest.PrimaryPart = body
	chest.Parent = parent
	fx(raid, { Kind = "Chest", Position = at, Boss = boss.Name })
	task.delay(2.5, function()
		if not chest.Parent then
			return
		end
		local hinge = lid.CFrame * CFrame.new(0, 0, 2)
		TweenService:Create(lid, TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			CFrame = hinge * CFrame.Angles(math.rad(-110), 0, 0) * CFrame.new(0, 0, -2),
		}):Play()
		TweenService:Create(glow, TweenInfo.new(0.6), { Brightness = 4 }):Play()
		local thisWeek = week()
		for _, player in humansIn(raid) do
			local data = EndgameData.Raid(player)
			giveXp(player, raid, at)
			call(getAchievements(), "Progress", player, "RaidKill:" .. bossKey, 1)
			if data then
				data.Kills[bossKey] = (data.Kills[bossKey] or 0) + 1
			end
			if data and data.Lockout[bossKey] == thisWeek then
				OnlineNet.Toast(player, `You have already claimed {boss.Name}'s spoils this week (lockout).`, "Warn")
				continue
			end
			if data then
				data.Lockout[bossKey] = thisWeek
			end
			call(getMounts(), "RollDrop", player, "Raid:" .. bossKey) -- mounts and companions (ONLINE.md "Mounts and Companions")
			local item = nil
			if math.random() < loot.SetChance then
				item = setPieceFor(player, raid.Level, nil)
			end
			item = item or legendaryFor(player, raid.Level)
			if item then
				call(getLoot(), "Drop", player, "Item", item, scatter(at, 6))
			end
			call(getInventory(), "AddGold", player, math.floor(loot.Gold * Leveling.Power(raid.Level)))
			addShards(player, boss.Shards)
			EndgameData.Dirty(player, true)
		end
		task.delay(40, function()
			if chest.Parent then
				chest:Destroy()
			end
		end)
	end)
end

----------------------------------------------------------------------------------------------------
-- Encounters: common
----------------------------------------------------------------------------------------------------

local function clearWeight(raid: Raid)
	local run = runOf(raid)
	for _, member in (if run then run.Members else {}) do
		if member.Model and member.Model.Parent then
			member.Model:SetAttribute("UmbralWeight", nil)
		end
	end
end

local function endEncounter(raid: Raid)
	local e = raid.Encounter
	if not e then
		return
	end
	raid.Encounter = nil
	for _, part in e.Parts or {} do
		if part.Parent then
			part:Destroy()
		end
	end
	for _, id in e.Telegraphs or {} do
		cancelTelegraph(raid, id)
	end
	clearWeight(raid)
	if raid.Opts then
		raid.Opts.NoStandRevive = nil
	end
	broadcast(raid)
end

local function newEncounter(raid: Raid, kind: string, room: any): any
	endEncounter(raid)
	local e = {
		Kind = kind,
		Room = room,
		Center = room.Center,
		StartedAt = os.clock(),
		Phase = 1,
		Timers = {},
		Parts = {},
		Telegraphs = {},
		Bosses = {},
		Adds = {},
		Dirty = true,
		Clock = {},
	}
	raid.Encounter = e
	return e
end

-- Every `seconds` (first after `first`), true once per period.
local function every(e: any, key: string, seconds: number, first: number?): boolean
	local now = os.clock()
	local due = e.Clock[key]
	if due == nil then
		e.Clock[key] = now + (first or seconds)
		return false
	end
	if now >= due then
		e.Clock[key] = now + seconds
		return true
	end
	return false
end

local function clearRoom(raid: Raid)
	local runId = raid.RunId
	endEncounter(raid)
	if runId then
		call(getTrials(), "ClearOnlineRoom", runId)
	end
end

local function edgePoint(e: any, inset: number): Vector3
	local room = e.Room
	local min, max = room.Min, room.Max
	local side = math.random(1, 4)
	local x, z
	if side == 1 then
		x, z = min.X + inset, min.Z + inset + math.random() * (max.Z - min.Z - inset * 2)
	elseif side == 2 then
		x, z = max.X - inset, min.Z + inset + math.random() * (max.Z - min.Z - inset * 2)
	elseif side == 3 then
		x, z = min.X + inset + math.random() * (max.X - min.X - inset * 2), min.Z + inset
	else
		x, z = min.X + inset + math.random() * (max.X - min.X - inset * 2), max.Z - inset - 14
	end
	return Vector3.new(x, room.Center.Y, z)
end

local function fxPart(e: any, props: { [string]: any }): BasePart
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	for k, v in props do
		(part :: any)[k] = v
	end
	table.insert(e.Parts, part)
	return part
end

----------------------------------------------------------------------------------------------------
-- The Hall of Hollow Kings (trash)
----------------------------------------------------------------------------------------------------

local TRASH = {
	{ "raid_hollow_king", "raid_hollow_king", "raid_umbral_shade", "raid_umbral_shade" },
	{ "raid_erebic_ker", "raid_erebic_ker", "raid_hollow_king", "raid_umbral_shade", "raid_umbral_shade" },
	{ "raid_hollow_king", "raid_hollow_king", "raid_erebic_ker", "raid_umbral_shade", "raid_umbral_shade" },
}
local ELITES = { { "raid_night_lemure", "Frozen" }, { "raid_night_lemure", "Mortar" }, { "raid_erebic_ker", "Arcane,Vampiric" } }

local function trashWave(raid: Raid, e: any)
	e.Wave += 1
	e.Adds = {}
	local room = e.Room
	local plan = table.clone(TRASH[((e.Wave - 1) % #TRASH) + 1])
	local extra = math.floor(math.max(raid.Weight - 1, 0) / 2)
	for i = 1, extra do
		table.insert(plan, if i % 2 == 0 then "raid_hollow_king" else "raid_umbral_shade")
	end
	local hm, dm = healthMult(raid, T.TrashHealth), damageMult(raid, T.TrashDamage)
	local spots = room.MobSpawns or {}
	for i, mobId in plan do
		local spot = spots[((i - 1) % math.max(#spots, 1)) + 1] or room.Center
		local model = spawnMob(raid, mobId, spot + Vector3.new(math.random(-3, 3), 0, math.random(-3, 3)), {
			HealthMult = hm,
			DamageMult = dm,
			OnlineRun = true,
		})
		if model then
			table.insert(e.Adds, model)
		end
	end
	local elites = if e.Wave >= T.TrashWaves then 2 else 1
	for i = 1, elites do
		local pick = ELITES[((e.Wave + i - 2) % #ELITES) + 1]
		local model = spawnMob(raid, pick[1], room.Center + Vector3.new((i - 1.5) * 16, 0, -20), {
			HealthMult = hm,
			DamageMult = dm,
			OnlineRun = true,
			Elite = "Champion",
			EliteForce = pick[2],
		})
		if model then
			table.insert(e.Adds, model)
		end
	end
	banner(raid, "THE HALL OF HOLLOW KINGS", `Pack {e.Wave} of {e.Waves}`, VIOLET)
	e.Dirty = true
end

local function startTrash(raid: Raid, room: any)
	local e = newEncounter(raid, "Trash", room)
	e.Wave = 0
	e.Waves = T.TrashWaves
	e.NextWaveAt = os.clock() + 1.5
	raid.Opts.NoStandRevive = nil
	broadcast(raid)
end

local function tickTrash(raid: Raid, e: any)
	local living = 0
	for _, model in e.Adds do
		if alive(model) then
			living += 1
		end
	end
	if living > 0 then
		e.NextWaveAt = nil
		return
	end
	if e.Wave >= e.Waves then
		for _, p in humansIn(raid) do
			addShards(p, R.TrashShards)
		end
		banner(raid, "THE HOLLOW KINGS FALL", "The way down opens", GOLD)
		clearRoom(raid)
		return
	end
	if not e.NextWaveAt then
		e.NextWaveAt = os.clock() + (if e.Wave == 0 then 1.5 else T.TrashWaveGap)
		setTimer(raid, "wave", `Pack {e.Wave + 1}`, e.NextWaveAt - os.clock(), VIOLET)
	elseif os.clock() >= e.NextWaveAt then
		e.NextWaveAt = nil
		clearTimer(raid, "wave")
		trashWave(raid, e)
	end
end

----------------------------------------------------------------------------------------------------
-- Achlys, the Death-Mist
----------------------------------------------------------------------------------------------------

local function startAchlys(raid: Raid, room: any)
	local e = newEncounter(raid, "Achlys", room)
	e.BossName = R.Bosses.achlys.Name
	e.Markers = { T.WailAt }
	raid.Opts.NoStandRevive = true
	local boss = spawnMob(raid, "raid_achlys", room.Center + Vector3.new(0, 0, -30), {
		HealthMult = healthMult(raid, T.BossHealth),
		DamageMult = damageMult(raid, T.BossDamage),
		Boss = true,
		BossKey = "achlys",
	})
	if boss then
		table.insert(e.Bosses, boss)
	end
	e.Pools = {}
	setTimer(raid, "tears", "Tears of Achlys", T.TearsEvery, Color3.fromRGB(200, 210, 230))
	introduce(raid, e, "achlys", boss, Color3.fromRGB(210, 215, 235), "ACHLYS, THE DEATH-MIST", "Spread from the marked. Kill the mourners.")
	funnel(raid, 2)
	broadcast(raid)
end

local function tickAchlys(raid: Raid, e: any, run: any)
	local boss = e.Bosses[1]
	if not alive(boss) then
		return -- the kill is handled by onMobDied
	end
	local now = os.clock()
	-- Tears of Achlys: a few marked members, a burst under each, then a lingering pool
	if every(e, "tears", T.TearsEvery, T.TearsEvery) then
		setTimer(raid, "tears", "Tears of Achlys", T.TearsEvery, Color3.fromRGB(200, 210, 230))
		local list = bodies(raid, run)
		local count = math.clamp(math.floor(#list / 3) + 1, 1, 4)
		for _ = 1, count do
			if #list == 0 then
				break
			end
			local victim = table.remove(list, math.random(1, #list))
			local root = rootOf(victim.Model)
			if root then
				local at = Vector3.new(root.Position.X, e.Center.Y, root.Position.Z)
				table.insert(e.Telegraphs, telegraph(raid, { Shape = "Circle", Position = at, Radius = T.TearsRadius, Duration = 2.2 }))
				task.delay(2.2, function()
					if raid.Encounter ~= e then
						return
					end
					for _, b in bodies(raid) do
						local r = rootOf(b.Model)
						if r and flat(r.Position - at).Magnitude <= T.TearsRadius then
							hurt(b.Model, T.TearsDamage * 2.5, "TearsOfAchlys")
						end
					end
					local pool = fxPart(e, {
						Name = "DeathMist",
						Shape = Enum.PartType.Cylinder,
						Size = Vector3.new(0.4, T.TearsRadius * 2, T.TearsRadius * 2),
						CFrame = CFrame.new(at + Vector3.new(0, 0.15, 0)) * CFrame.Angles(0, 0, math.rad(90)),
						Material = Enum.Material.Neon,
						Color = Color3.fromRGB(170, 180, 205),
						Transparency = 0.55,
						Parent = raid.Fx,
					})
					table.insert(e.Pools, { Part = pool, Position = at, Until = os.clock() + 9 })
					BotIntel.Mark(nil, at, T.TearsRadius, 9)
				end)
			end
		end
	end
	-- the pools gnaw at whoever stands in them
	if every(e, "pools", 0.5, 0.5) then
		for i = #e.Pools, 1, -1 do
			local pool = e.Pools[i]
			if now >= pool.Until then
				pool.Part:Destroy()
				table.remove(e.Pools, i)
				continue
			end
			for _, b in bodies(raid, run) do
				local r = rootOf(b.Model)
				if r and flat(r.Position - pool.Position).Magnitude <= T.TearsRadius then
					hurt(b.Model, T.TearsDamage * 0.5, "DeathMist")
				end
			end
		end
	end
	-- the mourners at half health
	if not e.Wailed and fractionOf(boss) <= T.WailAt then
		e.Wailed = true
		e.Phase = 2
		local count = T.WailCount + math.floor(raid.Weight / 4)
		for i = 1, count do
			local add = spawnMob(raid, "raid_achlys_wail", edgePoint(e, 10), {
				HealthMult = healthMult(raid, T.TrashHealth),
				DamageMult = damageMult(raid, T.TrashDamage),
				OnlineRun = true,
			})
			if add then
				add:SetAttribute("BotFocus", true) -- companions kill the mourners first (BotService chooseTarget)
				table.insert(e.Adds, add)
			end
			if i == 1 then
				banner(raid, "ACHLYS WAILS", "Her mourners rise from the mist", Color3.fromRGB(210, 215, 235))
			end
		end
		e.Dirty = true
	end
end

----------------------------------------------------------------------------------------------------
-- Erebus, the Unlit
----------------------------------------------------------------------------------------------------

local SHADE_COLOR = Color3.fromRGB(20, 10, 40)

local function placeOrbs(raid: Raid, e: any)
	for _, orb in e.Orbs or {} do
		orb.Part:Destroy()
		orb.Ring:Destroy()
	end
	e.Orbs = {}
	local count = T.LightOrbs + (if raid.Weight >= 7 then 1 else 0)
	local start = math.random() * math.pi * 2
	for i = 1, count do
		local angle = start + (i - 1) / count * math.pi * 2
		local distance = 26 + math.random() * 22
		local at = e.Center + Vector3.new(math.cos(angle) * distance, 0, math.sin(angle) * distance)
		local orb = fxPart(e, {
			Name = "LightOrb",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(3.2, 3.2, 3.2),
			CFrame = CFrame.new(at + Vector3.new(0, 4.5, 0)),
			Material = Enum.Material.Neon,
			Color = Color3.fromRGB(255, 236, 170),
			Parent = raid.Fx,
		})
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 226, 160)
		light.Range = T.LightRadius * 2.2
		light.Brightness = 3
		light.Shadows = false
		light.Parent = orb
		local ring = fxPart(e, {
			Name = "LightPool",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.3, T.LightRadius * 2, T.LightRadius * 2),
			CFrame = CFrame.new(at + Vector3.new(0, 0.12, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			Material = Enum.Material.Neon,
			Color = Color3.fromRGB(255, 220, 140),
			Transparency = 0.78,
			Parent = raid.Fx,
		})
		table.insert(e.Orbs, { Part = orb, Ring = ring, Position = at })
	end
	e.Dirty = true
end

local function inLight(e: any, position: Vector3): boolean
	for _, orb in e.Orbs or {} do
		if flat(position - orb.Position).Magnitude <= T.LightRadius then
			return true
		end
	end
	return false
end

local function newShade(raid: Raid, e: any): any
	local at = edgePoint(e, 8)
	local part = fxPart(e, {
		Name = "Shade",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(4.5, 4.5, 4.5),
		CFrame = CFrame.new(at + Vector3.new(0, 3, 0)),
		Material = Enum.Material.Neon,
		Color = SHADE_COLOR,
		Transparency = 0.1,
		Parent = raid.Fx,
	})
	local eyes = Instance.new("PointLight")
	eyes.Color = Color3.fromRGB(150, 90, 255)
	eyes.Range = 10
	eyes.Brightness = 2
	eyes.Parent = part
	local trail = Instance.new("ParticleEmitter")
	trail.Texture = "rbxasset://textures/particles/smoke_main.dds"
	trail.Color = ColorSequence.new(Color3.fromRGB(40, 20, 70))
	trail.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.5), NumberSequenceKeypoint.new(1, 5) })
	trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1) })
	trail.Lifetime = NumberRange.new(0.8, 1.2)
	trail.Rate = 18
	trail.Speed = NumberRange.new(0.5, 1.5)
	trail.Parent = part
	return { Part = part, Position = at, Prey = nil, Respawn = nil }
end

local function preyFor(raid: Raid, run: any): Body?
	local list = bodies(raid, run)
	local humans = {}
	for _, b in list do
		if b.Player then
			table.insert(humans, b)
		end
	end
	local pool = if #humans > 0 then humans else list
	return if #pool > 0 then pool[math.random(1, #pool)] else nil
end

local function tickShades(raid: Raid, e: any, run: any, dt: number)
	for _, shade in e.Shades do
		if shade.Respawn then
			if os.clock() >= shade.Respawn then
				shade.Respawn = nil
				shade.Position = edgePoint(e, 8)
				shade.Part.Transparency = 0.1
				shade.Prey = nil
			else
				continue
			end
		end
		if not shade.Prey or not alive(shade.Prey.Model) then
			shade.Prey = preyFor(raid, run)
		end
		local prey = shade.Prey
		local root = prey and rootOf(prey.Model)
		if not root then
			continue
		end
		local to = flat(root.Position - shade.Position)
		local step = T.ShadeSpeed * dt
		if to.Magnitude <= 3 then
			hurt(prey.Model, T.ShadeHit, "UmbralShade")
			shade.Respawn = os.clock() + 4
			shade.Part.Transparency = 1
			continue
		end
		local nextPos = shade.Position + to.Unit * math.min(step, to.Magnitude)
		if inLight(e, nextPos) then
			-- the light burns it away
			shade.Respawn = os.clock() + 6
			shade.Part.Transparency = 1
			fx(raid, { Kind = "ShadeBurn", Position = nextPos })
			continue
		end
		shade.Position = nextPos
		shade.Part.CFrame = CFrame.new(nextPos + Vector3.new(0, 3 + math.sin(os.clock() * 4) * 0.4, 0))
	end
end

local function splitHealth(raid: Raid, e: any): number
	return math.max(e.MainMax * T.Phase3At * 0.7, 1)
end

local function spawnHalf(raid: Raid, e: any, mobId: string, offset: number, fraction: number): Model?
	local half = spawnMob(raid, mobId, e.Center + Vector3.new(offset, 0, -12), {
		HealthMult = healthMult(raid, T.BossHealth),
		DamageMult = damageMult(raid, T.BossDamage),
		Boss = true,
		BossKey = "erebus",
	})
	if half then
		local maxHealth = splitHealth(raid, e)
		half:SetAttribute("BaseMaxHealth", maxHealth)
		half:SetAttribute("MaxHealth", maxHealth)
		half:SetAttribute("Health", math.max(maxHealth * fraction, 1))
		half:SetAttribute("ErebusHalf", mobId)
	end
	return half
end

local function enterPhase2(raid: Raid, e: any)
	e.Phase = 2
	e.Darkness = true
	e.Markers = { T.Phase2At, T.Phase3At }
	e.PulseCount = 0
	placeOrbs(raid, e)
	e.Shades = {}
	local count = T.ShadeCount + math.floor(raid.Weight / 4)
	for _ = 1, count do
		table.insert(e.Shades, newShade(raid, e))
	end
	-- the heralds fade with the light
	for _, add in e.Adds do
		if alive(add) then
			CombatService.Kill(add, nil)
		end
	end
	clearTimer(raid, "adds")
	setTimer(raid, "pulse", "Wail of Erebus", T.PulseEvery, RED)
	setTimer(raid, "soak", "Darkness Falls (soak)", T.SoakEvery * 0.6, GOLD)
	e.Clock.pulse = os.clock() + T.PulseEvery
	e.Clock.soak = os.clock() + T.SoakEvery * 0.6
	e.Clock.orbs = os.clock() + 28
	banner(raid, "THE LIGHT GOES OUT", "Stand in the light. Hold the circles. Endure the wail.", VIOLET)
	e.Dirty = true
end

local function enterPhase3(raid: Raid, e: any)
	local main = e.Bosses[1]
	local at = main and rootOf(main)
	e.Phase = 3
	e.Darkness = false
	for _, shade in e.Shades or {} do
		shade.Part:Destroy()
	end
	e.Shades = {}
	for _, orb in e.Orbs or {} do
		orb.Part:Destroy()
		orb.Ring:Destroy()
	end
	e.Orbs = nil
	for _, soak in e.Soaks or {} do
		soak.Part:Destroy()
	end
	e.Soaks = {}
	clearTimer(raid, "pulse")
	clearTimer(raid, "soak")
	if main and main.Parent then
		call(getMobs(), "Despawn", main)
	end
	fx(raid, { Kind = "Split", Position = if at then at.Position else e.Center })
	e.Bosses = {}
	e.Halves = {}
	e.HalfDead = {}
	for i, mobId in { "raid_erebus_dusk", "raid_erebus_night" } do
		local half = spawnHalf(raid, e, mobId, if i == 1 then -16 else 16, 1)
		if half then
			table.insert(e.Bosses, half)
			e.Halves[mobId] = half
		end
	end
	e.BossName = "Erebus, Sundered"
	e.Markers = {}
	e.SplitAt = os.clock()
	e.EnrageAt = os.clock() + T.Enrage
	e.Void = { Radius = T.VoidStart }
	setTimer(raid, "enrage", "ENRAGE", T.Enrage, RED)
	banner(raid, "EREBUS SUNDERS HIMSELF", "Kill both halves within 10 seconds of each other", RED)
	e.Dirty = true
end

local function startErebus(raid: Raid, room: any)
	local e = newEncounter(raid, "Erebus", room)
	e.BossName = R.Bosses.erebus.Name
	e.Markers = { T.Phase2At, T.Phase3At }
	e.Weight = {}
	e.WeightClock = 0
	e.Soaks = {}
	raid.Opts.NoStandRevive = true
	local boss = spawnMob(raid, "raid_erebus", room.Center + Vector3.new(0, 0, -45), {
		HealthMult = healthMult(raid, T.BossHealth),
		DamageMult = damageMult(raid, T.BossDamage),
		Boss = true,
		BossKey = "erebus",
	})
	if boss then
		table.insert(e.Bosses, boss)
		e.MainMax = maxHealthOf(boss)
	else
		e.MainMax = 1
	end
	setTimer(raid, "adds", "Heralds of Night", T.AddEvery * 0.6, VIOLET)
	e.Clock.adds = os.clock() + T.AddEvery * 0.6
	introduce(raid, e, "erebus", boss, VIOLET, "EREBUS, THE UNLIT", "Tanks: swap at 5 Umbral Weight. Kill the heralds.")
	funnel(raid, 4)
	broadcast(raid)
end

-- Umbral Weight on whoever he is hitting; the tank swap.
local function tickWeight(raid: Raid, e: any, run: any, dt: number)
	local boss = e.Bosses[1]
	local mobs = getMobs()
	if not alive(boss) or not mobs then
		return
	end
	local okView, target = call(mobs, "EliteView", boss)
	target = if okView and typeof(target) == "Instance" then target else nil
	e.WeightClock += dt
	local tick = e.WeightClock >= T.WeightTick
	if tick then
		e.WeightClock = 0
	end
	local list = bodies(raid, run)
	for _, b in list do
		local stacks = tonumber(b.Model:GetAttribute("UmbralWeight")) or 0
		if b.Model == target then
			if tick then
				stacks = math.min(stacks + 1, T.WeightMax)
			end
		else
			e.Decay = e.Decay or {}
			e.Decay[b.Model] = (e.Decay[b.Model] or 0) + dt
			if e.Decay[b.Model] >= T.WeightDecay then
				e.Decay[b.Model] = 0
				stacks = math.max(stacks - 1, 0)
			end
		end
		b.Model:SetAttribute("UmbralWeight", if stacks > 0 then stacks else nil)
	end
	-- the fallen shed their weight (a resurrected member comes back clean)
	for _, member in run.Members do
		local model = member.Model
		if model and (member.Downed or member.Left) and model:GetAttribute("UmbralWeight") ~= nil then
			model:SetAttribute("UmbralWeight", nil)
		end
	end
	if not target then
		return
	end
	-- who has him: a tank (swap at WeightSwapAt) or anyone else (a tank takes him back at once)
	local targetRole = "Damage"
	for _, b in list do
		if b.Model == target then
			targetRole = b.Role
			break
		end
	end
	local stacks = tonumber(target:GetAttribute("UmbralWeight")) or 0
	if targetRole == "Tank" and stacks < T.WeightSwapAt then
		e.SwapCalled = nil
		e.SwapAlertAt = nil
		return
	end
	-- the taker: the least-weighted other tank under the swap threshold, a companion first (it answers at once;
	-- a player tank is only told to)
	local other: Body? = nil
	local function better(b: Body): boolean
		if not other then
			return true
		end
		if (b.Player == nil) ~= (other.Player == nil) then
			return b.Player == nil
		end
		return (tonumber(b.Model:GetAttribute("UmbralWeight")) or 0) < (tonumber(other.Model:GetAttribute("UmbralWeight")) or 0)
	end
	for _, b in list do
		if b.Role == "Tank" and b.Model ~= target and (tonumber(b.Model:GetAttribute("UmbralWeight")) or 0) < T.WeightSwapAt and better(b) then
			other = b
		end
	end
	if not other then
		return
	end
	if not other.Player then
		if not e.SwapCalled or os.clock() - e.SwapCalled > 4 then
			e.SwapCalled = os.clock()
			call(mobs, "Taunt", boss, other.Model, 6, SWAP_THREAT)
			fx(raid, { Kind = "Banner", Text = `{other.Name} taunts Erebus`, Sub = if targetRole == "Tank" then "Umbral Weight swap" else "Back on the tank", Color = Color3.fromRGB(110, 170, 255), Small = true })
		end
	else
		local now = os.clock()
		e.SwapAlertAt = e.SwapAlertAt or now
		if now - e.SwapAlertAt >= SWAP_GRACE and target:GetAttribute("UmbralWeight") ~= nil and not Players:GetPlayerFromCharacter(target) then
			-- the player tank never taunted (no Taunt on their bar?): the weighted companion steps away and he turns on them
			e.SwapAlertAt = nil
			e.SwapCalled = now
			call(mobs, "Taunt", boss, other.Model, 6, SWAP_THREAT)
			fx(raid, { Kind = "Banner", Text = `Erebus turns on {other.Name}`, Sub = "Umbral Weight swap", Color = Color3.fromRGB(110, 170, 255), Small = true })
		elseif not e.SwapCalled or now - e.SwapCalled > 5 then
			e.SwapCalled = now
			OnlineNet.Fire(other.Player, "RaidFx", { Kind = "Alert", Text = "TAUNT EREBUS NOW!" })
		end
	end
end

local function tickErebus(raid: Raid, e: any, run: any, dt: number)
	local now = os.clock()
	if e.Phase == 1 or e.Phase == 2 then
		local boss = e.Bosses[1]
		if not alive(boss) then
			return
		end
		tickWeight(raid, e, run, dt)
		-- living heralds shroud him
		local living = 0
		for _, add in e.Adds do
			if alive(add) then
				living += 1
			end
		end
		if boss:GetAttribute("Shrouded") ~= (if living > 0 then living else nil) then
			boss:SetAttribute("Shrouded", if living > 0 then living else nil)
		end
		if e.Phase == 1 and every(e, "adds", T.AddEvery) then
			setTimer(raid, "adds", "Heralds of Night", T.AddEvery, VIOLET)
			local count = T.AddCount + math.floor(raid.Weight / 4)
			for _ = 1, count do
				local add = spawnMob(raid, "raid_umbral_herald", edgePoint(e, 10), {
					HealthMult = healthMult(raid, T.TrashHealth),
					DamageMult = damageMult(raid, T.TrashDamage),
					OnlineRun = true,
				})
				if add then
					add:SetAttribute("BotFocus", true) -- companions break the shroud first (BotService chooseTarget)
					table.insert(e.Adds, add)
				end
			end
			banner(raid, "HERALDS OF NIGHT", "They shroud him: kill them!", VIOLET)
		end
		local fraction = fractionOf(boss)
		if e.Phase == 1 and fraction <= T.Phase2At then
			enterPhase2(raid, e)
		elseif e.Phase == 2 and fraction <= T.Phase3At then
			enterPhase3(raid, e)
			return
		end
	end
	if e.Phase == 2 then
		tickShades(raid, e, run, dt)
		if every(e, "orbs", 28) then
			placeOrbs(raid, e)
			banner(raid, "THE LIGHT MOVES", nil, GOLD)
		end
		-- Gloom: players outside the light
		if every(e, "gloom", T.GloomTick) then
			for _, b in bodies(raid, run) do
				local r = rootOf(b.Model)
				if b.Player and r and not inLight(e, r.Position) then
					hurt(b.Model, T.GloomDamage, "Gloom")
				end
			end
		end
		-- the Wail: a raid-wide heal check that grows
		if every(e, "pulse", T.PulseEvery) then
			e.PulseCount += 1
			local amount = T.PulseDamage * (1 + T.PulseRamp * (e.PulseCount - 1))
			for _, b in bodies(raid, run) do
				hurt(b.Model, amount, "WailOfErebus")
			end
			fx(raid, { Kind = "Pulse", Count = e.PulseCount })
			setTimer(raid, "pulse", `Wail of Erebus ({e.PulseCount + 1})`, T.PulseEvery, RED)
		end
		-- soak circles
		if every(e, "soak", T.SoakEvery) then
			setTimer(raid, "soak", "Darkness Falls (soak)", T.SoakEvery, GOLD)
			local humans = #humansIn(raid)
			local circles = if raid.Weight >= 6 and humans >= 2 then 2 else 1
			for i = 1, circles do
				local angle = math.random() * math.pi * 2
				local distance = 10 + math.random() * 24
				local at = e.Center + Vector3.new(math.cos(angle) * distance, 0, math.sin(angle) * distance)
				local need = math.clamp(math.floor(#bodies(raid, run) / 4), 1, 3)
				need = math.min(need, math.max(humans, 1))
				local id = telegraph(raid, { Shape = "Circle", Position = at, Radius = T.SoakRadius, Duration = T.SoakTime, Danger = "Safe" })
				table.insert(e.Telegraphs, id)
				local part = fxPart(e, {
					Name = "SoakCircle",
					Size = Vector3.new(1, 1, 1),
					Transparency = 1,
					CFrame = CFrame.new(at + Vector3.new(0, 4, 0)),
					Parent = raid.Fx,
				})
				local gui = Instance.new("BillboardGui")
				gui.Name = "Need"
				gui.Size = UDim2.fromOffset(120, 40)
				gui.AlwaysOnTop = true
				gui.LightInfluence = 0
				gui.MaxDistance = 200
				gui.Parent = part
				local label = Instance.new("TextLabel")
				label.Size = UDim2.fromScale(1, 1)
				label.BackgroundTransparency = 1
				label.Font = Enum.Font.GothamBlack
				label.TextSize = 22
				label.TextColor3 = GOLD
				label.TextStrokeTransparency = 0.2
				label.Text = `◆ 0 / {need}`
				label.Parent = gui
				table.insert(e.Soaks, { Part = part, Label = label, Position = at, Need = need, EndsAt = now + T.SoakTime, Index = i })
				-- companions fill the circle too (BotService soakGoal): the nearest missing ones walk in
				BotIntel.MarkGoal(nil, at, T.SoakRadius, T.SoakTime, need)
			end
		end
		for i = #e.Soaks, 1, -1 do
			local soak = e.Soaks[i]
			local inside = 0
			for _, b in bodies(raid, run) do
				local r = rootOf(b.Model)
				if r and flat(r.Position - soak.Position).Magnitude <= T.SoakRadius then
					inside += 1
				end
			end
			soak.Label.Text = `◆ {inside} / {soak.Need}`
			soak.Label.TextColor3 = if inside >= soak.Need then Color3.fromRGB(140, 255, 150) else GOLD
			if now >= soak.EndsAt then
				local held = inside >= soak.Need
				fx(raid, { Kind = "Soak", Position = soak.Position, Held = held })
				if not held then
					for _, b in bodies(raid, run) do
						hurt(b.Model, T.SoakFail, "DarknessFalls")
					end
					banner(raid, "THE DARK BREAKS THROUGH", `A circle needed {soak.Need}`, RED)
				end
				soak.Part:Destroy()
				table.remove(e.Soaks, i)
			end
		end
	elseif e.Phase == 3 then
		-- the void closes in
		local t = math.clamp((now - e.SplitAt) / T.Enrage, 0, 1)
		local radius = T.VoidStart + (T.VoidEnd - T.VoidStart) * t
		if math.abs(radius - e.Void.Radius) > 0.5 then
			e.Void.Radius = radius
			e.Dirty = true
		end
		if every(e, "void", 1) then
			for _, b in bodies(raid, run) do
				local r = rootOf(b.Model)
				if r and flat(r.Position - e.Center).Magnitude > radius then
					hurt(b.Model, T.VoidDamage, "Void")
				end
			end
		end
		-- enrage: the end of everyone
		if now >= e.EnrageAt and every(e, "enrage", 1) then
			if not e.Enraged then
				e.Enraged = true
				banner(raid, "EREBUS ENRAGES", "The dark swallows the hall", RED)
			end
			for _, b in bodies(raid, run) do
				hurt(b.Model, 0.5, "EndlessNight")
			end
		end
		-- the split window: a fallen half reforms if its twin outlives it too long
		if e.SplitEndsAt and serverNow() >= e.SplitEndsAt then
			e.SplitEndsAt = nil
			clearTimer(raid, "split")
			for mobId, deadAt in e.HalfDead do
				if deadAt then
					e.HalfDead[mobId] = nil
					local half = spawnHalf(raid, e, mobId, if mobId == "raid_erebus_dusk" then -16 else 16, T.ReformHealth)
					if half then
						e.Halves[mobId] = half
						table.insert(e.Bosses, half)
					end
					banner(raid, "EREBUS REFORMS", "Both halves must fall together", RED)
				end
			end
			e.Dirty = true
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Kills
----------------------------------------------------------------------------------------------------

local function victory(raid: Raid, bossKey: string, at: Vector3)
	raid.Killed[bossKey] = true
	raid.Clearing = true
	local e = raid.Encounter
	if e then
		for _, add in e.Adds do
			if alive(add) then
				CombatService.Kill(add, nil)
			end
		end
	end
	banner(raid, `{string.upper(R.Bosses[bossKey].Name)} IS DEFEATED`, if bossKey == "erebus" then "The Halls of Erebus are cleared" else "The way down opens", GOLD)
	funnel(raid, if bossKey == "erebus" then 5 else 3)
	local telemetry = getTelemetry()
	for _, player in humansIn(raid) do
		call(telemetry, "Progression", player, "RaidBoss", bossKey, { Value = raid.Wipes, Detail = `Wipes - {math.min(raid.Wipes, 5)}{if raid.Wipes > 5 then "+" else ""}` })
	end
	if bossKey == "erebus" then
		for _, player in humansIn(raid) do
			call(getAchievements(), "Progress", player, "RaidClears", 1)
			if raid.Wipes == 0 then
				call(getAchievements(), "Progress", player, "RaidFlawless", 1)
			end
			local data = EndgameData.Raid(player)
			if data then
				data.Clears += 1
				EndgameData.Dirty(player, true)
			end
		end
		local cleared = humansIn(raid)
		if #cleared > 0 and raid.StartedAt then
			call(getBoards(), "SubmitClear", cleared, "Raid", "Erebus", os.clock() - raid.StartedAt)
		end
	end
	bossChest(raid, bossKey, at)
	endEncounter(raid)
	local runId = raid.RunId
	-- a beat for the chest before the hall opens (the throne room ends the run: the results screen)
	task.delay(if bossKey == "erebus" then 7 else 3.5, function()
		if runId then
			call(getTrials(), "ClearOnlineRoom", runId)
		end
	end)
end

local function onMobDied(model: Model, _killer: Model?, mobId: string?, runId: any)
	local raid = if typeof(runId) == "number" then raids[runId] else nil
	local e = raid and raid.Encounter
	if not raid or not e then
		return
	end
	local root = rootOf(model)
	local at = if root then Vector3.new(root.Position.X, e.Center.Y, root.Position.Z) else e.Center
	if e.Kind == "Achlys" and model == e.Bosses[1] then
		victory(raid, "achlys", at)
	elseif e.Kind == "Erebus" then
		if e.Phase < 3 and model == e.Bosses[1] then
			-- killed outright before the split (debug): treat as the end
			victory(raid, "erebus", at)
			return
		end
		local half = model:GetAttribute("ErebusHalf")
		if type(half) ~= "string" or e.Phase ~= 3 then
			return
		end
		e.Halves[half] = nil
		local index = table.find(e.Bosses, model)
		if index then
			table.remove(e.Bosses, index)
		end
		local otherAlive = false
		for _, m in e.Halves do
			if alive(m) then
				otherAlive = true
			end
		end
		if not otherAlive then
			clearTimer(raid, "split")
			victory(raid, "erebus", at)
			return
		end
		e.HalfDead[half] = serverNow()
		e.SplitEndsAt = serverNow() + T.SplitWindow
		setTimer(raid, "split", "Kill the other half!", T.SplitWindow, RED)
		banner(raid, `{string.upper(mobId == "raid_erebus_dusk" and "Dusk" or "Night")}-HALF FALLS`, "10 seconds to fell the other!", RED)
		e.Dirty = true
	end
end

----------------------------------------------------------------------------------------------------
-- Damage rules (Umbral Weight, the shroud, the split guard)
----------------------------------------------------------------------------------------------------

local function raidOfModel(model: Model?): Raid?
	if typeof(model) ~= "Instance" then
		return nil
	end
	local runId = model:GetAttribute("RunId")
	return if typeof(runId) == "number" then raids[runId] else nil
end

local function damageFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	-- Erebus hits harder on whoever carries the weight
	if source and source:GetAttribute("RaidBoss") == "erebus" then
		local stacks = tonumber(target:GetAttribute("UmbralWeight")) or 0
		if stacks > 0 then
			amount *= 1 + stacks * T.WeightPerStack
		end
	end
	local bossKey = target:GetAttribute("RaidBoss")
	if bossKey == "erebus" then
		local shroud = tonumber(target:GetAttribute("Shrouded")) or 0
		if shroud > 0 then
			amount *= math.max(1 - T.AddShroud * shroud, 0.4)
		end
		-- he can't be burst past the split
		local raid = raidOfModel(target)
		local e = raid and raid.Encounter
		if e and e.Kind == "Erebus" and e.Phase < 3 and target == e.Bosses[1] then
			local health = tonumber(target:GetAttribute("Health")) or 0
			local floor = maxHealthOf(target) * T.Phase3At * 0.98
			amount = math.min(amount, math.max(health - floor, 0))
		end
	end
	return amount
end

----------------------------------------------------------------------------------------------------
-- Hooks (TrialService Online.Room / Online.Wipe) and the run's life
----------------------------------------------------------------------------------------------------

local ENCOUNTER_OF = { H = startTrash, A = startAchlys, T = startErebus }
local DOOR_OF = { H = "C1", A = "C2", T = "C3" }

local function hooksFor(raid: Raid)
	local h = {}
	function h.Room(run: any, room: any): string?
		if not raids[run.Id] then
			raids[run.Id] = raid
			raid.RunId = run.Id
		end
		raid.Opts = run.Online
		raid.Clearing = false
		local start = ENCOUNTER_OF[room.Id]
		if not start then
			return nil
		end
		decorate(raid, run)
		local ok, err = pcall(start, raid, room)
		if not ok then
			warnOnce("start" .. tostring(err), `encounter {room.Id} failed: {err}`)
			return nil
		end
		return "Scripted"
	end
	function h.Wipe(run: any): boolean?
		local e = raid.Encounter
		if not e then
			-- the boss just fell and its chest is opening: everyone gets up when the room clears
			return if raid.Clearing then true else nil
		end
		if e.Rezzing then
			return true -- a companion is already raising someone
		end
		-- Every player is down, but the companions still stand: a healer companion casts a battle resurrection
		-- (COMPANION_REZZES per encounter) instead of calling the wipe, so a lone player with a backfilled group
		-- isn't wiped by one bad moment. Out of charges (or no healer standing): the raid has fallen.
		local healer: Body? = nil
		for _, body in bodies(raid, run) do
			if body.Player == nil and body.Role == "Healer" then
				healer = body
				break
			end
		end
		if healer and (e.Rezzes or 0) < COMPANION_REZZES then
			e.Rezzes = (e.Rezzes or 0) + 1
			e.Rezzing = true
			local caster = healer
			local runId = run.Id
			banner(raid, `{caster.Name} begins a resurrection`, `Battle resurrections left: {COMPANION_REZZES - e.Rezzes}`, Color3.fromRGB(120, 230, 140))
			task.delay(COMPANION_REZ_CAST, function()
				if raid.Encounter ~= e then
					return
				end
				e.Rezzing = nil
				local raised = false
				if alive(caster.Model) then
					for _, member in run.Members do
						if member.Player and member.Downed and not member.Left and member.Model then
							local okRevive, result = call(getTrials(), "ReviveOnline", runId, member.Model, 0.5, member.DownedPosition)
							if okRevive and result == true then
								raised = true
								fx(raid, { Kind = "Banner", Text = `{member.Name} is resurrected`, Color = Color3.fromRGB(120, 230, 140), Small = true })
								break
							end
						end
					end
				end
				if not raised then
					-- the healer fell mid-cast (or nobody could be raised): run the wipe check again
					local okRun, current = call(getTrials(), "GetRun", runId)
					if okRun and current == run then
						h.Wipe(run)
					end
				end
			end)
			return true
		end
		local roomId = e.Room.Id
		raid.Wipes += 1
		local telemetry = getTelemetry()
		for _, p in humansIn(raid) do
			call(telemetry, "Custom", p, "RaidWipe", 1, { `Boss - {if e.Kind == "Trash" then "trash" else string.lower(tostring(e.Kind))}`, `Phase - {e.Phase or 1}` })
		end
		endEncounter(raid)
		fx(raid, { Kind = "Wipe" })
		banner(raid, "THE RAID HAS FALLEN", "Regroup at the door and try again", RED)
		local runId = run.Id
		task.delay(3, function()
			local door = roomOf(raid, DOOR_OF[roomId] or "S")
			call(getTrials(), "ResetOnlineRoom", runId, if door then door.Center else nil)
		end)
		return true
	end
	return h
end

-- FinderService's raid groups: (ok, reason?, runId?).
function RaidService.Launch(players: { Player }, opts: { [string]: any }): (boolean, string?, number?)
	local dungeons = getDungeons()
	if not dungeons or type(dungeons.StartGroupRun) ~= "function" then
		return false, "The Halls of Erebus are sealed (dungeons unavailable)."
	end
	local companions = if type(opts.AllyBots) == "table" then #opts.AllyBots else 0
	local raid: Raid = {
		RunId = nil,
		GroupId = opts.GroupId,
		Level = math.max(tonumber(opts.Level) or 1, 1),
		Players = table.clone(players),
		Roles = if type(opts.Roles) == "table" then opts.Roles else {},
		Weight = #players + companions * T.CompanionWeight,
		Companions = companions,
		Encounter = nil,
		Killed = {},
		Wipes = 0,
		Decorated = false,
		Fx = nil,
		Finished = opts.Finished,
		Opts = nil,
		StartedAt = os.clock(),
	}
	local h = hooksFor(raid)
	pending[raid] = true
	local ok, reason, runId = dungeons.StartGroupRun(players, REALM, {
		AllyBots = opts.AllyBots,
		Bot = opts.Bot,
		Returns = opts.Returns,
		Name = R.Name,
		Hooks = h,
		Finished = function(id: number, won: boolean, list: { Player })
			if raid.Finished then
				pcall(raid.Finished, id, won, list)
			end
		end,
	})
	pending[raid] = nil
	if not ok or typeof(runId) ~= "number" then
		return false, reason
	end
	raid.RunId = runId
	raids[runId] = raid
	local okRun, run = call(getTrials(), "GetRun", runId)
	if okRun and type(run) == "table" then
		raid.Opts = run.Online
		-- the raid has up to 10: its party cap (StartGroupRun capped it at the players; add the companions' seats)
	end
	for _, p in players do
		p:SetAttribute("InRaid", runId)
	end
	funnel(raid, 1, players)
	return true, nil, runId
end

function RaidService.Summary(player: Player): { [string]: any }?
	local data = EndgameData.Raid(player)
	if not data then
		return nil
	end
	local thisWeek = week()
	local lockout = {}
	for _, key in R.BossOrder do
		lockout[key] = data.Lockout[key] == thisWeek
	end
	return {
		Shards = data.Shards,
		Week = thisWeek,
		Lockout = lockout,
		Clears = data.Clears,
		ResetAt = WeeklyChallenge.WeekEnd(thisWeek),
	}
end

local function tickRaid(raid: Raid, dt: number)
	local run = runOf(raid)
	if not run or run.Phase == "Ended" then
		if raid.RunId then
			for _, p in raid.Players do
				if p.Parent == Players and p:GetAttribute("InRaid") == raid.RunId then
					p:SetAttribute("InRaid", nil)
				end
			end
			endEncounter(raid)
			raids[raid.RunId] = nil
		end
		return
	end
	raid.Opts = run.Online
	for _, p in raid.Players do
		if p.Parent == Players then
			local inside = p:GetAttribute("TrialRunId") == raid.RunId
			local want = if inside then raid.RunId else nil
			if p:GetAttribute("InRaid") ~= want then
				p:SetAttribute("InRaid", want)
			end
		end
	end
	if run.Dungeon and not raid.Decorated then
		decorate(raid, run)
	end
	local e = raid.Encounter
	if not e then
		return
	end
	if e.Kind == "Trash" then
		tickTrash(raid, e)
	elseif e.Kind == "Achlys" then
		tickAchlys(raid, e, run)
	elseif e.Kind == "Erebus" then
		tickErebus(raid, e, run, dt)
	end
	if raid.Encounter == e then
		e.BroadcastClock = (e.BroadcastClock or 0) + dt
		if e.Dirty or e.BroadcastClock >= 2 then
			e.Dirty = false
			e.BroadcastClock = 0
			broadcast(raid)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Resurrection (the Oracle's Resurrect raises a fallen raid / dungeon member)
----------------------------------------------------------------------------------------------------

local function resurrectHook(caster: Model, center: Vector3, range: number, fraction: number): Model?
	local player = Players:GetPlayerFromCharacter(caster)
	local runId = player and player:GetAttribute("TrialRunId")
	if typeof(runId) ~= "number" then
		return nil
	end
	local trials = getTrials()
	local ok, run = call(trials, "GetRun", runId)
	if not ok or type(run) ~= "table" or not run.Online then
		return nil
	end
	local best, bestDistance = nil, math.huge
	for _, member in run.Members do
		if member.Downed and not member.Left and not member.PendingRevive and member.DownedPosition and member.Model then
			local distance = flat(member.DownedPosition - center).Magnitude
			if distance <= range and distance < bestDistance then
				best, bestDistance = member, distance
			end
		end
	end
	if not best then
		return nil
	end
	local model = best.Model
	local okRevive, raised = call(trials, "ReviveOnline", runId, model, fraction, best.DownedPosition)
	if okRevive and raised == true then
		local raid = raids[runId]
		if raid then
			fx(raid, { Kind = "Banner", Text = `{best.Name} is resurrected`, Color = Color3.fromRGB(120, 230, 140), Small = true })
		end
		return model
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Melinoë's vendor
----------------------------------------------------------------------------------------------------

local function nearVendor(player: Player): boolean
	if OnlineNet.IsStudio then
		return true
	end
	local character = player.Character
	local root = rootOf(character)
	if not root then
		return false
	end
	local world = workspace:FindFirstChild("World")
	for _, d in (if world then world:GetDescendants() else {}) do
		if d:IsA("Model") and d:GetAttribute("NpcId") == "UmbralVendor" then
			local npcRoot = d.PrimaryPart or d:FindFirstChildWhichIsA("BasePart")
			if npcRoot and flat(npcRoot.Position - root.Position).Magnitude <= VENDOR_RANGE then
				return true
			end
		end
	end
	return false
end

local function sendVendor(player: Player)
	local summary = RaidService.Summary(player)
	local hero = heroOf(player)
	local classId = hero and Classes.Of(hero)
	local set = ItemSets.RaidSet(classId)
	OnlineNet.Fire(player, "RaidVendor", {
		Shards = summary and summary.Shards or 0,
		Week = summary and summary.Week,
		Lockout = summary and summary.Lockout,
		ResetAt = summary and summary.ResetAt,
		Clears = summary and summary.Clears or 0,
		Stock = Raids.Vendor,
		ClassId = classId,
		SetName = set and set.Name,
		SetPieces = set and set.Pieces,
	})
end

local function buy(player: Player, itemId: any)
	local entry = Raids.VendorItem(itemId)
	local data = EndgameData.Raid(player)
	if not entry or not data then
		return
	end
	if not nearVendor(player) then
		OnlineNet.Toast(player, "Melinoë is too far away.", "Warn")
		return
	end
	if data.Shards < entry.Cost then
		OnlineNet.Toast(player, `You need {entry.Cost} Umbral Shards.`, "Warn")
		return
	end
	local level = levelOf(player)
	if entry.Kind == "Title" then
		local okHas, has = call(getAchievements(), "Has", player, entry.Achievement)
		if okHas and has == true then
			OnlineNet.Toast(player, "You already own that title.", "Warn")
			return
		end
		data.Shards -= entry.Cost
		call(getAchievements(), "Progress", player, "RaidVendorTitle", 1)
		call(getAchievements(), "Unlock", player, entry.Achievement)
	else
		local okFree, free = call(getInventory(), "FreeBagSlots", player)
		if not okFree or (tonumber(free) or 0) < 1 then
			OnlineNet.Toast(player, "Your bag is full.", "Warn")
			return
		end
		local item = if entry.Kind == "SetPiece" then setPieceFor(player, level, entry.Slot) else legendaryFor(player, level)
		if not item then
			OnlineNet.Toast(player, "Melinoë has nothing of that kind for you.", "Warn")
			return
		end
		item.Bound = true -- bought with Umbral Shards: soulbound (Shared/Online/Exchange.IsBound)
		local okGive, given = call(getInventory(), "Give", player, item)
		if not (okGive and given == true) then
			OnlineNet.Toast(player, "Your bag is full.", "Warn")
			return
		end
		data.Shards -= entry.Cost
		OnlineNet.Fire(player, "LootDrop", { Kind = "Item", Item = item })
	end
	EndgameData.Dirty(player, true)
	OnlineNet.Toast(player, `Bought {entry.Name} for {entry.Cost} Umbral Shards.`, "Loot")
	sendVendor(player)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function RaidService.Start()
	if started then
		return
	end
	started = true

	table.insert(CombatService.DamageFilters, damageFilter)

	task.defer(function()
		local mobs = getMobs()
		if mobs and type(mobs.Died) == "table" and type(mobs.Died.Connect) == "function" then
			mobs.Died:Connect(function(...)
				local ok, err = pcall(onMobDied, ...)
				if not ok then
					warnOnce("died" .. tostring(err), `kill handling failed: {err}`)
				end
			end)
		end
		local abilities = getClassAbilities()
		if abilities and type(abilities.ResurrectHooks) == "table" then
			table.insert(abilities.ResurrectHooks, resurrectHook)
		end
	end)

	OnlineNet.On("RaidInfo", function(player: Player)
		sendVendor(player)
	end)
	OnlineNet.On("RaidVendorBuy", function(player: Player, itemId: any)
		if OnlineNet.IsString(itemId, 40) then
			buy(player, itemId)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		for _, raid in raids do
			local index = table.find(raid.Players, player)
			if index then
				table.remove(raid.Players, index)
			end
		end
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < STEP then
			return
		end
		local step = acc
		acc = 0
		for _, raid in raids do
			local ok, err = pcall(tickRaid, raid, step)
			if not ok then
				warnOnce("tick" .. tostring(err), `raid tick failed: {err}`)
			end
		end
	end)

	local training = getTraining()
	if training and type(training.RegisterDebugCommand) == "function" then
		local function findPlayer(name: any): Player?
			if type(name) == "string" and name ~= "" then
				local p = Players:FindFirstChild(name)
				return if p and p:IsA("Player") then p else nil
			end
			return Players:GetPlayers()[1]
		end
		local function anyRaid(): Raid?
			for _, raid in raids do
				return raid
			end
			return nil
		end
		-- RaidStart(playerName?): the raid now, the player plus a full set of companions (no queue, no level check)
		training.RegisterDebugCommand("RaidStart", function(name: any)
			local target = findPlayer(name)
			if not target then
				return "no player"
			end
			local finder = getFinder()
			local hero = heroOf(target)
			local role = Raids.PrimaryRole(hero and Classes.Of(hero))
			local activity = Raids.Activity("Erebus")
			local need = table.clone(activity.Roles)
			need[role] -= 1
			local bots = {}
			local used = {}
			for _, r in Raids.Roles do
				for _ = 1, math.min(need[r], 2) do
					for _, championId in Raids.Companions[r] do
						if not used[championId] then
							used[championId] = true
							table.insert(bots, { ChampionId = championId, Name = `{championId} ({Raids.RoleInfo[r].Name})`, Role = r })
							break
						end
					end
				end
			end
			local level = levelOf(target)
			local hook = if finder and type(finder.CompanionHook) == "function" then finder.CompanionHook(level, nil) else nil
			local root = rootOf(target.Character)
			local ok, reason, runId = RaidService.Launch({ target }, {
				Roles = { [target] = role },
				AllyBots = bots,
				Bot = hook,
				Level = level,
				Returns = if root then { [target] = { ZoneId = target:GetAttribute("OnlineZone"), Position = root.Position, Facing = root.CFrame.LookVector } } else nil,
			})
			return if ok then `raid {runId} started ({#bots} companions, level {level})` else `refused: {reason}`
		end)
		-- RaidSkip(): win the current fight now (no fight: walk on to the next hall)
		training.RegisterDebugCommand("RaidSkip", function()
			local raid = anyRaid()
			if not raid then
				return "no raid"
			end
			local e = raid.Encounter
			if not e then
				return "no fight in progress (walk into the next hall)"
			end
			if e.Kind == "Trash" then
				for _, add in e.Adds do
					if alive(add) then
						CombatService.Kill(add, nil)
					end
				end
				e.Wave = e.Waves
				return "trash skipped"
			end
			local at = e.Center
			local key = if e.Kind == "Achlys" then "achlys" else "erebus"
			for _, boss in table.clone(e.Bosses) do
				if alive(boss) then
					local r = rootOf(boss)
					at = if r then Vector3.new(r.Position.X, e.Center.Y, r.Position.Z) else at
					call(getMobs(), "Despawn", boss)
				end
			end
			victory(raid, key, at)
			return `{key} defeated`
		end)
		-- RaidPhase(n): Erebus straight to phase n (2: the dark, 3: the split)
		training.RegisterDebugCommand("RaidPhase", function(n: any)
			local raid = anyRaid()
			local e = raid and raid.Encounter
			if not raid or not e or e.Kind ~= "Erebus" then
				return "not fighting Erebus"
			end
			local phase = tonumber(n) or (e.Phase + 1)
			local boss = e.Bosses[1]
			if phase >= 2 and e.Phase < 2 and boss then
				boss:SetAttribute("Health", maxHealthOf(boss) * (T.Phase2At - 0.01))
				enterPhase2(raid, e)
			end
			if phase >= 3 and e.Phase < 3 and boss then
				boss:SetAttribute("Health", maxHealthOf(boss) * (T.Phase3At - 0.01))
				enterPhase3(raid, e)
			end
			broadcast(raid)
			return `Erebus phase {e.Phase}`
		end)
		training.RegisterDebugCommand("RaidResetLockout", function(name: any)
			local target = findPlayer(name)
			local data = target and EndgameData.Raid(target)
			if not data then
				return "no player"
			end
			data.Lockout = {}
			return "lockout cleared"
		end)
		training.RegisterDebugCommand("RaidShards", function(n: any, name: any)
			local target = findPlayer(name)
			if not target then
				return "no player"
			end
			addShards(target, tonumber(n) or 100)
			return `{(EndgameData.Raid(target) or {}).Shards} shards`
		end)
		training.RegisterDebugCommand("RaidWipe", function()
			local raid = anyRaid()
			local run = raid and runOf(raid)
			if not raid or not run then
				return "no raid"
			end
			for _, member in run.Members do
				if member.Model and alive(member.Model) then
					CombatService.Kill(member.Model, nil)
				end
			end
			return "everyone down"
		end)
		training.RegisterDebugCommand("RaidStatus", function()
			local raid = anyRaid()
			if not raid then
				return "no raid"
			end
			local e = raid.Encounter
			local lines = { `run {raid.RunId} level {raid.Level} weight {raid.Weight} wipes {raid.Wipes}` }
			if e then
				local living = 0
				for _, add in e.Adds do
					if alive(add) then
						living += 1
					end
				end
				local timers = {}
				for id in e.Timers or {} do
					table.insert(timers, id)
				end
				table.insert(lines, `{e.Kind} phase {e.Phase} wave {e.Wave or "-"} adds {living} timers {table.concat(timers, ",")}`)
				for _, boss in e.Bosses do
					table.insert(lines, `  {boss.Name} {math.floor(fractionOf(boss) * 100)}%`)
				end
			end
			return table.concat(lines, "\n")
		end)
	end
end

return RaidService
