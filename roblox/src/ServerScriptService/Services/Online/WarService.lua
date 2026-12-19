-- Pantheon Online: the Faction War's warzone, the Sundered Fields (roblox/ONLINE.md "The Sundered Fields", project 5).
-- Data: Shared/Online/Factions (War tuning, Shrines) and Shared/Online/Zones/Sundered (the zone; WarCamps). The hero
-- side (banners, War Marks, PvP rank, the quartermaster, the weekly result) is FactionService.
--
-- Fighters: every pledged hero in the zone and the war's AI soldiers (BotService bots on team "World" with model
-- attributes WarFaction / WarName, tag "WarSoldier"). Heroes and soldiers of the two banners are enemies here only
-- (a CombatService.HostilityOverride); everywhere else they share team "World" like before.
--   * PvP (any blow between the banners): x Factions.War.PvpDamage, and every blow involving a fighter is
--     level-normalized: x Power(target level) / Power(attacker level), soldiers and the Titan counting as NormalLevel,
--     so every hero fights as a level-40 champion. Crowd control between the banners: x CcScale, with diminishing
--     returns per target and status (DrSteps within DrWindow s; CombatService.StatusDurationFilters). No healing across
--     the banners.
--   * Camps (zone WarCamps): no harm comes to a fighter in their own camp; an enemy inside is burned by its wardens
--     (CampWardenDamage of max health per second). Graveyards: a fallen hero rises at their camp's waypoint after
--     RespawnDelay s (WorldService.RespawnHooks; the Shrine of Night shortens it). Waypoint travel to the enemy camp is
--     refused (WorldService.WaypointGates); the Waygates arrive at your own camp (FactionService's PortalService gate).
--   * Shrines (Factions.Shrines): fighters standing in the ring (ShrineRadius) turn it: progress -1 (Pact) .. 1 (Concord),
--     one capturer takes CaptureTime s from neutral, each more adds CaptureExtra (to CaptureMax x); both banners in the
--     ring: contested (paused). An owned shrine must be neutralized (back through 0) before it can be taken. Owned
--     shrines tick Score.Shrine every ScoreTick s (the Riven Altar double), raise a guard soldier and bless their
--     banner in the zone (Blessing: Damage / Guard / Mending / Spoils / Swift).
--   * The Titan (TitanMob, "Talos Unchained") wakes at the Titan's Grave every TitanInterval s; the banner that deals it
--     the most damage wins Score.Titan and its heroes who fought TitanWin Marks (the others TitanTook).
--   * Kills: Score.Kill (hero) / BotKill (soldier), Marks / Honour to the killer, Assist to every hero of the killer's
--     banner who hurt the victim in the last AssistWindow s (a hero killed again within RepeatVictim s pays a quarter).
--     A streak of BountyAt+ puts a bounty on the killer (Bounty.Base + PerKill per kill past it, up to Max), paid to
--     whoever ends it. Soldiers keep streaks too (claim one in Studio alone).
--   * AI soldiers: BotsPerSide per banner while anyone is in the zone (each hero of a banner takes one soldier's place,
--     at least one stays), marching on shrines (routed over the Rift's three crossings), plus one guard per owned shrine.
--
-- The weekly war: Score adds up per UTC week (WeeklyChallenge.WeekIndex); WarStore sums every server's score. When the
-- week turns, the higher total wins (FactionService.SetWeekResult: +XP / +gold for the winners the next week).
--
-- Network (OnlineNet, to heroes in the zone): "WarState" (0.5 s) { Week, WeekEndsAt, Score = { Concord, Pact } (this
-- server), Global = { Concord, Pact } (every server), Shrines = { { Id, Owner?, Progress, Contested, Concord, Pact } },
-- Titan = { Alive, At?, Health? , Position? }, Me = { Key, Streak, Bounty, Kills, Deaths, Assists }, Blessings = { Kind
-- = true } }; "WarBoard" (2 s, and on "WarBoard" request) { Rows = { { Key, Name, Faction, Bot, Level, Kills, Deaths,
-- Assists, Captures, Streak, Bounty, Marks, Me } } }; "WarFeed" { Kind = "Kill" | "Capture" | "Neutral" | "Bounty" |
-- "Titan" | "Streak", ... }; "WarRespawn" { At, Camp }; "WarGain" { Marks, Honor, Text }.
-- API: WarService.WeekView() -> { Week, EndsAt, Concord, Pact, Server = { Concord, Pact }, Store }, WarService.Active().
-- Debug (Studio): WarSpawnBots(n), WarCapture(shrine, faction), WarScore(faction, n), WarWeekEnd(), WarTitan(),
-- WarState(), WarKill(n, name?) (0: the hero falls), WarProbe(name?).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Factions = require(ReplicatedStorage.Shared.Online.Factions)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local WeeklyChallenge = require(ReplicatedStorage.Shared.Online.WeeklyChallenge)
local ZoneIndex = require(ReplicatedStorage.Shared.Online.Zones.Index)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local OnlineNet = require(script.Parent.OnlineNet)
local WarStore = require(script.Parent.WarStore)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local getWorld = OnlineNet.Lazy("Online/WorldService")
local getFaction = OnlineNet.Lazy("Online/FactionService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getBots = OnlineNet.Lazy("BotService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getTraining = OnlineNet.Lazy("TrainingService")

local WarService = {}

local W = Factions.War
local ZONE_ID = Factions.ZoneId
local STEP = 0.2
local STATE_EVERY = 0.5
local BOARD_EVERY = 2
local SOLDIER_TAG = "WarSoldier"
local NEUTRAL = Color3.fromRGB(226, 220, 204)
local FACTION_IDS = Factions.Ids
local CROSSINGS = { Vector3.new(0, 0, -238), Vector3.new(0, 0, 0), Vector3.new(0, 0, 231) } -- the Rift's (zone-local)
local RIFT_HALF = 30 -- |x| inside which a bot is "on the Rift" (a crossing)

type Fighter = {
	Key: string,
	Name: string,
	Faction: string,
	Bot: boolean,
	Player: Player?,
	Model: Model?,
	Level: number,
	Kills: number,
	Deaths: number,
	Assists: number,
	Captures: number,
	Streak: number,
	Bounty: number,
	Marks: number,
	InZone: boolean,
	Guard: string?, -- a soldier raised to guard this shrine
	Target: string?, -- the soldier's shrine objective
	Champion: string?,
}

type Shrine = {
	Def: any,
	Id: string,
	Position: Vector3, -- world
	Owner: string?,
	Progress: number, -- -1 (Pact) .. 1 (Concord)
	Contested: boolean,
	Counts: { [string]: number },
	Parts: { [string]: any },
	GuardKey: string?,
}

local zone: any = nil
local shrines: { Shrine } = {}
local shrineById: { [string]: Shrine } = {}
local fighters: { [string]: Fighter } = {}
local modelFighter: { [Model]: Fighter } = {}
local hits: { [string]: { [string]: number } } = {} -- victim key -> attacker key -> os.clock()
local lastVictim: { [string]: { [string]: number } } = {} -- killer key -> victim key -> os.clock()
local dr: { [Model]: { [string]: { Count: number, At: number } } } = {}
local botSerial = 0
local extraBots = 0
local respawnQueue: { { Faction: string, At: number } } = {}
local wardenWarned: { [Player]: number } = {}
local kicked: { [Player]: number } = {}

local score = { Concord = 0, Pact = 0 } -- this server, this week
local unflushed = { Concord = 0, Pact = 0 }
local stored = { Concord = 0, Pact = 0 } -- WarStore's totals at the last flush (every server)
local weekOffset = 0 -- debug: WarWeekEnd moves the war on a week
local currentWeek = 0
local flushing = false
local lastFlush = 0

local titan = {
	Model = nil :: Model?,
	At = 0, -- os.clock() when it next wakes
	Damage = { Concord = 0, Pact = 0 },
	Heroes = {} :: { [Player]: string },
}

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn("[WarService] " .. message)
	end
end

local function call(module: any, name: string, ...): (boolean, any, any)
	if type(module) ~= "table" or type(module[name]) ~= "function" then
		return false, nil, nil
	end
	local results = table.pack(pcall(module[name], ...))
	if not results[1] then
		warnOnce("call:" .. name .. tostring(results[2]), `{name} failed: {results[2]}`)
	end
	return results[1], results[2], results[3]
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function rootOf(model: Model?): BasePart?
	if not model then
		return nil
	end
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

local function positionOf(model: Model?): Vector3?
	local root = rootOf(model)
	return if root then root.Position else nil
end

local function ownerOf(model: Model): Model
	local owner = model:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return owner.Value :: Model
	end
	return model
end

local function heroName(player: Player): string
	local name = player:GetAttribute("OnlineHero")
	return if type(name) == "string" and name ~= "" then name else player.DisplayName
end

local function toLocal(position: Vector3): Vector3
	return if zone then position - zone.Origin else position
end

local function toWorld(localPosition: Vector3): Vector3
	if not zone then
		return localPosition
	end
	return Vector3.new(zone.Origin.X + localPosition.X, zone.FloorY, zone.Origin.Z + localPosition.Z)
end

local function weekIndex(): number
	return WeeklyChallenge.WeekIndex() + weekOffset
end

----------------------------------------------------------------------------------------------------
-- Fighters
----------------------------------------------------------------------------------------------------

-- The fighter behind `model` (its summon owner's), if it is fighting in the warzone.
local function fighterOf(model: Model?): Fighter?
	if not model or zone == nil then
		return nil
	end
	local owner = ownerOf(model)
	local f = modelFighter[owner]
	if f and f.InZone and f.Model == owner then
		return f
	end
	return nil
end

local function campOf(position: Vector3): string?
	if not zone then
		return nil
	end
	local camps = zone.Data and zone.Data.WarCamps
	for _, camp in camps or {} do
		local center = toWorld(camp.Center)
		if flat(position - center).Magnitude <= camp.Radius then
			return camp.Faction
		end
	end
	return nil
end

local function inOwnCamp(f: Fighter): boolean
	local p = positionOf(f.Model)
	return p ~= nil and campOf(p) == f.Faction
end

local function blessed(faction: string?, kind: string): number
	if not faction then
		return 0
	end
	local total = 0
	for _, s in shrines do
		if s.Owner == faction and s.Def.Blessing.Kind == kind then
			total += s.Def.Blessing.Value
		end
	end
	return total
end

local function fighterPlayers(faction: string?): { Fighter }
	local out = {}
	for _, f in fighters do
		if f.InZone and not f.Bot and (faction == nil or f.Faction == faction) then
			table.insert(out, f)
		end
	end
	return out
end

local function fireZone(kind: string, data: any)
	for _, f in fighterPlayers(nil) do
		if f.Player and f.Player.Parent then
			OnlineNet.Fire(f.Player, kind, data)
		end
	end
end

local function playerOf(f: Fighter): Player?
	return if not f.Bot and f.Player and f.Player.Parent then f.Player else nil
end

-- Marks (x Spoils blessing) and Honour to a hero fighter; the HUD's popup.
local function reward(f: Fighter, marks: number, honor: number, text: string?)
	local player = playerOf(f)
	if not player then
		f.Marks += marks
		return
	end
	local m = math.floor(marks * (1 + blessed(f.Faction, "Spoils")) + 0.5)
	local fs = getFaction()
	local _, added = call(fs, "AddMarks", player, m, "War")
	call(fs, "AddHonor", player, honor)
	call(fs, "AddStat", player, "PlayedWeek", currentWeek)
	f.Marks += tonumber(added) or m
	OnlineNet.Fire(player, "WarGain", { Marks = m, Honor = honor, Text = text })
end

local function addScore(faction: string, amount: number)
	if not Factions.IsValid(faction) or amount == 0 then
		return
	end
	score[faction] = math.max(score[faction] + amount, 0)
	unflushed[faction] += amount
end

----------------------------------------------------------------------------------------------------
-- Hooks: hostility, damage, healing, crowd control, respawn, gates
----------------------------------------------------------------------------------------------------

local function hostility(source: Model, target: Model): boolean
	local a, b = fighterOf(source), fighterOf(target)
	return a ~= nil and b ~= nil and a.Faction ~= b.Faction
end

local function levelOfModel(model: Model?): number?
	local f = model and fighterOf(model)
	if f then
		return f.Level
	end
	if model and zone and model:GetAttribute("WarTitan") == true then
		return W.NormalLevel
	end
	return nil
end

local function damageFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	if amount <= 0 or zone == nil or next(modelFighter) == nil then
		return amount
	end
	local tf = fighterOf(target)
	local sf = if source then fighterOf(source) else nil
	if not tf and not sf then
		if target:GetAttribute("WarTitan") ~= true then
			return amount
		end
	end
	if tf and inOwnCamp(tf) then
		return 0 -- a sanctuary for its own banner
	end
	-- level normalization: every fighter (and the Titan) counts as its level; heroes as their own, scaled to 40
	local lt, ls = levelOfModel(target), if source then levelOfModel(source) else nil
	if lt and ls then
		amount *= Leveling.Power(lt) / Leveling.Power(ls)
	end
	if tf and sf and tf.Faction ~= sf.Faction then
		amount *= W.PvpDamage
	end
	if sf then
		amount *= 1 + blessed(sf.Faction, "Damage")
	end
	if tf then
		amount *= 1 - blessed(tf.Faction, "Guard")
	end
	return amount
end

local function healFilter(source: Model?, target: Model, amount: number, _kind: string?, _nested: boolean): number
	if amount <= 0 or zone == nil or next(modelFighter) == nil then
		return amount
	end
	local tf = fighterOf(target)
	if not tf then
		return amount
	end
	local sf = if source then fighterOf(source) else nil
	if sf and sf.Faction ~= tf.Faction then
		return 0
	end
	return amount * (1 + blessed(tf.Faction, "Mending"))
end

local function statusFilter(source: Model?, target: Model, status: string, duration: number): number
	if zone == nil or not CombatTypes.CrowdControl[status] or source == nil then
		return duration
	end
	local tf, sf = fighterOf(target), fighterOf(source)
	if not tf or not sf or tf.Faction == sf.Faction then
		return duration
	end
	if inOwnCamp(tf) then
		return 0
	end
	local now = os.clock()
	local byStatus = dr[target]
	if not byStatus then
		byStatus = {}
		dr[target] = byStatus
	end
	local entry = byStatus[status]
	if not entry or now - entry.At > W.DrWindow then
		entry = { Count = 0, At = now }
		byStatus[status] = entry
	end
	entry.Count += 1
	entry.At = now
	local step = W.DrSteps[math.min(entry.Count, #W.DrSteps)]
	return duration * W.CcScale * step
end

local function respawnHook(player: Player, zoneId: string): any
	if zoneId ~= ZONE_ID then
		return nil
	end
	local faction = player:GetAttribute("Faction")
	local def = Factions.Get(faction)
	if not def then
		return nil
	end
	local delay = math.max(W.RespawnDelay - blessed(faction, "Swift"), 3)
	local camp = if faction == "Concord" then "the Gilded Bastion" else "the Ashen Redoubt"
	OnlineNet.Fire(player, "WarRespawn", { At = serverNow() + delay, Camp = camp })
	return { Waypoint = def.Waypoint, Delay = delay, Text = `You have fallen. You rise at {camp} in {math.ceil(delay)} s.` }
end

local function waypointGate(player: Player, zoneId: string, waypointId: string): string?
	if zoneId ~= ZONE_ID then
		return nil
	end
	local faction = player:GetAttribute("Faction")
	for _, def in Factions.Defs do
		if def.Waypoint == waypointId and def.Id ~= faction then
			return "That is the enemy's camp."
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Shrines (the server builds them into the zone)
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }, parent: Instance): BasePart
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, value in props do
		(p :: any)[k] = value
	end
	p.Parent = parent
	return p
end

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local function colorOf(owner: string?): Color3
	return if owner then Factions.Color(owner) else NEUTRAL
end

local function paintShrine(s: Shrine)
	local color = colorOf(s.Owner)
	for _, p in s.Parts.Glow do
		p.Color = color
	end
	if s.Parts.Light then
		s.Parts.Light.Color = color
		s.Parts.Light.Brightness = if s.Owner then 1.5 else 0.8
	end
	if s.Parts.Pillar then
		s.Parts.Pillar.Transparency = if s.Owner then 0.78 else 1
		s.Parts.Pillar.Color = color
	end
	if s.Parts.Banner then
		s.Parts.Banner.Color = if s.Owner then color:Lerp(Color3.new(0, 0, 0), 0.25) else Color3.fromRGB(120, 112, 100)
	end
	if s.Parts.Model then
		s.Parts.Model:SetAttribute("Owner", s.Owner)
	end
end

local function buildShrine(s: Shrine, parent: Instance)
	local model = Instance.new("Model")
	model.Name = "Shrine_" .. s.Id
	model:SetAttribute("ShrineId", s.Id)
	model:SetAttribute("ShrineName", s.Def.Name)
	local base = CFrame.new(s.Position.X, zone.FloorY, s.Position.Z)
	local west = s.Position.X < zone.Origin.X - 10 or s.Id == "Riven"
	local stone = if west then Color3.fromRGB(232, 222, 200) else Color3.fromRGB(70, 60, 82)
	local dark = if west then Color3.fromRGB(176, 160, 132) else Color3.fromRGB(44, 36, 54)
	local material = if west then Enum.Material.Marble else Enum.Material.Slate
	local glow = {}
	s.Parts = { Glow = glow, Model = model }
	-- the dais and its inlaid capture ring
	part({ Name = "Dais", Shape = Enum.PartType.Cylinder, Size = Vector3.new(1, 30, 30), CFrame = base * CFrame.new(0, -0.3, 0) * UPRIGHT, Material = material, Color = dark }, model)
	part({ Name = "DaisTop", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.2, 26, 26), CFrame = base * CFrame.new(0, 0.25, 0) * UPRIGHT, Material = material, Color = stone }, model)
	table.insert(glow, part({ Name = "Inlay", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.22, 21, 21), CFrame = base * CFrame.new(0, 0.26, 0) * UPRIGHT, Material = Enum.Material.Neon, Color = NEUTRAL }, model))
	part({ Name = "InlayInner", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.24, 19.6, 19.6), CFrame = base * CFrame.new(0, 0.27, 0) * UPRIGHT, Material = material, Color = stone }, model)
	-- the ring's edge: sixteen rune-stones at ShrineRadius
	-- (polish step 4: the stones are jittered in angle, height, size and lean, seeded by the shrine, so the ring reads
	-- as old standing stones rather than a perfect fence; they stay on ShrineRadius, which is the capture edge)
	local jitter = Random.new(math.floor(s.Position.X * 3 + s.Position.Z * 7) % 100000)
	for i = 0, 15 do
		local a = i * math.pi / 8 + jitter:NextNumber(-0.07, 0.07)
		local h = jitter:NextNumber(1.6, 3.2)
		local w = jitter:NextNumber(1.1, 1.7)
		local at = base * CFrame.new(math.cos(a) * W.ShrineRadius, 0, math.sin(a) * W.ShrineRadius)
		local lean = CFrame.Angles(math.rad(jitter:NextNumber(-7, 7)), 0, math.rad(jitter:NextNumber(-7, 7)))
		part({ Name = "RingStone", Size = Vector3.new(w, h, w * jitter:NextNumber(0.8, 1.1)), CFrame = at * CFrame.Angles(0, -a + jitter:NextNumber(-0.4, 0.4), 0) * lean * CFrame.new(0, h / 2 - 0.1, 0), Material = material, Color = dark }, model)
		table.insert(glow, part({ Name = "RingRune", Size = Vector3.new(0.9, 0.5, 0.9) * (w / 1.4), CFrame = at * CFrame.new(0, h + 0.15, 0) * CFrame.Angles(0, -a + math.rad(45), 0), Material = Enum.Material.Neon, Color = NEUTRAL }, model))
	end
	-- the altar: a pedestal, a gilt band, and the hovering crystal of the shrine's god
	part({ Name = "Pedestal", Shape = Enum.PartType.Cylinder, Size = Vector3.new(5, 5, 5), CFrame = base * CFrame.new(0, 2.5, 0) * UPRIGHT, Material = material, Color = stone }, model)
	part({ Name = "PedestalBand", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 5.4, 5.4), CFrame = base * CFrame.new(0, 4.6, 0) * UPRIGHT, Material = Enum.Material.Foil, Color = Color3.fromRGB(214, 172, 80) }, model)
	local crystal = part({ Name = "Crystal", Size = Vector3.new(2.6, 2.6, 2.6), CFrame = base * CFrame.new(0, 9, 0) * CFrame.Angles(math.rad(45), 0, math.rad(45)), Material = Enum.Material.Neon, Color = NEUTRAL }, model)
	table.insert(glow, crystal)
	local light = Instance.new("PointLight")
	light.Range = 26
	light.Brightness = 1.2
	light.Shadows = false
	light.Color = NEUTRAL
	light.Parent = crystal
	s.Parts.Light = light
	-- the banner pole beside it (its cloth takes the owner's colour) and a pillar of light while owned
	part({ Name = "BannerPole", Size = Vector3.new(0.5, 14, 0.5), CFrame = base * CFrame.new(6, 7, -6), Material = Enum.Material.Metal, Color = Color3.fromRGB(150, 120, 70) }, model)
	part({ Name = "BannerBar", Size = Vector3.new(4, 0.3, 0.3), CFrame = base * CFrame.new(6, 13.6, -6) * CFrame.Angles(0, math.rad(45), 0), Material = Enum.Material.Metal, Color = Color3.fromRGB(214, 172, 80) }, model)
	s.Parts.Banner = part({ Name = "BannerCloth", Size = Vector3.new(3.4, 7, 0.15), CFrame = base * CFrame.new(6, 9.8, -6) * CFrame.Angles(0, math.rad(45), 0), Material = Enum.Material.Fabric, Color = Color3.fromRGB(120, 112, 100) }, model)
	s.Parts.Pillar = part({ Name = "Pillar", Shape = Enum.PartType.Cylinder, Size = Vector3.new(160, 1.8, 1.8), CFrame = base * CFrame.new(0, 89, 0) * UPRIGHT, Material = Enum.Material.Neon, Color = NEUTRAL, Transparency = 1 }, model)
	model.Parent = parent
	paintShrine(s)
end

local function buildShrines()
	local folder = Instance.new("Folder")
	folder.Name = "WarShrines"
	shrines = {}
	shrineById = {}
	for _, def in Factions.Shrines do
		local s: Shrine = {
			Def = def,
			Id = def.Id,
			Position = toWorld(def.Position),
			Owner = nil,
			Progress = 0,
			Contested = false,
			Counts = { Concord = 0, Pact = 0 },
			Parts = {},
			GuardKey = nil,
		}
		buildShrine(s, folder)
		table.insert(shrines, s)
		shrineById[s.Id] = s
	end
	folder.Parent = zone.Folder or workspace
end

----------------------------------------------------------------------------------------------------
-- Soldiers (AI bots)
----------------------------------------------------------------------------------------------------

local function laneChampion(faction: string, index: number): string
	local def = Factions.Get(faction)
	local list = def.Champions
	return list[((index - 1) % #list) + 1]
end

local function crossingFor(from: Vector3, to: Vector3): Vector3?
	-- local positions; a route over the Rift when the two are on opposite banks
	if math.abs(from.X) < RIFT_HALF or math.abs(to.X) < RIFT_HALF or (from.X > 0) == (to.X > 0) then
		return nil
	end
	local best, bestCost = nil, math.huge
	for _, c in CROSSINGS do
		local cost = flat(c - from).Magnitude + flat(to - c).Magnitude
		if cost < bestCost then
			best, bestCost = c, cost
		end
	end
	return best
end

-- Where a soldier heads: the shrine it was given (routed over a crossing), with the sight it fights at.
local function steerSoldier(f: Fighter)
	local model = f.Model
	local p = positionOf(model)
	if not model or not p then
		return
	end
	local targetShrine = (f.Guard and shrineById[f.Guard]) or (f.Target and shrineById[f.Target])
	if not targetShrine then
		return
	end
	local here = toLocal(p)
	local goalLocal = toLocal(targetShrine.Position)
	local hop = crossingFor(here, goalLocal)
	local goal = toWorld(if hop then hop else goalLocal)
	call(getBots(), "SetObjective", model, {
		Goal = goal,
		Hold = if hop then 6 else (if f.Guard then 9 else 12),
		Sight = if f.Guard then 40 else 55,
		Ignore = function(other: Model): boolean
			local of = fighterOf(other)
			return of ~= nil and inOwnCamp(of)
		end,
	})
end

-- Picks a shrine for a soldier: the nearest one its banner doesn't hold, else a random one to defend.
local function chooseTarget(f: Fighter)
	local p = positionOf(f.Model)
	if not p then
		return
	end
	local best, bestDistance = nil, math.huge
	for _, s in shrines do
		if s.Owner ~= f.Faction then
			local d = flat(s.Position - p).Magnitude + math.random() * 120
			if d < bestDistance then
				best, bestDistance = s, d
			end
		end
	end
	if not best and #shrines > 0 then
		best = shrines[math.random(1, #shrines)]
	end
	f.Target = if best then best.Id else nil
end

local function spawnSoldier(faction: string, guardOf: string?): Fighter?
	local bots = getBots()
	if not bots or not zone then
		return nil
	end
	local def = Factions.Get(faction)
	botSerial += 1
	local campLocal = def.Camp
	local toward = if faction == "Concord" then 1 else -1
	local spawnLocal = campLocal + Vector3.new(toward * math.random(20, 40), 0, math.random(-30, 30))
	local guardShrine = guardOf and shrineById[guardOf]
	local at = if guardShrine then guardShrine.Position + Vector3.new(math.random(-6, 6), 0, math.random(-6, 6)) else toWorld(spawnLocal)
	local position = Vector3.new(at.X, zone.FloorY + 3, at.Z)
	local facing = Vector3.new(toward, 0, 0)
	local champion = laneChampion(faction, botSerial)
	local name = if guardOf then def.Guard else def.Soldier
	local ok, model = call(bots, "Spawn", name, "World", champion, "Normal", position, facing)
	if not ok or typeof(model) ~= "Instance" or not model:IsA("Model") then
		warnOnce("spawn", "a soldier failed to spawn")
		return nil
	end
	call(bots, "SetRegion", model, zone.Region)
	local power = Leveling.Power(W.NormalLevel)
	model:SetAttribute("CompanionPower", power) -- FinderService scales its damage and heals like a companion's
	local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 0
	if maxHealth > 0 then
		local newMax = math.max(math.round(maxHealth * power * (if guardOf then 1.6 else 1.25)), 1)
		model:SetAttribute("BaseMaxHealth", newMax)
		model:SetAttribute("MaxHealth", newMax)
		model:SetAttribute("Health", newMax)
	end
	model:SetAttribute("WarFaction", faction)
	model:SetAttribute("WarName", name)
	model:SetAttribute("WarGuard", guardOf)
	model:SetAttribute("ZoneId", ZONE_ID)
	CollectionService:AddTag(model, SOLDIER_TAG)
	local f: Fighter = {
		Key = "b" .. botSerial,
		Name = name,
		Faction = faction,
		Bot = true,
		Player = nil,
		Model = model,
		Level = W.NormalLevel,
		Kills = 0,
		Deaths = 0,
		Assists = 0,
		Captures = 0,
		Streak = 0,
		Bounty = 0,
		Marks = 0,
		InZone = true,
		Guard = guardOf,
		Target = guardOf,
		Champion = champion,
	}
	fighters[f.Key] = f
	modelFighter[model] = f
	if not guardOf then
		chooseTarget(f)
	end
	steerSoldier(f)
	return f
end

local function removeSoldier(f: Fighter)
	if f.Model then
		modelFighter[f.Model] = nil
		dr[f.Model] = nil
		call(getBots(), "Despawn", f.Model)
	end
	f.InZone = false
	f.Model = nil
	fighters[f.Key] = nil
	hits[f.Key] = nil
end

local function soldierCount(faction: string): number
	local n = 0
	for _, f in fighters do
		if f.Bot and f.InZone and f.Faction == faction and not f.Guard then
			n += 1
		end
	end
	for _, q in respawnQueue do
		if q.Faction == faction then
			n += 1
		end
	end
	return n
end

local function wantedSoldiers(faction: string): number
	local base = (if OnlineNet.IsStudio then W.StudioBotsPerSide else W.BotsPerSide) + extraBots
	local heroes = #fighterPlayers(faction)
	return math.clamp(base - heroes, 1, W.MaxBots)
end

local function manageSoldiers()
	local anyone = #fighterPlayers(nil) > 0
	for _, faction in FACTION_IDS do
		if not anyone then
			continue
		end
		local want = wantedSoldiers(faction)
		local have = soldierCount(faction)
		if have < want then
			spawnSoldier(faction, nil)
		elseif have > want then
			-- one too many: the farthest from any fight goes home
			for _, f in fighters do
				if f.Bot and f.InZone and f.Faction == faction and not f.Guard then
					removeSoldier(f)
					break
				end
			end
		end
	end
	if not anyone then
		for _, f in fighters do
			if f.Bot then
				removeSoldier(f)
			end
		end
		table.clear(respawnQueue)
		return
	end
	-- guards for owned shrines
	for _, s in shrines do
		local guard = s.GuardKey and fighters[s.GuardKey]
		if s.Owner and s.GuardKey ~= "pending" and (not guard or guard.Faction ~= s.Owner) then
			if guard and guard.Faction ~= s.Owner then
				guard.Guard = nil -- the old owner's guard fights on as a soldier
				chooseTarget(guard)
			end
			local g = spawnSoldier(s.Owner, s.Id)
			s.GuardKey = if g then g.Key else nil
		end
	end
	-- the queue: soldiers that fell
	local now = os.clock()
	for i = #respawnQueue, 1, -1 do
		if now >= respawnQueue[i].At then
			local q = table.remove(respawnQueue, i)
			if soldierCount(q.Faction) < wantedSoldiers(q.Faction) + 1 then
				spawnSoldier(q.Faction, nil)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Heroes
----------------------------------------------------------------------------------------------------

local function syncHeroes()
	local present: { [string]: boolean } = {}
	for _, player in Players:GetPlayers() do
		local inZone = player:GetAttribute("InWorld") == true and player:GetAttribute("OnlineZone") == ZONE_ID
		if not inZone then
			continue
		end
		local faction = player:GetAttribute("Faction")
		if not Factions.IsValid(faction) then
			-- not sworn: out (Waygates refuse them; this catches debug travel)
			if not kicked[player] or os.clock() - kicked[player] > 6 then
				kicked[player] = os.clock()
				OnlineNet.Toast(player, "Only sworn champions may stay on the Sundered Fields.", "Warn")
				local home = ZoneIndex.Home
				task.spawn(call, getWorld(), "TravelTo", player, home.Zone, home.Waypoint)
			end
			continue
		end
		local key = "p" .. player.UserId
		present[key] = true
		local f = fighters[key]
		if not f then
			f = {
				Key = key,
				Name = heroName(player),
				Faction = faction,
				Bot = false,
				Player = player,
				Model = nil,
				Level = 1,
				Kills = 0,
				Deaths = 0,
				Assists = 0,
				Captures = 0,
				Streak = 0,
				Bounty = 0,
				Marks = 0,
				InZone = false,
				Guard = nil,
				Target = nil,
				Champion = nil,
			}
			fighters[key] = f
		end
		if not f.InZone then
			f.InZone = true
			OnlineNet.Fire(player, "WarEnter", { Faction = faction })
			call(getFaction(), "AddStat", player, "PlayedWeek", currentWeek)
		end
		f.Faction = faction
		f.Name = heroName(player)
		f.Level = math.clamp(tonumber(player:GetAttribute("OnlineLevel")) or 1, 1, 200)
		local model = player.Character
		if f.Model ~= model then
			if f.Model then
				modelFighter[f.Model] = nil
			end
			f.Model = model
		end
		if model then
			modelFighter[model] = f
		end
	end
	for key, f in fighters do
		if not f.Bot and f.InZone and not present[key] then
			f.InZone = false
			f.Streak = 0
			f.Bounty = 0
			if f.Model then
				modelFighter[f.Model] = nil
			end
			f.Model = nil
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Kills
----------------------------------------------------------------------------------------------------

local function feedName(f: Fighter): string
	return f.Name
end

local function onDamaged(target: Model, amount: number, source: Model?, _abilityId: string?, _periodic: boolean)
	if amount <= 0 or zone == nil or source == nil then
		return
	end
	local sf = fighterOf(source)
	if not sf then
		return
	end
	if target == titan.Model then
		titan.Damage[sf.Faction] += amount
		if sf.Player then
			titan.Heroes[sf.Player] = sf.Faction
		end
		return
	end
	local tf = fighterOf(target)
	if tf and tf.Faction ~= sf.Faction then
		local list = hits[tf.Key]
		if not list then
			list = {}
			hits[tf.Key] = list
		end
		list[sf.Key] = os.clock()
	end
end

local function onDied(model: Model, killer: Model?)
	local victim = modelFighter[model]
	if not victim or not victim.InZone or victim.Model ~= model then
		return
	end
	local k = if killer then fighterOf(killer) else nil
	victim.Deaths += 1
	local victimPlayer = playerOf(victim)
	if victimPlayer then
		call(getFaction(), "AddStat", victimPlayer, "Deaths", 1)
	end
	local endedBounty = victim.Bounty
	local endedStreak = victim.Streak
	victim.Streak = 0
	victim.Bounty = 0
	if k and k.Faction ~= victim.Faction then
		k.Kills += 1
		k.Streak += 1
		local now = os.clock()
		local repeatKill = false
		if not victim.Bot then
			local seen = lastVictim[k.Key]
			if not seen then
				seen = {}
				lastVictim[k.Key] = seen
			end
			repeatKill = seen[victim.Key] ~= nil and now - seen[victim.Key] < W.RepeatVictim
			seen[victim.Key] = now
		end
		local factor = if repeatKill then 0.25 else 1
		local kp = playerOf(k)
		if victim.Bot then
			addScore(k.Faction, W.Score.BotKill)
			reward(k, math.floor(W.Marks.BotKill * factor), math.floor(W.Honor.BotKill * factor), `{victim.Name} defeated`)
			if kp then
				call(getAchievements(), "Progress", kp, "WarBotKills", 1)
			end
		else
			addScore(k.Faction, W.Score.Kill)
			reward(k, math.floor(W.Marks.Kill * factor), math.floor(W.Honor.Kill * factor), `{victim.Name} defeated`)
			if kp then
				call(getFaction(), "AddStat", kp, "Kills", 1)
				call(getAchievements(), "Progress", kp, "WarKills", 1)
			end
		end
		if kp then
			call(getAchievements(), "SetMax", kp, "WarBestStreak", k.Streak)
		end
		-- assists: every other hero of the killer's banner who hurt the victim lately
		for key, at in hits[victim.Key] or {} do
			local a = fighters[key]
			if a and a ~= k and a.InZone and a.Faction == k.Faction and now - at <= W.AssistWindow then
				a.Assists += 1
				reward(a, math.floor(W.Marks.Assist * factor), math.floor(W.Honor.Assist * factor), "Assist")
			end
		end
		-- defending a shrine your banner holds
		local vp = positionOf(model)
		if vp and kp then
			for _, s in shrines do
				if s.Owner == k.Faction and flat(vp - s.Position).Magnitude <= W.ShrineRadius * 1.6 then
					reward(k, W.Marks.Defend, 0, `Defended the {s.Def.Name}`)
					break
				end
			end
		end
		-- the bounty on the victim's head
		if endedBounty > 0 then
			reward(k, endedBounty, 0, `Bounty on {victim.Name}`)
			if kp then
				call(getFaction(), "AddStat", kp, "Bounties", 1)
				call(getAchievements(), "Progress", kp, "WarBounties", 1)
			end
			fireZone("WarFeed", { Kind = "Bounty", Killer = feedName(k), KillerFaction = k.Faction, Victim = feedName(victim), VictimFaction = victim.Faction, Bounty = endedBounty })
		end
		-- a new bounty on the killer
		if k.Streak >= W.BountyAt then
			k.Bounty = math.min(W.Bounty.Base + W.Bounty.PerKill * (k.Streak - W.BountyAt), W.Bounty.Max)
			if k.Streak == W.BountyAt or k.Streak % 3 == 0 then
				fireZone("WarFeed", { Kind = "Streak", Killer = feedName(k), KillerFaction = k.Faction, Streak = k.Streak, Bounty = k.Bounty })
			end
		end
		fireZone("WarFeed", { Kind = "Kill", Killer = feedName(k), KillerFaction = k.Faction, KillerBot = k.Bot, Victim = feedName(victim), VictimFaction = victim.Faction, VictimBot = victim.Bot, Streak = k.Streak, Ended = if endedStreak >= W.BountyAt then endedStreak else nil })
	else
		local by = if killer and killer:GetAttribute("WarTitan") == true then W.TitanName else nil
		fireZone("WarFeed", { Kind = "Kill", Killer = by, Victim = feedName(victim), VictimFaction = victim.Faction, VictimBot = victim.Bot })
	end
	hits[victim.Key] = nil
	dr[model] = nil
	if victim.Bot then
		-- a fallen soldier: its body fades, another marches out of its camp after BotRespawn s
		local guardOf = victim.Guard
		task.delay(2.5, function()
			removeSoldier(victim)
		end)
		if guardOf then
			local s = shrineById[guardOf]
			if s and s.GuardKey == victim.Key then
				-- raised again while the shrine is held (manageSoldiers), after a pause
				s.GuardKey = "pending"
				task.delay(W.BotRespawn, function()
					if s.GuardKey == "pending" then
						s.GuardKey = nil
					end
				end)
			end
		else
			table.insert(respawnQueue, { Faction = victim.Faction, At = os.clock() + W.BotRespawn })
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Shrine capture
----------------------------------------------------------------------------------------------------

local function captured(s: Shrine, faction: string)
	s.Owner = faction
	paintShrine(s)
	addScore(faction, W.Score.Capture)
	local names = {}
	for _, f in fighters do
		local p = positionOf(f.Model)
		if f.InZone and f.Faction == faction and p and flat(p - s.Position).Magnitude <= W.ShrineRadius and CombatService.IsAlive(f.Model :: Model) then
			f.Captures += 1
			reward(f, W.Marks.Capture, W.Honor.Capture, `{s.Def.Name} captured`)
			local player = playerOf(f)
			if player then
				call(getFaction(), "AddStat", player, "Captures", 1)
				call(getAchievements(), "Progress", player, "WarCaptures", 1)
				table.insert(names, f.Name)
			end
		end
	end
	fireZone("WarFeed", { Kind = "Capture", Shrine = s.Id, ShrineName = s.Def.Name, Faction = faction, By = names[1] })
	-- the soldiers re-think where to go
	for _, f in fighters do
		if f.Bot and f.InZone and not f.Guard and f.Target == s.Id and f.Faction == faction then
			chooseTarget(f)
		end
	end
end

local function neutralized(s: Shrine, from: string)
	s.Owner = nil
	paintShrine(s)
	fireZone("WarFeed", { Kind = "Neutral", Shrine = s.Id, ShrineName = s.Def.Name, Faction = from })
end

local function tickShrines(dt: number)
	for _, s in shrines do
		local counts = { Concord = 0, Pact = 0 }
		for _, f in fighters do
			if f.InZone and f.Model and CombatService.IsAlive(f.Model) then
				local p = positionOf(f.Model)
				if p and flat(p - s.Position).Magnitude <= W.ShrineRadius and math.abs(p.Y - zone.FloorY) < 14 then
					counts[f.Faction] += 1
				end
			end
		end
		s.Counts = counts
		s.Contested = counts.Concord > 0 and counts.Pact > 0
		if s.Contested then
			continue
		end
		local side = if counts.Concord > 0 then "Concord" elseif counts.Pact > 0 then "Pact" else nil
		local before = s.Progress
		if side then
			local n = counts[side]
			local rate = math.min(1 + (n - 1) * W.CaptureExtra, W.CaptureMax) / W.CaptureTime
			local sign = if side == "Concord" then 1 else -1
			s.Progress = math.clamp(s.Progress + sign * rate * dt, -1, 1)
			-- crossing back through neutral: the old owner loses it
			if s.Owner and s.Owner ~= side and ((before > 0) ~= (s.Progress > 0) or s.Progress == 0) then
				neutralized(s, s.Owner)
			end
			if s.Owner ~= side and math.abs(s.Progress) >= 1 then
				captured(s, side)
			end
		else
			-- nobody here: drift back to the owner's side, or to neutral
			local rest = if s.Owner == "Concord" then 1 elseif s.Owner == "Pact" then -1 else 0
			local drift = dt / (W.CaptureTime * 2)
			if s.Progress < rest then
				s.Progress = math.min(s.Progress + drift, rest)
			elseif s.Progress > rest then
				s.Progress = math.max(s.Progress - drift, rest)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- The camps' wardens
----------------------------------------------------------------------------------------------------

local function tickWardens()
	for _, f in fighters do
		local model = f.Model
		if not f.InZone or not model or not CombatService.IsAlive(model) then
			continue
		end
		local p = positionOf(model)
		local camp = p and campOf(p)
		if camp and camp ~= f.Faction then
			local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 100
			CombatService.ApplyDamage({ Target = model, Amount = maxHealth * W.CampWardenDamage, AbilityId = "WarWarden" })
			local player = playerOf(f)
			if player and (not wardenWarned[player] or os.clock() - wardenWarned[player] > 4) then
				wardenWarned[player] = os.clock()
				OnlineNet.Toast(player, "The enemy's wardens burn you! Leave their camp.", "Warn")
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- The Titan
----------------------------------------------------------------------------------------------------

local function titanInterval(first: boolean): number
	if OnlineNet.IsStudio then
		return if first then W.StudioTitanFirst else W.StudioTitanInterval
	end
	return if first then W.TitanFirst else W.TitanInterval
end

local function spawnTitan()
	local mobs = getMobs()
	if not mobs or not zone or (titan.Model and titan.Model.Parent) then
		return
	end
	local heroes = #fighterPlayers(nil)
	local at = toWorld(W.TitanSpot)
	local position = Vector3.new(at.X, zone.FloorY + 3, at.Z)
	local health = Leveling.MobHealthMult(W.NormalLevel, W.TitanMob) * W.TitanHealth * (1 + 0.35 * math.max(heroes - 1, 0))
	local ok, model = pcall(mobs.Spawn, W.TitanMob, position, {
		Region = zone.Region,
		Level = W.NormalLevel,
		World = true,
		Leash = { Center = position, Radius = W.TitanLeash },
		SafeZones = {},
		HealthMult = health,
		DamageMult = Leveling.MobDamageMult(W.NormalLevel, W.TitanMob),
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("titan", `the Titan failed to spawn: {model}`)
		titan.At = os.clock() + 60
		return
	end
	model.Name = W.TitanName
	model:SetAttribute("EventNamed", W.TitanName)
	model:SetAttribute("EventTitle", "The Titan of the Sundered Fields")
	model:SetAttribute("BossName", W.TitanName)
	model:SetAttribute("WarTitan", true)
	model:SetAttribute("ZoneId", ZONE_ID)
	CollectionService:AddTag(model, "WorldEventNamed")
	titan.Model = model
	titan.Damage = { Concord = 0, Pact = 0 }
	titan.Heroes = {}
	fireZone("WarFeed", { Kind = "Titan", Phase = "Wake", Name = W.TitanName })
	-- every soldier not guarding goes for it
	for _, f in fighters do
		if f.Bot and f.InZone and not f.Guard and math.random() < 0.5 then
			call(getBots(), "SetObjective", f.Model, { Goal = position, Hold = 14, Sight = 60 })
		end
	end
end

local function onMobDied(model: Model, _killer: Model?, _mobId: string?)
	if model ~= titan.Model then
		return
	end
	titan.Model = nil
	titan.At = os.clock() + titanInterval(false)
	local c, p = titan.Damage.Concord, titan.Damage.Pact
	local winner = if c > p then "Concord" elseif p > c then "Pact" else nil
	if winner then
		addScore(winner, W.Score.Titan)
	end
	for player, faction in titan.Heroes do
		local f = fighters["p" .. player.UserId]
		if f and player.Parent then
			if faction == winner then
				reward(f, W.Marks.TitanWin, W.Honor.TitanWin, "The Titan falls")
				call(getAchievements(), "Progress", player, "WarTitans", 1)
			else
				reward(f, W.Marks.TitanTook, W.Honor.TitanTook, "The Titan falls")
			end
		end
	end
	fireZone("WarFeed", { Kind = "Titan", Phase = "Fall", Name = W.TitanName, Faction = winner })
	for _, f in fighters do
		if f.Bot and f.InZone then
			steerSoldier(f)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- The weekly war
----------------------------------------------------------------------------------------------------

local function flush(force: boolean?)
	if flushing then
		return
	end
	if not force and os.clock() - lastFlush < W.FlushEvery then
		return
	end
	lastFlush = os.clock()
	flushing = true
	local week = currentWeek
	local delta = { Concord = unflushed.Concord, Pact = unflushed.Pact }
	unflushed.Concord, unflushed.Pact = 0, 0
	task.spawn(function()
		local ok, totals = WarStore.AddScore(week, delta)
		if ok and totals and week == currentWeek then
			stored.Concord, stored.Pact = totals.Concord, totals.Pact
		elseif not ok and week == currentWeek then
			unflushed.Concord += delta.Concord -- try again next flush
			unflushed.Pact += delta.Pact
		end
		flushing = false
	end)
end

local function closeWeek(week: number)
	local fallback = { Concord = score.Concord, Pact = score.Pact }
	local delta = { Concord = unflushed.Concord, Pact = unflushed.Pact }
	unflushed.Concord, unflushed.Pact = 0, 0
	score.Concord, score.Pact = 0, 0
	stored.Concord, stored.Pact = 0, 0
	task.spawn(function()
		while flushing do
			task.wait(0.2)
		end
		if delta.Concord + delta.Pact > 0 then
			WarStore.AddScore(week, delta)
		end
		local ok, result = WarStore.Close(week, fallback)
		if ok and type(result) == "table" then
			result.Week = week
			call(getFaction(), "SetWeekResult", result)
			local winner = Factions.Get(result.Winner)
			local text = if winner then `{winner.Name} won the week's war ({result.Concord} to {result.Pact}). Its champions gain +{math.floor(W.WeekBuff * 100)}% XP and gold this week.` else "The week's war ended in a draw."
			for _, player in Players:GetPlayers() do
				OnlineNet.Toast(player, text, "Loot")
			end
			fireZone("WarFeed", { Kind = "Week", Winner = result.Winner, Concord = result.Concord, Pact = result.Pact })
		end
	end)
end

local function checkWeek()
	local week = weekIndex()
	if week ~= currentWeek then
		local old = currentWeek
		currentWeek = week
		if old > 0 then
			closeWeek(old)
		end
	end
end

function WarService.WeekView(): any
	local week = currentWeek
	return {
		Week = week,
		EndsAt = WeeklyChallenge.WeekEnd(week - weekOffset),
		Concord = stored.Concord + unflushed.Concord,
		Pact = stored.Pact + unflushed.Pact,
		Server = { Concord = score.Concord, Pact = score.Pact },
		Store = WarStore.Kind,
	}
end

function WarService.Active(): boolean
	return zone ~= nil and #fighterPlayers(nil) > 0
end

----------------------------------------------------------------------------------------------------
-- Network
----------------------------------------------------------------------------------------------------

local function stateFor(f: Fighter): any
	local list = {}
	for _, s in shrines do
		table.insert(list, {
			Id = s.Id,
			Owner = s.Owner,
			Progress = math.floor(s.Progress * 1000 + 0.5) / 1000,
			Contested = s.Contested,
			Concord = s.Counts.Concord,
			Pact = s.Counts.Pact,
			Position = s.Position,
		})
	end
	local titanView = { Alive = false, At = nil :: number?, Health = nil :: number?, Position = nil :: Vector3? }
	if titan.Model and titan.Model.Parent then
		titanView.Alive = true
		local maxHealth = math.max(tonumber(titan.Model:GetAttribute("MaxHealth")) or 1, 1)
		titanView.Health = (tonumber(titan.Model:GetAttribute("Health")) or 0) / maxHealth
		titanView.Position = positionOf(titan.Model)
	else
		titanView.At = serverNow() + math.max(titan.At - os.clock(), 0)
		titanView.Position = toWorld(W.TitanSpot)
	end
	local blessings = {}
	for _, s in shrines do
		if s.Owner == f.Faction then
			blessings[s.Def.Blessing.Kind] = true
		end
	end
	local view = WarService.WeekView()
	return {
		Week = view.Week,
		WeekEndsAt = view.EndsAt,
		Score = { Concord = score.Concord, Pact = score.Pact },
		Global = { Concord = view.Concord, Pact = view.Pact },
		Shrines = list,
		Titan = titanView,
		Me = { Key = f.Key, Faction = f.Faction, Streak = f.Streak, Bounty = f.Bounty, Kills = f.Kills, Deaths = f.Deaths, Assists = f.Assists, Marks = f.Marks },
		Blessings = blessings,
	}
end

local function boardRows(forKey: string?): { any }
	local rows = {}
	for _, f in fighters do
		if f.InZone then
			table.insert(rows, {
				Key = f.Key,
				Name = f.Name,
				Faction = f.Faction,
				Bot = f.Bot,
				Level = if f.Bot then W.NormalLevel else f.Level,
				Kills = f.Kills,
				Deaths = f.Deaths,
				Assists = f.Assists,
				Captures = f.Captures,
				Streak = f.Streak,
				Bounty = f.Bounty,
				Marks = f.Marks,
				Me = f.Key == forKey,
				Guard = f.Guard ~= nil,
			})
		end
	end
	table.sort(rows, function(a, b)
		if a.Kills ~= b.Kills then
			return a.Kills > b.Kills
		end
		return a.Name < b.Name
	end)
	return rows
end

local function sendBoard(player: Player)
	local f = fighters["p" .. player.UserId]
	if f and f.InZone then
		OnlineNet.Fire(player, "WarBoard", { Rows = boardRows(f.Key), Score = { Concord = score.Concord, Pact = score.Pact } })
	end
end

----------------------------------------------------------------------------------------------------
-- The tick
----------------------------------------------------------------------------------------------------

local stateAcc, boardAcc, scoreAcc, slowAcc, wardenAcc, steerAcc = 0, 0, 0, 0, 0, 0

local function ensureZone(): boolean
	if zone and zone.Built then
		if #shrines == 0 or not (shrines[1].Parts.Model and shrines[1].Parts.Model.Parent) then
			buildShrines()
		end
		return true
	end
	local ok, z = call(getWorld(), "GetZone", ZONE_ID)
	if ok and type(z) == "table" and z.Built then
		zone = z
		buildShrines()
		titan.At = os.clock() + titanInterval(true)
		return true
	end
	return false
end

local function tick(dt: number)
	checkWeek()
	syncHeroes()
	if not ensureZone() then
		return
	end
	local anyone = #fighterPlayers(nil) > 0
	slowAcc += dt
	if slowAcc >= 1 then
		slowAcc = 0
		manageSoldiers()
		flush(false)
	end
	if not anyone then
		return
	end
	tickShrines(dt)
	scoreAcc += dt
	if scoreAcc >= W.ScoreTick then
		scoreAcc = 0
		for _, s in shrines do
			if s.Owner then
				addScore(s.Owner, W.Score.Shrine * (if s.Def.Blessing.Kind == "Spoils" then 2 else 1))
			end
		end
	end
	wardenAcc += dt
	if wardenAcc >= 1 then
		wardenAcc = 0
		tickWardens()
	end
	steerAcc += dt
	if steerAcc >= 1.5 then
		steerAcc = 0
		for _, f in fighters do
			if f.Bot and f.InZone and f.Model and CombatService.IsAlive(f.Model) then
				if not f.Guard and (math.random() < 0.12 or (f.Target and shrineById[f.Target] and shrineById[f.Target].Owner == f.Faction and math.random() < 0.5)) then
					chooseTarget(f)
				end
				if not (titan.Model and titan.Model.Parent) or f.Guard then
					steerSoldier(f)
				end
			end
		end
	end
	if not titan.Model and os.clock() >= titan.At and titan.At > 0 then
		spawnTitan()
	end
	stateAcc += dt
	if stateAcc >= STATE_EVERY then
		stateAcc = 0
		for _, f in fighterPlayers(nil) do
			if f.Player then
				OnlineNet.Fire(f.Player, "WarState", stateFor(f))
			end
		end
	end
	boardAcc += dt
	if boardAcc >= BOARD_EVERY then
		boardAcc = 0
		for _, f in fighterPlayers(nil) do
			if f.Player then
				sendBoard(f.Player)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("WarSpawnBots", function(n: any)
		extraBots = math.clamp(math.floor(tonumber(n) or 2), -W.StudioBotsPerSide, W.MaxBots)
		return `soldiers per side: {(if OnlineNet.IsStudio then W.StudioBotsPerSide else W.BotsPerSide) + extraBots} (minus heroes)`
	end)
	training.RegisterDebugCommand("WarCapture", function(shrineId: any, faction: any)
		local s = shrineById[shrineId]
		if not s then
			return "unknown shrine (Dawn, Hearth, Riven, Asphodel, Night)"
		end
		if faction == "none" or faction == nil then
			s.Progress = 0
			if s.Owner then
				neutralized(s, s.Owner)
			end
			return `{s.Id} neutral`
		end
		if not Factions.IsValid(faction) then
			return "faction must be Concord, Pact or none"
		end
		s.Progress = if faction == "Concord" then 1 else -1
		captured(s, faction)
		return `{s.Id} -> {faction}`
	end)
	training.RegisterDebugCommand("WarScore", function(faction: any, n: any)
		if not Factions.IsValid(faction) then
			return "faction must be Concord or Pact"
		end
		addScore(faction, math.floor(tonumber(n) or 100))
		return `score Concord {score.Concord} / Pact {score.Pact}`
	end)
	training.RegisterDebugCommand("WarWeekEnd", function()
		weekOffset += 1
		checkWeek()
		return `week {currentWeek - 1} closed`
	end)
	training.RegisterDebugCommand("WarTitan", function()
		titan.At = os.clock()
		spawnTitan()
		return if titan.Model then "the Titan wakes" else "no Titan (zone not built?)"
	end)
	training.RegisterDebugCommand("WarState", function()
		local parts = { `zone {if zone then "built" else "not built"}`, `score C{score.Concord}/P{score.Pact}`, `stored C{stored.Concord}/P{stored.Pact}` }
		for _, s in shrines do
			table.insert(parts, `{s.Id}:{s.Owner or "-"}({math.floor(s.Progress * 100)})`)
		end
		local n = { Concord = 0, Pact = 0 }
		for _, f in fighters do
			if f.InZone then
				n[f.Faction] += 1
			end
		end
		table.insert(parts, `fighters C{n.Concord}/P{n.Pact}`)
		return table.concat(parts, " ")
	end)
	-- WarKill(n, name?): the hero cuts down the n nearest enemy fighters (streaks, bounties, Marks as if fought);
	-- WarKill(0): the nearest enemy soldier cuts the hero down instead (a death, the respawn timer)
	training.RegisterDebugCommand("WarKill", function(n: any, name: any)
		local player = (type(name) == "string" and Players:FindFirstChild(name)) or Players:GetPlayers()[1]
		local hero = player and fighters["p" .. player.UserId]
		if not hero or not hero.Model then
			return "the hero is not fighting in the Sundered Fields"
		end
		local here = positionOf(hero.Model) or Vector3.zero
		local enemies = {}
		for _, f in fighters do
			if f.InZone and f.Model and f.Faction ~= hero.Faction and CombatService.IsAlive(f.Model) then
				table.insert(enemies, f)
			end
		end
		table.sort(enemies, function(a, b)
			return flat((positionOf(a.Model) or here) - here).Magnitude < flat((positionOf(b.Model) or here) - here).Magnitude
		end)
		local count = math.floor(tonumber(n) or 1)
		if count <= 0 then
			local killer = enemies[1]
			if not killer then
				return "no enemy to do it"
			end
			CombatService.ApplyDamage({ Target = hero.Model, Amount = 1e7, Source = killer.Model, AbilityId = "WarKill" })
			return `{hero.Name} falls to {killer.Name}`
		end
		local done = 0
		for i = 1, math.min(count, #enemies) do
			local victim = enemies[i]
			victim.Model:SetAttribute("Shield", 0)
			CombatService.ApplyDamage({ Target = victim.Model, Amount = 1e7, Source = hero.Model, AbilityId = "WarKill" })
			done += 1
		end
		return `{hero.Name} cut down {done}; streak {hero.Streak}, bounty {hero.Bounty}`
	end)
	-- WarProbe(name?): the nearest enemy soldier to the hero: hostility both ways and a 1-damage test hit each way
	training.RegisterDebugCommand("WarProbe", function(name: any)
		local player = (type(name) == "string" and Players:FindFirstChild(name)) or Players:GetPlayers()[1]
		local hero = player and fighters["p" .. player.UserId]
		if not hero or not hero.Model then
			return "the hero is not fighting in the Sundered Fields"
		end
		local here = positionOf(hero.Model) or Vector3.zero
		local best, bestDistance = nil, math.huge
		for _, f in fighters do
			if f.Bot and f.Model and f.Faction ~= hero.Faction then
				local d = flat((positionOf(f.Model) or here) - here).Magnitude
				if d < bestDistance then
					best, bestDistance = f, d
				end
			end
		end
		if not best then
			return "no enemy soldier"
		end
		local a, b = best.Model :: Model, hero.Model :: Model
		local toHero = CombatService.ApplyDamage({ Target = b, Amount = 1, Source = a, AbilityId = "WarProbe" })
		local toBot = CombatService.ApplyDamage({ Target = a, Amount = 1, Source = b, AbilityId = "WarProbe" })
		return string.format("%s at %d studs: hostile %s/%s, can affect %s/%s, 1 dmg -> hero %.2f, -> soldier %.2f",
			best.Name, bestDistance, tostring(CombatService.IsHostileOverride(a, b)), tostring(CombatService.IsHostileOverride(b, a)),
			tostring(CombatService.CanAffect(a, b, "Enemies")), tostring(CombatService.CanAffect(b, a, "Enemies")), toHero, toBot)
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function WarService.Start()
	if started then
		return
	end
	started = true
	currentWeek = weekIndex()

	table.insert(CombatService.HostilityOverrides, hostility)
	table.insert(CombatService.DamageFilters, damageFilter)
	table.insert(CombatService.HealFilters, healFilter)
	table.insert(CombatService.StatusDurationFilters, statusFilter)
	table.insert(CombatService.DamagedListeners, onDamaged)
	CombatService.Died:Connect(function(model: Model, killer: Model?)
		local ok, err = pcall(onDied, model, killer)
		if not ok then
			warnOnce("died" .. tostring(err), `kill handling failed: {err}`)
		end
	end)

	OnlineNet.On("WarBoard", function(player: Player)
		sendBoard(player)
	end)

	task.defer(function()
		local world = getWorld()
		if world and type(world.RespawnHooks) == "table" then
			table.insert(world.RespawnHooks, respawnHook)
		end
		if world and type(world.WaypointGates) == "table" then
			table.insert(world.WaypointGates, waypointGate)
		end
		local mobs = getMobs()
		if mobs and type(mobs.Died) == "table" and type(mobs.Died.Connect) == "function" then
			mobs.Died:Connect(function(...)
				local ok, err = pcall(onMobDied, ...)
				if not ok then
					warnOnce("mobdied" .. tostring(err), `Titan handling failed: {err}`)
				end
			end)
		end
		if OnlineNet.IsStudio then
			registerDebug()
		end
		-- last week's result (the winner's buff this week)
		local ok, result = WarStore.Result(currentWeek - 1)
		if ok and type(result) == "table" then
			result.Week = currentWeek - 1
			call(getFaction(), "SetWeekResult", result)
		end
		local okTotals, totals = WarStore.Totals(currentWeek)
		if okTotals and type(totals) == "table" then
			stored.Concord, stored.Pact = totals.Concord, totals.Pact
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		local f = fighters["p" .. player.UserId]
		if f then
			if f.Model then
				modelFighter[f.Model] = nil
			end
			fighters[f.Key] = nil
		end
		wardenWarned[player] = nil
		kicked[player] = nil
		titan.Heroes[player] = nil
	end)
	game:BindToClose(function()
		if unflushed.Concord + unflushed.Pact > 0 then
			pcall(WarStore.AddScore, currentWeek, unflushed)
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
		local ok, err = pcall(tick, step)
		if not ok then
			warnOnce("tick" .. tostring(err), `tick failed: {err}`)
		end
	end)
end

return WarService
