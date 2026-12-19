--!strict
-- Title-screen backdrop (client only): slow cinematic shots over the Pantheon Online world behind the main menu.
--
-- The server builds the first zone at start (Config.Online.BuildWorldAtStart). This module picks its subjects from the
-- zone data (town, camps, boss court, gate, waypoints) at the zone's origin (MapKit.Origin). Workspace streaming only sends parts near the character, so each shot first asks
-- for its area with Player:RequestStreamAroundAsync. Lighting goes to the zone's world preset (DungeonLighting, owner
-- "menu", below a run or the world itself).
--
-- Each shot is a slow drift (a lateral track, an orbit or a crane) high over its subject at the world camera's
-- three-quarter angle, about 11 s, with a short fade through black between shots and the place's name captioned.
--
--   WorldBackdrop.Available() -> boolean     a built zone with markers exists
--   WorldBackdrop.Show() / Hide()
--   WorldBackdrop.Shot(dt) -> (CFrame, fov)  CameraController override while shown

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local WorldBackdrop = {}

local player = Players.LocalPlayer
local SHOT_TIME = 11
local FADE_TIME = 0.8
local ZONE = "Outskirts"

type Subject = { Position: Vector3, Name: string }
type Shot = { Subject: Subject, Kind: string, Seed: number }

local state = {
	Shown = false,
	Subjects = {} :: { Subject },
	Index = 0,
	Shot = nil :: Shot?,
	Time = 0,
	LastCamera = CFrame.new(),
	Gui = nil :: ScreenGui?,
	Fade = nil :: Frame?,
	Caption = nil :: TextLabel?,
	Faded = false,
}

-- Subjects come from the zone DATA (Shared/Online/Zones/<id>, via MapKit) placed at the zone's origin, not from the
-- built parts: with streaming on, the client has none of them until it asks. Available() also needs the zone folder,
-- i.e. the server really built it.
local function collectSubjects(): { Subject }
	local out: { Subject } = {}
	local world = workspace:FindFirstChild("World")
	if not (world and world:FindFirstChild(ZONE)) then
		return out
	end
	local ok, MapKit = pcall(function()
		return require(script.Parent:WaitForChild("MapKit")) :: any
	end)
	if not ok or not MapKit then
		return out
	end
	local data = MapKit.ZoneData(ZONE)
	if type(data) ~= "table" then
		return out
	end
	local origin: Vector3 = MapKit.Origin(ZONE)
	local floor = (tonumber(data.FloorY) or 2)
	local function add(position: any, name: any)
		if typeof(position) == "Vector3" and typeof(name) == "string" then
			table.insert(out, { Position = origin + Vector3.new(position.X, floor, position.Z), Name = name })
		end
	end
	-- the showpieces first and in between the camps: town, boss court, a camp, the gate, a camp...
	local camps = {}
	for _, camp in data.Camps or {} do
		table.insert(camps, camp)
	end
	if type(data.Town) == "table" then
		add(data.Town.Center, data.Town.Name)
	end
	if type(data.Boss) == "table" then
		add(data.Boss.Center or data.Boss.Spawn, data.Boss.Name)
	end
	if camps[1] then
		add(camps[#camps].Center, camps[#camps].Name)
	end
	if type(data.Gate) == "table" then
		add(data.Gate.Position, data.Gate.Name)
	end
	for i = 1, #camps - 1 do
		add(camps[i].Center, camps[i].Name)
	end
	for _, waypoint in data.Waypoints or {} do
		if not waypoint.Town then
			add(waypoint.Position, waypoint.Name)
		end
	end
	return out
end

-- Streaming: everything round the subject (best effort, never blocks the camera).
local function streamAround(position: Vector3)
	task.spawn(function()
		pcall(function()
			player:RequestStreamAroundAsync(position, 4)
		end)
	end)
end

local function ensureGui()
	if state.Gui then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "WorldBackdrop"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 1 -- under the menu
	gui.Parent = player:WaitForChild("PlayerGui")
	local fade = Instance.new("Frame")
	fade.Size = UDim2.fromScale(1, 1)
	fade.BackgroundColor3 = Color3.new(0, 0, 0)
	fade.BackgroundTransparency = 0
	fade.BorderSizePixel = 0
	fade.Parent = gui
	local caption = Instance.new("TextLabel")
	caption.AnchorPoint = Vector2.new(1, 1)
	caption.Position = UDim2.new(1, -36, 1, -30)
	caption.Size = UDim2.fromOffset(520, 30)
	caption.BackgroundTransparency = 1
	-- the display serif in bold (the thin calligraphic face read as an outline over the bright backdrop)
	caption.FontFace = Font.new(Font.fromEnum(Enum.Font.Merriweather).Family, Enum.FontWeight.Bold)
	caption.TextSize = 19
	caption.TextXAlignment = Enum.TextXAlignment.Right
	caption.TextColor3 = Color3.fromRGB(255, 232, 190)
	caption.TextStrokeColor3 = Color3.fromRGB(6, 4, 2)
	caption.TextStrokeTransparency = 0.3
	caption.TextTransparency = 1
	caption.Text = ""
	caption.Parent = gui
	state.Gui, state.Fade, state.Caption = gui, fade, caption
end

local function nextShot()
	local subjects = state.Subjects
	if #subjects == 0 then
		return
	end
	state.Index = state.Index % #subjects + 1
	local kinds = { "Track", "Orbit", "Crane" }
	local subject = subjects[state.Index]
	state.Shot = { Subject = subject, Kind = kinds[(state.Index - 1) % #kinds + 1], Seed = state.Index * 1.7 }
	state.Time = 0
	streamAround(subject.Position)
	-- also prefetch the next one
	local after = subjects[state.Index % #subjects + 1]
	if after then
		streamAround(after.Position)
	end
	local caption = state.Caption
	if caption then
		caption.Text = string.upper(subject.Name) .. "   ·   THE SUNSCORCHED OUTSKIRTS"
		caption.TextTransparency = 1
		TweenService:Create(caption, TweenInfo.new(1.2), { TextTransparency = 0.1 }):Play()
	end
	local fade = state.Fade
	if fade then
		TweenService:Create(fade, TweenInfo.new(FADE_TIME), { BackgroundTransparency = 1 }):Play()
	end
	state.Faded = false
end

function WorldBackdrop.Available(): boolean
	return #collectSubjects() > 0
end

-- Streamed content falls out again soon after a request, so while shown the current and next subjects are asked for
-- again every STREAM_EVERY seconds.
local STREAM_EVERY = 1.2
local streamLoop = 0
local function keepStreamed()
	streamLoop += 1
	local token = streamLoop
	task.spawn(function()
		while state.Shown and token == streamLoop do
			local subjects = state.Subjects
			if #subjects > 0 then
				local current = subjects[math.max(state.Index, 1)]
				local after = subjects[math.max(state.Index, 1) % #subjects + 1]
				if current then
					streamAround(current.Position)
				end
				if after then
					streamAround(after.Position)
				end
			end
			task.wait(STREAM_EVERY)
		end
	end)
end

function WorldBackdrop.Show()
	if state.Shown then
		return
	end
	state.Shown = true
	state.Subjects = collectSubjects()
	ensureGui()
	if state.Gui then
		state.Gui.Enabled = true
	end
	if state.Fade then
		state.Fade.BackgroundTransparency = 0
	end
	state.Shot = nil
	keepStreamed()
	pcall(function()
		local DungeonLighting = require(script.Parent.Parent:WaitForChild("Trials"):WaitForChild("DungeonLighting")) :: any
		DungeonLighting.Enter(ZONE, "menu")
	end)
end

function WorldBackdrop.Hide()
	if not state.Shown then
		return
	end
	state.Shown = false
	if state.Gui then
		state.Gui.Enabled = false
	end
	pcall(function()
		local DungeonLighting = require(script.Parent.Parent:WaitForChild("Trials"):WaitForChild("DungeonLighting")) :: any
		DungeonLighting.Leave("menu")
	end)
end

-- The camera for this frame: a slow move over the current subject, from the south-east like the game camera.
function WorldBackdrop.Shot(dt: number): (CFrame, number)
	if #state.Subjects == 0 then
		state.Subjects = collectSubjects()
		if #state.Subjects == 0 then
			return state.LastCamera, 50
		end
	end
	if not state.Shot then
		nextShot()
	end
	state.Time += dt
	local shot = state.Shot :: Shot
	local t = math.clamp(state.Time / SHOT_TIME, 0, 1)
	local eased = t * t * (3 - 2 * t)
	local focus = shot.Subject.Position
	local eye: Vector3
	local look = focus
	if shot.Kind == "Orbit" then
		local angle = math.rad(25) + shot.Seed + eased * math.rad(40)
		eye = focus + Vector3.new(math.sin(angle) * 135, 105, math.cos(angle) * 135)
	elseif shot.Kind == "Crane" then
		local height = 150 - eased * 70
		local yaw = math.rad(45) + shot.Seed * 0.3
		eye = focus + Vector3.new(math.sin(yaw) * (90 + eased * 20), height, math.cos(yaw) * (90 + eased * 20))
	else -- Track: slide sideways past the subject
		local yaw = math.rad(45)
		local side = Vector3.new(math.cos(yaw), 0, -math.sin(yaw))
		local offset = (eased - 0.5) * 110
		eye = focus + Vector3.new(math.sin(yaw) * 125, 100, math.cos(yaw) * 125) + side * offset
		look = focus + side * offset * 0.6
	end
	-- fade out shortly before the cut
	if not state.Faded and state.Time > SHOT_TIME - FADE_TIME then
		state.Faded = true
		if state.Fade then
			TweenService:Create(state.Fade, TweenInfo.new(FADE_TIME), { BackgroundTransparency = 0 }):Play()
		end
		if state.Caption then
			TweenService:Create(state.Caption, TweenInfo.new(FADE_TIME), { TextTransparency = 1 }):Play()
		end
	end
	if state.Time >= SHOT_TIME then
		nextShot()
	end
	local camera = CFrame.lookAt(eye, look) * CFrame.Angles(0, math.rad(10), 0) -- subject right of the menu column
	state.LastCamera = camera
	return camera, 40
end

return WorldBackdrop
