-- Trials mobs: spawns them and drives their AI, attacks, telegraphs, elite affixes and boss phases (server).
-- Port of the realm-1 parts of Myth `scripts/world/enemy.gd` (+ enemy_projectile.gd, elite_affixes.gd, the
-- boss_defs tier structure); definitions in Shared/Trials/Mobs.lua. TRIALS.md is the contract.
--
-- Bodies. A mob is an ordinary CombatService combatant (team "Mobs", tag "Combatant") with an invisible anchored
-- HumanoidRootPart sized to its hitbox (2*Radius x Height x 2*Radius) and a Humanoid, in Workspace.Trials.Mobs.
-- MobBody (client) draws it. The server moves the root by CFrame: no physics, so dozens of mobs cost little, and
-- they never body-block or shove players. Walls: every step is a sphere sweep against ArenaQuery's geometry
-- that slides along whatever it meets, and the room region (a Config.Arena-shaped table) clamps it.
-- Forced movement: ForcedMovementService drives an anchored root with nothing (its LinearVelocity needs
-- physics), so this service moves the root along any "KnockbackVelocity" the engine parents to it, wall-slid
-- the same way; every knockback, pull, carry and drag in the champion kits works on mobs.
-- Statuses: speed is the MoveSpeed attribute CharacterStateService keeps (slows, roots, haste), Stunned /
-- Petrified / Frozen / Gilded / Charmed stop it acting and cancel a wind-up (so crowd control interrupts
-- attacks), Silenced blocks its specials, Rooted blocks its charges, Invisible / Phased / Burrowed champions are
-- not seen. Counter stances work: melee and projectile hits go through CounterService.TryCounter.
--
-- AI. Each mob thinks on its own staggered clock (THINK seconds, jittered) and only moves / resolves timers
-- every frame. It targets the living non-mob combatant (players, bots, decoys) with the best score: distance,
-- less a bonus for the damage it took from them (threat, decaying) and for its current target (sticky).
-- Archetypes: Chase (walk up, swing), Pack (spread round the target instead of queueing), Kite (hold a range
-- band, back off, shoot), Charge (telegraph a line, ram down it), Bruiser (slow, slam when you are close).
-- Every mob keeps clear of the others in its run and steers round walls (BotService's avoid: probe sweeps).
-- Attacks are always telegraphed: a "Telegraph" TrialEvent (shape on the floor that fills until the hit) at
-- the start of the wind-up, locked in place and direction, and the hit resolves at the end against where
-- bodies are then (area test, a dash down the line, or a ProjectileService bolt down it). Knock a mob away mid
-- wind-up, or disable it, and the attack is cancelled ("Telegraph" with Cancel = true).
--
-- API (TrialService):
--   MobService.Start()                                  idempotent; also run by the first Spawn
--   MobService.Spawn(mobId, position, opts) -> Model    opts: { Region, Elite?, Scale?, HealthMult?, DamageMult?,
--                                                         Boss?, RunId? }. Region defaults to Config.Arena. An Elite
--                                                         (an affix name in Mobs.Affixes) also gets Mobs.Elite's x1.6
--                                                         size (when no Scale is passed) and x4 health / x1.25 damage
--                                                         on top of HealthMult / DamageMult.
--                                                         Pantheon Online (ONLINE.md; all optional, Trials pass none):
--                                                         Level (attribute MobLevel), World = true (attribute World; no
--                                                         run), Leash = { Center, Radius }: it only chases targets inside
--                                                         that circle and, pulled past it, drops its threat and walks home
--                                                         untouchable, healing to full; SafeZones = { {Center, Radius} }:
--                                                         it never walks into them nor targets anyone standing in them.
--                                                         March = true (WorldEventService raiders): with nobody to
--                                                         fight it heads straight for Home (MobService.SetHome moves it)
--                                                         instead of wandering, and never turns untouchable to go back.
--                                                         OnlineRun = true (attribute OnlineRun): a Pantheon Online
--                                                         dungeon run's mob (TrialService; LootService drops items for
--                                                         it); its summons inherit it.
--   MobService.Despawn(model)                           removes it now (no death, no Died)
--   MobService.SetHome(model, position, leashCenter?, leashRadius?)   a world mob's new Home (and leash), WorldEventService
--   MobService.DespawnRun(runId)                        every mob of the run, its hazards and audience
--   MobService.Alive(runId?) -> { Model }               the run's living mobs (every run's when nil)
--   MobService.Died                                     Signal (Shared/Util/Signal, like CombatService.Died):
--                                                         :Connect(fn(model, killer: Model?, mobId, runId?)). Fires
--                                                         once per mob death (summons included: they carry the
--                                                         attribute MobSummoned). The model's "Obols" attribute holds
--                                                         its rolled obol drop by then.
--   MobService.SetAudience(runId, players)              who gets this run's TrialEvents (nil: everyone)
--
-- Model attributes: IsMob, MobId, Elite, Boss, RunId, MobScale, MobLevel, World, MobState / MobStateAt / MobAttack (TRIALS.md: the
-- client plays clip `MobState` from GetServerTimeNow() - MobStateAt; for an attack MobStateAt = hit time - the
-- attack's Impact, so the clip's impact frame lands on the hit; it can be slightly in the future), BossPhase,
-- MobSummoned, Obols (on death), HitboxRadius (bodies wider than the default hitbox; ProjectileService reads it).
--
-- Wave 5 attack primitives (the Myth ARPG bosses, Shared/Trials/MobDefs/Bosses.lua; Shared/Trials/Mobs.lua documents the
-- older kinds). Kinds:
--   "Rain"   Count telegraphed circles (Radius) round the target (the first on it, the rest within Spread studs),
--            landing Interval seconds apart after the wind-up (meteors, crystal rain, lightning storms)
--   "Line"   a straight beam / fissure from the mob, Length x Width, hitting once at the end of the wind-up
--   "Leap"   a circle (Radius) telegraphed where the target stood; at the hit the mob lands there and strikes it
--            (kept inside its region, leash and out of safe zones; else it lands where it stands)
--   "Buff"   no telegraph: SelfHeal (fraction of its health, only used below 90% health) and / or
--            Haste = { Mult, Duration }
-- Fields for any kind: Projectile Count / Spread (a fan of Count bolts over Spread degrees), Pull = { Distance,
-- Duration } (drags whoever it hits toward the mob), Dot = { Kind = "Burn"|"Poison", Damage, Ticks } (per second, x the
-- mob's damage multiplier), Lifesteal (heals the mob for that fraction of the damage it dealt), Clip / Name (client
-- only: MobBody plays the kit clip Clip; Name is the move's display name).
--
-- TrialEvent kinds sent here: "Telegraph" { Id, Shape, Position (on the floor), Direction, Radius?, Length?, Width?,
-- Angle?, Duration, Danger, At (server time it began), Cancel? } and "MobFx" { Model, Kind, Attack?, Position,
-- Direction, Target?, Affix?, Radius?, Duration?, Phase? } (Kind "Affix" carries Affix = "Molten" with Attack =
-- "MoltenPool" for a burning patch, or "ShieldUp" / "ShieldBroken" / "Lifesteal").

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local Mobs = require(ReplicatedStorage.Shared.Trials.Mobs)

local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local ProjectileService = require(Services.ProjectileService)
local CounterService = require(Services.CounterService)
local ForcedMovementService = require(Services.ForcedMovementService)

local Status = CombatTypes.Status

local MobService = {}
MobService.Died = Signal.new() -- (model, killer: Model?, mobId: string, runId: string?)

local MOB_TEAM = "Mobs"
local THINK = 0.2 -- seconds between a mob's decisions (jittered +-25%)
local TURN_RATE = 10 -- how fast a mob turns to face where it wants (per second, exponential)
local SWEEP_HEIGHT = 2.5 -- wall sweeps run this far above the floor (under the arena walls' tops)
local MAX_SWEEP_RADIUS = 2.2 -- wider bodies sweep with this (a bigger sphere would scrape the floor)
local SEPARATION_GAP = 1.2 -- studs mobs keep between their bodies
local THREAT_DECAY = 0.97 -- per think (about halves in 4.5 s)
local THREAT_WEIGHT = 0.6 -- studs of preference per point of threat
local THREAT_CAP = 18
local STICKY = 6 -- studs of preference for the current target
local ALERT_RADIUS = 30 -- a mob hit alerts the mobs of its run within this
local PUSH_CANCEL = 3 -- studs a mob may be pushed off its wind-up spot before the attack is cancelled
local ROAM_SPEED = 0.35 -- fraction of its speed while wandering with no target
local SEARCH_TIME = 4.5 -- seconds a mob hunts around the spot where its target vanished (Phase Shift, invisibility)
local SEARCH_SPEED = 0.6 -- fraction of its speed while searching
-- Leashed (world) mobs chase targets inside the leash circle and give up once they themselves are LEASH_SLACK past it
-- (room to finish a swing at someone on the edge without flickering); one walking home snaps there after
-- RETURN_TIMEOUT; with nothing to fight and IDLE_QUIET seconds unhurt it regains IDLE_REGEN of its health a think.
local LEASH_SLACK = 15
-- a mob still being hurt keeps chasing further (ranged heroes kite: user 2026-12-19, "the mobs just run back immune
-- all the time"): within LEASH_HURT_GRACE s of its last damage its leash stretches by LEASH_HURT_EXTRA studs
local LEASH_HURT_GRACE = 5
local LEASH_HURT_EXTRA = 45
local RETURN_TIMEOUT = 12
local IDLE_REGEN = 0.08
local IDLE_QUIET = 4
local MARCH_SPEED = 0.8 -- fraction of its speed for a marching (opts.March) mob heading home with nothing to fight

local DISABLING = { Status.Stunned, Status.Petrified, Status.Frozen, Status.Gilded, Status.Charmed, Status.Preparing }
local UNSEEN = { Status.Invisible, Status.Phased, Status.Burrowed }
local UNTOUCHABLE = { Status.Phased, Status.Burrowed } -- smoke and underground: area hits pass them by

type Action = {
	Key: string,
	Attack: any,
	Phase: string, -- "Windup" | "Dash" | "Sequence" | "Recover"
	Origin: Vector3, -- floor-level spot the telegraph was drawn from
	Direction: Vector3,
	HitAt: number,
	EndsAt: number,
	Telegraphs: { number },
	Target: Model?,
	Transition: boolean?,
	-- Dash
	DashLength: number?,
	Travelled: number?,
	HitSet: { [Model]: boolean }?,
	-- Shockwave / Summon / Rain
	Pending: { any }?,
	-- Leap
	Landing: Vector3?,
	-- Dash Chain (attacks left after this one), Mend (damage taken while channelling), Evade (where it looks)
	ChainLeft: number?,
	Taken: number?,
	Face: Vector3?,
	-- Cataclysm (boss mechanic channel)
	Mech: any?,
	Safe: { Vector3 }?,
}

type Mob = {
	Model: Model,
	Root: BasePart,
	Id: string,
	Def: any,
	RunId: string?,
	Region: any,
	Opts: any,
	Scale: number,
	DamageMult: number,
	Elite: string?,
	Affix: any,
	Boss: boolean,
	Radius: number,
	FloorY: number,
	RootY: number,
	Position: Vector3, -- floor-plane position (Y = RootY), written to the root each frame it changes
	Facing: Vector3,
	WantFacing: Vector3,
	Wanted: Vector3, -- unit walking direction (or zero), set by think
	WantedSpeed: number,
	Target: Model?,
	Aggro: boolean,
	Threat: { [Model]: number },
	NextThink: number,
	Cooldowns: { [string]: number },
	Action: Action?,
	ActiveAt: number,
	FlankSign: number,
	Dead: boolean,
	State: string?,
	StateAttack: string?,
	PhaseIndex: number,
	Summons: { Model },
	Summoner: Mob?,
	-- affixes
	ShieldLayer: any,
	ShieldRebuildAt: number?,
	TrailFrom: Vector3?,
	DevourReadyAt: number,
	RoamUntil: number,
	SearchSpot: Vector3?, -- where its target vanished (searching until SearchUntil)
	SearchUntil: number?,
	Home: Vector3,
	-- Pantheon Online (nil / false for Trials mobs)
	Leash: { Center: Vector3, Radius: number }?,
	SafeZones: { { Center: Vector3, Radius: number } }?,
	World: boolean,
	Returning: boolean,
	ReturnUntil: number,
	HurtAt: number, -- os.clock() of the last damage taken (idle mending waits for a quiet spell)
	-- Taunted (MobService.Taunt; the Online Guardian's Taunt): must target TauntBy until TauntUntil (os.clock())
	TauntBy: Model?,
	TauntUntil: number?,
	-- Pack roles and boss mechanics (ONLINE.md "Deeper combat"; Mobs.Roles / Phases[i].Mechanics)
	Role: string?, -- def.PackRole
	BuffUntil: number?, -- os.clock(): a leader's aura / rally makes its hits deal 1 + BuffMult
	BuffMult: number?,
	RalliedShown: boolean?, -- the "Rallied" attribute is set
	LeaderActive: boolean?,
	LeaderSince: number?, -- election order: two leaders that meet keep the earlier one
	LeaderReadyAt: number?,
	Guarding: boolean?,
	BlockFxAt: number?,
	MendPick: Model?,
	MechNext: { [number]: number }?,
	Wards: { Model }?,
	WardEffect: any?, -- the Wards mechanic that raised them
	MendClock: number?,
	Anchored: boolean, -- opts.Anchored: wards; never walks, never pushed, no pack role
	Passive: boolean, -- opts.Passive: never attacks (a wardstone is a target, not a fighter)
	Feeder: Mob?, -- opts.Feeder: a boss's offering, walking to it
	FeedAt: number?, -- when its kneeling offering bursts
}

local mobs: { [Model]: Mob } = {}
local runs: { [string]: { [Model]: boolean } } = {}
local audiences: { [string]: { Player } } = {}
local started = false
local nextTelegraphId = 0
local rng = Random.new()

type Pool = { RunId: string?, Owner: Model?, Position: Vector3, Radius: number, EndsAt: number, NextTick: number, Damage: number, Tick: number }
local pools: { Pool } = {}

-- Boss mechanics in flight (ONLINE.md "Deeper combat"): delayed circle hits (Pulses) and turning beams (Sweep).
type Strike = { At: number, Mob: Mob, Position: Vector3, Radius: number, Damage: number, Attack: any, Key: string }
local strikes: { Strike } = {}
type Sweep = { Mob: Mob, Center: Vector3, Angles: { number }, Speed: number, StartAt: number, EndsAt: number, Length: number,
	Width: number, Damage: number, LastHit: { [Model]: number }, Mech: any }
local sweeps: { Sweep } = {}
local guards: { [Mob]: boolean } = {} -- bulwarks holding their guard
local Roles = Mobs.Roles
local leaderSerial = 0 -- Leader election order (roleThink)

-- ------------------------------------------------------------------ helpers

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function unit(v: Vector3, fallback: Vector3?): Vector3
	local f = flat(v)
	if f.Magnitude > 1e-4 then
		return f.Unit
	end
	return fallback or Vector3.new(0, 0, -1)
end

local function rotateY(v: Vector3, degrees: number): Vector3
	local r = math.rad(degrees)
	local c, s = math.cos(r), math.sin(r)
	return Vector3.new(v.X * c - v.Z * s, 0, v.X * s + v.Z * c)
end

local function hasAny(model: Model, statuses: { string }): boolean
	for _, status in statuses do
		if CharacterStateService.Has(model, status) then
			return true
		end
	end
	return false
end

local function disabled(model: Model): boolean
	return hasAny(model, DISABLING)
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function getFolder(): Folder
	local trials = workspace:FindFirstChild("Trials")
	if not trials then
		trials = Instance.new("Folder")
		trials.Name = "Trials"
		trials.Parent = workspace
	end
	local folder = trials:FindFirstChild("Mobs")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Mobs"
		folder.Parent = trials
	end
	return folder :: Folder
end

-- ReplicatedStorage.Remotes.TrialEvent, created if missing (TrialService does the same; whoever runs first wins).
local cachedRemote: RemoteEvent? = nil
local function trialEvent(): RemoteEvent
	if cachedRemote and cachedRemote.Parent then
		return cachedRemote
	end
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local remote = remotes:FindFirstChild("TrialEvent")
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = "TrialEvent"
		remote.Parent = remotes
	end
	cachedRemote = remote :: RemoteEvent
	return remote :: RemoteEvent
end

local function send(runId: string?, kind: string, data: { [string]: any })
	local remote = trialEvent()
	local audience = if runId then audiences[runId] else nil
	if audience then
		for _, player in audience do
			if player.Parent then
				remote:FireClient(player, kind, data)
			end
		end
	else
		remote:FireAllClients(kind, data)
	end
end

local function danger(mob: Mob): string
	return if mob.Boss then "Boss" elseif mob.Elite then "Elite" else "Mob"
end

local function floorPoint(mob: Mob, position: Vector3): Vector3
	return Vector3.new(position.X, mob.FloorY, position.Z)
end

local function regionCenter(region): Vector3
	return region.Center or Vector3.zero
end

-- Whether a body of radius `pad` (negative: grows the region) fits inside the region at `position`.
local function insideRegion(position: Vector3, region, pad: number): boolean
	local center = regionCenter(region)
	local ax, az = math.abs(position.X - center.X), math.abs(position.Z - center.Z)
	local cut = region.CornerCut or 0
	return ax <= region.HalfSizeX - pad
		and az <= region.HalfSizeZ - pad
		and ax + az <= region.HalfSizeX + region.HalfSizeZ - cut - pad * 1.414
end

-- Whether `position` is inside one of the mob's safe zones (grown by `pad`).
local function inSafeZone(mob: Mob, position: Vector3, pad: number): boolean
	for _, zone in mob.SafeZones or {} do
		if flat(position - zone.Center).Magnitude <= zone.Radius + pad then
			return true
		end
	end
	return false
end

-- Whether a world mob may chase someone standing at `position` (always true for Trials mobs: no leash, no zones).
local function canPursue(mob: Mob, position: Vector3): boolean
	if mob.SafeZones and inSafeZone(mob, position, 0) then
		return false
	end
	local leash = mob.Leash
	if leash then
		-- being hurt (a ranged hero shooting from past the edge) stretches it, as in leashThink
		local reach = leash.Radius + (if os.clock() - mob.HurtAt < LEASH_HURT_GRACE then LEASH_HURT_EXTRA else 0)
		if flat(position - leash.Center).Magnitude > reach then
			return false
		end
	end
	return true
end

local function setState(mob: Mob, state: string, attack: string?, startedAt: number?)
	if mob.State == state and mob.StateAttack == attack and startedAt == nil then
		return
	end
	mob.State = state
	mob.StateAttack = attack
	local model = mob.Model
	model:SetAttribute("MobState", state)
	model:SetAttribute("MobStateAt", startedAt or serverNow())
	model:SetAttribute("MobAttack", attack)
end

local function mobFx(mob: Mob, kind: string, data: { [string]: any }?)
	local payload = data or {}
	payload.Model = mob.Model
	payload.Kind = kind
	payload.Position = payload.Position or floorPoint(mob, mob.Position)
	payload.Direction = payload.Direction or mob.Facing
	send(mob.RunId, "MobFx", payload)
end

-- A world mob's (opts.World, no run) telegraph goes only to players within WORLD_TELEGRAPH_RANGE of it (ONLINE.md
-- "Combat feel and telegraphs"): the whole server need not hear every camp's swings. Cancels still go to everyone
-- (clients ignore ids they never drew).
local WORLD_TELEGRAPH_RANGE = 260
local Players = game:GetService("Players")

local function telegraph(mob: Mob?, runId: string?, data: { [string]: any }, dangerLevel: string?): number
	nextTelegraphId += 1
	data.Id = nextTelegraphId
	data.Danger = dangerLevel or (if mob then danger(mob) else "Mob")
	data.At = serverNow()
	local position = data.Position
	if runId == nil and mob and mob.World and typeof(position) == "Vector3" then
		local remote = trialEvent()
		for _, player in Players:GetPlayers() do
			local character = player.Character
			local root = character and (character.PrimaryPart or character:FindFirstChild("HumanoidRootPart"))
			if root and root:IsA("BasePart") and flat(root.Position - position).Magnitude <= WORLD_TELEGRAPH_RANGE then
				remote:FireClient(player, "Telegraph", data)
			end
		end
	else
		send(runId, "Telegraph", data)
	end
	return nextTelegraphId
end

local function cancelTelegraph(runId: string?, id: number)
	send(runId, "Telegraph", { Id = id, Cancel = true })
end

-- Attack geometry grows by half the body's growth (an elite at x1.6 reaches x1.3): a full x1.6 slam would be
-- too wide to walk out of in its wind-up.
local function attackScale(mob: Mob): number
	return 1 + (mob.Scale - 1) * 0.5
end

local function phaseOf(mob: Mob): any?
	local phases = mob.Def.Phases
	return if phases then phases[mob.PhaseIndex] else nil
end

local function cooldownMult(mob: Mob): number
	local mult = 1
	if mob.Affix and mob.Affix.CooldownMult then
		mult *= mob.Affix.CooldownMult
	end
	local phase = phaseOf(mob)
	if phase and phase.CooldownMult then
		mult *= phase.CooldownMult
	end
	return mult
end

local function windupMult(mob: Mob): number
	local mult = 1
	if mob.Affix and mob.Affix.WindupMult then
		mult *= mob.Affix.WindupMult
	end
	local phase = phaseOf(mob)
	if phase and phase.WindupMult then
		mult *= phase.WindupMult
	end
	return mult
end

-- Living combatants a mob may strike or chase: anyone not on the mobs' team that its hits can affect
-- (players, AI bots, Tamamo's decoy), never the centre orb.
local function hostile(mob: Mob, model: Model, record): boolean
	return record.Alive
		and record.TeamId ~= MOB_TEAM
		and model.Parent ~= nil
		and model:GetAttribute("Objective") ~= true
		and model:GetAttribute("Downed") ~= true -- TrialService's downed champions wait for a revive
		and CombatService.CanAffect(mob.Model, model, "Enemies")
end

local function lineOfSight(mob: Mob, to: Vector3): boolean
	local height = mob.FloorY + SWEEP_HEIGHT
	return not ArenaQuery.IsBlocked(Vector3.new(mob.Position.X, height, mob.Position.Z), Vector3.new(to.X, height, to.Z))
end

-- Moves `from` by planar `motion`, sliding along walls (sphere sweeps against ArenaQuery's geometry) and kept
-- inside the mob's region (it slides along the region's edge too). Returns the new position at root height.
local function slide(mob: Mob, from: Vector3, motion: Vector3): Vector3
	local distance = motion.Magnitude
	if distance < 1e-4 then
		return from
	end
	local params = ArenaQuery.GetCollisionParams()
	local radius = math.min(mob.Radius, MAX_SWEEP_RADIUS)
	local height = mob.FloorY + SWEEP_HEIGHT
	local origin = Vector3.new(from.X, height, from.Z)
	local direction = motion / distance
	local result = origin + motion
	local hit = workspace:Spherecast(origin, radius, motion, params)
	if hit then
		local travel = math.max(hit.Distance - 0.05, 0)
		result = origin + direction * travel
		local normal = flat(hit.Normal)
		if normal.Magnitude > 0.01 then
			normal = normal.Unit
			local rest = direction * (distance - travel)
			rest -= normal * rest:Dot(normal)
			if rest.Magnitude > 1e-3 then
				local second = workspace:Spherecast(result, radius, rest, params)
				result += if second then rest.Unit * math.max(second.Distance - 0.05, 0) else rest
			end
		end
	end
	local region = mob.Region
	local pad = mob.Radius
	if not insideRegion(result, region, pad) then
		local alongX = Vector3.new(result.X, height, from.Z)
		local alongZ = Vector3.new(from.X, height, result.Z)
		if insideRegion(alongX, region, pad) then
			result = alongX
		elseif insideRegion(alongZ, region, pad) then
			result = alongZ
		elseif insideRegion(from, region, pad) then
			result = origin
		else
			-- already outside (spawned or pushed there): allow only steps back toward the middle
			local center = regionCenter(region)
			if flat(result - center).Magnitude > flat(origin - center).Magnitude then
				result = origin
			end
		end
	end
	-- world mobs never step into a safe zone (steps that lead out of one are fine)
	if mob.SafeZones then
		for _, zone in mob.SafeZones do
			local reach = zone.Radius + pad
			local d = flat(result - zone.Center).Magnitude
			if d < reach and d < flat(origin - zone.Center).Magnitude then
				result = origin
				break
			end
		end
	end
	return Vector3.new(result.X, mob.RootY, result.Z)
end

-- Turns a wanted direction aside from walls and back into the region (BotService's avoid: sweeps as wide as the
-- body, a few angles each side, then the region's centre).
local function avoid(mob: Mob, direction: Vector3): Vector3
	if direction.Magnitude < 0.05 then
		return Vector3.zero
	end
	local me = mob.Position
	local radius = math.min(mob.Radius, MAX_SWEEP_RADIUS) + 0.3
	local probe = 5 + mob.Radius
	local origin = Vector3.new(me.X, mob.FloorY + SWEEP_HEIGHT, me.Z)
	local function clear(d: Vector3): boolean
		local reached = ArenaQuery.ResolveSweep(origin, d, probe, radius)
		return flat(reached - origin).Magnitude >= probe - 0.5 and insideRegion(me + d * probe, mob.Region, mob.Radius)
			and not (mob.SafeZones and inSafeZone(mob, me + d * probe, mob.Radius))
	end
	direction = unit(direction)
	if clear(direction) then
		return direction
	end
	for _, turn in { 40, -40, 80, -80, 125, -125 } do
		local d = rotateY(direction, turn * mob.FlankSign)
		if clear(d) then
			return d
		end
	end
	return unit(regionCenter(mob.Region) - me, direction)
end

-- Where a straight charge from `origin` along `direction` stops (walls and the region's edge).
local function chargeEnd(mob: Mob, origin: Vector3, direction: Vector3, length: number): number
	local radius = math.min(mob.Radius, MAX_SWEEP_RADIUS)
	local from = Vector3.new(origin.X, mob.FloorY + SWEEP_HEIGHT, origin.Z)
	local reached = flat(ArenaQuery.ResolveSweep(from, direction, length, radius) - from).Magnitude
	-- the region's edge: back off in steps until the end fits
	while reached > 0 and not insideRegion(origin + direction * reached, mob.Region, mob.Radius) do
		reached -= 1.5
	end
	return math.max(reached, 0)
end

-- ------------------------------------------------------------------ hits

-- A leader's aura / war cry (Mobs.Roles.Leader) makes the pack hit harder while it lasts.
local function buffMult(mob: Mob): number
	if mob.BuffUntil and os.clock() < mob.BuffUntil then
		return 1 + (mob.BuffMult or 0)
	end
	return 1
end

local function damageOf(mob: Mob, attack): number
	return (attack.Damage or 0) * mob.DamageMult * buffMult(mob)
end

-- Calls fn(other) for every living mob of the same run (world mobs: every world mob) within `radius` of `mob`, itself
-- excluded. Bosses, wards and offerings are skipped unless `everyone`.
local function eachAlly(mob: Mob, radius: number, fn: (Mob) -> (), everyone: boolean?)
	local function consider(other: Mob)
		if other == mob or other.Dead or other.Returning then
			return
		end
		if not everyone and (other.Boss or other.Anchored or other.Feeder) then
			return
		end
		if flat(other.Position - mob.Position).Magnitude <= radius then
			fn(other)
		end
	end
	local runSet = if mob.RunId then runs[mob.RunId] else nil
	if runSet then
		for model in runSet do
			local other = mobs[model]
			if other then
				consider(other)
			end
		end
	else
		for _, other in mobs do
			if other.RunId == nil then
				consider(other)
			end
		end
	end
end

-- Lands one hit of `amount` from the mob on `target`. Melee and projectile hits can be countered (returns true,
-- and nothing else happens). Applies the attack's knockback / status and the Vampiric lifesteal.
local function strike(mob: Mob, target: Model, amount: number, attack, key: string, delivery: string?, direction: Vector3?, info: any?): boolean
	local model = mob.Model
	if delivery and CounterService.TryCounter(target, model, delivery, info or {}) then
		return true
	end
	local dealt = CombatService.ApplyDamage({
		Target = target,
		Amount = amount,
		Source = if CombatService.IsAlive(model) then model else nil,
		AbilityId = "Mob" .. key,
		DamageType = CombatTypes.DamageType.Physical,
	})
	if dealt > 0 and CombatService.IsAlive(target) then
		if attack.Status then
			CombatService.ApplyStatus(model, target, attack.Status.Name, attack.Status.Duration)
		end
		if attack.Knockback then
			local record = CombatService.Get(target)
			local away = if direction
				then direction
				elseif record then unit(record.Root.Position - mob.Position, mob.Facing)
				else mob.Facing
			ForcedMovementService.Push(target, away, attack.Knockback.Distance, attack.Knockback.Duration, nil, model)
		end
		if attack.Pull then
			-- dragged toward the mob, stopping short of its body
			local record = CombatService.Get(target)
			if record then
				local offset = flat(mob.Position - record.Root.Position)
				local distance = math.min(attack.Pull.Distance, offset.Magnitude - mob.Radius - 2)
				if distance > 0.5 then
					ForcedMovementService.Push(target, offset.Unit, distance, attack.Pull.Duration or 0.3, nil, model)
				end
			end
		end
		if attack.Dot then
			local tick = (attack.Dot.Damage or 0) * mob.DamageMult
			local ticks = attack.Dot.Ticks or 3
			if attack.Dot.Kind == "Poison" then
				CombatService.Poison(model, target, tick, ticks, "Mob" .. key)
			else
				CombatService.Burn(model, target, tick, ticks, "Mob" .. key)
			end
		end
		if attack.Lifesteal and CombatService.IsAlive(model) then
			CombatService.Heal(model, model, dealt * attack.Lifesteal)
		end
	end
	if dealt > 0 and mob.Affix and mob.Affix.Lifesteal and CombatService.IsAlive(model) then
		local healed = CombatService.Heal(model, model, dealt * mob.Affix.Lifesteal)
		if healed > 0 then
			mobFx(mob, "Affix", { Affix = mob.Elite, Attack = "Lifesteal", Target = target })
		end
	end
	return false
end

-- Every hostile combatant whose body (hitbox) reaches a floor-plane test: `test(position, hitboxRadius)`.
local function victims(mob: Mob, test: (Vector3, number) -> boolean): { Model }
	local list = {}
	for model, record in CombatService.GetCombatants() do
		if hostile(mob, model, record) and not hasAny(model, UNTOUCHABLE) then
			local hitbox = model:GetAttribute("HitboxRadius") or Config.Combat.HitboxRadius
			if test(record.Root.Position, hitbox) then
				table.insert(list, model)
			end
		end
	end
	return list
end

local function inCone(origin: Vector3, direction: Vector3, range: number, angle: number, position: Vector3, hitbox: number): boolean
	local offset = flat(position - origin)
	local distance = offset.Magnitude
	if distance > range + hitbox * 0.5 then
		return false
	end
	if distance <= hitbox then
		return true
	end
	local slack = math.asin(math.min(hitbox * 0.6 / distance, 1))
	local between = math.acos(math.clamp(offset.Unit:Dot(direction), -1, 1))
	return between <= math.rad(angle / 2) + slack
end

local function distanceToSegment(p: Vector3, a: Vector3, b: Vector3): number
	local ab = flat(b - a)
	local ap = flat(p - a)
	local length2 = ab:Dot(ab)
	local t = if length2 > 1e-6 then math.clamp(ap:Dot(ab) / length2, 0, 1) else 0
	return flat(p - (a + ab * t)).Magnitude
end

-- ------------------------------------------------------------------ actions

local function endAction(mob: Mob)
	mob.Action = nil
	if not mob.Dead then
		setState(mob, "Idle")
	end
end

-- Cancels the attack being wound up (crowd control, a knockback): its telegraphs fade, it may try again soon.
local function interrupt(mob: Mob)
	local action = mob.Action
	if not action or action.Transition then
		return
	end
	for _, id in action.Telegraphs do
		cancelTelegraph(mob.RunId, id)
	end
	if action.Phase == "Windup" then
		mob.Cooldowns[action.Key] = math.min(mob.Cooldowns[action.Key] or 0, os.clock() + 1.2)
		local kind = action.Attack and action.Attack.Kind
		if kind == "Mend" or kind == "Rally" then
			-- the channel's beam / war cry stops on every client (MobRoleFx)
			mobFx(mob, "Role", { Role = if kind == "Mend" then "MendBroken" else "RallyBroken", Target = action.Target })
			-- an interrupted mender waits its whole cooldown: the reward for stopping it
			if kind == "Mend" then
				mob.Cooldowns[action.Key] = os.clock() + (action.Attack.Cooldown or 6)
			end
		end
	end
	endAction(mob)
end

local function recover(mob: Mob, action: Action, now: number)
	action.Phase = "Recover"
	action.EndsAt = now + (action.Attack.Recover or 0.35)
end

local function spawnSummons(mob: Mob, action: Action)
	local attack = action.Attack
	for _, point in action.Pending or {} do
		if not CombatService.IsAlive(mob.Model) then
			return
		end
		local ok, summoned = pcall(MobService.Spawn, attack.MobId, point, {
			Region = mob.Region,
			RunId = mob.RunId,
			HealthMult = mob.Opts.HealthMult,
			DamageMult = mob.Opts.DamageMult,
			-- world bosses' summons stay world mobs of the same level and leash (all nil for Trials)
			Level = mob.Opts.Level,
			World = mob.Opts.World,
			Leash = mob.Opts.Leash,
			SafeZones = mob.Opts.SafeZones,
			OnlineRun = mob.Opts.OnlineRun, -- a Pantheon Online dungeon run's summons are of that run too
		})
		if ok and summoned then
			summoned:SetAttribute("MobSummoned", true)
			table.insert(mob.Summons, summoned)
			local pack = mob.Opts and mob.Opts.Pack
			if type(pack) == "table" and type(pack.Added) == "function" then
				pcall(pack.Added, summoned)
			end
			local child = mobs[summoned]
			if child then
				child.Summoner = mob
				child.Aggro = true
			end
		elseif not ok then
			warn("[MobService] summon failed:", summoned)
		end
	end
end

-- The hit at the end of a wind-up.
local function resolve(mob: Mob, action: Action, now: number)
	local attack = action.Attack
	local kind = attack.Kind
	local scale = attackScale(mob)
	local origin = action.Origin
	local direction = action.Direction
	local amount = damageOf(mob, attack)
	if kind == "Melee" then
		local range, angle = attack.Range * scale, attack.Angle
		for _, target in victims(mob, function(position, hitbox)
			return inCone(origin, direction, range, angle, position, hitbox)
		end) do
			strike(mob, target, amount, attack, action.Key, CombatTypes.Delivery.Melee, direction)
		end
		recover(mob, action, now)
	elseif kind == "Slam" then
		local radius = attack.Radius * scale
		for _, target in victims(mob, function(position, hitbox)
			return flat(position - origin).Magnitude <= radius + hitbox * 0.5
		end) do
			-- telegraphed areas ignore counters (as AbilityHandlers' area strikes do)
			strike(mob, target, amount, attack, action.Key, nil, nil)
		end
		recover(mob, action, now)
	elseif kind == "Projectile" then
		local key = action.Key
		local function fire(owner: Model, from: Vector3, heading: Vector3, hitMobs: boolean)
			ProjectileService.Fire({
				Owner = owner,
				AbilityId = "Mob" .. key,
				Origin = from,
				Direction = heading,
				Speed = attack.Speed,
				Radius = attack.Radius,
				Range = attack.Range * scale,
				Affects = "Enemies",
				Style = mob.Id,
				OnHit = function(target: Model)
					if hitMobs then
						-- reflected by a counter: the reflector's bolt now, against the mobs
						CombatService.ApplyDamage({ Target = target, Amount = amount, Source = owner, AbilityId = "Mob" .. key })
						return false
					end
					return strike(mob, target, amount, attack, key, CombatTypes.Delivery.Projectile, heading, {
						Reflect = function(by: Model, back: Vector3)
							local record = CombatService.Get(by)
							if record then
								fire(by, record.Root.Position, unit(back), true)
							end
						end,
					})
				end,
			})
		end
		local count = attack.Count or 1
		local spread = if count > 1 then (attack.Spread or 30) else 0
		for i = 1, count do
			local heading = if count > 1 then rotateY(direction, -spread / 2 + spread * (i - 1) / (count - 1)) else direction
			fire(mob.Model, origin, heading, false)
		end
		recover(mob, action, now)
	elseif kind == "Dash" then
		action.Phase = "Dash"
		action.Travelled = 0
		action.HitSet = {}
	elseif kind == "Shockwave" or kind == "Rain" then
		action.Phase = "Sequence"
	elseif kind == "Summon" then
		spawnSummons(mob, action)
		recover(mob, action, now)
	elseif kind == "Line" then
		local tip = origin + direction * attack.Length * scale
		local half = attack.Width * scale * 0.5
		for _, target in victims(mob, function(position, hitbox)
			return distanceToSegment(position, origin, tip) <= half + hitbox * 0.5
		end) do
			strike(mob, target, amount, attack, action.Key, nil, direction)
		end
		recover(mob, action, now)
	elseif kind == "Leap" then
		local landing = action.Landing or origin
		mob.Position = Vector3.new(landing.X, mob.RootY, landing.Z)
		local radius = attack.Radius * scale
		for _, target in victims(mob, function(position, hitbox)
			return flat(position - landing).Magnitude <= radius + hitbox * 0.5
		end) do
			strike(mob, target, amount, attack, action.Key, nil, nil)
		end
		recover(mob, action, now)
	elseif kind == "Mend" then
		-- the channel finished: the ally it was pouring into is healed and shielded
		local ally = action.Target
		if ally and CombatService.IsAlive(ally) and CombatService.IsAlive(mob.Model) then
			local maxHealth = ally:GetAttribute("MaxHealth") or 0
			CombatService.Heal(mob.Model, ally, maxHealth * (attack.HealPct or 0.2))
			if (attack.ShieldPct or 0) > 0 then
				CombatService.AddShield(ally, maxHealth * attack.ShieldPct, attack.ShieldTime or 5, mob.Model)
			end
			mobFx(mob, "Role", { Role = "MendLand", Target = ally })
		end
		recover(mob, action, now)
	elseif kind == "Rally" then
		-- the war cry: haste, a shield and the leader's damage buff for every ally in reach (and itself)
		local leader = Roles.Leader
		local radius = (attack.Radius or leader.Radius) * scale
		local function rally(other: Mob)
			local model = other.Model
			CharacterStateService.BeginHaste(model, attack.Duration or 4, attack.Haste or 1.25)
			local maxHealth = model:GetAttribute("MaxHealth") or 0
			if (attack.ShieldPct or 0) > 0 then
				CombatService.AddShield(model, maxHealth * attack.ShieldPct, attack.Duration or 4, mob.Model)
			end
			other.BuffUntil = math.max(other.BuffUntil or 0, now + (attack.Duration or 4))
			other.BuffMult = leader.DamageBuff
		end
		eachAlly(mob, radius, rally)
		rally(mob)
		mobFx(mob, "Role", { Role = "Rally", Radius = radius })
		recover(mob, action, now)
	elseif kind == "Evade" then
		action.Phase = "Dash"
		action.Travelled = 0
		action.HitSet = {}
	elseif kind == "Buff" then
		local model = mob.Model
		if attack.SelfHeal then
			CombatService.Heal(model, model, (model:GetAttribute("MaxHealth") or 0) * attack.SelfHeal)
		end
		if attack.Haste then
			CharacterStateService.BeginHaste(model, attack.Haste.Duration or 6, attack.Haste.Mult or 1.25)
		end
		recover(mob, action, now)
	else
		recover(mob, action, now)
	end
end

local startAttack: (Mob, string, Model, Vector3, number, any?) -> ()

-- A chained dash (attack.Chain, Zodd's Frenzy): as one dash ends, the next winds up at the target's new spot.
local function chainOrRecover(mob: Mob, action: Action, now: number)
	local left = action.ChainLeft or 0
	local target = action.Target
	if left > 0 and target and CombatService.IsAlive(target) and CombatService.IsAlive(mob.Model) and not disabled(mob.Model) then
		local record = CombatService.Get(target)
		if record and not hasAny(target, UNSEEN) and canPursue(mob, record.Root.Position) then
			startAttack(mob, action.Key, target, record.Root.Position, now, { ChainLeft = left - 1 })
			return
		end
	end
	recover(mob, action, now)
end

local function stepDash(mob: Mob, action: Action, dt: number, now: number)
	local attack = action.Attack
	local length = action.DashLength or 0
	local step = math.min(attack.Speed * dt, length - (action.Travelled or 0))
	local before = mob.Position
	local after = if step > 0 then slide(mob, before, action.Direction * step) else before
	local moved = flat(after - before).Magnitude
	mob.Position = after
	action.Travelled = (action.Travelled or 0) + moved
	local stopped = false
	if attack.Kind ~= "Evade" and not attack.NoHit then
		local reach = attack.Width * attackScale(mob) * 0.5
		for _, target in victims(mob, function(position, hitbox)
			return distanceToSegment(position, before, after) <= reach + hitbox * 0.5
		end) do
			local hitSet = action.HitSet :: { [Model]: boolean }
			if not hitSet[target] then
				hitSet[target] = true
				strike(mob, target, damageOf(mob, attack), attack, action.Key, CombatTypes.Delivery.Melee, action.Direction)
				if attack.StopOnHit then
					stopped = true
					break
				end
			end
		end
	end
	-- a wall (or the region's edge) cut it short, it hit someone, or it ran its length
	if stopped or step <= 0 or moved < step * 0.3 or (action.Travelled or 0) >= length - 0.05 then
		chainOrRecover(mob, action, now)
	end
end

local function stepSequence(mob: Mob, action: Action, now: number)
	local attack = action.Attack
	local pending = action.Pending or {}
	local scale = attackScale(mob)
	local amount = damageOf(mob, attack)
	for i = #pending, 1, -1 do
		local ring = pending[i]
		if now >= ring.At then
			table.remove(pending, i)
			local outer = ring.Radius * scale
			local inner = if ring.Position then 0 else math.max(outer - ring.Width * scale, 0)
			local center = ring.Position or action.Origin -- Rain: a circle at its own spot; Shockwave: a ring
			for _, target in victims(mob, function(position, hitbox)
				local d = flat(position - center).Magnitude
				return d <= outer + hitbox * 0.5 and d >= inner - hitbox * 0.5
			end) do
				strike(mob, target, amount, attack, action.Key, nil, nil)
			end
		end
	end
	if #pending == 0 then
		recover(mob, action, now)
	end
end

-- Starts attack `key` on `target`: the telegraph goes out now and the hit lands after the wind-up.
-- opts.ChainLeft: a chained dash's follow-up (shorter ChainWindup, the cooldown already running).
startAttack = function(mob: Mob, key: string, target: Model, targetPosition: Vector3, now: number, opts: any?)
	local attack = mob.Def.Attacks[key]
	local scale = attackScale(mob)
	local chained = opts ~= nil and opts.ChainLeft ~= nil
	local windup = (if chained and attack.ChainWindup then attack.ChainWindup else attack.Windup) * windupMult(mob)
	local origin = floorPoint(mob, mob.Position)
	local direction = unit(targetPosition - mob.Position, mob.Facing)
	local action: Action = {
		Key = key,
		Attack = attack,
		Phase = "Windup",
		Origin = origin,
		Direction = direction,
		HitAt = now + windup,
		EndsAt = now + windup,
		Telegraphs = {},
		Target = target,
		ChainLeft = if chained then opts.ChainLeft else attack.Chain,
	}
	local kind = attack.Kind
	local runId = mob.RunId
	if kind == "Mend" then
		-- no floor telegraph (it hurts nobody): a channel beam to the ally it heals is the tell
		local ally = mob.MendPick
		mob.MendPick = nil
		action.Target = ally
		action.Taken = 0
		local record = ally and CombatService.Get(ally)
		if record then
			direction = unit(record.Root.Position - mob.Position, mob.Facing)
			action.Direction = direction
		end
		mobFx(mob, "Role", { Role = "Mend", Target = ally, Duration = windup })
	elseif kind == "Rally" then
		mobFx(mob, "Role", { Role = "RallyCall", Radius = (attack.Radius or Roles.Leader.Radius) * scale, Duration = windup })
	elseif kind == "Evade" then
		-- a hop away from the one crowding it: straight back, else the most open of a few angles
		local away = -direction
		local best, bestLength = away, -1
		for _, turn in { 0, 35, -35, 70, -70 } do
			local d = rotateY(away, turn * mob.FlankSign)
			local length = chargeEnd(mob, origin, d, attack.Distance or 10)
			if mob.SafeZones and inSafeZone(mob, origin + d * length, mob.Radius) then
				length = 0
			end
			if length > bestLength + 1 then
				best, bestLength = d, length
			end
		end
		action.Direction = best
		action.DashLength = math.max(bestLength, 0)
		action.Face = direction
		mobFx(mob, "Role", { Role = "Evade", Direction = best, Duration = windup })
	elseif kind == "Melee" then
		table.insert(action.Telegraphs, telegraph(mob, runId, {
			Shape = "Cone",
			Position = origin,
			Direction = direction,
			Radius = attack.Range * scale,
			Angle = attack.Angle,
			Duration = windup,
		}))
	elseif kind == "Slam" then
		table.insert(action.Telegraphs, telegraph(mob, runId, {
			Shape = "Circle",
			Position = origin,
			Direction = direction,
			Radius = attack.Radius * scale,
			Duration = windup,
		}))
	elseif kind == "Projectile" then
		local count = attack.Count or 1
		local spread = if count > 1 then (attack.Spread or 30) else 0
		for i = 1, count do
			local heading = if count > 1 then rotateY(direction, -spread / 2 + spread * (i - 1) / (count - 1)) else direction
			table.insert(action.Telegraphs, telegraph(mob, runId, {
				Shape = "Line",
				Position = origin,
				Direction = heading,
				Length = math.min(attack.Range * scale, chargeEnd(mob, origin, heading, attack.Range * scale) + 2),
				Width = (attack.Radius + Config.Combat.HitboxRadius) * 2 * 0.7,
				Duration = windup,
			}))
		end
	elseif kind == "Line" then
		table.insert(action.Telegraphs, telegraph(mob, runId, {
			Shape = "Line",
			Position = origin,
			Direction = direction,
			Length = attack.Length * scale,
			Width = attack.Width * scale,
			Duration = windup,
		}))
	elseif kind == "Rain" then
		local pending = {}
		local spread = (attack.Spread or 20) * scale
		local center = floorPoint(mob, targetPosition)
		for i = 1, attack.Count or 1 do
			local point = center
			if i > 1 or attack.OnTarget == false then
				local angle = rng:NextNumber(0, 360)
				point = center + rotateY(Vector3.new(0, 0, -1), angle) * (math.sqrt(rng:NextNumber()) * spread)
			end
			if not insideRegion(point, mob.Region, 2) then
				point = point:Lerp(regionCenter(mob.Region), 0.3)
			end
			point = floorPoint(mob, point)
			local at = windup + (i - 1) * (attack.Interval or 0.25)
			table.insert(pending, { At = now + at, Radius = attack.Radius, Position = point })
			table.insert(action.Telegraphs, telegraph(mob, runId, {
				Shape = "Circle",
				Position = point,
				Direction = direction,
				Radius = attack.Radius * scale,
				Duration = at,
			}))
		end
		action.Pending = pending
	elseif kind == "Leap" then
		local landing = floorPoint(mob, targetPosition)
		local pad = mob.Radius + 1
		if not insideRegion(landing, mob.Region, pad) then
			landing = floorPoint(mob, landing:Lerp(regionCenter(mob.Region), 0.3))
		end
		local leash = mob.Leash
		if (leash and flat(landing - leash.Center).Magnitude > leash.Radius)
			or (mob.SafeZones and inSafeZone(mob, landing, pad + 4))
			or not insideRegion(landing, mob.Region, pad)
		then
			landing = origin -- nowhere safe to land: it comes down where it stands
		end
		action.Landing = landing
		table.insert(action.Telegraphs, telegraph(mob, runId, {
			Shape = "Circle",
			Position = landing,
			Direction = direction,
			Radius = attack.Radius * scale,
			Duration = windup,
		}))
	elseif kind == "Dash" then
		local length = chargeEnd(mob, origin, direction, attack.Length * scale)
		action.DashLength = length
		table.insert(action.Telegraphs, telegraph(mob, runId, {
			Shape = "Line",
			Position = origin,
			Direction = direction,
			Length = length + mob.Radius,
			Width = attack.Width * scale,
			Duration = windup,
		}))
	elseif kind == "Shockwave" then
		local pending = {}
		for _, ring in attack.Rings do
			local at = windup + ring.Delay
			table.insert(pending, { At = now + at, Radius = ring.Radius, Width = ring.Width })
			table.insert(action.Telegraphs, telegraph(mob, runId, {
				Shape = "Ring",
				Position = origin,
				Direction = direction,
				Radius = ring.Radius * scale,
				Width = ring.Width * scale,
				Duration = at,
			}))
		end
		action.Pending = pending
	elseif kind == "Summon" then
		local points = {}
		for i = 1, attack.Count do
			local angle = rng:NextNumber(0, 360)
			local distance = rng:NextNumber(0.5, 1) * attack.Spread * scale + mob.Radius
			local point = mob.Position + rotateY(Vector3.new(0, 0, -1), angle + i * 137) * distance
			if not insideRegion(point, mob.Region, 2) then
				point = mob.Position:Lerp(regionCenter(mob.Region), 0.3)
			end
			point = floorPoint(mob, point)
			table.insert(points, point)
			table.insert(action.Telegraphs, telegraph(mob, runId, {
				Shape = "Circle",
				Position = point,
				Direction = direction,
				Radius = 3,
				Duration = windup,
			}))
		end
		action.Pending = points
	end
	mob.Action = action
	mob.Wanted = Vector3.zero
	mob.Facing = direction
	mob.WantFacing = direction
	mob.Cooldowns[key] = now + windup + attack.Cooldown * cooldownMult(mob)
	local state = if key == "Basic" then "Attack" else "Special"
	setState(mob, state, key, serverNow() + windup - (attack.Impact or windup))
	mobFx(mob, state, { Attack = key, Position = origin, Direction = direction, Target = target, Duration = windup })
end

-- ------------------------------------------------------------------ thinking

local function chooseTarget(mob: Mob): (Model?, Vector3?, number?)
	local me = mob.Position
	-- taunted: the taunter, while it lives and is still a valid foe
	local taunter = mob.TauntBy
	if taunter then
		local record = CombatService.Get(taunter)
		if os.clock() < (mob.TauntUntil or 0) and record and record.Alive and hostile(mob, taunter, record) then
			local position = record.Root.Position
			return taunter, position, flat(position - me).Magnitude
		end
		mob.TauntBy = nil
		mob.TauntUntil = nil
	end
	local aggro = mob.Def.Aggro * math.max(mob.Scale, 1)
	local best, bestPosition, bestDistance, bestScore = nil, nil, nil, math.huge
	for model, record in CombatService.GetCombatants() do
		if hostile(mob, model, record) and not hasAny(model, UNSEEN) then
			local position = record.Root.Position
			if insideRegion(position, mob.Region, -4) and canPursue(mob, position) then
				local distance = flat(position - me).Magnitude
				local threat = mob.Threat[model]
				if distance <= aggro or mob.Aggro or threat then
					local score = distance - math.min((threat or 0) * THREAT_WEIGHT, THREAT_CAP)
					if model == mob.Target then
						score -= STICKY
					end
					if score < bestScore then
						best, bestPosition, bestDistance, bestScore = model, position, distance, score
					end
				end
			end
		end
	end
	return best, bestPosition, bestDistance
end

local function attackReady(mob: Mob, key: string, distance: number, targetPosition: Vector3, now: number): boolean
	local attack = mob.Def.Attacks[key]
	if not attack or now < (mob.Cooldowns[key] or 0) then
		return false
	end
	local model = mob.Model
	if key ~= "Basic" and CharacterStateService.Has(model, Status.Silenced) then
		return false
	end
	if (attack.Kind == "Dash" or attack.Kind == "Evade") and CharacterStateService.Has(model, Status.Rooted) then
		return false
	end
	if mob.Anchored and (attack.Kind == "Dash" or attack.Kind == "Evade" or attack.Kind == "Leap") then
		return false -- a ward never leaves its spot
	end
	if attack.Kind == "Mend" then
		-- the most hurt ally in reach (bosses and wards excluded) below Threshold health
		local best, bestFraction = nil, attack.Threshold or 0.8
		eachAlly(mob, attack.Range or 30, function(other)
			local m = other.Model
			local fraction = (m:GetAttribute("Health") or 0) / math.max(m:GetAttribute("MaxHealth") or 1, 1)
			if fraction < bestFraction and lineOfSight(mob, other.Position) then
				best, bestFraction = m, fraction
			end
		end)
		mob.MendPick = best
		return best ~= nil
	elseif attack.Kind == "Rally" then
		if not mob.LeaderActive then
			return false
		end
		local count = 0
		eachAlly(mob, attack.Radius or Roles.Leader.Radius, function()
			count += 1
		end)
		return count >= Roles.Leader.MinAllies
	end
	local scale = attackScale(mob)
	if attack.MaxRange and distance > attack.MaxRange * scale + mob.Radius * 0.5 then
		return false
	end
	if attack.MinRange and distance < attack.MinRange * scale then
		return false
	end
	if attack.Kind == "Summon" then
		local alive = 0
		for _, summoned in mob.Summons do
			if CombatService.IsAlive(summoned) then
				alive += 1
			end
		end
		if alive + attack.Count > attack.MaxAlive then
			return false
		end
		-- a world camp's pack cap (WorldService opts.Pack): camp mobs + living adds within PackMax
		local pack = mob.Opts and mob.Opts.Pack
		if type(pack) == "table" and type(pack.CanAdd) == "function" and not pack.CanAdd(attack.Count) then
			return false
		end
	end
	if attack.NeedsSight and not lineOfSight(mob, targetPosition) then
		return false
	end
	if attack.Kind == "Buff" and attack.SelfHeal and not attack.Haste then
		local health = model:GetAttribute("Health") or 0
		if health > (model:GetAttribute("MaxHealth") or 1) * 0.9 then
			return false -- a heal only once it is hurt
		end
	end
	return true
end

local function pickAttack(mob: Mob, distance: number, targetPosition: Vector3, now: number): string?
	local phase = phaseOf(mob)
	local order = if phase and phase.Attacks then phase.Attacks else mob.Def.AttackOrder
	for _, key in order do
		if attackReady(mob, key, distance, targetPosition, now) then
			return key
		end
	end
	return nil
end

-- Push away from the other mobs of the run (bodies don't stack), and when another mob is already between this one
-- and the target, a sideways pull so the crowd flows round the target (surrounding it) instead of queueing.
local function crowd(mob: Mob, targetPosition: Vector3?, surround: number): Vector3
	local me = mob.Position
	local push = Vector3.zero
	local toTarget = if targetPosition then flat(targetPosition - me) else nil
	local myDistance = if toTarget then toTarget.Magnitude else 0
	local myDirection = if toTarget and myDistance > 0.01 then toTarget / myDistance else nil
	local blocked = false
	local runSet = if mob.RunId then runs[mob.RunId] else nil
	local function consider(other: Mob)
		if other == mob or other.Dead then
			return
		end
		local offset = flat(me - other.Position)
		local gap = mob.Radius + other.Radius + SEPARATION_GAP
		local d = offset.Magnitude
		if d < gap then
			local away = if d > 0.01 then offset / d else rotateY(Vector3.new(1, 0, 0), rng:NextNumber(0, 360))
			push += away * (gap - d) / gap * 1.5
		end
		if myDirection and targetPosition and d < gap + 6 then
			local theirs = flat(targetPosition - other.Position)
			local theirDistance = theirs.Magnitude
			if theirDistance < myDistance and theirDistance > 0.01 and (theirs / theirDistance):Dot(myDirection) > 0.8 then
				blocked = true
			end
		end
	end
	if runSet then
		for model in runSet do
			local other = mobs[model]
			if other then
				consider(other)
			end
		end
	else
		for _, other in mobs do
			if other.RunId == nil then
				consider(other)
			end
		end
	end
	if blocked and myDirection then
		push += Vector3.new(-myDirection.Z, 0, myDirection.X) * mob.FlankSign * surround
	end
	return push
end

-- The direction to walk this think, by archetype (before wall avoidance), and what to face.
local function steer(mob: Mob, targetPosition: Vector3, distance: number): (Vector3, Vector3)
	local me = mob.Position
	local toTarget = unit(targetPosition - me, mob.Facing)
	local def = mob.Def
	local archetype = def.Archetype
	if archetype == "Kite" then
		local keep = def.KeepRange
		local low, high = keep.Min * mob.Scale, keep.Max * mob.Scale
		local direction
		if distance > high or not lineOfSight(mob, targetPosition) then
			direction = toTarget
		elseif distance < low then
			direction = -toTarget
		else
			-- in its band: drift sideways so it is not a still target
			direction = Vector3.new(-toTarget.Z, 0, toTarget.X) * mob.FlankSign * 0.5
		end
		return direction + crowd(mob, nil, 0), toTarget
	end
	local basic = def.Attacks.Basic
	local stop = (if basic and basic.MaxRange then basic.MaxRange * mob.Scale else 5) * 0.85 + mob.Radius * 0.3
	if mob.Role == "Bulwark" and mob.Guarding and distance > stop then
		-- a bulwark steps between its prey and its pack (the centre of its allies within GuardRange), shield toward the
		-- prey: you have to go round it to reach the casters behind
		local bulwark = Roles.Bulwark
		local sum, count = Vector3.zero, 0
		eachAlly(mob, bulwark.GuardRange, function(other)
			if other.Role ~= "Bulwark" then
				sum += other.Position
				count += 1
			end
		end)
		if count > 0 then
			local centroid = sum / count
			local toPrey = flat(targetPosition - centroid)
			local guardPoint = centroid + unit(toPrey, toTarget) * math.min(9, toPrey.Magnitude * 0.5)
			local offset = flat(guardPoint - me)
			local direction = if offset.Magnitude > 2.5 then offset.Unit else Vector3.zero
			return direction + crowd(mob, nil, 0), toTarget
		end
	end
	local surround = if archetype == "Pack" then 1.2 else 0.6
	local direction = Vector3.zero
	if distance > stop then
		direction = toTarget
	elseif archetype == "Pack" then
		-- in reach: circle a little round the target rather than stand in a line
		direction = Vector3.new(-toTarget.Z, 0, toTarget.X) * mob.FlankSign * 0.35
	end
	direction += crowd(mob, targetPosition, surround)
	local facing = if distance < stop * 2 or direction.Magnitude < 0.05 then toTarget else unit(direction, toTarget)
	return direction, facing
end

-- ------------------------------------------------------------------ pack roles (ONLINE.md "Deeper combat")

local function basicDamageOf(mob: Mob): number
	local basic = mob.Def.Attacks and mob.Def.Attacks.Basic
	return if basic and type(basic.Damage) == "number" then basic.Damage else 20
end

local function setGuard(mob: Mob, on: boolean)
	if (mob.Guarding == true) == on then
		return
	end
	mob.Guarding = on
	guards[mob] = if on then true else nil
	if mob.Model.Parent then
		mob.Model:SetAttribute("Guarding", if on then true else nil)
	end
end

local function blockFx(guard: Mob, from: Vector3)
	local now = os.clock()
	if now < (guard.BlockFxAt or 0) then
		return
	end
	guard.BlockFxAt = now + 0.3
	mobFx(guard, "Role", { Role = "Block", Position = floorPoint(guard, from) })
end

-- Per think: the leader's election and aura, the bulwark's guard, the "Rallied" mark.
local function roleThink(mob: Mob, now: number)
	local buffed = (mob.BuffUntil or 0) > now
	if buffed ~= (mob.RalliedShown == true) then
		mob.RalliedShown = buffed
		mob.Model:SetAttribute("Rallied", if buffed then true else nil)
	end
	local role = mob.Role
	if role == "Bulwark" then
		setGuard(mob, mob.Aggro and not mob.Returning and not disabled(mob.Model))
	elseif role == "Leader" then
		local leader = Roles.Leader
		if not mob.LeaderActive and now >= (mob.LeaderReadyAt or 0) then
			-- the eldest leader in reach leads; the others wait their turn
			local taken = false
			eachAlly(mob, leader.Radius * 1.25, function(other)
				if other.LeaderActive then
					taken = true
				end
			end)
			if not taken then
				leaderSerial += 1
				mob.LeaderActive = true
				mob.LeaderSince = leaderSerial
				mob.Model:SetAttribute("PackLeader", true)
			end
		elseif mob.LeaderActive then
			-- two packs' leaders met (each was elected out of the other's reach): the later one steps down
			local outranked = false
			eachAlly(mob, leader.Radius * 1.25, function(other)
				if other.LeaderActive and (other.LeaderSince or 0) < (mob.LeaderSince or 0) then
					outranked = true
				end
			end)
			if outranked then
				mob.LeaderActive = false
				mob.Model:SetAttribute("PackLeader", nil)
			end
		end
		if mob.LeaderActive and mob.Aggro and not mob.Returning and not disabled(mob.Model) then
			local untilAt = now + THINK * 4
			eachAlly(mob, leader.Radius, function(other)
				other.BuffUntil = math.max(other.BuffUntil or 0, untilAt)
				other.BuffMult = math.max(other.BuffMult or 0, leader.DamageBuff)
			end)
		end
	end
end

-- The leader fell: its pack loses the buff and falters; another leader may step up after Succession seconds.
local function leaderFell(mob: Mob)
	local leader = Roles.Leader
	local now = os.clock()
	eachAlly(mob, leader.Radius * 1.25, function(other)
		other.BuffUntil = 0
		if other.Role == "Leader" then
			other.LeaderReadyAt = now + leader.Succession
		end
		CharacterStateService.Apply(other.Model, Status.Slowed, leader.FalterTime)
	end)
	mobFx(mob, "Role", { Role = "LeaderFell", Radius = leader.Radius })
end

-- DamageFilter (CombatService.DamageFilters, registered in Start): a bulwark's guard (its own front, and the allies in
-- its shadow) and a warded boss's stone shell.
local function roleDamageFilter(target: Model, amount: number, source: Model?, _abilityId: string?): number
	local mob = mobs[target]
	if not mob or mob.Dead or amount <= 0 then
		return amount
	end
	local wardEffect = mob.WardEffect
	if mob.Wards and #mob.Wards > 0 and wardEffect and wardEffect.Effect == "Reduce" then
		amount *= 1 - (wardEffect.Reduce or 0.5)
	end
	if not source or source == target or source:GetAttribute("IsMob") then
		return amount
	end
	local record = CombatService.Get(source)
	if not record then
		return amount
	end
	local bulwark = Roles.Bulwark
	local from = flat(record.Root.Position)
	local me = flat(mob.Position)
	if mob.Guarding then
		local toSource = from - me
		if toSource.Magnitude < 0.5 or toSource.Unit:Dot(mob.Facing) >= math.cos(math.rad(bulwark.FrontAngle / 2)) then
			blockFx(mob, record.Root.Position)
			return amount * (1 - bulwark.SelfReduce)
		end
		return amount
	end
	if next(guards) == nil then
		return amount
	end
	local line = me - from
	local length = line.Magnitude
	if length < 1 then
		return amount
	end
	local direction = line / length
	for guard in guards do
		if guard ~= mob and not guard.Dead and guard.Guarding and guard.RunId == mob.RunId and mobs[guard.Model] == guard then
			local at = flat(guard.Position)
			local along = (at - from):Dot(direction)
			if along > 0 and along < length and length - along <= bulwark.CoverRange
				and distanceToSegment(at, from, me) <= bulwark.CoverWidth + guard.Radius
				and guard.Facing:Dot(-direction) > 0.3
			then
				blockFx(guard, record.Root.Position)
				return amount * (1 - bulwark.CoverReduce)
			end
		end
	end
	return amount
end

-- ------------------------------------------------------------------ boss phase mechanics (Phases[i].Mechanics)

-- `count` floor points round the mob at about `distance`, evenly spread, inside its region and leash, out of safe zones.
local function mechanicSpots(mob: Mob, count: number, distance: number): { Vector3 }
	local list = {}
	local start = rng:NextNumber(0, 360)
	local leash = mob.Leash
	for i = 1, count do
		local point: Vector3? = nil
		for attempt = 0, 4 do
			local d = distance * (1 - attempt * 0.18)
			local p = mob.Position + rotateY(Vector3.new(0, 0, -1), start + (i - 1) * 360 / count + attempt * 23) * d
			if insideRegion(p, mob.Region, 3) and not (mob.SafeZones and inSafeZone(mob, p, 4))
				and (not leash or flat(p - leash.Center).Magnitude <= leash.Radius)
				and lineOfSight(mob, p)
			then
				point = p
				break
			end
		end
		table.insert(list, floorPoint(mob, point or mob.Position))
	end
	return list
end

-- The boss stands and channels for `duration` (uninterruptible: a Transition-like action; Unstoppable).
local function channel(mob: Mob, key: string, duration: number, now: number): Action
	local action: Action = {
		Key = key,
		Attack = { Recover = 0 },
		Phase = "Recover",
		Origin = floorPoint(mob, mob.Position),
		Direction = mob.Facing,
		HitAt = now + duration,
		EndsAt = now + duration,
		Telegraphs = {},
		Transition = true,
	}
	mob.Action = action
	mob.Wanted = Vector3.zero
	CharacterStateService.Apply(mob.Model, Status.Unstoppable, duration)
	setState(mob, "Special", key)
	return action
end

local function spawnLinked(mob: Mob, mobId: string, point: Vector3, extra: { [string]: any }): (Model?, Mob?)
	local opts = {
		Region = mob.Region,
		RunId = mob.RunId,
		HealthMult = mob.Opts.HealthMult,
		DamageMult = mob.Opts.DamageMult,
		Level = mob.Opts.Level,
		World = mob.Opts.World,
		Leash = mob.Opts.Leash,
		SafeZones = mob.Opts.SafeZones,
		OnlineRun = mob.Opts.OnlineRun,
	}
	for key, value in extra do
		opts[key] = value
	end
	local ok, model = pcall(MobService.Spawn, mobId, point, opts)
	if not ok or not model then
		warn("[MobService] mechanic spawn failed:", model)
		return nil, nil
	end
	model:SetAttribute("MobSummoned", true)
	table.insert(mob.Summons, model)
	local child = mobs[model]
	if child then
		child.Summoner = mob
		child.Aggro = true
	end
	return model, child
end

local function tether(model: Model, to: Model, kind: string)
	local value = Instance.new("ObjectValue")
	value.Name = "MobTether"
	value.Value = to
	value:SetAttribute("Kind", kind)
	value.Parent = model
end

local MECHANICS: { [string]: (Mob, any, number) -> () } = {}

MECHANICS.Wards = function(mob, mech, now)
	local points = mechanicSpots(mob, mech.Count or 2, mech.Distance or 16)
	for _, p in points do
		telegraph(mob, mob.RunId, { Shape = "Circle", Position = p, Direction = mob.Facing, Radius = 3.5, Duration = 1.2 })
	end
	mobFx(mob, "Mechanic", { Mechanic = "Wards", Name = mech.Name, Duration = 1.2 })
	task.delay(1.2, function()
		if mob.Dead or not CombatService.IsAlive(mob.Model) or mobs[mob.Model] ~= mob then
			return
		end
		mob.Wards = mob.Wards or {}
		mob.WardEffect = mech
		mob.MendClock = os.clock()
		for _, p in points do
			local ward = spawnLinked(mob, mech.MobId, p, {
				Scale = mech.Scale,
				HealthMult = (mob.Opts.HealthMult or 1) * (mech.HealthMult or 1),
				Anchored = true,
				Passive = mech.Passive == true,
			})
			if ward then
				ward:SetAttribute("Ward", true)
				tether(ward, mob.Model, if mech.Effect == "Mend" then "Mend" else "Ward")
				table.insert(mob.Wards :: { Model }, ward)
			end
		end
		mob.Model:SetAttribute("Warded", #(mob.Wards :: { Model }))
	end)
end

MECHANICS.Sweep = function(mob, mech, now)
	local count = mech.Count or 1
	local warn = mech.Warn or 1.2
	local duration = mech.Duration or 4
	local toward = mob.Facing
	local target = mob.Target
	local record = target and CombatService.Get(target)
	if record then
		toward = unit(record.Root.Position - mob.Position, mob.Facing)
	end
	local center = floorPoint(mob, mob.Position)
	local base = math.atan2(toward.Z, toward.X)
	local angles = {}
	local length = (mech.Length or 30) * attackScale(mob)
	local width = mech.Width or 4
	for i = 1, count do
		local angle = base + (i - 1) * math.pi * 2 / count
		table.insert(angles, angle)
		telegraph(mob, mob.RunId, {
			Shape = "Line", Position = center, Direction = Vector3.new(math.cos(angle), 0, math.sin(angle)),
			Length = length, Width = width, Duration = warn,
		})
	end
	local speed = math.rad(mech.Turn or 120) / duration * (if rng:NextNumber() < 0.5 then -1 else 1)
	table.insert(sweeps, {
		Mob = mob, Center = center, Angles = angles, Speed = speed, StartAt = now + warn, EndsAt = now + warn + duration,
		Length = length, Width = width, Damage = basicDamageOf(mob) * (mech.DamageScale or 0.5) * mob.DamageMult,
		LastHit = {}, Mech = mech,
	})
	mobFx(mob, "Mechanic", {
		Mechanic = "Sweep", Name = mech.Name, Center = center, Angles = angles, Speed = speed, Length = length,
		Width = width, At = serverNow() + warn, Duration = duration,
	})
	channel(mob, "Sweep", warn + duration, now)
end

MECHANICS.Pulses = function(mob, mech, _now)
	local count = mech.Count or 3
	local interval = mech.Interval or 1
	local warn = mech.Warn or 1
	mobFx(mob, "Mechanic", { Mechanic = "Pulses", Name = mech.Name, Duration = (count - 1) * interval + warn })
	for k = 1, count do
		task.delay((k - 1) * interval, function()
			if mob.Dead or mobs[mob.Model] ~= mob or not CombatService.IsAlive(mob.Model) then
				return
			end
			local center = floorPoint(mob, mob.Position)
			local radius = (mech.Radius or 10) * attackScale(mob)
			telegraph(mob, mob.RunId, { Shape = "Circle", Position = center, Direction = mob.Facing, Radius = radius, Duration = warn })
			table.insert(strikes, {
				At = os.clock() + warn, Mob = mob, Position = center, Radius = radius,
				Damage = basicDamageOf(mob) * (mech.DamageScale or 0.8) * mob.DamageMult, Attack = mech, Key = "Pulse",
			})
		end)
	end
end

MECHANICS.Cataclysm = function(mob, mech, now)
	local channelTime = mech.Channel or 4
	local safeRadius = mech.SafeRadius or 6
	local safe = mechanicSpots(mob, mech.SafeCount or 2, mech.SafeDistance or 18)
	local center = floorPoint(mob, mob.Position)
	local radius = (mech.SafeDistance or 18) + safeRadius + 18
	telegraph(mob, mob.RunId, { Shape = "Circle", Position = center, Direction = mob.Facing, Radius = radius, Duration = channelTime })
	for _, p in safe do
		telegraph(mob, mob.RunId, { Shape = "Circle", Position = p, Direction = mob.Facing, Radius = safeRadius, Duration = channelTime }, "Safe")
	end
	local action = channel(mob, "Cataclysm", channelTime + 0.6, now)
	action.HitAt = now + channelTime
	action.Mech = mech
	action.Safe = safe
	action.Origin = center
	mobFx(mob, "Mechanic", {
		Mechanic = "Cataclysm", Name = mech.Name, Duration = channelTime, Safe = safe, SafeRadius = safeRadius, Radius = radius,
	})
end

local function resolveCataclysm(mob: Mob, action: Action)
	local mech = action.Mech
	action.Mech = nil -- once
	local safeRadius = mech.SafeRadius or 6
	local radius = (mech.SafeDistance or 18) + safeRadius + 18
	local center = action.Origin
	for _, target in victims(mob, function(position, hitbox)
		if flat(position - center).Magnitude > radius + hitbox * 0.5 then
			return false
		end
		for _, spot in action.Safe or {} do
			if flat(position - spot).Magnitude <= safeRadius + hitbox * 0.5 then
				return false
			end
		end
		return true
	end) do
		local maxHealth = target:GetAttribute("MaxHealth") or 100
		CombatService.ApplyDamage({
			Target = target,
			Amount = maxHealth * (mech.DamagePct or 0.4),
			Source = if CombatService.IsAlive(mob.Model) then mob.Model else nil,
			AbilityId = "MobCataclysm",
			DamageType = CombatTypes.DamageType.Magic,
		})
		if mech.Freeze and CombatService.IsAlive(target) then
			CombatService.ApplyStatus(mob.Model, target, Status.Frozen, mech.Freeze)
		end
	end
	mobFx(mob, "Mechanic", { Mechanic = "CataclysmHit", Name = mech.Name, Position = center, Radius = radius })
end

MECHANICS.Feeders = function(mob, mech, _now)
	local points = mechanicSpots(mob, mech.Count or 3, mech.Distance or 26)
	for _, p in points do
		telegraph(mob, mob.RunId, { Shape = "Circle", Position = p, Direction = mob.Facing, Radius = 3, Duration = 1 })
	end
	mobFx(mob, "Mechanic", { Mechanic = "Feeders", Name = mech.Name, Duration = 1 })
	task.delay(1, function()
		if mob.Dead or not CombatService.IsAlive(mob.Model) or mobs[mob.Model] ~= mob then
			return
		end
		for _, p in points do
			local model, child = spawnLinked(mob, mech.MobId, p, { Feeder = mob, FeedMech = mech })
			if model and child then
				tether(model, mob.Model, "Feed")
			end
		end
	end)
end

-- Arms the current phase's mechanics: repeating ones after their Delay, one-shots right away (after `lead`).
local function armMechanics(mob: Mob, now: number, lead: number)
	local phase = phaseOf(mob)
	local list = phase and phase.Mechanics
	if not list then
		mob.MechNext = nil
		return
	end
	local nextAt = {}
	for i, mech in list do
		nextAt[i] = now + lead + (if mech.Every then (mech.Delay or 3) else 0.2)
	end
	mob.MechNext = nextAt
end

local function runMechanics(mob: Mob, now: number, hasTarget: boolean)
	local phase = phaseOf(mob)
	local list = phase and phase.Mechanics
	local nextAt = mob.MechNext
	if not list or not nextAt or not hasTarget then
		return
	end
	for i, mech in list do
		local at = nextAt[i]
		if at and now >= at then
			local channels = mech.Kind == "Sweep" or mech.Kind == "Cataclysm"
			if channels and (mob.Action or disabled(mob.Model)) then
				continue -- after the current attack
			end
			local run = MECHANICS[mech.Kind]
			if run then
				local ok, err = pcall(run, mob, mech, now)
				if not ok then
					warn(`[MobService] {mob.Id} mechanic {mech.Kind}: {err}`)
				end
			end
			nextAt[i] = if mech.Every then now + mech.Every * cooldownMult(mob) else nil
			if channels then
				return -- one channel at a time
			end
		end
	end
end

-- A boss's wards: prune the broken ones (and say so), mend it while "Mend" wards stand.
local function wardThink(mob: Mob, now: number)
	local wards = mob.Wards
	if not wards then
		return
	end
	for i = #wards, 1, -1 do
		local ward = wards[i]
		if not ward.Parent or not CombatService.IsAlive(ward) then
			table.remove(wards, i)
			local root = ward.PrimaryPart
			mobFx(mob, "Role", { Role = "WardBroken", Position = if root then floorPoint(mob, root.Position) else nil })
		end
	end
	local effect = mob.WardEffect
	if #wards == 0 then
		mob.Wards = nil
		mob.WardEffect = nil
		mob.Model:SetAttribute("Warded", nil)
		return
	end
	mob.Model:SetAttribute("Warded", #wards)
	if effect and effect.Effect == "Mend" then
		local last = mob.MendClock or now
		mob.MendClock = now
		local model = mob.Model
		local maxHealth = model:GetAttribute("MaxHealth") or 0
		if (model:GetAttribute("Health") or 0) < maxHealth then
			CombatService.Heal(model, model, maxHealth * (effect.MendPct or 0.01) * math.clamp(now - last, 0, 1))
		end
	end
end

-- A boss's offering walks to it, ignoring everyone; next to it, it kneels (a telegraphed burst) and is consumed.
local function feederThink(mob: Mob, now: number): boolean
	local boss = mob.Feeder
	if not boss then
		return false
	end
	if boss.Dead or not CombatService.IsAlive(boss.Model) then
		mob.Feeder = nil -- its god is dead: an ordinary imp now
		return false
	end
	local mech = mob.Opts.FeedMech or {}
	if mob.FeedAt then
		mob.Wanted = Vector3.zero
		if now >= mob.FeedAt then
			local center = floorPoint(boss, boss.Position)
			local radius = mech.Radius or 8
			for _, target in victims(boss, function(position, hitbox)
				return flat(position - center).Magnitude <= radius + hitbox * 0.5
			end) do
				strike(boss, target, basicDamageOf(boss) * (mech.DamageScale or 1) * boss.DamageMult, mech, "Offering", nil, nil)
			end
			local model = boss.Model
			CombatService.Heal(model, model, (model:GetAttribute("MaxHealth") or 0) * (mech.HealPct or 0.05))
			mobFx(boss, "Mechanic", { Mechanic = "Offering", Position = center, Radius = radius })
			MobService.Despawn(mob.Model)
		end
		return true
	end
	local offset = flat(boss.Position - mob.Position)
	if offset.Magnitude <= boss.Radius + mob.Radius + 4 then
		mob.FeedAt = now + 0.9
		mob.Wanted = Vector3.zero
		setState(mob, "Special", "Basic")
		telegraph(boss, boss.RunId, {
			Shape = "Circle", Position = floorPoint(boss, boss.Position), Direction = boss.Facing,
			Radius = mech.Radius or 8, Duration = 0.9,
		})
		return true
	end
	mob.Wanted = avoid(mob, offset.Unit)
	mob.WantedSpeed = 1
	mob.WantFacing = mob.Wanted
	return true
end

local function tickStrikes(now: number)
	for i = #strikes, 1, -1 do
		local item = strikes[i]
		if now >= item.At then
			table.remove(strikes, i)
			local mob = item.Mob
			if mobs[mob.Model] == mob and not mob.Dead then
				local center, radius = item.Position, item.Radius
				for _, target in victims(mob, function(position, hitbox)
					return flat(position - center).Magnitude <= radius + hitbox * 0.5
				end) do
					strike(mob, target, item.Damage, item.Attack, item.Key, nil, nil)
				end
				mobFx(mob, "Mechanic", { Mechanic = "PulseHit", Name = item.Attack and item.Attack.Name, Position = center, Radius = radius })
			end
		end
	end
end

local function tickSweeps(now: number)
	for i = #sweeps, 1, -1 do
		local sweep = sweeps[i]
		local mob = sweep.Mob
		if now >= sweep.EndsAt or mob.Dead or mobs[mob.Model] ~= mob then
			table.remove(sweeps, i)
			if now < sweep.EndsAt then
				mobFx(mob, "Mechanic", { Mechanic = "SweepEnd" })
			end
		elseif now >= sweep.StartAt then
			local turned = sweep.Speed * (now - sweep.StartAt)
			local half = sweep.Width * 0.5
			for _, angle in sweep.Angles do
				local a = angle + turned
				local tip = sweep.Center + Vector3.new(math.cos(a), 0, math.sin(a)) * sweep.Length
				for _, target in victims(mob, function(position, hitbox)
					return distanceToSegment(position, sweep.Center, tip) <= half + hitbox * 0.5
				end) do
					if now >= (sweep.LastHit[target] or 0) + 0.5 then
						sweep.LastHit[target] = now
						strike(mob, target, sweep.Damage, sweep.Mech, "Sweep", nil, nil)
					end
				end
			end
		end
	end
end

-- ------------------------------------------------------------------ affixes, phases

local function raiseShield(mob: Mob)
	local affix = mob.Affix
	local maxHealth = mob.Model:GetAttribute("MaxHealth") or 0
	mob.ShieldLayer = CombatService.AddShield(mob.Model, maxHealth * affix.ShieldPct, 1e6, mob.Model)
	mob.ShieldRebuildAt = nil
	CharacterStateService.Apply(mob.Model, Status.Unstoppable, 1e6)
	mobFx(mob, "Affix", { Affix = mob.Elite, Attack = "ShieldUp" })
end

local function dropPool(mob: Mob, at: Vector3)
	local affix = mob.Affix
	local position = floorPoint(mob, at)
	table.insert(pools, {
		RunId = mob.RunId,
		Owner = mob.Model,
		Position = position,
		Radius = affix.PoolRadius * mob.Scale * 0.8,
		EndsAt = os.clock() + affix.PoolLife,
		NextTick = os.clock() + affix.PoolTick,
		Damage = affix.PoolDamage * mob.DamageMult,
		Tick = affix.PoolTick,
	})
	mobFx(mob, "Affix", {
		Affix = mob.Elite,
		Attack = "MoltenPool",
		Position = position,
		Radius = affix.PoolRadius * mob.Scale * 0.8,
		Duration = affix.PoolLife,
	})
end

local function tickAffix(mob: Mob, now: number)
	local affix = mob.Affix
	if not affix then
		return
	end
	local model = mob.Model
	local elite = mob.Elite
	if elite == "Shielded" then
		local layer = mob.ShieldLayer
		if layer and (layer.Amount <= 0.5 or (model:GetAttribute("Shield") or 0) <= 0.5) then
			mob.ShieldLayer = nil
			mob.ShieldRebuildAt = now + affix.Rebuild
			CharacterStateService.Remove(model, Status.Unstoppable)
			mobFx(mob, "Affix", { Affix = elite, Attack = "ShieldBroken" })
		elseif not layer and mob.ShieldRebuildAt and now >= mob.ShieldRebuildAt then
			raiseShield(mob)
		end
	elseif elite == "Hasted" then
		-- the haste aura: other mobs of the run nearby move faster (refreshed every think)
		local runSet = if mob.RunId then runs[mob.RunId] else nil
		for other in runSet or {} do
			local otherMob = mobs[other]
			if otherMob and otherMob ~= mob and not otherMob.Dead and otherMob.Elite ~= "Hasted"
				and flat(otherMob.Position - mob.Position).Magnitude <= affix.AuraRadius * mob.Scale
			then
				CharacterStateService.BeginHaste(other, THINK * 2.5, affix.AuraSpeed)
			end
		end
	elseif elite == "Molten" then
		local from = mob.TrailFrom or mob.Position
		if flat(mob.Position - from).Magnitude >= affix.TrailStep * mob.Scale * 0.7 then
			mob.TrailFrom = mob.Position
			dropPool(mob, from)
		elseif not mob.TrailFrom then
			mob.TrailFrom = mob.Position
		end
	end
end

local function tickPools(now: number)
	for i = #pools, 1, -1 do
		local pool = pools[i]
		if now >= pool.EndsAt then
			table.remove(pools, i)
		elseif now >= pool.NextTick then
			pool.NextTick = now + pool.Tick
			local source = if pool.Owner and CombatService.IsAlive(pool.Owner) then pool.Owner else nil
			for model, record in CombatService.GetCombatants() do
				if record.Alive and record.TeamId ~= MOB_TEAM and model:GetAttribute("Objective") ~= true
					and flat(record.Root.Position - pool.Position).Magnitude <= pool.Radius + Config.Combat.HitboxRadius * 0.5
				then
					CombatService.ApplyDamage({
						Target = model,
						Amount = pool.Damage,
						Source = source,
						AbilityId = "MobMoltenPool",
						DamageType = CombatTypes.DamageType.Magic,
					})
				end
			end
		end
	end
end

-- Boss phases: the next phase starts once health falls to the current phase's Until; its Transition is an
-- invulnerable roar (any attack in progress is dropped) and its new attacks come off cooldown right after.
local function checkPhase(mob: Mob, now: number)
	local phases = mob.Def.Phases
	if not phases or mob.PhaseIndex >= #phases then
		return
	end
	local model = mob.Model
	local fraction = (model:GetAttribute("Health") or 0) / math.max(model:GetAttribute("MaxHealth") or 1, 1)
	if fraction > phases[mob.PhaseIndex].Until then
		return
	end
	if mob.Action and not mob.Action.Transition then
		interrupt(mob)
	end
	mob.PhaseIndex += 1
	local phase = phases[mob.PhaseIndex]
	model:SetAttribute("BossPhase", mob.PhaseIndex)
	if phase.SpeedMult then
		CharacterStateService.SetBaseMoveSpeed(model, mob.Def.Speed * phase.SpeedMult / Config.Movement.SpeedScale)
	end
	local transition = phase.Transition
	local duration = if transition then transition.Duration else 0
	if duration > 0 then
		CharacterStateService.Apply(model, Status.Invulnerable, duration)
		CharacterStateService.Apply(model, Status.Unstoppable, duration)
		mob.Action = {
			Key = transition.Attack or "Roar",
			Attack = { Recover = 0 },
			Phase = "Recover",
			Origin = floorPoint(mob, mob.Position),
			Direction = mob.Facing,
			HitAt = now,
			EndsAt = now + duration,
			Telegraphs = {},
			Transition = true,
		}
		mob.Wanted = Vector3.zero
		setState(mob, "Special", transition.Attack or "Roar")
	end
	for _, key in phase.Attacks or {} do
		mob.Cooldowns[key] = math.min(mob.Cooldowns[key] or 0, now + duration + 0.4)
	end
	armMechanics(mob, now, duration)
	mobFx(mob, "Special", { Attack = if transition then transition.Attack else "Phase", Phase = mob.PhaseIndex })
end

-- ------------------------------------------------------------------ leash (Pantheon Online world mobs)

local function healFraction(mob: Mob, fraction: number)
	local model = mob.Model
	local maxHealth = model:GetAttribute("MaxHealth") or 0
	if (model:GetAttribute("Health") or 0) < maxHealth then
		CombatService.Heal(model, model, maxHealth * fraction)
	end
end

-- Pulled past its leash (or left with nobody to fight far from home): it drops the fight and its threat and walks
-- home, untouchable until it gets there.
local function beginReturn(mob: Mob, now: number)
	local action = mob.Action
	if action then
		for _, id in action.Telegraphs do
			cancelTelegraph(mob.RunId, id)
		end
		endAction(mob)
	end
	mob.Returning = true
	mob.ReturnUntil = now + RETURN_TIMEOUT
	mob.Aggro = false
	mob.Target = nil
	table.clear(mob.Threat)
	CharacterStateService.Apply(mob.Model, Status.Invulnerable, RETURN_TIMEOUT + 1)
end

local function endReturn(mob: Mob)
	mob.Returning = false
	mob.Wanted = Vector3.zero
	CharacterStateService.Remove(mob.Model, Status.Invulnerable)
	healFraction(mob, 1)
	if mob.Boss and mob.PhaseIndex > 1 then
		-- a reset boss starts over: phase 1, its wards and summons gone, its mechanics re-armed
		local model = mob.Model
		mob.PhaseIndex = 1
		model:SetAttribute("BossPhase", 1)
		CharacterStateService.SetBaseMoveSpeed(model, mob.Def.Speed / Config.Movement.SpeedScale)
		for _, summoned in mob.Summons do
			if summoned.Parent then
				MobService.Despawn(summoned)
			end
		end
		table.clear(mob.Summons)
		mob.Wards = nil
		mob.WardEffect = nil
		model:SetAttribute("Warded", nil)
		armMechanics(mob, os.clock(), 0)
	end
end

-- The leash part of a world mob's think: true when it took the think over (walking home, or starting to).
local function leashThink(mob: Mob, now: number): boolean
	local leash = mob.Leash
	if not leash then
		return false
	end
	if mob.Returning then
		local toHome = flat(mob.Home - mob.Position)
		if toHome.Magnitude <= 3 then
			endReturn(mob)
		elseif now >= mob.ReturnUntil then
			mob.Position = Vector3.new(mob.Home.X, mob.RootY, mob.Home.Z) -- stuck on the way: home it goes
			endReturn(mob)
		else
			mob.Wanted = avoid(mob, toHome.Unit)
			mob.WantedSpeed = 1
			mob.WantFacing = mob.Wanted
		end
		return true
	end
	local transition = mob.Action and mob.Action.Transition
	local slack = LEASH_SLACK + (if now - mob.HurtAt < LEASH_HURT_GRACE then LEASH_HURT_EXTRA else 0)
	if not transition and flat(mob.Position - leash.Center).Magnitude > leash.Radius + slack then
		beginReturn(mob, now)
		return true
	end
	return false
end

local function think(mob: Mob, now: number)
	local model = mob.Model
	if now < mob.ActiveAt then
		return
	end
	if mob.State == "Spawn" then
		setState(mob, "Idle")
	end
	for other, threat in mob.Threat do
		local decayed = threat * THREAT_DECAY
		mob.Threat[other] = if decayed > 1 and CombatService.IsAlive(other) then decayed else nil
	end
	if mob.Boss then
		checkPhase(mob, now)
	end
	tickAffix(mob, now)
	roleThink(mob, now)
	if mob.Wards then
		wardThink(mob, now)
	end
	if mob.Feeder and not mob.Action and feederThink(mob, now) then
		return -- a boss's offering walking to it (ignores everyone)
	end
	if mob.Leash and leashThink(mob, now) then
		return
	end
	local previous = mob.Target
	local target, targetPosition, distance = chooseTarget(mob)
	mob.Target = target
	if mob.Boss and not mob.Returning then
		runMechanics(mob, now, target ~= nil)
	end
	if not target and previous and previous ~= target and hasAny(previous, UNSEEN) and CombatService.IsAlive(previous) then
		-- its target vanished (Phase Shift, invisibility, burrowing): it doesn't give up, it hunts around the spot
		-- where they disappeared until they show themselves again (or SEARCH_TIME runs out)
		local record = CombatService.Get(previous)
		mob.SearchSpot = if record then record.Root.Position else mob.Position
		mob.SearchUntil = now + SEARCH_TIME
		mob.RoamUntil = 0
	end
	if mob.Action then
		return
	end
	if disabled(model) then
		mob.Wanted = Vector3.zero
		return
	end
	if not target and mob.SearchSpot and now < (mob.SearchUntil or 0) then
		-- searching: wander about the vanishing spot, quicker than a calm roam, still angry (no reset, no healing)
		if now >= mob.RoamUntil then
			mob.RoamUntil = now + rng:NextNumber(0.5, 1.1)
			local toSpot = flat(mob.SearchSpot - mob.Position)
			local heading = if toSpot.Magnitude > 7 then toSpot.Unit else rotateY(Vector3.new(0, 0, -1), rng:NextNumber(0, 360))
			mob.Wanted = avoid(mob, heading)
			mob.WantFacing = mob.Wanted
			mob.WantedSpeed = SEARCH_SPEED
		end
		return
	end
	mob.SearchSpot = nil
	if not target or not targetPosition or not distance then
		local marching = mob.Opts.March == true -- a world event's raider (WorldEventService): Home is its goal
		if mob.Leash then
			-- a world mob with nobody (reachable) to fight: far from home it goes back, else it calms down and mends
			if mob.Aggro and not marching and flat(mob.Home - mob.Position).Magnitude > 10 then
				beginReturn(mob, now)
				return
			end
			mob.Aggro = false
			table.clear(mob.Threat)
			if now - mob.HurtAt >= IDLE_QUIET then
				healFraction(mob, IDLE_REGEN)
			end
		end
		if marching and flat(mob.Home - mob.Position).Magnitude > 12 then
			-- nothing to fight: press on toward the goal (a gate, a caravan, a lantern), vulnerable all the way
			mob.Wanted = avoid(mob, flat(mob.Home - mob.Position).Unit)
			mob.WantFacing = mob.Wanted
			mob.WantedSpeed = MARCH_SPEED
			return
		end
		if mob.Anchored then
			mob.Wanted = Vector3.zero
			return
		end
		-- nothing to fight: wander a little round home
		if now >= mob.RoamUntil then
			mob.RoamUntil = now + rng:NextNumber(1.5, 3.5)
			if rng:NextNumber() < 0.5 then
				mob.Wanted = Vector3.zero
			else
				local toHome = flat(mob.Home - mob.Position)
				local heading = if toHome.Magnitude > 12 then toHome.Unit else rotateY(Vector3.new(0, 0, -1), rng:NextNumber(0, 360))
				mob.Wanted = avoid(mob, heading)
				mob.WantFacing = mob.Wanted
			end
			mob.WantedSpeed = ROAM_SPEED
		end
		return
	end
	mob.Aggro = true
	local key = if mob.Passive then nil else pickAttack(mob, distance, targetPosition, now)
	if key then
		startAttack(mob, key, target, targetPosition, now)
		return
	end
	if mob.Anchored then
		-- a ward holds its spot, turning to face its prey
		mob.Wanted = Vector3.zero
		mob.WantFacing = unit(targetPosition - mob.Position, mob.Facing)
		return
	end
	local direction, facing = steer(mob, targetPosition, distance)
	mob.Wanted = avoid(mob, direction)
	mob.WantedSpeed = math.clamp(direction.Magnitude, 0, 1)
	mob.WantFacing = facing
end

-- ------------------------------------------------------------------ per frame

local function stepMob(mob: Mob, dt: number, now: number)
	local model = mob.Model
	local root = mob.Root
	if model:GetAttribute("DebugHold") then
		return -- test tooling (Studio photo lineups): no AI, no movement; the body keeps idling where it was placed
	end
	-- only this service writes the root, so a difference means the engine moved it (a teleport or swap): adopt it
	local actual = root.Position
	if (actual - mob.Position).Magnitude > 0.05 then
		mob.Position = Vector3.new(actual.X, mob.RootY, actual.Z)
	end
	local before = mob.Position
	local isDisabled = disabled(model)

	-- forced movement: ForcedMovementService's mover can't move an anchored root, so follow it here
	local mover = root:FindFirstChild("KnockbackVelocity")
	local pushed = false
	if mover and mover:IsA("LinearVelocity") and not mob.Anchored then
		local velocity = mover.PlaneVelocity
		mob.Position = slide(mob, mob.Position, Vector3.new(velocity.X, 0, velocity.Y) * dt)
		pushed = true
	end

	local action = mob.Action
	if action then
		if action.Transition then
			if action.Mech and now >= action.HitAt then
				resolveCataclysm(mob, action)
			end
			if now >= action.EndsAt then
				endAction(mob)
			end
		elseif action.Phase == "Windup" then
			if isDisabled or flat(mob.Position - action.Origin).Magnitude > PUSH_CANCEL then
				interrupt(mob)
			elseif now >= action.HitAt then
				resolve(mob, action, now)
			end
		elseif action.Phase == "Dash" then
			if isDisabled or pushed then
				recover(mob, action, now)
			else
				stepDash(mob, action, dt, now)
			end
		elseif action.Phase == "Sequence" then
			stepSequence(mob, action, now)
		elseif action.Phase == "Recover" then
			if now >= action.EndsAt then
				endAction(mob)
			end
		end
	end

	if now >= mob.NextThink then
		mob.NextThink = now + THINK * rng:NextNumber(0.75, 1.25)
		think(mob, now)
	end

	if not mob.Action and not pushed and not isDisabled and now >= mob.ActiveAt then
		local speed = model:GetAttribute("MoveSpeed") or 0
		if mob.Wanted.Magnitude > 0.01 and speed > 0 and mob.WantedSpeed > 0.05 then
			mob.Position = slide(mob, mob.Position, mob.Wanted * speed * mob.WantedSpeed * dt)
		end
		local moving = flat(mob.Position - before).Magnitude > speed * dt * 0.2 and speed > 0
		setState(mob, if moving then "Move" else "Idle")
	elseif isDisabled and not mob.Action and mob.State == "Move" then
		setState(mob, "Idle")
	end

	-- turning (frozen in place while disabled)
	if not isDisabled then
		local want = mob.WantFacing
		if mob.Action and mob.Action.Phase ~= "Recover" then
			want = mob.Action.Face or mob.Action.Direction
		end
		local turned = mob.Facing:Lerp(want, math.min(1, dt * TURN_RATE))
		mob.Facing = unit(turned, mob.Facing)
	end

	local position = mob.Position
	local look = position + mob.Facing
	local frame = CFrame.lookAt(position, Vector3.new(look.X, position.Y, look.Z))
	if (root.Position - position).Magnitude > 1e-3 or root.CFrame.LookVector:Dot(mob.Facing) < 0.9999 then
		root.CFrame = frame
	end
end

local frameList: { Mob } = {}

local function step(dt: number)
	local now = os.clock()
	-- a snapshot: a mob's step can spawn mobs (summons, or TrialService answering MobService.Died with a new wave)
	table.clear(frameList)
	for model, mob in mobs do
		if not model.Parent then
			mobs[model] = nil
		elseif not mob.Dead then
			table.insert(frameList, mob)
		end
	end
	for _, mob in frameList do
		if mob.Dead or mobs[mob.Model] ~= mob then
			continue
		end
		local ok, err = pcall(stepMob, mob, dt, now)
		if not ok then
			warn(`[MobService] {mob.Id}: {err}`)
			mob.NextThink = now + 1
		end
	end
	if #pools > 0 then
		tickPools(now)
	end
	if #strikes > 0 then
		tickStrikes(now)
	end
	if #sweeps > 0 then
		tickSweeps(now)
	end
end

-- ------------------------------------------------------------------ deaths

local function heal(mob: Mob, fraction: number)
	local maxHealth = mob.Model:GetAttribute("MaxHealth") or 0
	CombatService.Heal(mob.Model, mob.Model, maxHealth * fraction)
end

local function moltenEruption(mob: Mob)
	local affix = mob.Affix
	local runId = mob.RunId
	local origin = floorPoint(mob, mob.Position)
	local radius = affix.DeathRadius * mob.Scale * 0.7
	local amount = affix.DeathDamage * mob.DamageMult
	telegraph(mob, runId, { Shape = "Circle", Position = origin, Direction = mob.Facing, Radius = radius, Duration = affix.DeathWindup })
	task.delay(affix.DeathWindup, function()
		mobFx(mob, "Affix", { Affix = mob.Elite, Attack = "MoltenEruption", Position = origin, Radius = radius })
		for model, record in CombatService.GetCombatants() do
			if record.Alive and record.TeamId ~= MOB_TEAM and model:GetAttribute("Objective") ~= true
				and flat(record.Root.Position - origin).Magnitude <= radius + Config.Combat.HitboxRadius * 0.5
			then
				-- its source is dead (CombatService ignores a dead source's damage), so the eruption is environmental
				CombatService.ApplyDamage({ Target = model, Amount = amount, AbilityId = "MobMoltenEruption" })
			end
		end
	end)
end

local function rollObols(mob: Mob): number
	local range = mob.Def.Obols
	if not range then
		return 0
	end
	local amount = rng:NextInteger(range[1], range[2])
	if mob.Elite then
		amount = math.round(amount * Mobs.Elite.ObolMult)
	end
	if mob.Model:GetAttribute("MobSummoned") then
		amount = 0 -- a boss's summons pay nothing (they would farm)
	end
	return amount
end

local function despawnModel(model: Model)
	local mob = mobs[model]
	mobs[model] = nil
	if mob and mob.RunId and runs[mob.RunId] then
		runs[mob.RunId][model] = nil
	end
	ProjectileService.CancelOwnedBy(model)
	if model.Parent then
		model:Destroy()
	end
end

local function onDied(victim: Model, killer: Model?)
	local mob = mobs[victim]
	if mob then
		if mob.Dead then
			return
		end
		mob.Dead = true
		local action = mob.Action
		if action then
			for _, id in action.Telegraphs do
				cancelTelegraph(mob.RunId, id)
			end
			mob.Action = nil
		end
		setState(mob, "Death")
		mobFx(mob, "Death", { Target = killer })
		setGuard(mob, false)
		if mob.LeaderActive then
			mob.LeaderActive = false
			leaderFell(mob)
		end
		victim:SetAttribute("Obols", rollObols(mob))
		if mob.Elite == "Molten" then
			moltenEruption(mob)
		end
		if mob.Boss then
			-- the warden's summons crumble with it
			for _, summoned in mob.Summons do
				if CombatService.IsAlive(summoned) then
					CombatService.Kill(summoned, nil)
				end
			end
		end
		-- the pack feeds: Vampiric elites and devourers nearby heal
		local runSet = if mob.RunId then runs[mob.RunId] else nil
		for other in runSet or {} do
			local otherMob = mobs[other]
			if otherMob and otherMob ~= mob and not otherMob.Dead and CombatService.IsAlive(other) then
				local d = flat(otherMob.Position - mob.Position).Magnitude
				local affix = otherMob.Affix
				if affix and affix.DeathHealPct and d <= affix.DeathHealRadius * otherMob.Scale then
					heal(otherMob, affix.DeathHealPct)
					mobFx(otherMob, "Affix", { Affix = otherMob.Elite, Attack = "Lifesteal", Target = victim })
				end
				local devour = otherMob.Def.Devour
				if devour and d <= devour.Radius * otherMob.Scale and os.clock() >= otherMob.DevourReadyAt then
					otherMob.DevourReadyAt = os.clock() + devour.Cooldown
					heal(otherMob, devour.HealPct)
					mobFx(otherMob, "Special", { Attack = "Devour", Target = victim })
				end
			end
		end
		MobService.Died:Fire(victim, killer, mob.Id, mob.RunId)
		task.delay(Mobs.DeathLinger, function()
			if mobs[victim] == mob then
				despawnModel(victim)
			end
		end)
		return
	end
end

local function onDamaged(target: Model, amount: number, source: Model?)
	local mob = mobs[target]
	if not mob or mob.Dead or not source or source == target or amount <= 0 then
		return
	end
	if source:GetAttribute("IsMob") then
		return
	end
	mob.Threat[source] = (mob.Threat[source] or 0) + amount
	mob.HurtAt = os.clock()
	local action = mob.Action
	if action and action.Phase == "Windup" and action.Attack.Kind == "Mend" then
		-- a mender's channel breaks under enough punishment (InterruptPct of its health)
		action.Taken = (action.Taken or 0) + amount
		if action.Taken >= (action.Attack.InterruptPct or 0.12) * (target:GetAttribute("MaxHealth") or 1) then
			interrupt(mob)
		end
	end
	if not mob.Aggro then
		mob.Aggro = true
		-- one hit wakes the room: the mobs of this run near it join in
		local runSet = if mob.RunId then runs[mob.RunId] else nil
		for other in runSet or {} do
			local otherMob = mobs[other]
			if otherMob and flat(otherMob.Position - mob.Position).Magnitude <= ALERT_RADIUS then
				otherMob.Aggro = true
			end
		end
		if mob.World then
			-- a world camp wakes together: the world mobs near it join in (they still only chase inside their leash)
			for _, otherMob in mobs do
				if otherMob.World and not otherMob.Returning and not otherMob.Dead
					and flat(otherMob.Position - mob.Position).Magnitude <= ALERT_RADIUS
				then
					otherMob.Aggro = true
				end
			end
		end
	end
end

-- ------------------------------------------------------------------ API

function MobService.Spawn(mobId: string, position: Vector3, opts: { [string]: any }?): Model
	MobService.Start()
	local def = Mobs.Defs[mobId]
	assert(def, `Unknown mob {mobId}`)
	local options = opts or {}
	local region = options.Region or Config.Arena
	local elite = options.Elite
	local affix = if elite then Mobs.Affixes[elite] else nil
	if elite and not affix then
		warn(`[MobService] unknown elite affix {elite}; spawning {mobId} without one`)
		elite = nil
	end
	local scale = options.Scale or (if affix then Mobs.Elite.Scale else 1)
	local healthMult = (options.HealthMult or 1) * (if affix then Mobs.Elite.HealthMult else 1)
	local damageMult = (options.DamageMult or 1) * (if affix then Mobs.Elite.DamageMult else 1)
	local boss = options.Boss == true or def.Boss == true
	local radius = def.Radius * scale
	local height = def.Height * scale
	local floorY = region.FloorY or Config.Arena.FloorY
	local rootY = floorY + height / 2

	local model = Instance.new("Model")
	model.Name = def.Name
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(radius * 2, height, radius * 2)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanTouch = false
	root.CanQuery = false
	root.CastShadow = false
	local at = Vector3.new(position.X, rootY, position.Z)
	local facing = unit(regionCenter(region) - at)
	root.CFrame = CFrame.lookAt(at, at + facing)
	root.Parent = model
	model.PrimaryPart = root
	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.EvaluateStateMachine = false -- an anchored marker: no state machine to run (dozens of mobs)
	humanoid.Parent = model

	model:SetAttribute("IsMob", true)
	model:SetAttribute("MobId", mobId)
	model:SetAttribute("Elite", elite)
	model:SetAttribute("Boss", if boss then true else nil)
	model:SetAttribute("RunId", options.RunId)
	model:SetAttribute("MobScale", scale)
	if options.Level ~= nil then
		model:SetAttribute("MobLevel", options.Level)
	end
	if options.World then
		model:SetAttribute("World", true)
	end
	if options.OnlineRun then
		model:SetAttribute("OnlineRun", true) -- a Pantheon Online dungeon run's mob (TrialService.StartOnlineRun)
	end
	if def.BodyOf then
		-- a mob drawn with another mob's body (the Golem Warden is a big golem): MobBody reads BodyOf / BodyScale
		model:SetAttribute("BodyOf", def.BodyOf)
		model:SetAttribute("BodyScale", def.BodyScale)
	end
	if radius > Config.Combat.HitboxRadius then
		model:SetAttribute("HitboxRadius", radius)
	end
	if def.Phases then
		model:SetAttribute("BossPhase", 1)
	end
	-- (bot pass 2026-12-19) an anchored ward takes no pack role: the Sunken Warden's golem wardstones were Bulwarks,
	-- guarding themselves (-60%) and covering the boss (-45%, on top of its own -60% shell), so it could not be killed
	if type(def.PackRole) == "string" and not options.Anchored then
		model:SetAttribute("PackRole", def.PackRole) -- MobPlates / MobRoleFx: the role glyph
	end
	if options.Anchored then
		model:SetAttribute("Anchored", true)
	end
	model.Parent = getFolder()

	CombatService.Register(model, {
		TeamId = MOB_TEAM,
		ChampionId = mobId,
		MaxHealth = math.max(math.round(def.Health * healthMult), 1),
		Wounds = false,
	})
	-- MoveSpeed (the attribute) = def.Speed before statuses: CharacterStateService multiplies the base by SpeedScale
	CharacterStateService.SetBaseMoveSpeed(model, def.Speed / Config.Movement.SpeedScale)

	local now = os.clock()
	local mob: Mob = {
		Model = model,
		Root = root,
		Id = mobId,
		Def = def,
		RunId = options.RunId,
		Region = region,
		Opts = options,
		Scale = scale,
		DamageMult = damageMult,
		Elite = elite,
		Affix = affix,
		Boss = boss,
		Radius = radius,
		FloorY = floorY,
		RootY = rootY,
		Position = at,
		Facing = facing,
		WantFacing = facing,
		Wanted = Vector3.zero,
		WantedSpeed = 1,
		Target = nil,
		Aggro = false,
		Threat = {},
		NextThink = now + Mobs.SpawnTime + rng:NextNumber(0, THINK),
		Cooldowns = {},
		Action = nil,
		ActiveAt = now + Mobs.SpawnTime,
		FlankSign = if rng:NextNumber() < 0.5 then -1 else 1,
		Dead = false,
		State = nil,
		StateAttack = nil,
		PhaseIndex = 1,
		Summons = {},
		Summoner = nil,
		ShieldLayer = nil,
		ShieldRebuildAt = nil,
		TrailFrom = nil,
		DevourReadyAt = 0,
		RoamUntil = 0,
		Home = at,
		Leash = if type(options.Leash) == "table" and typeof(options.Leash.Center) == "Vector3" and type(options.Leash.Radius) == "number"
			then { Center = options.Leash.Center, Radius = options.Leash.Radius }
			else nil,
		SafeZones = if type(options.SafeZones) == "table" and #options.SafeZones > 0 then options.SafeZones else nil,
		World = options.World == true,
		Returning = false,
		ReturnUntil = 0,
		HurtAt = 0,
		Role = if type(def.PackRole) == "string" and not options.Anchored then def.PackRole else nil,
		Anchored = options.Anchored == true,
		Passive = options.Passive == true,
		Feeder = if type(options.Feeder) == "table" then options.Feeder else nil,
	}
	-- specials start partly on cooldown so a fresh wave does not open with every special at once
	for key, attack in def.Attacks do
		if key ~= "Basic" then
			mob.Cooldowns[key] = now + Mobs.SpawnTime + attack.Cooldown * rng:NextNumber(0.2, 0.6)
		end
	end
	mobs[model] = mob
	if mob.Boss then
		armMechanics(mob, now, Mobs.SpawnTime) -- phase 1's own mechanics, if it has any
	end
	if options.RunId then
		runs[options.RunId] = runs[options.RunId] or {}
		runs[options.RunId][model] = true
	end
	model.Destroying:Connect(function()
		guards[mob] = nil
		if mobs[model] == mob then
			mobs[model] = nil
		end
		if mob.RunId and runs[mob.RunId] then
			runs[mob.RunId][model] = nil
		end
	end)

	if affix then
		if elite == "Shielded" then
			raiseShield(mob)
		elseif elite == "Hasted" then
			CharacterStateService.BeginHaste(model, 1e6, affix.Speed)
		end
	end
	setState(mob, "Spawn")
	mobFx(mob, "Spawn", { Position = floorPoint(mob, at), Direction = facing })
	if elite then
		mobFx(mob, "Affix", { Affix = elite, Attack = "Elite" })
	end
	return model
end

-- Removes a mob at once: no death, no Died, no drops (room teardown).
function MobService.Despawn(model: Model?)
	if not model then
		return
	end
	local mob = mobs[model]
	if mob and mob.Action then
		for _, id in mob.Action.Telegraphs do
			cancelTelegraph(mob.RunId, id)
		end
	end
	despawnModel(model)
end

function MobService.DespawnRun(runId: string)
	local runSet = runs[runId]
	if runSet then
		local list = {}
		for model in runSet do
			table.insert(list, model)
		end
		for _, model in list do
			MobService.Despawn(model)
		end
	end
	runs[runId] = nil
	for i = #pools, 1, -1 do
		if pools[i].RunId == runId then
			table.remove(pools, i)
		end
	end
	audiences[runId] = nil
end

function MobService.Alive(runId: string?): { Model }
	local list = {}
	for model, mob in mobs do
		if not mob.Dead and (runId == nil or mob.RunId == runId) and CombatService.IsAlive(model) then
			table.insert(list, model)
		end
	end
	return list
end

function MobService.SetAudience(runId: string, players: { Player }?)
	audiences[runId] = if players then table.clone(players) else nil
end

-- Pantheon Online world events (WorldEventService): moves a world mob's Home (where it roams / marches to and walks
-- back to when leashed) and, when given, its leash circle's centre (radius kept unless `leashRadius`).
function MobService.SetHome(model: Model?, position: Vector3, leashCenter: Vector3?, leashRadius: number?)
	local mob = model and mobs[model]
	if not mob or typeof(position) ~= "Vector3" then
		return
	end
	mob.Home = Vector3.new(position.X, mob.RootY, position.Z)
	if mob.Leash and typeof(leashCenter) == "Vector3" then
		mob.Leash = { Center = leashCenter, Radius = if type(leashRadius) == "number" then leashRadius else mob.Leash.Radius }
	end
end

-- Forces mob `model` to target `by` for `duration` seconds (Online Guardian Taunt) and adds `threat` so it stays
-- on them after. Returns true if `model` is a living mob this service drives.
function MobService.Taunt(model: Model?, by: Model, duration: number, threat: number?): boolean
	local mob = model and mobs[model]
	if not mob or mob.Dead then
		return false
	end
	mob.TauntBy = by
	mob.TauntUntil = os.clock() + duration
	mob.Threat[by] = (mob.Threat[by] or 0) + (threat or 0)
	mob.Aggro = true
	mob.Target = by
	return true
end

-- Is `model` a mob this service drives?
function MobService.IsMob(model: Model?): boolean
	return model ~= nil and mobs[model] ~= nil
end

-- Pantheon Online elite affixes (Services/Online/EliteService): a living mob's current target (nil while it has
-- nobody to fight, is walking home, or is dead) and its damage multiplier (elite bonus included).
function MobService.EliteView(model: Model?): (Model?, number)
	local mob = model and mobs[model]
	if not mob or mob.Dead then
		return nil, 1
	end
	return if mob.Returning then nil else mob.Target, mob.DamageMult or 1
end

-- Debug summary of the mobs (one run, or all).
function MobService.Describe(runId: string?): { { [string]: any } }
	local list = {}
	for model, mob in mobs do
		if runId == nil or mob.RunId == runId then
			table.insert(list, {
				Model = model.Name,
				MobId = mob.Id,
				Elite = mob.Elite,
				Boss = mob.Boss,
				RunId = mob.RunId,
				Health = model:GetAttribute("Health"),
				MaxHealth = model:GetAttribute("MaxHealth"),
				Shield = model:GetAttribute("Shield"),
				State = mob.State,
				Attack = mob.StateAttack,
				Phase = mob.PhaseIndex,
				Target = if mob.Target then mob.Target.Name else nil,
				Position = mob.Position,
				Dead = mob.Dead,
			})
		end
	end
	return list
end

local function registerDebugCommands()
	local module = Services:FindFirstChild("TrainingService")
	if not module then
		return
	end
	local ok, TrainingService = pcall(require, module)
	if not ok or type(TrainingService) ~= "table" or type(TrainingService.RegisterDebugCommand) ~= "function" then
		return
	end
	-- DebugCommand:Invoke("HitMobs", mobId?, amount?, playerName?, radius?) deals `amount` (default: their whole
	-- Health) to every live mob with that MobId (nil: any) within `radius` (default 400) of the player, credited to the
	-- player's character so kills pay out XP / loot / quest credit as in play. Returns "<hit> hit, <killed> killed".
	TrainingService.RegisterDebugCommand("HitMobs", function(mobId: string?, amount: number?, playerName: string?, radius: number?)
		local Players = game:GetService("Players")
		local player = (playerName and Players:FindFirstChild(playerName)) or Players:GetPlayers()[1]
		local character = player and (player :: Player).Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			return "no player character"
		end
		local hit, killed = 0, 0
		for model in mobs do
			if (mobId == nil or model:GetAttribute("MobId") == mobId)
				and (model:GetPivot().Position - root.Position).Magnitude <= (radius or 400) then
				local health = tonumber(model:GetAttribute("Health")) or 0
				if health > 0 then
					local dealt = CombatService.ApplyDamage({ Target = model, Amount = amount or health + 1, Source = character })
					if dealt <= 0 then
						-- the player can't deal damage here (a sanctuary): hit anyway, unattributed (no XP / loot)
						dealt = CombatService.ApplyDamage({ Target = model, Amount = amount or health + 1 })
					end
					if dealt > 0 then
						hit += 1
						if (tonumber(model:GetAttribute("Health")) or 0) <= 0 then
							killed += 1
						end
					end
				end
			end
		end
		return `{hit} hit, {killed} killed`
	end)
	-- DebugCommand:Invoke("SpawnMob", mobId, x?, z?, elite?) spawns a mob in the arena (run "Debug"); returns its
	-- summary. A boss id (golem_warden) spawns as a boss.
	TrainingService.RegisterDebugCommand("SpawnMob", function(mobId: string?, x: number?, z: number?, elite: string?)
		local id = mobId or "sand_wraith"
		local def = Mobs.Defs[id]
		if not def then
			return `unknown mob {id}`
		end
		local model = MobService.Spawn(id, Vector3.new(x or 0, Config.Arena.FloorY, z or -20), {
			Region = Config.Arena,
			Elite = elite,
			Boss = def.Boss,
			RunId = "Debug",
		})
		return { Name = model.Name, MobId = id, Elite = elite, Health = model:GetAttribute("Health") }
	end)
	-- DebugCommand:Invoke("ClearMobs", runId?) removes every mob (or one run's).
	TrainingService.RegisterDebugCommand("ClearMobs", function(runId: string?)
		if runId then
			MobService.DespawnRun(runId)
			return 0
		end
		local count = 0
		local seen = {}
		for model, mob in mobs do
			seen[mob.RunId or ""] = true
			MobService.Despawn(model)
			count += 1
		end
		for run in seen do
			if run ~= "" then
				MobService.DespawnRun(run)
			end
		end
		table.clear(pools)
		return count
	end)
	-- DebugCommand:Invoke("MobState", runId?) lists the mobs (health, state, target, phase).
	TrainingService.RegisterDebugCommand("MobState", function(runId: string?)
		return MobService.Describe(runId)
	end)
	-- The boss nearest the player (within 500 studs), for the two commands below.
	local function nearestBoss(playerName: string?): Mob?
		local Players = game:GetService("Players")
		local player = (playerName and Players:FindFirstChild(playerName)) or Players:GetPlayers()[1]
		local character = player and (player :: Player).Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			return nil
		end
		local best, bestDistance = nil, 500
		for _, mob in mobs do
			if mob.Boss and not mob.Dead then
				local d = flat(mob.Position - root.Position).Magnitude
				if d < bestDistance then
					best, bestDistance = mob, d
				end
			end
		end
		return best
	end
	-- DebugCommand:Invoke("BossPhase", phase, playerName?) drops the nearest boss's health just under the line where
	-- `phase` starts (its transition and mechanics follow on its next thinks).
	TrainingService.RegisterDebugCommand("BossPhase", function(phase: number?, playerName: string?)
		local mob = nearestBoss(playerName)
		local phases = mob and mob.Def.Phases
		if not mob or not phases then
			return "no boss with phases near you"
		end
		local index = math.clamp(math.floor(tonumber(phase) or 2), 2, #phases)
		local model = mob.Model
		local maxHealth = model:GetAttribute("MaxHealth") or 1
		model:SetAttribute("Health", math.max(maxHealth * phases[index - 1].Until - 1, 1))
		return `{mob.Def.Name}: health to {math.floor(phases[index - 1].Until * 100)}% (phase {index})`
	end)
	-- DebugCommand:Invoke("BossMechanic", index?, playerName?) fires the nearest boss's current-phase mechanic now.
	TrainingService.RegisterDebugCommand("BossMechanic", function(index: number?, playerName: string?)
		local mob = nearestBoss(playerName)
		if not mob then
			return "no boss near you"
		end
		local phase = phaseOf(mob)
		local list = phase and phase.Mechanics
		if not list then
			return `{mob.Def.Name} phase {mob.PhaseIndex} has no mechanics`
		end
		local i = math.clamp(math.floor(tonumber(index) or 1), 1, #list)
		mob.MechNext = mob.MechNext or {}
		;(mob.MechNext :: { [number]: number })[i] = 0
		return `{mob.Def.Name}: {list[i].Kind} ({list[i].Name or ""}) armed`
	end)
end

function MobService.Start()
	if started then
		return
	end
	started = true
	getFolder()
	trialEvent()
	table.insert(CombatService.DiedListeners, onDied)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DamageFilters, roleDamageFilter) -- bulwark guards, warded bosses (Deeper combat)
	RunService.Heartbeat:Connect(step)
	registerDebugCommands()
end

return MobService
