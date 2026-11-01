-- Main menu: the first screen after loading. MATCHMAKING (not built yet), PRACTICE (champion pick,
-- then the practice range) and SETTINGS, over a slow orbit of the arena. While practising it shrinks
-- to a bar at the top with CHAMPION (swap and respawn) and LEAVE (back to the menu).
-- It stands in for the lobby screen (LobbyController is suppressed) and sets the local player
-- attribute MenuReady so the loading screen knows it can lift.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Geometry = require(Shared:WaitForChild("Util"):WaitForChild("Geometry"))
local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local MatchController = require(script.Parent.MatchController)
local LobbyController = require(script.Parent.LobbyController)
local MenuController = require(script.Parent.MenuController)
local CameraController = require(script.Parent.CameraController)

local Theme = UiKit.Theme
local MainMenuController = {}

local player = Players.LocalPlayer
local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local SLOT_KEYS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPC" }
local CARD_SIZE = Vector2.new(150, 172)
local FAST = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)

local screen: ScreenGui
local menuRoot: Frame
local practiceBar: Frame
local picker: Frame
local pickerConfirm: TextButton
local pickerDetail: TextLabel
local blackout: Frame
local toast: TextLabel
local cards: { [string]: { Frame: TextButton, Stroke: UIStroke } } = {}
local busy = false -- a transition is running
local toastToken = 0

local function practicing(): boolean
	return player:GetAttribute("Practicing") == true
end

local function inMenu(): boolean
	return not practicing() and not MatchController.IsInMatch()
end

local function selectedChampion(): string
	local id = player:GetAttribute("ChampionId")
	return if typeof(id) == "string" and ChampionDefinitions[id] then id else Config.Combat.DefaultChampion
end

local function playableChampions(): { any }
	local list = {}
	for _, champion in ChampionDefinitions do
		if champion.Playable then
			table.insert(list, champion)
		end
	end
	table.sort(list, function(a, b)
		return a.DisplayName < b.DisplayName
	end)
	return list
end

local function showToast(text: string, color: Color3?)
	toastToken += 1
	local token = toastToken
	toast.Text = text
	toast.TextColor3 = color or Theme.Text
	toast.TextTransparency = 0
	toast.Visible = true
	task.delay(2.2, function()
		if token == toastToken then
			TweenService:Create(toast, FADE, { TextTransparency = 1 }):Play()
		end
	end)
end

-- Slow orbit round the arena, yawed so the arena sits right of the menu column.
local orbitTime = 0
local function menuShot(dt: number): (CFrame, number)
	orbitTime += dt
	local angle = 0.7 + orbitTime * 0.045
	local eye = Vector3.new(math.sin(angle) * 82, 36, math.cos(angle) * 82)
	return CFrame.lookAt(eye, Vector3.new(0, 2, 0)) * CFrame.Angles(0, math.rad(14), 0), 48
end

-- Fades to black, runs `action`, waits (bounded) for `arrived`, then fades back in.
local function transition(action: () -> (), arrived: () -> boolean)
	if busy then
		return
	end
	busy = true
	task.spawn(function()
		blackout.Visible = true
		local fadeIn = TweenService:Create(blackout, FADE, { BackgroundTransparency = 0 })
		fadeIn:Play()
		fadeIn.Completed:Wait()
		action()
		local deadline = os.clock() + 6
		while not arrived() and os.clock() < deadline do
			task.wait(0.05)
		end
		task.wait(0.2) -- let the camera settle on the new spot
		local fadeOut = TweenService:Create(blackout, FADE, { BackgroundTransparency = 1 })
		fadeOut:Play()
		fadeOut.Completed:Wait()
		blackout.Visible = false
		busy = false
	end)
end

local function characterIn(region): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root ~= nil and Geometry.IsInsideArena(root.Position, region)
end

local function refresh()
	local menu = inMenu()
	menuRoot.Visible = menu
	practiceBar.Visible = practicing() and not MatchController.IsInMatch()
	if not menu and not practicing() then
		picker.Visible = false
	end
	MenuController.SetButtonVisible(not menu)
	CameraController.SetOverride(if menu then menuShot else nil)
end

local function refreshPicker()
	local selected = selectedChampion()
	for id, card in cards do
		local chosen = id == selected
		card.Stroke.Color = if chosen then Theme.Accent else Theme.PanelStroke
		card.Stroke.Thickness = if chosen then 3 else 2
		card.Frame.BackgroundColor3 = if chosen then Color3.fromRGB(44, 36, 74) else Theme.PanelLight
	end
	local champion = ChampionDefinitions[selected]
	local parts = {}
	for _, slot in SLOT_ORDER do
		local ability = AbilityDefinitions[champion.Abilities[slot]]
		if ability then
			table.insert(parts, string.format('<font color="#AA82FF">%s</font> %s', SLOT_KEYS[slot], ability.DisplayName))
		end
	end
	pickerDetail.Text = string.format("<b>%s</b>  ·  %s\n%s", champion.DisplayName, champion.Role, table.concat(parts, "     "))
	pickerConfirm.Text = if practicing() then "DONE" else "START PRACTICE"
end

local function openPicker()
	picker.Visible = true
	refreshPicker()
end

local function enterPractice()
	picker.Visible = false
	transition(function()
		MatchController.Send("EnterPractice")
	end, function()
		return practicing() and characterIn(Config.Practice)
	end)
end

local function leavePractice()
	picker.Visible = false
	transition(function()
		MatchController.Send("LeavePractice")
	end, function()
		return not practicing()
	end)
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

-- A big menu button: title over a subtitle, a left accent bar, and a slide to the right on hover.
local function menuButton(order: number, title: string, subtitle: string, primary: boolean, parent: Instance, onActivated: () -> ()): TextButton
	local holder = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(360, 70),
		BackgroundTransparency = 1,
		LayoutOrder = order,
		Parent = parent,
	})
	local button: TextButton = UiKit.Create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = if primary then Theme.Accent else Theme.Panel,
		BackgroundTransparency = if primary then 0 else 0.15,
		AutoButtonColor = false,
		Text = "",
		Parent = holder,
	}, { UiKit.Corner(6) })
	local stroke = UiKit.Stroke(if primary then Color3.new(1, 1, 1) else Theme.PanelStroke, if primary then 0 else 2)
	stroke.Parent = button
	local bar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(0, 5, 1, -20),
		BackgroundColor3 = if primary then Color3.fromRGB(16, 12, 30) else Theme.Accent,
		BorderSizePixel = 0,
		Parent = button,
	})
	local ink = if primary then Color3.fromRGB(16, 12, 30) else Theme.Text
	UiKit.Label({
		Position = UDim2.fromOffset(24, 10),
		Size = UDim2.new(1, -40, 0, 30),
		Text = title,
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(24, 40),
		Size = UDim2.new(1, -40, 0, 18),
		Text = subtitle,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = if primary then Color3.fromRGB(40, 26, 80) else Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	button.MouseEnter:Connect(function()
		TweenService:Create(button, FAST, { Position = UDim2.fromOffset(14, 0) }):Play()
		TweenService:Create(bar, FAST, { Size = UDim2.new(0, 9, 1, -20) }):Play()
		if primary then
			TweenService:Create(stroke, FAST, { Thickness = 2 }):Play()
		end
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(button, FAST, { Position = UDim2.fromOffset(0, 0) }):Play()
		TweenService:Create(bar, FAST, { Size = UDim2.new(0, 5, 1, -20) }):Play()
		if primary then
			TweenService:Create(stroke, FAST, { Thickness = 0 }):Play()
		end
	end)
	button.Activated:Connect(function()
		if not busy then
			onActivated()
		end
	end)
	return button
end

local function buildMenu()
	menuRoot = UiKit.Create("Frame", {
		Name = "Menu",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = screen,
	})
	-- Dark wash behind the column so the text holds over the moving arena.
	UiKit.Create("Frame", {
		Size = UDim2.fromScale(0.62, 1),
		BackgroundColor3 = Color3.fromRGB(8, 7, 14),
		BorderSizePixel = 0,
		Parent = menuRoot,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.08),
				NumberSequenceKeypoint.new(0.55, 0.35),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	local column = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 72, 0.5, 0),
		Size = UDim2.fromOffset(440, 560),
		BackgroundTransparency = 1,
		Parent = menuRoot,
	})
	UiKit.AutoScale(column, 820)

	UiKit.Label({
		Size = UDim2.new(1, 0, 0, 18),
		Text = "PRE-ALPHA  ·  TEST BUILD",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(-4, 16),
		Size = UDim2.new(1, 0, 0, 92),
		Text = "MYTH",
		Font = Enum.Font.GothamBlack,
		TextSize = 96,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})
	local arena = UiKit.Label({
		Position = UDim2.fromOffset(-2, 96),
		Size = UDim2.new(1, 0, 0, 70),
		Text = "ARENA",
		Font = Enum.Font.GothamBlack,
		TextSize = 72,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})
	UiKit.Create("UIStroke", { Color = Color3.fromRGB(16, 12, 30), Thickness = 3, Parent = arena })
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 174),
		Size = UDim2.fromOffset(120, 5),
		BackgroundColor3 = Theme.Accent,
		BorderSizePixel = 0,
		Parent = column,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 188),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "Gods, demons and legends. One arena.",
		Font = Enum.Font.GothamMedium,
		TextSize = 17,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})

	local buttons = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 240),
		Size = UDim2.new(1, 0, 0, 260),
		BackgroundTransparency = 1,
		Parent = column,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 14) }),
	})

	local matchmaking: TextButton
	matchmaking = menuButton(1, "MATCHMAKING", "Ranked 2v2 against other players", false, buttons, function()
		showToast("Matchmaking isn't ready yet. Try Practice in the meantime!", Theme.Warning)
		-- A little shake: the button is there but locked.
		local base = matchmaking.Position
		for _, dx in { 8, -8, 5, -3, 0 } do
			TweenService:Create(matchmaking, TweenInfo.new(0.04), { Position = base + UDim2.fromOffset(dx, 0) }):Play()
			task.wait(0.04)
		end
	end)
	matchmaking.BackgroundTransparency = 0.35
	local soon = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Size = UDim2.fromOffset(64, 24),
		BackgroundColor3 = Theme.Warning,
		Parent = matchmaking,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "SOON",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(30, 20, 6),
		Parent = soon,
	})

	menuButton(2, "PRACTICE", "Try any champion against training dummies", true, buttons, openPicker)
	menuButton(3, "SETTINGS", "Keybinds", false, buttons, function()
		MenuController.OpenSettings()
	end)

	UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -16),
		Size = UDim2.fromOffset(400, 16),
		Text = string.format("%s  ·  v0.1", player.DisplayName),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = menuRoot,
	})
end

local function buildCard(champion, order: number, parent: Instance)
	local appearance = champion.Appearance
	local card: TextButton = UiKit.Create("TextButton", {
		Name = champion.Id,
		BackgroundColor3 = Theme.PanelLight,
		AutoButtonColor = false,
		Text = "",
		LayoutOrder = order,
		Parent = parent,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
	stroke.Parent = card
	-- Colour band with the monogram medallion.
	UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 74),
		BackgroundColor3 = appearance.Body,
		Parent = card,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(appearance.Trim, appearance.Body),
			Rotation = 90,
		}),
	})
	local medallion = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(CARD_SIZE.X / 2, 54),
		Size = UDim2.fromOffset(56, 56),
		BackgroundColor3 = Theme.Panel,
		Parent = card,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(appearance.Accent, 3) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = appearance.Monogram,
		Font = Enum.Font.GothamBlack,
		TextSize = 28,
		TextColor3 = appearance.Accent,
		Parent = medallion,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 90),
		Size = UDim2.new(1, 0, 0, 24),
		Text = champion.DisplayName,
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 116),
		Size = UDim2.new(1, 0, 0, 16),
		Text = string.upper(champion.Role),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = appearance.Accent,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 140),
		Size = UDim2.new(1, 0, 0, 16),
		Text = string.format("%d HP  ·  %s SPD", champion.MaxHealth, tostring(champion.MoveSpeed)),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = card,
	})
	card.MouseEnter:Connect(function()
		TweenService:Create(medallion, FAST, { Size = UDim2.fromOffset(62, 62) }):Play()
	end)
	card.MouseLeave:Connect(function()
		TweenService:Create(medallion, FAST, { Size = UDim2.fromOffset(56, 56) }):Play()
	end)
	card.Activated:Connect(function()
		if champion.Id ~= selectedChampion() then
			MatchController.Send("SelectChampion", champion.Id)
		end
	end)
	cards[champion.Id] = { Frame = card, Stroke = stroke }
end

local function buildPicker()
	picker = UiKit.Create("Frame", {
		Name = "ChampionPicker",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.35,
		Visible = false,
		Active = true,
		ZIndex = 5,
		Parent = screen,
	})
	local champions = playableChampions()
	local columns = math.min(#champions, 4)
	local rows = math.ceil(#champions / columns)
	local gridWidth = columns * CARD_SIZE.X + (columns - 1) * 14
	local gridHeight = rows * CARD_SIZE.Y + (rows - 1) * 14
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(gridWidth + 48, gridHeight + 206),
		Parent = picker,
	})
	UiKit.AutoScale(panel, 820)
	UiKit.Label({
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.new(1, -48, 0, 30),
		Text = "CHOOSE YOUR CHAMPION",
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(24, 50),
		Size = UDim2.new(1, -48, 0, 16),
		Text = "You can swap champions any time in the practice range.",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	local grid = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 80),
		Size = UDim2.fromOffset(gridWidth, gridHeight),
		BackgroundTransparency = 1,
		Parent = panel,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD_SIZE.X, CARD_SIZE.Y),
			CellPadding = UDim2.fromOffset(14, 14),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for index, champion in champions do
		buildCard(champion, index, grid)
	end
	pickerDetail = UiKit.Label({
		Position = UDim2.fromOffset(24, gridHeight + 94),
		Size = UDim2.new(1, -48, 0, 38),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		RichText = true,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = panel,
	})
	pickerConfirm = UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -20),
		Size = UDim2.fromOffset(230, 48),
		Text = "START PRACTICE",
		TextSize = 20,
		Parent = panel,
	}, function()
		if practicing() then
			picker.Visible = false
		else
			enterPractice()
		end
	end)
	UiKit.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -20),
		Size = UDim2.fromOffset(120, 48),
		Text = "BACK",
		TextSize = 18,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = panel,
	}, function()
		picker.Visible = false
	end)
end

local function buildPracticeBar()
	practiceBar = UiKit.Panel({
		Name = "PracticeBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(560, 58),
		Visible = false,
		Parent = screen,
	})
	UiKit.AutoScale(practiceBar, 820)
	UiKit.Label({
		Position = UDim2.fromOffset(18, 9),
		Size = UDim2.fromOffset(300, 22),
		Text = "PRACTICE RANGE",
		Font = Enum.Font.GothamBlack,
		TextSize = 19,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = practiceBar,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(18, 31),
		Size = UDim2.fromOffset(300, 16),
		Text = "Shooters fire at you  ·  Brawlers attack your allies",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = practiceBar,
	})
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -112, 0.5, 0),
		Size = UDim2.fromOffset(120, 38),
		Text = "CHAMPION",
		TextSize = 15,
		Parent = practiceBar,
	}, function()
		if not busy then
			openPicker()
		end
	end)
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(90, 38),
		Text = "LEAVE",
		TextSize = 15,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = practiceBar,
	}, function()
		if not busy then
			leavePractice()
		end
	end)
end

function MainMenuController.Start()
	screen = UiKit.Create("ScreenGui", {
		Name = "MainMenu",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 30,
		Parent = player:WaitForChild("PlayerGui"),
	})
	buildMenu()
	buildPracticeBar()
	buildPicker()
	toast = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -40),
		Size = UDim2.fromOffset(700, 28),
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		TextStrokeTransparency = 0.4,
		Visible = false,
		ZIndex = 8,
		Parent = screen,
	})
	-- Its own screen, so the fade also covers the MENU button (GameMenu draws above the main menu).
	local fadeScreen = UiKit.Create("ScreenGui", {
		Name = "MenuFade",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 50,
		Parent = player.PlayerGui,
	})
	blackout = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = fadeScreen,
	})

	LobbyController.SetSuppressed(true)
	player:GetAttributeChangedSignal("Practicing"):Connect(refresh)
	player:GetAttributeChangedSignal("ChampionId"):Connect(function()
		if picker.Visible then
			refreshPicker()
		end
	end)
	MatchController.StateChanged:Connect(refresh)
	refresh()
	player:SetAttribute("MenuReady", true)
end

return MainMenuController
