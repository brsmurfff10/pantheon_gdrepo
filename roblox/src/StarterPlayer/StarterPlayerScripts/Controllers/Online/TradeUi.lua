-- Pantheon Online (ONLINE.md "Wave 3: the Living World", stream C): the trade window.
--  * A trade request (OnlineEvent "TradeRequest") pops an accept / decline card (SocialUi.Prompt).
--  * The window (left, beside the inventory, which opens with it): YOUR OFFER and THEIR OFFER, 12 item cells each
--    (hover for the tooltip; click one of yours to take it back), gold on each side (type yours), and LOCK / CONFIRM /
--    CANCEL. Any change unlocks both sides (the server says so in the next "Trade"); CONFIRM needs both locked.
--  * Offering: drag a bag item onto the window, or right-click it in the bag, while the trade is open
--    (InventoryUi.DropHandlers / ContextHandlers / HintSuffix).
-- Every button is a request: TradeAccept / TradeDecline / TradeOffer(bagIndex) / TradeRemove(guid) / TradeGold(n) /
-- TradeLock(bool) / TradeConfirm / TradeCancel. The window redraws from the server's "Trade" events only.
-- API: TradeUi.Start(), TradeUi.IsOpen(), TradeUi.Request(userId)

local Players = game:GetService("Players")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))

local TradeUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GREEN = Color3.fromRGB(90, 230, 120)
local MAX_ITEMS = 12
local CELL, GAP, COLUMNS = 52, 8, 4

local gui: ScreenGui
local window: Frame
local partnerLabel: TextLabel
local myGrid: Frame
local theirGrid: Frame
local myStatus: TextLabel
local theirStatus: TextLabel
local goldBox: TextBox
local theirGold: TextLabel
local lockButton: TextButton
local confirmButton: TextButton
local statusLine: TextLabel

local state: any = nil
local hooked = false
local started = false

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

function TradeUi.IsOpen(): boolean
	return window ~= nil and window.Visible
end

function TradeUi.Request(userId: number)
	OnlineClient.Send("TradeRequest", userId)
end

----------------------------------------------------------------------------------------------------
-- Inventory hooks
----------------------------------------------------------------------------------------------------

local function inside(frame: GuiObject, point: Vector2): boolean
	-- both ScreenGuis ignore the GUI inset, so AbsolutePosition and the mouse location share one space
	local p, s = frame.AbsolutePosition, frame.AbsoluteSize
	return point.X >= p.X and point.Y >= p.Y and point.X <= p.X + s.X and point.Y <= p.Y + s.Y
end

local function onDrop(kind: string, key: any, _item: any, point: Vector2?): boolean
	if not TradeUi.IsOpen() or kind ~= "Bag" or not point or not inside(window, point) then
		return false
	end
	OnlineClient.Send("TradeOffer", key)
	OnlineUi.Sound("ui_click")
	return true
end

local function onContext(kind: string, key: any, _item: any): boolean
	if not TradeUi.IsOpen() or kind ~= "Bag" then
		return false
	end
	OnlineClient.Send("TradeOffer", key)
	OnlineUi.Sound("ui_click")
	return true
end

local function hook(on: boolean)
	if on == hooked then
		return
	end
	local inv = sibling("InventoryUi")
	if not inv then
		return
	end
	hooked = on
	for _, pair in { { inv.DropHandlers, onDrop }, { inv.ContextHandlers, onContext } } do
		local handlers, fn = pair[1], pair[2]
		if type(handlers) == "table" then
			local at = table.find(handlers, fn)
			if on and not at then
				table.insert(handlers, 1, fn) -- before the shop's: an open trade wins
			elseif not on and at then
				table.remove(handlers, at)
			end
		end
	end
	if on then
		inv.HintSuffix = "Right-click or drag to the trade: offer"
	elseif inv.HintSuffix == "Right-click or drag to the trade: offer" then
		inv.HintSuffix = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------------------------------------

local function itemCell(parent: Instance, index: number, item: any?): Frame
	local col, row = (index - 1) % COLUMNS, math.floor((index - 1) / COLUMNS)
	local props = { Position = UDim2.fromOffset(col * (CELL + GAP), row * (CELL + GAP)) }
	local social = sibling("SocialUi")
	if social and type(social.ItemCell) == "function" then
		return social.ItemCell(parent, CELL, item, props)
	end
	props.Size = UDim2.fromOffset(CELL, CELL)
	props.BackgroundColor3 = OnlineUi.Cell
	props.Parent = parent
	return UiKit.Create("Frame", props, { UiKit.Corner(6), UiKit.Stroke(if item then OnlineUi.RarityColor(item.Rarity) else Theme.PanelStroke, 1) })
end

local function fillGrid(grid: Frame, side: any, mine: boolean)
	grid:ClearAllChildren()
	local items = if type(side) == "table" and type(side.Items) == "table" then side.Items else {}
	for index = 1, MAX_ITEMS do
		local entry = items[index]
		local item = if type(entry) == "table" then entry.Item else nil
		local cell = itemCell(grid, index, item)
		if item and mine then
			local button = UiKit.Create("TextButton", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Text = "",
				ZIndex = 4,
				Parent = cell,
			})
			button.MouseEnter:Connect(function()
				ItemTooltip.Show(item, cell, nil, "Click: take back")
			end)
			button.MouseLeave:Connect(function()
				ItemTooltip.Hide()
			end)
			button.Activated:Connect(function()
				ItemTooltip.Hide()
				OnlineClient.Send("TradeRemove", entry.Guid)
				OnlineUi.Sound("ui_click")
			end)
		end
	end
end

local function sideStatus(label: TextLabel, side: any)
	if type(side) ~= "table" then
		label.Text = ""
		return
	end
	if side.Confirmed then
		label.Text = "◆ CONFIRMED"
		label.TextColor3 = GREEN
	elseif side.Locked then
		label.Text = "◆ LOCKED"
		label.TextColor3 = GOLD
	else
		label.Text = "◇ EDITING"
		label.TextColor3 = Theme.Subtext
	end
end

local function redraw()
	if not state then
		return
	end
	local mine, theirs = state.Mine or {}, state.Theirs or {}
	local partner = state.Partner or {}
	partnerLabel.Text = "with " .. tostring(partner.Hero or partner.Name or "?")
	fillGrid(myGrid, mine, true)
	fillGrid(theirGrid, theirs, false)
	sideStatus(myStatus, mine)
	sideStatus(theirStatus, theirs)
	if not goldBox:IsFocused() then
		goldBox.Text = OnlineUi.Commas(mine.Gold or 0)
	end
	theirGold.Text = OnlineUi.Commas(theirs.Gold or 0)
	lockButton.Text = if mine.Locked then "UNLOCK" else "LOCK"
	local bothLocked = mine.Locked == true and theirs.Locked == true
	OnlineUi.SetEnabled(confirmButton, bothLocked and not mine.Confirmed, GREEN)
	if mine.Confirmed and not theirs.Confirmed then
		statusLine.Text = "Waiting for your partner to confirm..."
	elseif bothLocked then
		statusLine.Text = "Both locked. Check the offers, then CONFIRM."
	elseif mine.Locked then
		statusLine.Text = "Locked. Waiting for your partner to lock..."
	else
		statusLine.Text = "Drag items here or right-click them in your bag. Any change unlocks both sides."
	end
end

local function open()
	if not window.Visible then
		window.Visible = true
		OnlineUi.Sound("ui_click")
		local inv = sibling("InventoryUi")
		if inv then
			pcall(inv.ToggleSheet, false)
			pcall(inv.ToggleInventory, true)
		end
	end
	hook(true)
	redraw()
end

local function closeWindow()
	state = nil
	if window.Visible then
		window.Visible = false
		ItemTooltip.Hide()
	end
	hook(false)
end

----------------------------------------------------------------------------------------------------
-- Building
----------------------------------------------------------------------------------------------------

local function column(x: number, title: string): (Frame, TextLabel)
	UiKit.Label({
		Position = UDim2.fromOffset(x, 70),
		Size = UDim2.fromOffset(232, 18),
		Text = title,
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	local status = UiKit.Label({
		Position = UDim2.fromOffset(x, 70),
		Size = UDim2.fromOffset(232, 18),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	local grid = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(x, 96),
		Size = UDim2.fromOffset(COLUMNS * (CELL + GAP) - GAP, 3 * (CELL + GAP) - GAP),
		BackgroundTransparency = 1,
		Parent = window,
	})
	return grid, status
end

local function build()
	gui = OnlineUi.Gui("OnlineTrade", 35)
	window = OnlineUi.Window({
		Name = "Trade",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 24, 0.5, 0),
		Size = UDim2.fromOffset(536, 430),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	UiKit.KeepOnScreen(window)
	OnlineUi.Title(window, "TRADE")
	partnerLabel = UiKit.Label({
		Position = UDim2.fromOffset(120, 18),
		Size = UDim2.fromOffset(320, 20),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		OnlineClient.Send("TradeCancel")
	end)
	myGrid, myStatus = column(20, "YOUR OFFER")
	theirGrid, theirStatus = column(284, "THEIR OFFER")
	UiKit.Create("Frame", {
		Position = UDim2.fromOffset(267, 70),
		Size = UDim2.fromOffset(1, 270),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		Parent = window,
	})
	-- gold rows
	local function coin(x: number)
		local IconKit = sibling("IconKit")
		if IconKit and type(IconKit.Image) == "function" then
			pcall(IconKit.Image, { Kind = "Currency", Id = "Gold", Fallback = "◆", FallbackColor = GOLD, Position = UDim2.fromOffset(x, 290), Size = UDim2.fromOffset(22, 22), Parent = window })
		end
	end
	coin(20)
	goldBox = UiKit.Create("TextBox", {
		Position = UDim2.fromOffset(48, 288),
		Size = UDim2.fromOffset(150, 26),
		BackgroundColor3 = OnlineUi.Cell,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GOLD,
		PlaceholderText = "0",
		PlaceholderColor3 = Theme.Subtext,
		ClearTextOnFocus = false,
		Text = "0",
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	}, { UiKit.Corner(6), UiKit.Stroke(OnlineUi.GoldDeep, 1), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 8) }) })
	goldBox.FocusLost:Connect(function()
		local digits = string.gsub(goldBox.Text, "[^%d]", "")
		local amount = math.min(tonumber(digits) or 0, 1e12)
		local current = state and state.Mine and tonumber(state.Mine.Gold) or 0
		if amount ~= current then
			OnlineClient.Send("TradeGold", amount)
		end
		redraw()
	end)
	coin(284)
	theirGold = UiKit.Label({
		Position = UDim2.fromOffset(312, 288),
		Size = UDim2.fromOffset(150, 26),
		Text = "0",
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	statusLine = UiKit.Label({
		Position = UDim2.fromOffset(20, 326),
		Size = UDim2.new(1, -40, 0, 32),
		Text = "",
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = window,
	})
	lockButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -16),
		Size = UDim2.fromOffset(150, 36),
		Text = "LOCK",
		Parent = window,
	}, true, function()
		if state and state.Mine then
			OnlineClient.Send("TradeLock", not state.Mine.Locked)
			OnlineUi.Sound("ui_click")
		end
	end)
	confirmButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.fromOffset(170, 36),
		Text = "CONFIRM",
		Parent = window,
	}, true, function()
		if confirmButton:GetAttribute("Enabled") then
			OnlineClient.Send("TradeConfirm")
			OnlineUi.Sound("ui_click")
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -16),
		Size = UDim2.fromOffset(150, 36),
		Text = "CANCEL",
		Parent = window,
	}, false, function()
		OnlineClient.Send("TradeCancel")
		OnlineUi.Sound("ui_click")
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function TradeUi.Start()
	if started then
		return
	end
	started = true
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Trade" and type(data) == "table" then
			if data.Open == true then
				state = data
				open()
			else
				local was = state ~= nil or window.Visible
				closeWindow()
				if was and typeof(data.Reason) == "string" then
					OnlineClient.Inject("Toast", { Text = data.Reason, Kind = if data.Done then "Loot" else "Warn" })
				end
				if data.Done then
					OnlineUi.Sound("obol_pickup")
				end
			end
		elseif kind == "TradeRequest" and type(data) == "table" then
			local fromUserId = data.FromUserId
			local social = sibling("SocialUi")
			local text = string.format('<font color="%s">%s</font> wants to trade with you.', OnlineUi.Hex(GOLD), OnlineUi.EscapeRich(tostring(data.FromName or "Someone")))
			if social and type(social.Prompt) == "function" then
				social.Prompt(text, function()
					OnlineClient.Send("TradeAccept", fromUserId)
				end, function()
					OnlineClient.Send("TradeDecline", fromUserId)
				end, tonumber(data.Expires))
			end
		elseif kind == "InWorld" and data ~= true and state then
			OnlineClient.Send("TradeCancel")
			closeWindow()
		end
	end)
	player.AncestryChanged:Connect(function()
		if not player.Parent then
			hook(false)
		end
	end)
end

return TradeUi
