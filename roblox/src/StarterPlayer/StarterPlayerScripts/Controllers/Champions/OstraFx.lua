-- Ostra, the Dawnkeeper: her kit drawn with the approved Blender exports, a line-for-line port of
-- pantheon/scripts/client/fx/champions/ostra_fx.gd onto ToonEffect (Controllers/ToonEffect; kit data in
-- StarterPlayerScripts/ToonKits/Ostra, meshes in ReplicatedStorage.VfxMeshes.Ostra), played at 3x (the kit is built
-- at 1 stud = 1/3 m). Each export is one beat of a station; what must follow live game state is driven here:
--   the ray (hand -> target, stretched along its length, re-aimed every frame, retargets in place), its contact
--   bloom and tick pops on the target; the bud (its telegraph only for the caster's team), bloom, burst and the
--   briar root on the enemy; the link thread between two moving bodies, the shared-damage bead riding down it, the
--   sun glyph over the ally; Daybreak's cast + release, the hit pops (as the wave reaches each enemy) and the
--   silence sigil; the Sunrise mark (sun behind the ally), the held catch-ring and the payout; the Sunstep dash
--   stretched along the real dash, the heal pop and the haste streaks.
-- Held pieces loop between their loop_start/loop_end events while the gameplay lasts, then jump to their outro
-- ("end" / "out" / "payout"). Statuses glow the real body's silhouette (HighlightController.SetGlow / Flash).
-- Her toon body (Godot Combatant._toon_body("ostra_model", 3)): every Ostra character wears the looping
-- ostra_model effect (parented into the character so its Highlight covers it), the avatar's own parts hidden; it
-- fades with Invisible / Phased (effects.gd _update_bodies -> set_body_look) and raises her arm (the
-- "*_Shoulder" node) for each cast, as ostra_fx.gd's _arm does.
-- Server events: Services/Champions/OstraService.lua (BeamStarted/Tick/Ended, BloomThrown/Bloomed/Burst,
-- LinkStarted/Shared/Ended, SunriseMarked/Held/Ended, SunstepTouched, Hasted) plus the generic CastStarted,
-- ConeStrike, Dash and StatusApplied for Daybreak, Sunstep and the silence. Combatants are Models.
-- Without the imported meshes (ToonEffect.Available("Ostra") false) everything goes to the primitive-built
-- Controllers/Legacy/OstraFxPrimitive.
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Controllers = script.Parent.Parent
local ToonEffect = require(Controllers:WaitForChild("ToonEffect"))
local ToonBody = require(script.Parent.Parent:WaitForChild("ToonBody"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local OstraFx = {}

local S = 3 -- kit units -> studs
local UP = Vector3.yAxis
local FPS = 30
-- Segment pieces: kit length of the authored segment (export_pantheon.py's SEG_LEN).
local RAY_LEN = 4.8952
local LINK_LEN = 4.3447
local MARK_LEN = 2.6678
local DASH_LEN = 10 / 3
-- Where the kit's pieces meet the bodies (studs, from the feet).
local CONTACT_BACK = 0.894
local CONTACT_UP = 3.54
local CHEST_UP = 3.6
local LINK_FROM = Vector2.new(0.78, 3.9) -- forward, up: the thread leaves her chest
local LINK_TO_BACK = 0.84
-- Clip frames (1-based) from the export's events.
local RAY_END = 52
local ROOT_OUT = 74
local ROOT_FRAMES = 86
local LINK_END = 94
local GLYPH_END = 91
local SIGIL_OUT = 117
local SIGIL_FRAMES = 127
local SUN_PAYOUT = 119
local BUD_LAND = 2
local BUD_BLOOM = 38
local SEED_LAND = 13
local BEAD_ARRIVE = 9
local CAST_RELEASE = 11
local HASTE_FRAMES = 40
-- Arm poses (the build's shoulder theta, radians about the kit's Y).
local ARM = { Ray = -2.0, Bloom = -2.4, Link = -1.75, Daybreak = -1.65, Sunrise = -1.75 }
local SHOULDER = "*_Shoulder"
-- Daybreak's wave: reaches the cone's edge 8 frames after the release (ease out, power 2.4).
local WAVE_FRAMES = 8

local GOLD = Color3.new(1, 0.82, 0.45)
local PEACH = Color3.new(1, 0.62, 0.42)
local ROSE = Color3.new(0.93, 0.3, 0.48)
local WHITE_GOLD = Color3.new(1, 0.95, 0.8)
local STONE_COLOR = Color3.fromRGB(150, 150, 155)
local GILDED_TINT = Color3.new(1, 0.85, 0.3)
local WHITE = Color3.new(1, 1, 1)

-- ----------------------------------------------------------------------- mode (toon kit or the primitive fallback)

local useToon: boolean? = nil
local legacyModule: any = nil

local function legacy(): any
	if legacyModule == nil then
		legacyModule = require(Controllers:WaitForChild("Legacy"):WaitForChild("OstraFxPrimitive"))
	end
	return legacyModule
end

local function toon(): boolean
	if useToon == nil then
		useToon = ToonEffect.Available("Ostra")
	end
	return useToon :: boolean
end

-- ----------------------------------------------------------------------- helpers

local function now(): number
	return os.clock()
end

local function floorY(): number
	return Config.Arena.FloorY
end

local function ground(p: Vector3, lift: number?): Vector3
	return Vector3.new(p.X, floorY() + (lift or 0), p.Z)
end

local function flat(v: Vector3?): Vector3
	if typeof(v) ~= "Vector3" then
		return Vector3.new(0, 0, -1)
	end
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.001 then f.Unit else Vector3.new(0, 0, -1)
end

local function rootOf(model: any): BasePart?
	if typeof(model) ~= "Instance" or not model:IsA("Model") or model.Parent == nil then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Godot _valid: the combatant still exists in the world.
local function valid(model: any): boolean
	return rootOf(model) ~= nil
end

-- Godot _alive.
local function alive(model: any): boolean
	if not valid(model) then
		return false
	end
	local health = model:GetAttribute("Health")
	return model:GetAttribute("Dead") ~= true and (typeof(health) ~= "number" or health > 0)
end

local function pos(model: Model): Vector3
	return (rootOf(model) :: BasePart).Position
end

local function facing(model: Model): Vector3
	return flat((rootOf(model) :: BasePart).CFrame.LookVector)
end

-- The yaw that turns the kit's +X along `aim` (ToonEffect.SpawnAimed's; ostra_fx.gd _aimed).
local function aimYaw(aim: Vector3): number
	local d = flat(aim)
	return math.atan2(-d.X, -d.Z) + math.pi / 2
end

-- Godot `e.global_transform = Transform3D(_aimed(aim, S), at)`.
local function place(e, aim: Vector3, at: Vector3)
	e:SetYaw(aimYaw(aim), S)
	e.Position = at
end

-- A segment piece authored along +X from its origin, `length` kit units long, laid from a to b: stretched along
-- the segment only (its thickness stays 3x), pitched to follow it (ostra_fx.gd _segment).
local function setSegment(e, a: Vector3, b: Vector3, length: number)
	local d = b - a
	local n = d.Magnitude
	local x
	if n < 0.01 then
		x = Vector3.xAxis
		n = 0.01
	else
		x = d / n
	end
	local y = UP - x * UP:Dot(x)
	y = if y.Magnitude > 0.001 then y.Unit else Vector3.zAxis
	local z = x:Cross(y)
	e.Basis = { x * (n / length), y * S, z * S }
	e.Position = a
end

local function flash(model: any, color: Color3)
	if valid(model) then
		HighlightController.Flash(model, color)
	end
end

local function glow(model: any, key: string, fill: Color3?, fillTransparency: number?, outline: Color3?)
	if typeof(model) == "Instance" and model:IsA("Model") and model.Parent ~= nil then
		HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
	end
end

local function seesPreview(caster: any): boolean
	local EffectsController = require(Controllers:WaitForChild("EffectsController")) :: any
	return EffectsController.SeesCastPreview(caster)
end

-- ----------------------------------------------------------------------- camera shake (fx.shake)

local shakes: { { Born: number, Life: number, Strength: number } } = {}
local function shake(at: Vector3, strength: number, life: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local focus = camera.CFrame.Position + camera.CFrame.LookVector * 60
	local felt = strength * math.clamp(1 - Vector3.new(at.X - focus.X, 0, at.Z - focus.Z).Magnitude / 60, 0, 1)
	if felt > 0.01 then
		table.insert(shakes, { Born = os.clock(), Life = life, Strength = felt })
	end
end

local function stepShake()
	local camera = workspace.CurrentCamera
	if #shakes == 0 or not camera then
		return
	end
	local at = os.clock()
	local amount = 0
	for i = #shakes, 1, -1 do
		local t = (at - shakes[i].Born) / shakes[i].Life
		if t >= 1 then
			table.remove(shakes, i)
		else
			amount = math.max(amount, shakes[i].Strength * (1 - t) ^ 2)
		end
	end
	if amount > 0 then
		local x = math.noise(at * 28, 0.5) * 2
		local y = math.noise(0.5, at * 28) * 2
		camera.CFrame *= CFrame.new(x * amount, y * amount, 0)
	end
end

-- ----------------------------------------------------------------------- runs

-- One clip playing: Fx, Hold (frame it freezes on, -1 none), End (frame it is freed on), Ride (fn(fx) every
-- frame), Until (module-clock time it leaves its loop and jumps to Out), Out (frame).
type Run = { Fx: any, Hold: number, End: number, Ride: ((any) -> ())?, Until: number, Out: number }
local runs: { Run } = {}

local function play(id: string, at: Vector3, aim: Vector3, scale: (number | Vector3)?, keep: ((string) -> boolean)?): Run
	local e = ToonEffect.SpawnAimed(id, at, aim, Vector3.xAxis, scale or S)
	if keep then
		e:Isolate(keep)
	end
	local run: Run = { Fx = e, Hold = -1, End = 1e9, Ride = nil, Until = -1, Out = -1 }
	table.insert(runs, run)
	return run
end

-- A run riding a combatant's feet (statuses), camera-facing (no yaw) unless `aim` is given.
local function ride(id: string, c: Model, aim: Vector3?): Run
	local run = play(id, ground(pos(c)), aim or Vector3.xAxis)
	run.Fx.Follow = c
	return run
end

local function live(run: any): boolean
	return type(run) == "table" and run.Fx ~= nil and not run.Fx:IsDone()
end

-- Out of its loop, on to frame `from` (never backwards); freed at `endFrame` if given.
local function seek(run: any, from: number, endFrame: number?)
	if not live(run) then
		return
	end
	local e = run.Fx
	run.Hold = -1
	run.Until = -1
	e.Looping = false
	e.Speed = math.max(e.Speed, 1)
	if endFrame ~= nil then
		run.End = endFrame
	end
	if e:CurrentFrame() < from then
		e:SetStartFrame(from)
	end
end

local function free(run: any)
	if live(run) then
		run.Fx:Destroy()
	end
end

-- Loops a held run until `seconds` from now, then jumps to its outro frame `out`.
local function holdLoop(run: Run, seconds: number, out: number)
	run.Fx.Looping = true
	run.Until = now() + math.max(seconds, 0.05)
	run.Out = out
end

local function stepRuns(dt: number)
	for i = #runs, 1, -1 do
		local run = runs[i]
		if not live(run) then
			table.remove(runs, i)
			continue
		end
		local e = run.Fx
		local f = e:CurrentFrame()
		-- (also when ToonEffect's step this frame would carry it past the hold: a hold half a frame before the
		-- clip's end, e.g. Daybreak's cast, could otherwise end the clip before it froze)
		local advance = math.min(dt, 1 / 20) * e.Speed * FPS
		if run.Hold > 0 and (f >= run.Hold or f + advance >= run.Hold) then
			e.Speed = 0
			e:SetStartFrame(run.Hold)
		end
		if run.Until >= 0 and now() >= run.Until then
			run.Until = -1
			if run.Out > 0 then
				seek(run, run.Out)
			else
				e:Finish()
			end
		end
		if run.Ride then
			local ok, err = pcall(run.Ride, e)
			if not ok then
				warn("[OstraFx] ride failed:", err)
				run.Ride = nil
			end
		end
		if f >= run.End then
			e:Destroy()
			table.remove(runs, i)
		end
	end
end

-- Held status pieces per combatant: "Root", "Silence", "Haste" -> run.
local statuses: { [Model]: { [string]: Run } } = {}

local function statusSet(model: Model): { [string]: Run }
	local set = statuses[model]
	if not set then
		set = {}
		statuses[model] = set
	end
	return set
end

-- ----------------------------------------------------------------------- her toon body + the arm

type Body = { Fx: any, Look: string }
local bodies: { [Model]: Body } = {}
local tracked: { [Model]: boolean } = {}
local hiddenAvatars: { [Model]: boolean } = {}
-- (theta: the shoulder's goal, Until: module clock, Now: the current angle)
local arms: { [Model]: { Theta: number, Until: number, Now: number } } = {}

local function quatZ(angle: number): { number }
	return { 0, 0, math.sin(angle / 2), math.cos(angle / 2) }
end

-- Raises her arm to `theta` (the kit's shoulder angle) for `seconds`, then lowers it.
local function arm(c: any, pose: string, seconds: number)
	if not valid(c) then
		return
	end
	local a = arms[c] or { Theta = 0, Until = 0, Now = 0 }
	a.Theta = ARM[pose] or -1.75
	a.Until = now() + seconds
	arms[c] = a
end

local function stepArms()
	for c, a in arms do
		local body = ToonBody.Get(c)
		if not valid(c) then
			arms[c] = nil
			if body then
				body:SetNodeRotation(SHOULDER, nil)
			end
			continue
		end
		local goal = if now() < a.Until then a.Theta else 0
		a.Now += (goal - a.Now) * (if goal ~= 0 then 0.35 else 0.18)
		-- a turn about Blender +Y is a turn about the model's -Z
		if body then
			body:SetNodeRotation(SHOULDER, quatZ(-a.Now))
		end
		if goal == 0 and math.abs(a.Now) < 0.01 then
			if body then
				body:SetNodeRotation(SHOULDER, nil)
			end
			arms[c] = nil
		end
	end
end

local function statusActive(model: Model, status: string, serverNow: number): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > serverNow
end

-- Whether this client is on another team than `model` (a spectator, with no team, sees everyone).
local function enemyOfMe(model: Model): boolean
	local me = Players.LocalPlayer and Players.LocalPlayer.Character
	local myTeam = me and me:GetAttribute("TeamId")
	if myTeam == nil then
		return false
	end
	return model:GetAttribute("TeamId") ~= myTeam
end

-- The avatar's own look: its body parts (direct children), accessories and their decals. Hidden every frame
-- (Roblox resets LocalTransparencyModifier); the team ring stays.
local function setAvatarHidden(model: Model, amount: number)
	for _, child in model:GetChildren() do
		if child:IsA("BasePart") then
			if child.Name ~= "CombatantRing" then
				child.LocalTransparencyModifier = amount
				for _, d in child:GetChildren() do
					if d:IsA("Decal") then
						d.LocalTransparencyModifier = amount
					end
				end
			end
		elseif child:IsA("Accessory") then
			for _, d in child:GetDescendants() do
				if d:IsA("BasePart") or d:IsA("Decal") then
					(d :: any).LocalTransparencyModifier = amount
				end
			end
		end
	end
end

local function removeBody(model: Model)
	local body = bodies[model]
	bodies[model] = nil
	arms[model] = nil
	if body then
		body.Fx:Destroy()
	end
end

-- Takes the toon body off and gives the avatar its own look back.
local function restoreAvatar(model: Model)
	removeBody(model)
	if hiddenAvatars[model] then
		hiddenAvatars[model] = nil
		if model.Parent then
			setAvatarHidden(model, 0)
		end
	end
end

local function untrack(model: Model)
	tracked[model] = nil
	restoreAvatar(model)
end

local function feetOf(model: Model, root: BasePart): Vector3
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local y
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		y = root.Position.Y - (humanoid.HipHeight + root.Size.Y / 2)
	elseif humanoid then
		y = root.Position.Y - root.Size.Y / 2 - 2 -- R6: the legs are 2 studs
	else
		y = floorY()
	end
	return Vector3.new(root.Position.X, y, root.Position.Z)
end

-- Every frame: each living Ostra wears ostra_model at her feet, turned onto her facing (authored +X forward),
-- with the status looks of effects.gd _update_bodies / _tint_body.
local function stepBodies()
	local serverNow = workspace:GetServerTimeNow()
	for model in tracked do
		if model.Parent == nil then
			untrack(model)
			continue
		end
		if model:GetAttribute("ChampionId") ~= "Ostra" then
			if bodies[model] or hiddenAvatars[model] then
				restoreAvatar(model)
			end
			continue
		end
		local root = rootOf(model)
		if not root then
			removeBody(model)
			continue
		end
		hiddenAvatars[model] = true
		setAvatarHidden(model, 1)
		if not alive(model) then
			removeBody(model) -- (Godot hides a dead body; a revive brings it back)
			continue
		end
		local body = bodies[model]
		if body and body.Fx:IsDone() then
			removeBody(model)
			body = nil
		end
		if not body then
			local fx = ToonEffect.Spawn("ostra_model", feetOf(model, root), 0, S)
			fx.Looping = true
			fx.FreeOnFinish = false
			fx.SnapGround = false
			fx:SetParent(model) -- the character's Highlight (glows, flashes) covers it
			local fresh: Body = { Fx = fx, Look = "" }
			bodies[model] = fresh
			body = fresh
		end
		local b = body :: Body
		local fx = b.Fx
		fx.Position = feetOf(model, root)
		fx:SetYaw(aimYaw(root.CFrame.LookVector), S)
		-- looks: hidden when burrowed or phased (to everyone) or invisible to an enemy; see-through when invisible
		-- to its own side; stone grey when petrified, gold when gilded
		local hidden = statusActive(model, "Burrowed", serverNow) or statusActive(model, "Phased", serverNow)
			or (statusActive(model, "Invisible", serverNow) and enemyOfMe(model))
		local opacity = if hidden then 0 elseif statusActive(model, "Invisible", serverNow) then 0.35 else 1
		local stone = statusActive(model, "Petrified", serverNow)
		local tint = if stone then STONE_COLOR elseif statusActive(model, "Gilded", serverNow) then GILDED_TINT else WHITE
		local look = string.format("%.2f/%s", opacity, tostring(tint))
		if look ~= b.Look then
			b.Look = look
			fx:SetBodyLook(opacity, if stone then 1 else 0, tint)
		end
		-- (HealthBarController fades every part of an invisible character; this body fades itself above)
		local model3d = fx:GetModel()
		if model3d then
			for _, p in model3d:GetChildren() do
				if p:IsA("BasePart") then
					p.LocalTransparencyModifier = 0
				end
			end
		end
	end
end

local function trackCombatant(instance: Instance)
	if instance:IsA("Model") then
		tracked[instance] = true
	end
end

-- ----------------------------------------------------------------------- Ray of Dawn (LMB)

type Beam = { Beam: Run?, Contact: Run?, Target: Model?, Mode: string, Seen: number, LastEnd: Vector3? }
local beams: { [Model]: Beam } = {}

local function hand(c: Model, toward: Vector3): Vector3
	local p = pos(c)
	local d = flat(toward - p)
	return ground(p) + d * 2.04 + UP * 5.07
end

local function contactPoint(target: Model, from: Vector3): Vector3
	local p = pos(target)
	local d = flat(p - from)
	return ground(p) - d * CONTACT_BACK + UP * CONTACT_UP
end

local function beamGlow(target: Model, mode: string)
	if mode == "Heal" then
		glow(target, "OstraRay", GOLD, 0.82, WHITE_GOLD)
	else
		glow(target, "OstraRay", PEACH, 0.8, ROSE)
	end
end

local function endContact(entry: Beam)
	local old = entry.Target
	if old ~= nil then
		glow(old, "OstraRay", nil)
	end
	seek(entry.Contact, RAY_END)
	entry.Contact = nil
	entry.Target = nil
end

local function beamStarted(data)
	local caster, target = data.Caster, data.Target
	if not valid(caster) or not valid(target) then
		return
	end
	local mode = tostring(data.Mode or "Heal")
	local cp, tp = pos(caster), pos(target)
	local entry = beams[caster]
	if entry == nil or not live(entry.Beam) then
		local beam = play("ostra_ray_beam", hand(caster, tp), tp - cp)
		beam.Fx.Looping = true
		local fresh: Beam = { Beam = beam, Contact = nil, Target = nil, Mode = mode, Seen = now(), LastEnd = nil }
		entry = fresh
		beams[caster] = fresh
	elseif entry.Target ~= target or entry.Mode ~= mode then
		endContact(entry)
	end
	local e = entry :: Beam
	e.Seen = now()
	if e.Target ~= target or e.Mode ~= mode or not live(e.Contact) then
		local contact = play("ostra_ray_contact_" .. string.lower(mode), ground(tp), tp - cp)
		contact.Fx.Looping = true
		contact.Fx:SetStartFrame(3) -- the beam is already reaching it
		e.Contact = contact
	end
	e.Target = target
	e.Mode = mode
	beamGlow(target, mode)
	arm(caster, "Ray", 0.6)
end

local function beamEnded(caster: any, reason: string)
	local entry = caster and beams[caster]
	if not entry then
		return
	end
	endContact(entry)
	if reason == "Retarget" then
		return -- BeamStarted follows at once and turns the same beam
	end
	beams[caster] = nil
	local beam = entry.Beam
	if beam ~= nil and live(beam) then
		local taper: Run = beam
		local last: Vector3 = entry.LastEnd or taper.Fx.Position
		-- the taper plays on the last segment, riding the caster's hand
		taper.Ride = function(e)
			if valid(caster) then
				setSegment(e, hand(caster, last), last, RAY_LEN)
			end
		end
		seek(beam, RAY_END)
	end
end

local function beamTick(data)
	local caster, target = data.Caster, data.Target
	if not valid(target) then
		return
	end
	local entry = caster and beams[caster]
	if entry then
		entry.Seen = now()
	end
	local mode = tostring(data.Mode or "Heal")
	local tp = pos(target)
	local from = if valid(caster) then pos(caster) else tp + Vector3.xAxis
	local tick = play("ostra_ray_tick_" .. string.lower(mode), ground(tp), tp - from)
	tick.Fx.Follow = target
end

-- Every frame: the beam laid from her hand to the target's contact point, the contact bloom turned to her.
local function stepBeams()
	for caster, entry in beams do
		local target = entry.Target
		if not alive(caster) or not live(entry.Beam) or now() - entry.Seen > 1.2 or (target ~= nil and not alive(target)) then
			beamEnded(caster, "Lost")
			continue
		end
		if target == nil then
			continue -- retargeting: the beam holds its last segment for the moment between
		end
		local cp, tp = pos(caster), pos(target)
		local stop = contactPoint(target, cp)
		entry.LastEnd = stop
		setSegment((entry.Beam :: Run).Fx, hand(caster, tp), stop, RAY_LEN)
		local contact = entry.Contact
		if live(contact) then
			place((contact :: Run).Fx, tp - cp, ground(tp))
		end
		arm(caster, "Ray", 0.3)
	end
end

-- ----------------------------------------------------------------------- Morning Bloom (RMB)

local function arc(from: Vector3, to: Vector3, height: number, u: number): Vector3
	return from:Lerp(to, u) + UP * 4 * height * u * (1 - u)
end

local function hideTelegraph(caster: any): ((string) -> boolean)?
	if seesPreview(caster) then
		return nil
	end
	return function(n: string): boolean
		return not string.find(n, "Tele", 1, true)
	end
end

type Bud = { Run: Run?, Caster: any, Position: Vector3 }
local buds: { [any]: Bud } = {}

local function bloomThrown(data)
	local caster = data.Caster
	local id = data.Id or 0
	local to = ground(data.Position)
	local start: Vector3 = data.From or to
	local d = flat(to - start)
	local from = ground(start) + d * 1.4 + UP * 5.75
	local flight = math.max(data.FlightTime or 0.35, 0.05)
	local seedRun = play("ostra_bloom_seed", from, d)
	seedRun.Fx.Speed = (SEED_LAND - 1) / FPS / flight
	seedRun.End = SEED_LAND + 1
	local height = 3.9 + (to - from).Magnitude * 0.04
	local function seedRide(e)
		e.Position = arc(from, to, height, math.clamp((e:CurrentFrame() - 1) / (SEED_LAND - 1), 0, 1))
	end
	seedRun.Ride = seedRide
	seedRide(seedRun.Fx)
	if valid(caster) then
		arm(caster, "Bloom", 0.25)
	end
	local radius = data.Radius or 5
	local delay = math.max(data.Delay or 1.2, 0.05)
	local budEntry: Bud = { Run = nil, Caster = caster, Position = to }
	buds[id] = budEntry
	task.delay(flight, function()
		if buds[id] ~= budEntry then
			return -- it already burst or bloomed
		end
		local run = play("ostra_bloom_bud", to, Vector3.xAxis, S * radius / 5, hideTelegraph(caster))
		run.Fx.Speed = (BUD_BLOOM - BUD_LAND) / FPS / delay
		run.Hold = BUD_BLOOM - 1
		budEntry.Run = run
		task.delay(delay + 1.5, function() -- in case the bloom is lost
			if buds[id] == budEntry then
				buds[id] = nil
				free(run)
			end
		end)
	end)
end

local function takeBud(id: any): Bud?
	local entry = buds[id]
	buds[id] = nil
	if entry then
		free(entry.Run)
	end
	return entry
end

local function bloomBloomed(data)
	takeBud(data.Id or 0)
	if data.Fizzled then
		return
	end
	local at = ground(data.Position)
	play("ostra_bloom_bloom", at, Vector3.xAxis, S * (data.Radius or 5) / 5, hideTelegraph(data.Caster))
	for _, ally in data.Targets or {} do
		if valid(ally) then
			ride("ostra_bloom_ally", ally)
			flash(ally, GOLD)
		end
	end
end

local function bloomBurst(data)
	takeBud(data.Id or 0)
	local at = ground(data.Position)
	play("ostra_bloom_burst", at, Vector3.xAxis, S, hideTelegraph(data.Caster))
	local duration = data.RootDuration or 1.5
	for _, target in data.Targets or {} do
		if not valid(target) then
			continue
		end
		local set = statusSet(target)
		free(set.Root)
		local run = ride("ostra_bloom_root", target)
		holdLoop(run, duration - (ROOT_FRAMES - ROOT_OUT) / FPS, ROOT_OUT)
		set.Root = run
		flash(target, ROSE)
	end
end

-- ----------------------------------------------------------------------- Dawnlink (Q)

type Link = { Thread: Run, Glyph: Run, Target: Model }
local links: { [Model]: Link } = {}

local function linkEnds(caster: Model, ally: Model): (Vector3, Vector3)
	local cp, ap = pos(caster), pos(ally)
	local d = flat(ap - cp)
	local a = ground(cp) + d * LINK_FROM.X + UP * LINK_FROM.Y
	local b = ground(ap) - d * LINK_TO_BACK + UP * CHEST_UP
	return a, b
end

local function linkEnded(caster: any)
	local entry = caster and links[caster]
	if caster then
		links[caster] = nil
	end
	if not entry then
		return
	end
	seek(entry.Thread, LINK_END)
	seek(entry.Glyph, GLYPH_END)
end

local function linkStarted(data)
	local caster, ally = data.Caster, data.Target
	if not valid(caster) or not valid(ally) then
		return
	end
	linkEnded(caster)
	local a, b = linkEnds(caster, ally)
	local thread = play("ostra_link_thread", a, b - a)
	thread.Fx.Looping = true
	local function threadRide(e)
		if valid(caster) and valid(ally) then
			local p0, p1 = linkEnds(caster, ally)
			setSegment(e, p0, p1, LINK_LEN)
		end
	end
	thread.Ride = threadRide
	threadRide(thread.Fx)
	local glyph = ride("ostra_link_glyph", ally)
	glyph.Fx.Looping = true
	local entry: Link = { Thread = thread, Glyph = glyph, Target = ally }
	links[caster] = entry
	arm(caster, "Link", 0.5)
	task.delay((data.Duration or 5) + 0.6, function() -- in case the end is lost
		if links[caster] == entry then
			linkEnded(caster)
		end
	end)
end

local function linkShared(data)
	local caster, ally = data.Caster, data.Target
	if not valid(caster) or not valid(ally) then
		return
	end
	local a, b = linkEnds(caster, ally)
	local bead = play("ostra_link_bead", b, a - b)
	bead.End = BEAD_ARRIVE + 1
	local function beadRide(e)
		if not valid(caster) or not valid(ally) then
			return
		end
		local p0, p1 = linkEnds(caster, ally)
		local u = math.clamp((e:CurrentFrame() - 1) / (BEAD_ARRIVE - 1), 0, 1)
		u = u * u * (3 - 2 * u)
		place(e, p0 - p1, p1:Lerp(p0, u))
	end
	bead.Ride = beadRide
	beadRide(bead.Fx)
	task.delay((BEAD_ARRIVE - 1) / FPS, function()
		if valid(caster) then
			local aim = if valid(ally) then pos(ally) - pos(caster) else facing(caster)
			local pop = play("ostra_link_share_pop", ground(pos(caster)), aim)
			pop.Fx.Follow = caster
		end
	end)
end

-- ----------------------------------------------------------------------- Daybreak (E)

local casts: { [Model]: Run } = {}

local function daybreakCast(data)
	local caster = data.Caster
	if not valid(caster) then
		return
	end
	free(casts[caster])
	local duration = data.Duration or 0.3
	local aim = if typeof(data.Direction) == "Vector3" then data.Direction else facing(caster)
	local run = play("ostra_daybreak_cast", ground(pos(caster)), aim)
	run.Fx.Speed = (CAST_RELEASE - 1) / FPS / math.max(duration, 0.05)
	run.Hold = CAST_RELEASE - 0.5
	run.Ride = function(e)
		if valid(caster) then
			place(e, facing(caster), ground(pos(caster)))
		end
	end
	casts[caster] = run
	arm(caster, "Daybreak", duration + 0.5)
	task.delay(duration + 0.6, function()
		if casts[caster] == run then
			casts[caster] = nil
			free(run)
		end
	end)
end

local function endCast(caster: any)
	if caster == nil then
		return
	end
	free(casts[caster])
	casts[caster] = nil
end

-- Seconds after the release until the wave reaches `distance` studs of a `range`-stud cone.
local function waveDelay(distance: number, range: number): number
	local e = math.clamp((distance - 0.25 * S - 0.45 * S) / math.max(range * 1.08 - 0.45 * S, 0.1), 0, 1)
	return (1 - (1 - e) ^ (1 / 2.4)) * WAVE_FRAMES / FPS
end

local function daybreak(data)
	local caster = data.Caster
	endCast(caster)
	local origin = ground(data.Origin or (if valid(caster) then pos(caster) else Vector3.zero))
	local d = flat(data.Direction)
	local range = data.Range or 12
	play("ostra_daybreak_release", origin, d, S * range / 12)
	shake(origin, 0.35, 0.22)
	if valid(caster) then
		arm(caster, "Daybreak", 0.5)
	end
	for _, target in data.Hits or {} do
		if not valid(target) then
			continue
		end
		local tp = pos(target)
		local off = Vector3.new(tp.X - origin.X, 0, tp.Z - origin.Z)
		task.delay(waveDelay(off.Magnitude, range), function()
			if valid(target) then
				ride("ostra_daybreak_target", target, flat(off))
				flash(target, GOLD)
			end
		end)
	end
end

local function silenced(target: Model, duration: number)
	local set = statusSet(target)
	local run = set.Silence
	local outTime = (SIGIL_FRAMES - SIGIL_OUT) / FPS
	if live(run) and run.Fx.Looping then
		run.Until = math.max(run.Until, now() + duration - outTime)
	else
		run = ride("ostra_silence_target", target)
		holdLoop(run, duration - outTime, SIGIL_OUT)
		set.Silence = run
	end
	glow(target, "OstraSilence", ROSE, 0.8, ROSE)
	local mine = run
	task.delay(duration, function()
		local s = statuses[target]
		if s and s.Silence == mine and valid(target) then
			glow(target, "OstraSilence", nil)
		end
	end)
end

-- ----------------------------------------------------------------------- Second Sunrise (R)

type Mark = { Run: Run, Caster: any }
local marks: { [Model]: Mark } = {}

local function sunriseEnded(target: any)
	if target == nil then
		return
	end
	local entry = marks[target]
	marks[target] = nil
	if entry then
		seek(entry.Run, SUN_PAYOUT)
	end
	if valid(target) then
		glow(target, "OstraSunrise", nil)
		if alive(target) then
			ride("ostra_sunrise_payout", target)
			flash(target, GOLD)
		end
	end
end

local function sunriseMarked(data)
	local caster, target = data.Caster, data.Target
	if not valid(target) then
		return
	end
	local old = marks[target]
	if old then
		free(old.Run)
	end
	if valid(caster) and caster ~= target then
		local function ends(): (Vector3, Vector3)
			local cp, tp = pos(caster), pos(target)
			local dd = flat(tp - cp)
			return ground(cp) + dd * 2.07 + UP * 4.57, ground(tp) - dd * 0.9 + UP * 3.45
		end
		local a = ends()
		local beam = play("ostra_sunrise_beam", a, flat(pos(target) - pos(caster)))
		local function beamRide(e)
			if valid(caster) and valid(target) then
				local p0, p1 = ends()
				setSegment(e, p0, p1, MARK_LEN)
			end
		end
		beam.Ride = beamRide
		beamRide(beam.Fx)
	end
	if valid(caster) then
		arm(caster, "Sunrise", 0.5)
	end
	local run = ride("ostra_sunrise_mark", target)
	run.Fx.Looping = true
	local entry: Mark = { Run = run, Caster = caster }
	marks[target] = entry
	glow(target, "OstraSunrise", GOLD, 0.8, GOLD)
	task.delay((data.Duration or 4) + 0.8, function() -- in case the end is lost
		if marks[target] == entry then
			sunriseEnded(target)
		end
	end)
end

local function sunriseHeld(data)
	local target = data.Target
	if valid(target) then
		ride("ostra_sunrise_held", target)
		flash(target, WHITE_GOLD)
	end
end

-- ----------------------------------------------------------------------- Sunstep (SPACE)

local function sunstep(data)
	local from = ground(data.From)
	local travel = ground(data.To or data.From) - from
	local stretch = math.clamp(travel.Magnitude / DASH_LEN, 0.6 * S / 3, 2 * S)
	local startup = data.Startup or 0.05
	local duration = math.max(data.Duration or 0.25, 0.05)
	task.delay(math.max(startup - 1 / FPS, 0), function()
		local run = play("ostra_sunstep_dash", from, travel, Vector3.new(stretch, S, S))
		run.Fx.Speed = math.clamp(6 / FPS / duration, 0.6, 1.4)
	end)
end

local function sunstepTouched(data)
	local ally = data.Target
	if valid(ally) then
		ride("ostra_sunstep_ally", ally)
		flash(ally, GOLD)
	end
end

local function sunstepHasted(data)
	local ally = data.Target
	if not valid(ally) then
		return
	end
	local duration = math.max(data.Duration or 1.5, 0.1)
	local set = statusSet(ally)
	free(set.Haste)
	local run = ride("ostra_sunstep_haste", ally, facing(ally))
	run.Fx.Speed = HASTE_FRAMES / FPS / duration
	run.Ride = function(e)
		if valid(ally) then
			place(e, facing(ally), ground(pos(ally)))
		end
	end
	set.Haste = run
	glow(ally, "OstraHaste", PEACH, 0.85, GOLD)
	task.delay(duration, function()
		if valid(ally) then
			glow(ally, "OstraHaste", nil)
		end
	end)
end

-- ----------------------------------------------------------------------- events

local function clearTarget(model: Model)
	local set = statuses[model]
	if set then
		for _, key in { "Root", "Silence", "Haste" } do
			free(set[key])
		end
		statuses[model] = nil
	end
	for _, key in { "OstraRay", "OstraSilence", "OstraSunrise", "OstraHaste" } do
		glow(model, key, nil)
	end
	local mark = marks[model]
	if mark then
		marks[model] = nil
		free(mark.Run)
	end
	beamEnded(model, "Died")
	linkEnded(model)
	endCast(model)
end

local function isModel(x: any): boolean
	return typeof(x) == "Instance" and x:IsA("Model")
end

-- Draws the event if it is one of Ostra's; returns true when it replaces the generic effect.
function OstraFx.Handle(kind: string, data): boolean
	if not toon() then
		return legacy().Handle(kind, data)
	end
	if typeof(data) ~= "table" then
		return false
	end
	local ability = data.AbilityId
	if kind == "BeamStarted" then
		beamStarted(data)
		return true
	elseif kind == "BeamTick" then
		beamTick(data)
		return true
	elseif kind == "BeamEnded" then
		beamEnded(data.Caster, tostring(data.Reason or ""))
		return true
	elseif kind == "BloomThrown" then
		bloomThrown(data)
		return true
	elseif kind == "BloomBloomed" then
		bloomBloomed(data)
		return true
	elseif kind == "BloomBurst" then
		bloomBurst(data)
		return true
	elseif kind == "LinkStarted" then
		linkStarted(data)
		return true
	elseif kind == "LinkShared" then
		linkShared(data)
		return true
	elseif kind == "LinkEnded" then
		linkEnded(data.Caster)
		return true
	elseif kind == "SunriseMarked" then
		sunriseMarked(data)
		return true
	elseif kind == "SunriseHeld" then
		sunriseHeld(data)
		return true
	elseif kind == "SunriseEnded" then
		sunriseEnded(data.Target)
		return true
	elseif kind == "SunstepTouched" then
		sunstepTouched(data)
		return true
	elseif kind == "CastStarted" then
		if ability == "Daybreak" then
			daybreakCast(data)
		end
		return false -- the generic cast bar (and the team's cone preview) still show
	elseif kind == "CastCancelled" or kind == "Interrupted" then
		endCast(data.Target)
		return false
	elseif kind == "ConeStrike" then
		if ability == "Daybreak" then
			daybreak(data)
			return true
		end
	elseif kind == "Dash" then
		if ability == "Sunstep" then
			sunstep(data)
			return true
		end
	elseif kind == "Hasted" then
		if ability == "Sunstep" then
			sunstepHasted(data)
			return true
		end
	elseif kind == "StatusApplied" then
		local source, target = data.Source, data.Target
		if data.Status == "Silenced" and valid(target) and isModel(source) and source:GetAttribute("ChampionId") == "Ostra" then
			silenced(target, data.Duration or 1.5)
		end
		return false -- the status label still shows
	elseif kind == "Death" then
		local target = data.Target
		if isModel(target) then
			clearTarget(target)
		end
		return false
	end
	return false
end

function OstraFx.Start()
	if not toon() then
		local fallback = legacy()
		if typeof(fallback.Start) == "function" then
			fallback.Start()
		end
		return
	end
	task.defer(ToonEffect.Prewarm, "Ostra")
	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(trackCombatant)
	CollectionService:GetInstanceRemovedSignal("Combatant"):Connect(function(instance)
		if instance:IsA("Model") then
			untrack(instance)
		end
	end)
	for _, instance in CollectionService:GetTagged("Combatant") do
		trackCombatant(instance)
	end
	-- ahead of ToonEffect's own step (Camera + 2), so what is placed here draws this frame
	RunService:BindToRenderStep("OstraFx", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		for _, step in { stepRuns, stepBeams, stepArms } do -- (her body: Controllers/ToonBody)
			local ok, err = pcall(step, dt)
			if not ok then
				warn("[OstraFx] step failed:", err)
			end
		end
	end)
	-- camera shake, after the camera has placed itself this frame
	RunService:BindToRenderStep("OstraFxShake", Enum.RenderPriority.Camera.Value + 6, function()
		local ok, err = pcall(stepShake)
		if not ok then
			warn("[OstraFx] shake failed:", err)
		end
	end)
end

return OstraFx
