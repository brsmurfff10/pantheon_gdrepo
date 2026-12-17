-- The hold-Tab scoreboard (the Godot build's scoreboard.gd): while Tab is held, a centred panel lists every
-- fighter (your team first, then the enemy) with three figures, the top value of each column highlighted:
--   DAMAGE      effective damage dealt to enemy champions (the centre orb is a small "orb" note below)
--   PROTECTION  health restored (no overheal) plus damage absorbed by shields this fighter granted
--   DISABLES    seconds of crowd control applied to enemies (stuns, roots, snares, slows, silences, petrify,
--               knockbacks and pulls), the number of applications below
-- Round tabs (ROUND 1, ROUND 2, ... and TOTAL) pick the breakdown; it opens on the current round (TOTAL once
-- the match is over). Click a tab, or while Tab is held press 1-9 (0 = TOTAL), the arrow keys or the mouse
-- wheel. Works mid-round, between rounds and over the results screen. In the practice range it shows the
-- practising players' figures for the session (one SESSION tab).
-- Fed by MatchService's VS AI "MatchState" / "MatchStats" (MatchController) and TrainingService's
-- "PracticeStats" (CombatEvent). The ranked match keeps Tab for its leaderboard overlay (MatchHudController).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local UiKit = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local MatchController = require(script.Parent.MatchController)
local MenuController = require(script.Parent.MenuController)

local CombatEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("CombatEvent")

local Theme = UiKit.Theme
local Scoreboard = {}

local ALLY = Color3.fromRGB(90, 170, 255)
local ENEMY = Color3.fromRGB(240, 80, 70)
local TOP = Color3.fromRGB(255, 205, 90) -- the top value of a column
local WIDTH = 800
local PAD = 24
local ROW_HEIGHT = 48
local ROW_GAP = 4
-- Column x positions (inside the panel) and widths.
local COLUMNS = {
	Damage = { 318, 140, "DAMAGE", "To enemy champions" },
	Protection = { 468, 160, "PROTECTION", "Heal + shield absorbed" },
	Disable = { 638, 140, "DISABLES", "Seconds of CC  ·  applied" },
}
local COLUMN_ORDER = { "Damage", "Protection", "Disable" }
local PRACTICE_TIMEOUT = 2.5 -- seconds without PracticeStats before the practice board is dropped
local KEY = Enum.KeyCode.Tab
local NUMBER_KEYS = {
	[Enum.KeyCode.One] = 0,
	[Enum.KeyCode.Two] = 1,
	[Enum.KeyCode.Three] = 2,
	[Enum.KeyCode.Four] = 3,
	[Enum.KeyCode.Five] = 4,
	[Enum.KeyCode.Six] = 5,
	[Enum.KeyCode.Seven] = 6,
	[Enum.KeyCode.Eight] = 7,
	[Enum.KeyCode.Nine] = 8,
}

local player = Players.LocalPlayer
local screen: ScreenGui
local panel: Frame
local content: Frame? = nil
local data: any = nil -- the latest MatchStats / MatchState / PracticeStats payload
local practiceSeenAt = 0
local selected = -1 -- a round index (0-based), or -1 for TOTAL / SESSION
local dirty = true

-- Tests: keeps the board open without the key held.
Scoreboard.ForceOpen = false

local function isPractice(): boolean
	return data ~= nil and data.Mode == "Practice"
end

local function roundCount(): number
	local count = 0
	for _, p in (data and data.Participants) or {} do
		count = math.max(count, #((p.Stats and p.Stats.Rounds) or {}))
	end
	return count
end

-- The current round (or TOTAL once the match is over, and SESSION in practice).
local function defaultSelection(): number
	if isPractice() or (data and data.Phase == "MatchEnd") then
		return -1
	end
	return math.max(roundCount() - 1, 0)
end

local function isMe(p): boolean
	return not p.IsBot and ((p.UserId ~= nil and p.UserId == player.UserId) or p.Player == player)
end

local function myTeam(): string
	for _, p in (data and data.Participants) or {} do
		if isMe(p) then
			return p.TeamId
		end
	end
	return "A"
end

local function spectating(): boolean
	return data ~= nil and type(data.Spectators) == "table" and table.find(data.Spectators, player.UserId) ~= nil
end

local function statsOf(p): { [string]: number }
	local stats = p.Stats or {}
	if isPractice() or selected < 0 then
		return stats.Total or {}
	end
	return (stats.Rounds or {})[selected + 1] or {}
end

local function number(value: number): string
	local whole = math.round(value)
	if whole < 1000 then
		return tostring(whole)
	end
	return string.format("%d,%03d", whole // 1000, whole % 1000)
end

function Scoreboard.Select(index: number)
	selected = if index < 0 or index >= roundCount() or isPractice() then -1 else index
	dirty = true
end

-- The tab after (step 1) or before (step -1) the selected one, wrapping through TOTAL.
local function step(direction: number)
	local order = {}
	for i = 0, roundCount() - 1 do
		table.insert(order, i)
	end
	table.insert(order, -1)
	local at = table.find(order, selected) or #order
	Scoreboard.Select(order[(at - 1 + direction) % #order + 1])
end

-- Opens the board on a round (-1 = TOTAL) and keeps it open (tests and screenshots).
function Scoreboard.ShowRound(index: number)
	Scoreboard.ForceOpen = true
	selected = index
	dirty = true
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function label(parent: Instance, text: string, x: number, y: number, w: number, h: number, size: number, font: Enum.Font, color: Color3, alignX: Enum.TextXAlignment?)
	return UiKit.Label({
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		Text = text,
		TextSize = size,
		Font = font,
		TextColor3 = color,
		TextXAlignment = alignX or Enum.TextXAlignment.Left,
		Parent = parent,
	})
end

local function subtitle(): string
	if isPractice() then
		return "PRACTICE RANGE  ·  THIS SESSION"
	end
	local mode = if spectating() then "SPECTATE AI" else "VS AI"
	local roundNumber = data.Round or 1
	local phase = data.Phase
	if phase == "PreRound" then
		return string.format("%s  ·  ROUND %d STARTING", mode, roundNumber)
	elseif phase == "Fighting" then
		return string.format("%s  ·  ROUND %d IN PROGRESS", mode, roundNumber)
	elseif phase == "RoundEnd" then
		return string.format("%s  ·  ROUND %d OVER", mode, roundNumber)
	elseif phase == "MatchEnd" then
		return mode .. "  ·  MATCH OVER"
	end
	return mode
end

local function buildTabs(parent: Frame)
	local tabs = {}
	if isPractice() then
		table.insert(tabs, { "SESSION", -1 })
	else
		for i = 0, roundCount() - 1 do
			table.insert(tabs, { string.format("ROUND %d", i + 1), i })
		end
		table.insert(tabs, { "TOTAL", -1 })
	end
	local x = WIDTH - PAD
	for i = #tabs, 1, -1 do
		local entry = tabs[i]
		local width = if entry[2] >= 0 then 92 else 78
		x -= width
		local chosen = entry[2] == selected or isPractice()
		local index = entry[2]
		UiKit.Button({
			Position = UDim2.fromOffset(x, 22),
			Size = UDim2.fromOffset(width, 32),
			Text = entry[1],
			TextSize = 13,
			BackgroundColor3 = if chosen then Theme.Accent else Theme.PanelLight,
			TextColor3 = if chosen then Color3.fromRGB(16, 12, 30) else Theme.Text,
			Parent = parent,
		}, function()
			Scoreboard.Select(index)
		end)
		x -= 6
	end
end

-- A champion's monogram medallion in the team colour, dimmed while fallen.
local function medallion(parent: Instance, championId: string, color: Color3, alive: boolean, x: number, y: number)
	local champion = ChampionDefinitions[championId]
	local look = champion and champion.Appearance
	local fade = if alive then 0 else 0.6
	local frame = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(34, 34),
		BackgroundColor3 = if look then look.Trim else Theme.PanelLight,
		BackgroundTransparency = fade,
		Parent = parent,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local stroke = UiKit.Stroke(color, 2.5)
	stroke.Transparency = fade
	stroke.Parent = frame
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = if look then look.Monogram else string.sub(championId, 1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = if look then look.Accent else Theme.Text,
		TextTransparency = fade,
		Parent = frame,
	})
end

-- One figure: a big value, a small note under it; the column's top value (above zero) is gold, boxed.
local function cell(parent: Instance, key: string, y: number, text: string, note: string, value: number, top: number)
	local column = COLUMNS[key]
	local leader = value > 0 and value >= top - 0.001
	if leader then
		UiKit.Create("Frame", {
			Position = UDim2.fromOffset(column[1] - 8, y + 4),
			Size = UDim2.fromOffset(column[2] - 4, ROW_HEIGHT - 8),
			BackgroundColor3 = TOP,
			BackgroundTransparency = 0.88,
			Parent = parent,
		}, { UiKit.Corner(6), UiKit.Stroke(TOP, 1) })
	end
	local color = if leader then TOP elseif value > 0 then Theme.Text else Theme.Subtext
	local big = label(parent, text, column[1], y + (if note ~= "" then 5 else 12), column[2], 22, 18, Enum.Font.GothamBlack, color)
	big.TextTransparency = if value > 0 or leader then 0 else 0.4
	if note ~= "" then
		label(parent, note, column[1], y + 28, column[2], 14, 10, Enum.Font.GothamMedium, if leader then TOP else Theme.Subtext)
	end
end

local function buildRow(parent: Instance, p, y: number, teamColor: Color3, best: { [string]: number })
	local stats = statsOf(p)
	local you = isMe(p)
	local row = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(PAD, y),
		Size = UDim2.fromOffset(WIDTH - PAD * 2, ROW_HEIGHT),
		BackgroundColor3 = Theme.PanelLight,
		Parent = parent,
	}, { UiKit.Corner(8) })
	if you then
		UiKit.Stroke(teamColor, 2).Parent = row
	end
	medallion(parent, tostring(p.ChampionId), teamColor, p.Alive ~= false or data.Phase ~= "Fighting", PAD + 8, y + 7)
	local champion = ChampionDefinitions[p.ChampionId]
	local who = if you then "You" elseif p.IsBot then "AI" else tostring(p.Name or "")
	label(parent, if champion then champion.DisplayName else tostring(p.ChampionId), PAD + 52, y + 6, 220, 20, 16, Enum.Font.GothamBlack, Theme.Text)
	label(parent, string.format("%s  ·  %s", string.upper(who), string.upper(champion and champion.Lane or "")), PAD + 52, y + 27, 220, 14, 10, Enum.Font.GothamBold, if you then teamColor else Theme.Subtext)

	local damage = stats.Damage or 0
	local objective = stats.Objective or 0
	cell(parent, "Damage", y, number(damage), if objective > 0 then "orb " .. number(objective) else "", damage, best.Damage)
	local healing = stats.Healing or 0
	local shielding = stats.Shielding or 0
	local protection = stats.Protection or (healing + shielding)
	cell(parent, "Protection", y, number(protection), if protection > 0 then string.format("heal %s  ·  shield %s", number(healing), number(shielding)) else "", protection, best.Protection)
	local disable = stats.Disable or 0
	local count = stats.Disables or 0
	cell(parent, "Disable", y, string.format("%.1fs", disable), if count > 0 then string.format("%d applied", count) else "", disable, best.Disable)
end

local function rebuild()
	if content then
		content:Destroy()
	end
	local frame = UiKit.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = panel })
	content = frame
	local mine = myTeam()
	local theirs = if mine == "A" then "B" else "A"
	local teams = if isPractice() then { mine } else { mine, theirs }

	label(frame, "SCOREBOARD", PAD, 16, 300, 30, 26, Enum.Font.GothamBlack, Theme.Text)
	label(frame, subtitle(), PAD, 50, 400, 14, 12, Enum.Font.GothamBold, Theme.Subtext)
	buildTabs(frame)
	local y = 84
	for _, key in COLUMN_ORDER do
		local column = COLUMNS[key]
		label(frame, column[3], column[1], y, column[2], 16, 12, Enum.Font.GothamBlack, Theme.Subtext)
		label(frame, column[4], column[1], y + 15, column[2] + 20, 12, 9, Enum.Font.Gotham, Theme.Subtext)
	end
	y += 36

	-- the top value per column (over everyone shown)
	local best = { Damage = 0, Protection = 0, Disable = 0 }
	for _, p in data.Participants or {} do
		if table.find(teams, p.TeamId) then
			local stats = statsOf(p)
			best.Damage = math.max(best.Damage, stats.Damage or 0)
			best.Protection = math.max(best.Protection, stats.Protection or 0)
			best.Disable = math.max(best.Disable, stats.Disable or 0)
		end
	end

	for _, team in teams do
		local ally = team == mine
		local teamColor = if ally then ALLY else ENEMY
		if spectating() then
			teamColor = if team == "A" then ALLY else ENEMY
		end
		UiKit.Create("Frame", {
			Position = UDim2.fromOffset(PAD, y + 3),
			Size = UDim2.fromOffset(4, 14),
			BackgroundColor3 = teamColor,
			BorderSizePixel = 0,
			Parent = frame,
		})
		local title = if isPractice() then "PRACTICE SESSION"
			elseif spectating() then (if team == "A" then "BLUE TEAM" else "RED TEAM")
			elseif ally then "YOUR TEAM"
			else "ENEMY TEAM"
		label(frame, title, PAD + 12, y, 300, 18, 13, Enum.Font.GothamBlack, teamColor)
		y += 24
		for _, p in data.Participants or {} do
			if p.TeamId == team then
				buildRow(frame, p, y, teamColor, best)
				y += ROW_HEIGHT + ROW_GAP
			end
		end
		y += 10
	end

	local hint = if isPractice()
		then "Damage, healing and shield absorption in HP  ·  disables in seconds of crowd control applied"
		else "Click a tab, or hold Tab and press 1-9 / 0 (total), the arrow keys or the wheel"
	label(frame, hint, PAD, y, WIDTH - PAD * 2, 16, 11, Enum.Font.Gotham, Theme.Subtext, Enum.TextXAlignment.Center)
	y += 30
	panel.Size = UDim2.fromOffset(WIDTH, y)
end

----------------------------------------------------------------------------------------------------
-- Feeding and showing
----------------------------------------------------------------------------------------------------

local function setMatchData(payload)
	if type(payload) ~= "table" or type(payload.Participants) ~= "table" then
		return
	end
	local before = roundCount()
	data = payload
	if roundCount() ~= before then
		selected = defaultSelection()
	end
	dirty = true
end

local function wanted(): boolean
	if not data or #(data.Participants or {}) == 0 then
		return false
	end
	if Scoreboard.ForceOpen then
		return true
	end
	if MenuController.IsOpen() or UserInputService:GetFocusedTextBox() then
		return false
	end
	return UserInputService:IsKeyDown(KEY)
end

local function update()
	if isPractice() and os.clock() - practiceSeenAt > PRACTICE_TIMEOUT then
		data = nil
	end
	local want = wanted()
	if want and not screen.Enabled then
		if not Scoreboard.ForceOpen then
			selected = defaultSelection()
		end
		dirty = true
	end
	screen.Enabled = want
	if want and dirty then
		dirty = false
		rebuild()
	end
end

function Scoreboard.IsOpen(): boolean
	return screen ~= nil and screen.Enabled
end

function Scoreboard.Start()
	screen = UiKit.Create("ScreenGui", {
		Name = "Scoreboard",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 12, -- over the match HUD and its results
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, 400),
		BackgroundTransparency = 0,
		Active = true, -- clicks on the board don't attack
		Parent = screen,
	})
	UiKit.AutoScale(panel, 820)

	MatchController.VsStateChanged:Connect(setMatchData)
	MatchController.VsStatsChanged:Connect(setMatchData)
	MatchController.VsClosed:Connect(function()
		data = nil
		dirty = true
	end)
	CombatEvent.OnClientEvent:Connect(function(kind: string, payload)
		if kind == "PracticeStats" and type(payload) == "table" then
			-- a practice session's board, unless a match board is showing
			if data == nil or isPractice() then
				data = payload
				practiceSeenAt = os.clock()
				dirty = true
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input)
		if not screen.Enabled or isPractice() then
			return
		end
		local index = NUMBER_KEYS[input.KeyCode]
		if index ~= nil then
			Scoreboard.Select(index)
		elseif input.KeyCode == Enum.KeyCode.Zero then
			Scoreboard.Select(-1)
		elseif input.KeyCode == Enum.KeyCode.Right then
			step(1)
		elseif input.KeyCode == Enum.KeyCode.Left then
			step(-1)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if screen.Enabled and not isPractice() and input.UserInputType == Enum.UserInputType.MouseWheel then
			step(if input.Position.Z < 0 then 1 else -1)
		end
	end)
	RunService.RenderStepped:Connect(update)
end

return Scoreboard
