-- Shared building blocks and theme for lobby / match / leaderboard screens.

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ranks = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Ranks"))
local Ornament = require(script.Parent:WaitForChild("Ornament"))

local UiKit = {}

UiKit.Ornament = Ornament

-- Warm, carved-bronze palette (see Ui/Ornament): umber panels, bronze edges, ivory text, parchment subtext.
UiKit.Theme = table.freeze({
	Panel = Color3.fromRGB(18, 15, 17),
	PanelLight = Color3.fromRGB(44, 36, 33),
	PanelStroke = Color3.fromRGB(116, 88, 52),
	Text = Color3.fromRGB(246, 239, 226),
	Subtext = Color3.fromRGB(186, 174, 152),
	Accent = Color3.fromRGB(240, 196, 92), -- gold (was a violet that leaked into Trials and menu buttons)
	Ally = Color3.fromRGB(90, 185, 255),
	Enemy = Color3.fromRGB(255, 90, 90),
	Good = Color3.fromRGB(110, 230, 120),
	Bad = Color3.fromRGB(255, 95, 85),
	Warning = Color3.fromRGB(255, 200, 90),
})

local Theme = UiKit.Theme

function UiKit.Create(className: string, props: { [string]: any }, children: { Instance }?): any
	local instance = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			(instance :: any)[key] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	if props.Parent then
		instance.Parent = props.Parent
	end
	return instance
end

-- One corner language for every screen (the carved-plate look, Ui/Ornament): rectangles get the 3 px token corner;
-- a radius big enough to make its frame a pill or a circle (2 x radius >= 70% of the short side) is kept as asked.
-- Decided once the frame has a size, and again if it is resized.
UiKit.Radius = 3
function UiKit.Corner(radius: number): UICorner
	local corner = UiKit.Create("UICorner", { CornerRadius = UDim.new(0, radius) })
	if radius <= UiKit.Radius + 1 then
		return corner
	end
	local watched: Instance? = nil
	local function fit()
		local frame = corner.Parent
		if frame and frame:IsA("GuiObject") then
			-- unscaled size where the frame is sized in pixels (a UIScale above shrinks both it and the corner)
			local size = frame.Size
			local w = if size.X.Scale == 0 and size.X.Offset > 0 then size.X.Offset else frame.AbsoluteSize.X
			local h = if size.Y.Scale == 0 and size.Y.Offset > 0 then size.Y.Offset else frame.AbsoluteSize.Y
			local short = math.min(w, h)
			if short > 0 then
				corner.CornerRadius = UDim.new(0, if radius * 2 >= short * 0.7 then radius else UiKit.Radius)
			end
		end
	end
	corner.AncestryChanged:Connect(function()
		local frame = corner.Parent
		if frame and frame ~= watched and frame:IsA("GuiObject") then
			watched = frame
			frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		end
		fit()
	end)
	return corner
end

function UiKit.Stroke(color: Color3, thickness: number): UIStroke
	return UiKit.Create("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
end

function UiKit.Padding(pixels: number): UIPadding
	local p = UDim.new(0, pixels)
	return UiKit.Create("UIPadding", { PaddingTop = p, PaddingBottom = p, PaddingLeft = p, PaddingRight = p })
end

function UiKit.Label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = props.TextColor3 or Theme.Text
	return UiKit.Create("TextLabel", props)
end

function UiKit.Panel(props: { [string]: any }): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or Theme.Panel
	props.BackgroundTransparency = props.BackgroundTransparency or 0.08
	local panel = UiKit.Create("Frame", props, { UiKit.Corner(4), UiKit.Stroke(Theme.PanelStroke, 2) })
	local body = UiKit.Create("UIGradient", { Name = "Body", Color = Ornament.Body, Rotation = 90, Parent = panel })
	panel.ChildAdded:Connect(function(child) -- a screen that brings its own gradient wins
		if child:IsA("UIGradient") and child ~= body and body.Parent then
			body:Destroy()
		end
	end)
	return panel
end

-- Styled button: a carved plate (a bevel over its colour, so screens that recolour it keep their colour), a bronze
-- edge that lights up on hover, a light line along the top and a squash when pressed. Text-only buttons (background
-- transparent) get no edge or top line at rest, only the hover outline. `onActivated` runs on click.
local HOVER = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PRESS = TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local RELEASE = TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

function UiKit.Button(props: { [string]: any }, onActivated: () -> ()): TextButton
	props.BackgroundColor3 = props.BackgroundColor3 or Theme.Accent
	props.Font = props.Font or Enum.Font.GothamBlack
	props.TextColor3 = props.TextColor3 or Color3.fromRGB(24, 14, 6)
	props.AutoButtonColor = false
	local bare = (props.BackgroundTransparency or 0) >= 0.9
	local button: TextButton = UiKit.Create("TextButton", props, { UiKit.Corner(3) })
	local bevel = UiKit.Create("UIGradient", { Name = "Bevel", Color = Ornament.Bevel, Rotation = 90, Parent = button })
	-- a screen that brings its own gradient wins
	button.ChildAdded:Connect(function(child)
		if child:IsA("UIGradient") and child ~= bevel and bevel.Parent then
			bevel:Destroy()
		end
	end)
	local restThickness = if bare then 0 else 1
	local restTransparency = 0.3
	local stroke = UiKit.Stroke(Ornament.Palette.Bronze, restThickness)
	stroke.Transparency = restTransparency
	stroke.Parent = button
	Ornament.Highlight(button)
	local scale = UiKit.Create("UIScale", { Name = "Press", Parent = button })
	button.MouseEnter:Connect(function()
		TweenService:Create(stroke, HOVER, { Thickness = 2, Transparency = 0 }):Play()
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(stroke, HOVER, { Thickness = restThickness, Transparency = restTransparency }):Play()
		TweenService:Create(scale, RELEASE, { Scale = 1 }):Play()
	end)
	button.MouseButton1Down:Connect(function()
		TweenService:Create(scale, PRESS, { Scale = 0.95 }):Play()
	end)
	button.MouseButton1Up:Connect(function()
		TweenService:Create(scale, RELEASE, { Scale = 1 }):Play()
	end)
	button.Activated:Connect(onActivated)
	return button
end

-- Rank badge: tier-coloured pill with the tier name.
function UiKit.TierBadge(props: { [string]: any }): (Frame, (tierId: string) -> ())
	local badge: Frame = UiKit.Create("Frame", props, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local text = UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = Color3.fromRGB(16, 12, 24),
		Parent = badge,
	})
	UiKit.Create("UIPadding", {
		PaddingLeft = UDim.new(0, 6),
		PaddingRight = UDim.new(0, 6),
		PaddingTop = UDim.new(0, 2),
		PaddingBottom = UDim.new(0, 2),
		Parent = text,
	})
	local function set(tierId: string)
		local tier = Ranks.Get(tierId) or Ranks.Tiers[1]
		badge.BackgroundColor3 = tier.Color
		text.Text = string.upper(tier.Name)
	end
	return badge, set
end

-- Scales a root frame with screen height so layouts hold from small laptops to large monitors.
-- Scales `root` with the screen height (1 at `referenceHeight`), and never lets it outgrow the screen:
-- the scale is capped so the whole window (its unscaled size) fits inside its ScreenGui with a margin.
-- Refits when the screen or the window's own Size changes (e.g. a picker that grows with the roster).
local FIT_MARGIN = 12
local PHONE_SHORT_SIDE = 520 -- px: a screen whose short side is under this is a phone
local PHONE_FLOOR = 0.85 -- the least a window that fits is scaled to on a phone

-- `bottomReserve` (px) keeps that much of the screen's foot free (the hotbar): the window fits the screen above it.
-- `phoneFloor` (windows, not HUD pieces): on a phone the window is drawn at least that big (UiKit.PhoneFloor = 0.85)
-- when it still fits, instead of 0.65 (8 px text).
UiKit.PhoneFloor = PHONE_FLOOR
function UiKit.IsPhone(): boolean
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(1920, 1080)
	return math.min(size.X, size.Y) < PHONE_SHORT_SIDE
end
function UiKit.AutoScale(root: GuiObject, referenceHeight: number, bottomReserve: number?, phoneFloor: number?)
	local scale = UiKit.Create("UIScale", { Parent = root })
	local camera = workspace.CurrentCamera
	local function available(): Vector2
		local layer = root:FindFirstAncestorWhichIsA("LayerCollector")
		-- a disabled ScreenGui reports a stale size (windows are built hidden): measure the viewport instead
		if layer and layer:IsA("ScreenGui") and layer.Enabled and layer.AbsoluteSize.Magnitude > 0 then
			return layer.AbsoluteSize
		end
		return if camera then camera.ViewportSize else Vector2.new(referenceHeight * 16 / 9, referenceHeight)
	end
	local function update()
		local screen = available()
		-- the settings window's Interface Scale (local player attribute UiScale, set by GraphicsSettings)
		local localPlayer = game:GetService("Players").LocalPlayer
		local uiScale = localPlayer and localPlayer:GetAttribute("UiScale")
		local raw = math.clamp(screen.Y / referenceHeight, 0.65, 1.3)
		if phoneFloor and math.min(screen.X, screen.Y) < PHONE_SHORT_SIDE then
			-- phones (a ~390 px tall landscape screen): 0.65 x 13 px text read as 8 px; a window that fits is drawn
			-- at phoneFloor at least (the fit below still keeps it on screen, so it is never smaller than before)
			raw = math.max(raw, phoneFloor)
		end
		local base = raw * (if typeof(uiScale) == "number" then math.clamp(uiScale, 0.6, 1.5) else 1)
		-- The window's size before scaling: offsets plus the scale parts of its parent's size.
		local parent = root.Parent
		local parentSize = if parent and parent:IsA("GuiBase2d") then parent.AbsoluteSize else screen
		local width = root.Size.X.Offset + root.Size.X.Scale * parentSize.X
		local height = root.Size.Y.Offset + root.Size.Y.Scale * parentSize.Y
		local fit = math.huge
		if width > 0 then
			fit = math.min(fit, (screen.X - FIT_MARGIN * 2) / width)
		end
		if height > 0 then
			fit = math.min(fit, (screen.Y - FIT_MARGIN * 2 - (bottomReserve or 0)) / height)
		end
		local value = math.max(math.min(base, fit), 0.2)
		scale:SetAttribute("Fit", value) -- Ornament.Pop scales in towards this
		scale.Scale = value
	end
	update()
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
	end
	root:GetPropertyChangedSignal("Size"):Connect(update)
	local localPlayer = game:GetService("Players").LocalPlayer
	if localPlayer then
		localPlayer:GetAttributeChangedSignal("UiScale"):Connect(update)
	end
	-- The ScreenGui's size settles after the window is built (and changes with the GUI inset), so refit
	-- whenever the layer the window lives in is resized.
	local watched: Instance? = nil
	local function watchLayer()
		local layer = root:FindFirstAncestorWhichIsA("LayerCollector")
		if layer and layer ~= watched then
			watched = layer
			layer:GetPropertyChangedSignal("AbsoluteSize"):Connect(update)
		end
		update()
	end
	root.AncestryChanged:Connect(function()
		task.defer(watchLayer)
	end)
	task.defer(watchLayer)
	return scale
end

-- Keeps a window's on-screen rectangle inside its ScreenGui by nudging its Position (for windows that
-- aren't centred, e.g. menus pinned to a side). Call after AutoScale.
function UiKit.KeepOnScreen(root: GuiObject)
	local base = root.Position
	local function update()
		root.Position = base
		local layer = root:FindFirstAncestorWhichIsA("LayerCollector")
		if not (layer and layer:IsA("ScreenGui")) then
			return
		end
		local screen = layer.AbsoluteSize
		local topLeft = root.AbsolutePosition - layer.AbsolutePosition
		local size = root.AbsoluteSize
		local dx = math.max(FIT_MARGIN - topLeft.X, 0) - math.max(topLeft.X + size.X - (screen.X - FIT_MARGIN), 0)
		local dy = math.max(FIT_MARGIN - topLeft.Y, 0) - math.max(topLeft.Y + size.Y - (screen.Y - FIT_MARGIN), 0)
		if dx ~= 0 or dy ~= 0 then
			root.Position = base + UDim2.fromOffset(dx, dy)
		end
	end
	task.defer(update)
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			task.defer(update)
		end)
	end
	root:GetPropertyChangedSignal("Size"):Connect(function()
		task.defer(update)
	end)
end

return UiKit
