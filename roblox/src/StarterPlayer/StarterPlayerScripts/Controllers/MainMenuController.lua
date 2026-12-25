-- Main menu: the first screen after loading. MATCHMAKING (not built yet), VS AI (champion pick with an
-- Easy / Normal / Hard AI difficulty, then a 3v3 with two AI teammates against an AI team; or SPECTATE AI,
-- an all-AI 3v3 to watch), PRACTICE (champion pick, then the practice range) and SETTINGS, over a cinematic
-- flythrough of a Trials dungeon (MenuBackdrop; the old arena orbit when no dungeon kit is imported). While practising it shrinks to a bar at the top with CHAMPION (swap and respawn) and
-- LEAVE (back to the menu); in a VS AI match MatchHudController takes over, and the menu comes back (with
-- a fade) when the match closes. Server notices ("the arena is busy") show as a toast.
-- TRIALS opens the co-op roguelite's party screen (Controllers/Trials/TrialsController); the menu column
-- hides while it is up, and the whole menu (with its camera) while a Trials run is on.
-- PLAY (the big button on top) is the fast way in: a solo Trials run with AI allies at once, as the champion
-- picked last (or the default), through the same TrialAction path as the party screen (CreateParty,
-- SetChampion, StartRun). The champion button beside it opens the picker in "Trials" mode first.
-- ADVENTURE is Pantheon Online (Controllers/Online/HeroSetup, wave 2): with a hero it enters the world at once, else it
-- opens the first-time "Choose your Vessel" screen (its subtitle names the hero: "Your hero: <Name> · Lv N"). The menu
-- column hides while that screen is up, and the whole menu while the player is in the world (attribute InWorld), where
-- the top bar's LEAVE sends LeaveWorld. (The wave-1 CharacterSelect is used only if HeroSetup is missing.)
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
local MenuBackdrop = require(script.Parent.MenuBackdrop)

-- The title screen wears Pantheon Online's dark-and-gold (OnlineUi) rather than the arena-era purple.
local Theme = table.clone(UiKit.Theme)
Theme.Accent = Color3.fromRGB(240, 196, 92)
Theme.Panel = Color3.fromRGB(16, 13, 10)
Theme.PanelLight = Color3.fromRGB(34, 27, 20)
Theme.PanelStroke = Color3.fromRGB(122, 94, 52)
Theme.Subtext = Color3.fromRGB(206, 190, 160)
local MainMenuController = {}

local player = Players.LocalPlayer
local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local SLOT_KEYS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPC" }
local CARD_SIZE = Vector2.new(150, 172)
local QUICK_ALLIES = 2 -- AI allies in a PLAY run (a party holds 4 with the bots)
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
local pickerMode = "Practice" -- or "VsAI"
local difficulty = Config.Bots.DefaultDifficulty
local pickerPanel: Frame
local pickerTitle: TextLabel
local pickerHint: TextLabel
local pickerGridHeight = 0
local difficultyRow: Frame
local difficultyButtons: { [string]: TextButton } = {}
local spectateButton: TextButton
local lastNoticeAt = 0 -- os.clock() of the last server notice (a refused start ends its fade early)
local menuShown: boolean? = nil -- the menu's last visibility (the camera override follows its changes)
local playSubtitle: TextLabel? = nil
local playMonogram: TextLabel? = nil
local playPortrait: ImageLabel? = nil
local playMedallionStroke: UIStroke? = nil
local menuColumn: Frame? = nil
local menuButtons: Frame? = nil
local menuWasVisible = false

local function practicing(): boolean
	return player:GetAttribute("Practicing") == true
end

-- Trials (co-op roguelite): loaded lazily and guarded, so the menu works without it.
local trialsController: any = nil
local function trials(): any
	if trialsController == nil then
		local folder = script.Parent:FindFirstChild("Trials")
		local module = folder and folder:FindFirstChild("TrialsController")
		if module then
			local ok, result = pcall(require, module)
			trialsController = if ok and type(result) == "table" then result else false
		end
	end
	return trialsController or nil
end

-- "Party" (its party screen is up, over the menu backdrop), "Run" (in a run) or nil.
local function trialsMode(): string?
	local t = trials()
	if t and type(t.GetMode) == "function" then
		return t.GetMode()
	end
	return nil
end

-- The Trials remotes (created by the server at start; looked up lazily so the menu never waits on them).
local function trialRemote(name: string): RemoteEvent?
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local remote = remotes and remotes:FindFirstChild(name)
	return if remote and remote:IsA("RemoteEvent") then remote else nil
end

-- Pantheon Online (ONLINE.md): loaded lazily and guarded like Trials, so the menu works without it.
local onlineModules: { [string]: any } = {}
local function online(name: string): any
	if onlineModules[name] == nil then
		local folder = script.Parent:FindFirstChild("Online")
		local module = folder and folder:FindFirstChild(name)
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		onlineModules[name] = if ok and type(result) == "table" then result else false
	end
	return onlineModules[name] or nil
end

local function inWorld(): boolean
	return player:GetAttribute("InWorld") == true
end

local function adventureOpen(): boolean
	for _, name in { "HeroSetup", "CharacterSelect" } do
		local screen = online(name)
		if screen ~= nil and type(screen.IsOpen) == "function" and screen.IsOpen() then
			return true
		end
	end
	return false
end

-- The Online hero from the latest Profile ({ Hero = {Name, ChampionId, Level} }; wave-1 profiles: Characters[1]).
local function onlineHero(): any
	local client = online("OnlineClient")
	local profile = client and type(client.Get) == "function" and client.Get("Profile")
	if type(profile) ~= "table" then
		return nil
	end
	if type(profile.Hero) == "table" then
		return profile.Hero
	end
	local list = profile.Characters
	return if type(list) == "table" and type(list[1]) == "table" then list[1] else nil
end

local function inMenu(): boolean
	return not practicing() and not inWorld() and not MatchController.IsInMatch() and not MatchController.InVsMatch() and trialsMode() ~= "Run"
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

-- The menu backdrop's camera while the menu is up (a flythrough of a Trials dungeon, MenuBackdrop, or the arena
-- orbit when no dungeon kit is imported); otherwise the game's (or SpectateController's).
local worldBackdrop: any = nil
local function getWorldBackdrop(): any
	if worldBackdrop == nil then
		worldBackdrop = online("WorldBackdrop") or false
	end
	return worldBackdrop or nil
end

function MainMenuController.RefreshCamera()
	local wb = getWorldBackdrop()
	if inMenu() and wb and wb.Available() then
		MenuBackdrop.Hide()
		wb.Show()
		CameraController.SetOverride(wb.Shot)
		return
	end
	if wb then
		wb.Hide()
	end
	if inMenu() and MenuBackdrop.Available() then
		MenuBackdrop.Show()
		CameraController.SetOverride(MenuBackdrop.Shot)
	else
		MenuBackdrop.Hide()
		CameraController.SetOverride(if inMenu() then menuShot else nil)
	end
end

-- The column slides in and its buttons follow one after another, each time the menu comes up.
local ENTRANCE = TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local function playEntrance()
	local column, buttons = menuColumn, menuButtons
	if not column or not buttons then
		return
	end
	column.Position = UDim2.new(0, 24, 0.5, 0)
	TweenService:Create(column, ENTRANCE, { Position = UDim2.new(0, 72, 0.5, 0) }):Play()
	local holders = {}
	for _, holder in buttons:GetChildren() do
		if holder:IsA("GuiObject") then
			table.insert(holders, holder)
		end
	end
	table.sort(holders, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for i, holder in holders do
		for _, child in holder:GetChildren() do
			if child:IsA("GuiButton") then
				local home = child:GetAttribute("HomePosition")
				if typeof(home) ~= "UDim2" then
					home = child.Position
					child:SetAttribute("HomePosition", home)
				end
				child.Position = home - UDim2.fromOffset(60, 0)
				TweenService:Create(child, TweenInfo.new(0.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.08 + i * 0.05), { Position = home }):Play()
			end
		end
	end
end

local function refresh()
	local menu = inMenu()
	menuRoot.Visible = menu and trialsMode() == nil and not adventureOpen()
	if menuRoot.Visible and not menuWasVisible then
		playEntrance()
	end
	menuWasVisible = menuRoot.Visible
	-- in the world the bar is gone (its LEAVE and key hints live in the MENU panel): the top of the screen stays clear
	practiceBar.Visible = practicing() and not MatchController.IsInMatch() and not MatchController.InVsMatch()
	-- in the world the same bar names the mode, and its LEAVE goes back to the menu (LeaveWorld)
	local world = inWorld() and not practicing()
	practiceBar:SetAttribute("World", world)
	local barTitle, barSub, barChampion = practiceBar:FindFirstChild("Title"), practiceBar:FindFirstChild("Subtitle"), practiceBar:FindFirstChild("Champion")
	if barTitle and barSub and barChampion then
		barTitle.Text = if world then "ADVENTURE" else "PRACTICE RANGE"
		barSub.Text = if world then "I inventory  ·  K abilities  ·  L quests  ·  M map  ·  F talk  ·  Z pick up" else "Shooters fire at you  ·  Brawlers attack your allies"
		barChampion.Visible = not world
	end
	if not menu and not practicing() then
		picker.Visible = false
	end
	MenuController.SetButtonVisible(not menu)
	-- only on a change, so a spectating camera (SpectateController's override) is not cleared by every update
	if menu ~= menuShown then
		menuShown = menu
		MainMenuController.RefreshCamera()
	end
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
	local vsAI = pickerMode == "VsAI" and not practicing()
	local trialsPick = pickerMode == "Trials" and not practicing()
	pickerConfirm.Text = if practicing() then "DONE" elseif vsAI then "PLAY VS AI" elseif trialsPick then "PLAY TRIALS" else "START PRACTICE"
	pickerTitle.Text = if vsAI then "VS AI  ·  CHOOSE YOUR CHAMPION" elseif trialsPick then "TRIALS  ·  CHOOSE YOUR CHAMPION" else "CHOOSE YOUR CHAMPION"
	pickerHint.Text = if vsAI
		then "3v3: you and two AI teammates against an AI team. The AI fills the lanes you don't."
		elseif trialsPick then string.format("A run with %d AI allies: clear the rooms, pick Aspects, beat the warden.", QUICK_ALLIES)
		else "You can swap champions any time in the practice range."
	difficultyRow.Visible = vsAI
	spectateButton.Visible = vsAI
	pickerPanel.Size = UDim2.fromOffset(pickerPanel.Size.X.Offset, pickerGridHeight + (if vsAI then 276 else 206))
	for level, button in difficultyButtons do
		local on = level == difficulty
		button.BackgroundColor3 = if on then Theme.Accent else Theme.PanelLight
		button.TextColor3 = if on then Color3.fromRGB(16, 12, 30) else Theme.Text
	end
end

-- The champion picker; mode "Practice", "VsAI" or "Trials" (nil keeps the last one).
local function openPicker(mode: string?)
	if mode then
		pickerMode = mode
	end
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

local function playVsAI()
	picker.Visible = false
	local championId = selectedChampion()
	local sentAt = os.clock()
	transition(function()
		MatchController.Send("PlayVsAI", { ChampionId = championId, Difficulty = difficulty })
	end, function()
		return (MatchController.InVsMatch() and characterIn(Config.Arena)) or lastNoticeAt >= sentAt
	end)
end

local function spectateAI()
	picker.Visible = false
	local sentAt = os.clock()
	transition(function()
		MatchController.Send("SpectateAI", difficulty)
	end, function()
		return MatchController.IsSpectating() or lastNoticeAt >= sentAt
	end)
end

-- PLAY: straight into a solo Trials run with AI allies, the way the party screen starts one (TRIALS.md protocol):
-- CreateParty (reuses our own one-person party, or leaves a bigger one), SetChampion, StartRun as its host. One
-- remote keeps the order. Arrives when TrialsController sees the run's first RunState; a refusal comes back as a
-- TrialEvent "Notice", which ends the fade early (see the listener in Start).
local function quickPlay()
	picker.Visible = false
	local remote = trialRemote("TrialAction")
	if not remote then
		showToast("The Trials aren't ready on this server yet. Try again in a moment.", Theme.Warning)
		return
	end
	local championId = selectedChampion()
	local sentAt = os.clock()
	transition(function()
		remote:FireServer("CreateParty")
		remote:FireServer("SetChampion", championId)
		remote:FireServer("StartRun", { AllyBots = QUICK_ALLIES })
	end, function()
		return trialsMode() == "Run" or lastNoticeAt >= sentAt
	end)
end

local function refreshPlayButton()
	local hero = onlineHero()
	local champion = ChampionDefinitions[(hero and hero.ChampionId) or selectedChampion()]
	if not champion then
		return
	end
	if playSubtitle then
		if hero then
			local name = if typeof(hero.Name) == "string" and hero.Name ~= "" then hero.Name else player.DisplayName
			-- the class is the character (the body is cosmetic); older servers send no Class
			local class = if typeof(hero.Class) == "string" then hero.Class else nil
			playSubtitle.Text = if class
				then string.format("%s  ·  Level %d %s", name, tonumber(hero.Level) or 1, class)
				else string.format("%s  ·  Level %d", name, tonumber(hero.Level) or 1)
		else
			playSubtitle.Text = "Awaken your hero"
		end
	end
	local appearance = champion.Appearance
	if playMonogram and appearance then
		playMonogram.Text = appearance.Monogram or ""
		playMonogram.TextColor3 = appearance.Accent or Theme.Text
	end
	if playPortrait then
		-- the painted champion portrait (Shared/Icons "Champion") replaces the monogram when there is one
		local ok, url = pcall(function()
			return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Icons")).Get("Champion", champion.Id)
		end)
		local has = ok and type(url) == "string" and url ~= ""
		playPortrait.Image = if has then url else ""
		playPortrait.Visible = has
		if playMonogram then
			playMonogram.Visible = not has
		end
	end
	if playMedallionStroke and appearance then
		playMedallionStroke.Color = appearance.Accent or Theme.Accent
	end
end

local function leavePractice()
	picker.Visible = false
	if inWorld() and not practicing() then
		local onlineClient = online("OnlineClient")
		transition(function()
			if onlineClient and type(onlineClient.Send) == "function" then
				onlineClient.Send("LeaveWorld")
			end
		end, function()
			return not inWorld()
		end)
		return
	end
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

-- PLAY: the big first button (a solo Trials run at once), with the champion it will use beside it.
local function buildPlayButton(order: number, parent: Instance)
	local holder = UiKit.Create("Frame", {
		Name = "Play",
		Size = UDim2.fromOffset(400, 96),
		BackgroundTransparency = 1,
		LayoutOrder = order,
		Parent = parent,
	})
	local ink = Color3.fromRGB(16, 12, 30)
	local button: TextButton = UiKit.Create("TextButton", {
		Size = UDim2.new(1, -108, 1, 0),
		BackgroundColor3 = Theme.Accent,
		AutoButtonColor = false,
		Text = "",
		Parent = holder,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(Color3.new(1, 1, 1), 0)
	stroke.Parent = button
	UiKit.Label({
		Position = UDim2.fromOffset(24, 8),
		Size = UDim2.new(1, -70, 0, 50),
		Text = "PLAY",
		Font = Enum.Font.GothamBlack,
		TextSize = 46,
		TextColor3 = ink,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	playSubtitle = UiKit.Label({
		Position = UDim2.fromOffset(24, 60),
		Size = UDim2.new(1, -60, 0, 20),
		Text = "Trials",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Color3.fromRGB(78, 52, 16),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = button,
	})
	local arrow = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -18, 0.5, 0),
		Size = UDim2.fromOffset(40, 50),
		Text = "»",
		Font = Enum.Font.GothamBlack,
		TextSize = 44,
		TextColor3 = ink,
		Parent = button,
	})
	button.MouseEnter:Connect(function()
		TweenService:Create(stroke, FAST, { Thickness = 3 }):Play()
		TweenService:Create(arrow, FAST, { Position = UDim2.new(1, -10, 0.5, 0) }):Play()
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(stroke, FAST, { Thickness = 0 }):Play()
		TweenService:Create(arrow, FAST, { Position = UDim2.new(1, -18, 0.5, 0) }):Play()
	end)
	local function adventure()
		if busy then
			return
		end
		local setup = online("HeroSetup")
		if setup and type(setup.Adventure) == "function" then
			setup.Adventure()
			refresh()
		else
			showToast("The world isn't available right now.", Theme.Warning)
		end
	end
	button.Activated:Connect(adventure)

	-- the champion PLAY will use; opens the picker (its confirm then plays)
	local champ: TextButton = UiKit.Create("TextButton", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(98, 96),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 0.15,
		AutoButtonColor = false,
		Text = "",
		Parent = holder,
	}, { UiKit.Corner(8), UiKit.Stroke(Theme.PanelStroke, 2) })
	local medallion = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = Theme.PanelLight,
		Parent = champ,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	playMedallionStroke = UiKit.Stroke(Theme.Accent, 3)
	playMedallionStroke.Parent = medallion
	playMonogram = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Parent = medallion,
	})
	playPortrait = UiKit.Create("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.94),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Crop,
		Visible = false,
		Parent = medallion,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.new(1, -8, 0, 16),
		Text = "HERO",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = champ,
	})
	champ.MouseEnter:Connect(function()
		TweenService:Create(medallion, FAST, { Size = UDim2.fromOffset(54, 54) }):Play()
	end)
	champ.MouseLeave:Connect(function()
		TweenService:Create(medallion, FAST, { Size = UDim2.fromOffset(48, 48) }):Play()
	end)
	champ.Activated:Connect(adventure)
	refreshPlayButton()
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
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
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
		Name = "Column",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 72, 0.5, 0),
		Size = UDim2.fromOffset(440, 878),
		BackgroundTransparency = 1,
		Parent = menuRoot,
	})
	UiKit.AutoScale(column, 820)

	UiKit.Label({
		Size = UDim2.new(1, 0, 0, 18),
		Text = "AN ACTION RPG OF THE GODS",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(-4, 16),
		Size = UDim2.new(1, 0, 0, 92),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 96,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})
	local arena = UiKit.Label({
		Position = UDim2.fromOffset(-2, 60),
		Size = UDim2.new(1, 0, 0, 100),
		Text = "MYTH MMO",
		TextScaled = true,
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
		Text = "One hero. Every god's power. Forge your legend.",
		Font = Enum.Font.GothamMedium,
		TextSize = 17,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = column,
	})

	local buttons = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 240),
		Size = UDim2.new(1, 0, 0, 618),
		BackgroundTransparency = 1,
		Parent = column,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 14) }),
	})

	menuColumn = column
	menuButtons = buttons
	buildPlayButton(0, buttons)

	-- Pantheon Online is the game: PLAY (above) enters the world with your hero or awakens one. The arena-era modes
	-- (quick Trials, TRIALS, VS AI, PRACTICE, MATCHMAKING) are no longer on the title screen; their code stays.
	local onlineClient = online("OnlineClient")
	if onlineClient and onlineClient.Changed then
		onlineClient.Changed:Connect(function(kind: string)
			if kind == "Profile" or kind == "Character" or kind == "LevelUp" then
				refreshPlayButton()
			end
		end)
	end
	menuButton(6, "SETTINGS", "Keybinds, audio, graphics and more", false, buttons, function()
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
	pcall(function() -- champion mastery level badge (Controllers/Trials/MasteryUi); opens the mastery panel
		local trialsFolder = script.Parent:FindFirstChild("Trials")
		require((trialsFolder :: Instance):FindFirstChild("MasteryUi") :: ModuleScript).Badge(card, champion.Id)
	end)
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
	-- Wide rather than tall (screens are landscape): about three rows, at least four columns.
	local columns = math.min(#champions, math.max(4, math.ceil(#champions / 3)))
	local rows = math.ceil(#champions / columns)
	local gridWidth = columns * CARD_SIZE.X + (columns - 1) * 14
	local gridHeight = rows * CARD_SIZE.Y + (rows - 1) * 14
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(gridWidth + 48, gridHeight + 206),
		Parent = picker,
	})
	pickerPanel = panel
	pickerGridHeight = gridHeight
	UiKit.AutoScale(panel, 820)
	pickerTitle = UiKit.Label({
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.new(1, -48, 0, 30),
		Text = "CHOOSE YOUR CHAMPION",
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	pickerHint = UiKit.Label({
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
		if busy then
			return
		elseif practicing() then
			picker.Visible = false
		elseif pickerMode == "VsAI" then
			playVsAI()
		elseif pickerMode == "Trials" then
			quickPlay()
		else
			enterPractice()
		end
	end)

	-- VS AI only: the AI difficulty (left) and SPECTATE AI (right), in a row over the buttons.
	local levels = Config.Bots.DifficultyOrder
	local levelWidth, gap = 84, 6
	difficultyRow = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, gridHeight + 140),
		Size = UDim2.fromOffset(#levels * levelWidth + (#levels - 1) * gap, 60),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = panel,
	})
	UiKit.Label({
		Size = UDim2.new(1, 0, 0, 14),
		Text = "AI DIFFICULTY",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = difficultyRow,
	})
	for index, level in levels do
		difficultyButtons[level] = UiKit.Button({
			Position = UDim2.fromOffset((index - 1) * (levelWidth + gap), 18),
			Size = UDim2.fromOffset(levelWidth, 40),
			Text = string.upper(level),
			TextSize = 14,
			BackgroundColor3 = Theme.PanelLight,
			TextColor3 = Theme.Text,
			Parent = difficultyRow,
		}, function()
			difficulty = level
			refreshPicker()
		end)
	end
	spectateButton = UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, gridHeight + 158),
		Size = UDim2.fromOffset(170, 40),
		Text = "SPECTATE AI",
		TextSize = 16,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Visible = false,
		Parent = panel,
	}, function()
		if not busy and not practicing() then
			spectateAI()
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
		Name = "Title",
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
		Name = "Subtitle",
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
		Name = "Champion",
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
	MenuController.SetLeaveHandler(leavePractice)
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
	-- Pantheon Online: the world hides the menu; the character select hides its column
	player:GetAttributeChangedSignal("InWorld"):Connect(refresh)
	for _, name in { "HeroSetup", "CharacterSelect" } do
		local screen = online(name)
		if screen and screen.VisibilityChanged then
			screen.VisibilityChanged:Connect(refresh)
		end
	end
	player:GetAttributeChangedSignal("ChampionId"):Connect(function()
		refreshPlayButton()
		if picker.Visible then
			refreshPicker()
		end
	end)
	-- Trials notices (a refused PLAY / START, "X isn't ready"): shown here, since nothing else draws them, and they
	-- end a PLAY fade early. Not during a run, where TrialsController owns the screen.
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
		local event = remotes and remotes:WaitForChild("TrialEvent", 30)
		if not (event and event:IsA("RemoteEvent")) then
			return
		end
		event.OnClientEvent:Connect(function(kind, data)
			if kind ~= "Notice" then
				return
			end
			lastNoticeAt = os.clock()
			local text = type(data) == "table" and data.Text
			if typeof(text) == "string" and text ~= "" and trialsMode() ~= "Run" then
				showToast(text, Theme.Warning)
			end
		end)
	end)
	MatchController.StateChanged:Connect(refresh)
	MatchController.VsStateChanged:Connect(refresh)
	local t = trials()
	if t and t.ModeChanged then
		t.ModeChanged:Connect(refresh)
	end
	MatchController.VsClosed:Connect(function()
		-- back to the menu through black, as the match's players are sent to the lobby
		transition(refresh, function()
			return not MatchController.InVsMatch()
		end)
	end)
	MatchController.Notice:Connect(function(text: string)
		lastNoticeAt = os.clock()
		if text ~= "" then
			showToast(text, Theme.Warning)
		end
	end)
	refresh()
	player:SetAttribute("MenuReady", true)
end

return MainMenuController
