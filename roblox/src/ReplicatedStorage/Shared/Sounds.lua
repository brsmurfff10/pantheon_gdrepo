-- Sound registry: name -> how to play it. Played by Controllers/SoundController (Play(name, at?)).
--
-- The files are staged in roblox/assets/sounds/<category>/<name>.ogg (from Myth's audio library, by
-- roblox/tools/stage_sounds.py; see assets/sounds/manifest.json). Until a file is uploaded its Id is the
-- placeholder "rbxassetid://0" and playing it is a silent no-op. After the upload, run
--   python roblox/tools/fill_sound_ids.py <ids.json>      ({ "<name>": <assetId>, ... })
-- to write the ids into this file (it rewrites the `Id = "..."` on each name's line: keep one entry per line).
--
-- Entry fields:
--   Id        "rbxassetid://<n>" (placeholder 0 = not uploaded yet: silent)
--   Alias     name of another entry whose Id this one reuses (with its own Volume / Speed / Pitch)
--   Volume    Sound.Volume (before the group's volume setting)
--   Speed     base PlaybackSpeed (default 1)
--   Pitch     random PlaybackSpeed variance, +- (default 0)
--   Group     "SFX" | "UI" | "Music" | "Ambience" (SoundGroups with their own volume settings)
--   Looped    true for music / ambience beds
--   LoopStart / LoopEnd / LoopFade  (beds whose file fades in / out) seconds: after the first play-through the bed
--             loops LoopStart..LoopEnd, the next pass crossfading in over LoopFade before LoopEnd, so the file's own
--             fade-out (after LoopEnd) is never heard
--   Gap       minimum seconds between two plays of this sound (default 0.04)
--   Max       most copies of this sound playing at once (default 4)
--   Fallback  (music) entry to play while this one has no Id
-- Music for combat rooms and the boss has no source in Myth's library: pick tracks from the Creator Store's
-- licensed music (free, no upload needed) and put their ids into music_room / music_boss.

local Shared = script.Parent
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local ChampionDefinitions = require(Shared:WaitForChild("ChampionDefinitions"))

local Sounds = {}

Sounds.Placeholder = "rbxassetid://0"

-- stylua: ignore start
Sounds.Registry = {
	-- UI
	ui_hover = { Id = "rbxassetid://88411942810747", Volume = 0.35, Pitch = 0.04, Group = "UI", Gap = 0.05, Max = 2 },
	ui_click = { Id = "rbxassetid://126983420720568", Volume = 0.5, Pitch = 0.03, Group = "UI", Gap = 0.05, Max = 2 },
	ui_aspect = { Id = "rbxassetid://94934036225181", Volume = 0.6, Group = "UI", Gap = 0.3, Max = 1 },
	ui_purchase = { Id = "rbxassetid://90311234609078", Volume = 0.6, Pitch = 0.05, Group = "UI", Gap = 0.1, Max = 2 },
	-- combat
	hit = { Id = "rbxassetid://80234690206822", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.05, Max = 4 },
	hit_big = { Id = "rbxassetid://115061006355790", Volume = 0.6, Pitch = 0.06, Group = "SFX", Gap = 0.08, Max = 2 },
	hit_crit = { Alias = "hit_big", Volume = 0.5, Speed = 1.28, Pitch = 0.04, Group = "SFX", Gap = 0.1, Max = 1 }, -- the crit layer over hit / hit_big
	kill = { Id = "rbxassetid://111507588430658", Volume = 0.45, Pitch = 0.08, Group = "SFX", Gap = 0.06, Max = 3 },
	player_hurt = { Id = "rbxassetid://105278147830318", Volume = 0.55, Pitch = 0.08, Group = "SFX", Gap = 0.2, Max = 2 },
	heal = { Id = "rbxassetid://76331227321661", Volume = 0.45, Pitch = 0.05, Group = "SFX", Gap = 0.5, Max = 1 },
	shield = { Id = "rbxassetid://114537414674458", Volume = 0.5, Pitch = 0.05, Group = "SFX", Gap = 0.1, Max = 2 },
	shield_hit = { Alias = "shield", Volume = 0.3, Speed = 1.2, Pitch = 0.08, Group = "SFX", Gap = 0.12, Max = 2 },
	downed = { Id = "rbxassetid://128270166524702", Volume = 0.6, Group = "SFX", Gap = 0.5, Max = 1 },
	defeat = { Alias = "downed", Volume = 0.75, Speed = 0.85, Group = "SFX", Gap = 1, Max = 1 },
	revive = { Id = "rbxassetid://105092221840557", Volume = 0.55, Group = "SFX", Gap = 0.5, Max = 1 },
	-- mobs (realm 1)
	mob_sand_wraith_hurt = { Id = "rbxassetid://82979447219526", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.08, Max = 3 },
	mob_sand_wraith_death = { Id = "rbxassetid://95988096485510", Volume = 0.6, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	mob_anubite_jackal_hurt = { Id = "rbxassetid://120013455551721", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.08, Max = 3 },
	mob_anubite_jackal_death = { Id = "rbxassetid://121187558914132", Volume = 0.6, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	mob_mummified_priest_hurt = { Id = "rbxassetid://121034282710833", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.08, Max = 3 },
	mob_mummified_priest_death = { Id = "rbxassetid://118705776870410", Volume = 0.6, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	mob_ammit_hound_hurt = { Id = "rbxassetid://74340438005619", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.08, Max = 3 },
	mob_ammit_hound_death = { Id = "rbxassetid://81844641659072", Volume = 0.6, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	mob_serpopard_hurt = { Id = "rbxassetid://104328909288549", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.08, Max = 3 },
	mob_serpopard_death = { Id = "rbxassetid://106975510638177", Volume = 0.6, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	mob_golem_hurt = { Id = "rbxassetid://116266813699373", Volume = 0.5, Pitch = 0.08, Group = "SFX", Gap = 0.1, Max = 2 },
	mob_golem_death = { Id = "rbxassetid://73368158095732", Volume = 0.7, Pitch = 0.05, Group = "SFX", Gap = 0.1, Max = 2 },
	mob_golem_roar = { Id = "rbxassetid://83456995374871", Volume = 0.7, Pitch = 0.04, Group = "SFX", Gap = 0.5, Max = 1 },
	boss_roar = { Alias = "mob_golem_roar", Volume = 0.9, Speed = 0.75, Group = "SFX", Gap = 1, Max = 1 },
	atk_slash = { Id = "rbxassetid://119724123522793", Volume = 0.5, Pitch = 0.1, Group = "SFX", Gap = 0.06, Max = 3 },
	atk_bite = { Id = "rbxassetid://91588934488800", Volume = 0.5, Pitch = 0.1, Group = "SFX", Gap = 0.06, Max = 3 },
	atk_claw = { Id = "rbxassetid://113063909947210", Volume = 0.5, Pitch = 0.1, Group = "SFX", Gap = 0.06, Max = 3 },
	atk_lunge = { Id = "rbxassetid://112897172139342", Volume = 0.55, Pitch = 0.1, Group = "SFX", Gap = 0.08, Max = 2 },
	atk_orb = { Id = "rbxassetid://112029022169197", Volume = 0.5, Pitch = 0.1, Group = "SFX", Gap = 0.06, Max = 3 },
	atk_smash = { Id = "rbxassetid://87380787165192", Volume = 0.55, Pitch = 0.08, Group = "SFX", Gap = 0.08, Max = 2 },
	atk_slam = { Id = "rbxassetid://89035501892770", Volume = 0.65, Pitch = 0.06, Group = "SFX", Gap = 0.1, Max = 2 },
	boss_slam = { Id = "rbxassetid://124384096071756", Volume = 0.8, Pitch = 0.04, Group = "SFX", Gap = 0.2, Max = 2 },
	-- run flow
	room_clear = { Id = "rbxassetid://90400991005441", Volume = 0.6, Group = "SFX", Gap = 1, Max = 1 },
	door = { Id = "rbxassetid://126819458711366", Volume = 0.55, Group = "SFX", Gap = 1, Max = 1 },
	reward_spawn = { Id = "rbxassetid://76814536318350", Volume = 0.6, Group = "SFX", Gap = 0.3, Max = 1 },
	boon_pickup = { Id = "rbxassetid://133683530524815", Volume = 0.6, Pitch = 0.04, Group = "SFX", Gap = 0.2, Max = 1 },
	obol_pickup = { Id = "rbxassetid://92152650006075", Volume = 0.5, Pitch = 0.12, Group = "SFX", Gap = 0.05, Max = 3 },
	victory = { Id = "rbxassetid://94188469919738", Volume = 0.6, Group = "SFX", Gap = 2, Max = 1 },
	-- ability casts (shared; see Sounds.CastFor)
	cast_arcane = { Id = "rbxassetid://73522792978165", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_fire = { Id = "rbxassetid://119518900644994", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_frost = { Id = "rbxassetid://121201090176708", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_lightning = { Id = "rbxassetid://86136599838343", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_water = { Id = "rbxassetid://80264520525451", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_shadow = { Id = "rbxassetid://103241557607783", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_holy = { Id = "rbxassetid://88916625016394", Volume = 0.4, Pitch = 0.06, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_earth = { Id = "rbxassetid://105870664090648", Volume = 0.45, Pitch = 0.06, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_poison = { Id = "rbxassetid://140647199690240", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_gold = { Id = "rbxassetid://79773966173175", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_swing = { Id = "rbxassetid://89314789820416", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.04, Max = 3 },
	cast_swing_heavy = { Id = "rbxassetid://121968647051255", Volume = 0.5, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_throw = { Id = "rbxassetid://96465094366335", Volume = 0.45, Pitch = 0.1, Group = "SFX", Gap = 0.04, Max = 3 },
	cast_dash = { Id = "rbxassetid://126475144501647", Volume = 0.4, Pitch = 0.08, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_buff = { Id = "rbxassetid://119191154384871", Volume = 0.4, Pitch = 0.05, Group = "SFX", Gap = 0.05, Max = 3 },
	cast_shield = { Alias = "shield", Volume = 0.45, Pitch = 0.05, Group = "SFX", Gap = 0.05, Max = 2 },
	cast_heal = { Alias = "heal", Volume = 0.4, Speed = 1.1, Pitch = 0.05, Group = "SFX", Gap = 0.1, Max = 2 },
	-- music / ambience beds (looped; SoundController crossfades them)
	music_menu = { Id = "rbxassetid://72946296688275", Volume = 0.35, Looped = true, Group = "Music", LoopStart = 1.0, LoopEnd = 33.4, LoopFade = 2.0 },
	music_room = { Id = "rbxassetid://0", Volume = 0.3, Looped = true, Group = "Music" },
	music_boss = { Id = "rbxassetid://0", Volume = 0.35, Looped = true, Group = "Music", Fallback = "music_room" },
	-- Pantheon Online world beds (Roblox-licensed APM / DistroKid / Pro Sound Effects library tracks, verified to load
	-- 2026-12-15). Ambience a little under music (Fallback chains to the generic world entry; a
	-- missing name is silence, never the menu track).
	music_world = { Id = "rbxassetid://0", Volume = 0.3, Looped = true, Group = "Music" },
	music_world_Outskirts = { Id = "rbxassetid://9045929119", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" },
	music_world_Yomi = { Id = "rbxassetid://84436213039065", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" },
	music_world_Asphodel = { Id = "rbxassetid://9043359059", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" },
	-- the Waygate worlds (APM / DistroKid library tracks, verified to load 2026-12-16)
	music_world_Olympus = { Id = "rbxassetid://1840506030", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" }, -- Imagine A World
	music_world_Frostveil = { Id = "rbxassetid://114244226713542", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" }, -- Hunt Beneath the Northern Sky
	music_world_Labyrinth = { Id = "rbxassetid://1843241677", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" }, -- Mysterious Traveler
	music_world_Gehenna = { Id = "rbxassetid://1845241827", Volume = 0.3, Looped = true, Group = "Music", Fallback = "music_world" }, -- Tortured Souls
	music_world_Pandemonium = { Id = "rbxassetid://1848159364", Volume = 0.32, Looped = true, Group = "Music", Fallback = "music_world" }, -- Darkness On The Edge Of Time
	music_world_combat = { Id = "rbxassetid://1836104000", Volume = 0.32, Looped = true, Group = "Music", Fallback = "music_room" },
	-- Ambience = natural sound only (wind, leaves, insects, rain): never anything tonal or musical, which reads as a
	-- second soundtrack under the zone music. Zone beds are light wind; weather and night layers sit on top.
	amb_world = { Id = "rbxassetid://0", Volume = 0.4, Looped = true, Group = "Ambience" },
	amb_world_Outskirts = { Id = "rbxassetid://9114057104", Volume = 0.16, Looped = true, Group = "Ambience", Fallback = "amb_world" },
	amb_world_Yomi = { Id = "rbxassetid://9116258071", Volume = 0.22, Looped = true, Group = "Ambience", Fallback = "amb_world" },
	amb_world_Asphodel = { Id = "rbxassetid://9116258282", Volume = 0.16, Looped = true, Group = "Ambience", Fallback = "amb_world" },
	amb_world_Olympus = { Id = "rbxassetid://5799870105", Volume = 0.2, Looped = true, Group = "Ambience", Fallback = "amb_world" }, -- high wind
	amb_world_Frostveil = { Id = "rbxassetid://81404060588532", Volume = 0.14, Looped = true, Group = "Ambience", Fallback = "amb_world" }, -- howling wind
	amb_world_Labyrinth = { Id = "rbxassetid://102792276036682", Volume = 0.22, Looped = true, Group = "Ambience", Fallback = "amb_world" }, -- waves on the shore
	amb_world_Gehenna = { Id = "rbxassetid://9112822924", Volume = 0.2, Looped = true, Group = "Ambience", Fallback = "amb_world" }, -- lava rumble
	amb_world_Pandemonium = { Id = "rbxassetid://9120018861", Volume = 0.2, Looped = true, Group = "Ambience", Fallback = "amb_world" }, -- distant thunder
	amb_dungeon = { Id = "rbxassetid://110113224115269", Volume = 0.4, Looped = true, Group = "Ambience", LoopStart = 0.8, LoopEnd = 48.4, LoopFade = 2.5 },
	-- Pantheon Online living world (wave 3, Controllers/Online/Weather via SoundController.SetLayer): weather beds
	-- (amb_weather_<state>) and night beds (amb_night_<zone>). Roblox-licensed Pro Sound Effects / DistroKid library
	-- sounds, verified to load with ContentProvider 2026-12-15.
	amb_weather_Sandstorm = { Id = "rbxassetid://81404060588532", Volume = 0.45, Looped = true, Group = "Ambience" },
	amb_weather_Heat = { Id = "rbxassetid://9114057104", Volume = 0.18, Looped = true, Group = "Ambience" },
	amb_weather_Rain = { Id = "rbxassetid://9112852671", Volume = 0.35, Looped = true, Group = "Ambience" },
	amb_weather_SoulTide = { Id = "rbxassetid://9114625552", Volume = 0.3, Looped = true, Group = "Ambience" },
	-- the wave 5 worlds' storms reuse the beds above (swap for their own when picked)
	amb_weather_Squall = { Id = "rbxassetid://9120016022", Volume = 0.4, Looped = true, Group = "Ambience" },
	amb_weather_Brimstone = { Id = "rbxassetid://81404060588532", Volume = 0.3, Looped = true, Group = "Ambience" },
	amb_weather_SoulStorm = { Id = "rbxassetid://9114625552", Volume = 0.38, Looped = true, Group = "Ambience" },
	amb_weather_Ashfall = { Id = "rbxassetid://81404060588532", Volume = 0.22, Looped = true, Group = "Ambience" },
	amb_weather_Eclipse = { Id = "rbxassetid://9120021267", Volume = 0.25, Looped = true, Group = "Ambience" },
	amb_weather_Snowfall = { Id = "rbxassetid://81404060588532", Volume = 0.12, Looped = true, Group = "Ambience" }, -- soft wind
	amb_weather_Blizzard = { Id = "rbxassetid://81404060588532", Volume = 0.42, Looped = true, Group = "Ambience" }, -- howling wind
	amb_weather_Riftstorm = { Id = "rbxassetid://9120018861", Volume = 0.3, Looped = true, Group = "Ambience" }, -- rolling thunder
	amb_night_Outskirts = { Id = "rbxassetid://9112764040", Volume = 0.22, Looped = true, Group = "Ambience" },
	amb_night_Yomi = { Id = "rbxassetid://9117114084", Volume = 0.22, Looped = true, Group = "Ambience" },
	amb_night_Olympus = { Id = "rbxassetid://9112764040", Volume = 0.16, Looped = true, Group = "Ambience" },
	amb_night_Labyrinth = { Id = "rbxassetid://9117114084", Volume = 0.18, Looped = true, Group = "Ambience" },
	amb_night_Asphodel = { Id = "rbxassetid://9112764040", Volume = 0.16, Looped = true, Group = "Ambience" },
}
-- stylua: ignore end

-- Realm 1 mobs (Mobs.lua keys; a boss reusing a body falls back to its BodyOf): hurt / death voices and one
-- attack sound per attack Kind (Melee / Projectile / Dash / Slam / Shockwave / Summon).
Sounds.Mobs = {
	sand_wraith = { Hurt = "mob_sand_wraith_hurt", Death = "mob_sand_wraith_death", Melee = "atk_slash" },
	anubite_jackal = { Hurt = "mob_anubite_jackal_hurt", Death = "mob_anubite_jackal_death", Melee = "atk_bite" },
	mummified_priest = { Hurt = "mob_mummified_priest_hurt", Death = "mob_mummified_priest_death", Melee = "atk_slash", Projectile = "atk_orb" },
	ammit_hound = { Hurt = "mob_ammit_hound_hurt", Death = "mob_ammit_hound_death", Melee = "atk_bite", Dash = "atk_lunge" },
	serpopard = { Hurt = "mob_serpopard_hurt", Death = "mob_serpopard_death", Melee = "atk_claw", Dash = "atk_lunge" },
	golem = { Hurt = "mob_golem_hurt", Death = "mob_golem_death", Melee = "atk_smash", Slam = "atk_slam", Roar = "mob_golem_roar" },
	golem_warden = {
		Hurt = "mob_golem_hurt",
		Death = "mob_golem_death",
		Melee = "atk_smash",
		Slam = "boss_slam",
		Shockwave = "boss_slam",
		Summon = "boss_roar",
		Roar = "boss_roar",
	},
}
-- Any other mob: generic sounds by attack Kind.
Sounds.MobDefaults = {
	Melee = "atk_slash",
	Projectile = "atk_orb",
	Dash = "atk_lunge",
	Slam = "atk_slam",
	Shockwave = "boss_slam",
	Summon = "mob_golem_roar",
}

-- Each champion's element: the cast sound for its spells (cast_<element>).
Sounds.ChampionElement = {
	Vex = "arcane",
	Bront = "earth",
	Nyx = "shadow",
	Liora = "poison",
	Korrin = "fire",
	Thessa = "lightning",
	Maren = "water",
	Mammon = "gold",
	Plutus = "gold",
	Ostra = "holy",
	Ariadne = "arcane",
	Oren = "shadow",
	Khepri = "earth",
	Skadi = "frost",
	Lyra = "arcane",
	Tamamo = "fire",
}
-- Champions whose physical melee is a heavy swing.
Sounds.HeavyMelee = { Bront = true, Khepri = true, Korrin = true, Mammon = true, Plutus = true }

-- Explicit cast sounds that beat the rules in CastFor (ability id -> sound name; false = silent).
Sounds.AbilityCast = {
	MendingFlask = "cast_heal",
	PurifyingFlash = "cast_holy",
	Earthshatter = "cast_earth",
	SeismicCleave = "cast_earth",
	Shatterquake = "cast_earth",
	Sinkhole = "cast_earth",
	RollingSun = "cast_earth",
	Eruption = "cast_fire",
	BlazeRush = "cast_fire",
	StormWall = "cast_lightning",
	Thunderhead = "cast_lightning",
	HighTide = "cast_water",
	Whirlpool = "cast_water",
	Nightfall = "cast_shadow",
	Fimbulwinter = "cast_frost",
	MidasHoard = "cast_gold",
	GildedPyre = "cast_gold",
	OstraRay = false, -- a held beam: its own loop would be better than a cast sting every tick
}

-- ability id -> champion id (from the champion kits; abilities only reached through combos have none)
local championOf: { [string]: string } = {}
for championId, champion in ChampionDefinitions do
	if type(champion) == "table" and type(champion.Abilities) == "table" then
		for _, abilityId in champion.Abilities do
			if championOf[abilityId] == nil then
				championOf[abilityId] = championId
			end
		end
	end
end

local function isPlaceholder(id: any): boolean
	return type(id) ~= "string" or id == "" or id == Sounds.Placeholder or id == "rbxassetid://"
end

-- The entry to play for `name` with its Id resolved through Alias / Fallback, or nil when it has no uploaded
-- file (callers treat nil as silence).
function Sounds.Resolve(name: string?): { [string]: any }?
	if type(name) ~= "string" then
		return nil
	end
	local entry = Sounds.Registry[name]
	local depth = 0
	while entry and depth < 4 do
		depth += 1
		local id = entry.Id
		if entry.Alias then
			local base = Sounds.Registry[entry.Alias]
			id = base and base.Id
		end
		if not isPlaceholder(id) then
			if id == entry.Id then
				return entry
			end
			local resolved = table.clone(entry)
			resolved.Id = id
			return resolved
		end
		entry = entry.Fallback and Sounds.Registry[entry.Fallback] or nil
	end
	return nil
end

function Sounds.Has(name: string?): boolean
	return Sounds.Resolve(name) ~= nil
end

-- The sound for a mob event: role "Hurt" | "Death" | "Roar" | an attack Kind. mobId is the Mobs.lua key,
-- bodyOf the body it reuses (a boss), either may be nil.
function Sounds.ForMob(mobId: string?, bodyOf: string?, role: string): string?
	local own = mobId and Sounds.Mobs[mobId]
	local body = bodyOf and Sounds.Mobs[bodyOf]
	return (own and own[role]) or (body and body[role]) or Sounds.MobDefaults[role]
end

-- The cast sound for an ability (championId: the caster's, for abilities outside the kit slots).
function Sounds.CastFor(abilityId: string?, championId: string?): string?
	if type(abilityId) ~= "string" then
		return nil
	end
	local explicit = Sounds.AbilityCast[abilityId]
	if explicit == false then
		return nil
	elseif type(explicit) == "string" then
		return explicit
	end
	local definition = AbilityDefinitions[abilityId]
	if not definition then
		return nil
	end
	local champion = championOf[abilityId] or championId
	local element = champion and Sounds.ChampionElement[champion]
	local targeting = definition.Targeting
	if targeting == "DirectionalDash" or targeting == "TargetedDash" then
		return "cast_dash"
	elseif targeting == "Counter" or targeting == "Barrier" then
		return "cast_shield"
	elseif definition.Splash and definition.Splash.Heal then
		return "cast_heal"
	elseif targeting == "SelfBuff" and definition.SelfShield then
		return "cast_shield"
	elseif targeting == "SelfBuff" then
		return "cast_buff"
	end
	local physical = definition.DamageType == "Physical"
	if targeting == "Cone" and physical then
		return if champion and Sounds.HeavyMelee[champion] then "cast_swing_heavy" else "cast_swing"
	elseif targeting == "DirectionalProjectile" and physical then
		return "cast_throw"
	end
	if element then
		return "cast_" .. element
	end
	return if physical then "cast_swing" else "cast_arcane"
end

return Sounds
