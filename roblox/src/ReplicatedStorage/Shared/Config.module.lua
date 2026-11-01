--!strict
-- Central tuning values shared by client and server.
-- The server treats these as authoritative; clients only read them for prediction and presentation.

local Config = {}

Config.Movement = table.freeze({
	WalkSpeed = 18, -- studs/s, base planar move speed (per-character override: character attribute "MoveSpeed")
	-- Movement has no acceleration: starts, stops and turns are instant (MovementController).
})

Config.Camera = table.freeze({
	Height = 62, -- studs above the focus point
	BackOffset = 34, -- studs toward +Z (screen-down) from the focus point
	FieldOfView = 40,
	FollowStiffness = 16, -- exponential follow rate; higher = tighter
	-- Unlocked camera: the focus pans toward the cursor by its offset from the screen centre
	-- (screen-space, so the pan cannot feed back into itself). ToggleKey switches to a locked,
	-- character-centred camera and back.
	UnlockedByDefault = true,
	ToggleKey = Enum.KeyCode.Y,
	LookAheadX = 20, -- studs of pan with the cursor at the left/right screen edge
	LookAheadZ = 14, -- studs of pan with the cursor at the top/bottom screen edge
	LookAheadDeadzone = 0.08, -- fraction of the half-screen around the centre that does not pan
	ReferenceAspect = 16 / 9, -- narrower screens pull the camera back to keep horizontal coverage
})

Config.Aim = table.freeze({
	TurnResponsiveness = 80, -- AlignOrientation responsiveness used to face the cursor
	IndicatorLength = 4.5,
	IndicatorStartOffset = 2.2,
})

-- Arena is centred on Center. CornerCut is the length of each chamfered corner along an edge.
Config.Arena = table.freeze({
	Center = Vector3.zero,
	FloorY = 0,
	HalfSizeX = 70,
	HalfSizeZ = 50,
	CornerCut = 16,
	WallHeight = 5,
	BarrierHeight = 40,
	MaxRootHeightAboveFloor = 8,
})

-- Lobby: a separate walled platform where players pick champions and ready up between matches.
Config.Lobby = table.freeze({
	Center = Vector3.new(0, 0, -175),
	FloorY = 0,
	HalfSizeX = 32,
	HalfSizeZ = 20,
	CornerCut = 8,
	WallHeight = 4,
	BarrierHeight = 40,
	MaxRootHeightAboveFloor = 8,
})

-- Practice range: a walled platform where players try their champion against dummies (PracticeService,
-- TrainingService) outside matches.
Config.Practice = table.freeze({
	Center = Vector3.new(0, 0, 175),
	FloorY = 0,
	HalfSizeX = 48,
	HalfSizeZ = 32,
	CornerCut = 10,
	WallHeight = 4,
	BarrierHeight = 40,
	MaxRootHeightAboveFloor = 8,
	RespawnDelay = 3, -- seconds before a fallen player or dummy comes back
})

Config.MovementValidation = table.freeze({
	CheckInterval = 0.2, -- seconds between server position checks
	SpeedTolerance = 1.35, -- multiplier on MoveSpeed to absorb network jitter
	FlatLeeway = 3, -- studs of free movement budget
	MaxBudgetSeconds = 0.75, -- how much unspent movement can be banked (absorbs lag bursts)
	-- After MoveSpeed drops (a cast or crowd control starting), the previous speed is still allowed for
	-- this long: the client was moving at it until the change reached it, and the check interval may
	-- straddle the drop.
	SpeedDropGrace = 0.4,
})

Config.Combat = table.freeze({
	DefaultChampion = "Vex", -- used when a player has not picked a champion
	FriendlyFire = false,
	HitboxRadius = 1.68, -- planar radius of every combatant for projectile/area hit tests (1.4 + 20%)
	CharacterRadius = 1.2, -- planar radius used when resolving dash paths against walls
	ProjectileHeight = 3, -- projectiles fly at FloorY + this
	CooldownTolerance = 0.12, -- seconds of latency slack when the server checks cooldowns
	RequestRate = 20, -- ability requests per second refilled into a player's bucket
	RequestBurst = 10, -- bucket size
	-- Late aim: casts take their direction from the AbilityRelease the client sends when its cast
	-- finishes. The server accepts a release up to ReleaseEarlyTolerance before its own cast end
	-- (latency jitter) and waits up to ReleaseGrace after it before using the caster's facing.
	ReleaseEarlyTolerance = 0.08,
	ReleaseGrace = 0.25,
	-- Melee cones strike from where the caster's own client says it stands (the server's copy of a moving
	-- player trails it by their latency), if that is close enough to the server's copy: OriginSlack studs
	-- plus how far they could move in their round trip (clamped to OriginLagMin..OriginLagMax seconds) at
	-- the faster of their walk speed and their recent actual speed (dashes), never more than OriginTolerance.
	OriginSlack = 1.5,
	OriginLagMin = 0.1,
	OriginLagMax = 0.3,
	OriginTolerance = 6,
	-- Lag compensation (LagCompensation): melee cones test targets where the attacker's client saw them,
	-- their round trip plus InterpolationDelay ago, rewinding no more than MaxRewind seconds.
	-- InterpolationDelay: how late a client draws other combatants with no ping (measured in Studio, 0.18).
	InterpolationDelay = 0.17,
	MaxRewind = 0.3,
})

-- Match flow. Mode selects a TeamSize entry; adding a mode needs no code changes.
Config.Match = table.freeze({
	Mode = "2v2",
	Modes = table.freeze({
		["1v1"] = table.freeze({ TeamSize = 1 }),
		["2v2"] = table.freeze({ TeamSize = 2 }),
		["3v3"] = table.freeze({ TeamSize = 3 }),
	}),
	RoundsToWin = 3,
	StartCountdown = 5, -- seconds after enough players are ready
	PreRoundDuration = 3, -- frozen and invulnerable at spawn
	SpawnProtection = 1, -- extra invulnerability after release
	RoundTimeLimit = 150, -- on timeout the team with more remaining health (fraction) wins
	RoundEndDuration = 4,
	ResultsDuration = 15, -- rematch vote window
})

-- Ranked rating (Elo). Tiers live in Shared.Ranks.
Config.Ranked = table.freeze({
	StartingRating = 1000,
	KFactor = 32,
	LeaderboardSize = 25,
	LeaderboardRefresh = 60, -- seconds
	ProfileStore = "ArenaProfiles_v1",
	RatingStore = "ArenaRating_v1",
	PersistInStudio = false, -- Studio sessions never read or write real player data
})

-- Player settings (keybinds); see SettingsService and Shared.Keybinds.
Config.Settings = table.freeze({
	StoreName = "ArenaSettings_v1",
	PersistInStudio = false,
})

Config.Debug = table.freeze({
	FillMatchWithBots = true, -- Studio only: empty match slots are filled with target bots
	CommandHook = true, -- Studio only: ServerStorage.DebugCommand for test tooling
})

return table.freeze(Config)
