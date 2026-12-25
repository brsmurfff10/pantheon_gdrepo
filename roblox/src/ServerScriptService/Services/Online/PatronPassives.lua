-- Pantheon Online patron passives (ONLINE.md "Patrons"; names, text and numbers in Shared/Online/Patrons PASSIVES /
-- Patrons.Tuning). The 12 patron gods without a champion Passive each grant a small unique mechanic. Server only.
--
-- A hero body gets one through PatronService.Attach -> PatronPassives.Attach(player, model, patron) (and loses it on
-- PatronService.Detach, a patron change, or the body being destroyed). Only Online hero bodies are ever attached
-- (PatronGate), so arena / VS AI / practice / Trials are untouched. Each handler (HANDLERS[championId]) may define:
--   Init(state)                                    new state fields
--   Reset(state)                                   drop stacks (death, detach)
--   Outgoing(state, target, amount, abilityId?)    -> amount   (CombatService.DamageFilters, the hero hits an enemy)
--   Incoming(state, source?, amount)               -> amount   (DamageFilters, the hero is hit)
--   Crit(state, target, abilityId?)                -> (force?, bonusCritDamage?)   (GearStatService.CritFilters)
--   Hit(state, target, amount, abilityId?)         after a non-periodic hit on an enemy (DamagedListeners)
--   Hurt(state, source?, amount)                   after the hero took a non-periodic hit (DamagedListeners)
--   Kill(state, victim)                            the hero (or its summon) killed an enemy (DiedListeners)
--   Cast(state, slot, context)                     an ability cast (AbilityService.CastListeners, not "Forced")
--   HealFilter(state, target, amount) -> amount    the hero's own ability heals (kind nil, not nested; HealFilters)
--   Healed(state, target, amount, healed)          after them (HealListeners; healed may be 0: all overheal)
--   Tick(state, now)                               every SWEEP s (stack expiry)
-- Damage the passives deal carries AbilityId "Patron_<Name>" (a proc: no crits, no favoured bonus, no talents, never
-- procs a passive again) and is divided by the hero's level power first (GearStatService scales it back).
-- Heals they make pass kind "Patron" (no passive reacts to them).
--
-- Stack counters (Plutus' Hoard, Korrin's Warpath, Vex's Hunger, Mammon's Greed %) are shown through the character
-- attributes PatronStacks / PatronStacksMax / PatronStacksLabel (ClassResourceUi draws a chip by the resource bar).
-- Every proc fires CombatEvent "PatronProc" { Kind, Caster?, Target?, Position?, Targets?, Stacks? } (PatronFx).
--
-- API: PatronPassives.Attach(player, model, championId?), PatronPassives.Detach(model), PatronPassives.Describe(model)
--      -> string (debug), PatronPassives.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Patrons = require(ReplicatedStorage.Shared.Online.Patrons)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CooldownService = require(Services.CooldownService)
local CharacterStateService = require(Services.CharacterStateService)
local OnlineNet = require(script.Parent.OnlineNet)

local getGear = OnlineNet.Lazy("Online/GearStatService")
local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getAbilities = OnlineNet.Lazy("AbilityService")

local PatronPassives = {}

local SWEEP = 0.25
local PROC_PREFIXES = { "Boon_", "Rune_", "Class_", "Patron_" }

type State = {
	Player: Player,
	Model: Model,
	Champion: string,
	Tuning: { [string]: number },
	Handler: any,
	Destroying: RBXScriptConnection?,
	Throttle: { [string]: number },
	[string]: any,
}

local states: { [Model]: State } = {}
local combatEvent: RemoteEvent? = nil
local started = false

-- Helpers ------------------------------------------------------------------------------------------------------

local function now(): number
	return workspace:GetServerTimeNow()
end

local function isProc(abilityId: string?): boolean
	if abilityId == nil then
		return false
	end
	for _, prefix in PROC_PREFIXES do
		if string.sub(abilityId, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

local function fire(data: { [string]: any })
	if not combatEvent then
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local remote = remotes and remotes:FindFirstChild("CombatEvent")
		combatEvent = if remote and remote:IsA("RemoteEvent") then remote else nil
	end
	if combatEvent then
		combatEvent:FireAllClients("PatronProc", data)
	end
end

-- Fires at most once per `gap` seconds per state and key.
local function throttled(state: State, key: string, gap: number): boolean
	local t = os.clock()
	if t < (state.Throttle[key] or 0) then
		return false
	end
	state.Throttle[key] = t + gap
	return true
end

local function rootOf(model: Model?): BasePart?
	local combatant = model and CombatService.Get(model)
	local root = combatant and combatant.Root
	return if root and root.Parent then root else nil
end

local function positionOf(model: Model?): Vector3?
	local root = rootOf(model)
	return if root then root.Position else nil
end

local function fraction(model: Model): number
	local max = tonumber(model:GetAttribute("MaxHealth")) or 0
	if max <= 0 then
		return 1
	end
	return (tonumber(model:GetAttribute("Health")) or max) / max
end

-- Enemies by team (also for the dead: kill credit), or a duel pair.
local function isEnemy(a: Model, b: Model): boolean
	if a == b then
		return false
	end
	local ca, cb = CombatService.Get(a), CombatService.Get(b)
	if not ca or not cb then
		return false
	end
	return ca.TeamId ~= cb.TeamId or CombatService.IsHostileOverride(a, b)
end

local function fighter(model: Model): boolean
	return model:GetAttribute("Decoy") == nil and model:GetAttribute("Summon") ~= true and model:GetAttribute("Objective") ~= true
end

-- The attached hero a hit / kill is credited to: the source itself or the hero owning a summon.
local function ownerState(source: Model?): State?
	if source == nil then
		return nil
	end
	local state = states[source]
	if state then
		return state
	end
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return states[owner.Value :: Model]
	end
	return nil
end

local function alive(state: State): boolean
	return state.Model.Parent ~= nil and CombatService.IsAlive(state.Model)
end

local function setStacks(state: State, stacks: number, max: number?, label: string?)
	local model = state.Model
	if not model.Parent then
		return
	end
	if stacks > 0 then
		if model:GetAttribute("PatronStacks") ~= stacks then
			model:SetAttribute("PatronStacks", stacks)
		end
		model:SetAttribute("PatronStacksMax", max)
		model:SetAttribute("PatronStacksLabel", label)
	elseif model:GetAttribute("PatronStacks") ~= nil then
		model:SetAttribute("PatronStacks", nil)
		model:SetAttribute("PatronStacksMax", nil)
		model:SetAttribute("PatronStacksLabel", nil)
	end
end

local function power(state: State): number
	local gear = getGear()
	if gear and type(gear.Get) == "function" then
		local ok, info = pcall(gear.Get, state.Player)
		if ok and type(info) == "table" and type(info.Power) == "number" and info.Power > 0 then
			return info.Power
		end
	end
	return 1
end

-- Living enemies of the hero within `radius` of `at` (flat), nearest first, at most `limit`, without `except`.
local function enemiesNear(state: State, at: Vector3, radius: number, limit: number?, except: Model?): { Model }
	local found: { { Model: Model, Distance: number } } = {}
	for model, combatant in CombatService.GetCombatants() do
		if model ~= except and combatant.Alive and combatant.Root and fighter(model)
			and CombatService.CanAffect(state.Model, model, "Enemies")
		then
			local offset = combatant.Root.Position - at
			local distance = Vector3.new(offset.X, 0, offset.Z).Magnitude
			if distance <= radius + CombatService.HitboxBonus(model) then
				table.insert(found, { Model = model, Distance = distance })
			end
		end
	end
	table.sort(found, function(a, b)
		return a.Distance < b.Distance
	end)
	local out = {}
	for i, entry in found do
		if limit and i > limit then
			break
		end
		table.insert(out, entry.Model)
	end
	return out
end

-- Proc damage, deferred (never inside the hit that caused it), unscaled by the level power GearStatService re-applies.
local function procDamage(state: State, targets: { Model }, amount: number, abilityId: string, after: ((Model) -> ())?)
	if amount <= 0 or #targets == 0 then
		return
	end
	local scaled = amount / power(state)
	task.defer(function()
		if not alive(state) then
			return
		end
		for _, target in targets do
			if CombatService.IsAlive(target) then
				CombatService.ApplyDamage({
					Target = target,
					Amount = scaled,
					Source = state.Model,
					AbilityId = abilityId,
					DamageType = CombatTypes.DamageType.Magic,
				})
				if after and CombatService.IsAlive(target) then
					after(target)
				end
			end
		end
	end)
end

-- Handlers -----------------------------------------------------------------------------------------------------

local HANDLERS: { [string]: any } = {}

-- Plutus, Golden Hoard: kills stack damage reduction; a big hit cashes the hoard in as a shield.
HANDLERS.Plutus = {
	Init = function(state: State)
		state.Stacks = 0
		state.LastKill = 0
	end,
	Reset = function(state: State)
		state.Stacks = 0
		setStacks(state, 0)
	end,
	Kill = function(state: State, _victim: Model)
		local t = state.Tuning
		state.LastKill = now()
		if state.Stacks < t.MaxStacks then
			state.Stacks += 1
			fire({ Kind = "Hoard", Caster = state.Model, Stacks = state.Stacks })
		end
		setStacks(state, state.Stacks, t.MaxStacks, "HOARD")
	end,
	Incoming = function(state: State, _source: Model?, amount: number): number
		if state.Stacks <= 0 then
			return amount
		end
		return amount * math.max(1 - state.Tuning.Reduction * state.Stacks, 0)
	end,
	Hurt = function(state: State, _source: Model?, amount: number)
		local t = state.Tuning
		local stacks = state.Stacks
		if stacks <= 0 then
			return
		end
		local max = tonumber(state.Model:GetAttribute("MaxHealth")) or 0
		if max <= 0 or amount <= max * t.BigHit then
			return
		end
		state.Stacks = 0
		setStacks(state, 0)
		if CombatService.IsAlive(state.Model) then
			CombatService.AddShield(state.Model, max * t.ShieldPer * stacks, t.ShieldTime, state.Model)
			fire({ Kind = "HoardShield", Caster = state.Model, Stacks = stacks })
		end
	end,
	Tick = function(state: State, t: number)
		if state.Stacks > 0 and t - state.LastKill > state.Tuning.Keep then
			state.Stacks = 0
			setStacks(state, 0)
		end
	end,
}

-- Bront, Anvil Heart: every Nth Primary hit, thunder on the target (splash + slow).
HANDLERS.Bront = {
	Init = function(state: State)
		state.Count = 0
	end,
	Reset = function(state: State)
		state.Count = 0
	end,
	Hit = function(state: State, target: Model, amount: number, abilityId: string?)
		if abilityId == nil or Loadout.AbilityId(state.Model, "Primary") ~= abilityId then
			return
		end
		local t = state.Tuning
		state.Count += 1
		if state.Count < t.Every then
			return
		end
		state.Count = 0
		local at = positionOf(target)
		if not at then
			return
		end
		local targets = enemiesNear(state, at, t.Radius)
		local slowFor = t.SlowTime
		local owner = state.Model
		procDamage(state, targets, amount * t.Fraction, "Patron_AnvilHeart", function(model: Model)
			if CombatService.ApplyStatus(owner, model, CombatTypes.Status.Slowed, slowFor) then
				CharacterStateService.BeginSlow(model, slowFor, 1 - t.Slow)
			end
		end)
		fire({ Kind = "Thunder", Caster = owner, Target = target, Position = at })
	end,
}

-- Korrin, Warpath: kills stack a damage bonus for a few seconds.
HANDLERS.Korrin = {
	Init = function(state: State)
		state.Stacks = 0
		state.Until = 0
	end,
	Reset = function(state: State)
		state.Stacks = 0
		state.Until = 0
		setStacks(state, 0)
	end,
	Kill = function(state: State, _victim: Model)
		local t = state.Tuning
		state.Stacks = math.min(state.Stacks + 1, t.MaxStacks)
		state.Until = now() + t.Duration
		setStacks(state, state.Stacks, t.MaxStacks, "WARPATH")
		fire({ Kind = "Warpath", Caster = state.Model, Stacks = state.Stacks })
	end,
	Outgoing = function(state: State, _target: Model, amount: number, _abilityId: string?): number
		if state.Stacks <= 0 or now() >= state.Until then
			return amount
		end
		return amount * (1 + state.Tuning.DamagePer * state.Stacks)
	end,
	Tick = function(state: State, t: number)
		if state.Stacks > 0 and t >= state.Until then
			state.Stacks = 0
			setStacks(state, 0)
		end
	end,
}

-- Oren, Steady Brush: the opening hit on each healthy enemy is a sure crit.
HANDLERS.Oren = {
	Init = function(state: State)
		state.Marked = setmetatable({}, { __mode = "k" })
	end,
	Crit = function(state: State, target: Model, _abilityId: string?): (boolean?, number?)
		if state.Marked[target] or fraction(target) <= state.Tuning.Above then
			return nil, nil
		end
		state.Marked[target] = true
		fire({ Kind = "Brush", Caster = state.Model, Target = target })
		return true, state.Tuning.CritDamage
	end,
}

-- Mammon, Greed: damage from the gold carried; more gold from kills (LootService reads PatronGoldFind).
HANDLERS.Mammon = {
	Init = function(state: State)
		state.Bonus = 0
		state.Player:SetAttribute("PatronGoldFind", state.Tuning.GoldFind)
	end,
	Reset = function(_state: State) end,
	Detach = function(state: State)
		state.Player:SetAttribute("PatronGoldFind", nil)
	end,
	Outgoing = function(state: State, _target: Model, amount: number, _abilityId: string?): number
		return amount * (1 + state.Bonus)
	end,
	Kill = function(state: State, victim: Model)
		local at = positionOf(victim)
		if at and throttled(state, "Greed", 0.2) then
			fire({ Kind = "Greed", Caster = state.Model, Position = at })
		end
	end,
	Tick = function(state: State, _t: number)
		local tuning = state.Tuning
		local gold = 0
		local profiles = getProfile()
		if profiles and type(profiles.Get) == "function" then
			local ok, profile = pcall(profiles.Get, state.Player)
			if ok and type(profile) == "table" then
				gold = tonumber(profile.Gold) or 0
			end
		end
		local steps = math.floor(gold / tuning.GoldPer)
		state.Bonus = math.min(steps * tuning.DamagePer, tuning.MaxDamage)
		local percent = math.floor(state.Bonus * 100 + 0.5)
		setStacks(state, percent, math.floor(tuning.MaxDamage * 100 + 0.5), "GREED %")
	end,
}

-- Nyx, Night's Edge: backstabs hit harder; the Mobility ability readies a sure crit.
HANDLERS.Nyx = {
	Init = function(state: State)
		state.EdgeUntil = 0
	end,
	Reset = function(state: State)
		state.EdgeUntil = 0
	end,
	Outgoing = function(state: State, target: Model, amount: number, _abilityId: string?): number
		local mine, theirs = rootOf(state.Model), rootOf(target)
		if not mine or not theirs then
			return amount
		end
		local offset = mine.Position - theirs.Position
		local flat = Vector3.new(offset.X, 0, offset.Z)
		local look = theirs.CFrame.LookVector
		local facing = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.05 or facing.Magnitude < 0.05 then
			return amount
		end
		-- outside the target's front cone (half-angle Cone / 2)
		if flat.Unit:Dot(facing.Unit) >= math.cos(math.rad(state.Tuning.Cone / 2)) then
			return amount
		end
		if throttled(state, "Backstab", 0.35) then
			fire({ Kind = "Backstab", Caster = state.Model, Target = target })
		end
		return amount * (1 + state.Tuning.Behind)
	end,
	Cast = function(state: State, slot: string, _context: any)
		if slot == "Space" then
			state.EdgeUntil = now() + state.Tuning.Window
			fire({ Kind = "NightReady", Caster = state.Model })
		end
	end,
	Crit = function(state: State, target: Model, _abilityId: string?): (boolean?, number?)
		if now() >= state.EdgeUntil then
			return nil, nil
		end
		state.EdgeUntil = 0
		fire({ Kind = "NightCrit", Caster = state.Model, Target = target })
		return true, 0
	end,
}

-- Ariadne, Thread of Fate: the Nth hit on one enemy inside the window refunds cooldowns.
HANDLERS.Ariadne = {
	Init = function(state: State)
		state.Threads = setmetatable({}, { __mode = "k" })
		state.Ready = 0
	end,
	Reset = function(state: State)
		table.clear(state.Threads)
	end,
	Hit = function(state: State, target: Model, _amount: number, _abilityId: string?)
		local t = state.Tuning
		local clock = now()
		local thread = state.Threads[target]
		if not thread or clock - thread.Start > t.Window then
			state.Threads[target] = { Count = 1, Start = clock }
			return
		end
		thread.Count += 1
		if thread.Count < t.Hits then
			return
		end
		state.Threads[target] = nil
		if clock < state.Ready then
			return
		end
		state.Ready = clock + t.Cooldown
		for _, slot in Loadout.Slots do
			pcall(CooldownService.Reduce, state.Model, slot, t.Refund, state.Player)
		end
		fire({ Kind = "ThreadSnap", Caster = state.Model, Target = target })
	end,
}

-- Vex, Arcane Hunger: chained casts stack a damage bonus.
HANDLERS.Vex = {
	Init = function(state: State)
		state.Stacks = 0
		state.LastCast = -math.huge
	end,
	Reset = function(state: State)
		state.Stacks = 0
		state.LastCast = -math.huge
		setStacks(state, 0)
	end,
	Cast = function(state: State, slot: string, _context: any)
		if slot == "Primary" then
			return
		end
		local t = state.Tuning
		local clock = now()
		if clock - state.LastCast <= t.Window and state.Stacks < t.MaxStacks then
			state.Stacks += 1
			fire({ Kind = "Hunger", Caster = state.Model, Stacks = state.Stacks })
		end
		state.LastCast = clock
		setStacks(state, state.Stacks, t.MaxStacks, "HUNGER")
	end,
	Outgoing = function(state: State, _target: Model, amount: number, _abilityId: string?): number
		if state.Stacks <= 0 then
			return amount
		end
		return amount * (1 + state.Tuning.DamagePer * state.Stacks)
	end,
	Tick = function(state: State, t: number)
		if state.Stacks > 0 and t - state.LastCast > state.Tuning.Window then
			state.Stacks = 0
			setStacks(state, 0)
		end
	end,
}

-- Thessa, Static Charge: every Nth ability hit arcs to nearby enemies.
HANDLERS.Thessa = {
	Init = function(state: State)
		state.Count = 0
	end,
	Reset = function(state: State)
		state.Count = 0
	end,
	Hit = function(state: State, target: Model, amount: number, abilityId: string?)
		if abilityId == nil or Loadout.AbilityId(state.Model, "Primary") == abilityId then
			return
		end
		local t = state.Tuning
		state.Count += 1
		if state.Count < t.Every then
			return
		end
		state.Count = 0
		local at = positionOf(target)
		if not at then
			return
		end
		local targets = enemiesNear(state, at, t.Radius, t.Targets, target)
		procDamage(state, targets, amount * t.Fraction, "Patron_StaticCharge")
		fire({ Kind = "Static", Caster = state.Model, Target = target, Position = at, Targets = targets })
	end,
}

-- Liora, Radiance: overhealing becomes a short shield (capped per target).
HANDLERS.Liora = {
	Init = function(state: State)
		state.Shields = setmetatable({}, { __mode = "k" })
	end,
	Healed = function(state: State, target: Model, amount: number, healed: number)
		local overheal = amount - healed
		if overheal < 1 or not CombatService.IsAlive(target) then
			return
		end
		local t = state.Tuning
		local max = tonumber(target:GetAttribute("MaxHealth")) or 0
		local clock = now()
		local list = state.Shields[target]
		local current = 0
		local kept = {}
		if list then
			for _, entry in list do
				if entry.Ends > clock and entry.Layer.Amount > 0.001 then
					current += entry.Layer.Amount
					table.insert(kept, entry)
				end
			end
		end
		local add = math.min(overheal, max * t.Cap - current)
		if add < 1 then
			state.Shields[target] = kept
			return
		end
		local layer = CombatService.AddShield(target, add, t.Duration, state.Model)
		if layer then
			table.insert(kept, { Layer = layer, Ends = clock + t.Duration })
			if throttled(state, "Radiance", 0.5) then
				fire({ Kind = "Radiance", Caster = state.Model, Target = target })
			end
		end
		state.Shields[target] = kept
	end,
}

-- Maren, Tidewell: stronger heals on the badly hurt, which also wash slows away.
HANDLERS.Maren = {
	HealFilter = function(state: State, target: Model, amount: number): number
		local t = state.Tuning
		if fraction(target) >= t.Below then
			return amount
		end
		CharacterStateService.Remove(target, CombatTypes.Status.Slowed)
		CharacterStateService.Remove(target, CombatTypes.Status.Snared)
		if throttled(state, "Tidewell", 0.5) then
			fire({ Kind = "Tidewell", Caster = state.Model, Target = target })
		end
		return amount * (1 + t.Bonus)
	end,
}

-- Ostra, Dawnlight: every few seconds a heal blooms onto everyone around its target.
HANDLERS.Ostra = {
	Init = function(state: State)
		state.Ready = 0
	end,
	Healed = function(state: State, target: Model, amount: number, healed: number)
		local clock = now()
		if healed <= 0 or clock < state.Ready then
			return
		end
		local t = state.Tuning
		local at = positionOf(target)
		if not at then
			return
		end
		state.Ready = clock + t.Cooldown
		local owner = state.Model
		local bloom = amount * t.Fraction
		local blessed = {}
		for model, combatant in CombatService.GetCombatants() do
			if model ~= target and combatant.Alive and combatant.Root and fighter(model)
				and CombatService.CanAffect(owner, model, "Allies")
			then
				local offset = combatant.Root.Position - at
				if Vector3.new(offset.X, 0, offset.Z).Magnitude <= t.Radius then
					table.insert(blessed, model)
				end
			end
		end
		task.defer(function()
			for _, model in blessed do
				CombatService.Heal(owner, model, bloom, "Patron")
			end
		end)
		fire({ Kind = "Dawnlight", Caster = owner, Target = target, Position = at, Targets = blessed })
	end,
}

-- Attach / Detach ------------------------------------------------------------------------------------------------

local function call(state: State, name: string, ...): (boolean, any, any)
	local fn = state.Handler[name]
	if type(fn) ~= "function" then
		return false, nil, nil
	end
	local ok, a, b = pcall(fn, state, ...)
	if not ok then
		warn(`[PatronPassives] {state.Champion}.{name} failed: {a}`)
		return false, nil, nil
	end
	return true, a, b
end

function PatronPassives.Detach(model: Model)
	local state = states[model]
	if not state then
		return
	end
	states[model] = nil
	if state.Destroying then
		state.Destroying:Disconnect()
	end
	call(state, "Reset")
	call(state, "Detach")
	if model.Parent then
		model:SetAttribute("PatronStacks", nil)
		model:SetAttribute("PatronStacksMax", nil)
		model:SetAttribute("PatronStacksLabel", nil)
	end
end

function PatronPassives.Attach(player: Player, model: Model, championId: string?, tuningOverride: any?)
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return
	end
	-- tuningOverride: a 4-piece patron set's empowered numbers (Patrons.EmpoweredTuning); re-attach when it changes
	local existing = states[model]
	if existing and existing.Champion == championId and existing.Player == player
		and existing.Empowered == (tuningOverride ~= nil) then
		return
	end
	PatronPassives.Detach(model)
	local handler = championId and HANDLERS[championId]
	local tuning = championId and (tuningOverride or Patrons.Tuning(championId))
	if not handler or not tuning then
		return
	end
	local state: State = {
		Player = player,
		Model = model,
		Champion = championId :: string,
		Tuning = tuning,
		Empowered = tuningOverride ~= nil, -- EmpoweredTuning returns a fresh table each call: compare the flag
		Handler = handler,
		Destroying = nil,
		Throttle = {},
	}
	states[model] = state
	state.Destroying = model.Destroying:Connect(function()
		PatronPassives.Detach(model)
	end)
	call(state, "Init")
end

function PatronPassives.Describe(model: Model?): string
	local state = model and states[model]
	if not state then
		return "no patron passive on this body"
	end
	local parts = { `{state.Champion} ({Patrons.Gift(state.Champion).Name})` }
	for _, key in { "Stacks", "Count", "Bonus", "EdgeUntil", "Ready", "Until" } do
		local value = state[key]
		if type(value) == "number" then
			table.insert(parts, `{key}={math.floor(value * 100 + 0.5) / 100}`)
		end
	end
	table.insert(parts, `now={math.floor(now() * 100 + 0.5) / 100}`)
	return table.concat(parts, " ")
end

-- Combat hooks -----------------------------------------------------------------------------------------------------

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or next(states) == nil then
		return amount
	end
	local defender = states[target]
	if defender and source ~= target and defender.Handler.Incoming then
		local ok, result = call(defender, "Incoming", source, amount)
		if ok and type(result) == "number" then
			amount = result
		end
	end
	local attacker = ownerState(source)
	if attacker and attacker.Handler.Outgoing and not isProc(abilityId) and isEnemy(attacker.Model, target) and fighter(target) then
		local ok, result = call(attacker, "Outgoing", target, amount, abilityId)
		if ok and type(result) == "number" then
			amount = result
		end
	end
	return amount
end

local function critFilter(owner: Model, target: Model, abilityId: string?): (boolean?, number?)
	local state = states[owner]
	if not state or not state.Handler.Crit or not fighter(target) then
		return nil, nil
	end
	local ok, force, bonus = call(state, "Crit", target, abilityId)
	if ok then
		return force, bonus
	end
	return nil, nil
end

local function onDamaged(target: Model, amount: number, source: Model?, abilityId: string?, periodic: boolean?)
	if amount <= 0 or periodic == true or next(states) == nil then
		return
	end
	local defender = states[target]
	if defender and source ~= target and defender.Handler.Hurt then
		call(defender, "Hurt", source, amount)
	end
	local attacker = ownerState(source)
	if attacker and attacker.Handler.Hit and abilityId ~= nil and not isProc(abilityId)
		and isEnemy(attacker.Model, target) and fighter(target) and alive(attacker)
	then
		call(attacker, "Hit", target, amount, abilityId)
	end
end

local function onDied(victim: Model, killer: Model?)
	local own = states[victim]
	if own then
		call(own, "Reset")
	end
	local attacker = ownerState(killer)
	if attacker and attacker.Handler.Kill and isEnemy(attacker.Model, victim) and fighter(victim) and alive(attacker) then
		call(attacker, "Kill", victim)
	end
end

local function onCast(context: any)
	local model = context and context.Caster
	local state = model and states[model]
	if not state or not state.Handler.Cast or context.Slot == "Forced" then
		return
	end
	call(state, "Cast", context.Slot, context)
end

local function healFilter(source: Model?, target: Model, amount: number, kind: string?, nested: boolean): number
	if kind ~= nil or nested or source == nil then
		return amount
	end
	local state = states[source]
	if not state or not state.Handler.HealFilter or not alive(state) then
		return amount
	end
	local ok, result = call(state, "HealFilter", target, amount)
	return if ok and type(result) == "number" then result else amount
end

local function onHealed(source: Model?, target: Model, amount: number, healed: number, kind: string?, nested: boolean)
	if kind ~= nil or nested or source == nil then
		return
	end
	local state = states[source]
	if not state or not state.Handler.Healed or not alive(state) then
		return
	end
	call(state, "Healed", target, amount, healed)
end

local function sweep()
	local t = now()
	for model, state in states do
		if state.Player.Parent ~= Players then
			PatronPassives.Detach(model)
		elseif state.Handler.Tick then
			call(state, "Tick", t)
		end
	end
end

-- Start ---------------------------------------------------------------------------------------------------------------

function PatronPassives.Start()
	if started then
		return
	end
	started = true
	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DiedListeners, onDied)
	local healFilters = (CombatService :: any).HealFilters
	local healListeners = (CombatService :: any).HealListeners
	if type(healFilters) == "table" and type(healListeners) == "table" then
		table.insert(healFilters, healFilter)
		table.insert(healListeners, onHealed)
	else
		warn("[PatronPassives] CombatService heal hooks unavailable: Radiance / Tidewell / Dawnlight are off.")
	end
	local gear = getGear()
	if gear and type(gear.CritFilters) == "table" then
		table.insert(gear.CritFilters, critFilter)
	else
		warn("[PatronPassives] GearStatService.CritFilters unavailable: Steady Brush / Night's Edge crits are off.")
	end
	local abilities = getAbilities()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, onCast)
	else
		warn("[PatronPassives] AbilityService.CastListeners unavailable: Night's Edge / Arcane Hunger casts are off.")
	end
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated >= SWEEP then
			accumulated = 0
			if next(states) ~= nil then
				sweep()
			end
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		for model, state in states do
			if state.Player == player then
				PatronPassives.Detach(model)
			end
		end
	end)
end

return PatronPassives
