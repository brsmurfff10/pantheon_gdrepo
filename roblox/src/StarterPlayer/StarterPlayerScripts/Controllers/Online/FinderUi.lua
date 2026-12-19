-- Pantheon Online Dungeon Finder (roblox/ONLINE.md "Dungeon Finder"; server Services/Online/FinderService, data
-- Shared/Online/Raids). Three pieces:
--  * the window (Keybinds "DungeonFinder", default , (Comma); also Melinoë's "Find me a group" through OnlineEvent
--    "OpenScreen" { Screen = "Finder" }): the activities on the left (dungeons and the Halls of Erebus raid, with
--    their level, size and seats), the chosen one on the right (blurb, the seats by role, the raid's weekly
--    lockout and Umbral Shards), your role (the roles your class may take), QUEUE / LEAVE QUEUE and, queued,
--    START WITH COMPANIONS (AI companions in the empty seats);
--  * the HUD queue chip under the Season Pass button while queued: the activity, time in queue and the estimated
--    wait; click it to open the window;
--  * the ready check: when a group is found, a card with every seat (role glyph, name, accepted tick), a countdown
--    bar and ACCEPT / DECLINE (a horn plays unless Settings > Gameplay > Ready Check Sound is off).
-- OnlineEvent read: "Lfg", "LfgProposal", "OpenScreen". OnlineAction sent: LfgInfo, LfgQueue(activityId, role),
--   LfgLeave, LfgRespond(proposalId, accept), LfgStartAnyway.
-- API: FinderUi.Start(), FinderUi.Toggle(open?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local Raids = require(Shared:WaitForChild("Online"):WaitForChild("Raids"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local FinderUi = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold
local SUB = Color3.fromRGB(170, 160, 150)
local VIOLET = OnlineUi.Raid -- the raid accent (was violet)
local WIDTH, HEIGHT = 720, 470

local state: any = nil
local selected: string = "Necropolis"
local chosenRole: string? = nil
local rolePicked = false -- the player clicked a role (else their class's first role)
local open = false

local gui: ScreenGui
local window: Frame
local listFrame: ScrollingFrame
local cards: { [string]: TextButton } = {}
local detailTitle: TextLabel
local detailKind: TextLabel
local detailBlurb: TextLabel
local seatsLabel: TextLabel
local lockLabel: TextLabel
local roleButtons: { [string]: TextButton } = {}
local queueButton: TextButton
local anywayButton: TextButton
local statusLabel: TextLabel
local noteLabel: TextLabel

local chip: TextButton
local chipLabel: TextLabel

local proposalGui: ScreenGui
local card: Frame
local cardTitle: TextLabel
local cardSub: TextLabel
local seatList: Frame
local timerFill: Frame
local acceptButton: TextButton
local declineButton: TextButton
local proposal: any = nil
local responded = false

local function fmtTime(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function roleColor(role: string): Color3
	local info = Raids.RoleInfo[role]
	return if info then info.Color else SUB
end

local function roleGlyph(role: string): string
	local info = Raids.RoleInfo[role]
	return if info then info.Glyph else "●"
end

local function keyText(): string
	local ok, key = pcall(Keybinds.Get, player, "DungeonFinder")
	return if ok and typeof(key) == "EnumItem" then Keybinds.KeyText(key.Name) else ","
end

local function activityById(id: string?): any
	if not state or not id then
		return Raids.Activity(id)
	end
	for _, a in state.Activities or {} do
		if a.Id == id then
			return a
		end
	end
	return Raids.Activity(id)
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

local function seatsText(roles: any): string
	local parts = {}
	for _, role in Raids.Roles do
		local n = roles and roles[role] or 0
		if n > 0 then
			table.insert(parts, string.format('<font color="%s">%s</font> %d %s', OnlineUi.Hex(roleColor(role)), roleGlyph(role), n, Raids.RoleInfo[role].Name))
		end
	end
	return table.concat(parts, "    ")
end

local refresh: () -> ()

local function buildCard(activity: any, index: number)
	local button = UiKit.Create("TextButton", {
		Name = activity.Id,
		Size = UDim2.new(1, -8, 0, 62),
		LayoutOrder = index,
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		AutoButtonColor = false,
		Text = "",
		Parent = listFrame,
	}, { UiKit.Corner(4) })
	OnlineUi.Plate(button, if activity.Kind == "Raid" then VIOLET else nil)
	UiKit.Label({
		Name = "Name",
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -24, 0, 20),
		Text = activity.Name,
		TextSize = 16,
		Font = Enum.Font.GothamBold,
		TextColor3 = if activity.Kind == "Raid" then VIOLET else GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	UiKit.Label({
		Name = "Info",
		Position = UDim2.fromOffset(12, 32),
		Size = UDim2.new(1, -24, 0, 18),
		RichText = true,
		Text = string.format("%s  ·  Lv %d+  ·  %d players", if activity.Kind == "Raid" then "RAID" else "Dungeon", activity.MinLevel, activity.Size),
		TextSize = 12,
		Font = Enum.Font.Gotham,
		TextColor3 = SUB,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	button.Activated:Connect(function()
		selected = activity.Id
		chosenRole = nil
		OnlineUi.Sound("ui_click")
		refresh()
	end)
	cards[activity.Id] = button
end

local function build()
	gui = OnlineUi.Gui("OnlineFinder", 9)
	window = OnlineUi.Window({
		Name = "DungeonFinder",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 900)
	OnlineUi.Title(window, "DUNGEON FINDER")
	OnlineUi.CloseButton(window, function()
		FinderUi.Toggle(false)
	end)

	listFrame = UiKit.Create("ScrollingFrame", {
		Name = "Activities",
		Position = UDim2.fromOffset(18, 62),
		Size = UDim2.fromOffset(250, HEIGHT - 80),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	for i, activity in Raids.Activities do
		buildCard(activity, i)
	end

	local detail = UiKit.Create("Frame", {
		Name = "Detail",
		Position = UDim2.fromOffset(284, 62),
		Size = UDim2.fromOffset(WIDTH - 302, HEIGHT - 80),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		Parent = window,
	}, { UiKit.Corner(4) })
	OnlineUi.Well(detail)
	detailTitle = UiKit.Label({
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.new(1, -32, 0, 26),
		Text = "",
		TextSize = 22,
		Font = Enum.Font.GothamBlack,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	})
	detailKind = UiKit.Label({
		Position = UDim2.fromOffset(16, 40),
		Size = UDim2.new(1, -32, 0, 16),
		Text = "",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = SUB,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	})
	detailBlurb = UiKit.Label({
		Position = UDim2.fromOffset(16, 62),
		Size = UDim2.new(1, -32, 0, 40),
		Text = "",
		TextSize = 13,
		Font = Enum.Font.Gotham,
		TextColor3 = Color3.fromRGB(220, 210, 196),
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = detail,
	})
	seatsLabel = UiKit.Label({
		Position = UDim2.fromOffset(16, 108),
		Size = UDim2.new(1, -32, 0, 20),
		RichText = true,
		Text = "",
		TextSize = 14,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	})
	lockLabel = UiKit.Label({
		Position = UDim2.fromOffset(16, 132),
		Size = UDim2.new(1, -32, 0, 36),
		RichText = true,
		Text = "",
		TextSize = 12,
		Font = Enum.Font.Gotham,
		TextColor3 = SUB,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = detail,
	})
	OnlineUi.Rule(detail, 300, UDim2.new(0.5, 0, 0, 178))
	UiKit.Label({
		Position = UDim2.fromOffset(16, 190),
		Size = UDim2.new(1, -32, 0, 16),
		Text = "YOUR ROLE",
		TextSize = 12,
		Font = Enum.Font.GothamBlack,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = detail,
	})
	for i, role in Raids.Roles do
		local info = Raids.RoleInfo[role]
		local button = OnlineUi.Button({
			Position = UDim2.fromOffset(16 + (i - 1) * 128, 212),
			Size = UDim2.fromOffset(118, 40),
			Text = `<font color="{OnlineUi.Hex(roleColor(role))}">{info.Glyph}</font>  {string.upper(info.Name)}`,
			RichText = true,
			TextSize = 14,
			Parent = detail,
		}, false, function()
			if state and state.Queue then
				return
			end
			chosenRole = role
			rolePicked = true
			OnlineUi.Sound("ui_click")
			refresh()
		end)
		roleButtons[role] = button
	end
	statusLabel = UiKit.Label({
		Position = UDim2.fromOffset(16, 266),
		Size = UDim2.new(1, -32, 0, 44),
		RichText = true,
		Text = "",
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.fromRGB(230, 222, 210),
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = detail,
	})
	queueButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -16),
		Size = UDim2.fromOffset(170, 42),
		Text = "QUEUE",
		TextSize = 16,
		Parent = detail,
	}, true, function()
		OnlineUi.Sound("ui_click")
		if state and state.Queue then
			OnlineClient.Send("LfgLeave")
		else
			local activity = activityById(selected)
			local role = chosenRole or (state and state.Primary) or "Damage"
			if activity then
				OnlineClient.Send("LfgQueue", activity.Id, role)
			end
		end
	end)
	anywayButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -16),
		Size = UDim2.fromOffset(222, 42),
		Text = "START WITH COMPANIONS",
		TextSize = 13,
		Visible = false,
		Parent = detail,
	}, false, function()
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("LfgStartAnyway")
	end)
	noteLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -64),
		Size = UDim2.new(1, -32, 0, 30),
		Text = "",
		TextSize = 11,
		Font = Enum.Font.Gotham,
		TextColor3 = SUB,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = detail,
	})
end

refresh = function()
	if not window then
		return
	end
	local queued = state and state.Queue
	if queued then
		selected = queued.ActivityId
	end
	for id, button in cards do
		local stroke = button:FindFirstChildOfClass("UIStroke")
		button.BackgroundColor3 = if id == selected then Color3.fromRGB(58, 46, 40) else OnlineUi.Cell
		if stroke then
			stroke.Thickness = if id == selected then 2 else 1
		end
		local info = button:FindFirstChild("Info") :: TextLabel?
		local a = activityById(id)
		if info and a then
			local text = string.format("%s  ·  Lv %d+  ·  %d players", if a.Kind == "Raid" then "RAID" else "Dungeon", a.MinLevel, a.Size)
			if queued and queued.ActivityId == id then
				text ..= `  ·  <font color="#{OnlineUi.Hex(GOLD)}">QUEUED</font>`
			end
			info.Text = text
		end
	end
	local activity = activityById(selected)
	if not activity then
		return
	end
	detailTitle.Text = activity.Name
	detailTitle.TextColor3 = if activity.Kind == "Raid" then VIOLET else GOLD
	detailKind.Text = string.format("%s  ·  LEVEL %d+  ·  %d PLAYERS", if activity.Kind == "Raid" then "RAID" else "DUNGEON", activity.MinLevel, activity.Size)
	detailBlurb.Text = activity.Blurb or ""
	seatsLabel.Text = seatsText(activity.Roles)
	local raid = state and state.Raid
	if activity.Kind == "Raid" and raid then
		local parts = {}
		for _, key in Raids.Erebus.BossOrder do
			local boss = Raids.Erebus.Bosses[key]
			local locked = raid.Lockout and raid.Lockout[key]
			table.insert(parts, string.format('%s <font color="#%s">%s</font>', boss.Name, if locked then "ff8a7a" else "8ef0a0", if locked then "LOOTED" else "AVAILABLE"))
		end
		local reset = (tonumber(raid.ResetAt) or 0) - os.time()
		lockLabel.Text = string.format('%s<br/>Weekly reset in %dd %dh  ·  <font color="%s">◆ %d Umbral Shards</font>',
			table.concat(parts, "   "), math.max(math.floor(reset / 86400), 0), math.max(math.floor(reset % 86400 / 3600), 0),
			OnlineUi.Hex(VIOLET), tonumber(raid.Shards) or 0)
	else
		lockLabel.Text = "Companions fill any seat the queue can't: you can always go in."
	end
	-- roles
	local allowed = {}
	for _, role in (state and state.Roles) or { "Damage" } do
		allowed[role] = true
	end
	if chosenRole == nil or not allowed[chosenRole] or (not rolePicked and state and state.Primary) then
		chosenRole = (state and state.Primary) or "Damage"
	end
	local myRole = if queued then queued.Role else chosenRole
	for role, button in roleButtons do
		local enabled = allowed[role] == true and not queued
		-- the shared selection look (gold edge on a lifted cell); the role keeps its colour in the glyph only
		OnlineUi.Select(button, role == myRole)
		button.TextColor3 = if role == myRole then OnlineUi.GoldPale elseif allowed[role] then OnlineUi.Text else OnlineUi.Muted
		button.AutoButtonColor = false
		button.Active = enabled
	end
	-- status
	local level = state and state.Level or 1
	if queued then
		local since = workspace:GetServerTimeNow() - (tonumber(queued.Since) or workspace:GetServerTimeNow())
		local found = {}
		for _, role in Raids.Roles do
			local need = queued.Needed and queued.Needed[role] or 0
			local have = math.min(queued.Found and queued.Found[role] or 0, need)
			table.insert(found, string.format('<font color="%s">%s %d/%d</font>', OnlineUi.Hex(roleColor(role)), roleGlyph(role), have, need))
		end
		statusLabel.Text = string.format("IN QUEUE  %s   ·   est. wait %s<br/>%s",
			fmtTime(since), fmtTime(tonumber(queued.EstWait) or 0), table.concat(found, "   "))
		queueButton.Text = "LEAVE QUEUE"
		anywayButton.Visible = queued.Leader == true and not queued.Proposal
		noteLabel.Text = string.format("Companions fill the empty seats after %ds in queue.", tonumber(queued.Backfill) or 0)
	else
		statusLabel.Text = if state and state.Group then "You are in a Finder group." elseif level < activity.MinLevel
			then string.format('<font color="#ff8a7a">Requires level %d (you are %d).</font>', activity.MinLevel, level)
			else ""
		queueButton.Text = if state and state.PartySize and state.PartySize > 1 then "QUEUE PARTY" else "QUEUE"
		anywayButton.Visible = false
		noteLabel.Text = if state and state.Leader == false then "Only your party leader can queue the party." else
			string.format("Press [%s] to open the Finder anywhere in the world.", keyText())
	end
	OnlineUi.SetEnabled(queueButton, queued ~= nil or (level >= activity.MinLevel and (state == nil or state.Leader ~= false)))
	if queued then
		queueButton.BackgroundColor3 = Color3.fromRGB(160, 70, 60)
		queueButton.TextColor3 = Color3.new(1, 1, 1)
	end
end

----------------------------------------------------------------------------------------------------
-- HUD chip
----------------------------------------------------------------------------------------------------

local function buildChip()
	local hud = OnlineUi.Gui("OnlineFinderChip", 6)
	chip = UiKit.Create("TextButton", {
		Name = "FinderChip",
		Position = UDim2.fromOffset(16, 160),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = hud,
	}, {
		UiKit.Corner(6),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	local stroke = UiKit.Stroke(VIOLET, 1)
	stroke.Transparency = 0.4
	stroke.Parent = chip
	OnlineUi.Chip(chip)
	chipLabel = UiKit.Label({
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		RichText = true,
		Text = "",
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		Parent = chip,
	})
	chip.Activated:Connect(function()
		FinderUi.Toggle(true)
	end)
end

local function placeChip()
	local queued = state and state.Queue
	chip.Visible = queued ~= nil and (OnlineClient.InWorld() or player:GetAttribute("InWorld") == true)
	if not chip.Visible then
		return
	end
	local since = workspace:GetServerTimeNow() - (tonumber(queued.Since) or workspace:GetServerTimeNow())
	chipLabel.Text = string.format('<font color="%s">◆ FINDER</font>  %s  <font color="#A89C88">%s · est %s</font>',
		OnlineUi.Hex(VIOLET), OnlineUi.EscapeRich(queued.Name or ""), fmtTime(since), fmtTime(tonumber(queued.EstWait) or 0))
	-- under the Season Pass button when it's there
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local passGui = playerGui and playerGui:FindFirstChild("OnlinePassButton")
	local pass = passGui and passGui:FindFirstChild("PassButton")
	if pass and pass:IsA("GuiObject") and pass.Visible then
		chip.Position = UDim2.new(pass.Position.X.Scale, pass.Position.X.Offset, pass.Position.Y.Scale, pass.Position.Y.Offset + 32)
	else
		chip.Position = UDim2.fromOffset(16, 160)
	end
end

----------------------------------------------------------------------------------------------------
-- Ready check
----------------------------------------------------------------------------------------------------

local function buildProposal()
	proposalGui = OnlineUi.Gui("OnlineReadyCheck", 14)
	card = OnlineUi.Window({
		Name = "ReadyCheck",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 90),
		Size = UDim2.fromOffset(440, 330),
		Visible = false,
		Parent = proposalGui,
	})
	UiKit.AutoScale(card, 900)
	cardTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(1, 0, 0, 28),
		Text = "YOUR GROUP IS READY",
		TextSize = 24,
		Font = Enum.Font.GothamBlack,
		TextColor3 = GOLD,
		Parent = card,
	})
	OnlineUi.Ornament.GoldText(cardTitle)
	cardSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 46),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		TextSize = 15,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.fromRGB(230, 222, 210),
		Parent = card,
	})
	seatList = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 76),
		Size = UDim2.new(1, -48, 0, 170),
		BackgroundTransparency = 1,
		Parent = card,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.new(0.5, -6, 0, 30),
			CellPadding = UDim2.fromOffset(12, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local bar = UiKit.Create("Frame", {
		Position = UDim2.new(0, 24, 1, -76),
		Size = UDim2.new(1, -48, 0, 6),
		BackgroundColor3 = Color3.fromRGB(30, 24, 22),
		Parent = card,
	}, { UiKit.Corner(3) })
	timerFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = GOLD,
		Parent = bar,
	}, { UiKit.Corner(3) })
	acceptButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(0.5, -8, 1, -18),
		Size = UDim2.fromOffset(170, 42),
		Text = "ACCEPT",
		Parent = card,
	}, true, function()
		if proposal and not responded then
			responded = true
			OnlineUi.Sound("ui_click")
			OnlineClient.Send("LfgRespond", proposal.Id, true)
			OnlineUi.SetEnabled(acceptButton, false)
		end
	end)
	declineButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0.5, 8, 1, -18),
		Size = UDim2.fromOffset(170, 42),
		Text = "DECLINE",
		Parent = card,
	}, false, function()
		if proposal then
			OnlineUi.Sound("ui_click")
			OnlineClient.Send("LfgRespond", proposal.Id, false)
			card.Visible = false
			proposal = nil
		end
	end)
end

local function hornSound()
	if player:GetAttribute("Pref_ReadyCheckSound") == false then
		return
	end
	local sound = Instance.new("Sound")
	sound.SoundId = "rbxasset://sounds/electronicpingshort.wav"
	sound.Volume = 0.8
	sound.PlaybackSpeed = 0.7
	sound.Parent = workspace.CurrentCamera
	sound:Play()
	task.delay(2, function()
		sound:Destroy()
	end)
	OnlineUi.Sound("victory")
end

local function showProposal(data: any)
	if data.State == "Cancelled" then
		if proposal and proposal.Id == data.Id then
			cardSub.Text = data.Reason or "The ready check failed."
			cardSub.TextColor3 = Color3.fromRGB(255, 140, 120)
			OnlineUi.SetEnabled(acceptButton, false)
			task.delay(2.2, function()
				if proposal and proposal.Id == data.Id then
					card.Visible = false
					proposal = nil
				end
			end)
		end
		return
	end
	if data.State == "Launching" then
		cardSub.Text = "Everyone is ready. Entering..."
		cardSub.TextColor3 = Color3.fromRGB(140, 240, 150)
		task.delay(1.6, function()
			if proposal and proposal.Id == data.Id then
				card.Visible = false
				proposal = nil
			end
		end)
		return
	end
	local fresh = not proposal or proposal.Id ~= data.Id
	proposal = data
	if fresh then
		responded = false
		OnlineUi.SetEnabled(acceptButton, true)
		hornSound()
		FinderUi.Toggle(false)
	end
	cardSub.Text = data.Name or ""
	cardSub.TextColor3 = if data.Kind == "Raid" then VIOLET else Color3.fromRGB(230, 222, 210)
	for _, child in seatList:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for i, seat in data.Seats or {} do
		local row = UiKit.Create("Frame", {
			LayoutOrder = i,
			BackgroundColor3 = if seat.You then Color3.fromRGB(56, 46, 38) else OnlineUi.Cell,
			BackgroundTransparency = 0.15,
			Parent = seatList,
		}, { UiKit.Corner(3) })
		UiKit.Label({
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.new(1, -40, 1, 0),
			RichText = true,
			Text = string.format('<font color="%s">%s</font>  %s', OnlineUi.Hex(roleColor(seat.Role)), roleGlyph(seat.Role), OnlineUi.EscapeRich(seat.Name or "")),
			TextSize = 12,
			Font = if seat.Companion then Enum.Font.Gotham else Enum.Font.GothamBold,
			TextColor3 = if seat.Companion then SUB else Color3.new(1, 1, 1),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -8, 0, 0),
			Size = UDim2.fromOffset(24, 30),
			Text = if seat.Accepted then "◆" else "◇",
			TextSize = 14,
			Font = Enum.Font.GothamBlack,
			TextColor3 = if seat.Accepted then Color3.fromRGB(130, 240, 140) else SUB,
			Parent = row,
		})
	end
	card.Visible = true
end

----------------------------------------------------------------------------------------------------
-- Open / close
----------------------------------------------------------------------------------------------------

function FinderUi.Toggle(want: boolean?)
	local target = if want == nil then not open else want
	if target and not (player:GetAttribute("InWorld") == true) then
		return
	end
	open = target
	window.Visible = open
	if open then
		OnlineClient.Send("LfgInfo")
		refresh()
	end
end

function FinderUi.Start()
	build()
	buildChip()
	buildProposal()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Lfg" and type(data) == "table" then
			state = data
			refresh()
			placeChip()
		elseif kind == "LfgProposal" and type(data) == "table" then
			showProposal(data)
		elseif kind == "OpenScreen" and type(data) == "table" and data.Screen == "Finder" then
			FinderUi.Toggle(true)
		elseif kind == "InWorld" and data ~= true then
			FinderUi.Toggle(false)
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local ok, pressed = pcall(Keybinds.Pressed, "DungeonFinder", input.KeyCode)
		if ok and pressed then
			FinderUi.Toggle()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.5)
			placeChip()
			if open and state and state.Queue then
				refresh()
			end
			if proposal and card.Visible and proposal.Deadline then
				local left = (tonumber(proposal.Deadline) or 0) - workspace:GetServerTimeNow()
				TweenService:Create(timerFill, TweenInfo.new(0.5, Enum.EasingStyle.Linear), {
					Size = UDim2.fromScale(math.clamp(left / Raids.ReadyCheck, 0, 1), 1),
				}):Play()
				timerFill.BackgroundColor3 = if left < 6 then Color3.fromRGB(255, 110, 90) else GOLD
			end
		end
	end)
	OnlineClient.Send("LfgInfo")
end

return FinderUi
