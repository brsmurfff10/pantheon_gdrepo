--!strict
-- Rebindable actions, their defaults, and which keys may be bound. The player's binding for an
-- action is replicated as the player attribute "Keybind_<Action>" (a KeyCode name), set by
-- SettingsService from saved settings; clients read it through Keybinds.Get.

local Keybinds = {}

export type Action = { Label: string, Default: string, Description: string }

Keybinds.Actions = table.freeze({
	CancelCast = table.freeze({
		Label = "Cancel Cast",
		Default = "C",
		Description = "Cancel the ability you are casting before it fires (refunds its cooldown), or end your counter early.",
	}),
} :: { [string]: Action })

-- Keys already used by gameplay, camera or Roblox itself.
Keybinds.Reserved = table.freeze({
	W = true, A = true, S = true, D = true,
	Q = true, E = true, R = true, Space = true,
	Y = true, -- camera lock toggle
	M = true, -- opens the menu
	Escape = true, Tab = true, Slash = true, Backquote = true,
	F1 = true, F2 = true, F3 = true, F4 = true, -- Studio VFX bench
})

function Keybinds.AttributeName(action: string): string
	return "Keybind_" .. action
end

local KEY_NAMES: { [string]: boolean } = {}
for _, item in Enum.KeyCode:GetEnumItems() do
	KEY_NAMES[item.Name] = true
end
KEY_NAMES.Unknown = nil

-- Whether keyName may be bound to action, given the player's other current bindings
-- (action -> key name). Returns (ok, reason).
function Keybinds.Validate(action: string, keyName: string, current: { [string]: string }): (boolean, string?)
	if not Keybinds.Actions[action] then
		return false, "Unknown action"
	end
	if not KEY_NAMES[keyName] then
		return false, "Not a key"
	end
	if Keybinds.Reserved[keyName] then
		return false, keyName .. " is already used by the game"
	end
	for other, bound in current do
		if other ~= action and bound == keyName then
			return false, keyName .. " is already bound to " .. Keybinds.Actions[other].Label
		end
	end
	return true, nil
end

-- The KeyCode currently bound to action for player (falls back to the default).
function Keybinds.Get(player: Player, action: string): Enum.KeyCode
	local value = player:GetAttribute(Keybinds.AttributeName(action))
	local name = if typeof(value) == "string" then value else Keybinds.Actions[action].Default
	return (Enum.KeyCode :: any)[name]
end

return table.freeze(Keybinds)
