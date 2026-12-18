-- Pantheon Online: the Agora Exchange (roblox/ONLINE.md "The Agora Exchange"). Shared rules for the player market and
-- direct trades: who may sell what, the price bounds, durations, the listing deposit and the sale tax, the browse
-- categories and filters, the soulbound rule, the price-history key and the search text. Pure data + pure functions:
-- the server (Services/Online/ExchangeService, TradeService, GuildService) enforces them, the client
-- (Controllers/Online/ExchangeUi) shows them.
--
--   Exchange.MaxListings, MinPrice, MaxPrice, TaxRate, Durations = { 12, 24, 48 } (hours), DepositRate[hours]
--   Exchange.Deposit(price, hours) -> gold        lost on expiry / cancel, refunded on a sale
--   Exchange.Tax(price) -> gold                   kept from the seller's proceeds (the gold sink)
--   Exchange.Proceeds(price, deposit) -> gold     what the seller collects after a sale (price - tax + deposit)
--   Exchange.IsBound(item) -> (boolean, reason?)  soulbound gear can't be listed, traded or banked
--   Exchange.Categories                           { { Id, Label, Glyph } } in display order ("All" first)
--   Exchange.CategoryOf(listing) -> id            the browse category of a listing summary (its index shard)
--   Exchange.StackDef(kind, id) -> def?           the material / consumable a stack listing holds
--   Exchange.NameOf(listing) -> string            display / search name
--   Exchange.HistoryKey(listing) -> string        "<base>|<rarity>" for gear, "<kind>:<id>" for stacks
--   Exchange.UnitPrice(listing) -> number         price per item (stacks: per unit)
--   Exchange.StatKeys(item) -> { [statKey] = true }
--   Exchange.ClassUsable(item, classId) -> boolean
--   Exchange.Matches(listing, query, classId?) -> boolean   query = Exchange.CleanQuery(raw)
--   Exchange.CleanQuery(raw) -> query             validated copy of a client query (server) / defaults (client)
--   Exchange.Sorts                                { "Price", "PriceDesc", "Level", "Newest" }
--   Exchange.SortFn(sort) -> (a, b) -> boolean   by the buyout (total) price, item level or newest
--
-- A listing summary (what browse rows carry; the server's index value and the client's row):
--   { Id, Seller (userId), SellerName, Kind = "Item" | "Material" | "Consumable", Item?, StackId?, Count?,
--     Price (total), Created, Expires, Level (item level or the material tier) }

local Rarities = require(script.Parent.Rarities)
local ItemSets = require(script.Parent.ItemSets)
local Legendaries = require(script.Parent.Legendaries)
local ItemNames = require(script.Parent.ItemNames)
local Professions = require(script.Parent.Professions)
local StatSheet = require(script.Parent.StatSheet)
local Affixes = require(script.Parent.Affixes)

local Exchange = {}

Exchange.MaxListings = 20 -- active listings per hero (sold / expired ones waiting in the mailbox don't count)
Exchange.MinPrice = 1
Exchange.MaxPrice = 10_000_000
Exchange.TaxRate = 0.05
Exchange.Durations = table.freeze({ 12, 24, 48 })
Exchange.DefaultDuration = 24
-- the deposit as a share of the buyout price, by duration; at least 1 gold, at most MaxDeposit
Exchange.DepositRate = table.freeze({ [12] = 0.01, [24] = 0.02, [48] = 0.03 })
Exchange.MaxDeposit = 50_000
Exchange.MaxStack = 9999 -- per stack listing (Professions.StackCap)
Exchange.PageSize = 10
Exchange.HistorySize = 20
Exchange.BrokerRange = 18 -- studs from an Agora Broker (or anywhere inside a town's safe zone)
Exchange.Rarities = Rarities and Rarities.Order or { "Common", "Magic", "Rare", "Legendary", "Set", "Mythic" }

Exchange.Categories = table.freeze({
	table.freeze({ Id = "All", Label = "Everything", Glyph = "◆" }),
	table.freeze({ Id = "Weapon", Label = "Weapons", Glyph = "⚔" }),
	table.freeze({ Id = "Offhand", Label = "Off-hands", Glyph = "◈" }),
	table.freeze({ Id = "Helm", Label = "Helms", Glyph = "★" }),
	table.freeze({ Id = "Chest", Label = "Chests", Glyph = "◆" }),
	table.freeze({ Id = "Gloves", Label = "Gloves", Glyph = "◇" }),
	table.freeze({ Id = "Boots", Label = "Boots", Glyph = "▼" }),
	table.freeze({ Id = "Belt", Label = "Belts", Glyph = "●" }),
	table.freeze({ Id = "Amulet", Label = "Amulets", Glyph = "♦" }),
	table.freeze({ Id = "Ring", Label = "Rings", Glyph = "●" }),
	table.freeze({ Id = "Relic", Label = "Relics", Glyph = "★" }),
	table.freeze({ Id = "Material", Label = "Materials", Glyph = "◆" }),
	table.freeze({ Id = "Consumable", Label = "Consumables", Glyph = "✚" }),
})
local CATEGORY_SET: { [string]: boolean } = {}
for _, c in Exchange.Categories do
	CATEGORY_SET[c.Id] = true
end
Exchange.IndexCategories = (function(): { string }
	local list = {}
	for _, c in Exchange.Categories do
		if c.Id ~= "All" then
			table.insert(list, c.Id)
		end
	end
	return table.freeze(list)
end)()

-- Stats the browse filter offers (StatSheet keys).
Exchange.FilterStats = table.freeze({
	"Damage", "CritChance", "CritDamage", "CooldownReduction", "MoveSpeed", "Armor", "MaxHealth", "MaxHealthPct",
	"Lifesteal", "Healing", "DamageVsElites", "DamageVsBosses", "GoldFind", "MagicFind",
})
local STAT_SET: { [string]: boolean } = {}
for _, k in Exchange.FilterStats do
	STAT_SET[k] = true
end

Exchange.Sorts = table.freeze({ "Price", "PriceDesc", "Level", "Newest" })
local SORT_SET: { [string]: boolean } = { Price = true, PriceDesc = true, Level = true, Newest = true }

----------------------------------------------------------------------------------------------------
-- Money
----------------------------------------------------------------------------------------------------

function Exchange.ValidPrice(price: any): boolean
	return typeof(price) == "number" and price == price and price % 1 == 0 and price >= Exchange.MinPrice and price <= Exchange.MaxPrice
end

function Exchange.ValidDuration(hours: any): boolean
	return Exchange.DepositRate[hours] ~= nil
end

function Exchange.Deposit(price: number, hours: number): number
	local rate = Exchange.DepositRate[hours] or Exchange.DepositRate[Exchange.DefaultDuration]
	return math.clamp(math.floor(price * rate), 1, Exchange.MaxDeposit)
end

function Exchange.Tax(price: number): number
	return math.floor(price * Exchange.TaxRate)
end

function Exchange.Proceeds(price: number, deposit: number): number
	return price - Exchange.Tax(price) + deposit
end

----------------------------------------------------------------------------------------------------
-- Soulbound
----------------------------------------------------------------------------------------------------

-- Soulbound gear stays with the hero who earned it: no Exchange, no trade, no guild bank (vendors, salvage, the stash
-- and the Forge still take it).
--   * Raiment of the Unlit (any RaidOnly set piece): raid loot must be earned in the raid;
--   * Mythic items (the 1-in-5,000 chase drop);
--   * anything carrying Bound = true: quest rewards (QuestService) and Melinoë's Umbral Caches (RaidService).
-- Legendaries and world sets trade freely: they are what the market is for.
function Exchange.IsBound(item: any): (boolean, string?)
	if type(item) ~= "table" then
		return false, nil
	end
	if item.Bound == true then
		return true, "Soulbound"
	end
	if item.Rarity == "Mythic" then
		return true, "Mythic items are soulbound"
	end
	local set = item.Set and ItemSets.Get(item.Set)
	if set and set.RaidOnly then
		return true, "Raid gear is soulbound"
	end
	return false, nil
end

----------------------------------------------------------------------------------------------------
-- Listings
----------------------------------------------------------------------------------------------------

function Exchange.StackDef(kind: any, id: any): any
	if kind == "Material" then
		return Professions.Material(id)
	elseif kind == "Consumable" then
		return Professions.Consumable(id)
	end
	return nil
end

function Exchange.CategoryOf(listing: any): string
	if type(listing) ~= "table" then
		return "Weapon"
	end
	if listing.Kind == "Material" or listing.Kind == "Consumable" then
		return listing.Kind
	end
	local slot = type(listing.Item) == "table" and listing.Item.Slot
	return if typeof(slot) == "string" and CATEGORY_SET[slot] then slot else "Relic"
end

function Exchange.NameOf(listing: any): string
	if type(listing) ~= "table" then
		return "?"
	end
	if listing.Kind == "Item" then
		local ok, name = pcall(ItemNames.Get, listing.Item)
		return if ok and typeof(name) == "string" then name else "Item"
	end
	local def = Exchange.StackDef(listing.Kind, listing.StackId)
	return if def then def.Name else tostring(listing.StackId)
end

function Exchange.HistoryKey(listing: any): string
	if type(listing) == "table" and listing.Kind == "Item" and type(listing.Item) == "table" then
		return `{listing.Item.Base}|{listing.Item.Rarity}`
	elseif type(listing) == "table" then
		return `{listing.Kind}:{listing.StackId}`
	end
	return "?"
end

function Exchange.UnitPrice(listing: any): number
	local price = tonumber(listing and listing.Price) or 0
	if listing and listing.Kind ~= "Item" then
		return price / math.max(tonumber(listing.Count) or 1, 1)
	end
	return price
end

function Exchange.StatKeys(item: any): { [string]: boolean }
	local keys = {}
	if type(item) ~= "table" then
		return keys
	end
	local ok, sheet = pcall(StatSheet.FromItem, item)
	if ok and type(sheet) == "table" then
		for key in sheet do
			keys[key] = true
		end
		return keys
	end
	if type(item.Implicit) == "table" and typeof(item.Implicit.Id) == "string" then
		keys[item.Implicit.Id] = true
	end
	for _, affix in (type(item.Affixes) == "table" and item.Affixes) or {} do
		local def = type(affix) == "table" and Affixes.Get(affix.Id)
		if def and def.Stat then
			keys[def.Stat] = true
		end
	end
	return keys
end

-- Whether a hero of `classId` can use the item's power: class legendaries and class sets only work for their class
-- (anyone may still wear them for the stats; the filter hides them).
function Exchange.ClassUsable(item: any, classId: string?): boolean
	if type(item) ~= "table" or not classId then
		return true
	end
	if item.Legendary and not Legendaries.CanUse(item.Legendary, classId) then
		return false
	end
	if item.Set and not ItemSets.Works(item.Set, classId) then
		return false
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- Queries
----------------------------------------------------------------------------------------------------

export type Query = {
	Text: string,
	Category: string,
	Rarities: { [string]: boolean }?, -- nil: any
	MinLevel: number,
	MaxLevel: number,
	Stat: string?,
	Usable: boolean,
	Sort: string,
	Page: number,
}

-- A validated copy of a client query (anything malformed falls back to its default).
function Exchange.CleanQuery(raw: any): Query
	local q = if type(raw) == "table" then raw else {}
	local text = if typeof(q.Text) == "string" and utf8.len(q.Text) ~= nil then string.lower(string.sub(q.Text, 1, 40)) else ""
	text = string.gsub(text, "^%s+", "")
	text = string.gsub(text, "%s+$", "")
	local rarities: { [string]: boolean }? = nil
	if type(q.Rarities) == "table" then
		local set = {}
		local any = false
		for _, r in Exchange.Rarities do
			if q.Rarities[r] == true then
				set[r] = true
				any = true
			end
		end
		rarities = if any then set else nil
	end
	local function level(v: any, default: number): number
		return if typeof(v) == "number" and v == v then math.clamp(math.floor(v), 1, 100) else default
	end
	local minLevel, maxLevel = level(q.MinLevel, 1), level(q.MaxLevel, 100)
	if minLevel > maxLevel then
		minLevel, maxLevel = maxLevel, minLevel
	end
	return {
		Text = text,
		Category = if typeof(q.Category) == "string" and CATEGORY_SET[q.Category] then q.Category else "All",
		Rarities = rarities,
		MinLevel = minLevel,
		MaxLevel = maxLevel,
		Stat = if typeof(q.Stat) == "string" and STAT_SET[q.Stat] then q.Stat else nil,
		Usable = q.Usable == true,
		Sort = if typeof(q.Sort) == "string" and SORT_SET[q.Sort] then q.Sort else "Price",
		Page = if typeof(q.Page) == "number" and q.Page == q.Page then math.clamp(math.floor(q.Page), 1, 1000) else 1,
	}
end

function Exchange.Matches(listing: any, query: Query, classId: string?): boolean
	if type(listing) ~= "table" then
		return false
	end
	if query.Category ~= "All" and Exchange.CategoryOf(listing) ~= query.Category then
		return false
	end
	local isItem = listing.Kind == "Item" and type(listing.Item) == "table"
	if query.Rarities then
		local rarity = if isItem then listing.Item.Rarity else nil
		if not (rarity and query.Rarities[rarity]) then
			return false
		end
	end
	local level = tonumber(listing.Level) or 1
	if isItem and (level < query.MinLevel or level > query.MaxLevel) then
		return false
	end
	if query.Stat then
		if not isItem or not Exchange.StatKeys(listing.Item)[query.Stat] then
			return false
		end
	end
	if query.Usable and isItem and not Exchange.ClassUsable(listing.Item, classId) then
		return false
	end
	if query.Text ~= "" then
		local name = string.lower(Exchange.NameOf(listing))
		if not string.find(name, query.Text, 1, true) then
			local base = if isItem then string.lower(tostring(listing.Item.Base)) else ""
			local seller = string.lower(tostring(listing.SellerName or ""))
			if not (string.find(base, query.Text, 1, true) or string.find(seller, query.Text, 1, true)) then
				return false
			end
		end
	end
	return true
end

function Exchange.SortFn(sort: string): (any, any) -> boolean
	if sort == "PriceDesc" then
		return function(a, b)
			local pa, pb = tonumber(a.Price) or 0, tonumber(b.Price) or 0
			if pa ~= pb then
				return pa > pb
			end
			return a.Id < b.Id
		end
	elseif sort == "Level" then
		return function(a, b)
			local la, lb = tonumber(a.Level) or 0, tonumber(b.Level) or 0
			if la ~= lb then
				return la > lb
			end
			return (tonumber(a.Price) or 0) < (tonumber(b.Price) or 0)
		end
	elseif sort == "Newest" then
		return function(a, b)
			local ca, cb = tonumber(a.Created) or 0, tonumber(b.Created) or 0
			if ca ~= cb then
				return ca > cb
			end
			return a.Id < b.Id
		end
	end
	return function(a, b)
		local pa, pb = tonumber(a.Price) or 0, tonumber(b.Price) or 0
		if pa ~= pb then
			return pa < pb
		end
		return a.Id < b.Id
	end
end

return table.freeze(Exchange)
