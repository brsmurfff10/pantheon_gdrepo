-- Pantheon Online gamepad controls (ONLINE.md "Launch readiness"). Movement is InputController's (left stick);
-- this module adds the rest:
--   RT Primary (held: keeps attacking) · LT Secondary · X Q · Y E · B R · RB Space (dash) ·
--   A Interact · D-pad up potion · D-pad down mount · D-pad right pick up (Keybinds.Gamepad, so every existing key
--   handler answers them) · D-pad left the window menu (WindowMenu; the stick moves the selection, A picks, B closes).
-- Aim: the right stick aims while tilted (past 0.3; the further, the further for ground areas). Untilted, abilities
-- go at AimAssist's target (an enemy in the 70-degree cone ahead, else the nearest within 45 studs), else straight
-- ahead (the way you last walked or aimed). Installed as AimController's pad source while InputMode is "Gamepad".
-- Casts go through AbilityController.TouchPress / TouchRelease (the same prediction, cooldown and request code as
-- the keys and the touch buttons). Ignored while a GUI has gamepad selection, a text box has focus, gameplay input is
-- suppressed (cutscenes) or a menu is open.
--   GamepadControls.Start()

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Controllers = script.Parent.Parent
local AbilityController = require(Controllers:WaitForChild("AbilityController"))
local AimController = require(Controllers:WaitForChild("AimController"))
local AimAssist = require(Controllers:WaitForChild("AimAssist"))
local InputController = require(Controllers:WaitForChild("InputController"))
local InputMode = require(script.Parent:WaitForChild("InputMode"))
local WindowMenu = require(script.Parent:WaitForChild("WindowMenu"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local GamepadControls = {}

local player = Players.LocalPlayer
local AIM_DEAD_ZONE = 0.3
local ASSIST_RANGE = 45
local DEFAULT_REACH = 14

local SLOT_BUTTONS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.ButtonR2] = "Primary",
	[Enum.KeyCode.ButtonL2] = "Secondary",
	[Enum.KeyCode.ButtonX] = "Q",
	[Enum.KeyCode.ButtonY] = "E",
	[Enum.KeyCode.ButtonB] = "R",
	[Enum.KeyCode.ButtonR1] = "Space",
}

local started = false
local held: { [string]: boolean } = {}
local lastDir = Vector3.new(0, 0, -1)
local rightStick = Vector2.zero

local function reach(slot: string?): number
	local definition = slot and AbilityController.SlotDefinition(slot)
	if not definition then
		return DEFAULT_REACH
	end
	return tonumber(definition.Range) or (definition.Dash and tonumber(definition.Dash.Distance)) or DEFAULT_REACH
end

-- The right stick as a world direction on the floor, camera-relative (stick up = screen up).
local function stickWorld(v: Vector2): Vector3
	local camera = workspace.CurrentCamera
	local right, forward = Vector3.xAxis, Vector3.new(0, 0, -1)
	if camera then
		local cf = camera.CFrame
		local r = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z)
		local f = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
		if f.Magnitude < 0.05 then
			f = Vector3.new(cf.UpVector.X, 0, cf.UpVector.Z)
		end
		if r.Magnitude > 0.01 then
			right = r.Unit
		end
		if f.Magnitude > 0.01 then
			forward = f.Unit
		end
	end
	local w = right * v.X + forward * v.Y
	return if w.Magnitude > 1e-3 then w.Unit else Vector3.zero
end

local function heldSlot(): string?
	for slot in held do
		return slot
	end
	return nil
end

local function padAim(root: BasePart): Vector3?
	if InputMode.Get() ~= "Gamepad" then
		return nil
	end
	local origin = root.Position
	local tilt = rightStick.Magnitude
	if tilt > AIM_DEAD_ZONE then
		local dir = stickWorld(rightStick)
		if dir.Magnitude > 0 then
			lastDir = dir
			local fraction = math.clamp((tilt - AIM_DEAD_ZONE) / (1 - AIM_DEAD_ZONE), 0.25, 1)
			return origin + dir * reach(heldSlot()) * fraction
		end
	end
	local move = InputController.GetMoveVector()
	if move.Magnitude > 0 then
		lastDir = move
	end
	local target = AimAssist.Target(origin, lastDir, ASSIST_RANGE)
	if target then
		return target
	end
	return origin + lastDir * DEFAULT_REACH
end

local function blocked(gameProcessed: boolean): boolean
	return gameProcessed
		or GuiService.SelectedObject ~= nil
		or UserInputService:GetFocusedTextBox() ~= nil
		or WindowMenu.IsOpen()
		or AbilityController.IsSuppressed()
end

local function release(slot: string, cancelled: boolean?)
	if held[slot] then
		held[slot] = nil
		AimController.Refresh()
		pcall(AbilityController.TouchRelease, slot, cancelled)
	end
end

function GamepadControls.Start()
	if started then
		return
	end
	started = true
	AimController.SetPadSource(padAim)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		local key = input.KeyCode
		if key == Enum.KeyCode.DPadLeft then
			if not gameProcessed and OnlineClient.InWorld() then
				WindowMenu.Toggle()
			end
			return
		end
		local slot = SLOT_BUTTONS[key]
		if not slot or held[slot] or blocked(gameProcessed) or not player.Character then
			return
		end
		held[slot] = true
		AimController.Refresh()
		pcall(AbilityController.TouchPress, slot)
	end)
	UserInputService.InputEnded:Connect(function(input)
		local slot = SLOT_BUTTONS[input.KeyCode]
		if slot then
			release(slot)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			rightStick = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
	-- a dropped controller or a window opening mid-hold must not leave a slot held
	UserInputService.GamepadDisconnected:Connect(function()
		for slot in table.clone(held) do
			release(slot, true)
		end
		rightStick = Vector2.zero
	end)
	player.CharacterAdded:Connect(function()
		table.clear(held)
	end)
end

return GamepadControls
