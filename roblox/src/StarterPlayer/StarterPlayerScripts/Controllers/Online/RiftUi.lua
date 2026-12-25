-- Pantheon Online endgame UI (roblox/ONLINE.md "Endgame loops"; server: Services/Online/RiftService, ParagonService,
-- WeeklyChallengeService). One window, ASCENSION, with five tabs:
--   RIFTS        tier picker (unlocked up to Max), the tier's scaling, timer and rewards (Shared/Online/Rifts), your
--                party, START (OnlineAction RiftStart(tier): only at the obelisk, Seshat in Helios' Rest)
--   LADDER       rift leaderboards: overall or per class, all time or this season (OnlineAction RiftLeaderboard)
--   PARAGON      Paragon level, XP, unspent points and the four boards (ParagonSpend(boardId, n), ParagonReset)
--   SEASON       the season banner, its ladder best and milestone rewards (Shared/Online/Seasons)
--   WEEKLY       the featured Myth boss, its modifiers and the first-kill chest (Shared/Online/WeeklyChallenge)
-- Opens with OnlineEvent "OpenScreen" { Screen = "Rift" } (Seshat's dialog) or the Ascension key (Keybinds, U).
-- HUD (top left, under the World Bosses line; never in the screen centre, clicks pass through):
--   * the rift tracker while the player attribute RiftTier is set: tier, timer (RiftEndsAt, server time; red past the
--     limit), the progress bar (RiftProgress), "GUARDIAN" once summoned, the clear's result
--   * the season chip (click: the SEASON tab) while in the world and a season runs
-- Weekly affixes (Wave 9, Stream C; Shared/Online/Rifts.Affixes): the RIFTS tab lists this week's affixes for the
-- picked tier (RiftInfo.Affixes, else computed from the shared week index) before you open the rift; the tracker shows
-- the run's (player attribute RiftAffixes) as coloured glyphs, plus Necrotic stacks (RiftNecrotic).
-- The LADDER tab's ALL BOARDS button opens Controllers/Online/LeaderboardUi, which RiftUi.Start also starts (guarded)
-- until ClientMain lists it.
-- API: RiftUi.Start(), RiftUi.Toggle(open?, tab?)

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Online = Shared:WaitForChild("Online")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local RiftUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local RED = Color3.fromRGB(255, 104, 84)
local GREEN = Color3.fromRGB(110, 230, 140)
local WIDTH, HEIGHT = 700, 580
local TABS = { "RIFTS", "LADDER", "PARAGON", "SEASON", "WEEKLY" }

local Rifts: any = nil
local Paragon: any = nil
local Seasons: any = nil
local Weekly: any = nil
local Classes: any = nil

local gui: ScreenGui
local window: Frame
local open = false
local currentTab = "RIFTS"
local tabButtons: { [string]: TextButton } = {}
local pages: { [string]: Frame } = {}

local info: any = nil -- the last "RiftInfo"
local paragon: any = nil -- the last "Paragon"
local weekly: any = nil -- the last "Weekly"
local ladder: any = nil -- the last "RiftLeaderboard"
local selectedTier = 1
local affixText: (tier: number) -> string
local ladderBoard = "All"
local ladderSeason = false
local lastResult: any = nil

local function rich(text: string): string
	return OnlineUi.EscapeRich(text)
end

local function hex(color: Color3): string
	return OnlineUi.Hex(color)
end

local function duration(seconds: number): string
	local s = math.max(math.floor(seconds), 0)
	if s >= 86400 then
		return `{s // 86400}d {(s % 86400) // 3600}h`
	elseif s >= 3600 then
		return `{s // 3600}h {(s % 3600) // 60}m`
	end
	return Rifts.FormatTime(s)
end

local function label(props: { [string]: any }): TextLabel
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextSize = props.TextSize or 14
	props.RichText = true
	return UiKit.Label(props)
end

local function card(parent: Instance, props: { [string]: any }): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or OnlineUi.Cell
	props.BackgroundTransparency = props.BackgroundTransparency or 0.15
	props.Parent = parent
	local frame = UiKit.Create("Frame", props, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(OnlineUi.GoldDeep, 1)
	stroke.Transparency = 0.6
	stroke.Parent = frame
	return frame
end

local function clearChildren(parent: Instance, keep: { [string]: boolean }?)
	for _, child in parent:GetChildren() do
		if not (child:IsA("UIListLayout") or child:IsA("UIPadding") or child:IsA("UICorner") or child:IsA("UIStroke")) and not (keep and keep[child.Name]) then
			child:Destroy()
		end
	end
end

----------------------------------------------------------------------------------------------------
-- RIFTS tab
----------------------------------------------------------------------------------------------------

local rifts: { [string]: any } = {}

local function buildRifts(page: Frame)
	rifts.Summary = label({ Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 40), TextWrapped = true, Text = "", Parent = page })
	local picker = card(page, { Position = UDim2.fromOffset(0, 46), Size = UDim2.new(1, 0, 0, 84) })
	local function step(text: string, x: number, delta: number)
		OnlineUi.Button({ Position = UDim2.fromOffset(x, 22), Size = UDim2.fromOffset(46, 40), Text = text, TextSize = 15, Parent = picker }, false, function()
			local max = if info then info.Max else 1
			selectedTier = math.clamp(selectedTier + delta, 1, math.max(max, 1))
			RiftUi.Refresh()
		end)
	end
	step("−10", 12, -10)
	step("−1", 64, -1)
	rifts.Tier = label({
		Position = UDim2.fromOffset(116, 8),
		Size = UDim2.fromOffset(200, 68),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = picker,
	})
	step("+1", 322, 1)
	step("+10", 374, 10)
	rifts.Scaling = label({ Position = UDim2.fromOffset(436, 8), Size = UDim2.new(1, -446, 1, -16), TextWrapped = true, TextSize = 13, Text = "", Parent = picker })

	local rewards = card(page, { Position = UDim2.fromOffset(0, 138), Size = UDim2.new(0.5, -5, 0, 170) })
	UiKit.Padding(10).Parent = rewards
	rifts.Rewards = label({ Size = UDim2.fromScale(1, 1), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Text = "", Parent = rewards })
	local party = card(page, { Position = UDim2.new(0.5, 5, 0, 138), Size = UDim2.new(0.5, -5, 0, 170) })
	UiKit.Padding(10).Parent = party
	rifts.Party = label({ Size = UDim2.fromScale(1, 1), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Text = "", Parent = party })

	rifts.Affixes = label({
		Position = UDim2.fromOffset(0, 314),
		Size = UDim2.new(1, 0, 0, 46),
		TextWrapped = true,
		TextSize = 13,
		TextYAlignment = Enum.TextYAlignment.Top,
		Text = "",
		Parent = page,
	})
	rifts.Rules = label({
		Position = UDim2.fromOffset(0, 362),
		Size = UDim2.new(1, 0, 0, 36),
		TextWrapped = true,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextYAlignment = Enum.TextYAlignment.Top,
		Text = "",
		Parent = page,
	})
	rifts.Start = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.fromOffset(260, 46),
		Text = "OPEN THE RIFT",
		TextSize = 18,
		Parent = page,
	}, true, function()
		if rifts.Start:GetAttribute("Enabled") == false then
			return
		end
		OnlineClient.Send("RiftStart", selectedTier)
		OnlineUi.Sound("ui_click")
		RiftUi.Toggle(false)
	end)
	rifts.Why = label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -54),
		Size = UDim2.new(1, 0, 0, 18),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.Warning,
		TextSize = 13,
		Text = "",
		Parent = page,
	})
end

-- This week's affix ids (the server's list when it sent one: a debug override shows too).
local function weeklyAffixes(): { string }
	local a = info and info.Affixes
	if type(a) == "table" and type(a.List) == "table" then
		return a.List
	end
	return Rifts.WeeklyAffixes(Rifts.AffixWeek(math.floor(workspace:GetServerTimeNow())))
end

local function affixGlyphs(list: { string }): string
	local parts = {}
	for _, id in list do
		local def = Rifts.Affixes[id]
		if def then
			table.insert(parts, `<font color="{hex(def.Color)}">{def.Glyph}</font>`)
		end
	end
	return table.concat(parts, " ")
end

affixText = function(tier: number): string
	local weekly = weeklyAffixes()
	local count = Rifts.AffixCount(tier)
	local week = Rifts.AffixWeek(math.floor(workspace:GetServerTimeNow()))
	local left = duration(Rifts.WeekEndsAt(week) - workspace:GetServerTimeNow())
	if count == 0 then
		return `<font color="{hex(GOLD)}"><b>WEEKLY AFFIXES</b></font>  <font color="#A89C88">none below Rift {Rifts.AffixTiers[1]} · this week: {affixGlyphs(weekly)} · new in {left}</font>`
	end
	local parts = {}
	for i = 1, math.min(count, #weekly) do
		local def = Rifts.Affixes[weekly[i]]
		if def then
			table.insert(parts, `<font color="{hex(def.Color)}"><b>{def.Glyph} {rich(def.Name)}</b></font> <font color="#A89C88">{rich(def.Text)}</font>`)
		end
	end
	local more = if count < 3 then `  ·  a third from Rift {Rifts.AffixTiers[2]}` else ""
	return `<font color="{hex(GOLD)}"><b>THIS WEEK'S AFFIXES</b></font> <font color="#A89C88">(new in {left}{more})</font><br/>{table.concat(parts, "<br/>")}`
end

local function refreshRifts()
	if not info then
		rifts.Summary.Text = '<font color="#A89C88">Asking the obelisk...</font>'
		return
	end
	selectedTier = math.clamp(selectedTier, 1, math.max(info.Max or 1, 1))
	local best = if (info.Best or 0) > 0 then `Rift <b>{info.Best}</b> in {Rifts.FormatTime(info.BestTime or 0)}` else "none yet"
	rifts.Summary.Text = string.format(
		'Unlocked up to <font color="%s"><b>Rift %d</b></font>  ·  best clear: %s  ·  rifts cleared: <b>%d</b>',
		hex(Rifts.Colors.Rift), info.Max or 1, best, info.Clears or 0
	)
	rifts.Tier.Text = `<font color="{hex(Rifts.Colors.Rift)}">RIFT {selectedTier}</font>`
	rifts.Scaling.Text = string.format(
		'Monsters: <b>x%s</b> health, <b>x%s</b> damage<br/><font color="#A89C88">on top of your party\'s level. Timer %s.</font>',
		string.format("%.2f", Rifts.HealthScale(selectedTier)),
		string.format("%.2f", Rifts.DamageScale(selectedTier)),
		Rifts.FormatTime(Rifts.TimeLimit)
	)
	local r = Rifts.Rewards(selectedTier, true)
	local slow = Rifts.Rewards(selectedTier, false)
	rifts.Rewards.Text = table.concat({
		`<font color="{hex(GOLD)}"><b>REWARDS (in time)</b></font>`,
		`◆ {r.Items} items, the first {r.MinRarity} or better`,
		`● {math.floor(r.XpFraction * 100)}% of a level in XP (Paragon at the cap)`,
		`● {OnlineUi.Commas(r.Gold)} gold x your level power`,
		`● {r.Essence} Essence · {r.Materials} Arcane Dust (+ Forge shards) · a set piece chance`,
		`▼ the next {if selectedTier < Rifts.MaxTier then "tiers unlock" else "nothing: the summit"}`,
		`<font color="#A89C88">Too slow: {slow.Items} item(s), half the rest, no unlock.</font>`,
	}, "<br/>")
	local lines = { `<font color="{hex(GOLD)}"><b>YOUR PARTY</b></font>` }
	for _, m in info.Party or {} do
		local class = Classes and m.Class and Classes.Get(m.Class)
		table.insert(lines, `● {rich(m.Name)}  <font color="#A89C88">Lv {m.Level}{if class then " " .. class.DisplayName else ""}</font>`)
	end
	table.insert(lines, `<font color="#A89C88">Party members within {Rifts.PartyRadius} studs of the obelisk come along (up to 4).</font>`)
	rifts.Party.Text = table.concat(lines, "<br/>")
	rifts.Affixes.Text = affixText(selectedTier)
	rifts.Rules.Text = "Slay the rift's monsters to fill the bar (elites fill it faster). When it is full the <b>Rift Guardian</b> tears through: slay it to clear the rift. Clear it before the light runs out and deeper rifts open (fast clears skip tiers); your best clear goes on the obelisk's ladders."
	local why = nil
	if info.InRift then
		why = "You are in a rift."
	elseif (info.Level or 0) < (info.MinLevel or 0) then
		why = `Rifts open at level {info.MinLevel}.`
	elseif not info.Near then
		why = "Stand at the Rift Obelisk (Seshat, Helios' Rest) to open a rift."
	end
	rifts.Why.Text = why or ""
	OnlineUi.SetEnabled(rifts.Start, why == nil, Rifts.Colors.Rift)
	rifts.Start.Text = `OPEN RIFT {selectedTier}`
end

----------------------------------------------------------------------------------------------------
-- LADDER tab
----------------------------------------------------------------------------------------------------

local ladderUi: { [string]: any } = {}

local function requestLadder()
	ladder = nil
	OnlineClient.Send("RiftLeaderboard", ladderBoard, ladderSeason)
	RiftUi.Refresh()
end

local function buildLadder(page: Frame)
	local bar = UiKit.Create("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, Parent = page }, {
		UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	ladderUi.Boards = {}
	local boards = { "All" }
	for _, id in (Classes and Classes.Order or {}) do
		table.insert(boards, id)
	end
	for i, id in boards do
		local class = Classes and id ~= "All" and Classes.Get(id)
		local button = OnlineUi.Button({
			Size = UDim2.fromOffset(if id == "All" then 70 else 96, 28),
			LayoutOrder = i,
			Text = if class then string.upper(class.DisplayName) else "ALL",
			TextSize = 12,
			Parent = bar,
		}, false, function()
			ladderBoard = id
			requestLadder()
		end)
		ladderUi.Boards[id] = button
	end
	ladderUi.Mode = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 36),
		Size = UDim2.fromOffset(150, 28),
		Text = "ALL TIME",
		TextSize = 12,
		Parent = page,
	}, false, function()
		ladderSeason = not ladderSeason
		requestLadder()
	end)
	ladderUi.Title = label({ Position = UDim2.fromOffset(0, 36), Size = UDim2.new(1, -160, 0, 28), Text = "", TextSize = 15, Parent = page })
	ladderUi.List = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 70),
		Size = UDim2.new(1, 0, 1, -100),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})
	ladderUi.Mine = label({ AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(1, -150, 0, 24), Text = "", Parent = page })
	OnlineUi.Button({ AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, 0, 1, 0), Size = UDim2.fromOffset(140, 26), Text = "ALL BOARDS", TextSize = 12, Parent = page }, false, function()
		local module = script.Parent:FindFirstChild("LeaderboardUi")
		if module then
			local ok, ui = pcall(require, module)
			if ok and type(ui) == "table" and type(ui.Toggle) == "function" then
				RiftUi.Toggle(false)
				ui.Toggle(true)
			end
		end
	end)
end

local function refreshLadder()
	for id, button in ladderUi.Boards do
		OnlineUi.SetEnabled(button, true, if id == ladderBoard then GOLD else Theme.PanelLight)
		button.TextColor3 = if id == ladderBoard then OnlineUi.Ink else Theme.Text
	end
	ladderUi.Mode.Text = if ladderSeason then "THIS SEASON" else "ALL TIME"
	local boardName = if ladderBoard == "All" then "Every class" else ((Classes and Classes.Get(ladderBoard) or {}).DisplayName or ladderBoard)
	clearChildren(ladderUi.List)
	if not ladder then
		ladderUi.Title.Text = `<b>{rich(boardName)}</b>  <font color="#A89C88">reading the obelisk...</font>`
		ladderUi.Mine.Text = ""
		return
	end
	ladderUi.Title.Text = `<b>{rich(boardName)}</b>  <font color="#A89C88">{if ladder.Season then rich(ladder.SeasonName or "this season") else "all time"}{if ladder.Live then "" else " · this server only"}</font>`
	if #(ladder.Entries or {}) == 0 then
		label({ Size = UDim2.new(1, 0, 0, 24), Text = '<font color="#A89C88">No names on this face of the obelisk yet. Be the first.</font>', Parent = ladderUi.List })
	end
	for i, e in ladder.Entries or {} do
		local me = e.UserId == player.UserId
		local row = card(ladderUi.List, { Size = UDim2.new(1, 0, 0, 28), LayoutOrder = i, BackgroundTransparency = if me then 0 else 0.35 })
		local rankColor = if e.Rank == 1 then GOLD elseif e.Rank <= 3 then Color3.fromRGB(220, 220, 235) else Theme.Subtext
		label({ Position = UDim2.fromOffset(10, 0), Size = UDim2.fromOffset(50, 28), Text = `<font color="{hex(rankColor)}"><b>#{e.Rank}</b></font>`, Parent = row })
		label({ Position = UDim2.fromOffset(64, 0), Size = UDim2.new(1, -260, 1, 0), Text = if me then `<font color="{hex(GOLD)}"><b>{rich(e.Name)}</b></font>` else rich(e.Name), TextTruncate = Enum.TextTruncate.AtEnd, Parent = row })
		label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -100, 0, 0), Size = UDim2.fromOffset(110, 28), Text = `<font color="{hex(Rifts.Colors.Rift)}"><b>Rift {e.Tier}</b></font>`, TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
		label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 0), Size = UDim2.fromOffset(80, 28), Text = Rifts.FormatTime(e.Time), TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
	end
	ladderUi.Mine.Text = if ladder.Mine then `Your best here: <b>Rift {ladder.Mine.Tier}</b> in {Rifts.FormatTime(ladder.Mine.Time)}` else '<font color="#A89C88">Clear a rift in time to put your name here.</font>'
end

----------------------------------------------------------------------------------------------------
-- PARAGON tab
----------------------------------------------------------------------------------------------------

local para: { [string]: any } = {}

local function statLine(stats: { [string]: number }, count: number): string
	local parts = {}
	for key, per in stats do
		table.insert(parts, OnlineUi.DescribeStat(key, per * math.max(count, 1)))
	end
	table.sort(parts)
	return table.concat(parts, ", ")
end

local function buildParagon(page: Frame)
	para.Head = label({ Size = UDim2.new(1, -140, 0, 26), Font = Enum.Font.GothamBlack, TextSize = 20, Text = "", Parent = page })
	para.Reset = OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(130, 28), Text = "RETURN POINTS", TextSize = 12, Parent = page }, false, function()
		OnlineClient.Send("ParagonReset")
	end)
	local barBack = UiKit.Create("Frame", { Position = UDim2.fromOffset(0, 32), Size = UDim2.new(1, 0, 0, 14), BackgroundColor3 = OnlineUi.Ink, BorderSizePixel = 0, Parent = page }, { UiKit.Corner(7) })
	para.Fill = UiKit.Create("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = GOLD, BorderSizePixel = 0, Parent = barBack }, { UiKit.Corner(7) })
	para.Sub = label({ Position = UDim2.fromOffset(0, 50), Size = UDim2.new(1, 0, 0, 20), TextSize = 13, TextColor3 = Theme.Subtext, Text = "", Parent = page })
	para.Cards = {}
	for i, board in Paragon.Boards do
		local col, row = (i - 1) % 2, (i - 1) // 2
		local c = card(page, { Position = UDim2.new(col * 0.5, if col == 0 then 0 else 5, 0, 78 + row * 150), Size = UDim2.new(0.5, -5, 0, 140) })
		UiKit.Padding(10).Parent = c
		local title = label({ Size = UDim2.new(1, 0, 0, 22), TextSize = 17, Text = `<font color="{hex(board.Color)}"><b>{board.Glyph} {string.upper(board.Name)}</b></font>`, Parent = c })
		local _ = title
		local count = label({ Position = UDim2.fromOffset(0, 24), Size = UDim2.new(1, 0, 0, 18), Text = "", Parent = c })
		label({ Position = UDim2.fromOffset(0, 44), Size = UDim2.new(1, 0, 0, 18), TextSize = 12, TextColor3 = Theme.Subtext, Text = rich(board.Blurb), Parent = c })
		local stats = label({ Position = UDim2.fromOffset(0, 62), Size = UDim2.new(1, 0, 0, 30), TextSize = 12, TextWrapped = true, Text = "", Parent = c })
		local one = OnlineUi.Button({ AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.fromOffset(60, 26), Text = "+1", TextSize = 13, Parent = c }, true, function()
			OnlineClient.Send("ParagonSpend", board.Id, 1)
		end)
		local ten = OnlineUi.Button({ AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 66, 1, 0), Size = UDim2.fromOffset(60, 26), Text = "+10", TextSize = 13, Parent = c }, true, function()
			OnlineClient.Send("ParagonSpend", board.Id, 10)
		end)
		para.Cards[board.Id] = { Count = count, Stats = stats, One = one, Ten = ten }
	end
end

local function refreshParagon()
	local level = if paragon then paragon.Level else (player:GetAttribute("ParagonLevel") or 0)
	local xp = if paragon then paragon.Xp else (player:GetAttribute("ParagonXp") or 0)
	local nextXp = if paragon then paragon.Next else (player:GetAttribute("ParagonNext") or Paragon.XpToNext(level))
	local unspent = if paragon then paragon.Unspent else 0
	para.Head.Text = `<font color="{hex(GOLD)}">◆ PARAGON {level}</font>   <font color="#A89C88">{unspent} point{if unspent == 1 then "" else "s"} to spend</font>`
	para.Fill.Size = UDim2.fromScale(math.clamp(xp / math.max(nextXp, 1), 0, 1), 1)
	local atCap = paragon and paragon.AtCap
	para.Sub.Text = if atCap or level > 0
		then `{OnlineUi.Commas(xp)} / {OnlineUi.Commas(nextXp)} XP to Paragon {level + 1}`
		else "XP earned at the level cap fills Paragon levels. Each level is a point for one of the boards below."
	for _, board in Paragon.Boards do
		local ui = para.Cards[board.Id]
		local have = if paragon and paragon.Points then (paragon.Points[board.Id] or 0) else 0
		ui.Count.Text = `<b>{have}</b> / {board.Cap}`
		ui.Stats.Text = if have > 0
			then `Now: {statLine(board.Stats, have)}<br/><font color="#A89C88">Each point: {statLine(board.Stats, 1)}</font>`
			else `<font color="#A89C88">Each point: {statLine(board.Stats, 1)}</font>`
		local can = unspent > 0 and have < board.Cap
		OnlineUi.SetEnabled(ui.One, can, board.Color)
		OnlineUi.SetEnabled(ui.Ten, can and unspent >= 1, board.Color)
	end
end

----------------------------------------------------------------------------------------------------
-- SEASON tab
----------------------------------------------------------------------------------------------------

local seasonUi: { [string]: any } = {}

local function buildSeason(page: Frame)
	local banner = card(page, { Size = UDim2.new(1, 0, 0, 96), BackgroundColor3 = Color3.fromRGB(40, 28, 20) })
	UiKit.Padding(12).Parent = banner
	seasonUi.Banner = banner
	seasonUi.Name = label({ Size = UDim2.new(1, 0, 0, 28), Font = Enum.Font.GothamBlack, TextSize = 22, Text = "", Parent = banner })
	seasonUi.Theme = label({ Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, 0, 0, 18), TextSize = 13, TextColor3 = Theme.Subtext, Text = "", Parent = banner })
	seasonUi.Time = label({ Position = UDim2.fromOffset(0, 52), Size = UDim2.new(1, 0, 0, 18), TextSize = 14, Text = "", Parent = banner })
	seasonUi.List = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 106),
		Size = UDim2.new(1, 0, 1, -106),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})
end

local function refreshSeason()
	clearChildren(seasonUi.List)
	local season = info and info.Season
	if not season then
		local current = Seasons.Current()
		local nextOne = (info and info.NextSeason) or Seasons.Next()
		seasonUi.Name.Text = if current then `<font color="{hex(GOLD)}">{rich(string.upper(current.Name))}</font>` else '<font color="#A89C88">BETWEEN SEASONS</font>'
		seasonUi.Theme.Text = if current then rich(current.Theme) else "The obelisk rests."
		seasonUi.Time.Text = if nextOne then `Next: <b>{rich(nextOne.Name)}</b> in {duration(nextOne.Starts - os.time())}` else ""
		return
	end
	local color = if typeof(season.Color) == "Color3" then season.Color else GOLD
	seasonUi.Name.Text = `<font color="{hex(color)}">◆ {rich(string.upper(season.Name))}</font>`
	seasonUi.Theme.Text = rich(season.Theme or "")
	seasonUi.Time.Text = `Ends in <b>{duration((season.Ends or 0) - os.time())}</b>  ·  your season best: {if (season.Best or 0) > 0 then `<b>Rift {season.Best}</b> in {Rifts.FormatTime(season.BestTime or 0)}` else "none yet"}`
	label({ Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 0, Text = `<font color="{hex(GOLD)}"><b>SEASON MILESTONES</b></font>  <font color="#A89C88">clear the tier in time this season</font>`, Parent = seasonUi.List })
	for i, m in season.Milestones or {} do
		local row = card(seasonUi.List, { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = i, BackgroundTransparency = if m.Claimed then 0 else 0.35 })
		label({ Position = UDim2.fromOffset(10, 0), Size = UDim2.fromOffset(110, 30), Text = `<font color="{hex(Rifts.Colors.Rift)}"><b>Rift {m.Tier}</b></font>`, Parent = row })
		label({ Position = UDim2.fromOffset(120, 0), Size = UDim2.new(1, -230, 1, 0), Text = rich(m.Text), Parent = row })
		label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -10, 0, 0),
			Size = UDim2.fromOffset(100, 30),
			TextXAlignment = Enum.TextXAlignment.Right,
			Text = if m.Claimed then `<font color="{hex(GREEN)}"><b>✚ EARNED</b></font>` else '<font color="#A89C88">—</font>',
			Parent = row,
		})
	end
	if info.Titles and #info.Titles > 0 then
		label({ Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 100, Text = `<font color="{hex(GOLD)}">Titles earned:</font> {rich(table.concat(info.Titles, ", "))}`, Parent = seasonUi.List })
	end
end

----------------------------------------------------------------------------------------------------
-- WEEKLY tab
----------------------------------------------------------------------------------------------------

local weeklyUi: { [string]: any } = {}

local function buildWeekly(page: Frame)
	local top = card(page, { Size = UDim2.new(1, 0, 0, 110), BackgroundColor3 = Color3.fromRGB(44, 20, 24) })
	UiKit.Padding(12).Parent = top
	weeklyUi.Boss = label({ Size = UDim2.new(1, 0, 0, 30), Font = Enum.Font.GothamBlack, TextSize = 22, Text = "", Parent = top })
	weeklyUi.Where = label({ Position = UDim2.fromOffset(0, 32), Size = UDim2.new(1, 0, 0, 18), TextSize = 13, TextColor3 = Theme.Subtext, Text = "", Parent = top })
	weeklyUi.Time = label({ Position = UDim2.fromOffset(0, 56), Size = UDim2.new(1, 0, 0, 18), Text = "", Parent = top })
	weeklyUi.Mods = label({ Position = UDim2.fromOffset(0, 120), Size = UDim2.new(1, 0, 0, 150), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Text = "", Parent = page })
	weeklyUi.Chest = label({ Position = UDim2.fromOffset(0, 280), Size = UDim2.new(1, 0, 0, 90), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Text = "", Parent = page })
	OnlineUi.Button({ AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -4), Size = UDim2.fromOffset(240, 40), Text = "WORLD BOSS TIMETABLE", TextSize = 14, Parent = page }, false, function()
		RiftUi.Toggle(false)
		local module = script.Parent:FindFirstChild("WorldBossUi")
		if module then
			local ok, ui = pcall(require, module)
			if ok and type(ui) == "table" and type(ui.Toggle) == "function" then
				ui.Toggle(true)
			end
		end
	end)
end

local function weeklyModsFromAttributes(): { any }
	local mods = {}
	local raw = ReplicatedStorage:GetAttribute("WeeklyMods")
	if type(raw) == "string" then
		for id in string.gmatch(raw, "[^,]+") do
			local m = Weekly.Modifiers[id]
			if m then
				table.insert(mods, { Id = m.Id, Name = m.Name, Glyph = m.Glyph, Text = m.Text })
			end
		end
	end
	return mods
end

local function refreshWeekly()
	local name = (weekly and weekly.BossName) or ReplicatedStorage:GetAttribute("WeeklyBossName")
	local endsAt = (weekly and weekly.EndsAt) or ReplicatedStorage:GetAttribute("WeeklyEndsAt")
	if type(name) ~= "string" then
		weeklyUi.Boss.Text = '<font color="#A89C88">No weekly challenge this week.</font>'
		weeklyUi.Where.Text, weeklyUi.Time.Text, weeklyUi.Mods.Text, weeklyUi.Chest.Text = "", "", "", ""
		return
	end
	weeklyUi.Boss.Text = `<font color="{hex(RED)}">★ {rich(string.upper(name))}</font>{if weekly and weekly.BossTitle and weekly.BossTitle ~= "" then `  <font color="#A89C88">{rich(weekly.BossTitle)}</font>` else ""}`
	local zone = (weekly and weekly.Zone) or ReplicatedStorage:GetAttribute("WeeklyZone")
	weeklyUi.Where.Text = `This week's challenge · {rich(tostring(zone or "?"))}{if weekly and weekly.Level then ` · level {weekly.Level}` else ""}`
	weeklyUi.Time.Text = if type(endsAt) == "number" then `A new challenge in <b>{duration(endsAt - os.time())}</b> (Monday 00:00 UTC)` else ""
	local lines = { `<font color="{hex(GOLD)}"><b>MODIFIERS</b></font>` }
	for _, m in (weekly and weekly.Mods) or weeklyModsFromAttributes() do
		table.insert(lines, `<font color="{hex(RED)}"><b>{m.Glyph} {rich(m.Name)}</b></font>  {rich(m.Text)}`)
	end
	weeklyUi.Mods.Text = table.concat(lines, "<br/>")
	local chest = Weekly.Chest
	local claimed = weekly and weekly.Claimed
	weeklyUi.Chest.Text = table.concat({
		`<font color="{hex(GOLD)}"><b>FIRST-KILL CHEST</b></font>  {if claimed then `<font color="{hex(GREEN)}">✚ claimed this week</font>` else '<font color="#A89C88">not yet claimed</font>'}`,
		`◆ {chest.Items} items, {chest.MinRarity} or better · {chest.Essence} Essence · gold x the boss's level`,
		'<font color="#A89C88">Help kill it while it is up (it rises on the World Bosses timetable, H). Every hero who earns a tier gets the chest, once a week.</font>',
	}, "<br/>")
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

function RiftUi.Refresh()
	if not gui or not open then
		return
	end
	for name, button in tabButtons do
		OnlineUi.SetEnabled(button, true, if name == currentTab then GOLD else Theme.PanelLight)
		button.TextColor3 = if name == currentTab then OnlineUi.Ink else Theme.Text
	end
	for name, page in pages do
		page.Visible = name == currentTab
	end
	local ok, err = pcall(function()
		if currentTab == "RIFTS" then
			refreshRifts()
		elseif currentTab == "LADDER" then
			refreshLadder()
		elseif currentTab == "PARAGON" then
			refreshParagon()
		elseif currentTab == "SEASON" then
			refreshSeason()
		elseif currentTab == "WEEKLY" then
			refreshWeekly()
		end
	end)
	if not ok then
		warn(`[RiftUi] refresh {currentTab} failed: {err}`)
	end
end

local function selectTab(name: string)
	currentTab = name
	if name == "RIFTS" or name == "SEASON" then
		OnlineClient.Send("RiftInfo")
	elseif name == "LADDER" then
		requestLadder()
	elseif name == "PARAGON" then
		OnlineClient.Send("GetParagon")
	elseif name == "WEEKLY" then
		OnlineClient.Send("GetWeekly")
	end
	RiftUi.Refresh()
end

local function build()
	gui = OnlineUi.Gui("OnlineAscension", 31)
	gui.Enabled = false
	window = OnlineUi.Window({
		Name = "Ascension",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "ASCENSION")
	OnlineUi.CloseButton(window, function()
		RiftUi.Toggle(false)
	end)
	local bar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 52),
		Size = UDim2.new(1, -40, 0, 30),
		BackgroundTransparency = 1,
		Parent = window,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for i, name in TABS do
		tabButtons[name] = OnlineUi.Button({ Size = UDim2.fromOffset(118, 30), LayoutOrder = i, Text = name, TextSize = 13, Parent = bar }, false, function()
			selectTab(name)
		end)
		pages[name] = UiKit.Create("Frame", {
			Name = name,
			Position = UDim2.fromOffset(20, 94),
			Size = UDim2.new(1, -40, 1, -108),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = window,
		})
	end
	buildRifts(pages.RIFTS)
	buildLadder(pages.LADDER)
	buildParagon(pages.PARAGON)
	buildSeason(pages.SEASON)
	buildWeekly(pages.WEEKLY)
end

function RiftUi.Toggle(want: boolean?, tab: string?)
	if not gui then
		return
	end
	if want == nil then
		want = not open
	end
	open = want == true
	gui.Enabled = open
	if open then
		OnlineUi.Sound("ui_click")
		selectTab(if tab and pages[tab] then tab else currentTab)
	end
end

----------------------------------------------------------------------------------------------------
-- HUD: the rift tracker and the season chip
----------------------------------------------------------------------------------------------------

local tracker: Frame
local trackerTitle: TextLabel
local trackerTimer: TextLabel
local trackerFill: Frame
local trackerNote: TextLabel
local seasonChip: TextButton

local function buildHud()
	local hud = OnlineUi.Gui("OnlineRiftHud", 7)
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	tracker = UiKit.Create("Frame", {
		Name = "RiftTracker",
		-- top left, under the World Bosses line (y 64) and its own season chip: never the centre of the screen
		Position = UDim2.fromOffset(16, if touch then 124 else 118),
		Size = UDim2.fromOffset(270, 66),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.2,
		Visible = false,
		Parent = hud,
	}, { UiKit.Corner(3), UiKit.Create("UIGradient", { Color = OnlineUi.Ornament.Body, Rotation = 90 }) })
	OnlineUi.Ornament.MetalStroke(tracker, Rifts.Colors.Rift, 1.5, 0.2)
	trackerTitle = label({ Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -90, 0, 20), Font = Enum.Font.GothamBlack, TextSize = 15, Text = "", Parent = tracker })
	trackerTimer = label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 4), Size = UDim2.fromOffset(80, 20), TextXAlignment = Enum.TextXAlignment.Right, Font = Enum.Font.GothamBlack, TextSize = 15, Text = "", Parent = tracker })
	local back = UiKit.Create("Frame", { Position = UDim2.fromOffset(10, 28), Size = UDim2.new(1, -20, 0, 10), BackgroundColor3 = OnlineUi.Ink, BorderSizePixel = 0, Parent = tracker }, { UiKit.Corner(5) })
	trackerFill = UiKit.Create("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Rifts.Colors.Rift, BorderSizePixel = 0, Parent = back }, { UiKit.Corner(5) })
	trackerNote = label({ Position = UDim2.fromOffset(10, 42), Size = UDim2.new(1, -20, 0, 18), TextSize = 12, TextColor3 = Theme.Subtext, Text = "", Parent = tracker })
	OnlineUi.PassThrough(tracker)

	seasonChip = UiKit.Create("TextButton", {
		Name = "SeasonChip",
		Position = UDim2.fromOffset(16, if touch then 96 else 90),
		Size = UDim2.fromOffset(200, 22),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.3,
		AutoButtonColor = false,
		RichText = true,
		Font = Enum.Font.GothamMedium,
		Text = "",
		TextSize = 12,
		TextColor3 = Theme.Text,
		Visible = false,
		Parent = hud,
	}, { UiKit.Corner(6), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })
	OnlineUi.Chip(seasonChip)
	seasonChip.Activated:Connect(function()
		RiftUi.Toggle(true, "SEASON")
	end)
end

-- Top-left HUD row: [AGORA] [★ PASS] [season chip], with the rift tracker under the row. Everything follows the
-- Agora button's real screen position.
local function screenRect(guiName: string, childName: string): (Vector2?, Vector2?)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local screen = playerGui and playerGui:FindFirstChild(guiName)
	local object = screen and screen:FindFirstChild(childName)
	if not (screen and screen:IsA("ScreenGui") and screen.Enabled and object and object:IsA("GuiObject") and object.Visible) then
		return nil, nil
	end
	-- AbsolutePosition is measured below the topbar inset; our guis ignore the inset (offsets are full-screen)
	return object.AbsolutePosition + GuiService:GetGuiInset(), object.AbsoluteSize
end

local function placeHud()
	local shopAt, shopSize = screenRect("OnlineShopButton", "ShopButton")
	local passAt, passSize = screenRect("OnlinePassButton", "PassButton")
	local rowY = if shopAt then shopAt.Y elseif passAt then passAt.Y else 94
	local rowBottom = rowY + (if shopSize then shopSize.Y elseif passSize then passSize.Y else 26)
	local rightX = 16
	if passAt and passSize then
		rightX = passAt.X + passSize.X + 8
	elseif shopAt and shopSize then
		rightX = shopAt.X + shopSize.X + 8
	end
	seasonChip.Position = UDim2.fromOffset(rightX, rowY + 2)
	tracker.Position = UDim2.fromOffset(16, rowBottom + 8)
end

local function refreshHud()
	placeHud()
	local tier = player:GetAttribute("RiftTier")
	if typeof(tier) == "number" then
		tracker.Visible = true
		local endsAt = player:GetAttribute("RiftEndsAt")
		local progress = player:GetAttribute("RiftProgress")
		local guardian = player:GetAttribute("RiftGuardian") == true
		local done = player:GetAttribute("RiftDone") == true
		local runAffixes = player:GetAttribute("RiftAffixes")
		local glyphs = ""
		if type(runAffixes) == "string" and runAffixes ~= "" then
			glyphs = "  " .. affixGlyphs(string.split(runAffixes, ","))
		end
		trackerTitle.Text = `<font color="{hex(Rifts.Colors.Rift)}">◆ RIFT {tier}</font>{glyphs}`
		if done and lastResult and lastResult.Tier == tier then
			trackerTimer.Text = Rifts.FormatTime(lastResult.Time or 0)
			trackerTimer.TextColor3 = if lastResult.InTime then GREEN else RED
		elseif typeof(endsAt) == "number" then
			local left = endsAt - workspace:GetServerTimeNow()
			trackerTimer.Text = if left >= 0 then Rifts.FormatTime(left) else "+" .. Rifts.FormatTime(-left)
			trackerTimer.TextColor3 = if left >= 60 then GOLD elseif left >= 0 then Theme.Warning else RED
		else
			trackerTimer.Text = "..."
			trackerTimer.TextColor3 = Theme.Subtext
		end
		local fraction = if typeof(progress) == "number" then math.clamp(progress, 0, 1) else 0
		trackerFill.Size = UDim2.fromScale(fraction, 1)
		trackerFill.BackgroundColor3 = if guardian then Rifts.Colors.Guardian else Rifts.Colors.Rift
		if done and lastResult and lastResult.Tier == tier then
			trackerNote.Text = if lastResult.InTime
				then `<font color="{hex(GREEN)}">Cleared in time!</font> Rifts up to {lastResult.Max or tier + 1} open.`
				else `<font color="{hex(RED)}">Cleared, too slow.</font> No new tier this time.`
		elseif done then
			trackerNote.Text = `<font color="{hex(GREEN)}">Rift cleared.</font>`
		elseif guardian then
			trackerNote.Text = `<font color="{hex(Rifts.Colors.Guardian)}"><b>THE GUARDIAN IS HERE</b></font>: slay it!`
		else
			trackerNote.Text = `{math.floor(fraction * 100)}%: slay monsters (elites count more)`
		end
		local rot = player:GetAttribute("RiftNecrotic")
		if typeof(rot) == "number" and rot > 0 and not done then
			trackerNote.Text ..= `  <font color="{hex(Rifts.Affixes.Necrotic.Color)}">☠{rot}</font>`
		end
	else
		tracker.Visible = false
	end
	local season = Seasons.Current()
	-- the chip is flavour: on a phone-width screen it would run under the MENU button, so it hides there
	local layer = seasonChip:FindFirstAncestorWhichIsA("ScreenGui")
	local narrow = layer ~= nil and layer.AbsoluteSize.X > 0 and layer.AbsoluteSize.X < 1000
	if season and OnlineClient.InWorld() and not narrow then
		seasonChip.Visible = true
		seasonChip.Text = `<font color="{hex(season.Color)}">◆</font> {rich(season.Name)} · <font color="#A89C88">{duration(season.Ends - os.time())} left</font>`
	else
		seasonChip.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function RiftUi.Start()
	local ok, err = pcall(function()
		Rifts = require(Online:WaitForChild("Rifts"))
		Paragon = require(Online:WaitForChild("Paragon"))
		Seasons = require(Online:WaitForChild("Seasons"))
		Weekly = require(Online:WaitForChild("WeeklyChallenge"))
		local okC, classes = pcall(require, Online:WaitForChild("Classes"))
		Classes = if okC then classes else nil
	end)
	if not ok then
		warn(`[RiftUi] data missing: {err}`)
		return
	end
	build()
	buildHud()
	-- the leaderboards window (Wave 9) rides on this controller's start until ClientMain lists it (it guards re-starts)
	task.defer(function()
		local module = script.Parent:FindFirstChild("LeaderboardUi")
		if module and module:IsA("ModuleScript") then
			local okL, err = pcall(function()
				local ui = require(module) :: any
				if type(ui.Start) == "function" then
					ui.Start()
				end
			end)
			if not okL then
				warn(`[RiftUi] LeaderboardUi failed to start: {err}`)
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Ascension", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			RiftUi.Toggle()
		end
	end)
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "OpenScreen" then
			if type(data) == "table" and data.Screen == "Rift" then
				RiftUi.Toggle(true, "RIFTS")
			end
		elseif kind == "RiftInfo" then
			info = data
			RiftUi.Refresh()
		elseif kind == "RiftLeaderboard" then
			-- (Season is false in a season request between seasons: the all-time board answers)
			if type(data) == "table" and data.Board == ladderBoard and (data.Season ~= true or ladderSeason) then
				ladder = data
				RiftUi.Refresh()
			end
		elseif kind == "Paragon" then
			paragon = data
			RiftUi.Refresh()
		elseif kind == "Weekly" then
			weekly = data
			RiftUi.Refresh()
		elseif kind == "RiftResult" then
			lastResult = data
			if type(data) == "table" and data.Max and info then
				info.Max = data.Max
			end
		elseif kind == "RiftEntering" then
			RiftUi.Toggle(false)
		elseif kind == "InWorld" and data ~= true then
			if player:GetAttribute("RiftTier") == nil then
				RiftUi.Toggle(false)
			end
		end
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < 0.25 then
			return
		end
		acc = 0
		refreshHud()
	end)
end

return RiftUi
