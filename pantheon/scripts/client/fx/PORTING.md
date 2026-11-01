# Porting the Roblox VFX modules to Godot

The Roblox effect modules (`roblox/src/StarterPlayer/StarterPlayerScripts/Controllers/*Fx.module.lua`, `EffectsController`, `GlowFx`, `ToonFx`) are ported **line for line** onto a small layer that stands in for the Roblox primitives they use. This keeps the approved looks. Read `fx_lib.gd`, `fx_world.gd`, `fx_part.gd`, `fx_emitter.gd`, `fx_trail.gd`, `fx_beam.gd` and `fx_light.gd` first; their headers list every mapping. `champions/vex_fx.gd` is the finished reference port of `VexFx.module.lua`. Follow its style.

## Where things go

| Roblox module | Godot file | class_name |
|---|---|---|
| VexFx (+VexMeshes) | `champions/vex_fx.gd` | `VexFx` (done) |
| LioraFx (+LioraMeshes) | `champions/liora_fx.gd` | `LioraFx` |
| KorrinFx (+KorrinMeshes) | `champions/korrin_fx.gd` | `KorrinFx` |
| ThessaFx (+ThessaMeshes) | `champions/thessa_fx.gd` | `ThessaFx` |
| MarenFx (+MarenMeshes, MarenWaveMeshes) | `champions/maren_fx.gd` | `MarenFx` |
| NyxDaggerFx (+NyxDaggerMeshes) | `champions/nyx_dagger_fx.gd` | `NyxDaggerFx` |
| NightfallFx | `champions/nightfall_fx.gd` | `NightfallFx` |
| MammonFx (+MammonToonMeshes) | `champions/mammon_fx.gd` | `MammonFx` |
| PlutusFx (+PlutusToonMeshes) | `champions/plutus_fx.gd` | `PlutusFx` |
| EffectsController, GlowFx, ToonFx | `../effects.gd` (router + generic), `glow_fx.gd` (`GlowFx`), `toon_fx.gd` (`ToonFx`) | |

Every module `extends RefCounted` and has:
- `var fx: FxWorld`;
- `var ready := false`;
- `func init(world: FxWorld) -> void`, which sets `fx`, loads its meshes with `FxLib.load_library` and sets `ready`.

The router (`effects.gd`) creates one instance of each module, calls `init(fx)`, and calls the module's functions where `EffectsController` called the Luau ones.

**Offsets and colours modules:** `VexMeshes`, `MammonToonMeshes`, `PlutusToonMeshes` and `MarenWaveMeshes` hold the `O` offsets and `Colors`. Port them as `const` dictionaries inside the champion's file; the mesh geometry itself is already in `data/vfx/<Prefix>.json`.

## The public API

The rules, so the router and the modules agree without talking to each other:

- **Function names:** each public Luau function becomes the same name in snake_case, for example `Spawn` → `spawn`, `NewCast` → `new_cast`, `BarrageStrike` → `barrage_strike`, `Handle` → `handle`, `SetMarks` → `set_marks`.
- **Parameters:** same order and meaning, with these type mappings:
  - `BasePart` root and `Model` character → `Combatant`. Position is `c.global_position`, the root height Config.ROOT_HEIGHT above the floor. The CFrame is `c.global_transform`, facing `c.facing()`, visual body `c.body`.
  - `CFrame` → `Transform3D`; `Vector3`, `Color3` → `Vector3`, `Color`.
  - `NumberRange` → `Vector2` (`FxLib.nr`).
  - `{ BasePart }` lists of roots → `Array` of `Combatant`.
  - Handle and Cast objects → `Dictionary` with the same keys. A cast is `{"Parts": [...], "Update": Callable}`; the router frees `Parts` when the cast ends.
  - `Cast.Update(progress, root, facing)` → `Update.call(progress, root_position: Vector3, facing: Vector3)`. The router passes the caster's position, not the Combatant. A module that needs the body gets it from `fx.client.world`.
- **`Handle(kind, data)` modules (Mammon, Plutus):** `func handle(kind: String, data: Dictionary) -> bool` gets the server event data exactly as the Godot server sends it. Combatants arrive as cids: use `fx.combatant(data.Caster)`, which returns null when not found. Return true to suppress the generic effect, as in Luau.
- **`Ready`** → `ready`; **`Init(folder)`** → `init(world)`.

## Event data in Godot

The Godot server sends the same kinds and fields as Roblox (see `scripts/server/*.gd`, grep `Net.event`). There are four differences:
- Combatants are cids (int, 0 for none), and lists of them are int arrays (`Hits`, `Targets`, `Healed`).
- Vectors are Vector3.
- Times are `Net.now()` server time.
- `data.Cone` is a Dictionary.

## Luau → GDScript gotchas (each has bitten already)

- **Typed inference:** `var x := dict.Key` and `var x := something * dict.Key` fail when the value is a Variant. Write `var x: float = ...`.
- **Multi-line lambdas:** they can't be followed by more arguments or sit inside a dict/array literal. Assign them to a variable first. `fx.later(t, func(): ...)` is fine because the lambda is the last argument.
- **Lambda captures:** lambdas capture locals **by value**. Mutable state shared between frames goes in a Dictionary (`var run := {"T": 0.0}`) or a member variable.
- **Connections:** `RunService.RenderStepped:Connect(fn)` → `var conn := fx.on_frame(func(_dt): pass)` then `conn.fn = func(dt): ...`, so the body can call `conn.stop()`. `stop()` is the Disconnect; `disconnect` is taken by Godot's Object.
- **Indexing and loops:** 1-based to 0-based (`for i = 1, n` → `for i in range(n)`, so `i` shifts by one; recheck any `i % 2`, `(i - 1) / n` arithmetic). `#t` → `.size()`. `table.insert(t, v)` → `t.append(v)`. `nil` → `null`. `math.huge` → `INF`.
- **Randomness:** `math.random()` → `randf()`; `math.random(a, b)` → `randi_range(a, b)`.
- **Vectors:** `v.Unit` → `.normalized()`, `v.Magnitude` → `.length()`, `a:Dot(b)` → `a.dot(b)`, `a:Cross(b)` → `a.cross(b)`, `a:Lerp(b, t)` → `a.lerp(b, t)`.
- **CFrame maths:** `Vector3.new(x, 0, z).Unit` with a fallback → `FxLib.flat_unit(v)`. `CFrame.lookAt`, `CFrame.Angles`, `CFrame.new(x, y, z)`, `CFrame.fromMatrix`, `fromAxisAngle` → `FxLib.look_at`, `FxLib.angles`, `FxLib.cfxyz`, `FxLib.from_matrix`, `FxLib.axis_angle`. CFrame `*` → Transform3D `*`. `cf.Position` → `.origin`. `cf.LookVector` → `FxLib.look(cf)`. `cf:Lerp` → `.interpolate_with`. `cf:Inverse()` → `.affine_inverse()`.
- **Tweens:** `TweenService:Create(p, TweenInfo.new(t, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {Size = s})` → `fx.tween(p, t, {"size": s}, "Back", "Out")`. Goal names are lower-case property names: `size`, `cframe`, `pos`, `color`, `transparency`, `local_transparency_modifier`, `brightness`, `range`, `width0`, `width1`. A bare `TweenInfo.new(t)` is Quad Out.
- **Debris and delays:** `Debris:AddItem(x, t)` → `fx.debris(x, t)`. `task.delay(t, fn, ...)` → `fx.later(t, fn)` (bind arguments into the lambda). `task.wait` loops → `fx.on_frame` or `fx.later` chains.
- **Emitter properties:** keep their Roblox names in the props dictionary, with `Enum.X.Y` → `"Y"` (`Orientation = Enum.ParticleOrientation.VelocityParallel` → `"Orientation": "VelocityParallel"`). `ColorSequence.new(a, b)` → `FxLib.cseq(a, b)`. `NumberSequence.new({...keypoints})` → `FxLib.seq(t0, v0, t1, v1, ...)`, or `FxLib.seq_points([[t, v], ...])` for more than five keypoints. `e:Emit(n)` → `e.emit(n)`. `e.Enabled = false` → `e.enabled = false`.
- **Parts:**
  - Part properties: `part.Material = Enum.Material.Neon` → `part.material = "Neon"`. `part.Size`, `CFrame`, `Color`, `Transparency` → `size`, `cframe`, `color`, `transparency`. `part.Position` → `pos`. `LocalTransparencyModifier` → `local_transparency_modifier`.
  - Lookup and cleanup: `templates[name].Size` → `FxLib.template(PREFIX, name).Size`. `part.Name:sub(7)` → `part.mesh_name`. `part:Destroy()` → `part.queue_free()`.
- **Characters and bodies:**
  - Highlight glows (`HighlightController.SetGlow/SetCounter/Flash/SetShrouded`) → `fx.set_glow/set_counter/flash/set_shrouded`.
  - Hiding a body (every BasePart's LocalTransparencyModifier) → `fx.set_body_hidden(c, amount)`.
  - Cloning a character for an afterimage → `fx.afterimage(c, color, life, transparency)`.
  - BillboardGui labels → a `Label3D` (billboard, no_depth_test) parented to `fx`.
- **Camera:** `workspace.CurrentCamera` → `fx.camera()`. Camera-shake render steps → `fx.shake(at, strength, life)`.
- **Game references:** `Config.Arena.FloorY` → `Config.ARENA.FloorY`. `AbilityDefinitions[id]` → `Defs.ability(id)`. `Players.LocalPlayer.Character` → `fx.client.local_body()`. `os.clock()` → `Sched.clock()`. `workspace:GetServerTimeNow()` → `Net.now()`.

## Rules for parallel work

- **Files:** edit only your own files: your champion file(s), any `tests/fx/<champion>_bench.gd` and `.tscn`, and for the router `effects.gd`, `glow_fx.gd` and `toon_fx.gd`.
- **Shared layer:** don't change `fx_*.gd`, `vex_fx.gd`, `fx_lib.gd`, the server or the data. If you need something the layer lacks, write a local helper in your own file and mention it in your report.
- **Fidelity:** port everything the Luau module does: every function, timing, colour, size and particle setting. Keep its comments (trimmed to one or two lines each). Don't redesign; the looks were approved.
- **Testing:**
  - Compile everything: `Godot_console.exe --headless --path pantheon res://tests/compile_all.tscn` (Godot console: `C:\Program Files (x86)\Godot_v4.4.1-stable_mono_win64\Godot_v4.4.1-stable_mono_win64_console.exe`).
  - Look at your effects with a bench extending `tests/fx/module_bench.gd`, which calls your module directly, so you don't need the router. Run it windowed (no `--headless`) and Read the PNGs it saves. Fix what looks wrong: misplaced, mis-rotated, wrong size, invisible.
