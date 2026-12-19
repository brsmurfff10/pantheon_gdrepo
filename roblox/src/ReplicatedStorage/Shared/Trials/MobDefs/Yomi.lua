-- Trials mob definitions for realm 3, "Yomi Shrine" (the Japanese underworld), ported from Myth
-- `scripts/world/mob_defs.gd` (kappa, tengu, jorogumo, jiangshi, kamaitachi, oni) and a boss built on the oni.
-- Returns { [mobId] = def } in exactly the Mobs.Defs format (field reference at the top of Shared/Trials/Mobs.lua);
-- the coordinator merges it into Mobs.Defs. Bodies: vfx/Roblox/TrialsRealm3Mobs.glb + MobKits/<MobId>.lua.
--
-- Balance: realm 3 sits ~1.5x realm 1's health and damage at equal roles (sand_wraith 36/14 -> kappa 54/21, golem
-- 140/34 slam -> oni 210/50, Golem Warden 900 -> Shuten-doji 1350); speeds, ranges and heights from Myth x3 (studs),
-- Impact from mob_defs "impact". Only existing attack Kinds / fields (MobService): Melee, Slam, Projectile, Dash,
-- Shockwave, Summon; Status only "Rooted" (as the Mummified Priest uses).

return {
	-- Melee fodder: a little river imp that waddles up and claws. Weak alone, comes in numbers.
	kappa = {
		Name = "Kappa",
		Role = "Melee",
		Archetype = "Chase",
		Health = 54, -- Myth 70 (x0.36 = 25, lifted to realm 3 fodder: sand_wraith 36 x1.5)
		Speed = 9.6, -- Myth 3.2 m/s
		Radius = 1.2,
		Height = 3.4, -- 1.11 m
		Aggro = 54, -- Myth 18 m
		Obols = { 3, 4 },
		Color = Color3.fromRGB(89, 153, 77),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 5,
				Angle = 100,
				MaxRange = 4,
				Windup = 0.6,
				Impact = 0.933,
				Damage = 21, -- sand_wraith 14 x1.5
				Cooldown = 1.5,
				Recover = 0.4,
			},
		},
	},

	-- Melee in packs: crow-headed ascetics that fan you away with a wall of wind (wide reach, knockback).
	tengu = {
		Name = "Tengu",
		PackRole = "Leader", -- the mountain goblin chief drives the wind-weasels
		Role = "Melee",
		Archetype = "Pack",
		Health = 75, -- anubite 50 x1.5
		Speed = 10.8, -- Myth 3.6 m/s
		Radius = 1.5,
		Height = 5.5, -- 1.82 m
		Aggro = 66, -- Myth 22 m
		Obols = { 3, 4 },
		Color = Color3.fromRGB(38, 38, 51),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 9, -- Myth reach 3 m: the fan's gust
				Angle = 90,
				MaxRange = 7.5,
				Windup = 0.75,
				Impact = 0.7,
				Damage = 24, -- anubite 16 x1.5
				Cooldown = 1.8,
				Recover = 0.45,
				Knockback = { Distance = 7, Duration = 0.25 }, -- Myth mech "knock" 2.5 m
			},
		},
	},

	-- Ranged kiter: the spider-woman keeps her distance and spits silk down a telegraphed line; a hit webs your feet
	-- (Myth "web" root). Weak bite if cornered.
	jorogumo = {
		Name = "Jorogumo",
		PackRole = "Archer",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 39, -- priest 26 x1.5
		Speed = 9, -- Myth 3.4 m/s, a touch slower so she can be caught
		Radius = 1.5,
		Height = 5.3, -- 1.77 m
		Aggro = 66, -- Myth 22 m
		Obols = { 3, 5 },
		Color = Color3.fromRGB(153, 64, 89),
		KeepRange = { Min = 15, Max = 33 }, -- Myth ranged 11 m
		AttackOrder = { "Silk", "Basic" },
		Attacks = {
			Silk = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 42,
				Radius = 1.3,
				Range = 48,
				Windup = 1.0,
				Impact = 0.5,
				Damage = 22, -- priest bolt 15 x1.5
				Cooldown = 2.6,
				Recover = 0.3,
				Status = { Name = "Rooted", Duration = 1.0 }, -- Myth web root 1.5 s, shortened
				Color = Color3.fromRGB(242, 242, 230), -- Myth shot_color
			},
			Basic = {
				Kind = "Melee",
				Range = 5.5,
				Angle = 90,
				MaxRange = 4.5,
				Windup = 0.7,
				Impact = 0.5,
				Damage = 12, -- priest 8 x1.5
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- Charger: the hopping corpse telegraphs a long line and bounds down it, arms out (stops on the first body,
	-- knocks it back). It drinks the qi of the fallen: heals when another mob dies near it (Myth mech "drain").
	jiangshi = {
		Name = "Jiangshi",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 60, -- ammit 40 x1.5
		Speed = 8.4, -- Myth 2.6 m/s (x3 = 7.8), lifted a little: it closes the rest with its hop
		Radius = 1.4,
		Height = 5.7, -- 1.91 m
		Aggro = 60,
		Obols = { 3, 5 },
		Color = Color3.fromRGB(153, 38, 38),
		Devour = { Radius = 18, HealPct = 0.2, Cooldown = 6 },
		AttackOrder = { "Hop", "Basic" },
		Attacks = {
			Hop = {
				Kind = "Dash",
				MinRange = 9,
				MaxRange = 27,
				NeedsSight = true,
				Speed = 38,
				Length = 27,
				Width = 4.2,
				Windup = 0.9,
				Impact = 1.333,
				Damage = 33, -- ammit charge 22 x1.5
				Cooldown = 6,
				Recover = 0.8, -- lands stiff: the window to punish it
				StopOnHit = true,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.75,
				Impact = 1.333,
				Damage = 22, -- ammit 15 x1.5
				Cooldown = 1.8,
				Recover = 0.4,
			},
		},
	},

	-- Fast: a sickle-pawed weasel on a whirlwind; darts in from mid range (a quick, narrow lunge) and slashes.
	kamaitachi = {
		Name = "Kamaitachi",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Chase",
		Health = 66, -- serpopard 46 x1.5 (a little under: it is the quickest thing in the realm)
		Speed = 13.2, -- Myth 4.4 m/s
		Radius = 1.4,
		Height = 4.2, -- 1.39 m
		Aggro = 72, -- Myth 24 m
		Obols = { 3, 5 },
		Color = Color3.fromRGB(191, 153, 102),
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 9,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 48,
				Length = 22,
				Width = 3.6,
				Windup = 0.55,
				Impact = 0.533,
				Damage = 30, -- serpopard lunge 22 x1.4
				Cooldown = 5,
				Recover = 0.4,
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 110,
				MaxRange = 5,
				Windup = 0.6,
				Impact = 0.533,
				Damage = 20, -- serpopard 15 x1.35, faster swing
				Cooldown = 1.4,
				Recover = 0.35,
			},
		},
	},

	-- Bruiser: the crimson ogre; a heavy club swing and a telegraphed ground-breaking slam round itself.
	oni = {
		Name = "Oni",
		PackRole = "Bulwark", -- the Oni King's iron-club wall
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 210, -- golem 140 x1.5
		Speed = 6.6, -- Myth 2.2 m/s
		Radius = 2.6,
		Height = 8.8, -- 2.93 m
		Aggro = 54, -- Myth 18 m
		Obols = { 6, 12 },
		Color = Color3.fromRGB(191, 38, 26),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 10,
				MaxRange = 8,
				Windup = 1.05,
				Impact = 1.0, -- the Slam clip's hit frame (MobKits/Extra)
				Damage = 50, -- golem 34 x1.5
				Cooldown = 5,
				Recover = 0.6,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 9, -- Myth reach 2.4 m + the club
				Angle = 120,
				MaxRange = 8,
				Windup = 0.8,
				Impact = 0.6,
				Damage = 33, -- golem 22 x1.5
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- Realm 3 boss: Shuten-doji, King of the Oni -- an oni at x1.85 (BodyOf / BodyScale, like the Golem Warden).
	-- (Myth's gashadokuro was the first pick, but its 1.7M-triangle bone-pile body can't be decimated to a
	-- skinned Roblox mesh -- it shreds -- so the boss reuses the oni body.)
	-- Phase 1: club swipes and ground slams. Phase 2 (below 60%): it calls kappa out of the dark and shakes the floor
	-- in expanding rings. Phase 3 (below 25%): faster everything plus a long telegraphed rampage across the hall.
	shuten_doji = {
		Name = "Shuten-doji",
		Role = "Boss",
		Archetype = "Bruiser",
		Boss = true,
		BodyOf = "oni", -- MobBody draws the oni mesh at BodyScale
		BodyScale = 1.85,
		Health = 1350, -- Golem Warden 900 x1.5, before TrialService's room / party scaling
		Speed = 6.6,
		Radius = 5,
		Height = 16.3,
		Aggro = 200,
		Obols = { 60, 90 },
		Color = Color3.fromRGB(150, 20, 30),
		AttackOrder = { "Rampage", "Summon", "Quake", "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 14,
				MaxRange = 11,
				Windup = 1.25,
				Impact = 1.0, -- the Slam clip's hit frame (MobKits/Extra)
				Damage = 54, -- warden 36 x1.5
				Cooldown = 5.5,
				Recover = 0.7,
				Knockback = { Distance = 9, Duration = 0.3 },
			},
			Basic = {
				Kind = "Melee",
				Range = 15,
				Angle = 120,
				MaxRange = 13,
				Windup = 0.95,
				Impact = 0.6,
				Damage = 36, -- warden 24 x1.5
				Cooldown = 2.2,
				Recover = 0.6,
			},
			Quake = {
				Kind = "Shockwave",
				MaxRange = 60,
				Windup = 1.2,
				Impact = 1.0, -- the Quake clip's hit frame (MobKits/Extra)
				Damage = 45, -- warden 30 x1.5
				Cooldown = 9,
				Recover = 0.5,
				Rings = {
					{ Radius = 14, Width = 6, Delay = 0 },
					{ Radius = 24, Width = 6, Delay = 0.45 },
					{ Radius = 34, Width = 6, Delay = 0.9 },
					{ Radius = 44, Width = 6, Delay = 1.35 },
				},
			},
			Summon = {
				Kind = "Summon",
				MaxRange = 200,
				MobId = "kappa",
				Count = 2,
				MaxAlive = 4,
				Spread = 14,
				Windup = 1.0,
				Impact = 0.85, -- the Summon clip's hit frame (MobKits/Extra)
				Cooldown = 12,
				Recover = 0.5,
			},
			Rampage = {
				Kind = "Dash",
				MinRange = 14,
				MaxRange = 48,
				Speed = 36,
				Length = 42,
				Width = 9,
				Windup = 1.4, -- long and wide: the whole party sees it coming
				Impact = 1.15, -- the Rampage clip's hit frame (MobKits/Extra)
				Damage = 48,
				Cooldown = 10,
				Recover = 1.2, -- sprawled after it: the punish window
				Knockback = { Distance = 10, Duration = 0.3 },
			},
		},
		Phases = {
			{ Until = 0.6, Attacks = { "Slam", "Basic" } },
			{
				Until = 0.25,
				Attacks = { "Summon", "Quake", "Slam", "Basic" },
				CooldownMult = 0.85,
				Transition = { Duration = 1.8, Attack = "Roar" },
				-- 2026-12-18: he sets down two sake jars (rooted mimic pithoi, tethered to him); while one stands he drinks
				-- 1.5% of his health a second. Smash the jars (they bite back).
				Mechanics = {
					{ Kind = "Wards", Count = 2, MobId = "mimic_pithos", HealthMult = 0.8, Distance = 18, Effect = "Mend",
						MendPct = 0.015, Name = "Sake Jars" },
				},
			},
			{
				Until = 0,
				Attacks = { "Rampage", "Summon", "Quake", "Slam", "Basic" },
				CooldownMult = 0.65,
				WindupMult = 0.85,
				SpeedMult = 1.25,
				Transition = { Duration = 1.8, Attack = "Roar" },
			},
		},
	},
}
