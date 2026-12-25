-- Pantheon Online Forge (roblox/ONLINE.md "Section 3: loot that makes you shout"): salvage shards, the Forgemaster's
-- reroll / upgrade / craft, set items and the transmog wardrobe. Server only; every client argument is validated
-- here. Rules and costs: Shared/Online/Crafting; sets: Shared/Online/ItemSets.
--
-- Shards: InventoryService.Salvaged(player, item) adds Crafting.SalvageYield(item) to Hero.Shards (the gold is still
-- InventoryService's). Wardrobe: InventoryService.ItemGained(player, item) (loot, purchases, trades, crafts) unlocks
-- the item's base in Hero.Wardrobe; on load every item the hero already holds (bag, equipment, stash) is backfilled.
-- Transmog: Hero.Transmog[equipSlot] = baseId (a base of the wardrobe that fits that slot). Equipment has no mesh
-- of its own yet (the hero's body is the champion appearance and its weapon is the body's prop), so a look is a style
-- record: replicated as player attributes "Transmog_<EquipSlot>" = baseId (and shown by CraftUi) for a future gear
-- visual pipeline to read. It changes no stats.
-- Set items: CreateSetItem / RollSetDrop make "Set" rarity items (ItemGen.Generate's 4 affixes + Item.Set);
-- GearStatService.ExtraSources gets ItemSets.BonusSheet (the 2 / 4 piece bonuses, class-gated) so they land like any
-- gear stat. LootService calls RollSetDrop for every elite / boss kill (ItemSets.DropChance); rifts may call it with
-- { Rift = true }.
--
-- The Forgemaster (Npcs "Forgemaster", Helios' Rest) opens CraftUi through NpcService's OpenScreen { Screen =
-- "Craft" }. Reroll, upgrade and craft need the player within Npcs.ShopRange of the Forgemaster (in Studio, anywhere);
-- transmog works anywhere.
--
-- OnlineAction handled:
--   GetForge()                                  re-sends "Forge"
--   ForgeReroll(where, ref, affixIndex, guid)   where = "Bag" (ref = bag index) | "Equip" (ref = equip slot)
--   ForgeUpgrade(where, ref, guid)
--   ForgeCraft(recipeId, baseSlot)              Crafting.Recipes: "Rare" | "Legendary" | "Set" | "Patron" (a piece of
--                                               the pledged god's patron set; refused without a patron)
--   Transmog(equipSlot, baseId | false)         false / nil clears the slot's look
--   GetState()                                  (shared action) also re-sends "Forge"
--   Studio only: DebugGiveSetItem(setId?, baseSlot?), DebugGiveMaterials(n?), DebugGiveLegendary(legendaryId)
-- OnlineEvent fired: "Forge" { Shards = { [id] = n }, Wardrobe = { baseId } (sorted), Transmog = { [slot] = baseId } },
--   "ForgeResult" { Kind = "Reroll" | "Upgrade" | "Craft", Item, Old? (the item before), AffixIndex? }, "Toast".
-- Debug (TrainingService.RegisterDebugCommand): GiveSetItem(playerName?, setId?, slot?), GiveMaterials(playerName?, n?),
--   GiveLegendary(playerName?, legendaryId).
--
-- API:
--   CraftService.CreateSetItem(setId, baseSlot, itemLevel) -> Item?   a stamped set item (nil: unknown set / slot)
--   CraftService.RollSetDrop(player, level, opts?) -> Item?   opts { Boss?, Elite?, Rift?, Chance? }: rolls the set chance
--                                                       and returns a piece (most likely the player's class set);
--                                                       the caller drops / gives it
--   CraftService.AddShards(player, shards) -> boolean    CraftService.Publish(player)
--   CraftService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Online = ReplicatedStorage.Shared.Online
local Crafting = require(Online.Crafting)
local ItemSets = require(Online.ItemSets)
local ItemBases = require(Online.ItemBases)
local ItemGen = require(Online.ItemGen)
local ItemNames = require(Online.ItemNames)
local Legendaries = require(Online.Legendaries)
local Classes = require(Online.Classes)
local Patrons = require(Online.Patrons)
local Npcs = require(Online.Npcs)
local OnlineNet = require(script.Parent.OnlineNet)

local CraftService = {}

local settings = (Config :: any).Online or {}
local BAG_SIZE = settings.BagSize or 40
local FORGE_NPC = "Forgemaster"
local MAX_SHARDS = 1e6
local EQUIP_SLOTS = { "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring1", "Ring2", "Relic" }

local getProfile = OnlineNet.Lazy("Online/ProfileService")
local getInventory = OnlineNet.Lazy("Online/InventoryService")
local getItems = OnlineNet.Lazy("Online/ItemService")
local getGear = OnlineNet.Lazy("Online/GearStatService")
local getNpcs = OnlineNet.Lazy("Online/NpcService")
local getTraining = OnlineNet.Lazy("TrainingService")

local rng = Random.new()
local started = false

local function call(module: any, name: string, ...): (boolean, any)
	if module and type(module[name]) == "function" then
		return pcall(module[name], ...)
	end
	return false, nil
end

-- (profile, hero) of a loaded player with a hero, or nil.
local function heroOf(player: Player): (any, any)
	local ps = getProfile()
	if not ps then
		return nil, nil
	end
	local okLoaded, loaded = call(ps, "IsLoaded", player)
	if not (okLoaded and loaded) then
		return nil, nil
	end
	local _, profile = call(ps, "Get", player)
	local _, hero = call(ps, "Active", player)
	if type(profile) ~= "table" or type(hero) ~= "table" then
		return nil, nil
	end
	-- older heroes: the fields are filled in on load, but stay safe if a save predates them
	if type(hero.Shards) ~= "table" then
		hero.Shards = {}
	end
	if type(hero.Wardrobe) ~= "table" then
		hero.Wardrobe = {}
	end
	if type(hero.Transmog) ~= "table" then
		hero.Transmog = {}
	end
	return profile, hero
end

local function markDirty(player: Player)
	call(getProfile(), "MarkDirty", player)
end

local function toast(player: Player, text: string, kind: string?)
	OnlineNet.Toast(player, text, kind)
end

local function shardCount(hero: any, id: string): number
	local n = hero.Shards[id]
	return if type(n) == "number" and n == n then math.clamp(math.floor(n), 0, MAX_SHARDS) else 0
end

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

local function applyTransmogAttributes(player: Player, hero: any?)
	for _, slot in EQUIP_SLOTS do
		local look = hero and hero.Transmog[slot]
		player:SetAttribute("Transmog_" .. slot, if type(look) == "string" then look else nil)
	end
end

function CraftService.Publish(player: Player)
	local _, hero = heroOf(player)
	if not hero then
		return
	end
	local shards = {}
	for _, id in Crafting.ShardOrder do
		shards[id] = shardCount(hero, id)
	end
	local wardrobe = {}
	for baseId, on in hero.Wardrobe do
		if on == true and ItemBases.Get(baseId) then
			table.insert(wardrobe, baseId)
		end
	end
	table.sort(wardrobe)
	local transmog = {}
	for slot, baseId in hero.Transmog do
		if table.find(EQUIP_SLOTS, slot) and type(baseId) == "string" then
			transmog[slot] = baseId
		end
	end
	OnlineNet.Fire(player, "Forge", { Shards = shards, Wardrobe = wardrobe, Transmog = transmog })
end

function CraftService.AddShards(player: Player, shards: { [string]: number }): boolean
	local _, hero = heroOf(player)
	if not hero or type(shards) ~= "table" then
		return false
	end
	for id, n in shards do
		if Crafting.Shards[id] and type(n) == "number" and n > 0 then
			hero.Shards[id] = math.min(shardCount(hero, id) + math.floor(n), MAX_SHARDS)
		end
	end
	markDirty(player)
	CraftService.Publish(player)
	return true
end

local function unlockLook(player: Player, hero: any, item: any): boolean
	local baseId = type(item) == "table" and item.Base
	if type(baseId) == "string" and ItemBases.Get(baseId) and hero.Wardrobe[baseId] ~= true then
		hero.Wardrobe[baseId] = true
		return true
	end
	return false
end

local function backfillWardrobe(player: Player)
	local profile, hero = heroOf(player)
	if not hero then
		return
	end
	local added = false
	local function visit(item)
		if unlockLook(player, hero, item) then
			added = true
		end
	end
	for _, item in hero.Bag or {} do
		visit(item)
	end
	for _, item in hero.Equipment or {} do
		visit(item)
	end
	if type(profile.Stash) == "table" then
		for _, item in profile.Stash.Items or {} do
			visit(item)
		end
	end
	if added then
		markDirty(player)
	end
	applyTransmogAttributes(player, hero)
	CraftService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Items
----------------------------------------------------------------------------------------------------

function CraftService.CreateSetItem(setId: string, baseSlot: string, itemLevel: number): any?
	if not ItemSets.Piece(setId, baseSlot) then
		return nil
	end
	local items = getItems()
	if not items then
		return nil
	end
	local level = math.clamp(math.floor(tonumber(itemLevel) or 1), 1, ItemGen.MAX_ITEM_LEVEL)
	local base = ItemGen.PickBase(baseSlot, level, rng)
	local ok, item = call(items, "Create", base.Id, "Set", level, nil)
	if not ok or type(item) ~= "table" then
		return nil
	end
	item.Set = setId
	return item
end

local function classOf(player: Player): string?
	local _, hero = heroOf(player)
	return if hero then Classes.Of(hero) else nil
end

local function patronOf(player: Player): string?
	local _, hero = heroOf(player)
	return if hero then Patrons.Of(hero) else nil
end

function CraftService.RollSetDrop(player: Player, level: number, opts: { [string]: any }?): any?
	local options = opts or {}
	local chance = if type(options.Chance) == "number" then options.Chance
		elseif options.Rift then ItemSets.DropChance.Rift
		elseif options.Boss then ItemSets.DropChance.Boss
		elseif options.Elite then ItemSets.DropChance.Elite
		else 0
	if rng:NextNumber() >= chance then
		return nil
	end
	local setId, slot = ItemSets.Roll(rng, classOf(player), patronOf(player))
	local bonus = if options.Boss then 2 elseif options.Elite then 1 else 0
	return CraftService.CreateSetItem(setId, slot, (tonumber(level) or 1) + bonus)
end

-- The item at (where, ref) in the hero's bag / equipment, checked against the Guid the client saw.
local function locate(hero: any, where: any, ref: any, guid: any): (any?, (any) -> ())
	if where == "Bag" and OnlineNet.IsInt(ref, 1, BAG_SIZE) then
		local item = hero.Bag[ref]
		if type(item) == "table" and (guid == nil or item.Guid == guid) then
			return item, function(new)
				hero.Bag[ref] = new
			end
		end
	elseif where == "Equip" and OnlineNet.IsOneOf(ref, EQUIP_SLOTS) then
		local item = hero.Equipment[ref]
		if type(item) == "table" and (guid == nil or item.Guid == guid) then
			return item, function(new)
				hero.Equipment[ref] = new
			end
		end
	end
	return nil, function() end
end

local function nearForge(player: Player): boolean
	if OnlineNet.IsStudio then
		return true
	end
	local ok, inRange = call(getNpcs(), "InRange", player, FORGE_NPC, (Npcs.ShopRange or 22) + 4)
	return ok and inRange == true
end

-- Takes the cost (gold through InventoryService, shards from the hero) only when all of it is there.
local function pay(player: Player, profile: any, hero: any, cost: any): boolean
	local shards = {}
	for _, id in Crafting.ShardOrder do
		shards[id] = shardCount(hero, id)
	end
	if not Crafting.CanAfford(cost, profile.Gold, shards) then
		toast(player, "You can't afford that.", "Warn")
		return false
	end
	if (cost.Gold or 0) > 0 then
		local ok, spent = call(getInventory(), "SpendGold", player, cost.Gold)
		if not (ok and spent) then
			toast(player, "You can't afford that.", "Warn")
			return false
		end
	end
	for id, n in cost.Shards or {} do
		hero.Shards[id] = math.max(shardCount(hero, id) - n, 0)
	end
	return true
end

local function commit(player: Player, where: string, replace: (any) -> (), item: any): any?
	local ps = getProfile()
	local ok, clean = call(ps, "SanitizeItem", item)
	if not ok or type(clean) ~= "table" then
		warn(`[CraftService] produced a malformed item for {player.Name}`)
		return nil
	end
	replace(clean)
	markDirty(player)
	call(getInventory(), "Publish", player)
	if where == "Equip" then
		local inventory = getInventory()
		if inventory and inventory.EquipmentChanged then
			inventory.EquipmentChanged:Fire(player)
		end
	end
	CraftService.Publish(player)
	return clean
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function onReroll(player: Player, where: any, ref: any, affixIndex: any, guid: any)
	local profile, hero = heroOf(player)
	if not hero or not OnlineNet.IsString(guid, 64) then
		return
	end
	if not nearForge(player) then
		toast(player, "Visit the Forgemaster in Helios' Rest.", "Warn")
		return
	end
	local item, replace = locate(hero, where, ref, guid)
	if not item then
		return
	end
	local okReroll, reason = Crafting.CanReroll(item, affixIndex)
	if not okReroll then
		toast(player, reason or "Can't reroll that.", "Warn")
		return
	end
	local cost = Crafting.RerollCost(item)
	local fresh = Crafting.RollAffix(item, affixIndex, rng)
	if not cost or not fresh then
		toast(player, "Nothing else can roll there.", "Warn")
		return
	end
	if not pay(player, profile, hero, cost) then
		return
	end
	local old = table.clone(item)
	local new = table.clone(item)
	new.Affixes = table.clone(item.Affixes)
	new.Affixes[affixIndex] = fresh
	new.Rerolls = math.max(math.floor(tonumber(item.Rerolls) or 0), 0) + 1
	new.RerollIndex = affixIndex
	local clean = commit(player, where, replace, new)
	if clean then
		OnlineNet.Fire(player, "ForgeResult", { Kind = "Reroll", Item = clean, Old = old, AffixIndex = affixIndex })
	end
end

local function onUpgrade(player: Player, where: any, ref: any, guid: any)
	local profile, hero = heroOf(player)
	if not hero or not OnlineNet.IsString(guid, 64) then
		return
	end
	if not nearForge(player) then
		toast(player, "Visit the Forgemaster in Helios' Rest.", "Warn")
		return
	end
	local item, replace = locate(hero, where, ref, guid)
	if not item then
		return
	end
	local target = Crafting.UpgradeTarget(item, hero.Level)
	local cost = Crafting.UpgradeCost(item, hero.Level)
	if not target or not cost then
		toast(player, "It's already as strong as you are. Level up first.", "Warn")
		return
	end
	if not pay(player, profile, hero, cost) then
		return
	end
	local old = table.clone(item)
	local clean = commit(player, where, replace, Crafting.Upgrade(item, target))
	if clean then
		OnlineNet.Fire(player, "ForgeResult", { Kind = "Upgrade", Item = clean, Old = old })
	end
end

local function onCraft(player: Player, recipeId: any, baseSlot: any)
	local profile, hero = heroOf(player)
	if not hero or not OnlineNet.IsString(recipeId, 16) or not OnlineNet.IsOneOf(baseSlot, ItemBases.Slots) then
		return
	end
	local recipe = Crafting.Recipes[recipeId]
	if not recipe then
		return
	end
	if not nearForge(player) then
		toast(player, "Visit the Forgemaster in Helios' Rest.", "Warn")
		return
	end
	local inventory = getInventory()
	local okFree, free = call(inventory, "FreeBagSlots", player)
	if not okFree or (tonumber(free) or 0) < 1 then
		toast(player, "Your bag is full.", "Warn")
		return
	end
	local classId = Classes.Of(hero)
	local item
	if recipe.NeedsPatron then
		-- a piece of the pledged god's patron set (ONLINE.md "Wave 9" Stream B)
		local patron = Patrons.Of(hero)
		local set = patron and ItemSets.PatronSet(patron)
		if not patron or not set then
			toast(player, `Pledge to a patron god first (level {Patrons.Level}).`, "Warn")
			return
		end
		if not set.Pieces[baseSlot] then
			local slots = {}
			for _, s in (recipe.Slots or {}) do
				if set.Pieces[s] then
					table.insert(slots, s)
				end
			end
			toast(player, `{set.Name} has no piece for that slot ({table.concat(slots, ", ")}).`, "Warn")
			return
		end
		local cost = Crafting.RecipeCost(recipeId, hero.Level)
		if not cost or not pay(player, profile, hero, cost) then
			return
		end
		item = CraftService.CreateSetItem(set.Id, baseSlot, hero.Level)
		local okT, T = pcall(require, script.Parent:FindFirstChild("Telemetry") :: any)
		if okT and type(T) == "table" and type(T.Progression) == "function" then
			pcall(T.Progression, player, "PatronSet", set.Id, { Slot = baseSlot })
		end
	elseif recipe.Rarity == "Set" then
		local candidates = {}
		for _, set in ItemSets.List do
			-- Raiment of the Unlit comes only from the raid; patron sets have their own recipe
			if set.Pieces[baseSlot] and not set.RaidOnly and set.Patron == nil then
				local weight = if set.Class == classId or set.Class == nil then 3 else 1
				for _ = 1, weight do
					table.insert(candidates, set.Id)
				end
			end
		end
		if #candidates == 0 then
			toast(player, "No set has a piece for that slot.", "Warn")
			return
		end
		local cost = Crafting.RecipeCost(recipeId, hero.Level)
		if not cost or not pay(player, profile, hero, cost) then
			return
		end
		item = CraftService.CreateSetItem(candidates[rng:NextInteger(1, #candidates)], baseSlot, hero.Level)
	else
		local cost = Crafting.RecipeCost(recipeId, hero.Level)
		if not cost or not pay(player, profile, hero, cost) then
			return
		end
		local ok, rolled = call(getItems(), "Grant", recipe.Rarity, baseSlot, hero.Level, { ChampionId = classId })
		item = if ok then rolled else nil
	end
	if type(item) ~= "table" then
		warn(`[CraftService] craft {recipeId} {baseSlot} failed for {player.Name}`)
		markDirty(player)
		CraftService.Publish(player)
		return
	end
	local okGive, given = call(inventory, "Give", player, item)
	if not (okGive and given) then
		toast(player, "Couldn't place the item in your bag.", "Warn")
	end
	markDirty(player)
	CraftService.Publish(player)
	OnlineNet.Fire(player, "ForgeResult", { Kind = "Craft", Item = item })
end

local function onTransmog(player: Player, equipSlot: any, baseId: any)
	local _, hero = heroOf(player)
	if not hero or not OnlineNet.IsOneOf(equipSlot, EQUIP_SLOTS) then
		return
	end
	if baseId == nil or baseId == false then
		hero.Transmog[equipSlot] = nil
	else
		if not OnlineNet.IsString(baseId, 64) then
			return
		end
		local base = ItemBases.Get(baseId)
		if not base or hero.Wardrobe[baseId] ~= true then
			toast(player, "You haven't unlocked that look.", "Warn")
			return
		end
		if not table.find(ItemBases.EquipSlotsFor(base.Slot), equipSlot) then
			return
		end
		hero.Transmog[equipSlot] = baseId
	end
	markDirty(player)
	applyTransmogAttributes(player, hero)
	CraftService.Publish(player)
end

----------------------------------------------------------------------------------------------------
-- Debug
----------------------------------------------------------------------------------------------------

local function debugSetItem(player: Player, setId: any, slot: any): string
	local _, hero = heroOf(player)
	if not hero then
		return "no hero"
	end
	local set = ItemSets.Get(setId) or ItemSets.Get(ItemSets.Order[rng:NextInteger(1, #ItemSets.Order)])
	local pieceSlot = if type(slot) == "string" and set.Pieces[slot] then slot else nil
	if not pieceSlot then
		local slots = {}
		for s in set.Pieces do
			table.insert(slots, s)
		end
		pieceSlot = slots[rng:NextInteger(1, #slots)]
	end
	local item = CraftService.CreateSetItem(set.Id, pieceSlot :: string, hero.Level)
	if not item then
		return "create failed"
	end
	local ok, given = call(getInventory(), "Give", player, item)
	return if ok and given then `gave {ItemNames.Get(item)}` else "couldn't give (bag full?)"
end

local function debugMaterials(player: Player, n: any): string
	local amount = math.clamp(math.floor(tonumber(n) or 50), 1, 100000)
	local grant = {}
	for _, id in Crafting.ShardOrder do
		grant[id] = amount
	end
	CraftService.AddShards(player, grant)
	call(getInventory(), "AddGold", player, amount * 100)
	return `+{amount} of every shard, +{amount * 100} gold`
end

local function debugLegendary(player: Player, id: any): string
	local _, hero = heroOf(player)
	local entry = Legendaries.Get(if type(id) == "string" then id else nil)
	if not hero then
		return "no hero"
	end
	if not entry then
		local ids = {}
		for _, l in Legendaries.List do
			table.insert(ids, l.Id)
		end
		return "unknown legendary; one of: " .. table.concat(ids, ", ")
	end
	local base = ItemGen.PickBase(entry.Slot, hero.Level, rng)
	local ok, item = call(getItems(), "Create", base.Id, "Legendary", hero.Level, { Legendary = entry.Id })
	if not ok or type(item) ~= "table" then
		return "create failed"
	end
	local okGive, given = call(getInventory(), "Give", player, item)
	return if okGive and given then `gave {ItemNames.Get(item)}` else "couldn't give (bag full?)"
end

local function registerDebugCommands()
	local training = getTraining()
	if not training or type(training.RegisterDebugCommand) ~= "function" then
		return
	end
	local function target(name: any): Player?
		if typeof(name) == "string" and name ~= "" then
			return Players:FindFirstChild(name) :: Player?
		end
		return Players:GetPlayers()[1]
	end
	training.RegisterDebugCommand("GiveSetItem", function(name: any, setId: any, slot: any)
		local player = target(name)
		return if player then debugSetItem(player, setId, slot) else "no player"
	end)
	training.RegisterDebugCommand("GiveMaterials", function(name: any, n: any)
		local player = target(name)
		return if player then debugMaterials(player, n) else "no player"
	end)
	training.RegisterDebugCommand("GiveLegendary", function(name: any, id: any)
		local player = target(name)
		return if player then debugLegendary(player, id) else "no player"
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function CraftService.Start()
	if started then
		return
	end
	started = true
	OnlineNet.Start()

	OnlineNet.On("GetForge", CraftService.Publish)
	OnlineNet.On("GetState", CraftService.Publish)
	OnlineNet.On("ForgeReroll", onReroll)
	OnlineNet.On("ForgeUpgrade", onUpgrade)
	OnlineNet.On("ForgeCraft", onCraft)
	OnlineNet.On("Transmog", onTransmog)
	OnlineNet.On("DebugGiveSetItem", function(player, setId, slot)
		if OnlineNet.IsStudio then
			toast(player, debugSetItem(player, setId, slot), "Info")
		end
	end)
	OnlineNet.On("DebugGiveMaterials", function(player, n)
		if OnlineNet.IsStudio then
			toast(player, debugMaterials(player, n), "Info")
		end
	end)
	OnlineNet.On("DebugGiveLegendary", function(player, id)
		if OnlineNet.IsStudio then
			toast(player, debugLegendary(player, id), "Info")
		end
	end)

	-- set bonuses ride the gear sheet (class-gated)
	local gear = getGear()
	if gear and type(gear.ExtraSources) == "table" then
		table.insert(gear.ExtraSources, function(player: Player, hero: any)
			local ok, equipment = call(getInventory(), "GetEquipment", player)
			if not ok or type(equipment) ~= "table" then
				return nil
			end
			if type(hero) ~= "table" then
				return ItemSets.BonusSheet(equipment, nil, nil)
			end
			-- class sets for the class; patron sets only while pledged to their god
			return ItemSets.BonusSheet(equipment, Classes.Of(hero), Patrons.Of(hero))
		end)
	else
		warn("[CraftService] GearStatService.ExtraSources missing: set bonuses are off this session.")
	end

	local inventory = getInventory()
	if inventory and inventory.Salvaged then
		inventory.Salvaged:Connect(function(player: Player, item: any)
			local yield = Crafting.SalvageYield(item)
			if next(yield) ~= nil then
				CraftService.AddShards(player, yield)
			end
		end)
	end
	if inventory and inventory.ItemGained then
		inventory.ItemGained:Connect(function(player: Player, item: any)
			local _, hero = heroOf(player)
			if hero and unlockLook(player, hero, item) then
				markDirty(player)
				CraftService.Publish(player)
			end
		end)
	end

	local ps = getProfile()
	if ps and ps.Loaded then
		ps.Loaded:Connect(function(player: Player)
			task.defer(backfillWardrobe, player)
		end)
	end
	if ps and ps.ActiveChanged then
		ps.ActiveChanged:Connect(function(player: Player)
			task.defer(backfillWardrobe, player)
		end)
	end
	for _, player in Players:GetPlayers() do
		task.defer(backfillWardrobe, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		applyTransmogAttributes(player, nil)
	end)

	task.defer(registerDebugCommands)
end

return CraftService
