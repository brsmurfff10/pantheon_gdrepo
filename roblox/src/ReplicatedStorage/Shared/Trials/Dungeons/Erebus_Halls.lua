-- Erebus_Halls: the Halls of Erebus raid (roblox/ONLINE.md "Raids"), a hand-made layout in the Layout format
-- (roblox/TRIALS.md "Layout format"), computed at require time from room rectangles like Test_Mini. Greybox = true:
-- DungeonBuilder draws plain floors and walls; Services/Online/RaidService then re-skins them in obsidian and violet
-- and raises the hall's own decor (pillars of night, braziers of black fire, the Unlit Throne).
--
-- North is -Z (screen-up). One path, no forks; every fight room is scripted by RaidService (Online.Room = "Scripted"):
--   Start (the Black Threshold) -> corridor -> Combat H (the Hall of Hollow Kings: three trash packs with elites)
--   -> corridor -> Elite A (Achlys' Weeping Court: the mid boss) -> corridor -> Boss T (the Unlit Throne: Erebus)
-- The throne room is a 198-stud square around an open circle of radius ~90 (the void creep closes it in phase 3);
-- its pillars stand in the corners, outside the circle.

local WALL_H = 14
local WALL_T = 3
local DOOR = 13.5 -- half a doorway (3 cells wide)

-- id, kind, name, minX, maxX, minZ, maxZ, openings { N = {{a, b}}, S = ... } ("all" = no wall on that side)
local RECTS = {
	{ "S", "Start", "The Black Threshold", -45, 45, -60, 0, { N = { { -DOOR, DOOR } } } },
	{ "C1", "Corridor", "Stair of Ash", -DOOR, DOOR, -114, -60, { N = "all", S = "all" } },
	{ "H", "Combat", "Hall of Hollow Kings", -72, 72, -258, -114, { S = { { -DOOR, DOOR } }, N = { { -DOOR, DOOR } } } },
	{ "C2", "Corridor", "Weeping Stair", -DOOR, DOOR, -312, -258, { N = "all", S = "all" } },
	{ "A", "Elite", "Achlys' Weeping Court", -72, 72, -456, -312, { S = { { -DOOR, DOOR } }, N = { { -DOOR, DOOR } } } },
	{ "C3", "Corridor", "Stair of Unlight", -DOOR, DOOR, -510, -456, { N = "all", S = "all" } },
	{ "T", "Boss", "The Unlit Throne", -99, 99, -708, -510, { S = { { -DOOR, DOOR } } } },
}

local NEXT = { S = { "C1" }, C1 = { "H" }, H = { "C2" }, C2 = { "A" }, A = { "C3" }, C3 = { "T" }, T = {} }

-- { Id, x, z, From, To }: 3-cell gates in the doorways (yaw 0: they span X)
local GATES = {
	{ "G1", 0, -114, "C1", "H" },
	{ "G2", 0, -258, "H", "C2" },
	{ "G3", 0, -312, "C2", "A" },
	{ "G4", 0, -456, "A", "C3" },
	{ "G5", 0, -510, "C3", "T" },
}

-- Cover: { x, z, size } square pillars.
local PILLARS = {
	H = { { -40, -150, 6 }, { 40, -150, 6 }, { -40, -222, 6 }, { 40, -222, 6 } },
	A = { { -50, -340, 5 }, { 50, -340, 5 }, { -50, -428, 5 }, { 50, -428, 5 } },
	T = { { -84, -525, 8 }, { 84, -525, 8 }, { -84, -693, 8 }, { 84, -693, 8 } },
}

local layout = {
	Id = "Erebus_Halls",
	Realm = "Erebus",
	Version = 1,
	Greybox = true,
	Bounds = { Min = { -110, -5, -720 }, Max = { 110, 40, 5 } },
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
		for _, r in RECTS do
			if r[1] == roomId and (r[2] == "Combat" or r[2] == "Elite" or r[2] == "Boss") then
				gatesOf[roomId] = gatesOf[roomId] or {}
				table.insert(gatesOf[roomId], id)
			end
		end
	end
end

local function wall(x0: number, z0: number, x1: number, z1: number)
	local sx = math.max(math.abs(x1 - x0), WALL_T)
	local sz = math.max(math.abs(z1 - z0), WALL_T)
	table.insert(layout.Collision, { (x0 + x1) / 2, WALL_H / 2, (z0 + z1) / 2, sx, WALL_H, sz, 0 })
end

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
	local id, kind, name, x0, x1, z0, z1, open = r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8]
	local room = kind ~= "Corridor"
	side(z0, x0, x1, open.N, true, room)
	side(z1, x0, x1, open.S, true, room)
	side(x0, z0, z1, open.W, false, room)
	side(x1, z0, z1, open.E, false, room)
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	table.insert(layout.Floors, { cx, -0.5, cz, x1 - x0, 1, z1 - z0 })

	local pillars = PILLARS[id] or {}
	for _, p in pillars do
		table.insert(layout.Collision, { p[1], WALL_H / 2, p[2], p[3], WALL_H, p[3], 0 })
	end

	-- party spawns: two rows of five near the south side (where the raid comes in)
	local spawns = {}
	for row = 0, 1 do
		for i = 1, 5 do
			table.insert(spawns, { cx + (i - 3) * 6, 0, z1 - math.min(12, (z1 - z0) / 3) - row * 6 })
		end
	end

	local mobSpawns = {}
	if kind == "Combat" or kind == "Elite" or kind == "Boss" then
		for _, fx in { 0.2, 0.4, 0.6, 0.8 } do
			for _, fz in { 0.15, 0.35, 0.55 } do
				table.insert(mobSpawns, { x0 + (x1 - x0) * fx, 0, z0 + (z1 - z0) * fz })
			end
		end
	end

	table.insert(layout.Rooms, {
		Id = id,
		Kind = kind,
		Name = name,
		Bounds = { Min = { x0, -5, z0 }, Max = { x1, 30, z1 } },
		Center = { cx, 0, cz },
		PlayerSpawns = spawns,
		MobSpawns = mobSpawns,
		Gates = gatesOf[id] or {},
		RewardSpot = { cx, 0, cz + math.min(10, (z1 - z0) / 4) },
		Next = NEXT[id] or {},
	})

	-- black-fire braziers (violet light) in the corners of the rooms, two along each corridor
	if room then
		for _, sxz in { { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } } do
			local lx = cx + sxz[1] * ((x1 - x0) / 2 - 8)
			local lz = cz + sxz[2] * ((z1 - z0) / 2 - 8)
			table.insert(layout.Lights, { lx, 5, lz, 34, 150, 100, 255, 2.4 })
		end
	else
		table.insert(layout.Lights, { 0, 5, z0 + 12, 24, 150, 100, 255, 1.6 })
		table.insert(layout.Lights, { 0, 5, z1 - 12, 24, 150, 100, 255, 1.6 })
	end
end

-- the walk graph down the middle (the doorways all sit on x = 0)
local NODES = {
	{ 0, -30 }, { 0, -60 }, { 0, -87 }, { 0, -114 }, { 0, -186 }, { 0, -258 }, { 0, -285 }, { 0, -312 }, { 0, -384 },
	{ 0, -456 }, { 0, -483 }, { 0, -510 }, { 0, -609 },
}
for i, n in NODES do
	table.insert(layout.Nav.Nodes, { n[1], 0, n[2] })
	if i > 1 then
		table.insert(layout.Nav.Edges, { i - 1, i })
	end
end

return layout
