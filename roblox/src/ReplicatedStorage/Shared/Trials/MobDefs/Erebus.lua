-- The Halls of Erebus raid's mobs (roblox/ONLINE.md "Raids"), in the Mobs.Defs format (field reference at the top of
-- Shared/Trials/Mobs.lua), merged into Mobs.Defs like the realm modules beside it. Every one is a variant
-- (`VariantOf`) of a mob that already has a body and a kit: Asphodel's dead re-tinted ink and violet, Aphrodite's body
-- greyed into Achlys (the mist of death) and Lucifer's body blackened into Erebus.
--
-- Numbers here are the solo level-1 base; Services/Online/RaidService multiplies them by the raid's level power
-- (Leveling.MobHealthMult / MobDamageMult), the group's size and Raids.Tuning. The fights' scripted mechanics
-- (Umbral Weight, adds, darkness, shades, soak circles, the void, the split) are RaidService's, not these kits':
-- these are only each body's own swings, telegraphed by MobService as usual.

local rgb = Color3.fromRGB

local INK = rgb(70, 50, 120)

return {
	-- ------------------------------------------------------------------ the Hall of Hollow Kings (trash)
	raid_hollow_king = {
		VariantOf = "skeletal_hoplite",
		Name = "Hollow King",
		Color = rgb(150, 120, 220),
		BodyTint = rgb(110, 90, 170),
		BodyTintAmount = 0.6,
		VariantScale = 1.15,
		HealthMult = 2.2,
		DamageMult = 1.3,
		Obols = { 2, 4 },
	},
	raid_umbral_shade = {
		VariantOf = "shade",
		Name = "Umbral Shade",
		Color = rgb(130, 100, 230),
		BodyTint = INK,
		BodyTintAmount = 0.75,
		HealthMult = 1.6,
		DamageMult = 1.2,
		Obols = { 1, 3 },
	},
	raid_erebic_ker = {
		VariantOf = "keres",
		Name = "Erebic Ker",
		Color = rgb(170, 110, 255),
		BodyTint = rgb(90, 60, 150),
		BodyTintAmount = 0.65,
		HealthMult = 2,
		DamageMult = 1.25,
		Obols = { 2, 4 },
	},
	raid_night_lemure = {
		VariantOf = "lemure",
		Name = "Night-Fed Lemure",
		Color = rgb(150, 100, 240),
		BodyTint = rgb(60, 45, 100),
		BodyTintAmount = 0.7,
		VariantScale = 1.2,
		HealthMult = 2.4,
		DamageMult = 1.2,
		Obols = { 4, 8 },
	},

	-- ------------------------------------------------------------------ Achlys, the Death-Mist (mid boss)
	raid_achlys = {
		VariantOf = "boss_aphrodite",
		Name = "Achlys",
		Title = "the Death-Mist",
		Color = rgb(190, 200, 215),
		BodyTint = rgb(150, 160, 185),
		BodyTintAmount = 0.75,
		VariantScale = 1.15,
		Health = 2600,
		DamageMult = 1.35,
		AttackOverrides = {
			SeductiveGaze = { Name = "Blinding Mist", Status = { Name = "Slowed", Duration = 1.6 } },
			LoveBlasts = { Name = "Rings of Lament" },
			Chlorokinesis = { Name = "Death-Mist" },
			RealityWarp = { Name = "Weeping Leap" },
			MirrorImage = { Name = "Tears of Achlys" },
		},
	},
	-- her wails (adds at 50%)
	raid_achlys_wail = {
		VariantOf = "erinyes",
		Name = "Wailing Mourner",
		Color = rgb(200, 210, 230),
		BodyTint = rgb(170, 180, 200),
		BodyTintAmount = 0.7,
		-- 2026-12-24: ~30% softer (was HealthMult 2, DamageMult 1.2): the Wail wiped companion groups every time
		HealthMult = 1.4,
		DamageMult = 0.85,
		Obols = { 2, 3 },
	},

	-- ------------------------------------------------------------------ Erebus, the Unlit (final boss)
	raid_erebus = {
		VariantOf = "boss_lucifer",
		Name = "Erebus",
		Title = "the Unlit",
		Color = rgb(150, 110, 255),
		BodyTint = rgb(55, 40, 95),
		BodyTintAmount = 0.82,
		VariantScale = 1.1,
		Health = 4200,
		Speed = 7.6,
		AttackOrder = { "UmbralCleave", "NightfallSlam", "Darkfall", "Eclipse", "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				MaxRange = 13,
				Range = 15,
				Angle = 120,
				Windup = 0.9,
				Impact = 1.167,
				Damage = 30,
				Cooldown = 2.2,
				Recover = 0.6,
			},
			-- the cone: a wide sweep in front of him (tanks face him away from the raid)
			UmbralCleave = {
				Name = "Umbral Cleave",
				Kind = "Melee",
				Clip = "Omnipresence",
				MaxRange = 20,
				Range = 30,
				Angle = 110,
				Windup = 1.7,
				Impact = 0.69,
				Damage = 62,
				Cooldown = 9,
				Recover = 0.7,
			},
			-- the frontal slam: a long lane straight ahead
			NightfallSlam = {
				Name = "Nightfall Slam",
				Kind = "Line",
				Clip = "HeavenlySpear",
				MaxRange = 50,
				Length = 66,
				Width = 12,
				Windup = 1.8,
				Impact = 0.84,
				Damage = 72,
				Cooldown = 13,
				Recover = 0.7,
				Status = { Name = "Stunned", Duration = 1 },
			},
			Darkfall = {
				Name = "Darkfall",
				Kind = "Rain",
				Clip = "Pyrokinesis",
				MaxRange = 90,
				Radius = 9,
				Count = 5,
				Spread = 18,
				Interval = 0.3,
				Windup = 1.5,
				Impact = 0.48,
				Damage = 40,
				Cooldown = 12,
				Recover = 0.5,
			},
			Eclipse = {
				Name = "Eclipse",
				Kind = "Shockwave",
				Clip = "Pyrokinesis",
				MaxRange = 46,
				Rings = {
					{ Radius = 10, Width = 6, Delay = 0 },
					{ Radius = 22, Width = 6, Delay = 0.45 },
					{ Radius = 34, Width = 6, Delay = 0.9 },
				},
				Windup = 1.5,
				Impact = 0.48,
				Damage = 44,
				Cooldown = 15,
				Recover = 0.5,
			},
		},
		-- RaidService splits him at 33% (no third body phase here: the halves below carry phase 3)
		Phases = {
			{ Until = 0.66, Attacks = { "UmbralCleave", "NightfallSlam", "Basic" } },
			{
				Until = 0,
				Attacks = { "UmbralCleave", "NightfallSlam", "Darkfall", "Basic" },
				CooldownMult = 0.9,
				SpeedMult = 1.05,
				Transition = { Duration = 2, Attack = "TransitionRise" },
			},
		},
	},
	-- phase 3: the two halves he splits into (must die within 10 seconds of each other)
	raid_erebus_dusk = {
		VariantOf = "raid_erebus",
		Name = "Erebus, Dusk-Half",
		Title = "the Unlit",
		BodyTint = rgb(70, 45, 130),
		VariantScale = 0.85,
		Health = 2100,
		Phases = {
			{ Until = 0, Attacks = { "UmbralCleave", "NightfallSlam", "Eclipse", "Basic" }, CooldownMult = 0.85, SpeedMult = 1.1 },
		},
	},
	raid_erebus_night = {
		VariantOf = "raid_erebus",
		Name = "Erebus, Night-Half",
		Title = "the Unlit",
		BodyTint = rgb(30, 25, 60),
		VariantScale = 0.85,
		Health = 2100,
		Phases = {
			{ Until = 0, Attacks = { "UmbralCleave", "Darkfall", "Eclipse", "Basic" }, CooldownMult = 0.85, SpeedMult = 1.1 },
		},
	},
	-- phase 1 adds: they shroud him (he takes less damage while they live)
	raid_umbral_herald = {
		VariantOf = "shade",
		Name = "Herald of Night",
		Color = rgb(170, 130, 255),
		BodyTint = rgb(120, 80, 220),
		BodyTintAmount = 0.75,
		VariantScale = 1.3,
		HealthMult = 4,
		DamageMult = 1.4,
		Obols = { 2, 4 },
	},
}
