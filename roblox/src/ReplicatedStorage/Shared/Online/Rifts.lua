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

return table.freeze(Rifts)
