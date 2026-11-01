--!strict
-- Drives the local Humanoid from InputController. Movement is immediate: the character starts,
-- stops and changes direction on the frame the input changes, with no acceleration or drift.
-- Default Roblox controls are disabled via StarterPlayer.DevComputerMovementMode = Scriptable.
-- Speed cap comes from the character's server-set "MoveSpeed" attribute; the server validates the result.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local InputController = require(script.Parent.InputController)
local DashController = require(script.Parent.DashController)

local MovementController = {}

local player = Players.LocalPlayer
local planarVelocity = Vector3.zero -- studs/s, the velocity we are asking the Humanoid for
local heldUntil = 0 -- os.clock(): stand still until then (Hold), before the server's root reaches us

local function onCharacterAdded(character: Model)
	planarVelocity = Vector3.zero
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	-- Humanoid states run on the owning client, so they are disabled here.
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
end

local function update()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		planarVelocity = Vector3.zero
		return
	end
	-- Dashes own the character's motion for their whole duration.
	if DashController.IsActive() or os.clock() < heldUntil then
		planarVelocity = Vector3.zero
		humanoid:Move(Vector3.zero, false)
		return
	end

	local moveSpeed = character:GetAttribute("MoveSpeed")
	local maxSpeed = math.max(if typeof(moveSpeed) == "number" then moveSpeed else Config.Movement.WalkSpeed, 0)
	planarVelocity = InputController.GetMoveVector() * maxSpeed
	local speed = planarVelocity.Magnitude

	if speed < 0.05 then
		planarVelocity = Vector3.zero
		humanoid:Move(Vector3.zero, false)
	else
		humanoid.WalkSpeed = speed
		humanoid:Move(planarVelocity / speed, false)
	end
end

-- Stops the character on this frame for `duration` seconds, for a root the server applies a moment later
-- (a Burrow surfacing), so we stop where we pressed rather than a ping further on.
function MovementController.Hold(duration: number)
	heldUntil = math.max(heldUntil, os.clock() + duration)
end

function MovementController.GetPlanarVelocity(): Vector3
	return planarVelocity
end

function MovementController.Start()
	player.CharacterAdded:Connect(onCharacterAdded)
	if player.Character then
		task.spawn(onCharacterAdded, player.Character)
	end
	RunService:BindToRenderStep("ArenaMovement", Enum.RenderPriority.Input.Value + 1, update)
end

return MovementController
