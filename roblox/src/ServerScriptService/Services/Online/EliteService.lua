-- Pantheon Online elite affixes (roblox/ONLINE.md "Elite affixes"; data in Shared/Online/EliteAffixes): Diablo-style
-- elites for the Online world and its dungeon runs. Server only; Controllers/Online/EliteFx draws it.
--
-- Rolling. WorldService asks RollCampElite(camp, level, campChance) when a camp spawns a mob: the camp's EliteChance or
-- the zone-tier floor (EliteAffixes.ChanceFloor(level)), whichever is higher, plus pity (a camp that went Pity / chance
-- spawns without an elite makes the next one an elite). It returns a MobService base (EliteAffixes.Bases) or nil.
-- World events and dungeon runs keep their own elite rolls (a Trials base).
--
-- Decorating. Every mob MobService parents into Workspace.Trials.Mobs with an Elite base and World or OnlineRun (not
-- bosses, not Trials / arena mobs) is decorated one defer later (after its spawner has set Camp / ZoneId): it gets its
-- affix list (the base's own affix + extras to EliteAffixes.CountFor(level)), +HealthPerExtra max health per extra,
-- and the attributes EliteAffixes, EliteAffixCount (LootService: more / better drops), EliteHome.
--
-- Running. One Heartbeat scheduler at STEP seconds drives every elite: an affix fires on its jittered cooldown while
-- the mob has a target (MobService.EliteView: nobody while it idles, walks home or the target hides in a safe zone).
-- Every hazard is telegraphed: a "Telegraph" TrialEvent (TelegraphController draws the filling floor shape, Danger
-- "Elite") and an "EliteEvent" for EliteFx's own marker (ice orb, falling shell, beam, wall dust), then damage lands
-- through CombatService.ApplyDamage / ApplyStatus. Pending detonations, pools, beams and walls are lists ticked by the
-- same scheduler (no thread per mob per affix). Walls are anchored collidable Parts in Workspace.EliteHazards (pooled).
-- A dead / despawned elite stops firing; hazards already on the ground finish (their source then counts as dead:
-- environmental damage, like MobService's molten eruption).
--
-- RemoteEvent ReplicatedStorage.Remotes.EliteEvent (server -> nearby clients, within AUDIENCE studs):
--   "Orb"    { Position, Radius, At, Delay }                         Frozen: an ice orb that bursts at At + Delay
--   "Mortar" { From, To, Radius, At, Delay }                         a shell lobbed From -> To, landing at At + Delay
--   "Pool"   { Position, Radius, At, Warn, Duration }                Plagued: a poison pool from At + Warn for Duration
--   "Beam"   { Id, Center, Angle0, Speed (rad/s), Length, Width, At, Duration }   Arcane: angle = Angle0 + Speed x (t - At)
--   "BeamEnd"{ Id }                                                  the beam's elite died: drop it now
--   "Wall"   { Center, Along, Length, Height, At, Duration }         Waller: walls rise at At (dust)
--   "Blink"  { From, To }                                            Teleporter
--   "Burst"  { Position, Radius, Kind = "Frozen"|"Mortar"|"Frostnova" }  a detonation landed
--   "Orbit"  { Id, Model, Count, Radius, Angle0, Speed (rad/s), At, Duration }  Orbiter: orb k at Angle0 + 2pi k / Count +
--            Speed x (t - At), Radius studs round the elite's root (it follows the elite)
--   "OrbitEnd" { Id }                                                the orbiter died
--   "Reflect"{ Model, Target }                                       Reflecting: a hit bounced back (spark from shell)
-- Model attributes (2026-12-18): EliteReflectAt / EliteReflectUntil (server time the mirror shell rises / falls; the
-- shimmer shows from when it's set), and a "MobTether" ObjectValue (Kind "Link") from a Linked elite to its partner
-- (Controllers/Trials/MobRoleFx draws the chain).
--
-- API: EliteService.Start(); EliteService.RollCampElite(camp, level, campChance) -> base?;
--      EliteService.IsElite(model) -> boolean; EliteService.AffixesOf(model) -> { string }
-- Debug (ServerStorage.DebugCommand:Invoke): ("SpawnElite", playerName?, affixes?) e.g.
--      DebugCommand:Invoke("SpawnElite", nil, "Frozen,Mortar,Vampiric") (random affixes when nil); ("EliteList")

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local CombatTypes = require(Shared:WaitForChild("CombatTypes"))
local EliteAffixes = require(Shared:WaitForChild("Online"):WaitForChild("EliteAffixes"))

local Services = script.Parent.Parent
local CombatService = require(Services:WaitForChild("CombatService"))
local CharacterStateService = require(Services:WaitForChild("CharacterStateService"))

local Status = CombatTypes.Status
local Defs = EliteAffixes.Defs

local EliteService = {}

local STEP = 0.1 -- scheduler tick (s)
local AUDIENCE = 260 -- studs: who hears an elite's events
local MOB_TEAM = "Mobs"
local RETRY = 0.6 -- an affix whose conditions failed tries again this soon
local TELEGRAPH_BASE = 2 ^ 30 -- telegraph ids far above MobService's counter
local DEBUG_MOB = "sand_wraith"

type Elite = {
	Model: Model,
	Root: BasePart,
	Base: string,
	Affixes: { string },
	Run: { string }, -- the ones this service drives
	Next: { [string]: number },
	Level: number,
	Basic: number, -- the mob's Basic attack damage (before multipliers)
	FloorY: number,
	Home: Vector3,
	ZoneId: string?,
	BeamId: number?,
	-- 2026-12-18 affixes
	Linked: boolean?,
	LinkRetryAt: number?,
	Partner: Model?, -- Linked
	LinkLastHit: { [Model]: number }?,
	ReflectFrom: number?, -- os.clock() window (Reflecting)
	ReflectUntil: number?,
	ReflectFxAt: number?,
	OrbitId: number?,
}

type Pending = {
	At: number,
	Kind: string, -- "Frozen" | "Mortar" | "Plague" | "Wall"
	Position: Vector3,
	Radius: number,
	Damage: number,
	Source: Model,
	Freeze: number?,
	Duration: number?,
	Tick: number?,
	Along: Vector3?,
	Length: number?,
	Height: number?,
	Thickness: number?,
	Color: Color3?,
	ZoneId: string?,
	Inner: number?, -- Frostnova's outer wave: a ring from Inner to Radius
	Slow: number?,
}

type Hazard = {
	Kind: string, -- "Pool" | "Beam" | "Wall"
	EndsAt: number,
	Source: Model,
	Position: Vector3,
	Radius: number?,
	Damage: number?,
	Tick: number?,
	NextTick: number?,
	Angle0: number?,
	Speed: number?,
	StartAt: number?,
	Length: number?,
	Width: number?,
	HitEvery: number?,
	LastHit: { [Model]: number }?,
	Id: number?,
	Parts: { BasePart }?,
	Count: number?, -- Orbit
	OrbRadius: number?,
}

local elites: { [Model]: Elite } = {}
local linkedTo: { [Model]: Model } = {} -- a Linked elite's partner -> the elite (and the elite -> its partner)
local pending: { Pending } = {}
local hazards: { Hazard } = {}
local pity: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any
local wallPool: { BasePart } = {}
local rng = Random.new()
local started = false
local telegraphCount = 0
local beamCount = 0
local eliteRemote: RemoteEvent? = nil
local hazardFolder: Folder? = nil
local accumulator = 0

----------------------------------------------------------------------------------------------------
-- Lazy services (shared modules that may load after this one)
----------------------------------------------------------------------------------------------------

local function lazy(find: () -> Instance?): () -> any
	local cached: any = nil
	return function()
		if cached then
			return cached
		end
		local instance = find()
		if instance and instance:IsA("ModuleScript") then
			local ok, result = pcall(require, instance)
			if ok and type(result) == "table" then
				cached = result
			end
		end
		return cached
	end
end

local mobService = lazy(function()
	local trials = Services:FindFirstChild("Trials")
	return trials and trials:FindFirstChild("MobService")
end)
local mobsData = lazy(function()
	local trials = Shared:FindFirstChild("Trials")
	return trials and trials:FindFirstChild("Mobs")
end)
local worldService = lazy(function()
	return script.Parent:FindFirstChild("WorldService")
end)
local leveling = lazy(function()
	return Shared.Online:FindFirstChild("Leveling")
end)
local trainingService = lazy(function()
	return Services:FindFirstChild("TrainingService")
end)

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function unitFlat(v: Vector3, fallback: Vector3): Vector3
	local f = flat(v)
	return if f.Magnitude > 1e-3 then f.Unit else fallback
end

local function jitter(seconds: number): number
	return seconds * rng:NextNumber(0.8, 1.2)
end

local function alive(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil and CombatService.IsAlive(model)
end

local function inSafeZone(position: Vector3, zoneId: string?): boolean
	local world = worldService()
	if world and type(world.InSafeZone) == "function" then
		local ok, safe = pcall(world.InSafeZone, position, zoneId)
		return ok and safe == true
	end
	return false
end

local function distanceToSegment(point: Vector3, a: Vector3, b: Vector3): number
	local p, s, e = flat(point), flat(a), flat(b)
	local ab = e - s
	local lengthSq = ab:Dot(ab)
	local t = if lengthSq > 1e-6 then math.clamp((p - s):Dot(ab) / lengthSq, 0, 1) else 0
	return (p - (s + ab * t)).Magnitude
end

-- Living non-mob combatants (players, bots, companions) the test accepts.
local victimList: { Model } = {}
local function victims(test: (Vector3, number) -> boolean): { Model }
	table.clear(victimList)
	local hitbox = Config.Combat.HitboxRadius
	for model, record in CombatService.GetCombatants() do
		if record.Alive and record.TeamId ~= MOB_TEAM and model:GetAttribute("Objective") ~= true
			and test(record.Root.Position, hitbox)
		then
			table.insert(victimList, model)
		end
	end
	return victimList
end

local function hurt(target: Model, amount: number, source: Model?, abilityId: string)
	CombatService.ApplyDamage({
		Target = target,
		Amount = amount,
		Source = if alive(source) then source else nil,
		AbilityId = abilityId,
		DamageType = CombatTypes.DamageType.Magic,
	})
end

----------------------------------------------------------------------------------------------------
-- Remotes
----------------------------------------------------------------------------------------------------

local audienceList: { Player } = {}
local function audience(position: Vector3): { Player }
	table.clear(audienceList)
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and (root.Position - position).Magnitude <= AUDIENCE then
			table.insert(audienceList, player)
		end
	end
	return audienceList
end

local function fire(kind: string, position: Vector3, data: { [string]: any })
	local remote = eliteRemote
	if not remote then
		return
	end
	for _, player in audience(position) do
		remote:FireClient(player, kind, data)
	end
end

local function telegraph(data: { [string]: any })
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	if not remote or not remote:IsA("RemoteEvent") then
		return
	end
	telegraphCount += 1
	data.Id = TELEGRAPH_BASE + telegraphCount
	data.Danger = "Elite"
	data.At = serverNow()
	data.Direction = data.Direction or Vector3.new(0, 0, -1)
	for _, player in audience(data.Position) do
		remote:FireClient(player, "Telegraph", data)
	end
end

----------------------------------------------------------------------------------------------------
-- Affix behaviours (each returns true when it fired)
----------------------------------------------------------------------------------------------------

local function floorAt(elite: Elite, p: Vector3): Vector3
	return Vector3.new(p.X, elite.FloorY, p.Z)
end

local function damageOf(elite: Elite, mult: number, scale: number): number
	return elite.Basic * mult * scale
end

-- Count spots round `center`: the first on it, the rest scattered within `spread`.
local spotList: { Vector3 } = {}
local function scatter(elite: Elite, center: Vector3, count: number, spread: number): { Vector3 }
	table.clear(spotList)
	table.insert(spotList, floorAt(elite, center))
	for _ = 2, count do
		local angle = rng:NextNumber(0, math.pi * 2)
		local distance = rng:NextNumber(spread * 0.4, spread)
		table.insert(spotList, floorAt(elite, center + Vector3.new(math.cos(angle) * distance, 0, math.sin(angle) * distance)))
	end
	return spotList
end

local behaviours: { [string]: (Elite, Model, Vector3, number, number) -> boolean } = {}

behaviours.Frozen = function(elite, _target, targetPos, mult, now)
	local def = Defs.Frozen
	local count = if elite.Level >= EliteAffixes.HighLevel then def.CountHigh else def.Count
	for _, spot in scatter(elite, targetPos, count, def.Spread) do
		if not inSafeZone(spot, elite.ZoneId) then
			telegraph({ Shape = "Circle", Position = spot, Radius = def.Radius, Duration = def.Delay })
			fire("Orb", spot, { Position = spot, Radius = def.Radius, At = serverNow(), Delay = def.Delay })
			table.insert(pending, {
				At = now + def.Delay, Kind = "Frozen", Position = spot, Radius = def.Radius,
				Damage = damageOf(elite, mult, def.DamageScale), Source = elite.Model, Freeze = def.Freeze,
			})
		end
	end
	return true
end

behaviours.Mortar = function(elite, _target, targetPos, mult, now)
	local def = Defs.Mortar
	local from = elite.Root.Position
	if flat(targetPos - from).Magnitude < def.MinRange then
		return false
	end
	local count = if elite.Level >= EliteAffixes.HighLevel then def.CountHigh else def.Count
	local launch = from + Vector3.new(0, elite.Root.Size.Y * 0.5, 0)
	for i, spot in scatter(elite, targetPos, count, def.Spread) do
		if not inSafeZone(spot, elite.ZoneId) then
			local delay = def.Delay + (i - 1) * def.Stagger
			telegraph({ Shape = "Circle", Position = spot, Radius = def.Radius, Duration = delay })
			fire("Mortar", spot, { From = launch, To = spot, Radius = def.Radius, At = serverNow(), Delay = delay })
			table.insert(pending, {
				At = now + delay, Kind = "Mortar", Position = spot, Radius = def.Radius,
				Damage = damageOf(elite, mult, def.DamageScale), Source = elite.Model,
			})
		end
	end
	return true
end

behaviours.Plagued = function(elite, _target, targetPos, mult, now)
	local def = Defs.Plagued
	local spot = floorAt(elite, targetPos)
	if inSafeZone(spot, elite.ZoneId) then
		return false
	end
	telegraph({ Shape = "Circle", Position = spot, Radius = def.Radius, Duration = def.Warn })
	fire("Pool", spot, { Position = spot, Radius = def.Radius, At = serverNow(), Warn = def.Warn, Duration = def.Duration })
	table.insert(pending, {
		At = now + def.Warn, Kind = "Plague", Position = spot, Radius = def.Radius,
		Damage = damageOf(elite, mult, def.DamageScale), Source = elite.Model, Duration = def.Duration, Tick = def.Tick,
	})
	return true
end

behaviours.Shielding = function(elite, _target, _targetPos, _mult, _now)
	local def = Defs.Shielding
	local model = elite.Model
	CharacterStateService.Apply(model, Status.Invulnerable, def.Duration)
	model:SetAttribute("EliteBubbleUntil", serverNow() + def.Duration)
	return true
end

local blinkParams = RaycastParams.new()
blinkParams.FilterType = Enum.RaycastFilterType.Exclude
blinkParams.IgnoreWater = true
local blinkFilter: { Instance } = {}

behaviours.Teleporter = function(elite, target, targetPos, _mult, _now)
	local def = Defs.Teleporter
	local model, root = elite.Model, elite.Root
	local state = model:GetAttribute("MobState")
	if state ~= nil and state ~= "Idle" and state ~= "Move" then
		return false -- mid attack: its telegraph is locked where it stands
	end
	local from = root.Position
	local offset = flat(targetPos - from)
	local distance = offset.Magnitude
	if distance < def.MinRange or distance > def.MaxRange then
		return false
	end
	if flat(targetPos - elite.Home).Magnitude > def.MaxRange + 20 then
		return false -- prey far from its camp: no blinking out of its leash
	end
	local direction = offset.Unit
	local to = Vector3.new(targetPos.X, from.Y, targetPos.Z) - direction * def.Offset
	if inSafeZone(to, elite.ZoneId) then
		return false
	end
	-- no blinking through walls
	table.clear(blinkFilter)
	local folder = model.Parent
	if folder then
		table.insert(blinkFilter, folder)
	end
	if hazardFolder then
		table.insert(blinkFilter, hazardFolder)
	end
	table.insert(blinkFilter, target)
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(blinkFilter, player.Character)
		end
	end
	blinkParams.FilterDescendantsInstances = blinkFilter
	if workspace:Raycast(from, to - from, blinkParams) then
		return false
	end
	root.CFrame = CFrame.lookAt(to, Vector3.new(targetPos.X, to.Y, targetPos.Z)) -- MobService adopts the move
	fire("Blink", to, { From = floorAt(elite, from), To = floorAt(elite, to) })
	return true
end

behaviours.Arcane = function(elite, _target, targetPos, mult, now)
	local def = Defs.Arcane
	if elite.BeamId then
		return false -- one sentry at a time
	end
	local center = floorAt(elite, elite.Root.Position)
	local direction = unitFlat(targetPos - center, Vector3.new(0, 0, -1))
	local angle0 = math.atan2(direction.Z, direction.X)
	local speed = math.rad(def.Speed) * (if rng:NextNumber() < 0.5 then -1 else 1)
	telegraph({ Shape = "Line", Position = center, Direction = direction, Length = def.Length, Width = def.Width, Duration = def.Warn })
	beamCount += 1
	local id = beamCount
	local startAt = now + def.Warn
	table.insert(hazards, {
		Kind = "Beam", Id = id, Source = elite.Model, Position = center, Angle0 = angle0, Speed = speed,
		StartAt = startAt, EndsAt = startAt + def.Duration, Length = def.Length, Width = def.Width,
		Damage = damageOf(elite, mult, def.DamageScale), HitEvery = def.HitEvery, LastHit = {},
	})
	elite.BeamId = id
	fire("Beam", center, {
		Id = id, Center = center, Angle0 = angle0, Speed = speed, Length = def.Length, Width = def.Width,
		At = serverNow() + def.Warn, Duration = def.Duration,
	})
	return true
end

behaviours.Waller = function(elite, _target, targetPos, _mult, now)
	local def = Defs.Waller
	local from = elite.Root.Position
	local direction = unitFlat(targetPos - from, Vector3.new(0, 0, -1))
	local center = floorAt(elite, targetPos + direction * def.Behind)
	if inSafeZone(center, elite.ZoneId) then
		return false
	end
	local along = Vector3.new(-direction.Z, 0, direction.X)
	telegraph({
		Shape = "Line", Position = center - along * (def.Length / 2), Direction = along, Length = def.Length,
		Width = def.Thickness + 0.6, Duration = def.Warn,
	})
	table.insert(pending, {
		At = now + def.Warn, Kind = "Wall", Position = center, Radius = 0, Damage = 0, Source = elite.Model,
		Along = along, Length = def.Length, Height = def.Height, Thickness = def.Thickness, Duration = def.Duration,
		Color = def.Color, ZoneId = elite.ZoneId,
	})
	fire("Wall", center, {
		Center = center, Along = along, Length = def.Length, Height = def.Height, At = serverNow() + def.Warn,
		Duration = def.Duration,
	})
	return true
end

-- 2026-12-18 affixes (ONLINE.md "Deeper combat")

behaviours.Frostnova = function(elite, _target, targetPos, mult, now)
	local def = Defs.Frostnova
	local center = floorAt(elite, elite.Root.Position)
	if flat(targetPos - center).Magnitude > def.Outer + 6 or inSafeZone(center, elite.ZoneId) then
		return false -- its prey is out of reach of both waves: save it
	end
	local damage = damageOf(elite, mult, def.DamageScale)
	telegraph({ Shape = "Circle", Position = center, Radius = def.Inner, Duration = def.Warn })
	telegraph({ Shape = "Ring", Position = center, Radius = def.Outer, Width = def.Outer - def.Inner, Duration = def.Warn + def.Gap })
	table.insert(pending, {
		At = now + def.Warn, Kind = "Frostnova", Position = center, Radius = def.Inner, Damage = damage,
		Source = elite.Model, Slow = def.Slow,
	})
	table.insert(pending, {
		At = now + def.Warn + def.Gap, Kind = "Frostnova", Position = center, Radius = def.Outer, Inner = def.Inner,
		Damage = damage, Source = elite.Model, Slow = def.Slow,
	})
	return true
end

behaviours.Reflecting = function(elite, _target, _targetPos, _mult, now)
	local def = Defs.Reflecting
	elite.ReflectFrom = now + def.Warn
	elite.ReflectUntil = now + def.Warn + def.Duration
	local server = serverNow()
	elite.Model:SetAttribute("EliteReflectAt", server + def.Warn)
	elite.Model:SetAttribute("EliteReflectUntil", server + def.Warn + def.Duration)
	return true
end

local orbitCount = 0
behaviours.Orbiter = function(elite, _target, targetPos, mult, now)
	local def = Defs.Orbiter
	if elite.OrbitId then
		return false
	end
	local center = floorAt(elite, elite.Root.Position)
	if flat(targetPos - center).Magnitude > def.Radius + 14 then
		return false
	end
	local count = if elite.Level >= EliteAffixes.HighLevel then def.CountHigh else def.Count
	telegraph({ Shape = "Ring", Position = center, Radius = def.Radius + def.OrbRadius, Width = def.OrbRadius * 2, Duration = def.Warn })
	orbitCount += 1
	local id = orbitCount
	local angle0 = rng:NextNumber(0, math.pi * 2)
	local speed = math.rad(def.Speed) * (if rng:NextNumber() < 0.5 then -1 else 1)
	table.insert(hazards, {
		Kind = "Orbit", Id = id, Source = elite.Model, Position = center, Angle0 = angle0, Speed = speed,
		StartAt = now + def.Warn, EndsAt = now + def.Warn + def.Duration, Length = def.Radius, Count = count,
		OrbRadius = def.OrbRadius, Damage = damageOf(elite, mult, def.DamageScale), HitEvery = def.HitEvery, LastHit = {},
	})
	elite.OrbitId = id
	fire("Orbit", center, {
		Id = id, Model = elite.Model, Count = count, Radius = def.Radius, Angle0 = angle0, Speed = speed,
		At = serverNow() + def.Warn, Duration = def.Duration,
	})
	return true
end

-- Linked: the chain burns whoever stands across it (run every tick while both live; not a cooldown affix).
local function tickLink(elite: Elite, mult: number, now: number)
	local partner = elite.Partner
	if not partner then
		return
	end
	if not alive(partner) then
		elite.Partner = nil
		linkedTo[partner] = nil
		linkedTo[elite.Model] = nil
		local tether = elite.Model:FindFirstChild("MobTether")
		if tether then
			tether:Destroy()
		end
		return
	end
	local root = partner.PrimaryPart or partner:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return
	end
	local def = Defs.Linked
	local a, b = elite.Root.Position, root.Position
	local lastHit = elite.LinkLastHit or {}
	elite.LinkLastHit = lastHit
	for _, target in table.clone(victims(function(position, hitbox)
		return distanceToSegment(position, a, b) <= def.Width / 2 + hitbox * 0.5
	end)) do
		if now >= (lastHit[target] or 0) + def.HitEvery then
			lastHit[target] = now
			hurt(target, damageOf(elite, mult, def.DamageScale), elite.Model, "EliteLinked")
		end
	end
end

-- Linked partner: the nearest living non-boss mob of its camp (else any) within Range, not already linked.
local function linkPartner(elite: Elite)
	local def = Defs.Linked
	local folder = elite.Model.Parent
	if not folder then
		return
	end
	local camp = elite.Model:GetAttribute("Camp")
	local best, bestScore = nil, math.huge
	for _, other in folder:GetChildren() do
		if other ~= elite.Model and other:IsA("Model") and other:GetAttribute("Boss") ~= true and not linkedTo[other]
			and other:GetAttribute("Anchored") ~= true and alive(other)
		then
			local root = other.PrimaryPart
			if root then
				local d = flat(root.Position - elite.Root.Position).Magnitude
				local score = d + (if camp ~= nil and other:GetAttribute("Camp") == camp then 0 else 25)
				if d <= def.Range and score < bestScore then
					best, bestScore = other, score
				end
			end
		end
	end
	if best then
		elite.Partner = best
		linkedTo[best] = elite.Model
		linkedTo[elite.Model] = best
		local tether = Instance.new("ObjectValue")
		tether.Name = "MobTether"
		tether.Value = best
		tether:SetAttribute("Kind", "Link")
		tether.Parent = elite.Model
	end
end

-- DamageFilter (CombatService.DamageFilters): Linked splits a hit between the pair; Reflecting throws a share back.
local reflecting = false
local function eliteDamageFilter(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or abilityId == "EliteLinkShare" or abilityId == "EliteReflect" then
		return amount
	end
	local other = linkedTo[target]
	if other and alive(other) and alive(target) then
		local share = amount * Defs.Linked.Share
		amount -= share
		task.defer(function()
			if alive(other) then
				CombatService.ApplyDamage({
					Target = other,
					Amount = share,
					Source = if source and alive(source) then source else nil,
					AbilityId = "EliteLinkShare",
				})
			end
		end)
	end
	local elite = elites[target]
	if elite and elite.ReflectUntil and source and source ~= target and not reflecting
		and source:GetAttribute("IsMob") ~= true
	then
		local now = os.clock()
		if now >= (elite.ReflectFrom or 0) and now < elite.ReflectUntil and alive(source) then
			local def = Defs.Reflecting
			local cap = (tonumber(source:GetAttribute("MaxHealth")) or 100) * def.MaxPct
			reflecting = true
			pcall(hurt, source, math.min(amount * def.Reflect, cap), target, "EliteReflect")
			reflecting = false
			if now >= (elite.ReflectFxAt or 0) then
				elite.ReflectFxAt = now + 0.25
				fire("Reflect", elite.Root.Position, { Model = target, Target = source })
			end
		end
	end
	return amount
end

----------------------------------------------------------------------------------------------------
-- Pending detonations and lasting hazards
----------------------------------------------------------------------------------------------------

local function takeWallPart(): BasePart
	local part = table.remove(wallPool)
	if part then
		return part
	end
	local p = Instance.new("Part")
	p.Name = "EliteWall"
	p.Anchored = true
	p.CanCollide = true
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = true
	p.Material = Enum.Material.Slate
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

local function raiseWall(item: Pending, now: number)
	local along = item.Along :: Vector3
	local length = item.Length :: number
	local height = item.Height :: number
	local thickness = item.Thickness :: number
	local segments = 3
	local segment = length / segments
	local parts = {}
	local hitbox = Config.Combat.HitboxRadius
	for i = 1, segments do
		local offset = (i - (segments + 1) / 2) * segment
		local mid = item.Position + along * offset
		local a, b = mid - along * (segment / 2), mid + along * (segment / 2)
		local blocked = false
		-- never close a wall on someone (they would be shoved or stuck): that segment stays down
		for _, record in CombatService.GetCombatants() do
			if record.Alive and record.TeamId ~= MOB_TEAM
				and distanceToSegment(record.Root.Position, a, b) <= thickness / 2 + hitbox + 0.5
			then
				blocked = true
				break
			end
		end
		if not blocked and not inSafeZone(mid, item.ZoneId) then
			local part = takeWallPart()
			part.Size = Vector3.new(segment - 0.2, height, thickness)
			part.Color = item.Color or Color3.fromRGB(196, 170, 120)
			local position = mid + Vector3.new(0, height / 2, 0)
			part.CFrame = CFrame.fromMatrix(position, along, Vector3.yAxis)
			part.Parent = hazardFolder
			table.insert(parts, part)
		end
	end
	if #parts > 0 then
		table.insert(hazards, {
			Kind = "Wall", Source = item.Source, Position = item.Position, EndsAt = now + (item.Duration or 5), Parts = parts,
		})
	end
end

local function resolve(item: Pending, now: number)
	local kind = item.Kind
	if kind == "Frozen" or kind == "Mortar" then
		local origin, radius = item.Position, item.Radius
		local list = victims(function(position, hitbox)
			return flat(position - origin).Magnitude <= radius + hitbox * 0.5
		end)
		local source: Model? = if alive(item.Source) then item.Source else nil
		for _, target in table.clone(list) do
			hurt(target, item.Damage, source, if kind == "Frozen" then "EliteFrozen" else "EliteMortar")
			if item.Freeze and CombatService.IsAlive(target) then
				CombatService.ApplyStatus(source, target, Status.Frozen, item.Freeze)
			end
		end
		fire("Burst", origin, { Position = origin, Radius = radius, Kind = kind })
	elseif kind == "Frostnova" then
		local origin, radius, inner = item.Position, item.Radius, item.Inner or 0
		local source: Model? = if alive(item.Source) then item.Source else nil
		for _, target in table.clone(victims(function(position, hitbox)
			local d = flat(position - origin).Magnitude
			return d <= radius + hitbox * 0.5 and d >= inner - hitbox * 0.5
		end)) do
			hurt(target, item.Damage, source, "EliteFrostnova")
			if item.Slow and CombatService.IsAlive(target) then
				CombatService.ApplyStatus(source, target, Status.Slowed, item.Slow)
			end
		end
		fire("Burst", origin, { Position = origin, Radius = radius, Inner = inner, Kind = "Frostnova" })
	elseif kind == "Plague" then
		table.insert(hazards, {
			Kind = "Pool", Source = item.Source, Position = item.Position, Radius = item.Radius, Damage = item.Damage,
			Tick = item.Tick, NextTick = now, EndsAt = now + (item.Duration or 6),
		})
	elseif kind == "Wall" then
		raiseWall(item, now)
	end
end

local function endHazard(hazard: Hazard)
	if hazard.Kind == "Wall" then
		for _, part in hazard.Parts or {} do
			part.Parent = nil
			table.insert(wallPool, part)
		end
	elseif hazard.Kind == "Beam" then
		local elite = elites[hazard.Source]
		if elite and elite.BeamId == hazard.Id then
			elite.BeamId = nil
		end
	elseif hazard.Kind == "Orbit" then
		local elite = elites[hazard.Source]
		if elite and elite.OrbitId == hazard.Id then
			elite.OrbitId = nil
		end
	end
end

local function tickHazard(hazard: Hazard, now: number)
	local kind = hazard.Kind
	if kind == "Pool" then
		if now >= (hazard.NextTick :: number) then
			hazard.NextTick = now + (hazard.Tick or 0.5)
			local origin, radius = hazard.Position, hazard.Radius :: number
			for _, target in table.clone(victims(function(position, hitbox)
				return flat(position - origin).Magnitude <= radius + hitbox * 0.5
			end)) do
				hurt(target, hazard.Damage :: number, hazard.Source, "ElitePlague")
			end
		end
	elseif kind == "Orbit" then
		if not alive(hazard.Source) then
			hazard.EndsAt = now
			fire("OrbitEnd", hazard.Position, { Id = hazard.Id })
			return
		end
		local startAt = hazard.StartAt :: number
		if now < startAt then
			return
		end
		local root = hazard.Source.PrimaryPart
		local center = if root then root.Position else hazard.Position
		local count = hazard.Count or 3
		local orbRadius = hazard.OrbRadius or 2
		local lastHit = hazard.LastHit :: { [Model]: number }
		local every = hazard.HitEvery :: number
		local base = (hazard.Angle0 :: number) + (hazard.Speed :: number) * (now - startAt)
		for k = 0, count - 1 do
			local a = base + k * math.pi * 2 / count
			local orb = center + Vector3.new(math.cos(a), 0, math.sin(a)) * (hazard.Length :: number)
			for _, target in table.clone(victims(function(position, hitbox)
				return flat(position - orb).Magnitude <= orbRadius + hitbox * 0.5
			end)) do
				if now >= (lastHit[target] or 0) + every then
					lastHit[target] = now
					hurt(target, hazard.Damage :: number, hazard.Source, "EliteOrbiter")
				end
			end
		end
	elseif kind == "Beam" then
		if not alive(hazard.Source) then
			hazard.EndsAt = now
			fire("BeamEnd", hazard.Position, { Id = hazard.Id })
			return
		end
		local startAt = hazard.StartAt :: number
		if now < startAt then
			return
		end
		local angle = (hazard.Angle0 :: number) + (hazard.Speed :: number) * (now - startAt)
		local tip = hazard.Position + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (hazard.Length :: number)
		local half = (hazard.Width :: number) / 2
		local lastHit = hazard.LastHit :: { [Model]: number }
		local every = hazard.HitEvery :: number
		for _, target in table.clone(victims(function(position, hitbox)
			return distanceToSegment(position, hazard.Position, tip) <= half + hitbox * 0.5
		end)) do
			if now >= (lastHit[target] or 0) + every then
				lastHit[target] = now
				hurt(target, hazard.Damage :: number, hazard.Source, "EliteArcane")
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Rolling and decorating
----------------------------------------------------------------------------------------------------

local function rollAffixes(base: string, level: number, forced: { string }?): { string }
	local list: { string } = {}
	local used: { [string]: boolean } = {}
	local mapped = EliteAffixes.ForBase(base)
	if mapped then
		table.insert(list, mapped)
		used[mapped] = true
	end
	if forced then
		for _, id in forced do
			local def = Defs[id]
			if def and not used[id] and not def.BaseOnly then
				table.insert(list, id)
				used[id] = true
			end
		end
		if #list > 0 then
			return list
		end
	end
	local count = EliteAffixes.CountFor(level, rng:NextNumber())
	local pool = {}
	for _, id in EliteAffixes.Order do
		if not used[id] and not Defs[id].BaseOnly then
			table.insert(pool, id)
		end
	end
	while #list < count and #pool > 0 do
		local id = table.remove(pool, rng:NextInteger(1, #pool)) :: string
		table.insert(list, id)
	end
	return list
end

local function basicDamage(mobId: any): number
	local data = mobsData()
	local def = data and data.Defs and data.Defs[mobId]
	local basic = def and def.Attacks and def.Attacks.Basic
	if basic and type(basic.Damage) == "number" then
		return basic.Damage
	end
	-- a mob without a Basic attack: its strongest attack's damage, else a sane default
	local best = 0
	for _, attack in (def and def.Attacks) or {} do
		if type(attack) == "table" and type(attack.Damage) == "number" then
			best = math.max(best, attack.Damage)
		end
	end
	return if best > 0 then best else 12
end

local function decorate(model: Model)
	if elites[model] or not model.Parent or model:GetAttribute("IsMob") ~= true then
		return
	end
	local base = model:GetAttribute("Elite")
	if type(base) ~= "string" or base == "" or model:GetAttribute("Boss") == true then
		return
	end
	if model:GetAttribute("World") ~= true and model:GetAttribute("OnlineRun") ~= true then
		return -- Trials and arena elites keep their Trials affix only
	end
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") or not CombatService.IsAlive(model) then
		return
	end
	local level = tonumber(model:GetAttribute("MobLevel")) or 1
	local forcedText = model:GetAttribute("EliteForce")
	local forced = if type(forcedText) == "string" then EliteAffixes.Parse(forcedText) else nil
	local list = rollAffixes(base, level, forced)
	if #list == 0 then
		return
	end

	-- extra affixes: more health (BaseMaxHealth too: HealthBarController sizes the bar by it)
	local extra = #list - 1
	if extra > 0 then
		local mult = 1 + extra * EliteAffixes.HealthPerExtra
		local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 0
		local health = tonumber(model:GetAttribute("Health")) or maxHealth
		if maxHealth > 0 then
			local newMax = math.max(math.round(maxHealth * mult), 1)
			model:SetAttribute("BaseMaxHealth", newMax)
			model:SetAttribute("MaxHealth", newMax)
			model:SetAttribute("Health", math.clamp(health / maxHealth * newMax, 1, newMax))
		end
	end

	local run = {}
	local nextAt = {}
	local now = os.clock()
	for _, id in list do
		local def = Defs[id]
		if not def.BaseOnly and def.BaseOf ~= base and not def.Passive then
			table.insert(run, id)
			nextAt[id] = now + 1.5 + rng:NextNumber(0, def.Cooldown or 5) * 0.5
		end
	end
	local zoneId = model:GetAttribute("ZoneId")
	local elite: Elite = {
		Model = model,
		Root = root,
		Base = base,
		Affixes = list,
		Run = run,
		Next = nextAt,
		Level = level,
		Basic = basicDamage(model:GetAttribute("MobId")),
		FloorY = root.Position.Y - root.Size.Y / 2,
		Home = root.Position,
		ZoneId = if type(zoneId) == "string" then zoneId else nil,
		BeamId = nil,
	}
	elites[model] = elite
	model:SetAttribute("EliteAffixes", table.concat(list, ","))
	model:SetAttribute("EliteAffixCount", #list)
	model:SetAttribute("EliteHome", root.Position)
	model.Destroying:Connect(function()
		elites[model] = nil
		local partner = linkedTo[model]
		linkedTo[model] = nil
		if partner and linkedTo[partner] == model then
			linkedTo[partner] = nil
		end
	end)
	if table.find(list, "Linked") then
		elite.Linked = true
		linkPartner(elite)
	end
end

local function onMobAdded(child: Instance)
	if child:IsA("Model") then
		task.defer(function()
			local ok, err = pcall(decorate, child :: Model)
			if not ok then
				warn("[EliteService] decorate failed:", err)
			end
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Scheduler
----------------------------------------------------------------------------------------------------

local function tickElite(elite: Elite, now: number)
	if elite.Linked and not elite.Partner and now >= (elite.LinkRetryAt or 0) then
		-- its camp-mate wasn't up yet (or died): look again every 2 s
		elite.LinkRetryAt = now + 2
		linkPartner(elite)
	end
	if #elite.Run == 0 and not elite.Partner then
		return
	end
	local mobs = mobService()
	if not mobs or type(mobs.EliteView) ~= "function" then
		return
	end
	local target, mult = mobs.EliteView(elite.Model)
	if not target or not alive(target) then
		return
	end
	local targetRoot = target.PrimaryPart or target:FindFirstChild("HumanoidRootPart")
	if not targetRoot or not targetRoot:IsA("BasePart") then
		return
	end
	local targetPos = targetRoot.Position
	if inSafeZone(targetPos, elite.ZoneId) then
		return
	end
	if CharacterStateService.Has(elite.Model, Status.Stunned) or CharacterStateService.Has(elite.Model, Status.Frozen)
		or CharacterStateService.Has(elite.Model, Status.Petrified)
	then
		return -- crowd control stops its affixes too
	end
	if elite.Partner then
		tickLink(elite, mult, now)
	end
	for _, id in elite.Run do
		if now >= (elite.Next[id] or 0) then
			local behaviour = behaviours[id]
			local ok, fired = pcall(behaviour, elite, target, targetPos, mult, now)
			if not ok then
				warn(`[EliteService] {id} failed: {fired}`)
				fired = false
			end
			elite.Next[id] = now + (if fired then jitter(Defs[id].Cooldown or 6) else RETRY)
			if fired then
				break -- one affix per tick: they never all go off on the same frame
			end
		end
	end
end

local deadList: { Model } = {}
local function step(dt: number)
	accumulator += dt
	if accumulator < STEP then
		return
	end
	accumulator = 0
	local now = os.clock()

	table.clear(deadList)
	for model, elite in elites do
		if not alive(model) then
			table.insert(deadList, model)
		else
			tickElite(elite, now)
		end
	end
	for _, model in deadList do
		elites[model] = nil
	end

	local i = 1
	while i <= #pending do
		local item = pending[i]
		if now >= item.At then
			pending[i] = pending[#pending]
			pending[#pending] = nil
			local ok, err = pcall(resolve, item, now)
			if not ok then
				warn("[EliteService] resolve failed:", err)
			end
		else
			i += 1
		end
	end

	i = 1
	while i <= #hazards do
		local hazard = hazards[i]
		if now >= hazard.EndsAt then
			hazards[i] = hazards[#hazards]
			hazards[#hazards] = nil
			endHazard(hazard)
		else
			local ok, err = pcall(tickHazard, hazard, now)
			if not ok then
				warn("[EliteService] hazard failed:", err)
				hazard.EndsAt = now
			end
			i += 1
		end
	end
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

-- WorldService camp spawns: a MobService base for an elite, or nil. campChance = the camp's EliteChance.
function EliteService.RollCampElite(camp: any, level: number, campChance: number): string?
	local chance = math.max(tonumber(campChance) or 0, EliteAffixes.ChanceFloor(tonumber(level) or 1))
	if chance <= 0 then
		return nil
	end
	local key = camp or "none"
	local since = pity[key] or 0
	if rng:NextNumber() < chance or since >= math.ceil(EliteAffixes.Pity / chance) then
		pity[key] = 0
		return EliteAffixes.Bases[rng:NextInteger(1, #EliteAffixes.Bases)]
	end
	pity[key] = since + 1
	return nil
end

function EliteService.IsElite(model: Model?): boolean
	return model ~= nil and elites[model] ~= nil
end

function EliteService.AffixesOf(model: Model?): { string }
	local elite = model and elites[model]
	return if elite then table.clone(elite.Affixes) else {}
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function findPlayer(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

-- SpawnElite(playerName?, affixes?): an elite next to the player with those affixes ("Frozen,Mortar,Vampiric"; random
-- when empty). Molten / Vampiric / Fast pick its MobService base (only one of them can be real at once).
local function spawnElite(affixText: string?, playerName: string?): any
	local player = findPlayer(playerName)
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not player or not root or not root:IsA("BasePart") then
		return "no player character"
	end
	local mobs, data = mobService(), mobsData()
	if not mobs or not data then
		return "MobService / Mobs not available"
	end
	local world = worldService()
	local zoneId = if world and type(world.ZoneOf) == "function" then world.ZoneOf(player) else nil
	local zone = if world and zoneId and type(world.GetZone) == "function" then world.GetZone(zoneId) else nil

	local requested = EliteAffixes.Parse(affixText)
	local base = "Champion"
	local extras = {}
	local dropped = {}
	for _, id in requested do
		local def = Defs[id]
		if def.BaseOnly then
			if base == "Champion" then
				base = def.BaseOf
			else
				table.insert(dropped, id)
			end
		else
			table.insert(extras, id)
		end
	end
	if #requested == 0 then
		base = EliteAffixes.Bases[rng:NextInteger(1, #EliteAffixes.Bases)]
	end

	-- a mob of the zone (its first camp's first mob), at a level near the player's
	local mobId = DEBUG_MOB
	local level = tonumber(player:GetAttribute("OnlineLevel")) or 10
	if zone and zone.CampList and zone.CampList[1] then
		local camp = zone.CampList[1]
		local entries = camp.Def and camp.Def.Mobs
		if type(entries) == "table" and entries[1] and data.Defs[entries[1][1]] then
			mobId = entries[1][1]
		end
	end
	local healthMult, damageMult = 1, 1
	local lev = leveling()
	if lev and type(lev.MobHealthMult) == "function" and type(lev.MobDamageMult) == "function" then
		local okH, h = pcall(lev.MobHealthMult, level, mobId)
		local okD, d = pcall(lev.MobDamageMult, level, mobId)
		healthMult = if okH and type(h) == "number" then h else 1
		damageMult = if okD and type(d) == "number" then d else 1
	end
	local look = root.CFrame.LookVector
	local at = root.Position + Vector3.new(look.X, 0, look.Z).Unit * 14
	local ok, model = pcall(mobs.Spawn, mobId, at, {
		Region = zone and zone.Region or nil,
		Level = level,
		World = true,
		Leash = { Center = at, Radius = 70 },
		SafeZones = zone and zone.SafeZones or nil,
		HealthMult = healthMult,
		DamageMult = damageMult,
		Elite = base,
	})
	if not ok or typeof(model) ~= "Instance" then
		return `spawn failed: {model}`
	end
	if #extras > 0 then
		model:SetAttribute("EliteForce", table.concat(extras, ","))
	end
	if zoneId then
		model:SetAttribute("ZoneId", zoneId)
	end
	model:SetAttribute("EliteDebug", true)
	local note = if #dropped > 0 then ` (dropped {table.concat(dropped, ",")}: one MobService base at a time)` else ""
	return `spawned {mobId} Lv {level} base {base} extras {table.concat(extras, ",")}{note}`
end

-- SpawnPack(playerName?, mobIds, level?, eliteAffixes?): a world pack of those mobs ("golem,mummified_priest,anubite_jackal")
-- 22 studs ahead of the player at `level` (default the player's), one shared camp; the first one an elite with
-- `eliteAffixes` when given. For testing pack roles (ONLINE.md "Deeper combat").
local function spawnPack(playerName: string?, mobText: string?, level: number?, affixText: string?): any
	local player = findPlayer(playerName)
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not player or not root or not root:IsA("BasePart") then
		return "no player character"
	end
	local mobs, data = mobService(), mobsData()
	if not mobs or not data then
		return "MobService / Mobs not available"
	end
	local world = worldService()
	local zoneId = if world and type(world.ZoneOf) == "function" then world.ZoneOf(player) else nil
	local zone = if world and zoneId and type(world.GetZone) == "function" then world.GetZone(zoneId) else nil
	local lv = tonumber(level) or tonumber(player:GetAttribute("OnlineLevel")) or 10
	local look = root.CFrame.LookVector
	local center = root.Position + Vector3.new(look.X, 0, look.Z).Unit * 22
	local camp = "DebugPack" .. tostring(rng:NextInteger(1, 1e6))
	local spawned = {}
	local index = 0
	for mobId in string.gmatch(mobText or "golem,mummified_priest,anubite_jackal,sand_wraith", "[^,%s]+") do
		if data.Defs[mobId] then
			index += 1
			local angle = index * 2.4
			local at = center + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (3 + index * 1.5)
			local healthMult, damageMult = 1, 1
			local lev = leveling()
			if lev and type(lev.MobHealthMult) == "function" then
				healthMult = lev.MobHealthMult(lv, mobId)
				damageMult = lev.MobDamageMult(lv, mobId)
			end
			local elite = if index == 1 and affixText and affixText ~= "" then "Champion" else nil
			local ok, model = pcall(mobs.Spawn, mobId, at, {
				Region = zone and zone.Region or nil, Level = lv, World = true,
				Leash = { Center = center, Radius = 70 }, SafeZones = zone and zone.SafeZones or nil,
				HealthMult = healthMult, DamageMult = damageMult, Elite = elite,
			})
			if ok and typeof(model) == "Instance" then
				model:SetAttribute("Camp", camp)
				if zoneId then
					model:SetAttribute("ZoneId", zoneId)
				end
				if elite then
					model:SetAttribute("EliteForce", affixText)
					model:SetAttribute("EliteDebug", true)
				end
				table.insert(spawned, `{mobId}({data.Defs[mobId].PackRole or "-"})`)
			else
				table.insert(spawned, `{mobId}: {model}`)
			end
		else
			table.insert(spawned, `unknown {mobId}`)
		end
	end
	return `Lv {lv}: {table.concat(spawned, ", ")}`
end

-- SimFight(playerName?, mobId, level?, kind?, seconds?, affixes?): Studio balance probe (ONLINE.md "Deeper combat", kind "existing": the nearest living mobId already in the world (a zone boss as it spawns); wards are broken first.
-- balance pass). Spawns mobId ("mob" | "elite" | "boss") 12 studs ahead of the player at `level` with the world's
-- multipliers, then drives the player's own loadout like a bot (R, E, Q, Secondary, Primary: the first ready slot each
-- 0.1 s, aimed at the mob) until it dies or `seconds` (default 90) pass. The player is topped up to full whenever it
-- drops under 30% (counted as "saves"), so one run measures both sides. Returns time to kill, damage taken, the
-- player's max health and the first time it would have died.
local AbilityServiceLazy = lazy(function()
	return Services:FindFirstChild("AbilityService")
end)
local function simFight(playerName: string?, mobId: string?, level: number?, kind: string?, seconds: number?, affixText: string?): any
	local player = findPlayer(playerName)
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local abilities = AbilityServiceLazy()
	local mobs, data = mobService(), mobsData()
	if not player or not character or not root or not root:IsA("BasePart") or not abilities or not mobs or not data then
		return "no player character / services"
	end
	local id = mobId or "sand_wraith"
	if not data.Defs[id] then
		return `unknown mob {id}`
	end
	local world = worldService()
	local zoneId = if world and type(world.ZoneOf) == "function" then world.ZoneOf(player) else nil
	local zone = if world and zoneId and type(world.GetZone) == "function" then world.GetZone(zoneId) else nil
	local lv = tonumber(level) or tonumber(player:GetAttribute("OnlineLevel")) or 1
	local healthMult, damageMult = 1, 1
	local lev = leveling()
	if lev then
		healthMult, damageMult = lev.MobHealthMult(lv, id), lev.MobDamageMult(lv, id)
	end
	-- "dummy": 40x health, harmless (sustained damage); "tank": 40x health elite at full damage (damage taken per
	-- second, net of the hero's own healing and shields)
	local baseHealth = healthMult * (tonumber(data.Defs[id].Health) or 1)
	if kind == "dummy" then
		healthMult *= 40
		damageMult *= 0.001
	elseif kind == "tank" then
		healthMult *= 40
	end
	local look = root.CFrame.LookVector
	local at = root.Position + Vector3.new(look.X, 0, look.Z).Unit * 12
	local elite = if kind == "elite" or kind == "tank" then "Champion" else nil
	local ok, model
	local existing = false
	if kind == "existing" then
		-- fight the nearest living mob of that id already in the world (a zone's own world boss, as spawned)
		local best, bestD = nil, 250
		local folder = workspace:FindFirstChild("Trials") and workspace.Trials:FindFirstChild("Mobs")
		for _, candidate in (if folder then folder:GetChildren() else {}) do
			if candidate:GetAttribute("MobId") == id and alive(candidate) then
				local d = (candidate:GetPivot().Position - root.Position).Magnitude
				if d < bestD then
					best, bestD = candidate, d
				end
			end
		end
		ok, model = best ~= nil, best or "no such mob within 250 studs"
		kind = "boss"
		existing = true
	else
		ok, model = pcall(mobs.Spawn, id, at, {
			Region = zone and zone.Region or nil, Level = lv, World = true, Boss = kind == "boss" or nil,
			Leash = { Center = root.Position, Radius = 90 }, SafeZones = zone and zone.SafeZones or nil,
			HealthMult = healthMult, DamageMult = damageMult, Elite = elite,
		})
	end
	if not ok or typeof(model) ~= "Instance" then
		return `spawn failed: {model}`
	end
	if elite then
		model:SetAttribute("EliteForce", affixText or "Frostnova")
	end
	-- the client-side follow loop (Studio sims) walks to this model
	local pointer = player:FindFirstChild("SimTarget") or Instance.new("ObjectValue")
	pointer.Name = "SimTarget"
	;(pointer :: ObjectValue).Value = model
	pointer.Parent = player
	local maxHealth = tonumber(character:GetAttribute("MaxHealth")) or 100
	local taken, saves, diedAt = 0, 0, nil
	local start = os.clock()
	local conn = CombatService.Damaged:Connect(function(target, amount)
		if target == character then
			taken += amount
		end
	end)
	local mitigated = 0
	local function statListener(source, stat, amount)
		if source == character and (stat == "Healing" or stat == "Shielding") then
			mitigated += amount
		end
	end
	table.insert(CombatService.StatListeners, statListener)
	local limit = tonumber(seconds) or 90
	local casts = 0
	-- player attribute SimSlots ("Primary,Q") limits the slots pressed (which ability costs the damage?)
	local order = { "R", "E", "Q", "Secondary", "Primary" }
	local only = player:GetAttribute("SimSlots")
	if type(only) == "string" and only ~= "" then
		order = string.split(only, ",")
	end
	local bySlot: { [string]: number } = {}
	local pressedAt: { [string]: number } = {}
	local wardHits = 0
	while alive(model) and os.clock() - start < limit and alive(character) do
		-- a boss's standing wardstones (MobService Wards: anchored, tethered to it) are broken first, as a player would
		local focus = model
		if (tonumber(model:GetAttribute("Warded")) or 0) > 0 then
			local folder = workspace:FindFirstChild("Trials") and workspace.Trials:FindFirstChild("Mobs")
			for _, candidate in (if folder then folder:GetChildren() else {}) do
				local tether = candidate:GetAttribute("Ward") and candidate:FindFirstChild("MobTether")
				if tether and (tether :: ObjectValue).Value == model and alive(candidate) then
					focus = candidate
					break
				end
			end
		end
		if (pointer :: ObjectValue).Value ~= focus then
			(pointer :: ObjectValue).Value = focus
		end
		if focus ~= model then
			wardHits += 1
		end
		local mroot = focus.PrimaryPart
		if mroot then
			-- out of reach: walk in first (pressing Primary roots a melee hero mid-cast, like a player who stands and swings)
			local gap = Vector3.new(mroot.Position.X - root.Position.X, 0, mroot.Position.Z - root.Position.Z).Magnitude
			local far = gap > math.max(mroot.Size.X, mroot.Size.Z) * 0.5 + 5
			for _, slot in order do
				if far and slot == "Primary" then
					continue
				end
				-- a held sustain / toggle would end on a second press; a slot just pressed gets 0.6 s
				-- (Primary is exempt: held beams / combos are pressed as fast as they allow, like a held button)
				if (slot ~= "Primary" and os.clock() - (pressedAt[slot] or -1) < 0.6) or abilities.BotHolding(character, slot) then
					continue
				end
				if abilities.BotReady(character, slot) then
					local okCast, result = pcall(abilities.BotRequest, character, slot, mroot.Position)
					if okCast and type(result) == "table" and result.Ok then
						casts += 1
						pressedAt[slot] = os.clock()
						bySlot[slot] = (bySlot[slot] or 0) + 1
						break
					end
				end
			end
		end
		local health = tonumber(character:GetAttribute("Health")) or 0
		if health < maxHealth * 0.3 then
			diedAt = diedAt or (os.clock() - start)
			saves += 1
			CombatService.Heal(nil, character, maxHealth)
		end
		task.wait(0.1)
	end
	conn:Disconnect()
	local index = table.find(CombatService.StatListeners, statListener)
	if index then
		table.remove(CombatService.StatListeners, index)
	end
	local ttk = os.clock() - start
	local killed = not alive(model)
	if kind == "dummy" or kind == "tank" then
		local left = tonumber(model:GetAttribute("Health")) or 0
		local max = tonumber(model:GetAttribute("MaxHealth")) or 1
		if model.Parent then
			mobs.Despawn(model)
		end
		local dps = (max - left) / math.max(ttk, 0.1)
		return { Mob = id, Level = lv, Kind = kind, Seconds = math.round(ttk), DPS = math.round(dps),
			MobsPerMin = math.round(dps * 60 / math.max(baseHealth, 1) * 10) / 10, HeroMax = maxHealth,
			TakenPctPerSec = math.round(taken / maxHealth / math.max(ttk, 0.1) * 1000) / 10,
			NetPctPerSec = math.round((taken - mitigated) / maxHealth / math.max(ttk, 0.1) * 1000) / 10, Saves = saves, Casts = casts,
			Slots = bySlot }
	end
	if not killed and model.Parent then
		local left = tonumber(model:GetAttribute("Health")) or 0
		local max = tonumber(model:GetAttribute("MaxHealth")) or 1
		if not existing then
			mobs.Despawn(model)
		end
		return { Mob = id, Level = lv, Kind = kind or "mob", Killed = false, LeftPct = math.round(left / max * 100),
			Seconds = math.round(ttk), Taken = math.round(taken), HeroMax = maxHealth, Saves = saves, Casts = casts, Slots = bySlot }
	end
	return { Mob = id, Level = lv, Kind = kind or "mob", Killed = true, TTK = math.round(ttk * 10) / 10, WardTicks = wardHits,
		Taken = math.round(taken), HeroMax = maxHealth, TakenPct = math.round(taken / maxHealth * 100),
		FirstLowAt = diedAt and math.round(diedAt * 10) / 10, Saves = saves, Casts = casts, Slots = bySlot }
end

-- SimAuto(playerName?, seconds?): drives the player's kit (like SimFight) at the nearest living hostile mob within 90
-- studs for `seconds` (default 60), with no top-ups: for raids and dungeons (pair it with the client follow loop).
-- Returns seconds run, deaths (the character died or went down), casts and damage taken.
local function simAuto(playerName: string?, seconds: number?): any
	local player = findPlayer(playerName)
	local abilities = AbilityServiceLazy()
	if not player or not abilities then
		return "no player / AbilityService"
	end
	local start = os.clock()
	local limit = tonumber(seconds) or 60
	local deaths, casts, taken = 0, 0, 0
	local wasDown = false
	local pressedAt: { [string]: number } = {}
	local conn = CombatService.Damaged:Connect(function(target, amount)
		if target == player.Character then
			taken += amount
		end
	end)
	while os.clock() - start < limit do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local down = not character or not alive(character) or character:GetAttribute("Downed") == true
		if down and not wasDown then
			deaths += 1
		end
		wasDown = down
		if root and root:IsA("BasePart") and not down then
			local best, bestDistance = nil, 90
			for model, combatant in CombatService.GetCombatants() do
				if combatant.Alive and model:GetAttribute("MobId") and CombatService.CanAffect(character, model, "Enemies") then
					local d = (combatant.Root.Position - root.Position).Magnitude
					if d < bestDistance then
						best, bestDistance = combatant.Root, d
					end
				end
			end
			if best then
				local far = bestDistance > math.max(best.Size.X, best.Size.Z) * 0.5 + 5
				for _, slot in { "R", "E", "Q", "Secondary", "Primary" } do
					if far and slot == "Primary" then
						continue
					end
					if (slot ~= "Primary" and os.clock() - (pressedAt[slot] or -1) < 0.6) or abilities.BotHolding(character, slot) then
						continue
					end
					if abilities.BotReady(character, slot) then
						local okCast, result = pcall(abilities.BotRequest, character, slot, best.Position)
						if okCast and type(result) == "table" and result.Ok then
							casts += 1
							pressedAt[slot] = os.clock()
							break
						end
					end
				end
			end
		end
		task.wait(0.1)
	end
	conn:Disconnect()
	return { Seconds = math.round(os.clock() - start), Deaths = deaths, Casts = casts, Taken = math.round(taken) }
end

local function registerDebug()
	local training = trainingService()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	-- Goto(playerName?, x, z): a world teleport inside the player's zone (world studs)
	training.RegisterDebugCommand("Goto", function(playerName: string?, x: number?, z: number?)
		local player = findPlayer(playerName)
		local world = worldService()
		local zoneId = player and world and world.ZoneOf(player)
		if not player or not zoneId then
			return "not in the world"
		end
		return world.TravelToPoint(player, zoneId, Vector3.new(tonumber(x) or 0, 0, tonumber(z) or 0))
	end)
	training.RegisterDebugCommand("SimAuto", function(playerName: string?, seconds: number?)
		return simAuto(playerName, seconds)
	end)
	training.RegisterDebugCommand("SimFight", function(playerName: string?, mobId: string?, level: number?, kind: string?, seconds: number?, affixes: string?)
		return simFight(playerName, mobId, level, kind, seconds, affixes)
	end)
	training.RegisterDebugCommand("SpawnPack", function(playerName: string?, mobs: string?, level: number?, affixes: string?)
		return spawnPack(playerName, mobs, level, affixes)
	end)
	training.RegisterDebugCommand("SpawnElite", function(playerName: string?, affixes: string?)
		return spawnElite(affixes, playerName)
	end)
	training.RegisterDebugCommand("EliteList", function()
		local list = {}
		for model, elite in elites do
			table.insert(list, `{model.Name} Lv {elite.Level} [{table.concat(elite.Affixes, ",")}] runs [{table.concat(elite.Run, ",")}]`)
		end
		return list
	end)
end

----------------------------------------------------------------------------------------------------

-- FindFirstChild, else wait for it to be added (no infinite-yield warning: mobs may not spawn for minutes).
local function waitChild(parent: Instance, name: string): Instance
	local found = parent:FindFirstChild(name)
	while not found do
		parent.ChildAdded:Wait()
		found = parent:FindFirstChild(name)
	end
	return found :: Instance
end

function EliteService.Start()
	if started then
		return
	end
	started = true
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	if not remotes then
		remotes = Instance.new("Folder")
		remotes.Name = "Remotes"
		remotes.Parent = ReplicatedStorage
	end
	local remote = remotes:FindFirstChild("EliteEvent")
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = "EliteEvent"
		remote.Parent = remotes
	end
	eliteRemote = remote :: RemoteEvent

	local folder = Instance.new("Folder")
	folder.Name = "EliteHazards"
	folder.Parent = workspace
	hazardFolder = folder

	-- Workspace.Trials.Mobs (MobService makes it on its first spawn; make it here if we are first, same shape)
	task.spawn(function()
		local trials = waitChild(workspace, "Trials")
		local mobsFolder = waitChild(trials, "Mobs")
		mobsFolder.ChildAdded:Connect(onMobAdded)
		for _, child in mobsFolder:GetChildren() do
			onMobAdded(child)
		end
	end)
	RunService.Heartbeat:Connect(step)
	table.insert(CombatService.DamageFilters, eliteDamageFilter) -- Linked / Reflecting (2026-12-18)
	registerDebug()
end

return EliteService
