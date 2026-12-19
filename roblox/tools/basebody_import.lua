--[[
Pantheon Online class base bodies: post-import step (ONLINE.md "Look", "Import recipe").
Paste into the Studio command bar (Edit mode) after Import 3D of vfx/Roblox/BaseBodies<N>.glb
(built by roblox/tools/base_to_roblox.py). Then save the place yourself.

Import 3D puts each pack in Workspace as a Model { MeshParts..., RootPart (all bones), AnimationController,
InitialPoses }. Every base body is several MeshParts sharing one skeleton:
  <Id>                     fixed colours + ink hull (the main mesh; HeroBody finds it by the body id)
  <Id>.Skin / .Primary / .Secondary / .Hair          region meshes tinted by MeshPart.Color (BaseBodyLook)
  <Id>.<Region|Fixed>.<Style>                        head-style meshes, one style shown at a time
and bones named <Id>_<bone>. This script makes ReplicatedStorage.VfxMeshes.Heroes.<Id> = Model { those MeshParts,
RootPart clone keeping only the <Id>_ bones }, PrimaryPart = RootPart, everything anchored, non-colliding,
CastShadow off, and binds the skins (Controllers/SkinJoint's rule: a skinned mesh deforms only when the bones sit in
a part of the same model). It replaces an older template of the same id and removes the imported pack models.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local vfx = ReplicatedStorage:FindFirstChild("VfxMeshes") or Instance.new("Folder")
vfx.Name = "VfxMeshes"
vfx.Parent = ReplicatedStorage
local heroes = vfx:FindFirstChild("Heroes") or Instance.new("Folder")
heroes.Name = "Heroes"
heroes.Parent = vfx

local packs = {}
for _, m in workspace:GetChildren() do
	if m:IsA("Model") and string.match(m.Name, "^BaseBodies%d*$") then
		table.insert(packs, m)
	end
end
assert(#packs > 0, "no imported BaseBodies<N> model in Workspace (Import 3D the glb first)")

local made = {}
for _, pack in packs do
	local root = pack:FindFirstChild("RootPart", true)
	assert(root and root:IsA("BasePart"), pack.Name .. ": no RootPart")
	local groups = {}
	for _, d in pack:GetDescendants() do
		if d:IsA("MeshPart") then
			local id = string.match(d.Name, "^(Base_%a+_[MF])")
			if id then
				groups[id] = groups[id] or {}
				table.insert(groups[id], d)
			end
		end
	end
	for id, parts in groups do
		local old = heroes:FindFirstChild(id)
		if old then
			old:Destroy()
		end
		local model = Instance.new("Model")
		model.Name = id
		local rp = root:Clone()
		rp.Name = "RootPart"
		for _, d in rp:GetDescendants() do
			if d:IsA("Bone") and d.Parent and string.sub(d.Name, 1, #id + 1) ~= id .. "_" then
				d:Destroy() -- another body's skeleton (each body's bones are their own tree)
			end
		end
		rp.Anchored = true
		rp.CanCollide = false
		rp.CanQuery = false
		rp.CanTouch = false
		rp.Transparency = 1
		rp.Parent = model
		for _, p in parts do
			local c = p:Clone()
			c.Anchored = true
			c.CanCollide = false
			c.CanQuery = false
			c.CanTouch = false
			c.CastShadow = false
			c.Parent = model
		end
		model.PrimaryPart = rp
		model.Parent = heroes
		local ok, SkinJoint = pcall(function()
			return require(game:GetService("StarterPlayer").StarterPlayerScripts.Controllers.SkinJoint)
		end)
		if ok and SkinJoint and SkinJoint.Bind then
			pcall(SkinJoint.Bind, model)
		end
		local bones = 0
		for _, d in rp:GetDescendants() do
			if d:IsA("Bone") then
				bones += 1
			end
		end
		table.insert(made, string.format("%s: %d meshes, %d bones", id, #parts, bones))
	end
	pack:Destroy()
end
table.sort(made)
print("[basebody_import] " .. #made .. " base bodies -> ReplicatedStorage.VfxMeshes.Heroes\n  " .. table.concat(made, "\n  "))
