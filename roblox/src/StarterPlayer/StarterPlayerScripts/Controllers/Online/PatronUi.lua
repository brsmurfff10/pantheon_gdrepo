-- Pantheon Online patron gods (ONLINE.md "Patrons"; rules in Shared/Online/Patrons, server Online/PatronService).
--  * The PATRON window: one card per god of the hero's class (Classes[class].Champions): portrait medallion, name and
--    epithet, the GIFT (the champion's passive, or its patron passive), the class abilities it FAVOURS (+15% damage /
--    healing, -10% cooldown; equipped ones marked ●), its ★ signature ability if any, and CHAMPION FORM. PLEDGE asks to
--    confirm, then sends PatronPledge(championId); changing a patron shows its gold cost (free in Studio).
--  * Opened by: the level-25 prompt ("PatronReady": a banner + the HUD chip), the ★ PATRON HUD chip (in the world,
--    level 25+, no patron yet), the PATRON row of the Abilities window's class panel (PatronUi.BuildRow), and Ithra's
--    shrine dialog (OnlineEvent "OpenScreen" { Screen = "Patron" }).
--  * "PatronPledged": the window closes and a banner names the god ("KHEPRI ANSWERS").
-- State: OnlineEvent "Patron" { Class, Level, PledgeLevel, Patron | false, Patrons, ChangeCost, Free }; "Abilities"
-- (the equipped loadout, for the ● marks). Asks PatronGet when opened.
-- Public: Start, Open, Close, Toggle, IsOpen, Get, BuildRow(parent, position, width) -> Frame, Changed (Signal).

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions")) :: any
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions")) :: any
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Classes = require(Shared:WaitForChild("Online"):WaitForChild("Classes")) :: any
local Patrons = require(Shared:WaitForChild("Online"):WaitForChild("Patrons")) :: any
local Codex = require(Shared:WaitForChild("Online"):WaitForChild("Codex")) :: any
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold

local PatronUi = {}
PatronUi.Changed = Signal.new() -- () whenever the patron state changes

local player = Players.LocalPlayer

local W, H = 1120, 560
local CARD_GAP = 16

local gui: ScreenGui
local backdrop: TextButton
local window: Frame
local subtitle: TextLabel
local cardHolder: Frame
local confirmBox: Frame
local confirmText: TextLabel
local confirmButton: TextButton
local hudGui: ScreenGui
local hudChip: TextButton
local bannerGui: ScreenGui
local open = false
local state: any = nil
local pending: string? = nil
local rows: { () -> () } = {}

----------------------------------------------------------------------------------------------------
-- State helpers
----------------------------------------------------------------------------------------------------

local function abilitiesState(): any
	local data = OnlineClient.Get("Abilities")
	return if type(data) == "table" then data else nil
end

local function heroClass(): string?
	if type(state) == "table" and Classes.IsValid(state.Class) then
		return state.Class
	end
	local a = abilitiesState()
	if a and Classes.IsValid(a.Class) then
		return a.Class
	end
	return nil
end

local function level(): number
	if type(state) == "table" and type(state.Level) == "number" then
		return state.Level
	end
	local a = abilitiesState()
	if a and type(a.Level) == "number" then
		return a.Level
	end
	local attr = player:GetAttribute("OnlineLevel")
	return if type(attr) == "number" then attr else 1
end

local function patron(): string?
	if type(state) == "table" and typeof(state.Patron) == "string" then
		return state.Patron
	end
	if type(state) ~= "table" then
		local a = abilitiesState()
		if a and typeof(a.Patron) == "string" then
			return a.Patron
		end
	end
	return nil
end

function PatronUi.Get(): any
	return state
end

local function equipped(abilityId: string): boolean
	local a = abilitiesState()
	local loadout = a and a.Loadout
	if type(loadout) ~= "table" then
		return false
	end
	for _, id in loadout do
		if id == abilityId then
			return true
		end
	end
	return false
end

local function championName(id: string?): string
	local def = id and ChampionDefinitions[id]
	return if def then def.DisplayName or id :: string else tostring(id)
end

----------------------------------------------------------------------------------------------------
-- The window
----------------------------------------------------------------------------------------------------

local function closeConfirm()
	pending = nil
	if confirmBox then
		confirmBox.Visible = false
	end
end

local function askPledge(championId: string)
	local current = patron()
	pending = championId
	local name = championName(championId)
	local cost = if type(state) == "table" then tonumber(state.ChangeCost) or 0 else 0
	local free = type(state) == "table" and state.Free == true
	confirmText.Text = if current
		then string.format(
			"Break your pledge to %s and pledge yourself to %s, %s?\n%s",
			championName(current),
			name,
			Patrons.Epithet(championId),
			if free or cost <= 0 then "Free (Studio)." else string.format("The gods want %s gold for their hurt feelings. Only at the shrine of Helios' Rest (or in a town).", OnlineUi.Commas(cost))
		)
		else string.format(
			"Pledge yourself to %s, %s?\nYour %s gains their gift, their favour and their form. You can change it later at the shrine, for gold.",
			name,
			Patrons.Epithet(championId),
			(Classes.Get(heroClass()) or {}).DisplayName or "hero"
		)
	confirmButton.Text = string.format("PLEDGE TO %s", string.upper(name))
	confirmBox.Visible = true
end

local function line(parent: Instance, order: number, text: string, props: { [string]: any }?): TextLabel
	local p = props or {}
	p.LayoutOrder = order
	p.Size = UDim2.new(1, 0, 0, 0)
	p.AutomaticSize = Enum.AutomaticSize.Y
	p.Text = text
	p.Font = p.Font or Enum.Font.Gotham
	p.TextSize = p.TextSize or 14
	p.TextColor3 = p.TextColor3 or Theme.Subtext
	p.TextWrapped = true
	p.RichText = true
	p.TextXAlignment = Enum.TextXAlignment.Left
	p.TextYAlignment = Enum.TextYAlignment.Top
	p.Parent = parent
	return UiKit.Label(p)
end

local function buildCard(championId: string, index: number, count: number)
	local def = ChampionDefinitions[championId] or {}
	local look = def.Appearance or {}
	local accent = look.Accent or GOLD
	local current = patron()
	local mine = current == championId
	local canPledge = level() >= Patrons.Level
	local cardW = math.floor((W - 48 - (count - 1) * CARD_GAP) / count)
	local card = UiKit.Create("Frame", {
		Name = championId,
		Position = UDim2.fromOffset((index - 1) * (cardW + CARD_GAP), 0),
		Size = UDim2.new(0, cardW, 1, 0),
		BackgroundColor3 = if mine then Color3.fromRGB(44, 36, 28) else OnlineUi.Cell,
		Parent = cardHolder,
	}, { UiKit.Corner(3) })
	OnlineUi.Plate(card, if mine then GOLD else accent)
	-- the god's colours at the top
	UiKit.Create("Frame", {
		Size = UDim2.new(1, 0, 0, 120),
		BackgroundColor3 = look.Trim or Theme.PanelLight,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		UiKit.Corner(3),
		UiKit.Create("UIGradient", {
			Color = ColorSequence.new(accent, look.Trim or Theme.Panel),
			Rotation = 90,
			Transparency = NumberSequence.new(0.2, 1),
		}),
	})
	OnlineUi.Medallion(card, 92, championId, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 14) })
	if mine then
		local chip = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(10, 10),
			Size = UDim2.fromOffset(104, 20),
			BackgroundColor3 = GOLD,
			Parent = card,
		}, { UiKit.Corner(5) })
		UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "★ YOUR PATRON", TextSize = 10, TextColor3 = OnlineUi.Ink, Font = Enum.Font.GothamBlack, Parent = chip })
	end
	local nameLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 112),
		Size = UDim2.new(1, 0, 0, 28),
		Text = string.upper(def.DisplayName or championId),
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Parent = card,
	})
	OnlineUi.Ornament.GoldText(nameLabel)
	UiKit.Label({
		Position = UDim2.fromOffset(0, 140),
		Size = UDim2.new(1, 0, 0, 16),
		Text = Patrons.Epithet(championId),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = accent:Lerp(Color3.new(1, 1, 1), 0.35),
		Parent = card,
	})
	OnlineUi.Rule(card, cardW - 60, UDim2.new(0.5, 0, 0, 166))

	local body = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 178),
		Size = UDim2.new(1, -24, 1, -178 - 62),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		Parent = card,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 5) }) })
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	local gift = Patrons.Gift(championId)
	if gift then
		line(body, nextOrder(), string.format('<font color="%s">◆ %s: %s</font>', OnlineUi.Hex(GOLD), "PASSIVE", string.upper(OnlineUi.EscapeRich(gift.Name))), { Font = Enum.Font.GothamBlack, TextSize = 13 })
		line(body, nextOrder(), OnlineUi.EscapeRich(gift.Description), { TextColor3 = Theme.Text })
	end
	-- the class abilities it favours
	local favoured = {}
	local signature = {}
	for _, entry in Codex.ForClass(heroClass() or "") do
		if entry.Champion == championId and AbilityDefinitions[entry.Id] then
			local name = OnlineUi.EscapeRich(AbilityDefinitions[entry.Id].DisplayName or entry.Id)
			if entry.Signature then
				table.insert(signature, name)
			end
			table.insert(favoured, (if equipped(entry.Id) then "● " else "") .. name)
		end
	end
	line(body, nextOrder(), string.format('<font color="%s">★ FAVOURED</font>  <font color="%s">+%d%% damage / healing, -%d%% cooldown</font>', OnlineUi.Hex(GOLD), OnlineUi.Hex(Theme.Subtext), math.floor(Patrons.FavouredDamage * 100 + 0.5), math.floor(Patrons.FavouredCooldown * 100 + 0.5)), { Font = Enum.Font.GothamBlack, TextSize = 13 })
	line(body, nextOrder(), if #favoured > 0 then table.concat(favoured, ",  ") else "None of your class's abilities.", { TextColor3 = Theme.Text })
	if #signature > 0 then
		line(body, nextOrder(), string.format('<font color="%s">★ SIGNATURE</font>  %s (only with %s as your patron)', OnlineUi.Hex(Color3.fromRGB(255, 220, 140)), table.concat(signature, ", "), championName(championId)), { TextColor3 = Theme.Text })
	end
	line(body, nextOrder(), string.format('<font color="%s">⚔ CHAMPION FORM</font>', OnlineUi.Hex(GOLD)), { Font = Enum.Font.GothamBlack, TextSize = 13 })
	line(body, nextOrder(), string.format(
		"Casting your Ultimate turns you into %s for %d s: +%d%% damage, +%d%% move speed.",
		championName(championId),
		Patrons.Form.Duration,
		math.floor(Patrons.Form.Damage * 100 + 0.5),
		math.floor(Patrons.Form.MoveSpeed * 100 + 0.5)
	), { TextColor3 = Theme.Text })

	local button = OnlineUi.Button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.new(1, -28, 0, 42),
		Text = "",
		TextSize = 15,
		Parent = card,
	}, true, function()
		if not canPledge or mine then
			return
		end
		OnlineUi.Sound("ui_click")
		askPledge(championId)
	end)
	if mine then
		button.Text = "YOUR PATRON"
		OnlineUi.SetEnabled(button, false)
	elseif not canPledge then
		button.Text = string.format("UNLOCKS AT LEVEL %d", Patrons.Level)
		OnlineUi.SetEnabled(button, false)
	elseif current then
		local cost = if type(state) == "table" then tonumber(state.ChangeCost) or 0 else 0
		button.Text = if cost > 0 then string.format("CHANGE  ·  %s ●", OnlineUi.Commas(cost)) else "CHANGE PATRON"
		OnlineUi.SetEnabled(button, true)
	else
		button.Text = "PLEDGE"
		OnlineUi.SetEnabled(button, true)
	end
end

local function redraw()
	if not window then
		return
	end
	for _, child in cardHolder:GetChildren() do
		child:Destroy()
	end
	local classId = heroClass()
	local class = Classes.Get(classId)
	local current = patron()
	if not class then
		subtitle.Text = "Choose a class first."
		return
	end
	if level() < Patrons.Level then
		subtitle.Text = string.format("The gods of the %s answer at level %d. Here is who will be listening.", class.DisplayName, Patrons.Level)
	elseif current then
		subtitle.Text = string.format("Your %s is pledged to %s, %s. A new pledge is made at the shrine of Helios' Rest.", class.DisplayName, championName(current), Patrons.Epithet(current))
	else
		subtitle.Text = string.format("Pledge your %s to one god of your calling: their gift becomes yours, their echoes answer you harder, and your Ultimate wears their shape.", class.DisplayName)
	end
	local options = Patrons.Options(classId)
	for index, championId in options do
		buildCard(championId, index, #options)
	end
end

local function build()
	gui = OnlineUi.Gui("OnlinePatron", 38) -- over the abilities (35), dialog (36) and talents (37), under the game menu (40)
	gui.Enabled = false
	backdrop = UiKit.Create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		AutoButtonColor = false,
		Text = "",
		Parent = gui,
	})
	window = OnlineUi.Window({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		Parent = backdrop,
	})
	UiKit.AutoScale(window, 740)
	OnlineUi.Title(window, "PATRON GODS", UDim2.fromOffset(24, 16))
	subtitle = UiKit.Label({
		Position = UDim2.fromOffset(24, 56),
		Size = UDim2.new(1, -96, 0, 32),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = window,
	})
	OnlineUi.CloseButton(window, function()
		PatronUi.Close()
	end)
	cardHolder = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(24, 100),
		Size = UDim2.new(1, -48, 1, -124),
		BackgroundTransparency = 1,
		Parent = window,
	})
	-- the confirmation
	confirmBox = UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.35,
		Active = true,
		Visible = false,
		ZIndex = 20,
		Parent = window,
	}, { UiKit.Corner(12) })
	local panel = OnlineUi.Window({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(560, 230),
		ZIndex = 21,
		Parent = confirmBox,
	})
	OnlineUi.Title(panel, "A PLEDGE", UDim2.fromOffset(22, 14))
	confirmText = UiKit.Label({
		Position = UDim2.fromOffset(22, 56),
		Size = UDim2.new(1, -44, 0, 96),
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = Theme.Text,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = panel,
	})
	confirmButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -18),
		Size = UDim2.fromOffset(300, 44),
		Text = "PLEDGE",
		TextSize = 15,
		Parent = panel,
	}, true, function()
		local id = pending
		if not id then
			return
		end
		closeConfirm()
		OnlineUi.Sound("ui_aspect")
		OnlineClient.Send("PatronPledge", id)
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -18),
		Size = UDim2.fromOffset(120, 44),
		Text = "CANCEL",
		TextSize = 15,
		Parent = panel,
	}, false, closeConfirm)
end

function PatronUi.IsOpen(): boolean
	return open
end

function PatronUi.Open()
	if not gui then
		return
	end
	local wasOpen = open
	open = true
	closeConfirm()
	if bannerGui then
		bannerGui:ClearAllChildren() -- the "gods are listening" banner would sit over the window
	end
	if not wasOpen then
		window.Visible = false -- shown again below: the window pops in (Ornament.PopOnShow)
	end
	gui.Enabled = true
	window.Visible = true
	redraw()
	OnlineClient.Send("PatronGet")
end

function PatronUi.Close()
	open = false
	closeConfirm()
	if gui then
		gui.Enabled = false
	end
end

function PatronUi.Toggle(value: boolean?)
	local target = if value == nil then not open else value
	if target then
		PatronUi.Open()
	else
		PatronUi.Close()
	end
end

----------------------------------------------------------------------------------------------------
-- The answer banner, the HUD chip
----------------------------------------------------------------------------------------------------

local function banner(title: string, sub: string, color: Color3)
	if not bannerGui then
		bannerGui = OnlineUi.Gui("OnlinePatronBanner", 39)
		OnlineUi.PassThrough(bannerGui)
	end
	bannerGui:ClearAllChildren()
	local holder = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.3),
		Size = UDim2.fromOffset(900, 110),
		BackgroundTransparency = 1,
		Parent = bannerGui,
	})
	local glow = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(40, 4),
		BackgroundColor3 = color,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Parent = holder,
	}, { UiKit.Create("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0), NumberSequenceKeypoint.new(1, 1) }) }) })
	local titleLabel = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 60),
		Text = title,
		Font = Enum.Font.GothamBlack,
		TextSize = 50,
		TextTransparency = 1,
		Parent = holder,
	})
	OnlineUi.Ornament.GoldText(titleLabel, true)
	UiKit.Create("UIStroke", { Color = OnlineUi.Ink, Thickness = 3, Transparency = 1, Parent = titleLabel })
	local subLabel = UiKit.Label({
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 22),
		Text = sub,
		Font = Enum.Font.GothamMedium,
		TextSize = 18,
		TextColor3 = color:Lerp(Color3.new(1, 1, 1), 0.5),
		TextTransparency = 1,
		Parent = holder,
	})
	local scale = UiKit.Create("UIScale", { Scale = 1.4, Parent = holder })
	local fast = TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	TweenService:Create(scale, fast, { Scale = 1 }):Play()
	TweenService:Create(titleLabel, fast, { TextTransparency = 0 }):Play()
	TweenService:Create(titleLabel:FindFirstChildOfClass("UIStroke") :: UIStroke, fast, { Transparency = 0.2 }):Play()
	TweenService:Create(subLabel, TweenInfo.new(0.6), { TextTransparency = 0 }):Play()
	TweenService:Create(glow, TweenInfo.new(0.7, Enum.EasingStyle.Quart), { Size = UDim2.fromOffset(860, 4) }):Play()
	task.delay(3.2, function()
		if holder.Parent then
			local out = TweenInfo.new(0.6)
			TweenService:Create(titleLabel, out, { TextTransparency = 1 }):Play()
			TweenService:Create(subLabel, out, { TextTransparency = 1 }):Play()
			TweenService:Create(glow, out, { BackgroundTransparency = 1 }):Play()
			task.delay(0.7, function()
				holder:Destroy()
			end)
		end
	end)
end

local function refreshHud()
	if not hudChip then
		return
	end
	local show = OnlineClient.InWorld() and heroClass() ~= nil and level() >= Patrons.Level and patron() == nil
	hudChip.Visible = show
end

local function buildHud()
	hudGui = OnlineUi.Gui("OnlinePatronChip", 6)
	hudChip = UiKit.Create("TextButton", {
		Name = "PatronChip",
		Position = UDim2.fromOffset(16, 156),
		Size = UDim2.fromOffset(0, 26),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = OnlineUi.Panel,
		BackgroundTransparency = 0.2,
		AutoButtonColor = false,
		Font = Enum.Font.GothamBlack,
		Text = "★ PLEDGE A PATRON GOD",
		TextSize = 13,
		TextColor3 = GOLD,
		Visible = false,
		Parent = hudGui,
	}, {
		UiKit.Corner(6),
		UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	OnlineUi.Plate(hudChip, GOLD)
	hudChip.Activated:Connect(function()
		OnlineUi.Sound("ui_click")
		PatronUi.Open()
	end)
	-- a slow pulse so it is noticed
	task.spawn(function()
		while hudChip.Parent do
			if hudChip.Visible then
				hudChip.TextTransparency = 0.25 + math.sin(os.clock() * 3) * 0.25
			end
			task.wait(0.05)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- The PATRON row (AbilitiesUi's class panel)
----------------------------------------------------------------------------------------------------

-- A compact row: the patron's medallion, "PATRON" and its name (or when it unlocks), and a button that opens the
-- window. Refreshes itself on every patron / abilities change.
function PatronUi.BuildRow(parent: Instance, position: UDim2, width: number): Frame
	local row = UiKit.Create("Frame", {
		Name = "PatronRow",
		Position = position,
		Size = UDim2.fromOffset(width, 28),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	local holder = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 1),
		Size = UDim2.fromOffset(26, 26),
		BackgroundTransparency = 1,
		Parent = row,
	})
	UiKit.Label({
		Position = UDim2.fromOffset(34, 0),
		Size = UDim2.new(1, -34 - 100, 0, 11),
		Text = "★ PATRON",
		Font = Enum.Font.GothamBlack,
		TextSize = 9,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = row,
	})
	local name = UiKit.Label({
		Position = UDim2.fromOffset(34, 12),
		Size = UDim2.new(1, -34 - 100, 0, 15),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	local button = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(96, 22),
		Text = "PATRON",
		TextSize = 10,
		Parent = row,
	}, false, function()
		OnlineUi.Sound("ui_click")
		PatronUi.Open()
	end)
	local function refresh()
		if not row.Parent then
			return
		end
		for _, child in holder:GetChildren() do
			child:Destroy()
		end
		local id = patron()
		OnlineUi.Medallion(holder, 26, id, {})
		if id then
			name.Text = championName(id) -- the epithet is on the cards; the row is narrow
			name.TextColor3 = Color3.fromRGB(255, 236, 196)
			button.Text = "PATRON"
		elseif level() >= Patrons.Level then
			name.Text = "Not pledged: choose a god"
			name.TextColor3 = Theme.Warning
			button.Text = "PLEDGE"
		else
			name.Text = string.format("Unlocks at level %d", Patrons.Level)
			name.TextColor3 = Theme.Subtext
			button.Text = "PATRONS"
		end
	end
	table.insert(rows, refresh)
	refresh()
	return row
end

local function refreshRows()
	for i = #rows, 1, -1 do
		local ok = pcall(rows[i])
		if not ok then
			table.remove(rows, i)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function PatronUi.Start()
	build()
	buildHud()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Patron" then
			state = if type(data) == "table" then data else nil
			if open then
				redraw()
			end
			refreshHud()
			refreshRows()
			PatronUi.Changed:Fire()
		elseif kind == "Abilities" then
			if open then
				redraw()
			end
			refreshHud()
			refreshRows()
		elseif kind == "PatronPledged" then
			if type(data) == "table" and typeof(data.Champion) == "string" then
				local def = ChampionDefinitions[data.Champion]
				local color = def and def.Appearance and def.Appearance.Accent or GOLD
				PatronUi.Close()
				banner(string.format("%s ANSWERS", string.upper(championName(data.Champion))), string.format("Your patron god: %s, %s", championName(data.Champion), Patrons.Epithet(data.Champion)), color)
			end
		elseif kind == "PatronReady" then
			-- after the LEVEL UP banner (and its achievement card) has cleared the same spot
			task.delay(3.5, function()
				if not open then
					banner("THE GODS ARE LISTENING", "Level 25: pledge yourself to a patron god (★ PATRON)", GOLD)
				end
			end)
			refreshHud()
		elseif kind == "OpenScreen" then
			if type(data) == "table" and data.Screen == "Patron" then
				PatronUi.Open()
			end
		elseif kind == "InWorld" then
			refreshHud()
			if data ~= true then
				PatronUi.Close()
			end
		end
	end)
	player:GetAttributeChangedSignal("OnlineLevel"):Connect(refreshHud)
	OnlineClient.Send("PatronGet")
end

return PatronUi
