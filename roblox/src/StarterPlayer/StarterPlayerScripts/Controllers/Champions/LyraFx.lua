-- Lyra's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/lyra_fx.gd; the beats, timings and colours follow it).
-- Hot magenta (dominant), electric cyan accent, white-hot cores, plum / indigo dark band. Music notes are built
-- from parts (a neon head, stem and flag) and always turn their face to the camera so they read as glyphs.
--   TEMPO  every Lyra wears the beat ring at her feet (visible to everyone): a base ring with four cyan pips and a
--          pulse ring that is rewound on each beat of her clock (LyraLogic: TempoStart + k * Period, server time).
--          OnBeat: the neon burst at her feet + notes popping up.
--   LMB    ProjectileSpawned NoteShot: a wobbling note flown along the projectile, shedding sparkles (bigger on
--          beat); ProjectileEnded: a hit just removes it (Damage draws the hit), a miss shrinks it away;
--          NoteBounce: a cyan note arcs to the ally and pops a heal on arrival.
--   RMB    ChorusStarted: the song round her (the reach ring + orbiting notes); ChorusTick: a pulse from where she
--          is, heal pops on everyone healed and a little song round each ally; ChorusEnded: the song fades.
--   Q      CrescendoStarted: a cyan send from her hand, then the equaliser coat on the target (bars dancing round
--          the feet + a glow) and sparkles off them while they run; CrescendoEnded: the coat drops.
--   E      CastStarted Discord: the wind-up gathering at the lyre; ConeStrike Discord: jagged sound-wave arcs
--          across the cone + a shake; each hit gets a burst and the slow coat (a broken plum ring + tint).
--   R      CastStarted GrandFinale: spotlights closing in, a rising ring and the lyre's glow over the channel
--          (snapped away on Interrupted / CastCancelled); FinaleBlast: the blast scaled to the radius, notes
--          thrown out, heal pops, a shield bubble on everyone shielded, a knock burst on everyone knocked.
--   SPACE  WaltzSwap: a twirl on her, then two ribbons crossing between the partners as the server swaps them;
--          Dash Waltz: the twirl ribbons along the plain dash.
-- Not ported: her cast poses (Godot's BodyAnim strum / sing / point / raise / twirl on the Blender model); the
-- Roblox body is the stand-in avatar, so the beats ride on it instead.
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local LyraLogic = require(Shared:WaitForChild("Champions"):WaitForChild("LyraLogic"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local LyraFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local MAGENTA = Color3.new(1, 0.3, 0.8)
local CYAN = Color3.new(0.35, 0.95, 1)
local PINK = Color3.fromRGB(255, 150, 215)
local PLUM = Color3.fromRGB(62, 14, 92)
local INDIGO = Color3.fromRGB(70, 34, 150)
local WHITE = Color3.new(1, 1, 1)
local TINY = Vector3.one * 0.05

local NOTE_SIZE = 1.5 -- a note glyph is about 1.8 studs tall at this size
local RING_RADIUS = 1.7 -- the beat ring round her feet
local PULSE_TIME = 0.32 -- how long each beat's pulse takes to spread and fade
local TRAIL_EVERY = 0.05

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
	if typeof(model) ~= "Instance" or not model.Parent then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function isLyra(model: any): boolean
	return typeof(model) == "Instance" and model:GetAttribute("ChampionId") == "Lyra"
end

-- Whose feet get the beat ring: a Lyra body, or a Pantheon Online hero pledged to Lyra (her Tempo passive follows the
-- patron; PatronService gives such a body TempoStart and takes it from an unpledged Lyra body).
local function hasTempo(model: any): boolean
	return isLyra(model) or (typeof(model) == "Instance" and model:GetAttribute("Patron") == "Lyra")
end

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
end

-- Roughly where her lyre hand is (Godot reads the model's Hand / Tip anchors).
local function handOf(root: BasePart): Vector3
	return root.Position + facingOf(root) * 1.1 + UP * 0.9
end

local function part(props: { [string]: any }): Part
	return ToonFx.Part(props)
end

local function tween(instance: Instance, time: number, goals, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

local function fadeOut(p: BasePart, time: number)
	tween(p, time, { Transparency = 1 })
	Debris:AddItem(p, time)
end

local function shrinkAway(p: BasePart, time: number)
	tween(p, time, { Size = TINY, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, time)
end

local function flash(model: any, color: Color3)
	if typeof(model) == "Instance" and model:IsA("Model") and model.Parent then
		HighlightController.Flash(model, color)
	end
end

local function setGlow(model: any, key: string, fill: Color3?, transparency: number?, outline: Color3?)
	if typeof(model) == "Instance" and model:IsA("Model") then
		HighlightController.SetGlow(model, key, fill, transparency, outline)
	end
end

-- A flat disc on the floor.
local function disk(at: Vector3, radius: number, color: Color3, transparency: number): Part
	return part({
		Name = "LyraDisk",
		Shape = Enum.PartType.Cylinder,
		Color = color,
		Transparency = transparency,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
	})
end

-- A frame at `at` whose -Z face looks at the camera (glyphs drawn in its XY plane read upright on screen).
local function facingCamera(at: Vector3): CFrame
	local camera = workspace.CurrentCamera
	local toward = if camera then camera.CFrame.Position - at else Vector3.new(0, 1, 1)
	if toward.Magnitude < 0.01 then
		toward = Vector3.new(0, 1, 1)
	end
	local frame = CFrame.lookAt(at, at + toward)
	if camera then
		-- keep the glyph's up on the screen's up even under a steep top-down camera
		frame = CFrame.lookAt(at, at + toward, camera.CFrame.UpVector)
	end
	return frame
end

-- ----------------------------------------------------------------------- frame loop + camera shake

local jobs: { (dt: number) -> boolean } = {}
local function everyFrame(job: (dt: number) -> boolean)
	table.insert(jobs, job)
end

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

-- ----------------------------------------------------------------------- music notes from parts

type Note = { Parts: { BasePart }, Offsets: { CFrame }, Trail: Trail? }

-- An eighth note: a neon head (white-hot core), a stem and a flag, centred on the glyph's middle, with a
-- ribbon trail off the head. `color` is the head, `accent` the stem and flag.
local function newNote(color: Color3, accent: Color3, size: number, withTrail: boolean?): Note
	local s = size
	local centre = Vector3.new(0.2, 0.55, 0) * s -- the glyph's visual middle sits on the anchor point
	local function at(x: number, y: number, rot: number?): CFrame
		return CFrame.new(Vector3.new(x, y, 0) * s - centre) * CFrame.Angles(0, 0, rot or 0)
	end
	local head = part({ Name = "LyraNoteHead", Shape = Enum.PartType.Ball, Color = color, Size = Vector3.one * 0.62 * s })
	local core = part({ Name = "LyraNoteCore", Shape = Enum.PartType.Ball, Color = WHITE, Size = Vector3.one * 0.3 * s, Transparency = 0.15 })
	local stem = part({ Name = "LyraNoteStem", Color = accent, Size = Vector3.new(0.13, 1.2, 0.13) * s })
	local flag = part({ Name = "LyraNoteFlag", Color = accent, Size = Vector3.new(0.13, 0.52, 0.13) * s })
	local note: Note = {
		Parts = { head, core, stem, flag },
		-- the core sits a touch toward the camera so it shows through the head
		Offsets = { at(0, 0), at(-0.06, 0.05) * CFrame.new(0, 0, -0.18 * s), at(0.27, 0.6), at(0.44, 1.02, math.rad(43)) },
	}
	if withTrail then
		local a0 = Instance.new("Attachment")
		a0.Position = Vector3.new(0, 0.28 * s, 0)
		a0.Parent = head
		local a1 = Instance.new("Attachment")
		a1.Position = Vector3.new(0, -0.28 * s, 0)
		a1.Parent = head
		local trail = Instance.new("Trail")
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Color = ColorSequence.new(color, CYAN)
		trail.Transparency = NumberSequence.new(0.15, 1)
		trail.Lifetime = 0.2
		trail.LightEmission = 1
		trail.FaceCamera = true
		trail.Parent = head
		note.Trail = trail
	end
	return note
end

-- Puts the note's middle at `at`, facing the camera, rolled by `roll` radians (the wobble).
local function placeNote(note: Note, at: Vector3, roll: number)
	local frame = facingCamera(at) * CFrame.Angles(0, 0, roll)
	for i, p in note.Parts do
		p.CFrame = frame * note.Offsets[i]
	end
end

local function destroyNote(note: Note)
	for _, p in note.Parts do
		p:Destroy()
	end
end

-- The note shrinks away where it is, drifting up (a miss: nothing happens, it just fades).
local function fadeNote(note: Note, time: number)
	if note.Trail then
		note.Trail.Enabled = false
	end
	for _, p in note.Parts do
		tween(p, time, { Size = TINY, CFrame = p.CFrame + UP * 1.5, Transparency = 0.6 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		Debris:AddItem(p, time + 0.25)
	end
end

-- A small note that pops up from `at` and floats away (OnBeat, the finale, the waltz).
local function floatNote(at: Vector3, color: Color3, size: number, travel: Vector3, life: number)
	local note = newNote(color, PINK, size, false)
	local born = os.clock()
	local spin = rng:NextNumber(-0.5, 0.5)
	placeNote(note, at, spin)
	everyFrame(function()
		local t = (os.clock() - born) / life
		if t >= 1 or not note.Parts[1].Parent then
			for _, p in note.Parts do
				shrinkAway(p, 0.12)
			end
			return false
		end
		local ease = 1 - (1 - t) ^ 2
		placeNote(note, at + travel * ease, spin + 0.35 * math.sin(t * 12))
		return true
	end)
	for _, p in note.Parts do
		Debris:AddItem(p, life + 0.6)
	end
end

-- A twinkle left behind a flying note (Godot's lyra_note_trail): a little neon diamond that rises and shrinks.
local function sparkle(at: Vector3, color: Color3?)
	local p = part({
		Name = "LyraSparkle",
		Color = color or (if rng:NextNumber() < 0.5 then CYAN else PINK),
		Size = Vector3.one * rng:NextNumber(0.22, 0.38),
		CFrame = CFrame.new(at + Vector3.new(rng:NextNumber(-0.3, 0.3), rng:NextNumber(-0.2, 0.2), rng:NextNumber(-0.3, 0.3)))
			* CFrame.Angles(math.rad(45), rng:NextNumber(0, math.pi), math.rad(45)),
	})
	tween(p, 0.35, { Size = TINY, CFrame = p.CFrame + UP * 0.7 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, 0.36)
end

-- A plus sign that floats up off a healed body.
local function plusSign(at: Vector3, size: number)
	local bars = {
		part({ Name = "LyraPlus", Color = CYAN, Size = Vector3.new(0.9, 0.26, 0.18) * size }),
		part({ Name = "LyraPlus", Color = CYAN, Size = Vector3.new(0.26, 0.9, 0.18) * size }),
	}
	local born = os.clock()
	everyFrame(function()
		local t = (os.clock() - born) / 0.55
		if t >= 1 or not bars[1].Parent then
			for _, b in bars do
				b:Destroy()
			end
			return false
		end
		local frame = facingCamera(at + UP * 1.4 * t)
		for _, b in bars do
			b.CFrame = frame
			b.Transparency = math.max(t - 0.4, 0) / 0.6
		end
		return true
	end)
	for _, b in bars do
		Debris:AddItem(b, 0.8)
	end
end

-- The heal pop (Godot's lyra_heal_pop): a cyan ring rising up the body and closing, sparkles and a plus.
local function healPop(model: any, scale: number?)
	local root = rootOf(model)
	if not root then
		return
	end
	local s = scale or 1
	local ring = ToonFx.NewRing(14, CYAN, 0.1)
	for _, p in ring do
		Debris:AddItem(p, 1)
	end
	local born = os.clock()
	everyFrame(function()
		local t = (os.clock() - born) / 0.45
		if t >= 1 or not root.Parent then
			for _, p in ring do
				p:Destroy()
			end
			return false
		end
		ToonFx.PlaceRing(ring, ground(root.Position, 0.15 + 3.2 * s * t), (1.9 - 0.7 * t) * s * 1.1, 0.28 * (1 - t) + 0.05, t * 2)
		for _, p in ring do
			p.Transparency = 0.1 + 0.9 * t
		end
		return true
	end)
	ToonFx.Sparks(root.Position + UP * 0.5, CYAN, math.max(math.floor(5 * s + 0.5), 2), 2.4 * s, 0.4, UP, 35)
	plusSign(root.Position + UP * 2.6, 0.9 * s)
end

-- ----------------------------------------------------------------------- passive Tempo: the beat ring

type Beat = { Model: Model, Base: { BasePart }, Pulse: { BasePart }, Pips: { BasePart }, Beat: number }
local rings: { [Model]: Beat } = {}
local nextScan = 0

local function dropRing(model: Model)
	local entry = rings[model]
	if not entry then
		return
	end
	rings[model] = nil
	for _, list in { entry.Base, entry.Pulse, entry.Pips } do
		for _, p in list do
			if p.Parent then
				shrinkAway(p, 0.25)
			end
		end
	end
end

local function wearsRing(model: Model): boolean
	return model.Parent ~= nil and model:GetAttribute("Dead") ~= true and typeof(model:GetAttribute("TempoStart")) == "number"
		and rootOf(model) ~= nil
end

local function newRing(model: Model): Beat
	local pips = {}
	for i = 1, 4 do
		pips[i] = part({ Name = "LyraBeatPip", Color = CYAN, Size = Vector3.one * 0.3 })
	end
	return {
		Model = model,
		Base = ToonFx.NewRing(18, MAGENTA, 0.55),
		Pulse = ToonFx.NewRing(18, PINK, 1),
		Pips = pips,
		Beat = -999999,
	}
end

local function stepTempo()
	local now = os.clock()
	if now >= nextScan then
		nextScan = now + 0.25
		for _, instance in CollectionService:GetTagged("Combatant") do
			if instance:IsA("Model") and hasTempo(instance) and not rings[instance] and wearsRing(instance) then
				rings[instance] = newRing(instance)
			end
		end
	end
	local t = workspace:GetServerTimeNow()
	local period = LyraLogic.Period()
	for model, entry in rings do
		local root = rootOf(model)
		if not root or not wearsRing(model) or not hasTempo(model) then
			dropRing(model)
			continue
		end
		-- how far past the latest beat we are: the pulse restarts on every beat of her clock
		local since = (t - LyraLogic.StartOf(model)) % period
		entry.Beat = LyraLogic.BeatIndex(model, t)
		local k = math.clamp(since / PULSE_TIME, 0, 1)
		local hit = 1 - k -- 1 on the beat, 0 once the pulse is spent
		local feet = ground(root.Position, 0.12)
		local spin = t * 0.6
		ToonFx.PlaceRing(entry.Base, feet, RING_RADIUS, 0.18 + 0.14 * hit, spin)
		for _, p in entry.Base do
			p.Transparency = 0.6 - 0.45 * hit
		end
		local spread = 1 - (1 - k) ^ 3
		ToonFx.PlaceRing(entry.Pulse, ground(root.Position, 0.14), RING_RADIUS + 1.6 * spread, 0.05 + 0.35 * hit, -spin)
		for _, p in entry.Pulse do
			p.Transparency = 0.05 + 0.95 * k
		end
		-- four pips round the ring (the bar's four beats) jump on each beat
		for i, pip in entry.Pips do
			local a = spin + (i - 1) * math.pi / 2
			local size = 0.24 + 0.32 * hit
			pip.Size = Vector3.one * size
			pip.CFrame = CFrame.new(feet + Vector3.new(math.cos(a), 0, math.sin(a)) * RING_RADIUS + UP * (0.15 + 0.35 * hit))
				* CFrame.Angles(math.rad(45), a, math.rad(45))
			pip.Transparency = 0.35 - 0.3 * hit
		end
	end
end

-- The OnBeat burst at her feet: a neon ring, a white-hot core, a starburst and notes popping up.
local function burst(model: any, scale: number)
	local root = rootOf(model)
	if not root then
		return
	end
	local feet = ground(root.Position, 0.1)
	ToonFx.Shockwave(feet, MAGENTA, 6.5 * scale, 0.35, 0.55 * scale)
	ToonFx.Starburst(feet, PINK, 2.8 * scale, 0.3, 8)
	ToonFx.Core(root.Position + UP * 0.3, CYAN, 1.8 * scale, 0.2)
	ToonFx.Sparks(root.Position, MAGENTA, math.max(math.floor(6 * scale), 3), 3 * scale, 0.3)
	for i = 1, (if scale >= 1 then 2 else 1) do
		local side = if i == 1 then -1 else 1
		local start = root.Position + UP * 2.4 + root.CFrame.RightVector * side * 0.9
		floatNote(start, if i == 1 then MAGENTA else CYAN, 0.75 * scale, UP * 2.2 + root.CFrame.RightVector * side * 0.8, 0.55)
	end
end

local function onBeat(data)
	burst(data.Caster, 1)
end

-- ----------------------------------------------------------------------- LMB Note Shot

type Flight = { Note: Note, Origin: Vector3, Dir: Vector3, Speed: number, Range: number, Start: number, Born: number, NextTrail: number, Head: Vector3 }
local flights: { [any]: Flight } = {}

local function noteSpawned(data): boolean
	if data.AbilityId ~= "NoteShot" then
		return false
	end
	local big = data.Style == "OnBeat"
	local dir = flat(data.Direction)
	local origin = ground(data.Origin or Vector3.zero, Config.Combat.ProjectileHeight)
	local note = newNote(if big then Color3.fromRGB(255, 90, 210) else MAGENTA, PINK, NOTE_SIZE * (if big then 1.18 else 1), true)
	flights[data.Id] = {
		Note = note,
		Origin = origin,
		Dir = dir,
		Speed = data.Speed or 46,
		Range = data.Range or 34,
		Start = data.StartTime or workspace:GetServerTimeNow(),
		Born = os.clock(),
		NextTrail = 0,
		Head = origin,
	}
	placeNote(note, origin, 0)
	if big then
		ToonFx.Core(origin, PINK, 1.4, 0.18)
	end
	return true
end

local function stepFlights()
	if next(flights) == nil then
		return
	end
	local now = workspace:GetServerTimeNow()
	for id, f in flights do
		local elapsed = now - f.Start
		local travelled = math.clamp(elapsed * f.Speed, 0, f.Range)
		local head = f.Origin + f.Dir * travelled
		f.Head = head
		if f.Note.Parts[1].Parent then
			placeNote(f.Note, head, 0.28 * math.sin((os.clock() - f.Born) * 9))
		end
		if os.clock() >= f.NextTrail then
			f.NextTrail = os.clock() + TRAIL_EVERY
			sparkle(head - f.Dir * 0.6)
		end
		if elapsed > f.Range / math.max(f.Speed, 0.01) + 2 then -- an end event lost: let it fade
			flights[id] = nil
			fadeNote(f.Note, 0.18)
		end
	end
end

local function noteEnded(data): boolean
	local f = flights[data.Id]
	if not f then
		return false
	end
	flights[data.Id] = nil
	if data.Reason == "Hit" or data.Reason == "Cancelled" then
		destroyNote(f.Note)
	else
		fadeNote(f.Note, 0.18)
	end
	return true
end

-- The note's strike (Godot's lyra_note_hit), drawn off the Damage event.
local function noteHit(data)
	if data.AbilityId ~= "NoteShot" then
		return
	end
	local root = rootOf(data.Target)
	if not root then
		return
	end
	local sourceRoot = rootOf(data.Source)
	local from = flat((if sourceRoot then sourceRoot.Position else root.Position - facingOf(root)) - root.Position)
	local at = root.Position + from * 0.7 + UP * 0.6
	ToonFx.Core(at, MAGENTA, 1.6, 0.16)
	ToonFx.Sparks(at, MAGENTA, 6, 2.6, 0.28, -from, 50)
	ToonFx.Starburst(ground(root.Position, 0.1), PINK, 1.6, 0.25, 6)
	flash(data.Target, MAGENTA)
end

-- The healing note: a cyan glyph arcing (2.4 studs high) from the struck enemy to the ally.
local function noteBounce(data)
	local target = data.Target
	local targetRoot = rootOf(target)
	if not targetRoot then
		return
	end
	local from = ground(data.From or targetRoot.Position, Config.Combat.ProjectileHeight)
	local life = math.max(data.FlightTime or 0.25, 0.08)
	local note = newNote(CYAN, WHITE, NOTE_SIZE * (if data.OnBeat then 1.15 else 1), true)
	local born = os.clock()
	local nextTrail = 0
	placeNote(note, from, 0)
	everyFrame(function()
		local u = (os.clock() - born) / life
		if not note.Parts[1].Parent then
			return false
		end
		if u >= 1 or not targetRoot.Parent then
			destroyNote(note)
			if u >= 1 and targetRoot.Parent then
				healPop(target, 1)
				flash(target, CYAN)
			end
			return false
		end
		local to = ground(targetRoot.Position, 3.3)
		local p = from:Lerp(to, u) + UP * 2.4 * 4 * u * (1 - u)
		placeNote(note, p, 0.28 * math.sin(u * life * 9))
		if os.clock() >= nextTrail then
			nextTrail = os.clock() + TRAIL_EVERY
			sparkle(p, CYAN)
		end
		return true
	end)
	for _, p in note.Parts do
		Debris:AddItem(p, life + 2)
	end
end

-- ----------------------------------------------------------------------- RMB Chorus

type Aura = { Stop: () -> (), Radius: number }
local auras: { [Model]: Aura } = {}
type Song = { Until: number, Stop: () -> () }
local songs: { [Model]: Song } = {}

local function chorusEnded(caster: any)
	local aura = auras[caster]
	if aura then
		auras[caster] = nil
		aura.Stop()
	end
end

-- Her song: the reach ring on the floor (Chorus.Radius) turning slowly, and three notes orbiting her.
local function chorusStarted(data)
	local caster = data.Caster
	local root = rootOf(caster)
	if not root then
		return
	end
	chorusEnded(caster)
	local radius = data.Radius or 9
	local hold = math.max((data.Duration or 3) - 0.1, 0.2)
	local reach = ToonFx.NewRing(math.clamp(math.floor(radius * 3), 20, 36), MAGENTA, 0.6)
	local inner = ToonFx.NewRing(16, PINK, 0.5)
	local notes = {}
	for i = 1, 3 do
		notes[i] = newNote(if i == 2 then CYAN else MAGENTA, PINK, 0.85, false)
	end
	local born = os.clock()
	local stopped = false
	local function stop()
		if stopped then
			return
		end
		stopped = true
		for _, p in reach do
			fadeOut(p, 0.35)
		end
		for _, p in inner do
			fadeOut(p, 0.35)
		end
		for _, note in notes do
			for _, p in note.Parts do
				shrinkAway(p, 0.3)
			end
		end
	end
	local aura: Aura = { Stop = stop, Radius = radius }
	auras[caster] = aura
	ToonFx.Shockwave(ground(root.Position, 0.1), PINK, radius * 2, 0.4, 0.5)
	everyFrame(function()
		if stopped then
			return false
		end
		local age = os.clock() - born
		if age >= hold or not root.Parent then
			if auras[caster] == aura then
				auras[caster] = nil
			end
			stop()
			return false
		end
		local feet = ground(root.Position, 0.1)
		local swell = math.min(age / 0.2, 1)
		ToonFx.PlaceRing(reach, feet, radius * (0.6 + 0.4 * swell), 0.28, age * 0.4)
		ToonFx.PlaceRing(inner, ground(root.Position, 0.16), 2.4 + 0.2 * math.sin(age * 8), 0.2, -age * 1.5)
		for i, note in notes do
			local a = age * 2.2 + (i - 1) * math.pi * 2 / 3
			local at = root.Position + Vector3.new(math.cos(a) * 2.3, 1.4 + 0.35 * math.sin(age * 5 + i), math.sin(a) * 2.3)
			placeNote(note, at, 0.3 * math.sin(age * 6 + i))
		end
		return true
	end)
	for _, p in reach do
		Debris:AddItem(p, hold + 1)
	end
	for _, p in inner do
		Debris:AddItem(p, hold + 1)
	end
	for _, note in notes do
		for _, p in note.Parts do
			Debris:AddItem(p, hold + 1)
		end
	end
end

-- The song round an ally while the Chorus keeps healing them: two small notes circling, refreshed each tick.
local function song(ally: Model)
	local entry = songs[ally]
	if entry then
		entry.Until = os.clock() + 0.7
		return
	end
	local root = rootOf(ally)
	if not root then
		return
	end
	local notes = { newNote(MAGENTA, PINK, 0.6, false), newNote(CYAN, PINK, 0.6, false) }
	local stopped = false
	local born = os.clock()
	local mine: Song
	mine = {
		Until = os.clock() + 0.7,
		Stop = function()
			if stopped then
				return
			end
			stopped = true
			if songs[ally] == mine then
				songs[ally] = nil
			end
			for _, note in notes do
				for _, p in note.Parts do
					shrinkAway(p, 0.25)
				end
			end
		end,
	}
	songs[ally] = mine
	everyFrame(function()
		if stopped then
			return false
		end
		if os.clock() >= mine.Until or not root.Parent then
			mine.Stop()
			return false
		end
		local age = os.clock() - born
		for i, note in notes do
			local a = age * 3 + (i - 1) * math.pi
			placeNote(note, root.Position + Vector3.new(math.cos(a) * 1.6, 2.6 + 0.25 * math.sin(age * 6 + i), math.sin(a) * 1.6), 0.3 * math.sin(age * 7))
		end
		return true
	end)
end

local function chorusTick(data)
	local caster = data.Caster
	local casterRoot = rootOf(caster)
	local at = data.Position or (if casterRoot then casterRoot.Position else nil)
	if typeof(at) == "Vector3" then
		local aura = auras[caster]
		ToonFx.Shockwave(ground(at, 0.1), MAGENTA, (if aura then aura.Radius else 9) * 2, 0.45, 0.4)
	end
	for _, ally in data.Healed or {} do
		if rootOf(ally) then
			healPop(ally, 0.7)
			if ally ~= caster then
				song(ally)
			end
		end
	end
end

-- ----------------------------------------------------------------------- Q Crescendo

type Coat = { Stop: () -> () }
local coats: { [Model]: Coat } = {}

local function crescendoEnded(target: any)
	local coat = coats[target]
	if coat then
		coats[target] = nil
		coat.Stop()
	end
end

-- The equaliser coat: eight bars round the feet bouncing like a level meter, a cyan glow, and sparkles off
-- them while they run.
local function coat(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	crescendoEnded(target)
	local bars = {}
	for i = 1, 8 do
		bars[i] = part({ Name = "LyraEqBar", Color = if i % 2 == 0 then CYAN else MAGENTA, Size = Vector3.new(0.32, 0.4, 0.32) })
		Debris:AddItem(bars[i], duration + 1)
	end
	setGlow(target, "LyraCrescendo", CYAN, 0.75, MAGENTA)
	burst(target, 0.65)
	local born = os.clock()
	local last = root.Position
	local nextTrail = 0
	local stopped = false
	local mine: Coat
	mine = {
		Stop = function()
			if stopped then
				return
			end
			stopped = true
			if coats[target] == mine then
				coats[target] = nil
			end
			setGlow(target, "LyraCrescendo", nil)
			for _, bar in bars do
				shrinkAway(bar, 0.25)
			end
		end,
	}
	coats[target] = mine
	everyFrame(function()
		if stopped then
			return false
		end
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			mine.Stop()
			return false
		end
		local spin = age * 1.2
		for i, bar in bars do
			local a = spin + (i - 1) * math.pi / 4
			local h = 0.35 + 1.4 * math.abs(math.sin(age * 7 + i * 1.3))
			bar.Size = Vector3.new(0.32, h, 0.32)
			bar.CFrame = CFrame.new(ground(root.Position + Vector3.new(math.cos(a), 0, math.sin(a)) * 1.8, h / 2 + 0.05)) * CFrame.Angles(0, -a, 0)
		end
		local moved = Vector3.new(root.Position.X - last.X, 0, root.Position.Z - last.Z)
		last = root.Position
		if os.clock() >= nextTrail and moved.Magnitude > 0.12 then
			nextTrail = os.clock() + 0.08
			sparkle(ground(root.Position, 2.2) - moved.Unit * 1.2)
		end
		return true
	end)
end

local function crescendoStarted(data)
	local caster = data.Caster
	local target = data.Target
	local targetRoot = rootOf(target)
	if not targetRoot then
		return
	end
	local casterRoot = rootOf(caster)
	local duration = data.Duration or 3
	local delay = 0
	if casterRoot and caster ~= target then
		-- the send: a cyan bolt from her hand to them
		delay = 0.2
		local from = handOf(casterRoot)
		local bolt = part({ Name = "LyraSend", Shape = Enum.PartType.Ball, Color = CYAN, Size = Vector3.one * 0.7, Position = from })
		local a0 = Instance.new("Attachment")
		a0.Position = Vector3.new(0, 0.3, 0)
		a0.Parent = bolt
		local a1 = Instance.new("Attachment")
		a1.Position = Vector3.new(0, -0.3, 0)
		a1.Parent = bolt
		local trail = Instance.new("Trail")
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Color = ColorSequence.new(CYAN, MAGENTA)
		trail.Transparency = NumberSequence.new(0, 1)
		trail.Lifetime = 0.18
		trail.LightEmission = 1
		trail.FaceCamera = true
		trail.Parent = bolt
		Debris:AddItem(bolt, 1)
		ToonFx.Core(from, CYAN, 1.2, 0.15)
		local born = os.clock()
		everyFrame(function()
			local u = (os.clock() - born) / delay
			if not bolt.Parent then
				return false
			end
			if u >= 1 or not targetRoot.Parent then
				bolt.Transparency = 1
				trail.Enabled = false
				if targetRoot.Parent then
					ToonFx.Core(targetRoot.Position + UP * 1, CYAN, 1.8, 0.2)
				end
				return false
			end
			local to = targetRoot.Position + UP * 1
			bolt.Position = from:Lerp(to, u) + UP * 1.2 * math.sin(u * math.pi)
			return true
		end)
	end
	task.delay(delay, function()
		if rootOf(target) then
			coat(target, math.max(duration - delay - 0.1, 0.2))
		end
	end)
end

-- ----------------------------------------------------------------------- E Discord

local slows: { [Model]: Coat } = {}

local function slowEnded(target: any)
	local entry = slows[target]
	if entry then
		slows[target] = nil
		entry.Stop()
	end
end

-- The slow coat: a broken plum ring dragging round the feet, a plum tint.
local function slowCoat(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	slowEnded(target)
	local shards = {}
	for i = 1, 6 do
		shards[i] = part({
			Name = "LyraDiscordShard",
			Material = if i % 2 == 0 then Enum.Material.SmoothPlastic else Enum.Material.Neon,
			Color = if i % 2 == 0 then PLUM else MAGENTA,
			Size = Vector3.new(0.22, 0.18, 1.0),
		})
		Debris:AddItem(shards[i], duration + 1)
	end
	setGlow(target, "LyraDiscord", PLUM, 0.65, MAGENTA)
	local born = os.clock()
	local stopped = false
	local mine: Coat
	mine = {
		Stop = function()
			if stopped then
				return
			end
			stopped = true
			if slows[target] == mine then
				slows[target] = nil
			end
			setGlow(target, "LyraDiscord", nil)
			for _, s in shards do
				shrinkAway(s, 0.3)
			end
		end,
	}
	slows[target] = mine
	everyFrame(function()
		if stopped then
			return false
		end
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			mine.Stop()
			return false
		end
		for i, s in shards do
			-- uneven gaps and a stuttering spin: the dissonance
			local a = (i - 1) * math.pi / 3 + 0.25 * math.sin(i * 2.1) + age * 0.8 + 0.12 * math.sin(age * 23 + i)
			local point = ground(root.Position, 0.25 + 0.08 * math.sin(age * 17 + i * 1.7)) + Vector3.new(math.cos(a), 0, math.sin(a)) * 1.5
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			s.CFrame = CFrame.lookAt(point, point + tangent) * CFrame.Angles(0, 0, math.rad(if i % 2 == 0 then 20 else -20))
		end
		return true
	end)
end

-- The wind-up: a ring of neon closing on the lyre over the cast, then a spark.
local function discordWind(data)
	local root = rootOf(data.Caster)
	if not root then
		return
	end
	local life = math.max(data.Duration or 0.2, 0.1)
	local ring = ToonFx.NewRing(10, MAGENTA, 0.1)
	for _, p in ring do
		Debris:AddItem(p, life + 0.5)
	end
	local born = os.clock()
	everyFrame(function()
		local u = (os.clock() - born) / life
		if u >= 1 or not root.Parent then
			for _, p in ring do
				p:Destroy()
			end
			if root.Parent then
				ToonFx.Core(handOf(root), PINK, 1.3, 0.15)
			end
			return false
		end
		ToonFx.PlaceRing(ring, handOf(root), 1.6 * (1 - u) + 0.25, 0.22, u * 6)
		return true
	end)
	ToonFx.Sparks(handOf(root), PLUM, 4, 1.5, life, -facingOf(root), 60)
end

-- One jagged sound-wave arc spreading across the cone.
local function waveArc(origin: Vector3, dir: Vector3, range: number, angle: number, color: Color3, life: number)
	local count = math.clamp(math.floor(angle / 9), 6, 12)
	local segments = {}
	for i = 1, count do
		segments[i] = part({ Name = "LyraDiscordWave", Color = color, Size = TINY })
		Debris:AddItem(segments[i], life + 0.3)
	end
	local base = math.atan2(dir.Z, dir.X)
	local half = math.rad(angle) / 2
	local born = os.clock()
	everyFrame(function()
		local u = (os.clock() - born) / life
		if u >= 1 then
			for _, s in segments do
				s:Destroy()
			end
			return false
		end
		local r = 1.2 + (range - 1.2) * (1 - (1 - u) ^ 2)
		local length = 2 * r * half / count * 1.25
		for i, s in segments do
			local a = base - half + (i - 0.5) / count * half * 2
			local point = origin + Vector3.new(math.cos(a), 0, math.sin(a)) * r
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			-- alternate segments kink up and down: a zigzag, not a smooth crescent
			s.CFrame = CFrame.lookAt(point, point + tangent) * CFrame.Angles(math.rad(if i % 2 == 0 then 28 else -28), 0, 0)
			s.Size = Vector3.new(0.3 * (1 - u) + 0.05, 0.3 * (1 - u) + 0.05, length)
			s.Transparency = u * 0.8
		end
		return true
	end)
end

local function discordCone(data): boolean
	if data.AbilityId ~= "Discord" then
		return false
	end
	local casterRoot = rootOf(data.Caster)
	local origin: Vector3 = data.Origin or (if casterRoot then casterRoot.Position else Vector3.zero)
	local dir = flat(data.Direction)
	local range = data.Range or 10
	local angle = data.Angle or 70
	local at = ground(origin, 1.3)
	waveArc(at, dir, range, angle, MAGENTA, 0.28)
	task.delay(0.05, waveArc, at, dir, range * 0.92, angle, PINK, 0.26)
	task.delay(0.1, waveArc, at, dir, range * 0.85, angle, INDIGO, 0.24)
	ToonFx.Slash(ground(origin, 1.2), dir, range, angle, MAGENTA, 0.25)
	GlowFx.Slash(ground(origin, 1.2), dir, range, angle, MAGENTA, PLUM)
	ToonFx.Core(ground(origin, 1.3) + dir * 1.2, PINK, 1.6, 0.15)
	shake(ground(origin) + dir * 5, 0.18, 0.15)
	local definition = AbilityDefinitions.Discord
	local slow = (definition and definition.Discord and definition.Discord.Duration) or 1.5
	for _, target in data.Hits or {} do
		local root = rootOf(target)
		if root then
			local from = flat(root.Position - origin)
			ToonFx.Core(root.Position + UP * 0.5, MAGENTA, 1.7, 0.18)
			ToonFx.Sparks(root.Position + UP * 0.5, PLUM, 4, 2.4, 0.3, from, 45)
			ToonFx.Sparks(root.Position + UP * 0.5, MAGENTA, 4, 2.8, 0.3, from, 45)
			flash(target, MAGENTA)
			slowCoat(target, math.max(slow - 0.3, 0.2))
		end
	end
	return true
end

-- ----------------------------------------------------------------------- R Grand Finale

local channels: { [Model]: { Stop: (fast: boolean) -> () } } = {}

-- The channel: four spotlights closing in round her, a ring rising up her body and the lyre's glow growing
-- over the head, all over the cast's Duration.
local function finaleChannel(data)
	local caster = data.Caster
	local root = rootOf(caster)
	if not root then
		return
	end
	local old = channels[caster]
	if old then
		old.Stop(true)
	end
	local life = math.max(data.Duration or 1.5, 0.2)
	local lights = {}
	for i = 1, 4 do
		lights[i] = part({
			Name = "LyraSpotlight",
			Shape = Enum.PartType.Cylinder,
			Color = if i % 2 == 0 then CYAN else MAGENTA,
			Transparency = 1,
			Size = Vector3.new(14, 1.4, 1.4),
		})
	end
	local ring = ToonFx.NewRing(16, PINK, 0.3)
	local glow = part({ Name = "LyraLyreGlow", Shape = Enum.PartType.Ball, Color = PINK, Size = Vector3.one * 0.3 })
	local all = { glow }
	for _, p in lights do
		table.insert(all, p)
	end
	for _, p in ring do
		table.insert(all, p)
	end
	for _, p in all do
		Debris:AddItem(p, life + 2)
	end
	local born = os.clock()
	local stopped = false
	local entry
	entry = {
		Stop = function(fast: boolean)
			if stopped then
				return
			end
			stopped = true
			if channels[caster] == entry then
				channels[caster] = nil
			end
			for _, p in all do
				if p.Parent then
					if fast then
						shrinkAway(p, 0.12)
					else
						fadeOut(p, 0.2)
					end
				end
			end
		end,
	}
	channels[caster] = entry
	everyFrame(function()
		if stopped then
			return false
		end
		local age = os.clock() - born
		if not root.Parent or age >= life + 0.6 then
			entry.Stop(true)
			return false
		end
		local u = math.clamp(age / life, 0, 1)
		local feet = ground(root.Position)
		for i, light in lights do
			local a = (i - 1) * math.pi / 2 + u * math.pi * 0.75
			local r = 5.5 * (1 - u) + 1.2
			local base = feet + Vector3.new(math.cos(a), 0, math.sin(a)) * r
			-- a column of light leaning in toward her
			local top = base + UP * 14 + (feet - base) * 0.25
			light.CFrame = CFrame.lookAt((base + top) / 2, top) * CFrame.Angles(0, math.rad(90), 0)
			light.Transparency = 0.9 - 0.35 * u
			light.Size = Vector3.new(14, 1.4 - 0.5 * u, 1.4 - 0.5 * u)
		end
		ToonFx.PlaceRing(ring, ground(root.Position, 0.2 + 3.6 * u), 2.4 - 0.8 * u, 0.25, age * 3)
		glow.Size = Vector3.one * (0.3 + 1.2 * u + 0.15 * math.sin(age * 20))
		glow.CFrame = CFrame.new(root.Position + UP * (3.2 + 0.4 * u))
		if rng:NextNumber() < 0.25 then
			sparkle(root.Position + UP * rng:NextNumber(0, 3) + Vector3.new(rng:NextNumber(-2, 2), 0, rng:NextNumber(-2, 2)))
		end
		return true
	end)
end

local function channelBroken(model: any)
	local entry = channels[model]
	if entry then
		entry.Stop(true)
	end
end

local shields: { [Model]: Coat } = {}

local function shieldEnded(target: any)
	local entry = shields[target]
	if entry then
		shields[target] = nil
		entry.Stop()
	end
end

-- The Finale's shield: a shimmering pink bubble round the ally until the shield runs out or breaks.
local function shieldCoat(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	shieldEnded(target)
	local bubble = part({
		Name = "LyraShield",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.ForceField,
		Color = MAGENTA,
		Size = Vector3.one * 0.5,
		CFrame = root.CFrame,
	})
	Debris:AddItem(bubble, duration + 1)
	tween(bubble, 0.25, { Size = Vector3.one * 6.2 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	setGlow(target, "LyraShield", PINK, 0.8, CYAN)
	local born = os.clock()
	local stopped = false
	local mine: Coat
	mine = {
		Stop = function()
			if stopped then
				return
			end
			stopped = true
			if shields[target] == mine then
				shields[target] = nil
			end
			setGlow(target, "LyraShield", nil)
			if bubble.Parent then
				ToonFx.Sparks(bubble.Position, PINK, 6, 2.5, 0.3)
				shrinkAway(bubble, 0.2)
			end
		end,
	}
	shields[target] = mine
	everyFrame(function()
		if stopped then
			return false
		end
		local age = os.clock() - born
		local shield = target:GetAttribute("Shield")
		local broken = typeof(shield) == "number" and shield <= 0 and age > 0.3
		if age >= duration or broken or not root.Parent then
			mine.Stop()
			return false
		end
		bubble.CFrame = CFrame.new(root.Position) * CFrame.Angles(0, age * 0.8, 0)
		return true
	end)
end

local function finaleBlast(data)
	local caster = data.Caster
	local casterRoot = rootOf(caster)
	local at = ground(data.Position or (if casterRoot then casterRoot.Position else Vector3.zero), 0.1)
	if caster then
		local entry = channels[caster]
		if entry then
			entry.Stop(false)
		end
	end
	local radius = data.Radius or 15
	local big = data.OnBeat == true
	ToonFx.Shockwave(at, MAGENTA, radius * 2, 0.6, 1.1)
	task.delay(0.1, ToonFx.Shockwave, at, CYAN, radius * 1.6, 0.5, 0.7)
	task.delay(0.2, ToonFx.Shockwave, at, PINK, radius * 1.1, 0.45, 0.5)
	GlowFx.Nova(at + UP * 1, MAGENTA, radius * 0.6, PLUM)
	ToonFx.Starburst(at, PINK, radius * 0.6, 0.45, 12)
	ToonFx.Core(at + UP * 2, WHITE, if big then 5 else 4, 0.3)
	local wash = disk(ground(at, 0.06), radius, MAGENTA, 0.55)
	fadeOut(wash, 0.5)
	-- the song thrown out: notes flying from her to the edge of the blast
	local count = if big then 12 else 9
	for i = 1, count do
		local a = (i - 1) / count * math.pi * 2 + rng:NextNumber(-0.15, 0.15)
		local out = Vector3.new(math.cos(a), 0, math.sin(a))
		floatNote(at + UP * 2.2 + out * 1.2, if i % 2 == 0 then CYAN else MAGENTA, 1.0, out * radius * 0.75 + UP * 1.5, 0.7)
	end
	shake(at, 0.45, 0.35)
	local definition = AbilityDefinitions.GrandFinale
	local fin = (definition and definition.Finale) or {}
	for _, ally in data.Healed or {} do
		healPop(ally, 1)
	end
	for _, ally in data.Shielded or {} do
		if rootOf(ally) then
			shieldCoat(ally, math.max((fin.ShieldDuration or 4) - 0.4, 0.3))
		end
	end
	for _, enemy in data.Knocked or {} do
		local root = rootOf(enemy)
		if root then
			local away = flat(root.Position - at)
			local distance = Vector3.new(root.Position.X - at.X, 0, root.Position.Z - at.Z).Magnitude
			task.delay(math.clamp(distance / 40, 0, 0.3), function()
				local r = rootOf(enemy)
				if not r then
					return
				end
				ToonFx.Core(r.Position + UP * 0.5, MAGENTA, 1.8, 0.18)
				ToonFx.Sparks(r.Position + UP * 0.5, MAGENTA, 7, 3.2, 0.3, away, 35)
				ToonFx.Puffs(ground(r.Position, 0.4), PLUM, 3, 1.2, 1, 0.4)
				flash(enemy, MAGENTA)
			end)
		end
	end
end

-- ----------------------------------------------------------------------- SPACE Waltz

-- A glowing ribbon head that runs a path (`path(u)` -> position) over `life`, trailing a ribbon.
local function ribbon(path: (number) -> Vector3, color: Color3, life: number)
	local head = part({ Name = "LyraRibbon", Shape = Enum.PartType.Ball, Color = color, Size = Vector3.one * 0.55, Position = path(0) })
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.35, 0)
	a0.Parent = head
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.35, 0)
	a1.Parent = head
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(ToonFx.Lighten(color, 0.4), color)
	trail.Transparency = NumberSequence.new(0, 1)
	trail.Lifetime = 0.3
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.Parent = head
	Debris:AddItem(head, life + 1)
	local born = os.clock()
	everyFrame(function()
		local u = (os.clock() - born) / life
		if not head.Parent then
			return false
		end
		if u >= 1 then
			head.Position = path(1)
			head.Transparency = 1
			trail.Enabled = false
			return false
		end
		head.Position = path(u)
		return true
	end)
end

-- Her twirl: two ribbons spinning round her for `life`.
local function twirl(root: BasePart, life: number)
	for i = 1, 2 do
		local phase = (i - 1) * math.pi
		ribbon(function(u: number): Vector3
			local base = if root.Parent then root.Position else Vector3.zero
			local a = phase + u * math.pi * 4
			return base + Vector3.new(math.cos(a) * 1.4, 0.6 + 1.6 * u, math.sin(a) * 1.4)
		end, if i == 1 then MAGENTA else CYAN, life)
	end
end

local function waltzSwap(data)
	local from: Vector3 = data.From or Vector3.zero
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.18
	local root = rootOf(data.Caster)
	if root then
		twirl(root, math.max(startup, 0.1))
	end
	local partnerRoot = rootOf(data.Partner)
	if partnerRoot then
		ToonFx.Shockwave(ground(partnerRoot.Position, 0.1), CYAN, 3.5, math.max(startup, 0.15), 0.35)
	end
	-- the exchange lands with the server's teleport: two ribbons cross between them along opposite arcs
	task.delay(math.max(startup - 1 / 30, 0), function()
		local a = ground(from, 1.6)
		local b = ground(to, 1.6)
		local side = flat(b - a):Cross(UP)
		local bulge = math.clamp((b - a).Magnitude * 0.18, 1, 3)
		ribbon(function(u: number): Vector3
			return a:Lerp(b, u) + side * bulge * math.sin(u * math.pi) + UP * 0.8 * math.sin(u * math.pi)
		end, MAGENTA, 0.22)
		ribbon(function(u: number): Vector3
			return b:Lerp(a, u) - side * bulge * math.sin(u * math.pi) + UP * 0.8 * math.sin(u * math.pi)
		end, CYAN, 0.22)
		for _, p in { ground(from, 0.1), ground(to, 0.1) } do
			ToonFx.Shockwave(p, PINK, 5, 0.35, 0.5)
			ToonFx.Starburst(p, MAGENTA, 2, 0.28, 6)
		end
		task.delay(0.2, function()
			for i, p in { ground(from, 2.6), ground(to, 2.6) } do
				floatNote(p, if i == 1 then CYAN else MAGENTA, 0.75, UP * 1.8, 0.5)
			end
		end)
	end)
end

local function waltzSwapped(data)
	if data.Cancelled then
		local root = rootOf(data.Caster)
		if root then
			ToonFx.Puffs(ground(root.Position, 0.6), PLUM, 4, 1.4, 1.1, 0.45)
		end
		return
	end
	for _, model in { data.Caster, data.Partner } do
		local root = rootOf(model)
		if root then
			ToonFx.Core(root.Position + UP * 0.6, PINK, 1.6, 0.18)
			flash(model, if model == data.Caster then MAGENTA else CYAN)
		end
	end
end

-- The plain Waltz dash: two ribbons spiralling along the path as she dances there.
local function waltzDash(data)
	local from: Vector3 = data.From or Vector3.zero
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.05
	local life = math.max(data.Duration or 0.2, 0.1)
	local root = rootOf(data.Caster)
	task.delay(math.max(startup - 1 / 30, 0), function()
		local a = ground(from, 1.4)
		local b = ground(to, 1.4)
		local side = flat(b - a):Cross(UP)
		for i = 1, 2 do
			local phase = (i - 1) * math.pi
			ribbon(function(u: number): Vector3
				local base = if root and root.Parent and u < 1 then ground(root.Position, 1.4) else a:Lerp(b, u)
				local s = math.sin(phase + u * math.pi * 4)
				local c = math.cos(phase + u * math.pi * 4)
				return base + side * s * 1.3 + UP * c * 0.8
			end, if i == 1 then MAGENTA else CYAN, life + 0.05)
		end
		ToonFx.Shockwave(ground(from, 0.1), PINK, 3.5, 0.3, 0.4)
		task.delay(life, function()
			ToonFx.Starburst(ground(to, 0.1), MAGENTA, 1.8, 0.25, 6)
			floatNote(ground(to, 2.6), CYAN, 0.7, UP * 1.6, 0.45)
		end)
	end)
end

-- ----------------------------------------------------------------------- events

function LyraFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if kind == "CastStarted" then
		if isLyra(data.Caster) then
			if data.AbilityId == "GrandFinale" then
				finaleChannel(data)
			elseif data.AbilityId == "Discord" then
				discordWind(data)
			end
		end
		return false -- the generic cast bar / telegraph still draws
	elseif kind == "OnBeat" then
		onBeat(data)
		return true
	elseif kind == "ProjectileSpawned" then
		return noteSpawned(data)
	elseif kind == "ProjectileEnded" then
		return noteEnded(data)
	elseif kind == "Damage" then
		noteHit(data)
		return false -- the damage numbers still show
	elseif kind == "NoteBounce" then
		noteBounce(data)
		return true
	elseif kind == "ChorusStarted" then
		chorusStarted(data)
		return true
	elseif kind == "ChorusTick" then
		chorusTick(data)
		return true
	elseif kind == "ChorusEnded" then
		chorusEnded(data.Caster)
		return true
	elseif kind == "CrescendoStarted" then
		crescendoStarted(data)
		return true
	elseif kind == "CrescendoEnded" then
		crescendoEnded(data.Target)
		return true
	elseif kind == "ConeStrike" then
		return discordCone(data)
	elseif kind == "FinaleBlast" then
		finaleBlast(data)
		return true
	elseif kind == "WaltzSwap" then
		waltzSwap(data)
		return true
	elseif kind == "WaltzSwapped" then
		waltzSwapped(data)
		return true
	elseif kind == "Dash" then
		if data.AbilityId == "Waltz" then
			waltzDash(data)
			return true
		end
	elseif kind == "Interrupted" or kind == "CastCancelled" then
		channelBroken(data.Target)
		return false
	elseif kind == "Death" then
		local target = data.Target
		if target then
			slowEnded(target)
			shieldEnded(target)
			crescendoEnded(target)
			local s = songs[target]
			if s then
				s.Stop()
			end
			chorusEnded(target)
			channelBroken(target)
			if rings[target] then
				dropRing(target)
			end
		end
		return false
	end
	return false
end

local tempoWarned = false

function LyraFx.Start()
	RunService:BindToRenderStep("LyraFx", Enum.RenderPriority.Camera.Value + 6, function(dt: number)
		local ok, err = pcall(stepTempo)
		if not ok and not tempoWarned then
			tempoWarned = true
			warn("[LyraFx] tempo ring:", err)
		end
		pcall(stepFlights)
		for i = #jobs, 1, -1 do
			local fine, keep = pcall(jobs[i], dt)
			if not fine or not keep then
				table.remove(jobs, i)
			end
		end
		-- camera shake (after the camera has placed itself this frame)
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
	end)
end

return LyraFx
