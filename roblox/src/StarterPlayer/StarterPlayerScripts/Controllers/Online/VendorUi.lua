-- Pantheon Online shop (builder E1): the Merchant's window, left of the inventory (which opens beside it).
--  * BUY: the rotating stock (cells with rarity borders, item level, price; sold-out cells dimmed), a countdown to the
--    next stock; hover = ItemTooltip with the equipped item to compare; click = buy (when affordable).
--  * BUYBACK: the last items sold this session, for what they sold for.
--  * SUPPLIES: healing potions (Shared/Online/Vendors.Supplies), unlimited; click buys 1, Shift-click 5
--    (OnlineAction VendorBuySupply(id, count)).
--  * GAMBLE: pick a slot, pay the seal, get a random item of that slot (never Common); the result pops up.
--  * SELL: drag a bag item onto this window (or the sell bar), or right-click it in the bag while the shop is open
--    (Legendary and better ask first). Uses InventoryUi.DropHandlers / ContextHandlers / HintSuffix.
-- OnlineEvent "Vendor" { VendorId, Name, NpcId, Stock, Buyback, GambleCost, GambleSlots, RefreshIn, Gold, Gambled? }
-- opens / refreshes it; { Close = true } closes it. OnlineAction VendorBuy(index, guid), VendorSell(bagIndex),
-- VendorBuyback(index, guid), Gamble(slot), VendorClose().
--   VendorUi.Start(), VendorUi.IsOpen(), VendorUi.Close()

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))
local StationWindows = require(script.Parent:WaitForChild("StationWindows"))

local VendorUi = {}

local _player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local WINDOW = Vector2.new(470, 640)
local CELL = 88
local GAP = 12
local CONFIRM_RANK = 4 -- Legendary and better ask before they're sold

local gui: ScreenGui
local window: Frame
local titleLabel: TextLabel
local goldLabel: TextLabel
local timerLabel: TextLabel
local pages: { [string]: Frame } = {}
local tabButtons: { [string]: TextButton } = {}
local sellBar: Frame
local sellText: TextLabel
local reveal: Frame
local revealName: TextLabel
local revealKicker: TextLabel
local tab = "Buy"
local data: any = nil
local refreshAt = 0
local confirm: { Index: number, Guid: string, At: number }? = nil
local hooked = false
local inventoryUi: any = nil
local profState: any = nil -- the latest "Professions" payload (potion counts in the Supplies tab)

local function getInventoryUi(): any
	if inventoryUi == nil then
		local module = script.Parent:FindFirstChild("InventoryUi")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		inventoryUi = if ok and type(result) == "table" then result else false
	end
	return inventoryUi or nil
end

----------------------------------------------------------------------------------------------------
-- Data helpers
----------------------------------------------------------------------------------------------------

local function gold(): number
	local inv = OnlineClient.Get("Inventory")
	if type(inv) == "table" and tonumber(inv.Gold) then
		return tonumber(inv.Gold) :: number
	end
	return if data and tonumber(data.Gold) then tonumber(data.Gold) :: number else 0
end

local function equipped(slot: string): any
	local inv = OnlineClient.Get("Inventory")
	local equipment = type(inv) == "table" and inv.Equipment
	local item = type(equipment) == "table" and equipment[slot]
	return if type(item) == "table" then item else nil
end

local function compareFor(item: any): any
	local slots = OnlineUi.SlotsFor(item and item.Slot)
	for _, slot in slots do
		if not equipped(slot) then
			return nil
		end
	end
	return slots[1] and equipped(slots[1]) or nil
end

local function bagItem(index: any): any
	local inv = OnlineClient.Get("Inventory")
	local bag = type(inv) == "table" and inv.Bag
	if type(bag) ~= "table" then
		return nil
	end
	local item = bag[index] or bag[tostring(index)]
	return if type(item) == "table" then item else nil
end

local function sellValue(item: any): number
	local vendors = OnlineUi.SharedModule("Vendors")
	if vendors and type(vendors.SellValue) == "function" then
		local ok, value = pcall(vendors.SellValue, item)
		if ok and tonumber(value) then
			return value
		end
	end
	return 1
end

----------------------------------------------------------------------------------------------------
-- Cells
----------------------------------------------------------------------------------------------------

type Cell = { Button: TextButton, Stroke: UIStroke, Glyph: TextLabel, Icon: ImageLabel, Level: TextLabel, Price: TextLabel, Sold: TextLabel }

local function makeCell(parent: Instance, order: number): Cell
	local button = UiKit.Create("TextButton", {
		LayoutOrder = order,
		Size = UDim2.fromOffset(CELL, CELL + 22),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	})
	local square = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(CELL, CELL),
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.05,
		Parent = button,
	}, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(Theme.PanelStroke, 1.5)
	stroke.Parent = square
	local icon = UiKit.Create("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.74, 0.74),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = square,
	})
	local glyph = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 38,
		Text = "",
		Parent = square,
	})
	local level = UiKit.Label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -4, 1, -2),
		Size = UDim2.fromOffset(30, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "",
		Parent = square,
	})
	local sold = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = Theme.Subtext,
		Text = "SOLD",
		Rotation = -12,
		Visible = false,
		Parent = square,
	})
	local price = UiKit.Label({
		Position = UDim2.fromOffset(0, CELL + 3),
		Size = UDim2.fromOffset(CELL, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = GOLD,
		Text = "",
		Parent = button,
	})
	return { Button = button, Stroke = stroke, Glyph = glyph, Icon = icon, Level = level, Price = price, Sold = sold }
end

local function fillCell(cell: Cell, item: any?, price: number?)
	if item then
		local color = OnlineUi.RarityColor(item.Rarity)
		cell.Stroke.Color = color
		cell.Stroke.Thickness = if OnlineUi.RarityRank(item.Rarity) >= 4 then 2.5 else 1.5
		cell.Stroke.Transparency = 0
		local image, glyph = OnlineUi.ItemIcon(item)
		cell.Icon.Visible = image ~= nil
		cell.Icon.Image = image or ""
		cell.Glyph.Text = if image then "" else glyph
		cell.Glyph.TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.25)
		cell.Level.Text = tostring(item.ItemLevel or "")
		cell.Sold.Visible = false
		if price then
			local affordable = gold() >= price
			cell.Price.Text = "● " .. OnlineUi.Commas(price)
			cell.Price.TextColor3 = if affordable then GOLD else Theme.Bad
		else
			cell.Price.Text = ""
		end
	else
		cell.Stroke.Color = Theme.PanelStroke
		cell.Stroke.Thickness = 1
		cell.Stroke.Transparency = 0.5
		cell.Icon.Visible = false
		cell.Glyph.Text = ""
		cell.Level.Text = ""
		cell.Sold.Visible = true
		cell.Price.Text = ""
	end
end

----------------------------------------------------------------------------------------------------
-- Pages
----------------------------------------------------------------------------------------------------

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function grid(page: Frame): Frame
	local holder = page:FindFirstChild("Grid") :: Frame?
	if holder then
		clear(holder)
		return holder
	end
	local frame = UiKit.Create("Frame", {
		Name = "Grid",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = page,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CELL, CELL + 22),
			CellPadding = UDim2.fromOffset(GAP, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
		}),
	})
	return frame
end

local function refreshBuy()
	local holder = grid(pages.Buy)
	local stock = if data and type(data.Stock) == "table" then data.Stock else {}
	for i, offer in stock do
		local cell = makeCell(holder, i)
		local item = type(offer) == "table" and offer.Item or nil
		local price = type(offer) == "table" and tonumber(offer.Price) or nil
		fillCell(cell, item, price)
		if item then
			cell.Button.MouseEnter:Connect(function()
				local hint = if price and gold() >= price then `Click: buy for {OnlineUi.Commas(price)} gold` else "Not enough gold"
				ItemTooltip.Show(item, cell.Button, compareFor(item), hint)
			end)
			cell.Button.MouseLeave:Connect(function()
				if ItemTooltip.IsShowing(item) then
					ItemTooltip.Hide()
				end
			end)
			cell.Button.Activated:Connect(function()
				if price and gold() < price then
					OnlineUi.Sound("ui_click")
					cell.Price.TextColor3 = Theme.Bad
					return
				end
				OnlineClient.Send("VendorBuy", i, item.Guid)
				OnlineUi.Sound("ui_purchase")
				ItemTooltip.Hide()
			end)
		end
	end
end

local function refreshBuyback()
	local holder = grid(pages.Buyback)
	local list = if data and type(data.Buyback) == "table" then data.Buyback else {}
	if #list == 0 then
		UiKit.Label({
			LayoutOrder = 1,
			Size = UDim2.fromOffset(CELL * 4, CELL),
			Text = "Nothing sold yet.",
			Font = Enum.Font.GothamMedium,
			TextSize = 15,
			TextColor3 = Theme.Subtext,
			Parent = holder,
		})
		return
	end
	for i, offer in list do
		local cell = makeCell(holder, i)
		local item = offer.Item
		local price = tonumber(offer.Price)
		fillCell(cell, item, price)
		cell.Button.MouseEnter:Connect(function()
			ItemTooltip.Show(item, cell.Button, compareFor(item), `Click: buy back for {OnlineUi.Commas(price or 0)} gold`)
		end)
		cell.Button.MouseLeave:Connect(function()
			if ItemTooltip.IsShowing(item) then
				ItemTooltip.Hide()
			end
		end)
		cell.Button.Activated:Connect(function()
			if price and gold() < price then
				return
			end
			OnlineClient.Send("VendorBuyback", i, item.Guid)
			OnlineUi.Sound("ui_purchase")
			ItemTooltip.Hide()
		end)
	end
end

local function refreshGamble()
	local holder = grid(pages.Gamble)
	local slots = if data and type(data.GambleSlots) == "table" then data.GambleSlots else {}
	local cost = data and tonumber(data.GambleCost) or 0
	for i, slot in slots do
		local cell = makeCell(holder, i)
		cell.Stroke.Color = OnlineUi.GoldDeep
		cell.Stroke.Transparency = 0
		cell.Glyph.Text = OnlineUi.SlotGlyph(slot)
		cell.Glyph.TextColor3 = Color3.fromRGB(230, 214, 180)
		cell.Level.Text = string.upper(OnlineUi.SlotLabel(slot))
		cell.Level.Size = UDim2.fromOffset(CELL - 8, 14)
		local affordable = gold() >= cost
		cell.Price.Text = "● " .. OnlineUi.Commas(cost)
		cell.Price.TextColor3 = if affordable then GOLD else Theme.Bad
		cell.Button.Activated:Connect(function()
			if gold() < cost then
				return
			end
			OnlineClient.Send("Gamble", slot)
			OnlineUi.Sound("ui_purchase")
		end)
	end
end

-- Supplies: healing potions, unlimited. Click buys one, Shift-click five.
local function refreshSupplies()
	local holder = grid(pages.Supplies)
	local list = if data and type(data.Supplies) == "table" then data.Supplies else {}
	local okProf, Professions = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Professions"))
	end)
	local prof = OnlineClient.Get("Professions") or profState
	for i, offer in list do
		local def = if okProf then Professions.Consumable(offer.Id) else nil
		local price = tonumber(offer.Price) or 0
		local cell = makeCell(holder, i)
		cell.Stroke.Color = if def then def.Color else OnlineUi.GoldDeep
		cell.Stroke.Transparency = 0
		cell.Glyph.Text = if def then def.Glyph else "✚"
		cell.Glyph.TextColor3 = if def then def.Color else Color3.fromRGB(255, 90, 90)
		local have = if type(prof) == "table" and type(prof.Bag) == "table" then tonumber(prof.Bag[offer.Id]) or 0 else 0
		cell.Level.Text = `x{have}`
		cell.Price.Text = "● " .. OnlineUi.Commas(price)
		cell.Price.TextColor3 = if gold() >= price then GOLD else Theme.Bad
		local name = if def then def.Name else offer.Id
		cell.Button.MouseEnter:Connect(function()
			sellText.Text = `<font color="#{(if def then def.Color else GOLD):ToHex()}">{name}</font>: {if def then def.Text else ""} Click: buy 1, Shift-click: buy 5.`
		end)
		cell.Button.Activated:Connect(function()
			local n = if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift) then 5 else 1
			if gold() < price * n then
				OnlineUi.Sound("ui_click")
				cell.Price.TextColor3 = Theme.Bad
				return
			end
			OnlineClient.Send("VendorBuySupply", offer.Id, n)
			OnlineUi.Sound("ui_purchase")
		end)
	end
end

local function refreshAll()
	if not data then
		return
	end
	titleLabel.Text = string.upper(tostring(data.Name or "MERCHANT"))
	goldLabel.Text = "● " .. OnlineUi.Commas(gold())
	tabButtons.Gamble.Visible = type(data.GambleSlots) == "table"
	refreshBuy()
	refreshBuyback()
	refreshGamble()
	refreshSupplies()
end

local function setTab(name: string)
	tab = name
	for key, page in pages do
		page.Visible = key == name
	end
	for key, button in tabButtons do
		local on = key == name
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then OnlineUi.Ink else Theme.Subtext
	end
	ItemTooltip.Hide()
end

----------------------------------------------------------------------------------------------------
-- Selling (InventoryUi hooks)
----------------------------------------------------------------------------------------------------

local function inside(frame: GuiObject, point: Vector2): boolean
	-- both ScreenGuis ignore the GUI inset, so AbsolutePosition and the mouse location share one space
	local p, s = frame.AbsolutePosition, frame.AbsoluteSize
	return point.X >= p.X and point.Y >= p.Y and point.X <= p.X + s.X and point.Y <= p.Y + s.Y
end

local function sell(index: any, item: any)
	if OnlineUi.RarityRank(item.Rarity) >= CONFIRM_RANK then
		local now = os.clock()
		if confirm and confirm.Index == index and confirm.Guid == item.Guid and now - confirm.At < 4 then
			confirm = nil
		else
			confirm = { Index = index, Guid = item.Guid, At = now }
			sellText.Text = `Sell <font color="{OnlineUi.Hex(OnlineUi.RarityColor(item.Rarity))}">{OnlineUi.EscapeRich(OnlineUi.ItemName(item))}</font> for {OnlineUi.Commas(sellValue(item))} gold? Do it again to confirm.`
			return
		end
	end
	OnlineClient.Send("VendorSell", index)
	OnlineUi.Sound("obol_pickup")
	sellText.Text = `Sold <font color="{OnlineUi.Hex(OnlineUi.RarityColor(item.Rarity))}">{OnlineUi.EscapeRich(OnlineUi.ItemName(item))}</font> for {OnlineUi.Commas(sellValue(item))} gold.`
end

local function onDrop(kind: string, key: any, item: any, point: Vector2?): boolean
	if not window.Visible or kind ~= "Bag" or not point then
		return false
	end
	if inside(window, point) then
		sell(key, item)
		return true
	end
	return false
end

local function onContext(kind: string, key: any, item: any): boolean
	if not window.Visible or kind ~= "Bag" then
		return false
	end
	local current = bagItem(key)
	if not current or current.Guid ~= item.Guid then
		return false
	end
	sell(key, item)
	return true
end

local function hook(on: boolean)
	local inv = getInventoryUi()
	if not inv or on == hooked then
		return
	end
	hooked = on
	if type(inv.DropHandlers) == "table" then
		local at = table.find(inv.DropHandlers, onDrop)
		if on and not at then
			table.insert(inv.DropHandlers, onDrop)
		elseif not on and at then
			table.remove(inv.DropHandlers, at)
		end
	end
	if type(inv.ContextHandlers) == "table" then
		local at = table.find(inv.ContextHandlers, onContext)
		if on and not at then
			table.insert(inv.ContextHandlers, onContext)
		elseif not on and at then
			table.remove(inv.ContextHandlers, at)
		end
	end
	inv.HintSuffix = if on then "Right-click or drag to the shop: sell" else nil
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function build()
	window = OnlineUi.Window({
		Name = "Vendor",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	titleLabel = OnlineUi.Title(window, "MERCHANT")
	OnlineUi.CloseButton(window, function()
		VendorUi.Close()
	end)
	goldLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(160, 20),
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "",
		Parent = window,
	})
	local tabs = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 58),
		Size = UDim2.new(1, -40, 0, 32),
		BackgroundTransparency = 1,
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, name in { "Buy", "Supplies", "Buyback", "Gamble" } do
		tabButtons[name] = OnlineUi.Button({
			LayoutOrder = i,
			Size = UDim2.fromOffset(100, 32),
			Text = string.upper(name),
			TextSize = 14,
			Parent = tabs,
		}, false, function()
			setTab(name)
			OnlineUi.Sound("ui_click")
		end)
		pages[name] = UiKit.Create("Frame", {
			Name = name,
			Position = UDim2.fromOffset(20, 104),
			Size = UDim2.new(1, -40, 1, -232),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = window,
		})
	end
	timerLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -102),
		Size = UDim2.new(1, -40, 0, 18),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		Text = "",
		Parent = window,
	})
	local gambleNote = UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -124),
		Size = UDim2.new(1, -40, 0, 34),
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		Text = "Sealed crates from the Necropolis digs: a random item of the slot you pick, Magic or better.",
		Parent = pages.Gamble,
	})
	gambleNote.Position = UDim2.new(0, 0, 1, 0)
	gambleNote.AnchorPoint = Vector2.new(0, 1)
	sellBar = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -18),
		Size = UDim2.new(1, -40, 0, 74),
		BackgroundColor3 = Color3.fromRGB(10, 9, 18),
		BackgroundTransparency = 0.25,
		Parent = window,
	}, { UiKit.Corner(10) })
	local dash = UiKit.Stroke(OnlineUi.GoldDeep, 1.5)
	dash.Transparency = 0.3
	dash.Parent = sellBar
	UiKit.Label({
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -28, 0, 20),
		Text = "SELL",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = sellBar,
	})
	sellText = UiKit.Label({
		Position = UDim2.fromOffset(14, 30),
		Size = UDim2.new(1, -28, 0, 36),
		Text = "Drag items from your bag here, or right-click them. You get more than salvage.",
		TextWrapped = true,
		RichText = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = sellBar,
	})

	-- gamble reveal
	reveal = UiKit.Create("Frame", {
		Name = "GambleReveal",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(420, 110),
		BackgroundColor3 = Color3.fromRGB(16, 12, 26),
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = gui,
	}, { UiKit.Corner(14) })
	UiKit.AutoScale(reveal, 820)
	local revealStroke = UiKit.Stroke(GOLD, 2.5)
	revealStroke.Name = "RevealStroke"
	revealStroke.Parent = reveal
	revealKicker = UiKit.Label({
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(1, 0, 0, 18),
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = Theme.Subtext,
		Text = "THE SEAL BREAKS...",
		Parent = reveal,
	})
	revealName = UiKit.Label({
		Position = UDim2.fromOffset(10, 40),
		Size = UDim2.new(1, -20, 0, 56),
		TextWrapped = true,
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = GOLD,
		Parent = reveal,
	})
end

local revealToken = 0
local function showReveal(item: any)
	revealToken += 1
	local token = revealToken
	local color = OnlineUi.RarityColor(item.Rarity)
	revealKicker.Text = string.upper(tostring(item.Rarity or "")) .. "  ·  " .. string.upper(OnlineUi.SlotLabel(item.Slot))
	revealName.Text = OnlineUi.ItemName(item)
	revealName.TextColor3 = color
	local stroke = reveal:FindFirstChild("RevealStroke") :: UIStroke?
	if stroke then
		stroke.Color = color
	end
	reveal.Visible = true
	reveal.Size = UDim2.fromOffset(300, 80)
	TweenService:Create(reveal, OnlineUi.POP, { Size = UDim2.fromOffset(420, 110) }):Play()
	OnlineUi.Sound(if OnlineUi.RarityRank(item.Rarity) >= 4 then "victory" else "reward_spawn")
	task.delay(3, function()
		if revealToken == token then
			reveal.Visible = false
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Open / close
----------------------------------------------------------------------------------------------------

local function open(payload: any)
	local wasOpen = window.Visible
	data = payload
	refreshAt = os.clock() + (tonumber(payload.RefreshIn) or 0)
	refreshAll()
	if not wasOpen then
		setTab("Buy")
		window.Visible = true
		local home = UDim2.new(0, 24, 0.5, 0)
		window.Position = home + UDim2.fromOffset(-50, 0)
		TweenService:Create(window, TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Position = home }):Play()
		local inv = getInventoryUi()
		if inv then
			pcall(function()
				inv.ToggleSheet(false)
				inv.ToggleInventory(true)
			end)
		end
		hook(true)
		OnlineUi.Sound("ui_click")
		-- walk away from the merchant and the shop closes; it closes the stash / Exchange too (no stacking)
		StationWindows.Opened("Vendor", { NpcId = payload.NpcId, Range = 22 }, function()
			VendorUi.Close()
		end, VendorUi.IsOpen)
	end
	if type(payload.Gambled) == "table" then
		showReveal(payload.Gambled)
	end
end

local function hide()
	local had = data ~= nil
	data = nil
	confirm = nil
	StationWindows.Closed("Vendor")
	if had then
		-- closed here (walked off, the inventory closed, ×): the mount strip (JournalUi) listens for the server's
		-- { Close = true }, so tell it too
		OnlineClient.Changed:Fire("Vendor", { Close = true })
	end
	if window.Visible then
		window.Visible = false
		ItemTooltip.Hide()
	end
	hook(false)
end

function VendorUi.Close()
	if window and window.Visible then
		OnlineClient.Send("VendorClose")
	end
	hide()
end

function VendorUi.IsOpen(): boolean
	return window ~= nil and window.Visible
end

function VendorUi.Start()
	gui = OnlineUi.Gui("OnlineVendor", 33)
	build()
	OnlineClient.Changed:Connect(function(kind, payload)
		if kind == "Vendor" and type(payload) == "table" then
			if payload.Close then
				hide()
			else
				open(payload)
			end
		elseif kind == "Inventory" then
			if window.Visible then
				refreshAll()
			end
		elseif kind == "Professions" and type(payload) == "table" then
			profState = payload
			if window.Visible then
				refreshAll()
			end
		elseif kind == "InWorld" and payload ~= true then
			hide()
		end
	end)
	local tick = 0
	RunService.Heartbeat:Connect(function(dt)
		tick += dt
		if tick < 0.5 or not window.Visible then
			return
		end
		tick = 0
		-- (VendorService re-sends "Vendor" with the new stock when the period rolls over)
		local left = math.max(math.floor(refreshAt - os.clock()), 0)
		timerLabel.Text = if tab == "Buy" then string.format("New stock in %d:%02d", left // 60, left % 60) else ""
		-- the inventory was closed (I): the shop goes with it
		local inv = getInventoryUi()
		if inv and type(inv.IsOpen) == "function" then
			local ok, isOpen = pcall(inv.IsOpen)
			if ok and isOpen == false then
				VendorUi.Close()
			end
		end
	end)
end

return VendorUi
