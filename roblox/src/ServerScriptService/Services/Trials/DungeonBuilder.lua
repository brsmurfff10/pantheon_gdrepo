-- Builds a Trials run's dungeon at runtime from a layout module (roblox/TRIALS.md "Layout format"), at the run's own
-- offset (run slot k's layout origin at X = RunOriginX + RunSpacing * k), and answers the spatial questions
-- TrialService and the bots ask about it.
--
-- Workspace.Trials.Run_<id>            attributes Dungeon = true, RunId, LayoutId, Realm, Origin (Vector3)
--   Floor      walkable slabs (layout Floors + one invisible safety slab under the whole layout); not collision for
--              ArenaQuery (like Arena.Floor)
--   Collision  invisible boxes (layout Collision, raised to BarrierHeight when tall), the gate colliders and the
--              runtime-placed props' kit collision; tagged "TrialsCollision" so ArenaQuery's dash / projectile /
--              movement-validation casts include it
--   Pieces     kit MeshParts (or fallback parts): floors, overlays, low walls, props
--   Tall       walls, arches, pillars and other tall visuals (attribute Fade = true): DungeonController fades the ones
--              between the camera and the local character
--   Gates      one Model per gate (attributes GateId, From, To, State = "Open"|"Closed"|"Sealed", Kind = the fork reward
--              kind or "", OpenDepth, Plate); its visual parts carry BaseCFrame (the raised pose)
--   Decor      marker props (choice-room shrine / fountain / shop stall), downed marks, greybox braziers
--   Lights     one invisible anchor per layout light with a PointLight (attribute DungeonLight); only the MaxLights most
--              useful ones start Enabled (in fight / choice / boss rooms first); DungeonController switches the ones
--              near the local player on and the rest off, locally
--
-- Kit: ReplicatedStorage.VfxMeshes.Dungeon.<Realm>.<pieceId> (a MeshPart, or a Model of them) and its data module
-- Shared/Trials/Dungeons/Kit_<Realm> (per piece Kind, Cells, Size, Offset, Tris, Glow, local Collision / Lights /
-- Children / Floors). Studio's Import 3D re-centres a MeshPart on its bounding box; Offset is that centre relative to the
-- ground-centre pivot, so a clone gets PivotOffset = CFrame.new(-Offset) before PivotTo. Glow pieces render Neon. A
-- piece missing from the kit becomes a plain part of its Kit Size (else sized from its id: floor_2x2, wall, pillar...).
-- With no kit folder at all, or a layout with Greybox = true, the dungeon is drawn greybox: visible floor slabs and
-- collision boxes in the necropolis palette, kit-sized boxes for lights / flames / collision-less props, braziers at
-- the lights of layouts without light pieces, props at the markers.
--
-- Markers with a meaning: "BossThrone" (the boss's spawn, room.BossSpot / BossFacing), "ForkSign_<GateId>" (that
-- gate's reward sign spot, gate.Sign), "Choice" (one per choice room: the kit's shrine_0 / fountain_0 / shop_stall_0
-- all stand there, one on the marker and two beside it; room.ChoiceSpots = { [Shop|Fountain|Shrine] = Vector3 }), "StartStairs" (decor only). Anything else goes to
-- RealmBuilder.BuildMarker (Shop / Fountain / Shrine / Throne / Brazier / Obelisk / Palm).
--
-- Building yields (task.wait) every ChunkSize instances so a run start doesn't hitch the server. `cancelled()` is
-- polled at each yield; when it returns true the build errors with "cancelled" (the caller pcalls and cleans up).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local RealmBuilder = require(script.Parent.RealmBuilder)

local settings = Config.Trials
local Palette = RealmBuilder.Palette

local DungeonBuilder = {}

DungeonBuilder.CollisionTag = RealmBuilder.CollisionTag
DungeonBuilder.RunOriginX = settings.RunOriginX
DungeonBuilder.RunSpacing = 3000 -- studs between run slots (layouts are up to ~1500 studs across)
DungeonBuilder.BarrierHeight = 50 -- tall collision reaches this high, so nothing leaps a wall
DungeonBuilder.MaxLights = 40 -- PointLights Enabled on the server (the client manages its own near the player)
DungeonBuilder.ChunkSize = 320
DungeonBuilder.PlateOffset = 6 -- studs from a gate's centre to its vote plate, on the From side
DungeonBuilder.ChoiceSpacing = 16 -- studs from a choice room's centre prop to the two beside it
DungeonBuilder.KindColors = RealmBuilder.KindColors
DungeonBuilder.GetRoot = RealmBuilder.GetRoot
DungeonBuilder.MarkDowned = RealmBuilder.MarkDowned

local FLOOR_Y = settings.FloorY
local FIGHT_KINDS = { Combat = true, Elite = true, Boss = true }
DungeonBuilder.FightKinds = FIGHT_KINDS

local GLOW_COLOR = Color3.fromRGB(255, 150, 60)
-- Per realm: the colour its glow pieces burn (every Kind = "glow" piece of a listed realm glows, flagged or not), and
-- per-piece exceptions. Necropolis keeps the orange default.
local REALM_GLOW = {
	Asphodel = { Default = Color3.fromRGB(90, 235, 200) }, -- teal soul fire
	Yomi = {
		Default = Color3.fromRGB(120, 170, 255), -- blue onibi / ghost fire
		lantern_paper_0 = Color3.fromRGB(255, 170, 90), -- warm paper lanterns
	},
}
-- the choice-room props (kit piece, RealmBuilder fallback marker name, the choice it stands for)
local CHOICE_PROPS = {
	{ Piece = "shop_stall_0", Marker = "Shop", Choice = "Shop" },
	{ Piece = "fountain_0", Marker = "Fountain", Choice = "Fountain" },
	{ Piece = "shrine_0", Marker = "Shrine", Choice = "Shrine" },
}

----------------------------------------------------------------------------------------------------
-- Layouts and kit data
----------------------------------------------------------------------------------------------------

local layoutCache: { [string]: any } = {}

local function dungeonsFolder(): Instance?
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local trials = shared and shared:FindFirstChild("Trials")
	return trials and trials:FindFirstChild("Dungeons")
end

-- The layout module `id` (Shared/Trials/Dungeons/<id>), or nil when it is missing or broken.
function DungeonBuilder.LoadLayout(id: any): any?
	if type(id) ~= "string" then
		return nil
	end
	local cached = layoutCache[id]
	if cached ~= nil then
		return if cached then cached else nil
	end
	local folder = dungeonsFolder()
	local module = folder and folder:FindFirstChild(id)
	if not module or not module:IsA("ModuleScript") then
		return nil -- not cached: it may still arrive (Rojo sync in Studio)
	end
	local ok, result = pcall(require, module)
	if not ok or type(result) ~= "table" or type(result.Rooms) ~= "table" or #result.Rooms == 0 then
		warn(`[DungeonBuilder] layout {id} could not be used: {if ok then "no Rooms" else result}`)
		layoutCache[id] = false
		return nil
	end
	result.Id = result.Id or id
	layoutCache[id] = result
	return result
end

local kitCache: { [string]: any } = {}

-- The realm's kit data (Shared/Trials/Dungeons/Kit_<Realm>): { [pieceId] = { Kind, Size, Offset, Glow, Collision?, ... } }.
function DungeonBuilder.LoadKitData(realm: any): { [string]: any }
	local name = "Kit_" .. tostring(realm)
	local cached = kitCache[name]
	if cached then
		return cached
	end
	local folder = dungeonsFolder()
	local module = folder and folder:FindFirstChild(name)
	local data = {}
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			data = result
		else
			warn(`[DungeonBuilder] {name} could not be loaded: {result}`)
		end
	end
	local glow = REALM_GLOW[tostring(realm)]
	if glow then
		local patched = {}
		for pieceId, info in data do
			if type(info) == "table" and (info.Glow or info.Kind == "glow") then
				info = table.clone(info)
				info.Glow = true
				info.GlowColor = info.GlowColor or glow[pieceId] or glow.Default
			end
			patched[pieceId] = info
		end
		data = patched
	end
	kitCache[name] = data
	return data
end

-- The layout ids a realm can use: its Layouts list, plus whatever Dungeons/Index lists for it (a { [realmId] = {ids} }
-- map, { Layouts = {ids} }, or a plain list); only those present are returned.
function DungeonBuilder.LayoutIds(realm: any): { string }
	local ids, seen = {}, {}
	local function add(id: any)
		if type(id) == "string" and not seen[id] then
			seen[id] = true
			table.insert(ids, id)
		end
	end
	for _, id in (realm and realm.Layouts) or {} do
		add(id)
	end
	local folder = dungeonsFolder()
	local indexModule = folder and folder:FindFirstChild("Index")
	if indexModule and indexModule:IsA("ModuleScript") then
		local ok, index = pcall(require, indexModule)
		if ok and type(index) == "table" then
			local realmId = realm and realm.Id
			local list = (realmId and index[realmId]) or index.Layouts or index
			if type(list) == "table" then
				for _, v in ipairs(list) do
					add(v)
				end
			end
		end
	end
	local present = {}
	for _, id in ids do
		if id ~= "Index" and string.sub(id, 1, 4) ~= "Kit_" and DungeonBuilder.LoadLayout(id) then
			table.insert(present, id)
		end
	end
	return present
end

-- A layout for `realm` (random among those present), else its FallbackLayout (Test_Mini).
function DungeonBuilder.PickLayout(realm: any, rng: Random?): any?
	local ids = DungeonBuilder.LayoutIds(realm)
	if #ids > 0 then
		local pick = ids[(rng or Random.new()):NextInteger(1, #ids)]
		return DungeonBuilder.LoadLayout(pick)
	end
	return DungeonBuilder.LoadLayout((realm and realm.FallbackLayout) or "Test_Mini")
end

----------------------------------------------------------------------------------------------------
-- Small helpers
----------------------------------------------------------------------------------------------------

local function v3(t: any, default: Vector3?): Vector3
	if typeof(t) == "Vector3" then
		return t
	end
	if type(t) ~= "table" then
		return default or Vector3.zero
	end
	return Vector3.new(tonumber(t[1] or t.x or t.X) or 0, tonumber(t[2] or t.y or t.Y) or 0, tonumber(t[3] or t.z or t.Z) or 0)
end

local function yawCFrame(degrees: any): CFrame
	return CFrame.Angles(0, math.rad(tonumber(degrees) or 0), 0)
end

local function folder(name: string, parent: Instance): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function setVisualProps(part: BasePart, castShadow: boolean)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = castShadow
end

local TALL_WORDS = { "wall", "pillar", "column", "arch", "statue", "obelisk", "colossus", "pylon", "door", "gate", "tower" }
local FLOOR_WORDS = { "floor", "tile", "ground", "rug", "carpet", "step", "stair", "dais", "sand" }

local function hasWord(lower: string, words: { string }): boolean
	for _, word in words do
		if string.find(lower, word, 1, true) then
			return true
		end
	end
	return false
end

-- The fallback part size of a piece nobody has data for, from its id.
local function fallbackSize(lower: string): (Vector3, boolean)
	local nx, nz = string.match(lower, "(%d+)x(%d+)")
	local cells = Vector3.new(tonumber(nx) or 1, 1, tonumber(nz) or 1)
	if hasWord(lower, FLOOR_WORDS) then
		local height = if string.find(lower, "step", 1, true) or string.find(lower, "stair", 1, true) or string.find(lower, "dais", 1, true) then 2 else 0.4
		return Vector3.new(cells.X * 9, height, cells.Z * 9), false
	elseif string.find(lower, "wall", 1, true) then
		return Vector3.new(cells.X * 9, 12, 3), true
	elseif hasWord(lower, { "pillar", "column", "obelisk", "pylon" }) then
		return Vector3.new(5, 12, 5), true
	elseif hasWord(lower, TALL_WORDS) then
		return Vector3.new(6, 10, 6), true
	end
	return Vector3.new(3, 3, 3), false
end

-- Whether a piece fades between camera and player, from its kit Kind (else its id and height).
local function isTall(lower: string, info: any?, height: number): boolean
	local kind = info and info.Kind
	if kind == "wall" or kind == "door" then
		return true
	elseif kind == "floor" or kind == "overlay" or kind == "wall_low" or kind == "glow" or kind == "light" then
		return false
	elseif kind == "prop" or kind == "marker" then
		return height > 6
	end
	return not hasWord(lower, FLOOR_WORDS) and (height > 5 or hasWord(lower, TALL_WORDS))
end

----------------------------------------------------------------------------------------------------
-- Build
----------------------------------------------------------------------------------------------------

local function findKit(realm: any): Instance?
	local meshes = ReplicatedStorage:FindFirstChild("VfxMeshes")
	local dungeon = meshes and meshes:FindFirstChild("Dungeon")
	return dungeon and type(realm) == "string" and dungeon:FindFirstChild(realm) or nil
end

local function regionOf(min: Vector3, max: Vector3, pad: number, extra: { [string]: any }?)
	local center = Vector3.new((min.X + max.X) / 2, FLOOR_Y, (min.Z + max.Z) / 2)
	local region = {
		Center = center,
		FloorY = FLOOR_Y,
		HalfSizeX = math.abs(max.X - min.X) / 2 + pad,
		HalfSizeZ = math.abs(max.Z - min.Z) / 2 + pad,
		CornerCut = 0,
		WallHeight = 12,
		BarrierHeight = DungeonBuilder.BarrierHeight,
		MaxRootHeightAboveFloor = 8,
		Trials = true,
	}
	for k, value in extra or {} do
		region[k] = value
	end
	return region
end

-- Clones a kit piece (MeshPart or Model) with its ground-centre pivot at `cf`, scaled. `info` (kit data) gives the
-- MeshPart's bounding-box Offset from that pivot. Returns the instance and its parts.
local function clonePiece(template: Instance, cf: CFrame, scale: number, info: any?): (Instance?, { BasePart })
	local clone = template:Clone()
	local parts: { BasePart } = {}
	if clone:IsA("BasePart") then
		if scale ~= 1 then
			clone.Size *= scale
		end
		if info and info.Offset then
			clone.PivotOffset = CFrame.new(-v3(info.Offset) * scale)
		elseif scale ~= 1 then
			local pivot = clone.PivotOffset
			clone.PivotOffset = CFrame.new(pivot.Position * scale) * pivot.Rotation
		end
		clone:PivotTo(cf)
		table.insert(parts, clone)
	elseif clone:IsA("Model") then
		if scale ~= 1 then
			pcall(function()
				clone:ScaleTo(clone:GetScale() * scale)
			end)
		end
		clone:PivotTo(cf)
		for _, d in clone:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(parts, d)
			end
		end
	else
		clone:Destroy()
		return nil, parts
	end
	if info and info.Glow then
		for _, part in parts do
			part.Material = Enum.Material.Neon
			part.Color = if typeof(info.GlowColor) == "Color3" then info.GlowColor else GLOW_COLOR
		end
	end
	return clone, parts
end

-- A plain part standing in for a piece: its kit Size / Offset when known, else sized from its id.
local function fallbackPart(pieceId: string, info: any?, cf: CFrame, scale: number, parent: Instance): (BasePart, boolean)
	local lower = string.lower(pieceId)
	local size, tall, center
	if info and info.Size then
		size = v3(info.Size) * scale
		center = cf * CFrame.new(v3(info.Offset) * scale)
		tall = isTall(lower, info, size.Y)
	else
		size, tall = fallbackSize(lower)
		size *= scale
		center = cf * CFrame.new(0, size.Y / 2, 0)
	end
	local glow = info and info.Glow
	local kind = info and info.Kind
	local part = RealmBuilder.MakeDecor({
		Name = pieceId,
		Size = Vector3.new(math.max(size.X, 0.2), math.max(size.Y, 0.2), math.max(size.Z, 0.2)),
		CFrame = center,
		Material = if glow then Enum.Material.Neon else Enum.Material.Sandstone,
		Color = if glow then (if typeof(info.GlowColor) == "Color3" then info.GlowColor else GLOW_COLOR)
			elseif kind == "floor" or kind == "overlay" or hasWord(lower, FLOOR_WORDS) then Palette.Sand
			elseif kind == "light" then Palette.Gold
			elseif tall then Palette.Sandstone
			else Palette.SandstoneDark,
		CastShadow = tall,
	}, parent)
	return part, tall
end

-- Adds a kit piece's local collision boxes (piece frame `cf`) to the dungeon's Collision folder.
local function addKitCollision(info: any?, cf: CFrame, collision: Instance)
	for _, c in (info and info.Collision) or {} do
		local size = Vector3.new(tonumber(c[4]) or 2, tonumber(c[5]) or 2, tonumber(c[6]) or 2)
		RealmBuilder.MakePart({
			Name = "PropCollision",
			Size = size,
			CFrame = cf * CFrame.new(tonumber(c[1]) or 0, tonumber(c[2]) or 0, tonumber(c[3]) or 0) * yawCFrame(c[7]),
			Transparency = 1,
			CanTouch = false,
			CastShadow = false,
		}, collision)
	end
end

-- The bars of a gate without a kit piece: a bronze portcullis filling the gate box (centred at the gate's ground
-- centre `cf`).
local function fallbackGate(cf: CFrame, size: Vector3, parent: Instance): { BasePart }
	local parts = {}
	local count = math.max(2, math.floor(size.X / 2.4))
	for i = 1, count do
		local x = -size.X / 2 + (i - 0.5) * size.X / count
		table.insert(parts, RealmBuilder.MakeDecor({
			Name = "GateBar",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(size.Y, 0.9, 0.9),
			CFrame = cf * CFrame.new(x, size.Y / 2, 0) * CFrame.Angles(0, 0, math.rad(90)),
			Material = Enum.Material.Metal,
			Color = Palette.Bronze,
			CastShadow = true,
		}, parent))
	end
	for _, y in { 0.6, size.Y * 0.55, size.Y - 0.5 } do
		table.insert(parts, RealmBuilder.MakeDecor({
			Name = "GateBeam",
			Size = Vector3.new(size.X, 0.8, math.max(size.Z * 0.6, 0.8)),
			CFrame = cf * CFrame.new(0, y, 0),
			Material = Enum.Material.Metal,
			Color = Palette.Gold,
		}, parent))
	end
	return parts
end

-- Builds `layout` for run `runId` in slot `slot`. Yields. Returns the dungeon record:
--   { RunId, Slot, Layout, LayoutId, Realm, Origin, Greybox, Folder, Floor, Collision, Pieces, Tall, Gates (folder),
--     Decor, Region (the whole layout; Nav = { Nodes = {Vector3}, Adjacent = {{index}} }),
--     Rooms = { [id] = room }, RoomList = { room }, GateList = { gate }, GateById = { [id] = gate }, StartId,
--     FloorRects = { {Min, Max} }, Markers = { {Name, CFrame} } }
--   room = { Id, Kind, Name, Min, Max, Boxes = { {Min, Max} }, Center, PlayerSpawns {Vector3}, MobSpawns {Vector3},
--            Gates {ids}, RewardSpot, Next {ids}, Prev {ids}, Region, BossSpot?, BossFacing?, ChoiceSpots? }
--   gate = { Id, From, To, CFrame, Center, Size, State, Model, Collider, Visuals {BasePart}, OpenDepth, Plate,
--            PlateRadius, Normal, Sign? }
function DungeonBuilder.Build(runId: number, slot: number, layout: any, cancelled: (() -> boolean)?): any
	assert(type(layout) == "table" and type(layout.Rooms) == "table", "DungeonBuilder.Build: no layout")
	local origin = Vector3.new(DungeonBuilder.RunOriginX + DungeonBuilder.RunSpacing * slot, FLOOR_Y, 0)
	local realm = layout.Realm or "Necropolis"
	local kit = findKit(realm)
	local kitData = DungeonBuilder.LoadKitData(realm)
	local greybox = layout.Greybox == true or kit == nil
	local rng = Random.new(runId * 7919 + slot)

	local budget = 0
	local function spend(n: number)
		budget += n
		if budget >= DungeonBuilder.ChunkSize then
			budget = 0
			task.wait()
			if cancelled and cancelled() then
				error("cancelled")
			end
		end
	end
	local function world(t: any): Vector3
		return origin + v3(t)
	end

	RealmBuilder.DestroyRun(runId)
	local runFolder = Instance.new("Folder")
	runFolder.Name = `Run_{runId}`
	runFolder:SetAttribute("Dungeon", true)
	runFolder:SetAttribute("RunId", runId)
	runFolder:SetAttribute("LayoutId", tostring(layout.Id))
	runFolder:SetAttribute("Realm", tostring(realm))
	runFolder:SetAttribute("Origin", origin)
	local floorFolder = folder("Floor", runFolder)
	local collision = folder("Collision", runFolder)
	local piecesFolder = folder("Pieces", runFolder)
	local tallFolder = folder("Tall", runFolder)
	local gatesFolder = folder("Gates", runFolder)
	local decor = folder("Decor", runFolder)
	local lightsFolder = folder("Lights", runFolder)
	runFolder.Parent = RealmBuilder.GetRoot()
	CollectionService:AddTag(collision, DungeonBuilder.CollisionTag)

	local bounds = layout.Bounds or {}
	local bMin, bMax = world(bounds.Min or { -200, -5, -200 }), world(bounds.Max or { 200, 40, 200 })

	local dungeon = {
		RunId = runId,
		Slot = slot,
		Layout = layout,
		LayoutId = tostring(layout.Id),
		Realm = realm,
		Origin = origin,
		Greybox = greybox,
		Folder = runFolder,
		Floor = floorFolder,
		Collision = collision,
		Pieces = piecesFolder,
		Tall = tallFolder,
		Gates = gatesFolder,
		Decor = decor,
		Region = nil :: any,
		Rooms = {},
		RoomList = {},
		GateList = {},
		GateById = {},
		StartId = nil :: string?,
		FloorRects = {},
		Markers = {},
		Min = bMin,
		Max = bMax,
	}

	-- rooms (records only)
	local function box(minT: any, maxT: any): any
		local a, b = world(minT), world(maxT)
		return {
			Min = Vector3.new(math.min(a.X, b.X), math.min(a.Y, b.Y), math.min(a.Z, b.Z)),
			Max = Vector3.new(math.max(a.X, b.X), math.max(a.Y, b.Y), math.max(a.Z, b.Z)),
		}
	end
	for i, r in layout.Rooms do
		local id = tostring(r.Id or `R{i}`)
		local center = world(r.Center or { 0, 0, 0 })
		local rb = r.Bounds or {}
		local whole = if rb.Min and rb.Max then box(rb.Min, rb.Max) else { Min = center - Vector3.new(20, 5, 20), Max = center + Vector3.new(20, 30, 20) }
		local boxes = {}
		for _, b in r.Boxes or {} do
			if b.Min and b.Max then
				table.insert(boxes, box(b.Min, b.Max))
			end
		end
		if #boxes == 0 then
			boxes = { whole }
		end
		local area = 0
		for _, b in boxes do
			area += (b.Max.X - b.Min.X) * (b.Max.Z - b.Min.Z)
		end
		local spawns, mobSpawns = {}, {}
		for _, p in r.PlayerSpawns or {} do
			table.insert(spawns, world(p))
		end
		for _, p in r.MobSpawns or {} do
			table.insert(mobSpawns, world(p))
		end
		local nextIds = {}
		for _, n in r.Next or {} do
			table.insert(nextIds, tostring(n))
		end
		local gateIds = {}
		for _, g in r.Gates or {} do
			table.insert(gateIds, tostring(g))
		end
		local room = {
			Id = id,
			Kind = tostring(r.Kind or "Corridor"),
			Name = r.Name,
			Min = whole.Min,
			Max = whole.Max,
			Boxes = boxes,
			Area = area,
			Center = Vector3.new(center.X, FLOOR_Y, center.Z),
			PlayerSpawns = spawns,
			MobSpawns = mobSpawns,
			Gates = gateIds,
			RewardSpot = if r.RewardSpot then world(r.RewardSpot) else nil,
			Next = nextIds,
			Prev = {},
			-- mobs are leashed to the room's whole footprint; its walls and gates keep them out of the corridors
			Region = regionOf(whole.Min, whole.Max, 0, { RunId = runId, RoomId = id }),
			BossSpot = nil :: Vector3?,
			BossFacing = nil :: Vector3?,
			ChoiceSpots = nil :: { [string]: Vector3 }?,
		}
		dungeon.Rooms[id] = room
		table.insert(dungeon.RoomList, room)
		if room.Kind == "Start" and dungeon.StartId == nil then
			dungeon.StartId = id
		end
	end
	for _, room in dungeon.RoomList do
		for _, n in room.Next do
			local nextRoom = dungeon.Rooms[n]
			if nextRoom then
				table.insert(nextRoom.Prev, room.Id)
			end
		end
	end
	if dungeon.StartId == nil then
		dungeon.StartId = dungeon.RoomList[1].Id
	end

	-- floors
	for _, f in layout.Floors or {} do
		local center = world({ f[1], f[2], f[3] })
		local size = Vector3.new(math.max(tonumber(f[4]) or 9, 0.2), math.max(tonumber(f[5]) or 1, 0.2), math.max(tonumber(f[6]) or 9, 0.2))
		RealmBuilder.MakePart({
			Name = "Floor",
			Size = size,
			CFrame = CFrame.new(center),
			Material = Enum.Material.Sandstone,
			Color = if greybox and #dungeon.FloorRects % 2 == 1 then Palette.SandDark else Palette.Sand,
			Transparency = if greybox then 0 else 1,
			CanTouch = false,
			CastShadow = false,
		}, floorFolder)
		table.insert(dungeon.FloorRects, { Min = center - size / 2, Max = center + size / 2 })
		spend(1)
	end
	-- the safety slab: nothing falls out of the world through a gap in the floor pieces
	RealmBuilder.MakePart({
		Name = "SafetyFloor",
		Size = Vector3.new(bMax.X - bMin.X + 40, 2, bMax.Z - bMin.Z + 40),
		CFrame = CFrame.new((bMin.X + bMax.X) / 2, FLOOR_Y - 1.05, (bMin.Z + bMax.Z) / 2),
		Transparency = 1,
		CanTouch = false,
		CastShadow = false,
	}, floorFolder)

	-- collision (and its greybox visuals)
	for _, c in layout.Collision or {} do
		local center = world({ c[1], c[2], c[3] })
		local size = Vector3.new(tonumber(c[4]) or 3, tonumber(c[5]) or 12, tonumber(c[6]) or 3)
		local yaw = yawCFrame(c[7])
		local bottom = center.Y - size.Y / 2
		local tall = size.Y >= 6
		local height = if tall then math.max(size.Y, DungeonBuilder.BarrierHeight) else size.Y
		RealmBuilder.MakePart({
			Name = "Wall",
			Size = Vector3.new(size.X, height, size.Z),
			CFrame = CFrame.new(center.X, bottom + height / 2, center.Z) * yaw,
			Transparency = 1,
			CanTouch = false,
			CastShadow = false,
		}, collision)
		if greybox then
			local visual = RealmBuilder.MakeDecor({
				Name = if tall then "WallBlock" else "LowBlock",
				Size = size,
				CFrame = CFrame.new(center) * yaw,
				Material = Enum.Material.Sandstone,
				Color = Palette.Sandstone,
				CastShadow = tall,
			}, if tall then tallFolder else piecesFolder)
			if tall then
				visual:SetAttribute("Fade", true)
			end
		end
		spend(if greybox then 2 else 1)
	end

	-- markers that other parts read (fork signs, boss spot), before the gates and rooms use them
	local signs = {}
	for _, m in layout.Markers or {} do
		local name = m[1]
		if type(name) == "string" then
			local cf = CFrame.new(world({ m[2], m[3], m[4] })) * yawCFrame(m[5])
			table.insert(dungeon.Markers, { Name = name, CFrame = cf })
			local gateId = string.match(name, "^ForkSign_(.+)$")
			if gateId then
				signs[gateId] = cf.Position
			end
		end
	end

	-- gates (their pieces are not in Pieces: spawned here from Gates[i].Piece)
	for i, g in layout.Gates or {} do
		local id = tostring(g.Id or `G{i}`)
		local center = world({ g[1], g[2], g[3] })
		local size = Vector3.new(tonumber(g[4]) or 27, tonumber(g[5]) or 12, tonumber(g[6]) or 2)
		local yaw = yawCFrame(g[7])
		local ground = CFrame.new(center.X, center.Y - size.Y / 2, center.Z) * yaw
		local height = math.max(size.Y, DungeonBuilder.BarrierHeight)
		local collider = RealmBuilder.MakePart({
			Name = `Gate_{id}`,
			Size = Vector3.new(size.X, height, math.max(size.Z, 2)),
			CFrame = ground * CFrame.new(0, height / 2, 0),
			Transparency = 1,
			CanTouch = false,
			CastShadow = false,
			CanCollide = false,
			CanQuery = false,
		}, collision)
		collider:SetAttribute("GateId", id)
		local model = Instance.new("Model")
		model.Name = `Gate_{id}`
		model:SetAttribute("GateId", id)
		model:SetAttribute("From", tostring(g.From or ""))
		model:SetAttribute("To", tostring(g.To or ""))
		model:SetAttribute("State", "Open")
		model:SetAttribute("Kind", "")
		local pieceInfo = type(g.Piece) == "string" and kitData[g.Piece] or nil
		local visualHeight = if pieceInfo and pieceInfo.Size then v3(pieceInfo.Size).Y else size.Y
		local depth = math.max(visualHeight, size.Y) + 1
		model:SetAttribute("OpenDepth", depth)
		local visuals: { BasePart } = {}
		local template = (not greybox) and kit and type(g.Piece) == "string" and kit:FindFirstChild(g.Piece) or nil
		if template then
			local clone, parts = clonePiece(template, ground, 1, pieceInfo)
			if clone then
				clone.Parent = model
				for _, part in parts do
					setVisualProps(part, true)
					table.insert(visuals, part)
				end
			end
		end
		if #visuals == 0 then
			visuals = fallbackGate(ground, size, model)
		end
		for _, part in visuals do
			part:SetAttribute("BaseCFrame", part.CFrame)
		end
		model.Parent = gatesFolder
		-- the vote plate: on the From side, a few studs out from the gate
		local normal = flat(ground.LookVector)
		normal = if normal.Magnitude > 0.01 then normal.Unit else Vector3.zAxis
		local fromRoom = dungeon.Rooms[tostring(g.From or "")]
		local sideSign = 1
		if fromRoom then
			sideSign = if (fromRoom.Center - center):Dot(normal) >= 0 then 1 else -1
		end
		local plate = Vector3.new(center.X, FLOOR_Y, center.Z) + normal * sideSign * DungeonBuilder.PlateOffset
		local gate = {
			Id = id,
			From = tostring(g.From or ""),
			To = tostring(g.To or ""),
			CFrame = ground,
			Center = Vector3.new(center.X, FLOOR_Y, center.Z),
			Size = size,
			State = "Open",
			Model = model,
			Collider = collider,
			Visuals = visuals,
			OpenDepth = depth,
			Plate = plate,
			PlateRadius = math.clamp(size.X / 2, 4, 10),
			Normal = normal * sideSign, -- points from the gate into the From room
			Sign = signs[id],
		}
		dungeon.GateById[id] = gate
		table.insert(dungeon.GateList, gate)
		model:SetAttribute("Plate", plate)
		DungeonBuilder.SetGate(dungeon, id, "Open")
		spend(#visuals + 2)
	end

	-- pieces
	local explicitInk = false
	local lightPieces = false
	for _, p in layout.Pieces or {} do
		if type(p[1]) == "string" then
			if string.sub(p[1], -4) == "_Ink" then
				explicitInk = true
			end
			local info = kitData[p[1]]
			if info and (info.Kind == "light" or info.Lights) then
				lightPieces = true
			end
		end
	end
	for _, p in layout.Pieces or {} do
		local pieceId = p[1]
		if type(pieceId) ~= "string" then
			continue
		end
		local lower = string.lower(pieceId)
		local info = kitData[pieceId]
		local cf = CFrame.new(world({ p[2], p[3], p[4] })) * yawCFrame(p[5])
		local scale = tonumber(p[6]) or 1
		if greybox then
			-- greybox draws floors and collision itself; lights, flames and collision-less props come through as
			-- kit-sized boxes, recognisable props without kit data (braziers, obelisks...) as RealmBuilder props
			if info then
				local kind = info.Kind
				if kind == "light" or kind == "glow" or ((kind == "prop" or kind == "marker") and info.Collision == nil) then
					fallbackPart(pieceId, info, cf, scale, piecesFolder)
					spend(1)
				end
			elseif not hasWord(lower, FLOOR_WORDS) and not string.find(lower, "wall", 1, true) and not string.find(lower, "pillar", 1, true) then
				if RealmBuilder.BuildMarker(pieceId, cf, decor, rng) then
					spend(5)
				end
			end
			continue
		end
		local template = kit and kit:FindFirstChild(pieceId)
		if template then
			local clone, parts = clonePiece(template, cf, scale, info)
			if clone then
				local height = if info and info.Size then v3(info.Size).Y * scale else 0
				if height == 0 then
					for _, part in parts do
						height = math.max(height, part.Size.Y)
					end
				end
				local tall = isTall(lower, info, height)
				for _, part in parts do
					setVisualProps(part, tall)
					if tall then
						part:SetAttribute("Fade", true)
					end
				end
				clone.Parent = if tall then tallFolder else piecesFolder
				local ink = (not explicitInk) and kit:FindFirstChild(pieceId .. "_Ink")
				if ink then
					local inkClone, inkParts = clonePiece(ink, cf, scale, kitData[pieceId .. "_Ink"] or info)
					if inkClone then
						for _, part in inkParts do
							setVisualProps(part, false)
							if tall then
								part:SetAttribute("Fade", true)
							end
						end
						inkClone.Parent = if tall then tallFolder else piecesFolder
					end
				end
				spend(#parts)
			end
		elseif string.sub(pieceId, -4) ~= "_Ink" then
			local part, tall = fallbackPart(pieceId, info, cf, scale, piecesFolder)
			if tall then
				part.Parent = tallFolder
				part:SetAttribute("Fade", true)
			end
			spend(1)
		end
	end

	-- room markers: the boss's spot, the choice-room props (one of the three per room, the rooms differing)
	local choiceOrder = table.clone(CHOICE_PROPS)
	for i = #choiceOrder, 2, -1 do
		local j = rng:NextInteger(1, i)
		choiceOrder[i], choiceOrder[j] = choiceOrder[j], choiceOrder[i]
	end
	local choiceIndex = 0
	for _, marker in dungeon.Markers do
		local name, cf = marker.Name, marker.CFrame
		local room = DungeonBuilder.RoomAt(dungeon, cf.Position)
		if name == "BossThrone" then
			if room then
				room.BossSpot = Vector3.new(cf.Position.X, FLOOR_Y, cf.Position.Z)
				room.BossFacing = flat(cf.LookVector)
			end
		elseif name == "Choice" then
			-- all three choices stand in the room (players walk to the one they want): the rolled first one on the
			-- marker, the other two to its sides, each moved to the nearest clear floor in the room
			choiceIndex += 1
			local order = table.clone(choiceOrder)
			for _ = 2, choiceIndex do
				table.insert(order, table.remove(order, 1)) -- rooms differ in which prop has the centre spot
			end
			local right = flat(cf.RightVector)
			right = if right.Magnitude > 0.01 then right.Unit else Vector3.xAxis
			local spots = {}
			for k, prop in order do
				local info = kitData[prop.Piece]
				local size = if info and info.Size then v3(info.Size) else Vector3.new(8, 6, 8)
				local radius = math.max(size.X, size.Z) / 2 + 1.5
				local at = Vector3.new(cf.Position.X, FLOOR_Y, cf.Position.Z)
				if k > 1 then
					local want = at + right * (if k == 2 then 1 else -1) * DungeonBuilder.ChoiceSpacing
					at = if room then DungeonBuilder.ClearPointNear(dungeon, want, radius, room) else want
				end
				local ground = CFrame.new(at) * cf.Rotation
				local template = (not greybox) and kit and kit:FindFirstChild(prop.Piece)
				local placed = false
				if template then
					local clone, parts = clonePiece(template, ground, 1, info)
					if clone then
						for _, part in parts do
							setVisualProps(part, true)
						end
						clone.Parent = decor
						placed = true
					end
				end
				if not placed then
					RealmBuilder.BuildMarker(prop.Marker, ground, decor, rng)
				end
				addKitCollision(info, ground, collision)
				spots[prop.Choice] = at
			end
			if room then
				room.ChoiceSpots = spots
			end
		elseif name == "StartStairs" or string.match(name, "^ForkSign_") then
			-- decor only / read by the gates above
		else
			local template = (not greybox) and kit and kit:FindFirstChild(name)
			if template then
				local clone, parts = clonePiece(template, cf, 1, kitData[name])
				if clone then
					for _, part in parts do
						setVisualProps(part, true)
					end
					clone.Parent = decor
				end
			else
				RealmBuilder.BuildMarker(name, cf, decor, rng)
			end
		end
		spend(6)
	end

	-- lights: every layout light gets an anchor; the most useful MaxLights start Enabled (fight, choice and boss rooms
	-- first), the client lights the ones near its player
	local lightList = {}
	for i, l in layout.Lights or {} do
		local at = world({ l[1], l[2], l[3] })
		local room = DungeonBuilder.RoomAt(dungeon, at)
		local rank = if room and (FIGHT_KINDS[room.Kind] or room.Kind == "Choice") then 3 elseif room and room.Kind == "Start" then 2 else 1
		table.insert(lightList, { Data = l, At = at, Rank = rank, Order = i })
	end
	table.sort(lightList, function(a, b)
		if a.Rank ~= b.Rank then
			return a.Rank > b.Rank
		end
		return a.Order < b.Order
	end)
	-- spread the enabled ones over the rooms rather than all in the first
	local perRoomEnabled = {}
	local enabled = 0
	for _, entry in lightList do
		local l = entry.Data
		local at = entry.At
		local r, gc, b = tonumber(l[5]) or 255, tonumber(l[6]) or 138, tonumber(l[7]) or 40
		if r > 1 or gc > 1 or b > 1 then
			r, gc, b = r / 255, gc / 255, b / 255
		end
		local color = Color3.new(math.clamp(r, 0, 1), math.clamp(gc, 0, 1), math.clamp(b, 0, 1))
		if greybox and not lightPieces then
			local scale = math.clamp((at.Y - FLOOR_Y) / 3.5, 0.7, 1.6)
			RealmBuilder.Brazier(Vector3.new(at.X, FLOOR_Y, at.Z), scale, decor, false)
		end
		local room = DungeonBuilder.RoomAt(dungeon, at)
		local roomKey = if room then room.Id else "?"
		local inRoom = perRoomEnabled[roomKey] or 0
		local on = enabled < DungeonBuilder.MaxLights and entry.Rank >= 2 and inRoom < 4
		local anchor = RealmBuilder.MakeDecor({ Name = "Light", Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(at), Transparency = 1 }, lightsFolder)
		local light = RealmBuilder.AddLight(anchor, color, math.clamp(tonumber(l[4]) or 24, 4, 60), tonumber(l[8]) or 2)
		light.Enabled = on
		light:SetAttribute("DungeonLight", true)
		if on then
			enabled += 1
			perRoomEnabled[roomKey] = inRoom + 1
		end
		spend(if greybox and not lightPieces then 4 else 1)
	end

	-- the walk graph (world space, adjacency lists); generated from rooms and gates when the layout has none
	local nodes, adjacent = {}, {}
	local nav = layout.Nav
	if type(nav) == "table" and type(nav.Nodes) == "table" and #nav.Nodes > 0 then
		for i, n in nav.Nodes do
			nodes[i] = world(n)
			adjacent[i] = {}
		end
		for _, e in nav.Edges or {} do
			local a, b = tonumber(e[1]), tonumber(e[2])
			if a and b and nodes[a] and nodes[b] and a ~= b then
				table.insert(adjacent[a], b)
				table.insert(adjacent[b], a)
			end
		end
	else
		local index = {}
		for _, room in dungeon.RoomList do
			table.insert(nodes, room.Center)
			adjacent[#nodes] = {}
			index[room.Id] = #nodes
		end
		local linked = {}
		for _, gate in dungeon.GateList do
			table.insert(nodes, gate.Center)
			local gi = #nodes
			adjacent[gi] = {}
			for _, roomId in { gate.From, gate.To } do
				local ri = index[roomId]
				if ri then
					table.insert(adjacent[gi], ri)
					table.insert(adjacent[ri], gi)
				end
			end
			linked[gate.From .. ">" .. gate.To] = true
		end
		for _, room in dungeon.RoomList do
			for _, n in room.Next do
				if not linked[room.Id .. ">" .. n] and index[n] then
					table.insert(adjacent[index[room.Id]], index[n])
					table.insert(adjacent[index[n]], index[room.Id])
				end
			end
		end
	end

	dungeon.Region = regionOf(bMin, bMax, 4, {
		RunId = runId,
		Dungeon = true,
		Nav = { Nodes = nodes, Adjacent = adjacent },
	})
	return dungeon
end

----------------------------------------------------------------------------------------------------
-- Gates
----------------------------------------------------------------------------------------------------

-- Raises ("Closed" / "Sealed": solid, blocks casts) or lowers ("Open") gate `gateId`. `kind` (optional) is the reward
-- kind its sign shows ("" for none). The visual snaps here; DungeonController animates it on the clients.
function DungeonBuilder.SetGate(dungeon: any, gateId: string, state: string, kind: string?)
	local gate = dungeon and dungeon.GateById[gateId]
	if not gate then
		return
	end
	local open = state == "Open"
	if gate.State ~= state or gate.Initialised == nil then
		gate.Initialised = true
		gate.State = state
		gate.Collider.CanCollide = not open
		gate.Collider.CanQuery = not open
		for _, part in gate.Visuals do
			local base = part:GetAttribute("BaseCFrame")
			if typeof(base) == "CFrame" then
				part.CFrame = if open then base - Vector3.new(0, gate.OpenDepth, 0) else base
			end
		end
		if gate.Model.Parent then
			gate.Model:SetAttribute("State", state)
		end
	end
	if kind ~= nil and gate.Model:GetAttribute("Kind") ~= kind then
		gate.Model:SetAttribute("Kind", kind)
	end
end

----------------------------------------------------------------------------------------------------
-- Queries
----------------------------------------------------------------------------------------------------

-- Whether `position` is inside `room`'s floor boxes (its Bounds when it has none), `pad` studs in from their edges
-- (planar; height loosely).
function DungeonBuilder.InRoom(room: any, position: Vector3, pad: number?): boolean
	if not room then
		return false
	end
	local p = pad or 0
	if position.Y < room.Min.Y - 10 or position.Y > room.Max.Y + 30 then
		return false
	end
	for _, b in room.Boxes or { room } do
		if position.X >= b.Min.X + p and position.X <= b.Max.X - p and position.Z >= b.Min.Z + p and position.Z <= b.Max.Z - p then
			return true
		end
	end
	return false
end

local KIND_PRIORITY = { Boss = 5, Elite = 5, Combat = 5, Choice = 4, Start = 3, Fork = 2, Corridor = 1 }

-- The room `position` stands in (the most specific one when floors overlap at a doorway), or nil.
function DungeonBuilder.RoomAt(dungeon: any, position: Vector3, pad: number?): any?
	local best, bestScore = nil, -math.huge
	for _, room in dungeon.RoomList do
		if DungeonBuilder.InRoom(room, position, pad) then
			local area = room.Area or (room.Max.X - room.Min.X) * (room.Max.Z - room.Min.Z)
			local score = (KIND_PRIORITY[room.Kind] or 1) * 1e7 - area
			if score > bestScore then
				best, bestScore = room, score
			end
		end
	end
	return best
end

local overlapParams: OverlapParams? = nil

-- Whether a body of `radius` fits at `position`: on a floor slab and clear of collision (closed gates count).
function DungeonBuilder.IsClear(dungeon: any, position: Vector3, radius: number): boolean
	local onFloor = false
	if #dungeon.FloorRects > 0 then
		for _, rect in dungeon.FloorRects do
			if position.X >= rect.Min.X + radius and position.X <= rect.Max.X - radius and position.Z >= rect.Min.Z + radius and position.Z <= rect.Max.Z - radius then
				onFloor = true
				break
			end
		end
		if not onFloor then
			-- a body may straddle two slabs (a doorway): its centre on one is enough
			for _, rect in dungeon.FloorRects do
				if position.X >= rect.Min.X and position.X <= rect.Max.X and position.Z >= rect.Min.Z and position.Z <= rect.Max.Z then
					onFloor = true
					break
				end
			end
		end
	else
		onFloor = DungeonBuilder.RoomAt(dungeon, position, radius) ~= nil
	end
	if not onFloor then
		return false
	end
	if not overlapParams then
		overlapParams = OverlapParams.new()
		overlapParams.FilterType = Enum.RaycastFilterType.Include
	end
	local params = overlapParams :: OverlapParams
	params.FilterDescendantsInstances = { dungeon.Collision }
	local hits = workspace:GetPartBoundsInRadius(Vector3.new(position.X, FLOOR_Y + 3, position.Z), radius + 0.5, params)
	return #hits == 0
end

-- The nearest clear point to `position` (searching outward), inside `room` when given; else the room's (or the
-- start's) first spawn.
function DungeonBuilder.ClearPointNear(dungeon: any, position: Vector3, radius: number, room: any?): Vector3
	local flatPos = Vector3.new(position.X, FLOOR_Y, position.Z)
	local function ok(at: Vector3): boolean
		return (room == nil or DungeonBuilder.InRoom(room, at, radius + 1)) and DungeonBuilder.IsClear(dungeon, at, radius)
	end
	if ok(flatPos) then
		return flatPos
	end
	for ring = 1, 10 do
		for i = 0, 11 do
			local angle = math.rad(i * 30 + ring * 7)
			local at = flatPos + Vector3.new(math.cos(angle), 0, math.sin(angle)) * ring * 3
			if ok(at) then
				return at
			end
		end
	end
	local fallbackRoom = room or dungeon.Rooms[dungeon.StartId]
	local spawn = fallbackRoom and (fallbackRoom.PlayerSpawns[1] or fallbackRoom.Center)
	return if spawn then Vector3.new(spawn.X, FLOOR_Y, spawn.Z) else flatPos
end

-- Party spawn point `slot` in `room` (its PlayerSpawns, else clear points round its centre).
function DungeonBuilder.SpawnPoint(dungeon: any, room: any, slot: number): Vector3
	room = room or dungeon.Rooms[dungeon.StartId]
	local spawns = room.PlayerSpawns
	if #spawns > 0 then
		local base = spawns[(slot - 1) % #spawns + 1]
		-- fewer spawns than party members: the extra ones step aside
		local extra = math.floor((slot - 1) / #spawns)
		local offset = if extra > 0 then Vector3.new(extra * 4, 0, 0) else Vector3.zero
		return DungeonBuilder.ClearPointNear(dungeon, base + offset, 1.5, nil)
	end
	local offset = Vector3.new((slot - 2.5) * 5, 0, 6)
	return DungeonBuilder.ClearPointNear(dungeon, room.Center + offset, 1.5, room)
end

function DungeonBuilder.Destroy(dungeon: any?)
	if dungeon and dungeon.Folder then
		dungeon.Folder:Destroy()
	end
end

DungeonBuilder.DestroyRun = RealmBuilder.DestroyRun

return DungeonBuilder
