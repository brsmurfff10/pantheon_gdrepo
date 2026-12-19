-- Trials mob definitions, realm 2 ("Asphodel Depths"), in exactly the Mobs.Defs format (field reference at the top of
-- Shared/Trials/Mobs.lua). Returns { [mobId] = def }; the coordinating session merges it into Mobs.Defs.
--
-- Ported from Myth `scripts/world/mob_defs.gd` (shade, skeletal_hoplite, lemure, keres, cerberus_whelp, erinyes):
-- Myth metres x3 = studs; Impact = Myth's attack impact (seconds into the clip). Balance: realm 2 sits ~1.25x realm 1's
-- health and damage at equal roles (Sand Wraith 36 hp / 14 dmg -> Shade 45 / 17, Golem 140 / 34 -> Lemure 175 / 42, ...),
-- before TrialService's room / party scaling. Only the attack Kinds and fields MobService already supports are used.
--
-- Bodies: vfx/Roblox/TrialsRealm2Mobs.glb (ReplicatedStorage.VfxMeshes.Mobs.<PascalCase id>) and MobKits/<PascalCase id>,
-- made by roblox/tools/trials_realm2_mobs.py. The boss Cerberus is the Cerberus Whelp's body at BodyScale 3.4.
--
-- Roles (as realm 1): shade = melee fodder, skeletal_hoplite = melee pack, erinyes = ranged kiter, keres = charger,
-- cerberus_whelp = fast (lunge), lemure = bruiser (slam, devours the fallen); boss = cerberus (3 phases).

return {
	-- Melee fodder: a grieving ghost that drifts in and reaches for you; its touch chills (a short slow).
	shade = {
		Name = "Shade",
		Role = "Melee",
		Archetype = "Chase",
		Health = 45, -- Myth 50 (realm 1 fodder 36 x1.25)
		Speed = 9.6, -- Myth 3.2 m/s
		Radius = 1.4,
		Height = 5.8, -- 1.93 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 4 },
		Color = Color3.fromRGB(140, 179, 204), -- Myth color (0.55, 0.7, 0.8)
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.65,
				Impact = 0.733,
				Damage = 17, -- Myth 10 (cold)
				Cooldown = 1.6,
				Recover = 0.45,
				Status = { Name = "Slowed", Duration = 1.0 }, -- the grave's chill
			},
		},
	},

	-- Melee in packs: dead spearmen of a forgotten phalanx; a long, narrow spear thrust over the shield rim.
	skeletal_hoplite = {
		Name = "Skeletal Hoplite",
		PackRole = "Bulwark", -- hoplon up: flank it
		Role = "Melee",
		Archetype = "Pack",
		Health = 62, -- Myth 95 (realm 1 pack 50 x1.25)
		Speed = 8.4, -- Myth 2.8 m/s
		Radius = 1.6,
		Height = 8.0, -- 2.67 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 4 },
		Color = Color3.fromRGB(140, 217, 204), -- Myth color (0.55, 0.85, 0.8)
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 7.5, -- reach 2.0 m: the spear outranges a sword
				Angle = 70,
				MaxRange = 6.5,
				Windup = 0.75,
				Impact = 0.533,
				Damage = 20, -- Myth 9 (realm 1 pack 16 x1.25)
				Cooldown = 1.6,
				Recover = 0.45,
			},
		},
	},

	-- Ranged kiter: a Fury on raven wings. Hangs back and cracks her crimson scourge down a telegraphed line; the
	-- lash slows. A weak backhand if you corner her.
	erinyes = {
		Name = "Erinys",
		PackRole = "Archer",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 33, -- Myth 70 (realm 1 kiter 26 x1.25)
		Speed = 8.4, -- Myth 4.2 m/s, held back: a kiter faster than the champions would never be caught
		Radius = 1.5,
		Height = 6.8, -- 2.27 m
		Aggro = 66,
		Obols = { 3, 5 },
		Color = Color3.fromRGB(230, 224, 217), -- Myth color (0.9, 0.88, 0.85)
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Lash", "Basic" },
		Attacks = {
			Lash = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 50,
				Radius = 1.1,
				Range = 48,
				Windup = 0.95,
				Impact = 0.667,
				Damage = 19, -- realm 1 bolt 15 x1.25
				Cooldown = 2.4,
				Recover = 0.3,
				Status = { Name = "Slowed", Duration = 1.2 },
				Color = Color3.fromRGB(210, 30, 60), -- the crimson scourge
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 90,
				MaxRange = 5,
				Windup = 0.7,
				Impact = 0.667,
				Damage = 10,
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- Charger: a vase-painted death spirit on sickle wings. Telegraphs a long line and dives down it talons first
	-- (stops on the first body, knocks it back), winded after.
	keres = {
		Name = "Ker",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 50, -- Myth 45 (realm 1 charger 40 x1.25)
		Speed = 13.2, -- Myth 4.6 m/s, a touch held back
		Radius = 1.6,
		Height = 4.3, -- 1.43 m
		Aggro = 60,
		Obols = { 3, 5 },
		Color = Color3.fromRGB(204, 128, 51), -- Myth color (0.8, 0.5, 0.2)
		AttackOrder = { "Dive", "Basic" },
		Attacks = {
			Dive = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 44,
				Length = 30,
				Width = 4.5,
				Windup = 0.8,
				Impact = 0.5,
				Damage = 28, -- realm 1 charge 22 x1.25
				Cooldown = 6.5,
				Recover = 0.75, -- the window to punish it
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.7,
				Impact = 0.5,
				Damage = 19,
				Cooldown = 1.8,
				Recover = 0.4,
			},
		},
	},

	-- Fast: a three-headed hellhound pup. Lunges from mid range; up close its three heads bite in a wide arc.
	cerberus_whelp = {
		Name = "Cerberus Whelp",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Chase",
		Health = 58, -- Myth 60 (realm 1 fast 46 x1.25)
		Speed = 12.6, -- Myth 5.0 m/s, held back
		Radius = 1.8,
		Height = 3.9, -- 1.28 m
		Aggro = 60,
		Obols = { 3, 5 },
		Color = Color3.fromRGB(64, 56, 56), -- Myth color (0.25, 0.22, 0.22)
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 44,
				Length = 22,
				Width = 4.2,
				Windup = 0.6,
				Impact = 0.5,
				Damage = 27, -- realm 1 lunge 22 x1.25
				Cooldown = 5.5,
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 6.5,
				Angle = 120, -- three heads: a wide bite
				MaxRange = 5.5,
				Windup = 0.65,
				Impact = 0.5,
				Damage = 18,
				Cooldown = 1.5,
				Recover = 0.4,
			},
		},
	},

	-- Bruiser: a pink flesh mound of the unburied dead. Slow; rakes with bone claws and belly-flops in a telegraphed
	-- circle that leaves you slimed (slowed). It feeds on the fallen: kill the pack away from it.
	lemure = {
		Name = "Lemure",
		PackRole = "Summoner", -- restless dead call more of the restless dead
		SummonId = "shade",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 175, -- Myth 75, rescaled as the bruiser (realm 1 golem 140 x1.25)
		Speed = 6.0, -- Myth 2.2 m/s
		Radius = 2.6, -- 1.77 m wide
		Height = 4.6, -- 1.53 m
		Aggro = 42, -- Myth 14 m
		Obols = { 5, 9 },
		Color = Color3.fromRGB(242, 115, 140), -- Myth color (0.95, 0.45, 0.55)
		Devour = { Radius = 18, HealPct = 0.2, Cooldown = 7 },
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 9.5,
				MaxRange = 7.5,
				Windup = 1.0,
				Impact = 0.5,
				Damage = 42, -- realm 1 slam 34 x1.25
				Cooldown = 5,
				Recover = 0.65,
				Knockback = { Distance = 6, Duration = 0.25 },
				Status = { Name = "Slowed", Duration = 1.5 },
			},
			Basic = {
				Kind = "Melee",
				Range = 8,
				Angle = 120,
				MaxRange = 7,
				Windup = 0.8,
				Impact = 0.5,
				Damage = 27, -- realm 1 golem basic 22 x1.25
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- Realm 2 boss: Cerberus, the Whelp's body at x3.4 (BodyOf / BodyScale, like the Golem Warden), three phases.
	--   Phase 1 (100-60%): bites and the long pounce.
	--   Phase 2 (60-30%): + soul-fire breath down a line and it howls up Shades from the asphodel.
	--   Phase 3 (30-0%): + the Howl of the Gate (expanding rings); everything quicker.
	cerberus = {
		Name = "Cerberus",
		Role = "Boss",
		Archetype = "Bruiser",
		Boss = true,
		BodyOf = "cerberus_whelp",
		BodyScale = 3.4,
		Health = 1125, -- realm 1 boss 900 x1.25, solo, before room / party scaling
		Speed = 7.2,
		Radius = 6.2,
		Height = 13.1,
		Aggro = 200,
		Obols = { 50, 75 },
		Color = Color3.fromRGB(70, 60, 80),
		AttackOrder = { "Howl", "Summon", "Pounce", "Breath", "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee", -- three heads at once: a wide, deep bite
				Range = 15,
				Angle = 140,
				MaxRange = 13,
				Windup = 0.85,
				Impact = 0.5,
				Damage = 30, -- realm 1 boss basic 24 x1.25
				Cooldown = 2.1,
				Recover = 0.55,
			},
			Pounce = {
				Kind = "Dash", -- a long telegraphed pounce through everyone in the lane
				MinRange = 16,
				MaxRange = 50,
				NeedsSight = true,
				Speed = 55,
				Length = 45,
				Width = 10,
				Windup = 1.15,
				Impact = 0.95, -- the Pounce clip's hit frame (MobKits/Extra)
				Damage = 40,
				Cooldown = 8,
				Recover = 0.9, -- skids to a stop: the window to hit it
				Knockback = { Distance = 10, Duration = 0.3 },
			},
			Breath = {
				Kind = "Projectile", -- a gout of soul fire
				MinRange = 12,
				MaxRange = 70,
				NeedsSight = true,
				Speed = 55,
				Radius = 2.4,
				Range = 72,
				Windup = 0.95,
				Impact = 0.8, -- the Breath clip's hit frame (MobKits/Extra)
				Damage = 30,
				Cooldown = 4.5,
				Recover = 0.4,
				Status = { Name = "Slowed", Duration = 1.0 },
				Color = Color3.fromRGB(70, 230, 190),
			},
			Summon = {
				Kind = "Summon", -- it howls up the shades of the dead
				MaxRange = 200,
				MobId = "shade",
				Count = 3,
				MaxAlive = 4,
				Spread = 16,
				Windup = 1.0,
				Impact = 0.85, -- the Summon clip's hit frame (MobKits/Extra)
				Cooldown = 13,
				Recover = 0.5,
			},
			Howl = {
				Kind = "Shockwave", -- the Howl of the Gate
				MaxRange = 60,
				Windup = 1.2,
				Impact = 1.0, -- the Howl clip's hit frame (MobKits/Extra)
				Damage = 34, -- realm 1 shockwave 30 x1.15 (four rings: kept a little under x1.25)
				Cooldown = 10,
				Recover = 0.6,
				Rings = {
					{ Radius = 14, Width = 6, Delay = 0 },
					{ Radius = 24, Width = 6, Delay = 0.45 },
					{ Radius = 34, Width = 6, Delay = 0.9 },
					{ Radius = 44, Width = 6, Delay = 1.35 },
				},
			},
		},
		Phases = {
			{ Until = 0.6, Attacks = { "Pounce", "Basic" } },
			{
				Until = 0.3,
				Attacks = { "Summon", "Pounce", "Breath", "Basic" },
				CooldownMult = 0.85,
				Transition = { Duration = 1.8, Attack = "Roar" },
			},
			{
				Until = 0,
				Attacks = { "Howl", "Summon", "Pounce", "Breath", "Basic" },
				CooldownMult = 0.7,
				WindupMult = 0.85,
				SpeedMult = 1.2,
				Transition = { Duration = 1.8, Attack = "Roar" },
				-- 2026-12-18: all three heads breathe at once: three beams of hellfire sweep round him. Keep moving round
				-- the circle with them, or get behind a gap.
				Mechanics = {
					{ Kind = "Sweep", Every = 16, Delay = 4, Count = 3, Length = 34, Width = 4, Turn = 140, Duration = 5,
						Warn = 1.4, DamageScale = 0.5, Name = "Hellfire of the Three Heads" },
				},
			},
		},
	},
}
