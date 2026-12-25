-- Pantheon Online quests (roblox/ONLINE.md "Overhaul: the Godforged" / Content): the zone story chains and the daily
-- bounties. Pure data plus small pure helpers, shared: the server's QuestService runs them, the client's QuestUi and
-- DialogUi only display what the server sends (texts come from here so the remote payloads stay small).
--
--   Quests.Defs[id] = {
--     Id, Kind = "Story" | "Bounty", Zone, Order (story order in its chain), Name, Level (recommended),
--     MinLevel?, Requires = { questId }?, Giver = npcId?, TurnIn = npcId? (nil: completes the moment it's done),
--     Summary, Offer = { lines }, Progress = { lines }?, Complete = { lines },
--     Steps = { { Text, Objectives = { Objective } } },        steps run in order; a step's objectives run together
--     Rewards = { Xp?, XpPct? (of XpToNext at the hero's level), Gold?, GoldScale? (x Leveling.Power(level)),
--                 Item = { Rarity?, MinRarity?, Slot? }?, Echo = { abilityId pool }?, Runes = { { Id, Count } }?,
--                 Essence? },
--   }
--   Objective = { Type, Text, Count? (default 1), ... } by Type:
--     Kill        Mob? (MobId attribute), Camp? (Camp attribute)  -- either or both
--     KillElite   Mob?, Camp?                                      -- elite (Elite attribute) only
--     KillBoss    Boss? (WorldBoss attribute) or Mob?
--     Collect     Item (display name), Mob?, Camp?, Chance (0..1 per kill): quest-only drops, counted, never in the bag
--     Explore     Position (zone-local X/Z), Radius
--     Talk        Npc, Lines, Choice? (the dialog choice text), SetFlag? (an Npcs flag set when it's done)
--     Waypoint    Waypoint (id): attuned (Hero.Waypoints)
--     Dungeon     Dungeon (gate's Dungeon id, e.g. "Necropolis")
--     ReachLevel  Level
--
--     Interact    Position (zone-local X/Z) or Positions = { ... } (Count defaults to #Positions), Object (look:
--                 "Lantern" | "Shrine" | "Altar" | "Cocoon" | "Grave" | "Seal" | "Chest" | "Urn" | "Brazier" | "Item"),
--                 Prompt (the action, "Relight"), Name? (the object's name on the prompt). QuestService places one
--                 object per position with a ProximityPrompt; each position counts once per hero.
--     Deliver     as Talk, plus Item (display name of what is handed over): "Deliver X to Y"
--   Wave 4 additions (builder D), all optional:
--     def.Kind = "Side"                    a side quest (its own line in the log; Line = the questline's name)
--     def.Chapter                          story chapter title shown in the log ("Chapter II: The Lantern Road")
--     def.Ask = { { Text, Lines } }         flavour questions on the offer screen (answered, then back to the offer)
--     def.Board (bounties)                 the board NPC (default "BountyBoard"); MaxLevel? hides it above that level
--     objective.Zone                       the objective's zone when it isn't the quest's Zone (cross-zone steps)
--     objective.Replies = { { Text, Lines } }   Talk / Deliver: flavour answers offered after its Lines
--
--   Main story (ONLINE.md "Main Story"): def.Kind = "Main" defs come from Shared/Online/Story (merged below), with
--     the objective types Choice / Escort / Defend / StoryBoss / Enter / Patron (see Story.lua's header).
--   Quests.Main() -> { def }              the main story's quests in story order
--   Quests.Story(zoneId) -> { def }       the zone's story chain in order
--   Quests.Side(zoneId) -> { def }        the zone's side quests (by Line, then Order)
--   Quests.Bounties -> { id }             every daily bounty id
--   Quests.BountiesPerDay = 3             per board
--   Quests.BoardVersion                   bumps when boards change (QuestService re-rolls today's board once)
--   Quests.Day(unixTime?) -> number       the UTC day number
--   Quests.OfferedBounties(day, userId, level) -> { id }   today's boards for that hero (deterministic)
--   Wave 9 (stream A):
--     Tally       Stat (an AchievementService tally key, Hero.Tally), Count; counts from when the objective began
--                 (QuestService keeps entry.Base), or the whole tally with Ever = true. Credits anything the game
--                 already counts: DungeonsCleared, RiftClears, BossKills, RaidClears, Gathered, DuelsWon, WarCaptures...
--     def.Faction = "Concord" | "Pact" | "Any"   only heroes sworn to that banner (Hero.War.Faction) see it
--     def.Weekly = true (Kind "Bounty")          a weekly contract: Quests.Weeklies, WeekliesPerWeek per hero per UTC week
--                                                (Hero.Quests.Weekly = { Week, Offered, Taken }), never on the daily boards
--     Rewards.GoldPerLevel (gold x hero level, before GoldScale), Rewards.Shards = { [shardId] = n } (Forge shards)
--   Quests.Week(unixTime?) / Quests.WeekResetIn(unixTime?) / Quests.OfferedWeeklies(week, userId, level) -> { id }
--   Quests.Need(objective) -> number
--   Quests.ObjectiveText(objective) -> string
--   Quests.ObjectiveZone(def, objective) -> zoneId
--   Quests.Positions(objective) -> { Vector3 }   an Interact objective's object positions (zone-local)

local Quests = {}

Quests.BountiesPerDay = 3
Quests.WeekliesPerWeek = 3
Quests.MaxActive = 20
Quests.MaxTracked = 5

local function v(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end

local defs = {}

----------------------------------------------------------------------------------------------------
-- Zone 1 story: "The Dawn-Ember" (Sunscorched Outskirts, levels 1-15; wave 5 ladder: the west 1-10, the Gilded Reach 10-15)
--
-- Someone is stealing the sun. The Necropolis gate kept a coal of Khepri's sun, the Dawn-Ember, and while it burned
-- the dead slept. A season ago it began to dim; the dead walk, the wells turn to salt, the dawn comes later every
-- morning. The champion follows the clues (salted wells, a dead scout's journal, canopic jars full of bottled light,
-- drained colossus cores) to the gentle pilgrim Brother Sennu, who has been carrying the ember away for "She Who
-- Rises": a dawn goddess who wants a sunrise that never ends. Sennu flees; the Warden falls; the champion goes below.
----------------------------------------------------------------------------------------------------

defs.os_waking = {
	Kind = "Story", Zone = "Outskirts", Order = 1, Level = 1,
	Name = "The Godforged Wakes",
	Giver = "Nebet", TurnIn = "Nebet",
	Summary = "Captain Nebet wants the Oracle to vouch for you before the Watch trusts a stranger who walked out of a fire.",
	Offer = {
		"The Oracle says the ember made you. The ember also made the scorch marks on my shrine floor, so forgive me if I'm not impressed yet.",
		"Go to Ithra at the shrine of Helios, north of the plaza. If she says you're what you seem, you'll have work.",
	},
	Progress = { "Ithra is at the shrine. Go on." },
	Complete = {
		"She says you're real. She also says you're 'loud in the light', whatever that means.",
		"Fine. Welcome to the Sunward Watch, Godforged. Unofficially. Here, the Watch pays its own.",
	},
	Steps = {
		{
			Text = "Speak with the Oracle.",
			Objectives = {
				{
					Type = "Talk", Npc = "Oracle", Text = "Speak with Ithra at the shrine",
					Choice = "Captain Nebet sent me.",
					Lines = {
						"Nebet wants proof. Nebet always wants proof. Hold still.",
						"...Yes. There's a god's echo in you, though I can't say whose. It's faint. It will grow.",
						"Tell the captain the ember doesn't make mistakes. Then tell her it's getting colder. She'll understand.",
					},
				},
			},
		},
	},
	Rewards = { Xp = 50, Gold = 25 },
}

defs.os_salt_wells = {
	Kind = "Story", Zone = "Outskirts", Order = 2, Level = 1, Requires = { "os_waking" },
	Name = "Salt in the Wells",
	Giver = "Nebet", TurnIn = "Tamit",
	Summary = "The eastern wells are crusting with salt. The sand wraiths of the Dune Fringe shed it like dust.",
	Offer = {
		"First job. Tamit, our water-bearer, says the wells out east are turning to salt. I say it's the wraiths.",
		"They're out in the Dune Fringe, east of the gate. Thin them out, and bring Tamit some of that salt so she believes me.",
	},
	Progress = { "Wraiths. Dune Fringe. East gate. Go." },
	Complete = {
		"Oh, it is wraith-salt! It hums when you hold it to your ear. Listen. ...Nothing hums on its own, champion.",
		"It's not sea salt. It's what's left when warmth is pulled out of sand. Something is drinking the heat from the desert.",
		"The wells will clear now. Thank you. Here, it's not much, but the caravans paid me in blades last month.",
	},
	Steps = {
		{
			Text = "Clear the Dune Fringe.",
			Objectives = {
				{ Type = "Kill", Mob = "sand_wraith", Camp = "DuneFringe", Count = 6, Text = "Slay Sand Wraiths in the Dune Fringe" },
				{ Type = "Collect", Item = "Wraith-Salt", Mob = "sand_wraith", Chance = 0.6, Count = 5, Text = "Gather Wraith-Salt" },
			},
		},
	},
	Rewards = { Xp = 120, Gold = 40, Item = { Rarity = "Magic", Slot = "Weapon" } },
}

defs.os_jackal_tithe = {
	Kind = "Story", Zone = "Outskirts", Order = 3, Level = 2, Requires = { "os_salt_wells" },
	Name = "The Jackals' Tithe",
	Giver = "Nebet", TurnIn = "Nebet",
	Summary = "Nebet's brother Sefu scouted the ravine trail and never came back. The anubite jackals hold the ravine now.",
	Offer = {
		"Wraith-salt. Of course it is. Nothing in this desert dies quietly anymore.",
		"Here's the job I actually care about. My brother Sefu took a patrol wagon up the ravine trail, south-west of town. Nine days ago.",
		"The jackals have the ravine. They've been dragging things toward the Necropolis like they're paying a tithe. Find the wagon. Find whatever's left of him.",
	},
	Progress = { "The ravine. South-west. Please." },
	Complete = {
		"That's his journal. That's his handwriting, the stupid little slant he never fixed.",
		"'The pilgrim with ash on his hands came through the ravine at night, carrying a jar that glowed.' And then nothing.",
		"...Thank you. Take this. The Oracle gave it to me for him. He won't need it now.",
	},
	Steps = {
		{
			Text = "Find the patrol in the Jackal Ravine.",
			Objectives = {
				{ Type = "Kill", Mob = "anubite_jackal", Camp = "JackalRavine", Count = 8, Text = "Slay Anubite Jackals in the ravine" },
				{ Type = "Explore", Position = v(-326, -70), Radius = 18, Text = "Find Sefu's patrol wagon" },
			},
		},
		{
			Text = "Recover Sefu's journal.",
			Objectives = {
				{ Type = "Collect", Item = "Sefu's Journal", Mob = "anubite_jackal", Camp = "JackalRavine", Chance = 0.3, Count = 1, Text = "Take Sefu's journal back from the jackals" },
			},
		},
	},
	Rewards = { Xp = 200, Gold = 60, Echo = { "PiercingBolt", "SparkBolt", "TideOrb" } },
}

defs.os_crossing = {
	Kind = "Story", Zone = "Outskirts", Order = 4, Level = 4, Requires = { "os_jackal_tithe" },
	Name = "Light at the Crossing",
	Giver = "Nebet", TurnIn = "Merit",
	Summary = "A survivor from the Necropolis is said to be camping by the sphinx at the old crossroads.",
	Offer = {
		"A glowing jar, carried toward the Necropolis at night. I need someone who knows the Necropolis.",
		"Caravan folk say a scribe crawled out of there and set up by the sphinx at the old crossroads. Wake the waypoint there and find her.",
	},
	Progress = { "Sphinx Crossing, north-east of the ravine. Touch the waypoint so you can come back fast." },
	Complete = {
		"A glowing jar? Carried by a man with ash on his hands? Write that down. No, I'll write it down.",
		"The priests used ash and resin to seal the canopic jars. Anyone who handles them for long gets it under their nails.",
		"Somebody has been opening tombs. Or filling jars. I don't like either answer.",
	},
	Steps = {
		{
			Text = "Find the scribe at Sphinx Crossing.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Outskirts_Crossing", Text = "Attune the Sphinx Crossing waypoint" },
				{
					Type = "Talk", Npc = "Merit", Text = "Find the scribe Merit",
					Choice = "Captain Nebet sent me. Tell me about the glowing jar.",
					Lines = {
						"Nebet? The Watch still exists? Good. Then there's still someone to read my records.",
						"Sit, if you can stand the sand. I have a theory, and you're going to hate it.",
					},
				},
			},
		},
	},
	Rewards = { Xp = 260, Gold = 50, Runes = { { Id = "Swiftness", Count = 1 } } },
}

defs.os_walking_priests = {
	Kind = "Story", Zone = "Outskirts", Order = 5, Level = 4, Requires = { "os_crossing" },
	Name = "The Priests Who Walk",
	Giver = "Merit", TurnIn = "Merit",
	Summary = "Merit wants a sealed canopic jar from the mummified priests on the causeway, and a look at their sun altar.",
	Offer = {
		"My theory: the priests didn't just get up. They were woken, and they were given work.",
		"They walk the causeway east of here, carrying canopic jars. Priests never carry their own jars. Bring me some, sealed.",
		"And look at the sun altar at the causeway's far end. If its fire is out, I'll know I'm right.",
	},
	Progress = { "Jars. Sealed ones. Try not to drop them, they're older than the Watch." },
	Complete = {
		"Feel how warm that is? A canopic jar is supposed to hold a liver, champion. This one is holding sunlight.",
		"The altar is cold, you say. Then I'm right. Someone is bottling the Dawn-Ember and the priests are carrying it out.",
	},
	Steps = {
		{
			Text = "Break the procession on the causeway.",
			Objectives = {
				{ Type = "Kill", Mob = "mummified_priest", Camp = "PriestsCauseway", Count = 6, Text = "Slay Mummified Priests" },
				{ Type = "Collect", Item = "Sealed Canopic Jar", Mob = "mummified_priest", Chance = 0.5, Count = 4, Text = "Take Sealed Canopic Jars" },
				{ Type = "Explore", Position = v(170, 140), Radius = 18, Text = "Inspect the causeway's sun altar" },
			},
		},
	},
	Rewards = { Xp = 510, Gold = 90, Item = { Rarity = "Rare", Slot = "Amulet" } },
}

defs.os_bottled_light = {
	Kind = "Story", Zone = "Outskirts", Order = 6, Level = 5, Requires = { "os_walking_priests" },
	Name = "Bottled Light",
	Giver = "Merit", TurnIn = "Nebet",
	Summary = "Take a jar of stolen sunlight to the Oracle, and ask around Helios' Rest about men with ash on their hands.",
	Offer = {
		"I need eyes that see light better than mine. Take a jar to your Oracle. Ask her whose sun this is.",
		"And champion... the pilgrim with ash on his hands came through the ravine at night. Pilgrims sleep in towns. Your town.",
	},
	Progress = { "The Oracle first. Then the pilgrims." },
	Complete = {
		"The Dawn-Ember. Being carried out of the gate one jar at a time. And you think the trail ends in my town.",
		"Sennu has been praying at our shrine for a month. He blessed my spear. He blessed my brother's wagon before it left.",
		"I want to be wrong. Prove me wrong, Godforged.",
	},
	Steps = {
		{
			Text = "Show the jar to the Oracle.",
			Objectives = {
				{
					Type = "Talk", Npc = "Oracle", Text = "Show the jar to Ithra",
					Choice = "Whose sunlight is in this jar?",
					Lines = {
						"Give it here. ...Oh. Oh, that is old light. That is the coal Khepri left in the gate when the world was young.",
						"The Dawn-Ember. It's what keeps the Necropolis asleep. Every jar of it you see is a tomb waking up.",
						"Whoever is taking it knows the old rites. Only a priest of the sun could carry it without burning.",
					},
				},
			},
		},
		{
			Text = "Ask the pilgrim about the jars.",
			Objectives = {
				{
					Type = "Talk", Npc = "Sennu", Text = "Speak with Brother Sennu",
					Choice = "Have you ever carried a canopic jar, Brother?",
					Lines = {
						"A canopic jar? Goodness, no. I carry only my censer and my prayers.",
						"...You've been to the causeway. I can smell the resin on you. Be careful there, champion. The dawn has enemies.",
						"Peace. Peace, and light.",
					},
				},
			},
		},
	},
	Rewards = { Xp = 380, Gold = 70, Essence = 30 },
}

defs.os_devourers_hounds = {
	Kind = "Story", Zone = "Outskirts", Order = 7, Level = 6, Requires = { "os_bottled_light" },
	Name = "Hounds of the Devourer",
	Giver = "Nebet", TurnIn = "Nebet",
	Summary = "The Ammit hounds of the flats have started hunting toward town. Nebet wants them stopped before nightfall.",
	Offer = {
		"Whatever Sennu is, I can't arrest a man for smelling of resin. I need proof, and I need my walls to stand while I find it.",
		"The Ammit hounds on the flats south of the crossing are hunting closer every night. Ammit eats the hearts of the unworthy. I'd rather she didn't start on ours.",
		"Cull them. And get stronger while you're at it. What's coming won't be a hound.",
	},
	Progress = { "The flats. South of the crossing. Hounds and serpopards both." },
	Complete = {
		"The flats are quiet. My scouts say the hounds were all running the same way when you met them: toward the colossi.",
		"Something out there calls them. You're ready to find out what.",
	},
	Steps = {
		{
			Text = "Cull the Hound Flats.",
			Objectives = {
				{ Type = "Kill", Mob = "ammit_hound", Camp = "HoundFlats", Count = 8, Text = "Slay Ammit Hounds on the flats" },
				{ Type = "Kill", Mob = "serpopard", Count = 4, Text = "Slay Serpopards" },
				{ Type = "ReachLevel", Level = 6, Text = "Reach level 6" },
			},
		},
	},
	Rewards = { Xp = 680, Gold = 120, Item = { Rarity = "Rare" } },
}

defs.os_colossi = {
	Kind = "Story", Zone = "Outskirts", Order = 8, Level = 7, Requires = { "os_devourers_hounds" },
	Name = "What the Colossi Saw",
	Giver = "Nebet", TurnIn = "Merit",
	Summary = "The broken colossi in the east hold sun-cores. If someone drained them, Merit can read who.",
	Offer = {
		"The colossi out east were built to watch the Necropolis road. Merit says their hearts are sun-cores, and sun-cores remember who touched them.",
		"Wake the Colossus Watch waypoint, break the golems guarding the ruins, and bring Merit their cores.",
	},
	Progress = { "The golems won't give their cores up politely." },
	Complete = {
		"Drained. Every one. And look here, on the casing: a handprint, burned in. Small hands. Ash in the creases.",
		"There's a prayer scratched beside it. 'For She Who Rises, a dawn without end.' That's not a prayer to Helios, or to Khepri.",
		"That's a prayer to a god who wants to Ascend.",
	},
	Steps = {
		{
			Text = "Reach the Colossus Watch.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Outskirts_Colossi", Text = "Attune the Colossus Watch waypoint" },
			},
		},
		{
			Text = "Take the cores from the Broken Colossi.",
			Objectives = {
				{ Type = "Kill", Mob = "golem", Camp = "BrokenColossi", Count = 6, Text = "Break Golems among the colossi" },
				{ Type = "KillElite", Camp = "BrokenColossi", Count = 2, Text = "Slay elite guardians of the colossi" },
				{ Type = "Collect", Item = "Drained Sun-Core", Mob = "golem", Chance = 0.45, Count = 3, Text = "Recover Drained Sun-Cores" },
			},
		},
	},
	Rewards = { Xp = 900, Gold = 180, Echo = { "EvasiveDash", "Tumble", "StaticStep", "PhaseShift" } },
}

defs.os_pilgrim = {
	Kind = "Story", Zone = "Outskirts", Order = 9, Level = 9, Requires = { "os_colossi" },
	Name = "Ash on His Hands",
	Giver = "Merit", TurnIn = "Nebet",
	Summary = "Confront Brother Sennu, then face the Sunken Warden, the gate's guardian, before the last of the ember is gone.",
	Offer = {
		"Go back to your town and ask your pilgrim who She Who Rises is. Watch his hands when he answers.",
		"Then go to the Warden. The gate's guardian has been sunk in its court since the light dimmed. If the ember is gone, it will be guarding nothing, and it will be furious about it.",
	},
	Progress = { "Sennu first. Then the Warden. Don't let either of them get behind you." },
	Complete = {
		"He's gone, and the Warden is rubble. My Watch will tell this story for a hundred years. They'll get it wrong.",
		"Sefu found him out, didn't he? That's why he never came home. ...Thank you, Godforged. For all of it.",
	},
	Steps = {
		{
			Text = "Confront Brother Sennu.",
			Objectives = {
				{
					Type = "Talk", Npc = "Sennu", Text = "Confront Brother Sennu", SetFlag = "SennuFled",
					Choice = "Who is She Who Rises, Sennu?",
					Lines = {
						"...You found the prayer. Of course you did. The ember chose you; it would.",
						"She Who Rises is the dawn, champion. Every morning she climbs, and every evening Helios and Khepri drag her back down. Every evening, for ten thousand years.",
						"I only wanted to give her one morning that lasted. One jar at a time. The dead were a small price. The scout was... a small price.",
						"I'm sorry. Truly. Peace, and light.",
					},
				},
			},
		},
		{
			Text = "Defeat the Sunken Warden.",
			Objectives = {
				{ Type = "KillBoss", Boss = "SunkenWarden", Text = "Defeat the Sunken Warden" },
			},
		},
	},
	Rewards = { Xp = 1440, Gold = 300, Essence = 60, Item = { MinRarity = "Rare" }, Echo = { "Thunderhead", "Eruption", "HighTide" } },
}

defs.os_necropolis = {
	Kind = "Story", Zone = "Outskirts", Order = 10, Level = 10, Requires = { "os_pilgrim" },
	Name = "Beneath the Necropolis",
	Giver = "Nebet", TurnIn = "Oracle",
	Summary = "The last of the Dawn-Ember lies below. Go through the Necropolis gate and put the dead back to sleep.",
	Offer = {
		"Sennu ran south, into the Necropolis. Whatever's left of the ember is down there with him.",
		"The gate is at the bottom of the gorge past the Warden's court. I can't send the Watch below. I can send you.",
	},
	Progress = { "The gate, champion. South, past the Warden's court." },
	Complete = {
		"You came back. And you brought the light with you: I can see it on you from here.",
		"The tombs are quiet. But this was only what Sennu dropped as he ran. The ember was carried east, along the road of lanterns, toward a dawn that wants to never end.",
		"She Who Rises is climbing, Godforged. When a god climbs high enough, she stops being a god and becomes something else. Rest. Then follow the lanterns.",
	},
	Steps = {
		{
			Text = "Reach the Necropolis gate.",
			Objectives = {
				{ Type = "Explore", Position = v(60, -376), Radius = 28, Text = "Reach the Necropolis gate" },
			},
		},
		{
			Text = "Clear the Necropolis.",
			Objectives = {
				{ Type = "Dungeon", Dungeon = "Necropolis", Text = "Clear the Necropolis" },
			},
		},
	},
	Rewards = { Xp = 2020, Gold = 500, Essence = 100, Item = { MinRarity = "Rare" }, Runes = { { Id = "Fury", Count = 1 }, { Id = "Ember", Count = 1 } } },
}

----------------------------------------------------------------------------------------------------
-- Zone 1 story, part two: the Gilded Reach (Outskirts east of the Eastern Scarp, levels 10-15; wave 5 ladder)
--
-- Sennu ran east with the last jars of the Dawn-Ember, and paid his way across the Reach in light: a cracked jar
-- spilled on the dunes and the scarabs gorged on it; the tomb-robbers of the cache kept his jars for gold until their
-- own storeroom jars woke hungry; the sun-dial golems of the Obelisk Field lost the sun's true hour; and the keepers of
-- the Gilded Vaults took a jar of bottled dawn to open the Sunrise Pass for him. Something old and rich stirs in the
-- Gilded Hollow. The champion follows the trail from the Last Well to the pass, and on to the Lantern Road.
----------------------------------------------------------------------------------------------------

defs.os_east_road = {
	Kind = "Story", Zone = "Outskirts", Order = 11, Level = 10, MinLevel = 9, Requires = { "os_necropolis" },
	Name = "Past the Eastern Scarp",
	Giver = "Oracle", TurnIn = "Paneb",
	Summary = "The ember's trail runs east through the Eastern Scarp. The caravan master of the Last Well has seen who passed.",
	Offer = {
		"Before the lanterns, there is the Reach: the gilded desert past the Eastern Scarp. Sennu crossed it, and the light he carried spilled all the way.",
		"Go through the scarp. South of the Colossi there's a gap the caravans use. On the far side is the Last Well, and Paneb, who forgets nothing he's paid to remember.",
	},
	Ask = {
		{ Text = "What is the Gilded Reach?", Lines = {
			"A desert of old kings' gold, and of the things that guard it. Most of it is still there. That should tell you how well it's guarded.",
		} },
	},
	Progress = { "East, through the scarp. Then the Last Well." },
	Complete = {
		"Ithra's Godforged. Welcome to the Last Well: last water, last shade, last honest price before the mountains.",
		"A pilgrim with smoking jars? Oh, I remember him. Paid in gold he didn't earn, and left a trail of trouble a blind camel could follow.",
	},
	Steps = {
		{
			Text = "Cross the Eastern Scarp.",
			Objectives = {
				{ Type = "Explore", Position = v(560, 126), Radius = 30, Text = "Cross the Eastern Scarp by the south gap" },
			},
		},
		{
			Text = "Reach the Last Well.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Outskirts_Well", Text = "Attune the Last Well waypoint" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 100, GoldScale = true, Essence = 25 },
}

defs.os_scarab_tide = {
	Kind = "Story", Zone = "Outskirts", Order = 12, Level = 11, MinLevel = 10, Requires = { "os_east_road" },
	Name = "The Scarab Tide",
	Giver = "Paneb", TurnIn = "Paneb",
	Summary = "Scarabs gorged on spilled dawn-light are swarming out of the dunes south of the Last Well.",
	Offer = {
		"Your pilgrim dropped a jar on the dunes south of here. Cracked it. The scarabs drank what spilled, and now they glow at night and eat anything that stands still.",
		"They've eaten two tents and a camel. Thin the swarms, and bring me some of those glowing shells. I want to see what he was carrying.",
	},
	Progress = { "The dunes south of the well. You'll hear them before you see them." },
	Complete = {
		"Warm. Still warm, hours later. That's not sunlight, Godforged, that's sunrise. Bottled.",
		"Whatever he carries, a few drops of it turned beetles into this. Find him before he spills the rest.",
	},
	Steps = {
		{
			Text = "Break the swarms of the Scarab Dunes.",
			Objectives = {
				{ Type = "Kill", Mob = "scarab_swarm", Camp = "ScarabDunes", Count = 10, Text = "Destroy Scarab Swarms in the dunes" },
				{ Type = "Collect", Item = "Sun-Gorged Carapace", Mob = "scarab_swarm", Camp = "ScarabDunes", Chance = 0.45, Count = 5, Text = "Collect Sun-Gorged Carapaces" },
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 110, GoldScale = true, Essence = 30, Item = { Rarity = "Magic", Slot = "Gloves" } },
}

defs.os_hungry_jars = {
	Kind = "Story", Zone = "Outskirts", Order = 13, Level = 12, MinLevel = 11, Requires = { "os_scarab_tide" },
	Name = "Jars with Teeth",
	Giver = "Paneb", TurnIn = "Hetepi",
	Summary = "The tomb-robbers of the cache kept Sennu's jars. Their storerooms are full of jackals and jars that bite.",
	Offer = {
		"Before he moved on, your pilgrim paid the robbers' cache north of here to keep his jars safe. Now the jackal-guards of the old tombs hunt the place, and the robbers' own jars have woken up hungry.",
		"Clear it out and search their strongboxes. Robbers keep ledgers; it's the only honest thing about them. Then take whatever you find to Hetepi. She used to run that crew.",
	},
	Progress = { "The cache. North of the well. Mind the jars." },
	Complete = {
		"Ha! My old ledger. Look: 'Six jars of light, kept for the pilgrim. Paid in Vault gold.' Vault gold, Godforged. From the Gilded Vaults.",
		"Nobody pays in Vault gold unless the Vault's keepers gave it to them. He made a deal with them. I'd stake my last crowbar on it.",
	},
	Steps = {
		{
			Text = "Clear the Robbers' Cache.",
			Objectives = {
				{ Type = "Kill", Mob = "mimic_pithos", Camp = "RobbersCache", Count = 6, Text = "Smash Mimic Pithoi in the cache" },
				{ Type = "Kill", Mob = "anubite_jackal", Camp = "RobbersCache", Count = 6, Text = "Slay Anubite Jackals in the cache" },
				{
					Type = "Interact", Object = "Chest", Prompt = "Search", Name = "Robbers' Strongbox",
					Positions = { v(748, -238), v(826, -252), v(746, -316) },
					Text = "Search the robbers' strongboxes",
				},
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 120, GoldScale = true, Essence = 35, Echo = { "CoinRush", "AlchemistsGamble", "GildedRend" } },
}

defs.os_obelisks = {
	Kind = "Story", Zone = "Outskirts", Order = 14, Level = 13, MinLevel = 12, Requires = { "os_hungry_jars" },
	Name = "The Hour of the Dials",
	Giver = "Paneb", TurnIn = "Paneb",
	Summary = "The great obelisks of the Obelisk Field tell the sun's hour, and their golems have lost it. Read the dials.",
	Offer = {
		"The Obelisk Field east of here is a sun-dial the size of a town. The old kings timed their burials by it. The golems that keep it have gone mad: they pace the lines as if the sun were in the wrong place.",
		"If your pilgrim's light passed there, the dials will show it. Break the golems and read the three great obelisks.",
	},
	Progress = { "Three great obelisks, east of the well. The golems won't let you near them politely." },
	Complete = {
		"All three point the same way? Not at the sun. At the Sunrise Pass. Something over that pass is shining like a dawn that doesn't set.",
		"So that's where he went. But no pilgrim walks the pass without the Vault keepers' leave.",
	},
	Steps = {
		{
			Text = "Break the dial-keepers.",
			Objectives = {
				{ Type = "Kill", Mob = "golem", Camp = "ObeliskField", Count = 8, Text = "Break Golems in the Obelisk Field" },
			},
		},
		{
			Text = "Read the great obelisks.",
			Objectives = {
				{
					Type = "Interact", Object = "Altar", Prompt = "Read the dial", Name = "Great Obelisk",
					Positions = { v(1010, -138), v(1110, -138), v(1060, -278) },
					Text = "Read the three great obelisks",
				},
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 130, GoldScale = true, Essence = 40, Item = { Rarity = "Rare", Slot = "Boots" } },
}

defs.os_gilded_vaults = {
	Kind = "Story", Zone = "Outskirts", Order = 15, Level = 14, MinLevel = 13, Requires = { "os_obelisks" },
	Name = "The Vault Keepers' Price",
	Giver = "Paneb", TurnIn = "Paneb",
	Summary = "The keepers of the Gilded Vaults sold Sennu passage for a jar of bottled dawn. Take it back.",
	Offer = {
		"The Gilded Vaults, north-east, under the cliffs. A treasury the old kings built for a god of wealth, and its keepers never stopped counting.",
		"If Sennu bought the pass from them, he paid in dawn. Take the jars back before the keepers learn what they're holding.",
	},
	Progress = { "The Vaults. North-east, under the cliffs. Watch the jars." },
	Complete = {
		"Three jars of dawn. Hot enough to bake bread on. And the keepers... they were praying to it, weren't they?",
		"Hetepi says the Hollow south of the road is waking. Gold rising out of the sand. Whatever the old kings buried with their god, it heard the light too.",
	},
	Steps = {
		{
			Text = "Take back the bottled dawn.",
			Objectives = {
				{ Type = "KillElite", Camp = "GildedVaults", Count = 2, Text = "Slay elite keepers of the Gilded Vaults" },
				{ Type = "Collect", Item = "Jar of Bottled Dawn", Mob = "mimic_pithos", Camp = "GildedVaults", Chance = 0.35, Count = 3, Text = "Recover Jars of Bottled Dawn" },
			},
		},
	},
	Rewards = { XpPct = 0.48, Gold = 150, GoldScale = true, Essence = 45, Item = { MinRarity = "Rare", Slot = "Relic" } },
}

defs.os_sunrise_pass = {
	Kind = "Story", Zone = "Outskirts", Order = 16, Level = 15, MinLevel = 14, Requires = { "os_gilded_vaults" },
	Name = "The Sunrise Pass",
	Giver = "Paneb", TurnIn = "Paneb",
	Summary = "Look into the waking Gilded Hollow, then scout the Sunrise Pass, where Sennu left the desert.",
	Offer = {
		"Before you follow him over the mountains, look into the Gilded Hollow, south of the road. If something is waking there, I want to know what before it wakes all the way.",
		"Then scout the Sunrise Pass at the end of the road. Come back and tell me what you see. I'll have the next caravan ready.",
	},
	Progress = { "The Hollow, then the pass. Then back here." },
	Complete = {
		"Gold rising out of the sand, and a broken god's statue watching it... If the god of wealth wakes in that Hollow, half the Reach will rally to kill him and the other half to rob him.",
		"And past the pass, lanterns. A whole road of them, leading into the mist. That's where your pilgrim went. Godforged, it's been an honour to water you.",
	},
	Steps = {
		{
			Text = "Look into the Gilded Hollow.",
			Objectives = {
				{ Type = "Explore", Position = v(1250, 180), Radius = 40, Text = "Look into the Gilded Hollow" },
			},
		},
		{
			Text = "Scout the Sunrise Pass.",
			Objectives = {
				{ Type = "Explore", Position = v(1420, 60), Radius = 28, Text = "Reach the Sunrise Pass" },
			},
		},
	},
	Rewards = { XpPct = 0.55, Gold = 250, GoldScale = true, Essence = 80, Item = { MinRarity = "Rare" }, Runes = { { Id = "Storm", Count = 1 } } },
}

-- Side questline at the Last Well (wave 5): Hetepi's old crew
defs.os_side_hetepi_1 = {
	Kind = "Side", Line = "Hetepi's Last Haul", Zone = "Outskirts", Order = 1, Level = 11, MinLevel = 10, Requires = { "os_east_road" },
	Name = "Tally-Sticks",
	Giver = "Hetepi", TurnIn = "Hetepi",
	Summary = "Hetepi's old crew each carried a tally-stick. The jackals in the cache have them now.",
	Offer = {
		"My crew carried tally-sticks: notches for every tomb, every jar, every share. The jackals dragged them off with everything else.",
		"Bring them back. I want to know who made it out. Or at least who didn't.",
	},
	Progress = { "The jackals in the cache. Check their dens." },
	Complete = {
		"Ahmose. Nakht. Little Wab... all their notches stop on the same night.",
		"All but one. Senet's stick has three more notches. She got out. Somewhere.",
	},
	Steps = {
		{
			Text = "Recover the tally-sticks.",
			Objectives = {
				{ Type = "Collect", Item = "Crew Tally-Stick", Mob = "anubite_jackal", Camp = "RobbersCache", Chance = 0.5, Count = 4, Text = "Recover tally-sticks from the cache's jackals" },
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 70, GoldScale = true, Essence = 15 },
}

defs.os_side_hetepi_2 = {
	Kind = "Side", Line = "Hetepi's Last Haul", Zone = "Outskirts", Order = 2, Level = 12, MinLevel = 11, Requires = { "os_side_hetepi_1" },
	Name = "Cairns for Thieves",
	Giver = "Hetepi", TurnIn = "Hetepi",
	Summary = "Raise cairns for Hetepi's crew in the cache, so the old tombs' jackals let them rest.",
	Offer = {
		"Robbers don't get tombs. We get cairns, if somebody's kind. Raise three in the cache for my crew.",
		"Stones from the tombs they robbed. They'd have liked the joke.",
	},
	Progress = { "Three cairns. In the cache, where they fell." },
	Complete = {
		"Thank you. I'll go out and pour them a drink when the jackals are thinner. Wine. They'd hate water.",
	},
	Steps = {
		{
			Text = "Raise cairns for the crew.",
			Objectives = {
				{
					Type = "Interact", Object = "Grave", Prompt = "Raise a cairn", Name = "Robber's Rest",
					Positions = { v(724, -252), v(842, -284), v(768, -326) },
					Text = "Raise cairns in the Robbers' Cache",
				},
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 80, GoldScale = true, Essence = 18, Runes = { { Id = "Leech", Count = 1 } } },
}

defs.os_side_hetepi_3 = {
	Kind = "Side", Line = "Hetepi's Last Haul", Zone = "Outskirts", Order = 3, Level = 14, MinLevel = 13, Requires = { "os_side_hetepi_2" },
	Name = "Senet's Notches",
	Giver = "Hetepi", TurnIn = "Hetepi",
	Summary = "Senet, the last of Hetepi's crew, followed the jars toward the Gilded Hollow. Find out where.",
	Offer = {
		"Senet's three extra notches: the Vaults, the dials, the Hollow. She went after the gold. Of course she did, she was my best student.",
		"Break the jars that bite along her way, and look into the Hollow. If she's there, tell her I'm not angry. I'm a little angry.",
	},
	Progress = { "The jars, then the Hollow." },
	Complete = {
		"Her rope, tied off at the Hollow's rim, and a note: 'Too much gold. Too awake. Gone east. -- S.' East, over the pass.",
		"Clever girl. Here: my last haul. I was keeping it for my retirement. This is my retirement.",
	},
	Steps = {
		{
			Text = "Follow Senet's trail.",
			Objectives = {
				{ Type = "Kill", Mob = "mimic_pithos", Count = 8, Text = "Smash Mimic Pithoi" },
				{ Type = "Explore", Position = v(1250, 122), Radius = 24, Text = "Search the rim of the Gilded Hollow" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 120, GoldScale = true, Essence = 25, Item = { Rarity = "Rare", Slot = "Ring" } },
}

----------------------------------------------------------------------------------------------------
-- Zone 2 story: Chapter II "The Lantern Road" (Yomi, levels 15-25 since wave 5; wave 4, builder D)
--
-- Sennu carried the last jars of the Dawn-Ember east, along the road where the Japanese dead follow lantern-light to
-- Yomi. On the way he paid in light: tengu stole lantern-flames for him, kappa snuffed the road, and the oni king
-- Shuten-dōji was sold a sake brewed from bottled dawn, a drink that makes a morning feel endless. Without their
-- lanterns the dead wander and the graves open. The champion relights the road, traces the dawn-sake to the oni,
-- brings down the drunken king, recovers the Dawn-Lantern he hoarded and follows the trail below the Yomi Shrine.
----------------------------------------------------------------------------------------------------

defs.yo_lantern_road = {
	Kind = "Story", Zone = "Yomi", Order = 1, Level = 15, MinLevel = 14, Requires = { "os_sunrise_pass" },
	Name = "Follow the Lanterns",
	Giver = "Paneb", TurnIn = "Hoshiko",
	Summary = "The ember's trail leads east, out of the desert and onto the Lantern Road. Find the shrine town of Kagerō Rest.",
	Offer = {
		"Ithra's runner came in at dawn with a message for you: 'The light went east, along the road of lanterns. Follow it.'",
		"Take the Sunrise Pass out of the Reach. Past it is a shrine town, Kagerō Rest. Ithra says its priestess reads light the way she does.",
	},
	Ask = {
		{ Text = "What will I find on the Lantern Road?", Lines = {
			"Mist, cedar, and the dead of another people walking home, Ithra says. Be polite to them. They have long memories and short tempers.",
		} },
	},
	Progress = { "East, champion. Over the Sunrise Pass, and follow the lanterns." },
	Complete = {
		"Ithra sent you? Then the ember has come a long way to find its thief. Welcome to Kagerō Rest, Godforged.",
		"You arrived just as the road went dark. I don't believe in coincidence. I'm a priestess; I believe in omens.",
	},
	Steps = {
		{
			Text = "Leave the Outskirts by the Sunrise Pass.",
			Objectives = {
				{ Type = "Explore", Zone = "Outskirts", Position = v(1440, 60), Radius = 26, Text = "Reach the Sunrise Pass out of the Outskirts" },
			},
		},
		{
			Text = "Find Kagerō Rest.",
			Objectives = {
				{ Type = "Explore", Position = v(-370, 40), Radius = 30, Text = "Enter the shrine town of Kagerō Rest" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 120, GoldScale = true, Essence = 30 },
}

defs.yo_snuffed_lanterns = {
	Kind = "Story", Zone = "Yomi", Order = 2, Level = 15, MinLevel = 14, Requires = { "yo_lantern_road" },
	Name = "The Snuffed Lanterns",
	Giver = "Hoshiko", TurnIn = "Ume",
	Summary = "Someone is putting out the lanterns on the road east of town. Relight them, and drive off the kappa splashing them dark.",
	Offer = {
		"Every night more lanterns on the road go dark. Granny Ume can't keep up, and the dead are already losing their way.",
		"The kappa from the shallows have been splashing them out. Kappa don't do anything for free. Someone is paying them.",
		"Relight the lanterns east of the gate, and teach the kappa some manners. Then tell Ume. She'll want to scold someone.",
	},
	Progress = { "The road, east of the gate. Mind the kappa: bow first, then hit them." },
	Complete = {
		"Lit? All three? Hm. You trimmed the wicks crooked, but they're burning.",
		"Kappa, putting out lanterns. In my day they only drowned horses and stole cucumbers. Respectable mischief.",
		"Somebody's paying them in something shiny. Hoshiko will want to know. Here, for your trouble.",
	},
	Steps = {
		{
			Text = "Relight the Lantern Road.",
			Objectives = {
				{
					Type = "Interact", Object = "Lantern", Prompt = "Relight", Name = "Snuffed Lantern",
					Positions = { v(-200, 24), v(-150, 6), v(-104, -26) },
					Text = "Relight the snuffed lanterns on the road",
				},
				{ Type = "Kill", Mob = "kappa", Camp = "KappaShallows", Count = 6, Text = "Drive off the kappa in the Kappa Shallows" },
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 120, GoldScale = true, Essence = 30, Item = { Rarity = "Magic", Slot = "Offhand" } },
}

defs.yo_tengu = {
	Kind = "Story", Zone = "Yomi", Order = 3, Level = 16, MinLevel = 15, Requires = { "yo_snuffed_lanterns" },
	Name = "Wings over the Crags",
	Giver = "Tetsuo", TurnIn = "Tetsuo",
	Summary = "The tengu of the crags are stealing lantern-flames and flying them north. Tetsuo wants the flames back.",
	Offer = {
		"Kappa douse the lanterns. Tengu steal the flames. Someone has hired every monster on this road at once.",
		"The tengu roost in the crags north-west of town. Bring down their thieves, and bring back the flames they carry.",
	},
	Ask = {
		{ Text = "Why would tengu steal fire?", Lines = {
			"Tengu love three things: pride, mischief and anything shiny. A flame in a jar is all three.",
			"But they've never stolen from the dead before. They're afraid of Yomi. Something made them braver than they are.",
		} },
	},
	Progress = { "The crags. Watch the sky; they come from above." },
	Complete = {
		"Lantern-flames, caught in paper cages. They're still warm. Somewhere a family's dead are walking in the dark.",
		"I'll have Ume put them back. Here, this charm kept me alive at the crags once. The fox-fire in it never goes out.",
	},
	Steps = {
		{
			Text = "Raid the Tengu Crags.",
			Objectives = {
				{ Type = "Kill", Mob = "tengu", Camp = "TenguCrags", Count = 8, Text = "Slay tengu at the Tengu Crags" },
				{ Type = "Collect", Item = "Stolen Lantern-Flame", Mob = "tengu", Camp = "TenguCrags", Chance = 0.45, Count = 4, Text = "Recover stolen lantern-flames in the Tengu Crags" },
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 140, GoldScale = true, Essence = 35, Echo = { "FoxfireWisp", "KitsuneBi", "SwapStep" } },
}

defs.yo_moonbridge = {
	Kind = "Story", Zone = "Yomi", Order = 4, Level = 18, MinLevel = 16, Requires = { "yo_tengu" },
	Name = "The Monk on the Moonbridge",
	Giver = "Tetsuo", TurnIn = "Jokai",
	Summary = "A monk who sits on the Moonbridge hears the wind's prayers. Lately the kamaitachi winds carry strange ones.",
	Offer = {
		"The tengu were carrying the flames east, toward the Moonbridge. There's a monk who sits on that bridge. Has done for years.",
		"Jōkai sees everything that crosses. Ask him what's been crossing at night.",
	},
	Progress = { "The Moonbridge, east along the road. You'll know him: he's the one not moving." },
	Complete = {
		"Let me read them. ...'For She Who Rises. For the morning that stays.' The same prayer on every slip.",
		"Someone taught the kamaitachi to carry prayers, the way a monk carries a bowl. That is a priest's trick, Godforged. A dawn-priest.",
	},
	Steps = {
		{
			Text = "Find the monk on the Moonbridge.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Yomi_Moonbridge", Text = "Attune the Moonbridge waypoint" },
				{
					Type = "Talk", Npc = "Jokai", Text = "Speak with Jōkai on the bridge",
					Choice = "Tetsuo sent me. What crosses this bridge at night?",
					Lines = {
						"Wind. Mostly wind. But the wind has started praying, and the wind does not know any prayers.",
						"The kamaitachi, the sickle-weasels, run through here at night. Paper slips are caught in their fur. Bring me some.",
					},
					Replies = {
						{ Text = "Weasels that pray?", Lines = { "Weasels that carry prayers. Like a letter does not write itself, champion." } },
						{ Text = "Did a pilgrim with ash on his hands come through?", Lines = {
							"A man in pale linen crossed at the new moon. He bowed to the river. He was the only one who ever did.",
							"I liked him. That is why I remember him. I wish I hadn't.",
						} },
					},
				},
			},
		},
		{
			Text = "Catch the praying winds.",
			Objectives = {
				{ Type = "Kill", Mob = "kamaitachi", Camp = "TenguCrags", Count = 8, Text = "Slay kamaitachi in the Tengu Crags" },
				{ Type = "Collect", Item = "Torn Prayer Slip", Mob = "kamaitachi", Camp = "TenguCrags", Chance = 0.5, Count = 5, Text = "Collect torn prayer slips in the Tengu Crags" },
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 150, GoldScale = true, Essence = 40, Runes = { { Id = "Quickening", Count = 1 } } },
}

defs.yo_silk = {
	Kind = "Story", Zone = "Yomi", Order = 6, Level = 20, MinLevel = 19, Requires = { "yo_graves" },
	Name = "Silk and Ash",
	Giver = "Kiyoko", TurnIn = "Hoshiko",
	Summary = "The jorogumo of Silk Hollow have been wrapping something in their cocoons. Kiyoko's dead say the dawn-priest went in.",
	Offer = {
		"One of the jiangshi I sealed still had words in it. 'The pale man went into the bamboo, to the spiders.' Silk Hollow.",
		"The jorogumo wrap what they love in silk. Cut the cocoons open, champion. I'd like to know what a spider loves.",
	},
	Progress = { "Silk Hollow, north of the road past the Moonbridge. Don't follow any pretty lights." },
	Complete = {
		"Ash. Inside every cocoon, ash, and a burnt-out jar. The jorogumo were keeping his empties.",
		"He was refilling jars here, with what he drained from our lanterns. That's why the road went dark so fast.",
		"Thank you. The kami are angry, but at least now they're angry at the right person.",
	},
	Steps = {
		{
			Text = "Cut into Silk Hollow.",
			Objectives = {
				{ Type = "Kill", Mob = "jorogumo", Camp = "SilkHollow", Count = 8, Text = "Slay jorogumo in Silk Hollow" },
				{
					Type = "Interact", Object = "Cocoon", Prompt = "Cut open", Name = "Silk Cocoon",
					Positions = { v(196, -210), v(226, -222), v(206, -240) },
					Text = "Cut open the silk cocoons in Silk Hollow",
				},
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 160, GoldScale = true, Essence = 40, Item = { Rarity = "Rare", Slot = "Gloves" } },
}

defs.yo_graves = {
	Kind = "Story", Zone = "Yomi", Order = 5, Level = 19, MinLevel = 18, Requires = { "yo_moonbridge" },
	Name = "Lanterns for the Dead",
	Giver = "Jokai", TurnIn = "Kiyoko",
	Summary = "With the lanterns gone the Restless Graves have opened. An onmyōji is holding them alone.",
	Offer = {
		"The prayers on the wind blow from the east, over the Restless Graves. With the lanterns gone, the jiangshi are up and hopping.",
		"An exorcist named Kiyoko holds them back with salt and stubbornness. Go to her before she runs out of either. The dead may know where the pale man went.",
	},
	Progress = { "The Restless Graves, east along the graveyard trail. Kiyoko will be the one shouting." },
	Complete = {
		"Sealed. All of them. You place an ofuda like a carpenter places a nail. It's oddly beautiful.",
		"They'll sleep now, until someone gives them back their road. Take this. Frost runes keep the dead slow. And the living.",
	},
	Steps = {
		{
			Text = "Find the exorcist at the graves.",
			Objectives = {
				{
					Type = "Talk", Npc = "Kiyoko", Text = "Speak with the onmyōji Kiyoko",
					Choice = "Jōkai sent me to help hold the graves.",
					Lines = {
						"The monk sent one person? Good. One competent person is worth ten panicking ones.",
						"Put them down, then seal the open graves before they climb out again. Here, my ofuda. Don't smudge the ink.",
					},
				},
			},
		},
		{
			Text = "Put the dead back to rest.",
			Objectives = {
				{ Type = "Kill", Mob = "jiangshi", Camp = "RestlessGraves", Count = 10, Text = "Lay jiangshi to rest in the Restless Graves" },
				{
					Type = "Interact", Object = "Seal", Prompt = "Place a seal", Name = "Open Grave",
					Positions = { v(139, 158), v(209, 158), v(190, 230) },
					Text = "Seal the open graves in the Restless Graves",
				},
			},
		},
	},
	Rewards = { XpPct = 0.48, Gold = 180, GoldScale = true, Essence = 45, Runes = { { Id = "Frost", Count = 1 } } },
}

defs.yo_sake = {
	Kind = "Story", Zone = "Yomi", Order = 7, Level = 23, MinLevel = 21, Requires = { "yo_silk" },
	Name = "Sake for a Demon",
	Giver = "Hoshiko", TurnIn = "Gonbei",
	Summary = "The oni on the eastern steps are drinking a sake that glows. Take some, and find a brewer who can name it.",
	Offer = {
		"Kiyoko sent this from the graves: a sake cup, found in a jiangshi's sleeve. It glows. The dead don't drink, Godforged.",
		"The oni on the Oni Steps have barrels of it. Take some, look round their ruined shrine, and bring it to the brewer Gonbei in town.",
	},
	Progress = { "The Oni Steps, east, past the graves. Don't drink anything they offer you." },
	Complete = {
		"Give it here. ...That's not rice. That's not even sake. That's sunrise, poured into a barrel and left to sweeten.",
		"Whoever brewed this is a genius and a monster. Ten parts dawn, one part sake, and no part shame.",
		"Drink one cup and you'd swear the morning would never end. Drink a barrel and you'd do anything to keep it that way.",
	},
	Steps = {
		{
			Text = "Raid the Oni Steps.",
			Objectives = {
				{ Type = "Kill", Mob = "oni", Camp = "OniSteps", Count = 6, Text = "Slay oni on the Oni Steps" },
				{ Type = "Collect", Item = "Dawn-Brewed Sake", Mob = "oni", Chance = 0.5, Count = 4, Text = "Take glowing sake from the oni of the Oni Steps" },
				{ Type = "Explore", Position = v(436, 44), Radius = 20, Text = "Search the oni's ruined shrine" },
			},
		},
	},
	Rewards = { XpPct = 0.5, Gold = 200, GoldScale = true, Essence = 50, Item = { Rarity = "Rare", Slot = "Ring" } },
}

defs.yo_brewed_dawn = {
	Kind = "Story", Zone = "Yomi", Order = 8, Level = 24, MinLevel = 23, Requires = { "yo_sake" },
	Name = "Brewed from Morning",
	Giver = "Gonbei", TurnIn = "Hoshiko",
	Summary = "Tetsuo's lord drank a stranger's sake and walked off toward the oni. Show the captain what was in that cup.",
	Offer = {
		"There's a man in this town who's been asking every brewer on the road about a cup of sake that glowed. Tetsuo.",
		"Take him a barrel. He's waited a long time to know. Then tell Hoshiko. She'll know what it means for the dead.",
	},
	Progress = { "Tetsuo is at the east gate. He always is." },
	Complete = {
		"Dawn in a barrel, given to an oni king. While he drinks, his oni keep the road for the thief. The lanterns, the graves, all of it bought with sunrise.",
		"Shuten-dōji keeps his hall south of the pass. If the rest of the ember is anywhere on this road, it's in his cup.",
	},
	Steps = {
		{
			Text = "Show the captain the sake.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Tetsuo", Item = "Dawn-Brewed Sake", Text = "Deliver the dawn-brewed sake to Tetsuo",
					Choice = "Is this what your lord drank?",
					Lines = {
						"...Yes. The same glow. The same smell, like a morning after rain.",
						"A pilgrim poured it for him with ash on his hands. My lord laughed and walked to the oni, and the oni made him their cupbearer.",
						"Twelve years, Godforged. Now I know whose face to remember.",
					},
					Replies = {
						{ Text = "Is your lord still alive?", Lines = { "Alive. Serving sake to a demon, smiling. I don't know which is worse." } },
						{ Text = "We'll find the pilgrim.", Lines = { "You find him. I'll hold the road. Between us, he has nowhere to go but down." } },
					},
				},
			},
		},
		{
			Text = "Grow strong enough for the oni king.",
			Objectives = {
				{ Type = "ReachLevel", Level = 24, Text = "Reach level 24" },
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 200, GoldScale = true, Essence = 50 },
}

defs.yo_pass = {
	Kind = "Story", Zone = "Yomi", Order = 9, Level = 24, MinLevel = 23, Requires = { "yo_brewed_dawn" },
	Name = "The Thousand Lantern Pass",
	Giver = "Hoshiko", TurnIn = "Kurohane",
	Summary = "A tengu who refused the dawn-sake watches the northern pass. He knows the way into Shuten-dōji's hall.",
	Offer = {
		"A tengu sent word by crow. Kurohane, who would not drink with his brothers. He watches the Thousand Lantern Pass.",
		"He says the oni king's hall can't be stormed while his chieftains hold the steps. Go to the pass. Listen to the bird.",
	},
	Progress = { "The Thousand Lantern Pass, at the road's northern end." },
	Complete = {
		"The chieftains are down? Ka! Then the hall is open, and the king is too drunk to notice.",
		"Your pilgrim went north through my pass with a lantern that glowed like noon. He left the last jar with Shuten-dōji. As payment.",
	},
	Steps = {
		{
			Text = "Climb to the Thousand Lantern Pass.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Yomi_Pass", Text = "Attune the Thousand Lantern Pass waypoint" },
				{
					Type = "Talk", Npc = "Kurohane", Text = "Speak with the tengu Kurohane",
					Choice = "Hoshiko says you know the way to the oni king.",
					Lines = {
						"I know the way. I also know the way is full of oni chieftains with very large clubs.",
						"Break the chieftains on the Oni Steps. Without them, the king's hall is just a drunk in a big room.",
					},
					Replies = {
						{ Text = "Why didn't you drink the sake?", Lines = { "I don't like mornings. Never have. Tengu are night birds, little sun." } },
						{ Text = "Will your brothers forgive you?", Lines = { "When the sake runs out, they'll wake up with terrible headaches. Then they'll forgive me. Then they'll hit me." } },
					},
				},
			},
		},
		{
			Text = "Break the oni chieftains.",
			Objectives = {
				{ Type = "KillElite", Camp = "OniSteps", Count = 2, Text = "Slay oni chieftains (elites) on the Oni Steps" },
			},
		},
	},
	Rewards = { XpPct = 0.5, Gold = 220, GoldScale = true, Essence = 60, Item = { MinRarity = "Rare", Slot = "Boots" } },
}

defs.yo_shuten = {
	Kind = "Story", Zone = "Yomi", Order = 10, Level = 25, MinLevel = 24, Requires = { "yo_pass" },
	Name = "The Drunken King of Oni",
	Giver = "Kurohane", TurnIn = "Hoshiko",
	Summary = "Defeat Shuten-dōji in his sake hall, take back the Dawn-Lantern, and follow the ember's trail below the Yomi Shrine.",
	Offer = {
		"The hall is south of the old shrine, up the sake steps. Shuten-dōji sits on his barrels with the Dawn-Lantern in his lap.",
		"Take it from him. Then go under the Yomi Shrine: whatever the pilgrim left down there is still burning.",
	},
	Progress = { "The king first. Then the lantern. Then the shrine. Ka, it's a long night." },
	Complete = {
		"The Dawn-Lantern. Hold it up... no, don't, the dead will follow you home.",
		"Shuten-dōji is broken, his oni are sobering, and the road is lit from Kagerō to the pass. You did this, Godforged.",
		"But the ember isn't here. The pilgrim took the heart of it north, into the Fields of Asphodel, where the Greek dead forget the sun. Rest first. Then follow.",
	},
	Steps = {
		{
			Text = "Defeat Shuten-dōji.",
			Objectives = {
				{ Type = "KillBoss", Boss = "ShutenDoji", Text = "Defeat Shuten-dōji in his sake hall" },
			},
		},
		{
			Text = "Take the Dawn-Lantern.",
			Objectives = {
				{ Type = "Interact", Object = "Item", Prompt = "Take", Name = "The Dawn-Lantern", Position = v(-70, -232), Text = "Take the Dawn-Lantern from the sake hall" },
			},
		},
		{
			Text = "Descend beneath the Yomi Shrine.",
			Objectives = {
				{ Type = "Dungeon", Dungeon = "Yomi", Text = "Clear the depths beneath the Yomi Shrine" },
			},
		},
	},
	Rewards = {
		XpPct = 0.6, Gold = 450, GoldScale = true, Essence = 120, Item = { MinRarity = "Rare" },
		Echo = { "ShrineGates", "InkStep", "OrenBrushstroke", "Seal" }, Runes = { { Id = "Echo", Count = 1 } },
	},
}

----------------------------------------------------------------------------------------------------
-- Zone 3 story: Chapter III "The Pale Fields" (Asphodel, levels 25-35 since wave 5; wave 4, builder D)
--
-- The Greek dead of Asphodel drink a little of Lethe every day, enough to forget the sun. Sennu brought the last of
-- the Dawn-Ember here and fed it with the shades' memories of sunrise: the meadows forget faster than they should, the
-- furies hunt the wrong people, and Cerberus's whelps grow fat on dawn-light. Above, the days never shorten, so the
-- Pale Queen is stuck in her endless spring and her hound forgets whose dog he is. The champion finds Sennu fading
-- into a shade, breaks Cerberus's hold on the depths, and learns where She Who Rises is climbing: Olympus.
----------------------------------------------------------------------------------------------------

defs.as_crossing = {
	Kind = "Story", Zone = "Asphodel", Order = 1, Level = 25, MinLevel = 24, Requires = { "yo_shuten" },
	Name = "Where the Lanterns End",
	Giver = "Hoshiko", TurnIn = "Kallista",
	Summary = "The ember's trail runs north through the pass into the Fields of Asphodel. Find the temple town of Lethe's Landing.",
	Offer = {
		"Past the Thousand Lantern Pass the road stops being ours. The Greek dead live there, in fields of pale flowers.",
		"There's a temple town on the far side, Lethe's Landing. Its hierophant will help you, if she remembers to.",
	},
	Progress = { "North through the pass. Keep the Dawn-Lantern covered." },
	Complete = {
		"A living Godforged with a lantern full of morning. You're very bright. Please stand a little further from the shades.",
		"I am Kallista. If you've come for the man with ash on his hands, you're late. He's been here a season, and he's forgetting fast.",
	},
	Steps = {
		{
			Text = "Leave the Lantern Road by the northern pass.",
			Objectives = {
				{ Type = "Explore", Zone = "Yomi", Position = v(360, -370), Radius = 24, Text = "Reach the northern exit of the Thousand Lantern Pass" },
			},
		},
		{
			Text = "Find Lethe's Landing.",
			Objectives = {
				{ Type = "Explore", Position = v(-300, 230), Radius = 30, Text = "Enter the temple town of Lethe's Landing" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 220, GoldScale = true, Essence = 50 },
}

defs.as_shades = {
	Kind = "Story", Zone = "Asphodel", Order = 2, Level = 25, MinLevel = 24, Requires = { "as_crossing" },
	Name = "The Forgetting Meadow",
	Giver = "Kallista", TurnIn = "Kallista",
	Summary = "The shades of the meadow are forgetting too fast and turning hungry. Kallista wants their lost memories back.",
	Offer = {
		"Shades forget slowly. A face a year, a name a decade. In the meadow east of town they're forgetting in days.",
		"When a shade forgets everything, it gets hungry for everything. Quiet them. Catch the memories they shed, before the wind takes them.",
	},
	Ask = {
		{ Text = "What does a memory look like?", Lines = { "A little light, like a moth. Warm. They always remember the sun last." } },
	},
	Progress = { "The Shade Meadow, east of the town walls." },
	Complete = {
		"Look at them. Every one of these is a sunrise. Somebody's last morning before they died.",
		"Something is drinking the shades' memories of dawn, and only the dawn. Not their mothers, not their names. Just the sunrise.",
	},
	Steps = {
		{
			Text = "Quiet the Shade Meadow.",
			Objectives = {
				{ Type = "Kill", Mob = "shade", Camp = "ShadeMeadow", Count = 10, Text = "Quiet hungry shades in the Shade Meadow" },
				{ Type = "Collect", Item = "Shade-Memory", Mob = "shade", Camp = "ShadeMeadow", Chance = 0.5, Count = 5, Text = "Catch drifting shade-memories in the Shade Meadow" },
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 240, GoldScale = true, Essence = 55 },
}

defs.as_hoplites = {
	Kind = "Story", Zone = "Asphodel", Order = 3, Level = 26, MinLevel = 25, Requires = { "as_shades" },
	Name = "Oath of the Barrows",
	Giver = "Kallista", TurnIn = "Kallista",
	Summary = "The hoplites of the barrows have broken their tombs and march on nothing. Put them down and re-seal the barrows.",
	Offer = {
		"The barrow-hoplites swore an oath to guard the fields until the sun came down here. A joke, from a gentler age.",
		"Then the shades started remembering sunrise wrong, and the hoplites took it for a summons. Re-seal the barrows before they march on the town.",
	},
	Progress = { "The Hoplite Barrows, along the Mourning Way east." },
	Complete = {
		"Sealed, and the oath with them. They'll dream of their war again. It's kinder than marching.",
		"Take this helm. It belonged to a hoplite who no longer remembers he owned it.",
	},
	Steps = {
		{
			Text = "Break the march and seal the barrows.",
			Objectives = {
				{ Type = "Kill", Mob = "skeletal_hoplite", Camp = "HopliteBarrows", Count = 8, Text = "Slay skeletal hoplites at the barrows" },
				{
					Type = "Interact", Object = "Seal", Prompt = "Re-seal", Name = "Broken Barrow Door",
					Positions = { v(66, 256), v(146, 248), v(126, 198) },
					Text = "Re-seal the broken barrow doors",
				},
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 250, GoldScale = true, Essence = 60, Item = { Rarity = "Rare", Slot = "Helm" } },
}

defs.as_ferry = {
	Kind = "Story", Zone = "Asphodel", Order = 4, Level = 28, MinLevel = 26, Requires = { "as_hoplites" },
	Name = "The Ferryman's Price",
	Giver = "Kallista", TurnIn = nil,
	Summary = "Charon ferries everyone who crosses the river. He'll remember a pale pilgrim, for the right price.",
	Offer = {
		"Charon sees everyone who crosses. He has never forgotten a face; he says it's bad for business.",
		"He'll want paying. Take him this silver obol from the temple. Don't let him tell you it's the wrong size.",
	},
	Progress = { "Ferryman's Crossing, north-east over the river." },
	Complete = {
		"An obol, paid fair. Now I'll talk.",
	},
	Steps = {
		{
			Text = "Find the ferryman.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Asphodel_Ferry", Text = "Attune the Ferryman's Crossing waypoint" },
				{
					Type = "Deliver", Npc = "Charon", Item = "Silver Obol", Text = "Pay Charon the silver obol",
					Choice = "Kallista sends your fare. Tell me about the pale pilgrim.",
					Lines = {
						"Silver. From the temple. She always overpays. ...The pilgrim? Linen, ash, a lantern like a little sun.",
						"He crossed to the north bank, toward the Furies' rise and the old temple. Didn't pay. I've been waiting to mention it to someone.",
						"The furies took an interest in him. They take an interest in debts.",
					},
					Replies = {
						{ Text = "He crossed without paying?", Lines = { "He waded. Through Lethe. Up to his chest. Whatever he remembered going in, he didn't come out with." } },
						{ Text = "Do you ever rest?", Lines = { "I rested once, in the Bronze Age. A hero stole the boat. Never again." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 260, GoldScale = true, Essence = 60, Runes = { { Id = "Aegis", Count = 1 } } },
}

defs.as_furies = {
	Kind = "Story", Zone = "Asphodel", Order = 5, Level = 29, MinLevel = 28, Requires = { "as_ferry" },
	Name = "What the Furies Hunt",
	Giver = "Charon", TurnIn = "Charon",
	Summary = "The Erinyes on the north bank have been hunting the innocent. Find out who set them on the wrong scent.",
	Offer = {
		"The furies hunt oath-breakers and kin-killers. Lately they've been chasing ordinary shades round the meadow. Bad for my business.",
		"Their rise is west of here, past the temple. Thin them out, and look at their altar. Furies keep a list. Somebody's name is on it.",
	},
	Progress = { "Furies' Rise, north-west. They screech; that's how you'll know." },
	Complete = {
		"The altar's list had one name scratched out and a new one burned in. Every shade who ever watched a sunrise.",
		"Somebody told the furies that remembering the dawn is a crime. They believed it. Furies are very literal.",
	},
	Steps = {
		{
			Text = "Climb the Furies' Rise.",
			Objectives = {
				{ Type = "Kill", Mob = "erinyes", Camp = "FuriesRise", Count = 8, Text = "Slay Erinyes on the Furies' Rise" },
				{ Type = "KillElite", Camp = "FuriesRise", Count = 1, Text = "Slay an elder fury (elite)" },
				{ Type = "Explore", Position = v(-250, -220), Radius = 18, Text = "Read the furies' altar" },
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 280, GoldScale = true, Essence = 70, Item = { Rarity = "Rare", Slot = "Amulet" } },
}

defs.as_pale_temple = {
	Kind = "Story", Zone = "Asphodel", Order = 6, Level = 30, MinLevel = 29, Requires = { "as_furies" },
	Name = "The Empty Throne",
	Giver = "Charon", TurnIn = "Phaedra",
	Summary = "The Pale Queen's temple stands empty. Its keeper may know why the days above have stopped ending.",
	Offer = {
		"The pilgrim went to the Pale Queen's temple after the furies. Didn't come out. Not as himself, anyway.",
		"Phaedra keeps the place. Light the Queen's brazier when you go in; she's fussy about manners.",
	},
	Progress = { "The Temple of the Pale Queen, west of the crossing." },
	Complete = {
		"You lit the brazier. Thank you. Nobody has in months; the shades forget how.",
		"The Queen is stuck above in an endless spring. Without her, her hound in the north court no longer knows whose dog he is.",
	},
	Steps = {
		{
			Text = "Go to the Temple of the Pale Queen.",
			Objectives = {
				{ Type = "Waypoint", Waypoint = "Asphodel_Temple", Text = "Attune the Temple of the Pale Queen waypoint" },
				{ Type = "Interact", Object = "Brazier", Prompt = "Light", Name = "The Pale Queen's Brazier", Position = v(-150, -180), Text = "Light the Pale Queen's brazier" },
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 290, GoldScale = true, Essence = 70 },
}

defs.as_whelps = {
	Kind = "Story", Zone = "Asphodel", Order = 7, Level = 31, MinLevel = 30, Requires = { "as_pale_temple" },
	Name = "Whelps of the Three-Headed",
	Giver = "Phaedra", TurnIn = "Phaedra",
	Summary = "Cerberus's whelps in the kennels are growing fat and bright. Someone has been feeding them dawn-light.",
	Offer = {
		"Cerberus's pups live in the kennels across the river, south-east. They used to be the size of goats. Now they're the size of carts.",
		"Somebody has been feeding them light. Thin the litter, and bring me their collars. Collars remember who fastened them.",
	},
	Progress = { "The Whelp Kennels, over the east bridge. Bring a big stick." },
	Complete = {
		"Scorched. Every collar, burned in the shape of a hand. Small hands, ash in the creases.",
		"He fed the dawn to the pups so their father would follow the light instead of the Queen. Clever. Cruel. Both at once.",
	},
	Steps = {
		{
			Text = "Thin the litter.",
			Objectives = {
				{ Type = "Kill", Mob = "cerberus_whelp", Camp = "WhelpKennels", Count = 10, Text = "Slay Cerberus whelps in the kennels" },
				{ Type = "Collect", Item = "Ember-Scorched Collar", Mob = "cerberus_whelp", Camp = "WhelpKennels", Chance = 0.4, Count = 3, Text = "Take ember-scorched collars in the Whelp Kennels" },
			},
		},
	},
	Rewards = { XpPct = 0.48, Gold = 300, GoldScale = true, Essence = 75, Echo = { "Shadowstep", "UmbralHook", "Fade" } },
}

defs.as_sennu = {
	Kind = "Story", Zone = "Asphodel", Order = 8, Level = 33, MinLevel = 31, Requires = { "as_whelps" },
	Name = "Ash and Asphodel",
	Giver = "Phaedra", TurnIn = "Kallista",
	Summary = "Brother Sennu is here, in the temple's shadow, fading into a shade. Ask him what he did with the ember before he forgets.",
	Offer = {
		"There's a shade by my temple who was warm when he arrived. He still smells of incense and ash. He's forgetting, very fast.",
		"If you want answers from him, ask now. Tomorrow he won't remember the question.",
	},
	Progress = { "He's just west of the temple doors. Be gentle. Or don't. He won't remember either way." },
	Complete = {
		"He gave the ember to Cerberus. To guard. And then he waded into Lethe to forget he'd done it.",
		"He made himself a shade so no one could make him tell. It almost worked. You were faster than the river.",
	},
	Steps = {
		{
			Text = "Speak with the fading pilgrim.",
			Objectives = {
				{
					Type = "Talk", Npc = "SennuShade", Text = "Speak with the shade of Brother Sennu",
					Choice = "Sennu. It's me. The Godforged from Helios' Rest.",
					Lines = {
						"Helios... Rest. A town with a spring. I blessed a wagon there. Did the wagon come home?",
						"I carried a sunrise. I gave the heart of it to the great dog in the north, to guard while She climbed.",
						"She is so close now, champion. She is climbing the mountain where the gods sit. When she reaches the top, the morning will never end.",
					},
					Replies = {
						{ Text = "The wagon didn't come home. Sefu died for your sunrise.", Lines = {
							"Sefu... I know that name. I wish I didn't. Please, let me forget it. Let me forget it.",
						} },
						{ Text = "I forgive you.", Lines = {
							"Do you? How strange. I don't remember enough to forgive myself. Peace, champion. Peace and... light. Yes. Light.",
						} },
						{ Text = "Which mountain?", Lines = {
							"The one with the gods on top. Gold, and cloud, and thrones. She says the view will be lovely.",
						} },
					},
				},
			},
		},
		{
			Text = "Bring Sennu's words to the fountain of Lethe.",
			Objectives = {
				{ Type = "Explore", Position = v(-330, 196), Radius = 16, Text = "Return to the fountain of Lethe in town" },
			},
		},
	},
	Rewards = { XpPct = 0.5, Gold = 320, GoldScale = true, Essence = 80, Item = { MinRarity = "Rare", Slot = "Relic" } },
}

defs.as_colonnade = {
	Kind = "Story", Zone = "Asphodel", Order = 9, Level = 34, MinLevel = 33, Requires = { "as_sennu" },
	Name = "The Sorrowing Colonnade",
	Giver = "Kallista", TurnIn = "Kallista",
	Summary = "The lemures of the Sorrowing Colonnade guard the way to Cerberus's court. Clear the stoa before you face the hound.",
	Offer = {
		"Cerberus's court lies north, behind the Sorrowing Colonnade. The lemures there are the angriest dead in the fields.",
		"They wail. They wail all day. Break their hold on the stoa, and bring me their laments; I'll bottle them for the river.",
	},
	Progress = { "The Sorrowing Colonnade, north-east. Cover your ears." },
	Complete = {
		"Lament after lament. All the same song: a morning that won't end, and no night to rest in.",
		"The way to the court is open. Rest, Godforged. The hound does not.",
	},
	Steps = {
		{
			Text = "Break the Sorrowing Colonnade.",
			Objectives = {
				{ Type = "Kill", Mob = "lemure", Camp = "SorrowingColonnade", Count = 10, Text = "Slay lemures in the colonnade" },
				{ Type = "KillElite", Camp = "SorrowingColonnade", Count = 2, Text = "Slay the colonnade's elite guardians" },
				{ Type = "Collect", Item = "Lemure's Lament", Mob = "lemure", Camp = "SorrowingColonnade", Chance = 0.4, Count = 4, Text = "Gather lemures' laments in the Sorrowing Colonnade" },
			},
		},
	},
	Rewards = { XpPct = 0.52, Gold = 340, GoldScale = true, Essence = 90, Item = { Rarity = "Rare", Slot = "Chest" } },
}

defs.as_cerberus = {
	Kind = "Story", Zone = "Asphodel", Order = 10, Level = 35, MinLevel = 34, Requires = { "as_colonnade" },
	Name = "Three Heads, One Dawn",
	Giver = "Kallista", TurnIn = "Kallista",
	Summary = "Bring down Cerberus, let Sennu make his last choice, and take the Dawn-Ember's heart back from the Asphodel Depths.",
	Offer = {
		"Cerberus guards the heart of the ember in his court, north of the colonnade. Three heads, each of them sure it's the good dog.",
		"Break him. Then the depths below the north gate. And Godforged... go to Sennu one last time. He deserves to choose how he forgets.",
	},
	Ask = {
		{ Text = "Will Cerberus forgive me?", Lines = { "He's a dog. Bring him something to chew when it's over. He'll forgive you before you've stopped bleeding." } },
	},
	Progress = { "The hound, the pilgrim, the depths. In that order, if you value your skin." },
	Complete = {
		"The heart of the ember. It's so small. A whole world's mornings, and it fits in your palm.",
		"But listen to it. It's humming. It's calling to the rest of itself, and the rest of itself is very high up.",
		"She Who Rises is climbing Olympus, Godforged. When she reaches the top she stops being a goddess and becomes the sky. Rest. Then climb after her.",
	},
	Steps = {
		{
			Text = "Defeat Cerberus.",
			Objectives = {
				{ Type = "KillBoss", Boss = "Cerberus", Text = "Defeat Cerberus in his court" },
			},
		},
		{
			Text = "See Sennu one last time.",
			Objectives = {
				{
					Type = "Talk", Npc = "SennuShade", Text = "Speak with Sennu's shade", SetFlag = "SennuForgotten",
					Choice = "Cerberus is down, Sennu. It's over.",
					Lines = {
						"Over... yes. I feel it. The warm thing I carried is quiet now.",
						"Kallista says I may drink once more and forget all of it. The jars, the scout, the dawn. Even her.",
						"Thank you for remembering for me, champion. Peace... and light.",
					},
				},
			},
		},
		{
			Text = "Descend into the Asphodel Depths.",
			Objectives = {
				{ Type = "Dungeon", Dungeon = "Asphodel", Text = "Clear the Asphodel Depths" },
			},
		},
	},
	Rewards = {
		XpPct = 0.6, Gold = 600, GoldScale = true, Essence = 150, Item = { MinRarity = "Legendary" },
		Echo = { "Nightfall", "ShadowBlades", "BlackTithe", "Petrify" }, Runes = { { Id = "Sunder", Count = 1 } },
	},
}

----------------------------------------------------------------------------------------------------
-- Side questlines: Sunscorched Outskirts (wave 4, builder D)
----------------------------------------------------------------------------------------------------

-- "Djedi's Ledger": the caravan master's stolen ledger, and what it says about a certain pilgrim's shopping
defs.os_side_ledger_1 = {
	Kind = "Side", Line = "Djedi's Ledger", Zone = "Outskirts", Order = 1, Level = 2, MinLevel = 2,
	Name = "A Merchant's Misfortune",
	Giver = "Merchant", TurnIn = "Merchant",
	Summary = "Djedi's ledger has gone missing, and with it a year of debts owed to him. Ibi says he saw where it went.",
	Offer = {
		"Disaster, champion! My ledger! Every debt, every discount, every lie I told a customer, gone!",
		"That urchin Ibi swears he saw it go. Ask him, then get it back. I'll pay. Generously. Within reason.",
	},
	Progress = { "Have you found my ledger? Every hour it's gone, someone forgets they owe me money." },
	Complete = {
		"My pages! Chewed, sandy, smelling of jackal... and legible! Mostly legible.",
		"You have saved a man's livelihood and several men's debts. Here. A merchant's thanks, honestly weighed.",
	},
	Steps = {
		{
			Text = "Ask Ibi what he saw.",
			Objectives = {
				{
					Type = "Talk", Npc = "Ibi", Text = "Ask Ibi about the ledger",
					Choice = "Djedi says you saw who took his ledger.",
					Lines = {
						"A jackal! A big one! It grabbed a satchel off his cart and ran for the ravine. I chased it! A bit. Not far.",
						"The pages flew everywhere. The jackals kept them. I think they like the smell of ink.",
					},
				},
			},
		},
		{
			Text = "Recover the ledger's pages.",
			Objectives = {
				{ Type = "Collect", Item = "Torn Ledger Page", Mob = "anubite_jackal", Camp = "JackalRavine", Chance = 0.5, Count = 5, Text = "Take ledger pages back from the jackals in the Jackal Ravine" },
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 40, GoldScale = true, Essence = 10 },
}

defs.os_side_ledger_2 = {
	Kind = "Side", Line = "Djedi's Ledger", Zone = "Outskirts", Order = 2, Level = 4, MinLevel = 2, Requires = { "os_side_ledger_1" },
	Name = "Creative Accounting",
	Giver = "Merchant", TurnIn = "Merchant",
	Summary = "The ledger lists three crates lost in the Dune Fringe. Djedi would very much like them found before anyone asks what was in them.",
	Offer = {
		"Ahem. The ledger mentions three crates. Lost in a sandstorm in the Dune Fringe. Perfectly ordinary crates.",
		"Find them before the wraiths do. And if anyone asks, they contained dates. Lovely dates.",
	},
	Ask = {
		{ Text = "What's really in the crates?", Lines = { "Resin. Lamp oil. Some very old jars. A pilgrim paid double for them, and I don't ask pilgrims questions." } },
	},
	Progress = { "Three crates, half-buried east of town. Dates. Definitely dates." },
	Complete = {
		"Empty? All of them? Someone got there first.",
		"...Resin and jars, gone. And now I remember who bought the first lot. Gentle fellow. Always smelled of smoke.",
	},
	Steps = {
		{
			Text = "Search the Dune Fringe.",
			Objectives = {
				{
					Type = "Interact", Object = "Chest", Prompt = "Search", Name = "Half-Buried Crate",
					Positions = { v(-140, 282), v(-120, 326), v(-180, 300) },
					Text = "Search Djedi's lost crates in the Dune Fringe",
				},
				{ Type = "Kill", Mob = "sand_wraith", Camp = "DuneFringe", Count = 5, Text = "Drive off the sand wraiths in the Dune Fringe" },
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 50, GoldScale = true, Essence = 12 },
}

defs.os_side_ledger_3 = {
	Kind = "Side", Line = "Djedi's Ledger", Zone = "Outskirts", Order = 3, Level = 5, MinLevel = 4, Requires = { "os_side_ledger_2" },
	Name = "Paid in Full",
	Giver = "Merchant", TurnIn = "Merchant",
	Summary = "Djedi's ledger shows Brother Sennu bought resin and canopic jars from him. Captain Nebet should see it.",
	Offer = {
		"I am an honest merchant. Mostly. And an honest merchant knows when his ledger has become evidence.",
		"Take it to Captain Nebet. Tell her I came forward of my own free will. Tell her it was your idea, if she frowns.",
	},
	Progress = { "Nebet. The ledger. My free will. In that order." },
	Complete = {
		"She frowned? She always frowns. Did she arrest me? No? Then it went well!",
		"Take this ring. I was saving it for a better customer, but you'll do. You'll more than do.",
	},
	Steps = {
		{
			Text = "Bring the ledger to the Watch.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Nebet", Item = "Djedi's Ledger", Text = "Deliver Djedi's ledger to Captain Nebet",
					Choice = "Djedi wants you to see his ledger.",
					Lines = {
						"Resin, forty measures. Canopic jars, twelve. Buyer: 'the holy brother'. Paid in gold, the week the priests started walking.",
						"Djedi sold the thief his tools and never asked why. I ought to throw him in the cistern.",
					},
					Replies = {
						{ Text = "He came forward on his own.", Lines = { "Did he. ...Fine. He keeps his tent, and he gives the Watch a discount. Forever." } },
						{ Text = "Throw him in the cistern.", Lines = { "Tempting. But the cistern's half salt, and I'd have to listen to him complain about it." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 70, GoldScale = true, Essence = 15, Item = { Rarity = "Magic", Slot = "Ring" } },
}

-- "Ibi the Brave": the caravan urchin wants to be a hero, and is determined you'll help
defs.os_side_ibi_1 = {
	Kind = "Side", Line = "Ibi the Brave", Zone = "Outskirts", Order = 1, Level = 2, MinLevel = 2,
	Name = "A Tooth for Ibi",
	Giver = "Ibi", TurnIn = "Ibi",
	Summary = "Ibi wants a real jackal tooth for his necklace. Every hero has one, apparently.",
	Offer = {
		"Every real hero has a jackal-tooth necklace. Everyone knows that! I asked Captain Nebet and she just sighed.",
		"Bring me jackal teeth? Three? Big ones? I'll be your squire forever. Or until dinner.",
	},
	Progress = { "Big teeth! Not the little front ones." },
	Complete = {
		"Whoa. WHOA. They're still pointy! Look, look, I'm a hero now!",
		"Here, you can have my lucky coin. It's not that lucky. I found it in a camel.",
	},
	Steps = {
		{
			Text = "Find teeth worthy of a hero.",
			Objectives = {
				{ Type = "Collect", Item = "Jackal Tooth", Mob = "anubite_jackal", Camp = "JackalRavine", Chance = 0.5, Count = 3, Text = "Collect jackal teeth in the Jackal Ravine" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 30, GoldScale = true, Essence = 8 },
}

defs.os_side_ibi_2 = {
	Kind = "Side", Line = "Ibi the Brave", Zone = "Outskirts", Order = 2, Level = 4, MinLevel = 2, Requires = { "os_side_ibi_1" },
	Name = "The Sphinx's Riddle",
	Giver = "Ibi", TurnIn = "Ibi",
	Summary = "Ibi has heard that heroes answer the sphinx's riddle. He'd like you to fetch the riddle so he can practise.",
	Offer = {
		"Real heroes answer the sphinx's riddle! But the sphinx is far and Tamit says I'm not allowed past the palms.",
		"Go to the sphinx at the crossing and find out the riddle? The scribe there knows everything. She told me so.",
	},
	Progress = { "Did you get the riddle? Is it hard? Is it about jackals?" },
	Complete = {
		"'What walks on four legs at dawn, two at noon and three at dusk?' ...A jackal with a stick!",
		"No? A Godforged! You crawled out of the ember, then walked, and later you'll be old with a staff! ...Also no? Hmm.",
	},
	Steps = {
		{
			Text = "Fetch the sphinx's riddle.",
			Objectives = {
				{ Type = "Explore", Position = v(-50, 40), Radius = 22, Text = "Visit the sphinx at the crossing" },
				{
					Type = "Talk", Npc = "Merit", Text = "Ask Merit for the sphinx's riddle",
					Choice = "A small boy wants to know the sphinx's riddle.",
					Lines = {
						"The riddle? I have it written down, of course. I have everything written down.",
						"'What walks on four legs at dawn, two at noon and three at dusk?' Don't tell him the answer. Let him enjoy being wrong.",
					},
					Replies = {
						{ Text = "What's the answer?", Lines = { "A person. Crawling, walking, then a cane. Sphinxes think old age is hilarious." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 35, GoldScale = true, Essence = 10 },
}

defs.os_side_ibi_3 = {
	Kind = "Side", Line = "Ibi the Brave", Zone = "Outskirts", Order = 3, Level = 6, MinLevel = 5, Requires = { "os_side_ibi_2" },
	Name = "Cadet of the Watch",
	Giver = "Ibi", TurnIn = "Ibi",
	Summary = "Ibi wants to join the Sunward Watch. Captain Nebet might allow it if a champion vouches for him and proves the flats are safer.",
	Offer = {
		"I've got a necklace AND a riddle. I'm ready for the Watch! But Captain Nebet won't listen to me. She listens to you.",
		"Ask her? Please? And maybe hunt some serpopards on the Hound Flats so the road's safe for cadets. Just a few.",
	},
	Progress = { "Did she say yes? Did she say maybe? Maybe is almost yes!" },
	Complete = {
		"I'm a CADET! A real one! I get to polish spears and carry water and everything!",
		"Here, take my old wooden sword's belt. I don't need it anymore. I'm going to have a real one. Eventually.",
	},
	Steps = {
		{
			Text = "Speak for Ibi.",
			Objectives = {
				{
					Type = "Talk", Npc = "Nebet", Text = "Ask Captain Nebet to take Ibi as a cadet",
					Choice = "Ibi wants to join the Watch.",
					Lines = {
						"Ibi. Of course. He's been following my patrols with a stick for a year.",
						"...He's brave. Braver than half my spears. Fine. Cadet. He carries water and he stays inside the walls.",
					},
					Replies = {
						{ Text = "He'll make a fine soldier.", Lines = { "He'll make a fine nuisance. Same thing, at his age." } },
						{ Text = "Isn't he too young?", Lines = { "Everyone's too young, Godforged. The desert didn't ask how old we were." } },
					},
				},
				{ Type = "Kill", Mob = "serpopard", Camp = "HoundFlats", Count = 4, Text = "Make the road safe for cadets: slay serpopards on the Hound Flats" },
			},
		},
	},
	Rewards = { XpPct = 0.28, Gold = 50, GoldScale = true, Essence = 12, Item = { Rarity = "Magic", Slot = "Belt" } },
}

-- "The Cold Spring": Helios' warm spring runs cold, and the half-buried shrine in the dunes is haunted
defs.os_side_spring_1 = {
	Kind = "Side", Line = "The Cold Spring", Zone = "Outskirts", Order = 1, Level = 1, MinLevel = 1,
	Name = "The Spring Runs Cold",
	Giver = "StashKeeper", TurnIn = "StashKeeper",
	Summary = "Old Menna says Helios' warm spring has turned cold. Feel the water yourself, and ask the water-bearer.",
	Offer = {
		"The spring has run warm since Helios watered his horses here. This morning I put my hand in it and it bit me with cold.",
		"Go and feel it. Then ask Tamit. She knows that water better than her own face.",
	},
	Progress = { "The oasis, west of the plaza. Then Tamit." },
	Complete = {
		"A ghost by the old shrine in the dunes? Hmph. Ghosts don't chill springs on their own. Somebody angered it.",
		"Thank you, champion. Have a little something from the vault. Don't tell the other depositors.",
	},
	Steps = {
		{
			Text = "Look into the cold spring.",
			Objectives = {
				{ Type = "Explore", Position = v(-368, 262), Radius = 14, Text = "Feel the spring's water at the oasis" },
				{
					Type = "Talk", Npc = "Tamit", Text = "Ask Tamit about the spring",
					Choice = "Old Menna says the spring runs cold.",
					Lines = {
						"It does! Since the new moon. And at night there's a light in the dunes, out by the half-buried shrine. A cold light.",
						"My grandmother said a priestess of Helios is buried out there. Maybe she's cold too.",
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 20, GoldScale = true, Essence = 6 },
}

defs.os_side_spring_2 = {
	Kind = "Side", Line = "The Cold Spring", Zone = "Outskirts", Order = 2, Level = 2, MinLevel = 1, Requires = { "os_side_spring_1" },
	Name = "Offerings in the Sand",
	Giver = "StashKeeper", TurnIn = "StashKeeper",
	Summary = "The half-buried shrine in the Dune Fringe is haunted. Make an offering, and put the restless wraiths around it to rest.",
	Offer = {
		"The old priestess's shrine, in the dunes. If she's restless, she wants something. The dead always want something.",
		"Take this bread and oil. Leave it at the shrine, and clear the wraiths off her doorstep while you're there.",
	},
	Progress = { "The half-buried shrine in the Dune Fringe, east of the gate." },
	Complete = {
		"The light went out over the dunes. And the spring... still cold, but less. Like a sigh.",
		"She took the offering, but she wants to speak to someone who reads light. That's Ithra.",
	},
	Steps = {
		{
			Text = "Calm the haunted shrine.",
			Objectives = {
				{ Type = "Interact", Object = "Shrine", Prompt = "Make an offering", Name = "Half-Buried Shrine", Position = v(-96, 254), Text = "Leave an offering at the half-buried shrine" },
				{ Type = "Kill", Mob = "sand_wraith", Camp = "DuneFringe", Count = 6, Text = "Lay the restless wraiths of the Dune Fringe to rest" },
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 30, GoldScale = true, Essence = 8 },
}

defs.os_side_spring_3 = {
	Kind = "Side", Line = "The Cold Spring", Zone = "Outskirts", Order = 3, Level = 4, MinLevel = 2, Requires = { "os_side_spring_2" },
	Name = "A Ghost of Helios",
	Giver = "StashKeeper", TurnIn = "StashKeeper",
	Summary = "The shrine's ghost wants a word with the Oracle. Ask Ithra what the priestess needs, and kindle Helios' brazier.",
	Offer = {
		"The ghost wants a light-reader. Go to Ithra. Then do whatever the ghost wants; ghosts are worse at waiting than I am.",
	},
	Progress = { "Ithra, then the brazier. The spring is still chilly." },
	Complete = {
		"Warm! The spring is warm again! I put my whole arm in it. My elbow hasn't been this happy in years.",
		"Take this ember rune. The vault's been keeping it warm for someone. Turns out it was you.",
	},
	Steps = {
		{
			Text = "Ask the Oracle about the ghost.",
			Objectives = {
				{
					Type = "Talk", Npc = "Oracle", Text = "Ask Ithra about the shrine's ghost",
					Choice = "There's a ghost at the old shrine in the dunes.",
					Lines = {
						"Neferu. She kept Helios' brazier lit for forty years and they buried her in the dunes when she died. I'd forgotten her name.",
						"The ember dimming woke her. She thinks the fire's gone out. Kindle the brazier by the shrine. She'll see it, and she'll rest.",
					},
					Replies = {
						{ Text = "Why would a ghost care about a brazier?", Lines = { "Forty years, champion. You'd care too. Some habits survive dying." } },
					},
				},
			},
		},
		{
			Text = "Kindle Helios' brazier.",
			Objectives = {
				{ Type = "Interact", Object = "Brazier", Prompt = "Kindle", Name = "Brazier of Helios", Position = v(-286, 190), Text = "Kindle the brazier by the shrine of Helios" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 45, GoldScale = true, Essence = 12, Runes = { { Id = "Ember", Count = 1 } } },
}

----------------------------------------------------------------------------------------------------
-- Side questlines: The Lantern Road (wave 4, builder D)
----------------------------------------------------------------------------------------------------

-- "The Lantern-Keeper's Round": Granny Ume's nightly round, with a Godforged to carry the pole
defs.yo_side_ume_1 = {
	Kind = "Side", Line = "The Lantern-Keeper's Round", Zone = "Yomi", Order = 1, Level = 16, MinLevel = 15, Requires = { "yo_snuffed_lanterns" },
	Name = "Wicks and Wax",
	Giver = "Ume", TurnIn = "Ume",
	Summary = "The lanterns along the graveyard trail are out. Granny Ume's knees won't take the walk tonight.",
	Offer = {
		"My knees say no tonight, and my knees have never once been wrong. The graveyard trail lanterns are out.",
		"Take my pole. Light, then bow. Light, then bow. If you forget to bow, the dead will tell me.",
	},
	Progress = { "South gate, then east along the graveyard trail." },
	Complete = {
		"I saw them go up from the wall. Three little lights, all in a row. You bowed, didn't you? I could tell.",
	},
	Steps = {
		{
			Text = "Relight the graveyard trail.",
			Objectives = {
				{
					Type = "Interact", Object = "Lantern", Prompt = "Relight", Name = "Trail Lantern",
					Positions = { v(-270, 186), v(-140, 152), v(40, 120) },
					Text = "Relight the lanterns along the graveyard trail",
				},
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 80, GoldScale = true, Essence = 20 },
}

defs.yo_side_ume_2 = {
	Kind = "Side", Line = "The Lantern-Keeper's Round", Zone = "Yomi", Order = 2, Level = 19, MinLevel = 18, Requires = { "yo_side_ume_1" },
	Name = "Sparks from the Sickle-Wind",
	Giver = "Ume", TurnIn = "Ume",
	Summary = "Ume's old trick: the sparks the kamaitachi strike off stones make the best wicks. She wants a pouchful.",
	Offer = {
		"When the kamaitachi run, their sickles strike sparks off the stones. Catch one and it burns for a year.",
		"My mother taught me that. Her mother taught her. Nobody taught the weasels; they're just like that.",
	},
	Progress = { "Sparks, from the sickle-weasels. Don't catch them with your bare hands. Well, you can. I wouldn't." },
	Complete = {
		"Lovely, lovely. These will last the winter. You're a better apprentice than my last three put together.",
	},
	Steps = {
		{
			Text = "Catch the sickle-wind's sparks.",
			Objectives = {
				{ Type = "Collect", Item = "Sickle-Wind Spark", Mob = "kamaitachi", Camp = "TenguCrags", Chance = 0.45, Count = 5, Text = "Catch sparks from the kamaitachi in the Tengu Crags" },
			},
		},
	},
	Rewards = { XpPct = 0.28, Gold = 100, GoldScale = true, Essence = 25, Runes = { { Id = "Storm", Count = 1 } } },
}

defs.yo_side_ume_3 = {
	Kind = "Side", Line = "The Lantern-Keeper's Round", Zone = "Yomi", Order = 3, Level = 23, MinLevel = 21, Requires = { "yo_side_ume_2" },
	Name = "The Last Lantern",
	Giver = "Ume", TurnIn = "Ume",
	Summary = "Ume has never lit the lanterns at the top of the Thousand Lantern Pass. She'd like them lit with her sparks, just once.",
	Offer = {
		"Sixty years, and I've never reached the top of the pass. My husband's lantern hangs up there. Somebody else always lit it.",
		"Take the new wicks. Light the two at the top. Then come and tell me how it looked.",
	},
	Progress = { "The top of the pass, champion. The last two lanterns before the gate." },
	Complete = {
		"Did it burn bright? Blue at the heart, gold at the edge? That's how his always burned.",
		"Thank you. Here, a wisp of foxfire I've kept since I was a girl. It never did me any good. Maybe it'll like you.",
	},
	Steps = {
		{
			Text = "Light the lanterns at the top of the pass.",
			Objectives = {
				{
					Type = "Interact", Object = "Lantern", Prompt = "Light", Name = "Pass Lantern",
					Positions = { v(372, -300), v(368, -262) },
					Text = "Light the last lanterns of the Thousand Lantern Pass",
				},
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 140, GoldScale = true, Essence = 40, Echo = { "FoxfireWisp", "KitsuneBi", "ShrineGates" } },
}

-- "Cucumbers and Kappa": Gonbei's war on the kappa, and an unlikely treaty
defs.yo_side_kappa_1 = {
	Kind = "Side", Line = "Cucumbers and Kappa", Zone = "Yomi", Order = 1, Level = 15, MinLevel = 15,
	Name = "Cucumber Thieves",
	Giver = "Gonbei", TurnIn = "Gonbei",
	Summary = "The kappa have stolen Gonbei's entire cucumber crop. He needs them back; the pickles for his sake-snacks depend on it.",
	Offer = {
		"Every cucumber! Gone! Do you know what sake is without pickles? Sad water, that's what.",
		"The kappa took them to their pond. South-east, past the koi. Bring back what they haven't eaten.",
	},
	Progress = { "The kappa pond. Bring me cucumbers, not excuses." },
	Complete = {
		"Slightly nibbled. Slightly wet. Perfectly picklable! Ho!",
	},
	Steps = {
		{
			Text = "Take back the cucumbers.",
			Objectives = {
				{ Type = "Collect", Item = "Gonbei's Cucumber", Mob = "kappa", Camp = "KappaShallows", Chance = 0.55, Count = 6, Text = "Take back Gonbei's cucumbers in the Kappa Shallows" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 70, GoldScale = true, Essence = 18 },
}

defs.yo_side_kappa_2 = {
	Kind = "Side", Line = "Cucumbers and Kappa", Zone = "Yomi", Order = 2, Level = 16, MinLevel = 15, Requires = { "yo_side_kappa_1" },
	Name = "A Bow for a Bow",
	Giver = "Gonbei", TurnIn = "Gonbei",
	Summary = "Hoshiko says kappa keep any promise sealed with a cucumber. Gonbei, reluctantly, wants to try diplomacy.",
	Offer = {
		"Hoshiko says if you leave a kappa a cucumber, it has to return the favour. Kappa manners. Very strict.",
		"So. Leave three of my good cucumbers by the pond. Bow. Kappa bow back, and the water spills out of their heads, and they get very polite.",
	},
	Ask = {
		{ Text = "What if they don't bow?", Lines = { "Then you hit them, and I keep my cucumbers. Diplomacy, Gonbei-style." } },
	},
	Progress = { "Three cucumbers, three spots round the pond, three bows." },
	Complete = {
		"They took them? And bowed? Ha! Then we're at peace. Cautious peace. Cucumber peace.",
	},
	Steps = {
		{
			Text = "Offer cucumbers at the pond.",
			Objectives = {
				{
					Type = "Interact", Object = "Item", Prompt = "Leave a cucumber", Name = "Pond Bank",
					Positions = { v(-104, 210), v(-160, 214), v(-130, 196) },
					Text = "Leave cucumber offerings round the kappa pond",
				},
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 80, GoldScale = true, Essence = 20 },
}

defs.yo_side_kappa_3 = {
	Kind = "Side", Line = "Cucumbers and Kappa", Zone = "Yomi", Order = 3, Level = 18, MinLevel = 16, Requires = { "yo_side_kappa_2" },
	Name = "The Kappa Treaty",
	Giver = "Gonbei", TurnIn = "Gonbei",
	Summary = "One old kappa refuses the cucumber peace. Defeat it, then have Hoshiko bless the treaty.",
	Offer = {
		"Bad news. One kappa, a big one, refuses the peace. Says cucumbers are beneath him. The nerve!",
		"Defeat that one, and take the treaty to Hoshiko. A shrine seal on a lotus leaf. Kappa respect paperwork.",
	},
	Progress = { "The big kappa first, then the shrine." },
	Complete = {
		"Sealed and blessed! The kappa get one cucumber a week, I get my crop, and nobody drowns anybody's horse. Historic!",
		"Here, the brewery's finest. Not the sake. The cup. The sake's for paying customers.",
	},
	Steps = {
		{
			Text = "Defeat the kappa who refused the peace.",
			Objectives = {
				{ Type = "KillElite", Camp = "KappaShallows", Count = 1, Text = "Defeat the elder kappa (an elite at the Kappa Shallows)" },
			},
		},
		{
			Text = "Bless the treaty.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Hoshiko", Item = "Kappa Treaty", Text = "Bring the kappa treaty to Hoshiko",
					Choice = "Gonbei and the kappa need your seal on a treaty.",
					Lines = {
						"A treaty. On a lotus leaf. Between a brewer and the kappa. ...I have been a priestess for twelve years and this is my favourite day.",
						"There. Sealed. The kami are laughing, but they're laughing kindly.",
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 110, GoldScale = true, Essence = 30, Item = { Rarity = "Rare", Slot = "Relic" } },
}

-- "Where Did Mio Go?": the weaver's daughter followed a pretty light into Silk Hollow
defs.yo_side_mio_1 = {
	Kind = "Side", Line = "Where Did Mio Go?", Zone = "Yomi", Order = 1, Level = 19, MinLevel = 18,
	Name = "A Red Ribbon",
	Giver = "Sayo", TurnIn = "Sayo",
	Summary = "Sayo's daughter Mio has been missing since dusk. Ume saw her on the road; find where she went.",
	Offer = {
		"Mio went out to watch the lanterns and didn't come back. She's seven. She thinks every light is a friend.",
		"Granny Ume walks the road every night. Ask her. Please, Godforged. I can't leave the loom; the shrine's paper is due and we'll starve.",
	},
	Progress = { "Ume, then the road. A red ribbon. You'll see it." },
	Complete = {
		"Her sandal. On the Silk trail. Oh, no, no... the jorogumo...",
		"She's alive. She has to be. Jorogumo keep what they like. Please. Bring her home.",
	},
	Steps = {
		{
			Text = "Ask the lantern-keeper.",
			Objectives = {
				{
					Type = "Talk", Npc = "Ume", Text = "Ask Granny Ume about Mio",
					Choice = "Have you seen Sayo's girl, Mio?",
					Lines = {
						"The little one with the ribbon? She was following a light. A pretty one, pale and blue, bobbing along the bamboo.",
						"I called to her. She waved. Lights on that path aren't lanterns, champion. They're bait.",
					},
				},
			},
		},
		{
			Text = "Follow Mio's trail.",
			Objectives = {
				{ Type = "Interact", Object = "Item", Prompt = "Pick up", Name = "A Small Sandal", Position = v(208, -100), Text = "Search the Silk trail for a sign of Mio" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 90, GoldScale = true, Essence = 22 },
}

defs.yo_side_mio_2 = {
	Kind = "Side", Line = "Where Did Mio Go?", Zone = "Yomi", Order = 2, Level = 21, MinLevel = 20, Requires = { "yo_side_mio_1" },
	Name = "Pretty Lights",
	Giver = "Sayo", TurnIn = "Sayo",
	Summary = "Mio is hiding somewhere near Silk Hollow. Clear the jorogumo hunting her, and bring her home.",
	Offer = {
		"Go, please. If the spiders have her, cut her loose. If they don't, find her before they do.",
	},
	Progress = { "Silk Hollow. Please hurry." },
	Complete = {
		"Mio! MIO! Oh, you're filthy, you're covered in silk, you're never leaving this house again.",
		"Thank you. Thank you. I don't have gold enough. I'll find a way. I'll weave you something. Something good.",
	},
	Steps = {
		{
			Text = "Clear the hunters.",
			Objectives = {
				{ Type = "Kill", Mob = "jorogumo", Camp = "SilkHollow", Count = 6, Text = "Slay the jorogumo hunting in Silk Hollow" },
			},
		},
		{
			Text = "Find Mio.",
			Objectives = {
				{
					Type = "Talk", Npc = "MioLost", Text = "Find Mio near Silk Hollow", SetFlag = "MioFound",
					Choice = "Mio? Your mother sent me. You're safe now.",
					Lines = {
						"...Mama sent you? You're not the spider lady? Promise?",
						"The lights were so pretty. Then they had faces. I hid in the bamboo for ages and ages.",
						"Can you carry me? My sandal's gone.",
					},
					Replies = {
						{ Text = "I found your sandal.", Lines = { "My sandal! You're the best Godforged. You're the only Godforged I know, but still." } },
						{ Text = "Don't follow strange lights again.", Lines = { "I won't. Not unless they're really, really pretty. ...Okay. I won't." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 120, GoldScale = true, Essence = 30 },
}

defs.yo_side_mio_3 = {
	Kind = "Side", Line = "Where Did Mio Go?", Zone = "Yomi", Order = 3, Level = 23, MinLevel = 21, Requires = { "yo_side_mio_2" },
	Name = "A Weaver's Thanks",
	Giver = "Sayo", TurnIn = "Sayo",
	Summary = "Sayo wants to weave you something good, out of the very thing that nearly took her daughter: jorogumo silk.",
	Offer = {
		"Jorogumo silk is the strongest thread there is. It nearly took Mio. Now it's going to keep you alive.",
		"Bring me silk from the spiders, and I'll weave you a robe no blade can easily cut. That's a weaver's promise.",
	},
	Progress = { "Silk, from Silk Hollow. Mio says hello. Mio, come away from the door." },
	Complete = {
		"Over, under, through. Done. Try it on. ...It suits you. Of course it does; I'm very good.",
	},
	Steps = {
		{
			Text = "Gather jorogumo silk.",
			Objectives = {
				{ Type = "Collect", Item = "Jorogumo Silk", Mob = "jorogumo", Camp = "SilkHollow", Chance = 0.5, Count = 6, Text = "Gather jorogumo silk in Silk Hollow" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 130, GoldScale = true, Essence = 30, Item = { Rarity = "Rare", Slot = "Chest" } },
}

----------------------------------------------------------------------------------------------------
-- Side questlines: Fields of Asphodel (wave 4, builder D)
----------------------------------------------------------------------------------------------------

-- "Ianthe's Lamp": a small shade looking for her mother among the asphodel
defs.as_side_ianthe_1 = {
	Kind = "Side", Line = "Ianthe's Lamp", Zone = "Asphodel", Order = 1, Level = 25, MinLevel = 25,
	Name = "A Lamp Gone Out",
	Giver = "Ianthe", TurnIn = "Ianthe",
	Summary = "Ianthe's mother said she'd wait by the flowers. Look for a sign of her in the Shade Meadow.",
	Offer = {
		"Mama came down first. She said, wait by the flowers, Ianthe. But the flowers are everywhere.",
		"She had a bronze hairpin with a little owl on it. Can you look in the meadow? The hungry shades scare me.",
	},
	Progress = { "The meadow, past the east gate. Look for the owl." },
	Complete = {
		"That's hers! The owl! She was there. She was really there.",
	},
	Steps = {
		{
			Text = "Search the Shade Meadow.",
			Objectives = {
				{ Type = "Interact", Object = "Item", Prompt = "Pick up", Name = "Bronze Owl Hairpin", Position = v(-60, 254), Text = "Find a sign of Ianthe's mother in the meadow" },
				{ Type = "Kill", Mob = "shade", Camp = "ShadeMeadow", Count = 6, Text = "Drive off the hungry shades in the Shade Meadow" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 150, GoldScale = true, Essence = 30 },
}

defs.as_side_ianthe_2 = {
	Kind = "Side", Line = "Ianthe's Lamp", Zone = "Asphodel", Order = 2, Level = 26, MinLevel = 25, Requires = { "as_side_ianthe_1" },
	Name = "Names on the Stelae",
	Giver = "Ianthe", TurnIn = "Ianthe",
	Summary = "The meadow's grave stelae name the dead who rest there. Read them, and ask Kallista about the name you find.",
	Offer = {
		"The stones in the meadow have names on them. I can't read yet. I was going to learn this year.",
		"Will you read them for me? If Mama's name is there, she's close.",
	},
	Progress = { "The stones in the meadow. Mama's name is Thaleia. Did I say? Thaleia." },
	Complete = {
		"She's there? Kallista says she's there, but she doesn't remember? ...Then I'll remember for both of us.",
	},
	Steps = {
		{
			Text = "Read the meadow's stelae.",
			Objectives = {
				{
					Type = "Interact", Object = "Grave", Prompt = "Read", Name = "Grave Stele",
					Positions = { v(-104, 240), v(-52, 256) },
					Text = "Read the grave stelae in the Shade Meadow",
				},
			},
		},
		{
			Text = "Ask the hierophant.",
			Objectives = {
				{
					Type = "Talk", Npc = "Kallista", Text = "Ask Kallista about Thaleia",
					Choice = "Does a shade called Thaleia drink from your river?",
					Lines = {
						"Thaleia. Yes. She drank deeply when she arrived. She wanted to forget a fever, and a little girl she couldn't save.",
						"She's in the meadow still, by the brazier at its heart. She won't know her daughter. Not unless something reminds her.",
					},
					Replies = {
						{ Text = "Can a memory come back?", Lines = { "Sometimes. A smell, a song, a light. Lethe is deep, but it isn't bottomless." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 160, GoldScale = true, Essence = 35 },
}

defs.as_side_ianthe_3 = {
	Kind = "Side", Line = "Ianthe's Lamp", Zone = "Asphodel", Order = 3, Level = 28, MinLevel = 26, Requires = { "as_side_ianthe_2" },
	Name = "Mother Remembers",
	Giver = "Ianthe", TurnIn = "Ianthe",
	Summary = "Gather memories from the meadow's shades, and light Ianthe's lamp at the brazier where her mother waits.",
	Offer = {
		"Mama used to light my lamp every night so I wouldn't be scared. If she sees it lit, maybe she'll remember.",
		"Take my lamp. And the bright little moths the shades drop; Kallista says they're memories. Maybe one of them is ours.",
	},
	Progress = { "Light my lamp at the big fire in the meadow. Please." },
	Complete = {
		"She came! She looked at the lamp and said my name. She SAID it!",
		"I don't have anything to give you. Except... Mama says you can have her hairpin. She says she won't need it; she has me.",
	},
	Steps = {
		{
			Text = "Gather lost memories.",
			Objectives = {
				{ Type = "Collect", Item = "Shade-Memory", Mob = "shade", Camp = "ShadeMeadow", Chance = 0.5, Count = 3, Text = "Catch memories from the shades in the Shade Meadow" },
			},
		},
		{
			Text = "Light Ianthe's lamp.",
			Objectives = {
				{ Type = "Interact", Object = "Brazier", Prompt = "Light the lamp", Name = "Meadow Brazier", Position = v(-86, 234), Text = "Light Ianthe's lamp at the meadow brazier" },
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 200, GoldScale = true, Essence = 45, Item = { Rarity = "Rare", Slot = "Amulet" } },
}

-- "A Name in the Barrows": a hoplite shade who can't remember his own name
defs.as_side_doros_1 = {
	Kind = "Side", Line = "A Name in the Barrows", Zone = "Asphodel", Order = 1, Level = 26, MinLevel = 25,
	Name = "Whose Shield?",
	Giver = "Doros", TurnIn = "Doros",
	Summary = "A forgetful hoplite shade thinks his name is painted on a shield in the barrows. Read the fallen shields.",
	Offer = {
		"My name's on my shield. Was on my shield. I dropped it somewhere in the barrows when I, er, died.",
		"Would you look? The barrows are full of my old mates. They won't let you pass politely. They're not polite any more.",
	},
	Progress = { "Shields. In the barrows. One of them is mine. Probably." },
	Complete = {
		"'D-O-R'... and then a spear-hole. Of course. Of COURSE there's a spear-hole.",
	},
	Steps = {
		{
			Text = "Search the barrows.",
			Objectives = {
				{
					Type = "Interact", Object = "Item", Prompt = "Read", Name = "Fallen Shield",
					Positions = { v(60, 218), v(150, 214) },
					Text = "Read the fallen shields at the barrows",
				},
				{ Type = "Kill", Mob = "skeletal_hoplite", Camp = "HopliteBarrows", Count = 6, Text = "Hold off the hoplites in the Hoplite Barrows" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 160, GoldScale = true, Essence = 30 },
}

defs.as_side_doros_2 = {
	Kind = "Side", Line = "A Name in the Barrows", Zone = "Asphodel", Order = 2, Level = 28, MinLevel = 26, Requires = { "as_side_doros_1" },
	Name = "Bronze Names",
	Giver = "Doros", TurnIn = "Doros",
	Summary = "Hoplites wore bronze name-plates under their cuirass. One of the barrow dead may still carry Doros's.",
	Offer = {
		"Wait! We all wore name-plates. Under the cuirass, so they could send us home. One of the lads might still have mine.",
		"Collect a few plates? I'll know mine. I'm almost certain I'll know mine.",
	},
	Progress = { "Name-plates. Bronze. Small. Under the armour." },
	Complete = {
		"Leon, Kimon, Aristos... I knew all of them. I remember the names, just not mine. That's funny. That's not funny.",
		"There's one more who'd know. The ferryman. He keeps the fare-roll of everyone who ever crossed.",
	},
	Steps = {
		{
			Text = "Recover the hoplites' name-plates.",
			Objectives = {
				{ Type = "Collect", Item = "Bronze Name-Plate", Mob = "skeletal_hoplite", Chance = 0.45, Count = 4, Text = "Take bronze name-plates in the Hoplite Barrows" },
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 180, GoldScale = true, Essence = 35, Runes = { { Id = "Nemesis", Count = 1 } } },
}

defs.as_side_doros_3 = {
	Kind = "Side", Line = "A Name in the Barrows", Zone = "Asphodel", Order = 3, Level = 29, MinLevel = 28, Requires = { "as_side_doros_2", "as_ferry" },
	Name = "The Fare-Roll",
	Giver = "Doros", TurnIn = "Doros",
	Summary = "Charon keeps a roll of every shade he ever ferried. Ask him for the hoplite's name.",
	Offer = {
		"Ask the ferryman. Tell him I'm the one who sang the whole way across. He'll remember. Everyone remembers the singing.",
	},
	Progress = { "Charon, at the crossing. Mention the singing." },
	Complete = {
		"Dorotheos. Dorotheos of Plataea. Spearman, second rank. I REMEMBER.",
		"Take my spare cuirass-strap. It's held through two wars and a death. It'll hold through whatever you're doing.",
	},
	Steps = {
		{
			Text = "Ask the ferryman for a name.",
			Objectives = {
				{
					Type = "Talk", Npc = "Charon", Text = "Ask Charon for the hoplite's name",
					Choice = "A hoplite who sang the whole way across. What was his name?",
					Lines = {
						"Oh, HIM. Sang the whole crossing. Out of tune. Same song. I'll never forget it, though I've tried.",
						"Dorotheos of Plataea. Paid in bronze. Tell him if he sings on my boat again he walks.",
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 220, GoldScale = true, Essence = 45, Item = { Rarity = "Rare", Slot = "Belt" } },
}

-- "Obols for the Ferryman": Charon's fare-box has been stolen, and he wants every coin back
defs.as_side_obol_1 = {
	Kind = "Side", Line = "Obols for the Ferryman", Zone = "Asphodel", Order = 1, Level = 29, MinLevel = 28, Requires = { "as_ferry" },
	Name = "Fare-Thieves",
	Giver = "Charon", TurnIn = "Charon",
	Summary = "The keres have been stealing obols from the mouths of the newly dead. Charon wants his fares back.",
	Offer = {
		"The keres. Death-spirits. They pick the coins out of the mouths of the newly dead before I can collect.",
		"Every stolen obol is a soul stuck on the bank. Bring them back. I'll know if you keep any.",
	},
	Progress = { "Keres. They flutter. They giggle. Hit them." },
	Complete = {
		"Eight. Counted, bitten, sorted. You didn't keep any. Remarkable. Suspicious, but remarkable.",
	},
	Steps = {
		{
			Text = "Recover the stolen fares.",
			Objectives = {
				{ Type = "Collect", Item = "Stolen Obol", Mob = "keres", Camp = "FuriesRise", Chance = 0.5, Count = 8, Text = "Take stolen obols from the keres on the Furies' Rise" },
			},
		},
	},
	Rewards = { XpPct = 0.24, Gold = 220, GoldScale = true, Essence = 35 },
}

defs.as_side_obol_2 = {
	Kind = "Side", Line = "Obols for the Ferryman", Zone = "Asphodel", Order = 2, Level = 30, MinLevel = 29, Requires = { "as_side_obol_1" },
	Name = "The Fare-Box",
	Giver = "Charon", TurnIn = "Charon",
	Summary = "The keres carried Charon's fare-box itself to the Furies' Rise. Take it back.",
	Offer = {
		"The coins were a start. The box is the point. Ten thousand years of fares, in a box older than Athens.",
		"The keres took it up the Furies' Rise. Furies and keres get on. Birds of a feather. Horrible feathers.",
	},
	Progress = { "The Furies' Rise. Mind the box; it bites." },
	Complete = {
		"My box. Still locked. Still heavy. Still mine. ...Don't look at me like that, I'm allowed to be fond of a box.",
	},
	Steps = {
		{
			Text = "Recover the fare-box.",
			Objectives = {
				{ Type = "Kill", Mob = "keres", Camp = "FuriesRise", Count = 6, Text = "Slay keres on the Furies' Rise" },
				{ Type = "Interact", Object = "Chest", Prompt = "Recover", Name = "Charon's Fare-Box", Position = v(-222, -205), Text = "Recover Charon's fare-box" },
			},
		},
	},
	Rewards = { XpPct = 0.28, Gold = 260, GoldScale = true, Essence = 40, Runes = { { Id = "Leech", Count = 1 } } },
}

defs.as_side_obol_3 = {
	Kind = "Side", Line = "Obols for the Ferryman", Zone = "Asphodel", Order = 3, Level = 31, MinLevel = 30, Requires = { "as_side_obol_2" },
	Name = "Exact Change",
	Giver = "Charon", TurnIn = "Charon",
	Summary = "One obol is still missing, and Charon swears he knows which. Ask Kallista about the temple's offering bowl.",
	Offer = {
		"One short. A silver one, minted in Corinth, chipped at the rim. I know exactly which coin it is.",
		"I think it's in the temple's offering bowl at the Landing. The hierophant 'borrowed' it to pay me with. Go and ask her. Nicely.",
	},
	Progress = { "Kallista. The silver obol. Chipped rim. She'll know." },
	Complete = {
		"Chipped at the rim. That's the one. The box is whole. Ten thousand years, and not one fare missing.",
		"You've earned a free crossing. Any river, any time. Don't tell the others.",
	},
	Steps = {
		{
			Text = "Ask after the last obol.",
			Objectives = {
				{
					Type = "Talk", Npc = "Kallista", Text = "Ask Kallista about the chipped silver obol",
					Choice = "Charon says you paid him with his own obol.",
					Lines = {
						"...The chipped one? Corinthian? It was in the offering bowl. Coins in that bowl are the Queen's, and the Queen owes him.",
						"Fine. Take it back to him. Tell him the temple considers the debt settled. He won't agree, but tell him.",
					},
					Replies = {
						{ Text = "You knew it was his.", Lines = { "Everyone in the underworld has paid that man. Every coin is his, eventually. I just helped it along." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 320, GoldScale = true, Essence = 50, Item = { MinRarity = "Rare", Slot = "Ring" } },
}

----------------------------------------------------------------------------------------------------
-- Daily bounties (the board in Helios' Rest; 3 offered per hero per UTC day, from those at their level)
----------------------------------------------------------------------------------------------------

local function bounty(id: string, t: any)
	t.Kind = "Bounty"
	t.Zone = t.Zone or "Outskirts"
	t.Giver = t.Board or "BountyBoard"
	t.TurnIn = t.Board or "BountyBoard"
	t.Offer = t.Offer or { t.Summary }
	t.Complete = t.Complete or { "Bounty paid. The Watch thanks you. -- Capt. Nebet" }
	defs[id] = t
end

bounty("b_wraith_cull", {
	Name = "Bounty: Wraith Cull", Level = 1, MinLevel = 1,
	Summary = "WANTED: fewer sand wraiths. They are salting the wells again.",
	Steps = { { Text = "Cull the wraiths.", Objectives = { { Type = "Kill", Mob = "sand_wraith", Count = 10, Text = "Slay Sand Wraiths" } } } },
	Rewards = { XpPct = 0.22, Gold = 30, GoldScale = true, Essence = 8 },
})
bounty("b_jackal_pelts", {
	Name = "Bounty: Jackal Pelts", Level = 2, MinLevel = 2,
	Summary = "Djedi pays well for anubite pelts. The Watch pays better for fewer anubites.",
	Steps = { { Text = "Skin the jackals.", Objectives = { { Type = "Collect", Item = "Jackal Pelt", Mob = "anubite_jackal", Chance = 0.55, Count = 6, Text = "Collect Jackal Pelts" } } } },
	Rewards = { XpPct = 0.24, Gold = 36, GoldScale = true, Essence = 8 },
})
bounty("b_serpopard", {
	Name = "Bounty: Long Necks", Level = 2, MinLevel = 2,
	Summary = "Serpopards have been taking caravan mules. Return the favour.",
	Steps = { { Text = "Hunt serpopards.", Objectives = { { Type = "Kill", Mob = "serpopard", Count = 6, Text = "Slay Serpopards" } } } },
	Rewards = { XpPct = 0.24, Gold = 36, GoldScale = true, Essence = 8 },
})
bounty("b_priest_rites", {
	Name = "Bounty: Last Rites", Level = 4, MinLevel = 4,
	Summary = "The causeway priests walk again. Give them their last rites properly this time.",
	Steps = { { Text = "End the procession.", Objectives = { { Type = "Kill", Mob = "mummified_priest", Count = 8, Text = "Slay Mummified Priests" } } } },
	Rewards = { XpPct = 0.25, Gold = 40, GoldScale = true, Essence = 10 },
})
bounty("b_survey", {
	Name = "Bounty: Surveyor's Errand", Level = 1, MinLevel = 1,
	Summary = "Merit needs the old landmarks checked. Walk the road and report back.",
	Steps = {
		{
			Text = "Check the landmarks.",
			Objectives = {
				{ Type = "Explore", Position = v(-96, 268), Radius = 20, Text = "Visit the half-buried shrine in the Dune Fringe" },
				{ Type = "Explore", Position = v(-50, 40), Radius = 22, Text = "Visit the sphinx at the crossing" },
				{ Type = "Explore", Position = v(290, -60), Radius = 24, Text = "Visit the legs of the colossus" },
			},
		},
	},
	Rewards = { XpPct = 0.2, Gold = 30, GoldScale = true, Essence = 8 },
})
bounty("b_hound_hunt", {
	Name = "Bounty: Heart-Eaters", Level = 5, MinLevel = 5,
	Summary = "Ammit hounds on the flats. Bring back proof, keep your heart.",
	Steps = { { Text = "Hunt the hounds.", Objectives = { { Type = "Kill", Mob = "ammit_hound", Count = 10, Text = "Slay Ammit Hounds" } } } },
	Rewards = { XpPct = 0.26, Gold = 44, GoldScale = true, Essence = 10 },
})
bounty("b_golem_cores", {
	Name = "Bounty: Core Samples", Level = 7, MinLevel = 7,
	Summary = "Merit wants more sun-cores to study. The golems disagree.",
	Steps = { { Text = "Break golems.", Objectives = { { Type = "Collect", Item = "Golem Core", Mob = "golem", Chance = 0.4, Count = 4, Text = "Recover Golem Cores" } } } },
	Rewards = { XpPct = 0.27, Gold = 50, GoldScale = true, Essence = 12 },
})
bounty("b_elite_hunt", {
	Name = "Bounty: Marked for Death", Level = 6, MinLevel = 6,
	Summary = "The Watch has marked the strongest beasts of the Outskirts. Bring them down.",
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters in the Outskirts" } } } },
	Rewards = { XpPct = 0.3, Gold = 60, GoldScale = true, Essence = 15, Item = { MinRarity = "Magic" } },
})
bounty("b_warden", {
	Name = "Bounty: The Warden Rises", Level = 10, MinLevel = 9,
	Summary = "The Sunken Warden has risen in its court again. Put it down. Again.",
	Steps = { { Text = "Defeat the Warden.", Objectives = { { Type = "KillBoss", Boss = "SunkenWarden", Text = "Defeat the Sunken Warden" } } } },
	Rewards = { XpPct = 0.35, Gold = 80, GoldScale = true, Essence = 20, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- Daily bounties: the Last Well's board (the Gilded Reach, levels 10-15; wave 5)
----------------------------------------------------------------------------------------------------

local WELL_PAID = { "Bounty paid. The caravans move a little easier. -- Paneb, Master of the Last Well" }
bounty("b_ow_scarabs", {
	Board = "WellBoard", Zone = "Outskirts", Name = "Bounty: Shell Game", Level = 10, MinLevel = 10, MaxLevel = 22,
	Summary = "WANTED: fewer glowing scarabs. They ate the bounty notice last time.",
	Steps = { { Text = "Break the swarms.", Objectives = { { Type = "Kill", Mob = "scarab_swarm", Count = 12, Text = "Destroy Scarab Swarms" } } } },
	Rewards = { XpPct = 0.24, Gold = 60, GoldScale = true, Essence = 14 },
	Complete = WELL_PAID,
})
bounty("b_ow_jars", {
	Board = "WellBoard", Zone = "Outskirts", Name = "Bounty: Mind the Pottery", Level = 11, MinLevel = 11, MaxLevel = 22,
	Summary = "Any jar that bites is fair game. Any jar that doesn't, leave alone: it might be mine.",
	Steps = { { Text = "Smash the mimics.", Objectives = { { Type = "Kill", Mob = "mimic_pithos", Count = 8, Text = "Smash Mimic Pithoi" } } } },
	Rewards = { XpPct = 0.25, Gold = 65, GoldScale = true, Essence = 15 },
	Complete = WELL_PAID,
})
bounty("b_ow_wadi", {
	Board = "WellBoard", Zone = "Outskirts", Name = "Bounty: Dry Riverbed", Level = 12, MinLevel = 12, MaxLevel = 24,
	Summary = "Serpopards and Ammit hounds hunt the wadi, and the caravans' mules with them.",
	Steps = {
		{
			Text = "Clear the Serpent Wadi.",
			Objectives = {
				{ Type = "Kill", Mob = "serpopard", Camp = "SerpentWadi", Count = 8, Text = "Slay Serpopards in the wadi" },
				{ Type = "Kill", Mob = "ammit_hound", Camp = "SerpentWadi", Count = 6, Text = "Slay Ammit Hounds in the wadi" },
			},
		},
	},
	Rewards = { XpPct = 0.27, Gold = 75, GoldScale = true, Essence = 17 },
	Complete = WELL_PAID,
})
bounty("b_ow_dials", {
	Board = "WellBoard", Zone = "Outskirts", Name = "Bounty: Broken Hours", Level = 13, MinLevel = 13, MaxLevel = 25,
	Summary = "A scholar in the caravan pays for shards of the dial-golems. Don't ask what for.",
	Steps = { { Text = "Break the dial-golems.", Objectives = { { Type = "Collect", Item = "Sun-Dial Shard", Mob = "golem", Camp = "ObeliskField", Chance = 0.4, Count = 5, Text = "Recover Sun-Dial Shards" } } } },
	Rewards = { XpPct = 0.27, Gold = 80, GoldScale = true, Essence = 18 },
	Complete = WELL_PAID,
})
bounty("b_ow_vaults", {
	Board = "WellBoard", Zone = "Outskirts", Name = "Bounty: Audit the Vaults", Level = 14, MinLevel = 14, MaxLevel = 26,
	Summary = "The Vault keepers' champions are getting bold. Remind them who walks the Reach now.",
	Steps = { { Text = "Hunt the keepers' champions.", Objectives = { { Type = "KillElite", Camp = "GildedVaults", Count = 2, Text = "Slay elites in the Gilded Vaults" } } } },
	Rewards = { XpPct = 0.32, Gold = 100, GoldScale = true, Essence = 24, Item = { MinRarity = "Magic" } },
	Complete = WELL_PAID,
})

----------------------------------------------------------------------------------------------------
-- Daily bounties: the Lantern Watch's board in Kagerō Rest (wave 4, builder D)
----------------------------------------------------------------------------------------------------

local YOMI_PAID = { "Bounty paid. The road is a little brighter tonight. -- Tetsuo, Lantern Watch" }

bounty("b_yo_kappa", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Wet Feet", Level = 15, MinLevel = 15, MaxLevel = 30,
	Summary = "WANTED: fewer kappa in the Kappa Shallows. Bow first if you must. Then hit them.",
	Complete = YOMI_PAID,
	Steps = { { Text = "Cull the kappa.", Objectives = { { Type = "Kill", Mob = "kappa", Camp = "KappaShallows", Count = 10, Text = "Slay kappa in the Kappa Shallows" } } } },
	Rewards = { XpPct = 0.22, Gold = 70, GoldScale = true, Essence = 18 },
})
bounty("b_yo_feathers", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Black Feathers", Level = 16, MinLevel = 16, MaxLevel = 30,
	Summary = "The shrine pays for tengu feathers: they make the best arrow fletching. The Watch pays for fewer tengu.",
	Complete = YOMI_PAID,
	Steps = { { Text = "Pluck the crags.", Objectives = { { Type = "Collect", Item = "Tengu Feather", Mob = "tengu", Camp = "TenguCrags", Chance = 0.55, Count = 6, Text = "Collect tengu feathers in the Tengu Crags" } } } },
	Rewards = { XpPct = 0.24, Gold = 75, GoldScale = true, Essence = 18 },
})
bounty("b_yo_jiangshi", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Paper Talismans", Level = 19, MinLevel = 19, MaxLevel = 33,
	Summary = "Kiyoko wants her old talismans back from the jiangshi's foreheads. Gently, if possible. It won't be possible.",
	Complete = YOMI_PAID,
	Steps = { { Text = "Recover the talismans.", Objectives = { { Type = "Collect", Item = "Jiangshi Talisman", Mob = "jiangshi", Camp = "RestlessGraves", Chance = 0.5, Count = 6, Text = "Recover talismans in the Restless Graves" } } } },
	Rewards = { XpPct = 0.25, Gold = 85, GoldScale = true, Essence = 22 },
})
bounty("b_yo_jorogumo", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Cut the Web", Level = 20, MinLevel = 20, MaxLevel = 33,
	Summary = "Travellers keep vanishing near Silk Hollow. Burn the web back from the road.",
	Complete = YOMI_PAID,
	Steps = { { Text = "Clear Silk Hollow.", Objectives = { { Type = "Kill", Mob = "jorogumo", Camp = "SilkHollow", Count = 10, Text = "Slay jorogumo in Silk Hollow" } } } },
	Rewards = { XpPct = 0.26, Gold = 90, GoldScale = true, Essence = 24 },
})
bounty("b_yo_survey", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Lantern Patrol", Level = 15, MinLevel = 15, MaxLevel = 30,
	Summary = "Walk the Watch's patrol: the Moonbridge, the kappa pond and the Yomi Shrine's gate. Report anything that glows wrong.",
	Complete = YOMI_PAID,
	Steps = {
		{
			Text = "Walk the patrol.",
			Objectives = {
				{ Type = "Explore", Position = v(80, -84), Radius = 20, Text = "Check the Moonbridge" },
				{ Type = "Explore", Position = v(-130, 196), Radius = 20, Text = "Check the kappa pond" },
				{ Type = "Explore", Position = v(-280, -360), Radius = 24, Text = "Check the Yomi Shrine's gate" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 70, GoldScale = true, Essence = 18 },
})
bounty("b_yo_elite", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Marked by the Watch", Level = 21, MinLevel = 21, MaxLevel = 35,
	Summary = "The Lantern Watch has marked the road's strongest monsters. Bring three of them down.",
	Complete = YOMI_PAID,
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters on the Lantern Road" } } } },
	Rewards = { XpPct = 0.3, Gold = 110, GoldScale = true, Essence = 30, Item = { MinRarity = "Magic" } },
})
bounty("b_yo_shuten", {
	Board = "YomiBoard", Zone = "Yomi", Name = "Bounty: Last Call", Level = 25, MinLevel = 24, MaxLevel = 38,
	Summary = "Shuten-dōji is awake and drinking again. Close the bar.",
	Complete = YOMI_PAID,
	Steps = { { Text = "Defeat the oni king.", Objectives = { { Type = "KillBoss", Boss = "ShutenDoji", Text = "Defeat Shuten-dōji in his sake hall" } } } },
	Rewards = { XpPct = 0.35, Gold = 140, GoldScale = true, Essence = 40, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- Daily bounties: the stele of Lethe's Landing (wave 4, builder D)
----------------------------------------------------------------------------------------------------

local ASPHODEL_PAID = { "Bounty paid. The fields will forget you did this; the Landing won't. -- Kallista, Hierophant" }

bounty("b_as_shades", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Hungry Shades", Level = 25, MinLevel = 25, MaxLevel = 43,
	Summary = "Shades who forgot everything are hungry for everything. Quiet them.",
	Complete = ASPHODEL_PAID,
	Steps = { { Text = "Quiet the meadow.", Objectives = { { Type = "Kill", Mob = "shade", Camp = "ShadeMeadow", Count = 12, Text = "Quiet shades in the Shade Meadow" } } } },
	Rewards = { XpPct = 0.22, Gold = 140, GoldScale = true, Essence = 30 },
})
bounty("b_as_crests", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Horsehair Crests", Level = 26, MinLevel = 26, MaxLevel = 43,
	Summary = "The temple weaves the barrow-dead's helmet crests into mourning cords. Bring some back.",
	Complete = ASPHODEL_PAID,
	Steps = { { Text = "Take the crests.", Objectives = { { Type = "Collect", Item = "Hoplite Crest", Mob = "skeletal_hoplite", Camp = "HopliteBarrows", Chance = 0.5, Count = 6, Text = "Take hoplite crests in the Hoplite Barrows" } } } },
	Rewards = { XpPct = 0.24, Gold = 150, GoldScale = true, Essence = 32 },
})
bounty("b_as_furies", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Wrong Debts", Level = 29, MinLevel = 29, MaxLevel = 43,
	Summary = "The furies are collecting debts nobody owes. Return the favour.",
	Complete = ASPHODEL_PAID,
	Steps = { { Text = "Ground the furies.", Objectives = { { Type = "Kill", Mob = "erinyes", Camp = "FuriesRise", Count = 10, Text = "Slay Erinyes on the Furies' Rise" } } } },
	Rewards = { XpPct = 0.26, Gold = 170, GoldScale = true, Essence = 36 },
})
bounty("b_as_whelps", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Kennel Duty", Level = 30, MinLevel = 30, MaxLevel = 43,
	Summary = "Cerberus's whelps have grown too big for their kennels. Thin the litter.",
	Complete = ASPHODEL_PAID,
	Steps = { { Text = "Thin the litter.", Objectives = { { Type = "Kill", Mob = "cerberus_whelp", Camp = "WhelpKennels", Count = 12, Text = "Slay Cerberus whelps in the Whelp Kennels" } } } },
	Rewards = { XpPct = 0.27, Gold = 180, GoldScale = true, Essence = 38 },
})
bounty("b_as_survey", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Walk the Fields", Level = 25, MinLevel = 25, MaxLevel = 43,
	Summary = "The temple wants the fields walked: the ferry crossing, the Pale Queen's temple and the gate of the Depths.",
	Complete = ASPHODEL_PAID,
	Steps = {
		{
			Text = "Walk the fields.",
			Objectives = {
				{ Type = "Explore", Position = v(140, -50), Radius = 20, Text = "Visit Ferryman's Crossing" },
				{ Type = "Explore", Position = v(-120, -140), Radius = 20, Text = "Visit the Temple of the Pale Queen" },
				{ Type = "Explore", Position = v(160, -360), Radius = 24, Text = "Visit the gate of the Asphodel Depths" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 140, GoldScale = true, Essence = 30 },
})
bounty("b_as_elite", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Remembered Names", Level = 31, MinLevel = 31, MaxLevel = 48,
	Summary = "The hierophant has carved the names of the fields' worst monsters. Strike three from the stone.",
	Complete = ASPHODEL_PAID,
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters in the Fields of Asphodel" } } } },
	Rewards = { XpPct = 0.3, Gold = 200, GoldScale = true, Essence = 45, Item = { MinRarity = "Magic" } },
})
bounty("b_as_cerberus", {
	Board = "AsphodelBoard", Zone = "Asphodel", Name = "Bounty: Bad Dog", Level = 35, MinLevel = 34, MaxLevel = 50,
	Summary = "Cerberus has forgotten whose dog he is again. Remind him.",
	Complete = ASPHODEL_PAID,
	Steps = { { Text = "Defeat Cerberus.", Objectives = { { Type = "KillBoss", Boss = "Cerberus", Text = "Defeat Cerberus in his court" } } } },
	Rewards = { XpPct = 0.35, Gold = 260, GoldScale = true, Essence = 60, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- The Waygate worlds (wave 4, builder B): Chapter IV, Olympus (35-45) and Chapter V, Frostveil (45-55) since wave 5.
-- Reached through the Waygate in Helios' Rest (Services/Online/PortalService); each world's story follows the
-- Dawn-Ember after the Pale Fields: She Who Rises climbs the Shattered Heights, then steals the north's sunrise.
----------------------------------------------------------------------------------------------------

local OLYMPUS = "Chapter IV: The Shattered Heights"
local FROSTVEIL = "Chapter V: The Drowned Glacier"

defs.ol_arrival = {
	Kind = "Story", Zone = "Olympus", Chapter = OLYMPUS, Order = 1, Level = 35, MinLevel = 35, Requires = { "as_cerberus" },
	Name = "The Waygate",
	Giver = "Kallista", TurnIn = "Aglaia",
	Summary = "She Who Rises is climbing Olympus. Step through the Waygate in Helios' Rest and find the hearth of Hestia on the Shattered Heights.",
	Offer = {
		"The heart of the ember hums toward the sky. She Who Rises has gone up, Godforged, as high as anything can go.",
		"There is an old stone ring in Helios' Rest, the one the caravans walk around. It is a Waygate. It will take you where no road reaches.",
		"Go to Olympus. Find the keeper of the first fire. If anyone up there still remembers how to stop a dawn, it is her.",
	},
	Progress = { "The Waygate stands south of the merchants' stalls in Helios' Rest." },
	Complete = {
		"You came through the Waygate. It's been a hundred years since anyone did that without falling into the clouds.",
		"Sit by the fire, Godforged. Olympus is broken, its servants are turned against it, and the woman you hunt is already above us.",
	},
	Steps = {
		{
			Text = "Step through the Waygate in Helios' Rest.",
			Objectives = {
				{ Type = "Explore", Zone = "Outskirts", Position = v(-322, 318), Radius = 22, Text = "Reach the Waygate in Helios' Rest" },
			},
		},
		{
			Text = "Find Hestia's Hearth on the Shattered Heights.",
			Objectives = {
				{ Type = "Explore", Position = v(-325, 250), Radius = 34, Text = "Reach the sacred fire of Hestia's Hearth" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 320, GoldScale = true, Essence = 60 },
}

defs.ol_automatons = {
	Kind = "Story", Zone = "Olympus", Chapter = OLYMPUS, Order = 2, Level = 36, MinLevel = 35, Requires = { "ol_arrival" },
	Name = "Orders Rewritten",
	Giver = "Aglaia", TurnIn = "Daedalus",
	Summary = "The bronze automatons of the Broken Colonnade have turned on the hearth. Break them and bring their cogs to Daedalus.",
	Offer = {
		"The automatons once swept the temples and carried the gods' cups. Now they march on the hearth in ranks.",
		"Daedalus built them, or built the ones who built them. He says if you bring him their cogs, he can read who rewrote them.",
	},
	Ask = {
		{ Text = "Daedalus? The Daedalus?", Lines = { "The very one. Don't mention the wings. Don't mention his nephew. Don't mention Crete. Talk about cogs." } },
	},
	Progress = { "The Broken Colonnade, north across the bridge of light." },
	Complete = {
		"Let me see. Hm. Hmmm. Oh, that's clever. That's horribly clever.",
		"Every cog has been re-cut with one word: Rise. Somebody has taught my bronze to pray, champion. To her.",
	},
	Steps = {
		{
			Text = "Break the automatons at the Broken Colonnade.",
			Objectives = {
				{ Type = "Kill", Mob = "bronze_hoplite", Camp = "BrokenColonnade", Count = 10, Text = "Destroy bronze automatons at the Broken Colonnade" },
				{ Type = "Collect", Item = "Daedalian Cog", Mob = "bronze_hoplite", Camp = "BrokenColonnade", Chance = 0.5, Count = 5, Text = "Recover Daedalian cogs" },
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 340, GoldScale = true, Essence = 65, Item = { MinRarity = "Magic" } },
}

defs.ol_stolen_fire = {
	Kind = "Story", Zone = "Olympus", Chapter = OLYMPUS, Order = 3, Level = 39, MinLevel = 36, Requires = { "ol_automatons" },
	Name = "Embers in the Eyrie",
	Giver = "Daedalus", TurnIn = "Aglaia",
	Summary = "Harpies are stealing embers from Hestia's hearth and carrying them to their eyrie. Take them back before the first fire goes out.",
	Offer = {
		"The cogs aren't all. Look at the fire. Lower than yesterday. Harpies have been darting in at night and carrying off embers.",
		"Their eyrie is on the north-west island, past the Terrace of Iris. Mind the lions on the terrace. Mind the harpies more.",
	},
	Progress = { "The Harpy Eyrie, north across the Terrace of Iris." },
	Complete = {
		"Hestia's embers. Still warm. Still hers. Give them to me, gently.",
		"There. Listen to the fire. It's singing again, a little. The harpies were feeding the stolen flame to her road, Godforged. Every ember they took lit her climb.",
	},
	Steps = {
		{
			Text = "Cross the Terrace of Iris.",
			Objectives = {
				{ Type = "Explore", Position = v(0, 110), Radius = 26, Text = "Reach the waypoint on the Terrace of Iris" },
				{ Type = "Kill", Mob = "nemean_cub", Count = 6, Text = "Drive off the Nemean lions on the terrace" },
			},
		},
		{
			Text = "Raid the Harpy Eyrie.",
			Objectives = {
				{ Type = "Kill", Mob = "harpy", Camp = "HarpyEyrie", Count = 8, Text = "Slay harpies at the Harpy Eyrie" },
				{ Type = "Collect", Item = "Ember of Hestia", Mob = "harpy", Camp = "HarpyEyrie", Chance = 0.45, Count = 4, Text = "Take back the stolen embers of Hestia" },
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 360, GoldScale = true, Essence = 70, Item = { Rarity = "Rare", Slot = "Amulet" } },
}

defs.ol_forge = {
	Kind = "Story", Zone = "Olympus", Chapter = OLYMPUS, Order = 4, Level = 41, MinLevel = 39, Requires = { "ol_stolen_fire" },
	Name = "Apples for the Forge",
	Giver = "Aglaia", TurnIn = "Daedalus",
	Summary = "Talos guards her road. To reach him, Daedalus needs the forge of Hephaestus burning: golden apples to wake it, and its marble guardians broken.",
	Offer = {
		"She Who Rises has set Talos, the bronze giant, on the throne island. Nothing made of flesh can stand against him.",
		"Daedalus says the forge of Hephaestus can make a key to his heel. The forge has been cold for a century. Golden apples from the Hesperides will wake it.",
	},
	Progress = { "The Garden of the Hesperides is east, the Forge of Hephaestus across the bridge north of it." },
	Complete = {
		"Ha! Listen to her roar. Hephaestus's own forge, awake. I've wanted to work at that anvil since I was a boy.",
		"Give me a night and I'll have a tool to draw the nail from Talos's heel. Get some rest. You'll be fighting a mountain.",
	},
	Steps = {
		{
			Text = "Gather golden apples in the Garden of the Hesperides.",
			Objectives = {
				{ Type = "Collect", Item = "Golden Apple", Camp = "Hesperides", Chance = 0.4, Count = 3, Text = "Win golden apples from the garden's guardians" },
			},
		},
		{
			Text = "Wake the Forge of Hephaestus.",
			Objectives = {
				{ Type = "Kill", Mob = "marble_sentinel", Camp = "HephaestusForge", Count = 6, Text = "Shatter marble sentinels at the forge" },
				{
					Type = "Interact", Object = "Brazier", Prompt = "Feed a golden apple", Name = "Cold Forge-Mouth",
					Positions = { v(386, -92), v(356, -40) },
					Text = "Rekindle the forges of Hephaestus",
				},
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 400, GoldScale = true, Essence = 80, Item = { Rarity = "Rare", Slot = "Weapon" } },
}

defs.ol_talos = {
	Kind = "Story", Zone = "Olympus", Chapter = OLYMPUS, Order = 5, Level = 45, MinLevel = 43, Requires = { "ol_forge" },
	Name = "The Bronze Heel",
	Giver = "Daedalus", TurnIn = "Aglaia",
	Summary = "Break through the Stormwall and bring down Talos on the Bronze Throne.",
	Offer = {
		"Here. A hook of god-forged bronze. Get behind him, catch the nail in his heel, and pull. The ichor does the rest.",
		"The Stormwall's keres guard the way to the throne island. Zeus's lightning still answers them. Don't stand under the pylons.",
	},
	Ask = {
		{ Text = "Did you build him to be beaten?", Lines = { "I built him with one flaw, because everything I make has one. I'm sorry. I was hoping someone would need it." } },
	},
	Progress = { "The Stormwall, then the Bronze Throne, north of the forge." },
	Complete = {
		"Talos has fallen. The whole mountain felt it. Even the clouds below us went still.",
		"But she is gone, Godforged. She climbed past the summit and down the far side of the sky, into the north, where the winter is.",
		"Aglaia has seen it in the fire: a fjord under a night a year long. Go back through the Waygate. Frostveil is waiting, and its sunrise is in her hand.",
	},
	Steps = {
		{
			Text = "Break the Stormwall.",
			Objectives = {
				{ Type = "Kill", Mob = "storm_ker", Camp = "Stormwall", Count = 6, Text = "Slay storm keres at the Stormwall" },
			},
		},
		{
			Text = "Defeat Talos.",
			Objectives = {
				{ Type = "KillBoss", Boss = "Talos", Text = "Bring down Talos on the Bronze Throne" },
			},
		},
	},
	Rewards = { XpPct = 0.6, Gold = 700, GoldScale = true, Essence = 160, Item = { MinRarity = "Legendary" } },
}

defs.fv_arrival = {
	Kind = "Story", Zone = "Frostveil", Chapter = FROSTVEIL, Order = 1, Level = 45, MinLevel = 45, Requires = { "ol_talos" },
	Name = "The Long Night",
	Giver = "Aglaia", TurnIn = "Ulfhild",
	Summary = "She Who Rises has fled north to Frostveil, where the sun has not risen in a year. Take the Waygate and find the town of Ravenhold.",
	Offer = {
		"In the fire I see a fjord and black water, and ice cliffs, and a town of wooden halls behind a wall of logs. Their fires are the only light for leagues.",
		"Their sunrise was stolen, Godforged. It's in her hand. Take the Waygate north, find their jarl, and bring them morning.",
	},
	Progress = { "Through the Waygate to Frostveil. Ravenhold is behind the palisade by the Waygate." },
	Complete = {
		"You walked out of the stone ring with summer on your back. My people thought you were her, come back. Some of them still do.",
		"Well. If you're not her, you're welcome. Ravenhold has fire, ale and very little else. We're glad to share all three.",
	},
	Steps = {
		{
			Text = "Find Ravenhold in Frostveil.",
			Objectives = {
				{ Type = "Explore", Position = v(-320, 240), Radius = 40, Text = "Enter the palisade of Ravenhold" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 420, GoldScale = true, Essence = 80 },
}

defs.fv_hunger = {
	Kind = "Story", Zone = "Frostveil", Chapter = FROSTVEIL, Order = 2, Level = 46, MinLevel = 45, Requires = { "fv_arrival" },
	Name = "Wolves at the Gate",
	Giver = "Ulfhild", TurnIn = "Ulfhild",
	Summary = "Rimewolves and frost wraiths hunt the woods south of the fjord. Thin them out so Ravenhold's hunters can go out again.",
	Offer = {
		"A year without sun and the wolves have forgotten to fear fire. They come right to the wall now, with the wraiths behind them like smoke.",
		"Clear the Rimewood and the den east of it. Bring pelts, if you can. Sigrun will pay, and my people need the furs.",
	},
	Progress = { "The Rimewood is east along the road; the Wolfden beyond it." },
	Complete = {
		"That's a good haul of pelts. Ravenhold will be warmer for it, and the hunters can go out with spears instead of prayers.",
		"You fight like a summer storm, Godforged. Go and see Bragi by the fire. He has been waiting a year for someone worth singing about.",
	},
	Steps = {
		{
			Text = "Clear the Rimewood and the Wolfden.",
			Objectives = {
				{ Type = "Kill", Mob = "frost_wraith", Camp = "Rimewood", Count = 6, Text = "Banish frost wraiths in the Rimewood" },
				{ Type = "Kill", Mob = "rimewolf", Camp = "Wolfden", Count = 8, Text = "Hunt rimewolves at the Wolfden" },
				{ Type = "Collect", Item = "Rimewolf Pelt", Mob = "rimewolf", Chance = 0.5, Count = 5, Text = "Bring back rimewolf pelts" },
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 440, GoldScale = true, Essence = 85, Item = { Rarity = "Rare", Slot = "Chest" } },
}

defs.fv_barrows = {
	Kind = "Story", Zone = "Frostveil", Chapter = FROSTVEIL, Order = 3, Level = 49, MinLevel = 46, Requires = { "fv_hunger" },
	Name = "Words for the Dead",
	Giver = "Bragi", TurnIn = "Bragi",
	Summary = "The frost has cracked the runestones round the barrows across the fjord, and the draugr walk. Put them down and recut the binding runes.",
	Offer = {
		"Across the west crossing lie the barrows of the old jarls. Six stones ring them, and every stone holds a name and a promise.",
		"The frost has split the words, and the draugr have walked out through the cracks. Put them back to sleep. Then cut the words again, as I teach you.",
	},
	Ask = {
		{ Text = "What words?", Lines = { "Sleep, kin. The morning will come for you. It's a lie this year. Cut it anyway. The dead like a good lie." } },
	},
	Progress = { "The Draugr Barrows lie north over the west ice crossing." },
	Complete = {
		"I felt it from here, like a held breath let go. They sleep.",
		"But the draugr said something as they fell, didn't they? I can see it on you. They said a ship. Our oldest dead crew the Drowned Hulk on the north shore, and something there commands them.",
	},
	Steps = {
		{
			Text = "Put the draugr back in their barrows.",
			Objectives = {
				{ Type = "Kill", Mob = "draugr", Camp = "DraugrBarrows", Count = 10, Text = "Lay draugr to rest at the barrows" },
				{
					Type = "Interact", Object = "Altar", Prompt = "Recut the runes", Name = "Cracked Runestone",
					Positions = { v(-260, -206), v(-329, -192), v(-310, -247) },
					Text = "Recut the binding runes on the barrow stones",
				},
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 480, GoldScale = true, Essence = 90, Item = { MinRarity = "Rare" } },
}

defs.fv_drowned = {
	Kind = "Story", Zone = "Frostveil", Chapter = FROSTVEIL, Order = 4, Level = 51, MinLevel = 49, Requires = { "fv_barrows" },
	Name = "The Drowned Hulk",
	Giver = "Bragi", TurnIn = "Ulfhild",
	Summary = "A longship frozen into the north shore crews itself with the drowned, led by fallen valkyries. Board it and find out who commands them.",
	Offer = {
		"The Drowned Hulk was a jarl's dragon-ship, a hundred winters gone. It sank in the fjord. This year the ice lifted it out again, crew and all.",
		"Fallen valkyries stand on its deck. They choose the dead for someone, champion. Find out who. Ulfhild will want to know.",
	},
	Progress = { "The Drowned Hulk lies on the north shore past Skald's Crossing." },
	Complete = {
		"A sunstone. A valkyrie's sunstone, and it's dark. They're meant to show you where the sun is, even through cloud.",
		"So the valkyries chose the dead for Hrimthurs, and Hrimthurs keeps the cold for her. Then it ends on his throne. Ravenhold has waited long enough.",
	},
	Steps = {
		{
			Text = "Board the Drowned Hulk.",
			Objectives = {
				{ Type = "Explore", Position = v(176, -80), Radius = 24, Text = "Reach the Drowned Hulk on the north shore" },
			},
		},
		{
			Text = "Break its crew.",
			Objectives = {
				{ Type = "Kill", Mob = "valkyrie", Camp = "DrownedHulk", Count = 6, Text = "Defeat fallen valkyries at the Drowned Hulk" },
				{ Type = "Kill", Mob = "frost_troll", Count = 3, Text = "Slay frost trolls" },
				{ Type = "Collect", Item = "Darkened Sunstone", Mob = "valkyrie", Camp = "DrownedHulk", Chance = 0.35, Count = 1, Text = "Take a valkyrie's sunstone" },
			},
		},
	},
	Rewards = { XpPct = 0.5, Gold = 520, GoldScale = true, Essence = 100, Item = { Rarity = "Rare", Slot = "Helm" } },
}

defs.fv_hrimthurs = {
	Kind = "Story", Zone = "Frostveil", Chapter = FROSTVEIL, Order = 5, Level = 55, MinLevel = 51, Requires = { "fv_drowned" },
	Name = "The Sun in the Giant's Fist",
	Giver = "Ulfhild", TurnIn = "Ulfhild",
	Summary = "Climb through the Glacier's Maw and break Hrimthurs the frost jotun on his throne under the great frozen fall. Bring Ravenhold its sunrise.",
	Offer = {
		"Hrimthurs sits under the great fall at the head of the throne road, north of Skald's Crossing. In his fist is a light. Our light.",
		"The golems and trolls of the Glacier's Maw will come down on you when you go. Let them. Then take the throne road, and bring us the morning.",
	},
	Ask = {
		{ Text = "What will you do when the sun comes back?", Lines = { "Sleep. In the dark. On purpose. Then I'll find out what my children look like in daylight." } },
	},
	Progress = { "The Glacier's Maw is east of the Frozen Falls; the throne is north of Skald's Crossing." },
	Complete = {
		"Look. Look east. That grey line on the ice. That is a sunrise, Godforged. Ravenhold, wake up! Wake up!",
		"It's thin and it's cold and it's the most beautiful thing I have ever seen. Every song Bragi makes from now on will have your name in it, and he makes a great many songs.",
		"She is still out there, with the dawns she stole. But here, today, the night is over.",
	},
	Steps = {
		{
			Text = "Fight through the Glacier's Maw.",
			Objectives = {
				{ Type = "Kill", Mob = "rime_golem", Camp = "GlacierMaw", Count = 5, Text = "Shatter rime golems in the Glacier's Maw" },
			},
		},
		{
			Text = "Defeat Hrimthurs.",
			Objectives = {
				{ Type = "KillBoss", Boss = "Hrimthurs", Text = "Break Hrimthurs on the Jotun's Throne" },
			},
		},
	},
	Rewards = { XpPct = 0.65, Gold = 900, GoldScale = true, Essence = 200, Item = { MinRarity = "Legendary" } },
}

----------------------------------------------------------------------------------------------------
-- Olympus side questlines (wave 9, stream A): Atalanta's lions, Thalia's stolen verses, Kedalion's forge-work
----------------------------------------------------------------------------------------------------

-- "Atalanta's Last Hunt": the huntress of Arcadia came up the mountain after the Nemean pride, and means to finish it
defs.ol_side_hunt_1 = {
	Kind = "Side", Line = "Atalanta's Last Hunt", Zone = "Olympus", Order = 1, Level = 36, MinLevel = 35,
	Name = "The Pride Returns",
	Giver = "Atalanta", TurnIn = "Atalanta",
	Summary = "The Nemean pride has come back to the Lion Terrace. Atalanta wants it thinned, and its den found.",
	Offer = {
		"Heracles killed one Nemean lion and wore it for the rest of his life. He never mentioned it had cubs. Men never mention the cubs.",
		"They've taken the Lion Terrace below the Temple of the Twelve. Thin them, and find where they sleep. Under the broken Poseidon, I'd wager.",
	},
	Ask = {
		{ Text = "Aren't you the one who wouldn't marry?", Lines = { "I said I'd marry the man who could outrun me. I'm still waiting. Run with me sometime; you'll see why." } },
	},
	Progress = { "The Lion Terrace. Their hides turn bronze; your blade won't. Aim for the mouth." },
	Complete = {
		"A den under the sea-god's broken knee. Bones, bronze shavings, and a bed of laurel. They've been living like kings.",
		"Good work. You hunt quiet for someone who glows.",
	},
	Steps = {
		{
			Text = "Thin the pride on the Lion Terrace.",
			Objectives = {
				{ Type = "Kill", Mob = "nemean_cub", Camp = "LionTerrace", Count = 8, Text = "Slay Nemean lions on the Lion Terrace" },
				{ Type = "Explore", Position = v(62, 8), Radius = 16, Text = "Find the lions' den under Poseidon's broken statue" },
			},
		},
	},
	Rewards = { XpPct = 0.24, Gold = 300, GoldScale = true, Essence = 55 },
}

defs.ol_side_hunt_2 = {
	Kind = "Side", Line = "Atalanta's Last Hunt", Zone = "Olympus", Order = 2, Level = 39, MinLevel = 38, Requires = { "ol_side_hunt_1" },
	Name = "Golden Manes",
	Giver = "Atalanta", TurnIn = "Atalanta",
	Summary = "The pride's elders graze on the golden apples of the Hesperides, and their manes have turned to gold. Atalanta wants proof of which ones.",
	Offer = {
		"The old ones have gone to the Garden of the Hesperides. They eat the golden apples now. Their manes come in gold.",
		"Bring me a few of those manes. I want to know how many of them have tasted the garden, before one of them tastes me.",
	},
	Progress = { "The Garden of the Hesperides, east across the bridge of light. Gold manes." },
	Complete = {
		"Five. Five lions fat on immortal fruit. Hera will be furious. Good; I'd like to see her be anything again.",
		"One of them is bigger than the rest. Much bigger. I saw its tracks at the garden's heart.",
	},
	Steps = {
		{
			Text = "Take golden manes in the Garden of the Hesperides.",
			Objectives = {
				{ Type = "Collect", Item = "Golden Lion-Mane", Mob = "nemean_cub", Camp = "Hesperides", Chance = 0.45, Count = 5, Text = "Take golden manes from the lions in the Garden of the Hesperides" },
			},
		},
	},
	Rewards = { XpPct = 0.27, Gold = 340, GoldScale = true, Essence = 60, Runes = { { Id = "Swiftness", Count = 1 } } },
}

defs.ol_side_hunt_3 = {
	Kind = "Side", Line = "Atalanta's Last Hunt", Zone = "Olympus", Order = 3, Level = 41, MinLevel = 40, Requires = { "ol_side_hunt_2" },
	Name = "The Lion That Would Not Die",
	Giver = "Atalanta", TurnIn = "Atalanta",
	Summary = "The garden's greatest lion has eaten enough golden apples to think itself immortal. Prove it wrong.",
	Offer = {
		"The big one. It's eaten so many apples it shines. It thinks it can't die. Lions are like heroes that way.",
		"Find it in the garden and put it down. I'll take the hide. You take the glory. Fair split.",
	},
	Ask = {
		{ Text = "Why not hunt it yourself?", Lines = { "I did. Yesterday. My arrows bounced off. Today I brought you, and you're better than arrows." } },
	},
	Progress = { "The garden's champion. Big, gold, smug. You can't miss it." },
	Complete = {
		"Not immortal after all. Just well fed. The garden's quiet; even the apples look relieved.",
		"Here: Arcadian hunting gloves. My mother made them, back when gods still came to our weddings.",
	},
	Steps = {
		{
			Text = "Bring down the garden's champion.",
			Objectives = {
				{ Type = "KillElite", Camp = "Hesperides", Count = 1, Text = "Slay the pride's champion (an elite) in the Garden of the Hesperides" },
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 400, GoldScale = true, Essence = 70, Item = { Rarity = "Rare", Slot = "Gloves" } },
}

-- "The Muses' Missing Verses": Thalia, the Muse of comedy, has lost the Pantheon's songs to the harpies
defs.ol_side_muse_1 = {
	Kind = "Side", Line = "The Muses' Missing Verses", Zone = "Olympus", Order = 1, Level = 38, MinLevel = 37,
	Name = "Stolen Verses",
	Giver = "Thalia", TurnIn = "Thalia",
	Summary = "The harpies tore up the Muses' songbook and carried the pages to their eyrie. Thalia wants every scrap back.",
	Offer = {
		"Nine Muses, one songbook, and a flock of harpies who think paper is a type of food. Guess how that went.",
		"They tore it to scraps and flew it to the Eyrie. Get the scraps back. Most of them are mine; I wrote the funny ones.",
	},
	Progress = { "The Harpy Eyrie. Shiny things, shrieking, and my best jokes in their nests." },
	Complete = {
		"Six scraps. Half an ode, a limerick about Ares, and a recipe. Who put a recipe in the songbook? ...Melpomene. Of course.",
	},
	Steps = {
		{
			Text = "Take the songbook's scraps from the harpies.",
			Objectives = {
				{ Type = "Collect", Item = "Scrap of Song", Mob = "harpy", Camp = "HarpyEyrie", Chance = 0.5, Count = 6, Text = "Take scraps of song from the harpies at the Harpy Eyrie" },
			},
		},
	},
	Rewards = { XpPct = 0.25, Gold = 320, GoldScale = true, Essence = 55 },
}

defs.ol_side_muse_2 = {
	Kind = "Side", Line = "The Muses' Missing Verses", Zone = "Olympus", Order = 2, Level = 39, MinLevel = 38, Requires = { "ol_side_muse_1" },
	Name = "A Nest of Rhymes",
	Giver = "Thalia", TurnIn = "Thalia",
	Summary = "The songbook's cover and its best pages are woven into the harpies' nests. Search them while the harpies are busy.",
	Offer = {
		"The scraps are only half of it. The cover, gold leaf and all, is in a nest. Several nests. Harpies decorate.",
		"Search the nests at the Eyrie. Keep the harpies busy while you do; they're very protective of their interior design.",
	},
	Progress = { "The nests at the Eyrie. Gold leaf. Mind the beaks." },
	Complete = {
		"The cover! And the closing verse of the Hymn to Hestia, which nobody has sung in a century. I almost remember the tune.",
		"Almost. Comedy is timing, champion, and so is a hymn. Give me a moment.",
	},
	Steps = {
		{
			Text = "Search the harpies' nests.",
			Objectives = {
				{
					Type = "Interact", Object = "Item", Prompt = "Search", Name = "Harpy Nest",
					Positions = { v(-118, -268), v(-88, -236), v(-146, -230) },
					Text = "Search the harpies' nests for the songbook",
				},
				{ Type = "Kill", Mob = "harpy", Camp = "HarpyEyrie", Count = 6, Text = "Keep the harpies of the Eyrie busy" },
			},
		},
	},
	Rewards = { XpPct = 0.27, Gold = 340, GoldScale = true, Essence = 60 },
}

defs.ol_side_muse_3 = {
	Kind = "Side", Line = "The Muses' Missing Verses", Zone = "Olympus", Order = 3, Level = 40, MinLevel = 39, Requires = { "ol_side_muse_2" },
	Name = "An Encore at the Temple",
	Giver = "Thalia", TurnIn = "Thalia",
	Summary = "A hymn must be sung where the gods can hear it. Sing the recovered verses on the steps of the Temple of the Twelve, then tell Aglaia the hearth has its song again.",
	Offer = {
		"A hymn is a letter to a god. You don't post it from a stall; you deliver it. The Temple of the Twelve, on the Terrace of Iris.",
		"Stand on the steps and sing. Badly is fine. The gods were never as picky as the critics. Then go and tell Aglaia.",
	},
	Progress = { "The Temple of the Twelve, then Aglaia at the hearth. Projection, champion. From the belly." },
	Complete = {
		"Aglaia says the flame leaned toward the terrace while you sang. Leaned! Fire doesn't lean for anybody.",
		"Take this. Muses don't get paid, but we do get given things, and somebody gave me far too many rings.",
	},
	Steps = {
		{
			Text = "Sing at the Temple of the Twelve.",
			Objectives = {
				{ Type = "Explore", Position = v(-78, 72), Radius = 14, Text = "Sing the Hymn to Hestia on the steps of the Temple of the Twelve" },
			},
		},
		{
			Text = "Tell Aglaia.",
			Objectives = {
				{
					Type = "Talk", Npc = "Aglaia", Text = "Tell Aglaia the hymn has been sung",
					Choice = "The Muses' Hymn to Hestia has been sung again.",
					Lines = {
						"I know. I heard it. The whole hearth heard it; the flame stood up like a dog at a familiar step.",
						"Nobody has sung to Hestia in a hundred years. We forgot that fires like to be thanked. Thank Thalia for me.",
					},
					Replies = {
						{ Text = "Was it any good?", Lines = { "It was off-key, too slow, and you forgot the second verse. It was the best thing I have heard in a century." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 380, GoldScale = true, Essence = 65, Item = { MinRarity = "Rare", Slot = "Ring" } },
}

-- "Kedalion's Forge-Work": Hephaestus's old apprentice keeps the forge island, and wants to finish his master's last commission
defs.ol_side_kedalion_1 = {
	Kind = "Side", Line = "Kedalion's Forge-Work", Zone = "Olympus", Order = 1, Level = 42, MinLevel = 41,
	Name = "Hearts of Marble",
	Giver = "Kedalion", TurnIn = "Kedalion",
	Summary = "The marble sentinels at the Forge of Hephaestus were built around heart-stones that still hold the god's heat. Kedalion needs four.",
	Offer = {
		"Hephaestus left one commission unfinished when the Pantheon broke: a lens to let a blind man see the stars. I carried that man once, on my shoulders. Orion.",
		"The lens needs heat that never cools. The forge's marble sentinels have it, in their heart-stones. Break them; bring me four.",
	},
	Ask = {
		{ Text = "You carried Orion?", Lines = { "Across the whole sea, toward the sunrise, so it could heal his eyes. He was heavy. He also wouldn't stop talking about hunting." } },
	},
	Progress = { "The sentinels at the forge, across the bridge. Heart-stones are behind the chest plate." },
	Complete = {
		"Still warm. Still his. My master's hands made these; I can feel the thumbprints.",
	},
	Steps = {
		{
			Text = "Break the forge's sentinels.",
			Objectives = {
				{ Type = "Collect", Item = "Sentinel Heart-Stone", Mob = "marble_sentinel", Camp = "HephaestusForge", Chance = 0.45, Count = 4, Text = "Take heart-stones from the marble sentinels at the Forge of Hephaestus" },
			},
		},
	},
	Rewards = { XpPct = 0.26, Gold = 380, GoldScale = true, Essence = 65 },
}

defs.ol_side_kedalion_2 = {
	Kind = "Side", Line = "Kedalion's Forge-Work", Zone = "Olympus", Order = 2, Level = 44, MinLevel = 43, Requires = { "ol_side_kedalion_1" },
	Name = "Thunder-Iron",
	Giver = "Kedalion", TurnIn = "Kedalion",
	Summary = "The lens's frame must be forged from thunder-iron: the metal left where Zeus's bolts strike. The storm keres of the Stormwall hoard it.",
	Offer = {
		"Heat, done. Now a frame. Thunder-iron: where Zeus's bolts hit the Stormwall, the rock turns to a black metal that rings like a bell.",
		"The storm keres collect it. Don't ask me why; they're keres, they collect everything that hurts. Take it off them.",
	},
	Progress = { "The Stormwall, north of the forge. Don't stand under the pylons." },
	Complete = {
		"Listen. Tap it. Hear that? It still remembers the lightning. This will hold a star.",
	},
	Steps = {
		{
			Text = "Take thunder-iron at the Stormwall.",
			Objectives = {
				{ Type = "Kill", Mob = "storm_ker", Camp = "Stormwall", Count = 6, Text = "Slay storm keres at the Stormwall" },
				{ Type = "Collect", Item = "Thunder-Iron", Mob = "storm_ker", Camp = "Stormwall", Chance = 0.4, Count = 4, Text = "Take thunder-iron from the storm keres" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 420, GoldScale = true, Essence = 70, Runes = { { Id = "Fury", Count = 1 } } },
}

defs.ol_side_kedalion_3 = {
	Kind = "Side", Line = "Kedalion's Forge-Work", Zone = "Olympus", Order = 3, Level = 45, MinLevel = 44, Requires = { "ol_side_kedalion_2" },
	Name = "A Lens for Orion",
	Giver = "Kedalion", TurnIn = "Kedalion",
	Summary = "The lens is finished. Kedalion won't believe it's right until the only other craftsman on the mountain looks through it: take it to Daedalus at the hearth.",
	Offer = {
		"It's done. I think it's done. Hephaestus would have known. I only ever held the tongs.",
		"Take it to Daedalus at the hearth. He'll find a flaw. He always finds a flaw. If he finds only one, it's perfect.",
	},
	Progress = { "Daedalus, at Hestia's Hearth. Don't let him keep it." },
	Complete = {
		"One flaw? ONE? Ha! That's as good as my master ever did.",
		"Orion is a constellation now; he doesn't need it. But somebody will. Take this blade, forged on the same anvil. It's only fair.",
	},
	Steps = {
		{
			Text = "Show the lens to Daedalus.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Daedalus", Item = "Kedalion's Star-Lens", Text = "Take Kedalion's star-lens to Daedalus at the hearth",
					Lines = {
						"What's this? A lens? Thunder-iron frame, marble-heart glass... Kedalion made this? Kedalion, who used to drop the tongs?",
						"Hm. Hmmm. The focus is a hair long. One flaw. One. Tell him I said it's very nearly as good as mine. He'll know what that means.",
					},
					Replies = {
						{ Text = "Is it as good as yours?", Lines = { "...Don't tell him. It's better." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.34, Gold = 460, GoldScale = true, Essence = 80, Item = { MinRarity = "Rare", Slot = "Weapon" } },
}

-- Bounties: the herm of Hestia's Hearth (wave 9, stream A)
local OLYMPUS_PAID = { "Bounty paid. The hearth burns a little higher for it. -- Aglaia, Keeper of Hestia's Flame" }

bounty("b_ol_automatons", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Scrap Bronze", Level = 35, MinLevel = 35, MaxLevel = 55,
	Summary = "The Colonnade's automatons still march on the hearth in ranks. Break the ranks.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Break the automatons.", Objectives = { { Type = "Kill", Mob = "bronze_hoplite", Camp = "BrokenColonnade", Count = 12, Text = "Destroy bronze automatons at the Broken Colonnade" } } } },
	Rewards = { XpPct = 0.22, Gold = 260, GoldScale = true, Essence = 50 },
})
bounty("b_ol_claws", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Claws That Cut Bronze", Level = 36, MinLevel = 36, MaxLevel = 55,
	Summary = "Daedalus pays for Nemean claws: nothing else on the mountain cuts his bronze clean. Bring him some.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Take the claws.", Objectives = { { Type = "Collect", Item = "Nemean Claw", Mob = "nemean_cub", Camp = "LionTerrace", Chance = 0.5, Count = 6, Text = "Take Nemean claws on the Lion Terrace" } } } },
	Rewards = { XpPct = 0.24, Gold = 270, GoldScale = true, Essence = 52 },
})
bounty("b_ol_harpies", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Feather Duster", Level = 38, MinLevel = 38, MaxLevel = 57,
	Summary = "WANTED: fewer harpies. They stole the bounty notice. Then the nail. Then the board.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Ground the harpies.", Objectives = { { Type = "Kill", Mob = "harpy", Camp = "HarpyEyrie", Count = 12, Text = "Slay harpies at the Harpy Eyrie" } } } },
	Rewards = { XpPct = 0.25, Gold = 290, GoldScale = true, Essence = 55 },
})
bounty("b_ol_sentinels", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Cold Marble", Level = 41, MinLevel = 41, MaxLevel = 58,
	Summary = "The forge's marble sentinels have started walking the bridges at night. Send them back to being statues.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Shatter the sentinels.", Objectives = { { Type = "Kill", Mob = "marble_sentinel", Camp = "HephaestusForge", Count = 8, Text = "Shatter marble sentinels at the Forge of Hephaestus" } } } },
	Rewards = { XpPct = 0.26, Gold = 320, GoldScale = true, Essence = 60 },
})
bounty("b_ol_sparks", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Bottled Lightning", Level = 43, MinLevel = 43, MaxLevel = 60,
	Summary = "Kedalion wants storm-sparks for the forge. The storm keres keep them in their teeth. Mind your fingers.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Take the sparks.", Objectives = { { Type = "Collect", Item = "Storm-Spark", Mob = "storm_ker", Camp = "Stormwall", Chance = 0.5, Count = 6, Text = "Take storm-sparks from the keres at the Stormwall" } } } },
	Rewards = { XpPct = 0.27, Gold = 340, GoldScale = true, Essence = 64 },
})
bounty("b_ol_survey", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Walk the Bridges", Level = 35, MinLevel = 35, MaxLevel = 55,
	Summary = "The bridges of light flicker. Walk them and report: the Terrace of Iris, Apollo's garden and the forge.",
	Complete = OLYMPUS_PAID,
	Steps = {
		{
			Text = "Walk the bridges.",
			Objectives = {
				{ Type = "Explore", Position = v(0, 110), Radius = 22, Text = "Check the Terrace of Iris" },
				{ Type = "Explore", Position = v(250, 190), Radius = 22, Text = "Check Apollo's statue in the Garden of the Hesperides" },
				{ Type = "Explore", Position = v(300, -10), Radius = 22, Text = "Check the Forge of Hephaestus" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 260, GoldScale = true, Essence = 50 },
})
bounty("b_ol_elite", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Unworthy of Olympus", Level = 40, MinLevel = 40, MaxLevel = 60,
	Summary = "Aglaia has written the names of the Heights' worst monsters in ash on the herm. Wipe three away.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters on the Shattered Heights" } } } },
	Rewards = { XpPct = 0.3, Gold = 380, GoldScale = true, Essence = 75, Item = { MinRarity = "Magic" } },
})
bounty("b_ol_talos", {
	Board = "OlympusBoard", Zone = "Olympus", Name = "Bounty: Pull the Nail", Level = 45, MinLevel = 44, MaxLevel = 62,
	Summary = "Talos has stood up on the Bronze Throne again. Daedalus says he's sorry. Pull the nail anyway.",
	Complete = OLYMPUS_PAID,
	Steps = { { Text = "Bring down Talos.", Objectives = { { Type = "KillBoss", Boss = "Talos", Text = "Bring down Talos on the Bronze Throne" } } } },
	Rewards = { XpPct = 0.35, Gold = 440, GoldScale = true, Essence = 90, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- Frostveil side questlines (wave 9, stream A): Hrafn's midwinter mead, Ásta's drowned crew, Eitri's cold forge
----------------------------------------------------------------------------------------------------

-- "Midwinter Mead": Ravenhold's brewer means to brew a mead strong enough to make a year of night bearable
defs.fv_side_mead_1 = {
	Kind = "Side", Line = "Midwinter Mead", Zone = "Frostveil", Order = 1, Level = 46, MinLevel = 45,
	Name = "Honey Gone Hard",
	Giver = "Hrafn", TurnIn = "Hrafn",
	Summary = "The frost wraiths roost in the Rimewood's old hives and have frozen the honeycomb solid. Hrafn wants it back, frozen or not.",
	Offer = {
		"A year without sun and the mead has run out. Do you know what a Norse town is without mead? A very cold, very honest town. Horrible.",
		"The wild hives in the Rimewood are still full. The frost wraiths sit in them. The comb's frozen to stone, but stone can be thawed. Bring me some.",
	},
	Progress = { "The Rimewood, east along the road. Wraiths in the hives. Comb in the wraiths, somehow." },
	Complete = {
		"Honeycomb! Hard as an axe-head, and it smells like summer when you breathe on it. Ha! Smell that!",
	},
	Steps = {
		{
			Text = "Take frozen honeycomb from the Rimewood.",
			Objectives = {
				{ Type = "Kill", Mob = "frost_wraith", Camp = "Rimewood", Count = 6, Text = "Banish frost wraiths in the Rimewood" },
				{ Type = "Collect", Item = "Frozen Honeycomb", Mob = "frost_wraith", Camp = "Rimewood", Chance = 0.5, Count = 5, Text = "Take frozen honeycomb from the wraiths" },
			},
		},
	},
	Rewards = { XpPct = 0.24, Gold = 440, GoldScale = true, Essence = 70 },
}

defs.fv_side_mead_2 = {
	Kind = "Side", Line = "Midwinter Mead", Zone = "Frostveil", Order = 2, Level = 48, MinLevel = 47, Requires = { "fv_side_mead_1" },
	Name = "A Vat Worth Drinking From",
	Giver = "Hrafn", TurnIn = "Hrafn",
	Summary = "Mead won't work in a cold vat. Hrafn needs thick rimewolf pelts from the Wolfden to wrap it while it brews.",
	Offer = {
		"Honey's thawing. Problem: the vat freezes every night, and frozen mead is just a sad sweet rock.",
		"Thick pelts from the Wolfden, the big grey ones. Wrap the vat, keep it warm. The wolves won't mind. Well. They'll mind.",
	},
	Progress = { "The Wolfden, past the Rimewood. The thick pelts, from the big ones." },
	Complete = {
		"Wrapped and warm. Listen: it's bubbling. That's the sound of morale, champion.",
	},
	Steps = {
		{
			Text = "Take pelts at the Wolfden.",
			Objectives = {
				{ Type = "Kill", Mob = "rimewolf", Camp = "Wolfden", Count = 8, Text = "Hunt rimewolves at the Wolfden" },
				{ Type = "Collect", Item = "Thick Rimewolf Pelt", Mob = "rimewolf", Camp = "Wolfden", Chance = 0.45, Count = 4, Text = "Take thick rimewolf pelts" },
			},
		},
	},
	Rewards = { XpPct = 0.27, Gold = 480, GoldScale = true, Essence = 75 },
}

defs.fv_side_mead_3 = {
	Kind = "Side", Line = "Midwinter Mead", Zone = "Frostveil", Order = 3, Level = 49, MinLevel = 48, Requires = { "fv_side_mead_2" },
	Name = "The First Horn",
	Giver = "Hrafn", TurnIn = "Hrafn",
	Summary = "The midwinter mead is ready. By custom the first horn goes to the jarl and the second to the skald. Carry them.",
	Offer = {
		"It's ready. Gold as a sunrise, which is more than the sky's managed this year.",
		"The first horn goes to the jarl. The second to the skald, so he'll sing about it. Carry both, and don't sip. I'll know. I always know.",
	},
	Ask = {
		{ Text = "Is this the mead of poetry?", Lines = { "Kvasir's mead? Made from a god's blood? No. Mine's made from honey and stubbornness. Bragi won't know the difference by the third horn." } },
	},
	Progress = { "Ulfhild in her hall, Bragi by the fire. Jarl first. Custom." },
	Complete = {
		"The jarl laughed? Ulfhild LAUGHED? I haven't heard that in a year. And Bragi's already making a song. Three verses about bees.",
		"Here. My father's belt. He brewed for three jarls in it. It's lucky. It smells of honey. Mostly lucky.",
	},
	Steps = {
		{
			Text = "Carry the first horns.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Ulfhild", Item = "Horn of Midwinter Mead", Text = "Bring the first horn of mead to Ulfhild",
					Lines = {
						"Mead? Real mead? In the long night? Hrafn, you old miracle.",
						"...Gods. It tastes like the first warm day of spring. I'd forgotten that taste. I'd forgotten I'd forgotten it.",
					},
				},
				{
					Type = "Deliver", Npc = "Bragi", Item = "Second Horn of Mead", Text = "Bring the second horn to Bragi",
					Lines = {
						"For me? The skald's horn? Hrafn remembered the custom. Of course he did, he's been waiting a year to use it.",
						"Ahh. There it is. A song in a cup. Give me a moment; I feel a verse coming on. Possibly about bees.",
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 520, GoldScale = true, Essence = 80, Item = { Rarity = "Rare", Slot = "Belt" } },
}

-- "The Sea-Raven's Crew": a fisher-wife wants her drowned husband's crew remembered properly
defs.fv_side_crew_1 = {
	Kind = "Side", Line = "The Sea-Raven's Crew", Zone = "Frostveil", Order = 1, Level = 51, MinLevel = 50,
	Name = "Arm-Rings of the Drowned",
	Giver = "Asta", TurnIn = "Asta",
	Summary = "The crew of Thorgest's boat, the Sea-Raven, walk with the drowned at the Hulk. They still wear their silver arm-rings. Ásta wants them back.",
	Offer = {
		"My husband Thorgest took the Sea-Raven out the week the sun went. Six men. None came back. Not as men.",
		"They walk with the drowned at the Hulk now. They wear the arm-rings I gave them, every one, with their names in the silver. Bring them home. Please.",
	},
	Progress = { "The Drowned Hulk, the north shore. Silver rings with names." },
	Complete = {
		"Ketil. Orm. Svein. Thorgest... His. That's his. I scratched the T crooked; he never let me fix it.",
		"Thank you. They're resting now, aren't they? Tell me they're resting.",
	},
	Steps = {
		{
			Text = "Free the Sea-Raven's crew.",
			Objectives = {
				{ Type = "Kill", Mob = "draugr", Camp = "DrownedHulk", Count = 6, Text = "Lay the drowned to rest at the Drowned Hulk" },
				{ Type = "Collect", Item = "Silver Arm-Ring", Mob = "draugr", Camp = "DrownedHulk", Chance = 0.45, Count = 4, Text = "Recover the crew's silver arm-rings" },
			},
		},
	},
	Rewards = { XpPct = 0.26, Gold = 540, GoldScale = true, Essence = 85 },
}

defs.fv_side_crew_2 = {
	Kind = "Side", Line = "The Sea-Raven's Crew", Zone = "Frostveil", Order = 2, Level = 52, MinLevel = 51, Requires = { "fv_side_crew_1" },
	Name = "Stones for Those at Sea",
	Giver = "Asta", TurnIn = "Asta",
	Summary = "The drowned have no barrow. Cut their names on memorial stones by the Hulk, then ask Bragi for a death-song so the names are carried.",
	Offer = {
		"Men lost at sea get no barrow. Only a stone on the shore, with their names, facing the water so they can find their way back.",
		"Cut the stones by the Hulk; I've drawn the runes for you. Then ask Bragi for their song. A name nobody sings is only scratches.",
	},
	Progress = { "The stones by the Hulk, then Bragi. Six names. Don't spell Orm with two Rs; he hated that." },
	Complete = {
		"Bragi sang it in the hall tonight. Everyone stood. Even the children, who never knew them.",
		"Take Thorgest's ring. I have him in the song now. The silver should go on doing something brave.",
	},
	Steps = {
		{
			Text = "Cut the memorial stones.",
			Objectives = {
				{
					Type = "Interact", Object = "Altar", Prompt = "Carve the names", Name = "Memorial Stone",
					Positions = { v(150, -118), v(196, -126) },
					Text = "Cut the crew's names on the memorial stones by the Drowned Hulk",
				},
			},
		},
		{
			Text = "Ask Bragi for a death-song.",
			Objectives = {
				{
					Type = "Talk", Npc = "Bragi", Text = "Ask Bragi for the Sea-Raven's death-song",
					Choice = "Ásta asks a song for the crew of the Sea-Raven.",
					Lines = {
						"The Sea-Raven. Thorgest, Ketil, Orm, Svein, the two Hallr brothers. Of course I'll sing them.",
						"A death-song is a rope, champion. One end on the shore, one in the water. As long as someone holds their end, the dead don't drift.",
					},
					Replies = {
						{ Text = "Do the dead hear it?", Lines = { "The living do. That's who it's for, mostly. The dead are just glad of the company." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 580, GoldScale = true, Essence = 90, Item = { MinRarity = "Rare", Slot = "Ring" } },
}

-- "Eitri's Cold Forge": a dwarf-smith came down from the mountain when his forge froze, and wants it back
defs.fv_side_eitri_1 = {
	Kind = "Side", Line = "Eitri's Cold Forge", Zone = "Frostveil", Order = 1, Level = 53, MinLevel = 52,
	Name = "Rime-Hearts",
	Giver = "Eitri", TurnIn = "Eitri",
	Summary = "The rime golems of the Glacier's Maw are built round hearts of never-melting ice. Eitri wants four to cool his quenching trough.",
	Offer = {
		"Don't look at the beard. Everyone looks at the beard. Eitri, son of Ívaldi, smith. My brother and I made Thor's hammer. Yes, that one.",
		"My forge is in the Glacier's Maw, and the golems have it. Their hearts are ice that never melts: the best quenching ice in nine worlds. Bring me four.",
	},
	Progress = { "The Glacier's Maw, east of the Frozen Falls. The golems' hearts glow blue." },
	Complete = {
		"Ha! Feel that cold. It bites back. A blade quenched in this will never lose its edge.",
	},
	Steps = {
		{
			Text = "Take rime-hearts in the Glacier's Maw.",
			Objectives = {
				{ Type = "Collect", Item = "Rime-Heart", Mob = "rime_golem", Camp = "GlacierMaw", Chance = 0.45, Count = 4, Text = "Take rime-hearts from the golems in the Glacier's Maw" },
			},
		},
	},
	Rewards = { XpPct = 0.28, Gold = 600, GoldScale = true, Essence = 95 },
}

defs.fv_side_eitri_2 = {
	Kind = "Side", Line = "Eitri's Cold Forge", Zone = "Frostveil", Order = 2, Level = 54, MinLevel = 53, Requires = { "fv_side_eitri_1" },
	Name = "The Tool-Chest",
	Giver = "Eitri", TurnIn = "Eitri",
	Summary = "Eitri left his tool-chest at his forge when the trolls came. Clear the trolls from the Maw and bring it back.",
	Offer = {
		"Hearts, good. Now my tools. I left the chest at the forge when the frost trolls came. A dwarf does not run. A dwarf makes a strategic downhill decision.",
		"Clear the trolls and fetch the chest. Don't open it. Not because it's secret; because the tongs are sharp and I packed in a hurry.",
	},
	Progress = { "The Glacier's Maw. Trolls first, then the chest by the ice spires." },
	Complete = {
		"My tongs! My good hammer! My other good hammer! And my worst hammer, which I'm keeping for sentimental reasons.",
		"Here: a shield-boss I made while waiting. Forged with a rime-heart quench. Hit something with it; it'll still be sharp next winter.",
	},
	Steps = {
		{
			Text = "Clear the Maw and recover the chest.",
			Objectives = {
				{ Type = "Kill", Mob = "frost_troll", Camp = "GlacierMaw", Count = 5, Text = "Slay frost trolls in the Glacier's Maw" },
				{ Type = "Interact", Object = "Chest", Prompt = "Recover", Name = "Eitri's Tool-Chest", Position = v(398, -266), Text = "Recover Eitri's tool-chest from his frozen forge" },
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 660, GoldScale = true, Essence = 110, Item = { MinRarity = "Rare", Slot = "Offhand" } },
}

-- Bounties: the notice-pole of Ravenhold (wave 9, stream A)
local FROSTVEIL_PAID = { "Bounty paid. Ravenhold pays in silver, and in songs. -- Ulfhild, Jarl of Ravenhold" }

bounty("b_fv_wraiths", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Breath on the Glass", Level = 45, MinLevel = 45, MaxLevel = 62,
	Summary = "Frost wraiths have been breathing on the longhouse windows at night. Make them stop breathing.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Banish the wraiths.", Objectives = { { Type = "Kill", Mob = "frost_wraith", Camp = "Rimewood", Count = 12, Text = "Banish frost wraiths in the Rimewood" } } } },
	Rewards = { XpPct = 0.22, Gold = 340, GoldScale = true, Essence = 70 },
})
bounty("b_fv_pelts", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Winter Furs", Level = 46, MinLevel = 46, MaxLevel = 62,
	Summary = "Sigrun's out of furs and the children are wearing three cloaks each. Bring pelts from the Wolfden.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Take pelts.", Objectives = { { Type = "Collect", Item = "Rimewolf Pelt", Mob = "rimewolf", Camp = "Wolfden", Chance = 0.55, Count = 6, Text = "Take rimewolf pelts at the Wolfden" } } } },
	Rewards = { XpPct = 0.24, Gold = 360, GoldScale = true, Essence = 72 },
})
bounty("b_fv_draugr", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Back to Bed", Level = 48, MinLevel = 48, MaxLevel = 64,
	Summary = "The draugr have climbed out of the barrows again. Put them back. Firmly.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Lay the draugr to rest.", Objectives = { { Type = "Kill", Mob = "draugr", Camp = "DraugrBarrows", Count = 12, Text = "Lay draugr to rest at the Draugr Barrows" } } } },
	Rewards = { XpPct = 0.25, Gold = 390, GoldScale = true, Essence = 76 },
})
bounty("b_fv_valkyries", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Fallen Feathers", Level = 50, MinLevel = 50, MaxLevel = 66,
	Summary = "Gróa reads the future in valkyrie feathers. The fallen ones still have plenty. Fetch some.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Take valkyrie feathers.", Objectives = { { Type = "Collect", Item = "Valkyrie Feather", Mob = "valkyrie", Chance = 0.5, Count = 5, Text = "Take feathers from fallen valkyries" } } } },
	Rewards = { XpPct = 0.26, Gold = 420, GoldScale = true, Essence = 80 },
})
bounty("b_fv_trolls", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Troll Toll", Level = 52, MinLevel = 52, MaxLevel = 68,
	Summary = "Frost trolls have been charging a toll on the north road. The toll is people. Close the road to trolls.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Slay frost trolls.", Objectives = { { Type = "Kill", Mob = "frost_troll", Count = 6, Text = "Slay frost trolls" } } } },
	Rewards = { XpPct = 0.27, Gold = 450, GoldScale = true, Essence = 85 },
})
bounty("b_fv_survey", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: The Long Patrol", Level = 45, MinLevel = 45, MaxLevel = 62,
	Summary = "Walk the jarl's patrol: the Rimewood's cold hearth, Skald's Crossing and the Frozen Falls. Count the tracks.",
	Complete = FROSTVEIL_PAID,
	Steps = {
		{
			Text = "Walk the patrol.",
			Objectives = {
				{ Type = "Explore", Position = v(-40, 238), Radius = 20, Text = "Check the cold hearth in the Rimewood" },
				{ Type = "Explore", Position = v(50, -75), Radius = 22, Text = "Check Skald's Crossing" },
				{ Type = "Explore", Position = v(268, -300), Radius = 22, Text = "Check the Frozen Falls" },
			},
		},
	},
	Rewards = { XpPct = 0.22, Gold = 340, GoldScale = true, Essence = 70 },
})
bounty("b_fv_elite", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Names in the Snow", Level = 50, MinLevel = 50, MaxLevel = 68,
	Summary = "The jarl has cut the names of the north's worst beasts into the pole. Cut three more out of the world.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters in Frostveil" } } } },
	Rewards = { XpPct = 0.3, Gold = 500, GoldScale = true, Essence = 95, Item = { MinRarity = "Magic" } },
})
bounty("b_fv_hrimthurs", {
	Board = "FrostveilBoard", Zone = "Frostveil", Name = "Bounty: Open the Fist", Level = 55, MinLevel = 54, MaxLevel = 70,
	Summary = "Hrimthurs has climbed back onto his throne and closed his fist on the morning. Open it again.",
	Complete = FROSTVEIL_PAID,
	Steps = { { Text = "Break Hrimthurs.", Objectives = { { Type = "KillBoss", Boss = "Hrimthurs", Text = "Break Hrimthurs on the Jotun's Throne" } } } },
	Rewards = { XpPct = 0.35, Gold = 580, GoldScale = true, Essence = 110, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- The Waygate worlds (wave 5, zones builder): Chapter VI, the Sunken Labyrinth (55-65). The rekindled sunstone of
-- Frostveil points south over the sea to drowned Crete: She Who Rises carried the stolen dawns down through the
-- Labyrinth of Knossos, whose heart is a door into Hell, and set Zodd the Immortal to guard it behind her.
----------------------------------------------------------------------------------------------------

local LABYRINTH = "Chapter VI: The Sunken Labyrinth"
local LABYRINTH_PAID = { "Bounty paid. The tide brings coin as well as wreckage. -- Deukalion, Prince of Knossos" }

defs.lb_arrival = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 1, Level = 55, MinLevel = 55, Requires = { "fv_hrimthurs" },
	Name = "The Sunstone Points South",
	Giver = "Ulfhild", TurnIn = "Deukalion",
	Summary = "The sunstone from the Drowned Hulk burns again, and it points south over the sea. Take the Waygate to drowned Crete and find the harbour town of Amnisos.",
	Offer = {
		"The valkyrie's sunstone. It was dark, and now it burns, and it will not stop pointing south. Past the sea. Past every map Bragi owns.",
		"Our skalds remember an island of bulls and a king's maze, a long way south, where the dawn rose out of the water. She went there, Godforged. The stone is sure.",
		"Take the Waygate. Ravenhold will keep a seat by the fire for you. Don't make us keep it long.",
	},
	Progress = { "Through the Waygate to the Sunken Labyrinth. Amnisos is behind the old walls by the Waygate." },
	Complete = {
		"A northern sunstone, burning, in the hand of a stranger. The priestess dreamed of this. I thought she was dreaming about breakfast.",
		"Welcome to Amnisos, Godforged. It used to be the harbour of the greatest palace in the world. Now it is the harbour of whatever the tide brings in. Today, that is you.",
	},
	Steps = {
		{
			Text = "Find Amnisos in the Sunken Labyrinth.",
			Objectives = {
				{ Type = "Explore", Position = v(-330, 250), Radius = 40, Text = "Enter the walls of Amnisos" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 680, GoldScale = true, Essence = 150 },
}

defs.lb_marsh = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 2, Level = 56, MinLevel = 55, Requires = { "lb_arrival" },
	Name = "Leeches in the Reeds",
	Giver = "Deukalion", TurnIn = "Deukalion",
	Summary = "The Reed Marsh east of Amnisos crawls with Lernaean leeches, and a hydra spawn nests in its pools. Clear it so the town can cut reeds and fish again.",
	Offer = {
		"The marsh was our larder. Reeds for roofs, eels for supper. Now it is full of leeches the size of a man, and they come from the hydra's blood.",
		"Something in the pools is still growing heads. Kill it before it grows enough of them to remember its mother.",
	},
	Ask = {
		{ Text = "The hydra? Didn't Herakles kill it?", Lines = { "He did. He cut off every head and burned every neck. He was not careful about the blood." } },
	},
	Progress = { "The Reed Marsh lies east of the walls, along the canal road." },
	Complete = {
		"Hydra scales. Still warm, still twitching. Akakallis will want these. She wants everything that twitches.",
		"The fishers can go back out. Good. A town that can't feed itself starts listening to the sea, and the sea has been saying terrible things.",
	},
	Steps = {
		{
			Text = "Clear the Reed Marsh.",
			Objectives = {
				{ Type = "Kill", Mob = "lernaean_leech", Camp = "ReedMarsh", Count = 8, Text = "Slay Lernaean leeches in the Reed Marsh" },
				{ Type = "Kill", Mob = "hydra_spawn", Camp = "ReedMarsh", Count = 2, Text = "Slay hydra spawn in the Reed Marsh" },
				{ Type = "Collect", Item = "Hydra Scale", Mob = "hydra_spawn", Chance = 0.6, Count = 2, Text = "Take hydra scales" },
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 720, GoldScale = true, Essence = 160, Item = { Rarity = "Rare", Slot = "Boots" } },
}

defs.lb_halls = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 3, Level = 57, MinLevel = 56, Requires = { "lb_marsh" },
	Name = "The Fallen Horns",
	Giver = "Akakallis", TurnIn = "Akakallis",
	Summary = "In the Flooded Halls west of the maze, naga guards coil round the cracked horns of consecration. Drive them off and raise the horns again.",
	Offer = {
		"The Flooded Halls were the palace storerooms. Under the water there are three altars, each crowned with the sacred horns. All three are fallen.",
		"Naga have made a nest there. Serpent-folk, older than our kings. They guard the fallen horns as if they were told to.",
		"Drive them off and raise the horns. When the horns stand, the maze's wards remember what they are for.",
	},
	Progress = { "The Flooded Halls lie north-west, past the canal. Look for the altars among the columns." },
	Complete = {
		"I felt the wards wake, like cold water down my spine. The snakes on my arms turned north, all at once. Toward the heart.",
		"The naga were told to guard those horns, Godforged. By a woman made of light. She knew we would try to wake the wards. She wanted us not to.",
	},
	Steps = {
		{
			Text = "Retake the Flooded Halls.",
			Objectives = {
				{ Type = "Kill", Mob = "naga_guard", Camp = "FloodedHalls", Count = 6, Text = "Slay naga guards in the Flooded Halls" },
				{
					Type = "Interact", Object = "Altar", Prompt = "Raise the horns", Name = "Fallen Horns",
					Positions = { v(-375, -80), v(-345, -113), v(-405, -80) },
					Text = "Raise the fallen horns of consecration",
				},
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 760, GoldScale = true, Essence = 160, Item = { MinRarity = "Rare" } },
}

defs.lb_shoals = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 4, Level = 59, MinLevel = 57, Requires = { "lb_halls" },
	Name = "The Sirens' Pearl",
	Giver = "Deukalion", TurnIn = "Akakallis",
	Summary = "The sirens of the eastern shoals have been singing ships onto the rocks, and one sings of a woman of light. Silence them and bring Akakallis the pearl from their throats.",
	Offer = {
		"The sirens of the shoals sing a new song. My sailors heard it before they drowned. The last one lived long enough to tell me the words.",
		"She walked on the water, they sing, and the sun was in her arms, and she went down into the maze and did not come up.",
		"Every siren keeps her songs in a pearl at her throat. Bring one to the priestess. She can listen to it without drowning. Probably.",
	},
	Progress = { "The Siren Shoals are east, past the Serpent Stair. Plug your ears. It won't help." },
	Complete = {
		"I heard it. The whole song. She sang it herself, Godforged, the sirens only learned it from her.",
		"She did not go into the maze to hide. She went down. Through it. The heart of the Labyrinth opens into the fire, and she carried every stolen dawn through it.",
	},
	Steps = {
		{
			Text = "Silence the sirens.",
			Objectives = {
				{ Type = "Kill", Mob = "siren", Camp = "SirenShoals", Count = 8, Text = "Silence sirens on the Siren Shoals" },
				{ Type = "Collect", Item = "Siren's Pearl", Mob = "siren", Camp = "SirenShoals", Chance = 0.35, Count = 1, Text = "Take a siren's song-pearl" },
			},
		},
		{
			Text = "Bring the pearl to Akakallis.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Akakallis", Item = "Siren's Pearl", Text = "Deliver the siren's pearl to Akakallis",
					Choice = "The prince says you can listen to this safely.",
					Lines = {
						"The prince is an optimist. Give it here. Stand back. If I start walking toward the sea, hit me.",
						"...She walks on the water, with the sun in her arms. She goes down into the maze. A door opens at its heart, and the fire breathes out.",
						"The sirens did not write this song. They heard it, from her own mouth, as she passed.",
					},
					Replies = {
						{ Text = "Are you all right?", Lines = { "My feet want to go swimming. The rest of me is fine. Talk to me about something dry." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 820, GoldScale = true, Essence = 180, Item = { Rarity = "Rare", Slot = "Gloves" } },
}

defs.lb_gallery = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 5, Level = 60, MinLevel = 59, Requires = { "lb_shoals" },
	Name = "The Garden of Statues",
	Giver = "Akakallis", TurnIn = "Akakallis",
	Summary = "Gorgons and basilisks have turned the Petrified Gallery into a garden of statues: the palace's lost bull-leapers among them. Slay the beasts and anoint the petrified with sea-oil.",
	Offer = {
		"Before we can open the maze, we need someone who knows its rings. The bull-leapers of the palace knew them. They ran it every spring, for sport.",
		"They are in the Petrified Gallery, north-east. Stone. Gorgons found them first, and basilisks after.",
		"Kill the beasts. Then pour this oil from the urns of the gallery over them. Stone forgets, if you are kind to it.",
	},
	Ask = {
		{ Text = "Will they really wake?", Lines = { "Not all of them. Enough of them. One remembered his name when I tried it on a cat last spring. The cat, I mean." } },
	},
	Progress = { "The Petrified Gallery lies north-east, past the Shoals. Don't look them in the eye." },
	Complete = {
		"Three bull-leapers, breathing. Shaking. Asking what year it is. I didn't have the heart.",
		"They drew the rings for me on the temple floor, every turn and every dead end. The broken maze is passable now, if you go the way they went.",
	},
	Steps = {
		{
			Text = "Clear the Petrified Gallery.",
			Objectives = {
				{ Type = "Kill", Mob = "gorgon", Camp = "PetrifiedGallery", Count = 4, Text = "Slay gorgons in the Petrified Gallery" },
				{ Type = "Kill", Mob = "basilisk", Camp = "PetrifiedGallery", Count = 4, Text = "Slay basilisks in the Petrified Gallery" },
			},
		},
		{
			Text = "Wake the bull-leapers.",
			Objectives = {
				{
					Type = "Interact", Object = "Urn", Prompt = "Anoint", Name = "Urn of Sea-Oil",
					Positions = { v(322, -178), v(358, -168), v(340, -158) },
					Text = "Anoint the petrified bull-leapers with sea-oil",
				},
			},
		},
	},
	Rewards = { XpPct = 0.48, Gold = 870, GoldScale = true, Essence = 190, Item = { MinRarity = "Rare", Slot = "Amulet" } },
}

defs.lb_maze = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 6, Level = 62, MinLevel = 60, Requires = { "lb_gallery" },
	Name = "The Heart of the Maze",
	Giver = "Deukalion", TurnIn = "Deukalion",
	Summary = "The minotaur calves roam the Broken Maze. Follow the bull-leapers' path through the rings and reach the Heart of the Maze.",
	Offer = {
		"The leapers' map is good. The calves of the old bull are not on it. They were born after the flood, out of the dark and the sea-salt and my grandfather's sins.",
		"Go through the Broken Maze. Cut down the calves, follow the leapers' turns, and stand at the heart. Then tell me what you see.",
	},
	Ask = {
		{ Text = "Your grandfather's sins?", Lines = { "Minos fed the bull Athenian children for nine years. The maze remembers. The calves are what remembering looks like." } },
	},
	Progress = { "The Broken Maze rings the Heart; enter from the Maze Gate on the canal." },
	Complete = {
		"A ring of stone and an open floor, you say, and heat coming up through the cracks. And on the north side, a road, and on the road, wings.",
		"So that is where the door is. Not in the heart itself. In the Court of Horns, where the kings were crowned. And something sits on it.",
	},
	Steps = {
		{
			Text = "Cross the Broken Maze.",
			Objectives = {
				{ Type = "Kill", Mob = "minotaur_calf", Camp = "BrokenMaze", Count = 6, Text = "Slay minotaur calves in the Broken Maze" },
			},
		},
		{
			Text = "Reach the heart.",
			Objectives = {
				{ Type = "Explore", Position = v(0, 0), Radius = 30, Text = "Stand in the Heart of the Maze" },
			},
		},
	},
	Rewards = { XpPct = 0.52, Gold = 930, GoldScale = true, Essence = 200, Item = { Rarity = "Rare", Slot = "Chest" } },
}

defs.lb_sanctum = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 7, Level = 64, MinLevel = 62, Requires = { "lb_maze" },
	Name = "The Drowned Sanctum",
	Giver = "Akakallis", TurnIn = "Akakallis",
	Summary = "The Court of Horns is sealed by the labrys of the old kings, and the key lies in the Drowned Sanctum, held by the lamia. Take it from them.",
	Offer = {
		"The Court of Horns is locked with a double axe. The labrys is our oldest sign, older than the bull. Only the labrys-key opens the Court.",
		"The kings kept it in the Drowned Sanctum, north-west, under the water. The lamia took it. Child-eaters, once queens. They like keeping things that belong to kings.",
	},
	Progress = { "The Drowned Sanctum lies north-west, beyond the Flooded Halls." },
	Complete = {
		"The labrys-key. My grandmother wore this on her wrist. I used to pull at it when I was small.",
		"With this, the Court opens. Take it to the prince, Godforged. It is his family's door. He should be the one to give you leave to break it.",
	},
	Steps = {
		{
			Text = "Storm the Drowned Sanctum.",
			Objectives = {
				{ Type = "Kill", Mob = "naga_guard", Camp = "DrownedSanctum", Count = 6, Text = "Slay naga guards in the Drowned Sanctum" },
				{ Type = "Kill", Mob = "lamia", Camp = "DrownedSanctum", Count = 3, Text = "Slay lamia in the Drowned Sanctum" },
				{ Type = "Collect", Item = "Labrys Key", Mob = "lamia", Camp = "DrownedSanctum", Chance = 0.4, Count = 1, Text = "Take the labrys-key from the lamia" },
			},
		},
	},
	Rewards = { XpPct = 0.55, Gold = 990, GoldScale = true, Essence = 210, Item = { MinRarity = "Epic" } },
}

defs.lb_zodd = {
	Kind = "Story", Zone = "Labyrinth", Chapter = LABYRINTH, Order = 8, Level = 65, MinLevel = 64, Requires = { "lb_sanctum" },
	Name = "Zodd the Immortal",
	Giver = "Deukalion", TurnIn = "Deukalion",
	Summary = "Zodd the Immortal, a winged beast-warrior, guards the door to the deep in the Court of Horns. Open the Court with the labrys-key and break him.",
	Offer = {
		"So. My grandmother's key, and a stranger to use it. My family would hate this. My family is underwater.",
		"Zodd sits in the Court of Horns, north of the heart. He laughs, they say, every time someone comes. He has been laughing for a year.",
		"He was not set there to keep us out, Godforged. He was set there to keep you busy. Every hour he holds you, she goes deeper. Don't give him the hour.",
	},
	Ask = {
		{ Text = "Can he actually die?", Lines = { "Everything that calls itself immortal has never met the right person. Be the right person." } },
	},
	Progress = { "The Court of Horns lies north of the Heart of the Maze, at the end of the kings' road." },
	Complete = {
		"He's down. The Immortal is down. Every bull on every fresco in Amnisos leapt at once. I saw it. I swear I saw it.",
		"The door is open, Godforged, and the air coming out of it is hot as a forge. She went down there. Into Gehenna, where the fires burn without light.",
		"Crete will remember you. Go on. I'll keep the harbour lit, so you can find your way back up.",
	},
	Steps = {
		{
			Text = "Defeat Zodd.",
			Objectives = {
				{ Type = "KillBoss", Boss = "Zodd", Text = "Defeat Zodd the Immortal in the Court of Horns" },
			},
		},
	},
	Rewards = { XpPct = 0.65, Gold = 1120, GoldScale = true, Essence = 240, Item = { MinRarity = "Legendary" } },
}

-- "Myrtilos's Lost Cargo": the trader's last ship went down off the shoals, and the serpents took the rest
defs.lb_side_cargo_1 = {
	Kind = "Side", Line = "Myrtilos's Lost Cargo", Zone = "Labyrinth", Order = 1, Level = 57, MinLevel = 56, Requires = { "lb_marsh" },
	Name = "Snakes in the Stores",
	Giver = "Myrtilos", TurnIn = "Myrtilos",
	Summary = "Python spawn dragged Myrtilos's salvaged amphorae up the Serpent Stair. Get them back before the snakes learn to drink wine.",
	Offer = {
		"I salvaged twelve amphorae from my poor ship. Twelve! Then the pythons came down the Serpent Stair and swallowed them. Whole. Jar and all.",
		"Snakes digest slowly, champion. Very slowly. If you hurry, the wine is still in there. Don't think about it too hard.",
	},
	Progress = { "The Serpent Stair rises east of the marsh. Look for very round snakes." },
	Complete = {
		"Six! Six jars, barely dented! A little slimy. A little warm. I'll call it 'aged in serpent'. People pay extra for a story.",
	},
	Steps = {
		{
			Text = "Recover the amphorae.",
			Objectives = {
				{ Type = "Kill", Mob = "python_spawn", Camp = "SerpentStair", Count = 6, Text = "Slay python spawn on the Serpent Stair" },
				{ Type = "Collect", Item = "Swallowed Amphora", Mob = "python_spawn", Camp = "SerpentStair", Chance = 0.5, Count = 6, Text = "Recover swallowed amphorae" },
			},
		},
	},
	Rewards = { XpPct = 0.28, Gold = 520, GoldScale = true, Essence = 110 },
}

defs.lb_side_cargo_2 = {
	Kind = "Side", Line = "Myrtilos's Lost Cargo", Zone = "Labyrinth", Order = 2, Level = 59, MinLevel = 58, Requires = { "lb_side_cargo_1" },
	Name = "The Strongboxes",
	Giver = "Myrtilos", TurnIn = "Myrtilos",
	Summary = "The real treasure of Myrtilos's ship, two bronze strongboxes, washed up on the Siren Shoals. Fetch them before the sirens sing someone else over to open them.",
	Offer = {
		"The wine was the cover. The strongboxes were the cargo. Two of them, bronze, with my seal. They washed up on the Siren Shoals.",
		"Don't open them. Don't listen to the sirens. And if the sirens tell you to open them, definitely don't open them.",
	},
	Ask = {
		{ Text = "What's in them?", Lines = { "Savings. Sentimental items. Mostly savings. If you must know, a lot of savings." } },
	},
	Progress = { "The Siren Shoals, east. Both boxes are somewhere on the sand." },
	Complete = {
		"Both seals intact! You are the most trustworthy person I have ever met, and I've met two priests.",
		"For you, a discount, forever. Forever starting tomorrow. Today I need to count.",
	},
	Steps = {
		{
			Text = "Recover the strongboxes.",
			Objectives = {
				{ Type = "Kill", Mob = "siren", Camp = "SirenShoals", Count = 5, Text = "Drive the sirens off the beach" },
				{
					Type = "Interact", Object = "Chest", Prompt = "Recover", Name = "Myrtilos's Strongbox",
					Positions = { v(358, 284), v(420, 226) },
					Text = "Recover Myrtilos's strongboxes from the Siren Shoals",
				},
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 680, GoldScale = true, Essence = 130, Item = { Rarity = "Rare", Slot = "Ring" } },
}

-- "The Horned Rites": Akakallis means to rekindle the old rites at the heart, and needs a Godforged to carry the fire
defs.lb_side_rites_1 = {
	Kind = "Side", Line = "The Horned Rites", Zone = "Labyrinth", Order = 1, Level = 60, MinLevel = 60, Requires = { "lb_gallery" },
	Name = "Eyes for the Fire",
	Giver = "Akakallis", TurnIn = "Akakallis",
	Summary = "The rite of the bull-fire needs a flame that cannot be looked at. Basilisk eyes, ground fine, burn that way. Fetch them from the Petrified Gallery.",
	Offer = {
		"The heart of the maze had four fires once, at the four turnings of the year. They are out. The rite to light them again needs a flame no beast can look at.",
		"A basilisk's eye, ground with salt, burns like that. Bring me some. Close your own eyes when you take them. I mean it.",
	},
	Progress = { "Basilisks, in the Petrified Gallery. Eyes closed. Mostly." },
	Complete = {
		"Four eyes. Still glaring. Good. Put them in the bowl. No, don't look into the bowl.",
	},
	Steps = {
		{
			Text = "Take basilisk eyes.",
			Objectives = {
				{ Type = "Collect", Item = "Basilisk Eye", Mob = "basilisk", Camp = "PetrifiedGallery", Chance = 0.45, Count = 4, Text = "Take basilisk eyes in the Petrified Gallery" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 640, GoldScale = true, Essence = 140 },
}

defs.lb_side_rites_2 = {
	Kind = "Side", Line = "The Horned Rites", Zone = "Labyrinth", Order = 2, Level = 62, MinLevel = 61, Requires = { "lb_side_rites_1", "lb_maze" },
	Name = "The Four Turnings",
	Giver = "Akakallis", TurnIn = "Deukalion",
	Summary = "Rekindle the four bull-fires at the Heart of the Maze, then tell Deukalion the rite is done: it is a king's rite, and he is the last of the kings.",
	Offer = {
		"Take the salt-fire to the heart and light the four braziers at the turnings: two at the east and west, two toward the north road.",
		"Then go to the prince. The rite ends when a son of Minos hears that the fires are lit. He doesn't know that. Don't let him make a speech.",
	},
	Progress = { "The Heart of the Maze. Four braziers. Then the prince." },
	Steps = {
		{
			Text = "Rekindle the bull-fires.",
			Objectives = {
				{
					Type = "Interact", Object = "Brazier", Prompt = "Rekindle", Name = "Bull-Fire",
					Positions = { v(96, 6), v(-96, 6), v(48, -84), v(-48, -84) },
					Text = "Rekindle the bull-fires at the Heart of the Maze",
				},
			},
		},
		{
			Text = "Tell Deukalion.",
			Objectives = {
				{
					Type = "Talk", Npc = "Deukalion", Text = "Tell Deukalion the fires are lit",
					Choice = "The bull-fires burn at the heart again.",
					Lines = {
						"The bull-fires? At the heart? Nobody has lit those since my great-grandfather...",
						"I can feel it. Here, behind my ribs, like a hoof on a drum. So that is what being a king feels like. It's very loud.",
						"Thank the priestess for me. And thank yourself, Godforged. Crete is not finished. Not while its fires burn.",
					},
					Replies = {
						{ Text = "She said not to let you make a speech.", Lines = { "She knows me too well. Fine. Short speech: thank you. There. Kingly." } },
					},
				},
			},
		},
	},
	Complete = {
		"The rite is finished. The maze is a little less hungry tonight, and so am I.",
	},
	Rewards = { XpPct = 0.34, Gold = 750, GoldScale = true, Essence = 160, Item = { MinRarity = "Epic", Slot = "Helm" } },
}

-- Bounties: the Tide-Stele in Amnisos
bounty("b_lb_leeches", {
	Board = "LabyrinthBoard", Zone = "Labyrinth", Name = "Bounty: Bloodsuckers", Level = 55, MinLevel = 55, MaxLevel = 70,
	Summary = "The Lernaean leeches are crawling over the canal wall at night. Pull them off.",
	Complete = LABYRINTH_PAID,
	Steps = { { Text = "Clear the leeches.", Objectives = { { Type = "Kill", Mob = "lernaean_leech", Camp = "ReedMarsh", Count = 12, Text = "Slay Lernaean leeches in the Reed Marsh" } } } },
	Rewards = { XpPct = 0.22, Gold = 450, GoldScale = true, Essence = 90 },
})
bounty("b_lb_empusa", {
	Board = "LabyrinthBoard", Zone = "Labyrinth", Name = "Bounty: Bronze-Legged Things", Level = 57, MinLevel = 57, MaxLevel = 70,
	Summary = "Empusae have been seen on the Serpent Stair and in the maze, on one bronze leg and one donkey's. Put them down.",
	Complete = LABYRINTH_PAID,
	Steps = { { Text = "Hunt the empusae.", Objectives = { { Type = "Kill", Mob = "empusa", Count = 6, Text = "Slay empusae" } } } },
	Rewards = { XpPct = 0.24, Gold = 480, GoldScale = true, Essence = 100 },
})
bounty("b_lb_gorgons", {
	Board = "LabyrinthBoard", Zone = "Labyrinth", Name = "Bounty: Snake-Hair Trophies", Level = 60, MinLevel = 59, MaxLevel = 70,
	Summary = "The temple wants gorgon serpent-locks for its rites. Use a mirror. Use a bag. Don't look.",
	Complete = LABYRINTH_PAID,
	Steps = { { Text = "Take the locks.", Objectives = { { Type = "Collect", Item = "Gorgon Serpent-Lock", Mob = "gorgon", Camp = "PetrifiedGallery", Chance = 0.5, Count = 5, Text = "Take gorgon serpent-locks in the Petrified Gallery" } } } },
	Rewards = { XpPct = 0.26, Gold = 520, GoldScale = true, Essence = 100 },
})
bounty("b_lb_elite", {
	Board = "LabyrinthBoard", Zone = "Labyrinth", Name = "Bounty: Names on the Tablet", Level = 61, MinLevel = 60, MaxLevel = 70,
	Summary = "The prince has pressed the names of the maze's worst monsters into clay. Break three tablets.",
	Complete = LABYRINTH_PAID,
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters in the Sunken Labyrinth" } } } },
	Rewards = { XpPct = 0.3, Gold = 580, GoldScale = true, Essence = 120, Item = { MinRarity = "Magic" } },
})
bounty("b_lb_zodd", {
	Board = "LabyrinthBoard", Zone = "Labyrinth", Name = "Bounty: Prove Him a Liar", Level = 65, MinLevel = 64, MaxLevel = 70,
	Summary = "Zodd calls himself immortal again. The harbour has a wager running. Win it.",
	Complete = LABYRINTH_PAID,
	Steps = { { Text = "Defeat Zodd.", Objectives = { { Type = "KillBoss", Boss = "Zodd", Text = "Defeat Zodd the Immortal in the Court of Horns" } } } },
	Rewards = { XpPct = 0.35, Gold = 680, GoldScale = true, Essence = 150, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- The Waygate worlds (wave 5, zones builder): Chapter VII, Gehenna, the Burning Marches (65-75).
-- Through the Labyrinth's heart-door into Hell: Moloch the Furnace burns the stolen dawns in his belly to forge one
-- Morning Crown for Lucifer, the Morning Star. Cinderwatch's exiles (Virgil, Abaddona, Gorrim) guide the champion.
----------------------------------------------------------------------------------------------------

local GEHENNA = "Chapter VII: The Burning Marches"

defs.gh_arrival = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 1, Level = 65, MinLevel = 65, Requires = { "lb_zodd" },
	Name = "Abandon All Hope",
	Giver = "Deukalion", TurnIn = "Virgil",
	Summary = "Zodd is dead and the door at the heart of the Labyrinth stands open. She Who Rises carried the dawns through it, into Hell. Take the Waygate to Gehenna and find the exiles' fort of Cinderwatch.",
	Offer = {
		"The door at the heart of the maze. I have read about it all my life, and I never believed it went anywhere. It goes down, Godforged. All the way down.",
		"The Waygate hums with the same heat now. There is a fort on the other side, the old tablets say: brass walls, and a poet who keeps the gate. Go, and do not read the words over the door.",
	},
	Progress = { "Through the Waygate to Gehenna. Cinderwatch stands behind brass walls by the Waygate." },
	Complete = {
		"You read the words over the door, didn't you? Everyone does. Abandon all hope, ye who enter. I wrote that, I am sorry to say. It was meant as a warning, not a welcome mat.",
		"Still, you are here, with daylight on your boots. Hope is a thing one carries in, not a thing one finds. Welcome to Cinderwatch. I am Virgil.",
	},
	Steps = {
		{
			Text = "Find Cinderwatch in Gehenna.",
			Objectives = {
				{ Type = "Explore", Position = v(-330, 250), Radius = 40, Text = "Enter the brass walls of Cinderwatch" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 900, GoldScale = true, Essence = 180 },
}

defs.gh_imps = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 2, Level = 66, MinLevel = 65, Requires = { "gh_arrival" },
	Name = "Cinders at the Gate",
	Giver = "Virgil", TurnIn = "Virgil",
	Summary = "Imps and hellspawn swarm the Cinder Flats east of Cinderwatch and harry every soul on the road. Clear them so the exiles can breathe.",
	Offer = {
		"The Cinder Flats are the first thing every lost soul crosses. The imps wait there like gulls at a harbour, and the hellspawn come behind them for whatever the imps leave.",
		"Thin them out. Our people need the road, and I would like you to learn how things fight down here before you meet anything that matters.",
	},
	Progress = { "The Cinder Flats lie just east of Cinderwatch's gate." },
	Complete = {
		"The road is quiet. I can hear the lava again, which is a strange thing to be grateful for.",
		"Go and see Abaddona. She has been watching the northern sky for days, and she has the face of someone who knows what she is watching.",
	},
	Steps = {
		{
			Text = "Clear the Cinder Flats.",
			Objectives = {
				{ Type = "Kill", Mob = "imp", Camp = "CinderFlats", Count = 10, Text = "Slay imps on the Cinder Flats" },
				{ Type = "Kill", Mob = "hellspawn", Camp = "CinderFlats", Count = 4, Text = "Slay hellspawn on the Cinder Flats" },
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 940, GoldScale = true, Essence = 190, Item = { Rarity = "Rare", Slot = "Chest" } },
}

defs.gh_roost = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 3, Level = 67, MinLevel = 66, Requires = { "gh_imps" },
	Name = "My Brothers' Wings",
	Giver = "Abaddona", TurnIn = "Abaddona",
	Summary = "The abishai, fallen angels turned dragon-winged devils, roost in the west and dive on Cinderwatch's caravans. Abaddona once flew with them.",
	Offer = {
		"The abishai roost on the crags to the north. They were angels once, like me. They kept falling after they hit the ground.",
		"They are carrying something for the Morning Star: I have seen light in their claws. Break the roost, and bring me their scales. I want to see what they have been touching.",
	},
	Ask = {
		{ Text = "Are you sure you want me to kill them?", Lines = { "No. But I am sure of what they will do if you don't. Being sorry has taught me that much." } },
	},
	Progress = { "The Abishai Roost lies north of Cinderwatch, across the lava river." },
	Complete = {
		"Look at these scales. Gilded on the underside, as if they had been dipped in sunrise. They have been carrying the dawns to the furnace.",
		"So it is Moloch who has them. Virgil feared as much. Go to him. He will know what Moloch is making.",
	},
	Steps = {
		{
			Text = "Break the Abishai Roost.",
			Objectives = {
				{ Type = "Kill", Mob = "abishai", Camp = "AbishaiRoost", Count = 8, Text = "Slay abishai at the Abishai Roost" },
				{ Type = "Kill", Mob = "abishai_black", Camp = "AbishaiRoost", Count = 3, Text = "Slay black abishai at the roost" },
				{ Type = "Kill", Mob = "abishai_green", Camp = "AbishaiRoost", Count = 3, Text = "Slay green abishai at the roost" },
				{ Type = "Collect", Item = "Abishai Wing-Scale", Mob = "abishai", Chance = 0.5, Count = 5, Text = "Collect abishai wing-scales" },
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 990, GoldScale = true, Essence = 190, Item = { MinRarity = "Rare" } },
}

defs.gh_titans = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 4, Level = 68, MinLevel = 67, Requires = { "gh_roost" },
	Name = "The Chained Titans",
	Giver = "Virgil", TurnIn = "Virgil",
	Summary = "East of Cinderwatch, a titan lies chained in the ash and works Moloch's bellows. Drive off the gallu who guard him and break the chains.",
	Offer = {
		"Moloch's furnace must be fed air as well as dawns. For that he keeps a titan in chains in the east, and the gallu whip him to the bellows.",
		"The gallu are demons of the old Mesopotamian underworld: bailiffs, bounty-takers. They do not tire and they do not bargain. Drive them off, and break the titan's chains. Let the furnace gasp.",
	},
	Progress = { "The Chained Titans lie east of Cinderwatch, along the south road." },
	Complete = {
		"I heard it from here: a long breath, and then the bellows stopped. The furnace will burn colder for a while.",
		"The titan said something, didn't he? They always do, when the chains come off. I wrote down a thing or two in my time. Tell me later. First, the locusts.",
	},
	Steps = {
		{
			Text = "Drive off the titans' gaolers.",
			Objectives = {
				{ Type = "Kill", Mob = "gallu", Camp = "ChainedTitans", Count = 8, Text = "Slay gallu at the Chained Titans" },
			},
		},
		{
			Text = "Break the titan's chains.",
			Objectives = {
				{
					Type = "Interact", Object = "Seal", Prompt = "Break the chain", Name = "Titan's Chain",
					Positions = { v(134, 300), v(88, 300), v(110, 346) },
					Text = "Break the chains that bind the titan",
				},
			},
		},
	},
	Rewards = { XpPct = 0.48, Gold = 1050, GoldScale = true, Essence = 200, Item = { Rarity = "Rare", Slot = "Helm" } },
}

defs.gh_locusts = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 5, Level = 69, MinLevel = 68, Requires = { "gh_titans" },
	Name = "The Locust Wind",
	Giver = "Abaddona", TurnIn = "Abaddona",
	Summary = "Pazuzu's locusts swarm out of the eastern dunes and strip the Marches bare. Burn their hives before the swarm reaches Cinderwatch.",
	Offer = {
		"Pazuzu was a demon of the hot wind, and of locusts. He is gone, but his swarm still breeds in the eastern dunes.",
		"With the furnace starving, the swarm grows restless. If it comes west, Cinderwatch will be eaten to the brass. Burn the hives. I will pray it is enough.",
	},
	Progress = { "The Locust Dunes lie far to the east, beyond the eastern lava crossing." },
	Complete = {
		"The wind has changed. It smells of burning bugs and nothing else. That is, by the standards of this place, a lovely evening.",
		"I owe you a debt I cannot pay, Godforged. Down here, that is the only honest kind.",
	},
	Steps = {
		{
			Text = "Burn the Locust Dunes.",
			Objectives = {
				{ Type = "Kill", Mob = "pazuzu_locust", Camp = "LocustDunes", Count = 10, Text = "Slay pazuzu locusts in the Locust Dunes" },
				{
					Type = "Interact", Object = "Brazier", Prompt = "Burn the hive", Name = "Locust Hive",
					Positions = { v(380, 262), v(418, 240), v(404, 286) },
					Text = "Burn the locust hives",
				},
			},
		},
	},
	Rewards = { XpPct = 0.5, Gold = 1110, GoldScale = true, Essence = 210, Item = { MinRarity = "Rare" } },
}

defs.gh_citadel = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 6, Level = 72, MinLevel = 70, Requires = { "gh_locusts" },
	Name = "The Brass Citadel",
	Giver = "Abaddona", TurnIn = "Abaddona",
	Summary = "The Brass Citadel holds the road to Moloch's furnace. The highest of the abishai hold it. Storm it.",
	Offer = {
		"The Brass Citadel stands across the road to the furnace. Its garrison are the eldest of my fallen brothers: the white and the blue, who were seraphs once.",
		"I will not ask you to spare them. I will only ask you to tell me, afterward, if any of them looked back.",
	},
	Ask = {
		{ Text = "Will you come with me?", Lines = { "I tried, once. I got as far as the gate and they sang the old songs at me. I could not lift my hand. That is why I am asking you." } },
	},
	Progress = { "The Brass Citadel stands in the north-east, on the Citadel Road." },
	Complete = {
		"One of them looked back? ...Thank you for telling me. That is all I needed. That is more than I deserved.",
		"The road to the furnace is open. Virgil will know the way through the forge. He always knows the way in.",
	},
	Steps = {
		{
			Text = "Reach the Brass Citadel.",
			Objectives = {
				{ Type = "Explore", Position = v(338, -186), Radius = 30, Text = "Reach the gates of the Brass Citadel" },
			},
		},
		{
			Text = "Break the garrison.",
			Objectives = {
				{ Type = "Kill", Mob = "abishai_white", Camp = "BrassCitadel", Count = 4, Text = "Slay white abishai in the Brass Citadel" },
				{ Type = "Kill", Mob = "abishai_blue", Camp = "BrassCitadel", Count = 4, Text = "Slay blue abishai in the Brass Citadel" },
				{ Type = "KillElite", Camp = "BrassCitadel", Count = 1, Text = "Defeat the Citadel's elite captain" },
			},
		},
	},
	Rewards = { XpPct = 0.55, Gold = 1200, GoldScale = true, Essence = 220, Item = { Rarity = "Epic", Slot = "Boots" } },
}

defs.gh_forge = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 7, Level = 74, MinLevel = 72, Requires = { "gh_citadel" },
	Name = "The Hell-Forge",
	Giver = "Virgil", TurnIn = "Virgil",
	Summary = "The ifrits of the Hell-Forge carry the furnace's brands. Take one, and Moloch's door will open for you.",
	Offer = {
		"Moloch's furnace is sealed from within. Only the brands of the Hell-Forge, carried by the ifrits who stoke it, can open its door.",
		"The forge is in the far north-west, beyond the Forge Gate. Take a brand from an ifrit. They will not give it willingly. Ifrits give nothing willingly, not even their names.",
	},
	Progress = { "The Hell-Forge lies in the far north-west, past the Forge Gate." },
	Complete = {
		"A forge-brand. Still hot, after all that. It will be hot until the day Moloch dies.",
		"Then there is only the furnace left. I have walked a great many souls to a great many doors, Godforged. I have never been gladder to walk someone to this one.",
	},
	Steps = {
		{
			Text = "Storm the Hell-Forge.",
			Objectives = {
				{ Type = "Kill", Mob = "ifrit", Camp = "HellForge", Count = 8, Text = "Slay ifrits at the Hell-Forge" },
				{ Type = "Collect", Item = "Forge-Brand", Mob = "ifrit", Camp = "HellForge", Chance = 0.35, Count = 1, Text = "Take a forge-brand from an ifrit" },
			},
		},
	},
	Rewards = { XpPct = 0.58, Gold = 1290, GoldScale = true, Essence = 230, Item = { MinRarity = "Epic" } },
}

defs.gh_moloch = {
	Kind = "Story", Zone = "Gehenna", Chapter = GEHENNA, Order = 8, Level = 75, MinLevel = 73, Requires = { "gh_forge" },
	Name = "Quench Moloch's Furnace",
	Giver = "Virgil", TurnIn = "Virgil",
	Summary = "Open the furnace with the forge-brand and break Moloch before the Morning Crown is finished.",
	Offer = {
		"Moloch's idol sits at the head of the furnace road, north of the Field of Thrones. Inside it, the stolen dawns are being hammered into a single crown.",
		"Break him, Godforged. Whatever is left in the furnace when he falls, bring it back to the light. Or at least, out of the fire.",
	},
	Ask = {
		{ Text = "What happens to the crown?", Lines = { "If it is finished, She Who Rises carries it down to Pandemonium and sets it on the Morning Star's head. Then every dawn there is becomes his. Let us not find out." } },
	},
	Progress = { "Moloch's furnace stands north of the Field of Thrones, at the head of the burning road." },
	Complete = {
		"The furnace is cold. The whole Marches heard it go out: a sound like a great door closing.",
		"But the crown was not in it. Only the mould, still warm, and a trail of light going down, toward Pandemonium. She Who Rises carried it on, unfinished, to her master's throne.",
		"Rest, Godforged. Then we go down to the city of the Throne of Sin. I know the way in. I always do.",
	},
	Steps = {
		{
			Text = "Defeat Moloch.",
			Objectives = {
				{ Type = "KillBoss", Boss = "Moloch", Text = "Quench Moloch's furnace" },
			},
		},
	},
	Rewards = { XpPct = 0.65, Gold = 1440, GoldScale = true, Essence = 250, Item = { MinRarity = "Legendary" } },
}

----------------------------------------------------------------------------------------------------
-- Side questlines: Gehenna (wave 5, zones builder)
----------------------------------------------------------------------------------------------------

-- "Gorrim's Bad Debts": the imp merchant's debtors are in the Charnel Pits, and he wants his coin back
defs.gh_side_debts_1 = {
	Kind = "Side", Line = "Gorrim's Bad Debts", Zone = "Gehenna", Order = 1, Level = 69, MinLevel = 68, Requires = { "gh_arrival" },
	Name = "Collecting on the Dead",
	Giver = "Gorrim", TurnIn = "Gorrim",
	Summary = "Gorrim lent soul-coins to the eurynomos of the Charnel Pits. They ate the collector. Go and get his coins back.",
	Offer = {
		"Friend! Partner! Business associate! I have a small problem. Small, and about eight feet tall, and covered in flies.",
		"The eurynomos of the Charnel Pits borrowed soul-coins from me. My collector went to ask for them. He did not come back. Partly he did, actually, in a sack. Get my coins.",
	},
	Ask = {
		{ Text = "What's a soul-coin?", Lines = { "Currency of the damned, friend! Each one's minted with a little bit of somebody. Don't look at me like that, I didn't mint them. I only lend them." } },
	},
	Progress = { "The Charnel Pits are north, beyond the lava river and east of the Abishai Roost. Bring coins. Many coins." },
	Complete = {
		"Ahh, they're all here. Well, most. Well, enough. They're a bit chewed, but a chewed coin spends just as well.",
		"...Hm. One of these has a name stamped on it that I recognise. That's awkward.",
	},
	Steps = {
		{
			Text = "Recover Gorrim's coins.",
			Objectives = {
				{ Type = "Collect", Item = "Soul-Coin", Mob = "eurynomos", Camp = "CharnelPits", Chance = 0.5, Count = 6, Text = "Recover soul-coins from the eurynomos" },
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 780, GoldScale = true, Essence = 160 },
}

defs.gh_side_debts_2 = {
	Kind = "Side", Line = "Gorrim's Bad Debts", Zone = "Gehenna", Order = 2, Level = 70, MinLevel = 69, Requires = { "gh_side_debts_1" },
	Name = "A Coin with a Name",
	Giver = "Gorrim", TurnIn = "Gorrim",
	Summary = "One of Gorrim's soul-coins carries the name of one of Abaddona's old choir. Gorrim, to his own horror, wants to give it back.",
	Offer = {
		"Look, I'm a businessman. A crooked one, sure. But this coin has the name of an angel on it. One of Abaddona's choir, from before.",
		"Take it to her. Don't tell her where you got it. Tell her where you got it. I don't know! I've never given anything away before. It feels terrible. Go, before I change my mind.",
	},
	Progress = { "Abaddona is in Cinderwatch, by the south wall. The coin is getting heavier, I swear." },
	Complete = {
		"She cried? Oh no. Good crying or bad crying? ...Both? That's the worst kind.",
		"Here. Take this. No, don't thank me, it's not a gift, it's... a business expense. For my reputation. Which is ruined now. Thanks a lot.",
	},
	Steps = {
		{
			Text = "Return the coin.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Abaddona", Item = "Named Soul-Coin", Text = "Deliver the named soul-coin to Abaddona",
					Choice = "Gorrim found this. It has a name on it.",
					Lines = {
						"Zophiel. She sang the third part in the morning hymn. She had the worst voice in Heaven and the loudest. I was so fond of her.",
						"She fell after me. I did not know she had been spent. I will keep her, and pray over her, and one day she will be ransomed. Tell Gorrim... no. I will tell him myself.",
					},
					Replies = {
						{ Text = "Gorrim wanted you to have it.", Lines = { "Gorrim. Of all the creatures in the Marches. Grace turns up in the strangest purses." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.36, Gold = 900, GoldScale = true, Essence = 170, Item = { Rarity = "Epic", Slot = "Ring" } },
}

-- "The Penitent's Prayer": Abaddona would give the Charnel Pits' dead some rest
defs.gh_side_prayer_1 = {
	Kind = "Side", Line = "The Penitent's Prayer", Zone = "Gehenna", Order = 1, Level = 70, MinLevel = 69, Requires = { "gh_roost" },
	Name = "Rest for the Eaten",
	Giver = "Abaddona", TurnIn = "Abaddona",
	Summary = "The cacodemons of the Charnel Pits feed on the dead who fall there. Abaddona asks you to drive them off and give the dead some rest.",
	Offer = {
		"In the Charnel Pits the dead are thrown down and eaten, and eaten again. The cacodemons keep them whole for it. Nothing should be eaten twice.",
		"Drive the cacodemons off. Then mark three graves with my censer's ash. It is not much. It is what a fallen angel can still give.",
	},
	Progress = { "The Charnel Pits lie north of Cinderwatch, across the lava river." },
	Complete = {
		"I felt them settle. Like birds coming down to roost at evening. I had forgotten that feeling.",
		"There is one more thing. Virgil should know. He walked many of those souls down the road himself.",
	},
	Steps = {
		{
			Text = "Clear the Charnel Pits.",
			Objectives = {
				{ Type = "Kill", Mob = "cacodemon", Camp = "CharnelPits", Count = 8, Text = "Drive off cacodemons in the Charnel Pits" },
				{
					Type = "Interact", Object = "Grave", Prompt = "Give rest", Name = "Charnel Grave",
					Positions = { v(-196, -150), v(-176, -186), v(-214, -176) },
					Text = "Give rest to the graves of the Charnel Pits",
				},
			},
		},
	},
	Rewards = { XpPct = 0.34, Gold = 840, GoldScale = true, Essence = 170 },
}

defs.gh_side_prayer_2 = {
	Kind = "Side", Line = "The Penitent's Prayer", Zone = "Gehenna", Order = 2, Level = 70, MinLevel = 69, Requires = { "gh_side_prayer_1" },
	Name = "The Guide's Burden",
	Giver = "Abaddona", TurnIn = "Abaddona",
	Summary = "Tell Virgil the dead of the Charnel Pits are resting.",
	Offer = {
		"Go to Virgil. Tell him the pits are quiet. He will pretend it does not matter to him. Watch his hands when he says so.",
	},
	Progress = { "Virgil is in Cinderwatch, by the north gate." },
	Complete = {
		"He thanked you? He never thanks anyone. He writes them a line, later, and leaves it where they will find it. Look in your pack in a day or two.",
	},
	Steps = {
		{
			Text = "Speak with Virgil.",
			Objectives = {
				{
					Type = "Talk", Npc = "Virgil", Text = "Tell Virgil the Charnel Pits are at rest",
					Choice = "Abaddona sent me. The dead in the pits are resting.",
					Lines = {
						"Resting. ...I walked some of them there myself, you know. I told them the road went somewhere better. It was the only lie I ever told as a guide.",
						"Thank you. And thank her. She will say she did nothing. She always does. She is wrong about that, as she is about so much of herself.",
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 780, GoldScale = true, Essence = 160, Item = { MinRarity = "Rare" } },
}

----------------------------------------------------------------------------------------------------
-- Daily bounties: the Writ-Chain of Cinderwatch (wave 5, zones builder)
----------------------------------------------------------------------------------------------------

local GEHENNA_PAID = { "Writ discharged. Paid in brass, which is the only thing down here that doesn't burn. -- Virgil, for the exiles" }

bounty("b_gh_imps", {
	Board = "GehennaBoard", Zone = "Gehenna", Name = "Bounty: Pest Control", Level = 65, MinLevel = 65, MaxLevel = 80,
	Summary = "WANTED: fewer imps on the Cinder Flats. They keep stealing the exiles' shoes. Nobody knows why.",
	Complete = GEHENNA_PAID,
	Steps = { { Text = "Cull the imps.", Objectives = { { Type = "Kill", Mob = "imp", Camp = "CinderFlats", Count = 12, Text = "Slay imps on the Cinder Flats" } } } },
	Rewards = { XpPct = 0.22, Gold = 540, GoldScale = true, Essence = 110 },
})
bounty("b_gh_locusts", {
	Board = "GehennaBoard", Zone = "Gehenna", Name = "Bounty: Swarm Season", Level = 68, MinLevel = 68, MaxLevel = 80,
	Summary = "The swarm in the Locust Dunes is breeding again. Gorrim pays extra for the wings. Do not ask him what for.",
	Complete = GEHENNA_PAID,
	Steps = { { Text = "Thin the swarm.", Objectives = { { Type = "Collect", Item = "Locust Wing", Mob = "pazuzu_locust", Camp = "LocustDunes", Chance = 0.55, Count = 8, Text = "Collect locust wings in the Locust Dunes" } } } },
	Rewards = { XpPct = 0.24, Gold = 580, GoldScale = true, Essence = 110 },
})
bounty("b_gh_charnel", {
	Board = "GehennaBoard", Zone = "Gehenna", Name = "Bounty: The Hungry Pits", Level = 70, MinLevel = 69, MaxLevel = 80,
	Summary = "The eurynomos of the Charnel Pits have started climbing out to feed. Push them back in.",
	Complete = GEHENNA_PAID,
	Steps = { { Text = "Clear the Charnel Pits.", Objectives = { { Type = "Kill", Mob = "eurynomos", Camp = "CharnelPits", Count = 10, Text = "Slay eurynomos in the Charnel Pits" } } } },
	Rewards = { XpPct = 0.26, Gold = 610, GoldScale = true, Essence = 120 },
})
bounty("b_gh_elite", {
	Board = "GehennaBoard", Zone = "Gehenna", Name = "Bounty: Marked in Brass", Level = 71, MinLevel = 70, MaxLevel = 80,
	Summary = "The exiles have struck brass writs against the Marches' worst devils. Bring three of them down.",
	Complete = GEHENNA_PAID,
	Steps = { { Text = "Hunt elites.", Objectives = { { Type = "KillElite", Count = 3, Text = "Slay elite monsters in the Burning Marches" } } } },
	Rewards = { XpPct = 0.3, Gold = 720, GoldScale = true, Essence = 140, Item = { MinRarity = "Magic" } },
})
bounty("b_gh_moloch", {
	Board = "GehennaBoard", Zone = "Gehenna", Name = "Bounty: Bank the Fires", Level = 75, MinLevel = 74, MaxLevel = 80,
	Summary = "Moloch has relit his furnace. He always does. Put it out again.",
	Complete = GEHENNA_PAID,
	Steps = { { Text = "Defeat Moloch.", Objectives = { { Type = "KillBoss", Boss = "Moloch", Text = "Defeat Moloch at his furnace" } } } },
	Rewards = { XpPct = 0.35, Gold = 900, GoldScale = true, Essence = 180, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- The Waygate worlds (wave 5, zones builder): Chapter VIII, Pandemonium (75-80), the endgame hub.
-- The Morning Crown went up the stair before Moloch's Furnace was quenched; Lucifer waits on the Throne of Sin to
-- wear it. Break the seven sin-sigils of the plazas, climb the stair and set the dawns free.
----------------------------------------------------------------------------------------------------

local PANDEMONIUM = "Chapter VIII: The Throne of Sin"

defs.pd_arrival = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 1, Level = 75, MinLevel = 75, Requires = { "gh_moloch" },
	Name = "The City of Every Fall",
	Giver = "Virgil", TurnIn = "Beatrice",
	Summary = "The Morning Crown was carried up to Pandemonium before the Furnace went cold. Take the Waygate to Hell's capital and find Beatrice in Penitent's Haven.",
	Offer = {
		"The Furnace is quenched, but look at the ash: no Crown. It was finished before you came, and carried up the long road to the capital.",
		"Pandemonium. The city of every fall. I cannot walk there, I am only a poet and a shade. But someone waits for you who can light the way.",
		"Her name is Beatrice. She guided me once, out of a darker wood than this. Go through the Waygate, and give her my love.",
	},
	Ask = {
		{ Text = "Who is Beatrice to you?", Lines = { "The reason I wrote anything at all. The reason I climbed out. Do not tell her I said so; she already knows." } },
	},
	Progress = { "Penitent's Haven lies inside the city's western wall, beside the Waygate." },
	Complete = {
		"Virgil sent you. Of course he did. He always sends me the brave ones, and he always sends his love. Thank him for both when you see him.",
		"Breathe, Godforged. This street is the only place in Pandemonium where breathing is free. Then we will talk about the Throne.",
	},
	Steps = {
		{
			Text = "Find Penitent's Haven in Pandemonium.",
			Objectives = {
				{ Type = "Explore", Position = v(-330, 250), Radius = 40, Text = "Reach Penitent's Haven" },
			},
		},
	},
	Rewards = { XpPct = 0.35, Gold = 640, GoldScale = true, Essence = 120 },
}

defs.pd_sloth = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 2, Level = 75, MinLevel = 75, Requires = { "pd_arrival" },
	Name = "The Sigil of Sloth",
	Giver = "Beatrice", TurnIn = "Beatrice",
	Summary = "Seven sin-sigils pour the city's power up the stair into the Throne. Begin with Sloth: silence its banshees and break the sigil.",
	Offer = {
		"Lucifer cannot rise on the Crown alone. The whole city lifts him: seven plazas, seven sins, seven sigils feeding the Throne.",
		"Begin with Sloth, the nearest, just across the Haven wall. Its banshees wail the souls there to sleep. Quiet them, and break the sigil while it slumbers.",
	},
	Progress = { "The Plaza of Sloth lies east of the Haven, north of the river." },
	Complete = {
		"Did you feel it? The whole city flinched. Somewhere up the stair, the Throne just lost a little of its warmth.",
		"One sigil. Six more. And the souls on that plaza are waking, slowly, and wondering how long they slept.",
	},
	Steps = {
		{
			Text = "Silence the Plaza of Sloth.",
			Objectives = {
				{ Type = "Kill", Mob = "banshee", Camp = "PlazaSloth", Count = 10, Text = "Silence banshees on the Plaza of Sloth" },
			},
		},
		{
			Text = "Break the Sigil of Sloth.",
			Objectives = {
				{ Type = "Interact", Object = "Seal", Prompt = "Break the sigil", Name = "Sigil of Sloth", Position = v(-110, 292), Text = "Break the Sigil of Sloth" },
			},
		},
	},
	Rewards = { XpPct = 0.38, Gold = 680, GoldScale = true, Essence = 125 },
}

defs.pd_greed = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 3, Level = 76, MinLevel = 75, Requires = { "pd_sloth" },
	Name = "The Tithe of Greed",
	Giver = "Cassiel", TurnIn = "Cassiel",
	Summary = "The rakshasa of the Plaza of Greed collect a tithe of stolen gold for the Throne. Take it back and break the Sigil of Greed.",
	Offer = {
		"The rakshasa on the Plaza of Greed are tax-collectors. They take a coin from every soul, every hour, and melt it into the sigil.",
		"Take their tithe-gold. Not for yourself. I want to give it back to the souls it was taken from. Then break the sigil, and they will stop needing to pay.",
	},
	Ask = {
		{ Text = "What does a soul do with gold?", Lines = { "Nothing at all. That is the joke Greed tells, over and over, and nobody in this city has ever laughed." } },
	},
	Progress = { "The Plaza of Greed is far to the east, past the Bridge of Sighs." },
	Complete = {
		"So much of it. It is so heavy, and it was always so useless. I will see it returned, coin by coin.",
		"Two sigils broken. The stair is darker tonight. I can see it from here.",
	},
	Steps = {
		{
			Text = "Take back the tithe on the Plaza of Greed.",
			Objectives = {
				{ Type = "Kill", Mob = "rakshasa", Camp = "PlazaGreed", Count = 10, Text = "Slay rakshasa on the Plaza of Greed" },
				{ Type = "Collect", Item = "Tithe-Gold", Mob = "rakshasa", Camp = "PlazaGreed", Chance = 0.5, Count = 6, Text = "Take back the tithe-gold" },
			},
		},
		{
			Text = "Break the Sigil of Greed.",
			Objectives = {
				{ Type = "Interact", Object = "Seal", Prompt = "Break the sigil", Name = "Sigil of Greed", Position = v(400, 254), Text = "Break the Sigil of Greed" },
			},
		},
	},
	Rewards = { XpPct = 0.4, Gold = 720, GoldScale = true, Essence = 130, Item = { MinRarity = "Rare" } },
}

defs.pd_envy = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 4, Level = 77, MinLevel = 76, Requires = { "pd_greed" },
	Name = "The Sigil of Envy",
	Giver = "Beatrice", TurnIn = "Beatrice",
	Summary = "On the Plaza of Envy the mara and tzitzimime feed on every soul's longing for what another has. Drive them off and break the Sigil of Envy.",
	Offer = {
		"Envy is the sin that made him. He looked at the sun and wanted to be it. Its sigil is the oldest in the city.",
		"Mara sit on its plaza whispering to the souls, and the star-demons of the Mexica wheel overhead. Clear them, and break the sigil across the river to the south-west.",
	},
	Progress = { "The Plaza of Envy lies south of the Haven, across the Acheron." },
	Complete = {
		"Three. The souls of Envy stopped looking at each other's hands. Some of them are looking at their own for the first time.",
		"Lucifer will notice now. Expect him to send something worse than banshees.",
	},
	Steps = {
		{
			Text = "Clear the Plaza of Envy.",
			Objectives = {
				{ Type = "Kill", Mob = "mara", Camp = "PlazaEnvy", Count = 6, Text = "Slay mara on the Plaza of Envy" },
				{ Type = "Kill", Mob = "tzitzimitl", Camp = "PlazaEnvy", Count = 6, Text = "Bring down tzitzimime on the Plaza of Envy" },
			},
		},
		{
			Text = "Break the Sigil of Envy.",
			Objectives = {
				{ Type = "Interact", Object = "Seal", Prompt = "Break the sigil", Name = "Sigil of Envy", Position = v(-380, -60), Text = "Break the Sigil of Envy" },
			},
		},
	},
	Rewards = { XpPct = 0.42, Gold = 760, GoldScale = true, Essence = 140, Item = { Rarity = "Rare", Slot = "Gloves" } },
}

defs.pd_lust = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 5, Level = 78, MinLevel = 77, Requires = { "pd_envy" },
	Name = "The Sigil of Lust",
	Giver = "Cassiel", TurnIn = "Cassiel",
	Summary = "Tzitzimime circle the Plaza of Lust in a wind that never stops. Break their dance and the Sigil of Lust beneath it.",
	Offer = {
		"On the Plaza of Lust the souls are blown about by a wind they cannot stop wanting. The tzitzimime ride it, star-demons hungry for the sun.",
		"They want the Crown nearly as much as he does. Cut them out of the wind, and break the sigil at the plaza's heart.",
	},
	Progress = { "The Plaza of Lust is east, in the Spire Quarter." },
	Complete = {
		"The wind dropped. Just for a breath. The souls fell to their knees and stayed there, and one of them asked my name.",
		"Four sigils. The Throne is cooling. I can feel it in my wings.",
	},
	Steps = {
		{
			Text = "Break the dance on the Plaza of Lust.",
			Objectives = {
				{ Type = "Kill", Mob = "tzitzimitl", Camp = "PlazaLust", Count = 10, Text = "Bring down tzitzimime on the Plaza of Lust" },
			},
		},
		{
			Text = "Break the Sigil of Lust.",
			Objectives = {
				{ Type = "Interact", Object = "Seal", Prompt = "Break the sigil", Name = "Sigil of Lust", Position = v(360, -150), Text = "Break the Sigil of Lust" },
			},
		},
	},
	Rewards = { XpPct = 0.45, Gold = 800, GoldScale = true, Essence = 150, Item = { MinRarity = "Rare" } },
}

defs.pd_wrath = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 6, Level = 79, MinLevel = 78, Requires = { "pd_lust" },
	Name = "The Sigil of Wrath",
	Giver = "Beatrice", TurnIn = "Beatrice",
	Summary = "Manticores and hellspawn hold the Plaza of Wrath, the city's war-yard. Break them, and the Sigil of Wrath.",
	Offer = {
		"Wrath is his army. The manticores and the hellspawn of the war-yard will march up the stair behind him the moment he wears the Crown.",
		"Break them before they march. Then break their sigil. Be careful, Godforged; Wrath fights back.",
	},
	Progress = { "The Plaza of Wrath stands in the far south-west, near the Foot of the Stair." },
	Complete = {
		"Five sigils broken, and the war-yard is silent. I could hear it from the Haven, a drum that has been beating since the Fall. It stopped.",
		"Only Pride is left below the Throne. It is the strongest of them all, and it knows your name now.",
	},
	Steps = {
		{
			Text = "Break the war-yard on the Plaza of Wrath.",
			Objectives = {
				{ Type = "Kill", Mob = "manticore", Camp = "PlazaWrath", Count = 6, Text = "Slay manticores on the Plaza of Wrath" },
				{ Type = "Kill", Mob = "hellspawn_v2", Camp = "PlazaWrath", Count = 6, Text = "Slay hellspawn on the Plaza of Wrath" },
			},
		},
		{
			Text = "Break the Sigil of Wrath.",
			Objectives = {
				{ Type = "Interact", Object = "Seal", Prompt = "Break the sigil", Name = "Sigil of Wrath", Position = v(-310, -300), Text = "Break the Sigil of Wrath" },
			},
		},
	},
	Rewards = { XpPct = 0.48, Gold = 860, GoldScale = true, Essence = 160, Item = { Rarity = "Rare", Slot = "Weapon" } },
}

defs.pd_pride = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 7, Level = 80, MinLevel = 79, Requires = { "pd_wrath" },
	Name = "The Sigil of Pride",
	Giver = "Cassiel", TurnIn = "Cassiel",
	Summary = "Pride's champions stand at the top of the city beside the Throne's own stair. Humble three of them and break the last sigil.",
	Offer = {
		"Pride was the first sin and it will be the last to break. Its plaza stands right beside the Throne of Sin, and its champions are his chosen.",
		"Do not fight the many there. Fight the proud: the ones who stand tallest, the ones who will not kneel. Humble three of them, and the sigil will crack under its own weight.",
	},
	Ask = {
		{ Text = "And Gluttony?", Lines = { "Gluttony's sigil is already starving. Mephisto saw to that, for reasons of his own. Ask him, if you want to be charged for the answer." } },
	},
	Progress = { "The Plaza of Pride stands in the south-east, below the Throne of Sin." },
	Complete = {
		"It's done. Every sigil is broken. Listen: the whole city is quiet. Nothing is singing to the Throne now.",
		"He is alone up there with the Crown and the stolen dawns, and he has nothing to lift him but himself. Go to Beatrice. It is time.",
	},
	Steps = {
		{
			Text = "Humble the champions of Pride.",
			Objectives = {
				{ Type = "KillElite", Camp = "PlazaPride", Count = 3, Text = "Defeat the proud (elites on the Plaza of Pride)" },
			},
		},
		{
			Text = "Break the Sigil of Pride.",
			Objectives = {
				{ Type = "Interact", Object = "Seal", Prompt = "Break the sigil", Name = "Sigil of Pride", Position = v(232, -318), Text = "Break the Sigil of Pride" },
			},
		},
	},
	Rewards = { XpPct = 0.52, Gold = 920, GoldScale = true, Essence = 180, Item = { MinRarity = "Rare", Slot = "Helm" } },
}

defs.pd_lucifer = {
	Kind = "Story", Zone = "Pandemonium", Chapter = PANDEMONIUM, Order = 8, Level = 80, MinLevel = 80, Requires = { "pd_pride" },
	Name = "The Morning Star",
	Giver = "Beatrice", TurnIn = "Beatrice",
	Summary = "Climb the stair to the Throne of Sin, cast down Lucifer before he wears the Morning Crown, and set the stolen dawns free.",
	Offer = {
		"Every sigil is broken. The Throne is cold. All he has left is the Crown, every dawn the world has lost, forged into one.",
		"If he puts it on, he rises, and there is one morning, forever, with him at the top of it. No dusk. No sleep. No turning around.",
		"Climb the stair, Godforged. Take the Crown from him. And when it breaks, do not look away. You will want to remember what all those sunrises look like at once.",
	},
	Ask = {
		{ Text = "What became of She Who Rises?", Lines = { "She was his light, broken off and sent up into the world. When he falls, I think she will finally be allowed to set. I hope she is glad." } },
		{ Text = "Will you come with me?", Lines = { "I will be the light at your back. I always have been, for anyone who climbs. Go." } },
	},
	Progress = { "The great stair begins in the south of the city; the Throne of Sin waits at its top." },
	Complete = {
		"Look up. Look up! The Crown is broken and the dawns are going home, every one of them, all over the world at once.",
		"In the Haven, in the fjord, on the Heights, in the Pale Fields and in Helios' Rest, the sun is rising, and it is going to set again tonight, the way it should.",
		"You cast down the Morning Star, Godforged. Even Hell is quiet, and some of its souls are turning around. Rest. You have earned the first night in a long time.",
		"And when you wake, Pandemonium will still be here, and so will its princes. The Ledger will always have work for you. So will I.",
	},
	Steps = {
		{
			Text = "Reach the foot of the great stair.",
			Objectives = {
				{ Type = "Explore", Position = v(-140, -296), Radius = 26, Text = "Reach the Foot of the Stair" },
			},
		},
		{
			Text = "Cast down the Morning Star.",
			Objectives = {
				{ Type = "KillBoss", Boss = "Lucifer", Text = "Cast down Lucifer on the Throne of Sin" },
			},
		},
	},
	Rewards = { XpPct = 0.7, Gold = 1400, GoldScale = true, Essence = 260, Item = { MinRarity = "Legendary" } },
}

-- "Mephisto's Bargains": the broker starves the Sigil of Gluttony, for a fee
defs.pd_side_mephisto_1 = {
	Kind = "Side", Line = "Mephisto's Bargains", Zone = "Pandemonium", Order = 1, Level = 76, MinLevel = 75, Requires = { "pd_arrival" },
	Name = "A Simple Arrangement",
	Giver = "Mephisto", TurnIn = "Mephisto",
	Summary = "Mephisto wants the Plaza of Gluttony's feast spoiled. Thin out its nuckelavee and chimera, and bring him their feast-teeth.",
	Offer = {
		"A simple arrangement, nothing in blood, I promise. The Plaza of Gluttony feeds the Throne by feasting. Endlessly. Disgustingly.",
		"Spoil the feast. Thin out the nuckelavee and the chimera cubs, and bring me their teeth. I know a buyer. I always know a buyer.",
	},
	Ask = {
		{ Text = "What's in it for you?", Lines = { "Commission. And the warm feeling of being, technically, on the side of good. It itches, but I'm told you get used to it." } },
	},
	Progress = { "The Plaza of Gluttony lies north-east, across the Bridge of Sighs." },
	Complete = {
		"Teeth! Wonderful teeth. Do you know, I have a client in the Brass Citadel who collects these? Grinding stones. Don't ask.",
		"As agreed, your fee. I always pay. It's the first rule of a good bargain, and the only one I keep for free.",
	},
	Steps = {
		{
			Text = "Spoil the feast on the Plaza of Gluttony.",
			Objectives = {
				{ Type = "Kill", Mob = "nuckelavee", Camp = "PlazaGluttony", Count = 6, Text = "Slay nuckelavee on the Plaza of Gluttony" },
				{ Type = "Kill", Mob = "chimera_cub", Camp = "PlazaGluttony", Count = 6, Text = "Slay chimera cubs on the Plaza of Gluttony" },
				{ Type = "Collect", Item = "Feast-Tooth", Camp = "PlazaGluttony", Chance = 0.45, Count = 6, Text = "Take feast-teeth from the gluttons" },
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 600, GoldScale = true, Essence = 90, Item = { MinRarity = "Rare" } },
}

defs.pd_side_mephisto_2 = {
	Kind = "Side", Line = "Mephisto's Bargains", Zone = "Pandemonium", Order = 2, Level = 77, MinLevel = 76, Requires = { "pd_side_mephisto_1" },
	Name = "The Small Print",
	Giver = "Mephisto", TurnIn = "Mephisto",
	Summary = "The Sigil of Gluttony is starving. Mephisto has written it a contract to sign itself away: break the glutton who guards it, then have Beatrice witness the deed.",
	Offer = {
		"Phase two. The sigil is hungry now, and hungry things sign anything. I've drawn up a contract: it surrenders its feast to the Haven, in perpetuity.",
		"Its guardian won't like it. Humble the biggest glutton on the plaza. Then take the contract to Beatrice. A deal witnessed by a saint can't be broken, not even by me. Especially not by me.",
	},
	Progress = { "Defeat the glutton on the plaza, then bring the contract to Beatrice." },
	Complete = {
		"Witnessed by Beatrice herself! Unbreakable. Oh, that's a beautiful document. I may have it framed.",
		"Gluttony's sigil will feed the Haven's poor from now on. Don't look at me like that. I'm still charging them. A very little.",
	},
	Steps = {
		{
			Text = "Humble the glutton.",
			Objectives = {
				{ Type = "KillElite", Camp = "PlazaGluttony", Count = 1, Text = "Defeat the great glutton (an elite on the Plaza of Gluttony)" },
			},
		},
		{
			Text = "Have the contract witnessed.",
			Objectives = {
				{
					Type = "Deliver", Npc = "Beatrice", Item = "Mephisto's Contract", Text = "Bring Mephisto's contract to Beatrice",
					Choice = "Mephisto asks you to witness a contract.",
					Lines = {
						"Mephisto's handwriting. I would know it anywhere; it leans the way he does. Let me read every word.",
						"...It is a good contract. It is a kind contract. I have no idea what he is getting out of it, which worries me more than anything. Witnessed.",
					},
					Replies = {
						{ Text = "Can he be trusted?", Lines = { "To be exactly himself, always. That is more than most of this city can say." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.36, Gold = 680, GoldScale = true, Essence = 110, Item = { Rarity = "Rare", Slot = "Ring" } },
}

-- "Cassiel's Tears": the angel's urns in the Court of the Fallen
defs.pd_side_cassiel_1 = {
	Kind = "Side", Line = "Cassiel's Tears", Zone = "Pandemonium", Order = 1, Level = 77, MinLevel = 76, Requires = { "pd_sloth" },
	Name = "Urns in the Court",
	Giver = "Cassiel", TurnIn = "Cassiel",
	Summary = "Cassiel hid the tears of the lost in urns across the Court of the Fallen. The princes have noticed. Gather the tears before they are spilled.",
	Offer = {
		"I hid the tears in urns across the Court of the Fallen, where the princes of Hell hold their councils. They never looked down. Until now.",
		"Gather what is left before they are poured out on the stones. Go carefully; the Court is no place to be seen carrying something precious.",
	},
	Progress = { "The Court of the Fallen lies at the heart of the city." },
	Complete = {
		"You brought them. Every drop. Do you know how many souls are in these? I do. I counted. I always count.",
		"Thank you. I could not have crossed the Court. The princes know my face, and they are not kind to angels who stay.",
	},
	Steps = {
		{
			Text = "Gather the hidden tears.",
			Objectives = {
				{
					Type = "Interact", Object = "Urn", Prompt = "Gather the tears", Name = "Urn of Tears",
					Positions = { v(-60, 60), v(60, -60), v(-70, -40) },
					Text = "Gather the tears from Cassiel's urns in the Court of the Fallen",
				},
			},
		},
	},
	Rewards = { XpPct = 0.32, Gold = 620, GoldScale = true, Essence = 100 },
}

defs.pd_side_cassiel_2 = {
	Kind = "Side", Line = "Cassiel's Tears", Zone = "Pandemonium", Order = 2, Level = 78, MinLevel = 77, Requires = { "pd_side_cassiel_1" },
	Name = "The One He Came For",
	Giver = "Cassiel", TurnIn = "Cassiel",
	Summary = "Among the tears is the one Cassiel came down for. The mara of Sloth keep its soul dreaming. Wake it, then ask Beatrice what is to be done.",
	Offer = {
		"One of the tears is hers. The soul I came down for, all those ages ago. She is still out there, asleep on the Plaza of Sloth, dreamed into stillness by the mara.",
		"Break the mara's dream. Then go to Beatrice; she will know whether a soul can be carried out of here, or only led.",
	},
	Progress = { "The mara of the Plaza of Sloth, then Beatrice in the Haven." },
	Complete = {
		"She woke? She asked for me? ...Forgive me. I seem to be doing what I do best.",
		"Beatrice is right. I cannot carry her out. But I can walk beside her, all the way up. Take this, Godforged. It is the only thing I own that is not wet.",
	},
	Steps = {
		{
			Text = "Break the mara's dream.",
			Objectives = {
				{ Type = "Kill", Mob = "mara", Camp = "PlazaSloth", Count = 4, Text = "Slay the dreaming mara on the Plaza of Sloth" },
			},
		},
		{
			Text = "Ask Beatrice what is to be done.",
			Objectives = {
				{
					Type = "Talk", Npc = "Beatrice", Text = "Ask Beatrice about Cassiel's lost soul",
					Choice = "Cassiel's lost soul is awake. Can she leave?",
					Lines = {
						"Awake, after so long. That is the hardest part, and she has already done it.",
						"No one can be carried out of Hell, Godforged. But anyone can be walked out, one step at a time, if someone walks beside them. Tell Cassiel that. He knows it. He needs to hear it.",
					},
					Replies = {
						{ Text = "Is that how Virgil got out?", Lines = { "Virgil? No. Virgil stays, by choice, to walk others to the door. Some people are the door." } },
					},
				},
			},
		},
	},
	Rewards = { XpPct = 0.36, Gold = 700, GoldScale = true, Essence = 120, Item = { Rarity = "Rare", Slot = "Amulet" } },
}

----------------------------------------------------------------------------------------------------
-- Daily bounties: the Ledger of Sins in Penitent's Haven (wave 5, zones builder; endgame contracts, no MaxLevel)
----------------------------------------------------------------------------------------------------

local PANDEMONIUM_PAID = { "Contract settled. The Ledger turns a page, and somewhere a soul sleeps easier. -- Beatrice, for the Haven" }

bounty("b_pd_sloth", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: The Wailing", Level = 75, MinLevel = 75,
	Summary = "The banshees of Sloth are wailing the Haven's newcomers back to sleep. Silence them.",
	Complete = PANDEMONIUM_PAID,
	Steps = { { Text = "Silence the banshees.", Objectives = { { Type = "Kill", Mob = "banshee", Camp = "PlazaSloth", Count = 12, Text = "Silence banshees on the Plaza of Sloth" } } } },
	Rewards = { XpPct = 0.25, Gold = 260, GoldScale = true, Essence = 30 },
})
bounty("b_pd_gluttony", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: Empty Plates", Level = 76, MinLevel = 76,
	Summary = "The gluttons of the north-east plaza are eating the bridge-ropes. Thin them out.",
	Complete = PANDEMONIUM_PAID,
	Steps = {
		{
			Text = "Thin out the gluttons.",
			Objectives = {
				{ Type = "Kill", Mob = "nuckelavee", Camp = "PlazaGluttony", Count = 6, Text = "Slay nuckelavee on the Plaza of Gluttony" },
				{ Type = "Kill", Mob = "chimera_cub", Camp = "PlazaGluttony", Count = 6, Text = "Slay chimera cubs on the Plaza of Gluttony" },
			},
		},
	},
	Rewards = { XpPct = 0.27, Gold = 280, GoldScale = true, Essence = 34 },
})
bounty("b_pd_greed", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: Tax Relief", Level = 76, MinLevel = 76,
	Summary = "The rakshasa have raised the tithe again. Take their ledgers and the Haven will burn them.",
	Complete = PANDEMONIUM_PAID,
	Steps = { { Text = "Take the tithe-ledgers.", Objectives = { { Type = "Collect", Item = "Tithe-Ledger", Mob = "rakshasa", Camp = "PlazaGreed", Chance = 0.5, Count = 6, Text = "Take tithe-ledgers from the rakshasa of Greed" } } } },
	Rewards = { XpPct = 0.28, Gold = 300, GoldScale = true, Essence = 36 },
})
bounty("b_pd_envy", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: Green Eyes", Level = 77, MinLevel = 77,
	Summary = "Mara and tzitzimime on the Plaza of Envy are stalking souls who leave for the Haven. Stop them.",
	Complete = PANDEMONIUM_PAID,
	Steps = {
		{
			Text = "Clear the Plaza of Envy.",
			Objectives = {
				{ Type = "Kill", Mob = "mara", Camp = "PlazaEnvy", Count = 6, Text = "Slay mara on the Plaza of Envy" },
				{ Type = "Kill", Mob = "tzitzimitl", Camp = "PlazaEnvy", Count = 6, Text = "Bring down tzitzimime on the Plaza of Envy" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 310, GoldScale = true, Essence = 38 },
})
bounty("b_pd_lust", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: Still Air", Level = 78, MinLevel = 78,
	Summary = "The wind over the Plaza of Lust is rising again. Ground the things that ride it.",
	Complete = PANDEMONIUM_PAID,
	Steps = { { Text = "Ground the wind-riders.", Objectives = { { Type = "Kill", Mob = "tzitzimitl", Camp = "PlazaLust", Count = 12, Text = "Bring down tzitzimime on the Plaza of Lust" } } } },
	Rewards = { XpPct = 0.32, Gold = 330, GoldScale = true, Essence = 40, Item = { MinRarity = "Rare" } },
})
bounty("b_pd_wrath", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: Disarmament", Level = 79, MinLevel = 78,
	Summary = "The war-yard of Wrath is mustering again. Break the muster before it marches.",
	Complete = PANDEMONIUM_PAID,
	Steps = {
		{
			Text = "Break the muster.",
			Objectives = {
				{ Type = "Kill", Mob = "manticore", Camp = "PlazaWrath", Count = 6, Text = "Slay manticores on the Plaza of Wrath" },
				{ Type = "Kill", Mob = "hellspawn_v2", Camp = "PlazaWrath", Count = 8, Text = "Slay hellspawn on the Plaza of Wrath" },
			},
		},
	},
	Rewards = { XpPct = 0.34, Gold = 350, GoldScale = true, Essence = 44 },
})
bounty("b_pd_proud", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: The Proud", Level = 80, MinLevel = 79,
	Summary = "New champions have taken the Plaza of Pride. Humble them before the rest learn to stand so tall.",
	Complete = PANDEMONIUM_PAID,
	Steps = { { Text = "Humble the proud.", Objectives = { { Type = "KillElite", Camp = "PlazaPride", Count = 3, Text = "Defeat elites on the Plaza of Pride" } } } },
	Rewards = { XpPct = 0.36, Gold = 380, GoldScale = true, Essence = 50, Item = { MinRarity = "Rare" } },
})
bounty("b_pd_elites", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: Marked Souls", Level = 78, MinLevel = 77,
	Summary = "The Ledger names five marked fiends loose in the city. Any plaza, any sin. Bring them down.",
	Complete = PANDEMONIUM_PAID,
	Steps = { { Text = "Hunt the marked fiends.", Objectives = { { Type = "KillElite", Count = 5, Text = "Defeat elites anywhere in Pandemonium" } } } },
	Rewards = { XpPct = 0.35, Gold = 360, GoldScale = true, Essence = 48, Item = { MinRarity = "Rare" } },
})
bounty("b_pd_seven", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: The Seven Stations", Level = 75, MinLevel = 75,
	Summary = "Walk the seven plazas and let the souls there see someone who is not afraid. The Haven calls it a pilgrimage.",
	Complete = PANDEMONIUM_PAID,
	Steps = {
		{
			Text = "Walk the seven plazas.",
			Objectives = {
				{ Type = "Explore", Position = v(-110, 292), Radius = 24, Text = "Stand on the Plaza of Sloth" },
				{ Type = "Explore", Position = v(172, 300), Radius = 24, Text = "Stand on the Plaza of Gluttony" },
				{ Type = "Explore", Position = v(400, 254), Radius = 24, Text = "Stand on the Plaza of Greed" },
				{ Type = "Explore", Position = v(-380, -60), Radius = 24, Text = "Stand on the Plaza of Envy" },
				{ Type = "Explore", Position = v(360, -150), Radius = 24, Text = "Stand on the Plaza of Lust" },
				{ Type = "Explore", Position = v(-310, -300), Radius = 24, Text = "Stand on the Plaza of Wrath" },
				{ Type = "Explore", Position = v(232, -318), Radius = 24, Text = "Stand on the Plaza of Pride" },
			},
		},
	},
	Rewards = { XpPct = 0.3, Gold = 320, GoldScale = true, Essence = 40 },
})
bounty("b_pd_lucifer", {
	Board = "PandemoniumBoard", Zone = "Pandemonium", Name = "Contract: The Fallen Star", Level = 80, MinLevel = 80,
	Summary = "The Morning Star climbs back onto his Throne every night. Cast him down again.",
	Complete = PANDEMONIUM_PAID,
	Steps = { { Text = "Cast down Lucifer.", Objectives = { { Type = "KillBoss", Boss = "Lucifer", Text = "Defeat Lucifer on the Throne of Sin" } } } },
	Rewards = { XpPct = 0.4, Gold = 480, GoldScale = true, Essence = 60, Item = { MinRarity = "Legendary" } },
})

----------------------------------------------------------------------------------------------------
-- Daily bounties: the Sundered Fields (wave 9, stream A). One notice-board in each banner's camp (a camp is a
-- sanctuary only for its own banner), each with the same contracts in its banner's words: def.Faction keeps a
-- contract to heroes sworn to that banner. War deeds count through AchievementService's tally (objective Tally).
----------------------------------------------------------------------------------------------------

local SUNDERED_BOARDS = {
	Concord = { Board = "ConcordBoard", Paid = { "Contract paid. Another ember gathered home to Olympus. -- Aristaios, for the Concord" }, Side = "west",
		Shrines = { { v(-205, -165), "the Shrine of Dawn" }, { v(-205, 168), "the Shrine of the Hearth" } } },
	Pact = { Board = "PactBoard", Paid = { "Contract paid. What falls is ours. -- Stygia, for the Pact" }, Side = "east",
		Shrines = { { v(205, -165), "the Shrine of Asphodel" }, { v(205, 168), "the Shrine of Night" } } },
}

-- one contract per banner: b_sf_<name>_concord / b_sf_<name>_pact
local function warBounty(name: string, make: (banner: string, info: any) -> any)
	for _, banner in { "Concord", "Pact" } do
		local info = SUNDERED_BOARDS[banner]
		local t = make(banner, info)
		t.Board = info.Board
		t.Zone = "Sundered"
		t.Faction = banner
		t.Complete = t.Complete or info.Paid
		bounty(`b_sf_{name}_{string.lower(banner)}`, t)
	end
end

warBounty("soldiers", function(banner: string): any
	local foe = if banner == "Concord" then "Pact revenants" else "Concord hoplites"
	return {
		Name = "Contract: Thin Their Ranks", Level = 20, MinLevel = 20,
		Summary = `The other banner's soldiers march on our shrines without end. Cut down {foe} in the Sundered Fields.`,
		Steps = { { Text = "Break the enemy's soldiers.", Objectives = { { Type = "Tally", Stat = "WarBotKills", Count = 8, Text = `Cut down {foe} in the Sundered Fields` } } } },
		Rewards = { XpPct = 0.24, Gold = 160, GoldScale = true, Essence = 35 },
	}
end)
warBounty("shrines", function(): any
	return {
		Name = "Contract: Raise the Banner", Level = 20, MinLevel = 20,
		Summary = "A shrine held is a blessing for every hero of the banner. Take two.",
		Steps = { { Text = "Capture shrines.", Objectives = { { Type = "Tally", Stat = "WarCaptures", Count = 2, Text = "Capture shrines in the Sundered Fields" } } } },
		Rewards = { XpPct = 0.26, Gold = 180, GoldScale = true, Essence = 40 },
	}
end)
warBounty("patrol", function(_banner: string, info: any): any
	return {
		Name = "Contract: Walk the Line", Level = 20, MinLevel = 20,
		Summary = `Walk our {info.Side} bank and the Riven Altar. Count the enemy's banners. Come back alive; that's the hard part.`,
		Steps = {
			{
				Text = "Walk the line.",
				Objectives = {
					{ Type = "Explore", Position = info.Shrines[1][1], Radius = 22, Text = `Check {info.Shrines[1][2]}` },
					{ Type = "Explore", Position = info.Shrines[2][1], Radius = 22, Text = `Check {info.Shrines[2][2]}` },
					{ Type = "Explore", Position = v(0, 0), Radius = 22, Text = "Check the Riven Altar" },
				},
			},
		},
		Rewards = { XpPct = 0.22, Gold = 150, GoldScale = true, Essence = 32 },
	}
end)
warBounty("heroes", function(): any
	return {
		Name = "Contract: Champions of the Other Side", Level = 20, MinLevel = 20,
		Summary = "Heroes of the other banner walk our fields as if they own them. Correct the misunderstanding: defeat three.",
		Steps = { { Text = "Defeat enemy heroes.", Objectives = { { Type = "Tally", Stat = "WarKills", Count = 3, Text = "Defeat heroes of the other banner in the Sundered Fields" } } } },
		Rewards = { XpPct = 0.3, Gold = 220, GoldScale = true, Essence = 50, Item = { MinRarity = "Magic" } },
	}
end)
warBounty("titan", function(): any
	return {
		Name = "Contract: The Titan's Fall", Level = 20, MinLevel = 20,
		Summary = "Talos Unchained wakes at the Titan's Grave. Make sure it falls to our banner, not theirs.",
		Steps = { { Text = "Win the Titan.", Objectives = { { Type = "Tally", Stat = "WarTitans", Count = 1, Text = "Win the Titan for your banner (deal it the most damage)" } } } },
		Rewards = { XpPct = 0.32, Gold = 240, GoldScale = true, Essence = 55, Item = { MinRarity = "Rare" } },
	}
end)

----------------------------------------------------------------------------------------------------
-- Weekly bounties (wave 9, stream A): the Helios' Rest board offers each hero 3 bigger contracts per UTC week
-- (Monday 00:00, as BattlePass.Week). Objective Type "Tally" counts an AchievementService stat from the moment the
-- objective begins, so they credit anything the game already counts (dungeons, rifts, world bosses, gathering,
-- duels...). Gold scales with the hero's level (GoldPerLevel) as well as its power; Shards pay Forge shards.
----------------------------------------------------------------------------------------------------

local WEEKLY_PAID = { "Weekly contract paid in full. The whole Watch drinks to you tonight. -- Capt. Nebet" }
local WEEKLY_SHARDS = { Dust = 30, Shard = 12, Ember = 3 }

local function weekly(id: string, t: any)
	t.Weekly = true
	t.Board = "BountyBoard"
	t.Zone = "Outskirts"
	t.Complete = t.Complete or WEEKLY_PAID
	t.Rewards = t.Rewards or {}
	t.Rewards.XpPct = t.Rewards.XpPct or 0.8
	t.Rewards.GoldPerLevel = t.Rewards.GoldPerLevel or 30
	t.Rewards.GoldScale = true
	t.Rewards.Shards = t.Rewards.Shards or WEEKLY_SHARDS
	bounty(id, t)
end

local function tallyStep(text: string, stat: string, count: number, objectiveText: string): any
	return { { Text = text, Objectives = { { Type = "Tally", Stat = stat, Count = count, Text = objectiveText } } } }
end

weekly("w_slayer", {
	Name = "Weekly: The Long Hunt", Level = 1, MinLevel = 1,
	Summary = "The Watch wants the whole world a little emptier of monsters by next week. Slay 400 of them, anywhere.",
	Steps = tallyStep("Hunt across the world.", "Kills", 400, "Slay monsters anywhere in the world"),
	Rewards = { Essence = 90, Item = { MinRarity = "Rare" } },
})
weekly("w_elites", {
	Name = "Weekly: Marked Champions", Level = 5, MinLevel = 5,
	Summary = "Every zone has its champions: the big ones, the named ones, the glowing ones. Bring down 25 this week.",
	Steps = tallyStep("Hunt elites.", "EliteKills", 25, "Slay elite monsters anywhere"),
	Rewards = { Essence = 110, Item = { MinRarity = "Rare" } },
})
weekly("w_bosses", {
	Name = "Weekly: Giant-Killer", Level = 9, MinLevel = 9,
	Summary = "The world's great bosses rise again and again. Put three of them down before the week turns.",
	Steps = tallyStep("Defeat world bosses.", "BossKills", 3, "Defeat zone bosses (any zone)"),
	Rewards = { Essence = 130, Item = { MinRarity = "Rare" } },
})
weekly("w_dungeons", {
	Name = "Weekly: Into the Deep", Level = 8, MinLevel = 8,
	Summary = "The dungeons under every zone are filling up again. Clear four of them, alone or with the Finder.",
	Steps = tallyStep("Clear dungeons.", "DungeonsCleared", 4, "Clear dungeons (any)"),
	Rewards = { Essence = 130, Item = { MinRarity = "Rare" } },
})
weekly("w_rifts", {
	Name = "Weekly: Riftwalker", Level = 50, MinLevel = 50,
	Summary = "The Rift Warden counts the tears in the world. Close three of them this week.",
	Steps = tallyStep("Clear rifts.", "RiftClears", 3, "Clear rifts (any tier)"),
	Rewards = { Essence = 160, Item = { MinRarity = "Legendary" } },
})
weekly("w_raid", {
	Name = "Weekly: The Unlit Halls", Level = 80, MinLevel = 75,
	Summary = "Erebus reforms in his Halls every week. Gather a raid and break him again.",
	Steps = tallyStep("Clear the Halls of Erebus.", "RaidClears", 1, "Clear the Halls of Erebus with a raid group"),
	Rewards = { Essence = 220, Item = { MinRarity = "Legendary" }, Shards = { Dust = 60, Shard = 24, Ember = 8 } },
})
weekly("w_gather", {
	Name = "Weekly: Fruits of the Earth", Level = 1, MinLevel = 1,
	Summary = "Helios' Rest needs herbs, ore and timber for the winter stores. Gather 50 of anything the world will give you.",
	Steps = tallyStep("Gather.", "Gathered", 50, "Gather from herb, ore and timber nodes"),
	Rewards = { Essence = 80, Shards = { Dust = 40, Shard = 16, Ember = 4 } },
})
weekly("w_fish", {
	Name = "Weekly: A Patient Line", Level = 1, MinLevel = 1,
	Summary = "The fishmonger swears the fish are biting again. Prove it: 20 fish, any water.",
	Steps = tallyStep("Go fishing.", "FishCaught", 20, "Catch fish (any water)"),
	Rewards = { Essence = 80, Item = { MinRarity = "Magic" } },
})
weekly("w_duels", {
	Name = "Weekly: Honour in the Ring", Level = 10, MinLevel = 10,
	Summary = "A champion who has never been tested by another champion is only half a champion. Win three duels.",
	Steps = tallyStep("Win duels.", "DuelsWon", 3, "Win duels against other heroes"),
	Rewards = { Essence = 110, Item = { MinRarity = "Rare" } },
})
weekly("w_events", {
	Name = "Weekly: Call to Arms", Level = 10, MinLevel = 10,
	Summary = "When the horns sound in a zone, the Watch wants you there. Win three world events.",
	Steps = tallyStep("Win world events.", "WorldEventWins", 3, "Win world events (any zone)"),
	Rewards = { Essence = 120, Item = { MinRarity = "Rare" } },
})
weekly("w_rares", {
	Name = "Weekly: Rare Game", Level = 10, MinLevel = 10,
	Summary = "Hunters' tales speak of beasts that walk alone and glow strange. Track down three rare monsters.",
	Steps = tallyStep("Hunt rare monsters.", "RareKills", 3, "Slay rare monsters"),
	Rewards = { Essence = 120, Item = { MinRarity = "Rare" } },
})
weekly("w_bounties", {
	Name = "Weekly: The Board Never Sleeps", Level = 1, MinLevel = 1,
	Summary = "The daily boards are full and the Watch is short-handed. Finish nine daily bounties this week, from any board.",
	Steps = tallyStep("Finish daily bounties.", "BountiesCompleted", 9, "Finish bounties from any board"),
	Rewards = { Essence = 100, Item = { MinRarity = "Rare" } },
})
weekly("w_war", {
	Name = "Weekly: Blood on the Fields", Level = 20, MinLevel = 20,
	Summary = "Swear to a banner if you have not, then capture three shrines for it in the Sundered Fields this week.",
	Steps = tallyStep("Capture shrines.", "WarCaptures", 3, "Capture shrines in the Sundered Fields"),
	Rewards = { Essence = 130, Item = { MinRarity = "Rare" } },
})

----------------------------------------------------------------------------------------------------
-- Finishing
----------------------------------------------------------------------------------------------------

Quests.BoardVersion = 4 -- wave 9: the Olympus, Frostveil and Sundered Fields boards

-- story chapter titles by zone (a story def's own Chapter wins)
local CHAPTERS = {
	Outskirts = "Chapter I: The Dawn-Ember",
	Yomi = "Chapter II: The Lantern Road",
	Asphodel = "Chapter III: The Pale Fields",
}

-- the main story (Shared/Online/Story, ONLINE.md "Main Story"): Kind = "Main" defs, run by QuestService like any quest
do
	local ok, Story = pcall(require, script.Parent:WaitForChild("Story"))
	if ok and type(Story) == "table" and type(Story.Quests) == "table" then
		for id, def in Story.Quests do
			defs[id] = def
		end
	else
		warn(`[Quests] Shared/Online/Story failed to load: {Story}`)
	end
end

-- the Faction War's pledge quest (Shared/Online/Factions, ONLINE.md "Factions"): objective type Faction
do
	local ok, Factions = pcall(require, script.Parent:WaitForChild("Factions"))
	if ok and type(Factions) == "table" and type(Factions.Quests) == "table" then
		for id, def in Factions.Quests do
			defs[id] = def
		end
	else
		warn(`[Quests] Shared/Online/Factions failed to load: {Factions}`)
	end
end

local bountyIds = {}
local weeklyIds = {}
local mainList: { any } = {}
local storyByZone: { [string]: { any } } = {}
local sideByZone: { [string]: { any } } = {}
for id, def in defs do
	def.Id = id
	def.MinLevel = def.MinLevel or 1
	def.Requires = def.Requires or {}
	if def.Kind == "Story" and def.Chapter == nil then
		def.Chapter = CHAPTERS[def.Zone]
	end
	for _, step in def.Steps do
		for _, objective in step.Objectives do
			if objective.Type == "Interact" and objective.Count == nil and type(objective.Positions) == "table" then
				objective.Count = #objective.Positions
			end
			if objective.Type == "Escort" and objective.Count == nil and type(objective.Path) == "table" then
				objective.Count = math.max(#objective.Path - 1, 1) -- one per leg of the walk
			end
			objective.Count = objective.Count or 1
		end
	end
	if def.Kind == "Main" then
		table.insert(mainList, def)
	elseif def.Kind == "Bounty" and def.Weekly then
		table.insert(weeklyIds, id)
	elseif def.Kind == "Bounty" then
		table.insert(bountyIds, id)
	elseif def.Kind == "Side" then
		sideByZone[def.Zone] = sideByZone[def.Zone] or {}
		table.insert(sideByZone[def.Zone], def)
	else
		storyByZone[def.Zone] = storyByZone[def.Zone] or {}
		table.insert(storyByZone[def.Zone], def)
	end
end
table.sort(bountyIds)
table.sort(weeklyIds)
for _, list in storyByZone do
	table.sort(list, function(a, b)
		return (a.Order or 0) < (b.Order or 0)
	end)
end
table.sort(mainList, function(a, b)
	if (a.Act or 0) ~= (b.Act or 0) then
		return (a.Act or 0) < (b.Act or 0)
	end
	return (a.Order or 0) < (b.Order or 0)
end)
for _, list in sideByZone do
	table.sort(list, function(a, b)
		if (a.Line or "") ~= (b.Line or "") then
			return (a.Line or "") < (b.Line or "")
		end
		if (a.Order or 0) ~= (b.Order or 0) then
			return (a.Order or 0) < (b.Order or 0)
		end
		return a.Id < b.Id
	end)
end

local function deepFreeze(t: any): any
	if type(t) == "table" and not table.isfrozen(t) then
		for _, value in t do
			deepFreeze(value)
		end
		table.freeze(t)
	end
	return t
end

Quests.Defs = deepFreeze(defs)
Quests.Bounties = table.freeze(bountyIds)
Quests.Weeklies = table.freeze(weeklyIds)

function Quests.Get(id: any): any
	return if type(id) == "string" then Quests.Defs[id] else nil
end

function Quests.Story(zoneId: string?): { any }
	return if zoneId then storyByZone[zoneId] or {} else {}
end

-- The main story's quests in story order (Kind = "Main"; Shared/Online/Story).
function Quests.Main(): { any }
	return mainList
end

function Quests.Side(zoneId: string?): { any }
	return if zoneId then sideByZone[zoneId] or {} else {}
end

function Quests.ObjectiveZone(def: any, objective: any): string?
	return (type(objective) == "table" and objective.Zone) or (type(def) == "table" and def.Zone) or nil
end

function Quests.Positions(objective: any): { Vector3 }
	if type(objective) ~= "table" then
		return {}
	end
	if type(objective.Positions) == "table" then
		return objective.Positions
	end
	return if typeof(objective.Position) == "Vector3" then { objective.Position } else {}
end

function Quests.Day(unixTime: number?): number
	return math.floor((unixTime or os.time()) / 86400)
end

-- Today's boards for one hero: per board (a bounty's Giver), BountiesPerDay bounties (fewer if fewer fit) from those
-- at or under their level (and not past a MaxLevel), shuffled by (day, userId, board) so every hero sees stable
-- boards all day and new ones each UTC day.
function Quests.OfferedBounties(day: number, userId: number, level: number): { string }
	local pools: { [string]: { string } } = {}
	local boards = {}
	for _, id in Quests.Bounties do
		local def = Quests.Defs[id]
		if (def.MinLevel or 1) <= level and level <= (def.MaxLevel or math.huge) then
			local board = def.Giver or "BountyBoard"
			if not pools[board] then
				pools[board] = {}
				table.insert(boards, board)
			end
			table.insert(pools[board], id)
		end
	end
	table.sort(boards)
	local out = {}
	for b, board in boards do
		local pool = pools[board]
		local rng = Random.new((day * 7919 + (userId % 1000003) * 104729 + b * 31337) % 2147483646 + 1)
		for i = #pool, 2, -1 do
			local j = rng:NextInteger(1, i)
			pool[i], pool[j] = pool[j], pool[i]
		end
		for i = 1, math.min(Quests.BountiesPerDay, #pool) do
			table.insert(out, pool[i])
		end
	end
	return out
end

-- The UTC week number (weeks start Monday 00:00 UTC, as BattlePass.Week; unix day 0 was a Thursday).
function Quests.Week(unixTime: number?): number
	return math.floor((Quests.Day(unixTime) + 3) / 7)
end

-- Seconds until the next weekly reset.
function Quests.WeekResetIn(unixTime: number?): number
	local t = unixTime or os.time()
	return math.max((Quests.Week(t) + 1) * 7 * 86400 - 3 * 86400 - t, 0)
end

-- This week's weekly contracts for one hero: WeekliesPerWeek of those at or under their level, shuffled by
-- (week, userId) so the offer is stable all week.
function Quests.OfferedWeeklies(week: number, userId: number, level: number): { string }
	local pool = {}
	for _, id in Quests.Weeklies do
		if (Quests.Defs[id].MinLevel or 1) <= level then
			table.insert(pool, id)
		end
	end
	local rng = Random.new((week * 6007 + (userId % 1000003) * 92821) % 2147483646 + 1)
	for i = #pool, 2, -1 do
		local j = rng:NextInteger(1, i)
		pool[i], pool[j] = pool[j], pool[i]
	end
	local out = {}
	for i = 1, math.min(Quests.WeekliesPerWeek, #pool) do
		table.insert(out, pool[i])
	end
	return out
end

function Quests.Need(objective: any): number
	return math.max(math.floor(tonumber(objective and objective.Count) or 1), 1)
end

function Quests.ObjectiveText(objective: any): string
	return if type(objective) == "table" and type(objective.Text) == "string" then objective.Text else "Objective"
end

return table.freeze(Quests)
