-- Pantheon Online vendors (roblox/ONLINE.md "Overhaul: the Godforged" / Content): what merchants stock and what things
-- cost. Pure data and pure price functions, shared: the server's VendorService charges with them, the client's
-- VendorUi shows the same numbers.
--
--   Vendors.Defs[id] = { Id, Npc, Name, StockSize, Refresh (seconds), LevelSpread = { below, above },
--                        RarityWeights = { [rarity] = weight }, Gamble = true? }
--   Vendors.BuybackSize                  the last N items sold to a vendor can be bought back (this session)
--   Vendors.GambleSlots                  base slots a gamble can roll
--   Vendors.GambleWeights                rarity weights of a gambled item (never Common)
--   Vendors.Price(item) -> gold          what a vendor charges for an item
--   Vendors.SellValue(item) -> gold      what a vendor pays for it (always more than salvaging it)
--   Vendors.GambleCost(level) -> gold    one sealed crate at that hero level
--   Vendors.Epoch(vendorId, now?) -> number   the current stock period (stock rolls once per period)
--   Vendors.Supplies                     consumables every general vendor sells, unlimited (bot pass 2026-12-19):
--                                        { Id (Shared/Online/Professions consumable), MinLevel, Base, PerLevel }
--   Vendors.SupplyPrice(id, level) -> gold?   one of them at that hero level (nil when not sold / not yet unlocked)
--   Vendors.Mounts(vendorId) -> { mountId }     mounts this vendor sells (wave 3: Shared/Online/Mounts entries with
--                                               Unlock.Kind "Vendor"; MountService sells them, JournalUi / the
--                                               mount strip beside the shop shows them)

local Vendors = {}

Vendors.BuybackSize = 6
Vendors.GambleSlots = table.freeze({ "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring", "Relic" })
Vendors.GambleWeights = table.freeze({ Magic = 52, Rare = 38, Legendary = 10 })

Vendors.Defs = table.freeze({
	Merchant = table.freeze({
		Id = "Merchant",
		Npc = "Merchant",
		Name = "Djedi's Caravan",
		StockSize = 12,
		Refresh = 20 * 60,
		LevelSpread = table.freeze({ 1, 1 }),
		RarityWeights = table.freeze({ Common = 34, Magic = 48, Rare = 17, Legendary = 1 }),
		Gamble = true,
	}),
})

-- healing potions: minor from level 1, standard from 15, greater from 35 (superior and divine stay Alchemy-only)
Vendors.Supplies = table.freeze({
	table.freeze({ Id = "potion_minor", MinLevel = 1, Base = 10, PerLevel = 1.5 }),
	table.freeze({ Id = "potion_heal", MinLevel = 15, Base = 30, PerLevel = 4 }),
	table.freeze({ Id = "potion_greater", MinLevel = 35, Base = 80, PerLevel = 7 }),
})
Vendors.SupplyMaxBuy = 20 -- one purchase buys at most this many

function Vendors.SupplyPrice(id: any, level: number?): number?
	local l = math.clamp(math.floor(tonumber(level) or 1), 1, 90)
	for _, supply in Vendors.Supplies do
		if supply.Id == id then
			if l < supply.MinLevel then
				return nil
			end
			return math.floor(supply.Base + supply.PerLevel * l + 0.5)
		end
	end
	return nil
end

-- gold at item level 1, by rarity; prices grow with item level
local BASE_PRICE = { Common = 18, Magic = 55, Rare = 200, Legendary = 1400, Set = 1400, Mythic = 6000 }
local PRICE_LEVEL_SCALE = 0.2
-- the vendor pays this many times the salvage gold (Config.Online.SalvageGold), plus one
local SELL_MULT = 1.6
local SALVAGE_GOLD = { Common = 2, Magic = 5, Rare = 12, Legendary = 40, Set = 40, Mythic = 150 }
local SALVAGE_LEVEL_SCALE = 0.15

local function levelOf(item: any): number
	return math.clamp(math.floor(tonumber(type(item) == "table" and item.ItemLevel) or 1), 1, 90)
end

function Vendors.Price(item: any): number
	local rarity = type(item) == "table" and item.Rarity or "Common"
	local base = BASE_PRICE[rarity] or BASE_PRICE.Common
	return math.max(math.floor(base * (1 + PRICE_LEVEL_SCALE * (levelOf(item) - 1)) + 0.5), 1)
end

function Vendors.SellValue(item: any): number
	local rarity = type(item) == "table" and item.Rarity or "Common"
	local salvage = math.max(math.floor((SALVAGE_GOLD[rarity] or 1) * (1 + SALVAGE_LEVEL_SCALE * (levelOf(item) - 1))), 1)
	return math.floor(salvage * SELL_MULT) + 1
end

function Vendors.GambleCost(level: number?): number
	local l = math.clamp(math.floor(tonumber(level) or 1), 1, 90)
	return math.floor(120 * (1 + 0.25 * (l - 1)) + 0.5)
end

function Vendors.Epoch(vendorId: string, now: number?): number
	local def = Vendors.Defs[vendorId]
	local period = if def then def.Refresh else 1200
	return math.floor((now or os.time()) / period)
end

-- seconds until the next stock period
function Vendors.RefreshIn(vendorId: string, now: number?): number
	local def = Vendors.Defs[vendorId]
	local period = if def then def.Refresh else 1200
	local t = now or os.time()
	return period - (t % period)
end

-- mounts this vendor sells (Mounts.Defs with Unlock = { Kind = "Vendor", Vendor = vendorId }), by Order
function Vendors.Mounts(vendorId: string): { string }
	local out = {}
	local module = script.Parent:FindFirstChild("Mounts")
	local ok, Mounts = false, nil
	if module then
		ok, Mounts = pcall(require, module)
	end
	if ok and type(Mounts) == "table" then
		for _, def in Mounts.List() do
			if def.Unlock.Kind == "Vendor" and def.Unlock.Vendor == vendorId then
				table.insert(out, def.Id)
			end
		end
	end
	return out
end

return table.freeze(Vendors)
