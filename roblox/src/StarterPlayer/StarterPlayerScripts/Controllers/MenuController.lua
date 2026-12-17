-- In-game menu: a MENU button (top right, or the M key outside the world) opening a small panel with Settings.
-- Settings is the full settings window (Controllers/SettingsUi, ONLINE.md "Wave 4" stream F): keybinds, control
-- scheme, camera, audio, graphics and gameplay options. The main menu opens it directly (OpenSettings) and hides the
-- MENU button while it is up. This module also starts GraphicsSettings early (idempotent), so the saved graphics and
-- audio options apply before the world loads even if ClientMain doesn't start it itself.
--
-- IsOpen / IsCapturingInput cover the settings window too: gameplay and the Online hotkeys (OnlineUi.KeysAllowed)
-- ignore input while it is open or while a rebind waits for a key.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))

local Theme = UiKit.Theme
local MenuController = {}

local player = Players.LocalPlayer
local MENU_KEY = Enum.KeyCode.M

local menuPanel: Frame
local menuButton: TextButton

-- Controllers/SettingsUi and Controllers/GraphicsSettings, loaded tolerantly so a broken settings module never takes
-- the menu (and the input gates every controller reads through it) down with it.
local settingsUi: any = nil
local function settings(): any
	if settingsUi == nil then
		local module = script.Parent:FindFirstChild("SettingsUi")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		if not ok and module then
			warn("[MenuController] SettingsUi failed to load: " .. tostring(result))
		end
		settingsUi = if ok and type(result) == "table" then result else false
	end
	return settingsUi or nil
end

local function settingsOpen(): boolean
	local s = settings()
	return s ~= nil and s.IsOpen()
end

local function showMenu(visible: boolean)
	menuPanel.Visible = visible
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
	UiKit.AutoScale(menuPanel, 820)
	UiKit.Label({ Text = "MENU", Font = Enum.Font.GothamBlack, TextSize = 22, Size = UDim2.new(1, 0, 0, 48), Parent = menuPanel })
	UiKit.Button({ Text = "Settings", TextSize = 18, Position = UDim2.fromOffset(30, 58), Size = UDim2.new(1, -60, 0, 44), Parent = menuPanel }, function()
		showMenu(false)
		MenuController.OpenSettings()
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
		showMenu(false)
	end)
end

-- Opens the settings window (from the main menu's SETTINGS card or the MENU panel); tab = "Controls" | "Audio" |
-- "Graphics" | "Gameplay".
function MenuController.OpenSettings(tab: string?)
	local s = settings()
	if s then
		s.Open(tab)
	end
end

function MenuController.SetButtonVisible(visible: boolean)
	menuButton.Visible = visible
	if not visible and menuPanel.Visible then
		showMenu(false)
	end
end

function MenuController.IsOpen(): boolean
	return (menuPanel ~= nil and menuPanel.Visible) or settingsOpen()
end

-- True if `input` belongs to the menu: a rebind is waiting for a key, or this press was the one a
-- rebind just consumed (input handlers run in no guaranteed order). Gameplay ignores such input.
function MenuController.IsCapturingInput(input: InputObject): boolean
	local s = settings()
	return s ~= nil and s.IsCapturingInput(input)
end

function MenuController.Start()
	-- saved graphics / audio options first (GraphicsSettings is idempotent; ClientMain may start it earlier)
	local graphicsModule = script.Parent:FindFirstChild("GraphicsSettings")
	if graphicsModule then
		local ok, err = pcall(function()
			require(graphicsModule).Start()
		end)
		if not ok then
			warn("[MenuController] GraphicsSettings failed to start: " .. tostring(err))
		end
	end

	local gui = UiKit.Create("ScreenGui", {
		Name = "GameMenu",
		ResetOnSpawn = false,
		DisplayOrder = 40, -- above the main menu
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
		if settingsOpen() then
			settings().Close()
		else
			showMenu(not menuPanel.Visible)
		end
	end)
	buildMenu(gui)

	local s = settings()
	if s then
		local ok, err = pcall(s.Start)
		if not ok then
			warn("[MenuController] SettingsUi failed to start: " .. tostring(err))
		end
	end

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or MenuController.IsCapturingInput(input) then
			return
		end
		-- The M key follows the MENU button: off while the main menu is up.
		-- In the world (Pantheon Online) M is the waypoint map (WorldHud); the menu stays on its button.
		if input.KeyCode == MENU_KEY and menuButton.Visible and player:GetAttribute("InWorld") ~= true and not settingsOpen() then
			showMenu(not menuPanel.Visible)
		end
	end)
end

return MenuController
