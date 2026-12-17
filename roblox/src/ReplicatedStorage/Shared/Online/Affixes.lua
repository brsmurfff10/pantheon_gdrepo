-- Pantheon Online affixes (roblox/ONLINE.md "Items" / "Stat sheet"): the prefix and suffix pools items roll from.
-- Shared: ItemGen rolls them on the server; tooltips show them (name, value, tier pips) on the client.
--
-- An affix: { Id, Stat, Kind = "Prefix"|"Suffix", Slots = { base slot = true }, Weight, SlotWeight?, SlotScale?,
--             Tiers = { { Level, Min, Max } }, Names = { low, mid, high } }
--   Stat        the stat-sheet key it adds to (StatSheet): Damage, CritChance, ..., or "Proc:<boonId>"
--   Tiers       1 = weakest. A tier can roll once the item level reaches its Level. Values are fractions for the
--               percentage stats; flat stats (StatSheet.PowerScaled: Armor, MaxHealth) are given at level power 1 and
--               ItemGen multiplies them by Power(item level).
--               Stat affixes have 10 tiers (levels 1, 6, 12, 20, 30, 40, 50, 58, 66, 74; strength x0.8 .. x1.12 of the
--               affix's nominal value, each tier +-10%). Proc affixes have 3: the value is the boon's rarity index
--               (1 Common at level 5, 2 Rare at 25, 3 Epic at 45), granted through BoonService's gear layer.
--   SlotScale   per base slot multiplier on the rolled value (a weapon's Damage prefix is bigger than a ring's)
--   SlotWeight  per base slot multiplier on the weight (move speed is common on boots)
--   Names       the word a Magic item's name uses: prefix adjectives ("Keen Bronze Kopis"), suffix phrases
--               ("... of Precision"); low / mid / high by tier
--
--   Affixes.Get(id) -> affix?
--   Affixes.ForSlot(slot) -> { affix }              every affix that can roll on that base slot (stable order)
--   Affixes.AllowedTiers(id, itemLevel) -> number   the best tier an item of that level can roll (0: none)
--   Affixes.Range(id, tier, slot?) -> (min, max)    the tier's range with the slot's scale (no level power)
--   Affixes.Name(id, tier) -> string                the Magic-name word for that tier
--   Affixes.TierCount(id) -> number

local Boons = require(script.Parent.Parent.Trials.Boons)

local Affixes = {}

Affixes.TierLevels = table.freeze({ 1, 6, 12, 20, 30, 40, 50, 58, 66, 74 })
Affixes.TierFactors = table.freeze({ 0.8, 0.84, 0.88, 0.92, 0.96, 1.0, 1.03, 1.06, 1.09, 1.12 })
Affixes.ProcTierLevels = table.freeze({ 5, 25, 45 })

local FLAT = { Armor = true, MaxHealth = true }

local function set(list: { string }): { [string]: boolean }
	local out = {}
	for _, slot in list do
		out[slot] = true
	end
	return table.freeze(out)
end

local function round(value: number, step: number): number
	return math.round(value / step) * step
end

local function tiers(stat: string, nominal: number)
	local out = {}
	local step = if FLAT[stat] then 0.5 else 0.001
	for t, level in Affixes.TierLevels do
		local mid = nominal * Affixes.TierFactors[t]
		local lo = math.max(round(mid * 0.9, step), step)
		table.insert(out, table.freeze({ Level = level, Min = lo, Max = math.max(round(mid * 1.1, step), lo) }))
	end
	return table.freeze(out)
end

local function stat(id: string, kind: string, nominal: number, weight: number, slots: { string }, names: { string }, extra: { [string]: any }?)
	local affix = {
		Id = id,
		Stat = id,
		Kind = kind,
		Slots = set(slots),
		Weight = weight,
		Tiers = tiers(id, nominal),
		Names = table.freeze(names),
		Nominal = nominal,
	}
	for k, value in extra or {} do
		affix[k] = value
	end
	return affix
end

local list = {
	-- ------------------------------------------------------------------ prefixes
	stat("Damage", "Prefix", 0.05, 10, { "Weapon", "Offhand", "Gloves", "Amulet", "Ring", "Relic" },
		{ "Keen", "Savage", "Godslaying" }, { SlotScale = table.freeze({ Weapon = 1.5 }) }),
	stat("DamageVsElites", "Prefix", 0.08, 5, { "Weapon", "Offhand", "Gloves", "Amulet", "Belt", "Relic" },
		{ "Hunter's", "Slayer's", "Monster-Bane" }),
	stat("DamageVsBosses", "Prefix", 0.08, 4, { "Weapon", "Offhand", "Helm", "Ring", "Relic" },
		{ "Challenger's", "Titan-Felling", "Godkiller's" }),
	stat("MaxHealth", "Prefix", 8, 10, { "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring" },
		{ "Hale", "Stalwart", "Titan's" }, { SlotScale = table.freeze({ Chest = 1.4, Belt = 1.3 }) }),
	stat("MaxHealthPct", "Prefix", 0.03, 6, { "Offhand", "Helm", "Chest", "Boots", "Belt", "Relic" },
		{ "Vital", "Enduring", "Deathless" }),
	stat("Armor", "Prefix", 3, 9, { "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt" },
		{ "Sturdy", "Bronze-Bound", "Adamant" }, { SlotScale = table.freeze({ Chest = 1.4, Offhand = 1.2 }) }),

	-- ------------------------------------------------------------------ suffixes
	stat("CritChance", "Suffix", 0.02, 8, { "Weapon", "Offhand", "Helm", "Gloves", "Amulet", "Ring" },
		{ "of Precision", "of the Hawk", "of Horus' Eye" }),
	stat("CritDamage", "Suffix", 0.1, 7, { "Weapon", "Gloves", "Amulet", "Ring", "Relic" },
		{ "of Wounding", "of Ruin", "of Annihilation" }),
	stat("CooldownReduction", "Suffix", 0.025, 6, { "Offhand", "Helm", "Gloves", "Amulet", "Ring", "Relic" },
		{ "of Alacrity", "of the Hourglass", "of Timelessness" }),
	stat("MoveSpeed", "Suffix", 0.03, 5, { "Boots", "Belt", "Amulet" },
		{ "of Striding", "of the Wind", "of Winged Feet" },
		{ SlotScale = table.freeze({ Boots = 1.6 }), SlotWeight = table.freeze({ Boots = 2.4 }) }),
	stat("Lifesteal", "Suffix", 0.01, 4, { "Weapon", "Gloves", "Amulet", "Ring" },
		{ "of Leeching", "of the Ghoul", "of Ammit" }),
	stat("Healing", "Suffix", 0.06, 5, { "Offhand", "Helm", "Chest", "Belt", "Amulet", "Relic" },
		{ "of Mending", "of the Harvest", "of Renewal" }),
	stat("GoldFind", "Suffix", 0.08, 4, { "Helm", "Gloves", "Boots", "Belt", "Amulet", "Ring", "Relic" },
		{ "of Coin", "of Plutus", "of Midas" }),
	stat("MagicFind", "Suffix", 0.05, 4, { "Helm", "Gloves", "Boots", "Belt", "Amulet", "Ring", "Relic" },
		{ "of Fortune", "of Tyche", "of Destiny" }),
}

-- Proc affixes: every Trials Proc boon (Shared/Trials/Boons), on the slots that suit its trigger.
local PROC_SLOTS = {
	Hit = { "Weapon", "Offhand", "Gloves", "Ring" },
	Kill = { "Helm", "Chest", "Amulet", "Relic" },
	Dash = { "Boots", "Belt", "Relic" },
}
local procTiers = {}
for t, level in Affixes.ProcTierLevels do
	table.insert(procTiers, table.freeze({ Level = level, Min = t, Max = t }))
end
table.freeze(procTiers)
for _, boon in Boons.List do
	if boon.Kind == "Proc" and boon.Champion == nil and PROC_SLOTS[boon.Effect.Trigger] then
		local id = "Proc:" .. boon.Id
		table.insert(list, {
			Id = id,
			Stat = id,
			Kind = "Suffix",
			Slots = set(PROC_SLOTS[boon.Effect.Trigger]),
			Weight = 0.9,
			Tiers = procTiers,
			Names = table.freeze({ "of " .. boon.Name, "of " .. boon.Name, "of " .. boon.Name }),
			BoonId = boon.Id,
			Proc = true,
		})
	end
end

local byId: { [string]: any } = {}
local bySlot: { [string]: { any } } = {}
for _, affix in list do
	assert(byId[affix.Id] == nil, `duplicate affix {affix.Id}`)
	table.freeze(affix)
	byId[affix.Id] = affix
	for slot in affix.Slots do
		bySlot[slot] = bySlot[slot] or {}
		table.insert(bySlot[slot], affix)
	end
end
for _, pool in bySlot do
	table.sort(pool, function(a, b)
		return a.Id < b.Id -- stable order: generation must be deterministic from the seed
	end)
end

Affixes.List = list
Affixes.ById = byId

function Affixes.Get(id: string?): any
	return if id then byId[id] else nil
end

function Affixes.ForSlot(slot: string): { any }
	return bySlot[slot] or {}
end

function Affixes.TierCount(id: string): number
	local affix = byId[id]
	return if affix then #affix.Tiers else 0
end

function Affixes.AllowedTiers(id: string, itemLevel: number): number
	local affix = byId[id]
	if not affix then
		return 0
	end
	local best = 0
	for t, tier in affix.Tiers do
		if itemLevel >= tier.Level then
			best = t
		end
	end
	return best
end

function Affixes.Range(id: string, tier: number, slot: string?): (number, number)
	local affix = byId[id]
	local entry = affix and affix.Tiers[math.clamp(tier, 1, #affix.Tiers)]
	if not entry then
		return 0, 0
	end
	local scale = if slot and affix.SlotScale then affix.SlotScale[slot] or 1 else 1
	return entry.Min * scale, entry.Max * scale
end

function Affixes.Name(id: string, tier: number): string
	local affix = byId[id]
	if not affix then
		return ""
	end
	-- the name bands stay those of the first 8 tiers (tiers 9-10, wave 5, are "high"), so existing items keep their names
	local span = math.min(#affix.Tiers, 8)
	local band = math.clamp(math.ceil(math.min(tier, span) / span * 3), 1, 3)
	return affix.Names[band] or affix.Names[1]
end

return Affixes
