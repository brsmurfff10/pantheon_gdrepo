--!strict
-- A skinned MeshPart deforms with the Bones of the part it is jointed to. Import 3D joins each MeshPart of a pack to
-- the pack's RootPart with a Motor6D; a body template split out of a pack keeps that joint pointing at the old
-- (destroyed) RootPart, or at nothing, and the mesh then ignores every bone and stays in its bind pose. Bind() points
-- every skinned mesh's joint at the part in the same body that holds the bones (all parts are anchored and moved by
-- CFrame, so the joint only carries the skin binding, never physics).

local SkinJoint = {}

local function boneHolder(visual: Instance): BasePart?
	for _, d in visual:GetDescendants() do
		if d:IsA("Bone") then
			local p = d:FindFirstAncestorWhichIsA("BasePart")
			if p and not (p:IsA("MeshPart") and (p :: MeshPart).HasSkinnedMesh) then
				return p
			end
		end
	end
	return nil
end

function SkinJoint.Bind(visual: Instance)
	local holder = boneHolder(visual)
	if not holder then
		return
	end
	local function bindMesh(mesh: MeshPart)
		local joint: JointInstance? = nil
		for _, c in mesh:GetChildren() do
			if c:IsA("JointInstance") then
				joint = c :: JointInstance
				break
			end
		end
		if not joint then
			local m = Instance.new("Motor6D")
			m.Name = mesh.Name .. "Motor6D"
			m.Parent = mesh
			joint = m
		end
		local j = joint :: JointInstance
		if j.Part0 == holder and j.Part1 == mesh then
			return
		end
		j.Part1 = mesh
		j.C1 = CFrame.identity
		j.C0 = holder.CFrame:ToObjectSpace(mesh.CFrame)
		j.Part0 = holder
	end
	if visual:IsA("MeshPart") and visual.HasSkinnedMesh then
		bindMesh(visual)
	end
	for _, d in visual:GetDescendants() do
		if d:IsA("MeshPart") and d.HasSkinnedMesh then
			bindMesh(d)
		elseif d:IsA("JointInstance") then
			local j = d :: JointInstance
			if (j.Part0 and not j.Part0:IsDescendantOf(visual)) or (j.Part1 and not j.Part1:IsDescendantOf(visual)) then
				j.Part0 = nil
			end
		end
	end
end

return SkinJoint
