-- Pantheon Online level curve (ONLINE.md "Level power curve"). Pure functions, shared by the server
-- (ProgressionService awards XP, WorldService scales mobs, GearStatService) and the client (XP bar, tooltips).
--
--   Leveling.MaxLevel = 80 (wave 5: the zone ladder runs 1-15 Outskirts ... 75-80 Pandemonium, ONLINE.md "Wave 5")
--   Leveling.XpToNext(level) -> number         floor(80 * level^1.65); 0 at MaxLevel (no more XP to earn)
--   Leveling.Power(level) -> number            1 + 0.07 * (level - 1): players' health and damage multiplier; mobs of
--                                              level L get HealthMult = DamageMult = Power(L) * Config.Online.MobPowerScale
--   Leveling.MobPower(level) -> number         Power(level) * Config.Online.MobPowerScale
--   Leveling.LevelStats(level) -> sheet        the level's part of the stat sheet: { MaxHealthPct, Damage } = Power - 1
--                                              (use either this additive form or multiply by Power, not both)
--   Leveling.LevelDiffScale(mobLevel, playerLevel) -> number
--                                              XP by "con" (wave 4, below): Grey 0, Green 0.5-0.75, Yellow 0.9-1.1,
--                                              Orange 1.2-1.3, Red 1.35-1.55, Skull 1.6
--   Leveling.Con(mobLevel, playerLevel) -> "Grey"|"Green"|"Yellow"|"Orange"|"Red"|"Skull"
--   Leveling.ConColor(con) -> Color3            Leveling.ConColors[con]
--   Leveling.DropsGear(mobLevel, playerLevel) -> boolean   false for Grey mobs (LootService skips the item rolls)
--   Leveling.MobHealthMult(level, mobId?) / Leveling.MobDamageMult(level, mobId?) -> number
--                                              world mob scaling (wave 4 formula below; WorldService camps and bosses)
--   Leveling.DefNormalize(mobId?) -> number     1 / the realm multiplier the mob's Trials def was authored at
--   Leveling.LevelDiffDamage(mobLevel, heroLevel) -> number    mob -> hero damage multiplier (Red and Skull mobs)
--   Leveling.GlanceChance(mobLevel, heroLevel) -> number       chance a hero's hit on a Red / Skull mob glances
--                                                               (x Leveling.GlanceMult damage)
--   Leveling.MobCost(mobId) -> number          Mobs.Defs[id].Cost, else the id's Cost in any Trials realm's encounter
--                                              table (Shared/Trials/Realms), else 1
--   Leveling.MobXp(cost, mobLevel, playerLevel, opts?) -> number
--                                              cost * 12 * Power(mobLevel) * (x4 Elite, x20 Boss, x0.25 Summoned)
--                                              * LevelDiffScale, rounded, at least 1 (0 for Grey mobs)
--
-- ONLINE.md's elite wording ("0.5 elite bonus x4 elite, x20 boss") is read as: elites give x4, bosses x20.
--
-- Wave 4: regions and scaling (ONLINE.md "Wave 4", stream C).
--
-- Mob scaling. A hero of level L hits for base x Power(L) x gear x ability rank, where gear (white -> mixed rares,
-- notes/online_items.md) and ranks (Codex.RankDamage, +7%/rank) together add roughly x1.1 at level 2 and x1.6 at
-- level 20. Mobs therefore grow a little faster than Power alone, or an even-level mob would die in ~1/3 fewer hits at
-- level 20 than at level 2:
--   HealthMult(L, mob) = Power(L) x MobPowerScale x (1 + 0.025 x (L - 1)) x DefNormalize(mob)
--   DamageMult(L, mob) = Power(L) x MobPowerScale x (1 + 0.015 x (L - 1)) x DefNormalize(mob)
-- (damage grows slower: gear adds less effective health than damage.) Worked check, white gear rank 1 at L2 vs
-- magic/rare gear rank 4 at L20: hits to kill an even-level mob 1.04 vs 1.01 x (mob base health / hero base hit);
-- hits for that mob to kill the hero 1.10 vs 1.15 x (hero base health / mob base hit).
-- DefNormalize undoes the realm multiplier a mob's Trials def was authored at (MobDefs/Yomi: x1.5, MobDefs/Asphodel:
-- x1.25), so a level-12 kappa and a level-12 sand wraith are the same fight; level alone sets difficulty in the
-- world. New worlds' mobs: add them to DEF_NORMALIZE when their defs carry a realm multiplier.
--
-- Con (d = mob level - hero level), XP scale, and danger:
--   Grey   d <= -5        XP x0, no gear drops (gold still drops)
--   Green  d = -4, -3     XP x0.5, x0.75
--   Yellow -2 <= d <= 2   XP x(1 + 0.05 d)
--   Orange d = 3, 4       XP x1.2, x1.3
--   Red    5 <= d <= 9    XP x(1.35 + 0.05 (d - 5)); the mob hits x(1 + 0.12 (d - 4)) harder and the hero's hits
--                         glance (x0.5 damage) with chance 0.08 x (d - 4)
--   Skull  d >= 10        XP x1.6; damage x(1 + 0.12 (d - 4)) up to x2.5, glance chance up to 0.5

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Leveling = {}

Leveling.MaxLevel = 80
Leveling.XpPerCost = 12
Leveling.EliteMult = 4
Leveling.BossMult = 20
-- Mobs a boss or summoner calls in mid-fight: a trickle of XP, so summon loops can't be farmed.
Leveling.SummonedMult = 0.25
-- Con thresholds (mob level - hero level) and XP scales; see the header.
Leveling.GreyAt = -5 -- d <= this: Grey
Leveling.RedAt = 5 -- d >= this: Red
Leveling.SkullAt = 10 -- d >= this: Skull
Leveling.ConXp = table.freeze({ Grey = 0, SkullXp = 1.6 })
-- Mob scaling growth beyond Power (gear + ability ranks catch-up)
Leveling.MobHealthGrowth = 0.025
Leveling.MobDamageGrowth = 0.015
-- Red / Skull danger
Leveling.DangerFrom = 4 -- levels above the hero before the extra damage / glancing starts
Leveling.DangerDamagePerLevel = 0.12
Leveling.DangerDamageMax = 2.5
Leveling.GlancePerLevel = 0.08
Leveling.GlanceMax = 0.5
Leveling.GlanceMult = 0.5

Leveling.ConColors = table.freeze({
	Grey = Color3.fromRGB(150, 150, 150),
	Green = Color3.fromRGB(96, 214, 96),
	Yellow = Color3.fromRGB(245, 216, 72),
	Orange = Color3.fromRGB(255, 148, 40),
	Red = Color3.fromRGB(240, 64, 52),
	Skull = Color3.fromRGB(196, 28, 28),
})

-- Trials defs authored above realm 1's numbers (Shared/Trials/MobDefs/<Realm>.lua headers): 1 / that multiplier.
local REALM3 = 1 / 1.5 -- MobDefs/Yomi: "~1.5x realm 1's health and damage"
local REALM2 = 1 / 1.25 -- MobDefs/Asphodel: "~1.25x realm 1's health and damage"
local DEF_NORMALIZE: { [string]: number } = {
	kappa = REALM3, tengu = REALM3, jorogumo = REALM3, jiangshi = REALM3, kamaitachi = REALM3, oni = REALM3,
	shuten_doji = REALM3,
	shade = REALM2, skeletal_hoplite = REALM2, erinyes = REALM2, keres = REALM2, cerberus_whelp = REALM2,
	lemure = REALM2, cerberus = REALM2,
	-- wave 4 worlds (Shared/Trials/MobDefs/Worlds.lua): variants keep their base's realm stats. Wave 5 moved
	-- bronze_hoplite, rimewolf and frost_troll onto Bestiary bodies and made harpy / draugr Bestiary mobs: those are
	-- authored at realm-1 numbers (MobDefs/Bestiary.lua), so they need no entry.
	storm_ker = REALM2, valkyrie = REALM2, hrimthurs = REALM3,
}
-- Damage only (balance pass 2026-12-18, ONLINE.md "Deeper combat"): the Myth bosses (Shared/Trials/MobDefs/Bosses) hit
-- for ~27-34% of a level's base hero health per Basic against ~13-21% for the other zone bosses; their health is in line.
local DEF_DAMAGE_NORMALIZE: { [string]: number } = {
	boss_zodd = 0.75, boss_moloch = 0.6, boss_lucifer = 0.6,
	-- the Sunken Warden (world boss, L10) and the sand wraiths it summons (they inherit its multiplier): a solo L12 in
	-- Rare gear took 274% of max health over a 70 s kill (bot pass 2026-12-19), ~2 potions too many for the first boss
	golem_warden = 0.75,
}

local function clampLevel(level: number): number
	if typeof(level) ~= "number" or level ~= level then
		return 1
	end
	return math.clamp(math.floor(level), 1, Leveling.MaxLevel)
end
Leveling.ClampLevel = clampLevel

function Leveling.XpToNext(level: number): number
	local l = clampLevel(level)
	if l >= Leveling.MaxLevel then
		return 0
	end
	return math.floor(80 * l ^ 1.65)
end

function Leveling.Power(level: number): number
	return 1 + 0.07 * (clampLevel(level) - 1)
end

function Leveling.MobPower(level: number): number
	local ok, Config = pcall(require, ReplicatedStorage.Shared.Config)
	local online = ok and (Config :: any).Online
	local scale = if online and typeof(online.MobPowerScale) == "number" then online.MobPowerScale else 1
	return Leveling.Power(level) * scale
end

function Leveling.LevelStats(level: number): { [string]: number }
	local bonus = Leveling.Power(level) - 1
	return { MaxHealthPct = bonus, Damage = bonus }
end

function Leveling.Con(mobLevel: number, playerLevel: number): string
	local d = clampLevel(mobLevel) - clampLevel(playerLevel)
	if d <= Leveling.GreyAt then
		return "Grey"
	elseif d <= -3 then
		return "Green"
	elseif d <= 2 then
		return "Yellow"
	elseif d < Leveling.RedAt then
		return "Orange"
	elseif d < Leveling.SkullAt then
		return "Red"
	end
	return "Skull"
end

function Leveling.ConColor(con: string?): Color3
	return Leveling.ConColors[con or "Yellow"] or Leveling.ConColors.Yellow
end

function Leveling.LevelDiffScale(mobLevel: number, playerLevel: number): number
	local d = clampLevel(mobLevel) - clampLevel(playerLevel)
	local con = Leveling.Con(mobLevel, playerLevel)
	if con == "Grey" then
		return Leveling.ConXp.Grey
	elseif con == "Green" then
		return if d == -3 then 0.75 else 0.5
	elseif con == "Yellow" then
		return 1 + 0.05 * d
	elseif con == "Orange" then
		return if d == 3 then 1.2 else 1.3
	elseif con == "Red" then
		return 1.35 + 0.05 * (d - Leveling.RedAt)
	end
	return Leveling.ConXp.SkullXp
end

function Leveling.DropsGear(mobLevel: number, playerLevel: number): boolean
	return Leveling.Con(mobLevel, playerLevel) ~= "Grey"
end

function Leveling.DefNormalize(mobId: string?): number
	return (mobId and DEF_NORMALIZE[mobId]) or 1
end

local function mobScale(): number
	local ok, Config = pcall(require, ReplicatedStorage.Shared.Config)
	local online = ok and (Config :: any).Online
	return if online and typeof(online.MobPowerScale) == "number" then online.MobPowerScale else 1
end

function Leveling.MobHealthMult(level: number, mobId: string?): number
	local l = clampLevel(level)
	return Leveling.Power(l) * mobScale() * (1 + Leveling.MobHealthGrowth * (l - 1)) * Leveling.DefNormalize(mobId)
end

function Leveling.MobDamageMult(level: number, mobId: string?): number
	local l = clampLevel(level)
	return Leveling.Power(l) * mobScale() * (1 + Leveling.MobDamageGrowth * (l - 1)) * Leveling.DefNormalize(mobId)
		* ((mobId and DEF_DAMAGE_NORMALIZE[mobId]) or 1)
end

function Leveling.LevelDiffDamage(mobLevel: number, heroLevel: number): number
	local over = clampLevel(mobLevel) - clampLevel(heroLevel) - Leveling.DangerFrom
	if over <= 0 then
		return 1
	end
	return math.min(1 + Leveling.DangerDamagePerLevel * over, Leveling.DangerDamageMax)
end

function Leveling.GlanceChance(mobLevel: number, heroLevel: number): number
	local over = clampLevel(mobLevel) - clampLevel(heroLevel) - Leveling.DangerFrom
	if over <= 0 then
		return 0
	end
	return math.min(Leveling.GlancePerLevel * over, Leveling.GlanceMax)
end

local costCache: { [string]: number } = {}

function Leveling.MobCost(mobId: string?): number
	if typeof(mobId) ~= "string" then
		return 1
	end
	local cached = costCache[mobId]
	if cached then
		return cached
	end
	local cost: number? = nil
	pcall(function()
		local Mobs = require(ReplicatedStorage.Shared.Trials.Mobs) :: any
		local def = Mobs.Get(mobId)
		if def and typeof(def.Cost) == "number" then
			cost = def.Cost
		end
	end)
	if not cost then
		pcall(function()
			local Realms = require(ReplicatedStorage.Shared.Trials.Realms) :: any
			for _, realm in Realms.Realms do
				local entry = type(realm.Mobs) == "table" and realm.Mobs[mobId]
				if entry and typeof(entry.Cost) == "number" then
					cost = math.max(cost or 0, entry.Cost)
				end
			end
		end)
	end
	local result = if cost and cost > 0 then cost else 1
	costCache[mobId] = result
	return result
end

export type MobXpOpts = { Elite: boolean?, Boss: boolean?, Summoned: boolean? }

function Leveling.MobXp(cost: number, mobLevel: number, playerLevel: number, opts: MobXpOpts?): number
	local base = (if typeof(cost) == "number" and cost > 0 then cost else 1) * Leveling.XpPerCost * Leveling.Power(mobLevel)
	if opts then
		if opts.Boss then
			base *= Leveling.BossMult
		elseif opts.Elite then
			base *= Leveling.EliteMult
		end
		if opts.Summoned then
			base *= Leveling.SummonedMult
		end
	end
	local scale = Leveling.LevelDiffScale(mobLevel, playerLevel)
	if scale <= 0 then
		return 0 -- Grey: no XP
	end
	return math.max(math.floor(base * scale + 0.5), 1)
end

return table.freeze(Leveling)
