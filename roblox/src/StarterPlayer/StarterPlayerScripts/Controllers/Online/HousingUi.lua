-- Pantheon Online (ONLINE.md "Guilds and housing"): housing screens and the grid build mode.
--  * The steward panel (OnlineEvent "OpenScreen" { Screen = "Housing" }: the Housing Steward in Helios' Rest): ENTER MY
--    HOME, who may visit (Friends and party / Anyone / Nobody), the homes you may visit on this server (VISIT), and the
--    furniture catalog (BROWSE).
--  * Inside a room (player attribute InHouse): a slim bar at the top of the screen (never the centre) with the room's
--    name, BUILD (your own home) and LEAVE. Walking out through the glowing doorway also leaves.
--  * Build mode (your own home): the catalog on the left (by category; BUY, PLACE), a ghost of the piece that follows
--    the mouse on the 15 x 15 floor grid (green: fits, red: not, by Shared/Online/Furniture.Fits, the same rule the
--    server checks), R turns it, left click places, right click / Esc / Backspace cancels. Clicking a placed piece
--    selects it: MOVE (pick it up as a ghost), TURN, STORE (back to your stock), and for a trophy pedestal the boss
--    trophy it shows (bosses you have slain). Ability keys are suppressed while building
--    (AbilityController.SetSuppressed), so clicks never cast.
-- Requests: HousingGet / HousingEnter / HousingVisit / HousingLeave / HousingBuy / HousingPlace / HousingMove /
-- HousingRemove / HousingTrophy / HousingPrivacy; everything redraws from the server's "Housing" events.
-- API: HousingUi.Start(), HousingUi.Open(), HousingUi.IsBuilding()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Furniture = require(Shared:WaitForChild("Online"):WaitForChild("Furniture"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local HousingUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local GREEN = Color3.fromRGB(90, 230, 120)
local RED = Color3.fromRGB(255, 80, 70)
local SUPPRESS_KEY = "HousingBuild"
local PRIVACY = {
	{ Id = "Friends", Text = "FRIENDS & PARTY" },
	{ Id = "Public", Text = "ANYONE" },
	{ Id = "Private", Text = "NOBODY" },
}

local gui: ScreenGui
local panel: Frame -- the steward panel
local panelBody: Frame
local roomBar: Frame
local roomTitle: TextLabel
local buildButton: TextButton
local catalog: Frame
local catalogList: ScrollingFrame
local categoryBar: Frame
local selection: Frame
local hintLabel: TextLabel

local state: any = nil
local building = false
local category = "All"
local placing: { Id: string, R: number, Index: number? }? = nil
local selected: number? = nil
local ghost: Model? = nil
local ghostHighlight: Highlight? = nil
local ghostCell: { X: number, Z: number, Fits: boolean }? = nil
local started = false

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function abilityController(): any
	local module = script.Parent.Parent:FindFirstChild("AbilityController")
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

function HousingUi.IsBuilding(): boolean
	return building
end

local function room(): any
	return if type(state) == "table" and type(state.Room) == "table" then state.Room else nil
end

local function canEdit(): boolean
	local r = room()
	return r ~= nil and r.CanEdit == true and player:GetAttribute("InHouse") == r.Key
end

local function houseOrigin(): Vector3?
	local origin = player:GetAttribute("HouseOrigin")
	return if typeof(origin) == "Vector3" then origin else nil
end

local function layout(): { any }
	return if type(state) == "table" and type(state.Layout) == "table" then state.Layout else {}
end

local function layoutEntries(): { Furniture.Entry }
	local out = {}
	for _, e in layout() do
		table.insert(out, { F = e.F, X = e.X, Z = e.Z, R = e.R, T = if e.T then e.T else nil })
	end
	return out
end

local function available(id: string): number
	local owned = type(state) == "table" and type(state.Owned) == "table" and state.Owned[id] or 0
	local placed = type(state) == "table" and type(state.Placed) == "table" and state.Placed[id] or 0
	return (tonumber(owned) or 0) - (tonumber(placed) or 0)
end

local function gold(): number
	local character = OnlineClient.Get("Character")
	local inventory = OnlineClient.Get("Inventory")
	return tonumber(type(inventory) == "table" and inventory.Gold) or tonumber(type(character) == "table" and character.Gold) or 0
end

local function label(props: { [string]: any }): TextLabel
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.Font = props.Font or Enum.Font.GothamBold
	return UiKit.Label(props)
end

local function clear(frame: Instance)
	for _, child in frame:GetChildren() do
		if not child:IsA("UIComponent") then
			child:Destroy()
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Ghost and build mode
----------------------------------------------------------------------------------------------------

local function destroyGhost()
	if ghost then
		ghost:Destroy()
	end
	ghost, ghostHighlight, ghostCell = nil, nil, nil
end

local function makeGhost(id: string)
	destroyGhost()
	local model = Furniture.Build(id, nil)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanQuery = false
			part.CastShadow = false
			if part.Transparency < 1 then
				part.Transparency = 0.45
			end
		elseif part:IsA("Light") or part:IsA("Fire") then
			part:Destroy()
		end
	end
	local highlight = Instance.new("Highlight")
	highlight.FillTransparency = 0.6
	highlight.OutlineTransparency = 0.2
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Parent = model
	model.Name = "HousingGhost"
	model.Parent = workspace
	ghost, ghostHighlight = model, highlight
end

local refreshCatalog: () -> ()
local refreshSelection: () -> ()

local function stopPlacing()
	placing = nil
	destroyGhost()
end

local function setBuilding(on: boolean)
	if on and not canEdit() then
		on = false
	end
	if building == on then
		return
	end
	building = on
	local ac = abilityController()
	if ac and type(ac.SetSuppressed) == "function" then
		pcall(ac.SetSuppressed, SUPPRESS_KEY, on)
	end
	if not on then
		stopPlacing()
		selected = nil
	end
	catalog.Visible = on
	hintLabel.Visible = on
	buildButton.Text = if on then "DONE" else "BUILD"
	refreshCatalog()
	refreshSelection()
end

local function startPlacing(id: string, index: number?, r: number?)
	selected = nil
	refreshSelection()
	placing = { Id = id, R = r or 0, Index = index }
	makeGhost(id)
end

-- The floor cell under the mouse for a footprint of w x d (its anchor cell), or nil.
local function mouseCell(w: number, d: number): (number?, number?)
	local origin = houseOrigin()
	local camera = workspace.CurrentCamera
	if not origin or not camera then
		return nil, nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil, nil
	end
	local t = (origin.Y - ray.Origin.Y) / ray.Direction.Y
	if t < 0 then
		return nil, nil
	end
	local p = ray.Origin + ray.Direction * t
	local lx, lz = p.X - origin.X + Furniture.Half, p.Z - origin.Z + Furniture.Half
	local x = math.floor(lx / Furniture.Cell - w / 2 + 0.5) + 1
	local z = math.floor(lz / Furniture.Cell - d / 2 + 0.5) + 1
	return math.clamp(x, 1, Furniture.Grid - w + 1), math.clamp(z, 1, Furniture.Grid - d + 1)
end

local function updateGhost()
	local origin = houseOrigin()
	if not placing or not ghost or not origin then
		return
	end
	local w, d = Furniture.Footprint(placing.Id, placing.R)
	local x, z = mouseCell(w, d)
	if not x or not z then
		return
	end
	local fits = Furniture.Fits(layoutEntries(), placing.Id, x, z, placing.R, placing.Index)
	ghostCell = { X = x, Z = z, Fits = fits }
	ghost:PivotTo(CFrame.new(origin) * Furniture.LocalCFrame(placing.Id, x, z, placing.R))
	if ghostHighlight then
		ghostHighlight.FillColor = if fits then GREEN else RED
		ghostHighlight.OutlineColor = if fits then GREEN else RED
	end
end

local function commitPlacement()
	if not placing or not ghostCell then
		return
	end
	if not ghostCell.Fits then
		OnlineUi.Sound("ui_hover")
		return
	end
	if placing.Index then
		OnlineClient.Send("HousingMove", placing.Index, ghostCell.X, ghostCell.Z, placing.R)
		stopPlacing()
	else
		OnlineClient.Send("HousingPlace", placing.Id, ghostCell.X, ghostCell.Z, placing.R)
		local id = placing.Id
		local r = placing.R
		-- keep placing more of the same while some remain (the server's "Housing" reply updates the count)
		if available(id) <= 1 then
			stopPlacing()
		else
			placing = { Id = id, R = r }
		end
	end
	OnlineUi.Sound("ui_click")
end

-- The placed piece under the mouse (its layout index), or nil.
local function pieceUnderMouse(): number?
	local key = player:GetAttribute("InHouse")
	local housing = workspace:FindFirstChild("Housing")
	local roomModel = housing and typeof(key) == "string" and housing:FindFirstChild(key)
	local folder = roomModel and roomModel:FindFirstChild("Furniture")
	local camera = workspace.CurrentCamera
	if not folder or not camera then
		return nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { folder }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
	local node: Instance? = hit and hit.Instance
	while node and node ~= folder do
		local index = node:GetAttribute("Index")
		if typeof(index) == "number" then
			return index
		end
		node = node.Parent
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Catalog (build mode, left side)
----------------------------------------------------------------------------------------------------

refreshCatalog = function()
	if not catalogList then
		return
	end
	clear(catalogList)
	clear(categoryBar)
	local categories = { "All" }
	for _, c in Furniture.Categories do
		table.insert(categories, c)
	end
	for index, c in categories do
		local on = c == category
		local col, row = (index - 1) % 3, math.floor((index - 1) / 3)
		OnlineUi.Button({
			Position = UDim2.fromOffset(col * 92, row * 26),
			Size = UDim2.fromOffset(88, 22),
			Text = string.upper(c),
			TextSize = 10,
			BackgroundColor3 = if on then GOLD else Theme.PanelLight,
			TextColor3 = if on then OnlineUi.Ink else Theme.Text,
			Parent = categoryBar,
		}, on, function()
			category = c
			refreshCatalog()
		end)
	end
	local y = 0
	local edit = canEdit()
	for _, id in Furniture.Ids do
		local def = Furniture.Catalog[id]
		if category == "All" or def.Category == category then
			local row = UiKit.Create("Frame", {
				Position = UDim2.fromOffset(0, y),
				Size = UDim2.new(1, -8, 0, 58),
				BackgroundColor3 = OnlineUi.Cell,
				Parent = catalogList,
			}, { UiKit.Corner(6) })
			label({
				Position = UDim2.fromOffset(10, 4),
				Size = UDim2.new(1, -20, 0, 18),
				Text = def.Name,
				TextSize = 13,
				Parent = row,
			})
			local have = available(id)
			label({
				Position = UDim2.fromOffset(10, 22),
				Size = UDim2.new(1, -20, 0, 14),
				Text = `{def.W}x{def.D}  ·  {OnlineUi.Commas(def.Price)} gold  ·  {math.max(have, 0)} in stock`,
				Font = Enum.Font.GothamMedium,
				TextSize = 11,
				TextColor3 = Theme.Subtext,
				Parent = row,
			})
			label({
				Position = UDim2.fromOffset(10, 38),
				Size = UDim2.new(1, -150, 0, 14),
				Text = def.Blurb,
				Font = Enum.Font.GothamMedium,
				TextSize = 10,
				TextColor3 = Color3.fromRGB(150, 140, 120),
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = row,
			})
			local buy = OnlineUi.Button({
				AnchorPoint = Vector2.new(1, 1),
				Position = UDim2.new(1, -74, 1, -6),
				Size = UDim2.fromOffset(60, 22),
				Text = "BUY",
				TextSize = 11,
				Parent = row,
			}, gold() >= def.Price, function()
				OnlineUi.Sound("ui_click")
				OnlineClient.Send("HousingBuy", id, 1)
			end)
			buy.Visible = true
			if edit then
				local place = OnlineUi.Button({
					AnchorPoint = Vector2.new(1, 1),
					Position = UDim2.new(1, -8, 1, -6),
					Size = UDim2.fromOffset(60, 22),
					Text = "PLACE",
					TextSize = 11,
					Parent = row,
				}, have > 0, function()
					if available(id) > 0 then
						startPlacing(id, nil, 0)
					else
						OnlineUi.Sound("ui_hover")
					end
				end)
				if have <= 0 then
					OnlineUi.SetEnabled(place, false)
				end
			end
			y += 64
		end
	end
	catalogList.CanvasSize = UDim2.fromOffset(0, y)
end

----------------------------------------------------------------------------------------------------
-- Selection card (a placed piece)
----------------------------------------------------------------------------------------------------

refreshSelection = function()
	if not selection then
		return
	end
	clear(selection)
	local entry = selected and layout()[selected]
	if not building or not entry then
		selection.Visible = false
		return
	end
	selection.Visible = true
	local def = Furniture.Catalog[entry.F]
	label({
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -28, 0, 20),
		Text = if def then def.Name else entry.F,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		Parent = selection,
	})
	local index = selected :: number
	local buttons = {
		{ "MOVE", true, function()
			startPlacing(entry.F, index, entry.R)
		end },
		{ "TURN", false, function()
			local r = (entry.R + 1) % 4
			OnlineClient.Send("HousingMove", index, entry.X, entry.Z, r)
		end },
		{ "STORE", false, function()
			OnlineClient.Send("HousingRemove", index)
			selected = nil
			refreshSelection()
		end },
	}
	for i, b in buttons do
		OnlineUi.Button({
			Position = UDim2.fromOffset(14 + (i - 1) * 84, 36),
			Size = UDim2.fromOffset(78, 26),
			Text = b[1],
			TextSize = 12,
			Parent = selection,
		}, b[2], b[3])
	end
	local height = 74
	if entry.F == "trophy_pedestal" then
		local trophies = if type(state.Trophies) == "table" then state.Trophies else {}
		label({
			Position = UDim2.fromOffset(14, 70),
			Size = UDim2.new(1, -28, 0, 16),
			Text = if #trophies > 0 then "TROPHY (bosses you have slain)" else "Slay a world or zone boss to earn a trophy.",
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Theme.Subtext,
			Parent = selection,
		})
		local list = UiKit.Create("ScrollingFrame", {
			Position = UDim2.fromOffset(14, 90),
			Size = UDim2.new(1, -28, 0, 120),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 4,
			CanvasSize = UDim2.fromOffset(0, (#trophies + 1) * 26),
			Parent = selection,
		})
		local options = { { Id = "", Name = "(empty)" } }
		for _, t in trophies do
			table.insert(options, t)
		end
		for i, t in options do
			local on = (entry.T or "") == t.Id
			OnlineUi.Button({
				Position = UDim2.fromOffset(0, (i - 1) * 26),
				Size = UDim2.new(1, -8, 0, 22),
				Text = (if on then "★ " else "") .. tostring(t.Name),
				TextSize = 11,
				Parent = list,
			}, on, function()
				OnlineClient.Send("HousingTrophy", index, t.Id)
			end)
		end
		height = 220
	end
	selection.Size = UDim2.fromOffset(280, height)
end

----------------------------------------------------------------------------------------------------
-- Steward panel and the room bar
----------------------------------------------------------------------------------------------------

local function drawPanel()
	if not panel or not panel.Visible then
		return
	end
	clear(panelBody)
	label({
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, 0, 0, 34),
		Text = "Every Godforged has a room of their own beyond the waygate: furnish it, hang your trophies, invite your friends.",
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Theme.Subtext,
		Parent = panelBody,
	})
	OnlineUi.Button({
		Position = UDim2.fromOffset(0, 44),
		Size = UDim2.fromOffset(200, 34),
		Text = "ENTER MY HOME",
		Parent = panelBody,
	}, true, function()
		OnlineUi.Sound("ui_click")
		OnlineClient.Send("HousingEnter")
		panel.Visible = false
	end)
	OnlineUi.Button({
		Position = UDim2.fromOffset(210, 44),
		Size = UDim2.fromOffset(150, 34),
		Text = "BROWSE CATALOG",
		TextSize = 13,
		Parent = panelBody,
	}, false, function()
		panel.Visible = false
		catalog.Visible = true
		refreshCatalog()
	end)
	label({
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "WHO MAY VISIT",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		Parent = panelBody,
	})
	local privacy = type(state) == "table" and state.Privacy or "Friends"
	for i, p in PRIVACY do
		local on = privacy == p.Id
		OnlineUi.Button({
			Position = UDim2.fromOffset((i - 1) * 150, 114),
			Size = UDim2.fromOffset(144, 28),
			Text = p.Text,
			TextSize = 11,
			BackgroundColor3 = if on then GOLD else Theme.PanelLight,
			TextColor3 = if on then OnlineUi.Ink else Theme.Text,
			Parent = panelBody,
		}, on, function()
			OnlineClient.Send("HousingPrivacy", p.Id)
		end)
	end
	label({
		Position = UDim2.fromOffset(0, 156),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "VISIT A HOME",
		Font = Enum.Font.GothamBlack,
		TextSize = 13,
		TextColor3 = GOLD,
		Parent = panelBody,
	})
	local visitable = type(state) == "table" and type(state.Visitable) == "table" and state.Visitable or {}
	if #visitable == 0 then
		label({
			Position = UDim2.fromOffset(0, 178),
			Size = UDim2.new(1, 0, 0, 18),
			Text = "No friends or party members with open homes are on this server.",
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = Theme.Subtext,
			Parent = panelBody,
		})
	end
	local list = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 178),
		Size = UDim2.new(1, 0, 1, -178),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		CanvasSize = UDim2.fromOffset(0, #visitable * 36),
		Parent = panelBody,
	})
	for i, v in visitable do
		local row = UiKit.Create("Frame", {
			Position = UDim2.fromOffset(0, (i - 1) * 36),
			Size = UDim2.new(1, -8, 0, 32),
			BackgroundColor3 = OnlineUi.Cell,
			Parent = list,
		}, { UiKit.Corner(6) })
		label({
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(1, -110, 1, 0),
			Text = `{tostring(v.Name)}'s Home`,
			TextSize = 13,
			Parent = row,
		})
		OnlineUi.Button({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -4, 0, 4),
			Size = UDim2.fromOffset(84, 24),
			Text = "VISIT",
			TextSize = 11,
			Parent = row,
		}, true, function()
			OnlineClient.Send("HousingVisit", v.UserId)
			panel.Visible = false
		end)
	end
end

function HousingUi.Open()
	panel.Visible = true
	OnlineClient.Send("HousingGet")
	drawPanel()
end

local function refreshRoomBar()
	local key = player:GetAttribute("InHouse")
	local inRoom = typeof(key) == "string"
	roomBar.Visible = inRoom
	if not inRoom then
		setBuilding(false)
		if not panel.Visible then
			catalog.Visible = false
		end
		return
	end
	local r = room()
	roomTitle.Text = if r and r.Key == key then tostring(r.Title) else "Home"
	buildButton.Visible = canEdit()
	if building and not canEdit() then
		setBuilding(false)
	end
end

local function build()
	gui = OnlineUi.Gui("OnlineHousing", 33)

	-- steward panel
	panel = OnlineUi.Window({
		Name = "HousingPanel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(500, 440),
		Visible = false,
		Parent = gui,
	})
	pcall(UiKit.AutoScale, panel, 900)
	OnlineUi.Title(panel, "HOUSING")
	OnlineUi.CloseButton(panel, function()
		panel.Visible = false
	end)
	panelBody = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(20, 56),
		Size = UDim2.new(1, -40, 1, -72),
		BackgroundTransparency = 1,
		Parent = panel,
	})

	-- the room bar: top centre, slim, out of the way of the fight
	roomBar = OnlineUi.Window({
		Name = "RoomBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 56),
		Size = UDim2.fromOffset(420, 40),
		Visible = false,
		Parent = gui,
	})
	roomTitle = label({
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -200, 1, 0),
		Text = "Home",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = roomBar,
	})
	buildButton = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -96, 0.5, 0),
		Size = UDim2.fromOffset(84, 28),
		Text = "BUILD",
		TextSize = 12,
		Parent = roomBar,
	}, true, function()
		OnlineUi.Sound("ui_click")
		setBuilding(not building)
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(84, 28),
		Text = "LEAVE",
		TextSize = 12,
		Parent = roomBar,
	}, false, function()
		setBuilding(false)
		OnlineClient.Send("HousingLeave")
	end)

	-- catalog (left)
	catalog = OnlineUi.Window({
		Name = "HousingCatalog",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 16, 0.5, 0),
		Size = UDim2.fromOffset(310, 520),
		Visible = false,
		Parent = gui,
	})
	pcall(UiKit.AutoScale, catalog, 900)
	OnlineUi.Title(catalog, "FURNITURE")
	OnlineUi.CloseButton(catalog, function()
		if building then
			setBuilding(false)
		end
		catalog.Visible = false
	end)
	categoryBar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(16, 52),
		Size = UDim2.new(1, -32, 0, 76),
		BackgroundTransparency = 1,
		Parent = catalog,
	})
	catalogList = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(16, 134),
		Size = UDim2.new(1, -24, 1, -146),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		Parent = catalog,
	})

	-- selection card (right)
	selection = OnlineUi.Window({
		Name = "HousingSelection",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Size = UDim2.fromOffset(280, 74),
		Visible = false,
		Parent = gui,
	})

	-- build hints (bottom, small)
	hintLabel = label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(640, 20),
		Text = "BUILD MODE  ·  click a piece to select it  ·  R turn  ·  left click place  ·  right click / Esc cancel",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = GOLD,
		TextStrokeTransparency = 0.4,
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = false,
		Parent = gui,
	})
	hintLabel.Active = false
end

function HousingUi.Start()
	if started then
		return
	end
	started = true
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "Housing" and type(data) == "table" then
			state = data
			if selected and not layout()[selected] then
				selected = nil
			end
			if placing and placing.Index and not layout()[placing.Index] then
				stopPlacing()
			end
			refreshRoomBar()
			if catalog.Visible then
				refreshCatalog()
			end
			refreshSelection()
			drawPanel()
		elseif kind == "OpenScreen" and type(data) == "table" and data.Screen == "Housing" then
			HousingUi.Open()
		elseif kind == "Inventory" and catalog.Visible then
			refreshCatalog() -- gold changed: BUY buttons
		elseif kind == "InWorld" and data ~= true then
			panel.Visible = false
			catalog.Visible = false
			setBuilding(false)
		end
	end)
	for _, attribute in { "InHouse", "HouseOwner", "HouseOrigin" } do
		player:GetAttributeChangedSignal(attribute):Connect(function()
			refreshRoomBar()
			if attribute == "InHouse" then
				OnlineClient.Send("HousingGet")
			end
		end)
	end
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not building or gameProcessed or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			if placing then
				commitPlacement()
			else
				selected = pieceUnderMouse()
				refreshSelection()
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			if placing then
				stopPlacing()
			else
				selected = nil
				refreshSelection()
			end
		elseif input.KeyCode == Enum.KeyCode.R then
			if placing then
				placing.R = (placing.R + 1) % 4
			end
		elseif input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.Backspace then
			if placing then
				stopPlacing()
			else
				setBuilding(false)
			end
		end
	end)
	RunService.RenderStepped:Connect(function()
		if placing then
			local ok, err = pcall(updateGhost)
			if not ok then
				warn("[Online] HousingUi ghost: " .. tostring(err))
				stopPlacing()
			end
		end
	end)
	-- if the shared AbilityController suppression is held when the character resets, drop it with the build mode
	player.CharacterAdded:Connect(function()
		setBuilding(false)
	end)
	refreshRoomBar()
end

return HousingUi
