-- Tamamo's kit, rebuilt from Roblox primitives in the house style (the Godot build plays Blender exports,
-- pantheon/scripts/client/fx/champions/tamamo_fx.gd; the beats, timings and colours follow it).
-- Ivory + vermilion paper and lacquer, spectral blue foxfire (solid Neon flames), ink-black trim.
--   NINE TAILS: every fox body (hers and her Mirror Fox's) shows exactly attribute Tails tails: a fan of ivory
--     tails with foxfire tips behind the hips. A spent tail flares and burns down (0.32 s, embers), a regrown one
--     unfurls out of a foxfire bulb (0.5 s, curled -> rest with an overshoot). Outer tails go first.
--   LMB  ProjectileSpawned (FoxfireWisp, Styles Wisp / Wisp3 / ..P / WispMini): a foxfire flame replayed along
--        the server's steer curve (TamamoLogic.SteerStep), a trail of embers; hits burst blue (big for Wisp3),
--        misses gutter out (shrink 0.16 s, rising)
--   RMB  LanternsPlaced: three paper lanterns bloom and bob at the points; LanternsFired: each flares and shrinks;
--        their bolts (Style Lantern) are foxfire flames
--   Q    MirrorFoxSpawned: a foxfire poof; her team (EffectsController.SeesCastPreview) sees the clone at 60%
--        opacity under a blue rim (enemies see two identical Tamamos); MirrorFoxEnded: the clone vanishes in a poof
--   E    ProjectileSpawned (Style Mask): a spinning paper fox mask with a vermilion paper trail; Charmed: a
--        vermilion glow + the mask over the victim's face for the charm, then it cracks; the weakness seal (an
--        ofuda over the head) while CharmWeak lasts; CharmWeakUsed: the seal burns
--   SPACE SwapStep: foxfire bursts at both ends, the impact on both silhouettes as they trade places; a plain hop
--        (Dash SwapStep) leaves a foxfire streak
--   R    GatesRaised: vermilion torii rise out of the floor one after another over a faint corridor band;
--        GatePassed: the gate flares; GatesTick: foxfire on whoever burns; GatesEnded: the gates sink away
-- Not ported: her cast poses (Godot's BodyAnim actions) -- Roblox bodies have no pose rig here.
-- Champion FX contract: Handle(kind, data) -> true claims the event (EffectsController skips the generic one).

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local TamamoLogic = require(Shared:WaitForChild("Champions"):WaitForChild("TamamoLogic"))
local Controllers = script.Parent.Parent
local ToonFx = require(Controllers:WaitForChild("ToonFx"))
local GlowFx = require(Controllers:WaitForChild("GlowFx"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))

local TamamoFx = {}

local rng = Random.new()

local UP = Vector3.yAxis
local TINY = Vector3.one * 0.05
local N_TAILS = 9
local TAIL_ORDER = { 4, 3, 5, 2, 6, 1, 7, 0, 8 } -- the first n show with n tails (outer pairs go first)
local TAIL_BURN = 0.32 -- seconds a spent tail takes to burn down
local TAIL_GROW = 0.5
local TAIL_LEN = 2.5
local TELL_OPACITY = 0.6
local TRAIL_EVERY = 0.05

local BLUE = Color3.new(0.4, 0.8, 1)
local DEEP = Color3.fromRGB(45, 105, 235)
local PALE = Color3.fromRGB(200, 240, 255)
local VERMILION = Color3.new(1, 0.35, 0.2)
local LACQUER = Color3.fromRGB(215, 40, 30)
local PAPER = Color3.fromRGB(246, 238, 222)
local INK = Color3.fromRGB(32, 26, 30)
local WHITE = Color3.new(1, 1, 1)

local effectsModule: any = nil
local function effects(): any
	if not effectsModule then
		effectsModule = require(Controllers:WaitForChild("EffectsController"))
	end
	return effectsModule
end

local function floorY(): number
	return Config.Arena.FloorY
end

local function height(): number
	return Config.Combat.ProjectileHeight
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

local function isModel(model: any): boolean
	return typeof(model) == "Instance" and model:IsA("Model") and model.Parent ~= nil
end

local function rootOf(model: any): BasePart?
	if not isModel(model) then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function facingOf(root: BasePart): Vector3
	return flat(root.CFrame.LookVector)
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function part(props: { [string]: any }): Part
	return ToonFx.Part(props)
end

local function tween(instance: Instance, time: number, goals, style: Enum.EasingStyle?, direction: Enum.EasingDirection?): Tween
	local t = TweenService:Create(instance, TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out), goals)
	t:Play()
	return t
end

local function flash(model: any, color: Color3)
	if isModel(model) then
		HighlightController.Flash(model, color)
	end
end

local function backOut(u: number): number
	local c1 = 1.70158
	local c3 = c1 + 1
	return 1 + c3 * (u - 1) ^ 3 + c1 * (u - 1) ^ 2
end

-- A small foxfire flame that rises and shrinks away.
local function ember(at: Vector3, color: Color3, size: number, life: number, drift: Vector3?)
	local p = part({ Name = "TamEmber", Shape = Enum.PartType.Ball, Color = color, Size = Vector3.one * size, Position = at })
	tween(p, life, { Size = TINY, Position = at + (drift or UP * 1.2) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Debris:AddItem(p, life)
end

local function embers(at: Vector3, count: number, spread: number, size: number, life: number)
	for _ = 1, count do
		local off = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)) * spread
		ember(at + off, if rng:NextNumber() < 0.35 then PALE else BLUE, size * rng:NextNumber(0.7, 1.2), life * rng:NextNumber(0.8, 1.2), UP * rng:NextNumber(0.8, 1.8) + off * 0.4)
	end
end

-- ----------------------------------------------------------------------- rigs (parts posed together)

type Piece = { Part: BasePart, Offset: CFrame, Size: Vector3, Transparency: number }
type Rig = { Pieces: { Piece } }

local function newRig(): Rig
	return { Pieces = {} }
end

-- Adds a part to the rig at `offset` (rig space); sphere = an ellipsoid (a SpecialMesh sphere on a block).
local function add(rig: Rig, props: { [string]: any }, offset: CFrame?, sphere: boolean?): BasePart
	local p = part(props)
	if sphere then
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	end
	table.insert(rig.Pieces, { Part = p, Offset = offset or CFrame.identity, Size = p.Size, Transparency = p.Transparency })
	return p
end

local function placeRig(rig: Rig, cf: CFrame, scale: number?)
	local s = math.max(scale or 1, 0.01)
	for _, piece in rig.Pieces do
		local o = piece.Offset
		piece.Part.CFrame = cf * (if s == 1 then o else CFrame.new(o.Position * s) * o.Rotation)
		piece.Part.Size = piece.Size * s
	end
end

-- 0 = as built, 1 = invisible (a local modifier: the parts' own transparency stays as built).
local function veilRig(rig: Rig, amount: number)
	for _, piece in rig.Pieces do
		if piece.Part.LocalTransparencyModifier ~= amount then
			piece.Part.LocalTransparencyModifier = amount
		end
	end
end

local function rigAlive(rig: Rig): boolean
	local first = rig.Pieces[1]
	return first ~= nil and first.Part.Parent ~= nil
end

local function destroyRig(rig: Rig)
	for _, piece in rig.Pieces do
		piece.Part:Destroy()
	end
end

local function fadeRig(rig: Rig, time: number)
	for _, piece in rig.Pieces do
		for _, child in piece.Part:GetChildren() do
			if child:IsA("Trail") or child:IsA("Light") then
				(child :: any).Enabled = false
			end
		end
		tween(piece.Part, time, { Transparency = 1 })
		Debris:AddItem(piece.Part, time + 0.05)
	end
end

local function addLight(p: BasePart, color: Color3, range: number, brightness: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Parent = p
	return light
end

local function addTrail(p: BasePart, halfWidth: number, color0: Color3, color1: Color3, lifetime: number): Trail
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(-halfWidth, 0, 0)
	a0.Parent = p
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(halfWidth, 0, 0)
	a1.Parent = p
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(color0, color1)
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.6, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new(1, 0)
	trail.Lifetime = lifetime
	trail.MinLength = 0.05
	trail.LightEmission = 0.6
	trail.FaceCamera = true
	trail.Parent = p
	return trail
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

-- ----------------------------------------------------------------------- shapes

-- A foxfire flame (wisp / wisp3 / mini / bolt): a blue shell round a pale core, a deep-blue tongue behind,
-- a trail. Its -Z faces the way it flies.
type Flame = { Rig: Rig, Kind: string, Scale: number }

local function newFlame(kind: string, scale: number): Flame
	local rig = newRig()
	local shell = add(rig, { Name = "TamWisp", Color = BLUE, Size = Vector3.new(1.1, 1.1, 1.5), Transparency = 0.12 }, CFrame.identity, true)
	add(rig, { Name = "TamWispCore", Color = PALE, Size = Vector3.new(0.55, 0.55, 0.75) }, CFrame.new(0, 0, -0.15), true)
	add(rig, { Name = "TamWispTongue", Color = DEEP, Size = Vector3.new(0.7, 0.7, 1.9), Transparency = 0.25 }, CFrame.new(0, 0.12, 0.95), true)
	if kind == "wisp3" then
		-- the splitting wisp: three lobes (it breaks into three)
		for _, x in { -0.62, 0.62 } do
			add(rig, { Name = "TamWispLobe", Color = BLUE, Size = Vector3.new(0.6, 0.6, 0.85), Transparency = 0.1 }, CFrame.new(x, 0.15, 0.35), true)
			add(rig, { Name = "TamWispLobeCore", Color = PALE, Size = Vector3.new(0.3, 0.3, 0.4) }, CFrame.new(x, 0.15, 0.3), true)
		end
	elseif kind == "bolt" then
		-- a lantern's bolt: a fleck of vermilion paper burning in the flame
		add(rig, { Name = "TamBoltFleck", Color = VERMILION, Size = Vector3.new(0.3, 0.3, 0.3) }, CFrame.new(0, 0, 0.35) * CFrame.Angles(0.6, 0.6, 0))
	end
	addTrail(shell, 0.42 * scale, BLUE, DEEP, if kind == "mini" then 0.1 else 0.16)
	addLight(shell, BLUE, if kind == "mini" then 4 else 7, 2)
	return { Rig = rig, Kind = kind, Scale = scale }
end

local function placeFlame(flame: Flame, at: Vector3, dir: Vector3, stretch: number?)
	-- a flicker: the flame breathes a little every frame
	local flicker = 1 + math.sin(os.clock() * 31 + at.X) * 0.06
	local cf = CFrame.lookAt(at, at + dir)
	if stretch and stretch ~= 1 then
		placeRig(flame.Rig, cf, flame.Scale * flicker)
		local shell = flame.Rig.Pieces[1]
		shell.Part.Size = Vector3.new(shell.Size.X, shell.Size.Y, shell.Size.Z * stretch) * flame.Scale * flicker
	else
		placeRig(flame.Rig, cf, flame.Scale * flicker)
	end
end

-- A paper fox mask: an ivory face, pointed ears with vermilion insides, vermilion flame markings, ink eye slits.
-- Its -Z is the face.
local function newMask(): Rig
	local rig = newRig()
	add(rig, { Name = "TamMaskFace", Material = Enum.Material.SmoothPlastic, Color = PAPER, Size = Vector3.new(1.5, 1.7, 0.45) }, CFrame.identity, true)
	for _, side in { -1, 1 } do
		add(rig, { Name = "TamMaskEar", Material = Enum.Material.SmoothPlastic, Color = PAPER, Size = Vector3.new(0.55, 0.55, 0.2) },
			CFrame.new(side * 0.45, 0.82, 0.04) * CFrame.Angles(0, 0, math.rad(45 + side * 12)))
		add(rig, { Name = "TamMaskEarIn", Color = LACQUER, Size = Vector3.new(0.3, 0.3, 0.06) },
			CFrame.new(side * 0.45, 0.82, -0.09) * CFrame.Angles(0, 0, math.rad(45 + side * 12)))
		add(rig, { Name = "TamMaskFlare", Color = VERMILION, Size = Vector3.new(0.6, 0.11, 0.05) },
			CFrame.new(side * 0.36, 0.22, -0.21) * CFrame.Angles(0, 0, math.rad(side * 22)))
		add(rig, { Name = "TamMaskEye", Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.new(0.32, 0.07, 0.05) },
			CFrame.new(side * 0.32, 0.06, -0.23) * CFrame.Angles(0, 0, math.rad(side * 16)))
	end
	add(rig, { Name = "TamMaskBrow", Shape = Enum.PartType.Ball, Color = LACQUER, Size = Vector3.one * 0.2 }, CFrame.new(0, 0.55, -0.19))
	add(rig, { Name = "TamMaskNose", Shape = Enum.PartType.Ball, Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.one * 0.16 }, CFrame.new(0, -0.6, -0.2))
	return rig
end

-- A paper lantern holding a foxfire flame.
local function newLantern(): Rig
	local rig = newRig()
	local flame = add(rig, { Name = "TamLanternFlame", Shape = Enum.PartType.Ball, Color = BLUE, Size = Vector3.one * 0.75 }, CFrame.identity)
	add(rig, { Name = "TamLanternPaper", Material = Enum.Material.SmoothPlastic, Color = PAPER, Size = Vector3.new(1.35, 1.75, 1.35), Transparency = 0.35 }, CFrame.identity, true)
	add(rig, { Name = "TamLanternBand", Shape = Enum.PartType.Cylinder, Color = LACQUER, Size = Vector3.new(0.22, 1.38, 1.38) }, CFrame.Angles(0, 0, math.rad(90)))
	for _, y in { -0.86, 0.86 } do
		add(rig, { Name = "TamLanternCap", Shape = Enum.PartType.Cylinder, Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.new(0.2, 0.8, 0.8) },
			CFrame.new(0, y, 0) * CFrame.Angles(0, 0, math.rad(90)))
	end
	add(rig, { Name = "TamLanternTassel", Color = VERMILION, Size = Vector3.new(0.12, 0.55, 0.12) }, CFrame.new(0, -1.25, 0))
	addLight(flame, BLUE, 9, 2.5)
	return rig
end

-- An ofuda (paper charm): a standing paper slip with a vermilion band and an ink stroke.
local function newOfuda(): Rig
	local rig = newRig()
	add(rig, { Name = "TamOfuda", Material = Enum.Material.SmoothPlastic, Color = PAPER, Size = Vector3.new(0.7, 1.5, 0.05) }, CFrame.identity)
	add(rig, { Name = "TamOfudaBand", Color = LACQUER, Size = Vector3.new(0.72, 0.22, 0.07) }, CFrame.new(0, 0.5, 0))
	add(rig, { Name = "TamOfudaInk", Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.new(0.12, 0.8, 0.07) }, CFrame.new(0, -0.15, 0) * CFrame.Angles(0, 0, math.rad(8)))
	add(rig, { Name = "TamOfudaGlow", Shape = Enum.PartType.Ball, Color = VERMILION, Size = Vector3.one * 0.35, Transparency = 0.3 }, CFrame.new(0, 0.5, -0.05))
	return rig
end

-- A torii gate `width` studs between the pillars: vermilion pillars and tie beam, a black top beam with the
-- vermilion under-beam, an ink plaque, foxfire on the beam ends. Origin on the floor; -Z is the corridor's way.
local GATE_H = 7
local function newTorii(width: number): Rig
	local rig = newRig()
	local half = width * 0.5
	for _, side in { -1, 1 } do
		add(rig, { Name = "TamGatePillar", Shape = Enum.PartType.Cylinder, Material = Enum.Material.SmoothPlastic, Color = LACQUER, Size = Vector3.new(GATE_H, 0.75, 0.75) },
			CFrame.new(side * half, GATE_H * 0.5, 0) * CFrame.Angles(0, 0, math.rad(90)))
		add(rig, { Name = "TamGateFoot", Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.new(1, 0.6, 1) }, CFrame.new(side * half, 0.3, 0))
		add(rig, { Name = "TamGateFire", Shape = Enum.PartType.Ball, Color = BLUE, Size = Vector3.one * 0.7, Transparency = 0.1 }, CFrame.new(side * (half + 1.05), GATE_H + 0.75, 0))
	end
	add(rig, { Name = "TamGateKasagi", Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.new(width + 2.6, 0.5, 0.9) }, CFrame.new(0, GATE_H + 0.25, 0))
	add(rig, { Name = "TamGateShimaki", Material = Enum.Material.SmoothPlastic, Color = LACQUER, Size = Vector3.new(width + 2, 0.35, 0.75) }, CFrame.new(0, GATE_H - 0.17, 0))
	add(rig, { Name = "TamGateNuki", Material = Enum.Material.SmoothPlastic, Color = LACQUER, Size = Vector3.new(width + 1, 0.35, 0.5) }, CFrame.new(0, GATE_H - 1.5, 0))
	add(rig, { Name = "TamGatePlaque", Material = Enum.Material.SmoothPlastic, Color = INK, Size = Vector3.new(0.7, 1, 0.3) }, CFrame.new(0, GATE_H - 0.85, 0))
	add(rig, { Name = "TamGateSeal", Color = VERMILION, Size = Vector3.new(0.3, 0.45, 0.34) }, CFrame.new(0, GATE_H - 0.85, 0))
	return rig
end

-- ----------------------------------------------------------------------- passive Nine Tails (+ the clone tell)

local function newTail(): Rig
	local rig = newRig()
	add(rig, { Name = "TamTail", Material = Enum.Material.SmoothPlastic, Color = PAPER, Size = Vector3.new(0.62, 0.62, TAIL_LEN) }, CFrame.new(0, 0, TAIL_LEN * 0.5), true)
	add(rig, { Name = "TamTailFire", Color = BLUE, Size = Vector3.new(0.56, 0.56, 0.95), Transparency = 0.08 }, CFrame.new(0, 0, TAIL_LEN * 0.88), true)
	add(rig, { Name = "TamTailTip", Shape = Enum.PartType.Ball, Color = PALE, Size = Vector3.one * 0.4 }, CFrame.new(0, 0, TAIL_LEN * 1.0))
	return rig
end

type Body = {
	Model: Model,
	Tails: { Rig }, -- by tail index k + 1
	Shown: { boolean },
	Anim: { { T0: number, Kind: string } | false },
	Hidden: boolean, -- the clone vanished in its poof (MirrorFoxEnded)
	Tell: boolean?,
	Owner: Model?,
	BodyParts: { BasePart }?,
}

local bodies: { [Model]: Body } = {}
local foxes: { Model } = {}
local nextFoxScan = 0

local function isFox(model: Instance): boolean
	local id = model:GetAttribute("ChampionId")
	return id == "Tamamo" or id == "TamamoClone"
end

local function scanFoxes()
	local list = {}
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:IsA("Model") and model.Parent and isFox(model) then
			table.insert(list, model)
		end
	end
	foxes = list
end

-- Where tail k's pivot sits (behind her hips), with `curl` extra radians of upward curl. The tail runs along the
-- frame's +Z: back from her (the root looks along -Z) and up, fanned by k.
local function tailFrame(root: BasePart, k: number, t: number, curl: number): CFrame
	local yaw = math.rad((k - 4) * 16) + math.sin(t * 2.2 + k * 0.9) * 0.07
	local base = root.CFrame * CFrame.new(0, -0.75, 0.55)
	return base * CFrame.Angles(0, yaw, 0) * CFrame.Angles(-math.rad(36) - curl, 0, 0)
end

local function hiddenByStatus(model: Model): boolean
	return model:GetAttribute("Status_Invisible") ~= nil or model:GetAttribute("Status_Phased") ~= nil
		or model:GetAttribute("Status_Burrowed") ~= nil
end

local function bodyParts(model: Model): { BasePart }
	local list = {}
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") and item.Name ~= "HumanoidRootPart" then
			table.insert(list, item)
		end
	end
	return list
end

local function setBodyVeil(body: Body, amount: number)
	if not body.BodyParts then
		body.BodyParts = bodyParts(body.Model)
	end
	for _, p in body.BodyParts :: { BasePart } do
		if p.Parent and p.LocalTransparencyModifier ~= amount then
			p.LocalTransparencyModifier = amount
		end
	end
end

local function newBody(model: Model): Body
	local n = math.clamp(TamamoLogic.Tails(model), 0, N_TAILS)
	if model:GetAttribute("Tails") == nil then
		n = N_TAILS
	end
	local body: Body = { Model = model, Tails = {}, Shown = {}, Anim = {}, Hidden = false }
	for k = 0, N_TAILS - 1 do
		body.Tails[k + 1] = newTail()
		body.Shown[k + 1] = false
		body.Anim[k + 1] = false
	end
	for i = 1, n do
		body.Shown[TAIL_ORDER[i] + 1] = true
	end
	return body
end

local function dropBody(model: Model)
	local body = bodies[model]
	if not body then
		return
	end
	bodies[model] = nil
	for _, rig in body.Tails do
		destroyRig(rig)
	end
	if body.Tell and model.Parent then
		HighlightController.SetGlow(model, "TamamoTell", nil)
	end
end

-- The clone's ally-only tell: 60% opacity under a blue rim for her team (and spectators of it).
local function stepTell(body: Body, t: number)
	local model = body.Model
	if not TamamoLogic.IsDecoy(model) then
		return
	end
	if not body.Owner or not body.Owner.Parent then
		body.Owner = TamamoLogic.DecoyOwner(model)
	end
	local fx = effects()
	local tell = if body.Owner then fx.SeesCastPreview(body.Owner) else fx.SeesCastPreview(model)
	if body.Hidden or model:GetAttribute("Dead") == true then
		tell = false
	end
	if tell ~= body.Tell then
		body.Tell = tell
		HighlightController.SetGlow(model, "TamamoTell", if tell then BLUE else nil, 0.85, BLUE)
		if not body.Hidden then
			setBodyVeil(body, if tell then 1 - TELL_OPACITY else 0)
		end
	elseif tell and not body.Hidden and math.floor(t * 2) ~= math.floor((t - 1 / 60) * 2) then
		-- re-assert now and then (accessories load late)
		body.BodyParts = nil
		setBodyVeil(body, 1 - TELL_OPACITY)
	end
end

local function stepTails(t: number)
	if t >= nextFoxScan then
		nextFoxScan = t + 0.25
		scanFoxes()
	end
	local seen = {}
	for _, model in foxes do
		if not model.Parent then
			continue
		end
		seen[model] = true
		local body = bodies[model]
		if not body then
			body = newBody(model)
			bodies[model] = body
		end
		stepTell(body, t)
		local root = rootOf(model)
		local dead = model:GetAttribute("Dead") == true
		local visible = root ~= nil and not dead and not body.Hidden and not hiddenByStatus(model)
		local n = math.clamp(TamamoLogic.Tails(model), 0, N_TAILS)
		if model:GetAttribute("Tails") == nil then
			n = N_TAILS
		end
		local veil = if body.Tell then 1 - TELL_OPACITY else 0
		for i = 1, N_TAILS do
			local k = TAIL_ORDER[i]
			local slot = k + 1
			local want = i <= n and not dead
			if want ~= body.Shown[slot] then
				body.Shown[slot] = want
				body.Anim[slot] = { T0 = t, Kind = if want then "grow" else "burn" }
				if visible and root then
					local frame = tailFrame(root, k, t, 0)
					if want then
						-- a foxfire bulb it unfurls out of
						ToonFx.Core(frame.Position, BLUE, 1.1, 0.3)
					else
						-- it flares and burns down in foxfire
						local tip = (frame * CFrame.new(0, 0, TAIL_LEN)).Position
						embers(tip, 3, 0.3, 0.45, 0.4)
						embers((frame * CFrame.new(0, 0, TAIL_LEN * 0.5)).Position, 2, 0.3, 0.35, 0.35)
					end
				end
			end
			local rig = body.Tails[slot]
			if not visible or not root then
				veilRig(rig, 1)
				continue
			end
			local a = body.Anim[slot]
			local s = if body.Shown[slot] then 1 else 0
			local curl = 0
			if a then
				local u = (t - a.T0) / (if a.Kind == "grow" then TAIL_GROW else TAIL_BURN)
				if u >= 1 then
					body.Anim[slot] = false
				elseif a.Kind == "burn" then
					-- a flare, then it burns down fast (ease in)
					s = if u < 0.15 then 1.12 else 1.12 * (1 - ((u - 0.15) / 0.85) ^ 1.6)
				else
					-- unfurl: curled up -> rest with an overshoot
					local e = 1 - (1 - u) ^ 3
					s = if u < 0.7 then math.min(1.12, e * 1.12) else 1.12 + (1 - 1.12) * (u - 0.7) / 0.3
					curl = 0.9 * (1 - e)
				end
			end
			if s <= 0.01 then
				veilRig(rig, 1)
				continue
			end
			veilRig(rig, veil)
			placeRig(rig, tailFrame(root, k, t, curl), s)
		end
	end
	for model in bodies do
		if not seen[model] then
			dropBody(model)
		end
	end
end

-- ----------------------------------------------------------------------- Q Mirror Fox

local function mirrorSpawned(data)
	local at = ground(data.Position or Vector3.zero)
	GlowFx.Poof(at + UP * 2.5, BLUE, 1.1, PAPER)
	ToonFx.Shockwave(at + UP * 0.1, BLUE, 5, 0.35)
	ToonFx.Sparks(at + UP * 2.5, PAPER, 7, 3, 0.4)
	embers(at + UP * 1.5, 5, 0.9, 0.5, 0.5)
end

local function mirrorEnded(data)
	local clone = data.Clone
	local root = rootOf(clone)
	local at = ground(data.Position or (if root then root.Position else Vector3.zero))
	GlowFx.Poof(at + UP * 2.5, BLUE, 1.3, PAPER)
	ToonFx.Puffs(at + UP * 2, PAPER, 5, 2.2, 1.4, 0.5)
	ToonFx.Sparks(at + UP * 2.5, BLUE, 8, 3.5, 0.35)
	shake(at, 0.12, 0.12)
	-- the clone is gone in the poof (the body lingers a moment for the despawn)
	local body = typeof(clone) == "Instance" and bodies[clone]
	if body then
		body.Hidden = true
		if body.Tell then
			body.Tell = false
			HighlightController.SetGlow(clone, "TamamoTell", nil)
		end
		body.BodyParts = nil
		setBodyVeil(body, 1)
	elseif isModel(clone) then
		for _, p in bodyParts(clone) do
			p.LocalTransparencyModifier = 1
		end
	end
end

-- ----------------------------------------------------------------------- projectiles: wisps, lantern bolts, the mask

type Flight = {
	Kind: string,
	Flame: Flame?,
	Mask: Rig?,
	Pos: Vector3,
	Dir: Vector3,
	Speed: number,
	Range: number,
	Travelled: number,
	Steer: any,
	NextTrail: number,
	Pierce: boolean,
	Born: number,
}
local flights: { [any]: Flight } = {}

local function advance(f: Flight, seconds: number)
	local left = seconds
	while left > 1e-5 do
		local dt = math.min(left, 1 / 60)
		left -= dt
		if f.Steer then
			f.Dir = TamamoLogic.SteerStep(f.Dir, f.Pos, f.Steer, dt)
		end
		local step = math.min(f.Speed * dt, math.max(f.Range - f.Travelled, 0))
		f.Pos += f.Dir * step
		f.Travelled += step
	end
end

local function poseFlight(f: Flight)
	if f.Mask then
		local spin = (os.clock() - f.Born) * 14
		placeRig(f.Mask, CFrame.lookAt(f.Pos, f.Pos + f.Dir) * CFrame.Angles(0, spin, 0), 1)
	elseif f.Flame then
		placeFlame(f.Flame, f.Pos, f.Dir, if f.Pierce then 1.15 else 1)
	end
end

local function projectileSpawned(data): boolean
	local ability = data.AbilityId
	local style = if typeof(data.Style) == "string" then data.Style else ""
	local kind, scale = "", 1
	if ability == "FoxfireWisp" then
		if string.sub(style, 1, 8) == "WispMini" then
			kind, scale = "mini", 0.6
		elseif string.sub(style, 1, 5) == "Wisp3" then
			kind, scale = "wisp3", 1.2
		else
			kind, scale = "wisp", 1
		end
		if string.sub(style, -1) == "P" then
			scale *= 1.12
		end
	elseif ability == "KitsuneBi" then
		kind, scale = "bolt", 0.9
	elseif ability == "FoxMaskCharm" then
		kind = "mask"
	else
		return false
	end
	local origin: Vector3 = data.Origin or Vector3.zero
	local steer = data.Steer
	local f: Flight = {
		Kind = kind,
		Flame = nil,
		Mask = nil,
		Pos = Vector3.new(origin.X, floorY() + height(), origin.Z),
		Dir = flat(data.Direction),
		Speed = data.Speed or 50,
		Range = data.Range or 40,
		Travelled = 0,
		Steer = if typeof(steer) == "table" then table.clone(steer) else nil,
		NextTrail = 0,
		Pierce = string.sub(style, -1) == "P",
		Born = os.clock(),
	}
	if kind == "mask" then
		local mask = newMask()
		addTrail(mask.Pieces[1].Part, 0.6, VERMILION, LACQUER, 0.2)
		f.Mask = mask
	else
		f.Flame = newFlame(kind, scale)
	end
	-- catch up to the server's clock (the spawn left a moment ago)
	local behind = math.clamp(serverNow() - (data.StartTime or serverNow()), 0, 0.25)
	advance(f, behind)
	flights[data.Id] = f
	poseFlight(f)
	return true
end

local function stepFlights(dt: number)
	local t = os.clock()
	for id, f in flights do
		advance(f, dt)
		poseFlight(f)
		if t >= f.NextTrail then
			f.NextTrail = t + TRAIL_EVERY * (if f.Pierce then 0.6 else 1)
			if f.Kind == "mask" then
				-- torn paper scraps tumbling off it
				local scrap = part({
					Name = "TamMaskScrap",
					Material = Enum.Material.SmoothPlastic,
					Color = if rng:NextNumber() < 0.5 then PAPER else VERMILION,
					Size = Vector3.new(0.3, 0.3, 0.04),
					CFrame = CFrame.new(f.Pos - f.Dir * 0.6) * CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), 0),
				})
				tween(scrap, 0.45, { Size = TINY, CFrame = scrap.CFrame * CFrame.new(0, -0.6, 0) * CFrame.Angles(2, 1, 0) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				Debris:AddItem(scrap, 0.45)
			elseif f.Kind ~= "mini" or rng:NextNumber() < 0.5 then
				local s = if f.Kind == "mini" then 0.75 else 1
				ember(f.Pos - f.Dir * 0.8 + Vector3.new(rng:NextNumber(-0.2, 0.2), rng:NextNumber(-0.1, 0.2), rng:NextNumber(-0.2, 0.2)),
					if rng:NextNumber() < 0.3 then PALE else BLUE, 0.45 * s, 0.25, UP * 0.6 - f.Dir * 0.5)
			end
		end
		if f.Travelled >= f.Range + 6 or t - f.Born > 6 then
			-- an end event lost: let it go
			flights[id] = nil
			if f.Flame then
				fadeRig(f.Flame.Rig, 0.15)
			elseif f.Mask then
				fadeRig(f.Mask, 0.15)
			end
		end
	end
end

local function projectileEnded(data): boolean
	local f = flights[data.Id]
	if not f then
		return false
	end
	flights[data.Id] = nil
	local rig: Rig = if f.Flame then f.Flame.Rig else f.Mask :: Rig
	local p: Vector3 = data.Position or f.Pos
	local at = Vector3.new(p.X, floorY() + height(), p.Z)
	if data.Reason == "Hit" then
		destroyRig(rig)
		if f.Kind == "mask" then
			-- the mask strikes: a white flash, vermilion and paper shards back toward her
			ToonFx.Core(at, VERMILION, 2.2, 0.2)
			ToonFx.Sparks(at, PAPER, 8, 3.5, 0.35, -f.Dir, 60)
			ToonFx.Sparks(at, VERMILION, 6, 3, 0.3, -f.Dir, 70)
			GlowFx.Impact(at, VERMILION, 0.8, PAPER)
		elseif f.Kind == "wisp3" then
			ToonFx.Core(at, BLUE, 2.6, 0.22)
			ToonFx.Starburst(ground(at, 0.08), BLUE, 2.4, 0.3, 9)
			GlowFx.Impact(at, BLUE, 1, DEEP)
			ToonFx.Sparks(at, BLUE, 9, 4, 0.3, f.Dir, 70)
		else
			local s = if f.Kind == "bolt" then 1.3 elseif f.Kind == "mini" then 0.7 else 1
			ToonFx.Core(at, BLUE, 1.8 * s, 0.18)
			GlowFx.Impact(at, BLUE, 0.7 * s, DEEP)
			ToonFx.Sparks(at, BLUE, math.round(6 * s), 3 * s, 0.28, f.Dir, 55)
		end
		flash(data.Target, if f.Kind == "mask" then VERMILION else BLUE)
	else
		-- a miss / a wall: the flame gutters out where it is (shrinks over 0.16 s, rising), never just vanishing
		local born = os.clock()
		local cf = CFrame.lookAt(f.Pos, f.Pos + f.Dir)
		for _, piece in rig.Pieces do
			for _, child in piece.Part:GetChildren() do
				if child:IsA("Trail") or child:IsA("Light") then
					(child :: any).Enabled = false
				end
			end
		end
		everyFrame(function()
			if not rigAlive(rig) then
				return false
			end
			local u = (os.clock() - born) / 0.16
			if u >= 1 then
				destroyRig(rig)
				return false
			end
			local k = math.max(1 - u, 0.02)
			placeRig(rig, cf + UP * (1 - k) * 1.2, k * (if f.Flame then f.Flame.Scale else 1))
			return true
		end)
	end
	return true
end

-- ----------------------------------------------------------------------- RMB Kitsune-bi

type LanternFx = { Rig: Rig, At: Vector3, Born: number, Until: number, Done: boolean }
local lanternSets: { [any]: { LanternFx } } = {}

local function endLantern(l: LanternFx)
	if l.Done then
		return
	end
	l.Done = true
	if not rigAlive(l.Rig) then
		return
	end
	-- a flare as it looses its bolt, then it shrinks away
	local at = l.Rig.Pieces[1].Part.Position
	ToonFx.Core(at, BLUE, 1.6, 0.18)
	local born = os.clock()
	everyFrame(function()
		if not rigAlive(l.Rig) then
			return false
		end
		local u = (os.clock() - born) / 0.2
		if u >= 1 then
			destroyRig(l.Rig)
			return false
		end
		placeRig(l.Rig, CFrame.new(at + UP * u * 0.6), (1 - u) * (1 + 0.15 * math.sin(u * math.pi)))
		return true
	end)
end

local function lanternsPlaced(data)
	local delay = data.Delay or 0.6
	local list = {}
	for _, p in data.Points or {} do
		local at = Vector3.new(p.X, floorY() + height(), p.Z)
		local l: LanternFx = { Rig = newLantern(), At = at, Born = os.clock(), Until = os.clock() + delay + 0.4, Done = false }
		placeRig(l.Rig, CFrame.new(at), 0.01)
		embers(ground(at, 0.3), 2, 0.4, 0.35, 0.4)
		table.insert(list, l)
		everyFrame(function()
			if l.Done or not rigAlive(l.Rig) then
				return false
			end
			local t = os.clock()
			if t >= l.Until then
				endLantern(l) -- the slack ran out without LanternsFired
				return false
			end
			local age = t - l.Born
			local bloom = if age < 0.2 then backOut(age / 0.2) else 1
			local bob = math.sin(age * 4.5 + at.X) * 0.22
			placeRig(l.Rig, CFrame.new(at + UP * bob) * CFrame.Angles(0, age * 0.8, math.sin(age * 3) * 0.08), bloom)
			return true
		end)
	end
	lanternSets[data.Id] = list
end

local function lanternsFired(data)
	local list = lanternSets[data.Id]
	lanternSets[data.Id] = nil
	if not list then
		return
	end
	for i, l in list do
		local target = data.Targets and data.Targets[i]
		if typeof(target) ~= "Instance" and rigAlive(l.Rig) then
			-- no one in reach: it fizzles
			GlowFx.Poof(l.Rig.Pieces[1].Part.Position, DEEP, 0.5, PAPER)
		end
		endLantern(l)
	end
end

-- ----------------------------------------------------------------------- E Fox Mask Charm

type CharmFx = { Target: Model, Until: number, Mask: Rig?, Mark: Rig?, Motes: { BasePart }, Cracked: boolean, Born: number }
local charms: { [Model]: CharmFx } = {}

local function endCharm(c: CharmFx)
	HighlightController.SetGlow(c.Target, "TamamoCharm", nil)
	if c.Mask and rigAlive(c.Mask) then
		fadeRig(c.Mask, 0.15)
	end
	c.Mask = nil
	if c.Mark and rigAlive(c.Mark) then
		fadeRig(c.Mark, 0.2)
	end
	c.Mark = nil
	for _, mote in c.Motes do
		if mote.Parent then
			tween(mote, 0.15, { Size = TINY })
			Debris:AddItem(mote, 0.16)
		end
	end
	c.Motes = {}
end

local function charmed(data)
	local target = data.Target
	if not isModel(target) then
		return
	end
	local old = charms[target]
	if old then
		endCharm(old)
	end
	local duration = data.Duration or 1
	local c: CharmFx = { Target = target, Until = os.clock() + duration, Mask = newMask(), Mark = nil, Motes = {}, Cracked = false, Born = os.clock() }
	for i = 1, 3 do
		c.Motes[i] = part({ Name = "TamCharmMote", Shape = Enum.PartType.Ball, Color = if i == 2 then VERMILION else BLUE, Size = Vector3.one * 0.4 })
	end
	charms[target] = c
	HighlightController.SetGlow(target, "TamamoCharm", VERMILION, 0.7, PAPER)
	local root = rootOf(target)
	if root then
		ToonFx.Core(root.Position + UP * 1.8, VERMILION, 2, 0.2)
	end
end

-- The mask cracks in two as the charm ends: the halves fall away.
local function crackMask(c: CharmFx, root: BasePart)
	if c.Mask and rigAlive(c.Mask) then
		destroyRig(c.Mask)
	end
	c.Mask = nil
	local face = root.CFrame * CFrame.new(0, 1.9, -1)
	for _, side in { -1, 1 } do
		local half = part({ Name = "TamMaskHalf", Material = Enum.Material.SmoothPlastic, Color = PAPER, Size = Vector3.new(0.7, 1.5, 0.3), CFrame = face * CFrame.new(side * 0.38, 0, 0) })
		local goal = face * CFrame.new(side * 1.2, -1.6, -0.4) * CFrame.Angles(0, 0, side * 1.2)
		tween(half, 0.4, { CFrame = goal, Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		Debris:AddItem(half, 0.42)
	end
	ToonFx.Sparks(face.Position, PAPER, 6, 2.2, 0.3)
	ToonFx.Core(face.Position, VERMILION, 1.2, 0.15)
	for _, mote in c.Motes do
		if mote.Parent then
			tween(mote, 0.15, { Size = TINY })
			Debris:AddItem(mote, 0.16)
		end
	end
	c.Motes = {}
end

local function stepCharms()
	local t = os.clock()
	for target, c in charms do
		local root = rootOf(target)
		if not root or target:GetAttribute("Dead") == true then
			endCharm(c)
			charms[target] = nil
			continue
		end
		if not c.Cracked and t >= c.Until - 0.12 then
			HighlightController.SetGlow(target, "TamamoCharm", nil)
		end
		if not c.Cracked and t >= c.Until then
			c.Cracked = true
			crackMask(c, root)
			-- the weakness seal: on while CharmWeak (until, server time) lasts
			local weakUntil = target:GetAttribute("CharmWeak")
			if typeof(weakUntil) == "number" and weakUntil > serverNow() then
				c.Mark = newOfuda()
			end
		end
		if not c.Cracked then
			local age = t - c.Born
			if c.Mask then
				-- the mask over the victim's face, bobbing (it walks on, helplessly)
				placeRig(c.Mask, root.CFrame * CFrame.new(0, 1.9 + math.sin(age * 9) * 0.06, -0.95), 0.75)
			end
			for i, mote in c.Motes do
				local a = age * 5 + i * (2 * math.pi / 3)
				mote.CFrame = CFrame.new(root.Position + Vector3.new(math.cos(a) * 1.5, 2.6 + math.sin(age * 6 + i) * 0.25, math.sin(a) * 1.5))
			end
		else
			local weakUntil = target:GetAttribute("CharmWeak")
			if typeof(weakUntil) ~= "number" or weakUntil <= serverNow() then
				endCharm(c)
				charms[target] = nil
			elseif c.Mark then
				local age = t - c.Born
				placeRig(c.Mark, CFrame.new(root.Position + UP * (3.9 + math.sin(age * 3) * 0.12)) * CFrame.Angles(0, age * 1.6, 0), 1)
			end
		end
	end
end

local function charmWeakUsed(data)
	local target = data.Target
	local c = isModel(target) and charms[target]
	if c then
		if c.Mark and rigAlive(c.Mark) then
			destroyRig(c.Mark)
		end
		c.Mark = nil
		endCharm(c)
		charms[target] = nil
	end
	local root = rootOf(target)
	if root then
		-- the seal burns as the blow it weakens lands
		local at = root.Position + UP * 1.2 + facingOf(root) * 0.6
		ToonFx.Core(at, VERMILION, 1.6, 0.2)
		ToonFx.Sparks(at, VERMILION, 7, 2.5, 0.3)
		ToonFx.Sparks(at, PAPER, 5, 2, 0.3)
	end
end

-- ----------------------------------------------------------------------- SPACE Swap Step

local function swapBurst(at: Vector3, toward: Vector3)
	local dir = flat(toward)
	GlowFx.Poof(ground(at, 2.5), BLUE, 0.9, PAPER)
	ToonFx.Sparks(ground(at, 2.2), BLUE, 6, 3, 0.3, dir, 50)
	ToonFx.Sparks(ground(at, 2.2), PAPER, 4, 2.5, 0.35, dir, 70)
	ToonFx.Shockwave(ground(at, 0.1), BLUE, 4, 0.3)
end

local function swapStep(data)
	local from: Vector3 = data.From or Vector3.zero
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.1
	swapBurst(from, to - from)
	swapBurst(to, from - to)
	-- the ONE impact frame on both silhouettes, as they trade places
	local pair = { data.Caster, data.Clone }
	task.delay(math.max(startup - 1 / 30, 0), function()
		for _, model in pair do
			local root = rootOf(model)
			if root then
				flash(model, WHITE)
				ToonFx.Core(root.Position + UP * 0.5, BLUE, 2.6, 0.16)
				ToonFx.Starburst(ground(root.Position, 0.08), BLUE, 2.2, 0.25, 8)
			end
		end
	end)
	shake(ground(from), 0.16, 0.14)
end

local function swapDash(data)
	local from: Vector3 = data.From or Vector3.zero
	local to: Vector3 = data.To or from
	local startup = data.Startup or 0.03
	task.delay(math.max(startup - 1 / 30, 0), function()
		local a, b = ground(from, 1.6), ground(to, 1.6)
		if (b - a).Magnitude > 0.5 then
			GlowFx.Streak(a, b, BLUE, PAPER)
		end
		for i = 0, 4 do
			ember(a:Lerp(b, i / 4), if i % 2 == 0 then BLUE else PALE, 0.55, 0.35)
		end
		ToonFx.Puffs(ground(from, 0.6), PAPER, 3, 1.4, 1, 0.4)
	end)
end

-- ----------------------------------------------------------------------- R Hundred Shrine Gates

type GateFx = { Rig: Rig, Base: CFrame, At: Vector3, Sinking: boolean }
type CorridorFx = { Gates: { [number]: GateFx }, Points: { Vector3 }, Dir: Vector3, Width: number, Strips: { BasePart }, Ended: boolean }
local corridors: { [any]: CorridorFx } = {}

local function sinkGate(g: GateFx)
	if g.Sinking or not rigAlive(g.Rig) then
		return
	end
	g.Sinking = true
	local born = os.clock()
	embers(g.At + UP * 0.5, 3, 2, 0.5, 0.4)
	everyFrame(function()
		if not rigAlive(g.Rig) then
			return false
		end
		local u = (os.clock() - born) / 0.32
		if u >= 1 then
			destroyRig(g.Rig)
			return false
		end
		placeRig(g.Rig, g.Base * CFrame.new(0, -(GATE_H + 1.5) * u * u, 0), 1)
		return true
	end)
end

local function raiseGate(entry: CorridorFx, index: number, at: Vector3, life: number)
	local width = entry.Width
	local rig = newTorii(width)
	local base = CFrame.lookAt(at, at + entry.Dir)
	local g: GateFx = { Rig = rig, Base = base, At = at, Sinking = false }
	entry.Gates[index] = g
	placeRig(rig, base * CFrame.new(0, -(GATE_H + 1.5), 0), 1)
	local born = os.clock()
	everyFrame(function()
		if g.Sinking or not rigAlive(rig) then
			return false
		end
		local u = math.clamp((os.clock() - born) / 0.22, 0, 1)
		placeRig(rig, base * CFrame.new(0, -(GATE_H + 1.5) * (1 - backOut(u)), 0), 1)
		return u < 1
	end)
	ToonFx.Shockwave(at + UP * 0.1, LACQUER, width + 2, 0.35)
	ToonFx.Puffs(at + UP * 0.5, PAPER, 3, width * 0.4, 1.1, 0.45)
	task.delay(life, sinkGate, g)
end

local function endCorridor(id: any)
	local entry = corridors[id]
	corridors[id] = nil
	if not entry or entry.Ended then
		return
	end
	entry.Ended = true
	for _, g in entry.Gates do
		sinkGate(g)
	end
	for _, strip in entry.Strips do
		if strip.Parent then
			tween(strip, 0.3, { Transparency = 1 })
			Debris:AddItem(strip, 0.32)
		end
	end
end

local function gatesRaised(data)
	local id = data.Id
	local dir = flat(data.Direction)
	local rise = data.Rise or 0.06
	local duration = data.Duration or 5
	local width = data.Width or 7
	local length = data.Length or 30
	local origin = ground(data.Origin or Vector3.zero)
	local entry: CorridorFx = { Gates = {}, Points = data.Gates or {}, Dir = dir, Width = width, Strips = {}, Ended = false }
	corridors[id] = entry
	-- the corridor on the floor (what burns): a faint foxfire band between vermilion edge lines
	local centre = origin + dir * length * 0.5
	local frame = CFrame.lookAt(centre, centre + dir)
	local band = part({ Name = "TamGateBand", Color = BLUE, Transparency = 1, Size = Vector3.new(width, 0.05, length), CFrame = frame + UP * 0.04 })
	tween(band, 0.25, { Transparency = 0.82 })
	table.insert(entry.Strips, band)
	for _, side in { -1, 1 } do
		local edge = part({ Name = "TamGateEdge", Color = LACQUER, Transparency = 1, Size = Vector3.new(0.2, 0.07, length), CFrame = frame * CFrame.new(side * width * 0.5, 0.05, 0) })
		tween(edge, 0.25, { Transparency = 0.3 })
		table.insert(entry.Strips, edge)
	end
	for i, p in entry.Points do
		local delay = rise * (i - 1)
		task.delay(delay, function()
			if corridors[id] ~= entry then
				return
			end
			raiseGate(entry, i, ground(p), math.max(duration - delay - 0.15, 0.3))
			if i == 1 then
				shake(ground(p), 0.22, 0.2)
			end
		end)
	end
	task.delay(duration + 0.1, endCorridor, id)
end

local function gatePassed(data)
	local entry = corridors[data.Id]
	if not entry then
		return
	end
	local p = entry.Points[data.Index or 0]
	if not p then
		return
	end
	local at = ground(p)
	ToonFx.Shockwave(at + UP * 0.1, BLUE, entry.Width + 2, 0.35)
	GlowFx.Poof(at + UP * (GATE_H * 0.55), BLUE, 0.9, PAPER)
	local g = entry.Gates[data.Index]
	if g and rigAlive(g.Rig) then
		-- the gate flares as she runs through it
		for _, piece in g.Rig.Pieces do
			if piece.Part.Color == LACQUER then
				piece.Part.Color = PALE
				tween(piece.Part, 0.35, { Color = LACQUER })
			end
		end
	end
	flash(data.Caster, BLUE)
end

local function gatesTick(data)
	for _, target in data.Hits or {} do
		local root = rootOf(target)
		if root then
			embers(ground(root.Position, 0.4), 3, 0.9, 0.55, 0.4)
			flash(target, BLUE)
		end
	end
end

-- ----------------------------------------------------------------------- events

function TamamoFx.Handle(kind: string, data): boolean
	if typeof(data) ~= "table" then
		return false
	end
	if kind == "CastStarted" then
		-- the 0.12 s wisp flick is a basic attack: no generic cast ring / hand glow on every click
		return data.AbilityId == "FoxfireWisp"
	elseif kind == "ProjectileSpawned" then
		return projectileSpawned(data)
	elseif kind == "ProjectileEnded" then
		return projectileEnded(data)
	elseif kind == "LanternsPlaced" then
		lanternsPlaced(data)
		return true
	elseif kind == "LanternsFired" then
		lanternsFired(data)
		return true
	elseif kind == "MirrorFoxSpawned" then
		mirrorSpawned(data)
		return true
	elseif kind == "MirrorFoxEnded" then
		mirrorEnded(data)
		return true
	elseif kind == "Charmed" then
		charmed(data)
		return true
	elseif kind == "CharmWeakUsed" then
		charmWeakUsed(data)
		return true
	elseif kind == "ForcedMovement" then
		-- the charm's walk is a stream of tiny pushes: no knockback dust on each one
		local target = data.Target
		return typeof(target) == "Instance" and charms[target] ~= nil and not charms[target].Cracked
	elseif kind == "SwapStep" then
		swapStep(data)
		return true
	elseif kind == "SwapStepped" then
		return true
	elseif kind == "Dash" then
		if data.AbilityId == "SwapStep" then
			swapDash(data)
			return true
		end
	elseif kind == "GatesRaised" then
		gatesRaised(data)
		return true
	elseif kind == "GatePassed" then
		gatePassed(data)
		return true
	elseif kind == "GatesTick" then
		gatesTick(data)
		return true
	elseif kind == "GatesEnded" then
		endCorridor(data.Id)
		return true
	elseif kind == "Death" then
		local target = data.Target
		if typeof(target) == "Instance" and charms[target] then
			endCharm(charms[target])
			charms[target] = nil
		end
		return false
	end
	return false
end

function TamamoFx.Start()
	RunService:BindToRenderStep("TamamoFx", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
		local t = os.clock()
		local ok, err = pcall(stepTails, t)
		if not ok then
			warn("[TamamoFx] tails:", err)
		end
		stepFlights(dt)
		stepCharms()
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
		local amount = 0
		for i = #shakes, 1, -1 do
			local u = (t - shakes[i].Born) / shakes[i].Life
			if u >= 1 then
				table.remove(shakes, i)
			else
				amount = math.max(amount, shakes[i].Strength * (1 - u) ^ 2)
			end
		end
		if amount > 0 then
			local x = math.noise(t * 28, 0.5) * 2
			local y = math.noise(0.5, t * 28) * 2
			camera.CFrame *= CFrame.new(x * amount, y * amount, 0)
		end
	end)
end

return TamamoFx
