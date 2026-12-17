extends Node
## Central tuning values shared by client and server (port of Shared/Config).
## Units are Roblox studs (1 unit = 1 stud) so every number carries over unchanged.
## The server treats these as authoritative; clients only read them for prediction and presentation.

const MOVEMENT := {
	"WalkSpeed": 18.0, # studs/s, base planar move speed (per-combatant: attr "MoveSpeed")
	"SpeedScale": 0.63, # every champion's base MoveSpeed is scaled by this (dashes are not)
}

const CAMERA := {
	"Height": 62.0, # studs above the focus point
	"BackOffset": 34.0, # studs toward +Z (screen-down) from the focus point
	"FieldOfView": 40.0,
	# the in-game view: Height/BackOffset scaled by Zoom (0.9 = 10% closer). Zoom is also the furthest out
	# any view may go (spectating's wheel zoom included); closer is allowed.
	"Zoom": 0.9,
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
	# Wounds: health lost beyond this far below MaxHealth lowers MaxHealth 1:1 (200 max, 55 lost -> 195).
	"WoundGrace": 50.0,
	"HitboxRadius": 1.68, # planar radius of every combatant for projectile/area hit tests
	"AllyHitScale": 1.6, # a healing projectile (AllyHeal) reaches allies within this times its usual contact distance (enemies unchanged)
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

# Round events in the arena (ArenaEventService, port of Config.ArenaEvents). Times are seconds after FIGHT.
#   The orb: a neutral OrbHealth target over the arena centre from OrbSpawnTime. The team that destroys it
#   gets OrbMaxHealth back (MaxHealth lost to wounds, never above BaseMaxHealth) and then OrbHeal health,
#   each living member. A destroyed orb comes back OrbRespawnTime later, for as long as the round runs.
#   The storm: from StormStartTime the safe circle round the centre shrinks from StormStartRadius to
#   StormEndRadius over StormCloseTime, then stays. A match fighter continuously outside it for StormDelay
#   takes a tick, then one every StormTickInterval while it stays out (leaving resets the timer). A tick
#   deals StormDamage and permanently (for the round) lowers MaxHealth by StormMaxHealthLoss, on top of
#   wounds; Health is clamped to the new MaxHealth, and MaxHealth reaching 0 kills (credited to the storm).
const ARENA_EVENTS := {
	"OrbSpawnTime": 30.0,
	"OrbRespawnTime": 30.0,
	"OrbHealth": 100.0,
	"OrbHeal": 10.0,
	"OrbMaxHealth": 10.0,
	"OrbHeight": 3.4, # centre of the orb above the floor (projectiles fly at 3)
	"OrbSize": 3.4,
	"StormStartTime": 120.0,
	"StormCloseTime": 60.0,
	"StormStartRadius": 82.0, # covers the whole arena
	"StormEndRadius": 12.0,
	"StormDelay": 1.0, # seconds continuously outside before the first tick
	"StormTickInterval": 1.0,
	"StormDamage": 10.0, # per tick
	"StormMaxHealthLoss": 10.0, # per tick, permanent for the round
}

# AI bots (BotService). VS AI is an unranked 3v3: the player and two bots against three bots, each team
# one Melee, one Ranged and one Healer (champions.json Lane). Rounds have no time limit (the last team
# standing wins; the closing storm forces the end). RoundSafetyLimit is only a backstop for a round that
# somehow still stalls long after the storm has closed: more remaining health fraction wins.
# Difficulty sets how a bot plays:
#   Reaction   seconds late it sees the world (it reads positions from that long ago)
#   AimError   degrees of aim wobble (standard deviation)
#   Lead       how much of a moving target's motion it leads its shots by (0..1)
#   Dodge      chance it steps out of a projectile or warned area it notices
#   Think      seconds between decisions
#   Skill      chance it uses an ability when the moment is right (otherwise it waits)
#   Juke       how much it strafes while fighting (0..1)
#   Discipline how firmly it keeps to its team (Cohesion leashes; 0..1)
#   Rogue      chance, every Cohesion.RogueCheck seconds, that a melee or ranged bot goes rogue (a dive or
#              a flank for RogueDuration seconds, then it regroups; at most once per RogueCooldown)
#   Beat       chance Lyra times a cast onto her Tempo beat (it holds the press up to one beat for it)
#   Fooled     chance a bot is fooled by a given enemy Mirror Fox (Tamamo's decoy): rolled once per bot and clone;
#              fooled, it sees the clone as a ranged enemy it may target and shoot; otherwise it ignores it
const BOTS := {
	"VsAITeamSize": 3,
	"DefaultDifficulty": "Normal",
	"DifficultyOrder": ["Easy", "Normal", "Hard"],
	"Difficulties": {
		"Easy": {"Reaction": 0.5, "AimError": 9.0, "Lead": 0.35, "Dodge": 0.1, "Think": 0.35, "Skill": 0.5, "Juke": 0.2, "Discipline": 0.6, "Rogue": 0.3, "Beat": 0.3, "Fooled": 0.8, "LaneDodge": 0.0},
		"Normal": {"Reaction": 0.3, "AimError": 4.5, "Lead": 0.75, "Dodge": 0.35, "Think": 0.2, "Skill": 0.8, "Juke": 0.45, "Discipline": 0.85, "Rogue": 0.2, "Beat": 0.55, "Fooled": 0.45, "LaneDodge": 0.25},
		"Hard": {"Reaction": 0.15, "AimError": 1.8, "Lead": 1.0, "Dodge": 0.7, "Think": 0.1, "Skill": 1.0, "Juke": 0.75, "Discipline": 1.0, "Rogue": 0.14, "Beat": 0.8, "Fooled": 0.12, "LaneDodge": 0.75},
	},
	# Team cohesion (BotService._cohere). Each bot keeps within Leash[lane] studs of its anchor (melee and
	# ranged: their healer, else the allies' centroid; the healer: the allies' centroid), pulled back
	# harder the further past it they stray, up to HardLeash. A melee bot in contact with its target may
	# fight out to HardLeash. A bot regroups (heads for its anchor) when more enemies than allies are within
	# LocalRadius of it, or when it is below LowHealth with 2+ enemies near, unless already within
	# RegroupDistance. With fewer fighters left than the enemy, leashes shrink by OutnumberedLeash.
	"Cohesion": {
		"Leash": {"Melee": 17.0, "Ranged": 15.0, "Healer": 12.0},
		"HardLeash": 30.0,
		"LocalRadius": 16.0,
		"LowHealth": 0.4,
		"RegroupDistance": 9.0,
		"OutnumberedLeash": 0.7,
		"HealerPeelRadius": 10.0, # an enemy this near the healer is peeled off it
		"RogueCheck": 5.0,
		"RogueDuration": [3.0, 5.0],
		"RogueCooldown": 15.0,
		"RogueMinHealth": 0.6, # only goes rogue this healthy
		"RogueAbortHealth": 0.4, # and breaks it off below this
	},
	"Lanes": {
		"Melee": ["Bront", "Korrin", "Nyx", "Mammon", "Plutus", "Oren", "Khepri"],
		"Ranged": ["Vex", "Thessa", "Ariadne", "Skadi", "Tamamo"],
		"Healer": ["Liora", "Maren", "Ostra", "Lyra"],
	},
	"RoundSafetyLimit": 420.0, # the storm is fully closed at 180 s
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
