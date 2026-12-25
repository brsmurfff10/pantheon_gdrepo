--[[
Myth MMO Flora pack: post-import step (environment overhaul, 2026-12-25). Paste into the Studio command bar (Edit mode)
after Import 3D of vfx/Roblox/ImportFlora/Flora.glb (made by roblox/tools/flora_to_roblox.py; Import 3D with vertex
colours ON and double-sided OFF, like the dungeon kits), then save the place yourself.

Import 3D puts the pack in Workspace as a Model holding one MeshPart per asset, named by its id (TreeOak, PalmDate,
RockBoulderSand, GrassMeadow, ... the 54 ids in Shared/Online/FloraKit). This moves each into
  ReplicatedStorage.VfxMeshes.Flora.<Id>
anchored, non-colliding, not queryable, box collision fidelity (collision comes from FloraScatter's trunk boxes), and
removes the imported Model. An older template of the same name is replaced. FloraScatter (server) and Environment's
ground cover (client) pick them up on the next play.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local kit = require(ReplicatedStorage.Shared.Online.FloraKit)

local vfx = ReplicatedStorage:FindFirstChild("VfxMeshes") or Instance.new("Folder")
vfx.Name = "VfxMeshes"
vfx.Parent = ReplicatedStorage
local folder = vfx:FindFirstChild("Flora") or Instance.new("Folder")
folder.Name = "Flora"
folder.Parent = vfx

local moved, packs = {}, {}
for _, d in workspace:GetDescendants() do
	if d:IsA("MeshPart") and kit[d.Name] and not moved[d.Name] then
		local pack = d:FindFirstAncestorWhichIsA("Model")
		while pack and pack.Parent ~= workspace do
			pack = pack:FindFirstAncestorWhichIsA("Model")
		end
		if pack then
			packs[pack] = true
		end
		local old = folder:FindFirstChild(d.Name)
		if old then
			old:Destroy()
		end
		d.Anchored = true
		d.CanCollide = false
		d.CanQuery = false
		d.CanTouch = false
		d.CastShadow = true
		d.Massless = true
		d.Color = Color3.new(1, 1, 1) -- the vertex colours carry the look
		pcall(function()
			d.CollisionFidelity = Enum.CollisionFidelity.Box
		end)
		for _, c in d:GetChildren() do
			if not c:IsA("SurfaceAppearance") then
				c:Destroy()
			end
		end
		d.Parent = folder
		moved[d.Name] = true
	end
end

local missing = {}
for id in kit do
	if not moved[id] and not folder:FindFirstChild(id) then
		table.insert(missing, id)
	end
end
for pack in packs do
	pack:Destroy()
end
local n = 0
for _ in moved do
	n += 1
end
print(`[Flora] moved {n} meshes into ReplicatedStorage.VfxMeshes.Flora` .. (if #missing > 0 then `; missing: {table.concat(missing, ", ")}` else "; all 54 present") .. ". Save the place.")
