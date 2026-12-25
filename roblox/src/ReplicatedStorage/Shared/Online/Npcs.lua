-- Pantheon Online NPCs (roblox/ONLINE.md "Overhaul: the Godforged" / Content): who stands where, how they look and
-- what they say. Pure data, shared: the server's NpcService spawns their anchors and runs their dialogs, the client's
-- NpcView (started by DialogUi) builds their figures, nameplates and ambient chatter from the same table.
--
--   Npcs.Defs[id] = {
--     Id, Zone (zone id), Name, Title, Role = "Oracle" | "Merchant" | "Stash" | "Quest" | "Bounty" | "Flavour",
--     Position = Vector3 (zone-local X/Z; Y ignored: NPCs stand on the zone's FloorY), Yaw (degrees; 0 faces +Z, the
--     camera side), Figure = { Kind = "Figure" | "Board", Skin, Robe, Trim, Accent, Head, Prop, Scale?, Glow? } (the
--     part-built stand-in NpcView draws while no generated avatar exists; wave 1-3 defs called this table Look;
--     Body = "<NpcKit id>" borrows another zone's toon body for an NPC without a kit, BodyTint = Color3 tints it),
--     Look = "<one vivid sentence: the costume, for the avatar generator>" and Gender = "male" | "female" (ONLINE.md
--     wave 4 NPC contract: the coordinator generates ReplicatedStorage.NpcAvatars.<NpcId> from them),
--     Portrait = { Kind = "Npc", Id, Glyph, Color } (IconKit kind / key, and the fallback glyph),
--     Ambient = { lines }? (said in a bubble now and then while a player is near; client only),
--     HiddenIf = Condition? (the NPC is gone for that hero: not drawn, can't be talked to),
--     Spawn = false? (main story escorts: NpcService places no anchor; StoryService moves its own),
--     Figure.Champion? (a champion id: NpcView draws that champion's toon body, Controllers/HeroBody),
--     Dialog = { Root = Node, [nodeId] = Node },
--   }
--   Node = {
--     Lines = { string | { Text, If = Condition } },   shown in order (typewriter), the choices after the last
--     First = { lines }?                               Root only: said instead of Lines the first time a hero meets them
--     Choices = { { Id, Text, If = Condition?, Goto = nodeId?, Action = Action?, Icon? } },
--     NoQuests = true?                                 Root only: don't list this NPC's quest offers / turn-ins
--     NoLeave = true?                                  don't append the "Farewell." choice
--   }
--   Condition = { Done = questId?, NotDone = questId?, Active = questId?, Ready = questId?, Flag = name?,
--                 NotFlag = name?, MinLevel = n? }   every field given must hold
--   Action = { Kind = "OpenScreen", Screen = "Abilities" } | { Kind = "Stash" } | { Kind = "Shop", Vendor = id }
--          | { Kind = "GiveQuest", Quest = id } | { Kind = "CompleteQuest", Quest = id } | { Kind = "SetFlag", Flag }
--          | { Kind = "Close" }
--   NpcService appends to Root, per hero: "[!] <quest>" offers (Quests whose Giver is this NPC), "[?] <quest>" turn-ins
--   (TurnIn), the active quest's Talk objectives with this NPC, and "Farewell.".
--
--   Npcs.InteractRange   studs the client offers F / click within; the server accepts up to ServerRange
--   Npcs.ForZone(zoneId) -> { def }   (in a stable order)
--   Npcs.RoleGlyph(role) -> string    nameplate fallback glyph per role

local Npcs = {}

Npcs.InteractRange = 10
Npcs.ServerRange = 15 -- a little slack for latency
Npcs.ShopRange = 22 -- a shop / stash stays usable while the player stays this close

local ROLE_GLYPHS = {
	Oracle = "◆", Merchant = "⚖", Stash = "▣", Quest = "!", Bounty = "✎", Flavour = "❖",
}
function Npcs.RoleGlyph(role: any): string
	return ROLE_GLYPHS[role] or "❖"
end

local function v(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end
local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local SKIN_DARK = rgb(150, 100, 66)
local SKIN_MID = rgb(186, 132, 88)
local SKIN_WARM = rgb(204, 150, 104)

local defs = {}

----------------------------------------------------------------------------------------------------
-- Helios' Rest (Sunscorched Outskirts town; walls x -460..-260, z 160..340; waypoint plaza at (-300, 250))
----------------------------------------------------------------------------------------------------

defs.Oracle = {
	Zone = "Outskirts",
	Name = "Ithra",
	Title = "Oracle of the Ember",
	Role = "Oracle",
	Position = v(-300, 195),
	Yaw = 0,
	Look = "Ithra, a serene Egyptian oracle in flowing white linen robes with gold-embroidered hems, a sheer veil over her braided black hair, a golden sun-disc circlet and a tall staff crowned with a glowing sun.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(236, 228, 210), Trim = rgb(214, 162, 52), Accent = rgb(255, 196, 92),
		Head = "Veil", Prop = "SunStaff", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Oracle", Glyph = "◆", Color = rgb(255, 196, 92) },
	Ambient = {
		"The light remembers every hand that touched it.",
		"Sit, champion. The sun is patient. I am not.",
		"I see more with these eyes closed than the Watch sees with theirs open.",
	},
	Dialog = {
		Root = {
			First = {
				"So. The ember spat out another one.",
				"Don't look so lost, ember-born. The ashes poured you into that shape the same way bronze is poured into a mould: hot, and in a hurry.",
				"I am Ithra. I read the light, and I keep the echoes of what the gods once did. Come to me when you want to learn more of them.",
			},
			Lines = {
				{ Text = "The light around you is brighter today. Good.", If = { Done = "os_waking" } },
				{ Text = "You found your feet, at least. The rest will follow.", If = { NotDone = "os_waking" } },
				"What do you seek from the ember?",
			},
			Choices = {
				{ Id = "abilities", Text = "Show me the echoes. (Abilities)", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Abilities" } },
				-- patron gods (ONLINE.md "Patrons"; PatronService keeps the flag in step with the current class)
				{ Id = "patron", Text = "Pledge to a patron god.", Icon = "★", If = { MinLevel = 25, NotFlag = "patron_pledged" }, Action = { Kind = "OpenScreen", Screen = "Patron" } },
				{ Id = "patron_change", Text = "Change patron.", Icon = "★", If = { MinLevel = 25, Flag = "patron_pledged" }, Action = { Kind = "OpenScreen", Screen = "Patron" } },
				{ Id = "patrons", Text = "Who are the patron gods?", Goto = "patrons" },
				{ Id = "vessel", Text = "What is a Vessel?", Goto = "vessel" },
				{ Id = "ember", Text = "Tell me about the ember.", Goto = "ember", If = { Done = "os_bottled_light" } },
			},
		},
		vessel = {
			Lines = {
				"A Vessel is a champion's shape: the body a god once wore into battle, left behind when they climbed out of it.",
				"You wear one now, but a shape is only clothing: change it at the shrine whenever you like (your Appearance).",
				"What you ARE is your calling: Guardian, Slayer, Shadow, Arcanist or Oracle. That decides how you fight.",
				"Every ability you echo is a memory. Rank it up and it remembers harder.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		patrons = {
			Lines = {
				"The champions whose echoes you carry were gods once. Some still listen, if you are strong enough to be heard.",
				"Reach your twenty-fifth trial of strength and pledge yourself to one god of your calling. Their gift becomes yours, their echoes answer you faster and harder.",
				"And when you unleash your greatest power, you will wear their shape for a few breaths. Try not to enjoy it too much.",
				"A pledge can be broken here, at the shrine. The gods want gold for their hurt feelings.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		ember = {
			Lines = {
				"Khepri rolls the sun through the underworld every night and pushes it out again at dawn. The Necropolis is the door he uses.",
				"The priests kept a coal of that sun in the gate: the Dawn-Ember. While it burned, the dead slept.",
				"Someone has been carrying it away a jar at a time. Light does not leave on its own, champion.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Merchant = {
	Zone = "Outskirts",
	Name = "Djedi",
	Title = "Caravan Master",
	Role = "Merchant",
	Position = v(-335, 287),
	Yaw = 0,
	Look = "Djedi, a portly Egyptian caravan master in a deep blue kaftan with gold trim, a wound cream turban with an amber jewel, a coin purse and brass scales hanging from his sash.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_DARK, Robe = rgb(38, 72, 168), Trim = rgb(214, 162, 52), Accent = rgb(240, 196, 92),
		Head = "Turban", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Merchant", Glyph = "⚖", Color = rgb(240, 196, 92) },
	Ambient = {
		"Bronze! Linen! Blades that have only killed a little!",
		"Everything has a price. Most things have two.",
		"Feeling lucky, champion? The sealed crates never lie... much.",
	},
	Dialog = {
		Root = {
			First = {
				"Ah! A fresh face, and freshly forged by the look of it. Djedi, master of the last caravan that still dares this road.",
				"I buy what you drag out of the dunes, and I sell what keeps you alive out there. Fair prices. Mostly fair.",
			},
			Lines = {
				"Back again! Your purse looks heavy. Let me fix that.",
			},
			Choices = {
				{ Id = "shop", Text = "Show me your wares.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } },
				{ Id = "gamble", Text = "What's in the sealed crates?", Goto = "gamble" },
				{ Id = "road", Text = "How is the road?", Goto = "road" },
			},
		},
		gamble = {
			Lines = {
				"Sealed crates from the Necropolis digs. Pick a kind, pay the seal, and whatever's inside is yours.",
				"Nothing ordinary ever comes out of one. Sometimes something wonderful does.",
			},
			Choices = { { Id = "shop", Text = "Let me see them.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } } },
		},
		road = {
			Lines = {
				{ Text = "Jackals on the ravine trail, walking corpses on the causeway. Business has never been worse. Or better.", If = { NotDone = "os_necropolis" } },
				{ Text = "Quieter since you went below. The caravans from the east will come again. Then I'll need a bigger tent.", If = { Done = "os_necropolis" } },
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

-- The Agora Exchange (ONLINE.md "The Agora Exchange"): the player market's broker, between the market stalls. Opens the
-- Exchange (OpenScreen "Exchange": Controllers/Online/ExchangeUi); the Exchange also opens anywhere inside a town.
defs.AgoraBroker = {
	Zone = "Outskirts",
	Name = "Philon",
	Title = "Broker of the Agora",
	Role = "Merchant",
	Position = v(-316, 288),
	Yaw = 0,
	Look = "Philon, a lean Greek market broker in a crisp white chiton with a purple-and-gold border, a wax tablet and stylus in one hand, a heavy bronze seal ring and a coin pouch on a cord around his neck.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Body = "Kallias", BodyTint = rgb(250, 244, 236), Skin = SKIN_MID, Robe = rgb(232, 226, 210), Trim = rgb(110, 50, 140), Accent = rgb(240, 196, 92),
		Head = "Bald", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "AgoraBroker", Glyph = "◆", Color = rgb(240, 196, 92) },
	Ambient = {
		"Buy low, sell high, and pay the Agora its twentieth!",
		"Every hero in the land, one market. Name your price.",
		"Sealed, stamped, escrowed. Nobody cheats in my Agora.",
	},
	Dialog = {
		Root = {
			First = {
				"Welcome to the Agora, champion. Philon, broker of the Exchange. Every hero in every city trades through my tablets.",
				"List what you don't need, buy what you do. I hold the goods until the gold is paid, so nobody walks off with either.",
			},
			Lines = {
				"The Exchange is open. What will it be?",
			},
			Choices = {
				{ Id = "exchange", Text = "Open the Exchange.", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Exchange" } },
				{ Id = "rules", Text = "How does the Exchange work?", Goto = "rules" },
			},
		},
		rules = {
			Lines = {
				"You set a buyout price and a duration: twelve hours, a day, or two. I take a small deposit up front; you get it back when the goods sell.",
				"When they sell, the Agora keeps a twentieth of the price. The rest waits in your mailbox, here or with any broker, in any town.",
				"If nobody buys before the time runs out, or you take it down yourself, the goods come back to your mailbox and I keep the deposit.",
				"Some things can't be sold at all: what the gods hand you for a quest, raid armour, Mythic relics. Those are bound to you.",
			},
			Choices = {
				{ Id = "exchange", Text = "Open the Exchange.", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Exchange" } },
				{ Id = "back", Text = "Something else.", Goto = "Root" },
			},
		},
	},
}

defs.StashKeeper = {
	Zone = "Outskirts",
	Name = "Old Menna",
	Title = "Keeper of the Vaults",
	Role = "Stash",
	Position = v(-331, 216),
	Yaw = 20,
	Look = "Old Menna, a stooped elderly Egyptian vault-keeper in a brown hooded linen robe, a heavy ring of bronze keys at her belt and a small oil lantern glowing in her hand.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_WARM, Robe = rgb(110, 80, 56), Trim = rgb(70, 52, 36), Accent = rgb(255, 170, 70),
		Head = "Hood", Prop = "Lantern", Scale = 0.94,
	},
	Portrait = { Kind = "Npc", Id = "StashKeeper", Glyph = "▣", Color = rgb(255, 170, 70) },
	Ambient = {
		"Every chest has a name. Every name has a chest.",
		"Nothing gets lost in my vaults. Things get found in them.",
	},
	Dialog = {
		Root = {
			First = {
				"Mm. Godforged. You lot always have too much and nowhere to put it.",
				"The vault under the shrine was dug for Helios' own harness. Now it holds your spare boots. Such is history.",
			},
			Lines = { "Here to put something away, or to take something out?" },
			Choices = {
				{ Id = "stash", Text = "Open my vault.", Icon = "▣", Action = { Kind = "Stash" } },
				{ Id = "helios", Text = "Helios rested here?", Goto = "helios" },
			},
		},
		helios = {
			Lines = {
				"Once a year, they say, he stopped his chariot at this spring to water the horses. The spring has run warm ever since.",
				"It has been running colder, lately. Don't tell Tamit I said so.",
			},
			Choices = { { Id = "stash", Text = "Open my vault.", Icon = "▣", Action = { Kind = "Stash" } } },
		},
	},
}

-- The Forge (ONLINE.md "Section 3"): reroll, upgrade, craft and transmog (CraftService / CraftUi, OpenScreen "Craft")
defs.Forgemaster = {
	Zone = "Outskirts",
	Name = "Hephaestia",
	Title = "Forgemaster",
	Role = "Merchant",
	Position = v(-354, 272),
	Yaw = 0,
	Look = "Hephaestia, a broad-shouldered Greek smith-priestess in a soot-stained leather apron over a red chiton, bronze vambraces, a braided copper crown of hair and a heavy forge hammer resting on her shoulder.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Body = "Ulfhild", BodyTint = rgb(255, 236, 222), Skin = SKIN_MID, Robe = rgb(150, 52, 40), Trim = rgb(96, 66, 44), Accent = rgb(255, 138, 30),
		Head = "Wrap", Prop = "WoodSword",
	},
	Portrait = { Kind = "Npc", Id = "Forgemaster", Glyph = "⚔", Color = rgb(255, 138, 30) },
	Ambient = {
		"Bring me your broken things. I'll break them better.",
		"Every blade remembers the fire. Most of them want back in.",
		"Shards, embers, dust: nothing a champion drops is ever truly scrap.",
	},
	Dialog = {
		Root = {
			First = {
				"Another Godforged. Good. My last customer melted.",
				"I'm Hephaestia. Salvage what you don't need and bring me the shards: I can reforge a single virtue on any piece, temper it to your strength, or hammer out something new.",
				"And whatever you've worn once, I can make anything else look like it. Vanity is the oldest craft.",
			},
			Lines = { "The fire's hot. What are we making?" },
			Choices = {
				{ Id = "forge", Text = "Open the Forge.", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Craft" } },
				{ Id = "shards", Text = "Where do shards come from?", Goto = "shards" },
				{ Id = "sets", Text = "Tell me about the sets.", Goto = "sets" },
			},
		},
		shards = {
			Lines = {
				"Salvage anything in your bag (right-click it). Plain gear gives Arcane Dust, rares give Veiled Shards, and the legends give up their Godforged Embers.",
				"Rerolling a virtue binds the piece to that virtue. Every reroll after costs more. The fire is patient; your purse isn't.",
			},
			Choices = { { Id = "forge", Text = "Let's forge.", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Craft" } } },
		},
		sets = {
			Lines = {
				"The old orders forged their harness in sets: the Dunewarden's Regalia, the Emberfist, the Nightveil, the Starwoven, the Dawnmantle. And Hermes' wayfarer kit, for the restless.",
				"Wear two pieces and they hum. Wear four and they sing. Bosses and elites still carry them; or bring me enough embers and I'll forge you one.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Nebet = {
	Zone = "Outskirts",
	Name = "Captain Nebet",
	Title = "Sunward Watch",
	Role = "Quest",
	Position = v(-278, 242),
	Yaw = -70,
	Look = "Captain Nebet, a tall, battle-scarred Egyptian guard captain in a red linen kilt and bronze scale cuirass, a crested bronze helm, a long spear and a round hide shield.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_DARK, Robe = rgb(150, 52, 40), Trim = rgb(122, 86, 44), Accent = rgb(214, 162, 52),
		Head = "Helm", Prop = "Spear", Scale = 1.06,
	},
	Portrait = { Kind = "Npc", Id = "Nebet", Glyph = "⚔", Color = rgb(214, 162, 52) },
	Ambient = {
		"Eyes on the dunes, Watch. They don't sleep and neither do we.",
		"Twelve spears on this wall. There were forty.",
	},
	Dialog = {
		Root = {
			First = {
				"Stand straight when the Watch speaks to you. ...Huh. You're one of the Godforged. The Oracle said the ember was stirring.",
				"Captain Nebet, Sunward Watch. What's left of it. Helios' Rest is the last lit place between the dunes and the Necropolis, and I mean to keep it lit.",
			},
			Lines = {
				{ Text = "Godforged. Good. I have work, and too few hands for it.", If = { NotDone = "os_necropolis" } },
				{ Text = "The gate is quiet. First time in a year I've slept past dawn. ...Which still comes late.", If = { Done = "os_necropolis" } },
			},
			Choices = {
				{ Id = "watch", Text = "What happened to the Watch?", Goto = "watch" },
				{ Id = "sefu", Text = "About your brother...", Goto = "sefu", If = { Done = "os_jackal_tithe" } },
			},
		},
		watch = {
			Lines = {
				"The dead started walking out of the Necropolis a season ago. First the jackals, then the priests, then the hounds.",
				"We held the causeway for a month. Then the priests stopped dying properly. I sent my brother Sefu to scout the ravine trail. He hasn't come back.",
			},
			Choices = { { Id = "back", Text = "I'll help.", Goto = "Root" } },
		},
		sefu = {
			Lines = {
				"His journal is all I have. He was always writing. Notes on jackal tracks, the colour of the sky, what he'd cook when he got home.",
				"The last page says 'the pilgrim with ash on his hands'. I've read it a hundred times. I still don't know what he meant.",
			},
			Choices = { { Id = "back", Text = "We'll find out.", Goto = "Root" } },
		},
	},
}

defs.BountyBoard = {
	Zone = "Outskirts",
	Name = "Bounty Board",
	Title = "Notices of the Watch",
	Role = "Bounty",
	Position = v(-282, 206),
	Yaw = 0,
	Look = "A weathered wooden notice board on two posts, its planks sun-bleached and nailed with curling papyrus bounty notices under a little palm-thatch roof.",
	Figure = { Kind = "Board", Robe = rgb(120, 86, 52), Trim = rgb(96, 66, 40), Accent = rgb(236, 224, 200) },
	Portrait = { Kind = "Npc", Id = "BountyBoard", Glyph = "✎", Color = rgb(236, 224, 200) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of the Sunward Watch. Fresh ones are nailed up at every sunrise (UTC).",
				"Bounties paid on return, to the board. -- Capt. Nebet",
			},
			-- today's bounties (Quests with Giver = "BountyBoard") are listed by NpcService like any quest offer
			Choices = {},
		},
	},
}

defs.Tamit = {
	Zone = "Outskirts",
	Name = "Tamit",
	Title = "Water-Bearer",
	Role = "Flavour",
	Position = v(-362, 230),
	Yaw = -30,
	Look = "Tamit, a cheerful young Egyptian water-bearer in a teal linen dress with a cream shawl, her hair wrapped in a turquoise headscarf, balancing a clay water jar on her shoulder.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_WARM, Robe = rgb(64, 150, 160), Trim = rgb(236, 228, 210), Accent = rgb(120, 210, 230),
		Head = "Wrap", Prop = "Jar", Scale = 0.95,
	},
	Portrait = { Kind = "Npc", Id = "Tamit", Glyph = "≈", Color = rgb(120, 210, 230) },
	Ambient = {
		"Cool water! Last cool water this side of the dunes!",
		"The spring tastes of salt again. It never used to.",
		"Drink, champion. Fighting dry is fighting twice.",
	},
	Dialog = {
		Root = {
			First = {
				"Oh! You startled me. You've the look of the ember about you. Thirsty? Everyone's thirsty.",
			},
			Lines = {
				{ Text = "The spring is sweet again! Well. Sweeter.", If = { Done = "os_salt_wells" } },
				{ Text = "The wells out east are crusting over with salt. Salt doesn't grow, champion. Something brings it.", If = { NotDone = "os_salt_wells" } },
			},
			Choices = {},
		},
	},
}

defs.Ibi = {
	Zone = "Outskirts",
	Name = "Ibi",
	Title = "Caravan Urchin",
	Role = "Flavour",
	Position = v(-392, 302),
	Yaw = 15,
	Look = "Ibi, a scrappy little Egyptian boy in a dusty sand-coloured tunic with a red sash, a too-big leather cap and a wooden toy sword held high.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(196, 170, 130), Trim = rgb(150, 52, 40), Accent = rgb(255, 214, 120),
		Head = "Cap", Prop = "WoodSword", Scale = 0.68,
	},
	Portrait = { Kind = "Npc", Id = "Ibi", Glyph = "☆", Color = rgb(255, 214, 120) },
	Ambient = {
		"Hyah! Take that, jackal! And that!",
		"When I'm Godforged I'm going to have a flaming sword. Two flaming swords.",
		"Did you really come out of the ember? Did it hurt?",
	},
	Dialog = {
		Root = {
			Lines = {
				{ Text = "Are you a real Godforged? Show me something! Do the thing where you glow!", If = { NotDone = "os_jackal_tithe" } },
				{ Text = "Everyone says you beat the jackals! Did you bring me a tooth? A small tooth?", If = { Done = "os_jackal_tithe" } },
				{ Text = "Brother Sennu ran off in the night. He never even said goodbye. He always smelled like smoke.", If = { Flag = "SennuFled" } },
			},
			Choices = {},
		},
	},
}

defs.Sennu = {
	Zone = "Outskirts",
	Name = "Brother Sennu",
	Title = "Pilgrim of the Dawn",
	Role = "Flavour",
	Position = v(-321, 197),
	Yaw = 25,
	HiddenIf = { Flag = "SennuFled" },
	Look = "Brother Sennu, a gentle bald Egyptian pilgrim in pale undyed linen robes and a dark rope belt, a smudge of ash on his brow, swinging a smoking bronze censer.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_WARM, Robe = rgb(214, 196, 160), Trim = rgb(60, 52, 48), Accent = rgb(255, 138, 40),
		Head = "Bald", Prop = "Censer",
	},
	Portrait = { Kind = "Npc", Id = "Sennu", Glyph = "☼", Color = rgb(255, 138, 40) },
	Ambient = {
		"Praise the dawn that comes. Praise the dawn that stays.",
		"Every sunrise is a gift. Imagine one that never set.",
		"Peace, traveller. Peace, and light.",
	},
	Dialog = {
		Root = {
			Lines = {
				"Peace, Godforged. I walk from shrine to shrine, praying for the dawn. It has been coming later every morning. Have you noticed?",
			},
			Choices = {
				{ Id = "pray", Text = "Who do you pray to?", Goto = "pray" },
			},
		},
		pray = {
			Lines = {
				"To the dawn itself. To She Who Rises. The old priests prayed to the sun that sets; I pray to the one that would not.",
				"Forgive me. My hands are always dirty from the censer.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Out in the zone
----------------------------------------------------------------------------------------------------

defs.Merit = {
	Zone = "Outskirts",
	Name = "Merit",
	Title = "The Last Scribe",
	Role = "Quest",
	Position = v(-38, 28),
	Yaw = -40,
	Look = "Merit, an ink-stained Egyptian scribe in a white linen robe with blue trim, a striped blue-and-gold nemes headdress, a reed pen behind her ear and a papyrus scroll under her arm.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(236, 228, 210), Trim = rgb(38, 72, 168), Accent = rgb(90, 140, 255),
		Head = "Nemes", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "Merit", Glyph = "✒", Color = rgb(90, 140, 255) },
	Ambient = {
		"Thirty-one scribes went into the Necropolis. One came out. I write that down every morning so I don't forget it.",
		"Ink, reed, papyrus. Ink, reed, papyrus.",
	},
	Dialog = {
		Root = {
			First = {
				"Stop! Don't step on the -- oh. You're not a corpse. Forgive me, it's hard to tell from a distance these days.",
				"Merit, scribe of the Necropolis. Last scribe of the Necropolis, as of this season. I'm writing it all down, before there's no one left to read it.",
			},
			Lines = {
				"The sphinx keeps watch and I keep records. Between us, nothing gets past. Almost nothing.",
			},
			Choices = {
				{ Id = "necropolis", Text = "What happened in the Necropolis?", Goto = "necropolis" },
			},
		},
		necropolis = {
			Lines = {
				"We were cataloguing the lower tombs when the gate's light started to dim. The high priest said it was nothing. Then the high priest got up off his slab.",
				"I ran. I'm not ashamed of it. Someone has to write the ending.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

----------------------------------------------------------------------------------------------------
-- The Last Well (the Gilded Reach's caravanserai, Outskirts east; wave 5 ladder: levels 10-15; waypoint plaza at
-- (760, 20), the pool at (802, 56))
----------------------------------------------------------------------------------------------------

defs.Paneb = {
	Zone = "Outskirts",
	Name = "Paneb",
	Title = "Master of the Last Well",
	Role = "Quest",
	Position = v(736, 16),
	Yaw = 20,
	Look = "Paneb, a weathered, broad-shouldered Egyptian caravan master with a grey-streaked beard, a sun-faded ochre kaftan over a leather jerkin, a striped red-and-sand headcloth, a brass compass on a cord and a long caravan staff.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_DARK, Robe = rgb(196, 132, 64), Trim = rgb(150, 52, 40), Accent = rgb(236, 200, 120),
		Head = "Wrap", Prop = "Spear",
	},
	Portrait = { Kind = "Npc", Id = "Paneb", Glyph = "P", Color = rgb(236, 200, 120) },
	Ambient = {
		"Water the camels first. Then the guards. Then the merchants, if there's any left.",
		"Last well before the mountains. Last shade, last gossip, last honest price.",
		"The sun comes up over that pass before it reaches anywhere else. Lately it comes up wrong.",
	},
	Dialog = {
		Root = {
			First = {
				"A Godforged, at my well? The Oracle's runner said you'd come. She also said you'd be taller.",
				"Paneb. I keep the Last Well: the last water between the Necropolis and the Lantern Road. Every caravan east stops here, and so does every thief.",
			},
			Lines = {
				{ Text = "The Reach is restless. Scarabs on the dunes, jars that bite, golems pacing the dials. Somebody stirred it all up.", If = { NotDone = "os_sunrise_pass" } },
				{ Text = "The caravans are moving again. The pass is open, and the sun comes up where it should. Mostly.", If = { Done = "os_sunrise_pass" } },
			},
			Choices = {
				{ Id = "reach", Text = "What is the Gilded Reach?", Goto = "reach" },
			},
		},
		reach = {
			Lines = {
				"Old kings buried their gold out here, far from the Necropolis priests. A god of wealth watched over it, they say. Plutus, the Greeks call him.",
				"The tombs were robbed a thousand years ago. The gold never really left. It just sank into the sand and waited.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Hetepi = {
	Zone = "Outskirts",
	Name = "Hetepi",
	Title = "Retired Tomb-Robber",
	Role = "Quest",
	Position = v(716, 44),
	Yaw = 40,
	Look = "Hetepi, a wiry middle-aged Egyptian woman with sharp eyes and a crooked grin, in a patched dusty-green tunic and dark sash, a black headscarf, a coil of rope over her shoulder and a crowbar tucked in her belt.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(96, 120, 84), Trim = rgb(40, 36, 34), Accent = rgb(214, 170, 90),
		Head = "Veil", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Hetepi", Glyph = "H", Color = rgb(214, 170, 90) },
	Ambient = {
		"Retired. Completely retired. Don't look at the crowbar.",
		"Every jar out there is either full of gold or full of teeth. Took me twenty years to tell them apart.",
		"My old crew went into the cache. The jackals came out.",
	},
	Dialog = {
		Root = {
			First = {
				"Oh, a Godforged. Do the gods know you're out here? Mine stopped listening years ago. Something to do with all the tombs.",
			},
			Lines = {
				"I don't rob tombs anymore. I consult.",
			},
			Choices = {
				{ Id = "crew", Text = "What happened to your crew?", Goto = "crew" },
			},
		},
		crew = {
			Lines = {
				"A pilgrim came through with jars of light. Paid us in more gold than the cache ever held, to keep his jars safe in our storerooms.",
				"Next morning the storeroom jars had teeth. The jackals of the old tombs smelled the light and came for it. I was on watch at the well. Lucky me.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.WellBoard = {
	Zone = "Outskirts",
	Name = "Bounty Board",
	Title = "Notices of the Last Well",
	Role = "Bounty",
	Position = v(782, -8),
	Yaw = 0,
	Look = "A sun-bleached caravan notice board made from an old cart's side, on two cedar posts under a striped awning, pinned with papyrus notices and a string of brass caravan bells.",
	Figure = { Kind = "Board", Robe = rgb(150, 110, 70), Trim = rgb(150, 52, 40), Accent = rgb(236, 224, 200) },
	Portrait = { Kind = "Npc", Id = "WellBoard", Glyph = "!", Color = rgb(236, 224, 200) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of the Last Well. Fresh ones are pinned up at every sunrise (UTC).",
				"Bounties paid on return, to the board. Water extra. -- Paneb",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Kagerō Rest (The Lantern Road, Yomi; walls x -460..-280, z -50..130; waypoint plaza at (-370, 40))
-- (wave 4, builder D: Chapter II and the Lantern Road's side questlines)
----------------------------------------------------------------------------------------------------

local SKIN_FAIR = rgb(232, 196, 160)
local SKIN_TAN = rgb(204, 160, 118)
local SHADE_SKIN = rgb(196, 210, 214) -- the pale dead of Asphodel

defs.Hoshiko = {
	Zone = "Yomi",
	Name = "Hoshiko",
	Title = "Kannushi of Kagerō Shrine",
	Role = "Quest",
	Position = v(-370, -6),
	Yaw = 0,
	Look = "Hoshiko, a calm young Japanese shrine priestess in a crisp white kosode and flowing vermilion hakama, a white paper-tasselled hairband over her long black hair, holding a gohei wand of zigzag paper streamers.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(240, 236, 228), Trim = rgb(196, 44, 40), Accent = rgb(255, 214, 140),
		Head = "Veil", Prop = "Scroll", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Hoshiko", Glyph = "H", Color = rgb(230, 70, 60) },
	Ambient = {
		"Every lantern on the road is a soul finding its way. Count them with me.",
		"The kami are restless tonight. So am I.",
		"Ring the bell before you pray, Godforged. The gods here are a little deaf.",
	},
	Dialog = {
		Root = {
			First = {
				"A Godforged, out of the west, smelling of desert sun. The lanterns flickered when you crossed the torii.",
				"I am Hoshiko, keeper of Kagerō Shrine. This town is the last warm hearth on the road the dead walk.",
			},
			Lines = {
				{ Text = "The road is darker every night. Someone is snuffing the lanterns, and the dead are losing their way.", If = { NotDone = "yo_shuten" } },
				{ Text = "The lanterns burn steady again. You did that. The dead will not forget it, even if the living do.", If = { Done = "yo_shuten" } },
			},
			Choices = {
				{ Id = "road", Text = "What is the Lantern Road?", Goto = "road" },
				{ Id = "yomi", Text = "Where does the road lead?", Goto = "yomi" },
			},
		},
		road = {
			Lines = {
				"When someone dies far from home, their family lights a lantern. The light walks the road to Yomi so the soul can follow it.",
				"A thousand lanterns, a thousand souls. When one goes out, a ghost wanders. When many go out, the graves open.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		yomi = {
			Lines = {
				"North, through the pass, past the Yomi Shrine. Izanami's country. The living go there only once, and they do not come back.",
				"Mostly. You Godforged seem to make a habit of it.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Tetsuo = {
	Zone = "Yomi",
	Name = "Tetsuo",
	Title = "Captain of the Lantern Watch",
	Role = "Quest",
	Position = v(-296, 26),
	Yaw = -60,
	Look = "Tetsuo, a weathered Japanese rōnin captain in a faded indigo kimono under dented black lacquered shoulder armour, a frayed straw hat hanging at his back, a katana and a paper lantern on a pole at his hip.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_TAN, Robe = rgb(46, 56, 96), Trim = rgb(36, 32, 34), Accent = rgb(255, 170, 80),
		Head = "Helm", Prop = "Spear", Scale = 1.05,
	},
	Portrait = { Kind = "Npc", Id = "Tetsuo", Glyph = "T", Color = rgb(120, 140, 220) },
	Ambient = {
		"Three men on the watch. There were thirty. The road eats them.",
		"Keep your blade dry and your lantern lit.",
		"Tengu again. I can hear them laughing in the crags.",
	},
	Dialog = {
		Root = {
			First = {
				"Halt. ...You walk like a soldier and glow like a shrine. The priestess said a Godforged was coming.",
				"Tetsuo. I had a lord once. Now I have a road, a lantern and too many ghosts.",
			},
			Lines = {
				{ Text = "The Watch could use a sword that doesn't tire. Talk to me when Hoshiko has finished with you.", If = { NotDone = "yo_snuffed_lanterns" } },
				{ Text = "You're the only one on this road I don't have to worry about. Don't make me start.", If = { Done = "yo_snuffed_lanterns" } },
			},
			Choices = {
				{ Id = "lord", Text = "What happened to your lord?", Goto = "lord" },
			},
		},
		lord = {
			Lines = {
				"He drank a cup of sake from a stranger with ash on his hands. He laughed for three days. Then he walked north, toward the oni, and never stopped.",
				"I've been guarding this road ever since. Waiting for that stranger to come back.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Ume = {
	Zone = "Yomi",
	Name = "Granny Ume",
	Title = "Lantern-Keeper",
	Role = "Quest",
	Position = v(-352, 110),
	Yaw = 20,
	Look = "Granny Ume, a tiny bent old Japanese woman in a patched brown hanten jacket over a grey kimono, a white tenugui cloth tied over her hair, carrying a long bamboo lighting pole with a glowing wick.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(110, 84, 64), Trim = rgb(128, 126, 120), Accent = rgb(255, 180, 90),
		Head = "Wrap", Prop = "Lantern", Scale = 0.86,
	},
	Portrait = { Kind = "Npc", Id = "Ume", Glyph = "U", Color = rgb(255, 180, 90) },
	Ambient = {
		"Sixty years I've lit these lanterns. My knees remember every one.",
		"Hmph. Another one out. Who blows out a dead man's light?",
		"Light, then bow. Always in that order, young one.",
	},
	Dialog = {
		Root = {
			First = {
				"Eh? Speak up, I'm old. ...A Godforged! My, you're taller than the last one. He was a fox, mind you.",
				"I'm Ume. I keep the lanterns. Somebody has to, and the young ones all want to be samurai.",
			},
			Lines = {
				"The wicks don't trim themselves, you know.",
			},
			Choices = {
				{ Id = "fox", Text = "The last Godforged was a fox?", Goto = "fox" },
			},
		},
		fox = {
			Lines = {
				"A kitsune girl, nine tails and no manners. She stole my good wick-scissors and left a gold leaf in their place.",
				"The leaf turned back into a maple leaf by morning. I still have it. It's the best gift I ever got.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Sayo = {
	Zone = "Yomi",
	Name = "Sayo",
	Title = "Weaver",
	Role = "Quest",
	Position = v(-412, 70),
	Yaw = 30,
	Look = "Sayo, a worried young Japanese weaver in a sky-blue kasuri-patterned kimono with an indigo obi and rolled-up sleeves, hair pinned up with a wooden comb, a spool of silver thread in her hands.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(110, 156, 210), Trim = rgb(40, 52, 110), Accent = rgb(220, 226, 240),
		Head = "Wrap", Prop = "Scroll", Scale = 0.95,
	},
	Portrait = { Kind = "Npc", Id = "Sayo", Glyph = "S", Color = rgb(140, 190, 240) },
	Ambient = {
		"Mio, if you can hear me, come home. I won't be cross. Much.",
		"Over, under, through. Over, under, through.",
	},
	Dialog = {
		Root = {
			Lines = {
				{ Text = "Have you seen a little girl? Red ribbon, muddy knees, asks too many questions? She's been gone since dusk.", If = { NotFlag = "MioFound" } },
				{ Text = "She's home. She's home and she's grounded until she's forty. Thank you, Godforged.", If = { Flag = "MioFound" } },
			},
			Choices = {
				{ Id = "silk", Text = "What do you weave?", Goto = "silk" },
			},
		},
		silk = {
			Lines = {
				"Lantern paper, mostly. Silk for the shrine. My mother wove a sash for the Emperor once, or so she told everyone.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Mio = {
	Zone = "Yomi",
	Name = "Mio",
	Title = "Weaver's Daughter",
	Role = "Flavour",
	Position = v(-420, 60),
	Yaw = 40,
	HiddenIf = { NotFlag = "MioFound" },
	Look = "Mio, a small Japanese girl of seven in a red-and-white yukata with a muddy hem, a big red ribbon in her bobbed hair and a white silk thread still tangled round her wrist.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(214, 70, 64), Trim = rgb(240, 234, 226), Accent = rgb(255, 120, 120),
		Head = "Cap", Scale = 0.62,
	},
	Portrait = { Kind = "Npc", Id = "Mio", Glyph = "M", Color = rgb(255, 120, 120) },
	Ambient = {
		"The spider lady had such pretty lights. ...I'm not allowed to talk about the spider lady.",
		"When I grow up I'm going to be a Godforged too. A Godforged weaver.",
	},
	Dialog = {
		Root = {
			Lines = {
				"You found me! Mama says I have to say thank you properly. Thank you properly.",
				"Next time I follow a pretty light I'm bringing you.",
			},
			Choices = {},
		},
	},
}

defs.Gonbei = {
	Zone = "Yomi",
	Name = "Gonbei",
	Title = "Sake Brewer",
	Role = "Quest",
	Position = v(-326, 76),
	Yaw = -20,
	Look = "Gonbei, a round, red-cheeked Japanese sake brewer in a navy happi coat with a big white brewery crest, a twisted hachimaki headband, straw sandals and a wooden sake cup tucked in his sash.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_TAN, Robe = rgb(36, 48, 92), Trim = rgb(236, 230, 214), Accent = rgb(226, 186, 120),
		Head = "Wrap", Prop = "Jar", Scale = 1.04,
	},
	Portrait = { Kind = "Npc", Id = "Gonbei", Glyph = "G", Color = rgb(226, 186, 120) },
	Ambient = {
		"Sake for the living, sake for the dead! Living pay double.",
		"My cucumbers! Kappa, every one of them, the green little thieves.",
		"Never trust a man who doesn't drink. Never trust a man who drinks MY sake for free.",
	},
	Dialog = {
		Root = {
			First = {
				"Ho! Godforged! Come, come, have a cup. First one's free. Second one's also free if you kill a kappa for me.",
			},
			Lines = {
				{ Text = "The kappa have been raiding my cucumber patch again. I'm a brewer, not a warrior!", If = { NotDone = "yo_side_kappa_3" } },
				{ Text = "Peace with the kappa! Who'd have thought. They're terrible at cards, mind you.", If = { Done = "yo_side_kappa_3" } },
			},
			Choices = {
				{ Id = "sake", Text = "Tell me about your sake.", Goto = "sake" },
			},
		},
		sake = {
			Lines = {
				"Mountain rice, stream water, and a little prayer at the shrine. Good sake tastes like the first snow.",
				"There's a new brew going round the oni, though. Glows in the cup. Whoever's making it isn't using rice.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.YomiBoard = {
	Zone = "Yomi",
	Name = "Bounty Board",
	Title = "Notices of the Lantern Watch",
	Role = "Bounty",
	Position = v(-344, 56),
	Yaw = 0,
	Look = "A dark cedar notice board under a small curved shingle roof, hung with paper ofuda charms and brush-written wanted notices fluttering in the mountain wind.",
	Figure = { Kind = "Board", Robe = rgb(70, 52, 40), Trim = rgb(150, 40, 36), Accent = rgb(238, 230, 210) },
	Portrait = { Kind = "Npc", Id = "YomiBoard", Glyph = "!", Color = rgb(238, 230, 210) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of the Lantern Watch, brushed fresh at every sunrise (UTC).",
				"Bounties paid on return, to the board. -- Tetsuo, Captain",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Out on the Lantern Road
----------------------------------------------------------------------------------------------------

defs.Jokai = {
	Zone = "Yomi",
	Name = "Jōkai",
	Title = "Monk of the Moonbridge",
	Role = "Quest",
	Position = v(96, -66),
	Yaw = 0,
	Look = "Jōkai, a lean, shaven-headed Japanese Buddhist monk in a dusty black kesa robe over grey under-robes, a deep straw sedge hat pushed back, wooden prayer beads round his neck and a ringed shakujō staff.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_TAN, Robe = rgb(40, 38, 42), Trim = rgb(150, 146, 140), Accent = rgb(214, 170, 100),
		Head = "Bald", Prop = "SunStaff",
	},
	Portrait = { Kind = "Npc", Id = "Jokai", Glyph = "J", Color = rgb(214, 170, 100) },
	Ambient = {
		"The river does not hurry, and yet it arrives.",
		"Namu Amida Butsu. Namu Amida Butsu.",
		"I have sat on this bridge for nine years. The moon has never once been late.",
	},
	Dialog = {
		Root = {
			First = {
				"Ah. You crossed the bridge without bowing to the river. Most people do. The river forgives them.",
				"I am Jōkai. I sit here and listen. Lately, the wind has been saying strange prayers.",
			},
			Lines = {
				"Sit, if you like. The bridge has room for two.",
			},
			Choices = {
				{ Id = "why", Text = "Why do you sit on a bridge?", Goto = "why" },
			},
		},
		why = {
			Lines = {
				"Bridges are where things cross over. Rivers, roads, the living and the dead.",
				"If I sit in the middle, I see both banks. That is the whole of my wisdom. Please don't tell my abbot.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.MioLost = {
	Zone = "Yomi",
	Name = "Mio",
	Title = "Lost Child",
	Role = "Flavour",
	Position = v(214, -146),
	Yaw = 180,
	HiddenIf = { Flag = "MioFound" },
	Look = "Mio, a small Japanese girl of seven in a torn red-and-white yukata, a big red ribbon askew in her bobbed hair, wrapped in loose strands of glittering white spider silk.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(214, 70, 64), Trim = rgb(240, 240, 240), Accent = rgb(255, 120, 120),
		Head = "Cap", Scale = 0.62,
	},
	Portrait = { Kind = "Npc", Id = "Mio", Glyph = "M", Color = rgb(255, 120, 120) },
	Ambient = {
		"Is the spider lady gone? Promise?",
		"I want my mama.",
	},
	Dialog = {
		Root = {
			Lines = {
				"Shh! The spider lady is close. She said she'd show me the lights. The lights were people.",
			},
			Choices = {},
		},
	},
}

defs.Kiyoko = {
	Zone = "Yomi",
	Name = "Kiyoko",
	Title = "Onmyōji Exorcist",
	Role = "Quest",
	Position = v(84, 164),
	Yaw = -60,
	Look = "Kiyoko, a sharp-eyed Japanese onmyōji in a layered lavender kariginu robe with wide sleeves, a tall black eboshi cap, and a fan of paper ofuda talismans held between her fingers.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(150, 120, 190), Trim = rgb(30, 28, 36), Accent = rgb(180, 140, 255),
		Head = "Hood", Prop = "Scroll", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Kiyoko", Glyph = "K", Color = rgb(180, 140, 255) },
	Ambient = {
		"Rest. Rest. I said REST.",
		"Five elements, nine seals, and one very tired exorcist.",
		"The jiangshi hop because they can't bend their knees. Don't laugh. It's sad, really.",
	},
	Dialog = {
		Root = {
			First = {
				"Stay behind the salt line. ...That one, there. Thank you.",
				"Kiyoko, of the Bureau of Yin and Yang, formerly. Now I'm the only thing keeping this graveyard in the ground.",
			},
			Lines = {
				{ Text = "Their lanterns went out, so they got up to look for them. The dead are very literal.", If = { NotDone = "yo_graves" } },
				{ Text = "The graves sleep. Your seals hold well. Ever considered a career in exorcism? The pay is terrible.", If = { Done = "yo_graves" } },
			},
			Choices = {
				{ Id = "jiangshi", Text = "What are the jiangshi?", Goto = "jiangshi" },
			},
		},
		jiangshi = {
			Lines = {
				"Travellers from the west who died far from home. Their families paid priests to walk them home by lantern-light.",
				"No lantern, no road. So they hop, and they hunger, and they wait for someone to light the way.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Kurohane = {
	Zone = "Yomi",
	Name = "Kurohane",
	Title = "Tengu Who Fell",
	Role = "Quest",
	Position = v(380, -172),
	Yaw = -90,
	Look = "Kurohane, a tall crow-winged Japanese tengu in black-and-white yamabushi mountain-monk robes with fluffy pompom sash, a small black tokin cap, a long red-lacquered face mask pushed up, and a feather fan in one clawed hand.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = rgb(180, 60, 48), Robe = rgb(30, 30, 36), Trim = rgb(232, 228, 220), Accent = rgb(255, 210, 120),
		Head = "Cap", Prop = "Spear", Scale = 1.1,
	},
	Portrait = { Kind = "Npc", Id = "Kurohane", Glyph = "K", Color = rgb(220, 70, 60) },
	Ambient = {
		"Don't stare at the wings. They're real. The nose is also real.",
		"My brothers stole the lantern-flames for a bowl of sake. I would not drink. So now I live on a pass.",
		"Ka! The wind is cold up here. Good.",
	},
	Dialog = {
		Root = {
			First = {
				"Stop right there, little sun. ...No, don't draw. If I wanted to fight you, you'd already be in a tree.",
				"Kurohane. I was a tengu of the Crags, until I said no to the wrong cup of sake.",
			},
			Lines = {
				"The pass is watched. By me. You're welcome.",
			},
			Choices = {
				{ Id = "sake", Text = "What was in the sake?", Goto = "sake" },
			},
		},
		sake = {
			Lines = {
				"Dawn. Bottled, brewed, sweetened. One sip and you feel like the morning will never end.",
				"My brothers drank it and forgot how to sleep. Shuten-dōji drank a barrel and forgot how to stop.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Lethe's Landing (Fields of Asphodel; walls x -400..-200, z 150..310; waypoint plaza at (-300, 230))
-- (wave 4, builder D: Chapter III and the Fields' side questlines)
----------------------------------------------------------------------------------------------------

defs.Kallista = {
	Zone = "Asphodel",
	Name = "Kallista",
	Title = "Hierophant of Lethe",
	Role = "Quest",
	Position = v(-356, 198),
	Yaw = 30,
	Look = "Kallista, a tall, ageless Greek priestess of the underworld in a flowing pale silver peplos with a black-and-teal meander border, a veil of grey gauze pinned by a crescent clasp, and a silver kylix cup of river water in her hands, her skin faintly luminous.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SHADE_SKIN, Robe = rgb(206, 214, 216), Trim = rgb(40, 96, 104), Accent = rgb(140, 240, 230),
		Head = "Veil", Prop = "Jar", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Kallista", Glyph = "K", Color = rgb(140, 240, 230) },
	Ambient = {
		"Drink, and forget. Or don't drink, and remember. Both hurt.",
		"The fields are quiet today. Quiet is not the same as peaceful.",
		"I have served the Pale Queen for three hundred years. She has not come home in one.",
	},
	Dialog = {
		Root = {
			First = {
				"Living warmth, on this side of the river. How strange. How unwelcome. Forgive me, that came out wrong.",
				"I am Kallista, hierophant of Lethe. I pour the water of forgetting for those who ask for it. Fewer ask than you'd think.",
			},
			Lines = {
				{ Text = "The shades are forgetting faster than they should. Something is drinking their memories.", If = { NotDone = "as_cerberus" } },
				{ Text = "The fields remember again. Even I remember things I'd rather not. Thank you, I think.", If = { Done = "as_cerberus" } },
			},
			Choices = {
				{ Id = "lethe", Text = "What is Lethe?", Goto = "lethe" },
				{ Id = "queen", Text = "Who is the Pale Queen?", Goto = "queen" },
			},
		},
		lethe = {
			Lines = {
				"The river of forgetting. One cup and your grief is gone, along with everything you ever loved.",
				"Most shades drink a little, every day. Enough to forget the sun. That's the mercy of Asphodel.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		queen = {
			Lines = {
				"Persephone. Half the year she rules here; half she walks above in the spring.",
				"This year, spring came and she went up, and she did not come down. Someone has been keeping the days long.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Ianthe = {
	Zone = "Asphodel",
	Name = "Ianthe",
	Title = "A Small Shade",
	Role = "Quest",
	Position = v(-244, 262),
	Yaw = -20,
	Look = "Ianthe, a small translucent Greek ghost girl in a faded sky-blue child's chiton tied with a grey cord, bare feet, a crown of wilted white asphodel flowers in her pale hair, clutching a tiny unlit clay oil lamp.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SHADE_SKIN, Robe = rgb(160, 190, 210), Trim = rgb(220, 224, 226), Accent = rgb(200, 255, 250),
		Head = "Wrap", Prop = "Lantern", Scale = 0.64, Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Ianthe", Glyph = "I", Color = rgb(200, 255, 250) },
	Ambient = {
		"Mama? ...No. You're too warm to be Mama.",
		"My lamp went out. Lamps don't stay lit down here.",
	},
	Dialog = {
		Root = {
			Lines = {
				{ Text = "I'm waiting for my mama. She came down before me. She said she'd wait by the flowers, but there are so many flowers.", If = { NotDone = "as_side_ianthe_3" } },
				{ Text = "You found her! She didn't remember me at first. Then she did. Then she cried, and so did I, and we're fine now.", If = { Done = "as_side_ianthe_3" } },
			},
			Choices = {},
		},
	},
}

defs.AsphodelBoard = {
	Zone = "Asphodel",
	Name = "Bounty Stele",
	Title = "Notices of the Landing",
	Role = "Bounty",
	Position = v(-262, 214),
	Yaw = 0,
	Look = "A tall cracked marble stele carved with Greek lettering, pale and moss-veined, with papyrus bounty notices pinned under bronze nails and a small bowl of soul-fire at its foot.",
	Figure = { Kind = "Board", Robe = rgb(206, 206, 198), Trim = rgb(120, 124, 128), Accent = rgb(236, 232, 214) },
	Portrait = { Kind = "Npc", Id = "AsphodelBoard", Glyph = "!", Color = rgb(170, 240, 230) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of Lethe's Landing, carved anew at every sunrise you can't see (UTC).",
				"Bounties paid on return, to the stele. -- Kallista, Hierophant",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Out in the Fields of Asphodel
----------------------------------------------------------------------------------------------------

defs.Charon = {
	Zone = "Asphodel",
	Name = "Charon",
	Title = "Ferryman of the Dead",
	Role = "Quest",
	Position = v(118, -36),
	Yaw = 0,
	Look = "Charon, a gaunt, towering old Greek ferryman in a tattered charcoal hooded himation, a scraggly white beard, eyes like two coals, and a long black punting pole with a hanging bronze lantern.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = rgb(170, 176, 178), Robe = rgb(50, 52, 58), Trim = rgb(30, 30, 34), Accent = rgb(255, 170, 70),
		Head = "Hood", Prop = "Lantern", Scale = 1.14,
	},
	Portrait = { Kind = "Npc", Id = "Charon", Glyph = "C", Color = rgb(255, 170, 70) },
	Ambient = {
		"One obol. Not two. Not a promise. One obol.",
		"I've ferried kings, heroes and a very confused goat. The goat paid.",
		"Mind the water. It doesn't give things back.",
	},
	Dialog = {
		Root = {
			First = {
				"A living one. On my side of the river. You'll be wanting a ride, then. They always want a ride.",
				"Charon. Ferryman. Fare's an obol. No, I don't take Godforged on credit.",
			},
			Lines = {
				{ Text = "Some thief has my fare-box. Ten thousand years of obols, gone. I'm not angry. I'm counting.", If = { NotDone = "as_side_obol_3" } },
				{ Text = "The fare-box is back and every obol accounted for. I've decided to like you. Don't spread it around.", If = { Done = "as_side_obol_3" } },
			},
			Choices = {
				{ Id = "river", Text = "Isn't this the Styx?", Goto = "river" },
			},
		},
		river = {
			Lines = {
				"Lethe, here. The Styx is deeper, colder and much ruder. Everything down here is a river if you wait long enough.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Doros = {
	Zone = "Asphodel",
	Name = "Doros?",
	Title = "Hoplite Who Forgot",
	Role = "Quest",
	Position = v(52, 140),
	Yaw = 20,
	Look = "A ghostly Greek hoplite shade in a dented bronze muscle cuirass over a faded red chiton, a crested Corinthian helmet pushed back on his head, a cracked round hoplon shield on his arm, pale and see-through at the edges.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SHADE_SKIN, Robe = rgb(150, 80, 70), Trim = rgb(170, 140, 90), Accent = rgb(200, 240, 236),
		Head = "Helm", Prop = "Spear", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Doros", Glyph = "D", Color = rgb(200, 240, 236) },
	Ambient = {
		"Doros. Dorian. Dorotheus? It's on the tip of my tongue. Which I also can't feel.",
		"I held a line once. At a pass. Or a bridge. Something with a lot of shouting.",
	},
	Dialog = {
		Root = {
			First = {
				"Halt! Who goes -- sorry, habit. I'm not on duty. I don't think I'm on duty. Am I on duty?",
			},
			Lines = {
				{ Text = "I'm fairly sure my name is Doros. Fairly. My shield says something, but the paint's gone.", If = { NotDone = "as_side_doros_3" } },
				{ Text = "Dorotheos of Plataea! Spearman, second rank, terrible singer. I remember! Mostly the singing.", If = { Done = "as_side_doros_3" } },
			},
			Choices = {
				{ Id = "war", Text = "Which war did you fight in?", Goto = "war" },
			},
		},
		war = {
			Lines = {
				"The big one. Or the long one. They all seem big and long when you're in the front rank.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Phaedra = {
	Zone = "Asphodel",
	Name = "Phaedra",
	Title = "Keeper of the Empty Throne",
	Role = "Quest",
	Position = v(-126, -174),
	Yaw = 0,
	Look = "Phaedra, a stern Greek temple-keeper shade in a dark pomegranate-red peplos with a gold-thread border, a black veil drawn back over braided pale hair, a ring of temple keys and a sprig of pomegranate at her belt.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SHADE_SKIN, Robe = rgb(120, 30, 44), Trim = rgb(210, 170, 90), Accent = rgb(255, 120, 140),
		Head = "Veil", Prop = "Censer",
	},
	Portrait = { Kind = "Npc", Id = "Phaedra", Glyph = "P", Color = rgb(255, 120, 140) },
	Ambient = {
		"The throne is cold. I sweep it every day anyway.",
		"Six pomegranate seeds. That's all it took to bind a goddess. Imagine what a whole fruit could do.",
	},
	Dialog = {
		Root = {
			First = {
				"Wipe your feet. This is the Pale Queen's house, even if the Pale Queen hasn't been in it for a year.",
				"Phaedra. I keep the temple. Somebody has to keep something, down here.",
			},
			Lines = {
				"Light a candle for the Queen, if you like. She won't see it. She's busy having a very long spring.",
			},
			Choices = {
				{ Id = "seeds", Text = "Why doesn't the Queen come back?", Goto = "seeds" },
			},
		},
		seeds = {
			Lines = {
				"Spring ends when the days shorten. The days have stopped shortening. Somebody is holding the dawn up by its ankles.",
				"While the sun never sets above, she can never come down. And without her, Cerberus forgets whose dog he is.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.SennuShade = {
	Zone = "Asphodel",
	Name = "Sennu",
	Title = "A Fading Pilgrim",
	Role = "Flavour",
	Position = v(-172, -172),
	Yaw = 20,
	HiddenIf = { Flag = "SennuForgotten" },
	Look = "Brother Sennu as a fading Greek-underworld shade: a bald Egyptian pilgrim gone pale and translucent, his undyed linen robe wrapped in a borrowed grey himation, ash still smudged on his brow, holding a cold, empty bronze censer.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SHADE_SKIN, Robe = rgb(200, 200, 196), Trim = rgb(90, 90, 96), Accent = rgb(255, 170, 100),
		Head = "Bald", Prop = "Censer", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Sennu", Glyph = "S", Color = rgb(255, 170, 100) },
	Ambient = {
		"Peace... peace and... what was the other one?",
		"There was a sunrise. I carried it. Where did I put it?",
	},
	Dialog = {
		Root = {
			Lines = {
				"Do I know you? You're warm. I used to be warm. I carried something warm, once.",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- The Waygate worlds (wave 4, builder B): Hestia's Hearth (Olympus; agora round the sacred fire at (-345, 250),
-- waypoint (-300, 262)) and Ravenhold (Frostveil; palisade x -420..-220, z 160..320, fire ring at (-325, 245))
----------------------------------------------------------------------------------------------------

local SKIN_PALE = rgb(236, 210, 190) -- the long-winter north

defs.Aglaia = {
	Zone = "Olympus",
	Name = "Aglaia",
	Title = "Keeper of Hestia's Flame",
	Role = "Quest",
	Position = v(-316, 240),
	Yaw = -30,
	Look = "Aglaia, a serene young Greek priestess of the hearth in a saffron-gold chiton with a deep red meander border, a white himation over one shoulder, her dark hair bound with a golden laurel fillet, carrying a small bronze oil lamp with a living flame.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_WARM, Robe = rgb(236, 176, 72), Trim = rgb(160, 44, 40), Accent = rgb(255, 214, 140),
		Head = "Veil", Prop = "Lantern",
	},
	Portrait = { Kind = "Npc", Id = "Aglaia", Glyph = "A", Color = rgb(255, 200, 110) },
	Ambient = {
		"The flame of Hestia has not gone out in three thousand years. It has never burned this low.",
		"Mind the edges, Godforged. The clouds are softer than they look, and much further down.",
		"Every god of the mountain left a seat at this fire. None of them have come to warm their hands in a long time.",
	},
	Dialog = {
		Root = {
			First = {
				"A Godforged, carrying morning in a lantern. So the Pale Fields sent you up after her. Welcome to what is left of Olympus.",
				"I am Aglaia. I keep the hearth of Hestia, the first fire, the one every other fire remembers. Sit. Get warm. Then we'll talk about the end of the world.",
			},
			Lines = {
				{ Text = "She Who Rises climbs through the Heights, and the mountain's own servants have turned to guard her road.", If = { NotDone = "ol_talos" } },
				{ Text = "Talos is still. The mountain breathes again, a little. You did that.", If = { Done = "ol_talos" } },
			},
			Choices = {
				{ Id = "heights", Text = "What happened to Olympus?", Goto = "heights" },
				{ Id = "rises", Text = "Who is She Who Rises?", Goto = "rises" },
			},
		},
		heights = {
			Lines = {
				"The mountain broke when the gods stopped climbing it. Pride holds a sky-island up, did you know? Pride and old oaths.",
				"Now the islands drift, and only Iris's bridges of light still join them. Walk the bridges. Never walk the clouds.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		rises = {
			Lines = {
				"A dawn that refused to set. She wants to stand at the top of the sky and be the morning forever.",
				"If she does, there will be no more nights. No more rest. No more dreams. Only noon, and the long burning.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Daedalus = {
	Zone = "Olympus",
	Name = "Daedalus",
	Title = "Exiled Artificer",
	Role = "Quest",
	Position = v(-372, 290),
	Yaw = 60,
	Look = "Daedalus, a wiry, grey-bearded Greek inventor in a soot-stained leather apron over a faded blue tunic, brass goggles pushed up on a bald head, a belt of tiny tools and a rolled set of bronze blueprints under one arm, one wing-frame of wood and feathers strapped to his back.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(70, 96, 140), Trim = rgb(120, 84, 52), Accent = rgb(214, 162, 52),
		Head = "Bald", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "Daedalus", Glyph = "D", Color = rgb(214, 162, 52) },
	Ambient = {
		"Bronze does what it's told. That's the whole problem with bronze.",
		"I built a labyrinth once. Then a pair of wings. I should have stopped at the labyrinth.",
		"If you find a cog with my mark on it, bring it to me. Don't let it bite you first.",
	},
	Dialog = {
		Root = {
			First = {
				"Don't touch that. Or that. Fine, touch that, it's only a crossbow. Daedalus. Yes, that one. Yes, the wings. No, I don't want to talk about it.",
				"The automatons out on the islands are my work, or my students' work, or my students' students'. Someone has rewritten their orders.",
			},
			Lines = {
				{ Text = "Talos still walks the throne island. My finest work. My worst idea.", If = { NotDone = "ol_talos" } },
				{ Text = "Talos is scrap. I keep waiting to feel proud of him again. I keep waiting.", If = { Done = "ol_talos" } },
			},
			Choices = {
				{ Id = "talos", Text = "Who is Talos?", Goto = "talos" },
			},
		},
		talos = {
			Lines = {
				"A giant of bronze, built to walk the shores of Crete three times a day and throw rocks at ships. He was very good at it.",
				"One vein of ichor runs from his neck to his heel, sealed with a single bronze nail. Pull the nail and he empties. Getting close enough is the hard part.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Kallias = {
	Zone = "Olympus",
	Name = "Kallias",
	Title = "Sky-Trader",
	Role = "Merchant",
	Position = v(-278, 288),
	Yaw = -60,
	Look = "Kallias, a cheerful sun-browned Greek trader in a sky-blue chlamys pinned with a silver owl brooch over a cream tunic, a wide-brimmed petasos hat with a feather, sandals laced to the knee and a heavy satchel of amphorae and coins.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(110, 160, 214), Trim = rgb(236, 226, 200), Accent = rgb(200, 210, 220),
		Head = "Cap", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Kallias", Glyph = "⚖", Color = rgb(240, 196, 92) },
	Ambient = {
		"Ambrosia-glazed figs! Slightly divine! Mostly figs!",
		"I came up on the last bridge before it flickered. Business is excellent, if you don't count leaving.",
		"Owl coins, champion. Athena's own. Well. Athena's cousin's.",
	},
	Dialog = {
		Root = {
			First = {
				"A customer who can fight! The gods smile on me, or would, if they were home. Kallias, trader of the high roads.",
				"I sell what keeps heroes alive on the Heights, and I buy what they drag back from the automatons. Bronze sells. Everything sells.",
			},
			Lines = { "Back from the islands, and all your limbs attached! Let's celebrate. With commerce." },
			Choices = {
				{ Id = "shop", Text = "Show me your wares.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } },
			},
		},
	},
}

defs.Ulfhild = {
	Zone = "Frostveil",
	Name = "Ulfhild",
	Title = "Jarl of Ravenhold",
	Role = "Quest",
	Position = v(-345, 214),
	Yaw = 10,
	Look = "Ulfhild, a tall, scarred Norse shieldmaiden jarl with braided ash-blonde hair and blue war paint across her eyes, wearing a heavy grey wolf-pelt cloak over riveted mail and a crimson tunic, a round painted shield on her back and a bearded axe at her hip.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_PALE, Robe = rgb(150, 44, 40), Trim = rgb(120, 120, 130), Accent = rgb(110, 170, 230),
		Head = "Helm", Prop = "Spear",
	},
	Portrait = { Kind = "Npc", Id = "Ulfhild", Glyph = "U", Color = rgb(140, 220, 255) },
	Ambient = {
		"Keep the fire fed. When it goes out, so do we.",
		"A year without a sunrise. My people have forgotten what their shadows look like.",
		"The drowned walk out of the fjord every night. Every night we send them back.",
	},
	Dialog = {
		Root = {
			First = {
				"Stand where I can see you, stranger. You came through the old stone ring with light on your back. That has not happened in my lifetime.",
				"I am Ulfhild, jarl of Ravenhold, which is this palisade, these three halls and the people in them. Everything else out there belongs to the winter now.",
			},
			Lines = {
				{ Text = "Hrimthurs sits on his throne under the great fall and holds the sun in his fist. Until he opens it, there is no morning here.", If = { NotDone = "fv_hrimthurs" } },
				{ Text = "The sky is grey, not black. Grey! My children are out there pointing at it. Thank you, Godforged.", If = { Done = "fv_hrimthurs" } },
			},
			Choices = {
				{ Id = "winter", Text = "Why does the winter not end?", Goto = "winter" },
				{ Id = "drowned", Text = "Who are the drowned?", Goto = "drowned" },
			},
		},
		winter = {
			Lines = {
				"A year ago a woman of light walked over the fjord. Where she stepped the ice glowed, and when she left, she took the sunrise with her.",
				"The jotun Hrimthurs came down from the glacier the next day. He says he is keeping the cold for her. Frost giants always say they're keeping something.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		drowned = {
			Lines = {
				"Our dead, and older dead than ours. Draugr do not rest when there is no dawn to send them home.",
				"They come out of the barrows and out of the black water. The worst of them crew the old longship on the north shore.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Bragi = {
	Zone = "Frostveil",
	Name = "Bragi",
	Title = "Skald of the Long Night",
	Role = "Quest",
	Position = v(-340, 266),
	Yaw = 140,
	Look = "Bragi, an old Norse skald with a long white beard braided with silver rings and a rune-carved wooden harp, wearing a deep green wool cloak trimmed with white fox fur over a brown tunic, a drinking horn on a cord at his belt and ravens' feathers in his hood.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_PALE, Robe = rgb(54, 96, 70), Trim = rgb(230, 230, 226), Accent = rgb(140, 220, 255),
		Head = "Hood", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "Bragi", Glyph = "B", Color = rgb(120, 220, 255) },
	Ambient = {
		"Sit, warm yourself, and I will tell you of the summer. You may not believe me.",
		"Every rune on those stones is a name. Every name is a promise. The dead keep promises better than we do.",
		"A song needs an ending. This winter has gone on far too long for a good one.",
	},
	Dialog = {
		Root = {
			First = {
				"A newcomer! Good. I have sung every song I know to everyone in this town four times. Bragi, skald of Ravenhold.",
				"I keep the old stories, and the runes that hold the dead in their barrows. The runes are failing. So, between us, is my voice.",
			},
			Lines = { "The fire is warm and the night is long. What do you want to know?" },
			Choices = {
				{ Id = "runes", Text = "Tell me about the runestones.", Goto = "runes" },
			},
		},
		runes = {
			Lines = {
				"Every barrow is bound by a ring of stones. Cut the right words, and the dead sleep. Let the frost crack them, and the dead wander.",
				"The frost has been very busy this year.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Sigrun = {
	Zone = "Frostveil",
	Name = "Sigrun",
	Title = "Fur Trader",
	Role = "Merchant",
	Position = v(-262, 270),
	Yaw = -90,
	Look = "Sigrun, a stout, red-cheeked Norse trader woman with copper braids under a white fur hat, wrapped in layered furs and a blue wool apron dress with bronze turtle brooches, a string of amber beads between them and a sledge-pack of pelts, axes and dried fish on her back.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_PALE, Robe = rgb(60, 86, 150), Trim = rgb(236, 232, 224), Accent = rgb(220, 150, 60),
		Head = "Wrap", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Sigrun", Glyph = "⚖", Color = rgb(240, 196, 92) },
	Ambient = {
		"Furs! Axes! Fish! In that order of importance!",
		"Prices go up when the sun goes down. And it's been down a year.",
		"Bring me rimewolf pelts and I'll pay in silver. Bring me draugr pelts and I'll scream.",
	},
	Dialog = {
		Root = {
			First = {
				"Warm hands, warm coin, a warm smile. You're not from here, are you? Sigrun. I trade with anyone who still has fingers.",
			},
			Lines = { "Back again? Come in off the snow. Let's see what you've brought." },
			Choices = {
				{ Id = "shop", Text = "Show me your wares.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } },
			},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Wave 9 (stream A): the Waygate worlds' side questgivers and notice-boards. Olympus: Atalanta and Thalia at Hestia's
-- Hearth, Kedalion on the forge island by its waypoint, the herm of notices by the hearth's stash. Frostveil: Hrafn,
-- Ásta and Eitri inside Ravenhold's palisade, the notice-pole by the waypoint. The Sundered Fields: a contract board
-- in each banner's camp.
----------------------------------------------------------------------------------------------------

defs.Atalanta = {
	Zone = "Olympus",
	Name = "Atalanta",
	Title = "Huntress of Arcadia",
	Role = "Quest",
	Position = v(-398, 238),
	Yaw = 60,
	Look = "Atalanta, a lean, sun-browned Greek huntress with a long braid of dark hair, a short saffron hunting chiton belted with leather, a bearskin over one shoulder, laced sandals to the knee and a recurved bow of horn and bronze.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(214, 160, 60), Trim = rgb(110, 76, 48), Accent = rgb(240, 214, 140),
		Head = "Wrap", Prop = "Spear",
	},
	Portrait = { Kind = "Npc", Id = "Atalanta", Glyph = "A", Color = rgb(240, 200, 110) },
	Ambient = {
		"Lions on Olympus. Of course there are lions on Olympus. Where else would the gods keep their worst ideas?",
		"I raced a man for a golden apple once. I lost. I'm still annoyed.",
		"Quiet feet, champion. The mountain has ears, and most of them have teeth.",
	},
	Dialog = {
		Root = {
			First = {
				"You walk like someone who's never had to stalk anything. Loud. Bright. We can fix the loud.",
				"Atalanta of Arcadia. I was raised by a she-bear and taught by Artemis. Neither of them would let me sit still, so here I am, on a broken mountain, hunting lions.",
			},
			Lines = {
				{ Text = "The Nemean pride is back, and growing fat on the gods' gardens.", If = { NotDone = "ol_side_hunt_3" } },
				{ Text = "The garden's champion is a rug now. A very shiny rug. I'll have it cleaned for the hearth.", If = { Done = "ol_side_hunt_3" } },
			},
			Choices = {
				{ Id = "lions", Text = "Why are there lions up here?", Goto = "lions" },
			},
		},
		lions = {
			Lines = {
				"Hera bred the first Nemean lion to make Heracles's life hard. She never cleaned up after herself.",
				"When the Pantheon broke, the pride climbed the light-bridges looking for its mistress. Now they guard empty temples, and their hides turn arrows like bronze.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Thalia = {
	Zone = "Olympus",
	Name = "Thalia",
	Title = "Muse of Comedy",
	Role = "Quest",
	Position = v(-282, 200),
	Yaw = -20,
	Look = "Thalia, a merry young Greek Muse with ivy woven through curly auburn hair, a rose-pink chiton with a gold-ivy border, a laughing theatre mask pushed up on her head and a shepherd's crook hung with tiny bells.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_WARM, Robe = rgb(232, 140, 150), Trim = rgb(214, 170, 60), Accent = rgb(150, 210, 110),
		Head = "Veil", Prop = "Scroll", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "Thalia", Glyph = "T", Color = rgb(255, 160, 170) },
	Ambient = {
		"Why did the harpy cross the bridge of light? To steal my songbook. It's not a joke. It's a grievance.",
		"Nine Muses, and I'm the only one who stayed. The others said it was 'no longer the right venue'.",
		"A god without a song is just a very tall person with opinions.",
	},
	Dialog = {
		Root = {
			First = {
				"A live audience! On Olympus! Stand there, would you? Laugh when I pause. You'll know the pause.",
				"Thalia, Muse of comedy, last of the Nine still on the mountain. Tragedy is when you leave. Comedy is when you stay and it gets worse.",
			},
			Lines = {
				{ Text = "The harpies have the songbook of the Muses. Every hymn the gods ever loved, in a nest.", If = { NotDone = "ol_side_muse_3" } },
				{ Text = "The hymn was sung and the hearth leaned to listen. Best review I've had in centuries.", If = { Done = "ol_side_muse_3" } },
			},
			Choices = {
				{ Id = "muses", Text = "Where are the other Muses?", Goto = "muses" },
			},
		},
		muses = {
			Lines = {
				"Scattered with everyone else. Calliope's writing an epic about it somewhere. It'll be very long. Melpomene's taking it very hard, which is her job.",
				"Songs hold the gods together, you know. Remembered names. Every hymn that's forgotten, some god gets a little thinner.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Kedalion = {
	Zone = "Olympus",
	Name = "Kedalion",
	Title = "Apprentice of Hephaestus",
	Role = "Quest",
	Position = v(312, 18),
	Yaw = 200,
	Look = "Kedalion, a short, broad-shouldered Greek smith's apprentice with a scorched leather apron over a soot-grey tunic, a bronze cap, forearms covered in old burn scars, a pair of long iron tongs over one shoulder.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(96, 90, 86), Trim = rgb(120, 76, 44), Accent = rgb(255, 140, 60),
		Head = "Cap", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Kedalion", Glyph = "K", Color = rgb(255, 150, 70) },
	Ambient = {
		"Three hundred years I held the tongs. The master never once let me hold the hammer.",
		"Mind the anvil. It's older than most of the gods, and it holds grudges.",
		"Hear the forge breathe? Somebody woke her. She's happy. I'm terrified.",
	},
	Dialog = {
		Root = {
			First = {
				"Careful, that's hot. Everything's hot here. Kedalion. I was the god of fire's apprentice, before the god of fire went wherever gods go.",
				"I keep his forge. Mostly I sweep it. But he left one job unfinished, and I'd like to finish it before I'm a constellation too.",
			},
			Lines = {
				{ Text = "The lens. Heart-stone glass, thunder-iron frame. If I get it right, a blind man could see the stars.", If = { NotDone = "ol_side_kedalion_3" } },
				{ Text = "One flaw, Daedalus said. One! I'm having it carved on my anvil.", If = { Done = "ol_side_kedalion_3" } },
			},
			Choices = {
				{ Id = "master", Text = "What was Hephaestus like?", Goto = "master" },
			},
		},
		master = {
			Lines = {
				"Lame, ugly, kind and very, very loud. He built the thrones the other gods sat on, and none of them ever offered him a seat.",
				"He made Talos, the automatons, Achilles's shield, Pandora. He said his best work was always the next one.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.OlympusBoard = {
	Zone = "Olympus",
	Name = "Herm of Notices",
	Title = "Notices of the Hearth",
	Role = "Bounty",
	Position = v(-290, 244),
	Yaw = 0,
	Look = "A Greek herm: a tall square marble pillar topped with a bearded bronze head of Hermes, wax tablets and papyrus bounty notices tied to it with red cord, a little bowl of embers from the sacred fire at its foot.",
	Figure = { Kind = "Board", Robe = rgb(226, 218, 200), Trim = rgb(180, 140, 60), Accent = rgb(255, 200, 110) },
	Portrait = { Kind = "Npc", Id = "OlympusBoard", Glyph = "!", Color = rgb(255, 200, 110) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of Hestia's Hearth, written fresh in ash each time the sun clears the clouds below (UTC).",
				"Bounties paid on return, to the herm. Hermes's head is decorative. Please stop asking it questions. -- Aglaia",
			},
			Choices = {},
		},
	},
}

defs.Hrafn = {
	Zone = "Frostveil",
	Name = "Hrafn",
	Title = "Brewer of Ravenhold",
	Role = "Quest",
	Position = v(-290, 304),
	Yaw = 200,
	Look = "Hrafn, a big, ruddy, bald Norse brewer with a forked red beard tied with leather thongs, a stained brown wool tunic under a sheepskin vest, a copper brewing ladle on his belt and a drinking horn on a cord.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_PALE, Robe = rgb(120, 82, 52), Trim = rgb(220, 210, 190), Accent = rgb(240, 180, 60),
		Head = "Bald", Prop = "Jar",
	},
	Portrait = { Kind = "Npc", Id = "Hrafn", Glyph = "H", Color = rgb(240, 180, 60) },
	Ambient = {
		"A year without mead. The skald's started rhyming 'dark' with 'dark'. That's how bad it's got.",
		"Honey, water, patience. Two of those I've got.",
		"Mead's the only thing in Ravenhold that gets better in the cold. Besides me.",
	},
	Dialog = {
		Root = {
			First = {
				"Stranger! You look thirsty. Everyone looks thirsty. Hrafn. I brew. I used to brew. I'm between brews. For a year.",
			},
			Lines = {
				{ Text = "No sun, no bees, no honey, no mead. A long night's bad enough sober.", If = { NotDone = "fv_side_mead_3" } },
				{ Text = "The midwinter mead's flowing and the jarl laughed. I'm calling it the best year of my life. Don't tell her.", If = { Done = "fv_side_mead_3" } },
			},
			Choices = {
				{ Id = "kvasir", Text = "Tell me about the mead of poetry.", Goto = "kvasir" },
			},
		},
		kvasir = {
			Lines = {
				"Kvasir was the wisest being ever made. Two dwarves killed him and brewed his blood with honey. One sip, and you're a poet.",
				"Odin stole it as an eagle and spilled a few drops on the way home. That's where bad poets come from. Ask Bragi; he's very defensive about it.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Asta = {
	Zone = "Frostveil",
	Name = "Ásta",
	Title = "Fisher-Wife",
	Role = "Quest",
	Position = v(-372, 302),
	Yaw = 160,
	Look = "Ásta, a weathered Norse fisher-wife in a long grey wool apron dress with tortoise brooches and a string of glass beads, a dark shawl pulled over pale braids, a net-mending needle and a coil of tarred rope at her belt.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_PALE, Robe = rgb(110, 112, 118), Trim = rgb(60, 70, 90), Accent = rgb(140, 200, 230),
		Head = "Veil", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Asta", Glyph = "Á", Color = rgb(140, 200, 230) },
	Ambient = {
		"I still mend his nets. Somebody should.",
		"The fjord took six men the week the sun went. It's never given any back.",
	},
	Dialog = {
		Root = {
			First = {
				"You came out of the stone ring warm. I put my hand near you without meaning to. Sorry. Nothing's warm here any more.",
				"Ásta. My husband Thorgest had a boat, the Sea-Raven. Had.",
			},
			Lines = {
				{ Text = "The drowned at the Hulk... some of them are ours. I've seen them on the ice at night.", If = { NotDone = "fv_side_crew_2" } },
				{ Text = "Their stones face the water and their song is sung. I sleep now. Thank you.", If = { Done = "fv_side_crew_2" } },
			},
			Choices = {
				{ Id = "draugr", Text = "Why do the drowned walk?", Goto = "draugr" },
			},
		},
		draugr = {
			Lines = {
				"Men lost at sea are meant to go to Rán's hall under the waves. She nets them, feeds them, keeps them.",
				"But Rán's hall needs the sun to find, like everything. In the dark the drowned can't find their way down. So they come up.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Eitri = {
	Zone = "Frostveil",
	Name = "Eitri",
	Title = "Dwarf-Smith",
	Role = "Quest",
	Position = v(-244, 292),
	Yaw = 220,
	Look = "Eitri, a short, barrel-chested Norse dwarf-smith with a huge iron-grey beard braided into three forks and tucked into his belt, a scorched leather apron over chainmail, a soot-black hood and a heavy smithing hammer.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = rgb(214, 170, 140), Robe = rgb(70, 62, 58), Trim = rgb(150, 150, 156), Accent = rgb(110, 200, 255),
		Head = "Hood", Prop = "Pack", Scale = 0.78,
	},
	Portrait = { Kind = "Npc", Id = "Eitri", Glyph = "E", Color = rgb(110, 200, 255) },
	Ambient = {
		"Mjölnir's handle is short because Loki was a fly on my brother's eyelid. I want that on the record.",
		"Cold iron, cold hands, cold forge. A dwarf without a fire is just a beard with opinions.",
		"Don't touch the beard.",
	},
	Dialog = {
		Root = {
			First = {
				"What are you looking at? The beard? Everyone looks at the beard. Eitri. Smith. Maker of Draupnir, Gullinbursti and, with my brother, the hammer of Thor.",
				"My forge is up in the Glacier's Maw. Was. The golems and trolls took it when the night came. So now I'm down here, being short at people.",
			},
			Lines = {
				{ Text = "Rime-hearts and my tool-chest. Then I can make something worth the name again.", If = { NotDone = "fv_side_eitri_2" } },
				{ Text = "Tongs in my hand, fire in my forge. Bring me a sunrise and I'll put a handle on it.", If = { Done = "fv_side_eitri_2" } },
			},
			Choices = {
				{ Id = "hammer", Text = "You made Thor's hammer?", Goto = "hammer" },
			},
		},
		hammer = {
			Lines = {
				"Brokkr worked the bellows, I worked the iron. A fly kept biting him. The handle came out short. Thor loves it anyway.",
				"Loki made the bet, Loki sent the fly, Loki got his lips sewn shut for it. Good times.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.FrostveilBoard = {
	Zone = "Frostveil",
	Name = "Notice-Pole",
	Title = "Notices of Ravenhold",
	Role = "Bounty",
	Position = v(-266, 244),
	Yaw = 0,
	Look = "A tall carved pine pole topped with a raven's head, runes cut down its length, birch-bark bounty notices pegged on with whittled pins and a skin of frost on everything.",
	Figure = { Kind = "Board", Robe = rgb(110, 84, 60), Trim = rgb(60, 70, 90), Accent = rgb(140, 220, 255) },
	Portrait = { Kind = "Npc", Id = "FrostveilBoard", Glyph = "!", Color = rgb(140, 220, 255) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of Ravenhold, pinned fresh each time the night turns over (UTC). It's always night. We count anyway.",
				"Bounties paid on return, to the pole. -- Ulfhild, Jarl of Ravenhold",
			},
			Choices = {},
		},
	},
}

-- the Sundered Fields' contract boards, one in each banner's camp (each hidden from the other banner)
defs.ConcordBoard = {
	Zone = "Sundered",
	Name = "War Tablets of the Concord",
	Title = "Contracts of the Gilded Bastion",
	Role = "Bounty",
	Position = v(-414, 22),
	Yaw = 90,
	HiddenIf = { Flag = "faction_pact" },
	Look = "A gilded marble stele bearing the sun-over-sky banner of the Concord, bronze-framed wax war tablets hanging from it on sky-blue cords.",
	Figure = { Kind = "Board", Robe = rgb(236, 226, 200), Trim = rgb(90, 150, 220), Accent = rgb(255, 206, 96) },
	Portrait = { Kind = "Npc", Id = "ConcordBoard", Glyph = "★", Color = rgb(255, 206, 96) },
	Dialog = {
		Root = {
			Lines = {
				"War contracts of the Concord, renewed every dawn (UTC). Every shrine held is an ember gathered home.",
				"Contracts paid on return, to the tablets. -- Aristaios, Quartermaster",
			},
			Choices = {},
		},
	},
}

defs.PactBoard = {
	Zone = "Sundered",
	Name = "Black Stele of the Pact",
	Title = "Contracts of the Ashen Redoubt",
	Role = "Bounty",
	Position = v(414, 22),
	Yaw = -90,
	HiddenIf = { Flag = "faction_concord" },
	Look = "A black basalt stele carved with the descending flame of the Chthonic Pact, contracts scratched into slate tablets hung on green-glowing chains.",
	Figure = { Kind = "Board", Robe = rgb(40, 30, 52), Trim = rgb(110, 236, 160), Accent = rgb(184, 120, 255) },
	Portrait = { Kind = "Npc", Id = "PactBoard", Glyph = "▼", Color = rgb(184, 120, 255) },
	Dialog = {
		Root = {
			Lines = {
				"War contracts of the Pact, renewed at every dusk that never ends (UTC). What falls is ours.",
				"Contracts paid on return, to the stele. -- Stygia, Quartermistress",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- The Sunken Labyrinth (wave 5, zones builder): Amnisos, the last Minoan harbour town (walls x -430..-230,
-- z 170..330, sacred fire at (-330, 248), waypoint (-295, 255)); Chapter VI givers, the trader and the Tide-Stele
----------------------------------------------------------------------------------------------------

defs.Deukalion = {
	Zone = "Labyrinth",
	Name = "Deukalion",
	Title = "Last Prince of Knossos",
	Role = "Quest",
	Position = v(-350, 226),
	Yaw = 10,
	Look = "Deukalion, a lean young Minoan prince with long black curls bound in a blue fillet, bare-chested under a sea-stained crimson kilt with a gold-and-blue spiral border, a bronze bull-horned helm under one arm, a double-headed labrys at his belt and salt crusted on his sandals.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_TAN, Robe = rgb(168, 40, 44), Trim = rgb(40, 96, 170), Accent = rgb(230, 186, 70),
		Head = "Helm", Prop = "Spear",
	},
	Portrait = { Kind = "Npc", Id = "Deukalion", Glyph = "D", Color = rgb(90, 230, 220) },
	Ambient = {
		"My grandfather's palace is under that water. Every tide I can see a little more of the roof.",
		"Amnisos was the harbour of Knossos. Now it is the harbour of nothing, and we are what's left.",
		"The bulls in the old frescoes are leaping. The ones in the maze are not.",
	},
	Dialog = {
		Root = {
			First = {
				"You came out of the Waygate with a northern stone burning in your hand, and the sea stood still to watch you. Nobody has walked in from the north since the flood.",
				"I am Deukalion, son of Minos's son, prince of a palace the sea has eaten. Amnisos still flies our banner. It is a short walk round its walls.",
			},
			Lines = {
				{ Text = "She went into the Labyrinth with her arms full of dawns, and something with wings shut the door behind her.", If = { NotDone = "lb_zodd" } },
				{ Text = "The Court of Horns is quiet. For the first time in my life, the maze is only a maze.", If = { Done = "lb_zodd" } },
			},
			Choices = {
				{ Id = "flood", Text = "What drowned Knossos?", Goto = "flood" },
				{ Id = "maze", Text = "What is the Labyrinth now?", Goto = "maze" },
			},
		},
		flood = {
			Lines = {
				"The year the dawns began to go missing, the sea rose to meet a sun that never came. It came over the harbour wall in one night and did not leave.",
				"The palace went under with my family in it. The maze did not. Daedalus built it to keep things in, and it turns out it keeps the sea out too.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		maze = {
			Lines = {
				"A prison, then a tomb, now a door. The priestess says its heart opens downward, into the fire under the world.",
				"The calves of the old bull wander its rings, and the gorgons have made a garden of statues in its galleries. Anyone who goes in alone comes out stone, or not at all.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Akakallis = {
	Zone = "Labyrinth",
	Name = "Akakallis",
	Title = "Priestess of the Horns",
	Role = "Quest",
	Position = v(-352, 268),
	Yaw = 140,
	Look = "Akakallis, a tall, grave Minoan priestess in a flounced tiered skirt of saffron and sea-blue over a tight embroidered bodice, a snake coiled around each bare forearm, her dark hair piled high under a gold diadem of horns, carrying a smoking bronze censer of sea-incense.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_WARM, Robe = rgb(226, 170, 60), Trim = rgb(40, 120, 160), Accent = rgb(140, 230, 210),
		Head = "Veil", Prop = "Censer",
	},
	Portrait = { Kind = "Npc", Id = "Akakallis", Glyph = "A", Color = rgb(140, 230, 210) },
	Ambient = {
		"The horns of consecration face the dawn. All of them, everywhere on Crete. They have nothing to face now.",
		"Breathe the incense. It smells of the sea before the sea was angry.",
		"The snakes are calm. That is good. When the snakes are restless, the maze is hungry.",
	},
	Dialog = {
		Root = {
			First = {
				"Stop. Let me look at you. ...Yes. The snakes like you. That is rarer than it should be.",
				"I am Akakallis, priestess of the Horns, keeper of the rites of the bull and the double axe. Most of my temple is underwater. I keep the rites anyway.",
			},
			Lines = {
				{ Text = "The heart of the maze is a door, and it is open. I can smell the fire through it from here.", If = { NotDone = "lb_maze" } },
				{ Text = "You have stood at the heart and come back. Few can say that. Fewer still come back with their own face.", If = { Done = "lb_maze" } },
			},
			Choices = {
				{ Id = "horns", Text = "What are the horns of consecration?", Goto = "horns" },
				{ Id = "zodd", Text = "Who guards the door?", Goto = "zodd" },
			},
		},
		horns = {
			Lines = {
				"Two stone horns on every altar, every rooftop, every gate, so the bull of the sky can rest between them at sunrise.",
				"When the dawns were stolen, the horns cracked, one after another, as if the bull had stopped believing in them. Raise them, and the old wards wake.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		zodd = {
			Lines = {
				"Zodd. The Immortal, he calls himself, and no one has yet proved him a liar. A beast with a man's laugh and a bat's wings, who loves nothing but a good fight.",
				"She Who Rises set him at the door to the deep. Not because he serves her. Because she promised him that everyone worth fighting would come that way.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Myrtilos = {
	Zone = "Labyrinth",
	Name = "Myrtilos",
	Title = "Harbour Trader",
	Role = "Merchant",
	Position = v(-262, 268),
	Yaw = -90,
	Look = "Myrtilos, a round, sun-darkened Cretan harbour trader with a curly grey beard and a gold earring, in a striped blue-and-white sailor's tunic under a salt-faded red cloak, a sea-cap on his head and a net bag of amphorae, octopus jars and bronze ingots slung over his shoulder.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_MID, Robe = rgb(60, 110, 170), Trim = rgb(236, 232, 220), Accent = rgb(200, 70, 56),
		Head = "Cap", Prop = "Jar",
	},
	Portrait = { Kind = "Npc", Id = "Myrtilos", Glyph = "⚖", Color = rgb(240, 196, 92) },
	Ambient = {
		"Octopus! Wine! Bronze from Cyprus! Only one of those is still wet!",
		"I lost a ship to the sirens last month. And a crew. And a very good hat.",
		"The harbour is fine. The harbour is excellent. It's everything past the harbour that's the problem.",
	},
	Dialog = {
		Root = {
			First = {
				"A customer from beyond the sea! You don't smell of brine, so you didn't swim. Myrtilos, last honest trader in Amnisos. Also the last trader.",
				"I buy what the maze spits out and I sell what keeps you from joining it. Fair prices. Well. Prices.",
			},
			Lines = { "Back with all your fingers, and none of them stone! Let's see what you've brought." },
			Choices = {
				{ Id = "shop", Text = "Show me your wares.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } },
			},
		},
	},
}

defs.LabyrinthBoard = {
	Zone = "Labyrinth",
	Name = "Tide-Stele",
	Title = "Notices of Amnisos",
	Role = "Bounty",
	Position = v(-286, 212),
	Yaw = 0,
	Look = "A tall weathered limestone stele painted with faded Minoan spirals and leaping dolphins, barnacles crusting its foot, clay bounty tablets hung on cords from bronze pegs and a pair of small stone horns on its crown.",
	Figure = { Kind = "Board", Robe = rgb(222, 208, 176), Trim = rgb(60, 120, 160), Accent = rgb(200, 70, 56) },
	Portrait = { Kind = "Npc", Id = "LabyrinthBoard", Glyph = "!", Color = rgb(90, 230, 220) },
	Dialog = {
		Root = {
			Lines = {
				"Notices of Amnisos, pressed fresh into clay at every turning of the tide (UTC).",
				"Bounties paid on return, to the stele. -- Deukalion, Prince of Knossos",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- Cinderwatch (Gehenna, the Burning Marches; brass walls x -430..-230, z 170..330, waypoint (-295, 255))
-- (wave 5, zones builder: Chapter VII and the Marches' side questlines)
----------------------------------------------------------------------------------------------------

local SKIN_ASH = rgb(168, 150, 140) -- the shades and the fallen of the Marches
local SKIN_IMP = rgb(184, 74, 52) -- imp-red

defs.Virgil = {
	Zone = "Gehenna",
	Name = "Virgil",
	Title = "Guide of the Lost",
	Role = "Quest",
	Position = v(-350, 226),
	Yaw = 10,
	Look = "Virgil, the shade of an old Roman poet, gaunt and calm with a laurel wreath on his grey cropped hair, wearing a long ash-white toga with a faded purple border over a plain tunic, a scroll case on a strap across his chest and a reed pen behind one ear, his edges faintly translucent like smoke.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_ASH, Robe = rgb(222, 214, 200), Trim = rgb(110, 60, 120), Accent = rgb(120, 170, 80),
		Head = "Bald", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "Virgil", Glyph = "V", Color = rgb(255, 170, 90) },
	Ambient = {
		"Through me the way into the woeful city. I wrote that. I did not expect to keep the gate.",
		"Every soul who comes through that door asks me the way out. I have only ever known the way in.",
		"Moloch's furnace roars louder every night. He is cooking something, and it smells of morning.",
	},
	Dialog = {
		Root = {
			First = {
				"Ah. A living traveller, with daylight still on the soles of your feet. It has been a long time since I have guided one of those.",
				"I am Virgil. Once a poet of Rome, now a shade who walks the Marches and points the lost toward the least terrible road. Cinderwatch is mine to keep, as much as anything is.",
			},
			Lines = {
				{ Text = "Moloch sits in his furnace at the head of the burning road, and the dawns go into his belly one by one. Every night the sky here gets a little brighter, and a little worse.", If = { NotDone = "gh_moloch" } },
				{ Text = "The furnace is cold. For the first time in an age, the Marches are only on fire in the ordinary way. Thank you, Godforged.", If = { Done = "gh_moloch" } },
			},
			Choices = {
				{ Id = "marches", Text = "What is this place?", Goto = "marches" },
				{ Id = "moloch", Text = "Who is Moloch?", Goto = "moloch" },
			},
		},
		marches = {
			Lines = {
				"Gehenna, the Burning Marches: the outer country of Hell, where the fallen keep their border forts and the damned work their furnaces.",
				"Cinderwatch was built by exiles: souls who refused their sentence, and a few angels who refused theirs. Brass walls, bad water, good company. One learns to be grateful.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		moloch = {
			Lines = {
				"An old god of the fire-pit, who was fed children once and has never lost the appetite. Now he is fed something stranger.",
				"She Who Rises carried the stolen dawns through the Labyrinth's door, and Moloch burns them in his belly, hammering them into one crown. A Morning Crown, for the Morning Star.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Abaddona = {
	Zone = "Gehenna",
	Name = "Abaddona",
	Title = "The Penitent Fallen",
	Role = "Quest",
	Position = v(-352, 268),
	Yaw = 140,
	Look = "Abaddona, a tall fallen angel with soot-dark skin and long silver hair, two great wings scorched down to black quills and ember-edged feathers folded behind her, wearing a torn penitent's robe of dusty grey sackcloth bound with a brass chain at the waist, a cracked halo of dull gold hanging round her neck like a pendant.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_ASH, Robe = rgb(120, 116, 112), Trim = rgb(200, 160, 70), Accent = rgb(255, 140, 60),
		Head = "Veil", Prop = "Censer",
	},
	Portrait = { Kind = "Npc", Id = "Abaddona", Glyph = "A", Color = rgb(255, 196, 120) },
	Ambient = {
		"I fell with the rest. I was the only one who looked back.",
		"The wings will not heal. I have stopped asking them to.",
		"Pray if you like. Down here the prayers come back as smoke, but they do go up.",
	},
	Dialog = {
		Root = {
			First = {
				"You are looking at the wings. Everyone does. They burned on the way down, and they have not finished burning.",
				"I am Abaddona. I followed the Morning Star when he fell, and I have been sorry every day since. The exiles of Cinderwatch let me stay. I try to be useful.",
			},
			Lines = {
				{ Text = "The abishai were my brothers once. Now they roost in the west and dive on anything that still has hope in it.", If = { NotDone = "gh_citadel" } },
				{ Text = "The Brass Citadel is quiet. I did not think I would ever hear it quiet. It sounds almost like a church.", If = { Done = "gh_citadel" } },
			},
			Choices = {
				{ Id = "fall", Text = "Why did you fall?", Goto = "fall" },
				{ Id = "star", Text = "Tell me about the Morning Star.", Goto = "star" },
			},
		},
		fall = {
			Lines = {
				"Because he was beautiful, and because he asked. That is the whole of it. It is a poor reason and a very common one.",
				"The others hardened as they fell. I only broke. Virgil says breaking is the start of something. Virgil is kind, and a poet, so I believe half of it.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
		star = {
			Lines = {
				"He was the first light of the first morning, before he fell. He has never forgiven the sky for rising without him.",
				"If he wears a crown made of every dawn there is, then there will be no more mornings anywhere, only him, shining. She Who Rises calls that a sunrise that never ends. I call it a very long night.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Gorrim = {
	Zone = "Gehenna",
	Name = "Gorrim",
	Title = "Brass-Monger",
	Role = "Merchant",
	Position = v(-262, 268),
	Yaw = -90,
	Look = "Gorrim, a short, pot-bellied, red-skinned imp with curling black ram's horns and a forked tail, grinning with too many teeth, wearing a gaudy orange-and-gold brocade waistcoat over bare arms, a brass monocle, a dozen jangling coin purses on his belt and an overstuffed pack of brass trinkets, chains and sealed jars.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_IMP, Robe = rgb(220, 120, 40), Trim = rgb(230, 190, 80), Accent = rgb(60, 40, 40),
		Head = "Cap", Prop = "Pack",
	},
	Portrait = { Kind = "Npc", Id = "Gorrim", Glyph = "⚖", Color = rgb(255, 150, 70) },
	Ambient = {
		"Brass! Chains! Slightly used souls! No, wait, the souls are a joke. Mostly.",
		"Everything's fire-proof, friend. Down here, that's the only warranty that matters.",
		"I give honest weight! On the second scale. The first scale's for tourists.",
	},
	Dialog = {
		Root = {
			First = {
				"A customer! A living customer, with living money! Gorrim, brass-monger, at your service and very much at your purse.",
				"Don't mind the horns. I'm an exile, same as everyone here. Got thrown out of the Brass Citadel for undercharging. True story. Mostly.",
			},
			Lines = { "Back again? Wonderful. Prices have gone up. Prices always go up. It's Hell." },
			Choices = {
				{ Id = "shop", Text = "Show me your wares.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } },
			},
		},
	},
}

defs.GehennaBoard = {
	Zone = "Gehenna",
	Name = "Writ-Chain",
	Title = "Writs of Cinderwatch",
	Role = "Bounty",
	Position = v(-286, 212),
	Yaw = 0,
	Look = "A heavy blackened brass post hung with clanking chains, brass writ-plates riveted along them with scratched bounty notices, a soot-stained iron brazier glowing at its foot.",
	Figure = { Kind = "Board", Robe = rgb(150, 110, 60), Trim = rgb(60, 50, 46), Accent = rgb(255, 130, 50) },
	Portrait = { Kind = "Npc", Id = "GehennaBoard", Glyph = "!", Color = rgb(255, 150, 70) },
	Dialog = {
		Root = {
			Lines = {
				"Writs of Cinderwatch, struck fresh at every turning of the day (UTC). The ink is fire-proof.",
				"Paid in brass on return, at the chain. -- Virgil, for the exiles",
			},
			Choices = {},
		},
	},
}

----------------------------------------------------------------------------------------------------
-- The Waygate worlds (wave 5, zones builder): Penitent's Haven (Pandemonium; walled sanctuary x -430..-230,
-- z 170..330 inside Hell's capital, waypoint (-295, 255), Waygate (-330, 302)), the endgame hub
----------------------------------------------------------------------------------------------------

defs.Beatrice = {
	Zone = "Pandemonium",
	Name = "Beatrice",
	Title = "Light in the Deep",
	Role = "Quest",
	Position = v(-350, 226),
	Yaw = 10,
	Look = "Beatrice, a calm young Florentine woman who glows softly from within, in a flowing gown of pale rose and gold-white with a mantle of deep green, a crown of white olive leaves on her loose auburn hair and a small steady flame cupped in her hands like a lamp.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Skin = SKIN_FAIR, Robe = rgb(226, 170, 170), Trim = rgb(54, 110, 76), Accent = rgb(255, 226, 160),
		Head = "Veil", Prop = "Lantern",
	},
	Portrait = { Kind = "Npc", Id = "Beatrice", Glyph = "B", Color = rgb(255, 220, 160) },
	Ambient = {
		"Even here, a little light is enough to read by. Remember that.",
		"Every soul in this Haven turned around once. That is all repentance is: turning around.",
		"The city sings to its Throne. Listen long enough and you'll hear the sins keeping time.",
	},
	Dialog = {
		Root = {
			First = {
				"You came down through the fire and you still carry morning on your back. Virgil said you would. He is rarely wrong, and never about people.",
				"I am Beatrice. Heaven lent me to the lost a long time ago and never asked for me back. Welcome to Penitent's Haven, the one quiet street in Pandemonium.",
			},
			Lines = {
				{ Text = "The Morning Crown is up on the Throne of Sin. Seven sigils bind the city to it, and Lucifer is waiting for his dawn.", If = { NotDone = "pd_lucifer" } },
				{ Text = "The Throne is empty and the dawns are home. Look up, Godforged. Even Hell has a sky, for a moment.", If = { Done = "pd_lucifer" } },
			},
			Choices = {
				{ Id = "city", Text = "What is Pandemonium?", Goto = "city" },
				{ Id = "star", Text = "Who is the Morning Star?", Goto = "star" },
			},
		},
		city = {
			Lines = {
				"The capital of every fall. The proud built the spires, the greedy paved the plazas, and the wrathful keep the walls.",
				"Seven plazas, one for each sin. Each holds a sigil, and every sigil pours its sin up the stair into the Throne. Break them, and he sits on a cold chair.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
		star = {
			Lines = {
				"Lucifer was the brightest morning there ever was. He fell, and he has wanted to rise ever since.",
				"She Who Rises is the last of his light, broken off and sent up to gather every dawn in the world. With the Crown on his brow, he would rise and never set. One morning, forever, and nothing after it.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

defs.Cassiel = {
	Zone = "Pandemonium",
	Name = "Cassiel",
	Title = "Angel of Tears",
	Role = "Quest",
	Position = v(-352, 268),
	Yaw = 140,
	Look = "Cassiel, a tall, gaunt angel in a long robe of storm-grey silk banded with tarnished silver, his great wings ash-grey and drooping, silver tear-tracks shining on his dark cheeks, a hood drawn over close-cropped white hair and a crystal censer of gathered tears swinging from one hand.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = SKIN_DARK, Robe = rgb(112, 116, 132), Trim = rgb(186, 190, 200), Accent = rgb(150, 200, 255),
		Head = "Hood", Prop = "Censer",
	},
	Portrait = { Kind = "Npc", Id = "Cassiel", Glyph = "C", Color = rgb(160, 200, 255) },
	Ambient = {
		"Nobody weeps in Hell. That is the cruellest thing about it. So I weep for them.",
		"I came down for one soul. I have stayed for ten thousand.",
		"Do not look at the Throne too long. It looks back, and it is very good at being looked at.",
	},
	Dialog = {
		Root = {
			First = {
				"Forgive me. I am not usually so wet. Cassiel. I keep the tears of the lost, the ones they cannot cry for themselves.",
				"I came down to fetch a single soul who called out for help. I found a city of them. So I built them a street with a door, and called it a Haven.",
			},
			Lines = {
				{ Text = "The sigils hum all night. Every one of them is a sin someone could not put down.", If = { NotDone = "pd_pride" } },
				{ Text = "The plazas are quiet. Some of the souls out there are looking up for the first time in an age.", If = { Done = "pd_pride" } },
			},
			Choices = {
				{ Id = "tears", Text = "Why gather tears?", Goto = "tears" },
			},
		},
		tears = {
			Lines = {
				"A tear is the beginning of turning around. In Hell, the souls forget how to begin.",
				"I keep them in the urns of the Court of the Fallen, where the princes cannot be bothered to look. Some day every soul here will want theirs back.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.Mephisto = {
	Zone = "Pandemonium",
	Name = "Mephisto",
	Title = "Broker of Bargains",
	Role = "Merchant",
	Position = v(-262, 268),
	Yaw = -90,
	Look = "Mephisto, a lean, dapper devil with ash-red skin and small swept-back horns, a waxed black goatee and a crooked grin, wearing a crimson doublet slashed with black silk under a short velvet cape, a feathered black cap, ruffled lace cuffs and a long rolled contract tied with a red ribbon.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Skin = rgb(176, 84, 72), Robe = rgb(150, 30, 40), Trim = rgb(30, 24, 30), Accent = rgb(240, 196, 92),
		Head = "Cap", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "Mephisto", Glyph = "⚖", Color = rgb(240, 196, 92) },
	Ambient = {
		"Everything has a price! Most of it is very reasonable! Read the small print!",
		"I'm allowed in the Haven on a technicality. I wrote the technicality.",
		"Soul? No, no, I only take coin now. Souls have gone terribly out of fashion.",
	},
	Dialog = {
		Root = {
			First = {
				"A living customer! In Pandemonium! Mephisto, broker, dealer, purveyor of fine bargains, at your service, and only ever at your service.",
				"The saints let me trade here because I am the only honest merchant in the city. Honest, Godforged, means I always tell you the price. Eventually.",
			},
			Lines = {
				{ Text = "Mind the plazas. A dead customer is a terrible waste of a good ledger.", If = { NotDone = "pd_lucifer" } },
				{ Text = "You cast down the Morning Star. Business will be dreadful for a while. I couldn't be happier. I mean that roughly half.", If = { Done = "pd_lucifer" } },
			},
			Choices = {
				{ Id = "shop", Text = "Show me your wares.", Icon = "⚖", Action = { Kind = "Shop", Vendor = "Merchant" } },
				{ Id = "deal", Text = "What do you really want?", Goto = "deal" },
			},
		},
		deal = {
			Lines = {
				"What every broker wants: a market. If Lucifer wears that crown there will be one morning, one sky, one king, and nobody left to haggle with.",
				"So, purely as a matter of business, I am on your side. Don't tell anyone. It's terrible for my reputation.",
			},
			Choices = { { Id = "back", Text = "Something else.", Goto = "Root" } },
		},
	},
}

defs.PandemoniumBoard = {
	Zone = "Pandemonium",
	Name = "Ledger of Sins",
	Title = "Contracts of the Haven",
	Role = "Bounty",
	Position = v(-286, 212),
	Yaw = 0,
	Look = "A tall black-iron lectern in the shape of a folded-winged angel holding up a huge open ledger, its pages crowded with red-inked contracts, wax seals and quills, a small violet soul-flame burning in a lantern at its feet.",
	Figure = { Kind = "Board", Robe = rgb(48, 40, 54), Trim = rgb(150, 30, 40), Accent = rgb(200, 90, 255) },
	Portrait = { Kind = "Npc", Id = "PandemoniumBoard", Glyph = "!", Color = rgb(210, 140, 255) },
	Dialog = {
		Root = {
			Lines = {
				"The Ledger of Sins. Each day the page turns (UTC) and new contracts are written against the city's worst.",
				"Hunt the plazas, the proud and the Throne itself. Paid on return, to the Ledger. -- Beatrice, for the Haven",
			},
			Choices = {},
		},
	},
}

-- Endgame (ONLINE.md "Endgame loops"): the Rift Warden keeps the Rift Obelisk in Helios' Rest (south-east of the
-- plaza, by the wall); RiftService builds the obelisk beside her and Controllers/Online/RiftUi opens on "Rift".
defs.RiftWarden = {
	Zone = "Outskirts",
	Name = "Seshat",
	Title = "Warden of the Rift Obelisk",
	Role = "Flavour",
	Position = v(-296, 322),
	Yaw = 0,
	Look = "Seshat, a tall Egyptian scribe-priestess in a violet leopard-spotted robe over white linen, a seven-pointed star crowning her headdress, a reed pen and a glowing star-chart scroll in her hands.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Body = "Akakallis", BodyTint = rgb(236, 226, 255), Skin = SKIN_WARM, Robe = rgb(76, 48, 128), Trim = rgb(214, 162, 52), Accent = rgb(190, 130, 255),
		Head = "Nemes", Prop = "SunStaff", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "RiftWarden", Glyph = "◆", Color = rgb(190, 130, 255) },
	Ambient = {
		"The obelisk hums. Something on the other side is counting.",
		"Every rift is a wound in the measure of things. I keep the tally.",
		"Faster, champion. The rift closes whether you are done or not.",
	},
	Dialog = {
		Root = {
			First = {
				"You hear it too, then. The obelisk sings when the rifts open.",
				"I am Seshat. I measure what cannot be measured: how deep a rift runs, and how fast a hero can run it.",
			},
			Lines = {
				"The obelisk is awake. Will you open a rift?",
			},
			Choices = {
				{ Id = "rift", Text = "Open the Rift Obelisk. (Rifts)", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Rift" } },
				{ Id = "what", Text = "What are the rifts?", Goto = "what" },
			},
		},
		what = {
			Lines = {
				"Tears in the dungeons under the world. Each one is a little deeper than the last.",
				"Slay what lives there until the rift's guardian notices you, then slay the guardian. Do it before the obelisk's light runs out and a deeper rift opens for you.",
				"Your name goes on the obelisk, for everyone to see. Each season the stone is wiped clean.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

-- Duels and the Coliseum (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass"): the Lanista on the west side
-- of Helios' Rest sends heroes to the ranked arena (DuelService ColiseumJoin; Controllers/Online/DuelUi opens on
-- "Coliseum") and explains duels.
defs.Coliseum = {
	Zone = "Outskirts",
	Name = "Brennus",
	Title = "Lanista of the Coliseum",
	Role = "Flavour",
	Position = v(-420, 258),
	Yaw = 60,
	Look = "Brennus, a broad, scarred Gaulish lanista with a grey braided beard, a crimson cloak over a bronze muscle cuirass, a laurel crown of hammered gold and a wooden training sword tucked under his arm.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Body = "Deukalion", Skin = SKIN_MID, Robe = rgb(150, 36, 40), Trim = rgb(214, 162, 52), Accent = rgb(255, 120, 90),
		Head = "Helm", Prop = "WoodSword",
	},
	Portrait = { Kind = "Npc", Id = "Coliseum", Glyph = "⚔", Color = rgb(255, 120, 90) },
	Ambient = {
		"The sand is raked, the crowd is restless. Who fights today?",
		"Two heroes, one ring, no excuses. That's a duel.",
		"Glory isn't found in the dunes, champion. It's found in front of a crowd.",
	},
	Dialog = {
		Root = {
			First = {
				"Ha! Look at those shoulders. You've the build of a crowd-pleaser.",
				"I am Brennus. I send fighters to the Coliseum, where heroes test themselves against other heroes, and the crowd decides who is remembered.",
			},
			Lines = {
				"Well, champion? The sand is waiting.",
			},
			Choices = {
				{ Id = "coliseum", Text = "Send me to the Coliseum. (Ranked arena)", Icon = "⚔", Action = { Kind = "OpenScreen", Screen = "Coliseum" } },
				{ Id = "duels", Text = "How do duels work?", Goto = "duels" },
			},
		},
		duels = {
			Lines = {
				"Out here, any two heroes can settle a quarrel. Open the Social panel (P) and press DUEL beside a hero nearby, or type /duel and their name.",
				"If they accept, a ring is drawn around you both. Three, two, one, fight! The first brought to their knees loses. Nobody dies: I won't have it.",
				"Step out of the ring and you forfeit. Type /yield if your pride allows it.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

-- Housing and guilds (ONLINE.md "Guilds and housing"): the Housing Steward by the east gate of Helios' Rest opens the
-- housing panel (Controllers/Online/HousingUi on "OpenScreen" { Screen = "Housing" }) and the guild panel (GuildUi).
defs.HousingSteward = {
	Zone = "Outskirts",
	Name = "Djedi",
	Title = "Steward of the Godforged Homes",
	Role = "Flavour",
	Position = v(-268, 298),
	Yaw = -60,
	Look = "Djedi, a portly, cheerful Egyptian steward in a striped blue-and-gold linen kilt and shawl, a heavy ring of bronze keys on his belt, a rolled papyrus floor plan under one arm and a reed pen behind his ear.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Body = "Myrtilos", BodyTint = rgb(236, 240, 255), Skin = SKIN_MID, Robe = rgb(48, 78, 160), Trim = rgb(214, 162, 52), Accent = rgb(255, 200, 90),
		Head = "Wrap", Prop = "Scroll",
	},
	Portrait = { Kind = "Npc", Id = "HousingSteward", Glyph = "◆", Color = rgb(255, 200, 90) },
	Ambient = {
		"Rooms beyond the waygate! Cool floors, warm braziers, no sand in your boots!",
		"A home for every Godforged. Trophies not included. Slay those yourself.",
		"Founding a guild? Every banner needs a hall to hang in.",
	},
	Dialog = {
		Root = {
			First = {
				"Ah, a Godforged without a roof! Djedi, steward of the homes beyond the waygate, at your service.",
				"Every hero gets a room of their own. Bare stone at first, mind you. Furnish it as you please: I sell tables, rugs, banners, braziers... and pedestals for the trophies of the beasts you've slain.",
			},
			Lines = { "Home, sweet home? Or business?" },
			Choices = {
				{ Id = "home", Text = "Take me to my home. (Housing)", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "Housing" } },
				{ Id = "guild", Text = "I want to found or manage a guild.", Icon = "★", Action = { Kind = "OpenScreen", Screen = "Guild" } },
				{ Id = "how", Text = "How do homes work?", Goto = "how" },
			},
		},
		how = {
			Lines = {
				"From any town, step through to your home. Buy furniture, press BUILD and set each piece on the floor grid. R turns it.",
				"Slay a world boss or a zone boss and its trophy is yours to set on a pedestal. Friends and party members may visit, unless you lock the door.",
				"Walk out through the glowing doorway and you're back where you left.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

-- Fishing (ONLINE.md "Gathering, fishing, professions"): the fishmonger by the oasis pool of Helios' Rest buys fish,
-- sells lures and hands out the daily catch (ProfessionService; Controllers/Online/ProfessionsUi opens on "Fishmonger").
defs.Fishmonger = {
	Zone = "Outskirts",
	Name = "Old Hapu",
	Title = "Fishmonger",
	Role = "Merchant",
	Position = v(-430, 236),
	Yaw = 53,
	Look = "Old Hapu, a wiry, sun-browned Egyptian fisherman with a white stubble beard, a faded reed sun hat, a rolled-up linen kilt, a woven fish basket on his hip and a long reed fishing pole over his shoulder.",
	Gender = "male",
	Figure = {
		Kind = "Figure", Body = "Gonbei", BodyTint = rgb(255, 248, 232), Skin = SKIN_DARK, Robe = rgb(196, 182, 150), Trim = rgb(70, 130, 170), Accent = rgb(120, 200, 255),
		Head = "Cap", Prop = "Spear",
	},
	Portrait = { Kind = "Npc", Id = "Fishmonger", Glyph = "▼", Color = rgb(120, 200, 255) },
	Ambient = {
		"Fresh from the pool! Well. Fresh-ish.",
		"The koi bite at dawn. The whiskerfish at night. The sandals bite whenever they like.",
		"Patience, champion. The water rewards patience. And lures. Mostly lures.",
	},
	Dialog = {
		Root = {
			First = {
				"Hm? Another Godforged. You lot fight everything that moves. Ever tried waiting for it to come to you?",
				"Hapu. I've fished this pool since before the walls went up. Anywhere the water ripples, you can cast: stand at the bank and press the button. When the bobber goes under, strike!",
				"Bring me what you catch. I pay fair, and I'll always want something particular for my table.",
			},
			Lines = { "Biting today?" },
			Choices = {
				{ Id = "trade", Text = "Let's trade fish. (Sell, lures, today's catch)", Icon = "▼", Action = { Kind = "OpenScreen", Screen = "Fishmonger" } },
				{ Id = "how", Text = "How do I land the big ones?", Goto = "how" },
			},
		},
		how = {
			Lines = {
				"When it bites, hook it fast. Then it fights: reel when it slackens, ease off when it pulls. Keep the line in the green.",
				"Too much tension and the line snaps. Too little and it shakes free.",
				"Some fish only rise at night, some at dawn or dusk, some in strange weather. And every water has one giant. Bring me a trophy and I'll buy you a drink.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

-- Group content (ONLINE.md "Dungeon Finder" / "Raids"): Melinoe, by the Waygate of Helios' Rest, trades Umbral
-- Shards (the Halls of Erebus' currency, RaidService) for the Raiment of the Unlit (OpenScreen "UmbralVendor":
-- Controllers/Online/RaidUi) and opens the Dungeon Finder (OpenScreen "Finder": Controllers/Online/FinderUi).
defs.UmbralVendor = {
	Zone = "Outskirts",
	Name = "Melinoë",
	Title = "Broker of Umbral Shards",
	Role = "Merchant",
	Position = v(-362, 334),
	Yaw = 20,
	Look = "Melinoë, a pale, half-shadowed goddess of ghosts in a layered black-and-saffron peplos, one side of her body ink-dark and one side moon-white, a silver lantern burning with violet flame in her hand.",
	Gender = "female",
	Figure = {
		Kind = "Figure", Body = "Kallista", BodyTint = rgb(226, 220, 240), Skin = rgb(214, 206, 220), Robe = rgb(28, 22, 44), Trim = rgb(214, 162, 52), Accent = rgb(170, 120, 255),
		Head = "Veil", Prop = "Lantern", Glow = true,
	},
	Portrait = { Kind = "Npc", Id = "UmbralVendor", Glyph = "◆", Color = rgb(170, 120, 255) },
	Ambient = {
		"Under the Underworld there is a darker hall. Erebus keeps it.",
		"Bring me shards of the unlit dark, and I will dress you in it.",
		"Go together. Nobody comes back from Erebus alone.",
	},
	Dialog = {
		Root = {
			First = {
				"You can see me? Then you have stood close to the dark already.",
				"I am Melinoë. I walk the border between the lit world and the halls beneath it, and I trade in what falls from the Unlit.",
			},
			Lines = {
				"Shards of the dark, champion. Have you brought me any?",
			},
			Choices = {
				{ Id = "shop", Text = "Show me your wares. (Umbral Shards)", Icon = "◆", Action = { Kind = "OpenScreen", Screen = "UmbralVendor" } },
				{ Id = "finder", Text = "Find me a group. (Dungeon Finder)", Icon = "⚔", Action = { Kind = "OpenScreen", Screen = "Finder" } },
				{ Id = "erebus", Text = "What are the Halls of Erebus?", Goto = "erebus" },
			},
		},
		erebus = {
			Lines = {
				"Before the gods, before the Titans, there was the dark between things. Erebus. He never died; he was only buried, under the Underworld.",
				"Ten heroes go in: two to hold him, two to keep the others breathing, six to cut. Fewer, and he will notice.",
				"He gives up his shards once a week. Whatever you take from him, I will turn into armour that remembers the dark.",
			},
			Choices = { { Id = "back", Text = "I have other questions.", Goto = "Root" } },
		},
	},
}

-- the main story's NPCs (Shared/Online/Story, ONLINE.md "Main Story"): gods in their champion bodies, story guides
-- and escorts (Spawn = false: StoryService places those itself)
do
	local ok, Story = pcall(require, script.Parent:WaitForChild("Story"))
	if ok and type(Story) == "table" and type(Story.Npcs) == "table" then
		for id, def in Story.Npcs do
			if defs[id] == nil then
				defs[id] = table.clone(def) -- a copy: this module stamps Id and freezes its own defs
			end
		end
	end
end

-- the Faction War's NPCs (Shared/Online/Factions, ONLINE.md "Factions"): Eris in Helios' Rest, the two camps'
-- quartermasters in the Sundered Fields
do
	local ok, Factions = pcall(require, script.Parent:WaitForChild("Factions"))
	if ok and type(Factions) == "table" and type(Factions.Npcs) == "table" then
		for id, def in Factions.Npcs do
			if defs[id] == nil then
				defs[id] = table.clone(def)
			end
		end
	end
end

-- ids from the table keys
for id, def in defs do
	def.Id = id
end

-- deep-freeze (nested tables included) so no module can change the shared data
local function deepFreeze(t: any): any
	if type(t) == "table" and not table.isfrozen(t) then
		for _, value in t do
			deepFreeze(value)
		end
		table.freeze(t)
	end
	return t
end

Npcs.Defs = deepFreeze(defs)

local byZone: { [string]: { any } } = {}
for _, def in Npcs.Defs do
	byZone[def.Zone] = byZone[def.Zone] or {}
	table.insert(byZone[def.Zone], def)
end
for _, list in byZone do
	table.sort(list, function(a, b)
		return a.Id < b.Id
	end)
end

function Npcs.ForZone(zoneId: string?): { any }
	return if zoneId then byZone[zoneId] or {} else {}
end

function Npcs.Get(id: any): any
	return if type(id) == "string" then Npcs.Defs[id] else nil
end

-- The stand-in figure table of a def (Figure; a wave 1-3 table-valued Look also counts), or an empty table.
function Npcs.FigureOf(def: any): any
	if type(def) ~= "table" then
		return {}
	end
	if type(def.Figure) == "table" then
		return def.Figure
	end
	return if type(def.Look) == "table" then def.Look else {}
end

return table.freeze(Npcs)
