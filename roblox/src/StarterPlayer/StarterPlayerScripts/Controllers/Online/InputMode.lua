-- Pantheon Online input mode (ONLINE.md "Launch readiness"): which controls the player is using right now, from
-- UserInputService.PreferredInput (never TouchEnabled / LastInputType guesses, which misfire on hybrid devices).
-- Prompts, tips and the touch / gamepad layers read it and re-render on Changed.
--   InputMode.Get() -> "Keyboard" | "Gamepad" | "Touch"
--   InputMode.Changed: Signal (mode)
--   InputMode.Label(action) -> string   the control for an action in the current mode, for hint text:
--     "Move", "Attack", "Secondary", "Abilities", "Interact", "Map", "Quests", "Menu", "Mount", "Potion"
-- Studio: workspace attribute "DebugInputMode" = "Touch" | "Gamepad" | "Keyboard" forces a mode (DebugMobileControls =
-- true counts as Touch), so the touch / gamepad layouts can be checked without an emulator.

local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))

local InputMode = {}
InputMode.Changed = Signal.new()

local IS_STUDIO = RunService:IsStudio()
local current = "Keyboard"

local LABELS: { [string]: { [string]: string } } = {
	Keyboard = {
		Move = "W A S D",
		Attack = "Left mouse",
		Secondary = "Right mouse",
		Abilities = "Q, E, R and Space",
		Interact = "F",
		Map = "M",
		Quests = "L",
		Menu = "the MENU button",
		Mount = "X",
		Potion = "the potion key",
	},
	Gamepad = {
		Move = "the left stick",
		Attack = "RT",
		Secondary = "LT",
		Abilities = "X, Y, B and RB",
		Interact = "A",
		Map = "the View button",
		Quests = "the View button",
		Menu = "the Menu button",
		Mount = "D-pad down",
		Potion = "D-pad up",
	},
	Touch = {
		Move = "the stick on the left",
		Attack = "the big attack button",
		Secondary = "the button beside it",
		Abilities = "the round buttons (drag one to aim)",
		Interact = "the TALK button",
		Map = "the MAP button",
		Quests = "the QUESTS button",
		Menu = "the menu buttons on top",
		Mount = "the MOUNT button",
		Potion = "the potion button",
	},
}

local function compute(): string
	if IS_STUDIO then
		local forced = workspace:GetAttribute("DebugInputMode")
		if forced == "Touch" or forced == "Gamepad" or forced == "Keyboard" then
			return forced
		end
		if workspace:GetAttribute("DebugMobileControls") == true then
			return "Touch"
		end
	end
	local ok, preferred = pcall(function()
		return (UserInputService :: any).PreferredInput
	end)
	if ok and preferred then
		if preferred == Enum.PreferredInput.Touch then
			return "Touch"
		elseif preferred == Enum.PreferredInput.Gamepad then
			return "Gamepad"
		end
		return "Keyboard"
	end
	-- engine without PreferredInput: a touch-only device is Touch
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	end
	return "Keyboard"
end

local function refresh()
	local mode = compute()
	if mode ~= current then
		current = mode
		InputMode.Changed:Fire(mode)
	end
end

function InputMode.Get(): string
	return current
end

function InputMode.Label(action: string): string
	local set = LABELS[current] or LABELS.Keyboard
	return set[action] or LABELS.Keyboard[action] or action
end

current = compute()
pcall(function()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(refresh)
end)
if IS_STUDIO then
	workspace:GetAttributeChangedSignal("DebugInputMode"):Connect(refresh)
	workspace:GetAttributeChangedSignal("DebugMobileControls"):Connect(refresh)
end

return InputMode
