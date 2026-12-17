-- Oren's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/oren_fx.gd; the beats, timings and colours follow it).
-- Sumi-e: everything is a brush stroke (ribbons painted head-first, drying from the tail), ink drops that
-- splash and pool on the floor, paper-white cut flashes and vermilion seals.
--   LMB  ConeStrike: #1 a horizontal cut, #2 the reverse cut, #3 an overhead stroke; hits get an ink splash
--        (bigger + vermilion burst + shake on #3)
--   Ink strokes ride the enemies (InkStroke events): 1 -> 2 -> 3 marks orbiting them, all igniting vermilion at
--        3, drying away when they lapse or are sealed
--   RMB  CounterStarted: an ink ensō painted round his feet for the stance; Countered: the clash;
--        Riposte: the dash stroke + the cut on the attacker
--   Q    Dash: the lunge stroke along the path + an ink copy of him left where he started (bursting on the
--        recast's return stroke or when the window ends); LungeCut: a cut on each enemy he passes
--   E    Sealed: a vermilion stamp coming down on the target, its print on the floor, a brand while stunned
--   R    CastStarted: the iai wind-up (ink ring closing in, a vermilion gather); FinalStarted: he vanishes in
--        ink; FinalFlicker: a dash stroke + a cut left hanging on each target; FinalCompleted: the cuts land,
--        a glyph is painted round where he stands, he reappears
--   SPACE Dash: he melts into ink, a thin stroke to where he re-forms from a rising column; InkPool: the pool
--   Stunned (from Oren): orbiting tomoe drops; Slowed (from Oren): an ink coat at the feet + a dark glow.
-- Not ported: the Godot kit poses his model's right arm and brush-sword every frame (combo cuts, guard, lunge,
-- point, iai draw); Roblox characters are animated rigs, so the strokes carry the motion instead.
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local OrenFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local FPS = 30
local HIT_BACK = 0.66 -- hit splashes sit this far in front of the enemy, toward the cut
local VERMILION = Color3.new(1, 0.36, 0.15)
local PAPER = Color3.new(1, 0.97, 0.9)
local INK = Color3.new(0.05, 0.06, 0.09)
local INK_SHEEN = Color3.new(0.5, 0.56, 0.7) -- the wet highlight on ink (the slow's glow outline)
local TINY = Vector3.one * 0.05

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

local function isOren(model: any): boolean
	return typeof(model) == "Instance" and model:GetAttribute("ChampionId") == "Oren"
end

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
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
	if not p.Parent then
		return
	end
	tween(p, time, { Transparency = 1 })
	Debris:AddItem(p, time)
end

local function flash(model: any, color: Color3)
	if typeof(model) == "Instance" and model:IsA("Model") and model.Parent then
		HighlightController.Flash(model, color)
	end
end

local function setGlow(model: any, key: string, fill: Color3?, fillTransparency: number?, outline: Color3?)
	if typeof(model) == "Instance" and model:IsA("Model") then
		HighlightController.SetGlow(model, key, fill, fillTransparency, outline)
	end
end

-- A flat disc on the floor.
local function disk(at: Vector3, radius: number, color: Color3, transparency: number, neon: boolean?): Part
	return part({
		Name = "OrenDisk",
		Shape = Enum.PartType.Cylinder,
		Material = if neon then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		Color = color,
		Transparency = transparency,
		Size = Vector3.new(0.05, radius * 2, radius * 2),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
	})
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

-- ----------------------------------------------------------------------- ink primitives

type Stroke = { Parts: { BasePart }, Dry: (time: number?) -> (), Dried: boolean }

-- A brush stroke along `points`: a ribbon of segments painted head-first over `Paint` seconds (heavy where the
-- brush lands, flicking thin at the end), held, then drying from the tail over `Dry` seconds. The ribbon's
-- width lies across the stroke in the plane whose normal is `Normal` (UP: a stroke on the floor). `Hold` nil
-- keeps it until the returned Dry() is called. `Core` adds a thin Neon line along its middle (a cut's flash).
local function stroke(points: { Vector3 }, opts: { [string]: any }): Stroke
	local width: number = opts.Width or 1
	local normal: Vector3 = opts.Normal or UP
	local color: Color3 = opts.Color or INK
	local paint: number = opts.Paint or 0.1
	local hold: number? = opts.Hold
	local dry: number = opts.Dry or 0.3
	local thickness: number = opts.Thickness or 0.1
	local core: Color3? = opts.Core
	local neon: boolean = opts.Neon == true
	local n = #points - 1
	local handle: Stroke = { Parts = {}, Dry = function() end, Dried = false }
	if n < 1 then
		return handle
	end
	local segments: { { Part: BasePart, Size: Vector3, Index: number } } = {}
	for i = 1, n do
		local a, b = points[i], points[i + 1]
		local along = b - a
		local length = along.Magnitude
		if length < 0.01 then
			continue
		end
		local u = (i - 0.5) / n
		local taper = (0.3 + 0.7 * math.sin(math.pi * math.min(u * 1.25 + 0.05, 1)) ^ 0.6) * (1.15 - 0.45 * u)
		local up = if math.abs(along.Unit:Dot(normal.Unit)) > 0.98 then (if math.abs(along.Unit.Y) > 0.9 then Vector3.xAxis else UP) else normal
		local frame = CFrame.lookAt((a + b) / 2, b, up)
		local size = Vector3.new(math.max(width * taper, 0.06), thickness, length * 1.2)
		local p = part({
			Name = "OrenStroke",
			Material = if neon then Enum.Material.Neon else Enum.Material.SmoothPlastic,
			Color = color,
			Size = Vector3.new(0.05, thickness, length * 1.2),
			CFrame = frame,
			Transparency = 1,
		})
		table.insert(segments, { Part = p, Size = size, Index = i })
		table.insert(handle.Parts, p)
		if core then
			local c = part({
				Name = "OrenStrokeCore",
				Color = core,
				Size = Vector3.new(0.05, thickness * 0.6, length * 1.2),
				CFrame = frame * CFrame.new(0, thickness * 0.55, 0),
				Transparency = 1,
			})
			table.insert(segments, { Part = c, Size = Vector3.new(math.max(size.X * 0.28, 0.05), thickness * 0.6, length * 1.2), Index = i })
			table.insert(handle.Parts, c)
		end
	end
	-- painted head-first
	for _, segment in segments do
		local at = paint * (segment.Index - 1) / n
		task.delay(at, function()
			if handle.Dried or not segment.Part.Parent then
				return
			end
			segment.Part.Transparency = 0
			tween(segment.Part, 0.06, { Size = segment.Size }, Enum.EasingStyle.Back)
		end)
	end
	local function dryOne(segment, time: number)
		local p = segment.Part
		if not p.Parent then
			return
		end
		tween(p, time, { Size = Vector3.new(0.05, segment.Size.Y, segment.Size.Z * 0.7), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		Debris:AddItem(p, time + 0.02)
	end
	-- drying from the tail (the first painted)
	handle.Dry = function(time: number?)
		if handle.Dried then
			return
		end
		handle.Dried = true
		local spread = time or dry
		for _, segment in segments do
			task.delay(spread * 0.6 * (segment.Index - 1) / n, dryOne, segment, math.max(spread * 0.4, 0.08))
		end
	end
	if hold then
		task.delay(paint + hold, function()
			handle.Dry()
		end)
	end
	-- a safety net: nothing lingers for ever if a Dry() call is lost
	for _, p in handle.Parts do
		Debris:AddItem(p, paint + (hold or 6) + dry + 1)
	end
	return handle
end

-- Points on an arc round `centre` in the plane spanned by `a` (angle 0) and `b` (angle 90°), radians.
local function arc(centre: Vector3, a: Vector3, b: Vector3, radius: number, from: number, to: number, count: number): { Vector3 }
	local out = {}
	for i = 0, count do
		local t = from + (to - from) * i / count
		table.insert(out, centre + (a * math.cos(t) + b * math.sin(t)) * radius)
	end
	return out
end

-- A straight-ish stroke from a to b, bowed by `bow` studs along `side`.
local function line(a: Vector3, b: Vector3, side: Vector3, bow: number, count: number): { Vector3 }
	local out = {}
	for i = 0, count do
		local t = i / count
		table.insert(out, a:Lerp(b, t) + side * bow * math.sin(math.pi * t))
	end
	return out
end

-- A wet ink blot on the floor: pops out, then fades.
local function splat(at: Vector3, radius: number, life: number)
	local blot = disk(ground(at, 0.03 + rng:NextNumber(0, 0.02)), radius * 0.3, INK, 0.05)
	tween(blot, 0.12, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Back)
	task.delay(life * 0.5, fadeOut, blot, life * 0.5)
end

-- Ink drops flung out from `at` in arcs (a cone round `direction` when given); each lands as a little blot.
local function splatter(at: Vector3, count: number, spread: number, life: number, direction: Vector3?)
	for _ = 1, count do
		local dir: Vector3
		if direction then
			local yaw = math.rad(rng:NextNumber(-50, 50))
			dir = (CFrame.lookAt(Vector3.zero, flat(direction)) * CFrame.Angles(0, yaw, 0)).LookVector
		else
			local a = rng:NextNumber(0, math.pi * 2)
			dir = Vector3.new(math.cos(a), 0, math.sin(a))
		end
		local size = rng:NextNumber(0.18, 0.42)
		local landing = ground(at + dir * spread * rng:NextNumber(0.4, 1), size * 0.3)
		local peak = (at + landing) / 2 + UP * rng:NextNumber(0.6, 1.8)
		local drop = part({
			Name = "OrenDrop",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.SmoothPlastic,
			Color = INK,
			Size = Vector3.one * size,
			CFrame = CFrame.new(at),
		})
		local up = life * 0.22
		local down = life * 0.22
		tween(drop, up, { CFrame = CFrame.new(peak) }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		task.delay(up, function()
			if drop.Parent then
				tween(drop, down, { CFrame = CFrame.new(landing) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			end
		end)
		task.delay(up + down, function()
			if drop.Parent then
				drop:Destroy()
				splat(landing, size * rng:NextNumber(0.9, 1.5), math.max(life - up - down, 0.2) + 0.4)
			end
		end)
		Debris:AddItem(drop, up + down + 0.1)
	end
end

-- A cut across a body: a diagonal stroke through `centre` (its plane faces `aim`) with a paper-white edge.
local function crossCut(centre: Vector3, aim: Vector3, size: number, hold: number?, lean: number?): Stroke
	local d = flat(aim)
	local side = d:Cross(UP)
	local tilt = lean or 1
	local a = centre + UP * size * 0.55 - side * size * 0.6 * tilt
	local b = centre - UP * size * 0.5 + side * size * 0.6 * tilt
	return stroke(line(a, b, UP, size * 0.12, 8), {
		Width = size * 0.32,
		Normal = d,
		Paint = 0.05,
		Hold = hold or 0.12,
		Dry = 0.25,
		Thickness = 0.16,
		Core = PAPER,
	})
end

-- ----------------------------------------------------------------------- LMB Brushstroke

local function coneStrike(data): boolean
	if data.AbilityId ~= "OrenBrushstroke" then
		return false
	end
	local step = math.clamp(data.ComboStep or 1, 1, 3)
	local dir = flat(data.Direction)
	local root = rootOf(data.Caster)
	local origin: Vector3 = if root then root.Position elseif typeof(data.Origin) == "Vector3" then data.Origin else Vector3.zero
	local range = data.Range or 6.5
	local right = dir:Cross(UP)
	local sweep = if step < 3 then 0.1 else 0.12
	local points: { Vector3 }
	local normal: Vector3
	if step == 1 then
		-- a horizontal cut, his left to his right
		points = arc(origin + UP * 0.2, dir, right, range * 0.62, math.rad(-75), math.rad(70), 12)
		normal = UP
	elseif step == 2 then
		-- the reverse cut, rising a little as it goes
		points = arc(origin + UP * 0.2, dir, right, range * 0.62, math.rad(70), math.rad(-75), 12)
		for i, p in points do
			points[i] = p + UP * (0.7 * i / #points - 0.2)
		end
		normal = (UP - right * 0.15).Unit
	else
		-- the overhead finisher, straight down in front of him
		points = arc(origin + UP * 0.6, UP, dir, range * 0.55, math.rad(-15), math.rad(125), 12)
		normal = right
	end
	stroke(points, {
		Width = if step == 3 then 1.25 else 0.9,
		Normal = normal,
		Paint = sweep,
		Hold = 0.12,
		Dry = 0.22,
		Thickness = 0.14,
		Core = PAPER,
	})
	-- the brush flicks drops off the end of the cut
	local tail = points[#points]
	splatter(tail, if step == 3 then 5 else 3, if step == 3 then 2.2 else 1.4, 0.45, if step == 3 then dir else (points[#points] - points[#points - 1]))
	if step == 3 then
		shake(ground(origin) + dir * 3, 0.12, 0.12)
	end
	for _, target in data.Hits or {} do
		local targetRoot = rootOf(target)
		if targetRoot then
			local to = flat(targetRoot.Position - origin)
			local at = targetRoot.Position - to * HIT_BACK
			ToonFx.Core(at, PAPER, if step == 3 then 1.8 else 1.2, 0.14)
			splatter(at, if step == 3 then 7 else 4, if step == 3 then 3 else 2, 0.5, to)
			if step == 3 then
				ToonFx.Starburst(ground(at, 0.1), VERMILION, 2.4, 0.3, 8)
				shake(ground(targetRoot.Position), 0.12, 0.12)
			end
		end
	end
	return true
end

-- ----------------------------------------------------------------------- the ink strokes riding enemies

type Marks = { Count: number, Hot: boolean, Parts: { BasePart }, Born: number }
local marks: { [Model]: Marks } = {}

local function newMark(hot: boolean): BasePart
	local p = part({
		Name = "OrenMark",
		Material = if hot then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		Color = if hot then VERMILION else INK,
		Size = TINY,
	})
	tween(p, 0.12, { Size = Vector3.new(0.42, 1.35, 0.16) }, Enum.EasingStyle.Back)
	return p
end

local function dryMark(p: BasePart)
	if not p.Parent then
		return
	end
	tween(p, 0.3, { Size = Vector3.new(0.05, 0.9, 0.05), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, 0.32)
end

local function clearMarks(target: any)
	local entry = marks[target]
	if not entry then
		return
	end
	marks[target] = nil
	for _, p in entry.Parts do
		dryMark(p)
	end
end

local function inkStroke(data)
	local target = data.Target
	if typeof(target) ~= "Instance" then
		return
	end
	local count = math.clamp(data.Count or 0, 0, 3)
	local root = rootOf(target)
	if count <= 0 or not root then
		clearMarks(target)
		return
	end
	local entry = marks[target]
	if not entry then
		entry = { Count = 0, Hot = false, Parts = {}, Born = os.clock() }
		marks[target] = entry
		local mine = entry
		local markRoot: BasePart = root
		everyFrame(function()
			if marks[target] ~= mine then
				return false
			end
			if not markRoot.Parent then
				clearMarks(target)
				return false
			end
			local age = os.clock() - mine.Born
			local n = #mine.Parts
			for k, p in mine.Parts do
				-- the marks orbit slowly at chest height, leaning like brush dashes
				local a = age * 1.1 + (k - 1) * math.pi * 2 / math.max(n, 1)
				local pos = markRoot.Position + Vector3.new(math.cos(a) * 1.7, 0.7 + 0.18 * math.sin(age * 3 + k), math.sin(a) * 1.7)
				local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
				p.CFrame = CFrame.lookAt(pos, pos + tangent) * CFrame.Angles(0, 0, math.rad(25))
			end
			return true
		end)
	end
	local hot = count >= 3
	if hot and not entry.Hot then
		-- the plain marks give way to the ignited set
		for _, p in entry.Parts do
			if p.Parent then
				p:Destroy()
			end
		end
		entry.Parts = {}
		for _ = 1, 3 do
			table.insert(entry.Parts, newMark(true))
		end
		entry.Hot = true
		ToonFx.Core(root.Position + UP * 0.7, VERMILION, 1.6, 0.18)
		flash(target, VERMILION)
	elseif not hot then
		if entry.Hot then
			for _, p in entry.Parts do
				dryMark(p)
			end
			entry.Parts = {}
			entry.Hot = false
		end
		while #entry.Parts < count do
			table.insert(entry.Parts, newMark(false))
		end
		while #entry.Parts > count do
			dryMark(table.remove(entry.Parts) :: BasePart)
		end
	end
	entry.Count = count
end

-- ----------------------------------------------------------------------- RMB Riposte

local stances: { [Model]: { Stroke: Stroke, Root: BasePart } } = {}

local function endStance(caster: any, time: number?)
	local stance = stances[caster]
	if not stance then
		return
	end
	stances[caster] = nil
	stance.Stroke.Dry(time or 0.2)
	setGlow(caster, "OrenGuard", nil)
end

-- Keeps a set of parts placed relative to a moving root (their offsets taken now) until `untilFn` says stop.
local function riding(parts: { BasePart }, root: BasePart, keep: () -> boolean)
	local base = CFrame.new(ground(root.Position)) * CFrame.lookAt(Vector3.zero, facingOf(root)).Rotation
	local offsets = {}
	for i, p in parts do
		offsets[i] = base:ToObjectSpace(p.CFrame)
	end
	everyFrame(function()
		if not root.Parent or not keep() then
			return false
		end
		local now = CFrame.new(ground(root.Position)) * CFrame.lookAt(Vector3.zero, facingOf(root)).Rotation
		local any = false
		for i, p in parts do
			if p.Parent then
				any = true
				p.CFrame = now * offsets[i]
			end
		end
		return any
	end)
end

local function counterStarted(data): boolean
	if data.AbilityId ~= "Riposte" then
		return false
	end
	local caster = data.Caster
	local root = rootOf(caster)
	if not root then
		return true
	end
	endStance(caster, 0.1)
	local duration = data.Duration or 0.6
	-- the ensō: one breath of the brush round his feet, the gap left open
	local facing = facingOf(root)
	local right = facing:Cross(UP)
	local centre = ground(root.Position, 0.06)
	local s = stroke(arc(centre, -right, facing, 2.5, math.rad(-20), math.rad(300), 22), {
		Width = 0.75,
		Paint = 0.14,
		Dry = 0.25,
		Thickness = 0.1,
	})
	stances[caster] = { Stroke = s, Root = root }
	local mine = stances[caster]
	riding(s.Parts, root, function()
		return true -- until its parts have dried away
	end)
	setGlow(caster, "OrenGuard", PAPER, 0.85, PAPER)
	task.delay(duration, function()
		if stances[caster] == mine then
			endStance(caster)
		end
	end)
	return true
end

local function countered(data): boolean
	if data.AbilityId ~= "Riposte" then
		return false
	end
	local caster = data.Target
	local root = rootOf(caster)
	if data.First == false or not root then
		return true
	end
	endStance(caster, 0.12)
	local attacker = rootOf(data.Attacker)
	local toward = if attacker then flat(attacker.Position - root.Position) else facingOf(root)
	local at = root.Position + toward * 1.4 + UP * 0.4
	-- the clash: a paper-white flash, ink thrown off the blade
	ToonFx.Core(at, PAPER, 2, 0.16)
	ToonFx.Starburst(ground(root.Position, 0.1) + toward * 1.4, PAPER, 2.6, 0.25, 10)
	splatter(at, 5, 2.4, 0.45, toward)
	if data.Attacker then
		flash(data.Attacker, PAPER)
	end
	shake(ground(root.Position), 0.2, 0.15)
	return true
end

local function riposte(data)
	if not data.InRange then
		return
	end
	local from: Vector3 = if typeof(data.From) == "Vector3" then data.From else Vector3.zero
	local to: Vector3 = if typeof(data.To) == "Vector3" then data.To else from
	local targetRoot = rootOf(data.Target)
	local aim = if targetRoot then targetRoot.Position - to else to - from
	if flat(to - from).Magnitude > 0.5 and (to - from).Magnitude > 0.5 then
		-- the dash: a quick stroke on the floor
		stroke(line(ground(from, 0.07), ground(to, 0.07), flat(to - from):Cross(UP), 0.25, 8), {
			Width = 1.0,
			Paint = 0.06,
			Hold = 0.15,
			Dry = 0.3,
			Core = PAPER,
		})
		splatter(ground(from, 0.5), 3, 1.5, 0.4, from - to)
	end
	local cutAt = if targetRoot then targetRoot.Position else to + flat(aim) * 2
	crossCut(cutAt + UP * 0.4, aim, 3.4, 0.16, 1)
	ToonFx.Starburst(ground(cutAt, 0.1), PAPER, 2.6, 0.28, 10)
	if data.Target then
		flash(data.Target, PAPER)
		splatter(cutAt, 6, 2.6, 0.5, flat(aim))
		shake(ground(cutAt), 0.25, 0.18)
	end
end

-- ----------------------------------------------------------------------- Q Ink Lunge

type Statue = { Parts: { BasePart }, Model: Model?, At: Vector3, Until: number }
local statues: { [any]: Statue } = {}

-- An ink copy of his body left at `at` (the pose he struck it in), every part solid ink with a paper outline.
local function inkCopy(caster: any, at: Vector3, look: Vector3): (Model?, { BasePart })
	local root = rootOf(caster)
	local parts: { BasePart } = {}
	if not root then
		return nil, parts
	end
	local holder = Instance.new("Model")
	holder.Name = "OrenInkCopy"
	local place = Vector3.new(at.X, root.Position.Y, at.Z)
	local frame = CFrame.lookAt(place, place + flat(look))
	local base = root.CFrame
	for _, d in caster:GetDescendants() do
		if #parts >= 40 then
			break
		end
		if d:IsA("BasePart") and d ~= root and d.Name ~= "CombatantRing" and d.Transparency < 0.9 then
			local ok, copy = pcall(function()
				local c = d:Clone()
				if not c then
					return nil
				end
				for _, child in c:GetChildren() do
					if child:IsA("DataModelMesh") then
						pcall(function()
							(child :: any).TextureId = ""
						end)
					else
						child:Destroy()
					end
				end
				if c:IsA("MeshPart") then
					pcall(function()
						c.TextureID = ""
					end)
				end
				c.Anchored = true
				c.CanCollide = false
				c.CanQuery = false
				c.CanTouch = false
				c.CastShadow = false
				c.Massless = true
				c.Material = Enum.Material.SmoothPlastic
				c.Color = INK
				c.Transparency = 0.08
				c.LocalTransparencyModifier = 0
				c.CFrame = frame * base:ToObjectSpace(d.CFrame)
				c.Parent = holder
				return c
			end)
			if ok and copy then
				table.insert(parts, copy :: BasePart)
			end
		end
	end
	if #parts == 0 then
		-- a plain ink silhouette if the body could not be copied
		local body = Instance.new("Part")
		body.Shape = Enum.PartType.Cylinder
		body.Size = Vector3.new(4.2, 1.6, 1.6)
		body.CFrame = CFrame.new(ground(at, 2.1)) * CFrame.Angles(0, 0, math.rad(90))
		local head = Instance.new("Part")
		head.Shape = Enum.PartType.Ball
		head.Size = Vector3.one * 1.3
		head.CFrame = CFrame.new(ground(at, 4.8))
		for _, p in { body, head } do
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.Material = Enum.Material.SmoothPlastic
			p.Color = INK
			p.Parent = holder
			table.insert(parts, p)
		end
	end
	local outline = Instance.new("Highlight")
	outline.FillTransparency = 1
	outline.OutlineColor = PAPER
	outline.OutlineTransparency = 0.2
	outline.DepthMode = Enum.HighlightDepthMode.Occluded
	outline.Parent = holder
	local EffectsController = require(Controllers.EffectsController) :: any
	holder.Parent = EffectsController.GetFolder()
	return holder, parts
end

local function burstStatue(caster: any)
	local statue = statues[caster]
	if not statue then
		return
	end
	statues[caster] = nil
	-- the copy melts back into the floor and splashes
	for _, p in statue.Parts do
		if p.Parent then
			tween(p, 0.25, { Size = p.Size * 0.3, CFrame = p.CFrame - UP * 1.2, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		end
	end
	if statue.Model then
		Debris:AddItem(statue.Model, 0.3)
	end
	splat(statue.At, 1.8, 0.9)
	splatter(ground(statue.At, 2), 8, 3, 0.55)
	ToonFx.Core(ground(statue.At, 2), PAPER, 1.6, 0.14)
end

local function lunge(data)
	local caster = data.Caster
	local from: Vector3 = if typeof(data.From) == "Vector3" then data.From else Vector3.zero
	local to: Vector3 = if typeof(data.To) == "Vector3" then data.To else from
	local side = flat(to - from):Cross(UP)
	if data.Teleport then
		-- the recast: back along the return stroke; the copy bursts where he lands
		stroke(line(ground(from, 0.07), ground(to, 0.07), side, 0.4, 10), {
			Width = 1.1,
			Paint = 0.06,
			Hold = 0.12,
			Dry = 0.3,
			Core = PAPER,
		})
		burstStatue(caster)
		return
	end
	local startup = data.Startup or 0.04
	local duration = math.max(data.Duration or 0.16, 0.05)
	task.delay(math.max(startup - 1 / FPS, 0), function()
		if flat(to - from).Magnitude < 0.5 then
			return
		end
		stroke(line(ground(from, 0.07), ground(to, 0.07), side, 0.35, 12), {
			Width = 1.4,
			Paint = duration,
			Hold = 0.25,
			Dry = 0.35,
			Core = PAPER,
		})
		splatter(ground(to, 0.6), 4, 2, 0.45, to - from)
	end)
	burstStatue(caster)
	if caster then
		local model, parts = inkCopy(caster, from, to - from)
		local statue: Statue = { Parts = parts, Model = model, At = ground(from), Until = os.clock() + 3 + startup }
		statues[caster] = statue
		splat(from, 1.4, 1.2)
		task.delay(3 + startup, function()
			if statues[caster] == statue then
				burstStatue(caster)
			end
		end)
	end
end

local function lungeCut(data)
	local targetRoot = rootOf(data.Target)
	local casterRoot = rootOf(data.Caster)
	if not targetRoot or not casterRoot then
		return
	end
	local to = flat(targetRoot.Position - casterRoot.Position)
	local at = targetRoot.Position - to * HIT_BACK
	crossCut(at + UP * 0.3, to:Cross(UP), 2.6, 0.1, -1)
	ToonFx.Core(at, PAPER, 1.3, 0.12)
	splatter(at, 4, 2, 0.45, to)
end

-- ----------------------------------------------------------------------- E Seal

-- The seal's print: a vermilion square with paper-white glyph bars, flat on the floor, fading.
local function sealPrint(at: Vector3, size: number, aim: Vector3, life: number)
	local frame = CFrame.lookAt(ground(at, 0.06), ground(at, 0.06) + flat(aim))
	local pieces = {}
	table.insert(pieces, part({ Name = "OrenSeal", Color = VERMILION, Size = Vector3.new(size, 0.08, size), CFrame = frame }))
	local bar = size * 0.12
	for _, spec in {
		{ 0, -0.25, 0.7, 1 },
		{ 0, 0.05, 0.55, 1 },
		{ -0.2, 0.2, 1, 0.45 },
		{ 0.22, 0.25, 1, 0.3 },
	} do
		local x, z, w, l = spec[1], spec[2], spec[3], spec[4]
		local horizontal = w > l
		table.insert(pieces, part({
			Name = "OrenSealGlyph",
			Color = PAPER,
			Size = if horizontal then Vector3.new(size * 0.6 * w, 0.1, bar) else Vector3.new(bar, 0.1, size * 0.6 * l),
			CFrame = frame * CFrame.new(x * size, 0.01, z * size),
		}))
	end
	for _, p in pieces do
		task.delay(life * 0.55, fadeOut, p, life * 0.45)
	end
end

local brands: { [any]: { Stop: () -> () } } = {}

-- The seal's brand riding the stunned target: a small vermilion stamp turning over their head.
local function brand(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local old = brands[target]
	if old then
		old.Stop()
	end
	local stampPart = part({ Name = "OrenBrand", Color = VERMILION, Size = TINY })
	local inner = part({ Name = "OrenBrandGlyph", Color = PAPER, Size = TINY })
	tween(stampPart, 0.15, { Size = Vector3.new(1.1, 1.1, 0.12) }, Enum.EasingStyle.Back)
	tween(inner, 0.15, { Size = Vector3.new(0.22, 0.7, 0.14) }, Enum.EasingStyle.Back)
	local born = os.clock()
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		if brands[target] and brands[target].Stop == stop then
			brands[target] = nil
		end
		fadeOut(stampPart, 0.2)
		fadeOut(inner, 0.2)
	end
	brands[target] = { Stop = stop }
	everyFrame(function()
		if done then
			return false
		end
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			stop()
			return false
		end
		local frame = CFrame.new(root.Position + UP * 3.9) * CFrame.Angles(0, age * 2.2, 0)
		stampPart.CFrame = frame
		inner.CFrame = frame
		return true
	end)
end

local function sealed(data)
	local targetRoot = rootOf(data.Target)
	local at: Vector3 = if targetRoot then targetRoot.Position elseif typeof(data.Position) == "Vector3" then data.Position else Vector3.zero
	local casterRoot = rootOf(data.Caster)
	local aim = if casterRoot then flat(at - casterRoot.Position) else Vector3.new(1, 0, 0)
	local big = (data.Strokes or 0) >= 3
	local size = if big then 2.8 else 1.7
	-- the stamp is already coming down (the gameplay has landed)
	local block = part({
		Name = "OrenStamp",
		Color = VERMILION,
		Size = Vector3.new(size, size * 0.45, size),
		CFrame = CFrame.lookAt(ground(at, 2.6), ground(at, 2.6) + aim),
	})
	tween(block, 0.08, { CFrame = CFrame.lookAt(ground(at, size * 0.22), ground(at, size * 0.22) + aim) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	task.delay(0.08, function()
		if block.Parent then
			tween(block, 0.22, { CFrame = block.CFrame + UP * 1.2, Transparency = 1, Size = block.Size * 0.85 })
			Debris:AddItem(block, 0.24)
		end
		sealPrint(at, size, aim, if big then 1.6 else 1.1)
		ToonFx.Shockwave(ground(at, 0.1), VERMILION, size * (if big then 3 else 2), 0.35, 0.5)
		if big then
			ToonFx.Starburst(ground(at, 0.12), VERMILION, 3.4, 0.35, 12)
			GlowFx.Impact(ground(at, 1), VERMILION, 1, INK)
		end
		splatter(ground(at, 0.6), if big then 6 else 3, if big then 2.8 else 1.8, 0.45)
	end)
	if data.Target then
		task.delay(0.1, function()
			flash(data.Target, if big then PAPER else VERMILION)
		end)
		if data.Stunned then
			brand(data.Target, data.Duration or 1.5)
		end
		shake(ground(at), if big then 0.3 else 0.15, 0.2)
	end
end

-- ----------------------------------------------------------------------- R Final Calligraphy

local finals: { [any]: { Slashes: { Stroke }, Origin: Vector3 } } = {}
local hidden: { [any]: boolean } = {}

-- Hides (or shows again) a character's body on this client.
local function setHidden(model: any, hide: boolean)
	if typeof(model) ~= "Instance" then
		return
	end
	if hide then
		hidden[model] = true
	elseif not hidden[model] then
		return
	else
		hidden[model] = nil
	end
	for _, d in model:GetDescendants() do
		if (d:IsA("BasePart") and d.Name ~= "CombatantRing") or d:IsA("Decal") then
			(d :: any).LocalTransparencyModifier = if hide then 1 else 0
		end
	end
end

-- The iai wind-up: an ink ring closing in round his feet and a vermilion gather at his hip.
local function finalWindup(data)
	local root = rootOf(data.Caster)
	if not root then
		return
	end
	local duration = math.max(data.Duration or 0.4, 0.1)
	local centre = ground(root.Position, 0.06)
	local facing = facingOf(root)
	local right = facing:Cross(UP)
	local ring = stroke(arc(centre, right, facing, 3.4, 0, math.rad(330), 24), {
		Width = 0.55,
		Paint = duration * 0.6,
		Hold = duration * 0.5,
		Dry = 0.3,
	})
	riding(ring.Parts, root, function()
		return true
	end)
	local hip = function(): Vector3
		return root.Position + facingOf(root) * 0.6 - facingOf(root):Cross(UP) * 0.7 - UP * 0.4
	end
	local gather = GlowFx.NewGather(VERMILION, hip())
	local born = os.clock()
	everyFrame(function()
		local t = (os.clock() - born) / duration
		if t >= 1 or not root.Parent then
			GlowFx.Stop(gather, 0.3)
			return false
		end
		GlowFx.UpdateGather(gather, hip(), t)
		return true
	end)
	shake(centre, 0.15, 0.3)
end

local function finalStarted(data)
	local caster = data.Caster
	local root = rootOf(caster)
	finals[caster or "?"] = { Slashes = {}, Origin = if typeof(data.Origin) == "Vector3" then data.Origin else Vector3.zero }
	if root then
		-- he vanishes into ink
		setHidden(caster, true)
		splat(root.Position, 1.6, 0.8)
		splatter(root.Position, 6, 2.4, 0.45)
		ToonFx.Core(root.Position, PAPER, 1.8, 0.14)
	end
	local total = (data.Flicker or 0.12) * #(data.Targets or {}) + (data.Freeze or 0.4)
	task.delay(total + 0.5, function()
		setHidden(caster, false) -- a safety net if the completion never arrives
	end)
end

local function finalFlicker(data)
	local run = data.Caster and finals[data.Caster]
	local targetRoot = rootOf(data.Target)
	local at: Vector3 = if targetRoot then targetRoot.Position elseif typeof(data.Position) == "Vector3" then data.Position else Vector3.zero
	local from: Vector3 = if typeof(data.From) == "Vector3" then data.From else at
	local travel = flat(at - from)
	-- the flicker: a thin dash stroke on the floor, and a cut left hanging on the target
	if Vector3.new(at.X - from.X, 0, at.Z - from.Z).Magnitude > 0.5 then
		stroke(line(ground(from, 0.08), ground(at, 0.08), travel:Cross(UP), 0.3, 8), {
			Width = 0.6,
			Paint = 0.05,
			Hold = 0.1,
			Dry = 0.2,
			Core = PAPER,
		})
	end
	local slash = crossCut(at + UP * 0.4, travel, 3.6, nil, if (data.Index or 0) % 2 == 0 then 1 else -1)
	ToonFx.Core(at, PAPER, 1.4, 0.12)
	if run then
		table.insert(run.Slashes, slash)
	end
	task.delay(3, function()
		slash.Dry(0.25) -- a safety net: the completion ends them
	end)
end

local function finalCompleted(data)
	local caster = data.Caster
	local run = caster and finals[caster]
	if caster then
		finals[caster] = nil
	end
	local root = rootOf(caster)
	local origin: Vector3 = if typeof(data.Origin) == "Vector3" then data.Origin elseif root then root.Position else Vector3.zero
	if run then
		for _, slash in run.Slashes do
			-- every hanging cut lands at once: it bursts in a spray of ink
			local p = slash.Parts[math.max(1, math.floor(#slash.Parts / 2))]
			if p and p.Parent then
				splatter(p.Position, 4, 2, 0.4)
			end
			slash.Dry(0.2)
		end
	end
	setHidden(caster, false)
	-- the glyph painted round where he stands: an ensō, three strokes through it, a vermilion seal at its heart
	local centre = ground(origin, 0.07)
	local facing = if root then facingOf(root) else Vector3.new(0, 0, -1)
	local right = facing:Cross(UP)
	stroke(arc(centre, right, facing, 5.2, math.rad(-30), math.rad(300), 30), { Width = 1.1, Paint = 0.22, Hold = 0.7, Dry = 0.6 })
	stroke(line(centre - right * 3.6 + facing * 1.2, centre + right * 3.6 + facing * 0.6, facing, 0.5, 10), { Width = 0.9, Paint = 0.12, Hold = 0.7, Dry = 0.5 })
	task.delay(0.06, function()
		stroke(line(centre + facing * 3.4 - right * 0.4, centre - facing * 3.6 + right * 0.3, right, 0.4, 10), { Width = 1, Paint = 0.12, Hold = 0.65, Dry = 0.5 })
	end)
	task.delay(0.12, function()
		stroke(line(centre - right * 2.6 - facing * 1.6, centre + right * 2.4 - facing * 2.4, facing, -0.4, 10), { Width = 0.8, Paint = 0.1, Hold = 0.6, Dry = 0.5 })
	end)
	task.delay(0.18, function()
		sealPrint(origin, 1.6, facing, 1.4)
	end)
	ToonFx.Shockwave(centre, PAPER, 12, 0.45, 0.6)
	for _, target in data.Hits or {} do
		local targetRoot = rootOf(target)
		if targetRoot then
			local to = flat(targetRoot.Position - origin)
			crossCut(targetRoot.Position + UP * 0.4, to, 4, 0.14, -1)
			ToonFx.Core(targetRoot.Position, PAPER, 2.2, 0.16)
			ToonFx.Starburst(ground(targetRoot.Position, 0.1), PAPER, 3, 0.3, 10)
			splatter(targetRoot.Position, 7, 3, 0.5, to)
			flash(target, PAPER)
		end
	end
	shake(centre, 0.45, 0.35)
end

-- ----------------------------------------------------------------------- SPACE Ink Step

local function inkStep(data)
	local from: Vector3 = if typeof(data.From) == "Vector3" then data.From else Vector3.zero
	local to: Vector3 = if typeof(data.To) == "Vector3" then data.To else from
	local startup = data.Startup or 0.05
	-- he melts into the floor where he stood
	splat(from, 1.5, 0.7)
	splatter(ground(from, 1), 5, 2, 0.4)
	if flat(to - from).Magnitude > 0.5 then
		stroke(line(ground(from, 0.07), ground(to, 0.07), flat(to - from):Cross(UP), 0.3, 8), {
			Width = 0.6,
			Paint = math.max(startup, 0.04),
			Hold = 0.15,
			Dry = 0.3,
		})
	end
	-- and re-forms from a rising column of ink
	task.delay(startup, function()
		local column = part({
			Name = "OrenColumn",
			Shape = Enum.PartType.Cylinder,
			Material = Enum.Material.SmoothPlastic,
			Color = INK,
			Size = Vector3.new(0.2, 1.8, 1.8),
			CFrame = CFrame.new(ground(to, 0.1)) * CFrame.Angles(0, 0, math.rad(90)),
		})
		tween(column, 0.1, { Size = Vector3.new(5, 1.4, 1.4), CFrame = CFrame.new(ground(to, 2.5)) * CFrame.Angles(0, 0, math.rad(90)) })
		task.delay(0.1, function()
			if column.Parent then
				tween(column, 0.18, { Size = Vector3.new(5.4, 0.1, 0.1), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				Debris:AddItem(column, 0.2)
			end
			splat(to, 1.2, 0.6)
			splatter(ground(to, 2), 5, 2.2, 0.4)
		end)
	end)
end

local pools: { [any]: { Stop: () -> () } } = {}

local function inkPool(data)
	local at = ground(if typeof(data.Position) == "Vector3" then data.Position else Vector3.zero, 0.04)
	local radius = data.Radius or 3
	local duration = data.Duration or 3
	local pool = disk(at, radius * 0.3, INK, 0.1)
	tween(pool, 0.25, { Size = Vector3.new(0.05, radius * 2, radius * 2) }, Enum.EasingStyle.Back)
	local sheen = disk(at + UP * 0.01, radius * 0.25, INK_SHEEN, 0.75)
	tween(sheen, 0.3, { Size = Vector3.new(0.05, radius * 1.3, radius * 1.3) }, Enum.EasingStyle.Back)
	splatter(at + UP * 0.6, 6, radius, 0.45)
	local born = os.clock()
	local nextRipple = 0
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		tween(pool, 0.4, { Size = Vector3.new(0.05, radius * 0.4, radius * 0.4), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		tween(sheen, 0.3, { Size = TINY, Transparency = 1 })
		Debris:AddItem(pool, 0.42)
		Debris:AddItem(sheen, 0.32)
	end
	local id = data.Id
	if id ~= nil then
		pools[id] = { Stop = stop }
	end
	everyFrame(function()
		if done then
			return false
		end
		local age = os.clock() - born
		if age >= duration + 0.1 then
			if id ~= nil then
				pools[id] = nil
			end
			stop()
			return false
		end
		-- slow ripples spreading across the ink
		if age >= nextRipple then
			nextRipple = age + 0.7
			local ripple = ToonFx.NewRing(math.clamp(math.floor(radius * 5), 14, 28), INK_SHEEN, 0.5)
			for _, p in ripple do
				p.Material = Enum.Material.SmoothPlastic
			end
			local start = os.clock()
			everyFrame(function()
				local t = (os.clock() - start) / 0.9
				if t >= 1 then
					for _, p in ripple do
						p:Destroy()
					end
					return false
				end
				ToonFx.PlaceRing(ripple, at + UP * 0.02, radius * (0.25 + 0.7 * t), 0.12 * (1 - t) + 0.04)
				for _, p in ripple do
					p.Transparency = 0.5 + 0.5 * t
				end
				return true
			end)
		end
		return true
	end)
end

local function inkPoolEnded(data)
	local entry = data.Id ~= nil and pools[data.Id]
	if entry then
		pools[data.Id] = nil
		entry.Stop()
	end
end

-- ----------------------------------------------------------------------- statuses from Oren

local stuns: { [any]: { Stop: () -> () } } = {}

-- Stun: three tomoe ink drops circling the head.
local function stunned(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local old = stuns[target]
	if old then
		old.Stop()
	end
	local drops = {}
	for i = 1, 3 do
		local head = part({ Name = "OrenTomoe", Shape = Enum.PartType.Ball, Material = Enum.Material.SmoothPlastic, Color = INK, Size = TINY })
		local tail = part({ Name = "OrenTomoeTail", Material = Enum.Material.SmoothPlastic, Color = INK, Size = TINY })
		local dot = part({ Name = "OrenTomoeDot", Shape = Enum.PartType.Ball, Color = VERMILION, Size = TINY })
		tween(head, 0.15, { Size = Vector3.one * 0.55 }, Enum.EasingStyle.Back)
		tween(tail, 0.15, { Size = Vector3.new(0.22, 0.22, 0.7) }, Enum.EasingStyle.Back)
		tween(dot, 0.15, { Size = Vector3.one * 0.2 }, Enum.EasingStyle.Back)
		drops[i] = { head, tail, dot }
	end
	setGlow(target, "OrenStun", VERMILION, 0.82, PAPER)
	local born = os.clock()
	local done = false
	local function stop()
		if done then
			return
		end
		done = true
		if stuns[target] and stuns[target].Stop == stop then
			stuns[target] = nil
		end
		setGlow(target, "OrenStun", nil)
		for _, set in drops do
			for _, p in set do
				tween(p, 0.2, { Size = TINY })
				Debris:AddItem(p, 0.22)
			end
		end
	end
	stuns[target] = { Stop = stop }
	everyFrame(function()
		if done then
			return false
		end
		local age = os.clock() - born
		if age >= duration or not root.Parent then
			stop()
			return false
		end
		for i, set in drops do
			local a = age * 5 + (i - 1) * math.pi * 2 / 3
			local pos = root.Position + Vector3.new(math.cos(a) * 1.15, 2.7 + 0.12 * math.sin(age * 8 + i), math.sin(a) * 1.15)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			set[1].CFrame = CFrame.new(pos)
			set[2].CFrame = CFrame.lookAt(pos - tangent * 0.4, pos - tangent * 0.9) + Vector3.new(math.cos(a), 0, math.sin(a)) * 0.08
			set[3].CFrame = CFrame.new(pos + UP * 0.22)
		end
		return true
	end)
end

local coats: { [any]: { Until: number, Stop: () -> () } } = {}

-- Slowed by the pool: an ink coat round the feet (a dark ring with drips) and a dark glow.
local function slowed(target: Model, duration: number)
	local root = rootOf(target)
	if not root then
		return
	end
	local coat = coats[target]
	if coat then
		coat.Until = os.clock() + duration
		return
	end
	local ring = ToonFx.NewRing(16, INK, 0.1)
	for _, p in ring do
		p.Material = Enum.Material.SmoothPlastic
	end
	local wet = disk(ground(root.Position, 0.05), 1.3, INK, 0.25)
	setGlow(target, "OrenSlow", INK, 0.8, INK_SHEEN)
	local done = false
	local nextDrip = 0
	local entry
	local function stop()
		if done then
			return
		end
		done = true
		if coats[target] == entry then
			coats[target] = nil
		end
		for _, p in ring do
			tween(p, 0.25, { Size = TINY, Transparency = 1 })
			Debris:AddItem(p, 0.27)
		end
		fadeOut(wet, 0.3)
		task.delay(0.6, function()
			if not coats[target] then
				setGlow(target, "OrenSlow", nil)
			end
		end)
	end
	entry = { Until = os.clock() + duration, Stop = stop }
	coats[target] = entry
	everyFrame(function()
		if done then
			return false
		end
		if os.clock() >= entry.Until or not root.Parent then
			stop()
			return false
		end
		local feet = ground(root.Position, 0.35)
		ToonFx.PlaceRing(ring, feet, 1.25, 0.35, os.clock() * 0.8)
		wet.CFrame = CFrame.new(ground(root.Position, 0.05)) * CFrame.Angles(0, 0, math.rad(90))
		if os.clock() >= nextDrip then
			nextDrip = os.clock() + 0.18
			local a = rng:NextNumber(0, math.pi * 2)
			local drip = part({
				Name = "OrenDrip",
				Shape = Enum.PartType.Ball,
				Material = Enum.Material.SmoothPlastic,
				Color = INK,
				Size = Vector3.one * 0.28,
				CFrame = CFrame.new(feet + UP * 0.9 + Vector3.new(math.cos(a), 0, math.sin(a)) * 0.9),
			})
			tween(drip, 0.3, { CFrame = CFrame.new(ground(drip.Position, 0.1)), Size = Vector3.new(0.4, 0.05, 0.4) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			Debris:AddItem(drip, 0.32)
		end
		return true
	end)
end

-- ----------------------------------------------------------------------- events

function OrenFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	local ability = data.AbilityId
	if kind == "CastStarted" then
		if isOren(data.Caster) and ability == "FinalCalligraphy" then
			finalWindup(data)
		end
		return false -- the cast bar still shows
	elseif kind == "ConeStrike" then
		return coneStrike(data)
	elseif kind == "InkStroke" then
		inkStroke(data)
		return true
	elseif kind == "CounterStarted" then
		return counterStarted(data)
	elseif kind == "Countered" then
		return countered(data)
	elseif kind == "CounterEnded" then
		if ability == "Riposte" then
			endStance(data.Caster)
		end
		return false -- the generic handler still clears the caster's telegraphs
	elseif kind == "Riposte" then
		riposte(data)
		return true
	elseif kind == "Dash" then
		if ability == "InkLunge" then
			lunge(data)
			return true
		elseif ability == "InkStep" then
			inkStep(data)
			return true
		end
	elseif kind == "LungeCut" then
		lungeCut(data)
		return true
	elseif kind == "Sealed" then
		sealed(data)
		return true
	elseif kind == "SealFizzled" or kind == "FinalFizzled" then
		return true
	elseif kind == "FinalStarted" then
		finalStarted(data)
		return true
	elseif kind == "FinalFlicker" then
		finalFlicker(data)
		return true
	elseif kind == "FinalCompleted" then
		finalCompleted(data)
		return true
	elseif kind == "InkPool" then
		inkPool(data)
		return true
	elseif kind == "InkPoolEnded" then
		inkPoolEnded(data)
		return true
	elseif kind == "StatusApplied" then
		local source, target = data.Source, data.Target
		if isOren(source) and typeof(target) == "Instance" and target:IsA("Model") and target ~= source then
			if data.Status == "Stunned" then
				stunned(target, data.Duration or 1)
			elseif data.Status == "Slowed" then
				slowed(target, data.Duration or 0.8)
			end
		end
		return false -- the status label still shows
	elseif kind == "Death" then
		local target = data.Target
		if target then
			clearMarks(target)
			if stuns[target] then
				stuns[target].Stop()
			end
			if coats[target] then
				coats[target].Stop()
			end
			if brands[target] then
				brands[target].Stop()
			end
			endStance(target, 0.1)
			setGlow(target, "OrenStun", nil)
			setGlow(target, "OrenSlow", nil)
			setGlow(target, "OrenGuard", nil)
			setHidden(target, false)
			finals[target] = nil
		end
		return false
	end
	return false
end

function OrenFx.Start()
	RunService:BindToRenderStep("OrenFx", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
		for i = #jobs, 1, -1 do
			local ok, keep = pcall(jobs[i], dt)
			if not ok or not keep then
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

return OrenFx
