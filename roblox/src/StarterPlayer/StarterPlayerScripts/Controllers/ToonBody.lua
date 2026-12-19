-- Every champion's Blender toon body in place of the Roblox avatar (Godot Combatant._toon_body): the
-- `<champ>_model` kit (ToonKits/<Champ>/<champ>_model, meshes in ReplicatedStorage.VfxMeshes.Bodies, imported
-- from vfx/Roblox/ToonBodies.glb) played looping at the character's feet, turned onto its facing (the bodies
-- are authored facing +X with their feet at the origin). The avatar's own parts are hidden on this client.
--
-- Status looks (effects.gd _update_bodies / _tint_body): hidden when dead, burrowed or phased, or invisible to
-- an enemy; see-through when invisible to its own side; stone grey when petrified, gold when gilded.
--
-- Downed (Trials: attribute Downed, set by TrialService when a run champion hits 0 health): the body stays, slumped
-- forward onto its knees (the whole body leans and sinks, its idle clip slowed to a laboured breath), greyed, and
-- straightens up as allies revive it (attribute ReviveProgress 0..1). DownedController draws the revive ring.
--
-- Champion FX modules pose a body's pivots through ToonBody.SetNodeRotation (Ostra's shoulder, ...).
-- HeroAnimator (procedural locomotion, casts, reactions, emotes) layers over the clip through SetPose (an offset on
-- the body's root, about the feet, with a per-axis scale and an optional smoothed yaw) and HoldDeath (keeps a dead
-- body for a moment so it can topple; without it a dead body is hidden at once, as before).
-- A champion whose body meshes aren't imported keeps its avatar.
--
-- Skinned bodies (ONLINE.md Wave 5): a champion with a HeroKit (HeroKits/<Champ>) whose mesh is imported
-- (ReplicatedStorage.VfxMeshes.Heroes.<Champ>) is drawn by HeroBody instead of the reel figure: the rigged toon body
-- playing clips (locomotion, attacks and casts from CombatEvent, hits, stun, death, emotes, the ride pose). This
-- module still owns the character: it hides the avatar, works out the status look and hands HeroBody the feet,
-- facing and HeroAnimator's pose each frame. Get returns HeroBody's proxy for such a body (SetNodeRotation is a
-- no-op: the clips own the arms); IsSkinned tells HeroAnimator to keep to root motion (lean, recoil, level-up spin).
--
-- Pantheon Online (ONLINE.md "Patrons" / "Look"): a character's FormBody attribute (Champion Form, PatronService: a
-- temporary patron body) is drawn instead of its ChampionId while set; otherwise the hero's class base body (LookBody,
-- Shared/Online/HeroLook + BaseBodies) when its meshes are imported, else the ChampionId body. LookPalette tints a
-- skinned body when no status look applies (and not in Champion Form).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local HeroLook: any = nil
do
	local ok, module = pcall(function()
		return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Online"):WaitForChild("HeroLook", 5))
	end)
	HeroLook = if ok then module else nil
end
local ToonEffect = require(script.Parent.ToonEffect)
local HeroBody = require(script.Parent.HeroBody)

local ToonBody = {}

-- ChampionId -> body effect and its scale (kit units -> studs). Godot combatant.gd: the original seven's roster
-- bodies and the newer kits at 3x; Plutus and Mammon at 2x.
local BODIES: { [string]: { Id: string, Kit: string, Scale: number } } = {}
for _, champ in { "Vex", "Bront", "Nyx", "Liora", "Korrin", "Thessa", "Maren", "Ostra", "Ariadne", "Oren", "Khepri", "Skadi", "Lyra", "Tamamo" } do
	BODIES[champ] = { Id = string.lower(champ) .. "_model", Kit = champ, Scale = 3 }
end
BODIES.Plutus = { Id = "plutus_model", Kit = "Plutus", Scale = 2 }
BODIES.Mammon = { Id = "mammon_model", Kit = "Mammon", Scale = 2 }
BODIES.TamamoClone = { Id = "tamamo_model", Kit = "Tamamo", Scale = 3 }
-- class base bodies (Base_<Class>_<Frame>): skinned only (HeroBody), never a reel figure
local baseSpecs: { [string]: { Id: string, Kit: string, Scale: number } } = {}
local function baseSpec(bodyId: string)
	local spec = baseSpecs[bodyId]
	if not spec then
		spec = { Id = "", Kit = bodyId, Scale = 3 }
		baseSpecs[bodyId] = spec
	end
	return spec
end

local STONE = Color3.fromRGB(150, 150, 158)
local DOWNED_TINT = Color3.fromRGB(170, 170, 190)
local DOWNED_LEAN = math.rad(52) -- forward slump when fully down
local DOWNED_SQUASH = 0.68 -- height kept (kneeling)
local DOWNED_FALL = 0.4 -- seconds to slump
local GILDED = Color3.fromRGB(255, 214, 120)
local WHITE = Color3.new(1, 1, 1)

type Body = { Fx: any, Look: string, Champion: string, Overrides: { [string]: any }, Downed: boolean?, BaseFeet: Vector3?, BaseYaw: number? }
type Pose = { Offset: CFrame, Scale: Vector3, Yaw: number? }
local bodies: { [Model]: Body } = {}
local poses: { [Model]: Pose } = {}
local deathHolds: { [Model]: number } = {}
local tracked: { [Model]: boolean } = {}
local hidden: { [Model]: boolean } = {}

local function rootOf(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

local function alive(model: Model): boolean
	local health = model:GetAttribute("Health")
	return model:GetAttribute("Dead") ~= true and (typeof(health) ~= "number" or health > 0)
end

local function statusActive(model: Model, status: string, serverNow: number): boolean
	local endsAt = model:GetAttribute("Status_" .. status)
	return typeof(endsAt) == "number" and endsAt > serverNow
end

local function enemyOfMe(model: Model): boolean
	local me = Players.LocalPlayer and Players.LocalPlayer.Character
	local myTeam = me and me:GetAttribute("TeamId")
	if myTeam == nil then
		return false
	end
	return model:GetAttribute("TeamId") ~= myTeam
end

-- The avatar's own look: body parts, accessories, decals (the team ring stays). Re-applied every frame:
-- Roblox resets LocalTransparencyModifier.
-- The parts and decals that list covers, per model, re-listed only when the model's descendants change (walking every
-- character's children and accessories each frame was the expensive half; the writes stay per frame).
type AvatarCache = { Items: { Instance }, Dirty: boolean, Connections: { RBXScriptConnection } }
local avatarCache: { [Model]: AvatarCache } = {}

local function avatarItems(model: Model): { Instance }
	local cache = avatarCache[model]
	if not cache then
		local fresh: AvatarCache = { Items = {}, Dirty = true, Connections = {} }
		local function mark()
			fresh.Dirty = true
		end
		table.insert(fresh.Connections, model.DescendantAdded:Connect(mark))
		table.insert(fresh.Connections, model.DescendantRemoving:Connect(mark))
		avatarCache[model] = fresh
		cache = fresh
	end
	local c = cache :: AvatarCache
	if c.Dirty then
		c.Dirty = false
		local items: { Instance } = {}
		for _, child in model:GetChildren() do
			if child:IsA("BasePart") then
				if child.Name ~= "CombatantRing" then
					table.insert(items, child)
					for _, d in child:GetChildren() do
						if d:IsA("Decal") then
							table.insert(items, d)
						end
					end
				end
			elseif child:IsA("Accessory") then
				for _, d in child:GetDescendants() do
					if d:IsA("BasePart") or d:IsA("Decal") then
						table.insert(items, d)
					end
				end
			end
		end
		c.Items = items
	end
	return c.Items
end

local function dropAvatarCache(model: Model)
	local cache = avatarCache[model]
	if cache then
		avatarCache[model] = nil
		for _, connection in cache.Connections do
			connection:Disconnect()
		end
	end
end

local function setAvatarHidden(model: Model, amount: number)
	for _, item in avatarItems(model) do
		(item :: any).LocalTransparencyModifier = amount
	end
end

local function feetOf(model: Model, root: BasePart): Vector3
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local y
	if humanoid and humanoid.RigType == Enum.HumanoidRigType.R15 then
		y = root.Position.Y - (humanoid.HipHeight + root.Size.Y / 2)
	elseif humanoid then
		y = root.Position.Y - root.Size.Y / 2 - 2
	else
		y = Config.Arena.FloorY or (root.Position.Y - root.Size.Y / 2)
	end
	return Vector3.new(root.Position.X, y, root.Position.Z)
end

-- Authored +X turned onto the facing.
local function yawOf(look: Vector3): number
	local d = Vector3.new(look.X, 0, look.Z)
	if d.Magnitude < 1e-4 then
		d = Vector3.new(0, 0, -1)
	end
	d = d.Unit
	return math.atan2(-d.X, -d.Z) + math.pi / 2
end

-- The body's root at the feet, turned onto `yaw`, with HeroAnimator's pose (if any) on top.
local function placeBody(b: Body, scale: number, feet: Vector3, yaw: number, pose: Pose?)
	local fx = b.Fx
	if not pose then
		fx.Position = feet
		fx:SetYaw(yaw, scale)
		return
	end
	local cf = CFrame.new(feet) * CFrame.Angles(0, pose.Yaw or yaw, 0) * pose.Offset
	local k = pose.Scale
	fx.Position = cf.Position
	fx.Basis = { cf.XVector * (scale * k.X), cf.YVector * (scale * k.Y), cf.ZVector * (scale * k.Z) }
end

local function removeBody(model: Model)
	local body = bodies[model]
	bodies[model] = nil
	deathHolds[model] = nil
	if body then
		body.Fx:Destroy()
	end
end

local function restoreAvatar(model: Model)
	removeBody(model)
	HeroBody.Release(model)
	if hidden[model] then
		hidden[model] = nil
		if model.Parent then
			setAvatarHidden(model, 0)
		end
	end
end

-- The status look ToonBody gives every body: opacity and tint (hidden / see-through / stone / gilded / downed).
local function statusLook(model: Model, serverNow: number, downed: boolean): (number, Color3, boolean)
	local gone = statusActive(model, "Burrowed", serverNow) or statusActive(model, "Phased", serverNow)
		or (statusActive(model, "Invisible", serverNow) and enemyOfMe(model))
	local opacity = if gone then 0 elseif statusActive(model, "Invisible", serverNow) then 0.35 else 1
	local stone = statusActive(model, "Petrified", serverNow)
	local tint = if downed then DOWNED_TINT elseif stone then STONE elseif statusActive(model, "Gilded", serverNow) then GILDED else WHITE
	if downed then
		opacity = math.min(opacity, 0.85)
	end
	return opacity, tint, stone
end

local skinnedState: any = {}
local function drawSkinned(model: Model, spec, root: BasePart, serverNow: number)
	local downed = model:GetAttribute("Downed") == true
	local opacity, tint = statusLook(model, serverNow, downed)
	if tint == WHITE and HeroLook and model:GetAttribute("FormBody") == nil then
		local palette = model:GetAttribute("LookPalette")
		if typeof(palette) == "string" then
			tint = HeroLook.Tint(palette) -- the hero's look (a whole-body tint)
		end
	end
	local st = skinnedState
	st.Feet = if downed then Vector3.new(root.Position.X, Config.Arena.FloorY or feetOf(model, root).Y, root.Position.Z) else feetOf(model, root)
	st.Yaw = yawOf(root.CFrame.LookVector)
	st.Pose = poses[model]
	st.Alive = alive(model)
	st.Downed = downed
	st.Opacity = opacity
	st.Tint = tint
	HeroBody.Draw(model, spec.Kit, st)
end

local function step()
	local serverNow = workspace:GetServerTimeNow()
	for model in tracked do
		if model.Parent == nil then
			tracked[model] = nil
			poses[model] = nil
			restoreAvatar(model)
			dropAvatarCache(model)
			continue
		end
		-- Champion Form (Pantheon Online): the patron's body while FormBody is set, else the character's own
		local form = model:GetAttribute("FormBody")
		local champion = if typeof(form) == "string" and BODIES[form] then form else model:GetAttribute("ChampionId")
		local spec = typeof(champion) == "string" and BODIES[champion] or nil
		-- the class base body (attribute LookBody, Shared/Online/HeroLook) unless in Champion Form; while its meshes
		-- aren't imported the champion body (ChampionId) stays the fallback
		if not (typeof(form) == "string" and BODIES[form]) then
			local base = model:GetAttribute("LookBody")
			if typeof(base) == "string" and HeroBody.Available(base) then
				spec = baseSpec(base)
			end
		end
		if spec and HeroBody.Available(spec.Kit) then
			local root = rootOf(model)
			if root then
				if bodies[model] then
					removeBody(model) -- the reel figure, from before the mesh arrived
				end
				hidden[model] = true
				setAvatarHidden(model, 1)
				drawSkinned(model, spec, root, serverNow)
			else
				HeroBody.Release(model)
			end
			continue
		end
		HeroBody.Release(model)
		if not spec or not ToonEffect.BodyAvailable(spec.Kit) then
			if bodies[model] or hidden[model] then
				restoreAvatar(model)
			end
			continue
		end
		local body = bodies[model]
		if body and body.Champion ~= champion then
			removeBody(model)
			body = nil
		end
		local root = rootOf(model)
		if not root then
			removeBody(model)
			continue
		end
		hidden[model] = true
		setAvatarHidden(model, 1)
		local downed = model:GetAttribute("Downed") == true
		if not alive(model) and not downed then
			-- HeroAnimator's death topple keeps the body a moment where it stood
			local hold = deathHolds[model]
			if body and hold and os.clock() < hold and body.BaseFeet and body.BaseYaw then
				placeBody(body, spec.Scale, body.BaseFeet, body.BaseYaw, poses[model])
				continue
			end
			removeBody(model) -- Godot hides a dead body (a revive brings it back)
			continue
		end
		if body and body.Fx:IsDone() then
			removeBody(model)
			body = nil
		end
		if not body then
			local fx = ToonEffect.Spawn(spec.Id, feetOf(model, root), 0, spec.Scale)
			fx.Looping = true
			fx.FreeOnFinish = false
			fx.SnapGround = false
			fx:SetParent(model) -- inside the character: its Highlight (glows, flashes) covers the body
			body = { Fx = fx, Look = "", Champion = champion, Overrides = {} }
			bodies[model] = body
		end
		local b = body :: Body
		local fx = b.Fx
		if downed then
			-- slumped where it fell: lean forward from the feet and sink, easing in from DownedAt; revive progress
			-- straightens it back up
			local downedAt = model:GetAttribute("DownedAt")
			local fall = if typeof(downedAt) == "number" then math.clamp((serverNow - downedAt) / DOWNED_FALL, 0, 1) else 1
			fall = 1 - (1 - fall) * (1 - fall)
			local progress = model:GetAttribute("ReviveProgress")
			local lift = if typeof(progress) == "number" then math.clamp(progress, 0, 1) * 0.55 else 0
			local amount = fall * (1 - lift)
			local r = CFrame.Angles(0, yawOf(root.CFrame.LookVector), 0) * CFrame.Angles(0, 0, -DOWNED_LEAN * amount)
			local s = spec.Scale
			fx.Position = Vector3.new(root.Position.X, Config.Arena.FloorY or 0, root.Position.Z)
			fx.Basis = { r.XVector * s, r.YVector * s * (1 - (1 - DOWNED_SQUASH) * amount), r.ZVector * s }
			fx.Speed = 0.3
			b.Downed = true
		else
			local feet, yaw = feetOf(model, root), yawOf(root.CFrame.LookVector)
			b.BaseFeet, b.BaseYaw = feet, yaw
			placeBody(b, spec.Scale, feet, yaw, poses[model])
			if b.Downed then
				b.Downed = nil
				fx.Speed = 1
			end
		end
		local opacity, tint, stone = statusLook(model, serverNow, downed)
		local look = string.format("%.2f/%s", opacity, tostring(tint))
		if look ~= b.Look then
			b.Look = look
			fx:SetBodyLook(opacity, if stone then 1 else 0, tint)
		end
		-- HealthBarController fades every part of an invisible character; the body fades itself (above)
		local m = fx:GetModel()
		if m then
			for _, p in m:GetChildren() do
				if p:IsA("BasePart") then
					p.LocalTransparencyModifier = 0
				end
			end
		end
	end
end

-- The body effect a character wears (nil when it has none).
function ToonBody.Get(model: Model): any
	local body = bodies[model]
	if body then
		return body.Fx
	end
	return if HeroBody.Has(model) then HeroBody.Proxy(model) else nil
end

-- The character is drawn by HeroBody (a rigged, clip-playing body) rather than a reel figure.
function ToonBody.IsSkinned(model: Model): boolean
	return HeroBody.Has(model)
end

-- Poses one pivot of a character's body (quaternion {x, y, z, w} in the node's parent space; nil gives the
-- node back to its clip). `name` starting with "*" matches the end of node names.
function ToonBody.SetNodeRotation(model: Model, name: string, q: { number }?)
	local body = bodies[model]
	if body then
		body.Fx:SetNodeRotation(name, q)
	end
end

function ToonBody.Has(model: Model): boolean
	return bodies[model] ~= nil or HeroBody.Has(model)
end

-- HeroAnimator hook: an offset on the body's root (body space: +X forward, +Y up, about the feet), a per-axis
-- scale multiplier and an optional yaw replacing the character's facing (ToonBody's yaw convention, see
-- ToonBody.YawOf). nil offset clears the pose. Ignored while Downed (ToonBody's slump wins).
function ToonBody.SetPose(model: Model, offset: CFrame?, scale: Vector3?, yaw: number?)
	if offset == nil then
		poses[model] = nil
		return
	end
	local pose = poses[model]
	if pose then
		pose.Offset, pose.Scale, pose.Yaw = offset, scale or Vector3.one, yaw
	else
		poses[model] = { Offset = offset, Scale = scale or Vector3.one, Yaw = yaw }
	end
end

-- HeroAnimator hook: keep a dead body (posed by SetPose) for `seconds` instead of hiding it at once.
function ToonBody.HoldDeath(model: Model, seconds: number)
	deathHolds[model] = os.clock() + seconds
end

-- The body yaw for a facing (authored +X turned onto `look`).
function ToonBody.YawOf(look: Vector3): number
	return yawOf(look)
end

-- The body's scale (kit units -> studs) for a champion id, or nil when it has no toon body.
function ToonBody.ScaleOf(championId: string): number?
	local spec = BODIES[championId]
	return spec and spec.Scale
end

function ToonBody.Start()
	local function track(instance: Instance)
		if instance:IsA("Model") then
			tracked[instance] = true
		end
	end
	for _, m in CollectionService:GetTagged("Combatant") do
		track(m)
	end
	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(track)
	-- the local player's own character (tagged too, but make sure)
	local player = Players.LocalPlayer
	if player then
		if player.Character then
			track(player.Character)
		end
		player.CharacterAdded:Connect(track)
	end
	HeroBody.Start()
	RunService:BindToRenderStep("ToonBody", Enum.RenderPriority.Camera.Value + 1, function()
		local ok, err = pcall(step)
		HeroBody.Flush()
		if not ok then
			warn(`[ToonBody] {err}`)
		end
	end)
end

return ToonBody
