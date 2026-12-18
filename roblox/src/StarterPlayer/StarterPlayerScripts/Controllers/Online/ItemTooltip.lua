-- Pantheon Online (ONLINE.md "Client"): the item tooltip every Online panel shares.
--   ItemTooltip.Show(item, anchor, compareItem?, hint?)   anchor = a GuiObject (shown beside it) or a Vector2 screen point
--   ItemTooltip.Hide()
-- The card: rarity-coloured name (Shared/Online/ItemNames, else the base's name) over a rarity glow, rarity + slot, base,
-- item level, the implicit, the affixes with tier pips, the legendary power, and a hint line. With compareItem, a
-- second card labelled EQUIPPED sits beside it and the main card lists the stat changes equipping would make (green
-- gains, red losses).

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))

local Theme = UiKit.Theme

-- the bag / equipment (set progress), read lazily so the tooltip never waits on OnlineClient
local onlineClient: any = nil
local function setInventory(): any
	if onlineClient == nil then
		local module = script.Parent:FindFirstChild("OnlineClient")
		local ok, result = false, nil
		if module then
			ok, result = pcall(require, module)
		end
		onlineClient = if ok and type(result) == "table" then result else false
	end
	return if onlineClient then onlineClient.Get("Inventory") else nil
end
local ItemTooltip = {}

local player = Players.LocalPlayer
local WIDTH = 290
local GAP = 10

local gui: ScreenGui? = nil
local holder: Frame
local scale: UIScale
local mainCard: Frame
local compareCard: Frame
local shownItem: any = nil
local shownAnchor: any = nil
local token = 0

local place: (anchor: any) -> ()

local function line(parent: Instance, order: number, props: { [string]: any }): TextLabel
	props.LayoutOrder = order
	props.Size = props.Size or UDim2.new(1, 0, 0, 0)
	props.AutomaticSize = Enum.AutomaticSize.Y
	props.TextWrapped = true
	props.RichText = true
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextSize = props.TextSize or 13
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.Parent = parent
	return UiKit.Label(props)
end

local function divider(parent: Instance, order: number, color: Color3)
	UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		Parent = parent,
	}, {
		UiKit.Create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
		-- a small diamond at the middle of the rule
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(5, 5),
			Rotation = 45,
			BackgroundColor3 = color,
			BackgroundTransparency = 0.15,
			BorderSizePixel = 0,
		}),
	})
end

local function newCard(name: string): Frame
	local card = UiKit.Create("Frame", {
		Name = name,
		Size = UDim2.fromOffset(WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(30, 24, 22),
		BackgroundTransparency = 0.04,
		Parent = holder,
	}, {
		UiKit.Corner(3),
		UiKit.Stroke(Theme.PanelStroke, 1.5),
		-- parchment-dark: warm at the top, lapis-black at the foot (Ui/Ornament)
		UiKit.Create("UIGradient", { Color = OnlineUi.Ornament.Body, Rotation = 90 }),
	})
	return card
end

-- Fills a card with the item's lines; `deltas` (the compare lines) go at the bottom of the main card.
local function fill(card: Frame, item: any, header: string?, deltas: { string }?, hint: string?)
	for _, child in card:GetChildren() do
		if not child:IsA("UICorner") and not child:IsA("UIStroke") and not child:IsA("UIGradient") then
			child:Destroy()
		end
	end
	local rarity = item.Rarity or "Common"
	local color = OnlineUi.RarityColor(rarity)
	local rank = OnlineUi.RarityRank(rarity)
	local stroke = card:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = color
		stroke.Transparency = if rank >= 4 then 0 else 0.35
		stroke.Thickness = if rank >= 4 then 2 else 1.5
	end

	-- the rarity glow behind the title
	UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 64),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		ZIndex = 0,
		Parent = card,
	}, {
		UiKit.Corner(3),
		UiKit.Create("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, if rank >= 4 then 0.35 else 0.6),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}),
	})

	local body = UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = card,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
		UiKit.Create("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
	})
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	if header then
		line(body, nextOrder(), { Text = header, Font = Enum.Font.GothamBlack, TextSize = 10, TextColor3 = Theme.Subtext })
	end
	local name = line(body, nextOrder(), {
		Text = OnlineUi.EscapeRich(OnlineUi.ItemName(item)),
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = color,
	})
	name.TextStrokeColor3 = OnlineUi.Ink
	name.TextStrokeTransparency = 0.4
	name.FontFace = OnlineUi.Display
	local slotText = OnlineUi.SlotLabel(item.Slot)
	line(body, nextOrder(), {
		Text = string.format("%s %s", rarity, slotText),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = color:Lerp(Theme.Text, 0.35),
	})
	local baseName = OnlineUi.BaseName(item)
	if baseName ~= OnlineUi.ItemName(item) then
		line(body, nextOrder(), { Text = OnlineUi.EscapeRich(baseName), TextSize = 12, TextColor3 = Theme.Subtext })
	end
	line(body, nextOrder(), {
		Text = string.format('Item Level <font color="%s"><b>%s</b></font>', OnlineUi.Hex(Theme.Text), tostring(item.ItemLevel or "?")),
		TextSize = 12,
		TextColor3 = Theme.Subtext,
	})
	-- soulbound (Shared/Online/Exchange.IsBound): no Exchange, trade or guild bank
	local exchange = OnlineUi.SharedModule("Exchange")
	if type(exchange) == "table" and type(exchange.IsBound) == "function" then
		local okBound, bound, why = pcall(exchange.IsBound, item)
		if okBound and bound then
			line(body, nextOrder(), {
				Text = "◆ " .. string.upper(tostring(why or "Soulbound")),
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextColor3 = Color3.fromRGB(200, 150, 255),
			})
		end
	end

	-- implicit
	if type(item.Implicit) == "table" and item.Implicit.Id ~= nil then
		divider(body, nextOrder(), color)
		line(body, nextOrder(), {
			Text = OnlineUi.EscapeRich(OnlineUi.DescribeAffix(item.Implicit.Id, item.Implicit.Value)),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = Theme.Text,
		})
	end

	-- affixes, each with its tier pips on the right
	local affixes = type(item.Affixes) == "table" and item.Affixes or {}
	if #affixes > 0 then
		divider(body, nextOrder(), color)
		for _, affix in affixes do
			if type(affix) == "table" then
				local row = UiKit.Create("Frame", {
					LayoutOrder = nextOrder(),
					Size = UDim2.new(1, 0, 0, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					BackgroundTransparency = 1,
					Parent = body,
				})
				local tiers = OnlineUi.AffixTierCount(affix.Id)
				local tier = math.clamp(math.floor(tonumber(affix.Tier) or 0), 0, tiers)
				local pipsWidth = tiers * 7
				UiKit.Label({
					Size = UDim2.new(1, -(pipsWidth + 8), 0, 0),
					AutomaticSize = Enum.AutomaticSize.Y,
					Text = '<font color="#8C96FF">◆</font> ' .. OnlineUi.EscapeRich(OnlineUi.DescribeAffix(affix.Id, affix.Value)),
					RichText = true,
					TextWrapped = true,
					Font = Enum.Font.GothamMedium,
					TextSize = 13,
					TextColor3 = Color3.fromRGB(160, 180, 255),
					TextXAlignment = Enum.TextXAlignment.Left,
					Parent = row,
				})
				local pips = UiKit.Create("Frame", {
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, 0, 0, 4),
					Size = UDim2.fromOffset(pipsWidth, 7),
					BackgroundTransparency = 1,
					Parent = row,
				}, {
					UiKit.Create("UIListLayout", {
						FillDirection = Enum.FillDirection.Horizontal,
						HorizontalAlignment = Enum.HorizontalAlignment.Right,
						Padding = UDim.new(0, 2),
					}),
				})
				for index = 1, tiers do
					UiKit.Create("Frame", {
						LayoutOrder = index,
						Size = UDim2.fromOffset(5, 5),
						Rotation = 45,
						BackgroundColor3 = if index <= tier then OnlineUi.Gold else Theme.PanelLight,
						BorderSizePixel = 0,
						Parent = pips,
					})
				end
			end
		end
	end

	-- legendary power
	local powerName, powerText = OnlineUi.Legendary(item)
	if powerName then
		divider(body, nextOrder(), color)
		line(body, nextOrder(), {
			Text = string.format("◆ %s", OnlineUi.EscapeRich(powerName)),
			Font = Enum.Font.GothamBlack,
			TextSize = 13,
			TextColor3 = OnlineUi.RarityColors.Legendary,
		})
		if powerText then
			line(body, nextOrder(), {
				Text = OnlineUi.EscapeRich(powerText),
				Font = Enum.Font.GothamMedium,
				TextSize = 12,
				TextColor3 = Color3.fromRGB(255, 200, 140),
			})
		end
	end

	-- set piece: the set's name and progress (pieces you wear), each piece, and its 2 / 4 piece bonuses (ItemSets)
	local ItemSets = OnlineUi.SharedModule("ItemSets")
	local set = ItemSets and type(item.Set) == "string" and ItemSets.Get(item.Set)
	if set then
		local inv = setInventory()
		local equipment = type(inv) == "table" and type(inv.Equipment) == "table" and inv.Equipment or {}
		local worn: { [string]: boolean } = {}
		for _, equippedItem in equipment do
			if type(equippedItem) == "table" and equippedItem.Set == set.Id then
				worn[equippedItem.Slot] = true
			end
		end
		local count = ItemSets.Counts(equipment)[set.Id] or 0
		local setColor = OnlineUi.RarityColors.Set or set.Color
		divider(body, nextOrder(), setColor)
		line(body, nextOrder(), {
			Text = string.format("◆ %s  (%d/%d)", OnlineUi.EscapeRich(set.Name), count, set.PieceCount or 0),
			Font = Enum.Font.GothamBlack,
			TextSize = 13,
			TextColor3 = setColor,
		})
		local pieces = {}
		for slot, pieceName in set.Pieces do
			table.insert(pieces, { Slot = slot, Name = pieceName })
		end
		table.sort(pieces, function(x, y)
			return x.Name < y.Name
		end)
		for _, piece in pieces do
			local on = worn[piece.Slot] == true
			line(body, nextOrder(), {
				Text = (if on then "● " else "· ") .. OnlineUi.EscapeRich(piece.Name),
				TextSize = 11,
				TextColor3 = if on then setColor else Theme.Subtext,
			})
		end
		for _, row in ItemSets.Describe(set.Id, count) do
			line(body, nextOrder(), {
				Text = string.format("(%d) %s", row.Pieces, OnlineUi.EscapeRich(table.concat(row.Lines, "\n     "))),
				Font = Enum.Font.GothamBold,
				TextSize = 12,
				TextColor3 = if row.Active then Color3.fromRGB(150, 255, 175) else Theme.Subtext,
			})
		end
		if set.Class then
			line(body, nextOrder(), { Text = `{set.Class} set: its bonuses only work for a {set.Class}.`, TextSize = 10, TextColor3 = Theme.Subtext })
		end
	end

	-- the Forge's marks (CraftService): reforges (and the affix they bind) and tempers
	local rerolls = tonumber(item.Rerolls)
	local tempers = tonumber(item.Upgrades)
	if rerolls or tempers then
		local parts = {}
		if rerolls then
			table.insert(parts, string.format("Reforged %d× (affix %d bound)", rerolls, tonumber(item.RerollIndex) or 0))
		end
		if tempers then
			table.insert(parts, string.format("Tempered %d×", tempers))
		end
		line(body, nextOrder(), { Text = table.concat(parts, "  ·  "), TextSize = 11, TextColor3 = Color3.fromRGB(255, 170, 90) })
	end

	if deltas and #deltas > 0 then
		divider(body, nextOrder(), Theme.Subtext)
		line(body, nextOrder(), { Text = "IF EQUIPPED", Font = Enum.Font.GothamBlack, TextSize = 10, TextColor3 = Theme.Subtext })
		for _, text in deltas do
			line(body, nextOrder(), { Text = text, Font = Enum.Font.GothamBold, TextSize = 12 })
		end
	end

	if hint and hint ~= "" then
		line(body, nextOrder(), { Text = hint, Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = Theme.Subtext })
	end
end

-- Stat changes from swapping `equipped` for `item`, as rich-text lines (gains first).
local function compareLines(item: any, equipped: any): { string }
	local new = OnlineUi.ItemStats(item)
	local old = OnlineUi.ItemStats(equipped)
	local keys: { string } = {}
	local seen = {}
	for _, key in OnlineUi.StatOrder do
		if new[key] or old[key] then
			table.insert(keys, key)
			seen[key] = true
		end
	end
	local extra = {}
	for _, sheet in { new, old } do
		for key in sheet do
			if not seen[key] then
				seen[key] = true
				table.insert(extra, key)
			end
		end
	end
	table.sort(extra)
	for _, key in extra do
		table.insert(keys, key)
	end
	local gains, losses = {}, {}
	for _, key in keys do
		local delta = (new[key] or 0) - (old[key] or 0)
		if math.abs(delta) > 1e-6 then
			local good = delta > 0
			local text
			if string.sub(key, 1, 5) == "Proc:" then
				text = string.format("%s %s", if good then "Gain" else "Lose", OnlineUi.StatLabel(key))
			else
				text = OnlineUi.StatValue(key, delta) .. " " .. OnlineUi.StatLabel(key)
			end
			local color = if good then Theme.Good else Theme.Bad
			table.insert(if good then gains else losses, string.format('<font color="%s">%s %s</font>', OnlineUi.Hex(color), if good then "▲" else "▼", OnlineUi.EscapeRich(text)))
		end
	end
	for _, text in losses do
		table.insert(gains, text)
	end
	if #gains == 0 then
		table.insert(gains, string.format('<font color="%s">No stat change</font>', OnlineUi.Hex(Theme.Subtext)))
	end
	return gains
end

local function ensureGui()
	if gui then
		return
	end
	gui = OnlineUi.Gui("OnlineTooltip", 46) -- over the Online windows and the game menu
	holder = UiKit.Create("Frame", {
		Name = "Tooltip",
		Size = UDim2.fromOffset(WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Top,
			Padding = UDim.new(0, 8),
		}),
	})
	scale = UiKit.Create("UIScale", { Parent = holder })
	-- AutomaticSize settles after the cards fill (a frame later): re-place whenever the measured size changes
	holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if holder.Visible and shownItem then
			place(shownAnchor)
		end
	end)
	mainCard = newCard("Item")
	mainCard.LayoutOrder = 1
	compareCard = newCard("Equipped")
	compareCard.LayoutOrder = 2
end

place = function(anchor: any)
	local layer = gui :: ScreenGui
	local screen = layer.AbsoluteSize
	local size = holder.AbsoluteSize
	local x, y
	if typeof(anchor) == "Instance" and anchor:IsA("GuiObject") then
		local offset = anchor.AbsolutePosition
		local ancestor = anchor:FindFirstAncestorWhichIsA("ScreenGui")
		if ancestor and not ancestor.IgnoreGuiInset then
			offset += Vector2.new(0, game:GetService("GuiService"):GetGuiInset().Y)
		end
		x = offset.X + anchor.AbsoluteSize.X + GAP
		if x + size.X > screen.X - 8 then
			x = offset.X - GAP - size.X
		end
		y = offset.Y
	else
		local point = if typeof(anchor) == "Vector2" then anchor else UserInputService:GetMouseLocation()
		x = point.X + 18
		if x + size.X > screen.X - 8 then
			x = point.X - 18 - size.X
		end
		y = point.Y - size.Y - 12
		if y < 8 then
			y = point.Y + 24
		end
	end
	x = math.clamp(x, 8, math.max(8, screen.X - size.X - 8))
	y = math.clamp(y, 8, math.max(8, screen.Y - size.Y - 8))
	holder.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
end

function ItemTooltip.Show(item: any, anchor: any, compareItem: any?, hint: string?)
	if type(item) ~= "table" then
		ItemTooltip.Hide()
		return
	end
	ensureGui()
	token += 1
	local mine = token
	shownItem = item
	local viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	scale.Scale = math.clamp(viewport.Y / 820, 0.65, 1.2)
	local comparing = type(compareItem) == "table" and compareItem ~= item and compareItem.Guid ~= item.Guid
	fill(mainCard, item, nil, if comparing then compareLines(item, compareItem) else nil, hint)
	compareCard.Visible = comparing
	if comparing then
		fill(compareCard, compareItem, "EQUIPPED", nil, nil)
	end
	shownAnchor = anchor
	holder.Visible = true
	place(anchor)
	task.defer(function()
		if mine == token and holder.Visible then
			place(anchor)
		end
	end)
end

function ItemTooltip.Hide()
	token += 1
	shownItem = nil
	if holder then
		holder.Visible = false
	end
end

function ItemTooltip.IsShowing(item: any?): boolean
	return holder ~= nil and holder.Visible and (item == nil or shownItem == item)
end

function ItemTooltip.Start()
	ensureGui()
	-- Never left hanging when the world (and every panel that shows it) closes.
	player:GetAttributeChangedSignal("InWorld"):Connect(function()
		if player:GetAttribute("InWorld") ~= true then
			ItemTooltip.Hide()
		end
	end)
end

return ItemTooltip
