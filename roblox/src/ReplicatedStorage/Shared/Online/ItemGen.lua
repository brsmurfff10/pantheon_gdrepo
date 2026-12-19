-- Pantheon Online item generator (roblox/ONLINE.md "Items"): pure and deterministic. The same (base, rarity, item
-- level, seed, legendary) always gives the same item, so an item could be rebuilt from its Seed. No GUIDs here:
-- the server's ItemService adds them (and is the only thing that creates items for players).
--
--   ItemGen.Generate(base, rarity, itemLevel, seed, opts?) -> Item (without Guid)
--       base: an ItemBases id or base table. opts: { Legendary = id?, ChampionId? }. Rolls the implicit, the
--       rarity's affix count (Shared/Online/Rarities) from the slot's pools (Shared/Online/Affixes: no stat twice,
--       prefix / suffix caps per rarity, tiers up to what the item level allows, weighted toward the best three),
--       and for Legendary / Mythic a legendary power of the base's slot (opts.Legendary if it fits; champion
--       legendaries only for opts.ChampionId). Mythic: every affix at its best allowed tier and best value.
--   ItemGen.RollDrop(sourceLevel, rng, opts?) -> Item (without Guid)
--       opts: { MagicFind?, Elite?, Boss?, ChampionId?, MinRarity?, AllowMythic?, Slot? }. Item level = source
--       level (+1 elite, +2 boss, 1..MAX_ITEM_LEVEL = 90); rarity by Rarities.Weights with magic find (+ELITE_MAGIC_FIND /
--       +BOSS_MAGIC_FIND); a Legendary picks its legendary first (any slot) and then a base of that slot; anything
--       else picks a slot by ItemBases.SlotWeights and the base by level band (PickBase).
--   ItemGen.PickBase(slot, itemLevel, rng) -> base   the highest band at or under the item level (25%: the band below)
--   ItemGen.RollRarity(rng, magicFind?, opts?) -> rarity
--
-- Item = { Base, Slot, Rarity, ItemLevel, Implicit = { Id, Value }?, Affixes = { { Id, Tier, Value } },
--          Legendary?, Seed }  (ONLINE.md; Slot is the base slot, "Ring" for rings)

local Rarities = require(script.Parent.Rarities)
local ItemBases = require(script.Parent.ItemBases)
local Affixes = require(script.Parent.Affixes)
local Legendaries = require(script.Parent.Legendaries)
local StatSheet = require(script.Parent.StatSheet)

local ItemGen = {}

ItemGen.MAX_ITEM_LEVEL = 90 -- MaxLevel 80 + elite / boss bonus, with headroom (was 70 at MaxLevel 60)
ItemGen.ELITE_MAGIC_FIND = 0.75 -- added to the killer's magic find for an elite's drops
ItemGen.BOSS_MAGIC_FIND = 2.5 -- and for a boss's
ItemGen.LOWER_BAND_CHANCE = 0.25
local TIER_WEIGHTS = { 3, 2, 1 } -- best allowed tier, one below, two below

local function round(value: number, step: number): number
	return math.round(value / step) * step
end

local function finish(stat: string, value: number, itemLevel: number, isProc: boolean): number
	if isProc then
		return math.round(value)
	end
	if StatSheet.PowerScaled[stat] then
		return math.max(math.round(value * StatSheet.Power(itemLevel)), 1)
	end
	return round(value, 0.001)
end

local function weightedPick<T>(rng: Random, options: { T }, weightOf: (T) -> number): T?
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

local function clampLevel(level: any): number
	return math.clamp(math.floor(tonumber(level) or 1), 1, ItemGen.MAX_ITEM_LEVEL)
end

function ItemGen.PickBase(slot: string, itemLevel: number, rng: Random): any
	local bases = ItemBases.ForSlot(slot)
	local best = 0
	for i, b in bases do
		if b.Level <= itemLevel then
			best = i
		end
	end
	if best == 0 then
		return bases[1]
	end
	if best > 1 and rng:NextNumber() < ItemGen.LOWER_BAND_CHANCE then
		best -= 1
	end
	return bases[best]
end

function ItemGen.RollRarity(rng: Random, magicFind: number?, opts: { [string]: any }?): string
	local weights = Rarities.Weights(magicFind, opts)
	return weightedPick(rng, Rarities.Order, function(name)
		return weights[name] or 0
	end) or "Common"
end

local function rollTier(rng: Random, top: number, maxTier: boolean): number
	if maxTier or top <= 1 then
		return math.max(top, 1)
	end
	local options = {}
	for i, w in TIER_WEIGHTS do
		local tier = top - (i - 1)
		if tier >= 1 then
			table.insert(options, { Tier = tier, Weight = w })
		end
	end
	local picked = weightedPick(rng, options, function(o)
		return o.Weight
	end)
	return if picked then picked.Tier else top
end

local function rollAffixes(rng: Random, slot: string, itemLevel: number, rarityDef: any, count: number): { any }
	local out = {}
	local usedStat: { [string]: boolean } = {}
	local prefixes, suffixes = 0, 0
	local pool = Affixes.ForSlot(slot)
	for _ = 1, count do
		local options = {}
		for _, affix in pool do
			local capped = if affix.Kind == "Prefix" then prefixes >= rarityDef.MaxPrefix else suffixes >= rarityDef.MaxSuffix
			if not capped and not usedStat[affix.Stat] and Affixes.AllowedTiers(affix.Id, itemLevel) > 0 then
				table.insert(options, affix)
			end
		end
		local affix = weightedPick(rng, options, function(a)
			return a.Weight * (if a.SlotWeight then a.SlotWeight[slot] or 1 else 1)
		end)
		if not affix then
			break
		end
		usedStat[affix.Stat] = true
		if affix.Kind == "Prefix" then
			prefixes += 1
		else
			suffixes += 1
		end
		local tier = rollTier(rng, Affixes.AllowedTiers(affix.Id, itemLevel), rarityDef.MaxTier == true)
		local lo, hi = Affixes.Range(affix.Id, tier, slot)
		local raw = if rarityDef.MaxTier then hi else lo + (hi - lo) * rng:NextNumber()
		table.insert(out, { Id = affix.Id, Tier = tier, Value = finish(affix.Stat, raw, itemLevel, affix.Proc == true) })
	end
	return out
end

local function pickLegendary(rng: Random, slot: string, itemLevel: number, championId: string?, wanted: string?): string?
	local entry = Legendaries.Get(wanted)
	if entry and entry.Slot == slot and Legendaries.CanUse(entry.Id, championId) then
		return entry.Id
	end
	local options = Legendaries.ForSlot(slot, itemLevel, championId)
	if #options == 0 then
		options = Legendaries.ForSlot(slot, ItemGen.MAX_ITEM_LEVEL, championId) -- ignore MinLevel rather than lose it
	end
	local picked = weightedPick(rng, options, function(o)
		return if o.Champion ~= nil or o.Class ~= nil then 2 else 1
	end)
	return if picked then picked.Id else nil
end

function ItemGen.Generate(baseRef: any, rarity: string?, itemLevel: number?, seed: number?, opts: { [string]: any }?): any
	local base = if type(baseRef) == "table" then baseRef else ItemBases.Get(baseRef)
	assert(base, `ItemGen.Generate: unknown base {tostring(baseRef)}`)
	local options = opts or {}
	local level = clampLevel(itemLevel)
	local itemSeed = math.floor(tonumber(seed) or 0)
	local rng = Random.new(itemSeed)
	local rarityName = if Rarities.IsRarity(rarity) then rarity :: string else "Common"
	local rarityDef = Rarities.Defs[rarityName]

	local implicit = nil
	if base.Implicit then
		local spec = base.Implicit
		local raw = if rarityDef.MaxTier then spec.Max else spec.Min + (spec.Max - spec.Min) * rng:NextNumber()
		implicit = { Id = spec.Id, Value = finish(spec.Id, raw, level, false) }
	end

	local legendary = nil
	if rarityDef.Power then
		legendary = pickLegendary(rng, base.Slot, level, options.ChampionId, options.Legendary)
		if not legendary then
			rarityName = "Rare" -- no power fits this slot: a Rare rather than a powerless Legendary
			rarityDef = Rarities.Defs.Rare
		end
	end

	local count = rng:NextInteger(rarityDef.Affixes.Min, math.max(rarityDef.Affixes.Max, rarityDef.Affixes.Min))
	local affixes = if count > 0 then rollAffixes(rng, base.Slot, level, rarityDef, count) else {}

	return {
		Base = base.Id,
		Slot = base.Slot,
		Rarity = rarityName,
		ItemLevel = level,
		Implicit = implicit,
		Affixes = affixes,
		Legendary = legendary,
		Seed = itemSeed,
	}
end

function ItemGen.RollDrop(sourceLevel: number, rng: Random, opts: { [string]: any }?): any
	local options = opts or {}
	local bonus = if options.Boss then 2 elseif options.Elite then 1 else 0
	local level = clampLevel((tonumber(sourceLevel) or 1) + bonus)
	local magicFind = (tonumber(options.MagicFind) or 0)
		+ (if options.Elite then ItemGen.ELITE_MAGIC_FIND else 0)
		+ (if options.Boss then ItemGen.BOSS_MAGIC_FIND else 0)
	local rarity = ItemGen.RollRarity(rng, magicFind, { AllowMythic = options.AllowMythic, MinRarity = options.MinRarity })

	local slot: string? = options.Slot
	local legendaryId: string? = nil
	if Rarities.Defs[rarity].Power then
		local pool = {}
		for _, entry in Legendaries.Eligible(level, options.ChampionId) do
			if slot == nil or entry.Slot == slot then
				table.insert(pool, entry)
			end
		end
		local picked = weightedPick(rng, pool, function(o)
			-- your own champion's legendaries come up a little more often
			return if o.Champion ~= nil or o.Class ~= nil then 2 else 1
		end)
		if picked then
			legendaryId = picked.Id
			slot = picked.Slot
		else
			rarity = "Rare"
		end
	end
	if slot == nil then
		slot = weightedPick(rng, ItemBases.Slots, function(name)
			return ItemBases.SlotWeights[name] or 1
		end) or "Weapon"
	end
	local base = ItemGen.PickBase(slot :: string, level, rng)
	local seed = rng:NextInteger(1, 2147483646)
	return ItemGen.Generate(base, rarity, level, seed, { Legendary = legendaryId, ChampionId = options.ChampionId })
end

return ItemGen
