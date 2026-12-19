-- Zone 2 of Pantheon Online: the Lantern Road (roblox/ONLINE.md "Zones 2-3"). Level 15-25, the Japanese underworld's
-- edge: a misty mountain pass at dusk. A cobbled road lined with stone lanterns and vermilion torii winds from the
-- shrine town Kagero Rest (west, the pass from the Sunscorched Outskirts) east and north over a mountain stream to the
-- Thousand Lantern Pass (north edge, on to the Fields of Asphodel). Cedar woods and bamboo groves on the north and
-- west, autumn maples, mossy rock outcrops, a kappa pond, a graveyard of restless dead, the oni's ruined shrine, the
-- drunken oni's sake hall (zone boss) and the gate to the Yomi realm under the northern cliffs.
--
-- Same data format and frame as Outskirts.lua (read its header): positions LOCAL to the zone origin (WorldOrigin +
-- Zones/Index Offsets.Yomi), +Y up, -Z north. Walkable ground is flat at FloorY; height only in impassable shapes.
-- The camera looks from the south-east: tall things (cedars, cliffs, bamboo) stay north and west of the paths, the
-- south and east edges are low. Extra fields beyond Outskirts': Theme ("Yomi": WorldService's themed waypoints,
-- bridges, exits), Kit (Kit_Yomi pieces), Greybox / ClutterColors (stand-in and clutter colours), Water* (the
-- client's terrain water look here), MaxLights, Roads / Rivers (polylines for the map painter and the validator).

local FLOOR = 0
local rng = Random.new(20261216) -- deterministic: client and server get the same zone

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
-- Terrain helpers (as Outskirts)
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

local function wedge(material: string, x: number, y: number, z: number, sx: number, sy: number, sz: number, yaw: number?, solid: boolean?)
	table.insert(terrain, { Shape = "Wedge", Material = material, Center = Vector3.new(x, y, z), Size = Vector3.new(sx, sy, sz), Yaw = yaw or 0, Solid = solid })
end

-- A flat disc of `material` in the top layer of the ground (walkable).
local function patch(material: string, x: number, z: number, radius: number)
	cylinder(material, x, FLOOR - 2, z, 4, radius, false)
end

-- A flat strip of `material` from (x1, z1) to (x2, z2) in the top layer (walkable).
local function strip(material: string, x1: number, z1: number, x2: number, z2: number, width: number)
	local dx, dz = x2 - x1, z2 - z1
	local length = math.sqrt(dx * dx + dz * dz)
	block(material, (x1 + x2) / 2, FLOOR - 2, (z1 + z2) / 2, width, 4, length + 1, yawOf(dx, dz), false)
end

local roads = {} -- { Name, Material, Width, Points } (exported as Roads)

-- A winding road: strips between the points, a disc at each bend so corners stay round.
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

-- A stream along `points`, carved below the floor with mossy, muddy banks. Its water is solid collision except in a
-- `gap`-stud opening at each bridge: bridges = { [segment index] = t along that segment }.
local function river(points: { { number } }, width: number, bridges: { [number]: number }, gap: number)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		strip("LeafyGrass", a[1], a[2], b[1], b[2], width + 14)
		strip("Mud", a[1], a[2], b[1], b[2], width + 5)
	end
	for _, p in points do
		patch("LeafyGrass", p[1], p[2], (width + 14) / 2)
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

-- A round pond carved into the ground, banks of moss and mud (its water is collision).
local function pond(x: number, z: number, radius: number)
	patch("LeafyGrass", x, z, radius + 16)
	patch("Mud", x, z, radius + 7)
	cylinder("Air", x, FLOOR - 4, z, 8, radius, false)
	cylinder("Water", x, FLOOR - 5.5, z, 5, radius, true)
end

-- A craggy rock outcrop: a rock mass and a slate shoulder, a moss cap, boulders at its foot (impassable).
local function outcrop(x: number, z: number, radius: number, height: number)
	ball("Rock", x, FLOOR + height - radius, z, radius)
	ball("Slate", x + rng:NextNumber(-0.3, 0.3) * radius, FLOOR + height * 0.55 - radius * 0.7, z + rng:NextNumber(-0.3, 0.3) * radius, radius * 0.75)
	cylinder("Rock", x + rng:NextNumber(-2, 2), FLOOR + height * 0.3 - 2, z + rng:NextNumber(-2, 2), height * 0.6 + 4, radius * 0.7)
	if height > 10 then
		ball("LeafyGrass", x + rng:NextNumber(-2, 2), FLOOR + height - radius * 0.45 + 1, z + rng:NextNumber(-2, 2), radius * 0.5)
	end
	for _ = 1, 3 do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = radius * 0.85 + rng:NextNumber(-1, 3)
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Slate", x + math.cos(a) * r, FLOOR + rng:NextNumber(-1, 2), z + math.sin(a) * r, rng:NextNumber(4.5, 7))
	end
end

----------------------------------------------------------------------------------------------------
-- Prop helpers (as Outskirts)
----------------------------------------------------------------------------------------------------

local function prop(id: string, x: number, z: number, yaw: number?, scale: number?, y: number?, options: { [string]: any }?)
	table.insert(props, { id, x, z, yaw or 0, scale or 1, y or 0, options })
end

-- A wall of 9-stud kit segments from (x1, z1) to (x2, z2) facing `yaw`, with openings { {from, to} } in studs along
-- it. Collision: one 3-stud-thick box per solid run.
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

-- Distance from (px, pz) to a polyline.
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

-- Points every `spacing` studs along a polyline: fn(x, z, yaw of travel, distance from the start).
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

----------------------------------------------------------------------------------------------------
-- The layout (every feature's position in one place)
----------------------------------------------------------------------------------------------------

local TOWN = v(-370, 40) -- Kagero Rest: walls x -460..-280, z -50..130
local TOWN_WP = v(-370, 40)
local BRIDGE_WP = v(80, -84)
local PASS_WP = v(366, -195)
local KAPPA_POND = v(-130, 235)
local BOSS = v(-70, -255)
local GATE_AT = v(-280, -394)
local NORTH_EXIT_X = 360

-- the Lantern Road: Kagero Rest's east gate to the Thousand Lantern Pass
local LANTERN_ROAD = { { -280, 40 }, { -220, 30 }, { -150, 0 }, { -80, -40 }, { -10, -60 }, { 60, -60 }, { 130, -40 }, { 200, -10 }, { 270, 10 }, { 340, 0 }, { 385, -60 }, { 395, -150 }, { 380, -240 }, { 365, -320 }, { 360, -410 }, { 360, -480 } }
local STREAM = { { 40, -405 }, { 34, -300 }, { 28, -200 }, { 24, -110 }, { 20, -10 }, { 0, 80 }, { -40, 160 }, { -112, 224 } }

----------------------------------------------------------------------------------------------------
-- The ground: moss and grass, damp earth, the town, the roads, the stream and its pond (all flat)
----------------------------------------------------------------------------------------------------

block("Grass", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
for _ = 1, 34 do
	local x, z = rng:NextNumber(-490, 490), rng:NextNumber(-390, 390)
	local roll = rng:NextNumber()
	patch(if roll < 0.45 then "LeafyGrass" elseif roll < 0.8 then "Ground" else "Mud", x, z, rng:NextNumber(10, 26))
end

-- Kagero Rest: packed earth inside the walls, a paved plaza, cobbled streets, the shrine court, the koi pond
block("Ground", TOWN.X, FLOOR - 2, TOWN.Z, 180, 4, 180, 0, false)
patch("Cobblestone", TOWN_WP.X, TOWN_WP.Z, 30)
patch("Pavement", TOWN_WP.X, TOWN_WP.Z, 20)
patch("Slate", -370, -24, 22)
strip("Pavement", -370, 12, -370, -8, 8)

-- roads (cobbles) and trails (damp earth)
road("Kagero street", "Cobblestone", 14, { { -535, 40 }, { -400, 40 } })
road("Lantern Road", "Cobblestone", 14, { { -340, 40 }, table.unpack(LANTERN_ROAD) })
road("South street", "Cobblestone", 10, { { -370, 70 }, { -370, 130 } })
road("Graveyard trail", "Ground", 10, { { -370, 130 }, { -340, 175 }, { -270, 195 }, { -200, 185 }, { -140, 160 }, { -80, 125 }, { -36, 112 }, { -4, 128 }, { 40, 128 }, { 100, 150 }, { 170, 180 }, { 250, 160 }, { 320, 120 }, { 380, 95 }, { 420, 90 } })
road("Oni trail", "Ground", 10, { { 420, 90 }, { 405, 20 }, { 385, -60 } })
road("Crag trail", "Ground", 10, { { -150, 0 }, { -180, -80 }, { -215, -150 }, { -235, -215 }, { -260, -290 }, { -280, -345 }, { -280, -372 } })
road("Sake Hall steps", "Cobblestone", 12, { { -10, -60 }, { -35, -120 }, { -70, -188 } })
road("Silk trail", "Ground", 10, { { 200, -10 }, { 210, -80 }, { 205, -150 }, { 200, -195 } })

-- the stream from the northern falls, under the Moonbridge and the graveyard bridge, into the kappa pond
river(STREAM, 12, { [4] = 0.5, [6] = 0.5 }, 16)
pond(KAPPA_POND.X, KAPPA_POND.Z, 26)
-- Kagero Rest's koi pond
pond(-430, 100, 12)

-- waypoint plazas, the gate plaza, the boss court and the camp grounds
patch("Cobblestone", BRIDGE_WP.X, BRIDGE_WP.Z, 22)
patch("Pavement", BRIDGE_WP.X, BRIDGE_WP.Z, 13)
patch("Cobblestone", PASS_WP.X, PASS_WP.Z, 20)
patch("Pavement", PASS_WP.X, PASS_WP.Z, 12)
patch("Cobblestone", -280, -362, 30)
strip("Pavement", -280, -345, -280, -384, 16)
-- the sake hall's court: worn earth, an uneven cobbled yard and a few great flags (visual polish step 3: was three
-- concentric rings; its own seed, so nothing else in the zone moves)
do
	local court = Random.new(2501)
	patch("Ground", BOSS.X, BOSS.Z, 62)
	patch("Cobblestone", BOSS.X, BOSS.Z, 38)
	for i = 1, 8 do
		local a = i / 8 * math.pi * 2 + court:NextNumber(-0.3, 0.3)
		local d = court:NextNumber(30, 40)
		patch("Cobblestone", BOSS.X + math.cos(a) * d, BOSS.Z + math.sin(a) * d, court:NextNumber(7, 12))
	end
	for _ = 1, 6 do
		local a, d = court:NextNumber(0, math.pi * 2), court:NextNumber(0, 18)
		patch("Pavement", BOSS.X + math.cos(a) * d, BOSS.Z + math.sin(a) * d, court:NextNumber(5, 9))
	end
end
patch("Ground", -240, -220, 50) -- Tengu Crags
patch("LeafyGrass", 210, -215, 56) -- Silk Hollow
patch("Mud", 220, -205, 16)
patch("Ground", 175, 190, 58) -- Restless Graves
for _ = 1, 5 do
	patch("Mud", 175 + rng:NextNumber(-40, 40), 190 + rng:NextNumber(-40, 40), rng:NextNumber(6, 10))
end
patch("Ground", 430, 85, 56) -- Oni Steps: the old shrine platform
patch("Pavement", 430, 70, 28)
for _ = 1, 6 do
	patch("Cobblestone", 430 + rng:NextNumber(-30, 30), 80 + rng:NextNumber(-30, 30), rng:NextNumber(5, 9))
end

----------------------------------------------------------------------------------------------------
-- Boundaries: tall cliffs north and west (the camera's far side), a lower ridge east, low mossy mounds south
----------------------------------------------------------------------------------------------------

local function nearNorthGap(x: number, half: number): boolean
	return math.abs(x - GATE_AT.X) < half or math.abs(x - NORTH_EXIT_X) < half + 20 or math.abs(x - 40) < half * 0.55
end

-- north: cliff bodies (the pass at x 320..400 between two flanks), a boulder face, basalt spires, the falls
for x = -600, 600, 60 do
	local cx = x + 30
	local h = rng:NextNumber(48, 70)
	local material = if rng:NextNumber() < 0.6 then "Rock" else "Slate"
	if math.abs(cx - NORTH_EXIT_X) > 40 then
		block(material, cx, FLOOR + h / 2 - 8, -446, 64, h + 16, 82)
	end
end
block("Rock", NORTH_EXIT_X - 54, FLOOR + 26, -446, 28, 68, 82)
block("Rock", NORTH_EXIT_X + 54, FLOOR + 26, -446, 28, 68, 82)
for x = -540, 540, 24 do
	local r = rng:NextNumber(11, 18)
	local bx, by, bz = x + rng:NextNumber(-5, 5), FLOOR + rng:NextNumber(4, 12), -410 + rng:NextNumber(-4, 2)
	if not nearNorthGap(x, 44) then
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Slate", bx, by, bz, r)
	end
end
for x = -500, 500, 70 do
	local h = rng:NextNumber(60, 86)
	local sx, sz, sr = x + rng:NextNumber(-15, 15), -434 + rng:NextNumber(-8, 4), rng:NextNumber(9, 14)
	if not nearNorthGap(x, 50) then
		cylinder("Basalt", sx, FLOOR + h / 2 - 4, sz, h, sr)
	end
end
-- the gate's cliff: a sheer face carved round the Yomi gate, mossy shoulders
block("Slate", GATE_AT.X, FLOOR + 28, -432, 100, 72, 40)
wedge("Rock", GATE_AT.X - 54, FLOOR + 14, -406, 14, 36, 16, 90)
wedge("Rock", GATE_AT.X + 54, FLOOR + 14, -406, 14, 36, 16, -90)
ball("LeafyGrass", GATE_AT.X - 40, FLOOR + 62, -436, 18, false)
ball("LeafyGrass", GATE_AT.X + 42, FLOOR + 60, -438, 16, false)
-- the falls: a water sheet in a notch of the cliff, rocks either side
block("Water", 40, FLOOR + 16, -410, 18, 36, 4, 0, true)
ball("Rock", 26, FLOOR + 32, -410, 9)
ball("Rock", 54, FLOOR + 32, -410, 9)

-- west: a high escarpment, the pass from the Outskirts at z 10..70 between two flanks
for z = -500, 500, 60 do
	local cz = z + 30
	local h = rng:NextNumber(44, 64)
	local material = if rng:NextNumber() < 0.6 then "Rock" else "Slate"
	if math.abs(cz - 40) > 40 then
		block(material, -547, FLOOR + h / 2 - 8, cz, 84, h + 16, 64)
	end
end
block("Rock", -547, FLOOR + 22, -14, 84, 60, 48)
block("Rock", -547, FLOOR + 22, 94, 84, 60, 48)
for z = -400, 400, 24 do
	local bx, by, bz, r = -510 + rng:NextNumber(-2, 5), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-5, 5), rng:NextNumber(11, 17)
	if math.abs(z - 40) >= 50 then
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Slate", bx, by, bz, r)
	end
end

-- east: a lower ridge (the camera's side) of rock and moss
for z = -500, 500, 60 do
	local h = rng:NextNumber(22, 34)
	block(if rng:NextNumber() < 0.7 then "Rock" else "Slate", 549, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -390, 390, 26 do
	ball(if rng:NextNumber() < 0.6 then "Rock" else "LeafyGrass", 511 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(0, 6), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 15))
end

-- south: low mossy mounds and stones (they never hide the player from the camera)
block("LeafyGrass", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 36 do
	local r = rng:NextNumber(30, 42)
	ball(if rng:NextNumber() < 0.7 then "LeafyGrass" else "Grass", x + rng:NextNumber(-8, 8), FLOOR + rng:NextNumber(6, 10) - r, 428 + rng:NextNumber(-4, 6), r)
end
for _ = 1, 14 do
	ball("Rock", rng:NextNumber(-500, 500), FLOOR + rng:NextNumber(-2, 1), 418 + rng:NextNumber(-4, 4), rng:NextNumber(5, 8))
end

----------------------------------------------------------------------------------------------------
-- Backdrop: the mountains past the playable edge (Solid = false: nothing can reach them). Far ground FIRST so it
-- never buries the stream or the ponds; dark massifs with forested skirts north, west and east, jagged basalt peaks,
-- a misty valley of rolling wooded hills to the south (low: the camera looks over it).
----------------------------------------------------------------------------------------------------

table.insert(terrain, 1, { Shape = "Block", Material = "Grass", Center = Vector3.new(0, FLOOR - 8, 0), Size = Vector3.new(2600, 16, 2400), Yaw = 0, Solid = false })
local function massif(x: number, z: number)
	local h = rng:NextNumber(90, 170)
	local w = rng:NextNumber(110, 190)
	local material = if rng:NextNumber() < 0.55 then "Rock" else "Slate"
	block(material, x, FLOOR + h / 2 - 10, z, w, h + 20, rng:NextNumber(110, 170), rng:NextNumber(-25, 25), false)
	block(if material == "Rock" then "Basalt" else "Rock", x + rng:NextNumber(-20, 20), FLOOR + h + rng:NextNumber(4, 18), z + rng:NextNumber(-20, 20), w * 0.55, rng:NextNumber(16, 34), w * 0.5, rng:NextNumber(-30, 30), false)
	-- wooded skirts
	for _ = 1, 2 do
		ball("LeafyGrass", x + rng:NextNumber(-w / 2, w / 2), FLOOR + rng:NextNumber(0, 20), z + rng:NextNumber(-50, 50), rng:NextNumber(30, 46), false)
	end
end
for x = -1050, 1050, 130 do
	massif(x + rng:NextNumber(-30, 30), -640 - rng:NextNumber(0, 170))
end
for z = -900, 700, 130 do
	massif(-720 - rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
	massif(720 + rng:NextNumber(0, 170), z + rng:NextNumber(-30, 30))
end
for _ = 1, 26 do
	local side = rng:NextInteger(1, 3)
	local x, z
	if side == 1 then
		x, z = rng:NextNumber(-900, 900), rng:NextNumber(-620, -520)
	elseif side == 2 then
		x, z = rng:NextNumber(-680, -600), rng:NextNumber(-700, 600)
	else
		x, z = rng:NextNumber(600, 680), rng:NextNumber(-700, 600)
	end
	local h = rng:NextNumber(70, 130)
	cylinder("Basalt", x, FLOOR + h / 2 - 6, z, h, rng:NextNumber(10, 20), false)
end
for x = -1200, 1200, 100 do
	for z = 540, 1100, 120 do
		ball(if rng:NextNumber() < 0.6 then "LeafyGrass" else "Grass", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(26, 40), z + rng:NextNumber(-30, 30), rng:NextNumber(50, 72), false)
	end
end
-- the pass north beyond the exit (seen through the gap): the road climbs on between rock walls
block("Rock", NORTH_EXIT_X - 70, FLOOR + 30, -560, 40, 76, 180, 0, false)
block("Rock", NORTH_EXIT_X + 70, FLOOR + 30, -560, 40, 76, 180, 0, false)

----------------------------------------------------------------------------------------------------
-- Interior landforms: mossy outcrops (low on the camera's side of the paths) and the sake hall's rim
----------------------------------------------------------------------------------------------------

-- Tengu Crags: a ring of crags round the tengu roost (the low one is east, on the camera's side)
outcrop(-306, -250, 24, 26)
outcrop(-196, -300, 20, 22)
outcrop(-178, -212, 13, 8)
outcrop(-296, -168, 17, 16)
outcrop(-222, -282, 12, 14)
-- scattered through the pass
outcrop(-470, -260, 30, 28)
outcrop(-330, -128, 18, 18)
outcrop(-112, -150, 16, 16)
outcrop(110, -160, 20, 20)
outcrop(300, -140, 18, 16)
outcrop(470, -270, 24, 12)
outcrop(120, 55, 15, 9)
outcrop(262, 70, 13, 8)
outcrop(-232, 108, 13, 8)
outcrop(-60, 300, 17, 9)
outcrop(70, 330, 19, 9)
outcrop(300, 300, 19, 9)
outcrop(-310, 320, 16, 8)
outcrop(470, 230, 18, 9)
outcrop(-450, 250, 22, 10)

-- the sake hall's rim of rock, open to the south where the steps come in, low on the south-east
local rimJitter = Random.new(7402)
for i = 0, 17 do
	local angle = i * 20
	local diff = math.abs(((angle - 90 + 180) % 360) - 180)
	if diff > 34 then
		local r = math.rad(angle + rimJitter:NextNumber(-3, 3))
		local low = angle < 90
		local d = 74 + rimJitter:NextNumber(-3, 3) -- uneven, not a perfect ring (still closed: the humps overlap)
		ball(if i % 3 == 0 then "Slate" else "Rock", BOSS.X + math.cos(r) * d, FLOOR + (if low then rng:NextNumber(-7, -4) else rng:NextNumber(1, 5)), BOSS.Z + math.sin(r) * d, rng:NextNumber(13, 17))
	end
end

----------------------------------------------------------------------------------------------------
-- Kagero Rest: low stone walls, torii gates, the shrine, the waypoint plaza, stash, vendors, houses, lanterns
----------------------------------------------------------------------------------------------------

local LOW_WALLS = { "wall_low_0", "wall_low_1" }
-- north (no gate: the shrine), east (gate at z 40), south (gate at x -370), west (gate at z 40); all low walls
wall(LOW_WALLS, -460, -50, -280, -50, 0, nil, 4.5)
wall(LOW_WALLS, -280, -50, -280, 130, -90, { { 75, 105 } }, 4.5)
wall(LOW_WALLS, -280, 130, -460, 130, 180, { { 78, 102 } }, 4.5)
wall(LOW_WALLS, -460, 130, -460, -50, 90, { { 75, 105 } }, 4.5)
for _, corner in { { -460, -50 }, { -280, -50 }, { -280, 130 }, { -460, 130 } } do
	prop("StoneLantern", corner[1], corner[2], 45, 1.1, 0, { Light = false })
end

-- the waypoint plaza first (its lights are the ones the zone keeps)
prop("Waypoint", TOWN_WP.X, TOWN_WP.Z, 0, 1, 0, { Id = "Yomi_Town" })
prop("Shrine", -370, -28, 180, 1.2)
prop("statue_komainu", -384, 6, 180)
prop("statue_komainu", -356, 6, 180)
prop("StoneLantern", -390, -8, 0)
prop("StoneLantern", -350, -8, 0)
for _, p in { { -396, 16 }, { -344, 16 }, { -396, 64 }, { -344, 64 } } do
	prop("StoneLantern", p[1], p[2], 0, 1, 0, { Light = false })
end
prop("Stash", -405, 8, 180)
prop("Vendor", -400, 85, 0, 1, 0, { Id = "Weapons", Name = "Swordsmith" })
prop("Vendor", -340, 85, 0, 1, 0, { Id = "Armor", Name = "Armorer" })
prop("taru_0", -322, 94, 20)
prop("taru_0", -316, 86, 70)
prop("urn_1", -418, 82, 0)

-- gates: torii over the three ways in, lantern strings across the main street
prop("Torii", -460, 40, 90, 1, 0, { Width = 18 })
prop("Torii", -280, 40, 90, 1, 0, { Width = 18 })
prop("Torii", -370, 130, 0, 0.85, 0, { Width = 18 })
prop("LanternLine", -430, 40, 90, 1, 0, { Length = 22, Count = 4 })
prop("LanternLine", -310, 40, 90, 1, 0, { Length = 22, Count = 4 })
prop("LanternLine", -370, 108, 0, 1, 0, { Length = 16, Count = 3, Light = false })
prop("PaperLantern", -446, 28, 0, 1, 0, { Light = false })
prop("PaperLantern", -294, 52, 180, 1, 0, { Light = false, Tint = "Red" })

-- houses along the north half (the south half stays open toward the camera)
prop("House", -430, -24, -90, 1)
prop("House", -310, -24, 90, 1, 0, { Indigo = true })
prop("House", -440, 6, -90, 0.9, 0, { Indigo = true })
prop("House", -300, 6, 90, 0.9)

-- cedars and bamboo behind the shrine, maples by the koi pond
prop("Cedar", -448, -38, 0, 0.9)
prop("Cedar", -292, -38, 0, 0.9)
prop("Bamboo", -412, -42, 0, 0.8)
prop("Bamboo", -328, -42, 0, 0.8)
prop("Maple", -450, 116, 0, 0.9)
prop("Maple", -408, 118, 0, 0.8)

-- outside the west gate: the jizo who watch the pass, and the way back to the Outskirts
prop("jizo_0", -490, 18, 0)
prop("jizo_0", -490, 62, 180)
prop("ZoneExit", -506, 40, 90, 1, 0, { Id = "Yomi_West", To = "Outskirts", Name = "Sunscorched Outskirts", Width = 40 })

----------------------------------------------------------------------------------------------------
-- The Lantern Road: torii and stone lanterns all the way to the pass
----------------------------------------------------------------------------------------------------

local function nearAny(x: number, z: number, spots: { { number } }): boolean
	for _, s in spots do
		local dx, dz = x - s[1], z - s[2]
		if dx * dx + dz * dz < s[3] * s[3] then
			return true
		end
	end
	return false
end
local ROAD_KEEP = { { BRIDGE_WP.X, BRIDGE_WP.Z, 26 }, { PASS_WP.X, PASS_WP.Z, 26 }, { 22, -60, 22 }, { -150, 0, 14 }, { -10, -60, 14 }, { 200, -10, 14 }, { 385, -60, 14 }, { NORTH_EXIT_X, -400, 30 } }
local TORII_AT = { 110, 250, 470, 650, 830, 1000 }
local function toriiNear(d: number): boolean
	for _, t in TORII_AT do
		if math.abs(d - t) < 10 then
			return true
		end
	end
	return false
end
alongPath(LANTERN_ROAD, 1, 0, function(x, z, yaw, d)
	for _, t in TORII_AT do
		if math.abs(d - t) < 0.5 then
			prop("Torii", x, z, yaw, 1, 0, { Width = 19 }) -- posts across the road (local X)
		end
	end
end)
local lanternSide = 1
local lanternCount = 0
alongPath(LANTERN_ROAD, 36, 20, function(x, z, yaw, d)
	lanternSide = -lanternSide
	local r = math.rad(yaw + 90)
	local lx, lz = x + math.sin(r) * 12 * lanternSide, z + math.cos(r) * 12 * lanternSide
	if x > -270 and z > -385 and not toriiNear(d) and not nearAny(lx, lz, ROAD_KEEP) and polyDistance(lx, lz, STREAM) > 16 then
		lanternCount += 1
		prop("StoneLantern", lx, lz, yaw, 1, 0, { Light = lanternCount % 2 == 0 })
	end
end)

-- the Moonbridge over the stream, its waypoint on the far bank
prop("Bridge", 22, -60, yawOf(-4, 100) + 90, 1, 0, { Style = "Red", Length = 28 })
prop("Waypoint", BRIDGE_WP.X, BRIDGE_WP.Z, 0, 1, 0, { Id = "Yomi_Moonbridge" })
prop("StoneLantern", 64, -100, 0)
prop("StoneLantern", 98, -100, 0)
prop("Maple", 44, -102, 0, 1)
prop("Maple", 6, -88, 0, 0.9)
prop("Maple", 40, -24, 0, 0.9)

-- the graveyard bridge
prop("Bridge", -20, 120, yawOf(-40, 80) + 90, 1, 0, { Style = "Red", Length = 28 })
prop("Maple", -46, 98, 0, 0.9)
prop("Maple", 8, 146, 0, 1)

-- the Thousand Lantern Pass: its waypoint, lantern rows, the exit torii and the way on to Asphodel
prop("Waypoint", PASS_WP.X, PASS_WP.Z, 0, 1, 0, { Id = "Yomi_Pass" })
prop("PaperLantern", 352, -212, 90)
prop("PaperLantern", 352, -178, 90, 1, 0, { Tint = "Red" })
prop("Torii", 362, -342, yawOf(-5, -90), 1.1, 0, { Width = 19, Rope = true })
for _, z in { -360, -376 } do
	prop("StoneLantern", 336, z, 0)
	prop("StoneLantern", 386, z, 0, 1, 0, { Light = false })
end
prop("ZoneExit", NORTH_EXIT_X, -398, 0, 1, 0, { Id = "Yomi_North", To = "Asphodel", Name = "Fields of Asphodel", Width = 44 })

----------------------------------------------------------------------------------------------------
-- Camps and their dressing
----------------------------------------------------------------------------------------------------

-- Kappa Shallows (8-9): the pond the stream ends in; jizo, a fisher's hut and its barrels
prop("jizo_0", -160, 268, 0)
prop("jizo_0", -96, 254, -60)
prop("rock_shimenawa", -188, 232, 30)
prop("House", -236, 246, 90, 0.8, 0, { Indigo = true })
prop("taru_0", -226, 262, 0)
prop("taru_0", -246, 228, 40)
prop("StoneLantern", -150, 140, 0, 1, 0, { Light = false })

-- Tengu Crags (9-11): the tengu's roost among the crags, a small shrine, the bell
prop("Shrine", -272, -228, 90, 0.6, 0, { Light = false })
prop("rock_shimenawa", -238, -262, 0)
prop("bell_0", -206, -176, 30)
prop("brazier_2", -252, -196, 0)
prop("Cedar", -270, -290, 0, 0.9)

-- Silk Hollow (12-14): a bamboo grove ringing the jorogumo's clearing (none on the camera's south-east side)
for i = 0, 16 do
	local angle = 120 + i * 14
	local r = math.rad(angle)
	local d = 74 + rng:NextNumber(-4, 8)
	prop("Bamboo", 210 + math.cos(r) * d, -215 + math.sin(r) * d, 0, rng:NextNumber(0.9, 1.15))
	if i % 2 == 0 then
		local d2 = d + 12
		prop("Bamboo", 210 + math.cos(r) * d2, -215 + math.sin(r) * d2, 0, rng:NextNumber(0.9, 1.15))
	end
end
for _, p in { { 182, -228 }, { 238, -196 }, { 214, -262 }, { 172, -180 }, { 248, -240 } } do
	prop("Cocoon", p[1], p[2], 0, rng:NextNumber(0.9, 1.2))
end
prop("urn_0", 230, -178, 0)
prop("urn_1", 180, -250, 0)
prop("DeadTree", 252, -170, 0, 1)

-- Restless Graves (11-13): rows of graves, jizo, onibi braziers, dead trees
for _, x in { 128, 150, 198, 220 } do
	prop("grave_0", x, 146, 180)
end
for _, x in { 140, 166, 214 } do
	prop("grave_0", x, 242, 0)
end
prop("grave_0", 246, 188, 90)
prop("grave_0", 246, 210, 90)
prop("jizo_0", 112, 202, 90)
prop("jizo_0", 236, 236, 0)
prop("brazier_2", 160, 160, 0)
prop("brazier_2", 200, 216, 0)
prop("DeadTree", 116, 230, 0, 1)
prop("DeadTree", 238, 148, 0, 1.1)
prop("StoneLantern", 104, 172, 0, 1, 0, { Light = false })

-- Oni Steps (14-16): the oni's ruined shrine, a fallen torii, their sake barrels
prop("Shrine", 440, 22, 180, 1, 0, { Light = false })
prop("Torii", 396, 122, 0, 1, 0, { Width = 18, Broken = true })
for _, p in { { 470, 56, 1.3 }, { 478, 66, 1.2 }, { 464, 70, 1.4 } } do
	prop("taru_0", p[1], p[2], rng:NextNumber(0, 360), p[3])
end
prop("brazier_2", 470, 96, 0)
prop("brazier_2", 452, 124, 0)
prop("rock_shimenawa", 486, 112, 0)
prop("StoneLantern", 424, 40, 0, 1, 0, { Light = false })
prop("StoneLantern", 456, 40, 0, 1, 0, { Light = false })

-- Shuten-doji's sake hall (boss): the court's torii, the hall behind, barrels of sake, lanterns round the rim
prop("Torii", BOSS.X, BOSS.Z + 64, 0, 1.1, 0, { Width = 20, Black = true, Rope = true })
prop("Shrine", BOSS.X, BOSS.Z - 50, 180, 1.1)
prop("taru_0", BOSS.X - 26, BOSS.Z - 34, 0, 1.6)
prop("taru_0", BOSS.X + 26, BOSS.Z - 36, 0, 1.6)
prop("taru_0", BOSS.X - 34, BOSS.Z - 24, 0, 1.3)
for _, angle in { 200, 240, 300, 340, 20, 160 } do
	local r = math.rad(angle)
	prop("StoneLantern", BOSS.X + math.cos(r) * 44, BOSS.Z + math.sin(r) * 44, 0, 1.1)
end

-- the Yomi gate under the northern cliffs
prop("YomiGate", GATE_AT.X, GATE_AT.Z, 180)
prop("statue_komainu", GATE_AT.X - 20, -372, 180)
prop("statue_komainu", GATE_AT.X + 20, -372, 180)
prop("StoneLantern", GATE_AT.X - 26, -352, 0)
prop("StoneLantern", GATE_AT.X + 26, -352, 0)

----------------------------------------------------------------------------------------------------
-- Woods: cedars north and west of the paths, maples through the middle and south, kept off every road, camp,
-- plaza and the stream (the same test the validator applies)
----------------------------------------------------------------------------------------------------

local KEEP_OUT = {
	{ TOWN_WP.X, TOWN_WP.Z, 0 }, -- (the town rectangle is tested on its own)
	{ BRIDGE_WP.X, BRIDGE_WP.Z, 28 },
	{ PASS_WP.X, PASS_WP.Z, 28 },
	{ KAPPA_POND.X, KAPPA_POND.Z, 46 },
	{ BOSS.X, BOSS.Z, 92 },
	{ GATE_AT.X, -365, 44 },
	{ -180, 190, 50 },
	{ -240, -220, 50 },
	{ 210, -215, 66 },
	{ 175, 190, 60 },
	{ 430, 85, 58 },
	{ -500, 40, 40 },
	{ NORTH_EXIT_X, -380, 40 },
	{ 22, -60, 24 },
	{ -20, 120, 24 },
}
local function open(x: number, z: number, margin: number): boolean
	if x > -476 and x < -264 and z > -66 and z < 146 then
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
	if polyDistance(x, z, STREAM) < 6 + margin then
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
local function grove(kind: string, count: number, x0: number, x1: number, z0: number, z1: number, margin: number, scaleMin: number, scaleMax: number)
	local placed = 0
	for _ = 1, count * 6 do
		if placed >= count then
			break
		end
		local x, z = rng:NextNumber(x0, x1), rng:NextNumber(z0, z1)
		if open(x, z, margin) then
			prop(kind, x, z, rng:NextNumber(0, 360), rng:NextNumber(scaleMin, scaleMax))
			placed += 1
		end
	end
end
grove("Cedar", 26, -500, -300, -390, -80, 12, 0.85, 1.15) -- north-west, behind the town
grove("Cedar", 10, -200, -100, -390, -300, 10, 0.85, 1.15) -- above the crags
grove("Cedar", 12, 60, 170, -390, -250, 10, 0.85, 1.15) -- the falls wood
grove("Cedar", 8, 250, 320, -390, -270, 10, 0.85, 1.1) -- below the pass
grove("Cedar", 8, -460, -290, -110, -66, 8, 0.8, 1) -- along the town's north wall
grove("Cedar", 8, -20, 110, -190, -110, 10, 0.8, 1) -- by the sake hall steps
grove("Cedar", 6, -500, -470, 150, 390, 8, 0.9, 1.1) -- the west edge
grove("Bamboo", 8, -140, -90, -330, -200, 8, 0.9, 1.1) -- west of the sake hall
grove("Maple", 18, -260, 470, 200, 390, 14, 0.85, 1.15) -- the south
grove("Maple", 6, -250, -60, 40, 110, 14, 0.85, 1.1) -- between the road and the trail
grove("Maple", 6, 240, 340, 30, 120, 14, 0.85, 1.1)
grove("Maple", 5, 120, 340, -130, -40, 14, 0.85, 1.1)

----------------------------------------------------------------------------------------------------
-- Ground clutter: grass, ferns, mossy stones, fallen leaves, bushes (no collision), off the roads, water, plazas
----------------------------------------------------------------------------------------------------

local scatter = {}
local CLUTTER_KEEP = { { TOWN_WP.X, TOWN_WP.Z, 34 }, { BRIDGE_WP.X, BRIDGE_WP.Z, 22 }, { PASS_WP.X, PASS_WP.Z, 20 }, { BOSS.X, BOSS.Z, 48 }, { GATE_AT.X, -362, 32 }, { KAPPA_POND.X, KAPPA_POND.Z, 34 }, { -430, 100, 18 } }
local function clutterClear(x: number, z: number): boolean
	if nearAny(x, z, CLUTTER_KEEP) then
		return false
	end
	if polyDistance(x, z, STREAM) < 9 then
		return false
	end
	for _, r in roads do
		if polyDistance(x, z, r.Points) < r.Width / 2 then
			return false
		end
	end
	return true
end
local function scatterAt(kind: string, x: number, z: number, scale: number, options: any?)
	if clutterClear(x, z) then
		table.insert(scatter, { kind, x, z, rng:NextNumber(0, 360), scale, 0, options })
	end
end
for _ = 1, 640 do
	local x, z = rng:NextNumber(-500, 500), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.34 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.9, 1.4))
	elseif roll < 0.56 then
		scatterAt("Fern", x, z, rng:NextNumber(0.8, 1.3))
	elseif roll < 0.74 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.3))
	elseif roll < 0.9 then
		scatterAt("Leaves", x, z, rng:NextNumber(1.1, 1.6))
	else
		scatterAt("Shrub", x, z, rng:NextNumber(0.7, 1.1))
	end
end
-- ferns and leaves under the trees, scree under the cliffs, reeds along the water
for _, p in props do
	if (p[1] == "Cedar" or p[1] == "Maple") and rng:NextNumber() < 0.7 then
		local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(3, 7)
		scatterAt(if p[1] == "Cedar" then "Fern" else "Leaves", p[2] + math.cos(a) * d, p[3] + math.sin(a) * d, rng:NextNumber(1, 1.4))
	end
end
for _ = 1, 120 do
	local side = rng:NextInteger(1, 2)
	local x, z
	if side == 1 then
		x, z = rng:NextNumber(-490, 490), rng:NextNumber(-396, -378)
	else
		x, z = rng:NextNumber(-498, -480), rng:NextNumber(-380, 380)
	end
	scatterAt("Rock", x, z, rng:NextNumber(1, 2))
end
for _ = 1, 90 do
	local i = rng:NextInteger(1, #STREAM - 1)
	local a, b = STREAM[i], STREAM[i + 1]
	local t = rng:NextNumber()
	local x, z = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
	local side = if rng:NextNumber() < 0.5 then -1 else 1
	scatterAt("Tuft", x + side * rng:NextNumber(9, 14), z + rng:NextNumber(-4, 4), rng:NextNumber(1, 1.5))
end
for _ = 1, 30 do
	local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(34, 44)
	scatterAt("Tuft", KAPPA_POND.X + math.cos(a) * d, KAPPA_POND.Z + math.sin(a) * d, rng:NextNumber(1.1, 1.6))
end

----------------------------------------------------------------------------------------------------
-- The zone
----------------------------------------------------------------------------------------------------

return table.freeze({
	Id = "Yomi",
	Name = "The Lantern Road",
	Level = table.freeze({ 15, 25 }),
	FloorY = FLOOR + 2, -- see Outskirts: a solid voxel layer renders 2 studs above its top
	Region = table.freeze({ Center = Vector3.zero, HalfSizeX = 520, HalfSizeZ = 410 }),
	Theme = "Yomi",
	Kit = "Yomi",
	Scatter = scatter,
	LightScale = 0.8, -- dusk: the lanterns are the light here
	MaxLights = 64,
	-- mossy greens, dark stone, damp earth (WorldService / the client set these terrain material colours)
	MaterialColors = table.freeze({
		Grass = Color3.fromRGB(66, 90, 56),
		LeafyGrass = Color3.fromRGB(78, 102, 60),
		Ground = Color3.fromRGB(104, 88, 70), -- lighter paths and town ground (the town was dark mud)
		Mud = Color3.fromRGB(74, 64, 54),
		Rock = Color3.fromRGB(84, 86, 92),
		Slate = Color3.fromRGB(72, 74, 82),
		Basalt = Color3.fromRGB(52, 52, 60),
		Cobblestone = Color3.fromRGB(110, 108, 102),
		Pavement = Color3.fromRGB(138, 134, 124),
	}),
	WaterColor = Color3.fromRGB(44, 76, 84),
	WaterTransparency = 0.4,
	WaterReflectance = 0.5,
	WaterWaveSize = 0.1,
	Greybox = table.freeze({ Material = "Slate", Color = Color3.fromRGB(124, 124, 118), Dark = Color3.fromRGB(86, 86, 84), Floor = Color3.fromRGB(98, 94, 88) }),
	ClutterColors = table.freeze({
		Rock = table.freeze({ Color3.fromRGB(96, 98, 100), Color3.fromRGB(112, 114, 110), Color3.fromRGB(78, 82, 88) }),
		Shrub = Color3.fromRGB(74, 58, 46),
		ShrubLeaf = Color3.fromRGB(62, 96, 56),
		Tuft = Color3.fromRGB(88, 120, 64),
		TuftDry = Color3.fromRGB(150, 132, 80),
		Fern = Color3.fromRGB(64, 108, 62),
		Leaves = table.freeze({ Color3.fromRGB(186, 64, 40), Color3.fromRGB(214, 120, 48), Color3.fromRGB(150, 86, 46), Color3.fromRGB(198, 160, 72) }),
	}),
	ClearSize = Vector3.new(2700, 300, 2500),
	StartWaypoint = "Yomi_Town",
	Waypoints = table.freeze({
		table.freeze({ Id = "Yomi_Town", Name = "Kagerō Rest", Position = TOWN_WP, Town = true }),
		table.freeze({ Id = "Yomi_Moonbridge", Name = "Moonbridge", Position = BRIDGE_WP }),
		table.freeze({ Id = "Yomi_Pass", Name = "Thousand Lantern Pass", Position = PASS_WP }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "KageroRest", Name = "Kagerō Rest", Center = TOWN, Radius = 125 }),
	}),
	Town = table.freeze({
		Id = "KageroRest",
		Name = "Kagerō Rest",
		Center = TOWN,
		Waypoint = "Yomi_Town",
		Stash = v(-405, 8),
		Vendors = table.freeze({
			table.freeze({ Id = "Weapons", Name = "Swordsmith", Position = v(-400, 85) }),
			table.freeze({ Id = "Armor", Name = "Armorer", Position = v(-340, 85) }),
		}),
	}),
	-- Regions (wave 4, Shared/Online/Regions): levels rise from Kagero Rest (west) along the Lantern Road east and north
	-- to the Thousand Lantern Pass (on to Asphodel). One yokai family per region.
	Regions = table.freeze({
		table.freeze({ Id = "KappaShallows", Name = "Kappa Shallows", Center = v(-170, 200), Radius = 105, Levels = table.freeze({ 15, 16 }), Theme = "River Kappa" }),
		table.freeze({ Id = "TenguCrags", Name = "Tengu Crags", Center = v(-240, -220), Radius = 110, Levels = table.freeze({ 16, 19 }), Theme = "Mountain Yokai" }),
		table.freeze({ Id = "Moonbridge", Name = "Moonbridge", Center = BRIDGE_WP, Radius = 70, Levels = table.freeze({ 18, 19 }), Theme = "The Lantern Road" }),
		table.freeze({ Id = "RestlessGraves", Name = "Restless Graves", Center = v(175, 190), Radius = 110, Levels = table.freeze({ 19, 21 }), Theme = "Hopping Dead" }),
		table.freeze({ Id = "SilkHollow", Name = "Silk Hollow", Center = v(210, -215), Radius = 100, Levels = table.freeze({ 20, 23 }), Theme = "Jorogumo Brood" }),
		table.freeze({ Id = "OniSteps", Name = "Oni Steps", Center = v(430, 85), Radius = 95, Levels = table.freeze({ 23, 25 }), Theme = "The Oni Warband" }),
		table.freeze({ Id = "LanternPass", Name = "Thousand Lantern Pass", Center = PASS_WP, Radius = 70, Levels = table.freeze({ 24, 25 }), Theme = "The Way to Asphodel" }),
		table.freeze({ Id = "SakeHall", Name = "Shuten-dōji's Sake Hall", Center = BOSS, Radius = 75, Levels = table.freeze({ 25, 25 }), Theme = "Shuten-dōji" }),
	}),
	Camps = table.freeze({
		table.freeze({
			Id = "KappaShallows",
			Name = "Kappa Shallows",
			Region = "KappaShallows",
			Center = v(-180, 190),
			Radius = 55,
			Level = table.freeze({ 15, 16 }),
			-- river kappa, and now and then a kappa elder (wave 5 bestiary) wading up from the deep pools
			Mobs = table.freeze({ { "kappa", 4 }, { "kappa_elder", 1 } }),
			Count = 6,
			Packs = 2,
			Spots = table.freeze({ v(-210, 200), v(-160, 170) }),
			EliteChance = 0.04,
			Respawn = 50,
		}),
		table.freeze({
			Id = "TenguCrags",
			Name = "Tengu Crags",
			Region = "TenguCrags",
			Center = v(-240, -220),
			Radius = 58,
			Level = table.freeze({ 16, 19 }),
			-- tengu packs, and the sickle-weasels that ride the crag winds with them
			Mobs = table.freeze({ { "tengu", 3 }, { "kamaitachi", 2 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-262, -200), v(-222, -238) }),
			EliteChance = 0.06,
			Respawn = 55,
		}),
		table.freeze({
			Id = "RestlessGraves",
			Name = "Restless Graves",
			Region = "RestlessGraves",
			Center = v(175, 190),
			Radius = 65,
			Level = table.freeze({ 19, 21 }),
			-- hopping dead, and the starving bone-giants (gashadokuro, wave 5) the unburied heap into
			Mobs = table.freeze({ { "jiangshi", 4 }, { "gashadokuro", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(138, 178), v(208, 172), v(182, 222) }),
			EliteChance = 0.07,
			Respawn = 60,
		}),
		table.freeze({
			Id = "SilkHollow",
			Name = "Silk Hollow",
			Region = "SilkHollow",
			Center = v(210, -215),
			Radius = 60,
			Level = table.freeze({ 20, 23 }),
			-- the spider-women, and the drained travellers they keep in their webs
			Mobs = table.freeze({ { "jorogumo", 3 }, { "jiangshi", 1 } }),
			Count = 7,
			Packs = 3,
			Spots = table.freeze({ v(188, -195), v(234, -222), v(205, -248) }),
			EliteChance = 0.08,
			Respawn = 60,
		}),
		table.freeze({
			Id = "OniSteps",
			Name = "Oni Steps",
			Region = "OniSteps",
			Center = v(430, 85),
			Radius = 60,
			Level = table.freeze({ 23, 25 }),
			-- the oni warband and its tengu sentries
			Mobs = table.freeze({ { "oni", 3 }, { "tengu", 1 }, { "nian", 1 } }), -- nian: wave 5 bestiary, the warband's war-beast
			Count = 7,
			Packs = 3,
			Spots = table.freeze({ v(404, 82), v(450, 102), v(438, 58) }),
			EliteChance = 0.15,
			Respawn = 75,
		}),
	}),
	Boss = table.freeze({
		Id = "ShutenDoji",
		Name = "Shuten-dōji",
		MobId = "shuten_doji",
		Level = 25,
		Respawn = 600,
		Center = BOSS,
		Radius = 52,
		Spawn = v(BOSS.X, BOSS.Z - 12),
		Facing = Vector3.new(0, 0, 1),
	}),
	Gate = table.freeze({
		Id = "YomiGate",
		Name = "Yomi Shrine",
		Dungeon = "Yomi",
		Position = v(GATE_AT.X, -374),
		Yaw = 180,
	}),
	-- the west pass back to the Outskirts, the north pass on to the Fields of Asphodel
	Exits = table.freeze({
		table.freeze({ Id = "Yomi_West", Name = "Sunscorched Outskirts", To = "Outskirts", Center = v(-510, 40), HalfSize = Vector3.new(10, 0, 22) }),
		table.freeze({ Id = "Yomi_North", Name = "Fields of Asphodel", To = "Asphodel", Center = v(NORTH_EXIT_X, -400), HalfSize = Vector3.new(26, 0, 10) }),
	}),
	Entries = table.freeze({
		Outskirts = table.freeze({ Position = v(-482, 40), Facing = Vector3.new(1, 0, 0) }),
		Asphodel = table.freeze({ Position = v(NORTH_EXIT_X, -362), Facing = Vector3.new(0, 0, 1) }),
	}),
	Roads = table.freeze(roads),
	Rivers = table.freeze(rivers),
	Terrain = table.freeze(terrain),
	Props = table.freeze(props),
	Collision = table.freeze(collision),
})
