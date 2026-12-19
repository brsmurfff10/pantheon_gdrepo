-- Blender toon NPC bodies (ONLINE.md wave 5 "Bodies: one toon style"): an Online NPC drawn as its skinned toon mesh,
-- cloned from ReplicatedStorage.VfxMeshes.Npcs.<NpcId> (imported from vfx/Roblox/NpcBodies<N>.glb), its Bones driven
-- from StarterPlayerScripts/NpcKits/<NpcId> (both made by roblox/tools/npc_to_roblox.py on the Myth vendor rig, baked
-- like the mobs). NpcView asks for one before the generated avatar (NpcAvatars) and the part figure.
--   NpcBody.Has(npcId) -> boolean                 a kit AND its imported mesh exist
--   NpcBody.Build(model, npcId, scale?, tint?) -> specs, height, radius   (NpcView's PartSpec list; the parts are
--                                                   anchored, NpcView moves them; this module only drives the bones).
--                                                   tint multiplies the baked vertex colours (white = as authored):
--                                                   a borrowed body (Npcs Figure.Body) or a townsfolk variant.
--   NpcBody.SetWalking(model, moving, speed?)     loops the kit's Walk role while moving, its cycle rate matched to
--                                                   speed (studs/s) against the kit's WalkSpeed (Townsfolk)
--   NpcBody.HandPosition(model, "L" | "R") -> Vector3?   the hand bone's world position (a carried lantern)
--   NpcBody.Triangles(npcId) -> number            the kit's triangle count (budgets)
--   NpcBody.Is(model) -> boolean
--   NpcBody.Greet(model)                          plays the kit's Greet role once (a dialog opened)
--   NpcBody.Animate(model, dt, talking, headYaw, near)   per frame from NpcView: idle cycling (Idle loops, now and
--                                                   then one of the Idle_* variants plays once), Talk while talking,
--                                                   the head turned by headYaw (radians, + = toward +X of the body)
--
-- Bone math is MobBody's (see the NpcKits / MobKits headers): model space faces +Z with the feet at the origin;
-- Bone.CFrame = Rest, Bone.Transform = the clip key. At load the imported bones are checked against Rest: G maps model
-- space onto the MeshPart's space (Import 3D re-centres the part, and may turn it), and a bone whose imported local
-- axes differ by K plays K^-1 * T * K. Keys are evaluated sparsely (binary search per bone) instead of MobBody's dense
-- per-frame tables: a zone holds many NPC kits with long idle clips.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NpcBody = {}

local SkinJoint = require(script.Parent.Parent:WaitForChild("SkinJoint"))

local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local BLEND_TIME = 0.25 -- s: cross-fade between clips
local VARIANT_MIN, VARIANT_MAX = 7, 15 -- s between idle variants
local NECK_SHARE = 0.4 -- of the head turn (the rest on the Head bone)
local MAX_HEAD = math.rad(55)
local FAR_STEP = 3 -- far bodies update their bones every Nth frame

local kitsFolder: Instance? = nil
local function getKits(): Instance?
	if not kitsFolder then
		local sps = script:FindFirstAncestorWhichIsA("PlayerScripts") or script.Parent.Parent.Parent
		kitsFolder = sps and sps:FindFirstChild("NpcKits")
	end
	return kitsFolder
end

local function meshesFolder(): Instance?
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	return root and root:FindFirstChild("Npcs")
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
	local prefix = kit.MobId .. "_"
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

-- ------------------------------------------------------------------ kits

local prepared: { [string]: any } = {}

local function loadKit(id: string): any
	local folder = getKits()
	local module = folder and folder:FindFirstChild(id)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, kit = pcall(require, module)
	if not ok or type(kit) ~= "table" or type(kit.Bones) ~= "table" then
		warn(`[NpcBody] NpcKits/{id} failed to load: {kit}`)
		return nil
	end
	return kit
end

-- Kit + the import checks (nil while the kit or its mesh is missing; re-checked on the next call).
local function prepare(id: string)
	local cached = prepared[id]
	if cached then
		return cached
	end
	local kit = loadKit(id)
	if not kit then
		return nil
	end
	local folder = meshesFolder()
	local template = folder and folder:FindFirstChild(kit.NpcId or id)
	local main = template and mainMeshPart(template, kit.NpcId or id)
	if not (template and main) then
		return nil
	end
	local n = #kit.Bones
	local rest, restWorld = table.create(n), table.create(n)
	for i = 1, n do
		rest[i] = cf7(kit.Rest[i])
		local p = kit.Parents[i]
		restWorld[i] = if p > 0 then restWorld[p] * rest[i] else rest[i]
	end
	local info = { Kit = kit, Rest = rest, RestWorld = restWorld, G = CFrame.identity, Conj = {}, Tracks = {},
		Template = template, HeadAxis = {} }
	local bones = findBones(template, kit)
	local sumA, sumB, count = Vector3.zero, Vector3.zero, 0
	local imported = {}
	for i = 1, n do
		local b = bones[i]
		if b then
			imported[i] = restInPart(b, main)
			sumA += restWorld[i].Position
			sumB += imported[i].Position
			count += 1
		end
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
			warn(`[NpcBody] {id}: imported bones are {string.format("%.2f", bestErr / count)} studs off the kit's rest pose`)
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
	else
		warn(`[NpcBody] {id}: no bones matched the kit in the imported mesh`)
		return nil
	end
	-- the head turn: model-space up in the Neck / Head bones' own (imported) frames
	for i, name in kit.Bones do
		local short = string.sub(name, #kit.MobId + 2)
		if short == "Neck" or short == "Head" then
			local frame = restWorld[i] * (info.Conj[i] or CFrame.identity)
			info.HeadAxis[i] = { Axis = frame.Rotation:VectorToObjectSpace(Vector3.yAxis),
				Share = if short == "Neck" then NECK_SHARE else 1 - NECK_SHARE }
		end
	end
	prepared[id] = info
	return info
end

-- One clip's tracks: per bone { Frames = {f}, CFrames = {cf} } (conjugated for the import), decoded once.
local function tracksOf(info, clipName: string)
	local cached = info.Tracks[clipName]
	if cached then
		return cached
	end
	local clip = info.Kit.Clips[clipName]
	if not clip then
		return nil
	end
	local tracks = {}
	for i = 1, #info.Kit.Bones do
		local keys = clip.Keys[i]
		if keys then
			local count = #keys // 8
			local fs, cfs = table.create(count), table.create(count)
			local conj = info.Conj[i]
			for k = 0, count - 1 do
				local o = k * 8
				fs[k + 1] = keys[o + 1]
				local cf = CFrame.new(keys[o + 2], keys[o + 3], keys[o + 4], keys[o + 5], keys[o + 6], keys[o + 7], keys[o + 8])
				cfs[k + 1] = if conj then conj:Inverse() * cf * conj else cf
			end
			tracks[i] = { Frames = fs, CFrames = cfs }
		end
	end
	local out = { Fps = clip.Fps, Frames = clip.Frames, Loop = clip.Loop, Length = clip.Length, Tracks = tracks }
	info.Tracks[clipName] = out
	return out
end

local function sample(track, f: number): CFrame
	local fs, cfs = track.Frames, track.CFrames
	local n = #fs
	if n == 1 or f <= fs[1] then
		return cfs[1]
	elseif f >= fs[n] then
		return cfs[n]
	end
	local lo, hi = 1, n
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if fs[mid] <= f then
			lo = mid
		else
			hi = mid
		end
	end
	local fa, fb = fs[lo], fs[hi]
	return cfs[lo]:Lerp(cfs[hi], (f - fa) / math.max(fb - fa, 1e-6))
end

-- ------------------------------------------------------------------ bodies

local bodies: { [Model]: any } = setmetatable({}, { __mode = "k" }) :: any
local rng = Random.new()

function NpcBody.Has(id: string): boolean
	return prepare(id) ~= nil
end

function NpcBody.Is(model: Model): boolean
	return bodies[model] ~= nil
end

local function cosmetic(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = true
end

function NpcBody.Build(model: Model, id: string, scale: number?, tint: Color3?): ({ any }, number, number)
	local info = prepare(id)
	assert(info, `no NpcKit body for {id}`)
	local kit = info.Kit
	local s = scale or 1
	local clone = info.Template:Clone()
	local visual: Model
	if clone:IsA("Model") then
		visual = clone
	else
		visual = Instance.new("Model")
		clone.Parent = visual
	end
	visual.Name = "Body"
	SkinJoint.Bind(visual) -- skinned mesh follows its bones
	if math.abs(s - 1) > 1e-3 then
		visual:ScaleTo(s)
	end
	local main = mainMeshPart(visual, kit.NpcId or id) :: MeshPart
	local g = info.G
	local gInv = (CFrame.new(g.Position * s) * g.Rotation):Inverse()
	local specs = {}
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			cosmetic(d)
			if d:IsA("MeshPart") then
				d.Color = tint or Color3.new(1, 1, 1) -- the baked vertex colours multiply with Color (as MobBody does)
			end
			-- NpcView places base * Offset with base authored facing -Z: the kit's model space faces +Z
			table.insert(specs, { Part = d, Offset = HALF_TURN * gInv * main.CFrame:ToObjectSpace(d.CFrame) })
		end
	end
	visual.Parent = model
	model.PrimaryPart = main
	local roles = kit.Roles or {}
	local idles = {}
	for _, name in roles.Idle or { "Idle" } do
		if name ~= "Idle" and kit.Clips[name] then
			table.insert(idles, name)
		end
	end
	bodies[model] = {
		Info = info,
		Scale = s,
		Bones = findBones(visual, kit),
		Clip = "Idle",
		ClipAt = os.clock() - rng:NextNumber(0, 4), -- a random phase into the Idle loop
		NextVariant = os.clock() + rng:NextNumber(VARIANT_MIN, VARIANT_MAX),
		Variants = idles,
		LastVariant = nil,
		Talk = if roles.Talk and kit.Clips[roles.Talk] then roles.Talk else nil,
		GreetClip = if roles.Greet and kit.Clips[roles.Greet] then roles.Greet else nil,
		Last = {},
		BlendFrom = nil,
		BlendAt = 0,
		HeadYaw = 0,
		Tick = rng:NextInteger(0, FAR_STEP - 1),
		WalkClip = if roles.Walk and kit.Clips[roles.Walk] then roles.Walk else nil,
		Moving = false,
		WalkRate = 1,
		WalkT = 0,
		-- each body breathes and gestures at its own tempo, so a crowd on the same kit never moves in step
		IdleRate = rng:NextNumber(0.86, 1.14),
	}
	local height = (kit.Height or 5.5) * s
	local radius = math.clamp((kit.Width or 3) * s * 0.3, 1.1, 2.2)
	return specs, height, radius
end

local function play(body, clip: string, now: number)
	if body.Clip == clip then
		return
	end
	body.BlendFrom = table.clone(body.Last)
	body.BlendAt = now
	body.Clip = clip
	body.ClipAt = now
	if clip == body.WalkClip then
		body.WalkT = rng:NextNumber(0, 0.5) -- walkers that set off together don't stride in step
	end
end

function NpcBody.SetWalking(model: Model, moving: boolean, speed: number?)
	local body = bodies[model]
	if not body then
		return
	end
	body.Moving = moving and body.WalkClip ~= nil
	if speed then
		body.WalkRate = math.clamp(speed / (tonumber(body.Info.Kit.WalkSpeed) or 4.6), 0.6, 1.6)
	end
end

function NpcBody.HandPosition(model: Model, side: string): Vector3?
	local body = bodies[model]
	if not body then
		return nil
	end
	local want = if side == "L" then "LeftHand" else "RightHand"
	for i, name in body.Info.Kit.Bones do
		local bone = body.Bones[i]
		if bone and string.sub(name, -#want) == want then
			return bone.TransformedWorldCFrame.Position
		end
	end
	return nil
end

function NpcBody.Triangles(id: string): number
	local info = prepare(id)
	return if info then tonumber(info.Kit.Triangles) or 0 else 0
end

function NpcBody.Greet(model: Model)
	local body = bodies[model]
	if body and body.GreetClip then
		body.Clip = nil -- restart even if it was already greeting
		play(body, body.GreetClip, os.clock())
	end
end

-- The clip the body should be on now (Idle cycling, Greet once, Talk while talking).
local function choose(body, talking: boolean, now: number)
	if body.Moving then
		play(body, body.WalkClip, now)
		return
	elseif body.Clip == body.WalkClip then
		play(body, "Idle", now)
		body.NextVariant = now + rng:NextNumber(VARIANT_MIN, VARIANT_MAX)
		return
	end
	local kit = body.Info.Kit
	local clip = kit.Clips[body.Clip or "Idle"]
	local elapsed = (now - body.ClipAt) * (body.IdleRate or 1)
	local done = clip and not clip.Loop and elapsed >= clip.Length
	if body.Clip == body.GreetClip and not done then
		return
	end
	if talking and body.Talk then
		play(body, body.Talk, now)
		return
	end
	if body.Clip == body.Talk or done or not clip then
		play(body, "Idle", now)
		body.NextVariant = now + rng:NextNumber(VARIANT_MIN, VARIANT_MAX)
		return
	end
	if body.Clip == "Idle" and now >= body.NextVariant and #body.Variants > 0 then
		local pick = body.Variants[rng:NextInteger(1, #body.Variants)]
		if pick == body.LastVariant and #body.Variants > 1 then
			pick = body.Variants[rng:NextInteger(1, #body.Variants)]
		end
		body.LastVariant = pick
		play(body, pick, now)
	end
end

function NpcBody.Animate(model: Model, dt: number, talking: boolean, headYaw: number?, near: boolean?)
	local body = bodies[model]
	if not body then
		return
	end
	local now = os.clock()
	choose(body, talking, now)
	if body.Clip == body.WalkClip then
		body.WalkT += dt * body.WalkRate
	end
	body.Tick += 1
	if not near and body.Tick % FAR_STEP ~= 0 then
		return
	end
	local info = body.Info
	local tracks = tracksOf(info, body.Clip or "Idle") or tracksOf(info, "Idle")
	if not tracks then
		return
	end
	local f = (if body.Clip == body.WalkClip then body.WalkT else (now - body.ClipAt) * (body.IdleRate or 1)) * tracks.Fps
	local last = tracks.Frames - 1
	if tracks.Loop and last > 0 then
		f %= last
	else
		f = math.clamp(f, 0, last)
	end
	local w = 1
	local from = body.BlendFrom
	if from then
		w = math.clamp((now - body.BlendAt) / BLEND_TIME, 0, 1)
		if w >= 1 then
			body.BlendFrom = nil
			from = nil
		end
	end
	body.HeadYaw += ((headYaw or 0) - body.HeadYaw) * math.clamp(dt * 6, 0, 1)
	local turn = math.clamp(body.HeadYaw, -MAX_HEAD, MAX_HEAD)
	local s = body.Scale
	local scaled = math.abs(s - 1) > 1e-3
	for i, bone in body.Bones do
		if not bone then
			continue
		end
		local track = tracks.Tracks[i]
		local cf = if track then sample(track, f) else CFrame.identity
		if scaled then
			cf = CFrame.new(cf.Position * s) * cf.Rotation
		end
		if from then
			cf = (from[i] or CFrame.identity):Lerp(cf, w)
		end
		body.Last[i] = cf
		local head = info.HeadAxis[i]
		if head and math.abs(turn) > 1e-3 then
			cf = cf * CFrame.fromAxisAngle(head.Axis, turn * head.Share)
		end
		bone.Transform = cf
	end
end

return NpcBody
