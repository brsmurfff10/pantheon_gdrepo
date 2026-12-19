-- Pantheon Online factions and the Faction War (roblox/ONLINE.md "Factions" / "The Sundered Fields", project 5): pure
-- data, shared. The server's FactionService (pledges, War Marks, PvP rank, the quartermaster, the weekly war) and
-- WarService (the warzone: PvP rules, shrines, soldiers, the Titan, streaks and bounties) run it; the client's FactionUi
-- (pledge screen, War window, quartermaster) and WarHud (warzone HUD, scoreboard, kill feed) draw it.
--
-- The two banners (Factions.Ids = { "Concord", "Pact" }):
--   Concord  THE CONCORD OF OLYMPUS: the sky gods who would rebuild the Pantheon from the heights (gold and sky blue, ★)
--   Pact     THE CHTHONIC PACT: the gods below, who say what fell into the dark is theirs to keep (violet and green, ▼)
--   Factions.Get(id) -> def?   Factions.Other(id) -> id   Factions.IsValid(id) -> boolean
--   def = { Id, Name, Short, Title, Glyph, Color, Accent, Dark, Motto, Lore = { lines }, Gods = { names },
--           Camp (zone-local Vector3), Waypoint (Sundered waypoint id), Soldier, Guard, Champions = { ids } }
--
-- Pledging (FactionService): at Factions.MinLevel, with Eris in Helios' Rest (quest "war_pledge" or her dialog). The
-- pledge is for the hero's life; RE-PLEDGING costs Factions.Repledge.Gold and is only allowed Repledge.Cooldown
-- seconds after the last pledge (Studio: Repledge.StudioCooldown), and wipes this season's honour (no spy swapping).
--
-- The war (WarService; numbers in Factions.War): the Sundered Fields (Zones/Sundered) is the only place where heroes of
-- the two banners can hurt each other (plus duels). PvP damage x PvpDamage and level-normalized (each blow is scaled by
-- Power(target level) / Power(attacker level), so every fight plays as if both were equal; the war's AI soldiers count
-- as level NormalLevel), crowd control x CcScale with diminishing returns per target and kind (DrSteps within
-- DrWindow seconds). Five shrines (Factions.Shrines) are captured by standing in their ring; owned shrines tick score
-- and bless their owners (Blessing). The Titan wakes every TitanInterval seconds; the side that deals it the most
-- damage wins it. Kill streaks of BountyAt+ put a bounty on the killer's head.
--
-- Weekly war: every UTC week (WeeklyChallenge.WeekIndex) the side with the higher score (aggregated across servers by
-- Services/Online/WarStore) wins; its heroes get War.WeekBuff more XP and gold the next week.
--
-- PvP rank (Factions.Ranks, 1-10 per season: Shared/Online/Seasons): Honour earned in the war this season.
-- The quartermaster (Factions.Vendor): War Marks for the faction set (ItemSets "concord_aegis" / "pact_panoply"), the
-- faction mount (Mounts), the faction cape (Cosmetics), a title and War Chests; entries may need a PvP rank.

local Factions = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end
local function v(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end

Factions.Ids = table.freeze({ "Concord", "Pact" })
Factions.MinLevel = 20
Factions.ZoneId = "Sundered"
Factions.Repledge = table.freeze({ Gold = 25000, Cooldown = 7 * 86400, StudioCooldown = 120 })
Factions.PledgeMarks = 50 -- War Marks for pledging (once per hero)
Factions.NeutralColor = rgb(200, 196, 186)

local defs = {
	Concord = {
		Name = "The Concord of Olympus",
		Short = "Concord",
		Title = "THE CONCORD",
		Glyph = "★",
		Color = rgb(255, 206, 96), -- sun gold
		Accent = rgb(130, 196, 255), -- sky blue
		Dark = rgb(54, 42, 18),
		Motto = "From the heights, the hearth is rekindled.",
		Lore = {
			"When the Pantheon shattered, Olympus fell in pieces across the world, and one great shard of it came down on the fields above Asphodel.",
			"Zeus is silent and Hera is missing, but those gods who still answer from the heights have sworn a Concord: every fallen ember of the old light is to be gathered back to Olympus, and the Pantheon rebuilt as it was.",
			"Their banner is the sun over the sky. Their camp, the Gilded Bastion, is built from the marble of the shard itself.",
		},
		Gods = { "Athena", "Apollo", "Hestia", "Helios" },
		Camp = v(-430, 0),
		Waypoint = "Sundered_Concord",
		Soldier = "Concord Hoplite",
		Guard = "Concord Sentinel",
		Champions = { "Korrin", "Bront", "Vex", "Thessa", "Skadi", "Liora", "Lyra" },
	},
	Pact = {
		Name = "The Chthonic Pact",
		Short = "Pact",
		Title = "THE PACT",
		Glyph = "▼",
		Color = rgb(184, 120, 255), -- underworld violet
		Accent = rgb(110, 236, 160), -- asphodel green
		Dark = rgb(32, 20, 46),
		Motto = "What falls into the dark is ours to keep.",
		Lore = {
			"The gods below never sat at the hearth on Olympus. When the Pantheon shattered, its light fell into their country, and they did not give it back.",
			"Persephone and the Furies, Thanatos and the old earth-powers have sealed a Pact: the world below will no longer be the Pantheon's cellar. What fell is theirs; let the heights come down and take it, if they can.",
			"Their banner is the descending flame. Their camp, the Ashen Redoubt, stands where the Styx bleeds up through the broken ground.",
		},
		Gods = { "Persephone", "Thanatos", "Hecate", "the Furies" },
		Camp = v(430, 0),
		Waypoint = "Sundered_Pact",
		Soldier = "Pact Revenant",
		Guard = "Pact Warden",
		Champions = { "Nyx", "Mammon", "Plutus", "Oren", "Ariadne", "Tamamo", "Maren" },
	},
}
for id, def in defs do
	def.Id = id
	table.freeze(def.Lore)
	table.freeze(def.Gods)
	table.freeze(def.Champions)
	table.freeze(def)
end
Factions.Defs = table.freeze(defs)

function Factions.Get(id: any): any
	return if type(id) == "string" then defs[id] else nil
end

function Factions.IsValid(id: any): boolean
	return type(id) == "string" and defs[id] ~= nil
end

function Factions.Other(id: any): string?
	if id == "Concord" then
		return "Pact"
	elseif id == "Pact" then
		return "Concord"
	end
	return nil
end

function Factions.Color(id: any): Color3
	local def = Factions.Get(id)
	return if def then def.Color else Factions.NeutralColor
end

----------------------------------------------------------------------------------------------------
-- War tuning
----------------------------------------------------------------------------------------------------

Factions.War = table.freeze({
	NormalLevel = 40, -- AI soldiers fight at this level's power; heroes are normalized against each other
	PvpDamage = 0.5, -- PvP damage vs PvE values
	CcScale = 0.6, -- crowd-control durations between the banners
	DrWindow = 15, -- seconds a target remembers a kind of crowd control
	DrSteps = table.freeze({ 1, 0.5, 0.25, 0 }), -- 1st, 2nd, 3rd, 4th+ application within the window
	RespawnDelay = 12, -- seconds at the graveyard (Shrine of Night: shorter)
	CampRadius = 74, -- the camps' sanctuary (no PvP; the enemy's wardens burn intruders)
	CampWardenDamage = 0.2, -- fraction of max health per second to an enemy inside your camp
	ShrineRadius = 20,
	CaptureTime = 18, -- seconds for one hero to turn a shrine from neutral to theirs (twice that from the enemy)
	CaptureExtra = 0.5, -- each extra capturer adds this much speed
	CaptureMax = 3,
	ScoreTick = 5, -- seconds between shrine score ticks
	Score = table.freeze({ Shrine = 1, Kill = 3, BotKill = 1, Capture = 10, Titan = 60 }),
	Marks = table.freeze({ Kill = 14, BotKill = 4, Assist = 5, Capture = 25, Defend = 6, TitanWin = 90, TitanTook = 30, WeekWin = 250, WeekTook = 80 }),
	Honor = table.freeze({ Kill = 20, BotKill = 5, Assist = 6, Capture = 15, TitanWin = 60, TitanTook = 20, WeekWin = 150 }),
	RepeatVictim = 300, -- seconds: killing the same hero again in this window pays a quarter
	AssistWindow = 10,
	BountyAt = 5, -- a streak this long puts a bounty on the killer
	Bounty = table.freeze({ Base = 50, PerKill = 25, Max = 300 }),
	TitanInterval = 600,
	TitanFirst = 240,
	StudioTitanInterval = 300,
	StudioTitanFirst = 90,
	TitanMob = "talos",
	TitanName = "Talos Unchained",
	TitanSpot = v(0, -238),
	TitanLeash = 80,
	TitanHealth = 3, -- x a level-40 boss's health, x(1 + 0.35 per hero in the zone)
	BotsPerSide = 4, -- AI soldiers per side while anyone is in the zone (heroes of that side take their places)
	StudioBotsPerSide = 4,
	MaxBots = 20,
	BotRespawn = 14,
	WeekBuff = 0.1, -- +XP and +gold for the winning banner's heroes, the week after
	FlushEvery = 60, -- seconds between weekly-score writes / reads (WarStore)
})

-- The five shrines of the Sundered Fields (zone-local). Blessing: what owning it gives every hero of that banner in the
-- zone: Damage (dealt), Guard (damage taken reduced), Mending (healing received), Spoils (War Marks), Swift (respawn s).
Factions.Shrines = table.freeze({
	table.freeze({ Id = "Dawn", Name = "Shrine of Dawn", Short = "DAWN", Glyph = "★", Position = v(-205, -165),
		Blessing = table.freeze({ Kind = "Damage", Value = 0.05, Text = "+5% damage" }) }),
	table.freeze({ Id = "Hearth", Name = "Shrine of the Hearth", Short = "HEARTH", Glyph = "✚", Position = v(-205, 168),
		Blessing = table.freeze({ Kind = "Mending", Value = 0.1, Text = "+10% healing received" }) }),
	table.freeze({ Id = "Riven", Name = "The Riven Altar", Short = "RIVEN", Glyph = "◆", Position = v(0, 0),
		Blessing = table.freeze({ Kind = "Spoils", Value = 0.25, Text = "+25% War Marks, double score" }) }),
	table.freeze({ Id = "Asphodel", Name = "Shrine of Asphodel", Short = "ASPHODEL", Glyph = "♦", Position = v(205, -165),
		Blessing = table.freeze({ Kind = "Guard", Value = 0.05, Text = "-5% damage taken" }) }),
	table.freeze({ Id = "Night", Name = "Shrine of Night", Short = "NIGHT", Glyph = "▼", Position = v(205, 168),
		Blessing = table.freeze({ Kind = "Swift", Value = 4, Text = "-4 s respawn" }) }),
})

function Factions.Shrine(id: any): any
	for _, shrine in Factions.Shrines do
		if shrine.Id == id then
			return shrine
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- PvP rank (per season)
----------------------------------------------------------------------------------------------------

-- Honour needed for ranks 1..10, and each banner's rank names.
Factions.RankHonor = table.freeze({ 0, 120, 320, 650, 1100, 1700, 2500, 3500, 5000, 7000 })
Factions.RankNames = table.freeze({
	Concord = table.freeze({ "Recruit", "Hoplite", "Phalangite", "Lochagos", "Taxiarch", "Strategos", "Polemarch", "Hero of the Concord", "Exarch", "Archon of the Sky" }),
	Pact = table.freeze({ "Shade", "Revenant", "Gravewarden", "Ferryman's Blade", "Fury", "Hound of Hades", "Chthonic Knight", "Underlord", "Doom-Bringer", "Herald of the Pit" }),
})

function Factions.RankOf(honor: number): number
	local rank = 1
	for i, need in Factions.RankHonor do
		if honor >= need then
			rank = i
		end
	end
	return rank
end

function Factions.RankName(faction: any, rank: number): string
	local names = Factions.RankNames[faction] or Factions.RankNames.Concord
	return names[math.clamp(math.floor(rank), 1, #names)]
end

-- (honour into the current rank, honour the next rank needs from the current one); next = 0 at rank 10
function Factions.RankProgress(honor: number): (number, number)
	local rank = Factions.RankOf(honor)
	local base = Factions.RankHonor[rank]
	local nextNeed = Factions.RankHonor[rank + 1]
	if not nextNeed then
		return honor - base, 0
	end
	return honor - base, nextNeed - base
end

----------------------------------------------------------------------------------------------------
-- The quartermaster (War Marks)
----------------------------------------------------------------------------------------------------

-- Kind: "SetPiece" (Slot: the faction set's piece), "Item" (a Legendary-or-better roll at your level), "Mount",
-- "Cosmetic", "Title" (Achievement: the hidden achievement granting it). Ids are the same for both banners; Name /
-- Text pick the banner's version with Factions.VendorName(entry, faction).
local vendor = {
	{ Id = "war_chest", Kind = "Item", Cost = 150, Rank = 1, Name = "War Chest", Text = "A Legendary-or-better item at your level." },
	{ Id = "set_belt", Kind = "SetPiece", Slot = "Belt", Cost = 110, Rank = 1, Name = "{Set}: belt", Text = "The belt of your banner's war set." },
	{ Id = "set_gloves", Kind = "SetPiece", Slot = "Gloves", Cost = 130, Rank = 2, Name = "{Set}: gloves", Text = "The gloves of your banner's war set." },
	{ Id = "set_boots", Kind = "SetPiece", Slot = "Boots", Cost = 130, Rank = 2, Name = "{Set}: boots", Text = "The boots of your banner's war set." },
	{ Id = "set_helm", Kind = "SetPiece", Slot = "Helm", Cost = 160, Rank = 3, Name = "{Set}: helm", Text = "The helm of your banner's war set." },
	{ Id = "set_chest", Kind = "SetPiece", Slot = "Chest", Cost = 200, Rank = 4, Name = "{Set}: chest", Text = "The chest piece of your banner's war set." },
	{ Id = "cape", Kind = "Cosmetic", Cost = 400, Rank = 3,
		Concord = { Name = "Banner-Cloak of the Concord", Cosmetic = "concord_cape", Achievement = "war_cape_concord" },
		Pact = { Name = "Banner-Cloak of the Pact", Cosmetic = "pact_cape", Achievement = "war_cape_pact" },
		Text = "Your banner's colours on your back. A look only." },
	{ Id = "mount", Kind = "Mount", Cost = 900, Rank = 5,
		Concord = { Name = "Aureate Griffin", Mount = "concord_griffin", Achievement = "war_mount_concord" },
		Pact = { Name = "Styx Nightmare", Mount = "pact_nightmare", Achievement = "war_mount_pact" },
		Text = "Your banner's war mount (+60% speed in the open world)." },
	{ Id = "title", Kind = "Title", Cost = 600, Rank = 7,
		Concord = { Name = "Title: Exarch of the Concord", Title = "Exarch of the Concord", Achievement = "war_title_concord" },
		Pact = { Name = "Title: Doom of the Pact", Title = "Doom of the Pact", Achievement = "war_title_pact" },
		Text = "Wear your rank where everyone can read it." },
}
for _, entry in vendor do
	for _, key in { "Concord", "Pact" } do
		if entry[key] then
			table.freeze(entry[key])
		end
	end
	table.freeze(entry)
end
Factions.Vendor = table.freeze(vendor)

function Factions.VendorItem(id: any): any
	for _, entry in vendor do
		if entry.Id == id then
			return entry
		end
	end
	return nil
end

-- The faction war sets (ItemSets): one per banner, any class.
Factions.SetOf = table.freeze({ Concord = "concord_aegis", Pact = "pact_panoply" })
local SET_NAMES = { Concord = "Aegis of the Concord", Pact = "Panoply of the Pact" }

-- An entry's name and its banner-specific fields for `faction`.
function Factions.VendorName(entry: any, faction: any): string
	local side = entry and entry[faction]
	if type(side) == "table" and type(side.Name) == "string" then
		return side.Name
	end
	local name = entry and entry.Name or ""
	return (string.gsub(name, "{Set}", SET_NAMES[faction] or "War Set"))
end

----------------------------------------------------------------------------------------------------
-- NPCs (merged into Shared/Online/Npcs) and the pledge quest (merged into Shared/Online/Quests)
----------------------------------------------------------------------------------------------------

local SKIN = rgb(196, 146, 104)

Factions.Npcs = {
	-- Eris, in Helios' Rest: the pledge (quest "war_pledge", OpenScreen "FactionPledge"), the War window, the spoils
	WarHerald = {
		Zone = "Outskirts",
		Name = "Eris",
		Title = "Strife-Bringer, Herald of the Sundering",
		Role = "Quest",
		Position = v(-438, 196),
		Yaw = 40,
		Look = "Eris, a sharp-featured Greek goddess of strife with wild black hair threaded with gold, a torn crimson-and-violet chiton, one golden apple held up in her palm and a bronze war-horn at her hip.",
		Gender = "female",
		Figure = {
			Kind = "Figure", Body = "Phaedra", Skin = SKIN, Robe = rgb(120, 30, 46), Trim = rgb(214, 162, 52), Accent = rgb(184, 120, 255),
			Head = "Veil", Prop = "Lantern", Glow = true,
		},
		Portrait = { Kind = "Npc", Id = "WarHerald", Glyph = "⚔", Color = rgb(255, 120, 110) },
		Ambient = {
			"Sky or dark, champion? Everyone picks, sooner or later.",
			"Two banners, one field, and me in the middle. Delicious.",
			"The Sundered Fields are singing again. Hear it? That is the sound of a war.",
		},
		Dialog = {
			Root = {
				First = {
					"Oh, look at you. A little ember with a sword. Do you know what you are? You are a question.",
					"I am Eris. I threw an apple once and a city burned for ten years. This time I didn't have to throw anything: the gods are doing it themselves.",
				},
				Lines = {
					{ Text = "The Sundered Fields wait, champion. The sky on one side, the dark on the other. Which way do you lean?", If = { NotFlag = "faction_pledged" } },
					{ Text = "Back from the Fields, little sun? Or are you only now going? Either way, the war is hungry.", If = { Flag = "faction_concord" } },
					{ Text = "Back from the Fields, little shadow? Or are you only now going? Either way, the war is hungry.", If = { Flag = "faction_pact" } },
				},
				Choices = {
					{ Id = "pledge", Text = "I would choose a banner. (Pledge)", Icon = "★", If = { MinLevel = 20, NotFlag = "faction_pledged" }, Action = { Kind = "OpenScreen", Screen = "FactionPledge" } },
					{ Id = "war", Text = "How goes the war? (War window)", Icon = "⚔", If = { Flag = "faction_pledged" }, Action = { Kind = "OpenScreen", Screen = "War" } },
					{ Id = "spoils", Text = "Show me the spoils of war. (Quartermaster)", Icon = "◆", If = { Flag = "faction_pledged" }, Action = { Kind = "OpenScreen", Screen = "WarVendor" } },
					{ Id = "repledge", Text = "I want to change my banner.", Icon = "◇", If = { Flag = "faction_pledged" }, Action = { Kind = "OpenScreen", Screen = "FactionPledge" } },
					{ Id = "about", Text = "What are the Sundered Fields?", Goto = "about" },
				},
			},
			about = {
				Lines = {
					"When the Pantheon broke, a shard of Olympus fell on the fields above Asphodel and cracked them open. The sky's marble on one side, the Styx bleeding up on the other.",
					"The Concord wants every fallen ember carried back up the mountain. The Pact says what fell into the dark belongs to the dark. Neither is wrong, which is why it's such a lovely war.",
					"Five shrines stand on the field. Hold them and your banner's gods bless you; hold the most at the week's end and your whole banner feasts the week after. Out there, the other banner can kill you. Nowhere else.",
					"Come back at level 20 and choose. The Waygate will take you there once you have.",
				},
				Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
			},
		},
	},
	ConcordQuartermaster = {
		Zone = "Sundered",
		Name = "Aristaios",
		Title = "Quartermaster of the Concord",
		Role = "Merchant",
		Position = v(-402, -36),
		Yaw = 90,
		Look = "Aristaios, a grey-bearded Athenian quartermaster in a gilded bronze cuirass over a sky-blue chiton, a crested helm under one arm and a wax tablet of accounts in the other hand.",
		Gender = "male",
		Figure = {
			Kind = "Figure", Skin = SKIN, Robe = rgb(90, 150, 220), Trim = rgb(240, 196, 92), Accent = rgb(255, 214, 120),
			Head = "Helm", Prop = "Spear",
		},
		Portrait = { Kind = "Npc", Id = "ConcordQuartermaster", Glyph = "★", Color = rgb(255, 206, 96) },
		Ambient = {
			"Marks for steel, steel for the sky. Step up.",
			"Every shrine we hold is one more ember back on Olympus.",
		},
		Dialog = {
			Root = {
				Lines = { "War Marks, soldier? The Concord pays its own." },
				Choices = {
					{ Id = "shop", Text = "Show me the Concord's armoury. (War Marks)", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "WarVendor" } },
					{ Id = "war", Text = "How goes the war?", Icon = "⚔", Action = { Kind = "OpenScreen", Screen = "War" } },
				},
			},
		},
	},
	PactQuartermaster = {
		Zone = "Sundered",
		Name = "Stygia",
		Title = "Quartermaster of the Pact",
		Role = "Merchant",
		Position = v(402, -36),
		Yaw = -90,
		Look = "Stygia, a gaunt underworld quartermistress in layered black-and-violet robes stitched with green asphodel, a ferryman's obol on a cord at her throat and a lantern of pale green soul-fire.",
		Gender = "female",
		Figure = {
			Kind = "Figure", Skin = rgb(206, 196, 214), Robe = rgb(40, 24, 60), Trim = rgb(110, 236, 160), Accent = rgb(184, 120, 255),
			Head = "Veil", Prop = "Lantern", Glow = true,
		},
		Portrait = { Kind = "Npc", Id = "PactQuartermaster", Glyph = "▼", Color = rgb(184, 120, 255) },
		Ambient = {
			"The dead keep their accounts. So do I.",
			"Bring me marks, and I will dress you in the dark.",
		},
		Dialog = {
			Root = {
				Lines = { "War Marks? The Pact remembers every coin." },
				Choices = {
					{ Id = "shop", Text = "Show me the Pact's armoury. (War Marks)", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "WarVendor" } },
					{ Id = "war", Text = "How goes the war?", Icon = "⚔", Action = { Kind = "OpenScreen", Screen = "War" } },
				},
			},
		},
	},
}

-- the pledge: a short side quest from Eris (QuestService objective type "Faction": a banner pledged)
Factions.Quests = {
	war_pledge = {
		Kind = "Side", Line = "The Sundering", Zone = "Outskirts", Order = 1, Level = 20, MinLevel = 20,
		Name = "Two Banners",
		Giver = "WarHerald", TurnIn = "WarHerald",
		Summary = "Eris says the gods are at war over the Sundered Fields, and every champion must choose: the Concord of Olympus or the Chthonic Pact.",
		Offer = {
			"Twenty winters old in power and still unsworn? Tsk. The war won't wait for you, champion.",
			"Above: the Concord of Olympus, sky and sun and the old hearth. Below: the Chthonic Pact, the dark that keeps what falls. Pledge to one. Then go to the Sundered Fields and make them regret the other.",
		},
		Progress = { "Well? The banners are right there. Pick one." },
		Complete = {
			"There it is: the look of someone with enemies. It suits you.",
			"The Waygate will take you to the Fields now. Your camp's quartermaster pays in War Marks. Spend them on something sharp.",
		},
		Steps = {
			{
				Text = "Pledge your banner",
				Objectives = {
					{ Type = "Faction", Text = "Pledge to the Concord or the Pact (talk to Eris)" },
				},
			},
		},
		Rewards = { XpPct = 0.35, Gold = 400, GoldScale = true },
	},
}

return table.freeze(Factions)
