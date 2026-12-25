-- Pantheon Online public world events (roblox/ONLINE.md "Wave 3: the Living World", stream D): the MMO glue that
-- pulls strangers together. Definitions in Shared/Online/WorldEvents; the client is Controllers/Online/WorldEventUi.
--
-- Scheduler: per zone (Shared/Online/Zones/Index order), only while heroes stand in it. The first event comes
-- Schedule.FirstMin..FirstMax s (+ Stagger x zone index) after heroes arrive, then one every Schedule.Min..Max s, one at
-- a time per zone (WorldEvents.ByZone, never the same twice running). Roaming golden-named elites roll on their own
-- timer (WorldEvents.Roaming). The zone bosses (WorldService's zone.Boss) become "WorldBoss" events: server-wide
-- warnings WorldEvents.BossWarnings seconds before they respawn, a tracker while they live, shared credit and rewards
-- for everyone who fought.
-- Phases: Announce (a banner to the zone; Def.Announce seconds) -> Active (Def.Duration) -> Ended (Success | Fail; the
-- result lingers Schedule.Linger s, then the event is removed).
-- Participation: damage to the event's mobs (share of their health), kills, objective actions (lighting, sealing,
-- cracking), presence in the area. A party member (player attribute PartyId, stream C) near the event at the end gets
-- at least Points.PartyShare of the party's best score (and Bronze). Tiers Bronze / Silver / Gold pay gold, XP, items
-- (LootService ground drops), an Echo / rune chance (LoadoutService rolls) per WorldEvents.Rewards.
-- Mobs: MobService.Spawn with World / Level / Leash / SafeZones (as WorldService's camps) and March (raiders head for
-- their Home: MobService.SetHome moves it); attributes EventUid, ZoneId (+ EventNamed / EventTitle and the tag
-- "WorldEventNamed" for named foes). They are world mobs, so LootService / ProgressionService pay their kills as usual.
-- Everything is despawned when the event ends.
-- Objects (cart, lanterns, rifts, the star, wards) are anchored Parts in Workspace.World.<ZoneId>.Events.<uid>; the
-- usable ones are tagged "WorldEventObject" with attributes EventUid, ObjectId, Verb, Usable, Range (the client's F
-- prompt reads them).
--
-- OnlineAction handled: EventInteract(uid, objectId), GetState (re-sends every event of the hero's zone),
--   DebugWorldEvent(defId?) (Studio: starts it, or a random one of the hero's zone).
-- OnlineEvent fired:
--   "WorldEvent" { Uid, DefId, Name, Kind, ZoneId, Phase = "Announce"|"Active"|"Ended", Result? = "Success"|"Fail",
--                  ResultText?, Objective, Blurb, ProgressText, Progress? (0..1), Bar2? (0..1), Bar2Label?, EndsAt?
--                  (workspace:GetServerTimeNow() time), Center (Vector3), Radius, Boss?, Named?, Markers = { { Id,
--                  Kind = "Event"|"EventElite"|"Boss", Position, Label } }, Score, Tier? ("Bronze"|"Silver"|"Gold"),
--                  NextTier?, NextAt? (score for it) }   on change, to the heroes in the event's zone
--   "WorldEventGone" { Uid }
--   "WorldEventAnnounce" { Title, Subtitle, Kind = "Event"|"Boss"|"Named", ZoneId, Uid? }   (zone; boss warnings: all)
--   "WorldEventReward" { Uid, Name, Result, Tier, Score, Gold, Xp, Items = { Item }, Echo? (ability id), Rune? }
-- API: WorldEventService.Start(), Begin(defId, opts?) -> uid?, reason?  (opts.SkipAnnounce), End(uid, success),
--   List() -> debug summary, IsEventMob(model) -> boolean.
-- Debug (ServerStorage.DebugCommand:Invoke, Studio): WorldEventStart(defId?, skipAnnounce?, zoneId?),
--   WorldEventEnd(uid|defId|"all", "Success"|"Fail"?), WorldEventState(), WorldBossSoon(zoneId, seconds?),
--   MythBossStart(bossId | mythId, skipAnnounce?), MythBossSoon(zoneId, seconds?),
--   WorldEventChain(defId, "Fail"?) (wave 5b: end a running event to fire its chain, else start it).
-- Chains (wave 5b): a def's NextOnSuccess / NextOnFail starts ChainDelay s after it ends (see finish); ChainOnly and
-- NightOnly defs are never in WorldEvents.ByZone, so the scheduler leaves them alone.
-- World Bosses panel (Controllers/Online/WorldBossUi): the Myth boss timetable runs for every zone all the time (see
-- bossTimetable: ReplicatedStorage attributes BossNext_<zone> / BossNextId_<zone> / BossLive_<zone>); OnlineAction
-- BossJoin(defId) sends a hero to a boss that is announced or up (level >= its level - 10, out of combat).
--
-- Myth bosses (ONLINE.md wave 5, boss stream): "MythBoss" events (WorldEvents.BossesByZone, generated from
-- Shared/Online/BossRoster) run on a public per-zone timetable (WorldEvents.BossEvent); one due rises once a hero is there. The
-- announce goes to every hero in the world; the boss (a MobService world boss at its roster level, golden name plate,
-- BossName attribute) rises at the event centre with health scaled by the heroes there (and raised as more arrive);
-- killing it in time is a success. Rewards: the usual tiers x RewardScale, plus a guaranteed item (Def.Loot.MinRarity
-- for Silver / Gold, BronzeRarity for Bronze) and Essence (LoadoutService.AddEssence).
-- Entrances (wave 9): heroes reaching a living world / Myth boss get BossIntroService's entrance once per body (see
-- introTick: the camera swing only before the boss fights). Analytics: Custom "WorldBoss" (Step - Arrived / Success /
-- Fail, the tier) and Progression "WorldBoss" per kill.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Online = ReplicatedStorage.Shared.Online
local WorldEvents = require(Online.WorldEvents)
local Leveling = require(Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local getWorld = OnlineNet.Lazy("Online/WorldService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getLoot = OnlineNet.Lazy("Online/LootService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getTraining = OnlineNet.Lazy("TrainingService")
-- wave 9 (stream D): world boss entrances and participation analytics
local getIntro = OnlineNet.Lazy("Online/BossIntroService")
local getTelemetry = OnlineNet.Lazy("Online/Telemetry")

local WorldEventService = {}
-- Endgame hooks (ONLINE.md "Endgame loops"; WeeklyChallengeService), each pcall'd:
--   MythBossSpawned: fn(defId, model, ev) when a Myth boss rises; Rewarded: fn(player, defId, kind, tierId, success, ev)
WorldEventService.MythBossSpawned = {} :: { (string, Model, any) -> () }
WorldEventService.Rewarded = {} :: { (Player, string, string, string, boolean, any) -> () }

local OBJECT_TAG = "WorldEventObject"
local NAMED_TAG = "WorldEventNamed"
local TICK = 0.25
local SEND_EVERY = 0.5
local MAX_EVENT_MOBS = 26
local INTERACT_COOLDOWN = 0.45
local GOLD = Color3.fromRGB(240, 196, 92)
local GOLD_DEEP = Color3.fromRGB(176, 128, 44)

local Points = WorldEvents.Points
local Schedule = WorldEvents.Schedule

local rng = Random.new()
local started = false

local events: { [string]: any } = {} -- uid -> event
local mobEvent: { [Model]: any } = {} -- event mob (and live world boss) -> event
local zoneSched: { [string]: { NextAt: number?, RoamAt: number?, Last: string?, BossAt: number?, LastBoss: string?, NextBoss: string? } } = {}
local bossState: { [string]: { Warned: { [number]: boolean }, Ev: any? } } = {}
local sent: { [Player]: { [string]: string } } = {} -- uid -> last signature sent
local lastUse: { [Player]: number } = {}
local nextUid = 0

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
		warn(`[WorldEventService] {message}`)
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

local function serverNow(): number
	return workspace:GetServerTimeNow()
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

local function anyoneInWorld(): boolean
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("InWorld") == true then
			return true
		end
	end
	return false
end

local function inArea(ev: any, position: Vector3, pad: number?): boolean
	return flat(position - ev.Center).Magnitude <= ev.Radius + (pad or 0)
end

-- Heroes (alive, in the zone) within the area + pad.
local function heroesNear(ev: any, pad: number?): { Player }
	local list = {}
	for _, player in playersInZone(ev.ZoneId) do
		local root = rootOf(player)
		if root and inArea(ev, root.Position, pad) then
			table.insert(list, player)
		end
	end
	return list
end

local function heroCount(ev: any): number
	return math.max(#heroesNear(ev, 40), 1)
end

-- A world / Myth boss's stable key (BossIntroService's "seen", analytics): its mob id, else the event def id.
local function bossKeyOf(ev: any, model: Model): string
	local mobId = model:GetAttribute("MobId")
	return if type(mobId) == "string" then mobId else tostring(ev.DefId)
end

local function floorAt(zone: any, p: Vector3): Vector3
	return Vector3.new(p.X, zone.FloorY, p.Z)
end

local function toWorld(zone: any, p: any): Vector3
	if typeof(p) == "Vector3" then
		return zone.World(p)
	end
	return zone.Region.Center
end

local overlapByZone: { [any]: OverlapParams } = {}
local function freeAt(zone: any, position: Vector3, radius: number): boolean
	if not zone.Collision then
		return true
	end
	local params = overlapByZone[zone]
	if not params then
		params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { zone.Collision }
		overlapByZone[zone] = params
	end
	return #workspace:GetPartBoundsInRadius(Vector3.new(position.X, zone.FloorY + 3, position.Z), radius, params) == 0
end

local function inSafe(zone: any, position: Vector3): boolean
	for _, s in zone.SafeZones or {} do
		if flat(position - s.Center).Magnitude <= s.Radius then
			return true
		end
	end
	return false
end

-- A free floor point near `center` (within `spread`), outside the safe zones and inside the region.
local function freeSpot(zone: any, center: Vector3, spread: number, radius: number?): Vector3
	local r = radius or 2.5
	local region = zone.Region
	for attempt = 1, 14 do
		local s = if attempt == 1 then 0 else spread * math.min(attempt / 6, 1.6)
		local angle = rng:NextNumber(0, math.pi * 2)
		local distance = rng:NextNumber(s * 0.3, math.max(s, 0.1))
		local p = Vector3.new(center.X + math.cos(angle) * distance, zone.FloorY, center.Z + math.sin(angle) * distance)
		local inside = math.abs(p.X - region.Center.X) < region.HalfSizeX - 12 and math.abs(p.Z - region.Center.Z) < region.HalfSizeZ - 12
		if inside and not inSafe(zone, p) and freeAt(zone, p, r) then
			return p
		end
	end
	return floorAt(zone, center)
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

local affixList: { string }? = nil
local function randomAffix(): string?
	if not affixList then
		local list = {}
		for name in (MobsData and MobsData.Affixes) or {} do
			table.insert(list, name)
		end
		table.sort(list)
		affixList = list
	end
	local list = affixList :: { string }
	return if #list > 0 then list[rng:NextInteger(1, #list)] else nil
end

local function clock(seconds: number): string
	seconds = math.max(math.floor(seconds + 0.5), 0)
	return string.format("%d:%02d", seconds // 60, seconds % 60)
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

local function addScore(ev: any, player: Player, points: number)
	if points > 0 and ev.Phase == "Active" then
		ev.Score[player] = (ev.Score[player] or 0) + points
	end
end

local function fireZone(zoneId: string, kind: string, data: any)
	for _, player in playersInZone(zoneId) do
		OnlineNet.Fire(player, kind, data)
	end
end

local function toastZone(zoneId: string, text: string, kind: string?)
	for _, player in playersInZone(zoneId) do
		OnlineNet.Toast(player, text, kind)
	end
end

----------------------------------------------------------------------------------------------------
-- Building (anchored, non-colliding parts with glow)
----------------------------------------------------------------------------------------------------

local function part(props: { [string]: any }, parent: Instance?): BasePart
	local p = Instance.new(props.ClassName or "Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		if key ~= "ClassName" then
			(p :: any)[key] = value
		end
	end
	p.Parent = parent
	return p :: BasePart
end

local function light(parent: Instance, color: Color3, range: number, brightness: number): PointLight
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Shadows = false
	l.Parent = parent
	return l
end

local function sparkles(parent: Instance, color: Color3, rate: number, speed: number?, size: number?): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Color = ColorSequence.new(color)
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Rate = rate
	e.Lifetime = NumberRange.new(1, 2)
	e.Speed = NumberRange.new((speed or 4) * 0.5, speed or 4)
	e.SpreadAngle = Vector2.new(30, 30)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size or 0.6), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	e.EmissionDirection = Enum.NormalId.Top
	e.Parent = parent
	return e
end

-- A name tag with a bar (BillboardGui; replicates): returns the gui, its title label and the bar fill.
local function tag(parent: BasePart, title: string, color: Color3, height: number): (BillboardGui, TextLabel, Frame)
	local gui = Instance.new("BillboardGui")
	gui.Name = "EventTag"
	gui.Size = UDim2.fromOffset(170, 40)
	gui.StudsOffsetWorldSpace = Vector3.new(0, height, 0)
	gui.MaxDistance = 220
	gui.LightInfluence = 0
	gui.Adornee = parent
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, 0, 0, 20)
	label.Font = Enum.Font.GothamBlack
	label.TextSize = 15
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.25
	label.Text = title
	label.Parent = gui
	local back = Instance.new("Frame")
	back.Position = UDim2.fromOffset(25, 24)
	back.Size = UDim2.new(1, -50, 0, 8)
	back.BackgroundColor3 = Color3.fromRGB(16, 12, 24)
	back.BackgroundTransparency = 0.2
	back.BorderSizePixel = 0
	back.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = back
	local stroke = Instance.new("UIStroke")
	stroke.Color = GOLD_DEEP
	stroke.Thickness = 1
	stroke.Parent = back
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Parent = back
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = fill
	gui.Parent = parent
	return gui, label, fill
end

local function setFill(fill: Frame?, fraction: number)
	if fill then
		fill.Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1)
	end
end

-- An interactable object: its anchor part carries the tag and the prompt attributes.
local function addObject(ev: any, id: string, anchor: BasePart, verb: string, range: number, extra: { [string]: any }?): any
	anchor:SetAttribute("EventUid", ev.Uid)
	anchor:SetAttribute("ObjectId", id)
	anchor:SetAttribute("Verb", verb)
	anchor:SetAttribute("Range", range)
	anchor:SetAttribute("Usable", false)
	CollectionService:AddTag(anchor, OBJECT_TAG)
	local obj = extra or {}
	obj.Id = id
	obj.Anchor = anchor
	obj.Verb = verb
	obj.Range = range
	obj.Usable = false
	obj.Position = anchor.Position
	ev.Objects[id] = obj
	return obj
end

local function setUsable(obj: any, usable: boolean, verb: string?)
	obj.Usable = usable
	if obj.Anchor and obj.Anchor.Parent then
		obj.Anchor:SetAttribute("Usable", usable)
		if verb then
			obj.Verb = verb
			obj.Anchor:SetAttribute("Verb", verb)
		end
	end
end

local function eventFolder(zone: any, uid: string): Folder
	local parent: Instance = zone.Folder or workspace
	local holder = parent:FindFirstChild("Events")
	if not holder then
		holder = Instance.new("Folder")
		holder.Name = "Events"
		holder.Parent = parent
	end
	local f = Instance.new("Folder")
	f.Name = uid
	f.Parent = holder
	return f
end

-- A defended ward (Assault): a gilded obelisk with a floating crystal and an integrity bar.
local function buildWard(ev: any, at: Vector3, name: string, color: Color3): any
	local model = Instance.new("Model")
	model.Name = "Ward"
	part({ Name = "Base", Size = Vector3.new(7, 1.2, 7), CFrame = CFrame.new(at + Vector3.new(0, 0.6, 0)), Color = Color3.fromRGB(150, 116, 74), Material = Enum.Material.Sandstone }, model)
	part({ Name = "Obelisk", Size = Vector3.new(2.4, 9, 2.4), CFrame = CFrame.new(at + Vector3.new(0, 5.7, 0)), Color = Color3.fromRGB(196, 160, 104), Material = Enum.Material.Sandstone }, model)
	part({ Name = "Trim", Size = Vector3.new(2.7, 0.5, 2.7), CFrame = CFrame.new(at + Vector3.new(0, 9.6, 0)), Color = GOLD, Material = Enum.Material.Metal }, model)
	local crystal = part({ Name = "Crystal", Size = Vector3.new(2.2, 2.2, 2.2), CFrame = CFrame.new(at + Vector3.new(0, 12.4, 0)) * CFrame.Angles(math.rad(45), math.rad(35), math.rad(45)), Color = color, Material = Enum.Material.Neon }, model)
	light(crystal, color, 26, 2.2)
	sparkles(crystal, color, 6, 3, 0.5)
	model.PrimaryPart = crystal
	model.Parent = ev.Folder
	local _, label, fill = tag(crystal, name, color, 3)
	return { Model = model, Crystal = crystal, Label = label, Fill = fill, Position = at }
end

-- The caravan: a gilded cart under a red awning, glowing cargo.
local function buildCart(ev: any, at: Vector3): any
	local model = Instance.new("Model")
	model.Name = "Caravan"
	local wood = Color3.fromRGB(110, 74, 44)
	local bed = part({ Name = "Bed", Size = Vector3.new(6, 1.2, 10), CFrame = CFrame.new(at + Vector3.new(0, 2.6, 0)), Color = wood, Material = Enum.Material.Wood }, model)
	for _, x in { -3.3, 3.3 } do
		for _, z in { -3.2, 3.2 } do
			part({ Name = "Wheel", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.8, 3.4, 3.4), CFrame = CFrame.new(at + Vector3.new(x, 1.7, z)), Color = Color3.fromRGB(70, 46, 28), Material = Enum.Material.Wood }, model)
		end
	end
	for i, z in { -3, 0, 3 } do
		local h = if i == 2 then 2.2 else 1.6
		part({ Name = "Chest", Size = Vector3.new(4.2, h, 2.4), CFrame = CFrame.new(at + Vector3.new(0, 3.2 + h / 2, z)), Color = if i == 2 then Color3.fromRGB(120, 40, 34) else Color3.fromRGB(150, 104, 56), Material = Enum.Material.Wood }, model)
		part({ Name = "Band", Size = Vector3.new(4.4, 0.3, 2.6), CFrame = CFrame.new(at + Vector3.new(0, 3.2 + h * 0.6, z)), Color = GOLD, Material = Enum.Material.Metal }, model)
	end
	local glow = part({ Name = "Gold", Size = Vector3.new(2.6, 0.8, 1.6), CFrame = CFrame.new(at + Vector3.new(0, 5.9, 0)), Color = Color3.fromRGB(255, 210, 90), Material = Enum.Material.Neon }, model)
	light(glow, Color3.fromRGB(255, 200, 90), 22, 2.4)
	sparkles(glow, Color3.fromRGB(255, 214, 110), 5, 2, 0.35)
	for _, x in { -2.8, 2.8 } do
		for _, z in { -4.4, 4.4 } do
			part({ Name = "Post", Size = Vector3.new(0.35, 4.4, 0.35), CFrame = CFrame.new(at + Vector3.new(x, 5.4, z)), Color = wood, Material = Enum.Material.Wood }, model)
		end
	end
	part({ Name = "Awning", Size = Vector3.new(6.6, 0.3, 10.2), CFrame = CFrame.new(at + Vector3.new(0, 7.7, 0)), Color = Color3.fromRGB(168, 46, 38), Material = Enum.Material.Fabric }, model)
	part({ Name = "Pennant", Size = Vector3.new(0.2, 1.6, 2.4), CFrame = CFrame.new(at + Vector3.new(0, 8.9, -4.6)), Color = GOLD, Material = Enum.Material.Fabric }, model)
	model.PrimaryPart = bed
	model.Parent = ev.Folder
	local _, label, fill = tag(bed, "The Golden Caravan", GOLD, 8)
	return { Model = model, Label = label, Fill = fill }
end

local LANTERN_LIT = Color3.fromRGB(255, 176, 96)
local LANTERN_DARK = Color3.fromRGB(64, 52, 58)

local function buildLantern(ev: any, at: Vector3, index: number): any
	local model = Instance.new("Model")
	model.Name = "Lantern" .. index
	part({ Name = "Base", Size = Vector3.new(3, 1, 3), CFrame = CFrame.new(at + Vector3.new(0, 0.5, 0)), Color = Color3.fromRGB(110, 110, 104), Material = Enum.Material.Slate }, model)
	part({ Name = "Post", Size = Vector3.new(0.8, 8, 0.8), CFrame = CFrame.new(at + Vector3.new(0, 5, 0)), Color = Color3.fromRGB(150, 44, 34), Material = Enum.Material.Wood }, model)
	part({ Name = "Arm", Size = Vector3.new(0.5, 0.5, 3.4), CFrame = CFrame.new(at + Vector3.new(0, 8.6, -1.3)), Color = Color3.fromRGB(34, 28, 30), Material = Enum.Material.Wood }, model)
	local paper = part({
		Name = "Paper",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(2.8, 2.4, 2.4),
		CFrame = CFrame.new(at + Vector3.new(0, 6.6, -2.6)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = LANTERN_DARK,
		Material = Enum.Material.SmoothPlastic,
	}, model)
	part({ Name = "Cap", Size = Vector3.new(2.6, 0.35, 2.6), CFrame = CFrame.new(at + Vector3.new(0, 8.1, -2.6)), Color = Color3.fromRGB(34, 28, 30), Material = Enum.Material.Wood }, model)
	local glow = light(paper, LANTERN_LIT, 24, 2.6)
	glow.Enabled = false
	local embers = sparkles(paper, LANTERN_LIT, 4, 2, 0.3)
	embers.Enabled = false
	model.PrimaryPart = paper
	model.Parent = ev.Folder
	return { Model = model, Paper = paper, Light = glow, Embers = embers, Lit = false, Snuff = 0 }
end

local function setLantern(obj: any, lit: boolean)
	obj.Lit = lit
	obj.Snuff = 0
	obj.Paper.Material = if lit then Enum.Material.Neon else Enum.Material.SmoothPlastic
	obj.Paper.Color = if lit then LANTERN_LIT else LANTERN_DARK
	obj.Light.Enabled = lit
	obj.Light.Brightness = 2.6
	obj.Embers.Enabled = lit
end

local RIFT_COLOR = Color3.fromRGB(110, 255, 226)

local function buildRift(ev: any, at: Vector3, index: number): any
	local model = Instance.new("Model")
	model.Name = "Rift" .. index
	part({ Name = "Scar", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 12, 12), CFrame = CFrame.new(at + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color = Color3.fromRGB(14, 20, 24), Material = Enum.Material.Slate }, model)
	local yaw = CFrame.Angles(0, rng:NextNumber(0, math.pi), 0)
	local outer = part({ Name = "Tear", Size = Vector3.new(1, 1, 1), CFrame = CFrame.new(at + Vector3.new(0, 7, 0)) * yaw, Color = RIFT_COLOR, Material = Enum.Material.Neon, Transparency = 0.15 }, model)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Scale = Vector3.new(0.6, 12, 7)
	mesh.Parent = outer
	local inner = part({ Name = "Void", Size = Vector3.new(1, 1, 1), CFrame = CFrame.new(at + Vector3.new(0, 7, 0)) * yaw, Color = Color3.fromRGB(6, 26, 30), Material = Enum.Material.SmoothPlastic }, model)
	local innerMesh = Instance.new("SpecialMesh")
	innerMesh.MeshType = Enum.MeshType.Sphere
	innerMesh.Scale = Vector3.new(0.8, 10, 5.4)
	innerMesh.Parent = inner
	local glow = light(outer, RIFT_COLOR, 26, 2.4)
	local wisps = sparkles(outer, RIFT_COLOR, 10, 5, 0.8)
	model.PrimaryPart = outer
	model.Parent = ev.Folder
	local _, label, fill = tag(outer, "Soul Rift", RIFT_COLOR, 7.5)
	setFill(fill, 0)
	return { Model = model, Outer = outer, Mesh = mesh, InnerMesh = innerMesh, Light = glow, Wisps = wisps, Label = label, Fill = fill, Seal = 0, Closed = false, Mobs = {}, NextSpawn = 0 }
end

local STAR_COLOR = Color3.fromRGB(255, 230, 160)

local function buildStar(ev: any, at: Vector3): any
	local model = Instance.new("Model")
	model.Name = "FallenStar"
	-- the crater: tilted dark rocks round glowing cracks
	for i = 1, 9 do
		local angle = (i / 9) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local r = 9 + rng:NextNumber(-1, 1.5)
		local p = at + Vector3.new(math.cos(angle) * r, 0.8, math.sin(angle) * r)
		part({
			Name = "Rock",
			Size = Vector3.new(rng:NextNumber(3, 5), rng:NextNumber(1.6, 3), rng:NextNumber(2.4, 4)),
			CFrame = CFrame.lookAt(p, at + Vector3.new(0, 6, 0)) * CFrame.Angles(math.rad(-25), 0, 0),
			Color = Color3.fromRGB(46, 36, 34),
			Material = Enum.Material.Basalt,
		}, model)
	end
	for i = 1, 6 do
		local angle = (i / 6) * math.pi * 2
		local dir = Vector3.new(math.cos(angle), 0, math.sin(angle))
		part({ Name = "Crack", Size = Vector3.new(0.5, 0.15, 7), CFrame = CFrame.lookAt(at + dir * 5 + Vector3.new(0, 0.12, 0), at + dir * 10 + Vector3.new(0, 0.12, 0)), Color = Color3.fromRGB(255, 140, 50), Material = Enum.Material.Neon }, model)
	end
	local core = part({ Name = "Core", Shape = Enum.PartType.Ball, Size = Vector3.new(6, 6, 6), CFrame = CFrame.new(at + Vector3.new(0, 3.4, 0)), Color = STAR_COLOR, Material = Enum.Material.Neon }, model)
	for i = 1, 6 do
		local rot = CFrame.Angles(rng:NextNumber(0, math.pi * 2), rng:NextNumber(0, math.pi * 2), 0)
		part({ Name = "Spike", Size = Vector3.new(0.9, 0.9, 5.5), CFrame = CFrame.new(core.Position) * rot, Color = Color3.fromRGB(255, 214, 110), Material = Enum.Material.Neon }, model)
	end
	local shell = part({ Name = "Shell", Shape = Enum.PartType.Ball, Size = Vector3.new(9, 9, 9), CFrame = core.CFrame, Color = Color3.fromRGB(255, 190, 90), Material = Enum.Material.ForceField, Transparency = 0.1 }, model)
	local glow = light(core, Color3.fromRGB(255, 210, 120), 36, 3)
	sparkles(core, STAR_COLOR, 14, 7, 0.7)
	model.PrimaryPart = core
	model.Parent = ev.Folder
	local _, label, fill = tag(core, "Fallen Star", GOLD, 6.5)
	setFill(fill, 0)
	return { Model = model, Core = core, Shell = shell, Light = glow, Label = label, Fill = fill, Cracks = 0 }
end

-- A short visual burst (no damage, no force).
local function burst(at: Vector3, radius: number)
	local e = Instance.new("Explosion")
	e.Position = at
	e.BlastRadius = radius
	e.BlastPressure = 0
	e.DestroyJointRadiusPercent = 0
	e.ExplosionType = Enum.ExplosionType.NoCraters
	e.Parent = workspace
	Debris:AddItem(e, 2)
end

local function shards(at: Vector3, color: Color3, count: number)
	for _ = 1, count do
		local p = part({ Name = "Shard", Size = Vector3.new(0.6, 0.6, 1.6), CFrame = CFrame.new(at), Color = color, Material = Enum.Material.Neon }, workspace)
		p.Anchored = false
		p.AssemblyLinearVelocity = Vector3.new(rng:NextNumber(-30, 30), rng:NextNumber(30, 60), rng:NextNumber(-30, 30))
		p.AssemblyAngularVelocity = Vector3.new(rng:NextNumber(-10, 10), rng:NextNumber(-10, 10), rng:NextNumber(-10, 10))
		Debris:AddItem(p, 1.4)
	end
end

----------------------------------------------------------------------------------------------------
-- Event mobs
----------------------------------------------------------------------------------------------------

local function liveMobs(ev: any): { Model }
	local list = {}
	for model in ev.Mobs do
		if model.Parent and CombatService.IsAlive(model) then
			table.insert(list, model)
		end
	end
	return list
end

local function mobPosition(model: Model): Vector3?
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

-- opts: { Level?, Elite?, HealthMult?, March?, Home?, Leash? = { Center, Radius } }
local function spawnMob(ev: any, mobId: string?, position: Vector3, opts: any?): Model?
	local mobs = getMobs()
	if not mobs or type(mobs.Spawn) ~= "function" or not mobId then
		return nil
	end
	if not (MobsData and MobsData.Defs and MobsData.Defs[mobId]) then
		warnOnce("mob:" .. mobId, `unknown mob {mobId} in {ev.Def.Id}`)
		return nil
	end
	local o = opts or {}
	local zone = ev.Zone
	local levels = ev.Def.Level or { zone.LevelMin, zone.LevelMax }
	local level = o.Level or rng:NextInteger(levels[1], math.max(levels[2], levels[1]))
	local power = Leveling.MobPower(level)
	local healthPower, damagePower = power, power
	if type(Leveling.MobHealthMult) == "function" then
		healthPower = Leveling.MobHealthMult(level, mobId)
		damagePower = Leveling.MobDamageMult(level, mobId)
	end
	local ok, model = pcall(mobs.Spawn, mobId, position, {
		Region = zone.Region,
		Level = level,
		World = true,
		Leash = o.Leash or { Center = ev.Center, Radius = ev.Radius + 60 },
		SafeZones = zone.SafeZones,
		HealthMult = healthPower * (o.HealthMult or 1),
		DamageMult = damagePower,
		Elite = o.Elite,
		March = o.March == true,
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("spawn:" .. mobId, `spawning {mobId} failed: {model}`)
		return nil
	end
	model:SetAttribute("EventUid", ev.Uid)
	model:SetAttribute("ZoneId", zone.Id)
	if typeof(o.Home) == "Vector3" and type(mobs.SetHome) == "function" then
		pcall(mobs.SetHome, model, o.Home)
	end
	ev.Mobs[model] = true
	mobEvent[model] = ev
	model.Destroying:Connect(function()
		ev.Mobs[model] = nil
		if mobEvent[model] == ev then
			mobEvent[model] = nil
		end
	end)
	return model
end

local function setHome(model: Model, home: Vector3, leashCenter: Vector3?, leashRadius: number?)
	local mobs = getMobs()
	if mobs and type(mobs.SetHome) == "function" then
		pcall(mobs.SetHome, model, home, leashCenter, leashRadius)
	end
end

local function despawnMobs(ev: any)
	local mobs = getMobs()
	local list = {}
	for model in ev.Mobs do
		table.insert(list, model)
	end
	for _, model in list do
		ev.Mobs[model] = nil
		mobEvent[model] = nil
		if model.Parent then
			if mobs and type(mobs.Despawn) == "function" then
				pcall(mobs.Despawn, model)
			else
				model:Destroy()
			end
		end
	end
end

-- A named foe: golden nameplate (client: tag NAMED_TAG + EventNamed / EventTitle), a map marker, the boss-share score.
local function markNamed(model: Model, named: any)
	model:SetAttribute("EventNamed", named.Name)
	model:SetAttribute("EventTitle", named.Title)
	model.Name = named.Name
	CollectionService:AddTag(model, NAMED_TAG)
end

-- Spawns `count` raiders round `from` (world) with the pool `pool`, marching to `home`.
local function spawnPack(ev: any, pool: any, count: number, from: Vector3, spread: number, eliteChance: number?, home: Vector3?, leash: any?, march: boolean?): { Model }
	local out = {}
	for _ = 1, count do
		if #liveMobs(ev) >= MAX_EVENT_MOBS then
			break
		end
		local mobId = pickWeighted(pool)
		local def = MobsData and MobsData.Defs and mobId and MobsData.Defs[mobId]
		local radius = (def and def.Radius or 1.5) + 0.6
		local spot = freeSpot(ev.Zone, from, spread, radius)
		local elite = if rng:NextNumber() < (eliteChance or 0) then randomAffix() else nil
		local model = spawnMob(ev, mobId, spot, { Elite = elite, March = march ~= false, Home = home, Leash = leash })
		if model then
			table.insert(out, model)
		end
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Event kinds
----------------------------------------------------------------------------------------------------

local Kinds: { [string]: any } = {}
local finish: (ev: any, success: boolean, text: string?) -> ()

-- Assault: defend a ward from marching waves, then slay the captain.
Kinds.Assault = {
	Setup = function(ev: any)
		local def = ev.Def
		local zone = ev.Zone
		local target = floorAt(zone, toWorld(zone, def.Target))
		local spawns = {}
		local far = 0
		for _, s in def.Spawns or {} do
			local p = toWorld(zone, s)
			table.insert(spawns, p)
			far = math.max(far, flat(p - target).Magnitude)
		end
		ev.S = { Target = target, Spawns = spawns, LeashRadius = far + 50, Integrity = 1, NextWave = 0, WaveEnd = 0, CaptainAt = 0, Kills = 0 }
		ev.S.Ward = buildWard(ev, target, def.TargetName and string.upper(string.sub(def.TargetName, 1, 1)) .. string.sub(def.TargetName, 2) or "The Ward", GOLD)
		ev.Markers = { { Id = "target", Kind = "Event", Position = target, Label = def.TargetName or def.Name } }
	end,
	Begin = function(ev: any)
		local def = ev.Def
		local t = os.clock()
		ev.S.NextWave = t + 2
		ev.S.WaveEnd = t + (def.WaveTime or 120)
		ev.S.CaptainAt = t + ((def.Captain and def.Captain.At) or def.WaveTime or 120)
	end,
	Tick = function(ev: any, dt: number)
		local def, s = ev.Def, ev.S
		local t = os.clock()
		local waves = def.Waves or {}
		if t >= s.NextWave and t < s.WaveEnd then
			s.NextWave = t + (waves.Every or 20)
			local count = rng:NextInteger(waves.Count and waves.Count[1] or 3, waves.Count and waves.Count[2] or 4) + (waves.PerPlayer or 0) * (heroCount(ev) - 1)
			count = math.min(count, waves.Max or 9)
			local from = s.Spawns[rng:NextInteger(1, math.max(#s.Spawns, 1))] or s.Target
			spawnPack(ev, waves.Mobs, count, from, 14, waves.EliteChance, s.Target, { Center = s.Target, Radius = s.LeashRadius }, true)
		end
		-- the captain
		local cap = def.Captain
		if cap and not s.Captain and t >= s.CaptainAt then
			local from = s.Spawns[rng:NextInteger(1, math.max(#s.Spawns, 1))] or s.Target
			local model = spawnMob(ev, cap.MobId, freeSpot(ev.Zone, from, 8, 3), {
				Level = cap.Level,
				Elite = cap.Elite,
				HealthMult = cap.HealthMult or 2,
				March = true,
				Home = s.Target,
				Leash = { Center = s.Target, Radius = s.LeashRadius },
			})
			if model then
				markNamed(model, cap)
				s.Captain = model
				s.CaptainDeadline = t + (def.CaptainTime or 120)
				ev.Objective = `Slay {cap.Name}, {cap.Title}`
				fireZone(ev.ZoneId, "WorldEventAnnounce", { Title = `{cap.Name} has come`, Subtitle = cap.Title, Kind = "Named", ZoneId = ev.ZoneId, Uid = ev.Uid })
			else
				s.CaptainAt = t + 5
			end
		end
		-- raiders at the ward wear it down
		local drain = 0
		for _, model in liveMobs(ev) do
			local p = mobPosition(model)
			if p and flat(p - s.Target).Magnitude <= (def.DrainRadius or 20) then
				drain += (def.DrainPerMob or 0.01) * (if model:GetAttribute("Elite") then (def.EliteDrain or 2) else 1)
			end
		end
		s.Integrity = math.max(s.Integrity - drain * dt, 0)
		setFill(s.Ward.Fill, s.Integrity)
		if s.Ward.Crystal then
			s.Ward.Crystal.Color = GOLD:Lerp(Color3.fromRGB(255, 70, 50), 1 - s.Integrity)
		end
		ev.Bar2 = s.Integrity
		ev.Bar2Label = def.TargetName and string.upper(string.sub(def.TargetName, 1, 1)) .. string.sub(def.TargetName, 2) or "Ward"
		if s.Integrity <= 0 then
			finish(ev, false, `{ev.Bar2Label} has fallen.`)
			return
		end
		if s.Captain then
			if s.Captain.Parent and CombatService.IsAlive(s.Captain) then
				local health = s.Captain:GetAttribute("Health") or 0
				local maxHealth = math.max(s.Captain:GetAttribute("MaxHealth") or 1, 1)
				ev.Progress = health / maxHealth
				ev.ProgressText = `{cap.Name} {math.ceil(ev.Progress * 100)}%`
				local p = mobPosition(s.Captain)
				ev.Markers[2] = if p then { Id = "captain", Kind = "EventElite", Position = p, Label = cap.Name } else nil
				if t >= s.CaptainDeadline then
					finish(ev, false, `{cap.Name} withdrew with the spoils.`)
				end
			end
		else
			local total = math.max(s.CaptainAt - ev.ActiveAt, 1)
			ev.Progress = math.clamp((t - ev.ActiveAt) / total, 0, 1)
			ev.ProgressText = if cap then `Hold until {cap.Name} arrives: {clock(s.CaptainAt - t)}` else `Raiders slain: {s.Kills}`
		end
	end,
	MobDied = function(ev: any, model: Model)
		ev.S.Kills += 1
		if model == ev.S.Captain then
			finish(ev, true, `{ev.Def.Captain.Name} is slain! {ev.Bar2Label or "The ward"} stands.`)
		end
	end,
}

-- Escort: the caravan rolls while escorted and unthreatened; ambushes chase it.
local function pathPoint(s: any, distance: number): (Vector3, Vector3)
	local d = math.clamp(distance, 0, s.Total)
	for i = 1, #s.Path - 1 do
		local seg = s.Lengths[i]
		if d <= seg or i == #s.Path - 1 then
			local a, b = s.Path[i], s.Path[i + 1]
			local dir = flat(b - a)
			local f = if seg > 0 then math.clamp(d / seg, 0, 1) else 0
			return a:Lerp(b, f), if dir.Magnitude > 0.01 then dir.Unit else Vector3.zAxis
		end
		d -= seg
	end
	return s.Path[#s.Path], Vector3.zAxis
end

Kinds.Escort = {
	Setup = function(ev: any)
		local def = ev.Def
		local zone = ev.Zone
		local path, lengths, total = {}, {}, 0
		for _, p in def.Path or {} do
			table.insert(path, floorAt(zone, toWorld(zone, p)))
		end
		for i = 1, #path - 1 do
			local l = flat(path[i + 1] - path[i]).Magnitude
			lengths[i] = l
			total += l
		end
		ev.S = { Path = path, Lengths = lengths, Total = math.max(total, 1), Dist = 0, Health = 1, Ambush = 1, Moving = false, HomeClock = 0 }
		local start, dir = pathPoint(ev.S, 0)
		ev.S.Cart = buildCart(ev, start)
		ev.S.Cart.Model:PivotTo(CFrame.lookAt(start, start + dir))
		ev.Center = start
		ev.Markers = {
			{ Id = "cart", Kind = "Event", Position = start, Label = "Caravan" },
			{ Id = "goal", Kind = "Event", Position = path[#path], Label = "Destination" },
		}
	end,
	Step = function(ev: any, dt: number)
		local s = ev.S
		if not s.Moving then
			return
		end
		s.Dist = math.min(s.Dist + (ev.Def.Speed or 6) * dt, s.Total)
		local p, dir = pathPoint(s, s.Dist)
		local cf = CFrame.lookAt(p, p + dir)
		local current = s.Cart.Model:GetPivot()
		s.Cart.Model:PivotTo(current:Lerp(cf, math.clamp(dt * 8, 0, 1)))
	end,
	Tick = function(ev: any, dt: number)
		local def, s = ev.Def, ev.S
		local cartPos = pathPoint(s, s.Dist)
		ev.Center = cartPos
		ev.Markers[1].Position = cartPos
		local escorts = 0
		for _, player in playersInZone(ev.ZoneId) do
			local root = rootOf(player)
			if root and flat(root.Position - cartPos).Magnitude <= (def.EscortRange or 30) then
				escorts += 1
			end
		end
		local threatened, drain = false, 0
		local mobs = liveMobs(ev)
		for _, model in mobs do
			local p = mobPosition(model)
			if p then
				local d = flat(p - cartPos).Magnitude
				if d <= (def.HaltRadius or 16) then
					threatened = true
				end
				if d <= (def.DrainRadius or 14) then
					drain += (def.DrainPerMob or 0.015) * (if model:GetAttribute("Elite") then 2 else 1)
				end
			end
		end
		s.Moving = escorts > 0 and not threatened
		s.Health = math.max(s.Health - drain * dt, 0)
		setFill(s.Cart.Fill, s.Health)
		-- raiders chase the cart
		s.HomeClock += dt
		if s.HomeClock >= 0.5 then
			s.HomeClock = 0
			for _, model in mobs do
				setHome(model, cartPos, cartPos, 90)
			end
		end
		-- ambushes
		local ambush = def.Ambushes and def.Ambushes[s.Ambush]
		if ambush and s.Dist / s.Total >= (ambush.At or 0) then
			s.Ambush += 1
			local ahead, dir = pathPoint(s, s.Dist + 45)
			local side = Vector3.new(-dir.Z, 0, dir.X) * (if rng:NextNumber() < 0.5 then -1 else 1)
			local count = (ambush.Count or 3) + (def.AmbushPerPlayer or 0) * (heroCount(ev) - 1)
			spawnPack(ev, def.Mobs, math.min(count, 9), ahead + side * 24, 10, def.EliteChance, cartPos, { Center = cartPos, Radius = 90 }, true)
			toastZone(ev.ZoneId, "Raiders ambush the caravan!", "Warn")
		end
		ev.Progress = s.Dist / s.Total
		ev.ProgressText = `Journey {math.floor(ev.Progress * 100)}%`
		ev.Bar2 = s.Health
		ev.Bar2Label = "Caravan"
		ev.Objective = if threatened then "The caravan is under attack!"
			elseif escorts == 0 then "The caravan waits for an escort"
			else def.Objective
		s.Cart.Label.Text = if threatened then "Under attack!" elseif escorts == 0 then "Waiting for an escort" else "The Golden Caravan"
		if s.Health <= 0 then
			finish(ev, false, "The caravan was plundered.")
		elseif s.Dist >= s.Total then
			ev.RewardScale = (def.RewardScale or 1) * math.max(s.Health, def.MinRewardScale or 0.3)
			finish(ev, true, `The caravan arrived with {math.ceil(s.Health * 100)}% of its cargo.`)
		end
	end,
}

-- Fallen Star: a meteor lands on a camp; starborn pour out; crack it open.
Kinds.FallenStar = {
	Setup = function(ev: any)
		local def = ev.Def
		local zone = ev.Zone
		local sites = {}
		for _, campId in def.Sites or {} do
			if zone.Camps and zone.Camps[campId] then
				table.insert(sites, zone.Camps[campId])
			end
		end
		if #sites == 0 then
			for _, camp in zone.CampList or {} do
				table.insert(sites, camp)
			end
		end
		local camp = sites[rng:NextInteger(1, math.max(#sites, 1))]
		local center = if camp then camp.Center else zone.Region.Center
		local site = freeSpot(zone, center, 18, 7)
		ev.Center = site
		ev.S = { Site = site, Stage = "Falling", Wave = 0, NextWave = 0, CampName = camp and camp.Name or zone.Name, Cracked = {} }
		ev.Objective = `A star is falling on {ev.S.CampName}!`
		ev.Markers = { { Id = "star", Kind = "Event", Position = site, Label = "Fallen Star" } }
	end,
	Begin = function(ev: any)
		local s = ev.S
		local site = s.Site
		local meteor = part({ Name = "Meteor", Shape = Enum.PartType.Ball, Size = Vector3.new(7, 7, 7), CFrame = CFrame.new(site + Vector3.new(-90, 220, 70)), Color = STAR_COLOR, Material = Enum.Material.Neon }, ev.Folder)
		local fire = Instance.new("Fire")
		fire.Size = 16
		fire.Heat = 0
		fire.Color = Color3.fromRGB(255, 170, 70)
		fire.SecondaryColor = Color3.fromRGB(255, 240, 200)
		fire.Parent = meteor
		light(meteor, STAR_COLOR, 60, 4)
		TweenService:Create(meteor, TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { CFrame = CFrame.new(site + Vector3.new(0, 3, 0)) }):Play()
		ev.Objective = "Slay the starborn"
		task.delay(1.5, function()
			if meteor.Parent then
				meteor:Destroy()
			end
			if ev.Phase ~= "Active" then
				return
			end
			burst(site + Vector3.new(0, 2, 0), 18)
			shards(site + Vector3.new(0, 3, 0), STAR_COLOR, 10)
			s.Star = buildStar(ev, site)
			s.Stage = "Waves"
			s.NextWave = os.clock() + 1.5
		end)
	end,
	Tick = function(ev: any, _dt: number)
		local def, s = ev.Def, ev.S
		local t = os.clock()
		local total = def.WaveCount or 3
		if s.Stage == "Waves" then
			local alive = #liveMobs(ev)
			if s.Wave < total and (t >= s.NextWave or (alive == 0 and t >= s.NextWave - (def.WaveEvery or 30) + 4)) then
				s.Wave += 1
				s.NextWave = t + (def.WaveEvery or 30)
				local w = def.StarWaves or {}
				local count = rng:NextInteger(w.Count and w.Count[1] or 3, w.Count and w.Count[2] or 4) + (w.PerPlayer or 0) * (heroCount(ev) - 1)
				spawnPack(ev, w.Mobs, math.min(count, w.Max or 8), s.Site, 12, w.EliteChance, s.Site, { Center = s.Site, Radius = ev.Radius + 30 }, false)
				if s.Star then
					burst(s.Site + Vector3.new(0, 4, 0), 6)
				end
				alive = #liveMobs(ev)
			end
			local cleared = if alive > 0 then s.Wave - 1 else s.Wave
			ev.Progress = cleared / total
			ev.ProgressText = `Starborn waves {cleared}/{total}`
			if s.Wave >= total and alive == 0 then
				s.Stage = "Crack"
				s.Needed = (def.Cracks or 10) + (def.CracksPerPlayer or 2) * (heroCount(ev) - 1)
				if s.Star then
					s.Star.Shell:Destroy()
					local obj = addObject(ev, "star", s.Star.Core, "Crack the Fallen Star", 13, {})
					setUsable(obj, true)
				end
				ev.Objective = "Crack the fallen star open"
			end
		elseif s.Stage == "Crack" then
			local cracks = s.Star and s.Star.Cracks or 0
			ev.Progress = cracks / math.max(s.Needed or 1, 1)
			ev.ProgressText = `Star cracked {math.floor(ev.Progress * 100)}%`
		else
			ev.Progress = 0
			ev.ProgressText = "Impact!"
		end
	end,
	Interact = function(ev: any, player: Player, obj: any)
		local s = ev.S
		if s.Stage ~= "Crack" or not s.Star then
			return
		end
		local t = os.clock()
		if t - (s.Cracked[player] or 0) < (ev.Def.CrackCooldown or 0.9) then
			return
		end
		s.Cracked[player] = t
		s.Star.Cracks += 1
		addScore(ev, player, Points.Objective * 0.6)
		setFill(s.Star.Fill, s.Star.Cracks / s.Needed)
		local core = s.Star.Core
		core.Size = Vector3.new(7.2, 7.2, 7.2)
		TweenService:Create(core, TweenInfo.new(0.25), { Size = Vector3.new(6, 6, 6) }):Play()
		shards(core.Position, STAR_COLOR, 2)
		if s.Star.Cracks >= s.Needed then
			setUsable(obj, false)
			burst(core.Position, 14)
			shards(core.Position, STAR_COLOR, 18)
			s.Star.Model:Destroy()
			s.Stage = "Done"
			finish(ev, true, "The star bursts open, scattering its treasure!")
		end
	end,
}

-- Lanterns: light them all while spirits snuff them out.
Kinds.Lanterns = {
	Setup = function(ev: any)
		local def = ev.Def
		local zone = ev.Zone
		ev.S = { Lanterns = {}, NextSpirits = 0 }
		for i, p in def.Lanterns or {} do
			local at = freeSpot(zone, floorAt(zone, toWorld(zone, p)), 8, 2.5)
			local l = buildLantern(ev, at, i)
			local obj = addObject(ev, "lantern" .. i, l.Paper, "Light the lantern", 11, l)
			obj.Position = at
			table.insert(ev.S.Lanterns, obj)
		end
		ev.Markers = {}
	end,
	Begin = function(ev: any)
		for _, obj in ev.S.Lanterns do
			setUsable(obj, true)
		end
		ev.S.NextSpirits = os.clock() + (ev.Def.SpiritEvery or 28)
	end,
	Tick = function(ev: any, dt: number)
		local def, s = ev.Def, ev.S
		local t = os.clock()
		local mobs = liveMobs(ev)
		local lit = 0
		local markers = {}
		for i, obj in s.Lanterns do
			if obj.Lit then
				local near = false
				for _, model in mobs do
					local p = mobPosition(model)
					if p and flat(p - obj.Position).Magnitude <= (def.SnuffRadius or 9) then
						near = true
						break
					end
				end
				obj.Snuff = if near then obj.Snuff + dt else math.max(obj.Snuff - dt * 0.5, 0)
				obj.Light.Brightness = if near then 1 + math.abs(math.sin(t * 9)) * 2 else 2.6
				if obj.Snuff >= (def.SnuffTime or 5) then
					setLantern(obj, false)
					setUsable(obj, true)
					toastZone(ev.ZoneId, "A spirit snuffed out a lantern!", "Warn")
				else
					lit += 1
				end
			end
			if not obj.Lit then
				table.insert(markers, { Id = "lantern" .. i, Kind = "Event", Position = obj.Position, Label = "Lantern" })
			end
		end
		ev.Markers = markers
		-- more spirits drift in
		if t >= s.NextSpirits then
			s.NextSpirits = t + (def.SpiritEvery or 28)
			local targets = {}
			for _, obj in s.Lanterns do
				if obj.Lit then
					table.insert(targets, obj)
				end
			end
			local target = targets[rng:NextInteger(1, math.max(#targets, 1))] or s.Lanterns[rng:NextInteger(1, #s.Lanterns)]
			if target then
				local angle = rng:NextNumber(0, math.pi * 2)
				local from = target.Position + Vector3.new(math.cos(angle) * 34, 0, math.sin(angle) * 34)
				spawnPack(ev, def.Mobs, (def.SpiritsPerLight or 2), from, 8, def.EliteChance, target.Position, { Center = target.Position, Radius = 70 }, true)
			end
		end
		ev.Progress = lit / math.max(#s.Lanterns, 1)
		ev.ProgressText = `Lanterns lit {lit}/{#s.Lanterns}`
		if lit >= #s.Lanterns and #s.Lanterns > 0 then
			finish(ev, true, "Every lantern burns: the festival lights guide the dead home.")
		end
	end,
	Interact = function(ev: any, player: Player, obj: any)
		if obj.Lit then
			return
		end
		setLantern(obj, true)
		setUsable(obj, false)
		addScore(ev, player, Points.Objective)
		local def = ev.Def
		local angle = rng:NextNumber(0, math.pi * 2)
		local from = obj.Position + Vector3.new(math.cos(angle) * 28, 0, math.sin(angle) * 28)
		local count = (def.SpiritsPerLight or 2) + (def.SpiritsPerPlayer or 0) * math.max(heroCount(ev) - 2, 0)
		spawnPack(ev, def.Mobs, math.min(count, 5), from, 8, def.EliteChance, obj.Position, { Center = obj.Position, Radius = 70 }, true)
	end,
}

-- Rifts: seal them before the tide fills.
Kinds.Rifts = {
	Setup = function(ev: any)
		local def = ev.Def
		local zone = ev.Zone
		ev.S = { Rifts = {}, Tide = 0 }
		for i, p in def.Rifts or {} do
			local at = freeSpot(zone, floorAt(zone, toWorld(zone, p)), 14, 4)
			local r = buildRift(ev, at, i)
			local obj = addObject(ev, "rift" .. i, r.Outer, "Seal the rift", 12, r)
			obj.Position = at
			table.insert(ev.S.Rifts, obj)
		end
		ev.Markers = {}
	end,
	Begin = function(ev: any)
		local t = os.clock()
		for _, obj in ev.S.Rifts do
			setUsable(obj, true)
			obj.NextSpawn = t + rng:NextNumber(1, 5)
		end
	end,
	Tick = function(ev: any, dt: number)
		local def, s = ev.Def, ev.S
		local t = os.clock()
		local open, sealed = 0, 0
		local markers = {}
		for i, obj in s.Rifts do
			if obj.Closed then
				sealed += 1
				continue
			end
			open += 1
			table.insert(markers, { Id = "rift" .. i, Kind = "Event", Position = obj.Position, Label = "Soul Rift" })
			local alive = 0
			for model in obj.Mobs do
				if model.Parent and CombatService.IsAlive(model) then
					alive += 1
				else
					obj.Mobs[model] = nil
				end
			end
			if t >= obj.NextSpawn then
				obj.NextSpawn = t + (def.SpawnEvery or 16)
				local count = math.min(def.PerSpawn or 2, (def.MaxPerRift or 5) - alive)
				if count > 0 then
					for _, model in spawnPack(ev, def.RiftMobs, count, obj.Position, 7, def.EliteChance, obj.Position, { Center = obj.Position, Radius = 60 }, false) do
						obj.Mobs[model] = true
					end
				end
			end
		end
		ev.Markers = markers
		s.Tide = math.min(s.Tide + (def.TideRate or 0.0013) * open * dt, 1)
		ev.Progress = sealed / math.max(#s.Rifts, 1)
		ev.ProgressText = `Rifts sealed {sealed}/{#s.Rifts}`
		ev.Bar2 = 1 - s.Tide
		ev.Bar2Label = `Soul tide {math.floor(s.Tide * 100)}%`
		if sealed >= #s.Rifts and #s.Rifts > 0 then
			finish(ev, true, "Every rift is sealed. The Styx falls quiet.")
		elseif s.Tide >= 1 then
			finish(ev, false, "The soul tide drowned the fields.")
		end
	end,
	Interact = function(ev: any, player: Player, obj: any)
		if obj.Closed then
			return
		end
		local def = ev.Def
		for model in obj.Mobs do
			local p = model.Parent and CombatService.IsAlive(model) and mobPosition(model)
			if p and flat(p - obj.Position).Magnitude <= (def.SealBlockRadius or 18) then
				OnlineNet.Toast(player, "Slay the rift's spawn before sealing it.", "Warn")
				return
			end
		end
		local needed = (def.SealPresses or 4) + math.floor((heroCount(ev) - 1) / math.max(def.SealPerPlayers or 2, 1))
		obj.Seal += 1
		addScore(ev, player, Points.Objective * 0.75)
		local f = math.clamp(obj.Seal / needed, 0, 1)
		setFill(obj.Fill, f)
		obj.Mesh.Scale = Vector3.new(0.6, 12, 7) * (1 - f * 0.7)
		obj.InnerMesh.Scale = Vector3.new(0.8, 10, 5.4) * (1 - f * 0.7)
		if obj.Seal >= needed then
			obj.Closed = true
			setUsable(obj, false)
			obj.Label.Text = "Sealed"
			obj.Wisps.Enabled = false
			TweenService:Create(obj.Mesh, TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = Vector3.new(0.05, 0.05, 0.05) }):Play()
			TweenService:Create(obj.InnerMesh, TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = Vector3.new(0.05, 0.05, 0.05) }):Play()
			TweenService:Create(obj.Light, TweenInfo.new(0.8), { Brightness = 0 }):Play()
			burst(obj.Position + Vector3.new(0, 6, 0), 8)
			toastZone(ev.ZoneId, `{player.DisplayName} sealed a soul rift.`, "Info")
		end
	end,
}

-- Hunt: a named foe walks its route; kill it before it slips away.
Kinds.Hunt = {
	Setup = function(ev: any)
		local def = ev.Def
		local zone = ev.Zone
		local route = {}
		for _, stop in def.Route or {} do
			if type(stop) == "string" then
				local camp = zone.Camps and zone.Camps[stop]
				if camp then
					table.insert(route, camp.Center)
				end
			else
				table.insert(route, floorAt(zone, toWorld(zone, stop)))
			end
		end
		if #route == 0 then
			table.insert(route, zone.Region.Center)
		end
		ev.S = { Route = route, Stop = 1, HurtAt = 0, NextAdds = 0, HomeClock = 0 }
		ev.Center = route[1]
		ev.Markers = { { Id = "named", Kind = "EventElite", Position = route[1], Label = def.Named and def.Named.Name or def.Name } }
	end,
	Begin = function(ev: any)
		local def, s = ev.Def, ev.S
		local named = def.Named
		local zone = ev.Zone
		local model = named and spawnMob(ev, named.MobId, freeSpot(zone, s.Route[1], 10, 3), {
			Level = named.Level,
			Elite = named.Elite,
			HealthMult = named.HealthMult or 2.5,
			March = true,
			Home = s.Route[math.min(2, #s.Route)],
			Leash = { Center = zone.Region.Center, Radius = 1200 },
		})
		if not model then
			finish(ev, false, "The quarry never showed.")
			return
		end
		markNamed(model, named)
		s.Named = model
		s.Stop = math.min(2, #s.Route)
		s.NextAdds = os.clock() + ((def.Adds and def.Adds.Every) or 1e9)
	end,
	Tick = function(ev: any, dt: number)
		local def, s = ev.Def, ev.S
		local model = s.Named
		if not model or not model.Parent then
			return
		end
		local t = os.clock()
		local p = mobPosition(model)
		if p then
			ev.Center = p
			ev.Markers[1].Position = p
			-- walk on to the next stop when it is unbothered and has arrived
			local stop = s.Route[s.Stop]
			if stop and t - s.HurtAt > 8 and flat(p - stop).Magnitude < 16 and #s.Route > 1 then
				s.Stop = s.Stop % #s.Route + 1
				setHome(model, s.Route[s.Stop])
			end
		end
		-- escorts
		local adds = def.Adds
		if adds and t >= s.NextAdds and p then
			s.NextAdds = t + (adds.Every or 30)
			spawnPack(ev, adds.Mobs, adds.Count or 2, p, 10, 0, p, { Center = p, Radius = 80 }, true)
		end
		s.HomeClock += dt
		if s.HomeClock >= 1 and p then
			s.HomeClock = 0
			for _, m in liveMobs(ev) do
				if m ~= model then
					setHome(m, p, p, 80)
				end
			end
		end
		local health = model:GetAttribute("Health") or 0
		local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
		ev.Progress = health / maxHealth
		ev.ProgressText = `{def.Named.Name} {math.ceil(ev.Progress * 100)}%`
	end,
	Damaged = function(ev: any, model: Model)
		if model == ev.S.Named then
			ev.S.HurtAt = os.clock()
		end
	end,
	MobDied = function(ev: any, model: Model)
		if model == ev.S.Named then
			finish(ev, true, `{ev.Def.Named.Name}, {ev.Def.Named.Title}, is slain!`)
		end
	end,
	Timeout = function(ev: any)
		finish(ev, false, `{ev.Def.Named.Name} slipped away.`)
	end,
}

-- WorldBoss: built by the boss watcher below (no Setup / Begin).
Kinds.WorldBoss = {
	Tick = function(ev: any, _dt: number)
		local model = ev.S.Model
		if ev.Phase ~= "Active" or not model then
			return
		end
		if not model.Parent then
			finish(ev, false, `{ev.Name} has withdrawn.`)
			return
		end
		local health = model:GetAttribute("Health") or 0
		local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
		ev.Progress = health / maxHealth
		ev.ProgressText = `{ev.Name} {math.ceil(ev.Progress * 100)}%`
		local p = mobPosition(model)
		if p then
			ev.Markers[1].Position = p
		end
	end,
	MobDied = function(ev: any, model: Model)
		if model == ev.S.Model then
			finish(ev, true, `{ev.Name} has fallen! Every champion who fought shares the spoils.`)
		end
	end,
}

-- MythBoss: a Myth ARPG boss rises at the event centre (wave 5). Health = its level power x HealthMult x (1 + PerHero x
-- (heroes - 1)), heroes counted in the area as it rises and raised (keeping its health fraction) as more arrive.
local function bossHealthMult(def: any, heroes: number): number
	return (def.HealthMult or 1) * (1 + (def.PerHero or 0) * math.max(heroes - 1, 0))
end

Kinds.MythBoss = {
	Setup = function(ev: any)
		local boss = ev.Def.Boss
		ev.S = { Heroes = 1 }
		ev.Center = freeSpot(ev.Zone, ev.Center, 10, 6)
		ev.Markers = { { Id = "boss", Kind = "Boss", Position = ev.Center, Label = boss.Name } }
	end,
	Begin = function(ev: any)
		local def, s = ev.Def, ev.S
		local boss = def.Boss
		local heroes = math.max(heroCount(ev), 1)
		local model = spawnMob(ev, boss.MobId, ev.Center, {
			Level = boss.Level,
			HealthMult = bossHealthMult(def, heroes),
			Leash = { Center = ev.Center, Radius = ev.Radius + 40 },
		})
		if not model then
			finish(ev, false, `{boss.Name} never came.`)
			return
		end
		markNamed(model, { Name = boss.Name, Title = boss.Title })
		model:SetAttribute("BossName", boss.Name)
		model:SetAttribute("WorldBoss", def.Id)
		s.Model, s.Heroes = model, heroes
		-- endgame (WeeklyChallengeService): the week's featured boss gets its modifiers
		for _, hook in WorldEventService.MythBossSpawned do
			task.spawn(pcall, hook, def.Id, model, ev)
		end
		fireZone(ev.ZoneId, "WorldEventAnnounce", { Title = boss.Name, Subtitle = if boss.Title ~= "" then boss.Title else `has risen in the {ev.Zone.Name}`, Kind = "Boss", ZoneId = ev.ZoneId, Uid = ev.Uid })
	end,
	Tick = function(ev: any, _dt: number)
		local def, s = ev.Def, ev.S
		local model = s.Model
		if not model then
			return
		end
		if not model.Parent then
			finish(ev, false, `{def.Boss.Name} has withdrawn.`)
			return
		end
		local health = model:GetAttribute("Health") or 0
		local maxHealth = math.max(model:GetAttribute("MaxHealth") or 1, 1)
		-- more heroes joined: a tougher boss (same health fraction)
		local heroes = heroCount(ev)
		if heroes > s.Heroes and health > 0 then
			local factor = bossHealthMult(def, heroes) / bossHealthMult(def, s.Heroes)
			s.Heroes = heroes
			model:SetAttribute("BaseMaxHealth", (model:GetAttribute("BaseMaxHealth") or maxHealth) * factor)
			model:SetAttribute("MaxHealth", maxHealth * factor)
			model:SetAttribute("Health", health * factor)
			health, maxHealth = health * factor, maxHealth * factor
		end
		ev.Progress = health / maxHealth
		ev.ProgressText = `{def.Boss.Name} {math.ceil(ev.Progress * 100)}% · {s.Heroes} hero{if s.Heroes == 1 then "" else "es"}`
		local p = mobPosition(model)
		if p then
			ev.Markers[1].Position = p
		end
	end,
	MobDied = function(ev: any, model: Model)
		if model == ev.S.Model then
			local boss = ev.Def.Boss
			finish(ev, true, `{boss.Name}{if boss.Title ~= "" then ", " .. boss.Title else ""}, is slain! Every hero who fought shares the spoils.`)
		end
	end,
	Timeout = function(ev: any)
		finish(ev, false, `{ev.Def.Boss.Name} withdraws, unbeaten.`)
	end,
}

----------------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------------

local function newEvent(def: any, zone: any): any
	nextUid += 1
	local uid = "E" .. nextUid
	local ev = {
		Uid = uid,
		Def = def,
		DefId = def.Id,
		Name = def.Name,
		Kind = def.Kind,
		Zone = zone,
		ZoneId = zone.Id,
		Phase = "Announce",
		PhaseEndsAt = os.clock() + (def.Announce or Schedule.Announce),
		ActiveAt = 0,
		Center = if typeof(def.Center) == "Vector3" then floorAt(zone, toWorld(zone, def.Center)) else zone.Region.Center,
		Radius = def.Radius or 60,
		Objective = def.Objective or def.Name,
		Blurb = def.Blurb,
		ProgressText = "",
		Progress = nil :: number?,
		Bar2 = nil :: number?,
		Bar2Label = nil :: string?,
		Mobs = {},
		Score = {} :: { [Player]: number },
		Objects = {},
		Markers = {},
		RewardScale = def.RewardScale or 1,
		Level = (def.Level and def.Level[2]) or zone.LevelMax,
		Folder = eventFolder(zone, uid),
		S = {},
	}
	events[uid] = ev
	return ev
end

local function beginActive(ev: any)
	ev.Phase = "Active"
	ev.ActiveAt = os.clock()
	ev.PhaseEndsAt = if ev.Def.Duration then os.clock() + ev.Def.Duration else math.huge
	ev.Objective = ev.Def.Objective or ev.Objective
	local kind = Kinds[ev.Kind]
	if kind and kind.Begin then
		local ok, err = pcall(kind.Begin, ev)
		if not ok then
			warn(`[WorldEventService] {ev.DefId} failed to begin: {err}`)
			finish(ev, false, "The event fizzled out.")
		end
	end
end

local function partyOf(player: Player): string?
	local id = player:GetAttribute("PartyId")
	return if type(id) == "string" and id ~= "" then id else nil
end

local function grant(player: Player, ev: any, tier: any, score: number, success: boolean)
	local cfg = WorldEvents.Rewards[tier.Id]
	if not cfg then
		return
	end
	local scale = (ev.RewardScale or 1) * (if success then 1 else WorldEvents.FailScale)
	local level = ev.Level
	local okLevel, heroLevel = call(getProgression(), "Level", player)
	heroLevel = if okLevel and type(heroLevel) == "number" then heroLevel else level
	local root = rootOf(player)
	local at = if root then floorAt(ev.Zone, root.Position) else ev.Center

	local gold = math.max(math.round(WorldEvents.GoldBase * Leveling.Power(level) * cfg.Gold * scale), 1)
	call(getInventory(), "AddGold", player, gold)
	local xp = math.floor(Leveling.XpToNext(heroLevel) * cfg.Xp * scale * Leveling.LevelDiffScale(level, heroLevel))
	if xp > 0 then
		call(getProgression(), "AddXp", player, xp, at)
	end

	local items = {}
	local echo, rune = nil, nil
	if success then
		local loot, itemService = getLoot(), getItems()
		local okStats, stats = call(getGear(), "GetStats", player)
		local magicFind = if okStats and type(stats) == "table" then (stats.MagicFind or 0) else 0
		local championId = player:GetAttribute("ChampionId")
		local rolls = {}
		for i = 1, cfg.Items or 0 do
			table.insert(rolls, if i == 1 then cfg.MinRarity or false else false)
		end
		if rng:NextNumber() < (cfg.ItemChance or 0) then
			table.insert(rolls, false)
		end
		for _, minRarity in rolls do
			local ok, item = call(itemService, "RollDrop", level, {
				MagicFind = magicFind,
				Elite = true,
				Boss = ev.Kind == "WorldBoss" or ev.Kind == "MythBoss",
				MinRarity = if minRarity then minRarity else nil,
				ChampionId = if type(championId) == "string" then championId else nil,
			})
			if ok and type(item) == "table" then
				local angle = rng:NextNumber(0, math.pi * 2)
				call(loot, "Drop", player, "Item", item, at + Vector3.new(math.cos(angle) * 3, 0, math.sin(angle) * 3))
				table.insert(items, item)
			end
		end
		local boss = ev.Kind == "WorldBoss" or ev.Kind == "MythBoss"
		-- a Myth boss's own spoils: one guaranteed item of its loot rarity, and Essence
		local bossLoot = ev.Kind == "MythBoss" and ev.Def.Loot
		if bossLoot then
			local rarity = if tier.Id == "Bronze" then bossLoot.BronzeRarity else bossLoot.MinRarity
			local ok, item = call(itemService, "RollDrop", level, {
				MagicFind = magicFind,
				Elite = true,
				Boss = true,
				MinRarity = rarity,
				ChampionId = if type(championId) == "string" then championId else nil,
			})
			if ok and type(item) == "table" then
				call(loot, "Drop", player, "Item", item, at + Vector3.new(0, 0, 3))
				table.insert(items, item)
			end
			local essence = math.floor((bossLoot.Essence or 0) * (if tier.Id == "Gold" then 1 elseif tier.Id == "Silver" then 0.6 else 0.3))
			if essence > 0 then
				call(getLoadout(), "AddEssence", player, essence)
			end
		end
		if rng:NextNumber() < (cfg.Echo or 0) * (if boss then 2 else 1) then
			local ok, id = call(getLoadout(), "RollEcho", player, boss)
			if ok and type(id) == "string" then
				call(loot, "Drop", player, "Echo", { AbilityId = id }, at + Vector3.new(2, 0, -2))
				echo = id
			end
		end
		if rng:NextNumber() < (cfg.Rune or 0) then
			local ok, id = call(getLoadout(), "RollRune", player)
			if ok and type(id) == "string" then
				call(loot, "Drop", player, "Rune", { RuneId = id, Count = 1 }, at + Vector3.new(-2, 0, 2))
				rune = id
			end
		end
	end
	OnlineNet.Fire(player, "WorldEventReward", {
		Uid = ev.Uid,
		Name = ev.Name,
		Result = if success then "Success" else "Fail",
		Tier = tier.Id,
		Score = math.floor(score),
		Gold = gold,
		Xp = xp,
		Items = items,
		Echo = echo,
		Rune = rune,
	})
end

local function rewardAll(ev: any, success: boolean)
	local scores: { [Player]: number } = {}
	for player, score in ev.Score do
		if player.Parent == Players then
			scores[player] = score
		end
	end
	-- party credit: members near the event share in the party's best score
	local best: { [string]: number } = {}
	for player, score in scores do
		local party = partyOf(player)
		if party then
			best[party] = math.max(best[party] or 0, score)
		end
	end
	local bronze = WorldEvents.Tiers[#WorldEvents.Tiers].Min
	for _, player in playersInZone(ev.ZoneId) do
		local party = partyOf(player)
		local top = party and best[party]
		if top and top >= bronze then
			local root = rootOf(player)
			if root and inArea(ev, root.Position, Points.PartyRange) then
				scores[player] = math.max(scores[player] or 0, top * Points.PartyShare, bronze)
			end
		end
	end
	for player, score in scores do
		local tier = WorldEvents.TierFor(score)
		if tier and player:GetAttribute("InWorld") == true then
			task.spawn(function()
				local ok, err = pcall(grant, player, ev, tier, score, success)
				if not ok then
					warn(`[WorldEventService] reward for {player.Name} failed: {err}`)
				end
				-- analytics (wave 9): world / Myth boss participation and kills
				if ev.Kind == "WorldBoss" or ev.Kind == "MythBoss" then
					local model = ev.S and ev.S.Model
					local key = if model then bossKeyOf(ev, model) else tostring(ev.DefId)
					local telemetry = getTelemetry()
					call(telemetry, "Custom", player, "WorldBoss", 1, { `Boss - {key}`, `Step - {if success then "Success" else "Fail"}`, `Tier - {tier.Id}` })
					if success then
						call(telemetry, "Progression", player, "WorldBoss", key, `Tier - {tier.Id}`)
					end
				end
				-- endgame (WeeklyChallengeService): the weekly first-kill chest
				for _, hook in WorldEventService.Rewarded do
					pcall(hook, player, ev.DefId or ev.Id, ev.Kind, tier.Id, success, ev)
				end
				-- achievements and the event-only mount (wave 3 stream E)
				local okAch, Achievements = pcall(require, script.Parent:FindFirstChild("AchievementService"))
				if okAch and Achievements and Achievements.Progress then
					pcall(Achievements.Progress, player, "WorldEvents", 1)
					pcall(Achievements.Progress, player, "Event:" .. tostring(ev.DefId or ev.Id), 1)
					if success then
						pcall(Achievements.Progress, player, "WorldEventWins", 1)
					end
				end
				local okMount, Mounts = pcall(require, script.Parent:FindFirstChild("MountService"))
				if okMount and Mounts and Mounts.RollEventDrop then
					pcall(Mounts.RollEventDrop, player, nil, ev) -- world bosses also roll "WorldBoss:<zone>" drops
				end
			end)
		end
	end
end

finish = function(ev: any, success: boolean, text: string?)
	if ev.Phase == "Ended" then
		return
	end
	ev.Phase = "Ended"
	ev.Result = if success then "Success" else "Fail"
	ev.ResultText = text
	ev.RemoveAt = os.clock() + Schedule.Linger
	for _, obj in ev.Objects do
		setUsable(obj, false)
	end
	rewardAll(ev, success)
	task.delay(if success then 2 else 4, function()
		despawnMobs(ev)
	end)
	-- chains (wave 5b, WorldEvents "Chains"): the follow-up starts ChainDelay s later if heroes are still in the zone
	local def = ev.Def or {}
	local nextId = if success then def.NextOnSuccess else def.NextOnFail
	if type(nextId) == "string" and WorldEvents.Get(nextId) then
		local chainText = if success then def.ChainSuccessText else def.ChainFailText
		if type(chainText) == "string" then
			toastZone(ev.ZoneId, chainText, "Warn")
		end
		local zoneId = ev.ZoneId
		task.delay(tonumber(def.ChainDelay) or 25, function()
			if #playersInZone(zoneId) == 0 then
				return
			end
			local _, reason = WorldEventService.Begin(nextId, { Chain = ev.DefId })
			if reason then
				warnOnce("chain:" .. nextId, `chain {ev.DefId} -> {nextId} did not start: {reason}`)
			end
		end)
	end
end

local function remove(ev: any)
	events[ev.Uid] = nil
	despawnMobs(ev)
	if ev.Folder then
		ev.Folder:Destroy()
	end
	for player, list in sent do
		if list[ev.Uid] then
			list[ev.Uid] = nil
			OnlineNet.Fire(player, "WorldEventGone", { Uid = ev.Uid })
		end
	end
	local st = bossState[ev.ZoneId]
	if st and st.Ev == ev then
		st.Ev = nil
	end
end

local function activeIn(zoneId: string, filter: (ev: any) -> boolean): any?
	for _, ev in events do
		if ev.ZoneId == zoneId and ev.Phase ~= "Ended" and filter(ev) then
			return ev
		end
	end
	return nil
end

-- Starts event `defId` in its zone (built, not already running). Returns uid, or nil and a reason.
function WorldEventService.Begin(defId: string, opts: any?): (string?, string?)
	local def = WorldEvents.Get(defId)
	if not def then
		return nil, `unknown event {defId}`
	end
	local zone = zoneRecord(def.Zone)
	if not zone then
		return nil, `zone {def.Zone} is not built (enter it first)`
	end
	if activeIn(def.Zone, function(ev)
		return ev.DefId == defId
	end) then
		return nil, `{defId} is already running`
	end
	local kind = Kinds[def.Kind]
	if not kind then
		return nil, `unknown kind {def.Kind}`
	end
	local ev = newEvent(def, zone)
	if kind.Setup then
		local ok, err = pcall(kind.Setup, ev)
		if not ok then
			warn(`[WorldEventService] {defId} setup failed: {err}`)
			remove(ev)
			return nil, tostring(err)
		end
	end
	local skip = type(opts) == "table" and opts.SkipAnnounce == true
	if skip or (def.Announce or 0) <= 0 then
		ev.PhaseEndsAt = os.clock()
	end
	if def.Roaming then
		fireZone(def.Zone, "WorldEventAnnounce", { Title = `{def.Named.Name}`, Subtitle = `{def.Named.Title} roams the {zone.Name}`, Kind = "Named", ZoneId = def.Zone, Uid = ev.Uid })
	elseif def.Kind == "MythBoss" and not skip then
		-- a Myth boss: the whole world hears it coming
		local wait = math.floor(def.Announce or Schedule.Announce)
		OnlineNet.FireAll("WorldEventAnnounce", { Title = `{def.Boss.Name} stirs`, Subtitle = `in {wait} seconds · {zone.Name}`, Kind = "Boss", ZoneId = def.Zone, Uid = ev.Uid, Warning = true })
		for _, player in Players:GetPlayers() do
			if player:GetAttribute("InWorld") == true then
				OnlineNet.Toast(player, `{def.Name} rises in {wait} seconds ({zone.Name}).`, "Warn")
			end
		end
	else
		fireZone(def.Zone, "WorldEventAnnounce", { Title = def.Name, Subtitle = def.Blurb or def.Objective, Kind = "Event", ZoneId = def.Zone, Uid = ev.Uid })
	end
	print(`[WorldEventService] {def.Name} ({ev.Uid}) in {def.Zone}`)
	return ev.Uid, nil
end

-- Ends a running event now (debug / admin).
function WorldEventService.End(uid: string, success: boolean?)
	local ev = events[uid]
	if ev then
		finish(ev, success == true, if success then "Ended by an admin." else "Called off.")
	end
end

function WorldEventService.IsEventMob(model: Model?): boolean
	return model ~= nil and mobEvent[model] ~= nil
end

-- Endgame (WeeklyChallengeService's boss adds): spawns a mob into the live event `uid` (an event mob: despawned with
-- it, its damage counts for the event). opts: { Level?, HealthMult?, Elite? }. Nil when the event is gone or ended.
function WorldEventService.SpawnEventMob(uid: string, mobId: string, position: Vector3, opts: any?): Model?
	local ev = events[uid]
	if not ev or ev.Phase == "Ended" then
		return nil
	end
	return spawnMob(ev, mobId, position, opts)
end

function WorldEventService.List(): { any }
	local list = {}
	for uid, ev in events do
		local heroes = {}
		for player, score in ev.Score do
			heroes[player.Name] = math.floor(score)
		end
		table.insert(list, {
			Uid = uid,
			DefId = ev.DefId,
			Zone = ev.ZoneId,
			Phase = ev.Phase,
			Result = ev.Result,
			Objective = ev.Objective,
			Progress = ev.ProgressText,
			Mobs = #liveMobs(ev),
			EndsIn = if ev.PhaseEndsAt ~= math.huge then math.floor(ev.PhaseEndsAt - os.clock()) else nil,
			Scores = heroes,
		})
	end
	return list
end

----------------------------------------------------------------------------------------------------
-- World bosses
----------------------------------------------------------------------------------------------------

local function bossTick()
	for _, zoneId in zoneIds() do
		local zone = zoneRecord(zoneId)
		local boss = zone and zone.Boss
		if not boss then
			continue
		end
		local st = bossState[zoneId]
		if not st then
			st = { Warned = {}, Ev = nil }
			bossState[zoneId] = st
		end
		local up = boss.Model ~= nil and boss.Model.Parent ~= nil and CombatService.IsAlive(boss.Model)
		if up then
			local ev = st.Ev
			if ev and ev.Phase == "Ended" then
				continue -- the last one lingers; the new body gets its own event after
			end
			if not ev then
				ev = newEvent({ Id = "Boss_" .. zoneId, Name = boss.Name, Kind = "WorldBoss", Objective = `Defeat {boss.Name}`, Blurb = `{boss.Name} has risen in the {zone.Name}!`, Radius = boss.Radius + 12, Level = { boss.Level, boss.Level }, Announce = 0, RewardScale = WorldEvents.BossRewardScale }, zone)
				ev.Center = boss.Center
				ev.S = {}
				ev.Markers = { { Id = "boss", Kind = "Boss", Position = boss.Center, Label = boss.Name } }
				st.Ev = ev
			end
			if ev.S.Model ~= boss.Model then
				ev.S.Model = boss.Model
				mobEvent[boss.Model] = ev
				ev.Phase = "Active"
				ev.ActiveAt = os.clock()
				ev.PhaseEndsAt = math.huge
				ev.Objective = `Defeat {boss.Name}`
				fireZone(zoneId, "WorldEventAnnounce", { Title = boss.Name, Subtitle = `has risen in the {zone.Name}`, Kind = "Boss", ZoneId = zoneId, Uid = ev.Uid })
			end
			table.clear(st.Warned)
		else
			if st.Ev and st.Ev.Phase == "Active" and st.Ev.S.Model then
				-- it vanished without dying (a debug clear): the event ends quietly
				finish(st.Ev, false, `{boss.Name} has withdrawn.`)
			end
			local remaining = (boss.RespawnAt or math.huge) - os.clock()
			if remaining == math.huge or remaining ~= remaining or not anyoneInWorld() then
				continue
			end
			for _, w in WorldEvents.BossWarnings do
				if remaining <= w and remaining > w - 6 and not st.Warned[w] then
					st.Warned[w] = true
					local text = if w >= 60 then `{math.floor(w / 60 + 0.5)} minute{if w >= 90 then "s" else ""}` else `{w} seconds`
					OnlineNet.FireAll("WorldEventAnnounce", { Title = `{boss.Name} stirs`, Subtitle = `in {text} · {zone.Name}`, Kind = "Boss", ZoneId = zoneId, Warning = true })
					for _, player in Players:GetPlayers() do
						if player:GetAttribute("InWorld") == true then
							OnlineNet.Toast(player, `{boss.Name} stirs in {text} ({zone.Name}).`, "Warn")
						end
					end
				end
			end
			-- the countdown on the tracker for heroes in the zone
			local first = WorldEvents.BossWarnings[1] or 120
			if remaining <= first and remaining > 0 and not st.Ev then
				local ev = newEvent({ Id = "Boss_" .. zoneId, Name = boss.Name, Kind = "WorldBoss", Objective = `{boss.Name} stirs`, Blurb = `Gather at the arena`, Radius = boss.Radius + 12, Level = { boss.Level, boss.Level }, Announce = remaining, RewardScale = WorldEvents.BossRewardScale }, zone)
				ev.Center = boss.Center
				ev.S = {}
				ev.Markers = { { Id = "boss", Kind = "Boss", Position = boss.Center, Label = boss.Name } }
				ev.Objective = `{boss.Name} stirs`
				ev.PhaseEndsAt = math.huge -- the watcher flips it to Active when the body appears
				ev.AnnounceEndsAt = os.clock() + remaining
				st.Ev = ev
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Scheduler
----------------------------------------------------------------------------------------------------

-- Myth boss timetable (public, every zone with bosses, whether or not anyone is there): each zone's next boss is
-- picked ahead and its time runs on regardless; due while nobody is in the zone (or it isn't built yet) it waits,
-- "ready", and rises when a hero arrives. Published as ReplicatedStorage attributes for the World Bosses panel:
-- BossNext_<zone> (server time it is due), BossNextId_<zone> (event def id), BossLive_<zone> (def id while one is
-- announced / up, else "").
local function pickBoss(list: { string }, last: string?): string?
	local pool = {}
	for _, id in list do
		if id ~= last or #list == 1 then
			table.insert(pool, id)
		end
	end
	return pool[rng:NextInteger(1, math.max(#pool, 1))]
end

local function publishAttr(name: string, value: any)
	if ReplicatedStorage:GetAttribute(name) ~= value then
		ReplicatedStorage:SetAttribute(name, value)
	end
end

local function bossTimetable(t: number, index: number, zoneId: string, sched: any)
	local list = WorldEvents.BossesByZone and WorldEvents.BossesByZone[zoneId]
	if not list or #list == 0 then
		return
	end
	local cfg = WorldEvents.BossEvent
	if not sched.BossAt then
		sched.BossAt = t + rng:NextNumber(cfg.FirstMin, cfg.FirstMax) + Schedule.Stagger * (index - 1)
	end
	if not sched.NextBoss then
		sched.NextBoss = pickBoss(list, sched.LastBoss)
	end
	local live = activeIn(zoneId, function(ev)
		return ev.Kind == "MythBoss"
	end)
	if live then
		sched.BossAt = math.max(sched.BossAt, t + cfg.Min) -- the next one counts from this one's end
	elseif t >= sched.BossAt and sched.NextBoss and zoneRecord(zoneId) and #playersInZone(zoneId) > 0 then
		local pick = sched.NextBoss
		local uid, reason = WorldEventService.Begin(pick)
		if uid then
			sched.LastBoss = pick
			sched.NextBoss = pickBoss(list, pick)
			sched.BossAt = t + rng:NextNumber(cfg.Min, cfg.Max)
			live = events[uid]
		else
			warnOnce("boss:" .. pick, `could not start {pick}: {reason}`)
			sched.BossAt = t + 60
		end
	end
	-- whole seconds, so the attribute only changes when the schedule does
	publishAttr("BossNext_" .. zoneId, math.floor(serverNow() + math.max(sched.BossAt - t, 0) + 0.5))
	publishAttr("BossNextId_" .. zoneId, sched.NextBoss or "")
	publishAttr("BossLive_" .. zoneId, if live then live.DefId else "")
end

-- Moves the debug / admin clock: the zone's next Myth boss is due in `seconds`.
function WorldEventService.SetBossTimer(zoneId: string, seconds: number)
	local sched = zoneSched[zoneId]
	if not sched then
		sched = {}
		zoneSched[zoneId] = sched
	end
	sched.BossAt = os.clock() + math.max(0, seconds)
end

local function scheduleTick()
	local t = os.clock()
	for index, zoneId in zoneIds() do
		local sched0 = zoneSched[zoneId]
		if not sched0 then
			sched0 = {}
			zoneSched[zoneId] = sched0
		end
		bossTimetable(t, index, zoneId, sched0)
		local zone = zoneRecord(zoneId)
		if not zone then
			continue
		end
		local sched = zoneSched[zoneId]
		if not sched then
			sched = {}
			zoneSched[zoneId] = sched
		end
		if #playersInZone(zoneId) == 0 then
			-- only while heroes are here: the clock starts again when they come back
			sched.NextAt = nil
			sched.RoamAt = nil
			continue
		end
		if not sched.NextAt then
			sched.NextAt = t + rng:NextNumber(Schedule.FirstMin, Schedule.FirstMax) + Schedule.Stagger * (index - 1)
		end
		if not sched.RoamAt then
			sched.RoamAt = t + rng:NextNumber(WorldEvents.Roaming.FirstMin, WorldEvents.Roaming.FirstMax)
		end
		if t >= sched.NextAt then
			local busy = activeIn(zoneId, function(ev)
				return WorldEvents.Get(ev.DefId) ~= nil and not ev.Def.Roaming
			end)
			if busy then
				sched.NextAt = t + 30
			else
				local pool = {}
				for _, id in WorldEvents.ByZone[zoneId] or {} do
					if id ~= sched.Last or #(WorldEvents.ByZone[zoneId] or {}) == 1 then
						table.insert(pool, id)
					end
				end
				local pick = pool[rng:NextInteger(1, math.max(#pool, 1))]
				sched.NextAt = t + rng:NextNumber(Schedule.Min, Schedule.Max)
				if pick then
					sched.Last = pick
					local _, reason = WorldEventService.Begin(pick)
					if reason then
						warnOnce("sched:" .. pick, `could not start {pick}: {reason}`)
					end
				end
			end
		end
		if t >= sched.RoamAt then
			sched.RoamAt = t + rng:NextNumber(WorldEvents.Roaming.Min, WorldEvents.Roaming.Max)
			local roaming = activeIn(zoneId, function(ev)
				return ev.Def.Roaming == true
			end)
			local list = WorldEvents.RoamingByZone[zoneId]
			if not roaming and list and #list > 0 and rng:NextNumber() < WorldEvents.Roaming.Chance then
				WorldEventService.Begin(list[rng:NextInteger(1, #list)])
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Tick and network
----------------------------------------------------------------------------------------------------

-- World and Myth boss entrances (wave 9, BossIntroService): every hero who comes within INTRO_PAD of a living boss's
-- area gets its entrance once per body: the short camera swing the first time they ever meet it (only while the
-- boss isn't fighting yet: it holds still through the swing), else the name card. Also the "Arrived" participation
-- event. ev.S.Engaged is set by the combat hooks below (the boss hit or was hit).
local INTRO_PAD = 12

local function introTick(ev: any)
	local s = ev.S
	local model = s and s.Model
	if not model or not model.Parent then
		return
	end
	if s.IntroFor ~= model then
		s.IntroFor = model
		s.Introduced = {}
		s.Engaged = false
	end
	local fresh = {}
	for _, player in heroesNear(ev, INTRO_PAD) do
		if not s.Introduced[player] then
			s.Introduced[player] = true
			table.insert(fresh, player)
		end
	end
	if #fresh == 0 then
		return
	end
	local key = bossKeyOf(ev, model)
	local boss = ev.Kind == "MythBoss" and ev.Def and ev.Def.Boss
	local name = if boss then boss.Name else ev.Name
	local epithet = if boss and type(boss.Title) == "string" and boss.Title ~= "" then boss.Title else nil
	-- hurt already (a fight under way, or one that just broke off): no camera
	local health = tonumber(model:GetAttribute("Health")) or 0
	local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or health
	local engaged = s.Engaged == true or health < maxHealth * 0.995
	call(getIntro(), "Play", fresh, key, name, model, { Engaged = engaged, Epithet = epithet, MobId = key })
	local telemetry = getTelemetry()
	for _, player in fresh do
		call(telemetry, "Custom", player, "WorldBoss", 1, { `Boss - {key}`, "Step - Arrived", `Kind - {ev.Kind}` })
	end
end

local function tickEvent(ev: any, dt: number)
	local t = os.clock()
	if ev.Phase == "Announce" then
		if t >= ev.PhaseEndsAt then
			beginActive(ev)
		end
		return
	end
	if ev.Phase == "Ended" then
		if t >= (ev.RemoveAt or 0) then
			remove(ev)
		end
		return
	end
	-- presence
	for _, player in heroesNear(ev, 0) do
		addScore(ev, player, Points.PresencePerSecond * dt)
	end
	local kind = Kinds[ev.Kind]
	if kind and kind.Tick then
		kind.Tick(ev, dt)
	end
	if (ev.Kind == "WorldBoss" or ev.Kind == "MythBoss") and ev.Phase == "Active" then
		local ok, err = pcall(introTick, ev)
		if not ok then
			warnOnce("intro" .. tostring(err), `boss entrance failed: {err}`)
		end
	end
	if ev.Phase == "Active" and t >= ev.PhaseEndsAt then
		if kind and kind.Timeout then
			kind.Timeout(ev)
		else
			finish(ev, false, "Time ran out.")
		end
	end
end

local function sharedView(ev: any): any
	local endsAt = nil
	if ev.Phase == "Announce" then
		local at = ev.AnnounceEndsAt or ev.PhaseEndsAt
		endsAt = if at ~= math.huge then serverNow() + (at - os.clock()) else nil
	elseif ev.Phase == "Active" and ev.PhaseEndsAt ~= math.huge then
		endsAt = serverNow() + (ev.PhaseEndsAt - os.clock())
	end
	local markers = {}
	for _, m in ev.Markers do
		if type(m) == "table" and typeof(m.Position) == "Vector3" then
			table.insert(markers, { Id = m.Id, Kind = m.Kind, Position = m.Position, Label = m.Label })
		end
	end
	return {
		Uid = ev.Uid,
		DefId = ev.DefId,
		Name = ev.Name,
		Kind = ev.Kind,
		ZoneId = ev.ZoneId,
		Phase = ev.Phase,
		Result = ev.Result,
		ResultText = ev.ResultText,
		Objective = ev.Objective,
		Blurb = ev.Blurb,
		ProgressText = ev.ProgressText,
		Progress = ev.Progress,
		Bar2 = ev.Bar2,
		Bar2Label = ev.Bar2Label,
		EndsAt = endsAt,
		Center = ev.Center,
		Radius = ev.Radius,
		Boss = ev.Kind == "WorldBoss" or ev.Kind == "MythBoss",
		Named = ev.Kind == "Hunt",
		Markers = markers,
	}
end

local function signature(view: any): string
	local parts = {
		view.Phase, tostring(view.Result), tostring(view.Objective), tostring(view.ProgressText),
		string.format("%.2f", view.Progress or -1), string.format("%.2f", view.Bar2 or -1), tostring(view.Bar2Label),
		string.format("%d", math.floor((view.EndsAt or 0) + 0.5)), tostring(view.Tier), string.format("%d", view.Score or 0),
		string.format("%d,%d", math.floor(view.Center.X / 3), math.floor(view.Center.Z / 3)),
	}
	for _, m in view.Markers do
		table.insert(parts, string.format("%s:%d,%d", tostring(m.Id), math.floor(m.Position.X / 3), math.floor(m.Position.Z / 3)))
	end
	return table.concat(parts, "|")
end

local function sendAll()
	local shared: { [string]: any } = {}
	for _, player in Players:GetPlayers() do
		local mine = sent[player]
		if not mine then
			mine = {}
			sent[player] = mine
		end
		local zoneId = if player:GetAttribute("InWorld") == true then zoneOf(player) else nil
		for uid, ev in events do
			if ev.ZoneId ~= zoneId then
				continue
			end
			local base = shared[uid]
			if not base then
				base = sharedView(ev)
				shared[uid] = base
			end
			local view = table.clone(base)
			local score = ev.Score[player] or 0
			local tier = WorldEvents.TierFor(score)
			local nextTier = WorldEvents.NextTier(score)
			view.Score = math.floor(score)
			view.Tier = tier and tier.Id
			view.NextTier = nextTier and nextTier.Id
			view.NextAt = nextTier and nextTier.Min
			local sig = signature(view)
			if mine[uid] ~= sig then
				mine[uid] = sig
				OnlineNet.Fire(player, "WorldEvent", view)
			end
		end
		-- events of a zone they left
		for uid in mine do
			local ev = events[uid]
			if not ev or ev.ZoneId ~= zoneId then
				mine[uid] = nil
				OnlineNet.Fire(player, "WorldEventGone", { Uid = uid })
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

local function onDamaged(target: Model, amount: number, source: Model?)
	if amount <= 0 then
		return
	end
	-- a world / Myth boss in a fight (it hit someone): later arrivals get its name card, never the camera swing
	local sourceEv = source and mobEvent[source]
	if sourceEv and sourceEv.S and sourceEv.S.Model == source then
		sourceEv.S.Engaged = true
	end
	local ev = mobEvent[target]
	if not ev or ev.Phase ~= "Active" then
		return
	end
	if ev.S and ev.S.Model == target then
		ev.S.Engaged = true
	end
	local kind = Kinds[ev.Kind]
	if kind and kind.Damaged then
		kind.Damaged(ev, target)
	end
	local player = playerOfSource(source)
	if not player then
		return
	end
	local maxHealth = math.max(tonumber(target:GetAttribute("MaxHealth")) or amount, 1)
	local big = target:GetAttribute("Boss") == true or target:GetAttribute("EventNamed") ~= nil
	addScore(ev, player, math.min(amount, maxHealth) / maxHealth * (if big then Points.BossDamage else Points.DamagePerHealth))
end

local function onMobDied(model: Model, killer: Model?)
	local ev = mobEvent[model]
	if not ev then
		return
	end
	mobEvent[model] = nil
	ev.Mobs[model] = nil
	if ev.Phase ~= "Active" then
		return
	end
	local player = playerOfSource(killer)
	if player then
		addScore(ev, player, if model:GetAttribute("Elite") then Points.EliteKill else Points.Kill)
	end
	local kind = Kinds[ev.Kind]
	if kind and kind.MobDied then
		local ok, err = pcall(kind.MobDied, ev, model)
		if not ok then
			warn(`[WorldEventService] {ev.DefId} MobDied failed: {err}`)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function onInteract(player: Player, uid: any, objectId: any)
	if not OnlineNet.IsString(uid, 16) or not OnlineNet.IsString(objectId, 32) then
		return
	end
	local ev = events[uid]
	if not ev or ev.Phase ~= "Active" or zoneOf(player) ~= ev.ZoneId then
		return
	end
	local t = os.clock()
	if t - (lastUse[player] or 0) < INTERACT_COOLDOWN then
		return
	end
	lastUse[player] = t
	local obj = ev.Objects[objectId]
	local root = rootOf(player)
	if not obj or not obj.Usable or not root then
		return
	end
	if flat(root.Position - obj.Position).Magnitude > (obj.Range or 12) + 3 then
		return
	end
	local kind = Kinds[ev.Kind]
	if kind and kind.Interact then
		kind.Interact(ev, player, obj)
	end
end

-- World Bosses panel JOIN: while a Myth boss is announced or up, a hero of at least its level - JOIN_LEVEL_GAP, out
-- of combat and not in a run or dungeon, is sent to the edge of its arena (any zone).
local JOIN_LEVEL_GAP = 10
local JOIN_COOLDOWN = 4
local getGates = OnlineNet.Lazy("Online/DungeonGateService")

local function onBossJoin(player: Player, defId: any)
	if not OnlineNet.IsString(defId, 60) then
		return
	end
	local t = os.clock()
	if (lastUse[player] or 0) > t - JOIN_COOLDOWN then
		return
	end
	lastUse[player] = t
	local ev
	for _, e in events do
		if e.DefId == defId and e.Kind == "MythBoss" and e.Phase ~= "Ended" then
			ev = e
		end
	end
	if not ev then
		OnlineNet.Toast(player, "That boss isn't up right now.", "Warn")
		return
	end
	if player:GetAttribute("InWorld") ~= true then
		return
	end
	local run = player:GetAttribute("InOnlineRun")
	local okGate, inDungeon = call(getGates(), "IsInDungeon", player)
	if player:GetAttribute("InTrial") or (run ~= nil and run ~= false and run ~= "") or (okGate and inDungeon == true) then
		OnlineNet.Toast(player, "Finish your run first.", "Warn")
		return
	end
	local okCombat, fighting = call(getWorld(), "InCombat", player)
	if okCombat and fighting == true then
		OnlineNet.Toast(player, "You can't travel in combat.", "Warn")
		return
	end
	local level = player:GetAttribute("OnlineLevel")
	local need = ((ev.Def.Level and ev.Def.Level[1]) or ev.Level or 1) - JOIN_LEVEL_GAP
	if typeof(level) == "number" and level < need then
		OnlineNet.Toast(player, `You need level {need} to join this fight.`, "Warn")
		return
	end
	if not rootOf(player) then
		return
	end
	local angle = rng:NextNumber(0, math.pi * 2)
	local edge = ev.Center + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (ev.Radius * 0.75)
	local ok, moved = call(getWorld(), "TravelToPoint", player, ev.ZoneId, edge, ev.Center - edge)
	if not (ok and moved) then
		OnlineNet.Toast(player, "Couldn't reach the fight. Try again.", "Warn")
		return
	end
	OnlineNet.Toast(player, `Joining the fight against {ev.Def.Boss and ev.Def.Boss.Name or ev.Name}!`, "Info")
end

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function randomFor(zoneId: string?): string?
	local list = zoneId and WorldEvents.ByZone[zoneId]
	return if list and #list > 0 then list[rng:NextInteger(1, #list)] else nil
end

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local register = training.RegisterDebugCommand
	-- WorldEventStart(defId?, skipAnnounce?, zoneId?): a random event of zoneId (else the first player's zone) when
	-- defId is nil. Returns the uid or the reason it could not start.
	register("WorldEventStart", function(defId: any, skipAnnounce: any, zoneId: any)
		local id = if type(defId) == "string" and defId ~= "" then defId else nil
		if not id then
			local player = findPlayer(nil)
			id = randomFor(if type(zoneId) == "string" then zoneId else (player and zoneOf(player)))
		end
		if not id then
			return "no zone with players: enter the world first"
		end
		local uid, reason = WorldEventService.Begin(id, { SkipAnnounce = skipAnnounce == true })
		return uid or reason
	end)
	-- WorldEventEnd(uid | defId | "all", "Success" | "Fail"?)
	register("WorldEventEnd", function(which: any, result: any)
		local ended = 0
		for uid, ev in events do
			if which == "all" or which == uid or which == ev.DefId then
				WorldEventService.End(uid, result == "Success")
				ended += 1
			end
		end
		return ended
	end)
	register("WorldEventState", function()
		return { Events = WorldEventService.List(), Schedule = zoneSched }
	end)
	-- WorldEventChain(defId, "Fail"?) (wave 5b): when defId is running, ends it now with Success (or Fail), which starts
	-- its chained follow-up after its ChainDelay; otherwise starts defId at once (no announce). Returns what happened.
	register("WorldEventChain", function(defId: any, result: any)
		local def = WorldEvents.Get(defId)
		if not def then
			return "WorldEventChain(defId, 'Fail'?): unknown event"
		end
		local success = result ~= "Fail"
		for uid, ev in events do
			if ev.DefId == defId and ev.Phase ~= "Ended" then
				if ev.Phase == "Announce" then
					ev.PhaseEndsAt = os.clock()
				end
				finish(ev, success, if success then "Ended by an admin." else "Called off.")
				local nextId = if success then def.NextOnSuccess else def.NextOnFail
				return `{uid} ended ({if success then "Success" else "Fail"}); next: {nextId or "none"} in {def.ChainDelay or 25} s`
			end
		end
		local uid, reason = WorldEventService.Begin(defId, { SkipAnnounce = true })
		return uid or reason
	end)
	-- MythBossStart(bossId | mythId, skipAnnounce?): a Myth boss event now (boss_zodd / zodd; its zone must be built).
	register("MythBossStart", function(which: any, skipAnnounce: any)
		local id = tostring(which or "")
		id = string.gsub(id, "^boss_", "")
		local uid, reason = WorldEventService.Begin("MythBoss_" .. id, { SkipAnnounce = skipAnnounce == true })
		return uid or reason
	end)
	-- MythBossSoon(zoneId, seconds?): that zone's next Myth boss (timetable) is due in `seconds` (default 5).
	register("MythBossSoon", function(zoneId: any, seconds: any)
		local id = if type(zoneId) == "string" then zoneId else "Outskirts"
		WorldEventService.SetBossTimer(id, if type(seconds) == "number" then seconds else 5)
		return `next boss in {id}: {zoneSched[id] and zoneSched[id].NextBoss or "?"}`
	end)
	-- WorldBossSoon(zoneId, seconds?): the zone boss (if down) respawns in `seconds` (default 125: both warnings play).
	register("WorldBossSoon", function(zoneId: any, seconds: any)
		local zone = zoneRecord(if type(zoneId) == "string" then zoneId else "Outskirts")
		if not zone or not zone.Boss then
			return "zone not built"
		end
		if zone.Boss.Model and zone.Boss.Model.Parent then
			return "the boss is up"
		end
		zone.Boss.RespawnAt = os.clock() + (tonumber(seconds) or 125)
		return true
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function WorldEventService.Start()
	if started then
		return
	end
	started = true

	OnlineNet.On("EventInteract", onInteract)
	OnlineNet.On("BossJoin", onBossJoin)
	OnlineNet.On("GetState", function(player: Player)
		sent[player] = {}
	end)
	OnlineNet.On("DebugWorldEvent", function(player: Player, defId: any)
		if not OnlineNet.IsStudio then
			return
		end
		local id = if OnlineNet.IsString(defId, 40) and WorldEvents.Get(defId) then defId else randomFor(zoneOf(player))
		if not id then
			OnlineNet.Toast(player, "No world events here.", "Warn")
			return
		end
		local _, reason = WorldEventService.Begin(id, { SkipAnnounce = true })
		if reason then
			OnlineNet.Toast(player, reason, "Warn")
		end
	end)

	table.insert(CombatService.DamagedListeners, onDamaged)
	CombatService.Died:Connect(function(model: Model, killer: Model?)
		onMobDied(model, killer)
	end)
	task.spawn(function()
		-- MobService.Died too (whichever fires first counts; both clear the entry)
		for _ = 1, 30 do
			local mobs = getMobs()
			local signal = mobs and mobs.Died
			if type(signal) == "table" and type(signal.Connect) == "function" then
				signal:Connect(function(model: Model, killer: Model?)
					onMobDied(model, killer)
				end)
				return
			end
			task.wait(2)
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		sent[player] = nil
		lastUse[player] = nil
		for _, ev in events do
			ev.Score[player] = nil
		end
	end)

	local tickClock, sendClock, slowClock = 0, 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		for _, ev in events do
			if ev.Phase == "Active" then
				local kind = Kinds[ev.Kind]
				if kind and kind.Step then
					local ok, err = pcall(kind.Step, ev, dt)
					if not ok then
						warnOnce("step:" .. ev.DefId, `{ev.DefId} step failed: {err}`)
					end
				end
			end
		end
		tickClock += dt
		sendClock += dt
		slowClock += dt
		if tickClock >= TICK then
			local step = tickClock
			tickClock = 0
			for _, ev in events do
				local ok, err = pcall(tickEvent, ev, step)
				if not ok then
					warnOnce("tick:" .. ev.DefId, `{ev.DefId} tick failed: {err}`)
				end
			end
		end
		if slowClock >= 1 then
			slowClock = 0
			local ok, err = pcall(bossTick)
			if not ok then
				warnOnce("bossTick", `boss watch failed: {err}`)
			end
			ok, err = pcall(scheduleTick)
			if not ok then
				warnOnce("scheduleTick", `scheduler failed: {err}`)
			end
		end
		if sendClock >= SEND_EVERY then
			sendClock = 0
			local ok, err = pcall(sendAll)
			if not ok then
				warnOnce("send", `sending failed: {err}`)
			end
		end
	end)

	task.defer(registerDebug)
end

return WorldEventService
