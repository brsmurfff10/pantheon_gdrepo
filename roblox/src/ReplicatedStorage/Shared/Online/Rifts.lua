--!strict
-- Pantheon Online Rifts (roblox/ONLINE.md "Endgame loops"): timed, scaling dungeon runs, tiers 1..MaxTier. Pure data and
-- formulas, shared: the server's Services/Online/RiftService runs them, the client's Controllers/Online/RiftUi shows
-- them (the obelisk panel, the run HUD, the leaderboards).
--
-- A rift is a Trials dungeon (TrialService.StartOnlineRun, the same tech as the dungeon gates) of a random realm, with:
--   timer      TimeLimit seconds (clearing within it unlocks the next tiers; past it the rift can still be finished,
--              for half the rewards and no unlock)
--   progress   every kill fills the bar: Leveling.MobCost(mob) x ProgressPerCost (x EliteMult for elites, nothing for
--              summoned mobs); the goal is ProgressGoal x (1 + ProgressPerExtraPlayer x (party - 1))
--   guardian   a full bar summons the Rift Guardian (a Myth boss, GuardianPool) beside the party; slaying it clears the
--              rift. The dungeon's own warden counts as the guardian too (a party that reaches the boss room first)
--   scaling    mob health x HealthScale(tier) and damage x DamageScale(tier), on top of the party's level power
--   rewards    Rewards(tier, inTime) -> { XpFraction, Gold, Items, MinRarity, Essence, Materials }
--
-- API:
--   Rifts.MaxTier, Rifts.TimeLimit, Rifts.MinLevel, Rifts.ProgressGoal, ...
--   Rifts.HealthScale(tier) / Rifts.DamageScale(tier) -> number
--   Rifts.Goal(partySize) -> number
--   Rifts.Unlocks(seconds) -> number           tiers unlocked by a clear in that time (0 when over time)
--   Rifts.Rewards(tier, inTime) -> table
--   Rifts.Score(tier, seconds) -> number        the leaderboard value (higher tier first, then the faster time)
--   Rifts.FromScore(score) -> (tier, seconds)
--   Rifts.FormatTime(seconds) -> "m:ss"
--   Rifts.ClampTier(n) -> integer 1..MaxTier

local Rifts = {}

Rifts.MaxTier = 150
Rifts.TimeLimit = 540 -- 9 minutes
Rifts.MinLevel = 50 -- heroes below this can't open a rift (the debug command skips it)
Rifts.ObeliskNpc = "RiftWarden" -- Shared/Online/Npcs id standing at the obelisk in Helios' Rest
Rifts.ObeliskZone = "Outskirts"
Rifts.UseRange = 24 -- studs from the obelisk the panel's START works within
Rifts.PartyRadius = 45 -- party members within this of the obelisk come along
Rifts.Realms = { "Necropolis", "Asphodel", "Yomi" } -- Shared/Trials/Realms ids a rift may open into

-- Progress
Rifts.ProgressPerCost = 1
Rifts.EliteMult = 5
Rifts.WardenProgress = 1 -- the dungeon warden fills the bar (and counts as the guardian)
Rifts.ProgressGoal = 80
Rifts.ProgressPerExtraPlayer = 0.35

-- Scaling (multiplies the party-level power TrialService already applies)
Rifts.HealthGrowth = 1.08
Rifts.DamageGrowth = 1.045
Rifts.GuardianHealth = 5 -- the guardian's extra health multiplier over a tier's mobs (it is a Myth boss already)
Rifts.GuardianDamage = 1

-- The Rift Guardian: a Myth boss id (Shared/Trials/MobDefs/Bosses.lua); RiftService skips ids MobService doesn't know.
Rifts.GuardianPool = {
	"boss_plutus", "boss_atlach_nacha", "boss_theokoles", "boss_pluto", "boss_king_midas", "boss_icarus",
	"boss_wendigo", "boss_zodd", "boss_aphrodite", "boss_naamah",
}

Rifts.Colors = {
	Rift = Color3.fromRGB(170, 110, 255),
	RiftDeep = Color3.fromRGB(96, 52, 180),
	Timer = Color3.fromRGB(240, 196, 92),
	Late = Color3.fromRGB(255, 104, 84),
	Guardian = Color3.fromRGB(255, 120, 200),
}

function Rifts.ClampTier(n: any): number
	local value = if typeof(n) == "number" and n == n then n else 1
	return math.clamp(math.floor(value), 1, Rifts.MaxTier)
end

function Rifts.HealthScale(tier: number): number
	return Rifts.HealthGrowth ^ (Rifts.ClampTier(tier) - 1)
end

function Rifts.DamageScale(tier: number): number
	return Rifts.DamageGrowth ^ (Rifts.ClampTier(tier) - 1)
end

function Rifts.Goal(partySize: number): number
	local extra = math.max(math.floor(partySize) - 1, 0)
	return Rifts.ProgressGoal * (1 + Rifts.ProgressPerExtraPlayer * extra)
end

-- A clear within the time limit unlocks the next tier; a fast one skips ahead (D3-style).
function Rifts.Unlocks(seconds: number): number
	if seconds > Rifts.TimeLimit then
		return 0
	elseif seconds <= Rifts.TimeLimit / 3 then
		return 3
	elseif seconds <= Rifts.TimeLimit / 2 then
		return 2
	end
	return 1
end

export type Reward = {
	XpFraction: number, -- of the hero's XpToNext (Paragon XP at the level cap)
	Gold: number, -- x Leveling.Power(level)
	Items: number,
	MinRarity: string,
	Essence: number,
	Materials: number,
}

function Rifts.Rewards(tier: number, inTime: boolean): Reward
	local t = Rifts.ClampTier(tier)
	local reward: Reward = {
		XpFraction = 0.2 + 0.012 * t,
		Gold = math.floor(220 * (1 + 0.06 * t)),
		Items = math.min(2 + math.floor(t / 10), 8),
		MinRarity = if t >= 20 then "Legendary" else "Rare",
		Essence = 20 + 4 * t,
		Materials = 2 + math.floor(t / 5),
	}
	if not inTime then
		reward.XpFraction *= 0.5
		reward.Gold = math.floor(reward.Gold * 0.5)
		reward.Items = math.max(math.floor(reward.Items / 2), 1)
		reward.MinRarity = "Rare"
		reward.Essence = math.floor(reward.Essence * 0.5)
		reward.Materials = math.max(math.floor(reward.Materials / 2), 1)
	end
	return reward
end

-- Leaderboard value: tier x 100000 + (99999 - seconds), so a higher tier always ranks first, then the faster time.
local SCORE_BASE = 100000
function Rifts.Score(tier: number, seconds: number): number
	local s = math.clamp(math.floor(seconds), 0, SCORE_BASE - 1)
	return Rifts.ClampTier(tier) * SCORE_BASE + (SCORE_BASE - 1 - s)
end

function Rifts.FromScore(score: number): (number, number)
	local tier = math.floor(score / SCORE_BASE)
	local seconds = SCORE_BASE - 1 - (score - tier * SCORE_BASE)
	return tier, seconds
end

function Rifts.FormatTime(seconds: number): string
	local s = math.max(math.floor(seconds), 0)
	return string.format("%d:%02d", s // 60, s % 60)
end

----------------------------------------------------------------------------------------------------
-- Weekly rift affixes (ONLINE.md "Wave 9", Stream C). Every UTC week (Monday 00:00, the WeeklyChallenge week index:
-- the same on every server and client) the obelisk burns with AffixCount(tier) affixes: none below AffixTiers[1]
-- (10), 2 from it, 3 from AffixTiers[2] (40). The first slot alternates Tyrannical (guardian) / Fortified (the rest)
-- by week; the others are drawn (seeded by the week) from the remaining pool. A rift keeps the affixes it opened with.
-- RiftService runs them server-side (damage / heal filters, death hooks, a hazard scheduler); RiftUi lists them on
-- the RIFTS tab and the run tracker. Numbers scale with nothing but the tier's own scaling (hazards hit for a share
-- of the hero's max health), so they stay fair at every tier.
--   Rifts.Affixes[id] = { Id, Name, Glyph, Color, Text, ... tuning }
--   Rifts.AffixWeek(unix?) -> week index          Rifts.WeekEndsAt(week) -> unix
--   Rifts.WeeklyAffixes(week) -> { id } (3, in slot order)
--   Rifts.AffixCount(tier) -> 0 | 2 | 3            Rifts.AffixesFor(tier, week?) -> { id }
----------------------------------------------------------------------------------------------------

Rifts.AffixTiers = { 10, 40 }
Rifts.AffixPair = { "Tyrannical", "Fortified" } -- the first slot, alternating by week
Rifts.AffixPool = { "Volcanic", "Bolstering", "Necrotic", "Storming", "Sanguine", "Raging" }

Rifts.Affixes = table.freeze({
	Tyrannical = table.freeze({
		Id = "Tyrannical", Name = "Tyrannical", Glyph = "♛", Color = Color3.fromRGB(255, 150, 70),
		Text = "The Rift Guardian and the dungeon's warden have 40% more health and deal 15% more damage.",
		HealthMult = 1.4, DamageMult = 1.15,
	}),
	Fortified = table.freeze({
		Id = "Fortified", Name = "Fortified", Glyph = "◆", Color = Color3.fromRGB(150, 190, 255),
		Text = "Every monster but the guardian has 25% more health and deals 15% more damage.",
		HealthMult = 1.25, DamageMult = 1.15,
	}),
	Volcanic = table.freeze({
		Id = "Volcanic", Name = "Volcanic", Glyph = "▲", Color = Color3.fromRGB(255, 96, 40),
		Text = "In a fight, plumes of fire erupt beneath heroes. Keep moving.",
		Interval = 6, Delay = 1.6, Radius = 4.5, HealthFraction = 0.16, CombatRange = 40,
	}),
	Bolstering = table.freeze({
		Id = "Bolstering", Name = "Bolstering", Glyph = "✚", Color = Color3.fromRGB(255, 210, 80),
		Text = "When a monster dies, those near it grow stronger: 10% more damage and toughness per stack (up to 10).",
		Radius = 26, PerStack = 0.1, MaxStacks = 10,
	}),
	Necrotic = table.freeze({
		Id = "Necrotic", Name = "Necrotic", Glyph = "☠", Color = Color3.fromRGB(120, 210, 110),
		Text = "Monster blows rot: each stack cuts the healing you receive by 6% for 8 seconds (up to 12 stacks).",
		PerStack = 0.06, MaxStacks = 12, Duration = 8,
	}),
	Storming = table.freeze({
		Id = "Storming", Name = "Storming", Glyph = "≈", Color = Color3.fromRGB(140, 200, 255),
		Text = "Monsters in a fight call lightning: a line of strikes walks toward a hero.",
		Interval = 9, Strikes = 4, Spacing = 5, Step = 0.35, Delay = 1.1, Radius = 4, HealthFraction = 0.1, CombatRange = 30,
	}),
	Sanguine = table.freeze({
		Id = "Sanguine", Name = "Sanguine", Glyph = "♥", Color = Color3.fromRGB(220, 40, 70),
		Text = "Fallen monsters leave a pool of blood that heals monsters and burns heroes standing in it.",
		Radius = 6, Duration = 12, Tick = 1, HealFraction = 0.05, HealthFraction = 0.04,
	}),
	Raging = table.freeze({
		Id = "Raging", Name = "Raging", Glyph = "▼", Color = Color3.fromRGB(255, 70, 60),
		Text = "Monsters below 30% health enrage, dealing 50% more damage.",
		Threshold = 0.3, DamageMult = 1.5,
	}),
})

local WEEK = 7 * 24 * 3600
local WEEK_EPOCH = 4 * 24 * 3600 -- 1970-01-05 00:00 UTC, a Monday (WeeklyChallenge's week index)

function Rifts.AffixWeek(unix: number?): number
	return math.floor(((unix or os.time()) - WEEK_EPOCH) / WEEK)
end

function Rifts.WeekEndsAt(week: number): number
	return WEEK_EPOCH + (week + 1) * WEEK
end

function Rifts.WeeklyAffixes(week: number): { string }
	local rng = Random.new(week * 15485863 + 32452843)
	local list = { Rifts.AffixPair[(week % #Rifts.AffixPair) + 1] }
	local pool = table.clone(Rifts.AffixPool)
	for _ = 1, 2 do
		table.insert(list, table.remove(pool, rng:NextInteger(1, #pool)) :: string)
	end
	return list
end

function Rifts.AffixCount(tier: number): number
	local t = Rifts.ClampTier(tier)
	if t >= Rifts.AffixTiers[2] then
		return 3
	elseif t >= Rifts.AffixTiers[1] then
		return 2
	end
	return 0
end

function Rifts.AffixesFor(tier: number, week: number?): { string }
	local count = Rifts.AffixCount(tier)
	local list = {}
	if count > 0 then
		local weekly = Rifts.WeeklyAffixes(week or Rifts.AffixWeek())
		for i = 1, math.min(count, #weekly) do
			table.insert(list, weekly[i])
		end
	end
	return list
end

return table.freeze(Rifts)
