--!strict
-- Pantheon Online Season Pass and weekly tasks (ONLINE.md "Duels, Coliseum, photo mode and the Season Pass"). Pure
-- data, shared by the server's Online/BattlePassService and the client's Online/BattlePassUi.
--
-- The pass: Tiers tiers of XpPerTier pass XP each. Pass XP comes from what the hero does (the achievement tallies
-- AchievementService keeps: kills, elites, bosses, bounties, quests, dungeons, world events, daily tasks, duels; see
-- TallyXp) and from finishing weekly tasks (Weekly.Xp). Every tier has a FREE reward (gold, Essence, runes, a few
-- cosmetics) and a PREMIUM reward (Agora cosmetics, more Essence and runes). Premium is unlocked per season with
-- Ambrosia (PremiumCost, spent through CosmeticService.SpendAmbrosia): no Robux product of its own.
--
-- Rewards: { Gold = n } (x Leveling.Power(hero level), like the login gold) | { Essence = n } | { Rune = id, Count = n }
-- | { Cosmetic = id } (already owned: CosmeticDupeEssence Essence instead).
--
-- Seasons: BattlePass.Season() -> (id, name, endsAt?) reads Shared/Online/Seasons when another module provides it
-- (guarded: Current() / CurrentSeason / Current / CurrentId), else DefaultSeason. A new season id resets the pass.
--
-- Weekly tasks: Weekly.Pool (stat-based, like the dailies), three a week per player (Weekly.Pick(week, userId)); the
-- week starts Monday 00:00 UTC (BattlePass.Week).

local BattlePass = {}

BattlePass.Tiers = 30
BattlePass.XpPerTier = 1000
BattlePass.PremiumCost = 950 -- Ambrosia, per season
BattlePass.CosmeticDupeEssence = 40

BattlePass.DefaultSeason = table.freeze({ Id = "S1", Name = "Season of Embers", EndsAt = nil :: number? })

-- Pass XP per unit of an achievement tally stat (Shared/Online/Achievements stat keys; DuelsWon / DuelsFought are
-- fed by DuelService).
BattlePass.TallyXp = table.freeze({
	Kills = 4,
	EliteKills = 16,
	BossKills = 150,
	BountiesCompleted = 100,
	QuestsCompleted = 60,
	DungeonsCleared = 200,
	WorldEvents = 120,
	WorldEventWins = 60,
	DailiesDone = 250,
	DuelsWon = 60,
	DuelsFought = 20,
} :: { [string]: number })

BattlePass.SourceLabels = table.freeze({
	Kills = "Monsters slain",
	EliteKills = "Elites slain",
	BossKills = "Bosses slain",
	BountiesCompleted = "Bounties",
	QuestsCompleted = "Quests",
	DungeonsCleared = "Dungeons",
	WorldEvents = "World events",
	WorldEventWins = "World events won",
	DailiesDone = "Daily tasks",
	DuelsWon = "Duels won",
	DuelsFought = "Duels fought",
	Weekly = "Weekly task",
	Debug = "Debug",
} :: { [string]: string })

local function freeze(list: { any }): { any }
	for _, v in list do
		table.freeze(v)
	end
	return table.freeze(list)
end

-- [tier] = reward. Tier 30 is the season's crown.
BattlePass.Free = freeze({
	{ Gold = 200 }, { Essence = 15 }, { Rune = "Fury", Count = 1 }, { Gold = 300 }, { Essence = 20 },
	{ Rune = "Swiftness", Count = 1 }, { Gold = 400 }, { Essence = 25 }, { Rune = "Quickening", Count = 1 }, { Cosmetic = "ripple_steps" },
	{ Gold = 500 }, { Essence = 30 }, { Rune = "Overture", Count = 1 }, { Gold = 600 }, { Essence = 35 },
	{ Rune = "Ember", Count = 1 }, { Gold = 700 }, { Essence = 40 }, { Rune = "Frost", Count = 1 }, { Cosmetic = "sakura_drift" },
	{ Gold = 800 }, { Essence = 45 }, { Rune = "Storm", Count = 1 }, { Gold = 900 }, { Essence = 50 },
	{ Rune = "Aegis", Count = 1 }, { Gold = 1000 }, { Essence = 60 }, { Rune = "Echo", Count = 1 }, { Cosmetic = "ashen_cape" },
})

BattlePass.Premium = freeze({
	{ Cosmetic = "bone_wings" }, { Essence = 30 }, { Rune = "Leech", Count = 1 }, { Essence = 30 }, { Cosmetic = "solar_trail" },
	{ Rune = "Nemesis", Count = 1 }, { Essence = 40 }, { Cosmetic = "royal_cape" }, { Rune = "Ember", Count = 2 }, { Cosmetic = "spirit_wisps" },
	{ Essence = 50 }, { Rune = "Storm", Count = 2 }, { Cosmetic = "ember_steps" }, { Essence = 50 }, { Cosmetic = "tide_cape" },
	{ Rune = "Sunder", Count = 1 }, { Essence = 60 }, { Cosmetic = "cinder_aura" }, { Rune = "Echo", Count = 1 }, { Cosmetic = "star_steps" },
	{ Essence = 70 }, { Cosmetic = "frost_trail" }, { Rune = "Sunder", Count = 1 }, { Essence = 80 }, { Cosmetic = "hellfire_trail" },
	{ Rune = "Echo", Count = 2 }, { Cosmetic = "psyche_wings" }, { Essence = 100 }, { Cosmetic = "golden_halo" }, { Cosmetic = "phoenix_wings" },
})

-- Weekly tasks: bigger objectives on the same tallies as the dailies.
BattlePass.Weekly = table.freeze({
	Count = 3,
	Xp = 1500, -- pass XP per task
	Rewards = table.freeze({ Gold = 1500, Essence = 60 }),
	Pool = freeze({
		{ Id = "w_slay", Text = "Slay 400 monsters", Stat = "Kills", Need = 400 },
		{ Id = "w_elites", Text = "Defeat 25 elite monsters", Stat = "EliteKills", Need = 25 },
		{ Id = "w_bosses", Text = "Defeat 3 zone or world bosses", Stat = "BossKills", Need = 3 },
		{ Id = "w_dungeons", Text = "Clear 5 dungeons", Stat = "DungeonsCleared", Need = 5 },
		{ Id = "w_events", Text = "Take part in 5 world events", Stat = "WorldEvents", Need = 5 },
		{ Id = "w_bounties", Text = "Turn in 10 bounties", Stat = "BountiesCompleted", Need = 10 },
		{ Id = "w_dailies", Text = "Finish 12 daily tasks", Stat = "DailiesDone", Need = 12 },
		{ Id = "w_duels", Text = "Win 5 duels", Stat = "DuelsWon", Need = 5 },
		{ Id = "w_gold", Text = "Earn 10,000 gold", Stat = "GoldEarned", Need = 10000 },
	}),
})

local weeklyById: { [string]: any } = {}
for _, task in BattlePass.Weekly.Pool do
	weeklyById[task.Id] = task
end

function BattlePass.WeeklyGet(id: any): any
	return if type(id) == "string" then weeklyById[id] else nil
end

-- The UTC week number (weeks start Monday 00:00 UTC; unix day 0 was a Thursday).
function BattlePass.Week(unixTime: number?): number
	local day = math.floor((unixTime or os.time()) / 86400)
	return math.floor((day + 3) / 7)
end

-- Seconds until the next weekly reset.
function BattlePass.WeekResetIn(unixTime: number?): number
	local t = unixTime or os.time()
	local nextWeek = BattlePass.Week(t) + 1
	return math.max(nextWeek * 7 * 86400 - 3 * 86400 - t, 0)
end

-- Three distinct weekly tasks for (week, userId): the same on every server.
function BattlePass.WeeklyPick(week: number, userId: number): { string }
	local rng = Random.new(week * 7919 + (userId % 1000003))
	local pool = {}
	for _, task in BattlePass.Weekly.Pool do
		table.insert(pool, task.Id)
	end
	local out = {}
	for _ = 1, math.min(BattlePass.Weekly.Count, #pool) do
		local index = rng:NextInteger(1, #pool)
		table.insert(out, table.remove(pool, index) :: string)
	end
	return out
end

-- Tier reached (0..Tiers) with `xp` pass XP, and the XP into the next tier.
function BattlePass.TierOf(xp: number): (number, number)
	local tier = math.clamp(math.floor(xp / BattlePass.XpPerTier), 0, BattlePass.Tiers)
	local into = if tier >= BattlePass.Tiers then BattlePass.XpPerTier else xp - tier * BattlePass.XpPerTier
	return tier, into
end

function BattlePass.MaxXp(): number
	return BattlePass.Tiers * BattlePass.XpPerTier
end

-- The current season: (id, name, endsAt unix?). Reads Shared/Online/Seasons when it exists (guarded).
function BattlePass.Season(): (string, string, number?)
	local fallback = BattlePass.DefaultSeason
	local ok, id, name, endsAt = pcall(function()
		local module = script.Parent:FindFirstChild("Seasons")
		if not module or not module:IsA("ModuleScript") then
			return nil
		end
		local Seasons: any = require(module)
		if type(Seasons) ~= "table" then
			return nil
		end
		local current: any = nil
		if type(Seasons.Current) == "function" then
			current = Seasons.Current()
			if current == nil and type(Seasons.List) == "table" then
				-- between seasons: the pass of the last season that started stays up
				local now = os.time()
				for _, season in Seasons.List do
					if type(season) == "table" and tonumber(season.Starts) and season.Starts <= now
						and (current == nil or season.Starts > current.Starts)
					then
						current = season
					end
				end
			end
		elseif Seasons.CurrentSeason ~= nil then
			current = if type(Seasons.CurrentSeason) == "function" then Seasons.CurrentSeason() else Seasons.CurrentSeason
		elseif Seasons.Current ~= nil then
			current = Seasons.Current
		elseif Seasons.CurrentId ~= nil then
			current = Seasons.CurrentId
		end
		if type(current) == "table" and current.Id ~= nil then
			local ends = tonumber(current.EndsAt or current.Ends or current.End)
			return tostring(current.Id), tostring(current.Name or current.Id), ends
		elseif type(current) == "string" or type(current) == "number" then
			return tostring(current), "Season " .. tostring(current), nil
		end
		return nil
	end)
	if ok and type(id) == "string" and id ~= "" then
		return id, (if type(name) == "string" then name else id), (if type(endsAt) == "number" then endsAt else nil)
	end
	return fallback.Id, fallback.Name, fallback.EndsAt
end

-- Short text for a reward ("250 gold", "30 Essence", "Rune of Fury x2", the cosmetic's name).
function BattlePass.RewardText(reward: any, cosmeticName: ((string) -> string?)?): string
	if type(reward) ~= "table" then
		return "?"
	end
	if reward.Gold then
		return `{reward.Gold} gold`
	elseif reward.Essence then
		return `{reward.Essence} Essence`
	elseif reward.Rune then
		local count = tonumber(reward.Count) or 1
		return if count > 1 then `{reward.Rune} rune x{count}` else `{reward.Rune} rune`
	elseif reward.Cosmetic then
		local name = cosmeticName and cosmeticName(reward.Cosmetic)
		return name or tostring(reward.Cosmetic)
	end
	return "?"
end

return table.freeze(BattlePass)
