-- Tamamo, the Foxfire Trickster: the maths every peer reads the same way (the server, her own client, the FX).
-- (Port of pantheon/scripts/shared/tamamo_logic.gd.)
--
-- NINE TAILS: attribute "Tails" (number) on her (and mirrored on her Mirror Fox). Abilities with "Tails": n cost
--   n; a cast needing more than she has is refused ("NoTails": AbilityService and AbilityController both check).
-- WISP STEER (ProjectileService applies it every step BEFORE moving; TamamoFx replays the same rule from the
--   ProjectileSpawned event's Steer { Point: Vector3, Rate: rad/s, Stop: studs }):
--     while not Done: to = flat(Point - position); if |to| <= Stop -> Done; else d = signed planar angle from the
--     direction to `to`; if |d| > 100 deg -> Done; else the direction turns toward `to` by min(|d|, Rate * dt).
--   Once Done it flies straight for good (SteerStep writes Done into the table it is given, so pass each
--   projectile its own copy). A client replaying at another frame rate lands within a few hundredths of a stud
--   of the server's path.
-- MIRROR FOX: attributes can't hold Instances, so the link is a number: her attribute "MirrorFox" = an id while
--   a clone lives, and the clone (a combatant in Workspace.Summons) carries attribute "Decoy" = the same id.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))

local TamamoLogic = {}

local STEER_GIVE_UP = math.rad(100) -- the point is behind the wisp: it has passed it
local DEFAULT_PASSIVE = { Max = 9, Regen = 3, PierceAt = 6 }

function TamamoLogic.Passive()
	local tamamo = ChampionDefinitions.Tamamo
	local passive = tamamo and tamamo.Passive
	return (passive and passive.NineTails) or DEFAULT_PASSIVE
end

function TamamoLogic.MaxTails(): number
	return TamamoLogic.Passive().Max or 9
end

function TamamoLogic.PierceAt(): number
	return TamamoLogic.Passive().PierceAt or 6
end

function TamamoLogic.RegenTime(): number
	return TamamoLogic.Passive().Regen or 3
end

-- The tails `model` has (attribute Tails; 0 for anyone else).
function TamamoLogic.Tails(model: Instance?): number
	if typeof(model) ~= "Instance" then
		return 0
	end
	local n = model:GetAttribute("Tails")
	return if typeof(n) == "number" then math.floor(n) else 0
end

-- What casting `definition` costs in tails (0 for abilities without "Tails").
function TamamoLogic.Cost(definition): number
	local n = definition and definition.Tails
	return if typeof(n) == "number" then n else 0
end

-- Whether `model` can pay for `definition` now.
function TamamoLogic.CanPay(model: Instance?, definition): boolean
	local n = TamamoLogic.Cost(definition)
	return n <= 0 or TamamoLogic.Tails(model) >= n
end

-- Whether her wisps pierce at this many tails.
function TamamoLogic.Pierces(tailCount: number): boolean
	return tailCount >= TamamoLogic.PierceAt()
end

-- Whether `model` is someone's Mirror Fox.
function TamamoLogic.IsDecoy(model: Instance?): boolean
	return typeof(model) == "Instance" and model:GetAttribute("Decoy") ~= nil
end

local function living(model: Instance): boolean
	if not model.Parent or model:GetAttribute("Dead") == true then
		return false
	end
	local health = model:GetAttribute("Health")
	return typeof(health) ~= "number" or health > 0
end

-- Her Mirror Fox if one lives (in Workspace, not dead), else nil. Works on every peer.
function TamamoLogic.LiveClone(model: Instance?): Model?
	if typeof(model) ~= "Instance" then
		return nil
	end
	local id = model:GetAttribute("MirrorFox")
	local folder = workspace:FindFirstChild("Summons")
	if id == nil or not folder then
		return nil
	end
	for _, child in folder:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("Decoy") == id and living(child) then
			return child
		end
	end
	return nil
end

-- The Tamamo whose Mirror Fox `clone` is (the combatant whose MirrorFox matches its Decoy), or nil.
function TamamoLogic.DecoyOwner(clone: Instance?): Model?
	if typeof(clone) ~= "Instance" then
		return nil
	end
	local id = clone:GetAttribute("Decoy")
	if id == nil then
		return nil
	end
	for _, model in CollectionService:GetTagged("Combatant") do
		if model ~= clone and model:IsA("Model") and model:GetAttribute("MirrorFox") == id then
			return model
		end
	end
	return nil
end

local function flatUnit(v: Vector3, fallback: Vector3?): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude > 1e-4 then
		return f.Unit
	end
	return fallback or Vector3.new(0, 0, -1)
end

-- The direction a wisp leaves in: the aim direction turned by +-LaunchAngle (side = +1 / -1) about the vertical.
function TamamoLogic.LaunchDirection(aimDirection: Vector3, side: number, launchAngleDeg: number): Vector3
	local rotated = CFrame.fromAxisAngle(Vector3.yAxis, math.rad(launchAngleDeg) * side):VectorToWorldSpace(flatUnit(aimDirection))
	return flatUnit(rotated)
end

-- Wraps an angle into [-pi, pi).
local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

-- One steer step (see the header). `steer`: { Point, Rate, Stop, Done? }; returns the new planar unit direction
-- and marks steer.Done once it stops turning.
function TamamoLogic.SteerStep(direction: Vector3, position: Vector3, steer, dt: number): Vector3
	if steer.Done == true then
		return direction
	end
	local point: Vector3 = steer.Point
	local to = Vector3.new(point.X - position.X, 0, point.Z - position.Z)
	if to.Magnitude <= (steer.Stop or 2) then
		steer.Done = true
		return direction
	end
	local a = math.atan2(direction.Z, direction.X)
	local d = wrapAngle(math.atan2(to.Z, to.X) - a)
	if math.abs(d) > STEER_GIVE_UP then
		steer.Done = true
		return direction
	end
	local turn = (steer.Rate or 0) * dt
	local n = a + math.clamp(d, -turn, turn)
	return Vector3.new(math.cos(n), 0, math.sin(n))
end

-- The three lantern points (on the floor) of Kitsune-bi round `centre`, one pointing along `direction`.
function TamamoLogic.LanternPoints(centre: Vector3, direction: Vector3, radius: number): { Vector3 }
	local out = {}
	local d = flatUnit(direction)
	for i = 0, 2 do
		local v = CFrame.fromAxisAngle(Vector3.yAxis, 2 * math.pi * i / 3):VectorToWorldSpace(d) * radius
		table.insert(out, Vector3.new(centre.X + v.X, Config.Arena.FloorY, centre.Z + v.Z))
	end
	return out
end

return TamamoLogic
