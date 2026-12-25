-- Pantheon Online talents and specializations (roblox/ONLINE.md "Talents and specializations"; data and rules in
-- Shared/Online/Talents). Server-authoritative: learns, unlearns, respecs and picks specializations, compiles the
-- hero's class tree into effects and applies them through the existing hooks:
--   Stat effects        GearStatService.ExtraSources (summed into the gear sheet: health, damage, crit, cooldowns,
--                       healing, lifesteal, move speed... exactly like gear, and shown on the character sheet)
--   Resource effects    ClassService.ModProviders ("Gain" / "Decay" / "Spend" / "Vent" multipliers)
--   Ability / Group     CombatService.DamageFilters (+damage of that ability's hits) and CooldownService.DurationFilters
--                       (-cooldown of the slot holding it); the group is the ability's Codex group
--   Cond / Taken        CombatService.DamageFilters (outgoing conditional damage; incoming reduction)
--   Boon                BoonService.SetLayer(player, "Talents", ...) while the player is InWorld / InOnlineRun
-- Combat hooks only touch a player's own character while it carries ClassService's ClassId attribute for the hero's
-- class (LoadoutService attaches it in the world and Online dungeon runs only), so arena / VS AI / practice / Trials
-- characters are never affected.
--
-- Data: hero.Talents[classId] = { Nodes = { [nodeId] = rank }, Spec = specId? }, hero.Talents.Bonus = debug points.
-- Sanitized on every read (unknown ids dropped; a tree that is invalid or spends more points than the level gives is
-- refunded whole, with a toast). Changing class keeps every class's tree.
-- Player attributes (any client reads them: party frames, group finder, inspect): OnlineClass, OnlineSpec.
--
-- OnlineAction handled:
--   ("GetTalents") / ("GetState")   re-sends "Talents"
--   ("TalentLearn", nodeId)          anywhere, one rank
--   ("TalentUnlearn", nodeId)        one rank back, at the Oracle (a safe zone; Studio anywhere), costs UnlearnCost
--   ("TalentRespec")                 every point back (spec kept), same place, costs RespecCost (Studio: free)
--   ("TalentSpec", specId)           level 30+: the first pick is free and anywhere; changing it is a respec of the
--                                    spec branch (same place and cost)
--   Studio: ("DebugTalentPoints", n)
-- OnlineEvent fired: "Talents" { Class, Level, Points, Spent, Available, Nodes = { [nodeId] = rank }, Spec = specId |
--   false, SpecLevel, RespecCost, UnlearnCost, Free (Studio: no costs) }, "Toast".
-- Level-ups toast "Talent point available" (and "Specialization unlocked" at 30).
-- Debug (game.ServerStorage.DebugCommand:Invoke): GrantTalentPoints(playerName?, n), SetLevel(playerName?, level).
--
-- Saved builds: Snapshot(player) -> { Class, Nodes, Spec? } and ApplyBuild(player, nodes, specId) -> (droppedRanks,
-- specDropped) for Online/BuildService (started from Start below); hero.Talents.Builds is BuildService's.
-- API: TalentService.Get(player) -> Compiled?, TalentService.Refresh(player), TalentService.Publish(player),
--      TalentService.Learn / Unlearn / Respec / ChooseSpec (player, ...) -> (ok, reason?), TalentService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Talents = require(ReplicatedStorage.Shared.Online.Talents)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local Codex = require(ReplicatedStorage.Shared.Online.Codex)
local Loadout = require(ReplicatedStorage.Shared.Loadout)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CooldownService = require(Services.CooldownService)
local CharacterStateService = require(Services.CharacterStateService)
local OnlineNet = require(script.Parent.OnlineNet)

local TalentService = {}

local IS_STUDIO = RunService:IsStudio()
local LAYER = "Talents"
local MAX_BONUS = 500
local MIN_COOLDOWN_MULT = 0.4
local PROC_PREFIXES = { "Boon_", "Rune_", "Class_", "Patron_" }

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getTelemetry = OnlineNet.Lazy("Online/Telemetry") -- analytics (ONLINE.md "Launch readiness")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getClasses = OnlineNet.Lazy("Online/ClassService")
local getBoons = OnlineNet.Lazy("Trials/BoonService")
local getWorld = OnlineNet.Lazy("Online/WorldService")
local getProgression = OnlineNet.Lazy("Online/ProgressionService")
local getLoadout = OnlineNet.Lazy("Online/LoadoutService")

local compiled: { [Player]: Talents.Compiled } = {}
local layerSet: { [Player]: boolean } = {}
local lastLevel: { [Player]: number } = {}
local started = false

-- Helpers ------------------------------------------------------------------------------------------------------

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind or "Info")
end

local function heroOf(player: Player): any
	local ok, hero = call(getProfile(), "Active", player)
	return if ok and type(hero) == "table" then hero else nil
end

local function profileOf(player: Player): any
	local ok, profile = call(getProfile(), "Get", player)
	return if ok and type(profile) == "table" then profile else nil
end

local function online(player: Player): boolean
	return player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true
end

local function levelOf(hero: any): number
	return math.max(math.floor(tonumber(hero and hero.Level) or 1), 1)
end

local function bonusOf(hero: any): number
	local talents = hero and hero.Talents
	return if type(talents) == "table" then math.clamp(math.floor(tonumber(talents.Bonus) or 0), 0, MAX_BONUS) else 0
end

-- The hero's tree for its class, sanitized (created when missing). Returns (classId?, entry?, refunded).
local function treeOf(_player: Player, hero: any): (string?, any, boolean)
	local classId = Classes.Of(hero)
	if not classId then
		return nil, nil, false
	end
	if type(hero.Talents) ~= "table" then
		hero.Talents = {}
	end
	local entry = hero.Talents[classId]
	if type(entry) ~= "table" then
		entry = {}
		hero.Talents[classId] = entry
	end
	if type(entry.Nodes) ~= "table" then
		entry.Nodes = {}
	end
	-- spec: known, of this class, and only at SpecLevel+
	local spec = Talents.GetSpec(entry.Spec)
	if not spec or spec.Class ~= classId or levelOf(hero) < Talents.SpecLevel then
		entry.Spec = nil
	end
	-- nodes: known ids of this class with whole ranks
	local clean = {}
	for id, rank in entry.Nodes do
		local node = Talents.Get(id)
		if node and node.Class == classId and type(rank) == "number" and rank >= 1 then
			clean[id] = math.clamp(math.floor(rank), 1, node.MaxRank)
		end
	end
	local refunded = false
	local ok = Talents.IsValid(classId, clean, entry.Spec)
	if not ok or Talents.Spent(clean) > Talents.Points(levelOf(hero), bonusOf(hero)) then
		clean = {}
		refunded = Talents.Spent(entry.Nodes) > 0
	end
	entry.Nodes = clean
	return classId, entry, refunded
end

local function inSafeZone(player: Player): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	local ok, safe = call(getWorld(), "InSafeZone", root.Position)
	return ok and safe == true
end

-- The Oracle's services (unlearning, respecs, changing spec): in a safe zone (towns, where the Oracle stands).
local function atOracle(player: Player): (boolean, string?)
	if IS_STUDIO or (player:GetAttribute("InWorld") == true and inSafeZone(player)) then
		return true, nil
	end
	return false, "Visit the Oracle in a town to do that."
end

local function charge(player: Player, gold: number): (boolean, string?)
	if IS_STUDIO or gold <= 0 then
		return true, nil
	end
	local profile = profileOf(player)
	if not profile or (tonumber(profile.Gold) or 0) < gold then
		return false, `That costs {gold} gold.`
	end
	profile.Gold -= gold
	local telemetry = getTelemetry()
	if telemetry then
		pcall(telemetry.Gold, player, "Sink", gold, profile.Gold, "Talents")
	end
	local ps = getProfile()
	call(ps, "PublishProfile", player)
	call(ps, "PublishCharacter", player)
	return true, nil
end

-- Apply ------------------------------------------------------------------------------------------------------------

local function setLayer(player: Player, hero: any?)
	local boons = getBoons()
	if not boons then
		return
	end
	local c = compiled[player]
	if hero and c and next(c.Boons) ~= nil and online(player) then
		local ok, err = call(boons, "SetLayer", player, LAYER, hero.ChampionId, { Boons = c.Boons })
		if ok then
			layerSet[player] = true
		elseif err then
			warn(`[TalentService] BoonService.SetLayer failed: {err}`)
		end
	elseif layerSet[player] then
		layerSet[player] = nil
		call(boons, "ClearLayer", player, LAYER)
	end
end

function TalentService.Publish(player: Player)
	local hero = heroOf(player)
	if not hero then
		return
	end
	local classId, entry = treeOf(player, hero)
	if not classId then
		return
	end
	local level = levelOf(hero)
	local points = Talents.Points(level, bonusOf(hero))
	local spent = Talents.Spent(entry.Nodes)
	OnlineNet.Fire(player, "Talents", {
		Class = classId,
		Level = level,
		Points = points,
		Spent = spent,
		Available = math.max(points - spent, 0),
		Nodes = table.clone(entry.Nodes),
		Spec = entry.Spec or false,
		SpecLevel = Talents.SpecLevel,
		RespecCost = if IS_STUDIO then 0 else Talents.RespecCost(level),
		UnlearnCost = if IS_STUDIO then 0 else Talents.UnlearnCost(level),
		Free = IS_STUDIO,
		Bonus = bonusOf(hero),
	})
end

-- Recompiles the hero's tree, re-applies it everywhere and publishes it.
function TalentService.Refresh(player: Player)
	if player.Parent ~= Players then
		return
	end
	local hero = heroOf(player)
	if not hero then
		compiled[player] = nil
		setLayer(player, nil)
		player:SetAttribute("OnlineClass", nil)
		player:SetAttribute("OnlineSpec", nil)
		return
	end
	local classId, entry, refunded = treeOf(player, hero)
	if lastLevel[player] == nil then
		lastLevel[player] = levelOf(hero)
	end
	if refunded then
		toast(player, "Your talents were reset (they no longer fit your level). Your points are back.", "Warn")
		call(getProfile(), "SaveSoon", player)
	end
	compiled[player] = if classId then Talents.Compile(classId, entry.Nodes, entry.Spec) else nil
	player:SetAttribute("OnlineClass", classId)
	player:SetAttribute("OnlineSpec", if entry then entry.Spec else nil)
	setLayer(player, hero)
	call(getGear(), "Refresh", player)
	TalentService.Publish(player)
end

function TalentService.Get(player: Player): Talents.Compiled?
	return compiled[player]
end

-- Saved builds (Online/BuildService) ---------------------------------------------------------------------------------

-- The current class's tree: { Class, Nodes, Spec? } (a copy).
function TalentService.Snapshot(player: Player): any?
	local hero = heroOf(player)
	if not hero then
		return nil
	end
	local classId, entry = treeOf(player, hero)
	if not classId then
		return nil
	end
	return { Class = classId, Nodes = table.clone(entry.Nodes), Spec = entry.Spec }
end

-- Swaps a saved tree in for the current class, free (the caller checked where / when). The spec comes back only at
-- SpecLevel+ and if it's this class's; the nodes are re-learned under today's rules (Talents.Restore). Returns
-- (droppedRanks, specDropped) or nil without a hero / class.
function TalentService.ApplyBuild(player: Player, nodes: any, specId: any): (number?, boolean?)
	local hero = heroOf(player)
	if not hero then
		return nil, nil
	end
	local classId, entry = treeOf(player, hero)
	if not classId then
		return nil, nil
	end
	local spec = Talents.GetSpec(specId)
	local keepSpec = spec ~= nil and spec.Class == classId and levelOf(hero) >= Talents.SpecLevel
	local specDropped = specId ~= nil and specId ~= false and not keepSpec
	-- an already chosen spec stays when the build had none (picking one is free the first time, never undone here)
	local useSpec = if keepSpec then spec.Id else entry.Spec
	local restored, dropped = Talents.Restore(classId, nodes, useSpec, levelOf(hero), bonusOf(hero))
	entry.Spec = useSpec
	entry.Nodes = restored
	-- (the local changed() is declared further down, so do its two steps here)
	call(getProfile(), "SaveSoon", player)
	TalentService.Refresh(player)
	return dropped, specDropped
end

local function changed(player: Player)
	call(getProfile(), "SaveSoon", player)
	TalentService.Refresh(player)
end

-- Actions ----------------------------------------------------------------------------------------------------------

local function reasonText(reason: string?): string
	return (reason and Talents.Reasons[reason]) or "You can't do that."
end

function TalentService.Learn(player: Player, nodeId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(nodeId, 64) then
		return false, "Unknown"
	end
	local classId, entry = treeOf(player, hero)
	if not classId then
		return false, "NoHero"
	end
	local ok, reason = Talents.CanLearn(classId, entry.Nodes, entry.Spec, nodeId, levelOf(hero), bonusOf(hero))
	if not ok then
		toast(player, reasonText(reason), "Warn")
		TalentService.Publish(player)
		return false, reason
	end
	entry.Nodes[nodeId] = (entry.Nodes[nodeId] or 0) + 1
	changed(player)
	return true, nil
end

function TalentService.Unlearn(player: Player, nodeId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero or not OnlineNet.IsString(nodeId, 64) then
		return false, "Unknown"
	end
	local classId, entry = treeOf(player, hero)
	if not classId then
		return false, "NoHero"
	end
	local ok, reason = Talents.CanUnlearn(classId, entry.Nodes, entry.Spec, nodeId)
	if not ok then
		toast(player, reasonText(reason), "Warn")
		return false, reason
	end
	local where, why = atOracle(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	local paid, cost = charge(player, Talents.UnlearnCost(levelOf(hero)))
	if not paid then
		toast(player, cost or "Not enough gold.", "Warn")
		return false, "Gold"
	end
	local rank = entry.Nodes[nodeId] or 0
	entry.Nodes[nodeId] = if rank > 1 then rank - 1 else nil
	changed(player)
	return true, nil
end

function TalentService.Respec(player: Player): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	local classId, entry = treeOf(player, hero)
	if not classId then
		return false, "NoHero"
	end
	if next(entry.Nodes) == nil then
		toast(player, "You have no talents to reset.", "Info")
		return false, "Empty"
	end
	local where, why = atOracle(player)
	if not where then
		toast(player, why or "Not here.", "Warn")
		return false, "Where"
	end
	local paid, cost = charge(player, Talents.RespecCost(levelOf(hero)))
	if not paid then
		toast(player, cost or "Not enough gold.", "Warn")
		return false, "Gold"
	end
	entry.Nodes = {}
	changed(player)
	toast(player, "Talents reset: every point is back.", "Info")
	return true, nil
end

function TalentService.ChooseSpec(player: Player, specId: any): (boolean, string?)
	local hero = heroOf(player)
	if not hero then
		return false, "NoHero"
	end
	local classId, entry = treeOf(player, hero)
	local spec = Talents.GetSpec(specId)
	if not classId or not spec or spec.Class ~= classId then
		toast(player, "Unknown specialization.", "Warn")
		return false, "Unknown"
	end
	if levelOf(hero) < Talents.SpecLevel then
		toast(player, reasonText("Level"), "Warn")
		return false, "Level"
	end
	if entry.Spec == spec.Id then
		return true, nil
	end
	if entry.Spec ~= nil then
		-- changing: the old spec's branch is refunded, at the Oracle, for a respec's price
		local where, why = atOracle(player)
		if not where then
			toast(player, why or "Not here.", "Warn")
			return false, "Where"
		end
		local paid, cost = charge(player, Talents.RespecCost(levelOf(hero)))
		if not paid then
			toast(player, cost or "Not enough gold.", "Warn")
			return false, "Gold"
		end
		for id in table.clone(entry.Nodes) do
			local node = Talents.Get(id)
			if node and node.Spec ~= nil then
				entry.Nodes[id] = nil
			end
		end
	end
	entry.Spec = spec.Id
	changed(player)
	toast(player, `Specialization: {spec.Name}. Its talents are open.`, "Level")
	return true, nil
end

-- Combat hooks -------------------------------------------------------------------------------------------------------

-- The compiled tree of the player whose own hero body this is (ClassService-attached for that class), else nil.
local function forModel(model: Model?): Talents.Compiled?
	if model == nil or next(compiled) == nil then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(model)
	local c = player and compiled[player]
	if not c or model:GetAttribute("ClassId") ~= c.Class then
		return nil
	end
	return c
end

local function isProc(abilityId: string?): boolean
	if abilityId == nil then
		return true
	end
	for _, prefix in PROC_PREFIXES do
		if string.sub(abilityId, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

local function groupOf(abilityId: string): string?
	local entry = Codex.Get(abilityId)
	return if entry then entry.Group else nil
end

local function healthFraction(model: Model): number
	local maxHealth = math.max(tonumber(model:GetAttribute("MaxHealth")) or 1, 1)
	return (tonumber(model:GetAttribute("Health")) or maxHealth) / maxHealth
end

local function hasAnyStatus(model: Model, statuses: { string }?): boolean
	for _, status in statuses or {} do
		local ok, has = pcall(CharacterStateService.Has, model, status)
		if ok and has then
			return true
		end
	end
	return false
end

local function resourceFraction(model: Model): number
	local classes = getClasses()
	if not classes or type(classes.Get) ~= "function" then
		return 0
	end
	local ok, _, value, max = pcall(classes.Get, model)
	if ok and type(value) == "number" and type(max) == "number" and max > 0 then
		return math.clamp(value / max, 0, 1)
	end
	return 0
end

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or next(compiled) == nil then
		return amount
	end
	-- incoming: damage reduction
	local defender = forModel(target)
	if defender and source ~= target then
		local taken = defender.Taken
		for _, cond in defender.Conds do
			if cond.Cond == "SelfBelow" and cond.Taken > 0 and healthFraction(target) < (cond.Threshold or 0.5) then
				taken += cond.Taken
			end
		end
		if taken > 0 then
			amount *= 1 - math.min(taken, Talents.TakenCap)
		end
	end
	-- outgoing: ability / group bonuses and conditions
	local attacker = forModel(source)
	if attacker and source ~= target and not isProc(abilityId) and CombatService.CanAffect(source :: Model, target, "Enemies") then
		local id = abilityId :: string
		local bonus = 0
		local ability = attacker.Abilities[id]
		if ability then
			bonus += ability.Damage
		end
		local group = groupOf(id)
		local groupEntry = group and attacker.Groups[group]
		if groupEntry then
			bonus += groupEntry.Damage
		end
		for _, cond in attacker.Conds do
			if cond.Damage ~= 0 then
				local kind = cond.Cond
				if kind == "VsBelow" then
					if healthFraction(target) < (cond.Threshold or 0.3) then
						bonus += cond.Damage
					end
				elseif kind == "VsFull" then
					if healthFraction(target) >= 0.999 then
						bonus += cond.Damage
					end
				elseif kind == "VsStatus" then
					if hasAnyStatus(target, cond.Statuses) then
						bonus += cond.Damage
					end
				elseif kind == "Resource" then
					bonus += cond.Damage * resourceFraction(source :: Model)
				elseif kind == "SelfBelow" then
					if healthFraction(source :: Model) < (cond.Threshold or 0.5) then
						bonus += cond.Damage
					end
				end
			end
		end
		if bonus ~= 0 then
			amount *= math.max(1 + bonus, 0)
		end
	end
	return amount
end

local function filterCooldown(model: Model, slot: string, duration: number): number
	local c = forModel(model)
	if not c then
		return duration
	end
	local id = Loadout.AbilityId(model, slot)
	if type(id) ~= "string" or id == "" then
		return duration
	end
	local cut = 0
	local ability = c.Abilities[id]
	if ability then
		cut += ability.Cooldown
	end
	local group = groupOf(id)
	local groupEntry = group and c.Groups[group]
	if groupEntry then
		cut += groupEntry.Cooldown
	end
	if cut <= 0 then
		return duration
	end
	return duration * math.max(1 - cut, MIN_COOLDOWN_MULT)
end

local function resourceMod(model: Model, key: string): number?
	local c = forModel(model)
	local value = c and c.Resource[key]
	if not value then
		return nil
	end
	return math.max(1 + value, 0.1)
end

-- Level-ups --------------------------------------------------------------------------------------------------------

local function onLevelChanged(player: Player, level: any)
	local previous = lastLevel[player]
	local now = tonumber(level) or 1
	lastLevel[player] = now
	TalentService.Refresh(player)
	if previous == nil or now <= previous then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	local _, entry = treeOf(player, hero)
	local available = Talents.Points(levelOf(hero), bonusOf(hero)) - Talents.Spent(entry and entry.Nodes)
	if previous < Talents.SpecLevel and now >= Talents.SpecLevel then
		toast(player, "Specialization unlocked! Open your talents (T) to choose one.", "Level")
	end
	if available > 0 then
		toast(player, `Talent point available ({available}). Press T to spend it.`, "Level")
	end
end

-- Debug ------------------------------------------------------------------------------------------------------------

local function grantPoints(player: Player, count: any): string
	local hero = heroOf(player)
	if not hero then
		return "no hero"
	end
	if type(hero.Talents) ~= "table" then
		hero.Talents = {}
	end
	local n = math.clamp(math.floor(tonumber(count) or 10), -MAX_BONUS, MAX_BONUS)
	hero.Talents.Bonus = math.clamp(bonusOf(hero) + n, 0, MAX_BONUS)
	changed(player)
	return `bonus talent points: {hero.Talents.Bonus}`
end

-- Start ------------------------------------------------------------------------------------------------------------

local function connect(module: any, signalName: string, fn: (...any) -> ())
	local signal = module and module[signalName]
	if type(signal) == "table" and type(signal.Connect) == "function" then
		signal:Connect(fn)
		return true
	end
	return false
end

local function deferRefresh(player: any)
	if typeof(player) == "Instance" and player:IsA("Player") then
		task.defer(TalentService.Refresh, player)
	end
end

local function watchPlayer(player: Player)
	for _, attribute in { "InWorld", "InOnlineRun" } do
		player:GetAttributeChangedSignal(attribute):Connect(function()
			local hero = heroOf(player)
			setLayer(player, hero)
		end)
	end
	player.CharacterAdded:Connect(function()
		task.defer(function()
			setLayer(player, heroOf(player))
		end)
	end)
end

function TalentService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	table.insert(CombatService.DamageFilters, filterDamage)
	local durationFilters = (CooldownService :: any).DurationFilters
	if type(durationFilters) == "table" then
		table.insert(durationFilters, filterCooldown)
	end
	local classes = getClasses()
	if classes and type(classes.ModProviders) == "table" then
		table.insert(classes.ModProviders, resourceMod)
	else
		warn("[TalentService] ClassService.ModProviders unavailable: resource talents do nothing this session.")
	end
	local gear = getGear()
	if gear and type(gear.ExtraSources) == "table" then
		table.insert(gear.ExtraSources, function(player: Player, _hero: any)
			local c = compiled[player]
			return if c then table.clone(c.Sheet) else nil
		end)
	else
		warn("[TalentService] GearStatService.ExtraSources unavailable: stat talents do nothing this session.")
	end

	local ps = getProfile()
	connect(ps, "Loaded", deferRefresh)
	connect(ps, "ActiveChanged", deferRefresh)
	connect(getLoadout(), "Changed", deferRefresh) -- class changes
	connect(getProgression(), "LevelChanged", function(player: Player, level: any)
		task.defer(onLevelChanged, player, level)
	end)

	OnlineNet.On("GetTalents", TalentService.Publish)
	OnlineNet.On("GetState", TalentService.Publish)
	OnlineNet.On("TalentLearn", function(player, nodeId)
		TalentService.Learn(player, nodeId)
	end)
	OnlineNet.On("TalentUnlearn", function(player, nodeId)
		TalentService.Unlearn(player, nodeId)
	end)
	OnlineNet.On("TalentRespec", function(player)
		TalentService.Respec(player)
	end)
	OnlineNet.On("TalentSpec", function(player, specId)
		TalentService.ChooseSpec(player, specId)
	end)
	OnlineNet.On("DebugTalentPoints", function(player, count)
		if IS_STUDIO then
			toast(player, "Debug: " .. grantPoints(player, count), "Info")
		end
	end)

	-- Studio command bar: game.ServerStorage.DebugCommand:Invoke("GrantTalentPoints", playerName?, n)
	--                      game.ServerStorage.DebugCommand:Invoke("SetLevel", playerName?, level)
	local training = OnlineNet.Lazy("TrainingService")()
	if IS_STUDIO and training and type(training.RegisterDebugCommand) == "function" then
		local function target(name: any): Player?
			if typeof(name) == "string" and name ~= "" then
				return Players:FindFirstChild(name) :: Player?
			end
			return Players:GetPlayers()[1]
		end
		training.RegisterDebugCommand("GrantTalentPoints", function(name: any, count: any)
			local player = target(name)
			return if player then grantPoints(player, count) else "no player"
		end)
		training.RegisterDebugCommand("SetLevel", function(name: any, level: any)
			local player = target(name)
			local progression = getProgression()
			if not player or not progression or type(progression.SetLevel) ~= "function" then
				return "no player / ProgressionService"
			end
			local ok, err = pcall(progression.SetLevel, player, math.floor(tonumber(level) or 1))
			return if ok then `level {player:GetAttribute("OnlineLevel")}` else tostring(err)
		end)
	end

	-- saved builds (ONLINE.md "Wave 9" Stream B): started here, after LoadoutService / ClassService, unless Main
	-- starts it itself (Start is idempotent)
	local builds = OnlineNet.Lazy("Online/BuildService")()
	if builds and type(builds.Start) == "function" then
		local ok, err = pcall(builds.Start)
		if not ok then
			warn(`[TalentService] BuildService.Start failed: {err}`)
		end
	end

	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
		deferRefresh(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		compiled[player] = nil
		layerSet[player] = nil
		lastLevel[player] = nil
	end)
end

return TalentService
