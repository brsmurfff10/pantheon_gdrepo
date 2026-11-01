--!strict
-- Projects the mouse onto the horizontal plane at the character's root height to get the aim point.
-- Plane projection (instead of raycasting the world) keeps aim independent of obstacles and decor.
-- Facing is applied through the server-created AimAlign constraint; aiming never moves the character.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Geometry = require(Shared:WaitForChild("Util"):WaitForChild("Geometry"))

local AimController = {}

local player = Players.LocalPlayer
local aimPoint: Vector3? = nil
local aimDirection = Vector3.new(0, 0, -1)
local indicator: Part

local function createIndicator(): Part
	local part = Instance.new("Part")
	part.Name = "LocalAimIndicator"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = Color3.fromRGB(235, 235, 255)
	part.Transparency = 0.55
	part.Size = Vector3.new(0.35, 0.05, Config.Aim.IndicatorLength)
	part.Parent = workspace
	return part
end

local function update()
	local camera = workspace.CurrentCamera
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not camera or not humanoid or not root or humanoid.Health <= 0 then
		aimPoint = nil
		indicator.Transparency = 1
		return
	end

	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	local hit = Geometry.IntersectRayWithPlaneY(ray.Origin, ray.Direction, root.Position.Y)
	if hit then
		aimPoint = hit
		local flat = Geometry.Flatten(hit - root.Position)
		if flat.Magnitude > 0.05 then
			aimDirection = flat.Unit
		end
	end

	-- Petrified (or gilded) characters are frozen in place, facing included.
	local petrified = false
	for _, status in { "Status_Petrified", "Status_Gilded" } do
		local untilTime = character:GetAttribute(status)
		if typeof(untilTime) == "number" and untilTime > workspace:GetServerTimeNow() then
			petrified = true
		end
	end
	local align = root:FindFirstChild("AimAlign")
	if align and align:IsA("AlignOrientation") and not petrified then
		align.CFrame = CFrame.lookAt(Vector3.zero, aimDirection)
	end

	local floorY = Config.Arena.FloorY + 0.06
	local start = Vector3.new(root.Position.X, floorY, root.Position.Z)
		+ aimDirection * (Config.Aim.IndicatorStartOffset + Config.Aim.IndicatorLength / 2)
	indicator.CFrame = CFrame.lookAt(start, start + aimDirection)
	indicator.Transparency = 0.55
end

-- World point under the cursor on the root-height plane, or nil when unavailable.
function AimController.GetAimPoint(): Vector3?
	return aimPoint
end

-- Unit planar direction from the character toward the cursor.
function AimController.GetAimDirection(): Vector3
	return aimDirection
end

function AimController.Start()
	indicator = createIndicator()
	-- After the camera so the mouse ray uses this frame's camera CFrame.
	RunService:BindToRenderStep("ArenaAim", Enum.RenderPriority.Camera.Value + 2, update)
end

return AimController
