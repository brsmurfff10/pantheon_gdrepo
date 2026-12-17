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
function UiKit.AutoScale(root: GuiObject, referenceHeight: number)
	local scale = UiKit.Create("UIScale", { Parent = root })
	local camera = workspace.CurrentCamera
	local function update()
		local height = if camera then camera.ViewportSize.Y else referenceHeight
		scale.Scale = math.clamp(height / referenceHeight, 0.65, 1.3)
	end
	update()
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(update)
	end
	return scale
end

return UiKit
