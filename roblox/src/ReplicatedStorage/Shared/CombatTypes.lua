--!strict
-- Shared enumerations for the combat framework.

local CombatTypes = {}

-- Primary = left mouse, Secondary = right mouse.
CombatTypes.Slots = table.freeze({ "Primary", "Secondary", "Q", "E", "R", "Space" })

CombatTypes.Targeting = table.freeze({
	DirectionalProjectile = "DirectionalProjectile",
	CursorProjectile = "CursorProjectile",
	GroundArea = "GroundArea",
	DirectionalLine = "DirectionalLine",
	Cone = "Cone",
	SelfArea = "SelfArea",
	TargetedDash = "TargetedDash",
	DirectionalDash = "DirectionalDash",
	SelfBuff = "SelfBuff",
	TargetedUnit = "TargetedUnit",
	-- Defensive stance; see AbilityDefinitions Counter and CounterService.
	Counter = "Counter",
	-- A wall raised in front of the caster that stops enemy projectiles; see AbilityDefinitions Barrier.
	Barrier = "Barrier",
	-- A held, aimed beam (Ostra's Lifeline): handled by the champion's service, not the generic handlers.
	Beam = "Beam",
})

-- How a hit was delivered. Counters react to Melee and Projectile hits; area strikes and zones
-- are telegraphed instead and ignore counters.
CombatTypes.Delivery = table.freeze({
	Melee = "Melee",
	Projectile = "Projectile",
})

-- Targeting types that move the caster; blocked while Rooted.
CombatTypes.MovementTargeting = table.freeze({
	TargetedDash = true,
	DirectionalDash = true,
})

CombatTypes.Status = table.freeze({
	Casting = "Casting",
	Dashing = "Dashing",
	Stunned = "Stunned",
	Silenced = "Silenced",
	Rooted = "Rooted",
	Invulnerable = "Invulnerable",
	-- Inside an allied Nightfall: enemies see a silhouette with no health bar. Not crowd control.
	Shrouded = "Shrouded",
	-- Pre-round freeze: no movement or abilities. Applied by the match flow, not by abilities.
	Preparing = "Preparing",
	-- Counter stance: melee and projectile hits are negated and trigger the counter's reaction.
	Countering = "Countering",
	-- Hidden from enemies (allies and self see a faint outline). Ends early when the combatant
	-- starts an ability.
	Invisible = "Invisible",
	-- Dissolved into smoke (Phase Shift): body hidden, projectiles pass through, no abilities.
	-- Applied together with Invulnerable.
	Phased = "Phased",
	-- Moving slower (CharacterStateService.SLOW_MULTIPLIER). Re-applying refreshes the duration.
	Slowed = "Slowed",
	-- Fading snare: speed drops to 0 and recovers evenly over the status's duration.
	Snared = "Snared",
	-- Damage over time (CombatService.Poison): takes damage every second while it lasts.
	Poisoned = "Poisoned",
	-- Turned to stone (CombatService.Petrify): cannot move, turn or act, and holds a stone shield;
	-- breaking that shield ends it early.
	Petrified = "Petrified",
	-- Moving faster (CharacterStateService.BeginHaste). Not crowd control.
	Hasted = "Hasted",
	-- Standing still after an ability with PlantedTime (no moving or dashing; other abilities are fine).
	-- Self-imposed, so not crowd control: cleanses and invulnerability do not affect it.
	Planted = "Planted",
	-- Marked by Korrin's fire: harmless on its own, but abilities with OnHit.ConsumeScorch use it up
	-- for a bonus (see AbilityDefinitions).
	Scorched = "Scorched",
	-- Still slowed for a moment after firing an ability with Encumber (CharacterStateService.BeginEncumber),
	-- so firing it again and again keeps the caster slow. Self-imposed, so not crowd control.
	Encumbered = "Encumbered",
	-- Coated in Mammon's oil (Black Tithe): harmless on its own (the puddle also slows), but fire with
	-- OnHit.Ignite sets it alight (see AbilityDefinitions).
	Oiled = "Oiled",
	-- Damage over time (CombatService.Burn): takes damage every second while it lasts.
	Burning = "Burning",
	-- Turned to gold (Midas Hoard): cannot move, turn or act. Self-imposed (applied with Invulnerable),
	-- so not crowd control.
	Gilded = "Gilded",
	-- Underground (Plutus' Burrow): body hidden, projectiles pass over, can still move and pass under ability
	-- walls, no abilities but the one that surfaces. Applied together with Invulnerable. Not crowd control.
	Burrowed = "Burrowed",
	-- Crystal climbing the body (Plutus' Shatterquake): turned to crystal (Petrified) when it runs out,
	-- unless it is cleansed first.
	Crystallizing = "Crystallizing",
	-- Rolling (Khepri's Rolling Sun): no other abilities while it lasts. Self-imposed, not crowd control.
	Rolling = "Rolling",
	-- Unstoppable (Khepri's Rolling Sun): crowd control and forced movement are refused.
	Unstoppable = "Unstoppable",
	-- Frozen solid (Skadi): cannot move, turn or act. Crowd control.
	Frozen = "Frozen",
	-- Briefly immune to mark roots after one (AbilityDefinitions OnHit RootImmunity, e.g. Vex's Starshard).
	RootImmune = "RootImmune",
	-- The next damaging hit on an enemy deals bonus damage, once (Nyx after her Fade counter). Not crowd control.
	Empowered = "Empowered",
	-- Charmed (Tamamo's Fox Mask Charm): walked toward the charmer, no abilities. Crowd control; interrupts casts.
	Charmed = "Charmed",
	-- Berserk (counter reaction): a fading speed burst and damage reduction (attribute BerserkReduction).
	Berserk = "Berserk",
})

-- Statuses that cancel an in-progress cast when applied.
CombatTypes.InterruptingStatus = table.freeze({
	Stunned = true,
	Silenced = true,
	Petrified = true,
	Charmed = true,
})

-- Hostile statuses (debuffs): Invulnerable blocks them and a cleanse removes them.
CombatTypes.CrowdControl = table.freeze({
	Stunned = true,
	Silenced = true,
	Rooted = true,
	Slowed = true,
	Snared = true,
	Poisoned = true,
	Petrified = true,
	Scorched = true,
	Oiled = true,
	Burning = true,
	Crystallizing = true,
	Frozen = true,
	Charmed = true,
})

CombatTypes.DamageType = table.freeze({
	Physical = "Physical",
	Magic = "Magic",
})

return table.freeze(CombatTypes)
