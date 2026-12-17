-- Pantheon Online stat sheets (roblox/ONLINE.md "Stat sheet"): pure helpers that turn items into the stat table
-- gear, levels and talents add up to. Shared: GearStatService builds and applies the sheet on the server; the
-- character sheet and tooltips (compare deltas) use the same functions on the client.
--
-- A sheet is { [key] = number }. Percentages are fractions (0.1 = 10%). Keys: MaxHealth, MaxHealthPct, Damage,
-- DamageVsElites, DamageVsBosses, CritChance, CritDamage, CooldownReduction, MoveSpeed, Armor, Lifesteal, Healing,
-- GoldFind, MagicFind, and boon grants "Proc:<boonId>" (affixes) / "Boon:<boonId>" (legendary powers) whose value is
-- the boon's rarity index (1 Common, 2 Rare, 3 Epic; Sum keeps the best, it never adds them).
--
--   StatSheet.FromItem(item, championId?) -> sheet   implicit + affixes + legendary power. With championId, a power
--                                                    restricted to another champion is left out.
--   StatSheet.Sum(sheets) -> sheet                   adds numbers; boon grants keep the highest rarity
--   StatSheet.Finalize(sheet) -> sheet               a copy with the base values (Base: Config.Online CritBase 0.05,
--                                                    CritDamageBase 0.5)
--                                                    added and the caps applied (Clamp; Caps: CooldownCap 0.4,
--                                                    MoveSpeedCap 0.3, CritChance 0.75, Lifesteal 0.25)
--   StatSheet.Clamp(sheet) -> sheet                  a copy with every capped key clamped (Caps)
--   StatSheet.Boons(sheet) -> { [boonId] = rarity }  the boon grants, as BoonService.SetGear wants them
--   StatSheet.Describe(key, value) -> string         "+12% Damage", "+40 Max Health", "Sunfire (Rare): Hits have..."
--   StatSheet.Power(level) -> number                 Leveling.Power when Shared/Online/Leveling loads, else
--                                                    1 + 0.07 * (level - 1)
--   StatSheet.Order / Labels / Percent / PowerScaled / Base / Caps
--
-- Flat keys (PowerScaled: Armor, MaxHealth) are rolled already multiplied by Power(item level) (ItemGen); legendary
-- power Stats of those keys are scaled the same way here, from the item's level.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Boons = require(script.Parent.Parent.Trials.Boons)
local Affixes = require(script.Parent.Affixes)
local Legendaries = require(script.Parent.Legendaries)

local StatSheet = {}

StatSheet.Order = table.freeze({
	"Damage", "CritChance", "CritDamage", "DamageVsElites", "DamageVsBosses", "CooldownReduction",
	"MaxHealth", "MaxHealthPct", "Armor", "Lifesteal", "Healing", "MoveSpeed", "GoldFind", "MagicFind",
})

StatSheet.Labels = table.freeze({
	MaxHealth = "Max Health",
	MaxHealthPct = "Max Health",
	Damage = "Damage",
	DamageVsElites = "Damage vs Elites",
	DamageVsBosses = "Damage vs Bosses",
	CritChance = "Critical Chance",
	CritDamage = "Critical Damage",
	CooldownReduction = "Cooldown Reduction",
	MoveSpeed = "Move Speed",
	Armor = "Armour",
	Lifesteal = "Lifesteal",
	Healing = "Healing Done and Received",
	GoldFind = "Gold Find",
	MagicFind = "Magic Find",
})

StatSheet.Percent = table.freeze({
	MaxHealthPct = true, Damage = true, DamageVsElites = true, DamageVsBosses = true, CritChance = true,
	CritDamage = true, CooldownReduction = true, MoveSpeed = true, Lifesteal = true, Healing = true,
	GoldFind = true, MagicFind = true,
})

StatSheet.PowerScaled = table.freeze({ Armor = true, MaxHealth = true })

local function onlineConfig(): { [string]: any }
	local ok, config = pcall(function()
		return (require(ReplicatedStorage.Shared.Config) :: any).Online
	end)
	return if ok and type(config) == "table" then config else {}
end
local online = onlineConfig()

local function num(value: any, fallback: number): number
	return if type(value) == "number" then value else fallback
end

-- Base values every sheet starts from (Config.Online.CritBase / CritDamageBase).
StatSheet.Base = table.freeze({
	CritChance = num(online.CritBase, 0.05),
	CritDamage = num(online.CritDamageBase, 0.5),
})

-- Caps (Config.Online.CooldownCap / MoveSpeedCap, and Config.Online.Caps = { [key] = cap } for any other key).
local function caps(): { [string]: number }
	local out = {
		CooldownReduction = num(online.CooldownCap, 0.4),
		MoveSpeed = num(online.MoveSpeedCap, 0.3),
		CritChance = 0.75,
		Lifesteal = 0.25,
	}
	if type(online.Caps) == "table" then
		for key, value in online.Caps do
			if type(value) == "number" then
				out[key] = value
			end
		end
	end
	return table.freeze(out)
end
StatSheet.Caps = caps()

local levelingModule: any = nil
function StatSheet.Power(level: number?): number
	if levelingModule == nil then
		local module = script.Parent:FindFirstChild("Leveling")
		local ok, loaded = false, nil
		if module then
			ok, loaded = pcall(require, module)
		end
		levelingModule = if ok and type(loaded) == "table" and type(loaded.Power) == "function" then loaded else false
	end
	local l = math.max(tonumber(level) or 1, 1)
	if levelingModule then
		local ok, value = pcall(levelingModule.Power, l)
		if ok and type(value) == "number" then
			return value
		end
	end
	return 1 + 0.07 * (l - 1)
end

local function isGrant(key: string): boolean
	local prefix = string.sub(key, 1, 5)
	return prefix == "Proc:" or prefix == "Boon:"
end

local function add(sheet: { [string]: number }, key: string, value: number)
	if type(value) ~= "number" or value ~= value then
		return
	end
	if isGrant(key) then
		sheet[key] = math.max(sheet[key] or 0, value)
	else
		sheet[key] = (sheet[key] or 0) + value
	end
end

function StatSheet.FromItem(item: any, championId: string?): { [string]: number }
	local sheet = {}
	if type(item) ~= "table" then
		return sheet
	end
	local implicit = item.Implicit
	if type(implicit) == "table" and type(implicit.Id) == "string" then
		add(sheet, implicit.Id, implicit.Value)
	end
	for _, affix in item.Affixes or {} do
		local def = Affixes.Get(affix.Id)
		local key = if def then def.Stat else affix.Id
		if type(key) == "string" then
			add(sheet, key, affix.Value)
		end
	end
	local legendary = Legendaries.Get(item.Legendary)
	if legendary and Legendaries.CanUse(legendary.Id, championId) then
		local power = StatSheet.Power(item.ItemLevel)
		for key, value in legendary.Power.Stats do
			add(sheet, key, if StatSheet.PowerScaled[key] then math.round(value * power) else value)
		end
		for boonId, rarity in legendary.Power.Boons do
			add(sheet, "Boon:" .. boonId, table.find(Boons.Rarities, rarity) or 1)
		end
	end
	return sheet
end

function StatSheet.Sum(sheets: { { [string]: number } }): { [string]: number }
	local out = {}
	for _, sheet in sheets do
		for key, value in sheet do
			add(out, key, value)
		end
	end
	return out
end

function StatSheet.Clamp(sheet: { [string]: number }): { [string]: number }
	local out = table.clone(sheet)
	for key, cap in StatSheet.Caps do
		if out[key] then
			out[key] = math.min(out[key], cap)
		end
	end
	for key, value in out do
		-- nothing goes negative (a future negative affix can't make damage taken grow or cooldowns lengthen)
		if not isGrant(key) and value < 0 and key ~= "Damage" then
			out[key] = 0
		end
	end
	return out
end

function StatSheet.Finalize(sheet: { [string]: number }): { [string]: number }
	local out = table.clone(sheet)
	for key, value in StatSheet.Base do
		out[key] = (out[key] or 0) + value
	end
	return StatSheet.Clamp(out)
end

-- The boon grants of a sheet: { [boonId] = "Common" | "Rare" | "Epic" } (highest of Proc: and Boon: for one id).
function StatSheet.Boons(sheet: { [string]: number }): { [string]: string }
	local best: { [string]: number } = {}
	for key, value in sheet do
		if isGrant(key) then
			local boonId = string.sub(key, 6)
			if Boons.Get(boonId) then
				best[boonId] = math.max(best[boonId] or 0, value)
			end
		end
	end
	local out = {}
	for boonId, index in best do
		out[boonId] = Boons.Rarities[math.clamp(math.round(index), 1, #Boons.Rarities)]
	end
	return out
end

local function number(value: number): string
	local rounded = math.round(value * 10) / 10
	if rounded == math.floor(rounded) then
		return tostring(math.floor(rounded))
	end
	return tostring(rounded)
end

function StatSheet.Describe(key: string, value: number): string
	if isGrant(key) then
		local boonId = string.sub(key, 6)
		local boon = Boons.Get(boonId)
		if not boon then
			return boonId
		end
		local rarity = Boons.Rarities[math.clamp(math.round(value), 1, #Boons.Rarities)]
		return `{boon.Name} ({rarity}): {Boons.Describe(boonId, rarity)}`
	end
	local label = StatSheet.Labels[key] or key
	local sign = if value < 0 then "-" else "+"
	if StatSheet.Percent[key] then
		return `{sign}{number(math.abs(value) * 100)}% {label}`
	end
	return `{sign}{number(math.abs(value))} {label}`
end

return StatSheet
