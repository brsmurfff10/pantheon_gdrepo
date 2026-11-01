-- Mesh data for Maren's effects, exported from ArenaVFX/Maren/maren_kit.blend by export_for_roblox.py
-- (Roblox axes; -Z is forward). V and T are centred on the mesh's bounding box; O is where that
-- centre sits in the model. <Name>Ink meshes are inside-out outline hulls for the toon pieces;
-- <Name>B0..B3 are a banded mesh cut into its colour bands (deep to foam; the basin's eye to rim).
-- Stored in child modules Part1..PartN (Studio limits a script's source to 200k characters).
-- Built into MeshParts by MeshLibrary for MarenFx (which also borrows LioraFx's Cloud, Impact, Ring, Orb and Plus).

local meshes = {}
for _, part in { script.Part1, script.Part2, script.Part3, script.Part4, script.Part5 } do
	for name, data in require(part) do
		meshes[name] = data
	end
end
return meshes
