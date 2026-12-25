-- Pantheon Online: the Agora, the vanity shop (N, or the AGORA button under the HUD's top-left lines). Data:
-- Shared/Online/Cosmetics; server: Services/Online/CosmeticService; drawn on heroes by CosmeticFx.
--  * Tabs: Featured (today's discounted picks and a reset countdown), one per slot (Wings & Capes, Auras, Weapon
--    Trails, Footsteps: every cosmetic, owned ones first to equip), and Ambrosia (the Robux bundles).
--  * Cards: a small drawn icon in the cosmetic's colours, name, rarity, price (Ambrosia, gold, or how it's earned),
--    TRY ON and BUY / EQUIP / UNEQUIP. BUY asks for a second click to confirm. TRY ON hides the window and shows the
--    cosmetic on your own hero (CosmeticFx.Preview) with a bar to buy it or go back.
--  * The header shows your Ambrosia with GET MORE (the Ambrosia tab).
-- OnlineEvent read: "Cosmetics" { Ambrosia, Owned, Equipped, Day, Featured }, "CosmeticsNeedAmbrosia" { Need }.
-- OnlineAction sent: GetCosmetics, BuyCosmetic(id), EquipCosmetic(slot, id | ""), BuyBundle(bundleId).
-- API: ShopUi.Start(), ShopUi.Toggle(open?), ShopUi.Open(tab?)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local Cosmetics = require(Shared:WaitForChild("Online"):WaitForChild("Cosmetics"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local CosmeticFx = require(script.Parent:WaitForChild("CosmeticFx"))

local ShopUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local AMBROSIA = OnlineUi.Ambrosia
local GREEN = Color3.fromRGB(110, 230, 140)
local WIDTH, HEIGHT = 900, 600
local CARD_W, CARD_H = 196, 320
local CONFIRM_TIME = 5

local TABS = { "Featured", "Back", "Aura", "Trail", "Steps", "Ambrosia" }
local TAB_LABEL = {
	Featured = "Featured",
	Back = "Wings & Capes",
	Aura = "Auras",
	Trail = "Weapon Trails",
	Steps = "Footsteps",
	Ambrosia = "Get Ambrosia",
}

local state = { Ambrosia = 0, Owned = {} :: { [string]: boolean }, Equipped = {} :: { [string]: string }, Day = Cosmetics.Day(), Featured = {} :: { string } }
local gui: ScreenGui
local window: Frame
local grid: ScrollingFrame
local balanceLabel: TextLabel
local resetLabel: TextLabel
local tabButtons: { [string]: TextButton } = {}
local hudButton: TextButton
local previewBar: Frame
local previewLabel: TextLabel
local previewBuy: TextButton
local currentTab = "Featured"
local open = false
local previewing: any = nil
local confirming: { Id: string, Until: number }? = nil

----------------------------------------------------------------------------------------------------
-- Small drawings
----------------------------------------------------------------------------------------------------

local function diamond(parent: Instance, size: number, color: Color3, order: number?): Frame
	local holder = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		LayoutOrder = order or 0,
		Parent = parent,
	})
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.68, 0.68),
		Rotation = 45,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = holder,
	}, {
		UiKit.Corner(2),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(170, 120, 200)), Rotation = 45 }),
	})
	return holder
end

local function coin(parent: Instance, size: number, order: number?): Frame
	return UiKit.Create("Frame", {
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		LayoutOrder = order or 0,
		Parent = parent,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(OnlineUi.GoldDeep, 1.5) })
end

local function shape(parent: Instance, props: { [string]: any }, round: boolean?): Frame
	props.BorderSizePixel = 0
	props.AnchorPoint = props.AnchorPoint or Vector2.new(0.5, 0.5)
	props.Position = props.Position or UDim2.fromScale(0.5, 0.5)
	props.Parent = parent
	local children = {}
	if round then
		table.insert(children, UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }))
	end
	return UiKit.Create("Frame", props, children)
end

-- A little picture of the cosmetic in its own colours (no image assets needed).
local function drawIcon(parent: Instance, def: any)
	local c = def.Colors
	local slot, style = def.Slot, def.Style
	if slot == "Back" and style ~= "Cape" then
		local wide = style == "Butterfly"
		for _, side in { -1, 1 } do
			for i = 1, (if wide then 2 else 4) do
				local w = if wide then (if i == 1 then 34 else 26) else 12
				local h = if wide then (if i == 1 then 40 else 28) else 46 - i * 6
				local angle = if wide then (if i == 1 then 35 else 145) else 20 + i * 22
				shape(parent, {
					Position = UDim2.new(0.5, side * (16 + (if wide then 6 else i * 4)), 0.5, if wide then (if i == 1 then -10 else 14) else -6 + i * 3),
					Size = UDim2.fromOffset(w, h),
					Rotation = side * angle,
					BackgroundColor3 = if i == 1 or wide then c.Main else c.Main:Lerp(c.Accent, i / 5),
					BackgroundTransparency = if style == "Butterfly" or style == "Crystal" then 0.2 else 0,
				}, style ~= "Crystal" and style ~= "Bone")
			end
		end
		shape(parent, { Size = UDim2.fromOffset(10, 10), BackgroundColor3 = c.Accent }, true)
	elseif slot == "Back" then
		local cape = shape(parent, { Position = UDim2.fromScale(0.5, 0.52), Size = UDim2.fromOffset(44, 56), BackgroundColor3 = c.Main })
		UiKit.Create("UICorner", { CornerRadius = UDim.new(0, 8), Parent = cape })
		shape(cape, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 1), Size = UDim2.new(1, 0, 0, 7), BackgroundColor3 = c.Accent })
		for _, side in { -1, 1 } do
			shape(parent, { Position = UDim2.new(0.5, side * 16, 0.52, -26), Size = UDim2.fromOffset(9, 9), BackgroundColor3 = GOLD }, true)
		end
	elseif slot == "Aura" and style == "Halo" then
		local ring = shape(parent, { Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(56, 22), BackgroundTransparency = 1 }, true)
		UiKit.Stroke(c.Main, 4).Parent = ring
	elseif slot == "Aura" then
		local rng = Random.new(#def.Id * 31)
		for i = 1, 7 do
			local s = rng:NextInteger(6, 13)
			shape(parent, {
				Position = UDim2.new(0.5, rng:NextInteger(-30, 30), 0.5, rng:NextInteger(-26, 26)),
				Size = UDim2.fromOffset(s, if style == "Petals" then math.floor(s * 0.6) else s),
				Rotation = rng:NextInteger(0, 90),
				BackgroundColor3 = if i % 2 == 0 then c.Accent else c.Main,
			}, style ~= "Storm")
		end
	elseif slot == "Trail" then
		local bar = shape(parent, { Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(74, 14), Rotation = -32, BackgroundColor3 = Color3.new(1, 1, 1) }, true)
		UiKit.Create("UIGradient", {
			Color = if style == "Prism"
				then ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 110)),
					ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 240, 90)),
					ColorSequenceKeypoint.new(0.66, Color3.fromRGB(80, 200, 255)),
					ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 110, 255)),
				})
				else ColorSequence.new(c.Accent, c.Main),
			Transparency = NumberSequence.new(0, 0.85),
			Parent = bar,
		})
	else
		for i, offset in { { -10, 10 }, { 10, -10 } } do
			shape(parent, {
				Position = UDim2.new(0.5, offset[1], 0.5, offset[2]),
				Size = UDim2.fromOffset(13, 22),
				Rotation = 12,
				BackgroundColor3 = if i == 1 then c.Main else c.Accent,
			}, true)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Cards
----------------------------------------------------------------------------------------------------

local function priceRow(parent: Instance, def: any, position: UDim2)
	local row = UiKit.Create("Frame", {
		Position = position,
		Size = UDim2.new(1, -20, 0, 20),
		BackgroundTransparency = 1,
		Parent = parent,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 5),
		}),
	})
	if state.Owned[def.Id] then
		UiKit.Label({ Size = UDim2.fromOffset(120, 20), Text = "OWNED", TextSize = 14, TextColor3 = GREEN, TextXAlignment = Enum.TextXAlignment.Left, Parent = row })
		return
	end
	local currency, amount, discounted = Cosmetics.Price(def, state.Day)
	if not currency then
		UiKit.Label({
			Size = UDim2.new(1, 0, 0, 20),
			Text = if def.Unlock and def.Unlock.Kind == "Arena" then "Earned in the Coliseum" else "Earned in the world",
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = row,
		})
		return
	end
	if currency == "Ambrosia" then
		diamond(row, 16, AMBROSIA, 1)
	else
		coin(row, 13, 1)
	end
	UiKit.Label({
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 2,
		Text = OnlineUi.Commas(amount),
		TextSize = 16,
		TextColor3 = if currency == "Ambrosia" then AMBROSIA else GOLD,
		Parent = row,
	})
	if discounted then
		UiKit.Label({
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 20),
			LayoutOrder = 3,
			RichText = true,
			Text = `<s>{OnlineUi.Commas(def.Cost.Ambrosia)}</s>`,
			TextSize = 13,
			TextColor3 = Theme.Subtext,
			Parent = row,
		})
	end
end

local function canAfford(def: any): boolean
	local currency, amount = Cosmetics.Price(def, state.Day)
	if currency == "Ambrosia" then
		return state.Ambrosia >= amount
	elseif currency == "Gold" then
		local profile = OnlineClient.Get("Profile")
		local gold = type(profile) == "table" and tonumber(profile.Gold) or 0
		return gold >= amount
	end
	return false
end

local refresh: () -> ()

local function buyOrEquip(def: any)
	if state.Owned[def.Id] then
		if state.Equipped[def.Slot] == def.Id then
			OnlineClient.Send("EquipCosmetic", def.Slot, "")
		else
			OnlineClient.Send("EquipCosmetic", def.Slot, def.Id)
		end
		OnlineUi.Sound("ui_click")
		return
	end
	local currency = Cosmetics.Price(def, state.Day)
	if not currency then
		return
	end
	if currency == "Ambrosia" and not canAfford(def) then
		ShopUi.Open("Ambrosia")
		return
	end
	if confirming and confirming.Id == def.Id and os.clock() < confirming.Until then
		confirming = nil
		OnlineClient.Send("BuyCosmetic", def.Id)
		OnlineUi.Sound("ui_click")
	else
		confirming = { Id = def.Id, Until = os.clock() + CONFIRM_TIME }
		refresh()
	end
end

local function actionText(def: any): (string, boolean, Color3?)
	if state.Owned[def.Id] then
		if state.Equipped[def.Slot] == def.Id then
			return "UNEQUIP", true, Theme.PanelLight
		end
		return "EQUIP", true, GREEN
	end
	local currency = Cosmetics.Price(def, state.Day)
	if not currency then
		return "LOCKED", false, nil
	end
	if confirming and confirming.Id == def.Id and os.clock() < confirming.Until then
		return "CONFIRM?", true, Color3.fromRGB(255, 150, 90)
	end
	if currency == "Ambrosia" and not canAfford(def) then
		return "GET AMBROSIA", true, GOLD -- calls to action are gold; magenta stays on the currency itself
	end
	return "BUY", canAfford(def), GOLD
end

local startPreview: (def: any) -> ()

local function card(def: any, order: number, featured: boolean)
	local rarity = OnlineUi.RarityColor(def.Rarity)
	local frame = UiKit.Create("Frame", {
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		LayoutOrder = order,
		Parent = grid,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(if state.Equipped[def.Slot] == def.Id then GREEN else rarity, if state.Equipped[def.Slot] == def.Id then 2 else 1)
	stroke.Transparency = if state.Equipped[def.Slot] == def.Id then 0 else 0.45
	stroke.Parent = frame
	-- the picture
	local art = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.new(1, -20, 0, 150),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		ClipsDescendants = true,
		Parent = frame,
	}, {
		UiKit.Corner(8),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(rarity:Lerp(Color3.new(0, 0, 0), 0.72), Color3.fromRGB(12, 10, 20)),
			Rotation = 90,
		}),
	})
	if def.Icon then
		UiKit.Create("ImageLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = def.Icon,
			ScaleType = Enum.ScaleType.Crop,
			Parent = art,
		}, { UiKit.Corner(8) })
	else
		drawIcon(art, def)
	end
	if featured and not state.Owned[def.Id] then
		UiKit.Label({
			Position = UDim2.fromOffset(6, 5),
			Size = UDim2.fromOffset(60, 16),
			BackgroundTransparency = 0,
			BackgroundColor3 = Color3.fromRGB(255, 120, 80),
			Text = `-{math.floor(Cosmetics.FeaturedDiscount * 100)}%`,
			TextSize = 12,
			TextColor3 = OnlineUi.Ink,
			Parent = art,
		}, nil).BackgroundTransparency = 0
	end
	if state.Equipped[def.Slot] == def.Id then
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -6, 0, 5),
			Size = UDim2.fromOffset(70, 16),
			Text = "WEARING",
			TextSize = 11,
			TextColor3 = GREEN,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = art,
		})
	end
	UiKit.Label({
		Position = UDim2.fromOffset(10, 166),
		Size = UDim2.new(1, -20, 0, 18),
		Text = def.Name,
		TextSize = 15,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(10, 184),
		Size = UDim2.new(1, -20, 0, 14),
		Text = `{string.upper(def.Rarity == "Magic" and "Uncommon" or def.Rarity)} · {Cosmetics.SlotLabels[def.Slot]}`,
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextColor3 = rarity,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(10, 200),
		Size = UDim2.new(1, -20, 0, 46),
		Text = if def.Unlock and not state.Owned[def.Id] then Cosmetics.SourceText(def) else def.Description,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = frame,
	})
	priceRow(frame, def, UDim2.fromOffset(10, 250))
	OnlineUi.Button({
		Position = UDim2.new(0, 10, 1, -40),
		Size = UDim2.new(0.42, -10, 0, 30),
		Text = "TRY ON",
		TextSize = 12,
		Parent = frame,
	}, false, function()
		startPreview(def)
	end)
	local text, enabled, color = actionText(def)
	local action: TextButton
	action = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 1, -40),
		Size = UDim2.new(0.58, -6, 0, 30),
		Text = text,
		TextSize = 12,
		Parent = frame,
	}, true, function()
		if action:GetAttribute("Enabled") ~= false then
			buyOrEquip(def)
		end
	end)
	OnlineUi.SetEnabled(action, enabled, color)
	if color == Theme.PanelLight then
		action.TextColor3 = Theme.Text
	end
end

local function bundleCard(bundle: any, order: number, best: boolean)
	local frame = UiKit.Create("Frame", {
		BackgroundColor3 = OnlineUi.Cell,
		BackgroundTransparency = 0.1,
		LayoutOrder = order,
		Parent = grid,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(AMBROSIA, if best then 2 else 1)
	stroke.Transparency = if best then 0 else 0.5
	stroke.Parent = frame
	local art = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.new(1, -20, 0, 110),
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		Parent = frame,
	}, {
		UiKit.Corner(8),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(90, 40, 110), Color3.fromRGB(14, 10, 24)), Rotation = 90 }),
	})
	-- a pile of diamonds, bigger for bigger bundles
	local count = math.clamp(order + 1, 2, 7)
	local rng = Random.new(order * 13)
	for i = 1, count do
		local d = diamond(art, 18 + order * 3 + rng:NextInteger(-4, 4), AMBROSIA)
		d.AnchorPoint = Vector2.new(0.5, 0.5)
		d.Position = UDim2.new(0.5, (i - (count + 1) / 2) * 16 + rng:NextInteger(-4, 4), 0.55, rng:NextInteger(-12, 12))
	end
	if best then
		UiKit.Label({
			Position = UDim2.fromOffset(6, 5),
			Size = UDim2.fromOffset(84, 16),
			BackgroundTransparency = 0,
			BackgroundColor3 = AMBROSIA,
			Text = "BEST VALUE",
			TextSize = 11,
			TextColor3 = OnlineUi.Ink,
			Parent = art,
		}).BackgroundTransparency = 0
	end
	UiKit.Label({
		Position = UDim2.fromOffset(10, 128),
		Size = UDim2.new(1, -20, 0, 26),
		Text = `{OnlineUi.Commas(bundle.Ambrosia)}`,
		TextSize = 24,
		TextColor3 = AMBROSIA,
		Font = Enum.Font.GothamBlack,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(10, 156),
		Size = UDim2.new(1, -20, 0, 16),
		Text = if bundle.Bonus > 0 then `+{OnlineUi.Commas(bundle.Bonus)} bonus Ambrosia` else "Ambrosia",
		TextSize = 13,
		TextColor3 = if bundle.Bonus > 0 then GREEN else Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(10, 176),
		Size = UDim2.new(1, -20, 0, 16),
		Text = bundle.Name,
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	local live = bundle.ProductId and bundle.ProductId > 0
	local studio = RunService:IsStudio()
	local button = OnlineUi.Button({
		Position = UDim2.new(0, 10, 1, -44),
		Size = UDim2.new(1, -20, 0, 34),
		Text = if live then `R$ {OnlineUi.Commas(bundle.Robux)}` elseif studio then `R$ {bundle.Robux} (TEST)` else "COMING SOON",
		TextSize = 15,
		Parent = frame,
	}, true, function()
		if live or studio then
			OnlineClient.Send("BuyBundle", bundle.Id)
		end
	end)
	OnlineUi.SetEnabled(button, live or studio, GOLD)
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

local function clock(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d:%02d", seconds // 3600, (seconds % 3600) // 60, seconds % 60)
end

local function setGridMode(bundles: boolean)
	local layout = grid:FindFirstChildOfClass("UIGridLayout") :: UIGridLayout
	layout.CellSize = if bundles then UDim2.fromOffset(CARD_W, 252) else UDim2.fromOffset(CARD_W, CARD_H)
end

refresh = function()
	if not window then
		return
	end
	balanceLabel.Text = OnlineUi.Commas(state.Ambrosia)
	for tab, button in tabButtons do
		local on = tab == currentTab
		button.BackgroundColor3 = if on then GOLD else Theme.PanelLight
		button.TextColor3 = if on then OnlineUi.Ink else (if tab == "Ambrosia" then AMBROSIA else Theme.Text)
	end
	if not gui.Enabled then
		return
	end
	for _, child in grid:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	resetLabel.Visible = currentTab == "Featured"
	if currentTab == "Ambrosia" then
		setGridMode(true)
		for i, bundle in Cosmetics.Bundles do
			bundleCard(bundle, i, i == 4)
		end
		return
	end
	setGridMode(false)
	if currentTab == "Featured" then
		for i, id in Cosmetics.Featured(state.Day) do
			local def = Cosmetics.Get(id)
			if def then
				card(def, i, true)
			end
		end
		-- then what you own and can wear
		local order = 100
		for _, def in Cosmetics.List() do
			if state.Owned[def.Id] and not Cosmetics.IsFeatured(def.Id, state.Day) then
				order += 1
				card(def, order, false)
			end
		end
		return
	end
	local list = Cosmetics.List(currentTab)
	for i, def in list do
		-- owned first, then the shop, then the earned-only ones
		local rank = if state.Owned[def.Id] then 0 elseif def.Cost then 100 else 200
		card(def, rank + i, Cosmetics.IsFeatured(def.Id, state.Day) and not state.Owned[def.Id])
	end
end

local function setTab(tab: string)
	currentTab = tab
	confirming = nil
	grid.CanvasPosition = Vector2.zero
	refresh()
end

local function build()
	gui = OnlineUi.Gui("OnlineShop", 32)
	gui.Enabled = false
	window = OnlineUi.Window({
		Name = "Shop",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		Parent = gui,
	})
	UiKit.AutoScale(window, 760)
	OnlineUi.Title(window, "THE AGORA")
	UiKit.Label({
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.fromOffset(460, 16),
		Text = "Wings, capes, auras, trails and footsteps. Looks only: nothing here makes you stronger.",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		ShopUi.Toggle(false)
	end)

	-- balance
	local balance = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -54, 0, 14),
		Size = UDim2.fromOffset(290, 32),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.1,
		Parent = window,
	}, { UiKit.Corner(16), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	diamond(balance, 22, AMBROSIA).Position = UDim2.fromOffset(8, 5)
	balanceLabel = UiKit.Label({
		Position = UDim2.fromOffset(34, 0),
		Size = UDim2.fromOffset(120, 32),
		Text = "0",
		TextSize = 17,
		TextColor3 = AMBROSIA,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = balance,
	})
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -4, 0.5, 0),
		Size = UDim2.fromOffset(116, 26),
		Text = "GET MORE",
		TextSize = 12,
		Parent = balance,
	}, true, function()
		setTab("Ambrosia")
	end)

	-- tabs
	local tabs = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(16, 78),
		Size = UDim2.fromOffset(160, HEIGHT - 94),
		BackgroundTransparency = 1,
		Parent = window,
	}, { UiKit.Create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for i, tab in TABS do
		tabButtons[tab] = OnlineUi.Button({
			LayoutOrder = if tab == "Ambrosia" then 99 else i,
			Size = UDim2.new(1, 0, 0, 38),
			Text = string.upper(TAB_LABEL[tab]),
			TextSize = 13,
			Parent = tabs,
		}, false, function()
			setTab(tab)
		end)
		if tab == "Ambrosia" then
			UiKit.Create("Frame", { LayoutOrder = 98, Size = UDim2.new(1, 0, 0, 10), BackgroundTransparency = 1, Parent = tabs })
		end
	end
	resetLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -14),
		Size = UDim2.fromOffset(160, 34),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})

	grid = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(190, 78),
		Size = UDim2.new(1, -204, 1, -92),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = window,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD_W, CARD_H),
			CellPadding = UDim2.fromOffset(12, 12),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		UiKit.Create("UIPadding", { PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2) }),
	})

	-- try-on bar
	previewBar = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(560, 58),
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = gui,
	}, { UiKit.Corner(12) })
	UiKit.Stroke(GOLD, 1).Parent = previewBar
	UiKit.AutoScale(previewBar, 760)
	previewLabel = UiKit.Label({
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(1, -300, 1, 0),
		RichText = true,
		Text = "",
		TextSize = 15,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = previewBar,
	})
	previewBuy = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -150, 0.5, 0),
		Size = UDim2.fromOffset(130, 36),
		Text = "BUY",
		TextSize = 14,
		Parent = previewBar,
	}, true, function()
		local def = previewing
		if def then
			ShopUi.EndPreview()
			buyOrEquip(def)
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(130, 36),
		Text = "BACK TO SHOP",
		TextSize = 13,
		Parent = previewBar,
	}, false, function()
		ShopUi.EndPreview()
	end)
end

startPreview = function(def: any)
	previewing = def
	OnlineClient.Send("ShopFunnel", 2) -- the server keeps only the first preview of a shop visit
	CosmeticFx.Preview(def.Slot, def.Id)
	window.Visible = false
	gui.Enabled = true
	previewBar.Visible = true
	local currency, amount = Cosmetics.Price(def, state.Day)
	local price = if state.Owned[def.Id] then "You own it"
		elseif currency == "Ambrosia" then `{OnlineUi.Commas(amount)} Ambrosia`
		elseif currency == "Gold" then `{OnlineUi.Commas(amount)} gold`
		else "Earned in the world"
	previewLabel.Text = `Trying on <font color="{OnlineUi.Hex(OnlineUi.RarityColor(def.Rarity))}"><b>{OnlineUi.EscapeRich(def.Name)}</b></font>\n<font color="#A89C88" size="12">{price}. Move around to see it in action{if def.Slot == "Trail" then "; attack to see the trail" else ""}.</font>`
	local text, enabled, color = actionText(def)
	previewBuy.Text = if text == "CONFIRM?" then "BUY" else text
	OnlineUi.SetEnabled(previewBuy, enabled, color)
	if text == "LOCKED" then
		previewBuy.Visible = false
	else
		previewBuy.Visible = true
	end
end

function ShopUi.EndPreview()
	if previewing then
		CosmeticFx.Preview(previewing.Slot, nil)
	end
	previewing = nil
	if previewBar then
		previewBar.Visible = false
	end
	if window and open then
		window.Visible = true
		refresh()
	end
end

function ShopUi.Toggle(want: boolean?)
	if not gui then
		return
	end
	if want == nil then
		want = not open
	end
	if want and not OnlineClient.InWorld() then
		return
	end
	open = want == true
	if not open then
		if previewing then
			CosmeticFx.Preview(previewing.Slot, nil)
			previewing = nil
		end
		CosmeticFx.ClearPreview()
		previewBar.Visible = false
	end
	window.Visible = open
	gui.Enabled = open
	if open then
		confirming = nil
		state.Day = Cosmetics.Day()
		OnlineClient.Send("GetCosmetics")
		OnlineClient.Send("ShopFunnel", 1)
		refresh()
		OnlineUi.Sound("ui_click")
	end
end

function ShopUi.Open(tab: string?)
	if not open then
		ShopUi.Toggle(true)
	end
	if open and tab and TAB_LABEL[tab] then
		setTab(tab)
	end
end

----------------------------------------------------------------------------------------------------
-- HUD button
----------------------------------------------------------------------------------------------------

local function buildHud()
	local hud = OnlineUi.Gui("OnlineShopButton", 6)
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	hudButton = UiKit.Create("TextButton", {
		Name = "ShopButton",
		Position = if touch then UDim2.fromOffset(16, 100) else UDim2.fromOffset(16, 94),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.25,
		AutoButtonColor = false,
		RichText = true,
		Font = Enum.Font.GothamBold,
		Text = "",
		TextSize = 13,
		TextColor3 = OnlineUi.GoldPale,
		Visible = false,
		Parent = hud,
	}, {
		UiKit.Corner(6),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 28), PaddingRight = UDim.new(0, 10) }),
	})
	local stroke = UiKit.Stroke(AMBROSIA, 1)
	stroke.Transparency = 0.5
	stroke.Parent = hudButton
	OnlineUi.Chip(hudButton) -- the shared HUD chip (gold rim; magenta stays on the diamond)
	local icon = diamond(hudButton, 18, AMBROSIA)
	icon.Position = UDim2.new(0, -22, 0.5, -9)
	hudButton.Activated:Connect(function()
		ShopUi.Toggle()
	end)
end

local function keyName(): string
	local ok, key = pcall(Keybinds.Get, player, "Shop")
	return if ok and typeof(key) == "EnumItem" then key.Name else "N"
end

local function refreshHud()
	if hudButton then
		hudButton.Visible = OnlineClient.InWorld()
		hudButton.Text = `AGORA  <font color="#ffffff">{OnlineUi.Commas(state.Ambrosia)}</font>  <font color="#b8a98e">({keyName()})</font>`
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function ShopUi.Start()
	build()
	buildHud()
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Cosmetics" and type(data) == "table" then
			state.Ambrosia = tonumber(data.Ambrosia) or 0
			state.Owned = {}
			for _, id in (type(data.Owned) == "table" and data.Owned or {}) do
				state.Owned[id] = true
			end
			state.Equipped = type(data.Equipped) == "table" and data.Equipped or {}
			state.Day = tonumber(data.Day) or Cosmetics.Day()
			refresh()
			refreshHud()
			if previewing then
				startPreview(previewing) -- bought from the try-on bar: show the new state
			end
		elseif kind == "CosmeticsNeedAmbrosia" then
			ShopUi.Open("Ambrosia")
		elseif kind == "Profile" and open and not previewing then
			refresh() -- gold changed: gold prices
		end
	end)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local ok, pressed = pcall(Keybinds.Pressed, "Shop", input.KeyCode)
		if ok and pressed then
			ShopUi.Toggle()
		end
	end)
	-- the featured countdown, the confirm timeout and the HUD line
	task.spawn(function()
		while true do
			task.wait(0.5)
			if open and resetLabel then
				local left = (state.Day + 1) * 86400 - os.time()
				resetLabel.Text = `New featured picks in {clock(left)}`
				if left <= 0 then
					state.Day = Cosmetics.Day()
					refresh()
				end
			end
			if confirming and os.clock() >= confirming.Until then
				confirming = nil
				if open and not previewing then
					refresh()
				end
			end
			refreshHud()
		end
	end)
	OnlineClient.Send("GetCosmetics")
end

return ShopUi
