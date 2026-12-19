-- Pantheon Online item sets (roblox/ONLINE.md "Section 3: loot that makes you shout"): named sets of 4-5 pieces, one
-- per class plus a generic one. A set item is an ordinary item of rarity "Set" (Shared/Online/Rarities: green, 4
-- affixes, no legendary power) with Item.Set = set id; its base slot picks the piece (name). Wearing 2 / 4 different
-- pieces of one set turns on its bonuses. Shared and pure: GearStatService folds BonusSheet into the stat sheet, the
-- tooltip shows progress, ItemNames names the pieces, CraftService / LootService roll set drops.
--
-- A set: { Id, Name, Class? (a Shared/Online/Classes id: the bonuses only work for that class; nil = anyone), Color,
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
--   ItemSets.BonusSheet(equipment, classId?) -> sheet   every active bonus as StatSheet keys ("Boon:<id>" grants)
--   ItemSets.Describe(setId, count?) -> { { Pieces, Active, Lines = { string } } }   tooltip rows
--   ItemSets.Roll(rng, classId?) -> (setId, baseSlot)   a set drop: your class's set 3x as likely, the generic 1x,
--                                                        other classes' 0.5x (to trade); the piece slot uniform; never
--                                                        a RaidOnly set (Raiment of the Unlit: RaidService)
--   ItemSets.RaidSet(classId) -> set?                    the class's Raiment of the Unlit
--   ItemSets.DropChance = { Boss, Elite, Rift }          LootService's extra set roll per kill (CraftService.RollSetDrop)

local Boons = require(script.Parent.Parent.Trials.Boons)
local Classes = require(script.Parent.Classes)
local StatSheet = require(script.Parent.StatSheet)

local ItemSets = {}

ItemSets.DropChance = table.freeze({ Boss = 0.15, Elite = 0.035, Rift = 0.35 })

local function bonus(pieces: number, stats: { [string]: number }?, boons: { [string]: string }?, text: string?)
	return table.freeze({
		Pieces = pieces,
		Stats = table.freeze(stats or {}),
		Boons = table.freeze(boons or {}),
		Text = text,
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

-- Whether a set's bonuses work for `classId` (nil: anyone, as debug / previews).
function ItemSets.Works(setId: any, classId: string?): boolean
	local set = ItemSets.Get(setId)
	return set ~= nil and (set.Class == nil or classId == nil or set.Class == classId)
end

local function addGrant(sheet: { [string]: number }, key: string, value: number)
	sheet[key] = math.max(sheet[key] or 0, value)
end

function ItemSets.BonusSheet(equipment: any, classId: string?): { [string]: number }
	local sheet: { [string]: number } = {}
	for setId, entry in tally(equipment) do
		local set = byId[setId]
		if set and ItemSets.Works(setId, classId) then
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
	for _, b in set.Bonuses do
		local lines = {}
		if b.Text then
			table.insert(lines, b.Text)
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

function ItemSets.Roll(rng: Random, classId: string?): (string, string)
	local total = 0
	local weights = {}
	for _, set in list do
		local w = if set.RaidOnly then 0 elseif set.Class == nil then 1 elseif classId == nil or set.Class == classId then 3 else 0.5
		weights[set.Id] = w
		total += w
	end
	local roll = rng:NextNumber() * total
	local picked = list[#list]
	for _, set in list do
		roll -= weights[set.Id]
		if roll <= 0 then
			picked = set
			break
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
