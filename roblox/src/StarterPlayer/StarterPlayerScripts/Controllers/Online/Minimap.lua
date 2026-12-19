-- Pantheon Online (ONLINE.md "Overhaul: the Godforged", Map): the round corner minimap, top-right while InWorld.
--  * The zone's painted map (MapKit: Icons.Get("Map", zoneId), or the Frames fallback) cropped round you and turned
--    to match the world camera (screen-up = the camera's ground look direction, so it follows Config.Camera.WorldYaw),
--    in a gold ring with a north badge that rides the ring, the zone name and your zone coordinates under it.
--  * Nearby: world mobs from Workspace.Trials.Mobs with attribute World (red dots; bigger for Elite, biggest for the
--    zone boss), your loot (the LootDrop / LootGone events; rarity colours), other heroes, and waypoints / the gate /
--    the town / quest targets (QuestUi.GetMarkers) as icons, pinned to the rim when they are out of range.
--  * Click opens the world map (MapUi.Toggle); the mouse wheel over it zooms (Minimap range).
-- Cheap: one 10 Hz update (positions, rotation, dots from a reused pool); nothing runs outside the world.
-- API: Minimap.Start(), Minimap.SetVisible(boolean) (other screens may hide it, e.g. full-screen dialogs).

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local MapKit = require(script.Parent:WaitForChild("MapKit"))
local Regions = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Regions"))

local Minimap = {}

local player = Players.LocalPlayer
local GOLD = OnlineUi.Gold

local DIAMETER = 176
local RADIUS = DIAMETER / 2
local UPDATE = 0.1
local MIN_RANGE, MAX_RANGE = 60, 200 -- studs from the centre to the rim
local MAX_DOTS = 48
local RARITY_RANK = { Common = 1, Magic = 2, Rare = 3, Legendary = 4, Set = 5, Mythic = 6 }

local gui: ScreenGui
local root: Frame
local clip: CanvasGroup
local pivot: Frame
local content: Frame
local dotLayer: Frame
local rimLayer: Frame
local arrow: GuiObject
local north: Frame
local nameLabel: TextLabel
local coordLabel: TextLabel

local inWorld = false
local hiddenByCaller = false
local range = 110
local zoneId: string? = nil
local layout: any = nil
local mapZoom = 1 -- minimap px per image px
local dots: { Frame } = {}
local icons: { [string]: GuiObject } = {}
local loot: { [any]: { Position: Vector3, Color: Color3, Rank: number } } = {}
local lastQuest = 0
local questList: { any } = {}

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function rootPart(): BasePart?
	local character = player.Character
	local part = character and character:FindFirstChild("HumanoidRootPart")
	return if part and part:IsA("BasePart") then part else nil
end

-- The map turn (degrees, GUI Rotation) that puts the camera's ground look direction at screen-up.
local function mapRotation(): number
	local camera = workspace.CurrentCamera
	if not camera then
		return 0
	end
	local look = camera.CFrame.LookVector
	if math.abs(look.X) + math.abs(look.Z) < 1e-3 then
		return 0
	end
	return -90 - math.deg(math.atan2(look.Z, look.X))
end

local function rotate(v: Vector2, degrees: number): Vector2
	local r = math.rad(degrees)
	local c, s = math.cos(r), math.sin(r)
	return Vector2.new(v.X * c - v.Y * s, v.X * s + v.Y * c)
end

----------------------------------------------------------------------------------------------------
-- Zone image
----------------------------------------------------------------------------------------------------

local function setZone(id: string?)
	zoneId = id
	content:ClearAllChildren()
	for _, gui in icons do
		gui:Destroy()
	end
	icons = {}
	layout = if id then MapKit.Layout(id) else nil
	nameLabel.Text = if id then MapKit.ZoneName(id) else ""
	if not id or not layout then
		return
	end
	content.Size = UDim2.fromOffset(layout.Width, layout.Height)
	local image = MapKit.ImageId(id)
	if image then
		UiKit.Create("ImageLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = image,
			Parent = content,
		})
	else
		MapKit.DrawFallback(content, id, layout, 1)
	end
end

----------------------------------------------------------------------------------------------------
-- Markers
----------------------------------------------------------------------------------------------------

local function dot(index: number): Frame
	local d = dots[index]
	if not d then
		d = UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = Color3.fromRGB(230, 50, 40),
			ZIndex = 4,
			Parent = dotLayer,
		}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(Color3.fromRGB(40, 8, 6), 1) })
		dots[index] = d
	end
	return d
end

-- An icon marker by key, reused between updates.
local function iconMarker(key: string, kind: string, size: number): GuiObject
	local gui = icons[key]
	if not gui then
		gui = MapKit.Marker(kind, size, { ZIndex = 6 })
		gui.Parent = rimLayer
		icons[key] = gui
	end
	return gui
end

-- Places `gui` for a zone-local point; pinned to the rim (and shrunk) past the range when `pin`, else hidden.
local function place(gui: GuiObject, offset: Vector2, pin: boolean): boolean
	local px = offset * (RADIUS / range)
	local distance = px.Magnitude
	if distance > RADIUS - 4 then
		if not pin then
			gui.Visible = false
			return false
		end
		px = px.Unit * (RADIUS - 2)
	end
	gui.Visible = true
	gui.Position = UDim2.fromOffset(RADIUS + px.X, RADIUS + px.Y)
	return true
end

local function staticMarkers(): { any }
	local list = {}
	local data = zoneId and MapKit.ZoneData(zoneId)
	if type(data) ~= "table" then
		return list
	end
	local zone = OnlineClient.Get("Zone")
	local unlocked: { [string]: boolean } = {}
	if type(zone) == "table" and type(zone.Waypoints) == "table" then
		for _, wp in zone.Waypoints do
			if type(wp) == "table" and wp.Unlocked == true and wp.Id ~= nil then
				unlocked[tostring(wp.Id)] = true
			end
		end
	end
	for _, wp in data.Waypoints or {} do
		if typeof(wp.Position) == "Vector3" then
			table.insert(list, { Key = "wp:" .. tostring(wp.Id), Kind = if unlocked[wp.Id] then "Waypoint" else "WaypointLocked", Local = wp.Position, Size = 16, Pin = unlocked[wp.Id] == true })
		end
	end
	if type(data.Gate) == "table" and typeof(data.Gate.Position) == "Vector3" then
		table.insert(list, { Key = "gate", Kind = "Gate", Local = data.Gate.Position, Size = 18, Pin = false })
	end
	if type(data.Town) == "table" and typeof(data.Town.Center) == "Vector3" then
		table.insert(list, { Key = "town", Kind = "Town", Local = data.Town.Center, Size = 18, Pin = true })
	end
	if type(data.Boss) == "table" and typeof(data.Boss.Center) == "Vector3" then
		table.insert(list, { Key = "boss", Kind = "Boss", Local = data.Boss.Center, Size = 18, Pin = false })
	end
	return list
end

local function refreshQuests()
	questList = {}
	local quest = sibling("QuestUi")
	local ok, list = false, nil
	if quest and type(quest.GetMarkers) == "function" then
		ok, list = pcall(quest.GetMarkers)
	end
	list = if ok and type(list) == "table" then table.clone(list) else {}
	for _, m in MapKit.ExtraMarkers() do -- world events (WorldEventUi)
		table.insert(list, m)
	end
	for index, m in list do
		if type(m) == "table" and (m.ZoneId == nil or m.ZoneId == zoneId) then
			local l = if typeof(m.LocalPosition) == "Vector3" then m.LocalPosition
				elseif typeof(m.Position) == "Vector3" and zoneId then MapKit.ToLocal(zoneId, m.Position)
				else nil
			if l then
				local kind = if MapKit.MarkerStyles[m.Kind] then m.Kind else "Quest" -- QuestUi / WorldEventUi send MapKit kinds
				table.insert(questList, { Key = "quest:" .. index, Kind = kind, Local = l, Size = 18, Pin = true })
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Update
----------------------------------------------------------------------------------------------------

local function update()
	local current = MapKit.CurrentZoneId()
	if current ~= zoneId then
		setZone(current)
	end
	local part = rootPart()
	if not part or not zoneId or not layout then
		return
	end
	local here = MapKit.ToLocal(zoneId, part.Position)
	coordLabel.Text = string.format("%d, %d", math.floor(here.X + 0.5), math.floor(here.Z + 0.5))
	-- wave 4: the region you are in names the label (the zone's name in towns and the wilderness)
	local region = Regions.RegionAt(zoneId, here)
	nameLabel.Text = if region then region.Name else MapKit.ZoneName(zoneId)

	-- the image: you at the pivot's centre, the pivot turned with the camera
	local rotation = mapRotation()
	mapZoom = (RADIUS / range) / layout.Scale
	local p = MapKit.ToPixel(layout, here.X, here.Z)
	content.Size = UDim2.fromOffset(layout.Width * mapZoom, layout.Height * mapZoom)
	content.Position = UDim2.fromOffset(RADIUS - p.X * mapZoom, RADIUS - p.Y * mapZoom)
	pivot.Rotation = rotation
	local look = part.CFrame.LookVector
	arrow.Rotation = math.deg(math.atan2(look.X, -look.Z)) + rotation
	local n = rotate(Vector2.new(0, -1), rotation) * (RADIUS + 1)
	north.Position = UDim2.fromOffset(RADIUS + n.X, RADIUS + n.Y)

	local function offsetOf(localPos: Vector3): Vector2
		return rotate(Vector2.new(localPos.X - here.X, localPos.Z - here.Z), rotation)
	end

	-- mobs, loot, other heroes as dots
	local used = 0
	local trials = workspace:FindFirstChild("Trials")
	local mobs = trials and trials:FindFirstChild("Mobs")
	local reach = range * 1.05
	if mobs then
		for _, model in mobs:GetChildren() do
			if used >= MAX_DOTS then
				break
			end
			if model:IsA("Model") and model:GetAttribute("World") == true then
				local ok, pivotCf = pcall(model.GetPivot, model)
				if ok then
					local l = MapKit.ToLocal(zoneId, pivotCf.Position)
					local dx, dz = l.X - here.X, l.Z - here.Z
					if dx * dx + dz * dz <= reach * reach then
						used += 1
						local d = dot(used)
						local boss = model:GetAttribute("Boss") == true or model:GetAttribute("WorldBoss") ~= nil
						local elite = model:GetAttribute("Elite")
						local isElite = elite ~= nil and elite ~= false and elite ~= ""
						local size = if boss then 12 elseif isElite then 8 else 5
						d.Size = UDim2.fromOffset(size, size)
						d.BackgroundColor3 = if boss then Color3.fromRGB(200, 20, 30) elseif isElite then Color3.fromRGB(255, 120, 40) else Color3.fromRGB(230, 50, 40)
						local stroke = d:FindFirstChildOfClass("UIStroke")
						if stroke then
							stroke.Color = if boss then GOLD else Color3.fromRGB(40, 8, 6)
							stroke.Thickness = if boss then 2 else 1
						end
						d.ZIndex = if boss then 6 else 4
						d.Rotation = 0
						place(d, offsetOf(l), false)
					end
				end
			end
		end
	end
	for _, drop in loot do
		if used >= MAX_DOTS then
			break
		end
		local l = MapKit.ToLocal(zoneId, drop.Position)
		local dx, dz = l.X - here.X, l.Z - here.Z
		if dx * dx + dz * dz <= reach * reach then
			used += 1
			local d = dot(used)
			local size = if drop.Rank >= 4 then 7 else 5
			d.Size = UDim2.fromOffset(size, size)
			d.BackgroundColor3 = drop.Color
			d.ZIndex = 5
			local stroke = d:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Color = Color3.fromRGB(20, 16, 10)
				stroke.Thickness = 1
			end
			d.Rotation = 45
			place(d, offsetOf(l), false)
		end
	end
	local myParty = player:GetAttribute("PartyId") -- wave 3 (PartyService): party members get bigger green dots
	for _, other in Players:GetPlayers() do
		if used >= MAX_DOTS then
			break
		end
		if other ~= player and other:GetAttribute("InWorld") == true and other:GetAttribute("OnlineZone") == zoneId then
			local character = other.Character
			local oroot = character and character:FindFirstChild("HumanoidRootPart")
			if oroot and oroot:IsA("BasePart") then
				used += 1
				local d = dot(used)
				local partyMember = typeof(myParty) == "string" and myParty ~= "" and other:GetAttribute("PartyId") == myParty
				d.Size = if partyMember then UDim2.fromOffset(10, 10) else UDim2.fromOffset(7, 7)
				d.BackgroundColor3 = if partyMember then Color3.fromRGB(90, 230, 120) else MapKit.MarkerColor("Party")
				d.ZIndex = if partyMember then 7 else 5
				d.Rotation = 0
				local stroke = d:FindFirstChildOfClass("UIStroke")
				if stroke then
					stroke.Color = Color3.fromRGB(10, 30, 50)
					stroke.Thickness = 1
				end
				place(d, offsetOf(MapKit.ToLocal(zoneId, oroot.Position)), true)
			end
		end
	end
	for i = used + 1, #dots do
		dots[i].Visible = false
	end

	-- icons: waypoints, gate, town, boss, quests
	local now = os.clock()
	if now - lastQuest > 1 then
		lastQuest = now
		refreshQuests()
	end
	local seen: { [string]: boolean } = {}
	for _, list in { staticMarkers(), questList } do
		for _, m in list do
			seen[m.Key] = true
			local gui = iconMarker(m.Key, m.Kind, m.Size)
			if m.Kind ~= gui:GetAttribute("Kind") then
				gui:Destroy()
				icons[m.Key] = nil
				gui = iconMarker(m.Key, m.Kind, m.Size)
			end
			gui:SetAttribute("Kind", m.Kind)
			local discovered = m.Pin or MapKit.IsDiscovered(zoneId, m.Local.X, m.Local.Z)
			if discovered then
				place(gui, offsetOf(m.Local), m.Pin)
			else
				gui.Visible = false
			end
		end
	end
	for key, gui in icons do
		if not seen[key] then
			gui:Destroy()
			icons[key] = nil
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function build()
	gui = OnlineUi.Gui("OnlineMinimap", 6)
	gui.Enabled = false
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	root = UiKit.Create("Frame", {
		Name = "Minimap",
		AnchorPoint = Vector2.new(1, 0),
		-- under the MENU button; on touch screens left of WorldHud's touch buttons
		Position = if touch then UDim2.new(1, -84, 0, 60) else UDim2.new(1, -18, 0, 60),
		Size = UDim2.fromOffset(DIAMETER + 16, DIAMETER + 56),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	UiKit.AutoScale(root, 820)
	local ring = UiKit.Create("TextButton", {
		Name = "Ring",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(DIAMETER + 8, DIAMETER + 8),
		BackgroundColor3 = Color3.fromRGB(18, 14, 10),
		AutoButtonColor = false,
		Text = "",
		Parent = root,
	}, {
		UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }),
		UiKit.Stroke(GOLD, 3),
	})
	-- an outer hairline ring and four studs
	UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 10, 1, 10),
		BackgroundTransparency = 1,
		Parent = ring,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	for i = 0, 3 do
		local angle = math.rad(45 + i * 90)
		local r = (DIAMETER + 8) / 2 + 2
		UiKit.Create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, math.cos(angle) * r, 0.5, math.sin(angle) * r),
			Size = UDim2.fromOffset(7, 7),
			Rotation = 45,
			BackgroundColor3 = GOLD,
			ZIndex = 3,
			Parent = ring,
		}, { UiKit.Stroke(Color3.fromRGB(60, 40, 10), 1) })
	end
	clip = UiKit.Create("CanvasGroup", {
		Name = "Clip",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(DIAMETER, DIAMETER),
		BackgroundColor3 = Color3.fromRGB(60, 44, 28),
		Parent = ring,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	pivot = UiKit.Create("Frame", {
		Name = "Pivot",
		Size = UDim2.fromOffset(DIAMETER, DIAMETER),
		BackgroundTransparency = 1,
		Parent = clip,
	})
	content = UiKit.Create("Frame", {
		Name = "Map",
		BackgroundTransparency = 1,
		Parent = pivot,
	})
	dotLayer = UiKit.Create("Frame", {
		Name = "Dots",
		Size = UDim2.fromOffset(DIAMETER, DIAMETER),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = clip,
	})
	-- an inner shade so the map sinks into the ring
	UiKit.Create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 8,
		Parent = clip,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(Color3.fromRGB(20, 14, 8), 4) })
	-- markers pinned on the rim live outside the clip
	rimLayer = UiKit.Create("Frame", {
		Name = "Rim",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(DIAMETER, DIAMETER),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = ring,
	})
	arrow = MapKit.Arrow(20, { Name = "You", Position = UDim2.fromOffset(RADIUS, RADIUS), ZIndex = 9, Parent = rimLayer })
	north = UiKit.Create("Frame", {
		Name = "North",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(20, 20),
		BackgroundColor3 = Color3.fromRGB(26, 18, 10),
		ZIndex = 10,
		Parent = rimLayer,
	}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(GOLD, 1.5) })
	UiKit.Label({
		Size = UDim2.fromScale(1, 1),
		Text = "N",
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(255, 110, 90),
		ZIndex = 11,
		Parent = north,
	})
	nameLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, DIAMETER + 18),
		Size = UDim2.new(1, 20, 0, 18),
		Text = "",
		Font = MapKit.LabelFont,
		TextSize = 15,
		TextColor3 = GOLD,
		TextStrokeColor3 = Color3.fromRGB(6, 4, 2),
		TextStrokeTransparency = 0.25,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = root,
	})
	-- the display serif (the thin calligraphic face blurred into an outline at this size over a bright world)
	nameLabel.FontFace = OnlineUi.Display
	coordLabel = UiKit.Label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, DIAMETER + 36),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(200, 190, 170),
		TextStrokeTransparency = 0.5,
		Parent = root,
	})
	-- a small "M" key hint on the ring
	local hint = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, (DIAMETER + 8) / 2 * math.cos(math.rad(135)), 0.5, (DIAMETER + 8) / 2 * math.sin(math.rad(135))),
		Size = UDim2.fromOffset(20, 20),
		BackgroundColor3 = Color3.fromRGB(26, 18, 10),
		ZIndex = 10,
		Visible = not touch,
		Parent = ring,
	}, { UiKit.Corner(5), UiKit.Stroke(OnlineUi.GoldDeep, 1) })
	UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "M", Font = Enum.Font.GothamBlack, TextSize = 11, TextColor3 = GOLD, ZIndex = 11, Parent = hint })
	-- wave 3: the time of day + weather badge (Online/Weather draws it) on the ring, opposite the "M"
	local weather = sibling("Weather")
	if weather and type(weather.Badge) == "function" then
		pcall(weather.Badge, ring, UDim2.new(0.5, (DIAMETER + 8) / 2 * math.cos(math.rad(45)), 0.5, (DIAMETER + 8) / 2 * math.sin(math.rad(45))), 10)
	end

	ring.Activated:Connect(function()
		local mapUi = sibling("MapUi")
		if mapUi and type(mapUi.Toggle) == "function" then
			OnlineUi.Sound("ui_click")
			mapUi.Toggle(true)
		end
	end)
	ring.InputChanged:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			range = math.clamp(range * (if input.Position.Z > 0 then 1 / 1.2 else 1.2), MIN_RANGE, MAX_RANGE)
			update()
		end
	end)
end

local function refreshEnabled()
	gui.Enabled = inWorld and not hiddenByCaller
end

function Minimap.SetVisible(visible: boolean)
	hiddenByCaller = not visible
	if gui then
		refreshEnabled()
	end
end

function Minimap.Start()
	MapKit.Init()
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "InWorld" then
			inWorld = data == true
			if not inWorld then
				loot = {}
			end
			refreshEnabled()
		elseif kind == "Zone" then
			if type(data) == "table" and data.ZoneId ~= zoneId then
				setZone(data.ZoneId)
			end
		elseif kind == "LootDrop" then
			if type(data) == "table" and data.Id ~= nil and typeof(data.Position) == "Vector3" then
				local item = type(data.Item) == "table" and data.Item or nil
				local rarity = item and item.Rarity
				loot[data.Id] = {
					Position = data.Position,
					Color = if data.Kind == "Gold" then Color3.fromRGB(255, 214, 90) else OnlineUi.RarityColor(rarity),
					Rank = RARITY_RANK[rarity] or 1,
				}
			end
		elseif kind == "LootGone" then
			if type(data) == "table" and data.Id ~= nil then
				loot[data.Id] = nil
			end
		end
	end)
	inWorld = OnlineClient.InWorld()
	refreshEnabled()
	task.spawn(function()
		while true do
			task.wait(UPDATE)
			if gui.Enabled then
				local ok, err = pcall(update)
				if not ok then
					warn("[Online] Minimap update failed: " .. tostring(err))
					task.wait(2)
				end
			end
		end
	end)
end

return Minimap
