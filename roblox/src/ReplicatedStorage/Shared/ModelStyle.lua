-- One material and colour policy for the part-built models (visual polish step 6: "every character and model reads
-- as one art style from the game camera"). Mounts (MountController), pets (PetController) and the part-built
-- townsfolk run every part through ModelStyle.Tone, so a white horse, a neon mane or a glass shell can't blow out
-- under a zone's bloom or read as a different game from the skinned toon bodies (heroes, NPCs, mobs).
--
--   ModelStyle.Tone(color, material, transparency, size) -> color, material, transparency, reflectance
--
-- The rules:
--   * Lit, opaque colours: value at most MAX_VALUE and saturation at most MAX_SAT. Pure white (Pegasus, Frost
--     Elk, owl bellies) is what bloomed into white blobs (audit shot 44); the toon bodies' brightest albedo is
--     about this value too.
--   * Neon: small accents (eyes, runes, tips, under NEON_BIG studs) stay as authored. Larger neon (manes, suns,
--     tails of fire, saddle trims) is darkened by NEON_DIM and kept at least NEON_SEE through, so it glows as an
--     accent instead of a solid sprite.
--   * Opaque Glass renders as a pale, view-dependent sheet from the iso camera (the Scarab's lapis shell read as
--     ice): it becomes SmoothPlastic with a little reflectance. See-through glass (ghost horses) stays Glass.
--   * Everything else (SmoothPlastic, Metal, Ice, Fabric, Wood...) is kept.

local ModelStyle = {}

ModelStyle.MAX_VALUE = 0.82 -- about 209/255: brighter lit white blooms under the day zones
ModelStyle.MAX_SAT = 0.85
ModelStyle.NEON_BIG = 0.9 -- studs, the part's largest side
ModelStyle.NEON_DIM = 0.22
ModelStyle.NEON_SEE = 0.22

local BLACK = Color3.new(0, 0, 0)

function ModelStyle.Tone(color: Color3, material: Enum.Material?, transparency: number?, size: Vector3?): (Color3, Enum.Material, number, number)
	local mat = material or Enum.Material.SmoothPlastic
	local t = transparency or 0
	local reflect = 0
	local big = if size then math.max(size.X, size.Y, size.Z) else 0
	if mat == Enum.Material.Neon then
		if big >= ModelStyle.NEON_BIG then
			color = color:Lerp(BLACK, ModelStyle.NEON_DIM)
			t = math.max(t, ModelStyle.NEON_SEE)
		end
		return color, mat, t, reflect
	end
	if mat == Enum.Material.Glass and t < 0.05 then
		mat = Enum.Material.SmoothPlastic
		reflect = 0.12
	end
	local h, s, v = color:ToHSV()
	if v > ModelStyle.MAX_VALUE or s > ModelStyle.MAX_SAT then
		color = Color3.fromHSV(h, math.min(s, ModelStyle.MAX_SAT), math.min(v, ModelStyle.MAX_VALUE))
	end
	return color, mat, t, reflect
end

return ModelStyle
