-- Pantheon Online gear stats (roblox/ONLINE.md "GearStatService"): builds each player's stat sheet from the active
-- character's equipment (Shared/Online/StatSheet) and applies it to their in-world character (player attribute
-- InWorld, or InOnlineRun: a Pantheon Online dungeon run, DungeonGateService / TrialService). Players outside the
-- world (lobby, arena, menu Trials) are never touched: no sheet is applied, every hook below returns at once
-- for their characters, and their BoonService gear layer is cleared.
--
-- Level power is applied once, multiplicatively: Power = Leveling.Power(level) (StatSheet.Power falls back to
-- 1 + 0.07 * (level - 1)) multiplies the champion's health and every hit the character deals. The sheet itself
-- (GetStats) is the gear part only, with base crit added and caps applied; the Character event carries Power beside
-- it. (Leveling.LevelStats' additive form is not used: gear % would shrink to nothing at high level.)
--
-- How each stat lands on the character:
--   MaxHealth, MaxHealthPct   BaseMaxHealth = champion MaxHealth x Power x (1 + MaxHealthPct) + MaxHealth; MaxHealth
--                             (with any wounds) and Health keep their ratios
--   Damage, DamageVsElites, DamageVsBosses, CritChance, CritDamage
--                             CombatService.DamageFilters (outgoing): x Power x (1 + Damage [+ VsElites on Elite
--                             mobs, + VsBosses on bosses]) and a crit roll (x (1 + CritDamage), CombatService.HitCrit
--                             so the Damage event carries Crit = true; CritFilters may force it). Proc damage ("Boon_*",
--                             "Patron_*") scales but never crits.
--                             Damage from the player's summons (SummonOwner ObjectValue) counts as theirs.
--   Armor                     DamageFilters (incoming): x 100 / (100 + Armor x ArmorK / Power). Armor is normalised by
--                             the player's level power, so a level-appropriate set keeps the same mitigation.
--   CooldownReduction, MoveSpeed, Lifesteal, Healing, Proc:* / Boon:* grants
--                             BoonService.SetGear (its gear layer: CooldownMult, MoveSpeedMult, Lifesteal, HealingMult
--                             and the boons), so cooldowns go through CooldownService.DurationFilters and move speed
--                             through CharacterStateService.SetBaseMoveSpeed exactly as Trials boons do.
--   GoldFind, MagicFind       read by LootService (GetStats).
--
-- Re-applied on InventoryService.EquipmentChanged, ProgressionService.LevelChanged, ProfileService.ActiveChanged,
-- the InWorld / OnlineLevel attributes changing, and every new character (CharacterService.MatchCharacterReady, with a
-- CharacterAdded fallback). After applying it republishes "Character" (ProfileService.PublishCharacter, which reads
-- GetStats; falls back to firing "Character" { ChampionId, Level, Stats, Power } itself).
--
-- API:
--   GearStatService.GetStats(player) -> sheet          the gear sheet (Finalize'd) of the active character, {} if none
--   GearStatService.Get(player) -> { Stats, Power, Level, ChampionId }?
--   GearStatService.Refresh(player)                    rebuild + apply now
--   GearStatService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local StatSheet = require(ReplicatedStorage.Shared.Online.StatSheet)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local GearStatService = {}
-- fn(player, character?) -> sheet? added to every build (pcall'd); ParagonService registers its boards here, then
-- calls Refresh(player) when they change
GearStatService.ExtraSources = {} :: { (Player, any) -> { [string]: number }? }
-- fn(attacker, target, abilityId?) -> (forceCrit: boolean?, bonusCritDamage: number?), pcall'd, asked on every
-- non-proc gear hit before the crit roll: any forceCrit makes the hit a crit, bonusCritDamage (from a forcing filter)
-- adds to CritDamage. Online/PatronPassives (Oren's Steady Brush, Nyx's Night's Edge).
GearStatService.CritFilters = {} :: { (Model, Model, string?) -> (boolean?, number?) }

local online = (Config :: any).Online or {}
local ARMOR_K = if type(online.ArmorK) == "number" then online.ArmorK else 1

-- Lazy, pcall'd requires (warn once): peers that may be missing or failing.
local warned: { [string]: boolean } = {}
local function lazy(path: string): () -> any
	local cached: any = nil
	return function()
		if cached ~= nil then
			return cached or nil
		end
		local ok, result = pcall(function()
			local node: Instance = Services
			for part in string.gmatch(path, "[^/]+") do
				node = node:FindFirstChild(part) or error(`{path} not found`)
			end
			return require(node :: ModuleScript)
		end)
		cached = if ok and type(result) == "table" then result else false
		if not cached and not warned[path] then
			warned[path] = true
			warn(`[GearStatService] optional module {path} unavailable: {result}`)
		end
		return cached or nil
	end
end
local getNet = lazy("Online/OnlineNet")
local getProfile = lazy("Online/ProfileService")
local getInventory = lazy("Online/InventoryService")
local getProgression = lazy("Online/ProgressionService")
local getBoons = lazy("Trials/BoonService")
local getCharacterService = lazy("CharacterService")

type Applied = { Player: Player, Sheet: { [string]: number }, Power: number }
type Info = { Stats: { [string]: number }, Power: number, Level: number, ChampionId: string? }

-- the characters a sheet is applied to (weak: a removed body drops out)
local applied: { [Model]: Applied } = setmetatable({}, { __mode = "k" }) :: any
local info: { [Player]: Info } = {}
local gearSet: { [Player]: boolean } = {}
local rng = Random.new()

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function activeCharacter(player: Player): any?
	local ok, character = call(getProfile(), "Active", player)
	return if ok and type(character) == "table" then character else nil
end

local function levelOf(player: Player, character: any?): number
	if character and type(character.Level) == "number" then
		return character.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function equipmentOf(player: Player, character: any?): { [string]: any }
	local ok, equipment = call(getInventory(), "GetEquipment", player)
	if ok and type(equipment) == "table" then
		return equipment
	end
	return if character and type(character.Equipment) == "table" then character.Equipment else {}
end

local function build(player: Player): Info
	local character = activeCharacter(player)
	local championId = if character then character.ChampionId else player:GetAttribute("ChampionId")
	local level = levelOf(player, character)
	local sheets = {}
	for _, item in equipmentOf(player, character) do
		if type(item) == "table" then
			-- class legendaries work for the hero's class (the body is cosmetic); Legendaries.CanUse takes a class id
			table.insert(sheets, StatSheet.FromItem(item, (if character then Classes.Of(character) else nil) or championId))
		end
	end
	-- extra sheets from other systems (ParagonService's boards, ...): fn(player, character?) -> sheet?
	for _, source in GearStatService.ExtraSources do
		local ok, extra = pcall(source, player, character)
		if ok and type(extra) == "table" then
			table.insert(sheets, extra)
		end
	end
	return {
		Stats = StatSheet.Finalize(StatSheet.Sum(sheets)),
		Power = StatSheet.Power(level),
		Level = level,
		ChampionId = championId,
	}
end

----------------------------------------------------------------------------------------------------
-- Applying
----------------------------------------------------------------------------------------------------

local function applyHealth(model: Model, championId: string?, sheet: { [string]: number }, power: number)
	local champion = if championId then ChampionDefinitions[championId] else nil
	local classBase = model:GetAttribute("ClassMaxHealth") -- an Online hero: the class decides (PatronService.Attach)
	local base = if type(classBase) == "number" then classBase elseif champion and champion.MaxHealth then champion.MaxHealth else model:GetAttribute("GearBaseHealth")
	if type(base) ~= "number" then
		base = model:GetAttribute("BaseMaxHealth") or 100
		model:SetAttribute("GearBaseHealth", base)
	end
	-- + the run's boon / shop max health (BoonService records what it added in TrialMaxHealthBonus; an Online dungeon
	-- run has both layers), so re-applying gear never drops it
	local runBonus = model:GetAttribute("TrialMaxHealthBonus")
	local target = math.max(math.floor(base * power * (1 + (sheet.MaxHealthPct or 0)) + (sheet.MaxHealth or 0) + (if type(runBonus) == "number" then runBonus else 0) + 0.5), 1)
	local oldBase = model:GetAttribute("BaseMaxHealth") or target
	if oldBase == target then
		return
	end
	local oldMax = model:GetAttribute("MaxHealth") or oldBase
	local health = model:GetAttribute("Health") or oldMax
	local newMax = math.max(math.round(target * oldMax / math.max(oldBase, 1)), 1) -- wounds keep their share
	local newHealth = math.clamp(health / math.max(oldMax, 1) * newMax, if health > 0 then 1 else 0, newMax)
	model:SetAttribute("BaseMaxHealth", target)
	model:SetAttribute("MaxHealth", newMax)
	model:SetAttribute("Health", newHealth)
end

local function gearLayer(sheet: { [string]: number })
	return {
		Boons = StatSheet.Boons(sheet),
		Stats = {
			CooldownMult = sheet.CooldownReduction or 0,
			MoveSpeedMult = sheet.MoveSpeed or 0,
			Lifesteal = sheet.Lifesteal or 0,
			HealingMult = sheet.Healing or 0,
		},
	}
end

local function detach(player: Player)
	for model, entry in applied do
		if entry.Player == player then
			applied[model] = nil
		end
	end
	if gearSet[player] then
		gearSet[player] = nil
		call(getBoons(), "ClearGear", player)
	end
end

local function publish(player: Player, current: Info)
	local profile = getProfile()
	if profile and type(profile.PublishCharacter) == "function" then
		local ok = pcall(profile.PublishCharacter, player)
		if ok then
			return
		end
	end
	call(getNet(), "Fire", player, "Character", {
		ChampionId = current.ChampionId,
		Level = current.Level,
		Stats = current.Stats,
		Power = current.Power,
	})
end

function GearStatService.Refresh(player: Player)
	if player.Parent ~= Players then
		return
	end
	local current = build(player)
	local previous = info[player]
	info[player] = current
	local model = player.Character
	local inWorld = player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true
	if not inWorld or not model or not CombatService.IsAlive(model) or current.ChampionId == nil then
		detach(player)
	else
		for other, entry in applied do
			if entry.Player == player and other ~= model then
				applied[other] = nil
			end
		end
		applied[model] = { Player = player, Sheet = current.Stats, Power = current.Power }
		applyHealth(model, current.ChampionId, current.Stats, current.Power)
		local boons = getBoons()
		if boons and type(boons.SetGear) == "function" then
			local ok, err = pcall(boons.SetGear, player, current.ChampionId, gearLayer(current.Stats))
			if ok then
				gearSet[player] = true
			else
				warn(`[GearStatService] BoonService.SetGear failed: {err}`)
			end
		end
	end
	-- only republish when something a client shows changed (Refresh runs on several overlapping signals)
	local changed = previous == nil or previous.Level ~= current.Level or previous.Power ~= current.Power
	if not changed then
		for key, value in current.Stats do
			if previous.Stats[key] ~= value then
				changed = true
				break
			end
		end
		for key in previous.Stats do
			if current.Stats[key] == nil then
				changed = true
				break
			end
		end
	end
	if changed then
		publish(player, current)
	end
end

function GearStatService.GetStats(player: Player): { [string]: number }
	local current = info[player]
	if not current then
		current = build(player)
	end
	return table.clone(current.Stats)
end

function GearStatService.Get(player: Player): Info?
	return info[player]
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

-- The model a hit is credited to for stats: the source itself, or the character that owns a summon.
local function attacker(source: Model?): Model?
	if source == nil then
		return nil
	end
	if applied[source] then
		return source
	end
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") and applied[owner.Value :: Model] then
		return owner.Value :: Model
	end
	return nil
end

local function filterDamage(target: Model, amount: number, source: Model?, abilityId: string?): number
	if amount <= 0 or next(applied) == nil then
		return amount
	end
	-- incoming: armour
	local defender = applied[target]
	if defender and source ~= target then
		local armor = defender.Sheet.Armor or 0
		if armor > 0 then
			amount *= 100 / (100 + armor * ARMOR_K / math.max(defender.Power, 1))
		end
	end
	-- outgoing: level power, damage, elites / bosses, crits
	local owner = attacker(source)
	local entry = owner and applied[owner]
	if entry and owner ~= target then
		local a, b = CombatService.Get(owner), CombatService.Get(target)
		-- a duel opponent (DuelService) shares team "World" but takes gear damage like any enemy
		if a and b and (a.TeamId ~= b.TeamId or (CombatService.IsHostileOverride ~= nil and CombatService.IsHostileOverride(owner, target))) then
			local sheet = entry.Sheet
			local bonus = sheet.Damage or 0
			if target:GetAttribute("Elite") ~= nil then
				bonus += sheet.DamageVsElites or 0
			end
			if target:GetAttribute("Boss") == true then
				bonus += sheet.DamageVsBosses or 0
			end
			amount *= entry.Power * math.max(1 + bonus, 0)
			local isProc = abilityId ~= nil and (string.sub(abilityId, 1, 5) == "Boon_" or string.sub(abilityId, 1, 7) == "Patron_")
			if not isProc then
				local force, extra = false, 0
				for _, crit in GearStatService.CritFilters do
					local ok, forced, bonusDamage = pcall(crit, owner :: Model, target, abilityId)
					if ok and forced == true then
						force = true
						extra += tonumber(bonusDamage) or 0
					end
				end
				if force or rng:NextNumber() < (sheet.CritChance or 0) then
					amount *= 1 + (sheet.CritDamage or 0) + extra
					CombatService.HitCrit = true
				end
			end
		end
	end
	return amount
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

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
		task.defer(GearStatService.Refresh, player)
	end
end

local function watchPlayer(player: Player)
	player:GetAttributeChangedSignal("InWorld"):Connect(function()
		deferRefresh(player)
	end)
	player:GetAttributeChangedSignal("OnlineLevel"):Connect(function()
		deferRefresh(player)
	end)
	player:GetAttributeChangedSignal("InOnlineRun"):Connect(function()
		deferRefresh(player)
	end)
	player.CharacterAdded:Connect(function(character)
		-- fallback for bodies CharacterService doesn't announce: wait for it to register the combatant
		task.spawn(function()
			for _ = 1, 50 do
				if CombatService.Get(character) or character.Parent == nil then
					break
				end
				task.wait(0.1)
			end
			if player.Character == character then
				GearStatService.Refresh(player)
			end
		end)
	end)
end

local started = false
function GearStatService.Start()
	if started then
		return
	end
	started = true
	table.insert(CombatService.DamageFilters, filterDamage)
	connect(getInventory(), "EquipmentChanged", deferRefresh)
	connect(getProgression(), "LevelChanged", deferRefresh)
	connect(getProfile(), "ActiveChanged", deferRefresh)
	connect(getCharacterService(), "MatchCharacterReady", deferRefresh)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		detach(player)
		info[player] = nil
	end)
end

return GearStatService
