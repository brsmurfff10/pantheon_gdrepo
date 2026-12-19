-- Pantheon Online worlds' mobs (roblox/ONLINE.md "Wave 4: Worlds, Regions and Polish", stream B): the Olympus and
-- Frostveil camps and bosses. Every one is a variant (`VariantOf`, resolved in Shared/Trials/Mobs.lua) of a Trials mob
-- that already has a body and a kit: same AI, attacks and animations, a new name, a tint (BodyTint, drawn by MobBody)
-- and sometimes a size (VariantScale, cosmetic) and tougher numbers (HealthMult / DamageMult). World camps scale them
-- further by level (Leveling.MobPower), so these multipliers only set them apart from their bases.
--
-- Merged into Mobs.Defs like the realm modules beside it (not a "_realm" module). Bosses keep their base's BodyOf
-- (Talos and Hrimthurs override it: their own talos_fragment and hrimthurs bodies) at their own BodyScale.
--
-- Wave 5 (bestiary stream): where a real Myth mob (MobDefs/Bestiary.lua) fits, the wave 4 id now stands on it, so zone
-- camps and quests keep their ids:
--   harpy, draugr          ARE the Bestiary mobs now (same id: their tinted entries here are gone)
--   bronze_hoplite         a small Talos Fragment (fodder numbers)    nemean_cub   a gold Chimera Cub (no fire breath)
--   rimewolf               a Fenrir Pup, a size up                    frost_troll  a rime-crusted Troll
-- Still tinted Trials bodies (no closer Myth model): marble_sentinel / rime_golem (golem), storm_ker (keres),
-- frost_wraith (sand_wraith), valkyrie (erinyes), and the bosses talos / hrimthurs.

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

return {
	------------------------------------------------------------------------------------------------
	-- Olympus, the Shattered Heights (levels 24-32)
	------------------------------------------------------------------------------------------------

	-- Hephaestus's bronze soldiers, still drilling on the broken islands with nobody left to command them: lesser
	-- castings of Talos (the Talos Fragment's body at 0.75 size, with fodder numbers: one swing, no slam).
	bronze_hoplite = {
		VariantOf = "talos_fragment",
		Name = "Bronze Automaton",
		Role = "Melee",
		Archetype = "Chase",
		Cost = 1,
		Obols = { 2, 3 },
		Speed = 7.8,
		Radius = 1.7,
		Height = 6.3,
		Aggro = 54,
		VariantScale = 0.75,
		HealthMult = 0.4, -- 115 -> 46 (sand_wraith 36, anubite 50)
		DamageMult = 0.6, -- Basic 25 -> 15
		AttackOrder = { "Basic" },
	},
	-- harpy: the Bestiary's Harpy (MobDefs/Bestiary.lua), same id.
	-- The Nemean lion's litter: golden hide, a pounce like a thrown spear (a Chimera Cub's lion body, gilded; it
	-- charges and claws but breathes no fire).
	nemean_cub = {
		VariantOf = "chimera_cub",
		Name = "Nemean Cub",
		Color = rgb(236, 186, 86),
		BodyTint = rgb(250, 204, 110),
		BodyTintAmount = 0.45,
		AttackOrder = { "Charge", "Basic" },
	},
	-- Temple guardians of white marble, gold leaf flaking from their fists.
	marble_sentinel = {
		VariantOf = "golem",
		Name = "Marble Sentinel",
		PackRole = "Leader", -- the temple sentinel commands the automatons
		Color = rgb(236, 232, 220),
		BodyTint = rgb(248, 244, 232),
		BodyTintAmount = 0.85,
		VariantScale = 1.08,
	},
	-- Keres born in Zeus's storms: a crack of blue lightning that charges.
	storm_ker = {
		VariantOf = "keres",
		Name = "Storm Ker",
		Color = rgb(120, 170, 255),
		BodyTint = rgb(140, 190, 255),
		BodyTintAmount = 0.75,
		DamageMult = 1.1,
	},
	-- Zone boss: Talos, the bronze giant who once walked the shores of Crete three times a day. The Golem Warden's
	-- fight on the Bestiary's bronze Talos Fragment body (its own Myth model, x2.3: the same ~19 studs as before).
	talos = {
		VariantOf = "golem_warden",
		Name = "Talos",
		Color = rgb(196, 132, 52),
		BodyOf = "talos_fragment",
		BodyScale = 2.3,
		BodyTint = rgb(255, 196, 120),
		BodyTintAmount = 0.15,
		HealthMult = 1.3,
		AttackOverrides = { Summon = { MobId = "bronze_hoplite" } },
		-- 2026-12-18: his own phase 2 (not the Warden's wardstones): Red-Hot. His ichor boils and he pulses fire round
		-- himself four times as he walks; stay out of his reach.
		Phases = {
			{ Until = 0.5, Attacks = { "Slam", "Basic" } },
			{
				Until = 0,
				Attacks = { "Summon", "Shockwave", "Slam", "Basic" },
				CooldownMult = 0.65,
				WindupMult = 0.85,
				SpeedMult = 1.2,
				Transition = { Duration = 1.8, Attack = "Roar" },
				Mechanics = {
					{ Kind = "Pulses", Every = 14, Delay = 3, Count = 4, Radius = 12, Interval = 0.9, Warn = 1.1,
						DamageScale = 0.8, Dot = { Kind = "Burn", Damage = 4, Ticks = 3 }, Name = "Red-Hot" },
				},
			},
		},
	},

	------------------------------------------------------------------------------------------------
	-- Frostveil, the Drowned Glacier (levels 32-40)
	------------------------------------------------------------------------------------------------

	-- The breath of the drowned, frozen into a shape.
	frost_wraith = {
		VariantOf = "sand_wraith",
		Name = "Frost Wraith",
		Color = rgb(170, 216, 255),
		BodyTint = rgb(176, 222, 255),
		BodyTintAmount = 0.8,
		HealthMult = 1.2,
	},
	-- Fenrir's grey-white brood, grown past the pup: a Fenrir Pup a size up, frost-pale.
	rimewolf = {
		VariantOf = "fenrir_pup",
		Name = "Rimewolf",
		Color = rgb(210, 220, 232),
		BodyTint = rgb(228, 236, 248),
		BodyTintAmount = 0.35,
		VariantScale = 1.2,
		Radius = 1.5,
		Height = 4.6,
		HealthMult = 1.3,
	},
	-- draugr: the Bestiary's Draugr (MobDefs/Bestiary.lua), same id.
	-- A shield-maiden who fell from Odin's grace into the fjord; she still throws like one.
	valkyrie = {
		VariantOf = "erinyes",
		Name = "Fallen Valkyrie",
		PackRole = "Mender", -- a fallen chooser of the slain, still raising them
		Color = rgb(214, 222, 240),
		BodyTint = rgb(226, 232, 250),
		BodyTintAmount = 0.75,
		HealthMult = 1.2,
	},
	-- Rime-crusted troll from the glacier caves, slow to anger, slower to die (the Bestiary's mossy Troll, iced over).
	frost_troll = {
		VariantOf = "troll",
		Name = "Frost Troll",
		Color = rgb(140, 182, 214),
		BodyTint = rgb(170, 208, 240),
		BodyTintAmount = 0.55,
	},
	-- Glacier ice with a heartbeat.
	rime_golem = {
		VariantOf = "golem",
		Name = "Rime Golem",
		Color = rgb(150, 210, 240),
		BodyTint = rgb(160, 218, 250),
		BodyTintAmount = 0.85,
		VariantScale = 1.12,
		HealthMult = 1.25,
	},
	-- Zone boss: Hrimthurs, a frost jotun woken by the long winter, enthroned under the frozen falls.
	-- Shuten-doji's attacks and summons on his own frost-giant body (MobKits/Hrimthurs, TrialsRealm13Mobs.glb: an
	-- 11.5-stud kit drawn x1.75, ~20 studs, a head over the Oni King); only a breath of extra frost on the tint.
	hrimthurs = {
		VariantOf = "shuten_doji",
		Name = "Hrimthurs",
		Color = rgb(140, 196, 255),
		BodyOf = "hrimthurs",
		BodyScale = 1.75,
		Height = 20,
		BodyTint = rgb(190, 222, 255),
		BodyTintAmount = 0.12,
		HealthMult = 1.35,
		AttackOverrides = { Summon = { MobId = "frost_wraith" } },
		-- 2026-12-18: his own phases (not Shuten-doji's sake jars): the Long Winter. He roots himself and calls the
		-- frost; three gold circles of warmth open round him and everyone outside one takes 45% of their health and
		-- freezes.
		Phases = {
			{ Until = 0.6, Attacks = { "Slam", "Basic" } },
			{
				Until = 0.25,
				Attacks = { "Summon", "Quake", "Slam", "Basic" },
				CooldownMult = 0.85,
				Transition = { Duration = 1.8, Attack = "Roar" },
				Mechanics = {
					{ Kind = "Cataclysm", Every = 28, Delay = 3, Channel = 4, SafeCount = 3, SafeRadius = 6,
						SafeDistance = 18, DamagePct = 0.45, Freeze = 1.5, Name = "The Long Winter" },
				},
			},
			{
				Until = 0,
				Attacks = { "Rampage", "Summon", "Quake", "Slam", "Basic" },
				CooldownMult = 0.65,
				WindupMult = 0.85,
				SpeedMult = 1.25,
				Transition = { Duration = 1.8, Attack = "Roar" },
				Mechanics = {
					{ Kind = "Cataclysm", Every = 22, Delay = 4, Channel = 3.5, SafeCount = 2, SafeRadius = 6,
						SafeDistance = 18, DamagePct = 0.45, Freeze = 1.5, Name = "The Long Winter" },
				},
			},
		},
	},
}
