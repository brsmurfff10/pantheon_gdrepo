-- Pantheon Online journal (roblox/ONLINE.md "Wave 3: the Living World", stream E): J in the world.
--  * ACHIEVEMENTS: categories (with counts and a progress bar) on the left; cards on the right with the icon, name,
--    text, a progress bar (have / need), points, rewards and the title it grants.
--  * TITLES: every title, earned ones with EQUIP (OnlineAction SetTitle(achievementId)); REMOVE clears it. The server
--    sets the player attribute Title, which nameplates draw.
--  * STABLE: opens the Stable window (Controllers/Online/StableUi: mounts and companions, ONLINE.md "Mounts and
--    Companions"); the old in-journal list below is the fallback when that module is missing.
--  * DAILY: the login streak (7-day track, CLAIM) and today's three tasks with progress and rewards.
--  * Beside an open shop (OnlineEvent "Vendor" of a vendor that sells mounts, Vendors.Mounts) a small "MOUNTS FOR
--    SALE" strip with BUY buttons.
-- Reads OnlineEvent "Journal" (AchievementService), "Mounts" (MountService), "Vendor" (VendorService), "Character".
-- Also starts Fanfare (unlock toasts, the daily reward popup, the level-up column).
--   JournalUi.Start()   JournalUi.Toggle(open?, tab?)   JournalUi.Get() -> the latest "Journal" payload

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Achievements = require(OnlineShared:WaitForChild("Achievements"))
local Mounts = require(OnlineShared:WaitForChild("Mounts"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local IconKit = require(script.Parent:WaitForChild("IconKit"))
local Fanfare = require(script.Parent:WaitForChild("Fanfare"))

local JournalUi = {}

local _player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local GOOD = Color3.fromRGB(110, 230, 120)
local TEAL = Color3.fromRGB(120, 220, 200)
local WINDOW = Vector2.new(880, 570)
local TABS = { { "Achievements", "ACHIEVEMENTS" }, { "Titles", "TITLES" }, { "Stable", "STABLE" }, { "Daily", "DAILY" }, { "Lore", "LORE" } }

local gui: ScreenGui
local window: Frame
local content: Frame
local headerPoints: TextLabel
local headerTitle: TextLabel
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Achievements"
local currentCategory = "All"
local journal: any = nil
local mountState: { Owned: { string }, Mount: string? } = { Owned = {}, Mount = nil }
local vendorOpen: { VendorId: string, NpcId: string? }? = nil
local previews: { { Camera: Camera, Center: Vector3, Distance: number, Height: number } } = {}
local previewAngle = 0
local started = false

local mountControllerModule: any = nil
local function mountController(): any
	if mountControllerModule == nil then
		local module = script.Parent:FindFirstChild("MountController")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		mountControllerModule = if ok and type(result) == "table" then result else false
	end
	return mountControllerModule or nil
end

local vendorsModule: any = nil
local function vendorMounts(vendorId: string): { string }
	if vendorsModule == nil then
		local module = OnlineShared:FindFirstChild("Vendors")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		vendorsModule = if ok and type(result) == "table" then result else false
	end
	if vendorsModule and type(vendorsModule.Mounts) == "function" then
		local ok, list = pcall(vendorsModule.Mounts, vendorId)
		if ok and type(list) == "table" then
			return list
		end
	end
	return {}
end

----------------------------------------------------------------------------------------------------
-- Data helpers
----------------------------------------------------------------------------------------------------

local function unlocked(id: string): number?
	local list = journal and journal.Achievements
	local at = type(list) == "table" and list[id]
	return if type(at) == "number" then at else nil
end

local function tally(key: string): number
	local t = journal and journal.Tally
	return if type(t) == "table" and type(t[key]) == "number" then t[key] else 0
end

local function gold(): number
	local character = OnlineClient.Get("Character")
	local inventory = OnlineClient.Get("Inventory")
	local profile = OnlineClient.Get("Profile")
	for _, source in { inventory, character, profile } do
		if type(source) == "table" and tonumber(source.Gold) then
			return tonumber(source.Gold) :: number
		end
	end
	return 0
end

local function level(): number
	local character = OnlineClient.Get("Character")
	return if type(character) == "table" and tonumber(character.Level) then tonumber(character.Level) :: number else 1
end

local function owns(mountId: string): boolean
	return table.find(mountState.Owned, mountId) ~= nil
end

local function categoryOf(id: string): any
	for _, category in Achievements.Categories do
		if category.Id == id then
			return category
		end
	end
	return nil
end

local function dateText(t: number): string
	local ok, text = pcall(function()
		return DateTime.fromUnixTimestamp(t):FormatLocalTime("ll", "en-us")
	end)
	return if ok then text else ""
end

local function durationText(seconds: number): string
	local s = math.max(math.floor(seconds), 0)
	local h = math.floor(s / 3600)
	local m = math.floor((s % 3600) / 60)
	return if h > 0 then `{h}h {m}m` else `{m}m`
end

----------------------------------------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------------------------------------

local function bar(parent: Instance, props: { [string]: any }, fraction: number, color: Color3, text: string?): Frame
	props.BackgroundColor3 = Color3.fromRGB(10, 9, 18)
	props.BackgroundTransparency = 0.1
	props.Parent = parent
	local track = UiKit.Create("Frame", props, { UiKit.Corner(5) })
	UiKit.Create("Frame", {
		Size = UDim2.fromScale(math.clamp(fraction, 0, 1), 1),
		BackgroundColor3 = color,
		Parent = track,
	}, {
		UiKit.Corner(5),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 150)), Rotation = 90 }),
	})
	if text then
		UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = text,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Theme.Text,
			TextStrokeColor3 = INK,
			TextStrokeTransparency = 0.4,
			ZIndex = 2,
			Parent = track,
		})
	end
	return track
end

local function cell(props: { [string]: any }, strokeColor: Color3?, strokeTransparency: number?): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or OnlineUi.Cell
	props.BackgroundTransparency = props.BackgroundTransparency or 0.1
	local frame = UiKit.Create("Frame", props, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(strokeColor or Theme.PanelStroke, 1.5)
	stroke.Transparency = strokeTransparency or 0.3
	stroke.Parent = frame
	return frame
end

local function scroller(parent: Instance, props: { [string]: any }): ScrollingFrame
	props.BackgroundTransparency = 1
	props.BorderSizePixel = 0
	props.ScrollBarThickness = 4
	props.ScrollBarImageColor3 = GOLD_DEEP
	props.AutomaticCanvasSize = Enum.AutomaticSize.Y
	props.CanvasSize = UDim2.new()
	props.Parent = parent
	return UiKit.Create("ScrollingFrame", props)
end

local function medallion(parent: Instance, position: UDim2, size: number, kind: string, id: string, fallback: string, lit: boolean, tint: Color3?): Frame
	local medal = UiKit.Create("Frame", {
		Position = position,
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = if lit then OnlineUi.CellOn else OnlineUi.CellOff,
		Parent = parent,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Create("UIGradient", {
			Color = if lit
				then ColorSequence.new(Color3.fromRGB(255, 226, 150), Color3.fromRGB(130, 86, 30))
				else ColorSequence.new(OnlineUi.Muted, OnlineUi.CellOff),
			Rotation = 90,
		}),
	})
	local ring = UiKit.Stroke(if lit then (tint or GOLD) else Theme.PanelStroke, 2)
	ring.Parent = medal
	local image = IconKit.Image({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.7, 0.7),
		Kind = kind,
		Id = id,
		Fallback = fallback,
		FallbackColor = if lit then INK else Theme.Subtext,
		ImageTransparency = if lit then 0 else 0.45,
		Parent = medal,
	})
	image.ImageColor3 = if lit then Color3.new(1, 1, 1) else Color3.fromRGB(150, 150, 160)
	return medal
end

local function clearContent()
	for _, child in content:GetChildren() do
		child:Destroy()
	end
	table.clear(previews)
end

----------------------------------------------------------------------------------------------------
-- Header
----------------------------------------------------------------------------------------------------

-- The display text of an equipped title: an achievement id, or "T:<text>" (earned season / arena titles, wave 9)
local function titleText(id: any): string?
	if typeof(id) ~= "string" then
		return nil
	end
	if string.sub(id, 1, 2) == "T:" then
		return if #id > 2 then string.sub(id, 3) else nil
	end
	return Achievements.TitleOf(id)
end

local function refreshHeader()
	local points = journal and tonumber(journal.Points) or 0
	local total = 0
	local count = 0
	for _, def in Achievements.List() do
		total += def.Points
		if unlocked(def.Id) then
			count += 1
		end
	end
	headerPoints.Text = `★ {OnlineUi.Commas(points)} / {OnlineUi.Commas(total)}   ·   {count} of {Achievements.Count} achievements`
	local title = titleText(journal and journal.Title)
	headerTitle.Text = if title then `Title: <font color="{OnlineUi.Hex(GOLD)}">{OnlineUi.EscapeRich(title)}</font>` else "No title equipped"
	for id, button in tabButtons do
		local active = id == currentTab
		button.BackgroundColor3 = if active then GOLD else Theme.PanelLight
		button.TextColor3 = if active then INK else Theme.Subtext
	end
end

----------------------------------------------------------------------------------------------------
-- Achievements tab
----------------------------------------------------------------------------------------------------

local refresh: () -> ()

local function achievementCard(parent: Instance, def: any, order: number)
	local category = categoryOf(def.Category)
	local color = if category then category.Color else GOLD
	local at = unlocked(def.Id)
	local have = tally(def.Stat)
	local card = cell({
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, 82),
		BackgroundColor3 = if at then Color3.fromRGB(34, 28, 22) else OnlineUi.Cell,
		Parent = parent,
	}, if at then GOLD_DEEP else nil, if at then 0 else 0.4)
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 10),
		Size = UDim2.new(0, 4, 1, -20),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = card,
	}, { UiKit.Corner(2) })
	medallion(card, UDim2.fromOffset(14, 13), 56, "Achievement", def.Id, if at then "★" else "◇", at ~= nil, color)
	UiKit.Label({
		Position = UDim2.fromOffset(82, 10),
		Size = UDim2.new(1, -300, 0, 22),
		Text = def.Name,
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = if at then GOLD else Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(82, 32),
		Size = UDim2.new(1, -300, 0, 18),
		Text = def.Text,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = card,
	})
	if at then
		UiKit.Label({
			Position = UDim2.fromOffset(82, 56),
			Size = UDim2.fromOffset(260, 16),
			Text = `◆ Unlocked {dateText(at)}`,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = GOLD_DEEP,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = card,
		})
	else
		local shown = math.min(have, def.Need)
		local text = if def.Need > 1 then `{OnlineUi.Commas(math.floor(shown))} / {OnlineUi.Commas(def.Need)}` else "Not yet"
		if string.sub(def.Stat, 1, 9) == "Explored:" then
			text = `{math.floor(shown)}% / {def.Need}%`
		end
		bar(card, { Position = UDim2.fromOffset(82, 56), Size = UDim2.fromOffset(250, 14) }, shown / def.Need, color, text)
	end
	-- right column: points, rewards, title
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 10),
		Size = UDim2.fromOffset(200, 18),
		Text = `{def.Points} ★`,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = if at then GOLD else Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = card,
	})
	local rewards = Fanfare.RewardText(def.Rewards)
	if rewards ~= "" then
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14, 0, 32),
			Size = UDim2.fromOffset(210, 18),
			Text = rewards,
			RichText = true,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = card,
		})
	end
	if def.Title then
		local chip = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14, 0, 54),
			Size = UDim2.fromOffset(0, 18),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = if at then OnlineUi.CellOn else OnlineUi.CellOff,
			Parent = card,
		}, { UiKit.Corner(9), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }) })
		UiKit.Label({
			Size = UDim2.fromScale(0, 1),
			AutomaticSize = Enum.AutomaticSize.X,
			Text = `Title: {def.Title}`,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = if at then GOLD else Theme.Subtext,
			Parent = chip,
		})
	end
end

local function buildAchievements()
	local left = UiKit.Create("Frame", {
		Size = UDim2.new(0, 196, 1, 0),
		BackgroundTransparency = 1,
		Parent = content,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	local entries = { { Id = "All", Name = "All", Color = GOLD } }
	for _, category in Achievements.Categories do
		table.insert(entries, category)
	end
	for index, category in entries do
		local have, total = 0, 0
		for _, def in Achievements.List() do
			if category.Id == "All" or def.Category == category.Id then
				total += 1
				if unlocked(def.Id) then
					have += 1
				end
			end
		end
		local active = currentCategory == category.Id
		local button = UiKit.Create("TextButton", {
			LayoutOrder = index,
			Size = UDim2.new(1, 0, 0, 52),
			BackgroundColor3 = if active then Color3.fromRGB(48, 40, 26) else OnlineUi.Cell,
			BackgroundTransparency = 0.05,
			AutoButtonColor = false,
			Text = "",
			Parent = left,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(if active then GOLD else Theme.PanelStroke, 1.5)
		stroke.Transparency = if active then 0 else 0.5
		stroke.Parent = button
		UiKit.Label({
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(1, -24, 0, 20),
			Text = string.upper(category.Name),
			Font = Enum.Font.GothamBlack,
			TextSize = 13,
			TextColor3 = if active then GOLD else Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = button,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 6),
			Size = UDim2.fromOffset(60, 20),
			Text = `{have}/{total}`,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = button,
		})
		bar(button, { Position = UDim2.fromOffset(12, 32), Size = UDim2.new(1, -24, 0, 8) }, if total > 0 then have / total else 0, category.Color)
		button.MouseButton1Click:Connect(function()
			currentCategory = category.Id
			OnlineUi.Sound("ui_click")
			refresh()
		end)
	end
	local list = scroller(content, { Position = UDim2.fromOffset(210, 0), Size = UDim2.new(1, -210, 1, 0) })
	UiKit.Create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 2), Parent = list })
	local order = 0
	for _, def in Achievements.List() do
		if currentCategory == "All" or def.Category == currentCategory then
			order += 1
			-- unfinished first (closest to done first), unlocked after
			local at = unlocked(def.Id)
			local ratio = math.clamp(tally(def.Stat) / def.Need, 0, 0.999)
			local sortKey = if at then 2000 + order else math.floor((1 - ratio) * 1000)
			achievementCard(list, def, sortKey)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Titles tab
----------------------------------------------------------------------------------------------------

local function buildTitles()
	local equipped = journal and journal.Title
	local top = cell({ Size = UDim2.new(1, 0, 0, 56), Parent = content }, GOLD_DEEP, 0.2)
	local equippedTitle = titleText(equipped)
	UiKit.Label({
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(1, -200, 1, 0),
		Text = if equippedTitle
			then `Your title: <font color="{OnlineUi.Hex(GOLD)}"><b>{OnlineUi.EscapeRich(equippedTitle)}</b></font>  <font color="#BAAE98">(shown under your name)</font>`
			else "No title. Earn achievements to unlock titles, then equip one here.",
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = top,
	})
	if equippedTitle then
		OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(130, 34),
			Text = "REMOVE",
			TextSize = 14,
			Parent = top,
		}, false, function()
			OnlineClient.Send("SetTitle", "")
			OnlineUi.Sound("ui_click")
		end)
	end
	local grid = scroller(content, { Position = UDim2.fromOffset(0, 68), Size = UDim2.new(1, 0, 1, -68) })
	UiKit.Create("UIGridLayout", {
		CellSize = UDim2.fromOffset(268, 78),
		CellPadding = UDim2.fromOffset(10, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	-- earned titles outside the achievements (season / arena rewards: Journal.ExtraTitles), first in the grid
	local extra = journal and journal.ExtraTitles
	if type(extra) == "table" then
		for i, text in extra do
			if typeof(text) ~= "string" or text == "" then
				continue
			end
			local isOn = equipped == "T:" .. text
			local card = cell({
				LayoutOrder = -1000 + i,
				BackgroundColor3 = if isOn then Color3.fromRGB(60, 46, 20) else Color3.fromRGB(32, 28, 24),
				Parent = grid,
			}, if isOn then GOLD else GOLD_DEEP, 0)
			UiKit.Label({
				Position = UDim2.fromOffset(14, 10),
				Size = UDim2.new(1, -28, 0, 24),
				Text = text,
				Font = Enum.Font.GothamBlack,
				TextSize = 18,
				TextColor3 = GOLD,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = card,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(14, 36),
				Size = UDim2.new(1, -120, 0, 32),
				Text = "Earned in a season or the Coliseum",
				TextWrapped = true,
				Font = Enum.Font.GothamMedium,
				TextSize = 12,
				TextColor3 = Theme.Subtext,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				Parent = card,
			})
			local button = OnlineUi.Button({
				AnchorPoint = Vector2.new(1, 1),
				Position = UDim2.new(1, -10, 1, -10),
				Size = UDim2.fromOffset(96, 28),
				Text = if isOn then "EQUIPPED" else "EQUIP",
				TextSize = 13,
				Parent = card,
			}, not isOn, function()
				if not isOn then
					OnlineClient.Send("SetTitle", "T:" .. text)
					OnlineUi.Sound("ui_purchase")
				end
			end)
			if isOn then
				OnlineUi.SetEnabled(button, false)
			end
		end
	end
	local order = 0
	for _, def in Achievements.List() do
		if def.Title then
			order += 1
			local at = unlocked(def.Id)
			local isOn = equipped == def.Id
			local card = cell({
				LayoutOrder = if at then order else 1000 + order,
				BackgroundColor3 = if isOn then Color3.fromRGB(60, 46, 20) elseif at then Color3.fromRGB(32, 28, 24) else OnlineUi.Cell,
				Parent = grid,
			}, if isOn then GOLD elseif at then GOLD_DEEP else nil, if at then 0 else 0.5)
			UiKit.Label({
				Position = UDim2.fromOffset(14, 10),
				Size = UDim2.new(1, -28, 0, 24),
				Text = def.Title,
				Font = Enum.Font.GothamBlack,
				TextSize = 18,
				TextColor3 = if at then GOLD else Color3.fromRGB(120, 116, 140),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = card,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(14, 36),
				Size = UDim2.new(1, -120, 0, 32),
				Text = if at then `From {def.Name}` else `{def.Name}: {def.Text}`,
				TextWrapped = true,
				Font = Enum.Font.GothamMedium,
				TextSize = 12,
				TextColor3 = Theme.Subtext,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				Parent = card,
			})
			if at then
				local button = OnlineUi.Button({
					AnchorPoint = Vector2.new(1, 1),
					Position = UDim2.new(1, -10, 1, -10),
					Size = UDim2.fromOffset(96, 28),
					Text = if isOn then "EQUIPPED" else "EQUIP",
					TextSize = 13,
					Parent = card,
				}, not isOn, function()
					if not isOn then
						OnlineClient.Send("SetTitle", def.Id)
						OnlineUi.Sound("ui_purchase")
					end
				end)
				if isOn then
					OnlineUi.SetEnabled(button, false)
				end
			else
				UiKit.Label({
					AnchorPoint = Vector2.new(1, 1),
					Position = UDim2.new(1, -12, 1, -12),
					Size = UDim2.fromOffset(90, 16),
					Text = "LOCKED",
					Font = Enum.Font.GothamBlack,
					TextSize = 12,
					TextColor3 = Color3.fromRGB(110, 106, 130),
					TextXAlignment = Enum.TextXAlignment.Right,
					Parent = card,
				})
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Stable tab
----------------------------------------------------------------------------------------------------

local function addPreview(viewport: ViewportFrame, mountId: string)
	local controller = mountController()
	local model = controller and type(controller.Preview) == "function" and controller.Preview(mountId)
	if not model then
		return
	end
	model.Parent = viewport
	local box, size = model:GetBoundingBox()
	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	local distance = math.max(size.X, size.Y, size.Z) * 2.1 + 4
	table.insert(previews, { Camera = camera, Center = box.Position, Distance = distance, Height = size.Y * 0.55 + 2 })
end

local function buyMount(mountId: string)
	OnlineClient.Send("BuyMount", mountId)
	OnlineUi.Sound("ui_click")
end

-- (shared by the stable cards and the shop strip) the action button for a mount
local function mountButton(parent: Instance, def: any, props: { [string]: any })
	local isOwned = owns(def.Id)
	local isDefault = mountState.Mount == def.Id
	props.Parent = parent
	props.TextSize = props.TextSize or 13
	if isOwned then
		props.Text = if isDefault then "◆ YOUR MOUNT" else "RIDE BY DEFAULT"
		local button = OnlineUi.Button(props, not isDefault, function()
			if not isDefault then
				OnlineClient.Send("SetMount", def.Id)
				OnlineUi.Sound("ui_purchase")
			end
		end)
		if isDefault then
			OnlineUi.SetEnabled(button, false)
		end
		return button
	elseif def.Unlock.Kind == "Vendor" then
		local price = def.Unlock.Gold or 0
		local levelOk = level() >= (def.Unlock.Level or 1)
		local canPay = gold() >= price
		props.Text = if not levelOk then `NEEDS LEVEL {def.Unlock.Level}` else `BUY  {OnlineUi.Commas(price)} gold`
		local button = OnlineUi.Button(props, levelOk and canPay, function()
			if levelOk and canPay then
				buyMount(def.Id)
			end
		end)
		OnlineUi.SetEnabled(button, levelOk and canPay)
		return button
	end
	props.Text = "NOT OWNED"
	local button = OnlineUi.Button(props, false, function() end)
	OnlineUi.SetEnabled(button, false)
	return button
end

local function buildStable()
	local grid = scroller(content, { Size = UDim2.new(1, 0, 1, -30) })
	UiKit.Create("UIGridLayout", {
		CellSize = UDim2.fromOffset(272, 214),
		CellPadding = UDim2.fromOffset(10, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	for index, def in Mounts.List() do
		local isOwned = owns(def.Id)
		local rarity = OnlineUi.RarityColor(def.Rarity)
		local card = cell({
			LayoutOrder = index,
			BackgroundColor3 = if isOwned then Color3.fromRGB(30, 26, 26) else OnlineUi.Cell,
			Parent = grid,
		}, if isOwned then rarity else nil, if isOwned then 0.1 else 0.5)
		local viewport = UiKit.Create("ViewportFrame", {
			Position = UDim2.fromOffset(6, 6),
			Size = UDim2.new(1, -12, 0, 100),
			BackgroundColor3 = Color3.fromRGB(20, 16, 13),
			BackgroundTransparency = 0.2,
			Ambient = Color3.fromRGB(170, 160, 150),
			LightColor = Color3.fromRGB(255, 240, 220),
			LightDirection = Vector3.new(-0.4, -1, -0.6),
			ImageTransparency = if isOwned then 0 else 0.35,
			Parent = card,
		}, {
			UiKit.Corner(8),
			UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 140, 170)), Rotation = 90 }),
		})
		addPreview(viewport, def.Id)
		UiKit.Label({
			Position = UDim2.fromOffset(12, 110),
			Size = UDim2.new(1, -90, 0, 22),
			Text = def.Name,
			Font = Enum.Font.GothamBlack,
			TextSize = 17,
			TextColor3 = rarity,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = card,
		})
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 112),
			Size = UDim2.fromOffset(80, 18),
			Text = `+{math.floor(def.Speed * 100 + 0.5)}% speed`,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = GOOD,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = card,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(12, 134),
			Size = UDim2.new(1, -24, 0, 34),
			Text = if isOwned then def.Description else Mounts.SourceText(def),
			TextWrapped = true,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = if isOwned then Theme.Subtext else Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = card,
		})
		mountButton(card, def, {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -8),
			Size = UDim2.new(1, -24, 0, 30),
		})
	end
	UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, 22),
		Text = `<font color="{OnlineUi.Hex(GOLD)}">X</font> summons or dismisses your mount (1 s, out of combat). Taking damage, casting or talking to someone dismounts you.  Mounts bought here need you at the merchant.`,
		RichText = true,
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = content,
	})
end

----------------------------------------------------------------------------------------------------
-- Daily tab
----------------------------------------------------------------------------------------------------

local function sectionTitle(parent: Instance, text: string, position: UDim2)
	OnlineUi.Title(parent, text, position).TextSize = 17
end

local function buildDaily()
	local login = journal and journal.Login or {}
	local dailies = journal and journal.Dailies or {}
	-- login streak
	local top = cell({ Size = UDim2.new(1, 0, 0, 200), Parent = content }, GOLD_DEEP, 0.2)
	sectionTitle(top, "LOGIN STREAK", UDim2.fromOffset(16, 12))
	local streak = tonumber(login.Streak) or 0
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 14),
		Size = UDim2.fromOffset(400, 22),
		Text = `<font color="{OnlineUi.Hex(GOLD)}"><b>{streak}</b></font> day{if streak == 1 then "" else "s"} in a row  ·  rewards grow for 7 days, then day 7 repeats`,
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = top,
	})
	local row = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(16, 52),
		Size = UDim2.new(1, -220, 0, 130),
		BackgroundTransparency = 1,
		Parent = top,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }) })
	local index = tonumber(login.Index) or 1
	local claimable = login.Claimable == true
	for day, reward in Achievements.LoginRewards do
		local today = day == index
		local past = day < index or (today and not claimable)
		local box = cell({
			LayoutOrder = day,
			Size = UDim2.fromOffset(76, 126),
			BackgroundColor3 = if today then OnlineUi.CellOn elseif past then OnlineUi.CellOff else OnlineUi.Cell,
			Parent = row,
		}, if today then GOLD else nil, if today then 0 else 0.5)
		UiKit.Label({
			Position = UDim2.fromOffset(0, 8),
			Size = UDim2.new(1, 0, 0, 14),
			Text = if past then "◆ DONE" else `DAY {day}`,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = if today then GOLD elseif past then GOLD_DEEP else Theme.Subtext,
			Parent = box,
		})
		local icon = if reward.Rune then { "Rune", reward.Rune } elseif reward.Essence and not reward.Gold then { "Currency", "Essence" } else { "Currency", "Gold" }
		IconKit.Image({
			Kind = icon[1],
			Id = icon[2],
			Fallback = if icon[1] == "Rune" then "◆" else "◆",
			FallbackColor = GOLD,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 28),
			Size = UDim2.fromOffset(40, 40),
			Parent = box,
		})
		local power = 1 + 0.07 * (level() - 1)
		local lines = {}
		if reward.Gold then
			table.insert(lines, `{OnlineUi.Commas(math.floor(reward.Gold * power))} gold`)
		end
		if reward.Essence then
			table.insert(lines, `{reward.Essence} Essence`)
		end
		if reward.Rune then
			table.insert(lines, `{reward.Rune} rune`)
		end
		UiKit.Label({
			Position = UDim2.fromOffset(4, 74),
			Size = UDim2.new(1, -8, 0, 46),
			Text = table.concat(lines, "\n"),
			TextWrapped = true,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Theme.Text,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = box,
		})
	end
	local claim = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -20, 0, 118),
		Size = UDim2.fromOffset(180, 46),
		Text = if claimable then "CLAIM" else "CLAIMED",
		TextSize = 18,
		Parent = top,
	}, claimable, function()
		if claimable then
			OnlineClient.Send("ClaimDaily")
		end
	end)
	OnlineUi.SetEnabled(claim, claimable)

	-- today's tasks
	local tasksFrame = cell({ Position = UDim2.fromOffset(0, 212), Size = UDim2.new(1, 0, 1, -212), Parent = content }, Theme.PanelStroke, 0.4)
	sectionTitle(tasksFrame, "TODAY'S TASKS", UDim2.fromOffset(16, 12))
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 14),
		Size = UDim2.fromOffset(320, 20),
		Text = `New tasks in {durationText(tonumber(dailies.ResetIn) or 0)} (UTC midnight)`,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = tasksFrame,
	})
	local tasks = type(dailies.Tasks) == "table" and dailies.Tasks or {}
	if #tasks == 0 then
		UiKit.Label({
			Position = UDim2.fromOffset(16, 56),
			Size = UDim2.new(1, -32, 0, 20),
			Text = "Enter the world to receive today's tasks.",
			Font = Enum.Font.GothamMedium,
			TextSize = 14,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = tasksFrame,
		})
	end
	for i, entry in tasks do
		local job = Achievements.DailyGet(entry.Id)
		if job then
			local done = entry.Done == true
			local rowFrame = cell({
				Position = UDim2.fromOffset(16, 50 + (i - 1) * 54),
				Size = UDim2.new(1, -32, 0, 46),
				BackgroundColor3 = if done then Color3.fromRGB(24, 40, 34) else OnlineUi.CellOff,
				Parent = tasksFrame,
			}, if done then TEAL else nil, if done then 0.1 else 0.6)
			UiKit.Label({
				Position = UDim2.fromOffset(14, 0),
				Size = UDim2.fromOffset(30, 46),
				Text = if done then "◆" else "◇",
				Font = Enum.Font.GothamBlack,
				TextSize = 18,
				TextColor3 = if done then TEAL else Theme.Subtext,
				Parent = rowFrame,
			})
			UiKit.Label({
				Position = UDim2.fromOffset(48, 4),
				Size = UDim2.new(0.5, -48, 0, 20),
				Text = job.Text .. (if entry.Id == "d_bounties" then "  (the board in town)" else ""),
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = if done then TEAL else Theme.Text,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = rowFrame,
			})
			local need = tonumber(entry.Need) or job.Need
			local have = tonumber(entry.Have) or 0
			bar(rowFrame, { Position = UDim2.fromOffset(48, 26), Size = UDim2.new(0.5, -60, 0, 12) }, if done then 1 else have / need, if done then TEAL else GOLD, if done then "Done" else `{OnlineUi.Commas(have)} / {OnlineUi.Commas(need)}`)
			UiKit.Label({
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -14, 0, 0),
				Size = UDim2.new(0.5, -20, 1, 0),
				Text = Fanfare.RewardText(job.Rewards),
				RichText = true,
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				TextColor3 = Theme.Text,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = rowFrame,
			})
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

refresh = function()
	if not window or not window.Visible then
		return
	end
	refreshHeader()
	clearContent()
	if currentTab == "Achievements" then
		buildAchievements()
	elseif currentTab == "Titles" then
		buildTitles()
	elseif currentTab == "Stable" then
		buildStable()
	elseif currentTab == "Daily" then
		buildDaily()
	elseif currentTab == "Lore" then
		-- wave 5b: the lore pages (Controllers/Online/SecretsUi owns the found list)
		local module = script.Parent:FindFirstChild("SecretsUi")
		local ok, secretsUi = pcall(require, module)
		if ok and type(secretsUi) == "table" and type(secretsUi.BuildLore) == "function" then
			secretsUi.BuildLore(content)
		end
	end
end

local function buildWindow()
	window = OnlineUi.Window({
		Name = "Journal",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820, nil, UiKit.PhoneFloor)
	OnlineUi.Title(window, "JOURNAL")
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = "[ J ]",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		JournalUi.Toggle(false)
	end)
	headerPoints = UiKit.Label({
		Position = UDim2.fromOffset(150, 14),
		Size = UDim2.new(1, -470, 0, 26),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	headerTitle = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -116, 0, 14),
		Size = UDim2.fromOffset(300, 26),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = window,
	})
	local tabs = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 54),
		Size = UDim2.new(1, -40, 0, 32),
		BackgroundTransparency = 1,
		Parent = window,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for index, tab in TABS do
		local id = tab[1]
		tabButtons[id] = OnlineUi.Button({
			LayoutOrder = index,
			Size = UDim2.fromOffset(160, 32),
			Text = tab[2],
			TextSize = 14,
			Parent = tabs,
		}, false, function()
			if id == "Stable" then
				-- the stable has its own window now (ONLINE.md "Mounts and Companions": Controllers/Online/StableUi)
				local module = script.Parent:FindFirstChild("StableUi")
				local ok, stable = pcall(require, module)
				if ok and type(stable) == "table" and stable.Toggle then
					JournalUi.Toggle(false)
					stable.Toggle(true)
					return
				end
			end
			if currentTab ~= id then
				currentTab = id
				OnlineUi.Sound("ui_click")
				refresh()
			end
		end)
	end
	content = UiKit.Create("Frame", {
		Name = "Content",
		Position = UDim2.fromOffset(20, 98),
		Size = UDim2.new(1, -40, 1, -114),
		BackgroundTransparency = 1,
		Parent = window,
	})
end

function JournalUi.Toggle(open: boolean?, tab: string?)
	if not window then
		return
	end
	local want = if open == nil then not window.Visible else open
	if want and not OnlineClient.InWorld() then
		want = false
	end
	if tab then
		currentTab = tab
	end
	if want == window.Visible then
		if want then
			refresh()
		end
		return
	end
	if want then
		window.Visible = true
		OnlineClient.Send("GetJournal")
		refresh()
		local home = UDim2.fromScale(0.5, 0.5)
		window.Position = home + UDim2.fromOffset(0, 30)
		TweenService:Create(window, OnlineUi.POP, { Position = home }):Play()
		OnlineUi.Sound("ui_click")
	else
		window.Visible = false
		clearContent()
	end
end

function JournalUi.Get(): any
	return journal
end

----------------------------------------------------------------------------------------------------
-- The shop strip (mounts for sale beside an open vendor)
----------------------------------------------------------------------------------------------------

local strip: Frame

local function refreshStrip()
	for _, child in strip:GetChildren() do
		if child:IsA("GuiObject") and child.Name ~= "Head" then
			child:Destroy()
		end
	end
	local list = if vendorOpen and OnlineClient.InWorld() then vendorMounts(vendorOpen.VendorId) else {}
	strip.Visible = #list > 0
	if strip.Visible then
		-- (bot pass 2026-12-19) beside the shop window, not over the top-centre HUD
		task.delay(0.35, function()
			local playerGui = game:GetService("Players").LocalPlayer:FindFirstChildOfClass("PlayerGui")
			local vendorGui = playerGui and playerGui:FindFirstChild("OnlineVendor")
			local shop = vendorGui and vendorGui:FindFirstChild("Vendor", true)
			if shop and shop:IsA("GuiObject") and shop.Visible and strip.Visible then
				strip.AnchorPoint = Vector2.new(0, 0)
				strip.Position = UDim2.fromOffset(shop.AbsolutePosition.X + shop.AbsoluteSize.X + 12, shop.AbsolutePosition.Y + 8)
			end
		end)
	end
	for index, mountId in list do
		local def = Mounts.Get(mountId)
		if def then
			local row = cell({
				LayoutOrder = index + 1,
				Size = UDim2.new(1, 0, 0, 72),
				Parent = strip,
			}, OnlineUi.RarityColor(def.Rarity), 0.2)
			UiKit.Label({
				Position = UDim2.fromOffset(12, 6),
				Size = UDim2.new(1, -24, 0, 20),
				Text = def.Name,
				Font = Enum.Font.GothamBlack,
				TextSize = 15,
				TextColor3 = OnlineUi.RarityColor(def.Rarity),
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = row,
			})
			UiKit.Label({
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -12, 0, 8),
				Size = UDim2.fromOffset(90, 16),
				Text = `+{math.floor(def.Speed * 100 + 0.5)}% speed`,
				Font = Enum.Font.GothamBold,
				TextSize = 12,
				TextColor3 = GOOD,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = row,
			})
			mountButton(row, def, {
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.new(0.5, 0, 1, -8),
				Size = UDim2.new(1, -24, 0, 30),
			})
		end
	end
end

local function buildStrip()
	strip = OnlineUi.Window({
		Name = "MountShop",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 70),
		Size = UDim2.fromOffset(280, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(strip, 820)
	UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = strip })
	UiKit.Create("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		Parent = strip,
	})
	UiKit.Label({
		Name = "Head",
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 18),
		Text = "MOUNTS FOR SALE",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = strip,
	})
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function JournalUi.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineJournal", 36)
	buildWindow()
	buildStrip()
	pcall(Fanfare.Start)

	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Journal" and type(data) == "table" then
			journal = data
			if currentTab == "Stable" then
				if window.Visible then
					refreshHeader() -- the stable doesn't read the journal: keep its previews
				end
			else
				refresh()
			end
		elseif kind == "Mounts" and type(data) == "table" then
			mountState = {
				Owned = if type(data.Owned) == "table" then data.Owned else {},
				Mount = if typeof(data.Mount) == "string" then data.Mount else nil,
			}
			if currentTab == "Stable" then
				refresh()
			end
			refreshStrip()
		elseif kind == "Vendor" and type(data) == "table" then
			if data.Close or typeof(data.VendorId) ~= "string" then
				vendorOpen = nil
			else
				vendorOpen = { VendorId = data.VendorId, NpcId = data.NpcId }
			end
			refreshStrip()
		elseif kind == "Inventory" or kind == "Character" then
			if strip.Visible then
				refreshStrip()
			end
		elseif kind == "DailyReward" and type(data) == "table" and journal and type(journal.Login) == "table" then
			journal.Login.Claimable = data.Claimable == true
			if currentTab == "Daily" then
				refresh()
			end
		elseif kind == "InWorld" then
			if data ~= true then
				JournalUi.Toggle(false)
				vendorOpen = nil
				refreshStrip()
			end
		end
	end)

	RunService.RenderStepped:Connect(function(dt)
		if #previews == 0 or not window.Visible then
			return
		end
		previewAngle += dt * 0.5
		for _, preview in previews do
			local offset = CFrame.Angles(0, previewAngle, 0) * Vector3.new(0, 0, preview.Distance)
			local eye = preview.Center + offset + Vector3.new(0, preview.Height, 0)
			preview.Camera.CFrame = CFrame.lookAt(eye, preview.Center)
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Journal", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			JournalUi.Toggle()
		end
	end)
end

return JournalUi
