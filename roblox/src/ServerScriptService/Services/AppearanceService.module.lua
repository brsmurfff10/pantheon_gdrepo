-- Applies a champion's visual identity to a character: strips avatar clothing/accessories,
-- recolours the body, and adds a glowing crest above the shoulders. A consistent silhouette per
-- champion keeps the top-down view readable regardless of players' avatars.

local AppearanceService = {}

local LIMB_NAMES = {
	"LeftUpperArm", "LeftLowerArm", "LeftHand",
	"RightUpperArm", "RightLowerArm", "RightHand",
	"LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
	"RightUpperLeg", "RightLowerLeg", "RightFoot",
}
local TORSO_NAMES = { "UpperTorso", "LowerTorso" }
local STRIP_CLASSES = { "Accessory", "Shirt", "Pants", "ShirtGraphic", "CharacterMesh" }

local function strip(character: Model)
	for _, child in character:GetChildren() do
		for _, className in STRIP_CLASSES do
			if child:IsA(className) then
				child:Destroy()
				break
			end
		end
	end
	-- Avatar body colours would otherwise be re-applied over ours.
	local bodyColors = character:FindFirstChildOfClass("BodyColors")
	if bodyColors then
		bodyColors:Destroy()
	end
end

local function paint(character: Model, names: { string }, color: Color3)
	for _, name in names do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			part.Color = color
			if part:IsA("MeshPart") then
				part.TextureID = ""
			end
		end
	end
end

local function addCrest(character: Model, color: Color3)
	local existing = character:FindFirstChild("ChampionCrest")
	if existing then
		existing:Destroy()
	end
	local torso = character:FindFirstChild("UpperTorso")
	if not torso or not torso:IsA("BasePart") then
		return
	end
	-- Positioned from the torso's current pose; fine at spawn, approximate if re-applied mid-motion.
	local crest = Instance.new("Part")
	crest.Name = "ChampionCrest"
	crest.Size = Vector3.new(0.7, 1.2, 0.7)
	crest.Material = Enum.Material.Neon
	crest.Color = color
	crest.CanCollide = false
	crest.CanQuery = false
	crest.CanTouch = false
	crest.CastShadow = false
	crest.Massless = true
	crest.CFrame = torso.CFrame * CFrame.new(0, 1.2, 0.9) * CFrame.Angles(0, math.rad(45), math.rad(45))
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = torso
	weld.Part1 = crest
	weld.Parent = crest
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 6
	light.Brightness = 1.2
	light.Parent = crest
	crest.Parent = character
end

function AppearanceService.Apply(character: Model, champion)
	local appearance = champion.Appearance
	if not appearance then
		return
	end
	strip(character)
	paint(character, LIMB_NAMES, appearance.Body)
	paint(character, TORSO_NAMES, appearance.Trim)
	addCrest(character, appearance.Accent)
end

return AppearanceService
