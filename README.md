# Pantheon

A top-down, team-based arena brawler: players pick a champion with six abilities and fight in 1v1–3v3 rounds. Each fight is first to 3 round wins, and ranked play uses Elo. The game was first built in Roblox (as "Myth Arena"). This repo holds that whole build as reference, the source files for its effects, and the Godot project it is being ported to.

## Repository layout

```
pantheon_gdrepo/
├── pantheon/                 Godot 4.4 project: the port (see "The Godot build" below)
├── roblox/                   The Roblox build, as reference
│   ├── MythArena.rbxl        The place file (open it in Roblox Studio)
│   ├── src/                  All 77 scripts, one file each, mirroring the Studio Explorer
│   ├── maps/                 Arena / Lobby / Practice geometry as JSON (every part)
│   └── tools/                rbxl_to_rbxlx.py + extract_rbxlx.py (regenerate src/ and maps/)
└── vfx/                      Source files for the effects: Blender files, the scripts that build and
                              export them, .glb meshes and design notes, one folder per champion
```

Script files use Rojo's naming: `<Name>.server.lua` (a Roblox Script), `<Name>.client.lua` (a LocalScript) or `<Name>.lua` (a ModuleScript). A script that has child scripts becomes a folder with an `init.lua` (or `init.server.lua` / `init.client.lua`).

### Syncing scripts into Studio with Rojo

`roblox/default.project.json` maps `src/` onto the place's script folders: ReplicatedFirst, ReplicatedStorage.Shared, ServerScriptService, ServerStorage and StarterPlayerScripts. Everything else in the place (Remotes, VfxMeshes, Workspace and the maps, Lighting) is left alone and stays edited in Studio.

```
cd roblox
rokit install          # installs the Rojo version pinned in rokit.toml
rojo plugin install    # installs the Rojo plugin into Roblox Studio
rojo serve             # then open MythArena.rbxl in Studio and press Connect in the Rojo plugin
```

While connected, edits to `src/` show up in Studio live. Save the place in Studio to keep them in `MythArena.rbxl`.

To regenerate `src/` and `maps/` after changing the place in Studio:

```
pip install lz4 zstandard
python roblox/tools/rbxl_to_rbxlx.py roblox/MythArena.rbxl MythArena.rbxlx
python roblox/tools/extract_rbxlx.py MythArena.rbxlx roblox
```

(Studio's File → Download a Copy saves a binary `.rbxl`. The first script turns it into XML, and the second splits that into files.)

---

## The game

| | |
|---|---|
| Camera | Fixed-yaw, elevated (62 studs up, 34 back, FOV 40), smoothed follow. The view pans toward the cursor; **Y** locks it on the character. Screen-up is world **−Z** |
| Movement | WASD, instant start/stop (no acceleration), 17–19.5 studs/s depending on champion. No jumping. The character always faces the cursor |
| Abilities | Six slots: **LMB** (Primary), **RMB** (Secondary), **Q**, **E**, **R**, **Space**. Aim is the cursor projected onto the plane at root height. **C** cancels a wind-up (cooldown refunded) |
| Match | Lobby → champion select → ready → countdown → rounds (3 s frozen pre-round, 150 s limit; on time-out the team with the higher health fraction wins) → first to 3 → results with an Elo change and a rematch vote |
| Modes | `Config.Match.Mode` = `1v1` / `2v2` / `3v3` (currently 2v2). Team size is data only |
| Practice | A separate walled range with respawning dummies: shooters fire at you, brawlers attack ally dummies you can heal, plus a strafing dummy |
| Persistence | Ranked profiles + leaderboard (DataStore / OrderedDataStore) and keybinds. Never written from Studio |

### Champions

| Champion | Role | HP | Speed | LMB | RMB | Q | E | R | Space |
|---|---|---|---|---|---|---|---|---|---|
| Vex | Ranged Damage | 210 | 18 | Starshard | Piercing Bolt | Prism Ward | Arcane Snare | Astral Barrage | Phase Shift |
| Bront | Melee Bruiser | 265 | 17 | Cleaving Axe | Axe Throw | Bulwark | Charge | Iron Rally | Mountain Leap |
| Nyx | Mobile Skirmisher | 200 | 19.5 | Shade Strikes | Umbral Dagger | Fade | Umbral Hook | Nightfall | Shadow Shift |
| Liora | Healer | 190 | 18 | Venom Dart | Mending Flask | Purifying Flash | Petrify | Tumble | Sanctuary |
| Korrin | Melee Brawler | 240 | 18 | Ember Jab | Searing Haymaker | Kindling Guard | Cinder Chain | Eruption | Blaze Rush |
| Thessa | Ranged Mage | 200 | 18.5 | Spark Bolt | Forked Lightning | Storm Wall | Pylon Toss | Thunderhead | Static Step |
| Maren | Healer | 195 | 18 | Tide Orb | Undertow | Riptide Bubble | Whirlpool | High Tide | Surf |
| Mammon | Alchemist Brawler | 225 | 17.5 | Gilded Rend | Alchemist's Gamble | Midas Hoard | Black Tithe | Gilded Pyre | Coin Rush |
| Plutus | Crystal Warden | 235 | 17 | Covetous Staff | Crystal Barrage | Crystal Bulwark | Avarice Aura | Shatterquake | Burrow |

Each ability's description, with its exact numbers, is in `AbilityDefinitions` (`Description` field). A few definitions there aren't used by any champion yet (Blink, Maul, Seismic Cleave, Earthshatter, Combat Roll, Shadowstep, Shadow Blades, Arcane Bolt).

---

## How it's built

### Overall shape

```
            ┌───────────────────────── SERVER (authoritative) ─────────────────────────┐
 input ──►  │ AbilityService ─► AbilityHandlers ─► CombatService (damage/heal/status)  │
 requests   │      │                 │                  │                            │
            │ CooldownService   ProjectileService   CharacterStateService (statuses,   │
            │                   ForcedMovement      MoveSpeed) ──► character attributes│
            │                   LagCompensation     MatchService / Rating / Settings   │
            └──────────────┬───────────────────────────────────────────────────────────┘
                           │ CombatEvent / MatchEvent (one remote each, "kind" + data table)
                           ▼
            ┌───────────────────────── CLIENT (presentation + prediction) ─────────────┐
            │ InputController ► MovementController / AbilityController / DashController│
            │ EffectsController ► <Champion>Fx modules (all VFX)                       │
            │ HudController, HealthBarController, MatchHud, MainMenu, Lobby, Camera    │
            └──────────────────────────────────────────────────────────────────────────┘
```

The rules:

1. **The server decides every gameplay outcome** (damage, statuses, cooldowns, hits). Clients only predict their own movement, dashes and cooldown timers, and draw effects.
2. **The game is data-driven.** Champions are lists of ability ids. Abilities are data tables whose `Targeting` field picks a handler, and optional fields switch on extra behaviour. Most new abilities need new data, not new code.
3. **The server sends events, not state.** It fires one event per thing that happens, each with a kind name (`ProjectileSpawned`, `ConeStrike`, `StatusApplied`…). Clients simulate the visuals locally from that one message; projectiles, for example, are never streamed frame by frame.
4. **Shared code runs identically on both sides.** `ArenaQuery`, `Geometry` and every definition table do, so client predictions match what the server will compute.

### Entry points

- `ServerScriptService/Main.server.lua` starts these services in order: TeamService → MovementValidationService → LagCompensation → ProjectileService → AbilityService → CharacterService → TrainingService → PracticeService → RatingService → SettingsService → MatchService. Services without a `Start` (CombatService, CharacterStateService, CooldownService, ForcedMovementService, CounterService, RodService, SpawnService) load when another service first uses them.
- `StarterPlayer/StarterPlayerScripts/ClientMain.client.lua` starts MatchController first, then movement, aim, camera, dash, ability, effects, health bars, HUD, lobby, match HUD, menu, and the main menu last.
- `ReplicatedFirst/LoadingScreen.client.lua` shows the loading screen. It preloads the effect meshes and lifts once the main menu is ready.

### Shared data (`ReplicatedStorage/Shared`)

| File | What it holds |
|---|---|
| `Config` | Every tuning number: movement, camera, arena/lobby/practice sizes, movement-validation budgets, combat (hitbox 1.68, character radius 1.2, request rate limit, late-aim grace, lag-compensation constants), match flow, ranked, debug flags |
| `CombatTypes` | Slots, Targeting types, Delivery (Melee/Projectile), the status list, which statuses interrupt casts, which count as crowd control (cleansable, blocked by Invulnerable) |
| `AbilityDefinitions` | Every ability. **The header comment documents every field**; read it first |
| `ChampionDefinitions` | Champion → HP, speed, appearance colours, slot → ability id |
| `Keybinds`, `Ranks` | Rebindable actions with defaults; Elo rank tiers |
| `Util/ArenaQuery` | Collision queries against map geometry: sweeps, dash endpoints, "first combatant on a path", line-of-sight checks. Shared, so client and server agree |
| `Util/Geometry`, `Util/Signal` | Planar math helpers; a minimal event signal |

### Abilities: from key press to effect

1. **The client presses a key** (`AbilityController`). It checks locally whether the ability is usable (cooldowns, statuses, an active cast, dashing, burrowed) so input feels instant. It starts the cooldown timer, the cast bar and any dash itself. Then it sends `AbilityRequest(slot, aimPoint, pick, origin)`. `pick` is the combo step the client thinks it's on, or the option lit in a Toggle shuffle. `origin` is where the client is standing.
2. **The server validates it** (`AbilityService`). It applies a rate limit (token bucket), checks the player is alive, the champion owns the slot, the cooldown is ready (with a small latency allowance) and no status blocks the cast. It works out the combo step and turns the aim into a direction plus a target point clamped to Range. For a melee cone or a colliding dash it accepts the client's `origin` if that's plausible, since the server's copy of a moving player trails behind. It starts the cooldown and builds a **cast context**: caster, player, definition, slot, direction, aim point, target point, combo step, origin, rewind, and `Hold` (used by EndOnRecast effects).
3. **Cast time with late aim.** If `CastTime > 0`, the caster gets the Casting status, with speed scaled by `CastMoveSpeedMultiplier`. When the cast ends, the client sends `AbilityRelease(slot, aimPoint)` and the ability fires toward the cursor at that moment. Stuns interrupt the cast; `CancelCast` refunds the cooldown.
4. **The handler runs** (`AbilityHandlers`). There's one function per Targeting type: DirectionalProjectile, CursorProjectile, GroundArea, DirectionalLine, Cone, SelfArea, TargetedDash, DirectionalDash, SelfBuff, TargetedUnit, Counter, Barrier. Optional definition fields (Combo, Channel, Zone, Area strikes, Splash, Whirlpool, Burrow, Statue, Ring barrier…) add behaviour inside these.
5. **The outcome.** Every hit goes through `CombatService`, the single pipeline for damage, heals, shields and statuses. It handles teams and friendly fire, Invulnerable, counters (`CounterService`), shields, death, and on-hit effects: Statuses, FadingSnare, Poison, Petrify, ConsumeScorch, Pull, Knockback, Ignite, Crystallize, Mark stacks.
6. **The broadcast.** The server fires events such as `CastStarted`, `ProjectileSpawned`/`ProjectileEnded`, `ConeStrike`, `Damage`, `StatusApplied`, `Dash`, `DashCollided`, `ZoneCreated`, `WallRaised` and `BurrowSurfaced`. That's 73 combat event kinds in all; grep `FireAllClients` in `src/ServerScriptService` for the full list.

### Combat state

- **Health lives in character attributes**: `Health`, `MaxHealth`, `Shield`. The Humanoid's own health isn't used, so this game's code fully controls shields, immunity and death.
- **Statuses**: `CharacterStateService` keeps timed statuses and copies each one to the character as the attribute `Status_<Name>` = end time in server time. Clients read those attributes to block their own inputs and to draw labels and highlights. The current list: Casting, Dashing, Stunned, Silenced, Rooted, Invulnerable, Shrouded, Preparing, Countering, Invisible, Phased, Slowed, Snared, Poisoned, Petrified, Hasted, Planted, Scorched, Encumbered, Oiled, Burning, Gilded, Burrowed, Crystallizing.
- **Move speed**: the server derives it from the champion's base speed and every active modifier (slow, snare, haste, cast multiplier, encumber, channel, burrow, root/stun/plant = 0). It writes the result to the `MoveSpeed` attribute, and the client uses that as its speed cap.
- **Cooldowns** (`CooldownService`) are tracked in server time, per character and slot. Abilities with charges store one "all charges back at" time. The owning client gets a `Cooldown` event, and the server's value overrides the client's prediction.

### Movement and networking

- **Movement is client-simulated.** Each client runs physics for its own character (a Roblox default), so movement feels instant. `MovementValidationService` checks every 0.2 s against a speed budget (a token bucket, ×1.35 tolerance, with a grace period after slowdowns), noclip through walls, and map bounds. A failed check snaps the player back. Server-caused moves (dashes, pushes) grant extra movement budget first.
- **Dashes are predicted** (`DashController`). The client moves at once, toward the same wall-clamped endpoint the server computes with `ArenaQuery`. **Colliding dashes** (Korrin's Blaze Rush, Plutus's lunge) sweep their path every frame on both sides, so they hit enemies that walk into the lane and miss ones that step out. Bront's Carry charge picks its target when it starts.
- **Lag compensation** (`LagCompensation`) keeps one second of position history for every combatant. Melee cones and colliding dashes test targets where the attacker's client saw them, which is the attacker's round trip plus about 0.17 s of interpolation delay in the past, capped at 0.3 s. Statuses are always judged as they are now, so a dodge or i-frame that already happened still counts.
- **Knockbacks** (`ForcedMovementService`) can be handed to the attacker's client to drive (`DrivePush`), so the attacker sees them start with no delay. The server then checks where the target ended up.
- **Projectiles** (`ProjectileService`) run in one server loop. Each step sweeps the projectile against walls and barriers, and against combatant hitboxes. Clients only receive the spawn and end events and fly the visual themselves from the shared start time.

### Match flow

`MatchService` runs one match at a time on the one arena. Its phases are Lobby → Starting (countdown) → PreRound (frozen, invulnerable) → Fighting → RoundEnd → … → MatchEnd (results, rematch vote). Supporting services:
- `TeamService`: team and slot assignment.
- `SpawnService`: spawn markers.
- `CharacterService`: sets each character up for the match, practice or the lobby.
- `AppearanceService`: recolours avatars into the champion's look.
- `RatingService`: Elo and the leaderboard.
- `SettingsService`: keybinds.

In Studio, empty slots are filled with bots. Clients see `MatchEvent` (`State`, `Profile`, `Leaderboard`) and send `LobbyAction` / `SettingsAction`.

**Remotes:** AbilityRequest, AbilityRelease, CancelCast and CombatEvent (combat); LobbyAction and MatchEvent (match); SettingsAction (settings).

### Maps

`ServerStorage/Tools/ArenaBuilder` builds all three maps from `Config` (it runs in edit mode, not at runtime). Every map follows the same layout contract:
- `Floor`: walkable parts.
- `Collision`: solid geometry that blocks movement, dashes and projectiles; every query uses it.
- `Spawns`: markers with `TeamId` and `Slot` attributes.
- `Decor`: cosmetic only, never queried.

`Workspace.AbilityWalls` holds walls raised by abilities (Crystal Bulwark), which count as collision while they stand. `roblox/maps/*.parts.json` has every part (position, rotation matrix, size, colour, material, collision), so the maps can be rebuilt elsewhere.

| Map | Centre | Half-size (X × Z) | Corner cut | Parts |
|---|---|---|---|---|
| Arena | (0, 0, 0) | 70 × 50 | 16 | 321 |
| Lobby | (0, 0, −175) | 32 × 20 | 8 | 142 |
| Practice | (0, 0, 175) | 48 × 32 | 10 | 238 |

### Client presentation

- **EffectsController** receives every combat event and draws the generic effects: telegraphs, projectiles, impacts, zones, statuses. Before drawing, it passes each event to the champion-specific modules (`MammonFx`, `PlutusFx`, etc.); if one of them handles the event, the generic effect is skipped. Older champions (Vex, Korrin, Liora, Thessa, Maren, Nyx) plug in through hooks in EffectsController instead.
- **Champion Fx modules** build effects from toon meshes: banded colours, an ink-outline "hull", and Neon only for the white and core parts. On top go additive sprite particles (`GlowFx`), trails, sparkles, shockwaves, camera shake and hit-stop. Each module runs on its own effect clock and is purely cosmetic.
- **Meshes** live in `ReplicatedStorage.VfxMeshes`, imported from the `.glb` files in `vfx/`. Each `<Champion>Meshes` / `<Champion>ToonMeshes` module stores the per-mesh offsets (`O`, where each piece sits in its model) and colours. `MeshLibrary` can rebuild a missing mesh from vertex data at runtime; the Maren, Liora, Korrin, Thessa, Vex and Nyx modules embed that data.
- **UI**: `HudController` (portrait, health/shield, crowd control, cast bar, six ability slots, built from data), `HealthBarController` (bars over heads, ground rings, crowd-control labels; allies and enemies coloured differently), `HighlightController` (one highlight per model, with layered glow states), `MainMenuController` (menu, practice, settings), `LobbyController`, `MatchHudController`, `MenuController` (keybind settings), `Ui/UiKit` (shared theme), `CameraController`.

### VFX pipeline (`vfx/`)

Every champion's effects are designed and animated in Blender first, reviewed as contact sheets, then exported:
- The `<champ>_kit.py` scripts build the `.blend`.
- `export_*.py` writes the `.glb` meshes plus a Luau offsets file.
- `vfx/ToonVfxReference/style/` holds the house style and the full workflow:
  - `roblox_vfx_style_prompt.md`
  - `toon_vfx_workflow.md`
  - `roblox_export_method.md`
- `MammonToon/README.md` and `PlutusToon/README.md` describe each ability's effect beat by beat, with reference renders in `sheets/`.

The house style is **volumetric cel-shaded toon** (anime staging):
- Solid 3D shapes with hard colour bands and ink outlines, never flat planes.
- Anticipation → flash → payoff → aftermath.
- A dense layer of particles, glow, trails and shockwaves on top.
- Nothing pops out of existence; every piece fades or shrinks away.

**Ability meshes (`.glb`):**

| File | Champion / meshes | In-game prefix |
|---|---|---|
| `vfx/VfxMeshes.glb` | Combined: Nyx dagger, Vex, Liora (+ older Korrin/Thessa/Maren pieces) | `NyxFx_`, `VexFx_`, `LioraFx_`… |
| `vfx/KorrinMeshes.glb`, `vfx/ThessaMeshes.glb` | Korrin, Thessa | `KorrinFx_`, `ThessaFx_` |
| `vfx/MarenMeshes.glb`, `MarenMeshesPatch.glb`, `MarenUpdatedMeshes.glb` | Maren (the first import, then a patch and an update) | `MarenFx_` |
| `vfx/MarenWaveMeshes.glb` | Maren's Undertow wave | `MarenFx_BoldWave…` |
| `vfx/MammonToonMeshes.glb` | Mammon | `MamFx_` |
| `vfx/PlutusToonMeshes.glb` | Plutus | `PlcFx_` |
| `vfx/Nyx/meshes/NyxToonVFX.glb` | Early Nyx toon pieces | |
| `vfx/ToonVfxReference/*/` | Style examples (Prism Slash, Mammon) | |

Bront has no custom meshes; his effects are the generic sprite effects.

**Mesh orientation caveat:** these `.glb` files were made for Roblox's Import 3D, which turns models 180° about Y (x and z negated). Depending on when they were made, the files are inconsistent:
- **Pre-rotated:** the later exports carry a compensating half-turn. These are `export_vfx_meshes.py` after the fix (e.g. `MarenMeshesPatch.glb`) and the Plutus exporter. Check the Mammon and other Maren exporters' axis code before trusting them.
- **Not compensated:** the earlier files (VfxMeshes, Nyx, Vex, Liora, Korrin, Thessa) were imported half-turned, so pieces with a front face backward in Roblox.
- **Mirrored:** the first `MarenMeshes.glb` negated only z, so it is mirrored left to right. `MarenFx` has a `MIRRORED_IMPORT` table that works around it.

For Godot, the clean source is the Luau mesh tables (`vfx/*/<Champ>Meshes.lua`, plus `roblox/src/.../MarenMeshes/Part1-5`). They're in plain Roblox axes (x right, y up, −Z forward, studs, centred, with `O` offsets). `vfx/export_vfx_meshes.py` (run in Blender) turns them into `.glb`; set its axis conversion for Godot (−Z forward is already Godot's convention). For Mammon and Plutus, re-export from the `.blend` with the half-turn removed.

**Textures (PNG):**
- `Nyx/poe/`: the glow sprites used by `GlowFx` (wisp, spark, flare, smoke, shockwave). Rendered white with alpha, then tinted per effect.
- `Nyx/textures/`, `Nyx/banded/`: further sprite and banded-ramp textures.
- `Nyx/nightfall/` with `fog_frames/`: the Nightfall fog flipbook.
- `Nyx/dagger3d/puff_frames/`: the dagger's smoke puff.
- `Maren/textures/`: water and caustic textures.
- `PrismSlashRoblox/`: beam and flipbook textures.

In the Roblox game these are uploaded assets referenced by `rbxassetid://` ids in the Fx modules. Those ids are Roblox-only, so in Godot load the PNGs directly.

Not in the repo: about 1.9 GB of smoke-simulation caches (`.vdb`), render frames and preview videos. They are build outputs, and the scripts in `vfx/` can regenerate them.

---

## The Godot build (`pantheon/`)

Open `pantheon/project.godot` in Godot 4.4 and press Play. The main menu is the Roblox one (MATCHMAKING is marked SOON):
- **VS AI**: pick a champion and a difficulty (Easy / Normal / Hard), then play a 3v3 on the Arena offline: you and two AI teammates against three AI bots, each team one Melee, one Ranged and one Healer. Rounds last until a team is eliminated; first to 3 wins, then the results screen (PLAY AGAIN or MAIN MENU).
- **PRACTICE**: pick a champion, then play offline. This one process is both the server and the only player. The bar at the top swaps champion or leaves.
- **SETTINGS**: rebind every key (saved to `user://settings.cfg`).
- **LAN strip** (bottom right, port-only): **HOST** is practice others can join over ENet on port 24680; **JOIN** connects to a host by address.

**Controls (defaults):** WASD moves, the mouse aims, LMB RMB Q E R SPACE are the abilities, C cancels a cast, Y locks the camera, M (or Esc) opens Settings.

### Status

**Phase 1 is done:** the full combat core, playable in practice with all 9 champions.

- **Ported:**
  - All 62 ability definitions and 10 champion definitions (`data/*.json`, generated by `roblox/tools/defs_to_json.py`).
  - The three maps, rebuilt from `data/maps/*.parts.json`.
  - Every server service: request validation, cooldowns and charges, cast times with late aim, combos, toggles, recasts, EndOnRecast holds, statuses and move speed, the damage/heal/shield pipeline, petrify, damage over time, cleanse, marks, counters, projectiles (with pierce, fork, hook, reflect and rods), every targeting handler and its options, forced movement, lag compensation, movement validation, and the training dummies.
  - The client side: movement, the camera, aim, cooldown/cast/combo prediction, dash prediction with the per-frame sweep, generic effects for every event, health bars, HUD, main menu.
- **Networking:** the same model as Roblox. The server decides every outcome, clients simulate and report their own body, and others are drawn interpolated from 20 Hz snapshots. Practice runs offline in one process through the same code paths.
- **VFX:**
  - **What's ported:** every champion's effects (the Roblox `*Fx` modules), the effects router (EffectsController) and the generic GlowFx/ToonFx.
  - **How:** line for line, onto a layer that copies the Roblox primitives they were written for, in `scripts/client/fx/`. `PORTING.md` there has the conventions. The meshes come from `data/vfx/*.json` and the sprites from `assets/fx/`, both made by `roblox/tools/vfx_assets_to_godot.py`.
  - **Testing:** `tests/fx_bench.tscn` plays any champion's kit at a dummy and saves screenshots. `tests/fx/<champion>_bench.tscn` calls one module directly.
- **Not done yet:**
  - Character models and animation: bodies are blocky stand-ins.
  - Ranked match flow (lobby, matchmaking, rematch votes), ratings and leaderboard, sound.
  - From the later Roblox build: the centre orb and the closing storm (and the bots' play around them). VS AI rounds have a 300 s safety limit instead (`Config.BOTS.RoundSafetyLimit`). Wounds (MaxHealth loss past `Config.COMBAT.WoundGrace`) are ported, for VS AI fighters only.
- **AI bots** (`bot_service.gd`, the Roblox BotService): per-champion playbooks, lane steering, focus fire, dodging what BotIntel marks, perception `Reaction` seconds late. They press slots through `AbilityService.bot_request`, the same validation as players, so every cast fires the same events (and VFX). `match_service.gd` runs the VS AI rounds.

### Layout

- **`scripts/shared/`**: shared by client and server.
  - `config.gd` (autoload `Config`): every tuning number, in studs.
  - `defs.gd` (autoload `Defs`): loads the definitions.
  - `combat_types.gd`, `geo.gd`, `arena_query.gd`: enums, planar maths, collision queries.
  - `sched.gd`: delays, repeats and per-frame loops, standing in for `task.delay` and Heartbeat.
- **`scripts/net/net.gd`** (autoload `Net`): the event channel, attributes, spawns, snapshots, owner commands, requests and the server clock.
- **`scripts/world/`**: `world.gd` (maps, lighting, the combatant registry), `map_builder.gd`, `combatant.gd` (a body with its replicated attributes).
- **`scripts/server/`**: one file per Roblox service (including `bot_service.gd`, `bot_intel.gd` and a VS AI `match_service.gd`), plus `server.gd` (sessions, spawning, snapshots).
- **`scripts/client/`**: `client.gd` (input and own-body movement), `ability_ctl.gd`, `dash_ctl.gd`, `camera_ctl.gd`, `effects.gd`, `health_bars.gd`, `hud.gd`, `main_menu.gd` (menu, picker with the VS AI difficulty, practice bar), `match_hud.gd` (score bar, banners, results), `settings_menu.gd`, `keybinds.gd` (rebindable input), `ui_kit.gd` (theme; Montserrat in `assets/ui/fonts`).
- **`tests/`**:
  - `server_test.tscn`: 12 server checks, run headless.
  - `bot_test.tscn`: all-AI 3v3 rounds, headless; casts and rejections per bot, round length, winner, stuck time (`-- --runs=seed:Difficulty:A1,A2,A3:B1,B2,B3;...`).
  - `vsai_shots.tscn`: windowed; plays a VS AI match from the player's view and saves screenshots (`-- --out=<dir> --champion=<id> --difficulty=<d>`).
  - `net_client_test.tscn`: a joined client against a `--host` process.
  - `compile_all.tscn`: compiles every script.
  - `ui_shots.tscn`: windowed; screenshots of the menu, picker, settings and practice HUD (`-- --out=<dir>`).

**Running the tests:**

```
Godot_console --headless --path pantheon res://tests/compile_all.tscn
Godot_console --headless --path pantheon res://tests/server_test.tscn
Godot_console --headless --path pantheon -- --host=Thessa      (then, in another console:)
Godot_console --headless --path pantheon res://tests/net_client_test.tscn
```

`main.gd` also takes `--practice=<Champion>`, `--vsai=<Champion>` (with `--difficulty=<d>`), `--aim=x,z`, `--cast=<Slot>` and `--screenshot=<path>`, for automated visual checks.

### Differences from the Roblox build

- **No vertical movement:** bodies stay on the floor plane. There's no jumping or falling, and Airborne rises are drawn only.
- **Knockbacks:** the victim's own simulator drives them (the server for a dummy, the player's client for a player). The Roblox build handed the push to the attacker's client instead.
- **Interpolation delay:** joined clients draw others 0.1 s late, not Roblox's 0.17 s, and lag compensation uses that.

## Porting to Godot: Roblox concepts and their equivalents

| Roblox | In this game | Godot 4 equivalent |
|---|---|---|
| ModuleScript services/controllers | `Services/*`, `Controllers/*` | Autoload singletons (server and client sets), or nodes under a `Game` root |
| RemoteEvent with `kind` + table | CombatEvent, MatchEvent, etc. | `@rpc` functions on a network node (`MultiplayerAPI`, ENet), or one `rpc("event", kind, data)` dispatcher |
| Character attributes (`Health`, `Status_*`, `MoveSpeed`) | Replicated state the client reads | `MultiplayerSynchronizer` properties, or state-diff RPCs |
| Client network ownership of characters | Client-simulated movement + server validation | Client-authoritative `CharacterBody3D` input → server checks, or server-authoritative with client prediction |
| `workspace:GetServerTimeNow()` | Status end times, cooldowns, projectile start times | A synchronised clock (send server time and estimate the offset with ping) |
| `workspace:Spherecast/Raycast` + `Collision` folders | `ArenaQuery` | `PhysicsDirectSpaceState3D.intersect_shape/cast_motion` with a collision layer for map geometry |
| Collision groups ("Burrowed" vs "AbilityWall") | Burrow passing under walls | Collision layers/masks |
| `Humanoid:Move`, `LinearVelocity` | Movement and dashes | `CharacterBody3D.velocity` + `move_and_slide()` |
| Highlight, Neon parts, ParticleEmitter, Trail, Beam | VFX | Next-pass outline material / inverted-hull, unshaded emissive `StandardMaterial3D`, `GPUParticles3D`, ribbon trails, `MeshInstance3D` |
| ScreenGui built in code | HUD / menus | `Control` scenes (or built in code the same way) |
| DataStore / OrderedDataStore | Ratings, leaderboard, settings | Your own backend (or a service like Nakama, PlayFab or Supabase) |
| One Roblox server per match | MatchService assumes one arena per server | A dedicated headless server per match + a matchmaker |
| Studio units: studs | All numbers in Config | 1 stud ≈ 0.28 m. Keep studs as the game unit, or scale everything once |

Suggested order:
1. Config, definitions and ArenaQuery as GDScript data and helpers.
2. One map and movement.
3. One champion's server pipeline (request → validate → handler → CombatService → events) with a dummy.
4. Networking with prediction and lag compensation.
5. HUD.
6. The remaining targeting types and champions.
7. VFX.
8. Match flow, menus, ratings.
