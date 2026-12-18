-- Pantheon Online item names (roblox/ONLINE.md "ItemTooltip"): generated from the item, never stored, so a name can
-- be reworded later without touching saved items. Pure and deterministic.
--
--   ItemNames.Get(item) -> string
--     Common     the base name                              "Bronze Kopis"
--     Magic      prefix word + base + suffix phrase        "Keen Bronze Kopis of Precision"
--     Rare       two words picked from the item's Seed     "Storm Fang" (the second word suits the slot)
--     Legendary  the legendary's name                      "Eye of Horus"
--     Set        the set piece's name (Shared/Online/ItemSets, by Item.Set + slot), else as Rare
--     Mythic     "Ascended " + the legendary's name
--   ItemNames.BaseName(item) -> string

local ItemBases = require(script.Parent.ItemBases)
local Affixes = require(script.Parent.Affixes)
local Legendaries = require(script.Parent.Legendaries)
local ItemSets = require(script.Parent.ItemSets)

local ItemNames = {}

local FIRST = {
	"Storm", "Doom", "Sun", "Grave", "Dusk", "Bone", "Ash", "Dread", "Gilded", "Serpent", "Jackal", "Frost",
	"Thunder", "Oath", "Blood", "Star", "Sand", "Moon", "Wolf", "Raven", "Ember", "Tide", "Scarab", "Iron",
	"Spirit", "Fox", "Dawn", "Gloom", "Rune", "Viper", "Ghost", "Titan",
}

local SECOND = {
	Weapon = { "Fang", "Edge", "Bite", "Song", "Reaver", "Thorn", "Sting", "Cleaver" },
	Offhand = { "Ward", "Aegis", "Bulwark", "Tome", "Mirror", "Guard" },
	Helm = { "Crown", "Visage", "Brow", "Cowl", "Mask", "Circlet" },
	Chest = { "Shell", "Hide", "Carapace", "Mantle", "Coat", "Embrace" },
	Gloves = { "Grasp", "Claw", "Fist", "Grip", "Touch", "Hands" },
	Boots = { "Stride", "Path", "Tread", "March", "Flight", "Step" },
	Belt = { "Coil", "Cinch", "Binding", "Clasp", "Girth", "Knot" },
	Amulet = { "Charm", "Heart", "Talisman", "Locket", "Eye", "Sigil" },
	Ring = { "Loop", "Band", "Circle", "Spiral", "Seal", "Knot" },
	Relic = { "Idol", "Totem", "Fetish", "Effigy", "Vessel", "Relic" },
}

function ItemNames.BaseName(item: any): string
	local base = ItemBases.Get(type(item) == "table" and item.Base or nil)
	return if base then base.Name else "Unknown Item"
end

local function magicName(item: any): string
	local prefix, suffix = nil, nil
	for _, rolled in item.Affixes or {} do
		local affix = Affixes.Get(rolled.Id)
		if affix then
			if affix.Kind == "Prefix" and not prefix then
				prefix = Affixes.Name(affix.Id, rolled.Tier or 1)
			elseif affix.Kind == "Suffix" and not suffix then
				suffix = Affixes.Name(affix.Id, rolled.Tier or 1)
			end
		end
	end
	local name = ItemNames.BaseName(item)
	if prefix then
		name = prefix .. " " .. name
	end
	if suffix then
		name ..= " " .. suffix
	end
	return name
end

local function rareName(item: any): string
	local seed = math.floor(tonumber(item.Seed) or 0)
	local rng = Random.new(seed + 7919) -- its own stream: the generator's rolls don't shift names
	local base = ItemBases.Get(item.Base)
	local seconds = SECOND[base and base.Slot or "Relic"] or SECOND.Relic
	local first = FIRST[rng:NextInteger(1, #FIRST)]
	local second = seconds[rng:NextInteger(1, #seconds)]
	return first .. " " .. second
end

function ItemNames.Get(item: any): string
	if type(item) ~= "table" then
		return "Unknown Item"
	end
	local legendary = Legendaries.Get(item.Legendary)
	local rarity = item.Rarity
	if rarity == "Mythic" then
		return if legendary then "Ascended " .. legendary.Name else "Ascended " .. rareName(item)
	elseif rarity == "Set" then
		return ItemSets.PieceName(item) or (if legendary then legendary.Name else rareName(item))
	elseif rarity == "Legendary" then
		return if legendary then legendary.Name else rareName(item)
	elseif rarity == "Rare" then
		return rareName(item)
	elseif rarity == "Magic" then
		return magicName(item)
	end
	return ItemNames.BaseName(item)
end

return ItemNames
