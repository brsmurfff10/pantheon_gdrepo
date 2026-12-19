-- Pantheon Online professions, server core (roblox/ONLINE.md "Gathering, fishing, professions"; data:
-- Shared/Online/Professions, Shared/Online/Fish). Owns the hero's profession data and everything spent or earned
-- with it; GatheringService (herb and ore nodes, town stations) and FishingService (fishing spots, the catch) call in.
--
-- Hero data (ProfileService saves both; validated here once per session):
--   Hero.Materials   = { [materialId] = count }   herbs, ore, gems, seeds, fish (Professions.Materials ids)
--   Hero.Professions = {
--     Skills  = { [skillId] = total xp },             Herbalism, Mining, Fishing, Alchemy, Cooking
--     Journal = { [fishId] = { N = caught, Best = heaviest lb } },
--     Bag     = { [consumableId] = count },           potions, elixirs, meals, lures
--     Buffs   = { Elixir = { Id, Until }?, Meal = { Id, Until }? },   Until = unix time (buffs tick while offline)
--     Daily   = { Day, Fish, Need, Done },            the fishmonger's daily catch request
--     Belt    = { id | "", id | "", id | "" },        the item hotbar's slots 2-4 (slot 1 is always the strongest
--                                                     healing potion); a new elixir / meal / potion type fills an
--                                                     empty slot by itself
--   }
-- Buffs (Professions.Consumables): Damage / Guard land through CombatService.DamageFilters (only for in-world
-- players: InWorld or InOnlineRun), Regen heals every 2 s, ProfXp / FishLuck / GatherSpeed are read by the services.
-- Potions: heal a fraction of max health, one shared cooldown (Professions.PotionCooldown).
-- Stations: GatheringService registers every Alchemy Table / Cooking Fire it raises (RegisterStation); crafting needs
-- one of the recipe's kind within Professions.StationRange studs.
-- The fishmonger (NPC "Fishmonger" in Npcs.lua, Helios' Rest): buys fish, sells lures, hands out the daily catch;
-- every fishmonger action needs the player within Npcs.ShopRange of that NPC.
--
-- OnlineAction handled: GetState / ProfGetState (re-sends "Professions"), ProfCraft(recipeId, times?),
--   ProfUse(consumableId), ProfQuickPotion(), ProfBeltSet(slot 2-4, consumableId | nil), ProfBeltUse(slot 2-4),
--   FishSell(fishId | "all", count?), FishDaily(), FishBuyLure(count).
-- OnlineEvent fired:
--   "Professions" { Skills = { [id] = { Level, Xp, Need, Total } }, Materials = { [id] = n }, Bag = { [id] = n },
--                   Journal = { [fishId] = { N, Best } }, Buffs = { { Slot, Id, Left } }, PotionIn (s, 0 = ready),
--                   Belt = { S2 = id?, S3 = id?, S4 = id? },
--                   Daily = { Fish, Need, Have, Done, Gold, Xp } }   (debounced; whole state)
--   "ProfLevel" { Skill, Level }          a profession levelled up
--   "ProfCrafted" { Recipe, Output, Count }
--   "ProfUsed" { Id, Kind }               a consumable was used (the client plays the drink / eat effect)
--   "Toast"
-- API (server):
--   ProfessionService.Level(player, skillId) -> number         ProfessionService.Count(player, materialId) -> number
--   ProfessionService.AddXp(player, skillId, amount) -> number  (after the ProfXp buff; toasts level-ups)
--   ProfessionService.Give(player, materialId, n) -> boolean    ProfessionService.Take(player, { [id] = n }) -> boolean
--   ProfessionService.GetMaterials(player) -> { [id] = n } (a copy)   (CraftService hook: ore and gems for the forge)
--   ProfessionService.GiveConsumable(player, id, n) -> boolean
--   ProfessionService.BuffValue(player, stat) -> number (summed, capped)
--   ProfessionService.RecordFish(player, fishId, weight) -> (isNew, isRecord)
--   ProfessionService.RegisterStation(zoneId, kind, position)   ProfessionService.NearStation(player, kind) -> boolean
--   ProfessionService.InWorld(player) -> boolean                ProfessionService.Root(player) -> BasePart?
--   ProfessionService.Publish(player)                           (debounced)
--   ProfessionService.Damaged                                   Signal (player): their character took damage
-- Debug (TrainingService.RegisterDebugCommand, Studio's ServerStorage.DebugCommand):
--   GiveProfMaterials(materialId | "all" | "herbs" | "ores" | "fish", count?, playerName?)   (not "GiveMaterials":
--   CraftService owns that name for forge shards)
--   SetProfession(skillId, level, playerName?)       GiveConsumable(consumableId | "all", count?, playerName?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Professions = require(ReplicatedStorage.Shared.Online.Professions)
local Fish = require(ReplicatedStorage.Shared.Online.Fish)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local OnlineNet = require(script.Parent.OnlineNet)

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getAchievements = OnlineNet.Lazy("Online/AchievementService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getTraining = OnlineNet.Lazy("TrainingService")

local ProfessionService = {}
ProfessionService.Damaged = Signal.new() -- (player)

local FISHMONGER = "Fishmonger"
local FISHMONGER_RANGE = 24
local PUBLISH_DELAY = 0.15
local REGEN_TICK = 2
local MAX_CRAFT = 20
local MAX_JOURNAL = 400
local BUFF_SLOTS = { Elixir = true, Meal = true }
local BELT_SLOTS = 3 -- hotbar slots 2-4 (Belt[1..3]); slot 1 is the quick potion
local BELT_KINDS = { Potion = true, Elixir = true, Meal = true }

local validated: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local publishQueued: { [Player]: boolean } = {}
local potionReady: { [Player]: number } = {}
local stations: { [string]: { { Kind: string, Position: Vector3 } } } = {}
local started = false

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

local function nonEmpty(id: any): string?
	return if type(id) == "string" and id ~= "" then id else nil
end

local function finiteNumber(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

----------------------------------------------------------------------------------------------------
-- Hero data
----------------------------------------------------------------------------------------------------

local function validate(hero: any): boolean
	if validated[hero] then
		return false
	end
	validated[hero] = true
	if type(hero.Materials) ~= "table" then
		hero.Materials = {}
	end
	for id, n in hero.Materials do
		if not Professions.Material(id) or not finiteNumber(n) or n < 1 then
			hero.Materials[id] = nil -- unknown (renamed) material or a bad count
		else
			hero.Materials[id] = math.min(math.floor(n), Professions.StackCap)
		end
	end
	local p = if type(hero.Professions) == "table" then hero.Professions else {}
	hero.Professions = p
	local skills = {}
	for _, def in Professions.Skills do
		local xp = type(p.Skills) == "table" and p.Skills[def.Id]
		skills[def.Id] = if finiteNumber(xp) and xp > 0 then math.floor(math.min(xp, 1e9)) else 0
	end
	p.Skills = skills
	local journal = {}
	local count = 0
	if type(p.Journal) == "table" then
		for fishId, entry in p.Journal do
			if Fish.Species[fishId] and type(entry) == "table" and count < MAX_JOURNAL then
				journal[fishId] = {
					N = if finiteNumber(entry.N) then math.clamp(math.floor(entry.N), 1, 1e9) else 1,
					Best = if finiteNumber(entry.Best) then math.clamp(entry.Best, 0, 1e5) else 0,
				}
				count += 1
			end
		end
	end
	p.Journal = journal
	local bag = {}
	if type(p.Bag) == "table" then
		for id, n in p.Bag do
			if Professions.Consumable(id) and finiteNumber(n) and n >= 1 then
				bag[id] = math.min(math.floor(n), Professions.StackCap)
			end
		end
	end
	p.Bag = bag
	-- starter potions (bot pass 2026-12-19): every hero gets Professions.StarterPotions once (new heroes, and existing
	-- heroes whose bag holds no healing potion); the flag keeps it a one-off
	local granted = false
	if p.StarterPotions ~= true then
		p.StarterPotions = true
		local hasPotion = false
		for id in bag do
			local def = Professions.Consumable(id)
			if def and def.Kind == "Potion" then
				hasPotion = true
			end
		end
		if not hasPotion then
			local starter = Professions.StarterPotions
			bag[starter.Id] = math.min((bag[starter.Id] or 0) + starter.Count, Professions.StackCap)
		end
		granted = true
	end
	local buffs = {}
	if type(p.Buffs) == "table" then
		for slot in BUFF_SLOTS do
			local entry = p.Buffs[slot]
			local def = type(entry) == "table" and Professions.Consumable(entry.Id)
			if def and def.Kind == slot and finiteNumber(entry.Until) and entry.Until > os.time() then
				buffs[slot] = { Id = entry.Id, Until = math.floor(entry.Until) }
			end
		end
	end
	p.Buffs = buffs
	local belt = {}
	for i = 1, BELT_SLOTS do
		local id = type(p.Belt) == "table" and p.Belt[i]
		local def = type(id) == "string" and Professions.Consumable(id)
		belt[i] = if def and BELT_KINDS[def.Kind] then id else ""
	end
	p.Belt = belt
	local daily = type(p.Daily) == "table" and p.Daily or {}
	p.Daily = {
		Day = if finiteNumber(daily.Day) then math.floor(daily.Day) else 0,
		Fish = if type(daily.Fish) == "string" and Fish.Species[daily.Fish] then daily.Fish else nil,
		Need = if finiteNumber(daily.Need) then math.clamp(math.floor(daily.Need), 1, 10) else 3,
		Done = daily.Done == true,
	}
	return granted
end

-- (hero, professions) of the player's hero, validated; nil before the profile loads or the hero exists.
local function data(player: Player): (any?, any?)
	local ok, hero = call(getProfileService(), "Active", player)
	if not ok or type(hero) ~= "table" then
		return nil, nil
	end
	if validate(hero) then
		call(getProfileService(), "MarkDirty", player) -- the one-off starter potions
	end
	return hero, hero.Professions
end

local function markDirty(player: Player)
	call(getProfileService(), "MarkDirty", player)
end

function ProfessionService.InWorld(player: Player): boolean
	return player:GetAttribute("InWorld") == true or player:GetAttribute("InOnlineRun") == true
end

function ProfessionService.Root(player: Player): BasePart?
	local character = player.Character
	local root = character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
	return if root and root:IsA("BasePart") then root else nil
end

local function alive(player: Player): boolean
	local character = player.Character
	return character ~= nil and CombatService.Get(character) ~= nil and CombatService.IsAlive(character)
end

----------------------------------------------------------------------------------------------------
-- Daily catch
----------------------------------------------------------------------------------------------------

local function today(): number
	return math.floor(os.time() / 86400)
end

local function dailyReward(fishId: string): (number, number)
	local def = Fish.Species[fishId]
	local tier = Professions.ZoneTier[def and def.Zone or ""] or 1
	local uncommon = def and def.Rarity == "Uncommon"
	return math.floor(60 * tier * (if uncommon then 1.5 else 1)), 80 + 45 * tier
end

local function rollDaily(player: Player, p: any)
	local day = today()
	if p.Daily.Day == day and p.Daily.Fish then
		return
	end
	local fishing = Professions.LevelOf(p.Skills.Fishing or 0)
	local maxTier = 1
	for tier, req in Professions.TierReq do
		if req <= fishing + 2 then
			maxTier = tier
		end
	end
	local pool = {}
	for _, fishId in Fish.List do
		local def = Fish.Species[fishId]
		local tier = Professions.ZoneTier[def.Zone or ""]
		if tier and tier <= maxTier and (def.Rarity == "Common" or def.Rarity == "Uncommon") and not def.Junk then
			table.insert(pool, def)
		end
	end
	if #pool == 0 then
		return
	end
	local rng = Random.new((day * 7919 + (player.UserId % 1000003) * 31) % 2147483647)
	local def = pool[rng:NextInteger(1, #pool)]
	p.Daily = { Day = day, Fish = def.Id, Need = if def.Rarity == "Uncommon" then 2 else 3, Done = false }
end

----------------------------------------------------------------------------------------------------
-- Publishing
----------------------------------------------------------------------------------------------------

local function buffList(p: any): { any }
	local list = {}
	local now = os.time()
	for slot, entry in p.Buffs do
		if entry.Until > now then
			table.insert(list, { Slot = slot, Id = entry.Id, Left = entry.Until - now })
		else
			p.Buffs[slot] = nil
		end
	end
	return list
end

local function publishNow(player: Player)
	local hero, p = data(player)
	if not hero or not p then
		return
	end
	rollDaily(player, p)
	local skills = {}
	for id, total in p.Skills do
		local level, xp, need = Professions.LevelOf(total)
		skills[id] = { Level = level, Xp = xp, Need = need, Total = total }
	end
	local daily = nil
	if p.Daily.Fish then
		local gold, xp = dailyReward(p.Daily.Fish)
		daily = {
			Fish = p.Daily.Fish,
			Need = p.Daily.Need,
			Have = hero.Materials[Fish.MaterialId(p.Daily.Fish)] or 0,
			Done = p.Daily.Done,
			Gold = gold,
			Xp = xp,
		}
	end
	OnlineNet.Fire(player, "Professions", {
		Skills = skills,
		Materials = table.clone(hero.Materials),
		Bag = table.clone(p.Bag),
		Journal = table.clone(p.Journal),
		Buffs = buffList(p),
		PotionIn = math.max((potionReady[player] or 0) - os.clock(), 0),
		Belt = { S2 = nonEmpty(p.Belt[1]), S3 = nonEmpty(p.Belt[2]), S4 = nonEmpty(p.Belt[3]) }, -- string keys: sparse arrays do not survive remotes
		Daily = daily,
	})
end

function ProfessionService.Publish(player: Player)
	if publishQueued[player] then
		return
	end
	publishQueued[player] = true
	task.delay(PUBLISH_DELAY, function()
		publishQueued[player] = nil
		if player.Parent == Players then
			local ok, err = pcall(publishNow, player)
			if not ok then
				warn(`[ProfessionService] publish failed for {player.Name}: {err}`)
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Skills, materials, consumables, buffs
----------------------------------------------------------------------------------------------------

function ProfessionService.Level(player: Player, skillId: string): number
	local _, p = data(player)
	if not p then
		return 1
	end
	return (Professions.LevelOf(p.Skills[skillId] or 0))
end

function ProfessionService.BuffValue(player: Player, stat: string): number
	local _, p = data(player)
	if not p then
		return 0
	end
	local total = 0
	local now = os.time()
	for _, entry in p.Buffs do
		if entry.Until > now then
			local def = Professions.Consumable(entry.Id)
			local value = def and def.Buffs and def.Buffs[stat]
			if type(value) == "number" then
				total += value
			end
		end
	end
	local cap = Professions.BuffCap[stat]
	return if cap then math.min(total, cap) else total
end

function ProfessionService.AddXp(player: Player, skillId: string, amount: number): number
	local _, p = data(player)
	if not p or not Professions.Skill(skillId) or not finiteNumber(amount) or amount <= 0 then
		return 0
	end
	local gained = math.max(math.floor(amount * (1 + ProfessionService.BuffValue(player, "ProfXp")) + 0.5), 1)
	local before = Professions.LevelOf(p.Skills[skillId] or 0)
	p.Skills[skillId] = math.min((p.Skills[skillId] or 0) + gained, 1e9)
	local after = Professions.LevelOf(p.Skills[skillId])
	if after > before then
		local def = Professions.Skill(skillId)
		OnlineNet.Fire(player, "ProfLevel", { Skill = skillId, Level = after })
		OnlineNet.Toast(player, `{def.Name} reached level {after}!`, "Level")
		call(getAchievements(), "SetMax", player, "Prof:" .. skillId, after)
	end
	markDirty(player)
	ProfessionService.Publish(player)
	return gained
end

function ProfessionService.Count(player: Player, materialId: string): number
	local hero = data(player)
	return if hero then hero.Materials[materialId] or 0 else 0
end

function ProfessionService.GetMaterials(player: Player): { [string]: number }
	local hero = data(player)
	return if hero then table.clone(hero.Materials) else {}
end

function ProfessionService.Give(player: Player, materialId: string, n: number): boolean
	local hero = data(player)
	if not hero or not Professions.Material(materialId) or not OnlineNet.IsInt(n, 1, 1e6) then
		return false
	end
	hero.Materials[materialId] = math.min((hero.Materials[materialId] or 0) + n, Professions.StackCap)
	markDirty(player)
	ProfessionService.Publish(player)
	return true
end

-- All or nothing.
function ProfessionService.Take(player: Player, list: { [string]: number }): boolean
	local hero = data(player)
	if not hero or type(list) ~= "table" then
		return false
	end
	for id, n in list do
		if not OnlineNet.IsInt(n, 0) or (hero.Materials[id] or 0) < n then
			return false
		end
	end
	for id, n in list do
		local left = (hero.Materials[id] or 0) - n
		hero.Materials[id] = if left > 0 then left else nil
	end
	markDirty(player)
	ProfessionService.Publish(player)
	return true
end

function ProfessionService.GiveConsumable(player: Player, id: string, n: number): boolean
	local _, p = data(player)
	if not p or not Professions.Consumable(id) or not OnlineNet.IsInt(n, 1, 1e6) then
		return false
	end
	local had = p.Bag[id] or 0
	p.Bag[id] = math.min(had + n, Professions.StackCap)
	-- the item hotbar: a consumable you didn't carry before takes the first empty slot (not healing potions: the quick
	-- potion slot already drinks those), unless it is on the belt already
	local def = Professions.Consumable(id)
	if had == 0 and def and BELT_KINDS[def.Kind] and def.Kind ~= "Potion" and not table.find(p.Belt, id) then
		local empty = table.find(p.Belt, "")
		if empty then
			p.Belt[empty] = id
		end
	end
	markDirty(player)
	ProfessionService.Publish(player)
	return true
end

-- How many of a consumable the hero carries (the Agora Exchange's sell window).
function ProfessionService.ConsumableCount(player: Player, id: string): number
	local _, p = data(player)
	return if p then p.Bag[id] or 0 else 0
end

-- Takes `n` of a consumable, all or nothing (the Agora Exchange escrows them on listing).
function ProfessionService.TakeConsumable(player: Player, id: string, n: number): boolean
	local _, p = data(player)
	if not p or not OnlineNet.IsInt(n, 1, 1e6) or (p.Bag[id] or 0) < n then
		return false
	end
	p.Bag[id] -= n
	if p.Bag[id] <= 0 then
		p.Bag[id] = nil
	end
	markDirty(player)
	ProfessionService.Publish(player)
	return true
end

-- Spends one of a consumable from the bag (bait for a cast). True when there was one.
function ProfessionService.SpendConsumable(player: Player, id: string): boolean
	local _, p = data(player)
	if not p or (p.Bag[id] or 0) < 1 then
		return false
	end
	p.Bag[id] -= 1
	if p.Bag[id] <= 0 then
		p.Bag[id] = nil
	end
	markDirty(player)
	ProfessionService.Publish(player)
	return true
end

function ProfessionService.RecordFish(player: Player, fishId: string, weight: number): (boolean, boolean)
	local _, p = data(player)
	if not p or not Fish.Species[fishId] then
		return false, false
	end
	local entry = p.Journal[fishId]
	if not entry then
		p.Journal[fishId] = { N = 1, Best = weight }
		markDirty(player)
		return true, true
	end
	entry.N = math.min(entry.N + 1, 1e9)
	local record = weight > entry.Best
	if record then
		entry.Best = weight
	end
	markDirty(player)
	return false, record
end

----------------------------------------------------------------------------------------------------
-- Stations
----------------------------------------------------------------------------------------------------

function ProfessionService.RegisterStation(zoneId: string, kind: string, position: Vector3)
	stations[zoneId] = stations[zoneId] or {}
	table.insert(stations[zoneId], { Kind = kind, Position = position })
end

function ProfessionService.ClearStations(zoneId: string)
	stations[zoneId] = nil
end

function ProfessionService.NearStation(player: Player, kind: string): boolean
	local root = ProfessionService.Root(player)
	local zoneId = player:GetAttribute("OnlineZone")
	if not root or type(zoneId) ~= "string" then
		return false
	end
	for _, station in stations[zoneId] or {} do
		if station.Kind == kind then
			local d = root.Position - station.Position
			if Vector3.new(d.X, 0, d.Z).Magnitude <= Professions.StationRange + 2 then
				return true
			end
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- Crafting
----------------------------------------------------------------------------------------------------

-- The materials `times` crafts of a recipe take (AnyFish resolved to the cheapest cooking fish), or nil + reason.
local function resolveIngredients(hero: any, recipe: any, times: number): ({ [string]: number }?, string?)
	local take: { [string]: number } = {}
	for _, ingredient in recipe.Ingredients do
		if ingredient.Id ~= "AnyFish" then
			take[ingredient.Id] = (take[ingredient.Id] or 0) + ingredient.N * times
		end
	end
	for id, n in take do
		if (hero.Materials[id] or 0) < n then
			local def = Professions.Material(id)
			return nil, `You need {n} {if def then def.Name else id}.`
		end
	end
	local fishNeed = 0
	for _, ingredient in recipe.Ingredients do
		if ingredient.Id == "AnyFish" then
			fishNeed += ingredient.N * times
		end
	end
	if fishNeed > 0 then
		local fishes = {}
		for id, n in hero.Materials do
			if Professions.IsCookingFish(id) and n > (take[id] or 0) then
				table.insert(fishes, { Id = id, N = n - (take[id] or 0), Price = Professions.Material(id).Price })
			end
		end
		table.sort(fishes, function(a, b)
			return a.Price < b.Price
		end)
		for _, entry in fishes do
			if fishNeed <= 0 then
				break
			end
			local use = math.min(entry.N, fishNeed)
			take[entry.Id] = (take[entry.Id] or 0) + use
			fishNeed -= use
		end
		if fishNeed > 0 then
			return nil, "You need more fish (any Common to Rare catch)."
		end
	end
	return take, nil
end

local function craft(player: Player, recipeId: any, times: any)
	local recipe = Professions.Recipe(recipeId)
	local hero, p = data(player)
	if not recipe or not hero or not p then
		return
	end
	local n = if OnlineNet.IsInt(times, 1, MAX_CRAFT) then times else 1
	local level = Professions.LevelOf(p.Skills[recipe.Skill] or 0)
	if level < recipe.Req then
		OnlineNet.Toast(player, `Requires {recipe.Skill} {recipe.Req}.`, "Warn")
		return
	end
	if not ProfessionService.NearStation(player, recipe.Station) then
		local station = Professions.Stations[recipe.Station]
		OnlineNet.Toast(player, `Stand at a {station and station.Name or recipe.Station} to do that.`, "Warn")
		return
	end
	local take, reason = resolveIngredients(hero, recipe, n)
	if not take then
		OnlineNet.Toast(player, reason or "Missing ingredients.", "Warn")
		return
	end
	if not ProfessionService.Take(player, take) then
		return
	end
	local count = recipe.Count * n
	ProfessionService.GiveConsumable(player, recipe.Output, count)
	-- full XP while the recipe is within 10 levels of you, then less
	local over = math.max(level - recipe.Req - 10, 0)
	ProfessionService.AddXp(player, recipe.Skill, recipe.Xp * n * math.max(1 - over * 0.08, 0.15))
	call(getAchievements(), "Progress", player, "Crafted", n)
	local output = Professions.Consumable(recipe.Output)
	OnlineNet.Fire(player, "ProfCrafted", { Recipe = recipe.Id, Output = recipe.Output, Count = count })
	OnlineNet.Toast(player, `Made {count}x {output and output.Name or recipe.Output}.`, "Loot")
end

----------------------------------------------------------------------------------------------------
-- Using consumables
----------------------------------------------------------------------------------------------------

local function drink(player: Player, def: any): boolean
	if not ProfessionService.InWorld(player) or not alive(player) then
		OnlineNet.Toast(player, "You can't drink that now.", "Warn")
		return false
	end
	local waitFor = (potionReady[player] or 0) - os.clock()
	if waitFor > 0 then
		OnlineNet.Toast(player, string.format("Potion ready in %d s.", math.ceil(waitFor)), "Warn")
		return false
	end
	local model = player.Character :: Model
	local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 100
	local health = tonumber(model:GetAttribute("Health")) or maxHealth
	if health >= maxHealth then
		OnlineNet.Toast(player, "You're already at full health.", "Info")
		return false
	end
	potionReady[player] = os.clock() + Professions.PotionCooldown
	pcall(CombatService.Heal, model, model, maxHealth * def.Heal, "Potion")
	return true
end

local function use(player: Player, id: any)
	local def = Professions.Consumable(id)
	local _, p = data(player)
	if not def or not p or (p.Bag[def.Id] or 0) < 1 then
		return
	end
	if def.Kind == "Potion" then
		if not drink(player, def) then
			return
		end
	elseif def.Kind == "Elixir" or def.Kind == "Meal" then
		p.Buffs[def.Kind] = { Id = def.Id, Until = os.time() + (def.Duration or 600) }
		OnlineNet.Toast(player, `{def.Name}: {def.Text}`, "Info")
	else
		return -- bait is used by casting
	end
	p.Bag[def.Id] -= 1
	if p.Bag[def.Id] <= 0 then
		p.Bag[def.Id] = nil
	end
	markDirty(player)
	OnlineNet.Fire(player, "ProfUsed", { Id = def.Id, Kind = def.Kind })
	ProfessionService.Publish(player)
end

local function quickPotion(player: Player)
	local _, p = data(player)
	if not p then
		return
	end
	local best, bestHeal = nil, -1
	for id, n in p.Bag do
		local def = Professions.Consumable(id)
		if def and def.Kind == "Potion" and n > 0 and def.Heal > bestHeal then
			best, bestHeal = id, def.Heal
		end
	end
	if not best then
		OnlineNet.Toast(player, "No healing potions. Buy some from a merchant or brew them at an Alchemy Table.", "Warn")
		return
	end
	use(player, best)
end

-- The item hotbar (slots 2-4): put a consumable on a slot (nil / "" clears it; one slot per consumable) and use it.
local function beltSet(player: Player, slot: any, id: any)
	local _, p = data(player)
	if not p or not OnlineNet.IsInt(slot, 2, BELT_SLOTS + 1) then
		return
	end
	if id == nil or id == "" then
		p.Belt[slot - 1] = ""
	else
		local def = Professions.Consumable(id)
		if not def or not BELT_KINDS[def.Kind] then
			return
		end
		local was = table.find(p.Belt, id)
		if was then
			p.Belt[was] = p.Belt[slot - 1] -- swap with whatever sat there
		end
		p.Belt[slot - 1] = id
	end
	markDirty(player)
	ProfessionService.Publish(player)
end

local function beltUse(player: Player, slot: any)
	local _, p = data(player)
	if not p or not OnlineNet.IsInt(slot, 2, BELT_SLOTS + 1) then
		return
	end
	local id = nonEmpty(p.Belt[slot - 1])
	local def = id and Professions.Consumable(id)
	if not def then
		OnlineNet.Toast(player, "That hotbar slot is empty. Open your Professions bag (V) to put an item on it.", "Info")
		return
	end
	if (p.Bag[def.Id] or 0) < 1 then
		OnlineNet.Toast(player, `You're out of {def.Name}.`, "Warn")
		return
	end
	use(player, def.Id)
end

----------------------------------------------------------------------------------------------------
-- The fishmonger
----------------------------------------------------------------------------------------------------

local function nearFishmonger(player: Player): boolean
	local npcs = getNpcService()
	if not npcs then
		return false
	end
	local ok, inRange = call(npcs, "InRange", player, FISHMONGER, FISHMONGER_RANGE)
	if ok and inRange then
		return true
	end
	OnlineNet.Toast(player, "Talk to a fishmonger to do that.", "Warn")
	return false
end

local function sellFish(player: Player, fishId: any, count: any)
	local hero = data(player)
	if not hero or not nearFishmonger(player) then
		return
	end
	local list: { [string]: number } = {}
	if fishId == "all" then
		-- everything but the Epic and Trophy catches (sell those one at a time)
		for id, n in hero.Materials do
			local def = Professions.Material(id)
			if def and def.Kind == "Fish" and def.Rarity ~= "Epic" and def.Rarity ~= "Trophy" then
				list[id] = n
			end
		end
	elseif type(fishId) == "string" and Fish.Species[fishId] then
		local id = Fish.MaterialId(fishId)
		local have = hero.Materials[id] or 0
		local n = if OnlineNet.IsInt(count, 1, 1e6) then math.min(count, have) else have
		if n > 0 then
			list[id] = n
		end
	end
	local gold = 0
	local sold = 0
	for id, n in list do
		gold += Professions.Material(id).Price * n
		sold += n
	end
	if sold == 0 or not ProfessionService.Take(player, list) then
		return
	end
	call(getInventory(), "AddGold", player, gold) -- (AchievementService's poll counts it as GoldEarned)
	OnlineNet.Toast(player, `Sold {sold} fish for {gold} gold.`, "Loot")
end

local function turnInDaily(player: Player)
	local hero, p = data(player)
	if not hero or not p or not nearFishmonger(player) then
		return
	end
	rollDaily(player, p)
	local daily = p.Daily
	if not daily.Fish or daily.Done then
		OnlineNet.Toast(player, "Come back tomorrow for a new request.", "Info")
		return
	end
	local id = Fish.MaterialId(daily.Fish)
	if not ProfessionService.Take(player, { [id] = daily.Need }) then
		local def = Fish.Species[daily.Fish]
		OnlineNet.Toast(player, `Bring {daily.Need} {def.Name}.`, "Warn")
		return
	end
	daily.Done = true
	local gold, xp = dailyReward(daily.Fish)
	call(getInventory(), "AddGold", player, gold)
	ProfessionService.GiveConsumable(player, "bait_lure", 3)
	ProfessionService.AddXp(player, "Fishing", xp)
	call(getAchievements(), "Progress", player, "DailyCatches", 1)
	OnlineNet.Toast(player, `Daily catch delivered: {gold} gold, 3 Glimmer Lures, {xp} Fishing XP.`, "Loot")
	markDirty(player)
	ProfessionService.Publish(player)
end

local function buyLure(player: Player, count: any)
	local n = if OnlineNet.IsInt(count, 1, 50) then count else 1
	if not data(player) or not nearFishmonger(player) then
		return
	end
	local def = Professions.Consumable("bait_lure")
	local ok, paid = call(getInventory(), "SpendGold", player, def.Price * n)
	if not ok or not paid then
		OnlineNet.Toast(player, "Not enough gold.", "Warn")
		return
	end
	ProfessionService.GiveConsumable(player, "bait_lure", n)
	OnlineNet.Toast(player, `Bought {n} Glimmer Lure{if n > 1 then "s" else ""}.`, "Loot")
end

----------------------------------------------------------------------------------------------------
-- Combat hooks
----------------------------------------------------------------------------------------------------

local function ownerPlayer(model: Model?): Player?
	if not model then
		return nil
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return player
	end
	local owner = model:FindFirstChild("SummonOwner")
	if owner and owner:IsA("ObjectValue") and owner.Value and owner.Value:IsA("Model") then
		return Players:GetPlayerFromCharacter(owner.Value :: Model)
	end
	return nil
end

local function filterDamage(target: Model, amount: number, source: Model?, _abilityId: string?): number
	if source and source ~= target then
		local attacker = ownerPlayer(source)
		if attacker and ProfessionService.InWorld(attacker) then
			local bonus = ProfessionService.BuffValue(attacker, "Damage")
			if bonus > 0 then
				amount *= 1 + bonus
			end
		end
	end
	local victim = Players:GetPlayerFromCharacter(target)
	if victim and ProfessionService.InWorld(victim) then
		local guard = ProfessionService.BuffValue(victim, "Guard")
		if guard > 0 then
			amount *= 1 - guard
		end
	end
	return amount
end

local function regenTick()
	for _, player in Players:GetPlayers() do
		if ProfessionService.InWorld(player) and alive(player) then
			local regen = ProfessionService.BuffValue(player, "Regen")
			if regen > 0 then
				local model = player.Character :: Model
				local maxHealth = tonumber(model:GetAttribute("MaxHealth")) or 100
				local health = tonumber(model:GetAttribute("Health")) or maxHealth
				if health < maxHealth then
					pcall(CombatService.Heal, model, model, maxHealth * regen * REGEN_TICK, "Regen")
				end
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function debugTarget(name: any): Player?
	if typeof(name) == "string" and name ~= "" then
		return Players:FindFirstChild(name) :: Player?
	end
	return Players:GetPlayers()[1]
end

local function registerDebug()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	training.RegisterDebugCommand("GiveProfMaterials", function(id: any, count: any, name: any)
		local player = debugTarget(name)
		if not player then
			return "no player"
		end
		local n = math.clamp(math.floor(tonumber(count) or 10), 1, 9999)
		local given = 0
		for materialId, def in Professions.Materials do
			local match = materialId == id or id == "all" or id == nil
				or (id == "herbs" and def.Kind == "Herb") or (id == "ores" and (def.Kind == "Ore" or def.Kind == "Gem"))
				or (id == "fish" and def.Kind == "Fish")
			if match and ProfessionService.Give(player, materialId, n) then
				given += 1
			end
		end
		return `{given} materials x{n}`
	end)
	training.RegisterDebugCommand("SetProfession", function(skillId: any, level: any, name: any)
		local player = debugTarget(name)
		local p = nil
		if player then
			local _, professions = data(player)
			p = professions
		end
		if not player or not p or not Professions.Skill(skillId) then
			return "usage: SetProfession(Herbalism|Mining|Fishing|Alchemy|Cooking, level, playerName?)"
		end
		p.Skills[skillId] = Professions.XpForLevel(tonumber(level) or 1)
		markDirty(player)
		ProfessionService.Publish(player)
		return `{skillId} = {Professions.LevelOf(p.Skills[skillId])}`
	end)
	training.RegisterDebugCommand("GiveConsumable", function(id: any, count: any, name: any)
		local player = debugTarget(name)
		if not player then
			return "no player"
		end
		local n = math.clamp(math.floor(tonumber(count) or 5), 1, 9999)
		local given = 0
		for consumableId in Professions.Consumables do
			if consumableId == id or id == "all" or id == nil then
				if ProfessionService.GiveConsumable(player, consumableId, n) then
					given += 1
				end
			end
		end
		return `{given} consumables x{n}`
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function ProfessionService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.On("GetState", ProfessionService.Publish)
	OnlineNet.On("ProfGetState", ProfessionService.Publish)
	OnlineNet.On("ProfCraft", craft)
	OnlineNet.On("ProfUse", use)
	OnlineNet.On("ProfQuickPotion", quickPotion)
	OnlineNet.On("ProfBeltSet", beltSet)
	OnlineNet.On("ProfBeltUse", beltUse)
	OnlineNet.On("FishSell", sellFish)
	OnlineNet.On("FishDaily", turnInDaily)
	OnlineNet.On("FishBuyLure", buyLure)

	table.insert(CombatService.DamageFilters, function(target: Model, amount: number, source: Model?, abilityId: string?): number
		local ok, result = pcall(filterDamage, target, amount, source, abilityId)
		return if ok and type(result) == "number" then result else amount
	end)
	CombatService.Damaged:Connect(function(target: Model, amount: number)
		if type(amount) == "number" and amount > 0 then
			local player = Players:GetPlayerFromCharacter(target)
			if player then
				ProfessionService.Damaged:Fire(player)
			end
		end
	end)

	local profiles = getProfileService()
	if profiles and profiles.ActiveChanged then
		profiles.ActiveChanged:Connect(function(player: Player)
			ProfessionService.Publish(player)
		end)
	end
	Players.PlayerRemoving:Connect(function(player)
		potionReady[player] = nil
		publishQueued[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(REGEN_TICK)
			local ok, err = pcall(regenTick)
			if not ok then
				warn(`[ProfessionService] regen: {err}`)
			end
		end
	end)
	task.defer(registerDebug)
end

return ProfessionService
