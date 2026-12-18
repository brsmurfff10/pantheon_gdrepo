-- Pantheon Online Forge window (roblox/ONLINE.md "Section 3: loot that makes you shout"): the Forgemaster's screen.
-- Opened by OnlineEvent "OpenScreen" { Screen = "Craft" } (her dialog choice, NpcService). Four tabs:
--  * REFORGE  pick an item (equipped first, then the bag) and one of its affixes, pay, and that affix rerolls (a fresh
--             stat of the same kind). The first reroll binds the item to that affix; each reroll costs more.
--  * TEMPER   raise an item's level toward your own (Crafting.UPGRADE_STEP levels a time; flat stats rescale).
--  * CRAFT    pick a slot and a recipe (Rare / Legendary / Set piece) and forge a new item into the bag.
--  * WARDROBE pick an equipment slot, then any base you've ever looted that fits it: that slot's look (a style
--             record: gear has no mesh of its own yet, see CraftService). "Default" clears it.
-- Data: OnlineEvent "Forge" { Shards, Wardrobe, Transmog } (cached here), "ForgeResult" { Kind, Item, Old?,
-- AffixIndex? } (the reveal), OnlineClient "Inventory" / "Character". Actions: GetForge, ForgeReroll(where, ref,
-- affixIndex, guid), ForgeUpgrade(where, ref, guid), ForgeCraft(recipe, slot), Transmog(slot, baseId | false).
--   CraftUi.Start(), CraftUi.Open(), CraftUi.Close(), CraftUi.IsOpen()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))

local OnlineShared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online")
local Crafting = require(OnlineShared:WaitForChild("Crafting"))
local ItemBases = require(OnlineShared:WaitForChild("ItemBases"))

local CraftUi = {}

local _player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local EMBER = Color3.fromRGB(255, 138, 30)
local WINDOW = Vector2.new(780, 560)
local CELL = 58
local TABS = { "Reforge", "Temper", "Craft", "Wardrobe" }
local TAB_LABELS = { Reforge = "REFORGE", Temper = "TEMPER", Craft = "CRAFT", Wardrobe = "WARDROBE" }

local gui: ScreenGui
local window: Frame
local shardLabel: TextLabel
local tabButtons: { [string]: TextButton } = {}
local pages: { [string]: Frame } = {}
local tab = "Reforge"
local forge: any = { Shards = {}, Wardrobe = {}, Transmog = {} }
local selected: { Where: string, Ref: any, Guid: string }? = nil
local selectedAffix: number? = nil
local craftSlot = "Weapon"
local wardrobeSlot = "Weapon"
local flash: { Guid: string, AffixIndex: number?, Until: number }? = nil
local built = false

----------------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------------

local function inventory(): any
	local inv = OnlineClient.Get("Inventory")
	return if type(inv) == "table" then inv else {}
end

local function gold(): number
	return tonumber(inventory().Gold) or 0
end

local function heroLevel(): number
	local character = OnlineClient.Get("Character")
	return if type(character) == "table" and tonumber(character.Level) then tonumber(character.Level) :: number else 1
end

local function shards(): { [string]: number }
	return if type(forge.Shards) == "table" then forge.Shards else {}
end

-- Equipped items first (in paperdoll order), then the bag: { { Where, Ref, Item } }.
local function itemList(): { { Where: string, Ref: any, Item: any } }
	local out = {}
	local inv = inventory()
	local equipment = type(inv.Equipment) == "table" and inv.Equipment or {}
	for _, slot in OnlineUi.EquipSlots do
		local item = equipment[slot]
		if type(item) == "table" then
			table.insert(out, { Where = "Equip", Ref = slot, Item = item })
		end
	end
	local bag = type(inv.Bag) == "table" and inv.Bag or {}
	for index = 1, tonumber(inv.BagSize) or #bag do
		local item = bag[index]
		if type(item) == "table" then
			table.insert(out, { Where = "Bag", Ref = index, Item = item })
		end
	end
	return out
end

local function selectedItem(): any?
	if not selected then
		return nil
	end
	for _, entry in itemList() do
		if entry.Item.Guid == selected.Guid then
			selected.Where, selected.Ref = entry.Where, entry.Ref -- it may have moved (equip / sort)
			return entry.Item
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Widgets
----------------------------------------------------------------------------------------------------

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function scroller(parent: Instance, props: { [string]: any }): ScrollingFrame
	props.BackgroundTransparency = props.BackgroundTransparency or 1
	props.BorderSizePixel = 0
	props.ScrollBarThickness = 4
	props.ScrollBarImageColor3 = OnlineUi.GoldDeep
	props.CanvasSize = UDim2.new()
	props.AutomaticCanvasSize = Enum.AutomaticSize.Y
	props.ScrollingDirection = Enum.ScrollingDirection.Y
	props.Parent = parent
	return UiKit.Create("ScrollingFrame", props)
end

local function itemCell(parent: Instance, order: number, item: any, picked: boolean, onClick: () -> (), hint: string?): TextButton
	local color = OnlineUi.RarityColor(item.Rarity)
	local button = UiKit.Create("TextButton", {
		LayoutOrder = order,
		Size = UDim2.fromOffset(CELL, CELL),
		BackgroundColor3 = if picked then color:Lerp(OnlineUi.Cell, 0.7) else OnlineUi.Cell,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(color, if picked then 3 else 1.5)
	stroke.Transparency = if OnlineUi.RarityRank(item.Rarity) >= 3 or picked then 0 else 0.45
	stroke.Parent = button
	local image, glyph = OnlineUi.ItemIcon(item)
	if image then
		UiKit.Create("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.74, 0.74),
			BackgroundTransparency = 1,
			Image = image,
			Parent = button,
		})
	else
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = glyph, TextSize = 26, Font = Enum.Font.GothamBlack, TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.25), Parent = button })
	end
	UiKit.Label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -3, 1, -1),
		Size = UDim2.fromOffset(28, 12),
		Text = tostring(item.ItemLevel or ""),
		TextSize = 10,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = button,
	})
	button.MouseEnter:Connect(function()
		ItemTooltip.Show(item, button, nil, hint)
	end)
	button.MouseLeave:Connect(function()
		if ItemTooltip.IsShowing(item) then
			ItemTooltip.Hide()
		end
	end)
	button.Activated:Connect(function()
		OnlineUi.Sound("ui_click")
		onClick()
	end)
	return button
end

local function text(parent: Instance, order: number, value: string, size: number?, color: Color3?, font: Enum.Font?): TextLabel
	return UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = value,
		RichText = true,
		TextWrapped = true,
		TextSize = size or 14,
		TextColor3 = color or Theme.Text,
		Font = font or Enum.Font.GothamMedium,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	})
end

local function costLine(parent: Instance, order: number, cost: any)
	local affordable = Crafting.CanAfford(cost, gold(), shards())
	text(parent, order, "Cost: " .. OnlineUi.EscapeRich(Crafting.CostText(cost)), 13, if affordable then GOLD else Theme.Bad, Enum.Font.GothamBold)
end

local function actionButton(parent: Instance, order: number, label: string, enabled: boolean, onClick: () -> ()): TextButton
	local button = OnlineUi.Button({
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 40),
		Text = label,
		TextSize = 16,
		Parent = parent,
	}, true, function()
		if enabled then
			onClick()
		else
			OnlineUi.Sound("ui_click")
		end
	end)
	OnlineUi.SetEnabled(button, enabled, EMBER)
	return button
end

local function column(parent: Instance, props: { [string]: any }, padding: number?): Frame
	props.BackgroundTransparency = props.BackgroundTransparency or 1
	props.Parent = parent
	return UiKit.Create("Frame", props, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, padding or 8) }),
	})
end

----------------------------------------------------------------------------------------------------
-- Pages
----------------------------------------------------------------------------------------------------

-- Left: the item picker (equipped + bag); right: `detail(item, entry)` fills the panel.
local function itemPage(page: Frame, detail: (Frame, any) -> (), hintFor: (any) -> string)
	clear(page)
	local left = scroller(page, {
		Size = UDim2.new(0, 4 * (CELL + 8) + 8, 1, 0),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.4,
	})
	UiKit.Create("UIGridLayout", {
		CellSize = UDim2.fromOffset(CELL, CELL),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = left,
	})
	UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), Parent = left })
	local list = itemList()
	if selected and not selectedItem() then
		selected, selectedAffix = nil, nil
	end
	for i, entry in list do
		local picked = selected ~= nil and selected.Guid == entry.Item.Guid
		itemCell(left, i, entry.Item, picked, function()
			if not (selected and selected.Guid == entry.Item.Guid) then
				selectedAffix = nil
			end
			selected = { Where = entry.Where, Ref = entry.Ref, Guid = entry.Item.Guid }
			CraftUi.Refresh()
		end, hintFor(entry.Item))
	end
	local right = column(page, {
		Position = UDim2.new(0, 4 * (CELL + 8) + 24, 0, 0),
		Size = UDim2.new(1, -(4 * (CELL + 8) + 24), 1, 0),
	})
	local item = selectedItem()
	if not item then
		text(right, 1, if #list == 0 then "Your bag is empty. Bring me something to work on." else "Pick an item on the left.", 15, Theme.Subtext)
		return
	end
	local color = OnlineUi.RarityColor(item.Rarity)
	text(right, 1, OnlineUi.EscapeRich(OnlineUi.ItemName(item)), 20, color, Enum.Font.GothamBlack)
	text(right, 2, string.format("%s %s  ·  Item Level %s%s", item.Rarity or "", OnlineUi.SlotLabel(item.Slot), tostring(item.ItemLevel or "?"),
		if selected and selected.Where == "Equip" then "  ·  EQUIPPED" else ""), 12, Theme.Subtext, Enum.Font.GothamBold)
	detail(right, item)
end

local function refreshReforge()
	itemPage(pages.Reforge, function(right: Frame, item: any)
		local affixes = type(item.Affixes) == "table" and item.Affixes or {}
		if #affixes == 0 then
			text(right, 3, "Common items have no affixes to reforge. Temper it, salvage it, or find better.", 14, Theme.Subtext)
			return
		end
		local locked = tonumber(item.RerollIndex)
		if locked and selectedAffix == nil then
			selectedAffix = locked
		end
		text(right, 3, if locked then "Bound: only the affix you reforged before can change again." else "Pick ONE affix: the others are locked in place.", 12, if locked then EMBER else Theme.Subtext)
		for i, affix in affixes do
			local isLocked = locked ~= nil and locked ~= i
			local picked = selectedAffix == i
			local fresh = flash and flash.Guid == item.Guid and flash.AffixIndex == i and os.clock() < flash.Until
			local row = UiKit.Create("TextButton", {
				LayoutOrder = 10 + i,
				Size = UDim2.new(1, 0, 0, 32),
				BackgroundColor3 = if picked then EMBER:Lerp(OnlineUi.Cell, 0.75) else OnlineUi.Cell,
				AutoButtonColor = false,
				Text = "",
				Parent = right,
			}, { UiKit.Corner(6) })
			local stroke = UiKit.Stroke(if fresh then GOLD elseif picked then EMBER else Theme.PanelStroke, if picked or fresh then 2 else 1)
			stroke.Parent = row
			UiKit.Label({
				Position = UDim2.fromOffset(10, 0),
				Size = UDim2.new(1, -40, 1, 0),
				Text = (if isLocked then "▣ " else "◆ ") .. OnlineUi.EscapeRich(OnlineUi.DescribeAffix(affix.Id, affix.Value)) .. string.format('  <font color="#8C8CA8">T%d</font>', tonumber(affix.Tier) or 0),
				RichText = true,
				TextSize = 13,
				Font = Enum.Font.GothamMedium,
				TextColor3 = if isLocked then Theme.Subtext else Color3.fromRGB(160, 180, 255),
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = row,
			})
			row.Activated:Connect(function()
				if isLocked then
					OnlineUi.Sound("ui_click")
					return
				end
				selectedAffix = i
				CraftUi.Refresh()
			end)
		end
		local cost = Crafting.RerollCost(item)
		if not cost then
			text(right, 40, "This item can't be reforged.", 13, Theme.Subtext)
			return
		end
		costLine(right, 40, cost)
		if tonumber(item.Rerolls) then
			text(right, 41, `Reforged {item.Rerolls} time(s): each reforge costs more.`, 11, Theme.Subtext)
		end
		local ok = selectedAffix ~= nil and Crafting.CanReroll(item, selectedAffix) and Crafting.CanAfford(cost, gold(), shards())
		actionButton(right, 50, "REFORGE", ok, function()
			if selected and selectedAffix then
				OnlineClient.Send("ForgeReroll", selected.Where, selected.Ref, selectedAffix, selected.Guid)
				OnlineUi.Sound("ui_purchase")
			end
		end)
	end, function(item)
		return if tonumber(item.RerollIndex) then "Bound to one affix" else "Click: reforge an affix"
	end)
end

local function refreshTemper()
	itemPage(pages.Temper, function(right: Frame, item: any)
		local level = heroLevel()
		local target = Crafting.UpgradeTarget(item, level)
		if not target then
			text(right, 3, `Already at your level ({level}). Level up, then come back.`, 14, Theme.Subtext)
			return
		end
		text(right, 3, string.format('Item Level <b>%s</b>  ▶  <font color="%s"><b>%d</b></font>', tostring(item.ItemLevel), OnlineUi.Hex(GOLD), target), 16, Theme.Text, Enum.Font.GothamBold)
		text(right, 4, "Armour and health affixes grow with the new level; a later reforge can reach the higher tiers it allows.", 12, Theme.Subtext)
		local cost = Crafting.UpgradeCost(item, level)
		if cost then
			costLine(right, 10, cost)
		end
		actionButton(right, 20, "TEMPER", cost ~= nil and Crafting.CanAfford(cost, gold(), shards()), function()
			if selected then
				OnlineClient.Send("ForgeUpgrade", selected.Where, selected.Ref, selected.Guid)
				OnlineUi.Sound("ui_purchase")
			end
		end)
	end, function()
		return "Click: temper to your level"
	end)
end

local function refreshCraft()
	local page = pages.Craft
	clear(page)
	local slots = column(page, { Size = UDim2.new(0, 170, 1, 0) }, 4)
	text(slots, 0, "SLOT", 11, Theme.Subtext, Enum.Font.GothamBlack)
	for i, slot in ItemBases.Slots do
		local picked = slot == craftSlot
		local button = OnlineUi.Button({
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 30),
			Text = OnlineUi.SlotGlyph(slot) .. "  " .. OnlineUi.SlotLabel(slot),
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, picked, function()
			craftSlot = slot
			CraftUi.Refresh()
		end)
		button.Parent = slots
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), Parent = button })
	end
	local right = column(page, { Position = UDim2.fromOffset(190, 0), Size = UDim2.new(1, -190, 1, 0) }, 10)
	local level = heroLevel()
	for i, recipeId in Crafting.RecipeOrder do
		local recipe = Crafting.Recipes[recipeId]
		local card = column(right, {
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = OnlineUi.Cell,
			BackgroundTransparency = 0.1,
		}, 4)
		UiKit.Corner(8).Parent = card
		local stroke = UiKit.Stroke(OnlineUi.RarityColor(recipe.Rarity), 1.5)
		stroke.Parent = card
		UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), Parent = card })
		text(card, 1, `{recipe.Name}: {OnlineUi.SlotLabel(craftSlot)}`, 15, OnlineUi.RarityColor(recipe.Rarity), Enum.Font.GothamBlack)
		text(card, 2, recipe.Text, 12, Theme.Subtext)
		local cost = Crafting.RecipeCost(recipeId, level)
		costLine(card, 3, cost)
		local button = actionButton(card, 4, "FORGE", Crafting.CanAfford(cost, gold(), shards()), function()
			OnlineClient.Send("ForgeCraft", recipeId, craftSlot)
			OnlineUi.Sound("ui_purchase")
		end)
		button.Size = UDim2.new(1, 0, 0, 34)
	end
end

local function refreshWardrobe()
	local page = pages.Wardrobe
	clear(page)
	local transmog = type(forge.Transmog) == "table" and forge.Transmog or {}
	local slots = column(page, { Size = UDim2.new(0, 190, 1, 0) }, 4)
	text(slots, 0, "SLOT  ·  LOOK", 11, Theme.Subtext, Enum.Font.GothamBlack)
	for i, slot in OnlineUi.EquipSlots do
		local look = transmog[slot]
		local base = look and ItemBases.Get(look)
		local button = OnlineUi.Button({
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 34),
			Text = string.format("%s  %s\n%s", OnlineUi.SlotGlyph(slot), OnlineUi.SlotLabel(slot), if base then base.Name else "Default"),
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
		}, slot == wardrobeSlot, function()
			wardrobeSlot = slot
			CraftUi.Refresh()
		end)
		button.Parent = slots
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), Parent = button })
	end
	local right = column(page, { Position = UDim2.fromOffset(210, 0), Size = UDim2.new(1, -210, 1, 0) }, 8)
	text(right, 1, `{OnlineUi.SlotLabel(wardrobeSlot)}: every look you've looted that fits. Looks are cosmetic and change no stats.`, 12, Theme.Subtext)
	local grid = scroller(right, { LayoutOrder = 2, Size = UDim2.new(1, 0, 1, -40) })
	UiKit.Create("UIGridLayout", { CellSize = UDim2.fromOffset(150, 40), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
	local current = transmog[wardrobeSlot]
	local function option(order: number, label: string, baseId: string?)
		local picked = current == baseId
		local button = OnlineUi.Button({ LayoutOrder = order, Text = label, TextSize = 12, TextWrapped = true }, picked, function()
			OnlineClient.Send("Transmog", wardrobeSlot, baseId or false)
			OnlineUi.Sound("ui_click")
		end)
		button.Parent = grid
	end
	option(0, "Default", nil)
	local owned = type(forge.Wardrobe) == "table" and forge.Wardrobe or {}
	local fits = {}
	for _, baseId in owned do
		local base = ItemBases.Get(baseId)
		if base and table.find(ItemBases.EquipSlotsFor(base.Slot), wardrobeSlot) then
			table.insert(fits, base)
		end
	end
	table.sort(fits, function(a, b)
		return if a.Level ~= b.Level then a.Level < b.Level else a.Name < b.Name
	end)
	for i, base in fits do
		option(i, `{base.Name} ({base.Culture})`, base.Id)
	end
	if #fits == 0 then
		text(right, 3, "No looks for this slot yet: loot one to unlock it.", 13, Theme.Subtext)
	end
end

function CraftUi.Refresh()
	if not built or not window.Visible then
		return
	end
	local s = shards()
	local parts = { string.format('<font color="%s">● %s gold</font>', OnlineUi.Hex(GOLD), OnlineUi.Commas(gold())) }
	for _, id in Crafting.ShardOrder do
		local def = Crafting.Shards[id]
		table.insert(parts, string.format('<font color="%s">%s %s %d</font>', OnlineUi.Hex(def.Color), def.Glyph, def.Name, tonumber(s[id]) or 0))
	end
	shardLabel.Text = table.concat(parts, "     ")
	ItemTooltip.Hide() -- the page is rebuilt: a hovered cell is about to go away
	for name, button in tabButtons do
		OnlineUi.SetEnabled(button, name == tab, GOLD)
	end
	for name, page in pages do
		page.Visible = name == tab
	end
	if tab == "Reforge" then
		refreshReforge()
	elseif tab == "Temper" then
		refreshTemper()
	elseif tab == "Craft" then
		refreshCraft()
	else
		refreshWardrobe()
	end
end

----------------------------------------------------------------------------------------------------
-- Build, open, close
----------------------------------------------------------------------------------------------------

local function build()
	if built then
		return
	end
	built = true
	gui = OnlineUi.Gui("OnlineCraft", 30)
	window = OnlineUi.Window({
		Name = "Forge",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "THE FORGE")
	OnlineUi.CloseButton(window, function()
		CraftUi.Close()
	end)
	shardLabel = UiKit.Label({
		Position = UDim2.fromOffset(20, 52),
		Size = UDim2.new(1, -40, 0, 18),
		RichText = true,
		Text = "",
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	local tabBar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 80),
		Size = UDim2.new(1, -40, 0, 32),
		BackgroundTransparency = 1,
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	for i, name in TABS do
		local button = OnlineUi.Button({ LayoutOrder = i, Size = UDim2.fromOffset(130, 32), Text = TAB_LABELS[name], TextSize = 14 }, name == tab, function()
			tab = name
			OnlineUi.Sound("ui_click")
			CraftUi.Refresh()
		end)
		button.Parent = tabBar
		tabButtons[name] = button
		pages[name] = UiKit.Create("Frame", {
			Name = name,
			Position = UDim2.fromOffset(20, 126),
			Size = UDim2.new(1, -40, 1, -146),
			BackgroundTransparency = 1,
			Visible = name == tab,
			Parent = window,
		})
	end
end

-- The reveal: a short golden banner over the window with the new item's name (never over the world: the window is
-- already modal here, and it fades by itself).
local function reveal(data: any)
	if not built or not window.Visible or type(data) ~= "table" or type(data.Item) ~= "table" then
		return
	end
	local item = data.Item
	local color = OnlineUi.RarityColor(item.Rarity)
	local verb = if data.Kind == "Reroll" then "REFORGED" elseif data.Kind == "Upgrade" then "TEMPERED" else "FORGED"
	local banner = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(520, 34),
		Text = `{verb}: {OnlineUi.ItemName(item)}`,
		TextSize = 20,
		Font = Enum.Font.GothamBlack,
		TextColor3 = color,
		TextStrokeColor3 = OnlineUi.Ink,
		TextStrokeTransparency = 0.3,
		ZIndex = 20,
		Parent = window,
	})
	TweenService:Create(banner, TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.9), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	task.delay(2.6, function()
		banner:Destroy()
	end)
	OnlineUi.Sound(if OnlineUi.RarityRank(item.Rarity) >= 4 then "reward_spawn" else "boon_pickup")
	if data.Kind == "Craft" then
		selected = nil
	else
		selected = selected and { Where = selected.Where, Ref = selected.Ref, Guid = item.Guid }
		flash = { Guid = item.Guid, AffixIndex = data.AffixIndex, Until = os.clock() + 2.5 }
	end
end

function CraftUi.Open()
	build()
	if not OnlineUi.InWorld() then
		return
	end
	window.Visible = true
	OnlineClient.Send("GetForge")
	CraftUi.Refresh()
end

function CraftUi.Close()
	if built and window.Visible then
		window.Visible = false
		ItemTooltip.Hide()
	end
end

function CraftUi.IsOpen(): boolean
	return built and window.Visible
end

function CraftUi.Start()
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Forge" then
			if type(data) == "table" then
				forge = data
				CraftUi.Refresh()
			end
		elseif kind == "ForgeResult" then
			reveal(data)
			CraftUi.Refresh()
		elseif kind == "OpenScreen" then
			if type(data) == "table" and data.Screen == "Craft" then
				CraftUi.Open()
			end
		elseif kind == "Inventory" or kind == "Character" then
			CraftUi.Refresh()
		elseif kind == "InWorld" then
			if data ~= true then
				CraftUi.Close()
			end
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if CraftUi.IsOpen() and input.KeyCode == Enum.KeyCode.Escape and not gameProcessed then
			CraftUi.Close()
		end
	end)
end

return CraftUi
