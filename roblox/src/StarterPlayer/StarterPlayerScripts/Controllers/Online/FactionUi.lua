-- Pantheon Online Faction War windows (roblox/ONLINE.md "Factions", project 5): the pledge screen, the War window and
-- the quartermaster. Data in Shared/Online/Factions; the server is FactionService.
--  * The pledge screen (OpenScreen "FactionPledge", from Eris in Helios' Rest): the two banners side by side, the
--    Concord of Olympus (gold and sky) and the Chthonic Pact (violet and green), each with its sigil, motto, lore and
--    gods and a PLEDGE button (two clicks: the oath is for life). Pledged: your banner is marked, the other offers
--    TURN YOUR COAT (gold, cooldown) once the oath allows it.
--  * The War window (key = (Keybinds "WarWindow"), or OpenScreen "War"): your banner, PvP rank (1-10 this season) and
--    the honour into the next, War Marks, your war record, and the week's war: both banners' score across every server,
--    who won last week and the winner's bonus.
--  * The quartermaster (OpenScreen "WarVendor", from Eris or your camp's quartermaster): Factions.Vendor for War Marks;
--    entries above your rank show the rank they need.
-- Reads OnlineEvent "War" (FactionService), "FactionPledged" (a fanfare), "OpenScreen". Sends "WarInfo",
-- "FactionPledge" (faction), "WarVendorBuy" (id).
--   FactionUi.Start()   FactionUi.Open(screen: "Pledge" | "War" | "Vendor")   FactionUi.Close()

local Players = game:GetService("Players")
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

local FactionUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local INK = OnlineUi.Ink
local DIM = Color3.fromRGB(150, 140, 130)
local MARKS = Color3.fromRGB(255, 150, 120)

local gui: ScreenGui
local windows: { [string]: Frame } = {}
local bodies: { [string]: Frame } = {}
local marksLabels: { TextLabel } = {}
local current: string? = nil
local state: any = {}
local confirming: string? = nil
local started = false

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function label(props: { [string]: any }): TextLabel
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextWrapped = if props.TextWrapped == nil then true else props.TextWrapped
	return UiKit.Label(props)
end

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
end

local function durationText(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	local d = seconds // 86400
	local h = (seconds % 86400) // 3600
	local m = (seconds % 3600) // 60
	if d > 0 then
		return `{d}d {h}h`
	elseif h > 0 then
		return `{h}h {m}m`
	end
	return `{m}m {seconds % 60}s`
end

local function sigil(parent: Instance, faction: string, size: number, props: { [string]: any }?): Frame
	local def = Factions.Get(faction)
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = def.Dark
	p.Parent = parent
	local frame = UiKit.Create("Frame", p, {
		UiKit.Corner(size // 2),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(def.Dark:Lerp(def.Color, 0.35), def.Dark), Rotation = 90 }),
	})
	local stroke = UiKit.Stroke(def.Color, math.max(size / 30, 1.5))
	stroke.Parent = frame
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = def.Glyph,
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size * 0.55),
		TextColor3 = def.Color,
		Parent = frame,
	})
	return frame
end

local function window(name: string, title: string, size: Vector2): Frame
	local frame = OnlineUi.Window({
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(size.X, size.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(frame, 820)
	OnlineUi.Title(frame, title)
	OnlineUi.CloseButton(frame, function()
		FactionUi.Close()
	end)
	local marks = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -54, 0, 16),
		Size = UDim2.fromOffset(260, 24),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = MARKS,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = frame,
	})
	table.insert(marksLabels, marks)
	local body = UiKit.Create("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(20, 62),
		Size = UDim2.new(1, -40, 1, -80),
		BackgroundTransparency = 1,
		Parent = frame,
	})
	windows[name] = frame
	bodies[name] = body
	return frame
end

local function refreshMarks()
	for _, l in marksLabels do
		l.Text = if state.Faction then `◆ {OnlineUi.Commas(state.Marks or 0)} WAR MARKS` else ""
	end
end

----------------------------------------------------------------------------------------------------
-- The pledge screen
----------------------------------------------------------------------------------------------------

local function bannerPanel(parent: Instance, faction: string, x: number)
	local def = Factions.Get(faction)
	local mine = state.Faction == faction
	local panel = UiKit.Create("Frame", {
		Position = UDim2.new(x, if x == 0 then 0 else 10, 0, 0),
		Size = UDim2.new(0.5, -10, 1, -40),
		BackgroundColor3 = def.Dark,
		BackgroundTransparency = 0.05,
		ClipsDescendants = true,
		Parent = parent,
	}, {
		UiKit.Corner(10),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(def.Dark:Lerp(def.Color, 0.22), Color3.fromRGB(14, 11, 14)), Rotation = 90 }),
	})
	local stroke = UiKit.Stroke(def.Color, if mine then 2.5 else 1.2)
	stroke.Transparency = if mine or state.Faction == nil then 0.05 else 0.55
	stroke.Parent = panel
	-- a hanging banner's swallow-tail stripe down the middle, behind the sigil
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.new(0, 120, 0, 150),
		BackgroundColor3 = def.Color,
		BackgroundTransparency = 0.82,
		BorderSizePixel = 0,
		Parent = panel,
	})
	sigil(panel, faction, 104, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 20) })
	local name = UiKit.Label({
		Position = UDim2.fromOffset(16, 134),
		Size = UDim2.new(1, -32, 0, 30),
		Text = string.upper(def.Name),
		Font = Enum.Font.GothamBlack,
		TextSize = 21,
		TextColor3 = def.Color,
		Parent = panel,
	})
	OnlineUi.Ornament.GoldText(name)
	name.TextColor3 = def.Color
	UiKit.Label({
		Position = UDim2.fromOffset(16, 164),
		Size = UDim2.new(1, -32, 0, 20),
		Text = `"{def.Motto}"`,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = def.Accent,
		Parent = panel,
	})
	OnlineUi.Rule(panel, 260, UDim2.new(0.5, 0, 0, 194))
	local lore = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 206),
		Size = UDim2.new(1, -40, 1, -296),
		BackgroundTransparency = 1,
		Parent = panel,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for i, line in def.Lore do
		label({
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Text = line,
			Font = Enum.Font.Gotham,
			TextSize = 13,
			TextColor3 = Theme.Text,
			Parent = lore,
		})
	end
	label({
		LayoutOrder = 10,
		Size = UDim2.new(1, 0, 0, 18),
		Text = "GODS OF THE BANNER:  " .. string.upper(table.concat(def.Gods, "  ·  ")),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = def.Color,
		Parent = lore,
	})
	-- the action
	local now = os.time()
	local text, enabled = "", false
	if mine then
		text, enabled = `◆ YOUR BANNER ◆`, false
	elseif state.CanPledge ~= true then
		text, enabled = `OPENS AT LEVEL {state.MinLevel or Factions.MinLevel}`, false
	elseif state.Faction == nil then
		text = if confirming == faction then "CONFIRM: SWEAR FOR LIFE" else `PLEDGE TO THE {string.upper(def.Short)}`
		enabled = true
	else
		local opensAt = tonumber(state.RepledgeAt) or 0
		if now < opensAt then
			text, enabled = `OATH BINDS YOU: {durationText(opensAt - now)}`, false
		else
			text = if confirming == faction then `CONFIRM: {OnlineUi.Commas(state.RepledgeGold or Factions.Repledge.Gold)} GOLD` else "TURN YOUR COAT"
			enabled = true
		end
	end
	local button = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.new(1, -60, 0, 44),
		Text = text,
		TextSize = 16,
		Font = Enum.Font.GothamBlack,
		Parent = panel,
	}, true, function()
		if not enabled then
			return
		end
		if confirming ~= faction then
			confirming = faction
			FactionUi.Refresh()
			return
		end
		confirming = nil
		OnlineClient.Send("FactionPledge", faction)
		OnlineUi.Sound("ui_click")
	end)
	if enabled then
		button.BackgroundColor3 = def.Color
		button.TextColor3 = INK
	else
		OnlineUi.SetEnabled(button, false)
		if mine then
			button.TextColor3 = def.Color
		end
	end
end

local function buildPledge()
	local body = bodies.Pledge
	clear(body)
	bannerPanel(body, "Concord", 0)
	bannerPanel(body, "Pact", 0.5)
	label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, 30),
		Text = `Your pledge is for this hero's life. The banners fight in the Sundered Fields (through any Waygate), where the other banner can kill you. Changing banners later costs {OnlineUi.Commas(Factions.Repledge.Gold)} gold, waits a week and wipes the season's ranks.`,
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = DIM,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = body,
	})
end

----------------------------------------------------------------------------------------------------
-- The War window
----------------------------------------------------------------------------------------------------

local function statRow(parent: Instance, order: number, name: string, value: string, color: Color3?)
	local row = UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	label({ Size = UDim2.new(0.6, 0, 1, 0), Text = name, TextSize = 13, TextColor3 = DIM, Font = Enum.Font.GothamMedium, Parent = row })
	label({ Position = UDim2.fromScale(0.6, 0), Size = UDim2.new(0.4, 0, 1, 0), Text = value, TextSize = 14, TextColor3 = color or Theme.Text, Font = Enum.Font.GothamBold, TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
end

local function scoreBar(parent: Instance, y: number, concord: number, pact: number, caption: string)
	local total = math.max(concord + pact, 1)
	local share = if concord + pact == 0 then 0.5 else concord / total
	local bar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundColor3 = Factions.Get("Pact").Dark,
		Parent = parent,
	}, { UiKit.Corner(6) })
	local fillPact = UiKit.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Factions.Get("Pact").Color, BackgroundTransparency = 0.25, Parent = bar }, { UiKit.Corner(6) })
	fillPact.ZIndex = 1
	local fill = UiKit.Create("Frame", { Size = UDim2.fromScale(share, 1), BackgroundColor3 = Factions.Get("Concord").Color, Parent = bar }, { UiKit.Corner(6) })
	fill.ZIndex = 2
	local stroke = UiKit.Stroke(OnlineUi.GoldDeep, 1.2)
	stroke.Parent = bar
	UiKit.Label({ Position = UDim2.fromOffset(10, 0), Size = UDim2.new(0.5, -10, 1, 0), Text = `★ {OnlineUi.Commas(concord)}`, TextSize = 14, Font = Enum.Font.GothamBlack, TextColor3 = INK, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 3, Parent = bar })
	UiKit.Label({ Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(0.5, -10, 1, 0), Text = `{OnlineUi.Commas(pact)} ▼`, TextSize = 14, Font = Enum.Font.GothamBlack, TextColor3 = Color3.new(1, 1, 1), TextXAlignment = Enum.TextXAlignment.Right, ZIndex = 3, Parent = bar })
	label({ Position = UDim2.fromOffset(0, y + 28), Size = UDim2.new(1, 0, 0, 16), Text = caption, TextSize = 11, TextColor3 = DIM, TextXAlignment = Enum.TextXAlignment.Center, Parent = parent })
end

local function buildWar()
	local body = bodies.War
	clear(body)
	local faction = state.Faction
	local left = UiKit.Create("Frame", { Size = UDim2.new(0.44, -10, 1, 0), BackgroundColor3 = OnlineUi.Cell, BackgroundTransparency = 0.1, Parent = body }, { UiKit.Corner(10), UiKit.Padding(16) })
	local right = UiKit.Create("Frame", { Position = UDim2.new(0.44, 10, 0, 0), Size = UDim2.new(0.56, -10, 1, 0), BackgroundColor3 = OnlineUi.Cell, BackgroundTransparency = 0.1, Parent = body }, { UiKit.Corner(10), UiKit.Padding(16) })
	if not faction then
		label({ Size = UDim2.new(1, 0, 0, 30), Text = "UNSWORN", Font = Enum.Font.GothamBlack, TextSize = 22, TextColor3 = DIM, Parent = left })
		label({
			Position = UDim2.fromOffset(0, 40),
			Size = UDim2.new(1, 0, 0, 120),
			Text = if state.CanPledge then "Speak to Eris in Helios' Rest to pledge to the Concord of Olympus or the Chthonic Pact." else `At level {state.MinLevel or Factions.MinLevel}, Eris in Helios' Rest will ask you to choose a banner: the Concord of Olympus or the Chthonic Pact.`,
			TextSize = 14,
			Font = Enum.Font.Gotham,
			Parent = left,
		})
	else
		local def = Factions.Get(faction)
		sigil(left, faction, 72, { Position = UDim2.fromOffset(0, 0) })
		label({ Position = UDim2.fromOffset(86, 2), Size = UDim2.new(1, -86, 0, 24), Text = string.upper(def.Name), Font = Enum.Font.GothamBlack, TextSize = 16, TextColor3 = def.Color, Parent = left })
		label({ Position = UDim2.fromOffset(86, 28), Size = UDim2.new(1, -86, 0, 20), Text = `RANK {state.Rank or 1}: {string.upper(state.RankName or "")}`, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = Theme.Text, Parent = left })
		label({ Position = UDim2.fromOffset(86, 48), Size = UDim2.new(1, -86, 0, 18), Text = state.SeasonName or "", Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = DIM, Parent = left })
		-- honour into the next rank
		local need = tonumber(state.RankNeed) or 0
		local into = tonumber(state.RankInto) or 0
		local bar = UiKit.Create("Frame", { Position = UDim2.fromOffset(0, 86), Size = UDim2.new(1, 0, 0, 12), BackgroundColor3 = Color3.fromRGB(20, 16, 18), Parent = left }, { UiKit.Corner(6) })
		UiKit.Create("Frame", { Size = UDim2.fromScale(if need > 0 then math.clamp(into / need, 0, 1) else 1, 1), BackgroundColor3 = def.Color, Parent = bar }, { UiKit.Corner(6) })
		label({ Position = UDim2.fromOffset(0, 100), Size = UDim2.new(1, 0, 0, 16), Text = if need > 0 then `{OnlineUi.Commas(into)} / {OnlineUi.Commas(need)} honour to rank {(state.Rank or 1) + 1}` else "The highest rank of the season", TextSize = 11, TextColor3 = DIM, Parent = left })
		local list = UiKit.Create("Frame", { Position = UDim2.fromOffset(0, 128), Size = UDim2.new(1, 0, 1, -128), BackgroundTransparency = 1, Parent = left }, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }) })
		statRow(list, 1, "War Marks", OnlineUi.Commas(state.Marks or 0), MARKS)
		statRow(list, 2, "Honour this season", OnlineUi.Commas(state.Honor or 0))
		statRow(list, 3, "Best rank", tostring(state.BestRank or 1))
		statRow(list, 4, "Heroes defeated", OnlineUi.Commas(state.Kills or 0))
		statRow(list, 5, "Fallen", OnlineUi.Commas(state.Deaths or 0))
		statRow(list, 6, "Shrines captured", OnlineUi.Commas(state.Captures or 0))
		statRow(list, 7, "Bounties claimed", OnlineUi.Commas(state.Bounties or 0))
		OnlineUi.Button({
			LayoutOrder = 9,
			Size = UDim2.new(1, 0, 0, 34),
			Text = "QUARTERMASTER",
			TextSize = 14,
			Parent = list,
		}, false, function()
			FactionUi.Open("Vendor")
		end)
	end
	-- the week's war
	local week = state.Week or {}
	label({ Size = UDim2.new(1, 0, 0, 24), Text = "THIS WEEK'S WAR", Font = Enum.Font.GothamBlack, TextSize = 16, TextColor3 = GOLD, Parent = right })
	local endsAt = tonumber(week.EndsAt)
	label({ Position = UDim2.fromOffset(0, 24), Size = UDim2.new(1, 0, 0, 18), Text = if endsAt then `Ends in {durationText(endsAt - os.time())}` else "", TextSize = 12, TextColor3 = DIM, Parent = right })
	scoreBar(right, 50, tonumber(week.Concord) or 0, tonumber(week.Pact) or 0, if week.Store == "Live" then "Every server's score" else "This world's score (Studio: one server)")
	local server = week.Server or {}
	label({ Position = UDim2.fromOffset(0, 100), Size = UDim2.new(1, 0, 0, 18), Text = `On this server: ★ {OnlineUi.Commas(server.Concord or 0)}   ▼ {OnlineUi.Commas(server.Pact or 0)}`, TextSize = 12, TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Center, Parent = right })
	OnlineUi.Rule(right, 300, UDim2.new(0.5, 0, 0, 130))
	local last = state.LastWeek
	local lastText = "No week of war has ended yet."
	if type(last) == "table" then
		local winner = Factions.Get(last.Winner)
		lastText = if winner then `Last week: {winner.Name} won, {OnlineUi.Commas(last.Concord or 0)} to {OnlineUi.Commas(last.Pact or 0)}.` else "Last week ended in a draw."
	end
	label({ Position = UDim2.fromOffset(0, 144), Size = UDim2.new(1, 0, 0, 36), Text = lastText, TextSize = 13, Font = Enum.Font.GothamMedium, Parent = right })
	local buff = tonumber(state.Buff) or 0
	label({
		Position = UDim2.fromOffset(0, 182),
		Size = UDim2.new(1, 0, 0, 36),
		Text = if buff > 0 then `★ VICTORS' SPOILS: +{math.floor(buff * 100)}% XP and gold everywhere this week.` else `The winning banner's champions get +{math.floor(Factions.War.WeekBuff * 100)}% XP and gold the following week.`,
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = if buff > 0 then Color3.fromRGB(130, 230, 140) else DIM,
		Parent = right,
	})
	label({
		Position = UDim2.fromOffset(0, 226),
		Size = UDim2.new(1, 0, 1, -226),
		Text = "HOW THE WAR IS WON\n◆ Hold the five shrines of the Sundered Fields: each ticks score for its banner and blesses it.\n◆ Defeat the other banner's champions and soldiers. A streak of 5 puts a bounty on your head.\n◆ The Titan wakes at the Titan's Grave: the banner that deals it the most damage wins a great prize.\n◆ Fight in a week to earn War Marks when it ends.",
		TextSize = 12,
		Font = Enum.Font.Gotham,
		TextColor3 = Theme.Text,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = right,
	})
end

----------------------------------------------------------------------------------------------------
-- The quartermaster
----------------------------------------------------------------------------------------------------

local function buildVendor()
	local body = bodies.Vendor
	local previous = body:FindFirstChild("VendorList")
	local scrolled = if previous and previous:IsA("ScrollingFrame") then previous.CanvasPosition else Vector2.zero
	clear(body)
	local faction = state.Faction
	if not faction then
		label({ Size = UDim2.new(1, 0, 0, 40), Text = "Pledge to a banner first: Eris in Helios' Rest.", TextSize = 15, Parent = body })
		return
	end
	local def = Factions.Get(faction)
	local rank = math.max(tonumber(state.Rank) or 1, tonumber(state.BestRank) or 1)
	label({ Size = UDim2.new(1, 0, 0, 20), Text = `The {def.Short}'s armoury. Your rank: {rank} ({state.RankName or ""}).`, TextSize = 13, TextColor3 = DIM, Parent = body })
	local scroll = UiKit.Create("ScrollingFrame", {
		Name = "VendorList",
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 1, -28),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = body,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for i, entry in Factions.Vendor do
		local row = UiKit.Create("Frame", {
			LayoutOrder = i,
			Size = UDim2.new(1, -10, 0, 62),
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.05,
			Parent = scroll,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(def.Color, 1)
		stroke.Transparency = 0.6
		stroke.Parent = row
		local kindGlyph = if entry.Kind == "Mount" then "♦" elseif entry.Kind == "Cosmetic" then "◇" elseif entry.Kind == "Title" then "★" elseif entry.Kind == "Item" then "◆" else "⚔"
		local icon = UiKit.Create("Frame", { Position = UDim2.fromOffset(10, 9), Size = UDim2.fromOffset(44, 44), BackgroundColor3 = def.Dark, Parent = row }, { UiKit.Corner(8) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = kindGlyph, TextSize = 22, Font = Enum.Font.GothamBlack, TextColor3 = def.Color, Parent = icon })
		label({ Position = UDim2.fromOffset(66, 8), Size = UDim2.new(1, -260, 0, 22), Text = Factions.VendorName(entry, faction), Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = if entry.Kind == "SetPiece" then OnlineUi.RarityColor("Set") else Theme.Text, TextWrapped = false, Parent = row })
		label({ Position = UDim2.fromOffset(66, 30), Size = UDim2.new(1, -260, 0, 26), Text = entry.Text, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = DIM, Parent = row })
		local locked = rank < entry.Rank
		local owned = type(state.Owned) == "table" and table.find(state.Owned, entry.Id) ~= nil
		local affordable = (tonumber(state.Marks) or 0) >= entry.Cost and not owned
		label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -128, 0, 10), Size = UDim2.fromOffset(110, 20), Text = `◆ {OnlineUi.Commas(entry.Cost)}`, Font = Enum.Font.GothamBlack, TextSize = 15, TextColor3 = if affordable then MARKS else DIM, TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
		label({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -128, 0, 32), Size = UDim2.fromOffset(110, 18), Text = `rank {entry.Rank}`, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = if locked then Color3.fromRGB(240, 110, 90) else DIM, TextXAlignment = Enum.TextXAlignment.Right, Parent = row })
		local buy = OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(104, 36),
			Text = if owned then "OWNED" elseif locked then "LOCKED" else "BUY",
			TextSize = 14,
			Parent = row,
		}, true, function()
			if locked or not affordable then
				return
			end
			OnlineClient.Send("WarVendorBuy", entry.Id)
			OnlineUi.Sound("ui_click")
		end)
		if locked or not affordable then
			OnlineUi.SetEnabled(buy, false)
		end
	end
	task.defer(function()
		if scroll.Parent then
			scroll.CanvasPosition = scrolled
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Open / close
----------------------------------------------------------------------------------------------------

function FactionUi.Refresh()
	refreshMarks()
	if current == "Pledge" then
		buildPledge()
	elseif current == "War" then
		buildWar()
	elseif current == "Vendor" then
		buildVendor()
	end
end

function FactionUi.Close()
	for _, frame in windows do
		frame.Visible = false
	end
	current = nil
	confirming = nil
end

function FactionUi.Open(screen: string)
	if not windows[screen] then
		return
	end
	if current == screen and windows[screen].Visible then
		return
	end
	FactionUi.Close()
	current = screen
	confirming = nil
	local frame = windows[screen]
	frame.Visible = true
	OnlineClient.Send("WarInfo")
	FactionUi.Refresh()
	local home = UDim2.fromScale(0.5, 0.5)
	frame.Position = home + UDim2.fromOffset(0, 30)
	TweenService:Create(frame, OnlineUi.POP, { Position = home }):Play()
	OnlineUi.Sound("ui_click")
end

-- The pledge fanfare: the banner's sigil and name over the screen.
local function fanfare(faction: string)
	local def = Factions.Get(faction)
	if not def then
		return
	end
	local holder = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.36),
		Size = UDim2.fromOffset(640, 220),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	local group = UiKit.Create("CanvasGroup", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, GroupTransparency = 1, Parent = holder })
	sigil(group, faction, 110, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 0) })
	local title = UiKit.Label({ Position = UDim2.fromOffset(0, 120), Size = UDim2.new(1, 0, 0, 40), Text = string.upper(def.Name), Font = Enum.Font.GothamBlack, TextSize = 32, TextColor3 = def.Color, TextStrokeTransparency = 0.4, Parent = group })
	title.TextStrokeColor3 = Color3.new(0, 0, 0)
	UiKit.Label({ Position = UDim2.fromOffset(0, 164), Size = UDim2.new(1, 0, 0, 24), Text = "YOU ARE SWORN.  " .. def.Motto, Font = Enum.Font.GothamBold, TextSize = 16, TextColor3 = def.Accent, TextStrokeTransparency = 0.5, Parent = group })
	TweenService:Create(group, TweenInfo.new(0.5), { GroupTransparency = 0 }):Play()
	OnlineUi.Sound("ui_levelup")
	task.delay(3.6, function()
		TweenService:Create(group, TweenInfo.new(0.8), { GroupTransparency = 1 }):Play()
		task.wait(0.9)
		holder:Destroy()
	end)
end

function FactionUi.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineFaction", 38)
	window("Pledge", "CHOOSE YOUR BANNER", Vector2.new(1000, 640))
	window("War", "THE FACTION WAR", Vector2.new(820, 560))
	window("Vendor", "THE QUARTERMASTER", Vector2.new(760, 560))

	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "War" and type(data) == "table" then
			state = data
			FactionUi.Refresh()
		elseif kind == "OpenScreen" and type(data) == "table" then
			if data.Screen == "FactionPledge" then
				FactionUi.Open("Pledge")
			elseif data.Screen == "War" then
				FactionUi.Open("War")
			elseif data.Screen == "WarVendor" then
				FactionUi.Open("Vendor")
			end
		elseif kind == "FactionPledged" and type(data) == "table" then
			if current == "Pledge" then
				FactionUi.Close()
			end
			fanfare(data.Faction)
		elseif kind == "InWorld" and data ~= true then
			FactionUi.Close()
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("WarWindow", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			if current == "War" then
				FactionUi.Close()
			else
				FactionUi.Open("War")
			end
		end
	end)
	task.defer(function()
		OnlineClient.Send("WarInfo")
	end)
end

return FactionUi
