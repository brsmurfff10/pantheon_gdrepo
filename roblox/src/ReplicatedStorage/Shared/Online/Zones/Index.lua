-- Pantheon Online zones (roblox/ONLINE.md): the zone modules beside this one, by id. WorldService builds a zone from
-- Shared/Online/Zones/<Id>; Default is where new characters start. Zones is the travel / map order.
--
-- Offsets: each zone's origin is Config.Online.WorldOrigin (-6000, 0, 0) + Offsets[id]. Zones sit 4000 studs apart
-- on -X, so a zone's whole build (ClearSize ~2700 studs with its backdrop) never touches a neighbour, the arena at
-- (0, 0) or the Trials run slots (X >= 2000): Outskirts -7420..-3620 (wave 5: the enlarged zone's ClearSize is 3800
-- wide round its Region centre, local x 480; the arena at 0 is still far), Yomi -11350..-8650, Asphodel
-- -15350..-12650, Olympus -19350..-16650, Frostveil -23350..-20650, and the wave 5 worlds (Zones stream) Labyrinth
-- -27350..-24650, Gehenna -31350..-28650, Pandemonium -35350..-32650. The Faction War's Sundered Fields (project 5)
-- sits off the row at (-18000, 0, -9000) (x -19350..-16650, z -10200..-7800): -X further on is the client's menu
-- backdrop (MenuBackdrop, -40000), and housing is at +Z 16000.
--
-- Worlds (wave 4, "Portals"): zones with Kind = "World" in their module are reached through the Waygates, not by
-- road (Services/Online/PortalService, Controllers/Online/PortalUi). Their modules carry
-- Portal = { RequiredLevel, Name, Blurb, Color, Arrival? (waypoint id) }.
-- Waygates: the portal hubs WorldService raises in zones that don't place one themselves, by zone id:
-- { Id, Position (zone-local X/Z), Yaw (degrees) }. Worlds place their own return Waygate as a prop.
-- Home: where a Waygate's "home" entry leads (the default zone's town waypoint).
return table.freeze({
	Default = "Outskirts",
	Zones = table.freeze({ "Outskirts", "Yomi", "Asphodel", "Olympus", "Frostveil", "Labyrinth", "Gehenna", "Pandemonium", "Sundered" }),
	Offsets = table.freeze({
		Outskirts = Vector3.zero,
		Yomi = Vector3.new(-4000, 0, 0),
		Asphodel = Vector3.new(-8000, 0, 0),
		Olympus = Vector3.new(-12000, 0, 0),
		Frostveil = Vector3.new(-16000, 0, 0),
		Labyrinth = Vector3.new(-20000, 0, 0),
		Gehenna = Vector3.new(-24000, 0, 0),
		Pandemonium = Vector3.new(-28000, 0, 0),
		Sundered = Vector3.new(-12000, 0, -9000),
	}),
	-- Helios' Rest: the Waygate stands on the paved ground south of the vendor stalls (between the caravan tents and
	-- the south-east palm), its ring facing the plaza
	Waygates = table.freeze({
		Outskirts = table.freeze({ Id = "Outskirts_Waygate", Position = Vector3.new(-322, 0, 318), Yaw = 0 }),
	}),
	Home = table.freeze({ Zone = "Outskirts", Waypoint = "Outskirts_Town", Name = "Helios' Rest" }),
})
