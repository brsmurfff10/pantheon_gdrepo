-- In-match UI: scoreboard (team chips, score, round, timer), centre banners (pre-round countdown,
-- FIGHT, round result), the match results panel (rating change, rematch vote), and a Tab-held
-- leaderboard overlay. Visible only while the local player is in a match.
-- VS AI / Spectate AI matches get their own overlay (VsMatchUI, below); their hold-Tab board is Scoreboard.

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

----------------------------------------------------------------------------------------------------
-- VS AI / Spectate AI overlay (the Godot build's match_hud.gd)
----------------------------------------------------------------------------------------------------
-- A score bar at the top centre (your team's round wins as diamonds, ROUND n with the mode, difficulty and
-- rounds to win, the enemy's wins, each side's champions crossed out when they fall, each side's centre orbs
-- claimed, and between them the round clock: no round limit, so it counts down to the storm, then to it
-- fully closing (green), then reads STORM), announcements for the orb and the storm, an IN THE STORM
-- warning, a LEAVE button, the centre banners (ROUND n with the countdown, FIGHT!, ROUND WON / LOST) and the
-- results screen (VICTORY / DEFEAT, the score, every fighter's knockouts and match totals of damage,
-- protection and disables; PLAY AGAIN and MAIN MENU). A spectator sees team A as the blue team and B as red.
-- Driven by MatchController's VS AI MatchState and the ArenaEvent remote.

local Config = require(Shared:WaitForChild("Config"))
local Storm = require(Shared:WaitForChild("Storm"))
local ArenaEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("ArenaEvent")

local VS_ALLY = Color3.fromRGB(90, 170, 255)
local VS_ENEMY = Color3.fromRGB(240, 80, 70)
local ORB_COLOR = Color3.fromRGB(190, 150, 255)
local STORM_COLOR = Color3.fromRGB(120, 235, 130)
local INK = Color3.fromRGB(16, 12, 30)
local BAR_SIZE = Vector2.new(460, 92)

local vsScreen: ScreenGui
local vsRound: TextLabel
local vsSub: TextLabel
local vsPips: { [string]: Frame } = {}
local vsRoster: { [string]: Frame } = {}
local vsOrbs: { [string]: TextLabel } = {}
local vsOrbIcons: { [string]: Frame } = {}
local vsTimer: TextLabel
local vsCaption: TextLabel
local vsAnnounce: TextLabel
local vsAnnounceSub: TextLabel
local vsAnnounceUntil = 0
local vsWarning: TextLabel
local vsBanner: TextLabel
local vsBannerSub: TextLabel
local vsResults: Frame
local vsResultsTitle: TextLabel
local vsResultsScore: TextLabel
local vsResultsTable: Frame
local vsResultsTimer: TextLabel
local vsAgain: TextButton
local vsLastPhase = ""
local vsFightUntil = 0

local function teamName(teamId: string): string
	return if teamId == "A" then "BLUE TEAM" else "RED TEAM"
end

local function clockText(seconds: number): string
	local s = math.max(math.ceil(seconds), 0)
	return string.format("%d:%02d", s // 60, s % 60)
end

local function outlined(props: { [string]: any }): TextLabel
	props.Font = props.Font or Enum.Font.GothamBlack
	props.TextStrokeColor3 = INK
	props.TextStrokeTransparency = props.TextStrokeTransparency or 0.2
	return UiKit.Label(props)
end

-- A side's round wins: `total` diamonds, the first `filled` lit, growing away from the centre.
local function drawPips(row: Frame, total: number, filled: number, color: Color3, rightToLeft: boolean)
	row:ClearAllChildren()
	for i = 0, total - 1 do
		local x = if rightToLeft then row.Size.X.Offset - 10 - i * 26 else 10 + i * 26
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(x, row.Size.Y.Offset / 2),
			Size = UDim2.fromOffset(11, 11),
			Rotation = 45,
			BackgroundColor3 = if i < filled then color else Theme.PanelLight,
			BorderSizePixel = 0,
			Parent = row,
		}, { UiKit.Stroke(color:Lerp(Color3.new(0, 0, 0), 0.2), 2) })
	end
end

-- A team's champions as monogram medallions in the team colour; a fallen one is dimmed and crossed out.
local function drawRoster(row: Frame, entries: { any }, color: Color3)
	row:ClearAllChildren()
	for i, p in entries do
		local champion = ChampionDefinitions[p.ChampionId]
		local look = champion and champion.Appearance
		local alive = p.Alive
		local medallion = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 4 + (i - 1) * 40, 0.5, 0),
			Size = UDim2.fromOffset(30, 30),
			BackgroundColor3 = if look then look.Trim else Theme.PanelLight,
			BackgroundTransparency = if alive then 0 else 0.65,
			Parent = row,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
		local stroke = UiKit.Stroke(color, 2.5)
		stroke.Transparency = if alive then 0 else 0.65
		stroke.Parent = medallion
		UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = if look then look.Monogram else "?",
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextColor3 = if look then look.Accent else Theme.Text,
			TextTransparency = if alive then 0 else 0.65,
			Parent = medallion,
		})
		if not alive then
			for _, angle in { 45, -45 } do
				UiKit.Create("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromOffset(24, 3),
					Rotation = angle,
					BackgroundColor3 = Theme.Bad,
					BorderSizePixel = 0,
					Parent = medallion,
				})
			end
		end
	end
end

local function buildVs()
	vsScreen = UiKit.Create("ScreenGui", {
		Name = "VsMatchUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 8,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})

	-- Score bar -----------------------------------------------------------------------------------
	local bar = UiKit.Panel({
		Name = "ScoreBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(BAR_SIZE.X, BAR_SIZE.Y),
		Parent = vsScreen,
	})
	UiKit.AutoScale(bar, 820)
	vsRound = UiKit.Label({
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 28),
		Text = "ROUND 1",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = Theme.Accent,
		Parent = bar,
	})
	vsSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 36),
		Size = UDim2.new(1, 0, 0, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = bar,
	})
	for _, side in { "Mine", "Theirs" } do
		local mine = side == "Mine"
		vsPips[side] = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(if mine then 18 else BAR_SIZE.X - 18 - 130, 14),
			Size = UDim2.fromOffset(130, 18),
			BackgroundTransparency = 1,
			Parent = bar,
		})
		vsRoster[side] = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(if mine then 18 else BAR_SIZE.X - 18 - 130, 44),
			Size = UDim2.fromOffset(130, 34),
			BackgroundTransparency = 1,
			Parent = bar,
		})
		local badge = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(if mine then 152 else BAR_SIZE.X - 152 - 44, 50),
			Size = UDim2.fromOffset(44, 24),
			BackgroundTransparency = 1,
			Parent = bar,
		})
		vsOrbIcons[side] = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(9, 12),
			Size = UDim2.fromOffset(10, 10),
			Rotation = 45,
			BackgroundColor3 = ORB_COLOR,
			BorderSizePixel = 0,
			Parent = badge,
		}, { UiKit.Stroke(INK, 1.5) })
		vsOrbs[side] = UiKit.Label({
			Position = UDim2.fromOffset(21, 0),
			Size = UDim2.fromOffset(24, 24),
			Text = "0",
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = badge,
		})
	end
	vsTimer = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 50),
		Size = UDim2.fromOffset(64, 26),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		Parent = bar,
	})
	vsCaption = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 76),
		Size = UDim2.fromOffset(100, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = Theme.Subtext,
		Parent = bar,
	})

	-- LEAVE, left of the MENU button
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -136, 0, 16),
		Size = UDim2.fromOffset(90, 36),
		Text = "LEAVE",
		TextSize = 14,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = vsScreen,
	}, function()
		MatchController.Send("LeaveMatch")
	end)

	-- Banners and announcements -------------------------------------------------------------------
	local centre = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.fromOffset(1000, 260),
		BackgroundTransparency = 1,
		Parent = vsScreen,
	})
	UiKit.AutoScale(centre, 820)
	vsBanner = outlined({ Position = UDim2.fromOffset(0, 128), Size = UDim2.new(1, 0, 0, 80), TextSize = 64, Text = "", Parent = centre })
	vsBannerSub = outlined({ Position = UDim2.fromOffset(0, 206), Size = UDim2.new(1, 0, 0, 44), TextSize = 30, Text = "", Parent = centre })
	vsAnnounce = outlined({ Position = UDim2.fromOffset(0, 116), Size = UDim2.new(1, 0, 0, 30), TextSize = 24, Text = "", TextColor3 = ORB_COLOR, Visible = false, Parent = centre })
	vsAnnounceSub = outlined({ Position = UDim2.fromOffset(0, 146), Size = UDim2.new(1, 0, 0, 20), TextSize = 14, Font = Enum.Font.GothamBold, Text = "", Visible = false, Parent = centre })
	local bottom = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -162),
		Size = UDim2.fromOffset(1000, 28),
		BackgroundTransparency = 1,
		Parent = vsScreen,
	})
	UiKit.AutoScale(bottom, 820)
	local events = Config.ArenaEvents
	vsWarning = outlined({
		Size = UDim2.fromScale(1, 1),
		TextSize = 20,
		TextColor3 = STORM_COLOR,
		Text = string.format("IN THE STORM  ·  -%d HP AND -%d MAX HP A SECOND  ·  GET TO THE CIRCLE", events.StormDamage, events.StormMaxHealthLoss),
		Visible = false,
		Parent = bottom,
	})

	-- Results -------------------------------------------------------------------------------------
	vsResults = UiKit.Create("Frame", {
		Name = "Results",
		Position = UDim2.fromOffset(0, -60),
		Size = UDim2.new(1, 0, 1, 60),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.4,
		Active = true, -- clicks on the results don't attack
		Visible = false,
		ZIndex = 4,
		Parent = vsScreen,
	})
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 30),
		Size = UDim2.fromOffset(700, 470),
		ZIndex = 5,
		Parent = vsResults,
	})
	UiKit.AutoScale(panel, 820)
	vsResultsTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 14),
		Size = UDim2.new(1, 0, 0, 70),
		Font = Enum.Font.GothamBlack,
		TextSize = 56,
		ZIndex = 5,
		Parent = panel,
	})
	vsResultsScore = UiKit.Label({
		Position = UDim2.fromOffset(0, 84),
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 22,
		ZIndex = 5,
		Parent = panel,
	})
	vsResultsTable = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(30, 124),
		Size = UDim2.new(1, -60, 0, 250),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = panel,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }) })
	vsResultsTimer = UiKit.Label({
		Position = UDim2.new(0, 0, 1, -92),
		Size = UDim2.new(1, 0, 0, 16),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		ZIndex = 5,
		Parent = panel,
	})
	UiKit.Button({
		Position = UDim2.new(0, 30, 1, -68),
		Size = UDim2.fromOffset(180, 48),
		Text = "MAIN MENU",
		TextSize = 18,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		ZIndex = 5,
		Parent = panel,
	}, function()
		MatchController.Send("LeaveMatch")
	end)
	vsAgain = UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -30, 1, -68),
		Size = UDim2.fromOffset(220, 48),
		Text = "PLAY AGAIN",
		TextSize = 20,
		ZIndex = 5,
		Parent = panel,
	}, function()
		MatchController.Send("Rematch")
	end)
end

local function announce(title: string, subtitle: string, color: Color3)
	vsAnnounce.Text = title
	vsAnnounce.TextColor3 = color
	vsAnnounceSub.Text = subtitle
	vsAnnounceUntil = os.clock() + 3.6
end

local function onArenaEvent(kind: string, data: any)
	if not MatchController.InVsMatch() then
		return
	end
	local events = Config.ArenaEvents
	if kind == "OrbSpawned" then
		announce("THE ARCANE ORB HAS APPEARED", string.format("Destroy it: +%d HP and +%d max HP for your team", events.OrbHeal, events.OrbMaxHealth), ORB_COLOR)
	elseif kind == "OrbDestroyed" then
		local team = type(data) == "table" and data.TeamId or ""
		if MatchController.IsSpectating() and team ~= "" then
			announce(teamName(team) .. " CLAIMED THE ORB", string.format("+%d HP  ·  +%d max HP", events.OrbHeal, events.OrbMaxHealth), if team == "A" then VS_ALLY else VS_ENEMY)
		elseif team == MatchController.GetVsTeam() then
			announce("YOUR TEAM CLAIMED THE ORB", string.format("+%d HP  ·  +%d max HP", events.OrbHeal, events.OrbMaxHealth), Theme.Good)
		elseif team ~= "" then
			announce("THE ENEMY CLAIMED THE ORB", "They gain health and max health", Theme.Bad)
		end
	elseif kind == "StormClosing" then
		announce("THE STORM IS CLOSING IN", "Stay inside the circle", STORM_COLOR)
	end
end

local function resultRow(order: number, who: string, champion: string, kills: string, damage: string, protection: string, disables: string, color: Color3, header: boolean)
	local height = if header then 20 else 30
	local row = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, height),
		BackgroundTransparency = 1,
		LayoutOrder = order,
		ZIndex = 5,
		Parent = vsResultsTable,
	})
	local ink = if header then color else Theme.Text
	local columns = {
		{ who, 0, 60, color },
		{ champion, 64, 300, ink },
		{ kills, 250, 50, ink },
		{ damage, 310, 110, ink },
		{ protection, 420, 110, ink },
		{ disables, 530, 110, ink },
	}
	for _, column in columns do
		UiKit.Label({
			Position = UDim2.fromOffset(column[2], 0),
			Size = UDim2.fromOffset(column[3], height),
			Text = column[1],
			Font = if header then Enum.Font.GothamBold else Enum.Font.GothamBlack,
			TextSize = if header then 12 else 16,
			TextColor3 = column[4],
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 5,
			Parent = row,
		})
	end
end

local function fillResults(state, mine: string)
	local spectating = MatchController.IsSpectating()
	local won = state.Winner == mine
	vsResultsTitle.Text = if won then "VICTORY" else "DEFEAT"
	vsResultsTitle.TextColor3 = if won then Theme.Good else Theme.Bad
	vsAgain.Text = if spectating then "WATCH AGAIN" else "PLAY AGAIN"
	if spectating then
		local winner = state.Winner or ""
		vsResultsTitle.Text = if winner ~= "" then teamName(winner) .. " WINS" else "DRAW"
		vsResultsTitle.TextColor3 = if winner == "A" then VS_ALLY elseif winner == "B" then VS_ENEMY else Theme.Text
	end
	local theirs = if mine == "A" then "B" else "A"
	local score = state.Score or {}
	vsResultsScore.Text = string.format("%d  –  %d", score[mine] or 0, score[theirs] or 0)
	for _, child in vsResultsTable:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local order = 1
	resultRow(order, "", "CHAMPION", "KO", "DAMAGE", "PROTECTION", "DISABLES", Theme.Subtext, true)
	for _, team in { mine, theirs } do
		for _, p in state.Participants or {} do
			if p.TeamId == team then
				order += 1
				local you = not p.IsBot and p.UserId == player.UserId
				local who = if you then "You" elseif p.IsBot then "AI" else tostring(p.Name)
				local total = p.Stats and p.Stats.Total or {}
				local champion = ChampionDefinitions[p.ChampionId]
				resultRow(order, who, if champion then champion.DisplayName else tostring(p.ChampionId), tostring(p.Kills or 0),
					tostring(math.floor(total.Damage or p.Damage or 0)), tostring(math.floor(total.Protection or 0)),
					string.format("%.1fs", total.Disable or 0), if team == mine then VS_ALLY else VS_ENEMY, false)
			end
		end
	end
	resultRow(order + 1, "", "Match totals  ·  hold Tab for each round", "", "", "", "", Theme.Subtext, true)
end

local function refreshVs(state)
	vsScreen.Enabled = state ~= nil
	if not state then
		vsLastPhase = ""
		vsAnnounceUntil = 0
		return
	end
	local mine = MatchController.GetVsTeam()
	local theirs = if mine == "A" then "B" else "A"
	local spectating = MatchController.IsSpectating()
	local toWin = state.RoundsToWin or 3
	local score = state.Score or {}
	vsRound.Text = string.format("ROUND %d", state.Round or 1)
	vsSub.Text = string.format("%s  ·  %s  ·  FIRST TO %d", if spectating then "SPECTATE" else "VS AI", string.upper(tostring(state.Difficulty or "")), toWin)
	for _, side in { "Mine", "Theirs" } do
		local team = if side == "Mine" then mine else theirs
		local color = if side == "Mine" then VS_ALLY else VS_ENEMY
		drawPips(vsPips[side], toWin, score[team] or 0, color, side == "Mine")
		local entries = {}
		for _, p in state.Participants or {} do
			if p.TeamId == team then
				table.insert(entries, p)
			end
		end
		drawRoster(vsRoster[side], entries, color)
		local count = (state.Orbs or {})[team] or 0
		vsOrbs[side].Text = tostring(count)
		vsOrbs[side].TextColor3 = if count > 0 then color else Theme.Subtext
		vsOrbIcons[side].BackgroundTransparency = if count > 0 then 0 else 0.7
	end
	if state.Phase == "Fighting" and vsLastPhase == "PreRound" then
		vsFightUntil = os.clock() + 1
	end
	vsLastPhase = state.Phase
	vsResults.Visible = state.Phase == "MatchEnd"
	if vsResults.Visible then
		fillResults(state, mine)
	end
end

-- The round clock: no round limit, so it counts down to the storm, then to it fully closing, then STORM.
local function updateVsClock(state, t: number)
	local storm = state.Storm
	local text, caption, color = "", "", Theme.Text
	if state.Phase == "PreRound" then
		text = clockText(Config.ArenaEvents.StormStartTime)
		caption = "STORM IN"
	elseif state.Phase == "Fighting" then
		local stormPhase = Storm.Phase(storm, t)
		if stormPhase == "Waiting" then
			local left = storm.StartsAt - t
			text = clockText(left)
			caption = "STORM IN"
			color = if left <= 15 then Theme.Warning else Theme.Text
		elseif stormPhase == "Closing" then
			text = clockText(storm.ClosedAt - t)
			caption = "STORM CLOSING"
			color = STORM_COLOR
		elseif stormPhase == "Closed" then
			text = "STORM"
			caption = "LAST STAND"
			color = Theme.Bad
		else
			text = "--:--"
		end
	end
	vsTimer.Text = text
	vsTimer.TextColor3 = color
	vsTimer.TextSize = if text == "STORM" then 16 else 22
	vsCaption.Text = caption
end

-- Per frame: banners, the clock, announcements and the storm warning.
local function tickVs()
	local state = MatchController.GetVsState()
	if not state or not vsScreen.Enabled then
		return
	end
	local t = now()
	local phase = state.Phase
	local left = math.max((state.EndsAt or 0) - t, 0)
	local mine = MatchController.GetVsTeam()
	local theirs = if mine == "A" then "B" else "A"
	local score = state.Score or {}
	vsBanner.TextColor3 = Theme.Text
	if phase == "PreRound" then
		vsBanner.Text = string.format("ROUND %d", state.Round or 1)
		vsBannerSub.Text = if left > 0.05 then tostring(math.ceil(left)) else ""
	elseif phase == "Fighting" then
		vsBanner.Text = if os.clock() < vsFightUntil then "FIGHT!" else ""
		vsBanner.TextColor3 = Theme.Warning
		vsBannerSub.Text = ""
	elseif phase == "RoundEnd" then
		local winner = state.LastRoundWinner or ""
		if winner == "Draw" or winner == "" then
			vsBanner.Text = "DRAW"
		elseif MatchController.IsSpectating() then
			vsBanner.Text = teamName(winner) .. " TAKES THE ROUND"
			vsBanner.TextColor3 = if winner == "A" then VS_ALLY else VS_ENEMY
		else
			vsBanner.Text = if winner == mine then "ROUND WON" else "ROUND LOST"
			vsBanner.TextColor3 = if winner == mine then Theme.Good else Theme.Bad
		end
		vsBannerSub.Text = string.format("%d  –  %d", score[mine] or 0, score[theirs] or 0)
	else
		vsBanner.Text = ""
		vsBannerSub.Text = ""
	end
	vsBanner.Visible = phase ~= "MatchEnd"
	vsBannerSub.Visible = phase ~= "MatchEnd"
	if phase == "MatchEnd" then
		vsResultsTimer.Text = string.format("Back to the menu in %ds", math.ceil(left))
	end
	updateVsClock(state, t)
	-- announcements fade out over their last half second
	local shown = vsAnnounceUntil - os.clock()
	vsAnnounce.Visible = shown > 0 and phase == "Fighting"
	vsAnnounceSub.Visible = vsAnnounce.Visible
	local fade = 1 - math.clamp(shown / 0.5, 0, 1)
	vsAnnounce.TextTransparency = fade
	vsAnnounceSub.TextTransparency = fade
	vsAnnounce.TextStrokeTransparency = 0.2 + 0.8 * fade
	vsAnnounceSub.TextStrokeTransparency = 0.2 + 0.8 * fade
	-- standing in the storm
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local alive = character ~= nil and (character:GetAttribute("Health") or 0) > 0
	vsWarning.Visible = phase == "Fighting" and root ~= nil and alive and Storm.IsOutside(state.Storm, root.Position, t)
	if vsWarning.Visible then
		vsWarning.TextTransparency = 0.25 - 0.25 * math.sin(os.clock() * 8)
	end
end

function MatchHudController.Start()
	build()
	buildVs()
	MatchController.VsStateChanged:Connect(refreshVs)
	MatchController.VsClosed:Connect(function()
		refreshVs(nil)
	end)
	refreshVs(MatchController.GetVsState())
	ArenaEvent.OnClientEvent:Connect(onArenaEvent)
	RunService.RenderStepped:Connect(tickVs)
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
