-- Pantheon Online zones (roblox/ONLINE.md "Server architecture" / "Zone 1"): builds a zone from
-- Shared/Online/Zones/<Id>, brings players into it and out again, respawns them at their last waypoint, runs the
-- waypoints, the safe zones, the mob camps and the zone boss.
--
-- Building (once per zone per server, on the first EnterWorld, or at Start when Config.Online.BuildWorldAtStart):
--   Workspace.World.<ZoneId>   attributes Zone = true, ZoneId, Origin (Vector3)
--     Floor      one invisible safety slab just under the walkable floor (FloorY)
--     Collision  invisible boxes: every raised terrain shape's footprint (cliffs, mesas, dunes, water), the zone's
--                Collision boxes (walls), the props' kit collision; tagged ArenaQuery's TRIALS_TAG ("TrialsCollision")
--                so dashes, projectiles, movement validation and mob sweeps all see them
--     Pieces     Necropolis kit pieces (ReplicatedStorage.VfxMeshes.Dungeon.Necropolis, Kit_Necropolis data) and their
--                greybox stand-ins when the kit isn't imported
--     Tall       tall pieces (walls, arches, pillars, colossi), attribute Fade = true (the client may fade them)
--     Decor      WorldService's own props (palms, tents, banners, the waypoint obelisks, colossi, the gate)
--     Lights     PointLight anchors (braziers, waypoints); at most Config.Online.MaxWorldLights start Enabled
--     Markers    parts with meaning, by attribute: Waypoint (+ WaypointName), Stash, Vendor (+ VendorName),
--                DungeonGate (+ GateId), BossArena
--   Terrain: the zone's area is cleared to Air, then its fill list (Terrain:FillBlock / FillBall / FillCylinder /
--   FillWedge) is laid in order. Walkable ground is flat at FloorY (MobService moves mobs on a flat floor).
--
-- Players (OnlineAction via OnlineNet):
--   EnterWorld(slot)   selects that character (ProfileService.SetActive), then spawns the player at their saved
--                      waypoint the way MatchService's VS AI does: TeamService.Set(player, "World", spawnSlot),
--                      ChampionId attribute, LoadCharacter; CharacterService places the body through
--                      SpawnService.GetWorldSpawnCFrame and fires MatchCharacterReady, where this service tracks it
--                      with the zone's region. Attributes InWorld / OnlineZone. Fires "Zone" and "WorldState".
--                      Refused while in a match, a Trials run, or already in the world.
--   LeaveWorld()       back to the lobby, as a match ends (TeamService.Clear + LoadCharacter).
--   UseWaypoint(id)    teleports to any unlocked waypoint of any zone when out of combat
--                      (Config.Online.WaypointCombatLock); another zone's is a zone switch (below).
--   Waypoints unlock by walking within Config.Online.WaypointUnlockRadius; the last one touched is the respawn point.
--
-- Multi-zone (Zones/Index.lua lists them): every zone has its own origin, Config.Online.WorldOrigin +
-- Index.Offsets[id] (4000 studs apart on -X, clear of the arena and the Trials run slots), and builds lazily on its
-- first entry. A hero's saved Zone + Waypoint decide where EnterWorld puts them. A zone's Exits (marked edge
-- passages, axis-aligned boxes in its local frame) take a player who walks in to the connected zone's Entries[from]
-- point; a zone switch (exit, cross-zone waypoint, TravelTo) rebuilds nothing that exists, moves the player's region
-- (MovementValidation), spawn, respawn waypoint, OnlineZone attribute and camps' activation with them, unlocks the
-- new zone's first waypoint and re-sends "Zone". Level gating is a warning toast only. The terrain palette is
-- global, so the server sets a zone's MaterialColors only when no other zone is in use; each client applies its
-- current zone's palette (DungeonLighting, owner "world").
--   Death: back at that waypoint after Config.Online.WorldRespawnDelay seconds.
--   Safe zones: mobs never enter them (MobService SafeZones) and ignore players inside; players inside neither take
--   nor deal damage to world mobs (a CombatService DamageFilter).
--
-- Camps: each camp spawns its Count mobs (levels in its band, Leveling.MobHealthMult / MobDamageMult(level, mobId)
-- health and damage (wave 4), elites by EliteChance; attribute Region = the camp's Region id) through MobService with Level / World / Leash / SafeZones opts, in packs at its Spots. A camp is only
-- simulated while a player is within CampActivateRadius; with nobody within CampDespawnRadius for CampIdleGrace
-- seconds and every mob calm, its mobs are despawned (their number remembered) and come back when someone
-- approaches. Killed mobs come back Respawn seconds after the first kill, once nobody stands in the camp. The live
-- world mobs are capped at MaxWorldMobs. The zone boss spawns on its own timer (Respawn after each kill) with a
-- server-wide "Toast".
--
-- Every other module is optional: OnlineNet, ProfileService, MobService, Leveling, BotService, TrainingService and
-- the kit are required lazily and pcall'd (a warning once each). Without OnlineNet the raw remotes are used; without
-- ProfileService a session-only character per slot stands in.
--
-- API:
--   WorldService.Start()
--   WorldService.EnterWorld(player, slot?) / LeaveWorld(player, respawn?)   respawn false: no lobby character (the
--                      caller spawns the next body; DungeonGateService taking a party into an Online dungeon run)
--   WorldService.ReturnToWorld(player, zoneId, position, facing?)   EnterWorld at `position` (floor point) instead of
--                      the saved waypoint, once (DungeonGateService: back at the gate after an Online dungeon run)
--   WorldService.IsInWorld(player) -> boolean, ZoneOf(player) -> zoneId?
--   WorldService.GetZone(zoneId?) -> zone record? (Region, Origin, FloorY, Waypoints, SafeZones, Camps, Boss, Folder)
--   WorldService.InSafeZone(position, zoneId?) -> boolean
--   WorldService.EnsureZone(zoneId?) -> zone record? (builds it; yields)
--   WorldService.ZoneList(player?) -> { { Id, Name, Level = {min, max}, LevelMin, LevelMax, Origin, Discovered,
--                      Current, Waypoints = {{ Id, Name, Position, Unlocked, Town }} } } (every zone in the Index)
--   WorldService.InCombat(player, seconds?) -> boolean   fought within seconds (default WaypointCombatLock 6)
--   WorldService.TravelTo(player, zoneId, waypointId?) -> boolean: a zone switch (no unlock / combat checks; quests,
--                      dungeon returns), arriving at that waypoint or the zone's first one
-- Debug (TrainingService.RegisterDebugCommand): WorldEnter(player?, slot?), WorldLeave(player?),
--   WorldGoto(campId | waypointId | exitId | "boss" | "gate", player?), WorldTravel(zoneId, player?),
--   WorldSpawnBoss(zoneId?), WorldState(zoneId?).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Config = require(ReplicatedStorage.Shared.Config)
local RemoteGuard = require(script.Parent.Parent.RemoteGuard) -- the global per-player remote budget (ONLINE.md "Launch readiness")
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)

local Services = script.Parent.Parent
local TeamService = require(Services.TeamService)
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CharacterService = require(Services.CharacterService)
local MovementValidationService = require(Services.MovementValidationService)
local SpawnService = require(Services.SpawnService)
local PracticeService = require(Services.PracticeService)

local WorldService = {}

-- (player, zoneId) -> { Waypoint: string?, Delay: number?, Text: string? }?: a world death's respawn (the first hook
-- that answers a table wins). WarService: the Faction War's graveyards and respawn timer. Empty elsewhere.
WorldService.RespawnHooks = {} :: { (Player, string) -> any }
-- (player, zoneId, waypointId) -> string?: a reason refuses waypoint travel there (WarService: the enemy camp).
WorldService.WaypointGates = {} :: { (Player, string, string) -> string? }

local WORLD_TEAM = "World"
local COLLISION_TAG = "TrialsCollision" -- ArenaQuery's TRIALS_TAG: the folders its casts include
local BARRIER = 50 -- tall collision reaches this high, so nothing leaps a cliff or a wall
local GLOW_COLOR = Color3.fromRGB(255, 150, 60)

local Palette = table.freeze({
	Sand = Color3.fromRGB(150, 118, 78),
	SandDark = Color3.fromRGB(128, 98, 62),
	Sandstone = Color3.fromRGB(176, 136, 86),
	SandstoneDark = Color3.fromRGB(118, 84, 50),
	Gold = Color3.fromRGB(214, 162, 52),
	Lapis = Color3.fromRGB(38, 72, 168),
	Glyph = Color3.fromRGB(104, 66, 36),
	Flame = Color3.fromRGB(255, 138, 40),
	Palm = Color3.fromRGB(70, 140, 60),
	Trunk = Color3.fromRGB(120, 86, 52),
	Bronze = Color3.fromRGB(122, 86, 44),
	Canvas = Color3.fromRGB(196, 170, 130),
	Cloth = Color3.fromRGB(150, 52, 40),
	Shadow = Color3.fromRGB(24, 18, 14),
	-- the Lantern Road (zone 2)
	Vermilion = Color3.fromRGB(190, 54, 38),
	Lacquer = Color3.fromRGB(34, 28, 30),
	Stone = Color3.fromRGB(128, 128, 120),
	StoneDark = Color3.fromRGB(88, 88, 86),
	Moss = Color3.fromRGB(86, 110, 60),
	Bark = Color3.fromRGB(86, 56, 42),
	Cedar = Color3.fromRGB(46, 74, 54),
	CedarDark = Color3.fromRGB(34, 58, 46),
	Maple = Color3.fromRGB(186, 64, 40),
	MapleGold = Color3.fromRGB(214, 120, 48),
	Bamboo = Color3.fromRGB(120, 148, 78),
	BambooDark = Color3.fromRGB(84, 114, 60),
	Paper = Color3.fromRGB(255, 206, 140),
	LanternGlow = Color3.fromRGB(255, 168, 88),
	Tile = Color3.fromRGB(58, 62, 74),
	Plaster = Color3.fromRGB(214, 202, 178),
	Rope = Color3.fromRGB(212, 192, 140),
	Spirit = Color3.fromRGB(150, 110, 255),
	-- the Fields of Asphodel (zone 3)
	Marble = Color3.fromRGB(220, 220, 212),
	MarbleDark = Color3.fromRGB(164, 166, 162),
	Cypress = Color3.fromRGB(44, 66, 58),
	CypressDark = Color3.fromRGB(30, 48, 44),
	Ash = Color3.fromRGB(120, 118, 112),
	SoulFire = Color3.fromRGB(120, 255, 226),
	Hull = Color3.fromRGB(46, 40, 38),
	Cloak = Color3.fromRGB(26, 26, 32),
	-- the Waygate worlds (wave 4): Olympus and Frostveil
	GoldLeaf = Color3.fromRGB(240, 196, 92),
	GoldDeep = Color3.fromRGB(186, 134, 52),
	SunGlow = Color3.fromRGB(255, 214, 140),
	LightDeck = Color3.fromRGB(255, 228, 160),
	Olive = Color3.fromRGB(116, 136, 86),
	OliveDark = Color3.fromRGB(90, 108, 70),
	Cloud = Color3.fromRGB(255, 238, 218),
	CloudShade = Color3.fromRGB(246, 210, 176),
	Lava = Color3.fromRGB(255, 120, 36),
	Storm = Color3.fromRGB(140, 196, 255),
	Pine = Color3.fromRGB(40, 70, 56),
	PineDark = Color3.fromRGB(28, 52, 44),
	Snow = Color3.fromRGB(240, 246, 252),
	Timber = Color3.fromRGB(96, 66, 46),
	TimberDark = Color3.fromRGB(64, 44, 34),
	Turf = Color3.fromRGB(92, 106, 80),
	RuneGlow = Color3.fromRGB(120, 220, 255),
	IceBlue = Color3.fromRGB(170, 220, 250),
	Ember = Color3.fromRGB(255, 150, 60),
})

----------------------------------------------------------------------------------------------------
-- Settings and lazy modules
----------------------------------------------------------------------------------------------------

local function setting(key: string, default: any): any
	local online = (Config :: any).Online
	local value = if type(online) == "table" then online[key] else nil
	if value == nil or typeof(value) ~= typeof(default) then
		return default
	end
	return value
end

local warned: { [string]: boolean } = {}
local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn(`[WorldService] {message}`)
	end
end

-- A lazy, pcall'd require of `module` (an Instance path resolved by `find`); nil (warned once) when missing or broken.
local function lazy(name: string, find: () -> Instance?): () -> any
	local cached: any = nil
	local failed = false
	return function()
		if cached ~= nil then
			return cached
		end
		if failed then
			return nil
		end
		local instance = find()
		if not instance or not instance:IsA("ModuleScript") then
			-- not there (yet): try again next time without warning every call
			warnOnce("missing:" .. name, `{name} is not available; carrying on without it.`)
			return nil
		end
		local ok, result = pcall(require, instance)
		if not ok or type(result) ~= "table" then
			failed = true
			warnOnce("broken:" .. name, `{name} failed to load: {result}`)
			return nil
		end
		cached = result
		return result
	end
end

local function child(parent: Instance?, ...: string): Instance?
	local node = parent
	for _, name in { ... } do
		if not node then
			return nil
		end
		node = node:FindFirstChild(name)
	end
	return node
end

local onlineNet = lazy("OnlineNet", function()
	return child(script.Parent, "OnlineNet")
end)
local profileService = lazy("ProfileService", function()
	return child(script.Parent, "ProfileService")
end)
local mobService = lazy("MobService", function()
	return child(Services, "Trials", "MobService")
end)
local eliteService = lazy("EliteService", function()
	return child(script.Parent, "EliteService")
end)
local matchService = lazy("MatchService", function()
	return child(Services, "MatchService")
end)
local botService = lazy("BotService", function()
	return child(Services, "BotService")
end)
local trainingService = lazy("TrainingService", function()
	return child(Services, "TrainingService")
end)
local projectileService = lazy("ProjectileService", function()
	return child(Services, "ProjectileService")
end)
local leveling = lazy("Shared/Online/Leveling", function()
	return child(ReplicatedStorage, "Shared", "Online", "Leveling")
end)
local zoneGround = lazy("Shared/Online/ZoneGround", function()
	return child(ReplicatedStorage, "Shared", "Online", "ZoneGround")
end)
local terrainPainter = lazy("TerrainPainter", function()
	return child(script.Parent, "TerrainPainter")
end)
-- polish step 4: the themed prop kits (PropKit) and the per-zone set dressing lists (ZoneDress)
local propKit = lazy("PropKit", function()
	return child(script.Parent, "PropKit")
end)
local zoneDress = lazy("ZoneDress", function()
	return child(script.Parent, "ZoneDress")
end)
local floraScatter = lazy("FloraScatter", function()
	return child(script.Parent, "FloraScatter")
end)
local mobsData = lazy("Shared/Trials/Mobs", function()
	return child(ReplicatedStorage, "Shared", "Trials", "Mobs")
end)
-- Dungeon kit data by realm (Shared/Trials/Dungeons/Kit_<name>): a zone's `Kit` field picks it (default Necropolis).
local kitCache: { [string]: any } = {}
local function kitData(name: string?): { [string]: any }
	local id = name or "Necropolis"
	local cached = kitCache[id]
	if cached == nil then
		cached = false
		local module = child(ReplicatedStorage, "Shared", "Trials", "Dungeons", "Kit_" .. id)
		if module and module:IsA("ModuleScript") then
			local ok, data = pcall(require, module)
			if ok and type(data) == "table" then
				cached = data
			else
				warnOnce("kitData:" .. id, `Kit_{id} failed to load: {data}`)
			end
		else
			warnOnce("kitData:" .. id, `Shared/Trials/Dungeons/Kit_{id} is not available; its pieces are plain boxes.`)
		end
		kitCache[id] = cached
	end
	return cached or {}
end
local zoneIndex = lazy("Shared/Online/Zones/Index", function()
	return child(ReplicatedStorage, "Shared", "Online", "Zones", "Index")
end)

-- Calls module[fn](...) pcall'd; (ok, result).
local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[fn], ...)
	if not ok then
		warnOnce("call:" .. fn, `{fn} failed: {result}`)
	end
	return ok, result
end

----------------------------------------------------------------------------------------------------
-- Networking (OnlineNet, else the raw remotes)
----------------------------------------------------------------------------------------------------

local function rawRemote(name: string): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild(name)
	return if remote and remote:IsA("RemoteEvent") then remote else nil
end

local function fire(player: Player, kind: string, data: any)
	local net = onlineNet()
	if net and type(net.Fire) == "function" then
		call(net, "Fire", player, kind, data)
		return
	end
	local remote = rawRemote("OnlineEvent")
	if remote and player.Parent == Players then
		remote:FireClient(player, kind, data)
	end
end

local function fireAll(kind: string, data: any)
	local net = onlineNet()
	if net and type(net.FireAll) == "function" then
		call(net, "FireAll", kind, data)
		return
	end
	local remote = rawRemote("OnlineEvent")
	if remote then
		remote:FireAllClients(kind, data)
	end
end

local function toast(player: Player, text: string, kind: string?)
	fire(player, "Toast", { Text = text, Kind = kind or "Info" })
end

----------------------------------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------------------------------

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function yawCFrame(degrees: any): CFrame
	return CFrame.Angles(0, math.rad(tonumber(degrees) or 0), 0)
end

local function v3(t: any): Vector3
	if typeof(t) == "Vector3" then
		return t
	end
	if type(t) ~= "table" then
		return Vector3.zero
	end
	return Vector3.new(tonumber(t[1]) or 0, tonumber(t[2]) or 0, tonumber(t[3]) or 0)
end

local function folder(name: string, parent: Instance): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function makePart(props: { [string]: any }, parent: Instance?, class: string?): BasePart
	local part = Instance.new(class or "Part") :: BasePart
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for k, value in props do
		(part :: any)[k] = value
	end
	part.Parent = parent
	return part
end

-- Cosmetic only: never collides, is never hit by a query or a touch.
local function decor(props: { [string]: any }, parent: Instance?, class: string?): BasePart
	local shadow = props.CastShadow == true
	props.CastShadow = nil
	local part = makePart(props, nil, class)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = shadow
	part.Parent = parent
	return part
end

local function rootHeight(character: Model): number
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid and root and root:IsA("BasePart") then
		return humanoid.HipHeight + root.Size.Y / 2
	end
	return 3
end

local function rootOf(model: Model?): BasePart?
	local root = model and model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local rng = Random.new()

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

type Present = {
	Player: Player,
	Slot: number?,
	Character: any, -- the profile character (ProfileService.Active) or the session stand-in
	ZoneId: string,
	SpawnSlot: number,
	PrevChampion: any,
	Model: Model?,
	LastCombat: number,
	DeathToken: number,
	Waypoint: string,
	ExitClear: boolean?, -- outside every exit box since arriving (an exit only fires when walked into)
	Switching: boolean?, -- a zone switch is under way (it may be building the zone)
}

local zones: { [string]: any } = {}
local present: { [Player]: Present } = {}
local entering: { [Player]: boolean } = {}
local modelOwner: { [Model]: Present } = {}
local mobCamp: { [Model]: any } = {}
local usedSpawnSlots: { [number]: boolean } = {}
local fallbackCharacters: { [Player]: { [number]: any } } = {}
-- ReturnToWorld's one-shot arrival point per player: { ZoneId, Position, Facing } (setSpawnAt consumes it)
local returnPoints: { [Player]: { ZoneId: string, Position: Vector3, Facing: Vector3 } } = {}
local started = false
local mobSignalHooked = false

----------------------------------------------------------------------------------------------------
-- Zone data
----------------------------------------------------------------------------------------------------

local function defaultZoneId(): string
	local index = zoneIndex()
	return if index and type(index.Default) == "string" then index.Default else "Outskirts"
end

-- Every zone id in Zones/Index (in its order), the default first when the index is missing.
local function zoneIds(): { string }
	local index = zoneIndex()
	local list = {}
	if index and type(index.Zones) == "table" then
		for _, id in index.Zones do
			if type(id) == "string" then
				table.insert(list, id)
			end
		end
	end
	if #list == 0 then
		table.insert(list, defaultZoneId())
	end
	return list
end

-- A zone's origin offset from Config.Online.WorldOrigin (Zones/Index Offsets).
local function zoneOffset(zoneId: string?): Vector3
	local index = zoneIndex()
	local offsets = index and index.Offsets
	local offset = if type(offsets) == "table" and zoneId then offsets[zoneId] else nil
	return if typeof(offset) == "Vector3" then offset else Vector3.zero
end

local function loadZoneData(zoneId: string): any?
	if type(zoneId) ~= "string" or zoneId == "" or zoneId == "Index" then
		return nil
	end
	local module = child(ReplicatedStorage, "Shared", "Online", "Zones", zoneId)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, data = pcall(require, module)
	if not ok or type(data) ~= "table" then
		warnOnce("zone:" .. zoneId, `zone {zoneId} failed to load: {data}`)
		return nil
	end
	return data
end

-- The runtime record of a zone (positions in world space), before it is built.
local function newZone(data: any): any
	local origin = setting("WorldOrigin", Vector3.new(-6000, 0, 0)) + zoneOffset(data.Id) + v3(data.Offset)
	local floorY = origin.Y + (data.FloorY or 0)
	local regionData = data.Region or {}
	local center = origin + v3(regionData.Center)
	local region = {
		Center = Vector3.new(center.X, floorY, center.Z),
		FloorY = floorY,
		HalfSizeX = regionData.HalfSizeX or 500,
		HalfSizeZ = regionData.HalfSizeZ or 400,
		CornerCut = 0,
		WallHeight = 12,
		BarrierHeight = BARRIER,
		MaxRootHeightAboveFloor = 8,
		World = true,
		ZoneId = data.Id,
	}
	local function world(p: any): Vector3
		local local3 = v3(p)
		return Vector3.new(origin.X + local3.X, floorY, origin.Z + local3.Z)
	end
	local zone = {
		Id = data.Id,
		Name = data.Name or data.Id,
		Data = data,
		Origin = origin,
		FloorY = floorY,
		Region = region,
		LevelMin = (data.Level and data.Level[1]) or 1,
		LevelMax = (data.Level and data.Level[2]) or 1,
		Waypoints = {},
		WaypointList = {},
		StartWaypoint = data.StartWaypoint,
		SafeZones = {},
		Camps = {},
		CampList = {},
		Boss = nil :: any,
		Gate = nil :: any,
		Town = nil :: any,
		Built = false,
		Building = false,
		Folder = nil :: Instance?,
		Collision = nil :: Instance?,
		World = world,
	}
	for _, w in data.Waypoints or {} do
		local wp = { Id = w.Id, Name = w.Name or w.Id, Position = world(w.Position), Town = w.Town == true }
		zone.Waypoints[w.Id] = wp
		table.insert(zone.WaypointList, wp)
	end
	if not zone.StartWaypoint or not zone.Waypoints[zone.StartWaypoint] then
		zone.StartWaypoint = if zone.WaypointList[1] then zone.WaypointList[1].Id else nil
	end
	for _, s in data.SafeZones or {} do
		table.insert(zone.SafeZones, { Id = s.Id, Name = s.Name, Center = world(s.Center), Radius = s.Radius or 60 })
	end
	for _, c in data.Camps or {} do
		local spots = {}
		for _, spot in c.Spots or {} do
			table.insert(spots, world(spot))
		end
		local campCenter = world(c.Center)
		if #spots == 0 then
			local packs = math.max(c.Packs or 1, 1)
			for i = 1, packs do
				local angle = (i - 1) * math.pi * 2 / packs
				local r = if packs == 1 then 0 else (c.Radius or 40) * 0.45
				table.insert(spots, campCenter + Vector3.new(math.cos(angle) * r, 0, math.sin(angle) * r))
			end
		end
		local camp = {
			Id = c.Id,
			Name = c.Name or c.Id,
			Def = c,
			Region = if type(c.Region) == "string" then c.Region else nil, -- wave 4: Shared/Online/Regions id
			Center = campCenter,
			Radius = c.Radius or 40,
			LevelMin = (c.Level and c.Level[1]) or zone.LevelMin,
			LevelMax = (c.Level and c.Level[2]) or zone.LevelMax,
			-- pack density cap (bot pass 2026-12-19): a camp pulls as one pack (its spots sit inside one aggro range), so
			-- at most CampMaxSize mobs live at once whatever the data says; PackMax caps it with summoned adds
			Count = math.min(c.Count or 5, setting("CampMaxSize", 6)),
			Adds = {} :: { [Model]: boolean },
			Spots = spots,
			Live = {} :: { [Model]: boolean },
			LiveCount = 0,
			Remaining = math.min(c.Count or 5, setting("CampMaxSize", 6)),
			RespawnAt = nil :: number?,
			Active = false,
			IdleSince = nil :: number?,
			Spawned = 0,
		}
		zone.Camps[c.Id] = camp
		table.insert(zone.CampList, camp)
	end
	if type(data.Boss) == "table" then
		local b = data.Boss
		zone.Boss = {
			Id = b.Id,
			Name = b.Name or b.Id,
			MobId = b.MobId,
			Level = b.Level or zone.LevelMax,
			Respawn = b.Respawn or 600,
			Center = world(b.Center),
			Radius = b.Radius or 50,
			Spawn = world(b.Spawn or b.Center),
			Facing = if typeof(b.Facing) == "Vector3" then b.Facing else -Vector3.zAxis,
			Model = nil :: Model?,
			RespawnAt = 0,
		}
	end
	if type(data.Gate) == "table" then
		zone.Gate = { Id = data.Gate.Id, Name = data.Gate.Name, Dungeon = data.Gate.Dungeon, Position = world(data.Gate.Position) }
	end
	-- exits: axis-aligned boxes (local frame) at the zone's edge that lead to zone `To`; entries: where arrivals from
	-- each neighbouring zone appear
	zone.Exits = {}
	for _, e in data.Exits or {} do
		local half = v3(e.HalfSize)
		table.insert(zone.Exits, {
			Id = e.Id,
			Name = e.Name or e.Id,
			To = e.To,
			Center = world(e.Center),
			HalfX = if half.X > 0 then half.X else 12,
			HalfZ = if half.Z > 0 then half.Z else 12,
		})
	end
	zone.Entries = {}
	for from, entry in data.Entries or {} do
		if type(from) == "string" and type(entry) == "table" then
			local facing = if typeof(entry.Facing) == "Vector3" then flat(entry.Facing) else Vector3.zero
			zone.Entries[from] = { Position = world(entry.Position), Facing = if facing.Magnitude > 0.01 then facing.Unit else -Vector3.zAxis }
		end
	end
	if type(data.Town) == "table" then
		local vendors = {}
		for _, vendor in data.Town.Vendors or {} do
			table.insert(vendors, { Id = vendor.Id, Name = vendor.Name, Position = world(vendor.Position) })
		end
		zone.Town = {
			Id = data.Town.Id,
			Name = data.Town.Name,
			Center = world(data.Town.Center),
			Stash = if data.Town.Stash then world(data.Town.Stash) else nil,
			Vendors = vendors,
		}
	end
	return zone
end

local function inSafeZone(zone: any, position: Vector3): boolean
	for _, s in zone.SafeZones do
		if flat(position - s.Center).Magnitude <= s.Radius then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- Building: terrain
----------------------------------------------------------------------------------------------------

local function materialOf(name: any): Enum.Material
	if typeof(name) == "EnumItem" then
		return name :: Enum.Material
	end
	local ok, material = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	return if ok and material then material else Enum.Material.Sand
end

local CHUNK = 256 -- big fills are split into blocks no wider than this

local function fillBlockChunked(terrain: Terrain, center: Vector3, size: Vector3, material: Enum.Material)
	local nx, nz = math.max(math.ceil(size.X / CHUNK), 1), math.max(math.ceil(size.Z / CHUNK), 1)
	local cx, cz = size.X / nx, size.Z / nz
	for i = 0, nx - 1 do
		for j = 0, nz - 1 do
			local at = Vector3.new(center.X - size.X / 2 + cx * (i + 0.5), center.Y, center.Z - size.Z / 2 + cz * (j + 0.5))
			terrain:FillBlock(CFrame.new(at), Vector3.new(cx, size.Y, cz), material)
		end
	end
end

local function fillShape(terrain: Terrain, zone: any, shape: any)
	-- a fill name that is not a terrain material (Marble) is laid as the zone's stand-in (ZoneGround Fill), which
	-- the ground painter turns into its custom material
	local fillName = shape.Material
	local ground = zoneGround()
	if ground and type(fillName) == "string" then
		fillName = ground.FillMaterial(zone.Id, fillName)
	end
	local material = materialOf(fillName)
	local center = zone.Origin + v3(shape.Center)
	local kind = shape.Shape
	if kind == "Block" then
		local size = v3(shape.Size)
		local yaw = tonumber(shape.Yaw) or 0
		if yaw == 0 and (size.X > CHUNK or size.Z > CHUNK) then
			fillBlockChunked(terrain, center, size, material)
		else
			terrain:FillBlock(CFrame.new(center) * yawCFrame(yaw), size, material)
		end
	elseif kind == "Ball" then
		terrain:FillBall(center, tonumber(shape.Radius) or 8, material)
	elseif kind == "Cylinder" then
		terrain:FillCylinder(CFrame.new(center), tonumber(shape.Height) or 4, tonumber(shape.Radius) or 8, material)
	elseif kind == "Wedge" then
		terrain:FillWedge(CFrame.new(center) * yawCFrame(shape.Yaw), v3(shape.Size), material)
	end
end

-- The collision footprint of a terrain shape: { { CFrame, Vector3 } } (boxes from just under the floor to BARRIER).
-- Rounds (balls, cylinders) get an octagon of two crossed squares inscribed in their cross-section at the floor.
local function shapeCollision(zone: any, shape: any): { { any } }
	if shape.Solid == false or shape.Material == "Air" then
		return {}
	end
	local floor = zone.FloorY
	local center = zone.Origin + v3(shape.Center)
	local kind = shape.Shape
	local boxes = {}
	local function base(at: Vector3): CFrame
		return CFrame.new(at.X, floor - 2 + BARRIER / 2, at.Z)
	end
	if kind == "Block" or kind == "Wedge" then
		local size = v3(shape.Size)
		local top, bottom = center.Y + size.Y / 2, center.Y - size.Y / 2
		if (shape.Solid ~= true and top <= floor + 1.5) or bottom >= floor + BARRIER then
			return boxes
		end
		table.insert(boxes, { base(center) * yawCFrame(shape.Yaw), Vector3.new(size.X, BARRIER, size.Z) })
		return boxes
	end
	local radius = tonumber(shape.Radius) or 8
	local footprint
	if kind == "Ball" then
		if shape.Solid ~= true and center.Y + radius <= floor + 1.5 then
			return boxes
		end
		local h = floor + 1 - center.Y -- the cross-section a stud above the floor
		if h <= 0 then
			footprint = radius -- the ball's widest part is above the floor
		elseif h < radius then
			footprint = math.sqrt(radius * radius - h * h)
		else
			return boxes
		end
	elseif kind == "Cylinder" then
		local height = tonumber(shape.Height) or 4
		if (shape.Solid ~= true and center.Y + height / 2 <= floor + 1.5) or center.Y - height / 2 >= floor + BARRIER then
			return boxes
		end
		footprint = radius
	else
		return boxes
	end
	if footprint < 1 then
		return boxes
	end
	local side = footprint * math.sqrt(2) * 0.96
	table.insert(boxes, { base(center), Vector3.new(side, BARRIER, side) })
	table.insert(boxes, { base(center) * CFrame.Angles(0, math.rad(45), 0), Vector3.new(side, BARRIER, side) })
	return boxes
end

local function addCollision(zone: any, cf: CFrame, size: Vector3, name: string?)
	makePart({
		Name = name or "Collision",
		Size = Vector3.new(math.max(size.X, 0.2), math.max(size.Y, 0.2), math.max(size.Z, 0.2)),
		CFrame = cf,
		Transparency = 1,
		CanTouch = false,
		CastShadow = false,
	}, zone.Collision)
end

-- Kit-style local box { x, y, z, sx, sy, sz, yaw } in frame `cf` (scaled); tall boxes (6+) reach BARRIER.
local function addLocalBox(zone: any, cf: CFrame, c: any, scale: number)
	local size = Vector3.new(tonumber(c[4]) or 2, tonumber(c[5]) or 2, tonumber(c[6]) or 2) * scale
	local center = cf * CFrame.new(Vector3.new(tonumber(c[1]) or 0, tonumber(c[2]) or 0, tonumber(c[3]) or 0) * scale) * yawCFrame(c[7])
	if size.Y >= 6 then
		local bottom = center.Position.Y - size.Y / 2
		local height = math.max(size.Y, BARRIER)
		center = CFrame.new(center.Position.X, bottom + height / 2, center.Position.Z) * center.Rotation
		size = Vector3.new(size.X, height, size.Z)
	end
	addCollision(zone, center, size, "PropCollision")
end

----------------------------------------------------------------------------------------------------
-- Building: props
----------------------------------------------------------------------------------------------------

local function findKit(name: string?): Instance?
	return child(ReplicatedStorage, "VfxMeshes", "Dungeon", name or "Necropolis")
end

-- The greybox stand-ins' look: desert sandstone by default, the zone's own `Greybox` colours otherwise.
local function greyboxLook(ctx: any): any
	local g = ctx.Zone.Data and ctx.Zone.Data.Greybox
	if type(g) ~= "table" then
		return { Material = Enum.Material.Sandstone, Color = Palette.Sandstone, Dark = Palette.SandstoneDark, Floor = Palette.SandDark }
	end
	local material = Enum.Material.Sandstone
	pcall(function()
		material = (Enum.Material :: any)[g.Material or "Sandstone"]
	end)
	return { Material = material, Color = g.Color or Palette.Sandstone, Dark = g.Dark or Palette.SandstoneDark, Floor = g.Floor or Palette.SandDark }
end

local function setVisual(part: BasePart, shadow: boolean)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = shadow
end

-- Flame particles on a part (the engine's fire sprite): `size` is about the flame's width in studs. Used for the kit's
-- flame pieces and the procedural braziers, so no fire in the world is a bare neon blob (polish step 4).
local FIRE_SPRITE = "rbxasset://textures/particles/fire_main.dds"
local function addFlameParticles(part: BasePart, color: Color3, secondary: Color3, size: number)
	local e = Instance.new("ParticleEmitter")
	e.Name = "Flames"
	e.Texture = FIRE_SPRITE
	e.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, color:Lerp(Color3.new(1, 0.95, 0.8), 0.5)),
		ColorSequenceKeypoint.new(0.45, color),
		ColorSequenceKeypoint.new(1, secondary),
	})
	e.LightEmission = 1 -- the fire sprite has a black ground: it needs full additive blending
	e.LightInfluence = 0
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1 * size), NumberSequenceKeypoint.new(0.6, 0.75 * size), NumberSequenceKeypoint.new(1, 0.12 * size) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(0.7, 0.55), NumberSequenceKeypoint.new(1, 1) })
	e.Lifetime = NumberRange.new(0.45, 0.8)
	e.Rate = math.clamp(10 + size * 5, 10, 36)
	e.Speed = NumberRange.new(1.4 * size, 2.6 * size)
	e.SpreadAngle = Vector2.new(10, 10)
	e.Rotation = NumberRange.new(-30, 30)
	e.RotSpeed = NumberRange.new(-60, 60)
	e.Acceleration = Vector3.new(0, 1.2 * size, 0)
	e.Parent = part
end

-- The flame colour for the kit piece being placed (placeKitPiece sets it: the Asphodel kit burns pale sea-green soul-fire
-- in the open world; nil is the kit's warm fire).
local flameTint: Color3? = nil

-- The kit's flame pieces (flame_*, onibi_*) read as solid neon toys, and the Asphodel kit's as teal-textured stone: a
-- see-through core in the zone's fire colour with real flame particles rising off it (polish step 4).
local function burnFlame(parts: { BasePart })
	for _, part in parts do
		part.Material = Enum.Material.Neon
		if part:IsA("MeshPart") then
			pcall(function()
				(part :: MeshPart).TextureID = ""
			end)
		end
		for _, child in part:GetChildren() do
			if child:IsA("SurfaceAppearance") then
				child:Destroy()
			end
		end
		part.Transparency = 0.4
		part.Color = if flameTint then flameTint:Lerp(Color3.new(1, 1, 1), 0.2) else Color3.fromRGB(255, 170, 90)
	end
	if parts[1] then
		local tint = flameTint or GLOW_COLOR
		addFlameParticles(parts[1], tint, if flameTint then flameTint:Lerp(Color3.fromRGB(60, 90, 110), 0.5) else Color3.fromRGB(255, 90, 30), parts[1].Size.X)
	end
end

-- A kit piece (MeshPart or Model) with its ground-centre pivot at `cf` (DungeonBuilder's clonePiece).
local function clonePiece(template: Instance, cf: CFrame, scale: number, info: any?): (Instance?, { BasePart })
	local clone = template:Clone()
	local parts: { BasePart } = {}
	if clone:IsA("BasePart") then
		if scale ~= 1 then
			clone.Size *= scale
		end
		if info and info.Offset then
			clone.PivotOffset = CFrame.new(-v3(info.Offset) * scale)
		elseif scale ~= 1 then
			local pivot = clone.PivotOffset
			clone.PivotOffset = CFrame.new(pivot.Position * scale) * pivot.Rotation
		end
		clone:PivotTo(cf)
		table.insert(parts, clone)
	elseif clone:IsA("Model") then
		if scale ~= 1 then
			pcall(function()
				clone:ScaleTo(clone:GetScale() * scale)
			end)
		end
		clone:PivotTo(cf)
		for _, d in clone:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(parts, d)
			end
		end
	else
		clone:Destroy()
		return nil, parts
	end
	if info and info.Glow then
		-- the kit's flame domes (flame_*, onibi_*) read as solid neon toys: a soft, see-through core with real flame
		-- particles rising off it (polish step 4); paper lanterns keep their glow
		for _, part in parts do
			part.Material = Enum.Material.Neon
			part.Color = GLOW_COLOR
		end
	end
	if string.match(template.Name, "^flame") ~= nil or string.match(template.Name, "^onibi") ~= nil then
		burnFlame(parts)
	end
	return clone, parts
end

local function isTall(info: any?, height: number): boolean
	local kind = info and info.Kind
	if kind == "wall" or kind == "door" then
		return true
	elseif kind == "floor" or kind == "overlay" or kind == "wall_low" or kind == "glow" or kind == "light" then
		return false
	end
	return height > 6
end

type Ctx = {
	Zone: any,
	Pieces: Instance,
	Tall: Instance,
	Decor: Instance,
	Lights: Instance,
	Markers: Instance,
	LightList: { PointLight },
	Kit: Instance?,
	KitData: { [string]: any },
	Rng: Random,
}

local function addLight(ctx: Ctx, at: Vector3, color: Color3, range: number, brightness: number): PointLight
	local anchor = decor({ Name = "LightAnchor", Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(at), Transparency = 1 }, ctx.Lights)
	local light = Instance.new("PointLight")
	light.Color = color
	-- the zone's LightScale (0..1): the kit's torches are tuned for dark dungeons; under an open sun they only need
	-- a warm glint, or every brazier bleaches the sand round it
	local scale = tonumber(ctx.Zone.Data and ctx.Zone.Data.LightScale) or 1
	light.Range = range * (0.6 + 0.4 * scale)
	light.Brightness = brightness * scale
	light.Shadows = false
	light.Parent = anchor
	table.insert(ctx.LightList, light)
	return light
end

local KIT_FIRE: { [string]: Color3 } = {
	Olympus = Color3.fromRGB(255, 176, 96),
	Frostveil = Color3.fromRGB(255, 170, 90),
	Labyrinth = Color3.fromRGB(255, 176, 96),
	Gehenna = Color3.fromRGB(255, 140, 60),
	Pandemonium = Color3.fromRGB(196, 140, 255),
	Sundered = Color3.fromRGB(255, 176, 96),
}

-- The kit's light colour as an open-world zone shows it: the Asphodel kit's dungeon teal (90, 255, 204) is softened
-- toward a pale sea-green (about 150, 230, 210) under the open sky (polish step 4; the Trials keep the kit's own).
local function kitLightColor(ctx: Ctx, l: any): Color3
	local color = Color3.new(tonumber(l[5]) or 1, tonumber(l[6]) or 0.6, tonumber(l[7]) or 0.3)
	if ctx.Zone.Data and ctx.Zone.Data.Kit == "Asphodel" then
		-- the other worlds borrow the Asphodel kit's pieces: their fires burn their own colour, not its soul-teal
		local own = KIT_FIRE[ctx.Zone.Id]
		color = if own then own else color:Lerp(Color3.fromRGB(200, 206, 212), 0.45)
	end
	return color
end

-- The kit's lights for a piece (piece-local { x, y, z, range, r, g, b, brightness }).
local function addKitLights(ctx: Ctx, info: any?, cf: CFrame, scale: number)
	for _, l in (info and info.Lights) or {} do
		local at = (cf * CFrame.new(Vector3.new(tonumber(l[1]) or 0, tonumber(l[2]) or 4, tonumber(l[3]) or 0) * scale)).Position
		addLight(ctx, at, kitLightColor(ctx, l), (tonumber(l[4]) or 24) * scale, tonumber(l[8]) or 1.5)
	end
end

local function greyboxBrazier(ctx: Ctx, cf: CFrame, scale: number, info: any?)
	local size = if info and info.Size then v3(info.Size) * scale else Vector3.new(3.6, 3.7, 3.6) * scale
	local at = cf.Position
	-- themed zones colour the flame by the kit's own light (Asphodel's teal soul-fire, Yomi's blue onibi)
	local flame = Palette.Flame
	local kitLight = info and info.Lights and info.Lights[1]
	if ctx.Zone.Data and ctx.Zone.Data.Theme and kitLight then
		flame = kitLightColor(ctx, kitLight)
	end
	decor({ Name = "BrazierStand", Size = Vector3.new(size.X * 0.45, size.Y * 0.8, size.Z * 0.45), CFrame = CFrame.new(at + Vector3.new(0, size.Y * 0.4, 0)), Material = Enum.Material.Metal, Color = Palette.Gold }, ctx.Pieces)
	decor({ Name = "BrazierBowl", Shape = Enum.PartType.Cylinder, Size = Vector3.new(size.Y * 0.25, size.X, size.Z), CFrame = CFrame.new(at + Vector3.new(0, size.Y * 0.85, 0)) * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Metal, Color = Palette.SandstoneDark }, ctx.Pieces)
	local flamePart = decor({ Name = "BrazierFlame", Size = Vector3.new(1.3, 2, 1.3) * scale * (size.X / 3.6), CFrame = CFrame.new(at + Vector3.new(0, size.Y + 0.9 * scale, 0)), Material = Enum.Material.Neon, Color = flame, Transparency = 0.2 }, ctx.Pieces)
	local flameMesh = Instance.new("SpecialMesh")
	flameMesh.MeshType = Enum.MeshType.Sphere
	flameMesh.Parent = flamePart
	addFlameParticles(flamePart, flame, flame:Lerp(Color3.new(0.5, 0.1, 0.05), 0.5), 1.8 * scale * (size.X / 3.6))
	if not (info and info.Lights) then
		addLight(ctx, at + Vector3.new(0, size.Y + 2, 0), flame, 28, 1.8)
	end
end

-- A plain part standing in for a kit piece that isn't imported (DungeonBuilder's fallbackPart, plus doors drawn as
-- two posts and a lintel, and walls kept thin).
local function fallbackPiece(ctx: Ctx, pieceId: string, info: any?, cf: CFrame, scale: number)
	local kind = info and info.Kind
	if kind == "overlay" or kind == "glow" then
		return -- sand drifts and flames: nothing worth a box (greybox braziers draw their own flame)
	end
	if kind == "light" then
		greyboxBrazier(ctx, cf, scale, info)
		return
	end
	local look = greyboxLook(ctx)
	local size = if info and info.Size then v3(info.Size) * scale else Vector3.new(3, 3, 3) * scale
	local offset = if info and info.Offset then v3(info.Offset) * scale else Vector3.new(0, size.Y / 2, 0)
	if kind == "door" and info.Collision then
		for _, c in info.Collision do
			local post = Vector3.new(tonumber(c[4]) or 3, tonumber(c[5]) or 11, tonumber(c[6]) or 3) * scale
			local postCf = cf * CFrame.new(Vector3.new(tonumber(c[1]) or 0, tonumber(c[2]) or 0, tonumber(c[3]) or 0) * scale)
			local p = decor({ Name = pieceId .. "_Post", Size = post, CFrame = postCf, Material = look.Material, Color = look.Color, CastShadow = true }, ctx.Tall)
			p:SetAttribute("Fade", true)
		end
		local lintel = decor({
			Name = pieceId .. "_Lintel",
			Size = Vector3.new(size.X, 2.4 * scale, size.Z * 0.8),
			CFrame = cf * CFrame.new(0, size.Y - 1.2 * scale, 0),
			Material = look.Material,
			Color = look.Dark,
			CastShadow = true,
		}, ctx.Tall)
		lintel:SetAttribute("Fade", true)
		return
	end
	if kind == "wall" or kind == "wall_low" then
		size = Vector3.new(size.X, size.Y, math.min(size.Z, if kind == "wall" then 3 else 2.5))
		offset = Vector3.new(0, size.Y / 2, 0)
	end
	local tall = isTall(info, size.Y)
	local floorish = kind == "floor"
	local part = decor({
		Name = pieceId,
		Size = Vector3.new(math.max(size.X, 0.2), math.max(size.Y, 0.2), math.max(size.Z, 0.2)),
		CFrame = cf * CFrame.new(offset),
		Material = if floorish then Enum.Material.Slate else look.Material,
		Color = if floorish then look.Floor elseif tall then look.Color else look.Dark,
		CastShadow = tall,
	}, if tall then ctx.Tall else ctx.Pieces)
	if tall then
		part:SetAttribute("Fade", true)
	end
end

-- A kit piece by id at `cf`: the imported mesh (with its children and lights), else the greybox stand-in; plus its
-- kit collision.
local function placeKitPiece(ctx: Ctx, pieceId: string, cf: CFrame, scale: number, options: any?)
	local info = ctx.KitData[pieceId]
	flameTint = if ctx.Zone.Data and ctx.Zone.Data.Kit == "Asphodel" then (KIT_FIRE[ctx.Zone.Id] or Color3.fromRGB(150, 230, 210)) else nil
	if info and info.Kind == "floor" then
		cf += Vector3.new(0, 0.06, 0) -- tiles sit a hair above the terrain so they never z-fight it
	end
	local template = ctx.Kit and ctx.Kit:FindFirstChild(pieceId)
	if template then
		local clone, parts = clonePiece(template, cf, scale, info)
		if clone then
			local height = if info and info.Size then v3(info.Size).Y * scale else 0
			if height == 0 then
				for _, part in parts do
					height = math.max(height, part.Size.Y)
				end
			end
			local tall = isTall(info, height)
			for _, part in parts do
				setVisual(part, tall)
				if tall then
					part:SetAttribute("Fade", true)
				end
			end
			-- polish step 4: the Asphodel kit's lamp crystals are dungeon-teal neon; under the open sky they are toned
			-- to a pale sea-green glass (the kit's flames are left to clonePiece)
			if ctx.Zone.Data and ctx.Zone.Data.Kit == "Asphodel" and not string.match(pieceId, "^flame") then
				for _, part in parts do
					local h, sat, val = part.Color:ToHSV()
					if part.Material == Enum.Material.Neon and sat > 0.4 then
						part.Color = Color3.fromHSV(h, sat * 0.45, math.min(val, 0.85))
						part.Material = Enum.Material.Glass
						part.Transparency = math.max(part.Transparency, 0.15)
					end
				end
			end
			clone.Parent = if tall then ctx.Tall else ctx.Pieces
			local ink = ctx.Kit and ctx.Kit:FindFirstChild(pieceId .. "_Ink")
			if ink then
				local inkClone, inkParts = clonePiece(ink, cf, scale, ctx.KitData[pieceId .. "_Ink"] or info)
				if inkClone then
					for _, part in inkParts do
						setVisual(part, false)
						if tall then
							part:SetAttribute("Fade", true)
						end
					end
					inkClone.Parent = if tall then ctx.Tall else ctx.Pieces
				end
			end
			for _, c in (info and info.Children) or {} do
				local childId = c[1]
				local childTemplate = type(childId) == "string" and ctx.Kit:FindFirstChild(childId)
				if childTemplate then
					local childCf = cf * CFrame.new(Vector3.new(tonumber(c[2]) or 0, tonumber(c[3]) or 0, tonumber(c[4]) or 0) * scale)
					local childClone, childParts = clonePiece(childTemplate, childCf, scale * (tonumber(c[5]) or 1), ctx.KitData[childId])
					if childClone then
						for _, part in childParts do
							setVisual(part, false)
						end
						childClone.Parent = ctx.Pieces
					end
				end
			end
		end
	else
		fallbackPiece(ctx, pieceId, info, cf, scale)
	end
	addKitLights(ctx, info, cf, scale)
	if not (options and options.NoCollision) then
		for _, c in (info and info.Collision) or {} do
			addLocalBox(ctx.Zone, cf, c, scale)
		end
	end
end

-- WorldService's own props ------------------------------------------------------------------------------------

local Procedural: { [string]: (Ctx, CFrame, number, any?) -> () } = {}
local propKitInstalled = false

-- A date palm (polish step 6: it was a flat seven-slab star on a straight post). A two-piece trunk that curves with
-- its lean and thins toward the crown, and seven fronds that each rise and then droop (an inner and an
-- outer blade), so the crown reads as an arching umbrella with a dark centre from the iso camera. 19 parts.
function Procedural.Palm(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local at = cf.Position
	local leanX, leanZ = math.rad(r:NextNumber(-9, 9)), math.rad(r:NextNumber(-9, 9))
	local height = r:NextNumber(10, 15) * scale
	local lower = height * 0.55
	local upper = height - lower + 0.3 * scale
	local trunkA = CFrame.new(at) * CFrame.Angles(leanX * 0.6, 0, leanZ * 0.6) * CFrame.new(0, lower / 2, 0)
	decor({ Name = "PalmTrunk", Shape = Enum.PartType.Cylinder, Size = Vector3.new(lower, 1.2 * scale, 1.2 * scale), CFrame = trunkA * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Wood, Color = Palette.Trunk, CastShadow = true }, ctx.Decor)
	local joint = trunkA * CFrame.new(0, lower / 2, 0)
	local trunkB = CFrame.new(joint.Position) * CFrame.Angles(leanX * 1.5, 0, leanZ * 1.5) * CFrame.new(0, upper / 2 - 0.15 * scale, 0)
	decor({ Name = "PalmTrunk", Shape = Enum.PartType.Cylinder, Size = Vector3.new(upper, 0.95 * scale, 0.95 * scale), CFrame = trunkB * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Wood, Color = Palette.Trunk:Lerp(Color3.new(0, 0, 0), 0.12), CastShadow = true }, ctx.Decor)
	local top = (trunkB * CFrame.new(0, upper / 2, 0)).Position
	local leaf = Palette.Palm
	local dark = leaf:Lerp(Color3.fromRGB(30, 50, 26), 0.35)
	local light = leaf:Lerp(Color3.fromRGB(170, 176, 80), 0.25)
	for i = 0, 6 do
		local yaw = math.rad(i * 360 / 7 + r:NextNumber(-14, 14))
		local rise = math.rad(r:NextNumber(14, 26))
		local base = CFrame.new(top) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(rise, 0, 0)
		-- inner blade: rises out of the crown
		local inner = base * CFrame.new(0, 0, -1.7 * scale)
		decor({ Name = "PalmFrond", Size = Vector3.new(1.8, 0.22, 3.6) * scale, CFrame = inner, Material = Enum.Material.Grass, Color = dark, CastShadow = true }, ctx.Decor)
		-- outer blade: hangs down from the inner one's tip, narrower and lighter
		local droop = math.rad(r:NextNumber(38, 54))
		local outer = base * CFrame.new(0, 0, -3.4 * scale) * CFrame.Angles(-droop - rise, 0, 0) * CFrame.new(0, 0, -1.7 * scale)
		decor({ Name = "PalmFrond", Size = Vector3.new(1.3, 0.2, 3.5) * scale, CFrame = outer, Material = Enum.Material.Grass, Color = if i % 2 == 0 then leaf else light, CastShadow = true }, ctx.Decor)
	end
	for i = 0, 2 do
		local yaw = math.rad(i * 120 + 30)
		decor({ Name = "Date", Shape = Enum.PartType.Ball, Size = Vector3.new(0.8, 0.8, 0.8) * scale, CFrame = CFrame.new(top + Vector3.new(math.cos(yaw) * 0.6, -0.6, math.sin(yaw) * 0.6) * scale), Material = Enum.Material.SmoothPlastic, Color = Palette.Bronze }, ctx.Decor)
	end
	addCollision(ctx.Zone, CFrame.new(at.X, ctx.Zone.FloorY - 2 + BARRIER / 2, at.Z), Vector3.new(1.6, BARRIER, 1.6) * Vector3.new(scale, 1, scale), "PalmCollision")
end

-- Ground clutter (the zone's Scatter list): small, cheap, non-colliding decor so the desert floor reads as a place at
-- the game camera's distance. Never collision: players and mobs walk through them.
local CLUTTER = {
	RockA = Color3.fromRGB(132, 104, 82),
	RockB = Color3.fromRGB(160, 126, 92),
	RockC = Color3.fromRGB(104, 84, 72),
	Shrub = Color3.fromRGB(122, 92, 58),
	ShrubLeaf = Color3.fromRGB(150, 140, 78),
	Bone = Color3.fromRGB(206, 188, 156), -- sun-bleached but not glowing white against the sand
	Tuft = Color3.fromRGB(122, 150, 64),
	TuftDry = Color3.fromRGB(184, 160, 92),
}

-- A clutter colour: the zone's `ClutterColors[key]` (a Color3, or a list for Rock), else the desert default.
local function clutterColor(ctx: Ctx, key: string, default: any): any
	local colors = ctx.Zone.Data and ctx.Zone.Data.ClutterColors
	local value = if type(colors) == "table" then colors[key] else nil
	return if value ~= nil then value else default
end

local function clutterPart(ctx: Ctx, props: { [string]: any })
	props.CanCollide = false
	props.CanQuery = false
	props.CanTouch = false
	return decor(props, ctx.Decor)
end

-- A cluster of 2-4 faceted stones half sunk in the sand.
function Procedural.Rock(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local colors = clutterColor(ctx, "Rock", { CLUTTER.RockA, CLUTTER.RockB, CLUTTER.RockC })
	for i = 1, r:NextInteger(2, 4) do
		local size = Vector3.new(r:NextNumber(1.4, 3.2), r:NextNumber(0.9, 2.2), r:NextNumber(1.4, 3)) * scale * (if i == 1 then 1.3 else 0.8)
		local offset = Vector3.new(r:NextNumber(-2, 2), size.Y * 0.25, r:NextNumber(-2, 2)) * (if i == 1 then 0 else 1)
		local tilt = CFrame.Angles(math.rad(r:NextNumber(-25, 25)), math.rad(r:NextNumber(0, 360)), math.rad(r:NextNumber(-25, 25)))
		clutterPart(ctx, { Name = "Stone", Size = size, CFrame = CFrame.new(cf.Position + offset) * tilt, Material = Enum.Material.Slate, Color = colors[r:NextInteger(1, #colors)], CastShadow = true })
	end
end

-- A dry desert shrub: a few twisted stems and a sparse crown.
function Procedural.Shrub(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	scale *= 1.7 -- readable at the game camera's distance
	local at = cf.Position
	for _ = 1, r:NextInteger(3, 5) do
		local yaw, lean = math.rad(r:NextNumber(0, 360)), math.rad(r:NextNumber(20, 50))
		local length = r:NextNumber(1.6, 3) * scale
		local stem = CFrame.new(at) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(lean, 0, 0) * CFrame.new(0, length / 2, 0)
		clutterPart(ctx, { Name = "ShrubStem", Size = Vector3.new(0.22, length, 0.22) * Vector3.new(scale, 1, scale), CFrame = stem, Material = Enum.Material.Wood, Color = clutterColor(ctx, "Shrub", CLUTTER.Shrub) })
		clutterPart(ctx, { Name = "ShrubLeaves", Shape = Enum.PartType.Ball, Size = Vector3.one * r:NextNumber(0.8, 1.4) * scale, CFrame = stem * CFrame.new(0, length / 2, 0), Material = Enum.Material.Grass, Color = clutterColor(ctx, "ShrubLeaf", CLUTTER.ShrubLeaf), CastShadow = true })
	end
end

-- Bleached bones: a skull-ish knob and a few long bones / ribs.
function Procedural.Bones(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local at = cf.Position
	clutterPart(ctx, { Name = "Skull", Shape = Enum.PartType.Ball, Size = Vector3.new(1.3, 1.1, 1.5) * scale, CFrame = CFrame.new(at + Vector3.new(0, 0.35 * scale, 0)), Material = Enum.Material.SmoothPlastic, Color = CLUTTER.Bone })
	for i = 1, r:NextInteger(3, 6) do
		local yaw = math.rad(r:NextNumber(0, 360))
		local length = r:NextNumber(1.2, 2.6) * scale
		local bone = CFrame.new(at + Vector3.new(r:NextNumber(-2, 2), 0.15, r:NextNumber(-2, 2)) * scale) * CFrame.Angles(0, yaw, math.rad(r:NextNumber(-10, 10)))
		clutterPart(ctx, { Name = "Bone", Shape = if i % 2 == 0 then Enum.PartType.Cylinder else Enum.PartType.Block, Size = Vector3.new(length, 0.28 * scale, 0.28 * scale), CFrame = bone, Material = Enum.Material.SmoothPlastic, Color = CLUTTER.Bone })
	end
end

-- A tuft of grass blades (green near water, straw elsewhere: options { Dry = true }).
function Procedural.Tuft(ctx: Ctx, cf: CFrame, scale: number, options: any)
	local r = ctx.Rng
	local at = cf.Position
	local color = if type(options) == "table" and options.Dry then clutterColor(ctx, "TuftDry", CLUTTER.TuftDry) else clutterColor(ctx, "Tuft", CLUTTER.Tuft)
	for _ = 1, r:NextInteger(4, 7) do
		local length = r:NextNumber(1, 2.2) * scale
		local blade = CFrame.new(at + Vector3.new(r:NextNumber(-0.8, 0.8), 0, r:NextNumber(-0.8, 0.8)) * scale)
			* CFrame.Angles(0, math.rad(r:NextNumber(0, 360)), 0)
			* CFrame.Angles(math.rad(r:NextNumber(-30, 30)), 0, 0)
			* CFrame.new(0, length / 2, 0)
		clutterPart(ctx, { Name = "Blade", Size = Vector3.new(0.3, length, 0.08) * Vector3.new(scale, 1, scale), CFrame = blade, Material = Enum.Material.Grass, Color = color })
	end
end

local function marker(ctx: Ctx, name: string, cf: CFrame, size: Vector3, attributes: { [string]: any }): BasePart
	local part = decor({ Name = name, Size = size, CFrame = cf, Transparency = 1 }, ctx.Markers)
	for k, value in attributes do
		part:SetAttribute(k, value)
	end
	return part
end

local themedWaypoint: (Ctx, CFrame, number, any?) -> () -- zones 2-3 (below)

function Procedural.Waypoint(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local theme = ctx.Zone.Data and ctx.Zone.Data.Theme
	if theme == "Olympus" or theme == "Frostveil" or theme == "Labyrinth" or theme == "Gehenna" or theme == "Pandemonium" then
		Procedural.WorldWaypoint(ctx, cf, scale, options) -- the Waygate worlds (below)
		return
	end
	if theme == "Yomi" or theme == "Asphodel" then
		themedWaypoint(ctx, cf, scale, options)
		return
	end
	local id = options and options.Id or "Waypoint"
	local wp = ctx.Zone.Waypoints[id]
	local at = cf.Position
	decor({ Name = "WaypointPlinth", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, 15, 15) * scale, CFrame = CFrame.new(at + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Sandstone, Color = Palette.SandstoneDark }, ctx.Decor)
	-- a soft pale-gold glow: at Palette.Gold, opaque, the neon ring was the most saturated thing on screen (polish step 2)
	decor({ Name = "WaypointRing", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 12, 12) * scale, CFrame = CFrame.new(at + Vector3.new(0, 0.32, 0)) * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Neon, Color = Color3.fromRGB(226, 190, 126), Transparency = 0.45 }, ctx.Decor)
	decor({ Name = "WaypointInner", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.34, 10.6, 10.6) * scale, CFrame = CFrame.new(at + Vector3.new(0, 0.33, 0)) * CFrame.Angles(0, 0, math.rad(90)), Material = Enum.Material.Sandstone, Color = Palette.Sandstone }, ctx.Decor)
	if ctx.Kit and ctx.Kit:FindFirstChild("obelisk_0") then
		placeKitPiece(ctx, "obelisk_0", cf, scale, { NoCollision = true })
	else
		decor({ Name = "ObeliskBase", Size = Vector3.new(4.4, 1.6, 4.4) * scale, CFrame = CFrame.new(at + Vector3.new(0, 0.8, 0) * scale), Material = Enum.Material.Sandstone, Color = Palette.SandstoneDark, CastShadow = true }, ctx.Decor)
		local obelisk = decor({ Name = "Obelisk", Size = Vector3.new(2.6, 12, 2.6) * scale, CFrame = CFrame.new(at + Vector3.new(0, 7.6, 0) * scale), Material = Enum.Material.Sandstone, Color = Palette.Sandstone, CastShadow = true }, ctx.Tall)
		obelisk:SetAttribute("Fade", true)
		decor({ Name = "ObeliskGlyphs", Size = Vector3.new(1.2, 8.4, 2.7) * scale, CFrame = CFrame.new(at + Vector3.new(0, 7, 0) * scale), Material = Enum.Material.SmoothPlastic, Color = Palette.Glyph }, ctx.Decor)
		decor({ Name = "ObeliskCap", Size = Vector3.new(1.9, 1.9, 1.9) * scale, CFrame = CFrame.new(at + Vector3.new(0, 14.2, 0) * scale) * CFrame.Angles(math.rad(45), 0, math.rad(45)), Material = Enum.Material.Foil, Color = Palette.Gold }, ctx.Decor)
	end
	-- the sun disc that marks a waypoint from afar
	decor({ Name = "WaypointSun", Shape = Enum.PartType.Ball, Size = Vector3.new(2.6, 2.6, 2.6) * scale, CFrame = CFrame.new(at + Vector3.new(0, 16.5, 0) * scale), Material = Enum.Material.Neon, Color = Color3.fromRGB(240, 196, 116), Transparency = 0.15 }, ctx.Decor)
	addLight(ctx, at + Vector3.new(0, 15, 0) * scale, Color3.fromRGB(255, 200, 110), 30, 1.6)
	marker(ctx, "Waypoint_" .. id, CFrame.new(at + Vector3.new(0, 1, 0)), Vector3.new(12, 2, 12), {
		Waypoint = id,
		WaypointName = if wp then wp.Name else id,
		ZoneId = ctx.Zone.Id,
	})
	addCollision(ctx.Zone, CFrame.new(at.X, ctx.Zone.FloorY - 2 + BARRIER / 2, at.Z), Vector3.new(4, BARRIER, 4) * Vector3.new(scale, 1, scale), "WaypointCollision")
end

function Procedural.Stash(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	decor({ Name = "StashChest", Size = Vector3.new(6, 3, 3.8) * s, CFrame = cf * CFrame.new(0, 1.5 * s, 0), Material = Enum.Material.Wood, Color = Palette.Bronze, CastShadow = true }, ctx.Decor)
	decor({ Name = "StashLid", Size = Vector3.new(6.3, 0.9, 4.1) * s, CFrame = cf * CFrame.new(0, 3.4 * s, 0), Material = Enum.Material.Foil, Color = Palette.Gold, CastShadow = true }, ctx.Decor)
	decor({ Name = "StashBand", Size = Vector3.new(6.1, 0.5, 3.9) * s, CFrame = cf * CFrame.new(0, 1.9 * s, 0), Material = Enum.Material.SmoothPlastic, Color = Palette.Lapis }, ctx.Decor)
	decor({ Name = "StashLock", Size = Vector3.new(1, 1.1, 0.3) * s, CFrame = cf * CFrame.new(0, 2.6 * s, -2) , Material = Enum.Material.Neon, Color = Palette.Gold }, ctx.Decor)
	marker(ctx, "Stash", cf * CFrame.new(0, 2, 0), Vector3.new(7, 4, 5) * s, { Stash = true, ZoneId = ctx.Zone.Id })
	addLocalBox(ctx.Zone, cf, { 0, 1.75, 0, 6.4, 3.5, 4.2, 0 }, s)
end

function Procedural.Vendor(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local s = scale
	local template = ctx.Kit and ctx.Kit:FindFirstChild("shop_stall_0")
	if template then
		placeKitPiece(ctx, "shop_stall_0", cf, s, { NoCollision = true })
	else
		for _, x in { -6.5, 6.5 } do
			for _, z in { -3, 3 } do
				decor({ Name = "StallPost", Size = Vector3.new(0.6, 8, 0.6) * s, CFrame = cf * CFrame.new(x * s, 4 * s, z * s), Material = Enum.Material.Wood, Color = Palette.Trunk }, ctx.Decor)
			end
		end
		decor({ Name = "StallAwning", Size = Vector3.new(15, 0.4, 8) * s, CFrame = cf * CFrame.new(0, 8.2 * s, 0) * CFrame.Angles(math.rad(-10), 0, 0), Material = Enum.Material.Fabric, Color = Palette.Cloth, CastShadow = true }, ctx.Decor)
		decor({ Name = "StallCounter", Size = Vector3.new(11, 3, 2.6) * s, CFrame = cf * CFrame.new(0, 1.5 * s, 1.5 * s), Material = Enum.Material.Wood, Color = Palette.Bronze }, ctx.Decor)
		for i = -1, 1 do
			decor({ Name = "StallWares", Size = Vector3.new(1.4, 1.2, 1.4) * s, CFrame = cf * CFrame.new(i * 3.4 * s, 3.6 * s, 1.5 * s), Material = Enum.Material.Foil, Color = if i == 0 then Palette.Lapis else Palette.Gold }, ctx.Decor)
		end
	end
	marker(ctx, "Vendor", cf * CFrame.new(0, 2, 0), Vector3.new(15, 4, 9) * s, {
		Vendor = options and options.Id or "Vendor",
		VendorName = options and options.Name or "Vendor",
		ZoneId = ctx.Zone.Id,
	})
	addLocalBox(ctx.Zone, cf, { 0, 1.5, 1.5, 11.1, 3, 2.7, 0 }, s)
end

function Procedural.Tent(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local width, height, depth = 9 * s, 6 * s, 5 * s
	-- two wedges back to back make the ridge (a WedgePart's slope faces its front, -Z)
	decor({ Name = "TentSide", Size = Vector3.new(width, height, depth), CFrame = cf * CFrame.new(0, height / 2, -depth / 2), Material = Enum.Material.Fabric, Color = Palette.Canvas, CastShadow = true }, ctx.Decor, "WedgePart")
	decor({ Name = "TentSide", Size = Vector3.new(width, height, depth), CFrame = cf * CFrame.new(0, height / 2, depth / 2) * CFrame.Angles(0, math.rad(180), 0), Material = Enum.Material.Fabric, Color = Palette.Canvas, CastShadow = true }, ctx.Decor, "WedgePart")
	decor({ Name = "TentStripe", Size = Vector3.new(width + 0.2, 0.5, 0.5), CFrame = cf * CFrame.new(0, height, 0), Material = Enum.Material.Fabric, Color = Palette.Cloth }, ctx.Decor)
	decor({ Name = "TentDoor", Size = Vector3.new(0.3, height * 0.55, depth * 0.7), CFrame = cf * CFrame.new(width / 2 + 0.05, height * 0.28, 0), Material = Enum.Material.SmoothPlastic, Color = Palette.Shadow }, ctx.Decor)
	addLocalBox(ctx.Zone, cf, { 0, 3, 0, 9, 6, 10, 0 }, s)
end

function Procedural.Banner(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	decor({ Name = "BannerPole", Size = Vector3.new(0.5, 11, 0.5) * s, CFrame = cf * CFrame.new(0, 5.5 * s, 0), Material = Enum.Material.Metal, Color = Palette.Bronze, CastShadow = true }, ctx.Decor)
	decor({ Name = "BannerBar", Size = Vector3.new(3.4, 0.3, 0.3) * s, CFrame = cf * CFrame.new(0, 10.4 * s, 0), Material = Enum.Material.Metal, Color = Palette.Gold }, ctx.Decor)
	decor({ Name = "BannerCloth", Size = Vector3.new(3, 6, 0.15) * s, CFrame = cf * CFrame.new(0, 7.3 * s, -0.1), Material = Enum.Material.Fabric, Color = Palette.Lapis, CastShadow = true }, ctx.Decor)
	decor({ Name = "BannerSun", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.2, 1.8, 1.8) * s, CFrame = cf * CFrame.new(0, 8, -0.22 * s) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = Palette.Gold }, ctx.Decor)
	addLocalBox(ctx.Zone, cf, { 0, 5.5, 0, 0.8, 11, 0.8, 0 }, s)
end

local themedBridge: (Ctx, CFrame, number, any) -> () -- zones 2-3 (below)

function Procedural.Bridge(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	if type(options) == "table" and options.Style then
		themedBridge(ctx, cf, scale, options)
		return
	end
	local s = scale
	-- the deck: the safety floor carries the player; this is what they see
	decor({ Name = "BridgeDeck", Size = Vector3.new(11, 0.6, 26) * s, CFrame = cf * CFrame.new(0, -0.22, 0), Material = Enum.Material.WoodPlanks, Color = Palette.Trunk, CastShadow = true }, ctx.Decor)
	for _, x in { -5.2, 5.2 } do
		decor({ Name = "BridgeRail", Size = Vector3.new(0.4, 0.4, 26) * s, CFrame = cf * CFrame.new(x * s, 2.4 * s, 0), Material = Enum.Material.Wood, Color = Palette.Bronze }, ctx.Decor)
		for _, z in { -12, -4, 4, 12 } do
			decor({ Name = "BridgePost", Size = Vector3.new(0.5, 2.6, 0.5) * s, CFrame = cf * CFrame.new(x * s, 1.2 * s, z * s), Material = Enum.Material.Wood, Color = Palette.Trunk }, ctx.Decor)
		end
	end
end

-- A giant's legs still standing on their plinth, broken off at the hip.
function Procedural.ColossusLegs(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local function stone(name: string, size: Vector3, at: CFrame, color: Color3?, tall: boolean?)
		local p = decor({ Name = name, Size = size * s, CFrame = cf * at, Material = Enum.Material.Sandstone, Color = color or Palette.Sandstone, CastShadow = true }, if tall then ctx.Tall else ctx.Decor)
		if tall then
			p:SetAttribute("Fade", true)
		end
	end
	stone("ColossusPlinth", Vector3.new(19, 4, 13), CFrame.new(0, 2 * s, 0), Palette.SandstoneDark)
	stone("ColossusPlinthGlyphs", Vector3.new(19.2, 1.2, 13.2), CFrame.new(0, 3 * s, 0), Palette.Glyph)
	for _, x in { -4.4, 4.4 } do
		stone("ColossusFoot", Vector3.new(5.4, 2.2, 8.6), CFrame.new(x * s, 5.1 * s, -1 * s))
		stone("ColossusShin", Vector3.new(4.4, 11, 4.8), CFrame.new(x * s, 11.7 * s, 0.4 * s) * CFrame.Angles(math.rad(-3), 0, 0), nil, true)
		stone("ColossusKnee", Vector3.new(5, 3, 5.4), CFrame.new(x * s, 17.6 * s, 0.2 * s), Palette.SandstoneDark, true)
		stone("ColossusThigh", Vector3.new(5.2, 9, 5.6), CFrame.new(x * s, 23 * s, 0) * CFrame.Angles(math.rad(3), 0, math.rad(x * 0.6)), nil, true)
	end
	stone("ColossusHip", Vector3.new(14.5, 4.6, 6.4), CFrame.new(0.6 * s, 28.6 * s, 0) * CFrame.Angles(math.rad(6), 0, math.rad(-7)), nil, true)
	local kilt = decor({ Name = "ColossusKilt", Size = Vector3.new(13.6, 4.6, 0.6) * s, CFrame = cf * CFrame.new(0, 25.4 * s, -2.9 * s), Material = Enum.Material.Foil, Color = Palette.Gold, CastShadow = true }, ctx.Tall)
	kilt:SetAttribute("Fade", true)
	addLocalBox(ctx.Zone, cf, { 0, 6, 0, 19, 12, 13, 0 }, s)
end

-- A colossus's fallen head, on its side in the sand, headdress striped gold and lapis.
function Procedural.ColossusHead(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local tilt = cf * CFrame.new(0, 5 * s, 0) * CFrame.Angles(0, 0, math.rad(72))
	decor({ Name = "ColossusFace", Size = Vector3.new(8, 10, 8) * s, CFrame = tilt, Material = Enum.Material.Sandstone, Color = Palette.Sandstone, CastShadow = true }, ctx.Decor)
	decor({ Name = "ColossusNose", Size = Vector3.new(1.6, 3, 1.8) * s, CFrame = tilt * CFrame.new(0, -0.5 * s, -4.4 * s), Material = Enum.Material.Sandstone, Color = Palette.Sandstone }, ctx.Decor)
	for i = -2, 2 do
		decor({ Name = "ColossusNemes", Size = Vector3.new(12, 1.6, 10) * s, CFrame = tilt * CFrame.new(0, (2.6 + i * 1.6) * s, 1.4 * s), Material = Enum.Material.Sandstone, Color = if i % 2 == 0 then Palette.Gold else Palette.Lapis, CastShadow = true }, ctx.Decor)
	end
	decor({ Name = "ColossusCrown", Size = Vector3.new(5, 3, 5) * s, CFrame = tilt * CFrame.new(0, 7 * s, 0), Material = Enum.Material.Foil, Color = Palette.Gold, CastShadow = true }, ctx.Decor)
	addLocalBox(ctx.Zone, cf, { 0, 5, 0, 13, 10, 12, 0 }, s)
end

-- A fallen forearm and fist, half sunk.
function Procedural.ColossusHand(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	decor({ Name = "ColossusForearm", Shape = Enum.PartType.Cylinder, Size = Vector3.new(22, 7, 7) * s, CFrame = cf * CFrame.new(0, 2.2 * s, 0) * CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(0, 0, math.rad(4)), Material = Enum.Material.Sandstone, Color = Palette.Sandstone, CastShadow = true }, ctx.Decor)
	decor({ Name = "ColossusFist", Size = Vector3.new(8, 7, 7.5) * s, CFrame = cf * CFrame.new(0, 3.2 * s, -13 * s) * CFrame.Angles(math.rad(8), math.rad(12), 0), Material = Enum.Material.Sandstone, Color = Palette.SandstoneDark, CastShadow = true }, ctx.Decor)
	decor({ Name = "ColossusBracer", Shape = Enum.PartType.Cylinder, Size = Vector3.new(3, 7.6, 7.6) * s, CFrame = cf * CFrame.new(0, 2.3 * s, -7 * s) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Foil, Color = Palette.Gold }, ctx.Decor)
	addLocalBox(ctx.Zone, cf, { 0, 3, -2, 8, 6, 28, 0 }, s)
end

-- The Necropolis gate (wave 2 wires it to a dungeon run): the kit's entrance piece when imported, framed by two
-- pylons and a lintel with the winged sun, its doorway sealed.
function Procedural.NecropolisGate(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local gate = ctx.Zone.Gate
	if ctx.Kit and ctx.Kit:FindFirstChild("entrance_0") then
		placeKitPiece(ctx, "entrance_0", cf, s, { NoCollision = true })
	end
	for _, x in { -15, 15 } do
		local pylon = decor({ Name = "GatePylon", Size = Vector3.new(11, 24, 12) * s, CFrame = cf * CFrame.new(x * s, 12 * s, 0), Material = Enum.Material.Sandstone, Color = Palette.Sandstone, CastShadow = true }, ctx.Tall)
		pylon:SetAttribute("Fade", true)
		local band = decor({ Name = "GatePylonBand", Size = Vector3.new(11.2, 1.4, 12.2) * s, CFrame = cf * CFrame.new(x * s, 21 * s, 0), Material = Enum.Material.SmoothPlastic, Color = Palette.Lapis }, ctx.Tall)
		band:SetAttribute("Fade", true)
		local cap = decor({ Name = "GatePylonCap", Size = Vector3.new(12.4, 1.6, 13.4) * s, CFrame = cf * CFrame.new(x * s, 24.8 * s, 0), Material = Enum.Material.Sandstone, Color = Palette.SandstoneDark, CastShadow = true }, ctx.Tall)
		cap:SetAttribute("Fade", true)
	end
	local lintel = decor({ Name = "GateLintel", Size = Vector3.new(20, 5, 10) * s, CFrame = cf * CFrame.new(0, 20.5 * s, 0), Material = Enum.Material.Sandstone, Color = Palette.SandstoneDark, CastShadow = true }, ctx.Tall)
	lintel:SetAttribute("Fade", true)
	-- the winged sun over the door (the gate faces its -Z side)
	decor({ Name = "GateSun", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 3.6, 3.6) * s, CFrame = cf * CFrame.new(0, 20.5 * s, -5.2 * s) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = Palette.Gold }, ctx.Decor)
	for _, x in { -1, 1 } do
		decor({ Name = "GateWing", Size = Vector3.new(6, 1.2, 0.3) * s, CFrame = cf * CFrame.new(x * 5.2 * s, 20.8 * s, -5.15 * s) * CFrame.Angles(0, 0, math.rad(x * -8)), Material = Enum.Material.Foil, Color = Palette.Lapis }, ctx.Decor)
	end
	decor({ Name = "GateDoor", Size = Vector3.new(18.6, 18, 1) * s, CFrame = cf * CFrame.new(0, 9 * s, 0.5 * s), Material = Enum.Material.Slate, Color = Palette.Shadow }, ctx.Decor)
	decor({ Name = "GateSeal", Size = Vector3.new(14, 14, 0.4) * s, CFrame = cf * CFrame.new(0, 9 * s, -0.1 * s), Material = Enum.Material.Neon, Color = Color3.fromRGB(120, 70, 200), Transparency = 0.55 }, ctx.Decor)
	addLight(ctx, (cf * CFrame.new(0, 8 * s, -4 * s)).Position, Color3.fromRGB(150, 90, 255), 26, 1.4)
	marker(ctx, "DungeonGate", cf * CFrame.new(0, 2, -6 * s), Vector3.new(18, 4, 8) * s, {
		DungeonGate = if gate then gate.Dungeon else "Necropolis",
		GateId = if gate then gate.Id else "NecropolisGate",
		ZoneId = ctx.Zone.Id,
	})
	addLocalBox(ctx.Zone, cf, { -15, 12, 0, 11, 24, 12, 0 }, s)
	addLocalBox(ctx.Zone, cf, { 15, 12, 0, 11, 24, 12, 0 }, s)
	addLocalBox(ctx.Zone, cf, { 0, 10, 1, 20, 20, 4, 0 }, s) -- the sealed door
end

----------------------------------------------------------------------------------------------------
-- Zones 2-3 props: the Lantern Road (torii, stone and paper lanterns, cedars, maples, bamboo, shrines, houses, the
-- Yomi gate) and the Fields of Asphodel (marble columns and temples, cypresses, the ferry and its docks, the
-- Asphodel gate), the themed waypoints and bridges, and the zone-exit markers every zone uses. Plain parts (a sphere
-- SpecialMesh for round foliage: a Ball part can't be squashed), so they need no imported art. Tall pieces go to
-- Tall with Fade, like the kit's. Front = local -Z (as the gates).
----------------------------------------------------------------------------------------------------

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- a Cylinder part's axis is X: this stands it up
local SHIDE = Color3.fromRGB(240, 238, 228)
local ONIBI = Color3.fromRGB(120, 170, 255)

local function opt(options: any): { [string]: any }
	return if type(options) == "table" then options else {}
end

-- A cosmetic part in `parent`; those in Tall carry Fade.
local function dress(parent: Instance, props: { [string]: any }, class: string?): BasePart
	local part = decor(props, parent, class)
	if parent.Name == "Tall" then
		part:SetAttribute("Fade", true)
	end
	return part
end

-- An upright cylinder `height` tall centred at `cf`.
local function column(parent: Instance, name: string, cf: CFrame, height: number, diameter: number, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	return dress(parent, { Name = name, Shape = Enum.PartType.Cylinder, Size = Vector3.new(height, diameter, diameter), CFrame = cf * UPRIGHT, Material = material, Color = color, CastShadow = shadow == true })
end

-- A cylinder lying along `cf`'s X axis.
local function rod(parent: Instance, name: string, cf: CFrame, length: number, diameter: number, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	return dress(parent, { Name = name, Shape = Enum.PartType.Cylinder, Size = Vector3.new(length, diameter, diameter), CFrame = cf, Material = material, Color = color, CastShadow = shadow == true })
end

local function slab(parent: Instance, name: string, size: Vector3, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?, transparency: number?): BasePart
	return dress(parent, { Name = name, Size = size, CFrame = cf, Material = material, Color = color, CastShadow = shadow == true, Transparency = transparency or 0 })
end

local function ball(parent: Instance, name: string, diameter: number, cf: CFrame, material: Enum.Material, color: Color3): BasePart
	return dress(parent, { Name = name, Shape = Enum.PartType.Ball, Size = Vector3.one * diameter, CFrame = cf, Material = material, Color = color })
end

-- An ellipsoid.
local function blob(parent: Instance, name: string, size: Vector3, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?, transparency: number?): BasePart
	local part = slab(parent, name, size, cf, material, color, shadow, transparency)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = part
	return part
end

local function wedgePart(parent: Instance, name: string, size: Vector3, cf: CFrame, material: Enum.Material, color: Color3, shadow: boolean?): BasePart
	return dress(parent, { Name = name, Size = size, CFrame = cf, Material = material, Color = color, CastShadow = shadow == true }, "WedgePart")
end

-- A collision box in `cf`'s frame, already scaled: footprint sx × sz centred at (x, z), `height` tall from the
-- floor (6+ reaches BARRIER).
local function solid(ctx: Ctx, cf: CFrame, x: number, z: number, sx: number, sz: number, height: number, yaw: number?)
	addLocalBox(ctx.Zone, cf, { x, height / 2, z, sx, height, sz, yaw or 0 }, 1)
end

-- A gabled roof: ridge along local X at `base + rise`, eaves `depth / 2` either side (two WedgeParts back to back:
-- a WedgePart's high edge is its +Z side, as Tent's).
local function gable(parent: Instance, name: string, cf: CFrame, width: number, depth: number, base: number, rise: number, material: Enum.Material, color: Color3)
	wedgePart(parent, name, Vector3.new(width, rise, depth / 2), cf * CFrame.new(0, base + rise / 2, -depth / 4), material, color, true)
	wedgePart(parent, name, Vector3.new(width, rise, depth / 2), cf * CFrame.new(0, base + rise / 2, depth / 4) * CFrame.Angles(0, math.pi, 0), material, color, true)
end

-- A paper chochin at `cf` (its centre): warm paper, or "Red" / "White".
local function hangLantern(ctx: Ctx, cf: CFrame, s: number, tint: string?)
	local color = if tint == "Red" then Color3.fromRGB(255, 104, 70) elseif tint == "White" then Color3.fromRGB(255, 236, 204) else Palette.Paper
	blob(ctx.Decor, "Chochin", Vector3.new(1.6, 2.2, 1.6) * s, cf, Enum.Material.Neon, color, false, 0.08)
	for _, y in { 1.15, -1.15 } do
		column(ctx.Decor, "ChochinCap", cf * CFrame.new(0, y * s, 0), 0.3 * s, 1 * s, Enum.Material.SmoothPlastic, Palette.Lacquer)
	end
end

-- A smooth flagstone plaza (visual polish step 3; replaces the stair-stepped floor_big_4x4 mosaic in towns): a
-- 36-stud square of large flags with a raised kerb and an inset band, nine parts, no collision (the terrain under it
-- is the walkable floor). Options: Size (36), Flag / Kerb / Band colours.
function Procedural.FlagPlaza(ctx: Ctx, cf: CFrame, scale: number, options: any)
	local o = opt(options)
	local size = (tonumber(o.Size) or 36) * scale
	local flag = if typeof(o.Flag) == "Color3" then o.Flag else Color3.fromRGB(186, 160, 124)
	local kerb = if typeof(o.Kerb) == "Color3" then o.Kerb else Color3.fromRGB(142, 108, 78)
	local band = if typeof(o.Band) == "Color3" then o.Band else Color3.fromRGB(160, 124, 88)
	slab(ctx.Decor, "PlazaFlags", Vector3.new(size, 0.6, size), cf * CFrame.new(0, -0.2, 0), Enum.Material.Pavement, flag)
	for i = 0, 3 do
		local side = cf * CFrame.Angles(0, i * math.pi / 2, 0)
		slab(ctx.Decor, "PlazaKerb", Vector3.new(size + 2, 0.7, 2), side * CFrame.new(1, -0.2, size / 2), Enum.Material.Sandstone, kerb)
		slab(ctx.Decor, "PlazaBand", Vector3.new(size * 0.7 + 1.2, 0.62, 1.2), side * CFrame.new(0.6, -0.2, size * 0.35), Enum.Material.Cobblestone, band)
	end
end

local function gateMarker(ctx: Ctx, cf: CFrame, s: number, dungeon: string, gateId: string)
	local gate = ctx.Zone.Gate
	marker(ctx, "DungeonGate", cf, Vector3.new(18, 4, 8) * s, {
		DungeonGate = if gate then gate.Dungeon else dungeon,
		GateId = if gate then gate.Id else gateId,
		ZoneId = ctx.Zone.Id,
	})
end

-- The Lantern Road ---------------------------------------------------------------------------------------------

-- A torii across a road (the beams span local X). Options: Width (between post centres, default 18), Height (15),
-- Black (lacquer instead of vermilion), Rope (a shimenawa on the tie beam), Broken (one post standing, beams fallen).
function Procedural.Torii(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local color = if o.Black then Palette.Lacquer else Palette.Vermilion
	local span = (tonumber(o.Width) or 18) * s
	local height = (tonumber(o.Height) or 15) * s
	local wood = Enum.Material.Wood
	for _, side in { -1, 1 } do
		if not (o.Broken and side == 1) then
			local x = side * span / 2
			column(ctx.Tall, "ToriiPost", cf * CFrame.new(x, height / 2, 0), height, 1.5 * s, wood, color, true)
			column(ctx.Decor, "ToriiFoot", cf * CFrame.new(x, 0.9 * s, 0), 1.8 * s, 1.9 * s, Enum.Material.SmoothPlastic, Palette.Lacquer)
			solid(ctx, cf, x, 0, 1.8 * s, 1.8 * s, height)
		end
	end
	if o.Broken then
		-- the beams lie where they fell
		local fallen = cf * CFrame.new(span * 0.15, 0.55 * s, 3.4 * s) * CFrame.Angles(0, math.rad(14), 0)
		slab(ctx.Decor, "ToriiKasagi", Vector3.new(span + 4 * s, 1.1 * s, 1.3 * s), fallen, wood, color, true)
		slab(ctx.Decor, "ToriiNuki", Vector3.new(span * 0.6, 0.9 * s, 0.8 * s), cf * CFrame.new(-span * 0.1, 0.45 * s, -3 * s) * CFrame.Angles(0, math.rad(-22), math.rad(4)), wood, color)
		addLocalBox(ctx.Zone, fallen, { 0, 0, 0, span + 4 * s, 1.2 * s, 1.4 * s, 0 }, 1)
		return
	end
	slab(ctx.Tall, "ToriiNuki", Vector3.new(span + 3 * s, 0.9 * s, 0.8 * s), cf * CFrame.new(0, height * 0.74, 0), wood, color, true)
	slab(ctx.Tall, "ToriiStrut", Vector3.new(1.1 * s, height * 0.16, 0.7 * s), cf * CFrame.new(0, height * 0.86, 0), wood, color)
	-- the top beam in two halves sweeping up at the ends, under a black cap
	for _, side in { -1, 1 } do
		local half = cf * CFrame.new(side * (span / 4 + 0.9 * s), height + 0.15 * s, 0) * CFrame.Angles(0, 0, math.rad(side * 3.5))
		slab(ctx.Tall, "ToriiKasagi", Vector3.new(span / 2 + 3.4 * s, 1.1 * s, 1.3 * s), half, wood, color, true)
		slab(ctx.Tall, "ToriiCap", Vector3.new(span / 2 + 3.8 * s, 0.55 * s, 1.6 * s), half * CFrame.new(0, 0.8 * s, 0), Enum.Material.SmoothPlastic, Palette.Lacquer, true)
	end
	if o.Rope then
		rod(ctx.Decor, "Shimenawa", cf * CFrame.new(0, height * 0.66, 0), span - 1 * s, 0.75 * s, Enum.Material.Fabric, Palette.Rope)
		for i = -1, 1 do
			slab(ctx.Decor, "Shide", Vector3.new(0.6, 1.6, 0.08) * s, cf * CFrame.new(i * span * 0.25, height * 0.66 - 1.2 * s, 0), Enum.Material.SmoothPlastic, SHIDE)
		end
	end
end

-- A stone toro: base, pillar, firebox with glowing windows, stepped roof, jewel. Options: Light = false (no
-- PointLight; the zone caps its lights), Moss = false.
function Procedural.StoneLantern(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local rock = Enum.Material.Slate
	slab(ctx.Decor, "LanternBase", Vector3.new(3.2, 0.8, 3.2) * s, cf * CFrame.new(0, 0.4 * s, 0), rock, Palette.StoneDark, true)
	column(ctx.Decor, "LanternPillar", cf * CFrame.new(0, 2.4 * s, 0), 3.2 * s, 1.1 * s, rock, Palette.Stone, true)
	slab(ctx.Decor, "LanternPlatform", Vector3.new(2.6, 0.6, 2.6) * s, cf * CFrame.new(0, 4.3 * s, 0), rock, Palette.Stone, true)
	slab(ctx.Decor, "LanternBox", Vector3.new(1.9, 1.7, 1.9) * s, cf * CFrame.new(0, 5.45 * s, 0), rock, Palette.Stone, true)
	for _, turn in { 0, 90 } do
		slab(ctx.Decor, "LanternWindow", Vector3.new(2, 0.9, 1) * s, cf * CFrame.new(0, 5.45 * s, 0) * CFrame.Angles(0, math.rad(turn), 0), Enum.Material.Neon, Palette.Paper)
	end
	slab(ctx.Decor, "LanternRoof", Vector3.new(3.4, 0.5, 3.4) * s, cf * CFrame.new(0, 6.55 * s, 0) * CFrame.Angles(0, math.rad(45), 0), rock, Palette.StoneDark, true)
	slab(ctx.Decor, "LanternRoofTop", Vector3.new(2.2, 0.5, 2.2) * s, cf * CFrame.new(0, 6.95 * s, 0) * CFrame.Angles(0, math.rad(45), 0), rock, Palette.StoneDark, true)
	ball(ctx.Decor, "LanternJewel", 0.8 * s, cf * CFrame.new(0, 7.55 * s, 0), rock, Palette.Stone)
	if o.Moss ~= false and ctx.Rng:NextNumber() < 0.5 then
		slab(ctx.Decor, "LanternMoss", Vector3.new(2.6, 0.25, 2.6) * s, cf * CFrame.new(0, 6.86 * s, 0) * CFrame.Angles(0, math.rad(45), 0), Enum.Material.Grass, Palette.Moss)
	end
	if o.Light ~= false then
		addLight(ctx, (cf * CFrame.new(0, 5.5 * s, 0)).Position, Palette.LanternGlow, 22 * s, 1.3)
	end
	solid(ctx, cf, 0, 0, 2.6 * s, 2.6 * s, 7.5 * s)
end

-- A paper lantern hung from a post's arm (toward local -Z). Options: Light = false, Tint = "Red" | "White".
function Procedural.PaperLantern(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	column(ctx.Decor, "LanternPost", cf * CFrame.new(0, 4.5 * s, 0), 9 * s, 0.5 * s, Enum.Material.Wood, Palette.Bark, true)
	slab(ctx.Decor, "LanternArm", Vector3.new(0.35, 0.35, 2.6) * s, cf * CFrame.new(0, 8.6 * s, -1.1 * s), Enum.Material.Wood, Palette.Bark)
	hangLantern(ctx, cf * CFrame.new(0, 7.1 * s, -2.1 * s), s, o.Tint)
	if o.Light ~= false then
		addLight(ctx, (cf * CFrame.new(0, 7 * s, -2.1 * s)).Position, Palette.LanternGlow, 18 * s, 1.1)
	end
	solid(ctx, cf, 0, 0, 0.8 * s, 0.8 * s, 9 * s)
end

-- Two posts `Length` apart along local X with a rope of `Count` lanterns between them (strung across a street).
function Procedural.LanternLine(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local length = (tonumber(o.Length) or 20) * s
	local count = tonumber(o.Count) or 4
	local top = 9.5 * s
	for _, side in { -1, 1 } do
		column(ctx.Decor, "LinePost", cf * CFrame.new(side * length / 2, top / 2, 0), top, 0.55 * s, Enum.Material.Wood, Palette.Bark, true)
		solid(ctx, cf, side * length / 2, 0, 0.8 * s, 0.8 * s, top)
	end
	rod(ctx.Decor, "LineRope", cf * CFrame.new(0, top - 0.4 * s, 0), length, 0.18 * s, Enum.Material.Fabric, Palette.Rope)
	for i = 1, count do
		local x = -length / 2 + length * i / (count + 1)
		hangLantern(ctx, cf * CFrame.new(x, top - 1.9 * s, 0), s * 0.85, if i % 2 == 0 then "Red" else nil)
	end
	if o.Light ~= false then
		addLight(ctx, (cf * CFrame.new(0, top - 2 * s, 0)).Position, Palette.LanternGlow, 24 * s, 1)
	end
end

-- A Japanese cedar (sugi): a tall straight trunk under stacked dark-green tiers narrowing to a tip.
function Procedural.Cedar(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local height = r:NextNumber(26, 34) * s
	column(ctx.Tall, "CedarTrunk", cf * CFrame.new(0, height * 0.42, 0), height * 0.84, 1.7 * s, Enum.Material.Wood, Palette.Bark, true)
	for i = 0, 4 do
		local t = i / 4
		local radius = (6.4 - 4.4 * t) * s * r:NextNumber(0.88, 1.08)
		local at = cf * CFrame.new(r:NextNumber(-0.6, 0.6) * s, height * (0.34 + 0.58 * t), r:NextNumber(-0.6, 0.6) * s)
		blob(ctx.Tall, "CedarCrown", Vector3.new(radius * 2, radius * 1.25 + 2.5 * s, radius * 2), at, Enum.Material.Grass, if i % 2 == 0 then Palette.Cedar else Palette.CedarDark, true)
	end
	blob(ctx.Tall, "CedarTip", Vector3.new(1.6, 4.5, 1.6) * s, cf * CFrame.new(0, height * 0.98, 0), Enum.Material.Grass, Palette.Cedar, true)
	solid(ctx, cf, 0, 0, 2.2 * s, 2.2 * s, height)
end

-- A small autumn maple: a leaning trunk and a crown of red and gold.
function Procedural.Maple(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local height = r:NextNumber(9, 12) * s
	local trunk = cf * CFrame.new(0, height * 0.32, 0) * CFrame.Angles(math.rad(r:NextNumber(-6, 6)), 0, math.rad(r:NextNumber(-6, 6)))
	column(ctx.Tall, "MapleTrunk", trunk, height * 0.64, 1.1 * s, Enum.Material.Wood, Palette.Bark, true)
	local top = (trunk * CFrame.new(0, height * 0.32, 0)).Position
	for i = 1, 4 do
		local a = math.rad(i * 90 + r:NextNumber(-25, 25))
		local d = r:NextNumber(1.5, 3) * s
		local size = Vector3.new(r:NextNumber(5, 7), r:NextNumber(3.2, 4.4), r:NextNumber(5, 7)) * s
		blob(ctx.Tall, "MapleCrown", size, CFrame.new(top + Vector3.new(math.cos(a) * d, r:NextNumber(0, 2.2) * s, math.sin(a) * d)), Enum.Material.Grass, if r:NextNumber() < 0.6 then Palette.Maple else Palette.MapleGold, true)
	end
	solid(ctx, cf, 0, 0, 1.6 * s, 1.6 * s, height)
end

-- A clump of bamboo culms with leaf sprays near their tops.
function Procedural.Bamboo(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	for _ = 1, r:NextInteger(6, 9) do
		local a, d = r:NextNumber(0, math.pi * 2), r:NextNumber(0, 2.6) * s
		local height = r:NextNumber(16, 26) * s
		local base = cf.Position + Vector3.new(math.cos(a) * d, 0, math.sin(a) * d)
		local culm = CFrame.new(base) * CFrame.Angles(math.rad(r:NextNumber(-5, 5)), 0, math.rad(r:NextNumber(-5, 5))) * CFrame.new(0, height / 2, 0)
		column(ctx.Tall, "BambooCulm", culm, height, r:NextNumber(0.45, 0.7) * s, Enum.Material.SmoothPlastic, if r:NextNumber() < 0.5 then Palette.Bamboo else Palette.BambooDark)
		for k = 1, 2 do
			local leaf = culm * CFrame.new(0, height / 2 - k * 1.6 * s, 0) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), math.rad(r:NextNumber(-20, 20))) * CFrame.new(1.3 * s, 0, 0)
			slab(ctx.Tall, "BambooLeaves", Vector3.new(3, 0.12, 0.9) * s, leaf, Enum.Material.Grass, Palette.BambooDark)
		end
	end
	solid(ctx, cf, 0, 0, 3.4 * s, 3.4 * s, 20 * s)
end

-- A small Shinto hall: stone base, vermilion posts, dark walls, a deep tiled gable, shimenawa, offering box. Its
-- open front is local -Z. Options: Light = false.
function Procedural.Shrine(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local w, d = 14 * s, 10 * s
	local wood = Enum.Material.Wood
	slab(ctx.Decor, "ShrineBase", Vector3.new(w + 2.4 * s, 1.2 * s, d + 2.4 * s), cf * CFrame.new(0, 0.6 * s, 0), Enum.Material.Slate, Palette.StoneDark, true)
	slab(ctx.Decor, "ShrineStep", Vector3.new(5 * s, 0.6 * s, 2 * s), cf * CFrame.new(0, 0.3 * s, -(d / 2 + 2.2 * s)), Enum.Material.Slate, Palette.Stone)
	for _, x in { -w / 2 + 0.6 * s, w / 2 - 0.6 * s } do
		for _, z in { -d / 2 + 0.6 * s, d / 2 - 0.6 * s } do
			column(ctx.Tall, "ShrinePost", cf * CFrame.new(x, 4.7 * s, z), 7 * s, 0.9 * s, wood, Palette.Vermilion, true)
		end
	end
	slab(ctx.Tall, "ShrineBack", Vector3.new(w - 1 * s, 6.6 * s, 0.5 * s), cf * CFrame.new(0, 4.5 * s, d / 2 - 0.6 * s), wood, Palette.Bark, true)
	for _, side in { -1, 1 } do
		slab(ctx.Tall, "ShrineSide", Vector3.new(0.5 * s, 6.6 * s, d - 1.2 * s), cf * CFrame.new(side * (w / 2 - 0.6 * s), 4.5 * s, 0), wood, Palette.Bark, true)
	end
	slab(ctx.Decor, "ShrineInside", Vector3.new(w - 2 * s, 6 * s, 0.3 * s), cf * CFrame.new(0, 4.3 * s, d / 2 - 1.2 * s), Enum.Material.SmoothPlastic, Palette.Shadow)
	slab(ctx.Tall, "ShrineLintel", Vector3.new(w + 0.4 * s, 0.9 * s, 0.9 * s), cf * CFrame.new(0, 8.4 * s, -d / 2 + 0.6 * s), wood, Palette.Vermilion, true)
	gable(ctx.Tall, "ShrineRoof", cf, w + 4.5 * s, d + 5 * s, 8.6 * s, 4.6 * s, Enum.Material.Slate, Palette.Tile)
	slab(ctx.Tall, "ShrineRidge", Vector3.new(w + 3 * s, 0.9 * s, 1.1 * s), cf * CFrame.new(0, 13.4 * s, 0), Enum.Material.Slate, Palette.Lacquer, true)
	for _, side in { -1, 1 } do
		slab(ctx.Tall, "ShrineRidgeEnd", Vector3.new(0.9, 1.3, 1.4) * s, cf * CFrame.new(side * (w / 2 + 1.6 * s), 13.5 * s, 0), Enum.Material.Foil, Palette.Gold)
	end
	rod(ctx.Decor, "Shimenawa", cf * CFrame.new(0, 7.6 * s, -d / 2 - 0.2 * s), w - 1 * s, 0.8 * s, Enum.Material.Fabric, Palette.Rope)
	for i = -2, 2 do
		slab(ctx.Decor, "Shide", Vector3.new(0.5, 1.5, 0.06) * s, cf * CFrame.new(i * w * 0.18, 6.6 * s, -d / 2 - 0.25 * s), Enum.Material.SmoothPlastic, SHIDE)
	end
	slab(ctx.Decor, "OfferingBox", Vector3.new(3.4, 1.8, 1.8) * s, cf * CFrame.new(0, 2.1 * s, -d / 2 - 0.4 * s), wood, Palette.Bark, true)
	if o.Light ~= false then
		addLight(ctx, (cf * CFrame.new(0, 5 * s, -d / 2 - 2 * s)).Position, Palette.LanternGlow, 22 * s, 1)
	end
	solid(ctx, cf, 0, 0, w + 2.4 * s, d + 2.4 * s, 14 * s)
end

-- A machiya town house: plaster and dark timber, a tiled gable, a shop front with a noren and a red lantern.
-- Options: Indigo (the noren's colour).
function Procedural.House(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local w, d, h = 12 * s, 9 * s, 6 * s
	local wood = Enum.Material.Wood
	slab(ctx.Tall, "HouseWalls", Vector3.new(w, h, d), cf * CFrame.new(0, h / 2, 0), Enum.Material.SmoothPlastic, Palette.Plaster, true)
	for _, x in { -w / 2, 0, w / 2 } do
		slab(ctx.Tall, "HouseBeam", Vector3.new(0.6 * s, h, d + 0.2 * s), cf * CFrame.new(x, h / 2, 0), wood, Palette.Bark, true)
	end
	slab(ctx.Tall, "HouseSill", Vector3.new(w + 0.2 * s, 0.6 * s, d + 0.2 * s), cf * CFrame.new(0, h - 0.3 * s, 0), wood, Palette.Bark)
	slab(ctx.Decor, "HouseDoor", Vector3.new(3.4 * s, 4.4 * s, 0.2 * s), cf * CFrame.new(-w * 0.22, 2.2 * s, -d / 2 - 0.05 * s), Enum.Material.SmoothPlastic, Palette.Shadow)
	slab(ctx.Decor, "Noren", Vector3.new(3.8 * s, 1.6 * s, 0.1 * s), cf * CFrame.new(-w * 0.22, 3.9 * s, -d / 2 - 0.2 * s), Enum.Material.Fabric, if o.Indigo then Color3.fromRGB(44, 56, 104) else Palette.Vermilion)
	slab(ctx.Decor, "Lattice", Vector3.new(4.2 * s, 2.4 * s, 0.2 * s), cf * CFrame.new(w * 0.22, 3 * s, -d / 2 - 0.05 * s), wood, Palette.Bark)
	gable(ctx.Tall, "HouseRoof", cf, w + 2.4 * s, d + 3.6 * s, h, 3.4 * s, Enum.Material.Slate, Palette.Tile)
	slab(ctx.Tall, "HouseRidge", Vector3.new(w + 1.6 * s, 0.6 * s, 0.8 * s), cf * CFrame.new(0, h + 3.5 * s, 0), Enum.Material.Slate, Palette.Lacquer)
	hangLantern(ctx, cf * CFrame.new(-w * 0.22 + 2.6 * s, 4.4 * s, -d / 2 - 0.9 * s), s * 0.7, "Red")
	-- polish step 4 (the houses read as plain boxes): a stone footing, dark plank skirts, an engawa veranda along the
	-- front, shoji panels by the door, and flared eave kickers along both long eaves
	slab(ctx.Decor, "HouseFooting", Vector3.new(w + 0.8 * s, 0.8 * s, d + 0.8 * s), cf * CFrame.new(0, 0.4 * s, 0), Enum.Material.Slate, Palette.StoneDark, true)
	for _, side in { -1, 1 } do
		slab(ctx.Decor, "HouseSkirt", Vector3.new(w + 0.1 * s, 1.8 * s, 0.25 * s), cf * CFrame.new(0, 1.7 * s, side * (d / 2 + 0.05 * s)), wood, Palette.Bark)
	end
	slab(ctx.Decor, "Engawa", Vector3.new(w * 0.95, 0.4 * s, 2.4 * s), cf * CFrame.new(0, 1.2 * s, -d / 2 - 1.3 * s), Enum.Material.WoodPlanks, Palette.Timber, true)
	for _, x in { -0.45, 0.45 } do
		slab(ctx.Decor, "EngawaPost", Vector3.new(0.4 * s, 1.1 * s, 0.4 * s), cf * CFrame.new(x * w, 0.55 * s, -d / 2 - 2.2 * s), wood, Palette.Bark)
	end
	for k = 0, 1 do
		slab(ctx.Decor, "Shoji", Vector3.new(1.7 * s, 3.2 * s, 0.12 * s), cf * CFrame.new(w * 0.06 + k * 1.9 * s - 0.9 * s, 3 * s, -d / 2 - 0.16 * s), Enum.Material.SmoothPlastic, Color3.fromRGB(236, 226, 200))
	end
	for _, side in { -1, 1 } do
		local eave = cf * CFrame.new(0, h - 0.2 * s, side * (d / 2 + 1.8 * s))
		wedgePart(ctx.Decor, "EaveKick", Vector3.new(w + 2.4 * s, 0.8 * s, 0.9 * s), eave * CFrame.Angles(0, if side < 0 then math.pi else 0, 0), Enum.Material.Slate, Palette.Tile)
	end
	solid(ctx, cf, 0, 0, w, d, h + 3 * s)
end

-- A silk-wrapped victim of the jorogumo, and a few strands.
function Procedural.Cocoon(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local body = cf * CFrame.new(0, 0.9 * s, 0) * CFrame.Angles(0, r:NextNumber(0, math.pi), math.rad(r:NextNumber(-8, 8)))
	blob(ctx.Decor, "Cocoon", Vector3.new(5, 1.9, 2.2) * s, body, Enum.Material.Fabric, Color3.fromRGB(226, 224, 214), true)
	for _ = 1, 3 do
		local strand = body * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), math.rad(r:NextNumber(-30, -10))) * CFrame.new(0, 0, 2 * s)
		slab(ctx.Decor, "Silk", Vector3.new(0.1, 0.1, r:NextNumber(3, 6) * s), strand, Enum.Material.SmoothPlastic, Color3.fromRGB(236, 236, 228))
	end
end

-- A bare dead tree. Options: Pale (ashen bark, for Asphodel).
function Procedural.DeadTree(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local r = ctx.Rng
	local s = scale
	local color = if opt(options).Pale then Palette.Ash else Palette.Bark
	local height = r:NextNumber(8, 11) * s
	local trunk = cf * CFrame.Angles(math.rad(r:NextNumber(-7, 7)), 0, math.rad(r:NextNumber(-7, 7))) * CFrame.new(0, height / 2, 0)
	column(ctx.Tall, "DeadTrunk", trunk, height, 1.3 * s, Enum.Material.Wood, color, true)
	for _ = 1, r:NextInteger(3, 5) do
		local length = r:NextNumber(3, 6) * s
		local branch = trunk * CFrame.new(0, height * r:NextNumber(0.05, 0.45), 0) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), 0) * CFrame.Angles(0, 0, math.rad(r:NextNumber(30, 60))) * CFrame.new(length / 2, 0, 0)
		rod(ctx.Tall, "DeadBranch", branch, length, 0.45 * s, Enum.Material.Wood, color, true)
	end
	solid(ctx, cf, 0, 0, 1.8 * s, 1.8 * s, height)
end

-- Clutter: a fern (fronds arching out of the ground).
function Procedural.Fern(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local color = clutterColor(ctx, "Fern", Color3.fromRGB(70, 110, 60))
	for i = 1, r:NextInteger(5, 8) do
		local frond = cf * CFrame.Angles(0, math.rad(i * 51 + r:NextNumber(-15, 15)), 0) * CFrame.Angles(math.rad(r:NextNumber(22, 42)), 0, 0) * CFrame.new(0, 0, -1.4 * scale)
		clutterPart(ctx, { Name = "Frond", Size = Vector3.new(0.9, 0.08, 3) * scale, CFrame = frond, Material = Enum.Material.Grass, Color = color })
	end
end

-- Clutter: fallen leaves (the zone's ClutterColors.Leaves list).
function Procedural.Leaves(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local colors = clutterColor(ctx, "Leaves", { Palette.Maple, Palette.MapleGold })
	for _ = 1, r:NextInteger(6, 11) do
		local at = cf.Position + Vector3.new(r:NextNumber(-2.6, 2.6) * scale, 0.06, r:NextNumber(-2.6, 2.6) * scale)
		clutterPart(ctx, { Name = "Leaf", Size = Vector3.new(0.9 * scale, 0.05, 0.7 * scale), CFrame = CFrame.new(at) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), math.rad(r:NextNumber(-8, 8))), Material = Enum.Material.SmoothPlastic, Color = colors[r:NextInteger(1, #colors)] })
	end
end

-- Clutter: a tuft of flowers on pale stems (asphodel; ClutterColors.Stem / .Petal).
function Procedural.Flowers(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local stem = clutterColor(ctx, "Stem", Color3.fromRGB(132, 150, 128))
	local petal = clutterColor(ctx, "Petal", Color3.fromRGB(238, 236, 226))
	for _ = 1, r:NextInteger(3, 6) do
		local height = r:NextNumber(1.6, 2.8) * scale
		local base = cf.Position + Vector3.new(r:NextNumber(-1.2, 1.2) * scale, 0, r:NextNumber(-1.2, 1.2) * scale)
		local stalk = CFrame.new(base) * CFrame.Angles(math.rad(r:NextNumber(-12, 12)), 0, math.rad(r:NextNumber(-12, 12))) * CFrame.new(0, height / 2, 0)
		clutterPart(ctx, { Name = "Stem", Size = Vector3.new(0.14, height, 0.14), CFrame = stalk, Material = Enum.Material.Grass, Color = stem })
		clutterPart(ctx, { Name = "Bloom", Shape = Enum.PartType.Ball, Size = Vector3.one * r:NextNumber(0.5, 0.75) * scale, CFrame = stalk * CFrame.new(0, height / 2, 0), Material = Enum.Material.SmoothPlastic, Color = petal })
	end
	clutterPart(ctx, { Name = "Leaf", Size = Vector3.new(0.3, 1.2 * scale, 0.08), CFrame = CFrame.new(cf.Position + Vector3.new(0, 0.5 * scale, 0)) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), math.rad(18)), Material = Enum.Material.Grass, Color = stem })
end

-- The Yomi gate (dungeon entrance to the Yomi realm): a black torii with a shimenawa before a stone frame sealed by a
-- veil of spirit-light, onibi drifting either side. Faces local -Z.
function Procedural.YomiGate(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	Procedural.Torii(ctx, cf * CFrame.new(0, 0, -4 * s), s, { Black = true, Width = 24, Height = 19, Rope = true })
	for _, x in { -9.5, 9.5 } do
		slab(ctx.Tall, "GateJamb", Vector3.new(3, 16, 4) * s, cf * CFrame.new(x * s, 8 * s, 2 * s), Enum.Material.Slate, Palette.StoneDark, true)
	end
	slab(ctx.Tall, "GateHead", Vector3.new(22, 3, 4.4) * s, cf * CFrame.new(0, 17 * s, 2 * s), Enum.Material.Slate, Palette.StoneDark, true)
	slab(ctx.Decor, "GateDark", Vector3.new(16, 15, 0.6) * s, cf * CFrame.new(0, 7.5 * s, 3.2 * s), Enum.Material.SmoothPlastic, Palette.Shadow)
	slab(ctx.Decor, "GateVeil", Vector3.new(15, 14, 0.3) * s, cf * CFrame.new(0, 7.5 * s, 2.6 * s), Enum.Material.Neon, Palette.Spirit, false, 0.55)
	for _, x in { -6.5, 6.5 } do
		blob(ctx.Decor, "Onibi", Vector3.new(1.2, 1.9, 1.2) * s, cf * CFrame.new(x * s, 12.5 * s, -1 * s), Enum.Material.Neon, ONIBI, false, 0.1)
	end
	addLight(ctx, (cf * CFrame.new(0, 8 * s, -2 * s)).Position, Palette.Spirit, 28, 1.5)
	gateMarker(ctx, cf * CFrame.new(0, 2, -8 * s), s, "Yomi", "YomiGate")
	solid(ctx, cf, -9.5 * s, 2 * s, 3 * s, 4 * s, 16 * s)
	solid(ctx, cf, 9.5 * s, 2 * s, 3 * s, 4 * s, 16 * s)
	solid(ctx, cf, 0, 2.6 * s, 18 * s, 2 * s, 16 * s) -- the sealed veil
end

-- The Fields of Asphodel ---------------------------------------------------------------------------------------

-- A marble column `height` tall (shaft; plus base and capital), or a broken stump. Collision included.
local function marbleColumn(ctx: Ctx, cf: CFrame, s: number, height: number, broken: boolean)
	local r = ctx.Rng
	local marble = Enum.Material.Marble
	slab(ctx.Decor, "ColumnBase", Vector3.new(4.4, 0.9, 4.4) * s, cf * CFrame.new(0, 0.45 * s, 0), marble, Palette.MarbleDark, true)
	local parent = if height > 8 then ctx.Tall else ctx.Decor
	local mid = 0.9 * s + height / 2
	column(parent, "ColumnShaft", cf * CFrame.new(0, mid, 0), height, 3 * s, marble, Palette.Marble, true)
	-- four darker ribs read as fluting at the camera's distance
	for i = 0, 3 do
		local a = math.rad(i * 90 + 45)
		slab(parent, "ColumnFlute", Vector3.new(0.3 * s, height * 0.94, 0.3 * s), cf * CFrame.new(math.cos(a) * 1.42 * s, mid, math.sin(a) * 1.42 * s), marble, Palette.MarbleDark)
	end
	if broken then
		slab(parent, "ColumnBreak", Vector3.new(2.6, 1.2, 2.4) * s, cf * CFrame.new(0.3 * s, 0.9 * s + height + 0.2 * s, 0) * CFrame.Angles(math.rad(r:NextNumber(-25, 25)), 0, math.rad(r:NextNumber(-25, 25))), marble, Palette.Marble, true)
	else
		slab(parent, "ColumnEchinus", Vector3.new(3.4, 0.6, 3.4) * s, cf * CFrame.new(0, 0.9 * s + height - 0.1 * s, 0), marble, Palette.MarbleDark)
		slab(parent, "ColumnCapital", Vector3.new(4.2, 1, 4.2) * s, cf * CFrame.new(0, 0.9 * s + height + 0.5 * s, 0), marble, Palette.Marble, true)
	end
	solid(ctx, cf, 0, 0, 3.4 * s, 3.4 * s, height + 1.4 * s)
end

-- Fallen column drums in a rough line (collision as one low box).
local function fallenColumn(ctx: Ctx, cf: CFrame, s: number)
	local r = ctx.Rng
	local drums = r:NextInteger(2, 4)
	local line = cf * CFrame.Angles(0, r:NextNumber(0, math.pi), 0)
	for i = 0, drums - 1 do
		local drum = line * CFrame.new((i - (drums - 1) / 2) * 3.4 * s, 1.5 * s, r:NextNumber(-0.4, 0.4) * s) * CFrame.Angles(0, r:NextNumber(-0.15, 0.15), 0)
		rod(ctx.Decor, "ColumnDrum", drum, 3.1 * s, 3 * s, Enum.Material.Marble, if i % 2 == 0 then Palette.Marble else Palette.MarbleDark, true)
	end
	addLocalBox(ctx.Zone, line, { 0, 1.5 * s, 0, drums * 3.4 * s, 3 * s, 3.2 * s, 0 }, 1)
end

-- A marble column. Options: Height (studs, default 12-16), Broken (true / false; default 40% broken), Fallen.
function Procedural.Column(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	if o.Fallen then
		fallenColumn(ctx, cf, scale)
		return
	end
	local height = (tonumber(o.Height) or r:NextNumber(12, 16)) * scale
	local broken = o.Broken == true or (o.Broken == nil and r:NextNumber() < 0.4)
	if broken then
		height *= r:NextNumber(0.3, 0.7)
	end
	marbleColumn(ctx, cf, scale, height, broken)
end

-- A ruined temple: a stylobate flush with the ground, a colonnade (the back (-Z) and west (-X) rows may stand whole
-- under architrave blocks; the front (+Z, the camera's side) and east rows are broken low, so the ruin never walls
-- the hero off from the camera), a cella of low broken walls and an altar of soul-fire. Options: Width (40), Depth (26).
function Procedural.Temple(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local s = scale
	local w, d = (tonumber(o.Width) or 40) * s, (tonumber(o.Depth) or 26) * s
	local full = (tonumber(o.Height) or 15) * s -- (polish step 4: Height, so the Sorrowing Colonnade can stand tall)
	local marble = Enum.Material.Marble
	slab(ctx.Decor, "Stylobate", Vector3.new(w + 6 * s, 0.3, d + 6 * s), cf * CFrame.new(0, 0.1, 0), marble, Palette.MarbleDark)
	slab(ctx.Decor, "StylobateTop", Vector3.new(w + 3 * s, 0.3, d + 3 * s), cf * CFrame.new(0, 0.2, 0), marble, Palette.Marble)
	local nx = math.max(math.floor(w / (6.5 * s) + 0.5), 2)
	local nz = math.max(math.floor(d / (6.5 * s) + 0.5), 2)
	local whole: { [number]: boolean } = {}
	local function place(x: number, z: number, tallOk: boolean, key: number?)
		local roll = r:NextNumber()
		local at = cf * CFrame.new(x, 0, z)
		if roll < 0.16 then
			fallenColumn(ctx, at * CFrame.new(r:NextNumber(-2, 2) * s, 0, r:NextNumber(-2, 2) * s), s)
		elseif tallOk and roll < 0.74 then
			marbleColumn(ctx, at, s, full, false)
			if key then
				whole[key] = true
			end
		else
			marbleColumn(ctx, at, s, full * r:NextNumber(0.18, 0.45), true)
		end
	end
	for i = 0, nx do
		local x = -w / 2 + w * i / nx
		place(x, -d / 2, true, i)
		place(x, d / 2, false, nil)
	end
	for j = 1, nz - 1 do
		local z = -d / 2 + d * j / nz
		place(-w / 2, z, true, nil)
		place(w / 2, z, false, nil)
	end
	for i = 0, nx - 1 do
		if whole[i] and whole[i + 1] then
			slab(ctx.Tall, "Architrave", Vector3.new(w / nx + 4 * s, 2.2 * s, 4 * s), cf * CFrame.new(-w / 2 + w * (i + 0.5) / nx, 0.9 * s + full + 2.1 * s, -d / 2), marble, Palette.Marble, true)
		end
	end
	-- the cella: low broken walls (back, west, half the east) round the altar
	local cw, cd = w * 0.5, d * 0.5
	for _, c in { { 0, -cd / 2, cw, 1.2 * s, 3 * s }, { -cw / 2, 0, 1.2 * s, cd, 2.6 * s }, { cw / 2, -cd / 4, 1.2 * s, cd / 2, 2 * s } } do
		slab(ctx.Decor, "CellaWall", Vector3.new(c[3], c[5], c[4]), cf * CFrame.new(c[1], c[5] / 2, c[2]), marble, Palette.MarbleDark, true)
		solid(ctx, cf, c[1], c[2], c[3], c[4], c[5])
	end
	slab(ctx.Decor, "Altar", Vector3.new(3.4, 2.2, 2.4) * s, cf * CFrame.new(0, 1.1 * s, -cd * 0.15), marble, Palette.Marble, true)
	blob(ctx.Decor, "AltarFire", Vector3.new(1.4, 2.4, 1.4) * s, cf * CFrame.new(0, 3.3 * s, -cd * 0.15), Enum.Material.Neon, Palette.SoulFire, false, 0.1)
	addLight(ctx, (cf * CFrame.new(0, 4 * s, -cd * 0.15)).Position, Palette.SoulFire, 24 * s, 1.2)
	solid(ctx, cf, 0, -cd * 0.15, 3.4 * s, 2.4 * s, 2.2 * s)
end

-- A cypress: a short trunk under a tall narrow dark flame of foliage.
function Procedural.Cypress(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale * r:NextNumber(0.85, 1.15)
	column(ctx.Tall, "CypressTrunk", cf * CFrame.new(0, 2.5 * s, 0), 5 * s, 1.2 * s, Enum.Material.Wood, Palette.Bark, true)
	blob(ctx.Tall, "CypressCrown", Vector3.new(5.2, 22, 5.2) * s, cf * CFrame.new(0, 14 * s, 0), Enum.Material.Grass, Palette.CypressDark, true)
	blob(ctx.Tall, "CypressCrown", Vector3.new(3.8, 12, 3.8) * s, cf * CFrame.new(r:NextNumber(-0.5, 0.5) * s, 22 * s, r:NextNumber(-0.5, 0.5) * s), Enum.Material.Grass, Palette.Cypress, true)
	solid(ctx, cf, 0, 0, 2 * s, 2 * s, 26 * s)
end

-- Charon's ferry, moored in the black river: a dark hull rising at bow and stern, a soul-fire lantern at the prow and
-- the hooded ferryman leaning on his pole. Sits in the water: place it with y about -4.5. No collision (the river has).
function Procedural.Ferry(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local planks = Enum.Material.WoodPlanks
	slab(ctx.Decor, "FerryHull", Vector3.new(5, 1.6, 13) * s, cf * CFrame.new(0, 0.8 * s, 0), planks, Palette.Hull, true)
	wedgePart(ctx.Decor, "FerryBow", Vector3.new(5, 2.4, 3.6) * s, cf * CFrame.new(0, 1.2 * s, -8.3 * s) * CFrame.Angles(0, math.pi, 0), planks, Palette.Hull, true)
	wedgePart(ctx.Decor, "FerryStern", Vector3.new(5, 1.8, 2.6) * s, cf * CFrame.new(0, 0.9 * s, 7.8 * s), planks, Palette.Hull, true)
	slab(ctx.Decor, "FerryHold", Vector3.new(4, 0.2, 12) * s, cf * CFrame.new(0, 1.62 * s, 0), Enum.Material.SmoothPlastic, Palette.Shadow)
	column(ctx.Decor, "FerryProwPole", cf * CFrame.new(0, 3.8 * s, -8.8 * s), 5 * s, 0.3 * s, Enum.Material.Wood, Palette.Hull)
	blob(ctx.Decor, "FerryLantern", Vector3.new(1, 1.4, 1) * s, cf * CFrame.new(0, 5.6 * s, -9.6 * s), Enum.Material.Neon, Palette.SoulFire, false, 0.1)
	addLight(ctx, (cf * CFrame.new(0, 5.6 * s, -9.6 * s)).Position, Palette.SoulFire, 22 * s, 1.4)
	blob(ctx.Decor, "Ferryman", Vector3.new(2.6, 6, 2.4) * s, cf * CFrame.new(0, 4.6 * s, 3.6 * s), Enum.Material.Fabric, Palette.Cloak, true)
	blob(ctx.Decor, "FerrymanHood", Vector3.new(1.9, 2.2, 1.9) * s, cf * CFrame.new(0, 7.9 * s, 3.4 * s), Enum.Material.Fabric, Palette.Cloak, true)
	for _, x in { -0.35, 0.35 } do
		ball(ctx.Decor, "FerrymanEye", 0.22 * s, cf * CFrame.new(x * s, 7.8 * s, 2.5 * s), Enum.Material.Neon, Palette.SoulFire)
	end
	rod(ctx.Decor, "FerrymanPole", cf * CFrame.new(1.4 * s, 4 * s, 3.4 * s) * CFrame.Angles(0, 0, math.rad(72)), 16 * s, 0.3 * s, Enum.Material.Wood, Palette.Hull)
end

-- A landing stage at a river bank: local +Z is the bank, the deck runs out over the water (-Z). Options: Length (10),
-- Width (9), Light = false. No collision: the deck over the bank is plain floor, the river's own collision stops
-- anyone walking off its end.
function Procedural.Dock(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local length = (tonumber(o.Length) or 10) * s
	local width = (tonumber(o.Width) or 9) * s
	slab(ctx.Decor, "DockDeck", Vector3.new(width, 0.5, length), cf * CFrame.new(0, -0.2, -length / 2 + 4 * s), Enum.Material.WoodPlanks, Palette.Hull, true)
	for _, x in { -width / 2 + 0.4 * s, width / 2 - 0.4 * s } do
		for _, z in { 4 * s, 4 * s - length } do
			column(ctx.Decor, "DockPile", cf * CFrame.new(x, -1.5, z), 5, 0.8 * s, Enum.Material.Wood, Palette.Hull, true)
		end
	end
	local post = cf * CFrame.new(width / 2 - 0.4 * s, 0, 4 * s - length + 0.4 * s)
	column(ctx.Decor, "DockPost", post * CFrame.new(0, 3, 0), 7, 0.5 * s, Enum.Material.Wood, Palette.Hull, true)
	blob(ctx.Decor, "DockLantern", Vector3.new(1, 1.4, 1) * s, post * CFrame.new(0, 6.2, 0), Enum.Material.Neon, Palette.SoulFire, false, 0.1)
	if o.Light ~= false then
		addLight(ctx, (post * CFrame.new(0, 6, 0)).Position, Palette.SoulFire, 20, 1.2)
	end
end

-- The Asphodel gate (dungeon entrance to the Asphodel realm): a marble propylon of four columns under an architrave and
-- a pediment, bronze doors sealed by soul-fire. Faces local -Z.
function Procedural.AsphodelGate(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local marble = Enum.Material.Marble
	if ctx.Kit and ctx.Kit:FindFirstChild("entrance_0") then
		placeKitPiece(ctx, "entrance_0", cf * CFrame.new(0, 0, 6 * s), s, { NoCollision = true })
	end
	for _, x in { -12.5, -8, 8, 12.5 } do
		marbleColumn(ctx, cf * CFrame.new(x * s, 0, 0), s, 18 * s, false)
	end
	slab(ctx.Tall, "GateArchitrave", Vector3.new(31, 2.6, 5) * s, cf * CFrame.new(0, 21.7 * s, 0), marble, Palette.Marble, true)
	slab(ctx.Tall, "GateFrieze", Vector3.new(31, 1.6, 4.6) * s, cf * CFrame.new(0, 23.8 * s, 0), marble, Palette.MarbleDark, true)
	-- the pediment: two wedges turned so their high edges meet at the apex
	wedgePart(ctx.Tall, "GatePediment", Vector3.new(4.4, 6, 15.5) * s, cf * CFrame.new(-7.75 * s, 27.6 * s, 0) * CFrame.Angles(0, math.rad(90), 0), marble, Palette.Marble, true)
	wedgePart(ctx.Tall, "GatePediment", Vector3.new(4.4, 6, 15.5) * s, cf * CFrame.new(7.75 * s, 27.6 * s, 0) * CFrame.Angles(0, math.rad(-90), 0), marble, Palette.Marble, true)
	slab(ctx.Decor, "GateDoors", Vector3.new(13, 17, 0.8) * s, cf * CFrame.new(0, 8.5 * s, 0.8 * s), Enum.Material.Metal, Palette.Bronze, true)
	slab(ctx.Decor, "GateDoorSeam", Vector3.new(0.3, 17, 0.9) * s, cf * CFrame.new(0, 8.5 * s, 0.75 * s), Enum.Material.SmoothPlastic, Palette.Shadow)
	slab(ctx.Decor, "GateSeal", Vector3.new(11, 14, 0.3) * s, cf * CFrame.new(0, 8.5 * s, 0.2 * s), Enum.Material.Neon, Palette.SoulFire, false, 0.6)
	addLight(ctx, (cf * CFrame.new(0, 8 * s, -4 * s)).Position, Palette.SoulFire, 28, 1.4)
	gateMarker(ctx, cf * CFrame.new(0, 2, -7 * s), s, "Asphodel", "AsphodelGate")
	solid(ctx, cf, 0, 0.8 * s, 14 * s, 2 * s, 18 * s) -- the sealed doors
end

-- Every zone ----------------------------------------------------------------------------------------------------

-- A zone exit: two stelae with flames either side of the way (local X across it) and a faint glowing threshold.
-- Marker attributes ZoneExit / ExitTo / ExitName (the travel itself is WorldService's exit boxes). Options: Id, To,
-- Name, Width (26). Uses no randomness, so adding one never reshuffles a zone's other props.
function Procedural.ZoneExit(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local theme = ctx.Zone.Data and ctx.Zone.Data.Theme
	local material, stone, glow = Enum.Material.Sandstone, Palette.Sandstone, Palette.Gold
	if theme == "Yomi" then
		material, stone, glow = Enum.Material.Slate, Palette.Stone, Palette.LanternGlow
	elseif theme == "Asphodel" then
		material, stone, glow = Enum.Material.Marble, Palette.Marble, Palette.SoulFire
	end
	local width = (tonumber(o.Width) or 26) * s
	for _, side in { -1, 1 } do
		local x = side * width / 2
		slab(ctx.Decor, "ExitStele", Vector3.new(2.2, 7, 1.6) * s, cf * CFrame.new(x, 3.5 * s, 0), material, stone, true)
		slab(ctx.Decor, "ExitCap", Vector3.new(2.8, 0.7, 2.1) * s, cf * CFrame.new(x, 7.35 * s, 0), material, stone:Lerp(Color3.new(0, 0, 0), 0.25), true)
		ball(ctx.Decor, "ExitFlame", 1.3 * s, cf * CFrame.new(x, 8.4 * s, 0), Enum.Material.Neon, glow)
		solid(ctx, cf, x, 0, 2.4 * s, 2 * s, 7 * s)
	end
	slab(ctx.Decor, "ExitThreshold", Vector3.new(width - 3 * s, 0.1, 1.4 * s), cf * CFrame.new(0, 0.08, 0), Enum.Material.Neon, glow, false, 0.55)
	addLight(ctx, (cf * CFrame.new(0, 6 * s, 0)).Position, glow, 26 * s, 1.2)
	marker(ctx, "ZoneExit", cf * CFrame.new(0, 1, 0), Vector3.new(width, 2, 4 * s), {
		ZoneExit = o.Id or "",
		ExitTo = o.To or "",
		ExitName = o.Name or "",
		ZoneId = ctx.Zone.Id,
	})
end

-- The waypoint monument in zones 2-3: a great stone lantern (Yomi) or a marble stele with a bowl of soul-fire
-- (Asphodel), on the same plinth and ring as the desert obelisk, with the same marker and collision.
themedWaypoint = function(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local id = options and options.Id or "Waypoint"
	local wp = ctx.Zone.Waypoints[id]
	local s = scale
	local at = cf.Position
	local yomi = ctx.Zone.Data.Theme == "Yomi"
	local material = if yomi then Enum.Material.Slate else Enum.Material.Marble
	local stone = if yomi then Palette.Stone else Palette.Marble
	local dark = if yomi then Palette.StoneDark else Palette.MarbleDark
	local glow = if yomi then Palette.LanternGlow else Palette.SoulFire
	decor({ Name = "WaypointPlinth", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, 15, 15) * s, CFrame = CFrame.new(at + Vector3.new(0, 0.2, 0)) * UPRIGHT, Material = material, Color = dark }, ctx.Decor)
	decor({ Name = "WaypointRing", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 12, 12) * s, CFrame = CFrame.new(at + Vector3.new(0, 0.32, 0)) * UPRIGHT, Material = Enum.Material.Neon, Color = glow }, ctx.Decor)
	decor({ Name = "WaypointInner", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.34, 10.6, 10.6) * s, CFrame = CFrame.new(at + Vector3.new(0, 0.33, 0)) * UPRIGHT, Material = material, Color = stone }, ctx.Decor)
	if yomi then
		slab(ctx.Decor, "WaypointBase", Vector3.new(5, 1.2, 5) * s, cf * CFrame.new(0, 0.6 * s, 0), material, dark, true)
		column(ctx.Tall, "WaypointPillar", cf * CFrame.new(0, 4.2 * s, 0), 6 * s, 1.9 * s, material, stone, true)
		slab(ctx.Tall, "WaypointPlatform", Vector3.new(4.4, 0.8, 4.4) * s, cf * CFrame.new(0, 7.6 * s, 0), material, stone, true)
		slab(ctx.Tall, "WaypointFirebox", Vector3.new(3.2, 2.6, 3.2) * s, cf * CFrame.new(0, 9.3 * s, 0), material, stone, true)
		for _, turn in { 0, 90 } do
			slab(ctx.Decor, "WaypointWindow", Vector3.new(3.35, 1.4, 1.6) * s, cf * CFrame.new(0, 9.3 * s, 0) * CFrame.Angles(0, math.rad(turn), 0), Enum.Material.Neon, Palette.Paper)
		end
		slab(ctx.Tall, "WaypointRoof", Vector3.new(6, 0.8, 6) * s, cf * CFrame.new(0, 11 * s, 0) * CFrame.Angles(0, math.rad(45), 0), material, dark, true)
		slab(ctx.Tall, "WaypointRoofTop", Vector3.new(4, 0.8, 4) * s, cf * CFrame.new(0, 11.7 * s, 0) * CFrame.Angles(0, math.rad(45), 0), material, dark, true)
		ball(ctx.Decor, "WaypointJewel", 1.3 * s, cf * CFrame.new(0, 12.7 * s, 0), material, stone)
	else
		slab(ctx.Decor, "WaypointBase", Vector3.new(5, 1.4, 5) * s, cf * CFrame.new(0, 0.7 * s, 0), material, dark, true)
		slab(ctx.Tall, "WaypointStele", Vector3.new(2.6, 10, 2.6) * s, cf * CFrame.new(0, 6.4 * s, 0), material, stone, true)
		slab(ctx.Decor, "WaypointBand", Vector3.new(2.8, 0.6, 2.8) * s, cf * CFrame.new(0, 9.6 * s, 0), Enum.Material.Metal, Palette.Bronze)
		column(ctx.Decor, "WaypointBowl", cf * CFrame.new(0, 11.7 * s, 0), 0.9 * s, 3.8 * s, Enum.Material.Metal, Palette.Bronze, true)
		blob(ctx.Decor, "WaypointFlame", Vector3.new(1.8, 2.8, 1.8) * s, cf * CFrame.new(0, 13.4 * s, 0), Enum.Material.Neon, glow, false, 0.1)
	end
	ball(ctx.Decor, "WaypointOrb", 2.4 * s, cf * CFrame.new(0, 16 * s, 0), Enum.Material.Neon, glow)
	addLight(ctx, at + Vector3.new(0, 14, 0) * s, glow, 30, 1.6)
	marker(ctx, "Waypoint_" .. id, CFrame.new(at + Vector3.new(0, 1, 0)), Vector3.new(12, 2, 12), {
		Waypoint = id,
		WaypointName = if wp then wp.Name else id,
		ZoneId = ctx.Zone.Id,
	})
	addCollision(ctx.Zone, CFrame.new(at.X, ctx.Zone.FloorY - 2 + BARRIER / 2, at.Z), Vector3.new(4, BARRIER, 4) * Vector3.new(scale, 1, scale), "WaypointCollision")
end

-- Bridges in zones 2-3 (options.Style): "Red" (a vermilion-railed shrine bridge) or "Stone" (marble with low
-- parapets). Options.Length along local Z (default 26). Visual only: players cross on the safety floor.
themedBridge = function(ctx: Ctx, cf: CFrame, scale: number, options: any)
	local s = scale
	local length = (tonumber(options.Length) or 26) * s
	if options.Style == "Red" then
		slab(ctx.Decor, "BridgeDeck", Vector3.new(11 * s, 0.6, length), cf * CFrame.new(0, -0.22, 0), Enum.Material.WoodPlanks, Color3.fromRGB(110, 70, 52), true)
		for _, x in { -5.2, 5.2 } do
			slab(ctx.Decor, "BridgeRail", Vector3.new(0.5, 0.5, length) * Vector3.new(s, s, 1), cf * CFrame.new(x * s, 2.6 * s, 0), Enum.Material.Wood, Palette.Vermilion, true)
			slab(ctx.Decor, "BridgeRailLow", Vector3.new(0.35, 0.35, length) * Vector3.new(s, s, 1), cf * CFrame.new(x * s, 1.3 * s, 0), Enum.Material.Wood, Palette.Vermilion)
			for k = 0, 4 do
				local z = -length / 2 + length * k / 4
				slab(ctx.Decor, "BridgePost", Vector3.new(0.6, 3, 0.6) * s, cf * CFrame.new(x * s, 1.3 * s, z), Enum.Material.Wood, Palette.Vermilion)
				if k == 0 or k == 4 then
					blob(ctx.Decor, "BridgeGiboshi", Vector3.new(0.9, 1.2, 0.9) * s, cf * CFrame.new(x * s, 3.3 * s, z), Enum.Material.Foil, Palette.Gold)
				end
			end
		end
	else
		slab(ctx.Decor, "BridgeDeck", Vector3.new(11 * s, 0.6, length), cf * CFrame.new(0, -0.22, 0), Enum.Material.Marble, Palette.MarbleDark, true)
		for _, x in { -5.4, 5.4 } do
			slab(ctx.Decor, "BridgeParapet", Vector3.new(0.9 * s, 1.6 * s, length), cf * CFrame.new(x * s, 0.8 * s, 0), Enum.Material.Marble, Palette.Marble, true)
			slab(ctx.Decor, "BridgeCoping", Vector3.new(1.2 * s, 0.3 * s, length + 0.4 * s), cf * CFrame.new(x * s, 1.75 * s, 0), Enum.Material.Marble, Palette.MarbleDark)
			for _, z in { -length / 2, length / 2 } do
				slab(ctx.Decor, "BridgePier", Vector3.new(1.6, 2.8, 1.6) * s, cf * CFrame.new(x * s, 1.4 * s, z), Enum.Material.Marble, Palette.Marble, true)
			end
		end
	end
end

-- The Waygate worlds (wave 4): Olympus and Frostveil ---------------------------------------------------------
-- The Waygate (every hub and return portal), the worlds' waypoints, and their props: Olympus's light bridges, clouds,
-- golden temples, god statues, fire bowls, olive trees, the forge, harpy nests and storm pylons; Frostveil's pines,
-- palisades, watchtowers, longhouses, bonfires, runestones, ice floes, frozen falls, the aurora, ice spires, the
-- frozen longship and the jotun's throne. Plain parts, Fire / ParticleEmitter / Beam for the living bits.

local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"

local function seq(points: { { number } }): NumberSequence
	local keys = {}
	for _, p in points do
		table.insert(keys, NumberSequenceKeypoint.new(p[1], p[2]))
	end
	return NumberSequence.new(keys)
end

-- Sparkling motes on `part` (its whole surface emits).
local function motes(part: BasePart, color: Color3, rate: number, size: number, rise: number?)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Motes"
	emitter.Texture = SPARKLE
	emitter.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = seq({ { 0, size }, { 0.5, size * 0.8 }, { 1, 0 } })
	emitter.Transparency = seq({ { 0, 0.2 }, { 0.7, 0.4 }, { 1, 1 } })
	emitter.Lifetime = NumberRange.new(1.2, 2.4)
	emitter.Rate = rate
	emitter.Speed = NumberRange.new(0.4, 1.8)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-160, 160)
	emitter.Drag = 1
	emitter.Acceleration = Vector3.new(0, rise or 0, 0)
	emitter.Parent = part
	return emitter
end

local function fireOn(part: BasePart, size: number, color: Color3, secondary: Color3)
	local fire = Instance.new("Fire")
	fire.Size = math.clamp(size, 2, 30)
	fire.Heat = math.clamp(size * 1.5, 4, 25)
	fire.Color = color
	fire.SecondaryColor = secondary
	fire.Parent = part
	return fire
end

local function worldLook(ctx: Ctx): (Enum.Material, Color3, Color3, Color3)
	local theme = ctx.Zone.Data and ctx.Zone.Data.Theme
	if theme == "Frostveil" then
		return Enum.Material.Slate, Color3.fromRGB(150, 158, 172), Color3.fromRGB(96, 104, 118), Palette.RuneGlow
	elseif theme == "Olympus" or theme == "Asphodel" then
		return Enum.Material.Marble, Palette.Marble, Palette.MarbleDark, Palette.SunGlow
	elseif theme == "Yomi" then
		return Enum.Material.Slate, Palette.Stone, Palette.StoneDark, Palette.LanternGlow
	elseif theme == "Labyrinth" then
		return Enum.Material.Limestone, Color3.fromRGB(206, 190, 158), Color3.fromRGB(150, 134, 106), Color3.fromRGB(90, 230, 220)
	elseif theme == "Gehenna" then
		return Enum.Material.Basalt, Color3.fromRGB(78, 64, 66), Color3.fromRGB(42, 34, 38), Palette.Lava
	elseif theme == "Pandemonium" then
		return Enum.Material.Slate, Color3.fromRGB(100, 90, 108), Color3.fromRGB(52, 44, 60), Color3.fromRGB(200, 120, 255)
	end
	return Enum.Material.Sandstone, Palette.Sandstone, Palette.SandstoneDark, Palette.Gold
end

-- A Waygate: a round dais ringed by eight rune-cut standing stones, a gilded ring arch over it holding a swirling
-- disc of portal light, a pillar of light into the sky. Its marker (Markers.Waygate: attributes Waygate = id,
-- WaygateColor, ZoneId) sits in the ring; PortalService / PortalUi do the rest (F to open the world list). Options:
-- Id, Color (the portal's light). The ring faces local ±Z; nobody walks through it.
function Procedural.Waygate(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local id = if type(o.Id) == "string" then o.Id else ctx.Zone.Id .. "_Waygate"
	local glow = if typeof(o.Color) == "Color3" then o.Color else Color3.fromRGB(255, 200, 110)
	local material, stone, dark = worldLook(ctx)
	local white = Color3.new(1, 1, 1)
	-- polish step 4: the inlays, runes and rims glow in a softened tone of the portal colour (full neon read as toy
	-- rings, worst in the dark worlds); the infernal worlds' arch is black iron, not gold leaf
	local theme = ctx.Zone.Data and ctx.Zone.Data.Theme
	local infernal = theme == "Gehenna" or theme == "Pandemonium"
	local neon = glow:Lerp(Color3.fromRGB(120, 112, 122), if infernal or theme == "Asphodel" then 0.4 else 0.18)
	local ringLight = if infernal then Color3.fromRGB(70, 62, 66) else Palette.GoldLeaf
	local ringDark = if infernal then Color3.fromRGB(44, 38, 42) else Palette.GoldDeep
	local ringMaterial = if infernal then Enum.Material.Metal else Enum.Material.Foil
	-- the dais and its inlaid ring
	dress(ctx.Decor, { Name = "WaygateDais", Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.2, 30 * s, 30 * s), CFrame = cf * CFrame.new(0, 0.25, 0) * UPRIGHT, Material = material, Color = dark })
	local top = dress(ctx.Decor, { Name = "WaygateDaisTop", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 27 * s, 27 * s), CFrame = cf * CFrame.new(0, 0.8, 0) * UPRIGHT, Material = material, Color = stone })
	dress(ctx.Decor, { Name = "WaygateInlay", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.32, 23 * s, 23 * s), CFrame = cf * CFrame.new(0, 0.82, 0) * UPRIGHT, Material = Enum.Material.Neon, Color = neon })
	dress(ctx.Decor, { Name = "WaygateInlayInner", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.34, 21.6 * s, 21.6 * s), CFrame = cf * CFrame.new(0, 0.83, 0) * UPRIGHT, Material = material, Color = stone })
	motes(top, glow, 10, 0.5 * s, 2.5)
	-- the standing stones (none where the arch stands, on local ±X)
	for k = 0, 7 do
		local a = math.rad(22.5 + k * 45)
		local h = (if k % 2 == 0 then 11 else 8.5) * s
		local x, z = math.cos(a) * 15.5 * s, math.sin(a) * 15.5 * s
		local at = cf * CFrame.new(x, 0, z) * CFrame.Angles(0, -a + math.pi / 2, 0)
		slab(ctx.Tall, "WaygateStone", Vector3.new(2.8 * s, h, 1.7 * s), at * CFrame.new(0, h / 2, 0) * CFrame.Angles(math.rad(-3), 0, 0), material, stone, true)
		slab(ctx.Tall, "WaygateRune", Vector3.new(0.45 * s, h * 0.6, 1.8 * s), at * CFrame.new(0, h * 0.5, 0), Enum.Material.Neon, neon)
		ball(ctx.Decor, "WaygateStoneOrb", 1 * s, at * CFrame.new(0, h + 0.8 * s, 0), Enum.Material.Neon, neon)
		solid(ctx, cf, x, z, 2.8 * s, 2.8 * s, h)
	end
	-- the arch: a gilded ring on a plinth, a keystone gem, an inner rim of light
	local radius = 9 * s
	local center = cf * CFrame.new(0, radius + 2 * s, 0)
	slab(ctx.Tall, "WaygatePlinth", Vector3.new(9 * s, 2.2 * s, 4.6 * s), cf * CFrame.new(0, 1.1 * s, 0), material, dark, true)
	local segments = 24
	for i = 0, segments - 1 do
		local a = i * (2 * math.pi / segments)
		local seg = center * CFrame.Angles(0, 0, a)
		slab(ctx.Tall, "WaygateRing", Vector3.new(2 * math.pi * radius / segments + 0.35 * s, 2.3 * s, 2.6 * s), seg * CFrame.new(0, radius, 0), ringMaterial, if i % 2 == 0 then ringLight else ringDark, true)
		slab(ctx.Tall, "WaygateRim", Vector3.new(2 * math.pi * (radius - 1.3 * s) / segments + 0.2, 0.35 * s, 0.7 * s), seg * CFrame.new(0, radius - 1.3 * s, 0), Enum.Material.Neon, neon)
	end
	ball(ctx.Tall, "WaygateKeystone", 2.4 * s, center * CFrame.new(0, radius + 1.2 * s, 0), Enum.Material.Neon, neon)
	for _, side in { -1, 1 } do
		wedgePart(ctx.Tall, "WaygateFin", Vector3.new(1.2 * s, 3 * s, 2.6 * s), center * CFrame.new(side * 1.6 * s, radius + 1.6 * s, 0) * CFrame.Angles(0, math.rad(side * 90), 0), ringMaterial, ringLight)
	end
	-- the portal surface: two discs of light (the client spins a swirl over them) and drifting sparks
	local disc = dress(ctx.Decor, { Name = "WaygatePortal", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 2 * radius - 1.8 * s, 2 * radius - 1.8 * s), CFrame = center * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = glow, Transparency = 0.45 })
	dress(ctx.Decor, { Name = "WaygateHeart", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, radius, radius), CFrame = center * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = glow:Lerp(white, 0.55), Transparency = 0.3 })
	motes(disc, glow, 36, 0.7 * s)
	-- the pillar of light
	local anchor = decor({ Name = "WaygateBeam", Size = Vector3.one * 0.2, CFrame = cf * CFrame.new(0, 1, 0), Transparency = 1 }, ctx.Decor)
	local a0 = Instance.new("Attachment")
	a0.Parent = anchor
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, 90 * s, 0)
	a1.Parent = anchor
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Width0 = 9 * s
	beam.Width1 = 2 * s
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Segments = 1
	beam.Color = ColorSequence.new(glow, glow:Lerp(white, 0.5))
	beam.Transparency = seq({ { 0, 0.6 }, { 0.5, 0.82 }, { 1, 1 } })
	beam.Parent = anchor
	addLight(ctx, center.Position, glow, 40, 2.2)
	marker(ctx, "Waygate", center, Vector3.new(2 * radius, 2 * radius, 3 * s), {
		Waygate = id,
		WaygateColor = glow,
		ZoneId = ctx.Zone.Id,
	})
	solid(ctx, cf, 0, 0, 2 * radius + 2 * s, 2.6 * s, 2 * radius + 4 * s) -- the ring and its plinth
end

-- The worlds' waypoints (Theme "Olympus": a fluted marble pillar with a golden bowl and a sun orb; "Frostveil": a
-- tall runestone wreathed in rune-light), on the same plinth and ring, with the same marker and collision.
function Procedural.WorldWaypoint(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local id = options and options.Id or "Waypoint"
	local wp = ctx.Zone.Waypoints[id]
	local s = scale
	local at = cf.Position
	local frost = ctx.Zone.Data.Theme == "Frostveil"
	local infernal = ctx.Zone.Data.Theme == "Gehenna" or ctx.Zone.Data.Theme == "Pandemonium"
	local material, stone, dark, glow = worldLook(ctx)
	-- polish step 4: the dark worlds' ring and seams glow softer (their full neon read as road paint at night)
	local neon = if infernal then glow:Lerp(Color3.fromRGB(110, 100, 110), 0.4) else glow
	decor({ Name = "WaypointPlinth", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, 15, 15) * s, CFrame = CFrame.new(at + Vector3.new(0, 0.2, 0)) * UPRIGHT, Material = material, Color = dark }, ctx.Decor)
	decor({ Name = "WaypointRing", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 12, 12) * s, CFrame = CFrame.new(at + Vector3.new(0, 0.32, 0)) * UPRIGHT, Material = Enum.Material.Neon, Color = neon }, ctx.Decor)
	decor({ Name = "WaypointInner", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.34, 10.6, 10.6) * s, CFrame = CFrame.new(at + Vector3.new(0, 0.33, 0)) * UPRIGHT, Material = material, Color = stone }, ctx.Decor)
	if frost then
		slab(ctx.Decor, "WaypointBase", Vector3.new(5, 1.4, 4) * s, cf * CFrame.new(0, 0.7 * s, 0), material, dark, true)
		slab(ctx.Tall, "WaypointStone", Vector3.new(3, 12, 1.8) * s, cf * CFrame.new(0, 7.2 * s, 0), material, stone, true)
		wedgePart(ctx.Tall, "WaypointCap", Vector3.new(3, 1.6, 0.9) * s, cf * CFrame.new(0, 14 * s, -0.45 * s), material, stone, true)
		wedgePart(ctx.Tall, "WaypointCap", Vector3.new(3, 1.6, 0.9) * s, cf * CFrame.new(0, 14 * s, 0.45 * s) * CFrame.Angles(0, math.pi, 0), material, stone, true)
		for _, z in { -0.95, 0.95 } do
			slab(ctx.Decor, "WaypointRunes", Vector3.new(0.5, 9, 0.1) * s, cf * CFrame.new(0, 7.4 * s, z * s), Enum.Material.Neon, glow)
			for k = 0, 3 do
				slab(ctx.Decor, "WaypointRuneMark", Vector3.new(1.6, 0.3, 0.1) * s, cf * CFrame.new(0, (4 + k * 2.2) * s, z * s) * CFrame.Angles(0, 0, math.rad(if k % 2 == 0 then 30 else -30)), Enum.Material.Neon, glow)
			end
		end
		blob(ctx.Decor, "WaypointSnow", Vector3.new(3.4, 0.8, 2.2) * s, cf * CFrame.new(0, 13.4 * s, 0), Enum.Material.Snow, Palette.Snow)
	elseif infernal then
		-- Gehenna / Pandemonium: a black obelisk with glowing glyph seams and a flame in an iron crown
		slab(ctx.Decor, "WaypointBase", Vector3.new(5, 1.4, 5) * s, cf * CFrame.new(0, 0.7 * s, 0), material, dark, true)
		slab(ctx.Tall, "WaypointStone", Vector3.new(2.8, 11, 2.8) * s, cf * CFrame.new(0, 6.9 * s, 0), material, stone, true)
		wedgePart(ctx.Tall, "WaypointCap", Vector3.new(2.8, 1.6, 1.4) * s, cf * CFrame.new(0, 13.2 * s, -0.7 * s), material, dark, true)
		wedgePart(ctx.Tall, "WaypointCap", Vector3.new(2.8, 1.6, 1.4) * s, cf * CFrame.new(0, 13.2 * s, 0.7 * s) * CFrame.Angles(0, math.pi, 0), material, dark, true)
		for k = 0, 3 do
			slab(ctx.Decor, "WaypointRunes", Vector3.new(0.4, 8, 0.1) * s, cf * CFrame.Angles(0, math.rad(k * 90), 0) * CFrame.new(0, 7 * s, 1.45 * s), Enum.Material.Neon, neon)
		end
		local flame = blob(ctx.Decor, "WaypointFlame", Vector3.new(1.6, 2.4, 1.6) * s, cf * CFrame.new(0, 15 * s, 0), Enum.Material.Neon, glow, false, 0.15)
		fireOn(flame, 3 * s, glow, Palette.Ember)
	else
		slab(ctx.Decor, "WaypointBase", Vector3.new(5, 1.4, 5) * s, cf * CFrame.new(0, 0.7 * s, 0), material, dark, true)
		marbleColumn(ctx, cf * CFrame.new(0, 1.4 * s, 0), s * 0.8, 9 * s, false)
		column(ctx.Decor, "WaypointBowl", cf * CFrame.new(0, 12.6 * s, 0), 1 * s, 4.2 * s, Enum.Material.Foil, Palette.GoldLeaf, true)
		local flame = blob(ctx.Decor, "WaypointFlame", Vector3.new(1.8, 2.6, 1.8) * s, cf * CFrame.new(0, 14.3 * s, 0), Enum.Material.Neon, Palette.Ember, false, 0.1)
		fireOn(flame, 3 * s, Palette.Ember, Palette.SunGlow)
		dress(ctx.Decor, { Name = "WaypointHalo", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.2, 5.2, 5.2) * s, CFrame = cf * CFrame.new(0, 17.5 * s, 0) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = Palette.GoldLeaf, Transparency = 0.35 })
	end
	local orb = ball(ctx.Decor, "WaypointOrb", 2.4 * s, cf * CFrame.new(0, 17.5 * s, 0), Enum.Material.Neon, glow)
	motes(orb, glow, 6, 0.4 * s, 1)
	addLight(ctx, at + Vector3.new(0, 15, 0) * s, glow, 30, 1.6)
	marker(ctx, "Waypoint_" .. id, CFrame.new(at + Vector3.new(0, 1, 0)), Vector3.new(12, 2, 12), {
		Waypoint = id,
		WaypointName = if wp then wp.Name else id,
		ZoneId = ctx.Zone.Id,
	})
	addCollision(ctx.Zone, CFrame.new(at.X, ctx.Zone.FloorY - 2 + BARRIER / 2, at.Z), Vector3.new(4, BARRIER, 4) * Vector3.new(scale, 1, scale), "WaypointCollision")
end

-- Olympus ---------------------------------------------------------------------------------------------------

-- The bands of Iris's rainbow across a bridge of light (polish step 2: the deck was one white-gold neon slab that
-- bloomed out with no form; now a pale glass deck carrying soft rainbow bands, the neon kept thin).
local IRIS_BANDS = {
	Color3.fromRGB(255, 150, 140),
	Color3.fromRGB(255, 200, 130),
	Color3.fromRGB(250, 236, 150),
	Color3.fromRGB(160, 226, 170),
	Color3.fromRGB(140, 200, 250),
	Color3.fromRGB(196, 160, 250),
}

-- A bridge of light over a chasm: a translucent glass deck along local Z striped with Iris's rainbow, golden rails,
-- posts and pylons at both ends. Options: Length (studs), Width (14). Visual only: the zone's void collision leaves
-- the bridge's band open.
function Procedural.LightBridge(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local length = (tonumber(o.Length) or 60) * scale
	local width = (tonumber(o.Width) or 14) * scale
	local deck = slab(ctx.Decor, "LightDeck", Vector3.new(width, 0.4, length), cf * CFrame.new(0, -0.12, 0), Enum.Material.Glass, Palette.LightDeck, false, 0.35)
	local band = (width * 0.8) / #IRIS_BANDS
	for i, color in IRIS_BANDS do
		local x = -width * 0.4 + band * (i - 0.5)
		slab(ctx.Decor, "LightBand", Vector3.new(band * 0.9, 0.42, length), cf * CFrame.new(x, -0.09, 0), Enum.Material.Neon, color, false, 0.55)
	end
	slab(ctx.Decor, "LightVeil", Vector3.new(width * 0.8, 4, length - 4), cf * CFrame.new(0, -2.6, 0), Enum.Material.Glass, Palette.LightDeck, false, 0.9)
	motes(deck, Palette.SunGlow, math.clamp(length / 12, 4, 16), 0.5, 1.5)
	for _, side in { -1, 1 } do
		local x = side * (width / 2 - 0.4)
		rod(ctx.Decor, "LightRail", cf * CFrame.new(x, 2.7, 0) * CFrame.Angles(0, math.rad(90), 0), length, 0.35, Enum.Material.Foil, Palette.GoldLeaf)
		local posts = math.max(math.floor(length / 18), 2)
		for k = 0, posts do
			local z = -length / 2 + length * k / posts
			slab(ctx.Decor, "LightPost", Vector3.new(0.5, 2.7, 0.5), cf * CFrame.new(x, 1.35, z), Enum.Material.Foil, Palette.GoldDeep)
		end
		for _, z in { -length / 2 + 2, length / 2 - 2 } do
			local base = cf * CFrame.new(side * (width / 2 + 0.8), 0, z)
			column(ctx.Tall, "BridgePylon", base * CFrame.new(0, 3.6, 0), 7.2, 1.3, Enum.Material.Foil, Palette.GoldLeaf, true)
			ball(ctx.Decor, "BridgePylonOrb", 1.7, base * CFrame.new(0, 8, 0), Enum.Material.Neon, Palette.SunGlow)
			solid(ctx, cf, side * (width / 2 + 0.8), z, 1.6, 1.6, 7)
		end
	end
	addLight(ctx, (cf * CFrame.new(0, 3, 0)).Position, Palette.SunGlow, math.min(length * 0.5, 40), 0.9)
	-- polish step 4: the island grass blades poked up through the glass deck where it lands; under the deck's
	-- footprint the grass becomes bare ground (Terrain:ReplaceMaterial on the 4-stud grid round it)
	local corners = {}
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			table.insert(corners, (cf * CFrame.new(x * (width / 2 + 2), 0, z * (length / 2 + 2))).Position)
		end
	end
	local lo, hi = corners[1], corners[1]
	for _, c in corners do
		lo, hi = lo:Min(c), hi:Max(c)
	end
	local function grid(v: number, up: boolean): number
		return if up then math.ceil(v / 4) * 4 else math.floor(v / 4) * 4
	end
	local region = Region3.new(
		Vector3.new(grid(lo.X, false), grid(cf.Position.Y - 8, false), grid(lo.Z, false)),
		Vector3.new(grid(hi.X, true), grid(cf.Position.Y + 4, true), grid(hi.Z, true))
	)
	for _, material in { Enum.Material.Grass, Enum.Material.LeafyGrass } do
		pcall(function()
			workspace.Terrain:ReplaceMaterial(region, 4, material, Enum.Material.Ground)
		end)
	end
end

-- A drifting cloud bank: a few soft ellipsoids (decor; place it with a y offset).
function Procedural.Cloud(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	for i = 1, r:NextInteger(3, 6) do
		local size = Vector3.new(r:NextNumber(14, 26), r:NextNumber(5, 9), r:NextNumber(10, 20)) * scale
		local offset = Vector3.new(r:NextNumber(-14, 14), r:NextNumber(-2, 3), r:NextNumber(-10, 10)) * scale
		blob(ctx.Decor, "Cloud", size, cf * CFrame.new(offset), Enum.Material.SmoothPlastic, if i % 2 == 0 then Palette.Cloud else Palette.CloudShade, false, r:NextNumber(0.05, 0.25))
	end
end

-- The cloud sea far below the islands: a flat warm floor and a thin bright layer over it. Options: Size (2600).
function Procedural.CloudSea(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local size = (tonumber(opt(options).Size) or 2600) * scale
	local half = size / 2
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			slab(ctx.Decor, "CloudSea", Vector3.new(half, 2, half), cf * CFrame.new(x * half / 2, 0, z * half / 2), Enum.Material.SmoothPlastic, Palette.CloudShade)
			slab(ctx.Decor, "CloudSeaMist", Vector3.new(half, 1, half), cf * CFrame.new(x * half / 2, 14, z * half / 2), Enum.Material.SmoothPlastic, Palette.Cloud, false, 0.55)
		end
	end
end

-- A whole temple of the gods: a three-step stylobate, a peristyle of marble columns under a gilded entablature and a
-- pediment roof, a golden altar fire inside. Options: Width (40), Depth (26), Ruined (no roof, some columns broken).
function Procedural.GoldTemple(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local s = scale
	local w, d = (tonumber(o.Width) or 40) * s, (tonumber(o.Depth) or 26) * s
	local ruined = o.Ruined == true
	local full = 16 * s
	local marble = Enum.Material.Marble
	for i, step in { { 8, 0.2, Palette.MarbleDark }, { 5, 0.5, Palette.Marble }, { 2, 0.8, Palette.Marble } } do
		slab(ctx.Decor, "Stylobate" .. i, Vector3.new(w + step[1] * s, 0.4, d + step[1] * s), cf * CFrame.new(0, step[2], 0), marble, step[3])
	end
	local nx = math.max(math.floor(w / (6.5 * s) + 0.5), 2)
	local nz = math.max(math.floor(d / (6.5 * s) + 0.5), 2)
	local function place(x: number, z: number)
		if ruined and r:NextNumber() < 0.35 then
			marbleColumn(ctx, cf * CFrame.new(x, 1, z), s, full * r:NextNumber(0.25, 0.55), true)
		else
			marbleColumn(ctx, cf * CFrame.new(x, 1, z), s, full, false)
		end
	end
	for i = 0, nx do
		local x = -w / 2 + w * i / nx
		place(x, -d / 2)
		place(x, d / 2)
	end
	for j = 1, nz - 1 do
		local z = -d / 2 + d * j / nz
		place(-w / 2, z)
		place(w / 2, z)
	end
	local top = 1 + 0.9 * s + full + 1 * s
	if ruined then
		-- only the back architrave still spans its columns
		slab(ctx.Tall, "Architrave", Vector3.new(w + 4 * s, 2.2 * s, 4 * s), cf * CFrame.new(0, top + 1.1 * s, -d / 2), marble, Palette.Marble, true)
		slab(ctx.Tall, "Frieze", Vector3.new(w + 4 * s, 0.8 * s, 4.2 * s), cf * CFrame.new(0, top + 2.6 * s, -d / 2), Enum.Material.Foil, Palette.GoldDeep, true)
	else
		slab(ctx.Tall, "Entablature", Vector3.new(w + 4 * s, 2.4 * s, d + 4 * s), cf * CFrame.new(0, top + 1.2 * s, 0), marble, Palette.Marble, true)
		slab(ctx.Tall, "Frieze", Vector3.new(w + 4.3 * s, 1 * s, d + 4.3 * s), cf * CFrame.new(0, top + 2.9 * s, 0), Enum.Material.Foil, Palette.GoldLeaf, true)
		gable(ctx.Tall, "TempleRoof", cf * CFrame.new(0, top + 3.4 * s, 0), w + 5 * s, d + 5 * s, 0, d * 0.28, marble, Palette.Marble)
		for _, x in { -1, 1 } do
			ball(ctx.Tall, "Acroterion", 1.8 * s, cf * CFrame.new(x * (w / 2 + 2 * s), top + 3.4 * s + d * 0.28 + 0.6 * s, 0), Enum.Material.Foil, Palette.GoldLeaf)
		end
	end
	slab(ctx.Decor, "Altar", Vector3.new(4, 2.4, 3) * s, cf * CFrame.new(0, 1 + 1.2 * s, 0), Enum.Material.Foil, Palette.GoldDeep, true)
	local flame = blob(ctx.Decor, "AltarFire", Vector3.new(1.6, 2.6, 1.6) * s, cf * CFrame.new(0, 1 + 3.6 * s, 0), Enum.Material.Neon, Palette.Ember, false, 0.1)
	fireOn(flame, 3 * s, Palette.Ember, Palette.SunGlow)
	addLight(ctx, (cf * CFrame.new(0, 5 * s, 0)).Position, Palette.SunGlow, 26 * s, 1.3)
	solid(ctx, cf, 0, 0, 4 * s, 3 * s, 2.4 * s)
end

-- A god's statue on a gilt-banded plinth, facing local +Z. Options: God = "Zeus" (thunderbolt raised) | "Athena"
-- (spear and shield) | "Apollo" (sun halo, lyre) | "Hera" (crown, sceptre) | "Poseidon" (trident); Broken (head and
-- raised arm gone, the head lying at the plinth's foot).
function Procedural.GodStatue(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local god = tostring(o.God or "Zeus")
	local broken = o.Broken == true
	local marble, gold, metal = Enum.Material.Marble, Palette.GoldLeaf, Enum.Material.Foil
	local body = Palette.Marble
	slab(ctx.Tall, "StatuePlinth", Vector3.new(8, 3, 8) * s, cf * CFrame.new(0, 1.5 * s, 0), marble, Palette.MarbleDark, true)
	slab(ctx.Tall, "StatuePlinthBand", Vector3.new(8.3, 0.6, 8.3) * s, cf * CFrame.new(0, 2.6 * s, 0), metal, Palette.GoldDeep)
	local base = cf * CFrame.new(0, 3 * s, 0)
	-- (polish step 6) The body is carved, not blobbed: a fluted chiton (a column with a flared hem and fold ridges), a
	-- broad shoulder line, a himation drape across the chest, a neck, hair cap and beard, and jointed arms (upper arm,
	-- forearm, hand), so the iso camera sees a figure: shoulders, raised arm, head. Front = local +Z.
	local shade = Palette.MarbleDark:Lerp(body, 0.35)
	slab(ctx.Tall, "StatuePlinthStep", Vector3.new(9.6, 1, 9.6) * s, cf * CFrame.new(0, 0.5 * s, 0), marble, Palette.MarbleDark, true)
	column(ctx.Tall, "StatueRobe", base * CFrame.new(0, 5 * s, 0), 10 * s, 5.4 * s, marble, body, true)
	column(ctx.Tall, "StatueHem", base * CFrame.new(0, 0.6 * s, 0.1 * s), 1.2 * s, 6.3 * s, marble, shade, true)
	for i = 0, 3 do
		local a = math.rad(i * 90 + 45)
		slab(ctx.Tall, "StatueFold", Vector3.new(0.55, 9.2, 0.55) * s, base * CFrame.new(math.sin(a) * 2.65 * s, 5 * s, math.cos(a) * 2.65 * s), marble, shade)
	end
	blob(ctx.Tall, "StatueWaist", Vector3.new(4.8, 3, 3.4) * s, base * CFrame.new(0, 10.4 * s, 0), marble, body, true)
	slab(ctx.Tall, "StatueChest", Vector3.new(5.8, 4.6, 3.4) * s, base * CFrame.new(0, 13 * s, 0), marble, body, true)
	rod(ctx.Tall, "StatueShoulders", base * CFrame.new(0, 15.1 * s, 0), 8.2 * s, 2.3 * s, marble, body, true)
	-- the himation: from the left shoulder down across the chest to the right hip, a gold hem along it
	local drape = base * CFrame.new(-0.3 * s, 12.6 * s, 0.35 * s) * CFrame.Angles(0, 0, math.rad(32))
	slab(ctx.Tall, "StatueDrape", Vector3.new(2.4, 9.4, 3.9) * s, drape, marble, shade, true)
	slab(ctx.Tall, "StatueSash", Vector3.new(0.45, 9.4, 4.0) * s, drape * CFrame.new(1.2 * s, 0, 0), metal, gold)
	column(ctx.Tall, "StatueNeck", base * CFrame.new(0, 16.6 * s, 0.1 * s), 1.6 * s, 1.7 * s, marble, body)
	local function limb(name: string, a: Vector3, b: Vector3, diameter: number)
		local from = (base * CFrame.new(a * s)).Position
		local to = (base * CFrame.new(b * s)).Position
		rod(ctx.Tall, name, CFrame.lookAt((from + to) / 2, to) * CFrame.Angles(0, math.rad(90), 0), (to - from).Magnitude + diameter * 0.5, diameter, marble, body, true)
	end
	-- the lowered left arm: upper arm down, forearm forward, the hand out in front
	limb("StatueArm", Vector3.new(-3.9, 15.1, 0), Vector3.new(-4.3, 11.6, 0.2), 1.6 * s)
	limb("StatueForearm", Vector3.new(-4.3, 11.6, 0.2), Vector3.new(-4.1, 10.2, 2.6), 1.4 * s)
	local leftHand = base * CFrame.new(-4.1 * s, 10.2 * s, 2.6 * s)
	ball(ctx.Tall, "StatueHand", 1.5 * s, leftHand, marble, body)
	-- the right arm: raised (Zeus, Poseidon) or holding a staff upright (Athena, Hera, Apollo)
	local raised = god == "Zeus" or god == "Poseidon"
	local rightHand: CFrame
	if raised then
		if not broken then
			limb("StatueArm", Vector3.new(3.9, 15.1, 0), Vector3.new(5.6, 18.2, 0.3), 1.6 * s)
			limb("StatueForearm", Vector3.new(5.6, 18.2, 0.3), Vector3.new(5.4, 21.6, 0.9), 1.4 * s)
			ball(ctx.Tall, "StatueHand", 1.6 * s, base * CFrame.new(5.4 * s, 21.8 * s, 0.9 * s), marble, body)
		end
		rightHand = base * CFrame.new(5.4 * s, 21.8 * s, 0.9 * s)
	else
		limb("StatueArm", Vector3.new(3.9, 15.1, 0), Vector3.new(4.4, 11.8, 0.4), 1.6 * s)
		limb("StatueForearm", Vector3.new(4.4, 11.8, 0.4), Vector3.new(4.2, 10.8, 2.4), 1.4 * s)
		ball(ctx.Tall, "StatueHand", 1.5 * s, base * CFrame.new(4.2 * s, 10.8 * s, 2.4 * s), marble, body)
		rightHand = base * CFrame.new(4.2 * s, 10 * s, 2.4 * s)
	end
	if broken then
		ball(ctx.Decor, "StatueHeadFallen", 2.9 * s, cf * CFrame.new(5.6 * s, 1.4 * s, 4.8 * s), marble, body)
		slab(ctx.Decor, "StatueRubble", Vector3.new(2.4, 1.2, 1.8) * s, cf * CFrame.new(-5 * s, 0.6 * s, 4.4 * s) * CFrame.Angles(0, 0.6, 0.2), marble, Palette.MarbleDark)
		slab(ctx.Tall, "StatueBreak", Vector3.new(3, 1, 2.2) * s, base * CFrame.new(0, 16.6 * s, 0) * CFrame.Angles(0.2, 0, -0.25), marble, Palette.MarbleDark)
	else
		ball(ctx.Tall, "StatueHead", 3 * s, base * CFrame.new(0, 18.6 * s, 0.1 * s), marble, body)
		blob(ctx.Tall, "StatueHair", Vector3.new(3.3, 1.9, 3.4) * s, base * CFrame.new(0, 19.4 * s, -0.25 * s), marble, shade)
		if god == "Zeus" or god == "Poseidon" then
			blob(ctx.Tall, "StatueBeard", Vector3.new(2.5, 2.9, 1.7) * s, base * CFrame.new(0, 17.2 * s, 1.05 * s), marble, shade)
		end
		if god == "Athena" then
			blob(ctx.Tall, "StatueHelm", Vector3.new(3.4, 2.4, 3.6) * s, base * CFrame.new(0, 19.5 * s, 0), metal, gold)
			slab(ctx.Tall, "StatueCrest", Vector3.new(0.5, 2.2, 3.8) * s, base * CFrame.new(0, 21.1 * s, -0.4 * s), Enum.Material.Fabric, Color3.fromRGB(170, 40, 36))
		elseif god == "Hera" then
			column(ctx.Tall, "StatuePolos", base * CFrame.new(0, 20.6 * s, 0), 1.6 * s, 2.6 * s, metal, gold)
		elseif god == "Apollo" then
			local halo = dress(ctx.Tall, { Name = "StatueHalo", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 8, 8) * s, CFrame = base * CFrame.new(0, 18.6 * s, -1.6 * s) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = Palette.SunGlow, Transparency = 0.3 })
			motes(halo, Palette.SunGlow, 6, 0.6 * s, 0.5)
		else
			-- a gold laurel wreath round the hair
			for i = 0, 4 do
				local a = math.rad(-70 + i * 35)
				slab(ctx.Tall, "StatueLaurel", Vector3.new(0.8, 0.5, 0.9) * s, base * CFrame.new(math.sin(a) * 1.55 * s, 19.3 * s, math.cos(a) * 1.4 * s) * CFrame.Angles(0, a, 0), metal, gold)
			end
		end
	end
	if god == "Zeus" and not broken then
		-- the sceptre in the lowered hand, planted on the plinth: a tall vertical that reads from far off
		column(ctx.Tall, "StatueSceptre", base * CFrame.new(-4.1 * s, 11.5 * s, 2.6 * s), 23 * s, 0.5 * s, metal, Palette.GoldDeep)
		ball(ctx.Tall, "StatueSceptreCap", 1.3 * s, base * CFrame.new(-4.1 * s, 23.2 * s, 2.6 * s), metal, gold)
	end
	-- attributes
	if god == "Zeus" and not broken then
		-- the thunderbolt: a zigzag held up in the fist, broad enough to read from the iso camera, its neon toned (it
		-- bloomed into a white bar)
		for i, seg in { { 0, 0, 28 }, { 1.0, 2.4, -30 }, { 0, 4.8, 28 }, { 1.0, 7.0, -18 } } do
			slab(ctx.Tall, "Thunderbolt" .. i, Vector3.new(0.9, 2.9, 0.9) * s, rightHand * CFrame.new(seg[1] * s, (0.8 + seg[2]) * s, 0) * CFrame.Angles(0, 0, math.rad(seg[3])), Enum.Material.Neon, Palette.Storm:Lerp(Color3.fromRGB(40, 70, 140), 0.25), false, 0.15)
		end
		addLight(ctx, (rightHand * CFrame.new(0, 3 * s, 0)).Position, Palette.Storm, 20 * s, 1.2)
	elseif god == "Athena" then
		column(ctx.Tall, "StatueSpear", rightHand * CFrame.new(0, 1 * s, 0), 22 * s, 0.5 * s, Enum.Material.Wood, Palette.Bark)
		blob(ctx.Tall, "StatueSpearTip", Vector3.new(0.8, 2, 0.8) * s, rightHand * CFrame.new(0, 12.8 * s, 0), metal, gold)
		dress(ctx.Tall, { Name = "StatueShield", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 6.6, 6.6) * s, CFrame = leftHand * CFrame.new(-0.4 * s, 2 * s, 1.4 * s) * CFrame.Angles(0, math.rad(90), 0), Material = metal, Color = gold, CastShadow = true })
	elseif god == "Hera" then
		column(ctx.Tall, "StatueSceptre", rightHand * CFrame.new(0, 2 * s, 0), 14 * s, 0.45 * s, metal, gold)
		ball(ctx.Tall, "StatueSceptreOrb", 1.2 * s, rightHand * CFrame.new(0, 9.4 * s, 0), Enum.Material.Neon, Palette.SunGlow)
	elseif god == "Poseidon" and not broken then
		column(ctx.Tall, "StatueTrident", rightHand * CFrame.new(0, 2 * s, 0), 18 * s, 0.5 * s, metal, Palette.GoldDeep)
		for _, x in { -0.9, 0, 0.9 } do
			slab(ctx.Tall, "TridentProng", Vector3.new(0.35, 2.4, 0.35) * s, rightHand * CFrame.new(x * s, 12 * s, 0), metal, gold)
		end
	elseif god == "Apollo" then
		for _, x in { -0.8, 0.8 } do
			slab(ctx.Tall, "LyreArm", Vector3.new(0.35, 3.2, 0.35) * s, leftHand * CFrame.new(x * s, 1.6 * s, 0.9 * s) * CFrame.Angles(0, 0, math.rad(-x * 12)), metal, gold)
		end
		slab(ctx.Tall, "LyreBar", Vector3.new(2.2, 0.3, 0.3) * s, leftHand * CFrame.new(0, 3.2 * s, 0.9 * s), metal, gold)
	end
	solid(ctx, cf, 0, 0, 9.6 * s, 9.6 * s, 24 * s)
end

-- A golden tripod fire bowl. Options: Sacred (a big fire and sparks), Cold (no fire: an empty bowl).
function Procedural.FireBowl(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local gold = if ctx.Zone.Data and ctx.Zone.Data.Theme == "Frostveil" then Palette.Bronze else Palette.GoldDeep
	for i = 0, 2 do
		local a = math.rad(i * 120)
		column(ctx.Decor, "BowlLeg", cf * CFrame.new(math.cos(a) * 1.2 * s, 2 * s, math.sin(a) * 1.2 * s), 4 * s, 0.35 * s, Enum.Material.Metal, gold)
	end
	column(ctx.Decor, "Bowl", cf * CFrame.new(0, 4.3 * s, 0), 1 * s, 3.8 * s, Enum.Material.Foil, gold, true)
	column(ctx.Decor, "BowlInside", cf * CFrame.new(0, 4.82 * s, 0), 0.1, 3.2 * s, Enum.Material.SmoothPlastic, Palette.Shadow)
	if not o.Cold then
		-- polish step 4: a soft see-through core under real flames (the bare neon blob read as a toy dome)
		local flame = blob(ctx.Decor, "BowlFlame", Vector3.new(1.4, 2.4, 1.4) * s, cf * CFrame.new(0, 5.9 * s, 0), Enum.Material.Neon, Color3.fromRGB(255, 130, 46), false, 0.2)
		blob(ctx.Decor, "BowlFlameHeart", Vector3.new(0.8, 1.3, 0.8) * s, cf * CFrame.new(0, 5.6 * s, 0), Enum.Material.Neon, Color3.fromRGB(255, 220, 140))
		fireOn(flame, (if o.Sacred then 6 else 3.2) * s, Palette.Ember, Palette.SunGlow)
		addFlameParticles(flame, Palette.Ember, Color3.fromRGB(255, 90, 30), (if o.Sacred then 3.2 else 2) * s)
		if o.Sacred then
			motes(flame, Palette.SunGlow, 14, 0.5 * s, 4)
		end
		local bowlLight = addLight(ctx, (cf * CFrame.new(0, 6.5 * s, 0)).Position, Palette.Ember, (if o.Sacred then 40 else 24) * s, if o.Sacred then 2.2 else 1.5)
		if o.Sacred then
			bowlLight:SetAttribute("Priority", true) -- a camp's sacred fire always gets its light (the budget skipped it)
		end
	end
	solid(ctx, cf, 0, 0, 3 * s, 3 * s, 5 * s)
end

-- A gnarled olive tree (silver-green crown). Options: Golden (a Hesperides tree: golden crown, shining apples).
function Procedural.OliveTree(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local s = scale * r:NextNumber(0.9, 1.1)
	local height = r:NextNumber(5, 7) * s
	local lean = CFrame.Angles(math.rad(r:NextNumber(-10, 10)), 0, math.rad(r:NextNumber(-10, 10)))
	local trunk = cf * lean * CFrame.new(0, height / 2, 0)
	column(ctx.Tall, "OliveTrunk", trunk, height, 1.4 * s, Enum.Material.Wood, Palette.Bark, true)
	rod(ctx.Tall, "OliveBough", trunk * CFrame.new(0, height * 0.25, 0) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), math.rad(45)) * CFrame.new(2 * s, 0, 0), 4 * s, 0.8 * s, Enum.Material.Wood, Palette.Bark, true)
	local crown = (trunk * CFrame.new(0, height / 2 + 1.5 * s, 0)).Position
	local leaf = if o.Golden then Color3.fromRGB(176, 170, 76) else Palette.Olive
	local leafDark = if o.Golden then Color3.fromRGB(140, 140, 64) else Palette.OliveDark
	for i = 1, 4 do
		local size = Vector3.new(r:NextNumber(5, 7.5), r:NextNumber(3.2, 4.6), r:NextNumber(5, 7.5)) * s
		blob(ctx.Tall, "OliveCrown", size, CFrame.new(crown + Vector3.new(r:NextNumber(-2.4, 2.4), r:NextNumber(-0.6, 1.4), r:NextNumber(-2.4, 2.4)) * s), Enum.Material.Grass, if i % 2 == 0 then leaf else leafDark, true)
	end
	if o.Golden then
		for _ = 1, 8 do
			local a, e = r:NextNumber(0, math.pi * 2), r:NextNumber(-0.3, 0.6)
			local at = crown + Vector3.new(math.cos(a) * 3.4, e * 2.4, math.sin(a) * 3.4) * s
			ball(ctx.Decor, "GoldenApple", 0.9 * s, CFrame.new(at), Enum.Material.Neon, Palette.GoldLeaf)
		end
		addLight(ctx, crown, Palette.GoldLeaf, 16 * s, 0.8)
	end
	solid(ctx, cf, 0, 0, 1.8 * s, 1.8 * s, height)
end

-- Hephaestus's forge: a stone hearth with a lava mouth and a smoking chimney, the great anvil, a lava trough.
function Procedural.Forge(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local stone, dark = Enum.Material.Slate, Color3.fromRGB(70, 60, 56)
	slab(ctx.Tall, "ForgeHearth", Vector3.new(10, 6, 7) * s, cf * CFrame.new(0, 3 * s, -2 * s), stone, dark, true)
	local mouth = slab(ctx.Decor, "ForgeMouth", Vector3.new(5, 3, 0.4) * s, cf * CFrame.new(0, 2.6 * s, 1.55 * s), Enum.Material.Neon, Palette.Lava)
	fireOn(mouth, 4 * s, Palette.Lava, Palette.SunGlow)
	local chimney = slab(ctx.Tall, "ForgeChimney", Vector3.new(4, 10, 4) * s, cf * CFrame.new(0, 11 * s, -3 * s), stone, dark, true)
	local smoke = Instance.new("Smoke")
	smoke.Color = Color3.fromRGB(80, 70, 66)
	smoke.Opacity = 0.25
	smoke.RiseVelocity = 6
	smoke.Size = 4 * s
	smoke.Parent = chimney
	slab(ctx.Decor, "ForgeHood", Vector3.new(11, 1, 8) * s, cf * CFrame.new(0, 6.5 * s, -2 * s), Enum.Material.Metal, Palette.Bronze, true)
	-- the anvil
	local anvil = cf * CFrame.new(7 * s, 0, 4 * s)
	slab(ctx.Decor, "AnvilBase", Vector3.new(2.4, 2.2, 1.8) * s, anvil * CFrame.new(0, 1.1 * s, 0), Enum.Material.Metal, Color3.fromRGB(46, 44, 48), true)
	slab(ctx.Decor, "AnvilTop", Vector3.new(4.6, 1.1, 2) * s, anvil * CFrame.new(0, 2.7 * s, 0), Enum.Material.Metal, Color3.fromRGB(60, 58, 64), true)
	wedgePart(ctx.Decor, "AnvilHorn", Vector3.new(2, 1, 1.4) * s, anvil * CFrame.new(3.2 * s, 2.7 * s, 0) * CFrame.Angles(0, math.rad(-90), 0), Enum.Material.Metal, Color3.fromRGB(60, 58, 64))
	rod(ctx.Decor, "HammerHaft", anvil * CFrame.new(-1.6 * s, 3.4 * s, 1.2 * s) * CFrame.Angles(0, 0, math.rad(60)), 4 * s, 0.35 * s, Enum.Material.Wood, Palette.Bark)
	slab(ctx.Decor, "HammerHead", Vector3.new(1, 1.4, 1) * s, anvil * CFrame.new(-0.6 * s, 5.1 * s, 1.2 * s), Enum.Material.Metal, Palette.Bronze)
	slab(ctx.Decor, "LavaTrough", Vector3.new(2, 0.3, 9) * s, cf * CFrame.new(-7 * s, 0.15, 3 * s), Enum.Material.Neon, Palette.Lava)
	addLight(ctx, (cf * CFrame.new(0, 3 * s, 3 * s)).Position, Palette.Lava, 32 * s, 2)
	solid(ctx, cf, 0, -2 * s, 10 * s, 7 * s, 6 * s)
	solid(ctx, cf, 7 * s, 4 * s, 4.6 * s, 2 * s, 3 * s)
end

-- A harpy nest: a ring of twigs, a clutch of pale eggs and stolen golden trinkets (no collision).
function Procedural.Nest(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	for i = 0, 9 do
		local a = i * math.pi / 5 + r:NextNumber(-0.2, 0.2)
		rod(ctx.Decor, "NestTwig", cf * CFrame.new(math.cos(a) * 3 * s, 0.6 * s, math.sin(a) * 3 * s) * CFrame.Angles(0, -a, math.rad(r:NextNumber(-15, 15))) * CFrame.Angles(0, math.rad(90), 0), 4.2 * s, 0.6 * s, Enum.Material.Wood, if i % 2 == 0 then Palette.Bark else Palette.Trunk)
	end
	for i = 1, 3 do
		blob(ctx.Decor, "NestEgg", Vector3.new(1, 1.4, 1) * s, cf * CFrame.new(r:NextNumber(-1.2, 1.2) * s, 0.7 * s, r:NextNumber(-1.2, 1.2) * s) * CFrame.Angles(r:NextNumber(-0.3, 0.3), 0, 0), Enum.Material.SmoothPlastic, Color3.fromRGB(236, 226, 206))
		slab(ctx.Decor, "NestTrinket", Vector3.new(0.6, 0.2, 0.8) * s, cf * CFrame.new(r:NextNumber(-2, 2) * s, 0.2, r:NextNumber(-2, 2) * s) * CFrame.Angles(0, r:NextNumber(0, 3), 0), Enum.Material.Foil, Palette.GoldLeaf)
	end
end

-- One of Zeus's lightning rods: a bronze mast, a crackling storm orb on a ring.
function Procedural.StormPylon(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	slab(ctx.Decor, "PylonBase", Vector3.new(3, 1.2, 3) * s, cf * CFrame.new(0, 0.6 * s, 0), Enum.Material.Marble, Palette.MarbleDark, true)
	column(ctx.Tall, "PylonMast", cf * CFrame.new(0, 7 * s, 0), 12 * s, 1 * s, Enum.Material.Metal, Palette.Bronze, true)
	dress(ctx.Tall, { Name = "PylonRing", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 3.6, 3.6) * s, CFrame = cf * CFrame.new(0, 12.6 * s, 0) * CFrame.Angles(0, 0, 0), Material = Enum.Material.Foil, Color = Palette.GoldDeep })
	local orb = ball(ctx.Decor, "PylonOrb", 2.2 * s, cf * CFrame.new(0, 14 * s, 0), Enum.Material.Neon, Palette.Storm)
	motes(orb, Palette.Storm, 12, 0.6 * s)
	addLight(ctx, (cf * CFrame.new(0, 14 * s, 0)).Position, Palette.Storm, 22 * s, 1.5)
	solid(ctx, cf, 0, 0, 2 * s, 2 * s, 13 * s)
end

-- Frostveil ---------------------------------------------------------------------------------------------------

-- A snow-laden pine: a trunk and four tiers of dark needles, each capped with snow.
function Procedural.Pine(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale * r:NextNumber(0.9, 1.1)
	column(ctx.Tall, "PineTrunk", cf * CFrame.new(0, 3 * s, 0), 6 * s, 1.2 * s, Enum.Material.Wood, Palette.Bark, true)
	for k = 0, 3 do
		local w = (9.5 - k * 2.1) * s
		local y = (5 + k * 4.2) * s
		blob(ctx.Tall, "PineTier", Vector3.new(w, 5.4 * s, w), cf * CFrame.new(0, y, 0), Enum.Material.Grass, if k % 2 == 0 then Palette.Pine else Palette.PineDark, true)
		blob(ctx.Tall, "PineSnow", Vector3.new(w * 0.78, 2 * s, w * 0.78), cf * CFrame.new(r:NextNumber(-0.3, 0.3) * s, y + 1.9 * s, r:NextNumber(-0.3, 0.3) * s), Enum.Material.Snow, Palette.Snow)
	end
	blob(ctx.Tall, "PineTip", Vector3.new(1.8, 3, 1.8) * s, cf * CFrame.new(0, 22 * s, 0), Enum.Material.Snow, Palette.Snow)
	solid(ctx, cf, 0, 0, 2 * s, 2 * s, 20 * s)
end

-- A palisade segment along local X: sharpened logs and a binding beam (the zone's wall() lays its collision).
-- Options: Length (9).
function Procedural.LogWall(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local r = ctx.Rng
	local length = (tonumber(opt(options).Length) or 9) * scale
	local count = math.max(math.floor(length / 2.2), 2)
	for i = 0, count - 1 do
		local x = -length / 2 + (i + 0.5) * length / count
		local h = (6 + r:NextNumber(-0.4, 0.8)) * scale
		column(ctx.Decor, "PalisadeLog", cf * CFrame.new(x, h / 2, 0), h, 1.9 * scale, Enum.Material.Wood, if i % 2 == 0 then Palette.Timber else Palette.TimberDark, true)
		blob(ctx.Decor, "LogTip", Vector3.new(1.4, 1.8, 1.4) * scale, cf * CFrame.new(x, h + 0.4 * scale, 0), if r:NextNumber() < 0.5 then Enum.Material.Snow else Enum.Material.Wood, if r:NextNumber() < 0.5 then Palette.Snow else Palette.Timber)
	end
	slab(ctx.Decor, "PalisadeBeam", Vector3.new(length, 0.6 * scale, 0.5 * scale), cf * CFrame.new(0, 4 * scale, 1 * scale), Enum.Material.Wood, Palette.TimberDark)
end

-- A watchtower at a palisade corner: four posts, a platform with a rail, a peaked roof under snow, a torch.
function Procedural.Watchtower(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	for _, x in { -2.4, 2.4 } do
		for _, z in { -2.4, 2.4 } do
			column(ctx.Tall, "TowerPost", cf * CFrame.new(x * s, 7 * s, z * s), 14 * s, 1 * s, Enum.Material.Wood, Palette.Timber, true)
		end
	end
	slab(ctx.Tall, "TowerFloor", Vector3.new(7, 0.6, 7) * s, cf * CFrame.new(0, 10 * s, 0), Enum.Material.WoodPlanks, Palette.TimberDark, true)
	slab(ctx.Tall, "TowerRail", Vector3.new(7, 1.6, 7) * s, cf * CFrame.new(0, 11.2 * s, 0), Enum.Material.WoodPlanks, Palette.Timber, true, 0)
	gable(ctx.Tall, "TowerRoof", cf * CFrame.new(0, 14 * s, 0), 8 * s, 8 * s, 0, 3.4 * s, Enum.Material.WoodPlanks, Palette.TimberDark)
	gable(ctx.Tall, "TowerSnow", cf * CFrame.new(0, 14.4 * s, 0), 7 * s, 7.4 * s, 0, 3.2 * s, Enum.Material.Snow, Palette.Snow)
	local torch = blob(ctx.Decor, "TowerTorch", Vector3.new(0.9, 1.4, 0.9) * s, cf * CFrame.new(0, 12.6 * s, 3.2 * s), Enum.Material.Neon, Palette.Ember, false, 0.1)
	fireOn(torch, 2 * s, Palette.Ember, Palette.SunGlow)
	addLight(ctx, torch.Position, Palette.Ember, 24 * s, 1.4)
	solid(ctx, cf, 0, 0, 6 * s, 6 * s, 14 * s)
end

-- A Norse longhouse along local X: plank walls on a stone sill, a turf roof under snow, crossed dragon-head gables,
-- a lit door on the +Z side. Options: Length (40), Width (18), Hall (the jarl's hall: shields along the front),
-- Ruined (low broken walls, half a roof, no light).
function Procedural.Longhouse(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local length, width = (tonumber(o.Length) or 40) * s, (tonumber(o.Width) or 18) * s
	local ruined = o.Ruined == true
	local wallH = (if ruined then 3 else 6) * s
	local rise = width * 0.5
	slab(ctx.Decor, "LonghouseSill", Vector3.new(length + 1 * s, 1, width + 1 * s), cf * CFrame.new(0, 0.5, 0), Enum.Material.Slate, Color3.fromRGB(86, 92, 104), true)
	slab(ctx.Tall, "LonghouseWall", Vector3.new(length, wallH, width), cf * CFrame.new(0, wallH / 2 + 0.5, 0), Enum.Material.WoodPlanks, Palette.Timber, true)
	for _, x in { -1, 1 } do
		slab(ctx.Tall, "LonghouseCorner", Vector3.new(1.4 * s, wallH + 0.4, width + 0.6 * s), cf * CFrame.new(x * length / 2, wallH / 2 + 0.5, 0), Enum.Material.Wood, Palette.TimberDark, true)
	end
	if ruined then
		wedgePart(ctx.Tall, "LonghouseRoof", Vector3.new(length * 0.6, rise * 0.8, width / 2 + 1 * s), cf * CFrame.new(-length * 0.15, wallH + 0.5 + rise * 0.4, -width / 4) * CFrame.Angles(0.12, 0, 0.08), Enum.Material.Grass, Palette.Turf, true)
		blob(ctx.Decor, "LonghouseDrift", Vector3.new(length * 0.5, 2.4 * s, width * 0.8), cf * CFrame.new(length * 0.2, 1.2 * s, 0), Enum.Material.Snow, Palette.Snow)
	else
		gable(ctx.Tall, "LonghouseRoof", cf * CFrame.new(0, wallH + 0.5, 0), length + 3 * s, width + 4 * s, 0, rise, Enum.Material.Grass, Palette.Turf)
		gable(ctx.Tall, "LonghouseSnow", cf * CFrame.new(0, wallH + 0.9 * s, 0), length * 0.86, width + 3.2 * s, 0, rise, Enum.Material.Snow, Palette.Snow)
		-- dragon-head barge boards crossing over each gable end
		for _, x in { -1, 1 } do
			local apex = cf * CFrame.new(x * (length / 2 + 1.5 * s), wallH + 0.5 + rise, 0)
			for _, side in { -1, 1 } do
				rod(ctx.Tall, "GableBoard", apex * CFrame.new(0, 0.6 * s, side * 0.8 * s) * CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(0, 0, math.rad(side * 38)), 5 * s, 0.6 * s, Enum.Material.Wood, Palette.TimberDark, true)
			end
			blob(ctx.Tall, "DragonHead", Vector3.new(1.2, 1.6, 2.4) * s, apex * CFrame.new(0, 2.4 * s, 0), Enum.Material.Wood, Palette.TimberDark, true)
		end
		slab(ctx.Decor, "LonghouseDoor", Vector3.new(3.6 * s, 4.6 * s, 0.4), cf * CFrame.new(0, 2.8 * s, width / 2 + 0.15), Enum.Material.Wood, Palette.TimberDark)
		local lamp = blob(ctx.Decor, "DoorLamp", Vector3.new(0.9, 1.2, 0.9) * s, cf * CFrame.new(2.8 * s, 5.4 * s, width / 2 + 0.6), Enum.Material.Neon, Palette.Ember, false, 0.1)
		addLight(ctx, lamp.Position, Palette.Ember, 22 * s, 1.4)
		if o.Hall then
			local shields = math.floor(length / (5 * s))
			for i = 1, shields - 1 do
				local x = -length / 2 + length * i / shields
				if math.abs(x) > 3 * s then
					local color = if i % 2 == 0 then Color3.fromRGB(170, 44, 40) else Color3.fromRGB(226, 214, 186)
					dress(ctx.Decor, { Name = "HallShield", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 2.6 * s, 2.6 * s), CFrame = cf * CFrame.new(x, 3.6 * s, width / 2 + 0.25) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Wood, Color = color })
					ball(ctx.Decor, "ShieldBoss", 0.7 * s, cf * CFrame.new(x, 3.6 * s, width / 2 + 0.5), Enum.Material.Metal, Palette.Bronze)
				end
			end
		end
	end
	solid(ctx, cf, 0, 0, length + 1 * s, width + 1 * s, wallH + 0.5)
end

-- A bonfire in a stone ring. Options: Cold (charred logs only).
function Procedural.Bonfire(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local s = scale
	for i = 0, 8 do
		local a = i * math.pi * 2 / 9
		slab(ctx.Decor, "FireStone", Vector3.new(1.4, 0.9, 1.1) * s, cf * CFrame.new(math.cos(a) * 3.2 * s, 0.45 * s, math.sin(a) * 3.2 * s) * CFrame.Angles(0, -a + r:NextNumber(-0.3, 0.3), 0), Enum.Material.Slate, Color3.fromRGB(96, 100, 110), true)
	end
	for i = 0, 2 do
		rod(ctx.Decor, "FireLog", cf * CFrame.new(0, 0.6 * s, 0) * CFrame.Angles(0, i * math.pi / 3, math.rad(18)), 4.4 * s, 0.7 * s, Enum.Material.Wood, if o.Cold then Color3.fromRGB(40, 36, 34) else Palette.TimberDark, true)
	end
	if not o.Cold then
		local flame = blob(ctx.Decor, "Bonfire", Vector3.new(2.2, 3.4, 2.2) * s, cf * CFrame.new(0, 2 * s, 0), Enum.Material.Neon, Color3.fromRGB(255, 120, 40), false, 0.2)
		blob(ctx.Decor, "BonfireHeart", Vector3.new(1.2, 1.8, 1.2) * s, cf * CFrame.new(0, 1.6 * s, 0), Enum.Material.Neon, Color3.fromRGB(255, 214, 130))
		fireOn(flame, 7 * s, Palette.Ember, Palette.SunGlow)
		addFlameParticles(flame, Palette.Ember, Color3.fromRGB(255, 90, 30), 3.4 * s)
		motes(flame, Palette.Ember, 10, 0.35 * s, 6)
		addLight(ctx, (cf * CFrame.new(0, 4 * s, 0)).Position, Palette.Ember, 36 * s, 2.2)
	end
	solid(ctx, cf, 0, 0, 5 * s, 5 * s, 2 * s)
end

-- A runestone: a tall slate slab, its carving lit with cold rune-light, snow on its shoulder.
function Procedural.Runestone(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local h = r:NextNumber(7.5, 10) * s
	local stone = cf * CFrame.Angles(math.rad(r:NextNumber(-4, 4)), 0, math.rad(r:NextNumber(-4, 4)))
	slab(ctx.Tall, "Runestone", Vector3.new(3.2 * s, h, 1.3 * s), stone * CFrame.new(0, h / 2, 0), Enum.Material.Slate, Color3.fromRGB(110, 116, 128), true)
	slab(ctx.Decor, "RuneBand", Vector3.new(0.35 * s, h * 0.7, 0.1), stone * CFrame.new(-0.9 * s, h * 0.5, 0.66 * s), Enum.Material.Neon, Palette.RuneGlow)
	for k = 0, 3 do
		slab(ctx.Decor, "Rune", Vector3.new(1.2 * s, 0.28 * s, 0.1), stone * CFrame.new(0.4 * s, h * (0.3 + k * 0.15), 0.66 * s) * CFrame.Angles(0, 0, math.rad(if k % 2 == 0 then 35 else -35)), Enum.Material.Neon, Palette.RuneGlow)
	end
	blob(ctx.Decor, "RuneSnow", Vector3.new(3, 0.8, 1.6) * s, stone * CFrame.new(0, h + 0.1, 0), Enum.Material.Snow, Palette.Snow)
	solid(ctx, cf, 0, 0, 3.2 * s, 1.6 * s, h)
end

-- A floe of sea ice adrift on the fjord (decor; the water's collision holds).
function Procedural.IceFloe(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	-- polish step 4: a broken floe, not a square tile: three to five slabs turned against each other round a centre
	-- (the overlaps give a ragged outline), each tilted a little, snow on the biggest
	local tilt = CFrame.Angles(math.rad(r:NextNumber(-3, 3)), 0, math.rad(r:NextNumber(-4, 4)))
	local count = r:NextInteger(3, 5)
	for i = 1, count do
		local a = r:NextNumber(0, math.pi * 2)
		local d = if i == 1 then 0 else r:NextNumber(2.5, 4.5)
		local size = Vector3.new(r:NextNumber(4, 8), r:NextNumber(0.9, 1.3), r:NextNumber(3.5, 6.5)) * (if i == 1 then 1.3 else 1)
		local piece = cf * tilt * CFrame.new(math.cos(a) * d * scale, r:NextNumber(-0.15, 0.1) * scale, math.sin(a) * d * scale) * CFrame.Angles(0, r:NextNumber(0, math.pi), 0)
		slab(ctx.Decor, "IceFloe", size * scale, piece, Enum.Material.Glass, Palette.IceBlue:Lerp(Palette.Snow, r:NextNumber(0, 0.25)), false, 0.2)
		if i == 1 then
			blob(ctx.Decor, "FloeSnow", Vector3.new(size.X * 0.75, 0.35, size.Z * 0.6) * scale, piece * CFrame.new(r:NextNumber(-0.6, 0.6) * scale, size.Y * 0.5 * scale + 0.1, 0) * CFrame.Angles(0, r:NextNumber(-0.5, 0.5), 0), Enum.Material.Snow, Palette.Snow)
		end
	end
end

-- A frozen waterfall against a cliff: stacked ice in a long fall, pale streaks of light, a frozen pool at its foot.
-- Options: Height (48), Width (24).
function Procedural.FrozenFall(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local s = scale
	local height = (tonumber(o.Height) or 48) * s
	local width = (tonumber(o.Width) or 24) * s
	local tiers = 7
	for k = 0, tiers - 1 do
		local w = width * r:NextNumber(0.75, 1.05) * (1 - k * 0.04)
		blob(ctx.Tall, "IceFall", Vector3.new(w, height / tiers * 1.5, 7 * s), cf * CFrame.new(r:NextNumber(-1.5, 1.5) * s, height * (k + 0.5) / tiers, r:NextNumber(-1, 1) * s - k * 0.4 * s), Enum.Material.Glass, Palette.IceBlue, true, 0.12)
	end
	for _ = 1, 5 do
		slab(ctx.Tall, "IceStreak", Vector3.new(r:NextNumber(0.5, 1.2) * s, height * r:NextNumber(0.5, 0.9), 0.3), cf * CFrame.new(r:NextNumber(-0.35, 0.35) * width, height * 0.5, 3.6 * s), Enum.Material.Neon, Color3.fromRGB(220, 244, 255), false, 0.45)
	end
	dress(ctx.Decor, { Name = "FrozenPool", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, width * 1.5, width * 1.5), CFrame = cf * CFrame.new(0, 0.2, width * 0.4) * UPRIGHT, Material = Enum.Material.Glass, Color = Palette.IceBlue, Transparency = 0.15 })
	addLight(ctx, (cf * CFrame.new(0, height * 0.3, 8 * s)).Position, Palette.RuneGlow, 30 * s, 0.8)
	solid(ctx, cf, 0, 0, width, 8 * s, height)
end

-- The aurora: a few broad, curving ribbons of green, cyan and violet light high over the peaks (Beams; their own
-- light, so they burn brightest when the night sky is dark). Place with a big y offset. Options: Length, Seed.
function Procedural.Aurora(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local length = (tonumber(o.Length) or 300) * scale
	local r = Random.new(tonumber(o.Seed) or 1)
	local anchor = decor({ Name = "Aurora", Size = Vector3.one * 0.2, CFrame = cf, Transparency = 1 }, ctx.Decor)
	for i = 1, 3 do
		local a0 = Instance.new("Attachment")
		a0.Position = Vector3.new(-length / 2, r:NextNumber(-20, 20), i * 30)
		a0.Parent = anchor
		local a1 = Instance.new("Attachment")
		a1.Position = Vector3.new(length / 2, r:NextNumber(-20, 20), i * 30 + r:NextNumber(-40, 40))
		a1.Parent = anchor
		local beam = Instance.new("Beam")
		beam.Attachment0 = a0
		beam.Attachment1 = a1
		beam.Width0 = r:NextNumber(50, 80) * scale
		beam.Width1 = r:NextNumber(40, 70) * scale
		beam.CurveSize0 = r:NextNumber(-90, 90)
		beam.CurveSize1 = r:NextNumber(-90, 90)
		beam.Segments = 24
		beam.FaceCamera = true
		beam.LightEmission = 1
		beam.LightInfluence = 0
		beam.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(90, 255, 170)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(100, 220, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(180, 120, 255)),
		})
		beam.Transparency = seq({ { 0, 1 }, { 0.15, 0.62 }, { 0.5, 0.7 }, { 0.85, 0.66 }, { 1, 1 } })
		beam.Parent = anchor
	end
end

-- Shards of glacier ice torn up through the snow.
function Procedural.IceSpire(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local tallest = 0
	for i = 1, r:NextInteger(3, 5) do
		local h = r:NextNumber(8, 18) * s * (if i == 1 then 1.3 else 1)
		tallest = math.max(tallest, h)
		local shard = cf * CFrame.new(r:NextNumber(-2.4, 2.4) * s, 0, r:NextNumber(-2.4, 2.4) * s) * CFrame.Angles(math.rad(r:NextNumber(-18, 18)), r:NextNumber(0, math.pi), math.rad(r:NextNumber(-18, 18)))
		slab(ctx.Tall, "IceShard", Vector3.new(r:NextNumber(2, 3.4) * s, h, r:NextNumber(2, 3.4) * s), shard * CFrame.new(0, h / 2 - 1, 0) * CFrame.Angles(0, math.rad(45), 0), Enum.Material.Glass, Palette.IceBlue, true, 0.18)
		slab(ctx.Decor, "IceCore", Vector3.new(0.6 * s, h * 0.7, 0.6 * s), shard * CFrame.new(0, h * 0.4, 0), Enum.Material.Neon, Color3.fromRGB(200, 240, 255), false, 0.5)
	end
	solid(ctx, cf, 0, 0, 5 * s, 5 * s, tallest)
end

-- A dragon-prowed longship along local Z (prow at -Z), rolled by Tilt degrees and crusted with ice. Options: Tilt,
-- Broken (the mast snapped, the sail in rags). Sink it with the prop's y offset.
function Procedural.Longship(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local ship = cf * CFrame.Angles(0, 0, math.rad(tonumber(o.Tilt) or 0))
	local planks = Enum.Material.WoodPlanks
	slab(ctx.Tall, "HullKeel", Vector3.new(5, 2.2, 30) * s, ship * CFrame.new(0, 1.1 * s, 0), planks, Palette.TimberDark, true)
	for _, side in { -1, 1 } do
		slab(ctx.Tall, "HullSide", Vector3.new(0.7, 3.4, 30) * s, ship * CFrame.new(side * 3 * s, 2.7 * s, 0) * CFrame.Angles(0, 0, math.rad(side * -14)), planks, Palette.Timber, true)
		for k = 0, 5 do
			local z = (-12 + k * 4.8) * s
			local color = if k % 2 == 0 then Color3.fromRGB(170, 44, 40) else Color3.fromRGB(226, 204, 120)
			dress(ctx.Decor, { Name = "ShipShield", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 2.4 * s, 2.4 * s), CFrame = ship * CFrame.new(side * 3.6 * s, 3.4 * s, z), Material = Enum.Material.Wood, Color = color })
		end
	end
	wedgePart(ctx.Tall, "HullBow", Vector3.new(6.4, 4.4, 7) * s, ship * CFrame.new(0, 2.2 * s, -18.5 * s), planks, Palette.Timber, true)
	wedgePart(ctx.Tall, "HullStern", Vector3.new(6.4, 4.4, 7) * s, ship * CFrame.new(0, 2.2 * s, 18.5 * s) * CFrame.Angles(0, math.pi, 0), planks, Palette.Timber, true)
	column(ctx.Tall, "ProwNeck", ship * CFrame.new(0, 6.6 * s, -21 * s), 6 * s, 1 * s, Enum.Material.Wood, Palette.TimberDark, true)
	blob(ctx.Tall, "DragonHead", Vector3.new(1.6, 2.2, 3.2) * s, ship * CFrame.new(0, 10 * s, -21.8 * s), Enum.Material.Wood, Palette.TimberDark, true)
	for _, x in { -0.5, 0.5 } do
		ball(ctx.Decor, "DragonEye", 0.4 * s, ship * CFrame.new(x * s, 10.4 * s, -22.8 * s), Enum.Material.Neon, Palette.RuneGlow)
	end
	column(ctx.Tall, "SternPost", ship * CFrame.new(0, 6.2 * s, 21 * s), 5 * s, 0.9 * s, Enum.Material.Wood, Palette.TimberDark, true)
	local mast = if o.Broken then 8 else 20
	column(ctx.Tall, "Mast", ship * CFrame.new(0, (2 + mast / 2) * s, -2 * s), mast * s, 0.9 * s, Enum.Material.Wood, Palette.Timber, true)
	if o.Broken then
		rod(ctx.Decor, "FallenMast", ship * CFrame.new(4 * s, 2.8 * s, 6 * s) * CFrame.Angles(0, math.rad(70), math.rad(8)), 14 * s, 0.8 * s, Enum.Material.Wood, Palette.Timber, true)
		slab(ctx.Decor, "SailRag", Vector3.new(7, 5, 0.2) * s, ship * CFrame.new(5 * s, 3 * s, 8 * s) * CFrame.Angles(math.rad(70), math.rad(20), 0), Enum.Material.Fabric, Color3.fromRGB(176, 60, 52))
	else
		slab(ctx.Tall, "Sail", Vector3.new(12, 9, 0.3) * s, ship * CFrame.new(0, 15 * s, -2 * s), Enum.Material.Fabric, Color3.fromRGB(176, 60, 52), true)
	end
	blob(ctx.Decor, "HullIce", Vector3.new(13, 3.4, 40) * s, ship * CFrame.new(0, 0.4 * s, 0), Enum.Material.Glass, Palette.IceBlue, false, 0.3)
	-- polish step 4: the deck's snow lies in thin drifts inside the hull (one oval blob poked through the planks)
	for k, z in { -9, -1, 7.5 } do
		slab(ctx.Decor, "DeckSnow", Vector3.new(4.4, 0.35, 5.5 + k) * s, ship * CFrame.new(0, 2.35 * s, z * s) * CFrame.Angles(0, math.rad(k * 3 - 6), 0), Enum.Material.Snow, Palette.Snow)
		wedgePart(ctx.Decor, "DeckDrift", Vector3.new(4, 0.9, 1.6) * s, ship * CFrame.new(0, 2.9 * s, (z - 3.2) * s), Enum.Material.Snow, Palette.Snow)
	end
	solid(ctx, cf, 0, 0, 8 * s, 40 * s, 7 * s)
end

-- Hrimthurs's throne: an ice dais, a seat and a towering spiked back of glacier ice carved with runes.
function Procedural.JotunThrone(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local ice, glass = Palette.IceBlue, Enum.Material.Glass
	slab(ctx.Decor, "ThroneDais", Vector3.new(26, 2, 16) * s, cf * CFrame.new(0, 1 * s, 0), Enum.Material.Slate, Color3.fromRGB(96, 104, 118), true)
	slab(ctx.Decor, "ThroneStep", Vector3.new(20, 2, 11) * s, cf * CFrame.new(0, 3 * s, -1 * s), glass, ice, true, 0.1)
	slab(ctx.Tall, "ThroneSeat", Vector3.new(13, 4, 8) * s, cf * CFrame.new(0, 6 * s, -1.5 * s), glass, ice, true, 0.1)
	slab(ctx.Tall, "ThroneBack", Vector3.new(15, 24, 4) * s, cf * CFrame.new(0, 16 * s, -5.5 * s), glass, ice, true, 0.1)
	for _, x in { -1, 1 } do
		slab(ctx.Tall, "ThroneArm", Vector3.new(3, 6, 9) * s, cf * CFrame.new(x * 7.6 * s, 7 * s, -1.5 * s), glass, ice, true, 0.1)
	end
	for i = -2, 2 do
		local h = (9 - math.abs(i) * 2) * s
		slab(ctx.Tall, "ThroneSpike", Vector3.new(2.4, h, 2.4) * s * Vector3.new(1, 1 / s, 1), cf * CFrame.new(i * 3.2 * s, 28 * s + h / 2 - 1, -5.5 * s) * CFrame.Angles(0, math.rad(45), math.rad(i * 8)), glass, ice, true, 0.12)
	end
	for k = 0, 4 do
		slab(ctx.Decor, "ThroneRune", Vector3.new(1.6, 0.4, 0.1) * s, cf * CFrame.new(0, (12 + k * 3) * s, -3.45 * s) * CFrame.Angles(0, 0, math.rad(if k % 2 == 0 then 30 else -30)), Enum.Material.Neon, Palette.RuneGlow)
	end
	addLight(ctx, (cf * CFrame.new(0, 14 * s, 4 * s)).Position, Palette.RuneGlow, 40 * s, 1.5)
	solid(ctx, cf, 0, -1 * s, 26 * s, 16 * s, 28 * s)
end

-- The Waygate worlds (wave 5): the Labyrinth, Gehenna and Pandemonium --------------------------------------------

local MINOAN_PLASTER = Color3.fromRGB(214, 194, 156)
local MINOAN_SHADE = Color3.fromRGB(160, 140, 108)
local MINOAN_RED = Color3.fromRGB(164, 52, 38)
local MINOAN_BLACK = Color3.fromRGB(40, 32, 30)
local MINOAN_BLUE = Color3.fromRGB(46, 104, 150)
local SEA_GLOW = Color3.fromRGB(90, 230, 220)
local OBSIDIAN = Color3.fromRGB(34, 28, 34)
local OBSIDIAN_EDGE = Color3.fromRGB(70, 56, 66)
local BRASS = Color3.fromRGB(176, 122, 54)
local BRASS_DARK = Color3.fromRGB(110, 70, 36)
local HELL_STONE = Color3.fromRGB(64, 54, 66)
local HELL_STONE_DARK = Color3.fromRGB(40, 34, 44)
local SOUL_VIOLET = Color3.fromRGB(190, 120, 255)
local SOUL_PALE = Color3.fromRGB(200, 236, 255)
local HOLY_GLOW = Color3.fromRGB(255, 230, 170)

-- A run of Minoan palace wall along local X: ochre plaster over a limestone socle, a red frieze band and a dark
-- coping. Options: Length (studs), Low (a 4.5-stud parapet), Broken (crumbled to a ragged stump). The zone's wall()
-- helper lays the collision for the whole run.
function Procedural.MinoanWall(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local length = (tonumber(o.Length) or 9) * scale + 0.3
	local h = (if o.Low then 4.5 else 7) * scale
	if o.Broken then
		h *= r:NextNumber(0.35, 0.8)
	end
	local parent = if h > 5 then ctx.Tall else ctx.Decor
	slab(ctx.Decor, "WallSocle", Vector3.new(length, 1.2, 3.4), cf * CFrame.new(0, 0.6, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
	slab(parent, "WallBody", Vector3.new(length, h - 1.2, 3), cf * CFrame.new(0, 1.2 + (h - 1.2) / 2, 0), Enum.Material.Plaster, MINOAN_PLASTER, true)
	if o.Broken then
		for _ = 1, 2 do
			slab(ctx.Decor, "WallRubble", Vector3.new(r:NextNumber(1.4, 2.6), r:NextNumber(0.8, 1.4), r:NextNumber(1.2, 2)), cf * CFrame.new(r:NextNumber(-length / 2, length / 2), 0.5, r:NextNumber(1.8, 3)) * CFrame.Angles(r:NextNumber(-0.4, 0.4), r:NextNumber(0, 3), r:NextNumber(-0.4, 0.4)), Enum.Material.Limestone, MINOAN_SHADE)
		end
		return
	end
	slab(parent, "WallFrieze", Vector3.new(length, 0.8, 3.1), cf * CFrame.new(0, h - 1.4, 0), Enum.Material.SmoothPlastic, MINOAN_RED)
	slab(parent, "WallCoping", Vector3.new(length, 0.5, 3.4), cf * CFrame.new(0, h + 0.25, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
end

-- A Minoan column: a red shaft that widens towards its black cushion capital, on a limestone disc. Options: Height
-- (12), Broken (snapped at a third to two thirds).
function Procedural.MinoanColumn(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local s = scale
	local height = (tonumber(o.Height) or 12) * s
	if o.Broken then
		height *= r:NextNumber(0.3, 0.65)
	end
	local parent = if height > 8 then ctx.Tall else ctx.Decor
	column(ctx.Decor, "ColumnDisc", cf * CFrame.new(0, 0.4 * s, 0), 0.8 * s, 4 * s, Enum.Material.Limestone, MINOAN_SHADE, true)
	column(parent, "ColumnShaftLow", cf * CFrame.new(0, 0.8 * s + height * 0.25, 0), height * 0.5, 2.3 * s, Enum.Material.SmoothPlastic, MINOAN_RED, true)
	column(parent, "ColumnShaftHigh", cf * CFrame.new(0, 0.8 * s + height * 0.75, 0), height * 0.5, 2.8 * s, Enum.Material.SmoothPlastic, MINOAN_RED, true)
	if o.Broken then
		slab(ctx.Decor, "ColumnBreak", Vector3.new(2.6, 1, 2.4) * s, cf * CFrame.new(0, 0.8 * s + height + 0.2 * s, 0) * CFrame.Angles(math.rad(r:NextNumber(-25, 25)), 0, math.rad(r:NextNumber(-25, 25))), Enum.Material.SmoothPlastic, MINOAN_RED)
	else
		blob(parent, "ColumnCushion", Vector3.new(4.2, 1.8, 4.2) * s, cf * CFrame.new(0, 0.8 * s + height + 0.6 * s, 0), Enum.Material.SmoothPlastic, MINOAN_BLACK, true)
		slab(parent, "ColumnAbacus", Vector3.new(4.4, 0.9, 4.4) * s, cf * CFrame.new(0, 0.8 * s + height + 1.7 * s, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
	end
	solid(ctx, cf, 0, 0, 3.2 * s, 3.2 * s, height + 2 * s)
end

-- Horns of consecration on a stepped altar: two great bull-horns of gilded stone rising from one base, an offering
-- fire of sea-light between them.
function Procedural.HornsAltar(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	slab(ctx.Decor, "AltarStep", Vector3.new(14, 1, 8) * s, cf * CFrame.new(0, 0.5 * s, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
	slab(ctx.Decor, "AltarBlock", Vector3.new(11, 3, 5.5) * s, cf * CFrame.new(0, 2.5 * s, 0), Enum.Material.Plaster, MINOAN_PLASTER, true)
	slab(ctx.Decor, "AltarBand", Vector3.new(11.1, 0.6, 5.6) * s, cf * CFrame.new(0, 3.3 * s, 0), Enum.Material.SmoothPlastic, MINOAN_RED)
	slab(ctx.Tall, "HornsBase", Vector3.new(10, 1.6, 3) * s, cf * CFrame.new(0, 4.8 * s, 0), Enum.Material.Foil, Palette.GoldDeep, true)
	for _, side in { -1, 1 } do
		-- each horn: three segments curving up and outward
		local at = cf * CFrame.new(side * 4 * s, 5.6 * s, 0)
		for k = 0, 2 do
			local tilt = math.rad(side * -(8 + k * 14))
			local seg = at * CFrame.Angles(0, 0, tilt) * CFrame.new(0, (k * 2.4 + 1.2) * s, 0)
			at = at * CFrame.Angles(0, 0, tilt) * CFrame.new(0, 2.4 * s, 0) * CFrame.Angles(0, 0, -tilt)
			slab(ctx.Tall, "Horn", Vector3.new((1.8 - k * 0.4) * s, 2.6 * s, (2 - k * 0.4) * s), seg * CFrame.new(0, -k * 2.4 * s, 0), Enum.Material.Foil, if k == 2 then Palette.GoldLeaf else Palette.GoldDeep, true)
		end
	end
	local flame = blob(ctx.Decor, "AltarFlame", Vector3.new(1.6, 2.4, 1.6) * s, cf * CFrame.new(0, 6.6 * s, 0), Enum.Material.Neon, SEA_GLOW, false, 0.2)
	fireOn(flame, 3 * s, SEA_GLOW, Color3.fromRGB(40, 120, 160))
	motes(flame, SEA_GLOW, 8, 0.4 * s, 3)
	addLight(ctx, (cf * CFrame.new(0, 7 * s, 2 * s)).Position, SEA_GLOW, 28 * s, 1.6)
	solid(ctx, cf, 0, 0, 14 * s, 8 * s, 10 * s)
end

-- A flat-roofed Minoan house: plastered walls on a limestone socle, a red band under a parapet, dark windows on the
-- street side (+Z), a doorway of red jambs; Hall raises it a storey and adds a light-well colonnade. Options: Length
-- (36), Width (18), Hall.
function Procedural.MinoanHouse(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local length, width = (tonumber(o.Length) or 36) * s, (tonumber(o.Width) or 18) * s
	local h = (if o.Hall then 14 else 10) * s
	slab(ctx.Decor, "HouseSocle", Vector3.new(length + 1, 1.4, width + 1), cf * CFrame.new(0, 0.7, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
	slab(ctx.Tall, "HouseBody", Vector3.new(length, h, width), cf * CFrame.new(0, h / 2 + 0.6, 0), Enum.Material.Plaster, MINOAN_PLASTER, true)
	slab(ctx.Tall, "HouseBand", Vector3.new(length + 0.2, 1, width + 0.2), cf * CFrame.new(0, h - 0.6, 0), Enum.Material.SmoothPlastic, MINOAN_RED)
	slab(ctx.Tall, "HouseBeam", Vector3.new(length + 0.3, 0.5, width + 0.3), cf * CFrame.new(0, h * 0.52, 0), Enum.Material.Wood, Palette.Bark)
	slab(ctx.Tall, "HouseParapet", Vector3.new(length + 0.6, 1, width + 0.6), cf * CFrame.new(0, h + 1.1, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
	slab(ctx.Tall, "HouseRoof", Vector3.new(length - 1, 0.4, width - 1), cf * CFrame.new(0, h + 1.2, 0), Enum.Material.Ground, Color3.fromRGB(130, 108, 84))
	local windows = math.max(math.floor(length / (8 * s)), 2)
	for i = 1, windows do
		local x = -length / 2 + (i - 0.5) * length / windows
		if math.abs(x) > 3.5 * s then
			slab(ctx.Tall, "HouseWindow", Vector3.new(2.4 * s, 3 * s, 0.2), cf * CFrame.new(x, h * 0.72, width / 2 + 0.05), Enum.Material.SmoothPlastic, Palette.Shadow)
			slab(ctx.Decor, "HouseWindowLow", Vector3.new(2 * s, 2.2 * s, 0.2), cf * CFrame.new(x, h * 0.3, width / 2 + 0.05), Enum.Material.SmoothPlastic, MINOAN_BLUE)
		end
	end
	slab(ctx.Decor, "HouseDoor", Vector3.new(4.4 * s, 6.5 * s, 0.25), cf * CFrame.new(0, 3.9 * s, width / 2 + 0.06), Enum.Material.SmoothPlastic, Palette.Shadow)
	for _, x in { -2.6, 2.6 } do
		slab(ctx.Decor, "HouseJamb", Vector3.new(0.8, 7, 0.6) * s, cf * CFrame.new(x * s, 4.1 * s, width / 2 + 0.2), Enum.Material.SmoothPlastic, MINOAN_RED)
	end
	if o.Hall then
		for i = -2, 2 do
			Procedural.MinoanColumn(ctx, cf * CFrame.new(i * length / 5.5, 0, width / 2 + 4 * s), 0.7 * s, { Height = 9 })
		end
		slab(ctx.Tall, "HallPortico", Vector3.new(length * 0.85, 0.8, 6 * s), cf * CFrame.new(0, 9.6 * s, width / 2 + 3.6 * s), Enum.Material.Limestone, MINOAN_SHADE, true)
	end
	addLight(ctx, (cf * CFrame.new(0, 4 * s, width / 2 + 3 * s)).Position, Palette.LanternGlow, 20 * s, 1)
	solid(ctx, cf, 0, 0, length + 1, width + 1, h)
end

-- A labrys: the double axe of the palace on a bronze pole in a stone socket.
function Procedural.Labrys(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	slab(ctx.Decor, "LabrysSocket", Vector3.new(2.4, 1.6, 2.4) * s, cf * CFrame.new(0, 0.8 * s, 0), Enum.Material.Limestone, MINOAN_SHADE, true)
	column(ctx.Tall, "LabrysPole", cf * CFrame.new(0, 6 * s, 0), 10 * s, 0.5 * s, Enum.Material.Metal, Palette.Bronze, true)
	for _, side in { -1, 1 } do
		blob(ctx.Tall, "LabrysBlade", Vector3.new(3, 4.4, 0.35) * s, cf * CFrame.new(side * 1.7 * s, 10.4 * s, 0), Enum.Material.Foil, Palette.GoldLeaf, true)
		slab(ctx.Decor, "LabrysEdge", Vector3.new(0.3, 3.8, 0.4) * s, cf * CFrame.new(side * 3.05 * s, 10.4 * s, 0), Enum.Material.Neon, SEA_GLOW)
	end
	slab(ctx.Decor, "LabrysCollar", Vector3.new(1, 1.6, 0.7) * s, cf * CFrame.new(0, 10.4 * s, 0), Enum.Material.Metal, Palette.Bronze)
	solid(ctx, cf, 0, 0, 2.4 * s, 2.4 * s, 11 * s)
end

-- Clutter: a clump of marsh reeds and cattails (no collision; the blades sway like grass).
function Procedural.Reeds(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local green, dry = Color3.fromRGB(96, 124, 70), Color3.fromRGB(150, 138, 84)
	for i = 1, r:NextInteger(6, 10) do
		local length = r:NextNumber(3, 6) * scale
		local blade = CFrame.new(cf.Position + Vector3.new(r:NextNumber(-1.6, 1.6) * scale, length / 2, r:NextNumber(-1.6, 1.6) * scale)) * CFrame.Angles(math.rad(r:NextNumber(-10, 10)), r:NextNumber(0, math.pi * 2), math.rad(r:NextNumber(-10, 10)))
		clutterPart(ctx, { Name = "Blade", Size = Vector3.new(0.3 * scale, length, 0.1), CFrame = blade, Material = Enum.Material.Grass, Color = if i % 3 == 0 then dry else green })
		if i % 3 == 1 then
			clutterPart(ctx, { Name = "Cattail", Size = Vector3.new(0.45, 1.2, 0.45) * scale, CFrame = blade * CFrame.new(0, length / 2 + 0.3 * scale, 0), Material = Enum.Material.Fabric, Color = Color3.fromRGB(96, 62, 40) })
		end
	end
end

-- A hero turned to stone by a gorgon's glance: grey limestone, caught mid-motion. Options: Pose 0 (shield raised),
-- 1 (fleeing, leaning), 2 (kneeling).
function Procedural.PetrifiedStatue(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local pose = tonumber(opt(options).Pose) or 0
	local s = scale
	local stone, shade = Color3.fromRGB(150, 146, 138), Color3.fromRGB(112, 108, 104)
	local mat = Enum.Material.Limestone
	local body = cf
	local hip = 3.4 * s
	if pose == 2 then
		hip = 2 * s
		slab(ctx.Decor, "StatueKnee", Vector3.new(1.2, 1, 3) * s, cf * CFrame.new(-0.7 * s, 0.5 * s, 0.4 * s), mat, shade, true)
		slab(ctx.Decor, "StatueShin", Vector3.new(1.2, 2.2, 1.2) * s, cf * CFrame.new(0.7 * s, 1.1 * s, 0.8 * s), mat, shade, true)
	else
		for _, x in { -0.65, 0.65 } do
			local stride = if pose == 1 then x * 0.5 else 0
			slab(ctx.Decor, "StatueLeg", Vector3.new(1.1, 3.4, 1.2) * s, cf * CFrame.new(x * s, 1.7 * s, 0) * CFrame.Angles(stride, 0, 0), mat, shade, true)
		end
	end
	if pose == 1 then
		body = cf * CFrame.new(0, hip, 0) * CFrame.Angles(math.rad(-22), 0, 0) * CFrame.new(0, -hip, 0)
	end
	slab(ctx.Decor, "StatueTorso", Vector3.new(2.6, 3.2, 1.5) * s, body * CFrame.new(0, hip + 1.6 * s, 0), mat, stone, true)
	ball(ctx.Decor, "StatueHead", 1.5 * s, body * CFrame.new(0, hip + 4 * s, 0), mat, stone)
	local raise = if pose == 0 then math.rad(-120) elseif pose == 1 then math.rad(-60) else math.rad(-160)
	slab(ctx.Decor, "StatueArm", Vector3.new(0.8, 2.8, 0.8) * s, body * CFrame.new(-1.7 * s, hip + 2.6 * s, 0) * CFrame.Angles(raise, 0, 0) * CFrame.new(0, -1.2 * s, 0), mat, stone)
	slab(ctx.Decor, "StatueArm", Vector3.new(0.8, 2.8, 0.8) * s, body * CFrame.new(1.7 * s, hip + 1.6 * s, 0), mat, stone)
	if pose == 0 then
		dress(ctx.Decor, { Name = "StatueShield", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 3.4, 3.4) * s, CFrame = body * CFrame.new(-1.8 * s, hip + 4 * s, -1.4 * s) * CFrame.Angles(0, math.rad(90), 0), Material = mat, Color = shade })
	end
	solid(ctx, cf, 0, 0, 3 * s, 3 * s, hip + 5 * s)
end

-- A sea cave in the northern cliff: a rough arch of rock over a dark mouth, the sea glinting inside.
function Procedural.SeaCave(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local rock, dark = Color3.fromRGB(110, 104, 96), Color3.fromRGB(70, 66, 62)
	for _, side in { -1, 1 } do
		blob(ctx.Tall, "CaveFlank", Vector3.new(10, 20, 12) * s, cf * CFrame.new(side * 10 * s, 9 * s, 0), Enum.Material.Rock, rock, true)
	end
	blob(ctx.Tall, "CaveLintel", Vector3.new(30, 9, 12) * s, cf * CFrame.new(0, 19 * s, 0), Enum.Material.Rock, dark, true)
	slab(ctx.Decor, "CaveMouth", Vector3.new(12, 16, 1) * s, cf * CFrame.new(0, 7 * s, -2 * s), Enum.Material.SmoothPlastic, Palette.Shadow)
	local glint = slab(ctx.Decor, "CaveSea", Vector3.new(11, 0.3, 6) * s, cf * CFrame.new(0, 0.2, 1 * s), Enum.Material.Neon, SEA_GLOW, false, 0.55)
	motes(glint, SEA_GLOW, 4, 0.5 * s, 1)
	addLight(ctx, (cf * CFrame.new(0, 3 * s, 3 * s)).Position, SEA_GLOW, 24 * s, 1.2)
	solid(ctx, cf, 0, 0, 30 * s, 12 * s, 20 * s)
end

-- Molten lava over a sunk CrackedLava fill: a glowing sheet with darker crust plates and rising embers. Options:
-- Length, Width (a strip along local Z), or Shape = "Disc" with Radius; Light = false skips the glow light.
-- A raft of cooling crust on lava (polish step 4: the round black blobs read as holes in the glow): two or three
-- thin angular plates turned against each other, warm grey-brown with a dull ember rim under them.
local function lavaCrust(ctx: Ctx, r: Random, cf: CFrame, size: number)
	local turn = r:NextNumber(0, math.pi)
	for i = 1, r:NextInteger(2, 3) do
		local plate = cf * CFrame.Angles(0, turn + i * r:NextNumber(0.5, 1.1), 0) * CFrame.new(r:NextNumber(-0.3, 0.3) * size, 0, r:NextNumber(-0.3, 0.3) * size)
		local sx, sz = size * r:NextNumber(0.45, 0.8), size * r:NextNumber(0.35, 0.6)
		slab(ctx.Decor, "LavaCrust", Vector3.new(sx, 0.35, sz), plate * CFrame.Angles(math.rad(r:NextNumber(-3, 3)), 0, math.rad(r:NextNumber(-3, 3))), Enum.Material.Basalt, Color3.fromRGB(70, 50, 44):Lerp(Color3.fromRGB(96, 60, 44), r:NextNumber()))
		slab(ctx.Decor, "LavaCrustRim", Vector3.new(sx + 0.5, 0.2, sz + 0.5), plate * CFrame.new(0, -0.12, 0), Enum.Material.Neon, Color3.fromRGB(150, 60, 26), false, 0.4)
	end
end

function Procedural.LavaFlow(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local sheet
	local reach
	if o.Shape == "Disc" then
		local radius = (tonumber(o.Radius) or 10) * scale
		reach = radius
		sheet = dress(ctx.Decor, { Name = "LavaSheet", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, radius * 2, radius * 2), CFrame = cf * UPRIGHT, Material = Enum.Material.Neon, Color = Palette.Lava, CanCollide = false, CanQuery = false })
		for _ = 1, math.clamp(math.floor(radius / 4), 1, 6) do
			local a, d = r:NextNumber(0, math.pi * 2), r:NextNumber(0, radius * 0.7)
			lavaCrust(ctx, r, cf * CFrame.new(math.cos(a) * d, 0.15, math.sin(a) * d), r:NextNumber(2, 5))
		end
	else
		local length, width = (tonumber(o.Length) or 30) * scale, (tonumber(o.Width) or 30) * scale
		reach = math.max(length, width) / 2
		sheet = slab(ctx.Decor, "LavaSheet", Vector3.new(width, 0.4, length), cf, Enum.Material.Neon, Palette.Lava)
		sheet.CanCollide = false
		sheet.CanQuery = false
		for _ = 1, math.clamp(math.floor(length / 10), 1, 8) do
			lavaCrust(ctx, r, cf * CFrame.new(r:NextNumber(-width / 3, width / 3), 0.15, r:NextNumber(-length / 2, length / 2)), r:NextNumber(3, 7))
		end
	end
	-- polish step 3: a deeper, part-see-through glow so the CrackedLava terrain under it reads (an opaque Neon sheet
	-- rendered as a flat yellow decal from the iso camera)
	sheet.Color = Color3.fromRGB(206, 78, 24)
	sheet.Transparency = 0.3
	local embers = motes(sheet, Palette.Ember, math.clamp(reach / 3, 2, 10), 0.5, 5)
	embers.Lifetime = NumberRange.new(1.5, 3)
	if o.Light ~= false then
		addLight(ctx, cf.Position + Vector3.new(0, 4, 0), Palette.Lava, math.clamp(reach * 1.4, 20, 50), 1.4)
	end
end

-- A lava fall pouring down a cliff face into a pool at its foot (visual only). Options: Height (50), Width (18).
function Procedural.LavaFall(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local h, w = (tonumber(o.Height) or 50) * scale, (tonumber(o.Width) or 18) * scale
	local fall = slab(ctx.Decor, "LavaFallSheet", Vector3.new(w, h, 1.5), cf * CFrame.new(0, h / 2, -4) * CFrame.Angles(math.rad(-12), 0, 0), Enum.Material.Neon, Palette.Lava, false, 0.05)
	slab(ctx.Decor, "LavaFallCore", Vector3.new(w * 0.4, h, 1.6), cf * CFrame.new(0, h / 2, -3.6) * CFrame.Angles(math.rad(-12), 0, 0), Enum.Material.Neon, Palette.SunGlow, false, 0.2)
	local pool = dress(ctx.Decor, { Name = "LavaFallPool", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, w * 1.3, w * 1.3), CFrame = cf * CFrame.new(0, 0.1, 2) * UPRIGHT, Material = Enum.Material.Neon, Color = Palette.Lava })
	motes(pool, Palette.Ember, 10, 0.7, 7)
	motes(fall, Palette.Ember, 6, 0.5, 2)
	addLight(ctx, (cf * CFrame.new(0, 8, 6)).Position, Palette.Lava, 50, 2)
end

-- A run of infernal bastion wall along local X: a brass-plated wall with riveted bands and spiked merlons, or (Style =
-- "Obsidian") black stone with a violet-lit seam. Options: Length, Low, Broken, Style. wall() lays the collision.
function Procedural.BrassWall(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local length = (tonumber(o.Length) or 9) * scale + 0.3
	local h = (if o.Low then 4.5 else 7) * scale
	if o.Broken then
		h *= r:NextNumber(0.35, 0.75)
	end
	local obsidian = o.Style == "Obsidian"
	local face = if obsidian then HELL_STONE else BRASS
	local band = if obsidian then HELL_STONE_DARK else BRASS_DARK
	local parent = if h > 5 then ctx.Tall else ctx.Decor
	slab(ctx.Decor, "WallFooting", Vector3.new(length, 1.4, 3.6), cf * CFrame.new(0, 0.7, 0), Enum.Material.Basalt, OBSIDIAN, true)
	slab(parent, "WallFace", Vector3.new(length, h - 1.4, 3), cf * CFrame.new(0, 1.4 + (h - 1.4) / 2, 0), if obsidian then Enum.Material.Slate else Enum.Material.Metal, face, true)
	if o.Broken then
		slab(ctx.Decor, "WallRubble", Vector3.new(r:NextNumber(2, 3), 1, 2), cf * CFrame.new(r:NextNumber(-length / 3, length / 3), 0.5, 2.6) * CFrame.Angles(0, r:NextNumber(0, 3), 0.3), Enum.Material.Basalt, OBSIDIAN)
		return
	end
	slab(parent, "WallBand", Vector3.new(length, 0.6, 3.15), cf * CFrame.new(0, h * 0.45, 0), Enum.Material.Metal, band)
	if obsidian then
		slab(parent, "WallSeam", Vector3.new(length, 0.25, 3.2), cf * CFrame.new(0, h - 1, 0), Enum.Material.Neon, SOUL_VIOLET)
	end
	slab(parent, "WallCoping", Vector3.new(length, 0.6, 3.5), cf * CFrame.new(0, h + 0.3, 0), Enum.Material.Basalt, OBSIDIAN, true)
	if not o.Low then
		wedgePart(parent, "WallSpike", Vector3.new(1, 1.8, 1.2), cf * CFrame.new(0, h + 1.5, 0) * CFrame.Angles(0, 0, 0), Enum.Material.Metal, band)
	end
end

-- A squat bastion tower of brass over obsidian with a glowing brazier crown; Keep makes it a taller keep with a
-- second stage, Broken leaves a burnt stump.
function Procedural.BrassTower(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local h = (if o.Keep then 22 elseif o.Broken then 6 else 12) * s
	column(ctx.Decor, "TowerFoot", cf * CFrame.new(0, 1 * s, 0), 2 * s, 10 * s, Enum.Material.Basalt, OBSIDIAN, true)
	column(ctx.Tall, "TowerDrum", cf * CFrame.new(0, h / 2 + 1 * s, 0), h, 8 * s, Enum.Material.Metal, BRASS, true)
	column(ctx.Tall, "TowerBand", cf * CFrame.new(0, h * 0.6, 0), 0.8 * s, 8.3 * s, Enum.Material.Metal, BRASS_DARK)
	if o.Broken then
		slab(ctx.Decor, "TowerRubble", Vector3.new(4, 1.4, 3) * s, cf * CFrame.new(3 * s, 0.7 * s, 5 * s) * CFrame.Angles(0, 0.6, 0.2), Enum.Material.Metal, BRASS_DARK)
		solid(ctx, cf, 0, 0, 8 * s, 8 * s, h)
		return
	end
	column(ctx.Tall, "TowerCrown", cf * CFrame.new(0, h + 1.6 * s, 0), 1.4 * s, 9.6 * s, Enum.Material.Basalt, OBSIDIAN, true)
	for k = 0, 5 do
		local a = math.rad(k * 60)
		wedgePart(ctx.Tall, "TowerSpike", Vector3.new(1.2, 2.4, 1.2) * s, cf * CFrame.new(math.cos(a) * 4.2 * s, h + 3.4 * s, math.sin(a) * 4.2 * s), Enum.Material.Metal, BRASS_DARK)
	end
	if o.Keep then
		column(ctx.Tall, "KeepStage", cf * CFrame.new(0, h + 6 * s, 0), 8 * s, 5 * s, Enum.Material.Metal, BRASS, true)
		wedgePart(ctx.Tall, "KeepRoof", Vector3.new(6, 6, 6) * s, cf * CFrame.new(0, h + 13 * s, 0), Enum.Material.Basalt, OBSIDIAN, true)
	end
	local flame = blob(ctx.Decor, "TowerFire", Vector3.new(2.4, 3, 2.4) * s, cf * CFrame.new(0, h + 3 * s + (if o.Keep then 0 else 0), 0), Enum.Material.Neon, Palette.Ember, false, 0.15)
	fireOn(flame, 5 * s, Palette.Lava, Palette.SunGlow)
	addLight(ctx, (cf * CFrame.new(0, h + 3 * s, 0)).Position, Palette.Lava, 36 * s, 1.6)
	for k = 0, 3 do
		slab(ctx.Decor, "TowerSlit", Vector3.new(0.6, 2.4, 0.3) * s, cf * CFrame.Angles(0, math.rad(k * 90 + 45), 0) * CFrame.new(0, h * 0.75, 4.1 * s), Enum.Material.Neon, Palette.Ember)
	end
	solid(ctx, cf, 0, 0, 8.4 * s, 8.4 * s, h)
end

-- A cluster of obsidian shards: black volcanic glass with glowing fissures at the root.
function Procedural.ObsidianSpire(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local tallest = 0
	for i = 1, r:NextInteger(2, 4) do
		local h = r:NextNumber(8, 20) * s * (if i == 1 then 1.4 else 1)
		tallest = math.max(tallest, h)
		local shard = cf * CFrame.new(r:NextNumber(-2.2, 2.2) * s, 0, r:NextNumber(-2.2, 2.2) * s) * CFrame.Angles(math.rad(r:NextNumber(-14, 14)), r:NextNumber(0, math.pi), math.rad(r:NextNumber(-14, 14)))
		slab(ctx.Tall, "ObsidianShard", Vector3.new(r:NextNumber(2.2, 3.6) * s, h, r:NextNumber(2.2, 3.6) * s), shard * CFrame.new(0, h / 2 - 1, 0) * CFrame.Angles(0, math.rad(45), 0), Enum.Material.Glass, OBSIDIAN, true, 0.05)
		wedgePart(ctx.Tall, "ObsidianTip", Vector3.new(2 * s, 3 * s, 2 * s), shard * CFrame.new(0, h - 0.5, 0), Enum.Material.Glass, OBSIDIAN_EDGE)
	end
	slab(ctx.Decor, "ObsidianFissure", Vector3.new(5, 0.3, 0.6) * s, cf * CFrame.new(0, 0.1, 0) * CFrame.Angles(0, r:NextNumber(0, 3), 0), Enum.Material.Neon, Palette.Lava)
	solid(ctx, cf, 0, 0, 5.5 * s, 5.5 * s, tallest)
end

-- A titan kneeling in chains: a huge bowed stone figure, its wrists chained to two iron stakes, embers in its cracks.
function Procedural.ChainedTitan(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local skin, shade = Color3.fromRGB(96, 80, 76), Color3.fromRGB(66, 54, 54)
	local mat = Enum.Material.Basalt
	slab(ctx.Tall, "TitanKnees", Vector3.new(14, 6, 8) * s, cf * CFrame.new(0, 3 * s, 2 * s), mat, shade, true)
	slab(ctx.Tall, "TitanTorso", Vector3.new(12, 13, 7) * s, cf * CFrame.new(0, 11 * s, -1 * s) * CFrame.Angles(math.rad(18), 0, 0), mat, skin, true)
	blob(ctx.Tall, "TitanHead", Vector3.new(5, 5.6, 5) * s, cf * CFrame.new(0, 18 * s, 2.6 * s), mat, skin, true)
	for _, eye in { -1, 1 } do
		ball(ctx.Decor, "TitanEye", 0.6 * s, cf * CFrame.new(eye * 1.1 * s, 18.4 * s, 5 * s), Enum.Material.Neon, Palette.Ember)
	end
	for _, side in { -1, 1 } do
		slab(ctx.Tall, "TitanArm", Vector3.new(3, 12, 3) * s, cf * CFrame.new(side * 9 * s, 10 * s, 1 * s) * CFrame.Angles(0, 0, math.rad(side * 38)), mat, skin, true)
		local wrist = cf * CFrame.new(side * 13 * s, 5.5 * s, 1 * s)
		slab(ctx.Decor, "TitanShackle", Vector3.new(3.6, 1.6, 3.6) * s, wrist, Enum.Material.Metal, Color3.fromRGB(54, 50, 52))
		local stake = cf * CFrame.new(side * 20 * s, 0, 4 * s)
		column(ctx.Decor, "TitanStake", stake * CFrame.new(0, 4 * s, 0), 8 * s, 1.6 * s, Enum.Material.Metal, Color3.fromRGB(54, 50, 52), true)
		local from, to = wrist.Position, (stake * CFrame.new(0, 6 * s, 0)).Position
		local len = (to - from).Magnitude
		rod(ctx.Decor, "TitanChain", CFrame.lookAt(from, to) * CFrame.new(0, 0, -len / 2) * CFrame.Angles(0, math.rad(90), 0), len, 0.7 * s, Enum.Material.Metal, Color3.fromRGB(70, 64, 66))
		solid(ctx, stake, 0, 0, 1.8 * s, 1.8 * s, 8 * s)
	end
	local crack = slab(ctx.Decor, "TitanCrack", Vector3.new(0.5, 8, 0.3) * s, cf * CFrame.new(1.5 * s, 11 * s, 2.6 * s) * CFrame.Angles(math.rad(18), 0, math.rad(12)), Enum.Material.Neon, Palette.Lava)
	motes(crack, Palette.Ember, 4, 0.4 * s, 3)
	addLight(ctx, (cf * CFrame.new(0, 10 * s, 6 * s)).Position, Palette.Lava, 26 * s, 1)
	solid(ctx, cf, 0, 1 * s, 16 * s, 10 * s, 18 * s)
end

-- Sulphur: a crust of yellow brimstone crystals that smoke.
function Procedural.Brimstone(ctx: Ctx, cf: CFrame, scale: number)
	local r = ctx.Rng
	local s = scale
	local yellow, deep = Color3.fromRGB(226, 196, 72), Color3.fromRGB(184, 140, 40)
	for i = 1, r:NextInteger(3, 6) do
		local h = r:NextNumber(1.2, 3.6) * s
		slab(ctx.Decor, "BrimstoneCrystal", Vector3.new(r:NextNumber(0.8, 1.6) * s, h, r:NextNumber(0.8, 1.6) * s), cf * CFrame.new(r:NextNumber(-2, 2) * s, h / 2 - 0.3, r:NextNumber(-2, 2) * s) * CFrame.Angles(math.rad(r:NextNumber(-25, 25)), r:NextNumber(0, 3), math.rad(r:NextNumber(-25, 25))), Enum.Material.Glass, if i % 2 == 0 then yellow else deep, i == 1)
	end
	local crust = blob(ctx.Decor, "BrimstoneCrust", Vector3.new(5, 0.6, 4.4) * s, cf * CFrame.new(0, 0.1, 0), Enum.Material.Sandstone, deep)
	local smoke = Instance.new("Smoke")
	smoke.Color = Color3.fromRGB(220, 210, 150)
	smoke.Opacity = 0.08
	smoke.RiseVelocity = 2
	smoke.Size = 2 * s
	smoke.Parent = crust
end

-- A gibbet: an iron cage hanging from a crooked post (the zone's dead hang in Gehenna; a lantern-cage elsewhere).
function Procedural.Gibbet(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local iron = Color3.fromRGB(52, 46, 46)
	column(ctx.Tall, "GibbetPost", cf * CFrame.new(0, 6 * s, 0), 12 * s, 0.9 * s, Enum.Material.Wood, Palette.Bark, true)
	rod(ctx.Tall, "GibbetArm", cf * CFrame.new(2 * s, 11.6 * s, 0), 4.4 * s, 0.6 * s, Enum.Material.Wood, Palette.Bark, true)
	rod(ctx.Decor, "GibbetChain", cf * CFrame.new(3.8 * s, 10.5 * s, 0) * UPRIGHT, 2 * s, 0.2 * s, Enum.Material.Metal, iron)
	local cage = cf * CFrame.new(3.8 * s, 7.6 * s, 0)
	for k = 0, 5 do
		local a = math.rad(k * 60)
		slab(ctx.Decor, "GibbetBar", Vector3.new(0.2, 3.8, 0.2) * s, cage * CFrame.new(math.cos(a) * 1.1 * s, 0, math.sin(a) * 1.1 * s), Enum.Material.Metal, iron)
	end
	for _, y in { -1.9, 1.9 } do
		column(ctx.Decor, "GibbetHoop", cage * CFrame.new(0, y * s, 0), 0.3 * s, 2.5 * s, Enum.Material.Metal, iron)
	end
	ball(ctx.Decor, "GibbetSkull", 0.9 * s, cage * CFrame.new(0, -1.2 * s, 0), Enum.Material.SmoothPlastic, Color3.fromRGB(196, 180, 150))
	solid(ctx, cf, 0, 0, 1.4 * s, 1.4 * s, 12 * s)
end

-- One of the Field's ten thrones: an empty seat of black stone and brass on a dais, a duke's sigil burning on its back.
function Procedural.DukeThrone(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	slab(ctx.Decor, "ThroneDais", Vector3.new(12, 1.4, 10) * s, cf * CFrame.new(0, 0.7 * s, 0), Enum.Material.Basalt, OBSIDIAN, true)
	slab(ctx.Decor, "ThroneSeat", Vector3.new(7, 3, 5) * s, cf * CFrame.new(0, 2.9 * s, -1 * s), Enum.Material.Basalt, HELL_STONE, true)
	slab(ctx.Tall, "ThroneBack", Vector3.new(8, 14, 2) * s, cf * CFrame.new(0, 8 * s, -3.6 * s), Enum.Material.Basalt, HELL_STONE, true)
	for _, side in { -1, 1 } do
		slab(ctx.Decor, "ThroneArm", Vector3.new(1.4, 2.6, 5) * s, cf * CFrame.new(side * 4 * s, 4.4 * s, -1 * s), Enum.Material.Metal, BRASS, true)
		wedgePart(ctx.Tall, "ThroneHorn", Vector3.new(1.4, 5, 1.6) * s, cf * CFrame.new(side * 4.6 * s, 17 * s, -3.6 * s) * CFrame.Angles(0, 0, math.rad(side * -18)), Enum.Material.Metal, BRASS)
	end
	local sigil = dress(ctx.Decor, { Name = "ThroneSigil", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 4 * s, 4 * s), CFrame = cf * CFrame.new(0, 10 * s, -2.5 * s) * CFrame.Angles(0, math.rad(90), 0), Material = Enum.Material.Neon, Color = Palette.Lava })
	motes(sigil, Palette.Ember, 3, 0.4 * s, 2)
	solid(ctx, cf, 0, -1 * s, 12 * s, 9 * s, 15 * s)
end

-- Moloch's idol: a seated bronze colossus with a bull's head and outstretched arms over a furnace in its belly.
function Procedural.MolochIdol(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local bronze, deep = Color3.fromRGB(140, 92, 46), Color3.fromRGB(92, 58, 32)
	slab(ctx.Decor, "IdolPlinth", Vector3.new(24, 3, 16) * s, cf * CFrame.new(0, 1.5 * s, 0), Enum.Material.Basalt, OBSIDIAN, true)
	slab(ctx.Tall, "IdolLegs", Vector3.new(16, 6, 9) * s, cf * CFrame.new(0, 6 * s, 1 * s), Enum.Material.Metal, deep, true)
	slab(ctx.Tall, "IdolBody", Vector3.new(14, 15, 8) * s, cf * CFrame.new(0, 16 * s, -2 * s), Enum.Material.Metal, bronze, true)
	local belly = slab(ctx.Decor, "IdolFurnace", Vector3.new(6, 5, 0.4) * s, cf * CFrame.new(0, 13 * s, 2.1 * s), Enum.Material.Neon, Palette.Lava)
	fireOn(belly, 8 * s, Palette.Lava, Palette.SunGlow)
	motes(belly, Palette.Ember, 14, 0.6 * s, 6)
	blob(ctx.Tall, "IdolHead", Vector3.new(7, 7, 7.6) * s, cf * CFrame.new(0, 27 * s, -1 * s), Enum.Material.Metal, bronze, true)
	slab(ctx.Tall, "IdolMuzzle", Vector3.new(4.4, 3.4, 3) * s, cf * CFrame.new(0, 25.6 * s, 2.6 * s), Enum.Material.Metal, deep, true)
	for _, side in { -1, 1 } do
		ball(ctx.Decor, "IdolEye", 1 * s, cf * CFrame.new(side * 2 * s, 28 * s, 2.2 * s), Enum.Material.Neon, Palette.Ember)
		local horn = cf * CFrame.new(side * 4.6 * s, 30 * s, -1 * s)
		slab(ctx.Tall, "IdolHorn", Vector3.new(5, 1.8, 1.8) * s, horn * CFrame.Angles(0, 0, math.rad(side * 20)) * CFrame.new(side * 2 * s, 0, 0), Enum.Material.Metal, Palette.GoldDeep, true)
		slab(ctx.Tall, "IdolHornTip", Vector3.new(1.4, 4, 1.4) * s, horn * CFrame.new(side * 4.8 * s, 3 * s, 0) * CFrame.Angles(0, 0, math.rad(side * -10)), Enum.Material.Metal, Palette.GoldLeaf, true)
		slab(ctx.Tall, "IdolArm", Vector3.new(3.4, 3.4, 12) * s, cf * CFrame.new(side * 9 * s, 17 * s, 4 * s) * CFrame.Angles(math.rad(-12), 0, 0), Enum.Material.Metal, bronze, true)
		slab(ctx.Decor, "IdolPalm", Vector3.new(4, 1, 4) * s, cf * CFrame.new(side * 9 * s, 16 * s, 10.5 * s), Enum.Material.Metal, deep, true)
	end
	addLight(ctx, (cf * CFrame.new(0, 13 * s, 8 * s)).Position, Palette.Lava, 60 * s, 2.4)
	solid(ctx, cf, 0, 0, 24 * s, 16 * s, 30 * s)
end

-- A hell-lantern: a black iron post with a caged flame (ember; Souls = pale violet soul-fire; Holy = warm white candle
-- light in Penitent's Haven). Options: Light = false skips its PointLight (rows of lanterns share their neighbours').
function Procedural.HellLantern(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local glow, secondary = Palette.Ember, Palette.Lava
	if o.Souls then
		glow, secondary = SOUL_PALE, SOUL_VIOLET
	elseif o.Holy then
		glow, secondary = HOLY_GLOW, Palette.SunGlow
	end
	local iron = Color3.fromRGB(40, 36, 40)
	slab(ctx.Decor, "LanternFoot", Vector3.new(1.8, 0.8, 1.8) * s, cf * CFrame.new(0, 0.4 * s, 0), Enum.Material.Basalt, OBSIDIAN, true)
	column(ctx.Decor, "LanternPost", cf * CFrame.new(0, 4.5 * s, 0), 8 * s, 0.6 * s, Enum.Material.Metal, iron, true)
	slab(ctx.Decor, "LanternCageTop", Vector3.new(2, 0.4, 2) * s, cf * CFrame.new(0, 10.6 * s, 0), Enum.Material.Metal, iron)
	wedgePart(ctx.Decor, "LanternSpike", Vector3.new(0.8, 1.4, 0.8) * s, cf * CFrame.new(0, 11.5 * s, 0), Enum.Material.Metal, iron)
	for k = 0, 3 do
		local a = math.rad(k * 90 + 45)
		slab(ctx.Decor, "LanternBar", Vector3.new(0.2, 2.2, 0.2) * s, cf * CFrame.new(math.cos(a) * 0.9 * s, 9.4 * s, math.sin(a) * 0.9 * s), Enum.Material.Metal, iron)
	end
	local flame = blob(ctx.Decor, "LanternFlame", Vector3.new(0.8, 1.3, 0.8) * s, cf * CFrame.new(0, 9.2 * s, 0), Enum.Material.Neon, glow, false, 0.15)
	addFlameParticles(flame, glow, secondary, 1.3 * s)
	motes(flame, glow, 3, 0.3 * s, 2)
	if o.Light ~= false then
		addLight(ctx, (cf * CFrame.new(0, 9.3 * s, 0)).Position, glow, 22 * s, 1.2)
	end
	solid(ctx, cf, 0, 0, 1.4 * s, 1.4 * s, 9 * s)
end

-- The Acheron's soul-light: pale streaks drifting under the river's dark water (visual only). Options: Length, Width.
function Procedural.SoulStream(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local r = ctx.Rng
	local length, width = (tonumber(o.Length) or 30) * scale, (tonumber(o.Width) or 30) * scale
	-- a faint glow under the water (polish step 3: was a saturated violet sheet that read as neon paint)
	local sheet = slab(ctx.Decor, "SoulSheet", Vector3.new(width, 0.2, length), cf, Enum.Material.Neon, Color3.fromRGB(76, 60, 104), false, 0.78)
	sheet.CanCollide = false
	sheet.CanQuery = false
	-- polish step 4: the soul-wisps under the water drift as soft curved ribbons of fading blobs (the straight neon
	-- dashes read as road markings from the camera)
	local wisp = SOUL_PALE:Lerp(SOUL_VIOLET, 0.45)
	for _ = 1, math.clamp(math.floor(length / 18), 1, 4) do
		local at = cf * CFrame.new(r:NextNumber(-width / 3, width / 3), 0.08, r:NextNumber(-length / 2.6, length / 2.6)) * CFrame.Angles(0, r:NextNumber(-0.5, 0.5), 0)
		local bend = r:NextNumber(-0.25, 0.25)
		for k = 0, 2 do
			at *= CFrame.Angles(0, bend, 0) * CFrame.new(0, 0, 3.2)
			blob(ctx.Decor, "SoulWisp", Vector3.new(r:NextNumber(0.6, 1.1) * (1 - k * 0.2), 0.12, r:NextNumber(3, 4.4)), at, Enum.Material.Neon, wisp, false, 0.55 + k * 0.12)
		end
	end
	motes(sheet, SOUL_PALE, math.clamp(length / 10, 2, 8), 0.6, 3)
	addLight(ctx, cf.Position + Vector3.new(0, 3, 0), SOUL_VIOLET, math.clamp(length * 0.8, 20, 40), 0.8)
end

-- A black spire of the city: a tall faceted needle on a buttressed base, violet windows, a spike crown. Options:
-- Height (studs before scale, default 60).
function Procedural.BlackSpire(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local s = scale
	local h = (tonumber(opt(options).Height) or 60) * s
	slab(ctx.Tall, "SpireBase", Vector3.new(10, h * 0.3, 10) * Vector3.new(s, 1, s), cf * CFrame.new(0, h * 0.15, 0), Enum.Material.Slate, HELL_STONE_DARK, true)
	for k = 0, 3 do
		wedgePart(ctx.Tall, "SpireButtress", Vector3.new(2, h * 0.2, 4 * s), cf * CFrame.Angles(0, math.rad(k * 90), 0) * CFrame.new(0, h * 0.1, 6 * s) * CFrame.Angles(0, math.pi, 0), Enum.Material.Slate, HELL_STONE_DARK)
	end
	slab(ctx.Tall, "SpireShaft", Vector3.new(6, h * 0.55, 6) * Vector3.new(s, 1, s), cf * CFrame.new(0, h * 0.57, 0) * CFrame.Angles(0, math.rad(45), 0), Enum.Material.Slate, HELL_STONE, true)
	wedgePart(ctx.Tall, "SpireNeedle", Vector3.new(4 * s, h * 0.25, 2 * s), cf * CFrame.new(0, h * 0.97, -1 * s), Enum.Material.Slate, HELL_STONE_DARK)
	wedgePart(ctx.Tall, "SpireNeedle", Vector3.new(4 * s, h * 0.25, 2 * s), cf * CFrame.new(0, h * 0.97, 1 * s) * CFrame.Angles(0, math.pi, 0), Enum.Material.Slate, HELL_STONE_DARK)
	for k = 0, 2 do
		slab(ctx.Decor, "SpireWindow", Vector3.new(1 * s, 2.4 * s, 0.3), cf * CFrame.new(0, h * (0.4 + k * 0.15), 3 * s + 0.1), Enum.Material.Neon, SOUL_VIOLET)
	end
	if h > 50 then
		ball(ctx.Decor, "SpireBeacon", 2 * s, cf * CFrame.new(0, h * 1.1, 0), Enum.Material.Neon, SOUL_VIOLET)
	end
	solid(ctx, cf, 0, 0, 10 * s, 10 * s, h * 0.3)
end

-- A hall of the black city: a block of dark stone under a steep slate gable, a row of lancet windows lit violet on
-- the street side (+Z). Options: Length (30), Width (18), Height (14), Spire (a needle on the ridge), Chapel (warm
-- candle-light windows and a door, for Penitent's Haven).
function Procedural.CityBlock(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local length, width, h = (tonumber(o.Length) or 30) * s, (tonumber(o.Width) or 18) * s, (tonumber(o.Height) or 14) * s
	-- (polish step 4: the lancet glow softened toward the stone; full SOUL_VIOLET neon read as magenta strip lights)
	local window = (if o.Chapel then HOLY_GLOW else SOUL_VIOLET):Lerp(Color3.fromRGB(120, 104, 120), 0.35)
	slab(ctx.Decor, "BlockPlinth", Vector3.new(length + 1, 1.2, width + 1), cf * CFrame.new(0, 0.6, 0), Enum.Material.Basalt, OBSIDIAN, true)
	slab(ctx.Tall, "BlockBody", Vector3.new(length, h, width), cf * CFrame.new(0, h / 2 + 0.6, 0), Enum.Material.Slate, HELL_STONE, true)
	slab(ctx.Tall, "BlockCornice", Vector3.new(length + 0.8, 0.8, width + 0.8), cf * CFrame.new(0, h + 0.6, 0), Enum.Material.Basalt, HELL_STONE_DARK, true)
	gable(ctx.Tall, "BlockRoof", cf, length + 0.6, width + 1.2, h + 1, math.min(width * 0.7, 12 * s), Enum.Material.Slate, HELL_STONE_DARK)
	local count = math.max(math.floor(length / (6 * s)), 2)
	for i = 1, count do
		local x = -length / 2 + (i - 0.5) * length / count
		slab(ctx.Tall, "BlockLancet", Vector3.new(1.4 * s, h * 0.4, 0.2), cf * CFrame.new(x, h * 0.62, width / 2 + 0.05), Enum.Material.Neon, window, false, 0.15)
		wedgePart(ctx.Tall, "BlockLancetArch", Vector3.new(1.4 * s, 1 * s, 0.2), cf * CFrame.new(x, h * 0.82 + 0.5 * s, width / 2 + 0.05), Enum.Material.Neon, window)
	end
	if o.Chapel then
		slab(ctx.Decor, "BlockDoor", Vector3.new(4 * s, 7 * s, 0.25), cf * CFrame.new(0, 4.1 * s, width / 2 + 0.06), Enum.Material.Wood, Palette.Bark)
		addLight(ctx, (cf * CFrame.new(0, 5 * s, width / 2 + 4 * s)).Position, HOLY_GLOW, 26 * s, 1.2)
	end
	if o.Spire then
		local rise = math.min(width * 0.7, 12 * s)
		slab(ctx.Tall, "BlockSpireBase", Vector3.new(4, 6, 4) * s, cf * CFrame.new(length * 0.3, h + rise + 2 * s, 0), Enum.Material.Slate, HELL_STONE, true)
		wedgePart(ctx.Tall, "BlockSpireTip", Vector3.new(4 * s, 12 * s, 2 * s), cf * CFrame.new(length * 0.3, h + rise + 11 * s, -1 * s), Enum.Material.Slate, HELL_STONE_DARK)
		wedgePart(ctx.Tall, "BlockSpireTip", Vector3.new(4 * s, 12 * s, 2 * s), cf * CFrame.new(length * 0.3, h + rise + 11 * s, 1 * s) * CFrame.Angles(0, math.pi, 0), Enum.Material.Slate, HELL_STONE_DARK)
	end
	solid(ctx, cf, 0, 0, length + 1, width + 1, h)
end

-- A pointed gothic arch of black stone over a street (two piers, a lancet of four blocks, a violet keystone). Walk
-- under it along local Z.
function Procedural.GothicArch(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	for _, side in { -1, 1 } do
		slab(ctx.Tall, "ArchPier", Vector3.new(3, 14, 4) * s, cf * CFrame.new(side * 9 * s, 7 * s, 0), Enum.Material.Slate, HELL_STONE, true)
		slab(ctx.Tall, "ArchRise", Vector3.new(2.6, 8, 3.6) * s, cf * CFrame.new(side * 6 * s, 16.5 * s, 0) * CFrame.Angles(0, 0, math.rad(side * 38)), Enum.Material.Slate, HELL_STONE, true)
		solid(ctx, cf, side * 9 * s, 0, 3 * s, 4 * s, 14 * s)
	end
	slab(ctx.Tall, "ArchKeystone", Vector3.new(2.4, 3, 3.8) * s, cf * CFrame.new(0, 20.5 * s, 0), Enum.Material.Slate, HELL_STONE_DARK, true)
	local gem = ball(ctx.Decor, "ArchGem", 1.4 * s, cf * CFrame.new(0, 20.5 * s, 2 * s), Enum.Material.Neon, SOUL_VIOLET)
	motes(gem, SOUL_VIOLET, 3, 0.3 * s, 1)
end

local SIN_COLORS = {
	Sloth = Color3.fromRGB(120, 170, 255),
	Gluttony = Color3.fromRGB(255, 170, 60),
	Greed = Color3.fromRGB(255, 214, 80),
	Envy = Color3.fromRGB(90, 230, 120),
	Lust = Color3.fromRGB(255, 90, 170),
	Wrath = Color3.fromRGB(255, 70, 50),
	Pride = Color3.fromRGB(190, 120, 255),
	Seal = Color3.fromRGB(200, 90, 255),
}

-- A sin-sigil inlaid in a plaza floor: a burning ring, a seven-pointed star of light and (Obelisks, default on) four
-- black obelisks round it carrying the sin's colour. Options: Sin (Sloth / Gluttony / Greed / Envy / Lust / Wrath /
-- Pride / Seal), Radius (30), Obelisks. Flat: nothing in the ring collides.
function Procedural.SinSigil(ctx: Ctx, cf: CFrame, scale: number, options: any?)
	local o = opt(options)
	local s = scale
	local radius = (tonumber(o.Radius) or 30) * s
	local color = SIN_COLORS[o.Sin] or SIN_COLORS.Seal
	dress(ctx.Decor, { Name = "SigilRing", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.2, radius * 2, radius * 2), CFrame = cf * CFrame.new(0, 0.12, 0) * UPRIGHT, Material = Enum.Material.Neon, Color = color, CanCollide = false, CanQuery = false })
	dress(ctx.Decor, { Name = "SigilInner", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.22, radius * 2 - 2.4, radius * 2 - 2.4), CFrame = cf * CFrame.new(0, 0.13, 0) * UPRIGHT, Material = Enum.Material.Slate, Color = HELL_STONE_DARK, CanCollide = false, CanQuery = false })
	for k = 0, 6 do
		-- the heptagram: each stroke joins point k to point k + 3
		local a1, a2 = k * math.pi * 2 / 7, (k + 3) * math.pi * 2 / 7
		local r = radius - 2
		local p1 = Vector3.new(math.cos(a1) * r, 0, math.sin(a1) * r)
		local p2 = Vector3.new(math.cos(a2) * r, 0, math.sin(a2) * r)
		local mid = (p1 + p2) / 2
		local d = p2 - p1
		local stroke = slab(ctx.Decor, "SigilStroke", Vector3.new(0.9, 0.12, d.Magnitude), cf * CFrame.new(mid.X, 0.2, mid.Z) * CFrame.Angles(0, math.atan2(d.X, d.Z), 0), Enum.Material.Neon, color, false, 0.1)
		stroke.CanCollide = false
		stroke.CanQuery = false
	end
	local heart = dress(ctx.Decor, { Name = "SigilHeart", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.3, 6 * s, 6 * s), CFrame = cf * CFrame.new(0, 0.22, 0) * UPRIGHT, Material = Enum.Material.Neon, Color = color, CanCollide = false, CanQuery = false })
	motes(heart, color, 6, 0.6 * s, 4)
	addLight(ctx, cf.Position + Vector3.new(0, 5, 0), color, math.clamp(radius * 1.2, 24, 50), 1.2)
	if o.Obelisks ~= false then
		for k = 0, 3 do
			local a = math.rad(k * 90 + 45)
			local at = cf * CFrame.new(math.cos(a) * (radius + 4), 0, math.sin(a) * (radius + 4))
			slab(ctx.Decor, "ObeliskFoot", Vector3.new(3, 1, 3) * s, at * CFrame.new(0, 0.5 * s, 0), Enum.Material.Basalt, OBSIDIAN, true)
			slab(ctx.Decor, "Obelisk", Vector3.new(1.8, 7, 1.8) * s, at * CFrame.new(0, 4.5 * s, 0), Enum.Material.Slate, HELL_STONE, true)
			wedgePart(ctx.Decor, "ObeliskTip", Vector3.new(1.8, 1.6, 1.8) * s, at * CFrame.new(0, 8.8 * s, 0), Enum.Material.Slate, HELL_STONE_DARK)
			slab(ctx.Decor, "ObeliskGlyph", Vector3.new(0.5, 4, 1.9) * s, at * CFrame.new(0, 4.5 * s, 0), Enum.Material.Neon, color)
			solid(ctx, at, 0, 0, 2 * s, 2 * s, 9 * s)
		end
	end
end

-- The Throne of Sin: a towering seat of black stone at the top of a stepped dais, wings of iron feathers spread
-- behind it, a burning morning star over its back.
function Procedural.InfernalThrone(ctx: Ctx, cf: CFrame, scale: number)
	local s = scale
	local iron = Color3.fromRGB(44, 40, 48)
	slab(ctx.Decor, "ThroneDais", Vector3.new(30, 1.6, 20) * s, cf * CFrame.new(0, 0.8 * s, 0), Enum.Material.Marble, Color3.fromRGB(150, 140, 150), true)
	slab(ctx.Decor, "ThroneDaisStep", Vector3.new(22, 1.6, 14) * s, cf * CFrame.new(0, 2.4 * s, -1 * s), Enum.Material.Basalt, OBSIDIAN, true)
	slab(ctx.Tall, "ThroneSeat", Vector3.new(10, 4, 7) * s, cf * CFrame.new(0, 5.2 * s, -2 * s), Enum.Material.Basalt, HELL_STONE, true)
	slab(ctx.Tall, "ThroneBack", Vector3.new(12, 22, 3) * s, cf * CFrame.new(0, 14 * s, -5.6 * s), Enum.Material.Basalt, HELL_STONE, true)
	wedgePart(ctx.Tall, "ThronePeak", Vector3.new(12, 8, 3) * s, cf * CFrame.new(0, 29 * s, -5.6 * s) * CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(0, math.rad(-90), 0), Enum.Material.Basalt, HELL_STONE_DARK)
	for _, side in { -1, 1 } do
		slab(ctx.Tall, "ThroneArm", Vector3.new(2, 4, 8) * s, cf * CFrame.new(side * 6 * s, 6.6 * s, -1.6 * s), Enum.Material.Metal, Palette.GoldDeep, true)
		for k = 0, 5 do
			local length = (16 - k * 1.6) * s
			local feather = cf * CFrame.new(side * 7 * s, (14 + k * 2.4) * s, -6.6 * s) * CFrame.Angles(0, 0, math.rad(side * (-80 + k * 12))) * CFrame.new(0, length / 2, 0)
			slab(ctx.Tall, "ThroneFeather", Vector3.new(1.6 * s, length, 0.6 * s), feather, Enum.Material.Metal, iron, true)
		end
	end
	local star = ball(ctx.Decor, "MorningStar", 4 * s, cf * CFrame.new(0, 34 * s, -5.6 * s), Enum.Material.Neon, HOLY_GLOW)
	for k = 0, 3 do
		slab(ctx.Decor, "StarRay", Vector3.new(0.6, 10, 0.3) * s, cf * CFrame.new(0, 34 * s, -5.4 * s) * CFrame.Angles(0, 0, math.rad(k * 45)), Enum.Material.Neon, HOLY_GLOW, false, 0.25)
	end
	motes(star, HOLY_GLOW, 10, 0.6 * s, 1)
	addLight(ctx, (cf * CFrame.new(0, 20 * s, 6 * s)).Position, Color3.fromRGB(255, 190, 150), 60 * s, 2)
	solid(ctx, cf, 0, -1 * s, 26 * s, 16 * s, 30 * s)
end

local function placeProp(ctx: Ctx, entry: any)
	local id = entry[1]
	if type(id) ~= "string" then
		return
	end
	local zone = ctx.Zone
	local at = Vector3.new(zone.Origin.X + (tonumber(entry[2]) or 0), zone.FloorY + (tonumber(entry[6]) or 0), zone.Origin.Z + (tonumber(entry[3]) or 0))
	local cf = CFrame.new(at) * yawCFrame(entry[4])
	local scale = tonumber(entry[5]) or 1
	local builder = Procedural[id]
	if builder then
		builder(ctx, cf, scale, entry[7])
	else
		placeKitPiece(ctx, id, cf, scale, entry[7])
	end
end

----------------------------------------------------------------------------------------------------
-- Building: the whole zone
----------------------------------------------------------------------------------------------------

local function worldRoot(): Folder
	local root = workspace:FindFirstChild("World")
	if not root then
		root = Instance.new("Folder")
		root.Name = "World"
		root.Parent = workspace
	end
	return root :: Folder
end

-- Quick travel: every region of a zone gets a waypoint (unless an authored one already stands in or near it), so the
-- map always has somewhere close to travel to. The spot is searched around the region's centre: on open ground (no
-- collision box, no water, solid floor), away from mob camps, the boss arena and the zone's exits. Ids are stable
-- (<zone>_R_<region>) so unlocks save like authored ones.
local REGION_WAYPOINT_GAP = 110 -- studs: an authored waypoint this close to the region's centre already serves it
local REGION_WAYPOINT_CAMP_GAP = 70 -- studs from every camp pack spot when the region has room (mob aggro is ~60)
local function addRegionWaypoints(ctx: Ctx, zone: any)
	local data = zone.Data
	if type(data.Regions) ~= "table" or not zone.Collision or data.NoRegionWaypoints == true then
		return
	end
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	overlap.FilterDescendantsInstances = { zone.Collision }
	local down = RaycastParams.new()
	down.FilterType = Enum.RaycastFilterType.Include
	down.FilterDescendantsInstances = { workspace.Terrain }
	down.IgnoreWater = false
	local strict = true
	local function clear(at: Vector3): boolean
		for _, camp in zone.CampList do
			if flat(at - camp.Center).Magnitude < camp.Radius * 0.6 + 18 then
				return false
			end
			-- (first pass) out of a pack's aggro: a hero who dies near a camp respawns here, and a waypoint 47 studs
			-- from the Dune Fringe wraiths (aggro 60) spawn-killed level-2 heroes
			if strict then
				for _, packAt in camp.Spots or {} do
					if flat(at - packAt).Magnitude < REGION_WAYPOINT_CAMP_GAP then
						return false
					end
				end
			end
		end
		if zone.Boss and flat(at - zone.Boss.Center).Magnitude < zone.Boss.Radius + 20 then
			return false
		end
		for _, exit in zone.Exits do
			if math.abs(at.X - exit.Center.X) < exit.HalfX + 20 and math.abs(at.Z - exit.Center.Z) < exit.HalfZ + 20 then
				return false
			end
		end
		for _, wp in zone.WaypointList do
			if flat(at - wp.Position).Magnitude < 60 then
				return false
			end
		end
		if #workspace:GetPartBoundsInBox(CFrame.new(at.X, zone.FloorY + 5, at.Z), Vector3.new(16, 8, 16), overlap) > 0 then
			return false
		end
		local hit = workspace:Raycast(Vector3.new(at.X, zone.FloorY + 40, at.Z), Vector3.new(0, -60, 0), down)
		if hit and (hit.Material == Enum.Material.Water or math.abs(hit.Position.Y - zone.FloorY) > 2.5) then
			return false -- water, a cliff or a pit
		end
		return true
	end
	for _, region in data.Regions do
		if type(region) ~= "table" or type(region.Id) ~= "string" then
			continue
		end
		local center = zone.World(region.Center)
		local served = false
		for _, wp in zone.WaypointList do
			if flat(wp.Position - center).Magnitude < math.max(REGION_WAYPOINT_GAP, (region.Radius or 80) * 0.8) then
				served = true
				break
			end
		end
		if served then
			continue
		end
		local radius = region.Radius or 80
		local spot: Vector3? = nil
		for pass = 1, 2 do
			strict = pass == 1 -- out of the packs' aggro (searching a little past the region's edge), else the old rule
			for ring = 0, if strict then 10 else 6 do
				local r = ring * radius * 0.12
				local steps = if ring == 0 then 1 else 10
				for i = 0, steps - 1 do
					local angle = i * math.pi * 2 / steps + ring * 0.7
					local at = Vector3.new(center.X + math.cos(angle) * r, zone.FloorY, center.Z + math.sin(angle) * r)
					if clear(at) then
						spot = at
						break
					end
				end
				if spot then
					break
				end
			end
			if spot then
				break
			end
		end
		if spot then
			local id = `{zone.Id}_R_{region.Id}`
			local wp = { Id = id, Name = region.Name or region.Id, Position = spot, Town = false }
			zone.Waypoints[id] = wp
			table.insert(zone.WaypointList, wp)
			Procedural.Waypoint(ctx, CFrame.new(spot), 1, { Id = id })
		end
	end
end

local function buildZone(zone: any)
	local data = zone.Data
	local startedAt = os.clock()
	local root = worldRoot()
	local old = root:FindFirstChild(zone.Id)
	if old then
		old:Destroy()
	end
	local zoneFolder = Instance.new("Folder")
	zoneFolder.Name = zone.Id
	zoneFolder:SetAttribute("Zone", true)
	zoneFolder:SetAttribute("ZoneId", zone.Id)
	zoneFolder:SetAttribute("Origin", zone.Origin)
	local floorFolder = folder("Floor", zoneFolder)
	local collision = folder("Collision", zoneFolder)
	local pieces = folder("Pieces", zoneFolder)
	local tall = folder("Tall", zoneFolder)
	local decorFolder = folder("Decor", zoneFolder)
	local lights = folder("Lights", zoneFolder)
	local markers = folder("Markers", zoneFolder)
	zoneFolder.Parent = root
	-- tagged once it is in the workspace: ArenaQuery only takes tagged folders that are
	CollectionService:AddTag(collision, COLLISION_TAG)
	zone.Folder = zoneFolder
	zone.Collision = collision

	local budget = 0
	local function spend(n: number, limit: number)
		budget += n
		if budget >= limit then
			budget = 0
			task.wait()
		end
	end

	-- terrain: clear the zone's box to air, then lay the fills in order
	local terrain = workspace.Terrain
	local region = zone.Region
	-- the zone module's ClearSize covers its backdrop (mountains past the playable edge); else the region + margin
	local clearSize = if typeof(data.ClearSize) == "Vector3" then data.ClearSize else Vector3.new(region.HalfSizeX * 2 + 220, 140, region.HalfSizeZ * 2 + 220)
	-- ClearBelow: studs under the floor cleared too (default 24; Olympus's islands hang their roots far below)
	local below = tonumber(data.ClearBelow) or 24
	local clearCenter = Vector3.new(region.Center.X, zone.FloorY + clearSize.Y / 2 - below, region.Center.Z)
	local nx, nz = math.ceil(clearSize.X / CHUNK), math.ceil(clearSize.Z / CHUNK)
	for i = 0, nx - 1 do
		for j = 0, nz - 1 do
			local sx, sz = clearSize.X / nx, clearSize.Z / nz
			local at = Vector3.new(clearCenter.X - clearSize.X / 2 + sx * (i + 0.5), clearCenter.Y, clearCenter.Z - clearSize.Z / 2 + sz * (j + 0.5))
			terrain:FillBlock(CFrame.new(at), Vector3.new(sx, clearSize.Y, sz), Enum.Material.Air)
			spend(1, 4)
		end
	end
	-- the zone's terrain palette (Terrain material colours are global; only Pantheon Online zones use terrain). With
	-- players in another zone it is left alone: each client tints the terrain for its own zone (DungeonLighting).
	local otherZoneInUse = false
	for _, record in present do
		if record.ZoneId ~= zone.Id then
			otherZoneInUse = true
			break
		end
	end
	if not otherZoneInUse then
		local colors = table.clone(data.MaterialColors or {})
		local ground = zoneGround()
		for name, color in (if ground then ground.Colors(zone.Id) else {}) do
			colors[name] = color -- the ground painter's spare materials (Shared/Online/ZoneGround Slots)
		end
		for name, color in colors do
			local ok, material = pcall(function()
				return (Enum.Material :: any)[name]
			end)
			if ok and material and typeof(color) == "Color3" then
				pcall(terrain.SetMaterialColor, terrain, material, color)
			end
		end
	end
	for _, shape in data.Terrain or {} do
		local ok, err = pcall(fillShape, terrain, zone, shape)
		if not ok then
			warnOnce("terrain", `a terrain fill failed: {err}`)
		end
		for _, boxEntry in shapeCollision(zone, shape) do
			addCollision(zone, boxEntry[1], boxEntry[2], "TerrainCollision")
		end
		spend(1, 10)
	end
	-- the ground painter (polish step 3, Shared/Online/ZoneGround): per-zone ground materials, frayed fill edges,
	-- path shoulders, variation patches, rock on steep faces, bevelled drops (materials only; shapes stay as laid)
	local painter = terrainPainter()
	local paintSeconds = 0
	if painter then
		local ok, result, seconds = pcall(painter.Paint, zone)
		if not ok then
			warnOnce("paint", `the ground painter failed in {zone.Id}: {result}`)
		else
			paintSeconds = tonumber(seconds) or 0
		end
	end

	-- the safety floor: nothing falls through a seam in the terrain
	makePart({
		Name = "SafetyFloor",
		Size = Vector3.new(region.HalfSizeX * 2 + 80, 2, region.HalfSizeZ * 2 + 80),
		CFrame = CFrame.new(region.Center.X, zone.FloorY - 1.05, region.Center.Z),
		Transparency = 1,
		CanTouch = false,
		CastShadow = false,
	}, floorFolder)

	-- the zone's own collision boxes (walls)
	for _, c in data.Collision or {} do
		addLocalBox(zone, CFrame.new(zone.Origin.X, zone.FloorY, zone.Origin.Z), c, 1)
		spend(1, 200)
	end

	-- props
	local ctx: Ctx = {
		Zone = zone,
		Pieces = pieces,
		Tall = tall,
		Decor = decorFolder,
		Lights = lights,
		Markers = markers,
		LightList = {},
		Kit = findKit(data.Kit),
		KitData = kitData(data.Kit),
		Rng = Random.new(1931),
	}
	zone.BuildCtx = ctx
	-- the themed prop kits replace the shared town kit's builders (Stash, Vendor, Tent, Banner, Maple, Pine) and add
	-- each culture's props and the landmarks (installed once, before the first zone's props)
	local kit = propKit()
	if kit and not propKitInstalled then
		propKitInstalled = true
		kit.Install(Procedural, {
			AddLight = addLight,
			AddLocalBox = addLocalBox,
			Marker = marker,
		})
		-- environment overhaul: the legacy Rock / Shrub / Tuft / tree builders draw the Flora pack's meshes once it is
		-- imported (FloraScatter.Install wraps them; the originals still run without the pack)
		local flora = floraScatter()
		if flora and type(flora.Install) == "function" then
			local okFlora, errFlora = pcall(flora.Install, Procedural)
			if not okFlora then
				warn(`[WorldService] Flora swap failed: {errFlora}`)
			end
		end
	end
	if not ctx.Kit then
		local kitName = if type(data.Kit) == "string" then data.Kit else "Necropolis"
		warnOnce("kit:" .. kitName, `ReplicatedStorage.VfxMeshes.Dungeon.{kitName} is not imported; {zone.Id}'s kit pieces are greybox.`)
	end
	for _, entry in data.Props or {} do
		local ok, err = pcall(placeProp, ctx, entry)
		if not ok then
			warnOnce("prop:" .. tostring(entry[1]), `prop {entry[1]} failed: {err}`)
		end
		spend(1, 40)
	end
	-- the Waygate hub Zones/Index raises in this zone (worlds place their own return Waygate as a prop)
	local index = zoneIndex()
	local hub = index and type(index.Waygates) == "table" and index.Waygates[zone.Id]
	if type(hub) == "table" then
		local p = v3(hub.Position)
		local ok, err = pcall(placeProp, ctx, { "Waygate", p.X, p.Z, tonumber(hub.Yaw) or 0, 1, 0, { Id = hub.Id or (zone.Id .. "_Waygate") } })
		if not ok then
			warnOnce("waygate:" .. zone.Id, `the Waygate in {zone.Id} failed: {err}`)
		end
	end
	-- ground clutter (decor only)
	for _, entry in data.Scatter or {} do
		local ok, err = pcall(placeProp, ctx, entry)
		if not ok then
			warnOnce("scatter:" .. tostring(entry[1]), `scatter {entry[1]} failed: {err}`)
		end
		spend(1, 120)
	end

	-- set pieces and landmarks (ZoneDress <zone>.Build): placed with their own collision, kept off waypoints, camps,
	-- the boss arena, NPCs and exits
	local dress = zoneDress()
	local dressList = dress and dress[zone.Id]
	if kit and type(dressList) == "table" and type(dressList.Build) == "table" then
		local ok2, placed, skipped = pcall(kit.Dress, ctx, dressList.Build, false, placeProp)
		if not ok2 then
			warnOnce("dress:" .. zone.Id, `set pieces in {zone.Id} failed: {placed}`)
		elseif (skipped :: number) > 0 then
			print(`[WorldService] {zone.Id}: {placed} set pieces, {skipped} skipped (blocked)`)
		end
	end

	-- the boss arena and the safe zones as markers (the client's map may read them)
	if zone.Boss then
		marker(ctx, "BossArena", CFrame.new(zone.Boss.Center + Vector3.new(0, 1, 0)), Vector3.new(4, 2, 4), {
			BossArena = zone.Boss.Id,
			BossName = zone.Boss.Name,
			Radius = zone.Boss.Radius,
			ZoneId = zone.Id,
		})
	end
	for _, s in zone.SafeZones do
		marker(ctx, "SafeZone", CFrame.new(s.Center + Vector3.new(0, 1, 0)), Vector3.new(4, 2, 4), { SafeZone = s.Id or "", Radius = s.Radius, ZoneId = zone.Id })
	end

	-- lights: the server keeps the first MaxWorldLights on (the client may manage its own near the player)
	local maxLights = tonumber(data.MaxLights) or setting("MaxWorldLights", 48)
	-- lights marked Priority (camp fires) are kept first, the rest fill the budget in build order
	local lit = 0
	for _, light in ctx.LightList do
		if light:GetAttribute("Priority") then
			lit += 1
		end
	end
	for _, light in ctx.LightList do
		if light:GetAttribute("Priority") then
			light.Enabled = true
		else
			lit += 1
			light.Enabled = lit <= maxLights
		end
	end

	-- BotService accepts spawns in the zone (future AI companions): its ExtraRegions list
	local bots = botService()
	if bots and type(bots.ExtraRegions) == "table" and not table.find(bots.ExtraRegions, zone.Region) then
		table.insert(bots.ExtraRegions, zone.Region)
	end
	local ok, err = pcall(addRegionWaypoints, ctx, zone)
	if not ok then
		warnOnce("regionWaypoints:" .. zone.Id, `region waypoints in {zone.Id} failed: {err}`)
	end
	print(`[WorldService] built {zone.Id} in {math.floor((os.clock() - startedAt) * 10 + 0.5) / 10} s ({#(data.Props or {})} props, {#collision:GetChildren()} collision boxes, {#zone.WaypointList} waypoints, ground painted in {math.floor(paintSeconds * 10 + 0.5) / 10} s)`)
end

----------------------------------------------------------------------------------------------------
-- Mobs: camps and the boss
----------------------------------------------------------------------------------------------------

local function mobPower(level: number): number
	local lev = leveling()
	if lev then
		if type(lev.MobPower) == "function" then
			local ok, power = pcall(lev.MobPower, level)
			if ok and type(power) == "number" then
				return power
			end
		end
		if type(lev.Power) == "function" then
			local ok, power = pcall(lev.Power, level)
			if ok and type(power) == "number" then
				return power * setting("MobPowerScale", 1)
			end
		end
	end
	return (1 + 0.07 * (level - 1)) * setting("MobPowerScale", 1)
end

-- Wave 4 (stream C): world mobs' health and damage multipliers (Leveling.MobHealthMult / MobDamageMult: Power x
-- MobPowerScale x the gear / rank catch-up x the def's realm normalisation; formula in Shared/Online/Leveling).
-- Falls back to mobPower for both when Leveling predates them.
local function mobMults(level: number, mobId: string?): (number, number)
	local lev = leveling()
	if lev and type(lev.MobHealthMult) == "function" and type(lev.MobDamageMult) == "function" then
		local okH, health = pcall(lev.MobHealthMult, level, mobId)
		local okD, damage = pcall(lev.MobDamageMult, level, mobId)
		if okH and okD and type(health) == "number" and type(damage) == "number" then
			return health, damage
		end
	end
	local power = mobPower(level)
	return power, power
end

local affixList: { string }? = nil
local function randomAffix(): string?
	if not affixList then
		local list = {}
		local data = mobsData()
		for name in (data and data.Affixes) or {} do
			table.insert(list, name)
		end
		table.sort(list)
		affixList = list
	end
	local list = affixList :: { string }
	return if #list > 0 then list[rng:NextInteger(1, #list)] else nil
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

local overlapParams: { [any]: OverlapParams } = {}
-- No zone collision within `radius` of the floor point.
local function freeAt(zone: any, position: Vector3, radius: number): boolean
	local params = overlapParams[zone]
	if not params then
		params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { zone.Collision }
		overlapParams[zone] = params
	end
	local parts = workspace:GetPartBoundsInRadius(Vector3.new(position.X, zone.FloorY + 3, position.Z), radius, params)
	return #parts == 0
end

-- A free floor point near `center` (within `spread`) for a body of `radius`; outside the safe zones unless
-- `allowSafe` (a player arriving somewhere).
local function spawnPoint(zone: any, center: Vector3, spread: number, radius: number, allowSafe: boolean?): Vector3
	for _ = 1, 8 do
		local angle = rng:NextNumber(0, math.pi * 2)
		local distance = rng:NextNumber(0, spread)
		local p = Vector3.new(center.X + math.cos(angle) * distance, zone.FloorY, center.Z + math.sin(angle) * distance)
		if (allowSafe or not inSafeZone(zone, p)) and freeAt(zone, p, radius + 0.6) then
			return p
		end
	end
	return Vector3.new(center.X, zone.FloorY, center.Z)
end

local function liveWorldMobs(): number
	local count = 0
	for model in mobCamp do
		if model.Parent then
			count += 1
		end
	end
	return count
end

local function pruneCamp(camp: any)
	local count = 0
	for model in camp.Live do
		if model.Parent and CombatService.IsAlive(model) then
			count += 1
		else
			camp.Live[model] = nil
		end
	end
	camp.LiveCount = count
end

local function spawnCampMob(zone: any, camp: any): boolean
	local mobs = mobService()
	if not mobs or type(mobs.Spawn) ~= "function" then
		return false
	end
	local def = camp.Def
	local mobId = pickWeighted(def.Mobs)
	local data = mobsData()
	local mobDef = data and data.Defs and mobId and data.Defs[mobId]
	if not mobDef then
		warnOnce("mob:" .. tostring(mobId), `camp {camp.Id}: unknown mob {mobId}`)
		return false
	end
	local level = rng:NextInteger(camp.LevelMin, math.max(camp.LevelMax, camp.LevelMin))
	-- at most CampMaxElites living elites per camp (one multi-affix elite per pack; bot pass 2026-12-19)
	local liveElites = 0
	for other in camp.Live do
		if other.Parent and other:GetAttribute("Elite") ~= nil then
			liveElites += 1
		end
	end
	local eliteRoom = liveElites < setting("CampMaxElites", 1)
	local elite = if eliteRoom and rng:NextNumber() < (def.EliteChance or 0) then randomAffix() else nil
	local elites = eliteService() -- Online elite affixes: zone-tier chance floor, pity, Online bases (EliteService)
	if eliteRoom and elites and type(elites.RollCampElite) == "function" then
		local okElite, rolled = pcall(elites.RollCampElite, camp, level, def.EliteChance or 0)
		if okElite then
			elite = rolled
		end
	end
	camp.Spawned += 1
	local spot = camp.Spots[(camp.Spawned - 1) % #camp.Spots + 1]
	local radius = (mobDef.Radius or 1.5) * (if elite then 1.6 else 1)
	local position = spawnPoint(zone, spot, math.min(camp.Radius * 0.35, 14), radius)
	local healthMult, damageMult = mobMults(level, mobId)
	local ok, model = pcall(mobs.Spawn, mobId, position, {
		Region = zone.Region,
		Level = level,
		World = true,
		Leash = { Center = camp.Center, Radius = camp.Radius + setting("LeashExtra", 40) },
		SafeZones = zone.SafeZones,
		HealthMult = healthMult,
		DamageMult = damageMult,
		Elite = elite,
		-- summoned adds count against the pack: camp mobs + living adds stay within PackMax
		Pack = {
			CanAdd = function(n: number): boolean
				local live = 0
				for m in camp.Live do
					if m.Parent and CombatService.IsAlive(m) then
						live += 1
					end
				end
				for m in camp.Adds do
					if m.Parent and CombatService.IsAlive(m) then
						live += 1
					else
						camp.Adds[m] = nil
					end
				end
				return live + n <= setting("PackMax", 8)
			end,
			Added = function(m: Model)
				camp.Adds[m] = true
			end,
		},
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("spawn:" .. tostring(mobId), `camp {camp.Id}: spawning {mobId} failed: {model}`)
		return false
	end
	model:SetAttribute("Camp", camp.Id)
	model:SetAttribute("ZoneId", zone.Id)
	if camp.Region then
		model:SetAttribute("Region", camp.Region)
	end
	camp.Live[model] = true
	camp.LiveCount += 1
	mobCamp[model] = camp
	model.Destroying:Connect(function()
		camp.Live[model] = nil
		mobCamp[model] = nil
	end)
	return true
end

local function despawnCamp(camp: any)
	local mobs = mobService()
	local list = {}
	for model in camp.Live do
		table.insert(list, model)
	end
	for _, model in list do
		camp.Live[model] = nil
		mobCamp[model] = nil
		if mobs and type(mobs.Despawn) == "function" then
			pcall(mobs.Despawn, model)
		elseif model.Parent then
			model:Destroy()
		end
	end
	camp.LiveCount = 0
	camp.Active = false
	camp.IdleSince = nil
end

-- Every living mob of the camp at full health (leashed mobs mend once nobody fights them).
local function campCalm(camp: any): boolean
	for model in camp.Live do
		local health = model:GetAttribute("Health") or 0
		local maxHealth = model:GetAttribute("MaxHealth") or 0
		if health < maxHealth - 0.5 then
			return false
		end
	end
	return true
end

local function playerPositions(zone: any): { Vector3 }
	local list = {}
	for _, record in present do
		if record.ZoneId == zone.Id and record.Model and CombatService.IsAlive(record.Model) then
			local root = rootOf(record.Model)
			if root then
				table.insert(list, root.Position)
			end
		end
	end
	return list
end

local function nearest(positions: { Vector3 }, point: Vector3): number
	local best = math.huge
	for _, p in positions do
		local d = flat(p - point).Magnitude
		if d < best then
			best = d
		end
	end
	return best
end

local function spawnBoss(zone: any): Model?
	local boss = zone.Boss
	local mobs = mobService()
	if not boss or not mobs or type(mobs.Spawn) ~= "function" then
		return nil
	end
	local data = mobsData()
	local def = data and data.Defs and data.Defs[boss.MobId]
	if not def then
		warnOnce("boss:" .. tostring(boss.MobId), `zone boss {boss.MobId} is not a known mob`)
		boss.RespawnAt = os.clock() + boss.Respawn
		return nil
	end
	local healthMult, damageMult = mobMults(boss.Level, boss.MobId)
	local ok, model = pcall(mobs.Spawn, boss.MobId, boss.Spawn, {
		Region = zone.Region,
		Level = boss.Level,
		World = true,
		Boss = true,
		Leash = { Center = boss.Center, Radius = boss.Radius + setting("BossLeashExtra", 20) },
		SafeZones = zone.SafeZones,
		HealthMult = healthMult,
		DamageMult = damageMult,
	})
	if not ok or typeof(model) ~= "Instance" then
		warnOnce("bossSpawn", `spawning {boss.Name} failed: {model}`)
		boss.RespawnAt = os.clock() + 30
		return nil
	end
	model.Name = boss.Name
	model:SetAttribute("WorldBoss", boss.Id)
	model:SetAttribute("BossName", boss.Name)
	model:SetAttribute("ZoneId", zone.Id)
	boss.Model = model
	boss.RespawnAt = math.huge
	model.Destroying:Connect(function()
		if boss.Model == model then
			boss.Model = nil
			if boss.RespawnAt == math.huge then
				boss.RespawnAt = os.clock() + 30 -- removed without dying (a debug clear): back soon
			end
		end
	end)
	fireAll("Toast", { Text = `{boss.Name} has risen in the {zone.Name}.`, Kind = "Warn" })
	return model
end

local function onMobDied(model: Model)
	local camp = mobCamp[model]
	if camp then
		mobCamp[model] = nil
		camp.Live[model] = nil
		camp.LiveCount = math.max(camp.LiveCount - 1, 0)
		camp.Remaining = math.max(camp.Remaining - 1, 0)
		if not camp.RespawnAt then
			camp.RespawnAt = os.clock() + (camp.Def.Respawn or 60)
		end
		return
	end
	for _, zone in zones do
		local boss = zone.Boss
		if boss and boss.Model == model then
			boss.Model = nil
			boss.RespawnAt = os.clock() + boss.Respawn
			fireAll("Toast", { Text = `{boss.Name} has fallen.`, Kind = "Info" })
		end
	end
end

local function hookMobSignal()
	if mobSignalHooked then
		return
	end
	local mobs = mobService()
	local signal = mobs and mobs.Died
	if type(signal) == "table" and type(signal.Connect) == "function" then
		mobSignalHooked = true
		signal:Connect(function(model)
			onMobDied(model)
		end)
	end
end

local function tickMobs(zone: any)
	if not zone.Built then
		return
	end
	hookMobSignal()
	local now = os.clock()
	local positions = playerPositions(zone)
	local cap = setting("MaxWorldMobs", 90)
	local total = liveWorldMobs()
	local activate = setting("CampActivateRadius", 240)
	local despawnRadius = setting("CampDespawnRadius", 320)
	local idleGrace = setting("CampIdleGrace", 15)
	for _, camp in zone.CampList do
		pruneCamp(camp)
		local near = nearest(positions, camp.Center)
		-- the camp's dead come back once nobody stands in it
		if camp.RespawnAt and now >= camp.RespawnAt then
			if near > camp.Radius + 30 then
				camp.Remaining = camp.Count -- (already capped to CampMaxSize at build)
				camp.RespawnAt = nil
			else
				camp.RespawnAt = now + 5
			end
		end
		if camp.Active then
			if near > despawnRadius then
				camp.IdleSince = camp.IdleSince or now
				if now - (camp.IdleSince :: number) >= idleGrace and campCalm(camp) then
					despawnCamp(camp)
				end
			else
				camp.IdleSince = nil
			end
		elseif near <= activate then
			camp.Active = true
			camp.IdleSince = nil
		end
		if camp.Active then
			local guard = camp.Count + 2
			while camp.LiveCount < camp.Remaining and total < cap and guard > 0 do
				guard -= 1
				if not spawnCampMob(zone, camp) then
					break
				end
				total += 1
			end
		end
	end
	local boss = zone.Boss
	if boss and not (boss.Model and boss.Model.Parent) and now >= boss.RespawnAt then
		spawnBoss(zone)
	end
end

----------------------------------------------------------------------------------------------------
-- Zones: lookup, lazy build
----------------------------------------------------------------------------------------------------

function WorldService.EnsureZone(zoneId: string?): any?
	local id = zoneId or defaultZoneId()
	local zone = zones[id]
	if zone and zone.Built then
		return zone
	end
	if zone and zone.Building then
		while zone.Building do
			task.wait(0.1)
		end
		return if zone.Built then zone else nil
	end
	local data = loadZoneData(id)
	if not data then
		warnOnce("nozone:" .. id, `no zone module Shared/Online/Zones/{id}`)
		return nil
	end
	zone = newZone(data)
	zones[id] = zone
	zone.Building = true
	local ok, err = pcall(buildZone, zone)
	zone.Building = false
	if not ok then
		warn(`[WorldService] building {id} failed: {err}`)
		if zone.Folder then
			zone.Folder:Destroy()
		end
		zones[id] = nil
		return nil
	end
	zone.Built = true
	if zone.Boss then
		zone.Boss.RespawnAt = os.clock() + setting("BossFirstSpawnDelay", 0)
	end
	-- town dressing (ZoneDress <zone>.Town): once NPCs, stations, quest objects, secrets and gathering nodes stand,
	-- so every entry can step round them (cosmetic, hidden on low graphics by the client's DecorDetail)
	task.delay(setting("DressDelay", 8), function()
		local kit = propKit()
		if not kit or zones[id] ~= zone or not zone.Folder or not zone.Folder.Parent then
			return
		end
		local dress = zoneDress()
		local list = dress and dress[id]
		if type(list) == "table" and type(list.Town) == "table" then
			local ok2, placed, skipped, parts = pcall(kit.Dress, zone.BuildCtx, list.Town, true, placeProp)
			if ok2 then
				print(`[WorldService] dressed {id}: {placed} placed, {skipped} skipped, {parts} parts`)
			else
				warn(`[WorldService] dressing {id} failed: {placed}`)
			end
		end
		-- environment overhaul: trees, bushes and rocks over the whole zone (FloraScatter, Shared/Online/FloraBiomes),
		-- after the town dressing so its props count as taken ground
		local flora = floraScatter()
		if flora and type(kit.Checks) == "table" and setting("FloraEnabled", true) and zones[id] == zone and zone.Folder and zone.Folder.Parent then
			local ok3, placed, parts, seconds = pcall(flora.Plant, zone.BuildCtx, placeProp, kit.Checks)
			if ok3 then
				print(`[WorldService] flora in {id}: {placed} planted, {parts} parts, {math.floor((seconds :: number) * 10 + 0.5) / 10} s`)
			else
				warn(`[WorldService] flora in {id} failed: {placed}`)
			end
		end
	end)
	return zone
end

function WorldService.GetZone(zoneId: string?): any?
	return zones[zoneId or defaultZoneId()]
end

function WorldService.InSafeZone(position: Vector3, zoneId: string?): boolean
	if zoneId then
		local zone = zones[zoneId]
		return zone ~= nil and inSafeZone(zone, position)
	end
	for _, zone in zones do
		if inSafeZone(zone, position) then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- Players: views
----------------------------------------------------------------------------------------------------

local function waypointsOf(record: Present): { [string]: boolean }
	local character = record.Character
	if type(character.Waypoints) ~= "table" then
		character.Waypoints = {}
	end
	return character.Waypoints
end

local function markDirty(player: Player)
	local profiles = profileService()
	if profiles then
		call(profiles, "MarkDirty", player)
	end
end

-- Zone records for lookups without building (names, levels, waypoints in world space): the built record when there
-- is one, else a cached unbuilt one.
local catalog: { [string]: any } = {}
local function zoneInfo(zoneId: any): any?
	if type(zoneId) ~= "string" then
		return nil
	end
	if zones[zoneId] then
		return zones[zoneId]
	end
	local cached = catalog[zoneId]
	if cached == nil then
		local data = loadZoneData(zoneId)
		cached = if data and data.Id == zoneId then newZone(data) else false
		catalog[zoneId] = cached
	end
	return cached or nil
end

-- The zone holding waypoint `waypointId` (ids are unique across zones: "<Zone>_<Name>").
local function waypointZone(waypointId: string): string?
	for _, id in zoneIds() do
		local info = zoneInfo(id)
		if info and info.Waypoints[waypointId] then
			return id
		end
	end
	return nil
end

-- Unlocked: touched once (the hero's Waypoints set), or the first waypoint of the default zone (every hero starts
-- there) or of the zone the player stands in (entering a zone unlocks it).
local function waypointUnlocked(record: Present?, zone: any, waypointId: string): boolean
	if record and waypointsOf(record)[waypointId] == true then
		return true
	end
	return waypointId == zone.StartWaypoint and (zone.Id == defaultZoneId() or (record ~= nil and record.ZoneId == zone.Id))
end

-- Every zone for the map and travel: { Id, Name, Level = {min, max}, LevelMin, LevelMax, Origin, Discovered,
-- Current, Waypoints = {{ Id, Name, Position, Unlocked, Town }} }. Discovered: the default zone, the current one, any
-- with an unlocked waypoint, or one the hero's map fog (Hero.Discovered, DiscoveryService) has cells in.
local function zonesList(record: Present?): { any }
	local list = {}
	local fog = if record and type(record.Character.Discovered) == "table" then record.Character.Discovered else nil
	for _, id in zoneIds() do
		local info = zoneInfo(id)
		if info then
			local discovered = id == defaultZoneId() or (record ~= nil and record.ZoneId == id) or (fog ~= nil and fog[id] ~= nil)
			local waypoints = {}
			for _, wp in info.WaypointList do
				local unlocked = waypointUnlocked(record, info, wp.Id)
				discovered = discovered or unlocked
				table.insert(waypoints, { Id = wp.Id, Name = wp.Name, Position = wp.Position, Unlocked = unlocked, Town = wp.Town })
			end
			table.insert(list, {
				Id = id,
				Name = info.Name,
				Level = { info.LevelMin, info.LevelMax },
				LevelMin = info.LevelMin,
				LevelMax = info.LevelMax,
				Origin = info.Origin,
				Discovered = discovered,
				Current = record ~= nil and record.ZoneId == id,
				Kind = if info.Data and type(info.Data.Kind) == "string" then info.Data.Kind else "Zone",
				Waypoints = waypoints,
			})
		end
	end
	return list
end

local function zoneView(zone: any, record: Present?)
	local waypoints = {}
	for _, wp in zone.WaypointList do
		table.insert(waypoints, {
			Id = wp.Id,
			Name = wp.Name,
			Position = wp.Position,
			Unlocked = waypointUnlocked(record, zone, wp.Id),
			Town = wp.Town,
		})
	end
	local safe = {}
	for _, s in zone.SafeZones do
		table.insert(safe, { Center = s.Center, Radius = s.Radius, Name = s.Name })
	end
	local camps = {}
	for _, camp in zone.CampList do
		table.insert(camps, { Id = camp.Id, Name = camp.Name, Position = camp.Center, Radius = camp.Radius, LevelMin = camp.LevelMin, LevelMax = camp.LevelMax, Region = camp.Region })
	end
	local boss = zone.Boss
	local view = {
		ZoneId = zone.Id,
		Name = zone.Name,
		LevelMin = zone.LevelMin,
		LevelMax = zone.LevelMax,
		Region = { Center = zone.Region.Center, HalfSizeX = zone.Region.HalfSizeX, HalfSizeZ = zone.Region.HalfSizeZ },
		Waypoints = waypoints,
		SafeZones = safe,
		Camps = camps,
		CurrentWaypoint = if record then record.Waypoint else zone.StartWaypoint,
		Boss = if boss then { Id = boss.Id, Name = boss.Name, Position = boss.Center, Level = boss.Level, Alive = boss.Model ~= nil and boss.Model.Parent ~= nil } else nil,
		Gate = if zone.Gate then { Id = zone.Gate.Id, Name = zone.Gate.Name, Position = zone.Gate.Position } else nil,
		Town = if zone.Town then { Id = zone.Town.Id, Name = zone.Town.Name, Position = zone.Town.Center, Stash = zone.Town.Stash } else nil,
		-- multi-zone (wave 2): this zone's origin and exits, and every zone with its waypoints (cross-zone travel)
		Origin = zone.Origin,
		Exits = {},
		Zones = zonesList(record),
	}
	for _, exit in zone.Exits or {} do
		local to = zoneInfo(exit.To)
		table.insert(view.Exits, { Id = exit.Id, Name = exit.Name, To = exit.To, ToName = if to then to.Name else exit.To, Position = exit.Center })
	end
	return view
end

local function sendZone(record: Present)
	local zone = zones[record.ZoneId]
	if zone then
		fire(record.Player, "Zone", zoneView(zone, record))
	end
end

local function sendWorldState(player: Player)
	local record = present[player]
	fire(player, "WorldState", { InWorld = record ~= nil, ZoneId = if record then record.ZoneId else nil })
end

----------------------------------------------------------------------------------------------------
-- Players: entering, spawning, leaving
----------------------------------------------------------------------------------------------------

local function takeSpawnSlot(): number
	local slot = 1
	while usedSpawnSlots[slot] do
		slot += 1
	end
	usedSpawnSlots[slot] = true
	return slot
end

-- Where a player arrives at waypoint `wp`: a free spot in a ring round its obelisk, facing out from it.
local function arrivalPoint(zone: any, wp: any, slot: number): (Vector3, Vector3)
	local base = (slot * 2.399) % (math.pi * 2) -- golden-angle spread so arrivals don't stack
	for attempt = 0, 7 do
		local angle = base + attempt * math.pi / 4
		local distance = 8 + (attempt % 3) * 2
		local p = Vector3.new(wp.Position.X + math.cos(angle) * distance, zone.FloorY, wp.Position.Z + math.sin(angle) * distance)
		if freeAt(zone, p, 2.5) then
			return p, Vector3.new(math.cos(angle), 0, math.sin(angle))
		end
	end
	return Vector3.new(wp.Position.X, zone.FloorY, wp.Position.Z + 9), Vector3.zAxis
end

local function waypointFor(record: Present, zone: any): any
	local wp = zone.Waypoints[record.Waypoint]
	if wp then
		return wp
	end
	return zone.Waypoints[zone.StartWaypoint] or zone.WaypointList[1]
end

local function setSpawnAt(record: Present, zone: any, wp: any)
	local position, facing = arrivalPoint(zone, wp, record.SpawnSlot)
	local override = returnPoints[record.Player] -- ReturnToWorld: this once, the given point instead
	if override and override.ZoneId == zone.Id then
		returnPoints[record.Player] = nil
		position = Vector3.new(override.Position.X, zone.FloorY, override.Position.Z)
		facing = override.Facing
	end
	SpawnService.SetWorldSpawn(record.SpawnSlot, position, facing)
end

local function busyReason(player: Player): string?
	if player:GetAttribute("InTrial") then
		return "Leave your Trial first."
	end
	local match = matchService()
	if match and type(match.IsPlayerBusy) == "function" then
		local ok, busy = pcall(match.IsPlayerBusy, player)
		if ok and busy then
			return "Leave your match first."
		end
	end
	return nil
end

-- The character to play: the profile's (slot selected through ProfileService.SetActive), else a session stand-in.
local function selectCharacter(player: Player, slot: number?): any?
	local profiles = profileService()
	if profiles and type(profiles.Active) == "function" then
		if slot ~= nil and type(profiles.SetActive) == "function" then
			local ok, accepted = pcall(profiles.SetActive, player, slot)
			if not ok or accepted == false then
				local loaded = true
				if type(profiles.IsLoaded) == "function" then
					local okLoaded, isLoaded = pcall(profiles.IsLoaded, player)
					loaded = okLoaded and isLoaded == true
				end
				toast(player, if loaded then "That character can't enter the world." else "Your profile is still loading.", "Warn")
				return nil
			end
		end
		local ok, character = pcall(profiles.Active, player)
		if ok and type(character) == "table" then
			return character
		end
		toast(player, "Choose a character first.", "Warn")
		return nil
	end
	-- no ProfileService: one session-only character per slot (wave 1 builders landing in any order)
	local key = slot or 1
	fallbackCharacters[player] = fallbackCharacters[player] or {}
	local list = fallbackCharacters[player]
	if not list[key] then
		list[key] = {
			ChampionId = player:GetAttribute("ChampionId") or Config.Combat.DefaultChampion,
			Level = 1,
			Xp = 0,
			Zone = defaultZoneId(),
			Waypoint = nil,
			Waypoints = {},
		}
	end
	return list[key]
end

local function enterWorld(player: Player, slot: any)
	if entering[player] or present[player] then
		if present[player] then
			toast(player, "You are already in the world.", "Info")
		end
		return
	end
	local slotNumber: number? = nil
	if slot ~= nil then
		if typeof(slot) ~= "number" or slot ~= slot or slot % 1 ~= 0 or slot < 1 or slot > 64 then
			return
		end
		slotNumber = slot
	end
	local busy = busyReason(player)
	if busy then
		toast(player, busy, "Warn")
		return
	end
	entering[player] = true
	local ok, err = pcall(function()
		local character = selectCharacter(player, slotNumber)
		if not character then
			return
		end
		-- the hero's saved zone (ReturnToWorld names the zone of its arrival point, which wins)
		local zoneId = if type(character.Zone) == "string" and loadZoneData(character.Zone) then character.Zone else defaultZoneId()
		local returning = returnPoints[player]
		if returning and returning.ZoneId ~= zoneId and loadZoneData(returning.ZoneId) then
			zoneId = returning.ZoneId
		end
		if not (zones[zoneId] and zones[zoneId].Built) then
			toast(player, "The world is waking...", "Info") -- the first entry builds the zone (a few seconds)
		end
		local zone = WorldService.EnsureZone(zoneId)
		if not zone then
			toast(player, "The world isn't available right now.", "Warn")
			return
		end
		-- building yields: the player may have left, joined something else, or switched character meanwhile
		if not player.Parent or present[player] then
			return
		end
		local stillBusy = busyReason(player)
		if stillBusy then
			toast(player, stillBusy, "Warn")
			return
		end
		local profiles = profileService()
		if profiles and type(profiles.Active) == "function" then
			local okActive, active = pcall(profiles.Active, player)
			if okActive and active ~= character then
				return
			end
		end
		character.Zone = zone.Id
		if type(character.Waypoints) ~= "table" then
			character.Waypoints = {}
		end
		if zone.StartWaypoint then
			character.Waypoints[zone.StartWaypoint] = true
		end
		if not (type(character.Waypoint) == "string" and zone.Waypoints[character.Waypoint] and character.Waypoints[character.Waypoint]) then
			character.Waypoint = zone.StartWaypoint
		end
		if PracticeService.IsPracticing(player) then
			PracticeService.Leave(player, false)
		end
		local match = matchService()
		if match then
			call(match, "ClearReady", player)
		end
		local record: Present = {
			Player = player,
			Slot = slotNumber,
			Character = character,
			ZoneId = zone.Id,
			SpawnSlot = takeSpawnSlot(),
			PrevChampion = player:GetAttribute("ChampionId"),
			Model = nil,
			LastCombat = 0,
			DeathToken = 0,
			Waypoint = character.Waypoint,
			ExitClear = false,
		}
		present[player] = record
		player:SetAttribute("InWorld", true)
		player:SetAttribute("OnlineZone", zone.Id)
		if slotNumber and player:GetAttribute("OnlineSlot") == nil then
			player:SetAttribute("OnlineSlot", slotNumber)
		end
		player:SetAttribute("ChampionId", character.ChampionId)
		player.ReplicationFocus = nil
		setSpawnAt(record, zone, waypointFor(record, zone))
		TeamService.Set(player, WORLD_TEAM, record.SpawnSlot)
		markDirty(player)
		sendWorldState(player)
		sendZone(record)
		-- LoadCharacter yields; MatchCharacterReady (onCharacterReady) tracks the body with the zone's region
		task.spawn(function()
			if present[player] == record and player.Parent then
				player:LoadCharacter()
			end
		end)
	end)
	entering[player] = nil
	if not ok then
		warn(`[WorldService] EnterWorld failed for {player.Name}: {err}`)
		toast(player, "Couldn't enter the world.", "Warn")
	end
end

-- Back to the lobby as a match ends (TeamService.Clear + a fresh lobby character). `respawn` false: no character
-- (the player is leaving the server).
local function leaveWorld(player: Player, respawn: boolean?)
	local record = present[player]
	if not record then
		return
	end
	present[player] = nil
	usedSpawnSlots[record.SpawnSlot] = nil
	SpawnService.SetWorldSpawn(record.SpawnSlot, nil)
	if record.Model then
		modelOwner[record.Model] = nil
	end
	markDirty(player)
	if not player.Parent then
		return
	end
	TeamService.Clear(player)
	player:SetAttribute("InWorld", nil)
	player:SetAttribute("OnlineZone", nil)
	if record.PrevChampion ~= nil then
		player:SetAttribute("ChampionId", record.PrevChampion)
	end
	player.ReplicationFocus = nil
	sendWorldState(player)
	if respawn ~= false then
		task.spawn(function()
			if player.Parent and not present[player] then
				player:LoadCharacter()
			end
		end)
	end
end

local function protect(model: Model?, duration: number)
	if model and CombatService.IsAlive(model) and duration > 0 then
		CharacterStateService.Apply(model, CombatTypes.Status.Invulnerable, duration)
	end
end

-- A world character spawned (CharacterService.MatchCharacterReady): track it with the zone's region.
local function onCharacterReady(player: Player, character: Model)
	local record = present[player]
	if not record then
		return
	end
	local zone = zones[record.ZoneId]
	if not zone then
		return
	end
	local combatant = CombatService.Get(character)
	if combatant then
		combatant.Wounds = false -- the world is PvE: no arena wounds
	end
	if record.Model then
		modelOwner[record.Model] = nil
	end
	record.Model = character
	modelOwner[character] = record
	local root = rootOf(character)
	local cframe = if root then root.CFrame else CFrame.new(waypointFor(record, zone).Position)
	MovementValidationService.Track(character, cframe, zone.Region)
	protect(character, setting("WorldEntryProtection", 2))
	sendWorldState(player)
	sendZone(record)
end

local function onDied(model: Model)
	local record = modelOwner[model]
	if not record or record.Model ~= model or present[record.Player] ~= record then
		return
	end
	local player = record.Player
	record.DeathToken += 1
	local token = record.DeathToken
	local zone = zones[record.ZoneId]
	-- a RespawnHook (WarService: the Faction War's graveyards) may pick the waypoint, the delay and the message
	local hook: any = nil
	for _, fn in WorldService.RespawnHooks do
		local ok, result = pcall(fn, player, record.ZoneId)
		if ok and type(result) == "table" then
			hook = result
			break
		end
	end
	local function respawnWaypoint(z: any): any
		local chosen = hook and type(hook.Waypoint) == "string" and z.Waypoints[hook.Waypoint]
		return chosen or waypointFor(record, z)
	end
	local wp = zone and respawnWaypoint(zone)
	local delay = if hook and type(hook.Delay) == "number" then math.max(hook.Delay, 0) else setting("WorldRespawnDelay", 5)
	local text = if hook and type(hook.Text) == "string" then hook.Text elseif wp then `You have fallen. Returning to {wp.Name}...` else "You have fallen."
	toast(player, text, "Warn")
	task.delay(delay, function()
		if present[player] ~= record or record.DeathToken ~= token or not player.Parent then
			return
		end
		local z = zones[record.ZoneId]
		if z then
			setSpawnAt(record, z, respawnWaypoint(z))
		end
		TeamService.Set(player, WORLD_TEAM, record.SpawnSlot)
		player:LoadCharacter()
	end)
end

----------------------------------------------------------------------------------------------------
-- Waypoints
----------------------------------------------------------------------------------------------------

-- Moves the living body to floor point `position` of the record's zone (facing `facing` when given).
local function teleport(record: Present, position: Vector3, facing: Vector3?)
	local model = record.Model
	local root = rootOf(model)
	local zone = zones[record.ZoneId]
	if not model or not root or not zone then
		return false
	end
	local rotation = root.CFrame.Rotation
	if facing and flat(facing).Magnitude > 0.01 then
		rotation = CFrame.lookAt(Vector3.zero, flat(facing).Unit).Rotation
	end
	local cframe = CFrame.new(position.X, zone.FloorY + rootHeight(model), position.Z) * rotation
	pcall(MovementValidationService.SetRegion, model, zone.Region) -- back from a housing room / guild hall (HousingService)
	local ok = pcall(MovementValidationService.Teleport, model, cframe)
	if not ok then
		model:PivotTo(cframe)
	end
	local projectiles = projectileService()
	if projectiles then
		call(projectiles, "CancelOwnedBy", model)
	end
	protect(model, 1)
	return true
end

-- Marks waypoint `wp` of `zone` unlocked for the record's hero (toast when `announce`); true if it was new.
local function unlockWaypoint(record: Present, wp: any, announce: boolean): boolean
	local unlocked = waypointsOf(record)
	if unlocked[wp.Id] then
		return false
	end
	unlocked[wp.Id] = true
	if announce then
		-- WaypointFx plays the discovery (the waypoint ignites, a banner, a ping on the minimap)
		fire(record.Player, "WaypointUnlocked", { Id = wp.Id, Name = wp.Name, Position = wp.Position, ZoneId = record.ZoneId })
	end
	return true
end

-- Moves a world player into zone `zoneId` (yields while it builds on first use): the region MovementValidation holds
-- them to, the respawn waypoint and spawn point, the OnlineZone attribute and the camps (they follow
-- record.ZoneId) all switch with them; the new zone's first waypoint unlocks; "Zone" is re-sent.
-- `arrive`: { Waypoint = id } (arrive at that waypoint), { From = zoneId } (the zone's entry point for arrivals from
-- there), { Position = Vector3 (world floor point), Facing = Vector3? }; else the zone's first waypoint.
local function switchZone(record: Present, zoneId: string, arrive: { [string]: any }): boolean
	local player = record.Player
	if record.Switching or present[player] ~= record then
		return false
	end
	record.Switching = true
	local ok, result = pcall(function(): boolean
		if not (zones[zoneId] and zones[zoneId].Built) then
			toast(player, "The road ahead stirs...", "Info") -- the first entry builds the zone (a few seconds)
		end
		local target = WorldService.EnsureZone(zoneId)
		if not target then
			toast(player, "That way is closed for now.", "Warn")
			return false
		end
		if present[player] ~= record or not player.Parent then
			return false
		end
		-- where to arrive
		local wp = if type(arrive.Waypoint) == "string" then target.Waypoints[arrive.Waypoint] else nil
		local position: Vector3, facing: Vector3?
		if wp then
			position, facing = arrivalPoint(target, wp, record.SpawnSlot)
		elseif typeof(arrive.Position) == "Vector3" then
			position = Vector3.new(arrive.Position.X, target.FloorY, arrive.Position.Z)
			facing = if typeof(arrive.Facing) == "Vector3" then arrive.Facing else nil
		else
			local entry = if type(arrive.From) == "string" then target.Entries[arrive.From] else nil
			if entry then
				position, facing = spawnPoint(target, entry.Position, 5, 2.5, true), entry.Facing
			else
				local start = target.Waypoints[target.StartWaypoint] or target.WaypointList[1]
				if not start then
					return false
				end
				wp = start
				position, facing = arrivalPoint(target, start, record.SpawnSlot)
			end
		end
		record.ZoneId = target.Id
		record.Character.Zone = target.Id
		record.ExitClear = false
		-- the zone's first waypoint unlocks on arrival; the respawn point is the waypoint arrived at, else that one
		local first = target.Waypoints[target.StartWaypoint]
		if first then
			unlockWaypoint(record, first, true)
		end
		local respawn = if wp then wp.Id else target.StartWaypoint
		if respawn then
			record.Waypoint = respawn
			record.Character.Waypoint = respawn
		end
		player:SetAttribute("OnlineZone", target.Id)
		local level = tonumber(record.Character.Level) or 1
		if level < target.LevelMin then
			toast(player, `{target.Name} is a level {target.LevelMin}-{target.LevelMax} area. Tread carefully.`, "Warn")
		end
		local model = record.Model
		if model and CombatService.IsAlive(model) then
			-- stream the arrival in first (yields); then swap the region and move in one step, so the old region
			-- never clamps the body on its way and the new one never sees it outside
			pcall(function()
				player:RequestStreamAroundAsync(position, 5)
			end)
			if present[player] == record and record.Model == model and CombatService.IsAlive(model) then
				pcall(MovementValidationService.SetRegion, model, target.Region)
				teleport(record, position, facing)
			end
		end
		local spawnAt = waypointFor(record, target)
		if spawnAt then
			setSpawnAt(record, target, spawnAt)
		end
		markDirty(player)
		sendWorldState(player)
		sendZone(record)
		return true
	end)
	record.Switching = nil
	if not ok then
		warn(`[WorldService] zone switch to {zoneId} failed for {player.Name}: {result}`)
		toast(player, "Couldn't travel there.", "Warn")
		return false
	end
	return result == true
end

-- A player walked into an exit box: on to the connected zone's entry point for arrivals from this one.
local function takeExit(record: Present, exit: any)
	if type(exit.To) ~= "string" or not zoneInfo(exit.To) then
		toast(record.Player, "The way beyond is closed.", "Warn")
		return
	end
	switchZone(record, exit.To, { From = record.ZoneId })
end

local function waypointTick()
	local radius = setting("WaypointUnlockRadius", 16)
	for player, record in present do
		local zone = zones[record.ZoneId]
		local model = record.Model
		local root = rootOf(model)
		if zone and root and model and CombatService.IsAlive(model) and not record.Switching then
			local position = root.Position
			for _, wp in zone.WaypointList do
				if flat(position - wp.Position).Magnitude <= radius then
					local changed = unlockWaypoint(record, wp, true)
					if record.Waypoint ~= wp.Id then
						record.Waypoint = wp.Id
						record.Character.Waypoint = wp.Id
						changed = true
					end
					if changed then
						markDirty(player)
						sendZone(record)
					end
				end
			end
			-- exits fire on walking in: a player who arrived (or spawned) inside one must step out first
			local inside = nil
			for _, exit in zone.Exits or {} do
				local d = position - exit.Center
				if math.abs(d.X) <= exit.HalfX and math.abs(d.Z) <= exit.HalfZ then
					inside = exit
					break
				end
			end
			if not inside then
				record.ExitClear = true
			elseif record.ExitClear then
				record.ExitClear = false
				task.spawn(takeExit, record, inside)
			end
		end
	end
end

-- Travel to an unlocked waypoint of any zone (out of combat) after a TRAVEL_CHANNEL-second channel in place; another
-- zone's is a zone switch.
local TRAVEL_CHANNEL = 5
local function useWaypoint(player: Player, waypointId: any)
	local record = present[player]
	if not record or typeof(waypointId) ~= "string" or #waypointId > 64 or record.Switching then
		return
	end
	local here = zones[record.ZoneId]
	local zoneId = if here and here.Waypoints[waypointId] then record.ZoneId else waypointZone(waypointId)
	local info = zoneId and zoneInfo(zoneId)
	local wp = info and info.Waypoints[waypointId]
	if not zoneId or not info or not wp then
		return
	end
	if not record.Model or not CombatService.IsAlive(record.Model) then
		return
	end
	if not waypointUnlocked(record, info, wp.Id) then
		toast(player, "You haven't found that waypoint yet.", "Warn")
		return
	end
	for _, gate in WorldService.WaypointGates do
		local ok, reason = pcall(gate, player, zoneId, wp.Id)
		if ok and type(reason) == "string" then
			toast(player, reason, "Warn")
			return
		end
	end
	local lock = setting("WaypointCombatLock", 6)
	if os.clock() - record.LastCombat < lock then
		toast(player, "You can't travel while in combat.", "Warn")
		return
	end
	-- not instant: a TRAVEL_CHANNEL channel (RecallFx draws it for everyone) that moving, fighting or dying breaks
	local model = record.Model :: Model
	local root = rootOf(model)
	if not root then
		return
	end
	record.TravelToken = (record.TravelToken or 0) + 1
	local token = record.TravelToken
	local startAt = root.Position
	local startCombat = record.LastCombat
	model:SetAttribute("RecallTo", wp.Name)
	model:SetAttribute("RecallEndsAt", workspace:GetServerTimeNow() + TRAVEL_CHANNEL)
	model:SetAttribute("RecallResult", nil)
	local function finish(result: string)
		if model.Parent then
			model:SetAttribute("RecallResult", result)
			model:SetAttribute("RecallEndsAt", nil)
			model:SetAttribute("RecallTo", nil)
		end
	end
	local deadline = os.clock() + TRAVEL_CHANNEL
	while os.clock() < deadline do
		task.wait(0.1)
		if record.TravelToken ~= token then
			return -- a newer travel request replaced this one
		end
		local now = rootOf(model)
		local why = nil
		if present[player] ~= record or record.Switching or not CombatService.IsAlive(model) or not now then
			why = "You stopped travelling."
		elseif flat(now.Position - startAt).Magnitude > 1.5 then
			why = "Travel interrupted: you moved."
		elseif record.LastCombat ~= startCombat then
			why = "Travel interrupted by combat."
		end
		if why then
			record.TravelToken += 1
			finish("Cancelled")
			toast(player, why, "Warn")
			return
		end
	end
	record.TravelToken += 1
	finish("Done")
	if zoneId ~= record.ZoneId then
		switchZone(record, zoneId, { Waypoint = wp.Id })
		return
	end
	local position, facing = arrivalPoint(here, wp, record.SpawnSlot)
	if teleport(record, position, facing) then
		record.Waypoint = wp.Id
		record.Character.Waypoint = wp.Id
		local spawnAt = waypointFor(record, here)
		if spawnAt then
			setSpawnAt(record, here, spawnAt)
		end
		markDirty(player)
		sendZone(record)
	end
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

local function positionOf(model: Model): Vector3?
	local root = rootOf(model)
	return if root then root.Position else nil
end

local function zoneOfModel(model: Model): any?
	local record = modelOwner[model]
	if record then
		return zones[record.ZoneId]
	end
	local zoneId = model:GetAttribute("ZoneId")
	return if type(zoneId) == "string" then zones[zoneId] else nil
end

-- Safe zones: a world player standing in one takes no damage, and deals none to world mobs.
local function safeZoneFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	if amount <= 0 or next(present) == nil then
		return amount
	end
	if source and CombatService.IsHostileOverride and CombatService.IsHostileOverride(source, target) then
		return amount -- a duel (DuelService): fought in town too
	end
	local targetRecord = modelOwner[target]
	if targetRecord then
		local zone = zones[targetRecord.ZoneId]
		local position = positionOf(target)
		if zone and position and inSafeZone(zone, position) then
			return 0
		end
	end
	if source and modelOwner[source] and target:GetAttribute("World") then
		local zone = zoneOfModel(source)
		local position = positionOf(source)
		if zone and position and inSafeZone(zone, position) then
			return 0
		end
	end
	return amount
end

local function onDamaged(target: Model, amount: number, source: Model?)
	if amount <= 0 then
		return
	end
	local now = os.clock()
	local record = modelOwner[target]
	if record then
		record.LastCombat = now
	end
	local sourceRecord = source and modelOwner[source]
	if sourceRecord then
		sourceRecord.LastCombat = now
	end
end

-- Out-of-combat regeneration (2026-12-19): an open-world hero who has neither dealt nor taken damage for
-- Config.Online.RestDelay seconds gets back Config.Online.RestRegen of max health a second (full in ~25 s). Written
-- straight to the Health attribute, not through CombatService.Heal: no heal numbers, and nothing that reacts to
-- heals (lifesteal procs, the Oracle's Grace) feeds on it. Raids, dungeon runs and Trials have their own rules.
local function restTick(dt: number)
	local delay = setting("RestDelay", 5)
	local rate = setting("RestRegen", 0.04)
	for player, record in present do
		local model = record.Model
		if not model or player:GetAttribute("InRaid") == true or player:GetAttribute("InOnlineRun") == true
			or player:GetAttribute("InTrial") == true or os.clock() - (record.LastCombat or 0) < delay
			or not CombatService.IsAlive(model) then
			continue
		end
		local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 0
		local health = tonumber(model:GetAttribute("Health")) or maxHealth
		if maxHealth > 0 and health < maxHealth then
			model:SetAttribute("Health", math.min(health + maxHealth * rate * dt, maxHealth))
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Debug commands
----------------------------------------------------------------------------------------------------

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function registerDebugCommands()
	local training = trainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local register = training.RegisterDebugCommand
	-- WorldEnter(player?, slot?): enters the world (the active character when slot is nil).
	register("WorldEnter", function(playerName: string?, slot: number?)
		local player = findPlayer(playerName)
		if not player then
			return "no player"
		end
		task.spawn(enterWorld, player, slot)
		return true
	end)
	register("WorldLeave", function(playerName: string?)
		local player = findPlayer(playerName)
		if not player or not present[player] then
			return "not in the world"
		end
		leaveWorld(player)
		return true
	end)
	-- WorldGoto(target, player?): teleports to a camp id, a waypoint id, "boss" or "gate" (case-insensitive; a
	-- prefix is enough). Without a target it lists them.
	register("WorldGoto", function(target: any, playerName: string?)
		local player = findPlayer(playerName)
		local record = player and present[player]
		if not record then
			return "not in the world (WorldEnter first)"
		end
		local zone = zones[record.ZoneId]
		if not zone then
			return "no zone"
		end
		local spots: { { any } } = {}
		for _, wp in zone.WaypointList do
			table.insert(spots, { wp.Id, wp.Position + Vector3.new(0, 0, 10) })
		end
		for _, camp in zone.CampList do
			table.insert(spots, { camp.Id, camp.Center + Vector3.new(0, 0, camp.Radius + 12) })
		end
		if zone.Boss then
			table.insert(spots, { "boss", zone.Boss.Center + Vector3.new(-(zone.Boss.Radius - 6), 0, 0) })
		end
		if zone.Gate then
			table.insert(spots, { "gate", zone.Gate.Position + Vector3.new(0, 0, 18) })
		end
		for _, exit in zone.Exits or {} do
			-- just inside the exit, toward the zone's middle (not in the box: walking in is what travels)
			local inward = flat(zone.Region.Center - exit.Center)
			local back = if inward.Magnitude > 0.01 then inward.Unit else Vector3.zAxis
			table.insert(spots, { exit.Id, exit.Center + back * (math.max(exit.HalfX, exit.HalfZ) + 14) })
		end
		if typeof(target) ~= "string" or target == "" then
			local names = {}
			for _, spot in spots do
				table.insert(names, spot[1])
			end
			return names
		end
		local wanted = string.lower(target)
		for _, spot in spots do
			if string.sub(string.lower(spot[1]), 1, #wanted) == wanted or string.find(string.lower(spot[1]), wanted, 1, true) then
				local at = spawnPoint(zone, spot[2], 4, 2, true)
				if teleport(record, at) then
					return spot[1]
				end
				return "teleport failed (no body?)"
			end
		end
		return `unknown target {target}`
	end)
	-- WorldTravel(zoneId, player?): to that zone's first waypoint (no unlock, level or combat checks).
	register("WorldTravel", function(zoneId: any, playerName: string?)
		local player = findPlayer(playerName)
		local record = player and present[player]
		if not record then
			return "not in the world (WorldEnter first)"
		end
		if type(zoneId) ~= "string" or not zoneInfo(zoneId) then
			return zoneIds()
		end
		return if switchZone(record, zoneId, {}) then zoneId else "travel failed"
	end)
	-- WorldSpawnBoss(zoneId?): the zone boss now (if it isn't up).
	register("WorldSpawnBoss", function(zoneId: string?)
		local zone = zones[zoneId or defaultZoneId()]
		if not zone or not zone.Built or not zone.Boss then
			return "zone not built"
		end
		if zone.Boss.Model and zone.Boss.Model.Parent then
			return "already up"
		end
		local model = spawnBoss(zone)
		return if model then model.Name else "spawn failed"
	end)
	-- WorldState(zoneId?): camps (active, live / remaining, respawn), the boss, who is in the world.
	register("WorldState", function(zoneId: string?)
		local zone = zones[zoneId or defaultZoneId()]
		if not zone then
			return "zone not built"
		end
		local camps = {}
		for _, camp in zone.CampList do
			table.insert(camps, {
				Id = camp.Id,
				Active = camp.Active,
				Live = camp.LiveCount,
				Remaining = camp.Remaining,
				RespawnIn = if camp.RespawnAt then math.max(camp.RespawnAt - os.clock(), 0) else nil,
			})
		end
		local playersIn = {}
		for player, record in present do
			table.insert(playersIn, { Name = player.Name, Waypoint = record.Waypoint, Alive = record.Model ~= nil and CombatService.IsAlive(record.Model) })
		end
		local boss = zone.Boss
		return {
			Zone = zone.Id,
			Camps = camps,
			LiveMobs = liveWorldMobs(),
			Boss = if boss then { Up = boss.Model ~= nil and boss.Model.Parent ~= nil, RespawnIn = if boss.RespawnAt ~= math.huge then math.max(boss.RespawnAt - os.clock(), 0) else nil } else nil,
			Players = playersIn,
		}
	end)
end

----------------------------------------------------------------------------------------------------
-- Public API, Start
----------------------------------------------------------------------------------------------------

function WorldService.EnterWorld(player: Player, slot: number?)
	enterWorld(player, slot)
end

function WorldService.LeaveWorld(player: Player, respawn: boolean?)
	leaveWorld(player, respawn)
end

-- Back into the world at a given floor point of zone `zoneId` (the zone the hero is saved in; DungeonGateService:
-- the dungeon gate after an Online run). Everything else as EnterWorld; true if the player is in the world after.
function WorldService.ReturnToWorld(player: Player, zoneId: string, position: Vector3, facing: Vector3?): boolean
	if present[player] then
		return true
	end
	if type(zoneId) ~= "string" or typeof(position) ~= "Vector3" then
		enterWorld(player, nil)
		return present[player] ~= nil
	end
	local look = if typeof(facing) == "Vector3" and Vector3.new(facing.X, 0, facing.Z).Magnitude > 0.01
		then Vector3.new(facing.X, 0, facing.Z).Unit
		else Vector3.zAxis
	returnPoints[player] = { ZoneId = zoneId, Position = position, Facing = look }
	enterWorld(player, nil)
	returnPoints[player] = nil
	return present[player] ~= nil
end

-- Every zone (Zones/Index order) for maps and travel lists; with `player` in the world, Discovered / Current and the
-- waypoints' Unlocked are theirs.
function WorldService.ZoneList(player: Player?): { any }
	return zonesList(if player then present[player] else nil)
end

-- Sends a world player to zone `zoneId` (at waypoint `waypointId` of it, else its first waypoint), building it if
-- needed (yields). No unlock, combat or level checks: for quests, scripted travel and dungeon returns.
function WorldService.TravelTo(player: Player, zoneId: string, waypointId: string?): boolean
	local record = present[player]
	if not record or type(zoneId) ~= "string" or not zoneInfo(zoneId) then
		return false
	end
	if zoneId == record.ZoneId then
		local zone = zones[zoneId]
		local wp = zone and ((waypointId and zone.Waypoints[waypointId]) or zone.Waypoints[zone.StartWaypoint])
		if not wp then
			return false
		end
		local position, facing = arrivalPoint(zone, wp, record.SpawnSlot)
		return teleport(record, position, facing)
	end
	return switchZone(record, zoneId, { Waypoint = waypointId })
end

-- Sends the player to a world floor point `position` in zone `zoneId` (a teleport in their own zone, else a zone
-- switch arriving there). WorldEventService's world boss Join uses it.
function WorldService.TravelToPoint(player: Player, zoneId: string, position: Vector3, facing: Vector3?): boolean
	local record = present[player]
	if not record or type(zoneId) ~= "string" or typeof(position) ~= "Vector3" or not zoneInfo(zoneId) then
		return false
	end
	if zoneId == record.ZoneId then
		local zone = zones[zoneId]
		if not zone then
			return false
		end
		return teleport(record, Vector3.new(position.X, zone.FloorY, position.Z), facing)
	end
	return switchZone(record, zoneId, { Position = position, Facing = facing })
end

function WorldService.IsInWorld(player: Player): boolean
	return present[player] ~= nil
end

-- True while the world player fought (dealt or took damage) within `seconds` (default Config.Online.WaypointCombatLock).
function WorldService.InCombat(player: Player, seconds: number?): boolean
	local record = present[player]
	if not record then
		return false
	end
	return os.clock() - (record.LastCombat or 0) < (seconds or setting("WaypointCombatLock", 6))
end

function WorldService.ZoneOf(player: Player): string?
	local record = present[player]
	return if record then record.ZoneId else nil
end

local function onAction(action: string, fn: (Player, ...any) -> ())
	local net = onlineNet()
	if net and type(net.On) == "function" then
		net.On(action, fn)
		return true
	end
	return false
end

function WorldService.Start()
	if started then
		return
	end
	started = true
	worldRoot()

	-- entering or leaving respawns the hero: one client-asked switch per player every SWITCH_COOLDOWN seconds
	local SWITCH_COOLDOWN = 1.5
	local lastSwitch: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
	local function switchThrottled(player: Player): boolean
		local now = os.clock()
		if now - (lastSwitch[player] or -math.huge) < SWITCH_COOLDOWN then
			return true
		end
		lastSwitch[player] = now
		return false
	end
	local handlers: { [string]: (Player, ...any) -> () } = {
		EnterWorld = function(player, slot)
			if not switchThrottled(player) then
				enterWorld(player, slot)
			end
		end,
		LeaveWorld = function(player)
			if present[player] and not switchThrottled(player) then
				leaveWorld(player)
			end
		end,
		UseWaypoint = function(player, id)
			useWaypoint(player, id)
		end,
		GetState = function(player)
			-- a client (re)asking for its state: re-send the zone if it's in the world
			local record = present[player]
			if record then
				sendWorldState(player)
				sendZone(record)
			end
		end,
	}
	local viaNet = true
	for action, fn in handlers do
		if not onAction(action, fn) then
			viaNet = false
		end
	end
	if not viaNet then
		-- no OnlineNet: listen to the raw remote, rate-limited like MatchService's lobby actions
		local remote = rawRemote("OnlineAction")
		if remote then
			local buckets: { [Player]: { Tokens: number, Last: number } } = {}
			remote.OnServerEvent:Connect(RemoteGuard.Wrap("WorldRemote", function(player, action, ...)
				local t = os.clock()
				local bucket = buckets[player] or { Tokens = 10, Last = t }
				buckets[player] = bucket
				bucket.Tokens = math.min(bucket.Tokens + (t - bucket.Last) * 5, 10)
				bucket.Last = t
				if bucket.Tokens < 1 or typeof(action) ~= "string" then
					return
				end
				bucket.Tokens -= 1
				local fn = handlers[action]
				if fn then
					task.spawn(fn, player, ...)
				end
			end))
			Players.PlayerRemoving:Connect(function(player)
				buckets[player] = nil
			end)
		end
	end

	CharacterService.MatchCharacterReady:Connect(onCharacterReady)
	CombatService.Died:Connect(function(model: Model)
		onDied(model)
		-- camp and boss bookkeeping also runs from MobService.Died; whichever comes first counts (both clear it)
		onMobDied(model)
	end)
	table.insert(CombatService.DamageFilters, safeZoneFilter)
	table.insert(CombatService.DamagedListeners, onDamaged)

	-- a profile switching or deleting the character in use takes the player out of the world
	local profiles = profileService()
	if profiles then
		for _, signalName in { "ActiveChanged", "CharacterDeleted" } do
			local signal = profiles[signalName]
			if type(signal) == "table" and type(signal.Connect) == "function" then
				signal:Connect(function(player: Player, _slot: any, character: any)
					local record = present[player]
					if not record then
						return
					end
					if signalName == "ActiveChanged" and character == record.Character then
						return
					end
					if signalName == "CharacterDeleted" and character ~= record.Character then
						return
					end
					leaveWorld(player)
				end)
			end
		end
	end

	Players.PlayerRemoving:Connect(function(player)
		leaveWorld(player, false)
		entering[player] = nil
		fallbackCharacters[player] = nil
	end)

	local waypointClock, mobClock = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		waypointClock += dt
		mobClock += dt
		if waypointClock >= 0.5 then
			waypointClock = 0
			local ok, err = pcall(waypointTick)
			if not ok then
				warnOnce("waypointTick", `waypoint tick failed: {err}`)
			end
			ok, err = pcall(restTick, 0.5)
			if not ok then
				warnOnce("restTick", `rest regen tick failed: {err}`)
			end
		end
		if mobClock >= 1 then
			mobClock = 0
			for _, zone in zones do
				local ok, err = pcall(tickMobs, zone)
				if not ok then
					warnOnce("tickMobs", `camp tick failed: {err}`)
				end
			end
		end
	end)

	registerDebugCommands()

	if setting("BuildWorldAtStart", false) then
		task.defer(function()
			WorldService.EnsureZone(defaultZoneId())
		end)
	end
end

return WorldService
