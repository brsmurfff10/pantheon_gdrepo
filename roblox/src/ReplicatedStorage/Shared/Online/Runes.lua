-- Runes (ONLINE.md "Overhaul: the Godforged" / "Ability customization"): stackable drops socketed into an equipped
-- ability (1 socket, 2 from rank 5; Codex.SocketCount). Shared data + helpers; the effects run on the server
-- (LoadoutService), keyed by the AbilityId the socket belongs to.
--
-- Rune = {
--   Id, Name, Description, Rarity ("Common" | "Rare" | "Epic"), Icon (icon key: "rune_<id lowercase>"; Icons.Get("Rune",
--   Id) for the painted one), Kind ("Generic" | "Signature"), Ability? (Signature: the only ability it fits),
--   Boon? (Signature: the Trials ability boon it grants), Effect (spec below)
-- }
-- Effect spec (every number applies only to hits / casts of the ability the rune is socketed in):
--   Damage = f                 +f of its damage (with VsBelow = h: only on targets under h health; VsFull = true:
--                              only on targets at full health)
--   Cooldown = f               -f of its cooldown
--   Leech = f                  heal f of the damage it deals
--   OnHit = "Burn"             burn Fraction x the hit per second for Ticks s
--   OnHit = "Chill"            slow by Slow for Duration s
--   OnHit = "Chain"            lightning hops to Bounces more enemies within Range for Fraction x the hit (one chain
--                              per Cooldown s)
--   OnHit = "Shield"           shield yourself for Fraction x the hit (at most Cap per Cooldown s), Duration s
--   OnHit = "Sunder"           the target takes Amp more damage from heroes for Duration s
--   OnCast = "Refund"          Chance to refund its cooldown as it fires
--   OnCast = "Haste"           move Multiplier x faster for Duration s after using it
--   Boon = id, BoonRarity      (Signature) grants that Trials ability boon at BoonRarity through BoonService's
--                              loadout layer while the ability is equipped
--
-- API:
--   Runes.Rarities, Runes.RarityColors
--   Runes.Get(id) -> Rune?        Runes.All() -> { Rune }       Runes.Generic() -> { Rune }
--   Runes.ForAbility(abilityId) -> { Rune }   every rune that can go into that ability (generic + its signatures)
--   Runes.CanSocket(runeId, abilityId) -> (ok, reason?)   reasons "Unknown", "UnknownAbility", "WrongAbility"
--   Runes.Describe(id) -> string

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions")) :: any

local Runes = {}

Runes.Rarities = table.freeze({ "Common", "Rare", "Epic" })
Runes.RarityColors = table.freeze({
	Common = Color3.fromRGB(200, 200, 210),
	Rare = Color3.fromRGB(80, 160, 255),
	Epic = Color3.fromRGB(190, 90, 255),
})

local GENERIC = {
	{ Id = "Fury", Name = "Rune of Fury", Rarity = "Common",
		Description = "This ability deals 20% more damage.",
		Effect = { Damage = 0.2 } },
	{ Id = "Swiftness", Name = "Rune of Swiftness", Rarity = "Common",
		Description = "This ability's cooldown is 15% shorter.",
		Effect = { Cooldown = 0.15 } },
	{ Id = "Leech", Name = "Rune of the Leech", Rarity = "Rare",
		Description = "Heal for 8% of the damage this ability deals.",
		Effect = { Leech = 0.08 } },
	{ Id = "Ember", Name = "Ember Rune", Rarity = "Rare",
		Description = "This ability's hits set enemies burning for 15% of the hit each second for 3s.",
		Effect = { OnHit = "Burn", Fraction = 0.15, Ticks = 3 } },
	{ Id = "Frost", Name = "Frost Rune", Rarity = "Rare",
		Description = "This ability's hits Chill enemies: 30% slower for 1.5s.",
		Effect = { OnHit = "Chill", Slow = 0.3, Duration = 1.5 } },
	{ Id = "Storm", Name = "Storm Rune", Rarity = "Rare",
		Description = "This ability's hits arc lightning to 2 more enemies within 12 studs for 35% of the hit.",
		Effect = { OnHit = "Chain", Fraction = 0.35, Bounces = 2, Range = 12, Cooldown = 0.5 } },
	{ Id = "Echo", Name = "Echo Rune", Rarity = "Epic",
		Description = "Using this ability has a 15% chance to refund its cooldown.",
		Effect = { OnCast = "Refund", Chance = 0.15 } },
	-- designed for the Godforged
	{ Id = "Aegis", Name = "Aegis Rune", Rarity = "Rare",
		Description = "This ability's hits shield you for 12% of the damage (up to 25 a second) for 3s.",
		Effect = { OnHit = "Shield", Fraction = 0.12, Cap = 25, Cooldown = 1, Duration = 3 } },
	{ Id = "Nemesis", Name = "Nemesis Rune", Rarity = "Rare",
		Description = "This ability deals 35% more damage to enemies below 35% health.",
		Effect = { Damage = 0.35, VsBelow = 0.35 } },
	{ Id = "Overture", Name = "Overture Rune", Rarity = "Common",
		Description = "This ability deals 40% more damage to enemies at full health.",
		Effect = { Damage = 0.4, VsFull = true } },
	{ Id = "Sunder", Name = "Sundering Rune", Rarity = "Epic",
		Description = "Enemies hit by this ability take 8% more damage from heroes for 3s.",
		Effect = { OnHit = "Sunder", Amp = 0.08, Duration = 3 } },
	{ Id = "Quickening", Name = "Rune of Quickening", Rarity = "Common",
		Description = "After using this ability you move 15% faster for 2s.",
		Effect = { OnCast = "Haste", Multiplier = 1.15, Duration = 2 } },
}

local list: { any } = {}
local byId: { [string]: any } = {}

local function freezeDeep(t: any)
	if type(t) == "table" and not table.isfrozen(t) then
		for _, v in t do
			freezeDeep(v)
		end
		table.freeze(t)
	end
end

for _, rune in GENERIC do
	rune.Kind = "Generic"
	rune.Icon = "rune_" .. string.lower(rune.Id)
	freezeDeep(rune)
	table.insert(list, rune)
	byId[rune.Id] = rune
end

-- Signature runes: one per champion "Ability" boon (Shared/Trials/Boons), tied to the boon's ability. Granted at
-- Rare (a Trials Rare boon's number). Boons is optional (a missing / failing module just means no signature runes).
local okBoons, Boons = pcall(function()
	return require(Shared:WaitForChild("Trials"):WaitForChild("Boons")) :: any
end)
if okBoons and type(Boons) == "table" and type(Boons.List) == "table" then
	for _, boon in Boons.List do
		local effect = boon.Effect
		if boon.Kind == "Ability" and type(effect) == "table" and AbilityDefinitions[effect.Ability] and not byId[boon.Id] then
			local abilityName = AbilityDefinitions[effect.Ability].DisplayName or effect.Ability
			local description = if type(Boons.Describe) == "function" then Boons.Describe(boon.Id, "Rare") else boon.Description
			local rune = {
				Id = boon.Id,
				Name = `{boon.Name} Rune`,
				Description = description,
				Rarity = "Epic",
				Icon = "rune_" .. string.lower(boon.Id),
				Kind = "Signature",
				Ability = effect.Ability,
				AbilityName = abilityName,
				Champion = boon.Champion,
				God = boon.God,
				Boon = boon.Id,
				Effect = { Boon = boon.Id, BoonRarity = "Rare" },
			}
			freezeDeep(rune)
			table.insert(list, rune)
			byId[rune.Id] = rune
		end
	end
end

function Runes.Get(id: any): any
	return if type(id) == "string" then byId[id] else nil
end

function Runes.All(): { any }
	return table.clone(list)
end

function Runes.Generic(): { any }
	local out = {}
	for _, rune in list do
		if rune.Kind == "Generic" then
			table.insert(out, rune)
		end
	end
	return out
end

function Runes.ForAbility(abilityId: any): { any }
	local out = {}
	if type(abilityId) ~= "string" or not AbilityDefinitions[abilityId] then
		return out
	end
	for _, rune in list do
		if rune.Kind == "Generic" or rune.Ability == abilityId then
			table.insert(out, rune)
		end
	end
	return out
end

function Runes.CanSocket(runeId: any, abilityId: any): (boolean, string?)
	local rune = Runes.Get(runeId)
	if not rune then
		return false, "Unknown"
	end
	if type(abilityId) ~= "string" or not AbilityDefinitions[abilityId] then
		return false, "UnknownAbility"
	end
	if rune.Kind == "Signature" and rune.Ability ~= abilityId then
		return false, "WrongAbility"
	end
	return true, nil
end

function Runes.Describe(id: any): string
	local rune = Runes.Get(id)
	return if rune then rune.Description else ""
end

return table.freeze(Runes)
