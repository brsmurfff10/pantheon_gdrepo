-- Pantheon Online: the Agora Exchange window (roblox/ONLINE.md "The Agora Exchange"; server Services/Online/
-- ExchangeService, rules Shared/Online/Exchange). Opens from the Agora Broker's dialog (OnlineEvent "OpenScreen"
-- { Screen = "Exchange" }), the keybind "Exchange" (default ;) or the HUD mailbox chip; the server checks you are in a
-- town or by a broker and answers with "Exchange" { Open = true }.
--  * BROWSE: search text, category list, rarity chips, item level range, a stat, "usable by my class"; rows sorted by
--    price (either way), item level or newest, 10 a page; hover a row for the item tooltip (compared with what you
--    wear) and its price history (the last 20 sales as a sparkline with the average); BUY (with a confirm, unless
--    Settings > Gameplay > Confirm Purchases is off).
--  * SELL: your bag (soulbound items locked) and your materials / consumables; click one (or right-click / drag it from
--    the inventory while this tab is open), set a quantity, the buyout price (the suggested price comes from recent
--    sales), 12 / 24 / 48 hours; the deposit, the 5% tax and what you'd receive are shown before LIST.
--  * MY LISTINGS: active listings with time left, CANCEL (confirm: the deposit is kept).
--  * MAILBOX: sold (gold to collect), bought (items to collect), expired / cancelled (items back); COLLECT, COLLECT ALL.
--  * The HUD chip "AGORA MAIL n" while something waits in the mailbox.
-- Every button is a request (OnlineAction Exchange*); the window redraws from the server's events.
-- API: ExchangeUi.Start(), ExchangeUi.Toggle(open?), ExchangeUi.IsOpen()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local Exchange = require(Shared:WaitForChild("Online"):WaitForChild("Exchange"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local ItemTooltip = require(script.Parent:WaitForChild("ItemTooltip"))
local StationWindows = require(script.Parent:WaitForChild("StationWindows"))

local ExchangeUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local SUB = Color3.fromRGB(176, 166, 150)
local GREEN = Color3.fromRGB(110, 230, 120)
local RED = Color3.fromRGB(255, 110, 95)
local VIOLET = Color3.fromRGB(200, 150, 255)
local WIDTH, HEIGHT = 1000, 690
local ROWS = Exchange.PageSize
local ROW_H = 38
local LIST_RARITIES = { "Common", "Magic", "Rare", "Legendary", "Set" } -- Mythics are soulbound

local gui: ScreenGui
local window: Frame
local goldLabel: TextLabel
local tabs: { [string]: TextButton } = {}
local pages: { [string]: Frame } = {}
local tab = "Browse"
local exState: any = nil -- the last "Exchange"
local results: any = nil -- the last "ExchangeResults"
local histories: { [string]: { At: number, Data: any } } = {}
local mailChip: TextButton
local mailChipLabel: TextLabel
local mailCount = 0
local waiting = false -- a request is out (buttons dim)
local waitingSince = 0
local refreshers: { () -> () } = {}
local profState: any = nil -- the last "Professions" (materials + consumables; OnlineClient doesn't keep it)

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

function ExchangeUi.IsOpen(): boolean
	return window ~= nil and window.Visible
end

----------------------------------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------------------------------

local function commas(n: any): string
	return OnlineUi.Commas(math.floor(tonumber(n) or 0))
end

local function timeLeft(expires: any): string
	local left = (tonumber(expires) or 0) - os.time()
	if left <= 0 then
		return "Expired"
	end
	local h = math.floor(left / 3600)
	local m = math.floor((left % 3600) / 60)
	if h >= 1 then
		return `{h}h {m}m`
	end
	return `{math.max(m, 1)}m`
end

local function nameOf(row: any): string
	return Exchange.NameOf(row)
end

local function colorOf(row: any): Color3
	if row and row.Kind == "Item" and type(row.Item) == "table" then
		return OnlineUi.RarityColor(row.Item.Rarity)
	end
	local def = row and Exchange.StackDef(row.Kind, row.StackId)
	return if def and def.Color then def.Color else Theme.Text
end

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if not child:IsA("UIComponent") then
			child:Destroy()
		end
	end
end

local function label(parent: Instance, text: string, pos: UDim2, size: UDim2, props: { [string]: any }?): TextLabel
	local p = props or {}
	p.Position = pos
	p.Size = size
	p.Text = text
	p.TextSize = p.TextSize or 13
	p.TextXAlignment = p.TextXAlignment or Enum.TextXAlignment.Left
	p.Parent = parent
	return UiKit.Label(p)
end

local function textBox(parent: Instance, pos: UDim2, size: UDim2, placeholder: string): TextBox
	return UiKit.Create("TextBox", {
		Position = pos,
		Size = size,
		BackgroundColor3 = OnlineUi.Cell,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Text,
		PlaceholderText = placeholder,
		PlaceholderColor3 = Color3.fromRGB(120, 110, 100),
		ClearTextOnFocus = false,
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	}, { UiKit.Corner(4), UiKit.Stroke(OnlineUi.GoldDeep, 1), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 6) }) })
end

local function digits(text: string): number?
	local only = string.gsub(text, "[^%d]", "")
	return tonumber(only)
end

local function coin(parent: Instance, pos: UDim2, size: number)
	local IconKit = sibling("IconKit")
	if IconKit and type(IconKit.Image) == "function" then
		pcall(IconKit.Image, { Kind = "Currency", Id = "Gold", Fallback = "◆", FallbackColor = GOLD, Position = pos, Size = UDim2.fromOffset(size, size), Parent = parent })
	else
		label(parent, "◆", pos, UDim2.fromOffset(size, size), { TextColor3 = GOLD, TextXAlignment = Enum.TextXAlignment.Center })
	end
end

-- An icon cell for an item or a stack: rarity edge, painted icon or glyph, level or count in the corner.
local function iconCell(parent: Instance, size: number, row: any, pos: UDim2?): Frame
	local color = colorOf(row)
	local cell = UiKit.Create("Frame", {
		Position = pos or UDim2.new(),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = OnlineUi.Cell,
		Parent = parent,
	}, { UiKit.Corner(5), UiKit.Stroke(color, 2) })
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.new(1, 1, 1), color:Lerp(Color3.new(1, 1, 1), 0.45)),
		Rotation = 90,
		Parent = cell,
	})
	if row and row.Kind == "Item" and type(row.Item) == "table" then
		local image, glyph = OnlineUi.ItemIcon(row.Item)
		if image then
			UiKit.Create("ImageLabel", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.82, 0.82),
				BackgroundTransparency = 1,
				ScaleType = Enum.ScaleType.Fit,
				Image = image,
				Parent = cell,
			})
		else
			label(cell, glyph, UDim2.new(), UDim2.fromScale(1, 1), { TextSize = math.floor(size * 0.45), TextColor3 = color, TextXAlignment = Enum.TextXAlignment.Center })
		end
		label(cell, tostring(row.Item.ItemLevel or ""), UDim2.new(0, 0, 1, -12), UDim2.new(1, -3, 0, 12), {
			TextSize = 10, TextColor3 = Theme.Subtext, TextStrokeTransparency = 0.4, TextXAlignment = Enum.TextXAlignment.Right,
		})
	elseif row then
		local def = Exchange.StackDef(row.Kind, row.StackId)
		label(cell, def and def.Glyph or "◆", UDim2.new(), UDim2.fromScale(1, 1), { TextSize = math.floor(size * 0.5), TextColor3 = color, TextXAlignment = Enum.TextXAlignment.Center })
		if row.Count then
			label(cell, "×" .. tostring(row.Count), UDim2.new(0, 0, 1, -12), UDim2.new(1, -3, 0, 12), {
				TextSize = 10, TextColor3 = Theme.Text, TextStrokeTransparency = 0.3, TextXAlignment = Enum.TextXAlignment.Right,
			})
		end
	end
	return cell
end

----------------------------------------------------------------------------------------------------
-- Tooltips: items through ItemTooltip (compared with what you wear), stacks through a small card here
----------------------------------------------------------------------------------------------------

local stackTip: Frame
local stackTipText: TextLabel

local function equippedFor(item: any): any
	local inventory = OnlineClient.Get("Inventory")
	local equipment = type(inventory) == "table" and inventory.Equipment
	if type(equipment) ~= "table" or type(item) ~= "table" then
		return nil
	end
	if item.Slot == "Ring" then
		return equipment.Ring1 or equipment.Ring2
	end
	return equipment[item.Slot]
end

local function showTip(row: any, anchor: GuiObject, hint: string?)
	if row and row.Kind == "Item" and type(row.Item) == "table" then
		stackTip.Visible = false
		ItemTooltip.Show(row.Item, anchor, equippedFor(row.Item), hint)
		return
	end
	ItemTooltip.Hide()
	local def = row and Exchange.StackDef(row.Kind, row.StackId)
	if not def then
		return
	end
	stackTipText.Text = string.format('<font color="%s"><b>%s</b></font>\n<font color="#b0a696">%s</font>\n%s%s',
		OnlineUi.Hex(def.Color or Theme.Text), OnlineUi.EscapeRich(def.Name), row.Kind,
		OnlineUi.EscapeRich(def.Text or ""), if hint then `\n<font color="#b0a696">{OnlineUi.EscapeRich(hint)}</font>` else "")
	local at = anchor.AbsolutePosition
	stackTip.Position = UDim2.fromOffset(at.X + anchor.AbsoluteSize.X + 10, at.Y)
	stackTip.Visible = true
end

local function hideTip()
	ItemTooltip.Hide()
	if stackTip then
		stackTip.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Confirm dialog
----------------------------------------------------------------------------------------------------

local dialog: Frame
local dialogText: TextLabel
local dialogYes: TextButton
local dialogAction: (() -> ())? = nil

local function confirm(text: string, yesText: string, action: () -> ())
	dialogText.Text = text
	dialogYes.Text = yesText
	dialogAction = action
	dialog.Visible = true
	OnlineUi.Sound("ui_click")
end

local function buildDialog()
	dialog = UiKit.Create("TextButton", {
		Name = "Confirm",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 50,
		Visible = false,
		Parent = window,
	})
	local card = OnlineUi.Window({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(440, 190),
		ZIndex = 51,
		Parent = dialog,
	})
	dialogText = label(card, "", UDim2.fromOffset(24, 26), UDim2.new(1, -48, 0, 90), {
		RichText = true, TextWrapped = true, TextSize = 15, Font = Enum.Font.GothamMedium,
		TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Center, ZIndex = 52,
	})
	dialogYes = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(0.5, -8, 1, -20),
		Size = UDim2.fromOffset(160, 38),
		Text = "CONFIRM",
		ZIndex = 52,
		Parent = card,
	}, true, function()
		dialog.Visible = false
		local action = dialogAction
		dialogAction = nil
		if action then
			action()
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0.5, 8, 1, -20),
		Size = UDim2.fromOffset(160, 38),
		Text = "BACK",
		ZIndex = 52,
		Parent = card,
	}, false, function()
		dialog.Visible = false
		dialogAction = nil
	end)
end

----------------------------------------------------------------------------------------------------
-- Price history sparkline
----------------------------------------------------------------------------------------------------

-- Draws the last sales into `frame` (bars, oldest left) and returns a caption.
local function sparkline(frame: Frame, data: any): string
	clear(frame)
	local sales = type(data) == "table" and type(data.Sales) == "table" and data.Sales or {}
	if #sales == 0 then
		label(frame, "No sales yet", UDim2.new(), UDim2.fromScale(1, 1), { TextSize = 11, TextColor3 = SUB, TextXAlignment = Enum.TextXAlignment.Center })
		return "No recent sales"
	end
	local maxP = 0
	for _, s in sales do
		maxP = math.max(maxP, tonumber(s.P) or 0)
	end
	local n = #sales
	local w = frame.AbsoluteSize.X > 0 and frame.AbsoluteSize.X or 200
	local barW = math.max(math.floor(w / Exchange.HistorySize) - 2, 3)
	for i, s in sales do
		local h = math.clamp((tonumber(s.P) or 0) / math.max(maxP, 1), 0.06, 1)
		local bar = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, (i - 1) * (barW + 2), 1, 0),
			Size = UDim2.new(0, barW, h, 0),
			BackgroundColor3 = if i == n then OnlineUi.GoldPale else GOLD,
			BackgroundTransparency = if i == n then 0 else 0.25,
			BorderSizePixel = 0,
			Parent = frame,
		}, { UiKit.Corner(1) })
		bar:SetAttribute("Price", s.P)
	end
	local avg = tonumber(data.Avg)
	if avg and maxP > 0 then
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 0, 1 - avg / maxP, 0),
			Size = UDim2.new(1, 0, 0, 1),
			BackgroundColor3 = OnlineUi.GoldPale,
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
			Parent = frame,
		})
	end
	return string.format("Last %d sales · avg %s each · last %s", n, commas(avg or 0), commas(sales[n].P))
end

local function wantHistory(key: string)
	local cached = histories[key]
	if cached and cached.Data and os.clock() - cached.At < 30 then
		return
	end
	if cached and not cached.Data and os.clock() - cached.At < 0.6 then
		return -- asked a moment ago (a dropped request is asked again on the next hover)
	end
	histories[key] = { At = os.clock(), Data = cached and cached.Data }
	OnlineClient.Send("ExchangeHistory", key)
end

----------------------------------------------------------------------------------------------------
-- Tabs
----------------------------------------------------------------------------------------------------

local redraw: () -> ()

local function selectTab(id: string)
	tab = id
	for name, button in tabs do
		local on = name == id
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then OnlineUi.Ink else Theme.Text
	end
	for name, page in pages do
		page.Visible = name == id
	end
	hideTip()
	if id == "Mine" or id == "Mail" then
		OnlineClient.Send("ExchangeState")
	elseif id == "Sell" then
		OnlineClient.Send("ProfGetState")
	end
	redraw()
end

----------------------------------------------------------------------------------------------------
-- BROWSE
----------------------------------------------------------------------------------------------------

local query = { Text = "", Category = "All", Rarities = {}, MinLevel = 1, MaxLevel = 100, Stat = nil :: string?, Usable = false, Sort = "Price", Page = 1 }
local browse: any = {}

local function runSearch(page: number?)
	query.Page = page or 1
	local rarities = {}
	for r, on in query.Rarities do
		if on then
			rarities[r] = true
		end
	end
	OnlineClient.Send("ExchangeSearch", {
		Text = query.Text, Category = query.Category, Rarities = rarities, MinLevel = query.MinLevel, MaxLevel = query.MaxLevel,
		Stat = query.Stat, Usable = query.Usable, Sort = query.Sort, Page = query.Page,
	})
	browse.Status.Text = "Searching the Agora..."
end

local function buy(row: any)
	if waiting then
		return
	end
	local inv = OnlineClient.Get("Inventory")
	local goldNow = type(inv) == "table" and tonumber(inv.Gold) or (exState and exState.Gold) or 0
	if goldNow < (tonumber(row.Price) or 0) then
		OnlineClient.Inject("Toast", { Text = "You don't have enough gold.", Kind = "Warn" })
		return
	end
	local function go()
		waiting = true
		waitingSince = os.clock()
		OnlineClient.Send("ExchangeBuy", row.Id, row.Price)
		OnlineUi.Sound("ui_click")
	end
	if player:GetAttribute("Pref_ExchangeConfirmBuy") == false then
		go()
		return
	end
	local count = if row.Kind ~= "Item" and row.Count then ` ×{row.Count}` else ""
	confirm(string.format('Buy <font color="%s"><b>%s</b></font>%s from %s for <font color="%s"><b>%s gold</b></font>?\nIt will wait in your Agora mailbox.',
		OnlineUi.Hex(colorOf(row)), OnlineUi.EscapeRich(nameOf(row)), count, OnlineUi.EscapeRich(tostring(row.SellerName or "?")),
		OnlineUi.Hex(GOLD), commas(row.Price)), "BUY", go)
end

local function drawResults()
	local list = browse.List
	clear(list)
	local data = results
	local rows = if type(data) == "table" and type(data.Rows) == "table" then data.Rows else {}
	for i, row in rows do
		local y = (i - 1) * (ROW_H + 4)
		local frame = UiKit.Create("TextButton", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, ROW_H),
			BackgroundColor3 = if i % 2 == 0 then Color3.fromRGB(30, 25, 25) else Color3.fromRGB(36, 30, 28),
			BackgroundTransparency = 0.15,
			AutoButtonColor = false,
			Text = "",
			Parent = list,
		}, { UiKit.Corner(4) })
		local stroke = UiKit.Stroke(colorOf(row), 1)
		stroke.Transparency = 0.8
		stroke.Parent = frame
		local cell = iconCell(frame, 32, row, UDim2.fromOffset(3, 3))
		local count = if row.Kind ~= "Item" and row.Count then `  ×{row.Count}` else ""
		label(frame, nameOf(row) .. count, UDim2.fromOffset(44, 2), UDim2.new(0.42, -46, 0, 18), {
			TextColor3 = colorOf(row), TextSize = 14, TextTruncate = Enum.TextTruncate.AtEnd,
		})
		local sub = if row.Kind == "Item" and type(row.Item) == "table"
			then `{row.Item.Rarity} {OnlineUi.SlotLabel(row.Item.Slot)}`
			else `{row.Kind} · {commas(Exchange.UnitPrice(row))} each`
		label(frame, sub, UDim2.fromOffset(44, 20), UDim2.new(0.42, -46, 0, 16), { TextColor3 = SUB, TextSize = 11, Font = Enum.Font.GothamMedium })
		label(frame, tostring(row.Level or ""), UDim2.new(0.42, 0, 0, 0), UDim2.new(0.08, 0, 1, 0), { TextXAlignment = Enum.TextXAlignment.Center, TextSize = 14 })
		label(frame, if row.Mine then "You" else tostring(row.SellerName or "?"), UDim2.new(0.5, 0, 0, 0), UDim2.new(0.16, 0, 1, 0), {
			TextColor3 = if row.Mine then GOLD else Theme.Text, TextSize = 12, Font = Enum.Font.GothamMedium, TextTruncate = Enum.TextTruncate.AtEnd,
		})
		label(frame, timeLeft(row.Expires), UDim2.new(0.66, 0, 0, 0), UDim2.new(0.1, 0, 1, 0), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamMedium })
		label(frame, commas(row.Price), UDim2.new(0.76, 0, 0, 0), UDim2.new(0.11, -4, 1, 0), {
			TextColor3 = GOLD, TextSize = 15, Font = Enum.Font.GothamBlack, TextXAlignment = Enum.TextXAlignment.Right,
		})
		coin(frame, UDim2.new(0.87, -2, 0.5, -8), 16)
		if row.Mine then
			label(frame, "YOURS", UDim2.new(1, -86, 0, 0), UDim2.new(0, 80, 1, 0), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamBlack, TextXAlignment = Enum.TextXAlignment.Center })
		else
			OnlineUi.Button({
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -6, 0.5, 0),
				Size = UDim2.fromOffset(78, 28),
				Text = "BUY",
				TextSize = 14,
				Parent = frame,
			}, true, function()
				buy(row)
			end)
		end
		local key = Exchange.HistoryKey(row)
		frame.MouseEnter:Connect(function()
			stroke.Transparency = 0.2
			browse.Hover = row
			showTip(row, cell, "Recent sales are shown below")
			wantHistory(key)
			redraw()
		end)
		frame.MouseLeave:Connect(function()
			stroke.Transparency = 0.8
			hideTip()
		end)
	end
	if type(data) == "table" then
		browse.Page.Text = `Page {data.Page or 1} / {data.Pages or 1}`
		browse.Status.Text = if (data.Total or 0) == 0
			then "Nothing on the Agora matches. Try fewer filters."
			else `{commas(data.Total)} listing{if data.Total == 1 then "" else "s"}{if data.Capped then " (the cheapest 1,000 per category)" else ""}`
	end
end

local function drawBrowseHistory()
	local row = browse.Hover
	if not row then
		browse.HistTitle.Text = "PRICE HISTORY"
		browse.HistCaption.Text = "Hover a listing to see what it has sold for."
		clear(browse.Spark)
		return
	end
	local key = Exchange.HistoryKey(row)
	browse.HistTitle.Text = "PRICE HISTORY · " .. string.upper(nameOf(row))
	local cached = histories[key]
	if cached and cached.Data then
		browse.HistCaption.Text = sparkline(browse.Spark, cached.Data)
	else
		clear(browse.Spark)
		browse.HistCaption.Text = "Loading..."
		task.delay(0.7, function()
			if browse.Hover == row then
				wantHistory(key)
			end
		end)
	end
end

local SORT_TEXT = { Price = "PRICE ▲", PriceDesc = "PRICE ▼", Level = "LEVEL ▼", Newest = "NEWEST" }

local function drawFilters()
	for id, button in browse.Categories do
		local on = query.Category == id
		button.BackgroundColor3 = if on then Color3.fromRGB(80, 62, 36) else Color3.fromRGB(32, 27, 26)
		button.TextColor3 = if on then OnlineUi.GoldPale else Theme.Text
	end
	for rarity, button in browse.RarityChips do
		local on = query.Rarities[rarity] == true
		button.BackgroundColor3 = if on then OnlineUi.RarityColor(rarity) else Color3.fromRGB(32, 27, 26)
		button.TextColor3 = if on then OnlineUi.Ink else OnlineUi.RarityColor(rarity)
	end
	browse.Stat.Text = "Stat: " .. (if query.Stat then OnlineUi.StatLabel(query.Stat) else "Any")
	browse.Usable.Text = (if query.Usable then "◆ " else "◇ ") .. "Usable by my class"
	browse.Usable.TextColor3 = if query.Usable then GOLD else Theme.Text
	for sort, button in browse.Sorts do
		local on = query.Sort == sort or (sort == "Price" and query.Sort == "PriceDesc")
		button.TextColor3 = if on then GOLD else SUB
		if sort == "Price" then
			button.Text = if query.Sort == "PriceDesc" then SORT_TEXT.PriceDesc else SORT_TEXT.Price
		end
	end
end

local function buildBrowse(page: Frame)
	-- filters (left)
	local left = UiKit.Create("Frame", { Size = UDim2.new(0, 214, 1, 0), BackgroundTransparency = 1, Parent = page })
	local search = textBox(left, UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 30), "Search items or sellers...")
	search.FocusLost:Connect(function(enter)
		query.Text = search.Text
		if enter then
			runSearch(1)
		end
	end)
	browse.Search = search
	local cats = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 38),
		Size = UDim2.new(1, 0, 0, 236),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = left,
	}, { UiKit.Corner(4), UiKit.Create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }), UiKit.Padding(3) })
	browse.Categories = {}
	for i, c in Exchange.Categories do
		local button = UiKit.Create("TextButton", {
			LayoutOrder = i,
			Size = UDim2.new(1, -2, 0, 17),
			BackgroundColor3 = Color3.fromRGB(32, 27, 26),
			AutoButtonColor = true,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = `  {c.Glyph}  {c.Label}`,
			Parent = cats,
		}, { UiKit.Corner(3) })
		button.Activated:Connect(function()
			query.Category = c.Id
			drawFilters()
			runSearch(1)
		end)
		browse.Categories[c.Id] = button
	end
	label(left, "RARITY", UDim2.fromOffset(0, 282), UDim2.new(1, 0, 0, 14), { TextColor3 = SUB, TextSize = 11, Font = Enum.Font.GothamBlack })
	browse.RarityChips = {}
	for i, rarity in LIST_RARITIES do
		local chip = UiKit.Create("TextButton", {
			Position = UDim2.fromOffset((i - 1) * 43, 298),
			Size = UDim2.fromOffset(40, 24),
			BackgroundColor3 = Color3.fromRGB(32, 27, 26),
			AutoButtonColor = false,
			Font = Enum.Font.GothamBlack,
			TextSize = 11,
			Text = string.upper(string.sub(rarity, 1, 3)),
			TextColor3 = OnlineUi.RarityColor(rarity),
			Parent = left,
		}, { UiKit.Corner(3), UiKit.Stroke(OnlineUi.RarityColor(rarity), 1) })
		chip.Activated:Connect(function()
			query.Rarities[rarity] = not query.Rarities[rarity]
			drawFilters()
			runSearch(1)
		end)
		browse.RarityChips[rarity] = chip
	end
	label(left, "ITEM LEVEL", UDim2.fromOffset(0, 330), UDim2.new(1, 0, 0, 14), { TextColor3 = SUB, TextSize = 11, Font = Enum.Font.GothamBlack })
	local minBox = textBox(left, UDim2.fromOffset(0, 346), UDim2.fromOffset(96, 26), "1")
	label(left, "–", UDim2.fromOffset(96, 346), UDim2.fromOffset(22, 26), { TextXAlignment = Enum.TextXAlignment.Center, TextColor3 = SUB })
	local maxBox = textBox(left, UDim2.fromOffset(118, 346), UDim2.fromOffset(96, 26), "100")
	minBox.FocusLost:Connect(function()
		query.MinLevel = math.clamp(digits(minBox.Text) or 1, 1, 100)
		minBox.Text = if digits(minBox.Text) then tostring(query.MinLevel) else ""
	end)
	maxBox.FocusLost:Connect(function()
		query.MaxLevel = math.clamp(digits(maxBox.Text) or 100, 1, 100)
		maxBox.Text = if digits(maxBox.Text) then tostring(query.MaxLevel) else ""
	end)
	browse.Stat = OnlineUi.Button({
		Position = UDim2.fromOffset(0, 380),
		Size = UDim2.new(1, 0, 0, 28),
		Text = "Stat: Any",
		TextSize = 12,
		Parent = left,
	}, false, function() end)
	local function cycleStat(step: number)
		local list = Exchange.FilterStats
		local at = if query.Stat then table.find(list, query.Stat) or 0 else 0
		at += step
		if at > #list then
			at = 0
		elseif at < 0 then
			at = #list
		end
		query.Stat = if at == 0 then nil else list[at]
		drawFilters()
	end
	browse.Stat.Activated:Connect(function()
		cycleStat(1)
	end)
	browse.Stat.MouseButton2Click:Connect(function()
		cycleStat(-1)
	end)
	browse.Usable = OnlineUi.Button({
		Position = UDim2.fromOffset(0, 414),
		Size = UDim2.new(1, 0, 0, 28),
		Text = "◇ Usable by my class",
		TextSize = 12,
		Parent = left,
	}, false, function()
		query.Usable = not query.Usable
		drawFilters()
		runSearch(1)
	end)
	OnlineUi.Button({
		Position = UDim2.fromOffset(0, 452),
		Size = UDim2.new(0.62, -4, 0, 34),
		Text = "SEARCH",
		Parent = left,
	}, true, function()
		query.Text = search.Text
		runSearch(1)
	end)
	OnlineUi.Button({
		Position = UDim2.new(0.62, 4, 0, 452),
		Size = UDim2.new(0.38, -4, 0, 34),
		Text = "RESET",
		TextSize = 13,
		Parent = left,
	}, false, function()
		query.Text, query.Category, query.Rarities, query.MinLevel, query.MaxLevel, query.Stat, query.Usable, query.Sort =
			"", "All", {}, 1, 100, nil, false, "Price"
		search.Text, minBox.Text, maxBox.Text = "", "", ""
		drawFilters()
		runSearch(1)
	end)

	-- results (right)
	local right = UiKit.Create("Frame", { Position = UDim2.fromOffset(230, 0), Size = UDim2.new(1, -230, 1, 0), BackgroundTransparency = 1, Parent = page })
	local header = UiKit.Create("Frame", { Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Parent = right })
	label(header, "ITEM", UDim2.fromOffset(46, 0), UDim2.new(0.3, 0, 1, 0), { TextColor3 = SUB, TextSize = 11, Font = Enum.Font.GothamBlack })
	label(header, "SELLER", UDim2.new(0.5, 0, 0, 0), UDim2.new(0.16, 0, 1, 0), { TextColor3 = SUB, TextSize = 11, Font = Enum.Font.GothamBlack })
	browse.Sorts = {}
	local function sortButton(sort: string, text: string, pos: UDim2, size: UDim2, align: Enum.TextXAlignment)
		local button = UiKit.Create("TextButton", {
			Position = pos, Size = size, BackgroundTransparency = 1, Text = text, Font = Enum.Font.GothamBlack, TextSize = 11,
			TextColor3 = SUB, TextXAlignment = align, Parent = header,
		})
		button.Activated:Connect(function()
			if sort == "Price" then
				query.Sort = if query.Sort == "Price" then "PriceDesc" else "Price"
			else
				query.Sort = sort
			end
			drawFilters()
			runSearch(1)
		end)
		browse.Sorts[sort] = button
	end
	sortButton("Level", "LEVEL ▼", UDim2.new(0.42, 0, 0, 0), UDim2.new(0.08, 0, 1, 0), Enum.TextXAlignment.Center)
	sortButton("Newest", "NEWEST", UDim2.new(0.66, 0, 0, 0), UDim2.new(0.1, 0, 1, 0), Enum.TextXAlignment.Left)
	sortButton("Price", "PRICE ▲", UDim2.new(0.76, 0, 0, 0), UDim2.new(0.11, -4, 1, 0), Enum.TextXAlignment.Right)
	browse.List = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, ROWS * (ROW_H + 4)),
		BackgroundTransparency = 1,
		Parent = right,
	})
	local footY = 26 + ROWS * (ROW_H + 4) + 2
	OnlineUi.Button({ Position = UDim2.fromOffset(0, footY), Size = UDim2.fromOffset(34, 26), Text = "◀", TextSize = 13, Parent = right }, false, function()
		if results and (results.Page or 1) > 1 then
			runSearch((results.Page or 1) - 1)
		end
	end)
	browse.Page = label(right, "Page 1 / 1", UDim2.fromOffset(40, footY), UDim2.fromOffset(110, 26), { TextXAlignment = Enum.TextXAlignment.Center, TextSize = 12 })
	OnlineUi.Button({ Position = UDim2.fromOffset(156, footY), Size = UDim2.fromOffset(34, 26), Text = "▶", TextSize = 13, Parent = right }, false, function()
		if results and (results.Page or 1) < (results.Pages or 1) then
			runSearch((results.Page or 1) + 1)
		end
	end)
	browse.Status = label(right, "", UDim2.fromOffset(200, footY), UDim2.new(1, -200, 0, 26), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamMedium, TextXAlignment = Enum.TextXAlignment.Right })
	-- price history strip
	local hist = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, footY + 32),
		Size = UDim2.new(1, 0, 1, -(footY + 32)),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		Parent = right,
	}, { UiKit.Corner(4) })
	OnlineUi.Well(hist)
	browse.HistTitle = label(hist, "PRICE HISTORY", UDim2.fromOffset(12, 6), UDim2.new(0.5, -12, 0, 16), { TextColor3 = GOLD, TextSize = 11, Font = Enum.Font.GothamBlack, TextTruncate = Enum.TextTruncate.AtEnd })
	browse.HistCaption = label(hist, "", UDim2.fromOffset(12, 24), UDim2.new(0.5, -12, 1, -30), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamMedium, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
	browse.Spark = UiKit.Create("Frame", {
		Position = UDim2.new(0.5, 8, 0, 8),
		Size = UDim2.new(0.5, -20, 1, -16),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Parent = hist,
	})
	drawFilters()
end

----------------------------------------------------------------------------------------------------
-- SELL
----------------------------------------------------------------------------------------------------

local sell: any = { Hours = Exchange.DefaultDuration, Spec = nil }

local function selection(): any
	-- the listing-like row of what is selected (for names, icons, tooltips)
	local spec = sell.Spec
	if not spec then
		return nil
	end
	if spec.Kind == "Item" then
		local inv = OnlineClient.Get("Inventory")
		local item = type(inv) == "table" and type(inv.Bag) == "table" and inv.Bag[spec.BagIndex] or nil
		return if item then { Kind = "Item", Item = item } else nil
	end
	return { Kind = spec.Kind, StackId = spec.Id, Count = spec.N }
end

local function stackHave(kind: string, id: string): number
	local prof = profState
	if type(prof) ~= "table" then
		return 0
	end
	local source = if kind == "Material" then prof.Materials else prof.Bag
	return if type(source) == "table" then tonumber(source[id]) or 0 else 0
end

local function quote()
	if sell.Spec then
		OnlineClient.Send("ExchangeQuote", sell.Spec)
	end
end

local function selectBag(index: number)
	local inv = OnlineClient.Get("Inventory")
	local item = type(inv) == "table" and type(inv.Bag) == "table" and inv.Bag[index] or nil
	if not item then
		return
	end
	local bound, why = Exchange.IsBound(item)
	if bound then
		OnlineClient.Inject("Toast", { Text = `{why or "Soulbound"}: it can't be sold on the Exchange.`, Kind = "Warn" })
		return
	end
	sell.Spec = { Kind = "Item", BagIndex = index }
	sell.Price = nil
	sell.Suggest = nil
	sell.PriceBox.Text = ""
	quote()
	OnlineUi.Sound("ui_click")
	redraw()
end

local function selectStack(kind: string, id: string)
	local have = stackHave(kind, id)
	if have < 1 then
		return
	end
	sell.Spec = { Kind = kind, Id = id, N = have }
	sell.Price = nil
	sell.Suggest = nil
	sell.PriceBox.Text = ""
	sell.QtyBox.Text = tostring(have)
	quote()
	OnlineUi.Sound("ui_click")
	redraw()
end

local function drawSell()
	local inv = OnlineClient.Get("Inventory")
	local bag = type(inv) == "table" and type(inv.Bag) == "table" and inv.Bag or {}
	-- bag grid
	clear(sell.Grid)
	local size = tonumber(type(inv) == "table" and inv.BagSize) or 40
	for index = 1, size do
		local item = bag[index]
		local col, rowN = (index - 1) % 8, math.floor((index - 1) / 8)
		local pos = UDim2.fromOffset(col * 50, rowN * 50)
		if item then
			local row = { Kind = "Item", Item = item }
			local cell = iconCell(sell.Grid, 44, row, pos)
			local bound = Exchange.IsBound(item)
			if bound then
				UiKit.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.45, Parent = cell }, { UiKit.Corner(5) })
				label(cell, "◆", UDim2.fromOffset(2, 0), UDim2.fromOffset(14, 14), { TextColor3 = VIOLET, TextSize = 11 })
			end
			if sell.Spec and sell.Spec.Kind == "Item" and sell.Spec.BagIndex == index then
				local ring = UiKit.Stroke(OnlineUi.GoldPale, 3)
				ring.Parent = UiKit.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Parent = cell }, { UiKit.Corner(5) })
			end
			local hit = UiKit.Create("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", ZIndex = 5, Parent = cell })
			hit.MouseEnter:Connect(function()
				showTip(row, cell, if bound then "Soulbound: can't be sold" else "Click: sell this")
			end)
			hit.MouseLeave:Connect(hideTip)
			hit.Activated:Connect(function()
				hideTip()
				selectBag(index)
			end)
		else
			UiKit.Create("Frame", { Position = pos, Size = UDim2.fromOffset(44, 44), BackgroundColor3 = OnlineUi.Cell, BackgroundTransparency = 0.4, Parent = sell.Grid }, { UiKit.Corner(5) })
		end
	end
	-- stacks
	clear(sell.Stacks)
	local prof = profState
	local entries = {}
	for _, pair in { { "Material", type(prof) == "table" and prof.Materials }, { "Consumable", type(prof) == "table" and prof.Bag } } do
		local kind, source = pair[1], pair[2]
		if type(source) == "table" then
			for id, n in source do
				local def = Exchange.StackDef(kind, id)
				if def and (tonumber(n) or 0) > 0 then
					table.insert(entries, { Kind = kind, Id = id, N = n, Def = def })
				end
			end
		end
	end
	table.sort(entries, function(a, b)
		if a.Kind ~= b.Kind then
			return a.Kind < b.Kind
		end
		return a.Def.Name < b.Def.Name
	end)
	if #entries == 0 then
		label(sell.Stacks, "No materials or consumables. Gather, fish and brew to fill this list.", UDim2.fromOffset(6, 4), UDim2.new(1, -12, 0, 30), { TextColor3 = SUB, TextSize = 12, TextWrapped = true, Font = Enum.Font.GothamMedium })
	end
	for i, e in entries do
		local on = sell.Spec and sell.Spec.Kind == e.Kind and sell.Spec.Id == e.Id
		local chip = UiKit.Create("TextButton", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(196, 26),
			BackgroundColor3 = if on then Color3.fromRGB(80, 62, 36) else Color3.fromRGB(34, 28, 27),
			AutoButtonColor = true,
			Text = "",
			Parent = sell.Stacks,
		}, { UiKit.Corner(4) })
		label(chip, e.Def.Glyph or "◆", UDim2.fromOffset(6, 0), UDim2.fromOffset(18, 26), { TextColor3 = e.Def.Color or Theme.Text, TextSize = 14 })
		label(chip, e.Def.Name, UDim2.fromOffset(24, 0), UDim2.new(1, -70, 1, 0), { TextSize = 12, TextTruncate = Enum.TextTruncate.AtEnd })
		label(chip, "×" .. tostring(e.N), UDim2.new(1, -46, 0, 0), UDim2.fromOffset(40, 26), { TextSize = 12, TextColor3 = SUB, TextXAlignment = Enum.TextXAlignment.Right })
		local row = { Kind = e.Kind, StackId = e.Id, Count = e.N }
		chip.MouseEnter:Connect(function()
			showTip(row, chip, "Click: sell some")
		end)
		chip.MouseLeave:Connect(hideTip)
		chip.Activated:Connect(function()
			hideTip()
			selectStack(e.Kind, e.Id)
		end)
	end

	-- the form
	local row = selection()
	if not row then
		sell.Spec = nil
	end
	clear(sell.Preview)
	sell.Form.Visible = row ~= nil
	sell.Empty.Visible = row == nil
	local active = exState and exState.Active or 0
	sell.Count.Text = `Listings: {active} / {Exchange.MaxListings}`
	sell.Count.TextColor3 = if active >= Exchange.MaxListings then RED else SUB
	if not row then
		return
	end
	local cell = iconCell(sell.Preview, 60, row, UDim2.fromOffset(0, 0))
	cell.MouseEnter:Connect(function()
		showTip(row, cell)
	end)
	cell.MouseLeave:Connect(hideTip)
	sell.Name.Text = nameOf(row)
	sell.Name.TextColor3 = colorOf(row)
	sell.Sub.Text = if row.Kind == "Item" then `{row.Item.Rarity} {OnlineUi.SlotLabel(row.Item.Slot)} · Item Level {row.Item.ItemLevel}` else `{row.Kind} · you carry {stackHave(row.Kind, row.StackId)}`
	sell.QtyRow.Visible = row.Kind ~= "Item"
	local price = sell.Price
	local hours = sell.Hours
	for h, button in sell.Durations do
		local on = h == hours
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then OnlineUi.Ink else Theme.Text
	end
	if sell.Suggest then
		sell.SuggestLabel.Text = `Suggested: {commas(sell.Suggest)} gold`
		sell.SuggestButton.Visible = true
	else
		sell.SuggestLabel.Text = "Suggested: ..."
		sell.SuggestButton.Visible = false
	end
	local valid = price ~= nil and Exchange.ValidPrice(price)
	local deposit = if valid then Exchange.Deposit(price, hours) else 0
	local tax = if valid then Exchange.Tax(price) else 0
	sell.Summary.Text = if valid
		then string.format('Deposit <font color="%s"><b>%s</b></font> (back when it sells)\nSale tax 5%%: <font color="#ff8a7a">-%s</font>\nYou receive <font color="%s"><b>%s gold</b></font>%s',
			OnlineUi.Hex(GOLD), commas(deposit), commas(tax), OnlineUi.Hex(GREEN), commas(price - tax),
			if row.Kind ~= "Item" and (row.Count or 0) > 0 then ` · {commas(price / row.Count)} each` else "")
		else `Set a buyout price ({Exchange.MinPrice} - {commas(Exchange.MaxPrice)} gold).`
	OnlineUi.SetEnabled(sell.ListButton, valid and not waiting and active < Exchange.MaxListings)
	local key = Exchange.HistoryKey(row)
	local cached = histories[key]
	sell.HistCaption.Text = if cached and cached.Data then sparkline(sell.Spark, cached.Data) else "No recent sales"
end

local function list()
	local row = selection()
	local price = sell.Price
	if not row or not price or not Exchange.ValidPrice(price) or waiting then
		return
	end
	local spec = table.clone(sell.Spec)
	if spec.Kind ~= "Item" then
		spec.N = math.clamp(digits(sell.QtyBox.Text) or 1, 1, stackHave(spec.Kind, spec.Id))
	end
	local deposit = Exchange.Deposit(price, sell.Hours)
	local count = if spec.Kind ~= "Item" then ` ×{spec.N}` else ""
	confirm(string.format('List <font color="%s"><b>%s</b></font>%s for <font color="%s"><b>%s gold</b></font> (%dh)?\nDeposit now: %s gold.',
		OnlineUi.Hex(colorOf(row)), OnlineUi.EscapeRich(nameOf(row)), count, OnlineUi.Hex(GOLD), commas(price), sell.Hours, commas(deposit)),
		"LIST", function()
			waiting = true
			waitingSince = os.clock()
			OnlineClient.Send("ExchangeSell", spec, price, sell.Hours)
			OnlineUi.Sound("ui_click")
			redraw()
		end)
end

local function buildSell(page: Frame)
	label(page, "YOUR BAG", UDim2.fromOffset(0, 0), UDim2.fromOffset(200, 16), { TextColor3 = GOLD, TextSize = 12, Font = Enum.Font.GothamBlack })
	label(page, "Right-click or drag from your inventory too", UDim2.fromOffset(120, 0), UDim2.fromOffset(280, 16), { TextColor3 = SUB, TextSize = 11, Font = Enum.Font.GothamMedium, TextXAlignment = Enum.TextXAlignment.Right })
	sell.Grid = UiKit.Create("Frame", { Position = UDim2.fromOffset(0, 22), Size = UDim2.fromOffset(400, 250), BackgroundTransparency = 1, Parent = page })
	label(page, "MATERIALS & CONSUMABLES", UDim2.fromOffset(0, 280), UDim2.fromOffset(300, 16), { TextColor3 = GOLD, TextSize = 12, Font = Enum.Font.GothamBlack })
	sell.Stacks = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 300),
		Size = UDim2.new(0, 400, 1, -300),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = page,
	}, {
		UiKit.Corner(4),
		UiKit.Padding(4),
		UiKit.Create("UIGridLayout", { CellSize = UDim2.fromOffset(190, 26), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
	})

	local right = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(424, 0),
		Size = UDim2.new(1, -424, 1, 0),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		Parent = page,
	}, { UiKit.Corner(4) })
	OnlineUi.Well(right)
	sell.Count = label(right, "", UDim2.new(1, -220, 0, 10), UDim2.fromOffset(204, 16), { TextColor3 = SUB, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Right })
	sell.Empty = label(right, "Pick an item from your bag, or a stack of materials, to put it up for sale.\n\nSoulbound gear (quest rewards, raid armour, Mythics) can't be sold.", UDim2.fromOffset(30, 80), UDim2.new(1, -60, 0, 120), {
		TextColor3 = SUB, TextSize = 14, TextWrapped = true, Font = Enum.Font.GothamMedium, TextXAlignment = Enum.TextXAlignment.Center,
	})
	local form = UiKit.Create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = right })
	sell.Form = form
	sell.Preview = UiKit.Create("Frame", { Position = UDim2.fromOffset(18, 36), Size = UDim2.fromOffset(60, 60), BackgroundTransparency = 1, Parent = form })
	sell.Name = label(form, "", UDim2.fromOffset(90, 40), UDim2.new(1, -110, 0, 24), { TextSize = 19, Font = Enum.Font.GothamBlack, TextTruncate = Enum.TextTruncate.AtEnd })
	sell.Sub = label(form, "", UDim2.fromOffset(90, 66), UDim2.new(1, -110, 0, 18), { TextSize = 12, TextColor3 = SUB, Font = Enum.Font.GothamMedium })

	-- quantity (stacks)
	sell.QtyRow = UiKit.Create("Frame", { Position = UDim2.fromOffset(18, 108), Size = UDim2.new(1, -36, 0, 30), BackgroundTransparency = 1, Parent = form })
	label(sell.QtyRow, "QUANTITY", UDim2.fromOffset(0, 0), UDim2.fromOffset(110, 30), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamBlack })
	sell.QtyBox = textBox(sell.QtyRow, UDim2.fromOffset(110, 0), UDim2.fromOffset(100, 30), "1")
	sell.QtyBox.FocusLost:Connect(function()
		if sell.Spec and sell.Spec.Kind ~= "Item" then
			local n = math.clamp(digits(sell.QtyBox.Text) or 1, 1, math.max(stackHave(sell.Spec.Kind, sell.Spec.Id), 1))
			sell.Spec.N = n
			sell.QtyBox.Text = tostring(n)
			quote()
			redraw()
		end
	end)
	OnlineUi.Button({ Position = UDim2.fromOffset(218, 0), Size = UDim2.fromOffset(60, 30), Text = "MAX", TextSize = 12, Parent = sell.QtyRow }, false, function()
		if sell.Spec and sell.Spec.Kind ~= "Item" then
			sell.Spec.N = math.max(stackHave(sell.Spec.Kind, sell.Spec.Id), 1)
			sell.QtyBox.Text = tostring(sell.Spec.N)
			quote()
			redraw()
		end
	end)

	-- price
	label(form, "BUYOUT", UDim2.fromOffset(18, 148), UDim2.fromOffset(110, 34), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamBlack })
	sell.PriceBox = textBox(form, UDim2.fromOffset(128, 148), UDim2.fromOffset(170, 34), "price in gold")
	sell.PriceBox.TextSize = 16
	sell.PriceBox.TextColor3 = GOLD
	coin(form, UDim2.fromOffset(304, 155), 20)
	sell.PriceBox:GetPropertyChangedSignal("Text"):Connect(function()
		local n = digits(sell.PriceBox.Text)
		sell.Price = if n then math.floor(n) else nil
		if tab == "Sell" then
			redraw()
		end
	end)
	sell.PriceBox.FocusLost:Connect(function()
		if sell.Price then
			sell.PriceBox.Text = commas(sell.Price)
		end
	end)
	sell.SuggestLabel = label(form, "", UDim2.fromOffset(128, 186), UDim2.fromOffset(200, 18), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamMedium })
	sell.SuggestButton = OnlineUi.Button({ Position = UDim2.fromOffset(330, 184), Size = UDim2.fromOffset(60, 22), Text = "USE", TextSize = 11, Parent = form }, false, function()
		if sell.Suggest then
			sell.PriceBox.Text = commas(sell.Suggest)
		end
	end)

	-- duration
	label(form, "DURATION", UDim2.fromOffset(18, 216), UDim2.fromOffset(110, 30), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamBlack })
	sell.Durations = {}
	for i, h in Exchange.Durations do
		sell.Durations[h] = OnlineUi.Button({
			Position = UDim2.fromOffset(128 + (i - 1) * 78, 216),
			Size = UDim2.fromOffset(72, 30),
			Text = `{h} HOURS`,
			TextSize = 11,
			Parent = form,
		}, false, function()
			sell.Hours = h
			redraw()
		end)
	end
	sell.Summary = label(form, "", UDim2.fromOffset(18, 258), UDim2.new(1, -36, 0, 60), {
		RichText = true, TextWrapped = true, TextSize = 13, Font = Enum.Font.GothamMedium, TextYAlignment = Enum.TextYAlignment.Top,
	})
	-- history
	local hist = UiKit.Create("Frame", { Position = UDim2.fromOffset(18, 326), Size = UDim2.new(1, -36, 0, 78), BackgroundTransparency = 1, Parent = form })
	label(hist, "RECENT SALES", UDim2.fromOffset(0, 0), UDim2.fromOffset(200, 14), { TextColor3 = GOLD, TextSize = 11, Font = Enum.Font.GothamBlack })
	sell.HistCaption = label(hist, "", UDim2.fromOffset(0, 16), UDim2.new(0.45, 0, 0, 60), { TextColor3 = SUB, TextSize = 11, TextWrapped = true, Font = Enum.Font.GothamMedium, TextYAlignment = Enum.TextYAlignment.Top })
	sell.Spark = UiKit.Create("Frame", { Position = UDim2.new(0.45, 10, 0, 4), Size = UDim2.new(0.55, -10, 1, -4), BackgroundTransparency = 1, ClipsDescendants = true, Parent = hist })
	sell.ListButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.fromOffset(240, 42),
		Text = "LIST ON THE AGORA",
		TextSize = 15,
		Parent = form,
	}, true, function()
		if sell.ListButton:GetAttribute("Enabled") then
			list()
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- MY LISTINGS and MAILBOX
----------------------------------------------------------------------------------------------------

local mine: any = {}
local mail: any = {}

local STATE_TEXT = { Active = "Active", Pending = "Listing...", Expired = "Expired", Unknown = "..." }

local function claimRow(parent: Instance, i: number, row: any, buttonText: string?, onButton: (() -> ())?, line2: string, line2Color: Color3?)
	local frame = UiKit.Create("Frame", {
		LayoutOrder = i,
		Size = UDim2.new(1, -8, 0, 50),
		BackgroundColor3 = if i % 2 == 0 then Color3.fromRGB(30, 25, 25) else Color3.fromRGB(36, 30, 28),
		BackgroundTransparency = 0.15,
		Parent = parent,
	}, { UiKit.Corner(4) })
	local display = { Kind = row.Kind, Item = row.Item, StackId = row.StackId, Count = row.Count }
	local cell = iconCell(frame, 40, display, UDim2.fromOffset(5, 5))
	cell.MouseEnter:Connect(function()
		showTip(display, cell)
	end)
	cell.MouseLeave:Connect(hideTip)
	local count = if row.Kind ~= "Item" and row.Count then `  ×{row.Count}` else ""
	label(frame, (if row.Kind then nameOf(display) else "Listing") .. count, UDim2.fromOffset(54, 6), UDim2.new(0.5, -54, 0, 20), {
		TextColor3 = colorOf(display), TextSize = 14, TextTruncate = Enum.TextTruncate.AtEnd,
	})
	label(frame, line2, UDim2.fromOffset(54, 26), UDim2.new(0.62, -54, 0, 18), { TextColor3 = line2Color or SUB, TextSize = 12, Font = Enum.Font.GothamMedium, RichText = true, TextTruncate = Enum.TextTruncate.AtEnd })
	if row.Price then
		label(frame, commas(row.Price), UDim2.new(0.62, 0, 0, 0), UDim2.new(0.16, 0, 1, 0), { TextColor3 = GOLD, TextSize = 15, Font = Enum.Font.GothamBlack, TextXAlignment = Enum.TextXAlignment.Right })
		coin(frame, UDim2.new(0.78, 4, 0.5, -8), 16)
	end
	if buttonText and onButton then
		OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -8, 0.5, 0),
			Size = UDim2.fromOffset(110, 32),
			Text = buttonText,
			TextSize = 13,
			Parent = frame,
		}, buttonText == "COLLECT", onButton)
	end
end

local function drawMine()
	clear(mine.List)
	local rows = exState and exState.Mine or {}
	mine.Header.Text = `{exState and exState.Active or 0} / {Exchange.MaxListings} active listings`
	mine.Empty.Visible = #rows == 0
	for i, row in rows do
		local state = row.State
		local line2: string
		local color: Color3? = nil
		if state == "Active" then
			line2 = `{timeLeft(row.Expires)} left · deposit {commas(row.Deposit)} · {row.Hours or "?"}h listing`
		elseif state == "Pending" then
			line2 = "Listing in progress..."
			color = GOLD
		else
			line2 = STATE_TEXT[state] or tostring(state)
		end
		claimRow(mine.List, i, row, if state == "Active" then "CANCEL" else nil, function()
			confirm(string.format("Take <b>%s</b> off the Exchange?\nIt returns through your mailbox; the deposit of %s gold is kept.", OnlineUi.EscapeRich(nameOf(row)), commas(row.Deposit)), "CANCEL IT", function()
				waiting = true
				waitingSince = os.clock()
				OnlineClient.Send("ExchangeCancel", row.Id)
			end)
		end, line2, color)
	end
end

local function drawMail()
	clear(mail.List)
	local rows = exState and exState.Mail or {}
	mail.Empty.Visible = #rows == 0
	mail.All.Visible = #rows > 1
	for i, row in rows do
		local line2: string
		local color = SUB
		if row.Role == "S" and row.State == "Sold" then
			line2 = string.format('Sold to %s · <font color="%s"><b>+%s gold</b></font> (tax %s, deposit back)',
				OnlineUi.EscapeRich(tostring(row.BuyerName or "?")), OnlineUi.Hex(GREEN), commas(row.Gold), commas(row.Tax))
		elseif row.Role == "S" then
			line2 = if row.State == "Expired" then "Expired: unsold, it comes back to you"
				elseif row.State == "Void" then `Never listed: it comes back to you{if (row.Gold or 0) > 0 then ` with the deposit ({commas(row.Gold)})` else ""}`
				else "Cancelled: it comes back to you"
		else
			line2 = `Bought from {tostring(row.SellerName or "?")}`
			color = GOLD
		end
		claimRow(mail.List, i, row, "COLLECT", function()
			waiting = true
			waitingSince = os.clock()
			OnlineClient.Send("ExchangeCollect", row.Id)
			OnlineUi.Sound("ui_click")
		end, line2, color)
	end
end

local function buildList(page: Frame, store: any, title: string, empty: string)
	store.Header = label(page, title, UDim2.fromOffset(0, 0), UDim2.new(1, -200, 0, 20), { TextColor3 = GOLD, TextSize = 13, Font = Enum.Font.GothamBlack })
	store.List = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 1, -28),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = page,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }) })
	store.Empty = label(page, empty, UDim2.fromOffset(0, 120), UDim2.new(1, 0, 0, 40), { TextColor3 = SUB, TextSize = 14, Font = Enum.Font.GothamMedium, TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = true })
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

function redraw()
	if not window then
		return
	end
	local inv = OnlineClient.Get("Inventory")
	local goldNow = type(inv) == "table" and tonumber(inv.Gold) or (exState and exState.Gold) or 0
	goldLabel.Text = commas(goldNow)
	local n = exState and exState.MailCount or mailCount
	tabs.Mail.Text = if n > 0 then `MAILBOX ({n})` else "MAILBOX"
	tabs.Mine.Text = `MY LISTINGS ({exState and exState.Active or 0})`
	if not window.Visible then
		return
	end
	if tab == "Browse" then
		drawBrowseHistory()
	elseif tab == "Sell" then
		drawSell()
	elseif tab == "Mine" then
		drawMine()
	elseif tab == "Mail" then
		drawMail()
	end
	for _, fn in refreshers do
		fn()
	end
end

-- Inventory hooks (InventoryUi): while SELL is open, right-click / drag a bag item picks it.
local hooked = false
local function inside(frame: GuiObject, point: Vector2): boolean
	local p, s = frame.AbsolutePosition, frame.AbsoluteSize
	return point.X >= p.X and point.Y >= p.Y and point.X <= p.X + s.X and point.Y <= p.Y + s.Y
end
local function onDrop(kind: string, key: any, _item: any, point: Vector2?): boolean
	if not (ExchangeUi.IsOpen() and tab == "Sell") or kind ~= "Bag" or not point or not inside(window, point) then
		return false
	end
	selectBag(key)
	return true
end
local function onContext(kind: string, key: any, _item: any): boolean
	if not (ExchangeUi.IsOpen() and tab == "Sell") or kind ~= "Bag" then
		return false
	end
	selectBag(key)
	return true
end
local HINT = "Right-click or drag to the Exchange: sell"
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
				table.insert(handlers, 1, fn)
			elseif not on and at then
				table.remove(handlers, at)
			end
		end
	end
	if on then
		inv.HintSuffix = HINT
	elseif inv.HintSuffix == HINT then
		inv.HintSuffix = nil
	end
end

function ExchangeUi.Toggle(open: boolean?)
	if open == nil then
		open = not window.Visible
	end
	if open then
		-- the server decides (town / broker); it answers "Exchange" { Open = true }
		OnlineClient.Send("ExchangeOpen")
		return
	end
	if window.Visible then
		window.Visible = false
		dialog.Visible = false
		hideTip()
		hook(false)
		OnlineUi.Sound("ui_click")
	end
end

local function show()
	if not window.Visible then
		window.Visible = true
		OnlineUi.Sound("ui_click")
		hook(true)
		if not results then
			runSearch(1)
		end
		-- by a broker: closes past its range; opened elsewhere in town: closes once the hero wanders off (and it
		-- closes the vendor / stash windows: no stacking)
		StationWindows.Opened("Exchange", { NpcId = "AgoraBroker", OnlyNpc = true, Range = Exchange.BrokerRange, FallbackRange = 70 }, function()
			ExchangeUi.Toggle(false)
		end, ExchangeUi.IsOpen)
	end
	selectTab(tab)
end

local function build()
	gui = OnlineUi.Gui("OnlineExchange", 12)
	window = OnlineUi.Window({
		Name = "AgoraExchange",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, -50), -- centred in the screen above the hotbar (it used to cover it)
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820, 100)
	OnlineUi.Title(window, "AGORA EXCHANGE")
	OnlineUi.CloseButton(window, function()
		ExchangeUi.Toggle(false)
	end)
	label(window, "The market of every hero, in every city", UDim2.fromOffset(270, 20), UDim2.fromOffset(330, 18), { TextColor3 = SUB, TextSize = 12, Font = Enum.Font.GothamMedium })
	coin(window, UDim2.new(1, -230, 0, 17), 22)
	goldLabel = label(window, "0", UDim2.new(1, -204, 0, 14), UDim2.fromOffset(150, 28), { TextColor3 = GOLD, TextSize = 18, Font = Enum.Font.GothamBlack })

	local tabDefs = { { "Browse", "BROWSE" }, { "Sell", "SELL" }, { "Mine", "MY LISTINGS" }, { "Mail", "MAILBOX" } }
	for i, def in tabDefs do
		tabs[def[1]] = OnlineUi.Button({
			Position = UDim2.fromOffset(20 + (i - 1) * 176, 60),
			Size = UDim2.fromOffset(168, 32),
			Text = def[2],
			TextSize = 13,
			Parent = window,
		}, false, function()
			selectTab(def[1])
		end)
	end
	OnlineUi.Rule(window, WIDTH - 40, UDim2.new(0.5, 0, 0, 100))
	for _, def in tabDefs do
		pages[def[1]] = UiKit.Create("Frame", {
			Name = def[1],
			Position = UDim2.fromOffset(20, 112),
			Size = UDim2.new(1, -40, 1, -128),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = window,
		})
	end
	buildBrowse(pages.Browse)
	buildSell(pages.Sell)
	buildList(pages.Mine, mine, "MY LISTINGS", "Nothing listed. Use SELL to put gear or materials up for sale.")
	buildList(pages.Mail, mail, "MAILBOX", "Your mailbox is empty. Sales, purchases and returned items arrive here.")
	mail.All = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, -4),
		Size = UDim2.fromOffset(150, 28),
		Text = "COLLECT ALL",
		TextSize = 13,
		Visible = false,
		Parent = pages.Mail,
	}, true, function()
		waiting = true
		waitingSince = os.clock()
		OnlineClient.Send("ExchangeCollect", "all")
		OnlineUi.Sound("ui_click")
	end)
	buildDialog()

	-- the stack tooltip (items use ItemTooltip)
	local tipGui = OnlineUi.Gui("OnlineExchangeTip", 60)
	stackTip = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(260, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.05,
		Visible = false,
		Parent = tipGui,
	}, { UiKit.Corner(4), UiKit.Stroke(OnlineUi.GoldDeep, 1), UiKit.Padding(10) })
	stackTipText = label(stackTip, "", UDim2.new(), UDim2.new(1, 0, 0, 0), {
		AutomaticSize = Enum.AutomaticSize.Y, RichText = true, TextWrapped = true, TextSize = 13, Font = Enum.Font.GothamMedium,
		TextYAlignment = Enum.TextYAlignment.Top,
	})
	OnlineUi.PassThrough(tipGui)
end

----------------------------------------------------------------------------------------------------
-- HUD mail chip
----------------------------------------------------------------------------------------------------

local function buildChip()
	local hud = OnlineUi.Gui("OnlineExchangeMail", 6)
	mailChip = UiKit.Create("TextButton", {
		Name = "ExchangeMailChip",
		Position = UDim2.fromOffset(16, 194),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = hud,
	}, { UiKit.Corner(6), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })
	OnlineUi.Plate(mailChip, GOLD)
	mailChipLabel = UiKit.Label({
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		RichText = true,
		Text = "",
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextColor3 = Color3.new(1, 1, 1),
		Parent = mailChip,
	})
	mailChip.Activated:Connect(function()
		ExchangeUi.Toggle(true)
		tab = "Mail"
	end)
end

local function placeChip()
	local inWorld = OnlineClient.InWorld() or player:GetAttribute("InWorld") == true
	mailChip.Visible = mailCount > 0 and inWorld and not ExchangeUi.IsOpen()
	if not mailChip.Visible then
		return
	end
	mailChipLabel.Text = string.format('<font color="%s">◆ AGORA MAIL</font>  %d waiting', OnlineUi.Hex(GOLD), mailCount)
	-- under the Season Pass button (and the Finder chip when it shows)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local passGui = playerGui and playerGui:FindFirstChild("OnlinePassButton")
	local pass = passGui and passGui:FindFirstChild("PassButton")
	local finderGui = playerGui and playerGui:FindFirstChild("OnlineFinderChip")
	local finder = finderGui and finderGui:FindFirstChild("FinderChip")
	local base = if pass and pass:IsA("GuiObject") and pass.Visible then pass.Position else UDim2.fromOffset(16, 128)
	local offset = if finder and finder:IsA("GuiObject") and finder.Visible then 64 else 32
	mailChip.Position = UDim2.new(base.X.Scale, base.X.Offset, base.Y.Scale, base.Y.Offset + offset)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function ExchangeUi.Start()
	build()
	buildChip()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Exchange" and type(data) == "table" then
			exState = data
			mailCount = tonumber(data.MailCount) or 0
			if data.Open == true then
				show()
			end
			redraw()
			placeChip()
		elseif kind == "ExchangeMail" and type(data) == "table" then
			mailCount = tonumber(data.Count) or 0
			placeChip()
			if window.Visible then
				redraw()
			end
		elseif kind == "ExchangeResults" and type(data) == "table" then
			results = data
			if type(data.Query) == "table" then
				query.Page = data.Page or 1
			end
			drawResults()
			drawBrowseHistory()
		elseif kind == "ExchangeHistory" and type(data) == "table" and typeof(data.Key) == "string" then
			histories[data.Key] = { At = os.clock(), Data = data }
			if data.Suggest and sell.Spec then
				sell.Suggest = data.Suggest
				if not sell.Price and sell.PriceBox and not sell.PriceBox:IsFocused() then
					sell.PriceBox.Text = commas(data.Suggest)
				end
			end
			redraw()
		elseif kind == "ExchangeDone" and type(data) == "table" then
			waiting = false
			if data.Ok then
				if data.Action == "Sell" then
					sell.Spec = nil
					sell.Price = nil
					sell.PriceBox.Text = ""
					OnlineUi.Sound("obol_pickup")
					results = nil
				elseif data.Action == "Buy" then
					OnlineUi.Sound("obol_pickup")
					runSearch(query.Page)
				elseif data.Action == "Collect" then
					OnlineUi.Sound("obol_pickup")
				end
			elseif data.Action == "Buy" and data.Id then
				runSearch(query.Page)
			end
			redraw()
		elseif kind == "ExchangeSold" then
			OnlineUi.Sound("obol_pickup")
		elseif kind == "OpenScreen" and type(data) == "table" and data.Screen == "Exchange" then
			ExchangeUi.Toggle(true)
		elseif kind == "Professions" and type(data) == "table" then
			profState = data
			if window.Visible then
				redraw()
			end
		elseif kind == "Inventory" and window.Visible then
			redraw()
		elseif kind == "InWorld" and data ~= true then
			ExchangeUi.Toggle(false)
			placeChip()
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local ok, pressed = pcall(Keybinds.Pressed, "Exchange", input.KeyCode)
		if ok and pressed and OnlineUi.InWorld() then
			ExchangeUi.Toggle()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(1)
			placeChip()
			if waiting and os.clock() - waitingSince > 10 then
				waiting = false -- the answer got lost (rate limit): never leave the buttons dead
				redraw()
			end
			if window.Visible and (tab == "Mine" or tab == "Browse") and not dialog.Visible then
				-- time left ticks
				if tab == "Mine" then
					drawMine()
				end
			end
		end
	end)
end

return ExchangeUi
