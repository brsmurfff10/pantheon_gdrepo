-- Data definitions for every ability. Handlers are chosen by Targeting; see
-- ServerScriptService.Services.AbilityHandlers. Unspecified fields take DEFAULTS.
--
-- Common fields:
--   DisplayName, Description, Targeting, Cooldown, CastTime, CastMoveSpeedMultiplier,
--   Damage, DamageType, Interruptible, Affects ("Enemies" | "Allies" | "All"), Color,
--   IconText (HUD placeholder glyph; use Geometric Shapes U+25A0-25FF, which Roblox fonts render), Range (max cursor distance for ground/targeted abilities),
--   FixedRange (true: a ground-targeted ability always lands Range studs away, toward the cursor),
--   Telegraph (true: everyone sees the cast's line/cone indicator during CastTime),
--   Cancellable (default true; false: the Cancel Cast key cannot abandon its wind-up)
-- CastTime > 0 uses late aim: direction and target point are taken from the cursor when the cast
-- finishes, not when it starts. Dashes usually have no CastTime and go toward the cursor on press; a
-- dash with a CastTime (a brace) charges toward the cursor where it is when the cast finishes.
-- Projectile = { Speed, Radius, Range, Pierce, Count, Spread }
--   Count > 1 fires an evenly spaced fan covering Spread degrees.
-- Fork = { Count, Spread, Range, Damage, Speed, Radius }: a projectile that strikes someone splits into
--   Count smaller ones fanning on behind them across Spread degrees (passing through that target).
-- Lightning rods (RodService; each stands 7s): PlantRod = true leaves one where a dash starts;
--   Rod = { FlightTime } (GroundArea) throws one to the target point; DetonatesRods = { Radius, Damage,
--   Statuses } makes a projectile that strikes one of the caster's rods explode it; Storm = { Radius,
--   Damage, Statuses } (SelfBuff) explodes every one of the caster's rods (refused while they have none).
-- Recast = { Window }: a teleport dash that can be used again within Window seconds, whatever its
--   cooldown, to return to where it started; with PlantRod it swaps places with the rod it left there.
-- AimWithMovement = true: aimed along the held movement keys if any are held, otherwise at the cursor.
-- Barrier = { Distance, Length, Duration } (Targeting Barrier): a wall in front of the caster, square
--   to their aim, that stops enemy projectiles. Barrier = { Radius, Duration } instead: a bubble of that
--   radius at the cursor (within Range; the caster sees where), which enemy projectiles cannot pass
--   into or out of.
-- AllyHeal (with Affects = "All"): allies the ability reaches are healed for this much instead of being
--   hit (a projectile heals the first ally it reaches; a cone heals every ally in it).
-- SelfHeal (projectiles): the caster heals this much whenever the projectile reaches someone, ally or
--   enemy (not when it is countered).
-- Encumber = { Multiplier, Duration }: after firing, the caster keeps moving at Multiplier speed for
--   Duration seconds, so firing again and again keeps them slowed between casts.
-- Whirlpool = { Gather, PullDuration } (Targeting GroundArea, with Area = { Radius }): a whirlpool opens
--   at the target point (everyone sees it) and gathers for Gather seconds, then drags every enemy in
--   Radius to its centre over PullDuration, where they take Damage and OnHit.
-- CleanseAllies = true (Targeting SelfArea): also removes every debuff from allies in the area,
--   including the caster.
-- Phase = { Duration, MoveSpeedMultiplier } (Targeting SelfBuff): dissolve into smoke for Duration;
--   invulnerable, projectiles pass through, cannot use abilities, can still move.
-- Hook = { PullSpeed }: a projectile that, on hitting an enemy, pulls the caster to it, or on
--   hitting a wall pulls the caster to the wall (studs/s). Missed or countered hooks do nothing.
-- Dash = { Distance, Startup, Duration, Recovery, Invulnerable, Teleport, Collide }
--   DirectionalDash always travels Distance; TargetedDash travels min(cursor distance, Distance).
--   Teleport = true relocates instantly after Startup instead of travelling.
--   Telegraph = true: everyone sees a lane to the full Distance, filling over Startup.
--   Collide = { Damage, Stun, KnockbackDistance, KnockbackDuration, Carry }: stop at the first enemy on
--   the path and apply these to it. Carry = { Distance, Duration, WallStun }: the caster drives the
--   enemy onward with them; if a wall stops it short, it is stunned for WallStun.
--   Leap = { Radius, Pull, PullDuration }: everyone sees the landing circle; on landing, enemies in
--   Radius are interrupted and pulled Pull studs toward the caster.
-- Cone = { Range, Angle }: hits enemies in front of the caster with line of sight.
-- Airborne = { Height }: the caster rises Height studs on the spot during CastTime and comes down as it
--   ends, invulnerable while in the air (the rise is cosmetic; aim still follows the cursor).
-- Combo = { Window, Steps = { { field overrides } } }: each use advances to the next step (any
--   field: Cone, Damage, CastTime, Cooldown...), back to the first after the last step or when
--   Window seconds pass between uses.
-- Zone = { Radius, Duration, TickInterval, ShroudAllies, CasterInvisible }: persistent area; Damage
--   is per tick to enemies inside, allies inside are Shrouded if ShroudAllies, and the caster is
--   Invisible while inside if CasterInvisible (using an ability reveals them until the next tick).
-- Area = { Radius, StrikeRadius, Warning, Strikes = { { Offset: Vector2 (fraction of Radius), Delay } } }
--   Each strike shows a telegraph for Warning seconds, then hits everything within StrikeRadius.
--   With Tick = { Damage, Interval } the strikes are visual only and everything in Radius takes
--   Damage every Interval for the whole barrage instead.
-- OnHit = { Statuses = { { Status, Duration } }, FadingSnare (seconds), Poison, Petrify }: FadingSnare drops
--   the target's speed to 0 and restores it evenly over that many seconds.
--   Poison = { Damage, Ticks }: Damage every second for Ticks seconds; re-applying refreshes it.
--   Petrify = { Duration, Shell }: turned to stone (no moving, turning or acting) with a Shell shield;
--   breaking the shell ends it early.
--   ConsumeScorch = { Damage, Statuses }: if the target is Scorched, the Scorch is used up for this
--   bonus damage and these statuses (checked before this hit's own Statuses are applied).
--   Pull = { Speed, Gap }: drags the target toward the caster (studs/s), stopping Gap studs away.
--   Knockback = { Distance, Duration }: shoves the target Distance studs straight away from the caster.
-- PrimeCombo = { Step, Window }: after this ability, the caster's Combo ability continues from Step
--   if used within Window seconds.
-- Splash = { FlightTime, Heal, Cleanse } (Targeting GroundArea, with Area = { Radius }): thrown to the
--   target point, landing after FlightTime. Heal heals the one ally nearest the centre; Cleanse
--   removes every debuff from all allies in the area.
-- SelfShield = { Amount, Duration } (Targeting SelfBuff): a shield on the caster.
-- Charges = { Count, Recharge }: the slot holds up to Count uses, regaining one every Recharge
--   seconds; Cooldown is then only the minimum gap between uses.
-- PlantedTime (seconds): the caster cannot move or dash for this long after using the ability.
-- Cleave = { Range, Angle } (a dash): a cone strike from where the dash ends, the moment it gets there.
-- Gamble = { FlightTime, Explosion = { Damage }, Poison = { Damage, Poison = { Damage, Ticks } },
--   Slow = { Damage, Slowed } } (Targeting GroundArea, with Area = { Radius }): one of the three potions
--   (the one lit when its Toggle shuffle is stopped) is lobbed to the target point and hits every enemy in
--   the area as it lands. A potion with Ignite = { Damage, Ticks } also sets alight Oiled enemies and oil
--   puddles it reaches, like OnHit.Ignite.
-- Toggle = { Interval, Duration, MoveSpeedMultiplier, Options }: the first press starts a shuffle through
--   Options choices (one lit every Interval seconds), moving at MoveSpeedMultiplier; the second press uses
--   the lit one and starts the cooldown. It ends by itself after Duration, or with Cancel Cast.
-- AimOnHold = true (GroundArea): holding the key shows where it will land; releasing casts it.
-- OilPool = { FlightTime, Duration, OilDuration, TickInterval } (Targeting GroundArea, with Area =
--   { Radius }): an oil puddle at the target point for Duration; enemies in it are Oiled and Slowed for
--   OilDuration, refreshed while they stay.
-- Statue = { Duration, Heal, HealTicks, Radius, Damage, Knockback = { Distance, Duration } } (Targeting
--   SelfBuff): turned to gold for Duration (no moving or acting, no damage taken), healing Heal in
--   HealTicks steps; then the gold bursts, hitting and knocking back enemies within Radius.
-- OnHit.Ignite = { Damage, Ticks }: an Oiled target goes up in flames (the oil is used up) and burns for
--   Damage a second over Ticks seconds; on a SelfArea hit, oil puddles it reaches burn up too, setting
--   everyone in them alight.
-- Dash.Haste = { Duration, Multiplier }: move speed multiplied once the dash ends.
-- TeamShield = { Radius, Amount, Duration } (Targeting SelfBuff): shields the caster and allies within
--   Radius for Amount, lasting Duration.
-- Channel = { Count, Interval, MoveSpeedMultiplier } (projectiles): a channel of Count shots, one every
--   Interval seconds (the first at once), each fired along the caster's facing at that moment; the caster
--   moves at MoveSpeedMultiplier and cannot use other abilities until the last one. A stun ends it.
-- EndOnRecast = true: the effect (a Burrow or a Barrier Ring) lasts until it runs out or the caster presses
--   the slot again to end it early; the cooldown starts when it ends.
-- Burrow = { Duration, MoveSpeedMultiplier, Radius, SurfaceTime, ShieldPerHit, ShieldDuration } (Targeting
--   SelfBuff, with EndOnRecast): go underground for Duration (invulnerable, projectiles pass over, passes
--   under ability walls, no other abilities). When it ends the caster stops for SurfaceTime (still
--   underground; everyone sees the area), then surfaces, hitting enemies within Radius with Damage and
--   OnHit, and shielding the caster for ShieldPerHit per enemy hit, for ShieldDuration.
-- Barrier = { Ring = { Radius, Segments, Height, Thickness }, Duration } (with EndOnRecast): a solid ring
--   of wall round the caster: nothing walks, dashes or shoots through it (it counts as arena geometry),
--   only a Burrow passes under it.
-- Zone.Follow = true: the zone stays centred on the caster as they move.
-- OnHit.Crystallize = { Delay, Duration, Shell }: crystal climbs the target (Crystallizing, a debuff a
--   cleanse removes) and after Delay seconds they are petrified for Duration with a Shell shield.
-- Mark = { Stacks, Window, Damage, Statuses }: each hit adds a stack on the target (per caster);
--   at Stacks they are consumed for Damage and Statuses. Stacks lapse after Window seconds unhit.
-- Counter = { Duration, MoveSpeedMultiplier, TriggerGrace, OnMelee = Reaction, OnProjectile = Reaction }
--   While the stance lasts, melee and projectile hits are negated. The first one triggers the matching
--   Reaction; the stance then ends after TriggerGrace (so a volley that lands together is all negated).
--   Area strikes and zones are not countered. Hold = true: a held shield instead, blocking (and
--   reacting to) every hit for the whole Duration. FrontArc (degrees): only hits from in front count.
--   Reaction = { Damage (to the attacker), AttackerStatuses = { { Status, Duration } },
--     Knockback = { Distance, Duration } (attacker, away from you), SelfShield = { Amount, Duration },
--     SelfInvulnerable (seconds), SelfInvisible (seconds; ends early when you start an ability),
--     ResetSlots = { slot } (your cooldowns),
--     Reflect (projectile only: fires the projectile back at its owner as yours),
--     Teleport = { Mode = "Away" | "Behind" | "Front", Distance, MaxRange } (away from, behind, or
--       Distance studs in front of the attacker; Front only lunges if they are within MaxRange) }

local CombatTypes = require(script.Parent.CombatTypes)

local T = CombatTypes.Targeting

local DEFAULTS = {
	Cooldown = 0,
	CastTime = 0,
	CastMoveSpeedMultiplier = 1,
	Damage = 0,
	DamageType = CombatTypes.DamageType.Magic,
	Interruptible = true,
	Affects = "Enemies",
	Color = Color3.fromRGB(230, 230, 255),
}

-- Astral Barrage pattern: an outer ring of strikes spiralling clockwise, then a final centre strike.
-- Deterministic so opponents can read and dodge it.
local function barrageStrikes()
	local strikes = {}
	-- Three laps of six strikes, then the centre, so the barrage lasts 5s including the final
	-- strike's 0.55s warning.
	local ringCount, laps, gap = 6, 3, 0.25
	for i = 0, ringCount * laps - 1 do
		local angle = i / ringCount * math.pi * 2
		table.insert(strikes, { Offset = Vector2.new(math.cos(angle), math.sin(angle)) * 0.62, Delay = i * gap })
	end
	table.insert(strikes, { Offset = Vector2.zero, Delay = 5 - 0.55 })
	return strikes
end

local definitions = {
	----------------------------------------------------------------------------------------------
	-- Vex: precision ranged damage. Strong poke and an ultimate that zones; fragile and relies on
	-- Blink and Arcane Snare to keep melee champions away.
	----------------------------------------------------------------------------------------------
	VexShard = {
		DisplayName = "Starshard",
		Description = "Fire a quick shard of starlight. Every third hit on the same enemy within 4s deals 10 bonus damage and roots them for 1s.",
		IconText = "◆",
		Targeting = T.DirectionalProjectile,
		Cooldown = 0.55,
		CastTime = 0.25,
		CastMoveSpeedMultiplier = 0.55,
		Damage = 8,
		Color = Color3.fromRGB(190, 150, 255),
		Mark = { Stacks = 3, Window = 4, Damage = 10, Statuses = { { Status = CombatTypes.Status.Rooted, Duration = 1 } } },
		Projectile = { Speed = 90, Radius = 0.6, Range = 52, Pierce = false },
	},

	PiercingBolt = {
		DisplayName = "Piercing Bolt",
		Description = "After a short wind-up, fire a very fast bolt that passes through every enemy in its path.",
		IconText = "▶",
		Targeting = T.DirectionalProjectile,
		Cooldown = 6,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0.25,
		Telegraph = true,
		Damage = 18,
		Color = Color3.fromRGB(120, 220, 255),
		Projectile = { Speed = 140, Radius = 0.45, Range = 43, Pierce = true },
	},

	ArcaneSnare = {
		DisplayName = "Arcane Snare",
		Description = "Fire a slow orb that roots the first enemy hit for 1.2 seconds.",
		IconText = "◎",
		Targeting = T.DirectionalProjectile,
		Cooldown = 10,
		CastTime = 0.3,
		CastMoveSpeedMultiplier = 0.5,
		Damage = 6,
		Color = Color3.fromRGB(255, 120, 220),
		Projectile = { Speed = 55, Radius = 0.95, Range = 42, Pierce = false },
		OnHit = { Statuses = { { Status = CombatTypes.Status.Rooted, Duration = 1.2 } } },
	},

	AstralBarrage = {
		DisplayName = "Astral Barrage",
		Description = "Mark an area. Stars rain down on it in a clockwise spiral, finishing at the centre. Lasts 5s. Enemies in the area take 2 damage every 0.5s and are slowed by 20% for 1s (refreshed while they stay in it).",
		IconText = "◈",
		Targeting = T.GroundArea,
		Cooldown = 15,
		CastTime = 0.25,
		CastMoveSpeedMultiplier = 0.3,
		Telegraph = true,
		Range = 38,
		Damage = 14,
		Color = Color3.fromRGB(255, 215, 110),
		Area = { Radius = 8, StrikeRadius = 3.5, Warning = 0.55, Strikes = barrageStrikes(), Tick = { Damage = 2, Interval = 0.5 } },
		OnHit = { Statuses = { { Status = CombatTypes.Status.Slowed, Duration = 1 } } },
	},

	PrismWard = {
		DisplayName = "Prism Ward",
		Description = "Counter for 2s. Melee: blink away and silence the attacker. Projectile: reflect it back at its owner.",
		IconText = "◊",
		Targeting = T.Counter,
		Cooldown = 9,
		Interruptible = false,
		Color = Color3.fromRGB(200, 170, 255),
		Counter = {
			Duration = 2,
			MoveSpeedMultiplier = 0.5,
			TriggerGrace = 0.2,
			OnMelee = {
				Teleport = { Mode = "Away", Distance = 10 },
				AttackerStatuses = { { Status = CombatTypes.Status.Silenced, Duration = 1.5 } },
			},
			OnProjectile = { Reflect = true },
		},
	},

	Blink = {
		DisplayName = "Blink",
		Description = "Teleport toward the cursor, up to 11 studs. Cannot pass through walls.",
		IconText = "◇",
		Targeting = T.TargetedDash,
		Cooldown = 9,
		Interruptible = false,
		Color = Color3.fromRGB(170, 140, 255),
		Dash = { Distance = 11, Startup = 0.06, Duration = 0, Recovery = 0.12, Invulnerable = false, Teleport = true },
	},

	----------------------------------------------------------------------------------------------
	-- Bront: melee bruiser. High health and reliable close-range damage; Charge and Earthshatter
	-- force engagements. Every threat is telegraphed and he must close distance to deal damage.
	----------------------------------------------------------------------------------------------
	BrontStrike = {
		DisplayName = "Maul",
		Description = "Swing in a short arc in front of you.",
		IconText = "■",
		Targeting = T.Cone,
		Cooldown = 0.75,
		CastTime = 0.25,
		CastMoveSpeedMultiplier = 0.5,
		Damage = 12,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 170, 90),
		Cone = { Range = 6.5, Angle = 110 },
	},

	SeismicCleave = {
		DisplayName = "Seismic Cleave",
		Description = "Wind up, then cleave a wide cone in front of you.",
		IconText = "◥",
		Targeting = T.Cone,
		Cooldown = 6,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0.3,
		Telegraph = true,
		Damage = 22,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 120, 60),
		Cone = { Range = 11, Angle = 75 },
	},

	Charge = {
		DisplayName = "Charge",
		Description = "Brace for a moment, then rush forward. The first enemy in your path takes damage and is driven along with you; slamming them into a wall stuns them for 0.25s.",
		IconText = "►",
		Targeting = T.DirectionalDash,
		Cooldown = 9,
		Interruptible = false,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 200, 80),
		Dash = {
			Distance = 20.4,
			Startup = 0.22, -- includes a 0.1s wind-up while the charge lane fills (Telegraph)
			Telegraph = true,
			Duration = 0.34, -- 60 studs/s; a carrying charge keeps this speed for its longer path
			Recovery = 0.15,
			Invulnerable = false,
			Collide = { Damage = 10, Carry = { Distance = 10.8, Duration = 0.18, WallStun = 0.25 } },
		},
	},

	BrontCleaves = {
		DisplayName = "Cleaving Axe",
		Description = "Melee combo: a wide cleave, then a heavier backswing. Resets if you pause.",
		IconText = "■",
		Targeting = T.Cone,
		CastMoveSpeedMultiplier = 0.5,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 170, 90),
		-- Base values are step 1; Combo.Steps override them per swing.
		Cooldown = 0.45,
		CastTime = 0.2,
		Damage = 11,
		Cone = { Range = 7, Angle = 110 },
		Combo = {
			Window = 1.0,
			Steps = {
				{ Cone = { Range = 7, Angle = 110 }, Damage = 11, CastTime = 0.2, Cooldown = 0.45 },
				{ Cone = { Range = 7.5, Angle = 130 }, Damage = 15, CastTime = 0.28, Cooldown = 0.9 },
			},
		},
	},

	AxeThrow = {
		DisplayName = "Axe Throw",
		Description = "Hurl your axe. The first enemy hit is snared: their speed drops to nothing and recovers over 1.5s.",
		IconText = "◥",
		Targeting = T.DirectionalProjectile,
		Cooldown = 7,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0.4,
		Telegraph = true,
		Damage = 14,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 150, 70),
		Projectile = { Speed = 70, Radius = 0.7, Range = 32, Pierce = false },
		OnHit = { FadingSnare = 1.5 },
	},

	IronRally = {
		DisplayName = "Iron Rally",
		Description = "Raise a rallying shield: you and allies within 12 studs gain a 15 shield for 3s.",
		IconText = "◉",
		Targeting = T.SelfBuff,
		Cooldown = 15,
		Interruptible = false,
		Affects = "Allies",
		Color = Color3.fromRGB(255, 210, 120),
		TeamShield = { Radius = 12, Amount = 15, Duration = 3 },
	},

	BrontLeap = {
		DisplayName = "Mountain Leap",
		Description = "Leap toward the cursor, up to 24 studs. Everyone sees where you will land. Enemies under you are pulled in and their casts are interrupted.",
		IconText = "◐",
		Targeting = T.TargetedDash,
		Cooldown = 8,
		Interruptible = false,
		Color = Color3.fromRGB(230, 140, 70),
		Dash = {
			Distance = 24,
			Startup = 0.05,
			Duration = 0.45,
			Recovery = 0.15,
			Invulnerable = false,
			Leap = { Radius = 6.25, Pull = 3, PullDuration = 0.2 },
		},
	},

	Earthshatter = {
		DisplayName = "Earthshatter",
		Description = "Slam a target area. After a clear warning it erupts, damaging and stunning enemies inside.",
		IconText = "◉",
		Targeting = T.GroundArea,
		Cooldown = 40,
		CastTime = 0.55,
		CastMoveSpeedMultiplier = 0.2,
		Telegraph = true,
		Range = 24,
		Damage = 28,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(230, 110, 50),
		Area = { Radius = 7, StrikeRadius = 7, Warning = 0.9 },
		OnHit = { Statuses = { { Status = CombatTypes.Status.Stunned, Duration = 0.9 } } },
	},

	Bulwark = {
		DisplayName = "Bulwark",
		Description = "Hold up your shield for 3s. Projectiles hitting it from the front are reflected; melee attackers that strike it are stunned for 1s.",
		IconText = "▣",
		Targeting = T.Counter,
		Cooldown = 10,
		Interruptible = false,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 190, 110),
		Counter = {
			Duration = 3,
			MoveSpeedMultiplier = 0.5,
			TriggerGrace = 0.2,
			Hold = true,
			FrontArc = 180,
			OnMelee = { AttackerStatuses = { { Status = CombatTypes.Status.Stunned, Duration = 1 } } },
			OnProjectile = { Reflect = true },
		},
	},

	CombatRoll = {
		DisplayName = "Combat Roll",
		Description = "Roll a short distance toward the cursor. Long cooldown; no invulnerability.",
		IconText = "◐",
		Targeting = T.DirectionalDash,
		Cooldown = 7,
		Interruptible = false,
		Color = Color3.fromRGB(220, 170, 120),
		Dash = { Distance = 9, Startup = 0.05, Duration = 0.22, Recovery = 0.12, Invulnerable = false },
	},

	----------------------------------------------------------------------------------------------
	-- Nyx: mobile skirmisher. Lowest health and damage per hit, but the most mobility: dives in
	-- with Shadowstep, bursts with Shadow Blades and hides her team's health inside Nightfall.
	----------------------------------------------------------------------------------------------
	NyxDagger = {
		DisplayName = "Umbral Dagger",
		Description = "Throw a quick, light dagger.",
		IconText = "▲",
		Targeting = T.DirectionalProjectile,
		Cooldown = 10,
		CastTime = 0.2,
		CastMoveSpeedMultiplier = 0.7,
		Damage = 6,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(120, 255, 200),
		Projectile = { Speed = 100, Radius = 0.5, Range = 40, Pierce = false },
	},

	Shadowstep = {
		DisplayName = "Shadowstep",
		Description = "Dash toward the cursor, untargetable while moving.",
		IconText = "◤",
		Targeting = T.DirectionalDash,
		Cooldown = 6,
		Interruptible = false,
		Color = Color3.fromRGB(90, 220, 190),
		Dash = { Distance = 14, Startup = 0.03, Duration = 0.16, Recovery = 0.06, Invulnerable = true },
	},

	Fade = {
		DisplayName = "Fade",
		Description = "Counter for 2s. When hit, vanish: invisible to enemies for 3s (ends if you use an ability). Melee: reappear behind the attacker and strike. Projectile: also untargetable for 1s and Shadow Shift is refreshed.",
		IconText = "◌",
		Targeting = T.Counter,
		Cooldown = 8,
		Interruptible = false,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(120, 255, 200),
		Counter = {
			Duration = 2,
			MoveSpeedMultiplier = 0.7,
			TriggerGrace = 0.2,
			OnMelee = {
				Teleport = { Mode = "Behind", Distance = 3.5 },
				Damage = 12,
				SelfInvisible = 3,
			},
			OnProjectile = {
				SelfInvulnerable = 1,
				ResetSlots = { "Space" },
				SelfInvisible = 3,
			},
		},
	},

	ShadeCombo = {
		DisplayName = "Shade Strikes",
		Description = "Melee combo: stab, stab, then a wide cleave that hits harder. Resets if you pause.",
		IconText = "▪",
		Targeting = T.Cone,
		CastMoveSpeedMultiplier = 0.75,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(120, 255, 200),
		-- Base values are step 1; Combo.Steps override them per swing.
		Cooldown = 0.3,
		CastTime = 0.12,
		Damage = 6,
		Cone = { Range = 6, Angle = 35 },
		Combo = {
			Window = 0.9,
			Steps = {
				{ Cone = { Range = 6, Angle = 35 }, Damage = 6, CastTime = 0.12, Cooldown = 0.3 }, -- stab
				{ Cone = { Range = 6, Angle = 35 }, Damage = 6, CastTime = 0.12, Cooldown = 0.3 }, -- stab
				{ Cone = { Range = 5.5, Angle = 140 }, Damage = 12, CastTime = 0.22, Cooldown = 0.8 }, -- cleave
			},
		},
	},

	UmbralHook = {
		DisplayName = "Umbral Hook",
		Description = "Throw a hooked blade. If it hits an enemy, Nyx is pulled to them; if it hits a wall, Nyx is pulled to the wall.",
		IconText = "►",
		Targeting = T.DirectionalProjectile,
		Cooldown = 8,
		CastTime = 0.25,
		CastMoveSpeedMultiplier = 0.5,
		Damage = 8,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(120, 255, 200),
		Projectile = { Speed = 95, Radius = 0.6, Range = 34, Pierce = false },
		Hook = { PullSpeed = 70 },
	},

	ShadowBlades = {
		DisplayName = "Shadow Blades",
		Description = "Throw five blades in a fan. Point-blank, several can hit the same target.",
		IconText = "▲",
		Targeting = T.DirectionalProjectile,
		Cooldown = 7,
		CastTime = 0.35,
		CastMoveSpeedMultiplier = 0.5,
		Damage = 6,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(160, 255, 220),
		Projectile = { Speed = 75, Radius = 0.5, Range = 30, Pierce = false, Count = 5, Spread = 44 },
	},

	Nightfall = {
		DisplayName = "Nightfall",
		Description = "Fill the area around you with shadow smoke for 5s. While inside it you are invisible (attacking reveals you briefly). Enemies inside take damage; your allies inside appear to enemies as silhouettes with hidden health.",
		IconText = "●",
		Targeting = T.SelfArea,
		Cooldown = 15,
		CastTime = 0.25,
		CastMoveSpeedMultiplier = 0.4,
		Damage = 4,
		Color = Color3.fromRGB(70, 40, 120),
		Zone = { Radius = 13, Duration = 5, TickInterval = 0.5, ShroudAllies = true, CasterInvisible = true },
	},

	PhaseShift = {
		DisplayName = "Phase Shift",
		Description = "Dissolve into arcane smoke for 2s: invulnerable, projectiles pass through you and you move 50% faster, but you cannot use abilities. You reform when it ends.",
		IconText = "◌",
		Targeting = T.SelfBuff,
		Cooldown = 12,
		Interruptible = false,
		Color = Color3.fromRGB(170, 140, 255),
		Phase = { Duration = 2, MoveSpeedMultiplier = 1.5 },
	},

	EvasiveDash = {
		DisplayName = "Shadow Shift",
		Description = "Dissolve into shadow and reappear at the cursor, up to 14 studs away. Cannot pass through walls.",
		IconText = "◁",
		Targeting = T.TargetedDash,
		Cooldown = 5.5,
		Interruptible = false,
		Color = Color3.fromRGB(110, 230, 200),
		Dash = { Distance = 14, Startup = 0.1, Duration = 0, Recovery = 0.08, Invulnerable = false, Teleport = true },
	},

	----------------------------------------------------------------------------------------------
	-- Liora: healer. Fragile, with slow poison damage; keeps allies alive with heals and cleanses
	-- and locks down a diver with Petrify (which also shields them, so it can be broken).
	----------------------------------------------------------------------------------------------
	VenomDart = {
		DisplayName = "Venom Dart",
		Description = "Hurl a toxic orb that poisons the first enemy hit for 2 damage per second for 5s. You stand still while throwing.",
		IconText = "▲",
		Targeting = T.DirectionalProjectile,
		Cooldown = 1,
		CastTime = 0.3,
		CastMoveSpeedMultiplier = 0,
		Damage = 8,
		Color = Color3.fromRGB(150, 230, 90),
		Projectile = { Speed = 80, Radius = 0.55, Range = 42, Pierce = false },
		OnHit = { Poison = { Damage = 2, Ticks = 5 } },
	},

	MendingFlask = {
		DisplayName = "Mending Flask",
		Description = "Throw a healing flask at the target area. It splashes on landing and heals the one ally nearest its centre (including you) for 25. Holds 3 flasks, refilling one every 2s. You stand still while throwing.",
		IconText = "◉",
		Targeting = T.GroundArea,
		Cooldown = 0.25,
		Charges = { Count = 3, Recharge = 2 },
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Range = 30,
		Affects = "Allies",
		Color = Color3.fromRGB(120, 240, 160),
		Area = { Radius = 4 },
		Splash = { FlightTime = 0.1, Heal = 25 },
	},

	PurifyingFlash = {
		DisplayName = "Purifying Flash",
		Description = "Instantly lob a flash that, 1s later, bursts in white light at the target area, removing every debuff (stun, root, snare, slow, silence, poison, petrify, marks) from allies inside, including you.",
		IconText = "◇",
		Targeting = T.GroundArea,
		Cooldown = 12,
		Interruptible = false,
		Range = 25,
		Affects = "Allies",
		Color = Color3.fromRGB(245, 245, 255),
		Area = { Radius = 5 },
		Splash = { FlightTime = 1, Cleanse = true },
	},

	Petrify = {
		DisplayName = "Petrify",
		Description = "After a 1s cast, loose an arrow of stone. The first enemy hit is petrified for 4s: frozen in place and unable to act, but encased in a 20 stone shield. Breaking the shield frees them. You stand still while drawing.",
		IconText = "▣",
		Targeting = T.DirectionalProjectile,
		Cooldown = 14,
		CastTime = 1,
		CastMoveSpeedMultiplier = 0,
		Telegraph = true,
		Color = Color3.fromRGB(175, 175, 185),
		Projectile = { Speed = 65, Radius = 0.8, Range = 30, Pierce = false },
		OnHit = { Petrify = { Duration = 4, Shell = 20 } },
	},

	Tumble = {
		DisplayName = "Tumble",
		Description = "Roll toward the cursor, invulnerable while rolling. Afterwards you move 20% faster for 2s.",
		IconText = "◑",
		Targeting = T.DirectionalDash,
		Cooldown = 15,
		Interruptible = false,
		Color = Color3.fromRGB(150, 235, 200),
		Dash = {
			Distance = 10,
			Startup = 0.03,
			Duration = 0.3,
			Recovery = 0.05,
			Invulnerable = true,
			Haste = { Duration = 2, Multiplier = 1.2 },
		},
	},

	Sanctuary = {
		DisplayName = "Sanctuary",
		Description = "Wrap yourself in a 50 shield for 4s.",
		IconText = "◎",
		Targeting = T.SelfBuff,
		Cooldown = 14,
		Interruptible = false,
		Color = Color3.fromRGB(190, 255, 220),
		SelfShield = { Amount = 50, Duration = 4 },
	},

	----------------------------------------------------------------------------------------------
	-- Korrin: melee brawler. Abilities set up Scorch (Ember Jab's uppercut, Cinder Chain, Kindling
	-- Guard) and cash it in (Searing Haymaker, Eruption) for stuns, so his combos reward ordering.
	-- A Scorched enemy can see the mark and dodge or cleanse the follow-up.
	----------------------------------------------------------------------------------------------
	KorrinJab = {
		DisplayName = "Ember Jab",
		Description = "Melee combo: jab, jab, then a rising uppercut that Scorches the enemy for 3s. Resets if you pause.",
		IconText = "▪",
		Targeting = T.Cone,
		CastMoveSpeedMultiplier = 0.6,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 140, 50),
		-- Base values are step 1; Combo.Steps override them per swing.
		Cooldown = 0.3,
		CastTime = 0.12,
		Damage = 7,
		Cone = { Range = 5.5, Angle = 50 },
		Combo = {
			Window = 0.9,
			Steps = {
				{ Cone = { Range = 5.5, Angle = 50 }, Damage = 7, CastTime = 0.12, Cooldown = 0.3 }, -- jab
				{ Cone = { Range = 5.5, Angle = 50 }, Damage = 7, CastTime = 0.12, Cooldown = 0.3 }, -- jab
				{ -- uppercut
					Cone = { Range = 6, Angle = 90 },
					Damage = 12,
					CastTime = 0.25,
					Cooldown = 0.8,
					OnHit = { Statuses = { { Status = CombatTypes.Status.Scorched, Duration = 3 } } },
				},
			},
		},
	},

	SearingHaymaker = {
		DisplayName = "Searing Haymaker",
		Description = "Rise into the air for 0.5s, invulnerable, while you swing the impact circle in front of you with your aim, then come down and slam a burning fist into it: 14 damage and a 0.5s stun to enemies within 4 studs of its centre, 5 studs in front of you. Scorched enemies take 10 bonus damage, using up the Scorch.",
		IconText = "◥",
		Targeting = T.GroundArea,
		Cooldown = 6,
		CastTime = 0.5, -- the airtime; the impact circle turns with your aim until the slam
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Cancellable = false, -- once he jumps, the slam is coming
		Airborne = { Height = 4 },
		Range = 5,
		FixedRange = true,
		Damage = 14,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 110, 40),
		Area = { Radius = 4, StrikeRadius = 4, Warning = 0 },
		OnHit = {
			ConsumeScorch = { Damage = 10 },
			Statuses = { { Status = CombatTypes.Status.Stunned, Duration = 0.5 } },
		},
	},

	KindlingGuard = {
		DisplayName = "Kindling Guard",
		Description = "Counter for 2s, blocking melee and projectile hits. When hit, the attacker takes 6 damage, is Scorched for 3s and stunned for 0.4s; if they are within 16 studs you also lunge to them.",
		IconText = "◎",
		Targeting = T.Counter,
		Cooldown = 10,
		Interruptible = false,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 150, 60),
		Counter = {
			Duration = 2,
			MoveSpeedMultiplier = 0.3,
			TriggerGrace = 0.2,
			OnMelee = {
				Teleport = { Mode = "Front", Distance = 3.2, MaxRange = 16 },
				Damage = 6,
				AttackerStatuses = {
					{ Status = CombatTypes.Status.Stunned, Duration = 0.4 },
					{ Status = CombatTypes.Status.Scorched, Duration = 3 },
				},
			},
			OnProjectile = {
				Teleport = { Mode = "Front", Distance = 3.2, MaxRange = 16 },
				Damage = 6,
				AttackerStatuses = {
					{ Status = CombatTypes.Status.Stunned, Duration = 0.4 },
					{ Status = CombatTypes.Status.Scorched, Duration = 3 },
				},
			},
		},
	},

	CinderChain = {
		DisplayName = "Cinder Chain",
		Description = "Throw a hooked chain. The first enemy hit is dragged to your feet and Scorched for 3s.",
		IconText = "►",
		Targeting = T.DirectionalProjectile,
		Cooldown = 9,
		CastTime = 0.25,
		CastMoveSpeedMultiplier = 0.4,
		Telegraph = true,
		Damage = 8,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 130, 50),
		Projectile = { Speed = 75, Radius = 0.6, Range = 24, Pierce = false },
		OnHit = {
			Pull = { Speed = 45, Gap = 3.2 },
			Statuses = { { Status = CombatTypes.Status.Scorched, Duration = 3 } },
		},
	},

	Eruption = {
		DisplayName = "Eruption",
		Description = "Rise for 0.5s, then slam the ground: 18 damage to enemies within 7 studs. Scorched enemies are stunned for 0.8s, using up the Scorch.",
		IconText = "◉",
		Targeting = T.SelfArea,
		Cooldown = 30,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0,
		Damage = 18,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 100, 30),
		Area = { Radius = 7 },
		OnHit = { ConsumeScorch = { Statuses = { { Status = CombatTypes.Status.Stunned, Duration = 0.8 } } } },
	},

	BlazeRush = {
		DisplayName = "Blaze Rush",
		Description = "Brace for 0.5s, aiming freely, then charge up to 49.5 studs toward the cursor in a streak of fire, stopping at the first enemy in your path, knocking them back 3 studs and stunning them for 0.4s. Your next Ember Jab within 1.5s of the charge skips straight to the uppercut.",
		IconText = "◤",
		Targeting = T.DirectionalDash,
		Cooldown = 7,
		CastTime = 0.5, -- the brace: the charge lane turns with your aim
		CastMoveSpeedMultiplier = 0,
		Telegraph = true,
		Interruptible = false,
		Color = Color3.fromRGB(255, 150, 60),
		Dash = {
			Distance = 49.5,
			Startup = 0.03,
			Duration = 0.6, -- 82.5 studs/s
			Recovery = 0.06,
			Invulnerable = false,
			Collide = { Damage = 0, Stun = 0.4, KnockbackDistance = 3, KnockbackDuration = 0.15 },
		},
		-- Primed when the charge starts, so the window covers the charge (0.69s) plus 1.5s.
		PrimeCombo = { Step = 3, Window = 2.19 },
	},

	----------------------------------------------------------------------------------------------
	-- Thessa: ranged mage who fights through lightning rods. Static Step and Pylon Toss plant them;
	-- Forked Lightning detonates one it strikes (a long stun) and Thunderhead detonates them all, so
	-- she controls space, and enemies play around rods they can see.
	----------------------------------------------------------------------------------------------
	SparkBolt = {
		DisplayName = "Spark Bolt",
		Description = "Fire bolts of lightning, 6 damage each: one per click, or hold to fire continuously. After the third in a row, 1s before the next. Resets if you pause. You move at half speed while firing.",
		IconText = "▲",
		Targeting = T.DirectionalProjectile,
		CastTime = 0.1,
		CastMoveSpeedMultiplier = 0.5,
		Damage = 6,
		Color = Color3.fromRGB(140, 210, 255),
		Projectile = { Speed = 71.5, Radius = 0.45, Range = 38, Pierce = false },
		-- Base values are step 1; Combo.Steps override them per shot.
		Cooldown = 0.2,
		Combo = {
			Window = 0.8,
			Steps = {
				{ Cooldown = 0.2 },
				{ Cooldown = 0.2 },
				{ Cooldown = 1 }, -- the third shot ends the combo
			},
		},
	},

	ForkedLightning = {
		DisplayName = "Forked Lightning",
		Description = "After a 0.75s cast, hurl a heavy bolt. The first enemy hit takes 18 and it forks into three bolts behind them (6 each). Striking one of your rods detonates it: enemies within 6.75 studs take 10 and are stunned for 2s.",
		IconText = "▶",
		Targeting = T.DirectionalProjectile,
		Cooldown = 7,
		CastTime = 0.75,
		CastMoveSpeedMultiplier = 0.3,
		Telegraph = true,
		Damage = 18,
		Color = Color3.fromRGB(170, 160, 255),
		Projectile = { Speed = 90, Radius = 0.7, Range = 30, Pierce = false },
		Fork = { Count = 3, Spread = 56, Range = 9, Damage = 6, Speed = 80, Radius = 0.5 },
		DetonatesRods = { Radius = 6.75, Damage = 10, Statuses = { { Status = CombatTypes.Status.Stunned, Duration = 2 } } },
	},

	StormWall = {
		DisplayName = "Storm Wall",
		Description = "After a 0.05s cast (standing still), raise a wall of lightning 9 studs wide in front of you for 2s. It stops enemy projectiles.",
		IconText = "▣",
		Targeting = T.Barrier,
		Cooldown = 12,
		CastTime = 0.05,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Color = Color3.fromRGB(150, 215, 255),
		Barrier = { Distance = 3.5, Length = 9, Duration = 2 },
	},

	PylonToss = {
		DisplayName = "Pylon Toss",
		Description = "After a 0.2s cast (standing still), throw a lightning rod up to 20 studs; you see where it will land. It stands for 7s.",
		IconText = "◆",
		Targeting = T.GroundArea,
		Cooldown = 6,
		CastTime = 0.2,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Range = 20,
		Color = Color3.fromRGB(150, 215, 255),
		Area = { Radius = 1.5 }, -- the landing spot shown while casting
		Rod = { FlightTime = 0.4 },
	},

	Thunderhead = {
		DisplayName = "Thunderhead",
		Description = "After a 0.5s cast (standing still), call the storm: lightning strikes every one of your rods, which explode for 20 damage to enemies within 9.4 studs. Needs at least one rod.",
		IconText = "◉",
		Targeting = T.SelfBuff,
		Cooldown = 20,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Color = Color3.fromRGB(190, 225, 255),
		Storm = { Radius = 9.375, Damage = 20 },
	},

	StaticStep = {
		DisplayName = "Static Step",
		Description = "Blink 12 studs in the direction you are moving (or toward the cursor when standing still), leaving a lightning rod where you stood. Use it again within 3s to swap places with that rod.",
		IconText = "◇",
		Targeting = T.TargetedDash,
		Cooldown = 8,
		Interruptible = false,
		Color = Color3.fromRGB(150, 215, 255),
		Dash = { Distance = 12, Startup = 0.05, Duration = 0, Recovery = 0.1, Invulnerable = false, Teleport = true },
		PlantRod = true,
		Recast = { Window = 3 },
		AimWithMovement = true,
	},

	----------------------------------------------------------------------------------------------
	-- Maren: water healer. Every shot of Tide Orb either heals the first ally or hurts the first
	-- enemy, so she trades damage for sustain shot by shot; Undertow peels divers off allies while
	-- healing them, Whirlpool sets up her team, and High Tide answers crowd control with a cleanse.
	----------------------------------------------------------------------------------------------
	TideOrb = {
		DisplayName = "Tide Orb",
		Description = "Fire a bubble of water, one every 0.5s. It heals the first ally it reaches for 10, or deals 6 damage to the first enemy. Either way, you heal 2. Hold to keep firing. You move 20% slower while firing, and for a moment after each shot.",
		IconText = "●",
		Targeting = T.DirectionalProjectile,
		Cooldown = 0.5, -- from the start of one shot's 0.2s cast to the next
		CastTime = 0.2,
		CastMoveSpeedMultiplier = 0.8,
		Encumber = { Multiplier = 0.8, Duration = 0.5 },
		Damage = 6,
		Affects = "All",
		AllyHeal = 10,
		SelfHeal = 2,
		Color = Color3.fromRGB(120, 210, 255),
		Projectile = { Speed = 62, Radius = 0.6, Range = 34, Pierce = false },
	},

	Undertow = {
		DisplayName = "Undertow",
		Description = "After a 0.5s cast, send a wave 15 studs across a cone in front of you. Enemies take 8, are pushed back 4 studs and slowed for 2s; allies it washes over are healed for 14.",
		IconText = "◗",
		Targeting = T.Cone,
		Cooldown = 8,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0.3,
		Damage = 8,
		Affects = "All",
		AllyHeal = 14,
		Color = Color3.fromRGB(90, 190, 255),
		Cone = { Range = 15, Angle = 70 },
		OnHit = {
			Knockback = { Distance = 4, Duration = 0.25 },
			Statuses = { { Status = CombatTypes.Status.Slowed, Duration = 2 } },
		},
	},

	RiptideBubble = {
		DisplayName = "Riptide Bubble",
		Description = "After a 0.1s cast (standing still), set down a bubble of water 10.4 studs across at the cursor, up to 20 studs away, for 5s. Enemy projectiles cannot pass into or out of it.",
		IconText = "◯",
		Targeting = T.Barrier,
		Cooldown = 14,
		CastTime = 0.1,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Color = Color3.fromRGB(150, 225, 255),
		Range = 20,
		Barrier = { Radius = 5.2, Duration = 5 },
	},

	Whirlpool = {
		DisplayName = "Whirlpool",
		Description = "After a 0.2s cast (standing still), open a whirlpool up to 22 studs away. It gathers for 0.75s, then drags every enemy within 5 studs to its centre and erupts: 10 damage and a 1.2s stun.",
		IconText = "◉",
		Targeting = T.GroundArea,
		Cooldown = 12,
		CastTime = 0.2,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Range = 22,
		Damage = 10,
		Color = Color3.fromRGB(70, 160, 240),
		Area = { Radius = 5 },
		Whirlpool = { Gather = 0.75, PullDuration = 0.2 },
		OnHit = { Statuses = { { Status = CombatTypes.Status.Stunned, Duration = 1.2 } } },
	},

	HighTide = {
		DisplayName = "High Tide",
		Description = "After a 0.5s cast (standing still), bring the tide down around you: enemies within 9 studs take 12 and are knocked back 4 studs, and every ally inside, you included, is cleansed of all debuffs.",
		IconText = "◈",
		Targeting = T.SelfArea,
		Cooldown = 30,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0,
		Interruptible = false,
		Damage = 12,
		Color = Color3.fromRGB(110, 210, 255),
		Area = { Radius = 9 },
		CleanseAllies = true,
		OnHit = { Knockback = { Distance = 4, Duration = 0.25 } },
	},

	Surf = {
		DisplayName = "Surf",
		Description = "Ride a wave 12 studs toward the cursor, then move 50% faster for 2.5s.",
		IconText = "◑",
		Targeting = T.DirectionalDash,
		Cooldown = 10,
		Interruptible = false,
		Color = Color3.fromRGB(120, 215, 255),
		Dash = {
			Distance = 12,
			Startup = 0.05,
			Duration = 0.3,
			Recovery = 0.05,
			Invulnerable = false,
			Haste = { Duration = 2.5, Multiplier = 1.5 },
		},
	},

	----------------------------------------------------------------------------------------------
	-- Training: used by Studio-only debug tooling.
	----------------------------------------------------------------------------------------------
	----------------------------------------------------------------------------------------------
	-- Mammon: the demon of greed, an alchemist brawler. A quick cleave up close, a gamble of a potion
	-- from range, and oil that his fire sets alight. (Design and timings: ArenaVFX/MammonToon/README.md.)
	----------------------------------------------------------------------------------------------
	GildedRend = {
		DisplayName = "Gilded Rend",
		Description = "Cleave everything in front of you for 9 damage. One swing every 0.5s.",
		IconText = "▲",
		Targeting = T.Cone,
		Cooldown = 0.5,
		Damage = 9,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(255, 218, 98),
		Cone = { Range = 6.62, Angle = 144 },
	},

	AlchemistsGamble = {
		DisplayName = "Alchemist's Gamble",
		Description = "Press to start shuffling potions over your head (a new one every 0.5s; you move 20% slower), press again to lob the lit one at the target point. Red explodes for 16 damage and sets oil alight. Green bursts into poison gas: 4 damage, then Toxin for 3 a second over 4s. Blue splashes frost: 6 damage and slowed 20% for 3s.",
		IconText = "◈",
		Targeting = T.GroundArea,
		Range = 26,
		Cooldown = 6,
		Color = Color3.fromRGB(255, 145, 100),
		Area = { Radius = 3.64 },
		Toggle = { Interval = 0.5, Duration = 6, MoveSpeedMultiplier = 0.8, Options = 3 },
		Gamble = {
			FlightTime = 0.37,
			Explosion = { Damage = 16, Ignite = { Damage = 2, Ticks = 5 } },
			Poison = { Damage = 4, Poison = { Damage = 3, Ticks = 4 } },
			Slow = { Damage = 6, Slowed = 3 },
		},
	},

	CoinRush = {
		DisplayName = "Coin Rush",
		Description = "Dash along your movement keys (or toward the cursor if you aren't moving), shaking coins loose.",
		IconText = "►",
		Targeting = T.DirectionalDash,
		AimWithMovement = true,
		Cooldown = 5,
		Color = Color3.fromRGB(255, 218, 98),
		Dash = { Distance = 8.75, Startup = 0, Duration = 0.15, Recovery = 0.05 },
	},

	MidasHoard = {
		DisplayName = "Midas Hoard",
		Description = "Turn to solid gold for 2s: you take no damage but can't move or act, and heal 10. Then the gold bursts, dealing 18 damage to enemies within 4 studs and knocking them back.",
		IconText = "◘",
		Targeting = T.SelfBuff,
		Cooldown = 15,
		Color = Color3.fromRGB(255, 218, 98),
		Statue = { Duration = 2, Heal = 10, HealTicks = 4, Radius = 4, Damage = 18, Knockback = { Distance = 3, Duration = 0.25 } },
	},

	BlackTithe = {
		DisplayName = "Black Tithe",
		Description = "Hold to aim, release to lob a glob of oil that splashes into a puddle for 5s. Enemies who touch it are Oiled for 3s and slowed 20%. Fire sets oil alight.",
		IconText = "◒",
		Targeting = T.GroundArea,
		Range = 24,
		Cooldown = 10,
		CastTime = 0.2,
		CastMoveSpeedMultiplier = 0.6,
		Color = Color3.fromRGB(150, 80, 196),
		Area = { Radius = 4.4 },
		AimOnHold = true,
		OilPool = { FlightTime = 0.52, Duration = 5, OilDuration = 3, TickInterval = 0.2 },
	},

	GildedPyre = {
		DisplayName = "Gilded Pyre",
		Description = "After a 0.4s wind-up, slam a ring of fire out around you, dealing 20 damage within 7.5 studs. Oiled enemies ignite, burning for 2 damage a second over 5s, and oil puddles it reaches go up in flames.",
		IconText = "◉",
		Targeting = T.SelfArea,
		Cooldown = 16,
		CastTime = 0.4,
		CastMoveSpeedMultiplier = 0.3,
		Damage = 20,
		Color = Color3.fromRGB(255, 190, 70),
		Area = { Radius = 7.5 },
		OnHit = { Ignite = { Damage = 2, Ticks = 5 } },
	},

	ArcaneBolt = {
		DisplayName = "Arcane Bolt",
		Description = "Fire a quick bolt of arcane energy.",
		Targeting = T.DirectionalProjectile,
		Cooldown = 0.5,
		CastTime = 0.08,
		CastMoveSpeedMultiplier = 0.6,
		Damage = 8,
		Color = Color3.fromRGB(175, 125, 255),
		Projectile = { Speed = 85, Radius = 0.6, Range = 50, Pierce = false },
	},
	----------------------------------------------------------------------------------------------
	-- Plutus: the frail old demon of greed, a melee controller with a crystal-crowned staff. Cleaves and
	-- a lunge up close, a crystal barrage that bursts on the third hit, a burrow, a crystal fortress, a
	-- slowing aura and a cone that turns enemies to crystal. (Design: ArenaVFX/PlutusToon/README.md.)
	----------------------------------------------------------------------------------------------
	CovetousStaff = {
		DisplayName = "Covetous Staff",
		Description = "Melee combo: cleave, cleave, then a lunge that pierces the first enemy in its way for 14 damage and stops there. You move 20% slower while attacking. Resets if you pause.",
		IconText = "▼",
		Targeting = T.Cone,
		DamageType = CombatTypes.DamageType.Physical,
		Color = Color3.fromRGB(108, 196, 249),
		-- Base values are step 1; Combo.Steps override them per swing (the pierce turns it into a dash).
		Cooldown = 0.5,
		Damage = 8,
		Cone = { Range = 6, Angle = 120 },
		Encumber = { Multiplier = 0.8, Duration = 0.5 }, -- slowed 20% while swinging (every step)
		Combo = {
			Window = 1,
			Steps = {
				{ Cone = { Range = 6, Angle = 120 }, Damage = 8, Cooldown = 0.5 }, -- cleave
				{ Cone = { Range = 6, Angle = 120 }, Damage = 8, Cooldown = 0.5 }, -- cleave (mirrored)
				{ -- pierce: lunge along the aim, stopping at the first enemy reached
					Targeting = T.DirectionalDash,
					Damage = 0,
					Cooldown = 0.7,
					Dash = {
						Distance = 7,
						Startup = 0,
						Duration = 0.13,
						Recovery = 0.12,
						Collide = { Damage = 14, KnockbackDistance = 0.9, KnockbackDuration = 0.12 },
					},
				},
			},
		},
	},

	CrystalBarrage = {
		DisplayName = "Crystal Barrage",
		Description = "Gather crystal for 0.5s, then channel 5 crystal shots along your aim, one every 0.25s, for 5 damage each; you move 50% slower throughout. The third crystal stuck in the same enemy bursts for 30 more.",
		IconText = "◆",
		Targeting = T.DirectionalProjectile,
		CastTime = 0.5,
		CastMoveSpeedMultiplier = 0.5,
		Telegraph = true, -- the lane shows (turning with the aim) through the wind-up
		Cooldown = 7,
		Damage = 5,
		Color = Color3.fromRGB(89, 200, 255),
		Projectile = { Speed = 39, Radius = 0.45, Range = 24, Pierce = false },
		Channel = { Count = 5, Interval = 0.25, MoveSpeedMultiplier = 0.5 },
		Mark = { Stacks = 3, Window = 2.8, Damage = 30 },
	},

	Burrow = {
		DisplayName = "Burrow",
		Description = "Dive underground for up to 2.5s: untouchable, 30% faster, and you can move (even under walls). Press again to burst out early. You stop for 0.35s as you break the surface, then burst out, stunning enemies around you for 0.25s and shielding you for 10 per enemy hit, for 3s.",
		IconText = "▽",
		Targeting = T.SelfBuff,
		Cooldown = 9,
		Color = Color3.fromRGB(149, 144, 142),
		EndOnRecast = true,
		Burrow = { Duration = 2.5, MoveSpeedMultiplier = 1.3, Radius = 4.5, SurfaceTime = 0.35, ShieldPerHit = 10, ShieldDuration = 3 },
		OnHit = { Statuses = { { Status = CombatTypes.Status.Stunned, Duration = 0.25 } } },
	},

	CrystalBulwark = {
		DisplayName = "Crystal Bulwark",
		Description = "After 0.25s, raise a wide ring of crystal round yourself for 5s that nothing can walk, dash or shoot through (Burrow passes under it). Press again to drop it early.",
		IconText = "◎",
		Targeting = T.Barrier,
		CastTime = 0.25,
		Cooldown = 14,
		Color = Color3.fromRGB(173, 124, 249),
		EndOnRecast = true,
		Barrier = { Ring = { Radius = 7.2, Segments = 44, Height = 6, Thickness = 0.8 }, Duration = 5 },
	},

	AvariceAura = {
		DisplayName = "Avarice Aura",
		Description = "Surround yourself with an aura for 5s that slows enemies inside it by 20%.",
		IconText = "◉",
		Targeting = T.SelfArea,
		Cooldown = 12,
		Color = Color3.fromRGB(196, 97, 231),
		Zone = { Radius = 5.4, Duration = 5, TickInterval = 0.25, Follow = true },
		OnHit = { Statuses = { { Status = CombatTypes.Status.Slowed, Duration = 0.4 } } },
	},

	Shatterquake = {
		DisplayName = "Shatterquake",
		Description = "Raise the staff for 1s, rooted in place, then slam it and shatter the ground into crystal spikes in a cone in front of you: 10 damage, and crystal climbs everyone hit. After 2s they are petrified for 1.5s, unless cleansed first.",
		IconText = "◢",
		Targeting = T.Cone,
		CastTime = 1,
		CastMoveSpeedMultiplier = 0,
		Cooldown = 16,
		Damage = 10,
		Telegraph = true,
		Color = Color3.fromRGB(89, 200, 255),
		Cone = { Range = 14.25, Angle = 64 },
		OnHit = { Crystallize = { Delay = 2, Duration = 1.5, Shell = 20 } },
	},
}

local function deepFreeze(value)
	if type(value) == "table" and not table.isfrozen(value) then
		for _, child in value do
			deepFreeze(child)
		end
		table.freeze(value)
	end
end

for id, definition in definitions do
	definition.Id = id
	for key, value in DEFAULTS do
		if definition[key] == nil then
			definition[key] = value
		end
	end
	assert(T[definition.Targeting], `Ability {id} has unknown targeting {definition.Targeting}`)
	deepFreeze(definition)
end

return table.freeze(definitions)
