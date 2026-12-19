-- Pantheon Online secrets, rare named foes and night spawns (roblox/ONLINE.md "A living, interactive world").
-- Pure data + small helpers, shared: Services/Online/SecretsService places and runs the secrets,
-- Services/Online/RareSpawnService the rare foes and the night spawns, Controllers/Online/SecretsUi shows the counts,
-- the lore journal and the found state.
--
-- Secrets (per zone, Secrets.ByZone[zoneId] = { entry }; Secrets.Get(id)):
--   entry = { Id, Zone, Kind, Region, Name, Angle (degrees), Dist (fraction of the region radius), Puzzle?, Lore? }
--   Placement is deterministic: the region's centre (Shared/Online/Regions, zone-local) + Dist x Radius at Angle (both
--   hashed from the id), then the server nudges it out of the zone's collision on a fixed spiral (same place on every
--   server). Kinds:
--     "Chest"   a hidden chest tucked away in the region (F: open; per hero)
--     "Wall"    a chest walled into a cracked alcove: break the wall (attack it), then open the chest
--     "Urns"    a cluster of urns: break them; the marked one (hashed) uncovers the chest
--     "Shrine"  a puzzle shrine; Puzzle = "Braziers" (light the three braziers in the order of their pips),
--               "Plates" (step on all four pressure plates within PlateWindow seconds),
--               "Statues" (turn the three statues until all face the sun dial). Solving pays every hero near it who
--               hasn't solved it yet (reward chest burst + PuzzlesSolved)
--     "Lore"    a lore tablet: F reads it (Lore page; Secrets.Lore[id] = { Title, Text }), the Lore journal tab
--     "Cursed"  a cursed chest: F breaks the seal and waves of the region's mobs pour out; kill them all within
--               CursedTime to claim it (every hero near pays out)
--   Found state per hero: Hero.Secrets = { [secretId] = true } (ProfileService). Tally stats (AchievementService):
--   SecretsFound, PuzzlesSolved, LorePages, CursedChests.
--
-- Rare named foes (Secrets.Rares[zoneId] = { { Id, Name, Title, MobId, Region, Elite, Bonus? (levels over the region
-- max), HealthMult? } }; Secrets.RareConfig): each rolls Chance every CheckEvery seconds once its cooldown is over,
-- while a hero is in the zone; it rises at its region's spot with a golden name plate, the region hears "A rare foe
-- stirs nearby", and its killers get guaranteed good loot (RareKills).
--
-- Night (Secrets.Night): while WorldClockService.Phase() is "Night", camps with a hero near grow spectral variants
-- (tougher, glowing, more XP; SpectralKills); Secrets.NightEvents[zoneId] = a NightOnly world event (WorldEvents) that
-- may rise once a night.

local Secrets = {}

-- Tuning --------------------------------------------------------------------------------------------------------
Secrets.Config = table.freeze({
	ClaimRange = 12, -- studs: F range on chests, tablets, braziers, statues
	PlateWindow = 14, -- seconds to step on every pressure plate
	PlateRadius = 3.2,
	PuzzleReset = 45, -- seconds after a solve (or a failed attempt) before the shrine resets
	PuzzleRewardRange = 45, -- heroes this near the shrine at the solve are paid
	CursedTime = 100, -- seconds to clear a cursed chest's waves
	CursedWaves = 2,
	CursedCount = { 3, 4 }, -- per wave (+1 per extra hero)
	CursedCooldown = 90, -- before the seal reforms after a clear or a failure
	CursedRange = 55, -- heroes this near share the cursed chest
	BreakRespawn = 150, -- seconds before a broken wall / urn is whole again
	-- rewards (gold x Leveling.Power(region level); items via ItemService.RollDrop)
	Rewards = table.freeze({
		Chest = table.freeze({ Gold = 6, Items = 1, MinRarity = "Magic", Essence = 0, Xp = 0.04 }),
		Wall = table.freeze({ Gold = 8, Items = 1, MinRarity = "Magic", Essence = 5, Xp = 0.05 }),
		Urns = table.freeze({ Gold = 8, Items = 1, MinRarity = "Magic", Essence = 5, Xp = 0.05 }),
		Shrine = table.freeze({ Gold = 12, Items = 1, MinRarity = "Rare", Essence = 15, Xp = 0.08 }),
		Lore = table.freeze({ Gold = 0, Items = 0, Essence = 8, Xp = 0.05 }),
		Cursed = table.freeze({ Gold = 16, Items = 2, MinRarity = "Rare", Essence = 20, Xp = 0.1 }),
	}),
})

Secrets.KindInfo = table.freeze({
	Chest = table.freeze({ Name = "Hidden Chest", Verb = "Open the chest", Glyph = "◆" }),
	Wall = table.freeze({ Name = "Walled Cache", Verb = "Open the cache", Glyph = "◆" }),
	Urns = table.freeze({ Name = "Buried Cache", Verb = "Open the cache", Glyph = "◆" }),
	Shrine = table.freeze({ Name = "Puzzle Shrine", Verb = "Study the shrine", Glyph = "★" }),
	Lore = table.freeze({ Name = "Lore Tablet", Verb = "Read the tablet", Glyph = "♦" }),
	Cursed = table.freeze({ Name = "Cursed Chest", Verb = "Break the seal", Glyph = "▼" }),
})

-- Placement -----------------------------------------------------------------------------------------------------
local function hash(s: string): number
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 2147483647
	end
	return h
end
Secrets.Hash = hash

local byZone: { [string]: { any } } = {}
local byId: { [string]: any } = {}
local order: { string } = {}

local function add(zone: string, kind: string, region: string, extra: { [string]: any }?)
	local list = byZone[zone]
	if not list then
		list = {}
		byZone[zone] = list
		table.insert(order, zone)
	end
	local id = `{zone}_S{#list + 1}`
	local h = hash(id)
	local entry = {
		Id = id,
		Zone = zone,
		Kind = kind,
		Region = region,
		Name = Secrets.KindInfo[kind].Name,
		Angle = h % 360,
		Dist = 0.35 + ((h // 360) % 31) / 100, -- 0.35 .. 0.65 of the region radius
	}
	for k, v in extra or {} do
		entry[k] = v
	end
	table.insert(list, entry)
	byId[id] = entry
end

---------------------------------------- Sunscorched Outskirts (1-15)
add("Outskirts", "Chest", "DuneFringe")
add("Outskirts", "Lore", "SphinxCrossing", { Lore = { Title = "The Riddle Unasked", Text = "The Sphinx of the crossing asked no riddle the day Helios fell silent. She only wept, and the sand drank her tears. Travellers say that if you listen at dusk, you can still hear the question she never spoke." } })
add("Outskirts", "Urns", "PriestsCauseway")
add("Outskirts", "Shrine", "HoundFlats", { Puzzle = "Braziers", Name = "Shrine of the Three Flames" })
add("Outskirts", "Wall", "NecropolisApproach")
add("Outskirts", "Cursed", "BrokenColossi", { Name = "Coffer of the Fallen Colossus" })
add("Outskirts", "Chest", "ScarabDunes")
add("Outskirts", "Lore", "RobbersCache", { Lore = { Title = "A Thief's Last Ledger", Text = "Day nine. The vault door opened itself. Ankhu says it is luck; I say a door that wants to be opened wants something in return. We take only the small gold tonight. Day ten. Ankhu did not come back from the lower stair." } })
add("Outskirts", "Shrine", "ObeliskField", { Puzzle = "Statues", Name = "The Sun-Dial of Ra" })
add("Outskirts", "Wall", "GildedVaults")
add("Outskirts", "Chest", "JackalRavine")
add("Outskirts", "Shrine", "SerpentWadi", { Puzzle = "Plates", Name = "The Serpent's Steps" })

---------------------------------------- The Lantern Road (15-25)
add("Yomi", "Chest", "KappaShallows")
add("Yomi", "Lore", "KappaShallows", { Lore = { Title = "The Kappa's Courtesy", Text = "Bow to a kappa and it must bow back, spilling the water from the dish on its head. Without it, the creature is weak as a child. The fishermen of the shallows still bow to every stranger on the road, just in case." } })
add("Yomi", "Shrine", "TenguCrags", { Puzzle = "Braziers", Name = "Shrine of the Mountain Wind" })
add("Yomi", "Urns", "RestlessGraves")
add("Yomi", "Lore", "RestlessGraves", { Lore = { Title = "Paper Lanterns", Text = "Each lantern on the road is a name. When the last mourner forgets it, the flame goes out and the dead walk to find who forgot. Light them, traveller, even the ones that are not yours." } })
add("Yomi", "Wall", "SilkHollow")
add("Yomi", "Cursed", "OniSteps", { Name = "The Oni's Sake Chest" })
add("Yomi", "Shrine", "SilkHollow", { Puzzle = "Plates", Name = "The Web-Walker's Trial" })
add("Yomi", "Chest", "TenguCrags")

---------------------------------------- Fields of Asphodel (25-35)
add("Asphodel", "Chest", "ShadeMeadow")
add("Asphodel", "Lore", "ShadeMeadow", { Lore = { Title = "The Grey Meadow", Text = "Here wander the souls who were neither cruel nor kind. They do not suffer. They do not remember. They pick the pale asphodel and forget, a little more each day, that they ever wanted anything at all." } })
add("Asphodel", "Urns", "HopliteBarrows")
add("Asphodel", "Shrine", "FuriesRise", { Puzzle = "Statues", Name = "The Judgement of the Three" })
add("Asphodel", "Cursed", "WhelpKennels", { Name = "The Kennel-Master's Strongbox" })
add("Asphodel", "Wall", "SorrowingColonnade")
add("Asphodel", "Lore", "SorrowingColonnade", { Lore = { Title = "Orpheus' Last Step", Text = "Carved into the last column, in a hand that shook: 'She was behind me. I heard her breathe. I only wanted to see her face.' Below it, newer, in many hands: 'Do not look back.'" } })
add("Asphodel", "Shrine", "HopliteBarrows", { Puzzle = "Braziers", Name = "Pyre of the Fallen Phalanx" })
add("Asphodel", "Chest", "FuriesRise")

---------------------------------------- Olympus (35-45)
add("Olympus", "Chest", "BrokenColonnade")
add("Olympus", "Lore", "IrisTerrace", { Lore = { Title = "The Rainbow Road", Text = "Iris walked the rainbow between heaven and earth carrying the gods' words. When the thrones went empty she kept walking, carrying nothing, because no one had told her to stop." } })
add("Olympus", "Shrine", "IrisTerrace", { Puzzle = "Statues", Name = "Court of the Twelve" })
add("Olympus", "Urns", "HarpyEyrie")
add("Olympus", "Wall", "HephaestusForge")
add("Olympus", "Cursed", "Stormwall", { Name = "The Thunderer's Reliquary" })
add("Olympus", "Lore", "Hesperides", { Lore = { Title = "The Golden Apples", Text = "Ladon the serpent coiled round the tree for a thousand years and never once tasted the fruit. When Heracles came, the dragon was almost grateful. Guarding a thing forever is its own hunger." } })
add("Olympus", "Shrine", "Hesperides", { Puzzle = "Plates", Name = "The Garden Steps" })
add("Olympus", "Chest", "HarpyEyrie")

---------------------------------------- Frostveil (45-55)
add("Frostveil", "Chest", "Rimewood")
add("Frostveil", "Lore", "DraugrBarrows", { Lore = { Title = "The Barrow-Oath", Text = "A draugr keeps what it was buried with. Gold, grudges, oaths. Jarl Hrafn swore to guard his hall until the sun rose in the north. The sun never has, and the jarl has never slept." } })
add("Frostveil", "Shrine", "Rimewood", { Puzzle = "Braziers", Name = "The Hearth of Skadi" })
add("Frostveil", "Urns", "Wolfden")
add("Frostveil", "Wall", "DraugrBarrows")
add("Frostveil", "Cursed", "GlacierMaw", { Name = "The Frost-Giant's Hoard" })
add("Frostveil", "Lore", "DrownedHulk", { Lore = { Title = "Naglfar's Keel", Text = "The ship of nails is built from the uncut fingernails of the dead. This hulk is not Naglfar, the shipwrights of Frostveil insist. It is only practice." } })
add("Frostveil", "Shrine", "DrownedHulk", { Puzzle = "Plates", Name = "The Shifting Deck" })
add("Frostveil", "Chest", "GlacierMaw")

---------------------------------------- The Sunken Labyrinth (55-65)
add("Labyrinth", "Chest", "ReedMarsh")
add("Labyrinth", "Lore", "FloodedHalls", { Lore = { Title = "Daedalus' Apology", Text = "I built it so that nothing could find its way out. I did not think, until the sea came in, that nothing could find its way in either. Forgive me, Ariadne. The thread was always the only map." } })
add("Labyrinth", "Shrine", "SerpentStair", { Puzzle = "Statues", Name = "The Gorgon's Gaze" })
add("Labyrinth", "Urns", "SirenShoals")
add("Labyrinth", "Wall", "PetrifiedGallery")
add("Labyrinth", "Cursed", "DrownedSanctum", { Name = "Minos' Drowned Treasury" })
add("Labyrinth", "Lore", "BrokenMaze", { Lore = { Title = "Every Seventh Year", Text = "Seven youths and seven maidens, every seventh year. The tally walls of the maze are scratched with their names. Some of the names were scratched from the inside." } })
add("Labyrinth", "Shrine", "BrokenMaze", { Puzzle = "Plates", Name = "The Bull-Leaper's Floor" })
add("Labyrinth", "Chest", "FloodedHalls")

---------------------------------------- The Burning Marches (65-75)
add("Gehenna", "Chest", "CinderFlats")
add("Gehenna", "Lore", "ChainedTitans", { Lore = { Title = "The Chained Ones", Text = "They are not titans, the imps whisper. They are the first who said no. Their chains are forged a link a day in the Hell-Forge, and every link has a name on it." } })
add("Gehenna", "Shrine", "AbishaiRoost", { Puzzle = "Braziers", Name = "Altar of the Coloured Host" })
add("Gehenna", "Urns", "LocustDunes")
add("Gehenna", "Wall", "BrassCitadel")
add("Gehenna", "Cursed", "CharnelPits", { Name = "The Glutton's Larder" })
add("Gehenna", "Lore", "HellForge", { Lore = { Title = "Hephaestus' Rival", Text = "There is a smith in the deep forge who claims he taught the lame god his craft. He hammers chains, crowns and keys, and he has never once made a door." } })
add("Gehenna", "Shrine", "HellForge", { Puzzle = "Statues", Name = "The Anvil-Wardens" })
add("Gehenna", "Chest", "LocustDunes")

---------------------------------------- Pandemonium (75-80)
add("Pandemonium", "Chest", "PlazaSloth")
add("Pandemonium", "Lore", "PlazaGluttony", { Lore = { Title = "The Seven Courts", Text = "Each plaza has its prince, and each prince believes the city was built for them. The architects, long since damned for pride, know better. It was built for the one at the top of the stair." } })
add("Pandemonium", "Shrine", "PlazaGreed", { Puzzle = "Statues", Name = "The Counting-House Idols" })
add("Pandemonium", "Urns", "PlazaEnvy")
add("Pandemonium", "Wall", "PlazaLust")
add("Pandemonium", "Cursed", "PlazaWrath", { Name = "The Wrathful Reliquary" })
add("Pandemonium", "Lore", "PlazaPride", { Lore = { Title = "The Morning Star", Text = "He was the brightest. He is the brightest still. That, the penitents say, is the whole of his punishment: to be seen, forever, by those who no longer look up." } })
add("Pandemonium", "Shrine", "PlazaSloth", { Puzzle = "Braziers", Name = "The Sleepless Lamps" })
add("Pandemonium", "Chest", "PlazaGreed")

for _, list in byZone do
	for _, entry in list do
		if entry.Lore then
			entry.Lore = table.freeze(entry.Lore)
		end
		table.freeze(entry)
	end
	table.freeze(list)
end
Secrets.ByZone = table.freeze(byZone)
Secrets.ZoneOrder = table.freeze(order)

-- Rare named foes -----------------------------------------------------------------------------------------------
Secrets.RareConfig = table.freeze({
	CheckEvery = 60, -- seconds between rolls per rare (while a hero is in its zone)
	Chance = 0.12, -- per roll once off cooldown
	Cooldown = { 900, 1500 }, -- seconds after a kill (or a despawn) before it may rise again
	FirstDelay = { 120, 360 }, -- after the zone first has heroes
	HealthMult = 4, -- on top of the level power (and the elite base)
	Lonely = 240, -- seconds with no hero within LonelyRange before it slinks away
	LonelyRange = 260,
	AnnounceRange = 320, -- heroes within this many studs (or in its region) hear it
	Leash = 70,
	MinRarity = "Rare", -- every killer's guaranteed drop
	Essence = 10,
})

local rares: { [string]: { any } } = {
	Outskirts = {
		-- Spot (bot pass 2026-12-19): its hashed spot sat 55 studs off Amunet's L5 escort route (Story m-act escort,
		-- point (150, -80)); here it is ~150 studs from the route and ~90 from the Hound Flats packs
		{ Id = "Rare_Sabu", Name = "Sabu", Title = "the Salt-Eater", MobId = "ammit_hound", Region = "HoundFlats", Elite = "Vampiric", Spot = Vector3.new(60, 0, -232) },
		{ Id = "Rare_Hapi", Name = "Hapi-Ankh", Title = "the Wrapped Prophet", MobId = "mummified_priest", Region = "NecropolisApproach", Elite = "Shielded" },
		{ Id = "Rare_Meretseger", Name = "Meretseger", Title = "Who Loves Silence", MobId = "serpopard", Region = "SerpentWadi", Elite = "Hasted" },
		{ Id = "Rare_Duat", Name = "Duat-Shard", Title = "the Living Obelisk", MobId = "golem", Region = "ObeliskField", Elite = "Molten" },
	},
	Yomi = {
		{ Id = "Rare_Kuchisake", Name = "Kuchisake", Title = "the Slit Smile", MobId = "jiangshi", Region = "RestlessGraves", Elite = "Hasted" },
		{ Id = "Rare_Gyuki", Name = "Gyuki", Title = "the Ox-Demon", MobId = "oni", Region = "OniSteps", Elite = "Molten" },
		{ Id = "Rare_Kawataro", Name = "Kawataro", Title = "River-Child", MobId = "kappa_elder", Region = "KappaShallows", Elite = "Shielded" },
	},
	Asphodel = {
		{ Id = "Rare_Thanatos", Name = "Thanatos' Echo", Title = "the Gentle End", MobId = "chthonic_spirit", Region = "ShadeMeadow", Elite = "Vampiric" },
		{ Id = "Rare_Leonidas", Name = "Leonidas' Shade", Title = "of the Three Hundred", MobId = "skeletal_hoplite", Region = "HopliteBarrows", Elite = "Shielded" },
		{ Id = "Rare_Lethe", Name = "Lethe-Drinker", Title = "the Forgotten", MobId = "bog_body", Region = "SorrowingColonnade", Elite = "Hasted" },
	},
	Olympus = {
		{ Id = "Rare_Aello", Name = "Aello", Title = "the Storm-Swift", MobId = "harpy", Region = "HarpyEyrie", Elite = "Hasted" },
		{ Id = "Rare_Kedalion", Name = "Kedalion", Title = "the Forge-Guide", MobId = "bronze_hoplite", Region = "HephaestusForge", Elite = "Molten" },
		{ Id = "Rare_Ladon", Name = "Ladon's Get", Title = "Apple-Warden", MobId = "nemean_cub", Region = "Hesperides", Elite = "Vampiric" },
	},
	Frostveil = {
		{ Id = "Rare_Hati", Name = "Hati", Title = "Moon-Chaser", MobId = "rimewolf", Region = "Wolfden", Elite = "Hasted" },
		{ Id = "Rare_Hrafn", Name = "Jarl Hrafn", Title = "the Sleepless", MobId = "draugr", Region = "DraugrBarrows", Elite = "Shielded" },
		{ Id = "Rare_Ymir", Name = "Ymir's Splinter", Title = "the Old Cold", MobId = "rime_golem", Region = "GlacierMaw", Elite = "Molten" },
	},
	Labyrinth = {
		{ Id = "Rare_Euryale", Name = "Euryale", Title = "the Far-Springer", MobId = "gorgon", Region = "PetrifiedGallery", Elite = "Hasted" },
		{ Id = "Rare_Parthenope", Name = "Parthenope", Title = "the Maiden-Voice", MobId = "siren", Region = "SirenShoals", Elite = "Vampiric" },
		{ Id = "Rare_Pasiphae", Name = "Pasiphae's Calf", Title = "the Second Bull", MobId = "minotaur_calf", Region = "BrokenMaze", Elite = "Shielded" },
	},
	Gehenna = {
		{ Id = "Rare_Mammon", Name = "Coin-Eater", Title = "the Swollen", MobId = "cacodemon", Region = "CharnelPits", Elite = "Vampiric" },
		{ Id = "Rare_Abaddon", Name = "Abaddon's Herald", Title = "of the Locusts", MobId = "pazuzu_locust", Region = "LocustDunes", Elite = "Hasted" },
		{ Id = "Rare_Molech", Name = "Molech", Title = "the Furnace-Mouth", MobId = "ifrit", Region = "HellForge", Elite = "Molten" },
	},
	Pandemonium = {
		{ Id = "Rare_Acedia", Name = "Acedia", Title = "the Endless Yawn", MobId = "nuckelavee", Region = "PlazaSloth", Elite = "Shielded" },
		{ Id = "Rare_Invidia", Name = "Invidia", Title = "Green-Eyed", MobId = "mara", Region = "PlazaEnvy", Elite = "Hasted" },
		{ Id = "Rare_Superbia", Name = "Superbia", Title = "Who Would Not Kneel", MobId = "rakshasa", Region = "PlazaPride", Elite = "Molten" },
		{ Id = "Rare_Ira", Name = "Furor", Title = "the Red Mane", MobId = "chimera_cub", Region = "PlazaWrath", Elite = "Vampiric" },
	},
}
local rareById: { [string]: any } = {}
for zone, list in rares do
	for _, r in list do
		r.Zone = zone
		r.Bonus = r.Bonus or 2
		rareById[r.Id] = table.freeze(r)
	end
	table.freeze(list)
end
Secrets.Rares = table.freeze(rares)

-- Night ---------------------------------------------------------------------------------------------------------
Secrets.Night = table.freeze({
	PerCamp = 2, -- spectral variants a camp grows once a night (with a hero within CampRange)
	CampRange = 220,
	MaxPerZone = 10,
	HealthMult = 1.7,
	DamageMult = 1.3,
	LevelBonus = 1,
	XpBonus = 1.0, -- extra XP, x the normal kill XP, to everyone who hurt it
	Color = Color3.fromRGB(130, 220, 255),
	EventChance = 0.7, -- a zone's night event rises this often a night
	EventDelay = { 20, 70 }, -- seconds into the night
})
-- Night-only world events (Shared/Online/WorldEvents defs with NightOnly = true), by zone.
Secrets.NightEvents = table.freeze({
	Outskirts = "NightOfTheRestless",
	Yomi = "HyakkiYagyo",
})

-- Helpers -------------------------------------------------------------------------------------------------------
function Secrets.Get(id: any): any?
	return if type(id) == "string" then byId[id] else nil
end

function Secrets.ForZone(zoneId: any): { any }
	return if type(zoneId) == "string" and byZone[zoneId] then byZone[zoneId] else {}
end

function Secrets.Rare(id: any): any?
	return if type(id) == "string" then rareById[id] else nil
end

-- Every lore entry in zone order: { entry }.
function Secrets.LoreList(): { any }
	local list = {}
	for _, zone in order do
		for _, entry in byZone[zone] do
			if entry.Kind == "Lore" then
				table.insert(list, entry)
			end
		end
	end
	return list
end

-- The zone-local spot an entry wants (before the server's collision nudge), from its region; nil when the region is
-- unknown. `regionLookup(zoneId, regionId)` -> { Center: Vector3, Radius: number }? (Shared/Online/Regions.Get).
function Secrets.LocalSpot(entry: any, regionLookup: (string, string) -> any?): Vector3?
	local region = regionLookup(entry.Zone, entry.Region)
	if not region or typeof(region.Center) ~= "Vector3" then
		return nil
	end
	local a = math.rad(entry.Angle)
	local d = (region.Radius or 60) * entry.Dist
	return Vector3.new(region.Center.X + math.cos(a) * d, 0, region.Center.Z + math.sin(a) * d)
end

-- Counts per zone: { Total, Lore }.
function Secrets.Totals(zoneId: string): (number, number)
	local total, lore = 0, 0
	for _, entry in Secrets.ForZone(zoneId) do
		total += 1
		if entry.Kind == "Lore" then
			lore += 1
		end
	end
	return total, lore
end

return table.freeze(Secrets)
