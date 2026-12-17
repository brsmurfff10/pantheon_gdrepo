-- Pantheon Online: where the Myth ARPG bosses live (roblox/ONLINE.md "Wave 5: One World, One Style", boss stream).
-- Every id is a Shared/Trials/Mobs def (Shared/Trials/MobDefs/Bosses.lua, `boss_<mythId>`), drawn by MobBody from
-- StarterPlayerScripts/MobKits/<id>.lua (packs vfx/Roblox/TrialsBosses<N>.glb).
--
-- Entry: { Zone, Kind, Level, Name, Title, Spot? }
--   Kind  "ZoneBoss"  the zone's own boss (the Zones builder spawns it from the zone module / map)
--         "WorldBoss" a scheduled open-world event (Shared/Online/WorldEvents.lua BossEvents, WorldEventService)
--         "Raid"      a harder scheduled world event, tuned for a full party (more health per hero, longer timer)
--   Level the boss's level (Leveling.MobPower scales it); Spot? a zone-local Vector3 (x, 0, z) for the event centre
--   (picked clear of the zone's towns, camps and zone-boss arena; Gehenna / Pandemonium's are placeholders until their
--   maps exist: the Zones builder may move them).

local BossRoster = {}

local function v(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end

local function entry(zone: string, kind: string, level: number, name: string, title: string, spot: Vector3?)
	return table.freeze({ Zone = zone, Kind = kind, Level = level, Name = name, Title = title, Spot = spot })
end

BossRoster.Bosses = table.freeze({
	-- The Sunscorched Outskirts (1-15)
	boss_plutus = entry("Outskirts", "WorldBoss", 15, "Plutus", "Lord of Wealth", v(1250, 180)),
	-- The Lantern Road (15-25)
	boss_atlach_nacha = entry("Yomi", "WorldBoss", 25, "Atlach-Nacha", "", v(-100, -20)),
	-- The Fields of Asphodel (25-35)
	boss_theokoles = entry("Asphodel", "WorldBoss", 33, "Theokoles", "the Unconquered Giant", v(340, 0)),
	boss_pluto = entry("Asphodel", "WorldBoss", 35, "Pluto", "Lord of the Underworld", v(-40, 40)),
	-- The Shattered Heights (35-45)
	boss_king_midas = entry("Olympus", "WorldBoss", 42, "King Midas", "the Gilded King", v(-80, 260)),
	boss_icarus = entry("Olympus", "WorldBoss", 45, "Icarus", "Son of Daedalos", v(160, -80)),
	-- The Drowned Glacier (45-55)
	boss_wendigo = entry("Frostveil", "WorldBoss", 55, "Wendigo", "the Starving Frost", v(-100, -20)),
	-- The Sunken Labyrinth (55-65)
	boss_zodd = entry("Labyrinth", "ZoneBoss", 65, "Zodd", "the Immortal"),
	boss_aphrodite = entry("Labyrinth", "WorldBoss", 60, "Aphrodite", "Lady of Beauty", v(-45, 10)), -- the Heart of the Maze (Zones/Labyrinth BossArenas)
	boss_naamah = entry("Labyrinth", "WorldBoss", 63, "Naamah", "Mother of All Demons", v(45, 10)),
	-- The Burning Marches (65-75)
	boss_moloch = entry("Gehenna", "ZoneBoss", 75, "Moloch", "the Infernal Furnace"),
	boss_andras = entry("Gehenna", "WorldBoss", 66, "Andras", "Infernal Executioner", v(-70, -50)),
	boss_orias = entry("Gehenna", "WorldBoss", 67, "Orias", "Hell's Electorate", v(70, -50)),
	boss_vassago = entry("Gehenna", "WorldBoss", 68, "Vassago", "Lesser Key of Solomon", v(-70, 50)),
	boss_titivilus = entry("Gehenna", "WorldBoss", 69, "Titivillus", "Infernal Scribe", v(70, 50)),
	boss_belphegor = entry("Gehenna", "WorldBoss", 70, "Belphegor", "Prince of Sloth", v(0, -80)),
	boss_cain = entry("Gehenna", "WorldBoss", 71, "Cain", "Father of Murder", v(-90, 0)),
	boss_chemoth = entry("Gehenna", "WorldBoss", 72, "Chemosh", "Blood Priest", v(90, 0)),
	boss_beelzebub = entry("Gehenna", "Raid", 74, "Beelzebub", "Lord of the Flies", v(0, 80)),
	boss_asmodeus = entry("Gehenna", "Raid", 75, "Asmodeus", "Demon of Impurity", v(-40, 90)),
	-- Pandemonium, the Throne of Sin (75-80)
	boss_lucifer = entry("Pandemonium", "ZoneBoss", 80, "Lucifer", "the Morning Star"),
	boss_dis = entry("Pandemonium", "WorldBoss", 76, "Dis", "Shell of Satan", v(-70, -50)),
	boss_belial = entry("Pandemonium", "WorldBoss", 77, "Belial", "Satan's Predecessor", v(70, -50)),
	boss_baal = entry("Pandemonium", "WorldBoss", 78, "Baal", "Storm Tyrant", v(-70, 50)),
	boss_astaroth = entry("Pandemonium", "WorldBoss", 79, "Astaroth", "Grand Duke of Hell", v(70, 50)),
	boss_mammon = entry("Pandemonium", "Raid", 80, "Mammon", "Treasurer of Hell", v(0, -90)),
	boss_leviathan = entry("Pandemonium", "Raid", 80, "Leviathan", "King of the Sea", v(-90, 0)),
	boss_satan = entry("Pandemonium", "Raid", 80, "Satan", "the Devil", v(90, 0)),
})

-- Sorted ids (by zone ladder order, then level) for stable iteration.
local ZONE_ORDER = { Outskirts = 1, Yomi = 2, Asphodel = 3, Olympus = 4, Frostveil = 5, Labyrinth = 6, Gehenna = 7, Pandemonium = 8 }
local ids = {}
for id in BossRoster.Bosses do
	table.insert(ids, id)
end
table.sort(ids, function(a, b)
	local ea, eb = BossRoster.Bosses[a], BossRoster.Bosses[b]
	local za, zb = ZONE_ORDER[ea.Zone] or 99, ZONE_ORDER[eb.Zone] or 99
	if za ~= zb then
		return za < zb
	end
	if ea.Level ~= eb.Level then
		return ea.Level < eb.Level
	end
	return a < b
end)
BossRoster.Ids = table.freeze(ids)

-- The entry for `bossId`, or nil.
function BossRoster.Get(bossId: string?)
	return if bossId then BossRoster.Bosses[bossId] else nil
end

-- Every { Id, entry } in `zoneId` (optionally only of `kind`), in level order.
function BossRoster.InZone(zoneId: string, kind: string?): { { Id: string, Entry: any } }
	local out = {}
	for _, id in BossRoster.Ids do
		local e = BossRoster.Bosses[id]
		if e.Zone == zoneId and (kind == nil or e.Kind == kind) then
			table.insert(out, { Id = id, Entry = e })
		end
	end
	return out
end

-- The zone boss id of `zoneId` (Kind "ZoneBoss"), or nil.
function BossRoster.ZoneBoss(zoneId: string): string?
	for _, id in BossRoster.Ids do
		local e = BossRoster.Bosses[id]
		if e.Zone == zoneId and e.Kind == "ZoneBoss" then
			return id
		end
	end
	return nil
end

-- "Name, Title" (or the name alone).
function BossRoster.FullName(bossId: string): string
	local e = BossRoster.Bosses[bossId]
	if not e then
		return bossId
	end
	return if e.Title ~= "" then `{e.Name}, {e.Title}` else e.Name
end

return BossRoster
