-- Skadi, the Frostcaller: the ice ground every peer reads the same way (server, players' own clients, bots).
-- (Port of pantheon/scripts/shared/skadi_logic.gd.)
--
-- Ice areas replicate as the caster's attribute "IceAreas": a string "x,z,r,ends;x,z,r,ends;..." (attributes
-- cannot hold arrays), ends in workspace:GetServerTimeNow(). SkadiService writes it: the Glacial Shard patch,
-- the Avalanche Step trail (a row of circles) and the Fimbulwinter blizzard.
--   Enemies on ice SLIDE: their velocity only eases toward what they want (MovementController calls
--   GroundVelocity every frame for the local character), so starting, stopping and turning are sluggish:
--   ENEMY_GRIP per second, never faster than they could walk (a stun stops them at once: MoveSpeed 0).
--   Skadi on her own ice moves SELF_SPEED faster (SkadiService sets CharacterStateService's ground multiplier).
--   Glide from ice: Dash.Distance becomes Glide.IceDistance (DashDefinition, read by DashController and the
--   server's dash handler). Avalanche Step's Dash.Away is applied by those callers directly.

local CollectionService = game:GetService("CollectionService")

local SkadiLogic = {}

SkadiLogic.ENEMY_GRIP = 3.2 -- 1/s: how fast an enemy's velocity catches up with what they want on Skadi's ice
SkadiLogic.SELF_SPEED = 1.25

export type Area = { X: number, Z: number, R: number, Ends: number, Team: any, Owner: Model }

local CACHE_FOR = 1 / 120 -- seconds a scan of the areas is reused (the Godot build caches per physics frame)
local cachedAt = -1
local cached: { Area } = {}

-- The slide each body is moving at (GroundVelocity), by model.
local slide: { [Model]: Vector3 } = setmetatable({}, { __mode = "k" }) :: any

-- Encodes a list of {x, z, r, ends} circles for the IceAreas attribute (SkadiService).
function SkadiLogic.Encode(list: { { number } }): string?
	if #list == 0 then
		return nil
	end
	local parts = table.create(#list)
	for i, a in list do
		parts[i] = string.format("%.2f,%.2f,%.2f,%.3f", a[1], a[2], a[3], a[4])
	end
	return table.concat(parts, ";")
end

-- Decodes an IceAreas attribute into {x, z, r, ends} circles.
function SkadiLogic.Decode(value: any): { { number } }
	local out = {}
	if type(value) ~= "string" then
		return out
	end
	for entry in string.gmatch(value, "[^;]+") do
		local x, z, r, e = string.match(entry, "^([^,]+),([^,]+),([^,]+),([^,]+)$")
		local nx, nz, nr, ne = tonumber(x), tonumber(z), tonumber(r), tonumber(e)
		if nx and nz and nr and ne then
			table.insert(out, { nx, nz, nr, ne })
		end
	end
	return out
end

-- Every live ice area now: { X, Z, R, Ends, Team, Owner } (cached for a moment).
function SkadiLogic.Areas(): { Area }
	local clock = os.clock()
	if clock - cachedAt < CACHE_FOR then
		return cached
	end
	cachedAt = clock
	cached = {}
	local now = workspace:GetServerTimeNow()
	for _, model in CollectionService:GetTagged("Combatant") do
		if not model:IsA("Model") or model:GetAttribute("ChampionId") ~= "Skadi" then
			continue
		end
		local value = model:GetAttribute("IceAreas")
		if value == nil then
			continue
		end
		local team = model:GetAttribute("TeamId")
		for _, a in SkadiLogic.Decode(value) do
			if a[4] > now then
				table.insert(cached, { X = a[1], Z = a[2], R = a[3], Ends = a[4], Team = team, Owner = model })
			end
		end
	end
	return cached
end

-- Whether `position` is on ice: owner given = only that Skadi's ice; team given = only ice of that team
-- (else any).
function SkadiLogic.OnIce(position: Vector3, owner: Model?, team: any?): boolean
	for _, a in SkadiLogic.Areas() do
		if owner ~= nil and a.Owner ~= owner then
			continue
		end
		if team ~= nil and a.Team ~= team then
			continue
		end
		local dx, dz = position.X - a.X, position.Z - a.Z
		if dx * dx + dz * dz <= a.R * a.R then
			return true
		end
	end
	return false
end

local function rootPosition(model: Model): Vector3?
	local root = model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root.Position else nil
end

-- Whether `model` stands on an enemy Skadi's ice (it slides).
function SkadiLogic.OnEnemyIce(model: Model): boolean
	local areas = SkadiLogic.Areas()
	if #areas == 0 then
		return false
	end
	local position = rootPosition(model)
	if not position then
		return false
	end
	local team = model:GetAttribute("TeamId")
	for _, a in areas do
		if a.Team == team then
			continue
		end
		local dx, dz = position.X - a.X, position.Z - a.Z
		if dx * dx + dz * dz <= a.R * a.R then
			return true
		end
	end
	return false
end

-- The velocity a body actually moves at this frame, given the one it wants: on an enemy's ice it eases toward
-- `wanted` (momentum), capped at the body's walk speed (attribute MoveSpeed); anywhere else it is `wanted` at
-- once. Keeps each body's slide in a table keyed by its model.
function SkadiLogic.GroundVelocity(model: Model, wanted: Vector3, dt: number): Vector3
	if model:GetAttribute("Summon") == true or not SkadiLogic.OnEnemyIce(model) then
		slide[model] = wanted
		return wanted
	end
	local moveSpeed = model:GetAttribute("MoveSpeed")
	local cap = math.max(if typeof(moveSpeed) == "number" then moveSpeed else 0, 0)
	if cap <= 0.01 then
		slide[model] = Vector3.zero
		return Vector3.zero
	end
	local current = slide[model] or wanted
	local v = current:Lerp(wanted, 1 - math.exp(-SkadiLogic.ENEMY_GRIP * dt))
	if v.Magnitude > cap then
		v = v.Unit * cap
	end
	slide[model] = v
	return v
end

-- A dash's direction: Avalanche Step goes directly away from the cursor.
function SkadiLogic.DashDirection(definition, direction: Vector3): Vector3
	if definition.Dash and definition.Dash.Away then
		return -direction
	end
	return direction
end

-- Glide from ice (her own team's): the long version (Glide.IceDistance in Glide.IceDuration). Returns the
-- definition to dash with: a copy with OnIce = true from ice, else the definition itself.
function SkadiLogic.DashDefinition(definition, caster: Model?, origin: Vector3)
	local glide = definition.Glide
	if type(glide) ~= "table" or caster == nil or caster.Parent == nil then
		return definition
	end
	if not SkadiLogic.OnIce(origin, nil, caster:GetAttribute("TeamId")) then
		return definition
	end
	-- definitions are frozen: copy the definition and its Dash
	local copy = table.clone(definition)
	local dash = table.clone(definition.Dash)
	dash.Distance = glide.IceDistance
	dash.Duration = glide.IceDuration or dash.Duration
	copy.Dash = dash
	copy.OnIce = true
	return copy
end

return SkadiLogic
