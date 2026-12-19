-- Zone 1 of Pantheon Online: the Sunscorched Outskirts (roblox/ONLINE.md "Zone 1"). The level 1-15 starter desert at
-- the edge of the Necropolis: the walled oasis town Helios' Rest, the Sunken Warden's arena and the Necropolis gate in
-- the west (levels 1-10), and past the Eastern Scarp (wave 5, "One World": the zone doubled in size) the Gilded Reach
-- (levels 10-15): the caravanserai of the Last Well, the Scarab Dunes, the Robbers' Cache, the Serpent Wadi, the
-- Obelisk Field, the Gilded Vaults, the Gilded Hollow and the Sunrise Pass out to the Lantern Road. Pure data (shared
-- by server and client); WorldService builds it, the client reads positions for the map.
--
-- Frame: every position here is LOCAL to the zone origin (Config.Online.WorldOrigin), studs, +Y up, -Z north
-- (screen-up). Walkable ground is flat at FloorY (MobService moves mobs on a flat floor): height only exists in
-- impassable things (cliffs, mesas, dunes, walls, props), and WorldService gives every raised terrain shape an
-- invisible collision footprint so mobs, projectiles and dashes stop at it too.
--
-- Fields:
--   Region     { Center, HalfSizeX, HalfSizeZ }: the playable rectangle (MovementValidation / MobService / BotService)
--   FloorY     walkable height (local)
--   Waypoints  { { Id, Name, Position, Town? } }; StartWaypoint = the first one every character has
--   SafeZones  { { Id, Name, Center, Radius } }: mobs never enter, players inside take (and deal) no damage
--   Town       { Id, Name, Center, Waypoint, Stash = Vector3, Vendors = { { Id, Name, Position } } }
--   Camps      { { Id, Name, Center, Radius, Level = {min, max}, Mobs = {{ mobId, weight }}, Count, Packs?, Spots?,
--               EliteChance, Respawn } }: Spots = pack centres (local); else Packs spots round the centre
--   Boss       { Id, Name, MobId, Level, Respawn, Center, Radius, Spawn, Facing }: the zone boss and its arena
--   Gate       { Id, Name, Dungeon, Position, Yaw }: the dungeon entrance marker (wired in wave 2)
--   Terrain    fill list, in order: { Shape = "Block"|"Ball"|"Cylinder"|"Wedge", Material (Enum.Material name),
--               Center, Size? (Block / Wedge), Radius? (Ball / Cylinder), Height? (Cylinder), Yaw?, Solid? }. Solid:
--               true = always gets collision (water), false = never; nil = collision when it rises above the floor.
--   Props      { { pieceId, x, z, yaw?, scale?, y? } }: Necropolis kit pieces (Kit_Necropolis ids) or WorldService's
--               own props (Palm, Waypoint, Stash, Vendor, Tent, Banner, Bridge, ColossusLegs, ColossusHead,
--               ColossusHand, NecropolisGate). A 7th field (table) passes options (e.g. { Id = "..." }).
--   Collision  { { cx, cy, cz, sx, sy, sz, yaw } }: extra invisible boxes (town walls); tall ones are raised to 50.
--   Exits      { { Id, Name, To, Center, HalfSize = Vector3(hx, 0, hz) } }: walking into the box travels to zone To
--   Entries    { [fromZoneId] = { Position, Facing } }: where arrivals from that zone appear

local FLOOR = 0
local rng = Random.new(20261215) -- deterministic: client and server get the same zone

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
-- Terrain helpers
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

-- A winding road: strips between the points, a disc at each bend so corners stay round.
local function road(material: string, width: number, points: { { number } })
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		strip(material, a[1], a[2], b[1], b[2], width)
	end
	for _, p in points do
		patch(material, p[1], p[2], width / 2)
	end
end

-- A sand dune whose cap rises `cap` studs above the floor (impassable).
local function dune(x: number, z: number, radius: number, cap: number, material: string?)
	ball(material or "Sand", x, FLOOR + cap - radius, z, radius)
end

-- A layered sandstone mesa: a wide base, a stepped middle and a narrower top (impassable).
local function mesa(x: number, z: number, radius: number, height: number)
	cylinder("Sandstone", x, FLOOR + height * 0.3 - 4, z, height * 0.6 + 8, radius)
	cylinder("Rock", x + rng:NextNumber(-2, 2), FLOOR + height * 0.62, z + rng:NextNumber(-2, 2), height * 0.28, radius * 0.82)
	cylinder("Sandstone", x + rng:NextNumber(-3, 3), FLOOR + height * 0.86, z + rng:NextNumber(-3, 3), height * 0.24, radius * 0.62)
	-- tumbled boulders at its foot
	for _ = 1, 3 do
		local angle = rng:NextNumber(0, math.pi * 2)
		local r = radius + rng:NextNumber(-2, 3)
		ball("Rock", x + math.cos(angle) * r, FLOOR + rng:NextNumber(0, 3), z + math.sin(angle) * r, rng:NextNumber(5, 8))
	end
end

-- A water channel along `points` (carved below the floor, with grassy banks). Its water is solid collision except
-- in a gap of `gap` studs at `bridge` = { segment index, t } where a bridge crosses it.
local function river(points: { { number } }, width: number, bridge: { number }?, gap: number?)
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
		if bridge and bridge[1] == i then
			local t, half = bridge[2], (gap or 12) / 2
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local length = math.sqrt(dx * dx + dz * dz)
			local t0, t1 = t - half / length, t + half / length
			water(a[1], a[2], a[1] + dx * t0, a[2] + dz * t0, true)
			water(a[1] + dx * t0, a[2] + dz * t0, a[1] + dx * t1, a[2] + dz * t1, false)
			water(a[1] + dx * t1, a[2] + dz * t1, b[1], b[2], true)
		else
			water(a[1], a[2], b[1], b[2], true)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Prop helpers
----------------------------------------------------------------------------------------------------

local function prop(id: string, x: number, z: number, yaw: number?, scale: number?, y: number?, options: { [string]: any }?)
	table.insert(props, { id, x, z, yaw or 0, scale or 1, y or 0, options })
end

-- `n` props evenly round a circle, skipping the arc within `gapHalf` degrees of `gapAt` (angle 0 = +X, 90 = +Z).
local function ring(ids: { string }, cx: number, cz: number, radius: number, n: number, gapAt: number?, gapHalf: number?)
	for i = 0, n - 1 do
		local angle = i * 360 / n
		local skip = false
		if gapAt then
			local diff = math.abs(((angle - gapAt + 180) % 360) - 180)
			skip = diff <= (gapHalf or 20)
		end
		if not skip then
			local r = math.rad(angle)
			prop(ids[i % #ids + 1], cx + math.cos(r) * radius, cz + math.sin(r) * radius, rng:NextNumber(0, 360))
		end
	end
end

-- A wall of 9-stud kit segments from (x1, z1) to (x2, z2) facing `yaw` (the piece's -Z side looks that way), with
-- openings { {from, to} } measured in studs along the wall. Collision: one 3-stud-thick box per solid run.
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

----------------------------------------------------------------------------------------------------
-- The ground: sand everywhere, then the town, the roads and the camp grounds on top (all flat)
----------------------------------------------------------------------------------------------------

block("Sand", 0, FLOOR - 8, 0, 1200, 16, 1000, 0, false)
-- pale wind-swept patches and packed earth so the desert floor isn't one colour
for _ = 1, 26 do
	local x, z = rng:NextNumber(-480, 480), rng:NextNumber(-380, 380)
	patch(if rng:NextNumber() < 0.5 then "Limestone" else "Ground", x, z, rng:NextNumber(10, 26))
end

-- Helios' Rest: sandstone town square, pavement main street and plaza
block("Sandstone", -360, FLOOR - 2, 250, 200, 4, 180, 0, false)
strip("Pavement", -262, 250, -350, 250, 16)
patch("Pavement", -300, 250, 26)
patch("Cobblestone", -300, 186, 14) -- the shrine of Helios
strip("Pavement", -360, 162, -330, 232, 12) -- north gate to the plaza

-- the oasis: grass, mud bank, then water in a carved basin
local POND = v(-395, 262)
patch("LeafyGrass", POND.X, POND.Z, 42)
patch("Grass", POND.X, POND.Z, 34)
patch("Mud", POND.X, POND.Z, 27)
cylinder("Air", POND.X, FLOOR - 4, POND.Z, 8, 22, false)
cylinder("Water", POND.X, FLOOR - 5.5, POND.Z, 5, 22, true)

-- the spring channel: from a waterfall in the western cliffs, through the town wall, into the oasis
river({ { -503, 80 }, { -482, 130 }, { -462, 186 }, { -440, 222 }, { -414, 250 } }, 12, { 4, 0.5 }, 12)

-- roads (sandstone) and trails (packed earth)
road("Sandstone", 16, { { -262, 250 }, { -225, 258 }, { -190, 278 }, { -160, 300 }, { -128, 296 }, { -110, 250 }, { -95, 190 }, { -80, 130 }, { -62, 80 }, { -50, 40 } })
road("Sandstone", 16, { { -50, 40 }, { -20, 90 }, { 2, 140 } })
road("Sandstone", 16, { { 208, 140 }, { 245, 100 }, { 268, 40 }, { 285, -20 }, { 290, -60 } })
road("Sandstone", 14, { { 290, -60 }, { 330, -125 }, { 370, -190 }, { 392, -245 } })
road("Sandstone", 16, { { -50, 40 }, { -15, -15 }, { 40, -70 }, { 100, -120 }, { 150, -170 }, { 130, -240 }, { 95, -300 }, { 68, -345 } })
road("Sandstone", 14, { { 208, 140 }, { 260, 185 }, { 310, 225 }, { 338, 248 } })
road("Ground", 12, { { -360, 160 }, { -350, 100 }, { -335, 40 }, { -330, -60 }, { -325, -150 }, { -290, -205 }, { -200, -215 }, { -90, -190 }, { 20, -165 }, { 90, -160 } })
road("Ground", 10, { { -50, 40 }, { -150, 22 }, { -235, -5 }, { -300, -35 } })

-- Sphinx Crossing: an old paved crossroads
patch("Limestone", -50, 40, 40)
patch("Cobblestone", -50, 40, 28)
patch("Pavement", -50, 40, 12)

-- the Priests' Causeway: a paved processional way lined with columns
block("Limestone", 105, FLOOR - 2, 140, 232, 4, 44, 0, false)
block("Pavement", 105, FLOOR - 2, 140, 216, 4, 30, 0, false)
for x = 15, 195, 20 do
	block("Cobblestone", x, FLOOR - 2, 140, 4, 4, 30, 0, false) -- joints between the great slabs
end

-- Hound Flats: a cracked salt pan
patch("Salt", 150, -170, 96)
for _ = 1, 7 do
	patch("Limestone", 150 + rng:NextNumber(-70, 70), -170 + rng:NextNumber(-70, 70), rng:NextNumber(6, 14))
end

-- the Broken Colossi: packed earth and toppled paving
patch("Ground", 395, -250, 82)
for _ = 1, 6 do
	patch("Pavement", 395 + rng:NextNumber(-55, 55), -250 + rng:NextNumber(-55, 55), rng:NextNumber(6, 12))
end

-- the Sunken Warden's arena: a sunken court of slabs ringed by a raised rim
patch("Sandstone", 385, 255, 64)
patch("Cobblestone", 385, 255, 46)
patch("Pavement", 385, 255, 20)

-- the Necropolis gate plaza
patch("Cobblestone", 60, -355, 32)
strip("Pavement", 60, -340, 60, -378, 18)

-- Dune Fringe: soft sand with a few limestone flags
patch("Limestone", -150, 270, 9)
patch("Limestone", -112, 322, 7)

----------------------------------------------------------------------------------------------------
-- Boundaries: tall rock and sandstone cliffs north, west and east; low dunes on the camera (south) side
----------------------------------------------------------------------------------------------------

local function nearGate(x: number): boolean
	return math.abs(x - 60) < 42
end

-- north: cliff bodies of varying height, a jagged boulder face, sandstone spires
for x = -600, 600, 60 do
	local h = rng:NextNumber(40, 62)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Sandstone", x + 30, FLOOR + h / 2 - 8, -446, 64, h + 16, 82)
end
for x = -540, 540, 24 do
	if not nearGate(x) then
		local r = rng:NextNumber(12, 20)
		ball(if rng:NextNumber() < 0.5 then "Rock" else "Sandstone", x + rng:NextNumber(-6, 6), FLOOR + rng:NextNumber(4, 14), -408 + rng:NextNumber(-6, 2), r)
	end
end
for x = -500, 500, 70 do
	if not nearGate(x) then
		local h = rng:NextNumber(55, 80)
		cylinder("Sandstone", x + rng:NextNumber(-15, 15), FLOOR + h / 2 - 4, -432 + rng:NextNumber(-8, 4), h, rng:NextNumber(10, 15))
	end
end
-- the gate's cliff: a sheer sandstone face carved round the entrance
block("Sandstone", 60, FLOOR + 26, -428, 96, 68, 40)
wedge("Rock", 6, FLOOR + 14, -404, 14, 36, 16, 90)
wedge("Rock", 114, FLOOR + 14, -404, 14, 36, 16, -90)

-- west: a sandstone escarpment, the spring's waterfall in a notch
for z = -500, 500, 60 do
	local h = rng:NextNumber(38, 58)
	block(if rng:NextNumber() < 0.6 then "Sandstone" else "Rock", -547, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
end
for z = -400, 400, 24 do
	if math.abs(z - 80) > 26 then
		ball(if rng:NextNumber() < 0.5 then "Sandstone" else "Rock", -508 + rng:NextNumber(-2, 6), FLOOR + rng:NextNumber(4, 14), z + rng:NextNumber(-6, 6), rng:NextNumber(12, 19))
	end
end
block("Water", -508, FLOOR + 14, 80, 4, 32, 18, 0, true) -- the waterfall sheet against the cliff
ball("Rock", -506, FLOOR + 30, 66, 9)
ball("Rock", -506, FLOOR + 30, 94, 9)

-- east: the Eastern Scarp, rock cliffs a little lower than the rest (the camera turns toward them in the world). Two
-- gaps cross it into the Gilded Reach (wave 5): the old pass at z = EAST_PASS (about 52 studs between the cliffs) and
-- the south gap at z = SOUTH_GAP. The skipped shapes still draw their random numbers, so everything after them comes
-- out exactly as before the gaps existed.
local EAST_PASS = -112
local SOUTH_GAP = 126
for z = -500, 500, 60 do
	local h = rng:NextNumber(30, 44)
	if math.abs(z + 30 - EAST_PASS) >= 20 and math.abs(z + 30 - SOUTH_GAP) >= 20 then
		block("Rock", 547, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	end
end
for z = -400, 400, 26 do
	local material = if rng:NextNumber() < 0.7 then "Rock" else "Basalt"
	local bx, by, bz, br = 508 + rng:NextNumber(-6, 2), FLOOR + rng:NextNumber(2, 10), z + rng:NextNumber(-6, 6), rng:NextNumber(11, 18)
	if math.abs(z - EAST_PASS) >= 34 and math.abs(z - SOUTH_GAP) >= 40 then
		ball(material, bx, by, bz, br)
	end
end
-- the trail from Colossus Watch through the pass and on into the Gilded Reach
road("Ground", 12, { { 304, -66 }, { 380, -92 }, { 450, -108 }, { 512, -112 }, { 660, -112 } })

-- south: a sea of low dunes (they never hide the player from the camera)
block("Sand", 0, FLOOR + 1, 458, 1200, 18, 80)
for x = -560, 560, 38 do
	dune(x + rng:NextNumber(-8, 8), 428 + rng:NextNumber(-6, 8), rng:NextNumber(30, 44), rng:NextNumber(8, 13))
end

----------------------------------------------------------------------------------------------------
-- Backdrop: the desert past the playable edge, so the camera never sees the world end. Ground runs out to ~1100
-- studs from the centre, ringed by big mountains (rock / sandstone massifs and spires) and a far dune sea to the
-- south; the zone lighting's dusty haze swallows what lies past them. Solid = false: outside the Region nothing can
-- reach them, so they need no collision.
----------------------------------------------------------------------------------------------------

-- Wave 5: the playable desert runs REACH_SHIFT studs further east (the Gilded Reach), so the east backdrop moves out
-- by that much; the Reach's own ground, cliffs and backdrop are laid at the end of this file.
local REACH_SHIFT = 960
-- the far ground goes FIRST in the fill order (later fills overwrite it), so it never buries the oasis or the channel
table.insert(terrain, 1, { Shape = "Block", Material = "Sand", Center = Vector3.new(REACH_SHIFT / 2, FLOOR - 8, 0), Size = Vector3.new(2600 + REACH_SHIFT, 16, 2400), Yaw = 0, Solid = false })
-- the massifs: north, west and east, a band 600-1000 studs out, with gaps filled by spires
local function massif(x: number, z: number)
	local h = rng:NextNumber(70, 150)
	local w = rng:NextNumber(110, 190)
	local material = if rng:NextNumber() < 0.55 then "Sandstone" else "Rock"
	block(material, x, FLOOR + h / 2 - 10, z, w, h + 20, rng:NextNumber(110, 170), rng:NextNumber(-25, 25), false)
	-- a stepped cap and a skirt of scree so the silhouette isn't a box
	block(if material == "Rock" then "Sandstone" else "Rock", x + rng:NextNumber(-20, 20), FLOOR + h + rng:NextNumber(4, 16), z + rng:NextNumber(-20, 20), w * 0.6, rng:NextNumber(14, 30), w * 0.55, rng:NextNumber(-30, 30), false)
	ball("Rock", x + rng:NextNumber(-w / 2, w / 2), FLOOR + rng:NextNumber(0, 12), z + rng:NextNumber(-40, 40), rng:NextNumber(22, 38), false)
end
for x = -1050, 1050, 140 do
	massif(x + rng:NextNumber(-30, 30), -640 - rng:NextNumber(0, 160))
end
for z = -900, 700, 140 do
	massif(-720 - rng:NextNumber(0, 160), z + rng:NextNumber(-30, 30))
	massif(720 + REACH_SHIFT + rng:NextNumber(0, 160), z + rng:NextNumber(-30, 30))
end
for _ = 1, 22 do
	local side = rng:NextInteger(1, 3)
	local x, z
	if side == 1 then
		x, z = rng:NextNumber(-900, 900), rng:NextNumber(-600, -520)
	elseif side == 2 then
		x, z = rng:NextNumber(-680, -600), rng:NextNumber(-700, 600)
	else
		x, z = rng:NextNumber(600, 680) + REACH_SHIFT, rng:NextNumber(-700, 600)
	end
	local h = rng:NextNumber(60, 110)
	cylinder("Sandstone", x, FLOOR + h / 2 - 6, z, h, rng:NextNumber(12, 22), false)
end
-- the far south: rolling dunes out to the haze (low, so the camera looks over them)
for x = -1200, 1200, 90 do
	for z = 540, 1100, 110 do
		ball("Sand", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(30, 44), z + rng:NextNumber(-30, 30), rng:NextNumber(55, 75), false)
	end
end

----------------------------------------------------------------------------------------------------
-- Interior landforms: the jackal ravine, mesas and open dunes
----------------------------------------------------------------------------------------------------

-- Jackal Ravine: rock walls either side of the trail north of town (the east wall opens for the crossing trail)
block("Rock", -408, FLOOR + 14, -70, 34, 44, 240)
block("Rock", -256, FLOOR + 12, -127, 30, 40, 126)
block("Rock", -256, FLOOR + 12, 26, 30, 40, 34)
for z = -186, 46, 20 do
	ball("Rock", -390 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(4, 14), z + rng:NextNumber(-4, 4), rng:NextNumber(10, 15))
	if z < -64 or z > 10 then
		ball("Rock", -272 + rng:NextNumber(-3, 3), FLOOR + rng:NextNumber(4, 12), z + rng:NextNumber(-4, 4), rng:NextNumber(10, 14))
	end
end

mesa(-215, -95, 32, 24)
mesa(200, 10, 22, 22)
mesa(480, 60, 36, 26)
mesa(-470, -250, 38, 26)
mesa(-200, 120, 20, 18)
mesa(230, -232, 15, 14)
mesa(-10, 302, 24, 12)
mesa(232, 330, 26, 10)
dune(60, 232, 40, 10)
dune(-60, -112, 44, 9)
dune(302, 120, 36, 8)
dune(-185, 352, 26, 8)
dune(-80, 356, 24, 7)
dune(470, -330, 30, 9)
dune(-470, 380, 34, 10)

-- the boss arena's raised rim (open to the west, where the road comes in)
for i = 0, 17 do
	local angle = i * 20
	local diff = math.abs(((angle - 185 + 180) % 360) - 180)
	if diff > 30 then
		local r = math.rad(angle)
		ball(if i % 3 == 0 then "Rock" else "Sandstone", 385 + math.cos(r) * 74, FLOOR + rng:NextNumber(1, 5), 255 + math.sin(r) * 74, rng:NextNumber(13, 17))
	end
end

----------------------------------------------------------------------------------------------------
-- Helios' Rest: walls, gates, the oasis, the waypoint plaza, stash and (wave 2) vendors
----------------------------------------------------------------------------------------------------

local WALLS = { "wall_0", "wall_1", "wall_2", "wall_3" }
local LOW_WALLS = { "wall_low_0", "wall_low_1" }
-- north wall (gate at x = -360), east wall (gate at z = 250), south wall (camera side), west wall (channel inlet).
-- All low sandstone walls: the tall dungeon wall pieces (WALLS) have the kit's dark void caps, which read as black
-- slabs under an open sky, and a low town wall never hides the player from the 45° camera.
wall(LOW_WALLS, -460, 160, -260, 160, 0, { { 85, 115 } }, 4.5)
wall(LOW_WALLS, -260, 160, -260, 340, -90, { { 75, 105 } }, 4.5)
wall(LOW_WALLS, -260, 340, -460, 340, 180, nil, 4.5)
wall(LOW_WALLS, -460, 340, -460, 160, 90, { { 136, 164 } }, 4.5)
local _ = WALLS
prop("arch_3", -360, 160, 0)
prop("arch_3", -260, 250, 90)
for _, corner in { { -460, 160 }, { -260, 160 }, { -260, 340 }, { -460, 340 } } do
	prop("pillar_0", corner[1], corner[2], 0, 1.5)
	table.insert(collision, { corner[1], FLOOR + 7, corner[2], 6, 14, 6, 0 })
end

-- the oasis: palms round the water (not where the channel comes in)
for i = 0, 10 do
	local angle = i * 360 / 11 + 10
	if math.abs(((angle - 220 + 180) % 360) - 180) > 22 then
		local r = math.rad(angle)
		prop("Palm", POND.X + math.cos(r) * 32, POND.Z + math.sin(r) * 32, rng:NextNumber(0, 360))
	end
end
for _, p in { { -445, 300 }, { -282, 322 }, { -448, 178 }, { -276, 176 }, { -420, 202 } } do
	prop("Palm", p[1], p[2], rng:NextNumber(0, 360))
end
prop("Bridge", -427, 236, yawOf(26, 28) + 90, 1) -- spans the channel

-- the waypoint plaza
prop("FlagPlaza", -300, 250, 0) -- smooth flagstones (was the stair-stepped floor_big_4x4 mosaic)
prop("Waypoint", -300, 250, 0, 1, 0, { Id = "Outskirts_Town" })
prop("Stash", -322, 212, 180)
prop("Vendor", -335, 294, 0, 1, 0, { Id = "Weapons", Name = "Weaponsmith" })
prop("Vendor", -296, 294, 0, 1, 0, { Id = "Armor", Name = "Armorer" })
for _, p in { { -280, 236 }, { -280, 264 }, { -338, 236 }, { -338, 264 } } do
	prop("brazier_0", p[1], p[2], 0)
end
prop("Banner", -272, 226, 0)
prop("Banner", -272, 274, 0)
prop("urn_0", -312, 205, 40)
prop("urn_1", -332, 206, 0)
prop("urn_1", -318, 300, 0)
prop("sarcophagus_0", -350, 296, 90)

-- the shrine of Helios north of the plaza
prop("shrine_0", -300, 180, 180)
prop("brazier_1", -314, 182, 0)
prop("brazier_1", -286, 182, 0)

-- tents of the caravan folk past the oasis
prop("Tent", -432, 318, 15)
prop("Tent", -404, 324, -10)
prop("Tent", -374, 320, 8)
prop("urn_0", -418, 306, 0)
prop("rubble_0", -446, 248, 0)

-- outside the gates
prop("statue_sphinx", -238, 226, -90)
prop("statue_sphinx", -238, 274, -90)
prop("obelisk_0", -382, 142, 0)
prop("obelisk_0", -338, 142, 0)

----------------------------------------------------------------------------------------------------
-- Camps and the ruins round them
----------------------------------------------------------------------------------------------------

-- Dune Fringe (1-2): half-buried shrines in the dunes east of town
prop("rubble_1", -96, 268, 30)
prop("rubble_0", -172, 330, 10)
prop("pillar_2", -152, 254, 0)
prop("pillar_2", -100, 338, 60)
prop("urn_0", -166, 296, 0)
prop("urn_1", -160, 306, 0)
prop("sand_2", -128, 304, 20)
prop("sand_1", -112, 284, 70)
prop("sand_0", -150, 318, 0)
prop("obelisk_0", -176, 268, 0, 0.8)

-- Jackal Ravine (2-4): jackal guardians at its mouth, tombs along the walls
prop("statue_jackal", -352, 36, 180)
prop("statue_jackal", -310, 36, 180)
prop("brazier_0", -362, 46, 0)
prop("brazier_0", -300, 46, 0)
prop("sarcophagus_0", -368, -72, 90)
prop("sarcophagus_1", -292, -52, 20)
prop("sarcophagus_0", -366, -118, 95)
prop("urn_1", -362, -28, 0)
prop("urn_0", -294, -96, 0)
prop("obelisk_0", -364, -150, 0)
prop("pillar_1", -292, -128, 0)
prop("pillar_2", -296, -160, 120)
prop("rubble_1", -350, 6, 80)
prop("statue_jackal", -372, -176, 180)
prop("statue_jackal", -284, -176, 180)

-- Sphinx Crossing waypoint: the old crossroads
prop("Waypoint", -50, 40, 0, 1, 0, { Id = "Outskirts_Crossing" })
prop("statue_sphinx", -84, 14, 90)
prop("obelisk_0", -12, 14, 0)
prop("obelisk_0", -82, 66, 0)
prop("brazier_1", -70, 62, 0)
prop("brazier_1", -22, 24, 0)
prop("arch_3", -35, 65, yawOf(30, 50))
prop("rubble_0", -10, 40, 0)

-- Priests' Causeway (4-5): columns down both sides, sphinxes at the west end, the priests' altar at the east
for i, x in { 15, 35, 55, 75, 95, 115, 135, 155, 175, 195 } do
	local broken = (i % 4 == 2)
	prop(if broken then "pillar_2" else (if i % 2 == 0 then "pillar_0" else "pillar_1"), x, 120, 0)
	broken = (i % 4 == 0)
	prop(if broken then "pillar_2" else (if i % 2 == 0 then "pillar_1" else "pillar_0"), x, 160, 180)
end
prop("statue_sphinx", 8, 110, 90)
prop("statue_sphinx", 8, 170, 90)
prop("brazier_1", 105, 112, 0)
prop("brazier_1", 105, 168, 0)
prop("sarcophagus_1", 60, 176, 0)
prop("sarcophagus_0", 150, 104, 90)
prop("urn_0", 128, 176, 0)
prop("shrine_0", 214, 172, -90)
prop("rubble_1", 170, 182, 15)

-- Hound Flats (5-7): bones of a caravan on the salt
prop("rubble_1", 118, -200, 70)
prop("obelisk_0", 202, -118, 0)
prop("obelisk_0", 214, -126, 0, 0.6)
prop("pillar_2", 92, -196, 40)
prop("sarcophagus_1", 176, -136, 200)
prop("urn_0", 186, -210, 0)
prop("urn_1", 96, -142, 0)
prop("rubble_0", 160, -228, 30)

-- Colossus Watch waypoint: a giant's legs still standing over the road
prop("Waypoint", 290, -60, 0, 1, 0, { Id = "Outskirts_Colossi" })
prop("ColossusLegs", 250, -98, 30, 1.4)
prop("obelisk_0", 312, -46, 0)
prop("brazier_1", 276, -78, 0)
prop("brazier_1", 274, -42, 0)

-- Broken Colossi (7-8): fallen giants of the old kings
-- (polish step 4: scaled up so they read as colossi from the camera, not stumps the height of a tent; the pharaoh's
-- fallen colossus, ServerScriptService/Services/Online/ZoneDress, lies south-east of them)
prop("ColossusLegs", 346, -308, -15, 2.1)
prop("ColossusLegs", 462, -210, 20, 1.8)
prop("ColossusHead", 424, -318, 30, 1.9)
prop("ColossusHand", 334, -200, -20, 1.7)
prop("pillar_2", 372, -282, 0)
prop("pillar_2", 428, -246, 90)
prop("pillar_2", 410, -196, 200)
prop("rubble_1", 382, -318, 10)
prop("rubble_1", 468, -270, 120)
prop("obelisk_0", 474, -170, 0)
prop("brazier_1", 360, -222, 0)
prop("brazier_1", 420, -290, 0)

-- The Sunken Warden's arena: a ring of broken columns, braziers, the court's slabs
local ARENA = v(385, 255)
for i = 0, 15 do
	local angle = i * 22.5
	local diff = math.abs(((angle - 185 + 180) % 360) - 180)
	if diff > 28 then
		local r = math.rad(angle)
		prop(if i % 2 == 0 then "pillar_0" else "pillar_2", ARENA.X + math.cos(r) * 56, ARENA.Z + math.sin(r) * 56, angle + 90)
	end
end
prop("FlagPlaza", ARENA.X, ARENA.Z, 0, 1, 0, { Size = 72 })
for _, angle in { 45, 135, 225, 315, 270 } do
	local r = math.rad(angle)
	prop("brazier_1", ARENA.X + math.cos(r) * 42, ARENA.Z + math.sin(r) * 42, 0)
end
prop("statue_sphinx", 324, 216, -90)
prop("statue_sphinx", 324, 282, -90)

-- The Necropolis gate
prop("NecropolisGate", 60, -392, 180)
prop("statue_sphinx", 34, -372, 180)
prop("statue_sphinx", 86, -372, 180)
prop("obelisk_0", 28, -344, 0)
prop("obelisk_0", 92, -344, 0)
prop("brazier_1", 44, -352, 0)
prop("brazier_1", 76, -352, 0)

-- scattered ruins along the roads
prop("pillar_2", -195, 296, 30)
prop("pillar_1", -108, 150, 0)
prop("rubble_0", -100, 104, 40)
prop("obelisk_0", 30, -40, 0)
prop("pillar_2", 70, -112, 80)
prop("rubble_1", 240, 70, 100)
prop("pillar_2", 262, 160, 10)
prop("urn_0", 316, 214, 0)
prop("pillar_1", 104, -300, 0)
prop("pillar_2", 120, -268, 140)
prop("rubble_0", -248, -200, 0)
prop("obelisk_0", -120, -205, 0)
prop("pillar_2", -30, -180, 70)
prop("sarcophagus_1", -232, 26, 30)
prop("rubble_1", -140, 40, 150)

-- the gaps through the Eastern Scarp, each marked by a pair of obelisks (no randomness: the rest of the zone is
-- unchanged by them). The exit to the Lantern Road moved to the Sunrise Pass at the far east edge (wave 5).
prop("obelisk_0", 488, EAST_PASS - 26, 0, 1.2)
prop("obelisk_0", 488, EAST_PASS + 26, 0, 1.2)
prop("obelisk_0", 488, SOUTH_GAP - 24, 0, 1.2)
prop("obelisk_0", 488, SOUTH_GAP + 24, 0, 1.2)

----------------------------------------------------------------------------------------------------
-- The zone
----------------------------------------------------------------------------------------------------

----------------------------------------------------------------------------------------------------
-- Ground clutter: rocks, dry shrubs, bones and grass tufts (WorldService decor: no collision), denser near the
-- cliffs, camps and the oasis, kept off the town square, the plazas and the boss court. Built after Props.
----------------------------------------------------------------------------------------------------

local scatter = {}
local function clear(x: number, z: number): boolean
	if x > -470 and x < -250 and z > 150 and z < 350 then
		return false -- Helios' Rest (its own dressing)
	end
	for _, spot in { { -50, 40, 22 }, { 290, -60, 22 }, { 385, 255, 60 }, { 60, -350, 40 } } do
		local dx, dz = x - spot[1], z - spot[2]
		if dx * dx + dz * dz < spot[3] * spot[3] then
			return false -- waypoint plazas, the boss court, the gate plaza
		end
	end
	return true
end
local function scatterAt(kind: string, x: number, z: number, scale: number, options: any?)
	if clear(x, z) then
		table.insert(scatter, { kind, x, z, rng:NextNumber(0, 360), scale, 0, options })
	end
end
-- open desert: a loose spread everywhere
for _ = 1, 520 do
	local x, z = rng:NextNumber(-495, 495), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.45 then
		scatterAt("Rock", x, z, rng:NextNumber(0.6, 1.4))
	elseif roll < 0.75 then
		scatterAt("Shrub", x, z, rng:NextNumber(0.7, 1.3))
	elseif roll < 0.95 then
		scatterAt("Tuft", x, z, rng:NextNumber(0.8, 1.3), { Dry = true })
	else
		scatterAt("Bones", x, z, rng:NextNumber(0.8, 1.3))
	end
end
-- scree at the foot of the cliffs
for _ = 1, 160 do
	local side = rng:NextInteger(1, 3)
	local x, z
	if side == 1 then
		x, z = rng:NextNumber(-480, 480), rng:NextNumber(-395, -370)
	elseif side == 2 then
		x, z = rng:NextNumber(-495, -470), rng:NextNumber(-380, 380)
	else
		x, z = rng:NextNumber(470, 495), rng:NextNumber(-380, 380)
	end
	scatterAt("Rock", x, z, rng:NextNumber(1, 2.2))
end
-- the camps: bones and rocks where things live and die
for _, camp in { { -135, 300, 55 }, { -328, -60, 55 }, { 105, 140, 65 }, { 150, -170, 75 }, { 395, -250, 70 } } do
	for _ = 1, 26 do
		local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(0, camp[3])
		scatterAt(if rng:NextNumber() < 0.22 then "Bones" else "Rock", camp[1] + math.cos(a) * d, camp[2] + math.sin(a) * d, rng:NextNumber(0.8, 1.5))
	end
end
-- the spring channel's banks outside town: green tufts
for _ = 1, 40 do
	local t = rng:NextNumber()
	local x, z = -503 + (-462 + 503) * t, 80 + (186 - 80) * t
	scatterAt("Tuft", x + rng:NextNumber(-12, 12), z + rng:NextNumber(-12, 12), rng:NextNumber(0.9, 1.4))
end

----------------------------------------------------------------------------------------------------
-- The Gilded Reach (wave 5: levels 10-15, x 590..1470). Past the Eastern Scarp the desert runs on east to the
-- mountains: the caravanserai of the Last Well (outpost, safe zone, waypoint), the Scarab Dunes (10-12), the
-- Robbers' Cache (11-12), the Serpent Wadi (12-13), the Obelisk Field (13-14), the Gilded Vaults (14-15), the Gilded
-- Hollow (15, the open basin where a world boss can rise) and the Sunrise Pass, the exit to the Lantern Road. Laid
-- after everything above (and after the west's clutter), so the west keeps exactly the same random draws.
----------------------------------------------------------------------------------------------------

local REACH_X0, REACH_X1 = 590, 1470 -- the Reach's playable x span (the scarp stands at x 505..589)
local WELL = v(760, 20) -- the Last Well's waypoint plaza
local WELL_POND = v(802, 56)
local HOLLOW = v(1250, 180) -- the Gilded Hollow's basin
local EXIT_Z = 60 -- the Sunrise Pass
local EXIT_X = 1460

-- the ground: sand under the whole Reach, early in the fill order (after the far ground) so every patch, road and
-- landform below lands on top of it
table.insert(terrain, 2, { Shape = "Block", Material = "Sand", Center = Vector3.new(1060, FLOOR - 8, 0), Size = Vector3.new(1000, 16, 1000), Yaw = 0, Solid = false })
for _ = 1, 24 do
	local x, z = rng:NextNumber(REACH_X0 + 20, REACH_X1 - 30), rng:NextNumber(-380, 380)
	patch(if rng:NextNumber() < 0.5 then "Limestone" else "Ground", x, z, rng:NextNumber(10, 26))
end

-- north: the same cliff wall as the west's, run on to the east edge
for x = 600, 1500, 60 do
	local h = rng:NextNumber(40, 62)
	block(if rng:NextNumber() < 0.6 then "Rock" else "Sandstone", x + 30, FLOOR + h / 2 - 8, -446, 64, h + 16, 82)
end
for x = 600, REACH_X1, 24 do
	local r = rng:NextNumber(12, 20)
	ball(if rng:NextNumber() < 0.5 then "Rock" else "Sandstone", x + rng:NextNumber(-6, 6), FLOOR + rng:NextNumber(4, 14), -408 + rng:NextNumber(-6, 2), r)
end
for x = 620, REACH_X1, 70 do
	local h = rng:NextNumber(55, 80)
	cylinder("Sandstone", x + rng:NextNumber(-15, 15), FLOOR + h / 2 - 4, -432 + rng:NextNumber(-8, 4), h, rng:NextNumber(10, 15))
end
-- east: rock cliffs, the Sunrise Pass at z = EXIT_Z (about 56 studs between them) out toward the Lantern Road
for z = -500, 500, 60 do
	local h = rng:NextNumber(32, 48)
	if math.abs(z + 30 - EXIT_Z) >= 20 then
		block("Rock", REACH_X1 + 37, FLOOR + h / 2 - 8, z + 30, 84, h + 16, 64)
	end
end
for z = -400, 400, 26 do
	local material = if rng:NextNumber() < 0.7 then "Rock" else "Basalt"
	local bx, by, bz, br = REACH_X1 - 2 + rng:NextNumber(-6, 2), FLOOR + rng:NextNumber(2, 10), z + rng:NextNumber(-6, 6), rng:NextNumber(11, 18)
	if math.abs(z - EXIT_Z) >= 34 then
		ball(material, bx, by, bz, br)
	end
end
-- the scarp's east face: tumbled boulders along its foot (the gaps stay open)
for z = -390, 390, 28 do
	local bx, by, bz, br = 592 + rng:NextNumber(-2, 6), FLOOR + rng:NextNumber(3, 12), z + rng:NextNumber(-6, 6), rng:NextNumber(10, 16)
	if math.abs(z - EAST_PASS) >= 36 and math.abs(z - SOUTH_GAP) >= 42 then
		ball(if rng:NextNumber() < 0.6 then "Rock" else "Sandstone", bx, by, bz, br)
	end
end
-- south: the low dune sea carries on east (the camera looks over it)
block("Sand", 1080, FLOOR + 1, 458, 1000, 18, 80)
for x = 600, 1540, 38 do
	dune(x + rng:NextNumber(-8, 8), 428 + rng:NextNumber(-6, 8), rng:NextNumber(30, 44), rng:NextNumber(8, 13))
end

-- backdrop past the Reach: the northern massifs and spires run on, the far dunes roll out east and south
for x = 1190, 2030, 140 do
	massif(x + rng:NextNumber(-30, 30), -640 - rng:NextNumber(0, 160))
end
for _ = 1, 10 do
	local h = rng:NextNumber(60, 110)
	cylinder("Sandstone", rng:NextNumber(900, 1900), FLOOR + h / 2 - 6, rng:NextNumber(-600, -520), h, rng:NextNumber(12, 22), false)
end
for x = 1290, 2190, 90 do
	for z = 540, 1100, 110 do
		ball("Sand", x + rng:NextNumber(-30, 30), FLOOR - rng:NextNumber(30, 44), z + rng:NextNumber(-30, 30), rng:NextNumber(55, 75), false)
	end
end

-- roads: the old trail through the north gap and a new paved road through the south gap meet at the Last Well; the
-- caravan road runs on east to the Sunrise Pass, trails branch to the camps
road("Ground", 12, { { 660, -112 }, { 730, -80 }, { 760, -40 }, { WELL.X, WELL.Z } })
road("Sandstone", 14, { { 268, 40 }, { 340, 90 }, { 430, 135 }, { 520, 125 }, { 600, 135 }, { 680, 90 }, { 730, 45 }, { WELL.X, WELL.Z } })
road("Sandstone", 16, { { WELL.X, WELL.Z }, { 840, 24 }, { 920, 10 }, { 1000, 30 }, { 1080, 45 }, { 1180, 40 }, { 1260, 55 }, { 1340, 70 }, { 1420, 62 }, { 1530, EXIT_Z } })
road("Ground", 10, { { 730, 45 }, { 705, 140 }, { 690, 215 } }) -- to the Scarab Dunes
road("Ground", 10, { { 840, 24 }, { 805, -120 }, { 785, -215 } }) -- to the Robbers' Cache
road("Ground", 10, { { 1000, 30 }, { 1040, -100 }, { 1058, -160 } }) -- to the Obelisk Field
road("Ground", 12, { { 1180, 40 }, { 1240, -60 }, { 1300, -160 }, { 1318, -205 } }) -- to the Gilded Vaults
road("Ground", 12, { { 1180, 40 }, { 1215, 82 }, { HOLLOW.X, HOLLOW.Z - 66 } }) -- to the Gilded Hollow
road("Ground", 10, { { 1080, 45 }, { 1050, 120 }, { 1015, 168 } }) -- to the Serpent Wadi

-- the Last Well: packed earth, a paved waypoint plaza and the well's pool
patch("Ground", WELL.X + 10, WELL.Z + 14, 74)
patch("Cobblestone", WELL.X, WELL.Z, 24)
patch("Pavement", WELL.X, WELL.Z, 12)
patch("LeafyGrass", WELL_POND.X, WELL_POND.Z, 24)
patch("Grass", WELL_POND.X, WELL_POND.Z, 19)
patch("Mud", WELL_POND.X, WELL_POND.Z, 14)
cylinder("Air", WELL_POND.X, FLOOR - 4, WELL_POND.Z, 8, 10, false)
cylinder("Water", WELL_POND.X, FLOOR - 5.5, WELL_POND.Z, 5, 10, true)

-- the Scarab Dunes: soft sand round sunken shrines
patch("Limestone", 690, 265, 22)
dune(610, 330, 30, 9)
dune(775, 335, 26, 8)
dune(790, 200, 22, 7)
dune(595, 210, 24, 7)

-- the Robbers' Cache: trampled earth round the looted storerooms
patch("Ground", 775, -270, 78)
for _ = 1, 5 do
	patch("Pavement", 775 + rng:NextNumber(-50, 50), -270 + rng:NextNumber(-45, 45), rng:NextNumber(6, 11))
end
mesa(690, -335, 28, 22)
mesa(870, -200, 22, 18)

-- the Serpent Wadi: a dry riverbed of cracked mud between low banks
local WADI = { { 870, 380 }, { 930, 290 }, { 1000, 214 }, { 1080, 176 }, { 1135, 120 } }
road("Ground", 30, WADI)
road("Mud", 16, WADI)
for _ = 1, 8 do
	patch("Salt", 1000 + rng:NextNumber(-90, 90), 210 + rng:NextNumber(-50, 50), rng:NextNumber(5, 10))
end
mesa(900, 150, 24, 18)
dune(1120, 335, 34, 9)

-- the Obelisk Field: a limestone pavement of sun-dials
patch("Limestone", 1060, -215, 96)
patch("Pavement", 1060, -215, 60)
for x = 1000, 1120, 30 do
	block("Cobblestone", x, FLOOR - 2, -215, 3, 4, 110, 0, false) -- the dial lines
end
mesa(880, -90, 28, 22)
mesa(1180, -120, 30, 24)
dune(960, -330, 30, 9)

-- the Gilded Vaults: the paved forecourt of a treasury built by a god of wealth
patch("Sandstone", 1320, -255, 80)
patch("Cobblestone", 1320, -255, 62)
patch("Pavement", 1320, -300, 30)
mesa(1430, -330, 26, 20)

-- the Gilded Hollow: a sunken court ringed by a raised rim, open to the north where the trail comes in
patch("Sandstone", HOLLOW.X, HOLLOW.Z, 66)
patch("Cobblestone", HOLLOW.X, HOLLOW.Z, 48)
patch("Pavement", HOLLOW.X, HOLLOW.Z, 22)
for i = 0, 17 do
	local angle = i * 20
	local diff = math.abs(((angle - 270 + 180) % 360) - 180)
	if diff > 30 then
		local r = math.rad(angle)
		local material = if i % 3 == 0 then "Rock" else "Sandstone"
		local x, z = HOLLOW.X + math.cos(r) * 76, HOLLOW.Z + math.sin(r) * 76
		local y, radius = FLOOR + rng:NextNumber(1, 5), rng:NextNumber(13, 17)
		-- the rim on the camera's side (south-east: the iso camera looks from +X +Z) is a low flat-topped bank (6
		-- studs, the same or a wider collision footprint) with its hump pushed 14 studs outward, so it stays a wall
		-- but no longer hides the hero fighting in the court (audit shot 37); same random draws as before
		if math.abs(((angle - 45 + 180) % 360) - 180) <= 70 then
			cylinder(material, x, FLOOR + 1, z, 10, radius)
			ball(material, HOLLOW.X + math.cos(r) * 90, FLOOR - 3, HOLLOW.Z + math.sin(r) * 90, radius * 0.9)
		else
			ball(material, x, y, z, radius)
		end
	end
end
mesa(1380, -60, 26, 20)
dune(1360, 340, 30, 8)
dune(1450, 220, 26, 8)
dune(620, -10, 30, 8)

-- the Sunrise Pass: a paved threshold before the gap in the east cliffs
patch("Cobblestone", 1420, EXIT_Z, 30)
strip("Pavement", 1380, EXIT_Z, 1470, EXIT_Z, 18)

-- props ---------------------------------------------------------------------------------------------

-- the Last Well: a caravanserai of tents round the waypoint and the pool, braziers, banners, a windbreak wall north
prop("FlagPlaza", WELL.X, WELL.Z, 0)
prop("Waypoint", WELL.X, WELL.Z, 0, 1, 0, { Id = "Outskirts_Well" })
for _, p in { { 744, 4 }, { 776, 4 }, { 744, 36 }, { 776, 36 } } do
	prop("brazier_0", p[1], p[2], 0)
end
wall(LOW_WALLS, 700, -40, 742, -40, 0, nil, 4.5)
wall(LOW_WALLS, 778, -40, 830, -40, 0, nil, 4.5)
prop("pillar_0", 700, -40, 0, 1.3)
prop("pillar_0", 830, -40, 0, 1.3)
prop("Tent", 712, 62, 20)
prop("Tent", 738, 80, -8)
prop("Tent", 704, 28, 75)
prop("Tent", 818, -14, 190)
prop("Tent", 794, -26, 170)
prop("Banner", 752, -38, 0)
prop("Banner", 770, -38, 0)
prop("urn_0", 730, 66, 0)
prop("urn_1", 724, 58, 0)
prop("urn_1", 812, 4, 0)
prop("sarcophagus_1", 830, 40, 90) -- a caravan's strongbox
for i = 0, 7 do
	local angle = i * 45 + 20
	if math.abs(((angle - 200 + 180) % 360) - 180) > 30 then
		local r = math.rad(angle)
		prop("Palm", WELL_POND.X + math.cos(r) * 18, WELL_POND.Z + math.sin(r) * 18, rng:NextNumber(0, 360))
	end
end
for _, p in { { 700, 90 }, { 836, 70 }, { 690, -10 } } do
	prop("Palm", p[1], p[2], rng:NextNumber(0, 360))
end
prop("statue_sphinx", 820, 4, -90, 0.9)
prop("statue_sphinx", 820, 36, -90, 0.9)

-- the Scarab Dunes: half-buried shrines of Khepri, swarming with scarabs
prop("shrine_0", 690, 300, 0)
prop("pillar_2", 650, 240, 30)
prop("pillar_2", 728, 236, 110)
prop("obelisk_0", 640, 280, 0, 0.8)
prop("rubble_1", 712, 282, 40)
prop("sand_2", 668, 268, 20)
prop("sand_1", 704, 250, 70)
prop("sand_0", 686, 312, 0)
prop("urn_0", 726, 300, 0)

-- the Robbers' Cache: looted storerooms, the robbers' tents, jars everywhere (some of them bite)
prop("Tent", 730, -230, 30)
prop("Tent", 828, -236, -20)
prop("sarcophagus_0", 760, -300, 90)
prop("sarcophagus_1", 800, -305, 10)
for _, p in { { 748, -250 }, { 756, -244 }, { 790, -258 }, { 812, -282 }, { 770, -290 }, { 742, -282 }, { 820, -300 }, { 798, -232 } } do
	prop(if rng:NextNumber() < 0.5 then "urn_0" else "urn_1", p[1], p[2], rng:NextNumber(0, 360), rng:NextNumber(0.9, 1.3))
end
prop("pillar_1", 720, -300, 0)
prop("pillar_2", 838, -270, 60)
prop("rubble_0", 790, -330, 0)
prop("brazier_0", 762, -228, 0)
prop("brazier_0", 806, -228, 0)

-- the Serpent Wadi: dead trees and bones along the dry bed
for _, p in { { 925, 240 }, { 965, 260 }, { 1050, 170 }, { 1095, 212 }, { 1150, 160 } } do
	prop("DeadTree", p[1], p[2], rng:NextNumber(0, 360), rng:NextNumber(0.9, 1.2))
end
prop("statue_jackal", 982, 172, 0)
prop("rubble_1", 1024, 240, 80)
prop("pillar_2", 955, 195, 20)

-- the Obelisk Field: rows of obelisks, three great ones at the dial's points, sphinxes at the road
for _, p in { { 1000, -180 }, { 1030, -180 }, { 1090, -180 }, { 1120, -180 }, { 1000, -250 }, { 1030, -250 }, { 1090, -250 }, { 1120, -250 } } do
	prop("obelisk_0", p[1], p[2], 0, rng:NextNumber(0.9, 1.3))
end
for _, p in { { 1010, -150 }, { 1110, -150 }, { 1060, -290 } } do
	prop("obelisk_0", p[1], p[2], 0, 1.9)
	prop("brazier_1", p[1] + 8, p[2] + 6, 0)
end
prop("statue_sphinx", 1040, -128, 180)
prop("statue_sphinx", 1076, -128, 180)
prop("ColossusHand", 1150, -260, 30, 0.9)

-- the Gilded Vaults: a gilded treasury of marble, its colonnade broken, fire-bowls and heaped jars before it
prop("GoldTemple", 1320, -345, 0, 1, 0, { Width = 44, Depth = 26, Ruined = true })
for _, p in { { 1286, -312 }, { 1354, -312 }, { 1286, -220 }, { 1354, -220 } } do
	prop("FireBowl", p[1], p[2], 0)
end
for _, p in { { 1270, -270 }, { 1300, -290 }, { 1342, -292 }, { 1370, -262 }, { 1330, -232 } } do
	prop(if rng:NextNumber() < 0.5 then "urn_0" else "urn_1", p[1], p[2], rng:NextNumber(0, 360), rng:NextNumber(1, 1.4))
end
prop("Column", 1260, -210, 0, 1, 0, { Broken = true })
prop("Column", 1380, -210, 0, 1, 0, { Broken = true })
prop("Column", 1300, -180, 0, 1, 0, { Fallen = true })

-- the Gilded Hollow: a ring of columns, fire-bowls, a broken statue of the god of wealth
for i = 0, 15 do
	local angle = i * 22.5
	local diff = math.abs(((angle - 270 + 180) % 360) - 180)
	if diff > 28 then
		local r = math.rad(angle)
		prop(if i % 2 == 0 then "pillar_0" else "pillar_2", HOLLOW.X + math.cos(r) * 58, HOLLOW.Z + math.sin(r) * 58, angle + 90)
	end
end
for _, angle in { 30, 150, 210, 330 } do
	local r = math.rad(angle)
	prop("FireBowl", HOLLOW.X + math.cos(r) * 42, HOLLOW.Z + math.sin(r) * 42, 0)
end
prop("GodStatue", HOLLOW.X, HOLLOW.Z + 38, 180, 1.2, 0, { God = "Plutus", Broken = true })
prop("FlagPlaza", HOLLOW.X, HOLLOW.Z, 0, 1, 0, { Size = 54 })

-- the Sunrise Pass: sphinxes and obelisks before the gap, and the exit to the Lantern Road
prop("statue_sphinx", 1400, EXIT_Z - 26, 90)
prop("statue_sphinx", 1400, EXIT_Z + 26, 90)
prop("obelisk_0", 1430, EXIT_Z - 30, 0, 1.3)
prop("obelisk_0", 1430, EXIT_Z + 30, 0, 1.3)
prop("brazier_1", 1416, EXIT_Z - 14, 0)
prop("brazier_1", 1416, EXIT_Z + 14, 0)
prop("ZoneExit", EXIT_X - 2, EXIT_Z, 90, 1, 0, { Id = "Outskirts_East", To = "Yomi", Name = "The Lantern Road", Width = 40 })

-- scattered ruins along the caravan road
prop("pillar_2", 880, 40, 30)
prop("rubble_0", 960, -10, 0)
prop("obelisk_0", 1130, 70, 0)
prop("pillar_1", 1220, 20, 0)
prop("rubble_1", 1300, 90, 120)
prop("sarcophagus_0", 640, 60, 20)

-- clutter: the same mix as the west (open desert, scree under the new cliffs, bones in the camps), kept off the
-- caravanserai, the Hollow, the pass and the plazas
local function clearReach(x: number, z: number): boolean
	for _, spot in { { WELL.X + 10, WELL.Z + 14, 86 }, { HOLLOW.X, HOLLOW.Z, 62 }, { 1420, EXIT_Z, 34 }, { 1320, -300, 34 } } do
		local dx, dz = x - spot[1], z - spot[2]
		if dx * dx + dz * dz < spot[3] * spot[3] then
			return false
		end
	end
	return true
end
local function scatterReach(kind: string, x: number, z: number, scale: number, options: any?)
	if clearReach(x, z) then
		table.insert(scatter, { kind, x, z, rng:NextNumber(0, 360), scale, 0, options })
	end
end
for _ = 1, 460 do
	local x, z = rng:NextNumber(REACH_X0 + 10, REACH_X1 - 20), rng:NextNumber(-395, 395)
	local roll = rng:NextNumber()
	if roll < 0.45 then
		scatterReach("Rock", x, z, rng:NextNumber(0.6, 1.4))
	elseif roll < 0.75 then
		scatterReach("Shrub", x, z, rng:NextNumber(0.7, 1.3))
	elseif roll < 0.95 then
		scatterReach("Tuft", x, z, rng:NextNumber(0.8, 1.3), { Dry = true })
	else
		scatterReach("Bones", x, z, rng:NextNumber(0.8, 1.3))
	end
end
for _ = 1, 140 do
	local x, z
	if rng:NextNumber() < 0.65 then
		x, z = rng:NextNumber(REACH_X0, REACH_X1 - 20), rng:NextNumber(-395, -370)
	else
		x, z = rng:NextNumber(REACH_X1 - 30, REACH_X1 - 5), rng:NextNumber(-380, 380)
	end
	scatterReach("Rock", x, z, rng:NextNumber(1, 2.2))
end
for _, camp in { { 690, 265, 55 }, { 775, -270, 55 }, { 1000, 205, 60 }, { 1060, -215, 60 }, { 1320, -255, 55 } } do
	for _ = 1, 24 do
		local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(0, camp[3])
		scatterReach(if rng:NextNumber() < 0.22 then "Bones" else "Rock", camp[1] + math.cos(a) * d, camp[2] + math.sin(a) * d, rng:NextNumber(0.8, 1.5))
	end
end
for _ = 1, 24 do
	local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(20, 30)
	scatterReach("Tuft", WELL_POND.X + math.cos(a) * d, WELL_POND.Z + math.sin(a) * d, rng:NextNumber(0.9, 1.4))
end

return table.freeze({
	Id = "Outskirts",
	Name = "Sunscorched Outskirts",
	Level = table.freeze({ 1, 15 }),
	-- Walkable height. The fills below make the ground solid up to FLOOR (0), but Roblox draws a solid voxel layer's
	-- surface half a voxel (2 studs) above its top, so players stand at FLOOR + 2: props, markers, spawns and the mob
	-- floor (MobService) all sit there. The terrain fills themselves stay relative to FLOOR (voxel-aligned).
	FloorY = FLOOR + 2,
	-- wave 5: the playable rectangle runs from the west cliffs (x -510) past the Eastern Scarp to the east cliffs of
	-- the Gilded Reach (x 1470): about twice the wave 1-4 zone
	Region = table.freeze({ Center = Vector3.new((-510 + REACH_X1) / 2, 0, 0), HalfSizeX = (REACH_X1 + 510) / 2, HalfSizeZ = 410 }),
	Scatter = scatter,
	LightScale = 0.3, -- kit torch lights under the open sun (WorldService addLight)
	-- warm desert terrain palette (WorldService sets these Terrain material colours when it builds the zone)
	MaterialColors = table.freeze({
		Sand = Color3.fromRGB(222, 186, 136),
		Sandstone = Color3.fromRGB(196, 146, 100),
		Limestone = Color3.fromRGB(230, 208, 168),
		Salt = Color3.fromRGB(236, 224, 200),
		Pavement = Color3.fromRGB(184, 156, 118),
		Cobblestone = Color3.fromRGB(166, 136, 104),
		Ground = Color3.fromRGB(154, 114, 82),
		Rock = Color3.fromRGB(128, 100, 82),
		Basalt = Color3.fromRGB(92, 76, 68),
		Mud = Color3.fromRGB(112, 86, 60),
	}),
	ClearSize = Vector3.new(3800, 280, 2500), -- the terrain box WorldService clears round Region.Center before filling (backdrop included)
	StartWaypoint = "Outskirts_Town",
	Waypoints = table.freeze({
		table.freeze({ Id = "Outskirts_Town", Name = "Helios' Rest", Position = v(-300, 250), Town = true }),
		table.freeze({ Id = "Outskirts_Crossing", Name = "Sphinx Crossing", Position = v(-50, 40) }),
		table.freeze({ Id = "Outskirts_Colossi", Name = "Colossus Watch", Position = v(290, -60) }),
		table.freeze({ Id = "Outskirts_Well", Name = "The Last Well", Position = WELL }),
	}),
	SafeZones = table.freeze({
		table.freeze({ Id = "HeliosRest", Name = "Helios' Rest", Center = v(-360, 250), Radius = 130 }),
		table.freeze({ Id = "LastWell", Name = "The Last Well", Center = v(770, 30), Radius = 85 }), -- the Reach's caravanserai (wave 5)
	}),
	Town = table.freeze({
		Id = "HeliosRest",
		Name = "Helios' Rest",
		Center = v(-360, 250),
		Waypoint = "Outskirts_Town",
		Stash = v(-322, 212),
		Vendors = table.freeze({
			table.freeze({ Id = "Weapons", Name = "Weaponsmith", Position = v(-335, 294) }),
			table.freeze({ Id = "Armor", Name = "Armorer", Position = v(-296, 294) }),
		}),
	}),
	-- Regions (wave 4, Shared/Online/Regions): levels rise with distance from Helios' Rest (south-west) toward the
	-- Necropolis gate (north) and the Colossi (north-east), 1-10; then (wave 5) east through the Eastern Scarp across
	-- the Gilded Reach, 10-15, to the Sunrise Pass and the Lantern Road. One mob family per region.
	Regions = table.freeze({
		table.freeze({ Id = "DuneFringe", Name = "Dune Fringe", Center = v(-135, 300), Radius = 100, Levels = table.freeze({ 1, 2 }), Theme = "Sand Wraiths" }),
		table.freeze({ Id = "JackalRavine", Name = "Jackal Ravine", Center = v(-328, -60), Radius = 110, Levels = table.freeze({ 2, 5 }), Theme = "Anubite Packs" }),
		table.freeze({ Id = "SphinxCrossing", Name = "Sphinx Crossing", Center = v(-50, 40), Radius = 70, Levels = table.freeze({ 4, 5 }), Theme = "Old Crossroads" }),
		table.freeze({ Id = "PriestsCauseway", Name = "Priests' Causeway", Center = v(105, 140), Radius = 120, Levels = table.freeze({ 5, 6 }), Theme = "The Risen Priesthood" }),
		table.freeze({ Id = "HoundFlats", Name = "Hound Flats", Center = v(150, -170), Radius = 125, Levels = table.freeze({ 6, 9 }), Theme = "Beasts of the Salt" }),
		table.freeze({ Id = "NecropolisApproach", Name = "Necropolis Approach", Center = v(60, -376), Radius = 90, Levels = table.freeze({ 7, 10 }), Theme = "The Necropolis Gate" }),
		table.freeze({ Id = "BrokenColossi", Name = "Broken Colossi", Center = v(395, -250), Radius = 125, Levels = table.freeze({ 9, 10 }), Theme = "Colossus Keepers" }),
		table.freeze({ Id = "SunkenCourt", Name = "The Sunken Court", Center = ARENA, Radius = 80, Levels = table.freeze({ 10, 10 }), Theme = "The Sunken Warden" }),
		-- the Gilded Reach (wave 5)
		table.freeze({ Id = "ScarabDunes", Name = "The Scarab Dunes", Center = v(680, 260), Radius = 130, Levels = table.freeze({ 10, 12 }), Theme = "Scarab Swarms" }),
		table.freeze({ Id = "RobbersCache", Name = "The Robbers' Cache", Center = v(770, -270), Radius = 120, Levels = table.freeze({ 11, 12 }), Theme = "Looted Tombs" }),
		table.freeze({ Id = "SerpentWadi", Name = "The Serpent Wadi", Center = v(1000, 205), Radius = 120, Levels = table.freeze({ 12, 13 }), Theme = "Serpopards and Hounds" }),
		table.freeze({ Id = "ObeliskField", Name = "The Obelisk Field", Center = v(1060, -210), Radius = 130, Levels = table.freeze({ 13, 14 }), Theme = "Sun-Dial Guardians" }),
		table.freeze({ Id = "GildedVaults", Name = "The Gilded Vaults", Center = v(1320, -250), Radius = 120, Levels = table.freeze({ 14, 15 }), Theme = "The Hoard's Keepers" }),
		table.freeze({ Id = "GildedHollow", Name = "The Gilded Hollow", Center = HOLLOW, Radius = 95, Levels = table.freeze({ 15, 15 }), Theme = "Plutus' Hoard" }),
		table.freeze({ Id = "SunrisePass", Name = "The Sunrise Pass", Center = v(1400, EXIT_Z), Radius = 80, Levels = table.freeze({ 15, 15 }), Theme = "The Way to the Lantern Road" }),
	}),
	Camps = table.freeze({
		table.freeze({
			Id = "DuneFringe",
			Name = "Dune Fringe",
			Region = "DuneFringe",
			Center = v(-135, 300),
			Radius = 55,
			Level = table.freeze({ 1, 2 }),
			Mobs = table.freeze({ { "sand_wraith", 1 } }),
			Count = 6,
			Packs = 2,
			Spots = table.freeze({ v(-150, 282), v(-112, 312) }),
			EliteChance = 0,
			Respawn = 45,
		}),
		table.freeze({
			Id = "JackalRavine",
			Name = "Jackal Ravine",
			Region = "JackalRavine",
			Center = v(-328, -60),
			Radius = 55,
			Level = table.freeze({ 2, 5 }),
			Mobs = table.freeze({ { "anubite_jackal", 1 } }),
			Count = 7,
			Packs = 2,
			Spots = table.freeze({ v(-335, -18), v(-318, -102) }),
			EliteChance = 0.03,
			Respawn = 50,
		}),
		table.freeze({
			Id = "PriestsCauseway",
			Name = "Priests' Causeway",
			Region = "PriestsCauseway",
			Center = v(105, 140),
			Radius = 65,
			Level = table.freeze({ 5, 6 }),
			-- the priests raise the sand's dead as their escorts
			Mobs = table.freeze({ { "mummified_priest", 3 }, { "sand_wraith", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(40, 140), v(105, 140), v(170, 140) }),
			EliteChance = 0.05,
			Respawn = 55,
		}),
		table.freeze({
			Id = "HoundFlats",
			Name = "Hound Flats",
			Region = "HoundFlats",
			Center = v(150, -170),
			Radius = 75,
			Level = table.freeze({ 6, 9 }),
			Mobs = table.freeze({ { "ammit_hound", 3 }, { "serpopard", 2 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(118, -150), v(186, -186), v(150, -214) }),
			EliteChance = 0.07,
			Respawn = 60,
		}),
		table.freeze({
			Id = "BrokenColossi",
			Name = "Broken Colossi",
			Region = "BrokenColossi",
			Center = v(395, -250),
			Radius = 70,
			Level = table.freeze({ 9, 10 }),
			-- the old kings' stone guardians, and the priests who still tend them
			Mobs = table.freeze({ { "golem", 3 }, { "mummified_priest", 1 } }),
			Count = 7,
			Packs = 3,
			Spots = table.freeze({ v(378, -236), v(420, -268), v(396, -282) }),
			EliteChance = 0.15,
			Respawn = 75,
		}),
		-- the Gilded Reach (wave 5). scarab_swarm and mimic_pithos are wave 5 bestiary mobs (MobDefs/Bestiary).
		table.freeze({
			Id = "ScarabDunes",
			Name = "The Scarab Dunes",
			Region = "ScarabDunes",
			Center = v(690, 265),
			Radius = 60,
			Level = table.freeze({ 10, 11 }),
			-- scarabs gorged on spilled sunlight, and the wraiths of the sand they stir up
			Mobs = table.freeze({ { "scarab_swarm", 3 }, { "sand_wraith", 2 } }),
			Count = 7,
			Packs = 3,
			Spots = table.freeze({ v(660, 250), v(715, 252), v(690, 292) }),
			EliteChance = 0.05,
			Respawn = 50,
		}),
		table.freeze({
			Id = "RobbersCache",
			Name = "The Robbers' Cache",
			Region = "RobbersCache",
			Center = v(775, -270),
			Radius = 60,
			Level = table.freeze({ 11, 12 }),
			-- the jackal-guards of the looted tombs hunt the robbers' storerooms, where the stolen jars have woken hungry
			Mobs = table.freeze({ { "anubite_jackal", 3 }, { "mimic_pithos", 2 }, { "mummified_priest", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(745, -262), v(805, -262), v(778, -298) }),
			EliteChance = 0.06,
			Respawn = 55,
		}),
		table.freeze({
			Id = "SerpentWadi",
			Name = "The Serpent Wadi",
			Region = "SerpentWadi",
			Center = v(1000, 205),
			Radius = 65,
			Level = table.freeze({ 12, 13 }),
			Mobs = table.freeze({ { "serpopard", 3 }, { "ammit_hound", 2 }, { "scarab_swarm", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(968, 198), v(1032, 190), v(1000, 236) }),
			EliteChance = 0.07,
			Respawn = 60,
		}),
		table.freeze({
			Id = "ObeliskField",
			Name = "The Obelisk Field",
			Region = "ObeliskField",
			Center = v(1060, -215),
			Radius = 65,
			Level = table.freeze({ 13, 14 }),
			-- golems that keep the sun-dials, the scarabs that roll the sun across them, a priest or two at prayer
			Mobs = table.freeze({ { "golem", 3 }, { "scarab_swarm", 2 }, { "mummified_priest", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(1025, -205), v(1095, -205), v(1060, -232) }),
			EliteChance = 0.1,
			Respawn = 65,
		}),
		table.freeze({
			Id = "GildedVaults",
			Name = "The Gilded Vaults",
			Region = "GildedVaults",
			Center = v(1320, -255),
			Radius = 62,
			Level = table.freeze({ 14, 15 }),
			-- the hoard's keepers: living jars, golems of gilt stone and the priests who count the gold
			Mobs = table.freeze({ { "mimic_pithos", 3 }, { "golem", 2 }, { "mummified_priest", 1 } }),
			Count = 8,
			Packs = 3,
			Spots = table.freeze({ v(1292, -245), v(1348, -245), v(1320, -280) }),
			EliteChance = 0.15,
			Respawn = 75,
		}),
	}),
	Boss = table.freeze({
		Id = "SunkenWarden",
		Name = "The Sunken Warden",
		MobId = "golem_warden",
		Level = 10,
		Respawn = 600,
		Center = ARENA,
		Radius = 52,
		Spawn = v(392, 250),
		Facing = Vector3.new(-1, 0, 0),
	}),
	Gate = table.freeze({
		Id = "NecropolisGate",
		Name = "The Necropolis",
		Dungeon = "Necropolis",
		Position = v(60, -376),
		Yaw = 180,
		RecommendedLevel = 10, -- the story reaches it at 10 (DungeonGateService's default would be the zone's top, 15)
	}),
	-- the Sunrise Pass (wave 5: the exit moved from the old east pass to the Gilded Reach's east edge): walking into it
	-- travels to the Lantern Road; arrivals from there appear just inside it
	Exits = table.freeze({
		table.freeze({ Id = "Outskirts_East", Name = "The Lantern Road", To = "Yomi", Center = v(EXIT_X, EXIT_Z), HalfSize = Vector3.new(10, 0, 22) }),
	}),
	Entries = table.freeze({
		Yomi = table.freeze({ Position = v(EXIT_X - 30, EXIT_Z), Facing = Vector3.new(-1, 0, 0) }),
	}),
	Terrain = table.freeze(terrain),
	Props = table.freeze(props),
	Collision = table.freeze(collision),
})
