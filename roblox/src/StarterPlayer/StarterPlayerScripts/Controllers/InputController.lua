--!strict
-- Translates raw device input into gameplay intents.
-- Movement is expressed in world space and is camera-relative: W is screen-up. At the arena's yaw 0 the camera
-- looks toward -Z, so screen-up is world -Z and screen-right is world +X (unchanged, no rotation is applied); in the
-- world (CameraController.GetYaw() = 45) the keys are turned by the camera's yaw.
-- Gamepad/touch sources can be added here without touching consumers. Touch: MobileControls feeds its
-- thumbstick in through SetTouchMove, already in world space (it converts with the camera's own CFrame, so it is
-- camera-relative at any yaw and is not turned again here), and it wins over the keys while held.

local UserInputService = game:GetService("UserInputService")

local CameraController = require(script.Parent.CameraController)

local InputController = {}

local MOVE_KEYS: { [Enum.KeyCode]: Vector3 } = {
	[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
}

local touchMove = Vector3.zero

-- The on-screen thumbstick's direction in world space (zero when released). Only its direction is used.
function InputController.SetTouchMove(direction: Vector3)
	local flat = Vector3.new(direction.X, 0, direction.Z)
	touchMove = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.zero
end

-- Screens that take WASD for themselves (Pantheon Online's photo mode pans its camera with them) stop the hero
-- moving while they are on: SetBlocked(key, true) / SetBlocked(key, false).
local blocked: { [string]: boolean } = {}
function InputController.SetBlocked(key: string, on: boolean)
	blocked[key] = if on then true else nil
end

-- Unit-length (or zero) planar move direction. Diagonals are normalised.
function InputController.GetMoveVector(): Vector3
	if next(blocked) ~= nil or UserInputService:GetFocusedTextBox() then
		return Vector3.zero
	end
	if touchMove ~= Vector3.zero then
		return touchMove
	end
	local direction = Vector3.zero
	for keyCode, vector in MOVE_KEYS do
		if UserInputService:IsKeyDown(keyCode) then
			direction += vector
		end
	end
	if direction.Magnitude < 1e-3 then
		return Vector3.zero
	end
	local yaw = CameraController.GetYaw()
	if yaw ~= 0 then
		direction = CFrame.Angles(0, math.rad(yaw), 0):VectorToWorldSpace(direction)
	end
	return direction.Unit
end

return InputController
