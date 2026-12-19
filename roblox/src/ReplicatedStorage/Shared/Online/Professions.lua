-- Pantheon Online professions (roblox/ONLINE.md "Gathering, fishing, professions"): the skills, the materials, the
-- gathering nodes of every zone, the consumables (potions, elixirs, meals, bait) and the Alchemy / Cooking recipes.
-- Pure data plus pure helpers, shared: the server (ProfessionService, GatheringService, FishingService) validates
-- and grants with it, the client (GatheringUi, FishingUi, ProfessionsUi) draws the same numbers.
--
--   Professions.MaxLevel                     50
--   Professions.Skills                       { { Id, Name, Glyph, Color, Kind = "Gather" | "Craft", Text } } (order)
--   Professions.Skill(id) -> def?
--   Professions.XpToNext(level) -> xp        to go from `level` to level + 1
--   Professions.LevelOf(totalXp) -> (level, xpIntoLevel, xpToNext)
--   Professions.ZoneTier[zoneId] -> 1..8     Professions.TierReq[tier] -> skill level needed
--   Professions.Materials[id]                { Id, Name, Kind = "Herb" | "Ore" | "Gem" | "Seed" | "Fish", Tier, Color,
--                                            Glyph, Price, Text, Rarity? } (fish come from Shared/Online/Fish)
--   Professions.Material(id) -> def?
--   Professions.Nodes[zoneId]                { Herb = NodeDef, Ore = NodeDef }
--     NodeDef = { Kind, Skill, Material, Name, Verb, Tier, Req, Xp, Yield = { min, max }, Rare = { Id, Chance },
--                 Channel (s), Respawn (s), Color, Accent }
--   Professions.NodeXp(node, skillLevel) -> xp   less XP once a node is far below your skill (grey)
--   Professions.ChannelTime(node, skillLevel, speedBuff) -> s
--   Professions.Consumables[id]              { Id, Name, Kind = "Potion" | "Elixir" | "Meal" | "Bait", Glyph, Color,
--                                            Text, Heal? (fraction of max health), Buffs? = { [stat] = value },
--                                            Duration? (s), Uses? (bait casts per item), Price? (vendor gold) }
--     Buff stats: Damage (+% damage dealt), Guard (-% damage taken), Regen (fraction of max health per second),
--     ProfXp (+% profession XP), FishLuck (rarer fish), GatherSpeed (-% channel time).
--     Elixirs and meals fill one slot each ("Elixir", "Meal"): a new one replaces the old.
--   Professions.Recipes[id]                  { Id, Skill = "Alchemy" | "Cooking", Output, Count, Req, Xp, Station,
--                                            Ingredients = { { Id, N } } }  Id "AnyFish" = any caught fish except
--                                            Trophy and Epic ones (the cheapest go first)
--   Professions.RecipeList(skill) -> { recipe } (by Req)
--   Professions.PotionCooldown, Professions.BuffCap, Professions.StackCap

local Fish = require(script.Parent:WaitForChild("Fish"))

local Professions = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

Professions.MaxLevel = 50
Professions.PotionCooldown = 30
Professions.StackCap = 9999 -- per material / consumable id
Professions.StarterPotions = table.freeze({ Id = "potion_minor", Count = 5 }) -- given once to every hero (ProfessionService)
-- healing potions dropped by world mobs (LootService): the chance per kill, and the potion by the mob's level
Professions.PotionDrop = table.freeze({
	Chance = 0.04, Elite = 0.35, Boss = 1, -- a boss drops 2
	ByLevel = table.freeze({ { 1, "potion_minor" }, { 15, "potion_heal" }, { 35, "potion_greater" }, { 55, "potion_superior" } }),
})
function Professions.PotionForLevel(level: number): string
	local id = "potion_minor"
	for _, step in Professions.PotionDrop.ByLevel do
		if level >= step[1] then
			id = step[2]
		end
	end
	return id
end
Professions.BuffCap = { Damage = 0.25, Guard = 0.25, Regen = 0.02, ProfXp = 1, FishLuck = 1, GatherSpeed = 0.5 }

Professions.Skills = table.freeze({
	table.freeze({ Id = "Herbalism", Name = "Herbalism", Glyph = "●", Color = rgb(110, 210, 110), Kind = "Gather", Text = "Pick herbs in the wild. Higher skill: rarer herbs, faster picking." }),
	table.freeze({ Id = "Mining", Name = "Mining", Glyph = "◆", Color = rgb(230, 150, 80), Kind = "Gather", Text = "Break ore veins. Ore and gems feed the forge and the alchemist." }),
	table.freeze({ Id = "Fishing", Name = "Fishing", Glyph = "▼", Color = rgb(90, 180, 255), Kind = "Gather", Text = "Cast at fishing spots. Higher skill: bigger, rarer fish and fewer boots." }),
	table.freeze({ Id = "Alchemy", Name = "Alchemy", Glyph = "✚", Color = rgb(190, 120, 255), Kind = "Craft", Text = "Brew healing potions and elixirs at an alchemy table." }),
	table.freeze({ Id = "Cooking", Name = "Cooking", Glyph = "★", Color = rgb(255, 120, 90), Kind = "Craft", Text = "Cook your catch at a cooking fire into meals that last." }),
})
local skillById: { [string]: any } = {}
for _, def in Professions.Skills do
	skillById[def.Id] = def
end

function Professions.Skill(id: any): any
	return if type(id) == "string" then skillById[id] else nil
end

function Professions.XpToNext(level: number): number
	return math.floor(50 * math.max(level, 1) ^ 1.35)
end

function Professions.LevelOf(totalXp: number): (number, number, number)
	local level, rest = 1, math.max(math.floor(tonumber(totalXp) or 0), 0)
	while level < Professions.MaxLevel do
		local need = Professions.XpToNext(level)
		if rest < need then
			return level, rest, need
		end
		rest -= need
		level += 1
	end
	return Professions.MaxLevel, 0, 0
end

-- Total XP at the start of `level` (debug SetProfession).
function Professions.XpForLevel(level: number): number
	local total = 0
	for l = 1, math.clamp(math.floor(level), 1, Professions.MaxLevel) - 1 do
		total += Professions.XpToNext(l)
	end
	return total
end

Professions.ZoneTier = table.freeze({
	Outskirts = 1, Yomi = 2, Asphodel = 3, Olympus = 4, Frostveil = 5, Labyrinth = 6, Gehenna = 7, Pandemonium = 8,
})
Professions.TierReq = table.freeze({ 1, 6, 12, 18, 24, 30, 37, 44 })
Professions.ZoneNames = table.freeze({
	Outskirts = "Sunscorched Outskirts", Yomi = "The Lantern Road", Asphodel = "Fields of Asphodel",
	Olympus = "The Shattered Heights", Frostveil = "The Drowned Glacier", Labyrinth = "The Sunken Labyrinth",
	Gehenna = "The Burning Marches", Pandemonium = "Pandemonium",
})

----------------------------------------------------------------------------------------------------
-- Materials
----------------------------------------------------------------------------------------------------

local materials: { [string]: any } = {}
local function material(id: string, name: string, kind: string, tier: number, color: Color3, glyph: string, price: number, text: string)
	materials[id] = table.freeze({ Id = id, Name = name, Kind = kind, Tier = tier, Color = color, Glyph = glyph, Price = price, Text = text })
end

-- per zone: herb, ore (tier = the zone's)
local ZONE_GATHER = {
	{ "Outskirts", "herb_sage", "Desert Sage", rgb(150, 170, 120), rgb(240, 210, 110), "ore_copper", "Copper Ore", rgb(120, 96, 80), rgb(214, 120, 60) },
	{ "Yomi", "herb_moonpetal", "Moonpetal", rgb(70, 110, 80), rgb(210, 220, 255), "ore_iron", "Iron Ore", rgb(96, 96, 104), rgb(170, 110, 90) },
	{ "Asphodel", "herb_asphodel", "Asphodel Bloom", rgb(110, 120, 110), rgb(240, 240, 220), "ore_soulsilver", "Soulsilver Ore", rgb(80, 86, 96), rgb(150, 230, 255) },
	{ "Olympus", "herb_laurel", "Laurel Sprig", rgb(70, 130, 70), rgb(255, 220, 120), "ore_orichalcum", "Orichalcum Ore", rgb(150, 140, 130), rgb(255, 170, 90) },
	{ "Frostveil", "herb_frostcap", "Frostcap", rgb(150, 190, 210), rgb(220, 250, 255), "ore_rimesteel", "Rimesteel Ore", rgb(110, 130, 150), rgb(160, 230, 255) },
	{ "Labyrinth", "herb_sirenkelp", "Siren Kelp", rgb(50, 120, 100), rgb(120, 250, 220), "ore_daedal", "Daedal Bronze Ore", rgb(110, 90, 70), rgb(230, 170, 70) },
	{ "Gehenna", "herb_emberthorn", "Emberthorn", rgb(90, 40, 30), rgb(255, 120, 40), "ore_brimstone", "Brimstone", rgb(110, 90, 60), rgb(255, 220, 70) },
	{ "Pandemonium", "herb_sinbloom", "Sinbloom", rgb(70, 30, 70), rgb(255, 80, 180), "ore_adamant", "Adamant Ore", rgb(60, 56, 70), rgb(180, 140, 255) },
}
local HERB_TEXT = "A herb. Alchemists and cooks pay attention to it."
local ORE_TEXT = "Raw ore. The Blacksmith can work it; alchemists grind it into elixirs."
for tier, row in ZONE_GATHER do
	material(row[2], row[3], "Herb", tier, row[5], "●", 2 + tier * 2, HERB_TEXT)
	material(row[6], row[7], "Ore", tier, row[9], "◆", 3 + tier * 3, ORE_TEXT)
end
-- rare finds
material("seed_golden", "Golden Seed", "Seed", 2, rgb(255, 214, 90), "★", 30, "A seed that glows like a coal. Rare herb find (tiers 1-4).")
material("seed_shadow", "Shadow Seed", "Seed", 6, rgb(170, 90, 255), "★", 80, "A seed that drinks the light. Rare herb find (tiers 5-8).")
material("gem_sunopal", "Sun Opal", "Gem", 1, rgb(255, 180, 90), "♦", 40, "A warm opal. Rare ore find (tiers 1-2).")
material("gem_moonstone", "Moonstone", "Gem", 3, rgb(200, 220, 255), "♦", 70, "A cold, pale stone. Rare ore find (tiers 3-4).")
material("gem_frostsapphire", "Frost Sapphire", "Gem", 5, rgb(110, 190, 255), "♦", 110, "Never warms in the hand. Rare ore find (tiers 5-6).")
material("gem_hellruby", "Hellfire Ruby", "Gem", 7, rgb(255, 70, 60), "♦", 160, "It's warm. It's always warm. Rare ore find (tiers 7-8).")
-- fish (one material per species; the journal keeps the weights)
for _, fishId in Fish.List do
	local def = Fish.Species[fishId]
	local m = {
		Id = Fish.MaterialId(fishId), Name = def.Name, Kind = "Fish", Tier = Professions.ZoneTier[def.Zone or ""] or 1,
		Color = def.Color, Glyph = "▼", Price = Fish.PriceOf(def), Text = def.Text, Rarity = def.Rarity, FishId = fishId,
	}
	materials[m.Id] = table.freeze(m)
end
Professions.Materials = table.freeze(materials)

function Professions.Material(id: any): any
	return if type(id) == "string" then materials[id] else nil
end

----------------------------------------------------------------------------------------------------
-- Gathering nodes
----------------------------------------------------------------------------------------------------

local nodes: { [string]: any } = {}
for tier, row in ZONE_GATHER do
	local zoneId = row[1]
	local req = Professions.TierReq[tier]
	local herbRare = if tier <= 4 then "seed_golden" else "seed_shadow"
	local oreRare = if tier <= 2 then "gem_sunopal" elseif tier <= 4 then "gem_moonstone" elseif tier <= 6 then "gem_frostsapphire" else "gem_hellruby"
	nodes[zoneId] = table.freeze({
		Herb = table.freeze({
			Kind = "Herb", Skill = "Herbalism", Material = row[2], Name = row[3], Verb = "Gather " .. row[3], Tier = tier,
			Req = req, Xp = 10 + tier * 8, Yield = table.freeze({ 1, 3 }), Rare = table.freeze({ Id = herbRare, Chance = 0.05 }),
			Channel = 2.0, Respawn = 75, Color = row[4], Accent = row[5],
		}),
		Ore = table.freeze({
			Kind = "Ore", Skill = "Mining", Material = row[6], Name = row[7], Verb = "Mine " .. row[7], Tier = tier,
			Req = req, Xp = 12 + tier * 9, Yield = table.freeze({ 1, 3 }), Rare = table.freeze({ Id = oreRare, Chance = 0.06 }),
			Channel = 2.8, Respawn = 110, Color = row[8], Accent = row[9],
		}),
	})
end
Professions.Nodes = table.freeze(nodes)

function Professions.NodeXp(node: any, skillLevel: number): number
	local over = math.max(skillLevel - (node.Req or 1) - 10, 0)
	return math.max(math.floor(node.Xp * math.max(1 - over * 0.08, 0.15) + 0.5), 1)
end

function Professions.ChannelTime(node: any, skillLevel: number, speedBuff: number?): number
	local skillCut = math.clamp((skillLevel - (node.Req or 1)) * 0.012, 0, 0.35)
	return math.max(node.Channel * (1 - skillCut) * (1 - math.clamp(speedBuff or 0, 0, 0.5)), 0.8)
end

----------------------------------------------------------------------------------------------------
-- Consumables and recipes
----------------------------------------------------------------------------------------------------

local consumables: { [string]: any } = {}
local function consumable(id: string, name: string, kind: string, glyph: string, color: Color3, text: string, extra: any)
	local def = { Id = id, Name = name, Kind = kind, Glyph = glyph, Color = color, Text = text }
	for k, v in extra do
		def[k] = if type(v) == "table" then table.freeze(v) else v
	end
	consumables[id] = table.freeze(def)
end

local RED = rgb(255, 90, 90)
-- potions (instant heal; shared 30 s cooldown; the quick-potion key drinks the strongest you carry)
consumable("potion_minor", "Minor Healing Draught", "Potion", "✚", RED, "Restores 30% of your health.", { Heal = 0.30, Tier = 1 })
consumable("potion_heal", "Healing Draught", "Potion", "✚", rgb(255, 70, 110), "Restores 45% of your health.", { Heal = 0.45, Tier = 2 })
consumable("potion_greater", "Greater Healing Draught", "Potion", "✚", rgb(255, 60, 150), "Restores 60% of your health.", { Heal = 0.60, Tier = 3 })
consumable("potion_superior", "Superior Healing Draught", "Potion", "✚", rgb(240, 70, 200), "Restores 75% of your health.", { Heal = 0.75, Tier = 4 })
consumable("potion_divine", "Divine Draught", "Potion", "✚", rgb(255, 220, 120), "Restores all of your health.", { Heal = 1.0, Tier = 5 })
-- elixirs (one at a time)
consumable("elixir_might", "Elixir of Might", "Elixir", "⚔", rgb(255, 150, 70), "+6% damage for 15 minutes.", { Buffs = { Damage = 0.06 }, Duration = 900 })
consumable("elixir_stone", "Elixir of Stoneskin", "Elixir", "◆", rgb(170, 170, 190), "Take 6% less damage for 15 minutes.", { Buffs = { Guard = 0.06 }, Duration = 900 })
consumable("elixir_angler", "Angler's Tonic", "Elixir", "▼", rgb(90, 180, 255), "Rarer fish for 15 minutes.", { Buffs = { FishLuck = 0.35 }, Duration = 900 })
consumable("elixir_focus", "Gatherer's Focus", "Elixir", "●", rgb(120, 220, 120), "Gather 25% faster and earn 15% more profession XP for 15 minutes.", { Buffs = { GatherSpeed = 0.25, ProfXp = 0.15 }, Duration = 900 })
consumable("elixir_titan", "Titan's Draught", "Elixir", "⚔", rgb(255, 90, 50), "+12% damage for 15 minutes.", { Buffs = { Damage = 0.12 }, Duration = 900 })
consumable("elixir_aegis", "Aegis Tonic", "Elixir", "◆", rgb(150, 200, 255), "Take 12% less damage for 15 minutes.", { Buffs = { Guard = 0.12 }, Duration = 900 })
-- meals (one at a time; "Well Fed")
consumable("meal_grilled", "Grilled Fish", "Meal", "★", rgb(230, 160, 90), "Regenerate 0.5% of your health a second for 20 minutes.", { Buffs = { Regen = 0.005 }, Duration = 1200 })
consumable("meal_stew", "Sage Fish Stew", "Meal", "★", rgb(200, 170, 90), "+5% damage for 20 minutes.", { Buffs = { Damage = 0.05 }, Duration = 1200 })
consumable("meal_skewers", "Hearty Skewers", "Meal", "★", rgb(200, 110, 80), "Take 5% less damage for 20 minutes.", { Buffs = { Guard = 0.05 }, Duration = 1200 })
consumable("meal_feast", "Fisherman's Feast", "Meal", "★", rgb(110, 190, 255), "+25% profession XP and rarer fish for 20 minutes.", { Buffs = { ProfXp = 0.25, FishLuck = 0.2 }, Duration = 1200 })
consumable("meal_banquet", "Olympian Banquet", "Meal", "★", rgb(255, 215, 110), "+8% damage and 5% less damage taken for 20 minutes.", { Buffs = { Damage = 0.08, Guard = 0.05 }, Duration = 1200 })
consumable("meal_hotpot", "Infernal Hotpot", "Meal", "★", rgb(255, 90, 50), "+10% damage and 0.6% health a second for 20 minutes.", { Buffs = { Damage = 0.10, Regen = 0.006 }, Duration = 1200 })
-- bait (sold by the fishmonger; one lure is spent per cast while you carry any)
consumable("bait_lure", "Glimmer Lure", "Bait", "▼", rgb(255, 230, 120), "Fish bite 40% sooner and rarer fish bite more. One is used per cast.", { Uses = 1, Price = 6 })
Professions.Consumables = table.freeze(consumables)
Professions.BaitBite = 0.6 -- bite time multiplier with a lure
Professions.BaitLuck = 0.15

function Professions.Consumable(id: any): any
	return if type(id) == "string" then consumables[id] else nil
end

local recipes: { [string]: any } = {}
local function recipe(id: string, skill: string, output: string, count: number, req: number, ingredients: { { any } })
	local list = {}
	for _, pair in ingredients do
		table.insert(list, table.freeze({ Id = pair[1], N = pair[2] }))
	end
	recipes[id] = table.freeze({
		Id = id, Skill = skill, Output = output, Count = count, Req = req, Xp = 14 + req * 3,
		Station = skill, Ingredients = table.freeze(list),
	})
end

-- Alchemy (an alchemy table in town)
recipe("potion_minor", "Alchemy", "potion_minor", 2, 1, { { "herb_sage", 3 } })
recipe("elixir_might", "Alchemy", "elixir_might", 1, 4, { { "herb_sage", 3 }, { "ore_copper", 2 } })
recipe("potion_heal", "Alchemy", "potion_heal", 2, 8, { { "herb_moonpetal", 3 }, { "herb_sage", 1 } })
recipe("elixir_angler", "Alchemy", "elixir_angler", 1, 10, { { "herb_moonpetal", 2 }, { "AnyFish", 2 } })
recipe("elixir_stone", "Alchemy", "elixir_stone", 1, 14, { { "herb_asphodel", 2 }, { "ore_iron", 3 } })
recipe("elixir_focus", "Alchemy", "elixir_focus", 1, 16, { { "herb_asphodel", 2 }, { "seed_golden", 1 } })
recipe("potion_greater", "Alchemy", "potion_greater", 2, 20, { { "herb_laurel", 2 }, { "herb_asphodel", 2 } })
recipe("potion_superior", "Alchemy", "potion_superior", 2, 32, { { "herb_frostcap", 2 }, { "herb_sirenkelp", 2 } })
recipe("elixir_titan", "Alchemy", "elixir_titan", 1, 36, { { "herb_emberthorn", 2 }, { "ore_orichalcum", 2 }, { "seed_shadow", 1 } })
recipe("elixir_aegis", "Alchemy", "elixir_aegis", 1, 40, { { "herb_sinbloom", 2 }, { "ore_rimesteel", 3 } })
recipe("potion_divine", "Alchemy", "potion_divine", 2, 44, { { "herb_sinbloom", 2 }, { "herb_emberthorn", 2 }, { "gem_moonstone", 1 } })
-- Cooking (a cooking fire in town)
recipe("meal_grilled", "Cooking", "meal_grilled", 1, 1, { { "AnyFish", 2 } })
recipe("meal_stew", "Cooking", "meal_stew", 1, 6, { { "AnyFish", 2 }, { "herb_sage", 2 } })
recipe("meal_skewers", "Cooking", "meal_skewers", 1, 12, { { "AnyFish", 3 }, { "herb_moonpetal", 1 } })
recipe("meal_feast", "Cooking", "meal_feast", 1, 18, { { "AnyFish", 4 }, { "herb_laurel", 1 } })
recipe("meal_banquet", "Cooking", "meal_banquet", 1, 30, { { "AnyFish", 4 }, { "herb_frostcap", 2 }, { "herb_laurel", 1 } })
recipe("meal_hotpot", "Cooking", "meal_hotpot", 1, 42, { { "AnyFish", 4 }, { "herb_emberthorn", 2 }, { "ore_brimstone", 1 } })
Professions.Recipes = table.freeze(recipes)

function Professions.Recipe(id: any): any
	return if type(id) == "string" then recipes[id] else nil
end

function Professions.RecipeList(skill: string): { any }
	local list = {}
	for _, def in recipes do
		if def.Skill == skill then
			table.insert(list, def)
		end
	end
	table.sort(list, function(a, b)
		if a.Req ~= b.Req then
			return a.Req < b.Req
		end
		return a.Id < b.Id
	end)
	return list
end

-- Whether a fish material may go into an "AnyFish" ingredient (not the Epic and Trophy catches).
function Professions.IsCookingFish(materialId: string): boolean
	local def = materials[materialId]
	return def ~= nil and def.Kind == "Fish" and def.Rarity ~= "Epic" and def.Rarity ~= "Trophy"
		and not (Fish.Species[def.FishId] and Fish.Species[def.FishId].Junk)
end

-- Stations: the two kinds GatheringService raises in every town.
Professions.Stations = table.freeze({
	Alchemy = table.freeze({ Name = "Alchemy Table", Verb = "Brew potions", Glyph = "✚", Color = rgb(190, 120, 255) }),
	Cooking = table.freeze({ Name = "Cooking Fire", Verb = "Cook meals", Glyph = "★", Color = rgb(255, 140, 70) }),
})
Professions.StationRange = 14

return table.freeze(Professions)
