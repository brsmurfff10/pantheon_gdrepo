-- One execution function per targeting type. AbilityService has already validated ownership,
-- state, cooldown and aim before a handler runs; handlers only resolve the effect.
-- AbilityService refuses to start if any defined ability uses a targeting type missing here.
--
-- Champion-specific abilities (the definition carries the champion's own key: Bloom, Javelin, Seal, ...)
-- are handed to their champion service in Services/Champions, required lazily where needed. Shared helpers
-- the champion services reuse are exposed on the returned table under non-targeting names: Hit,
-- StrikeCone, FireProjectile, AllyShieldTarget, BounceTarget, SweepDamage, ClearMarks.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local ProjectileService = require(script.Parent.ProjectileService)
local MovementValidationService = require(script.Parent.MovementValidationService)
local ForcedMovementService = require(script.Parent.ForcedMovementService)
local CounterService = require(script.Parent.CounterService)
local RodService = require(script.Parent.RodService)
local LagCompensation = require(script.Parent.LagCompensation)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local T = CombatTypes.Targeting
local Delivery = CombatTypes.Delivery

-- Champion services (Services/Champions/<Champ>Service), required when first needed so the core services
-- load without them.
local function champion(name: string): any
	return require((script.Parent :: any).Champions[name .. "Service"]) :: any
end

-- Trials boons (Services/Trials/BoonService), when that service exists: whether the caster holds a champion
-- ability boon, and its number. Always false / `default` outside a Trials run, so nothing changes elsewhere.
local boonModule: any = nil
local function boons(): any
	if boonModule == nil then
		local trials = script.Parent:FindFirstChild("Trials")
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
-- Tells clients a champion ability boon just did its thing (TrialEvent "BoonFx", drawn by Controllers/Trials/BoonFx).
local function boonFx(id: string, kind: string, source: Model, position: Vector3, targets: { Model }?, extra: { [string]: any }?)
	local module = boons()
	if module ~= false and type(module.Fx) == "function" then
		pcall(module.Fx, id, kind, source, position, targets, extra)
	end
end

-- The AI bots' danger map (BotIntel), when that service exists: an area about to be hit, so bots can dodge.
local function markDanger(caster: Model, position: Vector3, radius: number, duration: number)
	local module = script.Parent:FindFirstChild("BotIntel")
	if module then
		(require(module) :: any).Mark(caster, position, radius, duration)
	end
end

export type CastContext = {
	Caster: Model,
	Root: BasePart,
	Player: Player?,
	Definition: any,
	Slot: string,
	Direction: Vector3, -- planar unit vector toward the aim point
	AimPoint: Vector3,
	TargetPoint: Vector3, -- aim point on the floor, clamped to the definition's Range
	ComboStep: number?, -- which step of a Combo ability this cast is (see AbilityService)
	DisplacementGranted: boolean?, -- a braced dash's travel was already authorised (see AbilityService)
	PlantedRod: RodService.Rod?, -- the rod a PlantRod dash left behind (for its Recast)
	Pick: number?, -- a Toggle ability's chosen option (see AbilityService)
	Origin: Vector3?, -- where the caster's client stood as it cast (melee cones; see AbilityService)
	Rewind: number?, -- how many seconds behind the caster's client saw others (melee cones; see LagCompensation)
	-- EndOnRecast effects: Hold(duration, finish) keeps it up until it runs out or the slot is pressed again,
	-- then calls finish(reason) and starts the cooldown (see AbilityService).
	Hold: (duration: number, finish: (reason: string) -> ()) -> (),
	OnBeat: any?, -- Lyra's casts: LyraService.Judge's verdict on the request's timing (see AbilityService)
	Bounced: { Model }?, -- a Bounce projectile's chain: who it has already struck
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Every part of the model joins the collision group (Burrowed passes under ability walls).
local function setCollisionGroup(model: Model, group: string)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CollisionGroup = group
		end
	end
end

-- Burrowed combatants are underground: nothing on the surface reaches them.
local function underground(model: Model): boolean
	return CharacterStateService.Has(model, CombatTypes.Status.Burrowed)
end

-- OnHit.Pull: drags the target along the ground toward the caster, stopping Gap studs from them.
local function pullTarget(definition, caster: Model, target: Model)
	local pull = definition.OnHit.Pull
	local from = CombatService.Get(caster)
	local victim = CombatService.Get(target)
	if not from or not victim or not victim.Alive or CharacterStateService.Has(target, CombatTypes.Status.Invulnerable) then
		return
	end
	local offset = flat(from.Root.Position - victim.Root.Position)
	local distance = offset.Magnitude - pull.Gap
	if distance < 0.5 then
		return
	end
	local duration = distance / pull.Speed
	-- Driven by the caster's own client, so on their screen the pull starts the moment the hook lands.
	ForcedMovementService.Push(target, offset.Unit, distance, duration, from.Player, caster)
	CombatEvent:FireAllClients("TargetPulled", {
		Caster = caster,
		Target = target,
		AbilityId = definition.Id,
		Duration = duration,
	})
end

-- OnHit.Knockback: shoves the target straight away from the caster.
local function knockBack(definition, caster: Model, target: Model)
	local knockback = definition.OnHit.Knockback
	local from = CombatService.Get(caster)
	local victim = CombatService.Get(target)
	if not from or not victim or not victim.Alive or CharacterStateService.Has(target, CombatTypes.Status.Invulnerable) then
		return
	end
	local away = flat(victim.Root.Position - from.Root.Position)
	local direction = if away.Magnitude > 0.05 then away.Unit else flat(from.Root.CFrame.LookVector).Unit
	ForcedMovementService.Push(target, direction, knockback.Distance, knockback.Duration, from.Player, caster)
end

local function applyOnHit(definition, caster: Model, target: Model)
	local onHit = definition.OnHit
	if not onHit then
		return
	end
	-- Before this hit's own statuses, so an ability that both applies and consumes Scorch needs an
	-- earlier mark to consume.
	local consume = onHit.ConsumeScorch
	if consume and CharacterStateService.Has(target, CombatTypes.Status.Scorched) then
		CharacterStateService.Remove(target, CombatTypes.Status.Scorched)
		CombatEvent:FireAllClients("ScorchConsumed", { Target = target, Source = caster, AbilityId = definition.Id })
		if consume.Damage and consume.Damage > 0 then
			CombatService.ApplyDamage({
				Target = target,
				Source = caster,
				Amount = consume.Damage,
				AbilityId = definition.Id,
				DamageType = definition.DamageType,
			})
		end
		for _, effect in consume.Statuses or {} do
			CombatService.ApplyStatus(caster, target, effect.Status, effect.Duration)
		end
	end
	if onHit.Pull and CombatService.IsAlive(target) then
		pullTarget(definition, caster, target)
	end
	if onHit.Knockback and CombatService.IsAlive(target) then
		knockBack(definition, caster, target)
	end
	-- Ignite = { Damage, Ticks }: an Oiled target goes up in flames (the oil is used up) and burns.
	local ignite = onHit.Ignite
	if ignite and CombatService.IsAlive(target) and CharacterStateService.Has(target, CombatTypes.Status.Oiled) then
		CharacterStateService.Remove(target, CombatTypes.Status.Oiled)
		if CombatService.Burn(caster, target, ignite.Damage, ignite.Ticks, definition.Id) then
			CombatEvent:FireAllClients("Ignited", { Target = target, Source = caster, AbilityId = definition.Id, Duration = ignite.Ticks })
		end
	end
	for _, effect in onHit.Statuses or {} do
		CombatService.ApplyStatus(caster, target, effect.Status, effect.Duration)
	end
	if onHit.FadingSnare then
		CharacterStateService.BeginSnareFade(target, onHit.FadingSnare)
		CombatService.ApplyStatus(caster, target, CombatTypes.Status.Snared, onHit.FadingSnare)
	end
	if onHit.Poison then
		CombatService.Poison(caster, target, onHit.Poison.Damage, onHit.Poison.Ticks, definition.Id)
	end
	if onHit.Petrify then
		CombatService.Petrify(caster, target, onHit.Petrify.Duration, onHit.Petrify.Shell)
	end
	-- Crystallize = { Delay, Duration, Shell }: crystal climbs the target (Crystallizing, a debuff); unless
	-- it is cleansed first, the target is petrified when it runs out.
	local crystallize = onHit.Crystallize
	if crystallize and CombatService.ApplyStatus(caster, target, CombatTypes.Status.Crystallizing, crystallize.Delay + 0.1) then
		CombatEvent:FireAllClients("Crystallizing", { Target = target, Source = caster, AbilityId = definition.Id, Duration = crystallize.Delay })
		task.delay(crystallize.Delay, function()
			if CombatService.IsAlive(target) and CharacterStateService.Has(target, CombatTypes.Status.Crystallizing) then
				CharacterStateService.Remove(target, CombatTypes.Status.Crystallizing)
				CombatService.Petrify(caster, target, crystallize.Duration, crystallize.Shell)
			end
		end)
	end
end

-- Standard hit: the definition's damage (or `amount` when given) followed by its OnHit effects.
-- Melee and projectile hits (delivery given) can be countered; returns true if this one was, in
-- which case nothing was applied.
-- Marks (definition.Mark): every hit from this ability adds a stack on the target, per caster.
-- Reaching Mark.Stacks consumes them for Mark.Damage and Mark.Statuses; stacks lapse after
-- Mark.Window seconds without a hit. Clients draw them from "MarkStacks" events.
local marks: { [Model]: { [Model]: { Count: number, LastAt: number } } } = setmetatable({}, { __mode = "k" }) :: any

local function applyMark(context: CastContext, target: Model)
	local definition = context.Definition
	local mark = definition.Mark
	if not mark or not CombatService.IsAlive(target) then
		return
	end
	local byTarget = marks[context.Caster]
	if not byTarget then
		byTarget = setmetatable({}, { __mode = "k" }) :: any
		marks[context.Caster] = byTarget
	end
	local now = os.clock()
	local entry = byTarget[target]
	local count = if entry and now - entry.LastAt <= mark.Window then entry.Count + 1 else 1
	-- Trials boon Binding Stars: Starshard's mark procs a hit sooner, for extra damage
	local quick = definition.Id == "VexShard" and hasBoon(context.Caster, "VexStarRoot")
	if count >= (if quick then math.max(mark.Stacks - 1, 1) else mark.Stacks) then
		if quick then
			CombatService.ApplyDamage({
				Target = target,
				Source = context.Caster,
				Amount = boonValue(context.Caster, "VexStarRoot", 0),
				AbilityId = definition.Id,
				DamageType = definition.DamageType,
			})
			local victim = CombatService.Get(target)
			if victim then
				boonFx("VexStarRoot", "QuickMark", context.Caster, victim.Root.Position, { target })
			end
		end
		byTarget[target] = nil
		CombatEvent:FireAllClients("MarkStacks", {
			Target = target,
			Source = context.Caster,
			AbilityId = definition.Id,
			Stacks = 0,
			Proc = true,
		})
		if (mark.Damage or 0) > 0 then
			CombatService.ApplyDamage({
				Target = target,
				Source = context.Caster,
				Amount = mark.Damage,
				AbilityId = definition.Id,
				DamageType = definition.DamageType,
			})
		end
		for _, effect in mark.Statuses or {} do
			-- RootImmunity: a mark root (Vex's Starshard) leaves the target RootImmune to mark roots for that
			-- long after it ends (other roots still land)
			local rootImmunity = effect.RootImmunity or 0
			if rootImmunity > 0 and CharacterStateService.Has(target, CombatTypes.Status.RootImmune) then
				CombatEvent:FireAllClients("Immune", { Target = target })
				continue
			end
			local landed = CombatService.ApplyStatus(context.Caster, target, effect.Status, effect.Duration)
			if landed and rootImmunity > 0 then
				CharacterStateService.Apply(target, CombatTypes.Status.RootImmune, effect.Duration + rootImmunity)
			end
			-- Multiplier: a Slowed of its own strength (Ariadne's stitch)
			if landed and effect.Multiplier and effect.Status == CombatTypes.Status.Slowed then
				CharacterStateService.BeginSlow(target, effect.Duration, effect.Multiplier)
			end
		end
		return
	end
	byTarget[target] = { Count = count, LastAt = now }
	CombatEvent:FireAllClients("MarkStacks", {
		Target = target,
		Source = context.Caster,
		AbilityId = definition.Id,
		Stacks = count,
		Window = mark.Window,
		Proc = false,
	})
end

-- Removes every caster's mark stacks from the target (a cleanse). Returns true if there were any.
local function clearMarks(target: Model): boolean
	local cleared = false
	for caster, byTarget in marks do
		if byTarget[target] then
			byTarget[target] = nil
			cleared = true
			CombatEvent:FireAllClients("MarkStacks", { Target = target, Source = caster, Stacks = 0, Proc = false })
		end
	end
	return cleared
end

local function hit(context: CastContext, target: Model, amount: number?, delivery: string?, info: CounterService.HitInfo?): boolean
	if delivery and CounterService.TryCounter(target, context.Caster, delivery, info or {}) then
		return true
	end
	local definition = context.Definition
	local damage = amount or definition.Damage
	local caster = context.Caster
	-- Empowered (Nyx after her Fade counter): the next damaging hit on an enemy deals the bonus, once
	if damage > 0 and CharacterStateService.Has(caster, CombatTypes.Status.Empowered) and CombatService.CanAffect(caster, target, "Enemies") then
		damage += caster:GetAttribute("EmpowerBonus") or 0
		CharacterStateService.Remove(caster, CombatTypes.Status.Empowered)
		caster:SetAttribute("EmpowerBonus", nil)
		CombatEvent:FireAllClients("EmpowerUsed", { Caster = caster, Target = target, AbilityId = definition.Id })
	end
	if damage > 0 then
		CombatService.ApplyDamage({
			Target = target,
			Source = caster,
			Amount = damage,
			AbilityId = definition.Id,
			DamageType = definition.DamageType,
		})
	end
	applyOnHit(definition, caster, target)
	applyMark(context, target)
	if definition.InkStroke then
		champion("Oren").AddStroke(caster, target)
	end
	if (definition.Chill or 0) > 0 and CombatService.CanAffect(caster, target, "Enemies") then
		champion("Skadi").AddChill(caster, target, definition.Chill)
	end
	return false
end

-- AllyHeal (with Affects = "All"): allies the ability reaches are healed for this much instead of hit.
local function healsAlly(context: CastContext, target: Model): boolean
	local heal = context.Definition.AllyHeal
	if not heal or not CombatService.CanAffect(context.Caster, target, "Allies") then
		return false
	end
	CombatService.Heal(context.Caster, target, heal)
	return true
end

-- Hits every valid combatant whose hitbox overlaps the circle (for `amount` instead of the
-- definition's damage when given). Returns the number hit and who they were.
local function resolveArea(context: CastContext, center: Vector3, radius: number, amount: number?): (number, { Model })
	local reach = radius + Config.Combat.HitboxRadius * 0.5
	local struck: { Model } = {}
	for model, combatant in CombatService.GetCombatants() do
		if combatant.Alive and not underground(model) and CombatService.CanAffect(context.Caster, model, context.Definition.Affects) then
			if flat(combatant.Root.Position - center).Magnitude <= reach + CombatService.HitboxBonus(model) then
				table.insert(struck, model)
				hit(context, model, amount)
			end
		end
	end
	return #struck, struck
end

-- A rod explodes: enemies within blast.Radius take blast.Damage and blast.Statuses (an area blast, so
-- counters do not apply). Sky: struck from above (Thunderhead) rather than hit by a bolt.
local function detonateRod(context: CastContext, rod: RodService.Rod, blast, sky: boolean)
	if not RodService.Detonate(rod) then
		return
	end
	local definition = context.Definition
	local reach = blast.Radius + Config.Combat.HitboxRadius * 0.5
	local struck: { Model } = {}
	for model, combatant in CombatService.GetCombatants() do
		if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Enemies") and flat(combatant.Root.Position - rod.Position).Magnitude <= reach + CombatService.HitboxBonus(model) then
			if (blast.Damage or 0) > 0 then
				CombatService.ApplyDamage({
					Target = model,
					Source = context.Caster,
					Amount = blast.Damage,
					AbilityId = definition.Id,
					DamageType = definition.DamageType,
				})
			end
			for _, effect in blast.Statuses or {} do
				CombatService.ApplyStatus(context.Caster, model, effect.Status, effect.Duration)
			end
			table.insert(struck, model)
		end
	end
	CombatEvent:FireAllClients("RodDetonated", {
		Id = rod.Id,
		Caster = context.Caster,
		AbilityId = definition.Id,
		Position = rod.Position,
		Radius = blast.Radius,
		Sky = sky,
		Hits = struck,
	})
end

local Handlers: { [string]: any } = {}

-- Fires one projectile of the context's definition from its caster. A counter that reflects it
-- fires a copy from the counterer, owned by them, which can itself be countered.
-- Hook: drags the caster along the ground to `anchor`, stopping `stopShort` studs before it
-- (walls still stop the pull early). The caster counts as Dashing meanwhile, so it cannot act.
local function pullCaster(context: CastContext, anchor: Vector3, stopShort: number)
	local hook = context.Definition.Hook
	local offset = flat(anchor - context.Root.Position)
	local distance = offset.Magnitude - stopShort
	if distance < 0.5 or not CombatService.IsAlive(context.Caster) then
		return
	end
	local duration = distance / hook.PullSpeed
	CharacterStateService.Apply(context.Caster, CombatTypes.Status.Dashing, duration)
	ForcedMovementService.Push(context.Caster, offset.Unit, distance, duration)
	CombatEvent:FireAllClients("HookPull", {
		Caster = context.Caster,
		AbilityId = context.Definition.Id,
		Anchor = anchor,
		Duration = duration,
	})
end

-- Where a bouncing projectile (Bounce) goes next from `from`: the nearest living, visible enemy of the
-- caster (the arena orb included) within `range` studs and in sight, not in `exclude`; nil if none.
local function bounceTarget(caster: Model, from: Vector3, exclude: { Model }, range: number): Model?
	local height = Vector3.new(0, Config.Arena.FloorY + Config.Combat.ProjectileHeight, 0)
	local best: Model? = nil
	local bestDistance = range + Config.Combat.HitboxRadius * 0.5
	for model, combatant in CombatService.GetCombatants() do
		if table.find(exclude, model) or not combatant.Alive or not CombatService.CanAffect(caster, model, "Enemies") or underground(model) then
			continue
		end
		if CharacterStateService.Has(model, CombatTypes.Status.Invisible) or CharacterStateService.Has(model, CombatTypes.Status.Phased) then
			continue
		end
		local distance = flat(combatant.Root.Position - from).Magnitude - CombatService.HitboxBonus(model)
		if distance > bestDistance then
			continue
		end
		if ArenaQuery.IsBlocked(flat(from) + height, flat(combatant.Root.Position) + height) then
			continue
		end
		best = model
		bestDistance = distance
	end
	return best
end

-- origin defaults to the caster; ignore lists combatants it passes through; style is shown to clients;
-- rangeOverride replaces the projectile's Range (a bounce flies only as far as its next target).
local function fireProjectile(context: CastContext, direction: Vector3, origin: Vector3?, ignore: { Model }?, style: string?, rangeOverride: number?)
	local caster = context.Caster
	local definition = context.Definition
	local projectile = definition.Projectile
	local hooked: Model? = nil -- the combatant a hook latched onto (or a forking bolt struck)
	-- DetonatesRods: striking one of the caster's own rods makes it explode instead. A rod is struck
	-- with the same reach as a combatant, and wins a tie, so a rod an enemy stands on still explodes.
	local blast = definition.DetonatesRods
	local reach = Config.Combat.HitboxRadius + projectile.Radius
	local obstacle = if blast
		then function(from: Vector3, step: Vector3, length: number)
			local rod, at = RodService.FirstOnPath(context.Caster, from, step, length + reach, reach)
			if not rod then
				return nil, nil
			end
			return math.max((at :: number) - reach, 0), function()
				detonateRod(context, rod :: RodService.Rod, blast, false)
			end
		end
		else nil
	local info: CounterService.HitInfo = {
		Reflect = function(newOwner: Model, newDirection: Vector3)
			local owner = CombatService.Get(newOwner)
			if not owner then
				return
			end
			local reflected = table.clone(context)
			reflected.Caster = newOwner
			reflected.Root = owner.Root
			reflected.Player = owner.Player
			reflected.Direction = newDirection
			fireProjectile(reflected, newDirection)
		end,
	}
	ProjectileService.Fire({
		Owner = context.Caster,
		AbilityId = definition.Id,
		Origin = origin or context.Root.Position,
		Direction = direction,
		Speed = projectile.Speed,
		Radius = projectile.Radius,
		Range = if rangeOverride and rangeOverride > 0 then rangeOverride else projectile.Range,
		Pierce = projectile.Pierce,
		Affects = definition.Affects,
		Obstacle = obstacle,
		Ignore = ignore,
		Style = style,
		-- a healing shot is forgiving to allies (enemies keep the plain hitbox)
		AllyHitScale = if definition.AllyHeal then Config.Combat.AllyHitScale else 1,
		OnHit = function(target)
			local countered = false
			if not healsAlly(context, target) then
				countered = hit(context, target, nil, Delivery.Projectile, info)
				if not countered then
					hooked = target
				end
			end
			-- SelfHeal: the caster heals whenever it reaches someone, ally or enemy.
			if definition.SelfHeal and not countered and CombatService.IsAlive(context.Caster) then
				CombatService.Heal(context.Caster, context.Caster, definition.SelfHeal)
			end
			return countered
		end,
		-- Hooks pull the caster to whoever they hit, or to the wall they struck. A countered or
		-- missed hook does nothing. Fork: a bolt that strikes someone splits into Fork.Count smaller
		-- bolts fanning on behind them across Fork.Spread degrees, which pass through that target.
		OnEnd = if definition.Fork
			then function(position: Vector3, reason: string)
				if reason ~= "Hit" or not hooked then
					return
				end
				local fork = definition.Fork
				local forkContext = table.clone(context)
				forkContext.Definition = setmetatable({
					Damage = fork.Damage,
					Projectile = { Speed = fork.Speed, Radius = fork.Radius, Range = fork.Range, Pierce = false },
					OnHit = false,
					Fork = false,
					DetonatesRods = false,
				}, { __index = definition })
				local base = math.atan2(direction.Z, direction.X)
				local spread = math.rad(fork.Spread)
				for i = 1, fork.Count do
					local angle = base - spread / 2 + spread * (i - 1) / math.max(fork.Count - 1, 1)
					fireProjectile(forkContext, Vector3.new(math.cos(angle), 0, math.sin(angle)), position, { hooked :: Model }, "Fork")
				end
			end
		elseif definition.Bounce
			-- Bounce = { Count, Range }: from a hit, a fresh dagger flies on to the nearest other enemy within
			-- Range in sight (the arena orb counts), at most Count times, never at one already struck.
			then function(position: Vector3, reason: string)
				local struckModel = hooked
				local struckCombatant = struckModel and CombatService.Get(struckModel)
				if reason ~= "Hit" or not struckModel or not struckCombatant or not CombatService.IsAlive(caster) then
					return
				end
				local bounce = definition.Bounce
				local struck = table.clone((context :: any).Bounced or {})
				table.insert(struck, struckModel)
				if #struck > bounce.Count then
					return
				end
				local nextTarget = bounceTarget(caster, struckCombatant.Root.Position, struck, bounce.Range)
				local nextCombatant = nextTarget and CombatService.Get(nextTarget)
				if not nextCombatant then
					return
				end
				local to = flat(nextCombatant.Root.Position - position)
				if definition.Id == "AxeThrow" then
					boonFx("BrontRicochet", "Ricochet", caster, position, { nextTarget :: Model }, { To = nextCombatant.Root.Position })
				elseif definition.Id == "AriadneNeedle" then
					boonFx("AriadneThreadNeedle", "Ricochet", caster, position, { nextTarget :: Model }, { To = nextCombatant.Root.Position })
				end
				local bounceContext = table.clone(context) :: any
				bounceContext.Bounced = struck
				local heading = if to.Magnitude > 0.01 then to.Unit else direction
				fireProjectile(bounceContext, heading, position, struck, "Bounce", to.Magnitude + Config.Combat.HitboxRadius + 1.5)
			end
		elseif definition.Reel
			then function(_position: Vector3, reason: string)
				if reason == "Hit" and hooked and CombatService.IsAlive(hooked) then
					champion("Ariadne").ReelHooked(context, hooked)
				end
			end
		elseif (context :: any).ReturnBolt
			-- Trials boon Returning Bolt: at the end of its flight the bolt flies back the way it came
			then function(position: Vector3, reason: string)
				if reason == "Hit" or not CombatService.IsAlive(caster) then
					return
				end
				local start = origin or context.Root.Position
				local travelled = flat(position - start).Magnitude
				if travelled < 2 then
					return
				end
				boonFx("VexReturningBolt", "Return", caster, position, nil, { Direction = -direction })
				local back = table.clone(context) :: any
				back.ReturnBolt = nil
				back.Definition = setmetatable({
					Damage = definition.Damage * (context :: any).ReturnBolt,
				}, { __index = definition })
				fireProjectile(back, -direction, position, nil, "Return", travelled)
			end
		elseif definition.Hook
			then function(position: Vector3, reason: string)
				if reason == "Hit" and hooked then
					local target = CombatService.Get(hooked)
					if target and target.Alive then
						if definition.Hook.Root then
							CombatService.ApplyStatus(caster, hooked, CombatTypes.Status.Rooted, definition.Hook.Root)
						end
						local reach = Config.Combat.HitboxRadius + Config.Combat.CharacterRadius + 0.3 + CombatService.HitboxBonus(hooked)
						pullCaster(context, target.Root.Position, reach)
					end
				elseif reason == "Wall" then
					pullCaster(context, position, 0)
				end
			end
			else nil,
	})
end

-- Channel = { Count, Interval, MoveSpeedMultiplier }: Count shots, one every Interval (the first at once),
-- each along the caster's facing at that moment (their client keeps them turned to the cursor). The
-- channel is a cast: the caster moves at MoveSpeedMultiplier, no other ability starts until the last
-- shot, and a stun ends it. Shots alternate Style "Violet".
local function channelShots(context: CastContext, channel)
	local caster = context.Caster
	local length = (channel.Count - 1) * channel.Interval
	local token = CharacterStateService.BeginCast(caster, length + 0.05, channel.MoveSpeedMultiplier, true)
	CombatEvent:FireAllClients("ChannelStarted", {
		Caster = caster,
		AbilityId = context.Definition.Id,
		Count = channel.Count,
		Interval = channel.Interval,
	})
	fireProjectile(context, context.Direction)
	for i = 2, channel.Count do
		task.delay((i - 1) * channel.Interval, function()
			if not CombatService.IsAlive(caster) or not CharacterStateService.IsCasting(caster, token) then
				return
			end
			local facing = flat(context.Root.CFrame.LookVector)
			local direction = if facing.Magnitude > 0.01 then facing.Unit else context.Direction
			fireProjectile(context, direction, nil, nil, if i % 2 == 0 then "Violet" else nil)
			if i == channel.Count then
				CharacterStateService.EndCast(caster, token)
			end
		end)
	end
end

-- One projectile, or an evenly spaced fan of Count projectiles across Spread degrees.
-- Each projectile in a fan tracks its own hits. A Channel fires its shots one after another instead.
Handlers[T.DirectionalProjectile] = function(context)
	local definition = context.Definition
	if definition.Javelin then
		champion("Skadi").Javelin(context)
		return
	end
	if definition.NoteBounce then
		champion("Lyra").NoteShot(context)
		return
	end
	if definition.Wisp then
		champion("Tamamo").Wisp(context)
		return
	end
	if definition.Charm then
		champion("Tamamo").CharmShot(context)
		return
	end
	if context.Definition.Channel then
		channelShots(context, context.Definition.Channel)
		return
	end
	local projectile = context.Definition.Projectile
	local count = projectile.Count or 1
	local spread = math.rad(projectile.Spread or 0)
	local baseAngle = math.atan2(context.Direction.Z, context.Direction.X)
	-- Trials champion boons (guarded: outside a run none is ever held)
	local id = context.Definition.Id
	if id == "VexShard" and hasBoon(context.Caster, "VexSplitShard") then
		-- Starburst: two weaker side shards fan out beside the main one
		local side = table.clone(context)
		side.Definition = setmetatable({
			Damage = definition.Damage * boonValue(context.Caster, "VexSplitShard", 0.5),
			Mark = false,
		}, { __index = definition })
		for _, offset in { -1, 1 } do
			local angle = baseAngle + math.rad(14) * offset
			fireProjectile(side, Vector3.new(math.cos(angle), 0, math.sin(angle)), nil, nil, "Side")
		end
		boonFx("VexSplitShard", "Starburst", context.Caster, context.Root.Position, nil, { Direction = context.Direction })
	elseif id == "PiercingBolt" and hasBoon(context.Caster, "VexReturningBolt") then
		context = table.clone(context);
		(context :: any).ReturnBolt = boonValue(context.Caster, "VexReturningBolt", 0.6)
	elseif id == "AxeThrow" and hasBoon(context.Caster, "BrontRicochet") then
		-- Ricochet Axe: the axe bounces on to more enemies (fireProjectile's Bounce)
		context = table.clone(context)
		context.Definition = setmetatable({
			Bounce = { Count = math.floor(boonValue(context.Caster, "BrontRicochet", 1)), Range = 14 },
		}, { __index = definition })
	elseif id == "AriadneNeedle" and hasBoon(context.Caster, "AriadneThreadNeedle") then
		-- Online legendary Running Stitch: the needle bounces on (fireProjectile's Bounce; each hit still stacks Mark)
		context = table.clone(context)
		context.Definition = setmetatable({
			Bounce = { Count = math.floor(boonValue(context.Caster, "AriadneThreadNeedle", 1)), Range = 12 },
		}, { __index = definition })
	elseif id == "NyxDagger" and hasBoon(context.Caster, "NyxFanOfKnives") then
		-- Online legendary Fan of Knives: two weaker side daggers (they keep the dagger's own Bounce)
		local side = table.clone(context)
		side.Definition = setmetatable({
			Damage = definition.Damage * boonValue(context.Caster, "NyxFanOfKnives", 0.5),
		}, { __index = definition })
		for _, offset in { -1, 1 } do
			local angle = baseAngle + math.rad(16) * offset
			fireProjectile(side, Vector3.new(math.cos(angle), 0, math.sin(angle)), nil, nil, "Side")
		end
		boonFx("NyxFanOfKnives", "Starburst", context.Caster, context.Root.Position, nil, { Direction = context.Direction })
	end
	for i = 1, count do
		local angle = if count > 1 then baseAngle - spread / 2 + spread * (i - 1) / (count - 1) else baseAngle
		fireProjectile(context, Vector3.new(math.cos(angle), 0, math.sin(angle)))
	end
end

-- Whether a target standing at `position` is in the cone: within cone.Range and cone.Angle of `origin`
-- with line of sight. Targets whose hitbox overlaps the cone edge count, and anything inside the
-- caster's own hitbox is always in.
-- `bonus` (CombatService.HitboxBonus) widens a big target's body (Trials mobs); 0 leaves the test unchanged.
local function inCone(origin: Vector3, direction: Vector3, cone, position: Vector3, bonus: number?): boolean
	local hitbox = Config.Combat.HitboxRadius
	local extra = bonus or 0
	local offset = flat(position - origin)
	local distance = offset.Magnitude
	if distance > cone.Range + hitbox * 0.5 + extra then
		return false
	end
	local inside = distance <= hitbox + extra
	if not inside then
		local edgeSlack = math.asin(math.min((hitbox * 0.6 + extra) / distance, 1))
		local angle = math.acos(math.clamp(offset.Unit:Dot(direction), -1, 1))
		inside = angle <= math.rad(cone.Angle / 2) + edgeSlack
	end
	return inside and not ArenaQuery.IsBlocked(origin, Vector3.new(position.X, origin.Y, position.Z))
end

-- Enemies in the cone in front of `origin` along `direction`. Each target is tested where the caster's
-- client saw it (context.Rewind seconds ago), then where it is now; its statuses are judged as they are now.
-- Returns the combatants struck (not countered, not healed).
local function strikeCone(context: CastContext, origin: Vector3, direction: Vector3, cone): { Model }
	local definition = context.Definition
	local struck: { Model } = {}
	local healed: { Model } = {}
	local rewind = context.Rewind or 0

	for model, combatant in CombatService.GetCombatants() do
		if combatant.Alive and model ~= context.Caster and not underground(model) and CombatService.CanAffect(context.Caster, model, definition.Affects) then
			local seen = if rewind > 0 then LagCompensation.PositionAt(model, rewind) else nil
			local bonus = CombatService.HitboxBonus(model)
			if (seen and inCone(origin, direction, cone, seen, bonus)) or inCone(origin, direction, cone, combatant.Root.Position, bonus) then
				if healsAlly(context, model) then
					table.insert(healed, model)
				elseif not hit(context, model, nil, Delivery.Melee) then
					table.insert(struck, model)
				end
			end
		end
	end

	CombatEvent:FireAllClients("ConeStrike", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		Origin = origin,
		Direction = direction,
		Range = cone.Range,
		Angle = cone.Angle,
		ComboStep = context.ComboStep,
		Hits = struck, -- combatants actually struck (not countered), for impact effects
		Healed = healed, -- allies healed instead (AllyHeal)
	})
	return struck
end

Handlers[T.Cone] = function(context)
	if context.Definition.Discord then
		champion("Lyra").Discord(context)
		return
	end
	strikeCone(context, context.Origin or context.Root.Position, context.Direction, context.Definition.Cone)
	-- Online legendaries (Rising Flame / Ink Crescent): a combo finisher also flings a wave forward, like Rending Wave
	local finisherBoon = if context.Definition.Id == "KorrinJab" then "KorrinFlameWave"
		elseif context.Definition.Id == "OrenBrushstroke" then "OrenInkCrescent"
		else nil
	if finisherBoon and context.ComboStep == 3 and hasBoon(context.Caster, finisherBoon) then
		local wave = table.clone(context)
		wave.Definition = setmetatable({
			Damage = boonValue(context.Caster, finisherBoon, 8),
			Projectile = { Speed = 52, Radius = 1.6, Range = 20, Pierce = true },
			OnHit = if finisherBoon == "KorrinFlameWave" then { Statuses = { { Status = "Scorched", Duration = 3 } } } else false,
			Mark = false,
			Combo = false,
		}, { __index = context.Definition })
		fireProjectile(wave, context.Direction, nil, nil, "Wave")
		boonFx(finisherBoon, "CleaveWave", context.Caster, context.Root.Position, nil, {
			Direction = context.Direction,
			Speed = 52,
			Range = 20,
			StartTime = workspace:GetServerTimeNow(),
		})
	end
	-- Trials boon Rending Wave: Cleaving Axe's heavy backswing also sends a shockwave forward
	if context.Definition.Id == "BrontCleaves" and context.ComboStep == 2 and hasBoon(context.Caster, "BrontCleaveWave") then
		local wave = table.clone(context)
		wave.Definition = setmetatable({
			Damage = boonValue(context.Caster, "BrontCleaveWave", 9),
			Projectile = { Speed = 48, Radius = 1.6, Range = 18, Pierce = true },
			OnHit = false,
			Mark = false,
			Combo = false,
		}, { __index = context.Definition })
		fireProjectile(wave, context.Direction, nil, nil, "Wave")
		boonFx("BrontCleaveWave", "CleaveWave", context.Caster, context.Root.Position, nil, {
			Direction = context.Direction,
			Speed = 48,
			Range = 18,
			StartTime = workspace:GetServerTimeNow(),
		})
	end
end

-- The owning client predicts the dash motion immediately (DashController). The server resolves the
-- same wall-clamped endpoint, marks the caster as Dashing, and authorises the extra displacement.
-- Used for both DirectionalDash and TargetedDash; ArenaQuery.ResolveDash handles the difference.
local DASH_HIT_SLACK = 0.4 -- studs added to a colliding dash's reach on the server (rewind is not exact)

-- A sweeping dash's damage after `travelled` studs: Collide.DamageRamp = { Min, Max } rises linearly from
-- Min (struck at once) to Max (at the dash's full Distance); else Collide.Damage.
local function sweepDamage(definition, travelled: number): number
	local collide = definition.Dash.Collide
	local ramp = collide.DamageRamp
	if type(ramp) ~= "table" then
		return collide.Damage or 0
	end
	local t = math.clamp(travelled / math.max(definition.Dash.Distance, 0.01), 0, 1)
	return math.round(ramp.Min + (ramp.Max - ramp.Min) * t)
end

-- A combatant without a client (an AI bot or a dummy) dashing: the server drives its body along the dash,
-- as a player's own client does for them.
local function moveNpcDash(context: CastContext, origin: Vector3, destination: Vector3, dash, duration: number)
	task.delay(dash.Startup, function()
		local combatant = CombatService.Get(context.Caster)
		if not combatant or not combatant.Alive then
			return
		end
		local root = combatant.Root
		if dash.Teleport then
			context.Caster:PivotTo(CFrame.new(destination.X, root.Position.Y, destination.Z) * root.CFrame.Rotation)
			return
		end
		local travel = flat(destination - origin)
		if travel.Magnitude > 0.2 then
			ForcedMovementService.Push(context.Caster, travel.Unit, travel.Magnitude, math.max(duration, 0.01))
		end
	end)
end

local function executeDash(context: CastContext)
	local caster = context.Caster
	-- A colliding dash runs from where the caster's client stood (context.Origin, if plausible) and meets
	-- enemies where that client saw them (context.Rewind ago), as its own prediction did.
	local origin = context.Origin or context.Root.Position
	-- Tamamo's Swap Step: with her Mirror Fox alive, she and the clone trade places (TamamoService); else the dash
	if context.Definition.SwapStep and champion("Tamamo").SwapStep(context, origin) then
		return
	end
	-- Lyra's Waltz: a swap with the ally by the cursor (LyraService); with no partner, the plain dash below
	if context.Definition.Waltz and champion("Lyra").Waltz(context, origin) then
		return
	end
	-- Skadi: a Glide from ice goes further (SkadiLogic, as the client's DashController does); Avalanche Step
	-- (Dash.Away) goes away from the cursor.
	if context.Definition.Glide then
		local SkadiLogic = require(ReplicatedStorage.Shared.Champions.SkadiLogic) :: any
		context.Definition = SkadiLogic.DashDefinition(context.Definition, caster, origin)
	end
	if context.Definition.Dash.Away then
		context.Direction = -context.Direction
		context.AimPoint = origin + context.Direction * context.Definition.Dash.Distance
	end
	local dash = context.Definition.Dash
	local rewind = context.Rewind or 0
	local function seenAt(model: Model, root: BasePart): Vector3
		return (if rewind > 0 then LagCompensation.PositionAt(model, rewind) else nil) or root.Position
	end
	-- A colliding dash without Carry sweeps its path while it runs (see below), so it meets enemies
	-- that move into or out of the way; it is resolved up front only to the walls.
	local sweeping = dash.Collide ~= nil and not dash.Collide.Carry and not dash.Teleport
	local destination, collided, carried
	if dash.Swing then
		destination = champion("Ariadne").Swing(context, origin)
	elseif sweeping then
		destination = ArenaQuery.ResolveDash(context.Definition, origin, context.Direction, context.AimPoint, Config.Combat.CharacterRadius)
	else
		destination, collided, carried = ArenaQuery.ResolveCollidingDash(
			context.Definition,
			origin,
			context.Direction,
			context.AimPoint,
			Config.Combat.CharacterRadius,
			Config.Combat.HitboxRadius,
			function(model)
				return CombatService.CanAffect(context.Caster, model, context.Definition.Affects)
			end
		)
	end
	local duration = ArenaQuery.DashDuration(context.Definition, origin, destination)
	local total = dash.Startup + duration + dash.Recovery
	-- PlantRod: a lightning rod is left where the dash started.
	if context.Definition.PlantRod then
		context.PlantedRod = RodService.Plant(context.Caster, origin)
	end

	CharacterStateService.Apply(context.Caster, CombatTypes.Status.Dashing, total)
	if dash.Invulnerable then
		task.delay(dash.Startup, function()
			CombatService.ApplyStatus(nil, context.Caster, CombatTypes.Status.Invulnerable, dash.Duration)
		end)
	end
	-- Haste = { Duration, Multiplier }: a speed boost once the dash finishes.
	if dash.Haste then
		task.delay(dash.Startup + duration, function()
			if CombatService.IsAlive(context.Caster) then
				CharacterStateService.BeginHaste(context.Caster, dash.Haste.Duration, dash.Haste.Multiplier)
				CombatEvent:FireAllClients("Hasted", { Target = context.Caster, AbilityId = context.Definition.Id, Duration = dash.Haste.Duration })
			end
		end)
	end
	-- Slack covers latency between the client's predicted start and this request.
	if not context.DisplacementGranted then
		MovementValidationService.GrantDisplacement(context.Caster, (destination - origin).Magnitude + 3, total + 1)
	end
	if not context.Player then
		moveNpcDash(context, origin, destination, dash, duration)
	end

	CombatEvent:FireAllClients("Dash", {
		Caster = context.Caster,
		AbilityId = context.Definition.Id,
		From = origin,
		To = destination,
		Startup = dash.Startup,
		Duration = duration,
		Teleport = dash.Teleport == true,
	})

	local leap = dash.Leap
	if leap then
		local landAfter = dash.Startup + dash.Duration
		CombatEvent:FireAllClients("LeapStarted", {
			Caster = context.Caster,
			AbilityId = context.Definition.Id,
			Position = destination,
			Radius = leap.Radius,
			Duration = landAfter,
		})
		markDanger(caster, destination, leap.Radius, landAfter + 0.1)
		task.delay(landAfter, function()
			if not CombatService.IsAlive(context.Caster) then
				return
			end
			-- Resolve at the telegraphed (server-validated) circle: the caster's client drives the
			-- leap, so its replicated position still trails the landing point at this moment.
			local landing = destination
			local reach = leap.Radius + Config.Combat.HitboxRadius * 0.5
			-- Trials boon Earthquake: the landing also deals damage (applied after the sweep below)
			local quake = if context.Definition.Id == "BrontLeap" and hasBoon(caster, "BrontQuakeLeap") then boonValue(caster, "BrontQuakeLeap", 16) else 0
			local quaked: { Model } = {}
			for model, combatant in CombatService.GetCombatants() do
				if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Enemies") then
					local offset = flat(landing - combatant.Root.Position)
					local bonus = CombatService.HitboxBonus(model)
					if offset.Magnitude <= reach + bonus and not CharacterStateService.Has(model, CombatTypes.Status.Invulnerable) then
						CharacterStateService.Interrupt(model)
						-- Snare = { Multiplier, Duration }: slowed to Multiplier, fading back to full speed
						local snare = leap.Snare
						if type(snare) == "table" and CombatService.ApplyStatus(caster, model, CombatTypes.Status.Slowed, snare.Duration) then
							CharacterStateService.BeginSlow(model, snare.Duration, snare.Multiplier, true)
						end
						local room = offset.Magnitude - (Config.Combat.HitboxRadius + Config.Combat.CharacterRadius + bonus)
						local pull = math.min(leap.Pull, room)
						if pull > 0.3 then
							ForcedMovementService.Push(model, offset.Unit, pull, leap.PullDuration, nil, caster)
						end
						if quake > 0 then
							table.insert(quaked, model)
						end
					end
				end
			end
			for _, model in quaked do
				hit(context, model, quake)
			end
			if quake > 0 then
				boonFx("BrontQuakeLeap", "Quake", caster, landing, quaked, { Radius = leap.Radius })
			end
			CombatEvent:FireAllClients("LeapLanded", {
				Caster = context.Caster,
				AbilityId = context.Definition.Id,
				Position = landing,
				Radius = leap.Radius,
			})
		end)
	end

	-- Cleave = { Range, Angle }: a cone strike from where the dash ends, the moment it gets there.
	local cleave = context.Definition.Cleave
	if cleave then
		task.delay(dash.Startup + duration, function()
			if CombatService.IsAlive(context.Caster) then
				strikeCone(context, destination, context.Direction, cleave)
			end
		end)
	end

	local definition = context.Definition
	if definition.PassAllies then
		champion("Ostra").Sunstep(context, origin, destination, duration)
	end
	if definition.PassEnemies then
		champion("Oren").Lunge(context, origin, destination, duration)
	end
	if definition.InkPool then
		champion("Oren").Pool(context, origin)
	end
	if definition.Avalanche then
		champion("Skadi").Avalanche(context, origin, destination, duration)
	end
	if definition.Glide then
		champion("Skadi").Glide(context, definition.OnIce == true)
	end

	-- Collision resolves the moment the caster reaches the enemy, and only if the enemy is still
	-- there, so sidestepping a telegraphed charge works. Both checks use the dash's own path, not the
	-- caster's replicated position, which lags behind a fast dash.
	local collide = dash.Collide
	if collide and collided and collide.Carry and carried then
		-- Carry: the dash runs straight through. When the caster reaches the enemy, the enemy is hit
		-- and pushed ahead at the dash's own speed for the rest of the dash, so both travel together.
		local carry = collide.Carry
		local pathLength = math.max(flat(destination - origin).Magnitude, 0.01)
		local speed = pathLength / math.max(duration, 0.01)
		local victim = CombatService.Get(collided)
		local enemyStart = victim and victim.Root.Position
		-- The charging player's own client moves the enemy during the carry (DashController), so on
		-- their screen both travel together with no network delay; the server lends it the enemy's
		-- physics for the dash and checks where the enemy ends up.
		local lent = context.Player ~= nil and victim ~= nil and not victim.Root.Anchored
		if lent and victim then
			MovementValidationService.Suspend(collided, dash.Startup + duration + 1)
			victim.Root:SetNetworkOwner(context.Player)
			task.delay(dash.Startup + duration + 0.2, function()
				if not victim.Root.Parent then
					return
				end
				local expected = enemyStart + context.Direction * carried.Travel
				local now = victim.Root.Position
				if flat(now - expected).Magnitude > 4 then
					-- the lending client moved them somewhere implausible: put them where the carry ends
					victim.Model:PivotTo(CFrame.new(expected.X, now.Y, expected.Z) * victim.Root.CFrame.Rotation)
				end
				victim.Root.AssemblyLinearVelocity = Vector3.new(0, victim.Root.AssemblyLinearVelocity.Y, 0)
				victim.Root:SetNetworkOwner(victim.Player)
				if victim.Player then
					MovementValidationService.Resync(collided)
				end
			end)
		end
		task.delay(dash.Startup + carried.Contact / speed, function()
			local target = CombatService.Get(collided)
			if not target or not target.Alive or not CombatService.IsAlive(context.Caster) then
				return
			end
			-- They must still be on the charge's path (sidestepping it works). This checks the path, not
			-- the caster's replicated position, which lags behind a fast dash.
			local offset = flat(target.Root.Position - origin)
			local along = offset:Dot(context.Direction)
			local side = (offset - context.Direction * along).Magnitude
			if side > Config.Combat.HitboxRadius + Config.Combat.CharacterRadius + 1 + CombatService.HitboxBonus(collided) or along < -1 then
				return
			end
			if hit(context, collided, collide.Damage, Delivery.Melee) then
				return
			end
			if CharacterStateService.Has(collided, CombatTypes.Status.Invulnerable) or carried.Travel < 0.3 then
				return
			end
			local carryTime = carried.Travel / speed
			if not lent then
				ForcedMovementService.Push(collided, context.Direction, carried.Travel, carryTime, nil, caster)
			else
				CombatService.RecordDisable(caster, collided, carryTime)
			end
			if carried.Travel < carry.Distance - 0.5 and carry.WallStun then
				task.delay(carryTime, function()
					if CombatService.IsAlive(collided) then
						CombatService.ApplyStatus(context.Caster, collided, CombatTypes.Status.Stunned, carry.WallStun)
					end
				end)
			end
		end)
	elseif collide and sweeping then
		-- Sweep: each frame the dash's own path (not the caster's replicated position, which trails a
		-- fast dash) advances, and the stretch covered is tested against enemies where the caster's
		-- client saw them (else where they are now), as DashController does on that client. The first
		-- one met is struck; the caster's client stops itself there.
		local reach = Config.Combat.HitboxRadius + DASH_HIT_SLACK + Config.Combat.CharacterRadius * 0.5
		local length = flat(destination - origin).Magnitude
		local function isEnemy(model: Model): boolean
			return model ~= context.Caster and CombatService.IsAlive(model) and not underground(model)
				and CombatService.CanAffect(context.Caster, model, context.Definition.Affects)
		end
		task.spawn(function()
			task.wait(dash.Startup)
			local started = os.clock()
			local covered = 0
			while covered < length do
				RunService.Heartbeat:Wait()
				if not CombatService.IsAlive(context.Caster) or CharacterStateService.Has(context.Caster, CombatTypes.Status.Stunned) then
					return
				end
				local reached = math.min((os.clock() - started) / math.max(duration, 0.01), 1) * length
				local from = origin + context.Direction * covered
				local victim, along = ArenaQuery.FirstCombatantOnPath(from, context.Direction, reached - covered, reach, isEnemy, seenAt)
				if not victim then
					victim, along = ArenaQuery.FirstCombatantOnPath(from, context.Direction, reached - covered, reach, isEnemy)
				end
				covered = reached
				if victim then
					local damage = collide.Damage
					if type(collide.DamageRamp) == "table" then
						-- DamageRamp: by how far the dash had come when it met them
						damage = sweepDamage(context.Definition, flat(from - origin).Magnitude + (along or 0))
					end
					if hit(context, victim, damage, Delivery.Melee) then
						return -- countered
					end
					CombatEvent:FireAllClients("DashCollided", { Caster = context.Caster, Target = victim, AbilityId = context.Definition.Id })
					if collide.Stun and collide.Stun > 0 then
						CombatService.ApplyStatus(context.Caster, victim, CombatTypes.Status.Stunned, collide.Stun)
					end
					local knockback = collide.KnockbackDistance
					if knockback and not CharacterStateService.Has(victim, CombatTypes.Status.Invulnerable) then
						-- lent to the caster's client (DrivePush), so on their screen it starts at once
						ForcedMovementService.Push(victim, context.Direction, knockback, collide.KnockbackDuration, context.Player, caster)
					end
					-- a bot's dash stops at the contact, as a player's client stops its own
					if not context.Player then
						ForcedMovementService.Stop(caster)
					end
					return
				end
			end
		end)
	end
end

Handlers[T.DirectionalDash] = executeDash
Handlers[T.TargetedDash] = executeDash

-- Marks the target area for everyone, then resolves each configured strike: a telegraph for
-- Area.Warning seconds, followed by an area hit. Remaining strikes stop if the caster dies.
-- Splash: something thrown from the caster lands at the target point after FlightTime and affects
-- allies within Area.Radius there. Heal heals the one ally nearest the centre; Cleanse removes every
-- debuff (statuses, poison, petrify, mark stacks) from all of them.
local function throwSplash(context: CastContext)
	local definition = context.Definition
	local splash = definition.Splash
	local center = context.TargetPoint
	local radius = definition.Area.Radius
	CombatEvent:FireAllClients("SplashThrown", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		From = context.Root.Position,
		Position = center,
		Radius = radius,
		FlightTime = splash.FlightTime,
	})
	task.delay(splash.FlightTime, function()
		if not CombatService.IsAlive(context.Caster) then
			return
		end
		local reach = radius + Config.Combat.HitboxRadius * 0.5
		-- Heal catches the nearest ally within CatchRadius (a little wider than the splash drawn), so a
		-- moving ally is not lost
		local catchReach = if splash.Heal then (splash.CatchRadius or radius) + Config.Combat.HitboxRadius * 0.5 else reach
		local inside: { { Model: Model, Distance: number } } = {}
		for model, combatant in CombatService.GetCombatants() do
			if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Allies") and model:GetAttribute("Objective") ~= true then
				local distance = flat(combatant.Root.Position - center).Magnitude
				if distance <= math.max(reach, catchReach) then
					table.insert(inside, { Model = model, Distance = distance })
				end
			end
		end
		table.sort(inside, function(a, b)
			return a.Distance < b.Distance
		end)
		local affected: { Model } = {}
		if splash.Heal and inside[1] and inside[1].Distance <= catchReach then
			CombatService.Heal(context.Caster, inside[1].Model, splash.Heal)
			table.insert(affected, inside[1].Model)
		end
		if splash.Cleanse then
			for _, entry in inside do
				if entry.Distance > reach then
					continue
				end
				local removed = CombatService.Cleanse(entry.Model)
				if clearMarks(entry.Model) then
					table.insert(removed, "Marks")
				end
				table.insert(affected, entry.Model)
				if #removed > 0 then
					CombatEvent:FireAllClients("Cleansed", { Target = entry.Model, Removed = removed })
				end
			end
		end
		CombatEvent:FireAllClients("SplashLanded", {
			Caster = context.Caster,
			AbilityId = definition.Id,
			Position = center,
			Radius = radius,
			Targets = affected,
		})
	end)
end

-- Whirlpool = { Gather, PullDuration } (Targeting GroundArea, with Area = { Radius }): a whirlpool opens
-- at the target point, visible to everyone, and gathers for Gather seconds; then every enemy in Radius
-- is dragged to its centre over PullDuration and takes the ability's Damage and OnHit there (an area
-- effect, so counters do not apply). The nearest enemy is dragged onto the centre and the rest to just
-- beside it, so their bodies do not end up inside one another. Nothing happens if the caster dies
-- while it gathers.
local function openWhirlpool(context: CastContext)
	local definition = context.Definition
	local pool = definition.Whirlpool
	local centre = context.TargetPoint
	local radius = definition.Area.Radius
	CombatEvent:FireAllClients("WhirlpoolOpened", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		Position = centre,
		Radius = radius,
		Gather = pool.Gather,
	})
	markDanger(context.Caster, centre, radius, pool.Gather + 0.1)
	task.delay(pool.Gather, function()
		if not CombatService.IsAlive(context.Caster) then
			CombatEvent:FireAllClients("WhirlpoolBurst", { AbilityId = definition.Id, Position = centre, Radius = radius, Targets = {}, Fizzled = true })
			return
		end
		local reach = radius + Config.Combat.HitboxRadius * 0.5
		local inside: { { Model: Model, Offset: Vector3 } } = {}
		for model, combatant in CombatService.GetCombatants() do
			if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Enemies") then
				local offset = flat(centre - combatant.Root.Position)
				if offset.Magnitude <= reach + CombatService.HitboxBonus(model) then
					table.insert(inside, { Model = model, Offset = offset })
				end
			end
		end
		table.sort(inside, function(a, b)
			return a.Offset.Magnitude < b.Offset.Magnitude
		end)
		local caught: { Model } = {}
		for i, entry in inside do
			table.insert(caught, entry.Model)
			if not CharacterStateService.Has(entry.Model, CombatTypes.Status.Invulnerable) then
				local stopShort = if i == 1 then 0 else Config.Combat.CharacterRadius * 2 + 0.2
				local travel = entry.Offset.Magnitude - stopShort
				if travel > 0.3 then
					ForcedMovementService.Push(entry.Model, entry.Offset.Unit, travel, pool.PullDuration, context.Player, context.Caster)
				end
			end
		end
		CombatEvent:FireAllClients("WhirlpoolPulled", { AbilityId = definition.Id, Position = centre, Duration = pool.PullDuration, Targets = caught })
		task.delay(pool.PullDuration, function()
			local struck: { Model } = {}
			for _, model in caught do
				if CombatService.IsAlive(model) then
					hit(context, model)
					table.insert(struck, model)
				end
			end
			CombatEvent:FireAllClients("WhirlpoolBurst", { AbilityId = definition.Id, Position = centre, Radius = radius, Targets = struck })
		end)
	end)
end

-- Gamble = { FlightTime, Explosion = { Damage, Ignite }, Poison = { Damage, Poison = { Damage, Ticks } },
-- Slow = { Damage, Slowed } } (Targeting GroundArea, with Area = { Radius }): one of the three potions (the
-- one lit when a Toggle shuffle is stopped, else one at random) is lobbed to the target point and lands
-- after FlightTime, hitting every enemy within Area.Radius with its effect (an area effect, so counters
-- do not apply). Clients learn the pick from GambleThrown.
local GAMBLE_POTIONS = { "Explosion", "Poison", "Slow" }
-- (defined with the oil pools below)
local igniteOilPools: (CastContext, Vector3, number, any) -> ()

local function throwGamble(context: CastContext)
	local definition = context.Definition
	local gamble = definition.Gamble
	local pick = GAMBLE_POTIONS[context.Pick or math.random(#GAMBLE_POTIONS)]
	local center = context.TargetPoint
	local radius = definition.Area.Radius
	CombatEvent:FireAllClients("GambleThrown", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		Pick = pick,
		From = context.Root.Position,
		Position = center,
		Radius = radius,
		FlightTime = gamble.FlightTime,
	})
	task.delay(gamble.FlightTime, function()
		if not CombatService.IsAlive(context.Caster) then
			return
		end
		local effect = gamble[pick]
		local reach = radius + Config.Combat.HitboxRadius * 0.5
		local struck: { Model } = {}
		for model, combatant in CombatService.GetCombatants() do
			if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Enemies") and flat(combatant.Root.Position - center).Magnitude <= reach + CombatService.HitboxBonus(model) then
				table.insert(struck, model)
				hit(context, model, effect.Damage or 0)
				if effect.Poison then
					CombatService.Poison(context.Caster, model, effect.Poison.Damage, effect.Poison.Ticks, definition.Id)
				end
				if effect.Slowed then
					CombatService.ApplyStatus(context.Caster, model, CombatTypes.Status.Slowed, effect.Slowed)
				end
				-- Ignite = { Damage, Ticks }: the blast sets an Oiled enemy alight (the oil is used up)
				local ignite = effect.Ignite
				if ignite and CombatService.IsAlive(model) and CharacterStateService.Has(model, CombatTypes.Status.Oiled) then
					CharacterStateService.Remove(model, CombatTypes.Status.Oiled)
					if CombatService.Burn(context.Caster, model, ignite.Damage, ignite.Ticks, definition.Id) then
						CombatEvent:FireAllClients("Ignited", { Target = model, Source = context.Caster, AbilityId = definition.Id, Duration = ignite.Ticks })
					end
				end
			end
		end
		-- ...and any of the caster's team's oil puddles it reaches
		if effect.Ignite then
			igniteOilPools(context, center, radius, effect.Ignite)
		end
		CombatEvent:FireAllClients("GambleLanded", {
			Caster = context.Caster,
			AbilityId = definition.Id,
			Pick = pick,
			Position = center,
			Radius = radius,
			Hits = struck,
		})
	end)
end

-- OilPool = { FlightTime, Duration, OilDuration, TickInterval } (Targeting GroundArea, with Area =
-- { Radius }): a glob of oil lobbed to the target point splashes into a puddle lasting Duration. Enemies
-- in it are Oiled and Slowed for OilDuration, refreshed while they stay. Fire with OnHit.Ignite that
-- reaches the puddle sets it alight (igniteOilPools).
type OilPool = { Id: number, Caster: Model, Position: Vector3, Radius: number }
local oilPools: { [number]: OilPool } = {}
local nextPoolId = 0

local function coat(context: CastContext, model: Model, duration: number)
	if CharacterStateService.Has(model, CombatTypes.Status.Oiled) then
		-- still standing in it: extended quietly (no new status event every tick)
		if not CharacterStateService.Has(model, CombatTypes.Status.Invulnerable) then
			CharacterStateService.Apply(model, CombatTypes.Status.Oiled, duration)
			CharacterStateService.Apply(model, CombatTypes.Status.Slowed, duration)
		end
	elseif CombatService.ApplyStatus(context.Caster, model, CombatTypes.Status.Oiled, duration) then
		CombatService.ApplyStatus(context.Caster, model, CombatTypes.Status.Slowed, duration)
	end
end

local function throwOil(context: CastContext)
	local definition = context.Definition
	local oil = definition.OilPool
	local center = context.TargetPoint
	local radius = definition.Area.Radius
	CombatEvent:FireAllClients("OilThrown", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		From = context.Root.Position,
		Position = center,
		FlightTime = oil.FlightTime,
	})
	task.delay(oil.FlightTime, function()
		if not CombatService.IsAlive(context.Caster) then
			return
		end
		nextPoolId += 1
		local pool: OilPool = { Id = nextPoolId, Caster = context.Caster, Position = center, Radius = radius }
		oilPools[pool.Id] = pool
		CombatEvent:FireAllClients("OilPoolCreated", {
			Id = pool.Id,
			Caster = context.Caster,
			AbilityId = definition.Id,
			Position = center,
			Radius = radius,
			Duration = oil.Duration,
		})
		local elapsed = 0
		while elapsed < oil.Duration and oilPools[pool.Id] == pool and CombatService.IsAlive(context.Caster) do
			for model, combatant in CombatService.GetCombatants() do
				if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Enemies") and flat(combatant.Root.Position - center).Magnitude <= radius then
					coat(context, model, oil.OilDuration)
				end
			end
			task.wait(oil.TickInterval)
			elapsed += oil.TickInterval
		end
		if oilPools[pool.Id] == pool then
			oilPools[pool.Id] = nil
			CombatEvent:FireAllClients("OilPoolEnded", { Id = pool.Id, Reason = "Expired" })
		end
	end)
end

-- Fire with OnHit.Ignite reaching an oil puddle of the caster's team (overlapping the circle of `radius`
-- round `center`): it goes up in flames and is gone, and every enemy standing in it starts burning.
igniteOilPools = function(context: CastContext, center: Vector3, radius: number, ignite)
	for id, pool in oilPools do
		if CombatService.CanAffect(context.Caster, pool.Caster, "Allies") and flat(pool.Position - center).Magnitude <= radius + pool.Radius then
			oilPools[id] = nil
			CombatEvent:FireAllClients("OilPoolEnded", { Id = id, Reason = "Ignited" })
			for model, combatant in CombatService.GetCombatants() do
				if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Enemies")
					and flat(combatant.Root.Position - pool.Position).Magnitude <= pool.Radius
					and not CharacterStateService.Has(model, CombatTypes.Status.Burning)
				then
					CharacterStateService.Remove(model, CombatTypes.Status.Oiled)
					if CombatService.Burn(context.Caster, model, ignite.Damage, ignite.Ticks, context.Definition.Id) then
						CombatEvent:FireAllClients("Ignited", { Target = model, Source = context.Caster, AbilityId = context.Definition.Id, Duration = ignite.Ticks })
					end
				end
			end
		end
	end
end

Handlers[T.GroundArea] = function(context)
	local definition = context.Definition
	if definition.Splash then
		throwSplash(context)
		return
	end
	if definition.Gamble then
		throwGamble(context)
		return
	end
	if definition.OilPool then
		throwOil(context)
		return
	end
	if definition.Whirlpool then
		openWhirlpool(context)
		return
	end
	if definition.Bloom then
		champion("Ostra").ThrowBloom(context)
		return
	end
	if definition.Spindle then
		champion("Ariadne").Plant(context)
		return
	end
	if definition.Sinkhole then
		champion("Khepri").Sinkhole(context)
		return
	end
	if definition.GlacialShard then
		champion("Skadi").Shard(context)
		return
	end
	if definition.Sentinel then
		champion("Skadi").Sentinel(context)
		return
	end
	if definition.Blizzard then
		champion("Skadi").Blizzard(context)
		return
	end
	if definition.Lanterns then
		champion("Tamamo").Lanterns(context)
		return
	end
	-- Rod = { FlightTime }: a lightning rod thrown to the target point, planted where it lands.
	local throw = definition.Rod
	if throw then
		CombatEvent:FireAllClients("RodThrown", {
			Caster = context.Caster,
			AbilityId = definition.Id,
			From = context.Root.Position,
			To = context.TargetPoint,
			FlightTime = throw.FlightTime,
		})
		task.delay(throw.FlightTime, function()
			if CombatService.IsAlive(context.Caster) then
				RodService.Plant(context.Caster, context.TargetPoint)
			end
		end)
		return
	end
	local area = definition.Area
	local center = context.TargetPoint
	local strikes = area.Strikes or { { Offset = Vector2.zero, Delay = 0 } }

	local lastDelay = 0
	for _, strike in strikes do
		lastDelay = math.max(lastDelay, strike.Delay)
	end
	local duration = lastDelay + area.Warning
	CombatEvent:FireAllClients("AreaMarked", {
		Caster = context.Caster,
		AbilityId = definition.Id,
		Position = center,
		Radius = area.Radius,
		Duration = duration,
	})

	-- Area.Tick = { Damage, Interval }: enemies anywhere in the area take Damage every Interval for
	-- the whole duration, and the strikes become visual only.
	local tick = area.Tick
	if tick then
		task.spawn(function()
			local elapsed = 0
			while elapsed <= duration + 1e-3 and CombatService.IsAlive(context.Caster) do
				resolveArea(context, center, area.Radius, tick.Damage)
				task.wait(tick.Interval)
				elapsed += tick.Interval
			end
		end)
	end

	for _, strike in strikes do
		local position = center + Vector3.new(strike.Offset.X, 0, strike.Offset.Y) * area.Radius
		task.delay(strike.Delay, function()
			if not CombatService.IsAlive(context.Caster) then
				return
			end
			CombatEvent:FireAllClients("AreaTelegraph", {
				AbilityId = definition.Id,
				Position = position,
				Radius = area.StrikeRadius,
				Duration = area.Warning,
			})
			markDanger(context.Caster, position, area.StrikeRadius, area.Warning + 0.1)
			task.delay(area.Warning, function()
				if not CombatService.IsAlive(context.Caster) then
					return
				end
				if not tick then
					resolveArea(context, position, area.StrikeRadius)
				end
				CombatEvent:FireAllClients("AreaImpact", {
					AbilityId = definition.Id,
					Position = position,
					Radius = area.StrikeRadius,
				})
			end)
		end)
	end
end

local nextZoneId = 0

-- Persistent zone: every TickInterval, enemies inside take Damage, (optionally) allies inside are
-- Shrouded, and (optionally) the caster inside is Invisible. Invisibility is re-applied every tick,
-- so using an ability reveals the caster only until the next tick, and leaving the zone ends it.
-- Ends early if the caster dies.
local function runZone(context: CastContext, center: Vector3)
	local definition = context.Definition
	local zone = definition.Zone
	nextZoneId += 1
	local zoneId = nextZoneId
	CombatEvent:FireAllClients("ZoneCreated", {
		Id = zoneId,
		Caster = context.Caster,
		AbilityId = definition.Id,
		Position = center,
		Radius = zone.Radius,
		Duration = zone.Duration,
		Follow = zone.Follow == true,
	})
	if not zone.Follow and ((definition.Damage or 0) > 0 or definition.OnHit) then
		markDanger(context.Caster, center, zone.Radius, zone.Duration)
	end

	task.spawn(function()
		local elapsed = 0
		while elapsed < zone.Duration and CombatService.IsAlive(context.Caster) do
			-- Follow: the zone moves with the caster.
			if zone.Follow then
				center = flat(context.Root.Position) + Vector3.new(0, Config.Arena.FloorY, 0)
			end
			for model, combatant in CombatService.GetCombatants() do
				if combatant.Alive and not underground(model) and flat(combatant.Root.Position - center).Magnitude <= zone.Radius then
					if CombatService.CanAffect(context.Caster, model, definition.Affects) then
						hit(context, model)
					elseif zone.ShroudAllies and CombatService.CanAffect(context.Caster, model, "Allies") then
						CharacterStateService.Apply(model, CombatTypes.Status.Shrouded, zone.TickInterval + 0.15)
					end
					if zone.CasterInvisible and model == context.Caster then
						CharacterStateService.Apply(model, CombatTypes.Status.Invisible, zone.TickInterval + 0.15)
					end
				end
			end
			task.wait(zone.TickInterval)
			elapsed += zone.TickInterval
		end
		CombatEvent:FireAllClients("ZoneEnded", { Id = zoneId })
	end)
end

-- Who an AllyShield cast at `aimPoint` lands on: the living ally (never the arena orb) within `range` of
-- the caster standing nearest the aim point, or the caster when they are nearest.
local function allyShieldTarget(caster: Model, aimPoint: Vector3, range: number): Model
	local self = CombatService.Get(caster)
	if not self then
		return caster
	end
	local best = caster
	local bestDistance = flat(self.Root.Position - aimPoint).Magnitude
	for model, combatant in CombatService.GetCombatants() do
		if model == caster or not combatant.Alive or model:GetAttribute("Objective") == true or not CombatService.CanAffect(caster, model, "Allies") then
			continue
		end
		if flat(combatant.Root.Position - self.Root.Position).Magnitude > range then
			continue
		end
		local distance = flat(combatant.Root.Position - aimPoint).Magnitude
		if distance < bestDistance then
			best = model
			bestDistance = distance
		end
	end
	return best
end

-- SelfBuff abilities that belong to a champion service, by the definition key that marks them.
local SELF_BUFF_CHAMPIONS: { { Key: string, Service: string, Method: string } } = {
	{ Key = "Snap", Service = "Ariadne", Method = "Snap" },
	{ Key = "Labyrinth", Service = "Ariadne", Method = "Labyrinth" },
	{ Key = "Link", Service = "Ostra", Method = "Link" },
	{ Key = "Seal", Service = "Oren", Method = "Seal" },
	{ Key = "Final", Service = "Oren", Method = "Final" },
	{ Key = "Sunrise", Service = "Ostra", Method = "Sunrise" },
	{ Key = "DuneShell", Service = "Khepri", Method = "Shell" },
	{ Key = "RollingSun", Service = "Khepri", Method = "Roll" },
	{ Key = "Chorus", Service = "Lyra", Method = "Chorus" },
	{ Key = "Crescendo", Service = "Lyra", Method = "Crescendo" },
	{ Key = "Finale", Service = "Lyra", Method = "Finale" },
	{ Key = "MirrorFox", Service = "Tamamo", Method = "MirrorFox" },
	{ Key = "Gates", Service = "Tamamo", Method = "Gates" },
}

-- Phase: the caster dissolves into smoke. Invulnerable and Phased last the same time; the client
-- hides the body and draws the smoke from the Status_Phased attribute.
Handlers[T.SelfBuff] = function(context)
	-- Storm = { Radius, Damage, Statuses }: every one of the caster's rods is struck by lightning and
	-- explodes (AbilityService refuses the cast while they have none).
	local storm = context.Definition.Storm
	if storm then
		CombatEvent:FireAllClients("StormCalled", { Caster = context.Caster, AbilityId = context.Definition.Id })
		for _, rod in RodService.OwnedBy(context.Caster) do
			detonateRod(context, rod, storm, true)
		end
		return
	end
	-- ClassAbility = "<Taunt | Backstab | Vent | Resurrect>": a Pantheon Online class-only ability, run by
	-- Services/Online/ClassAbilities (Cast(context))
	if context.Definition.ClassAbility then
		local online = (script.Parent :: any):FindFirstChild("Online")
		local module = online and online:FindFirstChild("ClassAbilities")
		if module then
			(require(module) :: any).Cast(context)
		end
		return
	end
	for _, entry in SELF_BUFF_CHAMPIONS do
		if context.Definition[entry.Key] then
			champion(entry.Service)[entry.Method](context)
			return
		end
	end
	local selfShield = context.Definition.SelfShield
	if selfShield then
		CombatService.AddShield(context.Caster, selfShield.Amount, selfShield.Duration)
		CombatEvent:FireAllClients("SelfShield", {
			Caster = context.Caster,
			AbilityId = context.Definition.Id,
			Duration = selfShield.Duration,
		})
		return
	end
	-- AllyShield: the ally (or the caster) standing nearest the aim point, within Range of the caster if it
	-- has one (Sanctuary has none: any distance)
	local allyShield = context.Definition.AllyShield
	if allyShield then
		local target = allyShieldTarget(context.Caster, context.AimPoint or context.Root.Position, allyShield.Range or math.huge)
		CombatService.AddShield(target, allyShield.Amount, allyShield.Duration, context.Caster)
		CombatEvent:FireAllClients("SelfShield", {
			Caster = context.Caster,
			Target = target,
			AbilityId = context.Definition.Id,
			Duration = allyShield.Duration,
		})
		return
	end
	local teamShield = context.Definition.TeamShield
	if teamShield then
		local centre = context.Root.Position
		local shielded = {}
		for model, combatant in CombatService.GetCombatants() do
			if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Allies")
				and flat(combatant.Root.Position - centre).Magnitude <= teamShield.Radius
			then
				CombatService.AddShield(model, teamShield.Amount, teamShield.Duration, context.Caster)
				table.insert(shielded, model)
			end
		end
		CombatEvent:FireAllClients("TeamShield", {
			Caster = context.Caster,
			AbilityId = context.Definition.Id,
			Radius = teamShield.Radius,
			Targets = shielded,
			Duration = teamShield.Duration,
		})
		return
	end
	-- Statue = { Duration, Heal, HealTicks, Radius, Damage, Knockback = { Distance, Duration } }: the caster
	-- turns to gold (Gilded and Invulnerable: no moving or acting, no damage taken) and heals Heal over
	-- Duration in HealTicks steps; then the gold bursts, hitting every enemy within Radius for Damage and
	-- knocking them back (an area effect, so counters do not apply).
	local statue = context.Definition.Statue
	if statue then
		local caster = context.Caster
		CharacterStateService.Apply(caster, CombatTypes.Status.Gilded, statue.Duration)
		CombatService.ApplyStatus(nil, caster, CombatTypes.Status.Invulnerable, statue.Duration)
		CombatEvent:FireAllClients("StatueStarted", { Caster = caster, AbilityId = context.Definition.Id, Duration = statue.Duration })
		for i = 1, statue.HealTicks do
			task.delay(statue.Duration * i / statue.HealTicks, function()
				CombatService.Heal(caster, caster, statue.Heal / statue.HealTicks)
			end)
		end
		task.delay(statue.Duration, function()
			if not CombatService.IsAlive(caster) then
				return
			end
			local centre = flat(context.Root.Position) + Vector3.new(0, Config.Arena.FloorY, 0)
			local reach = statue.Radius + Config.Combat.HitboxRadius * 0.5
			local struck: { Model } = {}
			for model, combatant in CombatService.GetCombatants() do
				if combatant.Alive and CombatService.CanAffect(caster, model, "Enemies") and flat(combatant.Root.Position - centre).Magnitude <= reach + CombatService.HitboxBonus(model) then
					table.insert(struck, model)
					hit(context, model, statue.Damage)
					local push = statue.Knockback
					if push and CombatService.IsAlive(model) and not CharacterStateService.Has(model, CombatTypes.Status.Invulnerable) then
						local away = flat(combatant.Root.Position - centre)
						local direction = if away.Magnitude > 0.05 then away.Unit else flat(context.Root.CFrame.LookVector).Unit
						ForcedMovementService.Push(model, direction, push.Distance, push.Duration, context.Player, caster)
					end
				end
			end
			CombatEvent:FireAllClients("StatueBurst", {
				Caster = caster,
				AbilityId = context.Definition.Id,
				Position = centre,
				Radius = statue.Radius,
				Hits = struck,
			})
		end)
		return
	end
	-- Burrow: underground until it runs out or the slot is pressed again (context.Hold), then out again,
	-- hitting enemies round the hole and shielding the caster for each one hit. Underground the caster is
	-- invulnerable, projectiles pass over them, and they pass under ability walls (collision group
	-- "Burrowed", which does not collide with "AbilityWall").
	local burrow = context.Definition.Burrow
	if burrow then
		local caster = context.Caster
		local hold = burrow.Duration + 1 -- the surfacing ends these, not the clock
		CombatService.ApplyStatus(nil, caster, CombatTypes.Status.Invulnerable, hold)
		CharacterStateService.BeginBurrow(caster, hold, burrow.MoveSpeedMultiplier or 1)
		MovementValidationService.PassUnderWalls(caster, hold)
		setCollisionGroup(caster, "Burrowed")
		CombatEvent:FireAllClients("BurrowStarted", { Caster = caster, AbilityId = context.Definition.Id, Duration = burrow.Duration })
		local function surface(reason: string)
			CharacterStateService.Remove(caster, CombatTypes.Status.Burrowed)
			CharacterStateService.Remove(caster, CombatTypes.Status.Invulnerable)
			setCollisionGroup(caster, "Default")
			MovementValidationService.PassUnderWalls(caster, 0.5) -- coming up on a wall's line
			if reason == "Died" or not CombatService.IsAlive(caster) then
				return
			end
			local centre = flat(context.Root.Position) + Vector3.new(0, Config.Arena.FloorY, 0)
			local _, struck = resolveArea(context, centre, burrow.Radius)
			local landed = 0
			for _, model in struck do
				if not CharacterStateService.Has(model, CombatTypes.Status.Invulnerable) then
					landed += 1
				end
			end
			local shield = landed * burrow.ShieldPerHit
			if shield > 0 then
				CombatService.AddShield(caster, shield, burrow.ShieldDuration)
			end
			CombatEvent:FireAllClients("BurrowSurfaced", {
				Caster = caster,
				AbilityId = context.Definition.Id,
				Position = centre,
				Radius = burrow.Radius,
				Hits = struck,
				Shield = shield,
				ShieldDuration = burrow.ShieldDuration,
			})
		end
		-- SurfaceTime: he stops where he is (still underground) while everyone sees the area, then bursts out.
		context.Hold(burrow.Duration, function(reason: string)
			local pause = burrow.SurfaceTime or 0
			if reason == "Died" or pause <= 0 or not CombatService.IsAlive(caster) then
				surface(reason)
				return
			end
			CharacterStateService.Apply(caster, CombatTypes.Status.Planted, pause)
			CombatEvent:FireAllClients("BurrowSurfacing", {
				Caster = caster,
				AbilityId = context.Definition.Id,
				Position = flat(context.Root.Position) + Vector3.new(0, Config.Arena.FloorY, 0),
				Radius = burrow.Radius,
				Duration = pause,
			})
			markDanger(caster, context.Root.Position, burrow.Radius, pause + 0.1)
			task.delay(pause, surface, reason)
		end)
		return
	end
	local phase = context.Definition.Phase
	CombatService.ApplyStatus(nil, context.Caster, CombatTypes.Status.Invulnerable, phase.Duration)
	CharacterStateService.BeginPhase(context.Caster, phase.Duration, phase.MoveSpeedMultiplier or 1)
	CombatEvent:FireAllClients("PhaseStarted", {
		Caster = context.Caster,
		AbilityId = context.Definition.Id,
		Duration = phase.Duration,
	})
end

Handlers[T.Counter] = function(context)
	CounterService.Begin(context.Caster, context.Definition)
end

-- Ring = { Radius, Segments, Height, Thickness }: a solid ring of wall round the caster, in
-- Workspace.AbilityWalls (arena geometry for movement, dashes, projectiles and line of sight; only a
-- Burrow passes under it), until context.Hold ends it. Anyone standing on its line is first pushed off
-- it, to whichever side they are on.
local nextRingId = 0
local function raiseRing(context: CastContext, barrier)
	local ring = barrier.Ring
	local centre = flat(context.Root.Position) + Vector3.new(0, Config.Arena.FloorY, 0)
	nextRingId += 1
	local id = nextRingId
	local band = ring.Thickness / 2 + Config.Combat.CharacterRadius + 0.2
	for model, combatant in CombatService.GetCombatants() do
		local offset = flat(combatant.Root.Position - centre)
		local distance = offset.Magnitude
		if combatant.Alive and math.abs(distance - ring.Radius) < band then
			local out = if distance > 0.05 then offset.Unit else Vector3.xAxis
			local inward = distance < ring.Radius
			local goal = if inward then ring.Radius - band - 0.1 else ring.Radius + band + 0.1
			ForcedMovementService.Push(model, if inward then -out else out, math.abs(goal - distance), 0.12, nil, context.Caster)
		end
	end
	local wall = Instance.new("Model")
	wall.Name = `Ring{id}`
	local chord = 2 * ring.Radius * math.sin(math.pi / ring.Segments) + ring.Thickness * 0.5 -- overlapping, no gaps
	for i = 1, ring.Segments do
		local angle = (i - 0.5) / ring.Segments * math.pi * 2
		local position = centre + Vector3.new(math.cos(angle) * ring.Radius, ring.Height / 2, math.sin(angle) * ring.Radius)
		local part = Instance.new("Part")
		part.Name = "Segment"
		part.Anchored = true
		part.CanCollide = true
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.CollisionGroup = "AbilityWall"
		part.Size = Vector3.new(chord, ring.Height, ring.Thickness)
		part.CFrame = CFrame.lookAt(position, Vector3.new(centre.X, position.Y, centre.Z)) -- X along the ring
		part.Parent = wall
	end
	CombatEvent:FireAllClients("WallRaised", {
		Id = id,
		Caster = context.Caster,
		AbilityId = context.Definition.Id,
		Position = centre,
		Radius = ring.Radius,
		Segments = ring.Segments,
		Duration = barrier.Duration,
	})
	-- Solid once the pushes have cleared its line.
	task.delay(0.15, function()
		if wall.Name ~= "" then
			wall.Parent = workspace.AbilityWalls
		end
	end)
	context.Hold(barrier.Duration, function(reason: string)
		wall.Name = ""
		wall:Destroy()
		CombatEvent:FireAllClients("WallLowered", { Id = id, Caster = context.Caster, Reason = reason })
	end)
end

-- Barrier = { Distance, Length, Duration }: a wall Length studs long, Distance studs in front of the
-- caster and square to their aim, that stops enemy projectiles for Duration seconds.
-- Barrier = { Radius, Duration }: instead a bubble of Radius at the cursor (within the ability's Range),
-- which enemy projectiles cannot pass into or out of.
Handlers[T.Barrier] = function(context)
	local barrier = context.Definition.Barrier
	if barrier.Ring then
		raiseRing(context, barrier)
		return
	end
	if barrier.Sandwall then
		champion("Khepri").Sandwall(context)
		return
	end
	if barrier.Radius then
		local centre = context.TargetPoint
		local id = ProjectileService.AddDome(context.Caster, centre, barrier.Radius, barrier.Duration)
		CombatEvent:FireAllClients("DomeRaised", {
			Id = id,
			Caster = context.Caster,
			AbilityId = context.Definition.Id,
			Position = centre,
			Radius = barrier.Radius,
			Duration = barrier.Duration,
		})
		return
	end
	local centre = flat(context.Root.Position) + context.Direction * barrier.Distance + Vector3.new(0, Config.Arena.FloorY, 0)
	local across = Vector3.new(-context.Direction.Z, 0, context.Direction.X)
	local a = centre - across * barrier.Length / 2
	local b = centre + across * barrier.Length / 2
	local id = ProjectileService.AddBarrier(context.Caster, a, b, barrier.Duration)
	CombatEvent:FireAllClients("BarrierRaised", {
		Id = id,
		Caster = context.Caster,
		AbilityId = context.Definition.Id,
		From = a,
		To = b,
		Duration = barrier.Duration,
	})
end

-- Centred on the caster at release: a persistent Zone if defined, otherwise an instant Area hit.
-- CleanseAllies = true: the hit also removes every debuff from allies inside it, the caster included.
Handlers[T.SelfArea] = function(context)
	local definition = context.Definition
	local center = flat(context.Root.Position) + Vector3.new(0, Config.Arena.FloorY, 0)
	if definition.Zone then
		runZone(context, center)
		return
	end
	local radius = definition.Area.Radius
	local _, struck = resolveArea(context, center, radius)
	local ignite = definition.OnHit and definition.OnHit.Ignite
	if ignite then
		igniteOilPools(context, center, radius, ignite)
	end
	local washed: { Model } = {}
	if definition.CleanseAllies then
		local reach = radius + Config.Combat.HitboxRadius * 0.5
		for model, combatant in CombatService.GetCombatants() do
			if combatant.Alive and CombatService.CanAffect(context.Caster, model, "Allies") and flat(combatant.Root.Position - center).Magnitude <= reach then
				local removed = CombatService.Cleanse(model)
				if clearMarks(model) then
					table.insert(removed, "Marks")
				end
				if #removed > 0 then
					table.insert(washed, model)
					CombatEvent:FireAllClients("Cleansed", { Target = model, Removed = removed })
				end
			end
		end
	end
	CombatEvent:FireAllClients("AreaImpact", {
		AbilityId = definition.Id,
		Position = center,
		Radius = radius,
		Hits = struck,
		Cleansed = washed,
	})
end

-- Beam (Ostra's Lifeline): a held, aimed beam run entirely by her service.
Handlers[T.Beam] = function(context)
	champion("Ostra").Beam(context)
end

-- Shared helpers for the champion services (not targeting types; AbilityService looks up handlers only by
-- definition.Targeting).
Handlers.Hit = hit
Handlers.StrikeCone = strikeCone
Handlers.FireProjectile = fireProjectile
Handlers.AllyShieldTarget = allyShieldTarget
Handlers.BounceTarget = bounceTarget
Handlers.SweepDamage = sweepDamage
Handlers.ClearMarks = clearMarks

return Handlers
