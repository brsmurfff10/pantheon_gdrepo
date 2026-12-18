-- Pantheon Online photo mode (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass"). The PhotoMode key
-- (Keybinds, default F6; also the debug event "PhotoMode") toggles it while you are in the world.
--  * Hides every HUD (each ScreenGui / BillboardGui in PlayerGui, kept hidden while on, and Roblox's core UI), stops
--    casting (AbilityController.SetSuppressed) and walking (InputController.SetBlocked).
--  * A free camera (CameraController.SetOverride) orbiting your hero: drag with either mouse button to orbit, wheel
--    to zoom, WASD to pan and Q / E to raise and lower the focus, all within PAN_RADIUS of the hero.
--  * The panel (left): field of view slider, depth of field (on/off + blur strength), filters (None, Warm, Cool,
--    Noir, Vivid, Sepia; a ColorCorrectionEffect), nameplates on/off, pose with an emote, SNAP and EXIT. H hides the
--    panel for a clean frame.
--  * SNAP (or Space): the panel hides, Roblox's CaptureService takes the screenshot (and offers to save it to your
--    captures when it can), then a white flash and the shutter sound.
-- Leaving restores every gui, the core UI, the camera, the effects and the controls exactly as they were. The local
-- (non-replicated) player attribute PhotoMode is true while it's on (DuelUi won't start watching then).
-- API: PhotoMode.Start(), PhotoMode.Toggle(on?), PhotoMode.IsOn() -> boolean

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Keybinds = require(Shared:WaitForChild("Keybinds"))
local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local Emotes: any = nil
do
	local ok, result = pcall(function()
		return require(Shared:WaitForChild("Online"):WaitForChild("Emotes"))
	end)
	Emotes = if ok then result else nil
end

local PhotoMode = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local PAN_RADIUS = 40 -- studs the focus may wander from the hero
local MIN_DIST, MAX_DIST = 4, 80
local PAN_SPEED = 18 -- studs / s
local ORBIT_SPEED = 0.006 -- radians per pixel
local PANEL_W = 250

local FILTERS = {
	{ Id = "None" },
	{ Id = "Warm", Tint = Color3.fromRGB(255, 232, 205), Saturation = 0.1, Contrast = 0.05, Brightness = 0.02 },
	{ Id = "Cool", Tint = Color3.fromRGB(205, 225, 255), Saturation = -0.05, Contrast = 0.04, Brightness = 0 },
	{ Id = "Noir", Tint = Color3.new(1, 1, 1), Saturation = -1, Contrast = 0.28, Brightness = -0.03 },
	{ Id = "Vivid", Tint = Color3.new(1, 1, 1), Saturation = 0.45, Contrast = 0.12, Brightness = 0.01 },
	{ Id = "Sepia", Tint = Color3.fromRGB(255, 226, 180), Saturation = -0.7, Contrast = 0.08, Brightness = 0 },
}

local on = false
local gui: ScreenGui? = nil
local panel: Frame? = nil
local flash: Frame? = nil
local hint: TextLabel? = nil
local panelHidden = false

-- what we hid, to restore
local hiddenGuis: { [LayerCollector]: boolean } = {}
local coreStates: { [Enum.CoreGuiType]: boolean } = {}
local guiAddedConn: RBXScriptConnection? = nil
local renderConn: RBXScriptConnection? = nil
local inputConns: { RBXScriptConnection } = {}

-- camera state
local yaw, pitch, dist = 0, math.rad(25), 18
local fov = 50
local focusOffset = Vector3.zero
local dragging = false
local showPlates = false
local dofOn = false
local dofStrength = 0.5
local filterId = "None"
local dof: DepthOfFieldEffect? = nil
local grade: ColorCorrectionEffect? = nil
local controls: { [string]: any } = {}

local function lazy(name: string, parent: Instance): any
	local module = parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function controller(name: string): any
	return lazy(name, script.Parent.Parent)
end

local function heroRoot(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

function PhotoMode.IsOn(): boolean
	return on
end

----------------------------------------------------------------------------------------------------
-- Hiding and restoring the HUD
----------------------------------------------------------------------------------------------------

local function shouldHide(g: Instance): boolean
	if g == gui or not g:IsA("LayerCollector") then
		return false
	end
	if g:IsA("BillboardGui") and showPlates then
		return false
	end
	return true
end

local function hideGui(g: Instance)
	if not shouldHide(g) then
		return
	end
	local lc = g :: LayerCollector
	if hiddenGuis[lc] == nil then
		hiddenGuis[lc] = lc.Enabled
	end
	lc.Enabled = false
end

local function hideAll()
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return
	end
	for _, g in playerGui:GetChildren() do
		hideGui(g)
	end
end

local function restorePlates()
	-- the nameplates toggle: give the billboards back their own state
	for g, was in hiddenGuis do
		if g:IsA("BillboardGui") then
			g.Enabled = was
			hiddenGuis[g] = nil
		end
	end
end

local CORE_TYPES = {
	Enum.CoreGuiType.Chat,
	Enum.CoreGuiType.PlayerList,
	Enum.CoreGuiType.Health,
	Enum.CoreGuiType.EmotesMenu,
	Enum.CoreGuiType.Backpack,
}

local function hideCore()
	table.clear(coreStates)
	for _, kind in CORE_TYPES do
		local ok, state = pcall(StarterGui.GetCoreGuiEnabled, StarterGui, kind)
		if ok then
			coreStates[kind] = state
			pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, false)
		end
	end
end

local function restoreCore()
	for kind, state in coreStates do
		pcall(StarterGui.SetCoreGuiEnabled, StarterGui, kind, state)
	end
	table.clear(coreStates)
end

----------------------------------------------------------------------------------------------------
-- Effects
----------------------------------------------------------------------------------------------------

local function applyFilter()
	local camera = workspace.CurrentCamera
	local def = FILTERS[1]
	for _, f in FILTERS do
		if f.Id == filterId then
			def = f
		end
	end
	if def.Id == "None" then
		if grade then
			grade:Destroy()
			grade = nil
		end
	else
		if not grade or not grade.Parent then
			grade = Instance.new("ColorCorrectionEffect")
			grade.Name = "PhotoModeFilter";
			(grade :: ColorCorrectionEffect).Parent = camera
		end
		local g = grade :: ColorCorrectionEffect
		g.TintColor = def.Tint
		g.Saturation = def.Saturation
		g.Contrast = def.Contrast
		g.Brightness = def.Brightness
	end
	for id, button in controls.Filters or {} do
		button.BackgroundColor3 = if id == filterId then GOLD else Theme.PanelLight
		button.TextColor3 = if id == filterId then OnlineUi.Ink else Theme.Text
	end
end

local function applyDof()
	if not dofOn then
		if dof then
			dof:Destroy()
			dof = nil
		end
	else
		if not dof or not dof.Parent then
			dof = Instance.new("DepthOfFieldEffect")
			dof.Name = "PhotoModeDof";
			(dof :: DepthOfFieldEffect).Parent = workspace.CurrentCamera
		end
		local d = dof :: DepthOfFieldEffect
		d.FarIntensity = dofStrength
		d.NearIntensity = dofStrength * 0.6
		d.InFocusRadius = 6
	end
	if controls.Dof then
		controls.Dof.Text = if dofOn then "DEPTH OF FIELD: ON" else "DEPTH OF FIELD: OFF"
	end
end

local function clearEffects()
	if dof then
		dof:Destroy()
		dof = nil
	end
	if grade then
		grade:Destroy()
		grade = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Camera
----------------------------------------------------------------------------------------------------

local function focusPoint(): Vector3
	local root = heroRoot()
	local base = if root then root.Position else Vector3.zero
	return base + Vector3.new(0, 1.5, 0) + focusOffset
end

local function shot(_dt: number): (CFrame, number)
	local focus = focusPoint()
	local offset = CFrame.Angles(0, yaw, 0) * CFrame.Angles(-pitch, 0, 0) * Vector3.new(0, 0, dist)
	local eye = focus + offset
	if dof then
		dof.FocusDistance = (eye - focus).Magnitude
	end
	return CFrame.lookAt(eye, focus), fov
end

local function pan(dt: number)
	local move = Vector3.zero
	if UserInputService:GetFocusedTextBox() then
		return
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then
		move += Vector3.new(0, 0, -1)
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then
		move += Vector3.new(0, 0, 1)
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then
		move += Vector3.new(-1, 0, 0)
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then
		move += Vector3.new(1, 0, 0)
	end
	local rise = 0
	if UserInputService:IsKeyDown(Enum.KeyCode.E) then
		rise += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.Q) then
		rise -= 1
	end
	if move.Magnitude > 0 then
		move = CFrame.Angles(0, yaw, 0):VectorToWorldSpace(move.Unit)
	end
	local nextOffset = focusOffset + (move + Vector3.new(0, rise, 0)) * PAN_SPEED * dt
	if nextOffset.Magnitude > PAN_RADIUS then
		nextOffset = nextOffset.Unit * PAN_RADIUS
	end
	focusOffset = Vector3.new(nextOffset.X, math.clamp(nextOffset.Y, -2, 20), nextOffset.Z)
end

----------------------------------------------------------------------------------------------------
-- Panel
----------------------------------------------------------------------------------------------------

local function overPanel(position: Vector2): boolean
	local p = panel
	if not p or not p.Visible then
		return false
	end
	local at, size = p.AbsolutePosition, p.AbsoluteSize
	return position.X >= at.X and position.X <= at.X + size.X and position.Y >= at.Y and position.Y <= at.Y + size.Y
end

-- A label + a draggable slider; onChange(alpha 0..1).
local function slider(parent: Instance, order: number, label: string, alpha: number, onChange: (number) -> string): ()
	local holder = UiKit.Create("Frame", {
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 40),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	local text = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 16),
		Text = label,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = holder,
	})
	local track = UiKit.Create("TextButton", {
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 10),
		BackgroundColor3 = Theme.PanelLight,
		AutoButtonColor = false,
		Text = "",
		Parent = holder,
	}, { UiKit.Corner(5) })
	local fill = UiKit.Create("Frame", {
		Size = UDim2.fromScale(alpha, 1),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		Parent = track,
	}, { UiKit.Corner(5) })
	local held = false
	local function setFrom(x: number)
		local a = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		fill.Size = UDim2.fromScale(a, 1)
		text.Text = label .. "  " .. onChange(a)
	end
	text.Text = label .. "  " .. onChange(alpha)
	track.MouseButton1Down:Connect(function(x: number)
		held = true
		setFrom(x)
	end)
	table.insert(inputConns, UserInputService.InputChanged:Connect(function(input)
		if held and input.UserInputType == Enum.UserInputType.MouseMovement then
			setFrom(input.Position.X)
		end
	end))
	table.insert(inputConns, UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			held = false
		end
	end))
end

local function sectionLabel(parent: Instance, order: number, text: string)
	UiKit.Label({
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, 18),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	})
end

local snap: () -> ()

local function buildPanel()
	local g = OnlineUi.Gui("OnlinePhotoMode", 80)
	g.Enabled = false
	gui = g
	-- swallows world clicks while photo mode is on (orbit drags start on it)
	local catcher = UiKit.Create("TextButton", {
		Name = "Catcher",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Parent = g,
	})
	catcher.MouseButton1Down:Connect(function()
		dragging = true
	end)
	catcher.MouseButton2Down:Connect(function()
		dragging = true
	end)

	local p = OnlineUi.Window({
		Name = "Panel",
		Position = UDim2.fromOffset(16, 80),
		Size = UDim2.fromOffset(PANEL_W, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = g,
	})
	panel = p
	UiKit.AutoScale(p, 900)
	OnlineUi.Title(p, "PHOTO MODE")
	local body = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(16, 52),
		Size = UDim2.new(1, -32, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = p,
	}, {
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }),
	})
	UiKit.Create("UIPadding", { PaddingBottom = UDim.new(0, 16), Parent = p })

	slider(body, 1, "FIELD OF VIEW", (fov - 20) / 70, function(a)
		fov = math.floor(20 + a * 70 + 0.5)
		return tostring(fov) .. "°"
	end)

	sectionLabel(body, 2, "DEPTH OF FIELD")
	controls.Dof = OnlineUi.Button({
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 26),
		Text = "DEPTH OF FIELD: OFF",
		TextSize = 12,
		Parent = body,
	}, false, function()
		dofOn = not dofOn
		applyDof()
	end)
	slider(body, 4, "BLUR", dofStrength, function(a)
		dofStrength = a
		if dof then
			applyDof()
		end
		return string.format("%d%%", math.floor(a * 100 + 0.5))
	end)

	sectionLabel(body, 5, "FILTER")
	local grid = UiKit.Create("Frame", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = body,
	}, { UiKit.Create("UIGridLayout", { CellSize = UDim2.new(0.333, -4, 0, 24), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder }) })
	controls.Filters = {}
	for i, f in FILTERS do
		controls.Filters[f.Id] = OnlineUi.Button({
			LayoutOrder = i,
			Text = string.upper(f.Id),
			TextSize = 11,
			Parent = grid,
		}, false, function()
			filterId = f.Id
			applyFilter()
		end)
	end

	sectionLabel(body, 7, "SCENE")
	controls.Plates = OnlineUi.Button({
		LayoutOrder = 8,
		Size = UDim2.new(1, 0, 0, 26),
		Text = "NAMEPLATES: HIDDEN",
		TextSize = 12,
		Parent = body,
	}, false, function()
		showPlates = not showPlates
		controls.Plates.Text = if showPlates then "NAMEPLATES: SHOWN" else "NAMEPLATES: HIDDEN"
		if showPlates then
			restorePlates()
		else
			hideAll()
		end
	end)

	if Emotes and type(Emotes.Order) == "table" then
		sectionLabel(body, 9, "POSE")
		local poses = UiKit.Create("Frame", {
			LayoutOrder = 10,
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundTransparency = 1,
			Parent = body,
		}, { UiKit.Create("UIGridLayout", { CellSize = UDim2.new(0.25, -4, 0, 24), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder }) })
		for i, id in Emotes.Order do
			local def = Emotes.Defs[id]
			OnlineUi.Button({
				LayoutOrder = i,
				Text = if def then def.Label else id,
				TextSize = 11,
				Parent = poses,
			}, false, function()
				local emoteUi = lazy("EmoteUi", script.Parent)
				if emoteUi and type(emoteUi.Play) == "function" then
					emoteUi.Play(id)
				else
					OnlineClient.Send("Emote", id)
				end
			end)
		end
	end

	local row = UiKit.Create("Frame", {
		LayoutOrder = 20,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Parent = body,
	})
	OnlineUi.Button({
		Size = UDim2.new(0.5, -3, 1, 0),
		Text = "◆ SNAP",
		Parent = row,
	}, true, function()
		snap()
	end)
	OnlineUi.Button({
		Position = UDim2.new(0.5, 3, 0, 0),
		Size = UDim2.new(0.5, -3, 1, 0),
		Text = "EXIT",
		Parent = row,
	}, false, function()
		PhotoMode.Toggle(false)
	end)
	UiKit.Label({
		LayoutOrder = 21,
		Size = UDim2.new(1, 0, 0, 44),
		Text = "Drag: orbit · Wheel: zoom · WASD: pan · Q/E: down/up · Space: snap · H: hide panel",
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextWrapped = true,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = body,
	})

	hint = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.fromOffset(420, 18),
		Text = "",
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextStrokeTransparency = 0.6,
		Parent = g,
	})
	flash = UiKit.Create("Frame", {
		Name = "Flash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 50,
		Active = false,
		Parent = g,
	})
end

snap = function()
	if not on or not gui then
		return
	end
	local p = panel
	local hadPanel = p ~= nil and p.Visible
	if p then
		p.Visible = false
	end
	if hint then
		hint.Visible = false
	end
	task.spawn(function()
		RunService.RenderStepped:Wait()
		RunService.RenderStepped:Wait()
		local captured = false
		pcall(function()
			local CaptureService = game:GetService("CaptureService")
			CaptureService:CaptureScreenshot(function(contentId: any)
				captured = true
				pcall(function()
					CaptureService:PromptSaveCapturesToGallery({ contentId }, function() end)
				end)
			end)
		end)
		task.wait(0.05)
		if flash then
			flash.BackgroundTransparency = 0.1
			TweenService:Create(flash, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }):Play()
		end
		OnlineUi.Sound("ui_click")
		task.wait(0.5)
		if on then
			if p and hadPanel and not panelHidden then
				p.Visible = true
			end
			if hint then
				hint.Visible = true
				if not captured then
					hint.Text = "Snap! (Use Roblox's screenshot button if no capture prompt appeared.)"
				end
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- On / off
----------------------------------------------------------------------------------------------------

local function setControlsBlocked(blocked: boolean)
	local ability = controller("AbilityController")
	if ability and type(ability.SetSuppressed) == "function" then
		pcall(ability.SetSuppressed, "PhotoMode", blocked)
	end
	local input = controller("InputController")
	if input and type(input.SetBlocked) == "function" then
		pcall(input.SetBlocked, "PhotoMode", blocked)
	end
end

local function enter()
	local root = heroRoot()
	if on or not root or not gui then
		return
	end
	on = true
	player:SetAttribute("PhotoMode", true)
	-- start where the game camera is looking from
	local camera = workspace.CurrentCamera
	if camera then
		local look = camera.CFrame.Position - (root.Position + Vector3.new(0, 1.5, 0))
		dist = math.clamp(look.Magnitude, MIN_DIST, MAX_DIST)
		yaw = math.atan2(look.X, look.Z)
		pitch = math.clamp(math.asin(math.clamp(look.Unit.Y, -1, 1)), math.rad(-10), math.rad(80))
		fov = math.clamp(math.floor(camera.FieldOfView + 0.5), 20, 90)
	end
	focusOffset = Vector3.zero
	panelHidden = false
	hideAll()
	hideCore()
	setControlsBlocked(true)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		guiAddedConn = playerGui.ChildAdded:Connect(function(child)
			task.defer(hideGui, child)
		end)
	end
	gui.Enabled = true
	if panel then
		panel.Visible = true
	end
	if hint then
		hint.Visible = true
		local ok, label = pcall(Keybinds.ActionLabel, player, "PhotoMode")
		hint.Text = "Photo mode · " .. (if ok then label else "F6") .. " to leave"
	end
	applyFilter()
	applyDof()
	local cam = controller("CameraController")
	renderConn = RunService.RenderStepped:Connect(function(dt)
		if not on then
			return
		end
		pan(dt)
		if cam and type(cam.SetOverride) == "function" then
			cam.SetOverride(shot) -- re-asserted: menus may reset the override
		end
		-- keep the HUD down (some controllers re-enable their billboards every frame)
		for g in hiddenGuis do
			if g.Parent and g.Enabled and shouldHide(g) then
				g.Enabled = false
			end
		end
		if not heroRoot() or not OnlineClient.InWorld() then
			PhotoMode.Toggle(false)
		end
	end)
	OnlineUi.Sound("ui_click")
end

local function leave()
	if not on then
		return
	end
	on = false
	player:SetAttribute("PhotoMode", nil)
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	if guiAddedConn then
		guiAddedConn:Disconnect()
		guiAddedConn = nil
	end
	local cam = controller("CameraController")
	if cam and type(cam.SetOverride) == "function" then
		cam.SetOverride(nil)
	end
	-- the main menu may want its own shot back
	local menu = controller("MainMenuController")
	if menu and type(menu.RefreshCamera) == "function" then
		pcall(menu.RefreshCamera)
	end
	clearEffects()
	for g, was in hiddenGuis do
		if g.Parent then
			g.Enabled = was
		end
	end
	table.clear(hiddenGuis)
	restoreCore()
	setControlsBlocked(false)
	dragging = false
	if gui then
		gui.Enabled = false
	end
end

function PhotoMode.Toggle(want: boolean?)
	local target = if want == nil then not on else want
	if target then
		if OnlineClient.InWorld() then
			enter()
		end
	else
		leave()
	end
end

function PhotoMode.Start()
	buildPanel()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if on then
			if UserInputService:GetFocusedTextBox() then
				return
			end
			if input.KeyCode == Enum.KeyCode.Space then
				snap()
				return
			elseif input.KeyCode == Enum.KeyCode.H then
				panelHidden = not panelHidden
				if panel then
					panel.Visible = not panelHidden
				end
				return
			end
		end
		if not OnlineUi.KeysAllowed(input, gameProcessed) then
			return
		end
		local ok, pressed = pcall(Keybinds.Pressed, "PhotoMode", input.KeyCode)
		if ok and pressed then
			PhotoMode.Toggle()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 then
			dragging = false
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if not on then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement and dragging then
			yaw -= input.Delta.X * ORBIT_SPEED
			pitch = math.clamp(pitch + input.Delta.Y * ORBIT_SPEED, math.rad(-10), math.rad(80))
		elseif input.UserInputType == Enum.UserInputType.MouseWheel then
			local position = UserInputService:GetMouseLocation()
			if not overPanel(Vector2.new(position.X, position.Y)) then
				dist = math.clamp(dist * (1 - input.Position.Z * 0.1), MIN_DIST, MAX_DIST)
			end
		end
	end)
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "PhotoMode" then
			PhotoMode.Toggle(if type(data) == "table" and type(data.On) == "boolean" then data.On else nil)
		elseif kind == "InWorld" and data ~= true then
			PhotoMode.Toggle(false)
		end
	end)
end

return PhotoMode
