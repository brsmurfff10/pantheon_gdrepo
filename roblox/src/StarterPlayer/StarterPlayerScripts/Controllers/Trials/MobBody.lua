-- Trials mob bodies (client): every `IsMob` combatant is drawn as its Myth toon mob, a skinned mesh cloned from
-- ReplicatedStorage.VfxMeshes.Mobs.<MobId> (imported from vfx/Roblox/TrialsRealm1Mobs.glb), its Bones driven
-- every frame from StarterPlayerScripts/MobKits/<MobId> (both made by roblox/tools/mob_to_roblox.py). The
-- server's hitbox (an invisible anchored HumanoidRootPart) is hidden; the body follows it, smoothed.
--
-- Animation state comes from the model's attributes (TRIALS.md): MobState = Idle | Move | Attack | Special |
-- Death | Spawn, MobStateAt = the server time it began (for attacks: hit time - Impact, so the clip's impact
-- frame lands on the hit), MobAttack. Idle / Move loop; Attack / Special / Death play once (Death holds its
-- last frame, then the body fades over the kit's DeathFade window, outliving the server model).
-- The attack and death ToonEffects (kit "Trials", mob_<id>_<role>) start with their clip, frame-synced to it
-- (Myth's station effects are authored on the clip's timeline: the slash lands on the impact frame).
--
-- Bone math (see the MobKits header): model space = Myth scene x3, the mob facing +Z, feet at the origin.
-- Bone.CFrame = Rest (local), Bone.Transform = the clip's key. At load this checks the imported bones against
-- Rest: G maps model space onto the MeshPart's space (Import 3D re-centres the part; it would also absorb a
-- half turn if the import came in turned), and a bone whose imported local axes differ by K gets K^-1 * T * K.
--
-- Size: BodyScale (the boss reusing another mob's body, with BodyOf naming it), else MobScale, else x1.6 for
-- an Elite, else 1. Elites are tinted by their affix. A drop in Health flashes the body white. Without the
-- imported meshes a mob is drawn as a coloured capsule.
--
-- Combat-feel hooks (CombatFeelController): Freeze(model, seconds) holds the body's pose (hit-stop) and
-- Punch(model, direction, studs) knocks the body a little along a hit and springs it back. Both are cosmetic.
--
-- Life on top of the clips (all cosmetic, client only):
--   * Locomotion follows the body's real ground speed against its MoveSpeed attribute: standing still plays Idle
--     even while the server says Move, slow movement plays the kit's Walk clip, and the run cycle speeds up or
--     slows down with the speed so feet don't slide.
--   * Looping clips start at a random phase per mob, so a pack doesn't breathe and stride in lockstep.
--   * The body leans a little toward where it's moving, and flinches away from each hit (a drop in Health).
--   * A mob in its Spawn state rises out of the floor.
--
-- Extra clips (MobKits/Extra/<MobId>, from roblox/tools/mob_extra_clips.py) merge into the kit: a Special plays
-- the clip named after its attack key when the kit has one (Slam, Roar, ...; else the Attack clip, shifted so its
-- impact frame still lands on the hit), Spawn plays Spawn, and a hit plays Hit over Idle / Move (rate-limited,
-- bosses rarely), the procedural flinch covering the rest.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Controllers = script.Parent.Parent
local ToonEffect = require(Controllers:WaitForChild("ToonEffect"))
local HighlightController = require(Controllers:WaitForChild("HighlightController"))
local SkinJoint = require(Controllers:WaitForChild("SkinJoint"))
local kitsFolder = Controllers.Parent:WaitForChild("MobKits")

local MobBody = {}

local ELITE_SCALE = 1.6
local SMOOTH_TIME = 0.1 -- s: the body eases toward the (unsmoothed, CFrame-replicated) hitbox root
local SNAP_DISTANCE = 12 -- studs: further off than this (a teleport) snaps
local BLEND_TIME = 0.12 -- s: cross-fade between clips
local MAX_ATTACK_FX = 14
local MAX_DEATH_FX = 6
-- A death effect costs ~10-15 ms to build (mesh clones): an AoE wipe spawns at most this many per frame (by
-- Gfx_Quality), and Low keeps fewer alive; the rest of the pack still plays its death clip and fade.
local DEATH_FX_PER_FRAME = { Low = 1, Medium = 1, High = 1, Ultra = 2 }
local DEATH_FX_LIVE = { Low = 3, Medium = 4, High = 6, Ultra = 6 }
local deathFxThisFrame = 0
local FAR_DISTANCE = 320 -- studs from the camera: no bone updates past this
local HIT_FLASH = Color3.new(1, 1, 1)
local AFFIX_TINT: { [string]: Color3 } = {
	Shielded = Color3.fromRGB(150, 205, 255),
	Hasted = Color3.fromRGB(120, 255, 235),
	Vampiric = Color3.fromRGB(255, 110, 120),
	Molten = Color3.fromRGB(255, 150, 70),
}
local TINT_AMOUNT = 0.45
local CLIP_OF: { [string]: string } = {
	Idle = "Idle",
	Move = "Move",
	Walk = "Walk",
	Attack = "Attack",
	Special = "Attack",
	Death = "Death",
	Spawn = "Idle",
}
local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local PUNCH_TIME = 0.14 -- s: a hit's knock out and back
local SPEED_SMOOTH = 0.12 -- s: ground-speed smoothing
local STAND_RATIO = 0.15 -- below this fraction of MoveSpeed a moving mob plays Idle
local WALK_RATIO = 0.55 -- below this, Walk (when the kit has it)
local WALK_REF = 0.4 -- the fraction of MoveSpeed the Walk clip is authored for
local LEAN_MAX = math.rad(9) -- lean toward the movement at full speed
local LEAN_SMOOTH = 0.15
local FLINCH_ANGLE = math.rad(11)
local FLINCH_TIME = 0.24
local RISE_TIME = 0.45 -- s: a spawning mob rises out of the floor
local UP = Vector3.yAxis
local MAX_FREEZE = 0.15 -- s: the longest hit-stop
-- the kit's Hit clip plays over Idle / Move on a hit, at most this often (bosses shrug most hits off)
local HIT_COOLDOWN = 0.5
local HIT_COOLDOWN_ELITE = 1.2
local HIT_COOLDOWN_BOSS = 2.5
-- attack kinds whose own clip also plays the kit's attack ToonEffect (the strike lands where the clip strikes)
local STRIKE_KINDS = { Melee = true, Slam = true, Shockwave = true }

-- ------------------------------------------------------------------ kits

local prepared: { [string]: any } = {}

local function pascal(id: string): string
	local out = string.gsub(id, "(%w)(%w*)", function(a, b)
		return string.upper(a) .. b
	end)
	return (string.gsub(out, "_", ""))
end

local function meshesFolder(): Instance?
	local root = ReplicatedStorage:FindFirstChild("VfxMeshes")
	return root and root:FindFirstChild("Mobs")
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

-- Bones of an instance tree by kit index (name, or the name without the "<MobId>_" prefix).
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

-- A bone's rest frame in `main`'s space: Bone.CFrame chained up to the part that holds it.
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

-- Kit + the import checks for one body id (nil if there's no kit).
local function prepare(bodyId: string)
	local cached = prepared[bodyId]
	if cached == false then
		return nil
	elseif cached then
		-- the meshes may be imported after the first look: re-check a kit that had none
		local f = meshesFolder()
		if cached.Template or not (f and f:FindFirstChild(cached.Kit.MobId)) then
			return cached
		end
	end
	local module = kitsFolder:FindFirstChild(bodyId) or kitsFolder:FindFirstChild(pascal(bodyId))
	if not module then
		prepared[bodyId] = false
		warn(`[MobBody] no MobKits entry for {bodyId}`)
		return nil
	end
	local kit = require(module)
	-- extra clips (boss moves, Hit, Spawn: roblox/tools/mob_extra_clips.py) merge into a copy of the kit
	local extraFolder = kitsFolder:FindFirstChild("Extra")
	local extraModule = extraFolder and extraFolder:FindFirstChild(kit.MobId)
	if extraModule and extraModule:IsA("ModuleScript") then
		local ok, extra = pcall(require, extraModule)
		if ok and type(extra) == "table" and type(extra.Clips) == "table" then
			kit = table.clone(kit)
			kit.Clips = table.clone(kit.Clips)
			for name, clip in extra.Clips do
				kit.Clips[name] = clip
			end
			kit.Impacts = extra.Impacts or {}
		end
	end
	local n = #kit.Bones
	local rest, restWorld = table.create(n), table.create(n)
	for i = 1, n do
		rest[i] = cf7(kit.Rest[i])
		local p = kit.Parents[i]
		restWorld[i] = if p > 0 then restWorld[p] * rest[i] else rest[i]
	end
	local info = {
		Kit = kit,
		Rest = rest,
		RestWorld = restWorld,
		G = CFrame.identity,
		Conj = {},
		Dense = {},
		Template = nil,
	}
	local folder = meshesFolder()
	local template = folder and folder:FindFirstChild(kit.MobId)
	local main = template and mainMeshPart(template, kit.MobId)
	if template and main then
		info.Template = template
		local bones = findBones(template, kit)
		-- G: model space -> MeshPart space (a translation, and a half turn if the import came in turned)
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
				warn(`[MobBody] {kit.MobId}: imported bones are {string.format("%.2f", bestErr / count)} studs off the kit's rest pose`)
			end
			if best.Rotation ~= CFrame.identity then
				warn(`[MobBody] {kit.MobId}: the import came in turned; compensated`)
			end
			-- K: per-bone difference of local axes (Transform' = K^-1 * T * K)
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
	else
		info.Template = nil
	end
	prepared[bodyId] = info
	return info
end

-- Per-frame Transforms of one clip (expanded from the reduced keys once per kit).
local function denseClip(info, clipName: string)
	local dense = info.Dense[clipName]
	if dense then
		return dense
	end
	local clip = info.Kit.Clips[clipName]
	if not clip then
		return nil
	end
	local frames = clip.Frames
	local tracks = {}
	for i = 1, #info.Kit.Bones do
		local keys = clip.Keys[i]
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

-- ------------------------------------------------------------------ bodies

local tracked: { [Model]: boolean } = {}
local bodies: { [Model]: any } = {}
local corpses: { any } = {}
local liveAttackFx: { any } = {}
local liveDeathFx: { any } = {}
local corpseFolder: Folder? = nil

local function getCorpseFolder(): Folder
	if corpseFolder and corpseFolder.Parent then
		return corpseFolder
	end
	local f = Instance.new("Folder")
	f.Name = "TrialsMobBodies"
	f.Parent = workspace
	corpseFolder = f
	return f
end

local function rootOf(model: Model): BasePart?
	local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- A variant mob's look from its def (Shared/Trials/Mobs: BodyTint, BodyTintAmount, VariantScale), or nil.
local mobDefs: any = nil
local function variantLook(mobId: any): { Tint: Color3, Amount: number, Scale: number }?
	if typeof(mobId) ~= "string" then
		return nil
	end
	if mobDefs == nil then
		local ok, result = pcall(function()
			return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Trials"):WaitForChild("Mobs") :: ModuleScript)
		end)
		mobDefs = if ok and type(result) == "table" then result else false
	end
	local def = mobDefs and mobDefs.Defs and mobDefs.Defs[mobId]
	if type(def) ~= "table" or (typeof(def.BodyTint) ~= "Color3" and type(def.VariantScale) ~= "number") then
		return nil
	end
	return {
		Tint = if typeof(def.BodyTint) == "Color3" then def.BodyTint else Color3.new(1, 1, 1),
		Amount = math.clamp(tonumber(def.BodyTintAmount) or 0.7, 0, 1),
		Scale = math.clamp(tonumber(def.VariantScale) or 1, 0.5, 2),
	}
end

local function bodyScale(model: Model): number
	local s = model:GetAttribute("BodyScale")
	if typeof(s) == "number" then
		return s
	end
	s = model:GetAttribute("MobScale")
	if typeof(s) == "number" then
		return s
	end
	return if model:GetAttribute("Elite") then ELITE_SCALE else 1
end

local function prune(list: { any }): number
	local i = 1
	while i <= #list do
		if list[i]:IsDone() then
			table.remove(list, i)
		else
			i += 1
		end
	end
	return #list
end

local function cosmetic(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
end

local function buildCapsule(kit, scale: number, color: Color3): Model
	local m = Instance.new("Model")
	m.Name = "MobBody"
	local h = (if kit then kit.Height else 6) * scale
	local w = math.max((if kit then kit.Width else 3) * scale * 0.6, 1.2)
	local body = Instance.new("Part")
	body.Name = "Capsule"
	body.Shape = Enum.PartType.Cylinder
	body.Size = Vector3.new(math.max(h - w, 0.2), w, w)
	body.Color = color
	body.Material = Enum.Material.SmoothPlastic
	cosmetic(body)
	body.Parent = m
	for _, n in { "Top", "Bottom" } do
		local cap = Instance.new("Part")
		cap.Name = n
		cap.Shape = Enum.PartType.Ball
		cap.Size = Vector3.one * w
		cap.Color = color
		cap.Material = Enum.Material.SmoothPlastic
		cosmetic(cap)
		cap.Parent = m
	end
	m.PrimaryPart = body
	return m
end

local function createBody(model: Model)
	local root = rootOf(model)
	if not root then
		return nil
	end
	local mobId = model:GetAttribute("BodyOf") or model:GetAttribute("MobId")
	if typeof(mobId) ~= "string" then
		return nil
	end
	local info = prepare(mobId)
	local kit = info and info.Kit
	local scale = bodyScale(model)
	local elite = model:GetAttribute("Elite")
	local tint = Color3.new(1, 1, 1)
	-- a variant (Shared/Trials/Mobs VariantOf: an Online world's re-skinned mob) tints and resizes its base's body
	local variant = variantLook(model:GetAttribute("MobId"))
	if variant then
		scale *= variant.Scale
		tint = tint:Lerp(variant.Tint, variant.Amount)
	end
	if typeof(elite) == "string" then
		tint = tint:Lerp(AFFIX_TINT[elite] or Color3.fromRGB(255, 220, 120), TINT_AMOUNT)
	end
	local body = {
		Model = model,
		Root = root,
		Info = info,
		Scale = scale,
		Parts = {},
		Base = {} :: { [BasePart]: number }, -- template transparency: the rig's RootPart is 1 and stays hidden
		Offsets = {},
		Bones = {},
		Clip = nil,
		StateAt = nil,
		Blend = nil,
		BlendAt = 0,
		Last = {},
		AttackFxAt = nil,
		DeathAt = nil,
		Fade = -1,
		Smoothed = nil,
		Hidden = {},
		Connections = {},
		FreezeUntil = 0,
		PunchAt = -1,
		PunchVec = Vector3.zero,
		Phase = math.random() * 10, -- s: offset into looping clips
		LoopT = 0, -- s: the locomotion clip's own clock (advances with the ground speed)
		Speed = 0,
		MoveDir = Vector3.zero,
		PrevPos = nil,
		Lean = Vector3.zero, -- the lean's axis * angle
		FlinchAt = -1,
		RiseAt = nil,
		HitAt = nil, -- server time the Hit clip began
		HitClock = -math.huge,
	}
	local visual: Model
	if info and info.Template then
		local clone = info.Template:Clone()
		if clone:IsA("Model") then
			visual = clone
		else
			visual = Instance.new("Model")
			clone.Parent = visual
		end
		visual.Name = "MobBody"
		SkinJoint.Bind(visual) -- skinned mesh follows its bones
		if math.abs(scale - 1) > 1e-3 then
			visual:ScaleTo(scale)
		end
		local main = mainMeshPart(visual, kit.MobId) :: MeshPart
		body.Main = main
		for _, d in visual:GetDescendants() do
			if d:IsA("BasePart") then
				cosmetic(d)
				d.CastShadow = true
				if d:IsA("MeshPart") then
					d.Color = tint
				end
				body.Base[d] = d.Transparency
				table.insert(body.Parts, d)
				table.insert(body.Offsets, main.CFrame:ToObjectSpace(d.CFrame))
			end
		end
		body.Bones = findBones(visual, kit)
		local g = info.G
		body.GInv = (CFrame.new(g.Position * scale) * g.Rotation):Inverse()
	else
		local c = kit and kit.Color
		local color = if c then Color3.new(c[1], c[2], c[3]) else Color3.fromRGB(180, 150, 110)
		visual = buildCapsule(kit, scale, color:Lerp(tint, if elite then 0.5 else 0))
		local main = visual.PrimaryPart :: BasePart
		body.Main = main
		body.Capsule = true
		local h = (if kit then kit.Height else 6) * scale
		local w = (main :: BasePart).Size.Y
		local len = (main :: BasePart).Size.X
		main.CFrame = CFrame.new(0, h / 2, 0) * CFrame.Angles(0, 0, math.pi / 2)
		for _, d in visual:GetChildren() do
			if d:IsA("BasePart") then
				if d.Name == "Top" then
					d.CFrame = CFrame.new(0, w / 2 + len, 0)
				elseif d.Name == "Bottom" then
					d.CFrame = CFrame.new(0, w / 2, 0)
				end
				table.insert(body.Parts, d)
			end
		end
		-- offsets from the feet frame (capsule parts are placed relative to the feet, not to a mesh)
		for i, p in body.Parts do
			body.Offsets[i] = p.CFrame
		end
		body.GInv = CFrame.identity
	end
	visual.Parent = model -- inside the mob: its Highlight (status glows, hit flashes) covers the body
	body.Visual = visual
	-- hide the hitbox (everything of the server's model but the body and the team ring)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and not d:IsDescendantOf(visual) and d.Name ~= "CombatantRing" then
			table.insert(body.Hidden, d)
		end
	end
	local lastHealth = model:GetAttribute("Health")
	table.insert(body.Connections, model:GetAttributeChangedSignal("Health"):Connect(function()
		local h = model:GetAttribute("Health")
		if typeof(h) == "number" and typeof(lastHealth) == "number" and h < lastHealth - 1e-3 and h > 0 then
			HighlightController.Flash(model, HIT_FLASH)
			local clock = os.clock()
			local hasHit = body.Info and body.Info.Kit.Clips.Hit ~= nil
			local cooldown = if model:GetAttribute("Boss") == true
				then HIT_COOLDOWN_BOSS
				elseif model:GetAttribute("Elite") ~= nil then HIT_COOLDOWN_ELITE
				else HIT_COOLDOWN
			local state = model:GetAttribute("MobState")
			if hasHit and (state == "Idle" or state == "Move") and clock - body.HitClock >= cooldown then
				body.HitClock = clock
				body.HitAt = workspace:GetServerTimeNow()
			else -- mid-attack, cooling down, or no clip: the procedural flinch
				body.FlinchAt = clock
			end
		end
		lastHealth = h
	end))
	return body
end

local function destroyBody(body)
	for _, c in body.Connections do
		c:Disconnect()
	end
	if body.Visual then
		body.Visual:Destroy()
	end
end

-- The feet frame: smoothed toward the hitbox root (anchored, moved by CFrame on the server: no interpolation).
local function feetFrame(body, dt: number): CFrame
	local root = body.Root
	local target: CFrame
	if root and root.Parent then
		local p = root.Position - Vector3.new(0, root.Size.Y / 2, 0)
		local look = root.CFrame.LookVector
		look = Vector3.new(look.X, 0, look.Z)
		if look.Magnitude < 1e-4 then
			look = Vector3.new(0, 0, -1)
		end
		target = CFrame.lookAt(p, p + look.Unit)
		body.LastTarget = target
	else
		target = body.LastTarget or body.Smoothed or CFrame.identity
	end
	local s = body.Smoothed
	if not s or (s.Position - target.Position).Magnitude > SNAP_DISTANCE * body.Scale then
		s = target
	else
		s = s:Lerp(target, 1 - math.exp(-dt / SMOOTH_TIME))
	end
	body.Smoothed = s
	return s
end

local function spawnFx(body, role: string, frame: CFrame, elapsed: number)
	local info = body.Info
	local fx = info and info.Kit.Fx and info.Kit.Fx[role]
	if not fx or not ToonEffect.Available("Trials") then
		return
	end
	local list = if role == "Death" then liveDeathFx else liveAttackFx
	local maxLive = MAX_ATTACK_FX
	if role == "Death" then
		local q = Players.LocalPlayer:GetAttribute("Gfx_Quality")
		q = if type(q) == "string" and DEATH_FX_LIVE[q] then q else "High"
		if deathFxThisFrame >= DEATH_FX_PER_FRAME[q] then
			return
		end
		maxLive = math.min(MAX_DEATH_FX, DEATH_FX_LIVE[q])
	end
	if prune(list) >= maxLive then
		return
	end
	if role == "Death" then
		deathFxThisFrame += 1
	end
	local feet = frame.Position
	local look = frame.LookVector
	local anchor = Vector3.new(fx.Anchor[1], fx.Anchor[2], fx.Anchor[3])
	local axis = Vector3.new(fx.Axis[1], fx.Axis[2], fx.Axis[3])
	-- fx.Scale: an effect borrowed from a smaller mob (Gashadokuro's death is the Skeletal Hoplite's, x1.9)
	local scale = (info.Kit.Scale or 3) * body.Scale * (tonumber(fx.Scale) or 1)
	local ok, effect = pcall(ToonEffect.SpawnAnchored, fx.Id, feet, anchor, look, axis, scale)
	if not ok or not effect then
		return
	end
	-- ToonEffect grounds on the arena floor; Trials rooms have their own floor height
	effect.SnapGround = false
	effect.Position += Vector3.new(0, feet.Y - ToonEffect.GroundY(feet), 0)
	local start = (fx.Start or 1) + elapsed * 30
	if start > (fx.Frames or math.huge) then
		effect:Destroy()
		return
	end
	effect:SetStartFrame(start)
	effect:_apply(start)
	table.insert(list, effect)
end

local function pose(body, clipName: string, t: number, now: number)
	local info = body.Info
	if not info or not info.Template then
		return
	end
	local clip = denseClip(info, clipName)
	if not clip then
		return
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
	local blend = body.Blend
	local w = 1
	if blend then
		w = math.clamp((now - body.BlendAt) / BLEND_TIME, 0, 1)
		if w >= 1 then
			body.Blend = nil
			blend = nil
		end
	end
	local scale = body.Scale
	local scaled = math.abs(scale - 1) > 1e-3
	for i, bone in body.Bones do
		if not bone then
			continue
		end
		local track = clip.Tracks[i]
		local cf
		if track then
			cf = track[i0 + 1]:Lerp(track[i1 + 1], u)
			if scaled then
				cf = CFrame.new(cf.Position * scale) * cf.Rotation
			end
		else
			cf = CFrame.identity
		end
		if blend then
			cf = (blend[i] or CFrame.identity):Lerp(cf, w)
		end
		body.Last[i] = cf
		bone.Transform = cf
	end
end

local function setFade(body, alpha: number)
	if math.abs(alpha - body.Fade) < 0.02 then
		return
	end
	body.Fade = alpha
	for _, p in body.Parts do
		p.Transparency = math.max(alpha, body.Base[p] or 0)
	end
end

-- The feet frame with the running hit knock added (out and back over PUNCH_TIME).
local function punched(body, frame: CFrame, clock: number): CFrame
	local t = (clock - body.PunchAt) / PUNCH_TIME
	if t < 0 or t >= 1 then
		return frame
	end
	return frame + body.PunchVec * (math.sin(t * math.pi) * (1 - t * 0.5))
end

local function moveSpeedOf(model: Model): number
	local v = model:GetAttribute("MoveSpeed")
	return if typeof(v) == "number" and v > 0 then v else 12
end

-- Tracks the body's ground speed and direction from its smoothed feet frame.
local function trackSpeed(body, frame: CFrame, dt: number)
	local prev = body.PrevPos
	body.PrevPos = frame.Position
	if not prev or dt <= 0 then
		return
	end
	local delta = frame.Position - prev
	delta = Vector3.new(delta.X, 0, delta.Z)
	local speed = delta.Magnitude / dt
	if speed > 200 then -- a snap / teleport
		speed = 0
	end
	local k = 1 - math.exp(-dt / SPEED_SMOOTH)
	body.Speed += (speed - body.Speed) * k
	if delta.Magnitude > 1e-4 then
		body.MoveDir = body.MoveDir:Lerp(delta.Unit, k)
	end
end

-- The locomotion clip and its playback rate for a mob the server has in Move (rate nil: stand, play Idle).
local function locomotion(body, model: Model): (string, number?)
	local ratio = body.Speed / moveSpeedOf(model)
	if ratio < STAND_RATIO then
		return "Idle", nil
	end
	local clips = body.Info and body.Info.Kit and body.Info.Kit.Clips
	if clips and clips.Walk and ratio < WALK_RATIO then
		return "Walk", math.clamp(ratio / WALK_REF, 0.6, 1.4)
	end
	return "Move", math.clamp(ratio, 0.6, 1.6)
end

-- Lean, flinch and spawn rise, applied about the feet.
local function adorn(body, frame: CFrame, moving: boolean, dt: number, clock: number, now: number): CFrame
	local soften = math.sqrt(math.max(body.Scale, 1)) -- big bodies tilt less
	-- lean toward the movement
	local target = Vector3.zero
	if moving and body.MoveDir.Magnitude > 0.2 then
		local amount = math.clamp(body.Speed / moveSpeedOf(body.Model), 0, 1.2) * LEAN_MAX / soften
		target = UP:Cross(body.MoveDir.Unit) * amount
	end
	body.Lean = body.Lean:Lerp(target, 1 - math.exp(-dt / LEAN_SMOOTH))
	local tilt = body.Lean
	-- flinch away from a hit
	local u = (clock - body.FlinchAt) / FLINCH_TIME
	if u >= 0 and u < 1 then
		local away: Vector3
		local punchAge = clock - body.PunchAt
		if punchAge >= 0 and punchAge < 0.3 and body.PunchVec.Magnitude > 1e-3 then
			away = body.PunchVec.Unit
		else
			local back = -frame.LookVector
			back = Vector3.new(back.X, 0, back.Z)
			away = if back.Magnitude > 1e-3 then back.Unit else Vector3.zAxis
		end
		local angle = FLINCH_ANGLE * math.sin(u * math.pi) * (1 - u * 0.4) / soften
		tilt += UP:Cross(away) * angle
	end
	local out = frame
	local angle = tilt.Magnitude
	if angle > 1e-4 then
		out = CFrame.new(frame.Position) * CFrame.fromAxisAngle(tilt / angle, angle) * frame.Rotation
	end
	-- rise out of the floor
	if body.RiseAt then
		local r = (now - body.RiseAt) / RISE_TIME
		if r >= 1 then
			body.RiseAt = nil
		elseif r >= 0 then
			local kit = body.Info and body.Info.Kit
			local height = (if kit then kit.Height else 6) * body.Scale
			local e = 1 - (1 - r) ^ 3
			out = out - Vector3.new(0, height * 0.85 * (1 - e), 0)
		end
	end
	return out
end

local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local function place(body, frame: CFrame)
	local base
	if body.Capsule then
		base = frame
	else
		-- model space faces +Z; the hitbox faces its LookVector (-Z)
		base = frame * HALF_TURN * body.GInv
	end
	for i, p in body.Parts do
		table.insert(moveParts, p)
		table.insert(moveCFrames, base * body.Offsets[i])
	end
end

-- The mob definition's attack (Shared/Trials/Mobs), for its Kind and Impact.
local mobDefs: any = nil
local function attackDefOf(model: Model, key: any): any
	if typeof(key) ~= "string" then
		return nil
	end
	if mobDefs == nil then
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local trials = shared and shared:FindFirstChild("Trials")
		local module = trials and trials:FindFirstChild("Mobs")
		local ok, mobs = false, nil
		if module then
			ok, mobs = pcall(require, module)
		end
		mobDefs = if ok and type(mobs) == "table" and type(mobs.Defs) == "table" then mobs.Defs else false
	end
	local def = mobDefs and mobDefs[model:GetAttribute("MobId")]
	return def and def.Attacks and def.Attacks[key]
end

local function stateOf(model: Model): (string, number, string?)
	local state = model:GetAttribute("MobState")
	local at = model:GetAttribute("MobStateAt")
	return if typeof(state) == "string" then state else "Idle", if typeof(at) == "number" then at else 0, model:GetAttribute("MobAttack")
end

local function beginDeath(body, deathAt: number, now: number)
	if body.DeathAt then
		return
	end
	body.DeathAt = deathAt
	body.Blend, body.BlendAt = table.clone(body.Last), now
	local frame = body.Smoothed or body.LastTarget
	if frame then
		spawnFx(body, "Death", frame, now - deathAt)
	end
end

local function step(dt: number)
	local now = workspace:GetServerTimeNow()
	local clock = os.clock()
	local camera = workspace.CurrentCamera
	local camPos = if camera then camera.CFrame.Position else Vector3.zero
	table.clear(moveParts)
	table.clear(moveCFrames)
	deathFxThisFrame = 0
	for model in tracked do
		if model.Parent == nil then
			tracked[model] = nil
			local body = bodies[model]
			bodies[model] = nil
			if body then
				local h = model:GetAttribute("Health")
				if body.DeathAt or (typeof(h) == "number" and h <= 0) then
					beginDeath(body, body.DeathAt or now, now)
					body.Visual.Parent = getCorpseFolder()
					table.insert(corpses, body)
				else
					destroyBody(body)
				end
			end
			continue
		end
		if model:GetAttribute("IsMob") ~= true then
			continue
		end
		local body = bodies[model]
		if not body then
			body = createBody(model)
			if not body then
				continue
			end
			bodies[model] = body
			local st, stAt = stateOf(model)
			if st == "Spawn" and now - stAt < RISE_TIME then
				body.RiseAt = stAt
			end
		end
		-- the server's hitbox stays hidden on this client
		for _, p in body.Hidden do
			p.LocalTransparencyModifier = 1
		end
		local frame = feetFrame(body, dt)
		local state, at, _attack = stateOf(model)
		local h = model:GetAttribute("Health")
		if state == "Death" or (typeof(h) == "number" and h <= 0 and model:GetAttribute("Dead") == true) then
			beginDeath(body, if state == "Death" then at else now, now)
		end
		if body.DeathAt then
			table.insert(corpses, body)
			bodies[model] = nil
			tracked[model] = nil
			body.Visual.Parent = getCorpseFolder()
			continue
		end
		trackSpeed(body, frame, dt)
		local clipName = CLIP_OF[state] or "Idle"
		local clips = body.Info and body.Info.Kit.Clips
		local attackDef = if state == "Special" or state == "Attack" then attackDefOf(model, _attack) else nil
		local clipShift = 0 -- s: the generic Attack clip standing in for a special whose Impact differs from it
		if state == "Special" and clips then
			-- an attack may name the clip it plays (Clip, the Myth bosses: several moves share one clip)
			local clipKey = if attackDef and typeof(attackDef.Clip) == "string" then attackDef.Clip else _attack
			if typeof(clipKey) == "string" and not CLIP_OF[clipKey] and clips[clipKey] then
				clipName = clipKey
			elseif attackDef and typeof(attackDef.Impact) == "number" and body.Info.Kit.Impact then
				clipShift = attackDef.Impact - body.Info.Kit.Impact
			end
		elseif state == "Spawn" and clips and clips.Spawn then
			clipName = "Spawn"
		end
		local loopRate: number? = nil
		if state == "Move" then
			clipName, loopRate = locomotion(body, model)
		end
		-- a hit reaction over Idle / Move
		if body.HitAt and clips and clips.Hit and (state == "Idle" or state == "Move") then
			if now - body.HitAt < clips.Hit.Length then
				clipName, loopRate, at = "Hit", nil, body.HitAt
			else
				body.HitAt = nil
			end
		elseif body.HitAt and state ~= "Idle" and state ~= "Move" then
			body.HitAt = nil
		end
		local frozen = clock < body.FreezeUntil
		if loopRate and not frozen then
			body.LoopT += dt * loopRate
		end
		-- a new server state restarts the clip, except locomotion carrying on in the same clip
		if body.Clip ~= clipName or (body.StateAt ~= at and not (loopRate and body.Clip == clipName)) then
			if body.Clip then
				body.Blend, body.BlendAt = table.clone(body.Last), now
			end
			body.Clip, body.StateAt = clipName, at
			if (state == "Attack" or state == "Special") and body.AttackFxAt ~= at then
				body.AttackFxAt = at
				local kit = body.Info and body.Info.Kit
				if clipName == "Attack" then
					spawnFx(body, "Attack", frame, now - at - clipShift)
				elseif kit and kit.Impacts and kit.Impacts[clipName] and kit.Impact
					and attackDef and STRIKE_KINDS[attackDef.Kind] then
					-- the special's own clip: line the strike effect up with its impact frame
					spawnFx(body, "Attack", frame, now - at - (kit.Impacts[clipName] - kit.Impact))
				end
			end
		end
		if (frame.Position - camPos).Magnitude < FAR_DISTANCE and not frozen then
			local t
			if loopRate then
				t = body.LoopT + body.Phase
			elseif clipName == "Idle" then
				t = now - at + body.Phase
			else
				t = now - at - clipShift
			end
			pose(body, clipName, t, now)
		end
		place(body, punched(body, adorn(body, frame, loopRate ~= nil, dt, clock, now), clock))
	end
	-- corpses: the death clip, then the fade
	local i = 1
	while i <= #corpses do
		local body = corpses[i]
		local t = now - body.DeathAt
		local kit = body.Info and body.Info.Kit
		local fade = kit and kit.DeathFade or { Start = 2.5, Length = 0.8 }
		if t >= fade.Start + fade.Length or not body.Visual.Parent then
			destroyBody(body)
			table.remove(corpses, i)
			continue
		end
		local frame = feetFrame(body, dt)
		if clock >= body.FreezeUntil then
			pose(body, "Death", t, now)
		end
		setFade(body, math.clamp((t - fade.Start) / math.max(fade.Length, 1e-3), 0, 1))
		place(body, punched(body, adorn(body, frame, false, dt, clock, now), clock))
		i += 1
	end
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

-- A live body, or the corpse of a mob that just died (a killing blow's hit-stop lands on the corpse).
local function bodyOf(model: Model)
	local body = bodies[model]
	if body then
		return body
	end
	for i = #corpses, math.max(#corpses - 8, 1), -1 do
		if corpses[i].Model == model then
			return corpses[i]
		end
	end
	return nil
end

-- Hit-stop: holds the mob's current pose for `seconds` (capped), then the clip carries on from server time.
function MobBody.Freeze(model: Model, seconds: number)
	local body = bodyOf(model)
	if body and typeof(seconds) == "number" and seconds > 0 then
		body.FreezeUntil = math.max(body.FreezeUntil, os.clock() + math.min(seconds, MAX_FREEZE))
	end
end

-- Knocks the mob's body `studs` along `direction` (flattened) and springs it back; bigger bodies move less.
function MobBody.Punch(model: Model, direction: Vector3, studs: number)
	local body = bodyOf(model)
	if not body or typeof(direction) ~= "Vector3" or typeof(studs) ~= "number" then
		return
	end
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 1e-3 then
		return
	end
	body.PunchVec = flat.Unit * math.clamp(studs / math.max(body.Scale, 1), 0, 1.5)
	body.PunchAt = os.clock()
end

-- Draws a client-made mob model too (the menu backdrop's posed mobs): a Model with an anchored HumanoidRootPart and
-- the server's mob attributes (IsMob, MobId, BodyOf / BodyScale / MobScale, Elite, MobState, MobStateAt), untagged
-- so no other controller treats it as a combatant. Destroying the model removes the body.
function MobBody.Track(model: Model)
	tracked[model] = true
end

-- The body drawn for a mob model (nil when it has none yet).
function MobBody.Get(model: Model): Model?
	local body = bodies[model]
	return body and body.Visual
end

function MobBody.Start()
	local function track(instance: Instance)
		if instance:IsA("Model") then
			tracked[instance] = true
		end
	end
	for _, m in CollectionService:GetTagged("Combatant") do
		track(m)
	end
	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(track)
	ToonEffect.Prewarm("Trials")
	RunService:BindToRenderStep("TrialsMobBody", Enum.RenderPriority.Camera.Value + 1, function(dt)
		local ok, err = pcall(step, dt)
		if not ok then
			warn(`[MobBody] {err}`)
		end
	end)
end

return MobBody
