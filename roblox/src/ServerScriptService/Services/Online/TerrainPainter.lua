--!strict
-- Pantheon Online ground painter (visual polish step 3, "terrain and ground"). Not a service (no Start):
-- WorldService calls Paint right after it has laid a zone's terrain fill list. It repaints the terrain's materials,
-- never its shape (occupancy only changes in the Smooth bevel at drops), so walkable ground, collision footprints,
-- NPCs, camps and story objects stay exactly where the zone module put them. The rules are per zone, in
-- Shared/Online/ZoneGround (Slots / Remap / Crisp / Warp / Edge / Vary / Steep / Smooth). Only default terrain
-- materials are written (see ZoneGround's header for why not custom material slots).
--
-- How it works (voxel resolution 4, the zone's Region plus PAD studs, from Below voxels under the floor to Above
-- over it):
--   1. Survey: every column's top solid voxel, its surface height and its top material, read chunk by chunk into
--      flat maps (so the rules below see the original neighbours across chunk seams).
--   2. Paint, chunk by chunk (Read/WriteVoxelChannels, SolidMaterial + SolidOccupancy; liquid is left alone):
--        floor columns (top voxel = the floor's top voxel): Remap, then noise Warp for soft materials (the material
--        is taken from a neighbour up to Warp.Amp studs away, which frays straight and round fill edges), then the
--        Edge band beside crisp paving, then Vary patches (noise above a threshold, or thin ridges for veins); the
--        top two voxels get the result;
--        raised columns (cliffs, dunes, mesas): Steep faces (drop >= Ratio voxels per voxel) take the Steep
--        material on every exposed voxel, gentler tops get Remap + Vary;
--        any exposed side 3+ voxels above its lowest neighbour (island rims, deep pits) takes the Steep material;
--        Smooth: a floor top voxel beside a drop is bevelled (3x3 occupancy average), so rotated river, canal and
--        shore fills lose their 4-stud stair steps.
-- Cost: about 1-2 s of server work per zone (measured on the Outskirts, the largest), spread over frames on a
-- 12 ms budget; nothing on the client.
--
-- API: TerrainPainter.Paint(zone) -> (columns painted, seconds). zone = WorldService's zone record (Id, FloorY,
-- Region { Center, HalfSizeX, HalfSizeZ }).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ZoneGround = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("ZoneGround")) :: any

local RES = 4
local CHUNK = 48 -- columns per chunk side
local PAD = 170 -- studs painted past the playable Region (the backdrop the camera still sees)
local AIR = Enum.Material.Air
local WATER = Enum.Material.Water
local CHANNELS = { "SolidMaterial", "SolidOccupancy" }

local TerrainPainter = {}

local function fbm(x: number, z: number, seed: number): number
	return math.noise(x, z, seed * 0.173 + 0.5) + 0.5 * math.noise(x * 2.03, z * 2.03, seed * 0.173 + 7.25)
end

local function round(x: number): number
	return math.floor(x + 0.5)
end

function TerrainPainter.Paint(zone: any): (number, number)
	local started = os.clock()
	local cfg = ZoneGround.Get(zone.Id)
	if not cfg then
		return 0, 0
	end
	local terrain = workspace.Terrain
	local function mat(name: string?): Enum.Material?
		if not name then
			return nil
		end
		local resolved = ZoneGround.Resolve(zone.Id, name)
		local ok, material = pcall(function()
			return (Enum.Material :: any)[resolved]
		end)
		return if ok and material then material else nil
	end
	local function set(t: { [string]: any }?): { [Enum.Material]: boolean }
		local out = {}
		for name in t or {} do
			local m = mat(name)
			if m then
				out[m] = true
			end
		end
		return out
	end

	local crisp = set(cfg.Crisp)
	local remap: { [Enum.Material]: Enum.Material } = {}
	for from, to in cfg.Remap or {} do
		local a, b = mat(from), mat(to)
		if a and b then
			remap[a] = b
		end
	end
	local vary: { [Enum.Material]: { any } } = {}
	for name, rules in cfg.Vary or {} do
		local m = mat(name)
		if m then
			local list = {}
			for _, r in rules do
				local s = mat(r.Slot)
				if s then
					table.insert(list, { Slot = s, Scale = r.Scale or 80, Above = r.Above, Ridge = r.Ridge, Seed = r.Seed or 0 })
				end
			end
			vary[m] = list
		end
	end
	local warpAmp = if cfg.Warp then (cfg.Warp.Amp or 12) / RES else 0
	local warpScale = if cfg.Warp then cfg.Warp.Scale or 70 else 70
	local edgeMat = if cfg.Edge then mat(cfg.Edge.Slot) else nil
	local edgeWidth = if cfg.Edge then math.clamp(cfg.Edge.Width or 1, 1, 2) else 1
	local edgeInto = if cfg.Edge and cfg.Edge.Into then set(cfg.Edge.Into) else nil
	local steepMat = if cfg.Steep then mat(cfg.Steep.Slot) else nil
	local steepRatio = if cfg.Steep then cfg.Steep.Ratio or 1.15 else math.huge
	local steepKeep = set(cfg.Steep and cfg.Steep.Keep)
	steepKeep[WATER] = true
	local smooth = cfg.Smooth == true

	-- the painted box, on the voxel grid
	local region = zone.Region
	local center: Vector3 = region.Center
	local x0 = math.floor((center.X - region.HalfSizeX - PAD) / RES) * RES
	local x1 = math.ceil((center.X + region.HalfSizeX + PAD) / RES) * RES
	local z0 = math.floor((center.Z - region.HalfSizeZ - PAD) / RES) * RES
	local z1 = math.ceil((center.Z + region.HalfSizeZ + PAD) / RES) * RES
	local floorTop = round((zone.FloorY - 2) / RES) * RES -- the ground's top face (FloorY sits 2 studs over it)
	local below = math.max(tonumber(cfg.Below) or 3, 2)
	local above = tonumber(cfg.Above) or 24
	local yMin, yMax = floorTop - below * RES, floorTop + above * RES
	local fy = below -- the floor's top voxel, 1-based from yMin
	local NX, NZ = (x1 - x0) // RES, (z1 - z0) // RES

	-- 1. survey
	local TOP = table.create(NX * NZ, 0) :: { number }
	local H = table.create(NX * NZ, 0) :: { number }
	local MAT = table.create(NX * NZ, AIR) :: { Enum.Material }
	-- yields on a time budget (about 12 ms of work per frame), not after every chunk: a frame per chunk alone cost
	-- the Outskirts 5 s of idle waiting
	local lastYield = os.clock()
	local function chunks(fn: (number, number, number, number) -> ())
		for ci = 0, NX - 1, CHUNK do
			for ck = 0, NZ - 1, CHUNK do
				fn(ci, ck, math.min(CHUNK, NX - ci), math.min(CHUNK, NZ - ck))
				if os.clock() - lastYield > 0.012 then
					task.wait()
					lastYield = os.clock()
				end
			end
		end
	end
	local function regionOf(ci: number, ck: number, cw: number, cd: number): Region3
		return Region3.new(Vector3.new(x0 + ci * RES, yMin, z0 + ck * RES), Vector3.new(x0 + (ci + cw) * RES, yMax, z0 + (ck + cd) * RES))
	end
	chunks(function(ci, ck, cw, cd)
		local v = terrain:ReadVoxelChannels(regionOf(ci, ck, cw, cd), RES, CHANNELS) :: any
		local mats, occ = v.SolidMaterial, v.SolidOccupancy
		local ny = v.Size.Y
		for i = 1, cw do
			local mi, oi = mats[i], occ[i]
			local base = (ci + i - 1) * NZ + ck
			for k = 1, cd do
				for y = ny, 1, -1 do
					local o = oi[y][k]
					if o > 0.02 then
						TOP[base + k] = y
						H[base + k] = (y - 1) + o
						MAT[base + k] = mi[y][k]
						break
					end
				end
			end
		end
	end)

	local function at(gi: number, gk: number): number
		gi = math.clamp(gi, 1, NX)
		gk = math.clamp(gk, 1, NZ)
		return (gi - 1) * NZ + gk
	end
	local function floorMat(g: number): Enum.Material
		local m = MAT[g]
		return remap[m] or m
	end
	local function varied(m: Enum.Material, wx: number, wz: number): Enum.Material
		local rules = vary[m]
		if rules then
			for _, r in rules do
				local n = fbm(wx / r.Scale, wz / r.Scale, r.Seed)
				if (r.Ridge and math.abs(n) < r.Ridge) or (r.Above and n > r.Above) then
					return r.Slot
				end
			end
		end
		return m
	end

	-- the floor material of a floor column, after Remap, Warp, Edge and Vary
	local function paintFloor(gi: number, gk: number, wx: number, wz: number): Enum.Material
		local g = at(gi, gk)
		local m = floorMat(g)
		if crisp[m] then
			return varied(m, wx, wz) -- built paving keeps its edges but may still wear in patches
		end
		if warpAmp > 0 then
			local nx = fbm(wx / warpScale, wz / warpScale, 1)
			local nz = fbm(wx / warpScale + 31.7, wz / warpScale - 12.3, 2)
			local s = at(gi + round(nx * warpAmp * 1.6), gk + round(nz * warpAmp * 1.6))
			if TOP[s] == fy then
				local sm = floorMat(s)
				if sm ~= AIR and sm ~= WATER and not crisp[sm] then
					m = sm
				end
			end
		end
		if edgeMat and (edgeInto == nil or edgeInto[m]) then
			local w = edgeWidth + (if math.noise(wx / 23, wz / 23, 5.5) > 0.2 then 1 else 0)
			for di = -w, w do
				for dk = -w, w do
					local n = at(gi + di, gk + dk)
					if TOP[n] == fy and crisp[floorMat(n)] then
						return edgeMat
					end
				end
			end
		end
		return varied(m, wx, wz)
	end

	-- 2. paint
	local painted = 0
	chunks(function(ci, ck, cw, cd)
		local reg = regionOf(ci, ck, cw, cd)
		local v = terrain:ReadVoxelChannels(reg, RES, CHANNELS) :: any
		local mats, occ = v.SolidMaterial, v.SolidOccupancy
		local changed = false
		for i = 1, cw do
			local gi = ci + i
			local wx = x0 + (gi - 0.5) * RES
			local mi, oi = mats[i], occ[i]
			for k = 1, cd do
				local gk = ck + k
				local g = (gi - 1) * NZ + gk
				local t = TOP[g]
				if t > 0 then
					local wz = z0 + (gk - 0.5) * RES
					local h = H[g]
					local nE, nW, nN, nS = at(gi + 1, gk), at(gi - 1, gk), at(gi, gk + 1), at(gi, gk - 1)
					local hE, hW, hN, hS = H[nE], H[nW], H[nN], H[nS]
					if t == fy then
						local m = paintFloor(gi, gk, wx, wz)
						if mi[t][k] ~= m then
							mi[t][k] = m
							changed = true
						end
						if t > 1 and oi[t - 1][k] > 0.02 and mi[t - 1][k] ~= m then
							mi[t - 1][k] = m
						end
						painted += 1
						-- the bevel at a drop: average the floor-layer fill of the 3x3 round this column
						if smooth and (TOP[nE] < fy or TOP[nW] < fy or TOP[nN] < fy or TOP[nS] < fy) then
							local sum = 0
							for di = -1, 1 do
								for dk = -1, 1 do
									local n = at(gi + di, gk + dk)
									if TOP[n] >= fy then
										sum += math.clamp(H[n] - (fy - 1), 0, 1)
									end
								end
							end
							local o = math.min(oi[t][k], math.max(sum / 9, 0.3))
							if math.abs(o - oi[t][k]) > 0.01 then
								oi[t][k] = o
								changed = true
							end
						end
					elseif t > fy then
						local drop = math.max(h - hE, h - hW, h - hN, h - hS)
						local topMat = MAT[g]
						if steepMat and drop >= steepRatio and not steepKeep[topMat] then
							for y = fy, t do
								local here = mi[y][k]
								if oi[y][k] > 0.02 and here ~= steepMat and not steepKeep[here] then
									if y == t or hE < y - 0.5 or hW < y - 0.5 or hN < y - 0.5 or hS < y - 0.5 then
										mi[y][k] = steepMat
										changed = true
									end
								end
							end
						else
							local m = varied(remap[topMat] or topMat, wx, wz)
							if m ~= mi[t][k] then
								mi[t][k] = m
								changed = true
							end
						end
						painted += 1
					end
					-- deep exposed sides under the top (island rims, deep pits): the Steep material
					if steepMat and t >= fy then
						local low = math.min(hE, hW, hN, hS)
						if h - low >= 3 then
							for y = math.max(1, round(low) + 1), math.min(t - 1, fy) do
								local here = mi[y][k]
								if oi[y][k] > 0.02 and here ~= steepMat and not steepKeep[here] then
									mi[y][k] = steepMat
									changed = true
								end
							end
						end
					end
				end
			end
		end
		if changed then
			terrain:WriteVoxelChannels(reg, RES, { SolidMaterial = mats, SolidOccupancy = occ })
		end
	end)
	return painted, os.clock() - started
end

return TerrainPainter
