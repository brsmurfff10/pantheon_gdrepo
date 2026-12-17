# Trials of the Pantheon: co-op roguelite (design + build contract)

Status: wave 1 under construction (2026-11-25). This file is the contract between the pieces. Read it whole
before touching code, then read `roblox/PORTING.md` (ground rules, engine APIs, file naming).

## The game

1–4 players (plus optional AI allies from BotService) each pick a Pantheon champion, using its full
existing ability kit, and fight through a **realm**: a chain of rooms ending in a boss. Between rooms they
pick **boons**, upgrades that change how their abilities work. Dying ends the run. Run currency is spent in
the run; meta currency is kept for permanent upgrades. It's solo-viable, better with friends.

Later (wave 2+): Ascended-god bosses (a giant boosted champion with boss moves; realm 1's is Ascended
Ostra), more realms. The asymmetric "Ascension" mode (a player controls the Ascended god) is ON HOLD at
the owner's request (2026-11-25): don't build it. Design every system so a boss is "a mob with phases" and a player-controlled god can reuse it.

### Run structure (realm 1, "Sunscorched Necropolis")

8 rooms: Combat, Combat, Choice, Combat, Elite, Combat, Choice, Boss. Wave 1 ships the boss room as a
**Golem warden** (a scaled-up elite golem with 2 phases) until Ascended Ostra exists.
- **Combat:** 2–3 waves of mobs; the next wave arrives when the current one is nearly cleared. Clearing the
  room spawns its reward (a boon orb, an obol pile or a heal), then the exit door(s) open.
- **Elite:** one or two elite mobs (x1.6 size, x4 health, one affix: Shielded, Hasted, Vampiric or
  Molten) plus fodder.
- **Choice:** no fight. Pick ONE of: a shop (spend obols: boon, heal, max health), a fountain (heal 50%; the first
  use in the room also heals the ally bots), or a boon shrine (pick 1 of 3 boons). All three props stand in the room;
  a player uses one by walking up to it (its card opens within 15 studs; the server accepts picks within
  `Config.Trials.ChoiceUseRange`).
- **Doors:** a cleared room shows 2 exit doors (1 in the last room before a boss). Each door shows its
  room's reward type (Boon / Obols / Heal / Shop / Elite), as in Hades. Any party member stepping into a
  door votes for it; the majority goes (ties: first voter).
- **Scaling:** mob health x(1 + 0.10 * roomIndex), damage x(1 + 0.09 * roomIndex), health x(1 + 0.6 * (partySize − 1)) where each AI ally counts 0.5 (`Config.Trials.BotScalingWeight`). Fight-room clears heal 8%. See `roblox/notes/trials_balance.md`.
- **Death:** a downed champion (health 0) can be revived by an ally standing next to them for 3 s; if the
  whole party is down, the run ends. Solo: 1 "Death Defiance" (meta upgrade) revives in place.

### Currencies
- **Obols** (run): dropped by mobs and room rewards, spent in shops, lost at the end of the run.
- **Ichor** (meta, saved): earned per room cleared and per boss, kept, spent on permanent upgrades in the
  lobby (the "Altar"): +max health, +starting obols, +1 boon reroll, Death Defiance, +5% damage. 5 ranks each.

### Boons (shown to players as "Aspects")
Player-facing text calls them **Aspects** (the owner's choice, 2026-11-25). Code, data and protocol names keep
"Boon" (`BoonService`, `Boons.lua`, `BoonOffer`, `PickBoon`, door kind `"Boon"`); only displayed text says Aspect.

Data-driven in `Shared/Trials/Boons.lua`. Each boon has an id, a god (theme and colour), rarity (Common /
Rare / Epic: bigger numbers), name, description and an effect spec. Offers are 3 boons; rarity is rolled.

Effect kinds (wave 1):
- **Stat:** `DamageMult`, `CooldownMult` (by slot or all), `MoveSpeedMult`, `MaxHealthAdd`,
  `HealingMult`, `Lifesteal`.
- **Proc:** on hit (chance or every Nth hit), on kill, or on dash. Payloads: `Burn`, `Chill` (slow),
  `ChainLightning` (bounces to N nearby mobs), `Explode` (AoE on kill), `HealSelf`, `Shield`.
- **Ability:** a champion-specific change keyed by ability id, read by that champion's service, e.g.
  Ostra `RayOfDawn: SplitBeam`, Vex `Lance: Pierce+Return`. Wave 1: 3 per champion for Ostra, Vex, Bront
  and Skadi; every other champion still gets the generic boons.

Gods for wave 1 (one palette each, shown on boon cards): **Helios** (sun/burn, gold-orange), **Skadi's
Winter** (frost/chill, ice blue), **Zeus** (lightning chains, electric blue-white), **Demeter**
(healing/lifesteal, green), **Ares** (raw damage/execute, crimson), **Hermes** (speed/cooldowns, cyan).

## Architecture

### Server (`ServerScriptService/Services/Trials/`)
| Module | Owns |
|---|---|
| `TrialService.lua` | Parties, run state machine, room sequence, waves, doors, rewards, scaling, revive, run end, the `TrialEvent`/`TrialAction` remotes. `Start()` is called from `Main.server.lua`. |
| `DungeonBuilder.lua` | Wave 3: builds a run's dungeon from a layout module under `Workspace.Trials.Run_<id>` (Floor / Collision / Pieces / Tall / Gates / Decor / Lights), run slot k's layout origin at X = 2000 + 3000 * k; gates, room / clear-point queries. |
| `RealmBuilder.lua` | Shared world helpers: `Workspace.Trials` root, palette, reward-kind colours, procedural props (braziers, shop stall, fountain, shrine, throne) and the downed mark. (The wave 1 per-room templates are retired.) |
| `MobService.lua` | Spawns and drives mobs (server AI ported from Myth `scripts/world/enemy.gd`), their attacks, telegraphs, specials and elite affixes. Bosses are mobs with a `Phases` table. |
| `BoonService.lua` | Applies boons through CombatService hooks (`DamageFilters`, `DamagedListeners`, `DiedListeners`) and per-player modifier tables that champion services read (`BoonService.Has(model, boonId)`, `BoonService.Value(model, key, default)`). |
| `ProgressService.lua` | Ichor and Altar ranks in a DataStore (`Trials_v1`). Session-only in Studio, like RatingService (`Config.Trials.PersistInStudio = false`). |

Data in `ReplicatedStorage/Shared/Trials/`: `Mobs.lua` (mob definitions ported from Myth
`scripts/world/mob_defs.gd`: stats x3 to studs), `Boons.lua`, `Realms.lua` (room templates, run layout,
encounter tables), `Altar.lua` (meta upgrades). Tunables go in `Config.Trials`.

### Integration with the existing engine (must hold)
- **Mobs are Combatants.** Register them with `CombatService.Register` on team `"Mobs"`, tagged
  `"Combatant"`, with an invisible humanoid hitbox body (like SummonService's), so every champion ability,
  projectile, status and heal already works on them. Attribute `MobId` = the Mobs.lua key, `IsMob` = true,
  `Elite` = affix name or nil, `Boss` = true for bosses. Mob bodies live in `Workspace.Trials.Mobs`.
- **Regions.** Trials rooms sit outside `Config.Arena`, so:
  - `MovementValidationService.Track(character, cframe, region)` must get the room's region (a table
    shaped like Config.Arena: Center, HalfSizeX, HalfSizeZ, CornerCut, FloorY, ...);
  - `ArenaQuery` collision/terrain params must include `Workspace.Trials` (add it to `terrainFolders()`;
    create the folder at server start so `WaitForChild` never hangs);
  - BotService region detection (`REGIONS` / `insideRegion`) must accept a Trials room region;
  - SpawnService gets a `GetTrialSpawnCFrame(room, slot)`.

  Keep each change small and backward-compatible: VS AI, practice and the lobby must behave exactly as before.
- **Remotes.** Create `ReplicatedStorage.Remotes.TrialEvent` (server → client) and `TrialAction` (client →
  server) at server start if missing, as `AbilityService` does for `ChargeStart`. Rate-limit TrialAction
  like MatchService's `takeActionToken`.
- **Character spawning** for a run follows MatchService's VS AI pattern (`TeamService.Set`,
  `player:SetAttribute("ChampionId")`, `LoadCharacter`, `CharacterService.MatchCharacterReady`). Party
  team id: `"A"`. Bot allies: `BotService.Spawn(name, "A", champ, difficulty, pos, facing)`, with
  BotService made to treat team `"Mobs"` as enemies (it already uses TeamId; just verify it works).
- **Main menu.** `MainMenuController` gets a **TRIALS** entry (above VS AI). The arena-busy rule of
  MatchService doesn't apply: Trials runs live in their own space and may run alongside a VS AI match.

### Remote protocol (`TrialEvent` kinds, server → client; data tables)
- `"Party"` `{ PartyId, Host = userId, Members = {{UserId, Name, ChampionId, Ready}}, State = "Forming"|"InRun" }`
- `"RunState"` `{ RunId, Realm, RoomIndex, RoomCount, RoomKind, Phase = "Exploring"|"Fighting"|"Cleared"|"Choosing"|"Transition"|"Ended", Wave, WaveCount, Obols = {[userId]=n}, Boons = {[userId]={ {Id, Rarity} }}, Downed = {userId...}, Doors = {{Id, Kind}}, Region = {Center, HalfSizeX, HalfSizeZ}, Members = {...} }`, sent on every change.
  Wave 3 (dungeons) meanings and additions, backward-compatible:
  - `RoomIndex` = the counted depth (Combat / Elite / Choice / Boss rooms from the start, inclusive) of the last counted
    room entered; 1 in the start hall (never 0). `RoomCount` / `Rooms` = the counted rooms along the party's path
    (committed branches, else each fork's first branch); they can change when a fork commits. `RoomKind` = the last
    counted room's kind (the first one's while in the start hall).
  - `Phase = "Exploring"`: walking the halls before the first counted room. After a fight it stays `"Cleared"`, after a
    choice room `"Choosing"`, until the next counted room is entered. `"Transition"` only while the dungeon builds.
  - `Doors` = the pending fork's branch gates: `{Id, Kind, Open, Votes, VoteCount, Position = the sign point above the
    gate, Trigger = the vote plate on the floor}`; empty when no fork is up for a vote.
  - `Region` = the whole dungeon's footprint. New `RoomId` = the last counted room's layout id.
  - New `Dungeon` = `{ LayoutId, Origin (Vector3: the layout's world offset), Start, Explored = {roomId}, Cleared =
    {roomId}, Dead = {roomId} (branches sealed by a fork commit), Committed = {[forkRoomId] = targetRoomId}, Active =
    roomId? (fight in progress), Current = roomId? (last counted room), Fork = roomId? (fork up for a vote), Gates =
    {[gateId] = "Open"|"Closed"|"Sealed"}, Branches = {[first counted roomId of an unchosen branch] = reward kind}, Path
    = {roomId} }`. Clients read room rectangles from the layout module (`Shared/Trials/Dungeons/<LayoutId>`).
  - Gate Models in `Workspace.Trials.Run_<id>.Gates` carry attributes `GateId, From, To, State, Kind` (the branch reward
    kind or ""), `OpenDepth`, `Plate`, `Votes`; their parts carry `BaseCFrame` (the raised pose).
- `"BoonOffer"` `{ OfferId, Source = "Room"|"Shrine"|"Shop", Choices = {{Id, Rarity}}, Rerolls }`: to one player.
- `"ShopOffer"` `{ OfferId, Items = {{Id, Kind, Price, BoonId?}} }`
- `"Reward"` `{ Kind, Amount?, Position }`: pickup spawned (the client draws it).
- `"Telegraph"` `{ Id, Shape = "Circle"|"Line"|"Cone"|"Ring", Position, Direction, Radius?, Length?, Width?, Angle?, Duration, Danger = "Mob"|"Elite"|"Boss" }`: drawn on the floor, filling up until it fires.
- `"MobFx"` `{ Model, Kind = "Attack"|"Special"|"Death"|"Spawn"|"Affix", Attack?, Position, Direction, Target? }`
- `"RunEnd"` `{ Victory, RoomsCleared, Time, IchorEarned, Kills, DamageDealt = {[userId]=n}, Boons = ... }`
- `"Progress"` `{ Ichor, Altar = {[upgradeId]=rank} }`

`TrialAction` (client → server): `("CreateParty")`, `("JoinParty", partyId)`, `("LeaveParty")`,
`("SetChampion", id)`, `("SetReady", bool)`, `("StartRun", {AllyBots = 0..3, Difficulty})` (host only),
`("PickBoon", offerId, index)`, `("Reroll", offerId)`, `("Buy", offerId, index)`, `("PickChoice", kind)`,
`("Revive", userId)` (hold, server-checked), `("LeaveRun")`, `("BuyAltar", upgradeId)`, `("GetProgress")`.

### Mob animation state (attributes on the mob Model, server-set, client-rendered)
- `MobState` = `"Idle"|"Move"|"Attack"|"Special"|"Death"|"Spawn"`, `MobStateAt` = server time it began,
  `MobAttack` = the attack key (for Attack/Special). The client plays that clip from `GetServerTimeNow() -
  MobStateAt`, looping Idle/Move, once for the rest.
- Facing comes from the hitbox root's CFrame (the server turns it).

### Client (`StarterPlayerScripts/Controllers/Trials/`)
| Module | Owns |
|---|---|
| `MobBody.lua` | Renders each `IsMob` model: clones its rigged mob mesh from `ReplicatedStorage.VfxMeshes.Mobs.<MobId>`, drives its Bones from `MobKits/<MobId>.lua` clip data each frame (Idle/Move/Attack/Death by `MobState`), hides the hitbox, plays attack/death ToonEffects at the right frame, elite tint/size/affix aura, hit flash. Falls back to a simple coloured capsule when the mesh isn't imported. |
| `TrialsController.lua` | Party screen, champion pick (reuse the MainMenu/Lobby picker patterns and `Ui/UiKit`), run HUD (room x/8, wave, obols, boon list with tooltips, party health), boon offer cards (god colour, rarity frame, reroll), shop, choice room, doors (world BillboardGui icons), revive prompt, room-clear banner, run end screen, Altar (meta upgrades). |
| `TelegraphController.lua` | Draws `Telegraph` events: floor shapes in the toon style (inked edge, filling interior, Neon only at the edge), red for mobs, orange elite, purple boss. |

Mob health bars: extend `HealthBarController` to show mobs (small bar, elite name plate, boss bar at screen
top via TrialsController).

### Art pipeline for mobs (tools)
`roblox/tools/mob_to_roblox.py` (+ a Blender pre-pass) converts Myth's exported mobs
(`myth_gamedev/myth-arpg/assets/models/mobs/<id>/<id>.glb + .json + mats/*.gdshader`, skinned, 15–60k
tris, ~30 joints, clips idle/walk/run/attack/death) for Roblox:
1. **Decimate** to ≤ 7,000 triangles per mob, keeping skin weights and material slots (Blender, `-b`).
2. **Bake colours.** Evaluate each material's gdshader toon bands per face into sRGB COLOR_0 vertex
   colours, reusing `toon_to_roblox.py`'s GLSL→numpy machinery. Roblox reads COLOR_0 as sRGB.
3. **Write** one skinned glb with all realm mobs (named `<MobId>`, scaled to studs, x3), and
   `StarterPlayerScripts/MobKits/<MobId>.lua`: bone names, rest pose, and per-clip key-reduced bone
   transforms ready for `Bone.Transform`, clip lengths, attack impact time (from mob_defs), death
   fade/erode props.
4. **Effects.** Attack and death FX (`myth-arpg/assets/vfx/mob_<id>_attack|death`, ToonEffect format) go
   through `toon_to_roblox.py` into a `TrialsRealm1Fx.glb` + `ToonKits/Trials/*.lua` (mesh prefix
   `TrialsFx`), with the anchor/axis offsets from `<id>_fx.json` recorded in the MobKits data.

The owner imports the glbs with Import 3D (vertex colours on, double-sided off); the coordinating session
then moves the meshes to `ReplicatedStorage.VfxMeshes.Mobs` / `VfxMeshes.Trials`.

### Realm 1 mobs (Myth ids)
| Mob | Role in Pantheon | Notes |
|---|---|---|
| `sand_wraith` | melee fodder | basic swing |
| `anubite_jackal` | melee | patrols in packs |
| `mummified_priest` | ranged kiter | projectile (port `enemy_projectile.gd`) |
| `ammit_hound` | charger | telegraphed charge line |
| `serpopard` | fast | lunge special |
| `golem` | bruiser / elite / wave-1 boss | slam special (telegraphed circle) |

## Wave 1 ownership (parallel builders; don't edit outside your area)
1. **Mob pipeline:** `roblox/tools/mob_to_roblox.py` (+ its Blender script), `vfx/Roblox/TrialsRealm1Mobs.glb`,
   `vfx/Roblox/TrialsRealm1Fx.glb`, `StarterPlayerScripts/MobKits/*`, `StarterPlayerScripts/ToonKits/Trials/*`,
   `Controllers/Trials/MobBody.lua`.
2. **Mobs (server):** `Services/Trials/MobService.lua`, `Shared/Trials/Mobs.lua`, `Controllers/Trials/TelegraphController.lua`.
3. **Run + boons + progress (server):** `Services/Trials/{TrialService,RealmBuilder,BoonService,ProgressService}.lua`,
   `Shared/Trials/{Boons,Realms,Altar}.lua`, `Config.Trials`, `Main.server.lua` wiring, and the engine
   integration edits listed above (MovementValidation, ArenaQuery, BotService region, SpawnService), plus
   the champion-specific boon hooks in `Services/Champions/{Ostra,...}Service.lua` and the Bront/Vex
   handlers (keep them minimal and guarded by `BoonService.Has`).
4. **UI (client):** `Controllers/Trials/TrialsController.lua`, the TRIALS entry in `MainMenuController`,
   mob bars in `HealthBarController`, `ClientMain.client.lua` wiring.

Sub-tasks don't use the Roblox Studio MCP tools; the coordinating session playtests.

## Wave 2 ownership: playtest-ready (parallel builders; don't edit outside your area)
1. **Onboarding + mobile:** `MainMenuController.lua`, `InputController.lua`, `AimController.lua`,
   `AbilityController.lua` (touch casting only), `Shared/Keybinds.lua`, new `Controllers/MobileControls.lua`,
   new `Controllers/Trials/TutorialController.lua`, and a tutorial-done flag in `Services/Trials/ProgressService.lua`.
2. **Combat feel + sound:** new `Controllers/Trials/CombatFeelController.lua`, new `Controllers/SoundController.lua`,
   new `Shared/Sounds.lua` (name → asset id registry), `CameraController.lua` (shake only), `HealthBarController.lua`
   (damage numbers), `Controllers/Trials/MobBody.lua` (sound + hit-flash hooks), and the audio staging folder
   `roblox/assets/sounds/` (picked from Myth's `myth-arpg/assets/audio`, never edited there).
3. **Bugs + balance:** `AbilityHandlers.lua` / `ProjectileService.lua` / `CombatService.lua` (hit radius vs
   `HitboxRadius`), `BotService.lua` + `BotIntel.lua` (reviving), `Services/Trials/{TrialService,MobService,BoonService}.lua`,
   `Shared/Trials/{Mobs,Realms,Boons}.lua`, `Config.Trials`, `ToonBody.lua` (downed pose), new
   `Controllers/Trials/DownedController.lua` and `Controllers/Trials/BoonFx.lua`, and the Bront/Vex handlers.

Nobody edits `ClientMain.client.lua` or `Main.server.lua`: report the wiring lines and the coordinating session adds them.
New Trials controllers expose `Start()` and are started by `startTrials("<Name>")` in ClientMain.

## Wave 3: dungeons + mastery (2026-11-25)

### Dungeon overhaul
Realm floors stop being separate arena rooms. A run on a floor is **one connected dungeon**: a start hall,
corridors, combat chambers, side rooms, forks, and a boss hall at the end, walked through continuously.
The roguelite beats stay:
- Entering a combat chamber seals its gates; waves spawn inside; clearing it opens the gates and drops its reward.
- At a **fork** each branch's gate shows the reward type of the chamber behind it (Boon / Obols / Heal / Shop /
  Elite). The first party member through a branch gate commits it and the other branch seals (the vote stays for
  parties: stepping on a gate plate votes).
- Corridors are quiet (traps/decor, maybe a stray mob pack later). Choice rooms (shop / fountain / shrine)
  are side rooms on the path.
- Several hand-designed layouts per realm; a run picks one and randomises chamber rewards and encounter templates.

### Layout format (Blender → Roblox contract; the two dungeon builders both follow it)
Units: **studs**, +Y up, the layout's origin at its own (0, 0, 0); Blender metres × 3 = studs (Blender +X → Roblox +X,
Blender +Y → Roblox −Z, Blender +Z → Roblox +Y). Kit grid: **one cell = 9 studs** (3 m). Floor top at Y = 0.

- **Kit meshes:** one glb per realm, `vfx/Roblox/Dungeon_<Realm>.glb`, imported by the owner into
  `ReplicatedStorage.VfxMeshes.Dungeon.<Realm>` (one MeshPart per piece, named `<pieceId>`, pivot at its ground
  centre, facing −Z in Roblox, vertex colours sRGB-encoded as in `toon_to_roblox.py`). Large repeating surfaces are
  pieces too (floor tiles per cell or per 2x2 / 4x4 cells), so a layout is many instances of few meshes.
  Under ~10k triangles per piece. Ink outlines are separate pieces `<pieceId>_Ink` when used.
- **Layout module:** `ReplicatedStorage/Shared/Trials/Dungeons/<Realm>_<LayoutName>.lua` (generated; never
  hand-edited), returning:
  ```lua
  {
    Id = "Necropolis_A", Realm = "Necropolis", Version = 1,
    Bounds = { Min = {x,y,z}, Max = {x,y,z} },               -- whole layout, studs
    Pieces = { { "pieceId", x, y, z, yawDegrees, scale? }, ... },  -- visual instances (no collision)
    Collision = { { cx, cy, cz, sx, sy, sz, yawDegrees }, ... },   -- invisible boxes: walls, pillars, blockers
    Floors = { { cx, cy, cz, sx, sy, sz }, ... },                  -- walkable floor slabs (top at y)
    Rooms = { {
      Id = "R1", Kind = "Start" | "Combat" | "Elite" | "Choice" | "Boss" | "Corridor" | "Fork",
      Bounds = { Min = {x,y,z}, Max = {x,y,z} },             -- trigger volume (entering it starts the encounter)
      Center = {x,y,z},
      PlayerSpawns = { {x,y,z}, ... },                       -- Start / Boss / respawn points
      MobSpawns = { {x,y,z}, ... },                          -- 6-12 per combat chamber, spread out
      Gates = { "G1", "G2" },                                -- gates that seal while this room fights
      RewardSpot = {x,y,z},                                  -- where the clear reward drops
      Next = { "R2" } | { "R3", "R4" },                      -- graph: two entries = a fork
    }, ... },
    Gates = { { Id = "G1", cx, cy, cz, sx, sy, sz, yawDegrees, From = "R1", To = "R2", Piece = "gate_bars" }, ... },
    Nav = { Nodes = { {x,y,z}, ... }, Edges = { {1,2}, ... } },  -- walk graph for bots (room centres, doorways, corridor bends)
    Lights = { { x, y, z, range, r, g, b, brightness }, ... },   -- braziers, torches
    Markers = { { "Name", x, y, z, yawDegrees }, ... },          -- anything else (shrine, shop stall, fountain, boss throne)
  }
  ```
- **Camera rule (top-down ~55°):** walls on the camera side (south, +Z in Roblox) of a room or corridor must not hide the
  floor: wall pieces are split per cell so the client can fade the ones between camera and player; keep walls ≤ 12
  studs tall; corridors ≥ 3 cells (27 studs) wide where fights can spill, ≥ 2 cells elsewhere; combat chambers
  roughly 10x10 to 16x14 cells; boss hall ~18x18 cells.

### Dungeon runtime (built 2026-11-25)
- **Layout choice:** `Realms.Realms.<realm>.Layouts` (+ whatever `Dungeons/Index` lists for the realm); those present are
  picked at random, else `FallbackLayout` = `Dungeons/Test_Mini` (hand-made, `Greybox = true`).
- **Contract notes (runtime reading):** `Floors` / `Collision` / `Gates` boxes are centre + size (`cy` is the box
  centre; floor slabs normally have their top at y = 0). Collision boxes 6+ studs tall are raised to 50 studs so
  nothing leaps a wall. A gate's `From` side gets its vote plate (6 studs out); a gate closes while its `From` room is
  an uncleared fight room, while a room listing it in `Gates` fights, and while it is an unchosen fork branch's first
  gate (a gate with `From` = fork and `To` = branch target, else any gate into the target). Room `Bounds` are planar
  triggers: entering = a living member's root 2.5 studs inside. Optional layout field `Greybox = true` draws plain
  parts whatever kit is imported. Kit pieces: MeshPart or Model; pivot = ground centre (`PivotTo`); `<id>_Ink` is
  cloned automatically unless the layout lists `_Ink` pieces itself; a missing piece becomes a plain part sized from
  its id (`floor_2x2`, `wall`, `pillar`...). With no `VfxMeshes.Dungeon.<Realm>` folder the whole layout is greybox.
  Without `Nav` a graph is generated from room centres and gates.
- **Flow:** the party spawns in Start; entering a fight room seals its gates, pulls stragglers in beside the entry gate,
  and spawns waves at its MobSpawns (mobs leashed to the room's Bounds); clearing drops the reward at RewardSpot,
  heals / revives as before and reopens the gates. Rewards: every Combat room rolls Boon / Obols / Heal at run start
  (the first combat room on the path is always Boon; two Combat branches of a fork differ). Forks: stand on a branch
  gate's plate to vote (majority, `DoorVoteTimeout`); solo commits at once; walking into a branch room by any means also
  commits it. Choice rooms count as passed when the next counted room is entered.
- **Kit data (`Dungeons/Kit_<Realm>`):** clones get `PivotOffset = CFrame.new(-Offset)` then `PivotTo`; `Glow` pieces
  render Neon; wall / door (arch) kinds fade; a piece missing from the imported kit becomes a plain part of its Kit
  `Size` at `Offset`. Greybox (no `VfxMeshes.Dungeon.<Realm>`): visible Floors + Collision, kit-sized boxes for lights,
  flames and collision-less props. Rooms' `Boxes` drive room entry, the minimap and "which room am I in"; mobs are
  leashed to the room's Bounds (its walls and gates do the rest). Gates spawn their `Piece` from the kit.
  Markers: `BossThrone` = the boss's spawn; `ForkSign_<GateId>` = that branch's reward sign (RunState.Doors Position);
  `Choice` = all three of shop_stall_0 / fountain_0 / shrine_0 per choice room, one on the marker and two
  `DungeonBuilder.ChoiceSpacing` studs to its sides (moved to the nearest clear floor; each with its kit collision);
  `room.ChoiceSpots` = {[Shop|Fountain|Shrine] = Vector3}, sent as `RunState.ChoiceSpots` while in that room
  (TrialsController opens the nearest prop's card; DungeonController floats a name over each until the player picks). Lights: every layout light gets a PointLight; the server enables at most 40 (fight / choice /
  start rooms first, 4 per room), DungeonController switches the 24 nearest the local player on and the rest off.
- **Bots:** out of combat they follow the nearest player along the region's `Nav` graph (BotService `Nav.*`) and walk to
  downed allies the same way (search radius 600 in a dungeon).
- **Debug:** `TrialGoto(roomId | depth)` teleports the party (no argument lists the rooms); a fight in progress elsewhere
  is called off. `TrialSkipRoom` clears the current fight.

### Wave 3 ownership
1. **Dungeon art + layouts (Blender):** `C:\Users\lucas\OneDrive\Documents\pantheon_gdrepo\vfx\dungeon\` (new: build
   scripts, .blend, renders), `vfx/Roblox/Dungeon_*.glb`, `roblox/tools/dungeon_to_roblox.py`,
   `ReplicatedStorage/Shared/Trials/Dungeons/*` (generated).
2. **Dungeon runtime (Roblox):** new `Services/Trials/DungeonBuilder.lua` (replaces RealmBuilder's room building;
   keep RealmBuilder's public helpers working or migrate callers), `TrialService.lua` (run flow over a dungeon,
   except the mastery hook), `Shared/Trials/Realms.lua`, `BotService.lua` (nav-graph following between rooms),
   `MovementValidationService` / `ArenaQuery` region + collision hooks, new `Controllers/Trials/DungeonController.lua`
   (wall fading, gate/fork visuals, minimap), and the run HUD bits of `TrialsController.lua` that show rooms.
3. **Mastery:** new `Services/Trials/MasteryService.lua`, new `Shared/Trials/Mastery.lua`, `ProgressService.lua`,
   `BoonService.lua` (signature Aspects gated by mastery), `MainMenuController.lua` (champion picker mastery badges),
   and the mastery screens in `TrialsController.lua` (keep edits in their own functions; the runtime builder also edits
   this file, so keep diffs small and local). TrialService: report the one-line hook, don't edit.

### Mastery (built 2026-11-25)
Per-champion progression on top of the account-wide Altar: playing Trials with a champion earns that champion
**Mastery XP**; levels 1-10 unlock small sidegrades/conveniences for that champion only (the Altar keeps the raw power).
- **Data:** `Shared/Trials/Mastery.lua` (curve, XP table, reward track, tiers, tints). Saved in the `Trials_v1`
  profile as `Mastery = { [championId] = { Xp, Level, Day?, Tint? } }` (Xp is the running total; Level is re-derived
  on load; old profiles load with `{}`). Mirrored to player attributes `MasteryXp_<id>` / `MasteryTint_<id>` and in the
  `"Progress"` event's `Mastery` field.
- **XP per run:** 10 per room cleared, 15 per elite killed (max 4), 30 per boss (max 2), 40 for victory, +10% on Hard (only once runs carry
  a mob difficulty as `run.MobDifficulty`; today's `run.Difficulty` is the AI allies' skill and is ignored),
  +50 for the first run of the (UTC) day with that champion that clears 2+ rooms. Full clear ~165 XP.
- **Curve (total XP to reach level 2..10):** 150, 370, 670, 1050, 1510, 2050, 2670, 3370, 4150.
- **Rewards:** Lv2 signature Aspects can be offered (BoonService.MakeOffer gate) · Lv3 bronze badge · Lv4 +1 Aspect
  reroll per run · Lv5 Chosen Start (pick 1 of 3 Aspects at run start) · Lv6 +30 starting obols · Lv7 silver badge ·
  Lv8 effect tint (stored + replicated as player attribute `MasteryTint` during a run; VFX don't read it yet) ·
  Lv9 Chosen Start offers are Rare+ · Lv10 gold title ("<Champion> Paragon") + gold portrait frame.
- **Server:** `Services/Trials/MasteryService.lua` (started by ProgressService.Start). TrialService calls
  `MasteryService.BeginRun(player, championId, member)` at run start and
  `MasteryService.EndRun(player, championId, run, victory)` at run end / leave (once per player per run).
  Elite/boss kills are counted from `CombatService.Died` (mob attributes `Elite` / `Boss` / `RunId`).
- **Protocol:** TrialEvent `"MasteryAward"` { RunId, ChampionId, Gained, Lines = {{Label, Xp}}, FromXp, ToXp, FromLevel,
  ToLevel, Unlocks = {{Level, Name, Description}} }, `"MasteryOffer"` { OfferId, ChampionId, Choices = {{Id, Rarity}} },
  `"MasteryOfferClosed"` { OfferId, Picked }. TrialAction `("MasteryPick", offerId, index)`,
  `("MasterySetTint", championId, tintId)` (handled by MasteryService; TrialService ignores them).
- **Client:** `Controllers/Trials/MasteryUi.lua` (self-wiring): picker badges (main menu + Trials picker), the MASTERY
  button on the party champion card, the mastery panel (level, XP bar, tint, reward track), the run-end strip (bar +
  level-up banner) and the Chosen Start cards.
- **Debug:** `MasteryGrant(player?, champ?, xp)`, `MasterySetLevel(player?, champ?, level)`,
  `MasteryReset(player?, champ?)`, `MasteryState(player?)`, `MasteryOffer(player?)`.

### Studio testing: silent playtests
Set the attribute `DevMute = true` on SoundService in Edit mode before pressing Play and every sound in that session
is muted (SoundController; ignored outside Studio, so a leftover attribute never mutes the live game). Clear it after.

## Pantheon Online dungeon runs (ONLINE.md wave 2, builder E2, 2026-12-15)
A zone's dungeon gate (`Services/Online/DungeonGateService.lua`) starts a run of its realm through
`TrialService.StartOnlineRun(players, realmId, opts)`: the same dungeon, rooms, waves, boons, shops, revives and
RunState / RunEnd protocol, played with the hero (ONLINE.md "The hero"). Every difference is guarded by `run.Online`
(= `opts`); runs from the menu never set it and behave exactly as before.
- **Party:** private (not in `parties`, never broadcast as `"Party"`), no AI allies, no realm lock check. Members may
  still be InWorld while the dungeon builds; `opts.Enter(player)` takes each out of the world right before their run
  body spawns (`WorldService.LeaveWorld(player, false)`), then `ChampionId` is set to the hero's champion again.
- **Members:** the hero's champion (`opts.Champions[player]`); no Altar bonuses, Death Defiance, starting obols or
  Mastery. Player attribute `InOnlineRun = true` for the run (cleared on release): GearStatService applies gear and
  level power while it is set; LootService drops items for the run's mobs. `opts.Character(player, character)` runs
  after every spawn (LoadoutService.Apply).
- **Mobs:** `scaling(run)` = `opts.MobPower` (`Leveling.MobPower(party level)`) for damage, x the party-size health
  scaling for health, instead of the per-room scaling (wave budgets still grow with depth). Spawn opts add
  `Level = opts.Level` (attribute `MobLevel`) and `OnlineRun = true` (MobService: attribute `OnlineRun`, inherited by
  summons).
- **End:** no Ichor, clears or Mastery. `opts.Finish(run, victory, members)` returns extra RunEnd fields (merged, with
  `Online = true`): `Loot` / `Gold` / `Xp` keyed by userId string. RunState carries `Online = true`.
- **Leaving:** `closeRun` (EndDelay, `TrialEnd`) and `leaveRun` (not on disconnect) call `Online.release` instead of
  `sendToLobby`: clear `InTrial` / `TrialRunId` / `InOnlineRun`, then `opts.Exit(player, member, run)`; it returns true
  once the player is back in the world at the gate (`WorldService.ReturnToWorld`), else they go to the lobby.
- **Client:** TrialsController's results screen shows GOLD EARNED and a RETURN button (sends `LeaveRun`) for
  `RunEnd.Online`; `Controllers/Online/DungeonPrompt` draws the spoils strip under it.
- **Debug:** `DungeonEnter(player?, gateId?)` starts an Online run from the player's zone gate wherever they stand.
