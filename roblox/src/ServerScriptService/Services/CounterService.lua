-- Counter stances (Targeting = Counter). While a combatant is Countering, melee and projectile hits
-- on it are negated by AbilityHandlers (via TryCounter) and the first one triggers the definition's
-- OnMelee or OnProjectile reaction against the attacker. Area strikes and zones never reach here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)
local CooldownService = require(script.Parent.CooldownService)
local ForcedMovementService = require(script.Parent.ForcedMovementService)
local MovementValidationService = require(script.Parent.MovementValidationService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status

local CounterService = {}

type Stance = { Definition: any, Triggered: boolean }
local stances: { [Model]: Stance } = {}

-- Extra information about the incoming hit, supplied by the attacking handler.
export type HitInfo = {
	-- Projectile hits only: re-fires the projectile from newOwner along direction, owned by newOwner.
	Reflect: ((newOwner: Model, direction: Vector3) -> ())?,
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Planar unit vector from a to b, or fallback when they overlap.
local function planarDirection(a: Vector3, b: Vector3, fallback: Vector3): Vector3
	local offset = flat(b - a)
	return if offset.Magnitude > 0.05 then offset.Unit else fallback
end

local function teleport(model: Model, root: BasePart, destination: Vector3, faceToward: Vector3)
	local position = Vector3.new(destination.X, root.Position.Y, destination.Z)
	local look = planarDirection(position, faceToward, flat(root.CFrame.LookVector))
	local cframe = CFrame.lookAt(position, position + look)
	if MovementValidationService.IsTracked(model) then
		MovementValidationService.Teleport(model, cframe)
	else
		model:PivotTo(cframe)
	end
end

local function react(model: Model, attacker: Model, definition, reaction, info: HitInfo)
	local self = CombatService.Get(model)
	local enemy = CombatService.Get(attacker)
	if not self or not enemy then
		return
	end
	local toAttacker = planarDirection(self.Root.Position, enemy.Root.Position, flat(self.Root.CFrame.LookVector))

	if reaction.Riposte then
		-- Oren: dash to an attacker in range and cut them (OrenService)
		local OrenService = require(script.Parent.Champions.OrenService) :: any
		OrenService.Riposte(model, attacker, definition, reaction.Riposte)
		return
	end
	if reaction.Reflect and info.Reflect then
		info.Reflect(model, toAttacker)
	end
	if reaction.Damage and reaction.Damage > 0 then
		CombatService.ApplyDamage({
			Target = attacker,
			Source = model,
			Amount = reaction.Damage,
			AbilityId = definition.Id,
			DamageType = definition.DamageType,
		})
	end
	for _, effect in reaction.AttackerStatuses or {} do
		CombatService.ApplyStatus(model, attacker, effect.Status, effect.Duration)
	end
	if reaction.Knockback and CombatService.IsAlive(attacker) and not CharacterStateService.Has(attacker, Status.Invulnerable) then
		ForcedMovementService.Push(attacker, toAttacker, reaction.Knockback.Distance, reaction.Knockback.Duration, nil, model)
	end
	if reaction.SelfShield then
		CombatService.AddShield(model, reaction.SelfShield.Amount, reaction.SelfShield.Duration)
	end
	if reaction.SelfInvulnerable then
		CombatService.ApplyStatus(nil, model, Status.Invulnerable, reaction.SelfInvulnerable)
	end
	for _, slot in reaction.ResetSlots or {} do
		CooldownService.Reset(model, slot, self.Player)
	end

	local move = reaction.Teleport
	if move then
		local radius = Config.Combat.CharacterRadius
		if move.Mode == "Away" then
			local destination = ArenaQuery.ResolveSweep(self.Root.Position, -toAttacker, move.Distance, radius)
			teleport(model, self.Root, destination, enemy.Root.Position)
		elseif move.Mode == "Behind" then
			local destination = ArenaQuery.ResolveSweep(enemy.Root.Position, toAttacker, move.Distance, radius)
			teleport(model, self.Root, destination, enemy.Root.Position)
		elseif move.Mode == "Front" then
			-- Lunge: to Distance studs in front of the attacker, if they are within MaxRange.
			local gap = flat(enemy.Root.Position - self.Root.Position).Magnitude
			if gap - move.Distance > 0.5 and gap <= (move.MaxRange or math.huge) then
				local from = self.Root.Position
				local destination = ArenaQuery.ResolveSweep(from, toAttacker, gap - move.Distance, radius)
				teleport(model, self.Root, destination, enemy.Root.Position)
				CombatEvent:FireAllClients("CounterLunge", { Caster = model, AbilityId = definition.Id, From = from, To = destination })
			end
		else
			error(`Counter {definition.Id} has unknown Teleport.Mode {move.Mode}`)
		end
	end

	-- Last, so the reaction's own damage does not reveal the counter user.
	if reaction.SelfInvisible then
		CharacterStateService.Apply(model, Status.Invisible, reaction.SelfInvisible)
		CombatEvent:FireAllClients("Vanished", { Target = model, AbilityId = definition.Id, Duration = reaction.SelfInvisible })
	end
end

-- Enters the counter stance described by definition.Counter.
function CounterService.Begin(model: Model, definition)
	local counter = definition.Counter
	local stance: Stance = { Definition = definition, Triggered = false }
	stances[model] = stance
	CharacterStateService.BeginCounter(model, counter.Duration, counter.MoveSpeedMultiplier or 1)
	-- Lets status labels call a held shield "SHIELD UP" rather than "COUNTERING".
	model:SetAttribute("CounterHold", if counter.Hold then true else nil)
	CombatEvent:FireAllClients("CounterStarted", {
		Caster = model,
		AbilityId = definition.Id,
		Duration = counter.Duration,
		Hold = counter.Hold == true,
	})
	local connection
	connection = model.Destroying:Connect(function()
		stances[model] = nil
		connection:Disconnect()
	end)
end

-- Ends a stance early at the caster's request (Cancel Cast key). A stance that already triggered is
-- finishing on its own and is left alone. Returns whether a stance was ended. The cooldown is not
-- refunded: the counter was used.
function CounterService.Cancel(model: Model): boolean
	local stance = stances[model]
	if not stance or stance.Triggered then
		return false
	end
	stances[model] = nil
	CharacterStateService.Remove(model, Status.Countering)
	CombatEvent:FireAllClients("CounterEnded", { Caster = model, AbilityId = stance.Definition.Id })
	return true
end

-- Called before a melee or projectile hit from attacker lands on target. Returns true if the hit was
-- countered, in which case the caller must apply none of its effects.
function CounterService.TryCounter(target: Model, attacker: Model, delivery: string, info: HitInfo): boolean
	local stance = stances[target]
	if not stance or attacker == target or not CharacterStateService.Has(target, Status.Countering) then
		return false
	end
	local definition = stance.Definition
	local counter = definition.Counter
	if counter.FrontArc then
		-- Only hits arriving from in front of the shield are blocked.
		local self = CombatService.Get(target)
		local enemy = CombatService.Get(attacker)
		if self and enemy then
			local toAttacker = planarDirection(self.Root.Position, enemy.Root.Position, flat(self.Root.CFrame.LookVector))
			local facing = flat(self.Root.CFrame.LookVector)
			facing = if facing.Magnitude > 0.01 then facing.Unit else toAttacker
			if facing:Dot(toAttacker) < math.cos(math.rad(counter.FrontArc / 2)) then
				return false
			end
		end
	end
	if counter.Hold then
		-- A held shield blocks every hit for its whole duration, reacting to each one.
		CombatEvent:FireAllClients("Countered", {
			Target = target,
			Attacker = attacker,
			Delivery = delivery,
			AbilityId = definition.Id,
			First = false,
			Hold = true,
		})
		local reaction = if delivery == CombatTypes.Delivery.Projectile then counter.OnProjectile else counter.OnMelee
		task.defer(function()
			if reaction and CombatService.IsAlive(target) then
				react(target, attacker, definition, reaction, info)
			end
		end)
		return true
	end
	CombatEvent:FireAllClients("Countered", {
		Target = target,
		Attacker = attacker,
		Delivery = delivery,
		AbilityId = definition.Id,
		First = not stance.Triggered,
	})
	if stance.Triggered then
		return true
	end
	stance.Triggered = true
	-- Empower = { Damage, Duration }: the counterer's next damaging hit on an enemy within Duration deals
	-- Damage more (AbilityHandlers' hit uses it up); the reaction's own strike does not count.
	local empower = counter.Empower
	if type(empower) == "table" then
		target:SetAttribute("EmpowerBonus", empower.Damage)
		CharacterStateService.Apply(target, Status.Empowered, empower.Duration)
		CombatEvent:FireAllClients("Empowered", {
			Target = target,
			AbilityId = definition.Id,
			Duration = empower.Duration,
			Damage = empower.Damage,
		})
	end
	-- Berserk = { Haste, Duration, DamageReduction }: a speed burst that fades back to normal over Duration,
	-- and damage taken is cut by DamageReduction while it lasts (CombatService.ApplyDamage).
	local berserk = counter.Berserk
	if type(berserk) == "table" then
		target:SetAttribute("BerserkReduction", berserk.DamageReduction)
		CharacterStateService.BeginHaste(target, berserk.Duration, berserk.Haste, true)
		CharacterStateService.Apply(target, Status.Berserk, berserk.Duration)
		CombatEvent:FireAllClients("Berserk", { Target = target, AbilityId = definition.Id, Duration = berserk.Duration })
	end

	local reaction = if delivery == CombatTypes.Delivery.Projectile
		then definition.Counter.OnProjectile
		else definition.Counter.OnMelee
	-- Deferred: the attacker's handler is mid-resolution (e.g. iterating combatants).
	task.defer(function()
		if reaction and CombatService.IsAlive(target) then
			react(target, attacker, definition, reaction, info)
		end
	end)
	task.delay(definition.Counter.TriggerGrace or 0, function()
		if stances[target] == stance then
			stances[target] = nil
			CharacterStateService.Remove(target, Status.Countering)
		end
	end)
	return true
end

return CounterService
