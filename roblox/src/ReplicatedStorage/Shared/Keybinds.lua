--!strict
-- Rebindable actions, their defaults, and which keys may be bound. The player's binding for an
-- action is replicated as the player attribute "Keybind_<Action>" (a KeyCode name), set by
-- SettingsService from saved settings; clients read it through Keybinds.Get / Keybinds.Matches.
--
-- Wave 4 (ONLINE.md "Wave 4", stream F): every Pantheon Online hotkey is an action here, so the settings window
-- (Controllers/SettingsUi) can rebind it. Controllers test a key with Keybinds.Matches(player, action, keyCode)
-- (or Keybinds.Pressed(action, keyCode) for the local player) instead of a hard-coded Enum.KeyCode.
-- Two actions may never share a key unless one lists the other in SharesWith (they never fire in the same moment:
-- Cancel Cast only matters mid-cast, the character sheet only out of a cast).

local Players = game:GetService("Players")

local Keybinds = {}

export type Action = {
	Label: string,
	Default: string,
	Description: string,
	Category: string?, -- "Combat" | "Interface" | "World" | "Camera" (the settings window's sections)
	Order: number?,
	SharesWith: { [string]: boolean }?,
}

Keybinds.Actions = table.freeze({
	-- Combat
	AbilityQ = table.freeze({
		Label = "Ability 1",
		Default = "Q",
		Description = "Cast the ability in your first key slot.",
		Category = "Combat",
		Order = 1,
	}),
	AbilityE = table.freeze({
		Label = "Ability 2",
		Default = "E",
		Description = "Cast the ability in your second key slot.",
		Category = "Combat",
		Order = 2,
	}),
	AbilityR = table.freeze({
		Label = "Ability 3",
		Default = "R",
		Description = "Cast the ability in your third key slot (often your ultimate).",
		Category = "Combat",
		Order = 3,
	}),
	AbilitySpace = table.freeze({
		Label = "Ability 4",
		Default = "Space",
		Description = "Cast the ability in your movement slot (dashes and leaps).",
		Category = "Combat",
		Order = 4,
	}),
	CancelCast = table.freeze({
		Label = "Cancel Cast",
		-- (bot pass 2026-12-19) was C, shared with the Character Sheet: one press did both. Then 2, until the item
		-- hotbar took 1-4 (2026-12-19).
		Default = "Five",
		Description = "Cancel the ability you are casting before it fires (refunds its cooldown), or end your counter early.",
		Category = "Combat",
		Order = 5,
	}),
	QuickPotion = table.freeze({
		Label = "Hotbar Slot 1: Healing Potion",
		Default = "One",
		Description = "Drink your strongest healing potion (sold by merchants, or brewed at an Alchemy Table).",
		Category = "Combat",
		Order = 6,
	}),
	-- the item hotbar's other slots (Online/ProfessionsUi; put elixirs, meals or a chosen potion on them from the bag)
	BeltSlot2 = table.freeze({
		Label = "Hotbar Slot 2",
		Default = "Two",
		Description = "Use the item on hotbar slot 2.",
		Category = "Combat",
		Order = 6.2,
	}),
	BeltSlot3 = table.freeze({
		Label = "Hotbar Slot 3",
		Default = "Three",
		Description = "Use the item on hotbar slot 3.",
		Category = "Combat",
		Order = 6.3,
	}),
	BeltSlot4 = table.freeze({
		Label = "Hotbar Slot 4",
		Default = "Four",
		Description = "Use the item on hotbar slot 4.",
		Category = "Combat",
		Order = 6.4,
	}),
	-- Interface
	Inventory = table.freeze({
		Label = "Inventory",
		Default = "I",
		Description = "Open or close your bag and equipment.",
		Category = "Interface",
		Order = 10,
	}),
	CharacterSheet = table.freeze({
		Label = "Character Sheet",
		Default = "C",
		Description = "Open or close your character's stats.",
		Category = "Interface",
		Order = 11,
	}),
	Abilities = table.freeze({
		Label = "Abilities",
		Default = "K",
		Description = "Open the abilities window to choose and rank your abilities.",
		Category = "Interface",
		Order = 12,
	}),
	Talents = table.freeze({
		Label = "Talents",
		Default = "T",
		Description = "Open your class's talent trees and specialization.",
		Category = "Interface",
		Order = 12.5,
	}),
	Quests = table.freeze({
		Label = "Quest Log",
		Default = "L",
		Description = "Open or close your quest log.",
		Category = "Interface",
		Order = 13,
	}),
	Map = table.freeze({
		Label = "World Map",
		Default = "M",
		Description = "Open the world map and waypoints.",
		Category = "Interface",
		Order = 14,
	}),
	Journal = table.freeze({
		Label = "Journal",
		Default = "J",
		Description = "Open your journal: achievements and titles.",
		Category = "Interface",
		Order = 15,
	}),
	WorldBosses = table.freeze({
		Label = "World Bosses",
		Default = "H",
		Description = "Open the world boss timetable and join a boss fight.",
		Category = "Interface",
		Order = 15.5,
	}),
	Shop = table.freeze({
		Label = "The Agora (Shop)",
		Default = "N",
		Description = "Open the vanity shop: wings, capes, auras, weapon trails and footsteps.",
		Category = "Interface",
		Order = 15.7,
	}),
	Ascension = table.freeze({
		Label = "Ascension (Rifts, Paragon)",
		Default = "U",
		Description = "Open the endgame panel: rift tiers and leaderboards, Paragon boards, the season and the weekly boss.",
		Category = "Interface",
		Order = 15.8,
	}),
	DungeonFinder = table.freeze({
		Label = "Dungeon Finder (Raids)",
		Default = "Comma",
		Description = "Open the Dungeon Finder: queue for a dungeon or the Halls of Erebus raid as tank, healer or damage.",
		Category = "Interface",
		Order = 15.9,
	}),
	Exchange = table.freeze({
		Label = "Agora Exchange (Market)",
		Default = "Semicolon",
		Description = "Open the Agora Exchange, the player market: browse, buy, sell and collect your mailbox. Works inside towns and next to an Agora Broker.",
		Category = "Interface",
		Order = 15.95,
	}),
	Social = table.freeze({
		Label = "Party and Social",
		Default = "P",
		Description = "Open the party and social panel.",
		Category = "Interface",
		Order = 16,
	}),
	Guild = table.freeze({
		Label = "Guild",
		Default = "G",
		Description = "Open the guild panel: roster, bank, weekly quests and guild chat.",
		Category = "Interface",
		Order = 16.2,
	}),
	Professions = table.freeze({
		Label = "Professions",
		Default = "V",
		Description = "Open your professions: skills, materials, consumables, the fish journal, alchemy and cooking.",
		Category = "Interface",
		Order = 16.6,
	}),
	BattlePass = table.freeze({
		Label = "Season Pass",
		Default = "Period",
		Description = "Open the Season Pass: tiers, rewards, weekly and daily tasks.",
		Category = "Interface",
		Order = 16.7,
	}),
	PhotoMode = table.freeze({
		Label = "Photo Mode",
		Default = "F6",
		Description = "Hide the HUD and take pictures with a free camera, filters and depth of field.",
		Category = "Interface",
		Order = 16.8,
	}),
	Settings = table.freeze({
		Label = "Settings",
		Default = "O",
		Description = "Open or close this settings window.",
		Category = "Interface",
		Order = 17,
	}),
	-- World
	Interact = table.freeze({
		Label = "Interact / Talk",
		Default = "F",
		Description = "Talk to NPCs, pick up items, enter dungeon gates, join world events and advance dialog.",
		Category = "World",
		Order = 20,
	}),
	PickUp = table.freeze({
		Label = "Pick Up",
		Default = "Z",
		Description = "Pick up the nearest item on the ground.",
		Category = "World",
		Order = 21,
	}),
	LootLabels = table.freeze({
		Label = "Show Loot Labels",
		Default = "LeftAlt",
		Description = "Hold to show the names of every item on the ground.",
		Category = "World",
		Order = 22,
	}),
	Mount = table.freeze({
		Label = "Mount",
		Default = "X",
		Description = "Summon or dismiss your mount.",
		Category = "World",
		Order = 23,
	}),
	MountRandom = table.freeze({
		Label = "Random Favourite Mount",
		Default = "F5",
		Description = "Summon a random mount from your favourites (or swap to another while riding).",
		Category = "World",
		Order = 23.1,
	}),
	Companion = table.freeze({
		Label = "Companion",
		Default = "RightBracket",
		Description = "Call your last companion to your side, or send it home.",
		Category = "World",
		Order = 23.2,
	}),
	Stable = table.freeze({
		Label = "Stable (Mounts and Companions)",
		Default = "LeftBracket",
		Description = "Open the Stable: every mount and companion, where to find them, favourites and names.",
		Category = "Interface",
		Order = 16.5,
	}),
	-- the Faction War (ONLINE.md "Factions" / "The Sundered Fields"; Controllers/Online/FactionUi, WarHud)
	WarWindow = table.freeze({
		Label = "Faction War",
		Default = "Equals",
		Description = "Open the War window: your banner, PvP rank, War Marks and the week's war.",
		Category = "Interface",
		Order = 16.6,
	}),
	WarScoreboard = table.freeze({
		Label = "War Scoreboard (hold)",
		Default = "Quote",
		Description = "In the Sundered Fields: hold to show every fighter's kills, deaths, captures and bounties.",
		Category = "Interface",
		Order = 16.7,
	}),
	Emotes = table.freeze({
		Label = "Emote Wheel",
		Default = "B",
		Description = "Hold to open the emote wheel.",
		Category = "World",
		Order = 24,
	}),
	-- Camera
	CameraLock = table.freeze({
		Label = "Camera Lock",
		Default = "Y",
		Description = "Turn the free look camera on or off (the Free Look Camera setting).",
		Category = "Camera",
		Order = 30,
	}),
} :: { [string]: Action })

-- The actions in display order.
Keybinds.Order = (function(): { string }
	local list = {}
	for action in Keybinds.Actions do
		table.insert(list, action)
	end
	table.sort(list, function(a, b)
		local oa, ob = Keybinds.Actions[a].Order or 99, Keybinds.Actions[b].Order or 99
		if oa ~= ob then
			return oa < ob
		end
		return a < b
	end)
	return table.freeze(list)
end)()

-- Keys the game or Roblox uses that are not rebindable actions: movement, the arena scoreboard, chat, the
-- Studio VFX bench. Every other game key is an action above, so conflicts are found through the bindings.
Keybinds.Reserved = table.freeze({
	W = true, A = true, S = true, D = true,
	Escape = true, Tab = true, Slash = true, Backquote = true, Return = true, KeypadEnter = true,
	F1 = true, F2 = true, F3 = true, F4 = true, -- Studio VFX bench
	F9 = true, F11 = true, F12 = true, -- Roblox: dev console, fullscreen, recording
	LeftShift = true, RightShift = true, -- compare / shift-click in the inventory
	LeftSuper = true, RightSuper = true, Menu = true, Print = true,
})

-- Fixed gameplay keys as shown to players (HUD chips) for the slots without an action (mouse buttons).
-- The key slots (Q, E, R, Space) are actions above; SlotLabel shows the local player's binding for them.
Keybinds.SlotLabels = table.freeze({
	Primary = "LMB",
	Secondary = "RMB",
	Q = "Q",
	E = "E",
	R = "R",
	Space = "SPACE",
} :: { [string]: string })
Keybinds.MoveLabel = "WASD"

-- Ability slot -> its action (the slots cast from the keyboard).
Keybinds.SlotActions = table.freeze({
	Q = "AbilityQ",
	E = "AbilityE",
	R = "AbilityR",
	Space = "AbilitySpace",
} :: { [string]: string })

-- Short display text for a key name ("LeftAlt" -> "L-ALT", "One" -> "1", "Space" -> "SPACE").
local KEY_TEXT: { [string]: string } = {
	Space = "SPACE", LeftAlt = "L-ALT", RightAlt = "R-ALT", LeftControl = "L-CTRL", RightControl = "R-CTRL",
	LeftShift = "L-SHIFT", RightShift = "R-SHIFT", Backspace = "BKSP", CapsLock = "CAPS", Insert = "INS",
	Delete = "DEL", PageUp = "PGUP", PageDown = "PGDN", Home = "HOME", End = "END",
	Zero = "0", One = "1", Two = "2", Three = "3", Four = "4", Five = "5", Six = "6", Seven = "7", Eight = "8", Nine = "9",
	Minus = "-", Equals = "=", LeftBracket = "[", RightBracket = "]", BackSlash = "\\", Semicolon = ";",
	Quote = "'", Comma = ",", Period = ".", Up = "UP", Down = "DOWN", Left = "LEFT", Right = "RIGHT",
	KeypadZero = "NUM0", KeypadOne = "NUM1", KeypadTwo = "NUM2", KeypadThree = "NUM3", KeypadFour = "NUM4",
	KeypadFive = "NUM5", KeypadSix = "NUM6", KeypadSeven = "NUM7", KeypadEight = "NUM8", KeypadNine = "NUM9",
}
function Keybinds.KeyText(keyName: string): string
	return KEY_TEXT[keyName] or string.upper(keyName)
end

function Keybinds.AttributeName(action: string): string
	return "Keybind_" .. action
end

local KEY_NAMES: { [string]: boolean } = {}
for _, item in Enum.KeyCode:GetEnumItems() do
	KEY_NAMES[item.Name] = true
end
KEY_NAMES.Unknown = nil

local function shares(a: string, b: string): boolean
	local da, db = Keybinds.Actions[a], Keybinds.Actions[b]
	return (da and da.SharesWith and da.SharesWith[b] == true) or (db and db.SharesWith and db.SharesWith[a] == true) or false
end

-- Every action's key given a player's overrides (action -> key name; missing = the default).
function Keybinds.Effective(overrides: { [string]: string }?): { [string]: string }
	local map = {}
	for action, definition in Keybinds.Actions do
		local bound = overrides and overrides[action]
		map[action] = if typeof(bound) == "string" then bound else definition.Default
	end
	return map
end

-- The other action already on keyName in `effective` (action -> key), or nil.
function Keybinds.ConflictFor(action: string, keyName: string, effective: { [string]: string }): string?
	for _, other in Keybinds.Order do
		if other ~= action and effective[other] == keyName and not shares(action, other) then
			return other
		end
	end
	return nil
end

-- Whether keyName is a key that may be bound at all (exists, not reserved).
function Keybinds.Bindable(keyName: string): (boolean, string?)
	if not KEY_NAMES[keyName] then
		return false, "Not a key"
	end
	if Keybinds.Reserved[keyName] then
		return false, Keybinds.KeyText(keyName) .. " is reserved"
	end
	return true, nil
end

-- Whether keyName may be bound to action, given the player's current overrides (action -> key name; actions not in
-- it use their defaults). Returns (ok, reason, conflictingAction?).
function Keybinds.Validate(action: string, keyName: string, current: { [string]: string }): (boolean, string?, string?)
	if not Keybinds.Actions[action] then
		return false, "Unknown action", nil
	end
	local bindable, reason = Keybinds.Bindable(keyName)
	if not bindable then
		return false, reason, nil
	end
	local other = Keybinds.ConflictFor(action, keyName, Keybinds.Effective(current))
	if other then
		return false, Keybinds.KeyText(keyName) .. " is already bound to " .. Keybinds.Actions[other].Label, other
	end
	return true, nil, nil
end

-- Drops overrides until no two actions share a key (used when loading saved binds, which may predate new actions).
-- Mutates and returns `overrides`.
function Keybinds.Sanitize(overrides: { [string]: string }): { [string]: string }
	for action, keyName in overrides do
		if not Keybinds.Actions[action] or typeof(keyName) ~= "string" or not Keybinds.Bindable(keyName) then
			overrides[action] = nil
		end
	end
	for _ = 1, 64 do
		local effective = Keybinds.Effective(overrides)
		local clash: string? = nil
		for _, action in Keybinds.Order do
			local other = Keybinds.ConflictFor(action, effective[action], effective)
			if other then
				-- revert whichever of the two was overridden (the later one in display order first)
				clash = if overrides[other] then other elseif overrides[action] then action else nil
				break
			end
		end
		if not clash then
			break
		end
		overrides[clash] = nil
	end
	return overrides
end

-- The KeyCode currently bound to action for player (falls back to the default).
function Keybinds.Get(player: Player, action: string): Enum.KeyCode
	local value = player:GetAttribute(Keybinds.AttributeName(action))
	local name = if typeof(value) == "string" and KEY_NAMES[value] then value else Keybinds.Actions[action].Default
	return (Enum.KeyCode :: any)[name]
end

-- Gamepad buttons for World actions (ONLINE.md "Launch readiness"; not rebindable): every handler that tests
-- Keybinds.Pressed / Matches also answers these, so a controller works everywhere the keys do. The ability slots,
-- the triggers and the window menu are Online/GamepadControls' (it casts through AbilityController).
Keybinds.Gamepad = table.freeze({
	Interact = Enum.KeyCode.ButtonA,
	PickUp = Enum.KeyCode.DPadRight,
	Mount = Enum.KeyCode.DPadDown,
	QuickPotion = Enum.KeyCode.DPadUp,
})

-- Touch buttons (Online/TouchHud) "press" an action: Keybinds.Press(action) fires VirtualBegan with a stand-in input
-- { KeyCode = the bound key, UserInputType = Keyboard, UserInputState = Begin }; controllers that act on Interact,
-- PickUp, Mount or QuickPotion connect their InputBegan handler to it as well (gameProcessed = false).
local virtualListeners: { [any]: (any) -> () } = {}
Keybinds.VirtualBegan = table.freeze({
	Connect = function(_self: any, fn: (any) -> ())
		local key = {}
		virtualListeners[key] = fn
		return {
			Disconnect = function()
				virtualListeners[key] = nil
			end,
		}
	end,
})

function Keybinds.Press(action: string)
	local localPlayer = Players.LocalPlayer
	if not localPlayer or not Keybinds.Actions[action] then
		return
	end
	local input = table.freeze({
		KeyCode = Keybinds.Get(localPlayer, action),
		UserInputType = Enum.UserInputType.Keyboard,
		UserInputState = Enum.UserInputState.Begin,
		Virtual = true,
	})
	for _, fn in virtualListeners do
		task.spawn(fn, input)
	end
end

-- Whether keyCode is player's key for action (or its gamepad button).
function Keybinds.Matches(player: Player?, action: string, keyCode: Enum.KeyCode?): boolean
	if not player or not keyCode or keyCode == Enum.KeyCode.Unknown or not Keybinds.Actions[action] then
		return false
	end
	if Keybinds.Gamepad[action] == keyCode then
		return true
	end
	return Keybinds.Get(player, action) == keyCode
end

-- Client: whether keyCode is the local player's key for action.
function Keybinds.Pressed(action: string, keyCode: Enum.KeyCode?): boolean
	return Keybinds.Matches(Players.LocalPlayer, action, keyCode)
end

-- The player's key for a rebindable action, as text ("C").
function Keybinds.ActionLabel(player: Player, action: string): string
	local ok, keyCode = pcall(Keybinds.Get, player, action)
	return if ok and keyCode then Keybinds.KeyText(keyCode.Name) else (Keybinds.Actions[action] and Keybinds.Actions[action].Default or "?")
end

-- The key label for an ability slot ("Q", "LMB", ...): on the client, the local player's binding for key slots.
function Keybinds.SlotLabel(slot: string): string
	local action = Keybinds.SlotActions[slot]
	local localPlayer = Players.LocalPlayer
	if action and localPlayer then
		return Keybinds.ActionLabel(localPlayer, action)
	end
	return Keybinds.SlotLabels[slot] or slot
end

return table.freeze(Keybinds)
