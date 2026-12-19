-- Pantheon Online set dressing by zone (visual polish step 4). Data only: WorldService hands these lists to PropKit.Dress.
--
--   ZoneDress[zoneId] = {
--       Build = { entries },  -- landmarks and set pieces, placed while the zone builds, with their own collision
--       Town  = { entries },  -- town and area dressing, placed DressDelay seconds after the build, cosmetic, every
--                             -- entry skipped if it would touch an NPC, quest object, station, gathering node, secret,
--                             -- waypoint, exit, camp spot, boss arena, collision box, road, water or a cliff
--   }
--
-- Entries are zone Props ({ id, x, z, yaw?, scale?, y?, options? }, zone-local). options.R: the footprint radius the
-- checks keep clear; Force: skip the checks (hand-placed on known-clear ground); Road: allowed on a road.
--
-- Towns are dressed along the inside of their walls (`edge`) and round their squares (`ring`), cycling the culture's
-- props; the checks thin out whatever lands in the way, so the lists can be generous. Yaws and small offsets are
-- jittered from the spot's own position (never a shared Random), so the result is the same on every server.

type Entry = { any }

local ZoneDress: { [string]: { Build: { Entry }, Town: { Entry } } } = {}

-- A deterministic jitter in [-1, 1] from a position and a salt.
local function hash(x: number, z: number, salt: number): number
	local n = math.sin(x * 12.9898 + z * 78.233 + salt * 37.719) * 43758.5453
	return (n - math.floor(n)) * 2 - 1
end

local function add(list: { Entry }, id: string, x: number, z: number, yaw: number?, scale: number?, options: { [string]: any }?)
	table.insert(list, { id, x, z, yaw or (hash(x, z, 1) * 180), scale or 1, 0, options })
end

-- Props along a straight line (inside a wall), every `step` studs, cycling `ids` ({ id, scale?, options? }).
local function edge(list: { Entry }, ids: { any }, x1: number, z1: number, x2: number, z2: number, step: number, offset: number?)
	local length = math.sqrt((x2 - x1) ^ 2 + (z2 - z1) ^ 2)
	local n = math.max(math.floor(length / step), 1)
	local facing = math.deg(math.atan2(x2 - x1, z2 - z1))
	for i = 0, n do
		local t = i / n
		local x = x1 + (x2 - x1) * t + hash(x1 + i, z1, 2) * 2.5
		local z = z1 + (z2 - z1) * t + hash(x1, z1 + i, 3) * 2.5
		local pick = ids[(i + (offset or 0)) % #ids + 1]
		add(list, pick[1], x, z, facing + 90 + hash(x, z, 4) * 20, (pick[2] or 1) * (1 + hash(x, z, 5) * 0.08), pick[3])
	end
end

-- The inside of a rectangular wall (x1..x2, z1..z2), `inset` studs in.
local function walls(list: { Entry }, ids: { any }, x1: number, x2: number, z1: number, z2: number, inset: number, step: number)
	edge(list, ids, x1 + inset, z1 + inset, x2 - inset, z1 + inset, step, 0)
	edge(list, ids, x2 - inset, z1 + inset, x2 - inset, z2 - inset, step, 1)
	edge(list, ids, x2 - inset, z2 - inset, x1 + inset, z2 - inset, step, 2)
	edge(list, ids, x1 + inset, z2 - inset, x1 + inset, z1 + inset, step, 3)
end

-- Props on a ring round (cx, cz), cycling `ids`; `irregular` jitters radius and angle.
local function ring(list: { Entry }, ids: { any }, cx: number, cz: number, radius: number, count: number, start: number?, irregular: number?)
	for i = 0, count - 1 do
		local a = math.rad((start or 0) + i * 360 / count + hash(cx + i, cz, 6) * 8 * (irregular or 1))
		local r = radius * (1 + hash(cx, cz + i, 7) * 0.08 * (irregular or 1))
		local x, z = cx + math.cos(a) * r, cz + math.sin(a) * r
		local pick = ids[i % #ids + 1]
		add(list, pick[1], x, z, nil, (pick[2] or 1) * (1 + hash(x, z, 8) * 0.1), pick[3])
	end
end

-- Props scattered in a disc (a few rings of jittered spots).
local function scatter(list: { Entry }, ids: { any }, cx: number, cz: number, radius: number, count: number, salt: number)
	for i = 1, count do
		local a = (i * 2.39996 + salt) % (math.pi * 2)
		local r = radius * math.sqrt((i - 0.5) / count) * (1 + hash(cx + i, cz, salt) * 0.15)
		local x, z = cx + math.cos(a) * r, cz + math.sin(a) * r
		local pick = ids[(i + salt) % #ids + 1]
		add(list, pick[1], x, z, nil, (pick[2] or 1) * (1 + hash(x, z, salt + 1) * 0.12), pick[3])
	end
end

local function zone(): { Build: { Entry }, Town: { Entry } }
	return { Build = {}, Town = {} }
end

----------------------------------------------------------------------------------------------------
-- Outskirts: Helios' Rest, an Egyptian / Hellenic oasis (walls x -460..-260, z 160..340)
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "Jars" }, { "Goods" }, { "Shade", 1, { R = 7 } }, { "Brazier", 0.9, { Light = false } }, { "Jars", 1.1 }, { "Palm", 1 },
	}, -460, -260, 160, 340, 10, 17)
	-- the market lane by the vendors and the square round the plaza
	ring(z.Town, { { "Jars", 0.9 }, { "Goods", 0.9 }, { "Brazier", 0.8, { Light = false } } }, -360, 250, 34, 9, 15)
	add(z.Town, "Shade", -372, 296, 0, 1.1, { R = 7 })
	add(z.Town, "Goods", -356, 300, 0, 1)
	add(z.Town, "Obelisk", -420, 200, 0, 0.8, { R = 4 })
	add(z.Town, "Obelisk", -420, 300, 0, 0.8, { R = 4 })
	-- the Last Well's caravanserai and the camps east (770, 30)
	ring(z.Town, { { "Jars" }, { "Goods" }, { "Shade", 1, { R = 7 } }, { "Brazier", 0.9, { Light = false } } }, 760, 20, 46, 10, 10)
	scatter(z.Town, { { "Goods" }, { "Jars" }, { "Bones" } }, 775, -270, 70, 9, 3) -- the Robbers' Cache
	-- Jackal Ravine: tomb jars, bones and broken obelisks along the trail
	scatter(z.Town, { { "Jars", 1.2 }, { "Bones" }, { "Obelisk", 0.7, { R = 4 } }, { "Rock" } }, -328, -60, 95, 16, 5)
	-- the Broken Colossi: the pharaoh's fallen colossus (the zone's landmark) and drift rubble round it
	add(z.Build, "FallenPharaoh", 280, -305, 0, 1, { R = 20 })
	scatter(z.Town, { { "Rock", 1.4 }, { "Bones" }, { "Jars", 1.3 } }, 395, -250, 110, 12, 9)
	ZoneDress.Outskirts = z
end

----------------------------------------------------------------------------------------------------
-- Yomi: Kagero Rest (walls x -460..-280, z -50..130), the Restless Graves, the pagoda
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "StoneLantern", 0.9, { Light = false } }, { "Sakura", 0.9, { R = 6 } }, { "Goods" }, { "Brazier", 0.9, { Light = false } },
		{ "Maple", 0.9, { R = 6 } }, { "taru_0", 1.2 }, { "jizo_0" },
	}, -460, -280, -50, 130, 10, 16)
	ring(z.Town, { { "StoneLantern", 0.8, { Light = false } }, { "Goods", 0.8 }, { "Sakura", 0.8, { R = 6 } } }, -370, 40, 32, 8, 20)
	-- the Restless Graves: plots in uneven rows, stone lanterns, dead trees, a pagoda over them all
	for row = 0, 3 do
		for col = 0, 6 do
			local x = 115 + col * 20 + (if row % 2 == 0 then 0 else 10)
			local zz = 140 + row * 30
			add(z.Town, "Grave", x, zz, 180 + hash(x, zz, 9) * 12, 1, { R = 3.5 })
		end
	end
	ring(z.Town, { { "StoneLantern", 1, { Light = false } }, { "DeadTree", 1.1, { R = 4 } }, { "Grave", 1 } }, 175, 190, 88, 10, 5)
	add(z.Build, "Pagoda", 268, 268, 20, 1, { R = 16 })
	-- the pagoda's own two lanterns
	add(z.Town, "StoneLantern", 252, 248, 20, 1, { Light = false })
	add(z.Town, "StoneLantern", 286, 252, 20, 1, { Light = false })
	ZoneDress.Yomi = z
end

----------------------------------------------------------------------------------------------------
-- Asphodel: Lethe's Landing (walls x -400..-200, z 150..310), the square, the Sorrowing Colonnade
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "Asphodels" }, { "Mourner", 0.8, { R = 4 } }, { "Jars" }, { "Asphodels" }, { "Brazier", 0.9, { Light = false } }, { "Cypress", 0.8, { R = 5 } },
	}, -400, -200, 150, 310, 9, 16)
	ring(z.Town, { { "Asphodels" }, { "Jars", 0.9 }, { "Asphodels" }, { "Mourner", 0.7, { R = 4 } } }, -300, 230, 30, 10, 0)
	ring(z.Town, { { "Cypress", 0.8, { R = 5 } }, { "Asphodels", 1.2 }, { "Mourner", 0.8, { R = 4 } }, { "Brazier", 0.9, { Light = false } }, { "Asphodels", 1.1 } }, -300, 230, 58, 14, 12)
	-- the ferry docks: mooring posts with soul-lamps
	for _, p in { { -342, 128 }, { -318, 124 }, { -238, 124 }, { -214, 120 } } do
		add(z.Town, "FerryPost", p[1], p[2], 0, 1, { R = 2.5, Light = p[1] == -318 or p[1] == -238, NoFloor = true, Overlap = true })
	end
	-- the Sorrowing Colonnade (its Temple prop now stands 30 studs tall): mourners and asphodel beds before it, the
	-- giant veiled mourner behind it
	scatter(z.Town, { { "Asphodels" }, { "Mourner", 1, { R = 4 } }, { "Asphodels" } }, 300, -232, 95, 14, 4)
	add(z.Build, "GiantMourner", 300, -330, 180, 1, { R = 14 })
	ZoneDress.Asphodel = z
end

----------------------------------------------------------------------------------------------------
-- Olympus: Hestia's Hearth (an island round (-325, 250)), the Forge, a colossal statue
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	ring(z.Town, {
		{ "IonicColumn", 0.8, { Height = 11, R = 3 } }, { "Jars", 1 }, { "Brazier", 0.9, { Light = false } }, { "Goods" }, { "Jars", 1.1 },
	}, -325, 250, 62, 24, 7)
	ring(z.Town, { { "Jars", 0.8 }, { "IonicColumn", 0.6, { Height = 9, R = 3 } } }, -325, 250, 40, 10, 15)
	-- the Forge of Hephaestus: anvils, chains, ore and fuel round the forges
	for _, p in { { 372, -122 }, { 410, -84 }, { 336, -48 }, { 420, -126 }, { 370, -18 } } do
		add(z.Town, "Anvil", p[1], p[2], nil, 1.1, { R = 3 })
	end
	for _, p in { { 352, -132, 30 }, { 430, -104, 80 }, { 318, -70, -40 } } do
		add(z.Town, "Chains", p[1], p[2], p[3], 1, { Length = 14, R = 7 })
	end
	scatter(z.Town, { { "Goods", 1 }, { "Brazier", 1, { Light = false } }, { "Jars", 1 } }, 380, -70, 70, 10, 6)
	-- the great anvil by the hearth and the chains of the forge-yard
	for _, p in { { 344, -110, 30, 2.2 }, { 412, -70, -20, 1.8 }, { 396, -128, 70, 1.6 } } do
		add(z.Town, "Anvil", p[1], p[2], p[3], p[4], { R = 4 })
	end
	for _, p in { { 404, -48, 60 }, { 330, -88, 10 }, { 360, -140, -15 } } do
		add(z.Town, "Chains", p[1], p[2], p[3], 1.3, { Length = 16, Height = 5, R = 7 })
	end
	-- the colossus of Zeus on the Terrace of Iris, the zone's landmark
	add(z.Build, "GodStatue", -62, 74, 20, 3, { God = "Zeus", R = 10 })
	ZoneDress.Olympus = z
end

----------------------------------------------------------------------------------------------------
-- Frostveil: Ravenhold (palisade x -420..-220, z 160..320), the jotun's bones
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "CarvedPost", 0.9, { R = 2.5 } }, { "FurRack", 1, { R = 4 } }, { "Goods" }, { "Brazier", 0.9, { Light = false } }, { "Pine", 0.8, { R = 5 } }, { "Runestone", 0.8 },
	}, -420, -220, 160, 320, 10, 17)
	ring(z.Town, { { "Goods", 0.9 }, { "CarvedPost", 0.8, { R = 2.5 } }, { "FurRack", 0.9, { R = 4 } } }, -320, 240, 34, 8, 10)
	add(z.Build, "FrostGiant", -150, 40, 60, 1, { R = 30 })
	ZoneDress.Frostveil = z
end

----------------------------------------------------------------------------------------------------
-- Labyrinth: Amnisos (walls x -430..-230, z 170..330), the Heart's labyrinth inlay
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "Jars", 1.1, { Big = true } }, { "Fresco", 1, { Length = 12, R = 6 } }, { "Brazier", 0.9, { Light = false } }, { "Goods" }, { "Jars", 1 },
	}, -430, -230, 170, 330, 10, 17)
	ring(z.Town, { { "Jars", 0.9, { Big = true } }, { "Brazier", 0.8, { Light = false } } }, -330, 250, 30, 8, 0)
	-- the Heart of the Maze: the labyrinth itself laid in knee-high kerbs over the arena floor (no collision: the
	-- world bosses and Aphrodite still fight on open ground), its circuits reading from the camera
	add(z.Build, "CretanMaze", 0, 0, 0, 1, { Radius = 98, Rings = 7, Force = true })
	ZoneDress.Labyrinth = z
end

----------------------------------------------------------------------------------------------------
-- Gehenna: Cinderwatch (walls x -430..-230, z 170..330), the Field of Thrones
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "Cage", 0.9, { R = 4 } }, { "Spikes" }, { "Brazier", 1, { Light = false } }, { "Goods" }, { "Chains", 1, { Length = 10, R = 5 } },
	}, -430, -230, 170, 330, 10, 17)
	ring(z.Town, { { "Brazier", 0.9, { Light = false } }, { "Spikes", 0.8 }, { "Goods", 0.9 } }, -330, 250, 30, 8, 0)
	-- the Field of Ten Thrones: ruined thrones of the fallen dukes beyond the ring, heaps of the dead between them
	for _, a in { -150, -110, -70, -30 } do
		local r = math.rad(a)
		add(z.Build, "ThroneRuin", math.cos(r) * 168, math.sin(r) * 168, -a - 90, 1, { R = 12 })
	end
	for i = 0, 13 do
		local a = math.rad(-170 + i * 26)
		add(z.Town, "BonePile", math.cos(a) * 124, math.sin(a) * 124, nil, 1.9, { R = 4 })
	end
	ZoneDress.Gehenna = z
end

----------------------------------------------------------------------------------------------------
-- Pandemonium: Penitent's Haven (walls x -430..-230, z 170..330), the fallen angel
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	walls(z.Town, {
		{ "Brazier", 1, { Light = false } }, { "Chains", 1, { Length = 10, R = 5 } }, { "Spikes" }, { "Cage", 0.9, { R = 4, Ground = true } }, { "Goods" },
	}, -430, -230, 170, 330, 10, 17)
	ring(z.Town, { { "Brazier", 0.9, { Light = false } }, { "Spikes", 0.8 } }, -330, 250, 30, 8, 0)
	add(z.Build, "FallenAngel", -40, -170, 160, 1, { R = 14 })
	ZoneDress.Pandemonium = z
end

----------------------------------------------------------------------------------------------------
-- Sundered Fields: the Gilded Bastion (Concord, (-430, 0)), the Ashen Redoubt (Pact, (430, 0)), Titan's Grave
----------------------------------------------------------------------------------------------------

do
	local z = zone()
	ring(z.Town, { { "Banner", 1 }, { "Brazier", 0.9, { Light = false } }, { "Goods" }, { "Jars" } }, -430, 0, 56, 14, 4)
	ring(z.Town, { { "Banner", 1 }, { "Spikes" }, { "Brazier", 0.9, { Light = false } }, { "Cage", 0.8, { R = 4, Ground = true } } }, 430, 0, 56, 14, 8)
	add(z.Build, "TitanBones", 130, -285, 30, 1, { R = 16 })
	scatter(z.Town, { { "BonePile", 1.2 }, { "Rock", 1.2 } }, 0, -238, 76, 10, 2)
	ZoneDress.Sundered = z
end

return ZoneDress
