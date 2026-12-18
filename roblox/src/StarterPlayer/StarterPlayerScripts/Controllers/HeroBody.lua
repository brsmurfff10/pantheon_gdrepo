-- Champion bodies as skinned toon meshes (ONLINE.md "Wave 5: One World, One Style", Bodies): every champion is a
-- rigged Blender body on the shared toon humanoid rig (vfx/heroes/toon_humanoid_base.blend), cloned from
-- ReplicatedStorage.VfxMeshes.Heroes.<Champ> (imported from vfx/Roblox/HeroBodies<N>.glb), its Bones driven every
-- frame from HeroKits/<Champ> (rest pose) and HeroKits/HeroClips (the clips all champions share). Both are made by
-- roblox/tools/hero_to_roblox.py; the bone math is MobBody's (Trials/MobBody.lua, MobKits conventions).
--
-- ToonBody owns the character: for a champion with a HeroKit whose mesh is imported it hides the avatar, drops the old
-- reel figure and calls HeroBody.Draw every frame with the feet, facing, HeroAnimator's pose and the status look
-- (hidden / see-through / stone / gilded / Downed), then HeroBody.Flush moves every body at once. A champion
-- without its mesh keeps the reel figure (ToonBody's fallback).
--
-- The clip state machine (highest first):
--   Death (held, then fades) > Downed (Knockdown held; ReviveProgress scrubs GetUp) > Petrified / Gilded / Frozen
--   (the pose freezes) > Stunned / Charmed (Stun loop) > an action (casts, attacks, dash, hit, knock-up) > an emote
--   (player attribute Emote) or the ride pose (player attribute Mounted) > Idle / Walk / Run by ground speed.
--   While moving, an action plays on the upper body only and the legs keep the locomotion clip.
-- Actions come from CombatEvent: CastStarted winds the clip up so its strike lands when the cast fires; AbilityFired
-- by slot (Primary: the kit's Primary role, Attack1/2/3 by ComboStep; Secondary: Attack3 or CastTwoHand; Q/E/R by the
-- ability's Targeting: self casts CastTwoHand, areas / cones / lines Slam, the rest CastQuick or Attack3);
-- Dash / LeapStarted: Dash; Damage: Hit (rate-limited); ForcedMovement on this body: Hit, or Knockdown + GetUp when
-- it lasts long.
--
-- API (ToonBody calls the first four; the rest are for FX):
--   HeroBody.Available(champ) -> boolean         a HeroKit and its imported mesh exist
--   HeroBody.Draw(model, champ, state)           one frame (state: Feet, Yaw, Pose, Alive, Downed, Opacity, Tint;
--                                                Preview = true: a UI preview body (LookPicker's ViewportFrame): always
--                                                posed, whatever the camera distance, and placed at once instead of
--                                                through Flush's workspace BulkMoveTo)
--   HeroBody.Flush()                             BulkMoves every drawn body (end of ToonBody's step)
--   HeroBody.Release(model)                      drops the body (character gone, or the champion changed)
--   HeroBody.Has(model) -> boolean
--   HeroBody.GetBone(model, role) -> Bone?       role: "Right" / "Left" (hands), "Weapon" / "WeaponL" (held props'
--                                                grip, bone +Y along the grip), "Head", "Chest". Bones are
--                                                Attachments: parent effects or Beams to them.
--   HeroBody.HandPosition(model, role) -> Vector3?   that bone's world position (WorldPosition)
--   HeroBody.Look(model) -> { Feet, Speed, Opacity, Acting, Main, Dead }?   this frame's body state (CosmeticFx)
--   HeroBody.Play(model, role, rate?)            plays a HeroClips role once (cosmetic: "Cheer", "Emote_bow", ...)
--   HeroBody.Proxy(model)                        what ToonBody.Get returns for a skinned body: SetNodeRotation is
--                                                a no-op (the clips own the arms), GetModel gives the body model

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local HeroBody = {}

local Controllers = script.Parent
local SkinJoint = require(Controllers:WaitForChild("SkinJoint"))
local kitsFolder = Controllers.Parent:WaitForChild("HeroKits")

local AbilityDefinitions: any = nil
local Loadout: any = nil
do
	local shared = ReplicatedStorage:WaitForChild("Shared")
	local ok, defs = pcall(function()
		return require(shared:WaitForChild("AbilityDefinitions"))
	end)
	AbilityDefinitions = if ok then defs else {}
	local ok2, lo = pcall(function()
		return require(shared:WaitForChild("Loadout", 5))
	end)
	Loadout = if ok2 then lo else nil
end

local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local FACE_X = CFrame.Angles(0, -math.pi / 2, 0) -- ToonBody's yaw is the authored +X; the facing frame looks down -Z
local BLEND_TIME = 0.12 -- s: cross-fade between clips
local ACTION_BLEND = 0.08
local SPEED_SMOOTH = 0.1
local STAND_SPEED = 1.4 -- studs/s: below this, Idle
local WALK_RATIO = 0.55 -- of the walk speed reference: below this, Walk
local WALK_CLIP_SPEED = 6.5 -- studs/s the Walk clip's stride is authored for
local RUN_CLIP_SPEED = 17 -- studs/s the Run clip's stride is authored for
local TURN_RATE = 14 -- 1/s: how fast the body turns onto its facing (exponential)
local AIM_HOLD = 0.35 -- s after an attack or cast: keep facing the aim before turning back to the run
local BACKPEDAL_ANGLE = math.rad(110) -- moving this far off the aim while acting: the legs play the stride backwards
-- Strafing while acting (the body keeps facing the aim): there is only a forward stride, so the hips turn the legs
-- onto the way the hero is going (TWIST_LEGS of the angle, at most TWIST_MAX) and the spine turns the chest back
-- onto the aim, spread over its three bones. Backpedalling, the legs turn onto the reverse of the motion instead.
local TWIST_LEGS = 0.85
local TWIST_MAX = math.rad(80)
local TWIST_RATE = 12
local UP = Vector3.yAxis
-- actions that go the way the body moves (not at the aim)
local MOVE_FACING = { Dash = true, Roll = true, Hit = true, Knockdown = true, GetUp = true }
local MOVING_LEGS = 0.35 -- locomotion weight above which an action plays on the upper body only
local HIT_COOLDOWN = 0.45
local KNOCKDOWN_MIN = 0.45 -- s: forced movement at least this long knocks the body down
local DEATH_FADE_AFTER = 0.9 -- s after the Death clip ends
local DEATH_FADE = 0.6
local FAR_DISTANCE = 300 -- studs from the camera: placed, but no bone updates
local GRIP_BONES = { Right = "RightHand", Left = "LeftHand", Weapon = "Weapon", WeaponL = "WeaponL", Head = "Head", Chest = "Spine2" }
-- legs + hips: the locomotion clip keeps these while an action plays on a moving body
local LOWER = {
	Hips = true, LeftUpLeg = true, LeftLeg = true, LeftFoot = true, LeftToeBase = true,
	RightUpLeg = true, RightLeg = true, RightFoot = true, RightToeBase = true,
}
local EMOTE_ROLE: { [string]: string } = {
	wave = "Emote_wave", cheer = "Emote_cheer", dance = "Emote_dance", sit = "Emote_sit", bow = "Emote_bow",
	laugh = "Emote_laugh", point = "Emote_point",
}
local SELF_TARGETING = { SelfBuff = true, SelfArea = true, Counter = true, Barrier = true }
local SLAM_TARGETING = { GroundArea = true, Cone = true, DirectionalLine = true }
local DASH_TARGETING = { TargetedDash = true, DirectionalDash = true }
local MELEE_PRIMARY = { Attack = true }

-- ------------------------------------------------------------------ kits

local clipSet: any = nil
local clipBoneIndex: { [string]: number } = {}
local prepared: { [string]: any } = {}

local function loadClips()
	if clipSet ~= nil then
		return clipSet
	end
	local module = kitsFolder:FindFirstChild("HeroClips")
	local ok, result = false, nil
	if module and module:IsA("ModuleScript") then
		ok, result = pcall(require, module)
	end
	clipSet = if ok and type(result) == "table" then result else false
	if clipSet then
		for i, name in clipSet.Bones do
			clipBoneIndex[name] = i
		end
	end
	return clipSet
end

local function meshesFolder(): Instance?
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	return root and root:FindFirstChild("Heroes")
end

local function cf7(v): CFrame
	return CFrame.new(v[1], v[2], v[3], v[4], v[5], v[6], v[7])
end

local function mainMeshPart(root: Instance, name: string): MeshPart?
	if root:IsA("MeshPart") then
		return root
	end
	local named = root:FindFirstChild(name, true)
	if named and named:IsA("MeshPart") then
		return named
	end
	return root:FindFirstChildWhichIsA("MeshPart", true)
end

local function findBones(root: Instance, kit): { Bone? }
	local byName: { [string]: Bone } = {}
	for _, d in root:GetDescendants() do
		if d:IsA("Bone") then
			byName[d.Name] = d
		end
	end
	local out = {}
	local prefix = kit.HeroId .. "_"
	for i, name in kit.Bones do
		out[i] = byName[name] or byName[string.sub(name, #prefix + 1)]
	end
	return out
end

local function restInPart(bone: Bone, main: BasePart): CFrame
	local chain = bone.CFrame
	local p = bone.Parent
	while p and p:IsA("Bone") do
		chain = p.CFrame * chain
		p = p.Parent
	end
	local holder = if p and p:IsA("BasePart") then p else main
	return main.CFrame:ToObjectSpace(holder.CFrame * chain)
end

-- Kit + import checks for one champion (nil: no kit, or its mesh isn't imported yet).
local function prepare(champ: string)
	local cached = prepared[champ]
	if cached then
		return cached
	elseif cached == false then
		return nil
	end
	local clips = loadClips()
	local module = kitsFolder:FindFirstChild(champ)
	if not clips or not module or not module:IsA("ModuleScript") then
		prepared[champ] = false
		return nil
	end
	local folder = meshesFolder()
	local template = folder and folder:FindFirstChild(champ)
	if not template then
		return nil -- may be imported later: look again next time
	end
	local ok, kit = pcall(require, module)
	if not ok or type(kit) ~= "table" then
		prepared[champ] = false
		warn(`[HeroBody] {champ}: bad HeroKit ({kit})`)
		return nil
	end
	local main = mainMeshPart(template, champ)
	if not main then
		prepared[champ] = false
		warn(`[HeroBody] {champ}: no MeshPart in VfxMeshes.Heroes.{champ}`)
		return nil
	end
	local n = #kit.Bones
	local rest, restWorld = table.create(n), table.create(n)
	local track = table.create(n) -- kit bone -> HeroClips track index
	local lower = table.create(n)
	local prefix = kit.HeroId .. "_"
	for i = 1, n do
		rest[i] = cf7(kit.Rest[i])
		local p = kit.Parents[i]
		restWorld[i] = if p > 0 then restWorld[p] * rest[i] else rest[i]
		local bare = string.sub(kit.Bones[i], #prefix + 1)
		track[i] = clipBoneIndex[bare] or 0
		lower[i] = LOWER[bare] == true
	end
	local info = { Kit = kit, Template = template, G = CFrame.identity, Conj = {}, Dense = {}, Track = track, Lower = lower }
	-- G: model space -> MeshPart space; K: per-bone local axis difference (MobBody.prepare)
	local bones = findBones(template, kit)
	local imported = {}
	local sumA, sumB, count = Vector3.zero, Vector3.zero, 0
	for i = 1, n do
		local b = bones[i]
		if b then
			imported[i] = restInPart(b, main)
			sumA += restWorld[i].Position
			sumB += imported[i].Position
			count += 1
		end
	end
	if count < n then
		warn(`[HeroBody] {champ}: {n - count} of {n} kit bones are missing from the imported mesh`)
	end
	if count > 0 then
		local best, bestErr = CFrame.identity, math.huge
		for _, rot in { CFrame.identity, HALF_TURN } do
			local t = sumB / count - rot:VectorToWorldSpace(sumA / count)
			local g = CFrame.new(t) * rot
			local err = 0
			for i = 1, n do
				if imported[i] then
					err += ((g * restWorld[i]).Position - imported[i].Position).Magnitude
				end
			end
			if err < bestErr then
				best, bestErr = g, err
			end
		end
		info.G = best
		if bestErr / count > 0.05 then
			warn(`[HeroBody] {champ}: imported bones are {string.format("%.2f", bestErr / count)} studs off the kit's rest pose`)
		end
		for i = 1, n do
			if imported[i] then
				local k = (best * restWorld[i]):ToObjectSpace(imported[i]).Rotation
				local _, angle = k:ToAxisAngle()
				if math.abs(angle) > 1e-3 then
					info.Conj[i] = k
				end
			end
		end
	end
	prepared[champ] = info
	return info
end

-- Per-frame Transforms of one clip for one kit (expanded once).
local function denseClip(info, clipName: string)
	local dense = info.Dense[clipName]
	if dense then
		return dense
	end
	local clip = clipSet and clipSet.Clips[clipName]
	if not clip then
		return nil
	end
	local frames = clip.Frames
	local tracks = {}
	for i = 1, #info.Kit.Bones do
		local keys = info.Track[i] > 0 and clip.Keys[info.Track[i]]
		if keys then
			local count = #keys // 8
			local cfs, fs = table.create(count), table.create(count)
			for k = 0, count - 1 do
				local o = k * 8
				fs[k + 1] = keys[o + 1]
				cfs[k + 1] = CFrame.new(keys[o + 2], keys[o + 3], keys[o + 4], keys[o + 5], keys[o + 6], keys[o + 7], keys[o + 8])
			end
			local conj = info.Conj[i]
			local out = table.create(frames)
			local seg = 1
			for f = 0, frames - 1 do
				while seg < count and fs[seg + 1] < f do
					seg += 1
				end
				local cf
				if count == 1 or f <= fs[1] then
					cf = cfs[1]
				elseif seg >= count then
					cf = cfs[count]
				else
					local fa, fb = fs[seg], fs[seg + 1]
					cf = cfs[seg]:Lerp(cfs[seg + 1], (f - fa) / math.max(fb - fa, 1e-6))
				end
				if conj then
					cf = conj:Inverse() * cf * conj
				end
				out[f + 1] = cf
			end
			tracks[i] = out
		end
	end
	dense = { Fps = clip.Fps, Frames = frames, Loop = clip.Loop, Length = clip.Length, Tracks = tracks }
	info.Dense[clipName] = dense
	return dense
end

local function clipOf(role: string): string?
	return clipSet and clipSet.Roles[role] or nil
end

local function lengthOf(clipName: string): number
	local c = clipSet and clipSet.Clips[clipName]
	return c and c.Length or 0
end

local function impactOf(clipName: string): number
	local i = clipSet and clipSet.Impacts and clipSet.Impacts[clipName]
	return if typeof(i) == "number" then i else lengthOf(clipName) * 0.45
end

-- ------------------------------------------------------------------ bodies

type Action = { Clip: string, Start: number, Rate: number, Ends: number, Upper: boolean, Ability: string? }

local bodies: { [Model]: any } = {}
local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local function cosmetic(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = true
end

local function createBody(model: Model, champ: string, info)
	local clone = info.Template:Clone()
	local visual: Model
	if clone:IsA("Model") then
		visual = clone
	else
		visual = Instance.new("Model")
		clone.Parent = visual
	end
	visual.Name = "HeroBody"
	local main = mainMeshPart(visual, champ) :: MeshPart
	-- bind each skinned mesh to the part holding its bones (else it ignores them and stays in its T-pose)
	SkinJoint.Bind(visual)
	local body = {
		Model = model,
		Champion = champ,
		Info = info,
		Visual = visual,
		Main = main,
		Parts = {},
		Base = {} :: { [BasePart]: number }, -- template transparency: the rig's RootPart is 1 and stays hidden
		Offsets = {},
		Bones = findBones(visual, info.Kit),
		GInv = info.G:Inverse(),
		Last = {},
		Blend = nil,
		BlendAt = 0,
		BlendTime = BLEND_TIME,
		Key = "",
		Clip = nil,
		ClipStart = 0,
		LoopT = math.random() * 4,
		Speed = 0,
		PrevPos = nil,
		Action = nil :: Action?,
		HitAt = -math.huge,
		DeathAt = nil,
		DownedAt = nil,
		Frozen = nil,
		Look = "",
		Fade = -1,
		EmoteId = nil,
		EmoteAt = 0,
		Feet = nil,
		Yaw = nil,
	}
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			cosmetic(d)
			body.Base[d] = d.Transparency
			table.insert(body.Parts, d)
			table.insert(body.Offsets, main.CFrame:ToObjectSpace(d.CFrame))
		end
	end
	local byRole = {}
	for role, bare in GRIP_BONES do
		for i, name in info.Kit.Bones do
			if name == champ .. "_" .. bare then
				byRole[role] = body.Bones[i]
			end
		end
	end
	body.Grips = byRole
	visual.Parent = model -- inside the character: its Highlight (status glows, hit flashes) covers the body
	return body
end

local function destroyBody(body)
	if body.Visual then
		body.Visual:Destroy()
	end
end

-- Samples `clipName` at time t into out[i] (bone Transforms); `mask`: only bones where mask(i) is true.
local function sample(body, clipName: string, t: number, out: { CFrame }, mask: ((number) -> boolean)?)
	local clip = denseClip(body.Info, clipName)
	if not clip then
		return false
	end
	local f = t * clip.Fps
	local last = clip.Frames - 1
	if clip.Loop and last > 0 then
		f %= last
	else
		f = math.clamp(f, 0, last)
	end
	local i0 = math.floor(f)
	local i1 = math.min(i0 + 1, last)
	local u = f - i0
	for i in body.Bones do
		if mask and not mask(i) then
			continue
		end
		local track = clip.Tracks[i]
		out[i] = if track then track[i0 + 1]:Lerp(track[i1 + 1], u) else CFrame.identity
	end
	return true
end

local scratch: { CFrame } = {}

-- ToonBody's yaw convention (authored +X turned onto the direction).
local function yawOfDir(d: Vector3): number
	return math.atan2(-d.X, -d.Z) + math.pi / 2
end

local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local function setClip(body, key: string, now: number, blendTime: number?)
	if body.Key ~= key then
		if body.Key ~= "" then
			body.Blend, body.BlendAt = table.clone(body.Last), now
			body.BlendTime = blendTime or BLEND_TIME
		end
		body.Key = key
	end
end

local function apply(body, now: number)
	local blend = body.Blend
	local w = 1
	if blend then
		w = math.clamp((now - body.BlendAt) / body.BlendTime, 0, 1)
		if w >= 1 then
			body.Blend = nil
			blend = nil
		end
	end
	for i, bone in body.Bones do
		local cf = scratch[i] or CFrame.identity
		if blend then
			cf = (blend[i] or CFrame.identity):Lerp(cf, w)
		end
		body.Last[i] = cf
		if bone then
			bone.Transform = cf
		end
	end
end

-- Turns a posed bone about the world's up axis by `angle` (on top of the clip's pose), its children with it.
local function twistBone(body, name: string, angle: number)
	local i = clipBoneIndex[name]
	local bone = i and body.Bones[i]
	if not bone then
		return
	end
	local axis = bone.TransformedWorldCFrame.Rotation:VectorToObjectSpace(UP)
	bone.Transform = bone.Transform * CFrame.fromAxisAngle(axis, angle)
end

local function setLook(body, opacity: number, tint: Color3)
	local key = string.format("%.2f/%s", opacity, tostring(tint))
	if key == body.Look then
		return
	end
	body.Look = key
	body.Opacity = opacity
	for _, p in body.Parts do
		p.Transparency = math.max(1 - opacity, body.Base[p] or 0)
		if p:IsA("MeshPart") then
			p.Color = tint
		end
	end
end

local function statusActive(model: Model, status: string, serverNow: number): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > serverNow
end

local function walkRef(model: Model): number
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.WalkSpeed > 4 then
		return math.max(humanoid.WalkSpeed, 10)
	end
	local speed = model:GetAttribute("MoveSpeed")
	return if typeof(speed) == "number" and speed > 4 then speed else 16
end

local function startAction(body, clipName: string?, start: number, rate: number, ability: string?)
	if not clipName or not clipSet or not clipSet.Clips[clipName] then
		return
	end
	local len = lengthOf(clipName)
	body.Action = {
		Clip = clipName,
		Start = start,
		Rate = rate,
		Ends = start + len / rate,
		Upper = false,
		Ability = ability,
	}
end

-- One frame for one character (ToonBody's step). state: Feet (Vector3), Yaw (ToonBody convention), Pose ({ Offset,
-- Scale, Yaw }?), Alive, Downed, Opacity (0..1), Tint (Color3).
function HeroBody.Draw(model: Model, champ: string, state: any)
	local info = prepare(champ)
	if not info then
		return false
	end
	local body = bodies[model]
	if body and body.Champion ~= champ then
		destroyBody(body)
		bodies[model] = nil
		body = nil
	end
	if not body then
		body = createBody(model, champ, info)
		bodies[model] = body
	end
	local clock = os.clock()
	local serverNow = workspace:GetServerTimeNow()
	local dt = math.clamp(clock - (body.LastClock or clock), 0, 0.1)
	body.LastClock = clock

	-- feet, facing, speed
	local feet: Vector3 = state.Feet
	local pose = state.Pose
	local yaw: number = (pose and pose.Yaw) or state.Yaw
	if state.Alive or state.Downed then
		body.Feet, body.Yaw = feet, yaw
	else
		feet, yaw = body.Feet or feet, body.Yaw or yaw -- a dead body stays where it fell
	end
	local prev = body.PrevPos
	body.PrevPos = feet
	if prev and dt > 0 then
		local d = Vector3.new(feet.X - prev.X, 0, feet.Z - prev.Z)
		local speed = d.Magnitude / dt
		if speed > 150 then
			speed = 0
		end
		body.Speed += (speed - body.Speed) * (1 - math.exp(-dt / SPEED_SMOOTH))
		if d.Magnitude > 0.02 then
			body.MoveDir = d.Unit
		end
	end
	local owner = Players:GetPlayerFromCharacter(model)

	-- the clip state machine
	local key, clipName, t
	local loco: string? = nil
	local locoT = 0
	local frozen = false
	if not state.Alive and not state.Downed then
		body.DeathAt = body.DeathAt or clock
		body.Action = nil
		clipName = clipOf("Death") or "Death"
		key, t = "Death", clock - body.DeathAt
	else
		body.DeathAt = nil
	end
	if not key and state.Downed then
		body.DownedAt = body.DownedAt or clock
		body.Action = nil
		local progress = model:GetAttribute("ReviveProgress")
		progress = if typeof(progress) == "number" then math.clamp(progress, 0, 1) else 0
		if progress > 0.02 then
			clipName = clipOf("GetUp") or "GetUp"
			key, t = "Revive", progress * lengthOf(clipName) * 0.55
		else
			clipName = clipOf("Knockup") or "Knockdown"
			key, t = "Downed", clock - body.DownedAt
		end
	elseif not key then
		body.DownedAt = nil
	end
	if not key and (statusActive(model, "Petrified", serverNow) or statusActive(model, "Gilded", serverNow)
		or statusActive(model, "Frozen", serverNow)) then
		frozen = true
	end
	if not key and not frozen and (statusActive(model, "Stunned", serverNow) or statusActive(model, "Charmed", serverNow)) then
		body.Action = nil
		clipName = clipOf("Stun") or "Stun"
		key, t = "Stun", clock
	end
	-- locomotion (also under upper-body actions)
	local ref = walkRef(model)
	local mounted = owner ~= nil and owner:GetAttribute("Mounted") == true
	local moving = body.Speed > STAND_SPEED
	-- facing: the character's root always faces the aim (AimAlign), but there is only a forward stride. Moving,
	-- the body turns onto the way it goes; attacking or casting (and AIM_HOLD after), it keeps facing the aim
	-- and, moving away from it, the legs play the stride backwards (a backpedal).
	local backpedal = false
	if state.Alive or state.Downed then
		local faceYaw = yaw
		local current = body.Action
		if current and clock >= current.Ends then
			current = nil
		end
		local acting = current ~= nil and not MOVE_FACING[current.Clip]
		if acting then
			body.AimHoldUntil = (current :: any).Ends + AIM_HOLD
		end
		acting = acting or clock < (body.AimHoldUntil or 0)
		if moving and body.MoveDir and not state.Downed then -- yaw: HeroAnimator's smoothed aim facing
			local moveYaw = yawOfDir(body.MoveDir)
			if not acting then
				faceYaw = moveYaw
			elseif not mounted and math.abs(wrapAngle(moveYaw - yaw)) > BACKPEDAL_ANGLE then
				backpedal = true
			end
		end
		local vis = body.VisYaw
		if vis == nil then
			vis = faceYaw
		else
			vis += wrapAngle(faceYaw - vis) * (1 - math.exp(-dt * TURN_RATE))
		end
		body.VisYaw = vis
		yaw = vis
		body.Yaw = vis
	else
		yaw = body.VisYaw or yaw
	end
	local stride = if backpedal then -1 else 1
	-- the strafe twist: the signed angle (about up) from where the body faces to where the legs should run
	local twistTarget = 0
	if moving and body.MoveDir and not mounted and not state.Downed and (state.Alive or state.Downed) then
		local m = Vector3.new(body.MoveDir.X, 0, body.MoveDir.Z) * stride
		if m.Magnitude > 1e-3 then
			-- yaw turns about +Y like CFrame.fromAxisAngle(UP, angle), so the yaw difference is the twist
			twistTarget = math.clamp(wrapAngle(yawOfDir(m.Unit) - yaw) * TWIST_LEGS, -TWIST_MAX, TWIST_MAX)
		end
	end
	body.Twist = (body.Twist or 0) + (twistTarget - (body.Twist or 0)) * (1 - math.exp(-dt * TWIST_RATE))
	if mounted then
		loco, locoT = clipOf("Mounted") or "Ride", clock
	elseif moving then
		if body.Speed < ref * WALK_RATIO then
			loco = clipOf("Walk") or "Walk"
			body.LoopT += stride * dt * math.clamp(body.Speed / WALK_CLIP_SPEED, 0.6, 1.5)
		else
			loco = clipOf("Run") or "Run"
			body.LoopT += stride * dt * math.clamp(body.Speed / RUN_CLIP_SPEED, 0.7, 1.6)
		end
		locoT = body.LoopT
	else
		loco, locoT = clipOf("Idle") or "Idle", clock + body.LoopT
	end
	-- emote (players), stopped by moving
	local emote = owner and owner:GetAttribute("Emote")
	if typeof(emote) ~= "string" or emote == "" or mounted then
		emote = nil
	end
	if emote ~= body.EmoteId then
		body.EmoteId, body.EmoteAt = emote, clock
	end
	-- actions
	local action: Action? = body.Action
	if action and clock >= action.Ends then
		body.Action, action = nil, nil
	end
	local upper = false
	if not key and not frozen and action then
		clipName = action.Clip
		t = (clock - action.Start) * action.Rate
		key = "A:" .. action.Clip .. ":" .. tostring(action.Start)
		upper = moving and not mounted and action.Clip ~= "Dash" and action.Clip ~= "Hit" and action.Clip ~= "Roll"
			and action.Clip ~= "Knockdown" and action.Clip ~= "GetUp"
	end
	if not key and not frozen and emote and not moving then
		local role = EMOTE_ROLE[emote]
		clipName = role and clipOf(role)
		if clipName then
			key, t = "E:" .. emote, clock - body.EmoteAt
		end
	end
	if not key and not frozen then
		clipName, t = loco, locoT
		key = "L:" .. tostring(loco)
	end

	-- pose the bones (skipped far away and while frozen: the last pose holds)
	local camera = workspace.CurrentCamera
	local near = state.Preview == true or not camera or (camera.CFrame.Position - feet).Magnitude < FAR_DISTANCE
	if near and not frozen and clipName then
		setClip(body, if upper then "U:" .. key else key, clock, if key:sub(1, 2) == "A:" then ACTION_BLEND else BLEND_TIME)
		if upper and loco then
			local lower = body.Info.Lower
			sample(body, loco, locoT, scratch, function(i)
				return lower[i]
			end)
			sample(body, clipName, t, scratch, function(i)
				return not lower[i]
			end)
		else
			sample(body, clipName, t, scratch)
		end
		apply(body, clock)
		local twist = body.Twist or 0
		if math.abs(twist) > 0.01 then
			twistBone(body, "Hips", twist)
			twistBone(body, "Spine", -twist / 3)
			twistBone(body, "Spine1", -twist / 3)
			twistBone(body, "Spine2", -twist / 3)
		end
	end

	-- look: status (from ToonBody), then the death fade
	local opacity: number = state.Opacity or 1
	if body.DeathAt then
		local fadeAt = lengthOf("Death") + DEATH_FADE_AFTER
		local u = math.clamp((clock - body.DeathAt - fadeAt) / DEATH_FADE, 0, 1)
		opacity = math.min(opacity, 1 - u)
	end
	setLook(body, opacity, state.Tint or Color3.new(1, 1, 1))
	for _, p in body.Parts do
		p.LocalTransparencyModifier = 0 -- HealthBarController fades an invisible character's parts; the look covers it
	end

	-- place: feet, facing (ToonBody's yaw: authored +X), HeroAnimator's root offset (lean, recoil, spins, seat)
	local frame = CFrame.new(feet) * CFrame.Angles(0, yaw, 0)
	if pose and pose.Offset and not body.DeathAt and not state.Downed then
		frame *= pose.Offset
	end
	local base = frame * FACE_X * HALF_TURN * body.GInv
	if state.Preview == true then
		-- a preview lives in a ViewportFrame's WorldModel, not the workspace: no BulkMoveTo
		for i, p in body.Parts do
			p.CFrame = base * body.Offsets[i]
		end
		return true
	end
	for i, p in body.Parts do
		table.insert(moveParts, p)
		table.insert(moveCFrames, base * body.Offsets[i])
	end
	return true
end

function HeroBody.Flush()
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
	table.clear(moveParts)
	table.clear(moveCFrames)
end

function HeroBody.Release(model: Model)
	local body = bodies[model]
	if body then
		bodies[model] = nil
		destroyBody(body)
	end
end

-- A HeroKit exists for the champion and its mesh is imported.
function HeroBody.Available(champ: string): boolean
	return prepare(champ) ~= nil
end

function HeroBody.Has(model: Model): boolean
	return bodies[model] ~= nil
end

function HeroBody.GetBone(model: Model, role: string): Bone?
	local body = bodies[model]
	return body and body.Grips[role] or nil
end

-- For cosmetics (CosmeticFx): where the body stands and how it moves this frame, or nil without a body.
--   Feet (Vector3), Speed (studs/s, smoothed), Opacity (0..1: hidden / see-through statuses), Acting (an attack or
--   cast clip of an ability is playing), Main (the body's main MeshPart: its CFrame is the body's facing frame).
local lookOut: any = {}
function HeroBody.Look(model: Model): any?
	local body = bodies[model]
	if not body or not body.Feet then
		return nil
	end
	lookOut.Feet = body.Feet
	lookOut.Speed = body.Speed or 0
	lookOut.Opacity = body.Opacity or 1
	lookOut.Acting = body.Action ~= nil and body.Action.Ability ~= nil -- attacks and casts, not emotes or hits
	lookOut.Main = body.Main
	lookOut.Dead = body.DeathAt ~= nil
	return lookOut
end

function HeroBody.HandPosition(model: Model, role: string): Vector3?
	local bone = HeroBody.GetBone(model, role)
	return bone and bone.WorldPosition or nil
end

function HeroBody.Play(model: Model, role: string, rate: number?)
	local body = bodies[model]
	if body then
		startAction(body, clipOf(role) or role, os.clock(), rate or 1)
	end
end

-- What ToonBody.Get hands out for a skinned body (champion FX written for the reel figures).
local proxies: { [Model]: any } = setmetatable({}, { __mode = "k" }) :: any
function HeroBody.Proxy(model: Model)
	local p = proxies[model]
	if not p then
		p = {
			Skinned = true,
			SetNodeRotation = function(_self, _name: string, _q: any) end, -- the clips own the arms
			GetModel = function(_self)
				local body = bodies[model]
				return body and body.Visual
			end,
			GetBone = function(_self, role: string)
				return HeroBody.GetBone(model, role)
			end,
		}
		proxies[model] = p
	end
	return p
end

-- ------------------------------------------------------------------ combat events

local function bodyFor(model: any)
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return nil
	end
	return bodies[model]
end

local function slotOf(model: Model, abilityId: any): string?
	if Loadout and type(Loadout.SlotOf) == "function" and typeof(abilityId) == "string" then
		local ok, slot = pcall(Loadout.SlotOf, model, abilityId)
		if ok then
			return slot
		end
	end
	return nil
end

-- The clip an ability plays on this body.
local function castClip(body, abilityId: any, combo: number): string?
	local definition = typeof(abilityId) == "string" and AbilityDefinitions[abilityId] or nil
	local targeting = definition and definition.Targeting
	if targeting and DASH_TARGETING[targeting] then
		return nil -- Dash / LeapStarted
	end
	local primary = body.Info.Kit.Primary or "Attack"
	local melee = MELEE_PRIMARY[primary] == true
	local slot = slotOf(body.Model, abilityId) or "Primary"
	if slot == "Primary" then
		if melee then
			return clipOf("Attack" .. tostring(combo % 3 + 1))
		end
		if primary == "CastQuick" and combo % 2 == 1 then
			return clipOf("Attack1") -- casters alternate a flick with a swipe of the staff
		end
		return clipOf(primary)
	elseif slot == "Secondary" then
		return if melee then clipOf("Attack3") else clipOf("CastTwoHand")
	elseif targeting and SELF_TARGETING[targeting] then
		return clipOf("CastTwoHand")
	elseif targeting and SLAM_TARGETING[targeting] then
		return clipOf("Slam")
	end
	return if melee then clipOf("Attack3") else clipOf("CastQuick")
end

local function onCastStarted(data: any)
	local body = bodyFor(data.Caster)
	if not body or typeof(data.Duration) ~= "number" or data.Duration < 0.12 then
		return
	end
	local combo = if typeof(data.ComboStep) == "number" then data.ComboStep else 0
	local clip = castClip(body, data.AbilityId, combo)
	if not clip then
		return
	end
	-- the strike lands as the cast fires: start early, slowed if the cast is longer than the windup
	local impact = impactOf(clip)
	local rate = math.clamp(impact / data.Duration, 0.45, 1.6)
	startAction(body, clip, os.clock() - math.max(impact - data.Duration * rate, 0) / rate, rate, data.AbilityId)
end

local function onAbilityFired(data: any)
	local body = bodyFor(data.Caster)
	if not body or body.DeathAt then
		return
	end
	local a = body.Action
	if a and a.Ability == data.AbilityId and os.clock() < a.Ends then
		return -- wound up by CastStarted
	end
	local combo = if typeof(data.ComboStep) == "number" then data.ComboStep else 0
	local clip = castClip(body, data.AbilityId, combo)
	if not clip then
		return
	end
	-- an instant ability: jump most of the way through the windup so the strike reads at once
	local rate = 1.25
	startAction(body, clip, os.clock() - impactOf(clip) * 0.7 / rate, rate, data.AbilityId)
end

local function onDash(data: any)
	local body = bodyFor(data.Caster)
	if not body then
		return
	end
	local duration = (tonumber(data.Startup) or 0) + (tonumber(data.Duration) or 0.25)
	local clip = clipOf("Dash") or "Dash"
	startAction(body, clip, os.clock(), math.clamp(lengthOf(clip) / math.max(duration, 0.15), 0.5, 3))
end

local function onLeap(data: any)
	local body = bodyFor(data.Caster)
	if not body then
		return
	end
	local duration = tonumber(data.Duration) or 0.5
	local clip = clipOf("Slam") or "Slam"
	-- the leap rises and comes down on the slam's impact
	local impact = impactOf(clip)
	local rate = math.clamp(impact / math.max(duration, 0.2), 0.4, 2)
	startAction(body, clip, os.clock(), rate)
end

local function onDamage(data: any)
	local body = bodyFor(data.Target)
	if not body or body.DeathAt then
		return
	end
	local amount = (tonumber(data.Amount) or 0) - (tonumber(data.Absorbed) or 0)
	if amount <= 0 then
		return
	end
	local clock = os.clock()
	if body.Action or clock - body.HitAt < HIT_COOLDOWN then
		return -- mid-swing (HeroAnimator's recoil covers it) or just flinched
	end
	body.HitAt = clock
	startAction(body, clipOf("Hit") or "Hit", clock, 1.4)
end

local function onForcedMovement(data: any)
	local body = bodyFor(data.Target)
	if not body or body.DeathAt then
		return
	end
	local duration = tonumber(data.Duration) or 0.3
	if duration >= KNOCKDOWN_MIN then
		local clip = clipOf("Knockup") or "Knockdown"
		startAction(body, clip, os.clock(), math.clamp(lengthOf(clip) * 0.5 / duration, 0.8, 2.5))
	else
		startAction(body, clipOf("Hit") or "Hit", os.clock(), 1.2)
	end
end

local function onCastCancelled(data: any)
	local body = bodyFor(data.Target or data.Caster)
	if body and body.Action and body.Action.Ability then
		body.Action = nil
	end
end

local HANDLERS: { [string]: (any) -> () } = {
	CastStarted = onCastStarted,
	AbilityFired = onAbilityFired,
	Dash = onDash,
	LeapStarted = onLeap,
	Damage = onDamage,
	ForcedMovement = onForcedMovement,
	CastCancelled = onCastCancelled,
}

local started = false
function HeroBody.Start()
	if started then
		return
	end
	started = true
	task.spawn(function()
		local remotes = ReplicatedStorage:WaitForChild("Remotes")
		local combatEvent = remotes:WaitForChild("CombatEvent") :: RemoteEvent
		combatEvent.OnClientEvent:Connect(function(kind, data)
			local handler = HANDLERS[kind]
			if handler and type(data) == "table" then
				local ok, err = pcall(handler, data)
				if not ok then
					warn(`[HeroBody] {kind}: {err}`)
				end
			end
		end)
	end)
end

return HeroBody
