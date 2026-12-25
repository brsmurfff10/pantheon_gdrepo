-- Pantheon Online NPC dialogs (builder E1): the cinematic conversation box, and the NPC world view (NpcView: figures,
-- nameplates, quest marks, F / click to talk), which it starts.
--  * OnlineEvent "Dialog" { NpcId, Name, Title, Role, Portrait = { Kind, Id, Glyph, Color }, Lines, Choices = { { Id,
--    Text, Icon?, Kind? } }, Quest? } opens / replaces the conversation; { NpcId, Close = true } closes it.
--  * Letterbox bars slide in; the box at the bottom shows the portrait (IconKit "Npc" / "Champion" key, the glyph as
--    fallback), name, title and the lines one at a time in a typewriter (click / Enter / F to finish a line or go
--    to the next). The choices appear after the last line, as numbered buttons (keys 1-9). A quest offer or turn-in
--    (payload Quest) shows its card beside the box: objectives and rewards.
--  * Choosing sends OnlineAction DialogChoice(npcId, choiceId); the close button / Backspace sends DialogClose.
--  * OnlineEvent "OpenScreen" { Screen = "Stash" } sends OpenStash (InventoryService opens the stash window);
--    "Abilities" is AbilitiesUi's (builder A2) to answer.
-- DialogUi.IsOpen() -> boolean, DialogUi.Close().

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local NpcView: any = nil
do
	local ok, result = pcall(function()
		return require(script.Parent:WaitForChild("NpcView"))
	end)
	if ok then
		NpcView = result
	else
		warn(`[DialogUi] NpcView failed to load: {result}`)
	end
end

local DialogUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local CHARS_PER_SECOND = 55
local MAX_CHOICES = 9
local BAR = 0.1 -- letterbox bar height (screen fraction)
local SLIDE = TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local QUEST_HOME = UDim2.new(0, 0, 0, -70)

local KIND_COLORS = {
	Offer = GOLD, Accept = Color3.fromRGB(110, 230, 120), TurnIn = GOLD, Complete = Color3.fromRGB(110, 230, 120),
	Talk = Color3.fromRGB(130, 200, 255), Progress = Theme.Subtext, Leave = Theme.Subtext,
	Shop = GOLD, OpenScreen = Color3.fromRGB(200, 160, 255), Stash = Color3.fromRGB(255, 170, 70),
	Ask = Color3.fromRGB(170, 210, 255), Decline = Theme.Subtext, Locked = Color3.fromRGB(150, 146, 156),
}

local function getIconKit(): any
	local module = script.Parent:FindFirstChild("IconKit")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local gui: ScreenGui
local topBar: Frame
local bottomBar: Frame
local box: Frame
local portraitFrame: Frame
local portraitImage: ImageLabel
local nameLabel: TextLabel
local titleLabel: TextLabel
local textLabel: TextLabel
local moreLabel: TextLabel
local choiceList: Frame
local questCard: Frame
local questRefs: any = {}

local current: any = nil -- the payload being shown
local lineIndex = 1
local typing = false
local typedAt = 0
local choiceButtons: { TextButton } = {}
local openFlag = false

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function buildBars()
	topBar = UiKit.Create("Frame", {
		Name = "TopBar",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 0),
		Size = UDim2.fromScale(1, BAR),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Parent = gui,
	})
	bottomBar = UiKit.Create("Frame", {
		Name = "BottomBar",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, BAR),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Parent = gui,
	})
end

local function buildBox()
	box = OnlineUi.Window({
		Name = "DialogBox",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -26),
		Size = UDim2.fromOffset(860, 196),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(box, 820, nil, UiKit.PhoneFloor)
	-- portrait medallion, breaking out of the top-left corner
	portraitFrame = UiKit.Create("Frame", {
		Name = "Portrait",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(22, 6),
		Size = UDim2.fromOffset(118, 118),
		BackgroundColor3 = OnlineUi.CellOff,
		ZIndex = 3,
		Parent = box,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(120, 110, 140)),
			Rotation = 90,
		}),
	})
	local ring = UiKit.Stroke(GOLD, 3)
	ring.Parent = portraitFrame
	portraitImage = UiKit.Create("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.86, 0.86),
		BackgroundTransparency = 1,
		ZIndex = 4,
		Parent = portraitFrame,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	nameLabel = UiKit.Label({
		Position = UDim2.fromOffset(160, 14),
		Size = UDim2.new(1, -220, 0, 28),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = box,
	})
	nameLabel.FontFace = OnlineUi.Display
	nameLabel.TextStrokeColor3 = OnlineUi.Ink
	nameLabel.TextStrokeTransparency = 0.5
	titleLabel = UiKit.Label({
		Position = UDim2.fromOffset(160, 42),
		Size = UDim2.new(1, -220, 0, 18),
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = box,
	})
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(160, 66),
		Size = UDim2.new(1, -190, 0, 1),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Parent = box,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
		}),
	})
	textLabel = UiKit.Label({
		Position = UDim2.fromOffset(160, 76),
		Size = UDim2.new(1, -196, 1, -96),
		Font = Enum.Font.GothamMedium,
		TextSize = 19,
		TextColor3 = Theme.Text,
		TextWrapped = true,
		RichText = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		LineHeight = 1.12,
		Parent = box,
	})
	moreLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -10),
		Size = UDim2.fromOffset(120, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "click to continue ▼",
		Visible = false,
		Parent = box,
	})
	OnlineUi.CloseButton(box, function()
		DialogUi.Close()
	end)
	-- a click anywhere on the box finishes the line / goes on
	local catcher = UiKit.Create("TextButton", {
		Name = "Advance",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		ZIndex = 0,
		Parent = box,
	})
	catcher.Activated:Connect(function()
		DialogUi.Advance()
	end)

	-- inside the box (so the box's UIScale scales them too), above its right end
	choiceList = UiKit.Create("Frame", {
		Name = "Choices",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 0, -14),
		Size = UDim2.fromOffset(400, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Visible = false,
		Parent = box,
	}, {
		UiKit.Create("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 6),
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
		}),
	})
end

local function buildQuestCard()
	-- inside the box, above its left end (clear of the portrait)
	questCard = OnlineUi.Window({
		Name = "QuestCard",
		AnchorPoint = Vector2.new(0, 1),
		Position = QUEST_HOME,
		Size = UDim2.fromOffset(360, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		Parent = box,
	})
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0, 14),
		PaddingBottom = UDim.new(0, 14),
		PaddingLeft = UDim.new(0, 16),
		PaddingRight = UDim.new(0, 16),
		Parent = questCard,
	})
	UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6), Parent = questCard })
	questRefs.Kicker = UiKit.Label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 14),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = questCard,
	})
	questRefs.Name = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = questCard,
	})
	questRefs.Summary = UiKit.Label({
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = questCard,
	})
	questRefs.Objectives = UiKit.Label({
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextWrapped = true,
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = questCard,
	})
	questRefs.RewardsTitle = UiKit.Label({
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 16),
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		Text = "REWARDS",
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = questCard,
	})
	-- the rewards as icon chips (DialogUi.RewardChips)
	questRefs.Rewards = UiKit.Create("Frame", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = questCard,
	})
end

----------------------------------------------------------------------------------------------------
-- Rewards text (shared with QuestUi through DialogUi.RewardsText)
----------------------------------------------------------------------------------------------------

local function prettyRune(id: any): string
	return OnlineUi.Prettify(id) .. " Rune"
end

function DialogUi.RewardsText(rewards: any): string
	if type(rewards) ~= "table" then
		return ""
	end
	local parts = {}
	if tonumber(rewards.Xp) then
		table.insert(parts, `<font color="{OnlineUi.Hex(OnlineUi.Xp)}">◆ {OnlineUi.Commas(rewards.Xp)} XP</font>`)
	end
	if tonumber(rewards.Gold) then
		table.insert(parts, `<font color="{OnlineUi.Hex(GOLD)}">● {OnlineUi.Commas(rewards.Gold)} gold</font>`)
	end
	if type(rewards.Item) == "table" then
		local color = OnlineUi.Hex(OnlineUi.RarityColor(rewards.Item.Rarity))
		local text = rewards.Item.Name or rewards.Item.Text or (tostring(rewards.Item.Rarity) .. " item")
		table.insert(parts, `<font color="{color}">◆ {OnlineUi.EscapeRich(text)}</font>`)
	end
	if type(rewards.Echo) == "table" then
		table.insert(parts, `<font color="#8CE0FF">❖ Echo: {OnlineUi.EscapeRich(tostring(rewards.Echo.Name or rewards.Echo.Id))}</font>`)
	end
	if type(rewards.Runes) == "table" then
		for _, rune in rewards.Runes do
			local count = tonumber(rune.Count) or 1
			table.insert(parts, `<font color="#FF9E6B">◈ {if count > 1 then count .. "× " else ""}{OnlineUi.EscapeRich(prettyRune(rune.Id))}</font>`)
		end
	end
	if tonumber(rewards.Essence) then
		table.insert(parts, `<font color="#9AF0C8">◇ {OnlineUi.Commas(rewards.Essence)} Essence</font>`)
	end
	if type(rewards.Shards) == "table" then -- Forge shards (wave 9 weekly contracts)
		local names = { Dust = "Arcane Dust", Shard = "Veiled Shard", Ember = "Godforged Ember" }
		for _, shard in rewards.Shards do
			if type(shard) == "table" and tonumber(shard.Count) then
				table.insert(parts, `<font color="#B48CFF">✦ {shard.Count} {OnlineUi.EscapeRich(names[shard.Id] or tostring(shard.Id))}</font>`)
			end
		end
	end
	if type(rewards.Lore) == "table" then -- main story Codex page
		table.insert(parts, `<font color="#FFCE54">★ Codex: {OnlineUi.EscapeRich(tostring(rewards.Lore.Title or rewards.Lore.Id))}</font>`)
	end
	if type(rewards.Mount) == "table" then
		table.insert(parts, `<font color="#F0C27A">♞ Mount: {OnlineUi.EscapeRich(tostring(rewards.Mount.Name or rewards.Mount.Id))}</font>`)
	end
	return table.concat(parts, "    ")
end

-- One reward chip: an icon (IconKit kind/id, or a glyph badge) and a label.
local function chip(parent: Instance, order: number, kind: string?, id: string?, glyph: string, color: Color3, text: string, size: number)
	local frame = UiKit.Create("Frame", {
		Name = "Chip" .. order,
		LayoutOrder = order,
		Size = UDim2.fromOffset(0, size + 6),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(28, 22, 20),
		BackgroundTransparency = 0.25,
		Parent = parent,
	}, {
		UiKit.Corner(3),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 8) }),
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 5),
		}),
	})
	UiKit.Stroke(color, 1).Parent = frame
	local icon = UiKit.Create("ImageLabel", {
		LayoutOrder = 1,
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = Color3.new(color.R * 0.3, color.G * 0.3, color.B * 0.3),
		BackgroundTransparency = 0,
		ScaleType = Enum.ScaleType.Fit,
		Parent = frame,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local kit = getIconKit()
	local shown = false
	if kit and kind and id and type(kit.Set) == "function" then
		local ok, result = pcall(kit.Set, icon, kind, id, glyph, color)
		shown = ok and result == true
	end
	if shown then
		icon.BackgroundTransparency = 1
	elseif not icon:FindFirstChild("IconFallback") then
		local fallback = UiKit.Label({
			Name = "IconFallback",
			Size = UDim2.fromScale(1, 1),
			Text = glyph,
			Font = Enum.Font.GothamBlack,
			TextScaled = true,
			TextColor3 = color,
			Parent = icon,
		})
		UiKit.Padding(3).Parent = fallback
	end
	UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.fromOffset(0, size),
		AutomaticSize = Enum.AutomaticSize.X,
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = math.max(12, math.floor(size * 0.6)),
		TextColor3 = color,
		Parent = frame,
	})
	return frame
end

-- Fills `parent` (a Frame) with the rewards as icon chips, wrapping; clears what was there. Shared with QuestUi.
function DialogUi.RewardChips(parent: Instance, rewards: any, size: number?)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") or child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	if type(rewards) ~= "table" then
		return 0
	end
	local s = size or 22
	local layout = UiKit.Create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 6),
		Parent = parent,
	})
	pcall(function()
		(layout :: any).Wraps = true
	end)
	local n = 0
	local function add(kind: string?, id: string?, glyph: string, color: Color3, text: string)
		n += 1
		chip(parent, n, kind, id, glyph, color, text, s)
	end
	if tonumber(rewards.Xp) then
		add(nil, nil, "XP", OnlineUi.Xp, `{OnlineUi.Commas(rewards.Xp)} XP`)
	end
	if tonumber(rewards.Gold) then
		add("Currency", "Gold", "G", GOLD, `{OnlineUi.Commas(rewards.Gold)} gold`)
	end
	if tonumber(rewards.Essence) then
		add("Currency", "Essence", "E", Color3.fromRGB(154, 240, 200), `{OnlineUi.Commas(rewards.Essence)} Essence`)
	end
	if type(rewards.Item) == "table" then
		local color = OnlineUi.RarityColor(rewards.Item.Rarity)
		local glyph = if type(OnlineUi.SlotGlyph) == "function" then OnlineUi.SlotGlyph(rewards.Item.Slot) else "◆"
		add(nil, nil, glyph, color, tostring(rewards.Item.Name or rewards.Item.Text or (tostring(rewards.Item.Rarity) .. " item")))
	end
	if type(rewards.Echo) == "table" then
		add("Ability", tostring(rewards.Echo.Id), "E", Color3.fromRGB(140, 224, 255), `Echo: {tostring(rewards.Echo.Name or rewards.Echo.Id)}`)
	end
	if type(rewards.Runes) == "table" then
		for _, rune in rewards.Runes do
			local count = tonumber(rune.Count) or 1
			add("Rune", tostring(rune.Id), "R", Color3.fromRGB(255, 158, 107), `{if count > 1 then count .. "× " else ""}{prettyRune(rune.Id)}`)
		end
	end
	if type(rewards.Lore) == "table" then -- main story Codex page
		add(nil, nil, "★", GOLD, `Codex: {tostring(rewards.Lore.Title or rewards.Lore.Id)}`)
	end
	if type(rewards.Mount) == "table" then
		add(nil, nil, "♞", Color3.fromRGB(240, 194, 122), `Mount: {tostring(rewards.Mount.Name or rewards.Mount.Id)}`)
	end
	return n
end

local function showQuestCard(quest: any, kind: string?)
	if type(quest) ~= "table" then
		questCard.Visible = false
		return
	end
	local isBounty = quest.Kind == "Bounty"
	local kicker = if kind == "TurnIn" or quest.Ready then "QUEST COMPLETE" elseif kind == "Offer" then (if isBounty then "BOUNTY" elseif quest.Kind == "Side" then "SIDE QUEST" else "NEW QUEST") else "QUEST"
	local series = if type(quest.Chapter) == "string" then quest.Chapter elseif type(quest.Line) == "string" then quest.Line else nil
	questRefs.Kicker.Text = `{kicker}  ·  LEVEL {tonumber(quest.Level) or 1}` .. (if series then `\n{string.upper(series)}` else "")
	questRefs.Name.Text = tostring(quest.Name or "")
	questRefs.Name.TextColor3 = if isBounty then Color3.fromRGB(120, 220, 200) elseif quest.Kind == "Side" then Color3.fromRGB(150, 210, 255) else GOLD
	questRefs.Summary.Text = tostring(quest.Summary or "")
	local lines = {}
	for _, objective in (if type(quest.Objectives) == "table" then quest.Objectives else {}) do
		local need = tonumber(objective.Need) or 1
		local count = if need > 1 then ` ({tonumber(objective.Have) or 0}/{need})` else ""
		local mark = if objective.Done then '<font color="#6EE678">◆</font>' else "◇"
		table.insert(lines, `{mark} {OnlineUi.EscapeRich(tostring(objective.Text or ""))}{count}`)
	end
	if kind == "Offer" and #lines > 0 then
		table.insert(lines, 1, '<font color="#A89C88">OBJECTIVES</font>')
	end
	questRefs.Objectives.Text = table.concat(lines, "\n")
	local count = DialogUi.RewardChips(questRefs.Rewards, quest.Rewards, 22)
	questRefs.RewardsTitle.Visible = count > 0
	questRefs.Rewards.Visible = count > 0
	if not questCard.Visible then
		questCard.Position = QUEST_HOME + UDim2.fromOffset(-40, 0)
		questCard.Visible = true
		TweenService:Create(questCard, SLIDE, { Position = QUEST_HOME }):Play()
	end
end

----------------------------------------------------------------------------------------------------
-- Portrait
----------------------------------------------------------------------------------------------------

local function setPortrait(payload: any)
	local p = if type(payload.Portrait) == "table" then payload.Portrait else {}
	local color = if typeof(p.Color) == "Color3" then p.Color else GOLD
	portraitFrame.BackgroundColor3 = Color3.new(color.R * 0.25, color.G * 0.25, color.B * 0.25)
	local stroke = portraitFrame:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = color
	end
	portraitImage.Image = ""
	local glyph = portraitImage:FindFirstChild("Glyph")
	if glyph then
		glyph:Destroy()
	end
	local kind = if p.Kind == "Champion" then "Champion" else "Npc"
	local fallback = if type(p.Glyph) == "string" then p.Glyph else string.sub(tostring(payload.Name or "?"), 1, 1)
	if NpcView and type(NpcView.SetIcon) == "function" then
		NpcView.SetIcon(portraitImage, kind, tostring(p.Id or payload.NpcId or ""), fallback, color)
	end
end

----------------------------------------------------------------------------------------------------
-- Flow
----------------------------------------------------------------------------------------------------

local function clearChoices()
	for _, button in choiceButtons do
		button:Destroy()
	end
	table.clear(choiceButtons)
	choiceList.Visible = false
end

local function choose(index: number)
	if not current or typing then
		return
	end
	local choices = current.Choices
	local choice = type(choices) == "table" and choices[index]
	if not choice then
		return
	end
	OnlineUi.Sound("ui_click")
	OnlineClient.Send("DialogChoice", current.NpcId, choice.Id)
	-- dim while the server answers (the next "Dialog" replaces them)
	for _, button in choiceButtons do
		button.Active = false
		button.AutoButtonColor = false
		button.BackgroundTransparency = 0.6
	end
end

local function showChoices()
	clearChoices()
	local choices = if current and type(current.Choices) == "table" then current.Choices else {}
	for i, choice in choices do
		if i > MAX_CHOICES then
			break
		end
		local color = KIND_COLORS[choice.Kind] or Theme.Text
		local button = UiKit.Create("TextButton", {
			Name = "Choice" .. i,
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 38),
			BackgroundColor3 = Color3.fromRGB(34, 27, 24),
			BackgroundTransparency = 0.12,
			AutoButtonColor = false,
			Text = "",
			Parent = choiceList,
		}, { UiKit.Corner(3), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
		OnlineUi.Plate(button, OnlineUi.GoldDeep) -- a carved choice plate
		UiKit.Label({
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.fromOffset(22, 38),
			Text = tostring(i),
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextColor3 = Theme.Subtext,
			Parent = button,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(34, 0),
			Size = UDim2.fromOffset(22, 38),
			Text = tostring(choice.Icon or "›"),
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextColor3 = color,
			Parent = button,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(62, 0),
			Size = UDim2.new(1, -72, 1, 0),
			Text = tostring(choice.Text or ""),
			Font = Enum.Font.GothamBold,
			TextSize = 15,
			TextColor3 = if choice.Kind == "Leave" then Theme.Subtext else Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = button,
		})
		button.MouseEnter:Connect(function()
			TweenService:Create(button, OnlineUi.FAST, { BackgroundColor3 = Color3.fromRGB(70, 54, 36) }):Play()
		end)
		button.MouseLeave:Connect(function()
			TweenService:Create(button, OnlineUi.FAST, { BackgroundColor3 = Color3.fromRGB(34, 27, 24) }):Play()
		end)
		button.Activated:Connect(function()
			choose(i)
		end)
		-- slide in, staggered
		button.Position = UDim2.fromOffset(30, 0)
		table.insert(choiceButtons, button)
	end
	choiceList.Visible = #choiceButtons > 0
end

local function lines(): { string }
	return if current and type(current.Lines) == "table" then current.Lines else {}
end

local function showLine(index: number)
	lineIndex = index
	local text = tostring(lines()[index] or "")
	textLabel.Text = OnlineUi.EscapeRich(text)
	textLabel.MaxVisibleGraphemes = 0
	typing = true
	typedAt = os.clock()
	moreLabel.Visible = false
	clearChoices()
end

local function finishLine()
	typing = false
	textLabel.MaxVisibleGraphemes = -1
	local last = lineIndex >= #lines()
	moreLabel.Visible = not last
	if last then
		showChoices()
	end
end

function DialogUi.Advance()
	if not current then
		return
	end
	if typing then
		finishLine()
	elseif lineIndex < #lines() then
		OnlineUi.Sound("ui_click")
		showLine(lineIndex + 1)
	end
end

local function setOpen(open: boolean)
	if open == openFlag then
		return
	end
	openFlag = open
	-- the letterbox owns the screen: the HUD steps out instead of bleeding over the bars
	OnlineUi.HideHud("Dialog", open)
	if open then
		box.Visible = true
		local home = UDim2.new(0.5, 0, 1, -26)
		box.Position = home + UDim2.fromOffset(0, 60)
		TweenService:Create(box, SLIDE, { Position = home }):Play()
		TweenService:Create(topBar, SLIDE, { Position = UDim2.fromScale(0, BAR) }):Play()
		TweenService:Create(bottomBar, SLIDE, { Position = UDim2.fromScale(0, 1 - BAR) }):Play()
	else
		box.Visible = false
		questCard.Visible = false
		clearChoices()
		TweenService:Create(topBar, SLIDE, { Position = UDim2.fromScale(0, 0) }):Play()
		TweenService:Create(bottomBar, SLIDE, { Position = UDim2.fromScale(0, 1) }):Play()
	end
end

local function show(payload: any)
	current = payload
	nameLabel.Text = tostring(payload.Name or "")
	titleLabel.Text = tostring(payload.Title or "")
	setPortrait(payload)
	local questKind = nil
	if type(payload.Choices) == "table" then
		for _, choice in payload.Choices do
			if choice.Kind == "Accept" then
				questKind = "Offer"
			elseif choice.Kind == "Complete" then
				questKind = "TurnIn"
			end
		end
	end
	showQuestCard(payload.Quest, questKind)
	setOpen(true)
	if NpcView then
		NpcView.SetDialogNpc(payload.NpcId)
	end
	showLine(1)
end

function DialogUi.Close()
	if current then
		OnlineClient.Send("DialogClose")
	end
	current = nil
	typing = false
	setOpen(false)
	if NpcView then
		NpcView.SetDialogNpc(nil)
	end
end

function DialogUi.IsOpen(): boolean
	return openFlag
end

local function onEvent(kind: string, data: any)
	if kind == "Dialog" then
		if type(data) ~= "table" then
			return
		end
		if data.Close then
			if current and (data.NpcId == nil or data.NpcId == current.NpcId) then
				current = nil
				DialogUi.Close()
			end
			return
		end
		show(data)
	elseif kind == "OpenScreen" then
		if type(data) == "table" and data.Screen == "Stash" then
			OnlineClient.Send("OpenStash")
		end
	elseif kind == "InWorld" then
		if data ~= true then
			current = nil
			DialogUi.Close()
		end
	end
end

function DialogUi.Start()
	gui = OnlineUi.Gui("OnlineDialog", 36)
	buildBars()
	buildBox()
	buildQuestCard()
	if NpcView then
		local ok, err = pcall(NpcView.Start)
		if not ok then
			warn(`[DialogUi] NpcView.Start failed: {err}`)
		end
	end
	OnlineClient.Changed:Connect(onEvent)
	RunService.RenderStepped:Connect(function()
		if typing then
			local count = math.floor((os.clock() - typedAt) * CHARS_PER_SECOND)
			local total = utf8.len(textLabel.ContentText) or #textLabel.ContentText
			if count >= total then
				finishLine()
			else
				textLabel.MaxVisibleGraphemes = count
			end
		end
		if moreLabel.Visible then
			moreLabel.TextTransparency = 0.35 + math.sin(os.clock() * 5) * 0.35
		end
		-- choices slide in after the line
		for i, button in choiceButtons do
			local target = UDim2.fromOffset(0, 0)
			if button.Position ~= target then
				local p = button.Position.X.Offset
				button.Position = UDim2.fromOffset(math.max(p - 4 - i * 0.2, 0), 0)
			end
		end
	end)
	local function onKeyBegan(input: any, gameProcessed: boolean)
		if not current or gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter or Keybinds.Pressed("Interact", key) then
			DialogUi.Advance()
		elseif key == Enum.KeyCode.Backspace then
			DialogUi.Close()
		else
			local numbers = {
				[Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3, [Enum.KeyCode.Four] = 4,
				[Enum.KeyCode.Five] = 5, [Enum.KeyCode.Six] = 6, [Enum.KeyCode.Seven] = 7, [Enum.KeyCode.Eight] = 8,
				[Enum.KeyCode.Nine] = 9,
			}
			local n = numbers[key]
			if n then
				if typing or lineIndex < #lines() then
					-- skip to the choices
					showLine(#lines())
					finishLine()
				else
					choose(n)
				end
			end
		end
	end
	UserInputService.InputBegan:Connect(onKeyBegan)
	-- touch buttons (Online/TouchHud) press actions through Keybinds.Press
	Keybinds.VirtualBegan:Connect(function(input)
		onKeyBegan(input, false)
	end)
	-- walking away closes the box (the server closes the conversation too)
	task.spawn(function()
		while true do
			task.wait(0.5)
			if current and NpcView then
				local at = NpcView.Position(current.NpcId)
				local character = player.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				if at and root and root:IsA("BasePart") then
					local d = root.Position - at
					if Vector3.new(d.X, 0, d.Z).Magnitude > 22 then
						DialogUi.Close()
					end
				end
			end
		end
	end)
end

return DialogUi
