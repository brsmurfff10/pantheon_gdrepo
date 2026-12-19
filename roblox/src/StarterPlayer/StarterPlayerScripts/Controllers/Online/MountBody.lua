-- Blender toon mount bodies (ONLINE.md "Mounts and Companions", the sculpted mounts): a mount drawn as its skinned
-- toon mesh, cloned from ReplicatedStorage.VfxMeshes.Mounts.<MobId> (imported from vfx/Roblox/MountBodies.glb), its
-- Bones driven from StarterPlayerScripts/MountKits/<MobId> (both made by roblox/tools/mount_to_roblox.py from
-- mount_bodies_blender.py). MountController asks for one before its procedural part-built model.
--   MountBody.Has(mountId) -> boolean        a kit AND its imported mesh exist (mounts sharing a Style with a kit,
--                                              e.g. concord_griffin -> Pegasus, reuse it via Mounts.Mesh)
--   MountBody.Build(mountId, parent) -> body  the cloned mesh parented under `parent`, anchored and invisible-safe:
--                                              body.Parts = { BasePart }, body.Offsets = { CFrame } (part = base *
--                                              offset, base = the ground point under the rider facing -Z, as
--                                              MountController's procedural specs), body.Base = { transparency }
--   MountBody.Animate(body, dt, speed)       Idle <-> Run blended by speed (studs/s); Run's rate = speed / kit
--                                              RunSpeed (0.55 .. 1.6); sockets (VFX attachments) follow their bones
--   MountBody.Footfalls(body) -> number       footfalls so far (StepsPerCycle per Run cycle): MountController puffs
--                                              dust when it changes
--   MountBody.Sockets(body) -> { [name]: Attachment }   attachments on the main MeshPart, moved each Animate
--
-- Bone math is NpcBody's: model space faces +Z with the feet at the origin; Bone.CFrame = Rest, Bone.Transform = the
-- clip key; G maps model space onto the imported MeshPart's space and a bone whose imported axes differ by K plays
-- K^-1 * T * K.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Mounts = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("Mounts"))
local SkinJoint = require(script.Parent.Parent:WaitForChild("SkinJoint"))

local MountBody = {}

local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local RUN_RATE_MIN, RUN_RATE_MAX = 0.55, 1.6
local BLEND_RATE = 6 -- 1/s: how fast the Idle/Run weight follows the speed
local MOVE_SPEED = 12 -- studs/s for a full Run weight

local kitsFolder: Instance? = nil
local function getKits(): Instance?
	if not kitsFolder then
		local sps = script:FindFirstAncestorWhichIsA("PlayerScripts") or script.Parent.Parent.Parent
		kitsFolder = sps and sps:FindFirstChild("MountKits")
	end
	return kitsFolder
end

local function meshesFolder(): Instance?
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	return root and root:FindFirstChild("Mounts")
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

local function loadKit(name: string): any
	local folder = getKits()
	local module = folder and folder:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, kit = pcall(require, module)
	if not ok or type(kit) ~= "table" or type(kit.Bones) ~= "table" then
		warn(`[MountBody] MountKits/{name} failed to load: {kit}`)
		return nil
	end
	return kit
end

local function prepare(mountId: string)
	local name = Mounts.Mesh(mountId)
	if not name then
		return nil
	end
	local cached = prepared[name]
	if cached then
		return cached
	end
	local folder = meshesFolder()
	local template = folder and folder:FindFirstChild(name)
	if not template then
		return nil -- not imported (yet): the procedural model stands in
	end
	local kit = loadKit(name)
	local main = kit and mainMeshPart(template, name)
	if not (kit and main) then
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
		warn(`[MountBody] {name}: no bones matched the kit in the imported mesh`)
		return nil
	end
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
		warn(`[MountBody] {name}: imported bones are {string.format("%.2f", bestErr / count)} studs off the kit's rest pose`)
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
	-- sockets: model-space points riding a bone, kept in that (imported) bone's frame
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

function MountBody.Has(mountId: string): boolean
	return prepare(mountId) ~= nil
end

function MountBody.Build(mountId: string, parent: Instance): any
	local info = prepare(mountId)
	assert(info, `no MountKit body for {mountId}`)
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
	local main = mainMeshPart(visual, info.Name) :: MeshPart
	local gInv = info.G:Inverse()
	local parts, offsets, base = {}, {}, {}
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			d.CastShadow = true
			if d:IsA("MeshPart") then
				d.Color = Color3.new(1, 1, 1) -- the baked vertex colours multiply with Color
			end
			table.insert(parts, d)
			-- MountController places base * offset with base facing -Z: the kit's model space faces +Z
			table.insert(offsets, HALF_TURN * gInv * main.CFrame:ToObjectSpace(d.CFrame))
			table.insert(base, d.Transparency)
		end
	end
	local sockets = {}
	for _, s in info.Sockets do
		local a = Instance.new("Attachment")
		a.Name = s.Name
		a.Parent = main
		sockets[s.Name] = a
	end
	visual.Parent = parent
	local body = {
		Info = info,
		Model = visual,
		Main = main,
		Parts = parts,
		Offsets = offsets,
		Base = base,
		Bones = findBones(visual, info.Kit),
		SocketAttachments = sockets,
		IdleT = math.random() * 3,
		RunT = 0,
		W = 0,
		Steps = 0,
	}
	MountBody.Animate(body, 0, 0)
	return body
end

function MountBody.Sockets(body): { [string]: Attachment }
	return body.SocketAttachments
end

function MountBody.Footfalls(body): number
	return body.Steps
end

function MountBody.Kit(body): any
	return body.Info.Kit
end

local function frameOf(tracks, t: number): number
	local f = t * tracks.Fps
	local last = tracks.Frames - 1
	if tracks.Loop and last > 0 then
		return f % last
	end
	return math.clamp(f, 0, last)
end

function MountBody.Animate(body, dt: number, speed: number)
	local info = body.Info
	local kit = info.Kit
	local idle = tracksOf(info, "Idle")
	local run = tracksOf(info, "Run") or idle
	if not idle then
		return
	end
	local want = math.clamp(speed / MOVE_SPEED, 0, 1)
	body.W += (want - body.W) * math.clamp(dt * BLEND_RATE, 0, 1)
	local w = body.W
	local rate = math.clamp(speed / (tonumber(kit.RunSpeed) or 24), RUN_RATE_MIN, RUN_RATE_MAX)
	body.IdleT += dt
	body.RunT += dt * rate
	local runLength = run.Length or ((run.Frames - 1) / run.Fps)
	body.Steps = math.floor(body.RunT / runLength * (tonumber(kit.StepsPerCycle) or 2))
	local fi = frameOf(idle, body.IdleT)
	local fr = frameOf(run, body.RunT)
	for i, bone in body.Bones do
		if not bone then
			continue
		end
		local a = idle.Tracks[i]
		local cfIdle = if a then sample(a, fi) else CFrame.identity
		local cf = cfIdle
		if w > 0.001 then
			local b = run.Tracks[i]
			local cfRun = if b then sample(b, fr) else CFrame.identity
			cf = if w >= 0.999 then cfRun else cfIdle:Lerp(cfRun, w)
		end
		bone.Transform = cf
	end
	for _, s in info.Sockets do
		local bone = body.Bones[s.Bone]
		local a = body.SocketAttachments[s.Name]
		if bone and a then
			a.WorldPosition = bone.TransformedWorldCFrame * s.Local
		end
	end
end

return MountBody
