-- Trials boons on the server (roblox/TRIALS.md "Boons"; data in Shared/Trials/Boons).
--
-- Each player in a run has a boon state: the boons they hold (id -> rarity) and flat stat bonuses from the Altar
-- and the shop (AddStat). Effects:
--   Stat     DamageMult through CombatService.DamageFilters (with its Slot / VsStatus / VsBelow / VsElite
--            conditions), CooldownMult through CooldownService.DurationFilters, MoveSpeedMult and MaxHealthAdd on
--            the character (Apply), HealingMult through CombatService.StatListeners ("Healing"), Lifesteal through
--            DamagedListeners, ObolMult read by TrialService (Stat).
--   Proc     Hit procs from DamagedListeners, Kill procs from DiedListeners, Dash procs when the character's
--            Status_Dashing attribute is renewed. Proc damage carries AbilityId "Boon_<id>" and runs with a depth
--            guard, so nothing a proc does can proc again (a chain-lightning hit never chains, an explosion's kills
--            never explode).
--   Ability  read by the champion services and AbilityHandlers through Has / Value (guarded hooks there).
-- Nothing here touches a combatant that isn't a run player's character: with no boon states every hook returns at
-- once and every Has is false, so VS AI, practice and ranked play are unchanged.
-- Effects are announced as TrialEvent "BoonFx" { BoonId, God, Kind, Source, Position, Targets }.
-- Mastery: a champion's signature (ability) boons are only offered once the player has that champion at Mastery
-- level 2 (MasteryService.HasSignatureUnlocked; required lazily, and if it can't load the gate stays open).
--
-- Gear layer (Pantheon Online, ONLINE.md "Engine integration"): SetGear(player, championId, { Boons = { [id] =
-- rarity }, Stats = { [key] = number } }) / ClearGear(player) give a player a second, additive boon state from their
-- equipment (GearStatService), so gear procs and legendary ability boons reuse every hook above. Stats use this
-- module's stat keys (DamageMult, CooldownMult, MoveSpeedMult, HealingMult, Lifesteal, ...). The hooks read one
-- "effective" state per player: the run state alone when there is no gear (the very same table, so runs behave
-- exactly as before), the gear state alone outside a run, or a merged view of both (each boon at its higher
-- rarity, stats added) that is rebuilt whenever either layer changes. Enable / Grant / AddStat / Stat / List /
-- HeldBy / MakeOffer still work on the run layer only.
-- Named extra layers (Pantheon Online wave 2): SetLayer(player, key, championId, { Boons, Stats }) / ClearLayer(player,
-- key) add more gear-like layers beside SetGear's (LoadoutService's "Runes": the signature runes socketed in the
-- hero's equipped abilities). They merge into the gear layer the same way (higher rarity wins, stats add); with no
-- extra layers the gear layer is SetGear's own table, exactly as before.
-- Ability slots: a Stat boon's Slot condition finds the slot of the ability that dealt the damage through
-- Shared/Loadout (a hero's custom loadout), or the champion kit when the model has no Ability_<slot> attributes.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local Boons = require(ReplicatedStorage.Shared.Trials.Boons)
local Loadout = require(ReplicatedStorage.Shared.Loadout)
local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local CooldownService = require(Services.CooldownService)

local settings = Config.Trials

local BoonService = {}

type State = {
	Player: Player,
	ChampionId: string,
	Held: { [string]: string }, -- boon id -> rarity
	Order: { string }, -- ids in the order they were taken
	Bonus: { [string]: number }, -- flat stat bonuses (Altar, shop)
	HitCount: { [string]: number }, -- Every-N procs: hits counted per boon
	ProcReadyAt: { [string]: number }, -- chance procs: per-boon cooldown
	DashAt: number,
}

local states: { [Player]: State } = {} -- run layer (Enable / Clear)
local gears: { [Player]: State } = {} -- gear layer (SetGear / ClearGear)
local layers: { [Player]: { [string]: State } } = {} -- named extra layers (SetLayer / ClearLayer)
local layerViews: { [Player]: State } = {} -- gear + extra layers merged (only while a player has extra layers)
local effective: { [Player]: State } = {} -- what the hooks read (see the header)
local activeCount = 0 -- players with an effective state
local owners: { [Model]: Player } = setmetatable({}, { __mode = "k" }) :: any
local procDepth = 0
local healGuard = false
local rng = Random.new()

local masteryModule: any = nil -- MasteryService, required on first offer (it requires this module's siblings)

-- slot of an ability id, per champion (built on first use)
local slotsByChampion: { [string]: { [string]: string } } = {}

local function now(): number
	return os.clock()
end

local function trialEvent(): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild("TrialEvent")
	return if remote and remote:IsA("RemoteEvent") then remote else nil
end

-- TrialEvent "BoonFx" { BoonId, God, Kind, Source, Position, Targets, ...extra } (drawn by Controllers/Trials/BoonFx).
local function fx(boonId: string, kind: string, source: Model, position: Vector3, targets: { Model }?, extra: { [string]: any }?)
	local remote = trialEvent()
	local boon = Boons.Get(boonId)
	if remote and boon then
		local data = {
			BoonId = boonId,
			God = boon.God,
			Kind = kind,
			Source = source,
			Position = position,
			Targets = targets or {},
		}
		for k, value in extra or {} do
			if data[k] == nil then
				data[k] = value
			end
		end
		remote:FireAllClients("BoonFx", data)
	end
end

local function stateOfModel(model: Model?): State?
	if activeCount == 0 or model == nil then
		return nil
	end
	local player = owners[model]
	if player == nil then
		local combatant = CombatService.Get(model)
		player = combatant and combatant.Player
	end
	return if player then effective[player] else nil
end

-- `a` and `b` merged: each boon at its higher rarity, stats added; ChampionId and Order from `a`, proc counters from
-- `carried` (else fresh).
local function mergeStates(player: Player, a: State, b: State, carried: State?): State
	local held: { [string]: string } = table.clone(a.Held)
	for id, rarity in b.Held do
		local current = held[id]
		if not current or (table.find(Boons.Rarities, rarity) or 0) > (table.find(Boons.Rarities, current) or 0) then
			held[id] = rarity
		end
	end
	local bonus: { [string]: number } = table.clone(a.Bonus)
	for key, value in b.Bonus do
		bonus[key] = (bonus[key] or 0) + value
	end
	return {
		Player = player,
		ChampionId = a.ChampionId,
		Held = held,
		Order = a.Order,
		Bonus = bonus,
		HitCount = if carried then carried.HitCount else {},
		ProcReadyAt = if carried then carried.ProcReadyAt else {},
		DashAt = if carried then carried.DashAt else 0,
	}
end

local EMPTY_STATE: State = { Player = nil :: any, ChampionId = "", Held = {}, Order = {}, Bonus = {}, HitCount = {}, ProcReadyAt = {}, DashAt = 0 }

-- The player's gear layer as the hooks see it: SetGear's own table when there are no extra layers (unchanged
-- behaviour), else SetGear's merged with every extra layer (a view rebuilt on each change, keeping its counters).
local function gearOf(player: Player): State?
	local gear = gears[player]
	local extra = layers[player]
	if not extra or next(extra) == nil then
		layerViews[player] = nil
		return gear
	end
	local keys = {}
	for key in extra do
		table.insert(keys, key)
	end
	table.sort(keys) -- a stable merge order
	local carried = layerViews[player] or gear
	local merged: State? = gear
	for _, key in keys do
		local layer = extra[key]
		merged = if merged then mergeStates(player, merged, layer, carried) else mergeStates(player, layer, EMPTY_STATE, carried)
	end
	layerViews[player] = merged
	return merged
end

-- Rebuilds the player's effective state from the run and gear layers (header). A merged view keeps its proc
-- counters across rebuilds.
local function refresh(player: Player)
	local run, gear = states[player], gearOf(player)
	local before = effective[player]
	if run and gear then
		local carried = if before and before ~= run and before ~= gear then before else nil
		local held: { [string]: string } = table.clone(run.Held)
		for id, rarity in gear.Held do
			local current = held[id]
			if not current or (table.find(Boons.Rarities, rarity) or 0) > (table.find(Boons.Rarities, current) or 0) then
				held[id] = rarity
			end
		end
		local bonus: { [string]: number } = table.clone(run.Bonus)
		for key, value in gear.Bonus do
			bonus[key] = (bonus[key] or 0) + value
		end
		effective[player] = {
			Player = player,
			ChampionId = run.ChampionId,
			Held = held,
			Order = run.Order,
			Bonus = bonus,
			HitCount = if carried then carried.HitCount else {},
			ProcReadyAt = if carried then carried.ProcReadyAt else {},
			DashAt = if carried then carried.DashAt else 0,
		}
	else
		effective[player] = run or gear
	end
	local count = 0
	for _ in effective do
		count += 1
	end
	activeCount = count
end

local function slotOf(championId: string, abilityId: string?, model: Model?): string?
	if abilityId == nil then
		return nil
	end
	if model and Loadout.HasCustom(model) then
		-- a Pantheon Online hero's own loadout (Shared/Loadout)
		return Loadout.SlotOf(model, abilityId, championId)
	end
	local map = slotsByChampion[championId]
	if not map then
		map = {}
		local champion = ChampionDefinitions[championId]
		for slot, id in (champion and champion.Abilities or {}) :: any do
			map[id] = slot
		end
		slotsByChampion[championId] = map
	end
	return map[abilityId]
end

local function rootPosition(model: Model): Vector3?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.Root.Position else nil
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Sum of a stat over held Stat boons matching `filter` (nil: unconditional ones only) plus flat bonuses.
local function statTotal(state: State, key: string, slot: string?): number
	local total = state.Bonus[key] or 0
	for id, rarity in state.Held do
		local boon = Boons.Get(id)
		local effect = boon and boon.Effect
		if boon and boon.Kind == "Stat" and effect.Stat == key and effect.VsStatus == nil and effect.VsBelow == nil and effect.VsElite == nil then
			if effect.Slot == nil or effect.Slot == slot then
				total += Boons.Value(id, rarity)
			end
		end
	end
	return total
end

-- Living enemies of `source` within `radius` of `position` (planar), nearest first.
local function enemiesNear(source: Model, position: Vector3, radius: number, exclude: { Model }?): { Model }
	local found = {}
	local reach = radius + Config.Combat.HitboxRadius * 0.5
	for model, combatant in CombatService.GetCombatants() do
		if combatant.Alive and model.Parent and model:GetAttribute("Objective") ~= true and CombatService.CanAffect(source, model, "Enemies")
			and not (exclude and table.find(exclude, model))
		then
			local distance = flat(combatant.Root.Position - position).Magnitude - CombatService.HitboxBonus(model)
			if distance <= reach then
				table.insert(found, { Model = model, Distance = distance })
			end
		end
	end
	table.sort(found, function(a, b)
		return a.Distance < b.Distance
	end)
	local out = {}
	for _, entry in found do
		table.insert(out, entry.Model)
	end
	return out
end

local function procDamage(source: Model, target: Model, amount: number, boonId: string)
	if amount > 0 and CombatService.IsAlive(target) then
		CombatService.ApplyDamage({
			Target = target,
			Source = source,
			Amount = amount,
			AbilityId = "Boon_" .. boonId,
			DamageType = "Magic",
		})
	end
end

----------------------------------------------------------------------------------------------------
-- Payloads
----------------------------------------------------------------------------------------------------

-- Runs one proc payload for boon `id` held by `source`. `target`: the struck or killed enemy (nil for dash procs),
-- `position`: where it happens.
local function runPayload(source: Model, id: string, rarity: string, target: Model?, position: Vector3)
	local boon = Boons.Get(id)
	if not boon or not CombatService.IsAlive(source) then
		return
	end
	local effect = boon.Effect
	local value = Boons.Value(id, rarity)
	local payload = effect.Payload
	local extra = { Radius = effect.Radius, Trigger = effect.Trigger, Duration = effect.Duration }
	procDepth += 1
	local ok, err = pcall(function()
		if payload == "Burn" then
			if target and CombatService.IsAlive(target) then
				CombatService.Burn(source, target, value, effect.Ticks or 3, "Boon_" .. id)
				fx(id, "Burn", source, position, { target }, extra)
			end
		elseif payload == "Chill" then
			local targets = if effect.Radius then enemiesNear(source, position, effect.Radius) elseif target then { target } else {}
			local duration = effect.Duration or 1.5
			for _, model in targets do
				if CombatService.ApplyStatus(source, model, "Slowed", duration) then
					CharacterStateService.BeginSlow(model, duration, math.clamp(1 - value, 0.1, 1))
				end
			end
			if #targets > 0 then
				fx(id, "Chill", source, position, targets, extra)
			end
		elseif payload == "ChainLightning" then
			-- hops from the struck enemy (or the source) to the nearest enemy not yet struck, Bounces times
			local struck: { Model } = {}
			if target then
				table.insert(struck, target)
			end
			local from = position
			local hits: { Model } = {}
			for _ = 1, effect.Bounces or 2 do
				local candidates = enemiesNear(source, from, effect.Range or 12, struck)
				local nextTarget = candidates[1]
				if not nextTarget then
					break
				end
				table.insert(struck, nextTarget)
				table.insert(hits, nextTarget)
				from = rootPosition(nextTarget) or from
			end
			for _, model in hits do
				procDamage(source, model, value, id)
			end
			if #hits > 0 then
				fx(id, "ChainLightning", source, position, hits, extra)
			end
		elseif payload == "Explode" then
			local targets = enemiesNear(source, position, effect.Radius or 6)
			for _, model in targets do
				procDamage(source, model, value, id)
			end
			fx(id, "Explode", source, position, targets, extra)
		elseif payload == "HealSelf" then
			CombatService.Heal(source, source, value, "Proc")
			fx(id, "HealSelf", source, position, { source }, extra)
		elseif payload == "Shield" then
			CombatService.AddShield(source, value, effect.Duration or 3, source)
			fx(id, "Shield", source, position, { source }, extra)
		elseif payload == "Strike" then
			if target then
				procDamage(source, target, value, id)
				fx(id, "Strike", source, position, { target }, extra)
			end
		end
	end)
	procDepth -= 1
	if not ok then
		warn(`[BoonService] {id} proc failed: {err}`)
	end
end

local function procsFor(state: State, trigger: string): { { Id: string, Rarity: string, Effect: any } }
	local out = {}
	for id, rarity in state.Held do
		local boon = Boons.Get(id)
		if boon and boon.Kind == "Proc" and boon.Effect.Trigger == trigger then
			table.insert(out, { Id = id, Rarity = rarity, Effect = boon.Effect })
		end
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- CombatService hooks
----------------------------------------------------------------------------------------------------

local function isEnemyOf(source: Model, target: Model): boolean
	local a, b = CombatService.Get(source), CombatService.Get(target)
	return a ~= nil and b ~= nil and a.TeamId ~= b.TeamId and target:GetAttribute("Objective") ~= true
end

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if activeCount == 0 or source == nil or source == target or amount <= 0 then
		return amount
	end
	local state = stateOfModel(source)
	if not state or not isEnemyOf(source, target) then
		return amount
	end
	local slot = slotOf(state.ChampionId, abilityId, source)
	local mult = statTotal(state, "DamageMult", slot)
	local health = target:GetAttribute("Health") or 0
	local maxHealth = math.max(target:GetAttribute("MaxHealth") or 1, 1)
	for id, rarity in state.Held do
		local boon = Boons.Get(id)
		local effect = boon and boon.Effect
		if boon and boon.Kind == "Stat" and effect.Stat == "DamageMult" then
			local value = Boons.Value(id, rarity)
			if effect.VsStatus then
				for _, status in effect.VsStatus do
					if CharacterStateService.Has(target, status) then
						mult += value
						break
					end
				end
			elseif effect.VsBelow then
				if health / maxHealth < effect.VsBelow then
					mult += value
				end
			elseif effect.VsElite then
				if target:GetAttribute("Elite") ~= nil or target:GetAttribute("Boss") == true then
					mult += value
				end
			end
		end
	end
	return amount * (1 + mult)
end

local function onDamaged(target: Model, amount: number, source: Model?, abilityId: string?)
	if activeCount == 0 or source == nil or source == target or amount <= 0 then
		return
	end
	local state = stateOfModel(source)
	if not state or not isEnemyOf(source, target) then
		return
	end
	-- Lifesteal (also from proc damage: a heal can't damage, so it can't loop)
	local lifesteal = statTotal(state, "Lifesteal")
	if lifesteal > 0 and CombatService.IsAlive(source) then
		CombatService.Heal(source, source, amount * lifesteal, "Lifesteal")
	end
	if procDepth > 0 or (abilityId and string.sub(abilityId, 1, 5) == "Boon_") then
		return
	end
	local position = rootPosition(target) or rootPosition(source) or Vector3.zero
	local t = now()
	for _, proc in procsFor(state, "Hit") do
		local effect = proc.Effect
		local fire = false
		if effect.Every then
			local count = (state.HitCount[proc.Id] or 0) + 1
			if count >= effect.Every then
				count = 0
				fire = true
			end
			state.HitCount[proc.Id] = count
		elseif effect.Chance then
			if t >= (state.ProcReadyAt[proc.Id] or 0) and rng:NextNumber() < effect.Chance then
				state.ProcReadyAt[proc.Id] = t + settings.ProcCooldown
				fire = true
			end
		end
		if fire then
			runPayload(source, proc.Id, proc.Rarity, target, position)
		end
	end
end

local function onDied(victim: Model, killer: Model?)
	if activeCount == 0 or killer == nil or killer == victim or procDepth > 0 then
		return
	end
	local state = stateOfModel(killer)
	if not state then
		return
	end
	local a, b = CombatService.Get(killer), CombatService.Get(victim)
	if not a or not b or a.TeamId == b.TeamId or victim:GetAttribute("Summon") == true then
		return
	end
	local position = b.Root.Position
	for _, proc in procsFor(state, "Kill") do
		runPayload(killer, proc.Id, proc.Rarity, victim, position)
	end
end

-- Healing given or received by a holder is HealingMult stronger (the extra lands as a second heal, guarded so it
-- doesn't feed itself).
local function onStat(source: Model, statName: string, amount: number, target: Model?)
	if activeCount == 0 or statName ~= "Healing" or healGuard or amount <= 0 or target == nil then
		return
	end
	local mult = 0
	local sourceState = stateOfModel(source)
	if sourceState then
		mult += statTotal(sourceState, "HealingMult")
	end
	if target ~= source then
		local targetState = stateOfModel(target)
		if targetState then
			mult += statTotal(targetState, "HealingMult")
		end
	end
	if mult <= 0 then
		return
	end
	healGuard = true
	pcall(CombatService.Heal, source, target, amount * mult)
	healGuard = false
end

local function filterCooldown(model: Model, slot: string, duration: number): number
	if activeCount == 0 then
		return duration
	end
	local state = stateOfModel(model)
	if not state then
		return duration
	end
	local cut = math.clamp(statTotal(state, "CooldownMult", slot), 0, 0.6)
	return duration * (1 - cut)
end

----------------------------------------------------------------------------------------------------
-- Character
----------------------------------------------------------------------------------------------------

local function applyCharacterStats(state: State, character: Model)
	if not CombatService.IsAlive(character) then
		return
	end
	-- max health: the difference from what this body already got
	local total = math.floor(statTotal(state, "MaxHealthAdd"))
	local applied = character:GetAttribute("TrialMaxHealthBonus") or 0
	local delta = total - applied
	if delta ~= 0 then
		character:SetAttribute("BaseMaxHealth", math.max((character:GetAttribute("BaseMaxHealth") or 0) + delta, 1))
		character:SetAttribute("MaxHealth", math.max((character:GetAttribute("MaxHealth") or 0) + delta, 1))
		local maxHealth = character:GetAttribute("MaxHealth")
		local health = character:GetAttribute("Health") or 0
		character:SetAttribute("Health", math.clamp(health + math.max(delta, 0), 1, maxHealth))
		character:SetAttribute("TrialMaxHealthBonus", total)
	end
	local champion = ChampionDefinitions[state.ChampionId]
	if champion and champion.MoveSpeed then
		local speed = statTotal(state, "MoveSpeedMult")
		local base = character:GetAttribute("ClassMoveSpeed") -- an Online hero's class speed (PatronService.Attach)
		CharacterStateService.SetBaseMoveSpeed(character, (if type(base) == "number" then base else champion.MoveSpeed) * (1 + speed))
	end
end

local function onDash(state: State, character: Model)
	local t = now()
	if t - state.DashAt < 0.3 then
		return
	end
	state.DashAt = t
	local position = rootPosition(character)
	if not position then
		return
	end
	for _, proc in procsFor(state, "Dash") do
		runPayload(character, proc.Id, proc.Rarity, nil, position)
	end
end

-- Hooks a run character up to the player's boons: max health, move speed, dash procs. Call on every spawn (after
-- CharacterService has registered it).
function BoonService.Apply(player: Player, character: Model)
	local state = effective[player]
	if not state then
		return
	end
	owners[character] = player
	applyCharacterStats(state, character)
	if character:GetAttribute("TrialBoonHooked") then
		return
	end
	character:SetAttribute("TrialBoonHooked", true)
	local last = character:GetAttribute("Status_Dashing")
	character:GetAttributeChangedSignal("Status_Dashing"):Connect(function()
		local value = character:GetAttribute("Status_Dashing")
		-- the player's state when the dash happens (run, gear or both); none: no procs
		local current = effective[player]
		if typeof(value) == "number" and (typeof(last) ~= "number" or value > last + 0.05) and current and player.Character == character then
			task.defer(onDash, current, character)
		end
		last = value
	end)
end

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

-- Starts a boon state for a run player (their champion decides which ability boons they can be offered).
function BoonService.Enable(player: Player, championId: string)
	states[player] = {
		Player = player,
		ChampionId = championId,
		Held = {},
		Order = {},
		Bonus = {},
		HitCount = {},
		ProcReadyAt = {},
		DashAt = 0,
	}
	refresh(player)
end

function BoonService.IsEnabled(player: Player): boolean
	return states[player] ~= nil
end

-- Drops every boon and bonus (run end / leave).
function BoonService.Clear(player: Player)
	if states[player] then
		states[player] = nil
		refresh(player)
	end
	for model, owner in owners do
		if owner == player then
			owners[model] = nil
		end
	end
end

-- Gives `player` boon `id` at `rarity` (a held boon is upgraded if the rarity is higher). False if unknown or the
-- player has no boon state.
function BoonService.Grant(player: Player, id: string, rarity: string?): boolean
	local state = states[player]
	local boon = Boons.Get(id)
	if not state or not boon then
		return false
	end
	local wanted = if Boons.IsRarity(rarity) then rarity :: string else "Common"
	local current = state.Held[id]
	if current then
		if table.find(Boons.Rarities, wanted) > table.find(Boons.Rarities, current) then
			state.Held[id] = wanted
		end
	else
		state.Held[id] = wanted
		table.insert(state.Order, id)
	end
	refresh(player)
	local character = player.Character
	if character and owners[character] == player then
		applyCharacterStats(effective[player] or state, character)
	end
	return true
end

-- Adds a flat bonus to a stat (Altar ranks, shop purchases): DamageMult, MaxHealthAdd, ...
function BoonService.AddStat(player: Player, key: string, amount: number)
	local state = states[player]
	if not state then
		return
	end
	state.Bonus[key] = (state.Bonus[key] or 0) + amount
	refresh(player)
	local character = player.Character
	if character and owners[character] == player then
		applyCharacterStats(effective[player] or state, character)
	end
end

-- The player's total of an unconditional stat (ObolMult, MaxHealthAdd, ...).
function BoonService.Stat(player: Player, key: string): number
	local state = states[player]
	return if state then statTotal(state, key) else 0
end

-- { {Id, Rarity} } in the order taken.
function BoonService.List(player: Player): { { Id: string, Rarity: string } }
	local state = states[player]
	local out = {}
	if state then
		for _, id in state.Order do
			if state.Held[id] then
				table.insert(out, { Id = id, Rarity = state.Held[id] })
			end
		end
	end
	return out
end

function BoonService.HeldBy(player: Player, id: string): boolean
	local state = states[player]
	return state ~= nil and state.Held[id] ~= nil
end

-- Whether the combatant `model` (a run player's character) holds boon `id`. Cheap and always false outside Trials.
function BoonService.Has(model: Model?, id: string): boolean
	local state = stateOfModel(model)
	return state ~= nil and state.Held[id] ~= nil
end

-- A boon's number for `model` when `key` is a boon id it holds, else the total of stat `key`; `default` when the
-- model has no boon state (or doesn't hold that boon).
function BoonService.Value(model: Model?, key: string, default: number?): number
	local state = stateOfModel(model)
	if not state then
		return default or 0
	end
	if Boons.Get(key) then
		local rarity = state.Held[key]
		return if rarity then Boons.Value(key, rarity) else (default or 0)
	end
	local total = statTotal(state, key)
	return if total ~= 0 then total else (default or 0)
end

-- Announces an ability boon's effect to clients (TrialEvent "BoonFx"; the champion hooks in AbilityHandlers call it:
-- Kinds "Quake", "QuickMark", ...). Does nothing outside a run.
function BoonService.Fx(boonId: string, kind: string, source: Model, position: Vector3, targets: { Model }?, extra: { [string]: any }?)
	if activeCount == 0 then
		return
	end
	fx(boonId, kind, source, position, targets, extra)
end

-- Rolls a rarity from weights { Common, Rare, Epic }.
function BoonService.RollRarity(weights: { [string]: number }?): string
	local w = weights or settings.RarityWeights
	local total = 0
	for _, rarity in Boons.Rarities do
		total += w[rarity] or 0
	end
	local roll = rng:NextNumber() * math.max(total, 1e-6)
	for _, rarity in Boons.Rarities do
		roll -= w[rarity] or 0
		if roll <= 0 then
			return rarity
		end
	end
	return "Common"
end

-- Whether the player's champion's signature boons may be offered (Mastery level 2).
local function signatureUnlocked(player: Player, championId: string): boolean
	if masteryModule == nil then
		local module = script.Parent:FindFirstChild("MasteryService")
		local ok, service = false, nil
		if module then
			ok, service = pcall(require, module)
		end
		masteryModule = if ok and type(service) == "table" then service else false
	end
	if not masteryModule or type(masteryModule.HasSignatureUnlocked) ~= "function" then
		return true
	end
	local ok, unlocked = pcall(masteryModule.HasSignatureUnlocked, player, championId)
	return not ok or unlocked == true
end

-- Up to `count` distinct boons the player doesn't hold (none of `exclude`), each with a rolled rarity. A slot goes
-- to one of the champion's own ability boons with Config.Trials.ChampionBoonChance while any are left (and the
-- champion's Mastery level unlocks them).
function BoonService.MakeOffer(player: Player, count: number?, elite: boolean?, exclude: { string }?): { { Id: string, Rarity: string } }
	local state = states[player]
	if not state then
		return {}
	end
	local blocked: { [string]: boolean } = {}
	for id in (effective[player] or state).Held do -- also what gear already grants (same table with no gear)
		blocked[id] = true
	end
	for _, id in exclude or {} do
		blocked[id] = true
	end
	local generic, own = {}, {}
	for _, boon in Boons.Generic() do
		if not blocked[boon.Id] then
			table.insert(generic, boon.Id)
		end
	end
	local signature = signatureUnlocked(player, state.ChampionId)
	for _, boon in Boons.ForChampion(state.ChampionId) do
		if signature and not blocked[boon.Id] then
			table.insert(own, boon.Id)
		end
	end
	local offer = {}
	local weights = if elite then settings.EliteRarityWeights else settings.RarityWeights
	for _ = 1, count or settings.OfferSize do
		local pool = if #own > 0 and (#generic == 0 or rng:NextNumber() < settings.ChampionBoonChance) then own else generic
		if #pool == 0 then
			break
		end
		local id = table.remove(pool, rng:NextInteger(1, #pool)) :: string
		table.insert(offer, { Id = id, Rarity = BoonService.RollRarity(weights) })
	end
	-- Fallback: if every boon was excluded by a reroll, allow the excluded ones again rather than offer nothing.
	if #offer == 0 and exclude and #exclude > 0 then
		return BoonService.MakeOffer(player, count, elite, nil)
	end
	return offer
end

----------------------------------------------------------------------------------------------------
-- Gear layer (Pantheon Online; header)
----------------------------------------------------------------------------------------------------

-- Sets the player's gear layer: `gear.Boons` = { [boonId] = "Common"|"Rare"|"Epic" } (unknown ids ignored),
-- `gear.Stats` = { [stat key] = number } (DamageMult, CooldownMult, MoveSpeedMult, HealingMult, Lifesteal, ...).
-- Replaces any earlier gear; proc counters carry over. Re-applies move speed (and any run MaxHealthAdd) to the
-- player's registered character.
function BoonService.SetGear(player: Player, championId: string, gear: { Boons: { [string]: string }?, Stats: { [string]: number }? }?)
	local old = gears[player]
	local held: { [string]: string } = {}
	local order: { string } = {}
	for id, rarity in (gear and gear.Boons) or {} do
		if type(id) == "string" and Boons.Get(id) then
			held[id] = if Boons.IsRarity(rarity) then rarity else "Common"
			table.insert(order, id)
		end
	end
	table.sort(order)
	local bonus: { [string]: number } = {}
	for key, value in (gear and gear.Stats) or {} do
		if type(key) == "string" and type(value) == "number" and value == value then
			bonus[key] = value
		end
	end
	gears[player] = {
		Player = player,
		ChampionId = championId,
		Held = held,
		Order = order,
		Bonus = bonus,
		HitCount = if old then old.HitCount else {},
		ProcReadyAt = if old then old.ProcReadyAt else {},
		DashAt = if old then old.DashAt else 0,
	}
	refresh(player)
	local character = player.Character
	if character and CombatService.IsAlive(character) then
		BoonService.Apply(player, character)
	end
end

-- Drops the player's gear layer (left the world). The character goes back to its run state's stats, or to the
-- champion's plain move speed.
function BoonService.ClearGear(player: Player)
	local old = gears[player]
	if not old then
		return
	end
	gears[player] = nil
	refresh(player)
	local character = player.Character
	if character and CombatService.IsAlive(character) then
		local state = effective[player]
		if state then
			applyCharacterStats(state, character)
		else
			local champion = ChampionDefinitions[old.ChampionId]
			if champion and champion.MoveSpeed then
				local base = character:GetAttribute("ClassMoveSpeed")
				CharacterStateService.SetBaseMoveSpeed(character, if type(base) == "number" then base else champion.MoveSpeed)
			end
		end
	end
end

function BoonService.HasGear(player: Player): boolean
	return gears[player] ~= nil
end

-- A named extra gear-like layer (header): `layer.Boons` = { [boonId] = rarity }, `layer.Stats` = { [stat key] =
-- number }. Replaces that key's earlier layer; re-applies the character's stats like SetGear.
function BoonService.SetLayer(player: Player, key: string, championId: string, layer: { Boons: { [string]: string }?, Stats: { [string]: number }? }?)
	if type(key) ~= "string" then
		return
	end
	local held: { [string]: string } = {}
	local order: { string } = {}
	for id, rarity in (layer and layer.Boons) or {} do
		if type(id) == "string" and Boons.Get(id) then
			held[id] = if Boons.IsRarity(rarity) then rarity else "Common"
			table.insert(order, id)
		end
	end
	table.sort(order)
	local bonus: { [string]: number } = {}
	for statKey, value in (layer and layer.Stats) or {} do
		if type(statKey) == "string" and type(value) == "number" and value == value then
			bonus[statKey] = value
		end
	end
	if next(held) == nil and next(bonus) == nil then
		BoonService.ClearLayer(player, key)
		return
	end
	local list = layers[player] or {}
	layers[player] = list
	list[key] = {
		Player = player,
		ChampionId = championId,
		Held = held,
		Order = order,
		Bonus = bonus,
		HitCount = {},
		ProcReadyAt = {},
		DashAt = 0,
	}
	refresh(player)
	local character = player.Character
	if character and CombatService.IsAlive(character) then
		BoonService.Apply(player, character)
	end
end

function BoonService.ClearLayer(player: Player, key: string)
	local list = layers[player]
	if not list or list[key] == nil then
		return
	end
	local old = list[key]
	list[key] = nil
	if next(list) == nil then
		layers[player] = nil
	end
	refresh(player)
	local character = player.Character
	if character and CombatService.IsAlive(character) then
		local state = effective[player]
		if state then
			applyCharacterStats(state, character)
		else
			local champion = ChampionDefinitions[old.ChampionId]
			if champion and champion.MoveSpeed then
				local base = character:GetAttribute("ClassMoveSpeed")
				CharacterStateService.SetBaseMoveSpeed(character, if type(base) == "number" then base else champion.MoveSpeed)
			end
		end
	end
end

function BoonService.Start()
	table.insert(CombatService.DamageFilters, filterDamage)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DiedListeners, onDied)
	table.insert(CombatService.StatListeners, onStat)
	local filters = (CooldownService :: any).DurationFilters
	if type(filters) == "table" then
		table.insert(filters, filterCooldown)
	end
	Players.PlayerRemoving:Connect(function(player)
		BoonService.Clear(player)
		BoonService.ClearGear(player)
		layers[player] = nil
		layerViews[player] = nil
		refresh(player)
	end)
end

return BoonService
