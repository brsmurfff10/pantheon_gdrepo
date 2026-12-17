-- Test_Mini: a small hand-made dungeon in the Layout format (roblox/TRIALS.md "Layout format"), so the dungeon run
-- flow is playable before the generated Necropolis layouts and their kit meshes land. Unlike the generated layouts
-- this one is computed at require time from room rectangles (walls, floors, spawns), and it sets Greybox = true:
-- DungeonBuilder draws its floors and walls as plain coloured parts whatever kit is imported.
--
-- North is -Z (screen-up). The path:
--   Start -> corridor -> Combat A1 -> corridor -> Combat A2 -> Fork
--     Fork west -> corridor -> Elite B1  -> corridor --\
--     Fork east -> corridor -> Combat B2 -> corridor ---> Merge hall -> Choice -> corridor -> Boss hall
-- Counted rooms on either path: Combat, Combat, Elite|Combat, Choice, Boss (5).

local WALL_H = 12
local WALL_T = 3
local DOOR = 13.5 -- half a doorway (3 cells wide)

-- id, kind, minX, maxX, minZ, maxZ, openings { N = {{a, b}}, S = ..., W = ..., E = ... } ("all" = no wall on that side)
local RECTS = {
	{ "S", "Start", -36, 36, -54, 0, { N = { { -DOOR, DOOR } } } },
	{ "C1", "Corridor", -DOOR, DOOR, -108, -54, { N = "all", S = "all" } },
	{ "A1", "Combat", -63, 63, -216, -108, { S = { { -DOOR, DOOR } }, N = { { -DOOR, DOOR } } } },
	{ "C2", "Corridor", -DOOR, DOOR, -270, -216, { N = "all", S = "all" } },
	{ "A2", "Combat", -63, 63, -378, -270, { S = { { -DOOR, DOOR } }, N = { { -DOOR, DOOR } } } },
	{ "F", "Fork", -63, 63, -432, -378, { S = { { -DOOR, DOOR } }, N = { { -58.5, -31.5 }, { 31.5, 58.5 } } } },
	{ "CW1", "Corridor", -58.5, -31.5, -486, -432, { N = "all", S = "all" } },
	{ "CE1", "Corridor", 31.5, 58.5, -486, -432, { N = "all", S = "all" } },
	{ "B1", "Elite", -144, -18, -594, -486, { S = { { -58.5, -31.5 } }, N = { { -94.5, -67.5 } } } },
	{ "B2", "Combat", 18, 144, -594, -486, { S = { { 31.5, 58.5 } }, N = { { 67.5, 94.5 } } } },
	{ "CWN", "Corridor", -94.5, -67.5, -648, -594, { N = "all", S = "all" } },
	{ "CEN", "Corridor", 67.5, 94.5, -648, -594, { N = "all", S = "all" } },
	{ "M", "Corridor", -117, 117, -702, -648, { S = { { -94.5, -67.5 }, { 67.5, 94.5 } }, N = { { -DOOR, DOOR } } } },
	{ "CH", "Choice", -54, 54, -792, -702, { S = { { -DOOR, DOOR } }, N = { { -DOOR, DOOR } } } },
	{ "C3", "Corridor", -DOOR, DOOR, -846, -792, { N = "all", S = "all" } },
	{ "BH", "Boss", -81, 81, -1008, -846, { S = { { -DOOR, DOOR } } } },
}

local NEXT = {
	S = { "C1" }, C1 = { "A1" }, A1 = { "C2" }, C2 = { "A2" }, A2 = { "F" }, F = { "CW1", "CE1" },
	CW1 = { "B1" }, CE1 = { "B2" }, B1 = { "CWN" }, B2 = { "CEN" }, CWN = { "M" }, CEN = { "M" },
	M = { "CH" }, CH = { "C3" }, C3 = { "BH" }, BH = {},
}

-- { Id, x, z, From, To }: 3-cell gates in the doorways (yaw 0: they span X)
local GATES = {
	{ "G1", 0, -108, "C1", "A1" },
	{ "G2", 0, -216, "A1", "C2" },
	{ "G3", 0, -270, "C2", "A2" },
	{ "G4", 0, -378, "A2", "F" },
	{ "G5", -45, -432, "F", "CW1" },
	{ "G6", 45, -432, "F", "CE1" },
	{ "G7", -45, -486, "CW1", "B1" },
	{ "G8", -81, -594, "B1", "CWN" },
	{ "G9", 45, -486, "CE1", "B2" },
	{ "G10", 81, -594, "B2", "CEN" },
	{ "G11", 0, -846, "C3", "BH" },
}

-- Cover inside the chambers: { x, z, size } square pillars.
local PILLARS = {
	A1 = { { -27, -135, 5 }, { 27, -135, 5 }, { -27, -189, 5 }, { 27, -189, 5 } },
	A2 = { { -36, -324, 5 }, { 36, -324, 5 }, { -20, -300, 4 } },
	B1 = { { -110, -540, 5 }, { -52, -540, 5 } },
	B2 = { { 52, -520, 5 }, { 110, -560, 5 }, { 81, -515, 4 } },
	BH = { { -50, -880, 6 }, { 50, -880, 6 }, { -50, -975, 6 }, { 50, -975, 6 } },
}

local layout = {
	Id = "Test_Mini",
	Realm = "Necropolis",
	Version = 1,
	Greybox = true,
	Bounds = { Min = { -150, -5, -1015 }, Max = { 150, 40, 5 } },
	Pieces = {},
	Collision = {},
	Floors = {},
	Rooms = {},
	Gates = {},
	Nav = { Nodes = {}, Edges = {} },
	Lights = {},
	Markers = {},
}

local gatesOf: { [string]: { string } } = {}
for _, g in GATES do
	local id, x, z, from, to = g[1], g[2], g[3], g[4], g[5]
	table.insert(layout.Gates, { Id = id, x, WALL_H / 2, z, DOOR * 2, WALL_H, 2, 0, From = from, To = to, Piece = "gate_bars" })
	for _, roomId in { from, to } do
		local kind = nil
		for _, r in RECTS do
			if r[1] == roomId then
				kind = r[2]
			end
		end
		if kind == "Combat" or kind == "Elite" or kind == "Boss" then
			gatesOf[roomId] = gatesOf[roomId] or {}
			table.insert(gatesOf[roomId], id)
		end
	end
end

local function wall(x0: number, z0: number, x1: number, z1: number)
	local sx = math.max(math.abs(x1 - x0), WALL_T)
	local sz = math.max(math.abs(z1 - z0), WALL_T)
	table.insert(layout.Collision, { (x0 + x1) / 2, WALL_H / 2, (z0 + z1) / 2, sx, WALL_H, sz, 0 })
end

-- Walls along one side: the span minus its openings. Room sides reach past the corners by half a wall so the
-- corners close; corridor sides stop at the room walls they meet.
local function side(fixed: number, from: number, to: number, openings: any, alongX: boolean, extend: boolean)
	if openings == "all" then
		return
	end
	local cuts = table.clone(openings or {})
	table.sort(cuts, function(a, b)
		return a[1] < b[1]
	end)
	local cursor = if extend then from - WALL_T / 2 else from
	local stop = if extend then to + WALL_T / 2 else to
	for _, cut in cuts do
		if cut[1] > cursor then
			if alongX then
				wall(cursor, fixed, cut[1], fixed)
			else
				wall(fixed, cursor, fixed, cut[1])
			end
		end
		cursor = math.max(cursor, cut[2])
	end
	if stop > cursor then
		if alongX then
			wall(cursor, fixed, stop, fixed)
		else
			wall(fixed, cursor, fixed, stop)
		end
	end
end

for _, r in RECTS do
	local id, kind, x0, x1, z0, z1, open = r[1], r[2], r[3], r[4], r[5], r[6], r[7]
	local room = kind ~= "Corridor"
	side(z0, x0, x1, open.N, true, room)
	side(z1, x0, x1, open.S, true, room)
	side(x0, z0, z1, open.W, false, room)
	side(x1, z0, z1, open.E, false, room)
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	table.insert(layout.Floors, { cx, -0.5, cz, x1 - x0, 1, z1 - z0 })

	-- pillars: collision + a pillar piece (drawn as a plain part until the kit has one)
	local pillars = PILLARS[id] or {}
	for _, p in pillars do
		table.insert(layout.Collision, { p[1], WALL_H / 2, p[2], p[3], WALL_H, p[3], 0 })
		table.insert(layout.Pieces, { "pillar_square", p[1], 0, p[2], 0, p[3] / 5 })
	end

	-- party spawns: a row near the south side (where the party comes in)
	local spawns = {}
	for i = 1, 4 do
		table.insert(spawns, { cx + (i - 2.5) * 6, 0, z1 - math.min(12, (z1 - z0) / 3) })
	end

	-- mob spawns: a grid over the north two-thirds, clear of the pillars
	local mobSpawns = {}
	if kind == "Combat" or kind == "Elite" or kind == "Boss" then
		for _, fx in { 0.15, 0.38, 0.62, 0.85 } do
			for _, fz in { 0.15, 0.4, 0.65 } do
				local x, z = x0 + (x1 - x0) * fx, z0 + (z1 - z0) * fz
				local clear = true
				for _, p in pillars do
					if math.abs(x - p[1]) < p[3] / 2 + 5 and math.abs(z - p[2]) < p[3] / 2 + 5 then
						clear = false
					end
				end
				if clear then
					table.insert(mobSpawns, { x, 0, z })
				end
			end
		end
	end

	table.insert(layout.Rooms, {
		Id = id,
		Kind = kind,
		Bounds = { Min = { x0, -5, z0 }, Max = { x1, 30, z1 } },
		Center = { cx, 0, cz },
		PlayerSpawns = spawns,
		MobSpawns = mobSpawns,
		Gates = gatesOf[id] or {},
		RewardSpot = { cx, 0, cz + math.min(10, (z1 - z0) / 4) },
		Next = NEXT[id] or {},
	})

	-- braziers in the corners of the bigger rooms
	if room and (x1 - x0) >= 70 then
		for _, sxz in { { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } } do
			local lx = cx + sxz[1] * ((x1 - x0) / 2 - 6)
			local lz = cz + sxz[2] * ((z1 - z0) / 2 - 6)
			table.insert(layout.Lights, { lx, 4, lz, 26, 255, 138, 40, 2 })
		end
	end
end

-- choice room stations and the warden's throne
table.insert(layout.Markers, { "Shop", -32, 0, -728, 0 })
table.insert(layout.Markers, { "Fountain", 0, 0, -752, 0 })
table.insert(layout.Markers, { "Shrine", 32, 0, -728, 0 })
table.insert(layout.Markers, { "Throne", 0, 0, -1000, 0 })
table.insert(layout.Markers, { "Obelisk", -26, 0, -20, 0 })
table.insert(layout.Markers, { "Obelisk", 26, 0, -20, 0 })

-- the walk graph: room centres, doorways and gates
local NODES = {
	{ 0, -27 }, { 0, -54 }, { 0, -81 }, { 0, -108 }, { 0, -162 }, { 0, -216 }, { 0, -243 }, { 0, -270 }, { 0, -324 },
	{ 0, -378 }, { 0, -405 }, { -45, -405 }, { 45, -405 }, { -45, -432 }, { 45, -432 }, { -45, -459 }, { 45, -459 },
	{ -45, -486 }, { 45, -486 }, { -81, -540 }, { 81, -540 }, { -81, -594 }, { 81, -594 }, { -81, -621 }, { 81, -621 },
	{ -81, -648 }, { 81, -648 }, { -81, -675 }, { 81, -675 }, { 0, -675 }, { 0, -702 }, { 0, -747 }, { 0, -792 },
	{ 0, -819 }, { 0, -846 }, { 0, -927 },
}
for _, n in NODES do
	table.insert(layout.Nav.Nodes, { n[1], 0, n[2] })
end
layout.Nav.Edges = {
	{ 1, 2 }, { 2, 3 }, { 3, 4 }, { 4, 5 }, { 5, 6 }, { 6, 7 }, { 7, 8 }, { 8, 9 }, { 9, 10 }, { 10, 11 }, { 11, 12 },
	{ 11, 13 }, { 12, 14 }, { 13, 15 }, { 14, 16 }, { 15, 17 }, { 16, 18 }, { 17, 19 }, { 18, 20 }, { 19, 21 },
	{ 20, 22 }, { 21, 23 }, { 22, 24 }, { 23, 25 }, { 24, 26 }, { 25, 27 }, { 26, 28 }, { 27, 29 }, { 28, 30 },
	{ 29, 30 }, { 30, 31 }, { 31, 32 }, { 32, 33 }, { 33, 34 }, { 34, 35 }, { 35, 36 },
}

return layout
