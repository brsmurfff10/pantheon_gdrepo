-- In-match UI: scoreboard (team chips, score, round, timer), centre banners (pre-round countdown,
-- FIGHT, round result), the match results panel (rating change, rematch vote), and a Tab-held
-- leaderboard overlay. Visible only while the local player is in a match.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local Ranks = require(Shared:WaitForChild("Ranks"))
local Ui = script.Parent.Parent:WaitForChild("Ui")
local UiKit = require(Ui:WaitForChild("UiKit"))
local LeaderboardView = require(Ui:WaitForChild("LeaderboardView"))
local MatchController = require(script.Parent.MatchController)

local Theme = UiKit.Theme

local MatchHudController = {}

local player = Players.LocalPlayer
local screen: ScreenGui
local scoreboard: Frame
local allyChips: Frame
local enemyChips: Frame
local allyScore: TextLabel
local enemyScore: TextLabel
local roundLabel: TextLabel
local timerLabel: TextLabel
local banner: TextLabel
local bannerSub: TextLabel
local results: Frame
local resultTitle: TextLabel
local resultScore: TextLabel
local ratingLine: TextLabel
local promotionLine: TextLabel
local setResultBadge: (string) -> ()
local rematchButton: TextButton
local countdownLabel: TextLabel
local tabOverlay: Frame
local lastPhase: string? = nil

local function now(): number
	return workspace:GetServerTimeNow()
end

local function opponentOf(teamId: string): string
	return if teamId == "A" then "B" else "A"
end

local function rebuildChips(container: Frame, members: { any }, color: Color3)
	for _, child in container:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	for index, member in members do
		local champion = ChampionDefinitions[member.ChampionId]
		local alive = member.Alive and member.Connected
		local chip = UiKit.Create("Frame", {
			Size = UDim2.fromOffset(34, 34),
			BackgroundColor3 = if alive and champion and champion.Appearance then champion.Appearance.Trim else Color3.fromRGB(45, 45, 55),
			BackgroundTransparency = if alive then 0 else 0.4,
			LayoutOrder = index,
			Parent = container,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(if alive then color else Color3.fromRGB(80, 80, 90), 2) })
		UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = if not alive then "X" elseif champion and champion.Appearance then champion.Appearance.Monogram else "●",
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextColor3 = if alive then Theme.Text else Theme.Subtext,
			Parent = chip,
		})
	end
end

local function showBanner(text: string, sub: string, color: Color3)
	banner.Text = text
	banner.TextColor3 = color
	bannerSub.Text = sub
	banner.Visible = true
	bannerSub.Visible = sub ~= ""
	banner.TextTransparency = 0
	banner.TextStrokeTransparency = 0.3
end

local function hideBanner()
	banner.Visible = false
	bannerSub.Visible = false
end

local function build()
	screen = UiKit.Create("ScreenGui", {
		Name = "MatchUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 8,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})

	-- Scoreboard ---------------------------------------------------------------------------------
	scoreboard = UiKit.Panel({
		Name = "Scoreboard",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(460, 58),
		Parent = screen,
	})
	UiKit.AutoScale(scoreboard, 820)
	local function chipRow(anchorX: number, positionX: UDim, alignment: Enum.HorizontalAlignment): Frame
		return UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(anchorX, 0.5),
			Position = UDim2.new(positionX, UDim.new(0.5, 0)),
			Size = UDim2.fromOffset(130, 34),
			BackgroundTransparency = 1,
			Parent = scoreboard,
		}, {
			UiKit.Create("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = alignment,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 6),
			}),
		})
	end
	allyChips = chipRow(0, UDim.new(0, 12), Enum.HorizontalAlignment.Left)
	enemyChips = chipRow(1, UDim.new(1, -12), Enum.HorizontalAlignment.Right)
	allyScore = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0.5, -50, 0.5, 0),
		Size = UDim2.fromOffset(40, 40),
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Theme.Ally,
		Parent = scoreboard,
	})
	enemyScore = UiKit.Label({
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, 50, 0.5, 0),
		Size = UDim2.fromOffset(40, 40),
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Theme.Enemy,
		Parent = scoreboard,
	})
	roundLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(100, 16),
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = scoreboard,
	})
	timerLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 22),
		Size = UDim2.fromOffset(100, 28),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Parent = scoreboard,
	})

	-- Centre banner ------------------------------------------------------------------------------
	local bannerRoot = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.32),
		Size = UDim2.fromOffset(600, 120),
		BackgroundTransparency = 1,
		Parent = screen,
	})
	UiKit.AutoScale(bannerRoot, 820)
	banner = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 80),
		Font = Enum.Font.GothamBlack,
		TextSize = 64,
		TextStrokeTransparency = 0.3,
		Visible = false,
		Parent = bannerRoot,
	})
	bannerSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 80),
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 20,
		TextStrokeTransparency = 0.4,
		Visible = false,
		Parent = bannerRoot,
	})

	-- Results ------------------------------------------------------------------------------------
	results = UiKit.Panel({
		Name = "Results",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 300),
		Visible = false,
		Parent = screen,
	})
	UiKit.AutoScale(results, 820)
	resultTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(1, 0, 0, 52),
		Font = Enum.Font.GothamBlack,
		TextSize = 46,
		Parent = results,
	})
	resultScore = UiKit.Label({
		Position = UDim2.fromOffset(0, 70),
		Size = UDim2.new(1, 0, 0, 22),
		TextSize = 16,
		TextColor3 = Theme.Subtext,
		Parent = results,
	})
	local _badge
	_badge, setResultBadge = UiKit.TierBadge({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 104),
		Size = UDim2.fromOffset(150, 26),
		Parent = results,
	})
	ratingLine = UiKit.Label({
		Position = UDim2.fromOffset(0, 136),
		Size = UDim2.new(1, 0, 0, 26),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		Parent = results,
	})
	promotionLine = UiKit.Label({
		Position = UDim2.fromOffset(0, 164),
		Size = UDim2.new(1, 0, 0, 20),
		TextSize = 15,
		Parent = results,
	})
	rematchButton = UiKit.Button({
		Position = UDim2.new(0, 24, 1, -82),
		Size = UDim2.new(0.5, -32, 0, 44),
		Text = "REMATCH",
		TextSize = 18,
		Parent = results,
	}, function()
		MatchController.Send("Rematch")
	end)
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 1, -82),
		Size = UDim2.new(0.5, -32, 0, 44),
		Text = "LOBBY",
		TextSize = 18,
		BackgroundColor3 = Theme.PanelStroke,
		TextColor3 = Theme.Text,
		Parent = results,
	}, function()
		MatchController.Send("ReturnToLobby")
	end)
	countdownLabel = UiKit.Label({
		Position = UDim2.new(0, 0, 1, -30),
		Size = UDim2.new(1, 0, 0, 20),
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = results,
	})

	-- Tab leaderboard overlay --------------------------------------------------------------------
	tabOverlay = UiKit.Panel({
		Name = "LeaderboardOverlay",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(340, 470),
		Visible = false,
		ZIndex = 5,
		Parent = screen,
	})
	UiKit.AutoScale(tabOverlay, 820)
	local setProfile, setEntries = LeaderboardView.Build(tabOverlay)
	MatchController.ProfileChanged:Connect(setProfile)
	MatchController.LeaderboardChanged:Connect(setEntries)
	setProfile(MatchController.GetProfile())
	setEntries(MatchController.GetLeaderboard())
end

local function refreshResults(state, myTeam: string)
	local match = state.Match
	local won = match.Winner == myTeam
	resultTitle.Text = if won then "VICTORY" else "DEFEAT"
	resultTitle.TextColor3 = if won then Theme.Good else Theme.Bad
	resultScore.Text = string.format("%d - %d%s", match.Score[myTeam], match.Score[opponentOf(myTeam)], if match.Forfeit then "  ·  by forfeit" else "")

	local change = match.RatingChanges and match.RatingChanges[tostring(player.UserId)]
	if change then
		setResultBadge(change.NewTier)
		ratingLine.Text = string.format("%s%d rating  ·  %d", if change.Delta >= 0 then "+" else "", change.Delta, math.floor(change.New))
		ratingLine.TextColor3 = if change.Delta >= 0 then Theme.Good else Theme.Bad
		if change.NewTier ~= change.OldTier then
			local tier = Ranks.Get(change.NewTier)
			local promoted = change.New > change.Old
			promotionLine.Text = string.format("%s %s!", if promoted then "Promoted to" else "Demoted to", tier and tier.Name or change.NewTier)
			promotionLine.TextColor3 = if tier then tier.Color else Theme.Text
		else
			promotionLine.Text = ""
		end
	else
		ratingLine.Text = ""
		promotionLine.Text = ""
	end

	local humans, votes, voted = 0, #match.RematchVotes, false
	for _, members in match.Teams do
		for _, member in members do
			if not member.IsBot and member.Connected then
				humans += 1
			end
		end
	end
	for _, userId in match.RematchVotes do
		if userId == player.UserId then
			voted = true
		end
	end
	rematchButton.Text = string.format("%s (%d/%d)", if voted then "VOTED" else "REMATCH", votes, humans)
	rematchButton.BackgroundColor3 = if voted then Theme.Good else Theme.Accent
end

local function refresh(state)
	local myTeam = MatchController.GetMyTeam()
	local inMatch = MatchController.IsInMatch() and state ~= nil and state.Match ~= nil and myTeam ~= nil
	screen.Enabled = inMatch
	if not inMatch then
		lastPhase = nil
		return
	end
	local match = state.Match
	local enemyTeam = opponentOf(myTeam)
	rebuildChips(allyChips, match.Teams[myTeam], Theme.Ally)
	rebuildChips(enemyChips, match.Teams[enemyTeam], Theme.Enemy)
	allyScore.Text = tostring(match.Score[myTeam])
	enemyScore.Text = tostring(match.Score[enemyTeam])
	roundLabel.Text = string.format("ROUND %d  ·  FIRST TO %d", match.Round, match.RoundsToWin)

	results.Visible = state.Phase == "MatchEnd"
	scoreboard.Visible = state.Phase ~= "MatchEnd"
	if state.Phase == "MatchEnd" then
		hideBanner()
		refreshResults(state, myTeam)
	elseif state.Phase == "RoundEnd" then
		local winner = match.LastRoundWinner
		if winner == "Draw" then
			showBanner("DRAW", "No point awarded", Theme.Warning)
		else
			local won = winner == myTeam
			showBanner(if won then "ROUND WON" else "ROUND LOST", string.format("%d - %d", match.Score[myTeam], match.Score[enemyTeam]), if won then Theme.Good else Theme.Bad)
		end
	elseif state.Phase == "Fighting" and lastPhase == "PreRound" then
		showBanner("FIGHT!", "", Theme.Warning)
		task.delay(0.9, function()
			if banner.Text == "FIGHT!" then
				hideBanner()
			end
		end)
	elseif state.Phase ~= "PreRound" and state.Phase ~= "Fighting" then
		hideBanner()
	end
	lastPhase = state.Phase
end

-- Per-frame text: timers and the pre-round countdown.
local function tick()
	if not screen.Enabled then
		return
	end
	local state = MatchController.GetState()
	if not state or not state.Match then
		return
	end
	local remaining = math.max(state.PhaseEndsAt - now(), 0)
	if state.Phase == "Fighting" then
		timerLabel.Text = string.format("%d:%02d", math.floor(remaining / 60), math.floor(remaining % 60))
		timerLabel.TextColor3 = if remaining <= 15 then Theme.Bad else Theme.Text
	elseif state.Phase == "PreRound" then
		timerLabel.Text = "--:--"
		showBanner(tostring(math.max(math.ceil(remaining), 1)), string.format("ROUND %d", state.Match.Round), Theme.Text)
	elseif state.Phase == "MatchEnd" then
		countdownLabel.Text = string.format("Returning to lobby in %d", math.ceil(remaining))
	end
end

function MatchHudController.Start()
	build()
	MatchController.StateChanged:Connect(refresh)
	refresh(MatchController.GetState())
	RunService.RenderStepped:Connect(tick)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.KeyCode == Enum.KeyCode.Tab then
			tabOverlay.Visible = true
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Tab then
			tabOverlay.Visible = false
		end
	end)
end

return MatchHudController
