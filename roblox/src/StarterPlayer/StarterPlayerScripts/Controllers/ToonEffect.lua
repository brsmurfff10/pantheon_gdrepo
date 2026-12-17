-- Plays the toon VFX kits exported from Blender for the Godot build, converted for Roblox by
-- roblox/tools/toon_to_roblox.py. The Luau twin of pantheon/scripts/client/fx/toon_effect.gd: same API (in
-- PascalCase), same timing rules, so the Godot champion FX modules port line for line.
--
-- Assets:
--   StarterPlayerScripts/ToonKits/<Champ>/<effect_id>   per effect: frames, events, the node tree with its
--       animation (linear keys), prop tracks (fade/erode/reach/tail/hide) and the mesh parts each node draws.
--   ReplicatedStorage.VfxMeshes.<Champ>   the MeshParts imported from vfx/Roblox/<Champ>Toon.glb (Import 3D),
--       one per unique mesh, named <Champ>NNNN, coloured by vertex colours (the baked toon bands).
-- An effect id "ostra_ray_beam" lives in kit "Ostra" (the prefix, capitalised).
--
-- Usage (Godot ToonEffect.spawn -> ToonEffect.Spawn, etc.):
--   local fx = ToonEffect.Spawn("ostra_bloom_burst", position, nil, 3)
--   fx:OnEvent(function(name) if name == "impact" then ... end end)
--   fx.Looping = true ... fx:Finish()
--   fx = ToonEffect.SpawnSegment("ostra_ray_beam", a, b, c, d)  fx:SetSegment(a, b, c', d') every frame
--   fx.Follow = model or part (the origin tracks it; SnapGround drops it to the floor under it)
-- Authored at 30 fps; an effect frees itself after its last frame unless FreeOnFinish is false.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local ToonEffect = {}
ToonEffect.__index = ToonEffect

local MAX_STEP = 1 / 20
local HOT_MATERIAL = Enum.Material.Neon
local PLAIN_MATERIAL = Enum.Material.SmoothPlastic

local kitsFolder = script.Parent.Parent:WaitForChild("ToonKits")
local cache: { [string]: any } = {}
local meshFolders: { [string]: Instance | false } = {}
local warned: { [string]: boolean } = {}
local live: { any } = {}
local fxFolder: Folder? = nil
local stepping = false

local function folder(): Folder
	if fxFolder and fxFolder.Parent then
		return fxFolder
	end
	local f = Instance.new("Folder")
	f.Name = "ToonFx"
	f.Parent = workspace
	fxFolder = f
	return f
end

-- Kits whose effect ids don't start with the kit's name: Myth's mob effects ("mob_golem_attack") are converted
-- into the Trials kit (ToonKits/Trials, VfxMeshes.Trials) by roblox/tools/mob_to_roblox.py.
local KIT_ALIASES: { [string]: string } = { Mob = "Trials" }

local function kitName(id: string): string
	local prefix = string.match(id, "^([^_]+)") or id
	local kit = string.upper(string.sub(prefix, 1, 1)) .. string.sub(prefix, 2)
	return KIT_ALIASES[kit] or kit
end

local function meshes(kit: string): Instance?
	local f = meshFolders[kit]
	if f == nil or (f and not f.Parent) then
		local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
		f = root and root:FindFirstChild(kit) or false
		meshFolders[kit] = f
	end
	return f or nil
end

-- Whether a champion's toon body is installed: its <Champ>Body meshes are in VfxMeshes.Bodies.
function ToonEffect.BodyAvailable(champ: string): boolean
	local bodies = meshes("Bodies")
	if bodies == nil then
		meshFolders["Bodies"] = nil
		return false
	end
	return bodies:FindFirstChild(champ .. "Body0001") ~= nil and kitsFolder:FindFirstChild(champ) ~= nil
end

-- Whether a champion's toon kit is installed (its meshes imported): champion FX fall back to their
-- primitive-built versions when it isn't.
function ToonEffect.Available(kit: string): boolean
	if meshes(kit) == nil then
		meshFolders[kit] = nil -- look again next time (the meshes may arrive later)
		return false
	end
	return kitsFolder:FindFirstChild(kit) ~= nil
end

local function load(id: string): any
	local data = cache[id]
	if data ~= nil then
		return data
	end
	local kit = kitsFolder:FindFirstChild(kitName(id))
	local module = kit and kit:FindFirstChild(id)
	if not module then
		if not warned[id] then
			warned[id] = true
			warn(`[ToonEffect] no kit data for {id}`)
		end
		cache[id] = false
		return false
	end
	data = require(module)
	cache[id] = data
	return data
end

-- ------------------------------------------------------------------ math (3x3 as columns X, Y, Z)

local function quatToCols(q): (Vector3, Vector3, Vector3)
	local x, y, z, w = q[1], q[2], q[3], q[4]
	return Vector3.new(1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w)),
		Vector3.new(2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w)),
		Vector3.new(2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y))
end

local function slerp(a, b, k)
	local ax, ay, az, aw = a[1], a[2], a[3], a[4]
	local bx, by, bz, bw = b[1], b[2], b[3], b[4]
	local d = ax * bx + ay * by + az * bz + aw * bw
	if d < 0 then
		bx, by, bz, bw, d = -bx, -by, -bz, -bw, -d
	end
	local s0, s1
	if d > 0.9995 then
		s0, s1 = 1 - k, k
	else
		local th = math.acos(math.min(d, 1))
		local sn = math.sin(th)
		s0, s1 = math.sin((1 - k) * th) / sn, math.sin(k * th) / sn
	end
	local x, y, z, w = ax * s0 + bx * s1, ay * s0 + by * s1, az * s0 + bz * s1, aw * s0 + bw * s1
	local n = math.sqrt(x * x + y * y + z * z + w * w)
	return { x / n, y / n, z / n, w / n }
end

-- Keyed channel {f1, v..., f2, v..., ...} with `width` values per key, sampled at fractional frame f.
local function sampleKeys(keys, width: number, f: number, isQuat: boolean)
	local stride = width + 1
	local count = #keys // stride
	if f <= keys[1] then
		return table.move(keys, 2, 1 + width, 1, {})
	end
	for i = 2, count do
		local fb = keys[(i - 1) * stride + 1]
		if f <= fb then
			local ia = (i - 2) * stride
			local fa = keys[ia + 1]
			local k = (f - fa) / math.max(fb - fa, 1e-6)
			local a = table.move(keys, ia + 2, ia + 1 + width, 1, {})
			local b = table.move(keys, (i - 1) * stride + 2, (i - 1) * stride + 1 + width, 1, {})
			if isQuat then
				return slerp(a, b, k)
			end
			local out = table.create(width)
			for c = 1, width do
				out[c] = a[c] + (b[c] - a[c]) * k
			end
			return out
		end
	end
	local last = (count - 1) * stride
	return table.move(keys, last + 2, last + 1 + width, 1, {})
end

local function sampleProp(v, f: number): number
	if type(v) == "number" then
		return v
	end
	local count = #v // 2
	if f <= v[1] then
		return v[2]
	end
	for i = 2, count do
		local fb = v[(i - 1) * 2 + 1]
		if f <= fb then
			local fa, a = v[(i - 2) * 2 + 1], v[(i - 2) * 2 + 2]
			local b = v[(i - 1) * 2 + 2]
			return a + (b - a) * (f - fa) / math.max(fb - fa, 1e-6)
		end
	end
	return v[count * 2]
end

-- Rotation taking unit vector a onto unit vector b, applied to vector v.
local function rotateBetween(a: Vector3, b: Vector3): CFrame
	local d = math.clamp(a:Dot(b), -1, 1)
	local axis = a:Cross(b)
	if axis.Magnitude < 1e-6 then
		if d > 0 then
			return CFrame.identity
		end
		local perp = if math.abs(a.X) < 0.9 then Vector3.xAxis else Vector3.yAxis
		return CFrame.fromAxisAngle(a:Cross(perp).Unit, math.pi)
	end
	return CFrame.fromAxisAngle(axis.Unit, math.acos(d))
end

-- ------------------------------------------------------------------ construction

local function newPart(template: MeshPart, info, parent: Instance): MeshPart
	local part = template:Clone()
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Color = Color3.new(1, 1, 1)
	part.Material = if info.H then HOT_MATERIAL elseif info.Lit then PLAIN_MATERIAL else PLAIN_MATERIAL
	part.Transparency = 1
	part.Parent = parent
	return part
end

local function build(self)
	local data = self._data
	-- bodies (<champ>_model) take their meshes from VfxMeshes.Bodies (one import for every champion's body);
	-- effects from VfxMeshes.<Champ>
	local isBody = string.sub(self.EffectId, -6) == "_model"
	local kit = if isBody then meshes("Bodies") else meshes(kitName(self.EffectId))
	local model = Instance.new("Model")
	model.Name = "ToonFX_" .. self.EffectId
	self._model = model
	self._nodes = {}
	self._parts = {}
	for index, node in data.Nodes do
		local entry = {
			Data = node,
			Parent = node.P,
			Index = index,
		}
		self._nodes[index] = entry
		if node.Parts and kit then
			for _, info in node.Parts do
				local template = kit:FindFirstChild(info.M)
				if template and template:IsA("MeshPart") then
					local part = newPart(template, info, model)
					table.insert(self._parts, { Part = part, Info = info, Node = entry, Shown = nil, Alpha = -1, Size = nil })
				elseif not warned[info.M] then
					warned[info.M] = true
					warn(`[ToonEffect] mesh {info.M} missing from ReplicatedStorage.VfxMeshes.{if isBody then "Bodies" else kitName(self.EffectId)}`)
				end
			end
		end
	end
	model.Parent = folder()
end

local function new(id: string): any
	local data = load(id)
	local self = setmetatable({
		EffectId = id,
		Speed = 1,
		FreeOnFinish = true,
		Looping = false,
		Follow = nil :: Instance?,
		SnapGround = true,
		FixBillboards = false,
		Position = Vector3.zero,
		-- the root's basis: rotation and per-axis scale (Godot: global_transform.basis)
		Basis = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis },
		_data = data,
		_t = 0,
		_frame = 1,
		_fired = {},
		_events = {},
		_finishedCallbacks = {},
		_done = false,
	}, ToonEffect)
	if not data then
		self._done = true
		return self
	end
	self._frames = data.Frames or 1
	self._fps = data.Fps or 30
	build(self)
	table.insert(live, self)
	ToonEffect._ensureLoop()
	return self
end

-- The walkable floor under `p` (the arena floor is flat: Config.Arena.FloorY).
function ToonEffect.GroundY(p: Vector3): number
	return Config.Arena.FloorY or p.Y
end

function ToonEffect.OnGround(p: Vector3, height: number?): Vector3
	return Vector3.new(p.X, ToonEffect.GroundY(p) + (height or 0), p.Z)
end

local function setBasis(self, yaw: number, scale: Vector3)
	local r = CFrame.Angles(0, yaw, 0)
	self.Basis = { r.XVector * scale.X, r.YVector * scale.Y, r.ZVector * scale.Z }
end

local function asScale(s): Vector3
	if typeof(s) == "Vector3" then
		return s
	end
	return Vector3.one * (s or 1)
end

-- Godot spawn(id, parent, at, yaw, scale_xyz): yaw nil = 0 (Pantheon's camera has a fixed yaw).
function ToonEffect.Spawn(id: string, at: Vector3, yaw: number?, scale: (number | Vector3)?)
	local self = new(id)
	setBasis(self, yaw or 0, asScale(scale))
	self.Position = Vector3.new(at.X, ToonEffect.GroundY(at), at.Z)
	self:_apply(self._frame)
	return self
end

-- Godot spawn_aimed: the authored axis (Godot coords; Blender +X = Vector3(1, 0, 0)) turned along `aim`.
function ToonEffect.SpawnAimed(id: string, at: Vector3, aim: Vector3, authoredAxis: Vector3?, scale: (number | Vector3)?)
	local axis = authoredAxis or Vector3.xAxis
	aim = Vector3.new(aim.X, 0, aim.Z)
	if aim.Magnitude < 0.001 then
		aim = Vector3.new(0, 0, -1)
	end
	local yaw = math.atan2(-aim.X, -aim.Z) - math.atan2(-axis.X, -axis.Z)
	local self = ToonEffect.Spawn(id, at, yaw, scale)
	self.FixBillboards = true
	return self
end

-- Godot spawn_anchored: aimed, placed so the authored point `anchorAuthored` lands on `anchorWorld`.
function ToonEffect.SpawnAnchored(id: string, anchorWorld: Vector3, anchorAuthored: Vector3, aim: Vector3, authoredAxis: Vector3?, scale: (number | Vector3)?)
	local self = ToonEffect.SpawnAimed(id, anchorWorld, aim, authoredAxis, scale)
	local ground = Vector3.new(anchorWorld.X, ToonEffect.GroundY(anchorWorld), anchorWorld.Z)
	self.Position = ground - self:_basisMul(anchorAuthored)
	self:_apply(self._frame)
	return self
end

-- Godot spawn_segment: the authored segment a->b (export coords) mapped onto world c->d.
function ToonEffect.SpawnSegment(id: string, a: Vector3, b: Vector3, c: Vector3, d: Vector3)
	local self = new(id)
	self.FixBillboards = true
	self:SetSegment(a, b, c, d)
	self:_apply(self._frame)
	return self
end

-- Re-fit a segment effect onto new world endpoints (beams and tethers on moving bodies). `stretchOnly`
-- scales along the segment only (Godot STRETCH_ONLY) instead of uniformly.
function ToonEffect:SetSegment(a: Vector3, b: Vector3, c: Vector3, d: Vector3, stretchOnly: boolean?)
	local ab, cd = b - a, d - c
	local k = cd.Magnitude / math.max(ab.Magnitude, 1e-4)
	local q = if ab.Magnitude > 1e-4 and cd.Magnitude > 1e-4 then rotateBetween(ab.Unit, cd.Unit) else CFrame.identity
	local cols
	if stretchOnly and ab.Magnitude > 1e-4 then
		local u = ab.Unit
		local s = {}
		for i, e in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
			local ui = if i == 1 then u.X elseif i == 2 then u.Y else u.Z
			s[i] = e + u * (ui * (k - 1))
		end
		cols = { q:VectorToWorldSpace(s[1]), q:VectorToWorldSpace(s[2]), q:VectorToWorldSpace(s[3]) }
	else
		cols = { q.XVector * k, q.YVector * k, q.ZVector * k }
	end
	self.Basis = cols
	self.Position = c - self:_basisMul(a)
end

function ToonEffect:_basisMul(v: Vector3): Vector3
	local b = self.Basis
	return b[1] * v.X + b[2] * v.Y + b[3] * v.Z
end

-- Godot: rotation.y / scale of the root after spawning.
function ToonEffect:SetYaw(yaw: number, scale: (number | Vector3)?)
	setBasis(self, yaw, asScale(scale or self:GetScale()))
end

function ToonEffect:GetScale(): Vector3
	local b = self.Basis
	return Vector3.new(b[1].Magnitude, b[2].Magnitude, b[3].Magnitude)
end

function ToonEffect:SetStartFrame(f: number)
	self._t = (f - 1) / (self._fps or 30)
	self._frame = f
end

function ToonEffect:CurrentFrame(): number
	return self._frame
end

function ToonEffect:OnEvent(fn: (string) -> ())
	table.insert(self._events, fn)
end

function ToonEffect:OnFinished(fn: () -> ())
	table.insert(self._finishedCallbacks, fn)
end

-- Leave the loop (if any) and play out to the end. quick: skip the rest of the loop and play the outro at
-- `quickSpeed`x.
function ToonEffect:Finish(quick: boolean?, quickSpeed: number?)
	self.Looping = false
	if quick and self._data then
		local evs = self._data.Events or {}
		if evs.loop_end and self._frame < evs.loop_end then
			self:SetStartFrame(evs.loop_end)
		end
		self.Speed = quickSpeed or 3
	end
end

-- Shows only the pieces `keep(nodeName)` accepts.
function ToonEffect:Isolate(keep: (string) -> boolean)
	for _, p in self._parts do
		if not keep(p.Node.Data.N) then
			p.Dropped = true
			p.Part.Transparency = 1
		end
	end
end

-- World position of an exported probe object at the current frame.
function ToonEffect:ProbePosition(probe: string): Vector3
	local pts = self._data and self._data.Probes and self._data.Probes[probe]
	if not pts or #pts == 0 then
		return self.Position
	end
	local f = self._frame
	local i = math.clamp(math.floor(f), 1, #pts)
	local j = math.min(i + 1, #pts)
	local a, b = pts[i], pts[j]
	local k = math.clamp(f - math.floor(f), 0, 1)
	local v = Vector3.new(a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k)
	return self.Position + self:_basisMul(v)
end

-- Body looks (opacity multiplier, e.g. invisible to allies; a colour multiply for Gilded/stone).
function ToonEffect:SetBodyLook(opacity: number, _stone: number?, tint: Color3?)
	self._opacity = opacity
	for _, p in self._parts do
		p.Alpha = -1 -- re-send
		p.Part.Color = tint or Color3.new(1, 1, 1)
	end
end

-- Poses one node (Godot: node.rotation on a ToonBody's part, e.g. Ostra's "*_Shoulder"): `q` is a quaternion
-- {x, y, z, w} in the node's parent frame that replaces the clip's rotation; nil gives the node back to its
-- clip. `name` is the exported node name, or "*suffix" for the node(s) whose name ends with suffix.
function ToonEffect:SetNodeRotation(name: string, q: { number }?)
	if not self._nodes then
		return
	end
	local suffix = if string.sub(name, 1, 1) == "*" then string.sub(name, 2) else nil
	for _, n in self._nodes do
		local nodeName = n.Data.N
		if nodeName == name or (suffix ~= nil and #suffix > 0 and string.sub(nodeName, -#suffix) == suffix) then
			n.RotOverride = q
		end
	end
end

-- Re-parents the effect's model (default: workspace.ToonFx), e.g. into a character so the character's
-- Highlight (status glows, hit flashes) covers a toon body.
function ToonEffect:SetParent(parent: Instance?)
	if self._model then
		self._model.Parent = parent or folder()
	end
end

-- The Model holding the effect's MeshParts (nil once destroyed or without kit data).
function ToonEffect:GetModel(): Model?
	return self._model
end

function ToonEffect:IsDone(): boolean
	return self._done
end

function ToonEffect:Destroy()
	self._done = true
	if self._model then
		self._model:Destroy()
		self._model = nil
	end
end

-- ------------------------------------------------------------------ per frame

local function followPosition(self): Vector3?
	local target = self.Follow
	if typeof(target) ~= "Instance" or not target.Parent then
		return nil
	end
	local p: Vector3
	if target:IsA("Model") then
		local root = target.PrimaryPart or target:FindFirstChild("HumanoidRootPart")
		if not root then
			return nil
		end
		p = (root :: BasePart).Position
	elseif target:IsA("BasePart") then
		p = target.Position
	elseif target:IsA("Attachment") then
		p = target.WorldPosition
	else
		return nil
	end
	if self.SnapGround then
		p = Vector3.new(p.X, ToonEffect.GroundY(p), p.Z)
	end
	return p
end

function ToonEffect:_step(dt: number)
	if self._done then
		return
	end
	local fp = followPosition(self)
	if fp then
		self.Position = fp
	end
	self._t += math.min(dt, MAX_STEP) * self.Speed
	local fps = self._fps
	local f = 1 + self._t * fps
	local evs = self._data.Events or {}
	if self.Looping and evs.loop_start and evs.loop_end and f >= evs.loop_end then
		local span = evs.loop_end - evs.loop_start
		f -= span
		self._t -= span / fps
		for name, at in evs do
			if at >= evs.loop_start and at < evs.loop_end then
				self._fired[name] = nil
			end
		end
	end
	self._frame = f
	self:_apply(f)
	for name, at in evs do
		if not self._fired[name] and f >= at then
			self._fired[name] = true
			for _, fn in self._events do
				task.spawn(fn, name)
			end
		end
	end
	if f >= self._frames then
		self._done = true
		for _, fn in self._finishedCallbacks do
			task.spawn(fn)
		end
		if self.FreeOnFinish then
			self:Destroy()
		end
	end
end

local camera = workspace.CurrentCamera

function ToonEffect:_apply(f: number)
	if not self._model then
		return
	end
	-- node world transforms: columns X, Y, Z (scaled) and origin
	local nodes = self._nodes
	local rootX, rootY, rootZ = self.Basis[1], self.Basis[2], self.Basis[3]
	local origin = self.Position
	for _, n in nodes do
		local d = n.Data
		local t = if d.AT then sampleKeys(d.AT, 3, f, false) else d.T
		local r = if n.RotOverride then n.RotOverride elseif d.AR then sampleKeys(d.AR, 4, f, true) else d.R
		local s = if d.AS then sampleKeys(d.AS, 3, f, false) else d.S
		local cx, cy, cz = quatToCols(r)
		cx, cy, cz = cx * s[1], cy * s[2], cz * s[3]
		local tv = Vector3.new(t[1], t[2], t[3])
		local px, py, pz, po
		if n.Parent > 0 then
			local p = nodes[n.Parent]
			px, py, pz, po = p.X, p.Y, p.Z, p.O
		else
			px, py, pz, po = rootX, rootY, rootZ, origin
		end
		n.X = px * cx.X + py * cx.Y + pz * cx.Z
		n.Y = px * cy.X + py * cy.Y + pz * cy.Z
		n.Z = px * cz.X + py * cz.Y + pz * cz.Z
		n.O = po + px * tv.X + py * tv.Y + pz * tv.Z
		local props = d.Props
		if props then
			n.Fade = if props.fade then sampleProp(props.fade, f) else 0
			n.Erode = if props.erode then sampleProp(props.erode, f) else 0
			n.Reach = if props.reach then sampleProp(props.reach, f) else nil
			n.Tail = if props.tail then sampleProp(props.tail, f) else nil
			n.Hide = if props.hide then sampleProp(props.hide, f) else 0
		end
		if self.FixBillboards and d.BB and camera then
			-- authored-camera-facing pieces, re-faced toward the live camera after the effect was turned
			local toCam = camera.CFrame.LookVector * -1
			local nl = Vector3.new(d.BB.n[1], d.BB.n[2], d.BB.n[3])
			local nw = (n.X * nl.X + n.Y * nl.Y + n.Z * nl.Z)
			if nw.Magnitude > 1e-6 then
				nw = nw.Unit
				local target = toCam
				local rot
				if d.BB.ribbon then
					local ll = Vector3.new(d.BB.l[1], d.BB.l[2], d.BB.l[3])
					local lw = n.X * ll.X + n.Y * ll.Y + n.Z * ll.Z
					if lw.Magnitude > 1e-6 then
						lw = lw.Unit
						target = toCam - lw * toCam:Dot(lw)
						local nPerp = nw - lw * nw:Dot(lw)
						if target.Magnitude > 1e-4 and nPerp.Magnitude > 1e-4 then
							target, nPerp = target.Unit, nPerp.Unit
							if nPerp:Dot(target) < 0 then
								target = -target
							end
							rot = rotateBetween(nPerp, target)
						end
					end
				else
					if nw:Dot(target) < 0 then
						target = -target
					end
					rot = rotateBetween(nw, target)
				end
				if rot then
					n.X, n.Y, n.Z = rot:VectorToWorldSpace(n.X), rot:VectorToWorldSpace(n.Y), rot:VectorToWorldSpace(n.Z)
				end
			end
		end
	end
	-- parts: each sits at its mesh centre in node space, sized by the node's scaled axes
	local opacity = self._opacity or 1
	local moveParts, moveCFrames = {}, {}
	for _, p in self._parts do
		if p.Dropped then
			continue
		end
		local n, info = p.Node, p.Info
		local lx, ly, lz = n.X.Magnitude, n.Y.Magnitude, n.Z.Magnitude
		local fade, erode, hide = 0, 0, 0
		-- props are inherited down the hierarchy only through the node itself (as Godot's instance uniforms)
		if n.Data.Props then
			fade, erode, hide = n.Fade, n.Erode, n.Hide
		end
		local visible = lx > 1e-5 and ly > 1e-5 and lz > 1e-5 and fade < 0.999 and erode < 0.999 and hide < 0.5
		if visible and info.L then
			local reach = n.Reach or 1.01
			local tail = n.Tail or -0.01
			local mid = (info.L[1] + info.L[2]) / 2
			visible = mid < reach and mid > tail
		end
		local alpha = if visible then info.A * (1 - math.max(fade, erode)) * opacity else 0
		alpha = math.floor(alpha * 50 + 0.5) / 50
		if alpha ~= p.Alpha then
			p.Alpha = alpha
			p.Part.Transparency = 1 - alpha
		end
		if alpha <= 0 then
			continue
		end
		local size = Vector3.new(math.max(info.Z[1] * lx, 0.001), math.max(info.Z[2] * ly, 0.001), math.max(info.Z[3] * lz, 0.001))
		if size ~= p.Size then
			p.Size = size
			p.Part.Size = size
		end
		local ux, uy = n.X / lx, n.Y / ly
		-- re-orthonormalise (a non-uniform parent scale can shear)
		local uz = ux:Cross(uy)
		if uz.Magnitude < 1e-6 then
			continue
		end
		uz = uz.Unit
		uy = uz:Cross(ux).Unit
		local centre = n.O + n.X * info.O[1] + n.Y * info.O[2] + n.Z * info.O[3]
		table.insert(moveParts, p.Part)
		table.insert(moveCFrames, CFrame.fromMatrix(centre, ux, uy, uz))
	end
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function ToonEffect._ensureLoop()
	if stepping then
		return
	end
	stepping = true
	RunService:BindToRenderStep("ToonEffect", Enum.RenderPriority.Camera.Value + 2, function(dt)
		local i = 1
		while i <= #live do
			local fx = live[i]
			if fx._done then
				table.remove(live, i)
			else
				local ok, err = pcall(fx._step, fx, dt)
				if not ok then
					warn(`[ToonEffect] {fx.EffectId}: {err}`)
					fx:Destroy()
				end
				i += 1
			end
		end
	end)
end

-- Prewarm: require every kit module (data parse) so the first cast doesn't stall.
function ToonEffect.Prewarm(kit: string)
	local f = kitsFolder:FindFirstChild(kit)
	if not f then
		return
	end
	for _, m in f:GetChildren() do
		if m:IsA("ModuleScript") then
			load(m.Name)
		end
	end
end

local _ = Players
return ToonEffect
