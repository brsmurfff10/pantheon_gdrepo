-- Pantheon Online: the World Bosses panel and its HUD line (server: Services/Online/WorldEventService's boss timetable).
--  * H (Keybinds "WorldBosses"): every zone's Myth bosses in Zones/Index order: the zone, its level range, the roster
--    (name, title, level; RAID marked), and the timetable: UP NOW (with JOIN), a countdown to the next boss (named), or
--    READY (due: it rises as soon as a hero is in the zone).
--  * HUD line (top left; click opens the panel): a live boss anywhere ("Plutus is up · The Outskirts · H to join"), else the next boss
--    of your own zone with its countdown.
-- Reads ReplicatedStorage attributes BossNext_<zone> (server time due), BossNextId_<zone>, BossLive_<zone> (event def
-- ids from Shared/Online/WorldEvents). JOIN sends OnlineAction BossJoin(defId); the server checks level / combat.
-- API: WorldBossUi.Start(), WorldBossUi.Toggle(open?)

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
local MapKit = require(script.Parent:WaitForChild("MapKit"))

local WorldBossUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local RED = Color3.fromRGB(255, 104, 84)
local GREEN = Color3.fromRGB(110, 230, 140)
local WIDTH, HEIGHT = 620, 560

local WorldEvents: any = nil
local ZoneIndex: any = nil

local gui: ScreenGui
local window: Frame
local list: ScrollingFrame
local hudLine: TextButton
local rows: { { Zone: string, Status: TextLabel, Join: TextButton, Card: Frame } } = {}
local open = false
local weeklyLine: TextLabel? = nil -- the intro line; the week's featured boss when there is one (ONLINE.md "Endgame loops")

local function clock(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	local h = seconds // 3600
	local m = (seconds % 3600) // 60
	local s = seconds % 60
	return if h > 0 then string.format("%d:%02d:%02d", h, m, s) else string.format("%d:%02d", m, s)
end

local function def(id: any): any?
	return if typeof(id) == "string" and id ~= "" and WorldEvents then WorldEvents.Get(id) else nil
end

local function bossName(d: any): string
	return if d and d.Boss then d.Boss.Name else (d and d.Name or "?")
end

local function zoneLevels(zoneId: string): string
	local data = MapKit.ZoneData(zoneId)
	local level = data and data.Level
	return if type(level) == "table" then `Lv {level[1]}-{level[2]}` else ""
end

-- The timetable entry of one zone: live def?, next def?, seconds until due (<= 0: ready).
local function zoneState(zoneId: string): (any?, any?, number)
	local live = def(ReplicatedStorage:GetAttribute("BossLive_" .. zoneId))
	local nextDef = def(ReplicatedStorage:GetAttribute("BossNextId_" .. zoneId))
	local at = ReplicatedStorage:GetAttribute("BossNext_" .. zoneId)
	local left = if typeof(at) == "number" then at - workspace:GetServerTimeNow() else math.huge
	return live, nextDef, left
end

local function myLevel(): number
	local level = player:GetAttribute("OnlineLevel")
	return if typeof(level) == "number" then level else 1
end

----------------------------------------------------------------------------------------------------
-- Panel
----------------------------------------------------------------------------------------------------

local function bossChip(parent: Instance, d: any, order: number)
	local raid = d.Boss and d.Boss.Raid
	local level = d.Boss and d.Boss.Level or (d.Level and d.Level[1]) or 0
	local title = d.Boss and d.Boss.Title or ""
	local danger = level > myLevel() + 4
	UiKit.Label({
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = order,
		RichText = true,
		Text = string.format(
			'%s<font color="%s"><b>%s</b></font>%s  <font color="%s">Lv %d</font>',
			if raid then '<font color="#FF6854"><b>RAID</b></font>  ' else "",
			OnlineUi.Hex(GOLD),
			OnlineUi.EscapeRich(bossName(d)),
			if title ~= "" then `<font color="#9a96b0">, {OnlineUi.EscapeRich(title)}</font>` else "",
			OnlineUi.Hex(if danger then RED else Theme.Subtext),
			level
		),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	})
end

local function build()
	gui = OnlineUi.Gui("OnlineWorldBosses", 30)
	gui.Enabled = false
	window = OnlineUi.Window({
		Name = "WorldBosses",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "WORLD BOSSES")
	weeklyLine = UiKit.Label({
		RichText = true, -- refreshPanel shows the weekly challenge here (WeeklyChallengeService's attributes)
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.new(1, -40, 0, 18),
		Text = "Every zone wakes a Myth boss on its own clock. Join while one is up; the more who fight, the better the spoils.",
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		WorldBossUi.Toggle(false)
	end)
	list = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 84),
		Size = UDim2.new(1, -28, 1, -98),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})

	for order, zoneId in (ZoneIndex and ZoneIndex.Zones or {}) do
		local bosses = WorldEvents.BossesByZone and WorldEvents.BossesByZone[zoneId]
		if not bosses or #bosses == 0 then
			continue
		end
		local card = UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.15,
			LayoutOrder = order,
			Parent = list,
		}, { UiKit.Corner(8), UiKit.Padding(10) })
		local stroke = UiKit.Stroke(OnlineUi.GoldDeep, 1)
		stroke.Transparency = 0.6
		stroke.Parent = card
		UiKit.Label({
			Size = UDim2.new(1, -120, 0, 20),
			RichText = true,
			Text = `<b>{OnlineUi.EscapeRich(MapKit.ZoneName(zoneId))}</b>  <font color="#9a96b0">{zoneLevels(zoneId)}</font>`,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
		local status = UiKit.Label({
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.new(1, -120, 0, 18),
			RichText = true,
			Text = "",
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
		local join: TextButton
		join = OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 4),
			Size = UDim2.fromOffset(104, 34),
			Text = "JOIN",
			Parent = card,
		}, true, function()
			if join:GetAttribute("Enabled") == false then
				return
			end
			local live = zoneState(zoneId)
			if live then
				OnlineClient.Send("BossJoin", live.Id)
				WorldBossUi.Toggle(false)
			end
		end)
		local roster = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, 46),
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Parent = card,
		}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }) })
		for i, id in bosses do
			local d = WorldEvents.Get(id)
			if d then
				bossChip(roster, d, i)
			end
		end
		table.insert(rows, { Zone = zoneId, Status = status, Join = join, Card = card })
	end
end

local function refreshPanel()
	-- endgame: the weekly challenge (featured boss, its modifiers; first kill this week pays a bonus chest, U for more)
	local weeklyName = ReplicatedStorage:GetAttribute("WeeklyBossName")
	if weeklyLine and typeof(weeklyName) == "string" then
		local mods = ReplicatedStorage:GetAttribute("WeeklyMods")
		weeklyLine.Text = `<font color="{OnlineUi.Hex(RED)}"><b>★ WEEKLY: {OnlineUi.EscapeRich(weeklyName)}</b></font>{if typeof(mods) == "string" and mods ~= "" then ` ({OnlineUi.EscapeRich((string.gsub(mods, ",", ", ")))})` else ""} · first kill this week: a bonus chest`
	end
	for _, row in rows do
		local live, nextDef, left = zoneState(row.Zone)
		if live then
			row.Status.Text = `<font color="{OnlineUi.Hex(RED)}"><b>{OnlineUi.EscapeRich(bossName(live))} IS UP</b></font>  <font color="#9a96b0">join before it falls</font>`
			OnlineUi.SetEnabled(row.Join, true, RED)
			row.Join.Text = "JOIN"
		elseif nextDef and left <= 0 then
			row.Status.Text = `<font color="{OnlineUi.Hex(GREEN)}"><b>{OnlineUi.EscapeRich(bossName(nextDef))} is ready</b></font>  <font color="#9a96b0">rises when a hero is in the zone</font>`
			OnlineUi.SetEnabled(row.Join, false)
			row.Join.Text = "READY"
		elseif nextDef and left < math.huge then
			row.Status.Text = `Next: <font color="{OnlineUi.Hex(GOLD)}"><b>{OnlineUi.EscapeRich(bossName(nextDef))}</b></font> in <b>{clock(left)}</b>`
			OnlineUi.SetEnabled(row.Join, false)
			row.Join.Text = clock(left)
		else
			row.Status.Text = '<font color="#9a96b0">Waiting for the world to wake...</font>'
			OnlineUi.SetEnabled(row.Join, false)
			row.Join.Text = "—"
		end
	end
end

function WorldBossUi.Toggle(want: boolean?)
	if not gui then
		return
	end
	if want == nil then
		want = not open
	end
	open = want == true
	gui.Enabled = open
	if open then
		refreshPanel()
		OnlineUi.Sound("ui_click")
	end
end

----------------------------------------------------------------------------------------------------
-- HUD line
----------------------------------------------------------------------------------------------------

local function buildHud()
	local hud = OnlineUi.Gui("OnlineBossLine", 6)
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	hudLine = UiKit.Create("TextButton", {
		Name = "BossLine",
		-- top left, clear of the Roblox buttons above and the party frames (mid-left) below
		Position = if touch then UDim2.fromOffset(16, 70) else UDim2.fromOffset(16, 64),
		Size = UDim2.fromOffset(250, 24),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		RichText = true,
		Font = Enum.Font.GothamMedium,
		Text = "",
		TextSize = 13,
		TextColor3 = Theme.Text,
		Visible = false,
		Parent = hud,
	}, { UiKit.Corner(6), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })
	OnlineUi.Plate(hudLine, OnlineUi.GoldDeep) -- an engraved chip (bevel, rim, top light)
	hudLine.Activated:Connect(function()
		WorldBossUi.Toggle(true)
	end)
end

local function keyName(): string
	local ok, key = pcall(Keybinds.Get, player, "WorldBosses")
	if ok and typeof(key) == "EnumItem" then
		return key.Name
	end
	return "H"
end

local function refreshHud()
	if not hudLine then
		return
	end
	if not OnlineClient.InWorld() then
		hudLine.Visible = false
		return
	end
	-- a live boss anywhere beats the local countdown
	for _, zoneId in (ZoneIndex and ZoneIndex.Zones or {}) do
		local live = zoneState(zoneId)
		if live then
			hudLine.Text = `<font color="{OnlineUi.Hex(RED)}"><b>{OnlineUi.EscapeRich(bossName(live))} is up</b></font> · {OnlineUi.EscapeRich(MapKit.ZoneName(zoneId))} · <b>{keyName()}</b> to join`
			hudLine.Visible = true
			return
		end
	end
	local zoneId = player:GetAttribute("OnlineZone")
	if typeof(zoneId) == "string" then
		local _, nextDef, left = zoneState(zoneId)
		if nextDef and left < math.huge then
			hudLine.Text = if left <= 0
				then `<font color="{OnlineUi.Hex(GREEN)}">{OnlineUi.EscapeRich(bossName(nextDef))} is stirring...</font>`
				else `Next boss: <font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(bossName(nextDef))}</font> in <b>{clock(left)}</b>`
			hudLine.Visible = true
			return
		end
	end
	hudLine.Visible = false
end

function WorldBossUi.Start()
	local okE, events = pcall(require, Online:WaitForChild("WorldEvents"))
	local okZ, index = pcall(require, Online:WaitForChild("Zones"):WaitForChild("Index"))
	if not (okE and okZ) then
		warn("[WorldBossUi] data missing")
		return
	end
	WorldEvents, ZoneIndex = events, index
	build()
	buildHud()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("WorldBosses", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			WorldBossUi.Toggle()
		end
	end)
	OnlineClient.Changed:Connect(function(kind: string, value: any)
		if kind == "InWorld" and value ~= true then
			WorldBossUi.Toggle(false)
		end
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < 0.5 then
			return
		end
		acc = 0
		refreshHud()
		if open then
			refreshPanel()
		end
	end)
end

return WorldBossUi
