-- The mythic look shared by every screen: gilded bronze frames, carved plates, inset wells, ornamental rules and the
-- display face. Built only from Frames, UIGradient, UIStroke and UICorner (no image assets), and static: nothing here
-- runs per frame, tweens play only on open / hover. UiKit and Controllers/Online/OnlineUi call into it, so windows,
-- titles and buttons pick the look up without their screens changing.
--
-- Anatomy of a window (Ornament.Frame): a warm umber body falling to lapis-black (a gradient over BackgroundColor3),
-- a 2 px gilded outer stroke with a metallic sheen, a faint gold hairline inset 5 px, gold corner brackets with a
-- diamond on each corner, a small crest on the top edge and a warm glow under the top edge. Every decoration lives
-- in one "Chrome" frame under the window; it is removed again if the window is given a UIListLayout / UIGridLayout
-- (so it never joins a layout) and pushed out over a UIPadding.

local TweenService = game:GetService("TweenService")

local Ornament = {}

Ornament.Palette = table.freeze({
	Gold = Color3.fromRGB(240, 196, 92),
	GoldPale = Color3.fromRGB(255, 236, 184),
	GoldDeep = Color3.fromRGB(176, 128, 44),
	Bronze = Color3.fromRGB(128, 92, 46),
	BronzeDark = Color3.fromRGB(60, 42, 24),
	Umber = Color3.fromRGB(44, 36, 32),
	Night = Color3.fromRGB(10, 10, 16),
	Lapis = Color3.fromRGB(46, 78, 150),
	LapisDeep = Color3.fromRGB(16, 22, 44),
	Crimson = Color3.fromRGB(150, 40, 36),
	Parchment = Color3.fromRGB(236, 224, 196),
	Shadow = Color3.fromRGB(6, 4, 2),
})
local P = Ornament.Palette

----------------------------------------------------------------------------------------------------
-- Type
----------------------------------------------------------------------------------------------------

-- A font of an Enum.Font family at another weight; GothamBlack if the family is missing.
local function weighted(family: Enum.Font, weight: Enum.FontWeight): Font
	local ok, font = pcall(function()
		return Font.new(Font.fromEnum(family).Family, weight, Enum.FontStyle.Normal)
	end)
	return if ok and font then font else Font.fromEnum(Enum.Font.GothamBlack)
end

-- Titles and headers: a bold old-style serif (Merriweather, shipped with Roblox).
Ornament.Display = weighted(Enum.Font.Merriweather, Enum.FontWeight.Bold)
Ornament.DisplayHeavy = weighted(Enum.Font.Merriweather, Enum.FontWeight.Heavy)

-- Gold leaf over a label's text: pale gold at the top falling to deep gold (the label's TextColor3 should be white).
local GOLD_TEXT = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 244, 206)),
	ColorSequenceKeypoint.new(0.45, Color3.fromRGB(246, 208, 112)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(196, 138, 50)),
})
function Ornament.GoldText(label: TextLabel | TextButton, display: boolean?): UIGradient
	label.TextColor3 = Color3.new(1, 1, 1)
	if display ~= false then
		label.FontFace = Ornament.Display
	end
	label.TextStrokeColor3 = P.Shadow
	label.TextStrokeTransparency = 0.45
	local gradient = Instance.new("UIGradient")
	gradient.Name = "GoldLeaf"
	gradient.Rotation = 90
	gradient.Color = GOLD_TEXT
	gradient.Parent = label
	return gradient
end

----------------------------------------------------------------------------------------------------
-- Gradients
----------------------------------------------------------------------------------------------------

-- Bevel (raised plate): full colour at the top, a fold at the middle, darker at the foot. Multiplies the base colour,
-- so callers that recolour a button (BackgroundColor3) keep their colour.
Ornament.Bevel = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
	ColorSequenceKeypoint.new(0.48, Color3.fromRGB(232, 228, 222)),
	ColorSequenceKeypoint.new(0.52, Color3.fromRGB(206, 200, 192)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(176, 170, 164)),
})
-- Well (inset): dark at the top lip, lighter at the floor.
Ornament.Inset = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(120, 116, 124)),
	ColorSequenceKeypoint.new(0.25, Color3.fromRGB(205, 200, 210)),
	ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
})
-- Window body: as-is at the top, deep lapis-black at the foot.
Ornament.Body = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
	ColorSequenceKeypoint.new(0.55, Color3.fromRGB(150, 148, 160)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(84, 86, 112)),
})
-- Metal sheen along a stroke (the stroke's Color is the metal; this is its light).
Ornament.Sheen = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
	ColorSequenceKeypoint.new(0.22, Color3.fromRGB(150, 140, 130)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 255, 255)),
	ColorSequenceKeypoint.new(0.78, Color3.fromRGB(140, 130, 120)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(235, 235, 235)),
})

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			(instance :: any)[key] = value
		end
	end
	parent = parent or props.Parent
	if parent then
		instance.Parent = parent
	end
	return instance
end
Ornament.Make = make

local function corner(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

-- A stroke with a metallic sheen (UIStroke + UIGradient). Returns the stroke.
function Ornament.MetalStroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	local stroke = make("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
	make("UIGradient", { Name = "Sheen", Color = Ornament.Sheen, Rotation = 35 }, stroke)
	return stroke
end

----------------------------------------------------------------------------------------------------
-- Small pieces
----------------------------------------------------------------------------------------------------

-- A gold diamond (a square turned 45 degrees) centred on `position`.
function Ornament.Diamond(parent: Instance, size: number, position: UDim2, color: Color3?, zIndex: number?): Frame
	local diamond = make("Frame", {
		Name = "Diamond",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(size, size),
		Rotation = 45,
		BackgroundColor3 = color or P.Gold,
		BorderSizePixel = 0,
		ZIndex = zIndex or 1,
	}, parent)
	make("UIGradient", { Color = Ornament.Bevel, Rotation = 45 }, diamond)
	make("UIStroke", { Color = P.Shadow, Thickness = 1, Transparency = 0.35 }, diamond)
	return diamond
end

-- A 1-2 px rule fading out at both ends (or only at the far end, `fadeLeft` false).
function Ornament.Line(parent: Instance, props: { [string]: any }, fadeLeft: boolean?): Frame
	props.BorderSizePixel = 0
	props.BackgroundColor3 = props.BackgroundColor3 or P.Gold
	local line = make("Frame", props, parent)
	make("UIGradient", {
		Transparency = if fadeLeft == false
			then NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.6, 0.25), NumberSequenceKeypoint.new(1, 1) })
			else NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.3, 0.15),
				NumberSequenceKeypoint.new(0.7, 0.15),
				NumberSequenceKeypoint.new(1, 1),
			}),
	}, line)
	return line
end

-- A centred ornamental rule: two gold lines fading outward from a diamond. `width` px wide, centred on `position`.
function Ornament.Rule(parent: Instance, width: number, position: UDim2, zIndex: number?): Frame
	local z = zIndex or 1
	local holder = make("Frame", {
		Name = "Rule",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(width, 9),
		BackgroundTransparency = 1,
		ZIndex = z,
	}, parent)
	for side = -1, 1, 2 do
		local line = make("Frame", {
			AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
			Position = UDim2.new(0.5, side * 8, 0.5, 0),
			Size = UDim2.new(0.5, -10, 0, 1),
			BackgroundColor3 = P.Gold,
			BorderSizePixel = 0,
			ZIndex = z,
		}, holder)
		make("UIGradient", {
			Rotation = if side < 0 then 180 else 0,
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 1) }),
		}, line)
	end
	Ornament.Diamond(holder, 7, UDim2.fromScale(0.5, 0.5), P.Gold, z)
	return holder
end

----------------------------------------------------------------------------------------------------
-- Frames
----------------------------------------------------------------------------------------------------

local LAYOUTS = { "UIListLayout", "UIGridLayout", "UIPageLayout", "UITableLayout" }
local function isLayout(child: Instance): boolean
	for _, name in LAYOUTS do
		if child:IsA(name) then
			return true
		end
	end
	return false
end

-- Keeps decoration `chrome` (a full-size child of `host`) out of the way of the host's own layout: destroyed when the
-- host has or gets a UIListLayout-like layout, stretched back over a UIPadding.
local function yieldToLayout(host: Instance, chrome: GuiObject, onPadding: ((number, number, number, number) -> ())?)
	local function check(child: Instance)
		if chrome.Parent ~= host then
			return
		end
		if isLayout(child) then
			chrome:Destroy()
		elseif child:IsA("UIPadding") then
			task.defer(function()
				if chrome.Parent ~= host then
					return
				end
				local l, r = child.PaddingLeft.Offset, child.PaddingRight.Offset
				local t, b = child.PaddingTop.Offset, child.PaddingBottom.Offset
				if onPadding then
					onPadding(l, r, t, b)
				else
					chrome.Position = UDim2.fromOffset(-l, -t)
					chrome.Size = UDim2.new(1, l + r, 1, t + b)
				end
			end)
		end
	end
	for _, child in host:GetChildren() do
		check(child)
	end
	host.ChildAdded:Connect(check)
end
Ornament.YieldToLayout = yieldToLayout

-- Gold L-brackets in the four corners, `inset` px in, `arm` px long, with a diamond on each outer corner.
local function brackets(chrome: Frame, inset: number, arm: number, color: Color3, diamonds: boolean)
	for _, c in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		local sx = if c.X == 0 then 1 else -1
		local sy = if c.Y == 0 then 1 else -1
		-- horizontal arm
		make("Frame", {
			AnchorPoint = c,
			Position = UDim2.new(c.X, sx * inset, c.Y, sy * inset),
			Size = UDim2.fromOffset(arm, 2),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, chrome)
		-- vertical arm
		make("Frame", {
			AnchorPoint = c,
			Position = UDim2.new(c.X, sx * inset, c.Y, sy * inset),
			Size = UDim2.fromOffset(2, arm),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, chrome)
		if diamonds then
			Ornament.Diamond(chrome, 9, UDim2.new(c.X, sx * 1, c.Y, sy * 1), P.Gold)
		end
	end
end

-- Dresses a window: body gradient, gilded outer stroke (the window's only direct UIStroke, so screens that recolour
-- it through FindFirstChildOfClass("UIStroke") still can), and the Chrome frame. `opts.Compact` (small cards, toasts)
-- drops the crest and uses shorter brackets.
function Ornament.Frame(window: GuiObject, opts: { Compact: boolean?, NoChrome: boolean? }?): UIStroke
	local o = opts or {}
	corner(window, 3)
	make("UIGradient", { Name = "Body", Color = Ornament.Body, Rotation = 90 }, window)
	local outer = Ornament.MetalStroke(window, P.Gold, 2, 0.05)
	if o.NoChrome then
		return outer
	end
	local chrome = make("Frame", {
		Name = "Chrome",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, nil) :: Frame
	-- a warm glow under the top edge, as if lit from above
	local glow = make("Frame", {
		Name = "Glow",
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 0.45, 0),
		BackgroundColor3 = P.Gold,
		BorderSizePixel = 0,
	}, chrome)
	make("UISizeConstraint", { MaxSize = Vector2.new(100000, 80) }, glow)
	make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.84), NumberSequenceKeypoint.new(1, 1) }),
	}, glow)
	-- the inner hairline (the second line of the double frame)
	local inner = make("Frame", {
		Name = "Inner",
		Position = UDim2.fromOffset(5, 5),
		Size = UDim2.new(1, -10, 1, -10),
		BackgroundTransparency = 1,
	}, chrome)
	corner(inner, 2)
	make("UIStroke", { Color = P.GoldDeep, Thickness = 1, Transparency = 0.55 }, inner)
	brackets(chrome, 3, if o.Compact then 10 else 18, P.Gold, not o.Compact)
	if not o.Compact then
		-- a crest on the top edge: a diamond flanked by short fading lines
		Ornament.Diamond(chrome, 10, UDim2.new(0.5, 0, 0, 0), P.Gold)
		for side = -1, 1, 2 do
			local line = make("Frame", {
				AnchorPoint = Vector2.new(if side < 0 then 1 else 0, 0.5),
				Position = UDim2.new(0.5, side * 9, 0, 0),
				Size = UDim2.fromOffset(46, 2),
				BackgroundColor3 = P.GoldPale,
				BorderSizePixel = 0,
			}, chrome)
			make("UIGradient", {
				Rotation = if side < 0 then 180 else 0,
				Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
			}, line)
		end
	end
	chrome.Parent = window
	yieldToLayout(window, chrome)
	return outer
end

-- A carved plate (chips, small badges): a bevel over its colour, a bronze edge and a light line along the top.
function Ornament.Plate(frame: GuiObject, edge: Color3?, radius: number?)
	local existing = frame:FindFirstChildOfClass("UICorner")
	if existing then
		existing.CornerRadius = UDim.new(0, radius or 3)
	else
		corner(frame, radius or 3)
	end
	if not frame:FindFirstChildOfClass("UIGradient") then
		make("UIGradient", { Name = "Bevel", Color = Ornament.Bevel, Rotation = 90 }, frame)
	end
	local stroke = frame:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = edge or P.Bronze
	else
		Ornament.MetalStroke(frame, edge or P.Bronze, 1, 0.1)
	end
	Ornament.Highlight(frame)
end

-- A light line along a plate's top edge; hidden while the plate's background is (nearly) invisible.
function Ornament.Highlight(frame: GuiObject): Frame
	local line = make("Frame", {
		Name = "Highlight",
		Position = UDim2.fromOffset(3, 1),
		Size = UDim2.new(1, -6, 0, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		ZIndex = frame.ZIndex,
	}, nil) :: Frame
	local function sync()
		line.Visible = frame.BackgroundTransparency < 0.6
	end
	sync()
	frame:GetPropertyChangedSignal("BackgroundTransparency"):Connect(sync)
	line.Parent = frame
	yieldToLayout(frame, line, function(l, r, t, _b)
		line.Position = UDim2.fromOffset(3 - l, 1 - t)
		line.Size = UDim2.new(1, l + r - 6, 0, 1)
	end)
	return line
end

-- An inset well (ability slots, item cells): a dark lip at the top lightening to the floor (squarer corners too).
function Ornament.Well(frame: GuiObject, radius: number?)
	local existing = frame:FindFirstChildOfClass("UICorner")
	if existing then
		existing.CornerRadius = UDim.new(0, radius or 3)
	end
	if not frame:FindFirstChildOfClass("UIGradient") then
		make("UIGradient", { Name = "Inset", Color = Ornament.Inset, Rotation = 90 }, frame)
	end
end

----------------------------------------------------------------------------------------------------
-- Motion
----------------------------------------------------------------------------------------------------

local POP = TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

-- A quick scale-in for a window that just opened (through its UiKit.AutoScale UIScale; target = its "Fit" attribute).
function Ornament.Pop(window: GuiObject, stroke: UIStroke?)
	local scale = window:FindFirstChildOfClass("UIScale")
	if scale then
		local fit = scale:GetAttribute("Fit")
		local target = if typeof(fit) == "number" then fit else scale.Scale
		scale.Scale = target * 0.94
		TweenService:Create(scale, POP, { Scale = target }):Play()
	end
	if stroke then
		local rest = stroke.Transparency
		stroke.Transparency = 0.7
		TweenService:Create(stroke, FLASH, { Transparency = rest }):Play()
	end
end

-- Pops `window` every time it is shown (and once now if it already is).
function Ornament.PopOnShow(window: GuiObject, stroke: UIStroke?)
	local rest = if stroke then stroke.Transparency else 0
	window:GetPropertyChangedSignal("Visible"):Connect(function()
		if window.Visible then
			if stroke then
				stroke.Transparency = rest
			end
			Ornament.Pop(window, stroke)
		end
	end)
	task.defer(function()
		if window.Visible and window.Parent then
			Ornament.Pop(window, stroke)
		end
	end)
end

return Ornament
