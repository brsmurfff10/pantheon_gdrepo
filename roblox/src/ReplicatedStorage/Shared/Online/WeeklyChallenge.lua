--!strict
-- Pantheon Online weekly boss challenge (roblox/ONLINE.md "Endgame loops"): every UTC week (Monday 00:00) one Myth
-- boss (a "MythBoss" world event, Shared/Online/WorldEvents) is featured with 1-2 modifiers, and the first kill of it
-- that week pays each hero a bonus chest. Pure data, the same on every server (the pick is seeded by the week index).
-- Server: Services/Online/WeeklyChallengeService (modifiers, chest). Client: WorldBossUi line and RiftUi's Weekly tab
-- read the ReplicatedStorage attributes WeeklyWeek / WeeklyBoss / WeeklyMods ("Enraged,Warded") / WeeklyEndsAt.
--
-- Modifiers (WeeklyChallenge.Modifiers[id] = { Id, Name, Glyph, Text, ... tuning }):
--   Enraged     the boss deals x DamageMult damage
--   Fortified   the boss has x HealthMult health
--   Reinforced  every Interval seconds Count adds join the fight beside it
--   Warded      at each health threshold (Thresholds) the boss is warded (invulnerable) for Duration seconds and calls
--               WardAdds adds
--
-- API:
--   WeeklyChallenge.WeekIndex(unix?) -> number      weeks since Monday 1970-01-05 UTC
--   WeeklyChallenge.WeekStart(week) / WeekEnd(week) -> unix
--   WeeklyChallenge.Featured(week, bossIds) -> (bossDefId?, { modifierId })   deterministic for the week
--   WeeklyChallenge.Modifiers, WeeklyChallenge.ModifierOrder
--   WeeklyChallenge.Chest                           { Gold, Items, MinRarity, Essence, Materials }

local WeeklyChallenge = {}

local WEEK = 7 * 24 * 3600
local EPOCH = 4 * 24 * 3600 -- 1970-01-05 00:00 UTC, a Monday

function WeeklyChallenge.WeekIndex(unix: number?): number
	return (math.floor(((unix or os.time()) - EPOCH) / WEEK))
end

function WeeklyChallenge.WeekStart(week: number): number
	return EPOCH + week * WEEK
end

function WeeklyChallenge.WeekEnd(week: number): number
	return EPOCH + (week + 1) * WEEK
end

WeeklyChallenge.Modifiers = table.freeze({
	Enraged = table.freeze({
		Id = "Enraged",
		Name = "Enraged",
		Glyph = "▼",
		Text = "Deals 40% more damage.",
		DamageMult = 1.4,
	}),
	Fortified = table.freeze({
		Id = "Fortified",
		Name = "Fortified",
		Glyph = "◆",
		Text = "Has 35% more health.",
		HealthMult = 1.35,
	}),
	Reinforced = table.freeze({
		Id = "Reinforced",
		Name = "Reinforced",
		Glyph = "⚔",
		Text = "Calls fresh adds to its side every 25 seconds.",
		Interval = 25,
		Count = 3,
		MaxAlive = 9,
	}),
	Warded = table.freeze({
		Id = "Warded",
		Name = "Warded",
		Glyph = "●",
		Text = "Shields itself at 75%, 50% and 25% health and calls adds.",
		Thresholds = table.freeze({ 0.75, 0.5, 0.25 }),
		Duration = 5,
		WardAdds = 2,
	}),
})
WeeklyChallenge.ModifierOrder = table.freeze({ "Enraged", "Fortified", "Reinforced", "Warded" })

WeeklyChallenge.Chest = table.freeze({
	Gold = 1500, -- x Leveling.Power(boss level)
	Items = 2,
	MinRarity = "Legendary",
	Essence = 150,
	Materials = 6,
})

-- The week's featured boss (from `bossIds`, sorted so every server agrees) and its 1-2 modifiers.
function WeeklyChallenge.Featured(week: number, bossIds: { string }): (string?, { string })
	local ids = table.clone(bossIds)
	table.sort(ids)
	if #ids == 0 then
		return nil, {}
	end
	local rng = Random.new(week * 7919 + 104729)
	local boss = ids[rng:NextInteger(1, #ids)]
	local pool = table.clone(WeeklyChallenge.ModifierOrder) :: { string }
	local count = if rng:NextNumber() < 0.5 then 1 else 2
	local mods = {}
	for _ = 1, count do
		local index = rng:NextInteger(1, #pool)
		table.insert(mods, table.remove(pool, index) :: string)
	end
	return boss, mods
end

return table.freeze(WeeklyChallenge)
