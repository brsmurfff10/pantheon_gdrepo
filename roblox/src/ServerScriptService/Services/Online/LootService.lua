-- Pantheon Online loot (roblox/ONLINE.md "LootService"): per-player, instanced drops from world mobs, the ground loot
-- table, pickups and gold piles. Server only; clients see their own loot through OnlineEvent "LootDrop" / "LootGone"
-- (Controllers/Online/LootController draws it) and never anyone else's.
--
-- Tagging: a CombatService.DamagedListeners hook records every player who damaged a mob (directly, or through a
-- summon whose "SummonOwner" ObjectValue points at their character). When MobService.Died fires for a world mob
-- (attribute World, or any IsMob without a RunId: Trials mobs never drop items), every tagged player (and the
-- killer's) who is still here and has the attribute InWorld gets their own rolls:
--   normal mob   one item roll at LootDropChance, one gold pile at LootGoldChance
--   elite        LootEliteDrops guaranteed items (the first at least Magic) + the normal roll; 2 gold piles x2
--   boss         LootBossDrops guaranteed items (the first at least Rare) + the normal roll; 4 gold piles x3
--   summoned     (attribute MobSummoned) a quarter of the normal item chance, no gold
-- Item level = the mob's MobLevel attribute (the player's level when missing); ItemService.RollDrop adds the elite /
-- boss bonuses and the player's MagicFind (GearStatService.GetStats). Gold = LootGoldBase x Power(level) x 0.6-1.4,
-- x (1 + GoldFind).
--
-- Echoes and runes (wave 2, LoadoutService): after the item and gold rolls, LoadoutService.RollDrops(player, { Elite,
-- Boss, Summoned, Level }) may add ground loot of Kind "Echo" (an ability unlock; AbilityId) or "Rune" (RuneId, Count).
-- They are not bag items: Pickup hands them to LoadoutService.Grant (an Echo of a known ability becomes Essence).
--
-- Healing potions: Professions.PotionDrop (a small chance per kill, likelier from elites, two from a boss; the tier by
-- the mob's level) drop as ground loot of Kind "Potion" (ConsumableId, Count) into ProfessionService's bag; they are
-- picked up by walking over them, like gold.
--
-- Ground loot: { Id, Owner, Kind = "Item"|"Gold"|"Echo"|"Rune"|"Potion", Item?, Amount?, AbilityId?, RuneId?,
-- ConsumableId?, Count?, Position,
-- Expires } kept here for
-- Config.Online.LootExpire seconds (oldest dropped past LootMaxPerPlayer). Gold within Config.Online.GoldAutoPickup
-- studs of its owner is picked up on a low-rate Heartbeat check. Leaving the world or the game clears a player's
-- loot.
--
-- OnlineAction handled: ("Pickup", lootId): the owner only, within Config.Online.PickupRange studs (planar, +2 slack);
-- items go to InventoryService.Give (false: the bag is full; the item stays on the ground and a "Warn" Toast says so),
-- gold to InventoryService.AddGold. ("GetState"): re-sends the player's ground loot.
-- OnlineEvent fired (owner only): "LootDrop" { Id, Kind = "Item"|"Gold"|"Echo"|"Rune", Item? (Item), Amount? (Gold),
-- AbilityId? (Echo: a Codex / AbilityDefinitions id), RuneId? + Count? (Rune: a Shared/Online/Runes id), Position },
-- "LootGone" { Id }, "Toast".
--
-- Pantheon Online dungeon runs (DungeonGateService / TrialService.StartOnlineRun): their mobs carry the attribute
-- OnlineRun and drop like world mobs for tagged players with the attribute InOnlineRun in that run (TrialRunId = the
-- mob's RunId).
--
-- API: LootService.Drop(player, kind, payload, position) -> id (also for quest rewards / debug; payload: an Item,
--      a gold amount, an Echo's ability id or { AbilityId }, a rune { RuneId, Count? } or its id),
--      LootService.DropEcho(player, position, opts?) -> id? (opts.AbilityId, else rolled; opts.Boss), LootService.Get(id),
--      LootService.ClearPlayer(player), LootService.Start().
--      LootService.DropListeners: array of fn(player, view) called (pcall'd) for every drop (view = the LootDrop data).
--      LootService.CollectNear(player, position, radius, kinds) -> { Vector3 }: companions' auto-loot (PetService).
--      LootService.CollectAll(player) -> { Item }: gives the player all their ground loot now (items that don't fit the
--      bag stay on the ground); returns the items given (DungeonGateService at a dungeon run's end).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local StatSheet = require(ReplicatedStorage.Shared.Online.StatSheet)
local ItemNames = require(ReplicatedStorage.Shared.Online.ItemNames)
local Leveling = require(ReplicatedStorage.Shared.Online.Leveling)
local Classes = require(ReplicatedStorage.Shared.Online.Classes)
local Professions = require(ReplicatedStorage.Shared.Online.Professions)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)

local LootService = {}

local online = (Config :: any).Online or {}
local function num(key: string, fallback: number): number
	local value = online[key]
	return if type(value) == "number" then value else fallback
end
local EXPIRE = num("LootExpire", 120)
local PICKUP_RANGE = num("PickupRange", 14)
local GOLD_AUTO = num("GoldAutoPickup", 6)
local DROP_CHANCE = num("LootDropChance", 0.16)
local ELITE_DROPS = num("LootEliteDrops", 2)
local BOSS_DROPS = num("LootBossDrops", 4)
local GOLD_CHANCE = num("LootGoldChance", 0.45)
local GOLD_BASE = num("LootGoldBase", 3)
local MAX_PER_PLAYER = num("LootMaxPerPlayer", 80)
local TICK = 0.25 -- seconds between expiry / gold checks
local PICKUP_SLACK = 2

-- Lazy, pcall'd requires (warn once): the other Online services may be missing or failing.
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
			warn(`[LootService] optional module {path} unavailable: {result}`)
		end
		return cached or nil
	end
end
local getNet = lazy("Online/OnlineNet")
local getItems = lazy("Online/ItemService")
local getInventory = lazy("Online/InventoryService")
local getProfile = lazy("Online/ProfileService")
local getGear = lazy("Online/GearStatService")
local getMobs = lazy("Trials/MobService")
local getLoadout = lazy("Online/LoadoutService")
local getCraft = lazy("Online/CraftService") -- set pieces (ONLINE.md "Section 3")
local getProfessions = lazy("Online/ProfessionService") -- dropped healing potions

type Loot = {
	Id: string,
	Owner: Player,
	Kind: string,
	Item: any?,
	Amount: number?,
	AbilityId: string?,
	RuneId: string?,
	ConsumableId: string?,
	Count: number?,
	Position: Vector3,
	Expires: number,
	Born: number,
}

LootService.DropListeners = {} :: { (Player, any) -> () }

local loot: { [string]: Loot } = {}
local counts: { [Player]: number } = {}
local nextId = 0
local rng = Random.new()
-- mob Model -> { [Player] = true }; weak keys so mobs removed without dying don't leak
local tags: { [Model]: { [Player]: boolean } } = setmetatable({}, { __mode = "k" }) :: any

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function fire(player: Player, kind: string, data: any)
	call(getNet(), "Fire", player, kind, data)
end

local function toast(player: Player, text: string, kind: string)
	fire(player, "Toast", { Text = text, Kind = kind })
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function publicView(entry: Loot)
	return {
		Id = entry.Id,
		Kind = entry.Kind,
		Item = entry.Item,
		Amount = entry.Amount,
		AbilityId = entry.AbilityId,
		RuneId = entry.RuneId,
		ConsumableId = entry.ConsumableId,
		Count = entry.Count,
		Position = entry.Position,
	}
end

local function remove(id: string, announce: boolean)
	local entry = loot[id]
	if not entry then
		return
	end
	loot[id] = nil
	counts[entry.Owner] = math.max((counts[entry.Owner] or 1) - 1, 0)
	if announce and entry.Owner.Parent == Players then
		fire(entry.Owner, "LootGone", { Id = id })
	end
end

local function oldestOf(player: Player): string?
	local best, bornAt = nil, math.huge
	for id, entry in loot do
		if entry.Owner == player and entry.Born < bornAt then
			best, bornAt = id, entry.Born
		end
	end
	return best
end

-- A dropped healing potion into the owner's consumable bag.
local function collectPotion(entry: Loot): boolean
	local ok, given = call(getProfessions(), "GiveConsumable", entry.Owner, entry.ConsumableId, entry.Count or 1)
	return ok and given == true
end

-- Puts loot on the ground for `player` only. kind "Item" (payload: an Item from ItemService) or "Gold" (payload: an
-- amount). Returns the loot id.
function LootService.Drop(player: Player, kind: string, payload: any, position: Vector3): string?
	if player.Parent ~= Players then
		return nil
	end
	if (counts[player] or 0) >= MAX_PER_PLAYER then
		local oldest = oldestOf(player)
		if oldest then
			remove(oldest, true)
		end
	end
	nextId += 1
	local t = os.clock()
	local entry: Loot = {
		Id = "L" .. nextId,
		Owner = player,
		Kind = kind,
		Item = if kind == "Item" then payload else nil,
		Amount = if kind == "Gold" then math.max(math.floor(tonumber(payload) or 0), 1) else nil,
		AbilityId = if kind == "Echo" then (if type(payload) == "table" then payload.AbilityId else payload) else nil,
		RuneId = if kind == "Rune" then (if type(payload) == "table" then payload.RuneId else payload) else nil,
		ConsumableId = if kind == "Potion" then (if type(payload) == "table" then payload.ConsumableId else payload) else nil,
		Count = if kind == "Rune" or kind == "Potion" then math.max(math.floor(tonumber(type(payload) == "table" and payload.Count) or 1), 1) else nil,
		Position = position,
		Expires = t + EXPIRE,
		Born = t,
	}
	loot[entry.Id] = entry
	counts[player] = (counts[player] or 0) + 1
	fire(player, "LootDrop", publicView(entry))
	for _, listener in LootService.DropListeners do
		local ok, err = pcall(listener, player, publicView(entry))
		if not ok then
			warn(`[LootService] drop listener failed: {err}`)
		end
	end
	return entry.Id
end

-- An Echo on the ground for `player` (dungeon / quest bosses): opts.AbilityId, else one rolled by LoadoutService
-- (opts.Boss: ultimates likelier). Returns the loot id, or nil when there is no Echo to drop.
function LootService.DropEcho(player: Player, position: Vector3, opts: any?): string?
	local abilityId = type(opts) == "table" and type(opts.AbilityId) == "string" and opts.AbilityId or nil
	if not abilityId then
		local ok, rolled = call(getLoadout(), "RollEcho", player, type(opts) ~= "table" or opts.Boss ~= false)
		abilityId = if ok and type(rolled) == "string" then rolled else nil
	end
	if not abilityId or typeof(position) ~= "Vector3" then
		return nil
	end
	return LootService.Drop(player, "Echo", { AbilityId = abilityId }, position)
end

function LootService.Get(id: string): Loot?
	return loot[id]
end

function LootService.ClearPlayer(player: Player)
	local announce = player.Parent == Players
	for id, entry in loot do
		if entry.Owner == player then
			remove(id, announce)
		end
	end
	counts[player] = nil
end

-- Gives `player` every piece of their ground loot now (gold to their purse, items to the bag while it has room; what
-- doesn't fit stays on the ground). Returns the items given. (DungeonGateService: unclaimed dungeon spoils.)
function LootService.CollectAll(player: Player): { any }
	local given = {}
	local inventory = getInventory()
	if not inventory or player.Parent ~= Players then
		return given
	end
	for id, entry in loot do
		if entry.Owner ~= player then
			continue
		end
		if entry.Kind == "Gold" then
			local ok, added = call(inventory, "AddGold", player, entry.Amount or 0)
			if ok and added == true then
				remove(id, true)
			end
		elseif entry.Kind == "Potion" then
			if collectPotion(entry) then
				remove(id, true)
			end
		elseif entry.Kind == "Echo" or entry.Kind == "Rune" then
			local ok, granted = call(getLoadout(), "Grant", player, entry.Kind, { AbilityId = entry.AbilityId, RuneId = entry.RuneId, Count = entry.Count })
			if ok and granted == true then
				remove(id, true)
			end
		else
			local ok, accepted = call(inventory, "Give", player, entry.Item)
			if ok and accepted == true then
				table.insert(given, entry.Item)
				remove(id, true)
			end
		end
	end
	return given
end

----------------------------------------------------------------------------------------------------
-- Drops
----------------------------------------------------------------------------------------------------

local function playerOfSource(source: Model?): Player?
	if source == nil then
		return nil
	end
	local combatant = CombatService.Get(source)
	if combatant and combatant.Player then
		return combatant.Player
	end
	local owner = source:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return Players:GetPlayerFromCharacter(owner.Value)
	end
	return nil
end

local function onDamaged(target: Model, amount: number, source: Model?)
	if amount <= 0 or target:GetAttribute("IsMob") ~= true then
		return
	end
	local player = playerOfSource(source)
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

local function isWorldMob(model: Model, runId: any): boolean
	if model:GetAttribute("World") == true or model:GetAttribute("OnlineRun") == true then
		return true -- OnlineRun: a Pantheon Online dungeon run's mob (header)
	end
	return runId == nil and model:GetAttribute("RunId") == nil and model:GetAttribute("IsMob") == true
end

local function scatter(center: Vector3): Vector3
	local angle = rng:NextNumber() * math.pi * 2
	local radius = 2 + rng:NextNumber() * 3.5
	return center + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
end

local function levelOf(player: Player): number
	local ok, character = call(getProfile(), "Active", player)
	if ok and type(character) == "table" and type(character.Level) == "number" then
		return character.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function statsOf(player: Player): { [string]: number }
	local ok, stats = call(getGear(), "GetStats", player)
	return if ok and type(stats) == "table" then stats else {}
end

local function rollFor(player: Player, model: Model, center: Vector3)
	local items = getItems()
	local mobLevel = model:GetAttribute("MobLevel")
	local level = if type(mobLevel) == "number" then mobLevel else levelOf(player)
	local elite = model:GetAttribute("Elite") ~= nil
	local boss = model:GetAttribute("Boss") == true
	local summoned = model:GetAttribute("MobSummoned") ~= nil
	local stats = statsOf(player)
	-- class legendaries drop for the hero's class (the body is cosmetic): Legendaries take a class id here
	local okHero, hero = call(getProfile(), "Active", player)
	local championId = (if okHero and type(hero) == "table" then Classes.Of(hero) else nil) or player:GetAttribute("ChampionId")
	local base = {
		MagicFind = stats.MagicFind or 0,
		Elite = elite,
		Boss = boss,
		ChampionId = if type(championId) == "string" then championId else nil,
	}

	-- items
	local rolls: { string? } = {} -- MinRarity per guaranteed roll
	if boss then
		for i = 1, BOSS_DROPS do
			table.insert(rolls, if i == 1 then "Rare" else false :: any)
		end
	elseif elite then
		-- EliteService: each Online affix past the first adds a drop and magic find; 3 affixes guarantee a Rare
		local affixes = tonumber(model:GetAttribute("EliteAffixCount")) or 1
		local extra = math.clamp(math.floor(affixes) - 1, 0, 2)
		base.MagicFind += extra * 0.25
		for i = 1, ELITE_DROPS + extra do
			table.insert(rolls, if i == 1 then (if extra >= 2 then "Rare" else "Magic") else false :: any)
		end
	end
	local chance = if summoned then DROP_CHANCE * 0.25 else DROP_CHANCE
	if rng:NextNumber() < chance then
		table.insert(rolls, false :: any)
	end
	-- wave 4 (regions and scaling): Grey world mobs (5+ levels under the hero) drop no gear; gold, echoes and runes stay
	if model:GetAttribute("World") == true and type(mobLevel) == "number" and not Leveling.DropsGear(mobLevel, levelOf(player)) then
		rolls = {}
	end
	if items and #rolls > 0 then
		for _, minRarity in rolls do
			local opts = table.clone(base)
			opts.MinRarity = if minRarity then minRarity else nil
			local ok, item = call(items, "RollDrop", level, opts)
			if ok and item then
				LootService.Drop(player, "Item", item, scatter(center))
				if item.Rarity == "Legendary" or item.Rarity == "Mythic" then
					toast(player, `{ItemNames.Get(item)} dropped!`, "Loot")
				end
			end
		end
		-- set pieces: their own roll on elites and bosses (CraftService.RollSetDrop, ItemSets.DropChance)
		if elite or boss then
			local okSet, setItem = call(getCraft(), "RollSetDrop", player, level, { Boss = boss, Elite = elite })
			if okSet and type(setItem) == "table" then
				LootService.Drop(player, "Item", setItem, scatter(center))
				toast(player, `{ItemNames.Get(setItem)} dropped!`, "Loot")
			end
		end
	end

	-- Echoes and runes (LoadoutService decides; guarded so a failure there never stops item / gold loot)
	if not summoned then
		local ok, drops = call(getLoadout(), "RollDrops", player, { Elite = elite, Boss = boss, Summoned = summoned, Level = level })
		if ok and type(drops) == "table" then
			for _, drop in drops do
				if type(drop) == "table" and (drop.Kind == "Echo" or drop.Kind == "Rune") then
					LootService.Drop(player, drop.Kind, drop, scatter(center))
				end
			end
		end
	end

	-- healing potions (Professions.PotionDrop)
	if not summoned then
		local drop = Professions.PotionDrop
		local chance = if boss then drop.Boss elseif elite then drop.Elite else drop.Chance
		if rng:NextNumber() < chance then
			local id = Professions.PotionForLevel(level)
			for _ = 1, if boss then 2 else 1 do
				LootService.Drop(player, "Potion", { ConsumableId = id, Count = 1 }, scatter(center))
			end
		end
	end

	-- gold
	if summoned then
		return
	end
	local piles, mult = 0, 1
	if boss then
		piles, mult = 4, 3
	elseif elite then
		piles, mult = 2, 2
	elseif rng:NextNumber() < GOLD_CHANCE then
		piles = 1
	end
	for _ = 1, piles do
		local amount = GOLD_BASE * StatSheet.Power(level) * (0.6 + rng:NextNumber() * 0.8) * mult * (1 + (stats.GoldFind or 0) + (tonumber(player:GetAttribute("GuildGoldFind")) or 0) + (tonumber(player:GetAttribute("PatronGoldFind")) or 0) + (tonumber(player:GetAttribute("WarGoldFind")) or 0)) -- + guild perk (GuildService), Mammon's Greed (PatronPassives), the Faction War's weekly victors (FactionService)
		LootService.Drop(player, "Gold", math.max(math.round(amount), 1), scatter(center))
	end
end

local function onMobDied(model: Model, killer: Model?, _mobId: string?, runId: string?)
	if typeof(model) ~= "Instance" or not isWorldMob(model, runId) then
		return
	end
	local set = tags[model] or {}
	tags[model] = nil
	local killerPlayer = playerOfSource(killer)
	if killerPlayer then
		set[killerPlayer] = true
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return
	end
	local center = root.Position - Vector3.new(0, root.Size.Y / 2, 0) -- on the floor under the mob
	for player in set do
		local inRun = player:GetAttribute("InOnlineRun") == true and model:GetAttribute("OnlineRun") == true
			and player:GetAttribute("TrialRunId") == model:GetAttribute("RunId")
		if player.Parent == Players and (player:GetAttribute("InWorld") == true or inRun) then
			local ok, err = pcall(rollFor, player, model, center)
			if not ok then
				warn(`[LootService] loot roll failed for {player.Name}: {err}`)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Pickup
----------------------------------------------------------------------------------------------------

local function collectGold(entry: Loot): boolean
	local ok, added = call(getInventory(), "AddGold", entry.Owner, entry.Amount or 0)
	return ok and added == true
end

local function onPickup(player: Player, lootId: any)
	if type(lootId) ~= "string" or #lootId > 32 then
		return
	end
	local entry = loot[lootId]
	if not entry or entry.Owner ~= player then
		return
	end
	local root = rootOf(player)
	if not root or flatDistance(root.Position, entry.Position) > PICKUP_RANGE + PICKUP_SLACK then
		return
	end
	if entry.Kind == "Gold" then
		if collectGold(entry) then
			remove(lootId, true)
		end
		return
	end
	if entry.Kind == "Potion" then
		if collectPotion(entry) then
			remove(lootId, true)
		end
		return
	end
	if entry.Kind == "Echo" or entry.Kind == "Rune" then
		local ok, granted = call(getLoadout(), "Grant", player, entry.Kind, { AbilityId = entry.AbilityId, RuneId = entry.RuneId, Count = entry.Count })
		if ok and granted == true then
			remove(lootId, true)
		end
		return
	end
	local inventory = getInventory()
	if not inventory then
		return
	end
	local ok, given = call(inventory, "Give", player, entry.Item)
	if ok and given == true then
		remove(lootId, true)
	else
		toast(player, "Your bag is full.", "Warn")
	end
end

-- Companions (Online/PetService, ONLINE.md "Mounts and Companions"): takes `player`'s own ground loot of the given
-- kinds ({ Gold = true, Item = true, Rune = true, Echo = true }) within `radius` studs (planar) of `position`, exactly
-- as a pickup would (items that don't fit the bag stay). Returns the positions of what was taken (for the
-- companion's fetch animation).
function LootService.CollectNear(player: Player, position: Vector3, radius: number, kinds: { [string]: boolean }): { Vector3 }
	local taken: { Vector3 } = {}
	if player.Parent ~= Players or typeof(position) ~= "Vector3" or type(kinds) ~= "table" then
		return taken
	end
	for id, entry in loot do
		if entry.Owner ~= player or not kinds[entry.Kind] or flatDistance(position, entry.Position) > radius then
			continue
		end
		local ok, done = false, false
		if entry.Kind == "Gold" then
			ok, done = true, collectGold(entry)
		elseif entry.Kind == "Potion" then
			ok, done = true, collectPotion(entry)
		elseif entry.Kind == "Echo" or entry.Kind == "Rune" then
			ok, done = call(getLoadout(), "Grant", player, entry.Kind, { AbilityId = entry.AbilityId, RuneId = entry.RuneId, Count = entry.Count })
		else
			ok, done = call(getInventory(), "Give", player, entry.Item)
		end
		if ok and done == true then
			table.insert(taken, entry.Position)
			remove(id, true)
		end
		if #taken >= 6 then
			break
		end
	end
	return taken
end

local function tick()
	local t = os.clock()
	local roots: { [Player]: BasePart | false } = {}
	for id, entry in loot do
		if t >= entry.Expires or entry.Owner.Parent ~= Players then
			remove(id, true)
		elseif (entry.Kind == "Gold" and entry.Owner:GetAttribute("Pref_AutoLootGold") ~= false) or entry.Kind == "Potion" then -- settings: Auto-loot Gold; potions always
			local root = roots[entry.Owner]
			if root == nil then
				root = rootOf(entry.Owner) or false
				roots[entry.Owner] = root
			end
			if root and flatDistance((root :: BasePart).Position, entry.Position) <= GOLD_AUTO
				and (if entry.Kind == "Gold" then collectGold(entry) else collectPotion(entry)) then
				remove(id, true)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local started = false
function LootService.Start()
	if started then
		return
	end
	started = true
	if RunService:IsStudio() then
		-- Studio: game.ServerStorage.DebugCommand:Invoke("DropLoot", playerName?, count?) drops real items around you
		local okTraining, training = pcall(require, Services.TrainingService)
		if okTraining and type(training) == "table" and training.RegisterDebugCommand then
			training.RegisterDebugCommand("DropLoot", function(playerName: string?, count: number?)
				local player = if playerName then Players:FindFirstChild(playerName) else Players:GetPlayers()[1]
				local root = player and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
				local items = getItems()
				if not root or not items then
					return "no hero in the world"
				end
				local dropped = 0
				for i = 1, math.clamp(count or 3, 1, 12) do
					local item = items.RollDrop(math.max(1, tonumber(player:GetAttribute("Level")) or 1))
					local angle = i * 2.1
					if item and LootService.Drop(player, "Item", item, (root :: BasePart).Position + Vector3.new(math.cos(angle) * 5, 0, math.sin(angle) * 5)) then
						dropped += 1
					end
				end
				return `dropped {dropped} items`
			end)
			-- DebugCommand:Invoke("DropPotion", playerName?, consumableId?) drops a healing potion 10 studs away
			training.RegisterDebugCommand("DropPotion", function(playerName: string?, consumableId: string?)
				local player = if playerName then Players:FindFirstChild(playerName) else Players:GetPlayers()[1]
				local root = player and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
				if not root then
					return "no hero in the world"
				end
				local id = if consumableId and Professions.Consumable(consumableId) then consumableId else "potion_heal"
				return LootService.Drop(player :: Player, "Potion", { ConsumableId = id, Count = 1 }, (root :: BasePart).Position + Vector3.new(10, -2.5, 0))
			end)
		end
	end
	table.insert(CombatService.DamagedListeners, onDamaged)
	local mobs = getMobs()
	if mobs and type(mobs.Died) == "table" and type(mobs.Died.Connect) == "function" then
		mobs.Died:Connect(onMobDied)
	else
		warn("[LootService] MobService.Died unavailable; world mobs drop nothing.")
	end
	local net = getNet()
	if net and type(net.On) == "function" then
		net.On("Pickup", onPickup)
		net.On("GetState", function(player: Player)
			for _, entry in loot do
				if entry.Owner == player then
					fire(player, "LootDrop", publicView(entry))
				end
			end
		end)
	end
	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			if player:GetAttribute("InWorld") ~= true then
				LootService.ClearPlayer(player)
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(LootService.ClearPlayer)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < TICK then
			return
		end
		acc = 0
		if next(loot) ~= nil then
			tick()
		end
	end)
end

return LootService
