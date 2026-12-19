-- Pantheon Online vendors (roblox/ONLINE.md "Overhaul: the Godforged" / Content; builder E1): the Merchant's shop.
-- Prices and stock rules live in Shared/Online/Vendors; NpcService opens a shop from a dialog choice
-- (VendorService.Open), and every trade is validated here against the hero's bag and gold.
--
-- Stock: per player and vendor, Vendors.Defs[id].StockSize items rolled at the hero's level (± LevelSpread) with the
--   vendor's RarityWeights, once per stock period (Vendors.Epoch: every Refresh = 20 min); bought items stay sold out
--   until the next period. Kept for the session (not saved).
-- Selling: any bag item, for Vendors.SellValue (more than salvage). The last Vendors.BuybackSize sold items can be
--   bought back for what they sold for (a fresh Guid: the old one stays "seen" by InventoryService's dupe guard).
-- Gamble: pick a base slot, pay Vendors.GambleCost(level), get a random item of that slot at the hero's level with
--   Vendors.GambleWeights rarities (never Common).
-- Range: while the shop is open the player must stay within Npcs.ShopRange (22) studs of the vendor's NPC (when
--   NpcService is there); walking away closes it.
--
-- OnlineAction handled: VendorBuy(stockIndex, guid), VendorSell(bagIndex), VendorBuyback(index, guid), Gamble(slot),
--   VendorBuySupply(consumableId, count) (Vendors.Supplies: healing potions into ProfessionService's consumable bag),
--   VendorClose().
-- OnlineEvent fired: "Vendor" { VendorId, Name, NpcId, Stock = { { Item, Price } | false }, Buyback = { { Item,
--   Price } }, GambleCost, GambleSlots = { slot }, RefreshIn (seconds), Gold, Gambled = Item? }; "Vendor" { VendorId,
--   Close = true } when it closes; "Toast".
-- API: VendorService.Open(player, vendorId, npcId?) -> boolean, VendorService.Close(player), VendorService.Start().
-- Calls (lazy, optional): InventoryService.{SpendGold, TakeItem, Give, AddGold, GetBag, FreeBagSlots, Publish} (wave 2
--   adds SpendGold / TakeItem there; without them this falls back to the profile directly), ItemService.Grant,
--   ProfileService.{Get, Active, MarkDirty}, NpcService.InRange.

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local OnlineNet = require(script.Parent.OnlineNet)

local Vendors: any = nil
local Npcs: any = nil
local ItemBases: any = nil
do
	local ok, result = pcall(require, ReplicatedStorage.Shared.Online.Vendors)
	if ok then
		Vendors = result
	else
		warn(`[VendorService] Shared/Online/Vendors failed to load: {result}`)
	end
	ok, result = pcall(require, ReplicatedStorage.Shared.Online.Npcs)
	Npcs = if ok then result else nil
	ok, result = pcall(require, ReplicatedStorage.Shared.Online.ItemBases)
	ItemBases = if ok then result else nil
end

local getProfileService = OnlineNet.Lazy("Online/ProfileService")
local getInventoryService = OnlineNet.Lazy("Online/InventoryService")
local getItemService = OnlineNet.Lazy("Online/ItemService")
local getNpcService = OnlineNet.Lazy("Online/NpcService")
local getProfessionService = OnlineNet.Lazy("Online/ProfessionService")

local VendorService = {}

local BAG_SIZE = 40
local started = false
local warned: { [string]: boolean } = {}

type Offer = { Item: any, Price: number }
type Stock = { Epoch: number, Items: { Offer | false } }

local open: { [Player]: { VendorId: string, NpcId: string?, Epoch: number? } } = {}
local stocks: { [Player]: { [string]: Stock } } = {}
local buybacks: { [Player]: { [string]: { Offer } } } = {}
local busy: { [Player]: boolean } = {}

local function warnOnce(key: string, message: string)
	if not warned[key] then
		warned[key] = true
		warn("[VendorService] " .. message)
	end
end

local function call(module: any, fn: string, ...): (boolean, any)
	if type(module) ~= "table" or type(module[fn]) ~= "function" then
		return false, nil
	end
	local ok, result = pcall(module[fn], ...)
	if not ok then
		warnOnce("call:" .. fn, `{fn} failed: {result}`)
	end
	return ok, result
end

----------------------------------------------------------------------------------------------------
-- Hero, gold, bag
----------------------------------------------------------------------------------------------------

local function heroOf(player: Player): any
	local ps = getProfileService()
	if not ps then
		return nil
	end
	local ok, loaded = call(ps, "IsLoaded", player)
	if ok and loaded == false then
		return nil
	end
	local _, hero = call(ps, "Active", player)
	return if type(hero) == "table" then hero else nil
end

local function levelOf(hero: any): number
	return math.clamp(math.floor(tonumber(hero and hero.Level) or 1), 1, 90)
end

local function goldOf(player: Player): number
	local _, profile = call(getProfileService(), "Get", player)
	local hero = heroOf(player)
	local gold = (type(profile) == "table" and tonumber(profile.Gold)) or (hero and tonumber(hero.Gold)) or 0
	return gold
end

local function spendGold(player: Player, amount: number): boolean
	local inventory = getInventoryService()
	if inventory and type(inventory.SpendGold) == "function" then
		local ok, spent = pcall(inventory.SpendGold, player, amount)
		return ok and spent == true
	end
	-- fallback: the profile directly (InventoryService without SpendGold)
	local _, profile = call(getProfileService(), "Get", player)
	if type(profile) ~= "table" or (tonumber(profile.Gold) or 0) < amount then
		return false
	end
	profile.Gold -= amount
	call(getProfileService(), "MarkDirty", player)
	call(inventory, "Publish", player)
	return true
end

local function addGold(player: Player, amount: number)
	if not call(getInventoryService(), "AddGold", player, amount) then
		warnOnce("gold", "InventoryService.AddGold unavailable.")
	end
end

local function bagItem(player: Player, index: number): any?
	local _, bag = call(getInventoryService(), "GetBag", player)
	if type(bag) ~= "table" then
		return nil
	end
	local item = bag[index]
	return if type(item) == "table" then item else nil
end

local function takeItem(player: Player, index: number): any?
	local inventory = getInventoryService()
	if inventory and type(inventory.TakeItem) == "function" then
		local ok, item = pcall(inventory.TakeItem, player, index, "Sell")
		return if ok and type(item) == "table" then item else nil
	end
	local hero = heroOf(player)
	local item = hero and type(hero.Bag) == "table" and hero.Bag[index]
	if type(item) ~= "table" then
		return nil
	end
	hero.Bag[index] = nil
	call(getProfileService(), "MarkDirty", player)
	call(inventory, "Publish", player)
	return item
end

local function freeSlots(player: Player): number
	local _, free = call(getInventoryService(), "FreeBagSlots", player)
	return tonumber(free) or 0
end

local function give(player: Player, item: any): boolean
	local _, given = call(getInventoryService(), "Give", player, item)
	return given == true
end

local function deepCopy(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, value in t do
		out[k] = deepCopy(value)
	end
	return out
end

----------------------------------------------------------------------------------------------------
-- Stock
----------------------------------------------------------------------------------------------------

local function weighted(rng: Random, weights: { [string]: number }, order: { string }): string?
	local total = 0
	for _, key in order do
		total += math.max(weights[key] or 0, 0)
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber() * total
	for _, key in order do
		roll -= math.max(weights[key] or 0, 0)
		if roll <= 0 then
			return key
		end
	end
	return order[#order]
end

local RARITY_ORDER = { "Common", "Magic", "Rare", "Legendary" }

local function rollItem(rng: Random, rarity: string, slot: string?, level: number, championId: any): any?
	local items = getItemService()
	local _, item = call(items, "Grant", rarity, slot, level, { ChampionId = championId })
	if type(item) ~= "table" and rarity == "Legendary" then
		_, item = call(items, "Grant", "Rare", slot, level, { ChampionId = championId })
	end
	return if type(item) == "table" then item else nil
end

local function rollStock(player: Player, def: any, epoch: number): Stock
	local hero = heroOf(player)
	local level = levelOf(hero)
	local seed = (player.UserId % 1000003) * 31 + epoch * 7 + #def.Id
	local rng = Random.new(seed % 2147483646 + 1)
	local slots = if ItemBases then ItemBases.Slots else { "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring", "Relic" }
	local slotWeights = if ItemBases and ItemBases.SlotWeights then ItemBases.SlotWeights else {}
	local items: { Offer | false } = {}
	for i = 1, def.StockSize or 10 do
		local rarity = weighted(rng, def.RarityWeights, RARITY_ORDER) or "Common"
		-- the first slots always show one weapon and one armour piece; the rest are random
		local slot = if i == 1 then "Weapon" elseif i == 2 then "Chest" else weighted(rng, slotWeights, slots)
		local spread = def.LevelSpread or { 1, 1 }
		local itemLevel = math.clamp(level + rng:NextInteger(-(spread[1] or 0), spread[2] or 0), 1, 90)
		local item = rollItem(rng, rarity, slot, itemLevel, hero and hero.ChampionId)
		items[i] = if item then { Item = item, Price = Vendors.Price(item) } else false
	end
	return { Epoch = epoch, Items = items }
end

local function stockOf(player: Player, vendorId: string): Stock
	local def = Vendors.Defs[vendorId]
	local epoch = Vendors.Epoch(vendorId)
	local perPlayer = stocks[player]
	if not perPlayer then
		perPlayer = {}
		stocks[player] = perPlayer
	end
	local stock = perPlayer[vendorId]
	if not stock or stock.Epoch ~= epoch then
		stock = rollStock(player, def, epoch)
		perPlayer[vendorId] = stock
	end
	return stock
end

local function buybackOf(player: Player, vendorId: string): { Offer }
	local perPlayer = buybacks[player]
	if not perPlayer then
		perPlayer = {}
		buybacks[player] = perPlayer
	end
	local list = perPlayer[vendorId]
	if not list then
		list = {}
		perPlayer[vendorId] = list
	end
	return list
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function publish(player: Player, gambled: any?)
	local session = open[player]
	if not session then
		return
	end
	local vendorId = session.VendorId
	local def = Vendors.Defs[vendorId]
	local stock = stockOf(player, vendorId)
	session.Epoch = stock.Epoch
	local stockView = table.create(#stock.Items, false)
	for i, offer in stock.Items do
		stockView[i] = if offer then { Item = offer.Item, Price = offer.Price } else false
	end
	local buyback = {}
	for i, offer in buybackOf(player, vendorId) do
		buyback[i] = { Item = offer.Item, Price = offer.Price }
	end
	local hero = heroOf(player)
	OnlineNet.Fire(player, "Vendor", {
		VendorId = vendorId,
		Name = def.Name,
		NpcId = session.NpcId,
		Stock = stockView,
		Buyback = buyback,
		GambleCost = if def.Gamble then Vendors.GambleCost(levelOf(hero)) else nil,
		GambleSlots = if def.Gamble then Vendors.GambleSlots else nil,
		Supplies = (function()
			local list = {}
			for _, supply in Vendors.Supplies or {} do
				local price = Vendors.SupplyPrice(supply.Id, levelOf(hero))
				if price then
					table.insert(list, { Id = supply.Id, Price = price })
				end
			end
			return list
		end)(),
		RefreshIn = Vendors.RefreshIn(vendorId),
		Gold = goldOf(player),
		Gambled = gambled,
	})
end

function VendorService.Close(player: Player)
	local session = open[player]
	open[player] = nil
	if session then
		OnlineNet.Fire(player, "Vendor", { VendorId = session.VendorId, Close = true })
	end
end

local function inRange(player: Player, session: any): boolean
	if not session.NpcId then
		return player:GetAttribute("InWorld") == true
	end
	local npcs = getNpcService()
	if not npcs or type(npcs.InRange) ~= "function" then
		return player:GetAttribute("InWorld") == true
	end
	local ok, near = pcall(npcs.InRange, player, session.NpcId, (Npcs and Npcs.ShopRange) or 22)
	return ok and near == true
end

function VendorService.Open(player: Player, vendorId: any, npcId: string?): boolean
	if not Vendors or type(vendorId) ~= "string" or not Vendors.Defs[vendorId] or not heroOf(player) then
		return false
	end
	local def = Vendors.Defs[vendorId]
	local session = { VendorId = vendorId, NpcId = npcId or def.Npc }
	if not inRange(player, session) then
		return false
	end
	open[player] = session
	publish(player)
	return true
end

-- The open session when the player is still in range (else closes it); nil when there is none.
local function session(player: Player): any?
	local s = open[player]
	if not s then
		return nil
	end
	if not inRange(player, s) then
		VendorService.Close(player)
		OnlineNet.Toast(player, "You walked away from the merchant.", "Warn")
		return nil
	end
	return s
end

-- One trade at a time per player (InventoryService calls can yield through ProfileService).
local function guarded(fn: (Player, ...any) -> ()): (Player, ...any) -> ()
	return function(player: Player, ...)
		if busy[player] then
			return
		end
		busy[player] = true
		local ok, err = pcall(fn, player, ...)
		busy[player] = nil
		if not ok then
			warnOnce("trade", `trade failed: {err}`)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function onBuy(player: Player, index: any, guid: any)
	local s = session(player)
	if not s or not OnlineNet.IsInt(index, 1, 64) or not OnlineNet.IsString(guid, 64) then
		return
	end
	local stock = stockOf(player, s.VendorId)
	local offer = stock.Items[index]
	if not offer or offer.Item.Guid ~= guid then
		publish(player) -- the stock rolled over: show the new one
		return
	end
	if freeSlots(player) < 1 then
		OnlineNet.Toast(player, "Your bag is full.", "Warn")
		return
	end
	if not spendGold(player, offer.Price) then
		OnlineNet.Toast(player, "You can't afford that.", "Warn")
		return
	end
	if not give(player, offer.Item) then
		addGold(player, offer.Price) -- refund
		OnlineNet.Toast(player, "That item couldn't be bought.", "Warn")
		return
	end
	stock.Items[index] = false
	publish(player)
end

local function onSell(player: Player, bagIndex: any)
	local s = session(player)
	if not s or not OnlineNet.IsInt(bagIndex, 1, BAG_SIZE) then
		return
	end
	local item = bagItem(player, bagIndex)
	if not item then
		return
	end
	local value = Vendors.SellValue(item)
	local taken = takeItem(player, bagIndex)
	if not taken then
		return
	end
	addGold(player, value)
	local list = buybackOf(player, s.VendorId)
	table.insert(list, 1, { Item = deepCopy(taken), Price = value })
	while #list > (Vendors.BuybackSize or 6) do
		table.remove(list)
	end
	publish(player)
end

local function onBuyback(player: Player, index: any, guid: any)
	local s = session(player)
	if not s or not OnlineNet.IsInt(index, 1, 16) or not OnlineNet.IsString(guid, 64) then
		return
	end
	local list = buybackOf(player, s.VendorId)
	local offer = list[index]
	if not offer or offer.Item.Guid ~= guid then
		publish(player)
		return
	end
	if freeSlots(player) < 1 then
		OnlineNet.Toast(player, "Your bag is full.", "Warn")
		return
	end
	if not spendGold(player, offer.Price) then
		OnlineNet.Toast(player, "You can't afford that.", "Warn")
		return
	end
	local item = deepCopy(offer.Item)
	item.Guid = HttpService:GenerateGUID(false) -- the sold Guid stays retired
	if not give(player, item) then
		addGold(player, offer.Price)
		OnlineNet.Toast(player, "That item couldn't be bought back.", "Warn")
		return
	end
	table.remove(list, index)
	publish(player)
end

local function onGamble(player: Player, slot: any)
	local s = session(player)
	if not s or not OnlineNet.IsOneOf(slot, Vendors.GambleSlots) then
		return
	end
	local def = Vendors.Defs[s.VendorId]
	if not def.Gamble then
		return
	end
	local hero = heroOf(player)
	if not hero then
		return
	end
	if freeSlots(player) < 1 then
		OnlineNet.Toast(player, "Your bag is full.", "Warn")
		return
	end
	local level = levelOf(hero)
	local cost = Vendors.GambleCost(level)
	-- roll first, so a failed roll never costs gold
	local rng = Random.new()
	local rarity = weighted(rng, Vendors.GambleWeights, RARITY_ORDER) or "Magic"
	local item = rollItem(rng, rarity, slot, level, hero.ChampionId)
	if not item then
		OnlineNet.Toast(player, "The crate is empty. Try another.", "Warn")
		return
	end
	if not spendGold(player, cost) then
		OnlineNet.Toast(player, "You can't afford the seal.", "Warn")
		return
	end
	if not give(player, item) then
		addGold(player, cost)
		OnlineNet.Toast(player, "The crate couldn't be opened.", "Warn")
		return
	end
	publish(player, item)
end

-- Supplies (healing potions): unlimited stock at Vendors.SupplyPrice for the hero's level
local function onBuySupply(player: Player, id: any, count: any)
	local s = session(player)
	if not s or not OnlineNet.IsString(id, 40) then
		return
	end
	local n = if OnlineNet.IsInt(count, 1, Vendors.SupplyMaxBuy or 20) then count else 1
	local price = Vendors.SupplyPrice(id, levelOf(heroOf(player)))
	local profession = getProfessionService()
	if not price or not profession then
		return
	end
	if not spendGold(player, price * n) then
		OnlineNet.Toast(player, "You can't afford that.", "Warn")
		return
	end
	local ok, given = call(profession, "GiveConsumable", player, id, n)
	if not ok or given == false then
		addGold(player, price * n)
		OnlineNet.Toast(player, "That couldn't be bought.", "Warn")
		return
	end
	publish(player)
end

function VendorService.Start()
	if started then
		return
	end
	started = true
	if not Vendors then
		return
	end
	OnlineNet.Start()
	OnlineNet.On("VendorBuy", guarded(onBuy))
	OnlineNet.On("VendorSell", guarded(onSell))
	OnlineNet.On("VendorBuyback", guarded(onBuyback))
	OnlineNet.On("Gamble", guarded(onGamble))
	OnlineNet.On("VendorBuySupply", guarded(onBuySupply))
	OnlineNet.On("VendorClose", function(player)
		open[player] = nil
	end)
	Players.PlayerRemoving:Connect(function(player)
		open[player] = nil
		stocks[player] = nil
		buybacks[player] = nil
		busy[player] = nil
	end)
	local function watch(player: Player)
		player:GetAttributeChangedSignal("InWorld"):Connect(function()
			if player:GetAttribute("InWorld") ~= true then
				VendorService.Close(player)
			end
		end)
	end
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	-- walking away closes the shop
	task.spawn(function()
		while true do
			task.wait(1)
			for player, s in open do
				if player.Parent ~= Players then
					open[player] = nil
				elseif not inRange(player, s) then
					VendorService.Close(player)
				elseif s.Epoch and s.Epoch ~= Vendors.Epoch(s.VendorId) then
					publish(player) -- a new stock period: show the new stock
				end
			end
		end
	end)
end

return VendorService
