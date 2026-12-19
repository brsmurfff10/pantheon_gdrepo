-- Blender toon creature bodies (ONLINE.md "Mounts and Companions", "Sculpted companions and critters"): a companion or
-- an ambient critter drawn as its skinned toon mesh, cloned from ReplicatedStorage.VfxMeshes.<kit.Folder>.<Name>
-- (Pets: vfx/Roblox/PetBodies.glb, Critters: vfx/Roblox/CritterBodies.glb), its Bones driven from
-- StarterPlayerScripts/CreatureKits/<Name> (both made by roblox/tools/creature_to_roblox.py). MountBody's runtime
-- generalised: any scale, an optional tint, a chosen move clip, and one-shot clips over the loops.
--   CreatureBody.Has(name) -> boolean            a kit AND its imported mesh exist (else the caller's part-built model)
--   CreatureBody.Kit(name) -> kit?
--   CreatureBody.Build(name, parent, scale?, tint?) -> body
--        the clone under `parent`, anchored, non-colliding, non-queryable: body.Parts = { BasePart }, body.Offsets =
--        { CFrame } (part = base * offset; base = the ground point under the creature facing -Z, as PetController /
--        AmbientLife place them), body.Base = { transparency }, body.Model, body.Main. tint = MeshPart.Color (Tint
--        kits are baked white where it should show; run it through ModelStyle.Tone first).
--   CreatureBody.Animate(body, dt, speed, moveClip?)   Idle <-> moveClip ("Run" | "Flee" | "Fly"; default the kit's
--        first of Run / Fly) blended by speed (full at kit.Blend studs/s); its rate = speed / kit.Speeds[clip] (0.6 ..
--        2.4); a playing one-shot is laid over the result
--   CreatureBody.Play(body, clip) -> number      starts a one-shot (Act) clip, returns its length (0 if none)
--   CreatureBody.Playing(body) -> boolean
--   CreatureBody.Sockets(body) -> { [name]: Attachment }   attachments on the main MeshPart, moved each Animate
-- Bone math is MountBody's / NpcBody's: model space faces +Z with the feet at the origin; Bone.CFrame = Rest,
-- Bone.Transform = the clip key; G maps model space onto the imported MeshPart's space; a bone whose imported axes
-- differ by K plays K^-1 * T * K; a scaled body (Model:ScaleTo) scales the keys' translations too.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SkinJoint = require(script.Parent.Parent:WaitForChild("SkinJoint"))

local CreatureBody = {}

local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local RATE_MIN, RATE_MAX = 0.6, 2.4
local BLEND_RATE = 7 -- 1/s: how fast the Idle / move weight follows the speed
local ACT_FADE = 0.12 -- s in and out of a one-shot

local kitsFolder: Instance? = nil
local function getKits(): Instance?
	if not kitsFolder then
		local sps = script:FindFirstAncestorWhichIsA("PlayerScripts") or script.Parent.Parent.Parent
		kitsFolder = sps and sps:FindFirstChild("CreatureKits")
	end
	return kitsFolder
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

local kits: { [string]: any } = {}
local prepared: { [string]: any } = {}

function CreatureBody.Kit(name: string): any
	local cached = kits[name]
	if cached ~= nil then
		return cached or nil
	end
	local folder = getKits()
	local module = folder and folder:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil -- not cached: the kits may still be replicating
	end
	local ok, kit = pcall(require, module)
	if not ok or type(kit) ~= "table" or type(kit.Bones) ~= "table" then
		warn(`[CreatureBody] CreatureKits/{name} failed to load: {kit}`)
		kits[name] = false
		return nil
	end
	kits[name] = kit
	return kit
end

local function prepare(name: string)
	local cached = prepared[name]
	if cached then
		return cached
	end
	local kit = CreatureBody.Kit(name)
	if not kit then
		return nil
	end
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	local folder = root and root:FindFirstChild(kit.Folder or "Pets")
	local template = folder and folder:FindFirstChild(name)
	if not template then
		return nil -- not imported (yet): the part-built model stands in
	end
	local main = mainMeshPart(template, name)
	if not main then
		return nil
	end
	local n = #kit.Bones
	local rest, restWorld = table.create(n), table.create(n)
	for i = 1, n do
		rest[i] = cf7(kit.Rest[i])
		local p = kit.Parents[i]
		restWorld[i] = if p > 0 then restWorld[p] * rest[i] else rest[i]
	end
	local info = { Kit = kit, Name = name, RestWorld = restWorld, G = CFrame.identity, Conj = {}, Tracks = {},
		Template = template, Sockets = {} }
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
	if count == 0 then
		warn(`[CreatureBody] {name}: no bones matched the kit in the imported mesh`)
		return nil
	end
	local best, bestErr = CFrame.identity, math.huge
	for _, r in { CFrame.identity, HALF_TURN } do
		local t = sumB / count - r:VectorToWorldSpace(sumA / count)
		local g = CFrame.new(t) * r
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
	if bestErr / count > 0.02 then
		warn(`[CreatureBody] {name}: imported bones are {string.format("%.3f", bestErr / count)} studs off the kit's rest pose`)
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
	local index = {}
	for i, b in kit.Bones do
		index[b] = i
	end
	for sname, s in kit.Sockets or {} do
		local i = index[s[4]]
		if i then
			local localPos = restWorld[i]:PointToObjectSpace(Vector3.new(s[1], s[2], s[3]))
			local k = info.Conj[i]
			table.insert(info.Sockets, { Name = sname, Bone = i, Local = if k then k:Inverse() * localPos else localPos })
		end
	end
	prepared[name] = info
	return info
end

local function tracksOf(info, clipName: string?)
	if not clipName then
		return nil
	end
	local cached = info.Tracks[clipName]
	if cached ~= nil then
		return cached or nil
	end
	local clip = info.Kit.Clips[clipName]
	if not clip then
		info.Tracks[clipName] = false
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
				local c = CFrame.new(keys[o + 2], keys[o + 3], keys[o + 4], keys[o + 5], keys[o + 6], keys[o + 7], keys[o + 8])
				cfs[k + 1] = if conj then conj:Inverse() * c * conj else c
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

local function frameOf(tracks, t: number): number
	local f = t * tracks.Fps
	local last = tracks.Frames - 1
	if tracks.Loop and last > 0 then
		return f % last
	end
	return math.clamp(f, 0, last)
end

-- ------------------------------------------------------------------ bodies

function CreatureBody.Has(name: string): boolean
	return prepare(name) ~= nil
end

function CreatureBody.Build(name: string, parent: Instance, scale: number?, tint: Color3?): any
	local info = prepare(name)
	assert(info, `no CreatureKit body for {name}`)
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
	SkinJoint.Bind(visual)
	if math.abs(s - 1) > 1e-3 then
		visual:ScaleTo(s)
	end
	local main = mainMeshPart(visual, info.Name) :: MeshPart
	local g = info.G
	local gInv = (CFrame.new(g.Position * s) * g.Rotation):Inverse()
	local parts, offsets, base = {}, {}, {}
	local critter = info.Kit.Kind == "Critter"
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			d.CastShadow = not critter -- dozens of tiny critters: no shadow casters
			if d:IsA("MeshPart") then
				d.Color = tint or Color3.new(1, 1, 1) -- the baked vertex colours multiply with Color
			end
			table.insert(parts, d)
			-- callers place base * offset with base facing -Z: the kit's model space faces +Z
			table.insert(offsets, HALF_TURN * gInv * main.CFrame:ToObjectSpace(d.CFrame))
			table.insert(base, d.Transparency)
		end
	end
	local sockets = {}
	for _, so in info.Sockets do
		local a = Instance.new("Attachment")
		a.Name = so.Name
		a.Parent = main
		sockets[so.Name] = a
	end
	visual.Parent = parent
	local kit = info.Kit
	local move = if kit.Clips.Run then "Run" elseif kit.Clips.Fly then "Fly" else nil
	local body = {
		Info = info,
		Model = visual,
		Main = main,
		Parts = parts,
		Offsets = offsets,
		Base = base,
		Scale = s,
		Bones = findBones(visual, kit),
		SocketAttachments = sockets,
		Move = move,
		IdleT = math.random() * 8,
		MoveT = math.random(),
		W = 0,
		Act = nil :: any,
	}
	CreatureBody.Animate(body, 0, 0)
	return body
end

function CreatureBody.Sockets(body): { [string]: Attachment }
	return body.SocketAttachments
end

function CreatureBody.Play(body, clip: string): number
	local tracks = tracksOf(body.Info, clip)
	if not tracks then
		return 0
	end
	local length = tracks.Length or ((tracks.Frames - 1) / tracks.Fps)
	body.Act = { Tracks = tracks, T = 0, Length = length }
	return length
end

function CreatureBody.Playing(body): boolean
	return body.Act ~= nil
end

function CreatureBody.Animate(body, dt: number, speed: number, moveClip: string?)
	local info = body.Info
	local kit = info.Kit
	local idle = tracksOf(info, "Idle")
	if not idle then
		return
	end
	local clipName = if moveClip and kit.Clips[moveClip] then moveClip else body.Move
	local run = tracksOf(info, clipName) or idle
	local want = math.clamp(speed / (tonumber(kit.Blend) or 4), 0, 1)
	body.W += (want - body.W) * math.clamp(dt * BLEND_RATE, 0, 1)
	local w = body.W
	local runSpeed = kit.Speeds and clipName and tonumber(kit.Speeds[clipName]) or 8
	local rate = math.clamp(speed / runSpeed, RATE_MIN, RATE_MAX)
	body.IdleT += dt
	body.MoveT += dt * rate
	local fi = frameOf(idle, body.IdleT)
	local fr = frameOf(run, body.MoveT)
	local act = body.Act
	local fa, wa = 0, 0
	if act then
		act.T += dt
		if act.T >= act.Length then
			body.Act = nil
			act = nil
		else
			fa = frameOf(act.Tracks, act.T)
			wa = math.clamp(math.min(act.T, act.Length - act.T) / ACT_FADE, 0, 1)
		end
	end
	local s = body.Scale
	local scaled = math.abs(s - 1) > 1e-3
	for i, bone in body.Bones do
		if not bone then
			continue
		end
		local a = idle.Tracks[i]
		local cf = if a then sample(a, fi) else CFrame.identity
		if w > 0.001 then
			local b = run.Tracks[i]
			local cfRun = if b then sample(b, fr) else CFrame.identity
			cf = if w >= 0.999 then cfRun else cf:Lerp(cfRun, w)
		end
		if act and wa > 0.001 then
			local c = act.Tracks.Tracks[i]
			local cfAct = if c then sample(c, fa) else CFrame.identity
			cf = if wa >= 0.999 then cfAct else cf:Lerp(cfAct, wa)
		end
		if scaled then
			cf = CFrame.new(cf.Position * s) * cf.Rotation
		end
		bone.Transform = cf
	end
	for _, so in info.Sockets do
		local bone = body.Bones[so.Bone]
		local a = body.SocketAttachments[so.Name]
		if bone and a then
			a.WorldPosition = bone.TransformedWorldCFrame * (so.Local * s)
		end
	end
end

return CreatureBody
