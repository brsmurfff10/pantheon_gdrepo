-- Pantheon Online wave 5 bestiary (roblox/ONLINE.md "Wave 5: One World, One Style", bestiary stream): the Myth ARPG
-- mobs for every zone from the Outskirts to Pandemonium. Ids are the Myth ids; returns { [mobId] = def } in exactly
-- the Mobs.Defs format (field reference at the top of Shared/Trials/Mobs.lua), merged into Mobs.Defs like the realm
-- modules beside it (not a "_realm" module).
--
-- Bodies: vfx/Roblox/TrialsRealm4Mobs.glb .. TrialsRealm10Mobs.glb -> ReplicatedStorage.VfxMeshes.Mobs.<MobId>
-- (PascalCase of the id), kits StarterPlayerScripts/MobKits/<MobId>.lua, effects TrialsRealm<N>Fx.glb ->
-- ReplicatedStorage.VfxMeshes.Trials + ToonKits/Trials/mob_<id>_{attack,death}.lua; all from
-- roblox/tools/bestiary_mobs.py.
--
-- Numbers: Myth mob_defs.gd translated with realm 1's rules and NO realm multiplier (so no Leveling DEF_NORMALIZE
-- entry: in the world, strength comes from the camp level alone):
--   Health = Myth hp x0.36; Damage = Myth contact x1.4 (Lunge / Charge x1.5, Slam x1.6; a bolt = Myth ranged x1.25);
--   Speed / Height / Aggro / ranges = Myth metres x3 (studs); melee Range = reach x3 + 2.4 (Myth reach default 1.2 m);
--   Impact = the Myth impact of the "attack" clip (the kit's only Attack clip; Specials without their own clip play
--   it too). Archetype from Myth's: kiter -> Kite (KeepRange 15-33, as the Mummified Priest), pack -> Pack,
--   charger -> Charge (a telegraphed ram, as the Ammit), bruisers -> Bruiser, the rest -> Chase.
--   Myth "breath" cones become one telegraphed Melee cone (60% of the channel's damage) with its status; "on_hit chill"
--   -> Slowed; "silence" -> Silenced; "wall_stun" -> Stunned on the charge; "stone" gaze -> a short Stun.
--   Cost (XP / encounter budget, Leveling.MobCost): Melee 1, Fast / Ranged 2, Bruiser 4 (as realm 3's table).
-- Mechanics Pantheon has no engine for (split, revive, hydra heads, drain, teleport, explode) are left out; each is
-- noted on its mob.

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

return {

	------------------------------------------------------------------------------------------------
	-- Outskirts, the Sunscorched Outskirts (1-15)
	------------------------------------------------------------------------------------------------

	-- A ball of a hundred beetles. Cut it in half and you have two.
	-- Myth splits it in two when cut (not ported: one body).
	scarab_swarm = {
		Name = "Scarab Swarm",
		Role = "Melee",
		Archetype = "Chase",
		Health = 29, -- Myth 80
		Speed = 9, -- Myth 3 m/s
		Radius = 1.4,
		Height = 4.3, -- 1.42 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(51, 153, 153),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.73,
				Impact = 0.733,
				Damage = 8, -- Myth 6
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A storage jar with coins under the lid -- and teeth under the coins. The coins are lead.
	-- An ambusher: it notices you only up close.
	mimic_pithos = {
		Name = "Mimic Pithos",
		Role = "Melee",
		Archetype = "Chase",
		Health = 58, -- Myth 160
		Speed = 10.8, -- Myth 3.6 m/s
		Radius = 1.3,
		Height = 3.9, -- 1.31 m
		Aggro = 18, -- Myth 6 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(191, 115, 76),
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 42,
				Length = 22,
				Width = 3.9,
				Windup = 0.6,
				Impact = 0.533,
				Damage = 34, -- contact x LUNGE_MULT 1.5
				Cooldown = 6,
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.55,
				Impact = 0.533,
				Damage = 22, -- Myth 16
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Yomi, the Lantern Road (15-25)
	------------------------------------------------------------------------------------------------

	-- A towering skeleton built from the bones of the starved. It hunts the living in the dark.
	gashadokuro = {
		Name = "Gashadokuro",
		PackRole = "Summoner", -- it pulls the hopping dead up out of the road
		SummonId = "jiangshi",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 504, -- Myth 1400
		Speed = 6.6, -- Myth 2.2 m/s
		-- drawn at x0.72 (~11 studs, Myth's 5.18 m giant was three heroes tall and swamped its camp); reach scaled with it
		BodyOf = "gashadokuro",
		BodyScale = 0.72,
		Radius = 3,
		Height = 11.2,
		Aggro = 78, -- Myth 26 m
		Obols = { 6, 12 },
		Cost = 6,
		Color = rgb(217, 209, 178),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 10,
				MaxRange = 8,
				Windup = 1.2,
				Impact = 1.167,
				Damage = 67, -- contact x1.6
				Cooldown = 6,
				Recover = 0.7,
				Knockback = { Distance = 9, Duration = 0.3 },
			},
			Basic = {
				Kind = "Melee",
				Range = 9,
				Angle = 120,
				MaxRange = 8,
				Windup = 0.9,
				Impact = 1.167,
				Damage = 42, -- Myth 30
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- The New Year beast. It charges horn first and tosses you -- and fears firecrackers.
	nian = {
		Name = "Nian",
		PackRole = "Charger",
		Role = "Bruiser",
		Archetype = "Charge",
		Health = 101, -- Myth 280
		Speed = 10.2, -- Myth 3.4 m/s
		Radius = 1.9,
		Height = 5.8, -- 1.93 m
		Aggro = 60, -- Myth 20 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(217, 51, 38),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 1.2,
				Damage = 38, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 8, Duration = 0.3 },
			},
			Basic = {
				Kind = "Melee",
				Range = 8,
				Angle = 120,
				MaxRange = 7,
				Windup = 0.9,
				Impact = 1.2,
				Damage = 25, -- Myth 18
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- An old river kappa. It drains the dish on its head and spits the water at you.
	kappa_elder = {
		Name = "Kappa Elder",
		PackRole = "Mender", -- the elder of the river folk mends its kin
		Role = "Ranged",
		Archetype = "Kite",
		Health = 32, -- Myth 90
		Speed = 7.2, -- Myth 2.4 m/s
		Radius = 1.1,
		Height = 3.9, -- 1.29 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(76, 140, 140),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.7,
				Damage = 15, -- Myth ranged 12
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(128, 217, 255),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.7,
				Impact = 0.7,
				Damage = 8, -- Myth 8
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Asphodel, the Fields of Asphodel (25-35)
	------------------------------------------------------------------------------------------------

	-- A screaming face torn out of a bark-and-smoke trunk; it dissolves into smoke to move and hurls crescent waves.
	chthonic_spirit = {
		Name = "Chthonic Spirit",
		PackRole = "Mender", -- a spirit that knits the shades back together
		Role = "Ranged",
		Archetype = "Kite",
		Health = 16, -- Myth 45
		Speed = 9, -- Myth 3 m/s
		Radius = 1.2,
		Height = 5.2, -- 1.75 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(204, 140, 64),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.567,
				Damage = 22, -- Myth ranged 18
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(255, 158, 64),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.57,
				Impact = 0.567,
				Damage = 12, -- Myth 12
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- A sacrificed man the marsh kept. Peat rises round his fist when he swings.
	bog_body = {
		Name = "Bog Body",
		Role = "Melee",
		Archetype = "Chase",
		Health = 54, -- Myth 150
		Speed = 6, -- Myth 2 m/s
		Radius = 1.2,
		Height = 4.8, -- 1.60 m
		Aggro = 42, -- Myth 14 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(115, 82, 51),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 9,
				MaxRange = 7,
				Windup = 1,
				Impact = 0.767,
				Damage = 31, -- contact x1.6
				Cooldown = 5,
				Recover = 0.6,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.77,
				Impact = 0.767,
				Damage = 20, -- Myth 14
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- Sown from a dragon's teeth: they burst out of the furrows spear-first when you walk the field.
	-- An ambusher: it bursts out of the furrow when you walk close.
	spartoi = {
		Name = "Spartoi",
		PackRole = "Leader", -- the dragon-tooth captain: kill it and the hoplites falter
		Role = "Melee",
		Archetype = "Chase",
		Health = 20, -- Myth 55
		Speed = 9.6, -- Myth 3.2 m/s
		Radius = 1.9,
		Height = 7.8, -- 2.60 m
		Aggro = 27, -- Myth 9 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(178, 153, 115),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.67,
				Impact = 0.667,
				Damage = 13, -- Myth 9
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Olympus, the Shattered Heights (35-45)
	------------------------------------------------------------------------------------------------

	-- A screeching hag on greasy wings: she snatches you up and drops you, and her cry drags at your legs.
	harpy = {
		Name = "Harpy",
		PackRole = "Summoner", -- it shrieks the flock down on you
		SummonId = "stymphalian_bird",
		Role = "Fast",
		Archetype = "Chase",
		Health = 22, -- Myth 60
		Speed = 14.4, -- Myth 4.8 m/s
		Radius = 2,
		Height = 8.2, -- 2.73 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(115, 128, 102),
		AttackOrder = { "Screech", "Basic" },
		Attacks = {
			Screech = {
				Kind = "Slam",
				Radius = 12,
				MaxRange = 9,
				Windup = 0.8,
				Impact = 0.7,
				Damage = 9, -- contact x0.8
				Cooldown = 8,
				Recover = 0.4,
				Status = { Name = "Slowed", Duration = 1.5 }, -- her cry drags at your legs
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.7,
				Impact = 0.7,
				Damage = 11, -- Myth 8
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A wild horseman of Pelion: he couches his lance and rides straight through you.
	centaur_raider = {
		Name = "Centaur Raider",
		Role = "Fast",
		Archetype = "Charge",
		Health = 65, -- Myth 180
		Speed = 13.8, -- Myth 4.6 m/s
		Radius = 2.8,
		Height = 11.7, -- 3.91 m
		Aggro = 72, -- Myth 24 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(153, 102, 64),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.733,
				Damage = 29, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 8,
				Angle = 100,
				MaxRange = 7,
				Windup = 0.73,
				Impact = 0.733,
				Damage = 20, -- Myth 14
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- Not yet grown, already strong enough to rip a boulder out of the hillside and throw it.
	cyclops_youth = {
		Name = "Cyclops Youth",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 115, -- Myth 320
		Speed = 6.3, -- Myth 2.1 m/s
		Radius = 2.3,
		Height = 8.4, -- 2.80 m
		Aggro = 60, -- Myth 20 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(191, 140, 102),
		AttackOrder = { "Boulder", "Basic" },
		Attacks = {
			Boulder = {
				Kind = "Projectile",
				MinRange = 12,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 36,
				Radius = 2,
				Range = 48,
				Windup = 1.1,
				Impact = 1.4,
				Damage = 22, -- Myth ranged 18
				Cooldown = 4,
				Recover = 0.5,
				Color = rgb(140, 128, 102),
			},
			Basic = {
				Kind = "Melee",
				Range = 8.5,
				Angle = 120,
				MaxRange = 7.5,
				Windup = 0.9,
				Impact = 1.4,
				Damage = 28, -- Myth 20
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- A bronze raptor whose every feather is a blade; flocks wheel overhead and loose volleys of them.
	stymphalian_bird = {
		Name = "Stymphalian Bird",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 20, -- Myth 55
		Speed = 12.6, -- Myth 4.2 m/s
		Radius = 1.9,
		Height = 7.9, -- 2.64 m
		Aggro = 72, -- Myth 24 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(191, 128, 64),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.633,
				Damage = 18, -- Myth ranged 14
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(255, 178, 76),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.63,
				Impact = 0.633,
				Damage = 6, -- Myth 6
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- A shard of the bronze giant of Crete, still walking its round. Pull the plug at its ankle and the ichor runs out.
	talos_fragment = {
		Name = "Talos Fragment",
		PackRole = "Bulwark", -- bronze shields locked in a line
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 115, -- Myth 320
		Speed = 5.4, -- Myth 1.8 m/s
		Radius = 2.3,
		Height = 8.4, -- 2.80 m
		Aggro = 42, -- Myth 14 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(178, 128, 64),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 9,
				MaxRange = 7,
				Windup = 1,
				Impact = 1,
				Damage = 40, -- contact x1.6
				Cooldown = 5,
				Recover = 0.6,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 8.5,
				Angle = 120,
				MaxRange = 7.5,
				Windup = 0.9,
				Impact = 1,
				Damage = 25, -- Myth 18
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- One of Hephaestus' fire-breathing bulls of Colchis. Its furnace never cools.
	bronze_bull = {
		Name = "Bronze Bull",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 137, -- Myth 380
		Speed = 7.8, -- Myth 2.6 m/s
		Radius = 1.6,
		Height = 4.9, -- 1.64 m
		Aggro = 54, -- Myth 18 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(191, 128, 64),
		AttackOrder = { "FireBreath", "Lunge", "Basic" },
		Attacks = {
			FireBreath = {
				Kind = "Melee",
				Range = 19.5,
				Angle = 50,
				MinRange = 0,
				MaxRange = 17.5,
				Windup = 0.9,
				Impact = 1.733,
				Damage = 22, -- Myth breath 20/s x 1.3 s, one hit
				Cooldown = 9,
				Recover = 0.5,
			},
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 42,
				Length = 22,
				Width = 3.9,
				Windup = 0.6,
				Impact = 1.733,
				Damage = 38, -- contact x LUNGE_MULT 1.5
				Cooldown = 6,
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 8.5,
				Angle = 120,
				MaxRange = 7.5,
				Windup = 0.9,
				Impact = 1.733,
				Damage = 25, -- Myth 18
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- A ram-horned goat-demon in gold armour; it lunges and hacks down with its khopesh.
	satyr = {
		Name = "Satyr",
		Role = "Melee",
		Archetype = "Charge",
		Health = 32, -- Myth 90
		Speed = 10.2, -- Myth 3.4 m/s
		Radius = 1.5,
		Height = 6.2, -- 2.07 m
		Aggro = 48, -- Myth 16 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(153, 153, 158),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.733,
				Damage = 25, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.73,
				Impact = 0.733,
				Damage = 17, -- Myth 12
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- Bronze-shelled ants sworn to Achilles' line; where one pours from the mound, a column follows.
	myrmidon_ant = {
		Name = "Myrmidon Ant",
		Role = "Melee",
		Archetype = "Pack",
		Health = 13, -- Myth 35
		Speed = 10.8, -- Myth 3.6 m/s
		Radius = 1.3,
		Height = 2.5, -- 0.82 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(153, 102, 51),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.8,
				Damage = 7, -- Myth 5
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Frostveil, the Drowned Glacier (45-55)
	------------------------------------------------------------------------------------------------

	-- A barrow-wight in rusted mail. It rises once more after it falls -- finish it on the ground.
	-- Myth revives it once (not ported).
	draugr = {
		Name = "Draugr",
		PackRole = "Leader", -- the barrow-jarl drives its dead
		Role = "Melee",
		Archetype = "Chase",
		Health = 47, -- Myth 130
		Speed = 7.8, -- Myth 2.6 m/s
		Radius = 1.5,
		Height = 6.2, -- 2.07 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(128, 166, 191),
		AttackOrder = { "FrostBreath", "Basic" },
		Attacks = {
			FrostBreath = {
				Kind = "Melee",
				Range = 21,
				Angle = 60,
				MinRange = 0,
				MaxRange = 19,
				Windup = 1,
				Impact = 0.633,
				Damage = 22, -- Myth breath 16/s x 1.6 s, one hit
				Cooldown = 10,
				Recover = 0.5,
				Status = { Name = "Slowed", Duration = 1.5 }, -- Myth breath status chill
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.63,
				Impact = 0.633,
				Damage = 18, -- Myth 13
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A mountain troll grown over with moss and mushrooms. Sunlight turns it to stone; you are not sunlight.
	troll = {
		Name = "Troll",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 151, -- Myth 420
		Speed = 5.7, -- Myth 1.9 m/s
		Radius = 2.2,
		Height = 8, -- 2.65 m
		Aggro = 48, -- Myth 16 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(102, 128, 102),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 10,
				MaxRange = 8,
				Windup = 1,
				Impact = 0.733,
				Damage = 49, -- contact x1.6
				Cooldown = 5,
				Recover = 0.6,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 9.5,
				Angle = 120,
				MaxRange = 8.5,
				Windup = 0.73,
				Impact = 0.733,
				Damage = 31, -- Myth 22
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- A whelp of the bound wolf, a link of Gleipnir still on its collar. Its bite freezes.
	fenrir_pup = {
		Name = "Fenrir Pup",
		Role = "Fast",
		Archetype = "Pack",
		Health = 25, -- Myth 70
		Speed = 13.8, -- Myth 4.6 m/s
		Radius = 1.3,
		Height = 3.8, -- 1.26 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(178, 191, 217),
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 42,
				Length = 22,
				Width = 3.9,
				Windup = 0.6,
				Impact = 0.567,
				Damage = 17, -- contact x LUNGE_MULT 1.5
				Cooldown = 6,
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.57,
				Impact = 0.567,
				Damage = 11, -- Myth 8
				Cooldown = 1.6,
				Recover = 0.4,
				Status = { Name = "Slowed", Duration = 1.0 }, -- Myth on_hit chill
			},
		},
	},

	-- A dark elf who forms daggers out of shadow and throws them from the edge of the light.
	dokkalfr = {
		Name = "Dokkalfr",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 27, -- Myth 75
		Speed = 11.4, -- Myth 3.8 m/s
		Radius = 1.3,
		Height = 5.6, -- 1.87 m
		Aggro = 78, -- Myth 26 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(115, 89, 153),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.433,
				Damage = 16, -- Myth ranged 13
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(140, 76, 230),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.55,
				Impact = 0.433,
				Damage = 9, -- Myth 9
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- A lesser wendigo, all ribs and frostbite, a frozen heart glowing in its open chest.
	wendigo_husk = {
		Name = "Wendigo Husk",
		Role = "Melee",
		Archetype = "Pack",
		Health = 41, -- Myth 115
		Speed = 11.4, -- Myth 3.8 m/s
		Radius = 1.4,
		Height = 5.7, -- 1.89 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(153, 178, 204),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.57,
				Impact = 0.567,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
				Status = { Name = "Slowed", Duration = 1.0 }, -- Myth on_hit chill
			},
		},
	},

	-- The Arcadian king Zeus turned into a wolf for feeding him human flesh. The cloak is still royal.
	lycaon_wolf = {
		Name = "Lycaon",
		Role = "Fast",
		Archetype = "Pack",
		Health = 43, -- Myth 120
		Speed = 13.2, -- Myth 4.4 m/s
		Radius = 1.7,
		Height = 5.2, -- 1.73 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(140, 140, 153),
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 42,
				Length = 22,
				Width = 3.9,
				Windup = 0.6,
				Impact = 1,
				Damage = 23, -- contact x LUNGE_MULT 1.5
				Cooldown = 6,
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 1,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Labyrinth, the Sunken Labyrinth (55-65)
	------------------------------------------------------------------------------------------------

	-- A young bull of the Labyrinth that rushes head-down at anything that moves. Make it hit a wall.
	minotaur_calf = {
		Name = "Minotaur Calf",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 58, -- Myth 160
		Speed = 10.8, -- Myth 3.6 m/s
		Radius = 1.5,
		Height = 6.3, -- 2.09 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(115, 76, 51),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 1.933,
				Damage = 29, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
				Status = { Name = "Stunned", Duration = 0.6 }, -- Myth wall_stun
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 1.933,
				Damage = 20, -- Myth 14
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A Medusa archer on a serpent tail; her arrows find you from across the clearing.
	gorgon = {
		Name = "Gorgon",
		PackRole = "Archer",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 54, -- Myth 150
		Speed = 7.8, -- Myth 2.6 m/s
		Radius = 1.5,
		Height = 6.4, -- 2.15 m
		Aggro = 72, -- Myth 24 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(51, 178, 166),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 1.1,
				Damage = 15, -- Myth ranged 12
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(89, 255, 178),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 1.1,
				Damage = 8, -- Myth 8
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- A starved goat-daemon on long hooked arms; it creeps up hidden, then tears in with both claws.
	lamia = {
		Name = "Lamia",
		PackRole = "Mender", -- nursemaid of monsters
		Role = "Fast",
		Archetype = "Chase",
		Health = 25, -- Myth 70
		Speed = 12.6, -- Myth 4.2 m/s
		Radius = 1.3,
		Height = 5.5, -- 1.84 m
		Aggro = 48, -- Myth 16 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(115, 89, 76),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.63,
				Impact = 0.633,
				Damage = 13, -- Myth 9
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A swamp-born brood of the Lernaean Hydra. Cut off a head and two grow back -- unless you burn the stump.
	-- Myth grows heads back unless burnt (not ported).
	hydra_spawn = {
		Name = "Hydra Spawn",
		PackRole = "Summoner", -- its severed heads crawl off as leeches
		SummonId = "lernaean_leech",
		Role = "Melee",
		Archetype = "Chase",
		Health = 50, -- Myth 140
		Speed = 9, -- Myth 3 m/s
		Radius = 1.5,
		Height = 4.5, -- 1.51 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(89, 128, 89),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.77,
				Impact = 0.767,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- Half woman, half sea-bird. Her screech is a wall of sound that rolls you off your feet.
	siren = {
		Name = "Siren",
		PackRole = "Leader", -- its song drives the marsh things on
		Role = "Ranged",
		Archetype = "Chase",
		Health = 31, -- Myth 85
		Speed = 9.6, -- Myth 3.2 m/s
		Radius = 1.6,
		Height = 6.5, -- 2.16 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(115, 191, 191),
		AttackOrder = { "Song", "Basic" },
		Attacks = {
			Song = {
				Kind = "Melee",
				Range = 24,
				Angle = 45,
				MinRange = 0,
				MaxRange = 22,
				Windup = 0.8,
				Impact = 0.5,
				Damage = 12, -- Myth breath 14/s x 1 s, one hit
				Cooldown = 7,
				Recover = 0.5,
				Status = { Name = "Slowed", Duration = 1.2 }, -- Myth breath status sound
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.55,
				Impact = 0.5,
				Damage = 8, -- Myth 6
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- The crowned king of serpents. Meet its gaze and stone climbs your legs.
	basilisk = {
		Name = "Basilisk",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 108, -- Myth 300
		Speed = 7.2, -- Myth 2.4 m/s
		Radius = 1.4,
		Height = 4.3, -- 1.44 m
		Aggro = 66, -- Myth 22 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(102, 76, 140),
		AttackOrder = { "Gaze", "Basic" },
		Attacks = {
			Gaze = {
				Kind = "Melee",
				Range = 27,
				Angle = 30,
				MinRange = 0,
				MaxRange = 25,
				Windup = 1.1,
				Impact = 1.867,
				Damage = 9, -- Myth breath 10/s x 1.1 s, one hit
				Cooldown = 10,
				Recover = 0.5,
				Status = { Name = "Stunned", Duration = 0.8 }, -- Myth breath status stone
			},
			Basic = {
				Kind = "Melee",
				Range = 9,
				Angle = 120,
				MaxRange = 8,
				Windup = 0.9,
				Impact = 1.867,
				Damage = 22, -- Myth 16
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- Bred in the Hydra's marsh. It latches on and drinks until it bursts.
	-- Myth drains health (not ported).
	lernaean_leech = {
		Name = "Lernaean Leech",
		Role = "Melee",
		Archetype = "Chase",
		Health = 47, -- Myth 130
		Speed = 6.6, -- Myth 2.2 m/s
		Radius = 1.3,
		Height = 1.8, -- 0.60 m
		Aggro = 48, -- Myth 16 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(76, 76, 51),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 7,
				Angle = 100,
				MaxRange = 6,
				Windup = 0.8,
				Impact = 0.9,
				Damage = 14, -- Myth 10
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A brood-serpent of Delphi that swims through the earth and erupts beneath its prey.
	python_spawn = {
		Name = "Python Spawn",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 43, -- Myth 120
		Speed = 10.8, -- Myth 3.6 m/s
		Radius = 1.3,
		Height = 4, -- 1.32 m
		Aggro = 54, -- Myth 18 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(128, 97, 56),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 8.5,
				Angle = 120,
				MaxRange = 7.5,
				Windup = 0.9,
				Impact = 1,
				Damage = 20, -- Myth 14
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- Hecate's servant on insect stilts, one leg of bronze: she rears and spears it into you.
	empusa = {
		Name = "Empusa",
		PackRole = "Charger",
		Role = "Melee",
		Archetype = "Charge",
		Health = 29, -- Myth 80
		Speed = 12, -- Myth 4 m/s
		Radius = 1.7,
		Height = 6.9, -- 2.31 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(128, 76, 191),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.633,
				Damage = 21, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.63,
				Impact = 0.633,
				Damage = 14, -- Myth 10
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A temple guardian on an emerald serpent body. A spirit cobra strikes from its trident.
	naga_guard = {
		Name = "Naga Guard",
		PackRole = "Bulwark", -- temple guard: shield up, facing you
		Role = "Melee",
		Archetype = "Chase",
		Health = 72, -- Myth 200
		Speed = 8.4, -- Myth 2.8 m/s
		Radius = 1.9,
		Height = 8.1, -- 2.70 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(51, 140, 115),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 9.5,
				Angle = 100,
				MaxRange = 8.5,
				Windup = 0.57,
				Impact = 0.567,
				Damage = 21, -- Myth 15
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Gehenna, the Burning Marches (65-75)
	------------------------------------------------------------------------------------------------

	-- A winged reptilian devil; it dives and whips its venom-barbed tail under its body.
	abishai = {
		Name = "Abishai",
		PackRole = "Charger",
		Role = "Melee",
		Archetype = "Charge",
		Health = 40, -- Myth 110
		Speed = 12, -- Myth 4 m/s
		Radius = 1.4,
		Height = 6, -- 2.01 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(204, 38, 26),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 23, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.833,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- An abishai of the black brood, its venom the colour of its scales.
	abishai_black = {
		Name = "Black Abishai",
		PackRole = "Bulwark", -- black-scaled shield-bearers
		Role = "Melee",
		Archetype = "Charge",
		Health = 40, -- Myth 110
		Speed = 12, -- Myth 4 m/s
		Radius = 1.1,
		Height = 4.7, -- 1.57 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(38, 38, 46),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 23, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.833,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- An abishai of the blue brood, its venom the colour of its scales.
	abishai_blue = {
		Name = "Blue Abishai",
		PackRole = "Charger",
		Role = "Melee",
		Archetype = "Charge",
		Health = 40, -- Myth 110
		Speed = 12, -- Myth 4 m/s
		Radius = 1.1,
		Height = 4.7, -- 1.57 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(51, 102, 230),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 23, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.833,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- An abishai of the green brood, its venom the colour of its scales.
	abishai_green = {
		Name = "Green Abishai",
		PackRole = "Charger",
		Role = "Melee",
		Archetype = "Charge",
		Health = 40, -- Myth 110
		Speed = 12, -- Myth 4 m/s
		Radius = 1.1,
		Height = 4.7, -- 1.57 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(64, 178, 76),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 23, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.833,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- An abishai of the white brood, its venom the colour of its scales.
	abishai_white = {
		Name = "White Abishai",
		PackRole = "Mender", -- the white abishai tend the infernal ranks
		Role = "Melee",
		Archetype = "Charge",
		Health = 40, -- Myth 110
		Speed = 12, -- Myth 4 m/s
		Radius = 1.1,
		Height = 4.7, -- 1.57 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(235, 235, 242),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 23, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.833,
				Damage = 15, -- Myth 11
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A wiry ink-splatter beast that sprints at you, swells with green fire and explodes.
	-- Myth's version explodes on contact; here it rams.
	hellspawn = {
		Name = "Hellspawn",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 16, -- Myth 45
		Speed = 15, -- Myth 5 m/s
		Radius = 1.1,
		Height = 4.2, -- 1.41 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(51, 56, 51),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 1.833,
				Damage = 17, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 1.833,
				Damage = 11, -- Myth 8
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A twitchy little hellion that comes in swarms, hurling fireballs from its palms and cackling.
	imp = {
		Name = "Imp",
		Role = "Ranged",
		Archetype = "Pack",
		Health = 13, -- Myth 35
		Speed = 14.4, -- Myth 4.8 m/s
		Radius = 1.1,
		Height = 3.4, -- 1.12 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(230, 89, 38),
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.7,
				Damage = 11, -- Myth ranged 9
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(255, 115, 38),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.7,
				Impact = 0.7,
				Damage = 6, -- Myth 6
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- A one-eyed knuckle-walking brute; its ground pound sends a wave of rock spikes through the earth.
	cacodemon = {
		Name = "Cacodemon",
		PackRole = "Summoner", -- it spits imps out of its maw
		SummonId = "imp",
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 81, -- Myth 224
		Speed = 6, -- Myth 2 m/s
		Radius = 2.8,
		Height = 8.4, -- 2.81 m
		Aggro = 42, -- Myth 14 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(217, 76, 38),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 9,
				MaxRange = 7,
				Windup = 1,
				Impact = 0.233,
				Damage = 27, -- contact x1.6
				Cooldown = 5,
				Recover = 0.6,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 8.5,
				Angle = 120,
				MaxRange = 7.5,
				Windup = 0.55,
				Impact = 0.233,
				Damage = 17, -- Myth 12
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- A lapis bull-man, a bailiff of the underworld: its hooked chain drags the living in.
	-- Myth drags you in with its chain; Pantheon has no pull, so the chain roots.
	gallu = {
		Name = "Gallu",
		PackRole = "Leader", -- the underworld bailiff: the pack hunts at its word
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 58, -- Myth 160
		Speed = 8.4, -- Myth 2.8 m/s
		Radius = 1.9,
		Height = 6.8, -- 2.26 m
		Aggro = 54, -- Myth 18 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(51, 76, 153),
		AttackOrder = { "Chain", "Basic" },
		Attacks = {
			Chain = {
				Kind = "Projectile",
				MinRange = 8,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 50,
				Radius = 1.2,
				Range = 36,
				Windup = 0.8,
				Impact = 0.533,
				Damage = 16, -- contact x0.8
				Cooldown = 7,
				Recover = 0.4,
				Status = { Name = "Rooted", Duration = 0.8 }, -- Myth pull: Pantheon has no pull, the chain binds
				Color = rgb(90, 120, 200),
			},
			Basic = {
				Kind = "Melee",
				Range = 8,
				Angle = 120,
				MaxRange = 7,
				Windup = 0.55,
				Impact = 0.533,
				Damage = 20, -- Myth 14
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- The corpse-eating daemon of the underworld, cloaked in a vulture skin; it pounces and snaps.
	eurynomos = {
		Name = "Eurynomos",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 31, -- Myth 85
		Speed = 13.2, -- Myth 4.4 m/s
		Radius = 1.4,
		Height = 4.1, -- 1.36 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(51, 64, 102),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.567,
				Damage = 21, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.57,
				Impact = 0.567,
				Damage = 14, -- Myth 10
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A wind demon that breathes locust clouds and spins a sandstorm round its prey.
	pazuzu_locust = {
		Name = "Pazuzu Locust",
		PackRole = "Archer",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 25, -- Myth 70
		Speed = 10.2, -- Myth 3.4 m/s
		Radius = 1.7,
		Height = 7.2, -- 2.40 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(191, 153, 89),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 2.4,
				Damage = 12, -- Myth ranged 10
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(230, 191, 89),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 2.4,
				Damage = 7, -- Myth 7
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- A djinn of smokeless fire. It vanishes in smoke when you close in and calls pillars of flame down on you.
	-- Myth teleports between volleys (not ported); its pillars are a fire slam round itself.
	ifrit = {
		Name = "Ifrit",
		PackRole = "Archer",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 43, -- Myth 120
		Speed = 9, -- Myth 3 m/s
		Radius = 1.8,
		Height = 7.6, -- 2.55 m
		Aggro = 72, -- Myth 24 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(255, 115, 38),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Pillar", "Bolt", "Basic" },
		Attacks = {
			Pillar = {
				Kind = "Slam",
				Radius = 10,
				MaxRange = 8,
				Windup = 0.9,
				Impact = 0.733,
				Damage = 22, -- contact x2
				Cooldown = 7,
				Recover = 0.5,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.733,
				Damage = 11, -- Myth ranged 9
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(255, 140, 51),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.73,
				Impact = 0.733,
				Damage = 8, -- Myth 8
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Pandemonium, the Throne of Sin (75-80)
	------------------------------------------------------------------------------------------------

	-- The dark-green brood: it lunges in and rakes with black-inked claws.
	hellspawn_v2 = {
		Name = "Green Hellspawn",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 16, -- Myth 45
		Speed = 13.8, -- Myth 4.6 m/s
		Radius = 1.1,
		Height = 4.6, -- 1.54 m
		Aggro = 54, -- Myth 18 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(31, 89, 46),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.5,
				Damage = 17, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.55,
				Impact = 0.5,
				Damage = 11, -- Myth 8
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A nightmare hag that leaps onto your shoulders and seals your hands: while she rides you, you cannot cast.
	mara = {
		Name = "Mara",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 23, -- Myth 65
		Speed = 12, -- Myth 4 m/s
		Radius = 1.1,
		Height = 4, -- 1.32 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(102, 76, 140),
		AttackOrder = { "Charge", "Basic" },
		Attacks = {
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.767,
				Damage = 19, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.77,
				Impact = 0.767,
				Damage = 13, -- Myth 9
				Cooldown = 1.6,
				Recover = 0.4,
				Status = { Name = "Silenced", Duration = 1.0 }, -- Myth mech silence
			},
		},
	},

	-- The skinless sea-devil of the Orkneys. Its breath is a plague; stand near it and you sicken.
	nuckelavee = {
		Name = "Nuckelavee",
		PackRole = "Bulwark", -- a skinless wall of horse and rider
		Role = "Bruiser",
		Archetype = "Bruiser",
		Health = 86, -- Myth 240
		Speed = 7.8, -- Myth 2.6 m/s
		Radius = 2.6,
		Height = 7.9, -- 2.62 m
		Aggro = 54, -- Myth 18 m
		Obols = { 4, 8 },
		Cost = 4,
		Color = rgb(166, 64, 64),
		AttackOrder = { "Blight", "Basic" },
		Attacks = {
			Blight = {
				Kind = "Slam",
				Radius = 12,
				MaxRange = 10,
				Windup = 0.7,
				Impact = 0.933,
				Damage = 13, -- Myth aura 6.0/s, pulsed
				Cooldown = 4,
				Recover = 0.3,
				Status = { Name = "Slowed", Duration = 1.0 }, -- its poisoned breath
			},
			Basic = {
				Kind = "Melee",
				Range = 9,
				Angle = 120,
				MaxRange = 8,
				Windup = 0.9,
				Impact = 0.933,
				Damage = 21, -- Myth 15
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- A star demon of the Aztec night. She dives from the sky claws-first, like a falling star.
	tzitzimitl = {
		Name = "Tzitzimitl",
		PackRole = "Summoner", -- star demons call the night-mares down
		SummonId = "mara",
		Role = "Fast",
		Archetype = "Chase",
		Health = 40, -- Myth 110
		Speed = 12, -- Myth 4 m/s
		Radius = 1.3,
		Height = 5.6, -- 1.86 m
		Aggro = 72, -- Myth 24 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(230, 204, 140),
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5,
				MaxRange = 24,
				NeedsSight = true,
				Speed = 42,
				Length = 22,
				Width = 3.9,
				Windup = 0.6,
				Impact = 0.9,
				Damage = 27, -- contact x LUNGE_MULT 1.5
				Cooldown = 6,
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.9,
				Damage = 18, -- Myth 13
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- A tiger-faced noble with backward hands. Four rakes, then the illusion shatters into glass.
	rakshasa = {
		Name = "Rakshasa",
		PackRole = "Leader", -- a demon noble: the court fights harder while it lives
		Role = "Melee",
		Archetype = "Chase",
		Health = 61, -- Myth 170
		Speed = 10.2, -- Myth 3.4 m/s
		Radius = 1.4,
		Height = 5.7, -- 1.90 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 3 },
		Cost = 1,
		Color = rgb(230, 128, 51),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 0.933,
				Damage = 18, -- Myth 13
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- Lion, goat and serpent in one young body: pounce, breath of fire and a whipping tail.
	chimera_cub = {
		Name = "Chimera Cub",
		PackRole = "Charger",
		Role = "Fast",
		Archetype = "Charge",
		Health = 65, -- Myth 180
		Speed = 12, -- Myth 4 m/s
		Radius = 1.9,
		Height = 5.8, -- 1.94 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(217, 140, 64),
		AttackOrder = { "FireBreath", "Charge", "Basic" },
		Attacks = {
			FireBreath = {
				Kind = "Melee",
				Range = 19.5,
				Angle = 55,
				MinRange = 0,
				MaxRange = 17.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 28, -- Myth breath 22/s x 1.5 s, one hit
				Cooldown = 9,
				Recover = 0.5,
			},
			Charge = {
				Kind = "Dash",
				MinRange = 10,
				MaxRange = 30,
				NeedsSight = true,
				Speed = 40,
				Length = 30,
				Width = 4.5,
				Windup = 0.85,
				Impact = 0.833,
				Damage = 25, -- contact x1.5
				Cooldown = 6.5,
				Recover = 0.7,
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 7,
				Angle = 100,
				MaxRange = 6,
				Windup = 0.8,
				Impact = 0.833,
				Damage = 17, -- Myth 12
				Cooldown = 1.6,
				Recover = 0.4,
			},
		},
	},

	-- Lion, bat and scorpion: it hops back out of reach and looses fans of tail spikes that grow back.
	-- Myth fans five spines; here one spine per volley, faster.
	manticore = {
		Name = "Manticore",
		PackRole = "Archer",
		Role = "Ranged",
		Archetype = "Kite",
		Health = 94, -- Myth 260
		Speed = 11.4, -- Myth 3.8 m/s
		Radius = 2.6,
		Height = 7.8, -- 2.60 m
		Aggro = 78, -- Myth 26 m
		Obols = { 5, 10 },
		Cost = 5,
		Color = rgb(178, 102, 64),
		KeepRange = { Min = 15, Max = 33 },
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45,
				Radius = 1.1,
				Range = 48,
				Windup = 1,
				Impact = 0.433,
				Damage = 16, -- Myth ranged 13
				Cooldown = 2.4,
				Recover = 0.3,
				Color = rgb(242, 217, 140),
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.55,
				Impact = 0.433,
				Damage = 14, -- Myth 14
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- Her wail marks you for death: everything hits you harder while it rings.
	banshee = {
		Name = "Banshee",
		PackRole = "Mender", -- its keening knits the dead
		Role = "Ranged",
		Archetype = "Chase",
		Health = 25, -- Myth 70
		Speed = 9, -- Myth 3 m/s
		Radius = 1.3,
		Height = 5.6, -- 1.87 m
		Aggro = 72, -- Myth 24 m
		Obols = { 2, 4 },
		Cost = 2,
		Color = rgb(178, 191, 217),
		AttackOrder = { "Wail", "Basic" },
		Attacks = {
			Wail = {
				Kind = "Melee",
				Range = 27,
				Angle = 50,
				MinRange = 0,
				MaxRange = 25,
				Windup = 1.1,
				Impact = 1.2,
				Damage = 6, -- Myth breath 6/s x 1.2 s, one hit
				Cooldown = 9,
				Recover = 0.5,
				Status = { Name = "Slowed", Duration = 1.0 }, -- Myth breath status mark
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.8,
				Impact = 1.2,
				Damage = 8, -- Myth 6
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

}
