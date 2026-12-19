-- Pantheon Online (ONLINE.md "Overhaul: the Godforged", Map): the world map screen. M while InWorld (WorldHud's M
-- binding and its touch MAP button call MapUi.Toggle; the Minimap opens it on click).
--  * The zone's painted parchment map (Icons.Get("Map", zoneId), rendered by roblox/tools/map/paint_map.py; a
--    stylised Frames map from the zone data until it is uploaded), with the zone name written into its cartouche.
--  * Pan (drag), zoom (wheel at the cursor, pinch, the +/- buttons), "centre on me".
--  * Markers (MapKit.Marker: IconKit-style painted "Marker" icons with a glyph-badge fallback) and crisp labels:
--    the town, waypoints (unlocked: click -> "Travel to X?" -> OnlineAction UseWaypoint(id)), camps (name + level
--    range, coloured by your level), the zone boss (name + Alive / a respawn countdown when the "Zone" event's Boss
--    carries RespawnIn or RespawnAt), the dungeon gate, NPCs (Shared/Online/Npcs: Oracle, merchants, stash), quest
--    markers (Controllers/Online/QuestUi.GetMarkers() when present: { { ZoneId?, Position = Vector3 (world) |
--    LocalPosition = Vector3 (zone-local), Label?, Kind = "Quest" | "QuestTurnIn"?, Radius? } }), you (an arrow that
--    turns with your facing) and the other heroes in the zone.
--  * Legend (click a row to hide / show that kind), waypoint list, zone tabs (Shared/Online/Zones/Index: zones you
--    have discovered can be viewed), fog of war over undiscovered cells (the "Discovery" event via MapKit).
-- API: MapUi.Start(), MapUi.Toggle(open?: boolean, zoneId?: string), MapUi.IsOpen() -> boolean

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")

local UiKit = require(script.Parent.Parent.Parent:WaitForChild("Ui"):WaitForChild("UiKit"))
local OnlineUi = require(script.Parent:WaitForChild("OnlineUi"))
local OnlineClient = require(script.Parent:WaitForChild("OnlineClient"))
local MapKit = require(script.Parent:WaitForChild("MapKit"))

local MapUi = {}

local player = Players.LocalPlayer
local Theme = UiKit.Theme
local GOLD = OnlineUi.Gold
local INK = MapKit.Ink
local PAPER = Color3.fromRGB(242, 228, 192)

local WINDOW = Vector2.new(1440, 900) -- wave 5: a bigger map window (user: "make the world map a lot bigger")
local HEADER = 64
local SIDEBAR = 286
local PAD = 18
local FOOTER = 26
local VIEW = Vector2.new(WINDOW.X - SIDEBAR - PAD * 3, WINDOW.Y - HEADER - PAD - FOOTER)
local MAX_ZOOM = 3.4
local CLOSE_ACTION = "OnlineMapClose"
local LABEL_FONT = MapKit.LabelFont

local LEGEND = {
	{ "Waypoint", "Waypoint", "Waypoint" },
	{ "Waypoint", "WaypointLocked", "Undiscovered waypoint" },
	{ "Camp", "Camp", "Monster camp" },
	{ "Boss", "Boss", "Zone boss" },
	{ "Gate", "Gate", "Dungeon gate" },
	{ "Town", "Town", "Town" },
	{ "Services", "Oracle", "Oracle" },
	{ "Services", "Vendor", "Merchant" },
	{ "Services", "Stash", "Stash" },
	{ "Quest", "Quest", "Quest" },
	{ "Party", "Party", "Other heroes" },
	{ "Player", "Player", "You" },
}

local NPC_KINDS = { Oracle = "Oracle", Merchant = "Vendor", Stash = "Stash", Quest = "Npc", Bounty = "Quest" }

local gui: ScreenGui
local backdrop: Frame
local window: Frame
local uiScale: UIScale
local viewport: Frame
local canvas: Frame
local imageLayer: Frame
local fogLayer: Frame
local markerLayer: Frame
local cartoucheLabel: TextLabel
local tabsBar: Frame
local zoneTitle: TextLabel
local zoneSub: TextLabel
local discoveredLabel: TextLabel
local legendList: Frame
local waypointList: ScrollingFrame
local tooltip: Frame
local tooltipTitle: TextLabel
local tooltipBody: TextLabel
local confirm: Frame
local confirmText: TextLabel
local confirmGo: TextButton
local playerArrow: GuiObject
local bossStatus: TextLabel? = nil

local open = false
local viewZone: string? = nil
local layout: any = nil
local zoom = 1
local pan = Vector2.zero
local hidden: { [string]: boolean } = {}
local legendRows: { [string]: { GuiObject } } = {}
local markers: { { Category: string, Gui: GuiObject, Label: GuiObject?, Local: Vector2 } } = {}
local others: { [Player]: GuiObject } = {}
local questGuis: { GuiObject } = {}
local pendingTravel: any = nil
local bossInfo: any = nil
local dragging: InputObject? = nil
local dragStart = Vector2.zero
local panStart = Vector2.zero
local dragMoved = false
local lastQuestRefresh = 0
local closeBound = false
local builtFor: string? = nil

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function v3(value: any): Vector3?
	return if typeof(value) == "Vector3" then value else nil
end

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok and type(result) == "table" then result else nil
end

local function sharedOnline(name: string): any
	local ok, result = pcall(OnlineUi.SharedModule, name)
	return if ok then result else nil
end

local function levelOf(): number
	local level = tonumber(player:GetAttribute("OnlineLevel"))
	if level then
		return level
	end
	local character = OnlineClient.Get("Character")
	return type(character) == "table" and tonumber(character.Level) or 1
end

local function clock(seconds: number): string
	seconds = math.max(math.floor(seconds + 0.5), 0)
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function rootPart(): BasePart?
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- Region discs and level text by con (Shared/Online/Leveling.Con), in inks that read on the parchment.
local REGION_INK = {
	Grey = Color3.fromRGB(122, 114, 102),
	Green = Color3.fromRGB(46, 120, 40),
	Yellow = Color3.fromRGB(150, 108, 0),
	Orange = Color3.fromRGB(190, 92, 10),
	Red = Color3.fromRGB(184, 32, 22),
	Skull = Color3.fromRGB(130, 0, 0),
}

-- Camp level range colour against your level: grey (trivial), gold (right for you), orange, red (dangerous).
local function levelColor(minLevel: number, maxLevel: number): Color3
	local level = levelOf()
	if maxLevel < level - 2 then
		return Color3.fromRGB(150, 140, 126)
	elseif minLevel > level + 3 then
		return Color3.fromRGB(196, 40, 30)
	elseif minLevel > level + 1 then
		return Color3.fromRGB(200, 104, 24)
	end
	return Color3.fromRGB(120, 84, 16)
end

----------------------------------------------------------------------------------------------------
-- Pan and zoom
----------------------------------------------------------------------------------------------------

local function fitZoom(): number
	if not layout then
		return 1
	end
	return math.min(VIEW.X / layout.Width, VIEW.Y / layout.Height)
end

local function applyView()
	if not layout then
		return
	end
	zoom = math.clamp(zoom, fitZoom(), MAX_ZOOM)
	local size = Vector2.new(layout.Width * zoom, layout.Height * zoom)
	local x, y = pan.X, pan.Y
	if size.X <= VIEW.X then
		x = (VIEW.X - size.X) / 2
	else
		x = math.clamp(x, VIEW.X - size.X, 0)
	end
	if size.Y <= VIEW.Y then
		y = (VIEW.Y - size.Y) / 2
	else
		y = math.clamp(y, VIEW.Y - size.Y, 0)
	end
	pan = Vector2.new(x, y)
	canvas.Size = UDim2.fromOffset(size.X, size.Y)
	canvas.Position = UDim2.fromOffset(x, y)
end

local function scaleNow(): number
	return if uiScale and uiScale.Scale > 0 then uiScale.Scale else 1
end

-- Zoom to `newZoom` keeping the viewport point `at` (unscaled px inside the viewport) fixed.
local function zoomAt(newZoom: number, at: Vector2?)
	if not layout then
		return
	end
	local anchor = at or VIEW / 2
	local imagePoint = (anchor - pan) / zoom
	zoom = math.clamp(newZoom, fitZoom(), MAX_ZOOM)
	pan = anchor - imagePoint * zoom
	applyView()
end

local function mouseInViewport(): Vector2
	local mouse = UserInputService:GetMouseLocation()
	return (mouse - viewport.AbsolutePosition) / scaleNow()
end

-- Centre the view on a zone-local point.
local function centreOn(x: number, z: number, newZoom: number?)
	if not layout then
		return
	end
	zoom = math.clamp(newZoom or zoom, fitZoom(), MAX_ZOOM)
	local p = MapKit.ToPixel(layout, x, z)
	pan = VIEW / 2 - p * zoom
	applyView()
end

local function localPlayerPoint(): Vector3?
	local root = rootPart()
	if not root or not viewZone or viewZone ~= MapKit.CurrentZoneId() then
		return nil
	end
	return MapKit.ToLocal(viewZone, root.Position)
end

----------------------------------------------------------------------------------------------------
-- Tooltip and travel confirm
----------------------------------------------------------------------------------------------------

local function showTooltip(target: GuiObject, title: string, body: string?)
	tooltipTitle.Text = title
	tooltipBody.Text = body or ""
	tooltipBody.Visible = body ~= nil and body ~= ""
	tooltip.Visible = true
	local abs = target.AbsolutePosition + target.AbsoluteSize / 2 - window.AbsolutePosition
	local p = abs / scaleNow()
	tooltip.Position = UDim2.fromOffset(math.clamp(p.X + 18, 10, WINDOW.X - 280), math.clamp(p.Y - 10, 10, WINDOW.Y - 90))
end

local function hideTooltip()
	tooltip.Visible = false
end

local function closeConfirm()
	pendingTravel = nil
	confirm.Visible = false
end

local function askTravel(waypoint: any)
	pendingTravel = waypoint
	confirmText.Text = string.format("Travel to <font color=\"#F0C45C\">%s</font>?", OnlineUi.EscapeRich(tostring(waypoint.Name or waypoint.Id)))
	confirm.Visible = true
	OnlineUi.Sound("ui_click")
end

----------------------------------------------------------------------------------------------------
-- Markers
----------------------------------------------------------------------------------------------------

local function clearMarkers()
	for _, child in markerLayer:GetChildren() do
		if child ~= playerArrow then
			child:Destroy()
		end
	end
	markers = {}
	others = {}
	questGuis = {}
	bossStatus = nil
end

local function makeLabel(text: string, size: number, color: Color3, parentMarker: GuiObject, below: boolean, zIndex: number): TextLabel
	local label = UiKit.Label({
		Name = "Label",
		AnchorPoint = Vector2.new(0.5, if below then 0 else 1),
		Position = UDim2.new(0.5, 0, if below then 1 else 0, if below then 1 else -1),
		Size = UDim2.fromOffset(0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		Text = text,
		RichText = true,
		Font = LABEL_FONT,
		TextSize = size,
		TextColor3 = color,
		TextStrokeColor3 = PAPER,
		TextStrokeTransparency = 0.15,
		ZIndex = zIndex,
		Parent = parentMarker,
	})
	-- the calligraphic face only where it is big enough to read; small marker names use the display serif
	if size < 18 then
		label.FontFace = OnlineUi.Display
	end
	return label
end

-- Label collision: bigger labels win, a smaller one that overlaps a kept one hides (its marker's hover tooltip still
-- names it). Runs a few times a second while the map is open (pan, zoom and rebuilt markers all move labels).
local function declutter()
	if not canvas then
		return
	end
	local labels = {}
	local markers: { GuiObject } = {}
	for _, d in canvas:GetDescendants() do
		if d:IsA("TextLabel") and d.Name == "Label" and d.Text ~= "" then
			local marker = d.Parent
			if marker and marker:IsA("GuiObject") and marker.Visible then
				table.insert(labels, d)
				table.insert(markers, marker)
			end
		end
	end
	table.sort(labels, function(a, b)
		if a.TextSize ~= b.TextSize then
			return a.TextSize > b.TextSize
		end
		return a.ZIndex > b.ZIndex
	end)
	local kept: { { Vector2 } } = {}
	local named: { [string]: boolean } = {}
	for _, label in labels do
		local at, size = label.AbsolutePosition, label.AbsoluteSize
		-- one name once (a town and its waypoint both say "Helios' Rest"): the bigger plaque keeps it
		local clash = named[label.Text] == true
		named[label.Text] = true
		-- nor over another marker's pin (the label would print across it); town and zone plaques always show
		for _, marker in markers do
			if not clash and label.TextSize < 18 and marker ~= label.Parent then
				local mp, ms = marker.AbsolutePosition, marker.AbsoluteSize
				if at.X < mp.X + ms.X and at.X + size.X > mp.X and at.Y < mp.Y + ms.Y and at.Y + size.Y > mp.Y then
					clash = true
				end
			end
		end
		for _, rect in kept do
			if at.X < rect[2].X and at.X + size.X > rect[1].X and at.Y < rect[2].Y and at.Y + size.Y > rect[1].Y then
				clash = true
				break
			end
		end
		label.Visible = not clash
		if not clash then
			table.insert(kept, { at, at + size })
		end
	end
end

-- A marker at zone-local (x, z): an icon button with an optional label; `tip` = { Title, Body } for hover.
local function addMarker(category: string, kind: string, x: number, z: number, size: number, opts: any): GuiObject?
	if not layout then
		return nil
	end
	opts = opts or {}
	local p = MapKit.ToScale(layout, x, z)
	local holder = UiKit.Create("TextButton", {
		Name = category,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(p.X, p.Y),
		Size = UDim2.fromOffset(size, size),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		ZIndex = opts.ZIndex or 6,
		Parent = markerLayer,
	})
	local icon = MapKit.Marker(kind, size, { Position = UDim2.fromScale(0.5, 0.5), ZIndex = (opts.ZIndex or 6) })
	icon.Parent = holder
	local label: TextLabel? = nil
	if opts.Label then
		label = makeLabel(opts.Label, opts.LabelSize or 15, opts.LabelColor or INK, holder, opts.Above ~= true, (opts.ZIndex or 6) + 1)
	end
	if opts.Tip then
		holder.MouseEnter:Connect(function()
			local tip = if type(opts.Tip) == "function" then opts.Tip() else opts.Tip
			showTooltip(holder, tip[1], tip[2])
			TweenService:Create(icon, OnlineUi.FAST, { Size = UDim2.fromOffset(size * 1.2, size * 1.2) }):Play()
		end)
		holder.MouseLeave:Connect(function()
			hideTooltip()
			TweenService:Create(icon, OnlineUi.FAST, { Size = UDim2.fromOffset(size, size) }):Play()
		end)
	end
	if opts.OnClick then
		holder.Activated:Connect(opts.OnClick)
	end
	table.insert(markers, { Category = category, Gui = holder, Label = label, Local = Vector2.new(x, z) })
	holder.Visible = not hidden[category] and (opts.IgnoreFog or MapKit.IsDiscovered(viewZone :: string, x, z))
	return holder
end

local function refreshVisibility()
	for _, marker in markers do
		local fogged = viewZone and not MapKit.IsDiscovered(viewZone, marker.Local.X, marker.Local.Y)
		marker.Gui.Visible = not hidden[marker.Category] and not (fogged and marker.Category ~= "Town" and marker.Category ~= "Quest")
	end
	playerArrow.Visible = not hidden.Player and localPlayerPoint() ~= nil
	for _, gui in others do
		gui.Visible = gui.Visible and not hidden.Party
	end
end

-- The waypoints of `zoneId` with their unlocked state: { Id, Name, X, Z, Unlocked, Current }.
local function waypointsOf(zoneId: string): { any }
	local data = MapKit.ZoneData(zoneId)
	local zone = OnlineClient.Get("Zone")
	local status: { [string]: any } = {}
	if type(zone) == "table" and type(zone.Waypoints) == "table" then
		for _, wp in zone.Waypoints do
			if type(wp) == "table" and wp.Id ~= nil then
				local wpZone = wp.ZoneId or zone.ZoneId
				if wpZone == zoneId then
					status[tostring(wp.Id)] = wp
				end
			end
		end
	end
	local list = {}
	local seen = {}
	for _, wp in (data and data.Waypoints) or {} do
		local p = v3(wp.Position)
		if p then
			local live = status[wp.Id]
			seen[wp.Id] = true
			table.insert(list, {
				Id = wp.Id,
				Name = (live and live.Name) or wp.Name or wp.Id,
				X = p.X,
				Z = p.Z,
				Unlocked = live ~= nil and live.Unlocked == true,
				Town = wp.Town == true,
				Current = type(zone) == "table" and zone.CurrentWaypoint == wp.Id,
			})
		end
	end
	-- live waypoints the zone module doesn't list (positions are world space)
	for id, wp in status do
		local p = v3(wp.Position)
		if not seen[id] and p then
			local l = MapKit.ToLocal(zoneId, p)
			table.insert(list, { Id = id, Name = wp.Name or id, X = l.X, Z = l.Z, Unlocked = wp.Unlocked == true, Town = wp.Town == true })
		end
	end
	return list
end

local function bossText(): (string, Color3)
	local info = bossInfo
	if not info then
		return "", INK
	end
	-- a live world boss in Workspace.Trials.Mobs wins over the last event
	local trials = workspace:FindFirstChild("Trials")
	local mobs = trials and trials:FindFirstChild("Mobs")
	if mobs and info.Id then
		for _, model in mobs:GetChildren() do
			if model:GetAttribute("WorldBoss") == info.Id then
				return "Alive", Color3.fromRGB(196, 36, 28)
			end
		end
	end
	if info.Alive == true and info.Live then
		return "Alive", Color3.fromRGB(196, 36, 28)
	end
	if info.RespawnAt then
		local left = info.RespawnAt - workspace:GetServerTimeNow()
		if left > 0 then
			return "Returns in " .. clock(left), Color3.fromRGB(110, 90, 70)
		end
		return "Stirring...", Color3.fromRGB(150, 70, 30)
	end
	if info.Live and info.Alive == false then
		return "Slain", Color3.fromRGB(110, 90, 70)
	end
	return "", INK
end

local questSignature = ""

local function rebuildQuestMarkers(force: boolean?)
	local quest = sibling("QuestUi")
	local ok, list = false, nil
	if quest and type(quest.GetMarkers) == "function" and viewZone then
		ok, list = pcall(quest.GetMarkers)
	end
	list = if ok and type(list) == "table" then table.clone(list) else {}
	for _, m in MapKit.ExtraMarkers() do -- world events (WorldEventUi)
		table.insert(list, m)
	end
	-- skip the rebuild when nothing changed (keeps hover tooltips steady)
	local parts = { tostring(viewZone) }
	for _, m in list do
		if type(m) == "table" then
			local p = v3(m.LocalPosition) or v3(m.Position) or Vector3.zero
			table.insert(parts, string.format("%s|%s|%s|%d|%d|%s", tostring(m.ZoneId), tostring(m.Kind), tostring(m.Label), math.floor(p.X / 4), math.floor(p.Z / 4), tostring(m.Radius)))
		end
	end
	local signature = table.concat(parts, ";")
	if signature == questSignature and not force then
		return
	end
	questSignature = signature
	local old: { [GuiObject]: boolean } = {}
	for _, gui in questGuis do
		old[gui] = true
		gui:Destroy()
	end
	questGuis = {}
	for i = #markers, 1, -1 do
		if old[markers[i].Gui] then
			table.remove(markers, i)
		end
	end
	if not viewZone then
		return
	end
	local current = MapKit.CurrentZoneId()
	for _, m in list do
		if type(m) == "table" then
			local zoneId = m.ZoneId or current
			if zoneId == viewZone then
				local l = v3(m.LocalPosition)
				if not l and v3(m.Position) then
					l = MapKit.ToLocal(viewZone, m.Position)
				end
				if l then
					local kind = if MapKit.MarkerStyles[m.Kind] then m.Kind else "Quest" -- QuestUi / WorldEventUi send MapKit kinds
					local text = typeof(m.Label) == "string" and m.Label or nil
					local gui = addMarker("Quest", kind, l.X, l.Z, 24, {
						Label = text and OnlineUi.EscapeRich(text) or nil,
						LabelSize = 14,
						LabelColor = Color3.fromRGB(120, 80, 0),
						ZIndex = 9,
						IgnoreFog = true,
						Tip = { text or "Quest", typeof(m.Description) == "string" and m.Description or nil },
					})
					if gui then
						local radius = tonumber(m.Radius)
						if radius and radius > 8 then
							local area = UiKit.Create("Frame", {
								AnchorPoint = Vector2.new(0.5, 0.5),
								Position = UDim2.fromScale(0.5, 0.5),
								Size = UDim2.fromOffset(radius * 2 * layout.Scale * zoom, radius * 2 * layout.Scale * zoom),
								BackgroundColor3 = Color3.fromRGB(255, 210, 60),
								BackgroundTransparency = 0.82,
								ZIndex = 5,
								Parent = gui,
							}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(Color3.fromRGB(200, 150, 20), 1.5) })
							area:SetAttribute("Radius", radius)
						end
						table.insert(questGuis, gui)
					end
				end
			end
		end
	end
end

local function buildMarkers()
	clearMarkers()
	local zoneId = viewZone
	if not zoneId or not layout then
		return
	end
	local data = MapKit.ZoneData(zoneId) or {}
	local liveZone = OnlineClient.Get("Zone")
	local isCurrent = type(liveZone) == "table" and liveZone.ZoneId == zoneId

	-- town
	local town = data.Town
	if type(town) == "table" and v3(town.Center) then
		addMarker("Town", "Town", town.Center.X, town.Center.Z, 30, {
			Label = OnlineUi.EscapeRich(tostring(town.Name or "Town")),
			LabelSize = 22,
			Above = true,
			ZIndex = 7,
			IgnoreFog = true,
			Tip = { tostring(town.Name or "Town"), "A safe haven: no monster crosses its walls." },
		})
	end

	-- NPCs (Shared/Online/Npcs), else the town's vendor and stash spots
	local npcs = sharedOnline("Npcs")
	local placedNpcs = false
	if npcs and type(npcs.ForZone) == "function" then
		local ok, list = pcall(npcs.ForZone, zoneId)
		if ok and type(list) == "table" then
			for _, def in list do
				local kind = type(def) == "table" and NPC_KINDS[def.Role]
				local p = type(def) == "table" and v3(def.Position)
				if kind and p then
					placedNpcs = true
					local title = tostring(def.Name or def.Id)
					local body = if typeof(def.Title) == "string" then def.Title else def.Role
					addMarker(if kind == "Npc" or kind == "Quest" then "Quest" else "Services", kind, p.X, p.Z, 18, {
						ZIndex = 8,
						Tip = { title, body },
					})
				end
			end
		end
	end
	if not placedNpcs and type(town) == "table" then
		for _, vendor in town.Vendors or {} do
			local p = v3(vendor.Position)
			if p then
				addMarker("Services", "Vendor", p.X, p.Z, 18, { ZIndex = 8, Tip = { tostring(vendor.Name or "Merchant"), "Merchant" } })
			end
		end
		local stash = v3(town.Stash)
		if stash then
			addMarker("Services", "Stash", stash.X, stash.Z, 18, { ZIndex = 8, Tip = { "Stash", "Your shared storage." } })
		end
	end

	-- regions (wave 4, Shared/Online/Regions): a faint con-tinted disc and the region's name and level range on its
	-- north edge; camps named like their region then drop their own label (their tooltip keeps the details)
	local regionNames: { [string]: string } = {}
	local regions = sharedOnline("Regions")
	local leveling = sharedOnline("Leveling")
	if regions and type(regions.ForZone) == "function" then
		local okList, list = pcall(regions.ForZone, zoneId)
		for _, region in (if okList and type(list) == "table" then list else {}) do
			regionNames[region.Id] = region.Name
			local con = if leveling and type(leveling.Con) == "function" then leveling.Con(region.LevelMax, levelOf()) else "Yellow"
			local danger = region.LevelMin - levelOf() >= 5
			local color = REGION_INK[con] or REGION_INK.Yellow
			local c = MapKit.ToScale(layout, region.Center.X, region.Center.Z)
			local w = region.Radius * 2 * layout.Scale
			local disc = UiKit.Create("Frame", {
				Name = "Region",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(c.X, c.Y),
				Size = UDim2.fromScale(w / layout.Width, w / layout.Height),
				BackgroundColor3 = color,
				BackgroundTransparency = 0.9,
				ZIndex = 5,
				Parent = markerLayer,
			}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(1, 0) }), UiKit.Stroke(color, 1.5) })
			local stroke = disc:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Transparency = 0.45
			end
			local top = MapKit.ToScale(layout, region.Center.X, region.Center.Z - region.Radius * 0.62)
			local label = UiKit.Label({
				Name = "Region",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(top.X, top.Y),
				Size = UDim2.fromOffset(0, 0),
				AutomaticSize = Enum.AutomaticSize.XY,
				RichText = true,
				Text = string.format(
					"%s\n<font size=\"13\" color=\"#%s\">%s%s</font>",
					OnlineUi.EscapeRich(tostring(region.Name)),
					color:ToHex(),
					if danger then "Dangerous: " else "",
					if region.LevelMin == region.LevelMax then `Level {region.LevelMin}` else `Level {region.LevelMin}–{region.LevelMax}`
				),
				Font = LABEL_FONT,
				TextSize = 19,
				TextColor3 = INK,
				TextStrokeColor3 = PAPER,
				TextStrokeTransparency = 0.2,
				ZIndex = 6,
				Parent = markerLayer,
			})
			local fogged = not MapKit.IsDiscovered(zoneId, region.Center.X, region.Center.Z)
			disc.Visible = not hidden.Region and not fogged
			label.Visible = disc.Visible
			table.insert(markers, { Category = "Region", Gui = disc, Label = nil, Local = Vector2.new(region.Center.X, region.Center.Z) })
			table.insert(markers, { Category = "Region", Gui = label, Label = nil, Local = Vector2.new(region.Center.X, region.Center.Z) })
		end
	end

	-- camps
	for _, camp in data.Camps or {} do
		local p = v3(camp.Center)
		if p then
			local lo = (camp.Level and camp.Level[1]) or 1
			local hi = (camp.Level and camp.Level[2]) or lo
			local mobNames = {}
			for _, entry in camp.Mobs or {} do
				if type(entry) == "table" and entry[1] then
					table.insert(mobNames, OnlineUi.Prettify(entry[1]))
				end
			end
			local color = levelColor(lo, hi)
			local sameAsRegion = camp.Region ~= nil and regionNames[camp.Region] == camp.Name
			addMarker("Camp", "Camp", p.X, p.Z, 24, {
				Label = if sameAsRegion then nil else string.format("%s\n<font size=\"12\" color=\"#%s\">Level %d–%d</font>", OnlineUi.EscapeRich(tostring(camp.Name or camp.Id)), color:ToHex(), lo, hi),
				LabelSize = 16,
				LabelColor = INK,
				Tip = {
					tostring(camp.Name or camp.Id),
					string.format("Level %d–%d%s", lo, hi, if #mobNames > 0 then "\n" .. table.concat(mobNames, ", ") else ""),
				},
			})
		end
	end

	-- the zone boss
	local boss = data.Boss
	bossInfo = nil
	if type(boss) == "table" and v3(boss.Center) then
		local live = isCurrent and type(liveZone.Boss) == "table" and liveZone.Boss or nil
		bossInfo = { Id = boss.Id, Name = boss.Name, Live = live ~= nil, Alive = live and live.Alive }
		if live then
			local respawnIn = tonumber(live.RespawnIn)
			local respawnAt = tonumber(live.RespawnAt)
			if respawnAt then
				bossInfo.RespawnAt = respawnAt
			elseif respawnIn and live.__receivedAt then
				bossInfo.RespawnAt = live.__receivedAt + respawnIn
			end
		end
		local marker = addMarker("Boss", if bossInfo.Live and bossInfo.Alive == false then "BossDead" else "Boss", boss.Center.X, boss.Center.Z, 32, {
			Label = string.format("%s", OnlineUi.EscapeRich(tostring(boss.Name or "Zone boss"))),
			LabelSize = 17,
			LabelColor = Color3.fromRGB(120, 20, 16),
			ZIndex = 8,
			Tip = function()
				local status = bossText()
				return { tostring(boss.Name), string.format("Level %s zone boss%s", tostring(boss.Level or "?"), if status ~= "" then "\n" .. status else "") }
			end,
		})
		if marker then
			local label = marker:FindFirstChild("Label") :: TextLabel?
			if label then
				bossStatus = UiKit.Label({
					Name = "Status",
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.new(0.5, 0, 1, 0),
					Size = UDim2.fromOffset(0, 16),
					AutomaticSize = Enum.AutomaticSize.X,
					Text = "",
					Font = LABEL_FONT,
					TextSize = 14,
					TextColor3 = INK,
					TextStrokeColor3 = PAPER,
					TextStrokeTransparency = 0.15,
					ZIndex = 9,
					Parent = label,
				})
			end
		end
	end

	-- the dungeon gate
	local gate = data.Gate
	if type(gate) == "table" and v3(gate.Position) then
		addMarker("Gate", "Gate", gate.Position.X, gate.Position.Z, 30, {
			Label = OnlineUi.EscapeRich(tostring(gate.Name or "Dungeon")) .. "\n<font size=\"12\">Dungeon</font>",
			LabelSize = 16,
			LabelColor = Color3.fromRGB(70, 30, 100),
			ZIndex = 8,
			Tip = { tostring(gate.Name or "Dungeon"), "A dungeon entrance. Gather your party before you go in." },
		})
	end

	-- waypoints
	for _, wp in waypointsOf(zoneId) do
		addMarker("Waypoint", if wp.Unlocked then "Waypoint" else "WaypointLocked", wp.X, wp.Z, if wp.Unlocked then 26 else 22, {
			Label = OnlineUi.EscapeRich(tostring(wp.Name)),
			LabelSize = 15,
			LabelColor = if wp.Unlocked then Color3.fromRGB(110, 70, 6) else Color3.fromRGB(120, 110, 96),
			ZIndex = 9,
			Tip = { tostring(wp.Name), if wp.Unlocked then (if wp.Current then "Your respawn point.\nClick to travel here." else "Click to travel here.") else "Not yet discovered: walk up to it to attune." },
			OnClick = function()
				if dragMoved then
					return
				end
				if wp.Unlocked then
					askTravel(wp)
				end
			end,
		})
	end

	rebuildQuestMarkers(true)
	refreshVisibility()
end

----------------------------------------------------------------------------------------------------
-- Fog of war
----------------------------------------------------------------------------------------------------

local FOG = Color3.fromRGB(66, 52, 40)

-- Whether image pixel `p` lies on the painted cartouche or compass (kept clear of fog so they stay legible).
local function onOrnament(p: Vector2): boolean
	local cart = layout.Cartouche
	if cart and p.X > cart.X - 30 and p.X < cart.X + cart.W + 30 and p.Y > cart.Y - 20 and p.Y < cart.Y + cart.H + 20 then
		return true
	end
	local compass = layout.Compass
	if compass and (p - Vector2.new(compass.X, compass.Y)).Magnitude < compass.R + 20 then
		return true
	end
	return false
end

local function buildFog()
	fogLayer:ClearAllChildren()
	if not viewZone or not layout then
		return
	end
	local d = MapKit.Discovery(viewZone)
	if not d then
		return -- no fog data (no DiscoveryService): everything shows
	end
	local size = d.CellSize
	local sprite = MapKit.Icon("Map", "Fog")
	if sprite then
		-- a soft cloud (assets/maps/Fog.png) over every undiscovered cell, 2.2 cells wide, jittered so the edge of the
		-- known world reads as drifting smoke. Not rotated: rotated GuiObjects escape the viewport's clipping.
		local w = 2.2 * size * layout.Scale / layout.Width
		local h = 2.2 * size * layout.Scale / layout.Height
		for row = 0, d.Rows - 1 do
			for col = 0, d.Cols - 1 do
				local index = row * d.Cols + col
				if not d.Bits[index] then
					local jx = ((index * 7919) % 100 / 100 - 0.5) * 0.3
					local jz = ((index * 104729) % 100 / 100 - 0.5) * 0.3
					local x, z = d.MinX + (col + 0.5 + jx) * size, d.MinZ + (row + 0.5 + jz) * size
					if not onOrnament(MapKit.ToPixel(layout, x, z)) then
						local p = MapKit.ToScale(layout, x, z)
						UiKit.Create("ImageLabel", {
							AnchorPoint = Vector2.new(0.5, 0.5),
							Position = UDim2.fromScale(p.X, p.Y),
							Size = UDim2.fromScale(w, h),
							BackgroundTransparency = 1,
							Image = sprite,
							ZIndex = 3,
							Parent = fogLayer,
						})
					end
				end
			end
		end
	else
		-- no sprite yet: rounded runs of undiscovered cells per row, a dense core and a soft overlapping rim
		local function rect(x0: number, z0: number, x1: number, z1: number, transparency: number)
			local a = MapKit.ToScale(layout, x0, z0)
			local b = MapKit.ToScale(layout, x1, z1)
			UiKit.Create("Frame", {
				Position = UDim2.fromScale(a.X, a.Y),
				Size = UDim2.fromScale(b.X - a.X, b.Y - a.Y),
				BackgroundColor3 = FOG,
				BackgroundTransparency = transparency,
				BorderSizePixel = 0,
				ZIndex = 3,
				Parent = fogLayer,
			}, { UiKit.Create("UICorner", { CornerRadius = UDim.new(0.5, 0) }) })
		end
		for row = 0, d.Rows - 1 do
			local col = 0
			while col < d.Cols do
				if d.Bits[row * d.Cols + col] then
					col += 1
				else
					local start = col
					while col < d.Cols and not d.Bits[row * d.Cols + col] do
						col += 1
					end
					local x0, x1 = d.MinX + start * size, d.MinX + col * size
					local z0, z1 = d.MinZ + row * size, d.MinZ + (row + 1) * size
					local grow = size * 0.3
					local l, r = if start == 0 then 0 else grow, if col == d.Cols then 0 else grow
					local t, b = if row == 0 then 0 else grow, if row == d.Rows - 1 then 0 else grow
					rect(x0 - l, z0 - t, x1 + r, z1 + b, 0.6)
					rect(x0 + l * 0.4, z0, x1 - r * 0.4, z1, 0.22)
				end
			end
		end
	end
	local total = d.Cols * d.Rows
	discoveredLabel.Text = string.format("%d%% explored", math.floor(d.Count / math.max(total, 1) * 100 + 0.5))
end

----------------------------------------------------------------------------------------------------
-- Zone view
----------------------------------------------------------------------------------------------------

local function zoneAvailable(zoneId: string): boolean
	if zoneId == MapKit.CurrentZoneId() then
		return true
	end
	local d = MapKit.Discovery(zoneId)
	if d and d.Count > 0 then
		return true
	end
	for _, wp in waypointsOf(zoneId) do
		if wp.Unlocked then
			return true
		end
	end
	return false
end

local refreshTabs: () -> ()

local function refreshSidebar()
	if not viewZone then
		return
	end
	local data = MapKit.ZoneData(viewZone)
	zoneTitle.Text = string.upper(MapKit.ZoneName(viewZone))
	local lo = data and data.Level and data.Level[1]
	local hi = data and data.Level and data.Level[2]
	zoneSub.Text = if lo then string.format("Level %d–%d", lo, hi or lo) else ""
	if not MapKit.Discovery(viewZone) then
		discoveredLabel.Text = ""
	end
	-- waypoints list
	for _, child in waypointList:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for index, wp in waypointsOf(viewZone) do
		local row = UiKit.Create("TextButton", {
			LayoutOrder = index,
			Size = UDim2.new(1, -6, 0, 30),
			BackgroundColor3 = OnlineUi.CellOff,
			BackgroundTransparency = 0.2,
			AutoButtonColor = false,
			Text = "",
			Parent = waypointList,
		}, { UiKit.Corner(6) })
		local icon = MapKit.Marker(if wp.Unlocked then "Waypoint" else "WaypointLocked", 18, { Position = UDim2.new(0, 16, 0.5, 0) })
		icon.Parent = row
		UiKit.Label({
			Position = UDim2.fromOffset(32, 0),
			Size = UDim2.new(1, -100, 1, 0),
			Text = if wp.Unlocked then tostring(wp.Name) else "Undiscovered",
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = if wp.Unlocked then Theme.Text else Theme.Subtext,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		if wp.Unlocked then
			UiKit.Label({
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -10, 0.5, 0),
				Size = UDim2.fromOffset(60, 20),
				Text = if wp.Current then "HERE" else "TRAVEL",
				Font = Enum.Font.GothamBlack,
				TextSize = 11,
				TextColor3 = if wp.Current then Theme.Subtext else GOLD,
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = row,
			})
		end
		row.MouseEnter:Connect(function()
			row.BackgroundTransparency = 0
			centreOn(wp.X, wp.Z)
		end)
		row.MouseLeave:Connect(function()
			row.BackgroundTransparency = 0.2
		end)
		row.Activated:Connect(function()
			if wp.Unlocked then
				askTravel(wp)
			end
		end)
	end
end

local function setZone(zoneId: string)
	viewZone = zoneId
	layout = MapKit.Layout(zoneId)
	imageLayer:ClearAllChildren()
	hideTooltip()
	closeConfirm()
	if not layout then
		cartoucheLabel.Visible = false
		clearMarkers()
		fogLayer:ClearAllChildren()
		refreshSidebar()
		refreshTabs()
		return
	end
	local id = MapKit.ImageId(zoneId)
	if id then
		UiKit.Create("ImageLabel", {
			Name = "Map",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = id,
			ScaleType = Enum.ScaleType.Stretch,
			ZIndex = 1,
			Parent = imageLayer,
		})
	else
		MapKit.DrawFallback(imageLayer, zoneId, layout, 1)
	end
	-- the zone name in the cartouche (the painted image leaves it empty)
	local cart = layout.Cartouche
	cartoucheLabel.Visible = cart ~= nil
	if cart then
		cartoucheLabel.Position = UDim2.fromScale((cart.X + cart.W * 0.12) / layout.Width, (cart.Y + cart.H * 0.16) / layout.Height)
		cartoucheLabel.Size = UDim2.fromScale(cart.W * 0.76 / layout.Width, cart.H * 0.68 / layout.Height)
		cartoucheLabel.Text = MapKit.ZoneName(zoneId)
	end
	builtFor = zoneId
	buildFog()
	buildMarkers()
	refreshSidebar()
	refreshTabs()
	-- start framed on the whole zone, or on you when the map is much bigger than the view
	zoom = fitZoom()
	pan = Vector2.zero
	applyView()
end

----------------------------------------------------------------------------------------------------
-- The Atlas (wave 5): the whole known world on one sheet, every zone on the 1-80 ladder in level order with its
-- level band, how it is reached (road or Waygate) and where you stand against it. Click a zone you have been to
-- to open its map.
----------------------------------------------------------------------------------------------------

local atlasLayer: Frame
local atlasOpen = false

local function heroLevel(): number
	local level = tonumber(player:GetAttribute("OnlineLevel"))
	if level then
		return level
	end
	local character = OnlineClient.Get("Character")
	return type(character) == "table" and tonumber(character.Level) or 1
end

local function zoneLevels(zoneId: string): (number, number)
	local data = MapKit.ZoneData(zoneId)
	local lv = data and data.Level
	if type(lv) == "table" then
		return tonumber(lv[1]) or 1, tonumber(lv[2]) or tonumber(lv[1]) or 1
	end
	return 1, 1
end

local function buildAtlas()
	atlasLayer:ClearAllChildren()
	UiKit.Create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(246, 234, 200), Color3.fromRGB(214, 190, 142)),
		Rotation = 70,
		Parent = atlasLayer,
	})
	UiKit.Label({
		Position = UDim2.new(0, 0, 0, 14),
		Size = UDim2.new(1, 0, 0, 34),
		Text = "THE KNOWN WORLD",
		Font = LABEL_FONT,
		TextSize = 30,
		TextColor3 = INK,
		ZIndex = 32,
		Parent = atlasLayer,
	})
	UiKit.Label({
		Position = UDim2.new(0, 0, 0, 48),
		Size = UDim2.new(1, 0, 0, 18),
		Text = "Zones in order of danger. Roads join the mortal lands; the Waygate in Helios' Rest opens the far worlds.",
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(96, 72, 46),
		ZIndex = 32,
		Parent = atlasLayer,
	})
	local ids = {}
	for _, id in MapKit.ZoneIds() do
		table.insert(ids, id)
	end
	table.sort(ids, function(a, b)
		local la = zoneLevels(a)
		local lb = zoneLevels(b)
		return la < lb
	end)
	local n = #ids
	if n == 0 then
		return
	end
	local perRow = if n > 4 then math.ceil(n / 2) else n
	local rows = math.ceil(n / perRow)
	local cardW, cardH = 196, 176
	local top, bottom = 92, 24
	local gapX = (VIEW.X - perRow * cardW) / (perRow + 1)
	local rowH = (VIEW.Y - top - bottom) / rows
	local level = heroLevel()
	local here = MapKit.CurrentZoneId()
	local centres = {}
	for i, zoneId in ids do
		local row = (i - 1) // perRow
		local col = (i - 1) % perRow
		if row % 2 == 1 then
			col = perRow - 1 - col -- the road winds back
		end
		local x = gapX + col * (cardW + gapX)
		local y = top + row * rowH + (rowH - cardH) / 2
		centres[i] = Vector2.new(x + cardW / 2, y + cardH / 2)
		local lo, hi = zoneLevels(zoneId)
		local data = MapKit.ZoneData(zoneId)
		local isWorld = data and data.Kind == "World"
		local available = zoneAvailable(zoneId)
		local status, statusColor
		if zoneId == here then
			status, statusColor = "YOU ARE HERE", Color3.fromRGB(40, 120, 60)
		elseif level < lo then
			status = if isWorld then `SEALED · LEVEL {lo}` else `DANGEROUS · LEVEL {lo}+`
			statusColor = Color3.fromRGB(150, 40, 30)
		elseif level > hi + 4 then
			status, statusColor = "OUTGROWN", Color3.fromRGB(110, 104, 96)
		else
			status, statusColor = "RECOMMENDED", Color3.fromRGB(176, 120, 20)
		end
		local card = UiKit.Create("TextButton", {
			Name = zoneId,
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(cardW, cardH),
			BackgroundColor3 = Color3.fromRGB(250, 242, 220),
			AutoButtonColor = false,
			Text = "",
			ZIndex = 34,
			Parent = atlasLayer,
		}, { UiKit.Corner(10) })
		local stroke = UiKit.Stroke(if zoneId == here then GOLD else Color3.fromRGB(120, 92, 58), if zoneId == here then 3 else 1.5)
		stroke.Parent = card
		local image = MapKit.ImageId(zoneId)
		local thumb = UiKit.Create("ImageLabel", {
			Position = UDim2.fromOffset(8, 8),
			Size = UDim2.new(1, -16, 0, 84),
			BackgroundColor3 = Color3.fromRGB(196, 170, 120),
			Image = image or "",
			ScaleType = Enum.ScaleType.Crop,
			ImageTransparency = if level < lo then 0.35 else 0,
			ZIndex = 35,
			Parent = card,
		}, { UiKit.Corner(6) })
		if not image then
			UiKit.Label({ Size = UDim2.fromScale(1, 1), Text = "?", Font = LABEL_FONT, TextSize = 40, TextColor3 = INK, ZIndex = 36, Parent = thumb })
		end
		UiKit.Label({
			Position = UDim2.fromOffset(8, 96),
			Size = UDim2.new(1, -16, 0, 22),
			Text = if available or level >= lo then MapKit.ZoneName(zoneId) else "Uncharted Land",
			Font = LABEL_FONT,
			TextScaled = true,
			TextColor3 = INK,
			ZIndex = 35,
			Parent = card,
		})
		UiKit.Label({
			Position = UDim2.fromOffset(8, 120),
			Size = UDim2.new(1, -16, 0, 16),
			Text = `Level {lo}–{hi}  ·  {if isWorld then "Waygate" else "Road"}`,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = Color3.fromRGB(84, 62, 40),
			ZIndex = 35,
			Parent = card,
		})
		local statusLabel = UiKit.Label({
			Position = UDim2.fromOffset(8, 142),
			Size = UDim2.new(1, -16, 0, 24),
			BackgroundColor3 = statusColor,
			BackgroundTransparency = 0.82,
			Text = status,
			Font = Enum.Font.GothamBlack,
			TextSize = 12,
			TextColor3 = statusColor,
			ZIndex = 35,
			Parent = card,
		})
		UiKit.Corner(5).Parent = statusLabel
		card.MouseEnter:Connect(function()
			stroke.Thickness = 3
		end)
		card.MouseLeave:Connect(function()
			stroke.Thickness = if zoneId == here then 3 else 1.5
		end)
		card.Activated:Connect(function()
			if zoneAvailable(zoneId) then
				OnlineUi.Sound("ui_click")
				atlasOpen = false
				atlasLayer.Visible = false
				setZone(zoneId)
			end
		end)
	end
	-- the road between them: dashed ink from card to card
	for i = 1, n - 1 do
		local a, b = centres[i], centres[i + 1]
		local d = b - a
		local length = d.Magnitude
		local dashes = math.floor(length / 14)
		for k = 0, dashes - 1 do
			local p = a + d * ((k + 0.5) / dashes)
			UiKit.Create("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(p.X, p.Y),
				Size = UDim2.fromOffset(7, 3),
				Rotation = math.deg(math.atan2(d.Y, d.X)),
				BackgroundColor3 = Color3.fromRGB(120, 86, 50),
				BorderSizePixel = 0,
				ZIndex = 33,
				Parent = atlasLayer,
			})
		end
	end
end

local function showAtlas(want: boolean)
	atlasOpen = want
	if want then
		buildAtlas()
	end
	atlasLayer.Visible = want
end

refreshTabs = function()
	for _, child in tabsBar:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	do
		local atlasTab = UiKit.Create("TextButton", {
			LayoutOrder = 0,
			Size = UDim2.fromOffset(0, 34),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = if atlasOpen then OnlineUi.CellOn else OnlineUi.CellOff,
			BackgroundTransparency = if atlasOpen then 0 else 0.25,
			AutoButtonColor = false,
			Text = "",
			Parent = tabsBar,
		}, {
			UiKit.Corner(8),
			UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }),
		})
		local atlasStroke = UiKit.Stroke(GOLD, if atlasOpen then 1.5 else 1)
		atlasStroke.Parent = atlasTab
		UiKit.Label({
			Size = UDim2.fromScale(0, 1),
			AutomaticSize = Enum.AutomaticSize.X,
			Text = "◆ WORLD",
			Font = Enum.Font.GothamBlack,
			TextSize = 14,
			TextColor3 = GOLD,
			Parent = atlasTab,
		})
		atlasTab.Activated:Connect(function()
			OnlineUi.Sound("ui_click")
			showAtlas(not atlasOpen)
			refreshTabs()
		end)
	end
	for index, zoneId in MapKit.ZoneIds() do
		local available = zoneAvailable(zoneId)
		local selected = zoneId == viewZone and not atlasOpen
		if not available then
			continue -- undiscovered lands live on the World sheet
		end
		local name = if available then MapKit.ZoneName(zoneId) else "Undiscovered"
		local tab = UiKit.Create("TextButton", {
			LayoutOrder = index,
			Size = UDim2.fromOffset(0, 34),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = if selected then OnlineUi.CellOn else OnlineUi.CellOff,
			BackgroundTransparency = if selected then 0 else 0.25,
			AutoButtonColor = false,
			Text = "",
			Parent = tabsBar,
		}, {
			UiKit.Corner(8),
			UiKit.Create("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14) }),
		})
		local stroke = UiKit.Stroke(if selected then GOLD else Theme.PanelStroke, if selected then 1.5 else 1)
		stroke.Parent = tab
		UiKit.Label({
			Size = UDim2.fromScale(0, 1),
			AutomaticSize = Enum.AutomaticSize.X,
			Text = (if available then "" else "🔒 ") .. name,
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = if selected then GOLD elseif available then Theme.Text else Theme.Subtext,
			Parent = tab,
		})
		tab.Activated:Connect(function()
			if available and (zoneId ~= viewZone or atlasOpen) then
				OnlineUi.Sound("ui_click")
				atlasOpen = false
				atlasLayer.Visible = false
				setZone(zoneId)
			end
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Building the window
----------------------------------------------------------------------------------------------------

local function sectionTitle(parent: Instance, text: string, y: number): TextLabel
	local label = UiKit.Label({
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, 16),
		Text = text,
		Font = Enum.Font.GothamBlack,
		TextSize = 12,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = parent,
	})
	UiKit.Create("Frame", {
		Position = UDim2.new(0, 0, 1, 2),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = OnlineUi.GoldDeep,
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		Parent = label,
	})
	return label
end

local function buildLegend(parent: Instance)
	for index, entry in LEGEND do
		local category, kind, text = entry[1], entry[2], entry[3]
		local row = UiKit.Create("TextButton", {
			LayoutOrder = index,
			Size = UDim2.new(0.5, -4, 0, 24),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "",
			Parent = parent,
		})
		local icon = if kind == "Player"
			then MapKit.Arrow(18, { Position = UDim2.new(0, 11, 0.5, 0) })
			else MapKit.Marker(kind, 20, { Position = UDim2.new(0, 11, 0.5, 0) })
		icon.Parent = row
		local label = UiKit.Label({
			Position = UDim2.fromOffset(26, 0),
			Size = UDim2.new(1, -26, 1, 0),
			Text = text,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = Theme.Text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		legendRows[category] = legendRows[category] or {}
		table.insert(legendRows[category], label)
		row.Activated:Connect(function()
			hidden[category] = not hidden[category] or nil
			for _, l in legendRows[category] do
				(l :: TextLabel).TextTransparency = if hidden[category] then 0.65 else 0
			end
			OnlineUi.Sound("ui_click")
			refreshVisibility()
		end)
	end
end

local function zoomButton(parent: Instance, text: string, order: number, onClick: () -> ())
	return UiKit.Button({
		LayoutOrder = order,
		Size = UDim2.fromOffset(34, 34),
		Text = text,
		TextSize = 18,
		BackgroundColor3 = OnlineUi.CellOff,
		BackgroundTransparency = 0.1,
		TextColor3 = GOLD,
		Parent = parent,
	}, onClick)
end

local function build()
	gui = OnlineUi.Gui("OnlineMap", 35) -- above the main menu layer (30), whose in-world bar would cover the zone tabs
	gui.Enabled = false
	backdrop = UiKit.Create("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		Active = true,
		Parent = gui,
	})
	window = OnlineUi.Window({
		Name = "WorldMap",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y),
		Parent = gui,
	})
	uiScale = UiKit.AutoScale(window, 940, nil, UiKit.PhoneFloor)
	OnlineUi.Title(window, "WORLD MAP", UDim2.fromOffset(PAD + 2, 18))
	OnlineUi.CloseButton(window, function()
		MapUi.Toggle(false)
	end)
	tabsBar = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(PAD + 190, 14),
		Size = UDim2.new(1, -(PAD + 190) - 60, 0, 36),
		BackgroundTransparency = 1,
		Parent = window,
	}, {
		UiKit.Create("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 8),
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})

	-- the map viewport: a gold-framed window onto the canvas
	local frame = UiKit.Create("Frame", {
		Name = "MapFrame",
		Position = UDim2.fromOffset(PAD - 4, HEADER - 4),
		Size = UDim2.fromOffset(VIEW.X + 8, VIEW.Y + 8),
		BackgroundColor3 = Color3.fromRGB(20, 14, 10),
		Parent = window,
	}, { UiKit.Corner(10), UiKit.Stroke(OnlineUi.GoldDeep, 2) })
	viewport = UiKit.Create("Frame", {
		Name = "Viewport",
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(VIEW.X, VIEW.Y),
		BackgroundColor3 = Color3.fromRGB(54, 38, 24),
		ClipsDescendants = true,
		Active = true,
		Parent = frame,
	}, { UiKit.Corner(6) })
	canvas = UiKit.Create("Frame", {
		Name = "Canvas",
		Size = UDim2.fromOffset(1024, 856),
		BackgroundTransparency = 1,
		Parent = viewport,
	})
	imageLayer = UiKit.Create("Frame", { Name = "Image", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 1, Parent = canvas })
	fogLayer = UiKit.Create("Frame", { Name = "Fog", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 3, Parent = canvas })
	markerLayer = UiKit.Create("Frame", { Name = "Markers", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 5, Parent = canvas })
	cartoucheLabel = UiKit.Label({
		Name = "Cartouche",
		Text = "",
		Font = LABEL_FONT,
		TextScaled = true,
		TextColor3 = INK,
		ZIndex = 4,
		Visible = false,
		Parent = canvas,
	})
	playerArrow = MapKit.Arrow(28, { Name = "You", ZIndex = 12, Visible = false, Parent = markerLayer })
	atlasLayer = UiKit.Create("Frame", {
		Name = "Atlas",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(240, 226, 190),
		Active = true,
		Visible = false,
		ZIndex = 30,
		Parent = viewport,
	})
	-- inner vignette over the map edges
	UiKit.Create("UIStroke", { Color = Color3.fromRGB(30, 20, 12), Thickness = 3, Transparency = 0.3, Parent = viewport })

	-- zoom controls, bottom-right of the map
	local controls = UiKit.Create("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -10),
		Size = UDim2.fromOffset(34, 3 * 34 + 2 * 6),
		BackgroundTransparency = 1,
		ZIndex = 20,
		Parent = viewport,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })
	zoomButton(controls, "+", 1, function()
		zoomAt(zoom * 1.35)
	end)
	zoomButton(controls, "−", 2, function()
		zoomAt(zoom / 1.35)
	end)
	zoomButton(controls, "◎", 3, function()
		local here = localPlayerPoint()
		if here then
			centreOn(here.X, here.Z, math.max(zoom, 1.4))
		end
	end)

	-- sidebar
	local side = UiKit.Create("Frame", {
		Name = "Sidebar",
		Position = UDim2.fromOffset(WINDOW.X - SIDEBAR - PAD, HEADER),
		Size = UDim2.fromOffset(SIDEBAR, VIEW.Y),
		BackgroundTransparency = 1,
		Parent = window,
	})
	zoneTitle = UiKit.Label({
		Size = UDim2.new(1, 0, 0, 26),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 19,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = side,
	})
	zoneSub = UiKit.Label({
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(0.5, 0, 0, 18),
		Text = "",
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = side,
	})
	discoveredLabel = UiKit.Label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 26),
		Size = UDim2.new(0.5, 0, 0, 18),
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = side,
	})
	sectionTitle(side, "LEGEND", 58)
	legendList = UiKit.Create("Frame", {
		Position = UDim2.fromOffset(0, 82),
		Size = UDim2.new(1, 0, 0, 6 * 26),
		BackgroundTransparency = 1,
		Parent = side,
	}, {
		UiKit.Create("UIGridLayout", {
			CellSize = UDim2.new(0.5, -4, 0, 24),
			CellPadding = UDim2.fromOffset(8, 2),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	buildLegend(legendList)
	UiKit.Label({
		Position = UDim2.fromOffset(0, 82 + 6 * 26 + 2),
		Size = UDim2.new(1, 0, 0, 14),
		Text = "Click a legend entry to hide or show it.",
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = side,
	})
	local wpTop = 82 + 6 * 26 + 30
	sectionTitle(side, "WAYPOINTS", wpTop)
	waypointList = UiKit.Create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, wpTop + 24),
		Size = UDim2.new(1, 0, 1, -(wpTop + 24)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = OnlineUi.GoldDeep,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = side,
	}, { UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }) })

	UiKit.Label({
		Position = UDim2.new(0, PAD, 1, -FOOTER - 2),
		Size = UDim2.new(1, -PAD * 2, 0, FOOTER),
		Text = "Drag to pan  ·  Wheel or pinch to zoom  ·  Click a waypoint to travel  ·  M or Esc to close",
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Theme.Subtext,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})

	-- hover tooltip
	tooltip = UiKit.Create("Frame", {
		Name = "Tooltip",
		Size = UDim2.fromOffset(240, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(20, 16, 13),
		BackgroundTransparency = 0.05,
		Visible = false,
		ZIndex = 40,
		Parent = window,
	}, {
		UiKit.Corner(8),
		UiKit.Stroke(OnlineUi.GoldDeep, 1.5),
		UiKit.Padding(10),
		UiKit.Create("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }),
	})
	tooltipTitle = UiKit.Label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 18),
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = GOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 41,
		Parent = tooltip,
	})
	tooltipBody = UiKit.Label({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = "",
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 41,
		Parent = tooltip,
	})

	-- travel confirm
	confirm = OnlineUi.Window({
		Name = "Confirm",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(PAD + VIEW.X / 2, HEADER + VIEW.Y / 2),
		Size = UDim2.fromOffset(360, 150),
		BackgroundColor3 = OnlineUi.CellOff,
		BackgroundTransparency = 0.02,
		Visible = false,
		ZIndex = 50,
		Parent = window,
	})
	OnlineUi.Title(confirm, "TRAVEL", UDim2.fromOffset(20, 14)).ZIndex = 51
	confirmText = UiKit.Label({
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.new(1, -40, 0, 40),
		Text = "",
		RichText = true,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextWrapped = true,
		TextColor3 = Theme.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 51,
		Parent = confirm,
	})
	confirmGo = OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -20, 1, -16),
		Size = UDim2.fromOffset(120, 36),
		Text = "TRAVEL",
		ZIndex = 51,
		Parent = confirm,
	}, true, function()
		local wp = pendingTravel
		closeConfirm()
		if wp then
			OnlineClient.Send("UseWaypoint", wp.Id)
			OnlineUi.Sound("ui_aspect")
			MapUi.Toggle(false)
		end
	end)
	OnlineUi.Button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -152, 1, -16),
		Size = UDim2.fromOffset(110, 36),
		Text = "Cancel",
		ZIndex = 51,
		Parent = confirm,
	}, false, closeConfirm)
	for _, d in confirm:GetDescendants() do
		if d:IsA("GuiObject") and d.ZIndex < 51 then
			d.ZIndex = 51
		end
	end
	local _ = confirmGo

	-- input: drag to pan, wheel to zoom
	viewport.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			if dragging == nil then
				dragging = input
				dragStart = Vector2.new(input.Position.X, input.Position.Y)
				panStart = pan
				dragMoved = false
			end
		end
	end)
	viewport.InputChanged:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseWheel and open then
			local factor = if input.Position.Z > 0 then 1.2 else 1 / 1.2
			zoomAt(zoom * factor, mouseInViewport())
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		if not dragging or not open then
			return
		end
		local isMouse = input.UserInputType == Enum.UserInputType.MouseMovement and dragging.UserInputType == Enum.UserInputType.MouseButton1
		if isMouse or input == dragging then
			local delta = (Vector2.new(input.Position.X, input.Position.Y) - dragStart) / scaleNow()
			if delta.Magnitude > 4 then
				dragMoved = true
			end
			if dragMoved then
				pan = panStart + delta
				applyView()
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if dragging and (input == dragging or (input.UserInputType == Enum.UserInputType.MouseButton1 and dragging.UserInputType == Enum.UserInputType.MouseButton1)) then
			dragging = nil
			task.defer(function()
				dragMoved = false
			end)
		end
	end)
	local pinchStart = 1
	UserInputService.TouchPinch:Connect(function(_positions, scale: number, _velocity, state: Enum.UserInputState)
		if not open then
			return
		end
		if state == Enum.UserInputState.Begin then
			pinchStart = zoom
			dragging = nil
		elseif state == Enum.UserInputState.Change then
			zoomAt(pinchStart * scale)
		end
	end)
end

----------------------------------------------------------------------------------------------------
-- Live updates while open
----------------------------------------------------------------------------------------------------

local function updateLive()
	if not layout or not viewZone then
		return
	end
	-- you
	local here = localPlayerPoint()
	local root = rootPart()
	local inView = false
	if here then
		local onCanvas = MapKit.ToPixel(layout, here.X, here.Z) * zoom + pan
		inView = onCanvas.X >= 0 and onCanvas.Y >= 0 and onCanvas.X <= VIEW.X and onCanvas.Y <= VIEW.Y
	end
	if here and root and inView and not hidden.Player then
		local p = MapKit.ToScale(layout, here.X, here.Z)
		playerArrow.Visible = true
		playerArrow.Position = UDim2.fromScale(p.X, p.Y)
		local look = root.CFrame.LookVector
		playerArrow.Rotation = math.deg(math.atan2(look.X, -look.Z))
	else
		playerArrow.Visible = false
	end
	-- the other heroes in this zone
	local seen: { [Player]: boolean } = {}
	if viewZone == MapKit.CurrentZoneId() then
		for _, other in Players:GetPlayers() do
			if other ~= player and other:GetAttribute("InWorld") == true and other:GetAttribute("OnlineZone") == viewZone then
				local character = other.Character
				local oroot = character and character:FindFirstChild("HumanoidRootPart")
				if oroot and oroot:IsA("BasePart") then
					seen[other] = true
					local gui = others[other]
					if not gui then
						gui = MapKit.Marker("Party", 14, { ZIndex = 11 })
						gui.Name = "Hero_" .. other.Name
						makeLabel(OnlineUi.EscapeRich(tostring(other:GetAttribute("OnlineHero") or other.DisplayName)), 12, Color3.fromRGB(20, 70, 110), gui, true, 11)
						gui.Parent = markerLayer
						others[other] = gui
					end
					local l = MapKit.ToLocal(viewZone, oroot.Position)
					local p = MapKit.ToScale(layout, l.X, l.Z)
					gui.Position = UDim2.fromScale(p.X, p.Y)
					gui.Visible = not hidden.Party
				end
			end
		end
	end
	for other, gui in others do
		if not seen[other] then
			gui:Destroy()
			others[other] = nil
		end
	end
	-- boss status line
	if bossStatus then
		local text, color = bossText()
		bossStatus.Text = text
		bossStatus.TextColor3 = color
	end
	-- quest markers (their positions can follow moving targets)
	local now = os.clock()
	if now - lastQuestRefresh > 1 then
		lastQuestRefresh = now
		rebuildQuestMarkers()
		if hidden.Quest then
			refreshVisibility()
		end
	end
	-- quest area discs follow the zoom
	for _, gui in questGuis do
		for _, child in gui:GetChildren() do
			local radius = child:GetAttribute("Radius")
			if radius then
				(child :: Frame).Size = UDim2.fromOffset(radius * 2 * layout.Scale * zoom, radius * 2 * layout.Scale * zoom)
			end
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Open / close
----------------------------------------------------------------------------------------------------

local function closeAction(_name: string, state: Enum.UserInputState)
	if state == Enum.UserInputState.Begin and open then
		if confirm.Visible then
			closeConfirm()
		else
			MapUi.Toggle(false)
		end
	end
	return Enum.ContextActionResult.Sink
end

local function bindClose(bound: boolean)
	if bound == closeBound then
		return
	end
	closeBound = bound
	if bound then
		ContextActionService:BindActionAtPriority(CLOSE_ACTION, closeAction, false, Enum.ContextActionPriority.High.Value + 60, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(CLOSE_ACTION)
	end
end

function MapUi.IsOpen(): boolean
	return open
end

function MapUi.Toggle(want: boolean?, zoneId: string?)
	if not gui then
		return
	end
	local now = if want == nil then not open else want
	if now and not OnlineClient.InWorld() then
		now = false
	end
	if now == open and not (now and zoneId and zoneId ~= viewZone) then
		return
	end
	open = now
	gui.Enabled = now
	bindClose(now)
	if now then
		local target = zoneId or MapKit.CurrentZoneId() or (MapKit.ZoneIds()[1])
		if target then
			setZone(target)
		end
		local here = localPlayerPoint()
		if here and fitZoom() < 0.95 then
			centreOn(here.X, here.Z, math.max(fitZoom(), 0.95))
		end
		OnlineUi.Sound("ui_click")
	else
		hideTooltip()
		closeConfirm()
		dragging = nil
		atlasOpen = false
		if atlasLayer then
			atlasLayer.Visible = false
		end
	end
end

function MapUi.Start()
	MapKit.Init()
	build()
	OnlineClient.Changed:Connect(function(kind: string, data: any)
		if kind == "InWorld" then
			if data ~= true then
				MapUi.Toggle(false)
			end
		elseif kind == "Dialog" or kind == "Vendor" or kind == "OpenScreen" then
			-- an NPC conversation, a shop or a screen it opens takes over: put the map away
			if type(data) == "table" and data.Close ~= true and MapUi.IsOpen() then
				MapUi.Toggle(false)
			end
		elseif kind == "Zone" then
			if type(data) == "table" and type(data.Boss) == "table" then
				data.Boss.__receivedAt = workspace:GetServerTimeNow()
			end
			if open and viewZone and (data.ZoneId == viewZone or builtFor == viewZone) then
				buildMarkers()
				refreshSidebar()
				refreshTabs()
			end
		elseif kind == "LevelUp" then
			if open then
				buildMarkers()
			end
		end
	end)
	MapKit.Changed:Connect(function(kind: string, zoneId: string)
		if kind == "Discovery" and open then
			if zoneId == viewZone then
				buildFog()
				refreshVisibility()
			end
			refreshTabs()
		end
	end)
	RunService.RenderStepped:Connect(function()
		if open then
			updateLive()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.3)
			if open then
				pcall(declutter)
			end
		end
	end)
end

return MapUi
