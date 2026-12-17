-- Champion Mastery (roblox/TRIALS.md "Mastery"): a per-champion layer on top of the account-wide Altar. Each
-- champion earns Mastery XP from Trials runs played with it and climbs levels 1-10; each level unlocks a small
-- sidegrade or convenience for that champion only, so sticking with a champion pays off without making trying
-- another one feel like a loss. The Altar keeps the raw power; nothing here is a big stat gain.
--
-- Shared: the server (MasteryService, ProgressService, BoonService) awards and gates with it, the client
-- (Controllers/Trials/MasteryUi) draws levels, bars and the reward track from the same numbers.
--
-- XP is stored as a running total per champion; the level is always derived from it (Mastery.LevelFor), so the
-- curve can be retuned without migrating saves.

local Mastery = {}

Mastery.MaxLevel = 10

-- Total XP needed to reach each level (index = level). A full realm clear is ~165 XP (see Mastery.Xp), so
-- level 2 comes in about one clear and level 10 after roughly 25 full clears / 30-35 typical runs.
Mastery.Thresholds = table.freeze({ 0, 150, 370, 670, 1050, 1510, 2050, 2670, 3370, 4150 })

-- XP per run (Mastery.ComputeXp).
Mastery.Xp = table.freeze({
	PerRoom = 10, -- every room cleared (choice rooms passed count, as for the 8/8 full clear)
	PerElite = 15, -- every elite killed (capped at MaxElites per run)
	MaxElites = 4,
	PerBoss = 30, -- every boss killed (capped at MaxBosses per run)
	MaxBosses = 2,
	Victory = 40,
	FirstRunOfDay = 50, -- the first run of the (UTC) day with this champion that clears at least FirstRunMinRooms
	FirstRunMinRooms = 2,
	-- a small multiplier on the run's XP by difficulty (unknown or missing difficulty: none)
	Difficulty = table.freeze({ Easy = 0, Normal = 0, Hard = 0.1 }),
})

-- Level perks (Mastery.Unlocked(level, perk)).
Mastery.Perks = table.freeze({
	Signature = 2, -- the champion's signature Aspects (Boons with Champion = id) can be offered
	BronzeBorder = 3, -- portrait badge tier
	Reroll = 4, -- +1 Aspect reroll per run
	ChosenStart = 5, -- pick 1 of 3 Aspects at run start
	StartingObols = 6, -- +StartingObols obols at run start
	SilverBorder = 7,
	Tint = 8, -- effect tint options (stored and replicated; the VFX recolour hook reads it later)
	BlessedStart = 9, -- Chosen Start Aspects are at least Rare
	Title = 10, -- gold title + gold portrait frame
})
Mastery.RerollBonus = 1
Mastery.StartingObols = 30
Mastery.ChosenStartChoices = 3
Mastery.TitleSuffix = "Paragon" -- "Ostra Paragon"

-- The reward track, one entry per level from 2 (shown in the mastery panel and the level-up banner).
Mastery.Rewards = table.freeze({
	table.freeze({ Level = 2, Perk = "Signature", Name = "Signature Aspects", Description = "This champion's own Aspects can appear in offers." }),
	table.freeze({ Level = 3, Perk = "BronzeBorder", Name = "Bronze Badge", Description = "A bronze mastery border on this champion's portrait." }),
	table.freeze({ Level = 4, Perk = "Reroll", Name = "Fated Reroll", Description = "+1 Aspect reroll every run with this champion." }),
	table.freeze({ Level = 5, Perk = "ChosenStart", Name = "Chosen Start", Description = "Pick 1 of 3 Aspects as each run begins." }),
	table.freeze({ Level = 6, Perk = "StartingObols", Name = "Ferryman's Tip", Description = "Start every run with this champion with +30 obols." }),
	table.freeze({ Level = 7, Perk = "SilverBorder", Name = "Silver Badge", Description = "A silver mastery border on this champion's portrait." }),
	table.freeze({ Level = 8, Perk = "Tint", Name = "Divine Tint", Description = "Unlock colour tints for this champion's effects." }),
	table.freeze({ Level = 9, Perk = "BlessedStart", Name = "Blessed Start", Description = "Chosen Start Aspects are always Rare or better." }),
	table.freeze({ Level = 10, Perk = "Title", Name = "Paragon", Description = "A gold mastery title and portrait frame." }),
})

-- Portrait badge tiers by level (the badge colour; Gold also draws the gold frame).
Mastery.Tiers = table.freeze({
	table.freeze({ Name = "", MinLevel = 1, Color = Color3.fromRGB(110, 102, 150) }),
	table.freeze({ Name = "Bronze", MinLevel = 3, Color = Color3.fromRGB(214, 138, 72) }),
	table.freeze({ Name = "Silver", MinLevel = 7, Color = Color3.fromRGB(208, 218, 234) }),
	table.freeze({ Name = "Gold", MinLevel = 10, Color = Color3.fromRGB(255, 206, 74) }),
})
Mastery.GoldColor = Color3.fromRGB(255, 206, 74)

-- Effect tints unlocked at level 8. "Default" (or nil) = the champion's own colours.
Mastery.TintOrder = table.freeze({ "Default", "Solar", "Crimson", "Verdant", "Abyssal" })
Mastery.Tints = table.freeze({
	Default = table.freeze({ Name = "Default", Color = nil }),
	Solar = table.freeze({ Name = "Solar", Color = Color3.fromRGB(255, 196, 64) }),
	Crimson = table.freeze({ Name = "Crimson", Color = Color3.fromRGB(230, 50, 70) }),
	Verdant = table.freeze({ Name = "Verdant", Color = Color3.fromRGB(90, 220, 120) }),
	Abyssal = table.freeze({ Name = "Abyssal", Color = Color3.fromRGB(150, 90, 255) }),
})

-- Player attributes the server mirrors the local player's mastery into (replicated; the client reads them).
function Mastery.XpAttribute(championId: string): string
	return "MasteryXp_" .. championId
end
function Mastery.TintAttribute(championId: string): string
	return "MasteryTint_" .. championId
end

-- Level for a running XP total.
function Mastery.LevelFor(xp: number?): number
	local total = math.max(tonumber(xp) or 0, 0)
	local level = 1
	for i = 2, Mastery.MaxLevel do
		if total >= Mastery.Thresholds[i] then
			level = i
		else
			break
		end
	end
	return level
end

-- Total XP to reach `level`.
function Mastery.Threshold(level: number): number
	return Mastery.Thresholds[math.clamp(math.floor(level), 1, Mastery.MaxLevel)]
end

-- (level, xp into the level, xp the level needs; 0 at max level)
function Mastery.Progress(xp: number?): (number, number, number)
	local total = math.max(tonumber(xp) or 0, 0)
	local level = Mastery.LevelFor(total)
	if level >= Mastery.MaxLevel then
		return level, total - Mastery.Thresholds[Mastery.MaxLevel], 0
	end
	local from = Mastery.Thresholds[level]
	return level, total - from, Mastery.Thresholds[level + 1] - from
end

-- 0..1 fill of the current level's bar (1 at max).
function Mastery.Fraction(xp: number?): number
	local _, into, need = Mastery.Progress(xp)
	if need <= 0 then
		return 1
	end
	return math.clamp(into / need, 0, 1)
end

function Mastery.Unlocked(level: number?, perk: string): boolean
	local at = Mastery.Perks[perk]
	return at ~= nil and (tonumber(level) or 1) >= at
end

function Mastery.RewardAt(level: number): any
	for _, reward in Mastery.Rewards do
		if reward.Level == level then
			return reward
		end
	end
	return nil
end

-- Rewards unlocked going from level `from` to level `to` (exclusive of `from`).
function Mastery.RewardsBetween(from: number, to: number): { any }
	local out = {}
	for _, reward in Mastery.Rewards do
		if reward.Level > from and reward.Level <= to then
			table.insert(out, reward)
		end
	end
	return out
end

function Mastery.Tier(level: number?): any
	local lv = tonumber(level) or 1
	local tier = Mastery.Tiers[1]
	for _, t in Mastery.Tiers do
		if lv >= t.MinLevel then
			tier = t
		end
	end
	return tier
end

function Mastery.Title(championName: string): string
	return `{championName} {Mastery.TitleSuffix}`
end

function Mastery.TintColor(tintId: any): Color3?
	local tint = typeof(tintId) == "string" and Mastery.Tints[tintId]
	return if tint then tint.Color else nil
end

-- A run summary -> (total XP, lines { {Label, Xp} }). summary = { RoomsCleared, EliteKills?, BossKills?,
-- Victory?, Difficulty? }; `firstToday` adds the first-run-of-the-day bonus (the caller checks eligibility).
function Mastery.ComputeXp(summary: any, firstToday: boolean?): (number, { { Label: string, Xp: number } })
	local s = if type(summary) == "table" then summary else {}
	local x = Mastery.Xp
	local lines = {}
	local total = 0
	local function add(label: string, amount: number)
		amount = math.max(math.floor(amount + 0.5), 0)
		if amount > 0 then
			table.insert(lines, { Label = label, Xp = amount })
			total += amount
		end
	end
	local rooms = math.max(math.floor(tonumber(s.RoomsCleared) or 0), 0)
	add(`Rooms cleared x{rooms}`, rooms * x.PerRoom)
	local elites = math.clamp(math.floor(tonumber(s.EliteKills) or 0), 0, x.MaxElites)
	if elites > 0 then
		add(if elites > 1 then `Elites x{elites}` else "Elite", elites * x.PerElite)
	end
	local bosses = math.clamp(math.floor(tonumber(s.BossKills) or 0), 0, x.MaxBosses)
	if bosses > 0 then
		add(if bosses > 1 then `Bosses x{bosses}` else "Boss", bosses * x.PerBoss)
	end
	if s.Victory == true then
		add("Victory", x.Victory)
	end
	local bonus = if typeof(s.Difficulty) == "string" then x.Difficulty[s.Difficulty] or 0 else 0
	if bonus > 0 and total > 0 then
		add(`{s.Difficulty} difficulty`, total * bonus)
	end
	if firstToday and total > 0 then
		add("First run today", x.FirstRunOfDay)
	end
	return total, lines
end

return table.freeze(Mastery)
