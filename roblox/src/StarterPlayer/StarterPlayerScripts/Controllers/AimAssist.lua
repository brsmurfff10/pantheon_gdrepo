--!strict
-- Aim assist for touch and gamepad (ONLINE.md "Launch readiness"): which enemy an un-aimed cast goes at.
-- An enemy inside the facing cone wins over a nearer one behind you, so tapping an ability in a crowd fires where
-- you are looking; with nothing in the cone, the nearest enemy in range; else nil (the caller aims straight ahead).
-- Enemies are living, visible "Combatant" models of another TeamId than the local character's.
--   AimAssist.Target(origin, facing, range, coneDegrees?) -> Vector3?   (cone default 70: +-35 degrees)

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")

local AimAssist = {}

local player = Players.LocalPlayer

local function statusActive(model: Model, status: string): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > workspace:GetServerTimeNow()
end

function AimAssist.Target(origin: Vector3, facing: Vector3?, range: number, coneDegrees: number?): Vector3?
	local character = player.Character
	local myTeam = character and character:GetAttribute("TeamId")
	local flatFacing = if facing then Vector3.new(facing.X, 0, facing.Z) else Vector3.zero
	local useCone = flatFacing.Magnitude > 1e-3
	local cosHalf = math.cos(math.rad((coneDegrees or 70) / 2))
	if useCone then
		flatFacing = flatFacing.Unit
	end
	local bestCone, bestConePoint = range, nil
	local bestAny, bestAnyPoint = range, nil
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:IsA("Model") and model ~= character and model:GetAttribute("TeamId") ~= myTeam
			and (tonumber(model:GetAttribute("Health")) or 0) > 0 and not statusActive(model, "Invisible")
		then
			local root = model:FindFirstChild("HumanoidRootPart")
			local point = if root and root:IsA("BasePart") then root.Position else model:GetPivot().Position
			local flat = Vector3.new(point.X - origin.X, 0, point.Z - origin.Z)
			local d = flat.Magnitude
			if d < bestAny then
				bestAny, bestAnyPoint = d, point
			end
			if useCone and d < bestCone and d > 1e-3 and flat.Unit:Dot(flatFacing) >= cosHalf then
				bestCone, bestConePoint = d, point
			end
		end
	end
	return bestConePoint or bestAnyPoint
end

return AimAssist
