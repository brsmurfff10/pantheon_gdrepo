-- Pantheon Online mounts (roblox/ONLINE.md "Wave 3: the Living World", stream E): pure data, shared. The server's
-- MountService validates ownership, purchases and the summon cast with it; the client's MountController builds and
-- animates the mount from Style + Colors, JournalUi lists them in the stable.
--
--   Mounts.Defs[id] = {
--     Id, Name, Order, Rarity ("Common" | "Rare" | "Legendary" | "Mythic": the stable's colour),
--     Description,
--     Speed        move-speed bonus while riding (0.6 = +60%), applied as CharacterStateService.SetMountMultiplier
--     Style        the client's procedural model: "Strider" | "Chariot" | "Fox" | "Nightmare" | "Skiff"
--     Colors       { Body, Accent, Trim, Glow } (Color3)
--     SeatHeight   studs to raise the rider's toon body (its feet) while the player attribute Mounted is true
--                  (builder A; read Mounts.SeatHeight(mountId)). Saddle mounts assume a ~2-stud hip height on the
--                  3x bodies (saddle tops: Strider 4.1, Fox 3.6, Nightmare 4.1); the Chariot (car floor 1.65) and the
--                  Skiff (deck 2.4) carry a standing rider. Tune in playtest.
--     Stance       "Sit" (astride a saddle) or "Stand" (in the chariot car / on the skiff deck): the ride pose
--     Hover        true: floats (no legs, no dust; sparkles instead)
--     Unlock = { Kind = "Vendor", Vendor = Vendors.Defs id, Gold, Level? }      bought at that vendor (in range)
--            | { Kind = "Quest", Quest = Quests.Defs id }                        granted when the quest completes
--            | { Kind = "Achievement", Achievement = Achievements id }        granted by that achievement
--            | { Kind = "Event", Chance }                                     a rare world-event drop
--              (WorldEventService calls MountService.RollEventDrop(player) or MountService.Grant(player, id, "Event"))
--   }
--   Mounts.CastTime                the summon cast (seconds; damage interrupts it)
--   Mounts.CombatLock              seconds after dealing or taking damage before a mount can be summoned
--   Mounts.Get(id) -> def?         Mounts.List() -> { def } (by Order)
--   Mounts.SeatHeight(id) -> number   (2.4 when unknown)
--   Mounts.SourceText(def) -> string  "Djedi's Caravan, 2,500 gold" style text for the stable

local Mounts = {}

Mounts.CastTime = 1
Mounts.CombatLock = 5
Mounts.DefaultSeatHeight = 2.4

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local defs = {
	sand_strider = {
		Order = 1,
		Name = "Sand Strider",
		Rarity = "Common",
		Description = "A long-legged camel-lizard of the Outskirts caravans. Patient, sure-footed, smells of hot stone.",
		Speed = 0.55,
		Style = "Strider",
		Colors = { Body = rgb(214, 172, 112), Accent = rgb(60, 150, 140), Trim = rgb(150, 92, 48), Glow = rgb(255, 214, 140) },
		SeatHeight = 2.1,
		Stance = "Sit",
		Unlock = { Kind = "Vendor", Vendor = "Merchant", Gold = 2500, Level = 4 },
	},
	sun_chariot = {
		Order = 2,
		Name = "Sun Chariot",
		Rarity = "Rare",
		Description = "A small gilded chariot behind a white horse, a gift of the Watch for the one who brought the light back.",
		Speed = 0.62,
		Style = "Chariot",
		Colors = { Body = rgb(244, 240, 228), Accent = rgb(240, 196, 92), Trim = rgb(176, 128, 44), Glow = rgb(255, 224, 150) },
		SeatHeight = 1.65,
		Stance = "Stand",
		Unlock = { Kind = "Quest", Quest = "os_necropolis" },
	},
	lantern_fox = {
		Order = 3,
		Name = "Lantern Fox",
		Rarity = "Rare",
		Description = "A great fox of the Lantern Road with a paper lantern swinging from its tails. It knows every shortcut in Yomi.",
		Speed = 0.6,
		Style = "Fox",
		Colors = { Body = rgb(232, 120, 52), Accent = rgb(252, 240, 222), Trim = rgb(150, 40, 36), Glow = rgb(255, 176, 80) },
		SeatHeight = 1.6,
		Stance = "Sit",
		Unlock = { Kind = "Achievement", Achievement = "family_yomi" },
	},
	asphodel_nightmare = {
		Order = 4,
		Name = "Asphodel Nightmare",
		Rarity = "Legendary",
		Description = "A horse of the pale meadows, more mist than flesh. Its hooves make no sound and leave cold light behind.",
		Speed = 0.65,
		Style = "Nightmare",
		Colors = { Body = rgb(150, 200, 206), Accent = rgb(40, 52, 70), Trim = rgb(200, 236, 240), Glow = rgb(110, 240, 220) },
		SeatHeight = 2.1,
		Stance = "Sit",
		Unlock = { Kind = "Achievement", Achievement = "bosses_all" },
	},
	scarab_skiff = {
		Order = 5,
		Name = "Scarab Skiff",
		Rarity = "Mythic",
		Description = "A golden scarab-prowed skiff that skims the air like the sun's own barque. Found only where the gods quarrel.",
		Speed = 0.7,
		Style = "Skiff",
		Colors = { Body = rgb(240, 190, 70), Accent = rgb(40, 110, 170), Trim = rgb(150, 96, 30), Glow = rgb(255, 230, 140) },
		SeatHeight = 2.4,
		Stance = "Stand",
		Hover = true,
		Unlock = { Kind = "Event", Chance = 0.02 },
	},
}

local list = {}
for id, def in defs do
	def.Id = id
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

function Mounts.SeatHeight(id: any): number
	local def = Mounts.Get(id)
	return if def and def.SeatHeight then def.SeatHeight else Mounts.DefaultSeatHeight
end

local function commas(n: number): string
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

function Mounts.SourceText(def: any): string
	local unlock = def and def.Unlock
	if not unlock then
		return ""
	end
	if unlock.Kind == "Vendor" then
		local name = "a merchant"
		local ok, Vendors = pcall(require, script.Parent:FindFirstChild("Vendors") :: ModuleScript)
		if ok and type(Vendors) == "table" and Vendors.Defs[unlock.Vendor] then
			name = Vendors.Defs[unlock.Vendor].Name
		end
		return `Sold by {name}: {commas(unlock.Gold or 0)} gold{if unlock.Level then ` (level {unlock.Level})` else ""}`
	elseif unlock.Kind == "Quest" then
		local name = unlock.Quest
		local ok, Quests = pcall(require, script.Parent:FindFirstChild("Quests") :: ModuleScript)
		if ok and type(Quests) == "table" and Quests.Defs and Quests.Defs[unlock.Quest] then
			name = Quests.Defs[unlock.Quest].Name
		end
		return `Quest reward: {name}`
	elseif unlock.Kind == "Achievement" then
		local name = unlock.Achievement
		local ok, Achievements = pcall(require, script.Parent:FindFirstChild("Achievements") :: ModuleScript)
		if ok and type(Achievements) == "table" and Achievements.Get(unlock.Achievement) then
			name = Achievements.Get(unlock.Achievement).Name
		end
		return `Achievement: {name}`
	elseif unlock.Kind == "Event" then
		return "A rare drop from world events"
	end
	return ""
end

return table.freeze(Mounts)
