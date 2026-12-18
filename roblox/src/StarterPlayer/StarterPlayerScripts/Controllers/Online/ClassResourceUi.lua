-- Pantheon Online class resource HUD (ONLINE.md "Classes"; server: Services/Online/ClassService). A slim bar in the
-- class colour just above the ability bar (inside CombatHUD's Root, so it scales and lifts with it; above its cast
-- bar), or 5 pips for the Shadow's Combo, with the resource name and value. It pulses while full and flashes when the
-- resource is spent. Purely visual: it reads the local character's ClassId / ClassResource / ClassResourceMax
-- attributes, and draws the Arcanist's vent burst (CombatEvent "ClassVent") for everyone nearby. A small gold chip right
-- of the bar shows a patron passive's stacks (attributes PatronStacks / PatronStacksMax / PatronStacksLabel, server
-- Online/PatronPassives: Plutus' Hoard, Korrin's Warpath, Vex's Hunger, Mammon's Greed %).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Classes = require(Shared:WaitForChild("Online"):WaitForChild("Classes"))

local Controllers = script.Parent.Parent

local ClassResourceUi = {}

local player = Players.LocalPlayer

local BAR_W, BAR_H = 232, 9
local PIP = 14
local LIFT = 30 -- px above the ability row's top (clears CombatHUD's cast bar at -24..-10)
local REST_EDGE = Color3.fromRGB(128, 96, 54) -- bronze rim at rest (Ui/Ornament)

local holder: Frame? = nil
local fill: Frame
local stroke: UIStroke
local nameLabel: TextLabel
local valueLabel: TextLabel
local pipRow: Frame
local stackChip: TextLabel
local shownStacks: any = nil
local pips: { Frame } = {}
local shownClass: string? = nil
local flashUntil = 0

local function create(className: string, props: { [string]: any }, children: { Instance }?): any
	local instance = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			(instance :: any)[key] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	instance.Parent = props.Parent
	return instance
end

local function corner(radius: number): UICorner
	return create("UICorner", { CornerRadius = UDim.new(0, radius) })
end

-- CombatHUD's Root (the ability row) if it exists, else our own bottom-centre frame.
local function anchorParent(): (Instance, UDim2)
	local gui = player:FindFirstChildOfClass("PlayerGui")
	local hud = gui and gui:FindFirstChild("CombatHUD")
	local root = hud and hud:FindFirstChild("Root")
	if root and root:IsA("GuiObject") then
		return root, UDim2.new(0.5, 0, 0, -LIFT)
	end
	local own = gui and gui:FindFirstChild("ClassResourceHud")
	if not own and gui then
		own = create("ScreenGui", { Name = "ClassResourceHud", ResetOnSpawn = false, DisplayOrder = 5, Parent = gui })
	end
	return own :: Instance, UDim2.new(0.5, 0, 1, -96)
end

local function build()
	local parent, position = anchorParent()
	holder = create("Frame", {
		Name = "ClassResource",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = position,
		Size = UDim2.fromOffset(BAR_W, BAR_H + 16),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = parent,
	})
	local frame = holder :: Frame
	nameLabel = create("TextLabel", {
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.6, 0, 0, 13),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextStrokeTransparency = 0.4,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "",
		Parent = frame,
	})
	valueLabel = create("TextLabel", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0.4, 0, 0, 13),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextStrokeTransparency = 0.4,
		TextColor3 = Color3.fromRGB(230, 226, 240),
		Text = "",
		Parent = frame,
	})
	local track = create("Frame", {
		Name = "Track",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, BAR_H),
		BackgroundColor3 = Color3.fromRGB(14, 11, 12),
		BackgroundTransparency = 0.15,
		Parent = frame,
	}, { corner(2) })
	stroke = create("UIStroke", { Color = REST_EDGE, Thickness = 1, Transparency = 0.2, Parent = track })
	fill = create("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BorderSizePixel = 0,
		Parent = track,
	}, {
		corner(2),
		create("UIGradient", {
			Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(170, 170, 170)),
			Rotation = 90,
		}),
		-- a gloss line along the top of the fill
		create("Frame", {
			Name = "Gloss",
			Position = UDim2.fromOffset(0, 1),
			Size = UDim2.new(1, 0, 0, 2),
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.6,
			BorderSizePixel = 0,
		}),
	})
	pipRow = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 2),
		Size = UDim2.new(1, 0, 0, PIP),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = frame,
	}, {
		create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 8),
		}),
	})
	stackChip = create("TextLabel", {
		Name = "PatronStacks",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(1, 10, 1, 3),
		Size = UDim2.fromOffset(0, 20),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Color3.fromRGB(20, 15, 10),
		BackgroundTransparency = 0.2,
		Font = Enum.Font.GothamBlack,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(255, 214, 120),
		TextStrokeTransparency = 0.5,
		Text = "",
		Visible = false,
		Parent = frame,
	}, {
		corner(4),
		create("UIStroke", { Color = Color3.fromRGB(196, 150, 70), Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
		create("UIPadding", { PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7) }),
	})
	shownStacks = nil
end

local function setPips(count: number)
	for _, pip in pips do
		pip:Destroy()
	end
	table.clear(pips)
	for i = 1, count do
		local pip = create("Frame", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(PIP, PIP),
			BackgroundColor3 = Color3.fromRGB(14, 11, 12),
			Rotation = 45,
			Parent = pipRow,
		}, { corner(1), create("UIStroke", { Color = REST_EDGE, Thickness = 1 }) })
		table.insert(pips, pip)
	end
end

local function update()
	local character = player.Character
	local classId = character and character:GetAttribute("ClassId")
	local def = Classes.Get(classId)
	if not holder or not (holder :: Frame).Parent then
		-- CombatHUD may be built (or rebuilt) after us
		if holder then
			(holder :: Frame):Destroy()
		end
		holder = nil
		shownClass = nil
		build()
	end
	local frame = holder :: Frame
	if not def or not character then
		frame.Visible = false
		return
	end
	frame.Visible = true
	local value = tonumber(character:GetAttribute("ClassResource")) or 0
	local max = math.max(tonumber(character:GetAttribute("ClassResourceMax")) or def.Resource.Max, 1)
	if shownClass ~= def.Id then
		shownClass = def.Id
		nameLabel.Text = string.format("%s  %s", def.Glyph, string.upper(def.Resource.Name))
		nameLabel.TextColor3 = def.Color
		fill.BackgroundColor3 = def.Color
		local pipped = def.Resource.Pips == true
		pipRow.Visible = pipped
		fill.Parent.Visible = not pipped
		if pipped then
			setPips(max)
		end
	end
	local full = value >= max
	local t = os.clock()
	local pulse = if full then 0.5 + 0.5 * math.sin(t * 8) else 0
	local flash = math.clamp((flashUntil - t) / 0.35, 0, 1)
	if def.Resource.Pips then
		for i, pip in pips do
			local on = i <= value
			pip.BackgroundColor3 = if on then def.Color:Lerp(Color3.new(1, 1, 1), pulse * 0.35 + flash * 0.6) else Color3.fromRGB(10, 9, 16)
		end
		valueLabel.Text = string.format("%d / %d", value, max)
	else
		fill.Size = UDim2.fromScale(math.clamp(value / max, 0, 1), 1)
		fill.BackgroundColor3 = def.Color:Lerp(Color3.new(1, 1, 1), pulse * 0.35 + flash * 0.6)
		valueLabel.Text = string.format("%d", value)
	end
	stroke.Color = if full or flash > 0 then def.Color:Lerp(Color3.new(1, 1, 1), 0.3) else REST_EDGE
	stroke.Thickness = if full then 1.5 + pulse else 1
	-- the patron passive's stacks (text only rebuilt when they change)
	local stacks = character:GetAttribute("PatronStacks")
	local key = if type(stacks) == "number" and stacks > 0
		then `{character:GetAttribute("PatronStacksLabel")}|{stacks}|{character:GetAttribute("PatronStacksMax")}`
		else nil
	if key ~= shownStacks then
		shownStacks = key
		if key then
			local label = tostring(character:GetAttribute("PatronStacksLabel") or "PATRON")
			local max = tonumber(character:GetAttribute("PatronStacksMax"))
			if string.find(label, "%", 1, true) then
				stackChip.Text = string.format("◆ %s", (string.gsub(label, "%%", "+" .. tostring(stacks) .. "%%")))
			else
				stackChip.Text = if max then string.format("◆ %s %d/%d", label, stacks, max) else string.format("◆ %s %d", label, stacks)
			end
			stackChip.Visible = true
		else
			stackChip.Visible = false
		end
	end
end

-- The Arcanist's vent: a blue-white shockwave and core where it burst.
local function drawVent(data: any)
	if type(data) ~= "table" or typeof(data.Position) ~= "Vector3" then
		return
	end
	local module = Controllers:FindFirstChild("ToonFx")
	local ok, ToonFx = false, nil
	if module and module:IsA("ModuleScript") then
		ok, ToonFx = pcall(require, module)
	end
	if not ok or type(ToonFx) ~= "table" then
		return
	end
	local color = Classes.Get("Arcanist").Color
	local at = data.Position
	local radius = tonumber(data.Radius) or 8
	pcall(ToonFx.Core, at + Vector3.new(0, 1.2, 0), Color3.fromRGB(220, 240, 255), 3.2, 0.25)
	pcall(ToonFx.Shockwave, at - Vector3.new(0, 1.5, 0), color, radius * 2, 0.4, 0.8)
	pcall(ToonFx.Starburst, at, color, radius * 0.7, 0.3, 10)
end

function ClassResourceUi.Start()
	build()
	RunService.RenderStepped:Connect(function()
		local ok, err = pcall(update)
		if not ok then
			warn(`[ClassResourceUi] {err}`)
		end
	end)
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
	local event = remotes and remotes:FindFirstChild("CombatEvent")
	if event and event:IsA("RemoteEvent") then
		event.OnClientEvent:Connect(function(kind: string, data: any)
			if kind == "ClassVent" then
				drawVent(data)
				if type(data) == "table" and data.Source == player.Character then
					flashUntil = os.clock() + 0.35
				end
			elseif kind == "ClassSpend" then
				if type(data) == "table" and data.Source == player.Character then
					flashUntil = os.clock() + 0.35
				end
			end
		end)
	end
end

return ClassResourceUi
