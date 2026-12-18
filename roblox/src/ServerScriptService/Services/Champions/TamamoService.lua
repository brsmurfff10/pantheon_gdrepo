-- Tamamo, the Foxfire Trickster (ranged assassin): the parts of her kit no generic handler covers (AbilityHandlers
-- and AbilityService route here). Port of pantheon/scripts/server/tamamo_service.gd. Settings: AbilityDefinitions
-- (FoxfireWisp.Wisp, KitsuneBi.Lanterns, MirrorFox.MirrorFox, FoxMaskCharm.Charm, ShrineGates.Gates,
-- SwapStep.SwapStep) and ChampionDefinitions Tamamo.Passive.NineTails.
--
-- NINE TAILS (passive): attribute Tails, set to Max (9) at every spawn (CombatService.Register). Abilities with
--   "Tails": n spend n right after their cooldown starts (AbilityService; a cast she cannot pay is refused
--   "NoTails"; a cancelled wind-up gives them back). REGEN: while below Max one tail regrows every Regen s; the
--   clock starts when she drops below Max and restarts each time she is back at Max. At Tails >= PierceAt her
--   wisps pierce.
-- Foxfire Wisp (LMB): a projectile launched LaunchAngle off the aim, alternating sides shot to shot, steering
--   toward the aim point at TurnRate (TamamoLogic.SteerStep; ProjectileService Steer). Every SplitEvery-th wisp (a
--   per-caster count, reset after CounterReset s without a wisp) splits on its first enemy hit into Split.Count
--   mini-flames fanned over Split.Spread round its direction (the struck enemy ignored). Styles "Wisp" / "Wisp3"
--   (+ "P" when piercing), minis "WispMini".
-- Kitsune-bi (RMB): three lanterns in a triangle round the target point; after Delay each fires a bolt (Style
--   "Lantern") at the nearest enemy it can see within Reach (none: it fizzles).
-- Mirror Fox (Q): a decoy combatant (SummonService, ChampionId TamamoClone, attribute Decoy = a clone id; her
--   attribute MirrorFox = the same id) with her health attributes and tails. It runs to her cursor (at most Run
--   studs), then moves as she moves, facing where she last aimed, and fires a DamageScale wisp (credited to her)
--   whenever she fires one (same side / split / pierce as hers). It ends after Hits damaging hits, Duration s, her
--   death / leaving, or a new Mirror Fox. Not a round fighter (MatchService counts participants only);
--   CombatService gives no stats against it (attribute Decoy); allied projectiles pass through it.
-- Fox Mask Charm (E): a projectile (Style "Mask"); the first enemy hit takes Damage and is Charmed for Duration
--   (no abilities, a disable; Invulnerable / Unstoppable refuse it) and is walked toward her at Walk x its move
--   speed (forced pushes every 0.1 s, stopping Gap studs short). Its next damaging hit within Window s (from the
--   end of the charm; attribute CharmWeak = until, server time) deals Weaken less.
-- Hundred Shrine Gates (R): a corridor of Count torii gates along the aim (gate 1 First studs out, the last at
--   Length; cut short by walls), rising Rise s apart. Enemies in the corridor take DamagePerTick every Tick for
--   Duration. Each gate she runs through (its plane crossed within Width/2 of the centre line) gives back a tail
--   and Haste, once per gate.
-- Swap Step (Space): with her Mirror Fox alive she and the clone trade places after SwapStartup; otherwise the
--   plain dash (AbilityHandlers).
--
-- Events (combatants are Models): LanternsPlaced, LanternsFired, MirrorFoxSpawned, MirrorFoxEnded, Charmed,
-- CharmWeakUsed, SwapStep, SwapStepped, GatesRaised, GatesTick, GatePassed, GatesEnded (+ AbilityFired for the
-- clone's wisps, Hasted).
--
-- Any Vessel (Pantheon Online loadouts): tails are Tamamo's Vessel passive. A body without the Tails attribute casts
-- her abilities without paying tails (AbilityService) and SetTails never gives it the attribute; Mirror Fox is a
-- Codex signature (her body).
--
-- Bot-facing helpers (bot_service.gd): CloneOf(caster), Corridors(), InCorridor(entry, position), Charmed(model),
-- LanternTarget(caster, from, reach), Tally (FoolRolls / Fooled are counted by BotService).

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local TamamoLogic = require(ReplicatedStorage.Shared.Champions.TamamoLogic)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local ProjectileService = require(Services.ProjectileService)
local ForcedMovementService = require(Services.ForcedMovementService)
local MovementValidationService = require(Services.MovementValidationService)
local SummonService = require(Services.SummonService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status
local PROJECTILE = CombatTypes.Delivery.Projectile

local TICK = 0.05
local CHARM_STEP = 0.1

local TamamoService = {}

-- tests / bots (bot_test prints it; BotService counts FoolRolls / Fooled)
TamamoService.Tally = {
	Clones = 0,
	CloneHits = 0,
	Fooled = 0,
	FoolRolls = 0,
	GatesPassed = 0,
	TailsSpent = 0,
	Splits = 0,
	Charms = 0,
	Swaps = 0,
	Lanterns = 0,
}
TamamoService.WispLog = {} :: { { any } } -- tests: { shooter, style, split }

type CloneEntry = {
	Id: number,
	Clone: Model,
	Caster: Model,
	Until: number,
	Hits: number,
	Phase: string,
	Run: Vector3,
	RunUntil: number,
	LastPos: Vector3,
	HerVel: Vector3,
	LastAim: Vector3,
	LastFacing: Vector3?,
	Settings: any,
}

local regen: { [Model]: number } = {} -- caster -> next regrowth (os.clock)
local wisps: { [Model]: { Count: number, Side: number, LastAt: number } } = {}
local clones: { [Model]: CloneEntry } = {} -- clone -> entry
local cloneOf: { [Model]: Model } = {} -- caster -> clone
local charms: { [Model]: { Target: Model, Caster: Model, Until: number, NextStep: number, Settings: any } } = {}
local weak: { [Model]: { Until: number, Weaken: number, Token: number } } = {}
local gates: { [number]: any } = {}
local nextId = 0

local handlersModule: any = nil
local function handlers(): any
	if not handlersModule then
		handlersModule = require(Services.AbilityHandlers)
	end
	return handlersModule
end

local function now(): number
	return os.clock()
end

local function newId(): number
	nextId += 1
	return nextId
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function flatUnit(v: Vector3, fallback: Vector3?): Vector3
	local f = flat(v)
	if f.Magnitude > 1e-4 then
		return f.Unit
	end
	return fallback or Vector3.new(0, 0, -1)
end

local function floorPoint(v: Vector3): Vector3
	return Vector3.new(v.X, Config.Arena.FloorY, v.Z)
end

local function rootOf(model: Model?): BasePart?
	local combatant = CombatService.Get(model)
	if combatant and combatant.Root.Parent then
		return combatant.Root
	end
	return nil
end

local function positionOf(model: Model): Vector3
	local root = rootOf(model)
	return if root then root.Position else Vector3.zero
end

local function facingOf(model: Model): Vector3
	local root = rootOf(model)
	return if root then flatUnit(root.CFrame.LookVector) else Vector3.new(0, 0, -1)
end

local function setFacing(model: Model, direction: Vector3)
	local root = rootOf(model)
	local d = flat(direction)
	if root and d.Magnitude > 1e-3 then
		local p = root.Position
		root.CFrame = CFrame.lookAt(p, p + d.Unit)
	end
end

-- Present and not removed (the Godot build's is_instance_valid and not removed).
local function present(model: Model?): boolean
	return model ~= nil and model.Parent ~= nil and CombatService.Get(model) ~= nil
end

local function enemy(caster: Model, model: Model): boolean
	return model ~= caster and CombatService.IsAlive(model) and CombatService.CanAffect(caster, model, "Enemies")
		and not CharacterStateService.Has(model, Status.Burrowed) and not CharacterStateService.Has(model, Status.Phased)
end

local function sight(a: Vector3, b: Vector3): boolean
	local h = Config.Arena.FloorY + Config.Combat.ProjectileHeight
	return not ArenaQuery.IsBlocked(Vector3.new(a.X, h, a.Z), Vector3.new(b.X, h, b.Z))
end

-- BotIntel's danger map, when that service exists.
local function markDanger(caster: Model, position: Vector3, radius: number, duration: number)
	local module = Services:FindFirstChild("BotIntel")
	if module then
		local intel = require(module) :: any
		if intel.Mark then
			intel.Mark(caster, position, radius, duration)
		end
	end
end

-- AriadneService.Relocated (her threads re-anchor to a teleported body), when that service has it.
local function relocated(model: Model)
	local module = script.Parent:FindFirstChild("AriadneService")
	if module then
		local ariadne = require(module) :: any
		if ariadne.Relocated then
			ariadne.Relocated(model)
		end
	end
end

-- A server-side relocation that keeps movement validation in sync.
local function teleport(model: Model, destination: Vector3)
	local root = rootOf(model)
	if not root then
		return
	end
	local cframe = CFrame.new(destination.X, root.Position.Y, destination.Z) * root.CFrame.Rotation
	if MovementValidationService.IsTracked(model) then
		MovementValidationService.Teleport(model, cframe)
	else
		root.AssemblyLinearVelocity = Vector3.zero
		model:PivotTo(cframe)
	end
end

-- ------------------------------------------------------------------ Nine Tails

local function cloneEntryOf(caster: Model?): CloneEntry?
	if not caster then
		return nil
	end
	local clone = cloneOf[caster]
	if not clone then
		return nil
	end
	local e = clones[clone]
	if not e or not present(e.Clone) then
		return nil
	end
	return e
end

function TamamoService.SetTails(model: Model?, n: number)
	if not present(model) then
		return
	end
	local m = model :: Model
	if m:GetAttribute("Tails") == nil then
		-- not a body with Nine Tails (another Vessel casting her abilities, Pantheon Online): no tails to set
		return
	end
	n = math.clamp(math.floor(n), 0, TamamoLogic.MaxTails())
	if m:GetAttribute("Tails") ~= n then
		m:SetAttribute("Tails", n)
	end
	local e = cloneEntryOf(m)
	if e and e.Clone:GetAttribute("Tails") ~= n then
		e.Clone:SetAttribute("Tails", n)
	end
end

function TamamoService.CanPay(model: Model, definition): boolean
	return TamamoLogic.CanPay(model, definition)
end

-- Spends what `definition` costs (after its cooldown started).
function TamamoService.Spend(model: Model, definition)
	local n = TamamoLogic.Cost(definition)
	if n <= 0 or not present(model) then
		return
	end
	TamamoService.Tally.TailsSpent += n
	TamamoService.SetTails(model, TamamoLogic.Tails(model) - n)
end

-- Gives back what a cancelled wind-up spent.
function TamamoService.Refund(model: Model, definition)
	local n = TamamoLogic.Cost(definition)
	if n > 0 and present(model) and model:GetAttribute("Tails") ~= nil then
		TamamoService.SetTails(model, TamamoLogic.Tails(model) + n)
	end
end

local function tickRegen(t: number)
	local maxTails = TamamoLogic.MaxTails()
	local period = TamamoLogic.RegenTime()
	for model, combatant in CombatService.GetCombatants() do
		if not combatant.Alive or CombatService.PassiveOf(model) ~= "Tamamo" then -- Nine Tails (Online: the patron's)
			continue
		end
		local n = TamamoLogic.Tails(model)
		if n >= maxTails then
			regen[model] = nil
			continue
		end
		local due = regen[model]
		if not due then
			regen[model] = t + period
		elseif t >= due then
			TamamoService.SetTails(model, n + 1)
			if n + 1 >= maxTails then
				regen[model] = nil
			else
				regen[model] = due + period
			end
		end
	end
end

-- ------------------------------------------------------------------ Foxfire Wisp

local function split(shooter: Model, ctx, at: Vector3, heading: Vector3, struck: Model, scale: number)
	if not present(shooter) then
		return
	end
	local definition = ctx.Definition
	local s = definition.Wisp.Split
	local count = s.Count or 3
	local spread = s.Spread or 80
	local damage = s.Damage * scale
	local d = table.clone(definition)
	d.Damage = damage
	local mctx = table.clone(ctx)
	mctx.Definition = d
	local function onHit(target: Model, _position: Vector3): boolean
		return handlers().Hit(mctx, target, damage, PROJECTILE, {})
	end
	TamamoService.Tally.Splits += 1
	local base = flatUnit(heading)
	for i = 0, count - 1 do
		local angle = if count > 1 then -spread * 0.5 + spread * i / math.max(count - 1, 1) else 0
		ProjectileService.Fire({
			Owner = shooter,
			AbilityId = definition.Id,
			Origin = at,
			Direction = flatUnit(CFrame.fromAxisAngle(Vector3.yAxis, math.rad(angle)):VectorToWorldSpace(base)),
			Speed = s.Speed,
			Radius = s.Radius,
			Range = s.Range,
			Pierce = false,
			Affects = definition.Affects,
			Style = "WispMini",
			OnHit = onHit,
			Ignore = { struck },
		})
	end
end

-- One wisp from `shooter` (Tamamo or her clone), credited to `caster`.
local function fireWisp(shooter: Model, caster: Model, context, aim: Vector3, isSplit: boolean, side: number, scale: number)
	local shooterRoot = rootOf(shooter)
	if not shooterRoot then
		return
	end
	local definition = context.Definition
	local p = definition.Projectile
	local w = definition.Wisp
	local from = shooterRoot.Position
	local aimDir = flatUnit(aim - from, facingOf(shooter))
	local dir = TamamoLogic.LaunchDirection(aimDir, side, w.LaunchAngle or 12)
	local pierce = TamamoLogic.Pierces(TamamoLogic.Tails(caster))
	local style = (if isSplit then "Wisp3" else "Wisp") .. (if pierce then "P" else "")
	local damage = definition.Damage * scale
	local d = table.clone(definition)
	d.Damage = damage
	local ctx = table.clone(context)
	ctx.Definition = d
	local run = { Split = isSplit, Id = 0 }
	local function onHit(target: Model, position: Vector3): boolean
		local countered = handlers().Hit(ctx, target, damage, PROJECTILE, {})
		if not countered and run.Split then
			run.Split = false
			local flying = ProjectileService.GetProjectile(run.Id)
			local heading = if flying then flying.Direction else flatUnit(position - from, dir)
			split(shooter, ctx, position, heading, target, scale)
		end
		return countered
	end
	table.insert(TamamoService.WispLog, { shooter, style, isSplit })
	if #TamamoService.WispLog > 64 then
		table.remove(TamamoService.WispLog, 1)
	end
	run.Id = ProjectileService.Fire({
		Owner = shooter,
		AbilityId = definition.Id,
		Origin = from,
		Direction = dir,
		Speed = p.Speed,
		Radius = p.Radius,
		Range = p.Range,
		Pierce = pierce,
		Affects = definition.Affects,
		Style = style,
		OnHit = onHit,
		Steer = { Point = aim, Rate = math.rad(w.TurnRate or 70), Stop = w.Stop or 2 },
	})
end

function TamamoService.Wisp(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local w = definition.Wisp
	local every = w.SplitEvery or 3
	local t = now()
	local entry = wisps[caster]
	if not entry or t - entry.LastAt > (w.CounterReset or 3) then
		entry = { Count = 0, Side = -1, LastAt = t }
		wisps[caster] = entry
	end
	entry.Count = entry.Count % every + 1
	entry.Side = -entry.Side
	entry.LastAt = t
	local isSplit = entry.Count == every
	local aim = floorPoint(context.AimPoint or (positionOf(caster) + context.Direction * 20))
	fireWisp(caster, caster, context, aim, isSplit, entry.Side, 1)
	-- the Mirror Fox mimics it from where it stands
	local e = cloneEntryOf(caster)
	if e then
		e.LastAim = aim
		local clone = e.Clone
		if CombatService.IsAlive(clone) then
			local dir = flatUnit(aim - positionOf(clone), facingOf(clone))
			setFacing(clone, dir)
			e.LastFacing = dir
			CombatEvent:FireAllClients("AbilityFired", {
				Caster = clone,
				AbilityId = definition.Id,
				ComboStep = 0,
				Direction = dir,
				TargetPoint = aim,
			})
			fireWisp(clone, caster, context, aim, isSplit, entry.Side, e.Settings.DamageScale or 0.5)
		end
	end
end

-- ------------------------------------------------------------------ Kitsune-bi

-- The enemy a lantern at `from` shoots: the nearest living, visible one within `reach` it can see; or nil.
function TamamoService.LanternTarget(caster: Model, from: Vector3, reach: number): Model?
	local best: Model? = nil
	local bestDistance = reach + Config.Combat.HitboxRadius * 0.5
	for model, combatant in CombatService.GetCombatants() do
		if not enemy(caster, model) or CharacterStateService.Has(model, Status.Invisible) then
			continue
		end
		local p = combatant.Root.Position
		local distance = flat(p - from).Magnitude - CombatService.HitboxBonus(model)
		if distance > bestDistance or not sight(from, p) then
			continue
		end
		best = model
		bestDistance = distance
	end
	return best
end

function TamamoService.Lanterns(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local s = definition.Lanterns
	local centre = floorPoint(context.TargetPoint)
	local points = TamamoLogic.LanternPoints(centre, context.Direction, s.Radius or 3)
	local delay = s.Delay
	local reach = s.Reach
	local id = newId()
	TamamoService.Tally.Lanterns += 1
	CombatEvent:FireAllClients("LanternsPlaced", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		Position = centre,
		Points = points,
		Delay = delay,
		Reach = reach,
	})
	task.delay(delay, function()
		local alive = CombatService.IsAlive(caster)
		-- false where a lantern found no one (a remote array cannot hold nil)
		local targets: { Model | boolean } = {}
		for i, pt in points do
			targets[i] = (if alive then TamamoService.LanternTarget(caster, pt, reach) else nil) or false
		end
		CombatEvent:FireAllClients("LanternsFired", { Id = id, Caster = caster, Targets = targets })
		if not alive then
			return
		end
		for i, from in points do
			local target = targets[i]
			if typeof(target) ~= "Instance" then
				continue
			end
			local targetRoot = rootOf(target :: Model)
			if not targetRoot then
				continue
			end
			local function onHit(model: Model, _position: Vector3): boolean
				return handlers().Hit(context, model, definition.Damage, PROJECTILE, {})
			end
			ProjectileService.Fire({
				Owner = caster,
				AbilityId = definition.Id,
				Origin = from,
				Direction = flatUnit(targetRoot.Position - from),
				Speed = s.Speed or 55,
				Radius = s.BoltRadius or 0.6,
				Range = reach + 4,
				Pierce = false,
				Affects = definition.Affects,
				Style = "Lantern",
				OnHit = onHit,
			})
		end
	end)
end

-- ------------------------------------------------------------------ Mirror Fox

-- Her living clone (server side), or nil.
function TamamoService.CloneOf(caster: Model?): Model?
	local e = cloneEntryOf(caster)
	return if e and CombatService.IsAlive(e.Clone) then e.Clone else nil
end

local function endClone(clone: Model, reason: string)
	local e = clones[clone]
	if not e then
		return
	end
	clones[clone] = nil
	local caster = e.Caster
	if cloneOf[caster] == clone then
		cloneOf[caster] = nil
	end
	if caster.Parent and caster:GetAttribute("MirrorFox") == e.Id then
		caster:SetAttribute("MirrorFox", nil)
	end
	if not clone.Parent then
		return
	end
	CombatEvent:FireAllClients("MirrorFoxEnded", {
		Clone = clone,
		Caster = caster,
		Reason = reason,
		Position = floorPoint(positionOf(clone)),
	})
	local humanoid = clone:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:Move(Vector3.zero)
	end
	local combatant = CombatService.Get(clone)
	if combatant and combatant.Alive then
		-- out of play at once (no Death event: it vanishes in a poof); the body lingers for the despawn
		combatant.Alive = false
		clone:SetAttribute("Dead", true)
		CharacterStateService.ClearAll(clone)
	end
	task.delay(0.3, function()
		SummonService.Despawn(clone)
	end)
end

function TamamoService.MirrorFox(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local s = definition.MirrorFox
	local combatant = CombatService.Get(caster)
	local root = rootOf(caster)
	if not combatant or not root then
		return
	end
	local old = cloneOf[caster]
	if old then
		endClone(old, "Replaced")
	end
	local aimDir = flatUnit(context.Direction, facingOf(caster))
	local side = Vector3.new(-aimDir.Z, 0, aimDir.X)
	local at = ArenaQuery.ResolveSweep(root.Position, side, s.Side or 1.5, Config.Combat.CharacterRadius)
	local tamamo = ChampionDefinitions.Tamamo
	local clone = SummonService.Spawn({
		Name = caster.Name,
		TeamId = combatant.TeamId,
		ChampionId = "TamamoClone",
		Position = at,
		Facing = facingOf(caster),
		MaxHealth = caster:GetAttribute("MaxHealth") or 185,
		MoveSpeed = (tamamo and tamamo.MoveSpeed) or 18.5,
	})
	for _, key in { "BaseMaxHealth", "MaxHealth", "Health", "Shield", "Tails" } do
		clone:SetAttribute(key, caster:GetAttribute(key))
	end
	local speedNow = caster:GetAttribute("MoveSpeed")
	local humanoid = clone:FindFirstChildOfClass("Humanoid")
	if typeof(speedNow) == "number" then
		clone:SetAttribute("MoveSpeed", speedNow)
		if humanoid then
			humanoid.WalkSpeed = speedNow
		end
	end
	if humanoid then
		humanoid.AutoRotate = false -- it faces where she aims, not where it walks
	end
	local id = newId()
	clone:SetAttribute("Decoy", id)
	clone:SetAttribute("SummonOwner", caster.Name)
	caster:SetAttribute("MirrorFox", id)

	local aim: Vector3 = context.AimPoint or (root.Position + aimDir * 10)
	local cloneAt = positionOf(clone)
	local to = flat(aim - cloneAt)
	local reach = math.min(to.Magnitude, s.Run)
	local run = floorPoint(ArenaQuery.ResolveSweep(cloneAt, flatUnit(to, aimDir), reach, Config.Combat.CharacterRadius))
	local speed = math.max(clone:GetAttribute("MoveSpeed") or 10, 1)
	local duration = s.Duration
	local t = now()
	clones[clone] = {
		Id = id,
		Clone = clone,
		Caster = caster,
		Until = t + duration,
		Hits = 0,
		Phase = "Run",
		Run = run,
		RunUntil = t + reach / speed + 0.6,
		LastPos = flat(root.Position),
		HerVel = Vector3.zero,
		LastAim = floorPoint(aim),
		Settings = s,
	}
	cloneOf[caster] = clone
	TamamoService.Tally.Clones += 1
	CombatEvent:FireAllClients("MirrorFoxSpawned", {
		Clone = clone,
		Caster = caster,
		Position = floorPoint(cloneAt),
		Run = run,
		Duration = duration,
	})
end

-- One frame of a clone: run to the cursor, then mirror her movement facing her last aim; ends it when due.
local function stepClone(clone: Model, e: CloneEntry, dt: number)
	local caster = e.Caster
	if not present(clone) then
		clones[clone] = nil
		if cloneOf[caster] == clone then
			cloneOf[caster] = nil
		end
		return
	end
	if not present(caster) or not CombatService.IsAlive(caster) then
		endClone(clone, "OwnerDied")
		return
	end
	local t = now()
	if t >= e.Until then
		endClone(clone, "Expired")
		return
	end
	if not CombatService.IsAlive(clone) then
		return
	end
	local herRoot = rootOf(caster)
	local cloneRoot = rootOf(clone)
	local humanoid = clone:FindFirstChildOfClass("Humanoid")
	if not herRoot or not cloneRoot or not humanoid then
		return
	end
	-- her planar velocity, smoothed (the Godot build differences her position; the replicated assembly
	-- velocity is the same thing without the spikes of a player's network updates or her teleports)
	local her = flat(herRoot.Position)
	if dt > 0 then
		e.HerVel = e.HerVel:Lerp(flat(herRoot.AssemblyLinearVelocity), math.min(1, dt * 12))
	end
	e.LastPos = her
	local speed = math.max(clone:GetAttribute("MoveSpeed") or 0, 0)
	local velocity = Vector3.zero
	local look: Vector3
	local mirroring = true
	if e.Phase == "Run" then
		local to = flat(e.Run - cloneRoot.Position)
		if to.Magnitude > 0.4 and t < e.RunUntil then
			velocity = to.Unit * speed
			look = to
			mirroring = false
		else
			e.Phase = "Mirror"
		end
	end
	if mirroring then
		local mv = e.HerVel
		if mv.Magnitude > speed then
			mv = if speed > 0 then mv.Unit * speed else Vector3.zero
		end
		if mv.Magnitude < 0.5 then
			mv = Vector3.zero
		end
		velocity = mv
		local toAim = flat(e.LastAim - cloneRoot.Position)
		look = if toAim.Magnitude > 0.5 then toAim else facingOf(caster)
	end
	if velocity.Magnitude > 0.01 then
		humanoid.WalkSpeed = velocity.Magnitude
		humanoid:Move(velocity.Unit, false)
	else
		humanoid:Move(Vector3.zero, false)
	end
	-- turn only on a visible change (writing the root's CFrame every frame fights the humanoid's own physics)
	local want = flatUnit(look :: Vector3, facingOf(clone))
	if not e.LastFacing or e.LastFacing:Dot(want) < 0.9995 then
		e.LastFacing = want
		setFacing(clone, want)
	end
end

local function onDamaged(target: Model, amount: number, _source: Model?, _abilityId: string?)
	if amount <= 0 then
		return
	end
	local e = clones[target]
	if not e or not CombatService.IsAlive(target) then
		return
	end
	e.Hits += 1
	TamamoService.Tally.CloneHits += 1
	if e.Hits >= (e.Settings.Hits or 2) then
		endClone(target, "Hits")
	end
end

-- ------------------------------------------------------------------ Fox Mask Charm

function TamamoService.CharmShot(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local p = definition.Projectile
	local function onHit(target: Model, _position: Vector3): boolean
		local countered = handlers().Hit(context, target, nil, PROJECTILE, {})
		if not countered and CombatService.IsAlive(target) and CombatService.IsAlive(caster) then
			TamamoService.Charm(caster, target, definition.Charm)
		end
		return countered
	end
	ProjectileService.Fire({
		Owner = caster,
		AbilityId = definition.Id,
		Origin = positionOf(caster),
		Direction = context.Direction,
		Speed = p.Speed,
		Radius = p.Radius,
		Range = p.Range,
		Pierce = false,
		Affects = definition.Affects,
		Style = "Mask",
		OnHit = onHit,
	})
end

function TamamoService.Charmed(model: Model?): boolean
	return model ~= nil and charms[model] ~= nil and CharacterStateService.Has(model, Status.Charmed)
end

-- Charms `target`: Charmed for Duration (walked toward `caster`), then weakened for Window s. Returns whether it
-- took.
function TamamoService.Charm(caster: Model, target: Model, s): boolean
	if target:GetAttribute("Objective") == true then
		return false
	end
	local duration = s.Duration
	if not CombatService.ApplyStatus(caster, target, Status.Charmed, duration) then
		return false
	end
	local t = now()
	charms[target] = { Target = target, Caster = caster, Until = t + duration, NextStep = 0, Settings = s }
	local window = s.Window or 3
	local token = newId()
	weak[target] = { Until = t + duration + window, Weaken = s.Weaken or 0.3, Token = token }
	target:SetAttribute("CharmWeak", workspace:GetServerTimeNow() + duration + window)
	TamamoService.Tally.Charms += 1
	CombatEvent:FireAllClients("Charmed", { Caster = caster, Target = target, Duration = duration, Window = window })
	task.delay(duration + window + 0.02, function()
		local e = weak[target]
		if e and e.Token == token then
			weak[target] = nil
			if target.Parent then
				target:SetAttribute("CharmWeak", nil)
			end
		end
	end)
	return true
end

local function walkSpeed(model: Model): number
	local combatant = CombatService.Get(model)
	local champion = combatant and ChampionDefinitions[combatant.ChampionId]
	local base = (champion and champion.MoveSpeed) or 16
	if base <= 0 then
		base = 16
	end
	return base * Config.Movement.SpeedScale
end

local LOCKING = { Status.Stunned, Status.Rooted, Status.Petrified, Status.Frozen, Status.Gilded, Status.Unstoppable }

local function tickCharms(t: number)
	for target, e in charms do
		local caster = e.Caster
		if not present(target) or not CombatService.IsAlive(target) or t >= e.Until
			or not CharacterStateService.Has(target, Status.Charmed)
			or not present(caster) or not CombatService.IsAlive(caster)
		then
			charms[target] = nil
			continue
		end
		if t < e.NextStep then
			continue
		end
		e.NextStep = t + CHARM_STEP
		local locked = false
		for _, status in LOCKING do
			if status and CharacterStateService.Has(target, status) then
				locked = true
				break
			end
		end
		if locked then
			continue
		end
		local offset = flat(positionOf(caster) - positionOf(target))
		local room = offset.Magnitude - (e.Settings.Gap or 3)
		if room <= 0.25 then
			continue
		end
		local step = math.min(walkSpeed(target) * (e.Settings.Walk or 0.35) * (CHARM_STEP + 0.02), room)
		ForcedMovementService.Push(target, offset.Unit, step, CHARM_STEP + 0.02)
	end
end

local function weakFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	if next(weak) == nil or amount <= 0 or source == nil or source == target then
		return amount
	end
	local e = weak[source]
	if not e then
		return amount
	end
	weak[source] = nil
	if source.Parent then
		source:SetAttribute("CharmWeak", nil)
	end
	if now() > e.Until then
		return amount
	end
	CombatEvent:FireAllClients("CharmWeakUsed", { Target = source, Victim = target })
	return amount * (1 - e.Weaken)
end

-- ------------------------------------------------------------------ Swap Step

local function swap(caster: Model, clone: Model)
	if not present(caster) or not present(clone) or not CombatService.IsAlive(caster) or not CombatService.IsAlive(clone)
		or CharacterStateService.Has(caster, Status.Stunned) or CharacterStateService.Has(caster, Status.Petrified)
	then
		CombatEvent:FireAllClients("SwapStepped", { Caster = caster, Clone = clone, Cancelled = true })
		return
	end
	local a = floorPoint(positionOf(caster))
	local b = floorPoint(positionOf(clone))
	for _, pair in { { caster, b }, { clone, a } } do
		local model: Model, destination: Vector3 = pair[1], pair[2]
		ForcedMovementService.Stop(model)
		teleport(model, destination)
		relocated(model)
	end
	local e = clones[clone]
	if e then
		e.Phase = "Mirror"
		e.LastPos = flat(positionOf(caster))
		e.HerVel = Vector3.zero
	end
	TamamoService.Tally.Swaps += 1
	CombatEvent:FireAllClients("SwapStepped", { Caster = caster, Clone = clone, CasterTo = b, CloneTo = a, Cancelled = false })
end

-- Called first by the dash handler: a swap with her clone (true), or false (the plain dash runs).
function TamamoService.SwapStep(context, origin: Vector3): boolean
	local caster: Model = context.Caster
	local clone = TamamoService.CloneOf(caster)
	if not clone then
		return false
	end
	local settings = context.Definition.SwapStep or {}
	local startup = settings.SwapStartup or 0.1
	CharacterStateService.Apply(caster, Status.Dashing, startup + 0.05)
	CombatEvent:FireAllClients("SwapStep", {
		Caster = caster,
		Clone = clone,
		From = floorPoint(origin),
		To = floorPoint(positionOf(clone)),
		Startup = startup,
	})
	task.delay(startup, swap, caster, clone)
	return true
end

-- ------------------------------------------------------------------ Hundred Shrine Gates

function TamamoService.Gates(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local g = definition.Gates
	local origin = floorPoint(positionOf(caster))
	local dir = flatUnit(context.Direction, facingOf(caster))
	local full = g.Length
	local first = g.First or 3
	local h = Config.Arena.FloorY + Config.Combat.ProjectileHeight
	local length = full
	local wall = workspace:Spherecast(Vector3.new(origin.X, h, origin.Z), 0.5, dir * full, ArenaQuery.GetCollisionParams())
	if wall then
		length = math.max(wall.Distance, first)
	end
	local count = g.Count
	local points: { Vector3 } = {}
	for i = 0, count - 1 do
		local d = first + (full - first) * i / math.max(count - 1, 1)
		if d <= length + 0.01 then
			table.insert(points, origin + dir * d)
		end
	end
	local id = newId()
	local duration = g.Duration
	local width = g.Width
	local rise = g.Rise or 0.06
	local t = now()
	gates[id] = {
		Id = id,
		Caster = caster,
		Origin = origin,
		Direction = dir,
		Length = length,
		Width = width,
		Gates = points,
		Passed = {},
		Start = t,
		Until = t + duration,
		NextTick = t + g.Tick,
		Rise = rise,
		LastPos = flat(positionOf(caster)),
		Settings = g,
		Definition = definition,
	}
	CombatEvent:FireAllClients("GatesRaised", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		Origin = origin,
		Direction = dir,
		Length = length,
		Width = width,
		Gates = points,
		Rise = rise,
		Duration = duration,
	})
	local d = 0
	while d <= length do
		markDanger(caster, origin + dir * d, width * 0.5, duration)
		d += width * 0.5
	end
end

-- The corridors standing (bots, tests): entries with Caster, Origin, Direction, Length, Width, Gates, Passed, ...
function TamamoService.Corridors(): { any }
	local list = {}
	for _, e in gates do
		table.insert(list, e)
	end
	return list
end

-- Whether `p` is inside corridor `e` (within Width/2 + half a hitbox of the centre line, from her start to its end).
function TamamoService.InCorridor(e, p: Vector3): boolean
	local rel = flat(p - e.Origin)
	local dir: Vector3 = e.Direction
	local along = rel:Dot(dir)
	local side = math.abs(rel:Dot(Vector3.new(-dir.Z, 0, dir.X)))
	return along >= 0 and along <= e.Length and side <= e.Width * 0.5 + Config.Combat.HitboxRadius * 0.5
end

local function endGates(id: number)
	if gates[id] then
		gates[id] = nil
		CombatEvent:FireAllClients("GatesEnded", { Id = id })
	end
end

local function tickGates(t: number)
	for id, e in gates do
		local caster = e.Caster
		if not present(caster) or not CombatService.IsAlive(caster) then
			endGates(id)
			continue
		end
		local g = e.Settings
		local dir: Vector3 = e.Direction
		local side = Vector3.new(-dir.Z, 0, dir.X)
		-- gates she ran through
		local prev: Vector3 = e.LastPos
		local cur = flat(positionOf(caster))
		e.LastPos = cur
		for i, point in e.Gates do
			if e.Passed[i] or t < e.Start + (i - 1) * e.Rise then
				continue
			end
			local gp = flat(point)
			local s0 = (prev - gp):Dot(dir)
			local s1 = (cur - gp):Dot(dir)
			if not ((s0 < 0 and s1 >= 0) or (s0 > 0 and s1 <= 0)) then
				continue
			end
			local at = prev:Lerp(cur, s0 / (s0 - s1))
			if math.abs((at - gp):Dot(side)) > e.Width * 0.5 then
				continue
			end
			e.Passed[i] = true
			TamamoService.SetTails(caster, TamamoLogic.Tails(caster) + 1)
			local haste = g.Haste or {}
			local hasteDuration = haste.Duration or 1.2
			CharacterStateService.BeginHaste(caster, hasteDuration, haste.Multiplier or 1.3)
			TamamoService.Tally.GatesPassed += 1
			CombatEvent:FireAllClients("Hasted", { Target = caster, AbilityId = e.Definition.Id, Duration = hasteDuration })
			-- Index is 1-based: it indexes GatesRaised.Gates directly
			CombatEvent:FireAllClients("GatePassed", { Id = id, Caster = caster, Index = i, Tails = TamamoLogic.Tails(caster) })
		end
		-- the burn
		if t >= e.NextTick and e.NextTick <= e.Until + 1e-3 then
			e.NextTick += g.Tick
			local hits: { Model } = {}
			for model, combatant in CombatService.GetCombatants() do
				if enemy(caster, model) and TamamoService.InCorridor(e, combatant.Root.Position) then
					table.insert(hits, model)
					CombatService.ApplyDamage({
						Target = model,
						Amount = g.DamagePerTick,
						Source = caster,
						AbilityId = e.Definition.Id,
						DamageType = e.Definition.DamageType or CombatTypes.DamageType.Magic,
					})
				end
			end
			CombatEvent:FireAllClients("GatesTick", { Id = id, Hits = hits })
		end
		if t >= e.Until then
			endGates(id)
		end
	end
end

-- ------------------------------------------------------------------ tick / lifecycle

local function onDied(model: Model, _killer: Model?)
	if clones[model] then
		endClone(model, "Hits")
	end
	local mine = cloneOf[model]
	if mine then
		endClone(mine, "OwnerDied")
	end
	charms[model] = nil
	if weak[model] then
		weak[model] = nil
		model:SetAttribute("CharmWeak", nil)
	end
	regen[model] = nil
	wisps[model] = nil
	for id, e in gates do
		if e.Caster == model then
			endGates(id)
		end
	end
end

function TamamoService.Start()
	table.insert(CombatService.DiedListeners, onDied)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DamageFilters, weakFilter)
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt: number)
		-- the Mirror Foxes every frame
		for clone, e in clones do
			stepClone(clone, e, dt)
		end
		accumulated += dt
		if accumulated < TICK then
			return
		end
		accumulated = 0
		local t = now()
		tickRegen(t)
		if next(charms) ~= nil then
			tickCharms(t)
		end
		if next(gates) ~= nil then
			tickGates(t)
		end
		-- forget bodies that went away without dying (a player leaving)
		for model in regen do
			if not model.Parent then
				regen[model] = nil
			end
		end
		for model in wisps do
			if not model.Parent then
				wisps[model] = nil
			end
		end
	end)
end

return TamamoService
