--!strict
-- Translates raw device input into gameplay intents.
-- Movement is expressed in world space: the camera has a fixed yaw looking toward -Z,
-- so screen-up is world -Z and screen-right is world +X.
-- Gamepad/touch sources can be added here without touching consumers.

local UserInputService = game:GetService("UserInputService")

local InputController = {}

local MOVE_KEYS: { [Enum.KeyCode]: Vector3 } = {
	[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
}

-- Unit-length (or zero) planar move direction. Diagonals are normalised.
function InputController.GetMoveVector(): Vector3
	if UserInputService:GetFocusedTextBox() then
		return Vector3.zero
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
	return direction.Unit
end

return InputController
