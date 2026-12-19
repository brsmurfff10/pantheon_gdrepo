-- Pantheon Online hero look customization (ONLINE.md "Look"): how a hero's body looks. Shared, pure data + helpers
-- (server ProfileService / PatronService / LoadoutService, client LookPicker / ToonBody / BaseBodyLook / PatronFx).
--
-- The body a hero wears is its CLASS's base body (Shared/Online/BaseBodies: Base_<Class>_<Frame>); the champion
-- bodies are the patron / Ultimate form only (and the fallback while the base meshes aren't imported). A base body is
-- split into MeshParts by region (roblox/tools/base_to_roblox.py): MeshPart.Color multiplies the baked toon colours,
-- so each region takes a colour, and the head styles are separate meshes of which one shows. So a look is:
--   Frame       "M" | "F" (BaseBodies.FrameNames: Broad / Slender): which base body of the class
--   Hair        head style id (BaseBodies.Styles(class, frame): hair, helms, hoods, veils; beards come with the style)
--   Skin        skin tone id (SKINS)          HairColor   hair / beard / brow colour id (HAIR_COLORS)
--   Primary     main outfit colour id (CLOTHS)  Secondary   trim / cape / sash colour id (CLOTHS)
--   Palette     a whole-body tint over all of it (subtle, light colours: a multiply never brightens), id from PALETTES
--   Glow        an aura colour (a light and faint motes on the body, PatronFx), id from GLOWS ("None": off)
-- Saved as hero.Look = { Palette, Glow, Frame, Hair, Skin, HairColor, Primary, Secondary } (all ids); replicated on
-- the hero's character as attributes (HeroLook.Apply; PatronService sets them on every world / Online-run body):
-- LookPalette, LookGlow (ids), LookBody (the base body id), LookHair (style id), LookSkin / LookHairColor /
-- LookPrimary / LookSecondary (Color3), so every client draws it (ToonBody, Controllers/BaseBodyLook).
-- Missing fields (older saves) are filled per class: CLASS_DEFAULTS, and the frame of the champion body the hero wore.
--
-- API:
--   HeroLook.Palettes / Glows / Skins / HairColors / Cloths    ordered { { Id, Name, Color } }
--   HeroLook.Default(classId?, championId?) -> look
--   HeroLook.Sanitize(raw, classId?, championId?) -> look       unknown ids -> the class defaults (a fresh table)
--   HeroLook.Tint(paletteId) -> Color3     white for unknown / Natural
--   HeroLook.GlowColor(glowId) -> Color3?  nil for None / unknown
--   HeroLook.Color(listName, id) -> Color3?   listName: "Skins" | "HairColors" | "Cloths"
--   HeroLook.BodyId(look, classId) -> string?  the base body worn (BaseBodies.BodyId)
--   HeroLook.Apply(model, look, classId)       sets the Look* attributes (nil look: clears them)
--   HeroLook.AttributeKeys                     every attribute Apply sets
--   HeroLook.Same(a, b) -> boolean

local BaseBodies = require(script.Parent:WaitForChild("BaseBodies"))

local HeroLook = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local function list(entries: { { any } }): { any }
	local out = {}
	for _, e in entries do
		table.insert(out, table.freeze({ Id = e[1], Name = e[2] or e[1], Color = e[3] }))
	end
	return table.freeze(out)
end

HeroLook.Palettes = table.freeze({
	table.freeze({ Id = "Natural", Name = "Natural", Color = rgb(255, 255, 255) }),
	table.freeze({ Id = "Sunlit", Name = "Sunlit", Color = rgb(255, 236, 198) }),
	table.freeze({ Id = "Ember", Name = "Ember", Color = rgb(255, 204, 182) }),
	table.freeze({ Id = "Verdant", Name = "Verdant", Color = rgb(214, 255, 214) }),
	table.freeze({ Id = "Tidal", Name = "Tidal", Color = rgb(198, 228, 255) }),
	table.freeze({ Id = "Dusk", Name = "Dusk", Color = rgb(226, 206, 255) }),
	table.freeze({ Id = "Ash", Name = "Ash", Color = rgb(214, 214, 222) }),
	table.freeze({ Id = "Night", Name = "Night", Color = rgb(168, 164, 196) }),
})

HeroLook.Glows = table.freeze({
	table.freeze({ Id = "None", Name = "None", Color = rgb(60, 56, 70) }),
	table.freeze({ Id = "Sun", Name = "Sun", Color = rgb(255, 200, 90) }),
	table.freeze({ Id = "Moon", Name = "Moon", Color = rgb(170, 200, 255) }),
	table.freeze({ Id = "Ember", Name = "Ember", Color = rgb(255, 112, 60) }),
	table.freeze({ Id = "Verdant", Name = "Verdant", Color = rgb(110, 255, 150) }),
	table.freeze({ Id = "Void", Name = "Void", Color = rgb(170, 90, 255) }),
	table.freeze({ Id = "Frost", Name = "Frost", Color = rgb(150, 240, 255) }),
})

-- (the base bodies' regions are baked light grey: these are the colours as seen in full light)
HeroLook.Skins = list({
	{ "Porcelain", nil, rgb(250, 222, 200) }, { "Fair", nil, rgb(240, 200, 166) }, { "Light", nil, rgb(224, 171, 133) },
	{ "Warm", nil, rgb(219, 158, 117) }, { "Tan", nil, rgb(189, 128, 84) }, { "Olive", nil, rgb(176, 130, 88) },
	{ "Bronze", nil, rgb(160, 107, 71) }, { "Brown", nil, rgb(148, 92, 64) }, { "Deep", nil, rgb(104, 70, 48) },
	{ "Ebony", nil, rgb(69, 54, 38) }, { "Ashen", nil, rgb(190, 196, 210) }, { "Sea-born", nil, rgb(150, 196, 190) },
})

HeroLook.HairColors = list({
	{ "Black", nil, rgb(31, 26, 23) }, { "DarkBrown", "Dark brown", rgb(56, 36, 23) }, { "Brown", nil, rgb(92, 59, 36) },
	{ "Auburn", nil, rgb(115, 61, 33) }, { "Copper", nil, rgb(168, 74, 41) }, { "Ginger", nil, rgb(214, 112, 41) },
	{ "Blond", nil, rgb(217, 179, 102) }, { "AshBlond", "Ash blond", rgb(200, 190, 160) }, { "Silver", nil, rgb(214, 218, 230) },
	{ "White", nil, rgb(237, 237, 232) }, { "Violet", nil, rgb(117, 66, 163) }, { "Sea", nil, rgb(46, 128, 133) },
})

HeroLook.Cloths = list({
	{ "Crimson", nil, rgb(158, 36, 31) }, { "Wine", nil, rgb(110, 28, 46) }, { "Ember", nil, rgb(224, 102, 36) },
	{ "Ochre", nil, rgb(219, 168, 66) }, { "Olive", nil, rgb(110, 120, 56) }, { "Forest", nil, rgb(56, 112, 76) },
	{ "Teal", nil, rgb(46, 133, 138) }, { "Sky", nil, rgb(77, 168, 219) }, { "Royal", nil, rgb(51, 71, 158) },
	{ "Night", nil, rgb(43, 41, 64) }, { "Violet", nil, rgb(112, 69, 158) }, { "Rose", nil, rgb(219, 110, 140) },
	{ "Ivory", nil, rgb(240, 235, 219) }, { "Linen", nil, rgb(230, 214, 178) }, { "Ash", nil, rgb(150, 152, 160) },
	{ "Charcoal", nil, rgb(52, 52, 58) }, { "Umber", nil, rgb(87, 64, 51) },
})

-- per class: the look a new hero of the class starts with (hero_bases.py DEFAULTS: the review renders use these)
local CLASS_DEFAULTS = table.freeze({
	Guardian = { Skin = "Warm", HairColor = "Brown", Primary = "Crimson", Secondary = "Linen" },
	Slayer = { Skin = "Tan", HairColor = "Black", Primary = "Umber", Secondary = "Ember" },
	Shadow = { Skin = "Light", HairColor = "Black", Primary = "Night", Secondary = "Violet" },
	Arcanist = { Skin = "Light", HairColor = "Blond", Primary = "Royal", Secondary = "Ochre" },
	Oracle = { Skin = "Brown", HairColor = "Black", Primary = "Ivory", Secondary = "Teal" },
})
local FALLBACK = { Skin = "Warm", HairColor = "Brown", Primary = "Crimson", Secondary = "Linen" }

local byList: { [string]: { [string]: any } } = {}
for _, name in { "Palettes", "Glows", "Skins", "HairColors", "Cloths" } do
	local map = {}
	for _, e in (HeroLook :: any)[name] do
		map[e.Id] = e
	end
	byList[name] = map
end

local FIELDS = { Skin = "Skins", HairColor = "HairColors", Primary = "Cloths", Secondary = "Cloths" }

HeroLook.AttributeKeys = table.freeze({
	"LookPalette", "LookGlow", "LookBody", "LookHair", "LookSkin", "LookHairColor", "LookPrimary", "LookSecondary",
})

export type Look = {
	Palette: string, Glow: string, Frame: string, Hair: string?, Skin: string, HairColor: string, Primary: string,
	Secondary: string,
}

-- (Classes isn't required here: a class is valid when BaseBodies knows it)
local function classValid(classId: any): boolean
	return BaseBodies.BodyId(classId, "M") ~= nil
end

function HeroLook.Default(classId: any?, championId: any?): Look
	local d = (type(classId) == "string" and CLASS_DEFAULTS[classId]) or FALLBACK
	local frame = BaseBodies.FrameOfChampion(championId)
	local first = BaseBodies.Styles(classId, frame)[1]
	return {
		Palette = "Natural",
		Glow = "None",
		Frame = frame,
		Hair = if first then first.Id else nil,
		Skin = d.Skin,
		HairColor = d.HairColor,
		Primary = d.Primary,
		Secondary = d.Secondary,
	}
end

function HeroLook.Sanitize(raw: any, classId: any?, championId: any?): Look
	local look = HeroLook.Default(classId, championId)
	if type(raw) ~= "table" then
		return look
	end
	if type(raw.Palette) == "string" and byList.Palettes[raw.Palette] then
		look.Palette = raw.Palette
	end
	if type(raw.Glow) == "string" and byList.Glows[raw.Glow] then
		look.Glow = raw.Glow
	end
	if raw.Frame == "M" or raw.Frame == "F" then
		if raw.Frame ~= look.Frame then
			look.Frame = raw.Frame
			local first = BaseBodies.Styles(classId, look.Frame)[1]
			look.Hair = if first then first.Id else nil
		end
	end
	if type(raw.Hair) == "string" then
		if classValid(classId) then
			if BaseBodies.HasStyle(classId, look.Frame, raw.Hair) then
				look.Hair = raw.Hair
			end
		elseif BaseBodies.AnyStyle(raw.Hair) then
			look.Hair = raw.Hair
		end
	end
	for field, listName in FIELDS do
		local v = raw[field]
		if type(v) == "string" and byList[listName][v] then
			(look :: any)[field] = v
		end
	end
	return look
end

function HeroLook.Tint(paletteId: any): Color3
	local p = type(paletteId) == "string" and byList.Palettes[paletteId]
	return if p then p.Color else Color3.new(1, 1, 1)
end

function HeroLook.GlowColor(glowId: any): Color3?
	if glowId == "None" then
		return nil
	end
	local g = type(glowId) == "string" and byList.Glows[glowId]
	return if g then g.Color else nil
end

function HeroLook.Color(listName: string, id: any): Color3?
	local map = byList[listName]
	local e = map and type(id) == "string" and map[id]
	return if e then e.Color else nil
end

function HeroLook.BodyId(look: any, classId: any): string?
	return BaseBodies.BodyId(classId, type(look) == "table" and look.Frame or "M")
end

function HeroLook.Apply(model: Instance, look: any, classId: any)
	if look == nil then
		for _, key in HeroLook.AttributeKeys do
			model:SetAttribute(key, nil)
		end
		return
	end
	local l = HeroLook.Sanitize(look, classId)
	model:SetAttribute("LookPalette", l.Palette)
	model:SetAttribute("LookGlow", l.Glow)
	model:SetAttribute("LookBody", HeroLook.BodyId(l, classId))
	model:SetAttribute("LookHair", l.Hair)
	model:SetAttribute("LookSkin", HeroLook.Color("Skins", l.Skin))
	model:SetAttribute("LookHairColor", HeroLook.Color("HairColors", l.HairColor))
	model:SetAttribute("LookPrimary", HeroLook.Color("Cloths", l.Primary))
	model:SetAttribute("LookSecondary", HeroLook.Color("Cloths", l.Secondary))
end

function HeroLook.Same(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for _, k in { "Palette", "Glow", "Frame", "Hair", "Skin", "HairColor", "Primary", "Secondary" } do
		if a[k] ~= b[k] then
			return false
		end
	end
	return true
end

return table.freeze(HeroLook)
