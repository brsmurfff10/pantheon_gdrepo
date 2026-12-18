-- Pantheon Online look picker (ONLINE.md "Look"): the body grid + customization + a live 3D preview, shared by
-- HeroSetup's LOOK step and the APPEARANCE window (AbilitiesUi). Not a controller (no Start: required by those two).
--
--   LookPicker.Build(parent, opts) -> Picker     builds into `parent`. opts = { Position: UDim2, Size: Vector2 (px),
--                                                Body: championId?, Look: { Palette, Glow }?, OnChanged: (body, look)?,
--                                                Note: string? (the line under the swatches) }
--     Picker.Get() -> (body, look)    Picker.Set(body?, look?)    Picker.Destroy()
--   LookPicker.Open(opts) -> ()                  the APPEARANCE window (its own ScreenGui, over the Abilities window):
--                                                opts = { Body, Look, Title?, Note?, OnConfirm: (body, look, bodyChanged,
--                                                lookChanged) -> () }
--
-- Bodies: the 16 class champions (Shared/Online/Classes, in class order), any body for any class (cosmetic).
-- Customization: what the skinned bodies support (Shared/Online/HeroLook): a whole-body Palette tint and a Glow colour.
-- Preview: a ViewportFrame + WorldModel holding a stand-in Model that Controllers/HeroBody draws every frame in Preview
-- mode (the real skinned body playing its Idle clip, tinted), framed from its bounding box; drag to turn it. The glow
-- shows as a halo behind the body (ViewportFrames don't render lights). A body whose mesh isn't imported shows its
-- medallion instead.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions")) :: any
local Classes = require(Shared:WaitForChild("Online"):WaitForChild("Classes")) :: any
local HeroLook = require(Shared:WaitForChild("Online"):WaitForChild("HeroLook")) :: any
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))

local HeroBody: any = nil
do
	local ok, module = pcall(function()
		return require(script.Parent.Parent:WaitForChild("HeroBody"))
	end)
	HeroBody = if ok then module else nil
end

local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold

local LookPicker = {}

local FACE_CAMERA = math.pi * 1.5 -- ToonBody / HeroBody yaw that faces +Z (the preview camera's side)
local IDLE_TURN = 0.22 -- rad/s while not dragged
local DRAG_TURN = 0.012 -- rad per pixel
local FOV = 30

local function bodyList(): { string }
	local out = {}
	for _, class in Classes.All() do
		for _, id in class.Champions do
			local def = ChampionDefinitions[id]
			if def and def.Playable ~= false and not table.find(out, id) then
				table.insert(out, id)
			end
		end
	end
	return out
end

-- Whether a GuiObject is on screen now (its ScreenGui enabled, every ancestor visible).
local function shown(gui: GuiObject): boolean
	local node: Instance? = gui
	while node do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		elseif node:IsA("ScreenGui") then
			return node.Enabled
		end
		node = node.Parent
	end
	return false
end

local function label(props: { [string]: any }): TextLabel
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return UiKit.Label(props)
end

function LookPicker.Build(parent: Instance, opts: { [string]: any }): any
	local size: Vector2 = opts.Size or Vector2.new(900, 460)
	local bodies = bodyList()
	local body: string = if type(opts.Body) == "string" and ChampionDefinitions[opts.Body] then opts.Body else bodies[1]
	local look = HeroLook.Sanitize(opts.Look)
	local alive = true
	local connections: { RBXScriptConnection } = {}

	local root = UiKit.Create("Frame", {
		Name = "LookPicker",
		Position = opts.Position or UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundTransparency = 1,
		Parent = parent,
	})

	local previewW = math.floor(size.X * 0.36)
	local customW = math.max(math.floor(size.X * 0.25), 200)
	local gridW = size.X - previewW - customW - 32

	-- the preview --------------------------------------------------------------------------------------------
	local preview = UiKit.Create("Frame", {
		Size = UDim2.fromOffset(previewW, size.Y),
		BackgroundColor3 = Color3.fromRGB(12, 10, 16),
		BackgroundTransparency = 0.05,
		ClipsDescendants = true,
		Parent = root,
	}, { UiKit.Corner(12) })
	OnlineUi.Well(preview)
	local halos: { Frame } = {}
	for i, scale in { 0.66, 0.5, 0.36 } do
		halos[i] = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.46),
			Size = UDim2.fromScale(scale, scale * previewW / size.Y),
			BackgroundTransparency = 1,
			Parent = preview,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	end
	local viewport: ViewportFrame = UiKit.Create("ViewportFrame", {
		Size = UDim2.new(1, 0, 1, -34),
		BackgroundTransparency = 1,
		Ambient = Color3.fromRGB(170, 160, 150),
		LightColor = Color3.fromRGB(255, 244, 226),
		LightDirection = Vector3.new(-0.6, -1, -0.8),
		Active = true,
		Parent = preview,
	})
	local camera = Instance.new("Camera")
	camera.FieldOfView = FOV
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	local world = Instance.new("WorldModel")
	world.Parent = viewport
	local stand = Instance.new("Model")
	stand.Name = "LookPreview"
	stand.Parent = world
	local fallback = OnlineUi.Medallion(preview, 120, body, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Visible = false,
	})
	local nameLabel = label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 14, 1, -10),
		Size = UDim2.new(1, -28, 0, 20),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = Color3.fromRGB(255, 238, 205),
		Parent = preview,
	})
	label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -14, 1, -12),
		Size = UDim2.fromOffset(120, 14),
		Text = "DRAG TO TURN",
		TextSize = 9,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = preview,
	})

	-- the bodies ---------------------------------------------------------------------------------------------
	local gridX = previewW + 16
	label({
		Position = UDim2.fromOffset(gridX, 0),
		Size = UDim2.fromOffset(gridW, 16),
		Text = "BODY",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD,
		Parent = root,
	})
	local columns = math.max(math.floor((gridW + 8) / 104), 2)
	local cellW = math.floor((gridW - 8 - (columns - 1) * 8) / columns)
	local cellH = 92
	local rows = math.ceil(#bodies / columns)
	local scroller = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(gridX, 22),
		Size = UDim2.fromOffset(gridW, size.Y - 22),
		CanvasSize = UDim2.fromOffset(0, rows * (cellH + 8)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		Parent = root,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.fromOffset(cellW, cellH),
			CellPadding = UDim2.fromOffset(8, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local bodyStrokes: { [string]: UIStroke } = {}

	-- the customization ---------------------------------------------------------------------------------------
	local customX = gridX + gridW + 16
	local custom = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(customX, 0),
		Size = UDim2.fromOffset(size.X - customX, size.Y),
		BackgroundTransparency = 1,
		Parent = root,
	})
	local swatch = 34
	local swatchGap = 10
	local paletteStrokes: { [string]: UIStroke } = {}
	local glowStrokes: { [string]: UIStroke } = {}
	label({ Size = UDim2.new(1, 0, 0, 16), Text = "PALETTE", Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = GOLD, Parent = custom })
	local paletteName = label({
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "",
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = custom,
	})
	local perRow = math.max(math.floor((size.X - customX + swatchGap) / (swatch + swatchGap)), 3)
	local paletteRows = math.ceil(#HeroLook.Palettes / perRow)
	local glowTop = 40 + paletteRows * (swatch + swatchGap) + 14
	label({ Position = UDim2.fromOffset(0, glowTop), Size = UDim2.new(1, 0, 0, 16), Text = "GLOW", Font = Enum.Font.GothamBlack, TextSize = 12, TextColor3 = GOLD, Parent = custom })
	local glowName = label({
		Position = UDim2.fromOffset(0, glowTop + 18),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "",
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		Parent = custom,
	})
	local glowRows = math.ceil(#HeroLook.Glows / perRow)
	label({
		Position = UDim2.fromOffset(0, glowTop + 40 + glowRows * (swatch + swatchGap) + 10),
		Size = UDim2.new(1, 0, 0, 60),
		Text = opts.Note or "Your look is cosmetic: your class, abilities and patron don't change. Other players see it.",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = custom,
	})

	-- state ------------------------------------------------------------------------------------------------------
	local framedFor: string? = nil
	local frameWait = 0
	local yaw = FACE_CAMERA
	local dragging = false
	local lastX = 0

	local function redraw()
		for id, stroke in bodyStrokes do
			stroke.Color = if id == body then GOLD else Theme.PanelStroke
			stroke.Thickness = if id == body then 2.5 else 1.2
		end
		for id, stroke in paletteStrokes do
			stroke.Color = if id == look.Palette then GOLD else OnlineUi.Ink
			stroke.Thickness = if id == look.Palette then 3 else 1.5
		end
		for id, stroke in glowStrokes do
			stroke.Color = if id == look.Glow then GOLD else OnlineUi.Ink
			stroke.Thickness = if id == look.Glow then 3 else 1.5
		end
		local def = ChampionDefinitions[body]
		nameLabel.Text = string.upper(def and def.DisplayName or body)
		for _, p in HeroLook.Palettes do
			if p.Id == look.Palette then
				paletteName.Text = p.Name
			end
		end
		for _, g in HeroLook.Glows do
			if g.Id == look.Glow then
				glowName.Text = g.Name
			end
		end
		local glow = HeroLook.GlowColor(look.Glow)
		for i, halo in halos do
			halo.BackgroundColor3 = glow or Color3.new(0, 0, 0)
			halo.BackgroundTransparency = if glow then 0.9 - i * 0.03 else 1
		end
		OnlineUi.SetMedallion(fallback, body)
	end

	local function changed()
		redraw()
		if opts.OnChanged then
			task.spawn(opts.OnChanged, body, HeroLook.Sanitize(look))
		end
	end

	for index, id in bodies do
		local def = ChampionDefinitions[id]
		local accent = def.Appearance and def.Appearance.Accent or GOLD
		local card: TextButton = UiKit.Create("TextButton", {
			LayoutOrder = index,
			BackgroundColor3 = OnlineUi.Cell,
			AutoButtonColor = false,
			Text = "",
			Parent = scroller,
		}, { UiKit.Corner(8) })
		local stroke = UiKit.Stroke(Theme.PanelStroke, 1.2)
		stroke.Parent = card
		bodyStrokes[id] = stroke
		UiKit.Create("Frame", {
			Size = UDim2.new(1, 0, 0, 40),
			BackgroundColor3 = def.Appearance and def.Appearance.Trim or Theme.PanelLight,
			BorderSizePixel = 0,
			Parent = card,
		}, { UiKit.Corner(8), UiKit.Create("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(0.35, 1) }) })
		OnlineUi.Medallion(card, 46, id, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 8) })
		label({
			Position = UDim2.fromOffset(4, 60),
			Size = UDim2.new(1, -8, 0, 16),
			Text = def.DisplayName or id,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = card,
		})
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -6),
			Size = UDim2.fromOffset(18, 3),
			BackgroundColor3 = accent,
			BorderSizePixel = 0,
			Parent = card,
		})
		card.MouseEnter:Connect(function()
			if id ~= body then
				stroke.Color = OnlineUi.GoldDeep
			end
		end)
		card.MouseLeave:Connect(function()
			if id ~= body then
				stroke.Color = Theme.PanelStroke
			end
		end)
		card.Activated:Connect(function()
			if body ~= id then
				body = id
				yaw = FACE_CAMERA
				OnlineUi.Sound("ui_click")
				changed()
			end
		end)
	end

	local function swatchRow(list: { any }, top: number, strokes: { [string]: UIStroke }, pick: (string) -> ())
		for index, entry in list do
			local col = (index - 1) % perRow
			local row = math.floor((index - 1) / perRow)
			local button: TextButton = UiKit.Create("TextButton", {
				Position = UDim2.fromOffset(col * (swatch + swatchGap), top + row * (swatch + swatchGap)),
				Size = UDim2.fromOffset(swatch, swatch),
				BackgroundColor3 = entry.Color,
				AutoButtonColor = false,
				Text = if entry.Id == "None" then "×" else "",
				TextColor3 = Theme.Subtext,
				TextSize = 16,
				Font = Enum.Font.GothamBlack,
				Parent = custom,
			}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			local stroke = UiKit.Stroke(OnlineUi.Ink, 1.5)
			stroke.Parent = button
			strokes[entry.Id] = stroke
			button.Activated:Connect(function()
				OnlineUi.Sound("ui_click")
				pick(entry.Id)
			end)
		end
	end
	swatchRow(HeroLook.Palettes, 40, paletteStrokes, function(id)
		if look.Palette ~= id then
			look.Palette = id
			changed()
		end
	end)
	swatchRow(HeroLook.Glows, glowTop + 40, glowStrokes, function(id)
		if look.Glow ~= id then
			look.Glow = id
			changed()
		end
	end)

	-- drag to turn
	table.insert(connections, viewport.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			lastX = input.Position.X
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			yaw += (input.Position.X - lastX) * DRAG_TURN
			lastX = input.Position.X
		end
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))

	-- the preview body, every frame while on screen
	local state: any = { Feet = Vector3.zero, Yaw = yaw, Pose = nil, Alive = true, Downed = false, Opacity = 1, Tint = Color3.new(1, 1, 1), Preview = true }
	table.insert(connections, RunService.RenderStepped:Connect(function(dt)
		if not alive or not shown(preview) then
			return
		end
		if not dragging then
			yaw += dt * IDLE_TURN
		end
		local drawn = false
		if HeroBody and HeroBody.Available(body) then
			state.Yaw = yaw
			state.Tint = HeroLook.Tint(look.Palette)
			local ok, result = pcall(HeroBody.Draw, stand, body, state)
			drawn = ok and result == true
		elseif HeroBody then
			HeroBody.Release(stand)
		end
		fallback.Visible = not drawn
		viewport.Visible = drawn
		if drawn and framedFor ~= body then
			-- frame the body from its bounding box (the frame after it was built and placed)
			frameWait += 1
			if frameWait >= 2 then
				frameWait = 0
				framedFor = body
				local ok, cf, extents = pcall(function()
					return stand:GetBoundingBox()
				end)
				if ok and cf and extents then
					-- idle poses raise weapons (Khepri's maul) past the measured box: leave headroom, and fit wide bodies too
					local height = math.max(extents.Y, extents.X * 0.8, 2)
					local center = Vector3.new(0, cf.Position.Y, 0)
					local distance = (height * 0.8) / math.tan(math.rad(FOV / 2))
					camera.CFrame = CFrame.lookAt(center + Vector3.new(0, height * 0.06, distance), center)
				end
			end
		end
	end))

	redraw()

	local picker = {}
	function picker.Get(): (string, any)
		return body, HeroLook.Sanitize(look)
	end
	function picker.Set(newBody: string?, newLook: any?)
		if type(newBody) == "string" and ChampionDefinitions[newBody] then
			body = newBody
		end
		if newLook ~= nil then
			look = HeroLook.Sanitize(newLook)
		end
		redraw()
	end
	function picker.Destroy()
		if not alive then
			return
		end
		alive = false
		for _, c in connections do
			c:Disconnect()
		end
		if HeroBody then
			pcall(HeroBody.Release, stand)
		end
		root:Destroy()
	end
	return picker
end

-- The APPEARANCE window ---------------------------------------------------------------------------------------------

local windowGui: ScreenGui? = nil
local current: any = nil

local function closeWindow()
	if current then
		current.Destroy()
		current = nil
	end
	if windowGui then
		windowGui:Destroy()
		windowGui = nil
	end
end

function LookPicker.Close()
	closeWindow()
end

function LookPicker.Open(opts: { [string]: any })
	closeWindow()
	local startBody = opts.Body
	local startLook = HeroLook.Sanitize(opts.Look)
	local gui = OnlineUi.Gui("OnlineLookPicker", 38) -- over the abilities (35) / talents (37), under the game menu (40)
	windowGui = gui
	local backdrop = UiKit.Create("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		AutoButtonColor = false,
		Text = "",
		Parent = gui,
	})
	local W, H = 1060, 600
	local window = OnlineUi.Window({
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		Parent = backdrop,
	})
	UiKit.AutoScale(window, 720)
	OnlineUi.Title(window, opts.Title or "APPEARANCE", UDim2.fromOffset(24, 16))
	label({
		Position = UDim2.fromOffset(24, 54),
		Size = UDim2.new(1, -96, 0, 16),
		Text = "Any body for any class, tinted and glowing as you like. Free; the body changes at the shrine of Helios' Rest (or in a town).",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		Parent = window,
	})
	OnlineUi.CloseButton(window, closeWindow)
	local confirm: TextButton
	local function update(body: string, look: any)
		local bodyChanged = body ~= startBody
		local lookChanged = not HeroLook.Same(look, startLook)
		local def = ChampionDefinitions[body]
		confirm.Text = if bodyChanged then string.format("WEAR %s", string.upper(def and def.DisplayName or body))
			elseif lookChanged then "SAVE LOOK"
			else "CURRENT LOOK"
		OnlineUi.SetEnabled(confirm, bodyChanged or lookChanged)
	end
	current = LookPicker.Build(window, {
		Position = UDim2.fromOffset(24, 84),
		Size = Vector2.new(W - 48, H - 84 - 86),
		Body = startBody,
		Look = startLook,
		Note = opts.Note,
		OnChanged = function(body, look)
			if confirm then
				update(body, look)
			end
		end,
	})
	confirm = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -24, 1, -20),
		Size = UDim2.fromOffset(260, 46),
		Text = "CURRENT LOOK",
		TextSize = 17,
		Parent = window,
	}, true, function()
		if confirm:GetAttribute("Enabled") ~= true or not current then
			return
		end
		local body, look = current.Get()
		local bodyChanged = body ~= startBody
		local lookChanged = not HeroLook.Same(look, startLook)
		closeWindow()
		if opts.OnConfirm then
			opts.OnConfirm(body, look, bodyChanged, lookChanged)
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -20),
		Size = UDim2.fromOffset(120, 46),
		Text = "CANCEL",
		TextSize = 16,
		Parent = window,
	}, false, closeWindow)
	update(startBody, startLook)
end

return LookPicker
