-- Zone 3 of Pantheon Online: the Fields of Asphodel (roblox/ONLINE.md "Zones 2-3"). Level 25-35, the Greek
-- underworld's meadow of the ordinary dead: pale grey-green fields of asphodel under a sunless silver-teal haze, cut
-- east-west by a black, still river with Charon's ferry docks and three marble bridges. South of the river: the
-- temple town Lethe's Landing (south-west, where the pass from the Lantern Road comes in), the shade meadow, the
-- hoplite barrows and Cerberus's whelp kennels. North of it: broken marble temples and colonnades, the Furies' rise,
-- the Sorrowing Colonnade, Cerberus's court (zone boss) and the gate to the Asphodel realm under the northern cliffs.
--
-- Same data format and frame as Outskirts.lua / Yomi.lua (read their headers): positions LOCAL to the zone origin
-- (WorldOrigin + Zones/Index Offsets.Asphodel), +Y up, -Z north; walkable ground flat at FloorY; height only in
-- impassable shapes; the camera looks from the south-east, so cypresses, cliffs and whole colonnades stay north and
-- west of the paths and temples show their low (+Z / east) sides to the camera.

local FLOOR = 0
local rng = Random.new(20261217) -- deterministic: client and server get the same zone

local terrain = {}
local props = {}
local collision = {}

local function v(x: number, z: number, y: number?): Vector3
	return Vector3.new(x, y or 0, z)
end

local function yawOf(dx: number, dz: number): number
	return math.deg(math.atan2(dx, dz))
end

----------------------------------------------------------------------------------------------------
-- Terrain helpers (as Outskirts / Yomi)
----------------------------------------------------------------------------------------------------

local function block(material: string, x: number, y: number, z: number, sx: number, sy: number, sz: number, yaw: number?, solid: boolean?)
	table.insert(terrain, { Shape = "Block", Material = material, Center = Vector3.new(x, y, z), Size = Vector3.new(sx, sy, sz), Yaw = yaw or 0, Solid = solid })
end

local function ball(material: string, x: number, y: number, z: number, radius: number, solid: boolean?)
	table.insert(terrain, { Shape = "Ball", Material = material, Center = Vector3.new(x, y, z), Radius = radius, Solid = solid })
end

local function cylinder(material: string, x: number, y: number, z: number, height: number, radius: number, solid: boolean?)
	table.insert(terrain, { Shape = "Cylinder", Material = material, Center = Vector3.new(x, y, z), Height = height, Radius = radius, Solid = solid })
end

local function patch(material: string, x: number, z: number, radius: number)
	cylinder(material, x, FLOOR - 2, z, 4, radius, false)
end

local function strip(material: string, x1: number, z1: number, x2: number, z2: number, width: number)
	local dx, dz = x2 - x1, z2 - z1
	local length = math.sqrt(dx * dx + dz * dz)
	block(material, (x1 + x2) / 2, FLOOR - 2, (z1 + z2) / 2, width, 4, length + 1, yawOf(dx, dz), false)
end

local roads = {} -- { Name, Material, Width, Points } (exported as Roads)

local function road(name: string, material: string, width: number, points: { { number } })
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		strip(material, a[1], a[2], b[1], b[2], width)
	end
	for _, p in points do
		patch(material, p[1], p[2], width / 2)
	end
	table.insert(roads, { Name = name, Material = material, Width = width, Points = points })
end

local rivers = {} -- { Points, Width } (exported as Rivers)

-- The black river: carved below the floor with dark mud and pale stone banks. Its water is solid collision except in
-- a `gap`-stud opening at each bridge: bridges = { [segment index] = t along that segment }.
local function river(points: { { number } }, width: number, bridges: { [number]: number }, gap: number)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		strip("Limestone", a[1], a[2], b[1], b[2], width + 12)
		strip("Mud", a[1], a[2], b[1], b[2], width + 5)
	end
	for _, p in points do
		patch("Limestone", p[1], p[2], (width + 12) / 2)
		patch("Mud", p[1], p[2], (width + 5) / 2)
	end
	local function water(x1: number, z1: number, x2: number, z2: number, solid: boolean)
		local dx, dz = x2 - x1, z2 - z1
		local length = math.sqrt(dx * dx + dz * dz)
		if length < 0.5 then
			return
		end
		local yaw = yawOf(dx, dz)
		block("Air", (x1 + x2) / 2, FLOOR - 4, (z1 + z2) / 2, width, 8, length + width * 0.5, yaw, false)
		block("Water", (x1 + x2) / 2, FLOOR - 5.5, (z1 + z2) / 2, width, 5, length + width * 0.5, yaw, solid)
	end
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local t = bridges[i]
		if t then
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local length = math.sqrt(dx * dx + dz * dz)
			local t0, t1 = t - gap / 2 / length, t + gap / 2 / length
			water(a[1], a[2], a[1] + dx * t0, a[2] + dz * t0, true)
			water(a[1] + dx * t0, a[2] + dz * t0, a[1] + dx * t1, a[2] + dz * t1, false)
			water(a[1] + dx * t1, a[2] + dz * t1, b[1], b[2], true)
		else
			water(a[1], a[2], b[1], b[2], true)
		end
	end
	table.insert(rivers, { Points = points, Width = width })
end

-- A grey crag (impassable): a rock mass, a slate shoulder, a few boulders at its foot.
local function crag(x: number, z: number, radius: number, height: number)
	ball("Rock", x, FLOOR + height - radius, z, radius)
	ball("Slate", x + rng:NextNumber(-0.3, 0.3) * radius, FLOOR + height * 0.55 - radius * 0.7, z + rng:NextNumber(-0.3, 0.3) * radius, radius * 0.75)
	cylinder("Rock", x + rng:NextNumber(-2, 2), FLOOR + height * 0.3 - 2, z + rng:NextNumber(-2, 2), height * 0.6 + 4, radius * 0.7)
	for _ = 1, 3 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = radius * 0.85 + rng:NextNumber(-1, 3)
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Slate", x + math.cos(a) * r, FLOOR + rng:NextNumber(-1, 2), z + math.sin(a) * r, rng:NextNumber(4.5, 7))
	end
end

----------------------------------------------------------------------------------------------------
-- Prop helpers (as Outskirts / Yomi)
----------------------------------------------------------------------------------------------------

local function prop(id: string, x: number, z: number, yaw: number?, scale: number?, y: number?, options: { [string]: any }?)
	table.insert(props, { id, x, z, yaw or 0, scale or 1, y or 0, options })
end

local function wall(pieces: { string }, x1: number, z1: number, x2: number, z2: number, yaw: number, gaps: { { number } }?, height: number?)
	local dx, dz = x2 - x1, z2 - z1
	local length = math.sqrt(dx * dx + dz * dz)
	local ux, uz = dx / length, dz / length
	local count = math.floor(length / 9 + 0.5)
	local step = length / count
	local function open(s: number): boolean
		for _, g in gaps or {} do
			if s > g[1] and s < g[2] then
				return true
			end
		end
		return false
	end
	local runStart: number? = nil
	local function closeRun(s: number)
		if runStart then
			local mid = (runStart + s) / 2
			local h = height or 12
			table.insert(collision, { x1 + ux * mid, FLOOR + h / 2, z1 + uz * mid, 3, h, s - runStart, yawOf(dx, dz) })
			runStart = nil
		end
	end
	for i = 1, count do
		local s = (i - 0.5) * step
		if open(s) then
			closeRun((i - 1) * step)
		else
			runStart = runStart or (i - 1) * step
			prop(pieces[rng:NextInteger(1, #pieces)], x1 + ux * s, z1 + uz * s, yaw)
		end
	end
	closeRun(length)
end

local function polyDistance(px: number, pz: number, points: { { number } }): number
	local best = math.huge
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local l2 = dx * dx + dz * dz
		local t = if l2 > 0 then math.clamp(((px - a[1]) * dx + (pz - a[2]) * dz) / l2, 0, 1) else 0
		local qx, qz = a[1] + dx * t - px, a[2] + dz * t - pz
		best = math.min(best, math.sqrt(qx * qx + qz * qz))
	end
	return best
end

local function alongPath(points: { { number } }, spacing: number, offset: number, fn: (number, number, number, number) -> ())
	local travelled = 0
	local nextAt = offset
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local length = math.sqrt(dx * dx + dz * dz)
		while nextAt <= travelled + length do
			local t = (nextAt - travelled) / length
			fn(a[1] + dx * t, a[2] + dz * t, yawOf(dx, dz), nextAt)
			nextAt += spacing
		end
		travelled += length
	end
end

local function nearAny(x: number, z: number, spots: { { number } }): boolean
	for _, s in spots do
		local dx, dz = x - s[1], z - s[2]
		if dx * dx + dz * dz < s[3] * s[3] then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------------------------------
-- The layout
----------------------------------------------------------------------------------------------------

local TOWN = v(-300, 230) -- Lethe's Landing: walls x -400..-200, z 150..310
local TOWN_WP = v(-300, 230)
local FERRY_WP = v(140, -50)
local TEMPLE_WP = v(-120, -140)
local BOSS = v(0, -260)
local GATE_AT = v(160, -394)
local SOUTH_EXIT_X = -300

-- the black river, west to east; bridges at the town (segment 3), the ferry (6) and the east (8)
local STYX = { { -540, 60 }, { -420, 80 }, { -300, 110 }, { -180, 90 }, { -60, 30 }, { 60, -10 }, { 180, 0 }, { 300, 50 }, { 420, 30 }, { 540, -10 } }
local BRIDGES = { [3] = 0.2, [6] = 0.5, [8] = 0.5 }
local function onRiver(segment: number, t: number): (number, number, number)
	local a, b = STYX[segment], STYX[segment + 1]
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, yawOf(b[1] - a[1], b[2] - a[2])
end
local TOWN_BRIDGE_X, TOWN_BRIDGE_Z = onRiver(3, 0.2) -- (-276, 106)
local FERRY_BRIDGE_X, FERRY_BRIDGE_Z = onRiver(6, 0.5) -- (120, -5)
local EAST_BRIDGE_X, EAST_BRIDGE_Z = onRiver(8, 0.5) -- (360, 40)

-- a point `d` studs from a bridge's centre across the river (+d: north bank)
local function across(segment: number, t: number, d: number): { number }
	local x, z, yaw = onRiver(segment, t)
	local r = math.rad(yaw + 90)
	local nx, nz = math.sin(r), math.cos(r) -- perpendicular to the flow
	if nz > 0 then
		nx, nz = -nx, -nz -- make +d point north (-Z)
	end
	return { x + nx * d, z + nz * d }
end

----------------------------------------------------------------------------------------------------
-- The ground: pale grass and ash, the town's marble, the roads, the river (all flat)
----------------------------------------------------------------------------------------------------

block("Grass", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
for _ = 1, 40 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-390, 390)
	local roll = rng:NextNumber()
	patch(if roll < 0.45 then "LeafyGrass" elseif roll < 0.8 then "Ground" else "Limestone", x, z, rng:NextNumber(10, 28))
end

-- Lethe's Landing
block("Pavement", TOWN.X, FLOOR - 2, TOWN.Z, 200, 4, 160, 0, false)
patch("Limestone", TOWN_WP.X, TOWN_WP.Z, 30)
patch("Concrete", TOWN_WP.X, TOWN_WP.Z, 18)
strip("Limestone", -276, 150, -276, 200, 12)

-- roads (marble paving and ashen tracks)
local SOUTH_ROAD = { { SOUTH_EXIT_X, 412 }, { SOUTH_EXIT_X, 310 } }
local NORTH_STREET = { { -276, 175 }, { -276, 150 }, across(3, 0.2, -18), across(3, 0.2, 18), { -276, 50 }, { -230, 0 }, { -170, -70 }, { TEMPLE_WP.X, TEMPLE_WP.Z } }
local MOURNING_WAY = { { -200, 230 }, { -150, 214 }, { -40, 180 }, { 40, 150 }, { 120, 120 }, { 210, 110 }, { 300, 118 }, { 350, 88 }, across(8, 0.5, -18), across(8, 0.5, 18), { 370, -20 }, { 350, -110 }, { 320, -160 } }
local FERRY_ROAD = { { 120, 120 }, { 122, 60 }, across(6, 0.5, -18), across(6, 0.5, 18), { FERRY_WP.X, FERRY_WP.Z }, { 140, -120 }, { 150, -220 }, { 160, -300 }, { GATE_AT.X, -372 } }
local TEMPLE_ROAD = { { TEMPLE_WP.X, TEMPLE_WP.Z }, { -40, -110 }, { 40, -82 }, { FERRY_WP.X, FERRY_WP.Z } }
road("South road", "Limestone", 14, SOUTH_ROAD)
road("Lethe street", "Pavement", 14, NORTH_STREET)
road("Mourning Way", "Pavement", 14, MOURNING_WAY)
road("Ferry road", "Pavement", 14, FERRY_ROAD)
road("Temple road", "Limestone", 12, TEMPLE_ROAD)
road("Court steps", "Limestone", 12, { { -10, -116 }, { 0, -150 }, { BOSS.X, BOSS.Z + 58 } })
road("Furies' path", "Ground", 10, { { TEMPLE_WP.X, TEMPLE_WP.Z }, { -170, -170 }, { -222, -196 } })
road("Shade path", "Ground", 10, { { -150, 214 }, { -110, 245 } })
road("Barrow path", "Ground", 10, { { 40, 150 }, { 80, 190 } })
road("Kennel path", "Ground", 10, { { 300, 118 }, { 300, 190 } })

-- the river, then the town's ferry docks along its south bank
river(STYX, 20, BRIDGES, 20)

-- plazas and camp grounds
patch("Limestone", FERRY_WP.X, FERRY_WP.Z, 22)
patch("Concrete", FERRY_WP.X, FERRY_WP.Z, 13)
patch("Limestone", TEMPLE_WP.X, TEMPLE_WP.Z, 22)
patch("Concrete", TEMPLE_WP.X, TEMPLE_WP.Z, 13)
patch("Limestone", GATE_AT.X, -360, 32)
strip("Concrete", GATE_AT.X, -345, GATE_AT.X, -386, 16)
patch("Ground", BOSS.X, BOSS.Z, 64)
patch("Limestone", BOSS.X, BOSS.Z, 48)
patch("Concrete", BOSS.X, BOSS.Z, 26)
patch("LeafyGrass", -80, 250, 52) -- Shade Meadow
patch("Ground", 100, 210, 54) -- Hoplite Barrows
patch("Ground", 300, 225, 54) -- Whelp Kennels
patch("Mud", 300, 225, 20)
patch("Ground", -250, -210, 50) -- Furies' Rise
patch("Limestone", 300, -225, 56) -- Sorrowing Colonnade
patch("Pavement", 300, -225, 34)

----------------------------------------------------------------------------------------------------
-- Boundaries: dark cliffs north and west, a lower ridge east, low pale mounds south (the camera's side)
----------------------------------------------------------------------------------------------------

local function nearNorthGap(x: number, half: number): boolean
	return math.abs(x - GATE_AT.X) < half
end

for x = -600, 600, 60 do
	local cx = x + 30
	local h = rng:NextNumber(46, 66)
	local material = if rng:NextNumber() < 0.55 then "Basalt" else "Slate"
	block(material, cx, FLOOR + h / 2 - 8, -446, 64, h + 16, 82)
end
for x = -540, 540, 24 do
	local bx, by, bz, r = x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -410 + rng:NextNumber(-4, 2), rng:NextNumber(11, 18)
	local material = if rng:NextNumber() < 0.5 then "Rock" else "Slate"
	if not nearNorthGap(x, 46) then
		ball(material, bx, by, bz, r)
	end
end
for x = -500, 500, 70 do
	local h = rng:NextNumber(56, 80)
	local sx, sz, sr = x + rng:NextNumber(-15, 15), -436 + rng:NextNumber(-8, 4), rng:NextNumber(8, 13)
	if not nearNorthGap(x, 52) then
		cylinder("Basalt", sx, FLOOR + h / 2 - 4, sz, h, sr)
	end
end
-- the gate's cliff face, framed by two marble-faced bastions
block("Slate", GATE_AT.X, FLOOR + 28, -432, 96, 72, 40)
block("Limestone", GATE_AT.X - 40, FLOOR + 14, -412, 14, 36, 12)
block("Limestone", GATE_AT.X + 40, FLOOR + 14, -412, 14, 36, 12)

-- west
for z = -500, 500, 60 do
	local h = rng:NextNumber(42, 60)
	block(if rng:NextNumber() < 0.6 then "Basalt" else "Slate", -547, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -400, 400, 24 do
	local bx, by, bz, r = -510 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17)
	ball(if rng:NextNumber() < 0.5 then "Rock" else "Slate", bx, by, bz, r)
end

-- east: a lower ridge
for z = -500, 500, 60 do
	local h = rng:NextNumber(22, 32)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Slate", 549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -390, 390, 26 do
	ball(if rng:NextNumber() < 0.6 then "Rock" else "Limestone", 511 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(0, 6), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 15))
end

-- south: low pale mounds, a gap for the road from the Lantern Road
block("LeafyGrass", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	local bx, by, bz = x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 428 + rng:NextNumber(-4, 6)
	if math.abs(x - SOUTH_EXIT_X) > 60 then
		ball(if rng:NextNumber() < 0.7 then "LeafyGrass" else "Grass", bx, by, bz, r)
	end
end
-- the pass's flanks
ball("Rock", SOUTH_EXIT_X - 44, FLOOR - 8, 420, 22)
ball("Rock", SOUTH_EXIT_X + 44, FLOOR - 8, 420, 22)

----------------------------------------------------------------------------------------------------
-- Backdrop (Solid = false): far ground FIRST; dark basalt massifs north, west and east, pale ruined hills south
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Grass", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2400), Yaw = 0, Solid = false })
local function massif(x: number, z: number)
	local h = rng:NextNumber(90, 160)
	local w = rng:NextNumber(110, 190)
	local material = if rng:NextNumber() < 0.6 then "Basalt" else "Slate"
	block(material, x, FLOOR + h / 2 - 10, z, w, h + 20, rng:NextNumber(110, 170), rng:NextNumber(-25, 25), false)
	block("Rock", x + rng:NextNumber(-20, 20), FLOOR + h + rng:NextNumber(4, 16), z + rng:NextNumber(-20, 20), w * 0.5, rng:NextNumber(14, 30), w * 0.45, rng:NextNumber(-30, 30), false)
end
for x = -1050, 1050, 130 do
	massif(x + rng:NextNumber(-30, 30), -640 - rng:NextNumber(0, 170))
end
for z = -900, 700, 130 do
	massif(-720 - rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
	massif(720 + rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
end
for _ = 1, 22 do
	local side = rng:NextInteger(1, 3)
	local x, z
	if side == 1 then
		x, z = rng:NextNumber(-900, 900), rng:NextNumber(-620, -520)
	elseif side == 2 then
		x, z = rng:NextNumber(-680, -600), rng:NextNumber(-700, 600)
	else
		x, z = rng:NextNumber(600, 680), rng:NextNumber(-700, 600)
	end
	local h = rng:NextNumber(70, 140)
	cylinder("Basalt", x, FLOOR + h / 2 - 6, z, h, rng:NextNumber(10, 18), false)
end
for x = -1200, 1200, 100 do
	for z = 540, 1100, 120 do
		ball(if rng:NextNumber() < 0.6 then "LeafyGrass" else "Grass", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end
-- the black river runs on out of the fields under the west and east cliffs (seen past the edge)
block("Water", -640, FLOOR - 5.5, 60, 200, 5, 22, 0, false)
block("Water", 640, FLOOR - 5.5, -10, 200, 5, 22, 0, false)

----------------------------------------------------------------------------------------------------
-- Interior landforms: grey crags (low on the camera's side), Cerberus's court rim
----------------------------------------------------------------------------------------------------

-- Furies' Rise: crags round the furies' perch
crag(-300, -250, 22, 24)
crag(-206, -268, 16, 18)
crag(-292, -160, 15, 12)
crag(-196, -212, 11, 7)
-- elsewhere
crag(-460, -280, 28, 26)
crag(-420, -40, 20, 16)
crag(-60, -330, 20, 22)
crag(260, -330, 18, 20)
crag(440, -200, 22, 14)
crag(-20, 60, 14, 8)
crag(230, 40, 13, 8)
crag(460, 180, 18, 10)
crag(-460, 360, 18, 9)
crag(180, 330, 18, 9)
crag(-120, 350, 16, 8)
crag(420, 340, 16, 8)

-- Cerberus's court: a rim of dark rock, open to the south where the steps come in, low on the south-east
for i = 0, 17 do
	local angle = i * 20
	local diff = math.abs(((angle - 90 + 180) % 360) - 180)
	if diff > 34 then
		local r = math.rad(angle)
		local low = angle < 90
		ball(if i % 3 == 0 then "Basalt" else "Rock", BOSS.X + math.cos(r) * 76, FLOOR + (if low then rng:NextNumber(-7, -4) else rng:NextNumber(1, 5)), BOSS.Z + math.sin(r) * 76, rng:NextNumber(13, 17))
	end
end

----------------------------------------------------------------------------------------------------
-- Lethe's Landing: low marble walls, the waypoint, stash, vendors, a fountain of Lethe, ferry docks
----------------------------------------------------------------------------------------------------

local LOW_WALLS = { "wall_low_0", "wall_low_1" }
-- north (gate at x -276 to the docks and the bridge), east (gate at z 230), south (gate at x -300), west (none)
wall(LOW_WALLS, -400, 150, -200, 150, 0, { { 112, 136 } }, 4.5)
wall(LOW_WALLS, -200, 150, -200, 310, -90, { { 68, 92 } }, 4.5)
wall(LOW_WALLS, -200, 310, -400, 310, 180, { { 88, 112 } }, 4.5)
wall(LOW_WALLS, -400, 310, -400, 150, 90, nil, 4.5)
for _, corner in { { -400, 150 }, { -200, 150 }, { -200, 310 }, { -400, 310 } } do
	prop("pillar_1", corner[1], corner[2], 0)
end

prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Asphodel_Landing" })
prop("fountain_0", -330, 196, 0, 1.2)
prop("Stash", -336, 246, 90)
prop("Vendor", -330, 280, 0, 1, 0, { Id = "Weapons", Name = "Weaponsmith" })
prop("Vendor", -270, 280, 0, 1, 0, { Id = "Armor", Name = "Armorer" })
prop("brazier_1", -318, 212, 0)
prop("brazier_1", -282, 212, 0)
prop("statue_sphinx", -380, 170, 90)
prop("urn_0", -232, 292, 0)
prop("urn_1", -244, 296, 0)
-- the temple of Lethe in the town's north-west corner (low walls toward the plaza)
prop("Temple", -352, 176, 0, 0.6, 0, { Width = 40, Depth = 26 })
prop("Cypress", -388, 166, 0, 0.9)
prop("Cypress", -388, 196, 0, 0.9)
prop("Cypress", -212, 166, 0, 0.85)
for _, z in { 260, 296 } do
	prop("Cypress", -388, z, 0, 0.85)
end

-- the docks on the river's south bank outside the north gate, Charon's ferry moored at one
-- (a Dock's deck runs out along local -Z: yaw = flow - 90 points it north from the south bank)
prop("Dock", -330, 116, yawOf(120, 30) - 90, 1, 0, { Length = 12 })
prop("Dock", -226, 112, yawOf(120, -20) - 90, 1, 0, { Length = 12, Light = false })
prop("Ferry", -336, 103, yawOf(120, 30), 1, -4.5)
prop("Bridge", TOWN_BRIDGE_X, TOWN_BRIDGE_Z, yawOf(120, -20) + 90, 1, 0, { Style = "Stone", Length = 34 })

-- the south road and the way back to the Lantern Road
prop("ZoneExit", SOUTH_EXIT_X, 398, 0, 1, 0, { Id = "Asphodel_South", To = "Yomi", Name = "The Lantern Road", Width = 44 })
prop("pillar_2", SOUTH_EXIT_X - 16, 340, 0)
prop("pillar_2", SOUTH_EXIT_X + 16, 340, 0)

----------------------------------------------------------------------------------------------------
-- Along the roads: soul-fire braziers and marble columns, the ferry crossing, the temple waypoint
----------------------------------------------------------------------------------------------------

local ROAD_KEEP = { { FERRY_WP.X, FERRY_WP.Z, 26 }, { TEMPLE_WP.X, TEMPLE_WP.Z, 26 }, { TOWN_BRIDGE_X, TOWN_BRIDGE_Z, 30 }, { FERRY_BRIDGE_X, FERRY_BRIDGE_Z, 30 }, { EAST_BRIDGE_X, EAST_BRIDGE_Z, 30 }, { 120, 120, 16 }, { 40, 150, 14 }, { 300, 118, 14 }, { -150, 214, 14 }, { GATE_AT.X, -372, 30 } }
local function lineRoad(points: { { number } }, spacing: number)
	local side = 1
	local count = 0
	alongPath(points, spacing, spacing / 2, function(x, z, yaw)
		side = -side
		local r = math.rad(yaw + 90)
		local lx, lz = x + math.sin(r) * 12 * side, z + math.cos(r) * 12 * side
		if not nearAny(lx, lz, ROAD_KEEP) and polyDistance(lx, lz, STYX) > 22 and not (lx > -412 and lx < -188 and lz > 138 and lz < 322) then
			count += 1
			if count % 3 == 0 then
				prop("brazier_0", lx, lz, 0)
			else
				prop("Column", lx, lz, 0, 0.8, 0, { Broken = count % 3 == 1 })
			end
		end
	end)
end
lineRoad(MOURNING_WAY, 44)
lineRoad(FERRY_ROAD, 44)
lineRoad(NORTH_STREET, 44)

prop("Bridge", FERRY_BRIDGE_X, FERRY_BRIDGE_Z, yawOf(120, 10) + 90, 1, 0, { Style = "Stone", Length = 34 })
prop("Bridge", EAST_BRIDGE_X, EAST_BRIDGE_Z, yawOf(120, -20) + 90, 1, 0, { Style = "Stone", Length = 34 })
prop("Waypoint", FERRY_WP.X, FERRY_WP.Z, 0, 1, 0, { Id = "Asphodel_Ferry" })
prop("Dock", 84, -22, yawOf(120, 10) + 90, 1, 0, { Length = 12 }) -- from the north bank, south over the water
prop("Ferry", 100, -6, yawOf(120, 10), 1, -4.5)
prop("statue_jackal", 160, -66, 180)
prop("Waypoint", TEMPLE_WP.X, TEMPLE_WP.Z, 0, 1, 0, { Id = "Asphodel_Temple" })
prop("Temple", -150, -200, 0, 1, 0, { Width = 40, Depth = 24 }) -- the Temple of the Pale Queen, north of its waypoint
prop("obelisk_0", -96, -158, 0)

----------------------------------------------------------------------------------------------------
-- Camps and their dressing
----------------------------------------------------------------------------------------------------

-- Shade Meadow (16-17): grave stelae among the asphodel, a broken column ring
for _, p in { { -112, 228 }, { -50, 270 }, { -96, 284 }, { -40, 232 } } do
	prop("sarcophagus_0", p[1], p[2], rng:NextNumber(-20, 20))
end
prop("Column", -122, 276, 0, 0.8, 0, { Broken = true })
prop("Column", -36, 210, 0, 0.8, 0, { Fallen = true })
prop("brazier_0", -80, 216, 0)

-- Hoplite Barrows (17-19): burial mounds (low), sarcophagi, a ruined shrine
for _, p in { { 66, 236, 16 }, { 140, 230, 14 }, { 126, 180, 12 } } do
	ball("Ground", p[1], FLOOR - p[3] + 6, p[2], p[3])
end
prop("sarcophagus_1", 90, 176, 90)
prop("sarcophagus_1", 104, 246, 0)
prop("shrine_0", 86, 254, 180)
prop("pillar_0", 64, 196, 0)
prop("brazier_0", 112, 210, 0)

-- Whelp Kennels (20-22): a ring of broken walls and bones, the kennel arch
prop("arch_2_lo", 300, 270, 0)
prop("rubble_0", 266, 246, 30)
prop("rubble_1", 334, 250, 60)
prop("rubble_0", 330, 196, 0)
prop("statue_jackal", 262, 212, 90)
prop("brazier_1", 300, 230, 0)
prop("DeadTree", 340, 236, 0, 1, 0, { Pale = true })

-- Furies' Rise (19-20): a dead grove and the furies' altar
prop("DeadTree", -238, -236, 0, 1.1, 0, { Pale = true })
prop("DeadTree", -270, -196, 0, 1, 0, { Pale = true })
prop("brazier_1", -250, -220, 0)
prop("obelisk_0", -284, -222, 0)
prop("urn_1", -228, -186, 0)

-- the Sorrowing Colonnade (22-24): a long ruined stoa, the lemures' haunt
prop("Temple", 300, -262, 0, 1, 0, { Width = 64, Depth = 16, Height = 30 }) -- (polish step 4: tall, a landmark from the road)
for _, x in { 256, 344 } do
	prop("Column", x, -196, 0, 1, 0, { Broken = true })
end
prop("Column", 272, -188, 0, 1, 0, { Fallen = true })
prop("brazier_0", 280, -210, 0)
prop("brazier_0", 320, -210, 0)

-- Cerberus's court (boss): a ring of columns round the dais, braziers of soul-fire
for _, angle in { 200, 240, 280, 320, 0, 160 } do
	local r = math.rad(angle)
	prop("Column", BOSS.X + math.cos(r) * 50, BOSS.Z + math.sin(r) * 50, 0, 1, 0, { Broken = angle == 0 or angle == 160 })
end
prop("brazier_1", BOSS.X - 26, BOSS.Z + 30, 0)
prop("brazier_1", BOSS.X + 26, BOSS.Z + 30, 0)
prop("statue_jackal", BOSS.X - 14, BOSS.Z - 42, 0)
prop("statue_jackal", BOSS.X + 14, BOSS.Z - 42, 0)

-- the Asphodel gate under the northern cliffs
prop("AsphodelGate", GATE_AT.X, GATE_AT.Z, 180)
prop("brazier_1", GATE_AT.X - 24, -352, 0)
prop("brazier_1", GATE_AT.X + 24, -352, 0)
prop("statue_sphinx", GATE_AT.X - 30, -376, 180)
prop("statue_sphinx", GATE_AT.X + 30, -376, 180)

----------------------------------------------------------------------------------------------------
-- Cypresses (north and west of the paths, in rows and clumps) and lone pale dead trees, kept off every road, camp,
-- plaza and the river
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ FERRY_WP.X, FERRY_WP.Z, 28 },
	{ TEMPLE_WP.X, TEMPLE_WP.Z, 28 },
	{ BOSS.X, BOSS.Z, 94 },
	{ GATE_AT.X, -362, 44 },
	{ -80, 250, 54 },
	{ 100, 210, 58 },
	{ 300, 225, 58 },
	{ -250, -210, 52 },
	{ 300, -240, 70 },
	{ -150, -200, 34 },
	{ SOUTH_EXIT_X, 380, 40 },
	{ TOWN_BRIDGE_X, TOWN_BRIDGE_Z, 30 },
	{ FERRY_BRIDGE_X, FERRY_BRIDGE_Z, 30 },
	{ EAST_BRIDGE_X, EAST_BRIDGE_Z, 30 },
}
local function open(x: number, z: number, margin: number): boolean
	if x > -416 and x < -184 and z > 134 and z < 326 then
		return false
	end
	if math.abs(x) > 500 or math.abs(z) > 396 then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 + margin then
			return false
		end
	end
	if polyDistance(x, z, STYX) < 18 + margin then
		return false
	end
	for _, k in KEEP_OUT do
		local dx, dz = x - k[1], z - k[2]
		if dx * dx + dz * dz < (k[3] + margin) ^ 2 then
			return false
		end
	end
	for _, p in props do
		local dx, dz = x - p[2], z - p[3]
		if dx * dx + dz * dz < 64 then
			return false
		end
	end
	return true
end
local function grove(kind: string, count: number, x0: number, x1: number, z0: number, z1: number, margin: number, scaleMin: number, scaleMax: number, options: any?)
	local placed = 0
	for _ = 1, count * 6 do
		if placed >= count then
			break
		end
		local x, z = rng:NextNumber(x0, x1), rng:NextNumber(z0, z1)
		if open(x, z, margin) then
			prop(kind, x, z, rng:NextNumber(0, 360), rng:NextNumber(scaleMin, scaleMax), 0, options)
			placed += 1
		end
	end
end
-- the cypress avenue along the north bank, west of the town bridge
alongPath({ { -500, 20 }, { -420, 40 }, { -320, 62 } }, 22, 0, function(x, z)
	if open(x, z, 4) then
		prop("Cypress", x, z, 0, rng:NextNumber(0.9, 1.1))
	end
end)
grove("Cypress", 22, -500, -300, -390, -60, 10, 0.9, 1.2)
grove("Cypress", 10, -40, 120, -390, -300, 10, 0.9, 1.2)
grove("Cypress", 8, 200, 330, -390, -300, 10, 0.9, 1.15)
grove("Cypress", 10, -260, 40, -110, -30, 10, 0.85, 1.1)
grove("Cypress", 6, 400, 500, -390, -250, 10, 0.9, 1.1)
grove("Cypress", 6, -500, -440, 140, 390, 8, 0.9, 1.1)
grove("DeadTree", 10, -180, 480, 140, 390, 14, 0.9, 1.2, { Pale = true })
grove("DeadTree", 6, 200, 480, -140, 100, 14, 0.9, 1.2, { Pale = true })
grove("Column", 12, -480, 480, -380, 380, 12, 0.8, 1, { Fallen = true })

----------------------------------------------------------------------------------------------------
-- Ground clutter: asphodel flowers above all, pale grass, grey stones, bones (no collision)
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 32 }, { FERRY_WP.X, FERRY_WP.Z, 22 }, { TEMPLE_WP.X, TEMPLE_WP.Z, 22 }, { BOSS.X, BOSS.Z, 50 }, { GATE_AT.X, -360, 34 } }
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, STYX) < 17 then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 then
			return false
		end
	end
	return true
end
local function scatterAt(kind: string, x: number, z: number, scale: number)
	if clutterClear(x, z) then
		table.insert(scatter, { kind, x, z, rng:NextNumber(0, 360), scale, 0 })
	end
end
for _ = 1, 680 do
	local x, z = rng:NextNumber(-500, 500), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.46 then
		scatterAt("Flowers", x, z, rng:NextNumber(0.9, 1.4))
	elseif roll < 0.72 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.9, 1.3))
	elseif roll < 0.88 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.3))
	elseif roll < 0.95 then
		scatterAt("Bones", x, z, rng:NextNumber(0.8, 1.1))
	else
		scatterAt("Shrub", x, z, rng:NextNumber(0.6, 1))
	end
end
-- drifts of asphodel in the meadows
for _, field in { { -80, 250, 70 }, { 60, 300, 60 }, { -200, 40, 60 }, { 250, -60, 60 }, { -380, -200, 60 }, { 420, 120, 50 } } do
	for _ = 1, 40 do
		local a, d = rng:NextNumber(0, math.pi * 2), math.sqrt(rng:NextNumber()) * field[3]
		scatterAt("Flowers", field[1] + math.cos(a) * d, field[2] + math.sin(a) * d, rng:NextNumber(1, 1.5))
	end
end
for _ = 1, 110 do
	local side = rng:NextInteger(1, 2)
	local x, z
	if side == 1 then
		x, z = rng:NextNumber(-490, 490), rng:NextNumber(-396, -378)
	else
		x, z = rng:NextNumber(-498, -480), rng:NextNumber(-380, 380)
	end
	scatterAt("Rock", x, z, rng:NextNumber(1, 2))
end

----------------------------------------------------------------------------------------------------
-- The zone
----------------------------------------------------------------------------------------------------

return table.freeze({
	Id = "Asphodel",
	Name = "Fields of Asphodel",
	Level = table.freeze({ 25, 35 }),
	FloorY = FLOOR + 2,
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Asphodel",
	Kit = "Asphodel",
	Scatter = scatter,
	LightScale = 0.7, -- a sunless meadow: soul-fire braziers carry the light
	MaxLights = 64,
	-- pale grey-green grass, ash, worn marble, dark wet stone
	MaterialColors = table.freeze({
		Grass = Color3.fromRGB(150, 162, 146),
		LeafyGrass = Color3.fromRGB(128, 144, 128),
		Ground = Color3.fromRGB(108, 108, 102),
		Mud = Color3.fromRGB(46, 50, 54),
		Limestone = Color3.fromRGB(176, 178, 170), -- mid-value pale stone (the pale floors washed out under the lamps)
		Pavement = Color3.fromRGB(164, 166, 162),
		Concrete = Color3.fromRGB(156, 158, 156),
		Rock = Color3.fromRGB(92, 98, 104),
		Slate = Color3.fromRGB(74, 80, 88),
		Basalt = Color3.fromRGB(40, 44, 50),
	}),
	-- the river is black and still, a mirror for the soul-fire
	WaterColor = Color3.fromRGB(66, 90, 84), -- the Styx: ghostly grey-green, not a black mirror
	WaterTransparency = 0.15,
	WaterReflectance = 0.55,
	WaterWaveSize = 0.02,
	WaterWaveSpeed = 2,
	Greybox = table.freeze({ Material = "Marble", Color = Color3.fromRGB(206, 208, 204), Dark = Color3.fromRGB(150, 154, 156), Floor = Color3.fromRGB(176, 178, 176) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(150, 152, 150), Color3.fromRGB(122, 126, 130), Color3.fromRGB(176, 178, 174) }),
		Shrub = Color3.fromRGB(96, 98, 96),
		ShrubLeaf = Color3.fromRGB(120, 136, 124),
		Tuft = Color3.fromRGB(150, 166, 146),
		TuftDry = Color3.fromRGB(176, 180, 160),
		Stem = Color3.fromRGB(128, 148, 128),
		Petal = Color3.fromRGB(240, 238, 228),
	}),
	ClearSize = Vector3.new(2700, 300, 2500),
	StartWaypoint = "Asphodel_Landing",
	Waypoints = table.freeze({
		table.freeze({ Id = "Asphodel_Landing", Name = "Lethe's Landing", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Asphodel_Ferry", Name = "Ferryman's Crossing", Position = FERRY_WP }),
		table.freeze({ Id = "Asphodel_Temple", Name = "Temple of the Pale Queen", Position = TEMPLE_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "LethesLanding", Name = "Lethe's Landing", Center = TOWN, Radius = 120 }),
	}),
	Town = table.freeze({
		Id = "LethesLanding",
		Name = "Lethe's Landing",
		Center = TOWN,
		Waypoint = "Asphodel_Landing",
		Stash = v(-336, 246),
		Vendors = table.freeze({
			table.freeze({ Id = "Weapons", Name = "Weaponsmith", Position = v(-330, 280) }),
			table.freeze({ Id = "Armor", Name = "Armorer", Position = v(-270, 280) }),
		}),
	}),
	-- Regions (wave 4, Shared/Online/Regions): levels rise from Lethe's Landing (south-west) east along the south bank,
	-- then over the Styx to the temples and the Sorrowing Colonnade under Cerberus's court. One family per region.
	Regions = table.freeze({
		table.freeze({ Id = "ShadeMeadow", Name = "Shade Meadow", Center = v(-80, 250), Radius = 95, Levels = table.freeze({ 25, 26 }), Theme = "Grieving Shades" }),
		table.freeze({ Id = "HopliteBarrows", Name = "Hoplite Barrows", Center = v(100, 210), Radius = 95, Levels = table.freeze({ 26, 29 }), Theme = "The Dead Phalanx" }),
		table.freeze({ Id = "PaleTemple", Name = "Temple of the Pale Queen", Center = TEMPLE_WP, Radius = 70, Levels = table.freeze({ 28, 29 }), Theme = "Persephone's Ruins" }),
		table.freeze({ Id = "FuriesRise", Name = "Furies' Rise", Center = v(-250, -210), Radius = 105, Levels = table.freeze({ 29, 30 }), Theme = "Furies and Keres" }),
		table.freeze({ Id = "FerrymansCrossing", Name = "Ferryman's Crossing", Center = FERRY_WP, Radius = 70, Levels = table.freeze({ 29, 30 }), Theme = "Charon's Docks" }),
		table.freeze({ Id = "WhelpKennels", Name = "Whelp Kennels", Center = v(300, 225), Radius = 95, Levels = table.freeze({ 30, 33 }), Theme = "Cerberus's Brood" }),
		table.freeze({ Id = "SorrowingColonnade", Name = "Sorrowing Colonnade", Center = v(300, -232), Radius = 105, Levels = table.freeze({ 33, 35 }), Theme = "Lemures" }),
		table.freeze({ Id = "CerberusCourt", Name = "Cerberus's Court", Center = BOSS, Radius = 75, Levels = table.freeze({ 35, 35 }), Theme = "Cerberus" }),
	}),
	Camps = table.freeze({
		table.freeze({
			Id = "ShadeMeadow",
			Name = "Shade Meadow",
			Region = "ShadeMeadow",
			Center = v(-80, 250),
			Radius = 52,
			Level = table.freeze({ 25, 26 }),
			-- shades, and bog bodies (wave 5 bestiary) dragged up out of the river mud
			Mobs = table.freeze({ { "shade", 4 }, { "bog_body", 1 } }),
			Count = 6,
			Packs = 2,
			Spots = table.freeze({ v(-96, 252), v(-62, 248) }),
			EliteChance = 0.05,
			Respawn = 55,
		}),
		table.freeze({
			Id = "HopliteBarrows",
			Name = "Hoplite Barrows",
			Region = "HopliteBarrows",
			Center = v(100, 210),
			Radius = 58,
			Level = table.freeze({ 26, 29 }),
			-- the dead phalanx, stiffened by spartoi (wave 5 bestiary): dragon's-teeth warriors sown in the barrows
			Mobs = table.freeze({ { "skeletal_hoplite", 3 }, { "spartoi", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(96, 208), v(100, 232) }),
			EliteChance = 0.07,
			Respawn = 60,
		}),
		table.freeze({
			Id = "FuriesRise",
			Name = "Furies' Rise",
			Region = "FuriesRise",
			Center = v(-250, -210),
			Radius = 55,
			Level = table.freeze({ 29, 30 }),
			Mobs = table.freeze({ { "erinyes", 3 }, { "keres", 2 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-252, -196), v(-232, -214) }),
			EliteChance = 0.08,
			Respawn = 60,
		}),
		table.freeze({
			Id = "WhelpKennels",
			Name = "Whelp Kennels",
			Region = "WhelpKennels",
			Center = v(300, 225),
			Radius = 58,
			Level = table.freeze({ 30, 33 }),
			Mobs = table.freeze({ { "cerberus_whelp", 1 } }),
			Count = 7,
			Packs = 3,
			Spots = table.freeze({ v(282, 214), v(318, 214), v(300, 250) }),
			EliteChance = 0.1,
			Respawn = 65,
		}),
		table.freeze({
			Id = "SorrowingColonnade",
			Name = "Sorrowing Colonnade",
			Region = "SorrowingColonnade",
			Center = v(300, -232),
			Radius = 62,
			Level = table.freeze({ 33, 35 }),
			-- lemures haunt the stoa and devour the shades that drift in (MobDefs Devour)
			Mobs = table.freeze({ { "lemure", 3 }, { "shade", 2 }, { "chthonic_spirit", 1 } }), -- chthonic spirits: wave 5 bestiary
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(270, -224), v(330, -226), v(300, -200) }),
			EliteChance = 0.15,
			Respawn = 75,
		}),
	}),
	Boss = table.freeze({
		Id = "Cerberus",
		Name = "Cerberus",
		MobId = "cerberus",
		Level = 35,
		Respawn = 600,
		Center = BOSS,
		Radius = 54,
		Spawn = v(BOSS.X, BOSS.Z - 14),
		Facing = Vector3.new(0, 0, 1),
	}),
	Gate = table.freeze({
		Id = "AsphodelGate",
		Name = "Asphodel Depths",
		Dungeon = "Asphodel",
		Position = v(GATE_AT.X, -374),
		Yaw = 180,
	}),
	-- the south pass back to the Lantern Road
	Exits = table.freeze({
		table.freeze({ Id = "Asphodel_South", Name = "The Lantern Road", To = "Yomi", Center = v(SOUTH_EXIT_X, 400), HalfSize = Vector3.new(26, 0, 10) }),
	}),
	Entries = table.freeze({
		Yomi = table.freeze({ Position = v(SOUTH_EXIT_X, 362), Facing = Vector3.new(0, 0, -1) }),
	}),
	Roads = table.freeze(roads),
	Rivers = table.freeze(rivers),
	Terrain = table.freeze(terrain),
	Props = table.freeze(props),
	Collision = table.freeze(collision),
})
