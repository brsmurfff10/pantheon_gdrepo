-- Pantheon Online legendary powers (roblox/ONLINE.md "Items"): the named uniques Legendary (and Mythic) items carry
-- on top of their affixes. Shared: ItemGen picks them, StatSheet folds their power into the sheet, tooltips show
-- them.
--
-- A legendary: { Id, Name, Slot, MinLevel, Champion?, Power = { Boons = { [boonId] = boon rarity }, Stats = { [key]
--                = number } }, Flavor }
--   Slot       the base slot it rolls on (ItemGen picks a base of that slot at the drop's level band)
--   MinLevel   the lowest item level it drops at
--   Champion   set: the power only works for that champion (GearStatService ignores it on anyone else, StatSheet
--              leaves it out when given another champion), and it only drops for that champion
--   Power      Boons are Trials boons (Shared/Trials/Boons) granted through BoonService's gear layer, so every proc,
--              conditional damage and champion Ability hook works unchanged; Stats add to the stat sheet (flat
--              keys, StatSheet.PowerScaled, scale with Power(item level) like affixes do).
--
-- Generic legendaries work for any champion. Every champion with Ability boons in Boons.lua gets a legendary per
-- ability boon that grants it at Epic (wave 1: Ostra, Vex, Bront, Skadi).
--
--   Legendaries.Get(id) -> legendary?
--   Legendaries.ForSlot(slot, itemLevel, championId?) -> { legendary }   what can drop there (stable order)
--   Legendaries.Eligible(itemLevel, championId?) -> { legendary }        across every slot
--   Legendaries.CanUse(id, championId?) -> boolean
--   Legendaries.Describe(id) -> { string }                               lines for a tooltip

local Boons = require(script.Parent.Parent.Trials.Boons)
local Classes = require(script.Parent.Classes)

local Legendaries = {}

-- Classes (ONLINE.md "Classes"): a champion legendary belongs to the class whose pool holds that champion's kit
-- (Class = Classes.ForChampion(Champion)); the body a hero wears is cosmetic. Every `who` below (CanUse, ForSlot,
-- Eligible, and ItemGen / StatSheet's championId) may be a class id (preferred: matches entry.Class) or, for older
-- callers, a champion id (matches entry.Champion, or the class that champion's kit belongs to).

-- `owner`: a champion id (an ability legendary for that champion's kit; Class = its class) or a class id (a class power
-- legendary, Shared/Trials/Boons Kind "Legendary": works for that class whatever abilities are slotted).
local function legendary(id: string, name: string, slot: string, minLevel: number, boons, stats, flavor: string, owner: string?)
	local isClass = owner ~= nil and Classes.IsValid(owner)
	local champion = if isClass then nil else owner
	return {
		Id = id,
		Name = name,
		Slot = slot,
		MinLevel = minLevel,
		Champion = champion,
		Class = if isClass then owner elseif champion then Classes.ForChampion(champion) else nil,
		Power = table.freeze({ Boons = table.freeze(boons or {}), Stats = table.freeze(stats or {}) }),
		Flavor = flavor,
	}
end

local list = {
	-- ------------------------------------------------------------------ generic
	legendary("kusanagi", "Kusanagi, the Grass-Cutter", "Weapon", 1,
		{ AresDoomStrike = "Epic" }, { Damage = 0.1 },
		"Drawn from the tail of the eight-headed serpent."),
	legendary("gungnir_splinter", "Splinter of Gungnir", "Weapon", 10,
		{ ZeusChainLightning = "Epic" }, { CritChance = 0.04 },
		"The spear never misses; neither does its storm."),
	legendary("aegis_fragment", "Fragment of the Aegis", "Offhand", 1,
		{ WinterGlacialArmor = "Epic" }, { Armor = 6 },
		"A shard of Athena's shield, still cold with the Gorgon's stare."),
	legendary("yata_no_kagami", "Yata no Kagami", "Offhand", 20,
		{ WinterShatter = "Epic" }, { CritChance = 0.03 },
		"The mirror that drew the sun out of hiding."),
	legendary("crown_of_ra", "Crown of Ra", "Helm", 1,
		{ HeliosSunfire = "Epic", HeliosRadiance = "Rare" }, nil,
		"Wear the noon, and all who face you burn."),
	legendary("fimbul_mantle", "Mantle of Fimbulvetr", "Chest", 10,
		{ WinterFrostbite = "Epic", WinterShatter = "Rare" }, nil,
		"Three winters stitched into one cloak."),
	legendary("jaws_of_ammit", "Jaws of Ammit", "Gloves", 1,
		{ AresExecution = "Epic" }, { Lifesteal = 0.02 },
		"The Devourer waits beside the scales for the heavy hearts."),
	legendary("talaria_of_hermes", "Talaria of Hermes", "Boots", 1,
		{ HermesSecondWind = "Epic" }, { MoveSpeed = 0.06 },
		"Borrowed. Hermes has not noticed yet."),
	legendary("raijin_stride", "Raijin's Stride", "Boots", 20,
		{ ZeusThunderStep = "Epic", WinterColdSnap = "Rare" }, nil,
		"Every step a drumbeat; every drumbeat a thunderclap."),
	legendary("megingjord", "Megingjord", "Belt", 10,
		{ DemeterReaping = "Epic" }, { MaxHealthPct = 0.1 },
		"Thor's girdle doubles strength. This copy settles for health."),
	legendary("eye_of_horus", "Eye of Horus", "Amulet", 1,
		{ HeliosSolarFlare = "Epic" }, { CritChance = 0.03, CritDamage = 0.15 },
		"Torn out, made whole, and never again blind."),
	legendary("golden_sheaf", "Demeter's Golden Sheaf", "Amulet", 10,
		{ DemeterOvergrowth = "Epic", DemeterAbundance = "Rare" }, nil,
		"The first harvest, bound in gold thread."),
	legendary("andvaranaut", "Andvaranaut", "Ring", 1,
		{ ZeusStaticDischarge = "Rare" }, { GoldFind = 0.35, MagicFind = 0.25 },
		"The dwarf's ring makes gold. The curse is free."),
	legendary("ring_of_gyges", "Ring of Gyges", "Ring", 20,
		{ AresSlayer = "Epic" }, { DamageVsBosses = 0.1 },
		"Turn the bezel inward and strike unseen."),
	legendary("heart_scarab", "Heart Scarab of Ani", "Relic", 1,
		{ DemeterLifesteal = "Epic" }, { Healing = 0.1 },
		"It tells the scales whatever you need them to hear."),
	legendary("mjolnir_shard", "Shard of Mjolnir", "Relic", 20,
		{ AresRupture = "Epic" }, { DamageVsElites = 0.12 },
		"Even a sliver of the hammer wants to come back to the hand."),

	-- ------------------------------------------------------------------ Ostra (OstraService ability boons)
	legendary("dawnsplitter_prism", "Dawnsplitter Prism", "Weapon", 5,
		{ OstraSplitBeam = "Epic" }, { Healing = 0.05 },
		"One ray in, two rays out.", "Ostra"),
	legendary("garland_first_bloom", "Garland of the First Bloom", "Offhand", 10,
		{ OstraFullBloom = "Epic" }, { MaxHealthPct = 0.05 },
		"It flowered on the first morning and never closed.", "Ostra"),
	legendary("sandals_rising_sun", "Sandals of the Rising Sun", "Boots", 15,
		{ OstraBlazingStep = "Epic" }, { MoveSpeed = 0.04 },
		"Where they tread, the dawn follows a step behind.", "Ostra"),

	-- ------------------------------------------------------------------ Vex (AbilityHandlers ability boons)
	legendary("starfall_repeater", "Starfall Repeater", "Weapon", 5,
		{ VexSplitShard = "Epic" }, { CritChance = 0.03 },
		"Loaded with the shards of a broken constellation.", "Vex"),
	legendary("bracers_returning_star", "Bracers of the Returning Star", "Gloves", 10,
		{ VexReturningBolt = "Epic" }, { Damage = 0.05 },
		"What is thrown to the sky comes home.", "Vex"),
	legendary("binding_constellation", "The Binding Constellation", "Amulet", 15,
		{ VexStarRoot = "Epic" }, { CritDamage = 0.12 },
		"Seven stars on a chain, each one a knot.", "Vex"),

	-- ------------------------------------------------------------------ Bront (AbilityHandlers ability boons)
	legendary("rending_greataxe", "The Rending Greataxe", "Weapon", 5,
		{ BrontCleaveWave = "Epic" }, { Lifesteal = 0.015 },
		"Its backswing splits the ground as easily as the foe.", "Bront"),
	legendary("hurlers_grips", "Hurler's Grips", "Gloves", 10,
		{ BrontRicochet = "Epic" }, { DamageVsElites = 0.08 },
		"The axe always finds a second head.", "Bront"),
	legendary("quakestriders", "Quakestriders", "Boots", 15,
		{ BrontQuakeLeap = "Epic" }, { MaxHealthPct = 0.05 },
		"Mountains fall the way they rise: all at once.", "Bront"),

	-- ------------------------------------------------------------------ Skadi (SkadiService ability boons)
	legendary("javelin_shatterpoint", "Javelin of the Shatterpoint", "Weapon", 5,
		{ SkadiShatter = "Epic" }, { CritDamage = 0.12 },
		"Thrown true, it finds the crack in any ice.", "Skadi"),
	legendary("glacier_heart", "Heart of the Glacier", "Offhand", 10,
		{ SkadiDeepFreeze = "Epic" }, { Armor = 4 },
		"It beats once a winter.", "Skadi"),
	legendary("crown_long_winter", "Crown of the Long Winter", "Helm", 15,
		{ SkadiLongWinter = "Epic" }, { CooldownReduction = 0.04 },
		"Snow never melts beneath it.", "Skadi"),

	-- ------------------------------------------------------------------ Section 3 "loot that makes you shout":
	-- build-defining ability legendaries for the classes that had none (Slayer, Shadow) and a second Guardian kit
	legendary("scarab_of_the_noon_wall", "Scarab of the Noon Wall", "Belt", 5,
		{ KhepriSandburst = "Epic" }, { Armor = 5 },
		"Khepri's walls were never meant to stand. They were meant to fall on someone.", "Khepri"),
	legendary("cinderheart_knuckles", "Cinderheart Knuckles", "Gloves", 5,
		{ KorrinFlameWave = "Epic" }, { Damage = 0.05 },
		"Every uppercut lights a road for the next one.", "Korrin"),
	legendary("inkwell_of_the_last_word", "Inkwell of the Last Word", "Weapon", 10,
		{ OrenInkCrescent = "Epic" }, { CritDamage = 0.12 },
		"The final stroke of a calligraphy carries the whole poem.", "Oren"),
	legendary("spindle_of_the_fates", "Spindle of the Fates", "Offhand", 5,
		{ AriadneThreadNeedle = "Rare" }, { CritChance = 0.03 },
		"Two more lives on the thread, and then the snip.", "Ariadne"),
	legendary("nights_open_hand", "Night's Open Hand", "Gloves", 10,
		{ NyxFanOfKnives = "Epic" }, { MoveSpeed = 0.04 },
		"Nyx never throws one knife when the dark has three.", "Nyx"),

	-- ------------------------------------------------------------------ class powers (2026-12-18, ONLINE.md "Build-defining
	-- items"): Boons Kind "Legendary", run by Services/Online/LegendaryPowers; they work whatever kit is slotted
	legendary("aegis_of_the_unbroken", "Aegis of the Unbroken", "Offhand", 8,
		{ GuardianIronPull = "Epic" }, { Armor = 6 },
		"Every shield is a promise: stand behind me.", "Guardian"),
	legendary("thornplate_of_the_scarp", "Thornplate of the Scarp", "Chest", 15,
		{ GuardianThorns = "Epic" }, { MaxHealthPct = 0.06 },
		"Forged from the spines of the Eastern Scarp. It bites back.", "Guardian"),
	legendary("furnace_heart_cuirass", "Furnace-Heart Cuirass", "Chest", 12,
		{ SlayerFurnace = "Epic" }, { Damage = 0.04 },
		"Stoke it with rage and it will not go out.", "Slayer"),
	legendary("headsmans_hood", "The Headsman's Hood", "Helm", 18,
		{ SlayerHeadsman = "Epic" }, { DamageVsElites = 0.08 },
		"No face, no name, no mercy. Only the verdict.", "Slayer"),
	legendary("mask_of_the_hunted", "Mask of the Hunted", "Helm", 8,
		{ ShadowMark = "Epic" }, { CritChance = 0.03 },
		"Once it has seen your back, it never forgets it.", "Shadow"),
	legendary("death_lotus_pendant", "Death Lotus Pendant", "Amulet", 15,
		{ ShadowLotus = "Epic" }, { MoveSpeed = 0.04 },
		"Each petal a blade; it only blooms on a corpse.", "Shadow"),
	legendary("lattice_of_thessa", "Lattice of Thessa", "Ring", 12,
		{ ArcanistLattice = "Epic" }, { CritDamage = 0.1 },
		"A ring of copper wire that hums when you think too hard.", "Arcanist"),
	legendary("censer_of_mercy", "Censer of Mercy", "Amulet", 10,
		{ OracleCenser = "Epic" }, { Healing = 0.06 },
		"Mercy, poured out too freely, becomes judgement.", "Oracle"),
	legendary("lantern_of_the_last_rite", "Lantern of the Last Rite", "Relic", 15,
		{ OracleLastRite = "Epic" }, { Damage = 0.05 },
		"Lit for the dying. It burns brightest in battle.", "Oracle"),
}

local byId: { [string]: any } = {}
for _, entry in list do
	assert(byId[entry.Id] == nil, `duplicate legendary {entry.Id}`)
	for boonId, rarity in entry.Power.Boons do
		local boon = Boons.Get(boonId)
		assert(boon, `legendary {entry.Id}: unknown boon {boonId}`)
		assert(Boons.IsRarity(rarity), `legendary {entry.Id}: bad rarity {rarity}`)
		assert(boon.Champion == nil or boon.Champion == entry.Champion, `legendary {entry.Id}: {boonId} belongs to {boon.Champion}`)
		assert(boon.Class == nil or boon.Class == entry.Class, `legendary {entry.Id}: {boonId} is a {boon.Class} power`)
	end
	table.freeze(entry)
	byId[entry.Id] = entry
end

Legendaries.List = list
Legendaries.ById = byId

function Legendaries.Get(id: string?): any
	return if id then byId[id] else nil
end

-- A short "what it needs" note for a granted boon (tooltips; ItemSets uses it too): an ability boon needs its ability
-- slotted, a class power its class. nil for generic boons.
local abilityNames: { [string]: string }? = nil
function Legendaries.Requirement(boonId: string, classId: string?): string?
	local boon = Boons.Get(boonId)
	if not boon then
		return nil
	end
	if boon.Kind == "Ability" and boon.Effect and boon.Effect.Ability then
		if abilityNames == nil then
			abilityNames = {}
			local ok, definitions = pcall(function()
				return require(script.Parent.Parent:WaitForChild("AbilityDefinitions")) :: any
			end)
			if ok and type(definitions) == "table" then
				for abilityId, def in definitions do
					if type(def) == "table" and type(def.DisplayName) == "string" then
						(abilityNames :: any)[abilityId] = def.DisplayName
					end
				end
			end
		end
		local name = (abilityNames :: any)[boon.Effect.Ability] or boon.Effect.Ability
		return `   (needs {name} equipped{if classId then `, {classId} only` else ""})`
	end
	if boon.Kind == "Legendary" and boon.Class then
		local needs = boon.Effect and boon.Effect.Needs
		if needs then
			return `   ({boon.Class} power: needs the class ability {needs} equipped)`
		end
		return `   ({boon.Class} power: works with any kit)`
	end
	return nil
end

-- Whether `entry` works for `who` (a class id, a champion id, or nil = anyone; see the Classes note at the top).
local function fits(entry, who: string?): boolean
	if (entry.Champion == nil and entry.Class == nil) or who == nil then
		return true
	end
	if Classes.IsValid(who) then
		return entry.Class == who
	end
	return entry.Champion == who or (entry.Class ~= nil and Classes.ForChampion(who) == entry.Class)
end

function Legendaries.CanUse(id: string?, championId: string?): boolean
	local entry = Legendaries.Get(id)
	return entry ~= nil and fits(entry, championId)
end

local function eligible(entry, itemLevel: number, championId: string?): boolean
	if itemLevel < entry.MinLevel then
		return false
	end
	-- class legendaries only drop for their class (anyone when championId is nil: debug grants)
	return fits(entry, championId)
end

-- The class legendaries of `classId` (stable order): the Forge / debug tools list them.
function Legendaries.ForClass(classId: string): { any }
	local out = {}
	for _, entry in list do
		if entry.Class == classId then
			table.insert(out, entry)
		end
	end
	return out
end

function Legendaries.ForSlot(slot: string, itemLevel: number, championId: string?): { any }
	local out = {}
	for _, entry in list do
		if entry.Slot == slot and eligible(entry, itemLevel, championId) then
			table.insert(out, entry)
		end
	end
	return out
end

function Legendaries.Eligible(itemLevel: number, championId: string?): { any }
	local out = {}
	for _, entry in list do
		if eligible(entry, itemLevel, championId) then
			table.insert(out, entry)
		end
	end
	return out
end

-- The power as tooltip lines: each granted boon's description (Boons.Describe), what it needs (the ability it changes
-- must be equipped; a class power works for that class with any kit), then nothing for Stats (the tooltip lists those
-- through StatSheet.Describe).
function Legendaries.Describe(id: string): { string }
	local entry = byId[id]
	local out = {}
	if entry then
		local ids = {}
		for boonId in entry.Power.Boons do
			table.insert(ids, boonId)
		end
		table.sort(ids)
		for _, boonId in ids do
			local boon = Boons.Get(boonId)
			table.insert(out, `{boon.Name}: {Boons.Describe(boonId, entry.Power.Boons[boonId])}`)
			local note = Legendaries.Requirement(boonId, entry.Class)
			if note then
				table.insert(out, note)
			end
		end
	end
	return out
end

return Legendaries
