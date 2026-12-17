-- Main menu backdrop (client only): a cinematic flythrough of a Trials dungeon behind the menu.
--
-- On first Show() it picks a realm whose dungeon kit is imported (ReplicatedStorage.VfxMeshes.Dungeon.<Realm>), one
-- of its layouts (Shared/Trials/Dungeons), and a handful of showcase rooms along it (the start, fights, a choice
-- room, the elite room, the boss room). It builds only those rooms' kit pieces and lights, locally, far from the
-- arena (nothing replicates and nothing collides), and stands a few of the realm's mobs in them, drawn and idling
-- through MobBody.Track. Lighting goes to the realm's dungeon mood (DungeonLighting, owner "menu").
--
-- The camera then plays slow shots, one per showcase room (a dolly down the room, a lateral track, an orbit, a crane
-- down from above, a push in on the boss's throne), fading through black between them, with the realm and room
-- name captioned in the bottom right. Shot(dt) is the CameraController override; Hide() stops the shots and gives the
-- lighting back but keeps the build for the next Show().
--
-- With no dungeon kit imported at all, Available() is false and the menu keeps its arena orbit.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local MenuBackdrop = {}

local ORIGIN = Vector3.new(-40000, 0, 0) -- far from the arena: nothing of it shows
local ROOM_PAD = 30 -- studs: pieces this far outside a showcase room are built too (its walls and doorways)
local SHOT_TIME = 8.5
local FADE_TIME = 0.7
local LIGHT_COUNT = 18
local SHADOW_COUNT = 4
local CHUNK = 250 -- instances per frame while building
local MAX_ROOMS = 6
local MIN_PITCH = math.rad(26) -- shots look at least this far down: no horizon, no sky
local FRAME_YAW = math.rad(13) -- turn left of the subject, so it sits right of the menu column

local REALM_GLOW: { [string]: { [string]: Color3 } } = { -- matches DungeonBuilder's glow colours
	Necropolis = { Default = Color3.fromRGB(255, 150, 60) },
	Asphodel = { Default = Color3.fromRGB(90, 235, 200) },
	Yomi = { Default = Color3.fromRGB(120, 170, 255), lantern_paper_0 = Color3.fromRGB(255, 170, 90) },
}
local ROOM_TITLES = {
	Start = { "The Descent", "The Threshold", "Where It Begins" },
	Combat = { "Hall of the Fallen", "The Killing Floor", "Hall of Echoes", "The Ossuary", "The Long Vigil" },
	Choice = { "The Quiet Sanctum", "A Moment's Rest", "The Wayshrine" },
	Elite = { "The Champion's Pit", "Hall of Trials" },
	Fork = { "The Parting of Ways" },
}

local state = {
	Built = false,
	Building = false,
	Realm = nil :: string?,
	RealmName = "",
	Folder = nil :: Folder?,
	Lights = {} :: { PointLight },
	Shots = {} :: { any },
	ShotIndex = 0,
	ShotTime = 0,
	Showing = false,
	Gui = nil :: ScreenGui?,
	Fade = nil :: Frame?,
	CaptionRealm = nil :: TextLabel?,
	CaptionRoom = nil :: TextLabel?,
	LastCamera = CFrame.new(0, 40, 80),
	LightClock = 0,
}

-- ------------------------------------------------------------------ data

local function trialsShared(): Instance?
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	return shared and shared:FindFirstChild("Trials")
end

local function requireOptional(module: Instance?): any
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
end

local function kitFolder(realm: string): Instance?
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	local dungeon = root and root:FindFirstChild("Dungeon")
	return dungeon and dungeon:FindFirstChild(realm)
end

-- Realms whose kit is imported (in Realms.Order when there is one).
local function realmsWithKit(): { string }
	local trials = trialsShared()
	local realms = requireOptional(trials and trials:FindFirstChild("Realms"))
	local order = (realms and realms.Order) or { "Necropolis" }
	local out = {}
	for _, id in order do
		local kit = kitFolder(id)
		if kit and #kit:GetChildren() > 10 then
			table.insert(out, id)
		end
	end
	return out
end

function MenuBackdrop.Available(): boolean
	return #realmsWithKit() > 0
end

local function v3(t: any): Vector3
	return Vector3.new(tonumber(t[1]) or 0, tonumber(t[2]) or 0, tonumber(t[3]) or 0)
end

-- ------------------------------------------------------------------ build

local function cosmetic(part: BasePart, castShadow: boolean)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = castShadow
end

local function placePiece(template: Instance, info: any?, cf: CFrame, scale: number, glow: Color3?, parent: Instance)
	local clone = template:Clone()
	local floor = info and info.Kind == "floor"
	if clone:IsA("BasePart") then
		if scale ~= 1 then
			clone.Size *= scale
		end
		if info and info.Offset then
			clone.PivotOffset = CFrame.new(-v3(info.Offset) * scale)
		end
		clone:PivotTo(cf)
		cosmetic(clone, not floor)
		if glow then
			clone.Material = Enum.Material.Neon
			clone.Color = glow
			clone.CastShadow = false
		end
	elseif clone:IsA("Model") then
		if scale ~= 1 then
			pcall(function()
				clone:ScaleTo(clone:GetScale() * scale)
			end)
		end
		clone:PivotTo(cf)
		for _, d in clone:GetDescendants() do
			if d:IsA("BasePart") then
				cosmetic(d, not floor)
				if glow then
					d.Material = Enum.Material.Neon
					d.Color = glow
					d.CastShadow = false
				end
			end
		end
	else
		clone:Destroy()
		return
	end
	clone.Parent = parent
end

local function inAny(boxes: { any }, p: Vector3): boolean
	for _, b in boxes do
		if p.X >= b.Min.X and p.X <= b.Max.X and p.Z >= b.Min.Z and p.Z <= b.Max.Z then
			return true
		end
	end
	return false
end

-- Showcase rooms: the start, then fights / choice / elite in path order, and the boss room last.
local function pickRooms(layout: any, rng: Random): { any }
	local byKind: { [string]: { any } } = {}
	for _, room in layout.Rooms or {} do
		byKind[room.Kind] = byKind[room.Kind] or {}
		table.insert(byKind[room.Kind], room)
	end
	local picked = {}
	local function take(kind: string, count: number)
		local list = byKind[kind]
		if not list then
			return
		end
		for _ = 1, math.min(count, #list) do
			table.insert(picked, table.remove(list, rng:NextInteger(1, #list)))
		end
	end
	take("Start", 1)
	take("Combat", 2)
	take("Choice", 1)
	take("Elite", 1)
	take("Boss", 1)
	while #picked > MAX_ROOMS do
		table.remove(picked, 2)
	end
	return picked
end

local function realmMobs(realmId: string): ({ string }, string?)
	local trials = trialsShared()
	local realms = requireOptional(trials and trials:FindFirstChild("Realms"))
	local realm = realms and realms.Realms and realms.Realms[realmId]
	local list = {}
	if realm and realm.Mobs then
		for id in realm.Mobs do
			table.insert(list, id)
		end
		table.sort(list)
	end
	return list, realm and realm.Boss
end

local function mobDef(id: string): any
	local trials = trialsShared()
	local mobs = requireOptional(trials and trials:FindFirstChild("Mobs"))
	return mobs and mobs.Defs and mobs.Defs[id]
end

local MobBody: any = nil
local function mobBody(): any
	if MobBody == nil then
		local folder = script.Parent:FindFirstChild("Trials")
		MobBody = requireOptional(folder and folder:FindFirstChild("MobBody")) or false
	end
	return MobBody
end

-- A posed mob: an invisible anchored root with the server's mob attributes, drawn by MobBody.
local function poseMob(id: string, feet: Vector3, facing: Vector3, parent: Instance, extra: { [string]: any }?)
	local body = mobBody()
	if not body or type(body.Track) ~= "function" then
		return
	end
	local def = mobDef(id)
	local model = Instance.new("Model")
	model.Name = "MenuMob"
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 5, 2)
	root.Transparency = 1
	cosmetic(root, false)
	local flat = Vector3.new(facing.X, 0, facing.Z)
	flat = if flat.Magnitude > 1e-3 then flat.Unit else Vector3.new(0, 0, -1)
	local center = feet + Vector3.new(0, 2.5, 0)
	root.CFrame = CFrame.lookAt(center, center + flat)
	root.Parent = model
	model.PrimaryPart = root
	model:SetAttribute("IsMob", true)
	model:SetAttribute("MobId", id)
	if def and def.BodyOf then
		model:SetAttribute("BodyOf", def.BodyOf)
		model:SetAttribute("BodyScale", def.BodyScale)
	end
	model:SetAttribute("MobState", "Idle")
	model:SetAttribute("MobStateAt", workspace:GetServerTimeNow() - math.random() * 5)
	for k, v in extra or {} do
		model:SetAttribute(k, v)
	end
	model.Parent = parent
	body.Track(model)
end

local CHOICE_PIECES = { "shrine_0", "fountain_0", "shop_stall_0" }

local function titleFor(room: any, rng: Random, bossId: string?): string
	if room.Kind == "Boss" then
		local def = bossId and mobDef(bossId)
		return if def and def.Name then "Throne of the " .. def.Name else "The Throne Room"
	end
	local list = ROOM_TITLES[room.Kind] or ROOM_TITLES.Combat
	return list[rng:NextInteger(1, #list)]
end

-- ------------------------------------------------------------------ shots

local SHOT_KINDS = { "Dolly", "Track", "Orbit", "Crane" }

-- One shot of `room`, framed on `focus` (its mobs, the boss throne, the choice props, else its centre). The eye
-- stays inside the room's bounds so walls don't block it; `away` is the side of the room the camera works from.
local function makeShot(room: any, kind: string, rng: Random, focus: Vector3)
	local min, max = ORIGIN + v3(room.Bounds.Min), ORIGIN + v3(room.Bounds.Max)
	local c = Vector3.new((min.X + max.X) / 2, ORIGIN.Y, (min.Z + max.Z) / 2)
	local up = Vector3.yAxis
	local function inside(p: Vector3): Vector3
		local m = 4
		return Vector3.new(math.clamp(p.X, min.X + m, max.X - m), p.Y, math.clamp(p.Z, min.Z + m, max.Z - m))
	end
	-- work from the roomiest side of the focus (toward the room's far corner from it, jittered)
	local away = Vector3.new(c.X - focus.X, 0, c.Z - focus.Z)
	if away.Magnitude < 4 then
		local hx, hz = (max.X - min.X) / 2, (max.Z - min.Z) / 2
		away = if hx >= hz then Vector3.xAxis else Vector3.zAxis
		if rng:NextNumber() < 0.5 then
			away = -away
		end
	end
	away = (CFrame.Angles(0, rng:NextNumber(-0.5, 0.5), 0) * away.Unit)
	local side = up:Cross(away).Unit
	local target = focus + up * 3
	local shot = { Kind = kind, Fov = 50 }
	if kind == "Throne" then
		shot.Fov = 46
		shot.From = inside(focus + away * 72) + up * 34
		shot.To = inside(focus + away * 48) + up * 24
		shot.LookFrom = focus + up * 6
		shot.LookTo = focus + up * 11
	elseif kind == "Dolly" then
		shot.From = inside(focus + away * 42) + up * 21
		shot.To = inside(focus + away * 24) + up * 14
		shot.LookFrom = target
		shot.LookTo = target + away * 2
	elseif kind == "Track" then
		shot.From = inside(focus + away * 30 - side * 16) + up * 17
		shot.To = inside(focus + away * 30 + side * 16) + up * 17
		shot.LookFrom = target - side * 4
		shot.LookTo = target + side * 4
	elseif kind == "Orbit" then
		local a0 = math.atan2(away.Z, away.X)
		local dir = if rng:NextNumber() < 0.5 then 1 else -1
		shot.Orbit = { Center = focus, A0 = a0 - dir * 0.35, A1 = a0 + dir * 0.35, Radius = 28, Height = 19, Clamp = inside }
	else -- Crane: from high above down to a low angle
		shot.From = inside(focus + away * 14) + up * 44
		shot.To = inside(focus + away * 30) + up * 15
		shot.LookFrom = focus
		shot.LookTo = target
	end
	return shot
end

-- Slow at both ends, steady through the middle.
local function ease(t: number): number
	local s = (1 - math.cos(math.pi * t)) / 2
	return t * 0.55 + s * 0.45
end

-- A camera at `eye` looking toward `look`, pitched down at least MIN_PITCH.
local function aim(eye: Vector3, look: Vector3): CFrame
	local dir = look - eye
	local flat = Vector3.new(dir.X, 0, dir.Z)
	if flat.Magnitude < 1e-3 then
		return CFrame.lookAt(eye, look, Vector3.zAxis)
	end
	local pitch = math.atan2(-dir.Y, flat.Magnitude)
	if pitch < MIN_PITCH then
		dir = flat.Unit * math.cos(MIN_PITCH) - Vector3.yAxis * math.sin(MIN_PITCH)
	end
	dir = CFrame.Angles(0, FRAME_YAW, 0):VectorToWorldSpace(dir)
	return CFrame.lookAt(eye, eye + dir)
end

local function shotFrame(shot, t: number): CFrame
	local e = ease(math.clamp(t, 0, 1))
	if shot.Orbit then
		local o = shot.Orbit
		local a = o.A0 + (o.A1 - o.A0) * e
		local eye = o.Center + Vector3.new(math.cos(a) * o.Radius, o.Height, math.sin(a) * o.Radius)
		if o.Clamp then
			eye = o.Clamp(eye)
		end
		return aim(eye, o.Center + Vector3.new(0, 3, 0))
	end
	local eye = shot.From:Lerp(shot.To, e)
	local look = shot.LookFrom:Lerp(shot.LookTo, e)
	return aim(eye, look)
end

-- ------------------------------------------------------------------ gui

local function buildGui()
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "MenuBackdrop"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 29 -- just under the menu (30)
	gui.Enabled = false
	local fade = Instance.new("Frame")
	fade.Name = "Fade"
	fade.Size = UDim2.fromScale(1, 1)
	fade.BackgroundColor3 = Color3.new(0, 0, 0)
	fade.BackgroundTransparency = 0
	fade.BorderSizePixel = 0
	fade.ZIndex = 5
	fade.Parent = gui
	-- cinematic edges: a dark wash top and bottom
	for _, top in { true, false } do
		local band = Instance.new("Frame")
		band.AnchorPoint = Vector2.new(0, if top then 0 else 1)
		band.Position = UDim2.fromScale(0, if top then 0 else 1)
		band.Size = UDim2.fromScale(1, 0.22)
		band.BackgroundColor3 = Color3.fromRGB(6, 5, 10)
		band.BorderSizePixel = 0
		band.ZIndex = 1
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = if top then 90 else -90
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		})
		gradient.Parent = band
		band.Parent = gui
	end
	local caption = Instance.new("Frame")
	caption.Name = "Caption"
	caption.AnchorPoint = Vector2.new(1, 1)
	caption.Position = UDim2.new(1, -48, 1, -40)
	caption.Size = UDim2.fromOffset(520, 64)
	caption.BackgroundTransparency = 1
	caption.ZIndex = 2
	caption.Parent = gui
	local realm = Instance.new("TextLabel")
	realm.Name = "Realm"
	realm.BackgroundTransparency = 1
	realm.Size = UDim2.new(1, 0, 0, 18)
	realm.Font = Enum.Font.GothamBold
	realm.TextSize = 14
	realm.TextColor3 = Color3.fromRGB(255, 196, 120)
	realm.TextXAlignment = Enum.TextXAlignment.Right
	realm.TextTransparency = 1
	realm.ZIndex = 2
	realm.Parent = caption
	local room = Instance.new("TextLabel")
	room.Name = "Room"
	room.BackgroundTransparency = 1
	room.Position = UDim2.fromOffset(0, 20)
	room.Size = UDim2.new(1, 0, 0, 34)
	room.Font = Enum.Font.GothamBlack
	room.TextSize = 30
	room.TextColor3 = Color3.fromRGB(240, 234, 255)
	room.TextXAlignment = Enum.TextXAlignment.Right
	room.TextTransparency = 1
	room.TextStrokeColor3 = Color3.fromRGB(10, 8, 18)
	room.TextStrokeTransparency = 1
	room.ZIndex = 2
	room.Parent = caption
	gui.Parent = player:WaitForChild("PlayerGui")
	state.Gui = gui
	state.Fade = fade
	state.CaptionRealm = realm
	state.CaptionRoom = room
end

-- ------------------------------------------------------------------ build

local function build()
	state.Building = true
	local realms = realmsWithKit()
	if #realms == 0 then
		state.Building = false
		return
	end
	local rng = Random.new()
	local realmId = realms[rng:NextInteger(1, #realms)]
	local trials = trialsShared()
	local dungeons = trials and trials:FindFirstChild("Dungeons")
	local index = requireOptional(dungeons and dungeons:FindFirstChild("Index")) or {}
	local ids = index[realmId] or {}
	local layout = nil
	if #ids > 0 then
		layout = requireOptional(dungeons:FindFirstChild(ids[rng:NextInteger(1, #ids)]))
	end
	if type(layout) ~= "table" or type(layout.Pieces) ~= "table" then
		state.Building = false
		return
	end
	local kitData = requireOptional(dungeons:FindFirstChild("Kit_" .. realmId)) or {}
	local kit = kitFolder(realmId) :: Instance
	local realms2 = requireOptional(trials:FindFirstChild("Realms"))
	local realmDef = realms2 and realms2.Realms and realms2.Realms[realmId]
	state.Realm = realmId
	state.RealmName = string.upper(if realmDef and realmDef.Name then realmDef.Name else realmId)

	local rooms = pickRooms(layout, rng)
	local boxes = {}
	for _, room in rooms do
		table.insert(boxes, {
			Min = v3(room.Bounds.Min) - Vector3.new(ROOM_PAD, 0, ROOM_PAD),
			Max = v3(room.Bounds.Max) + Vector3.new(ROOM_PAD, 0, ROOM_PAD),
		})
	end

	local folder = Instance.new("Folder")
	folder.Name = "MenuBackdrop"
	state.Folder = folder
	local pieces = Instance.new("Folder")
	pieces.Name = "Pieces"
	pieces.Parent = folder
	folder.Parent = workspace

	-- a dark ground under everything, so the gaps between the built rooms read as darkness, not sky
	local bMin, bMax = v3(layout.Bounds and layout.Bounds.Min or { -500, 0, -500 }), v3(layout.Bounds and layout.Bounds.Max or { 500, 0, 500 })
	local ground = Instance.new("Part")
	ground.Name = "Void"
	ground.Size = Vector3.new(math.abs(bMax.X - bMin.X) + 1200, 1, math.abs(bMax.Z - bMin.Z) + 1200)
	ground.Position = ORIGIN + Vector3.new((bMin.X + bMax.X) / 2, -1.6, (bMin.Z + bMax.Z) / 2)
	ground.Color = Color3.fromRGB(8, 7, 10)
	ground.Material = Enum.Material.SmoothPlastic
	cosmetic(ground, false)
	ground.Parent = folder

	local glowColors = REALM_GLOW[realmId] or REALM_GLOW.Necropolis
	local count = 0
	for _, p in layout.Pieces do
		local at = Vector3.new(tonumber(p[2]) or 0, tonumber(p[3]) or 0, tonumber(p[4]) or 0)
		if not inAny(boxes, at) then
			continue
		end
		local template = kit:FindFirstChild(p[1])
		if not template then
			continue
		end
		local info = kitData[p[1]]
		local glow = nil
		if info and (info.Glow or info.Kind == "glow") then
			glow = glowColors[p[1]] or glowColors.Default
		end
		local cf = CFrame.new(ORIGIN + at) * CFrame.Angles(0, math.rad(tonumber(p[5]) or 0), 0)
		placePiece(template, info, cf, tonumber(p[6]) or 1, glow, pieces)
		count += 1
		if count % CHUNK == 0 then
			task.wait()
		end
	end

	-- lights (the layout's own; switched by distance to the camera)
	local lights = Instance.new("Folder")
	lights.Name = "Lights"
	lights.Parent = folder
	for _, l in layout.Lights or {} do
		local at = Vector3.new(tonumber(l[1]) or 0, tonumber(l[2]) or 0, tonumber(l[3]) or 0)
		if not inAny(boxes, at) then
			continue
		end
		local anchor = Instance.new("Part")
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.Transparency = 1
		cosmetic(anchor, false)
		anchor.Position = ORIGIN + at
		local light = Instance.new("PointLight")
		light.Range = math.clamp(tonumber(l[4]) or 24, 4, 60)
		light.Color = Color3.new(tonumber(l[5]) or 1, tonumber(l[6]) or 0.6, tonumber(l[7]) or 0.3)
		light.Brightness = (tonumber(l[8]) or 2) * 1.6 -- brighter than in a run: the menu has no hero light
		light.Enabled = false
		light.Shadows = false
		light.Parent = anchor
		anchor.Parent = lights
		table.insert(state.Lights, light)
	end

	-- the boss throne (for the boss shot and the boss)
	local throne: Vector3? = nil
	local throneYaw = 0
	for _, m in layout.Markers or {} do
		if m[1] == "BossThrone" then
			throne = ORIGIN + Vector3.new(tonumber(m[2]) or 0, tonumber(m[3]) or 0, tonumber(m[4]) or 0)
			throneYaw = tonumber(m[5]) or 0
		end
	end

	-- posed mobs
	local mobs, bossId = realmMobs(realmId)
	local mobFolder = Instance.new("Folder")
	mobFolder.Name = "Mobs"
	mobFolder.Parent = folder
	local focus: { [any]: { Vector3 } } = {}
	local function addFocus(room, p: Vector3)
		focus[room] = focus[room] or {}
		table.insert(focus[room], p)
	end
	local function roomOf(p: Vector3): any
		for _, room in rooms do
			local mn, mx = ORIGIN + v3(room.Bounds.Min), ORIGIN + v3(room.Bounds.Max)
			if p.X >= mn.X and p.X <= mx.X and p.Z >= mn.Z and p.Z <= mx.Z then
				return room
			end
		end
		return nil
	end
	-- choice rooms: the shrine, the fountain and the stall at the marker, as a run places them
	for _, m in layout.Markers or {} do
		if m[1] == "Choice" then
			local at = ORIGIN + Vector3.new(tonumber(m[2]) or 0, tonumber(m[3]) or 0, tonumber(m[4]) or 0)
			local room = roomOf(at)
			if room then
				local yaw = CFrame.Angles(0, math.rad(tonumber(m[5]) or 0), 0)
				local right = yaw.RightVector
				for i, pieceId in CHOICE_PIECES do
					local template = kit:FindFirstChild(pieceId)
					if template then
						local offset = if i == 1 then Vector3.zero elseif i == 2 then right * 16 else -right * 16
						placePiece(template, kitData[pieceId], CFrame.new(at + offset) * yaw, 1, nil, pieces)
					end
				end
				addFocus(room, at)
			end
		end
	end
	if throne then
		local room = roomOf(throne)
		if room then
			addFocus(room, throne)
		end
	end
	-- key lights on the set pieces (the throne, each choice room), so the shots that frame them aren't dark
	local function keyLight(at: Vector3, color: Color3, range: number, brightness: number)
		local anchor = Instance.new("Part")
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.Transparency = 1
		cosmetic(anchor, false)
		anchor.Position = at
		local light = Instance.new("PointLight")
		light.Range = range
		light.Color = color
		light.Brightness = brightness
		light.Enabled = false
		light.Parent = anchor
		anchor.Parent = lights
		table.insert(state.Lights, light)
	end
	for room, points in focus do
		for _, p in points do
			local c = ORIGIN + v3(room.Center)
			local toward = Vector3.new(c.X - p.X, 0, c.Z - p.Z)
			toward = if toward.Magnitude > 1 then toward.Unit else Vector3.zAxis
			if room.Kind == "Boss" then
				keyLight(p + toward * 16 + Vector3.new(0, 18, 0), Color3.fromRGB(255, 190, 130), 46, 2.4)
			else
				keyLight(p + toward * 8 + Vector3.new(0, 12, 0), Color3.fromRGB(255, 205, 150), 32, 1.6)
			end
		end
	end
	for _, room in rooms do
		local c = ORIGIN + v3(room.Center)
		if room.Kind == "Boss" and bossId and throne then
			local facing = CFrame.Angles(0, math.rad(throneYaw), 0).LookVector
			poseMob(bossId, Vector3.new(throne.X, ORIGIN.Y, throne.Z), facing, mobFolder)
		elseif (room.Kind == "Combat" or room.Kind == "Elite") and #mobs > 0 and room.MobSpawns then
			local spawns = table.clone(room.MobSpawns)
			local n = math.min(if room.Kind == "Elite" then 1 else rng:NextInteger(2, 4), #spawns)
			for i = 1, n do
				local spot = ORIGIN + v3(table.remove(spawns, rng:NextInteger(1, #spawns)))
				local toCenter = c - spot
				local facing = if toCenter.Magnitude > 2 then toCenter else Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1))
				local extra = nil
				if room.Kind == "Elite" then
					extra = { Elite = "Molten", MobScale = 1.6 }
				end
				poseMob(mobs[rng:NextInteger(1, #mobs)], Vector3.new(spot.X, ORIGIN.Y, spot.Z), facing, mobFolder, extra)
				addFocus(room, Vector3.new(spot.X, ORIGIN.Y, spot.Z))
			end
		end
	end

	-- shots, in path order
	local kindIndex = rng:NextInteger(1, #SHOT_KINDS)
	for _, room in rooms do
		local kind
		if room.Kind == "Boss" and throne then
			kind = "Throne"
		else
			kind = SHOT_KINDS[kindIndex]
			kindIndex = kindIndex % #SHOT_KINDS + 1
		end
		local points = focus[room]
		local f = ORIGIN + v3(room.Center)
		if points and #points > 0 then
			local sum = Vector3.zero
			for _, p in points do
				sum += p
			end
			f = sum / #points
		end
		local shot = makeShot(room, kind, rng, Vector3.new(f.X, ORIGIN.Y, f.Z))
		shot.Title = titleFor(room, rng, bossId)
		table.insert(state.Shots, shot)
	end
	state.Built = #state.Shots > 0
	state.Building = false
end

-- ------------------------------------------------------------------ runtime

local function dungeonLighting(): any
	local folder = script.Parent:FindFirstChild("Trials")
	return requireOptional(folder and folder:FindFirstChild("DungeonLighting"))
end

local function updateLights(camPos: Vector3, dt: number)
	state.LightClock += dt
	if state.LightClock < 0.4 then
		return
	end
	state.LightClock = 0
	local list = {}
	for _, light in state.Lights do
		local part = light.Parent :: BasePart
		table.insert(list, { Light = light, D = (part.Position - camPos).Magnitude })
	end
	table.sort(list, function(a, b)
		return a.D < b.D
	end)
	for i, e in list do
		local on = i <= LIGHT_COUNT
		if e.Light.Enabled ~= on then
			e.Light.Enabled = on
		end
		local shadows = i <= SHADOW_COUNT
		if e.Light.Shadows ~= shadows then
			e.Light.Shadows = shadows
		end
	end
end

local function setCaption(alpha: number)
	if state.CaptionRealm and state.CaptionRoom then
		state.CaptionRealm.TextTransparency = alpha
		state.CaptionRoom.TextTransparency = alpha
		state.CaptionRoom.TextStrokeTransparency = 0.4 + alpha * 0.6
	end
end

local function nextShot()
	state.ShotIndex = state.ShotIndex % #state.Shots + 1
	state.ShotTime = 0
	local shot = state.Shots[state.ShotIndex]
	if state.CaptionRealm and state.CaptionRoom then
		state.CaptionRealm.Text = state.RealmName
		state.CaptionRoom.Text = shot.Title or ""
	end
end

-- The camera override while the menu is up.
function MenuBackdrop.Shot(dt: number): (CFrame, number)
	if not state.Built then
		return state.LastCamera, 50
	end
	if state.ShotIndex == 0 then
		nextShot()
	end
	state.ShotTime += dt
	if state.ShotTime >= SHOT_TIME then
		nextShot()
	end
	local t = state.ShotTime
	local shot = state.Shots[state.ShotIndex]
	-- fade through black at the cut
	local fade = 0
	if t < FADE_TIME then
		fade = 1 - t / FADE_TIME
	elseif t > SHOT_TIME - FADE_TIME then
		fade = (t - (SHOT_TIME - FADE_TIME)) / FADE_TIME
	end
	if state.Fade then
		state.Fade.BackgroundTransparency = 1 - fade
	end
	-- caption: in after the cut, out before the next
	local captionIn = math.clamp((t - 1.0) / 0.6, 0, 1) * math.clamp((SHOT_TIME - 1.4 - t) / 0.6, 0, 1)
	setCaption(1 - captionIn)
	local frame = shotFrame(shot, t / SHOT_TIME)
	state.LastCamera = frame
	updateLights(frame.Position, dt)
	return frame, shot.Fov
end

function MenuBackdrop.Show()
	if state.Showing then
		return
	end
	state.Showing = true
	if not state.Gui then
		buildGui()
	end
	if state.Gui then
		state.Gui.Enabled = true
	end
	if state.Fade then
		state.Fade.BackgroundTransparency = 0
	end
	if not state.Built and not state.Building then
		task.spawn(function()
			local ok, err = pcall(build)
			if not ok then
				warn("[MenuBackdrop] " .. tostring(err))
				state.Building = false
			end
			if state.Built and state.Showing then
				state.ShotIndex = 0
				local lighting = dungeonLighting()
				if lighting then
					lighting.Enter(state.Realm, "menu")
				end
			end
		end)
	elseif state.Built then
		state.ShotIndex = 0
		local lighting = dungeonLighting()
		if lighting then
			lighting.Enter(state.Realm, "menu")
		end
	end
end

function MenuBackdrop.Hide()
	if not state.Showing then
		return
	end
	state.Showing = false
	if state.Gui then
		state.Gui.Enabled = false
	end
	for _, light in state.Lights do
		light.Enabled = false
	end
	local lighting = dungeonLighting()
	if lighting then
		lighting.Leave("menu")
	end
end

function MenuBackdrop.IsReady(): boolean
	return state.Built
end

return MenuBackdrop
