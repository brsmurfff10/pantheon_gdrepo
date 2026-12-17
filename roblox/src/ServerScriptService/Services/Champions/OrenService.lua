-- Oren, the Inkblade: the parts of his kit no generic handler covers (AbilityHandlers / CounterService route
-- here). Ported from the Godot build (pantheon/scripts/server/oren_service.gd), which is the source of truth.
--
-- Ink strokes: every Brushstroke hit (definition.InkStroke, via AbilityHandlers' Hit) and every enemy an Ink
-- Lunge cuts through gets one stroke, at most MAX_STROKES, all lapsing STROKE_LIFE seconds after the last one
-- painted. Replicated as the target's attributes "InkStrokes" (count, nil at 0) and "InkStrokesBy" (the
-- painter's Name: attributes cannot hold Instances), plus an InkStroke event, so every client draws the marks.
-- Riposte (Counter, reaction Riposte): the first blocked melee / projectile hit; an attacker within Range is
-- dashed to (stopping Distance short) and cut for Damage + Stun, their strokes set to Strokes. Out of range:
-- only the block.
-- Ink Lunge (DirectionalDash + PassEnemies + Recast): every enemy within Reach of the path is cut once as he
-- passes (Damage + a stroke). The generic Recast snaps him back to where he started (AbilityService).
-- Seal (SelfBuff + Seal): the enemy nearest the cursor within Range takes DamagePerStroke x strokes, strokes
-- consumed; at MAX_STROKES also Stun. No target / no strokes: nothing, Refund of the cooldown returned.
-- Final Calligraphy (SelfBuff + Final, after its cast): up to Max enemies within Range, nearest first; he is
-- invulnerable and locked (Dashing) while he flickers to each (Flicker s apiece) and for the Freeze beat, then
-- every cut lands at once (Damage; MAX_STROKES -> sealed too). He stays where he cast it (no relocation).
-- Ink Step (TargetedDash + InkPool): a pool of Radius at the start point for Duration; enemies inside are
-- Slowed (Multiplier) while in it and for Linger after.
--
-- Events (combatants are Models): InkStroke, Riposte, LungeCut, Sealed, SealFizzled, FinalStarted,
-- FinalFlicker, FinalCompleted, FinalFizzled, InkPool, InkPoolEnded (plus the generic Dash / CounterStarted /
-- Countered / StatusApplied).
-- Bot-facing helpers (BotService): Strokes, MaxStrokes (also MAX_STROKES), SealTarget, FinalTargets,
-- FinalsActive, Pools.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CooldownService = require(Services.CooldownService)
local MovementValidationService = require(Services.MovementValidationService)
local LagCompensation = require(Services.LagCompensation)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status

local MAX_STROKES = 3
local STROKE_LIFE = 4.0
local POOL_TICK = 0.1

local OrenService = {}
OrenService.MaxStrokes = MAX_STROKES
OrenService.MAX_STROKES = MAX_STROKES -- (the Godot constant's name, for code ported verbatim)
OrenService.StrokeLife = STROKE_LIFE

type StrokeEntry = { Count: number, Until: number, By: Model? }
type Pool = {
	Id: number,
	Caster: Model,
	Position: Vector3,
	Radius: number,
	Until: number,
	Multiplier: number,
	Linger: number,
	Definition: any,
	Slowed: { [Model]: number },
}

local strokes: { [Model]: StrokeEntry } = setmetatable({}, { __mode = "k" }) :: any
local pools: { [number]: Pool } = {}
local nextPool = 0
local finals: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any -- caster -> true while flickering

-- The server's own monotonic clock (Godot's Sched.clock); nothing here is compared with client times.
local function now(): number
	return os.clock()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function floorPoint(v: Vector3): Vector3
	return Vector3.new(v.X, Config.Arena.FloorY, v.Z)
end

local function rootOf(model: Model?): BasePart?
	local record = CombatService.Get(model)
	return if record then record.Root else nil
end

local function positionOf(model: Model): Vector3
	local root = rootOf(model)
	return if root then root.Position else model:GetPivot().Position
end

local function facingOf(model: Model): Vector3
	local root = rootOf(model)
	local look = if root then flat(root.CFrame.LookVector) else Vector3.zero
	return if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
end

-- A living, affectable enemy of `caster` (not an objective, not underground).
local function isEnemy(caster: Model, model: Model?): boolean
	if not model then
		return false
	end
	local record = CombatService.Get(model)
	if not record or not record.Alive or model == caster or model:GetAttribute("Objective") == true then
		return false
	end
	return CombatService.CanAffect(caster, model, "Enemies") and not CharacterStateService.Has(model, Status.Burrowed)
end

local function handlers(): any
	-- lazily: AbilityHandlers requires CounterService, which reaches back here
	return require(Services.AbilityHandlers) :: any
end

-- Server-authorised relocation, facing `look` (CounterService's teleport).
local function teleport(model: Model, destination: Vector3, look: Vector3)
	local root = rootOf(model)
	if not root then
		return
	end
	local position = Vector3.new(destination.X, root.Position.Y, destination.Z)
	local facing = if flat(look).Magnitude > 0.01 then flat(look).Unit else facingOf(model)
	local cframe = CFrame.lookAt(position, position + facing)
	if MovementValidationService.IsTracked(model) then
		MovementValidationService.Teleport(model, cframe)
	else
		model:PivotTo(cframe)
	end
end

-- ------------------------------------------------------------------ strokes

-- The target's live ink strokes (0..3).
function OrenService.Strokes(target: Model?): number
	if not target then
		return 0
	end
	local entry = strokes[target]
	if entry == nil or now() > entry.Until then
		return 0
	end
	return entry.Count
end

local function publish(target: Model, count: number, by: Model?)
	target:SetAttribute("InkStrokes", if count > 0 then count else nil)
	target:SetAttribute("InkStrokesBy", if count > 0 and by then by.Name else nil)
	CombatEvent:FireAllClients("InkStroke", {
		Target = target,
		Source = by,
		Count = count,
		Life = STROKE_LIFE,
	})
end

-- Sets the target's strokes to `count` (clamped), refreshing their life; 0 clears them.
function OrenService.SetStrokes(target: Model?, count: number, by: Model?)
	if not target then
		return
	end
	count = math.clamp(math.floor(count), 0, MAX_STROKES)
	if count <= 0 then
		if strokes[target] ~= nil then
			strokes[target] = nil
			publish(target, 0, by)
		end
		return
	end
	local entry: StrokeEntry = { Count = count, Until = now() + STROKE_LIFE, By = by }
	strokes[target] = entry
	publish(target, count, by)
	task.delay(STROKE_LIFE + 0.02, function()
		if strokes[target] == entry then
			strokes[target] = nil
			publish(target, 0, by)
		end
	end)
end

-- One more stroke (a Brushstroke hit, an Ink Lunge cut). Only on a living, affectable enemy.
function OrenService.AddStroke(caster: Model, target: Model)
	if not isEnemy(caster, target) then
		return
	end
	OrenService.SetStrokes(target, OrenService.Strokes(target) + 1, caster)
end

local function onDied(model: Model, _killer: Model?)
	if strokes[model] ~= nil then
		strokes[model] = nil
		publish(model, 0, nil)
	end
	finals[model] = nil
end

-- ------------------------------------------------------------------ Riposte

-- The counter's reaction: dash to an attacker in range and cut them; else only the block (CounterService).
function OrenService.Riposte(model: Model, attacker: Model, definition, settings)
	local root = rootOf(model)
	local enemyRoot = rootOf(attacker)
	if not root or not enemyRoot then
		return
	end
	local from = root.Position
	local offset = flat(enemyRoot.Position - from)
	local gap = offset.Magnitude
	local inRange = gap <= settings.Range + Config.Combat.HitboxRadius * 0.5 + CombatService.HitboxBonus(attacker) and CombatService.IsAlive(attacker)
	local to = from
	if inRange then
		local direction = if gap > 0.05 then offset.Unit else facingOf(model)
		local run = gap - settings.Distance
		if run > 0.3 then
			to = ArenaQuery.ResolveSweep(from, direction, run, Config.Combat.CharacterRadius)
			MovementValidationService.GrantDisplacement(model, run + 3, 1)
			teleport(model, to, direction)
		elseif not (CombatService.Get(model) :: any).Player then
			-- close enough already: only turn to face them (a player's own client turns them to the cut)
			teleport(model, from, direction)
		end
	end
	CombatEvent:FireAllClients("Riposte", {
		Caster = model,
		Target = attacker,
		AbilityId = definition.Id,
		From = from,
		To = to,
		InRange = inRange,
	})
	if not inRange then
		return
	end
	CombatService.ApplyDamage({
		Target = attacker,
		Source = model,
		Amount = settings.Damage,
		AbilityId = definition.Id,
		DamageType = definition.DamageType,
	})
	if CombatService.IsAlive(attacker) then
		CombatService.ApplyStatus(model, attacker, Status.Stunned, settings.Stun)
		if not CharacterStateService.Has(attacker, Status.Invulnerable) then
			OrenService.SetStrokes(attacker, settings.Strokes or MAX_STROKES, model)
		end
	end
end

-- ------------------------------------------------------------------ Ink Lunge

-- Each enemy within Reach of the lunge path is cut once as he passes it: Damage + a stroke (melee: counterable).
function OrenService.Lunge(context, origin: Vector3, destination: Vector3, duration: number)
	local caster: Model = context.Caster
	local definition = context.Definition
	local passing = definition.PassEnemies
	local path = flat(destination - origin)
	local length = path.Magnitude
	local direction: Vector3 = if length > 0.01 then path / length else context.Direction
	local reach = passing.Reach + Config.Combat.HitboxRadius * 0.5
	local rewind: number = context.Rewind or 0
	for model, record in CombatService.GetCombatants() do
		if not isEnemy(caster, model) then
			continue
		end
		local seen: Vector3 = record.Root.Position
		if rewind > 0 then
			seen = LagCompensation.PositionAt(model, rewind) or seen
		end
		local offset = flat(seen - origin)
		local along = offset:Dot(direction)
		if along < -1 or along > length + 1 then
			continue
		end
		local clamped = math.clamp(along, 0, length)
		if (offset - direction * clamped).Magnitude > reach + CombatService.HitboxBonus(model) then
			continue
		end
		local victim = model
		local at = definition.Dash.Startup + duration * (clamped / math.max(length, 0.01))
		task.delay(at, function()
			if not CombatService.IsAlive(victim) or not CombatService.IsAlive(caster) then
				return
			end
			if handlers().Hit(context, victim, passing.Damage, CombatTypes.Delivery.Melee) then
				return -- countered (otherwise the handler's InkStroke already painted)
			end
			CombatEvent:FireAllClients("LungeCut", { Caster = caster, Target = victim, AbilityId = definition.Id })
		end)
	end
end

-- ------------------------------------------------------------------ Seal

-- The enemy nearest `aim` within `range` studs of the caster (hitbox edge), or nil.
function OrenService.SealTarget(caster: Model, aim: Vector3, range: number): Model?
	local best: Model? = nil
	local bestDistance = math.huge
	local reach = range + Config.Combat.HitboxRadius * 0.5
	local from = positionOf(caster)
	for model, record in CombatService.GetCombatants() do
		if not isEnemy(caster, model) then
			continue
		end
		if flat(record.Root.Position - from).Magnitude > reach + CombatService.HitboxBonus(model) then
			continue
		end
		local d = flat(record.Root.Position - aim).Magnitude
		if d < bestDistance then
			best = model
			bestDistance = d
		end
	end
	return best
end

-- A seal landing on `target` carrying `count` strokes: `damage`, strokes consumed, stunned at MAX_STROKES.
local function stamp(caster: Model, target: Model, count: number, definition, damage: number, stun: number, kind: string)
	OrenService.SetStrokes(target, 0, caster)
	if damage > 0 then
		CombatService.ApplyDamage({
			Target = target,
			Source = caster,
			Amount = damage,
			AbilityId = definition.Id,
			DamageType = definition.DamageType,
		})
	end
	local stunned = false
	if count >= MAX_STROKES and CombatService.IsAlive(target) then
		stunned = CombatService.ApplyStatus(caster, target, Status.Stunned, stun)
	end
	CombatEvent:FireAllClients(kind, {
		Caster = caster,
		Target = target,
		AbilityId = definition.Id,
		Strokes = count,
		Damage = damage,
		Stunned = stunned,
		Duration = if stunned then stun else 0,
		Position = positionOf(target),
	})
end

function OrenService.Seal(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Seal
	local aim: Vector3 = context.AimPoint or positionOf(caster)
	local target = OrenService.SealTarget(caster, aim, settings.Range)
	local count = if target then OrenService.Strokes(target) else 0
	if target == nil or count <= 0 then
		-- nothing to seal: part of the cooldown back
		local slot: string = context.Slot or "E"
		if slot ~= "Forced" then
			CooldownService.Start(caster, slot, definition.Cooldown * (1 - (settings.Refund or 0.5)), context.Player)
		end
		CombatEvent:FireAllClients("SealFizzled", {
			Caster = caster,
			AbilityId = definition.Id,
			Target = target,
			Position = if target then positionOf(target) else aim,
		})
		return
	end
	stamp(caster, target, count, definition, settings.DamagePerStroke * count, settings.Stun, "Sealed")
end

-- ------------------------------------------------------------------ Final Calligraphy

function OrenService.FinalsActive(caster: Model?): boolean
	return caster ~= nil and finals[caster] == true
end

-- Up to Max enemies within Range of `centre`, nearest first.
function OrenService.FinalTargets(caster: Model, settings, centre: Vector3): { Model }
	local near: { { Distance: number, Model: Model } } = {}
	local reach = settings.Range + Config.Combat.HitboxRadius * 0.5
	for model, record in CombatService.GetCombatants() do
		if isEnemy(caster, model) then
			local d = flat(record.Root.Position - centre).Magnitude
			if d <= reach + CombatService.HitboxBonus(model) then
				table.insert(near, { Distance = d, Model = model })
			end
		end
	end
	table.sort(near, function(a, b)
		return a.Distance < b.Distance
	end)
	local out: { Model } = {}
	for i = 1, math.min(#near, settings.Max) do
		table.insert(out, near[i].Model)
	end
	return out
end

function OrenService.Final(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Final
	local origin = floorPoint(positionOf(caster))
	local targets = OrenService.FinalTargets(caster, settings, origin)
	if #targets == 0 then
		local slot: string = context.Slot or "R"
		if slot ~= "Forced" then
			CooldownService.Reset(caster, slot, context.Player)
		end
		CombatEvent:FireAllClients("FinalFizzled", { Caster = caster, AbilityId = definition.Id })
		return
	end
	local flicker: number = settings.Flicker
	local total = flicker * #targets + settings.Freeze
	CombatService.ApplyStatus(nil, caster, Status.Invulnerable, total + 0.05)
	CharacterStateService.Apply(caster, Status.Dashing, total + 0.05)
	finals[caster] = true
	local spots: { Vector3 } = {}
	for i, target in targets do
		spots[i] = positionOf(target)
	end
	CombatEvent:FireAllClients("FinalStarted", {
		Caster = caster,
		AbilityId = definition.Id,
		Origin = origin,
		Targets = targets,
		Positions = spots,
		Flicker = flicker,
		Freeze = settings.Freeze,
	})
	for i, victim in targets do
		task.delay(flicker * (i - 1), function()
			if CombatService.IsAlive(caster) and CombatService.Get(victim) then
				local previous = targets[i - 1]
				local from = origin
				if previous and CombatService.Get(previous) then
					from = positionOf(previous)
				end
				CombatEvent:FireAllClients("FinalFlicker", {
					Caster = caster,
					Target = victim,
					Index = i - 1, -- 0-based, as the Godot event
					Position = positionOf(victim),
					From = from,
				})
			end
		end)
	end
	task.delay(total, function()
		finals[caster] = nil
		if not CombatService.IsAlive(caster) then
			return
		end
		local hits: { Model } = {}
		local sealed: { Model } = {}
		for _, victim in targets do
			if not CombatService.IsAlive(victim) or CharacterStateService.Has(victim, Status.Burrowed) then
				continue
			end
			local count = OrenService.Strokes(victim)
			table.insert(hits, victim)
			CombatService.ApplyDamage({
				Target = victim,
				Source = caster,
				Amount = settings.Damage,
				AbilityId = definition.Id,
				DamageType = definition.DamageType,
			})
			if count >= MAX_STROKES then
				table.insert(sealed, victim)
				if CombatService.IsAlive(victim) then
					stamp(caster, victim, count, definition, 0, settings.Stun, "Sealed")
				end
			end
		end
		CombatEvent:FireAllClients("FinalCompleted", {
			Caster = caster,
			AbilityId = definition.Id,
			Origin = origin,
			Hits = hits,
			Sealed = sealed,
		})
	end)
end

-- ------------------------------------------------------------------ Ink Step

function OrenService.Pool(context, origin: Vector3)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.InkPool
	nextPool += 1
	local id = nextPool
	local entry: Pool = {
		Id = id,
		Caster = caster,
		Position = floorPoint(origin),
		Radius = settings.Radius,
		Until = now() + settings.Duration,
		Multiplier = settings.Multiplier,
		Linger = settings.Linger,
		Definition = definition,
		Slowed = {},
	}
	pools[id] = entry
	CombatEvent:FireAllClients("InkPool", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		Position = entry.Position,
		Radius = entry.Radius,
		Duration = settings.Duration,
	})
	task.delay(settings.Duration, function()
		if pools[id] then
			pools[id] = nil
			CombatEvent:FireAllClients("InkPoolEnded", { Id = id, Caster = caster })
		end
	end)
end

-- The live pools: { {Id, Caster, Position, Radius, Until, ...} } (bots, tests).
function OrenService.Pools(): { Pool }
	local out: { Pool } = {}
	for _, entry in pools do
		table.insert(out, entry)
	end
	return out
end

local function tickPools()
	if next(pools) == nil then
		return
	end
	local t = now()
	for _, entry in pools do
		local caster = entry.Caster
		if not CombatService.Get(caster) then
			continue
		end
		local reach = entry.Radius + Config.Combat.HitboxRadius * 0.5
		for model, record in CombatService.GetCombatants() do
			if not isEnemy(caster, model) or flat(record.Root.Position - entry.Position).Magnitude > reach + CombatService.HitboxBonus(model) then
				continue
			end
			-- the slow runs while they wade and Linger after; re-applied before it lapses (a few events a second)
			local untilAt = entry.Slowed[model] or 0
			if untilAt - t > 0.25 then
				continue
			end
			local duration = entry.Linger + POOL_TICK * 3
			if CombatService.ApplyStatus(caster, model, Status.Slowed, duration) then
				CharacterStateService.BeginSlow(model, duration, entry.Multiplier)
				entry.Slowed[model] = t + duration
			end
		end
	end
end

function OrenService.Start()
	table.insert(CombatService.DiedListeners, onDied)
	task.spawn(function()
		while true do
			task.wait(POOL_TICK)
			local ok, err = pcall(tickPools)
			if not ok then
				warn("[OrenService] pool tick failed:", err)
			end
		end
	end)
end

return OrenService
