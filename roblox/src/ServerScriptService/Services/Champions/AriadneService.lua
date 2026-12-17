-- Ariadne, the Threadspinner: the parts of her kit no generic handler covers (AbilityHandlers routes to these).
-- Port of pantheon/scripts/server/ariadne_service.gd.
--
-- Needle (DirectionalProjectile + Mark): generic; the third stack stitches (Slowed, Multiplier 0.7 for 1s).
-- Spindle (GroundArea + Spindle): a spindle lobbed to the target point (FlightTime) plants for Duration; at most
-- Max per caster (a new one replaces the oldest). Spindles within Link studs (in sight) string a thread
-- (AriadneLogic.Threads). An enemy whose path crosses a thread takes Damage and is slowed (SlowMultiplier for
-- SlowDuration), at most once per Rehit seconds per thread per enemy. Replicated as the caster attribute
-- "Spindles" (a string, see AriadneLogic.EncodeSpindles), so every peer derives the same threads, and seen by
-- everyone.
-- Snap (SelfBuff + Snap): every thread snaps; enemies within Reach (+ half a hitbox) of one take Damage and are
-- Rooted for RootDuration; the spindles are consumed. No spindles: the cooldown is returned and nothing happens.
-- Reel (DirectionalProjectile + Reel): the hook latches onto the first enemy hit; after Delay they are pulled
-- Distance studs toward her (ForcedMovement, credited to her), unless MaxDistance away by then or immune.
-- Labyrinth (SelfBuff + Labyrinth): a ring of Radius round where she stands for Duration; an enemy crossing its
-- line (in or out) takes Damage and is Rooted for RootDuration, once per enemy per Labyrinth.
-- Silk Swing (DirectionalDash + Dash.Swing): AriadneLogic.Swing picks the destination (handlers + DashController).
--
-- Events (combatants as Models): SpindleThrown / SpindlePlanted / SpindleRemoved, ThreadCrossed, Snapped /
-- SnapFizzled, ReelHooked / ReelPulled / ReelBroken, LabyrinthRaised / LabyrinthCaught / LabyrinthEnded,
-- SwingAnchored. Snapped's "On" is a list of {Target, Key} (Godot's cid -> key dictionary: remote tables cannot
-- be keyed by Instances).
--
-- Bot / engine helpers (Godot names in PascalCase): Spindles(caster), ThreadsOf(caster), LabyrinthsOf(caster),
-- Reeling(caster), Relocated(model) (Lyra's Waltz / Tamamo's Swap Step teleports).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local AbilityDefinitions = require(ReplicatedStorage.Shared.AbilityDefinitions)
local AriadneLogic = require(ReplicatedStorage.Shared.Champions.AriadneLogic)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CooldownService = require(Services.CooldownService)
local ForcedMovementService = require(Services.ForcedMovementService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

local AriadneService = {}

local TICK = 0.05
local RELOCATE_GRACE = 0.4

type SpindleEntry = { Id: number, Position: Vector3, Until: number }
type CasterEntry = { Caster: Model, List: { SpindleEntry }, Definition: any }
type Ring = { Id: number, Caster: Model, Center: Vector3, Radius: number, Until: number, Hit: { [Model]: boolean }, Definition: any }

local spindles: { [Model]: CasterEntry } = {}
local nextId = 0
local crossed: { [string]: number } = {} -- "threadKey" .. model -> time of the last hit (keys below)
local crossedKeys: { [Model]: string } = {} -- a stable string id per combatant for the crossed keys
local nextKey = 0
local last: { [Model]: Vector3 } = {} -- planar position at the last tick (crossing tests)
local relocated: { [Model]: number } = {} -- until: just relocated by the server (no crossing tests)
local reels: { [Model]: { Caster: Model, Target: Model } } = {}
local labyrinths: { [number]: Ring } = {}
local nextLabyrinth = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function floorOf(v: Vector3): Vector3
	return Vector3.new(v.X, Config.Arena.FloorY, v.Z)
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function flatUnit(v: Vector3, fallback: Vector3): Vector3
	local f = flat(v)
	return if f.Magnitude > 1e-4 then f.Unit else fallback
end

local function positionOf(model: Model): Vector3?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.Root.Position else nil
end

local function keyOf(model: Model): string
	local key = crossedKeys[model]
	if not key then
		nextKey += 1
		key = tostring(nextKey)
		crossedKeys[model] = key
	end
	return key
end

-- An enemy her threads and rings can catch (not underground, not the orb).
local function catchable(caster: Model, model: Model): boolean
	local combatant = CombatService.Get(model)
	return combatant ~= nil
		and combatant.Alive
		and model:GetAttribute("Objective") ~= true
		and CombatService.CanAffect(caster, model, "Enemies")
		and not CharacterStateService.Has(model, CombatTypes.Status.Burrowed)
end

-- Her Slowed with its own strength (CharacterStateService.BeginSlow): only if the status landed (immunity).
local function slow(caster: Model, target: Model, duration: number, multiplier: number)
	if CombatService.ApplyStatus(caster, target, CombatTypes.Status.Slowed, duration) then
		CharacterStateService.BeginSlow(target, duration, multiplier)
	end
end

local function damage(target: Model, definition, caster: Model)
	CombatService.ApplyDamage({
		Target = target,
		Source = caster,
		Amount = definition.Damage,
		AbilityId = definition.Id,
		DamageType = definition.DamageType,
	})
end

-- ------------------------------------------------------------------ spindles

local function entryOf(caster: Model): CasterEntry
	local entry = spindles[caster]
	if not entry then
		entry = { Caster = caster, List = {}, Definition = AbilityDefinitions.Spindle }
		spindles[caster] = entry
	end
	return entry :: CasterEntry
end

local function publish(caster: Model)
	if not caster.Parent then
		return
	end
	local entry = spindles[caster]
	caster:SetAttribute("Spindles", if entry then AriadneLogic.EncodeSpindles(entry.List) else nil)
end

local function remove(caster: Model, spindle: SpindleEntry, reason: string, shouldPublish: boolean?)
	local entry = spindles[caster]
	local index = entry and table.find(entry.List, spindle)
	if not entry or not index then
		return
	end
	table.remove(entry.List, index)
	if shouldPublish ~= false then
		publish(caster)
	end
	CombatEvent:FireAllClients("SpindleRemoved", { Id = spindle.Id, Caster = caster, Position = spindle.Position, Reason = reason })
end

local function clearSpindles(caster: Model, reason: string)
	local entry = spindles[caster]
	if not entry then
		return
	end
	for _, s in table.clone(entry.List) do
		remove(caster, s, reason, false)
	end
	publish(caster)
end

-- The caster's live spindles: {{Id, Position, Until}} (bots, tests).
function AriadneService.Spindles(caster: Model?): { SpindleEntry }
	local entry = caster and spindles[caster]
	return if entry then table.clone(entry.List) else {}
end

-- The threads strung between the caster's spindles (AriadneLogic.Threads): {{A, B, PA, PB, Key}}.
function AriadneService.ThreadsOf(caster: Model?): { AriadneLogic.Thread }
	local entry = caster and spindles[caster]
	if not entry then
		return {}
	end
	local list = {}
	for _, s in entry.List do
		table.insert(list, { Id = s.Id, Position = s.Position })
	end
	return AriadneLogic.Threads(list, entry.Definition.Spindle.Link)
end

function AriadneService.Plant(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Spindle
	local target = context.TargetPoint
	-- rounded as the replicated attribute rounds it, so the server and every client string the same threads
	local at = Vector3.new(AriadneLogic.Round(target.X), Config.Arena.FloorY, AriadneLogic.Round(target.Z))
	nextId += 1
	local id = nextId
	local flight = settings.FlightTime
	CombatEvent:FireAllClients("SpindleThrown", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		From = positionOf(caster) or at,
		Position = at,
		FlightTime = flight,
	})
	task.delay(flight, function()
		if not CombatService.IsAlive(caster) then
			return
		end
		local entry = entryOf(caster)
		entry.Definition = definition
		while #entry.List >= settings.Max do
			remove(caster, entry.List[1], "Replaced", false)
		end
		local spindle: SpindleEntry = { Id = id, Position = at, Until = now() + settings.Duration }
		table.insert(entry.List, spindle)
		publish(caster)
		CombatEvent:FireAllClients("SpindlePlanted", {
			Id = id,
			Caster = caster,
			AbilityId = definition.Id,
			Position = at,
			Duration = settings.Duration,
		})
		task.delay(settings.Duration, function()
			if table.find(entry.List, spindle) then
				remove(caster, spindle, "Expired")
			end
		end)
	end)
end

-- ------------------------------------------------------------------ Snap

function AriadneService.Snap(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Snap
	local entry = spindles[caster]
	if not entry or #entry.List == 0 then
		CooldownService.Reset(caster, context.Slot, context.Player)
		CombatEvent:FireAllClients("SnapFizzled", { Caster = caster, AbilityId = definition.Id })
		return
	end
	local threads = AriadneService.ThreadsOf(caster)
	local reach = settings.Reach + Config.Combat.HitboxRadius * 0.5
	local hits: { Model } = {}
	local on: { { Target: Model, Key: string } } = {}
	for model, combatant in CombatService.GetCombatants() do
		if not catchable(caster, model) then
			continue
		end
		for _, t in threads do
			if AriadneLogic.DistanceToSegment(combatant.Root.Position, t.PA, t.PB) <= reach + CombatService.HitboxBonus(model) then
				table.insert(hits, model)
				table.insert(on, { Target = model, Key = t.Key })
				break
			end
		end
	end
	local lines = {}
	for _, t in threads do
		table.insert(lines, { t.A, t.PA.X, t.PA.Z, t.B, t.PB.X, t.PB.Z })
	end
	local posts = {}
	for _, s in entry.List do
		table.insert(posts, { s.Id, s.Position.X, s.Position.Z })
	end
	for _, model in hits do
		damage(model, definition, caster)
		CombatService.ApplyStatus(caster, model, CombatTypes.Status.Rooted, settings.RootDuration)
	end
	CombatEvent:FireAllClients("Snapped", {
		Caster = caster,
		AbilityId = definition.Id,
		Threads = lines,
		Spindles = posts,
		Hits = hits,
		On = on,
		RootDuration = settings.RootDuration,
	})
	clearSpindles(caster, "Snapped")
end

-- ------------------------------------------------------------------ Reel

local function broken(caster: Model, target: Model, reason: string)
	CombatEvent:FireAllClients("ReelBroken", { Caster = caster, Target = target, Reason = reason })
end

-- The hook struck `target` (AbilityHandlers' projectile end): after Delay it reels them in.
function AriadneService.ReelHooked(context, target: Model)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Reel
	local entry = { Caster = caster, Target = target }
	reels[caster] = entry
	CombatEvent:FireAllClients("ReelHooked", { Caster = caster, Target = target, AbilityId = definition.Id, Delay = settings.Delay })
	task.delay(settings.Delay, function()
		if reels[caster] ~= entry then
			return
		end
		reels[caster] = nil
		local from = CombatService.Get(caster)
		local victim = CombatService.Get(target)
		if not from or not from.Alive or not victim or not victim.Alive then
			broken(caster, target, "Died")
			return
		end
		local offset = flat(from.Root.Position - victim.Root.Position)
		if offset.Magnitude > settings.MaxDistance then
			broken(caster, target, "Range")
			return
		end
		if CharacterStateService.Has(target, CombatTypes.Status.Invulnerable) or CharacterStateService.Has(target, CombatTypes.Status.Burrowed) then
			CombatEvent:FireAllClients("Immune", { Target = target })
			broken(caster, target, "Immune")
			return
		end
		local room = offset.Magnitude - (Config.Combat.HitboxRadius + Config.Combat.CharacterRadius)
		local travel = math.min(settings.Distance, room)
		if travel < 0.3 then
			broken(caster, target, "Close")
			return
		end
		local start = victim.Root.Position
		-- driven by her own client (as the generic OnHit.Pull is), so on her screen the yank starts at once
		ForcedMovementService.Push(target, offset.Unit, travel, settings.PullDuration, from.Player, caster)
		CombatEvent:FireAllClients("ReelPulled", {
			Caster = caster,
			Target = target,
			AbilityId = definition.Id,
			From = start,
			Direction = offset.Unit,
			Distance = travel,
			Duration = settings.PullDuration,
		})
	end)
end

-- The enemy her hook holds now, or nil (bots, tests).
function AriadneService.Reeling(caster: Model?): Model?
	local entry = caster and reels[caster]
	return if entry and entry.Target.Parent then entry.Target else nil
end

-- ------------------------------------------------------------------ Labyrinth

function AriadneService.Labyrinth(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Labyrinth
	nextLabyrinth += 1
	local ring: Ring = {
		Id = nextLabyrinth,
		Caster = caster,
		Center = floorOf(positionOf(caster) or context.Root.Position),
		Radius = settings.Radius,
		Until = now() + settings.Duration,
		Hit = {},
		Definition = definition,
	}
	labyrinths[ring.Id] = ring
	CombatEvent:FireAllClients("LabyrinthRaised", {
		Id = ring.Id,
		Caster = caster,
		AbilityId = definition.Id,
		Position = ring.Center,
		Radius = ring.Radius,
		Duration = settings.Duration,
	})
end

local function endLabyrinth(ring: Ring, reason: string)
	if not labyrinths[ring.Id] then
		return
	end
	labyrinths[ring.Id] = nil
	CombatEvent:FireAllClients("LabyrinthEnded", { Id = ring.Id, Caster = ring.Caster, Reason = reason })
end

-- Her live rings: {{Id, Caster, Center, Radius, Until, ...}} (bots, tests).
function AriadneService.LabyrinthsOf(caster: Model?): { Ring }
	local out = {}
	for _, ring in labyrinths do
		if ring.Caster == caster then
			table.insert(out, ring)
		end
	end
	return out
end

-- ------------------------------------------------------------------ the crossing tests

local function threadHit(caster: Model, model: Model, thread: AriadneLogic.Thread, at: Vector3, definition)
	local settings = definition.Spindle
	damage(model, definition, caster)
	if CombatService.IsAlive(model) then
		slow(caster, model, settings.SlowDuration, settings.SlowMultiplier)
	end
	local position = positionOf(model) or at
	CombatEvent:FireAllClients("ThreadCrossed", {
		Caster = caster,
		Target = model,
		AbilityId = definition.Id,
		A = thread.A,
		B = thread.B,
		Position = at,
		Direction = flatUnit(position - at, Vector3.xAxis),
		SlowDuration = settings.SlowDuration,
	})
end

local function labyrinthHit(ring: Ring, model: Model, before: Vector3, after: Vector3, inward: boolean)
	local definition = ring.Definition
	local settings = definition.Labyrinth
	local caster = ring.Caster
	damage(model, definition, caster)
	if CombatService.IsAlive(model) then
		CombatService.ApplyStatus(caster, model, CombatTypes.Status.Rooted, settings.RootDuration)
	end
	-- where the path met the ring line
	local mid = flat(before:Lerp(after, 0.5) - ring.Center)
	local onLine = ring.Center + (if mid.Magnitude > 0.01 then mid.Unit else Vector3.xAxis) * ring.Radius
	CombatEvent:FireAllClients("LabyrinthCaught", {
		Id = ring.Id,
		Caster = caster,
		Target = model,
		AbilityId = definition.Id,
		Position = onLine,
		Inward = inward,
		RootDuration = settings.RootDuration,
	})
end

local function tick()
	local t = now()
	local everyone = CombatService.GetCombatants()
	-- spindles of casters gone from the world fall
	for caster, entry in spindles do
		if not caster.Parent or not CombatService.Get(caster) then
			for _, s in entry.List do
				CombatEvent:FireAllClients("SpindleRemoved", { Id = s.Id, Caster = caster, Position = s.Position, Reason = "Gone" })
			end
			spindles[caster] = nil
		end
	end
	for _, ring in labyrinths do
		local expired = t >= ring.Until
		if expired or not CombatService.IsAlive(ring.Caster) then
			endLabyrinth(ring, if expired then "Expired" else "Died")
		end
	end
	if next(spindles) ~= nil or next(labyrinths) ~= nil then
		-- each caster's threads once per tick (Godot re-derives them per combatant; same result)
		local threadsBy: { [Model]: { AriadneLogic.Thread } } = {}
		for caster, entry in spindles do
			if CombatService.IsAlive(caster) and #entry.List >= 2 then
				threadsBy[caster] = AriadneService.ThreadsOf(caster)
			end
		end
		for model, combatant in everyone do
			local before = last[model]
			if not before or t < (relocated[model] or -1) then
				continue
			end
			local p = floorOf(combatant.Root.Position)
			if flat(p - before).Magnitude < 0.01 then
				continue
			end
			for caster, threads in threadsBy do
				local entry = spindles[caster]
				if not entry or not catchable(caster, model) then
					continue
				end
				for _, thread in threads do
					local at = AriadneLogic.PathCrosses(before, p, thread.PA, thread.PB)
					if not at then
						continue
					end
					local key = thread.Key .. "/" .. keyOf(model)
					if t - (crossed[key] or -math.huge) < entry.Definition.Spindle.Rehit - 1e-3 then
						continue
					end
					crossed[key] = t
					threadHit(caster, model, thread, at, entry.Definition)
				end
			end
			for _, ring in labyrinths do
				if ring.Hit[model] or not catchable(ring.Caster, model) then
					continue
				end
				local was = flat(before - ring.Center).Magnitude <= ring.Radius
				local isIn = flat(p - ring.Center).Magnitude <= ring.Radius
				if was ~= isIn then
					ring.Hit[model] = true
					labyrinthHit(ring, model, before, p, isIn)
				end
			end
		end
	end
	table.clear(last)
	for model, combatant in everyone do
		if model.Parent then
			last[model] = floorOf(combatant.Root.Position)
		end
	end
end

-- A server relocation (Lyra's Waltz swap, Tamamo's Swap Step): the jump is not a path, so it crosses no
-- thread or ring line. For a player the owner's last reports from before the teleport may still arrive, so
-- the crossing tests skip them for RELOCATE_GRACE seconds.
function AriadneService.Relocated(model: Model?)
	if not model then
		return
	end
	local p = positionOf(model)
	if p then
		last[model] = floorOf(p)
		relocated[model] = now() + RELOCATE_GRACE
	end
end

local function onDied(model: Model, _killer: Model?)
	clearSpindles(model, "Died")
	reels[model] = nil
	for _, ring in labyrinths do
		if ring.Caster == model then
			endLabyrinth(ring, "Died")
		end
	end
end

-- ------------------------------------------------------------------ Silk Swing

-- Silk Swing (AbilityHandlers' dash): the destination, announcing the anchor it zips to.
function AriadneService.Swing(context, origin: Vector3): Vector3
	local caster: Model = context.Caster
	local resolved = AriadneLogic.Swing(caster, context.Definition, origin, context.Direction, context.AimPoint)
	CombatEvent:FireAllClients("SwingAnchored", {
		Caster = caster,
		AbilityId = context.Definition.Id,
		From = origin,
		To = resolved.Destination,
		Anchor = resolved.Anchor,
		SpindleId = resolved.SpindleId,
	})
	return resolved.Destination
end

-- ------------------------------------------------------------------ start

function AriadneService.Start()
	table.insert(CombatService.DiedListeners, onDied)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < TICK then
			return
		end
		acc = math.min(acc - TICK, TICK)
		local ok, err = pcall(tick)
		if not ok then
			warn("[AriadneService] tick:", err)
		end
	end)
	-- forget combatants that left the world (keys of the per-model tables)
	task.spawn(function()
		while true do
			task.wait(5)
			for model in crossedKeys do
				if not model.Parent then
					local key = "/" .. crossedKeys[model]
					crossedKeys[model] = nil
					for k in crossed do
						if string.sub(k, -#key) == key then
							crossed[k] = nil
						end
					end
				end
			end
			for model, untilAt in relocated do
				if not model.Parent or now() > untilAt then
					relocated[model] = nil
				end
			end
			for caster, entry in reels do
				if not caster.Parent or not entry.Target.Parent then
					reels[caster] = nil
				end
			end
		end
	end)
end

return AriadneService
