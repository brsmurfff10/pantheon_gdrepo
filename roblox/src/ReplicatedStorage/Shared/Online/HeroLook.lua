-- Pantheon Online hero look customization (ONLINE.md "Look"): what a hero can change about its body beyond which
-- champion body it wears (hero.ChampionId, the Appearance). Shared, pure data + helpers (server ProfileService /
-- PatronService, client LookPicker / ToonBody / PatronFx).
--
-- What the skinned bodies support (Controllers/HeroBody): every body is one or a few vertex-coloured MeshParts whose
-- Color multiplies the baked toon colours (ToonBody already tints them for stone / gilded / downed). So a look is:
--   Palette   a whole-body tint (subtle, light colours: a multiply never brightens), id from PALETTES
--   Glow      an aura colour (a light and faint motes on the body, PatronFx), id from GLOWS ("None": off)
-- Saved as hero.Look = { Palette = id, Glow = id }; replicated on the hero's character as attributes LookPalette and
-- LookGlow (PatronService sets them on every world / Online-run body) so every client draws it.
--
-- API:
--   HeroLook.Palettes / HeroLook.Glows     ordered { { Id, Name, Color } }
--   HeroLook.Default() -> look             { Palette = "Natural", Glow = "None" }
--   HeroLook.Sanitize(raw) -> look         unknown ids -> defaults (always a fresh table)
--   HeroLook.Tint(paletteId) -> Color3     white for unknown / Natural
--   HeroLook.GlowColor(glowId) -> Color3?  nil for None / unknown
--   HeroLook.Same(a, b) -> boolean

local HeroLook = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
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

local paletteById: { [string]: any } = {}
for _, p in HeroLook.Palettes do
	paletteById[p.Id] = p
end
local glowById: { [string]: any } = {}
for _, g in HeroLook.Glows do
	glowById[g.Id] = g
end

function HeroLook.Default(): { Palette: string, Glow: string }
	return { Palette = "Natural", Glow = "None" }
end

function HeroLook.Sanitize(raw: any): { Palette: string, Glow: string }
	local look = HeroLook.Default()
	if type(raw) == "table" then
		if type(raw.Palette) == "string" and paletteById[raw.Palette] then
			look.Palette = raw.Palette
		end
		if type(raw.Glow) == "string" and glowById[raw.Glow] then
			look.Glow = raw.Glow
		end
	end
	return look
end

function HeroLook.Tint(paletteId: any): Color3
	local p = type(paletteId) == "string" and paletteById[paletteId]
	return if p then p.Color else Color3.new(1, 1, 1)
end

function HeroLook.GlowColor(glowId: any): Color3?
	if glowId == "None" then
		return nil
	end
	local g = type(glowId) == "string" and glowById[glowId]
	return if g then g.Color else nil
end

function HeroLook.Same(a: any, b: any): boolean
	local x, y = HeroLook.Sanitize(a), HeroLook.Sanitize(b)
	return x.Palette == y.Palette and x.Glow == y.Glow
end

return table.freeze(HeroLook)
