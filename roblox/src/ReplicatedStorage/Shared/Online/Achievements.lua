-- Pantheon Online achievements, titles, daily tasks and the login streak (roblox/ONLINE.md "Wave 3: the Living
-- World", stream E). Pure data, shared: Services/Online/AchievementService tracks the stats and unlocks, the client's
-- JournalUi shows the same numbers.
--
--   Achievements.Categories         { { Id, Name, Color } } in journal order
--   Achievements.Defs[id] = { Id, Category, Order, Name, Text, Stat, Need, Points, Title?, Rewards = { Gold?,
--                             Essence?, Mount?, Rune = { Id, Count }? }, Hidden? (secret until unlocked) }
--     Stat is a key of the hero's tally (Hero.Tally). An achievement unlocks when Tally[Stat] >= Need.
--   Achievements.Get(id) -> def?    Achievements.List() -> { def } (category, then order)
--   Achievements.ForStat(statKey) -> { def }      (the ones a stat change may unlock)
--   Achievements.TitleOf(id) -> string?            the display title an achievement grants
--   Achievements.Families           { [familyId] = { mobId } }: kills of these count to "Family:<familyId>"
--   Achievements.FamilyOf(mobId) -> familyId?
--   Achievements.Dailies            { { Id, Text, Stat, Need, Rewards } }: the daily task pool
--   Achievements.DailyPick(day, userId) -> { taskId } (3; the first is always the bounty-board task)
--   Achievements.DailyGet(id) -> task?
--   Achievements.LoginRewards       { { Gold?, Essence?, Rune? } } days 1..7 of the login streak (then it repeats
--                                   day 7); Gold is multiplied by Leveling.Power(level) on the server
--   Achievements.LoginReward(streak) -> reward, dayIndex
--   Achievements.Day(unixTime?) -> utc day number
--
-- Stat keys (Hero.Tally; "sum" stats grow with AchievementService.Progress, "max" stats are set to a level reached):
--   Combat       Kills, EliteKills, BossKills, Kill:<mobId>, Family:<familyId>, DungeonsCleared, PartyDungeons,
--                RaidKill:<achlys|erebus>, RaidClears, RaidFlawless, FinderGroups (Social)
--   Exploration  ZonesDiscovered (max), Explored:<zoneId> (max, percent 0-100), Waypoints (max)
--   Progression  Level (max), AbilitiesLearned (max), MaxRank (max), QuestsCompleted, BountiesCompleted,
--                Quest:<questId> (1 once done)
--   Social       Partied (1 once in a party), PartyKills, Trades
--   Events       WorldEvents (events taken part in), WorldEventWins (events completed), Event:<eventId>
--   Collection   MountsOwned (max), MountRides, PetsOwned (max), PetMaxLevel (max), GoldEarned, LoginStreak (max),
--                DailiesDone, Achievements (max: unlocked count)
--   Rewards.Pet = a Shared/Online/Pets id (PetService.Grant), like Rewards.Mount (ONLINE.md "Mounts and Companions")

local Achievements = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

Achievements.Categories = table.freeze({
	table.freeze({ Id = "Combat", Name = "Combat", Color = rgb(235, 96, 80) }),
	table.freeze({ Id = "Exploration", Name = "Exploration", Color = rgb(90, 190, 230) }),
	table.freeze({ Id = "Progression", Name = "Progression", Color = rgb(240, 196, 92) }),
	table.freeze({ Id = "Social", Name = "Social", Color = rgb(120, 220, 150) }),
	table.freeze({ Id = "Events", Name = "World Events", Color = rgb(200, 120, 255) }),
	table.freeze({ Id = "Collection", Name = "Collection", Color = rgb(255, 160, 70) }),
	table.freeze({ Id = "War", Name = "Faction War", Color = rgb(255, 120, 110) }),
})

Achievements.Families = table.freeze({
	Desert = table.freeze({ "sand_wraith", "anubite_jackal", "mummified_priest", "ammit_hound", "serpopard", "golem", "golem_warden", "scarab_swarm", "mimic_pithos" }),
	Yomi = table.freeze({ "kappa", "tengu", "kamaitachi", "jorogumo", "jiangshi", "oni", "shuten_doji", "gashadokuro", "nian", "kappa_elder" }),
	Asphodel = table.freeze({ "shade", "skeletal_hoplite", "erinyes", "keres", "cerberus_whelp", "lemure", "cerberus", "chthonic_spirit", "bog_body", "spartoi" }),
	-- the wave 5 worlds (Zones stream)
	Labyrinth = table.freeze({ "minotaur_calf", "gorgon", "lamia", "hydra_spawn", "siren", "basilisk", "lernaean_leech", "python_spawn", "empusa", "naga_guard" }),
	Gehenna = table.freeze({ "abishai", "abishai_black", "abishai_blue", "abishai_green", "abishai_white", "hellspawn", "imp", "cacodemon", "gallu", "eurynomos", "pazuzu_locust", "ifrit" }),
	Pandemonium = table.freeze({ "hellspawn_v2", "mara", "nuckelavee", "tzitzimitl", "rakshasa", "chimera_cub", "manticore", "banshee" }),
})
local familyOf: { [string]: string } = {}
for family, mobs in Achievements.Families do
	for _, mobId in mobs do
		familyOf[mobId] = family
	end
end

function Achievements.FamilyOf(mobId: any): string?
	return if type(mobId) == "string" then familyOf[mobId] else nil
end

-- id, category, order, name, text, stat, need, points, title?, rewards?, hidden?
local defs: { [string]: any } = {}
local added = 0
local function add(id: string, category: string, name: string, text: string, stat: string, need: number, points: number, extra: any?)
	added += 1
	local def = { Id = id, Category = category, Order = added, Name = name, Text = text, Stat = stat, Need = need, Points = points }
	for k, v in extra or {} do
		def[k] = v
	end
	def.Rewards = def.Rewards or {}
	defs[id] = def
end

-- Combat
add("kills_10", "Combat", "Blooded", "Slay 10 monsters.", "Kills", 10, 10, { Rewards = { Gold = 50 } })
add("kills_250", "Combat", "Monster Hunter", "Slay 250 monsters.", "Kills", 250, 20, { Title = "the Hunter", Rewards = { Gold = 400 } })
add("kills_2000", "Combat", "Thousand Cuts", "Slay 2,000 monsters.", "Kills", 2000, 50, { Title = "the Relentless", Rewards = { Essence = 120 } })
add("elites_25", "Combat", "Elite Hunter", "Defeat 25 elite monsters.", "EliteKills", 25, 20, { Rewards = { Essence = 40 } })
add("jackals_50", "Combat", "Jackal's Bane", "Slay 50 anubite jackals.", "Kill:anubite_jackal", 50, 10, { Rewards = { Gold = 150 } })
add("family_desert", "Combat", "Sunscorched", "Slay 200 creatures of the Sunscorched Outskirts.", "Family:Desert", 200, 25, { Title = "the Sunscorched", Rewards = { Essence = 50 } })
add("family_yomi", "Combat", "Lanternbearer", "Slay 200 yokai of the Lantern Road.", "Family:Yomi", 200, 25, { Title = "Lanternbearer", Rewards = { Mount = "lantern_fox" } })
add("family_asphodel", "Combat", "Shade-Walker", "Slay 200 shades and beasts of Asphodel.", "Family:Asphodel", 200, 25, { Title = "Shade-Walker", Rewards = { Essence = 80 } })
add("boss_warden", "Combat", "Warden-Breaker", "Defeat the Sunken Warden.", "Kill:golem_warden", 1, 20, { Title = "Warden-Breaker", Rewards = { Gold = 300 } })
add("boss_shuten", "Combat", "Oni-Queller", "Defeat Shuten-dōji in his sake hall.", "Kill:shuten_doji", 1, 20, { Title = "Oni-Queller", Rewards = { Gold = 600 } })
add("boss_cerberus", "Combat", "Hound of Hades", "Defeat Cerberus in his court.", "Kill:cerberus", 1, 20, { Title = "Hound of Hades", Rewards = { Gold = 900 } })
add("bosses_all", "Combat", "Bane of the Three Courts", "Defeat 3 zone bosses.", "BossKills", 3, 50, { Rewards = { Mount = "asphodel_nightmare" } })
-- the wave 5 worlds (Zones stream): their creatures and zone bosses
add("family_labyrinth", "Combat", "Thread-Holder", "Slay 200 monsters of the Sunken Labyrinth.", "Family:Labyrinth", 200, 25, { Title = "Thread-Holder", Rewards = { Essence = 150 } })
add("family_gehenna", "Combat", "Ash-Walker", "Slay 200 demons of the Burning Marches.", "Family:Gehenna", 200, 25, { Title = "the Ash-Walker", Rewards = { Essence = 200 } })
add("family_pandemonium", "Combat", "Sin-Eater", "Slay 300 damned of Pandemonium.", "Family:Pandemonium", 300, 30, { Title = "the Sin-Eater", Rewards = { Essence = 300 } })
add("boss_zodd", "Combat", "Death of the Immortal", "Defeat Zodd the Immortal in the Court of Horns.", "Kill:boss_zodd", 1, 25, { Title = "Immortal-Slayer", Rewards = { Gold = 3000 } })
add("boss_moloch", "Combat", "Furnace-Quencher", "Defeat Moloch in his Furnace.", "Kill:boss_moloch", 1, 25, { Title = "Furnace-Quencher", Rewards = { Gold = 4000 } })
add("boss_lucifer", "Combat", "Morning Star Fallen", "Cast down Lucifer on the Throne of Sin.", "Kill:boss_lucifer", 1, 50, { Title = "Starfall", Rewards = { Gold = 6000, Essence = 400 } })
add("dungeon_1", "Combat", "Into the Dark", "Clear a dungeon.", "DungeonsCleared", 1, 10, { Rewards = { Essence = 20 } })
add("dungeon_10", "Combat", "Delver", "Clear 10 dungeons.", "DungeonsCleared", 10, 25, { Title = "the Delver", Rewards = { Essence = 80 } })
-- group content (ONLINE.md "Dungeon Finder" / "Raids"; RaidService / FinderService tally RaidKill:<boss>, RaidClears,
-- RaidFlawless, FinderGroups)
add("finder_5", "Social", "Called to Arms", "Finish 5 Dungeon Finder groups.", "FinderGroups", 5, 15, { Rewards = { Essence = 40 } })
add("raid_achlys", "Combat", "Mist-Parter", "Defeat Achlys, the Death-Mist, in the Halls of Erebus.", "RaidKill:achlys", 1, 25, { Title = "Mist-Parter", Rewards = { Gold = 2500 } })
add("raid_erebus", "Combat", "Bane of the Unlit", "Defeat Erebus, the Unlit, at the bottom of the Halls of Erebus.", "RaidKill:erebus", 1, 50, { Title = "Bane of the Unlit", Rewards = { Gold = 8000, Essence = 400 } })
add("raid_clears_5", "Combat", "Lightkeeper of the Deep", "Clear the Halls of Erebus 5 times.", "RaidClears", 5, 40, { Title = "the Lightkeeper", Rewards = { Essence = 500 } })
add("raid_lightbringer", "Combat", "Lightbringer", "Buy the title from Melinoë for Umbral Shards.", "RaidVendorTitle", 1, 10, { Title = "Lightbringer", Hidden = true })
add("raid_flawless", "Combat", "Unbroken Dark", "Defeat Erebus without a single wipe in that run.", "RaidFlawless", 1, 40, { Title = "the Unbroken", Rewards = { Essence = 300 }, Hidden = true })

-- Exploration
add("waypoints_3", "Exploration", "Attuned", "Attune to 3 waypoints.", "Waypoints", 3, 10, { Rewards = { Gold = 80 } })
add("waypoints_9", "Exploration", "Pathfinder", "Attune to 10 waypoints.", "Waypoints", 10, 25, { Title = "Pathfinder", Rewards = { Essence = 40 } })
add("zones_3", "Exploration", "Wanderer", "Set foot in three lands.", "ZonesDiscovered", 3, 20, { Title = "the Wanderer", Rewards = { Gold = 500 } })
add("zones_5", "Exploration", "Far-Traveller", "Set foot in five lands.", "ZonesDiscovered", 5, 25, { Title = "the Far-Traveller", Rewards = { Gold = 2000 } })
add("zones_8", "Exploration", "World-Walker", "Set foot in all eight lands, from the Outskirts to Pandemonium.", "ZonesDiscovered", 8, 40, { Title = "the World-Walker", Rewards = { Gold = 8000, Essence = 200 } })
add("explore_outskirts", "Exploration", "Sand Cartographer", "Uncover 60% of the Sunscorched Outskirts map.", "Explored:Outskirts", 60, 15, { Rewards = { Gold = 200 } })
add("explore_yomi", "Exploration", "Mist Cartographer", "Uncover 60% of the Lantern Road map.", "Explored:Yomi", 60, 15, { Rewards = { Gold = 400 } })
add("explore_asphodel", "Exploration", "Pale Cartographer", "Uncover 60% of the Fields of Asphodel map.", "Explored:Asphodel", 60, 15, { Title = "the Cartographer", Rewards = { Gold = 600 } })
add("explore_labyrinth", "Exploration", "Maze-Reader", "Uncover 60% of the Sunken Labyrinth map.", "Explored:Labyrinth", 60, 15, { Rewards = { Gold = 1500 } })
add("explore_gehenna", "Exploration", "Ash Cartographer", "Uncover 60% of the Burning Marches map.", "Explored:Gehenna", 60, 15, { Rewards = { Gold = 2000 } })
add("explore_pandemonium", "Exploration", "Surveyor of Sin", "Uncover 60% of Pandemonium's map.", "Explored:Pandemonium", 60, 15, { Rewards = { Gold = 2500 } })

-- Progression
add("level_5", "Progression", "Awakened", "Reach level 5.", "Level", 5, 10, { Rewards = { Gold = 100 } })
add("level_10", "Progression", "Tempered", "Reach level 10.", "Level", 10, 15, { Rewards = { Essence = 30 } })
-- wave 5 (MaxLevel 80): the level milestones follow the zone ladder (15 leaves the Outskirts, 25 the Lantern Road...);
-- the ids of the wave 2 milestones are kept so earned achievements stay earned
add("level_16", "Progression", "Ascending", "Reach level 15.", "Level", 15, 20, { Rewards = { Essence = 50 } })
add("level_24", "Progression", "Demigod", "Reach level 25.", "Level", 25, 30, { Title = "the Demigod", Rewards = { Essence = 100 } })
add("level_35", "Progression", "Heroic", "Reach level 35.", "Level", 35, 30, { Rewards = { Essence = 150 } })
add("level_45", "Progression", "Exalted", "Reach level 45.", "Level", 45, 30, { Rewards = { Essence = 200 } })
add("level_55", "Progression", "Godtouched", "Reach level 55.", "Level", 55, 40, { Title = "the Godtouched", Rewards = { Essence = 250 } })
add("level_65", "Progression", "Titan-Blooded", "Reach level 65.", "Level", 65, 40, { Rewards = { Essence = 300 } })
add("level_75", "Progression", "Heaven-Stormer", "Reach level 75.", "Level", 75, 50, { Title = "the Heaven-Stormer", Rewards = { Essence = 400 } })
add("level_80", "Progression", "Ascended", "Reach level 80.", "Level", 80, 75, { Title = "the Ascended", Rewards = { Essence = 600, Gold = 10000 } })
add("abilities_10", "Progression", "Student of the Codex", "Learn 10 abilities.", "AbilitiesLearned", 10, 15, { Rewards = { Essence = 25 } })
add("abilities_25", "Progression", "Living Codex", "Learn 25 abilities.", "AbilitiesLearned", 25, 30, { Title = "Codex-Keeper", Rewards = { Essence = 75 } })
add("rank_5", "Progression", "Honed", "Raise an ability to rank 5.", "MaxRank", 5, 15, { Rewards = { Gold = 300 } })
add("rank_10", "Progression", "Perfected", "Raise an ability to rank 10.", "MaxRank", 10, 30, { Title = "the Perfected", Rewards = { Essence = 100 } })
add("story_outskirts", "Progression", "The Dawn-Ember", "Finish the Outskirts story: The Sunrise Pass.", "Quest:os_sunrise_pass", 1, 25, { Title = "Emberbearer" })
add("story_labyrinth", "Progression", "The Sunken Labyrinth", "Finish Chapter VI: The Sunken Labyrinth.", "Quest:lb_zodd", 1, 25)
add("story_gehenna", "Progression", "The Burning Marches", "Finish Chapter VII: The Burning Marches.", "Quest:gh_moloch", 1, 25)
add("story_pandemonium", "Progression", "The Last Dawn", "Finish Chapter VIII: The Throne of Sin.", "Quest:pd_lucifer", 1, 50, { Title = "Dawnbringer", Rewards = { Essence = 500 } })
add("bounties_10", "Progression", "Bounty Hunter", "Turn in 10 bounties.", "BountiesCompleted", 10, 15, { Title = "the Bounty Hunter", Rewards = { Gold = 400 } })

-- Social
add("party_up", "Social", "Fellowship", "Join a party.", "Partied", 1, 10, { Rewards = { Gold = 50 } })
add("party_kills", "Social", "Shoulder to Shoulder", "Slay 100 monsters while in a party.", "PartyKills", 100, 15, { Rewards = { Essence = 20 } })
add("party_dungeon", "Social", "Brothers in Arms", "Clear a dungeon with a party.", "PartyDungeons", 1, 20, { Title = "the Steadfast", Rewards = { Essence = 30 } })
add("trade_1", "Social", "Fair Trade", "Complete a trade with another player.", "Trades", 1, 10, { Rewards = { Gold = 50 } })
add("trade_10", "Social", "Merchant Prince", "Complete 10 trades.", "Trades", 10, 20, { Title = "Merchant Prince" })

-- Events
add("event_1", "Events", "Witness", "Take part in a world event.", "WorldEvents", 1, 10, { Rewards = { Essence = 15 } })
add("event_10", "Events", "Hero of the People", "Take part in 10 world events.", "WorldEvents", 10, 25, { Title = "Hero of the People", Rewards = { Essence = 60 } })
add("event_wins_5", "Events", "Stormbreaker", "See 5 world events through to victory.", "WorldEventWins", 5, 25, { Title = "Stormbreaker", Rewards = { Gold = 800 } })

-- Collection
add("mount_1", "Collection", "Saddled Up", "Own a mount.", "MountsOwned", 1, 10)
add("mount_3", "Collection", "Stablemaster", "Own 3 mounts.", "MountsOwned", 3, 25, { Title = "Stablemaster", Rewards = { Essence = 50 } })
add("mount_7", "Collection", "Caravan of Wonders", "Own 7 mounts.", "MountsOwned", 7, 35, { Title = "the Caravaneer", Rewards = { Essence = 120 } })
add("mount_12", "Collection", "Every Beast Under Heaven", "Own 12 mounts.", "MountsOwned", 12, 60, { Title = "Lord of the Stable", Rewards = { Essence = 300, Gold = 5000 } })
add("ride_100", "Collection", "Saddle Sore", "Summon a mount 100 times.", "MountRides", 100, 15, { Rewards = { Gold = 500 } })
add("pet_1", "Collection", "A Friend Along the Way", "Find a companion.", "PetsOwned", 1, 10, { Rewards = { Gold = 100 } })
add("pet_4", "Collection", "Little Menagerie", "Find 4 companions.", "PetsOwned", 4, 25, { Title = "the Beloved", Rewards = { Essence = 60 } })
add("pet_8", "Collection", "Keeper of Small Gods", "Find all 8 companions.", "PetsOwned", 8, 50, { Title = "Keeper of Small Gods", Rewards = { Essence = 200 } })
add("pet_level_10", "Collection", "Grown Together", "Raise a companion to level 10.", "PetMaxLevel", 10, 15, { Rewards = { Essence = 30 } })
add("pet_level_25", "Collection", "Exalted Companion", "Raise a companion to level 25.", "PetMaxLevel", 25, 40, { Title = "the Inseparable", Rewards = { Essence = 150 } })
add("gold_10k", "Collection", "Gilded", "Earn 10,000 gold.", "GoldEarned", 10000, 15, { Title = "the Gilded" })
add("gold_100k", "Collection", "Midas Touch", "Earn 100,000 gold.", "GoldEarned", 100000, 30, { Title = "Midas-Touched", Rewards = { Essence = 100 } })
add("streak_7", "Collection", "Devoted", "Log in 7 days in a row.", "LoginStreak", 7, 20, { Title = "the Devoted", Rewards = { Rune = { Id = "Echo", Count = 1 } } })
add("dailies_10", "Collection", "Dutiful", "Finish 10 daily tasks.", "DailiesDone", 10, 15, { Rewards = { Essence = 40 } })
-- gathering, fishing, professions (ProfessionService / GatheringService / FishingService tally these)
add("gather_50", "Collection", "Green Thumb", "Gather 50 herbs or ore veins.", "Gathered", 50, 10, { Rewards = { Gold = 150, Pet = "mini_golem" } })
add("gather_500", "Collection", "Prospector", "Gather 500 herbs or ore veins.", "Gathered", 500, 25, { Title = "the Prospector", Rewards = { Essence = 40 } })
add("fish_1", "Collection", "First Bite", "Catch a fish.", "FishCaught", 1, 5, { Rewards = { Gold = 30 } })
add("fish_100", "Collection", "Angler", "Catch 100 fish.", "FishCaught", 100, 20, { Title = "the Angler", Rewards = { Essence = 30 } })
add("fish_species_20", "Collection", "Ichthyologist", "Catch 20 different species of fish.", "FishSpecies", 20, 25, { Title = "Ichthyologist", Rewards = { Essence = 60 } })
add("trophy_fish", "Collection", "Trophy Hunter", "Land a Trophy fish.", "TrophyFish", 1, 25, { Title = "Trophy Hunter", Rewards = { Gold = 1000 } })
add("crafted_25", "Collection", "Kitchen and Cauldron", "Brew or cook 25 times.", "Crafted", 25, 15, { Rewards = { Essence = 25 } })
add("godforged", "Collection", "Godforged", "Unlock 25 other achievements.", "Achievements", 25, 50, { Title = "Godforged", Rewards = { Essence = 200, Gold = 2000 } })

-- A living, interactive world (wave 5b: SecretsService, RareSpawnService, InteractablesService)
add("secrets_1", "Exploration", "Treasure Hunter", "Find a hidden secret.", "SecretsFound", 1, 10, { Rewards = { Gold = 100 } })
add("secrets_25", "Exploration", "Seeker of Secrets", "Find 25 hidden secrets.", "SecretsFound", 25, 30, { Title = "the Seeker", Rewards = { Essence = 80, Pet = "shadow_cat" } })
add("secrets_60", "Exploration", "Nothing Stays Hidden", "Find 60 hidden secrets.", "SecretsFound", 60, 50, { Title = "the All-Seeing", Rewards = { Essence = 200 } })
add("puzzles_3", "Exploration", "Riddle-Breaker", "Solve 3 puzzle shrines.", "PuzzlesSolved", 3, 20, { Title = "Riddle-Breaker", Rewards = { Essence = 40 } })
add("lore_8", "Exploration", "Lorekeeper", "Read 8 lore tablets.", "LorePages", 8, 20, { Rewards = { Essence = 50 } })
add("lore_16", "Exploration", "Loremaster", "Read every lore tablet in the world.", "LorePages", 16, 40, { Title = "the Loremaster", Rewards = { Essence = 150 } })
add("cursed_1", "Exploration", "Tempting Fate", "Break the seal of a cursed chest and survive.", "CursedChests", 1, 15, { Rewards = { Gold = 300 } })
add("rares_1", "Combat", "Rare Find", "Slay a rare named foe.", "RareKills", 1, 10, { Rewards = { Gold = 150 } })
add("rares_15", "Combat", "Rare-Slayer", "Slay 15 rare named foes.", "RareKills", 15, 30, { Title = "the Rare-Slayer", Rewards = { Essence = 100 } })
add("spectral_25", "Combat", "Ghostbane", "Slay 25 spectral foes by night.", "SpectralKills", 25, 20, { Title = "Ghostbane", Rewards = { Essence = 60 } })
add("props_20", "Combat", "Demolitionist", "Kill 20 monsters with barrels, pillars and traps.", "PropKills", 20, 20, { Title = "the Demolitionist", Rewards = { Gold = 500 } })

-- The Faction War (FactionService / WarService, ONLINE.md "Factions" / "The Sundered Fields"). The hidden war_*_concord /
-- war_*_pact ones are the quartermaster's purchases (FactionService): the mount and cape unlock through them (Mounts /
-- Cosmetics Unlock = { Kind = "Achievement" }), the title is theirs.
add("war_pledge", "War", "Under a Banner", "Pledge to the Concord of Olympus or the Chthonic Pact.", "WarPledged", 1, 10, { Rewards = { Gold = 300 } })
add("war_kills_1", "War", "First Blood", "Defeat a hero of the other banner in the Sundered Fields.", "WarKills", 1, 10, { Rewards = { Gold = 200 } })
add("war_kills_50", "War", "Bane of the Banner", "Defeat 50 heroes of the other banner.", "WarKills", 50, 30, { Title = "the Banner-Bane", Rewards = { Essence = 120 } })
add("war_soldiers_100", "War", "Breaker of Ranks", "Cut down 100 enemy soldiers in the Sundered Fields.", "WarBotKills", 100, 20, { Rewards = { Essence = 60 } })
add("war_capture_1", "War", "Holy Ground", "Capture a shrine.", "WarCaptures", 1, 10, { Rewards = { Gold = 250 } })
add("war_capture_25", "War", "Keeper of the Five", "Capture 25 shrines.", "WarCaptures", 25, 30, { Title = "Shrine-Keeper", Rewards = { Essence = 150 } })
add("war_streak_5", "War", "Wanted", "Win 5 fights in a row in the Sundered Fields and earn a bounty.", "WarBestStreak", 5, 20, { Title = "the Wanted" })
add("war_bounty_1", "War", "Bounty Hunter", "Claim a bounty on an enemy's head.", "WarBounties", 1, 15, { Rewards = { Gold = 400 } })
add("war_titan", "War", "Titan-Felled", "Be on the side that fells the Titan.", "WarTitans", 1, 20, { Title = "Titan-Feller", Rewards = { Essence = 100 } })
add("war_rank_5", "War", "Captain of the War", "Reach PvP rank 5 in a season.", "WarRank", 5, 25, { Rewards = { Essence = 150 } })
add("war_rank_10", "War", "Warlord", "Reach PvP rank 10 in a season.", "WarRank", 10, 60, { Title = "the Warlord", Rewards = { Essence = 400, Gold = 10000 } })
add("war_week_won", "War", "Victor of the Week", "Fight for the banner that wins a week of war.", "WarWeeksWon", 1, 20, { Rewards = { Essence = 80 } })
add("war_mount_concord", "War", "Wings of the Concord", "Buy the Aureate Griffin from the Concord's quartermaster.", "WarBuy:mount_concord", 1, 10, { Hidden = true })
add("war_mount_pact", "War", "Steed of the Pact", "Buy the Styx Nightmare from the Pact's quartermaster.", "WarBuy:mount_pact", 1, 10, { Hidden = true })
add("war_cape_concord", "War", "Sun on Your Back", "Buy the Concord's banner-cloak.", "WarBuy:cape_concord", 1, 5, { Hidden = true })
add("war_cape_pact", "War", "Dark on Your Back", "Buy the Pact's banner-cloak.", "WarBuy:cape_pact", 1, 5, { Hidden = true })
add("war_title_concord", "War", "Exarch of the Concord", "Buy the title from the Concord's quartermaster.", "WarBuy:title_concord", 1, 10, { Title = "Exarch of the Concord", Hidden = true })
add("war_title_pact", "War", "Doom of the Pact", "Buy the title from the Pact's quartermaster.", "WarBuy:title_pact", 1, 10, { Title = "Doom of the Pact", Hidden = true })

local categoryOrder: { [string]: number } = {}
for index, category in Achievements.Categories do
	categoryOrder[category.Id] = index
end

local list = {}
local byStat: { [string]: { any } } = {}
for _, def in defs do
	table.freeze(def.Rewards)
	table.freeze(def)
	table.insert(list, def)
	byStat[def.Stat] = byStat[def.Stat] or {}
	table.insert(byStat[def.Stat], def)
end
table.sort(list, function(a, b)
	local ca, cb = categoryOrder[a.Category] or 99, categoryOrder[b.Category] or 99
	if ca ~= cb then
		return ca < cb
	end
	return a.Order < b.Order
end)

Achievements.Defs = table.freeze(defs)
Achievements.Count = #list

function Achievements.Get(id: any): any
	return if type(id) == "string" then defs[id] else nil
end

function Achievements.List(): { any }
	return table.clone(list)
end

function Achievements.ForStat(statKey: string): { any }
	return byStat[statKey] or {}
end

function Achievements.TitleOf(id: any): string?
	local def = Achievements.Get(id)
	return def and def.Title or nil
end

----------------------------------------------------------------------------------------------------
-- Daily tasks and the login streak
----------------------------------------------------------------------------------------------------

Achievements.DailiesPerDay = 3
Achievements.Dailies = table.freeze({
	table.freeze({ Id = "d_bounties", Text = "Turn in 2 bounties at the bounty board", Stat = "BountiesCompleted", Need = 2, Rewards = table.freeze({ Gold = 150, Essence = 10 }) }),
	table.freeze({ Id = "d_slay", Text = "Slay 40 monsters", Stat = "Kills", Need = 40, Rewards = table.freeze({ Gold = 120, Essence = 6 }) }),
	table.freeze({ Id = "d_elites", Text = "Defeat 3 elite monsters", Stat = "EliteKills", Need = 3, Rewards = table.freeze({ Gold = 100, Essence = 10 }) }),
	table.freeze({ Id = "d_quest", Text = "Complete a quest", Stat = "QuestsCompleted", Need = 1, Rewards = table.freeze({ Gold = 100, Essence = 8 }) }),
	table.freeze({ Id = "d_dungeon", Text = "Clear a dungeon", Stat = "DungeonsCleared", Need = 1, Rewards = table.freeze({ Gold = 200, Essence = 15 }) }),
	table.freeze({ Id = "d_event", Text = "Take part in a world event", Stat = "WorldEvents", Need = 1, Rewards = table.freeze({ Gold = 150, Essence = 12 }) }),
	table.freeze({ Id = "d_gold", Text = "Earn 600 gold", Stat = "GoldEarned", Need = 600, Rewards = table.freeze({ Essence = 12 }) }),
	table.freeze({ Id = "d_boss", Text = "Defeat a zone boss", Stat = "BossKills", Need = 1, Rewards = table.freeze({ Gold = 250, Essence = 20 }) }),
})
local dailyById: { [string]: any } = {}
for _, task in Achievements.Dailies do
	dailyById[task.Id] = task
end

function Achievements.DailyGet(id: any): any
	return if type(id) == "string" then dailyById[id] else nil
end

function Achievements.Day(unixTime: number?): number
	return math.floor((unixTime or os.time()) / 86400)
end

-- Deterministic per hero and day: the bounty-board task, then 2 others.
function Achievements.DailyPick(day: number, userId: number): { string }
	local rng = Random.new((day * 7919 + (userId % 1000003) * 31) % 2147483647)
	local pool = {}
	for _, task in Achievements.Dailies do
		if task.Id ~= "d_bounties" then
			table.insert(pool, task.Id)
		end
	end
	local picked = { "d_bounties" }
	while #picked < Achievements.DailiesPerDay and #pool > 0 do
		table.insert(picked, table.remove(pool, rng:NextInteger(1, #pool)))
	end
	return picked
end

Achievements.LoginRewards = table.freeze({
	table.freeze({ Gold = 100 }),
	table.freeze({ Gold = 150, Essence = 10 }),
	table.freeze({ Gold = 200, Rune = "Fury" }),
	table.freeze({ Gold = 300, Essence = 20 }),
	table.freeze({ Essence = 30, Rune = "Swiftness" }),
	table.freeze({ Gold = 600, Rune = "Ember" }),
	table.freeze({ Gold = 1000, Essence = 60, Rune = "Echo" }),
})

function Achievements.LoginReward(streak: number): (any, number)
	local index = math.clamp(math.floor(streak), 1, #Achievements.LoginRewards)
	return Achievements.LoginRewards[index], index
end

return table.freeze(Achievements)
