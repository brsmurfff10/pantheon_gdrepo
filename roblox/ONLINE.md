# Pantheon Online: isometric action MMO-ARPG (design + build contract)

Status: wave 1 (foundation) built and smoke-tested in Studio, 2026-12-15 (see "Wave 1 status" at the end). This file is the contract between the pieces, like
`TRIALS.md`. Read it whole before touching code, then read `PORTING.md` (ground rules, engine APIs, Rojo naming) and
the parts of `TRIALS.md` your area touches. Working title: **Pantheon Online**.

## The game

A god's champion wakes in a shattered divine world. Players share a hub city and open-world zones, fight with the
existing skill-shot champion kits (action combat, never tab-target), level a character 1-60, chase loot, run
instanced dungeons (the Trials dungeons), and take on world bosses and Ascended-god raids. PvP lives on as the
Coliseum. Everything is seen from an **isometric camera** (45° yaw).

### Owner decisions (2026-12-15)
- **Champion = class.** A character is created as one champion and keeps that kit for life; progression (levels,
  talents, gear, legendaries) changes how the kit plays. An account has several character slots.
- **Trials become the dungeon + endgame layer:** Trials realms are the zones' instanced dungeons; an endless,
  timed "Trials ladder" is the endgame. Trials stays playable from the menu as it is today until that lands.
- **Monetisation:** cosmetics plus convenience (extra character slots, stash tabs). Never power.
- The Ascension mode (player-controlled god) stays ON HOLD.

### Core loop
Kill things in a zone → XP and loot (per player, instanced) → equip and salvage → push to harder zones, dungeons,
bosses → the endgame ladder, raids and seasons.

## Pillars (all waves)

| System | Summary | Wave |
|---|---|---|
| Profiles | Session-locked DataStore profile per account: characters, bags, stash, gold, settings | 1 |
| Items | Bases per slot, 6 rarities, affix pools with tiers by item level, seeded generator | 1 |
| Gear stats | Equipment → stat sheet → applied to the combatant (via BoonService's machinery) | 1 |
| Leveling | Levels 1-60, XP from kills, level power curve shared by players and mobs | 1 |
| Isometric camera + controls | 45° yaw in the world, camera-relative WASD, optional click-to-move | 1 |
| Zone 1 | "Sunscorched Outskirts": a town (safe zone, waypoint), mob camps lv 1-8, respawning | 1 |
| Core UI | Character select/create, inventory + character sheet, tooltips with compare, ground loot, XP bar | 1 |
| Quests + NPCs | Zone story quests, daily bounties, vendors, stash NPC | 2 |
| Hub city + more zones | Hub place, zones 2-3 (Yomi, Asphodel mob sets exist), dungeon entrances → Trials realms | 2 |
| Social | Parties across servers, chat, trading, guilds | 3 |
| Talents + legendaries | ~30-node tree per class; 2+ ability-changing legendaries per champion | 4 |
| Crafting | Salvage materials, reroll an affix, gems + sockets | 4 |
| Endgame | Trials ladder (timed, weekly board), world bosses, Ascended raids (8 players), auction house, Coliseum | 5 |
| Live | Cosmetics shop, seasons, analytics, mobile pass | 6 |

## Place topology (target; wave 1 runs everything in the one place)

```
Hub city place   (~40 players: trading, auction, guilds, Coliseum queue)
Zone places      (~25-30 per server, one place per zone)
Dungeon / raid   (reserved servers per party, TeleportService)
     ↕ session-locked profiles (DataStore)      ↕ MemoryStore: parties, LFG, auction, world-event timers
     ↕ MessagingService: cross-server chat, invites
```
- `Config.Online.PlaceRoles = { [placeId] = "Hub" | "Zone:<id>" | "Instance" }`; unknown place (Studio, the current
  place) = `"All"`: the arena lobby, Trials and the world all run in one server, as today.
- Never trust TeleportData; the profile is the only source of truth. Only the server creates, moves or destroys items.

## Data model

### Profile (DataStore `Online_v1`, key `u_<userId>`)
```lua
{
  Version = 1,
  Lock = { JobId = string, Time = number }?,        -- session lock (ProfileService only)
  MaxSlots = 4,                                     -- character slots (convenience purchases raise it)
  Characters = { [slot: number] = Character },      -- 1..MaxSlots, holes allowed
  Stash = { Tabs = 1, Items = { [index] = Item } }, -- 50 per tab, account-wide
  Gold = 0,                                         -- account-wide
  Cosmetics = {}, Settings = {},
  Created = os.time(), LastSeen = os.time(),
}
Character = {
  Id = string (GUID), ChampionId = string, Level = 1, Xp = 0,   -- Xp = progress into the current level
  Bag = { [index 1..40] = Item }, Equipment = { [EquipSlot] = Item },
  Zone = "Outskirts", Waypoint = "Outskirts_Town", Waypoints = { [id] = true },
  Quests = {}, Talents = {}, Played = 0, Created = os.time(),
}
```
Studio: memory-only unless `Config.Online.PersistInStudio` (as RatingService / ProgressService). A profile that failed
to load is never saved that session.

### Items
```lua
Item = {
  Guid = string,                -- HttpService:GenerateGUID(false); unique for life
  Base = string,                -- Shared/Online/ItemBases key, e.g. "bronze_helm"
  Slot = EquipSlot,             -- copied from the base
  Rarity = "Common"|"Magic"|"Rare"|"Legendary"|"Set"|"Mythic",
  ItemLevel = number,           -- 1..70, the source's level
  Implicit = { Id = string, Value = number }?,
  Affixes = { { Id = string, Tier = number, Value = number } },
  Legendary = string?,          -- Shared/Online/Legendaries key (Legendary / Set / Mythic)
  Seed = number,
}
EquipSlot = "Weapon" | "Offhand" | "Helm" | "Chest" | "Gloves" | "Boots" | "Belt" | "Amulet" | "Ring1" | "Ring2" | "Relic"
```
Rings use base slot `"Ring"` and equip into Ring1 / Ring2. The Weapon / Offhand bases are skins over the kit (a
champion's abilities don't change by weapon type); their implicit is their damage roll.

Affix counts: Common 0 (implicit only), Magic 1-2, Rare 3-4, Legendary 4 + a legendary power, Set 4 + set bonus
(wave 4), Mythic 5 (max tiers) + a legendary power. Drop weights (base, before magic find): Common 60, Magic 30,
Rare 8.5, Legendary 1.3, Set 0, Mythic 0.02. Wave 1 ships Common through Legendary; Mythic as a debug grant only.

### Stat sheet (the keys gear, levels and talents add up to)
Percentages are fractions (0.1 = 10%).

| Key | Meaning |
|---|---|
| `MaxHealth` | flat max health |
| `MaxHealthPct` | % max health |
| `Damage` | % all damage dealt |
| `DamageVsElites`, `DamageVsBosses` | % more damage against them |
| `CritChance`, `CritDamage` | crit chance (base 0.05), crit bonus (base 0.5) |
| `CooldownReduction` | % shorter cooldowns (cap 0.4) |
| `MoveSpeed` | % move speed (cap 0.3) |
| `Armor` | damage taken × 100/(100+Armor×k), k from Config.Online |
| `Lifesteal`, `Healing` | % of damage healed; % healing done and received |
| `GoldFind`, `MagicFind` | % more gold; % better rarity rolls |
| `Proc:<boonId>` | grants that Trials boon at the rarity in the affix (Burn, Chill, ChainLightning, ...): value = rarity index |

Legendary powers grant champion "Ability" boons (`Shared/Trials/Boons.lua`), e.g. Ostra's `SplitBeam`, so the champion
services' existing `BoonService.Has` hooks just work. Every champion gets them as Trials adds them.

### Level power curve (`Shared/Online/Leveling.lua`)
- `XpToNext(level) = floor(80 * level^1.65)`, cap 60.
- `Power(level) = 1 + 0.07 * (level - 1)`: players' health and damage ×Power(level); mobs of level L get
  HealthMult = DamageMult = Power(L) × Config.Online.MobPowerScale. Same-level fights feel like the PvP-tuned kits.
- Mob XP = `Mobs[id].Cost` (or 1) × 12 × Power(mobLevel), × (0.5 elite bonus ×4 elite, ×20 boss), scaled by level
  difference: full within ±3, −15%/level beyond (min 10%), +5%/level when the mob is higher (max +25%).
- Every player who dealt damage to a mob (or is within 60 studs and partied, wave 3) gets the full XP and their own
  loot roll ("tagging").

## Remote protocol

Remotes in `ReplicatedStorage.Remotes` (created by `Main.server.lua`): `OnlineEvent` (server → client, `(kind, data)`)
and `OnlineAction` (client → server, `(action, ...)`). OnlineAction is rate-limited per player (token bucket, 20/s burst
40); unknown actions are ignored so each service can listen for its own (as ProgressService does with TrialAction).

### OnlineEvent kinds
- `"Profile"` `{ MaxSlots, Characters = {{ Slot, Id, ChampionId, Level }}, ActiveSlot? , Gold }`
- `"Character"` `{ Slot, Id, ChampionId, Level, Xp, XpToNext, Gold, Stats = {[key]=number}, Power }`
- `"Inventory"` `{ BagSize, Bag = {[index]=Item}, Equipment = {[slot]=Item}, Gold }` (whole state on every change)
- `"Stash"` `{ Tabs, Items = {[index]=Item} }` (on open)
- `"LootDrop"` `{ Id, Kind = "Item"|"Gold", Item?, Amount?, Position }` (to the owner only), `"LootGone"` `{ Id }`
- `"XpGain"` `{ Amount, Position? }`, `"LevelUp"` `{ Level, Stats }`
- `"Zone"` `{ ZoneId, Name, LevelMin, LevelMax, Region = {Center, HalfSizeX, HalfSizeZ}, Waypoints = {{Id, Name, Position, Unlocked}}, SafeZones = {{Center, Radius}} }`
- `"WorldState"` `{ InWorld: boolean, ZoneId? }`
- `"Toast"` `{ Text, Kind = "Info"|"Warn"|"Loot"|"Level" }`

### OnlineAction
`("GetState")`, `("CreateCharacter", championId)`, `("DeleteCharacter", slot, typedChampionName)`,
`("EnterWorld", slot)`, `("LeaveWorld")`, `("Pickup", lootId)`, `("Equip", bagIndex, ringSlot?)`,
`("Unequip", equipSlot)`, `("MoveItem", fromIndex, toIndex)`, `("Salvage", bagIndex)`, `("SortBag")`,
`("UseWaypoint", waypointId)`, `("OpenStash")`, `("StashMove", "BagToStash"|"StashToBag", index)`.
Debug (Studio only): `("DebugGrantItem", rarity?, slot?)`, `("DebugAddXp", n)`.

Player attributes (server-set): `InWorld` (bool), `OnlineSlot`, `OnlineLevel`, `OnlineZone`.

## Server architecture (`ServerScriptService/Services/Online/`)

| Module | Owns |
|---|---|
| `OnlineNet.lua` | The two remotes, `Fire(player, kind, data)`, `FireAll`, `On(action, fn(player, ...))` dispatch with the rate limit. Every Online service uses it. |
| `ProfileService.lua` | Load/lock/save/release profiles (UpdateAsync lock: steal if stale > 300 s; autosave 120 s; BindToClose), `Get(player)`, `Active(player) -> Character?`, `MarkDirty`, character create/delete/select. Fires `Profile` / `Character`. Signals `Loaded`, `ActiveChanged`. |
| `InventoryService.lua` | Bag/equipment/stash operations, all validated server-side (`Equip`, `Unequip`, `Move`, `Salvage` → gold, `Sort`, `Give(player, item) -> bool`), audit log of item moves (in-memory ring + `print` in Studio). Fires `Inventory`. Signal `EquipmentChanged(player)`. |
| `ItemService.lua` | Thin server wrapper over `Shared/Online/ItemGen` (GUIDs, seeds) and `RollDrop(sourceLevel, opts) -> Item?`. |
| `LootService.lua` | Per-player loot on mob death (tag table from `CombatService.DamagedListeners`), gold piles, ground loot table (`Id -> {Owner, Item/Gold, Position, Expires = 120 s}`), auto-pickup of gold within 6 studs, `Pickup` validated within 14 studs. |
| `ProgressionService.lua` | XP awards (`MobService.Died`), levels, `LevelUp`, the level part of the stat sheet. |
| `GearStatService.lua` | Builds each in-world character's stat sheet (level + equipment) and applies it: through `BoonService` (see below), max health, crits (`CombatService.DamageFilters`), armor (incoming filter), cooldowns (`CooldownService.DurationFilters`), move speed. Re-applies on `EquipmentChanged`, `LevelUp`, respawn. Fires `Character.Stats`. |
| `WorldService.lua` | Zones: builds the zone from `Shared/Online/Zones/<Id>.lua`, spawns players into it (`EnterWorld`), respawn at the last waypoint 5 s after death, waypoints, safe zones (mobs never enter; no damage), mob camps (spawn, leash, respawn timers), mob levels, `LeaveWorld` back to the lobby. Fires `Zone` / `WorldState`. |

### Engine integration (must hold; keep each change small, backward-compatible and guarded)
- **BoonService gear source.** Add `BoonService.SetGear(player, championId, { Boons = {[boonId] = rarity}, Stats =
  {[key] = number} })` / `ClearGear(player)`: a second, additive layer next to run boons, so procs and ability
  boons from gear reuse every existing hook. With no gear and no run, everything stays a no-op (VS AI, practice and
  ranked are unchanged).
- **MobService.** New Spawn opts: `Level` (sets attribute `MobLevel`), `Leash = { Center, Radius }` (return home and
  heal when pulled past it), `World = true` (attribute `World`; not part of any run). `MobService.Died` already fires
  with `runId = nil` for these.
- **Regions.** The zone's region is a Config.Arena-shaped table (Center, HalfSizeX, HalfSizeZ, FloorY, CornerCut = 0)
  for MovementValidationService.Track, MobService and BotService. **Walkable ground is flat at the zone's FloorY**:
  MobService moves mobs on a flat floor, so height only appears in impassable cliffs, walls, rocks and decor.
- **Collision.** The zone's collision folder carries the CollectionService tag ArenaQuery reads (`TRIALS_TAG` in
  `Shared/Util/ArenaQuery.lua`) so projectiles, dashes and mob sweeps see its walls.
- **Location.** The world lives in `Workspace.World.<ZoneId>`, origin `Config.Online.WorldOrigin = (-6000, 0, 0)`, clear
  of the arena (0,0) and Trials run slots (X ≥ 2000).
- **Characters.** Entering the world follows MatchService's VS AI pattern (`TeamService.Set(player, "World")`,
  `player:SetAttribute("ChampionId")`, `LoadCharacter`, `CharacterService.MatchCharacterReady`); players in the world
  are all on team `"World"` (PvE: no friendly fire; mobs are team `"Mobs"`). While `InWorld`, MatchService and
  TrialService must not grab the player (and the reverse: a player in a match or run can't EnterWorld).

## Client (`StarterPlayerScripts/Controllers/Online/`)

| Module | Owns |
|---|---|
| `OnlineClient.lua` | Listens to OnlineEvent, keeps the latest state (Profile, Character, Inventory, Zone, WorldState), exposes `Get(kind)`, `Changed` signal, `Send(action, ...)`. All other Online controllers read through it. |
| `CharacterSelect.lua` | The ADVENTURE screen: character slots (champion portrait, level), create (champion picker, reuses the MainMenu picker look), delete (type the champion name), Enter World. |
| `InventoryUi.lua` | `I` inventory (bag grid 8×5, paper doll with the 11 slots, gold), `C` character sheet (stat sheet), drag/drop or click to equip, right-click salvage with confirm for Rare+, sort; stash panel. |
| `ItemTooltip.lua` | Rarity-coloured tooltip: name (generated: prefix/suffix for Magic, two-word for Rare, unique for Legendary), base, item level, implicit, affixes (tier pips), legendary power, compare against the equipped item (green/red deltas). Shared by every panel. |
| `LootController.lua` | Ground loot: rarity-coloured beam pillar + label (Legendary: orange beam + sound + screen ping), gold piles, hold `Alt` to show all labels, click a label to pick it up, `Z` picks up the nearest. |
| `WorldHud.lua` | XP bar under the ability bar, level badge, zone name banner on enter, level-up burst, toast feed, waypoint map (`M` in the world; the menu stays on `Escape`). |

Rarity colours: Common `#C8C8C8`, Magic `#5A8CFF`, Rare `#F2D14C`, Legendary `#FF8A1E`, Set `#3DDC6E`, Mythic `#E04CFF`.

### Camera and controls
- `Config.Camera.WorldYaw = 45` (degrees). CameraController uses it while the local player's `InWorld` attribute is
  true and yaw 0 elsewhere (arena, lobby, Trials), easing between them over 0.4 s. Pitch stays (Height/BackOffset).
- Projection: perspective with a narrowed FOV (about 25-30) and the camera pulled back to match today's framing, for a
  near-isometric look. Roblox's orthographic camera (`Camera.ProjectionType = Orthographic`, `OrthographicSize`) is a
  Studio beta that published games can't use yet (checked 2026-12-15), so it's only behind
  `Config.Camera.WorldOrthographic = false` for Studio tests; flip it when it ships.
- InputController's WASD becomes camera-relative (rotate by the current camera yaw). AimController / cursor rays
  already pick the floor in world space; verify. MobileControls' stick likewise. DungeonController's wall fading
  must not assume yaw 0 (use the camera's position).
- **Click-to-move** (setting `ControlScheme = "Action" | "Click"`, default Action): in Click mode, holding LMB on
  the ground moves toward the cursor (direct line, PathfindingService when blocked), LMB on an enemy uses Primary
  toward it, RMB stays Secondary, and abilities stay on Q/E/R/Space. Action mode is today's WASD + LMB/RMB.
- New keys: `I` inventory, `C` character sheet, `Z` pick up, `Alt` (hold) loot labels; add them to
  `Keybinds.Reserved`.

## Zone 1: Sunscorched Outskirts (`Shared/Online/Zones/Outskirts.lua`)
The desert edge outside the Necropolis, about 1100 × 900 studs, level 1-8, built from Roblox Terrain (sand, sandstone,
rock cliffs for the boundary) plus the Necropolis dungeon kit pieces (`ReplicatedStorage.VfxMeshes.Dungeon.Necropolis`)
for ruins, pillars and braziers (greybox parts when the kit isn't imported).
- **Helios' Rest** (town, safe zone, waypoint, start point): a walled oasis with a stash marker, vendor markers (wave 2),
  braziers, palms.
- Camps (level, mobs from `Shared/Trials/Mobs.lua`): Dune Fringe (1-2: sand_wraith, anubite_jackal), Jackal Ravine
  (2-4: anubite_jackal packs, serpopard), Priests' Causeway (3-5: mummified_priest, sand_wraith), Hound Flats (4-6:
  ammit_hound, serpopard), Broken Colossi (6-8: golem, ammit_hound, elites). 2 more waypoints. A zone boss arena
  ("The Sunken Warden", golem_warden, level 8, 10 min respawn) and the Necropolis gate (dungeon entrance marker,
  wired in wave 2).
- Camp format: `{ Id, Name, Center, Radius, Level = {min, max}, Mobs = {{ mobId, weight }}, Count, Packs?,
  EliteChance, Respawn = seconds }`. Zone module also has `Region`, `FloorY`, `Waypoints`, `SafeZones`, `Terrain` (a list
  of fill shapes and materials), `Props` (kit piece instances) and `Collision` boxes.

## Zones 2-3 and multi-zone travel (wave 2, builder F)
- **Placement**: `Shared/Online/Zones/Index.lua` lists the zones (`Zones`, travel order) and their `Offsets`: a zone's
  origin is `Config.Online.WorldOrigin` + `Offsets[id]` (4000 studs apart on -X: Outskirts at -6000, Yomi -10000,
  Asphodel -14000; never near the arena, the Trials slots or each other). Each zone builds on first entry.
- **Travel**: the hero's saved `Zone` / `Waypoint` decide where `EnterWorld` puts them. `UseWaypoint(id)` reaches any
  unlocked waypoint of any zone (out of combat); another zone's is a zone switch (`OnlineZone` attribute, `Zone` event,
  movement region, respawn point and camps all follow). Walking into a zone module's `Exits` box (marked by a
  `ZoneExit` prop: two stelae and a glowing threshold) goes to the connected zone's `Entries[fromZone]` point. A zone's
  first waypoint unlocks on arrival. Under-level arrivals get a warning toast only. `WorldService.ZoneList(player?)` and
  the `Zone` event's `Zones = {{Id, Name, Level, LevelMin, LevelMax, Discovered, Current, Waypoints}}` (plus `Exits`)
  feed maps and travel lists; `WorldService.TravelTo(player, zoneId, waypointId?)` is scripted travel.
- **Links**: Outskirts east pass (z -112) ↔ Lantern Road west pass; Lantern Road north pass ↔ Asphodel south road.
- **Zone 2: The Lantern Road** (`Zones/Yomi.lua`, level 8-16): a misty mountain pass at dusk. Shrine town **Kagerō
  Rest** (west; safe zone, waypoint, stash, swordsmith + armorer), a cobbled road of torii and stone lanterns east and
  north over a mountain stream (Moonbridge waypoint) to the **Thousand Lantern Pass** waypoint. Camps: Kappa Shallows
  (8-10 kappa, tengu), Tengu Crags (9-11 tengu, kamaitachi), Silk Hollow (11-13 jorogumo in a bamboo ring), Restless
  Graves (12-14 jiangshi, kamaitachi), Oni Steps (14-16 oni, jiangshi, tengu; elites). Boss: Shuten-dōji in his sake
  hall (level 16). Gate: the Yomi Shrine (Yomi realm) under the north cliffs.
- **Zone 3: Fields of Asphodel** (`Zones/Asphodel.lua`, level 16-24): pale asphodel meadows under a silver-teal haze,
  a black river with ferry docks and three marble bridges, broken temples and cypresses. Temple town **Lethe's
  Landing** (south-west; safe zone, waypoint, stash, weaponsmith + armorer), Ferryman's Crossing and Temple of the Pale
  Queen waypoints. Camps: Shade Meadow (16-18), Hoplite Barrows (17-19), Furies' Rise (19-21), Whelp Kennels (20-22),
  Sorrowing Colonnade (22-24, elites). Boss: Cerberus in his court (level 24). Gate: Asphodel Depths (Asphodel realm).
- **Zone module extras** (all optional): `Theme` ("Yomi" / "Asphodel": themed waypoint, bridge and exit props), `Kit`
  (`Kit_<name>` pieces, default Necropolis), `MaxLights`, `Greybox` / `ClutterColors` (stand-in and clutter colours),
  `WaterColor` / `WaterTransparency` / `WaterReflectance` / `WaterWaveSize` / `WaterWaveSpeed`, `Exits`, `Entries`,
  `Roads` / `Rivers` (polylines, for map painting). New procedural props: Torii, StoneLantern, PaperLantern,
  LanternLine, Cedar, Maple, Bamboo, Shrine, House, Cocoon, DeadTree, YomiGate, Column, Temple, Cypress, Ferry, Dock,
  AsphodelGate, ZoneExit; clutter Fern, Leaves, Flowers.
- **Look**: terrain colours and water are global in Roblox, so the client applies its zone's `MaterialColors` and water
  (`DungeonLighting.Enter(zoneId, "world")`, defaults restored for what a zone doesn't list); the server sets them only
  while one zone is in use. Lighting presets `LanternRoad` (blue-violet dusk, warm lantern accents) and
  `AsphodelFields` (cold silver-teal haze) are used for the world owner of zones "Yomi" / "Asphodel"; the Trials realm
  presets of the same names are untouched.

## Wave 1 ownership (parallel builders; don't edit outside your area)

1. **Profiles + inventory + progression (server):** `Services/Online/{OnlineNet,ProfileService,InventoryService,ProgressionService}.lua`,
   `Shared/Online/Leveling.lua`, `Config.Online` (whole table; others ask for keys in their report).
2. **Items + loot + gear stats:** `Shared/Online/{ItemBases,Affixes,Rarities,Legendaries,ItemGen,ItemNames,StatSheet}.lua`,
   `Services/Online/{ItemService,LootService,GearStatService}.lua`, the `BoonService.SetGear` layer.
   `StatSheet.lua` = shared pure functions: `FromItem(item)`, `Sum(sheets)`, `Describe(key, value) -> string`.
3. **World + zone 1 (server):** `Services/Online/WorldService.lua`, `Shared/Online/Zones/*`, the MobService opts
   (Level / Leash / World), ArenaQuery / MovementValidation / BotService / SpawnService region hooks, and the
   MatchService / TrialService "InWorld" guards (one-line, guarded).
4. **Camera + controls (client):** `CameraController.lua`, `InputController.lua`, `AimController.lua`,
   `MobileControls.lua`, `Shared/Keybinds.lua`, `DungeonController.lua` (fade only), new
   `Controllers/Online/ClickToMove.lua`, the ControlScheme setting in `SettingsService` + the settings menu.
5. **Online UI (client):** every module in the Client table above except ClickToMove, the ADVENTURE entry in
   `MainMenuController.lua`, and in-world hiding of arena-only HUD bits.

`Main.server.lua` and `ClientMain.client.lua` wiring is done by the coordinating session (already added: the
`Online/*` services start, optional, in the order OnlineNet, ProfileService, ItemService, InventoryService,
ProgressionService, GearStatService, LootService, WorldService; client modules start via `startOnline("<Name>")`
in the order OnlineClient, WorldHud, ItemTooltip, InventoryUi, LootController, CharacterSelect, ClickToMove).
Each server module may expose `Start()`; each client module must expose `Start()`. Cross-service calls are lazy
`require`s and must tolerate the other module being missing or erroring (pcall + warn once), so parallel builders
can land in any order. Sub-tasks don't use the Roblox Studio MCP tools; the coordinating session playtests.

## Later waves (sketch; detailed when they start)
- **Wave 2: world content.** NPCs (vendor: buy/sell/gamble; stash keeper; quest givers), quest system (kill / collect /
  reach / dungeon; zone story chain), daily bounties, the Necropolis gate → a Trials dungeon run at the party's level
  with item loot instead of obols, zone 2 (Yomi) and 3 (Asphodel), the hub city, gear changing the toon body look.
- **Wave 3: multi-place + social.** PlaceRoles, TeleportService flow, parties (Roblox's Party API `Player.PartyId` /
  SocialService first, MemoryStore for our own LFG), cross-server chat and
  whispers (MessagingService), trading window (atomic swap, both confirm), guilds.
- **Wave 4: build depth.** Talent trees, legendary powers for all champions, set items, crafting, gems.
- **Wave 5: endgame.** Trials ladder with weekly leaderboard, world bosses on schedules, Ascended Ostra raid, the
  auction house, the Coliseum (ranked arena from the hub), Paragon.
- **Wave 6: live.** ConfigService for live drop rates / events / A-B tests, cosmetics + convenience shop, seasons, analytics (AnalyticsService funnels), mobile UI pass.

## Wave 1 status (2026-12-15)
Verified in a Studio playtest through the real remotes: profile load (memory), character create, EnterWorld (zone built
in ~1 s, boss spawned), LeaveWorld back to the lobby, debug item grants of every rarity, Equip into Weapon/Ring1, stats
in `Character.Stats` (affixes + legendary boon), DebugAddXp → level 5 (health scaled), death → respawn at Helios' Rest,
killing Dune Fringe wraiths → XP and a Magic item drop with its beam. Clean server/client console.

Zone art pass (2026-12-15), reviewed from Edit-mode previews (build the zone in Edit, move the real editor camera
there first: terrain detail streams round the editor camera; Play-mode captures render the 3D view black):
- Low sandstone town walls (the kit's tall walls have dark void caps meant for dungeons).
- Backdrop ring of massifs, spires and far dunes past the playable edge (`ClearSize` covers it); the far ground is
  filled FIRST so it never buries the oasis.
- `FloorY = 2`: Roblox draws a solid voxel layer's surface half a voxel above its top, so ground at local 0 renders at 2.
- Zone `MaterialColors` (warm desert palette), `LightScale` (kit torches dimmed under the sun), `Scatter` clutter
  (WorldService `Rock` / `Shrub` / `Bones` / `Tuft`, non-colliding).
- Desert lighting: DungeonLighting preset `Outskirts`, owner "world", applied by `Controllers/Online/WorldLighting`.
Not yet checked by eye: the inventory / tooltip / character select screens, click-to-move.

Open follow-ups:
- Heals and shields don't scale with level power (healers fall behind): scale them with `Leveling.Power`.
- Wounds are on for in-world characters; turn them off in the world.
- Safe zones also stop players inside them from damaging mobs (keep?).
- `golem_warden` world-boss health is Trials-tuned; Hasted/Vampiric elite auras don't reach world mobs.
- Click-to-attack fires charged/held Primaries (Skadi's Javelin) uncharged.
- XP and loot keep separate mob tag tables (same rules); merge later.

# Overhaul: the Godforged (wave 2, started 2026-12-15)

The owner's notes after playing wave 1: ability icons need real pictures; no menu music in the world; the map UI
must be much better; **no "characters"**: one hero with **ability customization**; overhaul everything, take the
time, build the entire game. This section supersedes "Owner decisions: Champion = class" and the character slots.

## The hero
- One hero per account (`profile.Hero`, migrated from the highest-level wave-1 character; `Characters` is dropped).
  The hero has a **Vessel** = a champion's body (appearance + it unlocks that champion's *signature* abilities).
  The Vessel is stored as `Hero.ChampionId` (so every system that reads ChampionId keeps working) and can be changed
  for free at Helios' Rest's shrine (and anywhere in Studio). First entry: pick a starting Vessel (its kit is your
  first loadout) and a hero name (TextService-filtered; optional, defaults to the Roblox name).
- `ProfileService.Active(player)` returns the hero (same fields as a wave-1 Character plus the ones below), so
  inventory, progression, gear and world code keep working; `SetActive(player, slot?)` ignores the slot.
- New hero fields: `Name`, `Loadout = {[slot] = abilityId}`, `Abilities = {[abilityId] = {Rank}}` (unlocked),
  `Runes = {[runeId] = count}`, `Sockets = {[abilityId] = {runeId?, runeId?}}`, `Essence` (currency), `Quests`,
  `Discovered = {[zoneId] = {cell indices}}` (map fog), `Npcs = {}` (dialog flags), `Unlocks = {}`.

## Ability customization
- **The Codex** (`Shared/Online/Codex.lua`): every ability in AbilityDefinitions with its **group** (from the kit slot
  it comes from): Primary → Primary; Secondary → Secondary; Q and E → **Skill** (fits Q or E); R → **Ultimate**;
  Space → **Mobility**. Plus `Signature = true` for abilities that need their champion's own machinery (resources,
  stances, summons tied to that champion: decided by an audit of the champion services) → usable only with that
  Vessel. Plus `Unlock` (how it's earned), `Tier` and `Lore`.
- **Slots unlock by level**: Primary, Secondary, Mobility at 1; Q at 2; E at 4; R (Ultimate) at 6.
- **Earning abilities**: the starting Vessel's kit; **Echoes** (ability-unlock drops: rare from elites, guaranteed from
  bosses and some quests; an Echo of an ability you have becomes Essence); buying at the **Oracle** NPC (gold +
  Essence); quest rewards.
- **Ranks 1-10** per ability (Oracle: gold + Essence): +7% damage/healing and -1.5% cooldown per rank above 1.
- **Runes**: each equipped ability has 1 rune socket (2 from rank 5). Runes are stackable drops; generic runes
  (Fury: +20% this ability's damage; Swiftness: -15% its cooldown; Leech: 8% of its damage healed; Ember / Frost /
  Storm: its hits Burn / Chill / chain lightning; Echo: 15% chance to refund its cooldown) and the champion
  "Ability" boons from Shared/Trials/Boons.lua as **signature runes** for that ability (Ostra SplitBeam on RayOfDawn...).
  Rune effects are keyed by AbilityId (damage filters, cooldown filters, BoonService gear layer for the ability boons).
- **Engine rule**: the ability in a slot comes from `Shared/Loadout.lua` (`Loadout.AbilityId(model, slot)`: the model
  attribute `Ability_<Slot>` if set, else the champion kit). LoadoutService sets the attributes on the hero's character
  while InWorld (and in Online dungeon runs). Arena / VS AI / practice / Trials / bots never set them: unchanged.

## Presentation
- **Icons**: every ability, item base, rune, currency and map marker gets a painted icon (Python-painted PNGs in
  `roblox/assets/icons/`, uploaded by the coordinator; ids in generated `Shared/Icons.lua`; `Controllers/Online/IconKit`
  draws an ImageLabel with the old glyph as fallback while an id is missing). The ability bar uses them everywhere.
- **Music**: the menu track never plays InWorld; the world has its own music/ambience channel state (silence + zone
  ambience until world tracks are uploaded); fights in the world may switch to combat music when one exists.
- **Map**: a painted parchment map per zone (`roblox/assets/maps/<Zone>.png`, rendered from the zone module data),
  a world map screen (M: pan/zoom, legend, waypoints with travel, camps with level ranges, boss status/timer, quest
  markers, the gate, fog of war over undiscovered cells, zone tabs) and a corner **minimap** (rotates with the 45°
  camera, shows nearby mobs/loot/NPCs/quest targets).

## Content
- **NPCs** in Helios' Rest (and each zone's town): the Oracle (abilities: buy, rank up, runes, Vessel change), a
  Merchant (buy/sell/gamble items), the Stash keeper, quest givers. Dialog UI with portraits (icons).
- **Quests**: a zone story chain per zone (kill / collect / explore / boss / dungeon steps, rewards: XP, gold, items,
  Echoes, Essence, runes), daily bounties at a board, a quest tracker on the HUD, map markers.
- **Dungeons**: the Necropolis gate opens an **Online dungeon run**: a Trials dungeon for the party with the hero's
  loadout, gear and level, item + Echo loot, XP, and the realm boss; back to the gate at the end.
- **More zones**: zone 2 "The Lantern Road" (Yomi, level 8-16) and zone 3 "Fields of Asphodel" (level 16-24), each with
  a town, camps, waypoints, a zone boss and a dungeon gate (their Trials realms), travel between zones by waypoint.

## Wave 2 ownership (parallel builders; don't edit outside your area)
| Builder | Owns |
|---|---|
| A1 Hero + loadout (server) | `Services/Online/ProfileService.lua` (hero model + migration), new `Services/Online/LoadoutService.lua`, new `Shared/Online/{Codex,Runes}.lua`, every server read of a champion kit → `Shared/Loadout` (`AbilityService`, `BotService`, `Champions/*Service`, `Trials/BoonService`), the signature audit, ranks / runes effects, Echo + rune drops (small hook in `LootService`) |
| A2 Hero UI (client) | replace `Online/CharacterSelect.lua` with `Online/HeroSetup.lua` (first-time Vessel + name), new `Online/AbilitiesUi.lua` (Codex, loadout, ranks, runes, Vessel), every client read of a champion kit → `Shared/Loadout` (`HudController`, `AbilityController`, `EffectsController`, `MobileControls`, `ClickToMove`, `LobbyController`, `MainMenuController`, `Trials/TutorialController`), HUD icon images via IconKit |
| B Icons | `roblox/tools/icons/` (painter), `roblox/assets/icons/`, `Shared/Icons.lua` (generator output), new `Online/IconKit.lua`, the item-icon function in `Online/OnlineUi.lua` |
| C Map | `roblox/tools/map/` (painter), `roblox/assets/maps/`, new `Online/MapUi.lua` + `Online/Minimap.lua`, the old map removed from `Online/WorldHud.lua`, new `Services/Online/DiscoveryService.lua` (fog of war) |
| E1 NPCs + quests + vendors | new `Services/Online/{NpcService,QuestService,VendorService}.lua`, `Shared/Online/{Npcs,Quests,Vendors}.lua`, new `Online/{DialogUi,QuestUi,VendorUi}.lua` |
| E2 Online dungeons | new `Services/Online/DungeonGateService.lua`, the Online-run hooks in `Trials/TrialService.lua` / `Trials/MobService.lua` (guarded, minimal) |
| F Zones 2-3 + multi-zone | `Services/Online/WorldService.lua` (multi-zone origins, cross-zone waypoints), `Shared/Online/Zones/*` (new Yomi + Asphodel zones), `Trials/DungeonLighting.lua` presets for them |
| Coordinator | `Main.server.lua`, `ClientMain.client.lua`, `Config.lua` keys, `SoundController` music, uploads, Studio review |

Shared contracts for everyone: `Shared/Loadout.lua` (above), `ProfileService.Active(player)` = the hero,
`OnlineNet.On/Fire/Toast`, `InventoryService.Give/AddGold`, `Icons.Get(kind, id) -> string?` (rbxassetid or nil),
`IconKit.Image(props) / IconKit.Set(imageLabel, kind, id, fallbackText?)`. New OnlineEvent kinds and actions are
documented by their owner at the top of their module and in their report.

### Wave 2 status (2026-12-15 playtest)

Verified in Studio:
- Title screen: cinematic over the Outskirts, gold UI, HERO medallion with the painted portrait.
- Vessel screen: all 16 painted portraits.
- Hero creation, loadout and the locked Q/E/R slots.
- K abilities screen, M world map, F NPC dialog, quest accept and tracker.
- Dungeon gate into the Necropolis run.
- Travel to the Lantern Road and Asphodel.

Fixed during the pass:
- Glyphs that rendered as boxes.
- The map drawing under the menu bar, and the map closing when a dialog opens.
- The quest tracker growing without end.
- The world boss showing as the dungeon's boss bar.
- The Trials tutorial showing in Online runs.
- Lantern Road and Asphodel lighting too dark for the isometric camera.

Owner to-do: import `vfx/Roblox/Dungeon_Yomi.glb` and `Dungeon_Asphodel.glb` (Import 3D, as for Necropolis) into
`ReplicatedStorage.VfxMeshes.Dungeon.<Realm>`. Zones 2-3 use greybox kit pieces until then.

## Wave 3: the Living World (2026-12-15)

Goal: make the world feel alive, beautiful and social: characters that move like characters, a world with time, weather
and wildlife, other players you can group and trade with, public events that pull players together, and long-term toys
(mounts, titles, achievements).

Keys (Shared/Keybinds Reserved): X mount, B emote wheel, P party and social, J journal (achievements and titles).

| Stream | Owns (new unless noted) | Edits allowed |
|---|---|---|
| A Animation | Controllers/HeroAnimator.lua, Controllers/Online/EmoteUi.lua, NPC bodies in NpcView.lua | ToonBody.lua (hooks only), MobBody.lua (reactions), NpcView.lua |
| B Living world | Controllers/Online/AmbientLife.lua, Controllers/Online/Weather.lua, Services/Online/WorldClockService.lua | WorldLighting.lua, DungeonLighting.lua (world presets), SoundController.lua (weather and night ambience only) |
| C Social | Services/Online/PartyService.lua, TradeService.lua, Controllers/Online/Nameplates.lua, SocialUi.lua, TradeUi.lua | QuestService/ProgressionService (party credit hook only), TextChat setup |
| D World events | Services/Online/WorldEventService.lua, Controllers/Online/WorldEventUi.lua, Shared/Online/WorldEvents.lua | MobService (spawn hooks), LootService (participation rewards), MapKit markers |
| E Progression toys | Services/Online/MountService.lua, AchievementService.lua, Controllers/Online/MountController.lua, JournalUi.lua, Shared/Online/Mounts.lua, Achievements.lua | ProfileService (new saved fields), VendorService/Vendors (mount stock) |

Shared contracts:
- Player attribute `Title` (string, display text): set by E, drawn by C's nameplates.
- Player attribute `PartyId` (string): set by C, read by D (group credit) and E.
- Player attribute `Mounted` (bool): set by E; A plays a ride pose and B's footstep dust skips it.
- Player attribute `Emote` (string, id): set via A's emote remote; A animates every client's view of it.
- A signal per cast: A listens to the existing cast events, no new server work.
- Main.server.lua START_ORDER and ClientMain startOnline are edited only by the coordinator: each stream lists its
  modules in its report.

### Wave 3 status (2026-12-15 playtest)

Wired: EmoteService, WorldClockService, PartyService, TradeService, WorldEventService, MountService, AchievementService
(server); HeroAnimator, EmoteUi, WorldEventUi, Nameplates, SocialUi, TradeUi, MountController, JournalUi, Weather,
AmbientLife, Occluder (client). Clean console on start.

Verified in Studio (one player):
- Mounts: grant, summon, riding speed without rubber-banding, the strider visual.
- Daily reward and achievement toasts.
- Night and sandstorm in the Outskirts; Lantern Road at night in the rain.
- Dance emote; the journal (J); the Social panel (P).
- Fallen Star and Sandstorm Siege events: banner, tracker, map marker.
- Roof and wall fade (the new Occluder).

Fixed in integration:
- World and combat music listeners were inside `trial.Party` (since wave 2); moved into `SoundController.Start`.
- The event tracker sat under the ADVENTURE bar.
- Lantern Road nights were too dark.
- Achievement progress and the Skiff drop now come from world events; trades count too.

Not yet verified: parties, trades and nameplates (need a 2-player local server); event completion and rewards;
Asphodel at night; leaving a dungeon run with weather on.

## Wave 4: Worlds, Regions and Polish (2026-12-15)

The user asked for these changes:
- NPCs that don't look like Lego.
- Portals to other worlds.
- MMO-style level regions, where only certain mobs live in certain areas.
- Longer, intuitive questlines.
- Better lighting and atmosphere.
- A full settings menu: keybinds, sound and graphics.

| Stream | Owns | Edits allowed |
|---|---|---|
| NPC (coordinator) | generated R15 NPC avatars in ServerStorage/ReplicatedStorage `NpcAvatars.<NpcId>` | NpcView.lua, NpcService (body swap) |
| B Worlds & portals | Shared/Online/Zones/Olympus.lua, Zones/Frostveil.lua (or similar), Services/Online/PortalService.lua, Controllers/Online/PortalUi.lua | Zones/Index.lua, WorldService (new zone kinds/props), DungeonLighting (new world presets), Quests.lua/Npcs.lua (append the new worlds' own storyline and NPCs only), Mobs data (new tinted variants) |
| C Regions & scaling | Shared/Online/Regions.lua, Controllers/Online/RegionBanner.lua, mob nameplates (Controllers/Online/MobPlates.lua) | Zones/Outskirts/Yomi/Asphodel (Regions + camp tuning), WorldService (region lookup, camp spawning), Leveling.lua, ProgressionService (XP by level difference), MapUi/MapKit (region labels) |
| D Questlines & guidance | Controllers/Online/QuestGuide.lua (arrow and trail), quest markers over NPC heads | Quests.lua and Npcs.lua (Outskirts, Yomi and Asphodel content), QuestService, QuestUi, DialogUi |
| E Lighting & environment | Controllers/Online/Environment.lua (sky, clouds, post FX, terrain dressing) | DungeonLighting.lua, WorldLighting.lua, Weather.lua (looks only), WorldService terrain/material passes |
| F Settings menu | Controllers/SettingsUi.lua, Controllers/GraphicsSettings.lua (client), SettingsService (new saved fields) | MainMenuController / MenuController (entry points), SoundController (volume API), Keybinds.lua |

Contracts:
- **Regions** (C defines; B uses it for new worlds). Each zone data module gets
  `Regions = { { Id, Name, Center = Vector3 (zone-local), Radius, Levels = { min, max }, Theme? } }`.
  Every camp gets `Region = "<regionId>"`. `Shared/Online/Regions.lua` exposes `RegionAt(zoneId, localPos)`.
- **NPC looks.** Every NPC def gets `Look = "<one-sentence visual description for an avatar generator>"` and
  `Gender? = "male" | "female"`. The coordinator generates avatars from these and places them at `ReplicatedStorage.NpcAvatars.<NpcId>`.
  NpcView uses the avatar when present and falls back to the part figure.
- **GraphicsSettings** (F, client). `GraphicsSettings.Get(key)` and the `GraphicsSettings.Changed(key, value)` signal. Keys:
  - `Quality` ("Low" | "Medium" | "High" | "Ultra")
  - `Shadows`, `PostFX`, `Weather` (0..1 density), `AmbientLife` (bool), `Foliage` (0..1), `Bloom`
  - `Nameplates`, `DamageNumbers`, `ScreenShake`, `UiScale`

  The B (wave 3) Weather/AmbientLife modules, E's Environment and the Occluder read them.
- **Portals.** Player attribute `OnlineZone` (existing). New worlds join the zone index with offsets past -8000
  (e.g. -12000, -16000). Each world has `Kind = "World"` and `Portal = { RequiredLevel, Name, Blurb, Color }`.

### Wave 4 status (2026-12-15, playtest cut short by usage limit)

Wired: PortalService (server); GraphicsSettings (early), MobPlates, RegionBanner, Environment, PortalUi (client). QuestGuide and QuestMarkers start from QuestUi. NpcAvatars is hooked into NpcView.addAnchor.

Verified in Studio:
- NPC avatars: Oracle, Merchant, StashKeeper and Nebet, with idle and greet animations.
- Settings window (O).
- Region label on the minimap; con-coloured mob plates (they exist, but screen_capture can't render BillboardGuis).
- Quest offer queued after the daily reward; quest tracker with distance, guide trail and ring.
- Waygate world select; travel to Olympus and to Frostveil.

**Open bug: Frostveil renders washed-out white** (night). It wasn't fixed by Bloom, DoF, Atmosphere, the colour grade, Beams or particles. Lighting values are reset every frame by DungeonLighting/Environment. Next suspects: Environment DEFAULT_PROFILE sky/clouds for an unknown zone, the Frostveil terrain material colours (Snow/Glacier at full white under ColorShift_Top), and Lighting.Technology.

Still to do:
- **NPC avatars.**
  - Tamit and Merit generations were still running; Ibi, Sennu and every Yomi, Asphodel, Olympus and Frostveil NPC still need avatars (their Look sentences are in Npcs.lua).
  - Generate at most 2 at a time.
  - Store them as ReplicatedStorage.NpcAvatars.<NpcId>.
  - **Save the place**, or the stored avatars are lost.
- **Uploaded maps:** Olympus 122748938433954, Frostveil 132134030264648.
- **New zones** have no entries for WorldLighting LAMPS, Weather, AmbientLife or Environment profiles.
- **Waypoint level gate:** the waypoint list bypasses the Waygate level check after a first visit.

## Wave 5: One World, One Style (2026-12-16)

The user asked for these changes:
- A camera zoomed out further.
- Champion, NPC and mob models all made in Blender, in one toon style.
- A much bigger world map and an MMO level ladder from 1 to 80: a 1-15 starter zone up to a 75+ endgame map.
- The Myth ARPG bosses integrated.

### Zone ladder (MaxLevel 80)

Outskirts, Yomi and Asphodel join by exits; every other zone is reached through the Waygate (RequiredLevel = the zone's min).

| Zone id | Name | Levels | Access |
|---|---|---|---|
| Outskirts | Sunscorched Outskirts (enlarged ~2x) | 1-15 | start |
| Yomi | The Lantern Road | 15-25 | exit |
| Asphodel | The Fields of Asphodel | 25-35 | exit |
| Olympus | The Shattered Heights | 35-45 | Waygate |
| Frostveil | The Drowned Glacier | 45-55 | Waygate |
| Labyrinth | The Sunken Labyrinth (drowned Minoan palace, sea caves, reed marsh) | 55-65 | Waygate |
| Gehenna | The Burning Marches (infernal wastes, brass citadels, lava rivers) | 65-75 | Waygate |
| Pandemonium | Pandemonium, the Throne of Sin (endgame capital of Hell) | 75-80 | Waygate |

### New Myth mobs (bestiary stream)

Mob ids are the Myth ids. Defs go in `Shared/Trials/MobDefs/Bestiary.lua`; the meshes come from `myth-arpg/assets/models/mobs/<id>`.

| Zone | Mobs |
|---|---|
| Outskirts | scarab_swarm, mimic_pithos |
| Yomi | gashadokuro, nian, kappa_elder |
| Asphodel | chthonic_spirit, bog_body, spartoi |
| Olympus | harpy, centaur_raider, cyclops_youth, stymphalian_bird, talos_fragment, bronze_bull, satyr, myrmidon_ant |
| Frostveil | draugr, troll, fenrir_pup, dokkalfr, wendigo_husk, lycaon_wolf |
| Labyrinth | minotaur_calf, gorgon, lamia, hydra_spawn, siren, basilisk, lernaean_leech, python_spawn, empusa, naga_guard |
| Gehenna | abishai (+ _black/_blue/_green/_white), hellspawn, imp, cacodemon, gallu, eurynomos, pazuzu_locust, ifrit |
| Pandemonium | hellspawn_v2, mara, nuckelavee, tzitzimitl, rakshasa, chimera_cub, manticore, banshee |

The Olympus and Frostveil entries replace wave 4's tinted variants in `MobDefs/Worlds.lua`.

### Myth bosses (boss stream)

Defs go in `Shared/Trials/MobDefs/Bosses.lua`, with ids `boss_<mythId>`. The roster is `Shared/Online/BossRoster.lua`: `{ [bossId] = { Zone, Kind = "ZoneBoss" | "WorldBoss" | "Raid", Level, Spot? } }`.

Suggested placement (the boss stream decides the final placement):

| Zone | Bosses |
|---|---|
| Outskirts | plutus (World 15) |
| Yomi | atlach_nacha (World 25) |
| Asphodel | pluto (World 35), theokoles (World 33) |
| Olympus | icarus (World 45), king_midas (World 42) |
| Frostveil | wendigo (World 55) |
| Labyrinth | zodd (Zone 65), aphrodite, naamah (World) |
| Gehenna | moloch (Zone 75), belphegor, beelzebub, asmodeus, andras, orias, vassago, cain, chemoth, titivilus (World / Raid) |
| Pandemonium | lucifer (Zone 80), satan, leviathan, belial, baal, astaroth, dis, mammon (World / Raid) |

### Bodies: one toon style

Heroes, NPCs and mobs are all skinned toon meshes baked like the mob pipeline (`tools/mob_to_roblox.py`: per-face toon colour from the camera direction, inverted-hull ink), played bone-by-bone from kit modules.
- **Heroes:** `HeroKits/<Champ>.lua` plus pack `vfx/Roblox/HeroBodies*.glb` → `ReplicatedStorage.VfxMeshes.Heroes`. Played by `Controllers/HeroBody.lua`.
  - Built by `python -X utf8 roblox/tools/hero_to_roblox.py`; add `--base` to rebuild the rig and clips first, `--champs A,B` for some champions only.
  - The clips all champions share are in `HeroKits/HeroClips.lua`. Each `<Champ>.lua` holds only the rest pose, `Primary` and `Hands`.
  - Contact sheets: `vfx/notes/heroes/<Champ>.png`.
  - ToonBody hands the character to HeroBody once the mesh is imported. Otherwise it keeps the reel figure.
- **NPCs:** `NpcKits/<NpcId>.lua` plus pack `vfx/Roblox/NpcBodies*.glb` → `ReplicatedStorage.VfxMeshes.Npcs`. Played by NpcView.
- **Shared humanoid base (reusable):** `vfx/heroes/toon_humanoid_base.blend`, built by `vfx/heroes/scripts/hero_base.py`.
  - Rig `HeroRig`: the Myth living-vendor rig (Mixamo names, 65 bones, T-pose, 1.8 m, Z up, facing -Y) plus leaf bones `mixamorig:Weapon` / `mixamorig:WeaponL` in the fists (bone +Y = grip axis).
  - Clips (30 fps actions): Idle, Walk, Run, Attack1, Attack2, Attack3, Slam, CastQuick, CastTwoHand, Hit, Death, Roll, BowShot, Knockdown, GetUp, Drink, Dash, Stun, Wave, Cheer, Dance, Sit, Bow, Laugh, Point, Ride.
  - Hidden collection `Base`: neutral bodies `BaseM_*` and `BaseF_*` to dress.
  - The vendor outfit kit is loaded by `vfx/heroes/scripts/hero_lib.py` (`L = hero_lib.load()`).

### Streams

| Stream | Owns |
|---|---|
| Bosses | boss conversion (packs `TrialsBosses<N>`), `MobDefs/Bosses.lua`, `BossRoster.lua`, boss attacks in MobService, world-boss events |
| Bestiary | mob conversion (realm packs 4+), `MobDefs/Bestiary.lua`, replaces the `Worlds.lua` tints |
| Ladder | MaxLevel 80 curve; re-band Outskirts, Yomi, Asphodel, Olympus and Frostveil; enlarge the Outskirts; quest, region, event, dungeon and Waygate levels |
| Zones | new Labyrinth, Gehenna and Pandemonium zone modules, props, quests, NPCs and maps |
| Heroes | Blender champion bodies, `HeroKits`, `HeroBody.lua` |
| NPCs | Blender NPC bodies, `NpcKits`, the NpcView hook |
| Coordinator | camera zoom, world map UI size, the Frostveil white-out, wiring, imports |

### Coordinator notes (wave 5)

- **Camera:** `Config.Camera.WorldZoom = 1.22` (in-world only); the Camera Distance slider now goes to 1.5.
- **World map:** the window is 1440×900, max zoom 3.4. A new ◆ WORLD tab shows the atlas: all zones in level order, with band, road or Waygate, and status. The tabs list only the zones you can view.
- **Frostveil white-out:**
  - Cause, most likely: `Environment.DEFAULT_PROFILE` night bloom (Threshold 0.9) on near-white snow.
  - Fix: Environment profiles for Frostveil and Olympus, with high bloom thresholds. DEFAULT_PROFILE's bloom is safer now. Frostveil night ExposureCompensation 0.45 → 0.15.
  - **New zones need an Environment profile with a bloom threshold of 1.1 or more on pale ground.**

### Bestiary notes (wave 5)

All 52 mobs in the bestiary table converted (`tools/bestiary_mobs.py` over `mob_to_roblox.py`; defs in `MobDefs/Bestiary.lua`, realm-1 numbers, no `DEF_NORMALIZE` entry). Packs, in zone order (meshes `<MobId>` = PascalCase of the id):

| Pack (`vfx/Roblox/`) | Mobs |
|---|---|
| `TrialsRealm4Mobs.glb` / `TrialsRealm4Fx.glb` | scarab_swarm, mimic_pithos, gashadokuro, nian |
| `TrialsRealm5Mobs.glb` / `...Fx` | kappa_elder, chthonic_spirit, bog_body, spartoi, harpy, centaur_raider, cyclops_youth, stymphalian_bird |
| `TrialsRealm6Mobs.glb` / `...Fx` | talos_fragment, bronze_bull, satyr, myrmidon_ant, draugr, troll, fenrir_pup, dokkalfr |
| `TrialsRealm7Mobs.glb` / `...Fx` | wendigo_husk, lycaon_wolf, minotaur_calf, gorgon, lamia, hydra_spawn, siren, basilisk |
| `TrialsRealm8Mobs.glb` / `...Fx` | lernaean_leech, python_spawn, empusa, naga_guard, abishai, abishai_black, abishai_blue, abishai_green |
| `TrialsRealm9Mobs.glb` / `...Fx` | abishai_white, hellspawn, imp, cacodemon, gallu, eurynomos, pazuzu_locust, ifrit |
| `TrialsRealm10Mobs.glb` / `...Fx` | hellspawn_v2, mara, nuckelavee, tzitzimitl, rakshasa, chimera_cub, manticore, banshee |

Plus `TrialsRealm11Fx.glb`: Pazuzu Locust's swarm effects alone (too heavy to share realm 9's Fx pack). There is no realm 11 mob pack.

Import (Import 3D, as for realms 1-3):
- every `TrialsRealm<N>Mobs.glb` (4-10) → `ReplicatedStorage.VfxMeshes.Mobs`;
- every `TrialsRealm<N>Fx.glb` (4-11) → `ReplicatedStorage.VfxMeshes.Trials`.

Sizes: mob packs 7.8-8.6 MB; Fx packs 6.8-10.0 MB.

Gaps:
- Gashadokuro has no death effect (Myth's is too heavy to convert); its body still plays the death clip and fades.
- The four coloured Abishai and Hellspawn v2 have no idle clip in Myth, so their kit's Idle is the walk clip.
- The coloured Abishai reuse the red Abishai's attack and death effects.

**Bestiary substitutions: none.** Every id in the table is a real mob with that same id; zone camps can use them as listed.

Wave 4 ids kept (zones and quests still use them), now standing on real models (`MobDefs/Worlds.lua`):
- `harpy`, `draugr`: now the Bestiary mobs themselves (same id; the tinted entries are gone).
- `bronze_hoplite` ("Bronze Automaton"): a Talos Fragment at 0.75 size with fodder numbers.
- `nemean_cub`: a gilded Chimera Cub (no fire breath).
- `rimewolf`: a Fenrir Pup, a size up.
- `frost_troll`: a Troll tinted with ice.
- Still tinted Trials bodies (no closer Myth model): `marble_sentinel` and `rime_golem` (golem), `storm_ker` (keres), `frost_wraith` (sand_wraith), `valkyrie` (erinyes), and the bosses `talos` and `hrimthurs`.

### Wave 5 status (coordinator, 2026-12-16, final)

**Done and verified in play:**
- **Camera:** WorldZoom.
- **Frostveil white-out:** fixed in `WorldLighting.updateLamps`. Its weak cache of lamp bases lost entries, then re-read the boosted Brightness as the new base, so lamps compounded ×1.6 until the screen went white. Bases now live in `LampBase*` attributes.
- **Map ids:** Outskirts, Labyrinth, Gehenna and Pandemonium uploaded.
- **Everything imported** (place version 288):
  - `VfxMeshes.Heroes` (16), `.Mobs` (97: every MobKit has its body), `.Npcs` (41).
  - `.Trials`: 17,806 effect meshes, exactly the set the ToonKits/Trials kits reference.
  - `.Dungeon`: Necropolis, Yomi and Asphodel.
- **Skinning (the T-pose bug):** a skinned MeshPart deforms with the Bones of the part its Motor6D joins it to. With Part0 = nil it ignores every bone and stays in bind pose; that was every hero, mob and NPC body until now. `Controllers/SkinJoint.Bind` points each skinned mesh's joint at the part holding its bones. HeroBody, MobBody and NpcBody call it on every clone, and the stored templates are bound too. Verified animating: the hero, Nebet and the townsfolk, the Sand Wraiths, and Zodd.
- **Loading screen:** it stops waiting on `PreloadAsync` after 4 s without progress, because preload hung at 6020 / 6091.
- **Labyrinth, Gehenna, Pandemonium:** each builds, travels and shows its hub, waygate and minimap. Zodd (Labyrinth resident boss, Lv 65) spawns with his body.
- **Lighting:**
  - Labyrinth day: haze 1.6 → 0.6 and more contrast (it bleached to white).
  - Pandemonium day: darker violet.
  - Gehenna: haze 2 → 1.3.
- **Achievements:** Wanderer now fires at 3 lands. Far-Traveller (5) and World-Walker (all 8) added.
- **Screenshots:** `roblox/screenshots/wave5/`.

**Import recipe** (skinned pack): Import 3D puts the pack in Workspace as Model { MeshParts…, RootPart (all bones), AnimationController, InitialPoses }. Split it into one Model per mesh, { MeshPart, RootPart clone keeping only `<Name>_` bones }, PrimaryPart = RootPart, then `SkinJoint.Bind` it.
- **Flat effect packs:** move the MeshParts loose into `VfxMeshes.Trials`.
- **Dungeon kits:** loose MeshParts into `VfxMeshes.Dungeon.<Realm>`.
- **Studio crashes** importing several large GLBs at once. `tools/split_glb.py` cuts a flat pack into parts of 800 meshes or fewer, keeping the names.

**Test pass and fixes (2026-12-16, after the status above):**
- **Terrain palettes:** `DungeonLighting.snapshotTerrain` read the zone list through `zoneData("Index")`, which refuses "Index", so the client only knew the six TERRAIN_LOOKS materials. Every zone's own Pavement / Ground / Basalt kept the server's Outskirts sand. That was Pandemonium's "pale floor" (the Court of the Fallen) and Gehenna's sandy ground. Fixed by requiring Index directly. Verified: Pandemonium Pavement is (104,94,108), Gehenna is red, Outskirts unchanged.
- **NPC T-pose:** a toon NPC body outside NpcView's DRAW_RANGE (260) was never posed, so it stood in its bind T-pose at a distance. NpcView now poses it once at build.
- **Gashadokuro:** rebuilt (`MOB_TUNE` island cull in bestiary_mobs.py, 5200 triangles, no shards) as `vfx/Roblox/TrialsRealm12Mobs.glb`; drawn x0.72 (~11 studs: `BodyOf` = itself, `BodyScale`, Radius 3, Height 11.2, Slam radius 10, Basic range 9); death is the Hoplite burst stand-in (Scale 1.9, times the body scale).
- **Talos:** own body (`BodyOf = "talos_fragment"`, x2.3, ~21.7 studs). Verified in Olympus.
- **Hrimthurs:** new Blender kit (`vfx/mobs_src/...`, made by the mob-kit-builder) converted to `TrialsRealm13Mobs.glb` + `TrialsRealm13Fx.glb` (attack and death effects), `MobKits/Hrimthurs.lua`. Worlds.lua: `BodyOf = "hrimthurs"`, x1.75 (~20 studs), light tint. Imported (realm 12 replaced the old Gashadokuro template; realm 13 Fx flattened into VfxMeshes.Trials, anchored) and verified in play: Gashadokuro ~11.3 studs, clean; Hrimthurs ~20 studs, killed with his shatter death and the world-boss rewards.
- **Debug tools:** `HitMobs` (MobService; hits unattributed inside a sanctuary), `PortalTravel` to road zones. Move the hero with the `Teleport` debug command (MovementValidation rolls back a plain PivotTo).
- **Played through:**
  - **Outskirts east half:** all five camps spawn at Lv 10–15, rising eastward. The Last Well hub, Paneb, Hetepi and the board all render. Kills credit XP; quests os_east_road and os_sunrise_pass exist.
  - **World bosses:** Talos (resident, Lv 45) and Plutus (roaming, MythBossStart) killed, with the "has fallen" banner and loot.
  - **Yomi and Asphodel:** every camp in both zones killed with the camera on it, and no missing-mesh warnings.

**Follow-ups:**
- Kit sizes (boss kits total ~16.7 MB).
- Roaming Myth bosses have no body drawn when the hero is ~1500 studs away (streamed out). Expected, but they could get a SLIM / map marker.
- A `rbxassetid://203785492` "asset type does not match" warning at load comes from the place, not the source tree.

### Smooth mob bodies and the golem's forehead (2026-12-16)

- **Faceting fixed:** `mob_to_roblox.py` baked one toon colour per triangle (evaluated at its centre with the flat face normal), so neighbouring triangles differed by ~0.1 in brightness and the bodies read as faceted in game even though the mesh normals were smooth. It now evaluates the shader at every corner with the smooth normal (`SMOOTH_SHADE`), and the hard-edge angle is 80 degrees (`CREASE_DEG`, was 55). Measured shade jumps between neighbouring triangles dropped 7-30x in every pack.
- **Golem inscription removed:** the Hebrew "emet" (GOL_Letter strokes in GOL_Cavity grooves) read as "NOX"; `DROP_MATS` drops the strokes and the new `drop_near` pre-pass option (`mob_decimate_blender.py`) drops the cavity faces on the tablet only. Also fixes the Golem Warden, Marble Sentinel and Rime Golem (same body).
- **Rebuilt:** all 18 mesh packs (TrialsRealm1-10, 12, 13 Mobs; TrialsBosses1-6) with `tools/rebuild_mob_glbs.py` (GLBs only; kits untouched, triangle counts identical to the kits). Realm 4 no longer carries the old Gashadokuro. Applied in Studio with `MeshPart:ApplyMesh` onto the existing templates (re-centred on the root bone), place version 304. The duplicate effect models left in Workspace (TrialsRealm13Fx, TrialsRealm3Fx_a, already in VfxMeshes.Trials) were removed.
