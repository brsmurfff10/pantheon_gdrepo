-- The class base bodies' customization (ONLINE.md "Look"), applied by Controllers/HeroBody to a drawn body whose kit
-- has Parts (HeroKits/Base_<Class>_<Frame>, roblox/tools/base_to_roblox.py). Not a controller (no Start).
--
-- A base body template holds one MeshPart per region (kit.Parts[name] = { Region, Style }): Region Fixed keeps its
-- baked colours, Skin / Primary / Secondary / Hair are baked grey and take the hero's colour (MeshPart.Color
-- multiplies the vertex colours), and a part with a Style shows only when the hero's head style is that one. The look
-- comes from the character's attributes (Shared/Online/HeroLook.Apply: LookHair, LookSkin, LookHairColor, LookPrimary,
-- LookSecondary), set by the server on every hero body and by LookPicker on its preview stand-in.
--
-- API:
--   BaseBodyLook.Update(body, model) -> boolean   re-reads the look; true when it changed (HeroBody re-applies its
--                                                 opacity / tint: body.PartTint[part] = the region colour, body.Base
--                                                 [part] = 1 for the hidden head styles)
--   BaseBodyLook.Primary(model) -> string?        the basic attack's role of the hero's champion KIT (HeroKits/<ChampionId>
--                                                 .Primary): a base body swings or casts as the champion it fights as

local kitsFolder = script.Parent.Parent:WaitForChild("HeroKits")

local BaseBodyLook = {}

local WHITE = Color3.new(1, 1, 1)
local ATTR = { Skin = "LookSkin", Primary = "LookPrimary", Secondary = "LookSecondary", Hair = "LookHairColor" }
local FALLBACK = {
	Skin = Color3.fromRGB(219, 158, 117),
	Primary = Color3.fromRGB(158, 36, 31),
	Secondary = Color3.fromRGB(230, 214, 178),
	Hair = Color3.fromRGB(92, 59, 36),
}

local function colourOf(model: Instance, region: string): Color3
	local key = ATTR[region]
	if not key then
		return WHITE
	end
	local v = model:GetAttribute(key)
	return if typeof(v) == "Color3" then v else FALLBACK[region]
end

function BaseBodyLook.Update(body: any, model: Instance): boolean
	local kit = body.Info and body.Info.Kit
	local parts = kit and kit.Parts
	if not parts then
		return false
	end
	local style = model:GetAttribute("LookHair")
	local styles = kit.Styles or {}
	if typeof(style) ~= "string" or not table.find(styles, style) then
		style = styles[1]
	end
	local key = table.concat({
		tostring(style),
		tostring(model:GetAttribute("LookSkin")),
		tostring(model:GetAttribute("LookPrimary")),
		tostring(model:GetAttribute("LookSecondary")),
		tostring(model:GetAttribute("LookHairColor")),
	}, "|")
	if key == body.BaseLookKey then
		return false
	end
	body.BaseLookKey = key
	body.PartTint = body.PartTint or {}
	body.BaseShown = body.BaseShown or {}
	for _, p in body.Parts do
		local entry = parts[p.Name]
		if entry then
			if body.BaseShown[p] == nil then
				body.BaseShown[p] = body.Base[p] or 0 -- the template's own transparency
			end
			local hidden = entry.Style ~= nil and entry.Style ~= style
			body.Base[p] = if hidden then 1 else body.BaseShown[p]
			body.PartTint[p] = if entry.Region == "Fixed" then WHITE else colourOf(model, entry.Region)
		end
	end
	return true
end

local primaryCache: { [string]: string | false } = {}

function BaseBodyLook.Primary(model: Instance): string?
	local champ = model:GetAttribute("ChampionId")
	if typeof(champ) ~= "string" then
		return nil
	end
	local cached = primaryCache[champ]
	if cached == nil then
		cached = false
		local module = kitsFolder:FindFirstChild(champ)
		if module and module:IsA("ModuleScript") then
			local ok, kit = pcall(require, module)
			if ok and type(kit) == "table" and type(kit.Primary) == "string" then
				cached = kit.Primary
			end
		end
		primaryCache[champ] = cached
	end
	return if cached then cached else nil
end

return BaseBodyLook
