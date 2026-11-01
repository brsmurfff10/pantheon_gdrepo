-- Effect mesh templates. The proper source is ReplicatedStorage.VfxMeshes: MeshParts imported from
-- ArenaVFX/VfxMeshes.glb (File > Import 3D), named "<Prefix><Name>" (e.g. VexFx_Star). If a mesh is
-- missing there it is built at runtime from its vertex data with an EditableMesh, which works in
-- Studio until the device's editable-mesh memory budget runs out, and is restricted in published
-- games; a warning names every mesh that had to be built or could not be.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AssetService = game:GetService("AssetService")

local MeshLibrary = {}

local function prepare(part: MeshPart): MeshPart
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.DoubleSided = true
	part.Material = Enum.Material.Neon
	return part
end

local function buildMesh(data): MeshPart?
	local mesh = AssetService:CreateEditableMesh()
	if not mesh then
		error("editable-mesh memory budget exhausted")
	end
	local ids = table.create(#data.V // 3)
	for i = 1, #data.V, 3 do
		ids[#ids + 1] = mesh:AddVertex(Vector3.new(data.V[i], data.V[i + 1], data.V[i + 2]))
	end
	for i = 1, #data.T, 3 do
		mesh:AddTriangle(ids[data.T[i]], ids[data.T[i + 1]], ids[data.T[i + 2]])
	end
	return AssetService:CreateMeshPartAsync(Content.fromObject(mesh))
end

-- Returns the built part, or nil and why it could not be built. The EditableMesh API throws when
-- the place has not enabled it (Experience Settings > Security); the reason is reported by Load.
local function build(data): (MeshPart?, string?)
	local ok, result = pcall(buildMesh, data)
	if not ok then
		return nil, tostring(result)
	end
	return result, nil
end

-- Returns a template MeshPart for every entry of `meshes` (name -> { V, T }), keyed by name, and
-- whether all of them are available.
function MeshLibrary.Load(prefix: string, meshes: { [string]: any }): ({ [string]: MeshPart }, boolean)
	local imported = ReplicatedStorage:FindFirstChild("VfxMeshes")
	local templates = {}
	local built, missing = {}, {}
	local reason: string? = nil
	for name, data in meshes do
		local found = imported and imported:FindFirstChild(prefix .. name, true)
		if found and found:IsA("MeshPart") then
			templates[name] = prepare(found:Clone())
		else
			local part, failure = build(data)
			reason = reason or failure
			if part then
				templates[name] = prepare(part)
				table.insert(built, prefix .. name)
			else
				table.insert(missing, prefix .. name)
			end
		end
		if templates[name] then
			templates[name].Name = prefix .. name
		end
	end
	if #built > 0 then
		warn(`[MeshLibrary] Built at runtime (import ArenaVFX/VfxMeshes.glb into ReplicatedStorage.VfxMeshes): {table.concat(built, ", ")}`)
	end
	if #missing > 0 then
		warn(`[MeshLibrary] Unavailable ({reason}); import ArenaVFX/VfxMeshes.glb into ReplicatedStorage.VfxMeshes: {table.concat(missing, ", ")}`)
	end
	return templates, #missing == 0
end

return MeshLibrary
