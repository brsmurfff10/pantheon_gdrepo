-- Pantheon Online public world events (roblox/ONLINE.md "Wave 3: the Living World", stream D): the data
-- Services/Online/WorldEventService runs and Controllers/Online/WorldEventUi shows. Pure data + small helpers.
--
-- Positions are zone-LOCAL (as in Shared/Online/Zones/<Id>: x east, z south, the floor implied); the service turns
-- them into world space through WorldService.GetZone(id).World. Mob ids are Shared/Trials/Mobs ids, elite affixes are
-- Mobs.Affixes names (Shielded, Hasted, Vampiric, Molten).
--
-- Event kinds (Def.Kind) and their fields, beyond the common ones
-- (Id, Name, Zone, Kind, Blurb, Objective, Level = {min, max}, Center, Radius, Duration, Announce?, RewardScale?):
--   "Assault"     defend Target (TargetName) from Waves of marching raiders for WaveTime seconds, then kill the
--                 Captain. Raiders near the target (DrainRadius) wear its integrity down (DrainPerMob per second,
--                 x EliteDrain for elites); at 0 the event fails. Waves = { Every, Count = {min, max}, PerPlayer,
--                 Max, Mobs = {{id, weight}}, EliteChance }, Spawns = { local points }, Captain = { MobId, Name,
--                 Title, Elite, Level, HealthMult, At (seconds into the event) }, CaptainTime (to kill it).
--   "Escort"      a cart drives Path (local points) at Speed while a hero is within EscortRange and no raider is
--                 within HaltRadius; Ambushes = { { At = fraction of the path, Count } } spawn raiders that chase it;
--                 raiders within DrainRadius damage it (DrainPerMob % / s). Reward x cart health (min MinRewardScale).
--   "FallenStar"  a meteor lands at a random camp (Sites = camp ids, else every camp); Waves elementals pour out
--                 (StarWaves, WaveCount, WaveEvery); with them all dead the star can be cracked open (F), Cracks
--                 presses (+CracksPerPlayer per extra hero), one per hero per CrackCooldown seconds.
--   "Lanterns"    Lanterns = { local points }: F lights an unlit lantern (and draws SpiritsPerLight spirits to it);
--                 a spirit within SnuffRadius for SnuffTime seconds puts it out; every SpiritEvery seconds more come.
--                 Success: every lantern lit at once.
--   "Rifts"       Rifts = { local points } spawn RiftMobs (PerSpawn every SpawnEvery, at most MaxPerRift alive each)
--                 while open; F seals one (SealPresses, +SealPerPlayers) once no rift spawn is within SealBlockRadius.
--                 The tide rises TideRate per open rift per second; full tide = fail. Success: every rift sealed.
--   "Hunt"        one named elite (Named = { MobId, Name, Title, Elite, Level, HealthMult }) walks Route (local
--                 points or camp ids) and fights whoever finds it; Adds = { Every, Count, Mobs } escort it. Kill it
--                 before Duration ends. Roaming = true marks the rare golden-named elites (their own timer).
--   "MythBoss"    a Myth ARPG boss (BossRoster world / raid bosses): generated below from BossRoster.
--   "WorldBoss"   not defined here: the service makes one per zone boss (WorldService's zone.Boss) with BossWarnings,
--                 shared credit and BossRewardScale.
-- Chains (wave 5b, any kind): NextOnSuccess / NextOnFail = a def id WorldEventService starts ChainDelay seconds (default
-- 25) after this one ends, if heroes are still in the zone; ChainSuccessText / ChainFailText are toasted to the zone
-- when it ends. Chain-only follow-ups (ChainOnly = true) are in Defs but not in ByZone, so the scheduler never rolls
-- them on their own. NightOnly = true: raised only at night by Services/Online/RareSpawnService
-- (Shared/Online/Secrets.NightEvents), never by the scheduler.

local WorldEvents = {}

-- Timing (seconds) -------------------------------------------------------------------------------------------
WorldEvents.Schedule = table.freeze({
	Min = 600, -- between two scheduled events of one zone
	Max = 900,
	FirstMin = 150, -- the first event once heroes arrive in a quiet zone
	FirstMax = 300,
	Stagger = 75, -- x the zone's index in Zones/Index (so zones never fire together)
	Announce = 20, -- default warning before an event begins
	Linger = 10, -- the result stays on the tracker this long
})
WorldEvents.Roaming = table.freeze({ Min = 420, Max = 720, Chance = 0.45, FirstMin = 240, FirstMax = 420 })
WorldEvents.BossWarnings = table.freeze({ 120, 30 }) -- "stirs in 2 minutes", "in 30 seconds"
WorldEvents.BossRewardScale = 1.6

-- Contribution -----------------------------------------------------------------------------------------------
WorldEvents.Points = table.freeze({
	DamagePerHealth = 10, -- points for dealing one event mob's whole health
	BossDamage = 220, -- points for dealing a boss's (or named elite's) whole health
	Kill = 3,
	EliteKill = 10,
	Objective = 12, -- lighting a lantern, sealing a rift press, cracking the star
	PresencePerSecond = 0.35, -- in the event area while it's active
	PartyShare = 0.5, -- a party member near the event gets at least this share of the party's best score
	PartyRange = 70, -- studs past the event area a party member may stand and still count
})
-- Ordered best first: the first tier whose Min a score reaches.
WorldEvents.Tiers = table.freeze({
	table.freeze({ Id = "Gold", Min = 90, Color = Color3.fromRGB(240, 196, 92) }),
	table.freeze({ Id = "Silver", Min = 40, Color = Color3.fromRGB(206, 214, 226) }),
	table.freeze({ Id = "Bronze", Min = 8, Color = Color3.fromRGB(214, 140, 72) }),
})

-- Rewards per tier: gold = GoldBase x Power(event level) x Gold x scale; XP = XpToNext(hero level) x Xp x scale (x the
-- level-difference scale); Items = guaranteed rolls (MinRarity on the first) + ItemChance for one more; Echo / Rune
-- chances. A failed event pays FailScale of the gold and XP and no items, Echoes or runes.
WorldEvents.GoldBase = 30
WorldEvents.FailScale = 0.35
WorldEvents.Rewards = table.freeze({
	Gold = table.freeze({ Gold = 3, Xp = 0.14, Items = 2, MinRarity = "Rare", ItemChance = 0.5, Echo = 0.2, Rune = 0.6 }),
	Silver = table.freeze({ Gold = 1.8, Xp = 0.09, Items = 1, MinRarity = "Magic", ItemChance = 0.35, Echo = 0.08, Rune = 0.35 }),
	Bronze = table.freeze({ Gold = 1, Xp = 0.05, Items = 0, ItemChance = 0.5, Echo = 0, Rune = 0.15 }),
})

-- Definitions ------------------------------------------------------------------------------------------------
local function v(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end

local Defs: { [string]: any } = {}

---------------------------------------- Sunscorched Outskirts (1-15; wave 5 ladder: the west 1-10, the Gilded Reach 10-15)
Defs.SandstormSiege = {
	Name = "Sandstorm Siege",
	Zone = "Outskirts",
	Kind = "Assault",
	Blurb = "Jackals and wraiths ride the storm against Helios' Rest!",
	Objective = "Hold the east gate of Helios' Rest",
	Level = { 4, 7 },
	Center = v(-195, 250),
	Radius = 75,
	Duration = 330,
	Target = v(-208, 250),
	TargetName = "the East Gate",
	DrainRadius = 22,
	DrainPerMob = 0.012,
	EliteDrain = 3,
	Spawns = { v(-40, 225), v(-75, 340), v(-95, 150) },
	WaveTime = 180,
	Waves = { Every = 22, Count = { 3, 4 }, PerPlayer = 1, Max = 9, Mobs = { { "anubite_jackal", 3 }, { "sand_wraith", 2 } }, EliteChance = 0.08 },
	Captain = { MobId = "anubite_jackal", Name = "Sekhet-Ra", Title = "Jackal Warlord", Elite = "Shielded", Level = 9, HealthMult = 3, At = 180 },
	CaptainTime = 120,
	RewardScale = 1.1,
}

Defs.GoldenCaravan = {
	Name = "The Golden Caravan",
	Zone = "Outskirts",
	Kind = "Escort",
	Blurb = "A merchant caravan sets out for the Necropolis road. Guard it!",
	Objective = "Escort the caravan to the Necropolis road",
	Level = { 4, 7 },
	Center = v(-110, 140),
	Radius = 60, -- the area follows the cart
	Duration = 300,
	Path = { v(-225, 258), v(-190, 278), v(-160, 300), v(-128, 296), v(-110, 250), v(-95, 190), v(-80, 130), v(-62, 80), v(-50, 40), v(-15, -15), v(40, -70) },
	Speed = 6,
	EscortRange = 32,
	HaltRadius = 16,
	DrainRadius = 14,
	DrainPerMob = 0.018,
	Ambushes = { { At = 0.18, Count = 3 }, { At = 0.45, Count = 4 }, { At = 0.72, Count = 5 }, { At = 0.9, Count = 3 } },
	AmbushPerPlayer = 1,
	Mobs = { { "anubite_jackal", 3 }, { "serpopard", 2 }, { "sand_wraith", 2 } },
	EliteChance = 0.1,
	MinRewardScale = 0.3,
	RewardScale = 1.2,
	-- chain (wave 5b): the jackals take revenge for a safe caravan; thieves run off with a lost one
	NextOnSuccess = "JackalReprisal",
	NextOnFail = "CaravanThieves",
	ChainDelay = 30,
	ChainSuccessText = "The jackal raiders want their gold back. They are massing on the Sphinx Crossing!",
	ChainFailText = "Thieves drag the caravan's gold off toward the Hound Flats. Hunt them down!",
}

Defs.FallenStar = {
	Name = "Fallen Star",
	Zone = "Outskirts",
	Kind = "FallenStar",
	Blurb = "A star falls burning out of the sky!",
	Objective = "Slay the starborn",
	Level = { 4, 10 },
	Radius = 55,
	Duration = 260,
	Announce = 15,
	Sites = { "DuneFringe", "JackalRavine", "PriestsCauseway", "HoundFlats", "BrokenColossi" },
	StarWaves = { Count = { 3, 4 }, PerPlayer = 1, Max = 8, Mobs = { { "golem", 1 }, { "sand_wraith", 3 } }, EliteChance = 0.12 },
	WaveCount = 3,
	WaveEvery = 30,
	Cracks = 10,
	CracksPerPlayer = 3,
	CrackCooldown = 0.9,
	RewardScale = 1.2,
}

-- The Gilded Reach (wave 5, levels 10-15): a second caravan run, from the Last Well to the Sunrise Pass, and a
-- falling sun over the Reach's own camps
Defs.SunriseCaravan = {
	Name = "The Sunrise Caravan",
	Zone = "Outskirts",
	Kind = "Escort",
	Blurb = "The Last Well's caravan sets out for the Lantern Road. Guard it to the Sunrise Pass!",
	Objective = "Escort the caravan to the Sunrise Pass",
	Level = { 12, 15 },
	Center = v(840, 24),
	Radius = 60, -- the area follows the cart
	Duration = 330,
	Path = { v(800, 22), v(840, 24), v(920, 10), v(1000, 30), v(1080, 45), v(1180, 40), v(1260, 55), v(1340, 70), v(1410, 62) },
	Speed = 6,
	EscortRange = 32,
	HaltRadius = 16,
	DrainRadius = 14,
	DrainPerMob = 0.018,
	Ambushes = { { At = 0.15, Count = 3 }, { At = 0.4, Count = 4 }, { At = 0.65, Count = 5 }, { At = 0.88, Count = 4 } },
	AmbushPerPlayer = 1,
	Mobs = { { "serpopard", 2 }, { "anubite_jackal", 2 }, { "scarab_swarm", 2 }, { "mimic_pithos", 1 } },
	EliteChance = 0.12,
	MinRewardScale = 0.3,
	RewardScale = 1.25,
}

Defs.Sunfall = {
	Name = "Sunfall",
	Zone = "Outskirts",
	Kind = "FallenStar",
	Blurb = "A shard of the sun falls burning on the Gilded Reach!",
	Objective = "Slay the sunborn",
	Level = { 11, 15 },
	Radius = 55,
	Duration = 260,
	Announce = 15,
	Sites = { "ScarabDunes", "RobbersCache", "SerpentWadi", "ObeliskField", "GildedVaults" },
	StarWaves = { Count = { 3, 4 }, PerPlayer = 1, Max = 8, Mobs = { { "golem", 1 }, { "scarab_swarm", 3 } }, EliteChance = 0.12 },
	WaveCount = 3,
	WaveEvery = 30,
	Cracks = 10,
	CracksPerPlayer = 3,
	CrackCooldown = 0.9,
	RewardScale = 1.25,
}

---------------------------------------- The Lantern Road (15-25; wave 4 was 8-16)
Defs.LanternFestival = {
	Name = "Lantern Festival",
	Zone = "Yomi",
	Kind = "Lanterns",
	Blurb = "Light the festival lanterns before the restless spirits snuff them out.",
	Objective = "Light every lantern on the road",
	Level = { 18, 23 },
	Center = v(135, -10),
	Radius = 250,
	Duration = 360,
	Lanterns = { v(-80, -28), v(60, -44), v(130, -26), v(205, 6), v(275, 26), v(345, 16) },
	SpiritsPerLight = 2,
	SpiritsPerPlayer = 1,
	SpiritEvery = 28,
	SnuffRadius = 9,
	SnuffTime = 5,
	Mobs = { { "jiangshi", 3 }, { "kamaitachi", 2 } },
	EliteChance = 0.06,
	RewardScale = 1.2,
}

Defs.OniRaid = {
	Name = "Oni Raid",
	Zone = "Yomi",
	Kind = "Assault",
	Blurb = "An oni war-band descends the Oni Steps to burn the Moonbridge!",
	Objective = "Stop the war-band before it burns the Moonbridge",
	Level = { 21, 25 },
	Center = v(150, -40),
	Radius = 110,
	Duration = 300,
	Target = v(104, -78),
	TargetName = "the Moonbridge",
	DrainRadius = 24,
	DrainPerMob = 0.014,
	EliteDrain = 3,
	Spawns = { v(380, 60), v(400, 20), v(340, 40) },
	WaveTime = 90,
	Waves = { Every = 30, Count = { 3, 4 }, PerPlayer = 1, Max = 8, Mobs = { { "oni", 2 }, { "jiangshi", 2 }, { "tengu", 1 } }, EliteChance = 0.1 },
	Captain = { MobId = "oni", Name = "Ibaraki", Title = "the Bridge-Burner", Elite = "Molten", Level = 25, HealthMult = 3, At = 45 },
	CaptainTime = 200,
	RewardScale = 1.3,
	-- chain (wave 5b): with the war-band broken, its warlord comes down the Steps himself
	NextOnSuccess = "OniWarlord",
	ChainDelay = 30,
	ChainSuccessText = "A war-drum booms on the Oni Steps. The war-band's lord is coming!",
}

---------------------------------------- Fields of Asphodel (25-35; wave 4 was 16-24)
Defs.SoulTide = {
	Name = "Soul Tide",
	Zone = "Asphodel",
	Kind = "Rifts",
	Blurb = "The Styx overflows: soul rifts tear open along the black river!",
	Objective = "Seal the soul rifts before the tide fills",
	Level = { 28, 34 },
	Center = v(40, 40),
	Radius = 280,
	Duration = 330,
	Rifts = { v(-200, 132), v(-60, 72), v(60, -52), v(190, -40), v(300, 92) },
	RiftMobs = { { "shade", 3 }, { "lemure", 2 }, { "keres", 1 } },
	EliteChance = 0.06,
	PerSpawn = 2,
	SpawnEvery = 16,
	MaxPerRift = 5,
	SealPresses = 4,
	SealPerPlayers = 2, -- +1 press per this many extra heroes
	SealBlockRadius = 18,
	TideRate = 0.0013,
	RewardScale = 1.3,
	-- chain (wave 5b): sealed or not, the tide's herald climbs out of the Styx
	NextOnSuccess = "TideHerald",
	NextOnFail = "TideHerald",
	ChainDelay = 25,
	ChainSuccessText = "The last rift slams shut, and something vast claws its way out of the Styx...",
	ChainFailText = "The tide crests, and on it rides its herald!",
}

Defs.WeepingShade = {
	Name = "Hunt: the Weeping Shade",
	Zone = "Asphodel",
	Kind = "Hunt",
	Blurb = "Orphne, the Weeping Shade, wanders the meadows. Hunt her down!",
	Objective = "Find and destroy Orphne",
	Level = { 33, 34 },
	Center = v(0, 0),
	Radius = 70, -- follows her
	Duration = 360,
	Named = { MobId = "shade", Name = "Orphne", Title = "the Weeping Shade", Elite = "Vampiric", Level = 34, HealthMult = 3 },
	Route = { v(-120, -140), v(140, -50), v(300, -150), v(100, 210), v(-80, 250), v(-230, -40) },
	Adds = { Every = 30, Count = 2, Mobs = { { "lemure", 2 }, { "shade", 1 } } },
	RewardScale = 1.3,
}

---------------------------------------- The Waygate worlds of wave 5 (Zones stream): Labyrinth, Gehenna, Pandemonium
-- The Sunken Labyrinth (55-65): the sea pours back into the palace canal and tears rifts along its banks; Asterion's
-- get stalks the open heart of the maze
Defs.TideSurge = {
	Name = "Tide Surge",
	Zone = "Labyrinth",
	Kind = "Rifts",
	Blurb = "The sea surges up the palace canal: brine rifts tear open along its banks!",
	Objective = "Seal the brine rifts before the tide drowns Amnisos",
	Level = { 56, 62 },
	Center = v(30, 180),
	Radius = 300,
	Duration = 330,
	Rifts = { v(-200, 182), v(-100, 205), v(40, 215), v(160, 195), v(300, 160) },
	RiftMobs = { { "lernaean_leech", 3 }, { "hydra_spawn", 1 }, { "siren", 2 } },
	EliteChance = 0.08,
	PerSpawn = 2,
	SpawnEvery = 16,
	MaxPerRift = 5,
	SealPresses = 4,
	SealPerPlayers = 2,
	SealBlockRadius = 18,
	TideRate = 0.0013,
	RewardScale = 1.3,
}

Defs.HuntAsterion = {
	Name = "Hunt: Asterion's Get",
	Zone = "Labyrinth",
	Kind = "Hunt",
	Blurb = "Asterion, the last true son of the Minotaur, has broken out of the maze's heart. Hunt him down!",
	Objective = "Find and slay Asterion",
	Level = { 62, 64 },
	Center = v(0, 40),
	Radius = 70,
	Duration = 360,
	Named = { MobId = "minotaur_calf", Name = "Asterion", Title = "Star of the Maze", Elite = "Hasted", Level = 64, HealthMult = 3 },
	Route = { v(25, 92), v(0, 50), v(-60, 10), v(60, 10), v(0, -40) },
	Adds = { Every = 30, Count = 2, Mobs = { { "minotaur_calf", 2 }, { "empusa", 1 } } },
	RewardScale = 1.3,
}

-- The Burning Marches (65-75): burning brimstone falls on the marches' camps; Ugallu rides the storm over the south
Defs.BrimstoneRain = {
	Name = "Brimstone Rain",
	Zone = "Gehenna",
	Kind = "FallenStar",
	Blurb = "The sky over the Marches splits and rains burning brimstone!",
	Objective = "Slay the fire-born and crack the brimstone",
	Level = { 66, 72 },
	Radius = 55,
	Duration = 260,
	Announce = 15,
	Sites = { "CinderFlats", "ChainedTitans", "LocustDunes", "AbishaiRoost", "CharnelPits" },
	StarWaves = { Count = { 3, 4 }, PerPlayer = 1, Max = 8, Mobs = { { "ifrit", 1 }, { "imp", 3 } }, EliteChance = 0.12 },
	WaveCount = 3,
	WaveEvery = 30,
	Cracks = 10,
	CracksPerPlayer = 3,
	CrackCooldown = 0.9,
	RewardScale = 1.3,
}

Defs.HuntUgallu = {
	Name = "Hunt: Ugallu",
	Zone = "Gehenna",
	Kind = "Hunt",
	Blurb = "Ugallu, the Great Storm-Demon, stalks the southern marches. Hunt it down!",
	Objective = "Find and destroy Ugallu",
	Level = { 70, 72 },
	Center = v(280, 260),
	Radius = 70,
	Duration = 360,
	Named = { MobId = "gallu", Name = "Ugallu", Title = "the Great Storm-Demon", Elite = "Molten", Level = 72, HealthMult = 3 },
	Route = { "ChainedTitans", v(230, 252), "LocustDunes", v(316, 228) },
	Adds = { Every = 30, Count = 2, Mobs = { { "hellspawn", 2 }, { "imp", 1 } } },
	RewardScale = 1.3,
}

-- Pandemonium (75-80, the endgame): the penitents' lanterns along the Acheron; Wrath walks the north-west streets
Defs.PenitentLanterns = {
	Name = "Lanterns of Penance",
	Zone = "Pandemonium",
	Kind = "Lanterns",
	Blurb = "The penitents set lanterns along the Acheron so the lost can find the far shore. Keep them lit!",
	Objective = "Light every lantern along the Acheron",
	Level = { 75, 80 },
	Center = v(0, 180),
	Radius = 340,
	Duration = 360,
	Lanterns = { v(-300, 140), v(-160, 186), v(-40, 216), v(60, 220), v(200, 192), v(320, 166) },
	SpiritsPerLight = 2,
	SpiritsPerPlayer = 1,
	SpiritEvery = 26,
	SnuffRadius = 9,
	SnuffTime = 5,
	Mobs = { { "banshee", 3 }, { "mara", 2 } },
	EliteChance = 0.1,
	RewardScale = 1.4,
}

Defs.HuntIra = {
	Name = "Hunt: Wrath Incarnate",
	Zone = "Pandemonium",
	Kind = "Hunt",
	Blurb = "Ira, Wrath Incarnate, has left her plaza to burn the streets. Hunt her down!",
	Objective = "Find and slay Ira",
	Level = { 79, 80 },
	Center = v(-220, -290),
	Radius = 70,
	Duration = 360,
	Named = { MobId = "manticore", Name = "Ira", Title = "Wrath Incarnate", Elite = "Molten", Level = 80, HealthMult = 3.2 },
	Route = { "PlazaWrath", v(-230, -270), v(-140, -274), v(-70, -300) },
	Adds = { Every = 30, Count = 2, Mobs = { { "hellspawn_v2", 2 }, { "manticore", 1 } } },
	RewardScale = 1.4,
}

---------------------------------------- Chained follow-ups (wave 5b; ChainOnly: never scheduled on their own)
-- The Golden Caravan -> (success) Jackal Reprisal -> (success) Hunt: the Jackal King; (fail) Hunt: the Caravan Thieves
Defs.JackalReprisal = {
	Name = "Jackal Reprisal",
	Zone = "Outskirts",
	Kind = "Assault",
	ChainOnly = true,
	Blurb = "The jackal raiders want their gold back. They are coming for the Sphinx Crossing waystone!",
	Objective = "Hold the Sphinx Crossing waystone",
	Level = { 5, 8 },
	Center = v(-60, 30),
	Radius = 80,
	Duration = 280,
	Announce = 12,
	Target = v(-50, 40),
	TargetName = "the waystone",
	DrainRadius = 20,
	DrainPerMob = 0.014,
	EliteDrain = 3,
	Spawns = { v(-318, -40), v(-250, 0), v(-200, 90) },
	WaveTime = 120,
	Waves = { Every = 20, Count = { 3, 4 }, PerPlayer = 1, Max = 9, Mobs = { { "anubite_jackal", 4 }, { "serpopard", 1 } }, EliteChance = 0.1 },
	Captain = { MobId = "anubite_jackal", Name = "Khenti", Title = "Raid-Leader of the Ravine", Elite = "Hasted", Level = 8, HealthMult = 3, At = 120 },
	CaptainTime = 110,
	RewardScale = 1.15,
	NextOnSuccess = "HuntJackalKing",
	ChainDelay = 30,
	ChainSuccessText = "The raid breaks! Deep in the Jackal Ravine, their king howls for blood...",
}

Defs.HuntJackalKing = {
	Name = "Hunt: the Jackal King",
	Zone = "Outskirts",
	Kind = "Hunt",
	ChainOnly = true,
	Blurb = "Anput-Ka, King of the Ravine, leads the last of the raiders himself. End it!",
	Objective = "Slay Anput-Ka in the Jackal Ravine",
	Level = { 9, 10 },
	Center = v(-328, -60),
	Radius = 70,
	Duration = 330,
	Announce = 12,
	Named = { MobId = "anubite_jackal", Name = "Anput-Ka", Title = "King of the Ravine", Elite = "Shielded", Level = 10, HealthMult = 3.4 },
	Route = { "JackalRavine", v(-300, -110), v(-350, 0) },
	Adds = { Every = 25, Count = 2, Mobs = { { "anubite_jackal", 3 } } },
	RewardScale = 1.5,
}

Defs.CaravanThieves = {
	Name = "Hunt: the Caravan Thieves",
	Zone = "Outskirts",
	Kind = "Hunt",
	ChainOnly = true,
	Blurb = "Sandclaw and his thieves are dragging the caravan's gold across the Hound Flats. Get it back!",
	Objective = "Hunt down Sandclaw",
	Level = { 7, 8 },
	Center = v(150, -170),
	Radius = 70,
	Duration = 300,
	Announce = 10,
	Named = { MobId = "serpopard", Name = "Sandclaw", Title = "the Caravan-Thief", Elite = "Hasted", Level = 8, HealthMult = 2.6 },
	Route = { "PriestsCauseway", "HoundFlats", v(200, -220) },
	Adds = { Every = 30, Count = 2, Mobs = { { "anubite_jackal", 2 }, { "serpopard", 1 } } },
	RewardScale = 1.1,
}

-- The Oni Raid -> (success) Hunt: the Oni Warlord
Defs.OniWarlord = {
	Name = "Hunt: the Oni Warlord",
	Zone = "Yomi",
	Kind = "Hunt",
	ChainOnly = true,
	Blurb = "Ibaraki failed. Shutenmaru, lord of the war-band, comes down the Oni Steps to finish the job himself!",
	Objective = "Slay Shutenmaru",
	Level = { 25, 25 },
	Center = v(430, 85),
	Radius = 70,
	Duration = 330,
	Announce = 12,
	Named = { MobId = "oni", Name = "Shutenmaru", Title = "Lord of the War-Band", Elite = "Shielded", Level = 26, HealthMult = 3.6 },
	Route = { "OniSteps", v(380, 60), v(300, 20) },
	Adds = { Every = 25, Count = 2, Mobs = { { "oni", 1 }, { "tengu", 2 } } },
	RewardScale = 1.5,
}

-- The Soul Tide -> (either way) Hunt: the Herald of the Tide
Defs.TideHerald = {
	Name = "Hunt: the Herald of the Tide",
	Zone = "Asphodel",
	Kind = "Hunt",
	ChainOnly = true,
	Blurb = "A ker swollen on drowned souls rides the Styx's tide into the meadows. Bring it down!",
	Objective = "Destroy the Herald of the Tide",
	Level = { 33, 34 },
	Center = v(40, 40),
	Radius = 70,
	Duration = 330,
	Announce = 10,
	Named = { MobId = "keres", Name = "Ker Akhlys", Title = "Herald of the Tide", Elite = "Vampiric", Level = 35, HealthMult = 3.4 },
	Route = { v(-60, 72), v(60, -52), v(190, -40), v(-200, 132) },
	Adds = { Every = 25, Count = 3, Mobs = { { "shade", 2 }, { "lemure", 1 } } },
	RewardScale = 1.5,
}

---------------------------------------- Night-only events (wave 5b; RareSpawnService raises them at night)
Defs.NightOfTheRestless = {
	Name = "Night of the Restless",
	Zone = "Outskirts",
	Kind = "Rifts",
	NightOnly = true,
	Blurb = "At midnight the tombs of the Priests' Causeway crack open, and the dead climb out!",
	Objective = "Seal the open tombs before the dead overrun the road",
	Level = { 5, 8 },
	Center = v(105, 140),
	Radius = 130,
	Duration = 300,
	Announce = 15,
	Rifts = { v(40, 160), v(105, 120), v(170, 160) },
	RiftMobs = { { "mummified_priest", 2 }, { "sand_wraith", 3 } },
	EliteChance = 0.08,
	PerSpawn = 2,
	SpawnEvery = 15,
	MaxPerRift = 4,
	SealPresses = 3,
	SealPerPlayers = 2,
	SealBlockRadius = 16,
	TideRate = 0.0018,
	RewardScale = 1.35,
}

Defs.HyakkiYagyo = {
	Name = "Hyakki Yagyō: the Night Parade",
	Zone = "Yomi",
	Kind = "Hunt",
	NightOnly = true,
	Blurb = "The Night Parade of a Hundred Demons marches down the Lantern Road! Stop its master before dawn.",
	Objective = "Slay Nurarihyon, master of the parade",
	Level = { 22, 24 },
	Center = v(175, 190),
	Radius = 75,
	Duration = 300,
	Announce = 15,
	Named = { MobId = "oni", Name = "Nurarihyon", Title = "Master of the Night Parade", Elite = "Hasted", Level = 24, HealthMult = 3.4 },
	Route = { "RestlessGraves", v(80, -84), "KappaShallows", v(-80, -28) },
	Adds = { Every = 20, Count = 3, Mobs = { { "jiangshi", 2 }, { "kamaitachi", 2 }, { "tengu", 1 } } },
	RewardScale = 1.5,
}

---------------------------------------- Roaming golden-named elites (rare, any zone)
local function named(zone: string, id: string, mobId: string, name: string, title: string, elite: string, level: number, route: { any }): any
	Defs[id] = {
		Name = name,
		Zone = zone,
		Kind = "Hunt",
		Roaming = true,
		Blurb = `{name}, {title}, roams the land.`,
		Objective = `Hunt {name}`,
		Level = { level, level },
		Center = Vector3.zero,
		Radius = 60,
		Duration = 480,
		Announce = 0,
		Named = { MobId = mobId, Name = name, Title = title, Elite = elite, Level = level, HealthMult = 2.5 },
		Route = route,
		RewardScale = 0.8,
	}
	return Defs[id]
end
named("Outskirts", "Named_Khamsin", "serpopard", "Khamsin", "the Dune Stalker", "Hasted", 7, { "HoundFlats", "PriestsCauseway", "JackalRavine", "PriestsCauseway" })
named("Outskirts", "Named_Ironbrow", "golem", "Old Ironbrow", "Colossus-Born", "Shielded", 10, { "BrokenColossi", "HoundFlats", v(290, -60) })
named("Outskirts", "Named_Nebet", "mummified_priest", "Nebet", "the Unwrapped", "Molten", 6, { "PriestsCauseway", "DuneFringe", v(-50, 40) })
named("Yomi", "Named_Kotaro", "oni", "Kotaro", "the Red", "Molten", 25, { "OniSteps", v(366, -195), "RestlessGraves" })
named("Yomi", "Named_Tsumugi", "jorogumo", "Tsumugi", "of a Thousand Threads", "Vampiric", 21, { "SilkHollow", v(80, -84), "TenguCrags" })
named("Yomi", "Named_Hayate", "kamaitachi", "Hayate", "the Sickle Wind", "Hasted", 19, { "TenguCrags", "KappaShallows", v(80, -84) })
named("Asphodel", "Named_Alecto", "erinyes", "Alecto's Shadow", "the Unresting", "Hasted", 31, { "FuriesRise", v(-120, -140), "ShadeMeadow" })
named("Asphodel", "Named_Lykos", "cerberus_whelp", "Grey Lykos", "Runt of the Kennels", "Vampiric", 33, { "WhelpKennels", "HopliteBarrows", v(140, -50) })
named("Outskirts", "Named_Greedmaw", "mimic_pithos", "Greedmaw", "the Gilded Jar", "Vampiric", 14, { "GildedVaults", "ObeliskField", "RobbersCache", v(1180, 40) })
named("Outskirts", "Named_Khepresh", "scarab_swarm", "Khepresh", "Mother of the Swarm", "Hasted", 12, { "ScarabDunes", v(840, 24), "SerpentWadi" })
named("Asphodel", "Named_Arkhon", "skeletal_hoplite", "Polemarch Arkhon", "of the Barrows", "Shielded", 29, { "HopliteBarrows", "ShadeMeadow", v(140, -50) })
named("Labyrinth", "Named_Stheno", "gorgon", "Stheno", "the Mighty", "Molten", 61, { "PetrifiedGallery", v(270, -140), v(185, -228) })
named("Labyrinth", "Named_Lamia", "lamia", "Lamia", "Queen of the Drowned", "Vampiric", 64, { "DrownedSanctum", v(-290, -236), v(-310, -80) })
named("Gehenna", "Named_Zaebos", "abishai_white", "Zaebos", "Count of the White Host", "Shielded", 72, { "BrassCitadel", v(290, -30), v(330, 60) })
named("Gehenna", "Named_Gorgoth", "cacodemon", "Gorgoth", "the Glutton Eye", "Vampiric", 70, { "CharnelPits", v(-240, -250), "HellForge" })
named("Pandemonium", "Named_Ravana", "rakshasa", "Ravana's Shadow", "the Ten-Headed", "Molten", 79, { "PlazaPride", v(300, -190), "PlazaLust" })
named("Pandemonium", "Named_Mab", "banshee", "Keening Mab", "Voice of the Slothful", "Hasted", 77, { "PlazaSloth", v(-20, 252), "PlazaGluttony" })

---------------------------------------- Myth bosses (ONLINE.md wave 5, boss stream)
-- One "MythBoss" event per Shared/Online/BossRoster entry of Kind "WorldBoss" or "Raid" (zone bosses are the Zones
-- builder's zone.Boss): the boss rises at its Spot after an announce, with health x HealthMult x (1 + PerHero x (heroes
-- - 1)) on top of its level power (more heroes arriving while it lives raise it too), and has Duration seconds to be
-- killed. Rolled on their own per-zone timer (WorldEvents.BossEvent), never two at once in a zone.
-- Def fields: Boss = { MobId, Name, Title, Level, Raid }, Loot = { MinRarity (one guaranteed item, Silver and Gold),
-- BronzeRarity (Bronze), Essence (Gold; Silver x0.6, Bronze x0.3) }.
WorldEvents.BossEvent = table.freeze({
	Min = 1200, -- between two boss events of one zone (seconds)
	Max = 1800,
	FirstMin = 420, -- the first once heroes arrive in a quiet zone
	FirstMax = 720,
	World = table.freeze({ Announce = 60, Duration = 600, Radius = 70, HealthMult = 2.5, PerHero = 0.6, RewardScale = 2, MinRarity = "Rare", BronzeRarity = "Magic", Essence = 30 }),
	Raid = table.freeze({ Announce = 90, Duration = 900, Radius = 90, HealthMult = 5, PerHero = 0.8, RewardScale = 3, MinRarity = "Legendary", BronzeRarity = "Rare", Essence = 80 }),
})
local bossesByZone: { [string]: { string } } = {}
do
	local okRoster, BossRoster = pcall(require, script.Parent:FindFirstChild("BossRoster"))
	for _, bossId in (if okRoster and type(BossRoster) == "table" then BossRoster.Ids else {}) do
		local e = BossRoster.Bosses[bossId]
		if e.Kind ~= "WorldBoss" and e.Kind ~= "Raid" then
			continue
		end
		local raid = e.Kind == "Raid"
		local cfg = if raid then WorldEvents.BossEvent.Raid else WorldEvents.BossEvent.World
		local full = if e.Title ~= "" then `{e.Name}, {e.Title}` else e.Name
		local id = "MythBoss_" .. string.sub(bossId, 6)
		Defs[id] = {
			Name = if raid then `Raid: {e.Name}` else e.Name,
			Zone = e.Zone,
			Kind = "MythBoss",
			Blurb = if raid then `{full}, rises. Gather a war party!` else `{full}, rises. Every hero is needed!`,
			Objective = `Defeat {e.Name}`,
			Level = { e.Level, e.Level },
			Center = e.Spot or Vector3.zero,
			Radius = cfg.Radius,
			Duration = cfg.Duration,
			Announce = cfg.Announce,
			RewardScale = cfg.RewardScale,
			HealthMult = cfg.HealthMult,
			PerHero = cfg.PerHero,
			Boss = { MobId = bossId, Name = e.Name, Title = e.Title, Level = e.Level, Raid = raid },
			Loot = { MinRarity = cfg.MinRarity, BronzeRarity = cfg.BronzeRarity, Essence = cfg.Essence },
		}
		bossesByZone[e.Zone] = bossesByZone[e.Zone] or {}
		table.insert(bossesByZone[e.Zone], id)
	end
end
-- The Myth boss events per zone (WorldEventService's boss timer); also every "MythBoss" def id.
WorldEvents.BossesByZone = bossesByZone

for id, def in Defs do
	def.Id = id
	def.Announce = def.Announce or WorldEvents.Schedule.Announce
	def.RewardScale = def.RewardScale or 1
end

WorldEvents.Defs = Defs

-- The scheduled (public) events per zone; roaming elites are rolled on their own timer.
WorldEvents.ByZone = table.freeze({
	Outskirts = table.freeze({ "SandstormSiege", "GoldenCaravan", "FallenStar", "SunriseCaravan", "Sunfall" }),
	Yomi = table.freeze({ "LanternFestival", "OniRaid" }),
	Asphodel = table.freeze({ "SoulTide", "WeepingShade" }),
	Labyrinth = table.freeze({ "TideSurge", "HuntAsterion" }),
	Gehenna = table.freeze({ "BrimstoneRain", "HuntUgallu" }),
	Pandemonium = table.freeze({ "PenitentLanterns", "HuntIra" }),
})
WorldEvents.RoamingByZone = table.freeze({
	Outskirts = table.freeze({ "Named_Khamsin", "Named_Ironbrow", "Named_Nebet", "Named_Greedmaw", "Named_Khepresh" }),
	Yomi = table.freeze({ "Named_Kotaro", "Named_Tsumugi", "Named_Hayate" }),
	Asphodel = table.freeze({ "Named_Alecto", "Named_Lykos", "Named_Arkhon" }),
	Labyrinth = table.freeze({ "Named_Stheno", "Named_Lamia" }),
	Gehenna = table.freeze({ "Named_Zaebos", "Named_Gorgoth" }),
	Pandemonium = table.freeze({ "Named_Ravana", "Named_Mab" }),
})

-- Helpers ----------------------------------------------------------------------------------------------------
function WorldEvents.Get(id: any): any?
	return if type(id) == "string" then Defs[id] else nil
end

-- The tier record a score reaches (nil below Bronze).
function WorldEvents.TierFor(score: number): any?
	for _, tier in WorldEvents.Tiers do
		if score >= tier.Min then
			return tier
		end
	end
	return nil
end

-- The next tier up from `score` (nil at Gold).
function WorldEvents.NextTier(score: number): any?
	local nextTier = nil
	for _, tier in WorldEvents.Tiers do
		if score < tier.Min then
			nextTier = tier
		end
	end
	return nextTier
end

function WorldEvents.TierColor(tierId: any): Color3
	for _, tier in WorldEvents.Tiers do
		if tier.Id == tierId then
			return tier.Color
		end
	end
	return Color3.fromRGB(150, 146, 170)
end

return WorldEvents
