class_name CombatTypes
## Shared enumerations for the combat framework (port of Shared/CombatTypes).

# Primary = left mouse, Secondary = right mouse.
const SLOTS := ["Primary", "Secondary", "Q", "E", "R", "Space"]

const TARGETING := [
	"DirectionalProjectile", "CursorProjectile", "GroundArea", "DirectionalLine", "Cone", "SelfArea",
	"TargetedDash", "DirectionalDash", "SelfBuff", "TargetedUnit", "Counter", "Barrier", "Beam",
]

# How a hit was delivered. Counters react to Melee and Projectile hits; area strikes and zones ignore them.
const MELEE := "Melee"
const PROJECTILE := "Projectile"

# Targeting types that move the caster; blocked while Rooted or Planted.
const MOVEMENT_TARGETING := {"TargetedDash": true, "DirectionalDash": true}

# Every status (see the Roblox CombatTypes for what each one means).
const STATUSES := [
	"Casting", "Dashing", "Stunned", "Silenced", "Rooted", "Invulnerable", "Shrouded", "Preparing",
	"Countering", "Invisible", "Phased", "Slowed", "Snared", "Poisoned", "Petrified", "Hasted", "Planted",
	"Scorched", "Encumbered", "Oiled", "Burning", "Gilded", "Burrowed", "Crystallizing", "Rolling", "Unstoppable", "Frozen",
	"RootImmune", "Empowered", "Charmed", "Berserk",
]

# Statuses that cancel an in-progress cast when applied.
const INTERRUPTING := {"Stunned": true, "Silenced": true, "Petrified": true, "Charmed": true}

# Hostile statuses (debuffs): Invulnerable blocks them and a cleanse removes them.
const CROWD_CONTROL := {
	"Stunned": true, "Silenced": true, "Rooted": true, "Slowed": true, "Snared": true, "Poisoned": true,
	"Petrified": true, "Scorched": true, "Oiled": true, "Burning": true, "Crystallizing": true, "Frozen": true,
	"Charmed": true,
}
