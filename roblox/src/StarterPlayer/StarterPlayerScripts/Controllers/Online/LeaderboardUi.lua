-- Pantheon Online leaderboards window, HALL OF CHAMPIONS (ONLINE.md "Wave 9", Stream C; server:
-- Services/Online/LeaderboardService). Every board in one place:
--   RIFTS         the rift ladders, every class or one, all time / this season (RiftService's boards)
--   ARENA         2v2 and 3v3 ranked ratings, this arena season / all time; your standing per queue, the season's
--                 rank rewards, and QUEUE buttons (ColiseumJoin(mode): only beside Brennus the Lanista)
--   ACHIEVEMENTS  achievement points
--   DUNGEONS      fastest clears per dungeon (Shared/Online/Raids activities)
--   RAID          fastest clear of the Halls of Erebus
-- Opens with OnlineEvent "OpenScreen" { Screen = "Leaderboards" } (the monument in Helios' Rest) or RiftUi's LADDER
-- tab button. Net: OnlineAction BoardGet(kind, sub, season), ColiseumInfo(), ColiseumJoin(mode); OnlineEvent "Board",
-- "ColiseumInfo".
-- API: LeaderboardUi.Start() (safe to call twice), LeaderboardUi.Toggle(open?, kind?, sub?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Online = Shared:WaitForChild("Online")
local Config = require(Shared:WaitForChild("Config"))
local Ranks = require(Shared:WaitForChild("Ranks"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local LeaderboardUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local WIDTH, HEIGHT = 780, 560
local MUTED = "#A89C88"

local Classes: any = nil
local Raids: any = nil
local Seasons: any = nil
local Rifts: any = nil

local gui: ScreenGui? = nil
local window: Frame
local open = false
local started = false

type Spec = { Kind: string, Sub: string, Label: string, Group: string, Seasonal: boolean }
local specs: { Spec } = {}
local current: Spec? = nil
local seasonView = true
local board: any = nil -- the last "Board" for the current spec
local coliseum: any = nil -- the last "ColiseumInfo"
local navButtons: { [Spec]: TextButton } = {}
local ui: { [string]: any } = {}

local function hex(color: Color3): string
	return OnlineUi.Hex(color)
end

local function rich(text: any): string
	return OnlineUi.EscapeRich(tostring(text))
end

local function label(props: { [string]: any }): TextLabel
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextSize = props.TextSize or 14
	props.RichText = true
	return UiKit.Label(props)
end

local function clear(parent: Instance)
	for _, child in parent:GetChildren() do
		if not (child:IsA("UIListLayout") or child:IsA("UIPadding")) then
			child:Destroy()
		end
	end
end

local function buildSpecs()
	table.clear(specs)
	table.insert(specs, { Kind = "Rift", Sub = "All", Label = "Every class", Group = "RIFTS", Seasonal = true })
	for _, id in (Classes and Classes.Order) or {} do
		local def = Classes.Get(id)
		table.insert(specs, { Kind = "Rift", Sub = id, Label = if def then def.DisplayName else id, Group = "RIFTS", Seasonal = true })
	end
	local match = Config.Match :: any
	for _, id in match.QueueModes or { match.Mode } do
		local def = match.Modes[id] or {}
		table.insert(specs, { Kind = "Arena", Sub = id, Label = `{id}{if def.Name then " · " .. def.Name else ""}`, Group = "ARENA", Seasonal = true })
	end
	table.insert(specs, { Kind = "Points", Sub = "All", Label = "Achievement points", Group = "ACHIEVEMENTS", Seasonal = false })
	for _, activity in (Raids and Raids.Activities) or {} do
		if activity.Kind == "Dungeon" then
			table.insert(specs, { Kind = "Dungeon", Sub = activity.Id, Label = activity.Name, Group = "DUNGEONS", Seasonal = false })
		end
	end
	for _, activity in (Raids and Raids.Activities) or {} do
		if activity.Kind == "Raid" then
			table.insert(specs, { Kind = "Raid", Sub = activity.Id, Label = activity.Name, Group = "RAID", Seasonal = false })
		end
	end
end

local function request()
	local spec = current
	if not spec then
		return
	end
	board = nil
	OnlineClient.Send("BoardGet", spec.Kind, spec.Sub, spec.Seasonal and seasonView)
	if spec.Kind == "Arena" then
		OnlineClient.Send("ColiseumInfo")
	end
	LeaderboardUi.Refresh()
end

local function select(spec: Spec)
	current = spec
	request()
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function build()
	local screen = OnlineUi.Gui("OnlineLeaderboards", 32)
	screen.Enabled = false
	gui = screen
	window = OnlineUi.Window({
		Name = "Leaderboards",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Parent = screen,
	})
	UiKit.AutoScale(window, 840)
	OnlineUi.Title(window, "HALL OF CHAMPIONS")
	OnlineUi.CloseButton(window, function()
		LeaderboardUi.Toggle(false)
	end)

	-- the board list (left)
	local nav = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(18, 56),
		Size = UDim2.new(0, 200, 1, -74),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 8) }),
	})
	local group = ""
	for i, spec in specs do
		if spec.Group ~= group then
			group = spec.Group
			label({ Size = UDim2.new(1, 0, 0, 20), LayoutOrder = i * 2 - 1, TextSize = 12, Text = `<font color="{hex(GOLD)}"><b>{group}</b></font>`, Parent = nav })
		end
		navButtons[spec] = OnlineUi.Button({ Size = UDim2.new(1, 0, 0, 28), LayoutOrder = i * 2, Text = spec.Label, TextSize = 12, Parent = nav }, false, function()
			select(spec)
		end)
	end

	-- the board (right)
	local right = UiKit.Create("Frame", { Position = UDim2.fromOffset(232, 56), Size = UDim2.new(1, -250, 1, -74), BackgroundTransparency = 1, Parent = window })
	ui.Title = label({ Size = UDim2.new(1, -160, 0, 26), Font = Enum.Font.GothamBlack, TextSize = 18, Text = "", Parent = right })
	ui.Sub = label({ Position = UDim2.fromOffset(0, 26), Size = UDim2.new(1, -160, 0, 18), TextSize = 12, TextColor3 = Theme.Subtext, Text = "", Parent = right })
	ui.Season = OnlineUi.Button({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 4), Size = UDim2.fromOffset(150, 28), Text = "THIS SEASON", TextSize = 12, Parent = right }, false, function()
		seasonView = not seasonView
		request()
	end)
	ui.List = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 50),
		Size = UDim2.new(1, 0, 1, -84),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = right,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})
	ui.Mine = label({ AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.new(1, 0, 0, 26), Text = "", Parent = right })

	-- the arena footer: standing, season rewards, queue buttons (over the bottom of the list on ARENA boards)
	local arena = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -30),
		Size = UDim2.new(1, 0, 0, 150),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = right,
	}, { UiKit.Corner(6) })
	UiKit.Padding(8).Parent = arena
	ui.Arena = arena
	ui.ArenaText = label({ Size = UDim2.new(1, 0, 1, -36), TextWrapped = true, TextSize = 12, TextYAlignment = Enum.TextYAlignment.Top, Text = "", Parent = arena })
	ui.Queue = {}
	local match = Config.Match :: any
	for i, id in match.QueueModes or { match.Mode } do
		ui.Queue[id] = OnlineUi.Button({
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, (i - 1) * 150, 1, 0),
			Size = UDim2.fromOffset(142, 30),
			Text = `QUEUE {id}`,
			TextSize = 13,
			Parent = arena,
		}, true, function()
			OnlineClient.Send("ColiseumJoin", id)
			LeaderboardUi.Toggle(false)
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------------------------------------

local function refreshArena()
	local spec = current
	local show = spec ~= nil and spec.Kind == "Arena"
	ui.Arena.Visible = show
	ui.List.Size = if show then UDim2.new(1, 0, 1, -240) else UDim2.new(1, 0, 1, -84)
	if not show then
		return
	end
	local lines = {}
	if coliseum then
		local mine = {}
		for _, m in coliseum.Modes or {} do
			local tier = Ranks.ForRating(m.Rating or 0)
			table.insert(mine, `<b>{rich(m.Id)}</b> <font color="{hex(tier.Color)}">{m.Rating} {tier.Name}</font> <font color="{MUTED}">({m.Wins}W {m.Losses}L · peak {m.Peak} · {m.Games} this season)</font>`)
		end
		table.insert(lines, table.concat(mine, "   "))
		local season = coliseum.Season
		local rewards = {}
		for _, row in coliseum.Rewards or {} do
			local tier = Ranks.Get(row.Tier)
			local bits = {}
			if row.Title then
				table.insert(bits, `"{rich(row.Title)}"`)
			end
			if row.Cosmetic then
				table.insert(bits, "a cosmetic")
			end
			if row.Gold then
				table.insert(bits, `{OnlineUi.Commas(row.Gold)} gold`)
			end
			table.insert(rewards, `<font color="{hex(if tier then tier.Color else GOLD)}">{rich(row.Tier)}</font> {table.concat(bits, ", ")}`)
		end
		table.insert(lines, `<font color="{hex(GOLD)}"><b>{if season then "SEASON " .. rich(season.Id) .. " REWARDS" else "SEASON REWARDS"}</b></font> <font color="{MUTED}">your best tier (a queue counts after {coliseum.MinGames or 5} games) earns its row and every row below; ratings ease halfway back to 1000 at a new season</font>`)
		table.insert(lines, table.concat(rewards, " · "))
		if coliseum.Queued then
			table.insert(lines, `<font color="{hex(OnlineUi.Good)}">Queued for {rich(coliseum.Queued)}.</font>`)
		end
	else
		table.insert(lines, `<font color="{MUTED}">Asking the Lanista...</font>`)
	end
	table.insert(lines, `<font color="{MUTED}">Queue beside Brennus, Lanista of the Coliseum (Helios' Rest, west side).</font>`)
	ui.ArenaText.Text = table.concat(lines, "<br/>")
	local queued = player:GetAttribute("ColiseumQueued") == true
	for _, button in ui.Queue do
		OnlineUi.SetEnabled(button, OnlineClient.InWorld() and not queued, GOLD)
	end
end

function LeaderboardUi.Refresh()
	if not gui or not open then
		return
	end
	for spec, button in navButtons do
		local on = spec == current
		OnlineUi.SetEnabled(button, true, if on then GOLD else Theme.PanelLight)
		button.TextColor3 = if on then OnlineUi.Ink else Theme.Text
	end
	local spec = current
	if not spec then
		return
	end
	ui.Season.Visible = spec.Seasonal
	ui.Season.Text = if seasonView then "THIS SEASON" else "ALL TIME"
	clear(ui.List)
	refreshArena()
	local title = if board and board.Title then board.Title else spec.Label
	ui.Title.Text = `<font color="{hex(GOLD)}">{rich(string.upper(title))}</font>`
	if not board then
		ui.Sub.Text = "reading the stones..."
		ui.Mine.Text = ""
		return
	end
	local scope = if board.SeasonName then rich(board.SeasonName) elseif board.Unit == "Time" then "fastest clears, all time" else "all time"
	ui.Sub.Text = scope .. (if board.Live then "" else " · this server only")
	local entries = board.Entries or {}
	if #entries == 0 then
		label({ Size = UDim2.new(1, 0, 0, 24), Text = `<font color="{MUTED}">No names on this board yet. Be the first.</font>`, Parent = ui.List })
	end
	for i, e in entries do
		local me = e.UserId == player.UserId
		local row = UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 26),
			LayoutOrder = i,
			BackgroundColor3 = if me then OnlineUi.CellOn else OnlineUi.Cell,
			BackgroundTransparency = if me then 0 else 0.35,
			Parent = ui.List,
		}, { UiKit.Corner(4) })
		local rankColor = if e.Rank == 1 then GOLD elseif e.Rank <= 3 then Color3.fromRGB(220, 220, 235) else Theme.Subtext
		label({ Position = UDim2.fromOffset(8, 0), Size = UDim2.fromOffset(44, 26), Text = `<font color="{hex(rankColor)}"><b>#{e.Rank}</b></font>`, Parent = row })
		label({ Position = UDim2.fromOffset(54, 0), Size = UDim2.new(1, -230, 1, 0), TextTruncate = Enum.TextTruncate.AtEnd, Text = if me then `<font color="{hex(GOLD)}"><b>{rich(e.Name)}</b></font>` else rich(e.Name), Parent = row })
		local valueColor = GOLD
		if board.Unit == "Rating" and type(e.Value) == "number" then
			valueColor = Ranks.ForRating(e.Value).Color
		elseif board.Unit == "Rift" and Rifts then
			valueColor = Rifts.Colors.Rift
		end
		label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 0), Size = UDim2.fromOffset(170, 26), TextXAlignment = Enum.TextXAlignment.Right, Text = `<font color="{hex(valueColor)}">{rich(e.Text)}</font>`, Parent = row })
	end
	if board.Mine then
		ui.Mine.Text = `Yours: <b>{rich(board.Mine.Text)}</b>{if board.Mine.Rank then `  <font color="{MUTED}">#{board.Mine.Rank}</font>` else ""}`
	else
		ui.Mine.Text = `<font color="{MUTED}">Not on this board yet.</font>`
	end
end

function LeaderboardUi.Toggle(want: boolean?, kind: string?, sub: string?)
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
		if kind then
			for _, spec in specs do
				if spec.Kind == kind and (sub == nil or spec.Sub == sub) then
					current = spec
					break
				end
			end
		end
		current = current or specs[1]
		request()
	end
end

function LeaderboardUi.Start()
	if started then
		return
	end
	started = true
	local ok, err = pcall(function()
		local okC, classes = pcall(require, Online:WaitForChild("Classes"))
		Classes = if okC then classes else nil
		local okR, raids = pcall(require, Online:WaitForChild("Raids"))
		Raids = if okR then raids else nil
		local okS, seasons = pcall(require, Online:WaitForChild("Seasons"))
		Seasons = if okS then seasons else nil
		local okRi, rifts = pcall(require, Online:WaitForChild("Rifts"))
		Rifts = if okRi then rifts else nil
	end)
	if not ok then
		warn(`[LeaderboardUi] data missing: {err}`)
	end
	local _ = Seasons
	buildSpecs()
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "OpenScreen" then
			if type(data) == "table" and data.Screen == "Leaderboards" then
				LeaderboardUi.Toggle(true)
			end
		elseif kind == "Board" then
			local spec = current
			if type(data) == "table" and spec and data.Kind == spec.Kind and data.Sub == spec.Sub then
				board = data
				LeaderboardUi.Refresh()
			end
		elseif kind == "ColiseumInfo" then
			coliseum = data
			LeaderboardUi.Refresh()
		end
	end)
end

return LeaderboardUi
