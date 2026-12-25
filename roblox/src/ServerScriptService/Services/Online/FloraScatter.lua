-- Myth MMO flora planting (environment overhaul, 2026-12-25). Not a service (no Start): WorldService calls Plant once
-- a zone is built and dressed. It fills the whole zone with trees, bushes and rocks from Shared/Online/FloraBiomes:
--
--   1. Survey: one terrain ray per GRID-stud cell over the zone's Region plus a FRAME band outside it, storing the
--      ground material and height (and so where the water is, for the Shore group).
--   2. Plan: per cell and kind (Tree, Bush, Rock) a deterministic roll against the group's density times a cluster
--      noise (groves, thickets and outcrops with clearings between), thinned round mob camps' fight spots, doubled-ish
--      in the frame band. Candidates must clear: the dress blockers (waypoints, camps' pack spots, boss arena, NPCs,
--      stations, quest objects, gathering nodes, secrets, fishing spots, markers), towns (safe zones), exits, roads,
--      collision boxes (buildings, walls, set pieces), water, slopes and steps; and each other (a spatial hash).
--   3. Build: a clone of ReplicatedStorage.VfxMeshes.Flora.<Id> (one MeshPart; Shared/Online/FloraKit gives its pivot
--      offset and footprint) or, before the pack is imported, the procedural stand-in named in FloraBiomes.Fallback
--      (at FloraBiomes.FallbackDensity of the counts). Trees get a trunk collision box, big rocks a body box; bushes
--      go in per-tile Models tagged DecorDetail (hidden on the Low preset by the client).
--
-- Deterministic: every roll comes from the cell's own position and the zone id, so every server plants the same world.
-- Cost: spread over frames on a FRAME_BUDGET; about 1-3 s of server time for the Outskirts (the largest zone).
--
--   FloraScatter.Plant(ctx, place) -> (placed, parts, seconds)   ctx = WorldService's build context (ctx.Zone ...);
--                                                              place(ctx, entry) builds a procedural prop entry

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FloraBiomes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("FloraBiomes")) :: any

local FloraScatter = {}

local GRID = 10 -- studs per survey / plan cell
local FRAME = 80 -- studs of planting outside the playable region (the camera sees past the walls)
local TILE = 128 -- studs per bush Model (DecorDetail hides whole Models)
local FRAME_BUDGET = 0.006 -- seconds of work per frame
local BARRIER = 50 -- collision box height (WorldService's BARRIER: nothing leaps a trunk)
local DETAIL_TAG = "DecorDetail"
local FADE_TAG = "FadeOccluder" -- the client's Occluder fades these when they stand between the camera and the hero
local DENSITY = 1.8 -- overall multiplier on FloraBiomes' densities (tuned from the game camera)
local CAMP_THIN = 42 -- studs round a camp's pack spot where growth thins (the fight needs room and sightlines)

local KINDS = { "Tree", "Bush", "Rock" }
local LIST_OF = { Tree = "Trees", Bush = "Bushes", Rock = "Rocks" }
local SCALE = { Tree = { 0.8, 1.25 }, Bush = { 0.75, 1.3 }, Rock = { 0.6, 1.6 } }
local SPACING = { Tree = 0.85, Bush = 0.7, Rock = 0.8 } -- of the two radii's sum: groves may overlap a little

local floraKitModule: any = nil
local function floraKit(): { [string]: any }
	if floraKitModule == nil then
		floraKitModule = false
		local m = ReplicatedStorage:FindFirstChild("Shared")
		m = m and m:FindFirstChild("Online")
		m = m and m:FindFirstChild("FloraKit")
		if m and m:IsA("ModuleScript") then
			local ok, data = pcall(require, m)
			if ok and type(data) == "table" then
				floraKitModule = data
			end
		end
	end
	return floraKitModule or {}
end

local function templateOf(id: string): BasePart?
	local vfx = ReplicatedStorage:FindFirstChild("VfxMeshes")
	local folder = vfx and vfx:FindFirstChild("Flora")
	local t = folder and folder:FindFirstChild(id)
	return if t and t:IsA("BasePart") then t else nil
end

local function hash(zoneId: string, x: number, z: number, salt: number): number
	local h = 7
	for i = 1, #zoneId do
		h = (h * 31 + string.byte(zoneId, i)) % 1000003
	end
	return (h * 92821 + x * 73856093 + z * 19349663 + salt * 83492791) % 2147483647
end

-- Cluster noise: about 0 in clearings, 1 on average ground, up to ~2.6 in a grove / outcrop.
local function cluster(x: number, z: number, scale: number, seed: number): number
	local n = math.noise(x / scale, z / scale, seed) + 0.45 * math.noise(x / (scale * 0.37), z / (scale * 0.37), seed + 11.3)
	return math.clamp((n + 0.42) * 2.1, 0, 2.6) -- averages about 1 (math.noise sits near 0)
end

function FloraScatter.Plant(ctx: any, place: (any, any) -> (), checks: any): (number, number, number)
	local started = os.clock()
	local zone = ctx.Zone
	local biome = FloraBiomes.Zones[zone.Id]
	if not biome or not zone.Folder or not zone.Region then
		return 0, 0, 0
	end
	local frameStart = os.clock()
	local function spend()
		if os.clock() - frameStart > FRAME_BUDGET then
			task.wait()
			frameStart = os.clock()
		end
	end
	local alive = function(): boolean
		return zone.Folder ~= nil and zone.Folder.Parent ~= nil
	end

	local region = zone.Region
	local cx, cz = region.Center.X, region.Center.Z
	local hx, hz = region.HalfSizeX, region.HalfSizeZ
	local x0, z0 = cx - hx - FRAME, cz - hz - FRAME
	local nx, nz = math.ceil((hx + FRAME) * 2 / GRID), math.ceil((hz + FRAME) * 2 / GRID)
	local floorY = zone.FloorY

	local terrainOnly = RaycastParams.new()
	terrainOnly.FilterType = Enum.RaycastFilterType.Include
	terrainOnly.FilterDescendantsInstances = { workspace.Terrain }
	terrainOnly.IgnoreWater = false

	-- 1. survey ------------------------------------------------------------------------------------------------
	local mat: { [number]: string } = {} -- cell index -> material name ("" no ground)
	local height: { [number]: number } = {}
	local function index(ix: number, iz: number): number
		return iz * nx + ix
	end
	for iz = 0, nz - 1 do
		for ix = 0, nx - 1 do
			local px, pz = x0 + (ix + 0.5) * GRID, z0 + (iz + 0.5) * GRID
			local hit = workspace:Raycast(Vector3.new(px, floorY + 70, pz), Vector3.new(0, -90, 0), terrainOnly)
			local i = index(ix, iz)
			if hit then
				mat[i] = hit.Material.Name
				height[i] = hit.Position.Y
			else
				mat[i] = ""
			end
		end
		spend()
		if not alive() then
			return 0, 0, 0
		end
	end
	local shoreCells = math.ceil(FloraBiomes.SHORE / GRID)
	local function nearWater(ix: number, iz: number): boolean
		for dz = -shoreCells, shoreCells do
			for dx = -shoreCells, shoreCells do
				local jx, jz = ix + dx, iz + dz
				if jx >= 0 and jz >= 0 and jx < nx and jz < nz and mat[index(jx, jz)] == "Water" then
					return true
				end
			end
		end
		return false
	end

	-- 2. plan --------------------------------------------------------------------------------------------------
	local blockers = checks.Blockers(zone, true)
	local campSpots = {}
	for _, camp in zone.CampList or {} do
		for _, spot in camp.Spots or {} do
			table.insert(campSpots, spot)
		end
	end
	local kit = floraKit()
	local meshMode = templateOf("RockBoulder") ~= nil or templateOf("TreeOak") ~= nil
	local densityScale = if meshMode then 1 else FloraBiomes.FallbackDensity

	-- spatial hash of what's planted: { x, z, radius }
	local HASH = 16
	local taken: { [number]: { { number } } } = {}
	local function hkey(x: number, z: number): number
		return math.floor(x / HASH) * 100003 + math.floor(z / HASH)
	end
	local function clearOfTaken(x: number, z: number, radius: number, spacing: number): boolean
		local reach = math.ceil((radius + 8) / HASH)
		local bx, bz = math.floor(x / HASH), math.floor(z / HASH)
		for dx = -reach, reach do
			for dz = -reach, reach do
				local bucket = taken[(bx + dx) * 100003 + (bz + dz)]
				if bucket then
					for _, t in bucket do
						local ddx, ddz = t[1] - x, t[2] - z
						local need = (t[3] + radius) * spacing
						if ddx * ddx + ddz * ddz < need * need then
							return false
						end
					end
				end
			end
		end
		return true
	end
	local function take(x: number, z: number, radius: number)
		local k = hkey(x, z)
		local bucket = taken[k]
		if not bucket then
			bucket = {}
			taken[k] = bucket
		end
		table.insert(bucket, { x, z, radius })
	end

	local function blocked(x: number, z: number, radius: number, kind: string): boolean
		for _, b in blockers do
			local p = b[1]
			local need = radius + b[2]
			local dx, dz = p.X - x, p.Z - z
			if dx * dx + dz * dz < need * need then
				return true
			end
		end
		for _, s in zone.SafeZones or {} do
			local dx, dz = s.Center.X - x, s.Center.Z - z
			local need = s.Radius + radius + 12
			if dx * dx + dz * dz < need * need then
				return true
			end
		end
		if zone.Boss then
			local dx, dz = zone.Boss.Center.X - x, zone.Boss.Center.Z - z
			local need = (zone.Boss.Radius or 50) + radius
			if dx * dx + dz * dz < need * need then
				return true
			end
		end
		local at = Vector3.new(x, floorY, z)
		if checks.InExit(zone, at, radius + 6) or checks.OnRoad(zone, at, radius * 0.6 + 2) then
			return true
		end
		return false
	end

	-- the ground under a footprint: flat (5 terrain hits within a 2-stud spread), dry, gentle
	local function footing(x: number, z: number, radius: number): number?
		local r = math.min(math.max(radius * 0.6, 1.5), 4)
		local lo, hi = math.huge, -math.huge
		for _, o in { { 0, 0 }, { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } } do
			local hit = workspace:Raycast(Vector3.new(x + o[1], floorY + 70, z + o[2]), Vector3.new(0, -90, 0), terrainOnly)
			if not hit or hit.Material == Enum.Material.Water or hit.Normal.Y < 0.8 then
				return nil
			end
			lo = math.min(lo, hit.Position.Y)
			hi = math.max(hi, hit.Position.Y)
		end
		if hi - lo > 2 or lo < floorY - 6 then
			return nil
		end
		return lo
	end

	local function campFactor(x: number, z: number, kind: string): number
		local nearest = math.huge
		for _, spot in campSpots do
			local dx, dz = spot.X - x, spot.Z - z
			nearest = math.min(nearest, dx * dx + dz * dz)
		end
		if nearest >= CAMP_THIN * CAMP_THIN then
			return 1
		end
		local t = math.sqrt(nearest) / CAMP_THIN
		local floor = if kind == "Tree" then 0.08 else if kind == "Rock" then 0.35 else 0.3
		return floor + (1 - floor) * t * t
	end

	local seed = (hash(zone.Id, 0, 0, 1) % 1000) / 37.1
	local cellArea = GRID * GRID / 10000
	local plan = {}
	for iz = 0, nz - 1 do
		for ix = 0, nx - 1 do
			local i = index(ix, iz)
			local m = mat[i]
			local group = biome.Ground[m]
			if m ~= "" and m ~= "Water" and group then
				if biome.Shore and nearWater(ix, iz) then
					group = biome.Shore
				end
				local g = biome.Groups[group]
				if g then
					local r = Random.new(hash(zone.Id, ix, iz, 3))
					local px, pz = x0 + (ix + r:NextNumber()) * GRID, z0 + (iz + r:NextNumber()) * GRID
					local inside = math.abs(px - cx) <= hx and math.abs(pz - cz) <= hz
					for _, kind in KINDS do
						local roll = r:NextNumber()
						local pickRoll = r:NextNumber()
						local scaleRoll = r:NextNumber()
						local yawRoll = r:NextNumber()
						local density = (g.Density :: any)[kind] or 0
						local list = (g :: any)[LIST_OF[kind]]
						if density > 0 and list then
							local c = if kind == "Tree"
								then cluster(px, pz, 150, seed)
								elseif kind == "Rock" then cluster(px, pz, 95, seed + 40)
								else 0.45 + 0.55 * cluster(px, pz, 150, seed) -- understory follows the groves
							local frame = if inside then 1 elseif kind == "Tree" then (biome.Frame or 1.5) else 1.2
							local p = density * DENSITY * cellArea * c * frame * densityScale * campFactor(px, pz, kind)
							if roll < p then
								local id = FloraBiomes.Pick(list, pickRoll)
								if id then
									table.insert(plan, { Id = id, Kind = kind, X = px, Z = pz, ScaleRoll = scaleRoll, Yaw = yawRoll * 360 })
								end
							end
						end
					end
				end
			end
		end
		spend()
	end
	-- trees first (the big shapes claim their ground), then rocks, then bushes fill round them
	local order = { Tree = 1, Rock = 2, Bush = 3 }
	table.sort(plan, function(a, b)
		if order[a.Kind] ~= order[b.Kind] then
			return order[a.Kind] < order[b.Kind]
		end
		return a.X + a.Z * 0.001 < b.X + b.Z * 0.001
	end)

	-- 3. build -------------------------------------------------------------------------------------------------
	local root = zone.Folder:FindFirstChild("Flora")
	if root then
		root:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "Flora"
	local bushTiles: { [number]: Model } = {}
	local function bushTile(x: number, z: number): Model
		local k = math.floor(x / TILE) * 100003 + math.floor(z / TILE)
		local m = bushTiles[k]
		if not m then
			m = Instance.new("Model")
			m.Name = "Bushes"
			CollectionService:AddTag(m, DETAIL_TAG)
			m.Parent = folder
			bushTiles[k] = m
		end
		return m
	end
	local function collision(cf: CFrame, size: Vector3, name: string)
		if not zone.Collision then
			return
		end
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.CanCollide = true
		p.CanTouch = false
		p.CastShadow = false
		p.Transparency = 1
		p.Size = size
		p.CFrame = cf
		p.Parent = zone.Collision
	end

	local placed, parts = 0, 0
	folder.Parent = zone.Folder
	for n, item in plan do
		local id, kind = item.Id, item.Kind
		local range = SCALE[kind]
		local scale = range[1] + (range[2] - range[1]) * item.ScaleRoll
		local info = kit[id]
		-- FloraKit's Radius is the whole footprint (a tree's canopy): it spaces the planting. What must stay clear of
		-- roads, camps, NPCs and buildings is only what stands on the ground: a tree's trunk (canopies may overhang).
		local radius = ((info and info.Radius) or FloraBiomes.DefaultRadius[kind] or 3) * scale
		local trunk = if info and type(info.Trunk) == "number" then info.Trunk * scale else nil
		local foot = if kind == "Tree" then math.max(2.5, (trunk or 1) * 3) else radius
		local space = if kind == "Tree" then radius * 0.62 else radius
		local x, z = item.X, item.Z
		if clearOfTaken(x, z, space, SPACING[kind]) and not blocked(x, z, foot, kind) then
			local ground = footing(x, z, foot)
			if ground and (kind == "Bush" or checks.CollisionFree(zone, Vector3.new(x, floorY, z), foot)) then
				local template = templateOf(id)
				if template then
					local clone = template:Clone()
					local offset = if info and typeof(info.Offset) == "Vector3" then info.Offset else Vector3.new(0, template.Size.Y / 2, 0)
					local tilt = if kind == "Rock" then CFrame.Angles(math.rad((item.ScaleRoll - 0.5) * 10), 0, math.rad((item.ScaleRoll * 7 % 1 - 0.5) * 10)) else CFrame.identity
					local sink = if kind == "Rock" then -0.18 * template.Size.Y * scale else -0.15
					clone.Size = template.Size * scale
					clone.CFrame = CFrame.new(x, ground + sink, z) * CFrame.Angles(0, math.rad(item.Yaw), 0) * tilt * CFrame.new(offset * scale)
					clone.Anchored = true
					clone.CanCollide = false
					clone.CanQuery = false
					clone.CanTouch = false
					clone.CastShadow = kind ~= "Bush" or scale > 1
					clone.Name = id
					clone.Color = FloraBiomes.TintFor(zone.Id, id)
					if kind == "Tree" then
						CollectionService:AddTag(clone, FADE_TAG)
					end
					clone.Parent = if kind == "Bush" then bushTile(x, z) else folder
					parts += 1
				else
					local builder = FloraBiomes.Fallback[id]
					if builder then
						local m = Instance.new("Model")
						m.Name = "Flora_" .. id
						local buildCtx = table.clone(ctx)
						buildCtx.Decor = m
						buildCtx.Tall = m
						buildCtx.Pieces = m
						buildCtx.Rng = Random.new(hash(zone.Id, math.floor(x), math.floor(z), 9))
						local entry = { builder, x - zone.Origin.X, z - zone.Origin.Z, item.Yaw, scale, ground - floorY, nil }
						local ok, err = pcall(place, buildCtx, entry)
						if ok then
							for _, d in m:GetDescendants() do
								if d:IsA("BasePart") then
									parts += 1
								end
							end
							if kind == "Bush" then
								CollectionService:AddTag(m, DETAIL_TAG)
							elseif kind == "Tree" then
								CollectionService:AddTag(m, FADE_TAG)
							end
							m.Parent = folder
						else
							m:Destroy()
							warn(`[FloraScatter] {zone.Id}: {builder} for {id} failed: {err}`)
						end
					end
				end
				-- trunks and big rocks block a walk (the procedural palms add their own box)
				if template and kind == "Tree" then
					local w = math.max(1.4, (trunk or 0.75) * 2.2)
					collision(CFrame.new(x, ground - 2 + BARRIER / 2, z), Vector3.new(w, BARRIER, w), "FloraTrunk")
				elseif template and kind == "Rock" and radius >= 3 then
					local w = radius * 1.3
					collision(CFrame.new(x, ground - 2 + BARRIER / 2, z) * CFrame.Angles(0, math.rad(item.Yaw), 0), Vector3.new(w, BARRIER, w), "FloraRock")
				end
				take(x, z, space)
				placed += 1
			end
		end
		if n % 8 == 0 then
			spend()
			if not alive() then
				return placed, parts, os.clock() - started
			end
		end
	end
	return placed, parts, os.clock() - started
end

-- Legacy swap: the zone modules' own scatter loops and ZoneDress still ask WorldService's Procedural builders for
-- "Rock", "Shrub", "Tuft", "Palm", "Pine", ... (hundreds per zone: block-built cube stacks and ball-on-stick trees).
-- Once the Flora pack is imported those ids draw a mesh of the zone's own kind instead (Rock -> one of the zone's
-- FloraBiomes rocks, Shrub -> its bushes, Tuft -> its grass patches, Palm -> PalmDate, ...); without the pack the
-- original builder runs. Scale factors map each legacy builder's size to the mesh's.
local SWAP: { [string]: { Kind: string, Scale: number, Ids: ((zoneId: string) -> { string })? } } = {
	Rock = { Kind = "Rock", Scale = 0.5 },
	Shrub = { Kind = "Bush", Scale = 0.9 },
	Tuft = { Kind = "Grass", Scale = 0.75 },
	Fern = { Kind = "Grass", Scale = 0.9, Ids = function() return { "GrassFerns" } end },
	Flowers = { Kind = "Grass", Scale = 0.9 },
	Palm = { Kind = "Tree", Scale = 0.5, Ids = function() return { "PalmDate", "PalmDate", "PalmSmall" } end },
	Pine = { Kind = "Tree", Scale = 0.8, Ids = function(z) return if z == "Frostveil" then { "TreePineSnow", "TreePineSnow", "TreePine", "TreePineTall" } else { "TreePine", "TreePineTall" } end },
	OliveTree = { Kind = "Tree", Scale = 0.75, Ids = function() return { "TreeOlive" } end },
	Sakura = { Kind = "Tree", Scale = 0.8, Ids = function() return { "TreeBlossom" } end },
	Cedar = { Kind = "Tree", Scale = 0.75, Ids = function() return { "TreePineTall" } end },
	Cypress = { Kind = "Tree", Scale = 0.85, Ids = function() return { "TreeCypress" } end },
	Maple = { Kind = "Tree", Scale = 0.8, Ids = function() return { "TreeRedMaple", "TreeRedMaple", "TreeBlossom", "TreeGoldenAsh" } end },
	DeadTree = { Kind = "Tree", Scale = 0.8, Ids = function(z)
		return if z == "Asphodel" then { "TreeGhost", "TreeDead" } elseif z == "Gehenna" or z == "Pandemonium" then { "TreeCharred", "TreeDead" } else { "TreeDead" }
	end },
}
local LEGACY_LIST = { Rock = "Rocks", Bush = "Bushes", Grass = "Cover" }

-- The ids a legacy builder may draw in a zone (the union of the zone's FloraBiomes lists for that kind).
local poolCache: { [string]: { string } } = {}
local function poolFor(legacy: string, zoneId: string): { string }
	local key = legacy .. ":" .. zoneId
	local cached = poolCache[key]
	if cached then
		return cached
	end
	local spec = SWAP[legacy]
	local list: { string } = {}
	if spec.Ids then
		list = spec.Ids(zoneId)
	else
		local biome = FloraBiomes.Zones[zoneId]
		local seen = {}
		for _, g in (biome and biome.Groups or {}) do
			for _, p in (g :: any)[LEGACY_LIST[spec.Kind]] or {} do
				local id = p[1]
				if not seen[id] and FloraBiomes.KindOf(id) ~= "Pebbles" and (legacy ~= "Flowers" or FloraBiomes.Fallback[id] == "Flower") then
					seen[id] = true
					table.insert(list, id)
				end
			end
		end
		if #list == 0 and spec.Kind == "Bush" then
			-- no bushes here (Gehenna, Pandemonium): a shrub draws the zone's own ground cover instead of a green bush
			for _, g in (biome and biome.Groups or {}) do
				for _, p in g.Cover or {} do
					if not seen[p[1]] and FloraBiomes.KindOf(p[1]) ~= "Pebbles" then
						seen[p[1]] = true
						table.insert(list, p[1])
					end
				end
			end
		end
		if #list == 0 then
			list = if spec.Kind == "Rock" then { "RockBoulder", "RockPile" } elseif spec.Kind == "Bush" then { "BushHazel" } else { "GrassMeadow" }
		end
	end
	poolCache[key] = list
	return list
end

function FloraScatter.Install(Procedural: { [string]: any })
	for legacy, spec in SWAP do
		local original = Procedural[legacy]
		Procedural[legacy] = function(ctx: any, cf: CFrame, scale: number, options: any?)
			local zone = ctx.Zone
			local pool = poolFor(legacy, zone.Id)
			local at = cf.Position
			local r = Random.new(hash(zone.Id, math.floor(at.X * 3), math.floor(at.Z * 3), 17))
			local id = pool[r:NextInteger(1, #pool)]
			local template = templateOf(id)
			if not template then
				if original then
					return original(ctx, cf, scale, options)
				end
				return
			end
			local info = floraKit()[id]
			local s = scale * spec.Scale * r:NextNumber(0.9, 1.1)
			local clone = template:Clone()
			local offset = if info and typeof(info.Offset) == "Vector3" then info.Offset else Vector3.new(0, template.Size.Y / 2, 0)
			local sink = if spec.Kind == "Rock" then -0.18 * template.Size.Y * s else -0.1
			clone.Size = template.Size * s
			clone.CFrame = CFrame.new(at + Vector3.new(0, sink, 0)) * CFrame.Angles(0, r:NextNumber(0, math.pi * 2), 0) * CFrame.new(offset * s)
			clone.Anchored = true
			clone.CanCollide = false
			clone.CanQuery = false
			clone.CanTouch = false
			clone.CastShadow = spec.Kind ~= "Grass"
			clone.Name = id
			clone.Color = FloraBiomes.TintFor(zone.Id, id)
			if spec.Kind == "Tree" then
				CollectionService:AddTag(clone, FADE_TAG)
				if zone.Collision then
					local w = math.max(1.4, ((info and info.Trunk) or 0.75) * 2.2 * s)
					local p = Instance.new("Part")
					p.Name = "FloraTrunk"
					p.Anchored = true
					p.CanTouch = false
					p.CastShadow = false
					p.Transparency = 1
					p.Size = Vector3.new(w, BARRIER, w)
					p.CFrame = CFrame.new(at.X, zone.FloorY - 2 + BARRIER / 2, at.Z)
					p.Parent = zone.Collision
				end
			end
			clone.Parent = (if spec.Kind == "Tree" then ctx.Tall else nil) or ctx.Decor
		end
	end
end

return FloraScatter
