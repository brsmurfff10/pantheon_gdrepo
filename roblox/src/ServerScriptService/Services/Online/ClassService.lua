-- Pantheon Online class resources (ONLINE.md "Classes"; Shared/Online/Classes): Resolve, Fury, Combo, Overload and
-- Grace, server-authoritative. Only bodies LoadoutService applied a hero to (the world and Online dungeon runs) are
-- attached, so the arena, VS AI, practice, Trials and bots never see any of this.
--
-- Replicated on the body: ClassId (string), ClassResource (number, whole), ClassResourceMax (number).
-- CombatEvent fired: "ClassSpend" { Source, Class, Amount } (a resource spent: HUD flash), "ClassVent" { Source,
--   Position, Radius } (an Arcanist overload burst: ClassResourceUi draws it).
--
-- Rules (every number is in TUNING; balance later):
--   Guardian  Resolve 0-100   +1 per point of damage taken. A Skill or Ultimate (Q / E / R) cast spends it all for a
--                             shield of Resolve x 0.25 for 4s.
--   Slayer    Fury 0-100      +8 per enemy hit by your abilities (once per ability per target per 0.6s); decays
--                             10/s after 4s out of combat. A Skill or Ultimate cast spends it: that ability deals
--                             +Fury x 0.5 % damage for the next 3s.
--   Shadow    Combo 0-5       +1 per Primary hit (one per 0.12s). Secondary / Skill / Ultimate casts spend all: that
--                             ability deals +12% damage per point for the next 3s.
--   Arcanist  Overload 0-100  +15 per cast (Primary +4); decays 8/s after 2s without a cast. All ability damage is
--                             +Overload x 0.2 %. At 100 it vents: 18 damage to enemies within 8 studs, back to 0, and
--                             the caster is Silenced for 1s.
--   Oracle    Grace 0-100     +1 per 2 healing or shielding done. Full: the next healing ability cast spends it and
--                             for 3s every heal you do is +50%, and each healed ally is cleansed (once).
--
-- API:
--   ClassService.Attach(model, classId)   LoadoutService.Apply (keeps the value when the class is unchanged)
--   ClassService.Detach(model)            LoadoutService.Clear
--   ClassService.Get(model) -> (classId?, value, max)
--   ClassService.ModProviders             { (model, key) -> multiplier? } talent hooks: Gain / Decay / Spend / Vent /
--                                         Silence (x the vent's self-silence; 0 = none)
--   ClassService.SpendListeners           { (model, classId, spent, slot, abilityId?) -> () } after a resource is spent
--                                         (slot "Vent" for the Arcanist's overflow vent); legendary powers
--                                         (Online/LegendaryPowers)
--   ClassService.Add(model, amount)       adds (or removes) resource, clamped; returns the new value
--   ClassService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local Codex = require(ReplicatedStorage.Shared.Online.Codex)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local OnlineNet = require(script.Parent.OnlineNet)

local ClassService = {}

local TUNING = {
	Guardian = { PerDamage = 1, ShieldPer = 0.25, ShieldTime = 4 },
	Slayer = { PerHit = 8, HitWindow = 0.6, DecayAfter = 4, Decay = 10, DamagePer = 0.005, Window = 3 },
	Shadow = { PerHit = 1, HitWindow = 0.12, DamagePer = 0.12, Window = 3 },
	Arcanist = { PerCast = 15, PerPrimary = 4, DecayAfter = 2, Decay = 8, DamagePer = 0.002, VentDamage = 18, VentRadius = 8, Silence = 1 },
	Oracle = { PerHeal = 0.5, HealBonus = 0.5, Window = 3 },
}
local SKILL_SLOTS = { Q = true, E = true, R = true }
local SPENDER_SLOTS = { Secondary = true, Q = true, E = true, R = true }
local PROC_PREFIX = "Class_" -- damage this service deals carries AbilityId "Class_<x>" and feeds nothing
local TICK = 0.2

-- Talent hooks (TalentService): providers (model, key) -> multiplier? for "Gain" (resource built), "Decay" (decay speed),
-- "Spend" (what spending gives: the Resolve shield, the Fury / Combo / Overload damage bonus, the Grace heal bonus) and
-- "Vent" (the Overload burst's damage). Every provider's answer is multiplied in; none = 1.
ClassService.ModProviders = {} :: { (Model, string) -> number? }
-- Spend hooks (header): called deferred (after the cast that spent), pcall'd.
ClassService.SpendListeners = {} :: { (Model, string, number, string, string?) -> () }

type State = {
	Class: string,
	Value: number,
	Max: number,
	Shown: number, -- the value last written to the attribute
	LastCombat: number,
	LastCast: number,
	Pending: { AbilityId: string, Mult: number, Until: number }?,
	GraceUntil: number,
	Cleansed: { [Model]: boolean },
	Hits: { [string]: number },
	TargetHits: { [Model]: { [string]: number } },
}

local states: { [Model]: State } = setmetatable({}, { __mode = "k" }) :: any
local soloCache: { [Model]: { At: number, Solo: boolean } } = {} -- ClassService isSolo (balance pass)
local healGuard = false
local started = false
local combatEvent: RemoteEvent? = nil

local function now(): number
	return os.clock()
end

local function fire(kind: string, data: any)
	if not combatEvent then
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local remote = remotes and remotes:FindFirstChild("CombatEvent")
		combatEvent = if remote and remote:IsA("RemoteEvent") then remote else nil
	end
	if combatEvent then
		combatEvent:FireAllClients(kind, data)
	end
end

local function rootOf(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function publish(model: Model, state: State)
	local shown = math.floor(state.Value + 0.0001)
	if shown ~= state.Shown then
		state.Shown = shown
		model:SetAttribute("ClassResource", shown)
	end
end

local function set(model: Model, state: State, value: number)
	state.Value = math.clamp(value, 0, state.Max)
	publish(model, state)
end

local function modOf(model: Model, key: string): number
	local mult = 1
	for _, provider in ClassService.ModProviders do
		local ok, value = pcall(provider, model, key)
		if ok and type(value) == "number" and value == value then
			mult *= math.max(value, 0)
		end
	end
	return mult
end

local function notifySpend(model: Model, class: string, spent: number, slot: string, abilityId: string?)
	if #ClassService.SpendListeners == 0 or spent <= 0 then
		return
	end
	task.defer(function()
		for _, listener in ClassService.SpendListeners do
			local ok, err = pcall(listener, model, class, spent, slot, abilityId)
			if not ok then
				warn(`[ClassService] spend listener failed: {err}`)
			end
		end
	end)
end

local function isProc(abilityId: string?): boolean
	return abilityId ~= nil and string.sub(abilityId, 1, #PROC_PREFIX) == PROC_PREFIX
end

-- Once per `window` seconds per key.
local function fresh(state: State, key: string, window: number): boolean
	local t = now()
	if t < (state.Hits[key] or 0) then
		return false
	end
	state.Hits[key] = t + window
	return true
end

-- API ----------------------------------------------------------------------------------------------------------------

function ClassService.Attach(model: Model, classId: string)
	local def = Classes.Get(classId)
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not def then
		return
	end
	local state = states[model]
	if state and state.Class == classId then
		return
	end
	state = {
		Class = classId,
		Value = 0,
		Max = def.Resource.Max,
		Shown = -1,
		LastCombat = -math.huge,
		LastCast = -math.huge,
		Pending = nil,
		GraceUntil = -math.huge,
		Cleansed = {},
		Hits = {},
		TargetHits = setmetatable({}, { __mode = "k" }) :: any,
	}
	states[model] = state
	model:SetAttribute("ClassId", classId)
	model:SetAttribute("ClassResourceMax", state.Max)
	publish(model, state)
end

function ClassService.Detach(model: Model)
	if typeof(model) ~= "Instance" then
		return
	end
	soloCache[model] = nil
	if states[model] then
		states[model] = nil
		model:SetAttribute("ClassId", nil)
		model:SetAttribute("ClassResource", nil)
		model:SetAttribute("ClassResourceMax", nil)
	end
end

-- Studio debug (LoadoutService's "ClassResource" command): sets the body's resource (a full Overload vents on the
-- next cast).
function ClassService.DebugSet(model: Model, value: number): string
	local state = states[model]
	if not state then
		return "not attached (enter the world)"
	end
	set(model, state, value)
	return `{state.Class} {state.Value}/{state.Max}`
end

-- Adds `amount` (negative removes) to the body's resource, clamped to 0..max. Returns the new value (0 when the body has
-- no class).
function ClassService.Add(model: Model, amount: number): number
	local state = states[model]
	if not state or type(amount) ~= "number" or amount ~= amount then
		return 0
	end
	set(model, state, state.Value + amount)
	return state.Value
end

function ClassService.Get(model: Model): (string?, number, number)
	local state = states[model]
	if not state then
		return nil, 0, 0
	end
	return state.Class, state.Value, state.Max
end

-- Arcanist vent ------------------------------------------------------------------------------------------------------

local function vent(model: Model, state: State)
	local t = TUNING.Arcanist
	set(model, state, 0)
	local root = rootOf(model)
	if not root then
		return
	end
	local center = root.Position
	for target, combatant in CombatService.GetCombatants() do
		if target ~= model and combatant.Alive and target.Parent and target:GetAttribute("Objective") ~= true
			and CombatService.CanAffect(model, target, "Enemies")
		then
			local p = combatant.Root.Position
			if (Vector3.new(p.X - center.X, 0, p.Z - center.Z)).Magnitude <= t.VentRadius then
				CombatService.ApplyDamage({
					Target = target,
					Source = model,
					Amount = t.VentDamage * modOf(model, "Vent"),
					AbilityId = PROC_PREFIX .. "Vent",
					DamageType = "Magic",
				})
			end
		end
	end
	local silence = t.Silence * modOf(model, "Silence")
	if silence > 0 then
		CombatService.ApplyStatus(model, model, CombatTypes.Status.Silenced or "Silenced", silence)
	end
	fire("ClassVent", { Source = model, Position = center, Radius = t.VentRadius })
	notifySpend(model, "Arcanist", state.Max, "Vent", nil)
end

-- Hooks --------------------------------------------------------------------------------------------------------------

-- Classes' DamageMult / SoloDamageMult (balance pass 2026-12-18, ONLINE.md "Deeper combat"). Solo = a player in the
-- open world (not a dungeon run or raid) with no party; checked at most every SOLO_CHECK seconds per hero.
local SOLO_CHECK = 1
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getParty = OnlineNet.Lazy("Online/PartyService")
local function isSolo(model: Model): boolean
	local cached = soloCache[model]
	local t = now()
	if cached and t - cached.At < SOLO_CHECK then
		return cached.Solo
	end
	local player = Players:GetPlayerFromCharacter(model)
	local solo = false
	if player and not player:GetAttribute("InRaid") then
		local world, party = getWorld(), getParty()
		local inWorld = world ~= nil and type(world.IsInWorld) == "function" and world.IsInWorld(player)
		local members = if party and type(party.Members) == "function" then #party.Members(player) else 1
		solo = inWorld and members <= 1
	end
	soloCache[model] = { At = t, Solo = solo }
	return solo
end

local function classMult(source: Model, target: Model, classId: string): number
	local def = Classes.Get(classId)
	-- PvE only: never in duels / the Coliseum / faction war
	if not def or target:GetAttribute("MobId") == nil then
		return 1
	end
	local mult = (def :: any).DamageMult or 1
	local solo = (def :: any).SoloDamageMult
	if solo and isSolo(source) then
		mult *= solo
	end
	return mult
end

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or source == nil or source == target or isProc(abilityId) then
		return amount
	end
	local state = states[source]
	if not state then
		return amount
	end
	local mult = if abilityId ~= nil then classMult(source, target, state.Class) else 1
	if state.Class == "Arcanist" and abilityId ~= nil then
		mult *= 1 + state.Value * TUNING.Arcanist.DamagePer * modOf(source, "Spend")
	end
	local pending = state.Pending
	if pending then
		if now() > pending.Until then
			state.Pending = nil
		elseif pending.AbilityId == abilityId then
			mult *= pending.Mult
		end
	end
	return amount * mult
end

local function onDamaged(target: Model, amount: number, source: Model?, abilityId: string?)
	if amount <= 0 or next(states) == nil then
		return
	end
	-- the one hit: Guardian Resolve (and any class is "in combat")
	local hurt = states[target]
	if hurt then
		hurt.LastCombat = now()
		if hurt.Class == "Guardian" and source ~= target then
			set(target, hurt, hurt.Value + amount * TUNING.Guardian.PerDamage * modOf(target, "Gain"))
		end
	end
	-- the hitter
	if source == nil or source == target or isProc(abilityId) or abilityId == nil then
		return
	end
	local state = states[source :: Model]
	if not state or not CombatService.CanAffect(source :: Model, target, "Enemies") then
		return
	end
	state.LastCombat = now()
	if state.Class == "Slayer" then
		-- once per ability per target per HitWindow (a multi-hit ability doesn't fill the bar on one enemy)
		local perTarget = state.TargetHits[target]
		if not perTarget then
			perTarget = {}
			state.TargetHits[target] = perTarget
		end
		local t = now()
		if t >= (perTarget[abilityId :: string] or 0) then
			perTarget[abilityId :: string] = t + TUNING.Slayer.HitWindow
			set(source :: Model, state, state.Value + TUNING.Slayer.PerHit * modOf(source :: Model, "Gain"))
		end
	elseif state.Class == "Shadow" then
		if Loadout.AbilityId(source :: Model, "Primary") == abilityId and fresh(state, "Primary", TUNING.Shadow.HitWindow) then
			set(source :: Model, state, state.Value + TUNING.Shadow.PerHit * modOf(source :: Model, "Gain"))
		end
	end
end

local function onStat(source: Model, statName: string, amount: number, target: Model?)
	if amount <= 0 or (statName ~= "Healing" and statName ~= "Shielding") then
		return
	end
	local state = states[source]
	if not state or state.Class ~= "Oracle" then
		return
	end
	if healGuard then
		return
	end
	if statName == "Healing" and target ~= nil and now() <= state.GraceUntil then
		-- empowered: +50% as a second heal (guarded), and the first heal on each ally cleanses it
		healGuard = true
		pcall(CombatService.Heal, source, target, amount * TUNING.Oracle.HealBonus * modOf(source, "Spend"))
		if not state.Cleansed[target] then
			state.Cleansed[target] = true
			pcall(CombatService.Cleanse, target)
		end
		healGuard = false
		return -- empowered heals don't refill Grace
	end
	set(source, state, state.Value + amount * TUNING.Oracle.PerHeal * modOf(source, "Gain"))
end

local function onCast(context: any)
	local model = context.Caster
	local state = model and states[model]
	local slot = context.Slot
	local definition = context.Definition
	if not state or slot == "Forced" or type(slot) ~= "string" or not definition then
		return
	end
	local class = state.Class
	local t = now()
	state.LastCast = t
	if class == "Guardian" then
		if SKILL_SLOTS[slot] and state.Value >= 1 then
			local spent = state.Value
			set(model, state, 0)
			CombatService.AddShield(model, spent * TUNING.Guardian.ShieldPer * modOf(model, "Spend"), TUNING.Guardian.ShieldTime, model)
			fire("ClassSpend", { Source = model, Class = class, Amount = spent })
			notifySpend(model, class, spent, slot, definition.Id)
		end
	elseif class == "Slayer" then
		if SKILL_SLOTS[slot] and state.Value >= 1 then
			local spent = state.Value
			state.Pending = { AbilityId = definition.Id, Mult = 1 + spent * TUNING.Slayer.DamagePer * modOf(model, "Spend"), Until = t + TUNING.Slayer.Window }
			set(model, state, 0)
			fire("ClassSpend", { Source = model, Class = class, Amount = spent })
			notifySpend(model, class, spent, slot, definition.Id)
		end
	elseif class == "Shadow" then
		if SPENDER_SLOTS[slot] and state.Value >= 1 then
			local spent = state.Value
			state.Pending = { AbilityId = definition.Id, Mult = 1 + spent * TUNING.Shadow.DamagePer * modOf(model, "Spend"), Until = t + TUNING.Shadow.Window }
			set(model, state, 0)
			fire("ClassSpend", { Source = model, Class = class, Amount = spent })
			notifySpend(model, class, spent, slot, definition.Id)
		end
	elseif class == "Arcanist" then
		local gain = (if slot == "Primary" then TUNING.Arcanist.PerPrimary else TUNING.Arcanist.PerCast) * modOf(model, "Gain")
		set(model, state, state.Value + gain)
		if state.Value >= state.Max then
			task.defer(function()
				-- after the cast resolves (its own hits still get the full bonus)
				if states[model] == state and CombatService.IsAlive(model) then
					vent(model, state)
				end
			end)
		end
	elseif class == "Oracle" then
		local entry = Codex.Get(definition.Id)
		if state.Value >= state.Max and entry and entry.Heals then
			state.GraceUntil = t + TUNING.Oracle.Window
			table.clear(state.Cleansed)
			set(model, state, 0)
			fire("ClassSpend", { Source = model, Class = class, Amount = state.Max })
			notifySpend(model, class, state.Max, slot, definition.Id)
		end
	end
end

local function tick(dt: number)
	local t = now()
	for model, state in states do
		if not model.Parent then
			states[model] = nil
			continue
		end
		if state.Value <= 0 then
			continue
		end
		if state.Class == "Slayer" and t - state.LastCombat > TUNING.Slayer.DecayAfter then
			set(model, state, state.Value - TUNING.Slayer.Decay * dt * modOf(model, "Decay"))
		elseif state.Class == "Arcanist" and t - state.LastCast > TUNING.Arcanist.DecayAfter then
			set(model, state, state.Value - TUNING.Arcanist.Decay * dt * modOf(model, "Decay"))
		end
	end
end

function ClassService.Start()
	if started then
		return
	end
	started = true
	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.StatListeners, onStat)
	local getAbilities = OnlineNet.Lazy("AbilityService")
	local abilities = getAbilities()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, onCast)
	else
		warn("[ClassService] AbilityService.CastListeners unavailable; class resources won't react to casts.")
	end
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= TICK then
			local step = acc
			acc = 0
			if next(states) ~= nil then
				tick(step)
			end
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		local character = player.Character
		if character then
			states[character] = nil
		end
	end)
end

return ClassService
