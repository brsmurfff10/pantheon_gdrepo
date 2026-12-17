-- Pantheon Online item bases (roblox/ONLINE.md "Items"): what an item is before its rarity and affixes. Shared: the
-- server's ItemGen rolls from them; the client's tooltips show the base name, slot and implicit.
--
-- A base: { Id, Name, Slot, Level, Culture, Implicit = { Id = stat key, Min, Max } }
--   Slot      an equip slot, except rings: base slot "Ring" equips into Ring1 / Ring2
--   Level     its item-level band (Bases.Bands): the lowest item level it drops at; ItemGen picks the highest band at
--             or under the drop's item level (sometimes the band below)
--   Culture   "Greek" | "Egyptian" | "Norse" | "Japanese" (flavour; the client may tint or pick an icon by it)
--   Implicit  the stat every copy rolls (Commons have nothing else). Min / Max are already scaled for the band. Flat
--             stats (StatSheet.PowerScaled: Armor, MaxHealth) are given at level power 1 and ItemGen multiplies them
--             by Power(item level), so a level-40 Spangenhelm out-armours a level-20 one.
--   Weapons and offhands are skins over the kit (a champion's abilities never change by weapon): a weapon's implicit
--   is its damage roll.
--
--   Bases.Slots                       base slots in display order
--   Bases.EquipSlots                  the 11 equipment slots (ONLINE.md EquipSlot)
--   Bases.Bands                       { 1, 10, 20, 35, 50, 60, 70, 80 } (70 / 80: wave 5, MaxLevel 80)
--   Bases.Get(id) -> base?            Bases.ForSlot(slot) -> { base } (by Level)
--   Bases.EquipSlotsFor(baseSlot)     { "Ring1", "Ring2" } for rings, else { slot }
--   Bases.SlotWeights                 how often each base slot drops (rings a little more: two equip slots)

local Bases = {}

Bases.Slots = table.freeze({ "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring", "Relic" })
Bases.EquipSlots = table.freeze({ "Weapon", "Offhand", "Helm", "Chest", "Gloves", "Boots", "Belt", "Amulet", "Ring1", "Ring2", "Relic" })
Bases.Bands = table.freeze({ 1, 10, 20, 35, 50, 60, 70, 80 })

Bases.SlotWeights = table.freeze({
	Weapon = 1, Offhand = 0.9, Helm = 1, Chest = 1, Gloves = 1, Boots = 1, Belt = 0.9, Amulet = 0.8, Ring = 1.4, Relic = 0.8,
})

-- Implicit strength by band: whites get a little better every band (level power does the heavy lifting).
local BAND_FACTOR = { [1] = 0.8, [10] = 0.86, [20] = 0.92, [35] = 0.98, [50] = 1.04, [60] = 1.1, [70] = 1.16, [80] = 1.22 }

local function round(value: number, step: number): number
	return math.round(value / step) * step
end

-- An implicit `key` around `nominal` (+-12%) at `band`.
local function imp(key: string, nominal: number, band: number)
	local factor = BAND_FACTOR[band] or 1
	local flat = key == "Armor" or key == "MaxHealth"
	local step = if flat then 0.5 else 0.001
	local lo = round(nominal * factor * 0.88, step)
	local hi = round(nominal * factor * 1.12, step)
	return table.freeze({ Id = key, Min = lo, Max = math.max(hi, lo) })
end

local function base(id: string, name: string, slot: string, level: number, culture: string, implicit)
	return { Id = id, Name = name, Slot = slot, Level = level, Culture = culture, Implicit = implicit }
end

local list = {
	-- ------------------------------------------------------------------ Weapon (implicit: damage)
	base("bronze_kopis", "Bronze Kopis", "Weapon", 1, "Greek", imp("Damage", 0.08, 1)),
	base("sickle_khopesh", "Sickle Khopesh", "Weapon", 10, "Egyptian", imp("Damage", 0.08, 10)),
	base("runed_seax", "Runed Seax", "Weapon", 20, "Norse", imp("Damage", 0.08, 20)),
	base("tamahagane_katana", "Tamahagane Katana", "Weapon", 35, "Japanese", imp("Damage", 0.08, 35)),
	base("orichalcum_xiphos", "Orichalcum Xiphos", "Weapon", 50, "Greek", imp("Damage", 0.08, 50)),
	base("was_sceptre", "Was Sceptre of the Duat", "Weapon", 60, "Egyptian", imp("Damage", 0.08, 60)),
	base("labrys_of_knossos", "Labrys of Knossos", "Weapon", 70, "Greek", imp("Damage", 0.08, 70)),
	base("hellbrand_kopesh", "Hellbrand Khopesh", "Weapon", 80, "Egyptian", imp("Damage", 0.08, 80)),

	-- ------------------------------------------------------------------ Offhand (implicit varies by kind)
	base("wicker_pelte", "Wicker Pelte", "Offhand", 1, "Greek", imp("Armor", 5, 1)),
	base("papyrus_codex", "Papyrus Codex", "Offhand", 10, "Egyptian", imp("CooldownReduction", 0.03, 10)),
	base("linden_shield", "Linden Round Shield", "Offhand", 20, "Norse", imp("Armor", 5, 20)),
	base("shrine_mirror", "Bronze Shrine Mirror", "Offhand", 35, "Japanese", imp("CritChance", 0.02, 35)),
	base("hoplite_aspis", "Hoplite Aspis", "Offhand", 50, "Greek", imp("Armor", 5, 50)),
	base("golden_ankh", "Golden Ankh", "Offhand", 60, "Egyptian", imp("Healing", 0.06, 60)),
	base("bull_hide_shield", "Bull-Hide Figure-Eight Shield", "Offhand", 70, "Greek", imp("Armor", 5, 70)),
	base("brazen_grimoire", "Brazen Grimoire", "Offhand", 80, "Egyptian", imp("CooldownReduction", 0.03, 80)),

	-- ------------------------------------------------------------------ Helm (implicit: armour)
	base("leather_cap", "Boiled Leather Cap", "Helm", 1, "Greek", imp("Armor", 4, 1)),
	base("linen_nemes", "Linen Nemes", "Helm", 10, "Egyptian", imp("Armor", 4, 10)),
	base("spangenhelm", "Spangenhelm", "Helm", 20, "Norse", imp("Armor", 4, 20)),
	base("lacquered_kabuto", "Lacquered Kabuto", "Helm", 35, "Japanese", imp("Armor", 4, 35)),
	base("corinthian_helm", "Corinthian Helm", "Helm", 50, "Greek", imp("Armor", 4, 50)),
	base("atef_crown", "Atef Crown", "Helm", 60, "Egyptian", imp("Armor", 4, 60)),
	base("boar_tusk_helm", "Boar's-Tusk Helm", "Helm", 70, "Greek", imp("Armor", 4, 70)),
	base("horned_kabuto", "Horned Oni Kabuto", "Helm", 80, "Japanese", imp("Armor", 4, 80)),

	-- ------------------------------------------------------------------ Chest (implicit: armour, the most)
	base("linothorax", "Linothorax", "Chest", 1, "Greek", imp("Armor", 7, 1)),
	base("faience_scale", "Faience Scale Coat", "Chest", 10, "Egyptian", imp("Armor", 7, 10)),
	base("ringmail_byrnie", "Ringmail Byrnie", "Chest", 20, "Norse", imp("Armor", 7, 20)),
	base("o_yoroi", "O-Yoroi", "Chest", 35, "Japanese", imp("Armor", 7, 35)),
	base("muscle_cuirass", "Bronze Muscle Cuirass", "Chest", 50, "Greek", imp("Armor", 7, 50)),
	base("gilded_kalasiris", "Gilded Kalasiris", "Chest", 60, "Egyptian", imp("Armor", 7, 60)),
	base("dendra_panoply", "Dendra Panoply", "Chest", 70, "Greek", imp("Armor", 7, 70)),
	base("brimstone_lamellar", "Brimstone Lamellar", "Chest", 80, "Japanese", imp("Armor", 7, 80)),

	-- ------------------------------------------------------------------ Gloves (implicit: crit chance)
	base("hide_wraps", "Hide Wraps", "Gloves", 1, "Greek", imp("CritChance", 0.015, 1)),
	base("embalmer_gloves", "Embalmer's Gloves", "Gloves", 10, "Egyptian", imp("CritChance", 0.015, 10)),
	base("iron_gauntlets", "Iron Gauntlets", "Gloves", 20, "Norse", imp("CritChance", 0.015, 20)),
	base("kote_sleeves", "Kote Sleeves", "Gloves", 35, "Japanese", imp("CritChance", 0.015, 35)),
	base("pankration_cestus", "Pankration Cestus", "Gloves", 50, "Greek", imp("CritChance", 0.015, 50)),
	base("einherjar_gauntlets", "Einherjar Gauntlets", "Gloves", 60, "Norse", imp("CritChance", 0.015, 60)),
	base("gorgon_grip", "Gorgon-Scale Grips", "Gloves", 70, "Greek", imp("CritChance", 0.015, 70)),
	base("cinder_gauntlets", "Cinder-Forged Gauntlets", "Gloves", 80, "Norse", imp("CritChance", 0.015, 80)),

	-- ------------------------------------------------------------------ Boots (implicit: move speed)
	base("rope_sandals", "Rope Sandals", "Boots", 1, "Greek", imp("MoveSpeed", 0.03, 1)),
	base("papyrus_sandals", "Papyrus Sandals", "Boots", 10, "Egyptian", imp("MoveSpeed", 0.03, 10)),
	base("fur_turnshoes", "Fur Turnshoes", "Boots", 20, "Norse", imp("MoveSpeed", 0.03, 20)),
	base("warrior_tabi", "Warrior's Tabi", "Boots", 35, "Japanese", imp("MoveSpeed", 0.03, 35)),
	base("bronze_greaves", "Bronze Greaves", "Boots", 50, "Greek", imp("MoveSpeed", 0.03, 50)),
	base("winged_talaria", "Winged Talaria", "Boots", 60, "Greek", imp("MoveSpeed", 0.03, 60)),
	base("tidewalker_sandals", "Tidewalker Sandals", "Boots", 70, "Greek", imp("MoveSpeed", 0.03, 70)),
	base("ashwalker_boots", "Ashwalker Boots", "Boots", 80, "Norse", imp("MoveSpeed", 0.03, 80)),

	-- ------------------------------------------------------------------ Belt (implicit: flat max health)
	base("rope_girdle", "Rope Girdle", "Belt", 1, "Greek", imp("MaxHealth", 12, 1)),
	base("pharaoh_sash", "Pharaoh's Sash", "Belt", 10, "Egyptian", imp("MaxHealth", 12, 10)),
	base("wolfhide_belt", "Wolfhide Belt", "Belt", 20, "Norse", imp("MaxHealth", 12, 20)),
	base("silk_obi", "Silk Obi", "Belt", 35, "Japanese", imp("MaxHealth", 12, 35)),
	base("hoplite_zoster", "Hoplite Zoster", "Belt", 50, "Greek", imp("MaxHealth", 12, 50)),
	base("storm_iron_girdle", "Storm-Iron Girdle", "Belt", 60, "Norse", imp("MaxHealth", 12, 60)),
	base("serpent_coil_belt", "Serpent-Coil Belt", "Belt", 70, "Greek", imp("MaxHealth", 12, 70)),
	base("chain_of_fenrir", "Gleipnir Cord", "Belt", 80, "Norse", imp("MaxHealth", 12, 80)),

	-- ------------------------------------------------------------------ Amulet (implicit varies)
	base("clay_amulet", "Clay Amulet", "Amulet", 1, "Greek", imp("CritDamage", 0.08, 1)),
	base("scarab_amulet", "Scarab Amulet", "Amulet", 10, "Egyptian", imp("Damage", 0.03, 10)),
	base("hammer_pendant", "Hammer Pendant", "Amulet", 20, "Norse", imp("CritDamage", 0.08, 20)),
	base("jade_magatama", "Jade Magatama", "Amulet", 35, "Japanese", imp("CooldownReduction", 0.025, 35)),
	base("gorgoneion", "Gorgoneion", "Amulet", 50, "Greek", imp("Armor", 4, 50)),
	base("wedjat_amulet", "Wedjat Amulet", "Amulet", 60, "Egyptian", imp("CritDamage", 0.08, 60)),
	base("minoan_bull_pendant", "Minoan Bull Pendant", "Amulet", 70, "Greek", imp("Damage", 0.03, 70)),
	base("ember_heart_amulet", "Ember-Heart Amulet", "Amulet", 80, "Egyptian", imp("CritDamage", 0.08, 80)),

	-- ------------------------------------------------------------------ Ring (implicit varies)
	base("copper_band", "Copper Band", "Ring", 1, "Greek", imp("MaxHealth", 8, 1)),
	base("shen_ring", "Shen Ring", "Ring", 10, "Egyptian", imp("GoldFind", 0.08, 10)),
	base("oath_ring", "Silver Oath-Ring", "Ring", 20, "Norse", imp("Lifesteal", 0.008, 20)),
	base("jade_ring", "Jade Ring", "Ring", 35, "Japanese", imp("CritChance", 0.012, 35)),
	base("olympian_signet", "Signet of Olympus", "Ring", 50, "Greek", imp("Damage", 0.03, 50)),
	base("ouroboros_band", "Ouroboros Band", "Ring", 60, "Egyptian", imp("Healing", 0.05, 60)),
	base("ariadne_ring", "Thread-Wound Ring", "Ring", 70, "Greek", imp("CritChance", 0.012, 70)),
	base("sinners_seal", "Sinner's Seal", "Ring", 80, "Japanese", imp("Lifesteal", 0.008, 80)),

	-- ------------------------------------------------------------------ Relic (implicit varies)
	base("votive_figurine", "Votive Figurine", "Relic", 1, "Greek", imp("Healing", 0.06, 1)),
	base("canopic_jar", "Canopic Jar", "Relic", 10, "Egyptian", imp("MaxHealthPct", 0.03, 10)),
	base("rune_stone", "Rune Stone", "Relic", 20, "Norse", imp("DamageVsElites", 0.06, 20)),
	base("omamori_charm", "Omamori Charm", "Relic", 35, "Japanese", imp("CooldownReduction", 0.025, 35)),
	base("laurel_idol", "Laurel of Victory", "Relic", 50, "Greek", imp("Damage", 0.03, 50)),
	base("pantheon_shard", "Shard of the Pantheon", "Relic", 60, "Egyptian", imp("DamageVsBosses", 0.06, 60)),
	base("labyrinth_key", "Key of the Labyrinth", "Relic", 70, "Greek", imp("DamageVsElites", 0.06, 70)),
	base("throne_cinder", "Cinder of the Throne", "Relic", 80, "Egyptian", imp("DamageVsBosses", 0.06, 80)),
}

local byId: { [string]: any } = {}
local bySlot: { [string]: { any } } = {}
for _, b in list do
	assert(byId[b.Id] == nil, `duplicate item base {b.Id}`)
	assert(table.find(Bases.Slots, b.Slot), `item base {b.Id}: unknown slot {b.Slot}`)
	table.freeze(b)
	byId[b.Id] = b
	bySlot[b.Slot] = bySlot[b.Slot] or {}
	table.insert(bySlot[b.Slot], b)
end
for _, bases in bySlot do
	table.sort(bases, function(a, b)
		return if a.Level ~= b.Level then a.Level < b.Level else a.Id < b.Id
	end)
end

Bases.List = list
Bases.ById = byId

function Bases.Get(id: string?): any
	return if id then byId[id] else nil
end

function Bases.ForSlot(slot: string): { any }
	return bySlot[slot] or {}
end

function Bases.EquipSlotsFor(baseSlot: string): { string }
	if baseSlot == "Ring" then
		return { "Ring1", "Ring2" }
	end
	return { baseSlot }
end

return Bases
