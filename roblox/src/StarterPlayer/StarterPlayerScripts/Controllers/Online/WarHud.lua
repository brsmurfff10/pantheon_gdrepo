-- Pantheon Online Faction War HUD (roblox/ONLINE.md "The Sundered Fields", project 5): everything drawn while you stand
-- in the warzone (player attribute OnlineZone == "Sundered"). The server is WarService.
--  * The war bar (top centre): ★ CONCORD score, the five shrines as a strip of diamonds in their owner's colour (each
--    with a progress underline and a pulse while contested), PACT score ▼; under it the week's score across every
--    server as a split gold / violet bar, the time left in the week, and the Titan's state (waking in m:ss / health).
--  * Your streak and the bounty on your head (a chip under the bar), War Marks / Honour popups ("WarGain").
--  * The capture ring (centre bottom) while you stand in a shrine's ring: 24 segments lit by the progress toward your
--    banner, "CAPTURING", "CONTESTED", "HELD" and the shrine's blessing.
--  * The kill feed (right): kills, captures, neutralized shrines, streaks, bounties, the Titan (setting WarKillFeed).
--  * The respawn countdown ("WarRespawn") over the screen while you are down.
--  * The scoreboard: hold ' (Keybinds "WarScoreboard"): both banners' heroes and soldiers with K / D / A, captures,
--    streaks, bounties and Marks ("WarBoard").
--  * Map markers: the shrines (MapKit ShrineConcord / ShrinePact / Shrine) and the Titan on the minimap and the map
--    (MapKit.SetExtraMarkers("War")).
--  * Soldier plates: the AI soldiers (tag "WarSoldier") get their banner's glyph and name over their heads (setting
--    WarSoldierPlates).
-- Reads OnlineEvent "WarState", "WarBoard", "WarFeed", "WarRespawn", "WarGain", "WarEnter". Sends "WarBoard".
--   WarHud.Start()

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Factions = require(OnlineShared:WaitForChild("Factions"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local WarHud = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local INK = OnlineUi.Ink
local DIM = Color3.fromRGB(160, 150, 140)
local RED = Color3.fromRGB(255, 96, 80)
local NEUTRAL = Color3.fromRGB(226, 220, 204)
local CONCORD = Factions.Get("Concord")
local PACT = Factions.Get("Pact")
local ZONE_ID = Factions.ZoneId
local FEED_MAX = 6
local FEED_LIFE = 7
local RING_SEGMENTS = 24

local gui: ScreenGui
local root: Frame
local bar: Frame
local scoreLabels: { [string]: TextLabel } = {}
local shrineChips: { [string]: { Frame: Frame, Glyph: TextLabel, Fill: Frame, Name: TextLabel } } = {}
local weekFill: Frame
local weekText: TextLabel
local titanText: TextLabel
local streakChip: Frame
local streakText: TextLabel
local feed: Frame
local ring: Frame
local ringSegments: { Frame } = {}
local ringTitle: TextLabel
local ringState: TextLabel
local ringBlessing: TextLabel
local respawnFrame: Frame
local respawnText: TextLabel
local board: Frame
local boardBody: Frame
local popups: Frame
local state: any = nil
local respawnAt: number? = nil
local respawnCamp = ""
local boardOpen = false
local soldierPlates: { [Model]: BillboardGui } = {}
local feedOrder = 0
local started = false

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function inZone(): boolean
	return player:GetAttribute("InWorld") == true and player:GetAttribute("OnlineZone") == ZONE_ID
end

local function setting(key: string): any
	local module = script.Parent.Parent:FindFirstChild("GraphicsSettings")
	if module then
		local ok, settings = pcall(require, module)
		if ok and type(settings) == "table" and type(settings.Get) == "function" then
			return settings.Get(key)
		end
	end
	return nil
end

local function factionColor(faction: any): Color3
	return Factions.Color(faction)
end

local function myFaction(): string?
	local f = player:GetAttribute("Faction")
	return if Factions.IsValid(f) then f else nil
end

local function clock(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function weekLeft(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	local d = seconds // 86400
	local h = (seconds % 86400) // 3600
	if d > 0 then
		return `{d}d {h}h`
	end
	return `{h}h {(seconds % 3600) // 60}m`
end

local function rich(text: string, color: Color3): string
	return `<font color="#{color:ToHex()}">{OnlineUi.EscapeRich(text)}</font>`
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function buildBar()
	bar = UiKit.Create("Frame", {
		Name = "WarBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(660, 86),
		BackgroundColor3 = Color3.fromRGB(22, 17, 20),
		BackgroundTransparency = 0.12,
		Parent = root,
	}, { UiKit.Corner(10) })
	OnlineUi.Plate(bar, OnlineUi.GoldDeep)
	-- the two banners' scores
	for _, def in { CONCORD, PACT } do
		local left = def.Id == "Concord"
		local holder = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(if left then 0 else 1, 0),
			Position = UDim2.new(if left then 0 else 1, if left then 10 else -10, 0, 8),
			Size = UDim2.fromOffset(120, 44),
			BackgroundColor3 = def.Dark,
			Parent = bar,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(def.Color, 1.4)
		stroke.Parent = holder
		UiKit.Label({
			Position = UDim2.fromOffset(0, 2),
			Size = UDim2.new(1, 0, 0, 14),
			Text = if left then "★ CONCORD" else "PACT ▼",
			TextSize = 11,
			Font = Enum.Font.GothamBlack,
			TextColor3 = def.Color,
			Parent = holder,
		})
		scoreLabels[def.Id] = UiKit.Label({
			Position = UDim2.fromOffset(0, 16),
			Size = UDim2.new(1, 0, 0, 26),
			Text = "0",
			TextSize = 22,
			Font = Enum.Font.GothamBlack,
			TextColor3 = Color3.new(1, 1, 1),
			Parent = holder,
		})
	end
	-- the shrine strip
	local strip = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(380, 50),
		BackgroundTransparency = 1,
		Parent = bar,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for i, def in Factions.Shrines do
		local chip = UiKit.Create("Frame", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(68, 50),
			BackgroundTransparency = 1,
			Parent = strip,
		})
		local diamond = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 4),
			Size = UDim2.fromOffset(24, 24),
			Rotation = 45,
			BackgroundColor3 = Color3.fromRGB(40, 36, 34),
			Parent = chip,
		}, { UiKit.Corner(3) })
		local dstroke = UiKit.Stroke(NEUTRAL, 1.5)
		dstroke.Parent = diamond
		local glyph = UiKit.Label({
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 4),
			Size = UDim2.fromOffset(24, 24),
			Text = def.Glyph,
			TextSize = 13,
			Font = Enum.Font.GothamBlack,
			TextColor3 = NEUTRAL,
			Parent = chip,
		})
		local name = UiKit.Label({
			Position = UDim2.fromOffset(0, 32),
			Size = UDim2.new(1, 0, 0, 11),
			Text = def.Short,
			TextSize = 9,
			Font = Enum.Font.GothamBold,
			TextColor3 = DIM,
			Parent = chip,
		})
		local track = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 45),
			Size = UDim2.fromOffset(52, 3),
			BackgroundColor3 = Color3.fromRGB(50, 44, 44),
			BorderSizePixel = 0,
			Parent = chip,
		})
		local fill = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0),
			Size = UDim2.fromScale(0, 1),
			BackgroundColor3 = NEUTRAL,
			BorderSizePixel = 0,
			Parent = track,
		})
		shrineChips[def.Id] = { Frame = diamond, Glyph = glyph, Fill = fill, Name = name }
	end
	-- the week's score across every server
	local track = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(10, 56),
		Size = UDim2.new(1, -20, 0, 8),
		BackgroundColor3 = PACT.Color,
		Parent = bar,
	}, { UiKit.Corner(4) })
	weekFill = UiKit.Create("Frame", { Size = UDim2.fromScale(0.5, 1), BackgroundColor3 = CONCORD.Color, Parent = track }, { UiKit.Corner(4) })
	weekText = UiKit.Label({
		Position = UDim2.fromOffset(10, 66),
		Size = UDim2.new(0.5, -10, 0, 16),
		Text = "",
		TextSize = 11,
		Font = Enum.Font.GothamBold,
		TextColor3 = DIM,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = bar,
	})
	titanText = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 66),
		Size = UDim2.new(0.5, -10, 0, 16),
		Text = "",
		TextSize = 11,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.fromRGB(255, 150, 120),
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = bar,
	})
	-- streak and bounty
	streakChip = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 102),
		Size = UDim2.fromOffset(300, 26),
		BackgroundColor3 = Color3.fromRGB(60, 18, 14),
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = root,
	}, { UiKit.Corner(13) })
	local sstroke = UiKit.Stroke(RED, 1.4)
	sstroke.Parent = streakChip
	streakText = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		RichText = true,
		TextSize = 13,
		Font = Enum.Font.GothamBlack,
		TextColor3 = Color3.new(1, 1, 1),
		Parent = streakChip,
	})
end

local function buildRing()
	ring = UiKit.Create("Frame", {
		Name = "CaptureRing",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -142),
		Size = UDim2.fromOffset(260, 130),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = root,
	})
	local disc = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.fromOffset(84, 84),
		BackgroundColor3 = Color3.fromRGB(20, 16, 18),
		BackgroundTransparency = 0.2,
		Parent = ring,
	}, { UiKit.Corner(42) })
	for i = 1, RING_SEGMENTS do
		local a = (i - 1) / RING_SEGMENTS * math.pi * 2
		local seg = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, math.sin(a) * 36, 0.5, -math.cos(a) * 36),
			Size = UDim2.fromOffset(5, 11),
			Rotation = math.deg(a),
			BackgroundColor3 = Color3.fromRGB(70, 62, 60),
			BorderSizePixel = 0,
			Parent = disc,
		}, { UiKit.Corner(2) })
		table.insert(ringSegments, seg)
	end
	ringTitle = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(60, 30),
		Text = "◆",
		TextSize = 24,
		Font = Enum.Font.GothamBlack,
		TextColor3 = NEUTRAL,
		Parent = disc,
	})
	ringState = UiKit.Label({
		Position = UDim2.fromOffset(0, 88),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		TextSize = 15,
		Font = Enum.Font.GothamBlack,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.4,
		Parent = ring,
	})
	ringBlessing = UiKit.Label({
		Position = UDim2.fromOffset(0, 108),
		Size = UDim2.new(1, 0, 0, 16),
		Text = "",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = DIM,
		TextStrokeTransparency = 0.5,
		Parent = ring,
	})
end

local function buildFeed()
	feed = UiKit.Create("Frame", {
		Name = "KillFeed",
		Position = UDim2.fromOffset(16, 236),
		Size = UDim2.fromOffset(420, 200),
		BackgroundTransparency = 1,
		Parent = root,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Left }) })
	popups = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(400, 200),
		BackgroundTransparency = 1,
		Parent = root,
	})
end

local function buildRespawn()
	respawnFrame = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.4),
		Size = UDim2.fromOffset(560, 90),
		BackgroundColor3 = Color3.fromRGB(16, 12, 14),
		BackgroundTransparency = 0.25,
		Visible = false,
		Parent = root,
	}, { UiKit.Corner(12) })
	OnlineUi.Plate(respawnFrame, RED)
	UiKit.Label({
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, 26),
		Text = "YOU HAVE FALLEN",
		TextSize = 22,
		Font = Enum.Font.GothamBlack,
		TextColor3 = RED,
		Parent = respawnFrame,
	})
	respawnText = UiKit.Label({
		Position = UDim2.fromOffset(0, 44),
		Size = UDim2.new(1, 0, 0, 30),
		Text = "",
		TextSize = 17,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		Parent = respawnFrame,
	})
end

local function buildBoard()
	board = OnlineUi.Window({
		Name = "WarScoreboard",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromOffset(940, 540),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(board, 820)
	OnlineUi.Title(board, "THE SUNDERED FIELDS")
	boardBody = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 60),
		Size = UDim2.new(1, -40, 1, -76),
		BackgroundTransparency = 1,
		Parent = board,
	})
end

----------------------------------------------------------------------------------------------------
-- Update
----------------------------------------------------------------------------------------------------

local function refreshBar()
	if not state then
		return
	end
	local score = state.Score or {}
	scoreLabels.Concord.Text = OnlineUi.Commas(score.Concord or 0)
	scoreLabels.Pact.Text = OnlineUi.Commas(score.Pact or 0)
	local t = os.clock()
	for _, s in state.Shrines or {} do
		local chip = shrineChips[s.Id]
		if chip then
			local color = if s.Owner then factionColor(s.Owner) else NEUTRAL
			local pulse = if s.Contested then (math.sin(t * 8) + 1) / 2 else 0
			chip.Frame.BackgroundColor3 = if s.Owner then factionColor(s.Owner):Lerp(Color3.new(0, 0, 0), 0.55) else Color3.fromRGB(40, 36, 34)
			chip.Frame.BackgroundColor3 = chip.Frame.BackgroundColor3:Lerp(RED, pulse * 0.6)
			local stroke = chip.Frame:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Color = color
			end
			chip.Glyph.TextColor3 = color
			chip.Name.TextColor3 = if s.Owner then color else DIM
			local p = tonumber(s.Progress) or 0
			chip.Fill.Size = UDim2.fromScale(math.abs(p), 1)
			chip.Fill.BackgroundColor3 = if p > 0 then CONCORD.Color elseif p < 0 then PACT.Color else NEUTRAL
		end
	end
	local global = state.Global or {}
	local c, p = tonumber(global.Concord) or 0, tonumber(global.Pact) or 0
	weekFill.Size = UDim2.fromScale(if c + p > 0 then c / (c + p) else 0.5, 1)
	local endsAt = tonumber(state.WeekEndsAt)
	weekText.Text = `WEEK'S WAR  ★ {OnlineUi.Commas(c)} : {OnlineUi.Commas(p)} ▼` .. (if endsAt then `  ·  {weekLeft(endsAt - os.time())}` else "")
	local titan = state.Titan or {}
	if titan.Alive then
		titanText.Text = `⚔ {string.upper(Factions.War.TitanName)}  {math.floor((tonumber(titan.Health) or 0) * 100)}%`
	elseif tonumber(titan.At) then
		titanText.Text = `TITAN WAKES IN {clock((titan.At :: number) - workspace:GetServerTimeNow())}`
	else
		titanText.Text = ""
	end
	local me = state.Me or {}
	local streak = tonumber(me.Streak) or 0
	local bounty = tonumber(me.Bounty) or 0
	streakChip.Visible = streak >= 2 or bounty > 0
	if streakChip.Visible then
		streakText.Text = `STREAK {streak}` .. (if bounty > 0 then `   ·   {rich(`BOUNTY ON YOUR HEAD: {bounty}`, Color3.fromRGB(255, 200, 120))}` else "")
	end
end

local function refreshRing()
	if not state or not inZone() then
		ring.Visible = false
		return
	end
	local character = player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		ring.Visible = false
		return
	end
	local near: any = nil
	for _, s in state.Shrines or {} do
		if typeof(s.Position) == "Vector3" then
			local d = hrp.Position - s.Position
			if Vector2.new(d.X, d.Z).Magnitude <= Factions.War.ShrineRadius then
				near = s
				break
			end
		end
	end
	ring.Visible = near ~= nil
	if not near then
		return
	end
	local def = Factions.Shrine(near.Id)
	local mine = myFaction()
	local p = tonumber(near.Progress) or 0
	local toward = if p >= 0 then "Concord" else "Pact"
	local lit = math.floor(math.abs(p) * RING_SEGMENTS + 0.5)
	local color = if p == 0 then NEUTRAL else factionColor(toward)
	for i, seg in ringSegments do
		seg.BackgroundColor3 = if i <= lit then color else Color3.fromRGB(70, 62, 60)
	end
	ringTitle.Text = def and def.Glyph or "◆"
	ringTitle.TextColor3 = if near.Owner then factionColor(near.Owner) else NEUTRAL
	local text, textColor = "", Color3.new(1, 1, 1)
	if near.Contested then
		text, textColor = "CONTESTED", RED
	elseif near.Owner == mine then
		text, textColor = (if math.abs(p) < 1 then "RESTORING " else "HELD: ") .. string.upper(def and def.Name or near.Id), factionColor(mine)
	elseif (mine == "Concord" and p > 0) or (mine == "Pact" and p < 0) or (near.Owner == nil and mine ~= nil) then
		text, textColor = `CAPTURING {string.upper(def and def.Name or near.Id)}  {math.floor(math.abs(p) * 100)}%`, factionColor(mine)
	else
		text, textColor = `NEUTRALIZING  {math.floor((1 - math.abs(p)) * 100)}%`, factionColor(mine)
	end
	ringState.Text = text
	ringState.TextColor3 = textColor
	ringBlessing.Text = if def then `Blessing: {def.Blessing.Text}` else ""
end

local function refreshRespawn()
	if not respawnAt then
		respawnFrame.Visible = false
		return
	end
	local left = respawnAt - workspace:GetServerTimeNow()
	if left <= 0 then
		respawnAt = nil
		respawnFrame.Visible = false
		return
	end
	respawnFrame.Visible = true
	respawnText.Text = `You rise at {respawnCamp} in {math.max(math.ceil(left), 0)}`
end

local function refreshMarkers()
	local ok, MapKit = pcall(require, script.Parent:WaitForChild("MapKit"))
	if not ok or type(MapKit) ~= "table" or type(MapKit.SetExtraMarkers) ~= "function" then
		return
	end
	if not state or not inZone() then
		MapKit.SetExtraMarkers("War", nil)
		return
	end
	local list = {}
	for _, s in state.Shrines or {} do
		local def = Factions.Shrine(s.Id)
		if def and typeof(s.Position) == "Vector3" then
			table.insert(list, {
				ZoneId = ZONE_ID,
				Position = s.Position,
				Kind = if s.Owner == "Concord" then "ShrineConcord" elseif s.Owner == "Pact" then "ShrinePact" else "Shrine",
				Label = def.Name,
				Description = `{if s.Owner then Factions.Get(s.Owner).Short .. " holds it" else "Unclaimed"}. {def.Blessing.Text}.`,
				Radius = Factions.War.ShrineRadius,
			})
		end
	end
	local titan = state.Titan or {}
	if typeof(titan.Position) == "Vector3" then
		table.insert(list, {
			ZoneId = ZONE_ID,
			Position = titan.Position,
			Kind = "Titan",
			Label = Factions.War.TitanName,
			Description = if titan.Alive then "Awake: the banner that deals it the most damage wins." else "The Titan's Grave: it wakes again soon.",
		})
	end
	MapKit.SetExtraMarkers("War", list)
end

----------------------------------------------------------------------------------------------------
-- Feed, popups, scoreboard
----------------------------------------------------------------------------------------------------

local function nameText(name: any, faction: any, bot: any): string
	local text = tostring(name or "?")
	if not Factions.IsValid(faction) then
		return rich(text, Color3.fromRGB(255, 150, 120))
	end
	return rich((Factions.Get(faction).Glyph) .. " " .. text, factionColor(faction)) .. (if bot then "" else "")
end

local function pushFeed(text: string, accent: Color3?)
	if setting("WarKillFeed") == false then
		return
	end
	feedOrder += 1
	local row = UiKit.Create("Frame", {
		LayoutOrder = feedOrder,
		Size = UDim2.fromOffset(0, 24),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(16, 12, 14),
		BackgroundTransparency = 0.25,
		Parent = feed,
	}, { UiKit.Corner(6), UiKit.Padding(4) })
	if accent then
		local stroke = UiKit.Stroke(accent, 1)
		stroke.Transparency = 0.4
		stroke.Parent = row
	end
	UiKit.Label({
		Size = UDim2.fromOffset(0, 16),
		AutomaticSize = Enum.AutomaticSize.X,
		Text = text,
		RichText = true,
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = Theme.Text,
		Parent = row,
	})
	local rows = {}
	for _, child in feed:GetChildren() do
		if child:IsA("Frame") then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	while #rows > FEED_MAX do
		table.remove(rows, 1):Destroy()
	end
	task.delay(FEED_LIFE, function()
		if row.Parent then
			row:Destroy()
		end
	end)
end

local function onFeed(data: any)
	local kind = data.Kind
	if kind == "Kill" then
		if data.Killer then
			local text = `{nameText(data.Killer, data.KillerFaction, data.KillerBot)}  ⚔  {nameText(data.Victim, data.VictimFaction, data.VictimBot)}`
			if tonumber(data.Streak) and data.Streak >= 3 then
				text ..= `  {rich(`x{data.Streak}`, GOLD)}`
			end
			if tonumber(data.Ended) then
				text ..= `  {rich(`(ended a {data.Ended}-streak)`, DIM)}`
			end
			pushFeed(text, factionColor(data.KillerFaction))
		else
			pushFeed(`{nameText(data.Victim, data.VictimFaction, data.VictimBot)} has fallen`, DIM)
		end
	elseif kind == "Capture" then
		local def = Factions.Get(data.Faction)
		pushFeed(`{rich((def and def.Short or "?") .. " captured", factionColor(data.Faction))} {rich(data.ShrineName or "", GOLD)}` .. (if data.By then rich(`  ({data.By})`, DIM) else ""), factionColor(data.Faction))
		OnlineUi.Sound(if data.Faction == myFaction() then "ui_levelup" else "ui_error")
	elseif kind == "Neutral" then
		pushFeed(`{rich(data.ShrineName or "", GOLD)} {rich("is lost to the " .. (Factions.Get(data.Faction) and Factions.Get(data.Faction).Short or "?"), DIM)}`, NEUTRAL)
	elseif kind == "Streak" then
		pushFeed(`{nameText(data.Killer, data.KillerFaction, false)} {rich(`is on a {data.Streak}-kill streak! Bounty: {data.Bounty}`, Color3.fromRGB(255, 200, 120))}`, RED)
	elseif kind == "Bounty" then
		pushFeed(`{nameText(data.Killer, data.KillerFaction, false)} {rich(`claimed the bounty on`, Color3.fromRGB(255, 200, 120))} {nameText(data.Victim, data.VictimFaction, false)} {rich(`(+{data.Bounty})`, GOLD)}`, GOLD)
	elseif kind == "Titan" then
		if data.Phase == "Wake" then
			pushFeed(rich(`⚔ {data.Name} breaks his chains at the Titan's Grave!`, Color3.fromRGB(255, 150, 120)), RED)
		else
			local def = Factions.Get(data.Faction)
			pushFeed(rich(`⚔ {data.Name} falls.`, Color3.fromRGB(255, 150, 120)) .. " " .. (if def then rich(`The {def.Short} claims the Titan.`, def.Color) else ""), GOLD)
		end
	elseif kind == "Week" then
		local def = Factions.Get(data.Winner)
		pushFeed(if def then rich(`{def.Name} wins the week's war!`, def.Color) else rich("The week's war ends in a draw.", GOLD), GOLD)
	end
end

local function popup(data: any)
	local marks = tonumber(data.Marks) or 0
	local honor = tonumber(data.Honor) or 0
	if marks <= 0 and honor <= 0 then
		return
	end
	local parts = {}
	if marks > 0 then
		table.insert(parts, rich(`+{marks} WAR MARKS`, Color3.fromRGB(255, 150, 120)))
	end
	if honor > 0 then
		table.insert(parts, rich(`+{honor} HONOUR`, GOLD))
	end
	local label = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, math.random(-40, 40), 0.6, 0),
		Size = UDim2.fromOffset(400, 40),
		Text = table.concat(parts, "  ·  ") .. (if type(data.Text) == "string" then "\n" .. rich(data.Text, Color3.fromRGB(230, 220, 210)) else ""),
		RichText = true,
		TextSize = 16,
		Font = Enum.Font.GothamBlack,
		TextStrokeTransparency = 0.3,
		TextColor3 = Color3.new(1, 1, 1),
		Parent = popups,
	})
	TweenService:Create(label, TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = label.Position - UDim2.fromOffset(0, 70) }):Play()
	task.delay(1.1, function()
		TweenService:Create(label, TweenInfo.new(0.5), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.wait(0.6)
		label:Destroy()
	end)
end

local function enterBanner(faction: any)
	local def = Factions.Get(faction)
	local holder = UiKit.Create("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.66),
		Size = UDim2.fromOffset(700, 110),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		Parent = root,
	})
	local title = UiKit.Label({ Size = UDim2.new(1, 0, 0, 50), Text = "THE SUNDERED FIELDS", TextSize = 40, Font = Enum.Font.GothamBlack, TextColor3 = GOLD, TextStrokeTransparency = 0.4, Parent = holder })
	OnlineUi.Ornament.GoldText(title)
	UiKit.Label({ Position = UDim2.fromOffset(0, 54), Size = UDim2.new(1, 0, 0, 24), Text = if def then `Fight for {def.Name}. The other banner can kill you here.` else "", TextSize = 17, Font = Enum.Font.GothamBold, TextColor3 = if def then def.Color else Theme.Text, TextStrokeTransparency = 0.4, Parent = holder })
	UiKit.Label({ Position = UDim2.fromOffset(0, 82), Size = UDim2.new(1, 0, 0, 20), Text = `Hold the shrines  ·  hold ' for the scoreboard  ·  every hero fights at level {Factions.War.NormalLevel}`, TextSize = 13, Font = Enum.Font.GothamMedium, TextColor3 = DIM, TextStrokeTransparency = 0.5, Parent = holder })
	TweenService:Create(holder, TweenInfo.new(0.6), { GroupTransparency = 0 }):Play()
	task.delay(4.5, function()
		TweenService:Create(holder, TweenInfo.new(0.8), { GroupTransparency = 1 }):Play()
		task.wait(0.9)
		holder:Destroy()
	end)
end

local function fillBoard(data: any)
	for _, child in boardBody:GetChildren() do
		child:Destroy()
	end
	local columns = { { "Concord", 0 }, { "Pact", 0.5 } }
	for _, column in columns do
		local faction, x = column[1], column[2]
		local def = Factions.Get(faction)
		local frame = UiKit.Create("Frame", {
			Position = UDim2.new(x, if x == 0 then 0 else 8, 0, 0),
			Size = UDim2.new(0.5, -8, 1, 0),
			BackgroundColor3 = def.Dark,
			BackgroundTransparency = 0.2,
			Parent = boardBody,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(def.Color, 1.2)
		stroke.Parent = frame
		local score = (data.Score or {})[faction] or 0
		UiKit.Label({ Position = UDim2.fromOffset(12, 6), Size = UDim2.new(1, -24, 0, 24), Text = `{def.Glyph} {string.upper(def.Name)}`, TextSize = 15, Font = Enum.Font.GothamBlack, TextColor3 = def.Color, TextXAlignment = Enum.TextXAlignment.Left, Parent = frame })
		UiKit.Label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 6), Size = UDim2.fromOffset(100, 24), Text = OnlineUi.Commas(score), TextSize = 18, Font = Enum.Font.GothamBlack, TextColor3 = Color3.new(1, 1, 1), TextXAlignment = Enum.TextXAlignment.Right, Parent = frame })
		local header = UiKit.Create("Frame", { Position = UDim2.fromOffset(10, 34), Size = UDim2.new(1, -20, 0, 18), BackgroundTransparency = 1, Parent = frame })
		local cols = { { "NAME", 0, 0.42 }, { "K", 0.42, 0.08 }, { "D", 0.5, 0.08 }, { "A", 0.58, 0.08 }, { "CAP", 0.66, 0.1 }, { "STREAK", 0.76, 0.12 }, { "MARKS", 0.88, 0.12 } }
		for _, c in cols do
			UiKit.Label({ Position = UDim2.fromScale(c[2], 0), Size = UDim2.fromScale(c[3], 1), Text = c[1], TextSize = 10, Font = Enum.Font.GothamBlack, TextColor3 = DIM, TextXAlignment = if c[1] == "NAME" then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center, Parent = header })
		end
		local list = UiKit.Create("ScrollingFrame", {
			Position = UDim2.fromOffset(10, 54),
			Size = UDim2.new(1, -20, 1, -62),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 4,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.new(),
			Parent = frame,
		}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }) })
		local order = 0
		for _, row in data.Rows or {} do
			if row.Faction ~= faction then
				continue
			end
			order += 1
			local line = UiKit.Create("Frame", {
				LayoutOrder = order,
				Size = UDim2.new(1, -6, 0, 22),
				BackgroundColor3 = if row.Me then def.Color else Color3.fromRGB(0, 0, 0),
				BackgroundTransparency = if row.Me then 0.7 else 0.75,
				Parent = list,
			}, { UiKit.Corner(4) })
			local name = (if row.Bot then (if row.Guard then "◇ " else "· ") else "◆ ") .. tostring(row.Name) .. (if row.Bot then "" else `  ({row.Level})`)
			local values = { name, row.Kills, row.Deaths, row.Assists, row.Captures, (if (row.Bounty or 0) > 0 then `{row.Streak} ●{row.Bounty}` else tostring(row.Streak or 0)), row.Marks }
			for i, c in cols do
				UiKit.Label({
					Position = UDim2.new(c[2], if i == 1 then 4 else 0, 0, 0),
					Size = UDim2.fromScale(c[3], 1),
					Text = tostring(values[i] or 0),
					TextSize = if i == 1 then 13 else 13,
					Font = if row.Bot then Enum.Font.GothamMedium else Enum.Font.GothamBold,
					TextColor3 = if row.Bot then Color3.fromRGB(200, 192, 184) elseif (i == 6 and (row.Bounty or 0) > 0) then Color3.fromRGB(255, 200, 120) else Color3.new(1, 1, 1),
					TextXAlignment = if i == 1 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
					TextTruncate = Enum.TextTruncate.AtEnd,
					Parent = line,
				})
			end
		end
	end
end

local function setBoard(open: boolean)
	boardOpen = open and inZone()
	board.Visible = boardOpen
	if boardOpen then
		OnlineClient.Send("WarBoard")
		local last = OnlineClient.Get("WarBoard")
		if type(last) == "table" then
			fillBoard(last)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Soldier plates
----------------------------------------------------------------------------------------------------

local function plateFor(model: Model)
	if soldierPlates[model] then
		return
	end
	local head = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
	if not head or not head:IsA("BasePart") then
		return
	end
	local faction = model:GetAttribute("WarFaction")
	local def = Factions.Get(faction)
	if not def then
		return
	end
	local billboard = UiKit.Create("BillboardGui", {
		Name = "WarSoldierPlate",
		Adornee = head,
		Size = UDim2.fromOffset(200, 24),
		StudsOffsetWorldSpace = Vector3.new(0, 3.4, 0),
		AlwaysOnTop = false,
		MaxDistance = 140,
		LightInfluence = 0,
		ResetOnSpawn = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local enemy = myFaction() ~= nil and myFaction() ~= faction
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = `{def.Glyph} {OnlineUi.EscapeRich(tostring(model:GetAttribute("WarName") or model.Name))}`,
		TextSize = 14,
		Font = Enum.Font.GothamBlack,
		TextColor3 = if enemy then def.Color:Lerp(RED, 0.35) else def.Color,
		TextStrokeTransparency = 0.25,
		TextStrokeColor3 = Color3.fromRGB(8, 6, 14),
		Parent = billboard,
	})
	soldierPlates[model] = billboard
end

local function syncPlates()
	local show = inZone() and setting("WarSoldierPlates") ~= false
	for model, billboard in soldierPlates do
		if not model.Parent or not show or (tonumber(model:GetAttribute("Health")) or 1) <= 0 then
			billboard:Destroy()
			soldierPlates[model] = nil
		end
	end
	if show then
		for _, model in CollectionService:GetTagged("WarSoldier") do
			if model:IsA("Model") and model.Parent and (tonumber(model:GetAttribute("Health")) or 1) > 0 then
				plateFor(model)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

local function applyVisibility()
	local here = inZone()
	root.Visible = here
	if not here then
		setBoard(false)
		ring.Visible = false
		respawnAt = nil
	end
	refreshMarkers()
	syncPlates()
end

function WarHud.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineWarHud", 9)
	root = UiKit.Create("Frame", {
		Name = "Root",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	})
	buildBar()
	buildRing()
	buildFeed()
	buildRespawn()
	buildBoard()
	OnlineUi.PassThrough(root)

	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "WarState" and type(data) == "table" then
			state = data
			refreshBar()
			refreshMarkers()
		elseif kind == "WarBoard" and type(data) == "table" then
			if boardOpen then
				fillBoard(data)
			end
		elseif kind == "WarFeed" and type(data) == "table" then
			onFeed(data)
		elseif kind == "WarRespawn" and type(data) == "table" and tonumber(data.At) then
			respawnAt = tonumber(data.At)
			respawnCamp = tostring(data.Camp or "your camp")
		elseif kind == "WarGain" and type(data) == "table" then
			popup(data)
		elseif kind == "WarEnter" and type(data) == "table" then
			task.delay(3, enterBanner, data.Faction) -- after the travel fade and the region title
		end
	end)
	for _, attribute in { "OnlineZone", "InWorld", "Faction" } do
		player:GetAttributeChangedSignal(attribute):Connect(applyVisibility)
	end
	applyVisibility()

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("WarScoreboard", input.KeyCode) and inZone() and OnlineUi.KeysAllowed(input, gameProcessed) then
			setBoard(true)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if boardOpen and Keybinds.Pressed("WarScoreboard", input.KeyCode) then
			setBoard(false)
		end
	end)

	local acc, plateAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt)
		if not root.Visible then
			return
		end
		acc += dt
		plateAcc += dt
		if acc >= 0.1 then
			acc = 0
			refreshRing()
			refreshRespawn()
			if state then
				refreshBar()
			end
		end
		if plateAcc >= 1 then
			plateAcc = 0
			syncPlates()
		end
	end)
end

return WarHud
