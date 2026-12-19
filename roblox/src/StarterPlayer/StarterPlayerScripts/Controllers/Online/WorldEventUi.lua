-- Pantheon Online public world events, client (roblox/ONLINE.md "Wave 3: the Living World", stream D; server:
-- Services/Online/WorldEventService, data: Shared/Online/WorldEvents). Started by ClientMain's
-- startOnline("WorldEventUi").
--  * Tracker (top centre): up to two events of your zone, nearest / most urgent first: kind badge, name, timer,
--    objective, a gold progress bar, a second bar (ward integrity, caravan health, soul tide), and your contribution
--    tier (Bronze / Silver / Gold medal with a bar to the next tier). The result lingers, then the card fades.
--  * Banner: "WorldEventAnnounce" { Title, Subtitle, Kind, ZoneId } plays a dramatic band across the screen (events of
--    your zone; a boss warning from another zone is a smaller line).
--  * Area ring: a ring of glowing gold segments on the ground round each event (it follows the caravan / the hunted
--    foe), and a light column over its centre while it is being announced.
--  * Map markers: the events' markers go to MapKit.SetExtraMarkers("WorldEvents", ...): Minimap and MapUi draw them.
--  * Golden nameplates over named foes (tag "WorldEventNamed", attributes EventNamed / EventTitle).
--  * F prompt: the nearest usable event object (tag "WorldEventObject": EventUid, ObjectId, Verb, Usable, Range) within
--    range -> OnlineAction EventInteract(uid, objectId); hold F to keep at it (cracking the star, sealing a rift). An
--    NPC in range takes F first (NpcView).
--  * Rewards popup: "WorldEventReward" { Name, Result, Tier, Gold, Xp, Items, Echo?, Rune? }.
-- Events handled: "WorldEvent", "WorldEventGone", "WorldEventAnnounce", "WorldEventReward" (see the server's header).
-- API: WorldEventUi.Start(), WorldEventUi.Get(uid) -> latest view?

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local WorldEventUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local BOSS_RED = Color3.fromRGB(255, 104, 84)
local NAMED_GOLD = Color3.fromRGB(255, 226, 120)
local GOOD = Color3.fromRGB(120, 230, 130)
local BAD = Color3.fromRGB(255, 100, 90)
local DANGER_BAR = Color3.fromRGB(226, 84, 70)
local TEAL_BAR = Color3.fromRGB(90, 230, 210)

local OBJECT_TAG = "WorldEventObject"
local NAMED_TAG = "WorldEventNamed"
local MAX_CARDS = 2
local CARD_WIDTH = 380
local HOLD_REPEAT = 0.5
local FADE_AFTER_END = 8
local BOSS_CARD_RANGE = 220

local TIER_COLORS: { [string]: Color3 } = {}
local TIER_MIN: { [string]: number } = {}
do
	local ok, WorldEvents = pcall(require, Shared:WaitForChild("Online"):WaitForChild("WorldEvents"))
	for _, tier in (ok and WorldEvents.Tiers) or {} do
		TIER_COLORS[tier.Id] = tier.Color
		TIER_MIN[tier.Id] = tier.Min
	end
end

local events: { [string]: any } = {}
local cards: { [string]: any } = {}
local rings: { [string]: any } = {}
local plates: { [Model]: BillboardGui } = {}
local trackerRoot: Frame
local bannerGui: ScreenGui
local bannerRoot: Frame
local bannerToken = 0
local popupGui: ScreenGui
local popup: Frame? = nil
local promptButton: TextButton
local promptLabel: TextLabel
local promptTarget: BasePart? = nil
local ringFolder: Folder? = nil
local holding = false
local lastSend = 0
local started = false

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local iconKit: any = nil
local function icons(): any
	if iconKit == nil then
		iconKit = sibling("IconKit") or false
	end
	return iconKit or nil
end

local mapKit: any = nil
local function maps(): any
	if mapKit == nil then
		mapKit = sibling("MapKit") or false
	end
	return mapKit or nil
end

local npcView: any = nil
local function npcs(): any
	if npcView == nil then
		npcView = sibling("NpcView") or false
	end
	return npcView or nil
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

local function clock(seconds: number): string
	seconds = math.max(math.floor(seconds + 0.5), 0)
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function shadowed(label: TextLabel, transparency: number?): TextLabel
	UiKit.Create("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.2, Transparency = transparency or 0.4, Parent = label })
	return label
end

local function accentOf(data: any): Color3
	if data.Boss then
		return BOSS_RED
	elseif data.Named then
		return NAMED_GOLD
	end
	return GOLD
end

local function badgeText(data: any): string
	if data.Phase == "Ended" then
		return if data.Result == "Success" then "SUCCESS" else "FAILED"
	elseif data.Boss then
		return if data.Phase == "Announce" then "WORLD BOSS STIRS" else "WORLD BOSS"
	elseif data.Named then
		return "GOLDEN FOE"
	end
	return if data.Phase == "Announce" then "WORLD EVENT · SOON" else "WORLD EVENT"
end

local function inWorld(): boolean
	return player:GetAttribute("InWorld") == true
end

----------------------------------------------------------------------------------------------------
-- Tracker cards
----------------------------------------------------------------------------------------------------

local function bar(parent: Instance, order: number, height: number, color: Color3): (Frame, Frame, TextLabel)
	local back = UiKit.Create("Frame", {
		Name = "Bar",
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = Color3.fromRGB(10, 8, 18),
		BackgroundTransparency = 0.15,
		Parent = parent,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(0, 4) }), UiKit.Stroke(GOLD_DEEP, 1) })
	local fill = UiKit.Create("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = back,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(0, 4) }),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(170, 160, 150)), Rotation = 90 }),
	})
	local text = shadowed(UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = math.max(height - 5, 10),
		TextColor3 = Theme.Text,
		ZIndex = 3,
		Parent = back,
	}), 0.2)
	return back, fill, text
end

local function buildCard(uid: string): any
	local frame = OnlineUi.Window({
		Name = "Event_" .. uid,
		Size = UDim2.fromOffset(CARD_WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = trackerRoot,
	})
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0, 9),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 14),
		Parent = frame,
	})
	UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 5), Parent = frame })
	-- top row: kind badge + timer
	local top = UiKit.Create("Frame", { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 16), BackgroundTransparency = 1, Parent = frame })
	local badge = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(0, 16),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = GOLD,
		Parent = top,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }) })
	local badgeLabel = UiKit.Label({
		Size = UDim2.fromOffset(0, 16),
		AutomaticSize = Enum.AutomaticSize.X,
		Text = "WORLD EVENT",
		Font = Enum.Font.GothamBlack,
		TextSize = 10,
		TextColor3 = INK,
		Parent = badge,
	})
	local timer = shadowed(UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(120, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = top,
	}))
	local title = shadowed(UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 24),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 21,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = frame,
	}))
	local objective = UiKit.Label({
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextWrapped = true,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	local bar1, fill1, text1 = bar(frame, 4, 18, GOLD)
	local bar2, fill2, text2 = bar(frame, 5, 14, DANGER_BAR)
	-- contribution: a tier medal, its name, a thin bar to the next tier
	local foot = UiKit.Create("Frame", { LayoutOrder = 6, Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1, Parent = frame })
	local medal = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = OnlineUi.CellOff,
		Parent = foot,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local medalStroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
	medalStroke.Parent = medal
	local medalGlyph = UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "★", Font = Enum.Font.GothamBlack, TextSize = 13, TextColor3 = Theme.Subtext, Parent = medal })
	local tierLabel = UiKit.Label({
		Position = UDim2.fromOffset(30, 0),
		Size = UDim2.new(0.5, -30, 1, 0),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = foot,
	})
	local tierBack = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.new(0.5, -6, 0, 6),
		BackgroundColor3 = Color3.fromRGB(10, 8, 18),
		Parent = foot,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local tierFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = TIER_COLORS.Bronze,
		BorderSizePixel = 0,
		Parent = tierBack,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local card = {
		Frame = frame,
		Badge = badge,
		BadgeLabel = badgeLabel,
		Timer = timer,
		Title = title,
		Objective = objective,
		Bar1 = bar1,
		Fill1 = fill1,
		Text1 = text1,
		Bar2 = bar2,
		Fill2 = fill2,
		Text2 = text2,
		Foot = foot,
		Medal = medal,
		MedalStroke = medalStroke,
		MedalGlyph = medalGlyph,
		TierLabel = tierLabel,
		TierFill = tierFill,
		Tier = nil :: string?,
	}
	-- pop in
	local scale = UiKit.Create("UIScale", { Scale = 0.85, Parent = frame })
	TweenService:Create(scale, OnlineUi.POP, { Scale = 1 }):Play()
	task.delay(0.4, function()
		scale.Scale = 1 -- a card built while its column is hidden kept the pop's 0.85 (seen in play: 6 px text)
	end)
	cards[uid] = card
	return card
end

local function fillTo(fill: Frame, fraction: number?)
	TweenService:Create(fill, OnlineUi.FAST, { Size = UDim2.fromScale(math.clamp(fraction or 0, 0, 1), 1) }):Play()
end

local function updateCard(card: any, data: any)
	local accent = accentOf(data)
	local ended = data.Phase == "Ended"
	card.BadgeLabel.Text = badgeText(data)
	card.Badge.BackgroundColor3 = if ended then (if data.Result == "Success" then GOOD else BAD) else accent
	card.Title.Text = tostring(data.Name or "World Event")
	card.Title.TextColor3 = accent
	if ended then
		card.Objective.Text = tostring(data.ResultText or (if data.Result == "Success" then "Victory!" else "The event was lost."))
		card.Objective.TextColor3 = if data.Result == "Success" then GOOD else BAD
	elseif data.Phase == "Announce" then
		card.Objective.Text = tostring(data.Objective or "") .. (if data.Blurb then "\n" .. tostring(data.Blurb) else "")
		card.Objective.TextColor3 = Theme.Subtext
	else
		card.Objective.Text = tostring(data.Objective or "")
		card.Objective.TextColor3 = Theme.Text
	end
	local showBar = not ended and data.Phase == "Active" and type(data.Progress) == "number"
	card.Bar1.Visible = showBar
	if showBar then
		fillTo(card.Fill1, data.Progress)
		card.Fill1.BackgroundColor3 = accent
		card.Text1.Text = tostring(data.ProgressText or "")
	end
	local showBar2 = not ended and data.Phase == "Active" and type(data.Bar2) == "number"
	card.Bar2.Visible = showBar2
	if showBar2 then
		fillTo(card.Fill2, data.Bar2)
		card.Fill2.BackgroundColor3 = if data.Kind == "Rifts" then TEAL_BAR elseif (data.Bar2 or 1) < 0.35 then DANGER_BAR else Color3.fromRGB(110, 200, 120)
		card.Text2.Text = tostring(data.Bar2Label or "")
	end
	-- contribution
	local tier = data.Tier
	local score = tonumber(data.Score) or 0
	card.Foot.Visible = data.Phase ~= "Announce"
	local color = if tier then TIER_COLORS[tier] else Theme.PanelStroke
	card.Medal.BackgroundColor3 = if tier then color:Lerp(Color3.new(0, 0, 0), 0.55) else OnlineUi.CellOff
	card.MedalStroke.Color = color
	card.MedalGlyph.TextColor3 = if tier then color else Theme.Subtext
	card.TierLabel.Text = if tier then `<font color="{OnlineUi.Hex(color)}">{string.upper(tier)}</font> CONTRIBUTION` else "JOIN IN TO EARN A SHARE"
	local nextAt = tonumber(data.NextAt)
	local prevAt = if tier then (TIER_MIN[tier] or 0) else 0
	local fraction = if nextAt and nextAt > prevAt then (score - prevAt) / (nextAt - prevAt) else 1
	card.TierFill.BackgroundColor3 = if data.NextTier then (TIER_COLORS[data.NextTier] or GOLD) else color
	fillTo(card.TierFill, fraction)
	if tier and card.Seen and tier ~= card.Tier then
		-- a tier up: the medal pops
		card.Medal.Size = UDim2.fromOffset(30, 30)
		TweenService:Create(card.Medal, OnlineUi.POP, { Size = UDim2.fromOffset(22, 22) }):Play()
		OnlineUi.Sound("boon_pickup")
	end
	card.Tier = tier
	card.Seen = true
end

local function distanceTo(data: any): number
	local root = rootPart()
	if not root or typeof(data.Center) ~= "Vector3" then
		return math.huge
	end
	return math.max(flatDistance(root.Position, data.Center) - (tonumber(data.Radius) or 0), 0)
end

local function orderedEvents(): { any }
	local list = {}
	for _, data in events do
		-- a living zone boss only takes a card when you are near its arena (its map marker always shows)
		if not (data.Boss and data.Phase == "Active" and distanceTo(data) > BOSS_CARD_RANGE) then
			table.insert(list, data)
		end
	end
	local rank = { Active = 0, Ended = 1, Announce = 2 }
	table.sort(list, function(a, b)
		local ra, rb = rank[a.Phase] or 3, rank[b.Phase] or 3
		if ra ~= rb then
			return ra < rb
		end
		return distanceTo(a) < distanceTo(b)
	end)
	return list
end

local function refreshCards()
	local list = orderedEvents()
	local keep: { [string]: boolean } = {}
	for index, data in list do
		if index > MAX_CARDS then
			break
		end
		keep[data.Uid] = true
		local card = cards[data.Uid] or buildCard(data.Uid)
		card.Frame.LayoutOrder = index
		updateCard(card, data)
	end
	for uid, card in cards do
		if not keep[uid] then
			card.Frame:Destroy()
			cards[uid] = nil
		end
	end
	trackerRoot.Visible = inWorld() and next(cards) ~= nil
end

local function tickTimers()
	local now = workspace:GetServerTimeNow()
	for uid, card in cards do
		local data = events[uid]
		if not data then
			continue
		end
		local endsAt = tonumber(data.EndsAt)
		if data.Phase == "Ended" then
			card.Timer.Text = ""
		elseif endsAt then
			local left = endsAt - now
			card.Timer.Text = if data.Phase == "Announce" then `starts in {clock(left)}` else clock(left)
			card.Timer.TextColor3 = if data.Phase == "Active" and left < 30 then BAD else Theme.Text
		else
			card.Timer.Text = ""
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Banner
----------------------------------------------------------------------------------------------------

local bannerKind: TextLabel
local bannerTitle: TextLabel
local bannerSub: TextLabel
local bannerBand: Frame
local bannerRules: { Frame } = {}

local function buildBanner()
	bannerGui = OnlineUi.Gui("OnlineEventBanner", 30)
	bannerRoot = UiKit.Create("Frame", {
		Name = "EventBanner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.15), -- the top band (world bosses too): clear of the fight at the centre
		Size = UDim2.new(1, 0, 0, 104),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = bannerGui,
	})
	bannerBand = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(8, 6, 14),
		BorderSizePixel = 0,
		Parent = bannerRoot,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.25, 0.35),
				NumberSequenceKeypoint.new(0.75, 0.35),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	local content = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(760, 130),
		BackgroundTransparency = 1,
		Parent = bannerRoot,
	})
	UiKit.AutoScale(content, 1000)
	bannerKind = UiKit.Label({
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, 16),
		Text = "WORLD EVENT",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		Parent = content,
	})
	bannerTitle = UiKit.Label({
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 54),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 46,
		TextColor3 = Color3.fromRGB(255, 236, 196),
		TextStrokeColor3 = INK,
		TextStrokeTransparency = 0.3,
		Parent = content,
	})
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 246, 220), Color3.fromRGB(240, 190, 80)),
		Rotation = 90,
		Parent = bannerTitle,
	})
	bannerSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 20),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Theme.Text,
		Parent = content,
	})
	for _, side in { -1, 1 } do
		local rule = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * 90, 0, 18),
			Size = UDim2.fromOffset(200, 2),
			BackgroundColor3 = GOLD,
			BorderSizePixel = 0,
			Parent = content,
		}, {
			UiKit.Create("UIGradient", { Transparency = NumberSequence.new(if side < 0 then 1 else 0, if side < 0 then 0 else 1) }),
		})
		table.insert(bannerRules, rule)
	end
end

local function showBanner(kindText: string, title: string, subtitle: string, accent: Color3, sound: string?)
	bannerToken += 1
	local token = bannerToken
	bannerKind.Text = kindText
	bannerKind.TextColor3 = accent
	bannerTitle.Text = string.upper(title)
	bannerSub.Text = subtitle
	bannerRoot.Visible = true
	bannerRoot.Position = UDim2.fromScale(0.5, 0.17)
	bannerBand.BackgroundTransparency = 1
	for _, label in { bannerKind, bannerTitle, bannerSub } do
		label.TextTransparency = 1
	end
	bannerTitle.TextStrokeTransparency = 1
	TweenService:Create(bannerRoot, TweenInfo.new(0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = UDim2.fromScale(0.5, 0.15) }):Play()
	TweenService:Create(bannerBand, TweenInfo.new(0.4), { BackgroundTransparency = 0 }):Play()
	TweenService:Create(bannerKind, TweenInfo.new(0.5), { TextTransparency = 0 }):Play()
	TweenService:Create(bannerTitle, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.1), { TextTransparency = 0, TextStrokeTransparency = 0.3 }):Play()
	TweenService:Create(bannerSub, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.35), { TextTransparency = 0 }):Play()
	for _, rule in bannerRules do
		rule.BackgroundColor3 = accent
		rule.Size = UDim2.fromOffset(0, 2)
		TweenService:Create(rule, TweenInfo.new(0.9, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.15), { Size = UDim2.fromOffset(200, 2) }):Play()
	end
	if sound then
		OnlineUi.Sound(sound)
	end
	task.delay(3, function()
		if token ~= bannerToken then
			return
		end
		local info = TweenInfo.new(0.8)
		TweenService:Create(bannerBand, info, { BackgroundTransparency = 1 }):Play()
		TweenService:Create(bannerKind, info, { TextTransparency = 1 }):Play()
		TweenService:Create(bannerSub, info, { TextTransparency = 1 }):Play()
		local fade = TweenService:Create(bannerTitle, info, { TextTransparency = 1, TextStrokeTransparency = 1 })
		fade:Play()
		fade.Completed:Wait()
		if token == bannerToken then
			bannerRoot.Visible = false
		end
	end)
end

local function myZone(): string?
	local zone = OnlineClient.Get("Zone")
	if type(zone) == "table" and type(zone.ZoneId) == "string" then
		return zone.ZoneId
	end
	local attr = player:GetAttribute("OnlineZone")
	return if type(attr) == "string" then attr else nil
end

local function onAnnounce(data: any)
	if not inWorld() then
		return
	end
	local kind = data.Kind
	local here = data.ZoneId == nil or data.ZoneId == myZone()
	if not here then
		-- a boss stirring in another zone: the server's toast carries it; no banner
		return
	end
	if kind == "Boss" then
		showBanner(if data.Warning then "WORLD BOSS" else "WORLD BOSS · RISEN", tostring(data.Title or ""), tostring(data.Subtitle or ""), BOSS_RED, "mob_golem_roar")
	elseif kind == "Named" then
		showBanner("★ GOLDEN FOE ★", tostring(data.Title or ""), tostring(data.Subtitle or ""), NAMED_GOLD, "reward_spawn")
	else
		showBanner("WORLD EVENT", tostring(data.Title or ""), tostring(data.Subtitle or ""), GOLD, "mob_golem_roar")
	end
end

----------------------------------------------------------------------------------------------------
-- Rewards popup
----------------------------------------------------------------------------------------------------

local function closePopup()
	local p = popup
	popup = nil
	if p then
		local scale = p:FindFirstChildOfClass("UIScale")
		if scale then
			TweenService:Create(scale, OnlineUi.FAST, { Scale = 0.9 }):Play()
		end
		TweenService:Create(p, OnlineUi.FAST, { BackgroundTransparency = 1 }):Play()
		task.delay(0.16, function()
			p:Destroy()
		end)
	end
end

local function rewardRow(parent: Instance, order: number, iconKind: string?, iconId: string?, glyph: string, text: string, color: Color3)
	local row = UiKit.Create("Frame", { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, Parent = parent })
	local holder = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(26, 26),
		BackgroundColor3 = OnlineUi.Cell,
		Parent = row,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(0, 6) }), UiKit.Stroke(color, 1) })
	local kit = icons()
	if kit and iconKind and iconId and type(kit.Image) == "function" then
		pcall(kit.Image, {
			Kind = iconKind,
			Id = iconId,
			Fallback = glyph,
			FallbackColor = color,
			Size = UDim2.fromScale(0.86, 0.86),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = holder,
		})
	else
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = glyph, Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = color, Parent = holder })
	end
	UiKit.Label({
		Position = UDim2.fromOffset(36, 0),
		Size = UDim2.new(1, -36, 1, 0),
		Text = text,
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
end

local function sharedName(moduleName: string, id: any): string?
	local mod = OnlineUi.SharedModule(moduleName)
	if mod and type(mod.Get) == "function" then
		local ok, entry = pcall(mod.Get, id)
		if ok and type(entry) == "table" and type(entry.Name) == "string" then
			return entry.Name
		end
	end
	return nil
end

local function showReward(data: any)
	closePopup()
	local success = data.Result == "Success"
	local tier = data.Tier
	local tierColor = TIER_COLORS[tier] or GOLD
	local frame: Frame = OnlineUi.Window({
		Name = "EventReward",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.6),
		Size = UDim2.fromOffset(360, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = popupGui,
	})
	popup = frame
	UiKit.AutoScale(frame, 820)
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0, 14),
		PaddingBottom = UDim.new(0, 16),
		PaddingLeft = UDim.new(0, 18),
		PaddingRight = UDim.new(0, 18),
		Parent = frame,
	})
	OnlineUi.CloseButton(frame, closePopup).Position = UDim2.new(1, 8, 0, -6)
	local outer = frame
	frame = UiKit.Create("Frame", {
		Name = "Content",
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = outer,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), HorizontalAlignment = Enum.HorizontalAlignment.Center }) })
	UiKit.Label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 16),
		Text = if success then "EVENT COMPLETE" else "EVENT FAILED",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = if success then GOOD else BAD,
		Parent = frame,
	})
	shadowed(UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 26),
		Text = tostring(data.Name or "World Event"),
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = GOLD,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = frame,
	}))
	-- the medal
	local medal = UiKit.Create("Frame", {
		LayoutOrder = 3,
		Size = UDim2.fromOffset(64, 64),
		BackgroundColor3 = tierColor:Lerp(Color3.new(0, 0, 0), 0.6),
		Parent = frame,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(tierColor, 3) })
	UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "★", Font = Enum.Font.GothamBlack, TextSize = 34, TextColor3 = tierColor, Parent = medal })
	UiKit.Label({
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 18),
		Text = `{string.upper(tostring(tier or ""))} CONTRIBUTION`,
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = tierColor,
		Parent = frame,
	})
	local list = UiKit.Create("Frame", { LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Parent = frame }, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
	})
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	if (tonumber(data.Gold) or 0) > 0 then
		rewardRow(list, nextOrder(), "Currency", "Gold", "¤", `+{OnlineUi.Commas(data.Gold)} gold`, Color3.fromRGB(255, 214, 110))
	end
	if (tonumber(data.Xp) or 0) > 0 then
		rewardRow(list, nextOrder(), nil, nil, "XP", `+{OnlineUi.Commas(data.Xp)} experience`, OnlineUi.Xp)
	end
	for _, item in (if type(data.Items) == "table" then data.Items else {}) do
		local color = OnlineUi.RarityColor(item.Rarity)
		rewardRow(list, nextOrder(), "Item", item.Base, OnlineUi.SlotGlyph(item.Slot), OnlineUi.EscapeRich(OnlineUi.ItemName(item)), color)
	end
	if type(data.Echo) == "string" then
		local name = sharedName("Codex", data.Echo) or OnlineUi.Prettify(data.Echo)
		rewardRow(list, nextOrder(), "Ability", data.Echo, "◆", `Echo of {OnlineUi.EscapeRich(name)}`, Color3.fromRGB(140, 220, 255))
	end
	if type(data.Rune) == "string" then
		local name = sharedName("Runes", data.Rune) or OnlineUi.Prettify(data.Rune)
		rewardRow(list, nextOrder(), "Rune", data.Rune, "◇", OnlineUi.EscapeRich(name), OnlineUi.Rune)
	end
	if type(data.Items) == "table" and #data.Items > 0 or data.Echo or data.Rune then
		UiKit.Label({
			LayoutOrder = 6,
			Size = UDim2.new(1, 0, 0, 14),
			Text = "Spoils lie at your feet.",
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			Parent = frame,
		})
	end
	outer.BackgroundTransparency = 1
	TweenService:Create(outer, OnlineUi.FADE, { BackgroundTransparency = 0.08 }):Play()
	OnlineUi.Sound(if success then "victory" else "ui_aspect")
	task.delay(11, function()
		if popup == outer then
			closePopup()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Area rings (local parts)
----------------------------------------------------------------------------------------------------

local function ringParent(): Folder
	if not ringFolder or not ringFolder.Parent then
		local f = Instance.new("Folder")
		f.Name = "WorldEventRings"
		f.Parent = workspace
		ringFolder = f
	end
	return ringFolder :: Folder
end

local function destroyRing(uid: string)
	local ring = rings[uid]
	if ring then
		ring.Model:Destroy()
		rings[uid] = nil
	end
end

local function makeRing(uid: string, data: any)
	destroyRing(uid)
	local radius = math.max(tonumber(data.Radius) or 40, 8)
	local count = math.clamp(math.floor(2 * math.pi * radius / 7), 24, 96)
	local length = 2 * math.pi * radius / count * 0.55
	local color = accentOf(data)
	local model = Instance.new("Model")
	model.Name = uid
	local segments = {}
	for i = 1, count do
		local p = Instance.new("Part")
		p.Name = "Segment"
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Neon
		p.Color = color
		p.Transparency = 0.35
		p.Size = Vector3.new(length, 0.18, 0.7)
		p.Parent = model
		segments[i] = p
	end
	local beacon = Instance.new("Part")
	beacon.Name = "Beacon"
	beacon.Shape = Enum.PartType.Cylinder
	beacon.Anchored = true
	beacon.CanCollide = false
	beacon.CanQuery = false
	beacon.CanTouch = false
	beacon.CastShadow = false
	beacon.Material = Enum.Material.Neon
	beacon.Color = color
	beacon.Transparency = 0.7
	beacon.Size = Vector3.new(70, 3, 3)
	beacon.Parent = model
	model.Parent = ringParent()
	rings[uid] = { Model = model, Segments = segments, Beacon = beacon, Radius = radius, Count = count, Spin = math.random() * math.pi }
end

local function stepRings(dt: number)
	local camera = workspace.CurrentCamera
	local focus = if camera then camera.Focus.Position else Vector3.zero
	local now = os.clock()
	local parts: { BasePart } = {}
	local cframes: { CFrame } = {}
	for uid, ring in rings do
		local data = events[uid]
		if not data or typeof(data.Center) ~= "Vector3" then
			continue
		end
		local center = data.Center
		local visible = flatDistance(center, focus) < ring.Radius + 420 and data.Phase ~= "Ended"
		ring.Model.Parent = if visible then ringParent() else nil
		if not visible then
			continue
		end
		ring.Spin += dt * 0.06
		local y = center.Y + 0.25
		local alpha = 0.3 + 0.15 * math.sin(now * 2.4)
		for i, segment in ring.Segments do
			local angle = ring.Spin + (i / ring.Count) * math.pi * 2
			local p = Vector3.new(center.X + math.cos(angle) * ring.Radius, y, center.Z + math.sin(angle) * ring.Radius)
			table.insert(parts, segment)
			-- tangent along the circle
			table.insert(cframes, CFrame.lookAt(p, p + Vector3.new(-math.sin(angle), 0, math.cos(angle))) * CFrame.Angles(0, math.pi / 2, 0))
			segment.Transparency = alpha
		end
		local announce = data.Phase == "Announce"
		ring.Beacon.Transparency = if announce then 0.55 + 0.2 * math.sin(now * 3) else 1
		table.insert(parts, ring.Beacon)
		table.insert(cframes, CFrame.new(center + Vector3.new(0, 35, 0)) * CFrame.Angles(0, 0, math.pi / 2))
	end
	if #parts > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

----------------------------------------------------------------------------------------------------
-- Map markers
----------------------------------------------------------------------------------------------------

local function publishMarkers()
	local kit = maps()
	if not kit or type(kit.SetExtraMarkers) ~= "function" then
		return
	end
	local list = {}
	for _, data in events do
		if data.Phase == "Ended" then
			continue
		end
		local markers = if type(data.Markers) == "table" then data.Markers else {}
		local nearCenter = false
		for _, m in markers do
			if typeof(m.Position) == "Vector3" and typeof(data.Center) == "Vector3" and flatDistance(m.Position, data.Center) < 30 then
				nearCenter = true
			end
		end
		if not nearCenter and not data.Boss and typeof(data.Center) == "Vector3" then
			local radius = tonumber(data.Radius)
			table.insert(list, {
				ZoneId = data.ZoneId,
				Position = data.Center,
				Kind = "Event",
				Label = data.Name,
				Description = data.Objective,
				Radius = if radius and radius <= 120 then radius else nil,
			})
		end
		for _, m in markers do
			if typeof(m.Position) == "Vector3" and m.Kind ~= "Boss" then
				table.insert(list, {
					ZoneId = data.ZoneId,
					Position = m.Position,
					Kind = if m.Kind == "EventElite" then "EventElite" else "Event",
					Label = m.Label or data.Name,
					Description = `{data.Name}: {data.Objective}`,
				})
			end
		end
	end
	pcall(kit.SetExtraMarkers, "WorldEvents", list)
end

----------------------------------------------------------------------------------------------------
-- Golden nameplates
----------------------------------------------------------------------------------------------------

local function addPlate(model: Instance)
	if not model:IsA("Model") or plates[model] then
		return
	end
	local root = model:WaitForChild("HumanoidRootPart", 5)
	if not root or not root:IsA("BasePart") or not model.Parent then
		return
	end
	local height = root.Size.Y
	local gui = Instance.new("BillboardGui")
	gui.Name = "EventNameplate"
	gui.Adornee = root
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 260
	gui.Size = UDim2.fromOffset(240, 42)
	gui.StudsOffset = Vector3.new(0, height / 2 + 3.4, 0)
	local name = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 22),
		Text = `★ {tostring(model:GetAttribute("EventNamed") or model.Name)} ★`,
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = NAMED_GOLD,
		TextStrokeColor3 = Color3.fromRGB(60, 34, 0),
		TextStrokeTransparency = 0.1,
		Parent = gui,
	})
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 250, 220), Color3.fromRGB(240, 180, 60)),
		Rotation = 90,
		Parent = name,
	})
	local title = model:GetAttribute("EventTitle")
	if type(title) == "string" and title ~= "" then
		UiKit.Label({
			Position = UDim2.fromOffset(0, 22),
			Size = UDim2.new(1, 0, 0, 16),
			Text = title,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Color3.fromRGB(255, 226, 170),
			TextStrokeColor3 = Color3.new(0, 0, 0),
			TextStrokeTransparency = 0.35,
			Parent = gui,
		})
	end
	gui.Parent = model
	plates[model] = gui
	-- a golden outline so it reads as special from the iso camera
	local outline = Instance.new("Highlight")
	outline.Name = "EventGlow"
	outline.FillTransparency = 1
	outline.OutlineColor = NAMED_GOLD
	outline.OutlineTransparency = 0.25
	outline.DepthMode = Enum.HighlightDepthMode.Occluded
	outline.Adornee = model
	outline.Parent = model
end

local function removePlate(model: Instance)
	local gui = plates[model :: Model]
	if gui then
		gui:Destroy()
		plates[model :: Model] = nil
	end
end

----------------------------------------------------------------------------------------------------
-- F prompt
----------------------------------------------------------------------------------------------------

local function buildPrompt()
	local gui = OnlineUi.Gui("OnlineEventPrompt", 31)
	local button = UiKit.Create("TextButton", {
		Name = "Prompt",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -244),
		Size = UDim2.fromOffset(0, 40),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.15,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = gui,
	}, {
		UiKit.Corner(10),
		UiKit.Stroke(GOLD_DEEP, 1.5),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 14) }),
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	UiKit.AutoScale(button, 820)
	local key = UiKit.Create("Frame", { LayoutOrder = 1, Size = UDim2.fromOffset(28, 28), BackgroundColor3 = GOLD, Parent = button }, { UiKit.Corner(6) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "›" else Keybinds.ActionLabel(player, "Interact"),
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = INK,
		Parent = key,
	})
	promptLabel = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.fromOffset(0, 28),
		AutomaticSize = Enum.AutomaticSize.X,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Theme.Text,
		RichText = true,
		Text = "",
		Parent = button,
	})
	promptButton = button
end

local function interact()
	local target = promptTarget
	if not target or not target.Parent then
		return
	end
	local uid = target:GetAttribute("EventUid")
	local objectId = target:GetAttribute("ObjectId")
	if type(uid) == "string" and type(objectId) == "string" then
		lastSend = os.clock()
		OnlineClient.Send("EventInteract", uid, objectId)
		OnlineUi.Sound("ui_click")
		promptButton.Size = UDim2.fromOffset(0, 44)
		TweenService:Create(promptButton, OnlineUi.FAST, { Size = UDim2.fromOffset(0, 40) }):Play()
	end
end

local function nearestObject(): BasePart?
	local root = rootPart()
	if not root or not inWorld() then
		return nil
	end
	local best, bestDistance = nil, math.huge
	for _, part in CollectionService:GetTagged(OBJECT_TAG) do
		if part:IsA("BasePart") and part:GetAttribute("Usable") == true then
			local range = tonumber(part:GetAttribute("Range")) or 12
			local d = flatDistance(root.Position, part.Position)
			if d <= range and d < bestDistance then
				best, bestDistance = part, d
			end
		end
	end
	return best
end

local promptClock = 0
local function updatePrompt(dt: number)
	promptClock += dt
	if promptClock >= 0.1 then
		promptClock = 0
		local target = nearestObject()
		if target then
			local view = npcs()
			if view and type(view.Nearest) == "function" then
				local ok, id = pcall(view.Nearest)
				if ok and id then
					target = nil -- an NPC in range takes F
				end
			end
		end
		if target ~= promptTarget then
			promptTarget = target
		end
		if target then
			promptLabel.Text = `<font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(tostring(target:GetAttribute("Verb") or "Use"))}</font>`
		end
		promptButton.Visible = target ~= nil
	end
	if holding and promptTarget and os.clock() - lastSend >= HOLD_REPEAT then
		interact()
	end
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onEvent(data: any)
	if type(data) ~= "table" or type(data.Uid) ~= "string" then
		return
	end
	local old = events[data.Uid]
	events[data.Uid] = data
	if not rings[data.Uid] or (old and old.Radius ~= data.Radius) then
		makeRing(data.Uid, data)
	end
	if old and old.Phase ~= data.Phase then
		if data.Phase == "Active" and old.Phase == "Announce" and not data.Boss then
			OnlineUi.Sound("door")
		elseif data.Phase == "Ended" then
			OnlineUi.Sound(if data.Result == "Success" then "room_clear" else "downed")
		end
	end
	if data.Phase == "Ended" then
		local uid = data.Uid
		task.delay(FADE_AFTER_END, function()
			local current = events[uid]
			if current and current.Phase == "Ended" then
				events[uid] = nil
				destroyRing(uid)
				refreshCards()
				publishMarkers()
			end
		end)
	end
	refreshCards()
	publishMarkers()
end

local function onGone(data: any)
	if type(data) ~= "table" or type(data.Uid) ~= "string" then
		return
	end
	events[data.Uid] = nil
	destroyRing(data.Uid)
	refreshCards()
	publishMarkers()
end

local function clearAll()
	for uid in events do
		destroyRing(uid)
	end
	table.clear(events)
	refreshCards()
	publishMarkers()
	closePopup()
end

function WorldEventUi.Get(uid: string): any?
	return events[uid]
end

function WorldEventUi.Start()
	if started then
		return
	end
	started = true
	local gui = OnlineUi.Gui("OnlineEvents", 7)
	trackerRoot = UiKit.Create("Frame", {
		Name = "EventTracker",
		-- the left column under the boss line and the Agora button: the centre of the screen stays clear for aiming
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0, 16, 0, 136),
		Size = UDim2.fromOffset(CARD_WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), HorizontalAlignment = Enum.HorizontalAlignment.Left }) })
	UiKit.AutoScale(trackerRoot, 1000) -- compact, but its 11-12 px lines must stay legible at 768 p
	OnlineUi.PassThrough(gui)
	buildBanner()
	OnlineUi.PassThrough(bannerGui)
	popupGui = OnlineUi.Gui("OnlineEventReward", 34)
	buildPrompt()

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "WorldEvent" then
			onEvent(data)
		elseif kind == "WorldEventGone" then
			onGone(data)
		elseif kind == "WorldEventAnnounce" then
			onAnnounce(data)
		elseif kind == "WorldEventReward" then
			if type(data) == "table" then
				showReward(data)
			end
		elseif kind == "InWorld" and data ~= true then
			clearAll()
		end
	end)

	for _, model in CollectionService:GetTagged(NAMED_TAG) do
		task.spawn(addPlate, model)
	end
	CollectionService:GetInstanceAddedSignal(NAMED_TAG):Connect(function(model)
		task.spawn(addPlate, model)
	end)
	CollectionService:GetInstanceRemovedSignal(NAMED_TAG):Connect(removePlate)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not Keybinds.Pressed("Interact", input.KeyCode) or not inWorld() then
			return
		end
		if not OnlineUi.KeysAllowed(input, gameProcessed) or not promptTarget then
			return
		end
		holding = true
		interact()
	end)
	UserInputService.InputEnded:Connect(function(input)
		if Keybinds.Pressed("Interact", input.KeyCode) then
			holding = false
		end
	end)
	promptButton.Activated:Connect(interact)

	local markerClock = 0
	local timerClock = 0.2
	RunService.RenderStepped:Connect(function(dt: number)
		if next(rings) ~= nil then
			local ok, err = pcall(stepRings, dt)
			if not ok then
				warn(`[WorldEventUi] rings: {err}`)
			end
		end
		updatePrompt(dt)
		-- the card timers read whole seconds: 5 Hz is plenty (and nothing at all without cards)
		timerClock += dt
		if timerClock >= 0.2 and next(cards) ~= nil then
			timerClock = 0
			tickTimers()
		end
		markerClock += dt
		if markerClock >= 1 then
			markerClock = 0
			-- re-sort the cards by distance now and then (you walk between events)
			if next(events) ~= nil then
				refreshCards()
			end
		end
	end)
end

return WorldEventUi
