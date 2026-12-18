-- The Halls of Erebus (roblox/ONLINE.md "Raids"): the raid's realm table, in the Realms.Realms.Necropolis shape
-- (Shared/Trials/Realms.lua). Not in Realms.Order: the Trials menu never offers it; Services/Online/RaidService starts
-- it through TrialService.StartOnlineRun (FinderService's raid groups) and scripts every fight (Online.Room), so the
-- wave fields below only matter as the fallback if RaidService is missing.
--
-- Layout: Shared/Trials/Dungeons/Erebus_Halls (hand-made, Greybox; RaidService re-skins it). Mob ids: MobDefs/Erebus.lua.

return {
	Id = "Erebus",
	Name = "Halls of Erebus",
	Rooms = { "Combat", "Elite", "Boss" },
	Layouts = { "Erebus_Halls" },
	FallbackLayout = "Erebus_Halls",
	Mobs = {
		raid_hollow_king = { Cost = 1, MinRoom = 1 },
		raid_umbral_shade = { Cost = 1, MinRoom = 1 },
		raid_erebic_ker = { Cost = 2, MinRoom = 1 },
		raid_night_lemure = { Cost = 4, MinRoom = 1 },
	},
	WaveBudget = { Base = 8, PerRoom = 1, PerExtraPlayer = 2 },
	Waves = { Early = 3, Late = 3, LateFrom = 2 },
	Elites = { "raid_night_lemure", "raid_erebic_ker" },
	Affixes = { "Shielded", "Hasted", "Vampiric", "Molten" },
	EliteFodderWaves = 2,
	Boss = "raid_erebus",
	BossAdds = { "raid_umbral_shade", "raid_umbral_shade" },
}
