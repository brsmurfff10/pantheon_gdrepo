--!strict
-- Fixed-yaw elevated camera that follows the local character with exponential smoothing.
-- Unlocked (default) it pans toward the cursor by the cursor's offset from the screen centre;
-- Config.Camera.ToggleKey switches to a locked, character-centred view. Narrow aspect ratios
-- pull the camera back so the horizontal field of view never shrinks below the 16:9 reference.
-- While the local character is dead in a match, the camera spectates a living teammate.
-- SetOverride hands the camera to another shot (the main menu backdrop) until cleared.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local CameraController = {}

local settings = Config.Camera
local player = Players.LocalPlayer
local focus: Vector3? = nil
local followedRoot: BasePart? = nil
local unlocked = settings.UnlockedByDefault
local override: ((dt: number) -> (CFrame, number))? = nil

-- Cursor offset from the screen centre as -1..1 per axis, with a small dead zone.
local function cursorOffset(camera: Camera): Vector2
	local viewport = camera.ViewportSize
	local half = viewport / 2
	if half.X < 1 or half.Y < 1 then
		return Vector2.zero
	end
	local mouse = UserInputService:GetMouseLocation()
	local function axis(value: number): number
		local magnitude = math.clamp(math.abs(value), 0, 1)
		local scaled = math.max(magnitude - settings.LookAheadDeadzone, 0) / (1 - settings.LookAheadDeadzone)
		return math.sign(value) * scaled
	end
	return Vector2.new(axis((mouse.X - half.X) / half.X), axis((mouse.Y - half.Y) / half.Y))
end

function CameraController.IsUnlocked(): boolean
	return unlocked
end

local function isDead(model: Model): boolean
	local health = model:GetAttribute("Health")
	return typeof(health) == "number" and health <= 0
end

-- Root to follow, and whether it is our own character (only our own leans toward the cursor).
local function getSubject(): (BasePart?, boolean)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root and not isDead(character :: Model) then
		return root, true
	end
	local team = player:GetAttribute("MatchTeam")
	if team then
		for _, model in CollectionService:GetTagged("Combatant") do
			local allyRoot = model:FindFirstChild("HumanoidRootPart")
			if model ~= character and model:GetAttribute("TeamId") == team and not isDead(model) and allyRoot then
				return allyRoot :: BasePart, false
			end
		end
	end
	return root, true
end

local function update(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	if override then
		camera.CFrame, camera.FieldOfView = override(dt)
		return
	end
	camera.FieldOfView = settings.FieldOfView

	local root, isOwn = getSubject()
	local target: Vector3
	if root then
		target = Vector3.new(root.Position.X, Config.Arena.FloorY, root.Position.Z)
		if isOwn and unlocked then
			-- Fixed yaw: screen right is world +X and screen down is world +Z.
			local offset = cursorOffset(camera)
			target += Vector3.new(offset.X * settings.LookAheadX, 0, offset.Y * settings.LookAheadZ)
		end
	else
		target = focus or Vector3.new(0, Config.Arena.FloorY, 0)
	end

	-- Snap on (re)spawn instead of sweeping across the map.
	if root ~= followedRoot or focus == nil then
		followedRoot = root
		focus = target
	else
		focus = (focus :: Vector3):Lerp(target, 1 - math.exp(-settings.FollowStiffness * dt))
	end

	local viewport = camera.ViewportSize
	local aspect = viewport.X / math.max(viewport.Y, 1)
	local distanceScale = math.max(1, settings.ReferenceAspect / aspect)
	local offset = Vector3.new(0, settings.Height, settings.BackOffset) * distanceScale
	local f = focus :: Vector3
	camera.CFrame = CFrame.lookAt(f + offset, f)
end

-- `shot(dt)` returns the camera CFrame and field of view each frame; nil goes back to following the
-- character (snapping, not sweeping, onto it).
function CameraController.SetOverride(shot: ((dt: number) -> (CFrame, number))?)
	override = shot
	focus = nil
end

function CameraController.Start()
	RunService:BindToRenderStep("ArenaCamera", Enum.RenderPriority.Camera.Value + 1, update)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.KeyCode == settings.ToggleKey then
			unlocked = not unlocked
		end
	end)
end

return CameraController
