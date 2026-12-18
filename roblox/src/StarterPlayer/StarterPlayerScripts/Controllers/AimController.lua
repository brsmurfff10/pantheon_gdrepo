--!strict
-- Projects the mouse onto the horizontal plane at the character's root height to get the aim point.
-- Plane projection (instead of raycasting the world) keeps aim independent of obstacles and decor.
-- Facing is applied through the server-created AimAlign constraint; aiming never moves the character.
-- Touch: MobileControls installs an aim source (SetAimSource) that gives the aim point instead of the mouse
-- (a dragged ability button, the nearest enemy, or the way the character walks), and calls Refresh before a
-- touch cast so the cast uses this moment's aim rather than last frame's.
-- Click-to-move (Online/ClickToMove) installs an aim override (SetAimOverride) while it attacks a clicked enemy,
-- so the Primary goes at the enemy rather than wherever the cursor drifted; it wins over the aim source and mouse.
-- The mouse ray is the camera's own (ViewportPointToRay), so aiming is right at any camera yaw or projection.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Geometry = require(Shared:WaitForChild("Util"):WaitForChild("Geometry"))

local AimController = {}

-- Set by MovementController (which requires this module): the Rolling Sun heading, or nil.
local rollHeading: (() -> Vector3?)? = nil
function AimController.SetRollHeadingSource(source: () -> Vector3?)
	rollHeading = source
end

-- Set by MobileControls while its controls are up: the world aim point, or nil to use the mouse.
local aimSource: ((root: BasePart) -> Vector3?)? = nil
function AimController.SetAimSource(source: ((root: BasePart) -> Vector3?)?)
	aimSource = source
end

-- Set by Online/GamepadControls: the right stick / aim assist point while the player uses a gamepad, else nil.
local padSource: ((root: BasePart) -> Vector3?)? = nil
function AimController.SetPadSource(source: ((root: BasePart) -> Vector3?)?)
	padSource = source
end

-- Set by ClickToMove while it attacks a clicked enemy: the world aim point, or nil to fall through.
local aimOverride: ((root: BasePart) -> Vector3?)? = nil
function AimController.SetAimOverride(source: ((root: BasePart) -> Vector3?)?)
	aimOverride = source
end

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

	local hit: Vector3? = nil
	if aimOverride then
		local ok, point = pcall(aimOverride, root)
		if ok and typeof(point) == "Vector3" then
			hit = Vector3.new(point.X, root.Position.Y, point.Z)
		end
	end
	if not hit and padSource then
		local ok, point = pcall(padSource, root)
		if ok and typeof(point) == "Vector3" then
			hit = Vector3.new(point.X, root.Position.Y, point.Z)
		end
	end
	if not hit and aimSource then
		local ok, point = pcall(aimSource, root)
		if ok and typeof(point) == "Vector3" then
			hit = Vector3.new(point.X, root.Position.Y, point.Z)
		end
	end
	if not hit then
		local mouse = UserInputService:GetMouseLocation()
		local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
		hit = Geometry.IntersectRayWithPlaneY(ray.Origin, ray.Direction, root.Position.Y)
	end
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
		-- Khepri's Rolling Sun: the body faces the way the ball rolls, not the cursor
		local roll = rollHeading and rollHeading()
		align.CFrame = CFrame.lookAt(Vector3.zero, roll or aimDirection)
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

-- Recomputes the aim now (touch casts happen in input events, between frames).
function AimController.Refresh()
	if indicator then
		update()
	end
end

function AimController.Start()
	indicator = createIndicator()
	-- After the camera so the mouse ray uses this frame's camera CFrame.
	RunService:BindToRenderStep("ArenaAim", Enum.RenderPriority.Camera.Value + 2, update)
end

return AimController
