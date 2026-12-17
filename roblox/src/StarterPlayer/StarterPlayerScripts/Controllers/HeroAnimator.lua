-- Procedural animation for every toon body on this client (ONLINE.md "Wave 3", stream A): your hero, other
-- players', bots, Tamamo's clones. The Blender bodies only loop an idle clip; this layers bouncy, Hades / Link's
-- Awakening style motion over it, as additive offsets on the body's root (ToonBody.SetPose: offset about the feet,
-- per-axis scale, smoothed yaw) and on its arm pivots (node rotation = offset * rest).
--
-- Layers (summed every frame, cheap; bodies farther than CULL_RANGE from the camera are left to the plain clip):
--   * Locomotion, from the root's planar velocity: a stepping hop with squash and stretch, a waddle, a lean into
--     acceleration (a spring, so stopping rocks back and settles with a little overshoot), a squash on stopping,
--     smoothed turning with a bank into turns, and arm swing on ArmL / ArmR (Hold, Shoulder) where the kit has them.
--   * Casts (CombatEvent, no new server work): CastStarted winds up, AbilityFired releases by slot (Primary: a
--     quick swipe / lunge, alternating arms by combo step; Secondary: a heavier windup and release; Q/E/R: a
--     flourish chosen by the ability's Targeting: rise for self casts, slam for areas / cones / lines, spin for
--     projectiles and the rest; R bigger), Dash stretches along the dash and squashes on landing (a teleport
--     pinches out and pops in), LeapStarted / LeapLanded stretch up and slam.
--   * Reactions: Damage recoils away from the source (EffectsController already flashes the hit); death topples
--     the body over (away from the killer) and sinks it (ToonBody.HoldDeath keeps it ~1.5 s; Downed stays
--     ToonBody's); level-up (player attribute OnlineLevel rising) spins and hops.
--   * Ride pose: player attribute Mounted -> the body sits MountSeatHeight studs higher (player attribute, number,
--     default 2.5; the mount sets 0 if it lifts the character itself), still, reins forward, a gentle gallop bob.
--   * Emotes: player attribute Emote (Shared/Online/Emotes ids: wave, dance, cheer, bow, sit, laugh, point) plays
--     until it clears or the hero moves (your own client then asks the server to stop it).
--
-- Bodies without arm nodes (Ariadne... see armSides) put the arm motion into the whole body (twist, tilt, scale).
-- Ostra's shoulder is OstraFx's, so her body only gets root motion.
--
-- Skinned bodies (ToonBody.IsSkinned: HeroBody's rigged champions, ONLINE.md Wave 5) play real clips for locomotion,
-- casts, dashes, hits, death and emotes, so here they only get root motion on top: the lean into acceleration and
-- the bank into turns, the hit recoil, the level-up spin and hop, and the ride seat height. No hop / squash, arm,
-- cast, dash, emote or death-topple layers (HeroBody ignores the scale). The emote still stops when the hero moves.
--
--   HeroAnimator.Start()
--   HeroAnimator.Play(model, kind)   cosmetic one-shots from other code: "Primary", "Secondary", "Flourish",
--                                    "Rise", "Slam", "Spin", "LevelUp", "Flinch"

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AbilityDefinitions = require(Shared:WaitForChild("AbilityDefinitions"))
local ToonBody = require(script.Parent:WaitForChild("ToonBody"))

local HeroAnimator = {}

local player = Players.LocalPlayer

local CULL_RANGE = 230
local WALK_REF = 16
local MOVE_THRESHOLD = 1.6 -- studs/s
local STEP_RATE = 3.4 -- steps per second at WALK_REF
local HOP = 0.36 -- studs (x body scale / 3)
local STEP_SQUASH = 0.075
local ARM_SWING = 0.6 -- rad
local LEAN_SPEED = 0.11 -- rad at WALK_REF
local LEAN_ACCEL = 0.009 -- rad per stud/s^2
local LEAN_K, LEAN_C = 140, 11 -- underdamped: overshoots a little when stopping
local SQUASH_K, SQUASH_C = 260, 9 -- bouncy settle
local TURN_RATE = 16
local DEATH_HOLD = 1.6
local DEFAULT_SEAT = 2.5
local TAU = math.pi * 2

local Loadout: any = nil
do
	local ok, result = pcall(function()
		return require(Shared:WaitForChild("Loadout"))
	end)
	Loadout = if ok then result else nil
end

local Emotes: any = nil
do
	local ok, result = pcall(function()
		return require(Shared:WaitForChild("Online"):WaitForChild("Emotes", 5))
	end)
	Emotes = if ok then result else nil
end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function outCubic(x: number): number
	x = math.clamp(x, 0, 1)
	return 1 - (1 - x) ^ 3
end

-- A keyed curve {u0, v0, u1, v1, ...} sampled at u with smoothstep between keys.
local function curve(k: { number }, u: number): number
	if u <= k[1] then
		return k[2]
	end
	local n = #k
	for i = 3, n - 1, 2 do
		if u <= k[i] then
			local u0, v0 = k[i - 2], k[i - 1]
			local s = (u - u0) / math.max(k[i] - u0, 1e-6)
			s = s * s * (3 - 2 * s)
			return v0 + (k[i + 1] - v0) * s
		end
	end
	return k[n]
end

local function angleDiff(from: number, to: number): number
	return (to - from + math.pi) % TAU - math.pi
end

local function alive(model: Model): boolean
	local health = model:GetAttribute("Health")
	return model:GetAttribute("Dead") ~= true and (typeof(health) ~= "number" or health > 0)
end

local function rootOf(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

local function quatOf(cf: CFrame): { number }
	local axis, angle = cf:ToAxisAngle()
	local h = angle / 2
	local sn = math.sin(h)
	return { axis.X * sn, axis.Y * sn, axis.Z * sn, math.cos(h) }
end

----------------------------------------------------------------------------------------------------
-- State
----------------------------------------------------------------------------------------------------

type Arm = { Node: any, Rest: CFrame }
type Action = { Kind: string, Start: number, Duration: number, Side: number, Amp: number, U0: number, Data: any? }

type State = {
	Model: Model,
	Player: Player?,
	Fx: any,
	ArmsR: { Arm },
	ArmsL: { Arm },
	HasArms: boolean,
	Scale: number,
	Posed: boolean,
	Prev: Vector3?,
	Vel: Vector3,
	Accel: Vector3,
	Yaw: number?,
	YawVel: number,
	Move: number,
	Moving: boolean,
	Phase: number,
	Pitch: number,
	PitchV: number,
	Roll: number,
	Q: number,
	QV: number,
	Cast: Action?,
	Dash: Action?,
	Flinch: Action?,
	Level: Action?,
	WoundDir: Vector3?,
	WoundAt: number,
	DeathAt: number?,
	DeathDir: Vector3,
	EmoteId: string?,
	EmoteShown: string?,
	EmoteAt: number,
	EmoteW: number,
	EmoteStopped: boolean,
}

local tracked: { [Model]: boolean } = {}
local states: { [Model]: State } = {}
local pendingLevel: { [Player]: number } = {}
local sentStop = 0

-- Arm pivots: node name suffix -> side (exact suffix; "ArmRSpace" etc. don't match).
local armSides = {
	{ "_ArmR", 1 },
	{ "_Shoulder", 1 },
	{ "_Hold", 1 },
	{ "_ArmL", -1 },
	{ "_ShoulderL", -1 },
}
local NO_ARMS = { Ostra = true } -- OstraFx poses her shoulder

local function findArms(st: State, fx: any)
	st.ArmsR, st.ArmsL = {}, {}
	st.HasArms = false
	local champion = st.Model:GetAttribute("ChampionId")
	if NO_ARMS[champion] or type(fx._nodes) ~= "table" then
		return
	end
	for _, n in fx._nodes do
		local d = n.Data
		local name = d and d.N
		if type(name) ~= "string" or d.AR then
			continue -- keyed by the clip: leave it alone
		end
		for _, entry in armSides do
			local suffix = entry[1]
			if string.sub(name, -#suffix) == suffix then
				local r = d.R or { 0, 0, 0, 1 }
				local arm = { Node = n, Rest = CFrame.new(0, 0, 0, r[1], r[2], r[3], r[4]) }
				table.insert(if entry[2] > 0 then st.ArmsR else st.ArmsL, arm)
				st.HasArms = true
				break
			end
		end
	end
end

local function stateOf(model: Model): State
	local st = states[model]
	if st then
		return st
	end
	local champion = model:GetAttribute("ChampionId")
	st = {
		Model = model,
		Player = Players:GetPlayerFromCharacter(model),
		Fx = nil,
		ArmsR = {},
		ArmsL = {},
		HasArms = false,
		Scale = ((typeof(champion) == "string" and ToonBody.ScaleOf(champion)) or 3) / 3,
		Posed = false,
		Prev = nil,
		Vel = Vector3.zero,
		Accel = Vector3.zero,
		Yaw = nil,
		YawVel = 0,
		Move = 0,
		Moving = false,
		Phase = 0,
		Pitch = 0,
		PitchV = 0,
		Roll = 0,
		Q = 0,
		QV = 0,
		WoundAt = -math.huge,
		DeathDir = Vector3.new(-1, 0, 0),
		EmoteAt = 0,
		EmoteW = 0,
		EmoteStopped = false,
	} :: any
	states[model] = st
	return st
end

local function setAction(st: State, slot: string, kind: string, duration: number, side: number?, amp: number?, u0: number?, data: any?)
	(st :: any)[slot] = {
		Kind = kind,
		Start = os.clock(),
		Duration = duration,
		Side = side or 1,
		Amp = amp or 1,
		U0 = u0 or 0,
		Data = data,
	}
end

----------------------------------------------------------------------------------------------------
-- Pose accumulator (body space: +X forward, +Y up, +Z right)
----------------------------------------------------------------------------------------------------

type Acc = {
	px: number, py: number, pz: number,
	pitch: number, roll: number, twist: number,
	sx: number, sy: number, sz: number,
	rs: number, rr: number, ls: number, lr: number,
}

local acc: Acc = {} :: any
local function resetAcc()
	acc.px, acc.py, acc.pz = 0, 0, 0
	acc.pitch, acc.roll, acc.twist = 0, 0, 0
	acc.sx, acc.sy, acc.sz = 1, 1, 1
	acc.rs, acc.rr, acc.ls, acc.lr = 0, 0, 0, 0
end

-- Scale a squash/stretch curve value's deviation from 1.
local function amped(v: number, amp: number): number
	return 1 + (v - 1) * amp
end

----------------------------------------------------------------------------------------------------
-- Casts
----------------------------------------------------------------------------------------------------

local K = {
	-- Primary: a quick swipe / thrust lunge
	PrimaryPx = { 0, 0, 0.08, -0.12, 0.25, 0.6, 1, 0 },
	PrimaryPitch = { 0, 0, 0.08, -0.08, 0.25, 0.22, 1, 0 },
	PrimaryTwist = { 0, 0, 0.08, 0.28, 0.28, -0.36, 1, 0 },
	PrimarySx = { 0, 1, 0.25, 1.12, 0.5, 0.97, 1, 1 },
	PrimarySy = { 0, 1, 0.08, 0.92, 0.25, 1.05, 0.5, 0.98, 1, 1 },
	PrimaryArm = { 0, 0, 0.08, -0.9, 0.25, 1.75, 0.55, 1.3, 1, 0 },
	PrimaryArmRaise = { 0, 0, 0.25, 0.4, 1, 0 },
	PrimaryOff = { 0, 0, 0.25, -0.5, 1, 0 },
	-- Secondary: heavier windup (skipped when CastStarted already wound up) and release
	SecondaryPx = { 0, 0, 0.35, -0.28, 0.48, 0.85, 1, 0 },
	SecondaryPitch = { 0, 0, 0.35, -0.2, 0.48, 0.32, 0.7, 0.2, 1, 0 },
	SecondaryTwist = { 0, 0, 0.35, 0.48, 0.5, -0.42, 1, 0 },
	SecondaryPy = { 0, 0, 0.4, 0.05, 0.5, 0.38, 0.66, 0, 1, 0 },
	SecondarySy = { 0, 1, 0.35, 0.85, 0.48, 1.13, 0.62, 0.9, 0.8, 1.03, 1, 1 },
	SecondarySx = { 0, 1, 0.35, 1.08, 0.48, 0.92, 0.62, 1.08, 1, 1 },
	SecondaryArm = { 0, 0, 0.35, -1.45, 0.48, 1.95, 0.7, 1.5, 1, 0 },
	SecondaryRaise = { 0, 0, 0.35, 0.35, 0.5, 0.2, 1, 0 },
	-- Flourish: rise (self casts)
	RisePy = { 0, 0, 0.12, -0.15, 0.35, 1.35, 0.6, 1.1, 0.78, 0, 1, 0 },
	RiseSy = { 0, 1, 0.12, 0.82, 0.3, 1.2, 0.6, 1.05, 0.8, 0.84, 0.9, 1.04, 1, 1 },
	RisePitch = { 0, 0, 0.12, 0.12, 0.35, -0.14, 1, 0 },
	RiseRaise = { 0, 0, 0.3, 2.45, 0.65, 2.45, 1, 0 },
	RiseArm = { 0, 0, 0.3, 0.45, 1, 0 },
	-- Flourish: slam (areas, cones, lines)
	SlamPy = { 0, 0, 0.1, -0.12, 0.38, 1.55, 0.5, -0.06, 1, 0 },
	SlamPx = { 0, 0, 0.38, -0.1, 0.5, 0.55, 1, 0 },
	SlamPitch = { 0, 0, 0.1, -0.1, 0.38, -0.28, 0.5, 0.48, 0.75, 0.3, 1, 0 },
	SlamSy = { 0, 1, 0.1, 0.85, 0.38, 1.2, 0.5, 0.66, 0.65, 1.08, 0.8, 0.96, 1, 1 },
	SlamSx = { 0, 1, 0.38, 0.9, 0.5, 1.26, 0.65, 0.95, 1, 1 },
	SlamRaise = { 0, 0, 0.38, 2.6, 0.5, 0.5, 1, 0 },
	SlamArm = { 0, 0, 0.38, -0.35, 0.5, 1.65, 1, 0 },
	-- Flourish: spin (projectiles, targeted, the rest)
	SpinPy = { 0, 0, 0.15, 0.5, 0.5, 0.6, 0.8, 0, 1, 0 },
	SpinSy = { 0, 1, 0.1, 0.88, 0.3, 1.1, 0.8, 0.9, 0.92, 1.03, 1, 1 },
	SpinPitch = { 0, 0, 0.85, 0.14, 1, 0 },
	SpinRaise = { 0, 0, 0.2, 1.45, 0.75, 1.45, 1, 0 },
	-- Level-up: a spin and a big hop
	LevelPy = { 0, 0, 0.1, -0.14, 0.45, 2.3, 0.8, 0, 1, 0 },
	LevelSy = { 0, 1, 0.1, 0.8, 0.25, 1.22, 0.5, 1, 0.8, 0.8, 0.9, 1.05, 1, 1 },
	LevelRaise = { 0, 0, 0.25, 2.65, 0.75, 2.65, 1, 0 },
}

local FLOURISH_OF: { [string]: string } = {
	SelfBuff = "Rise",
	SelfArea = "Rise",
	Counter = "Rise",
	Barrier = "Rise",
	GroundArea = "Slam",
	Cone = "Slam",
	DirectionalLine = "Slam",
	TargetedDash = "Slam",
	DirectionalDash = "Slam",
}

local DURATION = { Primary = 0.32, Secondary = 0.5, Rise = 0.75, Slam = 0.7, Spin = 0.62, Windup = 0, LevelUp = 1.0, Flinch = 0.32 }

-- side 1 = right (or the single Hold / Shoulder), -1 = left; a body with one arm pivot ignores the left calls
local function arms(st: State, side: number, swing: number, raise: number)
	if side > 0 then
		acc.rs += swing
		acc.rr += raise
	elseif #st.ArmsL > 0 then
		acc.ls += swing
		acc.lr += raise
	end
end

local function evalCast(st: State, a: Action, u: number)
	local amp = a.Amp
	local side = if #st.ArmsL > 0 then a.Side else 1 -- one pivot: it always leads
	local whole = if st.HasArms then 1 else 1.7 -- armless bodies put the arm motion into the body
	local kind = a.Kind
	if kind == "Windup" then
		local e = outCubic(u * 2.2) -- wound up early, held until the release
		acc.px -= 0.2 * e * amp
		acc.pitch -= 0.15 * e * amp
		acc.twist += 0.24 * e * side * whole
		acc.sy *= 1 - 0.07 * e * amp
		acc.sx *= 1 + 0.04 * e * amp
		arms(st, side, -0.95 * e, 0.25 * e)
		arms(st, -side, -0.45 * e, 0)
	elseif kind == "Primary" then
		acc.px += curve(K.PrimaryPx, u) * amp
		acc.pitch += curve(K.PrimaryPitch, u) * amp
		acc.twist += curve(K.PrimaryTwist, u) * side * whole * amp
		acc.sx *= amped(curve(K.PrimarySx, u), amp)
		acc.sy *= amped(curve(K.PrimarySy, u), amp)
		arms(st, side, curve(K.PrimaryArm, u), curve(K.PrimaryArmRaise, u))
		arms(st, -side, curve(K.PrimaryOff, u), 0)
	elseif kind == "Secondary" then
		acc.px += curve(K.SecondaryPx, u) * amp
		acc.py += curve(K.SecondaryPy, u) * amp * st.Scale
		acc.pitch += curve(K.SecondaryPitch, u) * amp
		acc.twist += curve(K.SecondaryTwist, u) * side * whole * amp
		acc.sx *= amped(curve(K.SecondarySx, u), amp)
		acc.sy *= amped(curve(K.SecondarySy, u), amp)
		local swing, raise = curve(K.SecondaryArm, u), curve(K.SecondaryRaise, u)
		arms(st, 1, swing, raise)
		arms(st, -1, swing * 0.85, raise)
	elseif kind == "Rise" then
		acc.py += curve(K.RisePy, u) * amp * st.Scale
		acc.pitch += curve(K.RisePitch, u) * amp
		acc.sy *= amped(curve(K.RiseSy, u), amp)
		acc.sx *= amped(2 - curve(K.RiseSy, u), amp * 0.5)
		acc.sz *= amped(2 - curve(K.RiseSy, u), amp * 0.5)
		if not st.HasArms then
			acc.twist += math.sin(math.clamp(u / 0.7, 0, 1) * math.pi) * 0.5 * amp
		end
		local swing, raise = curve(K.RiseArm, u), curve(K.RiseRaise, u)
		arms(st, 1, swing, raise)
		arms(st, -1, swing, raise)
	elseif kind == "Slam" then
		acc.py += curve(K.SlamPy, u) * amp * st.Scale
		acc.px += curve(K.SlamPx, u) * amp
		acc.pitch += curve(K.SlamPitch, u) * amp * (if st.HasArms then 1 else 1.25)
		acc.sy *= amped(curve(K.SlamSy, u), amp)
		acc.sx *= amped(curve(K.SlamSx, u), amp)
		acc.sz *= amped(curve(K.SlamSx, u), amp * 0.8)
		local swing, raise = curve(K.SlamArm, u), curve(K.SlamRaise, u)
		arms(st, 1, swing, raise)
		arms(st, -1, swing, raise)
	elseif kind == "Spin" then
		acc.twist += TAU * outCubic(u / 0.85) * side
		acc.py += curve(K.SpinPy, u) * amp * st.Scale
		acc.pitch += curve(K.SpinPitch, u) * amp
		acc.sy *= amped(curve(K.SpinSy, u), amp)
		local raise = curve(K.SpinRaise, u)
		arms(st, 1, 0.2 * raise, raise)
		arms(st, -1, 0.2 * raise, raise)
	end
end

local function evalDash(st: State, a: Action, t: number)
	local data = a.Data
	local startup, travel = data.Startup, data.Duration
	if data.Teleport then
		-- pinch out over the startup, pop back in
		if t < startup then
			local e = smooth(t / math.max(startup, 0.05))
			acc.sy *= 1 + 0.35 * e
			acc.sx *= 1 - 0.45 * e
			acc.sz *= 1 - 0.45 * e
		end
		return
	end
	if t < startup then
		local e = smooth(t / math.max(startup, 0.03))
		acc.sy *= 1 - 0.14 * e
		acc.sx *= 1 + 0.1 * e
		acc.pitch -= 0.08 * e
		arms(st, 1, -0.5 * e, 0)
		arms(st, -1, -0.5 * e, 0)
	elseif t < startup + travel then
		local u = (t - startup) / math.max(travel, 0.05)
		local e = math.min(u * 4, 1) * (1 - smooth((u - 0.8) / 0.2) * 0.5)
		acc.sx *= 1 + 0.38 * e
		acc.sy *= 1 - 0.16 * e
		acc.sz *= 1 - 0.1 * e
		acc.pitch += 0.32 * e
		arms(st, 1, -1.3 * e, 0.2 * e)
		arms(st, -1, -1.3 * e, 0.2 * e)
	end
end

local function evalFlinch(st: State, a: Action, u: number)
	local away: Vector3 = a.Data -- body-space direction (X forward, Z right)
	local e = if u < 0.15 then outCubic(u / 0.15) else (1 - (u - 0.15) / 0.85) ^ 2
	local angle = 0.26 * e * a.Amp
	acc.pitch += away.X * angle
	acc.roll += away.Z * angle
	acc.px += away.X * 0.35 * e
	acc.pz += away.Z * 0.35 * e
	acc.sy *= 1 - 0.09 * e
	acc.sx *= 1 + 0.05 * e
	acc.sz *= 1 + 0.05 * e
	arms(st, 1, -0.45 * e * away.X, 0.3 * e)
	arms(st, -1, -0.45 * e * away.X, 0.3 * e)
end

local function evalLevel(st: State, u: number)
	acc.py += curve(K.LevelPy, u) * st.Scale
	acc.twist += TAU * smooth((u - 0.1) / 0.62)
	local sy = curve(K.LevelSy, u)
	acc.sy *= sy
	acc.sx *= 1 / math.sqrt(sy)
	acc.sz *= 1 / math.sqrt(sy)
	local raise = curve(K.LevelRaise, u)
	arms(st, 1, 0.3 * raise / 2.65, raise)
	arms(st, -1, 0.3 * raise / 2.65, raise)
end

----------------------------------------------------------------------------------------------------
-- Emotes (t: seconds since it began, w: blend weight)
----------------------------------------------------------------------------------------------------

local function evalEmote(st: State, id: string, t: number, w: number)
	local armless = not st.HasArms
	local s = st.Scale
	local ramp = smooth(t / 0.3)
	local function arm(side: number, swing: number, raise: number)
		arms(st, side, swing * w, raise * w)
	end
	if id == "wave" then
		local wave = math.sin(t * TAU * 2.2)
		arm(1, 0.25 * ramp, (2.55 + 0.35 * wave) * ramp)
		acc.roll -= 0.05 * ramp * w
		acc.roll += (if armless then 0.16 * wave else 0.03 * wave) * w * ramp
		acc.py += (if armless then math.abs(wave) * 0.14 * s else 0) * w
		acc.pitch -= 0.04 * ramp * w
	elseif id == "dance" then
		local beat = t * 2.4
		local hop = math.abs(math.sin(beat * math.pi))
		acc.py += hop * 0.55 * s * w * ramp
		acc.sy *= 1 + (0.09 * (2 * hop - 1)) * w * ramp
		acc.roll += math.sin(beat * math.pi) * 0.17 * w * ramp
		acc.twist += math.sin(beat * math.pi * 0.5) * (if armless then 0.7 else 0.45) * w * ramp
		local sway = math.sin(beat * TAU)
		arm(1, 0.4 * sway, (1.25 + 1.0 * sway) * ramp)
		arm(-1, -0.4 * sway, (1.25 - 1.0 * sway) * ramp)
	elseif id == "cheer" then
		local hp = (t * 1.6) % 1
		local up = math.sin(math.pi * hp)
		acc.py += up * 1.1 * s * w * ramp
		acc.sy *= 1 + (0.15 * up - 0.14 * (1 - up) ^ 6) * w * ramp
		acc.pitch -= 0.08 * up * w * ramp
		local wiggle = math.sin(t * TAU * 3) * 0.15
		arm(1, 0.15, (2.7 + wiggle) * ramp)
		arm(-1, 0.15, (2.7 - wiggle) * ramp)
		if armless then
			acc.twist += math.sin(t * TAU * 1.6) * 0.25 * w
		end
	elseif id == "bow" then
		local e = smooth(t / 0.45) * (1 - smooth((t - 1.9) / 0.55))
		acc.pitch += 0.78 * e * w
		acc.px -= 0.12 * e * w
		acc.sy *= 1 - 0.04 * e * w
		arm(1, 0.55 * e, 0)
		arm(-1, -0.35 * e, 0)
	elseif id == "sit" then
		local e = smooth(t / 0.35)
		local breathe = math.sin(t * 1.8) * 0.012
		acc.py -= 0.3 * e * s * w
		acc.sy *= 1 - (0.28 - breathe) * e * w
		acc.sx *= 1 + 0.12 * e * w
		acc.sz *= 1 + 0.08 * e * w
		acc.pitch -= 0.1 * e * w
		arm(1, 0.55 * e, 0.12 * e)
		arm(-1, 0.55 * e, 0.12 * e)
	elseif id == "laugh" then
		local shake = math.abs(math.sin(t * 7 * math.pi))
		local e = ramp * (1 - smooth((t - 2.6) / 0.4))
		acc.py += shake * 0.13 * s * e * w
		acc.pitch -= (0.2 + 0.06 * math.sin(t * 14)) * e * w
		acc.roll += math.sin(t * 5) * 0.06 * e * w
		acc.sy *= 1 + 0.04 * (2 * shake - 1) * e * w
		arm(1, (0.55 + 0.12 * math.sin(t * 22)) * e, 0.1 * e)
		arm(-1, (0.55 + 0.12 * math.sin(t * 22 + 1)) * e, 0.1 * e)
	elseif id == "point" then
		local e = smooth(t / 0.25) * (1 - smooth((t - 2.1) / 0.4))
		local pump = math.sin(math.clamp(t / 0.9, 0, 1) * TAU * 2) * 0.1
		arm(1, (1.55 + pump) * e, 0.05 * e)
		acc.pitch += (if armless then 0.18 + pump else 0.07) * e * w
		acc.px += (if armless then 0.25 * e else 0.05 * e) * w
		acc.twist -= 0.16 * e * w
	end
end

----------------------------------------------------------------------------------------------------
-- Per frame
----------------------------------------------------------------------------------------------------

local function applyArms(st: State)
	if not st.HasArms then
		return
	end
	-- ArmR: outward = -X rotation; ArmL: outward = +X; swing forward = +Z rotation (kit space)
	for _, arm in st.ArmsR do
		arm.Node.RotOverride = quatOf(CFrame.Angles(0, 0, acc.rs) * CFrame.Angles(-acc.rr, 0, 0) * arm.Rest)
	end
	for _, arm in st.ArmsL do
		arm.Node.RotOverride = quatOf(CFrame.Angles(0, 0, acc.ls) * CFrame.Angles(acc.lr, 0, 0) * arm.Rest)
	end
end

local function releaseArms(st: State)
	for _, arm in st.ArmsR do
		arm.Node.RotOverride = nil
	end
	for _, arm in st.ArmsL do
		arm.Node.RotOverride = nil
	end
end

local function unpose(st: State)
	if st.Posed then
		st.Posed = false
		ToonBody.SetPose(st.Model, nil)
		releaseArms(st)
	end
	st.Prev = nil
	st.Yaw = nil
end

local function walkRef(model: Model): number
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.WalkSpeed > 4 then
		return math.max(humanoid.WalkSpeed, 10)
	end
	local speed = model:GetAttribute("MoveSpeed")
	return if typeof(speed) == "number" and speed > 4 then speed else WALK_REF
end

local function stepBody(st: State, root: BasePart, dt: number, now: number)
	local model = st.Model
	local fx = ToonBody.Get(model)
	if fx ~= st.Fx then
		if st.Fx then
			releaseArms(st)
		end
		st.Fx = fx
		findArms(st, fx)
	end
	local owner = st.Player

	-- velocity, acceleration
	local pos = root.Position
	local flatPos = Vector3.new(pos.X, 0, pos.Z)
	local prev = st.Prev
	if prev == nil or (flatPos - prev).Magnitude > 25 then
		st.Vel, st.Accel = Vector3.zero, Vector3.zero
	else
		local raw = (flatPos - prev) / dt
		local lastVel = st.Vel
		st.Vel = lastVel:Lerp(raw, 1 - math.exp(-dt * 14))
		st.Accel = st.Accel:Lerp((st.Vel - lastVel) / dt, 1 - math.exp(-dt * 10))
	end
	st.Prev = flatPos
	local speed = st.Vel.Magnitude
	local ratio = math.clamp(speed / walkRef(model), 0, 1.6)

	-- smoothed turning
	local targetYaw = ToonBody.YawOf(root.CFrame.LookVector)
	local yaw = st.Yaw
	if yaw == nil then
		yaw = targetYaw
		st.YawVel = 0
	elseif st.DeathAt then
		st.YawVel = 0 -- a falling (ragdolled) root mustn't spin the corpse
	else
		local diff = angleDiff(yaw, targetYaw)
		local turn = diff * (1 - math.exp(-dt * TURN_RATE))
		yaw += turn
		st.YawVel += (turn / dt - st.YawVel) * math.min(dt * 10, 1)
	end
	st.Yaw = yaw
	local facing = CFrame.Angles(0, yaw :: number, 0)
	local fwd = facing.XVector

	-- moving blend, start / stop kicks
	local movingNow = speed > MOVE_THRESHOLD
	if movingNow ~= st.Moving then
		st.Moving = movingNow
		if movingNow then
			st.QV += 0.9
		else
			st.QV -= 1.8 * math.clamp(st.Move, 0, 1)
		end
	end
	st.Move += ((if movingNow then 1 else 0) - st.Move) * (1 - math.exp(-dt * 9))
	local m = st.Move

	local mounted = owner ~= nil and owner:GetAttribute("Mounted") == true
	local skinned = ToonBody.IsSkinned(model)

	resetAcc()

	-- locomotion
	local stepsPerSec = STEP_RATE * math.clamp(ratio, 0.55, 1.5)
	st.Phase = (st.Phase + dt * math.pi * stepsPerSec * (if m > 0.02 then 1 else 0)) % TAU
	local hump = math.abs(math.sin(st.Phase))
	local accelFwd = st.Accel:Dot(fwd)
	local leanTarget = LEAN_SPEED * ratio + math.clamp(accelFwd * LEAN_ACCEL, -0.22, 0.26)
	st.PitchV += (LEAN_K * (leanTarget - st.Pitch) - LEAN_C * st.PitchV) * dt
	st.Pitch += st.PitchV * dt
	local bank = math.clamp(-st.YawVel * 0.035 * math.min(ratio, 1), -0.2, 0.2)
	st.Roll += (bank - st.Roll) * (1 - math.exp(-dt * 8))
	st.QV += (-SQUASH_K * st.Q - SQUASH_C * st.QV) * dt
	st.Q = math.clamp(st.Q + st.QV * dt, -0.35, 0.35)

	if mounted then
		local seat = owner and owner:GetAttribute("MountSeatHeight")
		acc.py += (if typeof(seat) == "number" then seat else DEFAULT_SEAT)
		acc.py += math.sin(now * TAU * 2.6) * 0.12 * m * st.Scale * (if skinned then 0.5 else 1)
		acc.pitch += 0.06 * m + 0.03
		acc.roll += st.Roll * 0.6
		arms(st, 1, 0.7, 0.12)
		arms(st, -1, 0.7, 0.12)
	elseif skinned then
		-- the Walk / Run clips step; only the lean and the bank ride on top
		acc.pitch += st.Pitch * 0.7
		acc.roll += st.Roll
	else
		m = if st.Dash then m * 0.15 else m -- a dash stretches instead of stepping
		acc.py += hump * HOP * st.Scale * m * math.clamp(ratio, 0.6, 1.2)
		local sq = 1 + STEP_SQUASH * m * (2 * hump - 1)
		acc.sy *= sq
		acc.sx *= 1 / math.sqrt(sq)
		acc.sz *= 1 / math.sqrt(sq)
		acc.pitch += st.Pitch
		acc.roll += st.Roll + math.sin(st.Phase) * 0.07 * m
		acc.twist += math.sin(st.Phase) * 0.06 * m
		local swing = math.sin(st.Phase) * ARM_SWING * m * math.clamp(ratio, 0.5, 1.2)
		if #st.ArmsL == 0 then
			swing *= 0.5 -- a single held prop (Vex, Maren) bobs instead of swinging
		end
		arms(st, 1, swing, 0.08 * m)
		arms(st, -1, -swing, 0.08 * m)
		acc.sy *= 1 + st.Q
		acc.sx *= 1 - st.Q * 0.5
		acc.sz *= 1 - st.Q * 0.5
	end

	-- emote (players only)
	local emote = owner and owner:GetAttribute("Emote")
	if typeof(emote) ~= "string" or emote == "" or mounted then
		emote = nil
	end
	if emote ~= st.EmoteId then
		st.EmoteId = emote
		st.EmoteStopped = false
		if emote then
			st.EmoteShown = emote
			st.EmoteAt = now
		end
	end
	if st.EmoteId and not st.EmoteStopped and st.Move > 0.5 and now - st.EmoteAt > 0.4 then
		st.EmoteStopped = true
		if owner == player and os.clock() - sentStop > 0.5 then
			sentStop = os.clock()
			HeroAnimator._sendStop()
		end
	end
	local emoteOn = st.EmoteId ~= nil and not st.EmoteStopped
	st.EmoteW += ((if emoteOn then 1 else 0) - st.EmoteW) * (1 - math.exp(-dt * (if emoteOn then 10 else 12)))
	if st.EmoteW > 0.01 and st.EmoteShown and not skinned then
		evalEmote(st, st.EmoteShown :: string, now - st.EmoteAt, st.EmoteW)
	end

	-- actions
	if skinned then
		st.Cast, st.Dash = nil, nil -- HeroBody plays the cast and dash clips
	end
	local cast = st.Cast
	if cast then
		local t = now - cast.Start
		if cast.Kind == "Windup" then
			if t > cast.Duration + 0.4 then
				st.Cast = nil -- the release never came (interrupted)
			else
				evalCast(st, cast, t / math.max(cast.Duration, 0.05))
			end
		else
			local u = cast.U0 + (t / cast.Duration) * (1 - cast.U0)
			if u >= 1 then
				st.Cast = nil
			else
				evalCast(st, cast, u)
			end
		end
	end
	local dash = st.Dash
	if dash then
		local t = now - dash.Start
		local data = dash.Data
		if t >= data.Startup + data.Duration then
			st.Dash = nil
			if data.Teleport then
				st.QV += 3.2 -- pop back in
			elseif not data.Leap then
				st.QV -= 3.6 -- land squash
				st.PitchV -= 2.5
			end
		elseif data.Leap then
			local u = t / math.max(data.Duration, 0.1)
			local e = math.sin(math.clamp(u, 0, 1) * math.pi)
			acc.sy *= 1 + 0.16 * e
			acc.sx *= 1 - 0.08 * e
			acc.pitch -= 0.1 * e
			arms(st, 1, 0.4 * e, 1.6 * e)
			arms(st, -1, 0.4 * e, 1.6 * e)
		else
			evalDash(st, dash, t)
		end
	end
	local flinch = st.Flinch
	if flinch then
		local u = (now - flinch.Start) / flinch.Duration
		if u >= 1 then
			st.Flinch = nil
		else
			evalFlinch(st, flinch, u)
		end
	end
	local level = st.Level
	if level then
		local u = (now - level.Start) / level.Duration
		if u >= 1 then
			st.Level = nil
			st.QV -= 2.6
		else
			evalLevel(st, u)
		end
	end

	-- death: topple away from the killer (or backward), bounce, sink
	if st.DeathAt and skinned then
		resetAcc() -- HeroBody plays the Death clip
	elseif st.DeathAt then
		local t = now - st.DeathAt
		local dir = st.DeathDir
		local fall = math.clamp(t / 0.42, 0, 1)
		local angle = 1.45 * fall * fall
		if t > 0.42 then
			angle = 1.45 - 0.18 * math.sin(math.clamp((t - 0.42) / 0.3, 0, 1) * math.pi)
		end
		acc.pitch = dir.X * angle
		acc.roll = dir.Z * angle
		acc.twist = 0
		local sink = smooth((t - 0.8) / 0.7)
		acc.px, acc.pz = 0, 0
		acc.py = -3 * sink * st.Scale
		local impact = if t > 0.42 then math.max(0, 1 - (t - 0.42) / 0.25) else 0
		acc.sx, acc.sy, acc.sz = 1 + 0.1 * impact, 1 - 0.15 * impact, 1 + 0.1 * impact
		local shrink = 1 - 0.35 * sink
		acc.sx *= shrink
		acc.sy *= shrink
		acc.sz *= shrink
		acc.rs, acc.rr, acc.ls, acc.lr = 0.3, 1.2 * fall, 0.3, 1.2 * fall
	end

	local offset = CFrame.new(acc.px, acc.py, acc.pz)
		* CFrame.Angles(0, acc.twist, 0)
		* CFrame.Angles(acc.roll, 0, 0)
		* CFrame.Angles(0, 0, -acc.pitch)
	local scale = Vector3.new(math.clamp(acc.sx, 0.4, 1.8), math.clamp(acc.sy, 0.4, 1.8), math.clamp(acc.sz, 0.4, 1.8))
	ToonBody.SetPose(model, offset, scale, yaw)
	applyArms(st)
	st.Posed = true
end

local function step(dt: number)
	dt = math.clamp(dt, 1 / 240, 1 / 20)
	local now = os.clock()
	local camera = workspace.CurrentCamera
	local focus = if camera then camera.Focus.Position else Vector3.zero
	for model in tracked do
		if model.Parent == nil then
			tracked[model] = nil
			local st = states[model]
			if st then
				states[model] = nil
				ToonBody.SetPose(model, nil)
			end
			continue
		end
		local st = states[model]
		if not ToonBody.Has(model) then
			if st then
				unpose(st)
				st.DeathAt = nil
				st.Fx = nil
			end
			continue
		end
		local root = rootOf(model)
		if not root then
			continue
		end
		st = stateOf(model)
		local s = st :: State
		if model:GetAttribute("Downed") == true then
			unpose(s) -- ToonBody's own slump
			continue
		end
		local d = root.Position - focus
		if d.X * d.X + d.Z * d.Z > CULL_RANGE * CULL_RANGE then
			unpose(s)
			continue
		end
		if not alive(model) then
			if not s.DeathAt then
				s.DeathAt = now
				local away = Vector3.new(-1, 0, 0) -- backward
				if s.WoundDir and now - s.WoundAt < 1.5 then
					away = s.WoundDir
				end
				s.DeathDir = away
				s.Cast, s.Dash, s.Flinch, s.Level = nil, nil, nil, nil
				ToonBody.HoldDeath(model, DEATH_HOLD)
			end
		elseif s.DeathAt then
			s.DeathAt = nil
		end
		local owner = s.Player
		if owner then
			local at = pendingLevel[owner]
			if at then
				pendingLevel[owner] = nil
				if now - at < 0.5 and not s.DeathAt then
					setAction(s, "Level", "LevelUp", DURATION.LevelUp)
				end
			end
		end
		stepBody(s, root, dt, now)
	end
end

----------------------------------------------------------------------------------------------------
-- Cast and combat events
----------------------------------------------------------------------------------------------------

local function animatable(model: any): State?
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not ToonBody.Has(model) then
		return nil
	end
	return stateOf(model)
end

local function slotOf(model: Model, abilityId: string): string?
	if Loadout and type(Loadout.SlotOf) == "function" then
		local ok, slot = pcall(Loadout.SlotOf, model, abilityId)
		if ok then
			return slot
		end
	end
	return nil
end

local function flourishOf(definition: any): string
	return FLOURISH_OF[definition and definition.Targeting] or "Spin"
end

local function onCastStarted(data: any)
	local st = animatable(data.Caster)
	if not st or typeof(data.Duration) ~= "number" or data.Duration < 0.12 then
		return
	end
	local definition = AbilityDefinitions[data.AbilityId]
	if definition and (definition.Targeting == "TargetedDash" or definition.Targeting == "DirectionalDash") then
		return -- the dash's own crouch covers a brace
	end
	local combo = if typeof(data.ComboStep) == "number" then data.ComboStep else 0
	local slot = slotOf(st.Model, data.AbilityId)
	setAction(st, "Cast", "Windup", data.Duration, if combo % 2 == 0 then 1 else -1, if slot == "R" then 1.3 else 1)
end

local function onAbilityFired(data: any)
	local st = animatable(data.Caster)
	if not st or st.DeathAt then
		return
	end
	local definition = AbilityDefinitions[data.AbilityId]
	if not definition then
		return
	end
	local targeting = definition.Targeting
	if targeting == "TargetedDash" or targeting == "DirectionalDash" then
		return -- Dash / LeapStarted animate it
	end
	local slot = slotOf(st.Model, data.AbilityId) or "Primary"
	local combo = if typeof(data.ComboStep) == "number" then data.ComboStep else 0
	local side = if combo % 2 == 0 then 1 else -1
	local wound = st.Cast ~= nil and st.Cast.Kind == "Windup"
	if slot == "Primary" then
		setAction(st, "Cast", "Primary", DURATION.Primary, side, 1, if wound then 0.12 else 0)
	elseif slot == "Secondary" then
		setAction(st, "Cast", "Secondary", DURATION.Secondary, side, 1.1, if wound then 0.35 else 0)
	else
		local kind = flourishOf(definition)
		local amp = if slot == "R" then 1.3 elseif slot == "Space" then 0.8 else 1
		setAction(st, "Cast", kind, DURATION[kind] or 0.65, side, amp, if wound and kind ~= "Spin" then 0.1 else 0)
	end
end

local function onDash(data: any)
	local st = animatable(data.Caster)
	if not st then
		return
	end
	local startup = if typeof(data.Startup) == "number" then data.Startup else 0
	local duration = if typeof(data.Duration) == "number" then data.Duration else 0.2
	if st.Cast and st.Cast.Kind == "Windup" then
		st.Cast = nil
	end
	setAction(st, "Dash", "Dash", startup + duration, 1, 1, 0, {
		Startup = startup,
		Duration = duration,
		Teleport = data.Teleport == true,
	})
end

local function onLeapStarted(data: any)
	local st = animatable(data.Caster)
	if not st then
		return
	end
	local duration = if typeof(data.Duration) == "number" then data.Duration else 0.5
	setAction(st, "Dash", "Leap", duration, 1, 1, 0, { Startup = 0, Duration = duration + 0.3, Leap = true })
end

local function onLeapLanded(data: any)
	local st = animatable(data.Caster)
	if not st then
		return
	end
	st.Dash = nil
	st.QV -= 5
	st.PitchV += 3
end

local function onDamage(data: any)
	local target = data.Target
	local st = animatable(target)
	if not st or st.DeathAt then
		return
	end
	local amount = (tonumber(data.Amount) or 0) - (tonumber(data.Absorbed) or 0)
	if amount <= 0 then
		return
	end
	local root = rootOf(target)
	if not root then
		return
	end
	local away: Vector3? = nil
	local source = data.Source
	local sourceRoot = typeof(source) == "Instance" and source:IsA("Model") and rootOf(source) or nil
	if sourceRoot and sourceRoot ~= root then
		local d = root.Position - sourceRoot.Position
		d = Vector3.new(d.X, 0, d.Z)
		if d.Magnitude > 0.1 then
			away = d.Unit
		end
	end
	local yaw = st.Yaw or ToonBody.YawOf(root.CFrame.LookVector)
	local facing = CFrame.Angles(0, yaw, 0)
	local localAway: Vector3
	if away then
		localAway = Vector3.new(away:Dot(facing.XVector), 0, away:Dot(facing.ZVector))
		if localAway.Magnitude > 1e-3 then
			localAway = localAway.Unit
		else
			localAway = Vector3.new(-1, 0, 0)
		end
	else
		localAway = Vector3.new(-1, 0, 0)
	end
	st.WoundDir, st.WoundAt = localAway, os.clock()
	local maxHealth = target:GetAttribute("MaxHealth")
	local heavy = if typeof(maxHealth) == "number" and maxHealth > 0 then math.clamp(amount / maxHealth * 6, 0, 0.6) else 0
	setAction(st, "Flinch", "Flinch", DURATION.Flinch, 1, 1 + heavy, 0, localAway)
end

local function onCastCancelled(data: any)
	local st = animatable(data.Target)
	if st and st.Cast and st.Cast.Kind == "Windup" then
		st.Cast = nil
	end
end

local HANDLERS: { [string]: (any) -> () } = {
	CastStarted = onCastStarted,
	AbilityFired = onAbilityFired,
	Dash = onDash,
	LeapStarted = onLeapStarted,
	LeapLanded = onLeapLanded,
	Damage = onDamage,
	CastCancelled = onCastCancelled,
}

----------------------------------------------------------------------------------------------------
-- API
----------------------------------------------------------------------------------------------------

-- Cosmetic one-shot on a body (other controllers: quest rewards, NPC scenes...).
function HeroAnimator.Play(model: Model, kind: string)
	local st = animatable(model)
	if not st then
		return
	end
	if kind == "LevelUp" then
		setAction(st, "Level", "LevelUp", DURATION.LevelUp)
	elseif kind == "Flinch" then
		setAction(st, "Flinch", "Flinch", DURATION.Flinch, 1, 1, 0, Vector3.new(-1, 0, 0))
	elseif kind == "Flourish" then
		setAction(st, "Cast", "Rise", DURATION.Rise)
	elseif (DURATION[kind] or 0) > 0 then
		setAction(st, "Cast", kind, DURATION[kind])
	end
end

-- Asks the server to stop the local player's emote (they moved). Replaced in Start once the remote is found.
function HeroAnimator._sendStop() end

function HeroAnimator.Start()
	local function track(instance: Instance)
		if instance:IsA("Model") then
			tracked[instance] = true
		end
	end
	for _, m in CollectionService:GetTagged("Combatant") do
		track(m)
	end
	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(track)
	if player then
		if player.Character then
			track(player.Character)
		end
		player.CharacterAdded:Connect(track)
	end

	-- level-ups: the server-set player attribute OnlineLevel rising
	local function watchPlayer(p: Player)
		local last = p:GetAttribute("OnlineLevel")
		p:GetAttributeChangedSignal("OnlineLevel"):Connect(function()
			local level = p:GetAttribute("OnlineLevel")
			if typeof(level) == "number" and typeof(last) == "number" and level > last then
				pendingLevel[p] = os.clock()
			end
			last = level
		end)
		p.CharacterAdded:Connect(track)
		if p.Character then
			track(p.Character)
		end
	end
	for _, p in Players:GetPlayers() do
		watchPlayer(p)
	end
	Players.PlayerAdded:Connect(watchPlayer)
	Players.PlayerRemoving:Connect(function(p)
		pendingLevel[p] = nil
	end)

	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes")
		local combatEvent = remotes:WaitForChild("CombatEvent") :: RemoteEvent
		combatEvent.OnClientEvent:Connect(function(kind, data)
			local handler = HANDLERS[kind]
			if handler and type(data) == "table" then
				local ok, err = pcall(handler, data)
				if not ok then
					warn(`[HeroAnimator] {kind}: {err}`)
				end
			end
		end)
	end)
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes")
		local action = remotes:WaitForChild("OnlineAction", 30)
		if action and action:IsA("RemoteEvent") then
			HeroAnimator._sendStop = function()
				action:FireServer("Emote", "")
			end
		end
	end)

	-- before ToonBody (Camera + 1), which places the body with this frame's pose
	RunService:BindToRenderStep("HeroAnimator", Enum.RenderPriority.Camera.Value, function(dt)
		local ok, err = pcall(step, dt)
		if not ok then
			warn(`[HeroAnimator] {err}`)
		end
	end)
end

local _ = Emotes
return HeroAnimator
