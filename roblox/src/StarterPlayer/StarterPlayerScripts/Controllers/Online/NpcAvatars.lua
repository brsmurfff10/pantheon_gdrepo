-- Generated NPC avatars (wave 4): rigged R15 bodies made with Studio's avatar generator from each NPC's Look text,
-- stored in the place at ReplicatedStorage.NpcAvatars.<npcId> (the place must be saved to keep them; Rojo leaves
-- unknown ReplicatedStorage children alone). NpcView asks for one before falling back to its part-built figure.
--   NpcAvatars.Has(npcId) -> boolean
--   NpcAvatars.Build(model, npcId, scale?) -> specs, height, radius   (NpcView's PartSpec list: one anchored root)
--   NpcAvatars.Gesture(model, kind)   kind = "Wave" | "Point" | "Cheer" | "Nod" (plays once, then back to idle)
-- The body is a non-colliding, non-queryable local clone; its root is anchored and moved by NpcView like any figure
-- part, and the limbs are animated by a local Animator (Roblox's stock R15 idle / gesture clips).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NpcAvatars = {}

local ANIMS = {
	Idle = "rbxassetid://507766388",
	Idle2 = "rbxassetid://507766666",
	Wave = "rbxassetid://507770239",
	Point = "rbxassetid://507770453",
	Cheer = "rbxassetid://507770677",
}
local DEFAULT_HEIGHT = 6.4 -- studs, matching the part figures at Scale 1

local function store(): Instance?
	return ReplicatedStorage:FindFirstChild("NpcAvatars")
end

function NpcAvatars.Has(id: string): boolean
	local s = store()
	return s ~= nil and s:FindFirstChild(id) ~= nil
end

local trackSets: { [Model]: { [string]: AnimationTrack } } = setmetatable({}, { __mode = "k" }) :: any

local function tracksOf(model: Model): { [string]: AnimationTrack }
	return trackSets[model] or {}
end

function NpcAvatars.Build(model: Model, id: string, scale: number?): ({ any }, number, number)
	local source = (store() :: Instance):FindFirstChild(id) :: Model
	local body = source:Clone()
	body.Name = "Avatar"
	-- measure and scale to the figure height
	local _, size = body:GetBoundingBox()
	local target = DEFAULT_HEIGHT * (scale or 1)
	if size.Y > 0.1 then
		body:ScaleTo(body:GetScale() * target / size.Y)
	end
	local root = body:FindFirstChild("HumanoidRootPart") :: BasePart
	local humanoid = body:FindFirstChildOfClass("Humanoid")
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			d.Anchored = d == root
			d.CastShadow = true
		elseif d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy()
		end
	end
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	body.Parent = model
	model.PrimaryPart = root
	-- feet-to-root offset: the root sits HipHeight + half its height above the feet
	local _, scaled = body:GetBoundingBox()
	local rootLift = root.Position.Y - (body:GetBoundingBox().Position.Y - scaled.Y / 2)
	-- animate: tracks only take effect when loaded while the rig is in the Workspace, and NpcView parents the
	-- figure after Build returns, so load them once the model arrives
	local tracks: { [string]: AnimationTrack } = {}
	if humanoid then
		local animator = humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator")
		animator.Parent = humanoid
		local function load()
			for name, assetId in ANIMS do
				local anim = Instance.new("Animation")
				anim.AnimationId = assetId
				local ok, track = pcall(animator.LoadAnimation, animator, anim)
				if ok and track then
					tracks[name] = track
				end
			end
			if tracks.Idle then
				tracks.Idle.Looped = true
				tracks.Idle.Priority = Enum.AnimationPriority.Idle
				tracks.Idle:Play(0.2, 1, 0.85 + math.random() * 0.3)
				tracks.Idle.TimePosition = math.random() * 2
			end
			for _, name in { "Wave", "Point", "Cheer" } do
				local tr = tracks[name]
				if tr then
					tr.Looped = false
					tr.Priority = Enum.AnimationPriority.Action
				end
			end
		end
		task.spawn(function()
			local deadline = os.clock() + 30
			while not model:IsDescendantOf(workspace) and os.clock() < deadline do
				task.wait(0.1)
			end
			if model:IsDescendantOf(workspace) then
				load()
			end
		end)
	end
	trackSets[model] = tracks
	-- NpcView yaws the figure by pi (part figures face -Z); generated rigs face -Z too, so no extra turn
	local specs = { { Part = root, Offset = CFrame.new(0, rootLift, 0) * CFrame.Angles(0, math.pi, 0) } }
	return specs, scaled.Y, math.max(scaled.X, scaled.Z) / 2
end

function NpcAvatars.Gesture(model: Model, kind: string)
	local tracks = tracksOf(model)
	local name = if kind == "Point" then "Point" elseif kind == "Cheer" or kind == "Open" then "Cheer" else "Wave"
	local tr = tracks[name]
	if tr and not tr.IsPlaying then
		tr:Play(0.15)
	end
end

function NpcAvatars.IsAvatar(model: Model): boolean
	return model:FindFirstChild("Avatar") ~= nil
end

return NpcAvatars
