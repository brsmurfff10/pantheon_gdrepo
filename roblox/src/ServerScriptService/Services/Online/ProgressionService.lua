-- Pantheon Online progression (ONLINE.md "Level power curve"): XP from kills, levels 1-80 (Leveling.MaxLevel) on the active character.
--
-- Tagging: a CombatService.DamagedListeners hook records, per mob (models with attribute IsMob), every player who
-- dealt it damage (directly, or through a summon whose "SummonOwner" ObjectValue points at their character). When
-- MobService.Died fires, each tagged player (and the killer's player) who is still here, has an active character and
-- the attribute InWorld gets the full XP for it (Shared/Online/Leveling.MobXp: the mob's Cost, its MobLevel attribute
-- (the player's level when missing), Elite / Boss / MobSummoned, level-difference scaling). Trials and arena kills
-- award nothing (players there aren't InWorld).
-- Level-ups loop (a big award can pass several levels); XP stops at Leveling.MaxLevel. The character's Level / Xp
-- live in ProfileService's profile; this module writes them, marks the profile dirty and republishes.
--
-- API (server):
--   ProgressionService.AddXp(player, amount, position?) -> number   XP actually added (0: no active character / max)
--   ProgressionService.SetLevel(player, level)                     debug / admin: sets the level, Xp = 0
--   ProgressionService.Level(player) -> number?                    the active character's level
--   ProgressionService.LevelStats(player) -> sheet                 the level part of the stat sheet (Leveling.LevelStats)
--   ProgressionService.LevelChanged                                Signal (player, level)
--   ProgressionService.OverflowXp                                  fn(player, xp) -> taken: XP at the level cap goes
--                                                                  to Paragon (ParagonService sets it; ONLINE.md
--                                                                  "Endgame loops"); XpGain then carries Paragon = true
-- Wave 4 (stream C, "con" system; numbers in Shared/Online/Leveling): XP is scaled by the mob's con against the hero
-- (Grey 0 ... Skull x1.6, Leveling.LevelDiffScale), and a CombatService.DamageFilters hook makes Red / Skull world mobs
-- (5+ levels above the hero) dangerous: their hits on the hero deal x Leveling.LevelDiffDamage, and the hero's hits on
-- them glance (x Leveling.GlanceMult) with Leveling.GlanceChance. Only between a mob with a MobLevel attribute and a
-- player character whose player has OnlineLevel and is InWorld / InOnlineRun; everything else is untouched.
-- OnlineAction handled: DebugAddXp(n) (Studio only).
-- OnlineEvent fired: "XpGain" { Amount, Position? }, "LevelUp" { Level, Stats }, "Character" (via ProfileService),
--   "Toast" (Kind "Level"). Player attribute OnlineLevel (via ProfileService.RefreshAttributes).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getGearStatService = OnlineNet.Lazy("Online/GearStatService")
local getCombatService = OnlineNet.Lazy("CombatService")
local getMobService = OnlineNet.Lazy("Trials/MobService")
local getPartyService = OnlineNet.Lazy("Online/PartyService") -- wave 3: shared party kill credit

local ProgressionService = {}
ProgressionService.LevelChanged = Signal.new() -- (player, level)
-- fn(player, xp) -> xp taken: XP earned at Leveling.MaxLevel goes here (ParagonService sets it at Start)
ProgressionService.OverflowXp = nil :: ((Player, number) -> number)?

local MAX_DEBUG_XP = 10_000_000
local started = false
-- mob Model -> { [Player] = true }; weak keys so mobs removed without dying don't leak
local tags: { [Model]: { [Player]: boolean } } = setmetatable({}, { __mode = "k" }) :: any

local function playerOf(source: Model?): Player?
	if typeof(source) ~= "Instance" then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(source)
	if player then
		return player
	end
	-- summons (Skadi's owl, Tamamo's clone) carry their caster in an ObjectValue
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return nil
end

local function onDamaged(target: Model, amount: number, source: Model?)
	if typeof(target) ~= "Instance" or target:GetAttribute("IsMob") ~= true or not (amount and amount > 0) then
		return
	end
	local player = playerOf(source)
	if not player then
		return
	end
	local set = tags[target]
	if not set then
		set = {}
		tags[target] = set
	end
	set[player] = true
end

local function statsFor(player: Player, level: number): { [string]: number }
	local gear = getGearStatService()
	if gear and type(gear.GetStats) == "function" then
		local ok, stats = pcall(gear.GetStats, player)
		if ok and type(stats) == "table" then
			return stats
		end
	end
	return Leveling.LevelStats(level)
end

local function activeCharacter(player: Player): any
	local ps = getProfileService()
	if not (ps and ps.IsLoaded(player)) then
		return nil
	end
	return ps.Active(player)
end

function ProgressionService.Level(player: Player): number?
	local character = activeCharacter(player)
	return if character then character.Level else nil
end

function ProgressionService.LevelStats(player: Player): { [string]: number }
	local character = activeCharacter(player)
	return Leveling.LevelStats(if character then character.Level else 1)
end

local function afterChange(player: Player, leveled: boolean)
	local ps = getProfileService()
	if not ps then
		return
	end
	ps.MarkDirty(player)
	if leveled then
		ps.RefreshAttributes(player)
		ps.PublishProfile(player)
		ps.SaveSoon(player)
	end
	ps.PublishCharacter(player)
end

function ProgressionService.AddXp(player: Player, amount: number, position: Vector3?): number
	local character = activeCharacter(player)
	if not character or not OnlineNet.IsNumber(amount, 0) then
		return 0
	end
	-- guild perk (GuildService); the Faction War's weekly victors (FactionService)
	local gain = math.floor(amount * (1 + (tonumber(player:GetAttribute("GuildXpBonus")) or 0) + (tonumber(player:GetAttribute("WarXpBonus")) or 0)))
	if gain <= 0 then
		return 0
	end
	if character.Level >= Leveling.MaxLevel then
		-- Paragon (Services/Online/ParagonService): XP past the level cap fills Paragon levels
		local overflow = ProgressionService.OverflowXp
		local ok, taken = false, 0
		if type(overflow) == "function" then
			ok, taken = pcall(overflow, player, gain)
		end
		taken = if ok and type(taken) == "number" then math.floor(taken) else 0
		if taken > 0 then
			OnlineNet.Fire(player, "XpGain", { Amount = taken, Position = if typeof(position) == "Vector3" then position else nil, Paragon = true })
		end
		return taken
	end
	local startLevel = character.Level
	local added = 0
	local remaining = gain
	while remaining > 0 and character.Level < Leveling.MaxLevel do
		local need = Leveling.XpToNext(character.Level) - character.Xp
		if remaining >= need then
			remaining -= need
			added += need
			character.Level += 1
			character.Xp = 0
		else
			character.Xp += remaining
			added += remaining
			remaining = 0
		end
	end
	if remaining > 0 and type(ProgressionService.OverflowXp) == "function" then
		-- reached the cap with XP to spare: the rest starts the Paragon bar (ParagonService)
		local ok, taken = pcall(ProgressionService.OverflowXp :: any, player, remaining)
		added += if ok and type(taken) == "number" then math.floor(taken) else 0
	end
	OnlineNet.Fire(player, "XpGain", { Amount = added, Position = if typeof(position) == "Vector3" then position else nil })
	local leveled = character.Level > startLevel
	afterChange(player, leveled)
	if leveled then
		ProgressionService.LevelChanged:Fire(player, character.Level)
		-- GearStatService re-applies on LevelChanged; its sheet may lag this event by a frame, so it re-sends Character.
		OnlineNet.Fire(player, "LevelUp", { Level = character.Level, Stats = statsFor(player, character.Level) })
		OnlineNet.Toast(player, `Level {character.Level}!`, "Level")
	end
	return added
end

function ProgressionService.SetLevel(player: Player, level: number)
	local character = activeCharacter(player)
	if not character or not OnlineNet.IsNumber(level) then
		return
	end
	local clamped = Leveling.ClampLevel(level)
	if clamped == character.Level then
		return
	end
	character.Level = clamped
	character.Xp = 0
	afterChange(player, true)
	ProgressionService.LevelChanged:Fire(player, clamped)
	OnlineNet.Fire(player, "LevelUp", { Level = clamped, Stats = statsFor(player, clamped) })
end

local function rootPosition(model: Model): Vector3?
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

-- Grouping pays: +PARTY_XP_BONUS of the kill's XP per other party member who shares the kill (up to +30% in a full
-- party of 4).
local PARTY_XP_BONUS = 0.1
local function partyBonus(player: Player, set: { [Player]: boolean }): number
	local partyId = player:GetAttribute("PartyId")
	if typeof(partyId) ~= "string" or partyId == "" then
		return 1
	end
	local mates = 0
	for other in set do
		if other ~= player and other:GetAttribute("PartyId") == partyId then
			mates += 1
		end
	end
	return 1 + PARTY_XP_BONUS * math.min(mates, 3)
end

local function onMobDied(model: Model, killer: Model?, mobId: string?)
	if typeof(model) ~= "Instance" then
		return
	end
	local set = tags[model] or {}
	tags[model] = nil
	local killerPlayer = playerOf(killer)
	if killerPlayer then
		set[killerPlayer] = true
	end
	if next(set) == nil then
		return
	end
	-- wave 3 (PartyService): party members near the mob share the kill
	local party = getPartyService()
	if party and type(party.ExpandCredit) == "function" then
		pcall(party.ExpandCredit, set, model)
	end
	local cost = Leveling.MobCost(if typeof(mobId) == "string" then mobId else model:GetAttribute("MobId"))
	local mobLevel = model:GetAttribute("MobLevel")
	local elite = model:GetAttribute("Elite")
	local opts = {
		Elite = elite ~= nil and elite ~= false and elite ~= "",
		Boss = model:GetAttribute("Boss") == true,
		Summoned = model:GetAttribute("MobSummoned") == true,
	}
	local position = rootPosition(model)
	for player in set do
		if player.Parent == Players and player:GetAttribute("InWorld") == true then
			local character = activeCharacter(player)
			if character then
				local level = if typeof(mobLevel) == "number" then mobLevel else character.Level
				local xp = Leveling.MobXp(cost, level, character.Level, opts) * partyBonus(player, set)
				ProgressionService.AddXp(player, xp, position)
			end
		end
	end
end

-- Level-difference danger (see the header). Runs among the other DamageFilters; a pure multiplier.
local glanceRng = Random.new()

local function heroLevelOf(model: Model): number?
	local player = Players:GetPlayerFromCharacter(model)
	local run = player and player:GetAttribute("InOnlineRun")
	if not player or not (player:GetAttribute("InWorld") == true or (run ~= nil and run ~= false and run ~= "")) then
		return nil
	end
	local level = player:GetAttribute("OnlineLevel")
	return if typeof(level) == "number" then level else nil
end

local function mobLevelOf(model: Model?): number?
	if typeof(model) ~= "Instance" or model:GetAttribute("IsMob") ~= true then
		return nil
	end
	local level = model:GetAttribute("MobLevel")
	return if typeof(level) == "number" then level else nil
end

local function levelDiffFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	if amount <= 0 or typeof(source) ~= "Instance" or source == target then
		return amount
	end
	-- mob -> hero: Red / Skull mobs hit harder
	local mobLevel = mobLevelOf(source)
	if mobLevel then
		local heroLevel = heroLevelOf(target)
		if heroLevel then
			return amount * Leveling.LevelDiffDamage(mobLevel, heroLevel)
		end
		return amount
	end
	-- hero (or their summon) -> mob: hits on Red / Skull mobs may glance
	local targetLevel = mobLevelOf(target)
	if targetLevel then
		local player = playerOf(source)
		local character = player and player.Character
		local heroLevel = character and heroLevelOf(character)
		if heroLevel then
			local chance = Leveling.GlanceChance(targetLevel, heroLevel)
			if chance > 0 and glanceRng:NextNumber() < chance then
				return amount * Leveling.GlanceMult
			end
		end
	end
	return amount
end

local function onDebugAddXp(player: Player, n: any)
	if not OnlineNet.IsStudio or not OnlineNet.IsNumber(n, 1, MAX_DEBUG_XP) then
		return
	end
	if not activeCharacter(player) then
		OnlineNet.Toast(player, "Enter the world with a character first.", "Warn")
		return
	end
	ProgressionService.AddXp(player, n)
end

function ProgressionService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()
	OnlineNet.On("DebugAddXp", onDebugAddXp)

	local combat = getCombatService()
	if combat and type(combat.DamagedListeners) == "table" then
		table.insert(combat.DamagedListeners, onDamaged)
	else
		warn("[ProgressionService] CombatService.DamagedListeners unavailable; only killers get XP.")
	end
	if combat and type(combat.DamageFilters) == "table" then
		table.insert(combat.DamageFilters, levelDiffFilter)
	end
	local mobs = getMobService()
	if mobs and mobs.Died and type(mobs.Died.Connect) == "function" then
		mobs.Died:Connect(onMobDied)
	else
		warn("[ProgressionService] MobService.Died unavailable; kills award no XP this session.")
	end
	Players.PlayerRemoving:Connect(function(player)
		for _, set in tags do
			set[player] = nil
		end
	end)
end

return ProgressionService
