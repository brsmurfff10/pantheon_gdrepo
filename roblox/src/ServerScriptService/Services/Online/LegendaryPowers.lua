-- Pantheon Online class powers (ONLINE.md "Build-defining items"): the Shared/Trials/Boons entries of Kind "Legendary"
-- (Class = a class id), granted only by Online gear (Shared/Online/Legendaries class legendaries and the class sets'
-- 4-piece bonuses in ItemSets) through BoonService's gear layer. Each one changes how its class plays through the class
-- resource or the class-only ability, so it works whatever kit abilities are slotted. Server only.
--
-- Who holds a power: BoonService.Has(model, boonId) on the hero body (false everywhere outside the Online gear layer:
-- arena, VS AI, practice and Trials never see any of this). Numbers: Boons.Value (the rarity's main number) and the
-- boon's Effect table; the text players read is the boon's Description.
--
-- Hooks (all generic, all pcall'd by their callers or here):
--   CombatService.DamageFilters     Mark of the Hunted (+damage on the marked), The Last Rite (+damage at full Grace)
--   CombatService.DamagedListeners  hit-driven powers (Furnace Heart, Lightning Lattice, Shadow Echo, The Last Rite's
--                                   Grace, the Backstab mark) and Thornplate (the hero hurt); remembers each hero's last
--                                   hit per victim (killing blows)
--   CombatService.DiedListeners     Headsman's Verdict, Death Lotus, the Backstab reset
--   CombatService.HealListeners     Censer of Mercy (overheal)
--   AbilityService.CastListeners    Unbroken Rally (Taunt)
--   ClassService.SpendListeners     Sunwall Retort, Unending Fury, Shadow Echo, Controlled Overload, Sunlit Communion
--   ClassService.ModProviders       Unending Fury (no Fury decay), Controlled Overload (vent damage, no silence)
--
-- Damage these powers deal carries AbilityId "Boon_<id>" (a proc: GearStatService gives it no crit, PatronPassives and
-- this module never react to it). Damage derived from a hit the hero already dealt (or took) is divided by the hero's
-- level power first, since GearStatService multiplies every hero hit by it again. Heals pass kind "Proc".
-- Effects: TrialEvent "BoonFx" (BoonService.Fx; Controllers/Trials/BoonFx draws Explode / ChainLightning / Strike /
-- HealSelf / Shield in the god's colours).
--
-- API: LegendaryPowers.Start(), LegendaryPowers.Describe(model) -> string (debug)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Boons = require(ReplicatedStorage.Shared.Trials.Boons)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CooldownService = require(Services.CooldownService)
local ForcedMovementService = require(Services.ForcedMovementService)
local OnlineNet = require(script.Parent.OnlineNet)

local getBoons = OnlineNet.Lazy("Trials/BoonService")
local getMobs = OnlineNet.Lazy("Trials/MobService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getClass = OnlineNet.Lazy("Online/ClassService")
local getAbilities = OnlineNet.Lazy("AbilityService")

local LegendaryPowers = {}

local PROC_PREFIXES = { "Boon_", "Rune_", "Class_", "Patron_", "Mob" }
local KILL_WINDOW = 0.6 -- a hit this recent is the killing blow
local ECHO_LOOKBACK = 0.5 -- Shadow Echo: hits this recent of the spending ability are echoed too
local ECHO_WINDOW = 1.2 -- and hits of it for this long after the spend (projectiles in flight)

type Hero = {
	Throttle: { [string]: number },
	Marks: { [Model]: number }, -- Mark of the Hunted: victim -> until
	Recent: { { AbilityId: string, Target: Model, Amount: number, At: number } },
	Echo: { AbilityId: string, Until: number, Done: { [Model]: boolean } }?,
	ThornsAt: { [Model]: number }, -- Thornplate: per-attacker throttle
}

local heroes: { [Model]: Hero } = setmetatable({}, { __mode = "k" }) :: any
-- victim -> { Source = hero, Amount, AbilityId, At }: the last ability hit a hero landed on it
local lastHits: { [Model]: { Source: Model, Amount: number, AbilityId: string, At: number } } = setmetatable({}, { __mode = "k" }) :: any
local started = false

-- Helpers ------------------------------------------------------------------------------------------------------

local function has(model: Model?, id: string): boolean
	local service = getBoons()
	if not model or not service or type(service.Has) ~= "function" then
		return false
	end
	local ok, result = pcall(service.Has, model, id)
	return ok and result == true
end

local function value(model: Model, id: string): number
	local service = getBoons()
	if not service or type(service.Value) ~= "function" then
		return 0
	end
	local ok, result = pcall(service.Value, model, id, 0)
	return if ok and type(result) == "number" then result else 0
end

local function effect(id: string): any
	local boon = Boons.Get(id)
	return if boon then boon.Effect else {}
end

local function fx(id: string, kind: string, source: Model, position: Vector3?, targets: { Model }?, extra: { [string]: any }?)
	local service = getBoons()
	if service and type(service.Fx) == "function" and position then
		pcall(service.Fx, id, kind, source, position, targets, extra)
	end
end

local function heroOf(model: Model): Hero
	local hero = heroes[model]
	if not hero then
		hero = {
			Throttle = {},
			Marks = setmetatable({}, { __mode = "k" }) :: any,
			Recent = {},
			Echo = nil,
			ThornsAt = setmetatable({}, { __mode = "k" }) :: any,
		}
		heroes[model] = hero
	end
	return hero
end

local function throttled(model: Model, key: string, gap: number): boolean
	local hero = heroOf(model)
	local t = os.clock()
	if t < (hero.Throttle[key] or 0) then
		return false
	end
	hero.Throttle[key] = t + gap
	return true
end

local function isProc(abilityId: string?): boolean
	if abilityId == nil then
		return true -- an unnamed hit (environment, debug) is never an ability hit
	end
	for _, prefix in PROC_PREFIXES do
		if string.sub(abilityId, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

local function playerOf(model: Model): Player?
	return Players:GetPlayerFromCharacter(model)
end

-- A hero body this module may act for: a player's character with a class attached (ClassService).
local function classOf(model: Model?): (string?, number, number)
	local service = getClass()
	if not model or not service or type(service.Get) ~= "function" then
		return nil, 0, 0
	end
	local ok, class, amount, max = pcall(service.Get, model)
	if not ok then
		return nil, 0, 0
	end
	return class, amount or 0, max or 0
end

local function addResource(model: Model, amount: number)
	local service = getClass()
	if service and type(service.Add) == "function" then
		pcall(service.Add, model, amount)
	end
end

local function power(model: Model): number
	local player = playerOf(model)
	local gear = getGear()
	if player and gear and type(gear.Get) == "function" then
		local ok, info = pcall(gear.Get, player)
		if ok and type(info) == "table" and type(info.Power) == "number" and info.Power > 0 then
			return info.Power
		end
	end
	return 1
end

local function positionOf(model: Model?): Vector3?
	local combatant = model and CombatService.Get(model)
	local root = combatant and combatant.Root
	return if root and root.Parent then root.Position else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function fighter(model: Model): boolean
	return model:GetAttribute("Objective") ~= true and model:GetAttribute("Decoy") == nil
end

-- Living enemies of `owner` within `radius` of `at`, nearest first, at most `limit`, without `except`.
local function enemiesNear(owner: Model, at: Vector3, radius: number, limit: number?, except: Model?): { Model }
	local found = {}
	for model, combatant in CombatService.GetCombatants() do
		if model ~= except and model ~= owner and combatant.Alive and combatant.Root and fighter(model)
			and CombatService.CanAffect(owner, model, "Enemies")
		then
			local distance = flatDistance(combatant.Root.Position, at)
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

local function alliesNear(owner: Model, at: Vector3, radius: number): { Model }
	local out = {}
	for model, combatant in CombatService.GetCombatants() do
		if combatant.Alive and combatant.Root and fighter(model)
			and (model == owner or CombatService.CanAffect(owner, model, "Allies"))
			and flatDistance(combatant.Root.Position, at) <= radius + CombatService.HitboxBonus(model)
		then
			table.insert(out, model)
		end
	end
	return out
end

-- Proc damage, deferred (never inside the hit that caused it). `amount` is final damage before GearStatService's
-- level power (callers divide hit-derived amounts by power()).
local function procDamage(owner: Model, targets: { Model }, amount: number, id: string, delay: number?)
	if amount <= 0 or #targets == 0 then
		return
	end
	local function run()
		if not CombatService.IsAlive(owner) then
			return
		end
		for _, target in targets do
			if CombatService.IsAlive(target) then
				CombatService.ApplyDamage({
					Target = target,
					Amount = amount,
					Source = owner,
					AbilityId = "Boon_" .. id,
					DamageType = CombatTypes.DamageType.Magic,
				})
			end
		end
	end
	if delay and delay > 0 then
		task.delay(delay, run)
	else
		task.defer(run)
	end
end

-- The hero a hit or kill is credited to: the source itself or the character owning a summon.
local function ownerOf(source: Model?): Model?
	if source == nil then
		return nil
	end
	if playerOf(source) then
		return source
	end
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") and playerOf(owner.Value :: Model) then
		return owner.Value :: Model
	end
	return nil
end

-- Powers -------------------------------------------------------------------------------------------------------

-- Shadow Echo: a hit of the echoing ability is struck again by its shadow (once per target per spend).
local function echoHit(model: Model, hero: Hero, target: Model, amount: number)
	local echo = hero.Echo
	if not echo or echo.Done[target] then
		return
	end
	echo.Done[target] = true
	local e = effect("ShadowEcho")
	local share = value(model, "ShadowEcho")
	procDamage(model, { target }, amount * share / power(model), "ShadowEcho", e.Delay or 0.4)
	task.delay(e.Delay or 0.4, function()
		if CombatService.IsAlive(target) then
			fx("ShadowEcho", "Strike", model, positionOf(target), { target })
		end
	end)
end

local function onHit(model: Model, target: Model, amount: number, abilityId: string)
	local hero = heroOf(model)
	local t = os.clock()
	lastHits[target] = { Source = model, Amount = amount, AbilityId = abilityId, At = t }
	-- recent hits (Shadow Echo's look-back)
	local recent = hero.Recent
	for i = #recent, 1, -1 do
		if t - recent[i].At > ECHO_LOOKBACK then
			table.remove(recent, i)
		end
	end
	if #recent < 40 then
		table.insert(recent, { AbilityId = abilityId, Target = target, Amount = amount, At = t })
	end
	local class, resource, max = classOf(model)
	if class == nil then
		return
	end

	-- Slayer, Furnace Heart: high Fury turns every ability hit into a fire burst round the target
	if class == "Slayer" and has(model, "SlayerFurnace") then
		local e = effect("SlayerFurnace")
		if resource >= (e.Threshold or 80) and throttled(model, "Furnace", 0.2) then
			local at = positionOf(target)
			if at then
				local splash = enemiesNear(model, at, e.Radius or 6, 6, target)
				procDamage(model, splash, amount * value(model, "SlayerFurnace") / power(model), "SlayerFurnace")
				fx("SlayerFurnace", "Explode", model, at, splash, { Radius = e.Radius or 6 })
			end
		end
	end

	-- Arcanist, Lightning Lattice: at high Overload, hits arc on
	if class == "Arcanist" and has(model, "ArcanistLattice") then
		local e = effect("ArcanistLattice")
		if resource >= (e.Threshold or 50) and throttled(model, "Lattice", 0.25) then
			local at = positionOf(target)
			if at then
				local arcs = enemiesNear(model, at, e.Range or 12, e.Bounces or 2, target)
				if #arcs > 0 then
					procDamage(model, arcs, amount * value(model, "ArcanistLattice") / power(model), "ArcanistLattice")
					fx("ArcanistLattice", "ChainLightning", model, at, arcs)
				end
			end
		end
	end

	-- Shadow: the Backstab mark, and the echo of a full-combo spend
	if class == "Shadow" then
		if abilityId == "Backstab" and has(model, "ShadowMark") then
			hero.Marks[target] = t + (effect("ShadowMark").Duration or 5)
			fx("ShadowMark", "Strike", model, positionOf(target), { target })
		end
		local echo = hero.Echo
		if echo and echo.AbilityId == abilityId and t <= echo.Until then
			echoHit(model, hero, target, amount)
		end
	end

	-- Oracle, The Last Rite: ability hits build Grace
	if class == "Oracle" and has(model, "OracleLastRite") and resource < max then
		local e = effect("OracleLastRite")
		addResource(model, math.min(amount * (e.PerDamage or 0.25), e.Cap or 5))
	end
end

-- Guardian, Thornplate: enemies near the hero that hit it take some back.
local function onHurt(model: Model, source: Model, amount: number)
	if not has(model, "GuardianThorns") or not CombatService.IsAlive(source) or not fighter(source) then
		return
	end
	if not CombatService.CanAffect(model, source, "Enemies") then
		return
	end
	local here, there = positionOf(model), positionOf(source)
	local e = effect("GuardianThorns")
	if not here or not there or flatDistance(here, there) > (e.Radius or 10) + CombatService.HitboxBonus(source) then
		return
	end
	local hero = heroOf(model)
	local t = os.clock()
	if t < (hero.ThornsAt[source] or 0) then
		return
	end
	hero.ThornsAt[source] = t + 0.3
	local mult = if (tonumber(model:GetAttribute("Shield")) or 0) > 0 then 2 else 1
	procDamage(model, { source }, amount * value(model, "GuardianThorns") * mult / power(model), "GuardianThorns")
	fx("GuardianThorns", "Strike", model, there, { source })
end

local function onKill(model: Model, victim: Model)
	local hit = lastHits[victim]
	lastHits[victim] = nil
	local fresh = hit ~= nil and hit.Source == model and os.clock() - hit.At <= KILL_WINDOW
	local hero = heroOf(model)
	local at = positionOf(victim)
	local class = classOf(model)

	-- Shadow, Mark of the Hunted: killing the marked resets Backstab
	local markedUntil = hero.Marks[victim]
	hero.Marks[victim] = nil
	if markedUntil and os.clock() <= markedUntil and has(model, "ShadowMark") then
		local slot = Loadout.SlotOf(model, "Backstab")
		if slot then
			pcall(CooldownService.Reduce, model, slot, 120, playerOf(model))
			fx("ShadowMark", "Shield", model, positionOf(model), nil, { Duration = 0.6 })
		end
	end

	if not fresh or not at then
		return
	end
	local blow = (hit :: any).Amount

	-- Slayer, Headsman's Verdict: an Execute kill quakes and refuels
	if class == "Slayer" and (hit :: any).AbilityId == "Execute" and has(model, "SlayerHeadsman") then
		local e = effect("SlayerHeadsman")
		local around = enemiesNear(model, at, e.Radius or 8, 8, victim)
		procDamage(model, around, blow * value(model, "SlayerHeadsman") / power(model), "SlayerHeadsman")
		addResource(model, e.Fury or 30)
		fx("SlayerHeadsman", "Explode", model, at, around, { Radius = e.Radius or 8 })
	end

	-- Shadow, Death Lotus: a blade leaps from the corpse
	if class == "Shadow" and has(model, "ShadowLotus") and throttled(model, "Lotus", 0.15) then
		local e = effect("ShadowLotus")
		local leap = enemiesNear(model, at, e.Range or 12, 1, victim)
		if #leap > 0 then
			procDamage(model, leap, blow * value(model, "ShadowLotus") / power(model), "ShadowLotus", 0.12)
			addResource(model, 1)
			fx("ShadowLotus", "ChainLightning", model, at, leap)
		end
	end
end

-- Oracle, Censer of Mercy: overheal smites the nearest enemy of the healed.
local function onHealed(source: Model?, target: Model, amount: number, healed: number, kind: string?, nested: boolean)
	if kind ~= nil or nested or source == nil or not playerOf(source) then
		return
	end
	local overheal = amount - healed
	if overheal < 2 or not has(source, "OracleCenser") or not throttled(source, "Censer", 0.25) then
		return
	end
	local at = positionOf(target)
	if not at then
		return
	end
	local e = effect("OracleCenser")
	local foe = enemiesNear(source, at, e.Range or 12, 1)
	if #foe > 0 then
		procDamage(source, foe, overheal * value(source, "OracleCenser") / power(source), "OracleCenser")
		fx("OracleCenser", "Strike", source, positionOf(foe[1]), foe)
	end
end

-- Guardian, Unbroken Rally: Taunt drags the crowd in and pays Resolve per enemy.
local function onCast(context: any)
	local model = context and context.Caster
	local definition = context and context.Definition
	if not model or context.Slot == "Forced" or type(definition) ~= "table" or definition.Id ~= "Taunt" then
		return
	end
	if not has(model, "GuardianIronPull") then
		return
	end
	local here = positionOf(model)
	if not here then
		return
	end
	local e = effect("GuardianIronPull")
	local pulled = enemiesNear(model, here, e.Radius or 10, 12)
	for _, enemy in pulled do
		local there = positionOf(enemy)
		if there then
			local offset = Vector3.new(here.X - there.X, 0, here.Z - there.Z)
			local distance = math.min(e.Pull or 6, offset.Magnitude - 3.5)
			if distance > 0.5 and enemy:GetAttribute("Boss") ~= true then
				pcall(ForcedMovementService.Push, enemy, offset.Unit, distance, 0.25, nil, model)
			end
		end
	end
	if #pulled > 0 then
		local gain = #pulled * value(model, "GuardianIronPull")
		task.defer(function()
			addResource(model, gain)
		end)
	end
	fx("GuardianIronPull", "Explode", model, here, pulled, { Radius = e.Radius or 10 })
end

-- Resource spends (ClassService.SpendListeners; deferred after the cast that spent).
local function onSpend(model: Model, class: string, spent: number, slot: string, abilityId: string?)
	if not CombatService.IsAlive(model) then
		return
	end
	local here = positionOf(model)
	if class == "Guardian" and has(model, "GuardianSunwall") and here and spent >= 5 then
		local e = effect("GuardianSunwall")
		local around = enemiesNear(model, here, e.Radius or 9, 12)
		procDamage(model, around, spent * value(model, "GuardianSunwall"), "GuardianSunwall")
		local mobs = getMobs()
		if mobs and type(mobs.Taunt) == "function" then
			for _, enemy in around do
				pcall(mobs.Taunt, enemy, model, e.Taunt or 2, 20)
			end
		end
		fx("GuardianSunwall", "Explode", model, here, around, { Radius = e.Radius or 9 })
	elseif class == "Slayer" and has(model, "SlayerUnending") then
		addResource(model, spent * value(model, "SlayerUnending"))
		if here then
			fx("SlayerUnending", "HealSelf", model, here)
		end
	elseif class == "Shadow" and has(model, "ShadowEcho") and abilityId and spent >= (effect("ShadowEcho").Pips or 5) then
		local hero = heroOf(model)
		local t = os.clock()
		hero.Echo = { AbilityId = abilityId, Until = t + ECHO_WINDOW, Done = setmetatable({}, { __mode = "k" }) :: any }
		for _, entry in hero.Recent do
			if entry.AbilityId == abilityId and t - entry.At <= ECHO_LOOKBACK then
				echoHit(model, hero, entry.Target, entry.Amount)
			end
		end
	elseif class == "Arcanist" and slot == "Vent" and has(model, "ArcanistControlled") then
		local refund = effect("ArcanistControlled").Refund or 2
		for _, abilitySlot in Loadout.Slots do
			pcall(CooldownService.Reduce, model, abilitySlot, refund, playerOf(model))
		end
		if here then
			fx("ArcanistControlled", "Explode", model, here, nil, { Radius = 8 })
		end
	elseif class == "Oracle" and has(model, "OracleCommunion") and here then
		local e = effect("OracleCommunion")
		local share = value(model, "OracleCommunion")
		local radius = e.Radius or 14
		local allies = alliesNear(model, here, radius)
		local foes = enemiesNear(model, here, radius, 12)
		task.defer(function()
			for _, ally in allies do
				local max = tonumber(ally:GetAttribute("MaxHealth")) or 0
				if max > 0 then
					CombatService.Heal(model, ally, max * share, "Proc")
				end
			end
		end)
		procDamage(model, foes, e.Damage or 30, "OracleCommunion")
		fx("OracleCommunion", "Explode", model, here, foes, { Radius = radius })
		fx("OracleCommunion", "HealSelf", model, here, allies)
	end
end

-- Class resource modifiers (ClassService.ModProviders).
local function resourceMod(model: Model, key: string): number?
	if key == "Decay" and has(model, "SlayerUnending") then
		return 0
	end
	if (key == "Vent" or key == "Silence") and has(model, "ArcanistControlled") then
		return if key == "Silence" then 0 else value(model, "ArcanistControlled")
	end
	return nil
end

-- Combat hooks -------------------------------------------------------------------------------------------------

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or source == nil or source == target or isProc(abilityId) or not playerOf(source) then
		return amount
	end
	local hero = heroes[source]
	if hero then
		local until_ = hero.Marks[target]
		if until_ then
			if os.clock() <= until_ and has(source, "ShadowMark") then
				amount *= 1 + value(source, "ShadowMark")
			elseif os.clock() > until_ then
				hero.Marks[target] = nil
			end
		end
	end
	if has(source, "OracleLastRite") then
		local class, resource, max = classOf(source)
		if class == "Oracle" and max > 0 and resource >= max then
			amount *= 1 + value(source, "OracleLastRite")
		end
	end
	return amount
end

local function onDamaged(target: Model, amount: number, source: Model?, abilityId: string?, periodic: boolean?)
	if amount <= 0 or periodic == true or source == nil or source == target then
		return
	end
	-- the hero hurt (Thornplate): by a mob's attack or an ability, never by another power's proc (no ping-pong)
	local reflectable = abilityId == nil or string.sub(abilityId, 1, 3) == "Mob" or not isProc(abilityId)
	if reflectable and playerOf(target) then
		local ok, err = pcall(onHurt, target, source, amount)
		if not ok then
			warn(`[LegendaryPowers] hurt: {err}`)
		end
	end
	-- the hero hitting
	if isProc(abilityId) or not playerOf(source) or not fighter(target) then
		return
	end
	if not CombatService.CanAffect(source, target, "Enemies") then
		return
	end
	local ok, err = pcall(onHit, source, target, amount, abilityId :: string)
	if not ok then
		warn(`[LegendaryPowers] hit: {err}`)
	end
end

local function onDied(victim: Model, killer: Model?)
	local hero = ownerOf(killer)
	if hero == nil or hero == victim or not CombatService.IsAlive(hero) then
		lastHits[victim] = nil
		return
	end
	local ok, err = pcall(onKill, hero, victim)
	if not ok then
		warn(`[LegendaryPowers] kill: {err}`)
	end
end

function LegendaryPowers.Describe(model: Model?): string
	if not model then
		return "no body"
	end
	local held = {}
	for _, boon in Boons.List do
		if boon.Kind == "Legendary" and has(model, boon.Id) then
			table.insert(held, `{boon.Id}={value(model, boon.Id)}`)
		end
	end
	local class, resource, max = classOf(model)
	return `{tostring(class)} {resource}/{max}: ` .. (if #held > 0 then table.concat(held, ", ") else "no class powers")
end

function LegendaryPowers.Start()
	if started then
		return
	end
	started = true
	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DiedListeners, onDied)
	local healListeners = (CombatService :: any).HealListeners
	if type(healListeners) == "table" then
		table.insert(healListeners, function(...)
			local ok, err = pcall(onHealed, ...)
			if not ok then
				warn(`[LegendaryPowers] heal: {err}`)
			end
		end)
	end
	local abilities = getAbilities()
	if abilities and type(abilities.CastListeners) == "table" then
		table.insert(abilities.CastListeners, onCast)
	else
		warn("[LegendaryPowers] AbilityService.CastListeners unavailable: Unbroken Rally is off.")
	end
	local class = getClass()
	if class and type(class.SpendListeners) == "table" and type(class.ModProviders) == "table" then
		table.insert(class.SpendListeners, onSpend)
		table.insert(class.ModProviders, resourceMod)
	else
		warn("[LegendaryPowers] ClassService hooks unavailable: resource powers are off.")
	end
	-- Studio: DebugCommand:Invoke("ClassPowers", playerName?) lists the class powers the body holds
	local training = Services:FindFirstChild("TrainingService")
	if training then
		local ok, service = pcall(require, training)
		if ok and type(service) == "table" and type(service.RegisterDebugCommand) == "function" then
			service.RegisterDebugCommand("ClassPowers", function(playerName: string?)
				local player = (playerName and Players:FindFirstChild(playerName)) or Players:GetPlayers()[1]
				local character = player and (player :: Player).Character
				return LegendaryPowers.Describe(character)
			end)
		end
	end
end

return LegendaryPowers
