# Pantheon Online: isometric action MMO-ARPG (design + build contract)

Status: wave 1 (foundation) built and smoke-tested in Studio, 2026-12-15 (see "Wave 1 status" at the end). This file is the contract between the pieces, like
`TRIALS.md`. Read it whole before touching code, then read `PORTING.md` (ground rules, engine APIs, Rojo naming) and
the parts of `TRIALS.md` your area touches. Working title: **Pantheon Online**. Release name (owner, 2026-12-24): **Myth MMO** ("Pantheon" was taken); the
loading screen, title screen and hero creation say MYTH MMO. "The Shattered Pantheon" stays as the story's name.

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
| `ProfileService.lua` | Load/lock/save/release profiles (UpdateAsync session lock with ask-then-steal hand-over, autosave 90 s, BindToClose, 4 MB guard; see "Launch readiness"), `Get(player)`, `Active(player) -> Character?`, `MarkDirty`, character create/delete/select. Fires `Profile` / `Character`. Signals `Loaded`, `ActiveChanged`. |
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

## Classes (2026-12-16; supersedes the open loadout above and the "Vessel" of "The hero")
**The class is the character** (`Hero.Class`, `Shared/Online/Classes.lua`): it decides which abilities the hero can
equip and its **class resource**. The body the hero wears is **cosmetic**, shown to players as the **Appearance**:
its **class's base body** (2026-12-18, see "Look": `Base_<Class>_<M|F>`, frame / head style / colours chosen at
creation), so an assassin never wears a brute's body. The 16 champion bodies are the **patron / Ultimate form** only.
`Hero.ChampionId` stays the engine / kit id (CombatService, champion Fx, medallions and nameplates read it) and is
the drawn body only while the base meshes aren't imported; it is kept to **its own class's** champions
(`Classes.BodyAllowed`: creation, `ChangeVessel`, `ChangeClass` and profile load enforce it). The code still calls it
the vessel internally (`ChangeVessel`). Level, gear, learned abilities, ranks, runes, gold and Essence are shared by every class.
Each class has `Champions` (the champions whose kits make up its ability pool; they're ability **origins** only) and
`DefaultBody` (its starter kit, and the look a new hero of that class starts in): Guardian→Khepri, Slayer→Korrin,
Shadow→Nyx, Arcanist→Vex, Oracle→Ostra.
**2026-12-17 (owner, option B)**: the class is the character, the champions are its **patron gods** (below), the
champion bodies stay as the hero's look with customization on creation. Nothing reads the body for gameplay any more
except its base health / move speed (ChampionDefinitions MaxHealth / MoveSpeed, a known leak): signatures and champion
passives follow the **patron**. HeroSetup and ChangeClass use `DefaultBody` only for the starter kit.

| Class | Role | Ability origins | Resource |
|---|---|---|---|
| Guardian ⛨ | Tank | Khepri, Plutus, Bront | **Resolve** 0-100: +1 per damage taken; a Skill/Ultimate cast spends it all on a shield = Resolve × 0.25 (4s) |
| Slayer ⚔ | Melee | Korrin, Oren, Mammon | **Fury** 0-100: +8 per enemy hit (once per ability per target per 0.6s), decays 10/s after 4s out of combat; a Skill/Ultimate cast spends it: that ability +Fury × 0.5% damage (3s) |
| Shadow ☾ | Assassin | Nyx, Tamamo, Ariadne | **Combo** 0-5 pips: +1 per Primary hit; a Secondary/Skill/Ultimate cast spends all: that ability +12% damage per pip (3s) |
| Arcanist ✦ | Ranged | Vex, Thessa, Skadi | **Overload** 0-100: +15 per cast (+4 Primary), decays 8/s after 2s idle; all ability damage +Overload × 0.2%; at 100 it vents: 18 damage within 8 studs, reset, Silenced 1s |
| Oracle ✚ | Healer | Liora, Maren, Ostra, Lyra | **Grace** 0-100: +1 per 2 healing/shielding done; full: the next healing ability cast spends it: +50% healing and a cleanse on each healed ally (3s) |

- **Equip rule** (`Codex.ClassAllows`, inside `Codex.CanEquip`; reason `WrongClass`): an ability whose champion is in
  another class fits only the **flex slot E**, and only if it's a Skill. Classless entries (no champion) fit any
  class. The Signature rule still applies. The Codex UI lists only the class pool, plus every other class's Skill on
  the Skill tab marked **FLEX**. Echo drops weight your class's abilities (other classes' Skills ×0.35, the rest ×0.12).
- **Changing class**: free wherever the Appearance can be changed (shrine / safe zone; anywhere in Studio), from the
  Abilities window (CHANGE CLASS) or `OnlineAction("ChangeClass", classId)`. The current loadout is parked in
  `Hero.ClassLoadouts[class]`; the target class's is restored or, the first time, its DefaultBody's kit is learned
  (rank 1) and equipped. The Appearance is kept.
- **Appearance**: `OnlineAction("ChangeVessel", championId)`, any playable body, no class check; the body respawns in
  place. **Signature** abilities (MirrorFox...) need their champion as the hero's **patron** (UI: "needs Tamamo as your
  patron"), and champion **passives** follow the patron (see Patrons), not the body. The look's palette / glow:
  `OnlineAction("SetLook", look)` (see Look).
- **Migration**: a hero without a class takes its body's class once (LoadoutService.ensureHero) and keeps its body.
  After that the body never changes the class. A slot emptied by the rules (not by the player) falls back to the
  worn body's kit ability for that slot, else the class's starter kit. Unlocks are kept. Liora's kit now has
  R = Sanctuary, Space = Tumble.
- **First hero**: HeroSetup is CLASS -> LOOK -> name -> AWAKEN. The class step shows the five classes (class badge,
  role, resource, the starter loadout; no champion wording); CONTINUE opens the LOOK step (LookPicker: any of the 16
  bodies, default the class's DefaultBody, live 3D preview, palette and glow) with the name box and AWAKEN, which sends
  `CreateHero(body, name?, classId, look)`. The first loadout is always the class's DefaultBody kit, whatever the body.
- **Server**: `Services/Online/ClassService.lua` (after LoadoutService in Main's start order). LoadoutService.Apply
  attaches the body (`ClassId`, `ClassResource`, `ClassResourceMax` attributes), Clear detaches it, so arena / VS AI /
  practice / Trials / bots are untouched. Hooks: CombatService DamageFilters / DamagedListeners / StatListeners and
  AbilityService CastListeners. CombatEvents `ClassSpend` and `ClassVent`. All numbers in ClassService `TUNING`.
- **HUD**: `Controllers/Online/ClassResourceUi.lua`, a class-coloured bar (pips for Combo) inside CombatHUD's Root just
  above the ability row; pulses when full, flashes on spend, draws the Arcanist's vent.
- **Studio**: `ServerStorage.DebugCommand:Invoke("SetClass", playerName?, classId)` and
  `("ClassResource", playerName?, value)`.
- **Deferred**: talents, specializations, class main stats on loot, a class tag on party frames (class-only
  abilities: below).

### Class-only abilities (2026-12-17)
One per class, in no champion kit: Codex `CLASS_ONLY` gives each its `Class` and `ClassOnly = true`; `ClassAllows` /
`IsFlex` keep them in their own class (never another class's flex E; AbilitiesUi doesn't list other classes'). Unlock
"Oracle" (bought at the Oracle at the tier price; they also drop as Echoes). Definitions (every number) in
AbilityDefinitions (field `ClassAbility`); server `Services/Online/ClassAbilities.lua` (after ClassService); client
`Controllers/Online/ClassAbilityFx.lua` (CombatEvent "ClassAbility" { Kind }). Icons fall back to the IconText glyph.

| Ability | Class / group | What it does |
|---|---|---|
| **Taunt** | Guardian Skill (12s) | Monsters within 10 studs must attack you for 3s (`MobService.Taunt`: a chooseTarget override + threat); enemy players there are slowed 30% for 1.5s. +25 Resolve, banked after the Skill's Resolve shield. |
| **Execute** | Slayer Skill (9s, Cone 0.35s wind-up) | 24 damage in front; targets under 30% health take +150% +1% per Fury held (read before the Skill spends it). A kill with it resets its cooldown. |
| **Backstab** | Shadow Skill (8s) | Refused ("NoTarget", nothing paid) without an enemy within 12 studs. Blinks behind the enemy nearest the cursor (wall-clamped; else its side or near side), stabs for 20 (+50% from behind, +12% per Combo point; Melee: counters apply), then +2 Combo. |
| **Vent** | Arcanist Skill (10s) | Spends all Overload now: a nova of 12 + 0.4 × Overload in 7 + 0.04 × Overload studs; Overload back to 0 (the cast's own gain too). No silence. |
| **Resurrect** | Oracle Ultimate (60s, 2.5s channel) | A world player who dies leaves a **soul** where they fell for 20s (the world still respawns them at their waypoint). At the end of the channel the nearest other player's soul within 12 studs (same zone) is raised: their body, once back in the world, returns to that spot with at least 40% health and 1.5s invulnerable. No soul in reach: heals allies within 14 studs for 55. |

- **Engine hooks** (generic): `AbilityService.CastChecks` (pre-cast refusals), the SelfBuff handler hands
  `ClassAbility` definitions to `ClassAbilities.Cast`, CombatService DamageFilters / DiedListeners, AbilityService
  CastListeners. Class resources are adjusted through `ClassService.Get` / `DebugSet` after the cast's listeners.
- **Studio**: `ServerStorage.DebugCommand:Invoke("ClassAbility", playerName?, abilityId?)` (switches to its class if
  needed, raises the level to the slot's, learns it, equips it in Q or R; no id: your class's) and
  `("ClassKill", playerName?)` (kills a world player: leaves a soul to Resurrect; needs a second player).

### Patrons (2026-12-17)
At **level 25** a hero pledges its class to a **patron god**: one of the class's `Champions` (Guardian: Khepri, Plutus,
Bront; Slayer: Korrin, Oren, Mammon; Shadow: Nyx, Tamamo, Ariadne; Arcanist: Vex, Thessa, Skadi; Oracle: Liora, Maren,
Ostra, Lyra). Saved per class, `Hero.Patrons[classId] = championId` (like ClassLoadouts / Talents; a class change
brings that class's own patron). Rules and numbers: `Shared/Online/Patrons.lua`; server `Services/Online/PatronService.lua`
(after ClassAbilities); client `Controllers/Online/PatronUi.lua` (window, HUD chip, PATRON row) and `PatronFx.lua`.
Online only: arena / VS AI / practice / Trials bodies never carry a patron.

| Grant | Rule |
|---|---|
| **Gift** | The champion's `Passive` (Khepri Sand Armour, Skadi Chill ice speed, Lyra Tempo, Tamamo Nine Tails) follows the PATRON, not the worn body: `CombatService.PassiveOf(model)` = the body's ChampionId, except a hero body marked `PatronGate` (PatronService.Attach, from LoadoutService.Apply) whose passive is its `Patron` attribute (none below 25). KhepriService / SkadiService / TamamoService / AbilityService (Lyra's Judge) ask PassiveOf; Attach fixes `Tails` / `TempoStart` (set by Register from the body). The 12 champions without a Passive give a **patron passive**: a small unique mechanic (table below; text and numbers in `Patrons` PASSIVES / `Patrons.Tuning`, run by `Services/Online/PatronPassives.lua`). No stat blessings. |
| **Favoured** | Abilities whose Codex origin is the patron: +15% damage (DamageFilters), -10% cooldown (DurationFilters), healing done x (1 + 15% x the share of the equipped healing abilities that are Favoured) (StatListeners carry no ability id). `Codex.IsFavoured(hero, id)`. |
| **Signature** | `Codex.CanEquip` / `IsUnlocked` and LoadoutService: a Signature ability needs its champion as the patron (reason "Signature": "needs Tamamo as your patron god"); a new patron's signatures are unlocked by ensureHero. |
| **Champion Form** | Any **Ultimate** cast (Codex group Ultimate, `AbilityService.CastListeners`, not Forced) while pledged: the body becomes the patron's champion for 8 s (+10% damage, +15% move speed via ExtraSources). A TEMPORARY body override: character attributes `FormBody` (championId) and `FormEnds`; ToonBody draws FormBody instead of ChampionId; the combatant's ChampionId, the saved appearance, class, loadout and abilities never change. It always ends: expiry (0.25 s sweep), death, Detach (leaving the world / run), a new body (respawn, zone change), a class or patron change. Another Ultimate extends it. CombatEvent `PatronForm` { Caster, Champion, Phase = Begin / Extend / End / Pledge, Duration?, Quiet? }: PatronFx draws a white-gold flash, a shockwave ring, a pillar and sparks, then an aura (strong 2.5 s, then calm) and, at the end, a void implosion. |

**Patron passives** (2026-12-17). `PatronPassives.Attach(player, model, patron)` from PatronService.Attach (Detach with
it, on a patron / class change, and when the body is destroyed; stacks reset on death). One handler per god with hooks:
CombatService.DamageFilters (Outgoing / Incoming), `GearStatService.CritFilters` (new: force a crit + bonus crit damage),
DamagedListeners (now also pass `periodic`; DoT ticks never count as hits), DiedListeners (kills, summons credit their
owner), AbilityService.CastListeners, and the new `CombatService.HealFilters` / `HealListeners` (heals carry an optional
`kind`: "Lifesteal", "Regen", "Potion", "Proc", "Patron"; passives react only to ability heals, kind nil and not nested
inside another heal). Passive damage carries AbilityId `Patron_<Name>` (a proc: no crits, favoured bonus, talents or
passive chains) and is divided by the level power GearStatService re-applies.

| Class | God | Passive | Mechanic | Hook |
|---|---|---|---|---|
| Guardian | Plutus | Golden Hoard | kill: +1 Hoard (max 10, 20 s after the last kill), -1.5% damage taken each; a hit > 15% max health spends all into a 3%-per-stack shield (4 s) | Kill, Incoming, Hurt |
| Guardian | Bront | Anvil Heart | every 4th Primary hit: thunder, 40% of the hit to enemies within 6 studs, 25% slow 1.5 s | Hit (Primary) |
| Slayer | Korrin | Warpath | kill: +8% damage per stack (max 3), 5 s, refreshed | Kill, Outgoing |
| Slayer | Oren | Steady Brush | first hit on each enemy above 90% health: a sure crit, +30% crit damage | CritFilters |
| Slayer | Mammon | Greed | +1% damage per 2,000 gold carried (max 10%); +25% gold from kills (player attribute `PatronGoldFind`, LootService) | Outgoing, Tick |
| Shadow | Nyx | Night's Edge | +20% damage from outside the target's front 120 degrees; the Mobility (Space) cast readies a sure crit for 3 s | Outgoing, Cast, CritFilters |
| Shadow | Ariadne | Thread of Fate | 3rd hit on one enemy within 4 s: -1 s on every cooldown (`CooldownService.Reduce`, new), once per 2 s | Hit |
| Arcanist | Vex | Arcane Hunger | a non-Primary cast within 4 s of the last: +1 Hunger (max 5), +4% damage each; gone after 4 s without a cast | Cast, Outgoing |
| Arcanist | Thessa | Static Charge | every 6th non-Primary ability hit arcs to 2 enemies within 10 studs for 30% | Hit |
| Oracle | Liora | Radiance | overheal becomes a shield on the target, up to 15% of its max health (6 s pieces) | HealListeners |
| Oracle | Maren | Tidewell | heals on a target under 35% health: +40%, and remove its Slowed / Snared | HealFilters |
| Oracle | Ostra | Dawnlight | every 8 s the next heal blooms: allies within 8 studs of the target healed 30% of it | HealListeners |

Stacks show on the character attributes `PatronStacks` / `PatronStacksMax` / `PatronStacksLabel` (a gold chip beside the
class resource bar, ClassResourceUi). Every proc fires CombatEvent `PatronProc` { Kind, Caster?, Target?, Position?,
Targets?, Stacks? }; PatronFx draws it (coins, lightning, embers, ink / void slashes, a snapping gold thread, runes, light
bubble, splash, sunburst ring).

- **Pledging**: `OnlineAction("PatronPledge", championId)`. The first pledge of a class is free and anywhere (not mid-match);
  changing costs `Patrons.ChangeCost(level)` = 30 x level + level^2 gold (1,375 at 25) in a safe zone (Helios' Rest);
  Studio free and anywhere. OnlineEvent `Patron` { Class, Level, PledgeLevel, Patron | false, Patrons, ChangeCost, Free }
  (also on GetState / `PatronGet`), `PatronPledged` { Champion, Class, First } (banner "KHEPRI ANSWERS"), `PatronReady`
  (on reaching 25 without a patron: a banner + toast). LoadoutService's "Abilities" event carries `Patron`.
- **Where it's opened**: the ★ PLEDGE A PATRON GOD HUD chip (world, 25+, no patron), the PATRON row in the Abilities
  window's class panel (in place of the resource blurb), and Ithra at the shrine of Helios' Rest ("Pledge to a patron
  god." / "Change patron.", via NPC flag `patron_pledged`, kept in step with the current class; "Who are the patron
  gods?" lore). The window: one card per god (portrait medallion, epithet, the gift, the Favoured class abilities with
  ● for equipped ones, the signature, Champion Form), PLEDGE asks to confirm.
- **Codex labels**: cards and the detail read the origin as "GIFT OF KHEPRI"; "★ FAVOURED · KHEPRI" in gold when it's
  the patron.
- **Studio**: `ServerStorage.DebugCommand:Invoke("SetLevel", name?, 25)`, `("SetPatron", name?, championId?)` (no id:
  clears), `("PatronForm", name?)` (starts the form without an Ultimate), `("PatronPassive", name?)` (the body's
  passive state: stacks, counters, timers).

### Look (2026-12-17; class base bodies 2026-12-18)
A hero wears its **class's base body**, one per class and frame (`Shared/Online/BaseBodies.lua`; `Base_<Class>_M`
"Broad" / `Base_<Class>_F` "Slender"), customized at creation:

| Class | Reads as (game camera) | Weapons (kit `Weapons`) | Head styles M / F |
|---|---|---|---|
| Guardian | bronze muscle cuirass, pauldron lames, pteruges, cloak, hoplite shield | xiphos (right), shield (left forearm) | Helm, Crop, Swept, Shaved / Helm, Braid, Ponytail, Crop |
| Slayer | sleeveless jerkin, harness, fur collar, iron pauldron, wraps | greatsword | Undercut, Topknot, Shaggy, Warband / Ponytail, Undercut, Braids, Warband |
| Shadow | long tunic, coat tails, scarf, vambraces, shin wraps | twin daggers | Hood, Mask, Swept, Topknot / Hood, Mask, Braid, Crop |
| Arcanist | robe with hem, mantle, stole, tome at the hip | gnarled crystal staff | Hood, Long, Circlet, Topknot / Hood, Long, Bun, Braids |
| Oracle | long chiton, himation, gold collar and pendant | censer | Veil, Laurel, Long, Shaved / Veil, Laurel, Bun, Braids |

- **Art**: `vfx/heroes/scripts/hero_bases.py` (headless Blender, on `toon_humanoid_base.blend`'s HeroRig: same rig,
  rest pose and HeroClips as the champions, so every hero clip, idle stance, emote and the Ride pose plays unchanged)
  -> `roblox/tools/base_to_roblox.py` (decimate + ink hull like hero_to_roblox, ~7000 triangles core + <= 1000 per
  head style, toon colour bake) -> pack `vfx/Roblox/BaseBodies<N>.glb` + `HeroKits/Base_<Class>_<F|M>.lua` (champion
  kit format plus `Class`, `Frame`, `Styles`, `Parts`, `Weapons`; no `Primary`: a base body attacks like the champion
  kit it fights as, `BaseBodyLook.Primary`). Review sheets: `roblox/screenshots/basebodies/`.
- **Regions**: each body is several MeshParts on one skeleton: `<Id>` (fixed colours + ink), `<Id>.Skin`,
  `.Primary`, `.Secondary`, `.Hair` (baked light grey; `MeshPart.Color` multiplies the toon colours) and the head
  styles `<Id>.<Region|Fixed>.<Style>` (one shown). `Controllers/BaseBodyLook.lua` sets them per body (HeroBody
  `setLook` multiplies the region colour by the status / palette tint).
- **Data**: `Hero.Look = { Palette, Glow, Frame, Hair, Skin, HairColor, Primary, Secondary }` (`Shared/Online/HeroLook.lua`:
  8 palettes, 7 glows, 12 skins, 12 hair colours, 17 cloths; `Sanitize(raw, classId, championId)` checks the head style
  against the class and frame; per-class defaults). A class change keeps the frame and colours (and the style if the
  new class has it). **Migration**: a hero saved before this starts in its class's base body, in the frame of the
  champion body it wore (`BaseBodies.FrameOfChampion`) and its class's default colours; `Hero.ChampionId` is kept.
- **Replication**: PatronService.Attach / SetLook call `HeroLook.Apply`: character attributes `LookPalette`,
  `LookGlow`, `LookBody` (base body id), `LookHair`, `LookSkin`, `LookHairColor`, `LookPrimary`, `LookSecondary`
  (Color3). ToonBody draws `FormBody` (Champion Form) first, else `LookBody` when `HeroBody.Available`, else
  `ChampionId` (the fallback until the pack is imported).
- **Set**: on creation (`CreateHero(body, name?, classId, look)`) and later in the APPEARANCE window (AbilitiesUi ->
  `Controllers/Online/LookPicker.lua`: FRAME / STYLE buttons and SKIN / HAIR / PRIMARY / SECONDARY / PALETTE / GLOW
  swatches with a live preview; the champion grid while the base meshes aren't imported), which sends `SetLook(look)`
  (anywhere: cosmetic) and, in the fallback grid only, `ChangeVessel(body)` (the shrine / a town).
- **Import**: Import 3D each `vfx/Roblox/BaseBodies<N>.glb`, then run `roblox/tools/basebody_import.lua` in the command
  bar: one Model per body in `ReplicatedStorage.VfxMeshes.Heroes` (its MeshParts + a RootPart keeping only its `<Id>_`
  bones, PrimaryPart = RootPart, skins bound).
- **Preview**: LookPicker drives `HeroBody.Draw` on a stand-in Model in a ViewportFrame's WorldModel with
  `state.Preview = true` (always posed, placed directly instead of the workspace BulkMoveTo), framed from its bounding
  box; drag to turn. The glow shows as a halo (ViewportFrames don't render lights).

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

## The Agora: vanity shop and Ambrosia

Looks only, never power. Data: `Shared/Online/Cosmetics.lua` (30 cosmetics in four slots: Back = wings or a cape,
Aura, Trail = weapon trail, Steps = footsteps; prices by rarity; 5 Ambrosia bundles; a daily featured rotation of 4
items at 25% off, the same on every server). Server: `Services/Online/CosmeticService.lua` (account-wide
`profile.Cosmetics`: Ambrosia, Owned, Equipped, purchase receipts; owns `MarketplaceService.ProcessReceipt`; mirrors
the equipped set to player attributes `Cos_<slot>`). Client: `Controllers/Online/CosmeticFx.lua` (procedural parts,
beams, trails and particles on every hero, hidden with the body; device setting OthersCosmetics) and
`Controllers/Online/ShopUi.lua` (N; TRY ON previews on your own hero). A few cosmetics cost gold and a few come from
achievements, so non-paying players can still earn some.

Going live: create the 5 developer products on Roblox and put their ids in `Cosmetics.Bundles[i].ProductId`. Until
then the bundles show "Coming soon" live, and Studio grants them for free as test purchases. The shop sells no random
items, so PolicyService's paid-random-item rules don't apply. Keep it that way, or add the checks and odds display
first.

## Combat feel and telegraphs

Cosmetic only: nothing here changes server timing, damage or movement.

- **Telegraphs.** Every mob and boss attack already winds up (MobService `startAttack`, 0.4 s or more) and fires a
  `TrialEvent "Telegraph"` (`{ Id, Shape = Circle|Cone|Line|Ring, Position, Direction, Radius, Length, Width, Angle,
  Duration, Danger = Mob|Elite|Boss, At }`, `Cancel = true` when the mob is interrupted). World mobs, raiders and
  world/Myth bosses all go through MobService, so the Online world gets them too. A world mob's telegraph (opts.World,
  no run) goes only to players within 260 studs of it (`WORLD_TELEGRAPH_RANGE`). Cancels still go to everyone.
  `Controllers/Trials/TelegraphController` draws them: the fill grows until impact, then flashes. Elites and bosses get
  wider edges and a more solid base (`EMPHASIS`). Over the last 28% of every wind-up the edge flickers toward white.
  Telegraphs more than 240 studs from the camera are skipped, and the floor parts are pooled.
- **Damage numbers** (`Controllers/Trials/CombatFeelController`, pooled BillboardGuis): they fly out on an arc.
  Crits (`Damage.Crit`) are gold with a red outline and the hardest pop. Heals are green "+N". DoT ticks are flagged
  by `Damage.Dot = true` (CombatService `DamageRequest.Periodic`, set by the burn/poison loop) and add into one
  running number per target and ability instead of spamming. Hit-stop (MobBody.Freeze) and knock (MobBody.Punch) on
  your crits, big hits and kills. Every hit of yours that isn't a DoT tick knocks the mob a little.
- **Moments** (`Controllers/Online/CombatFeelOnline`, started by ClientMain after the Online list):
  - Kill cam: you, your summon or a party mate (`PartyId`) kills an elite or boss within 120 studs of you. The FOV
    dips and eases back (0.32 s for an elite, 0.5 s for a boss), the screen edges tint, and the corpse holds its
    pose for a beat.
  - Crit micro-punch: a small FOV dip on your own crits.
  - Multi-kill banner: 3 or more of your own mob kills, each within 1.5 s of the last, shows `MULTI-KILL ×N`, then
    `MASSACRE ×N` from 6 kills. It sits right of centre and clicks pass through it (OnlineUi.PassThrough).
  - All camera punches scale with the ScreenShake setting. The DamageNumbers setting hides numbers.
- **Studio debug** (`Services/Online/CombatFeelDebug`, `ServerStorage.DebugCommand:Invoke(...)`):
  - `"Telegraphs", playerName?, "Mob"|"Elite"|"Boss"` draws the four shapes around you.
  - `"Feel", playerName?, "multi"|"massacre"|"elite"|"boss"|"crit", count?` plays a moment.
  - `"FeelSwarm", playerName?, count?, "elite"|"boss"|nil, mobId?` spawns one-hit world mobs around you.

## Elite affixes

Diablo-style elites for the Online world and its dungeon runs. Data `Shared/Online/EliteAffixes`; server
`Services/Online/EliteService`; client `Controllers/Online/EliteFx` (+ small hooks in MobPlates, HealthBarController,
WorldService, LootService, MobService.EliteView).

- **Spawning.** World camps roll elites through `EliteService.RollCampElite(camp, level, campChance)`: the camp's
  `EliteChance` or a zone-tier floor (none under level 6, 2% rising to 8%), plus pity (a camp that went `2 / chance`
  spawns without one makes the next mob an elite). The elite spawns with a MobService *base* (`Champion` = stats
  only, or the Trials `Molten` / `Vampiric` / `Hasted` / `Shielded`): x1.6 size, x3.5 health, x1.25 damage. World
  events and dungeon runs keep their own elite rolls; every Online elite (attribute `World` or `OnlineRun`, not
  bosses) is decorated alike.
- **Affixes.** The base's own affix (Molten, Vampiric, Fast = Hasted, Shielding = Shielded: MobService runs these)
  plus extras run by EliteService, up to 1 (under Lv 12), 1-2 (to 30), 2-3 (above): **Frozen** (ice orbs freeze
  after 1.8 s), **Mortar** (lobbed shells at anyone 9+ studs away), **Plagued** (poison pools under you),
  **Shielding** (2.6 s invulnerable bubble every ~11 s), **Teleporter** (blinks to you, never through walls or out
  of its camp), **Arcane** (a sentry sweeping a rotating beam for 8 s), **Waller** (stone walls behind you; a segment
  never closes on someone). Each affix past the first: +20% health, +1 item roll, +25% magic find; 3 affixes make
  the first drop at least Rare. Nameplates read "Lv 34  Vampiric Frozen Scarab" with coloured affix icons below.
- **Telegraphs.** Every hazard sends a `Telegraph` TrialEvent (`Danger = "Elite"`, ids from 2^30 up) and its own
  `Remotes.EliteEvent` marker (Orb / Mortar / Pool / Beam / BeamEnd / Wall / Blink / Burst) to players within 260
  studs. Affixes only fire while the mob has a target (`MobService.EliteView`), never into safe zones, and stop while
  it is stunned / frozen / petrified. One 10 Hz scheduler drives every elite, pending detonation and hazard.
- **Attributes.** `EliteAffixes` ("Vampiric,Frozen"), `EliteAffixCount`, `EliteBubbleUntil`, `EliteHome`;
  `Elite` keeps the base (truthy, so every existing elite check still works).
- **Studio debug.** `ServerStorage.DebugCommand:Invoke("SpawnElite", playerName?, "Frozen,Mortar,Vampiric")`
  spawns one of your zone's mobs as an elite 14 studs ahead (random affixes when nil; only one of Molten / Vampiric /
  Fast at a time). `Invoke("EliteList")` lists live elites and the affixes EliteService runs.

## Talents and specializations (2026-12-17)

Per-class talent trees on top of the class kit (`Shared/Online/Talents.lua` data + rules, `Services/Online/TalentService.lua`,
client `Controllers/Online/TalentsUi.lua`). Numbers are first-pass; balance later.

- **Points.** 1 per hero level from level 2 (79 at level 80) + `hero.Talents.Bonus` (debug grants). Saved per class:
  `hero.Talents[classId] = { Nodes = { [nodeId] = rank }, Spec = specId? }` (no Version bump; sanitized on every read:
  unknown ids dropped, a tree that breaks the rules or overspends the level is refunded whole with a toast). Changing
  class keeps every class's tree.
- **Trees.** 3 branches x 9 nodes per class on 5 tiers (`TierGates` 0 / 3 / 6 / 10 / 14 points spent in that branch on
  lower tiers), multi-rank nodes, some with a prerequisite (`Requires`, at full rank), a capstone at tier 5.
  Guardian: Bastion / Sands / Vanguard. Slayer: Carnage / Ember Fist / Ink & Gold. Shadow: Umbra / Foxfire / Threads.
  Arcanist: Starlore / Tempest / Rime. Oracle: Dawn / Tides / Verse. ~94 ranks per class (with a spec), so 79 points
  force choices.
- **Node effects** (all real, no bespoke code needed): stat sheet keys (via `GearStatService.ExtraSources`, so they show
  on the character sheet), class resource multipliers (`ClassService.ModProviders`: Gain / Decay / Spend / Vent),
  per-ability and per-Codex-group damage / cooldown (TalentService's own DamageFilter and CooldownService
  DurationFilter), conditional damage (vs low health, vs full health, vs statuses, scaling with the class resource,
  while you are low), damage reduction, and Trials boons through `BoonService.SetLayer(player, "Talents", ...)`.
  The champion ability boons are the "ability modifier" talents (Ricochet Axe, Starburst, Returning Bolt, Long Winter,
  Split Ray, Full Bloom...). A node naming an ability missing from AbilityDefinitions is drawn as "Later" and can't
  be learned. Not done (need bespoke code): "lasts N s longer" duration talents; no node uses them.
- **Specializations** (level 30, `Talents.SpecLevel`): Guardian Bulwark / Warlord, Slayer Berserker / Duelist, Shadow
  Assassin / Trickster, Arcanist Stormcaller / Frostbinder, Oracle Lightbringer / Tidecaller. Each has a passive
  package (e.g. Bulwark +20% max health, Resolve shields +30%, 5% less damage; Warlord up to +30% damage scaling with
  Resolve) and opens a 4th branch of 5 nodes (`SpecGates` 0 / 3 / 7). First pick is free and anywhere; switching
  refunds the old spec branch and costs a respec.
- **Costs / where.** Learning: anywhere. Unlearning one rank (`UnlearnCost` = RespecCost / 10) and full respecs
  (`RespecCost(level)` = 20 x level + level^2 gold) at the Oracle: any safe zone (town). Studio: free and anywhere.
- **Net.** OnlineAction `GetTalents` (also `GetState`), `TalentLearn(nodeId)`, `TalentUnlearn(nodeId)`, `TalentRespec()`,
  `TalentSpec(specId)`, Studio `DebugTalentPoints(n)`. OnlineEvent `Talents` { Class, Level, Points, Spent, Available,
  Nodes, Spec | false, SpecLevel, RespecCost, UnlearnCost, Free, Bonus }. Level-ups toast "Talent point available"
  (and "Specialization unlocked" at 30). Player attributes `OnlineClass` / `OnlineSpec` (read by SocialUi).
- **Client.** T (Keybinds action `Talents`) or TALENTS in the K window's class panel. Three branch columns + the spec
  column (cards before a spec is chosen), tier gates on each row, prerequisite lines, hover tooltips (current / next
  rank, what's missing), click learns, right-click unlearns, RESPEC asks to confirm.
- **Class tags.** SocialUi: party frames, every Social list row (party, nearby, finder, friends, invites, join
  requests) and the inspect card show a badge in the class colour with its glyph plus "◆ Guardian · Bulwark" text.
- **Debug.** `ServerStorage.DebugCommand:Invoke("GrantTalentPoints", playerName?, n)` (bonus points, negative takes
  them away), `Invoke("SetLevel", playerName?, level)` (ProgressionService.SetLevel).

## Loot that makes you shout: ability legendaries, sets, the Forge, transmog (2026-12-17)

- **Class legendaries.** `Legendaries` entries with a `Champion` now carry `Class = Classes.ForChampion(Champion)`;
  `CanUse` / `ForSlot` / `Eligible` (and ItemGen / StatSheet's `championId`) accept a class id (preferred) or a
  champion id. GearStatService passes `Classes.Of(hero)` and LootService rolls drops with the hero's class, so a
  legendary works for its class whatever body (appearance) the hero wears. New build-defining ones (new champion
  ability boons in `Trials/Boons`, also offered in Trials): Scarab of the Noon Wall (Guardian, Belt: **Sandburst**,
  Sandwall bursts for damage within 7 studs when it crumbles; KhepriService), Cinderheart Knuckles (Slayer, Gloves:
  **Rising Flame**, Ember Jab's uppercut hurls a scorching fire wave), Inkwell of the Last Word (Slayer, Weapon:
  **Ink Crescent**, Brushstroke's finisher flings an ink crescent), Spindle of the Fates (Shadow, Offhand: **Running
  Stitch**, Needle bounces twice), Night's Open Hand (Shadow, Gloves: **Fan of Knives**, Umbral Dagger throws three).
  Every class now has 2+ (Guardian 4, Slayer 2, Shadow 2, Arcanist 6, Oracle 3) on top of the 16 generic ones.
  Hooks: AbilityHandlers (Cone finisher waves at ComboStep 3; DirectionalProjectile Needle Bounce / Dagger fan),
  KhepriService (wall expiry). FX reuse BoonFx kinds (CleaveWave, Ricochet, Starburst, Explode).
- **LEGENDARY! moment.** `Controllers/Online/LootMoment` shouts "LEGENDARY!" / "SET ITEM!" / "MYTHIC!" with the item
  name near the top of the screen (13% down, never the centre, click-through), rims the screen edge in the rarity
  colour and plays a fanfare, once per drop id; queued for multi-drops. LootController keeps the beam / chime / ping.
- **Item sets** (`Shared/Online/ItemSets`): Regalia of the Dunewarden (Guardian), Emberfist Harness (Slayer),
  Nightveil Raiment (Shadow), Starwoven Vestments (Arcanist), Dawnmantle of the First Light (Oracle), Wayfarer's Kit
  of Hermes (anyone). 4-5 pieces each (`Pieces[baseSlot] = name`), 2-piece stat bonus, 4-piece build bonus (champion
  ability boons + generic boons through the gear layer). A set item is rarity "Set" (green; 4 affixes, no legendary
  power) with `Item.Set = setId`; ItemNames names it by piece. Drops: their own roll in LootService on elites
  (3.5%) and bosses (15%) via `CraftService.RollSetDrop(player, level, { Boss?, Elite?, Rift?, Chance? })` (Rift 35%:
  for RiftService rewards), weighted 3x to your class set, 1x generic, 0.5x others. Bonuses: CraftService registers
  `ItemSets.BonusSheet(equipment, class)` in `GearStatService.ExtraSources` (class sets only work for that class;
  distinct slots count, two rings of a set count once; flat stats scale with the best piece's level). Tooltip: set
  name (n/N), worn pieces lit, (2) / (4) bonuses lit when active.
- **Shards.** Salvage (right-click in the bag) still pays gold and now also shards into `Hero.Shards`
  (`Crafting.SalvageYield`): Arcane Dust (Common / Magic / Rare, +1 per 20 item levels), Veiled Shards (Rare+),
  Godforged Embers (Legendary / Set / Mythic). InventoryService fires `Salvaged(player, item)` and
  `ItemGained(player, item)` (every Give).
- **The Forge.** Hephaestia, Forgemaster (`Npcs.Forgemaster`, Helios' Rest at (-354, 272)), dialog "Open the Forge."
  (OpenScreen "Craft") opens `Controllers/Online/CraftUi`: REFORGE (pick an item and one affix: it rerolls to a
  fresh stat of the same kind, tier weighted like drops; the first reroll binds the item to that affix
  (`Item.RerollIndex`), each reroll costs +50% (`Item.Rerolls`)), TEMPER (+5 item levels up to your level; flat
  Armor / MaxHealth rescale; `Item.Upgrades`), CRAFT (pick a slot: Rare, Legendary (class powers 2x) or Set piece at
  your level), WARDROBE. Costs: `Shared/Online/Crafting` (gold scales with level). Server: `Services/Online/
  CraftService` validates everything (Guid + location, range to the Forgemaster: `Npcs.ShopRange + 4`, Studio
  anywhere; affordability before anything is spent). Items keep Set / Rerolls / RerollIndex / Upgrades through
  `ProfileService.SanitizeItem`.
- **Transmog.** Every base ever given to the hero (loot, vendor, trade, craft; backfilled from bag / equipment / stash
  on load) unlocks in `Hero.Wardrobe = { [baseId] = true }`; `Hero.Transmog[equipSlot] = baseId` picks a look per
  slot (WARDROBE tab; "Default" clears). Gear has no mesh of its own (the body is the champion appearance and its
  weapon is the body's prop), so a look is a style record only: replicated as player attributes
  `Transmog_<EquipSlot>` = baseId for a future gear-visual pipeline. No stats change.
- **Net.** OnlineAction `GetForge` (also `GetState`), `ForgeReroll(where, ref, affixIndex, guid)` (where "Bag" + bag
  index | "Equip" + slot), `ForgeUpgrade(where, ref, guid)`, `ForgeCraft(recipe, baseSlot)`, `Transmog(slot,
  baseId | false)`, Studio `DebugGiveSetItem(setId?, slot?)`, `DebugGiveMaterials(n?)`, `DebugGiveLegendary(id)`.
  OnlineEvent `Forge` { Shards, Wardrobe = { baseId }, Transmog }, `ForgeResult` { Kind, Item, Old?, AffixIndex? }.
- **Debug.** `ServerStorage.DebugCommand:Invoke("GiveSetItem", playerName?, setId?, slot?)`,
  `Invoke("GiveMaterials", playerName?, n?)` (n of each shard + 100n gold), `Invoke("GiveLegendary", playerName?, id)`
  (an unknown id lists them).

## Build-defining items (2026-12-18)

Every class now has 4+ items that change how it plays (Diablo-style), not only numbers. New **class powers** are
`Shared/Trials/Boons` entries of Kind `"Legendary"` (`Class` = class id; never offered in Trials, never runes, not in
`Boons.Generic`), granted by class legendaries (`Legendaries` entries whose owner is a class id: they work with any kit)
and by the class sets' reworked 4-piece bonuses. Server: `Services/Online/LegendaryPowers` (started after PatronService)
on generic hooks: CombatService DamageFilters / DamagedListeners / DiedListeners / HealListeners, AbilityService
CastListeners and two new ClassService hooks: `ClassService.SpendListeners` (model, class, spent, slot, abilityId?;
deferred after a spend, slot "Vent" for the overflow vent), `ClassService.Add(model, amount)`, and a `"Silence"`
ModProviders key (x the vent's self-silence). Proc damage is `Boon_<id>` (no crits, nothing re-procs; damage derived
from a hit is divided by the level power first). FX: BoonFx kinds (Explode, ChainLightning, Strike, HealSelf, Shield).
Tooltips: `Legendaries.Describe` / `ItemSets.Describe` add a "needs X equipped" / "<Class> power" line under each power.

| Class | Build-defining items (★ new / reworked 2026-12-18) |
|---|---|
| Guardian | ★ Dunewarden (4): **Sunwall Retort**, a Resolve spend erupts (60% of the Resolve spent within 9 studs) and taunts them 2 s · ★ Aegis of the Unbroken (Offhand): **Unbroken Rally**, Taunt drags enemies 6 studs in, +8 Resolve each · ★ Thornplate of the Scarp (Chest): **Thornplate**, 50% of hits from enemies within 10 studs reflected, x2 while shielded · Scarab of the Noon Wall (Sandburst) · Rending Greataxe / Hurler's Grips / Quakestriders (Bront kit) |
| Slayer | ★ Emberfist (4): **Unending Fury**, no Fury decay, Skills keep 45% of the Fury spent · ★ Furnace-Heart Cuirass (Chest): **Furnace Heart**, at 80+ Fury every ability hit splashes 55% within 6 studs · ★ The Headsman's Hood (Helm): **Headsman's Verdict**, Execute kills splash 100% of the blow within 8 studs, +30 Fury · Cinderheart Knuckles (Rising Flame) · Inkwell of the Last Word (Ink Crescent) |
| Shadow | ★ Nightveil (4): **Shadow Echo**, a 5-Combo spend strikes again 0.4 s later for 50% on everything it hit · ★ Mask of the Hunted (Helm): **Mark of the Hunted**, Backstab marks 5 s, +30% damage to it, its death resets Backstab · ★ Death Lotus Pendant (Amulet): **Death Lotus**, kills leap a blade (80% of the blow) to the next enemy within 12, +1 Combo · Spindle of the Fates · Night's Open Hand |
| Arcanist | ★ Starwoven (4): **Controlled Overload**, the 100-Overload vent no longer silences, hits 3x, takes 2 s off every cooldown · ★ Lattice of Thessa (Ring): **Lightning Lattice**, at 50+ Overload hits arc to 2 enemies for 45% · Starfall Repeater / Bracers of the Returning Star / Binding Constellation (Vex) · Javelin of the Shatterpoint / Heart of the Glacier / Crown of the Long Winter (Skadi) |
| Oracle | ★ Dawnmantle (4): **Sunlit Communion**, a Grace spend heals allies within 14 studs 12% max health and burns enemies there (30 x level power) · ★ Censer of Mercy (Amulet): **Censer of Mercy**, overheal strikes the nearest enemy for 100% of it · ★ Lantern of the Last Rite (Relic): **The Last Rite**, ability hits build Grace (1 per 4 damage, max 5 a hit), +25% damage while Grace is full · Dawnsplitter Prism / Garland of the First Bloom / Sandals of the Rising Sun (Ostra) |

Audit notes: the 16 generic legendaries are proc / stat sticks (one generic boon + a stat); runes are per-ability
modifiers (signature runes are the champion ability boons). Talents already grant every Vex / Skadi / Ostra / Bront
ability boon, so those legendaries overlap their talent nodes; Slayer and Shadow talents grant none. The old set
4-pieces only repeated legendary boons; they now carry the class powers above. Raid (Unlit) and Faction sets unchanged.
Studio: `DebugCommand:Invoke("GiveLegendary", name?, id)`, `("GiveSetItem", name?, setId, slot)`, `("ClassPowers", name?)`
(the class powers the body holds and its resource).

## Deeper combat: pack roles, elite mechanics, boss phases, balance (2026-12-18)

Data `Shared/Trials/Mobs` (`Mobs.Roles`, `PackRole`, `SummonId`, boss `Phases[i].Mechanics`) and
`Shared/Online/EliteAffixes`; server `Services/Trials/MobService` (roles, mechanics) and `Services/Online/EliteService`
(new affixes); client `Controllers/Trials/MobRoleFx` (role and mechanic tells) and `Controllers/Online/EliteFx`. Every
enemy action keeps a TelegraphController tell (enemy red / rose, elite, boss hot rose; gold "Safe" circles).

- **Pack roles** (`PackRole` on a def; `Mobs.Roles` holds the numbers; the role's attack is injected at load):
  - **Mender** (✚): channels 1.6 s (green beam to the patient) on the most hurt ally under 80% within 32 studs:
    heal 20% + a 10% shield for 5 s. Interrupted by crowd control, a push or 12% of its health in damage during the
    channel; an interrupted mend goes on its full 7 s cooldown.
  - **Bulwark** (⛊): a pale-blue shield arc. Takes 60% less from its front 120°; allies in its shadow (16 studs
    behind) take 45% less. Steps between you and its pack. Flank it, or disable it to drop the guard.
  - **Leader** (♛ crown): pack-mates within 24 studs deal +20% (gold ring under them). A war cry every 14 s
    (1 s wind-up, gold ring) hastes and shields them. Kill it and the pack falters (Slowed 2 s); the next leader
    takes over after 8 s.
  - **Charger**: a 1 s telegraphed lane, a rush for 1.5x Basic that stops on the first body and knocks back, then
    winded for 0.8 s. Chargers that already had a Dash keep theirs, with its wind-up raised to at least 0.75 s.
  - **Summoner**: raises 2 of its `SummonId` (max 3 alive) after a 1.4 s wind-up (circles where they rise). Summons
    give reduced loot and no XP.
  - **Archer**: kites (14-30 studs); when you close within 8 studs it crouches (0.35 s) and hops 11 studs away.
- **Zone casts** (lore-matched): Outskirts jackal Leader, priest Mender, hounds / serpopards Chargers, golem
  Bulwark. Yomi tengu Leader, kappa elder Mender, oni Bulwark, jorogumo Archer, kamaitachi / jiangshi / nian
  Chargers, gashadokuro Summoner (jiangshi). Asphodel spartoi Leader, chthonic spirit Mender, hoplite Bulwark,
  erinyes Archer, keres / whelps Chargers, lemure Summoner (shades). Olympus marble sentinel Leader, harpy Summoner
  (stymphalian birds), talos fragment Bulwark. Frostveil draugr Leader, valkyrie Mender. Labyrinth siren Leader,
  lamia Mender, naga Bulwark, gorgon Archer, minotaur calf / empusa Chargers, hydra spawn Summoner (leeches).
  Gehenna gallu Leader, white abishai Mender, black abishai Bulwark, ifrit / locust Archers, cacodemon Summoner
  (imps). Pandemonium rakshasa Leader, banshee Mender, nuckelavee Bulwark, manticore Archer, tzitzimitl Summoner
  (mara). Totals: Charger 20, Bulwark 10, Leader 8, Mender 7, Summoner 7, Archer 7.
- **New elite affixes** (EliteService, appended to `EliteAffixes.Order`):
  - **Frostnova**: an inner circle, then a ring 0.75 s later. Step out, or step back in after the first. Slows.
  - **Linked**: chained to the nearest camp-mate (pink tether). Damage to either is split 50/50 (kill them
    together), and the chain burns whoever stands across it.
  - **Reflecting**: 1 s of shimmer, then a 2.5 s mirror shell. 35% of each hit comes back, capped at 6% of the
    attacker's max health.
  - **Orbiter**: 3-4 glass orbs circle it for 7 s; touching one hurts.
- **Boss phase mechanics** (`Phases[i].Mechanics`, run by `MobService`; a named callout ("THE LONG WINTER: Stand in
  the light") for anyone within 160 studs):
  - Sunken Warden (golem_warden), phase 2: **Wardstones**. 2 anchored wards; the boss takes 60% less while any
    stands (sand shell).
  - Shuten-doji, phase 2: **Sake Jars**. 2 jars that heal him 1.5%/s until broken.
  - Cerberus, phase 3: **Hellfire of the Three Heads**. 3 fire beams turn 140° over 5 s; move with them.
  - Talos, phase 2: **Red-Hot**. 4 burning pulses chase his target.
  - Hrimthurs, phases 2-3: **The Long Winter**. A cataclysm that hits 45% of max health and freezes anyone outside
    the gold safe circles.
  - Zodd: a new **Frenzy**, a chained double rush (1 s, then 0.75 s wind-ups).
  - Moloch, phase 2: **Offerings**. 3 imps walk to him; each that arrives heals him 6% and bursts. Kill them on
    the way.
  - Lucifer, phase 3: **Fall of the Morning Star**. A 60% cataclysm with 2 safe circles.

  A boss that leashes home returns to phase 1 and clears its wards and adds.
- **Studio debug** (`ServerStorage.DebugCommand:Invoke`):
  - `SpawnPack(name?, "golem,mummified_priest,anubite_jackal", level?, eliteAffixes?)`
  - `SpawnElite(name?, "Frostnova,Linked")`
  - `BossPhase(phase, name?)` and `BossMechanic(index?, name?)` for the nearest boss.
  - `Goto(name?, x, z)` (world studs).
  - `GearUp(name?, rarity?, rank?)` (fresh gear of the hero's level in every slot, plus ability ranks).
  - `SimFight(name?, mobId, level?, kind?, seconds?, affixes?)` (kind "mob" | "elite" | "boss" | "dummy" |
    "tank"; drives the hero's own kit like a bot and returns time to kill, damage taken and saves).

### Balance pass (measured 2026-12-18)

Method: Studio play, hero at each level with `GearUp Rare` (Magic at L1; ranks 1 + level/7), talents unspent. `SimFight`
drives the kit through the bot path (R, E, Q, Secondary, Primary) while a client follow loop walks and faces the target.
The bot never dodges or spreads, so damage taken is an upper bound. Single runs vary about ±15%.

**Solo clear speed**: normal mobs' worth of damage per minute against a sand_wraith dummy (40x health)

| Class | L1 | L15 | L30 | L45 | L60 | L75 | Avg (before) |
|---|---|---|---|---|---|---|---|
| Guardian (solo x1.3) | 36.9 | 39.2 | 42.3 | 28.4 | 25.7 | 25.1 | 32.9 (20.3) |
| Slayer (x1.12) | 30.9 | 40.8 | 37.6 | 33.1 | 31.4 | 31.0 | 34.1 (24.1) |
| Shadow (x0.93) | 31.8 | 40.7 | 34.5 | 34.9 | 25.6 | 31.3 | 33.1 (31.7) |
| Arcanist | 43.2 | 33.3 | 38.3 | 24.0 | 26.2 | 26.1 | 31.9 (31.7) |
| Oracle (solo x1.9) | 25.1 | 36.6 | 25.8 | 48.4 | 28.5 | 29.7 | 32.4 (9.7) |

Spread is now 1.07 (it was 3.3, because the Oracle was crippled solo).

**Survival** against a Frostnova elite at full damage (40x health): net loss in % of max health per second

| Class | L1 | L15 | L30 | L45 | L60 | L75 |
|---|---|---|---|---|---|---|
| Guardian | 3.1 | 2.0 | 3.0 | 2.6 | 4.1 | 3.2 |
| Slayer | 3.7 | 1.4 | 2.1 | 1.7 | 3.9 | 2.2 |
| Shadow | 3.6 | 2.8 | 2.7 | 2.7 | 5.9 | 3.0 |
| Arcanist | 4.2 | 2.1 | 2.2 | 3.7 | 4.4 | 1.4 |
| Oracle | 1.7 | 2.2 | 4.1 | 3.8 | 7.0 | 6.2 |

A stationary hero lasts 15–60 s against an elite it kills in about 10 s, so elites are threatening but fair. A basic mob
hit is 6.5% of hero health at L1 and 10% at L75.

**Solo world bosses** (75 s cap; "saves" = top-ups below 30%; taken = % of max health)

| Boss | Guardian | Slayer | Shadow | Arcanist | Oracle |
|---|---|---|---|---|---|
| Sunken Warden L10 | 68 s, 209% | 68 s, 295% | 51 s, 312% | 97% dealt, 351% | 48 s, 396% |
| Cerberus L35 | 48 s, 163% | 46 s, 194% | 42 s, 178% | 36 s, 196% | 33 s, 317% |
| Moloch L75 (before) | 50 s, 420% | 80% dealt, 880% | 95% dealt, 1096% | died at 37 s | 64 s |
| Moloch L75 (after) | – | 67 s, 402% | – | 46% dealt, died at 38 s | – |

World bosses are meant for a crowd. Before the fix, late boss basics hit 27–34% of a hero's base health
(Warden 13%, Cerberus 18%).

**Halls of Erebus**, one Slayer L60 + 6 companions (a full human group can't be botted):
- Before: the trash took about 230 s with 6 hero deaths, and the group wiped on wave 3. Achlys went 99% → 50%, then the
  group wiped at the Wail.
- After: the trash cleared in 241 s with 1 hero death and no wipe. Achlys went 100% → 60% in 34 s, then the group wiped
  at the Wail at 64 s. The companion-filled Wail is still the wall; the mourners need focusing, which the bot doesn't do.

**Changes**
- `Classes.lua` has two multipliers on ability damage to mobs (ClassService `classMult`; procs and PvP excluded):
  - `DamageMult`: Slayer 1.12, Shadow 0.93.
  - `SoloDamageMult`: Guardian 1.3, Oracle 1.9. It applies only when alone in the open world: no party, not in a raid
    or dungeon run.
- `Leveling.lua DEF_DAMAGE_NORMALIZE` caps late boss damage: Zodd x0.75, Moloch x0.6, Lucifer x0.6.
- `Raids.lua Tuning` changes:
  - `CompanionWeight` 0.6 → 0.45.
  - New `CompanionDamage = 0.7`: enemy damage eases toward it by the companions' share of the group (1 + 6 → x0.74).
    All-human groups are unchanged.
- MobService: two pack Leaders whose packs meet now keep only the earlier one (`LeaderSince`).

## Duels, Coliseum, photo mode and the Season Pass (2026-12-17, section 6b)

- **Duels.** `Shared/Online/Duels` (numbers), `Services/Online/DuelService`, `Controllers/Online/DuelUi`. Challenge from
  the Social panel (DUEL beside a hero in your zone: PARTY / NEARBY rows) or `/duel <name>`; the other gets an
  accept / decline card (`SocialUi.Prompt`, 20 s). Accept: a ring (radius 22) at the pair's midpoint, both placed
  facing each other and healed, 3-2-1, FIGHT. Only the two are enemies: `CombatService.HostilityOverrides` (new hook
  list; `CombatService.IsHostileOverride(source, target)`) flips `CanAffect`'s same-team check for exactly that pair
  (summons count for their owner); WorldService's safe-zone filter and GearStatService's outgoing gear damage honour
  it, so duels work in Helios' Rest too. The arena, VS AI and Trials are untouched (the list is empty there). Losing:
  a blow from the opponent that would kill leaves you at 1 HP (`CombatService.LethalGuards`), leaving the ring for 3 s,
  leaving the zone / world / game, dying to anything else, `/yield` (YIELD button); at 120 s the higher health
  fraction wins (equal: draw). Afterwards both are cleansed and healed. Stats: AchievementService tallies
  `DuelsFought` / `DuelsWon` (shown on the result banner; fed into the Season Pass). Every client draws every ring in
  its zone (client parts in `Workspace.DuelRings`); bystanders within 110 studs get a WATCH chip (orbit camera).
  Net: OnlineAction `DuelChallenge(userId)`, `DuelAccept(fromUserId)`, `DuelDecline(fromUserId)`, `DuelForfeit()`;
  OnlineEvent `DuelInvite`, `Duel` (FireAll), `DuelGone`, `DuelList` (GetState), `DuelWarn`. Attribute `Dueling`.
- **Coliseum.** NPC `Npcs.Coliseum` (Brennus, Lanista; Helios' Rest west side (-420, 258)), dialog OpenScreen
  "Coliseum" -> DuelUi's panel -> `ColiseumJoin`: the hero leaves the world (`WorldService.LeaveWorld`) and is readied
  for ranked in the same-server arena lobby (new `MatchService.SetReady(player, ready)`, the SetReady lobby action's
  checks). When their match is over (attribute `MatchTeam` came and went, `MatchService.IsPlayerBusy` false) they go
  back where they stood (`WorldService.ReturnToWorld`). `ColiseumLeave` (LEAVE QUEUE bar, over the main menu)
  before the match starts. Attribute `ColiseumQueued`. Gap: the ranked match itself uses the arena's existing client
  (MatchController / MatchHudController); live it needs `Config.Match.Mode` x2 humans queued (Studio fills with bots).
- **Photo mode.** `Controllers/Online/PhotoMode`, key `PhotoMode` (default F6). Hides every PlayerGui gui and the core
  UI, suppresses casting (`AbilityController.SetSuppressed`) and walking (new `InputController.SetBlocked(key, on)`),
  free camera via `CameraController.SetOverride` (drag orbit, wheel zoom, WASD pan, Q/E height, within 40 studs of
  the hero), FOV slider, depth of field + blur, filters (Warm / Cool / Noir / Vivid / Sepia: a ColorCorrectionEffect
  on the camera), nameplates toggle, emote poses, SNAP (Space; CaptureService screenshot + save prompt when available,
  white flash), H hides the panel. Restores everything on exit. Local attribute `PhotoMode`.
- **Season Pass + weekly tasks.** `Shared/Online/BattlePass`, `Services/Online/BattlePassService`,
  `Controllers/Online/BattlePassUi` (key `BattlePass`, default `.`; HUD button "★ PASS T<n>" right of the Agora
  button). 30 tiers x 1000 pass XP. XP from the hero's achievement tallies (polled every 2 s; nothing retroactive):
  kills 4, elites 16, bosses 150, bounties 100, quests 60, dungeons 200, world events 120 (+60 won), daily tasks 250,
  duels won 60 / fought 20, weekly tasks 1500. Free track: gold (x level power), Essence, runes, 3 cosmetics; premium
  track: Agora cosmetics + more Essence / runes, unlocked per season for 950 Ambrosia through the new
  `CosmeticService.SpendAmbrosia(player, amount, reason)` (no Robux product of its own). An already owned cosmetic pays
  40 Essence. Weekly tasks: 3 per player per UTC week (Monday) from a pool of 9 tally goals (`BattlePass.Weekly`),
  each 1500 pass XP + gold + 60 Essence; the WEEKLY tab also lists today's existing daily tasks (AchievementService
  "Journal"). Saved account-wide in `profile.BattlePass` (new opaque ProfileService field: default `{}`, load fill,
  save). Season id: `BattlePass.Season()` reads `Shared/Online/Seasons.Current()` (the last started season between
  seasons), else "S1"; a new id resets XP, claims and premium. Net: OnlineAction `GetPass`, `ClaimPassTier(track,
  tier)`, `ClaimPassAll`, `BuyPremiumPass`; OnlineEvent `BattlePass`, `PassXp`.
- **Debug** (`ServerStorage.DebugCommand:Invoke(...)`, Studio): `DuelBot(playerName?, championId?, difficulty?)` (a
  duel against an AI bot at once; bot duels don't count for stats), `EndDuels()`, `PhotoMode(playerName?, on?)`,
  `PassXp(playerName?, n)`, `PassReset(playerName?)`. OnlineAction `DebugDuelBot(championId?)`, `DebugPassXp(n)`.

## Endgame loops: rifts, the weekly boss, Paragon, seasons (2026-12-17, section 4)

- **Rifts** (`Shared/Online/Rifts`, `Services/Online/RiftService`, `Controllers/Online/RiftUi`). Timed, scaling
  dungeon runs, Rift 1..150. Seshat, Warden of the Rift Obelisk (`Npcs.RiftWarden`, Helios' Rest at (-296, 322),
  south of the armourer by the wall; RiftService builds the glowing obelisk beside her) opens the ASCENSION window
  (OpenScreen "Rift"). Hero level >= `Rifts.MinLevel` (50), tier <= your unlocked max, at the obelisk. The opener's
  party (PartyId / Roblox party) within 45 studs comes along (max 4). A rift is a `TrialService.StartOnlineRun` on a
  random realm (Necropolis / Asphodel / Yomi) exactly like a dungeon gate (gear, level, loadout, boons, loot, back
  in front of the obelisk at the end), plus:
  - scaling: opts `MobHealthPower` / `MobDamagePower` = party level power x `Rifts.HealthScale(t)` (1.08^(t-1)) /
    `DamageScale(t)` (1.045^(t-1)) (TrialService.scaling reads them).
  - timer `Rifts.TimeLimit` (9 min) from the moment the dungeon is built; past it the rift goes on for half rewards and
    no unlock; at 2x it collapses (a loss).
  - progress: every run mob's kill adds MobCost (x5 elites, 0 summoned) to a bar of `Rifts.Goal(party)` (80, +35% per
    extra player). Full: the **Rift Guardian** (a Myth boss from `Rifts.GuardianPool`, x5 health) is spawned beside the
    party (RunId = the run, OnlineRun, BossName "<name>, Rift Guardian"). Killing it clears the rift and
    `TrialService.EndOnlineRun(runId, true)` shows the usual results screen. The dungeon's own warden counts as the
    guardian too (a party that reaches the boss room first).
  - XP for every kill to everyone in the rift (as dungeon runs); at the level cap it is Paragon XP.
  - clear rewards per player (`Rifts.Rewards(tier, inTime)`): a share of XpToNext, gold x Power, 2 + t/10 items (the
    first Rare, Legendary from tier 20) dropped at the guardian and collected at the exit, a set-piece roll
    (`CraftService.RollSetDrop(..., { Rift = true })`), Essence, Forge shards (`CraftService.AddShards`). In time:
    +1 tier unlocked (+2 under half the time, +3 under a third), best clear, ladders, season milestones.
  - player attributes during a rift: RiftTier, RiftEndsAt (server time), RiftStartedAt, RiftProgress (0..1),
    RiftGuardian, RiftDone. RiftUi draws the tracker top-left (under the boss line; never the screen centre).
- **Leaderboards.** OrderedDataStores `RiftLadder_v1` (all time) and `RiftLadder_v1_<seasonId>`, scope `All` or
  `Class_<classId>`, key = user id, value `Rifts.Score(tier, seconds)` (tier x 100000 + 99999 - seconds). Written with
  UpdateAsync (keeps the max; retries, budget checked) only on an in-time clear; read with GetSortedAsync(false, 50),
  cached 60 s per board (`Config.Online.RiftLadderCacheTtl`). Studio without `PersistInStudio`: in-memory boards. The
  LADDER tab: ALL + each class, ALL TIME / THIS SEASON.
- **Weekly boss challenge** (`Shared/Online/WeeklyChallenge`, `Services/Online/WeeklyChallengeService`). Each UTC week
  (Monday 00:00) one `MythBoss_*` event is featured (seeded by the week index: the same on every server) with 1-2 of
  Enraged (x1.4 damage), Fortified (x1.35 health), Reinforced (3 adds every 25 s), Warded (invulnerable 5 s and 2 adds
  at 75 / 50 / 25%). WorldEventService gained `MythBossSpawned` / `Rewarded` hook lists and
  `SpawnEventMob(uid, mobId, position, opts)`. The first successful kill each week pays every rewarded hero a chest
  (gold, 2 Legendary+ items, 150 Essence, shards; `Hero.Endgame.Weekly.Week`). ReplicatedStorage attributes
  WeeklyWeek / WeeklyBoss / WeeklyBossName / WeeklyZone / WeeklyMods / WeeklyEndsAt; WorldBossUi's intro line shows
  it; the WEEKLY tab has the details.
- **Paragon** (`Shared/Online/Paragon`, `Services/Online/ParagonService`). `ProgressionService.OverflowXp`: XP at
  `Leveling.MaxLevel` (and the leftover of the level-up that reaches it) fills Paragon levels (120000 x (1 + 0.02p)
  XP each). One point per level into Might (+0.5% Damage, +0.2% vs Elites), Vitality (+0.6% Max Health, +2 Armour),
  Precision (+0.1% Crit, +0.6% Crit Damage), Celerity (+0.15% CDR, +0.1% Move Speed); caps 400 / 400 / 400 / 200.
  The boards' sheet joins the gear sheet through `GearStatService.ExtraSources` (StatSheet caps still apply). Free
  respec. Player attributes ParagonLevel / ParagonXp / ParagonNext: the XP bar shows PARAGON n at the cap
  (WorldHud), nameplates show "80 ◆12".
- **Seasons** (`Shared/Online/Seasons`, a framework). `Seasons.List` (S1 "Season of the Dawn-Ember" 2026-12-01 to
  2027-03-01, S2 after it), `Seasons.Current()` (also read by `BattlePass.Season()`: ids are "S1"...), its own rift
  ladder, milestones (Rift 5 / 10 / 20 / 30 / 50 / 75 / 100 cleared in time: gold, Essence, cosmetics, a title)
  granted once per season. **The cosmetic ids are placeholders** (existing Agora items) until seasonal cosmetics exist;
  titles are stored in `Hero.Endgame.Titles` only. The season chip (top left) opens the SEASON tab.
- **Data.** `Hero.Endgame` (ProfileService keeps it opaque and saves it; `Services/Online/EndgameData` sanitizes):
  `Rift = { Max, Best, BestTime, Clears, Class }`, `Paragon = { Level, Xp, Points }`, `Weekly = { Week }`,
  `Seasons = { S1 = { Best, BestTime, Claimed = { ["10"] = true } } }`, `Titles`.
- **Protocol.** OnlineAction: `RiftInfo`, `RiftStart(tier)`, `RiftLeaderboard(board, season)`, `GetParagon`,
  `ParagonSpend(boardId, n)`, `ParagonReset`, `GetWeekly`. OnlineEvent: `RiftInfo`, `RiftEntering`, `RiftStarted`,
  `RiftGuardian`, `RiftResult`, `RiftLeaderboard`, `Paragon`, `Weekly`, `WeeklyChest`; XpGain carries `Paragon = true`
  at the cap. Keybind `Ascension` (U).
- **Debug** (`ServerStorage.DebugCommand:Invoke(...)`, Studio): `RiftStart(tier?, playerName?)` (anywhere, no level /
  unlock / obelisk checks), `RiftComplete(playerName?, seconds?)`, `SetSeason(id | "clear")`,
  `SetParagonXp(playerName?, xp?)`, `SetParagonLevel(playerName?, level)`, `SetWeek(week | "+n" | "-n" | "clear")`.

## Guilds and housing (2026-12-17, section 6a)

### Guilds
- **Rules** `Shared/Online/Guilds.lua`: found for `CreateCost` (2,500) gold; name 3-24 chars (unique), tag 2-4 letters /
  digits (both TextService-filtered for broadcast; anything the filter touches is refused); 50 members; ranks Leader >
  Officer > Member (`Guilds.CanDo(rank, action)`: officers invite, remove lower ranks, take bank items, set the message
  of the day; only the leader promotes / demotes / hands over the lead). Levels 1-10 (`XpToNext`), perks by level
  (`PerkValues`: +XP %, +gold find %, bank slots 12 / 18 / 24, hall decoration tier).
- **Server** `Services/Online/GuildService.lua`. DataStore `Guilds_v1` (Studio memory unless `PersistInStudio`):
  `g_<id>` record, `m_<userId>` membership hint (the record's Members is the truth; stale hints are cleared on load),
  `n_<lowername>` name reservation. Every write is an `UpdateAsync` that re-checks the rule on the stored record.
  Cross-server: MessagingService topic `PantheonGuilds` (`U` reload, `C` chat, `D` disbanded).
- **Contribution and weekly quests**: every 60 s each server adds its present members' achievement-tally deltas
  (`Kills`, `EliteKills`, `BossKills`, `QuestsCompleted`, `WorldEvents`, `DungeonsCleared`; AchievementService feeds
  them) to the week's progress and the guild XP (`Guilds.Contribution`), stamps the roster (online = seen within
  150 s on any server). Three quests per guild per week (`Guilds.WeeklyQuests`, reset Monday 00:00 UTC), e.g. slay
  2,000 monsters, defeat 5 world bosses; completing one pays guild XP and gold into the bank.
- **Perk hooks** (one-line, guarded): player attributes `GuildXpBonus` (ProgressionService.AddXp multiplies the gain)
  and `GuildGoldFind` (LootService gold piles). Also `GuildId`, `GuildName`, `GuildTag` (Nameplates show `[TAG]` after
  the hero name), `GuildRank`.
- **Bank**: shared gold (members deposit; officers withdraw up to 5,000 a UTC day; the leader freely) and item slots
  (deposit = InventoryService.TakeItem then the record; withdraw = record then Give with a fresh Guid, like trades).
- **Chat**: the panel's CHAT tab or `/g <text>` (`/guild`); `/ginvite <name>`. Filtered for broadcast on the sender's
  server, relayed to members on every server as `GuildChat`, echoed into the Roblox chat window as a system line.
- **Guild hall**: ENTER GUILD HALL (from a town) puts the member in an instanced room (HousingService.EnterRoom,
  `hall_<id>`) furnished from the catalog by level, with the tag over the throne and the week's quest board.
- **Client** `Controllers/Online/GuildUi.lua`, keybind `Guild` (G): found / invitations, ROSTER, BANK (opens the bag;
  right-click / drag deposits), QUESTS (+ perks), CHAT, LOG. Invites pop a SocialUi.Prompt card.
- OnlineAction: `GuildGet`, `GuildCreate(name, tag)`, `GuildInvite(userId | name)`, `GuildAccept(id)`,
  `GuildDecline(id)`, `GuildLeave`, `GuildKick(userId)`, `GuildPromote(userId)`, `GuildDemote(userId)`,
  `GuildMotd(text)`, `GuildChat(text)`, `GuildDeposit(bagIndex)`, `GuildWithdraw(slot)`, `GuildDepositGold(n)`,
  `GuildWithdrawGold(n)`, `GuildHall`. OnlineEvent: `Guild`, `GuildInvite`, `GuildChat`.

### Housing
- **Rooms** `Services/Online/HousingService.lua`: an instanced 60 x 60 room per home / hall, built on first entry in
  `Workspace.Housing.<key>` on a slot grid from (-6000, 300, 16000) (140 studs apart; far south of every zone, clear of
  the arena and Trials) and torn down 60 s after it empties. Entering swaps the MovementValidation region to the room's
  and remembers the way back; LEAVE / the glowing doorway goes back via WorldService.TravelToPoint. WorldService's
  `teleport` now restores the zone region (one line), so a waypoint used from inside a room just works; a 0.25 s poll
  forgets room state when something else moved the body. Entry needs: in the world, alive, out of combat, standing in a
  town (safe zone) or already in a room. Player attributes `InHouse`, `HouseOwner`, `HouseOrigin`, `HouseKind`.
- **Data** `Hero.Housing` (ProfileService: default `{}`, loaded / saved opaque) = `{ Owned = { [id] = n }, Layout =
  { "id|x|z|r|trophy" }, Privacy = "Friends" | "Public" | "Private" }`, sanitized on use.
- **Furniture** `Shared/Online/Furniture.lua`: 22 procedural Part-built pieces (tables, seating, rugs, banners,
  braziers / lamps, plants, decor, the trophy pedestal), 15 x 15 grid of 4-stud cells, `Fits` (rugs on their own floor
  layer, the doorway lane kept clear), shared by the server and the client ghost.
- **Trophies**: any BossRoster boss or zone `Boss.MobId` with `Tally["Kill:<id>"] > 0` (AchievementService) can be set on
  a trophy pedestal (glowing gem + name plaque).
- **Visiting**: the owner must be on this server; Friends (default: Roblox friends + party), Public, Private. The owner
  leaving sends visitors out.
- **NPC** `Npcs.HousingSteward` (Djedi, Helios' Rest east gate, (-268, 298)): opens the housing panel and the guild panel.
- **Client** `Controllers/Online/HousingUi.lua`: steward panel (enter, privacy, visit list, catalog), a slim room bar at
  the top (BUILD / LEAVE), build mode (catalog left, ghost green / red, R turn, LMB place, RMB / Esc cancel, click a piece:
  MOVE / TURN / STORE / trophy). Abilities are suppressed while building.
- OnlineAction: `HousingGet`, `HousingEnter`, `HousingVisit(userId)`, `HousingLeave`, `HousingBuy(id, n?)`,
  `HousingPlace(id, x, z, r)`, `HousingMove(index, x, z, r)`, `HousingRemove(index)`, `HousingTrophy(index, bossId | "")`,
  `HousingPrivacy(mode)`. OnlineEvent: `Housing`.
- **Debug** (`ServerStorage.DebugCommand:Invoke(...)`, Studio): `GuildCreate(name, tag, playerName?)` (free),
  `GuildXp(amount, playerName?)`, `GuildProgress(statKey, amount, playerName?)`, `GuildFlush()`,
  `HousingEnter(playerName?)` (no town check), `HousingVisit(playerName?, ownerName)`, `HousingLeave(playerName?)`,
  `GiveFurniture(playerName?, id | "all", count?)`.
- **Known gaps**: visiting needs the owner on the same server (no offline / cross-server visits); guild invites are
  same-server; guild chat uses its own relay (not a TextChatService TextChannel) so it isn't in Roblox's chat history;
  hall decoration is fixed per level (not player-arranged).

## A living, interactive world (2026-12-17, section 5b)

Secrets, rare named foes, chained and night-only events, and things in the world you can break, topple and lure monsters into.

- **Data**: `Shared/Online/Secrets.lua`.
  - Secrets per zone: 12 in the Outskirts, 9 in every other zone, 84 in all.
  - Each one sits near a region landmark: the region centre plus a hashed angle and distance, nudged out of the zone collision on a fixed spiral. It lands in the same place on every server.
  - The same file holds the rare named foes (3-5 per zone), the night settings and the night events.
- **Secrets** (`Services/Online/SecretsService.lua`). Built when the zone is built, in `World.<Zone>.Secrets`. The F prompt reuses the `WorldEventObject` tag with `EventUid = "Secret"`, so WorldEventUi draws it and WorldEventService ignores it. Kinds:
  - **Chest**: open it.
  - **Wall**: a walled alcove. Break the cracked wall (3 hits), then open the chest.
  - **Urns**: break the urns. The gold-marked one uncovers the chest.
  - **Shrine** (puzzle): Braziers (light them in the order of their pips; a wrong order puts them all out), Plates (step on all 4 within 14 s) or Statues (turn them until all three face the sun dial). A solve pays every hero within 45 studs who hasn't solved it yet. The shrine resets after 45 s.
  - **Lore**: a tablet. Reading it opens the reader and adds the page to the Journal's new LORE tab.
  - **Cursed**: breaking the seal releases 2 waves of the region's mobs. Clear them within 100 s and every hero near is paid: in full if they hadn't found it, a gold share if they had.
- **Found state** is per hero in `Hero.Secrets = { [id] = true }` (ProfileService: default, load fill and save). World state (a broken wall, lit braziers, a cursed chest's waves) is shared by everyone.
- **Rewards** come from `Secrets.Config.Rewards`. Gold is 10 x Gold x Power(region level). Items use MinRarity, and the Xp share is of XpToNext.
- **Tally stats** for achievements: SecretsFound, PuzzlesSolved, LorePages and CursedChests.
- **Map**: the world map shows "◆ Secrets 3/12 · ♦ Lore 1/2" for your zone.
- **Rare named foes** (`Services/Online/RareSpawnService.lua`):
  - Each one rolls 12% every 60 s once off its 15-25 min cooldown, while a hero is in its zone.
  - It rises in its region at that region's top level +2, as an elite base with x4 health and the golden plate (`WorldEventNamed` + EventNamed / EventTitle).
  - Heroes in that region hear "A rare foe stirs nearby" (a notice on the right). The zone gets a map marker.
  - Every hero who hurt it gets a Rare+ item, 10 Essence and RareKills.
  - Alone for 4 min, it leaves.
  - EliteService, if present, is offered the model (`Decorate`, `Apply` or `MakeElite`, guarded).
- **Chained events** (WorldEvents + a small `finish` hook in WorldEventService):
  - `NextOnSuccess` / `NextOnFail` name the follow-up event, `ChainDelay` the wait before it starts, and `ChainSuccessText` / `ChainFailText` the zone toast.
  - A follow-up starts only while heroes are still in the zone. Follow-ups are `ChainOnly` and are never scheduled on their own.
  - Chains:
    - Golden Caravan success → Jackal Reprisal (Assault) → Hunt: the Jackal King.
    - Golden Caravan failure → Hunt: the Caravan Thieves.
    - Oni Raid success → Hunt: the Oni Warlord.
    - Soul Tide (either result) → Hunt: the Herald of the Tide.
- **Night** (reads `WorldClockService.Phase()`):
  - Camps with a hero within 220 studs grow up to 2 spectral variants each per night, at most 10 per zone. They have x1.7 health, x1.3 damage and +1 level, and glow (a light and wisps on the root; SecretsUi tints the body). They pay +100% XP to everyone who hurt them (SpectralKills) and fade at dawn.
  - Night-only events (`NightOnly`) rise once a night with a 70% chance, when no other scheduled event is running:
    - Night of the Restless (Outskirts, Rifts on the Priests' Causeway).
    - Hyakki Yagyō: the Night Parade (Yomi, a Hunt).
- **Interactive environment** (`Services/Online/InteractablesService.lua`). Each camp outside a town gets 2 powder kegs, one trap (spike or fire), and a cracked pillar on about every other camp.
  - Breakables are tiny combatants on team "Props" (`Objective = true`, so mobs ignore them). They exist only while a hero is within 170 studs.
  - A DamageFilter makes every hit chip exactly 1. Click-to-attack, abilities and AoE all work. HealthBarController hides their bars.
  - **Kegs** explode: 32% / 14% / 4% of a normal / elite / boss mob's max health within 14 studs, credited to the hero who broke the keg. Nearby kegs chain. Heroes take 5%.
  - **Pillars** (3 hits) topple away from the hitter: 45% damage and a 1.5 s stun in a 17 x 7 strip.
  - **Spike traps** arm when stepped on (0.6 s), then spike mobs hard and heroes lightly.
  - **Fire vents** burn on a 6.5 s cycle, with a warning glow first.
  - Lure mobs across them. Kills by the environment count as PropKills.
- **Achievements**: secrets_1/25/60, puzzles_3, lore_8/16, cursed_1, rares_1/15, spectral_25, props_20.
- **Client** (`Controllers/Online/SecretsUi.lua`, started after WorldEventUi):
  - Found claimables go dark locally.
  - Notice cards appear on the right and pass clicks through (OnlineUi.PassThrough).
  - Also: the lore reader, the LORE tab builder (`JournalUi` calls `SecretsUi.BuildLore`), the map badge, rare and revealed map markers, prop health-bar suppression, and ghostly spectral bodies.
- **Debug** (`ServerStorage.DebugCommand:Invoke(...)`, Studio):
  - Secrets: `RevealSecrets(playerName?)` (light columns and map markers for your zone's secrets, 90 s), `SecretsState(zoneId?)`, `SecretsReset(playerName?)`, `SecretSolve(secretId)`.
  - Rares and night: `SpawnRare(rareId?)`, `SetNight(false?)`, `RareState()`.
  - Events: `WorldEventChain(defId, "Fail"?)` (ends a running event to fire its chain, else starts it).
  - Props: `InteractablesState()`, `InteractablesRespawn()`.
- **Known gaps**:
  - Not tested in Studio (no Studio access this pass).
  - Placement is computed, not hand-checked: some spots may sit in odd corners. Watch for this most in the Broken Maze (radius 270) and in heavily propped regions.
  - Spectral tint is client-side and may be overridden by MobBody hit flashes.
  - Explosions and pillars hit mobs, not other players' props.
  - Night events rise only once per night per zone.

## Gathering, fishing, professions (2026-12-17, section 5a)

Five professions on the one hero: **Herbalism** ●, **Mining** ◆, **Fishing** ▼ (gathering), **Alchemy** ✚ and **Cooking** ★ (making). Levels 1-50, XP curve `floor(50 * level^1.35)` (Shared/Online/Professions).

**Data.** `Shared/Online/Professions.lua` (skills, per-zone tiers + level requirements `TierReq = {1,6,12,18,24,30,37,44}`, materials, node kinds, consumables, recipes, stations) and `Shared/Online/Fish.lua` (~50 species: 2 junk + 6 per zone, rarities Common/Uncommon/Rare/Epic/Trophy with fight difficulty 1-5, time-of-day and weather conditions, weights, prices, `Fish.Roll`, `Fish.MinFight`).

**Hero fields** (ProfileService defaults + load fill): `Materials = { [materialId] = count }` (herb_*, ore_*, gem_*, seed_*, fish_<speciesId>) and `Professions = { Skills = { [skill] = totalXp }, Journal = { [fishId] = { N, Best } }, Bag = { [consumableId] = n }, Buffs = { Elixir?, Meal? = { Id, Until } }, Daily = { Day, Fish, Need, Done } }` (validated once per session by ProfessionService).

**Server.**
- `Services/Online/ProfessionService` - owns the fields. API: `Level(player, skill)`, `AddXp`, `Count`, `GetMaterials`, `Give(player, id, n)`, `Take(player, { [id] = n })` (atomic), `GiveConsumable`, `SpendConsumable`, `BuffValue(player, stat)`, `RecordFish`, `RegisterStation`/`NearStation`. Actions: `ProfGetState`, `ProfCraft(recipeId, times)` (at an Alchemy Table / Cooking Fire), `ProfUse(id)`, `ProfQuickPotion`, `ProfBeltSet(slot 2-4, id?)`, `ProfBeltUse(slot 2-4)`, `FishSell(fishId | "all", count)`, `FishDaily`, `FishBuyLure(count)` (the last three near the Fishmonger). Potions heal (30 s shared cooldown); elixirs + meals are timed buffs (one of each): Damage / Guard via a CombatService DamageFilter, Regen on a 2 s tick, ProfXp, FishLuck, GatherSpeed. Events: `Professions`, `ProfLevel`, `ProfCrafted`, `ProfUsed`.
- `Services/Online/GatheringService` - per built zone, procedural herb / ore nodes per region (seeded by zone id, cap 70/zone; placement in `ProfessionPlacement` avoids props, waypoints, exits, gate, boss, safe zones, NPCs, camps and anything tagged with Secret/Hidden/Rare/Shrine/Chest/Interact/WorldEventObject/Treasure/Cache), plus an Alchemy Table and a Cooking Fire by each town waypoint. Tags: `GatherNode` (attrs NodeId, NodeKind, Skill, Req, Verb, NodeName, ZoneId, Tier), `ProfessionStation` (Station, StationName, ZoneId). Nodes deplete **per player** (respawn 75 s herbs / 110 s ore). `GatherStart(nodeId)` channels 2-2.8 s (cancelled by moving > 2.5 studs or taking damage, refused 3 s after a hit); yields 1-3 + skill bonus, rare finds (gems / seeds), XP. Events `GatherNodes`, `GatherChannel`, `GatherCancel`, `GatherDone`.
- `Services/Online/FishingService` - spots at dock ends (`DockDeck` decor), terrain water banks (zone Terrain Water entries, raycast-checked) and, if a zone has fewer than two, a small built spring pool by the start waypoint; tag `FishingSpot` (SpotId, ZoneId, Water). Flow: `FishCast(spotId)` -> bite after 4-11 s (faster with level, x0.6 with a Glimmer Lure) -> `FishBite` window 1.25 s -> `FishHook` (early = spook, pushes the bite back) -> species rolled server-side (zone, skill, luck, lure, `WorldClockService.Phase` + `Weather`) -> `FishFight { Rarity, Difficulty, Known, Name? }` -> client tension minigame -> `FishLand(success, reason)`; the server rejects a landing faster than `Fish.MinFight(difficulty)`. Moving > 3 studs, damage, zone change or `FishStop` end it (`FishEnd { Reason }`). Player attributes `Fishing`, `FishingWater`, `FishingState` (Wait / Bite / Fight) drive everyone's rod visuals.

**NPC.** `Fishmonger` (Old Hapu, by the oasis pool in Helios' Rest) - dialog `OpenScreen "Fishmonger"`: sell fish, buy lures, the daily catch (deliver N of a named fish for gold, XP and lures).

**Client.** `Controllers/Online/GatheringUi` (one F prompt for nodes / stations / spots, yielding to NPCs, dialogs and event prompts; channel bar, per-player node hiding, sparkles), `FishingUi` (rod, line Beam, bobber, splashes, spot ripples + jumping fish, hook button, tension minigame: hold F / REEL, catch card, trophy burst), `ProfessionsUi` (window on **V**: Skills / Materials / Bag / Journal / Alchemy / Cooking; the Fishmonger window; the item hotbar docked right of the ability bar: slot **1** = keybind `QuickPotion` (strongest healing potion), slots **2-4** = `BeltSlot2-4` (any potion / elixir / meal, set from the Bag tab; a new elixir or meal fills an empty slot itself; right-click clears; saved as `Professions.Belt`), buff chips above it). Cancel Cast moved to **5**. Healing potions also drop from world mobs (`Professions.PotionDrop`: 4% a kill, 35% elites, 2 from bosses, tier by mob level; LootService ground kind `Potion`, picked up by walking over it), and merchants sell the Greater Healing Draught from level 35. Out of combat (no damage dealt or taken for `Config.Online.RestDelay` 5 s) an open-world hero regenerates `RestRegen` 4% of max health a second (WorldService `restTick`; not in raids, dungeon runs or Trials; written to Health directly, so no heal numbers and no heal procs).

**Achievements.** Stats tallied: `Gathered`, `Gathered:Herb|Ore`, `FishCaught`, `Fish:<rarity>`, `TrophyFish`, `FishSpecies` (max), `Crafted`, `DailyCatches`, `Prof:<skill>` (max level). Achievements gather_50, gather_500, fish_1, fish_100, fish_species_20, trophy_fish, crafted_25.

**Hooks for the Forge (CraftService).** Ores and gems are plain materials: read them with `ProfessionService.GetMaterials(player)` / `Count(player, id)` and spend them with `ProfessionService.Take(player, { ore_copper = 5, gem_sunopal = 1 })` (returns false and takes nothing if short). Ore ids by zone tier: ore_copper, ore_iron, ore_soulsilver, ore_orichalcum, ore_rimesteel, ore_daedal, ore_brimstone, ore_adamant; gems gem_sunopal, gem_moonstone, gem_frostsapphire, gem_hellruby.

**Debug** (Studio, ServerStorage.DebugCommand): `GiveProfMaterials(id | "all" | "herbs" | "ores" | "fish", count?, playerName?)`, `SetProfession(skill, level, playerName?)`, `GiveConsumable(id | "all", count?, playerName?)`, `SpawnFishBite(playerName?)` (the current cast bites now), `RespawnNodes(playerName?)`, `GatherNodes(zoneId?)`, `FishSpots(zoneId?)`.

**Known gaps.** No gathering / casting character animation (the rod is a client prop); the minigame is client-simulated, bounded only by the server's minimum fight time; placement is computed, not hand-checked (stations can fail to fit in crowded towns - a warning is printed); the Fishmonger only stands in Helios' Rest. Not tested in Studio.

## Dungeon Finder (2026-12-18, project 1)

- **Files.** `Shared/Online/Raids` (activities, roles, companions, the raid's data and tuning, the vendor),
  `Services/Online/FinderService` (queue, matchmaker, ready check, launch), `Controllers/Online/FinderUi` (window, HUD
  chip, ready check card), `Controllers/Online/RaidUi` (group frames). Keybind `DungeonFinder` (Comma); Melinoë's
  dialog has a "Dungeon Finder" choice too (OpenScreen "Finder").
- **Activities** (`Raids.Activities`): The Necropolis (Lv 8), Yomi Shrine (Lv 18), Asphodel Depths (Lv 28): dungeons
  of 5 (1 tank / 1 healer / 3 damage); The Halls of Erebus (Lv 35): the raid, 10 (2 / 2 / 6).
- **Roles** come from the class (`Raids.RolesOf`): the Guardian tanks or deals damage, the Oracle heals, the rest
  deal damage. The window starts on the class's primary role. Icons: Tank ◆ (blue), Healer ✚ (green), Damage ⚔ (red).
- **Queueing.** Solo, or a party leader for the whole party (the others queue as their class's primary role). Out of
  any run, at the activity's MinLevel. The HUD chip under the Pass button shows the activity, time in queue and the
  estimated wait; the window shows the seats found so far, LEAVE QUEUE and START WITH COMPANIONS.
- **Matching** every second per activity: oldest tickets first while their roles fit. Full group: proposed at once.
  A partial group: when its oldest ticket has waited `BackfillAfter` (20 s dungeons, 30 s raid; Studio 10 s), or its
  leader pressed START WITH COMPANIONS. Empty seats are filled with AI companions (`Raids.Companions` per role, tanks
  and healers first, at most 4 in a dungeon and 6 in the raid), so one hero alone can always go in.
- **Ready check** (`Raids.ReadyCheck`, 20 s): every player gets the card (seats with role icons, ◆ accepted / ◇
  waiting, a draining bar, ACCEPT / DECLINE; a sting if `ReadyCheckSound`). All accept: the group goes in
  (dungeons: `DungeonGateService.StartGroupRun`; the raid: `RaidService.Launch`) and everyone comes back where they
  stood. A decline or lapse: that player leaves the queue, the others keep their place.
- **Companions** are BotService champions scaled to the group (attribute `CompanionPower` = `Leveling.Power(level)`:
  max health on spawn, outgoing damage and healing through CombatService filters) and carry `LfgRole`.
- **Group frames** (RaidUi, left edge) replace the Trials roster and SocialUi's party frames while the player has
  `LfgGroup`: health, role icon, DOWN, Umbral Weight stacks.
- **Engine hooks** (small, guarded): `TrialService.StartOnlineRun` opts `MaxPartySize`, `AllyBots`
  ({ ChampionId, Name, Role }), Online hooks `Bot(run, member, model)`, `Room(run, room)` ("Scripted": the room's
  waves are the caller's), `Wipe(run)` (true: the caller resets the encounter), and `NoStandRevive`;
  `TrialService.GetRun / ClearOnlineRoom / ResetOnlineRoom / ReviveOnline`. `DungeonGateService.StartGroupRun(players,
  realmId, extra)` with `Returns` (per-player way home) and `Finished`. `ClassAbilities.ResurrectHooks`.
- **Protocol.** OnlineAction `LfgInfo`, `LfgQueue(activityId, role)`, `LfgLeave`, `LfgRespond(proposalId, accept)`,
  `LfgStartAnyway`. OnlineEvent `Lfg`, `LfgProposal`, `LfgGroup`. Player attributes `LfgQueued`, `LfgGroup`,
  `LfgRole`. Settings (Gameplay, "Group Content"): `RaidTimers`, `ReadyCheckSound`.
- **Debug:** `FinderBots(seconds | "off")`, `FinderStatus()`, `FinderQueue(activityId?, role?, playerName?)`.

## Raid: The Halls of Erebus (2026-12-18, project 1)

- **Files.** `Shared/Trials/Dungeons/Erebus_Halls` (layout), `Shared/Trials/MobDefs/Erebus_realm` (realm "Erebus")
  and `MobDefs/Erebus` (raid mobs), `Shared/Online/Raids` (`Raids.Erebus`: bosses, tuning, loot; vendor),
  `Services/Online/RaidService` (encounters, loot, vendor), `Controllers/Online/RaidUi` (boss bar with phase
  markers, DBM-style timer bars, vendor window), `Controllers/Online/RaidFx` (banners, alerts, the dark, the void,
  one-shot effects). DungeonLighting preset "Erebus"; TelegraphController's gold `Danger = "Safe"` circles (soaks).
- **Layout.** Start -> corridor -> **Hall of Hollow Kings** (trash) -> corridor -> **Achlys' Weeping Court** (mid
  boss) -> corridor -> **The Unlit Throne** (final boss). RaidService reskins the greybox in obsidian and slate with
  violet light, pillars and a throne. Every scripted room is entered through TrialService's Online `Room` hook; the
  gates close behind the group until the room is cleared.
- **Trash:** 3 packs of Hollow Kings, Umbral Shades, Erebic Keres and a Night-Fed Lemure elite (EliteService affixes:
  Frozen, Mortar, Arcane + Vampiric). 5 Umbral Shards per clear.
- **Achlys, the Death-Mist** (mid boss): Tears of Achlys (spread: circles on players that leave mist pools), at 50%
  the Wail (mourners rise). 15 shards; lockout key `achlys`; achievement "Mist-Parter".
- **Erebus, the Unlit** (final boss):
  - P1: **Umbral Weight** (a stack every 3 s on his target, +8% damage taken from him each, max 10; decays when he
    looks away): tanks swap at 5 (a companion tank taunts with `MobService.Taunt`; a player tank gets "TAUNT EREBUS
    NOW!", and 8 s later he turns on them anyway); anyone else holding him is taunted off at once. Umbral Cleave
    (cone), Nightfall Slam (frontal lane), Heralds of Night every 26 s (each living one: -10% damage he takes).
  - P2 (66%): **the dark**: the screen grades down, 3 light orbs carry the hall, Gloom (4%/s) outside the light,
    Umbral Shades hunt players (the light burns them), the Wail of Erebus (raid-wide pulse every 15 s, ramping 15%
    each), soak circles every 20 s (gold "Safe" circles with a count; unheld: 45% raid-wide).
  - P3 (33%): **the split** into Dusk-Half and Night-Half (two bars); a half that dies alone reforms at 50% unless the
    other dies within 10 s. The void closes in (radius 88 -> 34, 12%/s outside) and he enrages at 150 s.
  - 30 shards; lockout key `erebus`; achievement "Bane of the Unlit" (title).
- **Scaling.** Health x `Leveling.MobPower(group level)` x (1 + 0.45 x (members - 1)), a companion counting 0.6;
  damage x MobPower; mechanics hit for a fraction of each victim's max health.
- **Wipes and resurrection.** During a boss fight nobody is stood back up (`NoStandRevive`): only the Oracle's
  Resurrect (`ClassAbilities.ResurrectHooks` -> `TrialService.ReviveOnline`) or, with every player down, a healer
  companion's battle resurrection (2 per encounter, 4 s cast). Out of those: "THE RAID HAS FALLEN": the encounter is
  called off and 3 s later everyone gets back up at the hall's door, the boss reset, free to pull again.
- **Loot.** On a kill the boss's chest opens (gold beam). Each player not yet locked out for that boss this week
  (`Hero.Endgame.Raid.Lockout[boss] = WeeklyChallenge week`) gets gold, XP, shards, a piece of their class's
  **Raiment of the Unlit** (35% Achlys / 70% Erebus) or a Legendary-or-better roll. Locked-out players still get XP.
  The Finder window shows each boss AVAILABLE / LOOTED and the reset time.
- **Raiment of the Unlit** (`ItemSets`, `RaidOnly`: never from world drops or the Forge): one set per class
  (`unlit_guardian`, `unlit_slayer`, `unlit_shadow`, `unlit_arcanist`, `unlit_oracle`; `ItemSets.RaidSet(classId)`).
- **Umbral Shards and Melinoë.** Melinoë (`Npcs.UmbralVendor`, Helios' Rest at (-362, 334)) sells for shards: the
  Unlit helm (60), chest (90), any piece (75), an Umbral Cache (40: a Legendary-or-better item) and the title
  "Lightbringer" (250; achievement `raid_lightbringer`).
- **Achievements:** `finder_5` (5 Finder groups), `raid_achlys` ("Mist-Parter"), `raid_erebus` ("Bane of the
  Unlit"), `raid_clears_5` ("the Lightkeeper"), hidden `raid_lightbringer` ("Lightbringer") and `raid_flawless`
  (Erebus without a wipe: "the Unbroken").
- **Data.** `Hero.Endgame.Raid = { Shards, Clears, Kills = { [boss] = n }, Lockout = { [boss] = week } }`
  (`EndgameData.Raid`).
- **Protocol.** OnlineAction `RaidInfo`, `RaidVendorBuy(itemId)`. OnlineEvent `Raid` (encounter state: bosses,
  phase, timers, light orbs, void, split), `RaidFx` (Banner, Alert, Pulse, Split, Chest, Wipe, Soak, ShadeBurn),
  `RaidVendor`. Player attribute `InRaid` (run id); model attribute `UmbralWeight`; boss attributes `RaidBoss`,
  `BossPhase`, `Shrouded`.
- **Debug:** `RaidStart(playerName?)` (the raid now with companions, no queue), `RaidSkip()` (finish the current
  trash / boss), `RaidPhase(n)` (Erebus to phase n), `RaidWipe()`, `RaidStatus()`, `RaidResetLockout(playerName?)`,
  `RaidShards(n, playerName?)`. `TrialGoto(roomId)` walks the group into a hall (H, A, T).

## The Agora Exchange (2026-12-18, project 2)

One player market for every server: list gear, materials and consumables for a buyout price; buy from anyone, even
players on other servers or offline. (Not to be confused with the Agora *vanity shop*: that sells cosmetics for
Ambrosia; the Exchange is player-to-player gold trading.)

- **Files.** `Shared/Online/Exchange.lua` (rules shared by server and client: prices, deposit, tax, durations, the
  soulbound rule, categories, filters, sorts, search matching), `Services/Online/ExchangeStore.lua` (storage: one
  interface, a Live backend and a Memory backend), `Services/Online/ExchangeService.lua` (actions, escrow, claims,
  browse cache, history, debug), `Controllers/Online/ExchangeUi.lua` (window, HUD mail chip). Hooks:
  ProfileService (`Exchange` field, `Item.Bound`), ProfessionService (`ConsumableCount`, `TakeConsumable`),
  QuestService and RaidService (set `Bound`), GuildService (bound items can't go in the guild bank), TradeService
  (bound items can't be traded; debug bot), ItemTooltip (shows the bound reason), Npcs (`AgoraBroker`), Keybinds,
  SettingsSchema + SettingsUi + GraphicsSettings (Trading section).
- **Rules.** Buyout only (no bidding). Price 1 to 10,000,000 gold (the whole stack). Durations 12 / 24 / 48 h.
  Listing deposit 1% / 2% / 3% of the price (min 1, max 50,000): refunded when it sells, kept on cancel or expiry.
  5% sale tax (floored) taken from the seller's proceeds. Max 20 active listings per hero. Stacks up to 9,999.
  A gold payout that would pass `MaxGold` stays in the mailbox until there's room.
- **Soulbound (`Exchange.IsBound`).** Can't be listed, traded or put in the guild bank: items with `Bound = true`
  (quest rewards, Melinoë's shard purchases), every Mythic, and every piece of a `RaidOnly` set (the Raiment of the
  Unlit). Bound items show "◆ SOULBOUND ..." in the tooltip and a lock in the SELL grid. World drops, crafted and
  Forge items stay tradeable, so the market has supply.
- **Where.** Within 18 studs of an Agora Broker (Philon, `Npcs.AgoraBroker`, Helios' Rest at (-316, 288), between the
  Merchant's stalls; dialog "Open the Exchange.") or anywhere inside a town's safe zone (`WorldService.InSafeZone`)
  with the hotkey (default **;** "Exchange", Settings > Controls). Never in dungeons, raids, trials or homes, and
  never in combat. The rule is checked on every server action, not just on open.
- **Window.** BROWSE (text search over item names, bases and sellers; category list; rarity chips; item level range;
  stat filter; "usable by my class"; sort by price, level or newest; 10 rows a page; hover a row for its tooltip with
  compare and a price-history strip: last 20 sales, average, sparkline), SELL (bag grid, materials and consumables
  list, quantity, buyout with a suggested price, duration, deposit / tax / you-receive summary, recent sales; drag or
  right-click from the inventory works while SELL is open), MY LISTINGS (time left, CANCEL), MAILBOX (sales,
  purchases, returned items; COLLECT / COLLECT ALL). Confirm dialogs on list, cancel and buy (buy confirm can be
  turned off: setting ExchangeConfirmBuy). HUD chip "◆ AGORA MAIL n waiting" opens the mailbox. Toast when something
  of yours sells (setting ExchangeSaleAlerts, server-side).
- **Escrow and dupe safety.** Listing: the item (or stack) and the deposit leave the hero first, a seller claim with an
  escrow backup goes in the hero's own profile (`profile.Exchange.Open[id]`), the profile saves, then the DataStore
  record `l_<id>` is written `Active` and indexed. Buying: the buyer's gold leaves and a buyer claim is written, then
  ONE `UpdateAsync` moves the record `Active -> Sold` only if it's still Active, unexpired and at the price the buyer
  saw; the buyer's id + idempotency key is stored on it, so a retry after a timeout sees its own sale and doesn't buy
  twice. A lost race refunds the buyer's gold from the claim. Cancel / expiry are the same transition to
  `Cancelled` / `Expired`. Nothing ever writes another player's profile: every hero settles their own claims against
  the record (on load, every 60 s, on open, on a MessagingService "Sold" ping) and each claim is applied once by
  removing it in the same profile mutation that pays it out. Records are flagged SellerDone / BuyerDone and removed
  when both sides are settled. A seller claim whose record never got written resolves `Void` and gives the item and
  deposit back. Max 60 open claims per hero.
- **Live backend** (servers, or Studio with `Config.Online.PersistInStudio = true`): DataStore `AgoraExchange_v1`
  (`l_<id>` records, `h_<key>` price history: last 20 sales per base+rarity, or per material / consumable id),
  MemoryStore SortedMaps `AgoraIdx_v1_<category>` (key = listing id, sort key = price, TTL = expiry, value = a small
  summary) for browse, MessagingService `PantheonExchange_v1` for sale pings. Retries with backoff (0.5 / 1 / 2 / 4 s).
  Browse reads up to 1000 listings per category and caches them 15 s per server. If the DataStore can't be opened at
  start the server runs the Memory backend instead (logged); later Live errors fail that action (after retries) and
  refund it, they don't switch backends.
- **Memory backend** (Studio by default): the same interface in tables, server-local, gone on stop.
- **Anti-abuse.** Per-action cooldowns (search 0.35 s, sell 1 s, buy 0.75 s, ...), one buy / sell / cancel / collect at a
  time per player, price bounds, item / stack / gold re-checked on the server, Live requires a saveable profile,
  transaction log (`[Exchange] ...` lines in Studio, `MarketLog` keeps the last 200).
- **Protocol.** OnlineAction `ExchangeOpen`, `ExchangeState`, `ExchangeSearch(query)`, `ExchangeHistory(key)`,
  `ExchangeQuote(spec)`, `ExchangeSell(spec, price, hours)` (spec = `{Kind="Item", BagIndex}` or
  `{Kind="Material"|"Consumable", Id, N}`), `ExchangeBuy(id, price)`, `ExchangeCancel(id)`, `ExchangeCollect(id |
  "all")`. OnlineEvent `Exchange` (Open?, Gold, Mine, Mail, MailCount, Active, Max, Backend), `ExchangeResults`,
  `ExchangeHistory`, `ExchangeMail`, `ExchangeDone`, `ExchangeSold`. Profile field `Exchange = { Open = { [id] =
  claim } }`; item field `Bound`.
- **Debug.** `MarketSeed(count?, playerName?)` (fake sellers' listings + some price history), `MarketList()`,
  `MarketExpire(playerName? | "all")`, `MarketClear()` (real sellers get their items back by mail), `MarketBotBuy(
  playerName?)` (the "Agora Bot" buys your cheapest listing, so the seller side can be tested solo),
  `MarketGold(n?, playerName?)`, `MarketState(playerName?)`, `MarketLog()`. Call with
  `ServerStorage.DebugCommand:Invoke("MarketSeed", 40)` (no target-name argument first).
- **Known gaps.** The Live backend (DataStore UpdateAsync races, MemoryStore paging, MessagingService pings, two
  servers buying the same listing) is written but only the Memory backend has been run (Studio). MemoryStore's
  quota (64 KB + 1 KB per player in the experience) caps the index on small games; browse reads at most 1000
  listings per category. No bidding, no buy orders, no partial stack buys.

## Trading (2026-12-18, project 2 additions)

Direct two-player trades already existed (`TradeService.lua`, `TradeUi.lua`, wave 3); project 2 hardened them.

- **Start one:** Social panel (PARTY / NEARBY rows: TRADE) or chat `/trade <name>`. Right-click on a player in the
  world isn't used: right mouse is the second attack.
- **Flow:** each side offers bag items and gold, LOCK, then both CONFIRM; the swap is atomic and every moved item gets
  a new Guid. Any change unlocks both sides. Cancelled on distance (> 40 studs), death, combat, a zone change,
  leaving the world or the server.
- **New:** soulbound items can't be offered (toast); the debug bot `TradeBot(playerName?)` opens a trade with
  "Hermes the Trader" (a Rare and a Legendary at your level and 250 gold; he locks and confirms after you), so the
  whole flow can be tested solo. Items given to the bot are destroyed (logged); bot trades don't count for
  achievements.

**Verified in Studio (2026-12-18, Memory backend):** seeding, browse / category / rarity / level / stat / text
search and sorts, listing gear and a material stack (item leaves the bag, deposit taken), buy (gold leaves, mailbox,
collect into the bag), re-buy and stale-price refusals, cancel (item back by mail, deposit kept), forced expiry,
20-listing cap, soulbound and price-bound refusals, a bot purchase paying the seller via mailbox (683 - 34 tax + 13
deposit = 662), HUD mail chip, broker dialog, blocked inside a home, TradeBot trade end to end (bound Mythic refused).

## Main Story: The Shattered Pantheon (2026-12-18, project 3)

One storyline across the whole world, one act per zone in level order, on its own **MAIN** quest track. The zone
story chains (Dawn-Ember, She Who Rises) and every side questline stay as they were; the main story sits above them.

**The plot.** The gods of three worlds once sat at one hearth on Olympus: the Pantheon. Erebus, the Unlit (the
primordial dark under everything, Nyx's brother) rose through the cracks of the world and shattered them; their light
fell everywhere as embers, and one ember woke in Helios' Rest as the hero (the Godforged). In each zone the dark has
bent a power to its will: freeing the god it holds and breaking its servant is one act. Each act names a little more
of the hidden enemy, until Nyx says his name in Act VIII, the hero relights the Pantheon Flame on Olympus, and
Melinoë opens the way into the Halls of Erebus (the raid).

**Acts** (Shared/Online/Story.lua; quests `m<act>_<name>`, gods freed in their champion bodies):

| Act | Zone (levels) | Guide | Story boss (freed god) |
|---|---|---|---|
| I The Ember Wakes | Outskirts 1-15 | Ithra (the Oracle), Merit, Khepri's echo | Plutus, the Hollow Hoard (Plutus) |
| II The Lanterns Go Out | Yomi 15-25 | Shirabe, blind miko | Atlach-Nacha, the Weaver Below (Tamamo); patron pledge |
| III The Pale King's Door | Asphodel 25-35 | Makaria | Pluto, the Unlit King (Maren) |
| IV The Shattered Throne | Olympus 35-45 | Hestia | Icarus, Who Flew at the Black Sun (Liora); "EREBUS" carved in the throne |
| V The Long Night | Frostveil 45-55 | Gróa, the völva | The Wendigo, the Starving Frost (Skadi) |
| VI The Thread and the Maze | Labyrinth 55-65 | Asterion, the Bull Who Wept | Aphrodite, Mask of Want (Ariadne) |
| VII The Ledger of Ash | Gehenna 65-75 | Virgil, Bront | Titivillus, the Infernal Scribe (Bront freed earlier) |
| VIII The Unlit | Pandemonium 75-80, then Olympus and Helios' Rest | Beatrice, Nyx, Melinoë | Astaroth, Herald of the Unlit (Nyx); finale |

**Quests** (* = Choice, E = escort, D = defend, B = story boss, P = patron pledge):

- I: Born of Embers* (opening scene; Ithra) · The Sun Will Not Rise (relight 3 sun-braziers on the road to the east
  gate, 5 sand wraiths; no turn-in) · The Dark Beneath the Sand (B the Unlit Colossus at the Dune Fringe; the class god
  answers: a borrowed Champion Form; Rare weapon + Sand-Skiff) · The God in the Ember (Ithra explains the patrons) ·
  Shadows at the Crossing (reach Sphinx Crossing; D 40 s) · The Pilgrim's Road (E Amunet across the Hound Flats, two
  ambushes) · Echo of the Scarab (6 golems, wake the sun-altar, talk to Khepri) · Gold Gone Dark (mimic pithoi, unlit
  coins, 3 urns in the Gilded Vaults) · The Hollow Hoard (B Plutus at the Gilded Hollow). Codex: The Ember-Born, The
  Shattering, The Hollow Hoard.
- II: The Road of Lanterns (Kagerō Rest, Shirabe) · Threads in the Dark (tengu, black silk) · Night of Hungry Ghosts
  (D the Moonbridge 45 s) · The Fox in the Web (3 cocoons; Shirabe*) · The Weaver Below (B) · A God's Name (Tamamo; P).
- III: Where Shades Forget (Lethe's Landing, Makaria) · Lethe's Undertow (shades, memory urns) · The Priest Who
  Remembered (E Kleon ferry to temple; the temple well) · The Furies' Testimony (erinyes; Makaria*) · The Unlit King (B).
- IV: Home Through the Waygate (Hestia) · Scars of the Shattering (hoplites, scarred stones) · Feathers of Wax and
  Night (harpies, black feathers) · The Hearth Must Burn (D the Terrace of Iris 50 s) · Icarus Falling (B).
- V: A Year Without Dawn (Ravenhold, Gróa) · Tracks in the Rimewood (rimewolves, Skadi's arrows) · The Skald's Road (E
  Eyvind to the Draugr Barrows) · Hunger Has a Name (D Skald's Crossing 50 s) · The Starving Frost (B).
- VI: Salt and Stone (Amnisos, Asterion) · The Drowned Thread (thread spools, python spawn) · Song of the Shoals
  (sirens; Asterion*) · The Broken Maze (enter the Heart of the Maze; D the Maze Gate 55 s) · Mask of Want (B).
- VII: Down Through the Fire (Cinderwatch, Virgil*) · The Chained Titans (hellspawn, 3 brass chains: Bront) · Thunder
  Unbound (Bront; D the Brimstone Causeway 55 s) · Pages Torn From Hell (abishai, Ledger pages) · The Infernal Scribe (B).
- VIII: City of the Fallen (Penitent's Haven, Beatrice) · Night's Sister (3 seals in the Court: Nyx) · Herald of the
  Unlit (B) · The Pantheon Flame (Olympus: wake the flame at the hearth, D the terrace vs the Unlit 60 s) · Into the
  Unlit (Melinoë in Helios' Rest*; finale scene; Codex: Erebus, the Unlit).

**Rules.** Main quests have no giver: StoryService accepts the next one as soon as its Requires are done and the hero
reaches its MinLevel (checked on entry, level-up, completion and every 3 s). They never count toward the 20 active /
5 tracked caps, are always tracked and pinned first, and can't be abandoned or untracked. A main quest with a TurnIn
goes back to that NPC; without one it completes when its last step is done. Rewards: XP (fixed or % of a level), gold,
gear (rare+ for bosses, legendary at the end), essence / runes, and Codex pages (`Rewards.Lore`). Progress is the
ordinary `Hero.Quests`; `Hero.Story = { Seen, Acts, Choices, Codex }` (ProfileService) holds scenes watched, acts
finished, the answers given and the Codex pages earned.

**New objective types** (QuestService; Story.lua's header has the fields): Choice (talk, then pick an answer; saved),
Escort (a per-hero NPC walks a path while the hero is near, waits for them and for its ambushers, barks lines),
Defend (stand in the ring for N seconds while waves rise round it; leaving pauses it), StoryBoss (a personal boss
raised when the hero nears its spot, held through its intro, credits everyone near on death, leaves after 60 s
alone), Enter (inside a Regions region), Patron (a patron god pledged for the current class). Markers / guidance work
for all of them (Defend ring, the escort's live position, the boss spot, the region).

**Cutscenes** (client Controllers/Online/Cutscene): camera orbits eased between two framings, letterbox, every other
GUI hidden and input blocked, typed dialogue lines with the speaker's name and portrait, title cards, fades, a violet
"dark" veil, a flash, NPC gestures, sound stings; SKIP at the bottom right, a click / Space / Enter moves the lines on.
Scenes: `opening` (once, ~25 s, as Born of Embers starts), `act2`..`act8` (each act's first quest; held until the hero is in that zone), `finale` (after
the last act). Story bosses: a camera intro with the name card the first time, the name card alone after.
Chapter complete: a full-width "ACT N COMPLETE" banner with the Codex page and the next act (StoryUi).

**Journal.** The quest log (L) has QUESTS | ★ STORY tabs. STORY lists the eight acts (✔ / ▶ / ◇); an act shows its
blurb, the recap of every finished quest, the current quest with live objectives (or the level it opens at), the
answers given, and its Codex pages. The tracker pins the main quest in amber with "★ MAIN STORY · ACT N", or "the next
chapter opens at level N" while it waits.

**Debug** (`ServerStorage.DebugCommand:Invoke(cmd, playerName?, ...)`, Studio): `StoryGoto(name?, act, quest)` (quest =
order in the act or a quest id; marks earlier main quests done with their flags and Codex, raises the level to the
quest's minimum, travels to its zone), `StoryComplete(name?)` (finishes the current step, or turns in),
`StoryReset(name?)`, `CutscenePlay(name?, sceneId | bossKey)`, `StoryState(name?)`, `StoryBoss(name?)` (raise the
current story boss in front of you).

Files: Shared/Online/Story.lua (all content), Services/Online/StoryService.lua, Controllers/Online/Cutscene.lua,
Controllers/Online/StoryUi.lua; hooks in Quests.lua, Npcs.lua, QuestService, NpcService (Spawn = false), NpcView
(champion bodies for gods, following escorts, Gesture / Say), QuestUi, DialogUi (Codex reward), ProfileService
(`Story`), Main.server.lua, ClientMain.

## Mounts and Companions (2026-12-18, project 4)

Extends the wave-3 mount system (ids kept for saves) and adds companions (code name "pet": `Raids.Companions` already
means the raid's AI fillers). No Robux: the two Agora mounts and the gryphon chick cost Ambrosia
(`CosmeticService.SpendAmbrosia`).

**Mount roster** (Shared/Online/Mounts.lua; every mount is +60%, the shop ones too):

| Id | Name | How to get |
|---|---|---|
| sand_skiff | Sand-Skiff (hovers) | Story Act I: The Dark Beneath the Sand (starter; was Shadows at the Crossing) |
| sand_strider | Desert Camel | Merit's stall in Helios' Rest, 2,500 gold, level 4 |
| scarab_strider | Scarab Strider | Pledge to Khepri |
| lantern_fox | Kitsune Spirit Fox | Achievement: every Yomi achievement (family_yomi) |
| frost_elk | Frost Elk | 12% from a Frostveil rare |
| asphodel_nightmare | Asphodel Nightmare | Achievement: every world boss (bosses_all) |
| pegasus | Pegasus | Story Act IV: Icarus Falling |
| bronze_bull | Bronze Bull | 8% from a Labyrinth world boss |
| hellhound | Hellhound | 10% from a Gehenna rare |
| erebus_nightmare | Nightmare Steed | 5% from a Halls of Erebus boss chest (after the lockout) |
| sun_chariot | Sun Chariot | Paragon 10 |
| scarab_skiff | Scarab Barque (hovers) | 2% from any world event |
| sleipnir_foal | Sleipnir Foal | Agora, 900 Ambrosia |
| ashen_phoenix | Ashen Phoenix (hovers) | Agora, 1,400 Ambrosia |

**Riding** (MountService, server-authoritative). X summons the default mount (F5: a random favourite, else any owned):
a 1.5 s standing cast (CharacterStateService.BeginCast, interruptible; damage cancels it), out of combat (5 s after
dealing or taking damage). Only in the open world: refused (with a toast) while `InOnlineRun` (dungeons, rifts),
`InRaid`, `InHouse` or `Dueling`, and under a roof (an upward raycast into `workspace.World` for parts named *Roof*).
Dismounts: X again, attacking or casting, taking damage, any of those attributes turning on, and walking under a roof
(0.4 s sweep: "You leave your mount at the door."). Speed is `CharacterStateService.SetMountMultiplier` (the MoveSpeed
attribute both MovementController and MovementValidation read; no rejects in testing). Attributes: `Mounted`, `MountId`,
`MountSeatHeight`, `MountCast`, `MountCastId`. The client (MountController) builds every mount procedurally
(BUILDERS per Style: horse rig with Ghost / Mane / EightLegs options, Camel, Skiff, Scarab six-leg tripod gait, Fox
three tails, Elk ice antlers, Bull furnace, two-headed Hound, Pegasus and Phoenix wings, Chariot, Barque), gallop /
idle procedural animation, a trail per mount (Dust, Snow, Mist, Embers, Sparks, Sparkle, Flame) and footfall puffs.
HeroAnimator plays the Ride pose from `Mounted` + `MountSeatHeight`.

**Sculpted mount bodies (2026-12-18).** The procedural part-built mounts are replaced by skinned toon meshes made in
headless Blender: `roblox/tools/mount_bodies_blender.py` (metaball-sculpted bodies, tube / slab / wrap tack, manes,
tails, layered feather wings, per-recipe Idle + Run clips), `mount_to_roblox.py` (build, decimate with an ink hull,
a view-independent toon bake, kits, pack, review sheets) and `mount_review_blender.py` (game-camera and close contact
sheets in `roblox/screenshots/mounts/`). Pack `vfx/Roblox/MountBodies.glb` (14 meshes, 3.7 MB) → import into
`ReplicatedStorage.VfxMeshes.Mounts` (skinned-pack recipe: one Model per mesh named after it). Kits:
`StarterPlayerScripts/MountKits/<Mesh>.lua`. Runtime: `Controllers/Online/MountBody` (NpcBody's bone math; Idle ↔ Run
blended by speed, Run's rate = speed / RunSpeed, footfall count for the dust puffs, socket attachments for VFX).
MountController draws the mesh when `MountBody.Has(id)` and falls back to the procedural BUILDERS otherwise; Preview
uses it too. `Mounts.Mesh(id)` names each mount's body (concord_griffin → Pegasus, pact_nightmare → NightmareSteed);
once imported, `Mounts.SeatHeight` = the body's SeatY − `Mounts.RiderDrop` (1.45, to be tuned in play).
Bodies: SandSkiff, DesertCamel, ScarabStrider, KitsuneFox, FrostElk, AsphodelNightmare, Pegasus, BronzeBull,
Hellhound, NightmareSteed, SunChariot, SolarBarque, SleipnirFoal, AshenPhoenix (4.5k-6.2k triangles with the outline).

**Sculpted companions and critters (2026-12-18).** The part-built companions and the blocky ambient critters get the
mount treatment. `roblox/tools/creature_bodies_blender.py` imports `mount_bodies_blender.py` as a library (the same
metaball flesh, field skin weights, tubes, wraps, feather slabs and clip keying) and adds the small-creature helpers
(limbs, toon eyes with pupils and highlights, ears, fur tufts, wing rigs) and the recipes; each is modelled in design
units and fitted to its real size (`Pets.Size`). `creature_to_roblox.py` reuses the mount converter (decimate + ink
hull, the view-independent toon bake, kit writer, glb pack, bone check), first holding the palette to ModelStyle's
limits (value ≤ 0.82, saturation ≤ 0.85; glow, face and tint swatches exempt). `creature_review_blender.py` renders
the sheets in `roblox/screenshots/pets/`: per creature `<id>.png` (game camera zoomed and at true scale beside a
5-stud hero, close 3/4, moving, Act, front), plus `lineup.png` and `lineup_critters.png`. `creature_import.lua` is
the post-import command-bar step.
- Packs: `vfx/Roblox/PetBodies.glb` → `ReplicatedStorage.VfxMeshes.Pets`, and `vfx/Roblox/CritterBodies.glb` →
  `ReplicatedStorage.VfxMeshes.Critters` (one Model per mesh). Kits: `StarterPlayerScripts/CreatureKits/<Mesh>.lua`.
- Companions (2.0k-3.0k triangles with the outline): DawnScarab, KitsuneKit, AthenaOwl, FrostSprite, EmberWisp,
  ShadowCat, MiniGolem, GryphonChick. Clips: Idle (an 8 s loop with look-arounds, ear flicks, grooming, sniffing),
  Run or Fly, and Act, a one-shot gesture: pounce, rear with the sun-disc, head-swivel and wing flare, mend, spit,
  stretch, ground-slam dig, talon grab.
- Critters (420-1,200 triangles): Goat, SnowHare, Scarab, Monarch, Swallowtail, Morpho, Moth. Clips: Idle / Run /
  Flee; fliers have Idle (glide) / Fly. Goat coats, hare fur and moth colours are baked white and tinted through
  `MeshPart.Color` (`ModelStyle.Tone`).
- Runtime: `Controllers/Online/CreatureBody` is MountBody generalised. It adds scale (`Model:ScaleTo`, with the key
  translations scaled too), a tint, a chosen move clip (Run / Flee / Fly; rate = speed / `kit.Speeds`), a one-shot
  overlay (`Play`) and socket attachments.
- PetController draws the body when `CreatureBody.Has(MESH[petId])`, else falls back to BUILDERS.
  - Tiers scale it by `Pets.TierScale`. Grown brightens the socket VFX (foxfire, sun-disc, flame, frost core,
    crystals, bell). Exalted adds the sparkle aura and a light.
  - Act plays on PetAct (Fetch, Sense, Gold, Mend, and Ping / Forage through the lunge) and as an idle fidget every
    12-22 s once settled.
  - Preview (the Stable) uses the body too.
- AmbientLife swaps scarabs, butterflies (a random species), moths, hares and goats onto their bodies when imported.
  Birds, fireflies and wisps stay part-built.

**Companions** (Shared/Online/Pets.lua, Services/Online/PetService.lua, Controllers/Online/PetController.lua). One at
your side; it levels with kills you are credited for (normal 1, elite 3, boss 10 XP; `XpToNext(l) = 10 + 4l`, cap 30)
and grows at 10 (Grown) and 25 (Exalted, with an aura); the utility scales with tier. Hidden and idle in duels.

| Id | Name | Utility | How to get |
|---|---|---|---|
| dawn_scarab | Dawn Scarab | Gold magnet: collects your gold piles within 20/26/32 studs | Story Act I: Echo of the Scarab |
| kitsune_kit | Kitsune Kit | +6/8/10% gold from kills | Story Act II: The Fox in the Web |
| athena_owl | Owl of Athena | Senses unfound secrets within 70/90/110 studs: flies there and marks it | Story Act IV: Feathers of Wax and Night |
| frost_sprite | Frost Sprite | Mends 1/1.25/1.5% max health every 3 s in combat | Story Act V: The Skald's Road |
| ember_wisp | Ember Wisp | Zaps the nearest foe for 2/2.5/3% of its max health every 2.5 s (bosses 8%, elites 40% of that) | Story Act VII: Down Through the Fire |
| shadow_cat | Shadow Cat | +5/6.5/8% move speed out of combat (stacks with the mount) | Achievement secrets_25 |
| mini_golem | Mini Golem | 8/11/14% chance per kill to dig up a herb or ore of the zone | Achievement gather_50 |
| baby_gryphon | Gryphon Chick | Fetches your loot (items and gold) within 16/20/24 studs | Agora, 600 Ambrosia |

The first companion found comes out on its own. Names: RenamePet (1-20 characters, once a minute), filtered on the
server with TextService (`FilterStringAsync` + `GetNonChatStringForBroadcastAsync`) on submit and again on every load;
a failed filter shows no name. Attributes `PetId`, `PetLevel`, `PetName` (filtered); every client renders every
companion (spring follow, hops or flies, settles after 4 s, turns to and bristles at the nearest mob) and plays the
`PetAct` effects. Settings (Gameplay > Mounts and Companions): Companion Loot Pickup (server: gold magnet and fetch),
Other Players' Companions, Companion Names.

**The Stable** (Controllers/Online/StableUi; key `[`, or the journal's STABLE tab): tabs MOUNTS / COMPANIONS, a grid of
every one with a 3D preview (locked ones dimmed), a detail panel with a turning preview, description, source, speed or
utility, level and XP; RIDE, SET DEFAULT, BUY (gold at the vendor or Ambrosia), FAVOURITE (★), SUMMON / SEND HOME,
RENAME, and RANDOM FAVOURITE. Keys: X mount, F5 random favourite mount, `]` call / send home the companion, `[` stable.

**Data.** `Hero.Mounts` (owned list, default `Mount`), `Hero.Stable = { FavMounts, Pets = { [id] = { Xp, Level, Name } },
Pet, LastPet, FavPets }` (ProfileService, default `{}`). Achievements: mount_1/3/7/12, ride_100 (stat MountRides),
pet_1/4/8 (PetsOwned), pet_level_10/25 (PetMaxLevel); `Rewards.Pet` grants a companion.

**Remotes** (OnlineAction): Mount, MountRandom, Dismount, SetMount, FavMount, BuyMount, GetMounts; SetPet ("" sends
home), TogglePet, PetRandom, FavPet, RenamePet, BuyPet, GetPets. **Events**: `"Mounts"` `{ Owned, Mount, Favs }`,
`"MountGranted"` `{ Id }`, `"Pets"` `{ Owned = { { Id, Level, Xp, Need, Name } }, Pet, Favs, RenameIn }`,
`"PetGranted"` `{ Id }`, `"PetLevel"` `{ Id, Level, Tier, TierUp }`, `"PetAct"` `{ Owner, Kind = Fetch|Sense|Gold|Ping|
Mend|Forage, ... }` (Ping and Mend go to everyone). Hooks: `MountService.RollDrop(player, source)` from RaidService
(boss chest), RareSpawnService (rare kill) and WorldEventService (`RollEventDrop`); it also rolls `PetService.RollDrop`.
`LootService.CollectNear(player, position, radius, kinds)` serves the magnet and fetch.

**Debug** (`ServerStorage.DebugCommand`): `GiveMount(name?, id|"all")` (alias GrantMount), `MountTest(name?, mountId?)`
(alias MountNow: mounts at once, returns the MoveSpeed), `GivePet(name?, id|"all")`, `PetSummon(name?, id)`,
`PetLevel(name?, level)`.

## Factions (2026-12-18, project 5)

At level 20 every hero chooses a banner for life: **the Concord of Olympus** (★, sky and gold: Athena, Apollo, Hestia,
Helios; they would rebuild Olympus) or **the Chthonic Pact** (▼, violet and green: Persephone, Thanatos, Hecate, the
Furies; what fell is theirs). Data: Shared/Online/Factions.lua (Ids, Defs with colours, lore, camps, soldier names and
the champion kits their soldiers use, ranks, the quartermaster's stock, the herald's dialog and the side quest).

**Pledging.** Eris, Herald of the Sundering, stands in Helios' Rest (Outskirts, near the river bridge). Her side quest
`war_pledge` "Two Banners" (level 20; objective Type "Faction", QuestService) and her dialog choice "I would choose a
banner" open the pledge screen (FactionUi: two banner panels, a two-click "CONFIRM: SWEAR FOR LIFE"). The first pledge
pays 50 War Marks and the achievement war_pledge. Changing banner later: 25,000 gold, a 7-day wait (120 s in Studio)
since the last pledge, never inside the Sundered Fields, and it wipes the season's Honour. Flags `faction_pledged`,
`faction_concord`, `faction_pact` (Eris's dialog); player attributes `Faction`, `WarRank`, `WarXpBonus`, `WarGoldFind`.

**Where it shows.** Nameplates (★ / ▼ before the name; in the Sundered Fields an enemy's name and bar turn red), the
character sheet (InventoryUi level line), the social panel (nearby and online rows), the health bars and rings
(HealthBarController colours friend / foe by banner inside the warzone), soldier plates, scoreboard, kill feed.

**PvP rank** (per season, `Seasons.Current()`): Honour from war deeds; ranks 1-10 at 0 / 120 / 320 / 650 / 1,100 /
1,700 / 2,500 / 3,500 / 5,000 / 7,000 Honour, named per banner (Concord: Recruit ... Hero of the Concord, Exarch, Archon of
the Sky; Pact: Shade ... Underlord, Doom-Bringer, Herald of the Pit). `BestRank` keeps the best ever (the quartermaster checks the better of the two).

**War Marks and the quartermasters** (Aristaios in the Gilded Bastion, Stygia in the Ashen Redoubt; also the War
window's QUARTERMASTER button and Eris's "spoils" choice). Stock (Factions.Vendor): War Chest (150, rank 1: a
Legendary-or-better item at your level), the banner's war set one piece at a time (`concord_aegis` "Aegis of the
Concord" / `pact_panoply` "Panoply of the Pact", ItemSets, class-agnostic stat bonuses at 2/4/5: belt 110 r1, gloves 130
r2, boots 130 r2, helm 160 r3, chest 200 r4; bound, at your level), the Banner-Cloak (cosmetic, 400 r3:
concord_cape / pact_cape), the war mount (900 r5: Aureate Griffin `concord_griffin` / Pact Nightmare `pact_nightmare`)
and a title (600 r7). The one-off unlocks are hidden achievements (war_mount_*, war_cape_*, war_title_*) whose grants
give the mount / cosmetic / title; the stock shows OWNED once you have them.

**The weekly war.** Every score point in the Sundered Fields also counts toward the week (Monday 00:00 UTC weeks,
WeeklyChallenge.WeekIndex) across every server: WarStore (DataStore `FactionWar_v1`, keys `w_<week>` totals and
`r_<week>` the result; an in-memory store in Studio, like ExchangeStore) flushed every 60 s. When the week turns, the
first server closes it (UpdateAsync, once). Heroes who fought that week get War Marks and Honour (winner 250 / 150,
the other 80); the winning banner's heroes get **+10% XP and gold** all next week (ProgressionService.AddXp reads
`WarXpBonus`, LootService's gold formula `WarGoldFind`). The War window shows the week's score bar, this server's part,
last week's result and the buff.

**UI.** FactionUi (gui OnlineFaction): the pledge screen, the War window (key `=`, Keybinds `WarWindow`: banner, rank
and Honour bar, Marks, Honour, kills / deaths / captures / bounties, the week, how the war is won) and the quartermaster.

**Remotes** (OnlineAction): `WarInfo`, `FactionPledge(faction)`, `WarVendorBuy(id)`, `WarBoard`. **Events**: `"War"`
`{ Faction, Marks, Earned, Honor, Rank, RankName, RankInto, RankNeed, BestRank, Season, SeasonName, Kills, Deaths,
Captures, Bounties, CanPledge, MinLevel, RepledgeAt, RepledgeGold, Buff, LastWeek, Week, Owned }`, `"OpenScreen"`
`{ Screen = FactionPledge | War | WarVendor }` (NpcService dialog actions), `"FactionPledged"` `{ Faction }` (fanfare).

**Data.** `Hero.War = { Faction, PledgedAt, Pledges, Marks, Earned, Season, Honor, BestRank, Kills, Deaths, Captures,
Bounties, PlayedWeek, ClaimedWeek }` (ProfileService, default `{}`; FactionService sanitizes and rolls the season).
Achievements category "Faction War": war_pledge, war_kills_1 / 50 (heroes), war_soldiers_100, war_capture_1 / 25,
war_streak_5 (WarBestStreak), war_bounty_1, war_titan, war_rank_5 / 10, war_week_won, and the hidden vendor ones.

## The Sundered Fields (2026-12-18, project 5)

The open-PvP warzone (Shared/Online/Zones/Sundered.lua, offset (-12000, 0, -9000)): a shard of Olympus fallen on the
meadows above Asphodel, 1,040 x 760 studs. A soul-river rift (the Rift) splits it north-south with three crossings
(north by the Titan's Grave, the Riven Altar in the middle, south); gilded marble meadow on the Concord's west bank,
ashen asphodel on the Pact's east bank. Reached by any Waygate (PortalService; level 20 and pledged, else the card says
"Pledge a banner first"); you arrive in your own camp. Lighting preset "Sundered" (DungeonLighting / Environment),
lamps, ambient life.

**Camps.** The Gilded Bastion (Concord, west, (-430, 0)) and the Ashen Redoubt (Pact, east, (430, 0)), radius 74:
each has its waypoint (the graveyard: you rise there 12 s after falling, the Shrine of Night's blessing 4 s sooner;
WorldService.RespawnHooks) and its quartermaster. Inside your own camp no one can hurt you or crowd-control you; the
enemy's wardens burn intruders for 20% max health a second. The enemy camp's waypoint can't be used
(WorldService.WaypointGates). Unpledged heroes are sent home.

**Fighting.** Only here (and in duels) can heroes hurt each other: CombatService.HostilityOverrides makes the two
banners hostile (heroes and soldiers share team "World"). Every hero fights at level 40's power (damage scaled by
`Leveling.Power` between attacker and target, PvE inside the zone too); hero-on-hero and soldier damage x0.5; healing
only your own banner; crowd control between banners x0.6 with diminishing returns per kind within 15 s (1, 0.5, 0.25,
immune; CombatService.StatusDurationFilters, new).

**The five shrines** (ring radius 20; a dais, sixteen rune-stones, a crystal and a banner, a pillar of light in the
holder's colour):

| Id | Name | Where | Blessing for the holder |
|---|---|---|---|
| Dawn | Shrine of Dawn | NW (-205, -165) | +5% damage |
| Hearth | Shrine of the Hearth | SW (-205, 168) | +10% healing received |
| Riven | The Riven Altar | centre (0, 0) | +25% War Marks, double score |
| Asphodel | Shrine of Asphodel | NE (205, -165) | -5% damage taken |
| Night | Shrine of Night | SE (205, 168) | respawn 4 s sooner |

Capture: stand in the ring; one hero turns a neutral shrine in 18 s (each extra ally +50%, up to 3), an enemy one
must be neutralized first; contested (both banners inside) pauses it; an empty ring drifts back to its holder. A
capture gives +10 score, 25 Marks and 15 Honour to every capturer, and a Warden / Sentinel guard (an AI soldier) for
the holder. Every 5 s each held shrine ticks +1 score (the Riven Altar +2).

**Kills.** Hero kill +3 score, 14 Marks, 20 Honour (a quarter for the same hero again within 5 minutes); soldier +1,
4, 5; assists (damage in the last 10 s) 5 / 6; defending a held shrine +6 Marks. Five kills in a row puts a bounty on
your head (50 Marks, +25 per further kill, max 300) for whoever ends the streak.

**The Titan.** Talos Unchained wakes at the Titan's Grave (north crossing, (0, -238)) 4 minutes after the zone fills,
then every 10 (Studio: 90 s / 5 min): a level-40 talos with 3x boss health (+35% per extra hero), leashed. The banner
that deals it the most damage wins: +60 score, 90 Marks and 60 Honour to its heroes (30 / 20 to the others).
Soldiers march on it.

**AI soldiers** (BotService, so a lone hero in Studio still has a war): 4 per side while anyone is in the zone, minus
that banner's heroes (max 20), Concord Hoplites / Pact Revenants on the banners' champion kits, scaled to level 40
(FinderService's `CompanionPower`), plus a guard per held shrine. They pick the nearest shrine their banner doesn't
hold, route over a crossing, fight what comes within 55 studs and leave enemies in their own camp alone; fallen
soldiers march out again after 14 s. BotService gained `SetObjective(model, { Goal, Hold, Sight, Ignore })` (with an
objective, the hostility override decides enemies; no leash to the team's allies while marching; healers march too).

**HUD** (Controllers/Online/WarHud, gui OnlineWarHud, only in the zone): the war bar (★ score, the five shrines in their
holder's colour with progress and a contested pulse, ▼ score; the week's score split bar with time left; the Titan
timer / health), the streak and bounty chip, the capture ring (24 segments: CAPTURING / NEUTRALIZING / CONTESTED /
HELD and the blessing), the kill feed (left; setting Faction War > Kill Feed), Marks / Honour popups, the respawn
countdown, map and minimap markers (MapKit kinds Shrine / ShrineConcord / ShrinePact / Titan), soldier plates
(setting Soldier Plates), and the scoreboard: hold `'` (Keybinds `WarScoreboard`) for both banners' heroes and soldiers
with K / D / A, captures, streak (● bounty) and Marks.

**Events**: `"WarState"` (0.5 s, to fighters) `{ Score, Shrines = { { Id, Owner, Progress (-1 Pact .. 1 Concord),
Contested, Position } }, Global, WeekEndsAt, Titan = { Alive, Health, At, Position }, Me = { Streak, Bounty, ... } }`,
`"WarBoard"` `{ Rows = { { Name, Faction, Bot, Guard, Level, Kills, Deaths, Assists, Captures, Streak, Bounty, Marks,
Me } }, Score }` (2 s and on request), `"WarFeed"` `{ Kind = Kill | Capture | Neutral | Streak | Bounty | Titan | Week,
... }`, `"WarGain"` `{ Marks, Honor, Text }`, `"WarRespawn"` `{ At, Camp }`, `"WarEnter"` `{ Faction }`.

**Hooks added to shared services** (all additive lists): CombatService.StatusDurationFilters; WorldService.RespawnHooks
and WaypointGates, `NoRegionWaypoints` zone flag; PortalService.TravelGates (and an arrival waypoint); BotService
perceive / steer / cohere objective branches and SetObjective; QuestService objective Type "Faction"; ItemSets
RaidSet guard for class-less sets.

**Debug** (`ServerStorage.DebugCommand`): `FactionSet(name?, "Concord"|"Pact"|"none")` (no wait, no cost),
`WarMarks(n, name?)`, `WarHonor(n, name?)`, `WarSpawnBots(n)` (n extra soldiers per side, negative for fewer),
`WarCapture(shrine, "Concord"|"Pact"|"none")`, `WarScore(faction, n)`, `WarWeekEnd()` (closes the week now: results,
rewards, the winner's buff), `WarTitan()` (wakes it), `WarState()`, `WarKill(n, name?)` (the hero cuts down the n
nearest enemies; 0: the nearest enemy soldier kills the hero), `WarProbe(name?)` (hostility and a 1-damage test hit
between the hero and the nearest enemy soldier).

**Status (2026-12-18 playtest, one player):** pledge via Eris and the quest, waygate travel, both camps, shrine
capture by hand and by soldiers, PvP damage and the sanctuary checked (WarProbe), wardens kill an intruder, respawn
at the own camp, streak, bounty and its claim, the Titan race, scoreboard, War window, quartermaster purchases (set
piece, mount), week end and the +10% buff all seen working. Not tested with two real players (hero-vs-hero plates,
assists between heroes) or with the live DataStore.

## Launch readiness (2026-12-18, project 6)

### Saving model

Every DataStore and MessagingService/MemoryStore name goes through `ServerScriptService/Services/DataStores.lua`:
`DataStores.Name(n)` appends `_Studio` in Studio, so a Studio session can never touch live data. `DataStores.Get(name,
scope, flag)` returns `(store, mode)` where mode is `Live` (live servers), `Studio` (flag `true`), `Mock` (flag `"Mock"`:
an in-memory store with the DataStore API, yields like the real one, can be told to fail) or `Off`. `ForceGet` /
`ForceGetOrdered` are for the older Arena/Trials stores. `DataStores.Retry(label, fn)` retries with backoff and
`DataStores.WaitForBudget(type, timeout)` waits on `GetRequestBudgetForRequestType`.

Profiles (`Online/ProfileService`, store `Online_v1`, key `u_<UserId>`; every write passes `{UserId}` so the record is
tagged for RTBF; the Creator Dashboard RTBF key template is `u_{UserId}`):

1. **Load** is an `UpdateAsync` that takes the session lock `{ JobId, PlaceId, Time }` unless another live server holds
   it. A lock refreshed in the last `LockSilent` (300 s) is "live".
2. **Locked by another server:** the player gets a toast ("finishing your save on another server"), the holder is asked
   to save and release over MessagingService topic `ProfileLock_v1`, and load retries every 3 s. After `LockAskGrace`
   (10 s) a lock not refreshed for `LockSilent` is stolen; a lock older than `LockStale` (1800 s) is stolen at once.
   After `LockWaitMax` (90 s) the player is kicked: "Your hero is still being saved on another server. Please rejoin in
   a minute - nothing is lost." A server asked to release saves, releases and kicks its copy of the player ("Your hero
   was opened on another server.").
3. **Errors** retry with backoff 1, 2, 4, 8 s (`LoadAttempts`); a full outage gives a session-only profile (`CanSave =
   false`, the player is told progress will not save) rather than a blank profile that could overwrite real data.
4. **Saves:** autosave every `AutosaveInterval` (90 s, also keeps the lock fresh), on leave (release), and on `BindToClose`
   (all players in parallel, about 25 s). Writes for one key are at least 6 s apart and wait for request budget; a
   write is an `UpdateAsync` that refuses if the stored lock is no longer ours (so a stolen profile is never
   overwritten by the old server).
5. **Versioning:** `Version` in the record, migrations run in order on load.
6. **Size guard:** the JSON size is measured before each write. Over `SizeWarn` (3 MB) it warns; over `SizeTrim`
   (3.8 MB) it trims rebuildable history (`Hero.Discovered`, `Professions.Journal`); a record still over 4 MB is never
   written (a warning, the previous save stays).

Everything else the hero owns (raid lockouts, the story, the stable, war standing, cosmetics) lives inside the profile
record, so it inherits the lock.

### Data stores

| Name (`_Studio` suffix in Studio) | Kind | Owner | Notes |
|---|---|---|---|
| `Online_v1`, key `u_<UserId>` | DataStore | ProfileService | the hero; session-locked; RTBF template `u_{UserId}` |
| `ProfileLock_v1` | Messaging topic | ProfileService | lock hand-over requests |
| `AgoraExchange_v1` | DataStore | ExchangeStore | listings, escrow, sale history (UpdateAsync) |
| `AgoraIdx_v1_<category>` | MemoryStore sorted maps | ExchangeStore | browse index |
| `PantheonExchange_v1` | Messaging topic | ExchangeStore | sale notices |
| `FactionWar_v1` | DataStore | WarStore | weekly war score |
| `Guilds_v1` | DataStore | GuildService | guild records |
| `PantheonGuilds` | Messaging topic | GuildService | guild updates and chat |
| `RiftLadder_v1`, `RiftLadder_v1_<season>` (+ fast-time ladders) | OrderedDataStore | RiftService | scopes `All`, `Class_<id>` |
| `ArenaSettings_v1` | DataStore | SettingsService | settings and keybinds (6 s save throttle) |
| `Trials_v1` | DataStore | Trials/ProgressService | Trials progress |
| `ArenaProfiles_v1`, `ArenaRating_v1` | DataStore / Ordered | RatingService | ranked arena |

### Saving in Studio

By default Studio sessions are session-only (`Config.Online.PersistInStudio = false`, the same for `Config.Settings`,
`Config.Trials`, `Config.Ranked`). To test real saving:

1. Game Settings > Security > **Enable Studio Access to API Services** (a place setting, not in the Rojo project; the
   place must be published).
2. Set `Config.Online.PersistInStudio = true`. Data goes to `Online_v1_Studio` etc., never the live stores.

`PersistInStudio = "Mock"` needs neither: the in-memory store keeps data for the Studio session and supports the
failure and lock commands below. The lock, backoff and outage paths were verified this way (2026-12-18).

### Debug commands (Studio only, `DebugCommand` BindableFunction)

| Command | Does |
|---|---|
| `SaveNow(name?)` | saves now; prints Landed and the byte size |
| `ProfileDump(name?)` | mode, store, key, CanSave, version, size, bag count, the stored lock |
| `SimulateLock(name, "dead"\|"live"\|"ours")` | Mock only: writes a foreign lock (dead = old, live = fresh) |
| `ProfileReload(name?)` | releases and reloads the profile through the normal lock path |
| `MockFail(count)` | the next `count` Mock store calls error |

`RemoteGuard.Stats()` gives per-player drop counts. Debug commands, `TrainingService`'s hook and Studio-only shop
grants check `RunService:IsStudio()`; none exist on a live server.

### Hardening

- `RemoteGuard` (Config.Security): a global token bucket per player across every remote (60/s, burst 120). Over it,
  calls are dropped; 600 drops in 10 s kicks on a live server (Studio only warns). `OnlineNet` checks it before its
  per-action buckets and drops calls with more than 16 arguments or strings over 2000 characters. Raw remotes
  (abilities, lobby, settings, Trials) are wrapped with `RemoteGuard.Wrap`.
- Per-feature throttles: settings save 6 s, guild load 10 s, guild bank 8 burst then 1 per 3 s, housing edits 0.15 s,
  mount swap 0.5 s, vessel/class change 1 s, world enter/leave 1.5 s, exchange history cache misses 1/s.
- Trades keep a reference to the offered bag item and refuse if it changed (the reroll exploit).
- The shop: Ambrosia packs with `ProductId = 0` show COMING SOON and the server refuses the purchase. No developer
  products were created.

### Controls

`Controllers/Online/InputMode` reads `UserInputService.PreferredInput` (Keyboard, Gamepad, Touch) and fires
`Changed` when the player switches. Hints and labels follow it. In Studio, workspace attribute `DebugInputMode`
("Touch"/"Gamepad"/"Keyboard") forces a mode.

**Touch** (`MobileControls` + `Online/TouchHud`): a floating stick on the left half; the attack button and the
ability cluster on the right with cooldown sweeps; taps aim at the nearest enemy in the facing cone (`AimAssist`),
drag an ability button to aim it. Above the cluster: USE (interact, F), LOOT, MOUNT, POTION. Top centre: MENU, BAG,
MAP, QUESTS, SKILLS. MENU opens `Online/WindowMenu`, a grid of every window. Buttons are at least 48 px.

**Gamepad** (`Online/GamepadControls`): left stick moves; right stick aims (else aim assist, else facing); RT
attack, LT secondary, X/Y/B the Q/E/R abilities, RB dash; A interact, D-pad right loot, D-pad down mount, D-pad up
potion, D-pad left the window menu (GuiService.SelectedObject navigation, B closes).

### Performance (Studio, one player, 2026-12-18)

Measured: server workspace 11,824 instances / 11,179 parts (Outskirts 10,752 / 10,450), Stats.InstanceCount about
101k, client workspace about 7,360 parts with StreamingEnabled on (already a place setting). Studio runs client and
server uncapped at 240 Hz: town and JackalRavine (15 mobs) both average 4.2 ms per frame (worst 7-8 ms) before and
after the changes, so Studio cannot show the gain; the MicroProfiler capture from a script returned no frames. Camps
already sleep without nearby players (`CampActivateRadius`), mob AI thinks at 5 Hz staggered.

Fixed per-frame work that ran while idle: ToonBody's avatar hiding re-walked every character's descendants each
frame (now cached per model), Occluder ran `GetDescendants` on whole prop groups per hit (cached 4 s) and rewrote
settled parts, QuestGuide resolved its target every frame (5 Hz) and re-hid its trail every idle frame,
QuestMarkers required DialogUi every frame and animated off-screen markers, WorldEventUi formatted timers every
frame (5 Hz), PetController scanned all mobs per pet per frame (0.15 s cache), CosmeticFx built attribute names per
frame, FishingUi read four attributes per player per frame, HudController required SpectateController per frame.
Left alone (smooth animation needed, already culled): NpcView, Trials/MobBody, MountController.

### First 15 minutes

**First-hour overhaul (2026-12-18).** Target beats: first talk < 1 min, first kill ~2 min, Q at level 2 ~3 min, the
set piece ~4-6 min, first mount ~6 min, level 3-4 and the Crossing by ~12 min, level 5 ~20 min, level 10 (Necropolis)
~55-60 min.
- **The set piece** (Story `m1_unlit`, between The Sun Will Not Rise and Shadows at the Crossing): the last wraith of
  the Dune Fringe completes the quest on the spot; a few steps east the dunes tremble, scene `unlit_rise` (Erebus speaks,
  the camera on the dunes) and the **Unlit Colossus** (`story_unlit_colossus`, Shared/Trials/MobDefs/Story.lua: the
  Golem Warden inked violet, no summons / wardstones) rises with 3 Umbral Shades, held (stunned, hero invulnerable)
  until the scene ends. At 55% boss health, 40% hero health or 40 s, scene `ember_answers`: Erebus tells the hero to
  kneel, the class's god answers (Story.EmberGods: Guardian Khepri, Slayer Korrin, Shadow Nyx, Arcanist Vex, Oracle
  Ostra; the pledged patron if any) with its own line, title card "THE EMBER ANSWERS", then
  **PatronService.Borrow**: that god's Champion Form for 22 s (+200% damage, +30% speed, cooldowns x0.35) and a burst
  (15% of the boss's health, 80% of the adds'). Reward: Rare weapon, Codex "The Echo in the Ember", the Sand-Skiff.
  `m1_echo` then sends the hero back to Ithra, who names it: at 25 the hero swears to a patron and the shape is theirs.
  Old heroes skip both (`Since = "m1_crossing"`). Hooks (StoryService): Steps[i].SceneDelay, StoryBoss RaiseAfter,
  Bosses Hold / Adds / Ember; Cutscene lines `Who = "@God"` with per-god `Texts`.
- **Coach, not slideshow** (QuestGuide): one tip at a time on the rail, each at its moment and gone when done: MOVE (16
  studs walked), TALK (while Ithra waits), FIGHT (at the wraiths, 2 kills), NEW ABILITY (level 2: "Press Q to use
  <name>", done on a Q/E/R cast), RIDE (mount owned, done when mounted). New hero = level <= 3 and m1_unlit not done.
- **Phone** (UiKit.IsPhone, short side < 520 px): `UiKit.AutoScale(root, ref, reserve, phoneFloor)`; windows opt in
  with `UiKit.PhoneFloor` (0.85: quest log, journal, inventory / sheet / stash, dialog, map, daily reward) so text is
  ~11 px instead of ~8. The Abilities window has its own phone layout (760 x 400, LOADOUT | CODEX | DETAILS tabs; see
  AbilitiesUi's header).
- Popups never stack: the daily reward waits for the opening cutscene, dialogs and the tips, and for a new hero until
  the first quest is done (or level 3).
- The tracker names one objective ("Speak with Ithra at the shrine"); the tips (MOVE, FIGHT, ABILITIES, TALK, FIND
  YOUR WAY) start once the hero has been in the world for 2 s with nothing else on screen, one line each, worded for
  the input type, and pause while a dialog or cutscene is up.

### Analytics (`Online/Telemetry`)

Onboarding funnel (`LogOnboardingFunnelStepEvent`, once per player per session; renumbered 2026-12-18): 1 Menu,
2 Class Picked, 3 Look Chosen, 4 Awakened, 5 First Quest Done, 6 First Kill, 7 Level 2, 8 First Ability Used (Q/E/R),
9 Colossus Rises, 10 Champion Form, 11 Colossus Defeated, 12 First Ride, 13 Level 5, 14 First Dungeon, 15 Level 10,
16 Patron Pledged.

Economy (`LogEconomyEvent`, currency Gold): sources from `InventoryService.AddGold` with the calling service as the
SKU (QuestService, LootService, AchievementService ...), batched per player and type every 60 s and on leave; sinks
logged at once (shops, repairs, Forge, Talents, Respec, Patron, Exchange fees ...). Analytics only fire on published
servers; Studio prints `[Analytics] ...` instead.

### Pre-launch checklist (only a published test can prove these)

- [ ] Studio API access on, `PersistInStudio = true`: create a hero, leave, rejoin; numbers match.
- [ ] Two servers: join server A, then teleport/join server B with the same account; B waits, A saves and releases,
      B loads the newer data (no rollback).
- [ ] Shut down a server with players in it (Shutdown All Servers); everyone's last progress is there on rejoin.
- [ ] Analytics: the funnel and economy events appear in the Creator Dashboard (allow 24-48 h).
- [ ] RTBF: the Dashboard key template `u_{UserId}` is set for `Online_v1`.
- [ ] Phone and tablet on real devices (touch targets, notch, performance at low graphics), and a real gamepad.
- [ ] The Exchange and guild topics across two servers (a sale on A shows on B).
- [ ] Ambrosia: create the 5 developer products and fill `ProductId`s only when ready to sell.
- [ ] Server memory and heartbeat with 20+ players in Helios' Rest and in the Sundered Fields.
- [ ] MessagingService and DataStore budgets under load (the Studio budget is not representative).

# Wave 9: Closing the gaps (2026-12-24)

An audit on 2026-12-24 found most of the "what next" list already built (guilds, sets, Forge rerolls, rifts, the
finder, weather and day/night, touch and gamepad, the weekly boss chest, the hit feel). This wave fills only the real
gaps. Parallel builders, each owning its files; nobody play-tests except the coordinator (one Studio, one tester).
Builders may compile-check in Studio Edit only. Keep changes backward-compatible with existing profiles (new profile
keys default when missing). Each stream writes its notes under its own heading below, and nowhere else in this file.

| Stream | Owns (edit only these, plus new files you create) |
|---|---|
| A Content | `Shared/Online/Quests.lua`, `Shared/Online/Story.lua`, `Shared/Online/Npcs.lua`, `Services/Online/QuestService.lua`, `Services/Online/StoryService.lua`, `Controllers/Online/QuestUi.lua`, `Controllers/Online/StoryUi.lua`, `Controllers/Online/NpcView.lua` |
| B Builds | `LoadoutService`, `TalentService`, `GearStatService`, `PatronService`, `Shared/Online/ItemSets.lua`, `Shared/Online/Patrons.lua`, `Shared/Online/Talents.lua`, `Controllers/Online/TalentsUi.lua`, `AbilitiesUi.lua`, `PatronUi.lua`, `Services/Online/CraftService.lua`, `Shared/Online/Crafting.lua` |
| C Competitive | `MatchService`, `RatingService`, `Shared/Config.lua` (Match section only), `Shared/Online/Duels.lua`, `DuelService`, `Ui/LeaderboardView.lua`, `Shared/Online/Rifts.lua`, `RiftService`, `RiftUi`, `Shared/Online/Seasons.lua`, `AchievementService`, new `LeaderboardService` / `LeaderboardUi` |
| D Presentation | `Controllers/Online/Cutscene.lua`, `WorldEventService`, `RaidService`, `DungeonGateService`, `Telemetry`, new `BossIntroService`, new `TutorialCards` controller |
| Coordinator | `Shared/Trials/MobDefs/*`, `Shared/Online/Raids.lua`, `Shared/Online/Mounts.lua`, `MobKits/*`, `MountKits/*`, everything else, integration, play tests |

Cross-stream hooks: C calls `BossIntroService.Play(players, bossKey, displayName, model)` (D creates it) when a rift
guardian spawns; D's Telemetry exposes `Telemetry.Progression(player, kind, id, extra)` and
`Telemetry.Funnel(player, funnel, step, name)` that A/B/C may call. If D's module isn't there yet, guard with pcall.

### Stream A notes

Built (compile-checked in Studio Edit only; not play-tested). Files: `Shared/Online/Quests.lua`, `Npcs.lua`,
`Story.lua`, `Services/Online/QuestService.lua`, `StoryService.lua`, `Controllers/Online/QuestUi.lua`, `StoryUi.lua`.
- **Olympus side lines** (L36-45, no story gate): *Atalanta's Last Hunt* `ol_side_hunt_1..3` (Atalanta, Hearth
  (-398,238)); *The Muses' Missing Verses* `ol_side_muse_1..3` (Thalia, Muse of Comedy, Hearth (-282,200); ends with a
  Talk to Aglaia); *Kedalion's Forge-Work* `ol_side_kedalion_1..3` (Kedalion, forge island (312,18); ends with a Deliver
  to Daedalus).
- **Frostveil side lines** (L46-54): *Midwinter Mead* `fv_side_mead_1..3` (Hrafn, Ravenhold (-290,304); Delivers to
  Ulfhild and Bragi); *The Sea-Raven's Crew* `fv_side_crew_1..2` (Ásta, npc id `Asta`, (-372,302); memorial stones
  (150,-118)/(196,-126) by the Drowned Hulk, Talk to Bragi); *Eitri's Cold Forge* `fv_side_eitri_1..2` (Eitri, (-244,292);
  tool-chest Interact at (398,-266) in the Glacier's Maw).
- **New daily boards** (`Quests.BoardVersion` 3 -> 4, so every hero's board rerolls once): `OlympusBoard` herm
  (-290,244) with `b_ol_*` (8), `FrostveilBoard` notice-pole (-266,244) with `b_fv_*` (8), and the Sundered Fields'
  `ConcordBoard` (-414,22) / `PactBoard` (414,22) with `b_sf_<soldiers|shrines|patrol|heroes|titan>_<concord|pact>`.
  Each board is hidden from the other banner (`HiddenIf` faction flag). New `def.Faction` ("Concord"|"Pact"|"Any"),
  checked in `available()` against `Hero.War.Faction`.
- **New objective `Tally`** `{ Stat, Count, Ever? }`: counts an AchievementService tally (`Hero.Tally[Stat]`) from the
  moment the objective began (`entry.Base["step:index"]`, primed on Accept and on each new step, sanitised in
  `questsOf`), or the whole tally with `Ever = true`. Read by the 0.5 s poll. Used by Sundered contracts (WarBotKills,
  WarCaptures, WarKills, WarTitans), weeklies and Act IX.
- **Weekly contracts** at the Helios' Rest `BountyBoard`: 13 `w_*` defs (Kind "Bounty", `Weekly = true`), 3 offered per
  hero per UTC week (Monday 00:00, same formula as BattlePass) by `Quests.OfferedWeeklies(week, userId, level)`
  (MinLevel filter: rifts 50, raid 75). Saved in `Hero.Quests.Weekly = { Week, Offered, Taken }` (defaults
  `{ Week = 0 }`, so old profiles roll on first look). Rewards: XpPct 0.8, `GoldPerLevel` 30 x level (then GoldScale),
  Essence 80-220, a Rare/Legendary item and/or new `Rewards.Shards` (Forge shards via `CraftService.AddShards`). The
  "Quests" event gains `Weeklies = { Week, Offered, Taken, ResetIn }`; QuestView and QuestUpdate gain `Weekly`.
  QuestUi labels them WEEKLY CONTRACT(S) and appends shard rewards to its text; the 30 s daily check also rolls the week
  (toast "New weekly contracts are posted on the Helios' Rest board.").
- **Act IX "The Rekindling"** (L80, Zone Outskirts, Codex `codex_after`, `codex_rekindling`): `m9_halls` (Tally
  RaidClears, Ever: a hero who already cleared the raid goes straight on) -> `m9_ashes` (scene `act9`, Oracle) ->
  `m9_sparks` (Delivers to StoryTamamo/StoryMaren/StorySkadi/StoryAriadne) -> `m9_remnant` (StoryBoss `unlit_remnant`:
  story_unlit_colossus at L80 in the Dune Fringe, scene `remnant_rise`) -> `m9_rekindling` (Choice with Hestia on
  Olympus). New `Story.Acts[i].EndScene`: Act VIII keeps "finale", Act IX plays the new "epilogue" scene on Olympus
  (Tartarus hook, "THE PANTHEON BURNS AGAIN"). StoryUi's finished line updated.
- QuestService fires `Telemetry.Progression(player, "Quest<Main|Side|Bounty|Weekly>", id, { Act, Zone })` on
  completion through `call()` (a no-op without it).

Coordinator, please test: a weekly at the Helios' Rest board (offer, Tally progress from 0, turn-in pays shards);
an Olympus/Frostveil/Sundered board (Sundered needs a sworn banner, and only your banner's board shows); one side quest
per new giver (the Interact spots: nests, memorial stones, Eitri's chest are on walkable ground?); Act IX from a hero
with m8_unlit done, before and after a raid clear, through the remnant fight and the epilogue scene. Not done / not
mine: DialogUi.RewardsText (the board offer card) does not list `Shards`; the new NPCs (Atalanta, Thalia, Kedalion,
Hrafn, Ásta, Eitri) and four boards still need generated avatars/portraits; weeklies count as bounties in
AchievementService's BountiesCompleted.
### Stream B notes
**Saved builds** (new `Shared/Online/Builds.lua` rules, new `Services/Online/BuildService.lua`, started from the end
of `TalentService.Start` via `OnlineNet.Lazy`; adding it to Main's list after TalentService is harmless, Start is
idempotent).
- Data: `hero.Talents.Builds = { Slots = { ["1".."5"] = { Name, Class, Patron?, Loadout = {[slot]=id}, Sockets =
  {[abilityId]={rune|false, rune|false}}, Nodes = {[nodeId]=rank}, Spec?, Saved } }, Active = "n"? }`. Stored inside
  the Talents table because ProfileService serializes only named hero keys and Talents is already opaque/saved; no
  ProfileService change needed (a top-level `Hero.Builds` would need a serializer line there). Missing data = empty
  slots. Slots: 3, a 4th at level 40, a 5th at 60 (`Builds.UnlockLevels`). Gear is not part of a build.
- OnlineAction: `GetBuilds`, `BuildSave(index, name?)`, `BuildLoad(index)`, `BuildRename(index, name)`,
  `BuildClear(index)` (also publishes on `GetState`). OnlineEvent `Builds` { Level, MaxSlots, UnlockLevels, Active,
  Class, Patron, Slots = { { Index, Unlocked, Empty, Name, Class, Patron, Spec, Points, Loadout, Runes, Saved } } }.
  Names: `Builds.CleanName` (20 chars) + TextService broadcast filter, refused if the filter changes them (Studio:
  accepted when the filter is unavailable).
- Load: free, anywhere, refused while `WorldService.InCombat` / `PartyService.InCombat`, while `InRaid` is set (whole
  raid; if RaidService grows `InEncounter(player)` only during encounters), in a rift (`RiftService.IsInRift` /
  `RiftTier`), in a match / Trials run; 1.5 s throttle; only the build's own class. Re-validated:
  `LoadoutService.ApplyBuild` (new; also `Snapshot`) skips abilities no longer known / allowed (signature without its
  patron, class, group) and lets the kit fill the slot, unsockets the outgoing abilities' runes to the stack and
  socket only runes still owned / fitting / opened by rank; `TalentService.ApplyBuild` (new; also `Snapshot`)
  re-learns the tree with `Talents.Restore` (new: greedy CanLearn, low tiers first) and takes the build's spec only
  at 30+ of the same class (switching spec this way is free: it is the point of builds). A toast lists what was left
  out. Telemetry: `Progression(player, "Build", "Save"|"Load", {Index})` when present.
- UI: TalentsUi has a BUILDS strip under the header (window 34 px taller): 5 slot buttons (★ = active, 🔒 Lv N,
  hover tooltip with class/spec/points/abilities), name box (Enter renames the selected build), SAVE (confirm to
  overwrite), LOAD, right-click a slot twice to clear. AbilitiesUi untouched.

**Patron sets** (`ItemSets`, 16 sets, id `patron_<god>`, e.g. `patron_khepri`, `patron_bront`; `Class` = the god's
class, new field `Patron` = the god; pieces Helm / Chest / Amulet / Relic).
- 2-piece: a small class stat pair + "Devotion": the god's Favoured abilities +10% damage / healing, -5% cooldown.
- 4-piece, the 12 gods with a patron passive: Champion Form +3 s / +5% damage, the god's `Patron_*` proc damage +30%,
  and the **empowered gift** (`Patrons.EmpoweredTuning`: stronger passive numbers, text `Patrons.EmpoweredText`).
  Khepri / Skadi / Tamamo / Lyra (champion passives): another +10% Favoured / -5% cooldown and Form +4 s / +10%.
  Where the god has a champion ability boon the 4-piece also grants it at Epic (Khepri Sandburst, Bront Ricochet Axe,
  Korrin Rising Flame, Oren Ink Crescent, Nyx Fan of Knives, Ariadne Running Stitch, Vex Starburst, Skadi Deep Freeze,
  Ostra Split Ray).
- Gating: `ItemSets.BonusSheet(equipment, class, patron)` counts a patron set only with exactly its god pledged
  (CraftService passes `Patrons.Of(hero)`); `ItemSets.PatronBonus(equipment, patron)` feeds PatronService (Favoured
  damage / cooldown / heal share, Form duration / damage, proc damage), recomputed on Attach and
  `InventoryService.EquipmentChanged`. `ItemSets.Works(set, class, patron?)` takes an optional patron.
- Obtaining: Forge recipe `"Patron"` (Crafting, 700 gold x level scale, 8 Veiled Shards, 6 Embers) shows in CraftUi
  automatically; the server refuses without a patron or for a slot the set lacks. Set drops (`RollSetDrop` ->
  `ItemSets.Roll(rng, class, patron)`) weight the pledged god's set 1.5 (others' patron sets never drop); the generic
  "Set" recipe excludes patron sets. Debug: `DebugCommand:Invoke("GiveSetItem", name?, "patron_bront", "Helm")`.
- Tooltips: `ItemSets.Describe` now starts the first row with "Needs Bront as your patron god (Guardian, level 25+)" and
  lists the Patron effects, so ItemTooltip shows them unchanged.

**For the coordinator** (files I don't own):
1. `PatronPassives.Attach(player, model, championId, tuning?)`: accept the 4th arg — `local tuning = (type(override) ==
   "table" and override) or (championId and Patrons.Tuning(championId))` (PatronService already passes it and
   Detach/Attaches when the 4-piece flips). Until then the empowered gift does nothing; the rest of the set works.
2. ItemTooltip (optional): the (2)/(4) rows light by piece count only; for a patron set they could also dim when
   `OnlinePatron` (player attribute) isn't the set's `Patron`.
3. RaidService (optional): `RaidService.InEncounter(player) -> boolean` lets builds swap between raid fights.
4. Test: SetLevel 30, swap specs/talents/abilities between two saved builds out of combat; try LOAD while hitting a
   mob (refused); SetPatron Bront + GiveSetItem patron_bront x4 -> character sheet stats, Ricochet Axe, longer Form;
   Forge "Patron" recipe with and without a patron; rename with a bad word (refused).
### Stream C notes

Built (compile-checked in Studio Edit only; not play-tested):
- **Ranked queues 2v2 / 3v3.** `Config.Match.QueueModes = { "2v2", "3v3" }` (Mode stays the default). MatchService keeps a
  queue per mode (lobby entry `Mode`; lobby action `SetQueueMode(mode)`; `MatchService.SetReady(player, ready, mode?)`);
  the first mode with enough ready humans starts (longest wait first); `match.Mode / TeamSize`; State snapshot adds
  `Queues = { [mode] = { Ready, Required, TeamSize } }` and lobby rows `Mode`. Player attribute `QueueMode`. VS AI unchanged.
- **Separate ratings + arena seasons** (RatingService). Profile keeps 2v2 in the old top-level fields (old profiles load
  as 2v2), other modes in `Modes[mode]`, plus `Peak`, `Games`, `Season`, `Pending`, `Claimed`. Boards:
  `ArenaRating_v1` (2v2, unchanged), `ArenaRating_v1_3v3`, season boards `ArenaRating_v1_<mode>_<seasonId>`
  (`RatingService.BoardStore`). Season from `Seasons.Current()`: at a new season ratings move `SeasonSoftReset` (0.5)
  back to 1000; the old season's best tier (peak, a mode needs `SeasonMinGames` = 5 games) becomes Pending and is
  granted once a hero is loaded: `Seasons.ArenaRewardsFor(tier)` (gold, placeholder cosmetics via
  `CosmeticService.Grant`, top title into `Hero.Endgame.Titles`), then `Claimed[season]` (idempotent). MatchEvent
  "Profile" adds `Modes`, `Season`. Attributes `Rating_2v2`, `Rating_3v3`. Debug `SetRating(name, rating, mode?)`,
  `ArenaSeasonRoll(name?)` (use with `SetSeason`).
- **Coliseum** (DuelService): `ColiseumJoin(mode?)` (attribute `ColiseumMode`), new `ColiseumInfo()` -> "ColiseumInfo".
- **Leaderboards** (new `Services/Online/LeaderboardService`, `Controllers/Online/LeaderboardUi` "HALL OF CHAMPIONS"):
  rift ladders (via new `RiftService.ReadBoard`), arena 2v2/3v3 (season / all time), achievement points
  (`AchievePoints_v1`, new `AchievementService.Points`), fastest clears `FastClear_v1_<Dungeon|Raid>_<id>` (ascending).
  Write only on improvement (session best + UpdateAsync keep-best, budget + retries), reads top 50 cached 60 s, names
  batched via UserService, Studio = in-memory unless `PersistInStudio = true`. Net: `BoardGet(kind, sub, season)` ->
  "Board". **Monument**: Helios' Rest zone-local (-300, 222) north of the waypoint plaza, stone plinth + SurfaceGui
  top 10 cycling 8 boards every 10 s, ProximityPrompt F -> OpenScreen "Leaderboards". Debug `BoardClear(kind, id, s)`,
  `BoardRefresh()`.
- **Rift weekly affixes** (`Rifts.Affixes`, `Rifts.AffixesFor(tier, week)`): slot 1 alternates Tyrannical / Fortified,
  slots 2-3 from Volcanic, Bolstering, Necrotic, Storming, Sanguine, Raging, seeded by the UTC week; 2 from tier 10, 3
  from 40; fixed per run. Effects in RiftService (DamageFilter / HealFilter / Died / hazard scheduler; telegraphs via
  TrialEvent, visuals via EliteEvent Burst/Pool). RiftUi: RIFTS tab lists them, tracker shows glyphs + Necrotic stacks;
  `RiftInfo.Affixes`, `RiftStarted.Affixes`, attributes `RiftAffixes`, `RiftNecrotic`, mob `RiftBolster`. Debug
  `RiftAffixes("Fortified,Volcanic,Sanguine" | "clear")`.
- **Guardian intro**: `BossIntroService.Play(members, mobId, "<name>, Rift Guardian", model)` if the module exists.
- **Earned titles**: `SetTitle("T:<text>")` equips a `Hero.Endgame.Titles` title; "Journal" adds `ExtraTitles`.
- Telemetry: `Telemetry.Progression(player, "Rift", tier, { Value = seconds, Detail = "InTime"|"Late" })` per clear.

For the coordinator (files I don't own):
1. **Dungeon clear times** - `DungeonGateService`: record `info.StartedAt = os.clock()` when the run starts (in the
   `info` table built before `TrialService.StartOnlineRun`), and in `h.Finish(run, victory, members)` (~line 533), when
   `victory`, collect the member players and call
   `LeaderboardService.SubmitClear(players, "Dungeon", info.RealmId, os.clock() - info.StartedAt)` (pcall'd, via
   `OnlineNet.Lazy("Online/LeaderboardService")`). Board ids must be the Raids activity ids (Necropolis / Yomi / Asphodel).
2. **Raid clear time** - `RaidService.victory(raid, bossKey, at)` (~line 1513), inside `if bossKey == "erebus" then`:
   `LeaderboardService.SubmitClear(humansIn(raid), "Raid", "Erebus", os.clock() - raid.StartedAt)` (raid.StartedAt
   exists, ~line 710).
3. **ProfileService** ~line 766: `character.Title` is dropped unless it is an achievement id; also keep titles starting
   with `"T:"` (e.g. `if title and (character.Achievements[title] or string.sub(title, 1, 2) == "T:")`), else equipped
   season/arena titles reset on rejoin.
4. **JournalUi** Titles tab: list `Journal.ExtraTitles` with EQUIP -> `SetTitle("T:" .. text)`.
5. **DuelUi** Coliseum panel: replace ENTER THE COLISEUM with two buttons `ColiseumJoin("2v2")` / `ColiseumJoin("3v3")`
   (plus "HALL OF CHAMPIONS" -> `LeaderboardUi.Toggle(true, "Arena")`). The queue bar can read attribute `ColiseumMode`.
6. **LobbyController** (optional): a 2v2 / 3v3 toggle sending LobbyAction `SetQueueMode`; state has `Queues`.
7. **Bootstraps**: add `"Online/LeaderboardService"` to Main.server.lua START_ORDER (after RiftService) and
   `startOnline("LeaderboardUi")` in ClientMain, plus a WindowMenu entry (`Module = "LeaderboardUi", Open =
   call("LeaderboardUi", "Toggle")`). Until then RiftService.Start / RiftUi.Start start them (both guard double starts).
8. **Cosmetics.lua**: arena reward ids in `Seasons.ArenaRewards` are placeholders (royal_cape, storm_crown,
   thunder_trail, starfield_cape, golden_halo); add dedicated not-for-sale defs (`Unlock = { Kind = "Season" }`) and
   swap the ids. MobPlates could show `RiftBolster` stacks.
9. Optional: register `ArenaRating_v1` (2v2) in Creator Hub as the experience's Global leaderboard.

Uncertain: the monument spot (-300, 222) was picked from Outskirts.lua props/NPC positions, not seen in Studio; move
`MONUMENT_AT` in LeaderboardService if it clashes. Affix tuning is first-pass. Ranked 3v3 needs 6 humans live.
### Stream D notes
- **Boss intros** (`Services/Online/BossIntroService`): `Play(players, bossKey, displayName, model, opts?)` fires the
  story's `StoryBossIntro` with a new `Pan` field (s, max 2.5): first meeting per hero = a short camera swing + name
  card (boss stunned for the swing), after that the card only; `opts.Engaged = true` = card only (fight under way).
  Seen per hero in `Hero.Endgame.Intro.Bosses` (opaque, no ProfileService change). Epithets: `BossIntroService.Epithets`
  (Achlys "Mist of Sorrow", Erebus "The Primordial Dark", wardens, zone bosses), else the BossRoster Title, else the
  text after the name's comma. Cutscene: `Pan` plays the short swing (falls back to the card if the boss isn't
  streamed in or another scene is queued). Wired: raid bosses (mechanics banner now follows 2.6 s later), dungeon
  wardens (DungeonGateService watches `Workspace.Trials.Mobs` for its run's Boss), world/Myth bosses (heroes reaching
  the area, once per body; swing only before the boss hits or is hit / is hurt).
- **Tutorial cards** (`Controllers/Online/TutorialCards`, server `Services/Online/TutorialService`): one-time cards on
  the notice rail under QuestGuide's coach: potion, inventory, map/waypoint, talents, abilities (lv 3), mount (first
  ride), finder (lv 10), patron (PatronReady). Text per InputMode; OPEN button via WindowMenu. Triggers only on changes
  after the first snapshot. Seen per hero in `Hero.Endgame.Intro.Tips` (OnlineAction `TipsGet` / `TipSeen`, OnlineEvent
  `Tips`); a hero of level 6+ without the table starts with the tips below its level marked seen. Studio: workspace
  attribute `DebugTip = "<id>"` shows a card. Fallback starts: Cutscene.Start starts TutorialCards, Telemetry.Start
  starts TutorialService (both idempotent).
- **Analytics** (Telemetry): `Funnel(player, funnel, step, name?, fields?)`, `EndFunnel`, `Progression(player, kind,
  id, extra?)` (custom event "Progression"; LogProgressionEvent isn't in the current API guidance), `Custom(player,
  name, value?, fields?)`. Funnels Dungeon / Raid / Rift / Shop (steps in Telemetry's header). Instrumented: Dungeon
  (gate Queued, Entered, Warden, Cleared + Progression DungeonClear), Raid (all 5 steps, Progression RaidBoss, Custom
  RaidWipe), world bosses (Custom WorldBoss Arrived/Success/Fail, Progression WorldBoss).
- **Coordinator hooks still needed:**
  - `ServerScriptService/Main.server.lua`: add `"Online/BossIntroService",` and `"Online/TutorialService",` before
    `"Online/Telemetry"` in START_ORDER and both `= true` in OPTIONAL (optional: Telemetry starts TutorialService anyway).
  - `ClientMain.client.lua` after `startOnline("Cutscene")`: `startOnline("TutorialCards")` (optional: Cutscene starts it).
  - `FinderService.lua` `queue()`, after `p:SetAttribute("LfgQueued", activity.Id)` (~:425): `if activity.Kind ~=
    "Raid" then pcall(function() require(script.Parent.Telemetry).Funnel(p, "Dungeon", 1, nil, { "Dungeon - " ..
    activity.RealmId, "Source - Finder", "Role - " .. tostring(roles[p]) }) end) end`
  - Stream C (RiftService): `Funnel(p, "Rift", 1)` at run start, `2` when the guardian spawns (with
    `BossIntroService.Play(players, guardianMobId, name, model)`), `3` on completion; on timeout `Custom(p, "RiftResult",
    1, { "Tier - n", "Result - Timeout" })` and `EndFunnel(p, "Rift")`.
  - Shop: open / preview are client-only today, so: `ShopUi` sends `OnlineClient.Send("ShopFunnel", 1)` on open and
    `("ShopFunnel", 2)` on the first preview; `CosmeticService.Start` (~:514) adds `OnlineNet.On("ShopFunnel",
    function(p, step) if step == 1 or step == 2 then pcall(function() require(script.Parent.Telemetry).Funnel(p,
    "Shop", step) end) end end)` (client may only send 1-2); `buyCosmetic` / `buyBundle` log step 3 on entry and step 4
    after the purchase is granted.
### Coordinator notes
**Integration (wave 9)** (compile-checked in Studio Edit; not play-tested):
- DungeonGateService: `info.StartedAt` set in `hooks(info)` (right before StartOnlineRun); a non-Scripted victory calls
  `LeaderboardService.SubmitClear(players, "Dungeon", RealmId, seconds)` (lazy, pcall'd). RaidService: `raid.StartedAt`
  (new field, set at launch) and `SubmitClear(humansIn(raid), "Raid", "Erebus", seconds)` on the Erebus kill.
- ProfileService keeps `Title` = `"T:<text>"` (cap raised 64 -> 80 to match SetTitle). JournalUi TITLES lists
  `Journal.ExtraTitles` first with EQUIP -> `SetTitle("T:" .. text)`; the header shows T: titles without the prefix
  (nameplates already get the stripped text from the `Title` attribute).
- DuelUi Coliseum panel: `2v2` / `3v3` buttons (`ColiseumJoin(mode)`) + HALL OF CHAMPIONS (`LeaderboardUi.Toggle(true, "Arena")`).
- Main START_ORDER/OPTIONAL: LeaderboardService, BossIntroService, TutorialService (before Telemetry). ClientMain:
  `startOnline("TutorialCards")` after Cutscene, `startOnline("LeaderboardUi")` after ExchangeUi. WindowMenu entry
  `Leaderboards` (label LADDERS, glyph ▲); no new keybind.
- Arena cosmetics (Cosmetics.lua, `Unlock = { Kind = "Arena", Tier }`, never sold, no Cost): gladiator_cape (Gold,
  Cape/Gold hem), gladiator_storm (Platinum, Storm aura), gladiator_trail (Diamond, Spark trail),
  gladiator_master_cape (Master, Cape/Stars), gladiator_halo (Grandmaster, Halo). Recolours of existing CosmeticFx
  styles; no shop renders yet (ShopUi draws its procedural icon). `SourceText` / ShopUi say "Earned in the Coliseum".
  Seasons.ArenaRewards now points at them.
- RiftService: Rift funnel 1 (run start), 2 (guardian spawned), 3 (completed, then EndFunnel); timeout and wipe log
  `Custom "RiftResult" { Tier - n, Result - Timeout|Wipe }` + EndFunnel. Fixed: `bossIntro` was a local defined
  after `spawnGuardian` (a nil global call at guardian spawn); moved above it.
- Not done: RiftBolster stacks on plates (MobPlates draws only World mobs; rift mobs use HealthBarController's bars),
  BuildService in Main (Stream B: TalentService starts it), FinderService / ShopFunnel hooks from Stream D's list,
  LobbyController queue toggle.

#### Coordinator play test (2026-12-24, Studio, one player + companions)
- Passed: clean boot (no errors); hero creation; saved builds (save, rename, second slot, load); a 4-piece
  patron set (Korrin) equips and attaches the passive; rift tier 12 with the week's affixes (Tyrannical, Volcanic),
  guardian, completion and the Rift funnel; world-boss intro card (Plutus); the raid's trash skip, Achlys' intro and
  banner; weekly contracts (offered 3, accepted at the board, kills count: 4/400); Act IX start and its title scene;
  the RIDE tutorial card; the leaderboard monument stands in the town square.
- Fixed during the test: `TalentService.ApplyBuild` called the local `changed()` before it was declared (build
  loads lost their talents); companions now weigh `BotFocus` adds at -70 (was -25: mourners at the arena edge lived
  all fight); RegionBanner waits for a boss name card (`BossCardUntil` attribute set by Cutscene) instead of drawing
  over it; DialogUi.RewardsText lists Forge shards (QuestUi no longer appends them).
- Achlys after the Mourner softening + focus fix, with the human hero kept alive: the Wail at 54 s, all 3 mourners
  dead 22 s later, Achlys 18% at 140 s with no wipe. A wipe is called when every human is down, so an idle test hero
  still wipes; a playing human should clear it.
- Not tested: arena 2v2/3v3 queues (need 4-6 real players), arena season roll, dungeon clear-time boards, the
  Olympus / Frostveil side quests and boards in their zones, the Sundered banner boards, Act IX past m9_ashes.
- Open: the 6 new NPCs (Atalanta, Thalia, Kedalion, Hrafn, Ásta, Eitri) use part-built figures until avatars are
  generated (generate_avatar uploads assets to the owner's account: needs the owner's OK).
