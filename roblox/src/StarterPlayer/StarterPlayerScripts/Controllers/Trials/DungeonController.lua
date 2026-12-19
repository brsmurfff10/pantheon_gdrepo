-- Trials dungeons (client): what the local player sees of a run's dungeon (roblox/TRIALS.md "Wave 3").
--   * Wall fading: tall pieces (Workspace.Trials.Run_<id>.Tall, attribute Fade) between the camera and the local
--     character fade out smoothly through LocalTransparencyModifier, and back in once they no longer hide it.
--   * Gates: every gate Model (Run_<id>.Gates, attribute State = "Open"|"Closed"|"Sealed") slides down into the floor
--     when it opens and rises when it seals (the server snaps the parts; this replays the motion from the other pose).
--   * Fork plates: a glowing ring in the reward colour on each pending branch gate's vote plate (RunState.Doors
--     Trigger / Kind). The reward signs above the gates are TrialsController's door boards (the same Doors entries).
--   * Minimap: a small corner map of the rooms explored so far (RunState.Dungeon.Explored), the room the local
--     player stands in highlighted, the fight in progress in red, cleared rooms dimmed, unexplored fork branches
--     shown faintly with their reward glyph, and the party as dots.
-- Data: RunState.Dungeon { LayoutId, Origin, Explored, Cleared, Dead, Active, Gates, Branches, ... } and the layout
-- module itself (ReplicatedStorage.Shared.Trials.Dungeons.<LayoutId>) for the room rectangles.
--
-- Start() is called once by ClientMain (startTrials("DungeonController")).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local DungeonLighting = require(script.Parent:WaitForChild("DungeonLighting"))

local DungeonController = {}

local player = Players.LocalPlayer

local KIND_COLORS = {
	Boon = Color3.fromRGB(255, 176, 60),
	Obols = Color3.fromRGB(250, 228, 120),
	Heal = Color3.fromRGB(110, 230, 120),
	Shop = Color3.fromRGB(90, 200, 255),
	Fountain = Color3.fromRGB(110, 230, 120),
	Shrine = Color3.fromRGB(255, 176, 60),
	Elite = Color3.fromRGB(230, 60, 60),
	Boss = Color3.fromRGB(170, 80, 255),
}
local KIND_GLYPHS = { Boon = "❖", Obols = "◉", Heal = "✚", Shop = "⚖", Fountain = "✚", Shrine = "❖", Elite = "☠", Boss = "★" }
local ROOM_COLORS = {
	Start = Color3.fromRGB(150, 128, 92),
	Corridor = Color3.fromRGB(112, 92, 66),
	Fork = Color3.fromRGB(128, 106, 76),
	Combat = Color3.fromRGB(176, 140, 92),
	Elite = Color3.fromRGB(186, 98, 78),
	Choice = Color3.fromRGB(96, 150, 176),
	Boss = Color3.fromRGB(140, 92, 186),
}
local PRIORITY = { Boss = 5, Elite = 5, Combat = 5, Choice = 4, Start = 3, Fork = 2, Corridor = 1 }

local FADE_TO = 0.78 -- LocalTransparencyModifier of a wall hiding the character
local FADE_RATE = 7 -- per second
local FADE_INTERVAL = 1 / 20
local GATE_TIME = 0.55
local MAP_SIZE = 184

local state = {
	RunId = nil :: string?,
	Run = nil :: any,
	View = nil :: any,
	Layout = nil :: any,
	LayoutId = nil :: string?,
	Origin = Vector3.zero,
	Rooms = {} :: { any }, -- { Id, Kind, Min, Max (world), Frame, Glyph }
	Folder = nil :: Instance?,
	Faded = {} :: { [BasePart]: number },
	Hit = {} :: { [BasePart]: boolean },
	FadeClock = 0,
	Gates = {} :: { [Instance]: RBXScriptConnection },
	Anims = {} :: { { Part: BasePart, From: CFrame, To: CFrame, Start: number } },
	Plates = {} :: { BasePart },
	PlateKey = "",
	Gui = nil :: ScreenGui?,
	Canvas = nil :: Frame?,
	Dots = {} :: { [string]: Frame },
	MapScale = 1,
	MapMin = Vector2.zero,
	MapOffset = Vector2.zero,
	CurrentRoom = nil :: string?,
	MapClock = 0,
	Warned = false,
}

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function v3(t: any): Vector3
	if typeof(t) == "Vector3" then
		return t
	end
	if type(t) ~= "table" then
		return Vector3.zero
	end
	return Vector3.new(tonumber(t[1] or t.x or t.X) or 0, tonumber(t[2] or t.y or t.Y) or 0, tonumber(t[3] or t.z or t.Z) or 0)
end

local function setOf(list: any): { [string]: boolean }
	local out = {}
	if type(list) == "table" then
		for k, v in list do
			if type(k) == "number" then
				out[tostring(v)] = true
			elseif v then
				out[tostring(k)] = true
			end
		end
	end
	return out
end

local function myRoot(): BasePart?
	local character = player and player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

local function runFolder(): Instance?
	if state.Folder and state.Folder.Parent then
		return state.Folder
	end
	if not state.RunId then
		return nil
	end
	local trials = workspace:FindFirstChild("Trials")
	local f = trials and trials:FindFirstChild("Run_" .. state.RunId)
	state.Folder = f
	return f
end

local function clientFolder(): Folder
	local f = workspace:FindFirstChild("DungeonClient")
	if not f then
		f = Instance.new("Folder")
		f.Name = "DungeonClient"
		f.Archivable = false
		f.Parent = workspace
	end
	return f :: Folder
end

----------------------------------------------------------------------------------------------------
-- Wall fading
----------------------------------------------------------------------------------------------------

-- extra fade-ray targets round the character (planar offsets, studs, in the camera's frame: +Z is toward the camera
-- at yaw 0; updateFades turns them by the camera's actual yaw, so an isometric view fades the right walls too)
local BUBBLE = {
	Vector3.new(7, 0, 0),
	Vector3.new(-7, 0, 0),
	Vector3.new(0, 0, 7),
	Vector3.new(5, 0, 5),
	Vector3.new(-5, 0, 5),
	Vector3.new(0, 0, -5),
}

local fadeParams = RaycastParams.new()
fadeParams.FilterType = Enum.RaycastFilterType.Include

-- The parts that fade together with `part` (all of a kit Model piece, else the part alone).
local groupCache: { [BasePart]: { BasePart } } = setmetatable({}, { __mode = "k" }) :: any
local function groupOf(part: BasePart, tall: Instance): { BasePart }
	local cached = groupCache[part]
	if cached then
		return cached
	end
	local group = { part }
	local model = part.Parent
	if model and model ~= tall and model:IsA("Model") then
		group = {}
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(group, d)
			end
		end
	end
	groupCache[part] = group
	return group
end

local function castFades(tall: Instance, from: Vector3, to: Vector3, radius: number)
	local origin = from
	for _ = 1, 8 do
		local offset = to - origin
		if offset.Magnitude < 0.5 or offset.Magnitude > 1000 then
			return -- (> 1000: the camera hasn't caught up after a teleport; casts are capped at 1024 studs)
		end
		local result = if radius > 0 then workspace:Spherecast(origin, radius, offset, fadeParams) else workspace:Raycast(origin, offset, fadeParams)
		if not result then
			return
		end
		local part = result.Instance
		if part:IsA("BasePart") and part:GetAttribute("Fade") then
			for _, p in groupOf(part, tall) do
				state.Hit[p] = true
			end
		end
		origin = result.Position + offset.Unit * 0.6
	end
end

-- Tall pieces are CanQuery = false on the server (no gameplay query may hit them); this client turns it on for its
-- own copies so the fade rays can find them (local only: the server and other clients are unaffected).
local preparedTall: Instance? = nil
local tallConnection: RBXScriptConnection? = nil
local function prepareTall(tall: Instance)
	if preparedTall == tall then
		return
	end
	preparedTall = tall
	if tallConnection then
		tallConnection:Disconnect()
	end
	for _, d in tall:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanQuery = true
		end
	end
	tallConnection = tall.DescendantAdded:Connect(function(d)
		if d:IsA("BasePart") then
			d.CanQuery = true
		end
	end)
end

local function updateFades(dt: number)
	state.FadeClock += dt
	local folder = state.RunId and runFolder()
	local tall = folder and folder:FindFirstChild("Tall")
	local camera = workspace.CurrentCamera
	local root = myRoot()
	if state.FadeClock >= FADE_INTERVAL then
		state.FadeClock = 0
		table.clear(state.Hit)
		if tall and camera and root then
			prepareTall(tall)
			fadeParams.FilterDescendantsInstances = { tall }
			local eye = camera.CFrame.Position
			local p = root.Position
			castFades(tall, eye, p + Vector3.new(0, 2.5, 0), 0)
			castFades(tall, eye, p - Vector3.new(0, 1.5, 0), 0)
			castFades(tall, eye, p, 2.2)
			-- a clear bubble round the character, so a wall beside it never hides the fight at its feet
			local look = camera.CFrame.LookVector
			local yaw = if math.abs(look.X) > 1e-4 then math.atan2(-look.X, -look.Z) else 0
			local turn = CFrame.Angles(0, yaw, 0)
			for _, offset in BUBBLE do
				castFades(tall, eye, p + (if yaw ~= 0 then turn:VectorToWorldSpace(offset) else offset), 0)
			end
		end
		for part in state.Hit do
			if state.Faded[part] == nil then
				state.Faded[part] = 0
			end
		end
	end
	local step = math.min(dt * FADE_RATE, 1)
	for part, value in state.Faded do
		local target = if state.Hit[part] then FADE_TO else 0
		local nextValue = value + (target - value) * step
		if math.abs(target - nextValue) < 0.01 then
			nextValue = target
		end
		if part.Parent == nil then
			state.Faded[part] = nil
		elseif nextValue <= 0 and target == 0 then
			part.LocalTransparencyModifier = 0
			state.Faded[part] = nil
		else
			part.LocalTransparencyModifier = nextValue
			state.Faded[part] = nextValue
		end
	end
end

local function clearFades()
	for part in state.Faded do
		if part.Parent then
			part.LocalTransparencyModifier = 0
		end
	end
	table.clear(state.Faded)
	table.clear(state.Hit)
end

----------------------------------------------------------------------------------------------------
-- Gates
----------------------------------------------------------------------------------------------------

local function animateGate(model: Instance)
	local open = model:GetAttribute("State") == "Open"
	local depth = tonumber(model:GetAttribute("OpenDepth")) or 13
	local t = os.clock()
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			local base = part:GetAttribute("BaseCFrame")
			if typeof(base) == "CFrame" then
				local lowered = base - Vector3.new(0, depth, 0)
				-- replay from the other pose (the server has already snapped the part)
				for i = #state.Anims, 1, -1 do
					if state.Anims[i].Part == part then
						table.remove(state.Anims, i)
					end
				end
				table.insert(state.Anims, { Part = part, From = if open then base else lowered, To = if open then lowered else base, Start = t })
			end
		end
	end
end

local function watchGate(model: Instance)
	if state.Gates[model] or not model:IsA("Model") then
		return
	end
	state.Gates[model] = model:GetAttributeChangedSignal("State"):Connect(function()
		animateGate(model)
	end)
end

local function watchGates()
	local folder = runFolder()
	local gates = folder and folder:FindFirstChild("Gates")
	if not gates then
		return
	end
	for _, model in gates:GetChildren() do
		watchGate(model)
	end
end

local function updateGates()
	local t = os.clock()
	for i = #state.Anims, 1, -1 do
		local anim = state.Anims[i]
		local alpha = math.clamp((t - anim.Start) / GATE_TIME, 0, 1)
		local eased = 1 - (1 - alpha) ^ 3
		if anim.Part.Parent then
			anim.Part.CFrame = anim.From:Lerp(anim.To, eased)
		end
		if alpha >= 1 or not anim.Part.Parent then
			table.remove(state.Anims, i)
		end
	end
end

local function clearGates()
	for _, connection in state.Gates do
		connection:Disconnect()
	end
	table.clear(state.Gates)
	table.clear(state.Anims)
end

----------------------------------------------------------------------------------------------------
-- Fork plates
----------------------------------------------------------------------------------------------------

local function clearPlates()
	for _, part in state.Plates do
		part:Destroy()
	end
	table.clear(state.Plates)
	state.PlateKey = ""
end

local function refreshPlates(run: any)
	local doors = run and run.Doors
	local show = type(doors) == "table" and #doors > 0 and run.Phase ~= "Fighting" and run.Phase ~= "Ended"
	local keyParts = {}
	if show then
		for _, door in doors do
			table.insert(keyParts, string.format("%s:%s:%s", tostring(door.Id), tostring(door.Kind), tostring(door.Trigger)))
		end
	end
	local plateKey = table.concat(keyParts, "|")
	if plateKey == state.PlateKey then
		return
	end
	clearPlates()
	state.PlateKey = plateKey
	if not show then
		return
	end
	for _, door in doors do
		local at = door.Trigger
		if typeof(at) == "Vector3" then
			local color = KIND_COLORS[tostring(door.Kind)] or Color3.fromRGB(255, 220, 150)
			for i, spec in { { 10, 0.45 }, { 7.6, 0.75 } } do
				local ring = Instance.new("Part")
				ring.Name = "ForkPlate"
				ring.Shape = Enum.PartType.Cylinder
				ring.Anchored = true
				ring.CanCollide = false
				ring.CanQuery = false
				ring.CanTouch = false
				ring.CastShadow = false
				ring.Material = Enum.Material.Neon
				ring.Color = if i == 1 then color else Color3.new(0.08, 0.06, 0.04)
				ring.Transparency = spec[2]
				ring.Size = Vector3.new(0.06 + i * 0.01, spec[1], spec[1])
				ring.CFrame = CFrame.new(at.X, at.Y + 0.05 + i * 0.01, at.Z) * CFrame.Angles(0, 0, math.rad(90))
				ring.Parent = clientFolder()
				table.insert(state.Plates, ring)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Choice-room labels
----------------------------------------------------------------------------------------------------

-- A floating name over each of a choice room's three props (RunState.ChoiceSpots) until the local player has picked.
local CHOICE_LABELS = { Shop = "MERCHANT", Fountain = "FOUNTAIN", Shrine = "ASPECT SHRINE" }
local choiceLabels: { Instance } = {}
local choiceKey = ""

local function clearChoiceLabels()
	for _, label in choiceLabels do
		label:Destroy()
	end
	table.clear(choiceLabels)
	choiceKey = ""
end

local function refreshChoiceLabels(run: any)
	local spots = run and run.RoomKind == "Choice" and run.Phase ~= "Ended" and run.Choice == nil and run.ChoiceSpots
	local key = ""
	if type(spots) == "table" then
		key = tostring(run.RoomId)
	end
	if key == choiceKey then
		return
	end
	clearChoiceLabels()
	choiceKey = key
	if key == "" then
		return
	end
	for kind, spot in spots do
		if typeof(spot) == "Vector3" then
			local color = KIND_COLORS[tostring(kind)] or Color3.new(1, 1, 1)
			local anchor = Instance.new("Part")
			anchor.Name = "ChoiceLabel"
			anchor.Anchored = true
			anchor.CanCollide = false
			anchor.CanQuery = false
			anchor.CanTouch = false
			anchor.Transparency = 1
			anchor.Size = Vector3.new(0.2, 0.2, 0.2)
			anchor.Position = spot + Vector3.new(0, 11, 0)
			local board = Instance.new("BillboardGui")
			board.Size = UDim2.fromOffset(200, 54)
			board.AlwaysOnTop = true
			board.MaxDistance = 140
			board.LightInfluence = 0
			board.Parent = anchor
			local glyph = Instance.new("TextLabel")
			glyph.BackgroundTransparency = 1
			glyph.Size = UDim2.new(1, 0, 0, 28)
			glyph.Font = Enum.Font.GothamBlack
			glyph.TextSize = 26
			glyph.Text = KIND_GLYPHS[tostring(kind)] or "?"
			glyph.TextColor3 = color
			glyph.TextStrokeTransparency = 0.2
			glyph.Parent = board
			local name = Instance.new("TextLabel")
			name.BackgroundTransparency = 1
			name.Position = UDim2.fromOffset(0, 28)
			name.Size = UDim2.new(1, 0, 0, 22)
			name.Font = Enum.Font.GothamBlack
			name.TextSize = 16
			name.Text = CHOICE_LABELS[tostring(kind)] or tostring(kind)
			name.TextColor3 = color
			name.TextStrokeTransparency = 0.2
			name.Parent = board
			anchor.Parent = clientFolder()
			table.insert(choiceLabels, anchor)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Minimap
----------------------------------------------------------------------------------------------------

local function destroyMap()
	if state.Gui then
		state.Gui:Destroy()
	end
	state.Gui = nil
	state.Canvas = nil
	table.clear(state.Dots)
	table.clear(state.Rooms)
end

local function toMap(position: Vector3): UDim2
	local x = (position.X - state.MapMin.X) * state.MapScale + state.MapOffset.X
	local y = (position.Z - state.MapMin.Y) * state.MapScale + state.MapOffset.Y
	return UDim2.fromOffset(x, y)
end

local function buildMap()
	destroyMap()
	local layout = state.Layout
	if type(layout) ~= "table" or type(layout.Rooms) ~= "table" then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "DungeonMap"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 4
	local frame = Instance.new("Frame")
	frame.Name = "Map"
	frame.AnchorPoint = Vector2.new(1, 0)
	frame.Position = UDim2.new(1, -16, 0, 120) -- below the MENU button and the Aspect strip
	frame.Size = UDim2.fromOffset(MAP_SIZE, MAP_SIZE)
	frame.BackgroundColor3 = Color3.fromRGB(18, 14, 12)
	frame.BackgroundTransparency = 0.35
	frame.BorderSizePixel = 0
	frame.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = frame
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(214, 162, 52)
	stroke.Thickness = 1.5
	stroke.Transparency = 0.3
	stroke.Parent = frame
	local canvas = Instance.new("Frame")
	canvas.Name = "Canvas"
	canvas.BackgroundTransparency = 1
	canvas.Size = UDim2.fromScale(1, 1)
	canvas.ClipsDescendants = true
	canvas.Parent = frame

	-- fit every room into the square (north, -Z, up)
	local origin = state.Origin
	local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
	for i, r in layout.Rooms do
		local b = r.Bounds or {}
		local center = origin + v3(r.Center)
		local a = if b.Min then origin + v3(b.Min) else center - Vector3.new(20, 0, 20)
		local c = if b.Max then origin + v3(b.Max) else center + Vector3.new(20, 0, 20)
		local rmin = Vector3.new(math.min(a.X, c.X), 0, math.min(a.Z, c.Z))
		local rmax = Vector3.new(math.max(a.X, c.X), 0, math.max(a.Z, c.Z))
		minX, minZ = math.min(minX, rmin.X), math.min(minZ, rmin.Z)
		maxX, maxZ = math.max(maxX, rmax.X), math.max(maxZ, rmax.Z)
		-- the exact floor boxes (layout Rooms[i].Boxes: L / cross / bent corridors), else the bounds
		local boxes = {}
		for _, bx in (type(r.Boxes) == "table" and r.Boxes) or {} do
			if bx.Min and bx.Max then
				local p, q = origin + v3(bx.Min), origin + v3(bx.Max)
				table.insert(boxes, { Min = Vector3.new(math.min(p.X, q.X), 0, math.min(p.Z, q.Z)), Max = Vector3.new(math.max(p.X, q.X), 0, math.max(p.Z, q.Z)) })
			end
		end
		if #boxes == 0 then
			boxes = { { Min = rmin, Max = rmax } }
		end
		local area = 0
		for _, bx in boxes do
			area += (bx.Max.X - bx.Min.X) * (bx.Max.Z - bx.Min.Z)
		end
		table.insert(state.Rooms, { Id = tostring(r.Id or `R{i}`), Kind = tostring(r.Kind or "Corridor"), Min = rmin, Max = rmax, Boxes = boxes, Area = area, Frames = {} })
	end
	local pad = 10
	local span = math.max(maxX - minX, maxZ - minZ, 1)
	state.MapScale = (MAP_SIZE - pad * 2) / span
	state.MapMin = Vector2.new(minX, minZ)
	state.MapOffset = Vector2.new(pad + ((span - (maxX - minX)) * state.MapScale) / 2, pad + ((span - (maxZ - minZ)) * state.MapScale) / 2)

	for _, room in state.Rooms do
		-- one frame per floor box; the largest carries the outline and the glyph
		local largest, largestArea = nil, -1
		for _, bx in room.Boxes do
			local part = Instance.new("Frame")
			part.Name = room.Id
			part.BorderSizePixel = 0
			part.Position = toMap(bx.Min)
			part.Size = UDim2.fromOffset(math.max((bx.Max.X - bx.Min.X) * state.MapScale, 2), math.max((bx.Max.Z - bx.Min.Z) * state.MapScale, 2))
			part.BackgroundColor3 = ROOM_COLORS[room.Kind] or ROOM_COLORS.Corridor
			part.Visible = false
			part.ZIndex = if room.Kind == "Corridor" then 1 else 2
			part.Parent = canvas
			table.insert(room.Frames, part)
			local boxArea = (bx.Max.X - bx.Min.X) * (bx.Max.Z - bx.Min.Z)
			if boxArea > largestArea then
				largest, largestArea = part, boxArea
			end
		end
		local box = largest :: Frame
		local boxStroke = Instance.new("UIStroke")
		boxStroke.Name = "Stroke"
		boxStroke.Color = Color3.fromRGB(255, 220, 140)
		boxStroke.Thickness = 0
		boxStroke.Parent = box
		local glyph = Instance.new("TextLabel")
		glyph.Name = "Glyph"
		glyph.BackgroundTransparency = 1
		glyph.Size = UDim2.fromScale(1, 1)
		glyph.Font = Enum.Font.GothamBlack
		glyph.TextScaled = true
		glyph.Text = ""
		glyph.TextColor3 = Color3.new(1, 1, 1)
		glyph.ZIndex = 4
		glyph.Parent = box
		local constraint = Instance.new("UITextSizeConstraint")
		constraint.MaxTextSize = 14
		constraint.Parent = glyph
		room.Frame = box
		room.Stroke = boxStroke
		room.Glyph = glyph
	end
	state.Canvas = canvas
	gui.Parent = player:WaitForChild("PlayerGui")
	state.Gui = gui
end

-- The room the local player stands in (most specific when bounds overlap).
local function roomAt(position: Vector3): string?
	local best, bestScore = nil, -math.huge
	for _, room in state.Rooms do
		local inside = false
		for _, bx in room.Boxes or { room } do
			if position.X >= bx.Min.X and position.X <= bx.Max.X and position.Z >= bx.Min.Z and position.Z <= bx.Max.Z then
				inside = true
				break
			end
		end
		if inside then
			local area = room.Area or (room.Max.X - room.Min.X) * (room.Max.Z - room.Min.Z)
			local score = (PRIORITY[room.Kind] or 1) * 1e7 - area
			if score > bestScore then
				best, bestScore = room.Id, score
			end
		end
	end
	return best
end

local function refreshRooms()
	local view = state.View
	if type(view) ~= "table" or not state.Canvas then
		return
	end
	local explored = setOf(view.Explored)
	local cleared = setOf(view.Cleared)
	local dead = setOf(view.Dead)
	local branches = if type(view.Branches) == "table" then view.Branches else {}
	for _, room in state.Rooms do
		local box, stroke, glyph = room.Frame, room.Stroke, room.Glyph
		if not box then
			continue
		end
		local id = room.Id
		local branchKind = branches[id]
		local seen = explored[id] or id == state.CurrentRoom
		local visible = (seen and not dead[id]) or (branchKind ~= nil and not dead[id])
		local base = ROOM_COLORS[room.Kind] or ROOM_COLORS.Corridor
		local color, transparency = base, 0.05
		if not seen then
			transparency = 0.82
		elseif cleared[id] then
			color = base:Lerp(Color3.new(0.1, 0.08, 0.06), 0.45)
			transparency = 0.1
		end
		for _, part in room.Frames or { box } do
			part.Visible = visible
			part.BackgroundColor3 = color
			part.BackgroundTransparency = transparency
		end
		if id == view.Active then
			stroke.Color = Color3.fromRGB(235, 70, 60)
			stroke.Thickness = 2
		elseif id == state.CurrentRoom then
			stroke.Color = Color3.fromRGB(255, 220, 140)
			stroke.Thickness = 2
		else
			stroke.Thickness = 0
		end
		if branchKind ~= nil and not cleared[id] then
			glyph.Text = KIND_GLYPHS[tostring(branchKind)] or "?"
			glyph.TextColor3 = KIND_COLORS[tostring(branchKind)] or Color3.new(1, 1, 1)
		elseif cleared[id] and room.Kind ~= "Corridor" and room.Kind ~= "Fork" and room.Kind ~= "Start" then
			glyph.Text = "✓"
			glyph.TextColor3 = Color3.fromRGB(200, 190, 170)
		elseif seen and room.Kind == "Choice" then
			glyph.Text = "?"
			glyph.TextColor3 = Color3.fromRGB(150, 220, 255)
		elseif seen and room.Kind == "Boss" then
			glyph.Text = KIND_GLYPHS.Boss
			glyph.TextColor3 = KIND_COLORS.Boss
		else
			glyph.Text = ""
		end
	end
end

local function updateDots()
	local canvas = state.Canvas
	local run = state.Run
	if not canvas or type(run) ~= "table" then
		return
	end
	local seen = {}
	local members = if type(run.Members) == "table" then run.Members else {}
	for i, member in members do
		local model = member.Model
		local root = typeof(model) == "Instance" and model:FindFirstChild("HumanoidRootPart")
		if not root or member.Left then
			continue
		end
		local isMe = member.UserId ~= nil and player and tostring(member.UserId) == tostring(player.UserId)
		local dotKey = tostring(member.UserId or ("bot" .. i))
		seen[dotKey] = true
		local dot = state.Dots[dotKey]
		if not dot then
			dot = Instance.new("Frame")
			dot.Name = "Dot"
			dot.AnchorPoint = Vector2.new(0.5, 0.5)
			dot.BorderSizePixel = 0
			dot.ZIndex = 6
			local round = Instance.new("UICorner")
			round.CornerRadius = UDim.new(1, 0)
			round.Parent = dot
			dot.Parent = canvas
			state.Dots[dotKey] = dot
		end
		local size = if isMe then 8 else 6
		dot.Size = UDim2.fromOffset(size, size)
		dot.BackgroundColor3 = if member.Downed then Color3.fromRGB(230, 70, 60) elseif isMe then Color3.new(1, 1, 1) elseif member.IsBot then Color3.fromRGB(150, 200, 255) else Color3.fromRGB(120, 255, 160)
		dot.Position = toMap((root :: BasePart).Position)
	end
	for dotKey, dot in state.Dots do
		if not seen[dotKey] then
			dot:Destroy()
			state.Dots[dotKey] = nil
		end
	end
end

-- Dungeon lights (Run_<id>.Lights, attribute DungeonLight): the nearest few to the local player are switched on
-- locally and the rest off, so a 190-light layout costs the renderer only what is on screen.
local LIGHT_COUNT = 24
local SHADOW_COUNT = 6 -- the nearest few lights also cast shadows (walls and pillars throw them across the floor)
-- Torch pools are kept tight so the dungeon stays dark between them (DungeonLighting): each layout light is scaled
-- once, on this client, the first time it's seen.
local LIGHT_RANGE_SCALE = 0.72
local LIGHT_BRIGHTNESS_SCALE = 0.9
local LIGHT_RANGE = 170
local lightClock = 0
local function updateLights(dt: number)
	lightClock += dt
	if lightClock < 0.5 then
		return
	end
	lightClock = 0
	local folder = runFolder()
	local lights = folder and folder:FindFirstChild("Lights")
	local root = myRoot()
	if not lights or not root then
		return
	end
	local list = {}
	for _, d in lights:GetDescendants() do
		if d:IsA("PointLight") and d:GetAttribute("DungeonLight") and d.Parent and d.Parent:IsA("BasePart") then
			if not d:GetAttribute("ClientScaled") then
				d:SetAttribute("ClientScaled", true)
				d.Range *= LIGHT_RANGE_SCALE
				d.Brightness *= LIGHT_BRIGHTNESS_SCALE
			end
			local distance = ((d.Parent :: BasePart).Position - root.Position).Magnitude
			table.insert(list, { Light = d, Distance = distance })
		end
	end
	table.sort(list, function(a, b)
		return a.Distance < b.Distance
	end)
	-- phones (GraphicsSettings Quality, mirrored as Gfx_Quality): fewer lights on, and few or no shadow-casting ones
	local quality = Players.LocalPlayer:GetAttribute("Gfx_Quality")
	local lightCount = if quality == "Low" then 12 elseif quality == "Medium" then 18 else LIGHT_COUNT
	local shadowCount = if quality == "Low" then 0 elseif quality == "Medium" then 2 else SHADOW_COUNT
	for i, entry in list do
		local on = i <= lightCount and entry.Distance <= LIGHT_RANGE
		if entry.Light.Enabled ~= on then
			entry.Light.Enabled = on
		end
		local shadows = on and i <= shadowCount
		if entry.Light.Shadows ~= shadows then
			entry.Light.Shadows = shadows
		end
	end
end

local function updateMap(dt: number)
	state.MapClock += dt
	if state.MapClock < 0.1 then
		return
	end
	state.MapClock = 0
	if not state.Gui then
		return
	end
	local root = myRoot()
	local current = if root then roomAt(root.Position) else nil
	if current ~= state.CurrentRoom then
		state.CurrentRoom = current
		refreshRooms()
	end
	updateDots()
end

----------------------------------------------------------------------------------------------------
-- Run state
----------------------------------------------------------------------------------------------------

local function reset()
	clearFades()
	clearGates()
	clearPlates()
	clearChoiceLabels()
	destroyMap()
	DungeonLighting.Leave()
	state.RunId = nil
	state.Run = nil
	state.View = nil
	state.Layout = nil
	state.LayoutId = nil
	state.Folder = nil
	state.CurrentRoom = nil
end

local function loadLayout(id: string): any?
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local trials = shared and shared:FindFirstChild("Trials")
	local dungeons = trials and trials:FindFirstChild("Dungeons")
	local module = dungeons and dungeons:FindFirstChild(id)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function onRunState(data: any)
	if type(data) ~= "table" then
		return
	end
	if data.Phase == "Ended" then
		reset()
		return
	end
	local runId = tostring(data.RunId)
	if runId ~= state.RunId then
		reset()
		state.RunId = runId
	end
	state.Run = data
	DungeonLighting.Enter(data.RealmId)
	local view = data.Dungeon
	if type(view) ~= "table" then
		return
	end
	state.View = view
	if typeof(view.Origin) == "Vector3" then
		state.Origin = view.Origin
	end
	local layoutId = tostring(view.LayoutId)
	if layoutId ~= state.LayoutId then
		state.LayoutId = layoutId
		state.Layout = loadLayout(layoutId)
		buildMap()
	end
	watchGates()
	refreshRooms()
	refreshPlates(data)
	refreshChoiceLabels(data)
end

local function onEvent(kind: any, data: any)
	if kind == "RunState" then
		onRunState(data)
	elseif kind == "RunEnd" or kind == "RunClosed" or kind == "LeftRun" then
		reset()
	end
end

function DungeonController.Start()
	if not player then
		return
	end
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes", 30)
		local event = remotes and remotes:WaitForChild("TrialEvent", 30)
		if not event or not event:IsA("RemoteEvent") then
			warn("[DungeonController] TrialEvent not found")
			return
		end
		event.OnClientEvent:Connect(function(kind, data)
			local ok, err = pcall(onEvent, kind, data)
			if not ok then
				warn("[DungeonController] " .. tostring(kind) .. ": " .. tostring(err))
			end
		end)
	end)
	RunService:BindToRenderStep("DungeonController", Enum.RenderPriority.Camera.Value + 2, function(dt)
		if not state.RunId then
			return
		end
		local ok, err = pcall(function()
			updateGates()
			updateFades(dt)
			updateMap(dt)
			updateLights(dt)
		end)
		if not ok and not state.Warned then
			state.Warned = true -- once: this runs every frame
			warn("[DungeonController] " .. tostring(err))
		end
	end)
end

return DungeonController
