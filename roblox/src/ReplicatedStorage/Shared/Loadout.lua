--!strict
-- Ability loadouts (ONLINE.md "Overhaul: the Godforged"): which ability a combatant has in each slot.
--
-- A combatant's ability in a slot is its model attribute "Ability_<Slot>" (an AbilityDefinitions id, set by the
-- server's LoadoutService for a Pantheon Online hero) when that names a real ability, otherwise its champion's kit
-- (ChampionDefinitions[ChampionId].Abilities[slot]) exactly as before. So arena, VS AI, practice, Trials and bots,
-- which never set the attributes, behave unchanged. An attribute set to "" means the slot is locked or empty: nil. Every engine and UI read of "the ability in slot X" goes
-- through Loadout.AbilityId / Loadout.Definition (server and client), never champion.Abilities directly.
--
--   Loadout.Slots                                 { "Primary", "Secondary", "Q", "E", "R", "Space" }
--   Loadout.Attribute(slot) -> string             "Ability_<slot>"
--   Loadout.AbilityId(model, slot, championId?) -> string?
--   Loadout.Definition(model, slot, championId?) -> definition?
--   Loadout.All(model, championId?) -> { [slot]: abilityId }
--   Loadout.SlotOf(model, abilityId, championId?) -> slot?   the slot holding that ability, if any
--   Loadout.HasCustom(model) -> boolean            true when any Ability_<slot> attribute is set
-- championId overrides the model's "ChampionId" attribute (callers that know the combatant record pass it).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions")) :: any
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions")) :: any

local Loadout = {}

Loadout.Slots = table.freeze({ "Primary", "Secondary", "Q", "E", "R", "Space" })

local ATTRIBUTES: { [string]: string } = {}
for _, slot in Loadout.Slots do
	ATTRIBUTES[slot] = "Ability_" .. slot
end

function Loadout.Attribute(slot: string): string
	return ATTRIBUTES[slot] or ("Ability_" .. slot)
end

local function championOf(model: Instance?, championId: string?): any
	local id = championId
	if id == nil and model then
		local attr = model:GetAttribute("ChampionId")
		id = if typeof(attr) == "string" then attr else nil
	end
	return if id then ChampionDefinitions[id] else nil
end

function Loadout.AbilityId(model: Instance?, slot: string, championId: string?): string?
	if model then
		local custom = model:GetAttribute(Loadout.Attribute(slot))
		if custom == "" then
			return nil -- a hero's locked or empty slot (LoadoutService sets ""): no ability, never the kit's
		end
		if typeof(custom) == "string" and AbilityDefinitions[custom] then
			return custom
		end
	end
	local champion = championOf(model, championId)
	local id = champion and champion.Abilities and champion.Abilities[slot]
	return if typeof(id) == "string" then id else nil
end

function Loadout.Definition(model: Instance?, slot: string, championId: string?): any
	local id = Loadout.AbilityId(model, slot, championId)
	return if id then AbilityDefinitions[id] else nil
end

function Loadout.All(model: Instance?, championId: string?): { [string]: string }
	local out = {}
	for _, slot in Loadout.Slots do
		local id = Loadout.AbilityId(model, slot, championId)
		if id then
			out[slot] = id
		end
	end
	return out
end

function Loadout.SlotOf(model: Instance?, abilityId: string, championId: string?): string?
	for _, slot in Loadout.Slots do
		if Loadout.AbilityId(model, slot, championId) == abilityId then
			return slot
		end
	end
	return nil
end

function Loadout.HasCustom(model: Instance?): boolean
	if not model then
		return false
	end
	for _, slot in Loadout.Slots do
		local custom = model:GetAttribute(ATTRIBUTES[slot])
		if typeof(custom) == "string" and custom ~= "" then
			return true
		end
	end
	return false
end

return Loadout
