-- Trials attack telegraphs on the floor (client): draws the server's "Telegraph" TrialEvents (MobService) in the
-- toon style of the arena's own telegraphs (EffectsController's disks, segmented rings and lanes): a dark
-- translucent floor fill, an inner fill in the danger colour that grows to the edge over the wind-up, and a crisp
-- Neon edge over a darker ink line. Red for mobs, orange for elites, purple for bosses. When the wind-up ends the
-- inner fill flashes and the whole shape fades out; a cancelled telegraph (Cancel = true: the mob was interrupted)
-- fades without the flash. Nothing pops out.
--
-- Shapes (TRIALS.md "Telegraph"): Circle { Position, Radius }, Line { Position = start, Direction, Length, Width },
-- Cone { Position = apex, Direction, Radius = range, Angle (degrees) }, Ring { Position, Radius = outer, Width }.
-- Position is on the floor. Timing is server-side (At + Duration, GetServerTimeNow), so the fill lands exactly
-- on the hit whatever the latency.
--
-- Also draws the Molten elite's burning ground ("MobFx" Kind "Affix", Attack "MoltenPool", Radius, Duration).
--
-- Pantheon Online (ONLINE.md "Combat feel and telegraphs"): world mobs and world bosses use the same events (MobService
-- sends a world mob's telegraphs only to players near it). Elite and boss telegraphs are drawn with wider, brighter
-- edges (EMPHASIS), and over the last part of every wind-up (PULSE_FROM) the edge flickers toward white: "move now".
-- Danger "Safe" (group content, ONLINE.md "Raids"): a golden zone to stand IN (a raid soak circle), same shapes.
-- Telegraphs farther than CULL_RANGE from the camera are skipped, and the parts are pooled (no Instance.new per attack).
--
-- Polish step 8: outline first, low-alpha fill. The dark base and the growing fill are more see-through (BASE_ALPHA,
-- FILL_ALPHA) so the fight under a telegraph still reads, and when several telegraphs are live at once their bases and
-- fills fade further (crowdFade: about 0.6x at eight), while the Neon edges and the impact flash stay full strength.
-- Bosses are a hot rose instead of violet, so they read on the violet Erebus floor and the dusk zones.
--
-- Start() is called once by ClientMain.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local TelegraphController = {}

local THICK = 0.05
local FADE_IN = 0.08
local FLASH = 0.09
local FADE_OUT = 0.3
local CANCEL_FADE = 0.2
local EDGE = 0.22 -- Neon edge width
local INK = 0.5 -- ink line width (under the edge, so it shows as a dark outline both sides)
local LAYER = { Base = 0.04, Fill = 0.06, Ink = 0.075, Edge = 0.09 }
-- Edge / ink width multipliers and the base's opacity boost by danger (elites and bosses read from further away).
local EMPHASIS = {
	Mob = { Width = 1, Base = 0 },
	Elite = { Width = 1.45, Base = 0.08 },
	Boss = { Width = 1.8, Base = 0.12 },
	Safe = { Width = 1.6, Base = 0.1 },
}
local PULSE_FROM = 0.72 -- wind-up progress after which the edge flickers toward white
local PULSE_RATE = 22 -- radians per second
local CULL_RANGE = 240 -- studs from the camera's focus
local POOL_MAX = 900 -- parts kept for reuse (per class)
local BASE_ALPHA = 0.6 -- the dark floor fill's transparency (was 0.42: solid discs hid the fight)
local FILL_ALPHA = 0.62 -- the growing danger fill (was 0.5)
local CROWD_FROM = 3 -- live telegraphs before bases and fills start to fade
local edgeW, inkW = EDGE, INK -- the widths the builders use (set per telegraph)

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local DANGER = {
	Mob = Color3.fromRGB(255, 58, 46),
	Elite = Color3.fromRGB(255, 150, 35),
	Boss = Color3.fromRGB(255, 84, 160), -- hot rose (was violet, lost on the violet raid floor)
	-- not a hit: a place to stand (the Halls of Erebus' soak circles, Services/Online/RaidService)
	Safe = Color3.fromRGB(255, 214, 110),
}
local MOLTEN = Color3.fromRGB(255, 110, 25)

type Entry = { Part: BasePart, Alpha: number }
type Telegraph = {
	Entries: { Entry },
	Fill: { Entry },
	Update: ((progress: number) -> ())?,
	Pulse: ((t: number) -> ())?,
	StartsAt: number, -- server time
	Duration: number,
	Created: number, -- os.clock
	State: string, -- "Filling" | "Flash" | "Fading" | "Holding"
	StateAt: number, -- os.clock
	FadeTime: number,
	HoldUntil: number?, -- os.clock (persistent hazards)
	Color: Color3,
	Edges: { BasePart }, -- the Neon edge parts (the pre-impact flicker)
	Pulsing: boolean,
}

local folder: Folder? = nil
local active: { [any]: Telegraph } = {}
local hazardId = 0
local started = false
local pools: { [string]: { BasePart } } = { Part = {}, WedgePart = {} }

-- ------------------------------------------------------------------ parts

local function newPart(className: string, color: Color3, material: Enum.Material): BasePart
	local pool = pools[className]
	local part: BasePart
	if pool and #pool > 0 then
		part = table.remove(pool) :: BasePart
		if part:IsA("Part") then
			(part :: Part).Shape = Enum.PartType.Block
		end
	else
		part = Instance.new(className) :: BasePart
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
	end
	part.Color = color
	part.Material = material
	part.Transparency = 1
	part.Size = Vector3.one * 0.05
	part.Parent = folder
	return part
end

-- Back to the pool, hidden where it lies (parenting churn is what costs; a transparent part costs nothing to draw).
local function freePart(part: BasePart)
	local pool = pools[part.ClassName]
	if pool and #pool < POOL_MAX and part.Parent == folder then
		part.Transparency = 1
		table.insert(pool, part)
	else
		part:Destroy()
	end
end

local function add(list: { Entry }, part: BasePart, alpha: number): BasePart
	table.insert(list, { Part = part, Alpha = alpha })
	return part
end

local function at(position: Vector3, layer: number): Vector3
	return Vector3.new(position.X, position.Y + layer, position.Z)
end

local function placeDisk(part: BasePart, center: Vector3, radius: number)
	local d = math.max(radius * 2, 0.05)
	part.Size = Vector3.new(THICK, d, d)
	part.CFrame = CFrame.new(center) * CFrame.Angles(0, 0, math.rad(90))
end

local function newDisk(list: { Entry }, color: Color3, material: Enum.Material, alpha: number): BasePart
	local part = newPart("Part", color, material) :: Part
	part.Shape = Enum.PartType.Cylinder
	return add(list, part, alpha)
end

-- A flat bar from a to b (both already at the right height), `width` across.
local function placeSegment(part: BasePart, a: Vector3, b: Vector3, width: number)
	local length = (b - a).Magnitude
	part.Size = Vector3.new(width, THICK, math.max(length, 0.05))
	if length < 1e-3 then
		part.CFrame = CFrame.new(a)
	else
		part.CFrame = CFrame.lookAt((a + b) / 2, b)
	end
end

-- Segments of a flat ring (parts cannot be hollow), as ToonFx.PlaceRing.
local function placeRing(parts: { BasePart }, center: Vector3, radius: number, thickness: number)
	local count = #parts
	local length = math.max(2 * math.pi * math.max(radius, 0.05) / count * 1.08, 0.05)
	for i, part in parts do
		local angle = i / count * math.pi * 2
		local point = center + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
		local tangent = Vector3.new(-math.sin(angle), 0, math.cos(angle))
		part.CFrame = CFrame.lookAt(point, point + tangent)
		part.Size = Vector3.new(math.max(thickness, 0.05), THICK, length)
	end
end

local function newRing(list: { Entry }, count: number, color: Color3, material: Enum.Material, alpha: number): { BasePart }
	local parts = {}
	for i = 1, count do
		parts[i] = add(list, newPart("Part", color, material), alpha)
	end
	return parts
end

-- A filled triangle on the floor from two wedges (the standard two-WedgePart triangle).
local function placeTriangle(w1: BasePart, w2: BasePart, a: Vector3, b: Vector3, c: Vector3)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local cross = ac:Cross(ab)
	if cross.Magnitude < 1e-6 or bc.Magnitude < 1e-4 then
		w1.Size = Vector3.one * 0.01
		w2.Size = Vector3.one * 0.01
		w1.CFrame = CFrame.new(a)
		w2.CFrame = CFrame.new(a)
		return
	end
	local right = cross.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.max(math.abs(ab:Dot(up)), 0.01)
	w1.Size = Vector3.new(THICK, height, math.max(math.abs(ab:Dot(back)), 0.01))
	w1.CFrame = CFrame.fromMatrix((a + b) / 2, right, up, back)
	w2.Size = Vector3.new(THICK, height, math.max(math.abs(ac:Dot(back)), 0.01))
	w2.CFrame = CFrame.fromMatrix((a + c) / 2, -right, up, -back)
end

local function palette(color: Color3)
	return {
		Base = color:Lerp(BLACK, 0.72),
		Fill = color,
		Ink = color:Lerp(BLACK, 0.8),
		Edge = color,
	}
end

-- ------------------------------------------------------------------ shapes
-- Each builder fills `t.Entries` (every part, with its full-visibility transparency) and `t.Fill` (the inner fill,
-- which flashes), and returns the per-frame Update(progress).

local function buildCircle(t: Telegraph, center: Vector3, radius: number)
	local pal = palette(t.Color)
	local base = newDisk(t.Entries, pal.Base, Enum.Material.SmoothPlastic, BASE_ALPHA)
	placeDisk(base, at(center, LAYER.Base), radius)
	local fill = newDisk(t.Entries, pal.Fill, Enum.Material.SmoothPlastic, FILL_ALPHA)
	table.insert(t.Fill, t.Entries[#t.Entries])
	local count = math.clamp(math.floor(radius * 2.2), 16, 44)
	local ink = newRing(t.Entries, count, pal.Ink, Enum.Material.SmoothPlastic, 0.05)
	local edge = newRing(t.Entries, count, pal.Edge, Enum.Material.Neon, 0)
	placeRing(ink, at(center, LAYER.Ink), radius, inkW)
	placeRing(edge, at(center, LAYER.Edge), radius, edgeW)
	return function(progress: number)
		placeDisk(fill, at(center, LAYER.Fill), radius * progress)
	end
end

local function buildRing(t: Telegraph, center: Vector3, outer: number, width: number)
	local pal = palette(t.Color)
	width = math.clamp(width, 0.3, outer)
	local inner = outer - width
	local count = math.clamp(math.floor(outer * 1.4), 18, 64)
	local base = newRing(t.Entries, count, pal.Base, Enum.Material.SmoothPlastic, BASE_ALPHA)
	placeRing(base, at(center, LAYER.Base), inner + width / 2, width)
	local fillFirst = #t.Entries + 1
	local fill = newRing(t.Entries, count, pal.Fill, Enum.Material.SmoothPlastic, FILL_ALPHA)
	for i = fillFirst, #t.Entries do
		table.insert(t.Fill, t.Entries[i])
	end
	local edges = { outer }
	if inner > 0.4 then
		table.insert(edges, inner)
	end
	for _, r in edges do
		local n = math.clamp(math.floor(r * 1.4), 14, 64)
		placeRing(newRing(t.Entries, n, pal.Ink, Enum.Material.SmoothPlastic, 0.05), at(center, LAYER.Ink), r, inkW)
		placeRing(newRing(t.Entries, n, pal.Edge, Enum.Material.Neon, 0), at(center, LAYER.Edge), r, edgeW)
	end
	return function(progress: number)
		-- the band fills from its inner edge out to the outer one (the direction the wave travels)
		local filled = width * progress
		placeRing(fill, at(center, LAYER.Fill), inner + filled / 2, filled)
	end
end

local function buildLine(t: Telegraph, start: Vector3, direction: Vector3, length: number, width: number)
	local pal = palette(t.Color)
	local lineEdge = edgeW -- captured: the fill's update runs every frame, after edgeW has moved on
	local frame = CFrame.lookAt(start, start + direction)
	local function point(x: number, z: number, layer: number): Vector3
		return at((frame * CFrame.new(x, 0, -z)).Position, layer)
	end
	local base = add(t.Entries, newPart("Part", pal.Base, Enum.Material.SmoothPlastic), BASE_ALPHA)
	placeSegment(base, point(0, 0, LAYER.Base), point(0, length, LAYER.Base), width)
	local fill = add(t.Entries, newPart("Part", pal.Fill, Enum.Material.SmoothPlastic), FILL_ALPHA)
	table.insert(t.Fill, t.Entries[#t.Entries])
	local half = width / 2
	local rails = {
		{ point(-half, 0, 0), point(-half, length, 0) },
		{ point(half, 0, 0), point(half, length, 0) },
		{ point(-half, length, 0), point(half, length, 0) }, -- the far end
	}
	for _, rail in rails do
		local a, b = rail[1], rail[2]
		local ink = add(t.Entries, newPart("Part", pal.Ink, Enum.Material.SmoothPlastic), 0.05)
		placeSegment(ink, at(a, LAYER.Ink), at(b, LAYER.Ink), inkW)
		local edge = add(t.Entries, newPart("Part", pal.Edge, Enum.Material.Neon), 0)
		placeSegment(edge, at(a, LAYER.Edge), at(b, LAYER.Edge), edgeW)
	end
	return function(progress: number)
		placeSegment(fill, point(0, 0, LAYER.Fill), point(0, math.max(length * progress, 0.05), LAYER.Fill), math.max(width - lineEdge, 0.1))
	end
end

local function buildCone(t: Telegraph, apex: Vector3, direction: Vector3, radius: number, angle: number)
	local pal = palette(t.Color)
	angle = math.clamp(angle, 5, 359)
	local slices = math.clamp(math.ceil(angle / 12), 4, 16)
	local half = math.rad(angle) / 2
	local heading = math.atan2(direction.X, -direction.Z) -- yaw of `direction` from -Z (screen-up)
	local function rim(i: number, r: number, layer: number): Vector3
		local a = heading - half + (2 * half) * i / slices
		return at(apex + Vector3.new(math.sin(a) * r, 0, -math.cos(a) * r), layer)
	end
	local baseWedges, fillWedges = {}, {}
	for i = 1, slices do
		baseWedges[i] = {
			add(t.Entries, newPart("WedgePart", pal.Base, Enum.Material.SmoothPlastic), BASE_ALPHA),
			add(t.Entries, newPart("WedgePart", pal.Base, Enum.Material.SmoothPlastic), BASE_ALPHA),
		}
	end
	for i = 1, slices do
		local pair = {
			add(t.Entries, newPart("WedgePart", pal.Fill, Enum.Material.SmoothPlastic), FILL_ALPHA),
			add(t.Entries, newPart("WedgePart", pal.Fill, Enum.Material.SmoothPlastic), FILL_ALPHA),
		}
		table.insert(t.Fill, t.Entries[#t.Entries - 1])
		table.insert(t.Fill, t.Entries[#t.Entries])
		fillWedges[i] = pair
	end
	local baseApex = at(apex, LAYER.Base)
	for i = 1, slices do
		placeTriangle(baseWedges[i][1], baseWedges[i][2], baseApex, rim(i - 1, radius, LAYER.Base), rim(i, radius, LAYER.Base))
	end
	-- edges: the two sides and the arc, ink under Neon
	local outline = {
		{ at(apex, 0), rim(0, radius, 0) },
		{ at(apex, 0), rim(slices, radius, 0) },
	}
	for i = 1, slices do
		table.insert(outline, { rim(i - 1, radius, 0), rim(i, radius, 0) })
	end
	for _, line in outline do
		local ink = add(t.Entries, newPart("Part", pal.Ink, Enum.Material.SmoothPlastic), 0.05)
		placeSegment(ink, at(line[1], LAYER.Ink), at(line[2], LAYER.Ink), inkW)
		local edge = add(t.Entries, newPart("Part", pal.Edge, Enum.Material.Neon), 0)
		placeSegment(edge, at(line[1], LAYER.Edge), at(line[2], LAYER.Edge), edgeW)
	end
	local fillApex = at(apex, LAYER.Fill)
	return function(progress: number)
		local r = math.max(radius * progress, 0.05)
		for i = 1, slices do
			placeTriangle(fillWedges[i][1], fillWedges[i][2], fillApex, rim(i - 1, r, LAYER.Fill), rim(i, r, LAYER.Fill))
		end
	end
end

-- ------------------------------------------------------------------ lifecycle

local function destroy(t: Telegraph)
	for _, entry in t.Entries do
		freePart(entry.Part)
	end
	table.clear(t.Entries)
end

-- crowdFade: how much the see-through parts (bases and fills, Alpha >= 0.4) keep when many telegraphs overlap.
local crowdFade = 1
local function setVisibility(t: Telegraph, visibility: number)
	for _, entry in t.Entries do
		local v = if entry.Alpha >= 0.4 then visibility * crowdFade else visibility
		entry.Part.Transparency = 1 - (1 - entry.Alpha) * v
	end
end

local function newTelegraph(color: Color3, startsAt: number, duration: number): Telegraph
	return {
		Entries = {},
		Fill = {},
		Update = nil,
		Pulse = nil,
		StartsAt = startsAt,
		Duration = math.max(duration, 0.05),
		Created = os.clock(),
		State = "Filling",
		StateAt = os.clock(),
		FadeTime = FADE_OUT,
		HoldUntil = nil,
		Color = color,
		Edges = {},
		Pulsing = false,
	}
end

-- Whether a telegraph at `position` is too far from the view to matter (world mobs elsewhere on the map).
local function culled(position: Vector3): boolean
	local camera = workspace.CurrentCamera
	if not camera then
		return false
	end
	local focus = camera.Focus.Position
	local dx, dz = position.X - focus.X, position.Z - focus.Z
	return dx * dx + dz * dz > CULL_RANGE * CULL_RANGE
end

local function onTelegraph(data)
	if type(data) ~= "table" then
		return
	end
	local id = data.Id
	if data.Cancel then
		local t = id ~= nil and active[id]
		if t and t.State ~= "Fading" then
			t.State = "Fading"
			t.StateAt = os.clock()
			t.FadeTime = CANCEL_FADE
		end
		return
	end
	local position = data.Position
	if typeof(position) ~= "Vector3" or id == nil or active[id] or culled(position) then
		return
	end
	local direction = data.Direction
	direction = if typeof(direction) == "Vector3" then Vector3.new(direction.X, 0, direction.Z) else Vector3.new(0, 0, -1)
	direction = if direction.Magnitude > 1e-3 then direction.Unit else Vector3.new(0, 0, -1)
	local color = DANGER[data.Danger] or DANGER.Mob
	local emphasis = EMPHASIS[data.Danger] or EMPHASIS.Mob
	local now = workspace:GetServerTimeNow()
	local startsAt = if type(data.At) == "number" then math.min(data.At, now) else now
	local t = newTelegraph(color, startsAt, tonumber(data.Duration) or 1)
	local shape = data.Shape
	edgeW, inkW = EDGE * emphasis.Width, INK * emphasis.Width
	local ok, update = pcall(function()
		if shape == "Circle" then
			return buildCircle(t, position, tonumber(data.Radius) or 3)
		elseif shape == "Ring" then
			return buildRing(t, position, tonumber(data.Radius) or 6, tonumber(data.Width) or 2)
		elseif shape == "Line" then
			return buildLine(t, position, direction, tonumber(data.Length) or 10, tonumber(data.Width) or 3)
		elseif shape == "Cone" then
			return buildCone(t, position, direction, tonumber(data.Radius) or 6, tonumber(data.Angle) or 90)
		end
		return nil
	end)
	edgeW, inkW = EDGE, INK
	if not ok or not update then
		if not ok then
			warn("[TelegraphController]", update)
		end
		destroy(t)
		return
	end
	t.Update = update
	for _, entry in t.Entries do
		local part = entry.Part
		if part.Material == Enum.Material.Neon then
			table.insert(t.Edges, part) -- the edges (fills are SmoothPlastic until they flash)
		elseif entry.Alpha == BASE_ALPHA then
			entry.Alpha -= emphasis.Base -- the dark base: more solid for elites and bosses
		end
	end
	update(0)
	setVisibility(t, 0)
	active[id] = t
end

-- The Molten elite's burning ground: a persistent hazard (not a wind-up), drawn full from the start.
local function onMoltenPool(data)
	local position = data.Position
	if typeof(position) ~= "Vector3" then
		return
	end
	local radius = tonumber(data.Radius) or 4
	local duration = tonumber(data.Duration) or 3
	local t = newTelegraph(MOLTEN, workspace:GetServerTimeNow(), 0.05)
	local base = newDisk(t.Entries, MOLTEN:Lerp(BLACK, 0.55), Enum.Material.SmoothPlastic, 0.3)
	placeDisk(base, at(position, LAYER.Base), radius)
	local core = newDisk(t.Entries, MOLTEN, Enum.Material.Neon, 0.35)
	placeDisk(core, at(position, LAYER.Fill), radius * 0.62)
	local coreEntry = t.Entries[#t.Entries]
	local count = math.clamp(math.floor(radius * 2.2), 14, 32)
	placeRing(newRing(t.Entries, count, MOLTEN:Lerp(BLACK, 0.8), Enum.Material.SmoothPlastic, 0.1), at(position, LAYER.Ink), radius, INK)
	placeRing(newRing(t.Entries, count, MOLTEN, Enum.Material.Neon, 0.1), at(position, LAYER.Edge), radius, EDGE)
	t.State = "Holding"
	t.HoldUntil = os.clock() + duration
	t.FadeTime = 0.4
	local phase = math.random() * math.pi * 2
	t.Pulse = function(clock: number)
		coreEntry.Alpha = 0.3 + 0.2 * math.sin(clock * 6 + phase)
	end
	setVisibility(t, 0)
	hazardId += 1
	active["Hazard" .. hazardId] = t
end

local function step()
	local clock = os.clock()
	local now = workspace:GetServerTimeNow()
	local live = 0
	for _, t in active do
		if t.State == "Filling" then
			live += 1
		end
	end
	crowdFade = if live <= CROWD_FROM then 1 else math.clamp(math.sqrt(CROWD_FROM / live) * 1.05, 0.55, 1)
	for id, t in active do
		local fadeIn = math.clamp((clock - t.Created) / FADE_IN, 0, 1)
		if t.State == "Filling" then
			local progress = math.clamp((now - t.StartsAt) / t.Duration, 0, 1)
			if t.Update then
				t.Update(progress)
			end
			setVisibility(t, fadeIn)
			if progress >= PULSE_FROM and progress < 1 then
				-- about to land: the edge flickers toward white
				t.Pulsing = true
				local edgeColor = t.Color:Lerp(WHITE, 0.25 + 0.3 * (0.5 + 0.5 * math.sin(clock * PULSE_RATE)))
				for _, part in t.Edges do
					part.Color = edgeColor
				end
			end
			if progress >= 1 then
				if t.Pulsing then
					for _, part in t.Edges do
						part.Color = t.Color
					end
				end
				-- the hit: the inner fill flashes hot, then everything fades
				t.State = "Flash"
				t.StateAt = clock
				for _, entry in t.Fill do
					entry.Part.Material = Enum.Material.Neon
					entry.Part.Color = t.Color:Lerp(WHITE, 0.35)
					entry.Alpha = 0.15
				end
				setVisibility(t, 1)
			end
		elseif t.State == "Holding" then
			if t.Pulse then
				t.Pulse(clock)
			end
			setVisibility(t, math.clamp((clock - t.Created) / 0.15, 0, 1))
			if clock >= (t.HoldUntil or 0) then
				t.State = "Fading"
				t.StateAt = clock
			end
		elseif t.State == "Flash" then
			if clock - t.StateAt >= FLASH then
				t.State = "Fading"
				t.StateAt = clock
			end
		elseif t.State == "Fading" then
			local alpha = math.clamp((clock - t.StateAt) / t.FadeTime, 0, 1)
			setVisibility(t, (1 - alpha) * fadeIn)
			if alpha >= 1 then
				destroy(t)
				active[id] = nil
			end
		end
	end
end

local function onEvent(kind: string, data)
	if kind == "Telegraph" then
		onTelegraph(data)
	elseif kind == "MobFx" and type(data) == "table" and data.Kind == "Affix" and data.Attack == "MoltenPool" then
		onMoltenPool(data)
	end
end

-- Listens for TrialEvent, waiting for the server to create it (TrialService / MobService do at start).
local function connect()
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local remote = remotes:FindFirstChild("TrialEvent")
	while not remote do
		remotes.ChildAdded:Wait()
		remote = remotes:FindFirstChild("TrialEvent")
	end
	(remote :: RemoteEvent).OnClientEvent:Connect(function(kind, data)
		local ok, err = pcall(onEvent, kind, data)
		if not ok then
			warn("[TelegraphController]", err)
		end
	end)
end

function TelegraphController.Start()
	if started then
		return
	end
	started = true
	local f = Instance.new("Folder")
	f.Name = "TrialTelegraphs"
	f.Parent = workspace
	folder = f
	RunService.Heartbeat:Connect(step)
	task.spawn(connect)
end

return TelegraphController
