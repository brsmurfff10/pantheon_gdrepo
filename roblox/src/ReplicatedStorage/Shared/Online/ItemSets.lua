-- Pantheon Online item sets (roblox/ONLINE.md "Section 3: loot that makes you shout"): named sets of 4-5 pieces, one
-- per class plus a generic one. A set item is an ordinary item of rarity "Set" (Shared/Online/Rarities: green, 4
-- affixes, no legendary power) with Item.Set = set id; its base slot picks the piece (name). Wearing 2 / 4 different
-- pieces of one set turns on its bonuses. Shared and pure: GearStatService folds BonusSheet into the stat sheet, the
-- tooltip shows progress, ItemNames names the pieces, CraftService / LootService roll set drops.
--
-- A set: { Id, Name, Class? (a Shared/Online/Classes id: the bonuses only work for that class; nil = anyone),
--          Patron? (a patron god's champion id: the bonuses work only while pledged to it; see "Patron sets"), Color,
--          Pieces = { [baseSlot] = piece name } (baseSlot as ItemBases: "Ring" for either ring),
--          Bonuses = { { Pieces = n, Stats = { [StatSheet key] = number }?, Boons = { [boonId] = rarity }?, Text? } } }
--   Stats are StatSheet keys (flat PowerScaled ones, Armor / MaxHealth, scale with the best piece's item level like
--   affixes); Boons are Trials boons granted through BoonService's gear layer exactly like legendary powers (so a
--   class set's champion ability boon changes that ability whenever it is slotted).
--
-- API:
--   ItemSets.Order / ItemSets.List / ItemSets.Get(id)
--   ItemSets.Piece(setId, baseSlot) -> name?            ItemSets.PieceName(item) -> string?
--   ItemSets.Counts(equipment) -> { [setId] = n }       distinct pieces worn (two rings of one set count once)
--   ItemSets.BonusSheet(equipment, classId?, patronId?) -> sheet   every active bonus as StatSheet keys ("Boon:<id>"
--                                                        grants); a patron set counts only with its god as patronId
--   ItemSets.Works(setId, classId?, patronId?) -> bool  ItemSets.Requirement(setId) -> "Needs X as your patron god"?
--   ItemSets.PatronSet(championId) -> set?              ItemSets.PatronBonus(equipment, patronId?) -> effects
--                                                        (PatronService: Favoured / Form / proc / empowered gift)
--   ItemSets.Describe(setId, count?) -> { { Pieces, Active, Lines = { string } } }   tooltip rows
--   ItemSets.Roll(rng, classId?, patronId?) -> (setId, baseSlot)   a set drop: your class's set 3x as likely, the
--                                                        generic 1x, your patron's set 1.5x (other gods' never),
--                                                        other classes' 0.5x (to trade); the piece slot uniform; never
--                                                        a RaidOnly set (Raiment of the Unlit: RaidService)
--   ItemSets.RaidSet(classId) -> set?                    the class's Raiment of the Unlit
--   ItemSets.DropChance = { Boss, Elite, Rift }          LootService's extra set roll per kill (CraftService.RollSetDrop)

local Boons = require(script.Parent.Parent.Trials.Boons)
local Classes = require(script.Parent.Classes)
local Patrons = require(script.Parent.Patrons)
local StatSheet = require(script.Parent.StatSheet)

local ItemSets = {}

ItemSets.DropChance = table.freeze({ Boss = 0.15, Elite = 0.035, Rift = 0.35 })

local function bonus(pieces: number, stats: { [string]: number }?, boons: { [string]: string }?, text: string?, patron: { [string]: any }?)
	return table.freeze({
		Pieces = pieces,
		Stats = table.freeze(stats or {}),
		Boons = table.freeze(boons or {}),
		Text = text,
		Patron = if patron then table.freeze(patron) else nil,
	})
end

local list = {
	{
		Id = "dunewarden",
		Name = "Regalia of the Dunewarden",
		Class = "Guardian",
		Color = Color3.fromRGB(226, 178, 92),
		Pieces = {
			Helm = "Scarab Crown of the Dunewarden",
			Chest = "Sandplate of the Dunewarden",
			Offhand = "Sun-Disc of the Dunewarden",
			Belt = "Girdle of the Dunewarden",
			Boots = "Treads of the Dunewarden",
		},
		Bonuses = {
			bonus(2, { Armor = 10, MaxHealthPct = 0.08 }),
			bonus(4, { DamageVsElites = 0.1 }, { GuardianSunwall = "Epic" },
				"Your Resolve becomes a weapon: every spend erupts and pulls the crowd onto you."),
		},
	},
	{
		Id = "emberfist",
		Name = "Emberfist Harness",
		Class = "Slayer",
		Color = Color3.fromRGB(240, 96, 70),
		Pieces = {
			Weapon = "Emberfist Cestus",
			Gloves = "Emberfist Wraps",
			Chest = "Emberfist Harness",
			Ring = "Emberfist Signet",
			Boots = "Emberfist Sandals",
		},
		Bonuses = {
			bonus(2, { Damage = 0.08, CritChance = 0.03 }),
			bonus(4, { Damage = 0.05 }, { SlayerUnending = "Epic" },
				"The fire never goes out: Fury stays with you between fights and skills don't burn all of it."),
		},
	},
	{
		Id = "nightveil",
		Name = "Nightveil Raiment",
		Class = "Shadow",
		Color = Color3.fromRGB(170, 110, 255),
		Pieces = {
			Helm = "Nightveil Cowl",
			Gloves = "Nightveil Grips",
			Boots = "Nightveil Slippers",
			Amulet = "Nightveil Moonstone",
			Weapon = "Nightveil Kris",
		},
		Bonuses = {
			bonus(2, { CritDamage = 0.2, MoveSpeed = 0.04 }),
			bonus(4, { CritChance = 0.03 }, { ShadowEcho = "Epic" },
				"A full combo strikes twice: your finisher's shadow follows it in."),
		},
	},
	{
		Id = "starwoven",
		Name = "Starwoven Vestments",
		Class = "Arcanist",
		Color = Color3.fromRGB(90, 170, 255),
		Pieces = {
			Weapon = "Starwoven Wand",
			Offhand = "Starwoven Orrery",
			Helm = "Starwoven Diadem",
			Chest = "Starwoven Robe",
			Amulet = "Starwoven Pendant",
		},
		Bonuses = {
			bonus(2, { CooldownReduction = 0.06, Damage = 0.05 }),
			bonus(4, { Damage = 0.05 }, { ArcanistControlled = "Epic" },
				"Ride the edge: build to 100 Overload on purpose; the vent is now your biggest spell."),
		},
	},
	{
		Id = "dawnmantle",
		Name = "Dawnmantle of the First Light",
		Class = "Oracle",
		Color = Color3.fromRGB(110, 230, 170),
		Pieces = {
			Offhand = "Dawnmantle Lamp",
			Chest = "Dawnmantle Vestment",
			Helm = "Dawnmantle Halo",
			Ring = "Dawnmantle Band",
			Relic = "Dawnmantle Reliquary",
		},
		Bonuses = {
			bonus(2, { Healing = 0.12, MaxHealthPct = 0.05 }),
			bonus(4, { Healing = 0.05 }, { OracleCommunion = "Epic" },
				"Every Grace spend becomes a sunburst that heals the whole group and burns the enemies in it."),
		},
	},
	{
		Id = "wayfarer",
		Name = "Wayfarer's Kit of Hermes",
		Class = nil,
		Color = Color3.fromRGB(40, 220, 220),
		Pieces = {
			Boots = "Wayfarer's Winged Boots",
			Belt = "Wayfarer's Satchel",
			Gloves = "Wayfarer's Gloves",
			Ring = "Wayfarer's Coin-Ring",
		},
		Bonuses = {
			bonus(2, { MoveSpeed = 0.06, GoldFind = 0.25 }),
			bonus(4, { MagicFind = 0.2 }, { HermesSecondWind = "Epic", HermesFleetFoot = "Epic" },
				"Your dash shields you and comes back sooner."),
		},
	},
	-- Raiment of the Unlit (ONLINE.md "Raids"): the Halls of Erebus' class sets. RaidOnly: never rolled by ItemSets.Roll
	-- (world / rift / Forge drops); they come from the raid's bosses (RaidService) and Melinoe's Umbral Shard vendor.
	{
		Id = "unlit_guardian",
		Name = "Raiment of the Unlit: Bulwark",
		Class = "Guardian",
		RaidOnly = true,
		Color = Color3.fromRGB(150, 120, 255),
		Pieces = {
			Helm = "Unlit Greathelm",
			Chest = "Unlit Bastion-Plate",
			Offhand = "Unlit Eclipse-Shield",
			Gloves = "Unlit Gauntlets",
			Boots = "Unlit Sabatons",
		},
		Bonuses = {
			bonus(2, { Armor = 14, MaxHealthPct = 0.1 }),
			bonus(4, { DamageVsBosses = 0.1 }, { BrontQuakeLeap = "Epic", DemeterDeepRoots = "Epic" },
				"Your leap shakes the dark loose; the night roots you in place."),
		},
	},
	{
		Id = "unlit_slayer",
		Name = "Raiment of the Unlit: Reaver",
		Class = "Slayer",
		RaidOnly = true,
		Color = Color3.fromRGB(150, 120, 255),
		Pieces = {
			Weapon = "Unlit Night-Cleaver",
			Helm = "Unlit Visage",
			Chest = "Unlit Hauberk",
			Gloves = "Unlit Knuckle-Guards",
			Belt = "Unlit War-Girdle",
		},
		Bonuses = {
			bonus(2, { Damage = 0.1, DamageVsBosses = 0.06 }),
			bonus(4, nil, { OrenInkCrescent = "Epic", AresRupture = "Epic" },
				"Brushstrokes fling night-ink; every 5th hit bursts."),
		},
	},
	{
		Id = "unlit_shadow",
		Name = "Raiment of the Unlit: Nightblade",
		Class = "Shadow",
		RaidOnly = true,
		Color = Color3.fromRGB(150, 120, 255),
		Pieces = {
			Weapon = "Unlit Moon-Kris",
			Helm = "Unlit Shroud",
			Gloves = "Unlit Silk-Grips",
			Boots = "Unlit Hush-Steps",
			Ring = "Unlit Signet of Nyx",
		},
		Bonuses = {
			bonus(2, { CritChance = 0.05, CritDamage = 0.15 }),
			bonus(4, nil, { AriadneThreadNeedle = "Epic", AresExecution = "Epic" },
				"The needle bounces through the dark; the wounded fall."),
		},
	},
	{
		Id = "unlit_arcanist",
		Name = "Raiment of the Unlit: Voidcaller",
		Class = "Arcanist",
		RaidOnly = true,
		Color = Color3.fromRGB(150, 120, 255),
		Pieces = {
			Weapon = "Unlit Star-Eater Wand",
			Offhand = "Unlit Black Orrery",
			Chest = "Unlit Robe of Nothing",
			Amulet = "Unlit Hollow Pendant",
			Relic = "Unlit Lamp of Erebus",
		},
		Bonuses = {
			bonus(2, { CooldownReduction = 0.06, Damage = 0.07 }),
			bonus(4, nil, { VexReturningBolt = "Epic", ZeusStaticDischarge = "Epic" },
				"Bolts come back for more; kills arc lightning."),
		},
	},
	{
		Id = "unlit_oracle",
		Name = "Raiment of the Unlit: Lightkeeper",
		Class = "Oracle",
		RaidOnly = true,
		Color = Color3.fromRGB(150, 120, 255),
		Pieces = {
			Offhand = "Unlit Last Candle",
			Helm = "Unlit Halo of Ash",
			Chest = "Unlit Vestment",
			Boots = "Unlit Pilgrim-Steps",
			Relic = "Unlit Reliquary",
		},
		Bonuses = {
			bonus(2, { Healing = 0.14, MaxHealthPct = 0.06 }),
			bonus(4, nil, { OstraFullBloom = "Epic", DemeterOvergrowth = "Epic" },
				"Morning Bloom blooms fully; your hits now and then mend you."),
		},
	},
}

-- the Faction War's sets (ONLINE.md "Factions"): one per banner, any class, sold only by that banner's quartermaster
-- (FactionService, War Marks). RaidOnly: never rolled or forged, soulbound.
table.insert(list, {
	Id = "concord_aegis",
	Name = "Aegis of the Concord",
	RaidOnly = true,
	Color = Color3.fromRGB(255, 206, 96),
	Pieces = {
		Helm = "Sunlit Crest of the Concord",
		Chest = "Gilded Cuirass of the Concord",
		Gloves = "Sky-Bronze Gauntlets of the Concord",
		Belt = "Hearth-Girdle of the Concord",
		Boots = "Greaves of the Concord",
	},
	Bonuses = {
		bonus(2, { Armor = 12, MaxHealthPct = 0.06 }),
		bonus(4, { Damage = 0.08, CritChance = 0.04 }, nil, "The heights stand behind you: +8% damage, +4% crit chance."),
	},
})
table.insert(list, {
	Id = "pact_panoply",
	Name = "Panoply of the Pact",
	RaidOnly = true,
	Color = Color3.fromRGB(184, 120, 255),
	Pieces = {
		Helm = "Gravewarden's Hood of the Pact",
		Chest = "Styx-Black Hauberk of the Pact",
		Gloves = "Asphodel Grips of the Pact",
		Belt = "Obol-Chain of the Pact",
		Boots = "Ferryman's Treads of the Pact",
	},
	Bonuses = {
		bonus(2, { Armor = 12, MaxHealthPct = 0.06 }),
		bonus(4, { Damage = 0.06, Lifesteal = 0.04 }, nil, "The dark keeps what it takes: +6% damage, +4% lifesteal."),
	},
})

-- Patron sets (ONLINE.md "Wave 9" Stream B): one per patron god, 4 pieces (Helm, Chest, Amulet, Relic), class = the
-- god's class, Patron = the god: the bonuses work only while the hero is pledged to that god (BonusSheet / PatronBonus
-- take the patron). Bonus field Patron = { Favoured?, FavouredCooldown?, FormDuration?, FormDamage?, ProcDamage?,
-- Empower? } is read by PatronService (ItemSets.PatronBonus):
--   Favoured / FavouredCooldown   + on top of the Favoured bonus (abilities whose origin is the god: damage and healing
--                                 / shorter cooldown)
--   FormDuration / FormDamage     Champion Form lasts longer / hits harder
--   ProcDamage                    the god's passive procs ("Patron_*" damage) hit harder
--   Empower                       the god's patron passive runs on Patrons.EmpoweredTuning (stronger numbers)
-- Drops: ItemSets.Roll gives the pledged god's set a share of set drops; the Forge's "Patron" recipe (Crafting) makes
-- a piece of your patron's set. Never RaidOnly.
local PATRON_SLOTS = { "Helm", "Chest", "Amulet", "Relic" }
local PATRON_SETS: { { any } } = {
	-- { god, set id, set name, colour, { Helm, Chest, Amulet, Relic piece names }, 2-piece stats, 4-piece boons?, 4-piece text }
	{ "Khepri", "patron_khepri", "Vestments of the Scarab Dawn", Color3.fromRGB(236, 196, 92),
		{ "Scarab Crown of Khepri", "Dawnplate of Khepri", "Heart-Scarab of Khepri", "Sun-Disc Relic of Khepri" },
		{ Armor = 8, MaxHealthPct = 0.05 }, { KhepriSandburst = "Epic" },
		"Sandwall bursts when it crumbles; your Champion Form lasts longer." },
	{ "Plutus", "patron_plutus", "Hoard of the Buried King", Color3.fromRGB(255, 214, 80),
		{ "Gilded Mask of Plutus", "Coinmail of Plutus", "Obol Chain of Plutus", "Strongbox of Plutus" },
		{ Armor = 8, GoldFind = 0.15 }, nil,
		"The Hoard grows deeper and its shield thicker." },
	{ "Bront", "patron_bront", "Forgegear of the Thunder-Smith", Color3.fromRGB(150, 190, 255),
		{ "Stormhelm of Bront", "Anvilplate of Bront", "Spark-Torc of Bront", "Thunder Anvil of Bront" },
		{ Armor = 6, Damage = 0.04 }, { BrontRicochet = "Epic" },
		"Anvil Heart answers more often and harder; the axe ricochets." },
	{ "Korrin", "patron_korrin", "Wraps of the Unbroken Fist", Color3.fromRGB(255, 120, 70),
		{ "Ember Crest of Korrin", "Battle-Wraps of Korrin", "Fist Talisman of Korrin", "Burning Idol of Korrin" },
		{ Damage = 0.05, CritChance = 0.02 }, { KorrinFlameWave = "Epic" },
		"Warpath runs longer and deeper; the uppercut hurls a fire wave." },
	{ "Oren", "patron_oren", "Robes of the Ink Blade", Color3.fromRGB(70, 70, 90),
		{ "Ink-Veil of Oren", "Brushmaster's Robe of Oren", "Inkstone of Oren", "Scroll Case of Oren" },
		{ CritChance = 0.03, CritDamage = 0.10 }, { OrenInkCrescent = "Epic" },
		"Steady Brush opens more fights with a heavier crit; the finisher flings ink." },
	{ "Mammon", "patron_mammon", "Regalia of the Golden Hunger", Color3.fromRGB(230, 180, 40),
		{ "Crown of Mammon", "Gilded Hauberk of Mammon", "Greedstone of Mammon", "Golden Idol of Mammon" },
		{ Damage = 0.04, GoldFind = 0.20 }, nil,
		"Greed pays out sooner and bigger." },
	{ "Nyx", "patron_nyx", "Shroud of the Mother of Night", Color3.fromRGB(120, 80, 200),
		{ "Moonless Hood of Nyx", "Nightsilk of Nyx", "Eclipse Pendant of Nyx", "Starless Lantern of Nyx" },
		{ CritDamage = 0.15, MoveSpeed = 0.03 }, { NyxFanOfKnives = "Epic" },
		"Night's Edge widens and lingers; Umbral Dagger throws a fan." },
	{ "Tamamo", "patron_tamamo", "Kimono of the Nine Tails", Color3.fromRGB(255, 150, 90),
		{ "Fox Mask of Tamamo", "Foxfire Kimono of Tamamo", "Kitsune Bell of Tamamo", "Shrine Charm of Tamamo" },
		{ Damage = 0.04, CooldownReduction = 0.03 }, nil,
		"The fox's favour burns brighter: Favoured abilities and Champion Form gain more." },
	{ "Ariadne", "patron_ariadne", "Garb of the Weaver of Fates", Color3.fromRGB(200, 160, 255),
		{ "Spinner's Veil of Ariadne", "Woven Coat of Ariadne", "Spindle Charm of Ariadne", "Labyrinth Key of Ariadne" },
		{ CooldownReduction = 0.04, CritChance = 0.02 }, { AriadneThreadNeedle = "Epic" },
		"The thread snaps sooner for more; the needle bounces." },
	{ "Vex", "patron_vex", "Mantle of the Star-Torn", Color3.fromRGB(120, 150, 255),
		{ "Rift Crown of Vex", "Star-Torn Mantle of Vex", "Shard Pendant of Vex", "Broken Star of Vex" },
		{ Damage = 0.05, CooldownReduction = 0.02 }, { VexSplitShard = "Epic" },
		"Arcane Hunger runs deeper and lasts longer; bolts burst into stars." },
	{ "Thessa", "patron_thessa", "Raiment of the Storm Mistress", Color3.fromRGB(110, 210, 255),
		{ "Stormcrown of Thessa", "Galeweave of Thessa", "Lightning Torc of Thessa", "Storm Bottle of Thessa" },
		{ Damage = 0.04, CritChance = 0.02 }, nil,
		"Static Charge arcs sooner, to more enemies, for more." },
	{ "Skadi", "patron_skadi", "Furs of the Winter Huntress", Color3.fromRGB(170, 230, 255),
		{ "Frostfang Hood of Skadi", "Winterfur of Skadi", "Rime Talisman of Skadi", "Glacier Heart of Skadi" },
		{ Damage = 0.04, MoveSpeed = 0.03 }, { SkadiDeepFreeze = "Epic" },
		"The hunt freezes deeper; your Champion Form lasts longer." },
	{ "Liora", "patron_liora", "Vestments of the Dawnlight", Color3.fromRGB(255, 236, 150),
		{ "Dawn Halo of Liora", "Sunrise Vestment of Liora", "First-Light Locket of Liora", "Dawn Lantern of Liora" },
		{ Healing = 0.08, MaxHealthPct = 0.04 }, nil,
		"Radiance shields hold more and last longer." },
	{ "Maren", "patron_maren", "Robes of the Tide Keeper", Color3.fromRGB(80, 190, 220),
		{ "Coral Circlet of Maren", "Tidewoven Robe of Maren", "Pearl of Maren", "Tide Conch of Maren" },
		{ Healing = 0.08, Armor = 5 }, nil,
		"Tidewell reaches further and heals more." },
	{ "Ostra", "patron_ostra", "Raiment of the Rising Sun", Color3.fromRGB(255, 190, 90),
		{ "Sunburst Crown of Ostra", "Daybreak Robe of Ostra", "Solar Amulet of Ostra", "Sun Prism of Ostra" },
		{ Healing = 0.06, Damage = 0.03 }, { OstraSplitBeam = "Epic" },
		"Dawnlight blooms more often and wider; the ray splits." },
	{ "Lyra", "patron_lyra", "Garb of the Songweaver", Color3.fromRGB(240, 150, 220),
		{ "Laurel of Lyra", "Song-Silk of Lyra", "Lyre Pendant of Lyra", "Golden Lyre of Lyra" },
		{ Healing = 0.06, CooldownReduction = 0.03 }, nil,
		"The Songweaver's favour carries further: Favoured abilities and Champion Form gain more." },
}
for _, row in PATRON_SETS do
	local god, id, name, color, pieces, stats2, boons4, text4 = table.unpack(row, 1, 8)
	local classId = Classes.ForChampion(god)
	local champion = Classes.HasChampion(classId, god)
	assert(champion, `patron set {id}: {god} is not a class champion`)
	-- the gods with a tunable patron passive get it empowered; the four champion passives get more Favoured / Form
	local tunable = Patrons.EmpoweredTuning(god) ~= nil
	local pieceMap = {}
	for i, slot in PATRON_SLOTS do
		pieceMap[slot] = pieces[i]
	end
	local patron2 = { Favoured = 0.10, FavouredCooldown = 0.05 }
	local patron4 = if tunable
		then { FormDuration = 3, FormDamage = 0.05, ProcDamage = 0.30, Empower = true }
		else { Favoured = 0.10, FavouredCooldown = 0.05, FormDuration = 4, FormDamage = 0.10 }
	table.insert(list, {
		Id = id,
		Name = name,
		Class = classId,
		Patron = god,
		Color = color,
		Pieces = pieceMap,
		Bonuses = {
			bonus(2, stats2, nil, `Devotion: {god}'s Favoured abilities deal 10% more damage and healing and cool down 5% faster.`, patron2),
			bonus(4, nil, boons4, text4, patron4),
		},
	})
end

local byId: { [string]: any } = {}
local order: { string } = {}
for _, set in list do
	assert(byId[set.Id] == nil, `duplicate item set {set.Id}`)
	assert(set.Class == nil or Classes.IsValid(set.Class), `item set {set.Id}: unknown class {tostring(set.Class)}`)
	local count = 0
	for _ in set.Pieces do
		count += 1
	end
	set.PieceCount = count
	for _, b in set.Bonuses do
		assert(b.Pieces <= count, `item set {set.Id}: a {b.Pieces}-piece bonus with {count} pieces`)
		for boonId, rarity in b.Boons do
			local boon = Boons.Get(boonId)
			assert(boon, `item set {set.Id}: unknown boon {boonId}`)
			assert(Boons.IsRarity(rarity), `item set {set.Id}: bad rarity {rarity}`)
			assert(boon.Champion == nil or Classes.HasChampion(set.Class, boon.Champion), `item set {set.Id}: {boonId} is not a {tostring(set.Class)} boon`)
			assert(boon.Class == nil or boon.Class == set.Class, `item set {set.Id}: {boonId} is a {tostring(boon.Class)} power`)
		end
	end
	table.freeze(set.Pieces)
	table.freeze(set.Bonuses)
	table.freeze(set)
	byId[set.Id] = set
	table.insert(order, set.Id)
end

ItemSets.List = table.freeze(list)
ItemSets.ById = byId
ItemSets.Order = table.freeze(order)

function ItemSets.Get(id: any): any
	return if type(id) == "string" then byId[id] else nil
end

function ItemSets.Piece(setId: any, baseSlot: any): string?
	local set = ItemSets.Get(setId)
	return if set and type(baseSlot) == "string" then set.Pieces[baseSlot] else nil
end

function ItemSets.PieceName(item: any): string?
	if type(item) ~= "table" then
		return nil
	end
	return ItemSets.Piece(item.Set, item.Slot)
end

-- { [setId] = { Count, Level } }: distinct piece slots worn, and the best item level among them.
local function tally(equipment: any): { [string]: { Count: number, Level: number, Slots: { [string]: boolean } } }
	local out = {}
	if type(equipment) ~= "table" then
		return out
	end
	for _, item in equipment do
		if type(item) == "table" and ItemSets.PieceName(item) then
			local entry = out[item.Set]
			if not entry then
				entry = { Count = 0, Level = 1, Slots = {} }
				out[item.Set] = entry
			end
			if not entry.Slots[item.Slot] then
				entry.Slots[item.Slot] = true
				entry.Count += 1
			end
			entry.Level = math.max(entry.Level, tonumber(item.ItemLevel) or 1)
		end
	end
	return out
end

function ItemSets.Counts(equipment: any): { [string]: number }
	local out = {}
	for setId, entry in tally(equipment) do
		out[setId] = entry.Count
	end
	return out
end

-- Whether a set's bonuses work for `classId` (nil: anyone, as debug / previews) and, when given, `patronId` (a patron
-- set needs its god as the patron; nil patronId skips that check: Exchange's class filter).
function ItemSets.Works(setId: any, classId: string?, patronId: string?): boolean
	local set = ItemSets.Get(setId)
	if set == nil or not (set.Class == nil or classId == nil or set.Class == classId) then
		return false
	end
	return set.Patron == nil or patronId == nil or set.Patron == patronId
end

-- Strict: what really applies to a hero (a patron set needs exactly its god pledged).
local function active(set: any, classId: string?, patronId: string?): boolean
	return (set.Class == nil or classId == nil or set.Class == classId) and (set.Patron == nil or set.Patron == patronId)
end

-- "Needs Khepri as your patron god" for a patron set, else nil (tooltips: the first line of the first bonus row).
function ItemSets.Requirement(setId: any): string?
	local set = ItemSets.Get(setId)
	if not set or not set.Patron then
		return nil
	end
	local class = Classes.Get(set.Class)
	return `Needs {set.Patron} as your patron god{if class then ` ({class.DisplayName}, level {Patrons.Level}+)` else ""}`
end

-- The patron set of a god (nil if none).
function ItemSets.PatronSet(championId: any): any
	for _, set in list do
		if set.Patron ~= nil and set.Patron == championId then
			return set
		end
	end
	return nil
end

local function addGrant(sheet: { [string]: number }, key: string, value: number)
	sheet[key] = math.max(sheet[key] or 0, value)
end

function ItemSets.BonusSheet(equipment: any, classId: string?, patronId: string?): { [string]: number }
	local sheet: { [string]: number } = {}
	for setId, entry in tally(equipment) do
		local set = byId[setId]
		if set and active(set, classId, patronId) then
			local power = StatSheet.Power(entry.Level)
			for _, b in set.Bonuses do
				if entry.Count >= b.Pieces then
					for key, value in b.Stats do
						local amount = if StatSheet.PowerScaled[key] then math.round(value * power) else value
						sheet[key] = (sheet[key] or 0) + amount
					end
					for boonId, rarity in b.Boons do
						addGrant(sheet, "Boon:" .. boonId, table.find(Boons.Rarities, rarity) or 1)
					end
				end
			end
		end
	end
	return sheet
end

-- The patron-set effects active for a hero pledged to `patronId` (PatronService): the summed Patron fields of the
-- worn bonuses of that god's set. { Set?, Count, Favoured, FavouredCooldown, FormDuration, FormDamage, ProcDamage,
-- Empower }; all zero / false without a patron or pieces.
function ItemSets.PatronBonus(equipment: any, patronId: string?): { [string]: any }
	local out: { [string]: any } = {
		Set = nil, Count = 0, Favoured = 0, FavouredCooldown = 0, FormDuration = 0, FormDamage = 0, ProcDamage = 0,
		Empower = false,
	}
	if type(patronId) ~= "string" then
		return out
	end
	for setId, entry in tally(equipment) do
		local set = byId[setId]
		if set and set.Patron == patronId then
			out.Set = setId
			out.Count = entry.Count
			for _, b in set.Bonuses do
				if entry.Count >= b.Pieces and b.Patron then
					for key, value in b.Patron do
						if type(value) == "number" then
							out[key] = (out[key] or 0) + value
						elseif value == true then
							out[key] = true
						end
					end
				end
			end
		end
	end
	return out
end

local function percent(x: number): string
	return `{math.floor(x * 100 + 0.5)}%`
end

-- Tooltip lines for a bonus's Patron effects.
local function patronLines(set: any, b: any): { string }
	local lines = {}
	local p = b.Patron
	if not p then
		return lines
	end
	if p.Favoured and b.Pieces > 2 then
		table.insert(lines, `{set.Patron}'s Favoured abilities: +{percent(p.Favoured)} more damage and healing, {percent(p.FavouredCooldown or 0)} shorter cooldowns`)
	end
	if p.FormDuration or p.FormDamage then
		table.insert(lines, `Champion Form: +{p.FormDuration or 0}s, +{percent(p.FormDamage or 0)} damage`)
	end
	if p.Empower then
		local text = Patrons.EmpoweredText(set.Patron)
		if text then
			table.insert(lines, `Empowered gift: {text}`)
		end
	end
	if p.ProcDamage then
		table.insert(lines, `{set.Patron}'s passive procs deal +{percent(p.ProcDamage)} damage`)
	end
	return lines
end

-- Legendaries.Requirement (what a granted boon needs), loaded lazily: Legendaries never requires this module, but keep
-- the two independent at load.
local legendariesModule: any = nil
local function requirement(boonId: string, classId: string?): string?
	if legendariesModule == nil then
		local ok, module = pcall(require, script.Parent:WaitForChild("Legendaries"))
		legendariesModule = if ok and type(module) == "table" then module else false
	end
	if legendariesModule and type(legendariesModule.Requirement) == "function" then
		local ok, note = pcall(legendariesModule.Requirement, boonId, classId)
		return if ok and type(note) == "string" then note else nil
	end
	return nil
end

function ItemSets.Describe(setId: any, count: number?): { { Pieces: number, Active: boolean, Lines: { string } } }
	local set = ItemSets.Get(setId)
	local out = {}
	if not set then
		return out
	end
	local need = ItemSets.Requirement(setId)
	for i, b in set.Bonuses do
		local lines = {}
		if need and i == 1 then
			table.insert(lines, need)
		end
		if b.Text then
			table.insert(lines, b.Text)
		end
		for _, line in patronLines(set, b) do
			table.insert(lines, line)
		end
		for _, key in StatSheet.Order do
			local value = b.Stats[key]
			if value then
				table.insert(lines, StatSheet.Describe(key, value))
			end
		end
		local ids = {}
		for boonId in b.Boons do
			table.insert(ids, boonId)
		end
		table.sort(ids)
		for _, boonId in ids do
			local boon = Boons.Get(boonId)
			table.insert(lines, `{boon.Name}: {Boons.Describe(boonId, b.Boons[boonId])}`)
			local note = requirement(boonId, set.Class)
			if note then
				table.insert(lines, note)
			end
		end
		table.insert(out, { Pieces = b.Pieces, Active = (count or 0) >= b.Pieces, Lines = lines })
	end
	return out
end

function ItemSets.RaidSet(classId: any): any
	for _, set in list do
		if set.RaidOnly and set.Class ~= nil and set.Class == classId then
			return set
		end
	end
	return nil
end

function ItemSets.Roll(rng: Random, classId: string?, patronId: string?): (string, string)
	local total = 0
	local weights = {}
	local fallback = nil
	for _, set in list do
		-- a patron set drops only for its own god's followers (1.5x: a pledged hero sees it about a quarter of the time)
		local w = if set.RaidOnly then 0
			elseif set.Patron ~= nil then (if patronId ~= nil and set.Patron == patronId then 1.5 else 0)
			elseif set.Class == nil then 1
			elseif classId == nil or set.Class == classId then 3
			else 0.5
		weights[set.Id] = w
		total += w
		if w > 0 and fallback == nil then
			fallback = set
		end
	end
	local roll = rng:NextNumber() * total
	local picked = fallback or list[1]
	for _, set in list do
		if weights[set.Id] > 0 then
			roll -= weights[set.Id]
			if roll <= 0 then
				picked = set
				break
			end
		end
	end
	local slots = {}
	for slot in picked.Pieces do
		table.insert(slots, slot)
	end
	table.sort(slots)
	return picked.Id, slots[rng:NextInteger(1, #slots)]
end

return table.freeze(ItemSets)
