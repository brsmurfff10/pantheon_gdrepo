-- Trials mob definitions (realm 1, "Sunscorched Necropolis"), ported from Myth `scripts/world/mob_defs.gd`
-- and the behaviour numbers in `enemy.gd` (SLAM_*, LUNGE_*, MELEE_WINDUP, AIM_TIME, EnemyProjectile).
-- Read by MobService (server AI) and by client code (names, body sizes, attack keys for MobBody).
--
-- Units: Myth metres x3 = studs (a 3.4 m/s Myth mob walks 10.2 studs/s; a champion walks ~11.3).
-- Health and damage are rescaled to Pantheon's champion scale (champions have ~190-280 health and their basic
-- attacks deal ~8-11): Myth health x0.36 (a Sand Wraith dies to 3-4 basic attacks), Myth damage x1.4 (a
-- fodder hit takes ~6-8% of a champion's health). TrialService scales both further per room and party
-- (MobService.Spawn opts HealthMult / DamageMult).
--
-- Mob fields:
--   Name, Role (Melee | Fast | Ranged | Bruiser | Boss), Archetype (Chase | Pack | Kite | Charge | Bruiser)
--   Health, Speed (studs/s), Radius / Height (hitbox body, studs; Myth model height x3), Aggro (studs)
--   Obols = { min, max } dropped on death (MobService rolls them into the model's "Obols" attribute)
--   Color: placeholder tint (MobBody's capsule fallback)
--   KeepRange = { Min, Max }: Kite only, the band it fights from
--   Devour = { Radius, HealPct, Cooldown }: heals when another mob dies near it (Myth "devour", Ammit)
--   AttackOrder: which attack keys it considers, in priority order (specials before Basic)
--   Attacks[key]: one attack, all lengths in studs at Scale 1 (an elite's Scale grows them with its body):
--     (Elites grow attack geometry by half their body growth: x1.3 at Scale 1.6, so a telegraph stays escapable.)
--     Kind     "Melee" (a cone strike in front) | "Slam" (a circle round itself) | "Projectile" (a bolt down a
--              telegraphed line, ProjectileService) | "Dash" (a telegraphed line it charges down, hitting
--              whoever is in its path) | "Shockwave" (expanding rings) | "Summon" (calls more mobs)
--     Windup   seconds from the telegraph appearing to the hit (the telegraph fills over it)
--     Impact   seconds into the mob's attack clip where the hit lands (mob_defs "impact"; MobBody offsets the
--              clip so it lands on the hit: MobStateAt = hit time - Impact)
--     Damage, Cooldown (seconds after the hit before it is used again), Recover (seconds standing after it)
--     MinRange / MaxRange: the target distance it starts this attack at; NeedsSight: only with line of sight
--     Range + Angle (Melee cone), Radius (Slam), Speed / Radius / Range (Projectile), Speed / Length / Width
--     (Dash), Rings (Shockwave), MobId / Count / MaxAlive / Spread (Summon)
--     Knockback = { Distance, Duration }, Status = { Name, Duration } applied to whoever it hits
--     StopOnHit (Dash): ends at the first body it hits
--   Phases (bosses): { { Until = health fraction this phase lasts down to, Attacks = { keys }, CooldownMult?,
--     WindupMult?, SpeedMult?, Transition = { Duration, Attack } (invulnerable roar as the phase starts),
--     Mechanics = { { Kind, Every?, ... } } (phase mechanics, see Mobs.Mechanics below) } }
--   PackRole (2026-12-18, ONLINE.md "Deeper combat"): the mob's job in its pack, on top of its Archetype. One of
--     "Mender" | "Bulwark" | "Leader" | "Charger" | "Summoner" | "Archer". Mobs.Roles holds every number; ApplyRoles
--     (below, after variants resolve) adds the role's own attack to the def (Mend, Rally, Rush, Summon, Evade).
--     A variant inherits its base's role; PackRole = false clears it.
--   SummonId: the mob a Summoner calls (required for that role).
--   Attack kinds added for the roles: "Mend" (a channelled heal + shield on the most hurt ally: a green beam, broken by
--     crowd control or InterruptPct of its health in damage), "Rally" (a war cry: allies within Radius get haste, a
--     shield and the leader's damage buff), "Evade" (a hop away from whoever is too close: no damage).
--   Dash fields: Chain = n (after the dash it winds up another at its target, n more times; ChainWindup), NoHit.

local Mobs = {}

-- Applied by MobService.Spawn when opts.Elite names an affix (TRIALS.md: x1.6 size, x4 health). Scale applies only
-- when the caller passes no opts.Scale; HealthMult / DamageMult multiply the caller's.
Mobs.Elite = table.freeze({
	Scale = 1.6,
	HealthMult = 3.5, -- balance pass 2026-11-25 (was 4: a solo elite golem took ~80-100 s)
	DamageMult = 1.25,
	ObolMult = 3,
})

-- Seconds a fresh mob spends in its Spawn state (rising out of the sand) before it acts.
Mobs.SpawnTime = 0.8
-- Seconds a dead mob's body stays (its Death clip and dissolve) before MobService removes it.
Mobs.DeathLinger = 2.5

-- Elite affixes: real mechanics, not only numbers (Myth elite_affixes.gd: Bulwark / Juggernaut, Frenzied /
-- Haste Aura, Siphoning, Flame Strider). Color is the affix aura / name-plate tint for the client.
Mobs.Affixes = table.freeze({
	-- A shield worth ShieldPct of its health; while it holds the elite is Unstoppable (no crowd control, no
	-- knockback). Break it to control it; it rebuilds Rebuild seconds after breaking.
	Shielded = table.freeze({
		Name = "Shielded",
		ShieldPct = 0.3,
		Rebuild = 8,
		Color = Color3.fromRGB(150, 210, 255),
	}),
	-- Faster in everything: moves Speed x, attacks again sooner (CooldownMult), winds up quicker (WindupMult,
	-- still telegraphed), and hastens other mobs within AuraRadius (AuraSpeed x).
	Hasted = table.freeze({
		Name = "Hasted",
		Speed = 1.35,
		CooldownMult = 0.7, -- was 0.6: with WindupMult and Speed it out-tempoed everything
		WindupMult = 0.8,
		AuraRadius = 18,
		AuraSpeed = 1.2,
		Color = Color3.fromRGB(120, 255, 170),
	}),
	-- Heals for Lifesteal of the damage it deals, and for DeathHealPct of its health whenever another mob dies
	-- within DeathHealRadius (kill it first, or away from the pack).
	Vampiric = table.freeze({
		Name = "Vampiric",
		Lifesteal = 0.5,
		DeathHealPct = 0.06, -- was 0.1: an elite room's fodder waves healed it back to full
		DeathHealRadius = 24,
		Color = Color3.fromRGB(220, 30, 60),
	}),
	-- Leaves burning ground where it walks (a pool every TrailStep studs, PoolRadius, lasting PoolLife, hurting
	-- PoolDamage every PoolTick), and erupts when it dies (a telegraphed DeathRadius circle after DeathWindup).
	Molten = table.freeze({
		Name = "Molten",
		TrailStep = 4.5,
		PoolRadius = 4,
		PoolLife = 3.5,
		PoolDamage = 4,
		PoolTick = 0.5,
		DeathRadius = 11,
		DeathWindup = 1.1,
		DeathDamage = 26,
		Color = Color3.fromRGB(255, 120, 30),
	}),
	-- Pantheon Online only (Services/Online/EliteService): an elite's size / health / damage with no Trials
	-- mechanic of its own; EliteService gives it its Shared/Online/EliteAffixes (Frozen, Mortar, ...). Trials
	-- realms list their affixes explicitly, so they never roll it.
	Champion = table.freeze({
		Name = "Champion",
		Color = Color3.fromRGB(255, 205, 90),
	}),
})

-- Pack roles (ONLINE.md "Deeper combat"). Everything a role does has a tell: a channel beam (Mender), a shield arc and
-- "blocked" sparks (Bulwark), a banner glow on the leader and a gold mark on the allies it drives (Leader), a telegraphed
-- lane (Charger), circles where the summons rise (Summoner), a crouch before the hop (Archer). MobService runs them;
-- Controllers/Trials/MobRoleFx draws them. Damage numbers are fractions of the mob's own Basic attack.
Mobs.Roles = table.freeze({
	-- Channels a heal on the most hurt ally in Range (below Threshold health): HealPct of ITS max health plus a shield of
	-- ShieldPct for ShieldTime. Interrupted by any crowd control, a push, or InterruptPct of the mender's max health in
	-- damage during the channel. Kill or stun it first.
	Mender = table.freeze({
		Glyph = "✚", Color = Color3.fromRGB(120, 235, 160),
		Range = 32, Threshold = 0.8, Channel = 1.6, Cooldown = 7, HealPct = 0.2, ShieldPct = 0.1, ShieldTime = 5,
		InterruptPct = 0.12,
	}),
	-- Takes SelfReduce less damage from anything in its front FrontAngle; allies in its shadow (the hit's line passes
	-- within CoverWidth of it, the ally within CoverRange behind) take CoverReduce less. It steps between its prey and its
	-- pack. Flank it, or crowd-control it: a disabled bulwark drops its guard.
	Bulwark = table.freeze({
		Glyph = "⛊", Color = Color3.fromRGB(150, 200, 255),
		FrontAngle = 120, SelfReduce = 0.6, CoverReduce = 0.45, CoverWidth = 3.5, CoverRange = 16, GuardRange = 28,
	}),
	-- The eldest leader in Radius leads (attribute PackLeader): allies near it deal DamageBuff more. Every RallyCooldown a
	-- war cry gives them haste and a shield. Kill it and the pack falters (Slowed FalterTime); another leader takes over
	-- after Succession seconds. Needs MinAllies allies to bother.
	Leader = table.freeze({
		Glyph = "♛", Color = Color3.fromRGB(255, 205, 90),
		Radius = 24, DamageBuff = 0.2, MinAllies = 2, Succession = 8, FalterTime = 2,
		RallyCooldown = 14, RallyWindup = 1.0, RallyHaste = 1.25, RallyTime = 4, RallyShield = 0.08,
	}),
	-- A telegraphed rush (a Dash lane): RushMult x its Basic damage, stops on the first body and knocks it back; winded
	-- (Recover) after, the window to punish it. Chargers that already have a Dash keep theirs (its wind-up raised to
	-- MinWindup so it reads).
	Charger = table.freeze({
		Glyph = "➤", Color = Color3.fromRGB(255, 130, 90),
		RushMult = 1.5, Windup = 1.0, MinWindup = 0.75, Length = 28, Width = 4.5, Speed = 40, Cooldown = 7, Recover = 0.8,
	}),
	-- Calls Count of its SummonId (no more than MaxAlive at once) after a wind-up with circles where they will rise.
	Summoner = table.freeze({
		Glyph = "✦", Color = Color3.fromRGB(190, 140, 255),
		Count = 2, MaxAlive = 3, Spread = 10, Windup = 1.4, Cooldown = 15,
	}),
	-- Keeps its range; anyone closer than EvadeRange makes it crouch and hop Distance studs away (no damage).
	Archer = table.freeze({
		Glyph = "➹", Color = Color3.fromRGB(240, 220, 140),
		EvadeRange = 8, Distance = 11, Windup = 0.35, Cooldown = 7, Speed = 34,
	}),
})

-- Boss phase mechanics (Phases[i].Mechanics; ONLINE.md "Deeper combat"), run by MobService. Every one has a tell:
--   Wards     { Count, MobId, Scale?, HealthMult?, Distance, Effect = "Reduce" | "Mend", Reduce?, MendPct? }: on phase entry
--             it raises Count rooted wards tethered to it (a beam); while any stands it takes Reduce less damage
--             ("Reduce") or mends MendPct of its health a second ("Mend"). Attribute Warded on the boss.
--   Sweep     { Every, Count, Length, Width, Turn (degrees), Duration, Warn, DamageScale }: Count beams from its body
--             (equal angles) that turn Turn degrees over Duration after a Warn-second telegraph (lines).
--   Pulses    { Every, Count, Radius, Interval, Warn, DamageScale, Status? }: Count circles round itself, one every
--             Interval, each telegraphed Warn seconds ahead (it keeps walking: get away from it).
--   Cataclysm { Every, Channel, SafeCount, SafeRadius, SafeDistance, DamagePct, Name }: it roots itself and channels;
--             gold "Safe" circles appear round it; at the end everyone outside one takes DamagePct of their max health.
--   Feeders   { Every, Count, MobId, Distance, HealPct, Radius, DamageScale }: Count cultists rise at Distance and walk to
--             it, untargeting; each that reaches it heals it HealPct and bursts (Radius). Kill them on the way.
-- Every / Delay are seconds; Delay (first use after the phase starts, default 3). A mechanic without Every runs once,
-- on phase entry.

Mobs.Defs = {
	-- Melee fodder: walks up and swings its packed-sand blade.
	sand_wraith = {
		Name = "Sand Wraith",
		Role = "Melee",
		Archetype = "Chase",
		Health = 36, -- Myth 100
		Speed = 10.2, -- Myth 3.4 m/s
		Radius = 1.4,
		Height = 5.7, -- 1.91 m
		Aggro = 60, -- Myth 20 m
		Obols = { 2, 3 },
		Color = Color3.fromRGB(217, 153, 77),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.63,
				Impact = 0.633,
				Damage = 14, -- Myth 10
				Cooldown = 1.6,
				Recover = 0.45,
			},
		},
	},

	-- Melee in packs: jackal-headed guards that spread round you instead of queueing up.
	anubite_jackal = {
		Name = "Anubite",
		Role = "Melee",
		Archetype = "Pack",
		PackRole = "Leader", -- the jackal-headed captains drive the pack (Mobs.Roles.Leader)
		Health = 50, -- Myth 140
		Speed = 9.6, -- Myth 3.2 m/s
		Radius = 1.5,
		Height = 6.2, -- 2.08 m
		Aggro = 60,
		Obols = { 2, 3 },
		Color = Color3.fromRGB(38, 33, 31),
		AttackOrder = { "Basic" },
		Attacks = {
			Basic = {
				Kind = "Melee",
				Range = 6.5,
				Angle = 110,
				MaxRange = 5.5,
				Windup = 0.73,
				Impact = 0.733,
				Damage = 16, -- Myth 12
				Cooldown = 1.5,
				Recover = 0.4,
			},
		},
	},

	-- Ranged kiter: keeps its distance and fires glyph bolts down a telegraphed line; a bolt that hits binds
	-- your legs (Myth "root" mech). Weak swing if you corner it.
	mummified_priest = {
		Name = "Mummified Priest",
		Role = "Ranged",
		Archetype = "Kite",
		PackRole = "Mender", -- the priests knit their dead back together (Mobs.Roles.Mender)
		Health = 26, -- Myth 70
		Speed = 7.2, -- Myth 2.4 m/s
		Radius = 1.4,
		Height = 5.9, -- 1.98 m
		Aggro = 66, -- Myth 22 m
		Obols = { 2, 4 },
		Color = Color3.fromRGB(191, 173, 128),
		KeepRange = { Min = 15, Max = 33 }, -- Myth ranged_range 11 m, backs off under 40% of it
		AttackOrder = { "Bolt", "Basic" },
		Attacks = {
			Bolt = {
				Kind = "Projectile",
				MinRange = 6,
				MaxRange = 36,
				NeedsSight = true,
				Speed = 45, -- EnemyProjectile.SPEED 15 m/s
				Radius = 1.1, -- HIT_RADIUS 0.75 m (ProjectileService adds the target's hitbox)
				Range = 48, -- LIFETIME 1.6 s
				Windup = 1.0, -- Myth AIM_TIME 0.45 s, lengthened: the line has to be readable among a crowd
				Impact = 1.667,
				Damage = 15, -- Myth ranged 12
				Cooldown = 2.4, -- Myth ranged_cooldown 2.2
				Recover = 0.3,
				Status = { Name = "Rooted", Duration = 0.7 },
				Color = Color3.fromRGB(115, 255, 128), -- Myth shot_color
			},
			Basic = {
				Kind = "Melee",
				Range = 5.5,
				Angle = 90,
				MaxRange = 4.5,
				Windup = 0.7,
				Impact = 1.667,
				Damage = 8, -- Myth contact 6
				Cooldown = 2,
				Recover = 0.4,
			},
		},
	},

	-- Charger: telegraphs a long line, then rams down it (stops on the first body, knocks it back).
	ammit_hound = {
		Name = "Ammit",
		Role = "Fast",
		Archetype = "Charge",
		PackRole = "Charger",
		Health = 40, -- Myth 110
		Speed = 12.6, -- Myth 4.2 m/s
		Radius = 1.7,
		Height = 3.9, -- 1.31 m
		Aggro = 60,
		Obols = { 2, 4 },
		Color = Color3.fromRGB(77, 153, 140),
		Devour = { Radius = 18, HealPct = 0.25, Cooldown = 6 }, -- Myth "devour": the fallen feed it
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
				Impact = 1.1,
				Damage = 22,
				Cooldown = 6.5,
				Recover = 0.7, -- winded after a charge: the window to punish it
				StopOnHit = true,
				Knockback = { Distance = 7, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 6,
				Angle = 100,
				MaxRange = 5,
				Windup = 0.75,
				Impact = 1.1,
				Damage = 15, -- Myth 12
				Cooldown = 1.8,
				Recover = 0.4,
			},
		},
	},

	-- Fast: a serpent-necked leopard that lunges from mid range (Myth special "lunge").
	serpopard = {
		Name = "Serpopard",
		Role = "Fast",
		Archetype = "Chase",
		PackRole = "Charger",
		Health = 46, -- Myth 130
		Speed = 11.4, -- Myth 3.8 m/s
		Radius = 1.7,
		Height = 6.1, -- 2.02 m
		Aggro = 66,
		Obols = { 2, 4 },
		Color = Color3.fromRGB(217, 179, 89),
		AttackOrder = { "Lunge", "Basic" },
		Attacks = {
			Lunge = {
				Kind = "Dash",
				MinRange = 10.5, -- LUNGE_MIN 3.5 m
				MaxRange = 24, -- LUNGE_MAX 8 m
				NeedsSight = true,
				Speed = 42, -- LUNGE_SPEED 14 m/s
				Length = 22, -- LUNGE_SPEED x LUNGE_TIME + 1 m
				Width = 3.9, -- 1.3 m lane
				Windup = 0.6, -- LUNGE_WINDUP
				Impact = 0.7,
				Damage = 22, -- contact x LUNGE_MULT 1.5
				Cooldown = 6, -- LUNGE_CD
				Recover = 0.45,
			},
			Basic = {
				Kind = "Melee",
				Range = 8, -- reach 2.4 m: the neck strikes from far
				Angle = 70,
				MaxRange = 7,
				Windup = 0.7,
				Impact = 0.7,
				Damage = 15,
				Cooldown = 1.7,
				Recover = 0.4,
			},
		},
	},

	-- Bruiser: slow clay giant; heavy swing and a telegraphed ground slam round itself.
	golem = {
		Name = "Golem",
		Role = "Bruiser",
		Archetype = "Bruiser",
		PackRole = "Bulwark", -- a wall of clay between you and the priests (Mobs.Roles.Bulwark)
		Health = 140, -- Myth 380
		Speed = 5.4, -- Myth 1.8 m/s
		Radius = 2.4,
		Height = 7.4, -- 2.48 m
		Aggro = 42, -- Myth 14 m
		Obols = { 4, 8 },
		Color = Color3.fromRGB(153, 115, 77),
		AttackOrder = { "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 9, -- SLAM_RADIUS 3 m
				MaxRange = 7.2, -- slams once you are within 80% of it
				Windup = 1.0, -- SLAM_WINDUP 0.9, a touch longer: a champion walks out of 9 studs in ~0.9 s
				Impact = 1.0, -- the Slam clip's hit frame (MobKits/Extra)
				Damage = 34, -- contact x SLAM_MULT 1.8
				Cooldown = 5, -- SLAM_CD
				Recover = 0.6,
				Knockback = { Distance = 6, Duration = 0.25 },
			},
			Basic = {
				Kind = "Melee",
				Range = 8.5, -- reach 2.2 m
				Angle = 120,
				MaxRange = 7.5,
				Windup = 0.8,
				Impact = 0.8,
				Damage = 22, -- Myth 18
				Cooldown = 2.4,
				Recover = 0.6,
			},
		},
	},

	-- Wave 1 boss: the Golem Warden, a golem at x2.2 with two phases (Myth boss_defs tiers + transition).
	-- Phase 2 (below 50%): faster slams, expanding shockwave rings, and it calls Sand Wraiths out of the floor.
	golem_warden = {
		Name = "Golem Warden",
		Role = "Boss",
		Archetype = "Bruiser",
		Boss = true,
		BodyOf = "golem", -- MobBody draws the golem mesh at BodyScale
		BodyScale = 2.2,
		Health = 900, -- solo, before TrialService's room / party scaling (was 1400: ~4 min with 2 allies on paper)
		Speed = 6.6,
		Radius = 5.3,
		Height = 16.3,
		Aggro = 200,
		Obols = { 40, 60 },
		Color = Color3.fromRGB(120, 90, 160),
		AttackOrder = { "Summon", "Shockwave", "Slam", "Basic" },
		Attacks = {
			Slam = {
				Kind = "Slam",
				Radius = 14,
				MaxRange = 11,
				Windup = 1.25,
				Impact = 1.0, -- the Slam clip's hit frame (MobKits/Extra)
				Damage = 36, -- was 40
				Cooldown = 5.5,
				Recover = 0.7,
				Knockback = { Distance = 9, Duration = 0.3 },
			},
			Basic = {
				Kind = "Melee",
				Range = 15,
				Angle = 120,
				MaxRange = 13,
				Windup = 0.9,
				Impact = 0.8,
				Damage = 24, -- was 28: its 15-stud cone kept melee champions under constant fire
				Cooldown = 2.2,
				Recover = 0.6,
			},
			Shockwave = {
				Kind = "Shockwave",
				MaxRange = 60,
				Windup = 1.2, -- the first ring; each later ring Delay seconds after it
				Impact = 1.0, -- the Shockwave clip's hit frame (MobKits/Extra)
				Damage = 30,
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
				MobId = "sand_wraith",
				Count = 2,
				MaxAlive = 4,
				Spread = 14,
				Windup = 1.0,
				Impact = 0.85, -- the Summon clip's hit frame (MobKits/Extra)
				Cooldown = 12,
				Recover = 0.5,
			},
		},
		Phases = {
			{ Until = 0.5, Attacks = { "Slam", "Basic" } },
			{
				Until = 0,
				Attacks = { "Summon", "Shockwave", "Slam", "Basic" },
				CooldownMult = 0.65,
				WindupMult = 0.85,
				SpeedMult = 1.2,
				Transition = { Duration = 1.8, Attack = "Roar" },
				-- 2026-12-18: it raises two sand wardstones as phase 2 opens; while one stands it shrugs off 60% of
				-- every hit (a stone shell and a sand tether to each). Break the stones, then the warden.
				Mechanics = {
					-- Passive (bot pass 2026-12-19): the stones stand and take hits; they no longer slam the hero
					{ Kind = "Wards", Count = 2, MobId = "golem", Scale = 0.75, HealthMult = 0.45, Distance = 16,
						Effect = "Reduce", Reduce = 0.6, Name = "Wardstones", Passive = true },
				},
			},
		},
	},
}

-- Later realms' mobs: Shared/Trials/MobDefs/<Realm>.lua, each returning { [mobId] = def } in the format above (the
-- <Realm>_realm modules beside them are realm tables, read by Realms.lua). Realm 1's definitions above win a clash.
do
	local folder = script.Parent:FindFirstChild("MobDefs")
	for _, module in (if folder then folder:GetChildren() else {}) do
		if module:IsA("ModuleScript") and not string.match(module.Name, "_realm$") then
			local ok, defs = pcall(require, module)
			if ok and type(defs) == "table" then
				for id, def in defs do
					if Mobs.Defs[id] == nil and type(def) == "table" then
						Mobs.Defs[id] = def
					end
				end
			else
				warn(`[Mobs] MobDefs.{module.Name} failed to load: {defs}`)
			end
		end
	end
end

-- Variants (Pantheon Online worlds, ONLINE.md wave 4): a def with `VariantOf = "<mobId>"` is that mob re-skinned. It
-- takes every field of the base it doesn't set itself, and is drawn with the base's body (BodyOf = the base's BodyOf,
-- else the base id). Extra variant fields: HealthMult / DamageMult (x the base's Health / every attack's Damage),
-- AttackOverrides = { [attackKey] = { field = value } } (e.g. a boss's Summon MobId), and for MobBody (client only)
-- BodyTint (Color3, multiplied into the body), BodyTintAmount (0..1, default 0.7) and VariantScale (x the body size).
do
	local function resolve(id: string, def: any, depth: number)
		local baseId = def.VariantOf
		local base = if type(baseId) == "string" then Mobs.Defs[baseId] else nil
		if not base or depth > 4 then
			warn(`[Mobs] variant {id}: unknown base {baseId}`)
			def.VariantOf = nil
			return
		end
		if base.VariantOf then
			resolve(baseId, base, depth + 1)
		end
		for key, value in base do
			if def[key] == nil and key ~= "Name" and key ~= "Phases" then
				def[key] = value
			end
		end
		def.Name = def.Name or base.Name
		if def.Phases == nil and base.Phases then
			def.Phases = base.Phases
		end
		def.BodyOf = def.BodyOf or base.BodyOf or baseId
		if type(def.HealthMult) == "number" then
			def.Health = math.max(math.round((def.Health or 1) * def.HealthMult), 1)
		end
		local damageMult = if type(def.DamageMult) == "number" then def.DamageMult else 1
		local overrides = if type(def.AttackOverrides) == "table" then def.AttackOverrides else {}
		if def.Attacks == base.Attacks and (damageMult ~= 1 or next(overrides) ~= nil) then
			local attacks = {}
			for key, attack in base.Attacks or {} do
				local copy = table.clone(attack)
				if type(copy.Damage) == "number" then
					copy.Damage = math.max(math.round(copy.Damage * damageMult), 1)
				end
				for field, value in overrides[key] or {} do
					copy[field] = value
				end
				attacks[key] = copy
			end
			def.Attacks = attacks
		end
		def.HealthMult, def.DamageMult, def.AttackOverrides = nil, nil, nil -- applied once, here
		def.VariantOf = nil
		def.VariantBase = baseId
	end
	for id, def in Mobs.Defs do
		if type(def) == "table" and def.VariantOf ~= nil then
			resolve(id, def, 0)
		end
	end
end

-- Pack roles (Mobs.Roles): each role's own attack goes into its def, built from the def's Basic damage. A def whose
-- Attacks / AttackOrder tables are shared with its variant base is copied first, so the base keeps its own.
do
	local function basicDamage(def: any): number
		local basic = def.Attacks and def.Attacks.Basic
		return if basic and type(basic.Damage) == "number" then basic.Damage else 12
	end
	local function own(def: any)
		if not def.OwnAttacks then
			def.Attacks = table.clone(def.Attacks or {})
			def.AttackOrder = table.clone(def.AttackOrder or { "Basic" })
			def.OwnAttacks = true
		end
	end
	local function add(def: any, key: string, attack: any)
		own(def)
		def.Attacks[key] = attack
		table.insert(def.AttackOrder, 1, key)
	end
	local function hasKind(def: any, kind: string): string?
		for key, attack in def.Attacks or {} do
			if type(attack) == "table" and attack.Kind == kind then
				return key
			end
		end
		return nil
	end
	local Roles = Mobs.Roles
	for id, def in Mobs.Defs do
		local role = if type(def) == "table" then def.PackRole else nil
		if role == false or role == nil then
			continue
		end
		local r = Roles[role]
		if not r then
			warn(`[Mobs] {id}: unknown PackRole {role}`)
			def.PackRole = nil
			continue
		end
		local damage = basicDamage(def)
		if role == "Mender" then
			add(def, "Mend", {
				Kind = "Mend", Name = "Mend", Windup = r.Channel, Impact = r.Channel, Cooldown = r.Cooldown, Recover = 0.4,
				Range = r.Range, HealPct = r.HealPct, ShieldPct = r.ShieldPct, ShieldTime = r.ShieldTime,
				Threshold = r.Threshold, InterruptPct = r.InterruptPct, MaxRange = 400,
			})
		elseif role == "Leader" then
			add(def, "Rally", {
				Kind = "Rally", Name = "Rally", Windup = r.RallyWindup, Impact = r.RallyWindup, Cooldown = r.RallyCooldown,
				Recover = 0.4, Radius = r.Radius, Haste = r.RallyHaste, Duration = r.RallyTime, ShieldPct = r.RallyShield,
				MaxRange = 400,
			})
		elseif role == "Charger" then
			local dash = hasKind(def, "Dash")
			if dash then
				local attack = def.Attacks[dash]
				if (attack.Windup or 0) < r.MinWindup then
					own(def)
					local copy = table.clone(attack)
					copy.Windup = r.MinWindup
					def.Attacks[dash] = copy
				end
			else
				add(def, "Rush", {
					Kind = "Dash", Name = "Rush", MinRange = 10, MaxRange = r.Length, NeedsSight = true, Speed = r.Speed,
					Length = r.Length, Width = r.Width, Windup = r.Windup, Damage = math.round(damage * r.RushMult),
					Cooldown = r.Cooldown, Recover = r.Recover, StopOnHit = true, Knockback = { Distance = 7, Duration = 0.25 },
				})
			end
		elseif role == "Summoner" then
			local summonId = def.SummonId
			if type(summonId) ~= "string" or Mobs.Defs[summonId] == nil then
				warn(`[Mobs] {id}: Summoner without a known SummonId ({summonId})`)
			elseif not hasKind(def, "Summon") then
				add(def, "Summon", {
					Kind = "Summon", Name = "Summon", MobId = summonId, Count = r.Count, MaxAlive = r.MaxAlive, Spread = r.Spread,
					Windup = r.Windup, Cooldown = r.Cooldown, Recover = 0.5, MaxRange = 60,
				})
			end
		elseif role == "Archer" then
			local keep = def.KeepRange
			add(def, "Evade", {
				Kind = "Evade", Name = "Evade", MaxRange = r.EvadeRange, Windup = r.Windup, Impact = r.Windup,
				Cooldown = r.Cooldown, Recover = 0.25, Distance = r.Distance, Speed = r.Speed,
			})
			if not keep then
				def.KeepRange = { Min = 14, Max = 30 }
				def.Archetype = "Kite"
			end
		end
		-- Bulwark: passive only (MobService's damage filter and guard steering)
	end
end

-- The definition for `mobId`, or nil.
function Mobs.Get(mobId: string?): any
	return if mobId then Mobs.Defs[mobId] else nil
end

-- The realm-1 mob ids (not the boss), for encounter tables and debug.
Mobs.Realm1 = table.freeze({ "sand_wraith", "anubite_jackal", "mummified_priest", "ammit_hound", "serpopard", "golem" })

return Mobs
