-- Pantheon Online main story (roblox/ONLINE.md "Main Story: The Shattered Pantheon"): the MAIN quest track, one act
-- per zone, its cutscenes, story bosses, story NPCs and Codex pages. Pure data plus small pure helpers, shared:
-- Quests.lua merges Story.Quests into Quests.Defs (Kind = "Main"), Npcs.lua merges Story.Npcs, the server's
-- StoryService runs the track (auto-accept, escorts, defends, story bosses, scenes, chapters) and the client's
-- Cutscene / StoryUi play and show it.
--
--   Story.Acts[n] = { N, Numeral, Title, Zone, Town (zone-local), Levels = { min, max }, Blurb, Scene (intro id),
--                     Codex (id unlocked when the act ends), Quests = { questId } (filled from the defs) }
--   Story.Quests[id] = a Quests def (see Quests.lua) with Kind = "Main", Act, Order, Recap (past tense, for the
--                      STORY tab), optional Scene (played once when accepted), SetFlag (an Npcs flag set when it
--                      completes), Steps[i].SetFlag (set when that step is done), Steps[i].Scene (when it starts),
--                      Rewards.Lore = codexId (a Codex page)
--   New objective types (QuestService):
--     Choice     Npc, Lines, Options = { { Id, Text, Lines } }, Key: talk, then pick one; Hero.Story.Choices[Key] = Id
--     Escort     Npc (a Story.Npcs def with Spawn = false), Path = { zone-local points }, Ambush = { [leg] = { mobIds } },
--                Count = legs (#Path - 1): the escort walks while its hero is near; mobs ambush on the listed legs
--     Defend     Position, Radius, Count = seconds to hold, Waves = { mobIds }, Every (s), PerWave: stand in the ring
--     StoryBoss  Boss (Story.Bosses key): a personal story boss, raised when its hero comes near
--     Enter      Region (Shared/Online/Regions id): be inside that region of the zone
--     Patron     have a patron god for the current class (ONLINE.md "Patrons")
--   Story.Scenes[id] = { Beats = { Beat }, Zone? } (client Cutscene; with Zone it waits until the hero is there):
--     "Fade" To (0..1 black), Time          "Wait" Time          "Sound" Id          "Flash" (white pop)
--     "Cam" Focus = "Hero" | { Npc = id } | { Zone, At = Vector3 (zone-local), Y? } | "Boss", Yaw / Pitch (deg),
--           Dist, Yaw2? / Pitch2? / Dist2? (eased toward over Time), Height? (focus lift), Fov?; never blocks
--     "Line" Who (speaker id: Story.Speakers key), Text, Time      "Emote" Npc, Kind ("Wave" | "Open" | "Lift" | "WaveL")
--     "Title" Kicker, Title, Sub?, Time     "Dark" To (0..1 violet-black veil), Time (never blocks)
--   Story.Bosses[key] = { MobId, Name, Epithet, Zone, Position, Level, HealthMult, DamageMult, Color,
--                         Hold? (a scene id: while that scene plays the boss and its adds are held and the hero can't
--                         be hurt), Adds? = { Mob, Count, HealthMult?, DamageMult? } (risen with it),
--                         Ember? = { At (boss health fraction), HeroAt (hero health fraction), After (s of fighting),
--                         Scene, Duration, Damage, MoveSpeed, Cooldown, Burst } (the first hour's set piece: when any
--                         trigger is met the Scene plays, then the hero borrows the class god's Champion Form,
--                         PatronService.Borrow, and a burst hits everything near for Burst x its max health) }
--   Main quest fields for the first hour: Since = questId (an old hero who already has that one skips this quest),
--   Steps[i].SceneDelay (s before the step's Scene), StoryBoss objective RaiseAfter (s after its step began)
--   Scene lines: Who = "@God" speaks as the scene's God (the class's god, sent with the scene); Texts = { [god] = text }
--   Story.Acts[i].EndScene: the scene played when the act's last quest is done (wave 9: VIII "finale", IX "epilogue")
--   Story.Codex[id] = { Title, Text, Act }
--
--   Story.Act(n), Story.ActOf(questId), Story.Ordered() -> { def } in story order, Story.Next(doneSet) -> def?,
--   Story.Speaker(id) -> { Name, Portrait }

local Story = {}

local function v(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end
local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local GOLD = rgb(255, 206, 84)
local UNLIT = rgb(150, 110, 255)

----------------------------------------------------------------------------------------------------
-- Acts
----------------------------------------------------------------------------------------------------

Story.Acts = {
	{ N = 1, Numeral = "I", Title = "The Ember Wakes", Zone = "Outskirts", Town = v(-300, 250), Levels = { 1, 15 }, Scene = "opening", Codex = "codex_hoard",
		Blurb = "The gods are shattered. In Helios' Rest an ember stands up and learns to walk." },
	{ N = 2, Numeral = "II", Title = "The Lanterns Go Out", Zone = "Yomi", Town = v(-370, 40), Levels = { 15, 25 }, Scene = "act2", Codex = "codex_weaver",
		Blurb = "On the road of the dead, something is snuffing the lanterns, and a fox god is caught in the dark." },
	{ N = 3, Numeral = "III", Title = "The Pale King's Door", Zone = "Asphodel", Town = v(-300, 230), Levels = { 25, 35 }, Scene = "act3", Codex = "codex_unlit_king",
		Blurb = "The dead forget too fast in Asphodel. The king of the underworld has stopped remembering himself." },
	{ N = 4, Numeral = "IV", Title = "The Shattered Throne", Zone = "Olympus", Town = v(-300, 262), Levels = { 35, 45 }, Scene = "act4", Codex = "codex_black_sun",
		Blurb = "Through the Waygate to the broken seat of the gods, where the Shattering began." },
	{ N = 5, Numeral = "V", Title = "The Long Night", Zone = "Frostveil", Town = v(-285, 250), Levels = { 45, 55 }, Scene = "act5", Codex = "codex_long_night",
		Blurb = "A fjord that has not seen the sun in a year. Something there is hungry enough to eat the dawn." },
	{ N = 6, Numeral = "VI", Title = "The Thread and the Maze", Zone = "Labyrinth", Town = v(-295, 255), Levels = { 55, 65 }, Scene = "act6", Codex = "codex_thread",
		Blurb = "Drowned Knossos. A thread through the maze, and a door at its heart that should never have opened." },
	{ N = 7, Numeral = "VII", Title = "The Ledger of Ash", Zone = "Gehenna", Town = v(-295, 255), Levels = { 65, 75 }, Scene = "act7", Codex = "codex_ledger",
		Blurb = "Hell keeps accounts. Somewhere in the Burning Marches is the bill for the Shattering." },
	{ N = 8, Numeral = "VIII", Title = "The Unlit", Zone = "Pandemonium", Town = v(-295, 255), Levels = { 75, 80 }, Scene = "act8", Codex = "codex_unlit", EndScene = "finale",
		Blurb = "The capital of every fall, the last shard of the Pantheon, and the name behind it all." },
	-- wave 9 (stream A): the epilogue, after the Halls of Erebus are cleared
	{ N = 9, Numeral = "IX", Title = "The Rekindling", Zone = "Outskirts", Town = v(-300, 250), Levels = { 80, 80 }, Scene = "act9", Codex = "codex_rekindling", EndScene = "epilogue",
		Blurb = "Erebus is broken in his Halls. Now the embers he stole must be carried home, and the last of his shadow put out." },
}

----------------------------------------------------------------------------------------------------
-- Codex pages (rewards: one per act and a few on the way)
----------------------------------------------------------------------------------------------------

Story.Codex = {
	codex_shattering = { Act = 1, Title = "The Shattering",
		Text = "Once, the gods of the sand, the lantern road and the marble heights sat at one hearth on Olympus: the Pantheon. A season ago something rose through the cracks beneath the world and broke them. Their light fell everywhere, as embers." },
	codex_ember_born = { Act = 1, Title = "The Ember-Born",
		Text = "Some embers of the Pantheon did not go out. They took a shape and stood up. Ithra calls them Godforged. They do not remember being born, only the fire." },
	codex_echo = { Act = 1, Title = "The Echo in the Ember",
		Text = "Every ember-born carries a shard of the Pantheon. In need, the god inside can answer and lend its shape for a few heartbeats. A hero who walks far enough (the Oracle says to the twenty-fifth step of the road) may swear to one of them as a patron, and wear that god's form whenever the hour is darkest." },
	codex_hoard = { Act = 1, Title = "The Hollow Hoard",
		Text = "Plutus fell into his own vault and the dark found him there. It taught him to hoard light the way he once hoarded gold. Freed, he remembered one thing: a voice under the world, asking for every coin of the sun." },
	codex_weaver = { Act = 2, Title = "The Weaver Below",
		Text = "Atlach-Nacha spins a web between the worlds. Since the Shattering, the dark has paid her in lantern-light to hold the gods she caught. Tamamo bit through the silk the moment you cut her free." },
	codex_patrons = { Act = 2, Title = "Patron Gods",
		Text = "A god's ember can answer an ember-born who calls its name. The pledge is a promise both ways: their gift becomes yours, and you carry them back toward the light." },
	codex_unlit_king = { Act = 3, Title = "The Unlit King",
		Text = "Pluto ruled the dead and was never afraid of the dark. That is why it could get in. It stood in his shadow so long that his shadow began to give the orders." },
	codex_black_sun = { Act = 4, Title = "The Black Sun",
		Text = "Icarus saw it first: a second sun under Olympus, black, rising. He flew at it to warn the gods. He was too late, and it kept him. In the scar of the throne room someone carved one word: EREBUS." },
	codex_long_night = { Act = 5, Title = "The Long Night",
		Text = "The Wendigo is hunger that learned to walk. The dark fed it the north's sunrises, one a day, until Frostveil forgot what morning was. Skadi tracked it alone for a year." },
	codex_thread = { Act = 6, Title = "Ariadne's Thread",
		Text = "Ariadne's thread can find the way out of any maze. The dark wanted the opposite: a way IN. It used her thread to stitch a door at the heart of the Labyrinth, straight down into Hell." },
	codex_ledger = { Act = 7, Title = "The Ledger of the Shattering",
		Text = "Hell sold the dark a road up through its fires, and Titivillus wrote it down: the price, the date, the buyer. Under 'buyer' there is no name, only a page that has been burned black. One line survives: 'payment in gods'." },
	codex_unlit = { Act = 8, Title = "Erebus, the Unlit",
		Text = "Before light, before Night, there was Erebus: the dark under everything. He does not want to rule the world. He wants it to stop shining. He broke the Pantheon to open the way, and he waits in his Halls for the last ember to come down to him." },
	codex_after = { Act = 9, Title = "What the Dark Left",
		Text = "Erebus broke in his own Halls, and the light he had swallowed ran back up into the world like water finding its level. Not all of it. The embers he held longest had gone cold, and a cold ember does not relight itself. Someone has to carry the fire." },
	codex_rekindling = { Act = 9, Title = "The Rekindling",
		Text = "With a spark of the Pantheon Flame carried to every freed god, and the last shadow of the Unlit put out where the first one rose, the hearth on Olympus burns with every voice of the Pantheon. It is louder than Hestia remembered. Far beneath the broken Halls, below even Erebus, a door older than the gods has begun to knock." },
}

----------------------------------------------------------------------------------------------------
-- Speakers (cutscene lines; NPC ids resolve through Npcs.lua on the client)
----------------------------------------------------------------------------------------------------

Story.Speakers = {
	Narrator = { Name = "", Portrait = nil },
	Erebus = { Name = "Erebus", Portrait = { Kind = "Npc", Id = "Erebus", Glyph = "●", Color = UNLIT } },
	Hero = { Name = "You", Portrait = { Kind = "Npc", Id = "Hero", Glyph = "★", Color = GOLD } },
}

-- The god who answers a class in "The Ember Answers" (Classes.DefaultBody: the class's own first god).
Story.EmberGods = { Guardian = "Khepri", Slayer = "Korrin", Shadow = "Nyx", Arcanist = "Vex", Oracle = "Ostra" }

----------------------------------------------------------------------------------------------------
-- Story bosses (raised per hero by StoryService; health scaled for a solo hero)
----------------------------------------------------------------------------------------------------

Story.Bosses = {
	-- the first hour's set piece (ONLINE.md "First 15 minutes"): a sand colossus filled with the Unlit rises at the
	-- Dune Fringe; the hero's class god answers and lends its Champion Form. (Its spot sits ~90 studs south-east of the
	-- wraith camp's spots: sand wraiths aggro at 60 and respawn in 45 s, and at v(-78, 296) a respawned pack joined the
	-- fight and killed a level-2 hero in seconds.)
	unlit_colossus = { MobId = "story_unlit_colossus", Name = "The Unlit Colossus", Epithet = "the Dark Beneath the Sand", Zone = "Outskirts", Position = v(-55, 245), Level = 2, HealthMult = 1.0, DamageMult = 0.4, Color = UNLIT,
		Hold = "unlit_rise",
		Adds = { Mob = "raid_umbral_shade", Count = 3, HealthMult = 0.3, DamageMult = 0.3 },
		Ember = { At = 0.55, HeroAt = 0.4, After = 40, Scene = "ember_answers", Duration = 22, Damage = 2.0, MoveSpeed = 0.3, Cooldown = 0.35, Burst = 0.15, Guard = 0.5 } },
	plutus = { MobId = "boss_plutus", Name = "Plutus", Epithet = "the Hollow Hoard", Zone = "Outskirts", Position = v(1205, 160), Level = 15, HealthMult = 0.45, DamageMult = 0.8, Color = rgb(255, 196, 80) },
	weaver = { MobId = "boss_atlach_nacha", Name = "Atlach-Nacha", Epithet = "the Weaver Below", Zone = "Yomi", Position = v(205, -170), Level = 23, HealthMult = 0.45, DamageMult = 0.85, Color = rgb(200, 180, 255) },
	pluto = { MobId = "boss_pluto", Name = "Pluto", Epithet = "the Unlit King", Zone = "Asphodel", Position = v(-40, 80), Level = 34, HealthMult = 0.45, DamageMult = 0.85, Color = rgb(170, 150, 255) },
	icarus = { MobId = "boss_icarus", Name = "Icarus", Epithet = "Who Flew at the Black Sun", Zone = "Olympus", Position = v(150, -110), Level = 44, HealthMult = 0.45, DamageMult = 0.85, Color = rgb(255, 170, 120) },
	wendigo = { MobId = "boss_wendigo", Name = "The Wendigo", Epithet = "the Starving Frost", Zone = "Frostveil", Position = v(-60, 20), Level = 54, HealthMult = 0.45, DamageMult = 0.85, Color = rgb(170, 220, 255) },
	aphrodite = { MobId = "boss_aphrodite", Name = "Aphrodite", Epithet = "Mask of Want", Zone = "Labyrinth", Position = v(0, -40), Level = 64, HealthMult = 0.45, DamageMult = 0.85, Color = rgb(255, 150, 200) },
	scribe = { MobId = "boss_titivilus", Name = "Titivillus", Epithet = "the Infernal Scribe", Zone = "Gehenna", Position = v(0, 0), Level = 74, HealthMult = 0.45, DamageMult = 0.85, Color = rgb(255, 120, 80) },
	herald = { MobId = "boss_astaroth", Name = "Astaroth", Epithet = "Herald of the Unlit", Zone = "Pandemonium", Position = v(0, 0), Level = 79, HealthMult = 0.45, DamageMult = 0.85, Color = UNLIT },
	-- Act IX: the last of Erebus's shadow, risen where the first one did (the Dune Fringe; see unlit_colossus)
	unlit_remnant = { MobId = "story_unlit_colossus", Name = "The Unlit Remnant", Epithet = "What Was Left of Erebus", Zone = "Outskirts", Position = v(-55, 245), Level = 80, HealthMult = 0.55, DamageMult = 0.85, Color = UNLIT,
		Hold = "remnant_rise",
		Adds = { Mob = "raid_umbral_shade", Count = 4, HealthMult = 0.4, DamageMult = 0.5 } },
}

----------------------------------------------------------------------------------------------------
-- Story NPCs (merged into Npcs.Defs). Gods wear their champion body (Figure.Champion, drawn by NpcView with
-- HeroBody) and appear once freed (HiddenIf NotFlag). Spawn = false: escorts, placed by StoryService.
----------------------------------------------------------------------------------------------------

local function god(id: string, champ: string, zone: string, position: Vector3, yaw: number, title: string, color: Color3, flag: string?, ambient: { string }, dialog: { string }): any
	return {
		Id = id, Zone = zone, Name = champ, Title = title, Role = "Quest", Position = position, Yaw = yaw,
		Look = `{champ}, a god of the shattered Pantheon, faintly translucent and glowing like an ember.`,
		Figure = { Kind = "Figure", Champion = champ, Skin = rgb(204, 150, 104), Robe = color, Trim = GOLD, Accent = color, Head = "Veil", Glow = true },
		Portrait = { Kind = "Champion", Id = champ, Glyph = string.sub(champ, 1, 1), Color = color },
		HiddenIf = if flag then { NotFlag = flag } else nil,
		Ambient = ambient,
		Dialog = { Root = { Lines = dialog, Choices = {} } },
	}
end

local function mortal(id: string, zone: string, name: string, title: string, position: Vector3, yaw: number, gender: string, look: string, figure: any, glyph: string, color: Color3, ambient: { string }, dialog: { string }): any
	return {
		Id = id, Zone = zone, Name = name, Title = title, Role = "Quest", Position = position, Yaw = yaw, Gender = gender,
		Look = look, Figure = figure,
		Portrait = { Kind = "Npc", Id = id, Glyph = glyph, Color = color },
		Ambient = ambient,
		Dialog = { Root = { Lines = dialog, Choices = {} } },
	}
end

Story.Npcs = {
	-- Act I
	StoryKhepri = god("StoryKhepri", "Khepri", "Outskirts", v(312, -36), 200, "The Rising Scarab", rgb(255, 190, 90), "story_khepri",
		{ "Every dawn I pushed the sun up from below. Now I can barely lift my head.", "Ember. Come closer. You are warm." },
		{ "The sun is heavier every morning, little ember. Help me carry it a while longer." }),
	StoryPlutus = god("StoryPlutus", "Plutus", "Outskirts", v(792, 44), 240, "Lord of Wealth, Freed", rgb(255, 214, 110), "story_plutus",
		{ "I counted the sun's light like coins. I should have spent it.", "Never trust a voice that wants everything." },
		{ "You broke my hoard open and I can breathe again. The voice below asked for every coin of the sun. I gave it too many." }),
	Amunet = {
		Id = "Amunet", Zone = "Outskirts", Name = "Amunet", Title = "Sun-Pilgrim", Role = "Flavour", Spawn = false,
		Position = v(-40, 20), Yaw = 0, Gender = "female",
		Look = "Amunet, a young Egyptian sun-pilgrim in a sand-coloured travelling cloak over white linen, a bronze sun-disc pendant and a tall walking staff hung with little bells.",
		Figure = { Kind = "Figure", Skin = rgb(186, 132, 88), Robe = rgb(214, 190, 150), Trim = rgb(214, 162, 52), Accent = rgb(255, 214, 120), Head = "Veil", Prop = "SunStaff" },
		Portrait = { Kind = "Npc", Id = "Amunet", Glyph = "A", Color = rgb(255, 214, 120) },
		Dialog = { Root = { Lines = { "Stay close. The road is not safe." }, Choices = {} } },
	},
	-- Act II
	Shirabe = mortal("Shirabe", "Yomi", "Shirabe", "Blind Shrine Maiden", v(-300, 100), 200, "female",
		"Shirabe, a blind Japanese shrine maiden in red hakama and a white haori, a white silk blindfold over her eyes, holding a staff hung with paper ofuda and small brass bells.",
		{ Kind = "Figure", Skin = rgb(238, 210, 184), Robe = rgb(238, 232, 222), Trim = rgb(196, 40, 40), Accent = rgb(255, 236, 200), Head = "Veil", Prop = "Scroll" },
		"S", rgb(230, 90, 90),
		{ "I cannot see the lanterns. I can hear them go out.", "A god is crying somewhere under the road." },
		{ "You sound like a struck match, traveller. Stay a while. The road has been dark too long." }),
	StoryTamamo = god("StoryTamamo", "Tamamo", "Yomi", v(-440, 30), 120, "The Nine-Tailed, Freed", rgb(255, 150, 90), "story_tamamo",
		{ "Nine tails, and every one of them still smells of silk.", "Clever little ember. Not as clever as me." },
		{ "I owe you a favour, ember. Foxes hate owing favours. Ask me for something terrible, quickly." }),
	-- Act III
	Makaria = mortal("Makaria", "Asphodel", "Makaria", "Goddess of the Blessed Death", v(-228, 196), 220, "female",
		"Makaria, a gentle grey-eyed Greek goddess of peaceful death in a black peplos stitched with silver asphodel flowers, a thin silver diadem and a small unlit oil lamp.",
		{ Kind = "Figure", Skin = rgb(222, 206, 196), Robe = rgb(36, 32, 40), Trim = rgb(200, 200, 214), Accent = rgb(230, 230, 255), Head = "Veil", Prop = "Lantern", Glow = true },
		"M", rgb(200, 200, 240),
		{ "My father used to say the dark is only a room with the lamp off.", "The shades forget their names faster every day." },
		{ "You are bright, for this place. Careful. Bright things get noticed down here." }),
	StoryMaren = god("StoryMaren", "Maren", "Asphodel", v(-366, 252), 90, "Tide-Mother, Freed", rgb(110, 190, 255), "story_maren",
		{ "I drowned in Lethe and forgot I was the sea.", "Every tide comes back. So did I." },
		{ "The river took my name. You gave it back. The tide remembers, ember." }),
	Kleon = {
		Id = "Kleon", Zone = "Asphodel", Name = "Kleon", Title = "Shade of a Priest", Role = "Flavour", Spawn = false,
		Position = v(140, -30), Yaw = 0, Gender = "male",
		Look = "Kleon, the pale translucent shade of an old Greek priest in a faded white chiton and a laurel wreath, carrying a bronze key on a cord.",
		Figure = { Kind = "Figure", Skin = rgb(200, 210, 226), Robe = rgb(214, 222, 236), Trim = rgb(150, 170, 200), Accent = rgb(200, 220, 255), Head = "Bald", Glow = true },
		Portrait = { Kind = "Npc", Id = "Kleon", Glyph = "K", Color = rgb(200, 220, 255) },
		Dialog = { Root = { Lines = { "The temple. I must reach the temple before I forget why." }, Choices = {} } },
	},
	-- Act IV
	Hestia = mortal("Hestia", "Olympus", "Hestia", "Keeper of the Hearth", v(-352, 214), 30, "female",
		"Hestia, a calm, warm-faced Greek goddess of the hearth in a simple deep-red himation with a gold-embroidered hem, her hair covered by a veil, cupping a small living flame in both hands.",
		{ Kind = "Figure", Skin = rgb(214, 164, 120), Robe = rgb(150, 40, 34), Trim = rgb(214, 162, 52), Accent = rgb(255, 170, 80), Head = "Veil", Prop = "Lantern", Glow = true },
		"H", rgb(255, 150, 80),
		{ "Every god came home to this hearth once. Only I stayed.", "A hearth is a promise that someone will come back." },
		{ "Welcome home, ember. You were born of this fire, you know. A little of it, anyway." }),
	StoryLiora = god("StoryLiora", "Liora", "Olympus", v(-262, 222), 250, "The Lightbearer, Freed", rgb(255, 236, 170), "story_liora",
		{ "I can see again. That is a gift I will not waste.", "Light is not loud. It simply arrives." },
		{ "I was blinded by a black sun. You were the first thing I saw after. Thank you, ember." }),
	-- Act V
	Groa = mortal("Groa", "Frostveil", "Gróa", "Völva of Ravenhold", v(-382, 238), 90, "female",
		"Gróa, an old Norse seeress in a long blue cloak trimmed with white fur, a cat-skin hood, amber beads and a tall iron staff topped with a brass knob.",
		{ Kind = "Figure", Skin = rgb(226, 200, 180), Robe = rgb(44, 70, 120), Trim = rgb(236, 236, 236), Accent = rgb(255, 196, 92), Head = "Hood", Prop = "SunStaff" },
		"G", rgb(140, 190, 255),
		{ "I have dreamed the same dream for a year: a mouth eating the sunrise.", "Sit by the fire. It is the only sun we have." },
		{ "The bones said a spark would come north. They did not say it would be so short." }),
	StorySkadi = god("StorySkadi", "Skadi", "Frostveil", v(-300, 200), 0, "The Huntress, Freed", rgb(170, 220, 255), "story_skadi",
		{ "A year on its tracks. You took it in a day. I will try not to be jealous.", "Snow tells you everything, if you listen." },
		{ "The hunt is over and the sun is coming back. Walk with me a while, ember. I have forgotten how to talk to people." }),
	Eyvind = {
		Id = "Eyvind", Zone = "Frostveil", Name = "Eyvind", Title = "Skald", Role = "Flavour", Spawn = false,
		Position = v(50, -60), Yaw = 0, Gender = "male",
		Look = "Eyvind, a red-bearded Norse skald in a patched green wool tunic and fur cloak, a small lyre slung on his back and a horn at his belt.",
		Figure = { Kind = "Figure", Skin = rgb(230, 196, 170), Robe = rgb(60, 100, 60), Trim = rgb(150, 110, 70), Accent = rgb(220, 120, 60), Head = "Bald", Prop = "Pack" },
		Portrait = { Kind = "Npc", Id = "Eyvind", Glyph = "E", Color = rgb(220, 160, 90) },
		Dialog = { Root = { Lines = { "Keep up, keep up! A song walks faster than a man." }, Choices = {} } },
	},
	-- Act VI
	Asterion = mortal("Asterion", "Labyrinth", "Asterion", "The Bull Who Wept", v(-392, 250), 90, "male",
		"Asterion, the gentle ghost of the Minotaur, a huge bull-headed man in a torn royal Minoan kilt of blue and gold, broken chains on his wrists, his eyes kind and wet.",
		{ Kind = "Figure", Skin = rgb(120, 90, 70), Robe = rgb(40, 70, 140), Trim = rgb(214, 162, 52), Accent = rgb(140, 200, 255), Head = "Helm", Scale = 1.2, Glow = true },
		"A", rgb(120, 170, 255),
		{ "I was the monster in this maze. Now I am only its ghost.", "Ariadne was my sister. Did you know that? Nobody tells it that way." },
		{ "Do not be afraid. I am very large and very sad. Neither of those can hurt you." }),
	StoryAriadne = god("StoryAriadne", "Ariadne", "Labyrinth", v(-310, 304), 180, "Mistress of the Thread, Freed", rgb(230, 120, 255), "story_ariadne",
		{ "Every maze has an end. Even this one.", "My brother waited for me. Of course he did." },
		{ "You cut the door shut with my own thread. I will spin you a better one, ember: one that leads home." }),
	-- Act VII
	StoryBront = god("StoryBront", "Bront", "Gehenna", v(-392, 252), 90, "The Thunder-Smith, Freed", rgb(140, 200, 255), "story_bront",
		{ "They chained me under a forge. A FORGE. Me.", "Thunder is just a hammer that learned to fly." },
		{ "Free hands, ember! Do you know what these hands can make? Bring me something to hit." }),
	-- Act VIII
	StoryNyx = god("StoryNyx", "Nyx", "Pandemonium", v(-392, 252), 90, "Night, Freed", rgb(150, 120, 255), "story_nyx",
		{ "I am the night. I was never the dark. Learn the difference.", "My brother is very patient. So am I." },
		{ "You have brought every shard home but the last, little ember. The last one is the hearth itself." }),
}

----------------------------------------------------------------------------------------------------
-- Scenes
----------------------------------------------------------------------------------------------------

local function intro(act: number, zone: string, at: Vector3, lines: { any }): any
	local a = Story.Acts[act]
	local beats: { any } = {
		{ T = "Fade", To = 1, Time = 0.5 },
		{ T = "Cam", Focus = { Zone = zone, At = at }, Yaw = 25, Pitch = 38, Dist = 150, Yaw2 = 70, Pitch2 = 26, Dist2 = 95, Time = 12, Height = 6 },
		{ T = "Fade", To = 0, Time = 0.9 },
	}
	for _, line in lines do
		table.insert(beats, { T = "Line", Who = line[1], Text = line[2], Time = line[3] or 3.6 })
	end
	table.insert(beats, { T = "Sound", Id = "ui_aspect" })
	table.insert(beats, { T = "Title", Kicker = `ACT {a.Numeral}`, Title = string.upper(a.Title), Sub = a.Blurb, Time = 3.4 })
	return { Beats = beats, Zone = zone } -- waits until the hero is in that zone
end

Story.Scenes = {
	opening = { Beats = {
		{ T = "Fade", To = 1, Time = 0 },
		{ T = "Cam", Focus = { Zone = "Outskirts", At = v(-330, 250) }, Yaw = 200, Pitch = 50, Dist = 240, Yaw2 = 250, Pitch2 = 32, Dist2 = 150, Time = 13, Height = 10 },
		{ T = "Wait", Time = 0.4 },
		{ T = "Fade", To = 0, Time = 1.4 },
		{ T = "Line", Who = "Narrator", Text = "Once, the gods of three worlds sat at one hearth on Olympus.", Time = 3.4 },
		{ T = "Sound", Id = "cast_shadow" },
		{ T = "Dark", To = 0.55, Time = 1.2 },
		{ T = "Line", Who = "Narrator", Text = "Then the dark came up through the cracks of the world, and the Pantheon shattered.", Time = 3.8 },
		{ T = "Dark", To = 0, Time = 1.5 },
		{ T = "Line", Who = "Narrator", Text = "Their light fell like embers. One of them woke.", Time = 3 },
		{ T = "Cam", Focus = "Hero", Yaw = 150, Pitch = 18, Dist = 16, Yaw2 = 185, Pitch2 = 14, Dist2 = 11, Time = 6, Height = 2.5 },
		{ T = "Flash" },
		{ T = "Sound", Id = "cast_holy" },
		{ T = "Line", Who = "Oracle", Text = "Up, little ember. The world has been waiting for you.", Time = 3.2 },
		{ T = "Sound", Id = "ui_aspect" },
		{ T = "Title", Kicker = "ACT I", Title = "THE EMBER WAKES", Sub = "The gods are shattered. In Helios' Rest an ember stands up and learns to walk.", Time = 3.4 },
	} },
	-- the first hour's set piece: the Unlit Colossus rises (m1_unlit step 2), and the god who answers (its Ember)
	unlit_rise = { Beats = {
		{ T = "Cam", Focus = { Zone = "Outskirts", At = v(-55, 245) }, Yaw = 250, Pitch = 22, Dist = 70, Yaw2 = 205, Pitch2 = 16, Dist2 = 44, Time = 10, Height = 7 },
		{ T = "Sound", Id = "cast_shadow" },
		{ T = "Dark", To = 0.45, Time = 1.2 },
		{ T = "Line", Who = "Erebus", Text = "...There you are, little ember. I felt you wake.", Time = 3.2 },
		{ T = "Sound", Id = "boss_roar" },
		{ T = "Flash" },
		{ T = "Line", Who = "Erebus", Text = "This old stone still remembers the sun. I will teach it to forget. Then I will teach you.", Time = 4 },
		{ T = "Dark", To = 0, Time = 1.2 },
		{ T = "Cam", Focus = "Hero", Yaw = 160, Pitch = 20, Dist = 20, Yaw2 = 200, Pitch2 = 24, Dist2 = 30, Time = 2.6, Height = 3 },
		{ T = "Wait", Time = 1.2 },
	} },
	ember_answers = { Beats = {
		{ T = "Cam", Focus = "Hero", AwayFrom = "Boss", Yaw = 150, Pitch = 12, Dist = 18, Yaw2 = 190, Pitch2 = 18, Dist2 = 11, Time = 9, Height = 2.5 },
		{ T = "Sound", Id = "cast_shadow" },
		{ T = "Dark", To = 0.7, Time = 0.8 },
		{ T = "Line", Who = "Erebus", Text = "Kneel, ember. Your gods are broken glass. I am the one who broke them.", Time = 3.4 },
		{ T = "Sound", Id = "cast_holy" },
		{ T = "Flash" },
		{ T = "Dark", To = 0, Time = 0.5 },
		{ T = "Line", Who = "@God", Text = "Not this one, Unlit. Stand up, ember. Take my shape a while.", Time = 3.6, Texts = {
			Khepri = "Ten thousand mornings I pushed the sun up from below. Push with me, ember. Take my shape.",
			Korrin = "On your feet. My kind do not kneel to shadows. Take my blade, and my shape with it.",
			Nyx = "He is my brother, little ember, and I know where he is soft. Wear my night.",
			Vex = "Unlit? Then we bring the light. All of it, at once. Take my fire.",
			Ostra = "Breathe. The dawn is still in you. Bloom, ember: take my shape.",
		} },
		{ T = "Sound", Id = "ui_aspect" },
		{ T = "Title", Kicker = "CHAMPION FORM", Title = "THE EMBER ANSWERS", Sub = "A god of the shattered Pantheon lends you its shape. At level 25 you will swear to a patron god and take its form at will.", Time = 3.4 },
	} },
	act2 = intro(2, "Yomi", v(-370, 40), {
		{ "Shirabe", "Can you hear them? Every lantern on this road is a soul finding its way." },
		{ "Shirabe", "Someone is putting them out. One by one. And under the road, a god is crying." },
	}),
	act3 = intro(3, "Asphodel", v(-300, 230), {
		{ "Makaria", "Welcome to the Fields of Asphodel. Drink nothing. Forget nothing." },
		{ "Makaria", "My father is the king of this place. He has not spoken to me since the Shattering." },
	}),
	act4 = intro(4, "Olympus", v(-300, 262), {
		{ "Hestia", "This was the seat of the gods. Look at it. Every throne cracked, every hall empty." },
		{ "Hestia", "Only the hearth still burns. Only I stayed. And now you are here, ember. Come home." },
	}),
	act5 = intro(5, "Frostveil", v(-285, 250), {
		{ "Groa", "One year since the sun last rose over Frostveil. The children have forgotten its colour." },
		{ "Groa", "The bones say something out there is eating the mornings. The bones are never wrong." },
	}),
	act6 = intro(6, "Labyrinth", v(-295, 255), {
		{ "Asterion", "This was my prison. The sea came in and drowned it, and still I could not leave." },
		{ "Asterion", "My sister's thread runs through these halls again. But it is not leading out. It is leading down." },
	}),
	act7 = intro(7, "Gehenna", v(-295, 255), {
		{ "Virgil", "Hell keeps accounts, Godforged. Every sale, every soul, every road it ever rented out." },
		{ "Virgil", "If someone bought a road up through the fire to break the gods, it is written down. Let us find the page." },
	}),
	act8 = intro(8, "Pandemonium", v(-295, 255), {
		{ "Beatrice", "Pandemonium. The capital of every fall. Even here, a little light is enough to read by." },
		{ "Erebus", "...little ember. You have come so far down. Come a little further." },
	}),
	finale = { Zone = "Outskirts", Beats = {
		{ T = "Fade", To = 1, Time = 0.6 },
		{ T = "Cam", Focus = { Npc = "UmbralVendor" }, Yaw = 160, Pitch = 22, Dist = 34, Yaw2 = 215, Pitch2 = 16, Dist2 = 20, Time = 14, Height = 3 },
		{ T = "Fade", To = 0, Time = 1 },
		{ T = "Line", Who = "UmbralVendor", Text = "Every shard is home. The hearth on Olympus burns with the whole Pantheon again.", Time = 3.6 },
		{ T = "Emote", Npc = "UmbralVendor", Kind = "Open" },
		{ T = "Line", Who = "UmbralVendor", Text = "And so he is afraid. For the first time since before the stars, Erebus is afraid.", Time = 3.6 },
		{ T = "Sound", Id = "cast_shadow" },
		{ T = "Dark", To = 0.75, Time = 1.6 },
		{ T = "Line", Who = "Erebus", Text = "I broke your gods once, ember. I can wait. The dark is very good at waiting.", Time = 4 },
		{ T = "Sound", Id = "boss_roar" },
		{ T = "Line", Who = "Erebus", Text = "Come down to my Halls. Bring all your friends. Bring every light you have.", Time = 3.8 },
		{ T = "Dark", To = 0.2, Time = 1.6 },
		{ T = "Cam", Focus = "Hero", Yaw = 200, Pitch = 16, Dist = 14, Yaw2 = 170, Pitch2 = 12, Dist2 = 10, Time = 8, Height = 2.5 },
		{ T = "Line", Who = "Oracle", Text = "Then we bring them. All of them. Go and gather your companions, Godforged.", Time = 3.6 },
		{ T = "Dark", To = 0, Time = 1 },
		{ T = "Sound", Id = "victory" },
		{ T = "Title", Kicker = "THE SHATTERED PANTHEON", Title = "THE HALLS OF EREBUS AWAIT", Sub = "The raid is open: ask Melinoë for a group, or open the Dungeon Finder.", Time = 4.4 },
	} },
	-- Act IX (wave 9, stream A): the epilogue
	act9 = intro(9, "Outskirts", v(-300, 250), {
		{ "Oracle", "You came back up out of the dark, Godforged. The sky over Helios' Rest is the colour of morning again. Look at it." },
		{ "Oracle", "But the embers he held longest have gone cold. A cold ember does not relight itself. We have one more fire to carry." },
	}),
	remnant_rise = { Beats = {
		{ T = "Cam", Focus = { Zone = "Outskirts", At = v(-55, 245) }, Yaw = 250, Pitch = 22, Dist = 70, Yaw2 = 205, Pitch2 = 16, Dist2 = 44, Time = 10, Height = 7 },
		{ T = "Sound", Id = "cast_shadow" },
		{ T = "Dark", To = 0.5, Time = 1.2 },
		{ T = "Line", Who = "Erebus", Text = "...Here. Where you first stood up. I left a little of myself in this sand, ember. I always leave a little.", Time = 4 },
		{ T = "Sound", Id = "boss_roar" },
		{ T = "Flash" },
		{ T = "Line", Who = "Erebus", Text = "You broke my Halls. You did not break the dark. Nobody breaks the dark.", Time = 3.6 },
		{ T = "Dark", To = 0, Time = 1.2 },
		{ T = "Cam", Focus = "Hero", Yaw = 160, Pitch = 20, Dist = 20, Yaw2 = 200, Pitch2 = 24, Dist2 = 30, Time = 2.6, Height = 3 },
		{ T = "Line", Who = "Hero", Text = "Then I'll settle for putting it out.", Time = 2.4 },
	} },
	epilogue = { Zone = "Olympus", Beats = {
		{ T = "Fade", To = 1, Time = 0.6 },
		{ T = "Cam", Focus = { Zone = "Olympus", At = v(-345, 250) }, Yaw = 200, Pitch = 34, Dist = 120, Yaw2 = 250, Pitch2 = 22, Dist2 = 60, Time = 16, Height = 8 },
		{ T = "Fade", To = 0, Time = 1.2 },
		{ T = "Line", Who = "Narrator", Text = "On the Shattered Heights, every seat at the hearth was warm again.", Time = 3.4 },
		{ T = "Sound", Id = "cast_holy" },
		{ T = "Line", Who = "Hestia", Text = "Listen to it. Every god of the Pantheon in one fire. I had forgotten how loud we were.", Time = 3.8 },
		{ T = "Line", Who = "StoryNyx", Text = "My brother is broken, not gone. The dark never goes. It only learns to wait. Well: so do we.", Time = 4 },
		{ T = "Line", Who = "UmbralVendor", Text = "...Something else woke when he fell. Under his Halls there is a door older than Erebus. It has started knocking.", Time = 4.2 },
		{ T = "Sound", Id = "cast_shadow" },
		{ T = "Dark", To = 0.6, Time = 1.4 },
		{ T = "Line", Who = "Narrator", Text = "Far below, in Tartarus, chains older than the gods began to creak.", Time = 3.6 },
		{ T = "Dark", To = 0, Time = 1.4 },
		{ T = "Cam", Focus = "Hero", Yaw = 200, Pitch = 16, Dist = 14, Yaw2 = 170, Pitch2 = 12, Dist2 = 10, Time = 8, Height = 2.5 },
		{ T = "Line", Who = "Oracle", Text = "Rest, ember. You have earned one night by the fire. Tomorrow we find out who is knocking.", Time = 3.8 },
		{ T = "Sound", Id = "victory" },
		{ T = "Title", Kicker = "THE SHATTERED PANTHEON", Title = "THE PANTHEON BURNS AGAIN", Sub = "The story so far is told. Below the broken Halls, Tartarus stirs. To be continued.", Time = 4.6 },
	} },
}

----------------------------------------------------------------------------------------------------
-- The main quests
----------------------------------------------------------------------------------------------------

local quests: { [string]: any } = {}
local function q(id: string, def: any)
	def.Kind = "Main"
	def.Zone = def.Zone or Story.Acts[def.Act].Zone
	def.Chapter = `Act {Story.Acts[def.Act].Numeral}: {Story.Acts[def.Act].Title}`
	quests[id] = def
end

-- ACT I · THE EMBER WAKES (Sunscorched Outskirts, 1-15) ---------------------------------------------

q("m1_awaken", {
	Act = 1, Order = 1, Level = 1, MinLevel = 1, Scene = "opening",
	Name = "Born of Embers",
	Summary = "You woke in the ashes of Helios' Rest with no memory but fire. The Oracle Ithra is waiting for you.",
	Recap = "I woke in the ashes of Helios' Rest. Ithra the Oracle called me ember-born: a spark of the shattered Pantheon that took a shape.",
	Steps = {
		{ Text = "Speak with the Oracle.", Objectives = {
			{ Type = "Choice", Npc = "Oracle", Key = "origin", Text = "Speak with Ithra at the shrine", Choice = "What happened to me?",
				Lines = {
					"There you are. Still smoking a little. That will pass.",
					"You are ember-born, child: a spark of the gods that fell when the Pantheon shattered. You found a shape and stood up.",
					"Tell me. When you woke, what did you remember?",
				},
				Options = {
					{ Id = "fire", Text = "Only fire.", Lines = { "Good. Fire is honest. It will not lie to you about what it is." } },
					{ Id = "voice", Text = "A voice. Calling from very far down.", Lines = { "...Do not answer it. Whatever it says. Promise me." } },
					{ Id = "nothing", Text = "Nothing at all.", Lines = { "Then you are free to become anything. That is rarer than you think." } },
				} },
		} },
	},
	Rewards = { Xp = 60, Gold = 20, Lore = "codex_ember_born" },
})

-- (first hour, 2026-12-18: no turn-in, so the set piece below follows the last wraith at once; the braziers sit on
-- the road from the shrine to the east gate, past Captain Nebet, instead of across the whole town)
q("m1_cold_sun", {
	Act = 1, Order = 2, Level = 1, MinLevel = 1, Requires = { "m1_awaken" },
	Name = "The Sun Will Not Rise",
	Summary = "The town's sun-braziers are going cold. Relight them with your ember, then drive the sand wraiths back from the walls.",
	Recap = "I relit the sun-braziers of Helios' Rest with my own fire and drove the sand wraiths from the walls. The dawn came a little earlier.",
	Steps = {
		{ Text = "Relight the sun-braziers.", Objectives = {
			{ Type = "Interact", Object = "Brazier", Prompt = "Relight", Name = "Sun-Brazier", Positions = { v(-288, 214), v(-262, 252), v(-242, 236) }, Text = "Relight the sun-braziers on the road to the east gate" },
		} },
		{ Text = "Drive back the wraiths.", Objectives = {
			{ Type = "Kill", Mob = "sand_wraith", Count = 5, Text = "Slay sand wraiths outside the walls" },
		} },
	},
	Rewards = { Xp = 140, Gold = 40, Item = { Rarity = "Magic", Slot = "Weapon" } },
})

-- The first hour's set piece (ONLINE.md "First 15 minutes"): a colossus of the Unlit rises out of the Dune Fringe,
-- the hero's class god answers (a borrowed Champion Form, a taste of the level-25 patron), and the reward is a Rare
-- weapon (exactly Rare: a first-hour Legendary would cheapen the later ones) and the first mount (Mounts: sand_skiff unlocks on this quest).
q("m1_unlit", {
	Act = 1, Order = 3, Level = 2, MinLevel = 1, Requires = { "m1_cold_sun" }, Since = "m1_crossing",
	Name = "The Dark Beneath the Sand",
	Summary = "The dunes past the wraiths are trembling. Something under the sand heard you light the braziers.",
	Recap = "Past the Dune Fringe a colossus of old stone stood up full of the Unlit. It nearly had me, and then a god inside my ember answered and lent me its shape.",
	Steps = {
		{ Text = "Find what is moving under the sand.", Objectives = {
			{ Type = "Explore", Position = v(-55, 245), Radius = 30, Text = "Find what is moving under the dunes" },
		} },
		{ Text = "Break the Unlit Colossus.", Scene = "unlit_rise", SceneDelay = 1.5, Objectives = {
			{ Type = "StoryBoss", Boss = "unlit_colossus", RaiseAfter = 4.4, Text = "Defeat the Unlit Colossus" },
		} },
	},
	Rewards = { Xp = 160, Gold = 60, Item = { Rarity = "Rare", Slot = "Weapon" }, Lore = "codex_echo" },
})

q("m1_echo", {
	Act = 1, Order = 4, Level = 3, MinLevel = 1, Requires = { "m1_unlit" }, Since = "m1_crossing",
	Name = "The God in the Ember",
	Summary = "A god answered you at the Dune Fringe. Ride back to Ithra on your new sand-skiff and tell her what you saw.",
	Recap = "Ithra told me what answered me: a shard of the Pantheon in my own ember. At the twenty-fifth step of my road I can swear to one of them as my patron.",
	Steps = {
		{ Text = "Return to the Oracle.", Objectives = {
			{ Type = "Talk", Npc = "Oracle", Text = "Tell Ithra what answered you", Choice = "A god answered me out there.",
				Lines = {
					"I saw the light from the shrine. Half the town did. Sit, before you fall down.",
					"That was a god of your own calling, ember: a shard of the Pantheon, still burning in you. It lent you its shape.",
					"It won't come so easily again. Walk far enough, to the twenty-fifth step of your road, and you can swear to one of them as your patron. Then the shape is yours to call. Until then, grow. Shadows are walking at Sphinx Crossing in broad daylight; go and hold it.",
				} },
		} },
	},
	Rewards = { Xp = 120, Gold = 40 },
})

q("m1_crossing", {
	Act = 1, Order = 5, Level = 3, MinLevel = 3, Requires = { "m1_cold_sun" },
	Name = "Shadows at the Crossing",
	TurnIn = "Merit",
	Summary = "Shadows walk at Sphinx Crossing in broad daylight. Hold the crossroads until they break.",
	Recap = "At Sphinx Crossing the shadows walked in daylight. I held the crossroads until they broke, and the scribe Merit wrote down what she saw.",
	Complete = {
		"I watched the whole thing from behind the sphinx. Professionally. As a historian.",
		"Those shadows weren't cast by anything, champion. Shadows need a light to fall from. These came up from below.",
	},
	Steps = {
		{ Text = "Reach Sphinx Crossing.", Objectives = {
			{ Type = "Explore", Position = v(-50, 40), Radius = 22, Text = "Reach Sphinx Crossing" },
		} },
		{ Text = "Hold the crossroads.", Objectives = {
			{ Type = "Defend", Position = v(-56, 50), Radius = 20, Count = 40, Every = 10, PerWave = 2, Waves = { "anubite_jackal", "sand_wraith" }, Text = "Hold the crossroads (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 60, GoldScale = true, Runes = { { Id = "Swiftness", Count = 1 } } },
})

q("m1_pilgrim", {
	Act = 1, Order = 6, Level = 5, MinLevel = 5, Requires = { "m1_crossing" },
	Name = "The Pilgrim's Road",
	Summary = "Amunet, a sun-pilgrim, saw the night the gods fell. See her safely across the Hound Flats to Colossus Watch.",
	Recap = "I walked the pilgrim Amunet across the Hound Flats. She saw the Shattering from the road: the sky cracked, and a black light fell upward.",
	Steps = {
		{ Text = "Escort Amunet to Colossus Watch.", Objectives = {
			{ Type = "Escort", Npc = "Amunet", Path = { v(-40, 20), v(40, -30), v(150, -80), v(282, -56) }, Ambush = { [2] = { "ammit_hound", "anubite_jackal" }, [3] = { "serpopard", "ammit_hound" } },
				Text = "Escort Amunet across the Hound Flats",
				Say = { "The night the gods fell, the sky cracked like a pot.", "A light fell upward. A black light. I have not slept well since.", "There! The colossi. We made it." } },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 80, GoldScale = true, Item = { Rarity = "Magic" } },
})

q("m1_scarab", {
	Act = 1, Order = 7, Level = 8, MinLevel = 7, Requires = { "m1_pilgrim" },
	Name = "Echo of the Scarab",
	Summary = "Amunet says a sun-altar sleeps among the Broken Colossi. Clear its keepers and wake it.",
	Recap = "Among the Broken Colossi I woke a sun-altar, and Khepri, the scarab who pushes up the dawn, rose from it: a shard of a god, fading.",
	Steps = {
		{ Text = "Clear the colossi.", Objectives = {
			{ Type = "Kill", Mob = "golem", Count = 6, Text = "Break golems at the Broken Colossi" },
		} },
		{ Text = "Wake the sun-altar.", SetFlag = "story_khepri", Objectives = {
			{ Type = "Interact", Object = "Altar", Prompt = "Wake", Name = "Sun-Altar", Position = v(368, -206), Text = "Wake the sun-altar" },
		} },
		{ Text = "Speak with Khepri.", Objectives = {
			{ Type = "Talk", Npc = "StoryKhepri", Text = "Speak with Khepri at Colossus Watch",
				Lines = {
					"Ember. You are warm. Stand close, my light is very thin now.",
					"I was there when it happened. We sat at the hearth on Olympus, every god of three worlds, and the floor opened.",
					"Something came up. No face. No light. It broke us like a lamp, and we fell everywhere, as embers.",
					"Plutus fell into his own vault, east of here. I hear him counting in the dark. He has stopped counting coins.",
				} },
		} },
	},
	Rewards = { XpPct = 0.6, Gold = 100, GoldScale = true, Lore = "codex_shattering" },
})

q("m1_dark_gold", {
	Act = 1, Order = 8, Level = 11, MinLevel = 10, Requires = { "m1_scarab" },
	Name = "Gold Gone Dark",
	Summary = "Plutus' hoard is spilling into the Reach as unlit coins that drink the light. Find where they come from.",
	Recap = "Across the Gilded Reach the mimic jars were full of unlit coins that drank the light. I broke the urns of the Gilded Vaults and found the trail to the Hollow.",
	Steps = {
		{ Text = "Gather unlit coins.", Objectives = {
			{ Type = "Kill", Mob = "mimic_pithos", Count = 6, Text = "Smash mimic pithoi" },
			{ Type = "Collect", Item = "Unlit Coin", Mob = "mimic_pithos", Chance = 0.6, Count = 4, Text = "Take unlit coins" },
		} },
		{ Text = "Search the Gilded Vaults.", Objectives = {
			{ Type = "Interact", Object = "Urn", Prompt = "Break", Name = "Sealed Urn", Positions = { v(1290, -222), v(1352, -222), v(1322, -196) }, Text = "Break the sealed urns of the Gilded Vaults" },
		} },
	},
	Rewards = { XpPct = 0.6, Gold = 120, GoldScale = true, Essence = 20 },
})

q("m1_hollow", {
	Act = 1, Order = 9, Level = 14, MinLevel = 13, Requires = { "m1_dark_gold" },
	Name = "The Hollow Hoard",
	SetFlag = "story_plutus",
	Summary = "Plutus waits in the Gilded Hollow, swollen with stolen light. Break his hoard and set the god free.",
	Recap = "In the Gilded Hollow I broke Plutus, the Hollow Hoard. Freed, he remembered a voice under the world that asked him for every coin of the sun.",
	Steps = {
		{ Text = "Enter the Gilded Hollow.", Objectives = {
			{ Type = "Explore", Position = v(1170, 168), Radius = 26, Text = "Enter the Gilded Hollow" },
		} },
		{ Text = "Break the Hollow Hoard.", Objectives = {
			{ Type = "StoryBoss", Boss = "plutus", Text = "Defeat Plutus, the Hollow Hoard" },
		} },
	},
	Rewards = { XpPct = 0.8, Gold = 220, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 40, Lore = "codex_hoard" },
})

-- ACT II · THE LANTERNS GO OUT (the Lantern Road, 15-25) -------------------------------------------

q("m2_road", {
	Act = 2, Order = 1, Level = 15, MinLevel = 15, Requires = { "m1_hollow" }, Scene = "act2",
	Name = "The Road of Lanterns",
	Summary = "Plutus heard the dark voice loudest from the east. Cross the Sunrise Pass to the Lantern Road and find Shirabe, the blind miko.",
	Recap = "I crossed the Sunrise Pass onto the Lantern Road. Shirabe, a blind shrine maiden, could hear the lanterns going out, and a god crying under the road.",
	Steps = {
		{ Text = "Reach Kagerō Rest.", Objectives = {
			{ Type = "Explore", Zone = "Yomi", Position = v(-370, 40), Radius = 40, Text = "Reach Kagerō Rest on the Lantern Road" },
		} },
		{ Text = "Find Shirabe.", Objectives = {
			{ Type = "Talk", Npc = "Shirabe", Text = "Speak with Shirabe",
				Lines = {
					"You crackle when you walk. Ember-born? Then the gods are not all gone.",
					"I cannot see the lanterns, but I hear them. Every night fewer. Something is drinking them.",
					"And under the road someone is crying. A fox, I think. A very old one.",
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 140, GoldScale = true },
})

q("m2_threads", {
	Act = 2, Order = 2, Level = 16, MinLevel = 16, Requires = { "m2_road" },
	Name = "Threads in the Dark",
	TurnIn = "Shirabe",
	Summary = "The tengu of the crags carry black silk in their claws. Take it from them and bring it to Shirabe.",
	Recap = "The tengu were stealing lantern-flame for someone and paid in black silk. Shirabe knew that silk: it came from the web under the world.",
	Complete = {
		"Black silk. It is cold, and it hums a little, like a held breath.",
		"There is only one weaver who spins between the worlds: Atlach-Nacha. If the fox is in her web, the dark is paying her well.",
	},
	Steps = {
		{ Text = "Rob the tengu.", Objectives = {
			{ Type = "Kill", Mob = "tengu", Count = 8, Text = "Slay tengu in the Tengu Crags" },
			{ Type = "Collect", Item = "Black Silk", Mob = "tengu", Chance = 0.55, Count = 4, Text = "Take black silk" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 160, GoldScale = true, Item = { Rarity = "Magic", Slot = "Gloves" } },
})

q("m2_ghosts", {
	Act = 2, Order = 3, Level = 18, MinLevel = 18, Requires = { "m2_threads" },
	Name = "Night of Hungry Ghosts",
	Summary = "With the lanterns out, the hungry dead swarm the Moonbridge. Hold it while Shirabe's priests relight the road.",
	Recap = "I held the Moonbridge against the hungry dead while the road was relit, lantern by lantern.",
	Steps = {
		{ Text = "Hold the Moonbridge.", Objectives = {
			{ Type = "Defend", Position = v(70, -70), Radius = 18, Count = 45, Every = 10, PerWave = 3, Waves = { "jiangshi", "kappa" }, Text = "Hold the Moonbridge (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 180, GoldScale = true, Essence = 25 },
})

q("m2_fox", {
	Act = 2, Order = 4, Level = 20, MinLevel = 20, Requires = { "m2_ghosts" },
	Name = "The Fox in the Web",
	Summary = "Three cocoons in the Silk Hollow pulse with fox-fire. Cut them open and listen to what is inside.",
	Recap = "In the Silk Hollow I cut open three cocoons full of fox-fire. Tamamo's voice spoke from the silk, and I gave Shirabe my answer.",
	Steps = {
		{ Text = "Cut the cocoons.", Objectives = {
			{ Type = "Interact", Object = "Cocoon", Prompt = "Cut open", Name = "Fox-fire Cocoon", Positions = { v(176, -190), v(244, -196), v(206, -246) }, Text = "Cut open the fox-fire cocoons" },
		} },
		{ Text = "Tell Shirabe what you heard.", Objectives = {
			{ Type = "Choice", Npc = "Shirabe", Key = "fox", Text = "Tell Shirabe what the silk said",
				Lines = {
					"You smell of fox-fire. You heard her, then. What did the fox say?",
					"Careful how you answer. Foxes lie. Even when they are trapped. Especially then.",
				},
				Options = {
					{ Id = "trust", Text = "She said: 'cut me free and I will owe you'.", Lines = { "A fox in debt. That is either the best thing in the world or the worst. Go." } },
					{ Id = "doubt", Text = "She said she was sorry. I don't believe her.", Lines = { "Good. Free her anyway. Sorry is a start, even from a fox." } },
				} },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 200, GoldScale = true, Runes = { { Id = "Echo", Count = 1 } } },
})

q("m2_weaver", {
	Act = 2, Order = 5, Level = 22, MinLevel = 22, Requires = { "m2_fox" },
	Name = "The Weaver Below",
	SetFlag = "story_tamamo",
	Summary = "Atlach-Nacha holds Tamamo in her web beneath the Silk Hollow. Cut the god free.",
	Recap = "I brought down Atlach-Nacha, the Weaver Below, and cut Tamamo free. The dark had paid the spider in lantern-light to hold the gods she caught.",
	Steps = {
		{ Text = "Defeat the Weaver.", Objectives = {
			{ Type = "StoryBoss", Boss = "weaver", Text = "Defeat Atlach-Nacha, the Weaver Below" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 260, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 40, Lore = "codex_weaver" },
})

q("m2_pledge", {
	Act = 2, Order = 6, Level = 25, MinLevel = 24, Requires = { "m2_weaver" },
	Name = "A God's Name",
	Summary = "Tamamo says a god's ember can answer an ember-born who calls it. At level 25, pledge yourself to a patron god.",
	Recap = "Tamamo taught me that a god's ember can answer an ember-born. I spoke a patron's name, and a god answered.",
	Steps = {
		{ Text = "Speak with Tamamo.", Objectives = {
			{ Type = "Talk", Npc = "StoryTamamo", Text = "Speak with Tamamo in Kagerō Rest",
				Lines = {
					"There you are, my rescuer. Don't look so proud. I would have got out. Eventually.",
					"Listen. You carry a little of every god, but a little of everyone is a lot of no one.",
					"Choose one of us. Call their name. If their ember still burns, it will answer, and it will fight beside you.",
					"Not me, unless your heart is crooked enough. Go on. The Oracle knows the words, or call it yourself.",
				} },
		} },
		{ Text = "Pledge to a patron god.", Objectives = {
			{ Type = "Patron", Text = "Reach level 25 and pledge to a patron god (the ★ chip, or Ithra)" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 300, GoldScale = true, Essence = 60, Lore = "codex_patrons" },
})

-- ACT III · THE PALE KING'S DOOR (the Fields of Asphodel, 25-35) ------------------------------------

q("m3_shades", {
	Act = 3, Order = 1, Level = 25, MinLevel = 25, Requires = { "m2_pledge" }, Scene = "act3",
	Name = "Where Shades Forget",
	Summary = "Your patron hears the dark loudest beneath Asphodel. Go north to Lethe's Landing and find Makaria.",
	Recap = "In Lethe's Landing I met Makaria, goddess of the blessed death. Her father Pluto, king of the dead, had not spoken to her since the Shattering.",
	Steps = {
		{ Text = "Reach Lethe's Landing.", Objectives = {
			{ Type = "Explore", Zone = "Asphodel", Position = v(-300, 230), Radius = 40, Text = "Reach Lethe's Landing in Asphodel" },
		} },
		{ Text = "Find Makaria.", Objectives = {
			{ Type = "Talk", Npc = "Makaria", Text = "Speak with Makaria",
				Lines = {
					"A spark in Asphodel. The shades will crowd you like moths. Let them. They are cold.",
					"I am Makaria. I bring the gentle death, the one that comes in sleep. My father rules here.",
					"Since the Shattering he does not speak. The dead forget their names in a day now. Something is drinking memory.",
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 300, GoldScale = true },
})

q("m3_undertow", {
	Act = 3, Order = 2, Level = 27, MinLevel = 27, Requires = { "m3_shades" },
	Name = "Lethe's Undertow",
	TurnIn = "Makaria",
	Summary = "The shades of the meadow have been drained of memory. Put the hollow ones to rest and open the memory urns.",
	Recap = "In the Shade Meadow I opened the memory urns. Each held a last memory of sunrise, and in every one a goddess was drowning.",
	Complete = {
		"Every urn kept the same memory, didn't it? A sunrise, and a woman drowning in the river.",
		"Maren. The Tide-Mother. She fell into Lethe when the Pantheon broke, and the river is making her forget she is the sea.",
	},
	Steps = {
		{ Text = "Lay the hollow shades to rest.", Objectives = {
			{ Type = "Kill", Mob = "shade", Count = 10, Text = "Lay hollow shades to rest in the Shade Meadow" },
			{ Type = "Interact", Object = "Urn", Prompt = "Open", Name = "Memory Urn", Positions = { v(-104, 232), v(-58, 272), v(-48, 222) }, Text = "Open the memory urns" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 320, GoldScale = true, Item = { Rarity = "Magic", Slot = "Boots" } },
})

q("m3_ferry", {
	Act = 3, Order = 3, Level = 29, MinLevel = 29, Requires = { "m3_undertow" },
	Name = "The Priest Who Remembered",
	Summary = "The shade Kleon still remembers the rite that calls Maren from the river. Escort him to the Temple of the Pale Queen.",
	Recap = "I escorted the shade Kleon from the ferry to the Pale Queen's temple. At its well he spoke the rite, and the river gave up a name: Maren.",
	Steps = {
		{ Text = "Escort Kleon to the temple.", Objectives = {
			{ Type = "Escort", Npc = "Kleon", Path = { v(140, -30), v(60, -80), v(-40, -120), v(-106, -128) }, Ambush = { [2] = { "erinyes", "keres" }, [3] = { "shade", "erinyes" } },
				Text = "Escort Kleon to the Temple of the Pale Queen",
				Say = { "The rite. The rite. Salt, a name, and a promise to remember.", "The furies smell what I carry. Keep them off me!", "The temple. I remember the temple." } },
		} },
		{ Text = "Speak the rite at the well.", Objectives = {
			{ Type = "Interact", Object = "Shrine", Prompt = "Speak the rite", Name = "Temple Well", Position = v(-124, -112), Text = "Speak the rite at the temple well" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 340, GoldScale = true, Essence = 30 },
})

q("m3_furies", {
	Act = 3, Order = 4, Level = 31, MinLevel = 31, Requires = { "m3_ferry" },
	Name = "The Furies' Testimony",
	Summary = "The furies hunt the wrong souls now. Ground them, then tell Makaria what they confessed.",
	Recap = "The furies confessed that a shadow gave them their orders, in Pluto's voice. I told Makaria what I believed.",
	Steps = {
		{ Text = "Ground the furies.", Objectives = {
			{ Type = "Kill", Mob = "erinyes", Count = 8, Text = "Ground erinyes on the Furies' Rise" },
		} },
		{ Text = "Bring their testimony to Makaria.", Objectives = {
			{ Type = "Choice", Npc = "Makaria", Key = "pluto", Text = "Tell Makaria what the furies said",
				Lines = {
					"They talked? Furies never talk. What did they say?",
					"...His voice. But not his words. My father never wanted anyone hunted.",
				},
				Options = {
					{ Id = "save", Text = "Then something is wearing him. We can still save him.", Lines = { "Yes. Yes. Then break whatever is wearing him, and give me back my father." } },
					{ Id = "end", Text = "Then he may be too far gone. I'll do what I must.", Lines = { "I am the goddess of the gentle death, ember. If it comes to that... make it gentle." } },
				} },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 360, GoldScale = true, Runes = { { Id = "Leech", Count = 1 } } },
})

q("m3_unlit_king", {
	Act = 3, Order = 5, Level = 34, MinLevel = 33, Requires = { "m3_furies" },
	Name = "The Unlit King",
	SetFlag = "story_maren",
	Summary = "Pluto stands in the fields, and his shadow gives the orders. Break the dark's hold on the king of the dead.",
	Recap = "I fought Pluto, the Unlit King. When his shadow broke, the king remembered his daughter, and Maren rose out of Lethe, the sea again.",
	Steps = {
		{ Text = "Face the Unlit King.", Objectives = {
			{ Type = "StoryBoss", Boss = "pluto", Text = "Defeat Pluto, the Unlit King" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 450, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 50, Lore = "codex_unlit_king" },
})

-- ACT IV · THE SHATTERED THRONE (the Shattered Heights, 35-45) --------------------------------------

q("m4_waygate", {
	Act = 4, Order = 1, Level = 35, MinLevel = 35, Requires = { "m3_unlit_king" }, Scene = "act4",
	Name = "Home Through the Waygate",
	Summary = "Pluto said it came from above as much as below: the Shattering began on Olympus. Step through the Waygate in Helios' Rest.",
	Recap = "Through the Waygate I came to the Shattered Heights. Hestia, the last god at the hearth, welcomed me home.",
	Steps = {
		{ Text = "Reach Hestia's Hearth.", Objectives = {
			{ Type = "Explore", Zone = "Olympus", Position = v(-300, 262), Radius = 40, Text = "Reach Hestia's Hearth (the Waygate in Helios' Rest)" },
		} },
		{ Text = "Speak with Hestia.", Objectives = {
			{ Type = "Talk", Npc = "Hestia", Text = "Speak with Hestia",
				Lines = {
					"You found the way. Of course you did: every ember remembers its hearth.",
					"I was tending the fire when the floor of the great hall split. The others ran toward it. I stayed with the flame.",
					"Go and look at the scars, ember. Tell me what you see. I have not had the courage.",
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 420, GoldScale = true },
})

q("m4_scars", {
	Act = 4, Order = 2, Level = 37, MinLevel = 37, Requires = { "m4_waygate" },
	Name = "Scars of the Shattering",
	TurnIn = "Hestia",
	Summary = "The bronze guards of the Colonnade still fight a battle that ended. Get past them and read the scars in the stone.",
	Recap = "In the Broken Colonnade the scars of the Shattering ran upward, not down. Whatever broke the gods came up from under Olympus.",
	Complete = {
		"Upward. The cracks run upward. So it was not thrown at us from the sky.",
		"It came from under the mountain. From under everything. ...I think I always knew.",
	},
	Steps = {
		{ Text = "Read the scars.", Objectives = {
			{ Type = "Kill", Mob = "bronze_hoplite", Count = 10, Text = "Stop bronze hoplites in the Broken Colonnade" },
			{ Type = "Interact", Object = "Seal", Prompt = "Read", Name = "Scarred Stone", Positions = { v(-372, -62), v(-332, -112), v(-404, -118) }, Text = "Read the scars in the stone" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 460, GoldScale = true, Item = { Rarity = "Rare", Slot = "Chest" } },
})

q("m4_feathers", {
	Act = 4, Order = 3, Level = 40, MinLevel = 39, Requires = { "m4_scars" },
	Name = "Feathers of Wax and Night",
	Summary = "The harpies nest in black feathers that are not their own. Take them: they belong to someone who flew too high.",
	Recap = "The harpies' nests were lined with black feathers stuck with wax. Icarus had flown here after the Shattering, at something no one else could see.",
	Steps = {
		{ Text = "Strip the Harpy Eyrie.", Objectives = {
			{ Type = "Kill", Mob = "harpy", Count = 10, Text = "Slay harpies at the Harpy Eyrie" },
			{ Type = "Collect", Item = "Black Feather", Mob = "harpy", Chance = 0.5, Count = 5, Text = "Take black, wax-stuck feathers" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 480, GoldScale = true, Essence = 35 },
})

q("m4_hearth", {
	Act = 4, Order = 4, Level = 42, MinLevel = 42, Requires = { "m4_feathers" },
	Name = "The Hearth Must Burn",
	Summary = "Shadows crawl up the Terrace of Iris toward the hearth. Hold the terrace while Hestia feeds the flame.",
	Recap = "Shadows climbed the Terrace of Iris toward Hestia's flame. I held them back until the hearth burned high enough to blind them.",
	Steps = {
		{ Text = "Hold the Terrace of Iris.", Objectives = {
			{ Type = "Defend", Position = v(0, 90), Radius = 20, Count = 50, Every = 10, PerWave = 3, Waves = { "nemean_cub", "bronze_hoplite", "harpy" }, Text = "Hold the Terrace of Iris (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 500, GoldScale = true, Runes = { { Id = "Fury", Count = 1 } } },
})

q("m4_icarus", {
	Act = 4, Order = 5, Level = 44, MinLevel = 43, Requires = { "m4_hearth" },
	Name = "Icarus Falling",
	SetFlag = "story_liora",
	Summary = "Icarus saw the thing that broke the gods, and flew at it. The dark kept him. Bring him down, and free the light he swallowed.",
	Recap = "I brought Icarus down. In his wings was Liora's light, and in the throne room's scar, a single carved word: EREBUS.",
	Steps = {
		{ Text = "Bring Icarus down.", Objectives = {
			{ Type = "StoryBoss", Boss = "icarus", Text = "Defeat Icarus, Who Flew at the Black Sun" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 600, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 60, Lore = "codex_black_sun" },
})

-- ACT V · THE LONG NIGHT (the Drowned Glacier, 45-55) -----------------------------------------------

q("m5_night", {
	Act = 5, Order = 1, Level = 45, MinLevel = 45, Requires = { "m4_icarus" }, Scene = "act5",
	Name = "A Year Without Dawn",
	Summary = "Liora sees a fjord in the north where morning has not come for a year. Take the Waygate to Ravenhold and find the völva Gróa.",
	Recap = "In Ravenhold, where the sun had not risen for a year, the seeress Gróa told me of a mouth that eats the mornings.",
	Steps = {
		{ Text = "Reach Ravenhold.", Objectives = {
			{ Type = "Explore", Zone = "Frostveil", Position = v(-285, 250), Radius = 40, Text = "Reach Ravenhold in Frostveil" },
		} },
		{ Text = "Find Gróa.", Objectives = {
			{ Type = "Talk", Npc = "Groa", Text = "Speak with Gróa",
				Lines = {
					"A spark, walking. The bones said you would come. They did not say you would be so short.",
					"A year ago the sun rose late. Then later. Then not at all. Something out there is eating the mornings.",
					"Skadi went to hunt it. The huntress. She has not come back.",
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 560, GoldScale = true },
})

q("m5_tracks", {
	Act = 5, Order = 2, Level = 47, MinLevel = 47, Requires = { "m5_night" },
	Name = "Tracks in the Rimewood",
	TurnIn = "Groa",
	Summary = "Skadi's broken arrows mark her trail through the Wolfden. Follow them past the rimewolves.",
	Recap = "Skadi's broken arrows led through the Wolfden. Every one pointed the same way: toward a hunger as big as the north.",
	Complete = {
		"Her arrows. Broken, every one, on something that did not bleed.",
		"She is alive. Huntresses leave trails on purpose. She wants to be followed.",
	},
	Steps = {
		{ Text = "Follow Skadi's trail.", Objectives = {
			{ Type = "Kill", Mob = "rimewolf", Count = 10, Text = "Slay rimewolves in the Wolfden" },
			{ Type = "Interact", Object = "Item", Prompt = "Take", Name = "Broken Arrow", Positions = { v(190, 232), v(242, 268), v(222, 214) }, Text = "Find Skadi's broken arrows" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 600, GoldScale = true, Item = { Rarity = "Rare", Slot = "Helm" } },
})

q("m5_skald", {
	Act = 5, Order = 3, Level = 49, MinLevel = 49, Requires = { "m5_tracks" },
	Name = "The Skald's Road",
	Summary = "The skald Eyvind knows the old song that names the Wendigo. Get him to the Draugr Barrows, where the song was first sung.",
	Recap = "I walked the skald Eyvind to the Draugr Barrows, where he sang the song that names the Wendigo: hunger that learned to walk.",
	Steps = {
		{ Text = "Escort Eyvind to the barrows.", Objectives = {
			{ Type = "Escort", Npc = "Eyvind", Path = { v(50, -60), v(-60, -120), v(-180, -170), v(-262, -190) }, Ambush = { [2] = { "draugr", "frost_wraith" }, [3] = { "draugr", "valkyrie" } },
				Text = "Escort Eyvind to the Draugr Barrows",
				Say = { "There is a song older than the barrows. It has a name in it.", "The dead are listening! Sing louder, they say. I am singing as loud as I can!", "Here. The song was first sung here. Stand back." } },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 640, GoldScale = true, Essence = 40 },
})

q("m5_hunger", {
	Act = 5, Order = 4, Level = 52, MinLevel = 51, Requires = { "m5_skald" },
	Name = "Hunger Has a Name",
	Summary = "The song was heard. The Wendigo's servants are coming for whoever sang it. Hold Skald's Crossing.",
	Recap = "The Wendigo heard its name and sent the drowned and the dead after us. I held Skald's Crossing until the fires burned again.",
	Steps = {
		{ Text = "Hold Skald's Crossing.", Objectives = {
			{ Type = "Defend", Position = v(60, -40), Radius = 20, Count = 50, Every = 10, PerWave = 3, Waves = { "draugr", "frost_wraith", "valkyrie" }, Text = "Hold Skald's Crossing (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 680, GoldScale = true, Runes = { { Id = "Frost", Count = 1 } } },
})

q("m5_wendigo", {
	Act = 5, Order = 5, Level = 54, MinLevel = 53, Requires = { "m5_hunger" },
	Name = "The Starving Frost",
	SetFlag = "story_skadi",
	Summary = "The Wendigo comes to feed. End the long night, and find Skadi.",
	Recap = "I ended the Wendigo, the Starving Frost. Skadi walked out of the snow behind it, and over Frostveil the sun came up for the first time in a year.",
	Steps = {
		{ Text = "End the long night.", Objectives = {
			{ Type = "StoryBoss", Boss = "wendigo", Text = "Defeat the Wendigo, the Starving Frost" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 780, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 70, Lore = "codex_long_night" },
})

-- ACT VI · THE THREAD AND THE MAZE (the Sunken Labyrinth, 55-65) ------------------------------------

q("m6_salt", {
	Act = 6, Order = 1, Level = 55, MinLevel = 55, Requires = { "m5_wendigo" }, Scene = "act6",
	Name = "Salt and Stone",
	Summary = "Skadi tracked the dark's road south over the sea, into drowned Knossos. Take the Waygate to Amnisos and find the ghost Asterion.",
	Recap = "In drowned Amnisos I met Asterion, the gentle ghost of the Minotaur. His sister Ariadne's thread was running through the maze again, leading down.",
	Steps = {
		{ Text = "Reach Amnisos.", Objectives = {
			{ Type = "Explore", Zone = "Labyrinth", Position = v(-295, 255), Radius = 40, Text = "Reach Amnisos in the Sunken Labyrinth" },
		} },
		{ Text = "Find Asterion.", Objectives = {
			{ Type = "Talk", Npc = "Asterion", Text = "Speak with Asterion",
				Lines = {
					"Do not run. I know what I look like. I was the monster of this maze, once.",
					"My sister Ariadne gave a hero a thread to find his way out. Now her thread runs through the halls again.",
					"But it does not lead out, little ember. It leads down. Someone is using her.",
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 760, GoldScale = true },
})

q("m6_thread", {
	Act = 6, Order = 2, Level = 57, MinLevel = 57, Requires = { "m6_salt" },
	Name = "The Drowned Thread",
	TurnIn = "Asterion",
	Summary = "Ariadne's thread is wound on spools across the marsh and the Serpent Stair. Gather them before the serpents do.",
	Recap = "I gathered the spools of Ariadne's thread from the marsh and the Serpent Stair. The thread had been spun backwards, into a door.",
	Complete = {
		"Feel it. The twist is wrong. Her thread always ran sunwise. This runs the other way.",
		"It is not a path. It is a stitch. Someone sewed a door with my sister's thread, right in the heart of the maze.",
	},
	Steps = {
		{ Text = "Gather the thread.", Objectives = {
			{ Type = "Interact", Object = "Item", Prompt = "Take", Name = "Thread Spool", Positions = { v(-122, 262), v(-84, 312), v(142, 280), v(182, 302) }, Text = "Gather spools of Ariadne's thread" },
			{ Type = "Kill", Mob = "python_spawn", Count = 8, Text = "Slay python spawn on the Serpent Stair" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 800, GoldScale = true, Item = { Rarity = "Rare", Slot = "Amulet" } },
})

q("m6_shoals", {
	Act = 6, Order = 3, Level = 59, MinLevel = 59, Requires = { "m6_thread" },
	Name = "Song of the Shoals",
	Summary = "The sirens sing a song that pulls the thread tighter. Silence them, then tell Asterion what you will do with the door.",
	Recap = "I silenced the sirens of the shoals. Asterion asked what I would do with the door at the maze's heart, and I told him.",
	Steps = {
		{ Text = "Silence the sirens.", Objectives = {
			{ Type = "Kill", Mob = "siren", Count = 10, Text = "Silence sirens in the Siren Shoals" },
		} },
		{ Text = "Decide with Asterion.", Objectives = {
			{ Type = "Choice", Npc = "Asterion", Key = "door", Text = "Tell Asterion what you will do",
				Lines = {
					"The song has stopped. Good. Now the hard question.",
					"The door at the heart of the maze. My sister is bound into it. Cut the thread and she is free, but the door is still a door.",
				},
				Options = {
					{ Id = "seal", Text = "Free her, then seal the door behind us.", Lines = { "A careful answer. My sister would like you." } },
					{ Id = "follow", Text = "Free her, and follow the door down.", Lines = { "A brave answer. My sister would worry about you. So will I." } },
				} },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 840, GoldScale = true, Essence = 45 },
})

q("m6_maze", {
	Act = 6, Order = 4, Level = 61, MinLevel = 61, Requires = { "m6_shoals" },
	Name = "The Broken Maze",
	Summary = "The maze's guardians gather at the Maze Gate. Break through to the Heart of the Maze, then hold the gate open.",
	Recap = "I walked into the Heart of the Maze, then held the Maze Gate against its horned guardians so the way back stayed open.",
	Steps = {
		{ Text = "Reach the Heart of the Maze.", Objectives = {
			{ Type = "Enter", Region = "HeartOfTheMaze", Text = "Enter the Heart of the Maze" },
		} },
		{ Text = "Hold the Maze Gate.", Objectives = {
			{ Type = "Defend", Position = v(25, 130), Radius = 20, Count = 55, Every = 11, PerWave = 3, Waves = { "minotaur_calf", "empusa" }, Text = "Hold the Maze Gate (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 880, GoldScale = true, Runes = { { Id = "Storm", Count = 1 } } },
})

q("m6_mask", {
	Act = 6, Order = 5, Level = 63, MinLevel = 62, Requires = { "m6_maze" },
	Name = "Mask of Want",
	SetFlag = "story_ariadne",
	Summary = "Aphrodite guards the stitched door, wearing want like a mask. Break the mask and cut Ariadne free.",
	Recap = "At the heart of the maze I broke Aphrodite's mask of want and cut Ariadne's thread. She came free, and the stitched door frayed shut.",
	Steps = {
		{ Text = "Break the mask.", Objectives = {
			{ Type = "StoryBoss", Boss = "aphrodite", Text = "Defeat Aphrodite, Mask of Want" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 980, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 80, Lore = "codex_thread" },
})

-- ACT VII · THE LEDGER OF ASH (the Burning Marches, 65-75) ------------------------------------------

q("m7_fire", {
	Act = 7, Order = 1, Level = 65, MinLevel = 65, Requires = { "m6_mask" }, Scene = "act7",
	Name = "Down Through the Fire",
	Summary = "The door led into Hell. Ariadne says the road up through the fire was rented, not stolen. Find Virgil in Cinderwatch.",
	Recap = "In Cinderwatch the poet Virgil told me Hell keeps accounts. If someone rented a road up through the fire to break the gods, it was written down.",
	Steps = {
		{ Text = "Reach Cinderwatch.", Objectives = {
			{ Type = "Explore", Zone = "Gehenna", Position = v(-295, 255), Radius = 40, Text = "Reach Cinderwatch in the Burning Marches" },
		} },
		{ Text = "Speak with Virgil.", Objectives = {
			{ Type = "Choice", Npc = "Virgil", Key = "hell", Text = "Speak with Virgil",
				Lines = {
					"An ember, walking in Hell on purpose. I have guided poets with less sense.",
					"Hell sells roads, Godforged. Up, down, sideways. Every sale is written in the Ledger, by the Infernal Scribe.",
					"Before we go looking: why are you really here?",
				},
				Options = {
					{ Id = "justice", Text = "To find who broke the gods, and make them answer.", Lines = { "Justice. A good engine. Mind it does not overheat down here." } },
					{ Id = "home", Text = "To bring every god home.", Lines = { "Mercy. The rarest metal in Hell. Keep it close." } },
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 980, GoldScale = true },
})

q("m7_titans", {
	Act = 7, Order = 2, Level = 67, MinLevel = 67, Requires = { "m7_fire" },
	Name = "The Chained Titans",
	Summary = "Among the Chained Titans one prisoner still hammers at his chains: a god. Clear his jailers and break the chains.",
	Recap = "Among the Chained Titans I broke the chains of Bront, the thunder-smith. Hell had kept him under a forge, making locks.",
	Steps = {
		{ Text = "Reach the prisoner.", Objectives = {
			{ Type = "Kill", Mob = "hellspawn", Count = 10, Text = "Slay hellspawn among the Chained Titans" },
		} },
		{ Text = "Break the chains.", SetFlag = "story_bront", Objectives = {
			{ Type = "Interact", Object = "Seal", Prompt = "Break", Name = "Brass Chain", Positions = { v(150, 290), v(192, 312), v(170, 268) }, Text = "Break the brass chains" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 1020, GoldScale = true, Item = { Rarity = "Rare", Slot = "Weapon" } },
})

q("m7_thunder", {
	Act = 7, Order = 3, Level = 69, MinLevel = 69, Requires = { "m7_titans" },
	Name = "Thunder Unbound",
	Summary = "Bront wants to repay Hell properly. Speak with him in Cinderwatch, then hold the Brimstone Causeway while he works.",
	Recap = "Bront hammered a key for the Scribe's archive while I held the Brimstone Causeway against the imps.",
	Steps = {
		{ Text = "Speak with Bront.", Objectives = {
			{ Type = "Talk", Npc = "StoryBront", Text = "Speak with Bront in Cinderwatch",
				Lines = {
					"FREE HANDS! Ha! Ember, do you know what Hell had me making under that forge? Locks.",
					"Every lock in the Scribe's archive. I know every one of them. I can make a key.",
					"Keep the little devils off the causeway while I work. Hitting things is good for you.",
				} },
		} },
		{ Text = "Hold the Brimstone Causeway.", Objectives = {
			{ Type = "Defend", Position = v(-20, 150), Radius = 20, Count = 55, Every = 11, PerWave = 3, Waves = { "imp", "gallu", "hellspawn" }, Text = "Hold the Brimstone Causeway (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 1060, GoldScale = true, Essence = 50 },
})

q("m7_pages", {
	Act = 7, Order = 4, Level = 71, MinLevel = 71, Requires = { "m7_thunder" },
	Name = "Pages Torn From Hell",
	Summary = "The abishai of the roost tore pages from the Ledger to hide the sale. Take them back.",
	Recap = "The abishai had torn pages from the Ledger. On them: a road up through the fire, sold for 'payment in gods'.",
	Steps = {
		{ Text = "Take the pages back.", Objectives = {
			{ Type = "Kill", Mob = "abishai", Count = 10, Text = "Slay abishai at the Abishai Roost" },
			{ Type = "Collect", Item = "Ledger Page", Mob = "abishai", Chance = 0.5, Count = 5, Text = "Take back the torn Ledger pages" },
		} },
	},
	Rewards = { XpPct = 0.55, Gold = 1100, GoldScale = true, Runes = { { Id = "Ember", Count = 1 } } },
})

q("m7_scribe", {
	Act = 7, Order = 5, Level = 74, MinLevel = 73, Requires = { "m7_pages" },
	Name = "The Infernal Scribe",
	Summary = "Titivillus keeps the Ledger on the Field of Ten Thrones. Take the book from him and read the buyer's name.",
	Recap = "I took the Ledger from Titivillus, the Infernal Scribe. The buyer's name had been burned black, but the trail led on to the Throne of Sin.",
	Steps = {
		{ Text = "Take the Ledger.", Objectives = {
			{ Type = "StoryBoss", Boss = "scribe", Text = "Defeat Titivillus, the Infernal Scribe" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 1200, GoldScale = true, Item = { MinRarity = "Rare" }, Essence = 90, Lore = "codex_ledger" },
})

-- ACT VIII · THE UNLIT (Pandemonium, 75-80, and home) ----------------------------------------------

q("m8_city", {
	Act = 8, Order = 1, Level = 75, MinLevel = 75, Requires = { "m7_scribe" }, Scene = "act8",
	Name = "City of the Fallen",
	Summary = "The Ledger's trail leads up the stair into Pandemonium. Find Beatrice in Penitent's Haven.",
	Recap = "In Penitent's Haven Beatrice told me the last god of the Pantheon was held in the Court of the Fallen: Night herself.",
	Steps = {
		{ Text = "Reach Penitent's Haven.", Objectives = {
			{ Type = "Explore", Zone = "Pandemonium", Position = v(-295, 255), Radius = 40, Text = "Reach Penitent's Haven in Pandemonium" },
		} },
		{ Text = "Speak with Beatrice.", Objectives = {
			{ Type = "Talk", Npc = "Beatrice", Text = "Speak with Beatrice",
				Lines = {
					"You carry seven gods' light on your back, ember. It shows. Even here.",
					"The last of your Pantheon is held in the Court of the Fallen, behind three seals. Nyx. Night herself.",
					"Be careful. Night has a brother. And he has been waiting for you longer than you have been alive.",
				} },
		} },
	},
	Rewards = { XpPct = 0.4, Gold = 1200, GoldScale = true },
})

q("m8_sister", {
	Act = 8, Order = 2, Level = 76, MinLevel = 76, Requires = { "m8_city" },
	Name = "Night's Sister",
	TurnIn = "StoryNyx",
	SetFlag = "story_nyx",
	Summary = "Break the three seals in the Court of the Fallen and free Nyx.",
	Recap = "I broke the seals in the Court of the Fallen and freed Nyx. She named the dark at last: Erebus, her brother, the Unlit.",
	Complete = {
		"Free. Thank you, little ember. Now listen, because I will only say his name once.",
		"Erebus. My brother. The dark under everything, before light, before me. He broke the Pantheon to open a way up.",
		"He wants the last ember. You. And the hearth you were born from.",
	},
	Steps = {
		{ Text = "Break the seals.", SetFlag = "story_nyx", Objectives = {
			{ Type = "Interact", Object = "Seal", Prompt = "Break", Name = "Seal of the Fallen", Positions = { v(-46, -44), v(46, -44), v(0, 54) }, Text = "Break the seals in the Court of the Fallen" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 1250, GoldScale = true, Item = { Rarity = "Rare", Slot = "Ring" } },
})

q("m8_herald", {
	Act = 8, Order = 3, Level = 78, MinLevel = 77, Requires = { "m8_sister" },
	Name = "Herald of the Unlit",
	Summary = "Astaroth speaks for Erebus in the Court of the Fallen. Silence the herald.",
	Recap = "I silenced Astaroth, Herald of the Unlit. With his last breath he laughed: 'You will carry the light right to my master's door.'",
	Steps = {
		{ Text = "Silence the herald.", Objectives = {
			{ Type = "StoryBoss", Boss = "herald", Text = "Defeat Astaroth, Herald of the Unlit" },
		} },
	},
	Rewards = { XpPct = 0.75, Gold = 1350, GoldScale = true, Item = { MinRarity = "Legendary" }, Essence = 100 },
})

q("m8_flame", {
	Act = 8, Order = 4, Level = 79, MinLevel = 79, Requires = { "m8_herald" },
	Name = "The Pantheon Flame",
	Summary = "Every shard is home but one: the hearth. Return to Olympus, wake the Pantheon Flame, and hold the terrace when the dark comes for it.",
	Recap = "On Olympus I woke the Pantheon Flame with every god's light, and held the Terrace of Iris when the dark came up the mountain to snuff it.",
	Steps = {
		{ Text = "Return to Hestia's Hearth.", Objectives = {
			{ Type = "Explore", Zone = "Olympus", Position = v(-300, 262), Radius = 40, Text = "Return to Hestia's Hearth" },
		} },
		{ Text = "Wake the Pantheon Flame.", Objectives = {
			{ Type = "Interact", Zone = "Olympus", Object = "Altar", Prompt = "Wake", Name = "The Pantheon Flame", Position = v(-326, 232), Text = "Wake the Pantheon Flame at the hearth" },
		} },
		{ Text = "Hold the terrace.", Objectives = {
			{ Type = "Defend", Zone = "Olympus", Position = v(0, 90), Radius = 20, Count = 60, Every = 10, PerWave = 4, Waves = { "shade", "lemure", "chthonic_spirit" }, Text = "Hold the Terrace of Iris against the Unlit (seconds)" },
		} },
	},
	Rewards = { XpPct = 0.6, Gold = 1400, GoldScale = true, Essence = 80 },
})

q("m8_unlit", {
	Act = 8, Order = 5, Level = 80, MinLevel = 80, Requires = { "m8_flame" },
	Name = "Into the Unlit",
	Summary = "Melinoë walks the border of the dark in Helios' Rest. She knows the way down to the Halls of Erebus.",
	Recap = "Melinoë showed me the way down. Erebus spoke for the first time, and invited me into his Halls. I will not go alone.",
	Steps = {
		{ Text = "Find Melinoë in Helios' Rest.", Objectives = {
			{ Type = "Choice", Zone = "Outskirts", Npc = "UmbralVendor", Key = "unlit", Text = "Speak with Melinoë in Helios' Rest",
				Lines = {
					"You did it. Every god is home, and the hearth burns whole. I can feel him shaking, all the way down.",
					"I am his daughter's daughter, ember: half of me is his. I know the way into his Halls.",
					"Will you go down?",
				},
				Options = {
					{ Id = "together", Text = "Yes. With everyone I can bring.", Lines = { "Good. Nobody comes back from Erebus alone." } },
					{ Id = "now", Text = "Yes. Now.", Lines = { "Brave. Too brave. Bring friends anyway." } },
				} },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 1600, GoldScale = true, Item = { MinRarity = "Legendary" }, Essence = 150, Lore = "codex_unlit" },
})

-- ACT IX · THE REKINDLING (epilogue, 80; wave 9, stream A) --------------------------------------------
-- Opens after Act VIII; its first quest waits on a Halls of Erebus clear (the RaidClears tally, so a hero who
-- already cleared the raid before this act existed goes straight on).

q("m9_halls", {
	Act = 9, Order = 1, Level = 80, MinLevel = 80, Requires = { "m8_unlit" },
	Name = "The Halls of Erebus",
	Summary = "Melinoë showed you the way down. Gather a raid, descend into the Halls of Erebus and break the Unlit on his own throne.",
	Recap = "We went down into the Halls of Erebus together, and broke the Unlit on his own throne. The dark let go of the sky.",
	Steps = {
		{ Text = "Break Erebus in his Halls.", Objectives = {
			{ Type = "Tally", Stat = "RaidClears", Count = 1, Ever = true, Text = "Clear the Halls of Erebus with a raid group (ask Melinoë, or the Dungeon Finder)" },
		} },
	},
	Rewards = { XpPct = 0.5, Gold = 1800, GoldScale = true, Essence = 150 },
})

q("m9_ashes", {
	Act = 9, Order = 2, Level = 80, MinLevel = 80, Requires = { "m9_halls" }, Scene = "act9",
	Name = "What the Dark Left",
	Summary = "Erebus is broken. Return to Helios' Rest, where it began, and hear what the Oracle saw when the dark let go.",
	Recap = "The Oracle told me the embers Erebus held longest had gone cold. Someone has to carry the Pantheon Flame to every god it saved.",
	Steps = {
		{ Text = "Return to Helios' Rest.", Objectives = {
			{ Type = "Explore", Zone = "Outskirts", Position = v(-300, 250), Radius = 40, Text = "Return to Helios' Rest" },
		} },
		{ Text = "Speak with the Oracle.", Objectives = {
			{ Type = "Talk", Zone = "Outskirts", Npc = "Oracle", Text = "Speak with the Oracle",
				Lines = {
					"I felt it when he broke. Every candle in Helios' Rest stood up straight at once. The children cheered and did not know why.",
					"But the gods he held longest came back cold, ember. Tamamo cannot find her foxfire. Skadi's winter will not end. Their embers need fire from the hearth.",
					"Carry the Pantheon Flame to them. One spark each. Then we will see what is left of the dark.",
				} },
		} },
	},
	Rewards = { XpPct = 0.35, Gold = 1500, GoldScale = true, Essence = 80, Lore = "codex_after" },
})

q("m9_sparks", {
	Act = 9, Order = 3, Level = 80, MinLevel = 80, Requires = { "m9_ashes" },
	Name = "Sparks of the Hearth",
	Summary = "Carry a spark of the Pantheon Flame to the gods whose embers went cold: Tamamo in Yomi, Maren in Asphodel, Skadi in Frostveil and Ariadne in the Labyrinth.",
	Recap = "I carried sparks of the Pantheon Flame to Tamamo, Maren, Skadi and Ariadne. Each fire caught. Each god felt the same thing: something left behind, out in the dunes.",
	Steps = {
		{ Text = "Carry the sparks.", Objectives = {
			{ Type = "Deliver", Zone = "Yomi", Npc = "StoryTamamo", Item = "Spark of the Pantheon Flame", Text = "Bring a spark to Tamamo in Yomi",
				Lines = { "Oh. Oh, there it is. My foxfire. I thought I had lost the colour of it forever.", "Nine tails' worth of thanks, little ember. ...Did you feel that? Something in the west is still cold." } },
			{ Type = "Deliver", Zone = "Asphodel", Npc = "StoryMaren", Item = "Spark of the Pantheon Flame", Text = "Bring a spark to Maren in Asphodel",
				Lines = { "The asphodel is opening. Look. White, all the way to the river. It has been grey so long I forgot.", "Something is wrong in the Outskirts, though. A cold place where the first ember fell." } },
			{ Type = "Deliver", Zone = "Frostveil", Npc = "StorySkadi", Item = "Spark of the Pantheon Flame", Text = "Bring a spark to Skadi in Frostveil",
				Lines = { "Ha! Feel it melt! The first thaw in a year. Ravenhold will be insufferable.", "Hunt carefully, ember. My hounds smell the dark still, in the sand of your first home." } },
			{ Type = "Deliver", Zone = "Labyrinth", Npc = "StoryAriadne", Item = "Spark of the Pantheon Flame", Text = "Bring a spark to Ariadne in the Labyrinth",
				Lines = { "My thread is glowing again. Every turning of the maze, lit end to end.", "Follow it back, ember. It ends where you began: the Dune Fringe. Something waits there." } },
		} },
	},
	Rewards = { XpPct = 0.45, Gold = 1700, GoldScale = true, Essence = 120, Item = { MinRarity = "Rare" } },
})

q("m9_remnant", {
	Act = 9, Order = 4, Level = 80, MinLevel = 80, Requires = { "m9_sparks" },
	Name = "Where It Began",
	Summary = "Every god felt the same cold place: the Dune Fringe, where the first Unlit rose against you. Put out the last of Erebus's shadow.",
	Recap = "In the Dune Fringe, where I first stood up, the last shadow of Erebus rose to meet me. I put it out.",
	Steps = {
		{ Text = "Return to the Dune Fringe.", Objectives = {
			{ Type = "Explore", Zone = "Outskirts", Position = v(-55, 245), Radius = 30, Text = "Return to the dunes where the first Unlit rose" },
		} },
		{ Text = "Put out the last shadow.", Scene = "remnant_rise", SceneDelay = 1.5, Objectives = {
			{ Type = "StoryBoss", Boss = "unlit_remnant", RaiseAfter = 4.4, Text = "Defeat the Unlit Remnant" },
		} },
	},
	Rewards = { XpPct = 0.7, Gold = 2000, GoldScale = true, Essence = 150, Item = { MinRarity = "Legendary" } },
})

q("m9_rekindling", {
	Act = 9, Order = 5, Level = 80, MinLevel = 80, Requires = { "m9_remnant" },
	Name = "The Rekindling",
	Summary = "The dark is out. Return to Hestia's Hearth on Olympus, where every god of the Pantheon waits to light the flame together.",
	Recap = "At Hestia's Hearth the whole Pantheon lit the flame together. It burns again. And far below, something older than Erebus has started knocking.",
	Steps = {
		{ Text = "Return to Hestia's Hearth.", Objectives = {
			{ Type = "Explore", Zone = "Olympus", Position = v(-300, 262), Radius = 40, Text = "Return to Hestia's Hearth on Olympus" },
		} },
		{ Text = "Light the flame with Hestia.", Objectives = {
			{ Type = "Choice", Zone = "Olympus", Npc = "Hestia", Key = "rekindling", Text = "Light the Pantheon Flame with Hestia",
				Lines = {
					"There you are. Every god you freed is here, ember, or as near as gods ever get to being in one place.",
					"The flame is yours to light. It was always going to be. What will you say to them?",
				},
				Options = {
					{ Id = "together", Text = "\"We light it together.\"", Lines = { "Together, then. That is how a hearth is meant to burn." } },
					{ Id = "home", Text = "\"Welcome home.\"", Lines = { "Home. Yes. I had forgotten the word tasted like this." } },
				} },
		} },
	},
	Rewards = { XpPct = 0.6, Gold = 2500, GoldScale = true, Item = { MinRarity = "Legendary" }, Essence = 200, Lore = "codex_rekindling" },
})

Story.Quests = quests

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local ordered: { any } = {}
for id, def in quests do
	def.Id = id
	table.insert(ordered, def)
end
table.sort(ordered, function(a, b)
	if a.Act ~= b.Act then
		return a.Act < b.Act
	end
	return a.Order < b.Order
end)
for i, def in ordered do
	def.Index = i
	local act = Story.Acts[def.Act]
	act.Quests = act.Quests or {}
	table.insert(act.Quests, def.Id)
end
for _, act in Story.Acts do
	act.Last = act.Quests[#act.Quests]
	act.First = act.Quests[1]
end

function Story.Act(n: any): any
	return if type(n) == "number" then Story.Acts[n] else nil
end

function Story.ActOf(questId: any): number?
	local def = type(questId) == "string" and quests[questId]
	return if def then def.Act else nil
end

function Story.Ordered(): { any }
	return ordered
end

-- The first main quest not in `done` (a set of quest ids), or nil when the story is finished.
function Story.Next(done: { [string]: any }): any
	for _, def in ordered do
		if done[def.Id] ~= true then
			return def
		end
	end
	return nil
end

function Story.Speaker(id: any): any
	return if type(id) == "string" then Story.Speakers[id] else nil
end

return Story
