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

local leaveHandler: (() -> ())? = nil -- MainMenuController's leave (LeaveWorld): the MENU panel's "Leave World"
local leaveButton: TextButton? = nil
local keysLabel: TextLabel? = nil
local closeButton: TextButton? = nil

local function inWorld(): boolean
	return player:GetAttribute("InWorld") == true
end

local function showMenu(visible: boolean)
	local world = inWorld()
	if leaveButton then
		leaveButton.Visible = world and leaveHandler ~= nil
	end
	if keysLabel then
		keysLabel.Visible = world
	end
	if closeButton then
		closeButton.Position = UDim2.fromOffset(30, if world then 154 else 108)
	end
	menuPanel.Size = UDim2.fromOffset(280, if world then 290 else 166)
	menuPanel.Visible = visible
end

local function buildMenu(gui: ScreenGui)
	-- a gilded window (Ui/Ornament): umber body, double gold frame, corner diamonds, scale-in on open
	local Ornament = UiKit.Ornament
	menuPanel = UiKit.Create("Frame", {
		Name = "Menu",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(280, 190),
		BackgroundColor3 = Color3.fromRGB(52, 42, 36),
		BackgroundTransparency = 0.05,
		Active = true,
		Visible = false,
		Parent = gui,
	})
	local frameStroke = Ornament.Frame(menuPanel, { Compact = true })
	UiKit.AutoScale(menuPanel, 820)
	Ornament.PopOnShow(menuPanel, frameStroke)
	local title = UiKit.Label({ Text = "MENU", Font = Enum.Font.GothamBlack, TextSize = 22, Size = UDim2.new(1, 0, 0, 44), Parent = menuPanel })
	Ornament.GoldText(title)
	Ornament.Rule(menuPanel, 150, UDim2.fromOffset(140, 44))
	UiKit.Button({ Text = "Settings", TextSize = 18, BackgroundColor3 = Ornament.Palette.Gold, Position = UDim2.fromOffset(30, 58), Size = UDim2.new(1, -60, 0, 44), Parent = menuPanel }, function()
		showMenu(false)
		MenuController.OpenSettings()
	end)
	-- in the world: leave (back to the main menu) and the key reminders (the old top bar's hint line)
	leaveButton = UiKit.Button({
		Text = "Leave World",
		TextSize = 16,
		BackgroundColor3 = Ornament.Palette.Crimson,
		TextColor3 = Theme.Text,
		Position = UDim2.fromOffset(30, 108),
		Size = UDim2.new(1, -60, 0, 40),
		Visible = false,
		Parent = menuPanel,
	}, function()
		showMenu(false)
		if leaveHandler then
			leaveHandler()
		end
	end)
	keysLabel = UiKit.Label({
		-- the key reminders, three even lines under a rule (they used to be crammed into a wrapped paragraph)
		Text = "I bag   ·   C hero   ·   K abilities\nL quests   ·   M map   ·   H bosses\nN shop   ·   F talk   ·   Z pick up",
		TextSize = 12,
		LineHeight = 1.25,
		TextColor3 = Theme.Subtext,
		Position = UDim2.fromOffset(16, 214),
		Size = UDim2.new(1, -32, 0, 56),
		TextWrapped = true,
		Visible = false,
		Parent = menuPanel,
	})
	Ornament.Rule(keysLabel :: TextLabel, 180, UDim2.new(0.5, 0, 0, -8))
	closeButton = UiKit.Button({
		Text = "Close",
		TextSize = 16,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Position = UDim2.fromOffset(30, 108),
		Size = UDim2.new(1, -60, 0, 40),
		Parent = menuPanel,
	}, function()
		showMenu(false)
	end)
end

function MenuController.SetLeaveHandler(handler: () -> ())
	leaveHandler = handler
end

-- Touch play (Online/InputMode, read lazily: the Online controllers load after this one).
local function touchInput(): boolean
	local module = script.Parent:FindFirstChild("Online") and script.Parent.Online:FindFirstChild("InputMode")
	if not module then
		return false
	end
	local ok, mode = pcall(function()
		return (require(module) :: any).Get()
	end)
	return ok and mode == "Touch"
end

-- In the world the MENU button sits just left of the minimap (top right) instead of over it.
local buttonWanted = true -- SetButtonVisible; placeButton also hides it under a big window
local function placeButton()
	local gui = player:FindFirstChild("PlayerGui")
	local layer = gui and gui:FindFirstChild("OnlineMinimap")
	local map = layer and layer:FindFirstChild("Minimap")
	if inWorld() and map and map:IsA("GuiObject") and map.Visible and (layer :: ScreenGui).Enabled then
		local left = map.AbsolutePosition.X - 10
		menuButton.Position = UDim2.new(0, left, 0, 16)
	else
		menuButton.Position = UDim2.new(1, -16, 0, 16)
	end
	-- the button's layer draws above every window: step aside while a big window (the map, the bag...) covers its spot
	local covered = false
	if buttonWanted and gui and inWorld() then
		local center = menuButton.AbsolutePosition + menuButton.AbsoluteSize / 2
		local ownLayer = menuButton:FindFirstAncestorOfClass("ScreenGui")
		for _, layerGui in gui:GetChildren() do
			if layerGui ~= ownLayer and layerGui:IsA("ScreenGui") and layerGui.Enabled then
				for _, window in layerGui:GetChildren() do
					if window:IsA("GuiObject") and window.Visible and window.AbsoluteSize.X > 240 and window.AbsoluteSize.Y > 200 and window.BackgroundTransparency < 0.9 then
						local at, size = window.AbsolutePosition, window.AbsoluteSize
						if center.X >= at.X and center.X <= at.X + size.X and center.Y >= at.Y and center.Y <= at.Y + size.Y then
							covered = true
							break
						end
					end
				end
			end
			if covered then
				break
			end
		end
	end
	-- on a phone the touch HUD's MENU (WindowMenu, which has SYSTEM for this panel) is the one menu button; the touch HUD
	-- hides while a window is open, so touch input (not the HUD's Enabled) keeps this one away then too (it drew over
	-- the phone-sized bag)
	local touchHud = gui and gui:FindFirstChild("OnlineTouchHud")
	local touchShown = touchHud ~= nil and touchHud:IsA("ScreenGui") and (touchHud.Enabled or (inWorld() and touchInput()))
	menuButton.Visible = buttonWanted and not covered and not touchShown
end

-- Shows or hides the small MENU panel (Settings, Leave World); WindowMenu's SYSTEM entry opens it.
function MenuController.ShowMenu(visible: boolean?)
	showMenu(if visible == nil then not menuPanel.Visible else visible)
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
	buttonWanted = visible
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
		BackgroundColor3 = Theme.PanelLight, -- the secondary plate every window uses (was a flat near-black box)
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
	task.spawn(function()
		while menuButton.Parent do
			placeButton()
			task.wait(0.25)
		end
	end)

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
