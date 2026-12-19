-- Pantheon Online (ONLINE.md "Client"): the inventory, the character sheet and the stash, while in the world.
--  * I   the inventory window (right): the paper doll with the 11 equipment slots around the champion medallion, the
--        8 × 5 bag (rarity borders and glow, item level in the corner, animated borders on Legendary+), gold, SORT.
--  * C   the character sheet (left): level, XP, power, and the stat sheet grouped as Offense / Defense / Utility /
--        Procs (Shared/Online/StatSheet.Describe when it exists).
--  * The stash window (left, in the sheet's place) opens when the server sends "Stash" (OpenStash at the stash).
-- Mouse: click a bag item to equip it, click a worn item to take it off, drag between bag cells to move, onto a doll
-- slot to equip there (Ring1 / Ring2), between bag and stash to store / take; shift-click stores while the stash is
-- open; right-click salvages (a confirm for Rare and better). Touch: tap selects, then EQUIP / SALVAGE in the footer.
-- Every change is a request (OnlineAction); the windows redraw from the server's next "Inventory" / "Stash".

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds")) -- rebindable hotkeys (settings window)
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))
local StationWindows = require(script.Parent:WaitForChild("StationWindows"))
local Classes = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Classes"))

local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local InventoryUi = {}
-- (wave 2, VendorUi) Hooks other windows add while they're open: each fn(kind, key, item, point?) -> true when it
-- handled the gesture. DropHandlers: a bag / equip / stash item dropped outside this window's own cells.
-- ContextHandlers: right-click (or the touch SALVAGE button) on an item, before salvage. HintSuffix: extra hint text.
InventoryUi.DropHandlers = {} :: { (string, any, any, Vector2?) -> boolean }
InventoryUi.ContextHandlers = {} :: { (string, any, any, Vector2?) -> boolean }
InventoryUi.HintSuffix = nil :: string?
local function runHooks(list: { any }, kind: string, key: any, item: any, point: Vector2?): boolean
	for _, handler in list do
		local ok, handled = pcall(handler, kind, key, item, point)
		if ok and handled == true then
			return true
		end
	end
	return false
end

local player = Players.LocalPlayer

local BAG_COLUMNS, BAG_ROWS = 8, 5
local CELL, CELL_GAP = 50, 6
local DOLL_CELL = 52
local STASH_COLUMNS, STASH_ROWS = 10, 5
local STASH_CELL, STASH_GAP = 40, 5
local STASH_PER_TAB = STASH_COLUMNS * STASH_ROWS
local DRAG_THRESHOLD = 6
local SLIDE = TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local CONFIRM_RANK = 3 -- Rare and better ask before salvage

local BAG_WIDTH = BAG_COLUMNS * CELL + (BAG_COLUMNS - 1) * CELL_GAP
local BAG_HEIGHT = BAG_ROWS * CELL + (BAG_ROWS - 1) * CELL_GAP
local WINDOW_PAD = 22
local INV_SIZE = Vector2.new(BAG_WIDTH + WINDOW_PAD * 2, 652)
local SHEET_SIZE = Vector2.new(360, 652)
local STASH_WIDTH = STASH_COLUMNS * STASH_CELL + (STASH_COLUMNS - 1) * STASH_GAP
local STASH_SIZE = Vector2.new(STASH_WIDTH + WINDOW_PAD * 2, 400)

-- Paper doll: column / row in a 5 × 4 frame around the medallion.
local DOLL_LAYOUT = {
	Helm = { 0, 0 }, Chest = { 0, 1 }, Belt = { 0, 2 }, Boots = { 0, 3 },
	Amulet = { 4, 0 }, Gloves = { 4, 1 }, Ring1 = { 4, 2 }, Ring2 = { 4, 3 },
	Weapon = { 1, 3 }, Relic = { 2, 3 }, Offhand = { 3, 3 },
}
local STAT_GROUPS = {
	{ "OFFENSE", { "Damage", "CritChance", "CritDamage", "CooldownReduction", "DamageVsElites", "DamageVsBosses" } },
	{ "DEFENSE", { "MaxHealth", "MaxHealthPct", "Armor", "Lifesteal", "Healing" } },
	{ "UTILITY", { "MoveSpeed", "GoldFind", "MagicFind" } },
}
local STAT_BASE = { CritChance = 0.05, CritDamage = 0.5 } -- shown when the sheet leaves them out

type Cell = {
	Kind: string, -- "Bag" | "Equip" | "Stash"
	Key: any, -- bag index, equipment slot, or stash index
	Button: TextButton,
	Stroke: UIStroke,
	StrokeGradient: UIGradient,
	Glow: Frame,
	Icon: ImageLabel,
	Glyph: TextLabel,
	Level: TextLabel,
	Empty: TextLabel,
	Item: any,
}

local gui: ScreenGui
local invWindow: Frame
local sheetWindow: Frame
local stashWindow: Frame
local confirmRoot: Frame
local confirmText: TextLabel
local goldLabel: TextLabel
local equipButton: TextButton
local salvageButton: TextButton
local footerHint: TextLabel
local dollName: TextLabel
local dollLevel: TextLabel
local dollMedallionHolder: Frame
local sheetRefs: any = {}
local stashTabs: Frame
local stashTabLabel: TextLabel

local bagCells: { [number]: Cell } = {}
local dollCells: { [string]: Cell } = {}
local stashCells: { [number]: Cell } = {}
local stashTab = 1
local stashOpen = false
local selected: Cell? = nil
local pressed: { Cell: Cell, At: Vector2 }? = nil
local drag: { Cell: Cell, Ghost: Frame }? = nil
local confirmGuid: string? = nil
local shiftHeld = false
local dollChampion: string? = nil

----------------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------------

-- Bag / Stash.Items are full arrays with `false` in empty places; tolerate string keys too.
local function at(container: any, key: any): any
	if type(container) ~= "table" then
		return nil
	end
	local value = container[key]
	if value == nil then
		value = container[tostring(key)]
	end
	return if type(value) == "table" then value else nil
end

local function inventory(): any
	return OnlineClient.Get("Inventory") or {}
end

local function bagSize(): number
	return math.clamp(tonumber(inventory().BagSize) or BAG_COLUMNS * BAG_ROWS, 0, BAG_COLUMNS * BAG_ROWS)
end

local function equipped(slot: string): any
	return at(inventory().Equipment, slot)
end

local function gold(): number
	local inv, character, profile = OnlineClient.Get("Inventory"), OnlineClient.Get("Character"), OnlineClient.Get("Profile")
	for _, source in { inv, character, profile } do
		if type(source) == "table" and tonumber(source.Gold) then
			return tonumber(source.Gold) :: number
		end
	end
	return 0
end

-- Gold, then the hero's Essence (wave 2, from Online/AbilitiesUi) when known.
local function goldText(): string
	local ok, essence = pcall(function()
		return (require(script.Parent:FindFirstChild("AbilitiesUi") :: any) :: any).Essence()
	end)
	return OnlineUi.Commas(gold()) .. (if ok and tonumber(essence) then string.format('   <font color="#80D6FF">◇ %s</font>', OnlineUi.Commas(essence)) else "")
end

-- What a bag item would replace if equipped (for the tooltip's compare column): nil when a matching slot is empty.
local function compareFor(item: any): any
	local slots = OnlineUi.SlotsFor(item and item.Slot)
	for _, slot in slots do
		if not equipped(slot) then
			return nil
		end
	end
	return slots[1] and equipped(slots[1]) or nil
end

local function touchMode(): boolean
	return UserInputService.TouchEnabled and not UserInputService.MouseEnabled
end

----------------------------------------------------------------------------------------------------
-- Cells
----------------------------------------------------------------------------------------------------

local legendaryStrokes: { [UIGradient]: boolean } = {}

local function makeCell(kind: string, key: any, parent: Instance, size: number, position: UDim2?, layoutOrder: number?): Cell
	local button: TextButton = UiKit.Create("TextButton", {
		Name = tostring(key),
		Size = UDim2.fromOffset(size, size),
		Position = position or UDim2.new(),
		LayoutOrder = layoutOrder or 0,
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	}, { UiKit.Corner(3) })
	OnlineUi.Well(button) -- an inset well: dark lip at the top
	local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
	stroke.Parent = button
	local strokeGradient = UiKit.Create("UIGradient", { Enabled = false, Parent = stroke })
	local glow = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.PanelStroke,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = button,
	}, {
		UiKit.Corner(3),
		UiKit.Create("UIGradient", {
			Rotation = -90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.35),
				NumberSequenceKeypoint.new(0.7, 0.9),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})
	local icon = UiKit.Create("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.78, 0.78),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = button,
	})
	local glyph = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = math.floor(size * 0.46),
		Parent = button,
	})
	local level = UiKit.Label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -3, 1, -1),
		Size = UDim2.fromOffset(24, 12),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextStrokeTransparency = 0.3,
		Parent = button,
	})
	local empty = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 9,
		TextColor3 = Theme.Subtext,
		TextTransparency = 0.35,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Parent = button,
	}, nil)
	UiKit.Create("UIPadding", { PaddingBottom = UDim.new(0, 3), Parent = empty })
	return {
		Kind = kind,
		Key = key,
		Button = button,
		Stroke = stroke,
		StrokeGradient = strokeGradient,
		Glow = glow,
		Icon = icon,
		Glyph = glyph,
		Level = level,
		Empty = empty,
		Item = nil,
	}
end

local function setCell(cell: Cell, item: any, locked: boolean?)
	cell.Item = item
	local selectedHere = selected == cell
	if item then
		local color = OnlineUi.RarityColor(item.Rarity)
		local rank = OnlineUi.RarityRank(item.Rarity)
		cell.Stroke.Color = color
		cell.Stroke.Thickness = if selectedHere then 3 else (if rank >= 4 then 2 else 1.5)
		cell.Stroke.Transparency = if rank <= 1 then 0.45 else 0
		cell.Glow.BackgroundColor3 = color
		cell.Glow.BackgroundTransparency = if rank <= 1 then 0.75 else 0.35
		local image, glyph = OnlineUi.ItemIcon(item)
		cell.Icon.Visible = image ~= nil
		cell.Icon.Image = image or ""
		cell.Glyph.Text = glyph
		cell.Glyph.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.25)
		cell.Glyph.TextTransparency = 0
		cell.Level.Text = if item.ItemLevel then tostring(item.ItemLevel) else ""
		cell.Empty.Text = ""
		cell.Button.BackgroundTransparency = 0.05
		-- Legendary and better: a light sweeping round the border
		local animated = rank >= 4
		cell.StrokeGradient.Enabled = animated
		if animated then
			cell.StrokeGradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, color),
				ColorSequenceKeypoint.new(0.5, color:Lerp(Color3.new(1, 1, 1), 0.85)),
				ColorSequenceKeypoint.new(1, color),
			})
			legendaryStrokes[cell.StrokeGradient] = true
		else
			legendaryStrokes[cell.StrokeGradient] = nil
		end
	else
		legendaryStrokes[cell.StrokeGradient] = nil
		cell.StrokeGradient.Enabled = false
		cell.Stroke.Color = if selectedHere then GOLD else Theme.PanelStroke
		cell.Stroke.Thickness = if selectedHere then 2 else 1
		cell.Stroke.Transparency = if locked then 0.8 else 0.3
		cell.Glow.BackgroundTransparency = 1
		cell.Icon.Visible = false
		cell.Level.Text = ""
		cell.Button.BackgroundTransparency = if locked then 0.6 else 0.25
		if cell.Kind == "Equip" then
			cell.Glyph.Text = OnlineUi.SlotGlyph(cell.Key)
			cell.Glyph.TextColor3 = Theme.Subtext
			cell.Glyph.TextTransparency = 0.7
			cell.Empty.Text = string.upper(OnlineUi.SlotLabel(cell.Key))
		else
			cell.Glyph.Text = if locked then "🔒" else ""
			cell.Glyph.TextTransparency = 0.6
			cell.Empty.Text = ""
		end
	end
end

local function cellUnder(point: Vector2, cells: { [any]: Cell }): Cell?
	for _, cell in cells do
		local button = cell.Button
		if button.Visible and button:IsDescendantOf(gui) then
			local position, size = button.AbsolutePosition, button.AbsoluteSize
			if point.X >= position.X and point.X <= position.X + size.X and point.Y >= position.Y and point.Y <= position.Y + size.Y then
				return cell
			end
		end
	end
	return nil
end

local function inside(frame: GuiObject, point: Vector2): boolean
	if not frame.Visible then
		return false
	end
	local position, size = frame.AbsolutePosition, frame.AbsoluteSize
	return point.X >= position.X and point.X <= position.X + size.X and point.Y >= position.Y and point.Y <= position.Y + size.Y
end

----------------------------------------------------------------------------------------------------
-- Refresh
----------------------------------------------------------------------------------------------------

local function refreshFooter()
	local item = selected and selected.Item
	local canAct = item ~= nil and touchMode()
	equipButton.Visible = canAct and selected ~= nil and selected.Kind ~= "Stash"
	equipButton.Text = if selected and selected.Kind == "Equip" then "UNEQUIP" else "EQUIP"
	salvageButton.Visible = canAct and selected ~= nil and selected.Kind == "Bag"
	footerHint.Visible = not canAct
end

local function refreshBag()
	local inv = inventory()
	local size = bagSize()
	for index, cell in bagCells do
		setCell(cell, if index <= size then at(inv.Bag, index) else nil, index > size)
	end
	for slot, cell in dollCells do
		setCell(cell, at(inv.Equipment, slot))
	end
	goldLabel.Text = goldText()
	if selected and not selected.Item then
		selected = nil
	end
	refreshFooter()
end

local function refreshStash()
	local data = OnlineClient.Get("Stash") or {}
	local tabs = math.max(1, math.floor(tonumber(data.Tabs) or 1))
	stashTab = math.clamp(stashTab, 1, tabs)
	stashTabLabel.Text = if tabs > 1 then string.format("TAB %d / %d", stashTab, tabs) else ""
	stashTabs.Visible = tabs > 1
	-- Items is one flat array over every tab (false = empty), TabSize per tab
	local tabSize = math.clamp(math.floor(tonumber(data.TabSize) or STASH_PER_TAB), 1, STASH_PER_TAB)
	local offset = (stashTab - 1) * tabSize
	for index, cell in stashCells do
		cell.Key = offset + index
		cell.Button.Visible = index <= tabSize
		setCell(cell, if index <= tabSize then at(data.Items, offset + index) else nil)
	end
end

local function statLine(parent: Instance, order: number, key: string, value: number)
	local row = UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	local zero = math.abs(value) < 1e-6
	local StatSheet = OnlineUi.SharedModule("StatSheet")
	if type(StatSheet) == "table" and type(StatSheet.Describe) == "function" then
		UiKit.Label({
			Size = UDim2.fromScale(1, 1),
			Text = OnlineUi.DescribeStat(key, value),
			Font = Enum.Font.GothamMedium,
			TextSize = 14,
			TextColor3 = if zero then Theme.Subtext else Theme.Text,
			TextTransparency = if zero then 0.3 else 0,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		return
	end
	UiKit.Label({
		Size = UDim2.new(0.65, 0, 1, 0),
		Text = OnlineUi.StatLabel(key),
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = if zero then Theme.Subtext else Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = row,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.35, 0, 1, 0),
		Text = if string.sub(key, 1, 5) == "Proc:" then OnlineUi.DescribeStat(key, value) else OnlineUi.StatValue(key, value, false),
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = if zero then Theme.Subtext else GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = row,
	})
	-- dotted leader between the two columns
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 1, -1),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = Theme.PanelStroke,
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		Parent = row,
	})
end

local function refreshSheet()
	local character = OnlineClient.Get("Character") or {}
	local champion = OnlineUi.Champion(character.ChampionId or player:GetAttribute("ChampionId"))
	local level = tonumber(character.Level) or tonumber(player:GetAttribute("OnlineLevel")) or 1
	local championName = champion and champion.DisplayName or "Champion"
	-- header (sheet and doll)
	for _, refs in { { sheetRefs.MedallionHolder, sheetRefs.Name, sheetRefs.Level, 64 }, { dollMedallionHolder, dollName, dollLevel, 84 } } do
		local holder, nameLabel, levelLabel, size = refs[1], refs[2], refs[3], refs[4]
		local championId = champion and champion.Id
		if holder and holder:GetAttribute("Champion") ~= championId then
			holder:SetAttribute("Champion", championId)
			holder:ClearAllChildren()
			OnlineUi.Medallion(holder, size, championId, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
		end
		-- the hero, not the body: their name, class and (from 25) patron god; the medallion still shows the look
		local classDef = Classes.Get(Classes.Of(character))
		local model = player.Character
		local patron = model and model:GetAttribute("Patron")
		local patronDef = if type(patron) == "string" then OnlineUi.Champion(patron) else nil
		local heroName = if type(character.Name) == "string" and character.Name ~= "" then character.Name else player.DisplayName
		nameLabel.Text = string.upper(heroName or championName)
		-- the Faction War banner (FactionService's player attribute Faction): ★ CONCORD / ▼ PACT
		local faction = player:GetAttribute("Faction")
		local factionText = if faction == "Concord" then "  ·  ★ CONCORD" elseif faction == "Pact" then "  ·  ▼ PACT" else ""
		levelLabel.Text = string.format("LEVEL %d%s%s%s", level,
			if classDef then "  ·  " .. string.upper(classDef.DisplayName) else "",
			if patronDef then "  ·  " .. string.upper(patronDef.DisplayName) else "",
			factionText)
	end
	dollChampion = champion and champion.Id
	local xp, toNext = tonumber(character.Xp) or 0, tonumber(character.XpToNext) or 0
	local ratio = if toNext > 0 then math.clamp(xp / toNext, 0, 1) else 0
	TweenService:Create(sheetRefs.XpFill, OnlineUi.FAST, { Size = UDim2.fromScale(ratio, 1) }):Play()
	sheetRefs.XpText.Text = if toNext > 0 then string.format("%s / %s XP", OnlineUi.Commas(xp), OnlineUi.Commas(toNext)) else "MAX LEVEL"
	local power = tonumber(character.Power)
	sheetRefs.Power.Text = if power then string.format("Level power  ×%.2f health and damage", power) else ""

	local list = sheetRefs.List
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local stats = type(character.Stats) == "table" and character.Stats or {}
	local shown = {}
	local order = 0
	local function header(text: string)
		order += 1
		UiKit.Label({
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, 26),
			Text = text,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = GOLD,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Bottom,
			Parent = list,
		})
	end
	for _, group in STAT_GROUPS do
		header(group[1])
		for _, key in group[2] do
			shown[key] = true
			order += 1
			statLine(list, order, key, tonumber(stats[key]) or STAT_BASE[key] or 0)
		end
	end
	local procs, other = {}, {}
	for key, value in stats do
		if typeof(key) == "string" and not shown[key] and tonumber(value) then
			table.insert(if string.sub(key, 1, 5) == "Proc:" then procs else other, key)
		end
	end
	table.sort(procs)
	table.sort(other)
	if #procs > 0 then
		header("PROCS")
		for _, key in procs do
			order += 1
			statLine(list, order, key, tonumber(stats[key]) or 0)
		end
	end
	if #other > 0 then
		header("OTHER")
		for _, key in other do
			order += 1
			statLine(list, order, key, tonumber(stats[key]) or 0)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Windows
----------------------------------------------------------------------------------------------------

local function slideIn(window: Frame, fromRight: boolean)
	local home = window:GetAttribute("Home")
	if typeof(home) ~= "UDim2" then
		home = window.Position
		window:SetAttribute("Home", home)
	end
	window.Position = home + UDim2.fromOffset(if fromRight then 50 else -50, 0)
	window.Visible = true
	TweenService:Create(window, SLIDE, { Position = home }):Play()
end

local function anyOpen(): boolean
	return invWindow.Visible or sheetWindow.Visible or stashWindow.Visible
end

local function endDrag()
	if drag then
		drag.Ghost:Destroy()
		drag = nil
	end
	pressed = nil
	for _, cell in dollCells do
		setCell(cell, cell.Item)
	end
end

local function closeAll()
	invWindow.Visible = false
	sheetWindow.Visible = false
	stashWindow.Visible = false
	confirmRoot.Visible = false
	stashOpen = false
	selected = nil
	endDrag()
	ItemTooltip.Hide()
end

function InventoryUi.ToggleInventory(open: boolean?)
	local want = if open == nil then not invWindow.Visible else open
	if want == invWindow.Visible then
		return
	end
	if want then
		refreshBag()
		slideIn(invWindow, true)
		OnlineUi.Sound("ui_click")
	else
		invWindow.Visible = false
		selected = nil
		endDrag()
		ItemTooltip.Hide()
		if stashOpen then
			stashWindow.Visible = false
			stashOpen = false
		end
	end
end

function InventoryUi.ToggleSheet(open: boolean?)
	local want = if open == nil then not sheetWindow.Visible else open
	if want == sheetWindow.Visible then
		return
	end
	if want then
		stashWindow.Visible = false
		stashOpen = false
		refreshSheet()
		slideIn(sheetWindow, false)
		OnlineUi.Sound("ui_click")
	else
		sheetWindow.Visible = false
	end
end

local function openStash()
	stashOpen = true
	sheetWindow.Visible = false
	refreshStash()
	local wasOpen = stashWindow.Visible
	if not wasOpen then
		slideIn(stashWindow, false)
	end
	InventoryUi.ToggleInventory(true)
	if not wasOpen then
		-- walk away from the stash keeper and the stash closes; it closes the vendor / Exchange too (no stacking)
		StationWindows.Opened("Stash", { Range = 22 }, function()
			stashWindow.Visible = false
			stashOpen = false
		end, function()
			return stashWindow.Visible
		end)
	end
end

function InventoryUi.IsOpen(): boolean
	return gui ~= nil and anyOpen()
end

----------------------------------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------------------------------

local function findBagIndex(guid: any): number?
	if guid == nil then
		return nil
	end
	local bag = inventory().Bag
	for index = 1, BAG_COLUMNS * BAG_ROWS do
		local item = at(bag, index)
		if item and item.Guid == guid then
			return index
		end
	end
	return nil
end

local function salvage(cell: Cell)
	local item = cell.Item
	if item and runHooks(InventoryUi.ContextHandlers, cell.Kind, cell.Key, item, nil) then
		ItemTooltip.Hide()
		return
	end
	if cell.Kind ~= "Bag" or not item then
		return
	end
	if OnlineUi.RarityRank(item.Rarity) >= CONFIRM_RANK then
		confirmGuid = item.Guid
		local color = OnlineUi.RarityColor(item.Rarity)
		confirmText.Text = string.format(
			'Salvage <font color="%s"><b>%s</b></font> for gold?\nThis can\'t be undone.',
			OnlineUi.Hex(color),
			OnlineUi.EscapeRich(OnlineUi.ItemName(item))
		)
		confirmRoot.Visible = true
		ItemTooltip.Hide()
		return
	end
	OnlineClient.Send("Salvage", cell.Key)
	OnlineUi.Sound("obol_pickup")
	ItemTooltip.Hide()
end

-- The cell's main action (click / tap EQUIP).
local function primary(cell: Cell)
	local item = cell.Item
	if not item then
		return
	end
	if cell.Kind == "Bag" then
		if stashOpen and shiftHeld then
			OnlineClient.Send("StashMove", "BagToStash", cell.Key)
		elseif #OnlineUi.SlotsFor(item.Slot) > 0 then
			OnlineClient.Send("Equip", cell.Key)
			OnlineUi.Sound("ui_click")
		end
	elseif cell.Kind == "Equip" then
		OnlineClient.Send("Unequip", cell.Key)
		OnlineUi.Sound("ui_click")
	elseif cell.Kind == "Stash" then
		OnlineClient.Send("StashMove", "StashToBag", cell.Key)
	end
	ItemTooltip.Hide()
end

local function drop(source: Cell, point: Vector2)
	local item = source.Item
	if not item then
		return
	end
	local bagTarget = cellUnder(point, bagCells)
	local dollTarget = cellUnder(point, dollCells)
	if not bagTarget and not dollTarget and runHooks(InventoryUi.DropHandlers, source.Kind, source.Key, item, point) then
		return
	end
	if source.Kind == "Bag" then
		if bagTarget and bagTarget ~= source then
			OnlineClient.Send("MoveItem", source.Key, bagTarget.Key)
		elseif dollTarget then
			if table.find(OnlineUi.SlotsFor(item.Slot), dollTarget.Key) then
				local ring = if dollTarget.Key == "Ring1" or dollTarget.Key == "Ring2" then dollTarget.Key else nil
				OnlineClient.Send("Equip", source.Key, ring)
				OnlineUi.Sound("ui_click")
			end
		elseif stashOpen and inside(stashWindow, point) then
			OnlineClient.Send("StashMove", "BagToStash", source.Key)
		end
	elseif source.Kind == "Equip" then
		if bagTarget or (inside(invWindow, point) and not dollTarget) then
			OnlineClient.Send("Unequip", source.Key)
			OnlineUi.Sound("ui_click")
		end
	elseif source.Kind == "Stash" then
		if bagTarget or inside(invWindow, point) then
			OnlineClient.Send("StashMove", "StashToBag", source.Key)
		end
	end
end

local function hint(cell: Cell): string
	if touchMode() then
		return if cell.Kind == "Stash" then "Tap again to take" else "Tap again to " .. (if cell.Kind == "Equip" then "unequip" else "equip")
	end
	if cell.Kind == "Equip" then
		return "Click: unequip  ·  Drag to the bag"
	elseif cell.Kind == "Stash" then
		return "Click: take  ·  Drag to the bag"
	end
	if InventoryUi.HintSuffix then
		return "Click: equip  ·  Drag: move  ·  " .. InventoryUi.HintSuffix
	end
	return "Click: equip  ·  Drag: move  ·  Right-click: salvage" .. (if stashOpen then "  ·  Shift-click: stash" else "")
end

local function startDrag(cell: Cell)
	ItemTooltip.Hide()
	local size = cell.Button.AbsoluteSize
	local ghost = UiKit.Create("Frame", {
		Name = "DragGhost",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.15,
		Rotation = -4,
		ZIndex = 50,
		Parent = gui,
	}, { UiKit.Corner(3), UiKit.Stroke(OnlineUi.RarityColor(cell.Item.Rarity), 2) })
	local _, glyph = OnlineUi.ItemIcon(cell.Item)
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = glyph,
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = OnlineUi.RarityColor(cell.Item.Rarity),
		ZIndex = 51,
		Parent = ghost,
	}, nil)
	drag = { Cell = cell, Ghost = ghost }
	-- valid doll slots light up
	if cell.Kind == "Bag" then
		for _, slot in OnlineUi.SlotsFor(cell.Item.Slot) do
			local target = dollCells[slot]
			if target then
				target.Stroke.Color = GOLD
				target.Stroke.Thickness = 3
				target.Stroke.Transparency = 0
			end
		end
	end
end

local function wireCell(cell: Cell)
	local button = cell.Button
	button.MouseEnter:Connect(function()
		if drag or not cell.Item then
			return
		end
		if not (selected == cell) then
			cell.Button.BackgroundColor3 = OnlineUi.CellHover
		end
		ItemTooltip.Show(cell.Item, button, if cell.Kind ~= "Equip" then compareFor(cell.Item) else nil, hint(cell))
	end)
	button.MouseLeave:Connect(function()
		cell.Button.BackgroundColor3 = OnlineUi.Cell
		if cell.Item and ItemTooltip.IsShowing(cell.Item) then
			ItemTooltip.Hide()
		end
	end)
	button.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			if cell.Item then
				pressed = { Cell = cell, At = UserInputService:GetMouseLocation() }
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			salvage(cell)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			-- tap: select (shows the tooltip and the footer actions); tap the selected item again to act
			if selected == cell and cell.Item then
				primary(cell)
				selected = nil
			else
				selected = if cell.Item then cell else nil
				if cell.Item then
					ItemTooltip.Show(cell.Item, button, if cell.Kind ~= "Equip" then compareFor(cell.Item) else nil, hint(cell))
				else
					ItemTooltip.Hide()
				end
			end
			refreshBag()
			if stashOpen then
				refreshStash()
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function buildInventory()
	invWindow = OnlineUi.Window({
		Name = "Inventory",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -24, 0.5, 0),
		Size = UDim2.fromOffset(INV_SIZE.X, INV_SIZE.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(invWindow, 820, nil, UiKit.PhoneFloor)
	OnlineUi.Title(invWindow, "INVENTORY")
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = "[ I ]",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = invWindow,
	})
	OnlineUi.CloseButton(invWindow, function()
		InventoryUi.ToggleInventory(false)
	end)

	-- paper doll
	local doll = UiKit.Create("Frame", {
		Name = "Doll",
		Position = UDim2.fromOffset(WINDOW_PAD, 60),
		Size = UDim2.fromOffset(BAG_WIDTH, 232),
		BackgroundColor3 = Color3.fromRGB(8, 7, 10),
		BackgroundTransparency = 0.45,
		Parent = invWindow,
	}, { UiKit.Corner(3), UiKit.Stroke(OnlineUi.Bronze, 1) })
	OnlineUi.Well(doll)
	doll:SetAttribute("NoUiSound", true)
	-- a soft gold halo behind the medallion
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(BAG_WIDTH / 2, 64),
		Size = UDim2.fromOffset(170, 170),
		BackgroundColor3 = GOLD,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Parent = doll,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.82),
				NumberSequenceKeypoint.new(0.5, 0.94),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Rotation = 90,
		}),
	})
	dollMedallionHolder = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(BAG_WIDTH / 2, 10),
		Size = UDim2.fromOffset(90, 90),
		BackgroundTransparency = 1,
		Parent = doll,
	})
	dollName = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(BAG_WIDTH / 2, 104),
		Size = UDim2.fromOffset(240, 22),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		Parent = doll,
	})
	dollLevel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(BAG_WIDTH / 2, 126),
		Size = UDim2.fromOffset(240, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = GOLD,
		Parent = doll,
	})
	local columnStep = (BAG_WIDTH - DOLL_CELL) / 4
	for slot, place in DOLL_LAYOUT do
		local cell = makeCell("Equip", slot, doll, DOLL_CELL, UDim2.fromOffset(math.floor(place[1] * columnStep), place[2] * 60))
		dollCells[slot] = cell
		wireCell(cell)
		setCell(cell, nil)
	end

	-- bag
	local bag = UiKit.Create("Frame", {
		Name = "Bag",
		Position = UDim2.fromOffset(WINDOW_PAD, 306),
		Size = UDim2.fromOffset(BAG_WIDTH, BAG_HEIGHT),
		BackgroundTransparency = 1,
		Parent = invWindow,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CELL, CELL),
			CellPadding = UDim2.fromOffset(CELL_GAP, CELL_GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	bag:SetAttribute("NoUiSound", true)
	for index = 1, BAG_COLUMNS * BAG_ROWS do
		local cell = makeCell("Bag", index, bag, CELL, nil, index)
		bagCells[index] = cell
		wireCell(cell)
		setCell(cell, nil)
	end

	-- footer: gold, hint, actions
	local footerY = 306 + BAG_HEIGHT + 14
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(WINDOW_PAD, footerY + 8),
		Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = GOLD,
		Parent = invWindow,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Stroke(OnlineUi.GoldDeep, 2),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(190, 150, 90)), Rotation = 45 }),
	})
	goldLabel = UiKit.Label({
		Position = UDim2.fromOffset(WINDOW_PAD + 26, footerY + 5),
		Size = UDim2.fromOffset(300, 24),
		Text = "0",
		RichText = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = invWindow,
	})
	footerHint = UiKit.Label({
		Position = UDim2.fromOffset(WINDOW_PAD, footerY + 34),
		Size = UDim2.new(1, -WINDOW_PAD * 2, 0, 14),
		Text = "Right-click to salvage  ·  drag to move",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = invWindow,
	})
	-- the footer follows what right-click does now: sell / offer / list while a shop, trade or the Exchange has it
	-- (InventoryUi.HintSuffix), salvage otherwise (bot pass 2026-12-19: the shop said "sell", the bag "salvage")
	task.spawn(function()
		local shown = nil
		while footerHint and footerHint.Parent do
			local suffix = InventoryUi.HintSuffix
			if suffix ~= shown then
				shown = suffix
				footerHint.Text = if suffix then suffix .. "  ·  drag to move" else "Right-click to salvage  ·  drag to move"
				footerHint.TextColor3 = if suffix then GOLD else Theme.Subtext
			end
			task.wait(0.25)
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -WINDOW_PAD, 0, footerY),
		Size = UDim2.fromOffset(84, 32),
		Text = "SORT",
		TextSize = 14,
		Parent = invWindow,
	}, false, function()
		OnlineClient.Send("SortBag")
	end)
	salvageButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(WINDOW_PAD + 92), 0, footerY),
		Size = UDim2.fromOffset(92, 32),
		Text = "SALVAGE",
		TextSize = 14,
		BackgroundColor3 = Theme.Bad,
		TextColor3 = OnlineUi.Ink,
		Visible = false,
		Parent = invWindow,
	}, false, function()
		if selected then
			salvage(selected)
		end
	end)
	equipButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(WINDOW_PAD + 192), 0, footerY),
		Size = UDim2.fromOffset(92, 32),
		Text = "EQUIP",
		TextSize = 14,
		Visible = false,
		Parent = invWindow,
	}, true, function()
		if selected then
			primary(selected)
			selected = nil
			refreshBag()
		end
	end)
end

local function buildSheet()
	sheetWindow = OnlineUi.Window({
		Name = "CharacterSheet",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(SHEET_SIZE.X, SHEET_SIZE.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(sheetWindow, 820, nil, UiKit.PhoneFloor)
	OnlineUi.Title(sheetWindow, "CHARACTER")
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = "[ C ]",
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = sheetWindow,
	})
	OnlineUi.CloseButton(sheetWindow, function()
		InventoryUi.ToggleSheet(false)
	end)
	sheetRefs.MedallionHolder = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 58),
		Size = UDim2.fromOffset(68, 68),
		BackgroundTransparency = 1,
		Parent = sheetWindow,
	})
	sheetRefs.Name = UiKit.Label({
		Position = UDim2.fromOffset(100, 64),
		Size = UDim2.new(1, -120, 0, 24),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = sheetWindow,
	})
	sheetRefs.Level = UiKit.Label({
		Position = UDim2.fromOffset(100, 90),
		Size = UDim2.new(1, -120, 0, 16),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = sheetWindow,
	})
	local xpBar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 138),
		Size = UDim2.new(1, -40, 0, 14),
		BackgroundColor3 = Color3.fromRGB(10, 8, 6),
		Parent = sheetWindow,
	}, { UiKit.Corner(2), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	sheetRefs.XpFill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = xpBar,
	}, {
		UiKit.Corner(2),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(OnlineUi.GoldDeep, Color3.fromRGB(255, 230, 150)) }),
	})
	sheetRefs.XpText = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextStrokeTransparency = 0.3,
		ZIndex = 2,
		Parent = xpBar,
	})
	sheetRefs.Power = UiKit.Label({
		Position = UDim2.fromOffset(20, 158),
		Size = UDim2.new(1, -40, 0, 16),
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = sheetWindow,
	})
	sheetRefs.List = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 180),
		Size = UDim2.new(1, -30, 1, -196),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = sheetWindow,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10) }),
	})
end

local function buildStash()
	stashWindow = OnlineUi.Window({
		Name = "Stash",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(STASH_SIZE.X, STASH_SIZE.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(stashWindow, 820, nil, UiKit.PhoneFloor)
	OnlineUi.Title(stashWindow, "STASH")
	UiKit.Label({
		Position = UDim2.fromOffset(WINDOW_PAD, 48),
		Size = UDim2.new(1, -WINDOW_PAD * 2, 0, 16),
		Text = "Shared by all your characters  ·  click or drag to move items",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = stashWindow,
	})
	OnlineUi.CloseButton(stashWindow, function()
		stashWindow.Visible = false
		stashOpen = false
	end)
	local grid = UiKit.Create("Frame", {
		Name = "Grid",
		Position = UDim2.fromOffset(WINDOW_PAD, 74),
		Size = UDim2.fromOffset(STASH_WIDTH, STASH_ROWS * STASH_CELL + (STASH_ROWS - 1) * STASH_GAP),
		BackgroundTransparency = 1,
		Parent = stashWindow,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(STASH_CELL, STASH_CELL),
			CellPadding = UDim2.fromOffset(STASH_GAP, STASH_GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	grid:SetAttribute("NoUiSound", true)
	for index = 1, STASH_PER_TAB do
		local cell = makeCell("Stash", index, grid, STASH_CELL, nil, index)
		stashCells[index] = cell
		wireCell(cell)
		setCell(cell, nil)
	end
	local footerY = 74 + STASH_ROWS * STASH_CELL + (STASH_ROWS - 1) * STASH_GAP + 16
	stashTabs = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(WINDOW_PAD, footerY),
		Size = UDim2.new(1, -WINDOW_PAD * 2, 0, 32),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = stashWindow,
	})
	stashTabLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(140, 32),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		Parent = stashTabs,
	})
	for _, step in { -1, 1 } do
		OnlineUi.Button({
			AnchorPoint = Vector2.new(if step < 0 then 0 else 1, 0),
			Position = UDim2.fromScale(if step < 0 then 0 else 1, 0),
			Size = UDim2.fromOffset(44, 32),
			Text = if step < 0 then "‹" else "›",
			TextSize = 20,
			Parent = stashTabs,
		}, false, function()
			stashTab += step
			refreshStash()
		end)
	end
end

local function buildConfirm()
	confirmRoot = UiKit.Create("Frame", {
		Name = "SalvageConfirm",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		Active = true,
		Visible = false,
		ZIndex = 20,
		Parent = gui,
	})
	local panel = OnlineUi.Window({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(400, 190),
		ZIndex = 21,
		Parent = confirmRoot,
	})
	UiKit.AutoScale(panel, 820)
	OnlineUi.Title(panel, "SALVAGE")
	confirmText = UiKit.Label({
		Position = UDim2.fromOffset(20, 56),
		Size = UDim2.new(1, -40, 0, 56),
		Text = "",
		RichText = true,
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = panel,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -18),
		Size = UDim2.fromOffset(130, 42),
		Text = "CANCEL",
		Parent = panel,
	}, false, function()
		confirmRoot.Visible = false
		confirmGuid = nil
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.fromOffset(160, 42),
		Text = "SALVAGE",
		BackgroundColor3 = Theme.Bad,
		TextColor3 = OnlineUi.Ink,
		Parent = panel,
	}, false, function()
		-- the bag may have changed under the dialog: salvage the same item wherever it is now
		local index = findBagIndex(confirmGuid)
		confirmRoot.Visible = false
		confirmGuid = nil
		if index then
			OnlineClient.Send("Salvage", index)
			OnlineUi.Sound("obol_pickup")
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

-- The bag key is bound through ContextActionService above everything: Roblox's own camera binds I (zoom in), which
-- would otherwise mark the key as processed and swallow it.
local BAG_ACTION = "OnlineInventoryToggle"
local lastBagToggle = 0
-- Toggles the bag for a key press, from either path below (debounced, so one press toggles once). Returns whether it
-- acted; when it can't, says why in the output (a press that does nothing is otherwise impossible to diagnose).
local function bagPressed(input: InputObject?): boolean
	if os.clock() - lastBagToggle < 0.15 then
		return true -- the other path already handled this press
	end
	if not OnlineUi.InWorld() then
		warn("[InventoryUi] I ignored: not in the world (InWorld / InOnlineRun attribute not set)")
		return false
	end
	if not OnlineUi.KeysAllowed(input, false) then
		local box = UserInputService:GetFocusedTextBox()
		warn("[InventoryUi] I ignored: " .. (if box then "a text box has focus (" .. box:GetFullName() .. ")" else "the game menu or settings is open"))
		return false
	end
	lastBagToggle = os.clock()
	if not invWindow.Visible then
		local ok, err = pcall(refreshSheet)
		if not ok then
			warn("[InventoryUi] sheet refresh failed: " .. tostring(err))
		end
	end
	local ok, err = pcall(InventoryUi.ToggleInventory)
	if not ok then
		warn("[InventoryUi] bag toggle failed: " .. tostring(err))
		invWindow.Visible = not invWindow.Visible -- still show the window
	end
	return true
end

local function bagAction(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	return if bagPressed(input) then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
end
local function bindBag()
	ContextActionService:UnbindAction(BAG_ACTION)
	local ok, key = pcall(Keybinds.Get, Players.LocalPlayer, "Inventory")
	ContextActionService:BindActionAtPriority(BAG_ACTION, bagAction, false, Enum.ContextActionPriority.High.Value + 50,
		if ok and key then key else Enum.KeyCode.I)
end

function InventoryUi.Start()
	bindBag()
	Players.LocalPlayer:GetAttributeChangedSignal(Keybinds.AttributeName("Inventory")):Connect(bindBag)
	gui = OnlineUi.Gui("OnlineInventory", 34) -- over the main menu (30) and Trials (32), under the game menu (40)
	buildInventory()
	buildSheet()
	buildStash()
	buildConfirm()

	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Inventory" then
			refreshBag()
		elseif kind == "Character" or kind == "LevelUp" or kind == "XpGain" then
			if sheetWindow.Visible or invWindow.Visible then
				refreshSheet()
			end
			if kind == "Character" then
				goldLabel.Text = goldText()
			end
		elseif kind == "Stash" then
			if OnlineUi.InWorld() then
				openStash()
			end
		elseif kind == "InWorld" and data ~= true then
			closeAll()
		end
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
			shiftHeld = true
		end
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		if Keybinds.Pressed("Inventory", input.KeyCode) then
			-- backup for the bound action (bagAction): if something else took the key first, this still opens the bag
			task.defer(bagPressed, input)
			return
		end
		if not OnlineUi.InWorld() or not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		if Keybinds.Pressed("CharacterSheet", input.KeyCode) then
			InventoryUi.ToggleSheet()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
			shiftHeld = false
		end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
			return
		end
		local press, dragging = pressed, drag
		pressed = nil
		if dragging then
			local point = UserInputService:GetMouseLocation()
			local source = dragging.Cell
			endDrag()
			drop(source, point)
		elseif press then
			-- released on the cell it went down on: a click
			local point = UserInputService:GetMouseLocation()
			if cellUnder(point, { press.Cell }) then
				primary(press.Cell)
			end
		end
	end)
	RunService.RenderStepped:Connect(function()
		if not gui or not anyOpen() then
			return
		end
		local mouse = UserInputService:GetMouseLocation()
		if pressed and not drag and pressed.Cell.Item and (mouse - pressed.At).Magnitude > DRAG_THRESHOLD then
			startDrag(pressed.Cell)
		end
		if drag then
			drag.Ghost.Position = UDim2.fromOffset(mouse.X, mouse.Y)
		end
		if next(legendaryStrokes) then
			local rotation = (os.clock() * 120) % 360
			for gradient in legendaryStrokes do
				gradient.Rotation = rotation
			end
		end
	end)
end

return InventoryUi
