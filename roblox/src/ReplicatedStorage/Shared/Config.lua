--!strict
-- Central tuning values shared by client and server.
-- The server treats these as authoritative; clients only read them for prediction and presentation.

local Config = {}

Config.Movement = table.freeze({
	WalkSpeed = 18, -- studs/s, base planar move speed (per-character override: character attribute "MoveSpeed")
	SpeedScale = 0.63, -- every champion's base MoveSpeed is scaled by this (dashes are not)
	-- Melee basic attacks (a Cone in the Primary slot) step the hero forward as the swing winds up, stopping short of
	-- the nearest enemy in front. Pantheon Online only (InWorld / InOnlineRun); arena modes keep planted swings.
	MeleeLunge = table.freeze({ Distance = 2.6, Duration = 0.12, StopShort = 3.2 }),
	WorldSpeedMult = 1.25, -- player heroes in Pantheon Online (InWorld / InOnlineRun) move this much faster; arena modes don't
	-- Movement has no acceleration: starts, stops and turns are instant (MovementController).
})

Config.Camera = table.freeze({
	Height = 62, -- studs above the focus point
	BackOffset = 34, -- studs toward +Z (screen-down) from the focus point
	FieldOfView = 40,
	-- The in-game view: Height/BackOffset scaled by Zoom (0.9 = 10% closer). Zoom is also the furthest out
	-- any view may go (spectating's wheel zoom included); closer is allowed.
	Zoom = 0.9,
	FollowStiffness = 16, -- exponential follow rate; higher = tighter
	-- Unlocked camera: the focus pans toward the cursor by its offset from the screen centre
	-- (screen-space, so the pan cannot feed back into itself). ToggleKey switches to a locked,
	-- character-centred camera and back.
	UnlockedByDefault = false, -- the player setting "Free Look Camera" (FreeLookCamera attribute) overrides it
	ToggleKey = Enum.KeyCode.Y,
	LookAheadX = 20, -- studs of pan with the cursor at the left/right screen edge
	LookAheadZ = 14, -- studs of pan with the cursor at the top/bottom screen edge
	LookAheadDeadzone = 0.08, -- fraction of the half-screen around the centre that does not pan
	ReferenceAspect = 16 / 9, -- narrower screens pull the camera back to keep horizontal coverage
	-- Pantheon Online (ONLINE.md "Camera and controls"): while the local player's InWorld attribute is true the
	-- camera turns WorldYaw degrees about the focus (45 = isometric) and narrows to WorldFieldOfView, pulled back by
	-- tan(FieldOfView/2) / tan(WorldFieldOfView/2) so the framing at the focus stays what it is in the arena. Pitch
	-- (Height/BackOffset) is unchanged. Elsewhere (arena, lobby, Trials) it is yaw 0 and FieldOfView, exactly as
	-- before. Switching eases over ContextEaseTime seconds.
	WorldYaw = 45,
	WorldFieldOfView = 28,
	-- Online only: the in-world view pulled back further than the arena's (user 2026-12-16: "zoom out a bit more").
	WorldZoom = 1.464, -- 1.22 x 1.2: the world view 20% further out
	-- Roblox's orthographic projection (Camera.ProjectionType / OrthographicSize) is a Studio beta that published
	-- games can't use yet (2026-12-15); true only for Studio tests. Falls back to perspective if the API is missing.
	WorldOrthographic = false,
	ContextEaseTime = 0.4,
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
	-- Wounds: health lost beyond this far below MaxHealth lowers MaxHealth 1:1 (200 max, 55 lost -> 195).
	-- Only for combatants registered with wounds (CombatService.Register).
	WoundGrace = 50,
	HitboxRadius = 1.68, -- planar radius of every combatant for projectile/area hit tests (1.4 + 20%)
	-- A healing projectile (AllyHeal) reaches allies within this times its usual contact distance
	-- (enemies unchanged).
	AllyHitScale = 1.6,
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

-- Match flow. Mode is the default queue (the lobby's READY button and Coliseum heroes who don't pick one); every
-- mode in QueueModes has its own queue and its own rating (RatingService). Adding a mode needs no code changes.
-- Arena seasons follow Shared/Online/Seasons: at a season's start each rating is pulled SeasonSoftReset of the way back
-- to Config.Ranked.StartingRating, and the last season's best rank tier (a mode counts after SeasonMinGames games)
-- earns Seasons.ArenaRewards (granted server-side, once per season, RatingService).
Config.Match = table.freeze({
	Mode = "2v2",
	Modes = table.freeze({
		["1v1"] = table.freeze({ TeamSize = 1 }),
		["2v2"] = table.freeze({ TeamSize = 2, Name = "Duo Arena" }),
		["3v3"] = table.freeze({ TeamSize = 3, Name = "Trio Arena" }),
	}),
	QueueModes = table.freeze({ "2v2", "3v3" }), -- selectable queues (lobby SetQueueMode, ColiseumJoin(mode))
	SeasonSoftReset = 0.5, -- fraction of the distance to StartingRating a rating moves at a season's start
	SeasonMinGames = 5, -- ranked games in a mode during a season before its tier earns season rewards
	RoundsToWin = 3,
	StartCountdown = 5, -- seconds after enough players are ready
	PreRoundDuration = 3, -- frozen and invulnerable at spawn
	SpawnProtection = 1, -- extra invulnerability after release
	RoundTimeLimit = 150, -- on timeout the team with more remaining health (fraction) wins
	RoundEndDuration = 4,
	ResultsDuration = 15, -- rematch vote window
})

-- Round events in the arena (ArenaEventService). Times are seconds after FIGHT.
--   The orb: a neutral OrbHealth target over the arena centre from OrbSpawnTime. The team that destroys it
--   gets OrbMaxHealth back (MaxHealth lost to wounds, never above BaseMaxHealth) and then OrbHeal health,
--   each living member. A destroyed orb comes back OrbRespawnTime later, for as long as the round runs.
--   The storm (Shared.Storm): from StormStartTime the safe circle round the centre shrinks from
--   StormStartRadius to StormEndRadius over StormCloseTime, then stays. A match fighter continuously outside
--   it for StormDelay takes a tick, then one every StormTickInterval while it stays out (leaving resets the
--   timer). A tick deals StormDamage and permanently (for the round) lowers MaxHealth by StormMaxHealthLoss,
--   on top of wounds; Health is clamped to the new MaxHealth, and MaxHealth reaching 0 kills (credited to
--   the storm).
Config.ArenaEvents = table.freeze({
	OrbSpawnTime = 30,
	OrbRespawnTime = 30,
	OrbHealth = 100,
	OrbHeal = 10,
	OrbMaxHealth = 10,
	OrbHeight = 3.4, -- centre of the orb above the floor (projectiles fly at 3)
	OrbSize = 3.4,
	StormStartTime = 120,
	StormCloseTime = 60,
	StormStartRadius = 82, -- covers the whole arena
	StormEndRadius = 12,
	StormDelay = 1, -- seconds continuously outside before the first tick
	StormTickInterval = 1,
	StormDamage = 10, -- per tick
	StormMaxHealthLoss = 10, -- per tick, permanent for the round
})

-- AI bots (BotService). VS AI is an unranked 3v3: the player and two bots against three bots, each team
-- one Melee, one Ranged and one Healer (ChampionDefinitions Lane). Rounds have no time limit (the last team
-- standing wins; the closing storm forces the end). RoundSafetyLimit is only a backstop for a round that
-- somehow still stalls long after the storm has closed: more remaining health fraction wins.
-- Difficulty sets how a bot plays:
--   Reaction   seconds late it sees the world (it reads positions from that long ago)
--   AimError   degrees of aim wobble (standard deviation)
--   Lead       how much of a moving target's motion it leads its shots by (0..1)
--   Dodge      chance it steps out of a projectile or warned area it notices
--   Think      seconds between decisions
--   Skill      chance it uses an ability when the moment is right (otherwise it waits)
--   Juke       how much it strafes while fighting (0..1)
--   Discipline how firmly it keeps to its team (Cohesion leashes; 0..1)
--   Rogue      chance, every Cohesion.RogueCheck seconds, that a melee or ranged bot goes rogue (a dive or
--              a flank for RogueDuration seconds, then it regroups; at most once per RogueCooldown)
--   Beat       chance Lyra times a cast onto her Tempo beat (it holds the press up to one beat for it)
--   Fooled     chance a bot is fooled by a given enemy Mirror Fox (Tamamo's decoy): rolled once per bot and
--              clone; fooled, it sees the clone as a ranged enemy it may target and shoot; otherwise it
--              ignores it
--   LaneDodge  chance it sidesteps out of a line it is standing in
Config.Bots = table.freeze({
	VsAITeamSize = 3,
	DefaultDifficulty = "Normal",
	DifficultyOrder = table.freeze({ "Easy", "Normal", "Hard" }),
	Difficulties = table.freeze({
		Easy = table.freeze({ Reaction = 0.5, AimError = 9, Lead = 0.35, Dodge = 0.1, Think = 0.35, Skill = 0.5, Juke = 0.2, Discipline = 0.6, Rogue = 0.3, Beat = 0.3, Fooled = 0.8, LaneDodge = 0 }),
		Normal = table.freeze({ Reaction = 0.3, AimError = 4.5, Lead = 0.75, Dodge = 0.35, Think = 0.2, Skill = 0.8, Juke = 0.45, Discipline = 0.85, Rogue = 0.2, Beat = 0.55, Fooled = 0.45, LaneDodge = 0.25 }),
		Hard = table.freeze({ Reaction = 0.15, AimError = 1.8, Lead = 1, Dodge = 0.7, Think = 0.1, Skill = 1, Juke = 0.75, Discipline = 1, Rogue = 0.14, Beat = 0.8, Fooled = 0.12, LaneDodge = 0.75 }),
	}),
	-- Team cohesion (BotService). Each bot keeps within Leash[lane] studs of its anchor (melee and ranged:
	-- their healer, else the allies' centroid; the healer: the allies' centroid), pulled back harder the
	-- further past it they stray, up to HardLeash. A melee bot in contact with its target may fight out to
	-- HardLeash. A bot regroups (heads for its anchor) when more enemies than allies are within LocalRadius
	-- of it, or when it is below LowHealth with 2+ enemies near, unless already within RegroupDistance. With
	-- fewer fighters left than the enemy, leashes shrink by OutnumberedLeash.
	Cohesion = table.freeze({
		Leash = table.freeze({ Melee = 17, Ranged = 15, Healer = 12 }),
		HardLeash = 30,
		LocalRadius = 16,
		LowHealth = 0.4,
		RegroupDistance = 9,
		OutnumberedLeash = 0.7,
		HealerPeelRadius = 10, -- an enemy this near the healer is peeled off it
		RogueCheck = 5,
		RogueDuration = table.freeze({ 3, 5 }),
		RogueCooldown = 15,
		RogueMinHealth = 0.6, -- only goes rogue this healthy
		RogueAbortHealth = 0.4, -- and breaks it off below this
	}),
	Lanes = table.freeze({
		Melee = table.freeze({ "Bront", "Korrin", "Nyx", "Mammon", "Plutus", "Oren", "Khepri" }),
		Ranged = table.freeze({ "Vex", "Thessa", "Ariadne", "Skadi", "Tamamo" }),
		Healer = table.freeze({ "Liora", "Maren", "Ostra", "Lyra" }),
	}),
	RoundSafetyLimit = 420, -- the storm is fully closed at 180 s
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

-- Trials of the Pantheon (the co-op roguelite; roblox/TRIALS.md). TrialService runs parties and runs, RealmBuilder
-- builds the rooms (run k's rooms are centred at X = RunOriginX + RunSpacing * k, alternating between Z = 0 and
-- Z = RoomSpacingZ), BoonService applies boons, ProgressService keeps Ichor and the Altar.
Config.Trials = table.freeze({
	MaxPartySize = 4, -- players and ally bots together
	MaxAllyBots = 3,
	BotDifficulty = "Normal",
	RunOriginX = 2000,
	RunSpacing = 600,
	RoomSpacingZ = 400,
	FloorY = 0, -- the game is planar: every room's floor is at the arena's height
	-- Scaling: mob health and damage x(1 + PerRoom * roomIndex); health also x(1 + PerExtraPlayer * (players - 1)).
	-- (Balance pass 2026-11-25, roblox/notes/trials_balance.md: 0.12 / 0.12 made room 8 hit ~2x as hard as room 1.)
	HealthScalePerRoom = 0.10,
	DamageScalePerRoom = 0.09,
	HealthScalePerExtraPlayer = 0.6,
	-- "players" above (and the wave budget's extra players, the 2-elite rule) counts each AI ally as this much of a
	-- player: bots deal roughly half a player's damage and take no boons, so full weight made allies a handicap.
	BotScalingWeight = 0.5,
	FirstWaveDelay = 2, -- seconds after entering a fight room before its first wave
	WaveDelay = 1.2, -- seconds between "nearly cleared" and the next wave arriving
	WaveAdvanceFraction = 0.25, -- the next wave comes once at most this share of the current one is alive
	SpawnMinDistance = 24, -- mobs never appear closer than this to a party member
	EntryProtection = 2.5, -- seconds of invulnerability on entering a room
	-- Downed and revive
	ReviveRadius = 6,
	ReviveTime = 3,
	ReviveHealth = 0.4, -- fraction of max health a revived champion comes back with
	ReviveNeedsHold = false, -- true: only a player holding Revive (TrialAction) revives; bots always can
	ReviveLease = 0.6, -- seconds a Revive press counts for (the client repeats it while held)
	ClearReviveHealth = 0.3, -- downed champions get up with this when the room is cleared
	ClearHealFraction = 0.08, -- standing champions heal this fraction of max health when a fight room is cleared
	DeathDefianceDelay = 1.5,
	-- Doors
	DoorRadius = 5,
	DoorVoteTimeout = 12, -- seconds after the first vote before the leading door wins
	-- Rewards
	RewardPickupRadius = 6,
	HealReward = 0.3, -- Heal room reward: fraction of max health
	FountainHeal = 0.5,
	ChoiceUseRange = 21, -- studs: how near a choice-room prop a player must stand to use it (the card opens at 15)
	ObolsPerMob = table.freeze({ 1, 3 }),
	ObolsElite = 12,
	ObolsBoss = 40,
	ObolsReward = table.freeze({ 45, 65 }),
	-- Ichor (meta currency)
	IchorPerRoom = 4,
	IchorPerElite = 8,
	IchorBoss = 40,
	IchorVictory = 20,
	EndDelay = 20, -- seconds of the run-end screen before everyone still there is sent back to the lobby
	-- Boons
	RarityWeights = table.freeze({ Common = 70, Rare = 25, Epic = 5 }),
	EliteRarityWeights = table.freeze({ Common = 35, Rare = 45, Epic = 20 }),
	ChampionBoonChance = 0.45, -- chance an offer slot goes to one of the champion's own ability boons
	OfferSize = 3,
	BaseRerolls = 0,
	ProcCooldown = 0.2, -- seconds between chance procs of the same boon (beams and DoTs hit very often)
	-- Shop
	ShopPrices = table.freeze({ Common = 55, Rare = 90, Epic = 135, Heal = 35, MaxHealth = 70, Reroll = 40 }),
	ShopBoons = 2,
	ShopHealFraction = 0.35,
	ShopMaxHealth = 20,
	-- Remote rate limit (TrialAction), like MatchService's lobby actions
	ActionRate = 6,
	ActionBurst = 10,
	-- Persistence (ProgressService)
	StoreName = "Trials_v1",
	PersistInStudio = false,
})

-- Pantheon Online (the isometric MMO-ARPG; roblox/ONLINE.md). One table for every Online service: other Online
-- builders' keys go here too (ask for them in your report). The isometric camera's keys live in Config.Camera, not here.
-- Launch hardening (ONLINE.md "Launch readiness"): the global per-player budget across every client -> server remote
-- (Services/RemoteGuard.lua). Each remote keeps its own finer limit on top.
Config.Security = table.freeze({
	RemoteRate = 60, -- tokens per second, all remotes together
	RemoteBurst = 120,
	FloodKick = 600, -- dropped calls within FloodWindow seconds -> kicked (live servers; Studio warns)
	FloodWindow = 10,
})

Config.Online = table.freeze({
	-- Persistence (ProfileService, ONLINE.md "Launch readiness"): DataStore StoreName, key "u_<userId>". Studio always
	-- uses "<name>_Studio" stores (Services/DataStores.lua) and persists only when PersistInStudio is:
	--   false  memory-only (default; nothing is read or written),
	--   true   the real "_Studio" DataStores (Game Settings > Security > Enable Studio Access to API Services),
	--   "Mock" an in-memory store with the DataStore API (tests locks / saves without API access).
	-- Other stores follow the same rule for true (Exchange, guilds, rifts, war); "Mock" leaves them in memory.
	StoreName = "Online_v1",
	PersistInStudio = false :: boolean | string,
	LockStale = 1800, -- seconds: a lock older than this is stolen without asking (its server must be gone)
	LockSilent = 300, -- seconds: a lock not refreshed for this long is stolen once its holder ignored a release request
	LockAskGrace = 10, -- seconds the holder gets to answer a release request (MessagingService) before LockSilent applies
	LockWaitMax = 90, -- seconds: still locked after this -> the joining player is kicked with a friendly message
	AutosaveInterval = 90, -- seconds between autosaves (they also refresh the session lock)
	LoadAttempts = 6, -- tries (1, 2, 4, 8, 16 s apart) on DataStore errors before a profile goes session-only
	SizeWarn = 3000000, -- bytes (JSON) of a saved profile: warn
	SizeTrim = 3800000, -- bytes: trim discovery cells / the profession journal before writing (limit 4 MB)
	-- Places (wave 3): { [placeId] = "Hub" | "Zone:<id>" | "Instance" }; unknown places (Studio, today's place) run "All".
	PlaceRoles = table.freeze({}),
	WorldOrigin = Vector3.new(-6000, 0, 0), -- Workspace.World's zones are built around here (clear of the arena and Trials)
	-- Characters and storage
	MaxSlotsDefault = 4,
	MaxSlotsCap = 12, -- purchases never raise MaxSlots past this
	BagSize = 40,
	StashTabSize = 50,
	StashTabsDefault = 1,
	StashTabsCap = 10,
	MaxGold = 1e12,
	-- Progression (Shared/Online/Leveling holds the curve itself)
	MaxLevel = 80,
	MobPowerScale = 1.12, -- mobs of level L: health and damage x Leveling.Power(L) x this (white gear is ~+10% dmg / +30% ehp: notes/online_items.md)
	-- Stat sheet (GearStatService)
	ArmorK = 1, -- damage taken x 100 / (100 + Armor * ArmorK)
	CritBase = 0.05,
	CritDamageBase = 0.5,
	CooldownCap = 0.4,
	MoveSpeedCap = 0.3,
	-- Loot (LootService)
	LootExpire = 120, -- seconds ground loot stays
	PickupRange = 14, -- studs: Pickup is refused further away
	GoldAutoPickup = 20, -- studs: gold piles within this range fly to you on their own (a magnet; settings: Auto-loot Gold)
	-- Salvage (InventoryService): gold = SalvageGold[rarity] * (1 + SalvageLevelScale * (itemLevel - 1)), floored
	SalvageGold = table.freeze({ Common = 2, Magic = 5, Rare = 12, Legendary = 40, Set = 40, Mythic = 150 }),
	SalvageLevelScale = 0.15,
	-- Loot (LootService): per tagged player per mob kill
	-- World (WorldService)
	WorldRespawnDelay = 5,
	WaypointUnlockRadius = 16,
	WaypointCombatLock = 6, -- seconds after combat before a waypoint can be used
	RestDelay = 5, -- seconds without dealing or taking damage before out-of-combat regeneration starts (WorldService)
	RestRegen = 0.04, -- out-of-combat regeneration, fraction of max health a second (full in ~25 s)
	CampActivateRadius = 240,
	CampDespawnRadius = 320,
	CampIdleGrace = 15,
	MaxWorldMobs = 90,
	LeashExtra = 40,
	BossLeashExtra = 20,
	BossFirstSpawnDelay = 0,
	WorldEntryProtection = 2,
	MaxWorldLights = 48,
	BuildWorldAtStart = true, -- the title screen films the first zone (Controllers/Online/WorldBackdrop)
	LootDropChance = 0.16, -- chance of an item from a normal mob
	LootEliteDrops = 2, -- guaranteed item rolls from an elite
	LootBossDrops = 4, -- guaranteed item rolls from a boss
	LootGoldChance = 0.45,
	LootGoldBase = 3, -- gold pile = base x mob power, jittered
	LootMaxPerPlayer = 80, -- ground loot kept per player (oldest expire first)
	Caps = table.freeze({ CritChance = 0.75, Lifesteal = 0.25 }), -- stat-sheet caps on top of CooldownCap / MoveSpeedCap
	AuditLogSize = 500, -- InventoryService's in-memory item-move log (entries kept)
	AuditPrintInStudio = true,
	-- OnlineAction rate limit (OnlineNet): token bucket per player
	ActionRate = 20,
	ActionBurst = 40,
})

Config.Debug = table.freeze({
	FillMatchWithBots = true, -- Studio only: empty match slots are filled with target bots
	CommandHook = true, -- Studio only: ServerStorage.DebugCommand for test tooling
	VfxBench = false, -- Studio only: the F1-F4 effect test keys and their on-screen label
})

return table.freeze(Config)
