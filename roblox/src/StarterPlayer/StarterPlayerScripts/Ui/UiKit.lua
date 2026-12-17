-- Shared building blocks and theme for lobby / match / leaderboard screens.

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Ranks = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Ranks"))

local UiKit = {}

UiKit.Theme = table.freeze({
	Panel = Color3.fromRGB(16, 15, 26),
	PanelLight = Color3.fromRGB(28, 26, 44),
	PanelStroke = Color3.fromRGB(70, 62, 110),
	Text = Color3.fromRGB(240, 238, 250),
	Subtext = Color3.fromRGB(170, 165, 200),
	Accent = Color3.fromRGB(170, 130, 255),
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

function UiKit.Corner(radius: number): UICorner
	return UiKit.Create("UICorner", { CornerRadius = UDim.new(0, radius) })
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
	return UiKit.Create("Frame", props, { UiKit.Corner(10), UiKit.Stroke(Theme.PanelStroke, 2) })
end

-- Styled button with hover feedback. `onActivated` runs on click.
function UiKit.Button(props: { [string]: any }, onActivated: () -> ()): TextButton
	props.BackgroundColor3 = props.BackgroundColor3 or Theme.Accent
	props.Font = props.Font or Enum.Font.GothamBlack
	props.TextColor3 = props.TextColor3 or Color3.fromRGB(16, 12, 30)
	props.AutoButtonColor = false
	local button: TextButton = UiKit.Create("TextButton", props, { UiKit.Corner(8) })
	local stroke = UiKit.Stroke(Color3.new(1, 1, 1), 0)
	stroke.Parent = button
	button.MouseEnter:Connect(function()
		TweenService:Create(stroke, TweenInfo.new(0.1), { Thickness = 2 }):Play()
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(stroke, TweenInfo.new(0.1), { Thickness = 0 }):Play()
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

function UiKit.AutoScale(root: GuiObject, referenceHeight: number)
	local scale = UiKit.Create("UIScale", { Parent = root })
	local camera = workspace.CurrentCamera
	local function available(): Vector2
		local layer = root:FindFirstAncestorWhichIsA("LayerCollector")
		if layer and layer:IsA("ScreenGui") and layer.AbsoluteSize.Magnitude > 0 then
			return layer.AbsoluteSize
		end
		return if camera then camera.ViewportSize else Vector2.new(referenceHeight * 16 / 9, referenceHeight)
	end
	local function update()
		local screen = available()
		-- the settings window's Interface Scale (local player attribute UiScale, set by GraphicsSettings)
		local localPlayer = game:GetService("Players").LocalPlayer
		local uiScale = localPlayer and localPlayer:GetAttribute("UiScale")
		local base = math.clamp(screen.Y / referenceHeight, 0.65, 1.3) * (if typeof(uiScale) == "number" then math.clamp(uiScale, 0.6, 1.5) else 1)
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
			fit = math.min(fit, (screen.Y - FIT_MARGIN * 2) / height)
		end
		scale.Scale = math.max(math.min(base, fit), 0.2)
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
