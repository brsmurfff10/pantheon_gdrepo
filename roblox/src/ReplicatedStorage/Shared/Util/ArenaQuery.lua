--!strict
-- Spatial queries against solid geometry (the Collision folders of Workspace.Arena, Lobby and Practice,
-- the Collision folders of the Trials rooms under Workspace.Trials, and Workspace.AbilityWalls: walls raised by
-- abilities, which count as geometry while they stand).
-- Identical on client and server so predicted dashes resolve to the same endpoint.

local CollectionService = game:GetService("CollectionService")

local ArenaQuery = {}

-- Trials rooms are built and torn down at runtime (Services/Trials/RealmBuilder); each room's Collision folder
-- carries this tag and joins the params while it exists. Only those folders: Workspace.Trials also holds mob
-- bodies and decor, which must never block a raycast.
local TRIALS_TAG = "TrialsCollision"

local collisionParams: RaycastParams? = nil
local terrainParams: RaycastParams? = nil

local function terrainFolders(): { Instance }
	local folders: { Instance } = {
		workspace:WaitForChild("Arena"):WaitForChild("Collision"),
		workspace:WaitForChild("Lobby"):WaitForChild("Collision"),
		workspace:WaitForChild("Practice"):WaitForChild("Collision"),
	}
	for _, folder in CollectionService:GetTagged(TRIALS_TAG) do
		if folder:IsDescendantOf(workspace) then
			table.insert(folders, folder)
		end
	end
	return folders
end

-- A Trials room came or went: refresh the cached params in place (callers may hold on to them).
local function refreshTrials()
	if collisionParams then
		local folders = terrainFolders()
		local walls = workspace:FindFirstChild("AbilityWalls")
		if walls then
			table.insert(folders, walls)
		end
		collisionParams.FilterDescendantsInstances = folders
	end
	if terrainParams then
		terrainParams.FilterDescendantsInstances = terrainFolders()
	end
end
CollectionService:GetInstanceAddedSignal(TRIALS_TAG):Connect(refreshTrials)
CollectionService:GetInstanceRemovedSignal(TRIALS_TAG):Connect(refreshTrials)

function ArenaQuery.GetCollisionParams(): RaycastParams
	if not collisionParams then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		local folders = terrainFolders()
		table.insert(folders, workspace:WaitForChild("AbilityWalls"))
		params.FilterDescendantsInstances = folders
		collisionParams = params
	end
	return collisionParams :: RaycastParams
end

-- The arena's own geometry only, without ability walls (for something passing under them: a burrow).
function ArenaQuery.GetTerrainParams(): RaycastParams
	if not terrainParams then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = terrainFolders()
		terrainParams = params
	end
	return terrainParams :: RaycastParams
end

-- Furthest point along a planar unit direction (up to distance) that a sphere of `radius`
-- can reach from origin without entering arena geometry.
function ArenaQuery.ResolveSweep(origin: Vector3, direction: Vector3, distance: number, radius: number): Vector3
	local result = workspace:Spherecast(origin, radius, direction * distance, ArenaQuery.GetCollisionParams())
	if result then
		return origin + direction * math.max(result.Distance - 0.05, 0)
	end
	return origin + direction * distance
end

-- Destination of a dash/blink ability. DirectionalDash always uses the full Distance;
-- TargetedDash stops at the cursor if it is closer. Walls clamp both.
function ArenaQuery.ResolveDash(definition: any, origin: Vector3, direction: Vector3, aimPoint: Vector3, characterRadius: number): Vector3
	local dash = definition.Dash
	local distance = dash.Distance
	if definition.Targeting == "TargetedDash" then
		local offset = Vector3.new(aimPoint.X - origin.X, 0, aimPoint.Z - origin.Z)
		distance = math.min(offset.Magnitude, distance)
	end
	return ArenaQuery.ResolveSweep(origin, direction, distance, characterRadius)
end

-- Extra radius of a body wider than the default hitbox (attribute HitboxRadius: Trials' big mobs and bosses).
-- 0 for champions, so their dashes collide exactly as before.
local DEFAULT_HITBOX = 1.68 -- Config.Combat.HitboxRadius (kept in sync; ArenaQuery stays dependency-free)
local function hitboxBonus(instance: Instance): number
	local radius = instance:GetAttribute("HitboxRadius")
	return if type(radius) == "number" then math.max(radius - DEFAULT_HITBOX, 0) else 0
end

-- First tagged combatant (passing `filter`) whose planar circle of `radius` the path from origin
-- along direction would touch within `length`. Returns (model, distance) or nil. `positionOf` (optional)
-- gives where to test each one (the server: where the caster's client saw them).
function ArenaQuery.FirstCombatantOnPath(
	origin: Vector3,
	direction: Vector3,
	length: number,
	radius: number,
	filter: (Model) -> boolean,
	positionOf: ((Model, BasePart) -> Vector3)?
): (Model?, number?)
	local bestModel, bestDistance = nil, nil
	for _, instance in CollectionService:GetTagged("Combatant") do
		local root = instance:FindFirstChild("HumanoidRootPart")
		if instance:IsA("Model") and root and root:IsA("BasePart") and filter(instance) then
			local position = if positionOf then positionOf(instance, root) else root.Position
			local fx, fz = origin.X - position.X, origin.Z - position.Z
			local reach = radius + hitboxBonus(instance)
			local c = fx * fx + fz * fz - reach * reach
			local t: number? = nil
			if c <= 0 then
				t = 0
			else
				local b = fx * direction.X + fz * direction.Z
				local discriminant = b * b - c
				if discriminant >= 0 then
					local hit = -b - math.sqrt(discriminant)
					if hit >= 0 and hit <= length then
						t = hit
					end
				end
			end
			if t and (bestDistance == nil or t < bestDistance) then
				bestModel, bestDistance = instance, t
			end
		end
	end
	return bestModel, bestDistance
end

-- Where a colliding dash (Dash.Collide) stops: just short of the first enemy on its wall-clamped
-- path. Returns (destination, hitModel?, carry?). `isEnemy` decides which combatants block the dash.
-- With Collide.Carry the dash continues past the enemy; carry = { Contact (studs to the contact
-- point), Travel (how far the enemy is carried, shortened by walls) }. `positionOf` as FirstCombatantOnPath.
function ArenaQuery.ResolveCollidingDash(
	definition: any,
	origin: Vector3,
	direction: Vector3,
	aimPoint: Vector3,
	characterRadius: number,
	hitboxRadius: number,
	isEnemy: (Model) -> boolean,
	positionOf: ((Model, BasePart) -> Vector3)?
): (Vector3, Model?)
	local destination = ArenaQuery.ResolveDash(definition, origin, direction, aimPoint, characterRadius)
	if not definition.Dash.Collide then
		return destination, nil
	end
	local length = Vector3.new(destination.X - origin.X, 0, destination.Z - origin.Z).Magnitude
	local hitModel, distance = ArenaQuery.FirstCombatantOnPath(origin, direction, length, hitboxRadius + characterRadius * 0.5, isEnemy, positionOf)
	if hitModel and distance then
		local contact = origin + direction * math.max(distance - 0.2, 0)
		local carry = definition.Dash.Collide.Carry
		local root = hitModel:FindFirstChild("HumanoidRootPart")
		if carry and root and root:IsA("BasePart") then
			-- Carry: the dash keeps going through the contact point, driving the enemy ahead of it as
			-- far as Carry.Distance or until a wall stops the enemy.
			local stop = ArenaQuery.ResolveSweep(root.Position, direction, carry.Distance, characterRadius)
			local travel = Vector3.new(stop.X - root.Position.X, 0, stop.Z - root.Position.Z).Magnitude
			return contact + direction * travel, hitModel, { Contact = math.max(distance - 0.2, 0), Travel = travel }
		end
		return contact, hitModel
	end
	return destination, nil
end

-- How long a dash takes to reach `destination`. Normally Dash.Duration. A colliding dash keeps the same
-- speed (Distance / Duration) for its actual path: a carrying one runs past its nominal Distance, and
-- any can be cut short by the enemy it hits or a wall.
function ArenaQuery.DashDuration(definition: any, origin: Vector3, destination: Vector3): number
	local dash = definition.Dash
	local swing = dash.Swing
	if type(swing) == "table" then
		-- Silk Swing: a zip of varying length at a set speed
		local length = Vector3.new(destination.X - origin.X, 0, destination.Z - origin.Z).Magnitude
		return math.max(length / swing.Speed, dash.Duration * 0.5)
	end
	if not dash.Collide then
		return dash.Duration
	end
	local length = Vector3.new(destination.X - origin.X, 0, destination.Z - origin.Z).Magnitude
	return dash.Duration * math.max(length / dash.Distance, 0.2)
end

-- True if the straight segment from a to b crosses arena geometry (ignoring ability walls if underWalls).
function ArenaQuery.IsBlocked(a: Vector3, b: Vector3, underWalls: boolean?): boolean
	local params = if underWalls then ArenaQuery.GetTerrainParams() else ArenaQuery.GetCollisionParams()
	return workspace:Raycast(a, b - a, params) ~= nil
end

return ArenaQuery
