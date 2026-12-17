-- Champion Mastery on the client (roblox/TRIALS.md "Mastery"; numbers from Shared/Trials/Mastery):
--  * Badge(card, championId)     a level badge on a champion picker card (tier-coloured; gold frame at Lv10);
--                                clicking it opens the mastery panel for that champion.
--  * CardButton(card, getter)    a "MASTERY LV n" button on the Trials party screen's champion card.
--  * AttachRunEnd(panel, root)   adds the mastery strip to the run-end panel: XP gained with a filling bar, the
--                                breakdown, and a level-up banner listing the unlocks.
--  * OpenPanel(championId?)      the mastery panel: level, XP bar, effect tint, the reward track.
--  * The Chosen Start offer (TrialEvent "MasteryOffer"): 3 compact Aspect cards on the left during a run.
-- Mastery XP comes from the player attributes MasteryXp_<championId> (server-mirrored), so badges are right as soon
-- as the profile loads; run awards come as TrialEvent "MasteryAward". The module wires itself up on first use
-- (no ClientMain wiring needed; Start() is there if one is wanted).
-- Studio: require(...Controllers.Trials.MasteryUi).DebugPreview("Panel" | "Offer" | "Award" | "Clear").

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))
local Mastery = require(Shared:WaitForChild("Trials"):WaitForChild("Mastery"))
local Boons = require(Shared:WaitForChild("Trials"):WaitForChild("Boons"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))

local Theme = UiKit.Theme
local INK = Color3.fromRGB(16, 12, 30)
local ICHOR = Color3.fromRGB(255, 214, 120)
local GOLD = Mastery.GoldColor
local POP = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FAST = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local MasteryUi = {}

local player = Players.LocalPlayer
local gui: ScreenGui? = nil
local wired = false
local TrialEvent: RemoteEvent? = nil
local TrialAction: RemoteEvent? = nil

local badges: { { Refresh: () -> (), Alive: () -> boolean } } = {}
local panelRefs: any = nil
local panelChampion: string? = nil
local offerRefs: any = nil
local endRefs: any = nil
local lastAward: any = nil
local lastAwardAt = 0
local awardPlayed = false
local playGeneration = 0
local previewXp: { [string]: number } = {} -- DebugPreview only (no attributes in edit mode)

----------------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------------

local function xpOf(championId: string?): number
	if not championId then
		return 0
	end
	if previewXp[championId] then
		return previewXp[championId]
	end
	local value = player and player:GetAttribute(Mastery.XpAttribute(championId))
	return if typeof(value) == "number" then value else 0
end

local function tintOf(championId: string): string
	local value = player and player:GetAttribute(Mastery.TintAttribute(championId))
	return if typeof(value) == "string" and Mastery.Tints[value] then value else "Default"
end

local function championName(championId: string?): string
	local champion = ChampionDefinitions[championId or ""]
	return if champion and champion.DisplayName then champion.DisplayName else tostring(championId or "?")
end

local function playableChampions(): { string }
	local list = {}
	for id, champion in ChampionDefinitions do
		if type(champion) == "table" and champion.Playable then
			table.insert(list, id)
		end
	end
	table.sort(list, function(a, b)
		return championName(a) < championName(b)
	end)
	return list
end

local function hasSignature(championId: string): boolean
	return #Boons.ForChampion(championId) > 0
end

local function xpText(xp: number): string
	local _, into, need = Mastery.Progress(xp)
	if need <= 0 then
		return "MAX LEVEL"
	end
	return string.format("%d / %d XP", into, need)
end

local function send(action: string, ...)
	if TrialAction then
		TrialAction:FireServer(action, ...)
	end
end

----------------------------------------------------------------------------------------------------
-- Building blocks
----------------------------------------------------------------------------------------------------

local function round(): UICorner
	return UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) })
end

local function ensureGui(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local parent: Instance = if player then player:WaitForChild("PlayerGui") else game:GetService("StarterGui")
	gui = UiKit.Create("ScreenGui", {
		Name = "MasteryUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 34, -- over the main menu (30) and the Trials screens (32), under the game menu (40)
		Archivable = player ~= nil,
		Parent = parent,
	})
	return gui :: ScreenGui
end

-- A bar: background frame + fill frame (+ centred text label).
local function makeBar(parent: Instance, position: UDim2, size: UDim2, color: Color3): (Frame, Frame, TextLabel)
	local back = UiKit.Create("Frame", {
		Position = position,
		Size = size,
		BackgroundColor3 = Color3.fromRGB(10, 9, 18),
		Parent = parent,
	}, { round(), UiKit.Stroke(Theme.PanelStroke, 1) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = color,
		Parent = back,
	}, { round() })
	local text = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextStrokeTransparency = 0.3,
		ZIndex = 2,
		Parent = back,
	})
	return back, fill, text
end

-- A level disc: tier-coloured ring with the level number.
local function levelDisc(parent: Instance, size: number, props: { [string]: any }?): (Frame, TextLabel, UIStroke)
	local p = props or {}
	p.Size = UDim2.fromOffset(size, size)
	p.BackgroundColor3 = Theme.Panel
	p.Parent = parent
	local disc = UiKit.Create("Frame", p, { round() })
	local stroke = UiKit.Stroke(Theme.PanelStroke, math.max(2, math.floor(size / 16)))
	stroke.Parent = disc
	local label = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size * 0.45),
		Parent = disc,
	})
	return disc, label, stroke
end

local function paintDisc(label: TextLabel, stroke: UIStroke, level: number)
	local tier = Mastery.Tier(level)
	label.Text = tostring(level)
	label.TextColor3 = if level >= Mastery.MaxLevel then GOLD else Theme.Text
	stroke.Color = tier.Color
end

----------------------------------------------------------------------------------------------------
-- Badges (picker cards, party champion card)
----------------------------------------------------------------------------------------------------

local function refreshBadges()
	for i = #badges, 1, -1 do
		local badge = badges[i]
		if badge.Alive() then
			badge.Refresh()
		else
			table.remove(badges, i)
		end
	end
end

-- A level badge on a picker card (default: on the medallion's lower right, as on the 150x172 cards).
function MasteryUi.Badge(card: GuiObject, championId: string, props: { [string]: any }?)
	MasteryUi.Start()
	local p = props or {}
	local badge: TextButton = UiKit.Create("TextButton", {
		Name = "MasteryBadge",
		AnchorPoint = p.AnchorPoint or Vector2.new(0.5, 0.5),
		Position = p.Position or UDim2.new(0.5, 26, 0, 76),
		Size = p.Size or UDim2.fromOffset(40, 20),
		BackgroundColor3 = Theme.Panel,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 3,
		Parent = card,
	}, { round() })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
	stroke.Parent = badge
	local label = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		ZIndex = 3,
		Parent = badge,
	})
	-- Lv10: a gold frame just inside the card's own border
	local frame = UiKit.Create("Frame", {
		Name = "MasteryFrame",
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 1, -6),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 2,
		Parent = card,
	}, { UiKit.Corner(8), UiKit.Stroke(GOLD, 2) })
	local function refresh()
		local level = Mastery.LevelFor(xpOf(championId))
		local tier = Mastery.Tier(level)
		label.Text = "LV " .. level
		label.TextColor3 = if level >= Mastery.MaxLevel then INK else Theme.Text
		badge.BackgroundColor3 = if level >= Mastery.MaxLevel then GOLD else Theme.Panel
		stroke.Color = tier.Color
		frame.Visible = Mastery.Unlocked(level, "Title")
	end
	badge.Activated:Connect(function()
		MasteryUi.OpenPanel(championId)
	end)
	refresh()
	table.insert(badges, {
		Refresh = refresh,
		Alive = function()
			return badge.Parent ~= nil
		end,
	})
	return badge
end

-- "MASTERY LV n" button for a card that shows the selected champion (`getter` returns its id).
function MasteryUi.CardButton(card: GuiObject, getter: () -> string?, props: { [string]: any }?)
	MasteryUi.Start()
	local p = props or {}
	local button: TextButton = UiKit.Create("TextButton", {
		Name = "MasteryButton",
		AnchorPoint = p.AnchorPoint or Vector2.new(1, 0),
		Position = p.Position or UDim2.new(1, -12, 0, 30),
		Size = p.Size or UDim2.fromOffset(118, 24),
		BackgroundColor3 = Theme.Panel,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = Theme.Text,
		Text = "MASTERY",
		ZIndex = 3,
		Parent = card,
	}, { round() })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
	stroke.Parent = button
	local shown: string? = nil
	local function refresh()
		local ok, id = pcall(getter)
		local championId = if ok and typeof(id) == "string" then id else nil
		shown = championId
		local level = Mastery.LevelFor(xpOf(championId))
		button.Text = "MASTERY  LV " .. level
		button.TextColor3 = if level >= Mastery.MaxLevel then GOLD else Theme.Text
		stroke.Color = Mastery.Tier(level).Color
	end
	button.MouseEnter:Connect(function()
		TweenService:Create(stroke, FAST, { Thickness = 3 }):Play()
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(stroke, FAST, { Thickness = 2 }):Play()
	end)
	button.Activated:Connect(function()
		refresh()
		MasteryUi.OpenPanel(shown)
	end)
	refresh()
	table.insert(badges, {
		Refresh = refresh,
		Alive = function()
			return button.Parent ~= nil
		end,
	})
	-- the selected champion changes without an event this module hears: re-check while the card is on screen
	task.spawn(function()
		while button.Parent do
			if button.Visible and card.Visible then
				local ok, id = pcall(getter)
				if ok and id ~= shown then
					refresh()
				end
			end
			task.wait(0.5)
		end
	end)
	return button
end

----------------------------------------------------------------------------------------------------
-- Mastery panel
----------------------------------------------------------------------------------------------------

local refreshPanel: () -> ()

local function buildPanel()
	local root = UiKit.Create("Frame", {
		Name = "MasteryPanel",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 5, 12),
		BackgroundTransparency = 0.35,
		Active = true,
		Visible = false,
		Parent = ensureGui(),
	})
	local panel = UiKit.Panel({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(620, 612),
		Parent = root,
	})
	UiKit.AutoScale(panel, 820)
	local refs: any = { Root = root, Panel = panel }
	local medal, monogram, medalStroke = levelDisc(panel, 76, { Position = UDim2.fromOffset(24, 20) })
	refs.Medal, refs.Monogram, refs.MedalStroke = medal, monogram, medalStroke
	refs.Monogram.TextSize = 34
	refs.Name = UiKit.Label({
		Position = UDim2.fromOffset(114, 20),
		Size = UDim2.fromOffset(360, 32),
		Font = Enum.Font.GothamBlack,
		TextSize = 28,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	refs.Level = UiKit.Label({
		Position = UDim2.fromOffset(114, 54),
		Size = UDim2.fromOffset(360, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	refs.Title = UiKit.Label({
		Position = UDim2.fromOffset(114, 74),
		Size = UDim2.fromOffset(360, 20),
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 2, Parent = refs.Title })
	local function cycle(step: number)
		local list = playableChampions()
		local at = table.find(list, panelChampion or "") or 1
		local nextId = list[((at - 1 + step) % math.max(#list, 1)) + 1]
		if nextId then
			panelChampion = nextId
			refreshPanel()
		end
	end
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -66, 0, 24),
		Size = UDim2.fromOffset(36, 36),
		Text = "<",
		TextSize = 20,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = panel,
	}, function()
		cycle(-1)
	end)
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 24),
		Size = UDim2.fromOffset(36, 36),
		Text = ">",
		TextSize = 20,
		BackgroundColor3 = Theme.PanelLight,
		TextColor3 = Theme.Text,
		Parent = panel,
	}, function()
		cycle(1)
	end)
	local _panelBar, panelFill, panelText = makeBar(panel, UDim2.fromOffset(24, 112), UDim2.fromOffset(572, 18), ICHOR)
	refs.Fill, refs.BarText = panelFill, panelText
	refs.BarText.TextColor3 = Theme.Text
	refs.Next = UiKit.Label({
		Position = UDim2.fromOffset(24, 134),
		Size = UDim2.fromOffset(572, 16),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	-- effect tint (Lv8)
	UiKit.Label({
		Position = UDim2.fromOffset(24, 164),
		Size = UDim2.fromOffset(110, 16),
		Text = "EFFECT TINT",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	refs.Swatches = {}
	for i, tintId in Mastery.TintOrder do
		local tint = Mastery.Tints[tintId]
		local swatch: TextButton = UiKit.Create("TextButton", {
			Position = UDim2.fromOffset(120 + (i - 1) * 34, 158),
			Size = UDim2.fromOffset(28, 28),
			BackgroundColor3 = tint.Color or Theme.PanelLight,
			AutoButtonColor = false,
			Text = if tint.Color then "" else "-",
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = Theme.Subtext,
			Parent = panel,
		}, { round() })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
		stroke.Parent = swatch
		swatch.Activated:Connect(function()
			if panelChampion and Mastery.Unlocked(Mastery.LevelFor(xpOf(panelChampion)), "Tint") then
				send("MasterySetTint", panelChampion, tintId)
			end
		end)
		refs.Swatches[tintId] = { Button = swatch, Stroke = stroke }
	end
	refs.TintNote = UiKit.Label({
		Position = UDim2.fromOffset(300, 158),
		Size = UDim2.fromOffset(296, 28),
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(24, 196),
		Size = UDim2.fromOffset(300, 16),
		Text = "REWARD TRACK",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	local track = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(24, 216),
		Size = UDim2.fromOffset(572, 318),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = Theme.PanelStroke,
		CanvasSize = UDim2.fromOffset(0, #Mastery.Rewards * 48),
		Parent = panel,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })
	refs.Rows = {}
	for i, reward in Mastery.Rewards do
		local row = UiKit.Create("Frame", {
			Size = UDim2.fromOffset(560, 42),
			BackgroundColor3 = Theme.PanelLight,
			LayoutOrder = i,
			Parent = track,
		}, { UiKit.Corner(8) })
		local rowStroke = UiKit.Stroke(Theme.PanelStroke, 2)
		rowStroke.Parent = row
		local _, discLabel, discStroke = levelDisc(row, 32, { Position = UDim2.fromOffset(6, 5) })
		local name = UiKit.Label({
			Position = UDim2.fromOffset(48, 4),
			Size = UDim2.fromOffset(390, 18),
			Text = reward.Name,
			Font = Enum.Font.GothamBlack,
			TextSize = 15,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		local desc = UiKit.Label({
			Position = UDim2.fromOffset(48, 22),
			Size = UDim2.fromOffset(400, 16),
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		local status = UiKit.Label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(96, 22),
			Font = Enum.Font.GothamBlack,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = row,
		})
		refs.Rows[i] = { Reward = reward, Row = row, Stroke = rowStroke, DiscLabel = discLabel, DiscStroke = discStroke, Name = name, Desc = desc, Status = status }
	end
	UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -26),
		Size = UDim2.fromOffset(400, 32),
		Text = "Earn Mastery XP in the Trials with this champion: rooms cleared, elites, bosses and victories.",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	UiKit.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -20),
		Size = UDim2.fromOffset(140, 44),
		Text = "CLOSE",
		TextSize = 17,
		Parent = panel,
	}, function()
		MasteryUi.ClosePanel()
	end)
	return refs
end

refreshPanel = function()
	local refs = panelRefs
	local championId = panelChampion
	if not refs or not championId or not refs.Root.Visible then
		return
	end
	local champion = ChampionDefinitions[championId]
	local look = champion and champion.Appearance
	local xp = xpOf(championId)
	local level, _, need = Mastery.Progress(xp)
	local tier = Mastery.Tier(level)
	refs.Monogram.Text = if look then look.Monogram else "?"
	refs.Monogram.TextColor3 = if look then look.Accent else Theme.Text
	refs.Medal.BackgroundColor3 = if look then look.Trim else Theme.Panel
	refs.MedalStroke.Color = tier.Color
	refs.Name.Text = string.upper(championName(championId))
	refs.Level.Text = if tier.Name ~= "" then string.format("MASTERY LEVEL %d  ·  %s", level, string.upper(tier.Name)) else string.format("MASTERY LEVEL %d", level)
	refs.Title.Visible = Mastery.Unlocked(level, "Title")
	refs.Title.Text = string.upper(Mastery.Title(championName(championId)))
	refs.Fill.Size = UDim2.fromScale(Mastery.Fraction(xp), 1)
	refs.Fill.BackgroundColor3 = if level >= Mastery.MaxLevel then GOLD else ICHOR
	refs.BarText.Text = xpText(xp)
	local nextReward = if need > 0 then Mastery.RewardAt(level + 1) else nil
	refs.Next.Text = if nextReward then string.format("Next: %s at level %d  (%d XP total)", nextReward.Name, level + 1, Mastery.Threshold(level + 1))
		else string.format("Mastered  ·  %d XP", xp)
	local tintUnlocked = Mastery.Unlocked(level, "Tint")
	local selected = tintOf(championId)
	for tintId, swatch in refs.Swatches do
		swatch.Button.BackgroundTransparency = if tintUnlocked then 0 else 0.7
		swatch.Stroke.Color = if tintUnlocked and tintId == selected then Theme.Text else Theme.PanelStroke
		swatch.Stroke.Thickness = if tintUnlocked and tintId == selected then 3 else 2
	end
	refs.TintNote.Text = if tintUnlocked then "Saved for this champion; effects pick it up in a later update."
		else string.format("Unlocks at level %d.", Mastery.Perks.Tint)
	for _, row in refs.Rows do
		local reward = row.Reward
		local unlocked = level >= reward.Level
		local missing = reward.Perk == "Signature" and not hasSignature(championId)
		paintDisc(row.DiscLabel, row.DiscStroke, reward.Level)
		row.DiscLabel.TextColor3 = if unlocked then Theme.Text else Theme.Subtext
		row.Name.TextColor3 = if unlocked then (if reward.Level >= Mastery.MaxLevel then GOLD else Theme.Text) else Theme.Subtext
		row.Desc.Text = if missing then "This champion has no signature Aspects yet." else reward.Description
		row.Stroke.Color = if unlocked then Mastery.Tier(reward.Level).Color else Theme.PanelStroke
		row.Row.BackgroundTransparency = if unlocked then 0 else 0.4
		if missing then
			row.Status.Text = "NONE YET"
			row.Status.TextColor3 = Theme.Subtext
		elseif unlocked then
			row.Status.Text = "UNLOCKED"
			row.Status.TextColor3 = Theme.Good
		else
			row.Status.Text = "LOCKED"
			row.Status.TextColor3 = Theme.Subtext
		end
	end
end

function MasteryUi.OpenPanel(championId: string?)
	MasteryUi.Start()
	if not panelRefs or not panelRefs.Root.Parent then
		panelRefs = buildPanel()
	end
	local id = championId
	if not (id and ChampionDefinitions[id]) then
		local attr = player and player:GetAttribute("ChampionId")
		id = if typeof(attr) == "string" and ChampionDefinitions[attr] then attr else playableChampions()[1]
	end
	panelChampion = id
	panelRefs.Root.Visible = true
	refreshPanel()
end

function MasteryUi.ClosePanel()
	if panelRefs then
		panelRefs.Root.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Chosen Start offer (in a run)
----------------------------------------------------------------------------------------------------

local function hideOffer()
	if offerRefs then
		offerRefs.Root.Visible = false
		offerRefs.OfferId = nil
	end
end

local function buildOffer()
	local root = UiKit.Panel({
		Name = "ChosenStart",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(330, 72 + 3 * 96),
		Visible = false,
		Parent = ensureGui(),
	})
	UiKit.AutoScale(root, 820)
	UiKit.KeepOnScreen(root)
	local title = UiKit.Label({
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.fromOffset(300, 26),
		Text = "CHOSEN START",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = root,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 2, Parent = title })
	UiKit.Label({
		Position = UDim2.fromOffset(14, 38),
		Size = UDim2.fromOffset(300, 16),
		Text = "Mastery perk: pick 1 Aspect to begin with",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = root,
	})
	local refs: any = { Root = root, Cards = {}, OfferId = nil }
	for i = 1, 3 do
		local card: TextButton = UiKit.Create("TextButton", {
			Position = UDim2.fromOffset(12, 62 + (i - 1) * 96),
			Size = UDim2.fromOffset(306, 88),
			BackgroundColor3 = Theme.PanelLight,
			AutoButtonColor = false,
			Text = "",
			Parent = root,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 2)
		stroke.Parent = card
		local band = UiKit.Create("Frame", {
			Size = UDim2.new(0, 6, 1, -12),
			Position = UDim2.fromOffset(6, 6),
			BorderSizePixel = 0,
			Parent = card,
		}, { round() })
		local name = UiKit.Label({
			Position = UDim2.fromOffset(20, 6),
			Size = UDim2.fromOffset(276, 20),
			Font = Enum.Font.GothamBlack,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = card,
		})
		local meta = UiKit.Label({
			Position = UDim2.fromOffset(20, 26),
			Size = UDim2.fromOffset(276, 14),
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
		local desc = UiKit.Label({
			Position = UDim2.fromOffset(20, 42),
			Size = UDim2.fromOffset(278, 42),
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = card,
		})
		card.MouseEnter:Connect(function()
			TweenService:Create(stroke, FAST, { Thickness = 3 }):Play()
		end)
		card.MouseLeave:Connect(function()
			TweenService:Create(stroke, FAST, { Thickness = 2 }):Play()
		end)
		card.Activated:Connect(function()
			if refs.OfferId ~= nil and card.Visible then
				send("MasteryPick", refs.OfferId, i)
				hideOffer()
			end
		end)
		refs.Cards[i] = { Card = card, Stroke = stroke, Band = band, Name = name, Meta = meta, Desc = desc }
	end
	return refs
end

local function showOffer(data: any)
	if type(data) ~= "table" or type(data.Choices) ~= "table" or #data.Choices == 0 then
		return
	end
	if not offerRefs or not offerRefs.Root.Parent then
		offerRefs = buildOffer()
	end
	offerRefs.OfferId = data.OfferId
	for i, card in offerRefs.Cards do
		local choice = data.Choices[i]
		local boon = type(choice) == "table" and Boons.Get(tostring(choice.Id))
		card.Card.Visible = boon ~= nil
		if boon then
			local rarity = if Boons.IsRarity(choice.Rarity) then choice.Rarity else "Common"
			local god = Boons.Gods[boon.God]
			local color = Boons.RarityColors[rarity] or Theme.Text
			card.Band.BackgroundColor3 = if god then god.Color else Theme.Accent
			card.Name.Text = boon.Name
			card.Meta.Text = string.upper(string.format("%s  ·  %s%s", if god then god.Name else boon.God, rarity, if boon.Champion then "  ·  signature" else ""))
			card.Meta.TextColor3 = color
			card.Stroke.Color = color
			card.Desc.Text = Boons.Describe(boon.Id, rarity)
		end
	end
	offerRefs.Root.Visible = true
	local scale = offerRefs.Root:FindFirstChildOfClass("UIScale")
	if scale then
		local target = scale.Scale
		scale.Scale = target * 0.85
		TweenService:Create(scale, POP, { Scale = target }):Play()
	end
end

----------------------------------------------------------------------------------------------------
-- Run end strip
----------------------------------------------------------------------------------------------------

local function showLevelBanner(parent: Instance, award: any, position: UDim2)
	local unlocks = if type(award.Unlocks) == "table" then award.Unlocks else {}
	local height = 78 + #unlocks * 22
	local banner: TextButton = UiKit.Create("TextButton", {
		Name = "MasteryLevelUp",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(540, height),
		BackgroundColor3 = Color3.fromRGB(30, 24, 12),
		AutoButtonColor = false,
		Text = "",
		ZIndex = 20,
		Parent = parent,
	}, { UiKit.Corner(10), UiKit.Stroke(GOLD, 3) })
	local title = UiKit.Label({
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(1, 0, 0, 34),
		Text = string.format("%s MASTERY  ·  LEVEL %d", string.upper(championName(award.ChampionId)), tonumber(award.ToLevel) or 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = GOLD,
		ZIndex = 21,
		Parent = banner,
	})
	UiKit.Create("UIStroke", { Color = INK, Thickness = 2, Parent = title })
	UiKit.Label({
		Position = UDim2.fromOffset(0, 44),
		Size = UDim2.new(1, 0, 0, 16),
		Text = if #unlocks > 0 then "UNLOCKED" else "LEVEL UP",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		ZIndex = 21,
		Parent = banner,
	})
	for i, unlock in unlocks do
		local missing = type(unlock) == "table" and unlock.Name == "Signature Aspects" and not hasSignature(tostring(award.ChampionId))
		UiKit.Label({
			Position = UDim2.fromOffset(16, 62 + (i - 1) * 22),
			Size = UDim2.new(1, -32, 0, 20),
			Text = if type(unlock) == "table"
				then string.format("%s: %s", tostring(unlock.Name), if missing then "none for this champion yet" else tostring(unlock.Description))
				else tostring(unlock),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 21,
			Parent = banner,
		})
	end
	local scale = UiKit.Create("UIScale", { Scale = 0.6, Parent = banner })
	TweenService:Create(scale, POP, { Scale = 1 }):Play()
	local gone = false
	local function dismiss()
		if gone then
			return
		end
		gone = true
		local fade = TweenService:Create(scale, FAST, { Scale = 0.8 })
		fade.Completed:Connect(function()
			banner:Destroy()
		end)
		fade:Play()
	end
	banner.Activated:Connect(dismiss)
	task.delay(6, dismiss)
	return banner
end

local function setStrip(refs: any, xp: number, level: number?)
	local lv = level or Mastery.LevelFor(xp)
	paintDisc(refs.DiscLabel, refs.DiscStroke, lv)
	refs.BarText.Text = xpText(xp)
	refs.Fill.BackgroundColor3 = if lv >= Mastery.MaxLevel then GOLD else ICHOR
end

local function breakdownText(lines: any): string
	local parts = {}
	if type(lines) == "table" then
		for _, line in lines do
			if type(line) == "table" then
				table.insert(parts, string.format("%s +%d", tostring(line.Label), tonumber(line.Xp) or 0))
			end
		end
	end
	return if #parts > 0 then table.concat(parts, "   ·   ") else "No Mastery XP this run"
end

-- Plays (or, when `animate` is false, just shows) an award on the run-end strip.
local function showAward(award: any, animate: boolean)
	local refs = endRefs
	if not refs or type(award) ~= "table" then
		return
	end
	playGeneration += 1
	local generation = playGeneration
	local fromXp = math.max(tonumber(award.FromXp) or 0, 0)
	local toXp = math.max(tonumber(award.ToXp) or fromXp, fromXp)
	refs.Panel.Size = refs.GrownSize
	refs.Strip.Visible = true
	refs.Name.Text = string.upper(championName(award.ChampionId)) .. " MASTERY"
	refs.Gained.Text = string.format("+%d XP", tonumber(award.Gained) or (toXp - fromXp))
	refs.Breakdown.Text = breakdownText(award.Lines)
	for _, child in refs.Panel:GetChildren() do
		if child.Name == "MasteryLevelUp" then
			child:Destroy()
		end
	end
	if not animate then
		refs.Fill.Size = UDim2.fromScale(Mastery.Fraction(toXp), 1)
		setStrip(refs, toXp)
		return
	end
	refs.Fill.Size = UDim2.fromScale(Mastery.Fraction(fromXp), 1)
	setStrip(refs, fromXp)
	task.spawn(function()
		task.wait(0.7)
		local xp = fromXp
		local guard = 0
		while xp < toXp and guard < Mastery.MaxLevel + 1 do
			guard += 1
			if generation ~= playGeneration then
				return
			end
			local level = Mastery.LevelFor(xp)
			if level >= Mastery.MaxLevel then
				break
			end
			local nextAt = Mastery.Threshold(level + 1)
			local target = math.min(toXp, nextAt)
			local from = Mastery.Threshold(level)
			local fraction = math.clamp((target - from) / math.max(nextAt - from, 1), 0, 1)
			local duration = math.clamp((target - xp) / math.max(nextAt - from, 1) * 1.6, 0.25, 1.4)
			TweenService:Create(refs.Fill, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = UDim2.fromScale(fraction, 1) }):Play()
			task.wait(duration + 0.05)
			if generation ~= playGeneration then
				return
			end
			xp = target
			if target >= nextAt then
				-- level up: the disc pops, the bar starts over
				setStrip(refs, xp, level + 1)
				local scale = refs.DiscScale
				scale.Scale = 1.35
				TweenService:Create(scale, POP, { Scale = 1 }):Play()
				refs.Fill.Size = UDim2.fromScale(if level + 1 >= Mastery.MaxLevel then 1 else 0, 1)
				task.wait(0.25)
			end
		end
		if generation ~= playGeneration then
			return
		end
		setStrip(refs, toXp)
		refs.Fill.Size = UDim2.fromScale(Mastery.Fraction(toXp), 1)
		if (tonumber(award.ToLevel) or 1) > (tonumber(award.FromLevel) or 1) then
			showLevelBanner(refs.Panel, award, UDim2.new(0.5, 0, 0, 330))
		end
	end)
end

local function onRunEndShown()
	local refs = endRefs
	if not refs then
		return
	end
	if not refs.Root.Visible then
		playGeneration += 1
		return
	end
	local fresh = lastAward ~= nil and lastAward.RunId ~= nil and os.clock() - lastAwardAt < 120
	if not fresh then
		refs.Strip.Visible = false
		refs.Panel.Size = refs.BaseSize
		return
	end
	showAward(lastAward, not awardPlayed)
	awardPlayed = true
end

-- Adds the mastery strip to the run-end panel (TrialsController.buildRunEnd). `root` is the screen whose
-- visibility shows the results; the panel grows to fit the strip while an award is shown.
function MasteryUi.AttachRunEnd(panel: GuiObject, root: GuiObject)
	MasteryUi.Start()
	local refs: any = { Panel = panel, Root = root, BaseSize = panel.Size }
	refs.GrownSize = panel.Size + UDim2.fromOffset(0, 100)
	local strip = UiKit.Create("Frame", {
		Name = "MasteryStrip",
		Position = UDim2.fromOffset(30, 458),
		Size = UDim2.new(1, -60, 0, 86),
		BackgroundColor3 = Theme.PanelLight,
		Visible = false,
		Parent = panel,
	}, { UiKit.Corner(8), UiKit.Stroke(Theme.PanelStroke, 2) })
	refs.Strip = strip
	local disc, discLabel, discStroke = levelDisc(strip, 62, { Position = UDim2.fromOffset(12, 12) })
	refs.DiscLabel, refs.DiscStroke = discLabel, discStroke
	refs.DiscScale = UiKit.Create("UIScale", { Parent = disc })
	UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0, 43, 0, 4),
		Size = UDim2.fromOffset(30, 12),
		Text = "LV",
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Theme.Subtext,
		ZIndex = 2,
		Parent = strip,
	})
	refs.Name = UiKit.Label({
		Position = UDim2.fromOffset(88, 8),
		Size = UDim2.new(1, -260, 0, 20),
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = strip,
	})
	refs.Gained = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 6),
		Size = UDim2.fromOffset(160, 24),
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = ICHOR,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = strip,
	})
	local _stripBar, stripFill, stripText = makeBar(strip, UDim2.fromOffset(88, 34), UDim2.new(1, -102, 0, 18), ICHOR)
	refs.Fill, refs.BarText = stripFill, stripText
	refs.BarText.TextColor3 = Theme.Text
	refs.Breakdown = UiKit.Label({
		Position = UDim2.fromOffset(88, 58),
		Size = UDim2.new(1, -102, 0, 18),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = strip,
	})
	endRefs = refs
	root:GetPropertyChangedSignal("Visible"):Connect(onRunEndShown)
	if root.Visible then
		task.defer(onRunEndShown)
	end
end

----------------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------------

local function onAward(data: any)
	if type(data) ~= "table" then
		return
	end
	lastAward = data
	lastAwardAt = os.clock()
	awardPlayed = false
	if endRefs and endRefs.Root.Visible and data.RunId ~= nil then
		awardPlayed = true
		showAward(data, true)
	elseif data.RunId == nil and (tonumber(data.ToLevel) or 1) > (tonumber(data.FromLevel) or 1) then
		-- a run award arriving before the results screen opens plays there (onRunEndShown), not twice
		-- outside the results screen (a debug grant): a banner on the mastery screen layer
		local holder = ensureGui()
		showLevelBanner(holder, data, UDim2.fromScale(0.5, 0.3))
	end
	refreshBadges()
	refreshPanel()
end

local function onEvent(kind: any, data: any)
	if kind == "MasteryAward" then
		onAward(data)
	elseif kind == "MasteryOffer" then
		showOffer(data)
	elseif kind == "MasteryOfferClosed" then
		hideOffer()
	elseif kind == "RunEnd" or kind == "RunClosed" or kind == "LeftRun" then
		hideOffer()
	elseif kind == "RunState" then
		MasteryUi.ClosePanel()
	end
end

local function connectRemotes()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
	local event = remotes and remotes:WaitForChild("TrialEvent", 30)
	local action = remotes and remotes:WaitForChild("TrialAction", 10)
	if not (event and event:IsA("RemoteEvent")) then
		warn("[MasteryUi] TrialEvent remote not found; mastery awards won't show this session.")
		return
	end
	TrialEvent = event
	if action and action:IsA("RemoteEvent") then
		TrialAction = action
	end
	event.OnClientEvent:Connect(function(kind, data)
		local ok, err = pcall(onEvent, kind, data)
		if not ok then
			warn("[MasteryUi] error handling " .. tostring(kind) .. ": " .. tostring(err))
		end
	end)
end

-- Wires the remotes and attribute listeners (once). Called by every public entry point, so requiring the module
-- and using it is enough.
function MasteryUi.Start()
	if wired then
		return
	end
	wired = true
	if not player or not RunService:IsRunning() then
		return -- edit-mode preview: nothing to listen to
	end
	task.spawn(connectRemotes)
	player.AttributeChanged:Connect(function(name)
		if string.find(name, "^Mastery") then
			refreshBadges()
			refreshPanel()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Studio preview
----------------------------------------------------------------------------------------------------

function MasteryUi.DebugPreview(kind: string?)
	local champion = playableChampions()[1] or "Ostra"
	if ChampionDefinitions.Ostra then
		champion = "Ostra"
	end
	if kind == "Panel" then
		previewXp[champion] = previewXp[champion] or 2200
		MasteryUi.OpenPanel(champion)
	elseif kind == "Offer" then
		local choices = {}
		for i, boon in Boons.List do
			if #choices >= 3 then
				break
			end
			if i % 5 == 1 then
				table.insert(choices, { Id = boon.Id, Rarity = Boons.Rarities[(#choices % 3) + 1] })
			end
		end
		showOffer({ OfferId = 0, ChampionId = champion, Choices = choices })
	elseif kind == "Award" then
		local award = {
			RunId = -1,
			ChampionId = champion,
			Gained = 215,
			Lines = { { Label = "Rooms cleared x8", Xp = 80 }, { Label = "Elite", Xp = 15 }, { Label = "Boss", Xp = 30 }, { Label = "Victory", Xp = 40 }, { Label = "First run today", Xp = 50 } },
			FromXp = 960,
			ToXp = 1175,
			FromLevel = 4,
			ToLevel = 5,
			Unlocks = { { Level = 5, Name = "Chosen Start", Description = Mastery.RewardAt(5).Description } },
		}
		lastAward = award
		lastAwardAt = os.clock()
		awardPlayed = false
		if endRefs and endRefs.Root.Visible then
			awardPlayed = true
			showAward(award, true)
		else
			showLevelBanner(ensureGui(), award, UDim2.fromScale(0.5, 0.3))
		end
	elseif kind == "Clear" then
		table.clear(previewXp)
		MasteryUi.ClosePanel()
		hideOffer()
		if gui and not player then
			gui:Destroy()
			gui = nil
			panelRefs = nil
			offerRefs = nil
		end
	else
		print("[MasteryUi] DebugPreview: Panel, Offer, Award (shows on the run end screen if it's up), Clear")
	end
end

return MasteryUi
