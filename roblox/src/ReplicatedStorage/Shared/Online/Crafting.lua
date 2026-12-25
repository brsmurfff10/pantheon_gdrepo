-- Pantheon Online Forge rules (roblox/ONLINE.md "Section 3: loot that makes you shout"): salvage shards, affix
-- rerolls, item-level upgrades and crafting recipes. Shared and pure: CraftService (server) applies them with
-- validation; CraftUi (client) shows the same costs.
--
-- Shards (Hero.Shards = { [shardId] = count }): salvaging an item (InventoryService right-click salvage) still pays its
-- gold, and now also shards by rarity: Dust (Common / Magic / Rare), Veiled Shards (Rare and up), Godforged Embers
-- (Legendary, Set, Mythic).
--
--   Crafting.ShardOrder / Crafting.Shards[id] = { Id, Name, Color, Glyph }
--   Crafting.SalvageYield(item) -> { [shardId] = n }
--   Crafting.RerollCost(item) -> Cost?                cost of the next reroll on this item (nil: nothing to reroll)
--   Crafting.CanReroll(item, affixIndex) -> (boolean, reason?)
--       Rerolling locks the item to that affix: after the first reroll only the same affix may be rerolled again
--       (item.RerollIndex), and every reroll on the item makes the next dearer (item.Rerolls).
--   Crafting.RollAffix(item, affixIndex, rng) -> affix?   a fresh { Id, Tier, Value } for that place: same kind
--       (prefix / suffix), any stat the item's OTHER affixes don't have (the old stat may come back with a new value),
--       tier weighted toward the best the item level allows (like ItemGen), Mythic at its best tier and value.
--   Crafting.UpgradeTarget(item, heroLevel) -> number?   the level the next upgrade brings it to (nil: at the cap)
--   Crafting.UpgradeCost(item, heroLevel) -> Cost?
--   Crafting.Upgrade(item, newLevel) -> item           a copy at newLevel, flat stats (Armor, MaxHealth) rescaled
--   Crafting.Recipes / Crafting.RecipeOrder / Crafting.RecipeCost(recipeId, heroLevel) -> Cost?
--       Recipe = { Id, Name, Rarity, Gold, Shards, Text, NeedsPatron?, Slots? (the only base slots it makes) }:
--       "Patron" forges a piece of the pledged god's patron set (ItemSets Patron sets; CraftService checks the pledge)
--   Crafting.CanAfford(cost, gold, shards) -> boolean
--   Crafting.CostText(cost) -> string                   "● 120  Dust x4  Shard x1"
-- Cost = { Gold = number, Shards = { [shardId] = n } }

local Affixes = require(script.Parent.Affixes)
local StatSheet = require(script.Parent.StatSheet)
local Rarities = require(script.Parent.Rarities)

local Crafting = {}

Crafting.MAX_ITEM_LEVEL = 90 -- ItemGen.MAX_ITEM_LEVEL
Crafting.UPGRADE_STEP = 5

Crafting.ShardOrder = table.freeze({ "Dust", "Shard", "Ember" })
Crafting.Shards = table.freeze({
	Dust = table.freeze({ Id = "Dust", Name = "Arcane Dust", Color = Color3.fromRGB(170, 190, 255), Glyph = "●" }),
	Shard = table.freeze({ Id = "Shard", Name = "Veiled Shard", Color = Color3.fromRGB(242, 209, 76), Glyph = "♦" }),
	Ember = table.freeze({ Id = "Ember", Name = "Godforged Ember", Color = Color3.fromRGB(255, 138, 30), Glyph = "◆" }),
})

local SALVAGE = {
	Common = { Dust = 1 },
	Magic = { Dust = 2 },
	Rare = { Dust = 2, Shard = 1 },
	Legendary = { Shard = 2, Ember = 1 },
	Set = { Shard = 2, Ember = 1 },
	Mythic = { Shard = 4, Ember = 4 },
}

local REROLL = {
	Magic = { Dust = 4 },
	Rare = { Dust = 4, Shard = 1 },
	Legendary = { Shard = 2, Ember = 1 },
	Set = { Shard = 2, Ember = 1 },
	Mythic = { Ember = 2 },
}

local UPGRADE = {
	Common = { Dust = 2 },
	Magic = { Dust = 3 },
	Rare = { Dust = 4, Shard = 1 },
	Legendary = { Shard = 2, Ember = 1 },
	Set = { Shard = 2, Ember = 1 },
	Mythic = { Ember = 2 },
}

Crafting.RecipeOrder = table.freeze({ "Rare", "Legendary", "Set", "Patron" })
Crafting.Recipes = table.freeze({
	Rare = table.freeze({ Id = "Rare", Name = "Forge a Rare", Rarity = "Rare", Gold = 60, Shards = table.freeze({ Dust = 6, Shard = 3 }),
		Text = "A Rare item of the chosen slot at your level." }),
	Legendary = table.freeze({ Id = "Legendary", Name = "Forge a Legendary", Rarity = "Legendary", Gold = 400, Shards = table.freeze({ Shard = 6, Ember = 3 }),
		Text = "A Legendary of the chosen slot at your level: your class's powers come up twice as often." }),
	Set = table.freeze({ Id = "Set", Name = "Forge a Set piece", Rarity = "Set", Gold = 600, Shards = table.freeze({ Shard = 8, Ember = 5 }),
		Text = "A random set piece that fits the chosen slot, most likely from your class's set." }),
	-- ONLINE.md "Wave 9" Stream B: a piece of the pledged god's patron set (Helm, Chest, Amulet or Relic); needs a patron
	Patron = table.freeze({ Id = "Patron", Name = "Forge a Patron piece", Rarity = "Set", Gold = 700, Shards = table.freeze({ Shard = 8, Ember = 6 }),
		NeedsPatron = true, Slots = table.freeze({ "Helm", "Chest", "Amulet", "Relic" }),
		Text = "A piece of your patron god's set (Helm, Chest, Amulet or Relic). Pledge to a patron at level 25 first." }),
})

-- gold costs grow with level like salvage gold does
local function levelScale(level: number): number
	return 1 + 0.15 * (math.max(math.floor(level), 1) - 1)
end

local function scaled(base: { [string]: number }, mult: number): { [string]: number }
	local out = {}
	for id, n in base do
		out[id] = math.max(math.floor(n * mult + 0.5), 1)
	end
	return out
end

function Crafting.SalvageYield(item: any): { [string]: number }
	if type(item) ~= "table" then
		return {}
	end
	local out = table.clone(SALVAGE[item.Rarity] or SALVAGE.Common)
	local rank = Rarities.Index(item.Rarity)
	if rank >= 1 and rank <= 3 then
		-- higher-level whites, blues and yellows give a little more dust
		out.Dust = (out.Dust or 0) + math.floor((tonumber(item.ItemLevel) or 1) / 20)
	end
	return out
end

function Crafting.RerollCost(item: any): any?
	if type(item) ~= "table" or type(item.Affixes) ~= "table" or #item.Affixes == 0 then
		return nil
	end
	local base = REROLL[item.Rarity]
	if not base then
		return nil
	end
	local rerolls = math.max(math.floor(tonumber(item.Rerolls) or 0), 0)
	return {
		Gold = math.floor(40 * levelScale(tonumber(item.ItemLevel) or 1) * (1 + 0.5 * rerolls)),
		Shards = scaled(base, 1 + 0.5 * rerolls),
	}
end

function Crafting.CanReroll(item: any, affixIndex: any): (boolean, string?)
	if type(item) ~= "table" or type(item.Affixes) ~= "table" then
		return false, "Nothing to reroll."
	end
	if type(affixIndex) ~= "number" or affixIndex % 1 ~= 0 or affixIndex < 1 or affixIndex > #item.Affixes then
		return false, "Pick an affix to reroll."
	end
	if Crafting.RerollCost(item) == nil then
		return false, "This item can't be rerolled."
	end
	local locked = tonumber(item.RerollIndex)
	if locked and locked ~= affixIndex then
		return false, "This item is bound to the affix you rerolled before."
	end
	return true, nil
end

local TIER_WEIGHTS = { 3, 2, 1 } -- best allowed tier, one below, two below (ItemGen's)

local function finish(stat: string, value: number, itemLevel: number, isProc: boolean): number
	if isProc then
		return math.round(value)
	end
	if StatSheet.PowerScaled[stat] then
		return math.max(math.round(value * StatSheet.Power(itemLevel)), 1)
	end
	return math.round(value / 0.001) * 0.001
end

local function weighted<T>(rng: Random, options: { T }, weightOf: (T) -> number): T?
	local total = 0
	for _, option in options do
		total += math.max(weightOf(option), 0)
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber() * total
	for _, option in options do
		roll -= math.max(weightOf(option), 0)
		if roll <= 0 then
			return option
		end
	end
	return options[#options]
end

function Crafting.RollAffix(item: any, affixIndex: number, rng: Random): any?
	local current = item.Affixes[affixIndex]
	local currentDef = current and Affixes.Get(current.Id)
	if not currentDef then
		return nil
	end
	local level = math.clamp(math.floor(tonumber(item.ItemLevel) or 1), 1, Crafting.MAX_ITEM_LEVEL)
	local used: { [string]: boolean } = {}
	for i, affix in item.Affixes do
		local def = Affixes.Get(affix.Id)
		if i ~= affixIndex and def then
			used[def.Stat] = true
		end
	end
	local options = {}
	for _, affix in Affixes.ForSlot(item.Slot) do
		if affix.Kind == currentDef.Kind and not used[affix.Stat] and Affixes.AllowedTiers(affix.Id, level) > 0 then
			table.insert(options, affix)
		end
	end
	local picked = weighted(rng, options, function(a)
		return a.Weight * (if a.SlotWeight then a.SlotWeight[item.Slot] or 1 else 1)
	end)
	if not picked then
		return nil
	end
	local maxTier = Rarities.Defs[item.Rarity] and Rarities.Defs[item.Rarity].MaxTier == true
	local top = Affixes.AllowedTiers(picked.Id, level)
	local tier = top
	if not maxTier and top > 1 then
		local tiers = {}
		for i, w in TIER_WEIGHTS do
			if top - (i - 1) >= 1 then
				table.insert(tiers, { Tier = top - (i - 1), Weight = w })
			end
		end
		local choice = weighted(rng, tiers, function(t)
			return t.Weight
		end)
		tier = if choice then choice.Tier else top
	end
	local lo, hi = Affixes.Range(picked.Id, tier, item.Slot)
	local raw = if maxTier then hi else lo + (hi - lo) * rng:NextNumber()
	return { Id = picked.Id, Tier = math.max(tier, 1), Value = finish(picked.Stat, raw, level, picked.Proc == true) }
end

function Crafting.UpgradeTarget(item: any, heroLevel: number): number?
	if type(item) ~= "table" then
		return nil
	end
	local level = math.floor(tonumber(item.ItemLevel) or 1)
	local cap = math.min(math.floor(tonumber(heroLevel) or 1), Crafting.MAX_ITEM_LEVEL)
	if level >= cap then
		return nil
	end
	return math.min(level + Crafting.UPGRADE_STEP, cap)
end

function Crafting.UpgradeCost(item: any, heroLevel: number): any?
	local target = Crafting.UpgradeTarget(item, heroLevel)
	if not target then
		return nil
	end
	local base = UPGRADE[item.Rarity] or UPGRADE.Common
	local upgrades = math.max(math.floor(tonumber(item.Upgrades) or 0), 0)
	return {
		Gold = math.floor(30 * levelScale(target) * (1 + 0.25 * upgrades)),
		Shards = scaled(base, 1 + 0.25 * upgrades),
	}
end

-- A copy of `item` at `newLevel`: flat (level-powered) implicit and affix values rescale by the power ratio; tiers
-- stay (a later reroll can reach the higher tiers the new level allows).
function Crafting.Upgrade(item: any, newLevel: number): any
	local out = table.clone(item)
	local old = math.max(math.floor(tonumber(item.ItemLevel) or 1), 1)
	local level = math.clamp(math.floor(newLevel), 1, Crafting.MAX_ITEM_LEVEL)
	local ratio = StatSheet.Power(level) / math.max(StatSheet.Power(old), 1e-6)
	out.ItemLevel = level
	if type(item.Implicit) == "table" then
		out.Implicit = table.clone(item.Implicit)
		if StatSheet.PowerScaled[item.Implicit.Id] then
			out.Implicit.Value = math.max(math.round(item.Implicit.Value * ratio), 1)
		end
	end
	out.Affixes = {}
	for i, affix in item.Affixes or {} do
		local copy = table.clone(affix)
		local def = Affixes.Get(affix.Id)
		if def and StatSheet.PowerScaled[def.Stat] and def.Proc ~= true then
			copy.Value = math.max(math.round(affix.Value * ratio), 1)
		end
		out.Affixes[i] = copy
	end
	out.Upgrades = math.max(math.floor(tonumber(item.Upgrades) or 0), 0) + 1
	return out
end

function Crafting.RecipeCost(recipeId: any, heroLevel: number): any?
	local recipe = type(recipeId) == "string" and Crafting.Recipes[recipeId] or nil
	if not recipe then
		return nil
	end
	return { Gold = math.floor(recipe.Gold * levelScale(heroLevel)), Shards = table.clone(recipe.Shards) }
end

function Crafting.CanAfford(cost: any, gold: number?, shards: { [string]: number }?): boolean
	if type(cost) ~= "table" then
		return false
	end
	if (tonumber(gold) or 0) < (cost.Gold or 0) then
		return false
	end
	for id, n in cost.Shards or {} do
		if ((shards or {})[id] or 0) < n then
			return false
		end
	end
	return true
end

function Crafting.CostText(cost: any): string
	if type(cost) ~= "table" then
		return ""
	end
	local parts = {}
	if (cost.Gold or 0) > 0 then
		table.insert(parts, `● {cost.Gold} gold`)
	end
	for _, id in Crafting.ShardOrder do
		local n = cost.Shards and cost.Shards[id]
		if n and n > 0 then
			table.insert(parts, `{Crafting.Shards[id].Name} x{n}`)
		end
	end
	return table.concat(parts, "   ")
end

return table.freeze(Crafting)
