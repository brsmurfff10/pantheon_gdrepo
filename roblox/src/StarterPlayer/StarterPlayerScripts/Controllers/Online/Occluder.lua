--!strict
-- Fades world props that stand between the isometric camera and your hero (roofs, awnings, walls, arches, colossi), so
-- the hero is never lost behind scenery. Client-only, open world only (InWorld and not InOnlineRun).
--
-- Every FADE_INTERVAL a few rays go from the camera to points on the hero (root, head height, feet); every world part
-- hit that rises above the hero's waist is an occluder. The fade spreads to the occluder's prop group (the nearest
-- Model under workspace.World, so a whole awning or house fades together, not one plank), excluding parts below waist
-- height (floors, rugs, steps). Faded parts tween their LocalTransparencyModifier to FADED and back when clear.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Occluder = {}

local FADED = 0.72
local FADE_SPEED = 6 -- per second toward the target
local FADE_INTERVAL = 0.12
local MAX_HITS = 8
local MAX_GROUP_PARTS = 120

local player = Players.LocalPlayer
local targets: { [BasePart]: number } = {} -- part -> target modifier (FADED while occluding)
local current: { [BasePart]: number } = {}

local function active(): boolean
	return player:GetAttribute("InWorld") == true and player:GetAttribute("InOnlineRun") ~= true
end

local function groupOf(part: BasePart, world: Instance): Instance
	-- the outermost Model under a zone's props: climb while the parent is a Model inside workspace.World
	local node: Instance = part
	local best: Instance = part
	while node.Parent and node.Parent ~= world and node.Parent:IsDescendantOf(world) do
		node = node.Parent
		if node:IsA("Model") then
			best = node
		end
	end
	return best
end

-- A prop group's BaseParts, cached for GROUP_CACHE_TIME (a scan runs ~8x a second and would otherwise walk the same
-- house's descendants every time); re-listed after that so streamed-in parts join. Weak keys: groups that stream out go.
local GROUP_CACHE_TIME = 4
local groupCache: { [Instance]: { At: number, Parts: { BasePart } } } = setmetatable({}, { __mode = "k" }) :: any

local function groupParts(group: Instance): { BasePart }
	local now = os.clock()
	local cached = groupCache[group]
	if cached and now - cached.At < GROUP_CACHE_TIME then
		return cached.Parts
	end
	local list: { BasePart } = {}
	for _, d in group:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(list, d)
		end
	end
	groupCache[group] = { At = now, Parts = list }
	return list
end

local FADE_TAG = "FadeOccluder"
local TAG_RANGE = 70 -- studs (flat) from the hero: tagged occluders farther than this can't hide it from the camera
local boxCache: { [Instance]: any } = setmetatable({}, { __mode = "k" }) :: any

-- Does the segment a -> b pass through the box (cf, half-extents)? Slab test in the box's own space.
local function segmentHitsBox(a: Vector3, b: Vector3, cf: CFrame, half: Vector3): boolean
	local p = cf:PointToObjectSpace(a)
	local d = cf:PointToObjectSpace(b) - p
	local t0, t1 = 0, 1
	for _, axis in { "X", "Y", "Z" } do
		local pa, da, h = (p :: any)[axis], (d :: any)[axis], (half :: any)[axis]
		if math.abs(da) < 1e-6 then
			if pa < -h or pa > h then
				return false
			end
		else
			local u, v = (-h - pa) / da, (h - pa) / da
			if u > v then
				u, v = v, u
			end
			t0, t1 = math.max(t0, u), math.min(t1, v)
			if t0 > t1 then
				return false
			end
		end
	end
	return true
end

local function scan(world: Instance, root: BasePart): { [BasePart]: boolean }
	local camera = workspace.CurrentCamera
	local found: { [BasePart]: boolean } = {}
	if not camera then
		return found
	end
	local waist = root.Position.Y + 0.5
	local origin = camera.CFrame.Position
	for _, offset in { Vector3.new(0, 2.5, 0), Vector3.new(0, 0, 0), Vector3.new(0, -2, 0) } do
		local target = root.Position + offset
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { world }
		local hits: { Instance } = {}
		for _ = 1, MAX_HITS do
			-- Include the world, minus everything already hit (Include + a growing exclusion via re-filtering)
			local result = workspace:Raycast(origin, target - origin, params)
			if not result then
				break
			end
			local hit = result.Instance
			if not hit:IsA("BasePart") then
				break
			end
			if hit:IsDescendantOf(world) and hit.Position.Y + hit.Size.Y * 0.5 > waist and hit.Transparency < 0.95 then
				found[hit] = true
				local group = groupOf(hit, world)
				if group ~= hit then
					local n = 0
					for _, d in groupParts(group) do
						if d.Parent and d.Position.Y + d.Size.Y * 0.5 > waist then
							found[d] = true
							n += 1
							if n >= MAX_GROUP_PARTS then
								break
							end
						end
					end
				end
			end
			-- next ray ignores this part: switch to an Exclude filter of the hits plus the hero, other players and mobs
			table.insert(hits, hit)
			params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			local skip = table.clone(hits)
			table.insert(skip, workspace.Terrain)
			for _, other in Players:GetPlayers() do
				if other.Character then
					table.insert(skip, other.Character)
				end
			end
			local trials = workspace:FindFirstChild("Trials")
			if trials then
				table.insert(skip, trials)
			end
			params.FilterDescendantsInstances = skip
		end
	end
	-- Tagged occluders (FloraScatter's trees): not queryable (clicks and abilities pass through canopies to the ground),
	-- so no ray finds them; instead each one near the hero is tested against the camera-to-hero segment directly.
	local here = root.Position
	for _, item in CollectionService:GetTagged(FADE_TAG) do
		local cf: CFrame, size: Vector3, partsOf: { BasePart }
		if item:IsA("BasePart") then
			cf, size, partsOf = item.CFrame, item.Size, { item }
		elseif item:IsA("Model") and item:IsDescendantOf(world) then
			local cached = boxCache[item]
			if not cached or os.clock() - cached.At > GROUP_CACHE_TIME then
				local okBox, boxCf, boxSize = pcall(item.GetBoundingBox, item)
				local list = {}
				for _, d in item:GetDescendants() do
					if d:IsA("BasePart") then
						table.insert(list, d)
					end
				end
				cached = { At = os.clock(), Cf = if okBox then boxCf else CFrame.identity, Size = if okBox then boxSize else Vector3.zero, Parts = list }
				boxCache[item] = cached
			end
			cf, size, partsOf = cached.Cf, cached.Size, cached.Parts
		else
			continue
		end
		local dx, dz = cf.Position.X - here.X, cf.Position.Z - here.Z
		if dx * dx + dz * dz < TAG_RANGE * TAG_RANGE and cf.Position.Y + size.Y * 0.5 > waist then
			for _, offset in { Vector3.new(0, 2.5, 0), Vector3.new(0, -1, 0) } do
				if segmentHitsBox(origin, here + offset, cf, size * 0.42) then
					for _, p in partsOf do
						if p.Parent then
							found[p] = true
						end
					end
					break
				end
			end
		end
	end
	return found
end

function Occluder.Start()
	local last = 0
	RunService.RenderStepped:Connect(function(dt)
		local world = workspace:FindFirstChild("World")
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local now = os.clock()
		if now - last >= FADE_INTERVAL then
			last = now
			for part in targets do
				targets[part] = 0
			end
			if world and root and active() then
				for part in scan(world, root) do
					targets[part] = FADED
				end
			end
		end
		-- ease every tracked part toward its target; forget parts that are back to normal
		local step = math.min(1, dt * FADE_SPEED)
		for part, goal in targets do
			if not part.Parent then
				targets[part] = nil
				current[part] = nil
				continue
			end
			local value = current[part] or 0
			if value == goal then
				-- settled (held faded): no write; a settled clear part is forgotten
				if goal == 0 then
					targets[part] = nil
					current[part] = nil
				end
				continue
			end
			value += (goal - value) * step
			if goal ~= 0 and math.abs(goal - value) < 0.002 then
				value = goal
			end
			if goal == 0 and value < 0.01 then
				value = 0
				targets[part] = nil
				current[part] = nil
			else
				current[part] = value
			end
			part.LocalTransparencyModifier = value
		end
	end)
end

return Occluder
