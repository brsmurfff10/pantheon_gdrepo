-- Pantheon Online item rarities (roblox/ONLINE.md "Items"): order, colours, affix counts, drop weights and salvage
-- gold. Shared: the server's ItemGen / LootService and the client's tooltips and loot beams read it.
--
--   Rarities.Order                 { "Common", "Magic", "Rare", "Legendary", "Set", "Mythic" } (worst to best)
--   Rarities.Defs[r]               { Name, Color, Affixes = {Min, Max}, MaxPrefix, MaxSuffix, Power (has a legendary
--                                    power), MaxTier (Mythic: every affix at its best allowed tier, best value),
--                                    Weight (drop weight before magic find), Salvage (gold at item level 1) }
--   Rarities.Index(r) -> number    1..6 (0 if unknown); Rarities.IsRarity(r) -> boolean
--   Rarities.Color(r) -> Color3
--   Rarities.Weights(magicFind, opts) -> { [r]: number }   drop weights with magic find applied (see below)
--
-- Magic find multiplies the weight of every rarity above Common by (1 + MagicFind), and Rare and above by a further
-- (1 + MagicFind / 2), so it shifts drops up without ever making Commons vanish. Set never comes out of this roll
-- (weight 0): set pieces (Shared/Online/ItemSets) drop from their own roll on bosses / elites / rifts
-- (CraftService.RollSetDrop). Mythic only drops when opts.AllowMythic is set (wave 1: debug grants only).

local Rarities = {}

Rarities.Order = table.freeze({ "Common", "Magic", "Rare", "Legendary", "Set", "Mythic" })

local function def(t)
	return table.freeze(t)
end

Rarities.Defs = table.freeze({
	Common = def({
		Name = "Common", Color = Color3.fromHex("C8C8C8"),
		Affixes = table.freeze({ Min = 0, Max = 0 }), MaxPrefix = 0, MaxSuffix = 0,
		Weight = 60, Salvage = 2,
	}),
	Magic = def({
		Name = "Magic", Color = Color3.fromHex("5A8CFF"),
		Affixes = table.freeze({ Min = 1, Max = 2 }), MaxPrefix = 1, MaxSuffix = 1,
		Weight = 30, Salvage = 6,
	}),
	Rare = def({
		Name = "Rare", Color = Color3.fromHex("F2D14C"),
		Affixes = table.freeze({ Min = 3, Max = 4 }), MaxPrefix = 2, MaxSuffix = 2,
		Weight = 8.5, Salvage = 18,
	}),
	Legendary = def({
		Name = "Legendary", Color = Color3.fromHex("FF8A1E"),
		Affixes = table.freeze({ Min = 4, Max = 4 }), MaxPrefix = 2, MaxSuffix = 2, Power = true,
		Weight = 1.3, Salvage = 60,
	}),
	Set = def({
		-- 4 affixes + its set's bonuses (Shared/Online/ItemSets); dropped by its own roll, never by weight
		Name = "Set", Color = Color3.fromHex("3DDC6E"),
		Affixes = table.freeze({ Min = 4, Max = 4 }), MaxPrefix = 2, MaxSuffix = 2,
		Weight = 0, Salvage = 60,
	}),
	Mythic = def({
		Name = "Mythic", Color = Color3.fromHex("E04CFF"),
		Affixes = table.freeze({ Min = 5, Max = 5 }), MaxPrefix = 3, MaxSuffix = 3, Power = true, MaxTier = true,
		Weight = 0.02, Salvage = 250,
	}),
})

local index: { [string]: number } = {}
for i, name in Rarities.Order do
	index[name] = i
end

function Rarities.Index(rarity: string?): number
	return if rarity then index[rarity] or 0 else 0
end

function Rarities.IsRarity(rarity: any): boolean
	return type(rarity) == "string" and index[rarity] ~= nil
end

function Rarities.Color(rarity: string?): Color3
	local d = if rarity then Rarities.Defs[rarity] else nil
	return if d then d.Color else Rarities.Defs.Common.Color
end

-- Drop weights after magic find. opts: { AllowMythic?, MinRarity? (rarities below it get weight 0) }.
function Rarities.Weights(magicFind: number?, opts: { [string]: any }?): { [string]: number }
	local mf = math.max(magicFind or 0, 0)
	local options = opts or {}
	local floor = Rarities.Index(options.MinRarity)
	local out = {}
	for i, name in Rarities.Order do
		local w = Rarities.Defs[name].Weight
		if i >= 2 then
			w *= 1 + mf
		end
		if i >= 3 then
			w *= 1 + mf / 2
		end
		if name == "Mythic" and not options.AllowMythic then
			w = 0
		end
		if i < floor then
			w = 0
		end
		out[name] = w
	end
	return out
end

return Rarities
