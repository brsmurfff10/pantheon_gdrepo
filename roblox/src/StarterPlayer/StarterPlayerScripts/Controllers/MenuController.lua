-- In-game menu: a MENU button (top right, or the M key) opening a small panel with Settings.
-- Settings lists every rebindable action from Shared.Keybinds; clicking a binding waits for the
-- next key press and asks the server to save it (Escape cancels the rebind).
-- The main menu opens Settings directly (OpenSettings) and hides the MENU button while it is up.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))

local SettingsAction = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("SettingsAction")

local Theme = UiKit.Theme
local MenuController = {}

local player = Players.LocalPlayer
local MENU_KEY = Enum.KeyCode.M

local menuPanel: Frame
local settingsPanel: Frame
local statusLabel: TextLabel
local menuButton: TextButton
local settingsReturn: string? = "Menu" -- where Settings' Back goes: the MENU panel, or nowhere (main menu)
local keyButtons: { [string]: TextButton } = {}
local listening: string? = nil -- action waiting for a key press
-- The key press a rebind consumed, until that key is released (Roblox reuses one InputObject per
-- key, so it must be forgotten on release or later presses of the key would be swallowed too).
local capturedInput: InputObject? = nil

local function showPage(page: string?)
	menuPanel.Visible = page == "Menu"
	settingsPanel.Visible = page == "Settings"
	if page ~= "Settings" then
		listening = nil
	end
end

local function refreshBindings()
	for action, button in keyButtons do
		if listening == action then
			button.Text = "Press a key..."
		else
			button.Text = Keybinds.Get(player, action).Name
		end
	end
end

local function setStatus(text: string, color: Color3)
	statusLabel.Text = text
	statusLabel.TextColor3 = color
end

local function current(): { [string]: string }
	local map = {}
	for action in Keybinds.Actions do
		map[action] = Keybinds.Get(player, action).Name
	end
	return map
end

local function buildMenu(gui: ScreenGui)
	menuPanel = UiKit.Panel({
		Name = "Menu",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(280, 190),
		Visible = false,
		Parent = gui,
	})
	UiKit.Label({ Text = "MENU", Font = Enum.Font.GothamBlack, TextSize = 22, Size = UDim2.new(1, 0, 0, 48), Parent = menuPanel })
	UiKit.Button({ Text = "Settings", TextSize = 18, Position = UDim2.fromOffset(30, 58), Size = UDim2.new(1, -60, 0, 44), Parent = menuPanel }, function()
		settingsReturn = "Menu"
		showPage("Settings")
		refreshBindings()
		setStatus("", Theme.Subtext)
	end)
	UiKit.Button({
		Text = "Close",
		TextSize = 16,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Position = UDim2.fromOffset(30, 116),
		Size = UDim2.new(1, -60, 0, 40),
		Parent = menuPanel,
	}, function()
		showPage(nil)
	end)
end

local function buildSettings(gui: ScreenGui)
	local rows = 0
	for _ in Keybinds.Actions do
		rows += 1
	end
	settingsPanel = UiKit.Panel({
		Name = "Settings",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(460, 190 + rows * 64),
		Visible = false,
		Parent = gui,
	})
	UiKit.Label({ Text = "SETTINGS", Font = Enum.Font.GothamBlack, TextSize = 22, Size = UDim2.new(1, 0, 0, 48), Parent = settingsPanel })
	UiKit.Label({
		Text = "KEYBINDS",
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(24, 48),
		Size = UDim2.new(1, -48, 0, 18),
		Parent = settingsPanel,
	})
	local y = 72
	for action, definition in Keybinds.Actions do
		local row = UiKit.Create("Frame", {
			BackgroundColor3 = Theme.PanelLight,
			Position = UDim2.fromOffset(20, y),
			Size = UDim2.new(1, -40, 0, 56),
			Parent = settingsPanel,
		}, { UiKit.Corner(8) })
		UiKit.Label({
			Text = definition.Label,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.fromOffset(14, 6),
			Size = UDim2.new(1, -150, 0, 22),
			Parent = row,
		})
		UiKit.Label({
			Text = definition.Description,
			TextSize = 11,
			Font = Enum.Font.Gotham,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = true,
			Position = UDim2.fromOffset(14, 28),
			Size = UDim2.new(1, -150, 0, 24),
			Parent = row,
		})
		keyButtons[action] = UiKit.Button({
			Text = "",
			TextSize = 15,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(120, 36),
			Parent = row,
		}, function()
			listening = action
			setStatus("Press a key for " .. definition.Label .. " (Esc to cancel)", Theme.Subtext)
			refreshBindings()
		end)
		y += 64
	end
	statusLabel = UiKit.Label({
		Text = "",
		TextSize = 13,
		Font = Enum.Font.Gotham,
		TextColor3 = Theme.Subtext,
		Position = UDim2.fromOffset(20, y + 2),
		Size = UDim2.new(1, -40, 0, 20),
		Parent = settingsPanel,
	})
	UiKit.Button({
		Text = "Reset to defaults",
		TextSize = 14,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Position = UDim2.fromOffset(20, y + 32),
		Size = UDim2.fromOffset(190, 40),
		Parent = settingsPanel,
	}, function()
		listening = nil
		SettingsAction:FireServer("ResetKeybinds")
		setStatus("Keybinds reset to defaults.", Theme.Good)
	end)
	UiKit.Button({
		Text = "Back",
		TextSize = 14,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, y + 32),
		Size = UDim2.fromOffset(120, 40),
		Parent = settingsPanel,
	}, function()
		showPage(settingsReturn)
	end)
end

-- Opens Settings on its own (from the main menu); Back closes it.
function MenuController.OpenSettings()
	settingsReturn = nil
	showPage("Settings")
	refreshBindings()
	setStatus("", Theme.Subtext)
end

function MenuController.SetButtonVisible(visible: boolean)
	menuButton.Visible = visible
	if not visible and menuPanel.Visible then
		showPage(nil)
	end
end

function MenuController.IsOpen(): boolean
	return menuPanel.Visible or settingsPanel.Visible
end

-- True if `input` belongs to the menu: a rebind is waiting for a key, or this press was the one a
-- rebind just consumed (input handlers run in no guaranteed order). Gameplay ignores such input.
function MenuController.IsCapturingInput(input: InputObject): boolean
	return listening ~= nil or input == capturedInput
end

function MenuController.Start()
	local gui = UiKit.Create("ScreenGui", {
		Name = "GameMenu",
		ResetOnSpawn = false,
		DisplayOrder = 40, -- above the main menu, which opens Settings over itself
		Parent = player:WaitForChild("PlayerGui"),
	})
	menuButton = UiKit.Button({
		Name = "MenuButton",
		Text = "≡  MENU",
		TextSize = 14,
		BackgroundColor3 = Theme.Panel,
		TextColor3 = Theme.Text,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 16),
		Size = UDim2.fromOffset(110, 36),
		Parent = gui,
	}, function()
		showPage(if MenuController.IsOpen() then nil else "Menu")
	end)
	buildMenu(gui)
	buildSettings(gui)

	for action in Keybinds.Actions do
		player:GetAttributeChangedSignal(Keybinds.AttributeName(action)):Connect(function()
			if listening == action then
				listening = nil
				setStatus("Saved.", Theme.Good)
			end
			refreshBindings()
		end)
	end
	SettingsAction.OnClientEvent:Connect(function(kind: string, action: string, reason: string)
		if kind == "Rejected" then
			listening = nil
			setStatus(reason, Theme.Bad)
			refreshBindings()
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if listening and input.UserInputType == Enum.UserInputType.Keyboard then
			capturedInput = input
			local action = listening
			if input.KeyCode == Enum.KeyCode.Escape then
				listening = nil
				setStatus("Rebind cancelled.", Theme.Subtext)
				refreshBindings()
				return
			end
			local ok, reason = Keybinds.Validate(action, input.KeyCode.Name, current())
			if not ok then
				listening = nil
				setStatus(reason :: string, Theme.Bad)
				refreshBindings()
				return
			end
			if input.KeyCode == Keybinds.Get(player, action) then
				listening = nil
				setStatus("Unchanged.", Theme.Subtext)
				refreshBindings()
				return
			end
			SettingsAction:FireServer("SetKeybind", action, input.KeyCode.Name)
			setStatus("Saving...", Theme.Subtext)
			return
		end
		-- The M key follows the MENU button: off while the main menu is up.
		if not gameProcessed and input.KeyCode == MENU_KEY and menuButton.Visible then
			showPage(if MenuController.IsOpen() then nil else "Menu")
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input == capturedInput then
			capturedInput = nil
		end
	end)
	refreshBindings()
end

return MenuController
