extends Node
## Central tuning values shared by client and server (port of Shared/Config).
## Units are Roblox studs (1 unit = 1 stud) so every number carries over unchanged.
## The server treats these as authoritative; clients only read them for prediction and presentation.

const MOVEMENT := {
	"WalkSpeed": 18.0, # studs/s, base planar move speed (per-combatant: attr "MoveSpeed")
}

const CAMERA := {
	"Height": 62.0, # studs above the focus point
	"BackOffset": 34.0, # studs toward +Z (screen-down) from the focus point
	"FieldOfView": 40.0,
	"FollowStiffness": 16.0, # exponential follow rate; higher = tighter
	# Unlocked camera: the focus pans toward the cursor by its offset from the screen centre.
	# ToggleKey switches to a locked, character-centred camera and back.
	"UnlockedByDefault": true,
	"ToggleKey": KEY_Y,
	"LookAheadX": 20.0, # studs of pan with the cursor at the left/right screen edge
	"LookAheadZ": 14.0, # studs of pan with the cursor at the top/bottom screen edge
	"LookAheadDeadzone": 0.08,
}

# A walled region: rectangle with chamfered corners. RootHeight is how high a combatant's root sits
# above the floor (its body is a capsule centred there).
const ARENA := {
	"Center": Vector3.ZERO, "FloorY": 0.0, "HalfSizeX": 70.0, "HalfSizeZ": 50.0, "CornerCut": 16.0,
	"WallHeight": 5.0, "MaxRootHeightAboveFloor": 8.0,
}
const LOBBY := {
	"Center": Vector3(0, 0, -175), "FloorY": 0.0, "HalfSizeX": 32.0, "HalfSizeZ": 20.0, "CornerCut": 8.0,
	"WallHeight": 4.0, "MaxRootHeightAboveFloor": 8.0,
}
const PRACTICE := {
	"Center": Vector3(0, 0, 175), "FloorY": 0.0, "HalfSizeX": 48.0, "HalfSizeZ": 32.0, "CornerCut": 10.0,
	"WallHeight": 4.0, "MaxRootHeightAboveFloor": 8.0,
	"RespawnDelay": 3.0, # seconds before a fallen player or dummy comes back
}

const ROOT_HEIGHT := 3.0 # a combatant's root (body centre) above the floor, as in Roblox

const MOVEMENT_VALIDATION := {
	"CheckInterval": 0.2, # seconds between server position checks
	"SpeedTolerance": 1.35, # multiplier on MoveSpeed to absorb network jitter
	"FlatLeeway": 3.0, # studs of free movement budget
	"MaxBudgetSeconds": 0.75, # how much unspent movement can be banked (absorbs lag bursts)
	"SpeedDropGrace": 0.4, # after a speed drop the previous speed still counts this long
}

const COMBAT := {
	"DefaultChampion": "Vex",
	"FriendlyFire": false,
	"HitboxRadius": 1.68, # planar radius of every combatant for projectile/area hit tests
	"CharacterRadius": 1.2, # planar radius used when resolving dash paths against walls
	"ProjectileHeight": 3.0, # projectiles fly at FloorY + this
	"CooldownTolerance": 0.12, # seconds of latency slack when the server checks cooldowns
	"RequestRate": 20.0, # ability requests per second refilled into a player's bucket
	"RequestBurst": 10.0,
	# Late aim: casts take their direction from the AbilityRelease the client sends when its cast
	# finishes; accepted up to ReleaseEarlyTolerance early, waited for up to ReleaseGrace late.
	"ReleaseEarlyTolerance": 0.08,
	"ReleaseGrace": 0.25,
	# Melee cones and colliding dashes start from where the caster's own client stands, if that is
	# within OriginSlack + speed * clamp(round trip, OriginLagMin, OriginLagMax), capped at OriginTolerance.
	"OriginSlack": 1.5,
	"OriginLagMin": 0.1,
	"OriginLagMax": 0.3,
	"OriginTolerance": 6.0,
	# Lag compensation: targets are tested where the attacker's client saw them, their round trip plus
	# InterpolationDelay ago (Net.INTERPOLATION_DELAY: how late clients draw others), at most MaxRewind.
	"InterpolationDelay": 0.1,
	"MaxRewind": 0.3,
}

const MATCH := {
	"Mode": "2v2",
	"Modes": {"1v1": {"TeamSize": 1}, "2v2": {"TeamSize": 2}, "3v3": {"TeamSize": 3}},
	"RoundsToWin": 3,
	"StartCountdown": 5.0,
	"PreRoundDuration": 3.0,
	"SpawnProtection": 1.0,
	"RoundTimeLimit": 150.0,
	"RoundEndDuration": 4.0,
	"ResultsDuration": 15.0,
}

const RANKED := {
	"StartingRating": 1000,
	"KFactor": 32,
	"LeaderboardSize": 25,
}

# Physics layers (bit values).
const LAYER_FLOOR := 1
const LAYER_WALL := 2 # arena geometry: blocks movement, dashes, projectiles and line of sight
const LAYER_ABILITY_WALL := 4 # walls raised by abilities (Crystal Bulwark); a Burrow passes under them
const LAYER_COMBATANT := 8
