-- Champion kits. Abilities map input slots to AbilityDefinitions ids.
-- Playable = false hides a definition from champion select (e.g. training targets).
-- Appearance replaces the player's avatar look so champions read clearly from the top-down camera:
--   Body (limb colour), Trim (torso colour), Accent (glowing crest colour), Monogram (HUD portrait text).

local AbilityDefinitions = require(script.Parent.AbilityDefinitions)

local champions = {
	Vex = {
		DisplayName = "Vex",
		Role = "Ranged Damage",
		MaxHealth = 210,
		MoveSpeed = 18,
		Appearance = {
			Body = Color3.fromRGB(46, 38, 82),
			Trim = Color3.fromRGB(92, 66, 160),
			Accent = Color3.fromRGB(190, 150, 255),
			Monogram = "V",
		},
		Abilities = {
			Primary = "VexShard",
			Secondary = "PiercingBolt",
			Q = "PrismWard",
			E = "ArcaneSnare",
			R = "AstralBarrage",
			Space = "PhaseShift",
		},
	},

	Bront = {
		DisplayName = "Bront",
		Role = "Melee Bruiser",
		MaxHealth = 265,
		MoveSpeed = 17,
		Appearance = {
			Body = Color3.fromRGB(88, 66, 48),
			Trim = Color3.fromRGB(160, 96, 44),
			Accent = Color3.fromRGB(255, 150, 60),
			Monogram = "B",
		},
		Abilities = {
			Primary = "BrontCleaves",
			Secondary = "AxeThrow",
			Q = "Bulwark",
			E = "Charge",
			R = "IronRally",
			Space = "BrontLeap",
		},
	},

	Nyx = {
		DisplayName = "Nyx",
		Role = "Mobile Skirmisher",
		MaxHealth = 200,
		MoveSpeed = 19.5,
		Appearance = {
			Body = Color3.fromRGB(26, 26, 36),
			Trim = Color3.fromRGB(52, 70, 78),
			Accent = Color3.fromRGB(120, 255, 200),
			Monogram = "N",
		},
		Abilities = {
			Primary = "ShadeCombo",
			Secondary = "NyxDagger",
			Q = "Fade",
			E = "UmbralHook",
			R = "Nightfall",
			Space = "EvasiveDash",
		},
	},

	Liora = {
		DisplayName = "Liora",
		Role = "Healer",
		MaxHealth = 190,
		MoveSpeed = 18,
		Appearance = {
			Body = Color3.fromRGB(40, 70, 58),
			Trim = Color3.fromRGB(205, 225, 210),
			Accent = Color3.fromRGB(130, 245, 170),
			Monogram = "L",
		},
		Abilities = {
			Primary = "VenomDart",
			Secondary = "MendingFlask",
			Q = "PurifyingFlash",
			E = "Petrify",
			R = "Tumble",
			Space = "Sanctuary",
		},
	},

	Korrin = {
		DisplayName = "Korrin",
		Role = "Melee Brawler",
		MaxHealth = 240,
		MoveSpeed = 18,
		Appearance = {
			Body = Color3.fromRGB(62, 38, 30),
			Trim = Color3.fromRGB(150, 62, 30),
			Accent = Color3.fromRGB(255, 140, 50),
			Monogram = "K",
		},
		Abilities = {
			Primary = "KorrinJab",
			Secondary = "SearingHaymaker",
			Q = "KindlingGuard",
			E = "CinderChain",
			R = "Eruption",
			Space = "BlazeRush",
		},
	},

	Thessa = {
		DisplayName = "Thessa",
		Role = "Ranged Mage",
		MaxHealth = 200,
		MoveSpeed = 18.5,
		Appearance = {
			Body = Color3.fromRGB(30, 34, 62),
			Trim = Color3.fromRGB(70, 120, 200),
			Accent = Color3.fromRGB(140, 210, 255),
			Monogram = "T",
		},
		Abilities = {
			Primary = "SparkBolt",
			Secondary = "ForkedLightning",
			Q = "StormWall",
			E = "PylonToss",
			R = "Thunderhead",
			Space = "StaticStep",
		},
	},

	Maren = {
		DisplayName = "Maren",
		Role = "Healer",
		MaxHealth = 195,
		MoveSpeed = 18,
		Appearance = {
			Body = Color3.fromRGB(28, 52, 86),
			Trim = Color3.fromRGB(60, 140, 205),
			Accent = Color3.fromRGB(130, 225, 255),
			Monogram = "M",
		},
		Abilities = {
			Primary = "TideOrb",
			Secondary = "Undertow",
			Q = "RiptideBubble",
			E = "Whirlpool",
			R = "HighTide",
			Space = "Surf",
		},
	},

	Mammon = {
		DisplayName = "Mammon",
		Role = "Alchemist Brawler",
		MaxHealth = 225,
		MoveSpeed = 17.5,
		Appearance = {
			Body = Color3.fromRGB(92, 34, 40),
			Trim = Color3.fromRGB(190, 140, 40),
			Accent = Color3.fromRGB(255, 218, 98),
			Monogram = "$",
		},
		Abilities = {
			Primary = "GildedRend",
			Secondary = "AlchemistsGamble",
			Q = "MidasHoard",
			E = "BlackTithe",
			R = "GildedPyre",
			Space = "CoinRush",
		},
	},

	Plutus = {
		DisplayName = "Plutus",
		Role = "Crystal Warden",
		MaxHealth = 235,
		MoveSpeed = 17,
		Appearance = {
			Body = Color3.fromRGB(64, 50, 88),
			Trim = Color3.fromRGB(89, 200, 255),
			Accent = Color3.fromRGB(173, 124, 249),
			Monogram = "◆",
		},
		Abilities = {
			Primary = "CovetousStaff",
			Secondary = "CrystalBarrage",
			Q = "CrystalBulwark",
			E = "AvariceAura",
			R = "Shatterquake",
			Space = "Burrow",
		},
	},

	TrainingDummy = {
		DisplayName = "Training Dummy",
		Role = "Target",
		Playable = false,
		MaxHealth = 150,
		MoveSpeed = 10,
		Abilities = {},
	},
}

for id, champion in champions do
	champion.Id = id
	if champion.Playable == nil then
		champion.Playable = true
	end
	for slot, abilityId in champion.Abilities do
		assert(AbilityDefinitions[abilityId], `Champion {id} slot {slot} references unknown ability {abilityId}`)
	end
	table.freeze(champion.Abilities)
	if champion.Appearance then
		table.freeze(champion.Appearance)
	end
	table.freeze(champion)
end

return table.freeze(champions)
