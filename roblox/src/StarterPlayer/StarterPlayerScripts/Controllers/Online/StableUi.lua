-- Pantheon Online stable (roblox/ONLINE.md "Mounts and Companions", project 4): the collection window for mounts and
-- companions. Key [ (Keybinds "Stable"), or the STABLE tab of the journal (J).
--  * Two tabs, MOUNTS and COMPANIONS: a grid of every one (owned in its rarity colour; locked ones dimmed with a lock,
--    favourites starred, the default mount / the companion at your side marked), each with a small 3D preview
--    (MountController.Preview / PetController.Preview in a ViewportFrame).
--  * The detail panel on the right: a large turning preview, name, rarity, the description, how to get it (Mounts
--    UnlockText), what it does (+60% speed in the open world / the companion's utility, level, XP and tier), and the
--    actions: RIDE (SetMount + Mount), SET DEFAULT, BUY (gold at the vendor, or Ambrosia for Agora mounts and
--    companions), FAVOURITE, SUMMON / SEND HOME (SetPet), RENAME (RenamePet: filtered by the server, once a minute).
--  * RANDOM FAVOURITE in the header: MountRandom on the mounts tab, PetRandom on the companions tab.
-- Reads OnlineEvent "Mounts" (MountService), "Pets" (PetService), "Cosmetics" (Ambrosia), "Inventory" / "Character"
-- (gold, level).
--   StableUi.Start()   StableUi.Toggle(open?, tab?)   ("Mounts" | "Pets")

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OnlineShared = Shared:WaitForChild("Online")
local Mounts = require(OnlineShared:WaitForChild("Mounts"))
local Pets = require(OnlineShared:WaitForChild("Pets"))
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local StableUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GOLD_DEEP = OnlineUi.GoldDeep
local INK = OnlineUi.Ink
local GOOD = Color3.fromRGB(110, 230, 120)
local AMBROSIA = OnlineUi.Ambrosia
local LOCKED = Color3.fromRGB(110, 104, 120)
local WINDOW = Vector2.new(980, 600)
local CARD = Vector2.new(136, 160)

local gui: ScreenGui
local window: Frame
local grid: ScrollingFrame
local detail: Frame
local headerCount: TextLabel
local randomButton: TextButton
local tabButtons: { [string]: TextButton } = {}
local currentTab = "Mounts"
local selected: { [string]: string? } = { Mounts = nil, Pets = nil }
local mountState: any = { Owned = {}, Mount = false, Favs = {} }
local petState: any = { Owned = {}, Pet = false, Favs = {}, RenameIn = 0 }
local ambrosia = 0
local bigPreview: { Camera: Camera, Center: Vector3, Distance: number, Height: number }? = nil
local previewAngle = 0
local started = false

----------------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------------

local function controller(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function gold(): number
	for _, kind in { "Inventory", "Character", "Profile" } do
		local source = OnlineClient.Get(kind)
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

local function ownsMount(id: string): boolean
	return type(mountState.Owned) == "table" and table.find(mountState.Owned, id) ~= nil
end

local function petEntry(id: string): any
	for _, entry in (if type(petState.Owned) == "table" then petState.Owned else {}) do
		if entry.Id == id then
			return entry
		end
	end
	return nil
end

local function isFav(list: any, id: string): boolean
	return type(list) == "table" and table.find(list, id) ~= nil
end

local function defs(): { any }
	return if currentTab == "Mounts" then Mounts.List() else Pets.List()
end

local function owned(id: string): boolean
	return if currentTab == "Mounts" then ownsMount(id) else petEntry(id) ~= nil
end

----------------------------------------------------------------------------------------------------
-- Previews
----------------------------------------------------------------------------------------------------

local function preview(viewport: ViewportFrame, id: string, kind: string, petLevel: number?): (Camera?, Vector3, number, number)
	local model: Model? = nil
	if kind == "Mounts" then
		local mc = controller("MountController")
		model = mc and mc.Preview and mc.Preview(id)
	else
		local pc = controller("PetController")
		model = pc and pc.Preview and pc.Preview(id, petLevel)
	end
	if not model then
		return nil, Vector3.zero, 0, 0
	end
	model.Parent = viewport
	local box, size = model:GetBoundingBox()
	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	local extent = math.max(size.X, size.Y, size.Z)
	local distance = extent * 1.75 + (if kind == "Mounts" then 1 else 0.6)
	local height = extent * 0.3
	local angle = math.rad(-35)
	local eye = box.Position + Vector3.new(math.sin(angle) * distance, height, -math.cos(angle) * distance)
	camera.CFrame = CFrame.lookAt(eye, box.Position)
	return camera, box.Position, distance, height
end

local function viewportFrame(props: { [string]: any }): ViewportFrame
	props.BackgroundColor3 = props.BackgroundColor3 or Color3.fromRGB(26, 20, 15) -- warm umber well (was navy)
	props.BackgroundTransparency = props.BackgroundTransparency or 0.15
	props.Ambient = Color3.fromRGB(170, 160, 150)
	props.LightColor = Color3.fromRGB(255, 240, 220)
	props.LightDirection = Vector3.new(-0.4, -1, -0.6)
	return UiKit.Create("ViewportFrame", props, {
		UiKit.Corner(8),
		UiKit.Create("UIGradient", { Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(160, 140, 120)), Rotation = 90 }),
	})
end

----------------------------------------------------------------------------------------------------
-- Grid
----------------------------------------------------------------------------------------------------

local refreshDetail: () -> ()
local refreshAll: () -> ()

local function card(def: any, index: number)
	local id = def.Id
	local have = owned(id)
	local rarity = OnlineUi.RarityColor(def.Rarity)
	local isSelected = selected[currentTab] == id
	local button = UiKit.Create("TextButton", {
		Name = id,
		LayoutOrder = index,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = if isSelected then Color3.fromRGB(58, 46, 30) elseif have then Color3.fromRGB(32, 27, 27) else OnlineUi.Cell,
		BackgroundTransparency = 0.05,
		Parent = grid,
	}, { UiKit.Corner(10) })
	local stroke = UiKit.Stroke(if isSelected then GOLD elseif have then rarity else Theme.PanelStroke, if isSelected then 2.5 else 1.5)
	stroke.Transparency = if have or isSelected then 0.05 else 0.45
	stroke.Parent = button
	local viewport = viewportFrame({
		Position = UDim2.fromOffset(6, 6),
		Size = UDim2.new(1, -12, 0, 96),
		ImageTransparency = if have then 0 else 0.15,
		ImageColor3 = if have then Color3.new(1, 1, 1) else Color3.fromRGB(90, 86, 100),
		Active = false,
		Parent = button,
	})
	local entry = currentTab == "Pets" and petEntry(id)
	preview(viewport, id, currentTab, entry and entry.Level or 1)
	UiKit.Label({
		Position = UDim2.fromOffset(8, 106),
		Size = UDim2.new(1, -16, 0, 18),
		Text = def.Name,
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = if have then rarity else LOCKED,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = button,
	})
	local status
	if currentTab == "Mounts" then
		status = if not have then "◇ LOCKED" elseif mountState.Mount == id then "◆ DEFAULT" else def.Rarity
	else
		status = if not have then "◇ LOCKED" elseif petState.Pet == id then `◆ AT YOUR SIDE` else `Lv {entry and entry.Level or 1}`
	end
	UiKit.Label({
		Position = UDim2.fromOffset(8, 126),
		Size = UDim2.new(1, -16, 0, 16),
		Text = status,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = if not have then LOCKED elseif string.find(status, "◆") then GOLD else Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = button,
	})
	local favs = if currentTab == "Mounts" then mountState.Favs else petState.Favs
	if have and isFav(favs, id) then
		UiKit.Label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -10, 0, 8),
			Size = UDim2.fromOffset(20, 20),
			Text = "★",
			Font = Enum.Font.GothamBlack,
			TextSize = 18,
			TextColor3 = GOLD,
			TextStrokeTransparency = 0.3,
			Parent = button,
		})
	end
	button.MouseEnter:Connect(function()
		if selected[currentTab] ~= id then
			stroke.Color = GOLD_DEEP
		end
	end)
	button.MouseLeave:Connect(function()
		if selected[currentTab] ~= id then
			stroke.Color = if have then rarity else Theme.PanelStroke
		end
	end)
	button.Activated:Connect(function()
		selected[currentTab] = id
		OnlineUi.Sound("ui_click")
		refreshAll()
	end)
end

local function buildGrid()
	for _, child in grid:GetChildren() do
		if not child:IsA("UIGridLayout") and not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
	-- owned first, then by order
	local list = defs()
	table.sort(list, function(a, b)
		local oa, ob = owned(a.Id), owned(b.Id)
		if oa ~= ob then
			return oa
		end
		return a.Order < b.Order
	end)
	for index, def in list do
		card(def, index)
	end
end

----------------------------------------------------------------------------------------------------
-- Detail
----------------------------------------------------------------------------------------------------

local function clearDetail()
	for _, child in detail:GetChildren() do
		if not child:IsA("UIPadding") then
			child:Destroy()
		end
	end
	bigPreview = nil
end

local function text(props: { [string]: any }): TextLabel
	props.Parent = props.Parent or detail
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextSize = props.TextSize or 13
	props.TextColor3 = props.TextColor3 or Theme.Text
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextYAlignment = props.TextYAlignment or Enum.TextYAlignment.Top
	props.TextWrapped = true
	return UiKit.Label(props)
end

local function actionRow(y: number): Frame
	return UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Parent = detail,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }) })
end

local function action(row: Frame, order: number, label: string, primary: boolean, enabled: boolean, width: number, fn: () -> ())
	local button = OnlineUi.Button({
		LayoutOrder = order,
		Size = UDim2.fromOffset(width, 34),
		Text = label,
		TextSize = 13,
		Parent = row,
	}, primary and enabled, function()
		if enabled then
			OnlineUi.Sound("ui_click")
			fn()
		end
	end)
	if not enabled then
		OnlineUi.SetEnabled(button, false)
	end
	return button
end

local function renameBox(y: number, entry: any, def: any)
	local wait = tonumber(petState.RenameIn) or 0
	local row = actionRow(y)
	local box = UiKit.Create("TextBox", {
		LayoutOrder = 1,
		Size = UDim2.fromOffset(190, 34),
		BackgroundColor3 = Color3.fromRGB(20, 17, 20),
		BackgroundTransparency = 0.1,
		Text = "",
		PlaceholderText = if entry.Name ~= "" then entry.Name else `Name your {def.Name}`,
		PlaceholderColor3 = Theme.Subtext,
		TextColor3 = Theme.Text,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		ClearTextOnFocus = false,
		Parent = row,
	}, { UiKit.Corner(8), UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }) })
	local stroke = UiKit.Stroke(GOLD_DEEP, 1.2)
	stroke.Parent = box
	box:GetPropertyChangedSignal("Text"):Connect(function()
		if utf8.len(box.Text) and (utf8.len(box.Text) :: number) > Pets.NameMax then
			box.Text = string.sub(box.Text, 1, utf8.offset(box.Text, Pets.NameMax + 1) - 1)
		end
	end)
	action(row, 2, if wait > 0 then `RENAME ({wait}s)` else "RENAME", true, wait <= 0, 122, function()
		OnlineClient.Send("RenamePet", def.Id, box.Text)
		box.Text = ""
	end)
end

local function mountDetail(def: any)
	local have = ownsMount(def.Id)
	local y = 208
	text({ Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 18), Text = `{string.upper(def.Rarity)} MOUNT  ·  {if def.Hover then "hovers" else "rides"}`, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = OnlineUi.RarityColor(def.Rarity) })
	y += 20
	text({ Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 52), Text = def.Description, TextColor3 = Theme.Subtext })
	y += 56
	text({
		Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 18), RichText = true,
		Text = `<font color="{OnlineUi.Hex(GOOD)}">+{math.floor(def.Speed * 100 + 0.5)}% move speed</font> in the open world`,
		Font = Enum.Font.GothamBold,
	})
	y += 22
	text({
		Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 34), RichText = true,
		Text = `<font color="{OnlineUi.Hex(GOLD)}">{if have then "FOUND" else "HOW TO GET"}</font>  {OnlineUi.EscapeRich(Mounts.SourceText(def))}`,
	})
	y += 44
	local row = actionRow(y)
	if have then
		local inWorld = OnlineClient.InWorld()
		action(row, 1, if player:GetAttribute("Mounted") == true and player:GetAttribute("MountId") == def.Id then "DISMOUNT" else "RIDE", true, inWorld, 110, function()
			if player:GetAttribute("Mounted") == true and player:GetAttribute("MountId") == def.Id then
				OnlineClient.Send("Dismount")
			else
				OnlineClient.Send("SetMount", def.Id)
				if player:GetAttribute("Mounted") ~= true then
					OnlineClient.Send("Mount")
				end
				StableUi.Toggle(false)
			end
		end)
		action(row, 2, if mountState.Mount == def.Id then "◆ DEFAULT" else "SET DEFAULT", false, mountState.Mount ~= def.Id, 120, function()
			OnlineClient.Send("SetMount", def.Id)
			OnlineUi.Sound("ui_purchase")
		end)
		local fav = isFav(mountState.Favs, def.Id)
		action(row, 3, if fav then "★ FAVOURITE" else "◇ FAVOURITE", false, true, 120, function()
			OnlineClient.Send("FavMount", def.Id, not fav)
		end)
	else
		local unlock = def.Unlock
		if unlock.Kind == "Vendor" then
			local price = unlock.Gold or 0
			local levelOk = level() >= (unlock.Level or 1)
			local canPay = gold() >= price
			action(row, 1, if not levelOk then `NEEDS LEVEL {unlock.Level}` else `BUY  {OnlineUi.Commas(price)} gold`, true, levelOk and canPay, 200, function()
				OnlineClient.Send("BuyMount", def.Id)
			end)
		elseif unlock.Kind == "Shop" then
			local price = unlock.Ambrosia or 0
			action(row, 1, `BUY  ◆ {OnlineUi.Commas(price)} Ambrosia`, true, ambrosia >= price, 230, function()
				OnlineClient.Send("BuyMount", def.Id)
			end)
		else
			action(row, 1, "◇ NOT YET FOUND", false, false, 200, function() end)
		end
	end
end

local function petDetail(def: any)
	local entry = petEntry(def.Id)
	local have = entry ~= nil
	local petLevel = if entry then entry.Level else 1
	local tier = Pets.TierOf(petLevel)
	local y = 208
	local head = `{string.upper(def.Rarity)} COMPANION  ·  {if def.Fly then "flies" else "walks"}`
	if have then
		head ..= `  ·  LEVEL {petLevel} {string.upper(Pets.TierNames[tier])}`
	end
	text({ Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 18), Text = head, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = OnlineUi.RarityColor(def.Rarity) })
	y += 20
	if have and entry.Name ~= "" then
		text({ Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 18), Text = `"{entry.Name}"`, Font = Enum.Font.GothamBold, TextColor3 = GOLD })
		y += 20
	end
	text({ Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 40), Text = def.Description, TextColor3 = Theme.Subtext })
	y += 44
	text({
		Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 34), RichText = true,
		Text = `<font color="{OnlineUi.Hex(GOOD)}">{OnlineUi.EscapeRich(Pets.UtilityText(def, petLevel))}</font>`,
		Font = Enum.Font.GothamBold,
	})
	y += 36
	if have then
		local need = tonumber(entry.Need) or 0
		local frac = if need > 0 then math.clamp((tonumber(entry.Xp) or 0) / need, 0, 1) else 1
		local track = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, 10),
			BackgroundColor3 = OnlineUi.CellOff,
			Parent = detail,
		}, { UiKit.Corner(5) })
		UiKit.Create("Frame", { Size = UDim2.fromScale(frac, 1), BackgroundColor3 = GOLD, Parent = track }, { UiKit.Corner(5) })
		text({
			Position = UDim2.fromOffset(0, y + 12), Size = UDim2.new(1, 0, 0, 16), TextSize = 11, TextColor3 = Theme.Subtext,
			Text = if need > 0 then `{entry.Xp} / {need} kills to level {petLevel + 1}  ·  grows at 10 and 25` else "Max level",
		})
		y += 32
	else
		text({
			Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 34), RichText = true,
			Text = `<font color="{OnlineUi.Hex(GOLD)}">HOW TO GET</font>  {OnlineUi.EscapeRich(Pets.SourceText(def))}`,
		})
		y += 40
	end
	local row = actionRow(y)
	if have then
		local out = petState.Pet == def.Id
		action(row, 1, if out then "SEND HOME" else "SUMMON", not out, true, 120, function()
			OnlineClient.Send("SetPet", if out then "" else def.Id)
		end)
		local fav = isFav(petState.Favs, def.Id)
		action(row, 2, if fav then "★ FAVOURITE" else "◇ FAVOURITE", false, true, 120, function()
			OnlineClient.Send("FavPet", def.Id, not fav)
		end)
		renameBox(y + 42, entry, def)
	elseif def.Unlock.Kind == "Shop" then
		local price = def.Unlock.Ambrosia or 0
		action(row, 1, `BUY  ◆ {OnlineUi.Commas(price)} Ambrosia`, true, ambrosia >= price, 230, function()
			OnlineClient.Send("BuyPet", def.Id)
		end)
	else
		action(row, 1, "◇ NOT YET FOUND", false, false, 200, function() end)
	end
end

refreshDetail = function()
	clearDetail()
	local id = selected[currentTab]
	local def = if currentTab == "Mounts" then Mounts.Get(id) else Pets.Get(id)
	if not def then
		-- default: the companion at your side / your default mount, else the first one you own
		local active = if currentTab == "Mounts" then mountState.Mount else petState.Pet
		def = if currentTab == "Mounts" then Mounts.Get(active) else Pets.Get(active)
		if not def then
			for _, candidate in defs() do
				if owned(candidate.Id) and (not def or candidate.Order < def.Order) then
					def = candidate
				end
			end
		end
		def = def or defs()[1]
		selected[currentTab] = def and def.Id
	end
	if not def then
		return
	end
	local have = owned(def.Id)
	local viewport = viewportFrame({
		Size = UDim2.new(1, 0, 0, 168),
		ImageColor3 = if have then Color3.new(1, 1, 1) else Color3.fromRGB(120, 116, 130),
		Parent = detail,
	})
	local entry = currentTab == "Pets" and petEntry(def.Id)
	local camera, center, distance, height = preview(viewport, def.Id, currentTab, entry and entry.Level or 1)
	if camera then
		bigPreview = { Camera = camera, Center = center, Distance = distance, Height = height }
	end
	local name = text({
		Position = UDim2.fromOffset(0, 174),
		Size = UDim2.new(1, 0, 0, 30),
		Text = def.Name,
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = if have then OnlineUi.RarityColor(def.Rarity) else Theme.Text,
	})
	name.TextWrapped = false
	if currentTab == "Mounts" then
		mountDetail(def)
	else
		petDetail(def)
	end
end

local function refreshHeader()
	local total = #defs()
	local have = 0
	for _, def in defs() do
		if owned(def.Id) then
			have += 1
		end
	end
	headerCount.Text = `{have} of {total} {if currentTab == "Mounts" then "mounts" else "companions"} found`
	for id, button in tabButtons do
		local activeTab = id == currentTab
		button.BackgroundColor3 = if activeTab then GOLD else Theme.PanelLight
		button.TextColor3 = if activeTab then INK else Theme.Subtext
	end
	OnlineUi.SetEnabled(randomButton, have > 0)
end

refreshAll = function()
	if not window or not window.Visible then
		return
	end
	refreshHeader()
	buildGrid()
	refreshDetail()
end

----------------------------------------------------------------------------------------------------
-- Window
----------------------------------------------------------------------------------------------------

local function buildWindow()
	window = OnlineUi.Window({
		Name = "Stable",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Visible = false,
		Parent = gui,
	})
	UiKit.AutoScale(window, 820)
	OnlineUi.Title(window, "THE STABLE")
	OnlineUi.CloseButton(window, function()
		StableUi.Toggle(false)
	end)
	local keyHint = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -52, 0, 18),
		Size = UDim2.fromOffset(60, 20),
		Text = `[ {Keybinds.ActionLabel(player, "Stable")} ]`,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = window,
	})
	player:GetAttributeChangedSignal(Keybinds.AttributeName("Stable")):Connect(function()
		keyHint.Text = `[ {Keybinds.ActionLabel(player, "Stable")} ]`
	end)
	local tabs = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 54),
		Size = UDim2.new(1, -40, 0, 32),
		BackgroundTransparency = 1,
		Parent = window,
	}, { UiKit.Create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }) })
	for index, tab in { { "Mounts", "MOUNTS" }, { "Pets", "COMPANIONS" } } do
		local id = tab[1]
		tabButtons[id] = OnlineUi.Button({
			LayoutOrder = index,
			Size = UDim2.fromOffset(170, 32),
			Text = tab[2],
			TextSize = 14,
			Parent = tabs,
		}, false, function()
			if currentTab ~= id then
				currentTab = id
				OnlineUi.Sound("ui_click")
				refreshAll()
			end
		end)
	end
	headerCount = UiKit.Label({
		LayoutOrder = 3,
		Size = UDim2.fromOffset(250, 32),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = tabs,
	})
	randomButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 54),
		Size = UDim2.fromOffset(210, 32),
		Text = "★ RANDOM FAVOURITE",
		TextSize = 13,
		Parent = window,
	}, true, function()
		if randomButton:GetAttribute("Enabled") == false then
			return
		end
		OnlineUi.Sound("ui_click")
		if currentTab == "Mounts" then
			OnlineClient.Send("MountRandom")
			StableUi.Toggle(false)
		else
			OnlineClient.Send("PetRandom")
		end
	end)
	grid = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 98),
		Size = UDim2.new(1, -420, 1, -146),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = GOLD_DEEP,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = window,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(CARD.X, CARD.Y),
			CellPadding = UDim2.fromOffset(10, 10),
			HorizontalAlignment = Enum.HorizontalAlignment.Center, -- no dead column beside the detail panel
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		UiKit.Create("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 6) }),
	})
	local panel = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 98),
		Size = UDim2.new(0, 380, 1, -146),
		BackgroundColor3 = Color3.fromRGB(22, 18, 20),
		BackgroundTransparency = 0.15,
		Parent = window,
	}, { UiKit.Corner(10) })
	OnlineUi.Well(panel)
	detail = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.new(1, -28, 1, -28),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	UiKit.Label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -12),
		Size = UDim2.new(1, -40, 0, 30),
		RichText = true,
		TextWrapped = true,
		Text = `<font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(player, "Mount")}]</font> summon your mount (1.5 s, standing, out of combat; open world only)   <font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(player, "MountRandom")}]</font> random favourite   <font color="{OnlineUi.Hex(GOLD)}">[{Keybinds.ActionLabel(player, "Companion")}]</font> call or send home your companion.  Attacking, taking damage or walking indoors dismounts you.`,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
end

function StableUi.Toggle(open: boolean?, tab: string?)
	if not window then
		return
	end
	local want = if open == nil then not window.Visible else open
	if want and not OnlineClient.InWorld() then
		want = false
	end
	if tab == "Mounts" or tab == "Pets" then
		currentTab = tab
	end
	if want == window.Visible then
		if want then
			refreshAll()
		end
		return
	end
	if want then
		window.Visible = true
		OnlineClient.Send("GetMounts")
		OnlineClient.Send("GetPets")
		refreshAll()
		local home = UDim2.fromScale(0.5, 0.5)
		window.Position = home + UDim2.fromOffset(0, 30)
		TweenService:Create(window, OnlineUi.POP, { Position = home }):Play()
		OnlineUi.Sound("ui_click")
	else
		window.Visible = false
		for _, child in grid:GetChildren() do
			if child:IsA("GuiButton") then
				child:Destroy()
			end
		end
		clearDetail()
	end
end

function StableUi.Start()
	if started then
		return
	end
	started = true
	gui = OnlineUi.Gui("OnlineStable", 37)
	buildWindow()

	local pending = false
	local function soon()
		if pending then
			return
		end
		pending = true
		task.delay(0.05, function()
			pending = false
			refreshAll()
		end)
	end
	OnlineClient.Changed:Connect(function(kind, data)
		if kind == "Mounts" and type(data) == "table" then
			mountState = {
				Owned = if type(data.Owned) == "table" then data.Owned else {},
				Mount = data.Mount,
				Favs = if type(data.Favs) == "table" then data.Favs else {},
			}
			soon()
		elseif kind == "Pets" and type(data) == "table" then
			petState = data
			soon()
		elseif kind == "Cosmetics" and type(data) == "table" and tonumber(data.Ambrosia) then
			ambrosia = tonumber(data.Ambrosia) :: number
			soon()
		elseif kind == "Inventory" or kind == "Character" then
			if window.Visible then
				soon()
			end
		elseif kind == "InWorld" and data ~= true then
			StableUi.Toggle(false)
		end
	end)
	player:GetAttributeChangedSignal("Mounted"):Connect(function()
		if window.Visible and currentTab == "Mounts" then
			soon()
		end
	end)

	RunService.RenderStepped:Connect(function(dt)
		local p = bigPreview
		if not p or not window.Visible then
			return
		end
		previewAngle += dt * 0.6
		local offset = CFrame.Angles(0, previewAngle, 0) * Vector3.new(0, 0, p.Distance)
		p.Camera.CFrame = CFrame.lookAt(p.Center + offset + Vector3.new(0, p.Height, 0), p.Center)
	end)

	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if Keybinds.Pressed("Stable", input.KeyCode) and OnlineClient.InWorld() and OnlineUi.KeysAllowed(input, gameProcessed) then
			StableUi.Toggle()
		end
	end)
end

return StableUi
