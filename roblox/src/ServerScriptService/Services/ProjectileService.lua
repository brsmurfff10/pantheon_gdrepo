-- Server-authoritative straight-line projectiles.
--
-- All projectiles advance in one Heartbeat loop. Each step sweeps the projectile's sphere against
-- arena geometry and its planar circle against combatant hitboxes, resolving the earliest contact.
-- A per-projectile hit set prevents double hits. Clients only receive spawn/end events and simulate
-- the visuals themselves from the shared start time, so there is no per-frame network traffic.
-- Barriers (AddBarrier: a wall; AddDome: a circle) stop the projectiles of their owner's enemies like
-- arena geometry does (reason "Wall"); clients hear "BarrierHit" where one is stopped.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Geometry = require(ReplicatedStorage.Shared.Util.Geometry)
local ArenaQuery = require(ReplicatedStorage.Shared.Util.ArenaQuery)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local CombatService = require(script.Parent.CombatService)
local CharacterStateService = require(script.Parent.CharacterStateService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent

export type FireParams = {
	Owner: Model,
	AbilityId: string,
	Origin: Vector3, -- caster position; flight height is taken from Config.Combat.ProjectileHeight
	Direction: Vector3, -- planar unit vector
	Speed: number,
	Radius: number,
	Range: number,
	Pierce: boolean?,
	Affects: string, -- CombatService.CanAffect rule
	-- Returning true stops the projectile even if it pierces (e.g. it was countered).
	OnHit: (target: Model, position: Vector3) -> boolean?,
	-- Called once when the projectile ends, with where and why ("Hit", "Countered", "Wall",
	-- "Expired", "Cancelled", "Obstacle").
	OnEnd: ((position: Vector3, reason: string) -> ())?,
	-- Something other than combatants it can strike (Thessa's rods): given this step's sweep, returns
	-- how far along it the projectile strikes it and what to do then; the projectile ends there.
	Obstacle: ((from: Vector3, direction: Vector3, length: number) -> (number?, (() -> ())?))?,
	Ignore: { Model }?, -- combatants it passes through (e.g. the one a fork split off)
	Style: string?, -- passed to clients with the spawn so a variant can look different
	-- Allies are reached within this times the usual contact distance (enemies are not): healing shots.
	AllyHitScale: number?,
	-- Tamamo's wisps: every step, BEFORE moving, the direction turns toward Point by TamamoLogic.SteerStep
	-- (that function documents the exact rule; the ProjectileSpawned event carries the same Steer so
	-- clients replay the curve). Allied Mirror Foxes (attribute Decoy) are passed through by their own
	-- team's projectiles.
	Steer: { Point: Vector3, Rate: number, Stop: number? }?,
}

type Projectile = FireParams & {
	Id: number,
	Position: Vector3,
	Travelled: number,
	HitSet: { [Model]: boolean },
	Struck: Model?, -- the combatant it ended on (reason "Hit"), sent to clients with the end
}

local ProjectileService = {}

local active: { [number]: Projectile } = {}
local nextId = 0
-- Owner -> their projectiles stopped by geometry (test instrumentation).
ProjectileService.WallStops = {} :: { [Model]: number }

-- A wall from A to B, or (Radius set) a circle of Radius round A that projectiles cannot cross either way.
type Barrier = { Owner: Model, A: Vector3, B: Vector3, Radius: number?, EndsAt: number }
local barriers: { [number]: Barrier } = {}
local nextBarrierId = 0

-- Raises a wall from a to b (planar) for `duration` seconds that stops the projectiles of the owner's
-- enemies. Returns its id.
function ProjectileService.AddBarrier(owner: Model, a: Vector3, b: Vector3, duration: number): number
	nextBarrierId += 1
	local id = nextBarrierId
	barriers[id] = { Owner = owner, A = a, B = b, EndsAt = os.clock() + duration }
	task.delay(duration, function()
		barriers[id] = nil
	end)
	return id
end

-- Raises a circle of `radius` round `centre` (planar) for `duration` seconds that the projectiles of the
-- owner's enemies cannot cross, going in or out. Returns its id.
function ProjectileService.AddDome(owner: Model, centre: Vector3, radius: number, duration: number): number
	nextBarrierId += 1
	local id = nextBarrierId
	barriers[id] = { Owner = owner, A = centre, B = centre, Radius = radius, EndsAt = os.clock() + duration }
	task.delay(duration, function()
		barriers[id] = nil
	end)
	return id
end

-- Distance along the sweep (from, planar unit direction, length) at which it first crosses the circle
-- of `radius` round `centre`, or nil.
local function crossingCircle(from: Vector3, direction: Vector3, length: number, centre: Vector3, radius: number): number?
	local ox, oz = from.X - centre.X, from.Z - centre.Z
	local b = ox * direction.X + oz * direction.Z
	local c = ox * ox + oz * oz - radius * radius
	local discriminant = b * b - c
	if discriminant < 0 then
		return nil
	end
	local root = math.sqrt(discriminant)
	for _, t in { -b - root, -b + root } do
		if t >= 0 and t <= length then
			return t
		end
	end
	return nil
end

-- Distance along the sweep (from, planar unit direction, length) at which it crosses barrier segment
-- a-b, or nil.
local function crossing(from: Vector3, direction: Vector3, length: number, a: Vector3, b: Vector3): number?
	local ex, ez = b.X - a.X, b.Z - a.Z
	local denominator = direction.X * ez - direction.Z * ex
	if math.abs(denominator) < 1e-6 then
		return nil
	end
	local ax, az = a.X - from.X, a.Z - from.Z
	local t = (ax * ez - az * ex) / denominator
	local u = (ax * direction.Z - az * direction.X) / denominator
	if t >= 0 and t <= length and u >= 0 and u <= 1 then
		return t
	end
	return nil
end

local function finish(projectile: Projectile, position: Vector3, reason: string)
	active[projectile.Id] = nil
	CombatEvent:FireAllClients("ProjectileEnded", { Id = projectile.Id, Position = position, Reason = reason, Target = projectile.Struck })
	if projectile.OnEnd then
		projectile.OnEnd(position, reason)
	end
end

function ProjectileService.Fire(params: FireParams): number
	nextId += 1
	local height = Config.Arena.FloorY + Config.Combat.ProjectileHeight
	local base = Vector3.new(params.Origin.X, height, params.Origin.Z)
	local direction = params.Direction

	local projectile = table.clone(params) :: any
	projectile.Id = nextId
	projectile.Travelled = 0
	projectile.HitSet = {}
	for _, model in params.Ignore or {} do
		projectile.HitSet[model] = true
	end

	local spawned: { [string]: any } = {
		Id = nextId,
		Owner = params.Owner,
		AbilityId = params.AbilityId,
		Origin = base,
		Direction = direction,
		Speed = params.Speed,
		Range = params.Range,
		Radius = params.Radius,
		Style = params.Style,
		StartTime = workspace:GetServerTimeNow(),
	}
	if type(params.Steer) == "table" then
		local steer = params.Steer
		projectile.Steer = table.clone(steer) -- its own copy: SteerStep marks it Done
		spawned.Steer = { Point = steer.Point, Rate = steer.Rate, Stop = steer.Stop or 2 }
	end
	CombatEvent:FireAllClients("ProjectileSpawned", spawned)

	-- Projectiles start at the caster's centre and sweep outward, so casting while hugging a wall
	-- or standing on top of an enemy resolves correctly instead of skipping the gap.
	projectile.Position = base
	active[nextId] = projectile
	return nextId
end

-- Removes every projectile owned by `owner` (e.g. on death).
function ProjectileService.CancelOwnedBy(owner: Model)
	for _, projectile in active do
		if projectile.Owner == owner then
			finish(projectile, projectile.Position, "Cancelled")
		end
	end
end

-- Removes every projectile in flight (round transitions).
function ProjectileService.CancelAll()
	for _, projectile in active do
		finish(projectile, projectile.Position, "Cancelled")
	end
end

-- Every projectile in flight, as read-only views for the AI bots' dodging: Id, Owner, Position, Direction,
-- Speed, Radius, Remaining (studs of range left) and Age (seconds in flight).
function ProjectileService.GetActive(): { { [string]: any } }
	local list = {}
	for _, projectile in active do
		table.insert(list, {
			Id = projectile.Id,
			Owner = projectile.Owner,
			Position = projectile.Position,
			Direction = projectile.Direction,
			Speed = projectile.Speed,
			Radius = projectile.Radius,
			Remaining = projectile.Range - projectile.Travelled,
			Age = projectile.Travelled / math.max(projectile.Speed, 1),
		})
	end
	return list
end

-- The live record of projectile `id` while it flies (its current Position, Direction, Travelled, ...), or
-- nil once it has ended. Read-only for callers (Tamamo's wisps read a split shot's heading).
function ProjectileService.GetProjectile(id: number): { [string]: any }?
	return active[id] :: any
end

function ProjectileService.GetActiveCount(): number
	local count = 0
	for _ in active do
		count += 1
	end
	return count
end

local function step(projectile: Projectile, dt: number)
	if projectile.Steer then
		local TamamoLogic = require(ReplicatedStorage.Shared.Champions.TamamoLogic) :: any
		projectile.Direction = TamamoLogic.SteerStep(projectile.Direction, projectile.Position, projectile.Steer, dt)
	end
	local from = projectile.Position
	local direction = projectile.Direction
	local length = math.min(projectile.Speed * dt, projectile.Range - projectile.Travelled)

	local wall = workspace:Spherecast(from, projectile.Radius, direction * length, ArenaQuery.GetCollisionParams())
	local limit = if wall then wall.Distance else length
	local wallAt: Vector3? = if wall then from + direction * wall.Distance else nil
	local barrierHit: number? = nil
	for id, barrier in barriers do
		if CombatService.CanAffect(barrier.Owner, projectile.Owner, "Enemies") then
			local t = if barrier.Radius
				then crossingCircle(from, direction, limit, barrier.A, barrier.Radius)
				else crossing(from, direction, limit, barrier.A, barrier.B)
			if t then
				limit = t
				wallAt = from + direction * t
				barrierHit = id
			end
		end
	end
	local obstacleAt, strike = nil, nil
	if projectile.Obstacle then
		local t, resolve = projectile.Obstacle(from, direction, limit)
		if t and t <= limit then
			obstacleAt, strike = t, resolve
			limit = t
		end
	end

	local hits = {}
	local owner = CombatService.Get(projectile.Owner)
	local ownerTeam = owner and owner.TeamId
	for model, combatant in CombatService.GetCombatants() do
		-- Phased combatants are smoke and burrowed ones underground: projectiles pass straight over them.
		-- An allied Mirror Fox (Decoy) is passed through by its own team's projectiles.
		local allied = combatant.TeamId == ownerTeam
		if model ~= projectile.Owner and combatant.Alive and not projectile.HitSet[model]
			and not CharacterStateService.Has(model, CombatTypes.Status.Phased)
			and not CharacterStateService.Has(model, CombatTypes.Status.Burrowed)
			and CombatService.CanAffect(projectile.Owner, model, projectile.Affects)
			and not (allied and model:GetAttribute("Decoy") ~= nil)
		then
			-- attribute HitboxRadius: a body wider than the default (Trials' big mobs and bosses, MobService)
			local contact = (model:GetAttribute("HitboxRadius") or Config.Combat.HitboxRadius) + projectile.Radius
			if allied and model:GetAttribute("Objective") ~= true then
				contact *= projectile.AllyHitScale or 1
			end
			local t = Geometry.SweepCircle(from, direction, limit, combatant.Root.Position, contact)
			if t then
				table.insert(hits, { Model = model, T = t })
			end
		end
	end
	table.sort(hits, function(a, b)
		return a.T < b.T
	end)

	-- An obstacle reached no later than the first combatant is struck instead of them.
	if obstacleAt and (hits[1] == nil or obstacleAt <= hits[1].T) then
		finish(projectile, from + direction * obstacleAt, "Obstacle")
		if strike then
			strike()
		end
		return
	end

	for _, hit in hits do
		projectile.HitSet[hit.Model] = true
		local position = from + direction * hit.T
		local stopped = projectile.OnHit(hit.Model, position)
		if stopped or not projectile.Pierce then
			projectile.Struck = if stopped then nil else hit.Model
			finish(projectile, position, if stopped then "Countered" else "Hit")
			return
		end
	end

	if wallAt then
		if not barrierHit then
			ProjectileService.WallStops[projectile.Owner] = (ProjectileService.WallStops[projectile.Owner] or 0) + 1
		end
		finish(projectile, wallAt, "Wall")
		if barrierHit then
			CombatEvent:FireAllClients("BarrierHit", { Id = barrierHit, Position = wallAt })
		end
		return
	end

	projectile.Position = from + direction * length
	projectile.Travelled += length
	if projectile.Travelled >= projectile.Range - 1e-3 then
		finish(projectile, projectile.Position, "Expired")
	end
end

function ProjectileService.Start()
	CombatService.Died:Connect(function(model)
		ProjectileService.CancelOwnedBy(model)
	end)

	RunService.Heartbeat:Connect(function(dt)
		for _, projectile in active do
			-- OnHit may kill the owner and cancel this projectile mid-iteration.
			if active[projectile.Id] then
				step(projectile, dt)
			end
		end
	end)
end

return ProjectileService
