-- Lobby screen: champion select, ready button and status, lobby roster, and the leaderboard.
-- Shown whenever the local player is not taking part in a match, unless suppressed (the main menu
-- stands in for it until matchmaking is built on top of it).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local Config = require(Shared:WaitForChild("Config"))
local Ui = script.Parent.Parent:WaitForChild("Ui")
local UiKit = require(Ui:WaitForChild("UiKit"))
local LeaderboardView = require(Ui:WaitForChild("LeaderboardView"))
local MatchController = require(script.Parent.MatchController)

local Theme = UiKit.Theme
local SLOT_ORDER = { "Primary", "Secondary", "Q", "E", "R", "Space" }
local SLOT_KEYS = { Primary = "LMB", Secondary = "RMB", Q = "Q", E = "E", R = "R", Space = "SPC" }
local CARD_WIDTH, CARD_HEIGHT = 168, 200

local LobbyController = {}

local player = Players.LocalPlayer
local screen: ScreenGui
local cards: { [string]: { Frame: Frame, Stroke: UIStroke } } = {}
local readyButton: TextButton
local statusLabel: TextLabel
local rosterLabel: TextLabel
local isReady = false
local suppressed = false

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

local function myChampionId(): string
	local state = MatchController.GetState()
	if state then
		for _, entry in state.Lobby do
			if entry.UserId == player.UserId then
				return entry.ChampionId
			end
		end
	end
	return Config.Combat.DefaultChampion
end

local function buildCard(champion, order: number, parent: Instance)
	local appearance = champion.Appearance
	local card = UiKit.Create("TextButton", {
		Name = champion.Id,
		Size = UDim2.fromOffset(CARD_WIDTH, CARD_HEIGHT),
		BackgroundColor3 = Theme.PanelLight,
		AutoButtonColor = false,
		Text = "",
		LayoutOrder = order,
		Parent = parent,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
	stroke.Parent = card

	local portrait = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = appearance.Trim,
		Parent = card,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(appearance.Accent, 2) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = appearance.Monogram,
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		Parent = portrait,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(62, 12),
		Size = UDim2.new(1, -70, 0, 20),
		Text = champion.DisplayName,
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(62, 34),
		Size = UDim2.new(1, -70, 0, 16),
		Text = champion.Role,
		TextSize = 12,
		TextColor3 = appearance.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(10, 62),
		Size = UDim2.new(1, -20, 0, 14),
		Text = string.format("%d HP  ·  Speed %s", champion.MaxHealth, tostring(champion.MoveSpeed)),
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	for index, slot in SLOT_ORDER do
		local ability = AbilityDefinitions[champion.Abilities[slot]]
		UiKit.Label({
			Position = UDim2.fromOffset(10, 80 + (index - 1) * 19),
			Size = UDim2.new(1, -20, 0, 18),
			Text = string.format("%s   %s", SLOT_KEYS[slot], if ability then ability.DisplayName else "-"),
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
	end

	card.Activated:Connect(function()
		MatchController.Send("SelectChampion", champion.Id)
	end)
	cards[champion.Id] = { Frame = card, Stroke = stroke }
end

local function build()
	screen = UiKit.Create("ScreenGui", {
		Name = "LobbyUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 10,
		Parent = player:WaitForChild("PlayerGui"),
	})

	-- Title (top left).
	local title = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 16),
		Size = UDim2.fromOffset(360, 60),
		BackgroundTransparency = 1,
		Parent = screen,
	})
	UiKit.AutoScale(title, 820)
	UiKit.Label({
		Size = UDim2.new(1, 0, 0, 32),
		Text = "ARCANE ARENA",
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Theme.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = title,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 18),
		Text = string.format("%s Elimination  ·  First to %d rounds", Config.Match.Mode, Config.Match.RoundsToWin),
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = title,
	})

	-- Champion select + ready (bottom centre).
	local champions = playableChampions()
	-- A grid of up to 8 cards per row (the roster no longer fits one row on any screen).
	local columns = math.min(#champions, 8)
	local rows = math.ceil(#champions / columns)
	local selectWidth = columns * CARD_WIDTH + (columns - 1) * 12 + 28
	local gridHeight = rows * CARD_HEIGHT + (rows - 1) * 12
	local select = UiKit.Panel({
		Name = "ChampionSelect",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.fromOffset(selectWidth, gridHeight + 150),
		Parent = screen,
	})
	UiKit.AutoScale(select, 820)
	UiKit.Label({
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -28, 0, 20),
		Text = "CHOOSE YOUR CHAMPION",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = select,
	})
	local row = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(14, 38),
		Size = UDim2.new(1, -28, 0, gridHeight),
		BackgroundTransparency = 1,
		Parent = select,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD_WIDTH, CARD_HEIGHT),
			CellPadding = UDim2.fromOffset(12, 12),
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for index, champion in champions do
		buildCard(champion, index, row)
	end

	statusLabel = UiKit.Label({
		Position = UDim2.fromOffset(14, gridHeight + 48),
		Size = UDim2.new(1, -28, 0, 20),
		TextSize = 15,
		TextColor3 = Theme.Warning,
		Parent = select,
	})
	readyButton = UiKit.Button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, gridHeight + 74),
		Size = UDim2.fromOffset(240, 46),
		Text = "READY",
		TextSize = 22,
		Parent = select,
	}, function()
		MatchController.Send("SetReady", not isReady)
	end)

	-- Lobby roster (top centre).
	local roster = UiKit.Panel({
		Name = "Roster",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 16),
		Size = UDim2.fromOffset(360, 120),
		Parent = screen,
	})
	UiKit.AutoScale(roster, 820)
	UiKit.Label({
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -28, 0, 18),
		Text = "LOBBY",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = roster,
	})
	rosterLabel = UiKit.Label({
		Position = UDim2.fromOffset(14, 28),
		Size = UDim2.new(1, -28, 1, -36),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		RichText = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = roster,
	})

	-- Leaderboard (right).
	local board = UiKit.Panel({
		Name = "Leaderboard",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 16),
		Size = UDim2.fromOffset(340, 470),
		Parent = screen,
	})
	UiKit.AutoScale(board, 820)
	local setProfile, setEntries = LeaderboardView.Build(board)
	MatchController.ProfileChanged:Connect(setProfile)
	MatchController.LeaderboardChanged:Connect(setEntries)
	setProfile(MatchController.GetProfile())
	setEntries(MatchController.GetLeaderboard())
end

local function refresh(state)
	screen.Enabled = not suppressed and not MatchController.IsInMatch()
	if not state then
		return
	end
	local selected = myChampionId()
	for id, card in cards do
		local chosen = id == selected
		card.Stroke.Color = if chosen then Theme.Accent else Theme.PanelStroke
		card.Stroke.Thickness = if chosen then 3 else 2
		card.Frame.BackgroundColor3 = if chosen then Color3.fromRGB(44, 36, 74) else Theme.PanelLight
	end

	local lines = {}
	isReady = false
	for _, entry in state.Lobby do
		if entry.UserId == player.UserId then
			isReady = entry.Ready
		end
		local champion = ChampionDefinitions[entry.ChampionId]
		local mark = if entry.InMatch
			then '<font color="#BAAE98">in match</font>'
			elseif entry.Ready then '<font color="#6EE678">READY</font>'
			else '<font color="#BAAE98">choosing</font>'
		table.insert(lines, string.format("%s  ·  %s  ·  %s", entry.Name, if champion then champion.DisplayName else "?", mark))
	end
	rosterLabel.Text = table.concat(lines, "\n")

	readyButton.Text = if isReady then "CANCEL" else "READY"
	readyButton.BackgroundColor3 = if isReady then Theme.PanelStroke else Theme.Accent
	readyButton.TextColor3 = if isReady then Theme.Text else Color3.fromRGB(16, 12, 30)
end

local function statusText(state): string
	if not state then
		return "Connecting..."
	end
	local readyCount = 0
	for _, entry in state.Lobby do
		if entry.Ready and not entry.InMatch then
			readyCount += 1
		end
	end
	if state.Phase == "Starting" then
		return string.format("Match starting in %d...", math.max(math.ceil(state.PhaseEndsAt - workspace:GetServerTimeNow()), 0))
	elseif state.Phase ~= "Lobby" then
		return string.format("A match is in progress. Ready up to join the next one (%d ready).", readyCount)
	end
	local suffix = if state.Required < state.TeamSize * 2 then "  ·  bots fill empty slots (Studio)" else ""
	return string.format("%d / %d players ready%s", readyCount, state.Required, suffix)
end

function LobbyController.SetSuppressed(on: boolean)
	suppressed = on
	refresh(MatchController.GetState())
end

function LobbyController.Start()
	build()
	MatchController.StateChanged:Connect(refresh)
	refresh(MatchController.GetState())
	-- Countdown text needs ticking between state broadcasts.
	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated >= 0.2 and screen.Enabled then
			accumulated = 0
			statusLabel.Text = statusText(MatchController.GetState())
		end
	end)
end

return LobbyController
