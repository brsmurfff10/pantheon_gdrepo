-- Skadi, the Frostcaller (ranged artillery): the parts of her kit no generic handler covers (AbilityHandlers
-- routes here). Port of pantheon/scripts/server/skadi_service.gd. Settings: AbilityDefinitions
-- (FrostJavelin.Javelin, GlacialShard.GlacialShard, FrostSentinel.Sentinel, AvalancheStep.Avalanche,
-- Fimbulwinter.Blizzard, Glide.Glide) and ChampionDefinitions Skadi.Passive (Chill, Ice).
--
-- CHILL: every hit of an ability with Chill = n adds n stacks (max Chill.Max), lasting Chill.Duration and
--   refreshed by each new stack. At Max the target is FROZEN for Chill.Freeze s (status Frozen -- a disable on
--   the scoreboard -- with a plain Stunned underneath that does the locking) and then cannot be chilled for
--   Chill.Immune s. Replicated as attributes Chill (stacks) / ChillImmune (until, server time) + events
--   Chill {Target, Source, Stacks} and Frozen {Target, Source, Duration, Immune}.
-- ICE: areas replicate as her attribute IceAreas (SkadiLogic). Enemies on it slide (SkadiLogic.GroundVelocity,
--   in MovementController); she moves Ice.SelfSpeed faster on her own (the ground multiplier, set every TICK).
-- Frost Javelin (LMB): hold to charge. The client sends ChargeStart(slot) on the press (attribute Charging =
--   start time; she moves at Javelin.ChargeMoveMultiplier) and the AbilityRequest on the release: charge = held /
--   ChargeTime (0..1) scales damage Damage -> ChargedDamage, range Projectile.Range -> ChargedRange and speed;
--   full charge pierces. A primed javelin (Avalanche Step) is fully charged at once. Projectile Style
--   "Javelin<charge>".
-- Glacial Shard (RMB): lobbed to the target point (FlightTime); 10 + Chill in Area.Radius, then an ice patch.
-- Frost Sentinel (Q): an ice owl -- a combatant on her team (SummonService, ChampionId SkadiOwl, attributes
--   Summon / SummonOwner, never a round fighter) with Sentinel.Health HP; every Interval it pecks the nearest
--   enemy within Reach it can see (Damage + Chill, credited to Skadi). It shatters when killed, when its
--   Duration runs out, or when she dies / leaves.
-- Avalanche Step (E): DirectionalDash with Dash.Away + an ice trail; her next Frost Javelin within PrimeWindow
--   is fully charged (attribute JavelinPrimed = until, server time).
-- Fimbulwinter (R): a rooted, interruptible CastTime channel (the generic cast), then a blizzard at the target:
--   every Tick enemies inside take DamagePerTick + ChillPerTick; the area is ice while it lasts.
-- Glide (Space): DirectionalDash; from ice (SkadiLogic.DashDefinition) it goes Glide.IceDistance and the
--   cooldown is refreshed once: one free re-glide within RefreshWindow (unused, the rest of the cooldown resumes).
--
-- Events (combatants are Models): Chill, Frozen, ChargeStarted, ChargeEnded, ShardThrown, ShardLanded,
-- SentinelSummoned, SentinelPeck, SentinelEnded, IceTrail, BlizzardStarted, BlizzardTick, BlizzardEnded,
-- GlideRefresh, JavelinPrimed. The owl is named by its Model in the "Owl" field (Godot's "Cid").
--
-- Bot-facing helpers (BotService): Charging, ChargeOf, Primed, BeginCharge(nil, model, slot), OwlsOf,
-- HasFreeGlide (Godot's `_glides.has`), ChillStacks, ChillImmune.
-- Any Vessel (Pantheon Online loadouts): the abilities work on whoever casts them. The slot's ability comes from
-- Shared/Loadout; charge breaking, primed expiry and the death clean-up run for every model holding that state (not
-- only ChampionId "Skadi"); the ice self-speed stays her Vessel's passive.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local AbilityDefinitions = require(ReplicatedStorage.Shared.AbilityDefinitions)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local SkadiLogic = require(ReplicatedStorage.Shared.Champions.SkadiLogic)
local Loadout = require(ReplicatedStorage.Shared.Loadout)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CooldownService = require(Services.CooldownService)
local ProjectileService = require(Services.ProjectileService)
local SummonService = require(Services.SummonService)

-- Trials boons (Services/Trials/BoonService), when that service exists: whether `model` holds a champion ability
-- boon, and its number. Always false / `default` outside a Trials run, so nothing changes elsewhere.
local boonModule: any = nil
local function boons(): any
	if boonModule == nil then
		local trials = Services:FindFirstChild("Trials")
		local module = trials and trials:FindFirstChild("BoonService")
		boonModule = if module then require(module) else false
	end
	return boonModule
end
local function hasBoon(model: Model?, id: string): boolean
	local module = boons()
	return module ~= false and module.Has(model, id)
end
local function boonValue(model: Model?, id: string, default: number): number
	local module = boons()
	return if module ~= false then module.Value(model, id, default) else default
end

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status

-- AbilityHandlers requires the champion services lazily, so this one does the same in return.
local function handlers(): any
	return require(Services.AbilityHandlers) :: any
end

-- The AI bots' danger map (BotIntel), when that service exists.
local function markDanger(caster: Model, position: Vector3, radius: number, duration: number)
	local module = Services:FindFirstChild("BotIntel")
	if module then
		local intel = require(module) :: any
		if intel.Mark then
			intel.Mark(caster, position, radius, duration)
		end
	end
end

local SkadiService = {}

local TICK = 0.1

type ChillEntry = { Stacks: number, Until: number, Source: Model? }
type Owl = {
	Owl: Model,
	Caster: Model,
	Home: Vector3,
	Until: number,
	NextPeck: number,
	Settings: any,
	Definition: any,
}

local chill: { [Model]: ChillEntry } = {}
local immune: { [Model]: number } = {} -- target -> until (os.clock())
local charges: { [Model]: { Start: number, Slot: string } } = {}
local primed: { [Model]: number } = {} -- caster -> until (os.clock())
local ice: { [Model]: { { number } } } = {} -- caster -> {{x, z, r, ends (server time)}}
local owls: { [Model]: Owl } = {}
-- caster -> the free re-glide window (Godot's `_glides`); exposed for BotService
local glides: { [Model]: { FreeUntil: number, Token: number } } = {}
SkadiService.Glides = glides
local nextId = 0
SkadiService.PeckLog = {} :: { { Model } } -- tests: {owl, target}

local function now(): number
	return os.clock()
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function newId(): number
	nextId += 1
	return nextId
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function floorPoint(v: Vector3): Vector3
	return Vector3.new(v.X, Config.Arena.FloorY, v.Z)
end

local function rootOf(model: Model?): BasePart?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.Root else nil
end

local function positionOf(model: Model): Vector3
	local root = rootOf(model)
	return if root then root.Position else model:GetPivot().Position
end

local function facingOf(model: Model): Vector3
	local root = rootOf(model)
	local look = if root then flat(root.CFrame.LookVector) else Vector3.zero
	return if look.Magnitude > 0.01 then look.Unit else -Vector3.zAxis
end

function SkadiService.Passive()
	local champion = ChampionDefinitions.Skadi
	return champion and champion.Passive or {}
end

local function chillSettings()
	return SkadiService.Passive().Chill or { Max = 3, Duration = 3, Freeze = 1, Immune = 4 }
end

local function javelinSettings()
	local definition = AbilityDefinitions.FrostJavelin
	return definition and definition.Javelin or {}
end

local function enemy(caster: Model, model: Model): boolean
	local combatant = CombatService.Get(model)
	return combatant ~= nil
		and combatant.Alive
		and model ~= caster
		and model:GetAttribute("Objective") ~= true
		and CombatService.CanAffect(caster, model, "Enemies")
		and not CharacterStateService.Has(model, Status.Burrowed)
end

-- ------------------------------------------------------------------ Chill / Frozen

function SkadiService.ChillStacks(model: Model?): number
	local entry = model and chill[model]
	return if entry and now() < entry.Until then entry.Stacks else 0
end

function SkadiService.ChillImmune(model: Model?): boolean
	return model ~= nil and now() < (immune[model] or 0)
end

local function setStacks(target: Model, stacks: number, source: Model?)
	target:SetAttribute("Chill", if stacks > 0 then stacks else nil)
	CombatEvent:FireAllClients("Chill", { Target = target, Source = source, Stacks = stacks })
end

-- FROZEN: Chill.Freeze s of Frozen (with a plain Stunned underneath), then Chill.Immune s of ChillImmune.
function SkadiService.Freeze(source: Model?, target: Model): boolean
	local s = chillSettings()
	chill[target] = nil
	setStacks(target, 0, source)
	local duration = s.Freeze
	if not CombatService.ApplyStatus(source, target, Status.Frozen, duration) then
		return false
	end
	CharacterStateService.Apply(target, Status.Stunned, duration) -- the lock (the scoreboard counts the Frozen)
	immune[target] = now() + duration + s.Immune
	target:SetAttribute("ChillImmune", serverNow() + duration + s.Immune)
	CombatEvent:FireAllClients("Frozen", { Target = target, Source = source, Duration = duration, Immune = s.Immune })
	task.delay(duration + s.Immune, function()
		if target.Parent and (immune[target] or 0) <= now() + 0.01 then
			immune[target] = nil
			target:SetAttribute("ChillImmune", nil)
		end
	end)
	return true
end

-- Adds `n` Chill stacks from `source` to `target` (a hit landed). Returns the stacks it has now (0 once frozen).
function SkadiService.AddChill(source: Model?, target: Model, n: number?): number
	if not CombatService.IsAlive(target) or target:GetAttribute("Objective") == true or target:GetAttribute("Summon") == true then
		return 0
	end
	if SkadiService.ChillImmune(target)
		or CharacterStateService.Has(target, Status.Frozen)
		or CharacterStateService.Has(target, Status.Invulnerable)
		or CharacterStateService.Has(target, Status.Unstoppable)
	then
		return 0
	end
	local s = chillSettings()
	local entry = chill[target]
	local stacks = (if entry and now() < entry.Until then entry.Stacks else 0) + (n or 1)
	stacks = math.min(stacks, s.Max)
	chill[target] = { Stacks = stacks, Until = now() + s.Duration, Source = source }
	setStacks(target, stacks, source)
	if stacks >= s.Max then
		SkadiService.Freeze(source, target)
		return 0
	end
	return stacks
end

-- ------------------------------------------------------------------ ice areas

local function addIce(caster: Model, circles: { { number } }, duration: number)
	local list = ice[caster] or {}
	local ends = serverNow() + duration
	for _, c in circles do
		table.insert(list, { math.round(c[1] * 100) / 100, math.round(c[2] * 100) / 100, c[3], ends })
	end
	ice[caster] = list
	caster:SetAttribute("IceAreas", SkadiLogic.Encode(list))
end

local function pruneIce()
	local t = serverNow()
	for caster, list in ice do
		local kept = {}
		for _, a in list do
			if a[4] > t then
				table.insert(kept, a)
			end
		end
		if #kept ~= #list then
			if caster.Parent then
				caster:SetAttribute("IceAreas", SkadiLogic.Encode(kept))
			end
			ice[caster] = if #kept > 0 then kept else nil
		end
		if not caster.Parent then
			ice[caster] = nil
		end
	end
end

-- ------------------------------------------------------------------ Frost Javelin

function SkadiService.Charging(model: Model?): boolean
	return model ~= nil and charges[model] ~= nil
end

-- The charge (0..1) a release now would carry (1 while primed).
function SkadiService.ChargeOf(model: Model?): number
	if not model then
		return 0
	end
	if now() < (primed[model] or 0) then
		return 1
	end
	local entry = charges[model]
	if not entry then
		return 0
	end
	return math.clamp((now() - entry.Start) / math.max(javelinSettings().ChargeTime or 1, 0.05), 0, 1)
end

function SkadiService.Primed(model: Model?): boolean
	return model ~= nil and now() < (primed[model] or 0)
end

-- The press of a hold-to-charge slot (ChargeStart(slot)): starts charging if the slot could fire now. `player`
-- is unused (bots pass nil), kept for the remote's signature.
function SkadiService.BeginCharge(_player: Player?, model: Model?, slot: any): boolean
	local combatant = CombatService.Get(model)
	if not model or not combatant or not combatant.Alive or type(slot) ~= "string" then
		return false
	end
	if model:GetAttribute(Loadout.Attribute(slot)) == "" then
		return false -- a locked hero slot
	end
	local id = Loadout.AbilityId(model, slot, combatant.ChampionId)
	local definition = id and AbilityDefinitions[id]
	if not definition or not definition.Javelin or charges[model] then
		return false
	end
	if not CharacterStateService.CanUse(model, slot, definition) or not CooldownService.IsReady(model, slot, Config.Combat.CooldownTolerance) then
		return false
	end
	local j = definition.Javelin
	charges[model] = { Start = now(), Slot = slot }
	model:SetAttribute("Charging", serverNow())
	CharacterStateService.BeginEncumber(model, (j.MaxHold or 5) + 0.5, j.ChargeMoveMultiplier or 0.6)
	CombatEvent:FireAllClients("ChargeStarted", {
		Caster = model,
		AbilityId = definition.Id,
		ChargeTime = j.ChargeTime or 1,
		Primed = now() < (primed[model] or 0),
	})
	return true
end

function SkadiService.EndCharge(model: Model?, reason: string?)
	if not model or not charges[model] then
		return
	end
	charges[model] = nil
	model:SetAttribute("Charging", nil)
	CharacterStateService.Remove(model, Status.Encumbered)
	CombatEvent:FireAllClients("ChargeEnded", { Caster = model, Reason = reason or "Released" })
end

function SkadiService.Javelin(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local j = definition.Javelin
	local charge = SkadiService.ChargeOf(caster)
	if now() < (primed[caster] or 0) then
		primed[caster] = nil
		caster:SetAttribute("JavelinPrimed", nil)
	end
	SkadiService.EndCharge(caster, "Released")
	local p = definition.Projectile
	local damage = definition.Damage + (j.ChargedDamage - definition.Damage) * charge
	local reach = p.Range + (j.ChargedRange - p.Range) * charge
	local speed = p.Speed + (j.ChargedSpeed - p.Speed) * charge
	local pierce = charge >= 0.999
	-- the definition this throw hits with: its own Damage (definitions are frozen, so a view over it)
	local ctx = table.clone(context)
	ctx.Definition = setmetatable({ Damage = damage }, { __index = definition })
	local root = rootOf(caster)
	ProjectileService.Fire({
		Owner = caster,
		AbilityId = definition.Id,
		Origin = if root then root.Position else context.Root.Position,
		Direction = context.Direction,
		Speed = speed,
		Radius = p.Radius * (1 + 0.25 * charge),
		Range = reach,
		Pierce = pierce,
		Affects = definition.Affects,
		Style = string.format("Javelin%.2f", charge),
		OnHit = function(target: Model)
			local amount = damage
			-- Trials boon Shatterpoint: a javelin hitting a Frozen enemy shatters the ice for bonus damage
			if CharacterStateService.Has(target, Status.Frozen) and hasBoon(caster, "SkadiShatter") then
				amount += boonValue(caster, "SkadiShatter", 12)
			end
			return handlers().Hit(ctx, target, amount, CombatTypes.Delivery.Projectile, {})
		end,
	})
end

-- ------------------------------------------------------------------ Glacial Shard

function SkadiService.Shard(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local s = definition.GlacialShard
	local centre = floorPoint(context.TargetPoint)
	local radius = definition.Area.Radius
	local flight = s.FlightTime
	-- Trials boon Deep Freeze: a wider shard that adds 2 Chill stacks
	if hasBoon(caster, "SkadiDeepFreeze") then
		radius *= 1 + boonValue(caster, "SkadiDeepFreeze", 0.3)
		context = table.clone(context)
		context.Definition = setmetatable({ Chill = 2 }, { __index = definition })
	end
	local id = newId()
	CombatEvent:FireAllClients("ShardThrown", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		From = positionOf(caster),
		Position = centre,
		FlightTime = flight,
		Radius = radius,
	})
	markDanger(caster, centre, radius, flight + 0.1)
	task.delay(flight, function()
		if not CombatService.IsAlive(caster) then
			return
		end
		local reach = radius + Config.Combat.HitboxRadius * 0.5
		local hits = {}
		for model, combatant in CombatService.GetCombatants() do
			if enemy(caster, model) and flat(combatant.Root.Position - centre).Magnitude <= reach + CombatService.HitboxBonus(model) then
				table.insert(hits, model)
				handlers().Hit(context, model)
			end
		end
		local patchRadius = s.PatchRadius or radius
		local patchDuration = s.PatchDuration or 4
		addIce(caster, { { centre.X, centre.Z, patchRadius } }, patchDuration)
		CombatEvent:FireAllClients("ShardLanded", {
			Id = id,
			Caster = caster,
			Position = centre,
			Radius = radius,
			PatchRadius = patchRadius,
			Duration = patchDuration,
			Hits = hits,
		})
	end)
end

-- ------------------------------------------------------------------ Frost Sentinel (the ice owl)

function SkadiService.OwlsOf(caster: Model?): { Model }
	local out = {}
	for owl, entry in owls do
		if entry.Caster == caster and owl.Parent then
			table.insert(out, owl)
		end
	end
	return out
end

local function endOwl(owl: Model, reason: string)
	local entry = owls[owl]
	if not entry then
		return
	end
	owls[owl] = nil
	if not owl.Parent then
		return
	end
	CombatEvent:FireAllClients("SentinelEnded", { Owl = owl, Caster = entry.Caster, Reason = reason, Position = positionOf(owl) })
	local combatant = CombatService.Get(owl)
	if combatant and combatant.Alive and reason ~= "Killed" then
		-- it shatters without a Death: no longer a target, gone a moment later
		combatant.Alive = false
		owl:SetAttribute("Dead", true)
	end
	task.delay(0.25, function()
		SummonService.Despawn(owl)
	end)
end

function SkadiService.Sentinel(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local s = definition.Sentinel
	local at = floorPoint(context.TargetPoint)
	local casterCombatant = CombatService.Get(caster)
	if not casterCombatant then
		return
	end
	-- one owl at a time: a new call replaces the old
	for _, old in SkadiService.OwlsOf(caster) do
		endOwl(old, "Replaced")
	end
	local owl = SummonService.Spawn({
		Name = "Frost Sentinel",
		TeamId = casterCombatant.TeamId,
		ChampionId = "SkadiOwl",
		Position = at,
		Facing = facingOf(caster),
		MaxHealth = s.Health,
		Wounds = false,
		MoveSpeed = 0,
	})
	owl:SetAttribute("Summon", true)
	-- attributes cannot hold Instances: the owner's name as the attribute, the Model itself in an ObjectValue
	owl:SetAttribute("SummonOwner", caster.Name)
	local ownerValue = Instance.new("ObjectValue")
	ownerValue.Name = "SummonOwner"
	ownerValue.Value = caster
	ownerValue.Parent = owl
	local arrive = s.FlightTime or 0.4
	local home = positionOf(owl)
	owls[owl] = {
		Owl = owl,
		Caster = caster,
		Home = home,
		Until = now() + s.Duration,
		NextPeck = now() + arrive + 0.2,
		Settings = s,
		Definition = definition,
	}
	CombatEvent:FireAllClients("SentinelSummoned", {
		Owl = owl,
		Caster = caster,
		Position = home,
		Duration = s.Duration,
		FlightTime = arrive,
	})
end

local function tickOwl(owl: Model, t: number)
	local entry = owls[owl]
	local caster = entry.Caster
	local owlCombatant = CombatService.Get(owl)
	if not owl.Parent or not owlCombatant then
		owls[owl] = nil
		return
	end
	if not caster.Parent or not CombatService.IsAlive(caster) then
		endOwl(owl, "OwnerDied")
		return
	end
	if t >= entry.Until then
		endOwl(owl, "Expired")
		return
	end
	-- it never moves (pushes and pulls may try)
	local root = owlCombatant.Root
	if flat(root.Position - entry.Home).Magnitude > 0.05 then
		root.CFrame = CFrame.new(entry.Home) * root.CFrame.Rotation
	end
	if t < entry.NextPeck or not owlCombatant.Alive then
		return
	end
	local s = entry.Settings
	local from = root.Position
	local height = Config.Arena.FloorY + Config.Combat.ProjectileHeight
	local best: Model? = nil
	local bestDistance = math.huge
	for model, combatant in CombatService.GetCombatants() do
		if not enemy(caster, model) or model:GetAttribute("Summon") == true or CharacterStateService.Has(model, Status.Invisible) then
			continue
		end
		local d = flat(combatant.Root.Position - from).Magnitude
		if d > s.Reach or d >= bestDistance then
			continue
		end
		local a = Vector3.new(from.X, height, from.Z)
		local b = Vector3.new(combatant.Root.Position.X, height, combatant.Root.Position.Z)
		if ArenaQuery.IsBlocked(a, b) then
			continue
		end
		best = model
		bestDistance = d
	end
	local target = best
	local targetRoot = rootOf(target)
	if not target or not targetRoot then
		entry.NextPeck = t + 0.15
		return
	end
	entry.NextPeck = t + s.Interval
	local toward = flat(targetRoot.Position - from)
	if toward.Magnitude > 0.01 then
		root.CFrame = CFrame.lookAt(root.Position, root.Position + toward)
	end
	table.insert(SkadiService.PeckLog, { owl, target })
	if #SkadiService.PeckLog > 200 then
		table.remove(SkadiService.PeckLog, 1)
	end
	CombatEvent:FireAllClients("SentinelPeck", {
		Owl = owl,
		Caster = caster,
		Target = target,
		From = from,
		Position = targetRoot.Position,
	})
	local definition = entry.Definition
	CombatService.ApplyDamage({
		Target = target,
		Source = caster,
		Amount = definition.Damage,
		AbilityId = definition.Id,
		DamageType = definition.DamageType or "Magic",
	})
	if CombatService.IsAlive(target) then
		SkadiService.AddChill(caster, target, definition.Chill or 1)
	end
end

-- ------------------------------------------------------------------ Avalanche Step (the dash's extras)

function SkadiService.Avalanche(context, origin: Vector3, destination: Vector3, duration: number)
	local caster: Model = context.Caster
	local definition = context.Definition
	local a = definition.Avalanche
	local dash = definition.Dash
	local r = a.TrailRadius or 2
	local path = flat(destination - origin)
	local n = math.max(1, math.ceil(path.Magnitude / (r * 1.1)))
	local circles = {}
	for i = 0, n do
		local p = origin + path * (i / n)
		table.insert(circles, { p.X, p.Z, r })
	end
	local trailDuration = a.TrailDuration or 3
	local id = newId()
	task.delay(dash.Startup, function()
		if caster.Parent then
			addIce(caster, circles, trailDuration)
		end
	end)
	local window = dash.Startup + duration + (a.PrimeWindow or 2)
	primed[caster] = now() + window
	caster:SetAttribute("JavelinPrimed", serverNow() + window)
	CombatEvent:FireAllClients("IceTrail", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		From = origin,
		To = destination,
		Radius = r,
		Duration = trailDuration,
		Startup = dash.Startup,
		DashDuration = duration,
	})
	CombatEvent:FireAllClients("JavelinPrimed", { Caster = caster, Until = window })
end

-- ------------------------------------------------------------------ Fimbulwinter

function SkadiService.Blizzard(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local b = definition.Blizzard
	local centre = floorPoint(context.TargetPoint)
	local radius = b.Radius
	local duration = b.Duration
	-- Trials boon Long Winter: the blizzard lasts longer
	if hasBoon(caster, "SkadiLongWinter") then
		duration += boonValue(caster, "SkadiLongWinter", 2)
	end
	local interval = b.Tick or 1
	local id = newId()
	addIce(caster, { { centre.X, centre.Z, radius } }, duration)
	CombatEvent:FireAllClients("BlizzardStarted", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		Position = centre,
		Radius = radius,
		Duration = duration,
	})
	markDanger(caster, centre, radius, duration)
	local ticks = math.round(duration / interval)
	for i = 0, ticks - 1 do
		task.delay(interval * (i + 0.5), function()
			if not CombatService.IsAlive(caster) then
				return
			end
			local reach = radius + Config.Combat.HitboxRadius * 0.5
			local hits = {}
			for model, combatant in CombatService.GetCombatants() do
				if enemy(caster, model) and flat(combatant.Root.Position - centre).Magnitude <= reach + CombatService.HitboxBonus(model) then
					table.insert(hits, model)
					CombatService.ApplyDamage({
						Target = model,
						Source = caster,
						Amount = b.DamagePerTick,
						AbilityId = definition.Id,
						DamageType = definition.DamageType or "Magic",
					})
					if CombatService.IsAlive(model) then
						SkadiService.AddChill(caster, model, b.ChillPerTick or 1)
					end
				end
			end
			CombatEvent:FireAllClients("BlizzardTick", { Id = id, Caster = caster, Position = centre, Hits = hits })
		end)
	end
	task.delay(duration, function()
		CombatEvent:FireAllClients("BlizzardEnded", { Id = id, Caster = caster })
	end)
end

-- ------------------------------------------------------------------ Glide

-- Whether the caster's free re-glide window is open (BotService: Godot's `_glides.has`).
function SkadiService.HasFreeGlide(model: Model?): boolean
	return model ~= nil and glides[model] ~= nil
end

-- Called by the dash handler after a Glide started: from ice, refresh the cooldown once (a free re-glide within
-- RefreshWindow; unused, the rest of the cooldown resumes).
function SkadiService.Glide(context, onIce: boolean)
	local caster: Model = context.Caster
	local definition = context.Definition
	local g = definition.Glide
	local slot: string = context.Slot
	local owner: Player? = context.Player
	local entry = glides[caster]
	if entry and now() <= entry.FreeUntil then
		glides[caster] = nil -- the free re-glide: spent (no second refresh)
		return
	end
	if not onIce or slot == "Forced" then
		return
	end
	local window = g.RefreshWindow or 3
	local token = newId()
	glides[caster] = { FreeUntil = now() + window, Token = token }
	CooldownService.Reset(caster, slot, owner)
	CombatEvent:FireAllClients("GlideRefresh", { Caster = caster, Window = window })
	task.delay(window, function()
		local e = glides[caster]
		if e and e.Token == token then
			glides[caster] = nil
			if caster.Parent and CombatService.IsAlive(caster) then
				CooldownService.Start(caster, slot, math.max(definition.Cooldown - window, 0.5), owner)
			end
		end
	end)
end

-- ------------------------------------------------------------------ the tick

local function tick()
	local t = now()
	for model, entry in chill do
		if t >= entry.Until or not model.Parent then
			chill[model] = nil
			if model.Parent then
				setStacks(model, 0, entry.Source)
			end
		end
	end
	for model in immune do
		if not model.Parent then
			immune[model] = nil
		end
	end
	pruneIce()
	local ice_ = SkadiService.Passive().Ice
	local selfSpeed = ice_ and ice_.SelfSpeed or SkadiLogic.SELF_SPEED
	for model, combatant in CombatService.GetCombatants() do
		local isSkadi = CombatService.PassiveOf(model) == "Skadi" -- the ice self-speed passive (an Online hero: its patron)
		if not isSkadi and not charges[model] and not primed[model] then
			continue
		end
		if isSkadi then
			local on = combatant.Alive and SkadiLogic.OnIce(combatant.Root.Position, model)
			CharacterStateService.SetGroundMultiplier(model, if on then selfSpeed else 1)
		end
		-- a charge breaks when she is locked
		local charge = charges[model]
		if charge and (not combatant.Alive
			or CharacterStateService.Has(model, Status.Stunned)
			or CharacterStateService.Has(model, Status.Petrified)
			or t - charge.Start > (javelinSettings().MaxHold or 5))
		then
			SkadiService.EndCharge(model, "Broken")
		end
		if primed[model] and t >= primed[model] then
			primed[model] = nil
			model:SetAttribute("JavelinPrimed", nil)
		end
	end
	for model in charges do
		if not model.Parent then
			charges[model] = nil
		end
	end
	for model in primed do
		if not model.Parent then
			primed[model] = nil
		end
	end
	for model in glides do
		if not model.Parent then
			glides[model] = nil
		end
	end
	for owl in owls do
		tickOwl(owl, t)
	end
end

local function onDied(model: Model, _killer: Model?)
	chill[model] = nil
	if model:GetAttribute("Chill") ~= nil then
		model:SetAttribute("Chill", nil)
	end
	if owls[model] then
		endOwl(model, "Killed")
	end
	-- her charge, primed javelin and owls end with her (whatever Vessel cast them)
	if model:GetAttribute("ChampionId") == "Skadi" or charges[model] or primed[model] then
		SkadiService.EndCharge(model, "Died")
		primed[model] = nil
		model:SetAttribute("JavelinPrimed", nil)
	end
	for owl, entry in owls do
		if entry.Caster == model then
			endOwl(owl, "OwnerDied")
		end
	end
end

function SkadiService.Start()
	table.insert(CombatService.DiedListeners, onDied)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < TICK then
			return
		end
		acc = 0
		local ok, err = pcall(tick)
		if not ok then
			warn("[SkadiService] tick:", err)
		end
	end)
end

return SkadiService
