-- Pantheon Online items on the server (roblox/ONLINE.md "Items"): a thin wrapper over Shared/Online/ItemGen that
-- gives every item its GUID and seed. Only the server creates items; LootService and InventoryService (debug grants)
-- call this, and nothing here touches a profile.
--
--   ItemService.RollDrop(sourceLevel, opts?) -> Item?     a drop for a source of that level. opts as ItemGen.RollDrop
--                                                         ({ MagicFind?, Elite?, Boss?, ChampionId?, MinRarity?,
--                                                         AllowMythic?, Slot? }). nil only if generation failed.
--   ItemService.Create(baseId, rarity, itemLevel, opts?) -> Item    a specific item (debug grants, quest rewards);
--                                                         opts: { Legendary?, ChampionId? }. Errors on an unknown base.
--   ItemService.Grant(rarity?, slot?, itemLevel, opts?) -> Item?    a random base of that slot (debug "DebugGrantItem")
--   ItemService.SalvageValue(item) -> number              gold for salvaging it (InventoryService's formula)
--   ItemService.Name(item) -> string                      ItemNames.Get
--   ItemService.NewSeed() -> number

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Online = ReplicatedStorage.Shared.Online
local ItemGen = require(Online.ItemGen)
local ItemBases = require(Online.ItemBases)
local Rarities = require(Online.Rarities)
local ItemNames = require(Online.ItemNames)

local ItemService = {}

local rng = Random.new()

function ItemService.NewSeed(): number
	return rng:NextInteger(1, 2147483646)
end

local function stamp(item: any): any
	item.Guid = HttpService:GenerateGUID(false)
	return item
end

function ItemService.RollDrop(sourceLevel: number, opts: { [string]: any }?): any?
	local ok, item = pcall(ItemGen.RollDrop, sourceLevel, Random.new(ItemService.NewSeed()), opts)
	if not ok then
		warn(`[ItemService] drop roll failed: {item}`)
		return nil
	end
	return stamp(item)
end

function ItemService.Create(baseId: string, rarity: string?, itemLevel: number?, opts: { [string]: any }?): any
	local item = ItemGen.Generate(baseId, rarity or "Common", itemLevel or 1, ItemService.NewSeed(), opts)
	return stamp(item)
end

function ItemService.Grant(rarity: string?, slot: string?, itemLevel: number?, opts: { [string]: any }?): any?
	local level = math.clamp(math.floor(tonumber(itemLevel) or 1), 1, ItemGen.MAX_ITEM_LEVEL)
	local wanted = if Rarities.IsRarity(rarity) then rarity else nil
	local baseSlot = if type(slot) == "string" then slot else nil
	if baseSlot == "Ring1" or baseSlot == "Ring2" then
		baseSlot = "Ring"
	end
	if baseSlot and not table.find(ItemBases.Slots, baseSlot) then
		baseSlot = nil
	end
	if wanted == nil then
		local options = table.clone(opts or {})
		options.Slot = baseSlot
		return ItemService.RollDrop(level, options)
	end
	local seeded = Random.new(ItemService.NewSeed())
	if baseSlot == nil then
		baseSlot = ItemBases.Slots[seeded:NextInteger(1, #ItemBases.Slots)]
	end
	local base = ItemGen.PickBase(baseSlot :: string, level, seeded)
	local ok, item = pcall(ItemGen.Generate, base, wanted, level, seeded:NextInteger(1, 2147483646), opts)
	if not ok then
		warn(`[ItemService] grant failed: {item}`)
		return nil
	end
	return stamp(item)
end

-- Same formula as InventoryService's salvage: Config.Online.SalvageGold[rarity] * (1 + SalvageLevelScale * (level - 1)),
-- floored (falls back to Rarities.Defs[r].Salvage and 0.15 when Config.Online lacks them).
function ItemService.SalvageValue(item: any): number
	if type(item) ~= "table" then
		return 0
	end
	local online = (Config :: any).Online or {}
	local table_ = if type(online.SalvageGold) == "table" then online.SalvageGold else nil
	local def = Rarities.Defs[item.Rarity] or Rarities.Defs.Common
	local gold = if table_ and type(table_[item.Rarity]) == "number" then table_[item.Rarity] else def.Salvage
	local scale = if type(online.SalvageLevelScale) == "number" then online.SalvageLevelScale else 0.15
	local level = math.max(math.floor(tonumber(item.ItemLevel) or 1), 1)
	return math.max(math.floor(gold * (1 + scale * (level - 1))), 1)
end

function ItemService.Name(item: any): string
	return ItemNames.Get(item)
end

return ItemService
