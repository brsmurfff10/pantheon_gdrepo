-- Trials realms: dungeon layouts and encounter tables (roblox/TRIALS.md "Run structure" and "Wave 3").
-- A run on a realm is one connected dungeon: TrialService picks one of the realm's Layouts (modules in
-- Shared/Trials/Dungeons, the Layout format in TRIALS.md), DungeonBuilder builds it, and the chambers fill from the
-- encounter tables below. Layouts missing from Dungeons are skipped; with none present, FallbackLayout (the
-- hand-made Test_Mini) is used so the flow stays playable before the art lands.

local Realms = {}

-- Realm 1: the Sunscorched Necropolis.
Realms.Realms = {
	Necropolis = {
		Id = "Necropolis",
		Name = "Sunscorched Necropolis",
		VictoryLine = "The warden has fallen", -- run end screen
		DefeatLine = "The Necropolis claims another party",
		-- Nominal room sequence (clients' fallback for the room pips; a run's real sequence is its layout's path).
		Rooms = { "Combat", "Combat", "Choice", "Combat", "Elite", "Combat", "Choice", "Boss" },
		-- Dungeon layouts (Shared/Trials/Dungeons/<id>); a run picks one of those present at random.
		Layouts = { "Necropolis_A", "Necropolis_B", "Necropolis_C" },
		FallbackLayout = "Test_Mini",
		-- Mobs: Cost (wave budget), MinRoom (first room index it can appear in).
		Mobs = {
			sand_wraith = { Cost = 1, MinRoom = 1 },
			anubite_jackal = { Cost = 1, MinRoom = 1 },
			mummified_priest = { Cost = 2, MinRoom = 1 },
			serpopard = { Cost = 2, MinRoom = 2 },
			ammit_hound = { Cost = 2, MinRoom = 2 },
			golem = { Cost = 4, MinRoom = 4 },
		},
		-- A wave's budget: Base + PerRoom * roomIndex + PerExtraPlayer * (party size - 1).
		WaveBudget = { Base = 5, PerRoom = 0.8, PerExtraPlayer = 2 }, -- Base was 4 (balance pass 2026-11-25)
		Waves = { Early = 2, Late = 3, LateFrom = 4 }, -- waves per combat room (Late from room LateFrom on)
		Elites = { "golem", "ammit_hound", "serpopard", "anubite_jackal" },
		Affixes = { "Shielded", "Hasted", "Vampiric", "Molten" },
		EliteFodderWaves = 2,
		Boss = "golem_warden",
		BossAdds = { "sand_wraith", "sand_wraith", "anubite_jackal", "anubite_jackal" },
	},
}

-- Later realms: Shared/Trials/MobDefs/<Realm>_realm.lua, each returning one realm table shaped like Necropolis above.
do
	local folder = script.Parent:FindFirstChild("MobDefs")
	for _, module in (if folder then folder:GetChildren() else {}) do
		if module:IsA("ModuleScript") and string.match(module.Name, "_realm$") then
			local ok, realm = pcall(require, module)
			if ok and type(realm) == "table" and type(realm.Id) == "string" then
				if Realms.Realms[realm.Id] == nil then
					Realms.Realms[realm.Id] = realm
				end
			else
				warn(`[Realms] MobDefs.{module.Name} failed to load: {realm}`)
			end
		end
	end
end

Realms.DefaultRealm = "Necropolis"

-- Realm progression: each realm unlocks once the one before it in Order has been cleared (beaten its boss) once.
-- Realms missing from Realms.Realms (art not landed yet) are skipped.
Realms.Order = { "Necropolis", "Asphodel", "Yomi" }

-- The realms that exist, in progression order.
function Realms.Available(): { string }
	local list = {}
	for _, id in Realms.Order do
		if Realms.Realms[id] then
			table.insert(list, id)
		end
	end
	return list
end

-- Whether `realmId` is open to a player whose clears are `clears` ({ [realmId] = times cleared }).
function Realms.IsUnlocked(clears: any, realmId: string): boolean
	if not Realms.Realms[realmId] then
		return false
	end
	local previous: string? = nil
	for _, id in Realms.Available() do
		if id == realmId then
			return previous == nil or (type(clears) == "table" and (tonumber(clears[previous]) or 0) >= 1)
		end
		previous = id
	end
	return false
end

-- Door reward kinds (shown on the door; the next room's reward).
Realms.RewardKinds = { "Boon", "Obols", "Heal" }
Realms.RewardWeights = { Boon = 50, Obols = 30, Heal = 20 }

return Realms
