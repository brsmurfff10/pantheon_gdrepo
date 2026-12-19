--[[
Pantheon Online companions, critters and mounts: post-import step (ONLINE.md "Sculpted companions and critters", the
skinned-pack "Import recipe"). Paste into the Studio command bar (Edit mode) after Import 3D of
vfx/Roblox/PetBodies.glb, vfx/Roblox/CritterBodies.glb (roblox/tools/creature_to_roblox.py) and/or
vfx/Roblox/MountBodies.glb (roblox/tools/mount_to_roblox.py), then save the place yourself.

Import 3D puts each pack in Workspace as a Model { MeshParts..., RootPart (all bones), AnimationController,
InitialPoses }. Every creature is one skinned MeshPart named <Name> with bones named <Name>_<bone>. This makes
  ReplicatedStorage.VfxMeshes.Pets.<Name>      (from PetBodies:     DawnScarab, KitsuneKit, AthenaOwl, FrostSprite,
                                                                    EmberWisp, ShadowCat, MiniGolem, GryphonChick)
  ReplicatedStorage.VfxMeshes.Critters.<Name>  (from CritterBodies: Goat, SnowHare, Scarab, Monarch, Swallowtail,
                                                                    Morpho, Moth)
  ReplicatedStorage.VfxMeshes.Mounts.<Name>    (from MountBodies:   SandSkiff, DesertCamel, ... the 14 mounts;
                                                                    Controllers/Online/MountBody picks them up)
each = Model { <Name> MeshPart, RootPart clone keeping only the <Name>_ bones }, PrimaryPart = RootPart, everything
anchored and non-colliding, and binds the skin (Controllers/SkinJoint). It replaces an older template of the same name
and removes the imported pack models. Controllers/Online/CreatureBody picks them up on the next play.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TARGET = { PetBodies = "Pets", CritterBodies = "Critters", MountBodies = "Mounts" }

local vfx = ReplicatedStorage:FindFirstChild("VfxMeshes") or Instance.new("Folder")
vfx.Name = "VfxMeshes"
vfx.Parent = ReplicatedStorage

local ok, SkinJoint = pcall(function()
	return require(game:GetService("StarterPlayer").StarterPlayerScripts.Controllers.SkinJoint)
end)

local made = {}
local seen = 0
for _, pack in workspace:GetChildren() do
	local folderName = pack:IsA("Model") and TARGET[pack.Name]
	if not folderName then
		continue
	end
	seen += 1
	local folder = vfx:FindFirstChild(folderName) or Instance.new("Folder")
	folder.Name = folderName
	folder.Parent = vfx
	local root = pack:FindFirstChild("RootPart", true)
	assert(root and root:IsA("BasePart"), pack.Name .. ": no RootPart")
	for _, mesh in pack:GetDescendants() do
		if not mesh:IsA("MeshPart") then
			continue
		end
		local name = mesh.Name
		local prefix = name .. "_"
		local old = folder:FindFirstChild(name)
		if old then
			old:Destroy()
		end
		local model = Instance.new("Model")
		model.Name = name
		local rp = root:Clone()
		rp.Name = "RootPart"
		for _, d in rp:GetDescendants() do
			if d:IsA("Bone") and d.Parent and string.sub(d.Name, 1, #prefix) ~= prefix then
				d:Destroy() -- another creature's skeleton (each body's bones are their own tree)
			end
		end
		rp.Anchored = true
		rp.CanCollide = false
		rp.CanQuery = false
		rp.CanTouch = false
		rp.Transparency = 1
		rp.Parent = model
		local c = mesh:Clone()
		for _, j in c:GetChildren() do
			if j:IsA("JointInstance") then
				j:Destroy() -- SkinJoint.Bind makes a fresh one to this model's RootPart
			end
		end
		c.Anchored = true
		c.CanCollide = false
		c.CanQuery = false
		c.CanTouch = false
		c.CastShadow = folderName ~= "Critters"
		c.Parent = model
		model.PrimaryPart = rp
		model.Parent = folder
		if ok and SkinJoint and SkinJoint.Bind then
			pcall(SkinJoint.Bind, model)
		end
		local bones = 0
		for _, d in rp:GetDescendants() do
			if d:IsA("Bone") then
				bones += 1
			end
		end
		table.insert(made, string.format("%s.%s: %d bones", folderName, name, bones))
	end
	pack:Destroy()
end
assert(seen > 0, "no imported PetBodies / CritterBodies / MountBodies model in Workspace (Import 3D the glb first)")
table.sort(made)
print("[creature_import] " .. #made .. " bodies -> ReplicatedStorage.VfxMeshes\n  " .. table.concat(made, "\n  "))
