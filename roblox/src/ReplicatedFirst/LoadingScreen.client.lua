-- Loading screen: replaces Roblox's default one from the first frame. Waits for the game to load,
-- preloads the effect meshes (so the first casts don't pop in), then lifts once the main menu is up
-- (MainMenuController sets the local player attribute MenuReady). Shown for at least MIN_SHOWN.

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContentProvider = game:GetService("ContentProvider")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local MIN_SHOWN = 2.5
local MENU_TIMEOUT = 20
local PRELOAD_STALL = 4 -- seconds without a finished mesh before the screen stops waiting on the preload
-- the mythic palette (Ui/Ornament): gold accent, ivory text, parchment subtext on umber falling to black
local ACCENT = Color3.fromRGB(240, 196, 92)
local TEXT = Color3.fromRGB(246, 239, 226)
local SUBTEXT = Color3.fromRGB(186, 174, 152)
local TIPS = {
	-- Pantheon Online (the arena-era tips spoke of 2v2 matches and an M menu)
	"Follow the gold arrow at your feet to your next objective.",
	"Press M for the world map. Waypoints carry you across a zone.",
	"Your look is only cosmetic: change it any time under Appearance (K).",
	"At level 25 you pledge yourself to a patron god.",
	"World bosses rise on a timetable. Press H to see who comes next.",
	"Rebind any key from MENU, then Settings.",
}

ReplicatedFirst:RemoveDefaultLoadingScreen()
local player = Players.LocalPlayer
local started = os.clock()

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

local gui = create("ScreenGui", {
	Name = "LoadingScreen",
	IgnoreGuiInset = true,
	ResetOnSpawn = false,
	DisplayOrder = 100,
	Parent = player:WaitForChild("PlayerGui"),
})
local background = create("Frame", {
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BorderSizePixel = 0,
	Parent = gui,
}, {
	create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(52, 38, 28), Color3.fromRGB(8, 6, 4)),
		Rotation = 90,
	}),
})
local center = create("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.44),
	Size = UDim2.fromOffset(460, 360),
	BackgroundTransparency = 1,
	Parent = background,
})
create("UIScale", { Parent = center, Scale = math.clamp((workspace.CurrentCamera.ViewportSize.Y) / 820, 0.65, 1.3) })

-- Two counter-rotating arcs: ring strokes whose gradients fade half of each ring away.
local function arc(size: number, thickness: number, color: Color3): UIGradient
	local ring = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(230, 90),
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		Parent = center,
	}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local stroke = create("UIStroke", { Color = color, Thickness = thickness, Parent = ring })
	return create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.501, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = stroke,
	})
end
local outer = arc(150, 5, ACCENT)
local inner = arc(118, 3, TEXT)
create("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(230, 90),
	Size = UDim2.fromOffset(100, 100),
	BackgroundTransparency = 1,
	Text = "P",
	Font = Enum.Font.GothamBlack,
	TextSize = 56,
	TextColor3 = ACCENT,
	Parent = center,
})
create("TextLabel", {
	Position = UDim2.fromOffset(0, 186),
	Size = UDim2.new(1, 0, 0, 64),
	BackgroundTransparency = 1,
	Text = "PANTHEON",
	Font = Enum.Font.GothamBlack,
	TextSize = 58,
	TextColor3 = TEXT,
	Parent = center,
})
local status = create("TextLabel", {
	Position = UDim2.fromOffset(0, 262),
	Size = UDim2.new(1, 0, 0, 20),
	BackgroundTransparency = 1,
	Text = "Loading the arena...",
	Font = Enum.Font.GothamBold,
	TextSize = 15,
	TextColor3 = SUBTEXT,
	Parent = center,
})
local track = create("Frame", {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromOffset(230, 294),
	Size = UDim2.fromOffset(380, 6),
	BackgroundColor3 = Color3.fromRGB(60, 46, 34),
	BorderSizePixel = 0,
	Parent = center,
}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
local fill = create("Frame", {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = ACCENT,
	BorderSizePixel = 0,
	Parent = track,
}, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
local tip = create("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -36),
	Size = UDim2.new(1, -40, 0, 20),
	BackgroundTransparency = 1,
	Text = "TIP  ·  " .. TIPS[math.random(#TIPS)],
	Font = Enum.Font.GothamMedium,
	TextSize = 15,
	TextColor3 = SUBTEXT,
	Parent = background,
})

-- Progress eases toward its target; the arcs spin; tips rotate.
local target, shown = 0, 0
local tipIndex = math.random(#TIPS)
local tipTimer = 0
local spin = RunService.RenderStepped:Connect(function(dt)
	outer.Rotation = (outer.Rotation + dt * 220) % 360
	inner.Rotation = (inner.Rotation - dt * 300) % 360
	shown += (target - shown) * (1 - math.exp(-8 * dt))
	fill.Size = UDim2.fromScale(shown, 1)
	tipTimer += dt
	if tipTimer > 4 then
		tipTimer = 0
		tipIndex = tipIndex % #TIPS + 1
		tip.Text = "TIP  ·  " .. TIPS[tipIndex]
	end
end)

-- 1. The place itself.
if not game:IsLoaded() then
	game.Loaded:Wait()
end
target = 0.25

-- 2. Effect meshes.
local meshes = {}
local folder = ReplicatedStorage:WaitForChild("VfxMeshes", 10)
if folder then
	for _, part in folder:GetDescendants() do
		if part:IsA("MeshPart") then
			table.insert(meshes, part)
		end
	end
end
if #meshes > 0 then
	local done = 0
	local finished = false
	local lastProgress = os.clock()
	status.Text = string.format("Summoning effects  0 / %d", #meshes)
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(meshes, function()
				done += 1
				lastProgress = os.clock()
				status.Text = string.format("Summoning effects  %d / %d", math.min(done, #meshes), #meshes)
				target = 0.25 + 0.6 * math.min(done / #meshes, 1)
			end)
		end)
		finished = true
	end)
	-- PreloadAsync can hang on a handful of assets (shared mesh ids, a slow fetch): stop waiting once it stalls,
	-- the rest stream in while the menu is up
	while not finished and os.clock() - lastProgress < PRELOAD_STALL do
		task.wait(0.1)
	end
end
target = 0.85

-- 3. The main menu.
status.Text = "Opening the gates..."
local deadline = os.clock() + MENU_TIMEOUT
while not player:GetAttribute("MenuReady") and os.clock() < deadline do
	task.wait(0.05)
end
target = 1
status.Text = "Ready"
task.wait(math.max(MIN_SHOWN - (os.clock() - started), 0.35))

-- Fade everything out, then remove the screen.
local fade = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
for _, item in gui:GetDescendants() do
	if item:IsA("TextLabel") then
		TweenService:Create(item, fade, { TextTransparency = 1 }):Play()
	elseif item:IsA("UIStroke") then
		TweenService:Create(item, fade, { Transparency = 1 }):Play()
	elseif item:IsA("Frame") and item.BackgroundTransparency < 1 then
		TweenService:Create(item, fade, { BackgroundTransparency = 1 }):Play()
	end
end
task.wait(0.55)
spin:Disconnect()
gui:Destroy()
