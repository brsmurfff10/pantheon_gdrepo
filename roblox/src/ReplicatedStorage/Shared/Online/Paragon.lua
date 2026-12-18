--!strict
-- Pantheon Online Paragon (roblox/ONLINE.md "Endgame loops"): past the level cap (Leveling.MaxLevel) XP fills Paragon
-- levels. Each Paragon level grants one point to spend on one of four boards; every point adds a small stat. Pure
-- data, shared: Services/Online/ParagonService (server) stores and applies it, Controllers/Online/RiftUi (the Paragon
-- tab) spends points, WorldHud / Nameplates show the Paragon level.
--
-- Boards (per point; each board caps at Boards[i].Cap points):
--   Might      +0.5% Damage, +0.2% Damage vs Elites
--   Vitality   +0.6% Max Health, +2 Armour
--   Precision  +0.1% Critical Chance, +0.6% Critical Damage
--   Celerity   +0.15% Cooldown Reduction, +0.1% Move Speed
-- Stats go through GearStatService's sheet (StatSheet keys), so the usual caps (StatSheet.Caps) still hold.
--
-- API:
--   Paragon.XpToNext(paragonLevel) -> number      XP from paragon level p to p + 1
--   Paragon.Boards                                 { { Id, Name, Glyph, Color, Cap, Stats = { [statKey] = perPoint } } }
--   Paragon.Get(boardId) -> board?
--   Paragon.Sheet(points) -> { [statKey] = number }  the stat sheet for { [boardId] = points }
--   Paragon.Spent(points) -> number
--   Paragon.MaxLevel                                (a safety cap)

local Paragon = {}

Paragon.MaxLevel = 10000
Paragon.BaseXp = 120000
Paragon.XpGrowth = 0.02 -- +2% per paragon level

function Paragon.XpToNext(level: number): number
	local p = math.max(math.floor(if typeof(level) == "number" and level == level then level else 0), 0)
	return math.floor(Paragon.BaseXp * (1 + Paragon.XpGrowth * p))
end

export type Board = {
	Id: string,
	Name: string,
	Glyph: string,
	Color: Color3,
	Cap: number,
	Blurb: string,
	Stats: { [string]: number },
}

Paragon.Boards = table.freeze({
	table.freeze({
		Id = "Might",
		Name = "Might",
		Glyph = "⚔",
		Color = Color3.fromRGB(240, 96, 70),
		Cap = 400,
		Blurb = "Hit harder, and harder still against elites.",
		Stats = table.freeze({ Damage = 0.005, DamageVsElites = 0.002 }),
	}),
	table.freeze({
		Id = "Vitality",
		Name = "Vitality",
		Glyph = "✚",
		Color = Color3.fromRGB(110, 230, 140),
		Cap = 400,
		Blurb = "More health and armour.",
		Stats = table.freeze({ MaxHealthPct = 0.006, Armor = 2 }),
	}),
	table.freeze({
		Id = "Precision",
		Name = "Precision",
		Glyph = "◆",
		Color = Color3.fromRGB(240, 196, 92),
		Cap = 400,
		Blurb = "Critical strikes, more often and harder.",
		Stats = table.freeze({ CritChance = 0.001, CritDamage = 0.006 }),
	}),
	table.freeze({
		Id = "Celerity",
		Name = "Celerity",
		Glyph = "♦",
		Color = Color3.fromRGB(90, 170, 255),
		Cap = 200,
		Blurb = "Faster cooldowns and a quicker step.",
		Stats = table.freeze({ CooldownReduction = 0.0015, MoveSpeed = 0.001 }),
	}),
} :: { Board })

local byId: { [string]: Board } = {}
for _, board in Paragon.Boards do
	byId[board.Id] = board
end

function Paragon.Get(id: any): Board?
	return if type(id) == "string" then byId[id] else nil
end

function Paragon.Spent(points: { [string]: number }?): number
	local total = 0
	for id, n in points or {} do
		if byId[id] and typeof(n) == "number" then
			total += math.max(math.floor(n), 0)
		end
	end
	return total
end

function Paragon.Sheet(points: { [string]: number }?): { [string]: number }
	local sheet: { [string]: number } = {}
	for id, n in points or {} do
		local board = byId[id]
		if board and typeof(n) == "number" and n > 0 then
			local count = math.min(math.floor(n), board.Cap)
			for key, per in board.Stats do
				sheet[key] = (sheet[key] or 0) + per * count
			end
		end
	end
	return sheet
end

return table.freeze(Paragon)
