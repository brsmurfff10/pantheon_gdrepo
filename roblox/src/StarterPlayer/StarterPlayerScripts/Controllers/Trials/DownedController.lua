-- Trials downed champions (client): the revive ring round a downed teammate and its progress, shown to their own
-- side (allies and the downed player). The body's slumped pose is ToonBody's (attribute Downed).
--
-- Server contract (TrialService): a downed champion's body stays where it fell with attributes
--   Downed = true, DownedAt (server time), ReviveProgress (0..1, rises while an ally stands within
--   Config.Trials.ReviveRadius, falls back when they leave), RevivedBy (the reviver's name while someone is reviving).
-- RealmBuilder also lays a faint gold disc of ReviveRadius on the floor (server-side).
--
-- Drawn here: a ring of segments at the revive radius that light up gold -> green with the progress (pulsing and
-- turning faster while someone is reviving), a soft rising glow over the body while it is being revived, and a
-- name plate over the body: "DOWNED" / "Stand close to revive" for allies, "Reviving <name>... 64%" while it fills,
-- and "You are down" / "<name> is reviving you" for the downed player.
--
-- Start() is called once by ClientMain (startTrials("DownedController")).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local DownedController = {}

local SEGMENTS = 28
local SCAN_EVERY = 0.2
local GOLD = Color3.fromRGB(255, 200, 70)
local GREEN = Color3.fromRGB(120, 255, 140)
local DIM = Color3.fromRGB(70, 60, 50)
local RED = Color3.fromRGB(255, 90, 80)
local WHITE = Color3.new(1, 1, 1)

type Ring = {
	Model: Model,
	Folder: Folder,
	Segments: { BasePart },
	Glow: BasePart,
	Gui: BillboardGui,
	Title: TextLabel,
	Hint: TextLabel,
	Bar: Frame,
	Fill: Frame,
	Position: Vector3?,
	Mine: boolean,
}

local player = Players.LocalPlayer
local folder: Folder? = nil
local rings: { [Model]: Ring } = {}
local lastScan = 0
local started = false

local function effectsFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "TrialsDowned"
	f.Parent = workspace
	folder = f
	return f
end

local function rootOf(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

local function myTeam(): any
	local character = player.Character
	local team = character and character:GetAttribute("TeamId")
	if team == nil then
		team = player:GetAttribute("TeamId")
	end
	return team
end

-- Whose side sees the ring: the downed player themselves and their teammates.
local function visibleTo(model: Model): boolean
	if model == player.Character then
		return true
	end
	local team = myTeam()
	return team ~= nil and model:GetAttribute("TeamId") == team
end

local function newPart(name: string, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function label(parent: Instance, size: number, position: UDim2, height: number): TextLabel
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.new(1, 0, 0, height)
	t.Position = position
	t.Font = Enum.Font.GothamBlack
	t.TextSize = size
	t.TextColor3 = WHITE
	t.TextStrokeTransparency = 0.25
	t.TextStrokeColor3 = Color3.new(0, 0, 0)
	t.Text = ""
	t.Parent = parent
	return t
end

local function newRing(model: Model, root: BasePart): Ring
	local f = Instance.new("Folder")
	f.Name = "Downed_" .. model.Name
	f.Parent = effectsFolder()
	local radius = Config.Trials.ReviveRadius or 6
	local segments = {}
	local length = 2 * math.pi * radius / SEGMENTS * 0.62
	for i = 1, SEGMENTS do
		local seg = newPart("ReviveSegment", f)
		seg.Size = Vector3.new(0.12, 0.28, length)
		seg.Color = DIM
		seg.Transparency = 0.35
		segments[i] = seg
	end
	local glow = newPart("ReviveGlow", f)
	glow.Shape = Enum.PartType.Cylinder
	glow.Size = Vector3.new(0.06, 3.2, 3.2)
	glow.Color = GOLD
	glow.Transparency = 1

	local gui = Instance.new("BillboardGui")
	gui.Name = "DownedPlate"
	gui.Adornee = root
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Size = UDim2.fromOffset(220, 62)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 5.5, 0)
	gui.MaxDistance = 220
	gui.Parent = f
	local title = label(gui, 18, UDim2.fromOffset(0, 0), 22)
	local hint = label(gui, 13, UDim2.fromOffset(0, 22), 18)
	hint.Font = Enum.Font.GothamBold
	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.Position = UDim2.new(0.5, 0, 0, 44)
	bar.Size = UDim2.fromOffset(120, 8)
	bar.BackgroundColor3 = Color3.fromRGB(20, 18, 16)
	bar.BackgroundTransparency = 0.2
	bar.BorderSizePixel = 0
	bar.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = bar
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Parent = bar
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = GOLD
	fill.BorderSizePixel = 0
	fill.Parent = bar
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = fill

	return {
		Model = model,
		Folder = f,
		Segments = segments,
		Glow = glow,
		Gui = gui,
		Title = title,
		Hint = hint,
		Bar = bar,
		Fill = fill,
		Position = nil,
		Mine = model == player.Character,
	}
end

local function removeRing(model: Model)
	local ring = rings[model]
	rings[model] = nil
	if ring then
		ring.Folder:Destroy()
	end
end

local function placeSegments(ring: Ring, centre: Vector3)
	local radius = Config.Trials.ReviveRadius or 6
	local y = (Config.Arena.FloorY or 0) + 0.12
	for i, seg in ring.Segments do
		-- filling round from the side nearest the top of the screen, like a clock face
		local angle = -math.pi / 2 + (i - 0.5) / SEGMENTS * 2 * math.pi
		local at = Vector3.new(centre.X + math.cos(angle) * radius, y, centre.Z + math.sin(angle) * radius)
		local tangent = Vector3.new(-math.sin(angle), 0, math.cos(angle))
		seg.CFrame = CFrame.lookAt(at, at + tangent)
	end
	ring.Glow.CFrame = CFrame.new(centre.X, y, centre.Z) * CFrame.Angles(0, 0, math.rad(90))
end

local function update(ring: Ring, root: BasePart, clock: number)
	local model = ring.Model
	local centre = Vector3.new(root.Position.X, 0, root.Position.Z)
	if ring.Position == nil or (ring.Position - centre).Magnitude > 0.05 then
		ring.Position = centre
		placeSegments(ring, centre)
	end
	local progress = model:GetAttribute("ReviveProgress")
	progress = if typeof(progress) == "number" then math.clamp(progress, 0, 1) else 0
	local reviver = model:GetAttribute("RevivedBy")
	local reviving = typeof(reviver) == "string" and reviver ~= ""
	local lit = math.floor(progress * SEGMENTS + 0.5)
	local colour = GOLD:Lerp(GREEN, progress)
	local pulse = if reviving then 0.5 + 0.5 * math.sin(clock * 10) else 0.5 + 0.5 * math.sin(clock * 3)
	for i, seg in ring.Segments do
		if i <= lit then
			seg.Color = colour
			seg.Transparency = if reviving then 0.05 * pulse else 0.15
		else
			seg.Color = if reviving then colour:Lerp(DIM, 0.6) else DIM
			seg.Transparency = 0.45 + 0.25 * pulse
		end
	end
	-- the glow under the body swells while it is being revived
	if reviving then
		local size = 3 + progress * 5
		ring.Glow.Size = Vector3.new(0.06, size, size)
		ring.Glow.Color = colour
		ring.Glow.Transparency = 0.8 - 0.1 * pulse -- Neon under bloom: keep it faint or it blows out to a white disc
	else
		ring.Glow.Transparency = 1
	end

	local percent = math.floor(progress * 100 + 0.5)
	if ring.Mine then
		ring.Title.Text = if reviving then "BEING REVIVED" else "YOU ARE DOWN"
		ring.Title.TextColor3 = if reviving then GREEN else RED
		ring.Hint.Text = if reviving then `{reviver} is reviving you - {percent}%`
			elseif progress > 0 then `Revive fading - {percent}%`
			else "An ally can revive you"
	else
		ring.Title.Text = if reviving then "REVIVING" else "DOWNED"
		ring.Title.TextColor3 = if reviving then GREEN else RED
		ring.Hint.Text = if reviving then `{reviver} - {percent}%`
			elseif progress > 0 then `Stand close to keep reviving - {percent}%`
			else "Stand in the ring to revive"
	end
	ring.Fill.Size = UDim2.fromScale(progress, 1)
	ring.Fill.BackgroundColor3 = colour
	ring.Bar.Visible = progress > 0 or reviving
end

local function scan()
	for _, instance in CollectionService:GetTagged("Combatant") do
		if instance:IsA("Model") and instance:GetAttribute("Downed") == true and rings[instance] == nil and visibleTo(instance) then
			local root = rootOf(instance)
			if root then
				rings[instance] = newRing(instance, root)
			end
		end
	end
	-- the local player's own downed body (in case it isn't tagged yet)
	local character = player.Character
	if character and character:GetAttribute("Downed") == true and rings[character] == nil then
		local root = rootOf(character)
		if root then
			rings[character] = newRing(character, root)
		end
	end
end

local function step()
	local clock = os.clock()
	if clock - lastScan >= SCAN_EVERY then
		lastScan = clock
		scan()
	end
	for model, ring in rings do
		local root = model.Parent and model:GetAttribute("Downed") == true and rootOf(model) or nil
		if not root then
			removeRing(model)
		else
			update(ring, root, clock)
		end
	end
end

function DownedController.Start()
	if started then
		return
	end
	started = true
	RunService.Heartbeat:Connect(function()
		local ok, err = pcall(step)
		if not ok then
			warn(`[DownedController] {err}`)
		end
	end)
end

return DownedController
