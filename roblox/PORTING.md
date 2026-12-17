# Porting Pantheon from Godot back to Roblox

As of 2026-11-24 the game ships on Roblox. The Godot project (`pantheon/`) stays as the backup and is the
**source of truth for behaviour**: everything it does that `roblox/src` doesn't must be ported to Luau.
The Godot code was itself a line-for-line port of the Roblox code, so the two share structure, names and
data. Porting back is mostly translation.

## Ground rules

- Edit only `roblox/src` (and `roblox/tools`). **Never modify anything under `pantheon/`.**
- `rojo serve` is running: every save under `roblox/src` syncs into the open Studio place live. Only the
  coordinating session uses the Roblox Studio MCP tools (playtests, console). Sub-tasks must not call
  them.
- File naming (Rojo): `X.server.lua` = Script, `X.client.lua` = LocalScript, `X.lua` = ModuleScript, a
  folder with `init.lua` = a module with children.
- Definitions (`Shared/AbilityDefinitions.lua`, `Shared/ChampionDefinitions.lua`) are **generated** from
  `pantheon/data/*.json` by `python -X utf8 roblox/tools/json_to_defs.py pantheon/data roblox/src`. Don't
  hand-edit their data tables; if a definition needs to change, that's a Godot data change first.
- Keep the Luau style of the existing files: `--!strict` only where the file already has it, tabs,
  PascalCase module functions, comments that explain why.

## Name mapping

| Godot | Roblox |
|---|---|
| `server.combat` / `CombatService` | `ServerScriptService.Services.CombatService` |
| `server.state` / `StateService` | `Services.CharacterStateService` |
| `server.cooldowns`, `counters`, `forced`, `lag`, `projectiles`, `rods`, `validation`, `abilities`, `training` | `CooldownService`, `CounterService`, `ForcedMovementService`, `LagCompensation`, `ProjectileService`, `RodService`, `MovementValidationService`, `AbilityService`, `TrainingService` |
| `server.ostra` etc. (champion services) | `Services/Champions/<Champ>Service.lua` |
| `server.bots`, `bot_intel`, `arena_events`, `matches` | `Services/BotService`, `BotIntel`, `ArenaEventService`, `MatchService` |
| `scripts/shared/<champ>_logic.gd` | `Shared/Champions/<Champ>Logic.lua` |
| `scripts/shared/arena_storm.gd` | `Shared/Storm.lua` |
| `scripts/client/fx/champions/<champ>_fx.gd` | `StarterPlayerScripts/Controllers/Champions/<Champ>Fx.lua` |
| `scripts/client/effects.gd` | `Controllers/EffectsController.lua` |
| `Config.ARENA.FloorY`, `Config.COMBAT.X` | `Config.Arena.FloorY`, `Config.Combat.X` (Config tables are PascalCase in Luau) |
| `Combatant` (node with `cid`, `get_attr`, `set_attr`) | the character `Model`; attributes via `model:GetAttribute` / `SetAttribute`; `CombatService.Get(model)` returns the registry record |
| `Net.fire_all("CombatEvent", kind, data)` | `Remotes.CombatEvent:FireAllClients(kind, data)` (see how existing services fire events) |
| events naming combatants by `cid` | events carry the `Model` itself (as the existing Luau events do) |
| `server.sched.delay(t, fn)` / `repeat` / per-frame loops | `task.delay`, `task.spawn` loops, `RunService.Heartbeat` |
| `Net.server_time()` | `workspace:GetServerTimeNow()` |
| `Vector3` on the floor plane | same; Roblox is Y-up, −Z is screen-up, units are studs in both builds |

Method names: Godot `snake_case` → Luau `PascalCase` with the same meaning
(`apply_damage` → `ApplyDamage`, `damage_filters` → `DamageFilters`). Where the Luau function already exists
with a different signature (e.g. `CombatService.ApplyDamage(request)` takes a request table), keep the Luau
signature and adapt the call.

## Extension points (contract between the engine and the champions)

- **Champion server modules** live in `Services/Champions/`. Each returns a table; if it has `Start()`,
  `Main.server.lua` calls it after the core services have started. Engine code reaches them lazily:
  `require(script.Parent.Champions.OstraService)`, calling the Godot method names in PascalCase
  (`server.ostra.throw_bloom(context)` → `OstraService.ThrowBloom(context)`). The cast context is the
  existing Luau context table (Caster, Player, Definition, Slot, Direction, AimPoint, TargetPoint, …).
- **CombatService hooks** (ported from Godot): `CombatService.DamageFilters`, `LethalGuards`,
  `DiedListeners`, `DamagedListeners`, `StatListeners` are plain arrays of functions with the Godot
  semantics; champion modules `table.insert` into them from `Start()`.
- **Champion client FX** live in `Controllers/Champions/<Champ>Fx.lua`. Each returns a table with
  `Handle(kind: string, data: table): boolean` (true = handled, so the generic effect is skipped) and
  optionally `Start()`. `EffectsController` loads every module in that folder at start-up and offers
  each combat event to them before drawing the generic effect, as `effects.gd` does.
- **VFX on Roblox**: the Godot kits for the newer champions play animated `.glb` exports, which Roblox
  can't load directly. Rebuild each beat from Roblox primitives in the house style (see README "VFX
  pipeline"): Neon/SmoothPlastic parts and tweens, `GlowFx` sprite particles, `ToonFx` helpers, Beams,
  Trails, highlights. Match the timing, colours, shapes and readability of the Godot version; exact
  geometry isn't needed. Asset uploads are the owner's job; don't reference asset ids that don't exist.

## Engine interfaces (as ported, wave 1)

### Server calls into champion services
Engine code lazily requires `Services/Champions/<X>Service` and calls these. Return values are as Godot
expects; unlisted ones return nothing. `ctx` is the Luau cast context (now also carries `OnBeat` for Lyra
and `Bounced`).
- **OstraService**: `Beam(ctx)` (the Beam targeting handler), `ThrowBloom(ctx)`, `Link(ctx)`, `Sunrise(ctx)`, `Sunstep(ctx, origin, destination, duration)`
- **AriadneService**: `Plant(ctx)`, `Snap(ctx)`, `Labyrinth(ctx)`, `ReelHooked(ctx, target)`, `Swing(ctx, origin) -> Vector3` (dash destination)
- **OrenService**: `AddStroke(caster, target)`, `Riposte(counterer, attacker, definition, reaction.Riposte)` (from CounterService), `Lunge(ctx, origin, destination, duration)`, `Pool(ctx, origin)`, `Seal(ctx)`, `Final(ctx)`
- **KhepriService**: `Sinkhole(ctx)`, `Shell(ctx)`, `Roll(ctx)`, `Sandwall(ctx)`
- **SkadiService**: `Javelin(ctx)`, `Shard(ctx)`, `Sentinel(ctx)`, `Blizzard(ctx)`, `AddChill(source, target, n) -> number`, `Avalanche(ctx, origin, destination, duration)`, `Glide(ctx, onIce)`, `BeginCharge(player, model, slot) -> boolean` (from the ChargeStart remote)
- **LyraService**: `NoteShot(ctx)`, `Discord(ctx)`, `Chorus(ctx)`, `Crescendo(ctx)`, `Finale(ctx)`, `Waltz(ctx, origin) -> boolean` (true = handled, plain dash skipped), `Judge(model, player?, bot, definition) -> boolean`
- **TamamoService**: `Wisp(ctx)`, `CharmShot(ctx)`, `Lanterns(ctx)`, `MirrorFox(ctx)`, `Gates(ctx)`, `SwapStep(ctx, origin) -> boolean` (true = handled), `CanPay(model, def) -> boolean`, `Spend(model, def)`, `Refund(model, def)`

### Shared logic modules expected (`ReplicatedStorage/Shared/Champions/<X>Logic.lua`)
Used by both the server engine and the client controllers:
- `TamamoLogic.MaxTails() -> number`, `TamamoLogic.SteerStep(direction, position, steer, dt) -> Vector3` (sets `steer.Done`), `TamamoLogic.LiveClone(model) -> Model?`, plus whatever `can_pay` logic the client inlines
- `SkadiLogic.DashDefinition(definition, caster, origin) -> definition` (may return a copy with `OnIce = true`), `SkadiLogic.GroundVelocity(model, wanted, dt) -> Vector3` (client; keeps its own slide state per model)
- `LyraLogic.WaltzPartner(caster, origin, aimPoint, def) -> Model?`
- `AriadneLogic.Swing(model, def, origin, dir, aimPoint) -> { Destination: Vector3, ... }`

### Engine APIs for champion code
- **CombatService**: `ApplyDamage(request)`, `Heal(source, target, amount)`, `AddShield(model, amount, duration, source?) -> {Source, Amount}?`, `ApplyStatus`, `Cleanse`, `Kill`, `RestoreMaxHealth(model, amount)`, `RecordProtection(source, amount, target?)`, `RecordDisable(source, target, seconds, fresh?)`, `Register(model, {TeamId, ChampionId, MaxHealth, Player?, Wounds?})`, hook arrays `DamageFilters`, `LethalGuards`, `DiedListeners`, `DamagedListeners`, `StatListeners`, frozen set `Disables`
- **AbilityHandlers** helpers: `Hit(ctx, target, amount?, delivery?, info?) -> countered`, `StrikeCone(ctx, origin, dir, cone) -> {Model}`, `FireProjectile(ctx, dir, origin?, ignore?, style?, rangeOverride?)`, `AllyShieldTarget(caster, aimPoint, range)`, `BounceTarget(caster, from, exclude, range)`, `SweepDamage(def, travelled)`, `ClearMarks(target)`
- **CharacterStateService**: `BeginSlow(model, duration, multiplier, fade?)`, `SlowMultiplier(model)`, `SetGroundMultiplier(model, m)`, `BeginHaste(model, duration, multiplier, fade?)`, plus the existing status API
- **ProjectileService**: `GetProjectile(id)`, `GetActive()`, `WallStops`; params `AllyHitScale`, `Steer` (spawn event carries `Steer {Point, Rate, Stop}`); own-team `Decoy` models are passed through
- **ForcedMovementService**: `Push(target, dir, dist, dur, driver?, source?)`, `Stop(target)`
- **SummonService**: `Spawn({Name, TeamId, ChampionId, Position, Facing?, MaxHealth?, Wounds?, MoveSpeed?, Height?, Figure?}) -> Model`, `Despawn(model)`. The caller sets `Summon`, `SummonOwner`, `Decoy` or `Objective` attributes.
- **AbilityService** (bots): `BotRequest`, `BotRelease`, `BotReady`, `BotHolding`, `ForgetBot`; outcome `{Ok, Reason, Fired}`. Non-player dashes are driven by the server.
- **BotIntel** (called if present): `Mark(caster, position, radius, duration)`, `MarkLane(caster, radius, range, duration)`
- **CombatEvent kinds added**: `AbilityFired {Caster, AbilityId, ComboStep, Direction, TargetPoint}`, `Empowered`, `EmpowerUsed`, `Berserk`, `PracticeStats`. Champion services fire their own kinds (e.g. Skadi fires `ChargeStarted {Caster, AbilityId, ChargeTime, Primed}` / `ChargeEnded {Caster, Reason}`; Khepri sets/clears `RollSpeed`/`RollTurn` attributes during Rolling Sun).
- Attributes on combatants: `Health`, `MaxHealth`, `BaseMaxHealth`, `Shield`, `Status_<Name>` (end time), `MoveSpeed`, `Tails` (Tamamo), `TempoStart` (Lyra), `Objective`, `Decoy`, `Summon`, `SummonOwner`.

### Client
- Champion FX module: `Controllers/Champions/<X>Fx.lua` returns `{ Handle(kind, data) -> boolean, Start()? }`. It gets the raw `CombatEvent` (combatants are Models). Order per event: CastIndicators (never claims) → Bront, Skadi, Lyra, Tamamo, Khepri → Mammon, Plutus → other folder modules by name → generic. Errors are pcall'd and warned.
- Helpers: `EffectsController` (`require(script.Parent.Parent.EffectsController)`): `SeesCastPreview(caster)`, `ChargeLane(caster, def, from, to, duration)`, `FloatingText(model, text, color, scale)`, `Flash(model, color)`, `AbilityColor(id)`, `FlatFacing(root)`, `GetFolder()`. Also `ToonFx` (Part, Puff(s), Sparks, Core, Starburst, NewRing/PlaceRing, Shockwave, Slash, Rocks), `GlowFx` (Impact, Nova, Slash, Streak, Poof, NewShell…), `HighlightController.SetGlow/Flash`, `CastIndicators.Covers(id)`. `Champions/BrontFx.lua` is a worked example (frame-job loop + camera shake).
- A module's cast table may include `Preview = {parts}` (hidden from enemies; kept when a cast indicator covers the ability).

## Status

Track progress here as pieces land.

- [x] Rojo sync set up; Studio overwritten from the repo (old Studio state = place version 141)
- [x] Definitions regenerated from Godot data (104 abilities, 20 champions)
- [x] Server engine (shared services, CombatTypes, Config, hooks, SummonService, bot API)
- [x] Client engine (ability/dash/camera/HUD/health bars, effects router, cast indicators, BrontFx)
- [x] Champions: Ostra, Ariadne, Oren, Khepri, Skadi (+owl), Lyra, Tamamo (+clone); Bront's FX kit
- [x] Systems: VS AI bots, VS AI + Spectate AI modes, arena events + centre orb, storm, wounds, stats/scoreboard
- [x] Verified in Studio (2026-11-24): every module loads; all-AI and mixed VS AI matches run through the orb and
  storm with no server or client errors

### Still open
- Hand-play every new champion and tune what feels off: VFX placement (hand/chest heights were guessed), Khepri's roll
  and Sinkhole drag on real players (network ownership), Tamamo's charm walk, Lyra/Tamamo swap teleports vs
  MovementValidation, Skadi's ice sliding.
- `ServerStorage/Tools/ArenaBuilder.lua` still builds the centre Monolith; ArenaEventService stashes it at runtime and
  lays the orb dais. Update the builder to build the dais.
- Not ported: Godot's full key rebinding (settings_menu/keybinds), the redesigned champion picker (lane rows + detail
  panel), toon character models + body_anim / arm poses (Roblox uses recoloured avatars), stats for ranked matches.
- Tamamo's Mirror Fox is a SummonService figure; if player avatars look different from it, enemies can tell it apart.
- The storm floor is a SurfaceGui ring with a very wide stroke; check it renders well on all devices.
- Champion select for real ranked play hasn't been re-tested with the 7 new champions (VS AI picker has).
