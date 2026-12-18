-- Khepri, the Dunewarden (tank): the parts of his kit no generic handler covers (AbilityHandlers routes here).
-- Port of pantheon/scripts/server/khepri_service.gd.
--
-- Sand Armour (passive, ChampionDefinitions.Khepri.Passive): every Interval seconds without taking damage he
-- gains an Amount shield (a CombatService shield layer granted by himself, so what it absorbs counts as
-- Protection), up to Max. Any damage restarts the clock. Replicated as attribute "SandArmour" (plate level
-- 0..2) + SandArmour events.
-- Scarab Maul: a plain Cone combo (the 2nd step's OnHit.Knockback); Sand Surge: a DirectionalDash with
-- Collide.Carry (the first enemy met is driven Carry.Distance along with him). Both are generic.
-- Sandwall (Barrier + Sandwall): a curved wall of Length studs (an arc of Radius, bowing away from him) at the
-- target point, square to his aim, for Duration: anchored parts in Workspace.AbilityWalls (as Crystal
-- Bulwark's ring), so it stops movement, dashes, projectiles and sight for both teams. Anyone on its line is
-- pushed off to their side first; enemies there are knocked up (Stunned Knockup s). The parts are invisible:
-- every client draws the sandstone from SandwallRaised (KhepriFx).
-- Dune Shell (SelfBuff + DuneShell): Duration s of Reduction less damage taken, allies within Radius take
-- AllyReduction less (a CombatService damage filter); the damage prevented is his Protection.
-- Sinkhole (GroundArea + Sinkhole): after Delay a pit of Radius for Duration; every TICK enemies inside are
-- dragged Pull studs/s toward the centre, Slowed (Slow) and take DamagePerSecond.
-- Rolling Sun (SelfBuff + RollingSun): Duration s rolling (status Rolling: no other abilities) at Speed,
-- steering toward the cursor (TurnRate rad/s; players' clients steer their own body from the RollSpeed /
-- RollTurn attributes (MovementController), the server steers bots and dummies), Unstoppable (no crowd
-- control, no forced movement). Each enemy within Radius is hit once per roll: Damage, knocked aside Knock
-- studs and Stunned Stun s.
--
-- Events: SandArmour, SandwallRaised, SandwallLowered, KnockedUp, DuneShell, DuneShellEnded, SinkholeMarked,
-- SinkholeOpened, SinkholeClosed, RollStarted, RollHit, RollEnded.
-- Bot-facing helpers (BotService): Rolling(model), Steer(model, point), Pits(), Walls().

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local CombatTypes = require(ReplicatedStorage.Shared.CombatTypes)
local ChampionDefinitions = require(ReplicatedStorage.Shared.ChampionDefinitions)
local Services = script.Parent.Parent
local CombatService = require(Services.CombatService)
local CharacterStateService = require(Services.CharacterStateService)
local ForcedMovementService = require(Services.ForcedMovementService)
local MovementValidationService = require(Services.MovementValidationService)

local CombatEvent = ReplicatedStorage.Remotes.CombatEvent
local Status = CombatTypes.Status

local KhepriService = {}

local TICK = 0.1
local LONG = 100000 -- the passive shield lasts until it is broken

type Armour = { Next: number, Layers: { CombatService.ShieldLayer }, Level: number, Record: any }
type Shell = { Caster: Model, Until: number, Self: number, Ally: number, Radius: number }
export type Arc = { Centre: Vector3, Radius: number, From: number, To: number, Position: Vector3 }
export type Wall = { Id: number, Body: Model, Arc: Arc, Until: number, Up: boolean, Caster: Model }
export type Pit = {
	Id: number,
	Caster: Model,
	Position: Vector3,
	Radius: number,
	Until: number,
	Settings: any,
	Definition: any,
	Slowed: { [Model]: number },
	Dragged: { [Model]: boolean },
}
type Roll = {
	Until: number,
	Heading: Vector3,
	Hit: { [Model]: boolean },
	Settings: any,
	Definition: any,
	Aim: Vector3,
	Caster: Model,
	Connection: RBXScriptConnection?,
}

local armours: { [Model]: Armour } = {}
local shells: { [Model]: Shell } = {}
local pits: { [number]: Pit } = {}
local walls: { [number]: Wall } = {}
local rolls: { [Model]: Roll } = {}
local nextId = 0

local function now(): number
	return os.clock()
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Planar unit vector of `v`, or `fallback` when it has no planar length.
local function flatUnit(v: Vector3?, fallback: Vector3): Vector3
	if not v then
		return fallback
	end
	local f = flat(v)
	return if f.Magnitude > 0.01 then f.Unit else fallback
end

local function onFloor(v: Vector3): Vector3
	return Vector3.new(v.X, Config.Arena.FloorY, v.Z)
end

-- Godot's wrapf(x, -PI, PI).
local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local function rootPosition(model: Model): Vector3?
	local combatant = CombatService.Get(model)
	return if combatant then combatant.Root.Position else nil
end

local function facing(model: Model): Vector3
	local combatant = CombatService.Get(model)
	if not combatant then
		return Vector3.new(0, 0, -1)
	end
	return flatUnit(combatant.Root.CFrame.LookVector, Vector3.new(0, 0, -1))
end

local function enemy(caster: Model, c: Model): boolean
	return c ~= caster
		and CombatService.IsAlive(c)
		and c:GetAttribute("Objective") ~= true
		and CombatService.CanAffect(caster, c, "Enemies")
		and not CharacterStateService.Has(c, Status.Burrowed)
end

local function newId(): number
	nextId += 1
	return nextId
end

-- Trials / Online gear boons (Services/Trials/BoonService, when present): the Sandburst legendary.
local boonModule: any = nil
local function boons(): any
	if boonModule == nil then
		local trials = Services:FindFirstChild("Trials")
		local module = trials and trials:FindFirstChild("BoonService")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		boonModule = if ok and type(result) == "table" then result else false
	end
	return boonModule
end

-- Sandburst: a crumbling wall bursts for the boon's value on enemies within SANDBURST_RADIUS of its arc.
local SANDBURST_RADIUS = 7
local function sandburst(caster: Model, arc: Arc)
	local module = boons()
	if module == false or not CombatService.IsAlive(caster) or not module.Has(caster, "KhepriSandburst") then
		return
	end
	local damage = module.Value(caster, "KhepriSandburst", 14)
	local struck = {}
	for model, combatant in CombatService.GetCombatants() do
		if enemy(caster, model) and flat(combatant.Root.Position - arc.Position).Magnitude <= SANDBURST_RADIUS + CombatService.HitboxBonus(model) then
			CombatService.ApplyDamage({
				Target = model,
				Amount = damage,
				Source = caster,
				AbilityId = "Sandwall",
				DamageType = "Magic",
			})
			table.insert(struck, model)
		end
	end
	if type(module.Fx) == "function" then
		pcall(module.Fx, "KhepriSandburst", "Explode", caster, arc.Position, struck, { Radius = SANDBURST_RADIUS })
	end
end

-- The AI bots' danger map (BotIntel), when that service exists.
local function markDanger(caster: Model, position: Vector3, radius: number, duration: number)
	local module = Services:FindFirstChild("BotIntel")
	if module then
		(require(module) :: any).Mark(caster, position, radius, duration)
	end
end

-- ------------------------------------------------------------------ Sand Armour (passive)

local function passive()
	local champion = ChampionDefinitions.Khepri
	return (champion and champion.Passive) or { Interval = 5, Amount = 20, Max = 40 }
end

-- The passive shield he wears now (what is left of its layers, never more than his Shield).
function KhepriService.Armour(c: Model?): number
	if not c then
		return 0
	end
	local entry = armours[c]
	if not entry then
		return 0
	end
	local left = 0
	for _, layer in entry.Layers do
		left += math.max(layer.Amount, 0)
	end
	return math.min(left, c:GetAttribute("Shield") or 0)
end

function KhepriService.ArmourLevel(c: Model?): number
	local level = math.ceil(KhepriService.Armour(c) / passive().Amount - 0.001)
	return math.max(level, 0)
end

local function refreshLevel(c: Model)
	local entry = armours[c]
	if not entry then
		return
	end
	local layers = {}
	for _, layer in entry.Layers do
		if layer.Amount > 0.001 then
			table.insert(layers, layer)
		end
	end
	entry.Layers = layers
	local level = KhepriService.ArmourLevel(c)
	if level ~= entry.Level then
		CombatEvent:FireAllClients("SandArmour", { Caster = c, Level = level, Prev = entry.Level, Shield = KhepriService.Armour(c) })
		entry.Level = level
		c:SetAttribute("SandArmour", if level > 0 then level else nil)
	end
end

local function tickArmour(t: number)
	local settings = passive()
	local combatants = CombatService.GetCombatants()
	-- bodies that left the registry (a respawn makes a new model)
	for model in armours do
		if not combatants[model] then
			armours[model] = nil
		end
	end
	for model, combatant in combatants do
		-- Sand Armour follows the passive (an Online hero's patron, else the body: CombatService.PassiveOf)
		if not combatant.Alive or CombatService.PassiveOf(model) ~= "Khepri" then
			continue
		end
		local entry = armours[model]
		-- a re-registered body starts again (CombatService.Register clears its shields)
		if not entry or entry.Record ~= combatant then
			entry = { Next = t + settings.Interval, Layers = {}, Level = 0, Record = combatant }
			armours[model] = entry
		end
		if t >= entry.Next then
			entry.Next = t + settings.Interval
			local give = math.min(settings.Amount, settings.Max - KhepriService.Armour(model))
			if give > 0.5 then
				local layer = CombatService.AddShield(model, give, LONG, model)
				if layer then
					table.insert(entry.Layers, layer)
				end
			end
		end
		refreshLevel(model)
	end
end

local function onDamaged(target: Model, amount: number, _source: Model?, _abilityId: string?)
	local combatant = CombatService.Get(target)
	if not combatant or amount <= 0 or CombatService.PassiveOf(target) ~= "Khepri" then
		return
	end
	local entry = armours[target]
	if entry then
		entry.Next = now() + passive().Interval
		refreshLevel(target)
	end
end

local endRoll: (c: Model, reason: string) -> ()

local function onDied(c: Model, _killer: Model?)
	if armours[c] then
		armours[c] = nil
		c:SetAttribute("SandArmour", nil)
	end
	shells[c] = nil
	if rolls[c] then
		endRoll(c, "Died")
	end
end

-- ------------------------------------------------------------------ Dune Shell

function KhepriService.Shell(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.DuneShell
	local entry: Shell = {
		Caster = caster,
		Until = now() + settings.Duration,
		Self = settings.Reduction,
		Ally = settings.AllyReduction,
		Radius = settings.Radius,
	}
	shells[caster] = entry
	local from = rootPosition(caster) or context.Root.Position
	local allies = {}
	for model, combatant in CombatService.GetCombatants() do
		if model ~= caster
			and combatant.Alive
			and model:GetAttribute("Objective") ~= true
			and CombatService.CanAffect(caster, model, "Allies")
			and flat(combatant.Root.Position - from).Magnitude <= entry.Radius + Config.Combat.HitboxRadius * 0.5
		then
			table.insert(allies, model)
		end
	end
	CombatEvent:FireAllClients("DuneShell", {
		Caster = caster,
		AbilityId = definition.Id,
		Duration = settings.Duration,
		Radius = entry.Radius,
		Allies = allies,
	})
	task.delay(settings.Duration, function()
		if shells[caster] == entry then
			shells[caster] = nil
			CombatEvent:FireAllClients("DuneShellEnded", { Caster = caster })
		end
	end)
end

function KhepriService.Shelled(c: Model?): boolean
	local entry = c and shells[c]
	return entry ~= nil and now() <= entry.Until
end

-- How much less damage `target` takes now (0 if none) and whose shell gives it: (fraction, giver).
function KhepriService.Reduction(target: Model): (number, Model?)
	local best = 0
	local giver = nil
	local t = now()
	local targetRecord = CombatService.Get(target)
	for _, entry in shells do
		local caster = entry.Caster
		local casterRecord = CombatService.Get(caster)
		if not casterRecord or not casterRecord.Alive or t > entry.Until then
			continue
		end
		local r = 0
		if target == caster then
			r = entry.Self
		elseif targetRecord
			and targetRecord.TeamId == casterRecord.TeamId
			and flat(targetRecord.Root.Position - casterRecord.Root.Position).Magnitude
				<= entry.Radius + Config.Combat.HitboxRadius * 0.5
		then
			r = entry.Ally
		end
		if r > best then
			best = r
			giver = caster
		end
	end
	return best, giver
end

local function filter(target: Model, amount: number, _source: Model?, _abilityId: string?): number
	if next(shells) == nil or amount <= 0 then
		return amount
	end
	local fraction, giver = KhepriService.Reduction(target)
	if fraction <= 0 then
		return amount
	end
	local prevented = amount * fraction
	CombatService.RecordProtection(giver, prevented, target)
	return amount - prevented
end

-- ------------------------------------------------------------------ Sandwall

-- The wall's arc for a target point and aim: { Centre (of curvature), Radius, From, To (angles), Position }.
function KhepriService.WallArc(point: Vector3, direction: Vector3, settings): Arc
	local radius = settings.Radius
	local half = settings.Length / (2 * radius)
	local aim = flatUnit(direction, Vector3.xAxis)
	local centre = point - aim * radius
	local base = math.atan2(aim.Z, aim.X)
	return {
		Centre = Vector3.new(centre.X, point.Y, centre.Z),
		Radius = radius,
		From = base - half,
		To = base + half,
		Position = point,
	}
end

-- Whether `p` lies within `band` of the arc's line (and its angular span, with a little slack).
function KhepriService.OnArc(arc: Arc, p: Vector3, band: number): boolean
	local offset = flat(p - arc.Centre)
	local d = offset.Magnitude
	if math.abs(d - arc.Radius) > band then
		return false
	end
	local a = math.atan2(offset.Z, offset.X)
	local mid = (arc.From + arc.To) * 0.5
	local rel = wrapAngle(a - mid)
	local slack = band / math.max(arc.Radius, 0.1)
	return math.abs(rel) <= (arc.To - arc.From) * 0.5 + slack
end

-- Box segments along the arc: invisible anchored parts in the AbilityWall collision group (as raiseRing's).
function KhepriService.WallBody(arc: Arc, segments: number, height: number, thickness: number): Model
	local body = Instance.new("Model")
	local radius = arc.Radius
	local span = arc.To - arc.From
	local chord = 2 * radius * math.sin(span / segments / 2) + thickness * 0.5 -- overlapping, no gaps
	local centre = arc.Centre
	for i = 1, segments do
		local angle = arc.From + (i - 0.5) / segments * span
		local position = Vector3.new(
			centre.X + math.cos(angle) * radius,
			Config.Arena.FloorY + height / 2,
			centre.Z + math.sin(angle) * radius
		)
		local part = Instance.new("Part")
		part.Name = "Segment"
		part.Anchored = true
		part.CanCollide = true
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.CollisionGroup = "AbilityWall"
		part.Size = Vector3.new(chord, height, thickness)
		part.CFrame = CFrame.lookAt(position, Vector3.new(centre.X, position.Y, centre.Z)) -- X along the arc
		part.Parent = body
	end
	return body
end

function KhepriService.Sandwall(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local wallDef = definition.Barrier
	local settings = wallDef.Sandwall
	local duration = wallDef.Duration
	local point = onFloor(context.TargetPoint)
	local arc = KhepriService.WallArc(point, context.Direction, settings)
	local id = newId()
	local thickness = settings.Thickness
	local band = thickness / 2 + Config.Combat.CharacterRadius + 0.2
	local tossed = {}
	for model, combatant in CombatService.GetCombatants() do
		if not combatant.Alive or model:GetAttribute("Objective") == true then
			continue
		end
		local position = combatant.Root.Position
		if not KhepriService.OnArc(arc, position, band) then
			continue
		end
		local offset = flat(position - arc.Centre)
		local distance = offset.Magnitude
		local out = if distance > 0.05 then offset.Unit else flatUnit(context.Direction, Vector3.xAxis)
		local inward = distance < arc.Radius
		local goal = if inward then arc.Radius - band - 0.1 else arc.Radius + band + 0.1
		ForcedMovementService.Push(model, if inward then -out else out, math.abs(goal - distance), 0.12)
		if enemy(caster, model) and CombatService.ApplyStatus(caster, model, Status.Stunned, settings.Knockup) then
			table.insert(tossed, model)
			CombatEvent:FireAllClients("KnockedUp", {
				Target = model,
				Source = caster,
				AbilityId = definition.Id,
				Duration = settings.Knockup,
				Position = position,
			})
		end
	end
	local segments = settings.Segments
	local height = settings.Height
	local body = KhepriService.WallBody(arc, segments, height, thickness)
	body.Name = `Sandwall{id}`
	local entry: Wall = { Id = id, Body = body, Arc = arc, Until = now() + duration, Up = true, Caster = caster }
	walls[id] = entry
	CombatEvent:FireAllClients("SandwallRaised", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		Position = point,
		Centre = arc.Centre,
		Radius = arc.Radius,
		From = arc.From,
		To = arc.To,
		Segments = segments,
		Height = height,
		Thickness = thickness,
		Duration = duration,
		Direction = flatUnit(context.Direction, Vector3.xAxis),
		Tossed = tossed,
	})
	-- solid once the pushes have cleared its line
	task.delay(0.15, function()
		if entry.Up then
			body.Parent = workspace.AbilityWalls
		end
	end)
	task.delay(duration, function()
		entry.Up = false
		walls[id] = nil
		body:Destroy()
		CombatEvent:FireAllClients("SandwallLowered", { Id = id, Caster = caster })
		sandburst(caster, arc)
	end)
end

-- The standing walls: { { Id, Arc, Until, ... } } (bots, tests).
function KhepriService.Walls(): { Wall }
	local list = {}
	for _, entry in walls do
		table.insert(list, entry)
	end
	return list
end

-- ------------------------------------------------------------------ Sinkhole

function KhepriService.Sinkhole(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.Sinkhole
	local centre = onFloor(context.TargetPoint)
	local id = newId()
	local delay = settings.Delay
	local duration = settings.Duration
	local radius = settings.Radius
	CombatEvent:FireAllClients("SinkholeMarked", {
		Id = id,
		Caster = caster,
		AbilityId = definition.Id,
		Position = centre,
		Radius = radius,
		Delay = delay,
		Duration = duration,
	})
	markDanger(caster, centre, radius, delay + duration)
	task.delay(delay, function()
		if not CombatService.IsAlive(caster) then
			CombatEvent:FireAllClients("SinkholeClosed", { Id = id, Caster = caster, Reason = "Died" })
			return
		end
		pits[id] = {
			Id = id,
			Caster = caster,
			Position = centre,
			Radius = radius,
			Until = now() + duration,
			Settings = settings,
			Definition = definition,
			Slowed = {},
			Dragged = {},
		}
		CombatEvent:FireAllClients("SinkholeOpened", {
			Id = id,
			Caster = caster,
			AbilityId = definition.Id,
			Position = centre,
			Radius = radius,
			Duration = duration,
		})
		task.delay(duration, function()
			if pits[id] then
				pits[id] = nil
				CombatEvent:FireAllClients("SinkholeClosed", { Id = id, Caster = caster, Reason = "Expired" })
			end
		end)
	end)
end

-- The open pits: { { Id, Caster, Position, Radius, Until, ... } } (bots, tests).
function KhepriService.Pits(): { Pit }
	local list = {}
	for _, entry in pits do
		table.insert(list, entry)
	end
	return list
end

local function tickPits(t: number)
	for _, entry in pits do
		local caster = entry.Caster
		if not CombatService.IsAlive(caster) then
			continue
		end
		local settings = entry.Settings
		local reach = entry.Radius + Config.Combat.HitboxRadius * 0.5
		for model, combatant in CombatService.GetCombatants() do
			if not enemy(caster, model) then
				continue
			end
			local offset = flat(entry.Position - combatant.Root.Position)
			local distance = offset.Magnitude
			if distance > reach + CombatService.HitboxBonus(model) then
				continue
			end
			CombatService.ApplyDamage({
				Target = model,
				Amount = settings.DamagePerSecond * TICK,
				Source = caster,
				AbilityId = entry.Definition.Id,
				DamageType = entry.Definition.DamageType,
			})
			if not CombatService.IsAlive(model) then
				continue
			end
			local slowedUntil = entry.Slowed[model] or 0
			if slowedUntil - t <= 0.25 then
				local slowFor = TICK * 4
				if CombatService.ApplyStatus(caster, model, Status.Slowed, slowFor) then
					CharacterStateService.BeginSlow(model, slowFor, settings.Slow)
					entry.Slowed[model] = t + slowFor
				end
			end
			-- the drag: a short push toward the centre every tick (a gentle continuous pull), credited as
			-- crowd-control time but one disable per pit
			if distance > 0.9
				and not CharacterStateService.Has(model, Status.Invulnerable)
				and not CharacterStateService.Has(model, Status.Unstoppable)
			then
				local step = math.min(settings.Pull * TICK, distance - 0.8)
				ForcedMovementService.Push(model, offset / distance, step, TICK + 0.02)
				CombatService.RecordDisable(caster, model, TICK, not entry.Dragged[model])
				entry.Dragged[model] = true
			end
		end
	end
end

-- ------------------------------------------------------------------ Rolling Sun

function KhepriService.Rolling(c: Model?): boolean
	return c ~= nil and rolls[c] ~= nil
end

-- Turns the planar unit vector `from` toward `to` by at most maxAngle radians.
function KhepriService.Turn(from: Vector3, to: Vector3, maxAngle: number): Vector3
	local a = math.atan2(from.Z, from.X)
	local b = math.atan2(to.Z, to.X)
	local d = wrapAngle(b - a)
	local n = a + math.clamp(d, -maxAngle, maxAngle)
	return Vector3.new(math.cos(n), 0, math.sin(n))
end

-- A bot steers its roll toward `point` (its target), as a player's cursor does.
function KhepriService.Steer(c: Model, point: Vector3)
	local entry = rolls[c]
	if entry then
		entry.Aim = onFloor(point)
	end
end

-- Bots and dummies have no client: the server rolls their body (players' clients roll their own).
local function serverSteers(c: Model): boolean
	local combatant = CombatService.Get(c)
	return combatant ~= nil and combatant.Player == nil
end

-- Drives a client-less body at `velocity` (planar) for this frame and faces it along `heading`.
local function driveNpc(root: BasePart, velocity: Vector3, heading: Vector3)
	local mover = root:FindFirstChild("KhepriRollVelocity") :: LinearVelocity?
	if not mover then
		local attachment = Instance.new("Attachment")
		attachment.Name = "KhepriRollAttachment"
		attachment.Parent = root
		local created = Instance.new("LinearVelocity")
		created.Name = "KhepriRollVelocity"
		created.Attachment0 = attachment
		created.RelativeTo = Enum.ActuatorRelativeTo.World
		created.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		created.PrimaryTangentAxis = Vector3.xAxis
		created.SecondaryTangentAxis = Vector3.zAxis
		created.MaxForce = math.huge
		created.Parent = root
		mover = created
	end
	local drive = mover :: LinearVelocity
	drive.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
	local align = root:FindFirstChild("AimAlign")
	if align and align:IsA("AlignOrientation") then
		align.CFrame = CFrame.lookAt(Vector3.zero, heading)
	else
		root.CFrame = CFrame.lookAt(root.Position, root.Position + heading)
	end
end

local function stopNpc(root: BasePart)
	local stopped = false
	for _, name in { "KhepriRollVelocity", "KhepriRollAttachment" } do
		local child = root:FindFirstChild(name)
		if child then
			child:Destroy()
			stopped = true
		end
	end
	if stopped then
		root.AssemblyLinearVelocity = Vector3.new(0, root.AssemblyLinearVelocity.Y, 0)
	end
end

local function stepRoll(c: Model, dt: number)
	local entry = rolls[c]
	if not entry then
		return
	end
	local combatant = CombatService.Get(c)
	if not combatant or not combatant.Alive or now() > entry.Until then
		endRoll(c, "Expired")
		return
	end
	local settings = entry.Settings
	local root = combatant.Root
	if serverSteers(c) then
		local want = flat(entry.Aim - root.Position)
		if want.Magnitude > 1.5 then
			entry.Heading = KhepriService.Turn(entry.Heading, want.Unit, settings.TurnRate * dt)
		end
		driveNpc(root, entry.Heading * settings.Speed, entry.Heading)
	else
		local look = flat(root.CFrame.LookVector)
		if look.Magnitude > 0.1 then
			entry.Heading = look.Unit
		end
	end
	local reach = settings.Radius + Config.Combat.HitboxRadius * 0.5
	local position = root.Position
	for model, other in CombatService.GetCombatants() do
		if entry.Hit[model] or not enemy(c, model) then
			continue
		end
		local offset = flat(other.Root.Position - position)
		if offset.Magnitude > reach + CombatService.HitboxBonus(model) then
			continue
		end
		entry.Hit[model] = true
		local heading = entry.Heading
		local side = Vector3.new(-heading.Z, 0, heading.X)
		if offset:Dot(side) < 0 then
			side = -side
		end
		CombatService.ApplyDamage({
			Target = model,
			Amount = settings.Damage,
			Source = c,
			AbilityId = entry.Definition.Id,
			DamageType = entry.Definition.DamageType,
		})
		local stunned = false
		if CombatService.IsAlive(model) then
			if not CharacterStateService.Has(model, Status.Invulnerable) then
				ForcedMovementService.Push(
					model,
					(side * 0.85 + heading * 0.5).Unit,
					settings.Knock,
					settings.KnockDuration,
					combatant.Player,
					c
				)
			end
			stunned = CombatService.ApplyStatus(c, model, Status.Stunned, settings.Stun)
		end
		CombatEvent:FireAllClients("RollHit", {
			Caster = c,
			Target = model,
			AbilityId = entry.Definition.Id,
			Position = other.Root.Position,
			Direction = side,
			Stunned = stunned,
		})
		if not rolls[c] then
			return -- the hit ended the roll (he died to a reflected blow, say)
		end
	end
end

function KhepriService.Roll(context)
	local caster: Model = context.Caster
	local definition = context.Definition
	local settings = definition.RollingSun
	local duration = settings.Duration
	if rolls[caster] then
		endRoll(caster, "Recast")
	end
	CombatService.Cleanse(caster) -- unstoppable: whatever held him lets go
	CharacterStateService.Apply(caster, Status.Unstoppable, duration)
	CharacterStateService.Apply(caster, Status.Rolling, duration)
	caster:SetAttribute("RollSpeed", settings.Speed)
	caster:SetAttribute("RollTurn", settings.TurnRate)
	MovementValidationService.GrantDisplacement(caster, settings.Speed * duration + 4, duration + 1)
	local heading = flatUnit(context.Direction, facing(caster))
	local position = rootPosition(caster) or context.Root.Position
	local entry: Roll = {
		Until = now() + duration,
		Heading = heading,
		Hit = {},
		Settings = settings,
		Definition = definition,
		Aim = onFloor(context.AimPoint or (position + heading * 10)),
		Caster = caster,
		Connection = nil,
	}
	rolls[caster] = entry
	CombatEvent:FireAllClients("RollStarted", {
		Caster = caster,
		AbilityId = definition.Id,
		Duration = duration,
		Position = position,
		Heading = heading,
		Speed = settings.Speed,
	})
	entry.Connection = RunService.Heartbeat:Connect(function(dt: number)
		if rolls[caster] ~= entry then
			if entry.Connection then
				entry.Connection:Disconnect()
			end
			return
		end
		stepRoll(caster, dt)
	end)
end

endRoll = function(c: Model, reason: string)
	local entry = rolls[c]
	if not entry then
		return
	end
	rolls[c] = nil
	if entry.Connection then
		entry.Connection:Disconnect()
	end
	CharacterStateService.Remove(c, Status.Rolling)
	CharacterStateService.Remove(c, Status.Unstoppable)
	c:SetAttribute("RollSpeed", nil)
	c:SetAttribute("RollTurn", nil)
	local combatant = CombatService.Get(c)
	if combatant and serverSteers(c) then
		stopNpc(combatant.Root)
	end
	CombatEvent:FireAllClients("RollEnded", {
		Caster = c,
		Position = if combatant then combatant.Root.Position else nil,
		Heading = entry.Heading,
		Reason = reason,
	})
end

-- ------------------------------------------------------------------ tick + start

local function tick()
	local t = now()
	tickArmour(t)
	if next(pits) ~= nil then
		tickPits(t)
	end
end

function KhepriService.Start()
	table.insert(CombatService.DamageFilters, filter)
	table.insert(CombatService.DamagedListeners, onDamaged)
	table.insert(CombatService.DiedListeners, onDied)
	task.spawn(function()
		while true do
			task.wait(TICK)
			local ok, err = pcall(tick)
			if not ok then
				warn("[KhepriService] tick failed:", err)
			end
		end
	end)
end

return KhepriService
