-- Pantheon Online mounts (roblox/ONLINE.md "Mounts and Companions", project 4; first built in "Wave 3", stream E):
-- pure data, shared. The server's MountService validates ownership, sources, purchases and the summon cast with it;
-- the client's MountController builds and animates the mount from Style + Colors, StableUi lists them.
--
--   Mounts.Defs[id] = {
--     Id, Name, Order, Rarity ("Common" | "Rare" | "Legendary" | "Mythic": the stable's colour),
--     Description,
--     Speed        move-speed bonus while riding (Mounts.Speed = 0.6 for every mount: a shop mount is never faster),
--                  applied as CharacterStateService.SetMountMultiplier in the open world only
--     Style        the client's procedural model: "Camel" | "Skiff" | "Scarab" | "Fox" | "Nightmare" | "Chariot" |
--                  "Pegasus" | "Elk" | "Bull" | "Hound" | "Steed" | "Barque" | "Sleipnir" | "Phoenix"
--     Colors       { Body, Accent, Trim, Glow } (Color3)
--     BodyFill     optional: brightness of the soft fill lights MountController puts around a dark toon body
--     SeatHeight   studs to raise the rider's toon body (its feet) while the player attribute Mounted is true (read
--                  by HeroAnimator / HeroBody through the player attribute MountSeatHeight)
--     Stance       "Sit" (astride a saddle) or "Stand" (in the chariot car / on a deck): the ride pose
--     Hover        true: floats (no legs, no dust; sparkles or embers instead)
--     Trail        the client's ground VFX while moving: "Dust" | "Snow" | "Embers" | "Mist" | "Sparks" | "Sparkle" |
--                  "Flame"
--     Unlock = { Kind = "Vendor", Vendor = Vendors.Defs id, Gold, Level? }  bought at that vendor (in range)
--            | { Kind = "Quest", Quest = Quests.Defs id }                    granted when the quest completes (story
--                                                                          quests included)
--            | { Kind = "Achievement", Achievement = Achievements id }      granted by that achievement
--            | { Kind = "Drop", Source, Chance, Where }                     a rare drop: MountService.RollDrop(player,
--              Source) rolls it. Sources: "Event" (world events), "Raid:<bossKey>" (Halls of Erebus chests),
--              "Rare:<zoneId>" (rare named foes), "WorldBoss:<zoneId>" (world boss events). Where: the stable text
--            | { Kind = "Patron", Champion }                                 pledging that champion as a patron god
--            | { Kind = "Paragon", Level }                                   reaching that Paragon level
--            | { Kind = "Shop", Ambrosia }                                    the Agora: bought with Ambrosia (the
--              premium currency CosmeticService already sells; no developer product of its own)
--   }
--   Mounts.CastTime                the summon cast (seconds; standing still; damage interrupts it)
--   Mounts.CombatLock              seconds after dealing or taking damage before a mount can be summoned
--   Mounts.Get(id) -> def?         Mounts.List() -> { def } (by Order)
--   Mounts.SeatHeight(id) -> number   (the toon body's SeatY - RiderDrop once imported, else the def's; 2.4 unknown)
--   Mounts.Mesh(id) -> string?          the toon body (MountKits / VfxMeshes.Mounts name); Mounts.MeshImported(id)
--   Mounts.UnlockText(unlock) -> string   "Sold by Djedi's Caravan: 2,500 gold" style text (Pets use it too)
--   Mounts.SourceText(def) -> string      UnlockText(def.Unlock)

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Mounts = {}

Mounts.CastTime = 1.5
Mounts.CombatLock = 5
Mounts.Speed = 0.6
Mounts.DefaultSeatHeight = 2.4

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local defs = {
	sand_skiff = {
		Order = 1,
		Name = "Sand-Skiff",
		Rarity = "Common",
		Description = "A reed glider on a single runner, its striped sail full of desert wind. Every caravan child dreams of one.",
		Style = "Skiff",
		Colors = { Body = rgb(196, 150, 96), Accent = rgb(236, 226, 200), Trim = rgb(196, 70, 48), Glow = rgb(255, 214, 140) },
		SeatHeight = 1.55,
		Stance = "Stand",
		Hover = true,
		Trail = "Dust",
		Unlock = { Kind = "Quest", Quest = "m1_unlit" }, -- the first hour's set piece (was m1_crossing)
	},
	sand_strider = {
		Order = 2,
		Name = "Desert Camel",
		Rarity = "Common",
		Description = "A two-humped caravan camel in tasselled harness. Patient, sure-footed, and smug about water.",
		Style = "Camel",
		Colors = { Body = rgb(214, 172, 112), Accent = rgb(60, 150, 140), Trim = rgb(170, 70, 50), Glow = rgb(255, 214, 140) },
		SeatHeight = 2.35,
		Stance = "Sit",
		Trail = "Dust",
		Unlock = { Kind = "Vendor", Vendor = "Merchant", Gold = 2500, Level = 4 },
	},
	scarab_strider = {
		Order = 3,
		Name = "Scarab Strider",
		Rarity = "Rare",
		Description = "A beetle the size of a cart, its shell lacquered in lapis and gold. Khepri lends one to those who carry the dawn.",
		Style = "Scarab",
		Colors = { Body = rgb(40, 84, 150), Accent = rgb(240, 196, 92), Trim = rgb(24, 30, 52), Glow = rgb(120, 220, 255) },
		SeatHeight = 1.75,
		Stance = "Sit",
		Trail = "Dust",
		Unlock = { Kind = "Patron", Champion = "Khepri" },
	},
	lantern_fox = {
		Order = 4,
		Name = "Kitsune Spirit Fox",
		Rarity = "Rare",
		Description = "A three-tailed fox of the Lantern Road, wreathed in blue foxfire. It knows every shortcut in Yomi.",
		Style = "Fox",
		Colors = { Body = rgb(240, 236, 228), Accent = rgb(232, 120, 52), Trim = rgb(150, 40, 36), Glow = rgb(110, 200, 255) },
		SeatHeight = 1.6,
		Stance = "Sit",
		Trail = "Sparkle",
		Unlock = { Kind = "Achievement", Achievement = "family_yomi" },
	},
	frost_elk = {
		Order = 5,
		Name = "Frost Elk",
		Rarity = "Rare",
		Description = "A white elk of the Long Night with antlers of rime. Rare foes of Frostveil ride them into battle.",
		Style = "Elk",
		Colors = { Body = rgb(226, 232, 238), Accent = rgb(96, 70, 52), Trim = rgb(60, 110, 160), Glow = rgb(170, 230, 255) },
		SeatHeight = 2.2,
		Stance = "Sit",
		Trail = "Snow",
		Unlock = { Kind = "Drop", Source = "Rare:Frostveil", Chance = 0.12, Where = "a rare named foe of Frostveil" },
	},
	asphodel_nightmare = {
		Order = 6,
		Name = "Asphodel Nightmare",
		Rarity = "Legendary",
		Description = "A horse of the pale meadows, more mist than flesh. Its hooves make no sound and leave cold light behind.",
		Style = "Nightmare",
		Colors = { Body = rgb(150, 200, 206), Accent = rgb(40, 52, 70), Trim = rgb(200, 236, 240), Glow = rgb(110, 240, 220) },
		SeatHeight = 2.1,
		Stance = "Sit",
		Trail = "Mist",
		Unlock = { Kind = "Achievement", Achievement = "bosses_all" },
	},
	pegasus = {
		Order = 7,
		Name = "Pegasus",
		Rarity = "Legendary",
		Description = "A winged horse of the marble heights, foaled where Medusa fell. It remembers the way back to Olympus.",
		Style = "Pegasus",
		Colors = { Body = rgb(248, 248, 250), Accent = rgb(255, 214, 120), Trim = rgb(176, 128, 44), Glow = rgb(255, 236, 180) },
		SeatHeight = 2.1,
		Stance = "Sit",
		Trail = "Sparkle",
		Unlock = { Kind = "Quest", Quest = "m4_icarus" },
	},
	bronze_bull = {
		Order = 8,
		Name = "Bronze Bull",
		Rarity = "Legendary",
		Description = "A Daedalus automaton bull of riveted bronze, a furnace for a heart. It never tires and never forgives.",
		Style = "Bull",
		Colors = { Body = rgb(196, 128, 64), Accent = rgb(110, 70, 40), Trim = rgb(70, 160, 140), Glow = rgb(255, 150, 60) },
		BodyFill = 1.8, -- its baked bronze reads near-black in daylight: MountController lights its flanks
		SeatHeight = 2.3,
		Stance = "Sit",
		Trail = "Sparks",
		Unlock = { Kind = "Drop", Source = "WorldBoss:Labyrinth", Chance = 0.08, Where = "the Labyrinth's world boss" },
	},
	hellhound = {
		Order = 9,
		Name = "Hellhound",
		Rarity = "Legendary",
		Description = "A two-headed hound of the Burning Marches with a mane of live coals. It heels only for those who beat its master.",
		Style = "Hound",
		Colors = { Body = rgb(46, 34, 36), Accent = rgb(110, 30, 26), Trim = rgb(30, 22, 22), Glow = rgb(255, 110, 40) },
		SeatHeight = 1.9,
		Stance = "Sit",
		Trail = "Embers",
		Unlock = { Kind = "Drop", Source = "Rare:Gehenna", Chance = 0.1, Where = "a rare named foe of Gehenna" },
	},
	erebus_nightmare = {
		Order = 10,
		Name = "Nightmare Steed",
		Rarity = "Mythic",
		Description = "Erebus's own charger, black as the hour before the world was lit, with a mane of violet flame.",
		Style = "Steed",
		Colors = { Body = rgb(28, 24, 40), Accent = rgb(70, 50, 110), Trim = rgb(200, 170, 255), Glow = rgb(170, 90, 255) },
		SeatHeight = 2.15,
		Stance = "Sit",
		Trail = "Flame",
		Unlock = { Kind = "Drop", Source = "Raid:erebus", Chance = 0.05, Where = "Erebus's spoils in the Halls of Erebus raid" },
	},
	sun_chariot = {
		Order = 11,
		Name = "Sun Chariot",
		Rarity = "Mythic",
		Description = "Helios's gilded chariot behind a white horse, given only to the champions who outlast the gods themselves.",
		Style = "Chariot",
		Colors = { Body = rgb(244, 240, 228), Accent = rgb(240, 196, 92), Trim = rgb(176, 128, 44), Glow = rgb(255, 224, 150) },
		SeatHeight = 1.65,
		Stance = "Stand",
		Trail = "Sparkle",
		Unlock = { Kind = "Paragon", Level = 10 },
	},
	scarab_skiff = {
		Order = 12,
		Name = "Scarab Barque",
		Rarity = "Mythic",
		Description = "A golden scarab-prowed barque that skims the air like the sun's own boat. Found only where the gods quarrel.",
		Style = "Barque",
		Colors = { Body = rgb(240, 190, 70), Accent = rgb(40, 110, 170), Trim = rgb(150, 96, 30), Glow = rgb(255, 230, 140) },
		SeatHeight = 2.4,
		Stance = "Stand",
		Hover = true,
		Trail = "Sparkle",
		Unlock = { Kind = "Drop", Source = "Event", Chance = 0.02, Where = "world events" },
	},
	sleipnir_foal = {
		Order = 13,
		Name = "Sleipnir's Foal",
		Rarity = "Legendary",
		Description = "A grey eight-legged colt of Odin's line, runes braided into its mane. Sold at the Agora by a very nervous trader.",
		Style = "Sleipnir",
		Colors = { Body = rgb(150, 156, 166), Accent = rgb(60, 66, 80), Trim = rgb(90, 170, 220), Glow = rgb(140, 220, 255) },
		SeatHeight = 2.1,
		Stance = "Sit",
		Trail = "Snow",
		Unlock = { Kind = "Shop", Ambrosia = 900 },
	},
	ashen_phoenix = {
		Order = 14,
		Name = "Ashen Phoenix",
		Rarity = "Mythic",
		Description = "A great firebird reborn from the ashes of Helios' Rest. It carries its rider a hand's breadth above the ground.",
		Style = "Phoenix",
		Colors = { Body = rgb(232, 90, 40), Accent = rgb(255, 196, 70), Trim = rgb(120, 30, 20), Glow = rgb(255, 170, 60) },
		SeatHeight = 2.5,
		Stance = "Sit",
		Hover = true,
		Trail = "Flame",
		Unlock = { Kind = "Shop", Ambrosia = 1400 },
	},
	-- the Faction War's quartermasters (Shared/Online/Factions Vendor "mount": War Marks, PvP rank 5)
	concord_griffin = {
		Order = 15,
		Name = "Aureate Griffin",
		Rarity = "Legendary",
		Description = "A winged war-steed of the Concord, its feathers dipped in Helios' gold. Bought with War Marks from the Concord's quartermaster.",
		Style = "Pegasus",
		Colors = { Body = rgb(250, 236, 200), Accent = rgb(214, 162, 52), Trim = rgb(90, 150, 220), Glow = rgb(255, 214, 120) },
		SeatHeight = 2.3,
		Stance = "Sit",
		Trail = "Sparkle",
		Unlock = { Kind = "Achievement", Achievement = "war_mount_concord" },
	},
	pact_nightmare = {
		Order = 16,
		Name = "Styx Nightmare",
		Rarity = "Legendary",
		Description = "A war-horse of the Chthonic Pact, black as the river it drank from, violet fire in its mane. Bought with War Marks from the Pact's quartermaster.",
		Style = "Nightmare",
		Colors = { Body = rgb(40, 28, 56), Accent = rgb(110, 236, 160), Trim = rgb(150, 90, 220), Glow = rgb(184, 120, 255) },
		SeatHeight = 2.1,
		Stance = "Sit",
		Trail = "Embers",
		Unlock = { Kind = "Achievement", Achievement = "war_mount_pact" },
	},
}

local list = {}
for id, def in defs do
	def.Id = id
	def.Speed = Mounts.Speed
	table.freeze(def.Colors)
	table.freeze(def.Unlock)
	table.freeze(def)
	table.insert(list, def)
end
table.sort(list, function(a, b)
	return a.Order < b.Order
end)

Mounts.Defs = table.freeze(defs)

function Mounts.Get(id: any): any
	return if type(id) == "string" then defs[id] else nil
end

function Mounts.List(): { any }
	return table.clone(list)
end

-- The sculpted toon bodies (roblox/tools/mount_to_roblox.py -> vfx/Roblox/MountBodies.glb, imported into
-- ReplicatedStorage.VfxMeshes.Mounts; MountKits/<Mesh> + Controllers/Online/MountBody): per mount the mesh it is drawn
-- with and that mesh's saddle / deck height above the feet (the kit's SeatY). Mounts sharing a Style reuse a body.
-- While a mesh is not imported the client draws the procedural Style model and SeatHeight stays the def's.
Mounts.RiderDrop = 1.45 -- SeatY - SeatHeight: how far the Ride pose's seat sits above the hero's (raised) feet
local MESHES: { [string]: { Mesh: string, SeatY: number } } = {
	sand_skiff = { Mesh = "SandSkiff", SeatY = 3.24 },
	sand_strider = { Mesh = "DesertCamel", SeatY = 4.61 },
	scarab_strider = { Mesh = "ScarabStrider", SeatY = 2.85 },
	lantern_fox = { Mesh = "KitsuneFox", SeatY = 3.64 },
	frost_elk = { Mesh = "FrostElk", SeatY = 4.19 },
	asphodel_nightmare = { Mesh = "AsphodelNightmare", SeatY = 4.19 },
	pegasus = { Mesh = "Pegasus", SeatY = 4.19 },
	bronze_bull = { Mesh = "BronzeBull", SeatY = 4.06 },
	hellhound = { Mesh = "Hellhound", SeatY = 3.68 },
	erebus_nightmare = { Mesh = "NightmareSteed", SeatY = 4.2 },
	sun_chariot = { Mesh = "SunChariot", SeatY = 1.65 },
	scarab_skiff = { Mesh = "SolarBarque", SeatY = 4.26 },
	sleipnir_foal = { Mesh = "SleipnirFoal", SeatY = 4.19 },
	ashen_phoenix = { Mesh = "AshenPhoenix", SeatY = 4.24 },
	concord_griffin = { Mesh = "Pegasus", SeatY = 4.19 },
	pact_nightmare = { Mesh = "NightmareSteed", SeatY = 4.2 },
}

-- The toon body's name (MountKits / VfxMeshes.Mounts) for a mount id, or nil.
function Mounts.Mesh(id: any): string?
	local m = type(id) == "string" and MESHES[id]
	return if m then m.Mesh else nil
end

-- true when the mount's toon body is imported (both server and client see ReplicatedStorage.VfxMeshes)
function Mounts.MeshImported(id: any): boolean
	local name = Mounts.Mesh(id)
	local root = name and ReplicatedStorage:FindFirstChild("VfxMeshes")
	local folder = root and root:FindFirstChild("Mounts")
	return folder ~= nil and folder:FindFirstChild(name :: string) ~= nil
end

function Mounts.SeatHeight(id: any): number
	if Mounts.MeshImported(id) then
		return math.max(MESHES[id].SeatY - Mounts.RiderDrop, 0)
	end
	local def = Mounts.Get(id)
	return if def and def.SeatHeight then def.SeatHeight else Mounts.DefaultSeatHeight
end

local function commas(n: number): string
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

local function sibling(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module then
		return nil
	end
	local ok, result = pcall(require, module :: ModuleScript)
	return if ok and type(result) == "table" then result else nil
end

function Mounts.UnlockText(unlock: any): string
	if type(unlock) ~= "table" then
		return ""
	end
	if unlock.Kind == "Vendor" then
		local Vendors = sibling("Vendors")
		local name = if Vendors and Vendors.Defs[unlock.Vendor] then Vendors.Defs[unlock.Vendor].Name else "a merchant"
		return `Sold by {name}: {commas(unlock.Gold or 0)} gold{if unlock.Level then ` (level {unlock.Level})` else ""}`
	elseif unlock.Kind == "Quest" then
		local Quests = sibling("Quests")
		local def = Quests and Quests.Defs and Quests.Defs[unlock.Quest]
		if def and def.Kind == "Main" and def.Chapter then
			return `Story: complete "{def.Name}" ({def.Chapter})`
		end
		return `Quest reward: {if def then def.Name else unlock.Quest}`
	elseif unlock.Kind == "Achievement" then
		local Achievements = sibling("Achievements")
		local def = Achievements and Achievements.Get(unlock.Achievement)
		return if def then `Achievement: {def.Name} ({def.Text})` else `Achievement: {unlock.Achievement}`
	elseif unlock.Kind == "Drop" then
		local pct = (unlock.Chance or 0) * 100
		local chance = if pct >= 1 then `{math.floor(pct + 0.5)}%` else `{string.format("%.1f", pct)}%`
		return `A rare drop ({chance}) from {unlock.Where or "the world"}`
	elseif unlock.Kind == "Patron" then
		return `Pledge {unlock.Champion} as your patron god (level 25)`
	elseif unlock.Kind == "Paragon" then
		return `Reach Paragon level {unlock.Level}`
	elseif unlock.Kind == "Shop" then
		return `The Agora: {commas(unlock.Ambrosia or 0)} Ambrosia`
	end
	return ""
end

function Mounts.SourceText(def: any): string
	return Mounts.UnlockText(def and def.Unlock)
end

return table.freeze(Mounts)
