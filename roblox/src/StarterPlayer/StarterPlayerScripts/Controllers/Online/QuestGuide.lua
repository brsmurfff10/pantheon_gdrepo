-- Pantheon Online quest guidance (ONLINE.md wave 4, builder D: questlines and guidance). QuestUi starts it (Start is
-- idempotent, so a ClientMain line is optional); it starts QuestMarkers (the "!" / "?" over NPC heads).
--  * The guide target: the focused quest (QuestGuide.Focus, a tracker click, the newest accepted quest), else the
--    first tracked one; its focused objective, else its first unfinished objective with a place on the map (the
--    "Quests" Markers from QuestService: camps, explore spots, quest objects, NPCs, the boss, the gate); a ready quest
--    points at its turn-in NPC. Several places (camps): the nearest. In another zone: the exit toward that zone
--    (a breadth-first route over the zone modules' Exits), labelled "To <zone>".
--  * A subtle ring on the ground round the hero with a gold chevron pointing the way (along the walking path when
--    one is known), and an optional glowing breadcrumb trail of dots toward the target (PathfindingService round
--    the cliffs and walls, else a straight line), flowing forward, fading out with distance and near the target.
--    Both hide in conversations, out of the world and on arrival (the ring flashes once).
--  * Focus pings: a light pillar at the target for a few seconds and a "QuestFocus" marker on the map and minimap
--    (MapKit.SetExtraMarkers("QuestFocus", ...)).
--  * Quest objects (tag "QuestObject", QuestService Interact objectives): their prompts are enabled only for the
--    objects this hero still has to use, which also get a soft glow.
--  * New-player coach (ONLINE.md "First 15 minutes"): one tip at a time on the notice rail, each shown at its moment
--    (MOVE at once, TALK while Ithra waits, FIGHT at the first wraiths, NEW ABILITY when Q opens at level 2, RIDE
--    once the first mount is owned) and gone as soon as the player does it. Started for a new hero (level 3 or less,
--    "The Dark Beneath the Sand" not done) once the opening cutscene and any dialog are over, or by QuestUi after a
--    first-quest offer. Each tip names the current input's controls.
--   QuestGuide.Start()
--   QuestGuide.Focus(questId, objectiveIndex?)   QuestGuide.FocusedQuest() -> questId?
--   QuestGuide.Distance(questId) -> (studs?, otherZoneName?)   for the tracker
--   QuestGuide.SetTrail(on) / QuestGuide.TrailOn() -> boolean
--   QuestGuide.StartTips()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))

local QuestGuide = {}

local player = Players.LocalPlayer
local GOLD = Color3.fromRGB(255, 206, 84)
local PALE = Color3.fromRGB(255, 240, 190)
local RING_RADIUS = 4.2
local TRAIL_DOTS = 18
local TRAIL_SPACING = 4
local TRAIL_START = 5
local PATH_EVERY = 1.5
local PATH_MAX = 700 -- studs: farther targets get a straight trail
local OBJECT_TAG = "QuestObject"

local started = false
local focusQuest: string? = nil
local focusObjective: number? = nil
local trailOn = true
local fxFolder: Folder? = nil
local ring: BasePart? = nil
local ringStroke: UIStroke? = nil
local chevrons: { { BasePart } } = {}
local dots: { BasePart } = {}
local path: { Vector3 }? = nil
local pathFor: Vector3? = nil
local pathFrom: Vector3? = nil
local pathAt = -math.huge
local pathBusy = false
local arrivedFor: Vector3? = nil

local tipsShown = false

----------------------------------------------------------------------------------------------------
-- Lazy siblings
----------------------------------------------------------------------------------------------------

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local mapKit: any = nil
local function getMapKit(): any
	if mapKit == nil then
		mapKit = sibling("MapKit") or false
	end
	return mapKit or nil
end

local function questState(): any
	local quest = sibling("QuestUi")
	if quest and type(quest.Get) == "function" then
		local ok, state = pcall(quest.Get)
		if ok and type(state) == "table" then
			return state
		end
	end
	return nil
end

local function dialogOpen(): boolean
	local dialog = sibling("DialogUi")
	return dialog ~= nil and type(dialog.IsOpen) == "function" and dialog.IsOpen() == true
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and (character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart)
	return if root and root:IsA("BasePart") then root else nil
end

local function currentZone(): string?
	local attribute = player:GetAttribute("OnlineZone")
	if type(attribute) == "string" then
		return attribute
	end
	local kit = getMapKit()
	return kit and kit.CurrentZoneId() or nil
end

local function zoneName(zoneId: string): string
	local kit = getMapKit()
	if kit and type(kit.ZoneName) == "function" then
		local ok, name = pcall(kit.ZoneName, zoneId)
		if ok and type(name) == "string" then
			return name
		end
	end
	return zoneId
end

local function planar(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

----------------------------------------------------------------------------------------------------
-- Targets
----------------------------------------------------------------------------------------------------

local function activeQuests(): { any }
	local state = questState()
	return if state and type(state.Active) == "table" then state.Active else {}
end

local function findQuest(id: string?): any
	for _, quest in activeQuests() do
		if quest.Id == id then
			return quest
		end
	end
	return nil
end

-- The exit of `from` on the shortest route to `to` (zone modules' Exits), or nil.
local function routeExit(from: string, to: string): any
	local kit = getMapKit()
	if not kit then
		return nil
	end
	local seen = { [from] = true }
	local queue = { { Zone = from, First = nil } }
	local head = 1
	while head <= #queue do
		local node = queue[head]
		head += 1
		local data = kit.ZoneData(node.Zone)
		for _, exit in (data and type(data.Exits) == "table" and data.Exits or {}) do
			local next = exit.To
			if type(next) == "string" and not seen[next] then
				local first = node.First or exit
				if next == to then
					return first
				end
				seen[next] = true
				table.insert(queue, { Zone = next, First = first })
			end
		end
	end
	return nil
end

-- The markers of one quest worth walking to: the focused objective's, else the first unfinished objective's that
-- has any, else the turn-in.
local function questMarkers(quest: any, objective: number?): { any }
	local state = questState()
	local list = if state and type(state.Markers) == "table" then state.Markers else {}
	local mine = {}
	for _, m in list do
		if type(m) == "table" and m.QuestId == quest.Id and typeof(m.Position) == "Vector3" then
			table.insert(mine, m)
		end
	end
	if quest.Ready then
		return mine -- the TurnIn marker
	end
	if objective then
		local picked = {}
		for _, m in mine do
			if m.Objective == objective then
				table.insert(picked, m)
			end
		end
		if #picked > 0 then
			return picked
		end
	end
	local objectives = if type(quest.Objectives) == "table" then quest.Objectives else {}
	for i, o in objectives do
		if not o.Done then
			local picked = {}
			for _, m in mine do
				if m.Objective == i then
					table.insert(picked, m)
				end
			end
			if #picked > 0 then
				return picked
			end
		end
	end
	return mine
end

-- { Position (world), Final, Label, ZoneId, QuestId, Radius, Via? } or nil
local function resolve(quest: any, objective: number?): any
	if not quest then
		return nil
	end
	local markers = questMarkers(quest, objective)
	if #markers == 0 then
		return nil
	end
	local root = rootPart()
	local here = currentZone()
	local best, bestD = nil, math.huge
	for _, m in markers do
		if m.ZoneId == nil or m.ZoneId == here then
			local d = if root then planar(root.Position, m.Position) else 0
			if d < bestD then
				best, bestD = m, d
			end
		end
	end
	if best then
		return { Position = best.Position, Final = true, Label = best.Label, ZoneId = here, QuestId = quest.Id, Radius = tonumber(best.Radius) or 8 }
	end
	-- elsewhere: the exit toward its zone
	local other = markers[1]
	local kit = getMapKit()
	if here and type(other.ZoneId) == "string" and kit then
		local exit = routeExit(here, other.ZoneId)
		if exit and typeof(exit.Center) == "Vector3" then
			local origin = kit.Origin(here)
			return {
				Position = origin + Vector3.new(exit.Center.X, 0, exit.Center.Z),
				Final = false,
				Label = `To {exit.Name or zoneName(exit.To)}`,
				ZoneId = here,
				QuestId = quest.Id,
				Radius = 12,
				Via = other.ZoneId,
			}
		end
		return { Position = nil, Final = false, Label = `In {zoneName(other.ZoneId)}`, ZoneId = other.ZoneId, QuestId = quest.Id, Via = other.ZoneId }
	end
	return nil
end

local function guidedQuest(): any
	local quest = findQuest(focusQuest)
	if quest then
		return quest
	end
	focusQuest, focusObjective = nil, nil
	for _, q in activeQuests() do
		if q.Tracked then
			return q
		end
	end
	return nil
end

local function currentTarget(): any
	local quest = guidedQuest()
	if not quest then
		return nil
	end
	local objective = if quest.Id == focusQuest then focusObjective else nil
	if objective and type(quest.Objectives) == "table" and quest.Objectives[objective] and quest.Objectives[objective].Done then
		objective = nil
	end
	return resolve(quest, objective)
end

function QuestGuide.FocusedQuest(): string?
	local quest = guidedQuest()
	return quest and quest.Id or nil
end

function QuestGuide.Distance(questId: string): (number?, string?)
	local quest = findQuest(questId)
	local target = quest and resolve(quest, if questId == focusQuest then focusObjective else nil)
	if not target then
		return nil, nil
	end
	if not target.Final and target.Via then
		return nil, zoneName(target.Via)
	end
	local root = rootPart()
	if not root or not target.Position then
		return nil, nil
	end
	return planar(root.Position, target.Position), nil
end

----------------------------------------------------------------------------------------------------
-- World fx: the ring, its chevrons, the trail, the focus pillar
----------------------------------------------------------------------------------------------------

local function fxPart(name: string, size: Vector3, color: Color3, shape: Enum.PartType?): BasePart
	local part = Instance.new("Part")
	part.Name = name
	if shape then
		part.Shape = shape
	end
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.Neon
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Parent = fxFolder
	return part
end

local function buildFx()
	local folder = Instance.new("Folder")
	folder.Name = "QuestGuideFx"
	folder.Parent = workspace
	fxFolder = folder
	-- the ring: a flat invisible plate carrying a round stroke (orientation doesn't matter for a circle)
	local plate = fxPart("Ring", Vector3.new(RING_RADIUS * 2, 0.05, RING_RADIUS * 2), GOLD)
	plate.Material = Enum.Material.SmoothPlastic
	local surface = UiKit.Create("SurfaceGui", {
		Face = Enum.NormalId.Top,
		CanvasSize = Vector2.new(256, 256),
		LightInfluence = 0,
		Brightness = 1.4,
		AlwaysOnTop = false,
		Parent = plate,
	})
	local circle = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.94),
		BackgroundTransparency = 1,
		Parent = surface,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	ringStroke = UiKit.Create("UIStroke", { Color = GOLD, Thickness = 5, Transparency = 0.55, Parent = circle })
	ring = plate
	-- two chevrons, each two thin neon bars meeting at a point
	for i = 1, 2 do
		local left = fxPart("ChevronL" .. i, Vector3.new(0.22, 0.06, 1.5), GOLD)
		local right = fxPart("ChevronR" .. i, Vector3.new(0.22, 0.06, 1.5), GOLD)
		chevrons[i] = { left, right }
	end
	for i = 1, TRAIL_DOTS do
		local dot = fxPart("Dot" .. i, Vector3.new(0.08, 0.9, 0.9), PALE, Enum.PartType.Cylinder)
		dots[i] = dot
	end
end

local function hideFx()
	if ring then
		ring.Transparency = 1
		if ringStroke then
			ringStroke.Transparency = 1
		end
	end
	for _, pair in chevrons do
		pair[1].Transparency = 1
		pair[2].Transparency = 1
	end
	for _, dot in dots do
		dot.Transparency = 1
	end
end

local function floorUnder(root: BasePart): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: Instance, fxFolder :: Instance }
	params.IgnoreWater = false
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -14, 0), params)
	if hit then
		return hit.Position
	end
	return root.Position - Vector3.new(0, 3, 0)
end

-- Points every `spacing` studs along a polyline, from `start` studs in, at most `count`.
local function along(points: { Vector3 }, start: number, spacing: number, count: number): { { Position: Vector3, Distance: number } }
	local out = {}
	local travelled = 0
	local nextAt = start
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local seg = planar(a, b)
		while seg > 0 and nextAt <= travelled + seg and #out < count do
			local t = (nextAt - travelled) / seg
			table.insert(out, { Position = a:Lerp(b, t), Distance = nextAt })
			nextAt += spacing
		end
		travelled += seg
		if #out >= count then
			break
		end
	end
	return out
end

local function requestPath(from: Vector3, to: Vector3)
	if pathBusy then
		return
	end
	pathBusy = true
	pathAt = os.clock()
	task.spawn(function()
		local ok, result = pcall(function()
			local p = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = false, WaypointSpacing = 6 })
			p:ComputeAsync(from, to)
			if p.Status ~= Enum.PathStatus.Success then
				-- the target is often inside something solid (an NPC's body for Talk / turn-in): aim just short of it
				local back = Vector3.new(from.X - to.X, 0, from.Z - to.Z)
				if back.Magnitude < 8 then
					return nil
				end
				p:ComputeAsync(from, to + back.Unit * 5)
				if p.Status ~= Enum.PathStatus.Success then
					return nil
				end
			end
			local points = {}
			for _, w in p:GetWaypoints() do
				table.insert(points, w.Position)
			end
			return points
		end)
		path = if ok and type(result) == "table" and #result >= 2 then result else nil
		pathFor = to
		pathFrom = from
		pathBusy = false
	end)
end

local function placeChevron(pair: { BasePart }, tip: Vector3, dir: Vector3, transparency: number)
	local side = Vector3.new(-dir.Z, 0, dir.X)
	local arm = 0.65
	for k, part in pair do
		local s = if k == 1 then -1 else 1
		local back = tip - dir * arm + side * s * arm * 0.9
		local mid = (tip + back) / 2
		part.CFrame = CFrame.lookAt(mid, tip)
		part.Transparency = transparency
	end
end

-- the guided target is re-resolved a few times a second (marker filtering, zone routing and labels), not per frame
local TARGET_EVERY = 0.2
local cachedTarget: any = nil
local targetAt = -math.huge
local fxShown = true -- false once hideFx ran and nothing has been drawn since

local function step()
	local root = rootPart()
	local now = os.clock()
	local target = nil
	-- (bot pass 2026-12-19) no ring / trail / pillar while a cutscene plays (the opening scene showed the trail)
	local cutscene = sibling("Cutscene")
	local inScene = cutscene ~= nil and type(cutscene.IsPlaying) == "function" and cutscene.IsPlaying() == true
	if root and OnlineClient.InWorld() and not dialogOpen() and not inScene then
		if now - targetAt >= TARGET_EVERY then
			targetAt = now
			cachedTarget = currentTarget()
		end
		target = cachedTarget
	else
		targetAt = -math.huge -- resolve at once when the guide comes back
	end

	if not root or not target or not target.Position then
		if fxShown then
			fxShown = false
			hideFx()
		end
		return
	end
	fxShown = true
	local feet = floorUnder(root) + Vector3.new(0, 0.12, 0)
	local goal = Vector3.new(target.Position.X, feet.Y, target.Position.Z)
	local distance = planar(feet, goal)
	local arrive = math.max(tonumber(target.Radius) or 8, 6)

	-- the walking path, refreshed now and then (and at once for a new target)
	local newTarget = pathFor == nil or planar(pathFor, goal) > 2
	if trailOn and distance < PATH_MAX and (newTarget or (now - pathAt > PATH_EVERY and pathFrom and planar(pathFrom, feet) > 6)) then
		requestPath(feet + Vector3.new(0, 2, 0), goal + Vector3.new(0, 2, 0))
	end
	if newTarget and not pathBusy then
		path = nil
	end
	local points: { Vector3 } = { feet, goal }
	if path and pathFor and planar(pathFor, goal) <= 2 then
		-- from the hero onward: skip waypoints already behind
		points = { feet }
		local nearest, nearestD = 1, math.huge
		for i, p in path do
			local d = planar(p, feet)
			if d < nearestD then
				nearest, nearestD = i, d
			end
		end
		for i = nearest + 1, #path do
			table.insert(points, Vector3.new(path[i].X, feet.Y, path[i].Z))
		end
		if #points < 2 then
			points = { feet, goal }
		end
	end

	-- the ring and its chevrons
	if ring and ringStroke then
		ring.CFrame = CFrame.new(feet)
		ring.Transparency = 1
		local arrived = distance <= arrive
		if arrived and arrivedFor ~= goal then
			arrivedFor = goal
			ringStroke.Transparency = 0
			TweenService:Create(ringStroke, TweenInfo.new(0.8), { Transparency = 0.55 }):Play()
		elseif not arrived then
			ringStroke.Transparency = 0.55 + math.sin(now * 2) * 0.08
		end
		local aim = points[2] or goal
		for i = 3, #points do
			if planar(aim, feet) >= RING_RADIUS + 1 then
				break
			end
			aim = points[i]
		end
		local d = Vector3.new(aim.X - feet.X, 0, aim.Z - feet.Z)
		local dir = if d.Magnitude > 0.01 then d.Unit else Vector3.new(0, 0, -1)
		for i, pair in chevrons do
			if arrived then
				placeChevron(pair, feet, dir, 1)
			else
				local wave = (math.sin(now * 4 - i * 0.9) + 1) / 2
				local tip = feet + dir * (RING_RADIUS + 0.6 + (i - 1) * 0.9 + wave * 0.25)
				placeChevron(pair, tip, dir, 0.15 + (i - 1) * 0.3 + (1 - wave) * 0.2)
			end
		end
	end

	-- the breadcrumb trail
	if not trailOn or distance <= arrive then
		for _, dot in dots do
			dot.Transparency = 1
		end
		return
	end
	local flow = (now * 5) % TRAIL_SPACING
	local spots = along(points, TRAIL_START + flow, TRAIL_SPACING, TRAIL_DOTS)
	local reach = TRAIL_START + TRAIL_SPACING * TRAIL_DOTS
	for i, dot in dots do
		local spot = spots[i]
		if not spot or distance - spot.Distance < 4 then
			dot.Transparency = 1
			continue
		end
		local farFade = math.clamp((spot.Distance - TRAIL_START) / reach, 0, 1)
		local nearTarget = math.clamp((distance - spot.Distance) / 18, 0, 1)
		local fadeIn = math.clamp((spot.Distance - TRAIL_START) / TRAIL_SPACING, 0, 1)
		dot.Transparency = 1 - (0.75 * (1 - farFade) * nearTarget * fadeIn)
		dot.CFrame = CFrame.new(spot.Position + Vector3.new(0, 0.05, 0)) * CFrame.Angles(0, 0, math.rad(90))
	end
end

local function pingPillar(position: Vector3)
	if not fxFolder then
		return
	end
	local pillar = fxPart("FocusPillar", Vector3.new(60, 2.2, 2.2), PALE, Enum.PartType.Cylinder)
	pillar.CFrame = CFrame.new(position + Vector3.new(0, 30, 0)) * CFrame.Angles(0, 0, math.rad(90))
	pillar.Transparency = 0.35
	local light = Instance.new("PointLight")
	light.Color = GOLD
	light.Range = 18
	light.Brightness = 2
	light.Parent = pillar
	local tween = TweenService:Create(pillar, TweenInfo.new(3.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Transparency = 1, Size = Vector3.new(60, 0.4, 0.4) })
	tween.Completed:Connect(function()
		pillar:Destroy()
	end)
	tween:Play()
end

local focusToken = 0
local function pingMap(target: any)
	local kit = getMapKit()
	if not kit or type(kit.SetExtraMarkers) ~= "function" or not target or not target.Position then
		return
	end
	focusToken += 1
	local token = focusToken
	kit.SetExtraMarkers("QuestFocus", {
		{ ZoneId = target.ZoneId, Position = target.Position, Kind = "QuestFocus", Label = target.Label, Radius = 0 },
	})
	task.delay(8, function()
		if focusToken == token then
			kit.SetExtraMarkers("QuestFocus", nil)
		end
	end)
end

function QuestGuide.Focus(questId: string?, objective: number?)
	focusQuest = questId
	focusObjective = objective
	path, pathFor = nil, nil
	arrivedFor = nil
	local target = currentTarget()
	if target and target.Position then
		pingMap(target)
		pingPillar(target.Position)
		local root = rootPart()
		local text = tostring(target.Label or "Objective")
		if root and target.Final then
			text ..= `  ·  {math.floor(planar(root.Position, target.Position) + 0.5)} m`
		end
		local hud = sibling("WorldHud")
		if hud and type(hud.Toast) == "function" then
			pcall(hud.Toast, `Guiding to: {text}`, "Info")
		end
	elseif target and target.Via then
		local hud = sibling("WorldHud")
		if hud and type(hud.Toast) == "function" then
			pcall(hud.Toast, `That's in {zoneName(target.Via)}: travel there by waypoint (M).`, "Info")
		end
	end
end

function QuestGuide.SetTrail(on: boolean)
	trailOn = on == true
	if not trailOn then
		for _, dot in dots do
			dot.Transparency = 1
		end
	end
end

function QuestGuide.TrailOn(): boolean
	return trailOn
end

----------------------------------------------------------------------------------------------------
-- Quest objects: prompts only for what this hero still has to use
----------------------------------------------------------------------------------------------------

local function objectWanted(model: Instance): boolean
	local state = questState()
	if not state or not model:IsA("Model") then
		return false
	end
	local questId = model:GetAttribute("QuestId")
	local stepIndex = model:GetAttribute("Step")
	local objective = model:GetAttribute("Objective")
	local quest = findQuest(questId)
	if not quest or quest.Ready or quest.Step ~= stepIndex then
		return false
	end
	local o = type(quest.Objectives) == "table" and quest.Objectives[objective]
	if not o or o.Done then
		return false
	end
	-- the slot is still unused when QuestService still marks a spot there
	local pivot = model:GetPivot().Position
	for _, m in (if type(state.Markers) == "table" then state.Markers else {}) do
		if m.QuestId == questId and m.Objective == objective and m.Kind == "Interact" and typeof(m.Position) == "Vector3" and planar(m.Position, pivot) < 2 then
			return true
		end
	end
	return false
end

local function refreshObject(model: Instance)
	local wanted = objectWanted(model)
	for _, d in model:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			d.Enabled = wanted
		end
	end
	local glow = model:FindFirstChild("QuestGlow")
	if wanted and not glow then
		local primary = (model :: Model).PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
		if primary then
			local light = Instance.new("PointLight")
			light.Name = "QuestGlowLight"
			light.Color = GOLD
			light.Range = 10
			light.Brightness = 1.6
			light.Parent = primary
			local h = Instance.new("Highlight")
			h.Name = "QuestGlow"
			h.FillColor = GOLD
			h.FillTransparency = 0.75
			h.OutlineColor = PALE
			h.OutlineTransparency = 0.2
			h.DepthMode = Enum.HighlightDepthMode.Occluded
			h.Adornee = model
			h.Parent = model
		end
	elseif not wanted and glow then
		glow:Destroy()
		for _, d in model:GetDescendants() do
			if d.Name == "QuestGlowLight" then
				d:Destroy()
			end
		end
	end
end

local function refreshObjects()
	for _, model in CollectionService:GetTagged(OBJECT_TAG) do
		local ok, err = pcall(refreshObject, model)
		if not ok then
			warn(`[QuestGuide] {err}`)
			break
		end
	end
end

----------------------------------------------------------------------------------------------------
-- New-player tips
----------------------------------------------------------------------------------------------------

-- Each tip names the controls of the input the player is using right now (InputMode: keyboard, gamepad or touch)
-- and re-renders when they switch. One short line each: no walls of text.
-- First hour (ONLINE.md "First 15 minutes", 2026-12-18): a coach, not a slideshow. Each tip waits for its moment
-- (When), shows one line on the notice rail, and leaves the moment the player does the thing (Done) or after Timeout
-- seconds on screen; one tip at a time, each once per session, paused under dialogs and cutscenes. A hero counts as new
-- while it is level 3 or less and hasn't finished "The Dark Beneath the Sand" (m1_unlit) when the world first loads.
local InputMode = require(script.Parent:WaitForChild("InputMode"))
local Keybinds = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Keybinds"))

local coach = {
	moved = 0, -- studs walked since the MOVE tip appeared
	movedFrom = nil :: Vector3?,
	cast = false, -- a Q / E / R cast since the ABILITY tip appeared
	talked = false,
}

local function questsData(): any
	local data = OnlineClient.Get("Quests")
	return if type(data) == "table" then data else nil
end

local function questDone(id: string): boolean
	local data = questsData()
	return data ~= nil and type(data.Done) == "table" and table.find(data.Done, id) ~= nil
end

local function activeQuest(id: string): any
	local data = questsData()
	for _, quest in (if data and type(data.Active) == "table" then data.Active else {}) do
		if quest.Id == id then
			return quest
		end
	end
	return nil
end

local function heroLevel(): number
	local character = OnlineClient.Get("Character")
	return type(character) == "table" and tonumber(character.Level) or 1
end

local function ownsMount(): boolean
	local mounts = sibling("MountController")
	if mounts and type(mounts.State) == "function" then
		local ok, s = pcall(mounts.State)
		return ok and type(s) == "table" and type(s.Owned) == "table" and #s.Owned > 0
	end
	return false
end

local function abilityName(slot: string): string
	local character = player.Character
	local id = character and character:GetAttribute("Ability_" .. slot)
	if typeof(id) ~= "string" or id == "" then
		return ""
	end
	local ok, defs = pcall(function()
		return require(game:GetService("ReplicatedStorage").Shared.AbilityDefinitions)
	end)
	local def = ok and type(defs) == "table" and defs[id]
	return if type(def) == "table" and type(def.DisplayName) == "string" then def.DisplayName else ""
end

local TIPS = {
	{ Id = "Move", Title = "MOVE", Timeout = 18,
		Text = function(L)
			return if InputMode.Get() == "Keyboard"
				then "Walk with W A S D. Follow the gold arrow at your feet."
				else `Walk with {L("Move")}. Follow the gold arrow at your feet.`
		end,
		When = function()
			return true
		end,
		Done = function()
			return coach.moved >= 16
		end },
	{ Id = "Talk", Title = "TALK", Timeout = 22,
		Text = function(L)
			return `Walk up to Ithra and use {L("Interact")} to talk.`
		end,
		When = function()
			return activeQuest("m1_awaken") ~= nil
		end,
		Done = function()
			return coach.talked or questDone("m1_awaken")
		end },
	{ Id = "Fight", Title = "FIGHT", Timeout = 16,
		Text = function(L)
			return `Attack with {L("Attack")}. {L("Secondary")} is your heavier second attack.`
		end,
		When = function()
			local quest = activeQuest("m1_cold_sun")
			return quest ~= nil and quest.Step == 2
		end,
		Done = function()
			-- (only the kill step counts: step 1's brazier count must not mark this tip done before it is shown)
			if questDone("m1_cold_sun") then
				return true
			end
			local quest = activeQuest("m1_cold_sun")
			if quest == nil or quest.Step ~= 2 then
				return false
			end
			local objective = type(quest.Objectives) == "table" and quest.Objectives[1]
			return objective ~= nil and (tonumber(objective.Have) or 0) >= 2
		end },
	{ Id = "Ability", Title = "NEW ABILITY", Timeout = 16,
		Text = function(_L)
			local name = abilityName("Q")
			local what = if name ~= "" then `{name}` else "your new ability"
			local mode = InputMode.Get()
			if mode == "Keyboard" then
				return `Press {Keybinds.SlotLabel("Q")} to use {what}.`
			elseif mode == "Gamepad" then
				return `Press X to use {what}.`
			end
			return `Tap the new round button to use {what}.`
		end,
		When = function()
			return heroLevel() >= 2
		end,
		Done = function()
			return coach.cast
		end },
	{ Id = "Mount", Title = "RIDE", Timeout = 18,
		-- can't summon a mount in combat: wait it out (hidden, the clock paused) instead of timing out unseen
		Hold = function()
			return player:GetAttribute("InCombat") == true
		end,
		Text = function(L)
			return `Your Sand-Skiff is ready. Use {L("Mount")} to ride.`
		end,
		When = function()
			return ownsMount() and player:GetAttribute("Mounted") ~= true and not dialogOpen()
		end,
		Done = function()
			return player:GetAttribute("Mounted") == true
		end },
}

local tipsDone: { [string]: boolean } = {}

function QuestGuide.StartTips()
	if tipsShown then
		return
	end
	tipsShown = true
	-- the card lives on the notice rail (left edge, OnlineUi.Rail): never over the screen centre
	local card = OnlineUi.Window({
		Name = "Tip",
		LayoutOrder = 1,
		Size = UDim2.fromOffset(380, 76),
		Visible = false,
		Parent = OnlineUi.Rail(),
	})
	local title = UiKit.Label({
		Position = UDim2.fromOffset(18, 11),
		Size = UDim2.new(1, -60, 0, 18),
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	local body = UiKit.Label({
		Position = UDim2.fromOffset(18, 32),
		Size = UDim2.new(1, -60, 1, -40), -- clear of the close button
		TextWrapped = true,
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = UiKit.Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = card,
	})
	local current: any = nil
	local shownFor = 0
	local rest = 0 -- s between tips
	local function hide(done: boolean)
		if current then
			tipsDone[current.Id] = true
			if done then
				title.Text = "✔  " .. current.Title
				pcall(OnlineUi.Sound, "ui_click")
				local mine = current
				task.delay(0.9, function()
					if current == nil or current == mine then
						card.Visible = false
					end
				end)
			else
				card.Visible = false
			end
		end
		current = nil
		rest = 1.5
	end
	OnlineUi.CloseButton(card, function()
		hide(false)
	end)
	InputMode.Changed:Connect(function()
		if current then
			body.Text = current.Text(InputMode.Label)
		end
	end)
	-- what the player did (the tips' Done checks read these)
	local controller = script.Parent.Parent:FindFirstChild("AbilityController")
	if controller then
		local ok, abilityController = pcall(require, controller)
		if ok and type(abilityController) == "table" and abilityController.CastCommitted then
			abilityController.CastCommitted:Connect(function(slot)
				if slot == "Q" or slot == "E" or slot == "R" then
					coach.cast = true
				end
			end)
		end
	end
	task.spawn(function()
		local step = 0.25
		while true do
			task.wait(step)
			local cutscene = sibling("Cutscene")
			local busy = not OnlineClient.InWorld()
				or (cutscene and type(cutscene.IsPlaying) == "function" and cutscene.IsPlaying())
			local talking = dialogOpen()
			if talking then
				coach.talked = true
			end
			local root = rootPart()
			if root then
				if coach.movedFrom then
					coach.moved += (Vector3.new(root.Position.X, 0, root.Position.Z) - Vector3.new(coach.movedFrom.X, 0, coach.movedFrom.Z)).Magnitude
				end
				coach.movedFrom = root.Position
			end
			if current then
				local okHold, held = pcall(function()
					return current.Hold ~= nil and current.Hold() == true
				end)
				held = okHold and held
				card.Visible = not (busy or talking or held)
				local ok, done = pcall(current.Done)
				if ok and done then
					hide(true)
				elseif not (busy or talking or held) then
					shownFor += step
					if shownFor >= (current.Timeout or 15) then
						hide(false)
					end
				end
			elseif not (busy or talking) then
				rest -= step
				if rest <= 0 then
					local finished = true
					for _, tip in TIPS do
						if tipsDone[tip.Id] then
							continue
						end
						finished = false
						local okDone, done = pcall(tip.Done)
						if okDone and done then
							tipsDone[tip.Id] = true -- already did it: never tell them
						else
							local okWhen, when = pcall(tip.When)
							if okWhen and when then
								current = tip
								shownFor = 0
								if tip.Id == "Move" then
									coach.moved = 0
								elseif tip.Id == "Ability" then
									coach.cast = false
								end
								title.Text = tip.Title
								body.Text = tip.Text(InputMode.Label)
								card.Visible = true
								OnlineUi.Ornament.Pop(card)
								break
							end
						end
					end
					if finished then
						card:Destroy()
						return
					end
				end
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------------------------------

function QuestGuide.Start()
	if started then
		return
	end
	started = true
	buildFx()
	local markers = sibling("QuestMarkers")
	if markers and type(markers.Start) == "function" then
		local ok, err = pcall(markers.Start)
		if not ok then
			warn(`[QuestGuide] QuestMarkers.Start failed: {err}`)
		end
	end
	RunService.RenderStepped:Connect(function()
		local ok, err = pcall(step)
		if not ok then
			warn(`[QuestGuide] {err}`)
			hideFx()
		end
	end)
	OnlineClient.Changed:Connect(function(kind)
		if kind == "Quests" then
			task.defer(refreshObjects)
		elseif kind == "InWorld" then
			path, pathFor = nil, nil
		end
	end)
	CollectionService:GetInstanceAddedSignal(OBJECT_TAG):Connect(function(model)
		task.defer(function()
			pcall(refreshObject, model)
		end)
	end)
	task.defer(refreshObjects)
	-- new-hero tips (see the header): checked once a second until shown or the hero is no longer new
	task.spawn(function()
		local calm = 0
		while not tipsShown do
			task.wait(1)
			local character = OnlineClient.Get("Character")
			local quests = OnlineClient.Get("Quests")
			local level = type(character) == "table" and tonumber(character.Level) or nil
			local doneList = if type(quests) == "table" and type(quests.Done) == "table" then quests.Done else nil
			if level and doneList and (level > 3 or table.find(doneList, "m1_unlit")) then
				break -- not a new hero: the coach is for the first hour only
			end
			local cutscene = sibling("Cutscene")
			local dialog = sibling("DialogUi")
			local busy = not OnlineClient.InWorld() or level == nil
				or (cutscene and type(cutscene.IsPlaying) == "function" and cutscene.IsPlaying())
				or (dialog and type(dialog.IsOpen) == "function" and dialog.IsOpen())
			calm = if busy then 0 else calm + 1
			if calm >= 2 then
				QuestGuide.StartTips()
			end
		end
	end)
end

return QuestGuide
