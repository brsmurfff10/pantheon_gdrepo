-- Pantheon Online class base bodies (ONLINE.md "Look"): the body a hero WEARS is its class's own base body, in the
-- frame and head style chosen at creation (Shared/Online/HeroLook). The 16 champion bodies are the patron / Ultimate
-- form only (PatronService FormBody), and the fallback while the base meshes aren't imported.
-- Shared, pure data + helpers (HeroLook, PatronService, ToonBody, LookPicker, AbilitiesUi).
--
-- Meshes and kits: roblox/tools/base_to_roblox.py + vfx/heroes/scripts/hero_bases.py build Base_<Class>_<M|F>
-- (vfx/Roblox/BaseBodies<N>.glb -> ReplicatedStorage.VfxMeshes.Heroes.<BodyId>, StarterPlayerScripts/HeroKits/<BodyId>).
-- Keep STYLES in step with hero_bases.py's b_<class> (the style names are the mesh names' last part).
--
-- API:
--   BaseBodies.Frames                          { "M", "F" }  (FrameNames: "Broad" / "Slender" shown to players)
--   BaseBodies.BodyId(classId, frame) -> string?           "Base_Shadow_F"
--   BaseBodies.Parse(bodyId) -> (classId?, frame?)
--   BaseBodies.IsBase(id) -> boolean
--   BaseBodies.Styles(classId, frame) -> { { Id, Name } }   head styles (hair, helms, hoods, veils), the first = default
--   BaseBodies.HasStyle(classId, frame, styleId) -> boolean
--   BaseBodies.AnyStyle(styleId) -> boolean                  a style of some class (Sanitize without a class)
--   BaseBodies.FrameOfChampion(championId) -> "M" | "F"       migration: an old hero keeps the frame of its champion body

local BaseBodies = {}

BaseBodies.Frames = table.freeze({ "M", "F" })
BaseBodies.FrameNames = table.freeze({ M = "Broad", F = "Slender" })

local function styles(list: { { string } }): { any }
	local out = {}
	for _, s in list do
		table.insert(out, table.freeze({ Id = s[1], Name = s[2] }))
	end
	return table.freeze(out)
end

local STYLES: { [string]: { [string]: { any } } } = {
	Guardian = {
		M = styles({ { "Helm", "Crested helm" }, { "Crop", "Cropped, short beard" }, { "Swept", "Swept, full beard" }, { "Shaved", "Shaved, full beard" } }),
		F = styles({ { "Helm", "Crested helm" }, { "Braid", "Braid" }, { "Ponytail", "Ponytail" }, { "Crop", "Cropped" } }),
	},
	Slayer = {
		M = styles({ { "Undercut", "Undercut" }, { "Topknot", "Topknot" }, { "Shaggy", "Shaggy, full beard" }, { "Warband", "Warband" } }),
		F = styles({ { "Ponytail", "High ponytail" }, { "Undercut", "Undercut" }, { "Braids", "Braids" }, { "Warband", "Warband" } }),
	},
	Shadow = {
		M = styles({ { "Hood", "Hood and mask" }, { "Mask", "Mask" }, { "Swept", "Swept" }, { "Topknot", "Topknot" } }),
		F = styles({ { "Hood", "Hood and mask" }, { "Mask", "Mask, ponytail" }, { "Braid", "Braid" }, { "Crop", "Cropped" } }),
	},
	Arcanist = {
		M = styles({ { "Hood", "Deep cowl" }, { "Long", "Long, full beard" }, { "Circlet", "Circlet" }, { "Topknot", "Topknot" } }),
		F = styles({ { "Hood", "Swept-back hood" }, { "Long", "Long, circlet" }, { "Bun", "Bun" }, { "Braids", "Braids" } }),
	},
	Oracle = {
		M = styles({ { "Veil", "Veil" }, { "Laurel", "Laurel, full beard" }, { "Long", "Long, short beard" }, { "Shaved", "Shaved, circlet" } }),
		F = styles({ { "Veil", "Veil" }, { "Laurel", "Laurel" }, { "Bun", "Bun, circlet" }, { "Braids", "Braids" } }),
	},
}

local anyStyle: { [string]: boolean } = {}
for _, frames in STYLES do
	for _, list in frames do
		for _, s in list do
			anyStyle[s.Id] = true
		end
	end
end

-- champion bodies drawn with a feminine frame (an old hero wearing one starts in the slender base frame)
local FEMININE = table.freeze({
	Nyx = true, Liora = true, Thessa = true, Maren = true, Ostra = true, Ariadne = true, Skadi = true, Lyra = true,
	Tamamo = true,
})

function BaseBodies.BodyId(classId: any, frame: any): string?
	if type(classId) ~= "string" or STYLES[classId] == nil then
		return nil
	end
	return `Base_{classId}_{if frame == "F" then "F" else "M"}`
end

function BaseBodies.Parse(bodyId: any): (string?, string?)
	if type(bodyId) ~= "string" then
		return nil, nil
	end
	local classId, frame = string.match(bodyId, "^Base_(%a+)_([MF])$")
	if classId and STYLES[classId] then
		return classId, frame
	end
	return nil, nil
end

function BaseBodies.IsBase(id: any): boolean
	return (BaseBodies.Parse(id)) ~= nil
end

function BaseBodies.Styles(classId: any, frame: any): { any }
	local frames = type(classId) == "string" and STYLES[classId]
	if not frames then
		return {}
	end
	return frames[if frame == "F" then "F" else "M"]
end

function BaseBodies.HasStyle(classId: any, frame: any, styleId: any): boolean
	for _, s in BaseBodies.Styles(classId, frame) do
		if s.Id == styleId then
			return true
		end
	end
	return false
end

function BaseBodies.AnyStyle(styleId: any): boolean
	return type(styleId) == "string" and anyStyle[styleId] == true
end

function BaseBodies.FrameOfChampion(championId: any): string
	return if type(championId) == "string" and FEMININE[championId] then "F" else "M"
end

return table.freeze(BaseBodies)
